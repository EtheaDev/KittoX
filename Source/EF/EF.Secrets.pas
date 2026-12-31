{-------------------------------------------------------------------------------
   Copyright 2012-2026 Ethea S.r.l.

   Licensed under the Apache License, Version 2.0 (the "License");
   you may not use this file except in compliance with the License.
   You may obtain a copy of the License at

       http://www.apache.org/licenses/LICENSE-2.0

   Unless required by applicable law or agreed to in writing, software
   distributed under the License is distributed on an "AS IS" BASIS,
   WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
   See the License for the specific language governing permissions and
   limitations under the License.
-------------------------------------------------------------------------------}

/// <summary>
///  Secrets of an installation (passwords, keys) kept out of the
///  configuration files, the same way on Windows and Linux.
///
///  The secrets storage is a text file with one line per secret,
///  NAME=value, the value encrypted with AES-256-GCM (EF.Crypto) under the
///  secrets key: 32 bytes in base64, in the environment variable
///  KITTOX_SECRETS_KEY of the machine, never beside the file. The file can be
///  copied from one machine to another: it reads wherever the key is set.
///
///  ExtractPlainSecrets finds the secrets written in clear in a configuration
///  text and replaces each one with a %NAME% macro; PutSecretsInEnvironment
///  puts the secrets in the environment of the process, where those macros
///  find them.
/// </summary>
unit EF.Secrets;

{$I EF.Defines.inc}

interface

uses
  System.SysUtils,
  EF.Types;

type
  /// <summary>A secrets storage that cannot be read or written, or a
  /// secrets key that is missing or not valid.</summary>
  EEFSecretsError = class(EEFError);

  /// <summary>A secret: the name of its environment variable and its
  /// value.</summary>
  TEFSecret = record
    Name: string;
    Value: string;
  end;
  TEFSecrets = TArray<TEFSecret>;

const
  /// <summary>The environment variable that holds the secrets key.</summary>
  EF_SECRETS_KEY_VARIABLE = 'KITTOX_SECRETS_KEY';
  /// <summary>The configuration nodes that hold a secret. PassepartoutPassword
  /// is not among them: it exists only in development.</summary>
  EF_SECRET_NODE_NAMES = 'Password, ApiKey, Secret, SecretKey, Key, Token, SigningKey, DataKey';

/// <summary>True if AName can name a secret: upper-case letters, digits and
/// _, starting with a letter.</summary>
function IsValidSecretName(const AName: string): Boolean;

/// <summary>The secrets key: the environment variable KITTOX_SECRETS_KEY of
/// the process or, on Windows, the one of the user or of the machine as the
/// registry has it now (a variable set after the process started, e.g. after
/// the first run in development, is seen without restarting the IDE). ''
/// if it is set nowhere.</summary>
function ReadSecretsKey: string;

/// <summary>Sets KITTOX_SECRETS_KEY for the process and, on Windows, for the
/// current user, so that the next starts find it. Development only: on a
/// server it is set by whoever installs.</summary>
procedure StoreSecretsKeyForUser(const AKey: string);

/// <summary>The secrets of the file AFileName, decrypted with AKey. Raises
/// EEFSecretsError if a line is not valid, does not decrypt (altered, or
/// another key), or a name repeats.</summary>
function ReadSecretsFile(const AFileName: string; const AKey: TBytes): TEFSecrets;

/// <summary>Writes ASecrets to AFileName, each value encrypted with AKey,
/// replacing the file.</summary>
procedure WriteSecretsFile(const AFileName: string; const ASecrets: TEFSecrets; const AKey: TBytes);

/// <summary>Sets an environment variable of the process (Windows and
/// POSIX).</summary>
procedure SetProcessEnvironmentVariable(const AName, AValue: string);

/// <summary>Puts each secret in the environment of the process. A variable
/// already set (on the machine, by the service) wins and is left alone.
/// Returns the number of variables set.</summary>
function PutSecretsInEnvironment(const ASecrets: TEFSecrets): Integer;

