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
///  Time-based one-time passwords (TOTP, RFC 6238 over HOTP, RFC 4226) for the
///  second authentication factor: secret generation from the operating
///  system's cryptographic source, Base32 (RFC 4648), code computation and
///  verification with a one-step tolerance and no reuse, the otpauth:// URI
///  read by authenticator apps, the QR code of that URI as SVG (no VCL, so it
///  works on Linux too) and the recovery codes (only their SHA-256 hashes are
///  stored). Pure functions: no session, no database. The storage and the
///  login flow are in Kitto.Auth (TKAuthenticator's two-factor members).
/// </summary>
unit Kitto.Auth.TOTP;

{$I Kitto.Defines.inc}

interface

uses
  System.SysUtils;

type
  /// <summary>TOTP and recovery-code primitives. See the unit summary.</summary>
  TKTOTP = class
  public const
    /// <summary>Digits of a code.</summary>
    DIGITS = 6;
    /// <summary>Seconds of a time step.</summary>
    PERIOD = 30;
    /// <summary>Steps accepted before and after the current one (clock drift
    /// between the server and the phone): one, i.e. +/- 30 seconds.</summary>
    WINDOW = 1;
    /// <summary>Bytes of a generated secret (160 bits, as RFC 4226 recommends
    /// for HMAC-SHA1).</summary>
    SECRET_BYTES = 20;
    /// <summary>Recovery codes generated at a time.</summary>
    RECOVERY_CODE_COUNT = 8;
  strict private
    class function NormalizeRecoveryCode(const ACode: string): string; static;
  public
    /// <summary>Base32 (RFC 4648) without padding, upper case.</summary>
    class function Base32Encode(const ABytes: TBytes): string; static;
    /// <summary>Decodes Base32, ignoring case, spaces, dashes and padding.
    /// Raises EConvertError on a character outside the alphabet.</summary>
    class function Base32Decode(const AText: string): TBytes; static;
    /// <summary>A new random secret, Base32-encoded, from the operating
    /// system's cryptographic random source.</summary>
    class function GenerateSecret: string; static;
    /// <summary>The time step of a Unix time (seconds since 1970, UTC).</summary>
    class function StepOf(const AUnixTime: Int64): Int64; static;
    /// <summary>The current time step.</summary>
    class function CurrentStep: Int64; static;
    /// <summary>The code of AStep for the raw secret ASecret.</summary>
    class function ComputeCode(const ASecret: TBytes; const AStep: Int64;
      const ADigits: Integer = DIGITS): string; static;
    /// <summary>
    ///  True when ACode is the code of a step within WINDOW of ANowStep AND
    ///  after ALastStep, the last step already accepted for this secret (a code
    ///  is good once: seen by someone over the user's shoulder, it is already
    ///  spent). AMatchedStep returns the step to store as the new last one.
    ///  ASecret is Base32. Spaces in ACode are ignored. An invalid secret
    ///  verifies nothing. ANowStep &lt; 0 means CurrentStep.
    /// </summary>
    class function VerifyCode(const ASecret, ACode: string; const ALastStep: Int64;
      out AMatchedStep: Int64; const ANowStep: Int64 = -1): Boolean; static;
    /// <summary>The otpauth://totp/ URI an authenticator app enrols from.</summary>
    class function BuildURI(const AIssuer, AAccount, ASecret: string): string; static;
    /// <summary>The QR code of AText as a self-contained SVG element, black on
    /// white whatever the theme (phones read it better), scaled by CSS.</summary>
    class function RenderQRCodeSVG(const AText: string): string; static;
    /// <summary>New recovery codes in the form XXXXX-XXXXX (Base32 letters and
    /// digits, 50 random bits each).</summary>
    class function GenerateRecoveryCodes(
      const ACount: Integer = RECOVERY_CODE_COUNT): TArray<string>; static;
    /// <summary>The SHA-256 (hex) of a recovery code, normalized first (case,
    /// spaces and dashes do not count). Only this is stored.</summary>
    class function HashRecoveryCode(const ACode: string): string; static;
    /// <summary>The hashes of ACodes, separated by spaces: the stored form.</summary>
    class function HashRecoveryCodes(const ACodes: TArray<string>): string; static;
    /// <summary>True when ACode matches one of the stored AHashes (separated
    /// by spaces or line breaks); ARemaining returns the hashes without it, to be stored.</summary>
    class function ConsumeRecoveryCode(const AHashes, ACode: string;
      out ARemaining: string): Boolean; static;
    /// <summary>How many recovery codes AHashes still holds.</summary>
    class function RecoveryCodeCount(const AHashes: string): Integer; static;
    /// <summary>True when ACode looks like a TOTP code (only digits, spaces
    /// apart) rather than a recovery code.</summary>
    class function IsNumericCode(const ACode: string): Boolean; static;
    /// <summary>String comparison whose time does not depend on where the two
    /// strings differ.</summary>
    class function ConstantTimeEquals(const A, B: string): Boolean; static;
  end;