/// <summary>The secrets written in clear in the YAML text AText: the values
/// of the nodes EF_SECRET_NODE_NAMES and AExtraNodeNames (separated by
/// commas). Empty values and values with a macro (%) are not secrets in
/// clear. ANewText is AText with each of them replaced by %NAME%, where NAME
/// is APrefix followed by the path of the node, in upper case
/// (Databases/Main/Connection/Password with prefix MYAPP gives
/// MYAPP_DATABASES_MAIN_CONNECTION_PASSWORD); the rest of the text, comments
/// and line ends included, is kept as it is.</summary>
function ExtractPlainSecrets(const AText, AExtraNodeNames, APrefix: string;
  out ANewText: string): TEFSecrets;

/// <summary>True if AText writes in clear the value of a secret node
/// (ExtractPlainSecrets). ALineNumber (from 1) and ANodePath say the first
/// one.</summary>
function FindPlainSecret(const AText, AExtraNodeNames: string;
  out ALineNumber: Integer; out ANodePath: string): Boolean;

implementation

uses
  System.Classes,
  System.IOUtils,
  System.Generics.Collections,
  System.RegularExpressions,
  {$IFDEF MSWINDOWS}
  Winapi.Windows,
  Winapi.Messages,
  System.Win.Registry,
  {$ENDIF}
  {$IFDEF POSIX}
  Posix.Stdlib,
  {$ENDIF}
  EF.Localization,
  EF.Crypto;

function IsValidSecretName(const AName: string): Boolean;
begin
  Result := TRegEx.IsMatch(AName, '^[A-Z][A-Z0-9_]*$');
end;

{$IFDEF MSWINDOWS}
function ReadRegistryVariable(const ARoot: HKEY; const AKey, AName: string): string;
var
  LRegistry: TRegistry;
begin
  Result := '';
  LRegistry := TRegistry.Create(KEY_READ);
  try
    LRegistry.RootKey := ARoot;
    if LRegistry.OpenKeyReadOnly(AKey) and LRegistry.ValueExists(AName) then
      Result := LRegistry.ReadString(AName);
  finally
    LRegistry.Free;
  end;
end;
{$ENDIF}

function ReadSecretsKey: string;
begin
  Result := Trim(GetEnvironmentVariable(EF_SECRETS_KEY_VARIABLE));
  {$IFDEF MSWINDOWS}
  if Result = '' then
    Result := Trim(ReadRegistryVariable(HKEY_CURRENT_USER, 'Environment', EF_SECRETS_KEY_VARIABLE));
  if Result = '' then
    Result := Trim(ReadRegistryVariable(HKEY_LOCAL_MACHINE,
      'SYSTEM\CurrentControlSet\Control\Session Manager\Environment', EF_SECRETS_KEY_VARIABLE));
  {$ENDIF}
end;

procedure SetProcessEnvironmentVariable(const AName, AValue: string);
begin
  {$IFDEF MSWINDOWS}
  if not SetEnvironmentVariable(PChar(AName), PChar(AValue)) then
    RaiseLastOSError;
  {$ELSE}
  if setenv(PAnsiChar(UTF8String(AName)), PAnsiChar(UTF8String(AValue)), 1) <> 0 then
    RaiseLastOSError;
  {$ENDIF}
end;

procedure StoreSecretsKeyForUser(const AKey: string);
{$IFDEF MSWINDOWS}
var
  LRegistry: TRegistry;
  LResult: DWORD_PTR;
{$ENDIF}
begin
  SetProcessEnvironmentVariable(EF_SECRETS_KEY_VARIABLE, AKey);
  {$IFDEF MSWINDOWS}
  LRegistry := TRegistry.Create(KEY_WRITE);
  try
    LRegistry.RootKey := HKEY_CURRENT_USER;
    if LRegistry.OpenKey('Environment', True) then
      LRegistry.WriteString(EF_SECRETS_KEY_VARIABLE, AKey);
  finally
    LRegistry.Free;
  end;
  // Tells the shell, so that the programs started from now on see it.
  SendMessageTimeout(HWND_BROADCAST, WM_SETTINGCHANGE, 0, LPARAM(PChar('Environment')),
    SMTO_ABORTIFHUNG, 1000, @LResult);
  {$ENDIF}
end;

function ReadSecretsFile(const AFileName: string; const AKey: TBytes): TEFSecrets;
var
  LLines: TStringList;
  LLine, LName: string;
  LPos, LCount: Integer;
  LNames: TDictionary<string, Boolean>;
begin
  LCount := 0;
  LLines := TStringList.Create;
  LNames := TDictionary<string, Boolean>.Create;
  try
    LLines.LoadFromFile(AFileName, TEncoding.UTF8);
    SetLength(Result, LLines.Count);
    for LLine in LLines do
    begin
      if (Trim(LLine) = '') or Trim(LLine).StartsWith('#') then
        Continue;
      LPos := Pos('=', LLine);
      if LPos < 2 then
        raise EEFSecretsError.CreateFmt(_('%s: a line is not valid (NAME=encrypted value expected).'),
          [ExtractFileName(AFileName)]);
      LName := Trim(Copy(LLine, 1, LPos - 1));
      if not IsValidSecretName(LName) then
        raise EEFSecretsError.CreateFmt(_('%s: a name is not valid (upper-case letters, digits and _ only).'),
          [ExtractFileName(AFileName)]);
      if LNames.ContainsKey(LName) then
        raise EEFSecretsError.CreateFmt(_('%s: %s is written twice.'), [ExtractFileName(AFileName), LName]);
      LNames.Add(LName, True);
      Result[LCount].Name := LName;
      try
        Result[LCount].Value := DecryptData(Trim(Copy(LLine, LPos + 1, MaxInt)), AKey);
      except
        on E: EEFCryptoError do
          raise EEFSecretsError.CreateFmt(_('%s: %s does not decrypt. Is KITTOX_SECRETS_KEY the key the file was written with?'),
            [ExtractFileName(AFileName), LName]);
      end;
      Inc(LCount);
    end;
    SetLength(Result, LCount);
  finally
    LNames.Free;
    LLines.Free;
  end;
end;

procedure WriteSecretsFile(const AFileName: string; const ASecrets: TEFSecrets; const AKey: TBytes);
var
  LText: TStringBuilder;
  LSecret: TEFSecret;
begin
  LText := TStringBuilder.Create;
  try
    LText.Append('# KittoX secrets, encrypted with the key in KITTOX_SECRETS_KEY.').Append(sLineBreak);
    LText.Append('# Change it with Tools\Secrets.ps1, never by hand.').Append(sLineBreak);
    for LSecret in ASecrets do
    begin
      if not IsValidSecretName(LSecret.Name) then
        raise EEFSecretsError.CreateFmt(_('%s is not a valid secret name (upper-case letters, digits and _ only).'),
          [LSecret.Name]);
      LText.Append(LSecret.Name).Append('=').Append(EncryptData(LSecret.Value, AKey)).Append(sLineBreak);
    end;
    TFile.WriteAllText(AFileName, LText.ToString, TEncoding.UTF8);
  finally
    LText.Free;
  end;
end;

function PutSecretsInEnvironment(const ASecrets: TEFSecrets): Integer;
var
  LSecret: TEFSecret;
begin
  Result := 0;
  for LSecret in ASecrets do
    if GetEnvironmentVariable(LSecret.Name) = '' then
    begin
      SetProcessEnvironmentVariable(LSecret.Name, LSecret.Value);
      Inc(Result);
    end;
end;

function MacroNamePart(const AText: string): string;
begin
  Result := TRegEx.Replace(UpperCase(AText), '[^A-Z0-9]+', '_').Trim(['_']);