implementation

uses
  System.Classes,
  System.Hash,
  System.DateUtils,
  System.NetEncoding,
  EF.Sys,
  Kitto.DelphiZXIngQRCode;

const
  BASE32_ALPHABET = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';

{ TKTOTP }

class function TKTOTP.Base32Encode(const ABytes: TBytes): string;
var
  LBuffer, LBits, I: Integer;
begin
  Result := '';
  LBuffer := 0;
  LBits := 0;
  for I := 0 to High(ABytes) do
  begin
    LBuffer := (LBuffer shl 8) or ABytes[I];
    Inc(LBits, 8);
    while LBits >= 5 do
    begin
      Result := Result + BASE32_ALPHABET[((LBuffer shr (LBits - 5)) and 31) + 1];
      Dec(LBits, 5);
    end;
    LBuffer := LBuffer and ((1 shl LBits) - 1);
  end;
  if LBits > 0 then
    Result := Result + BASE32_ALPHABET[((LBuffer shl (5 - LBits)) and 31) + 1];
end;

class function TKTOTP.Base32Decode(const AText: string): TBytes;
var
  LBuffer, LBits, LValue, LCount: Integer;
  LChar: Char;
begin
  SetLength(Result, Length(AText));
  LCount := 0;
  LBuffer := 0;
  LBits := 0;
  for LChar in UpperCase(AText) do
  begin
    if CharInSet(LChar, [' ', '-', '=']) then
      Continue;
    LValue := Pos(LChar, BASE32_ALPHABET) - 1;
    if LValue < 0 then
      raise EConvertError.CreateFmt('Invalid Base32 character: %s', [LChar]);
    LBuffer := (LBuffer shl 5) or LValue;
    Inc(LBits, 5);
    if LBits >= 8 then
    begin
      Result[LCount] := Byte(LBuffer shr (LBits - 8));
      Inc(LCount);
      Dec(LBits, 8);
      LBuffer := LBuffer and ((1 shl LBits) - 1);
    end;
  end;
  SetLength(Result, LCount);
end;

class function TKTOTP.GenerateSecret: string;
var
  LBytes: TBytes;
begin
  SetLength(LBytes, SECRET_BYTES);
  EFSys.GetRandomBytes(LBytes[0], SECRET_BYTES);
  Result := Base32Encode(LBytes);
end;

class function TKTOTP.StepOf(const AUnixTime: Int64): Int64;
begin
  Result := AUnixTime div PERIOD;
end;

class function TKTOTP.CurrentStep: Int64;
begin
  Result := StepOf(DateTimeToUnix(Now, False));
end;

class function TKTOTP.ComputeCode(const ASecret: TBytes; const AStep: Int64;
  const ADigits: Integer): string;
var
  LCounter, LHash: TBytes;
  LOffset, I: Integer;
  LBinary: Cardinal;
  LModulus: Cardinal;
begin
  Assert(ADigits in [6..9], Format('ADigits = %d', [ADigits]));
  SetLength(LCounter, 8);
  for I := 0 to 7 do
    LCounter[I] := Byte(AStep shr ((7 - I) * 8));
  LHash := THashSHA1.GetHMACAsBytes(LCounter, ASecret);
  // Dynamic truncation (RFC 4226, 5.3).
  LOffset := LHash[High(LHash)] and $0F;
  LBinary := (Cardinal(LHash[LOffset] and $7F) shl 24)
    or (Cardinal(LHash[LOffset + 1]) shl 16)
    or (Cardinal(LHash[LOffset + 2]) shl 8)
    or Cardinal(LHash[LOffset + 3]);
  LModulus := 1;
  for I := 1 to ADigits do
    LModulus := LModulus * 10;
  Result := IntToStr(LBinary mod LModulus);
  while Length(Result) < ADigits do
    Result := '0' + Result;
end;

class function TKTOTP.VerifyCode(const ASecret, ACode: string;
  const ALastStep: Int64; out AMatchedStep: Int64; const ANowStep: Int64): Boolean;
var
  LSecret: TBytes;
  LCode: string;
  LNow, LStep: Int64;
  I: Integer;
begin
  Result := False;
  AMatchedStep := 0;
  LCode := StringReplace(ACode, ' ', '', [rfReplaceAll]);
  if (Length(LCode) <> DIGITS) or not IsNumericCode(LCode) then
    Exit;
  try
    LSecret := Base32Decode(ASecret);
  except
    on EConvertError do
      Exit;
  end;
  if Length(LSecret) = 0 then
    Exit;
  if ANowStep < 0 then
    LNow := CurrentStep
  else
    LNow := ANowStep;
  // Every step of the window is computed and compared, matched or not, so the
  // time of the answer says nothing about which one matched.
  for I := -WINDOW to WINDOW do
  begin
    LStep := LNow + I;
    if ConstantTimeEquals(ComputeCode(LSecret, LStep), LCode)
      and (LStep > ALastStep) and not Result then
    begin
      Result := True;
      AMatchedStep := LStep;
    end;
  end;
end;

class function TKTOTP.BuildURI(const AIssuer, AAccount, ASecret: string): string;
var
  LIssuer: string;
begin
  // The label is "Issuer:Account"; the issuer is repeated as a parameter, as
  // the Key Uri Format asks. The colon is the label's separator, so it may not
  // appear inside the two parts.
  LIssuer := StringReplace(AIssuer, ':', ' ', [rfReplaceAll]);
  Result := 'otpauth://totp/' +
    TNetEncoding.URL.Encode(LIssuer).Replace('+', '%20') + ':' +
    TNetEncoding.URL.Encode(StringReplace(AAccount, ':', ' ', [rfReplaceAll])).Replace('+', '%20') +
    '?secret=' + ASecret +
    '&issuer=' + TNetEncoding.URL.Encode(LIssuer).Replace('+', '%20') +
    '&algorithm=SHA1&digits=' + IntToStr(DIGITS) + '&period=' + IntToStr(PERIOD);
end;

class function TKTOTP.RenderQRCodeSVG(const AText: string): string;
var
  LQRCode: TDelphiZXingQRCode;
  LRow, LColumn, LSize: Integer;
  LPath: TStringBuilder;