end;

type
  TPlainSecretMatch = record
    LineIndex: Integer;
    NodeName: string;
    Path: string;
    Value: string;
    Indent: string;
    Comment: string;
  end;

// Every secret written in clear in ALines (without line ends).
function MatchPlainSecrets(const ALines: TArray<string>; const AExtraNodeNames: string): TArray<TPlainSecretMatch>;
var
  LNames: TArray<string>;
  LSecretNodes: TDictionary<string, Boolean>;
  LStackIndent: TList<Integer>;
  LStackName: TList<string>;
  LName, LRaw, LValue, LComment, LPath: string;
  LMatch: TMatch;
  LIndent, I, J, LCount: Integer;
begin
  SetLength(Result, Length(ALines));
  LCount := 0;
  LSecretNodes := TDictionary<string, Boolean>.Create;
  LStackIndent := TList<Integer>.Create;
  LStackName := TList<string>.Create;
  try
    LNames := (EF_SECRET_NODE_NAMES + ',' + AExtraNodeNames).Split([',']);
    for LName in LNames do
      if (Trim(LName) <> '') and not LSecretNodes.ContainsKey(Trim(LName)) then
        LSecretNodes.Add(Trim(LName), True);
    for I := 0 to High(ALines) do
    begin
      LMatch := TRegEx.Match(ALines[I], '^( *)([^\s#:\-][^:#]*?)\s*:(\s.*|)$');
      if not LMatch.Success then
        Continue;
      LIndent := Length(LMatch.Groups[1].Value);
      while (LStackIndent.Count > 0) and (LStackIndent.Last >= LIndent) do
      begin
        LStackIndent.Delete(LStackIndent.Count - 1);
        LStackName.Delete(LStackName.Count - 1);
      end;
      LName := LMatch.Groups[2].Value;
      if LSecretNodes.ContainsKey(LName) then
      begin
        LRaw := Trim(LMatch.Groups[3].Value);
        LComment := '';
        if LRaw.StartsWith('#') then
          LRaw := ''
        else if (LRaw <> '') and CharInSet(LRaw[1], ['''', '"']) then
        begin
          // A quoted value: the comment, if any, follows the closing quote.
          // Within single quotes, '' is a quote and does not close.
          J := 2;
          while J <= Length(LRaw) do
          begin
            if LRaw[J] = LRaw[1] then
            begin
              if (LRaw[1] = '''') and (J < Length(LRaw)) and (LRaw[J + 1] = '''') then
                Inc(J)
              else
                Break;
            end;
            Inc(J);
          end;
          if J <= Length(LRaw) then
          begin
            LComment := Trim(Copy(LRaw, J + 1, MaxInt));
            LRaw := Copy(LRaw, 1, J);
          end;
        end
        else if Pos(' #', LRaw) > 0 then
        begin
          LComment := Trim(Copy(LRaw, Pos(' #', LRaw) + 1, MaxInt));
          LRaw := Trim(Copy(LRaw, 1, Pos(' #', LRaw) - 1));
        end;
        LValue := LRaw;
        if (Length(LValue) >= 2) and CharInSet(LValue[1], ['''', '"']) and (LValue[Length(LValue)] = LValue[1]) then
        begin
          LValue := Copy(LValue, 2, Length(LValue) - 2);
          if LRaw[1] = '''' then
            LValue := LValue.Replace('''''', '''');
        end;
        // Block scalars (| and >), values with a macro and references to an
        // environment variable (env:NAME, as JWT/SigningKey takes it) stay
        // as they are.
        if (LValue <> '') and (Pos('%', LValue) = 0) and not CharInSet(LRaw[1], ['|', '>'])
          and not LValue.StartsWith('env:', True) then
        begin
          LPath := '';
          for J := 0 to LStackName.Count - 1 do
            LPath := LPath + LStackName[J] + '/';
          Result[LCount].LineIndex := I;
          Result[LCount].NodeName := LName;
          Result[LCount].Path := LPath + LName;
          Result[LCount].Value := LValue;
          Result[LCount].Indent := LMatch.Groups[1].Value;
          Result[LCount].Comment := LComment;
          Inc(LCount);
        end;
      end;
      LStackIndent.Add(LIndent);
      LStackName.Add(LName);
    end;
    SetLength(Result, LCount);
  finally
    LStackName.Free;
    LStackIndent.Free;
    LSecretNodes.Free;
  end;
end;

// AText split in lines; AEnds gets the line end of each (#13#10, #10 or '').
function SplitLines(const AText: string; out AEnds: TArray<string>): TArray<string>;
var
  LParts: TArray<string>;
  I: Integer;
begin
  LParts := AText.Split([#10]);
  SetLength(Result, Length(LParts));
  SetLength(AEnds, Length(LParts));
  for I := 0 to High(LParts) do
  begin
    Result[I] := LParts[I];
    if I < High(LParts) then
      AEnds[I] := #10
    else
      AEnds[I] := '';
    if Result[I].EndsWith(#13) then
    begin
      SetLength(Result[I], Length(Result[I]) - 1);
      AEnds[I] := #13 + AEnds[I];
    end;
  end;
end;

function ExtractPlainSecrets(const AText, AExtraNodeNames, APrefix: string;
  out ANewText: string): TEFSecrets;
var
  LLines, LEnds: TArray<string>;
  LMatches: TArray<TPlainSecretMatch>;
  LUsed: TDictionary<string, Boolean>;
  LBuilder: TStringBuilder;
  LName, LBase: string;
  I, LSuffix: Integer;
begin
  LLines := SplitLines(AText, LEnds);
  LMatches := MatchPlainSecrets(LLines, AExtraNodeNames);
  SetLength(Result, Length(LMatches));
  LUsed := TDictionary<string, Boolean>.Create;
  try
    for I := 0 to High(LMatches) do
    begin
      LBase := MacroNamePart(LMatches[I].Path);
      if MacroNamePart(APrefix) <> '' then
        LBase := MacroNamePart(APrefix) + '_' + LBase;
      if (LBase = '') or not CharInSet(LBase[1], ['A'..'Z']) then
        LBase := 'KX_' + LBase;
      LName := LBase;
      LSuffix := 1;
      while LUsed.ContainsKey(LName) do
      begin
        Inc(LSuffix);
        LName := LBase + '_' + IntToStr(LSuffix);
      end;
      LUsed.Add(LName, True);
      Result[I].Name := LName;
      Result[I].Value := LMatches[I].Value;
      LLines[LMatches[I].LineIndex] := LMatches[I].Indent + LMatches[I].NodeName + ': %' + LName + '%';
      if LMatches[I].Comment <> '' then
        LLines[LMatches[I].LineIndex] := LLines[LMatches[I].LineIndex] + ' ' + LMatches[I].Comment;
    end;
  finally
    LUsed.Free;
  end;
  LBuilder := TStringBuilder.Create;
  try
    for I := 0 to High(LLines) do
      LBuilder.Append(LLines[I]).Append(LEnds[I]);
    ANewText := LBuilder.ToString;
  finally
    LBuilder.Free;
  end;
end;

function FindPlainSecret(const AText, AExtraNodeNames: string;
  out ALineNumber: Integer; out ANodePath: string): Boolean;
var
  LEnds: TArray<string>;
  LMatches: TArray<TPlainSecretMatch>;
begin
  LMatches := MatchPlainSecrets(SplitLines(AText, LEnds), AExtraNodeNames);
  Result := Length(LMatches) > 0;
  if Result then
  begin
    ALineNumber := LMatches[0].LineIndex + 1;
    ANodePath := LMatches[0].Path;
  end
  else
  begin
    ALineNumber := 0;
    ANodePath := '';
  end;
end;

end.