begin
  LQRCode := TDelphiZXingQRCode.Create;
  try
    LQRCode.Encoding := qrUTF8NoBOM;
    LQRCode.QuietZone := 4;
    LQRCode.Data := AText;
    LSize := LQRCode.Rows;
    LPath := TStringBuilder.Create;
    try
      for LRow := 0 to LQRCode.Rows - 1 do
        for LColumn := 0 to LQRCode.Columns - 1 do
          if LQRCode.IsBlack[LRow, LColumn] then
            LPath.Append('M').Append(LColumn).Append(' ').Append(LRow).Append('h1v1h-1z');
      Result := Format(
        '<svg xmlns="http://www.w3.org/2000/svg" class="kx-qrcode" viewBox="0 0 %d %d" ' +
        'shape-rendering="crispEdges" role="img">' +
        '<rect width="%0:d" height="%1:d" fill="#fff"/>' +
        '<path d="%s" fill="#000"/></svg>', [LQRCode.Columns, LSize, LPath.ToString]);
    finally
      LPath.Free;
    end;
  finally
    LQRCode.Free;
  end;
end;

class function TKTOTP.GenerateRecoveryCodes(const ACount: Integer): TArray<string>;
var
  LBytes: TBytes;
  LCode: string;
  I: Integer;
begin
  SetLength(Result, ACount);
  for I := 0 to ACount - 1 do
  begin
    // 7 random bytes give 12 Base32 characters: the first 10 are used.
    SetLength(LBytes, 7);
    EFSys.GetRandomBytes(LBytes[0], Length(LBytes));
    LCode := Copy(Base32Encode(LBytes), 1, 10);
    Result[I] := Copy(LCode, 1, 5) + '-' + Copy(LCode, 6, 5);
  end;
end;

class function TKTOTP.NormalizeRecoveryCode(const ACode: string): string;
begin
  Result := UpperCase(StringReplace(StringReplace(Trim(ACode), '-', '', [rfReplaceAll]),
    ' ', '', [rfReplaceAll]));
end;

class function TKTOTP.HashRecoveryCode(const ACode: string): string;
begin
  Result := LowerCase(THashSHA2.GetHashString(NormalizeRecoveryCode(ACode)));
end;

class function TKTOTP.HashRecoveryCodes(const ACodes: TArray<string>): string;
var
  I: Integer;
begin
  Result := '';
  for I := 0 to High(ACodes) do
  begin
    if Result <> '' then
      Result := Result + ' ';
    Result := Result + HashRecoveryCode(ACodes[I]);
  end;
end;

class function TKTOTP.ConsumeRecoveryCode(const AHashes, ACode: string;
  out ARemaining: string): Boolean;
var
  LHash: string;
  LParts: TArray<string>;
  I: Integer;
begin
  Result := False;
  ARemaining := '';
  if NormalizeRecoveryCode(ACode) = '' then
    Exit;
  LHash := HashRecoveryCode(ACode);
  LParts := Trim(AHashes).Split([' ', #13, #10, #9], TStringSplitOptions.ExcludeEmpty);
  for I := 0 to High(LParts) do
    if not Result and ConstantTimeEquals(LowerCase(LParts[I]), LHash) then
      Result := True
    else
    begin
      if ARemaining <> '' then
        ARemaining := ARemaining + ' ';
      ARemaining := ARemaining + LParts[I];
    end;
end;

class function TKTOTP.RecoveryCodeCount(const AHashes: string): Integer;
begin
  Result := Length(Trim(AHashes).Split([' ', #13, #10, #9], TStringSplitOptions.ExcludeEmpty));
end;

class function TKTOTP.IsNumericCode(const ACode: string): Boolean;
var
  LChar: Char;
  LHasDigit: Boolean;
begin
  LHasDigit := False;
  for LChar in ACode do
    if CharInSet(LChar, ['0'..'9']) then
      LHasDigit := True
    else if LChar <> ' ' then
      Exit(False);
  Result := LHasDigit;
end;

class function TKTOTP.ConstantTimeEquals(const A, B: string): Boolean;
var
  LDiff: Integer;
  I: Integer;
begin
  LDiff := Length(A) xor Length(B);
  for I := 1 to Length(A) do
    if I <= Length(B) then
      LDiff := LDiff or (Ord(A[I]) xor Ord(B[I]))
    else
      LDiff := LDiff or Ord(A[I]);
  Result := LDiff = 0;
end;

end.
