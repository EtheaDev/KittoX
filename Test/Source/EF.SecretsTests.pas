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
///  EF.Crypto (AES-256-GCM, format "v1:") and EF.Secrets (secrets storage,
///  secrets written in clear).
/// </summary>
unit EF.SecretsTests;

interface

uses
  System.SysUtils,
  DUnitX.TestFramework;

type
  [TestFixture]
  TEFCryptoTests = class
  strict private
    FKey: TBytes;
  public
    [Setup]
    procedure Setup;
    [TearDown]
    procedure TearDown;

    [Test]
    procedure EncryptThenDecryptGivesTheText;
    [Test]
    procedure EmptyTextAndUnicode;
    [Test]
    procedure EveryEncryptionIsDifferent;
    /// <summary>A vector made with another library (Python cryptography):
    /// the format is the one IACondominio already stores.</summary>
    [Test]
    procedure DecryptsAKnownVector;
    [Test]
    procedure AlteredValueIsRefused;
    [Test]
    procedure AnotherKeyIsRefused;
    [Test]
    procedure PlainValueIsRefused;
    [Test]
    procedure DataKeyMustBe32Bytes;
    /// <summary>CNG and OpenSSL agree: what one encrypts the other decrypts
    /// (Windows, with the OpenSSL of Redist).</summary>
    [Test]
    procedure CNGAndOpenSSLAgree;
  end;

  [TestFixture]
  TEFSecretsTests = class
  public
    [Test]
    procedure ExtractNamesSecretsByPath;
    [Test]
    procedure ExtractKeepsCommentsQuotesAndLineEnds;
    [Test]
    procedure MacrosEmptyValuesAndOtherNodesStay;
    [Test]
    procedure ExtraNodeNamesAreExtracted;
    [Test]
    procedure SameNameTwiceGetsASuffix;
    [Test]
    procedure FindPlainSecretSaysWhere;
    [Test]
    procedure FileRoundTrip;
    [Test]
    procedure FileWithAnotherKeyIsRefused;
    [Test]
    procedure FileNotValidIsRefused;
    [Test]
    procedure EnvironmentAlreadySetWins;
  end;

implementation

uses
  System.IOUtils,
  {$IFDEF MSWINDOWS}
  Winapi.Windows,
  {$ENDIF}
  EF.Crypto,
  EF.Secrets;

const
  KNOWN_KEY = 'AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8=';
  KNOWN_VALUE = 'v1:ZGVmZ2hpamtsbW5vYTLDjvbmqxBjGaCmpMCIJAtyqhK6SWy+ClB/CljJ';
  KNOWN_TEXT = 'Città: 42 €';

{ TEFCryptoTests }

procedure TEFCryptoTests.Setup;
begin
  FKey := DecodeDataKey(GenerateDataKey);
end;

procedure TEFCryptoTests.TearDown;
begin
  EFCryptoBackend := cbPlatform;
end;

procedure TEFCryptoTests.EncryptThenDecryptGivesTheText;
var
  LData: string;
begin
  LData := EncryptData('JBSWY3DPEHPK3PXP', FKey);
  Assert.IsTrue(IsEncryptedData(LData), LData);
  Assert.AreEqual('JBSWY3DPEHPK3PXP', DecryptData(LData, FKey));
end;

procedure TEFCryptoTests.EmptyTextAndUnicode;
begin
  Assert.AreEqual('', DecryptData(EncryptData('', FKey), FKey), 'empty');
  Assert.AreEqual(KNOWN_TEXT, DecryptData(EncryptData(KNOWN_TEXT, FKey), FKey), 'unicode');
end;

procedure TEFCryptoTests.EveryEncryptionIsDifferent;
begin
  Assert.AreNotEqual(EncryptData('same', FKey), EncryptData('same', FKey));
end;

procedure TEFCryptoTests.DecryptsAKnownVector;
begin
  Assert.AreEqual(KNOWN_TEXT, DecryptData(KNOWN_VALUE, DecodeDataKey(KNOWN_KEY)));
end;

procedure TEFCryptoTests.AlteredValueIsRefused;
var
  LData: string;
  I: Integer;
begin
  LData := EncryptData('a secret', FKey);
  // One character of the tag changed (never the padding at the end).
  I := Length(EF_ENCRYPTED_DATA_PREFIX) + 20;
  if LData[I] = 'A' then
    LData[I] := 'B'
  else
    LData[I] := 'A';
  Assert.WillRaise(
    procedure
    begin
      DecryptData(LData, FKey);
    end, EEFCryptoError);
end;

procedure TEFCryptoTests.AnotherKeyIsRefused;
var
  LData: string;
  LOther: TBytes;
begin
  LData := EncryptData('a secret', FKey);
  LOther := DecodeDataKey(GenerateDataKey);
  Assert.WillRaise(
    procedure
    begin
      DecryptData(LData, LOther);
    end, EEFCryptoError);
end;

procedure TEFCryptoTests.PlainValueIsRefused;
begin
  Assert.IsFalse(IsEncryptedData('JBSWY3DPEHPK3PXP'));
  Assert.WillRaise(
    procedure
    begin
      DecryptData('JBSWY3DPEHPK3PXP', FKey);
    end, EEFCryptoError);
  Assert.WillRaise(
    procedure
    begin
      DecryptData('v1:short', FKey);
    end, EEFCryptoError, 'too short');
end;

procedure TEFCryptoTests.DataKeyMustBe32Bytes;
begin
  Assert.WillRaise(
    procedure
    begin
      DecodeDataKey('');
    end, EEFCryptoError, 'empty');
  Assert.WillRaise(
    procedure
    begin
      DecodeDataKey('AAECAwQFBgcICQoLDA0ODw==');
    end, EEFCryptoError, '16 bytes');
end;

procedure TEFCryptoTests.CNGAndOpenSSLAgree;
var
  LByCNG, LByOpenSSL: string;
  {$IFDEF MSWINDOWS}
  LDir: string;
  {$ENDIF}
begin
  {$IFDEF MSWINDOWS}
  // Test\Bin\<Platform>\<Config>\ -> Redist\OpenSSL\<Platform>
  LDir := TPath.GetFullPath(TPath.Combine(ExtractFilePath(ParamStr(0)),
    {$IFDEF WIN64}'..\..\..\..\Redist\OpenSSL\Win64'{$ELSE}'..\..\..\..\Redist\OpenSSL\Win32'{$ENDIF}));
  SetDllDirectory(PChar(LDir));
  {$ENDIF}
  if not IsOpenSSLAvailable then
  begin
    Assert.Pass('OpenSSL (libcrypto) not available here: nothing to compare.');
    Exit;
  end;
  EFCryptoBackend := cbOpenSSL;
  Assert.AreEqual(KNOWN_TEXT, DecryptData(KNOWN_VALUE, DecodeDataKey(KNOWN_KEY)), 'OpenSSL reads the vector');
  LByOpenSSL := EncryptData(KNOWN_TEXT, FKey);
  Assert.WillRaise(
    procedure
    var
      LAltered: string;
    begin
      LAltered := LByOpenSSL;
      if LAltered[24] = 'A' then
        LAltered[24] := 'B'
      else
        LAltered[24] := 'A';
      DecryptData(LAltered, FKey);
    end, EEFCryptoError, 'OpenSSL refuses an altered value');
  EFCryptoBackend := cbPlatform;
  LByCNG := EncryptData(KNOWN_TEXT, FKey);
  Assert.AreEqual(KNOWN_TEXT, DecryptData(LByOpenSSL, FKey), 'platform reads OpenSSL');
  EFCryptoBackend := cbOpenSSL;
  Assert.AreEqual(KNOWN_TEXT, DecryptData(LByCNG, FKey), 'OpenSSL reads platform');
end;

{ TEFSecretsTests }

const
  CONFIG_TEXT =
    'AppTitle: Test'#13#10 +
    'Databases:'#13#10 +
    '  Main: FD'#13#10 +
    '    Connection:'#13#10 +
    '      User_Name: SA'#13#10 +
    '      Password: masterkey'#13#10 +
    '  Other: FD'#13#10 +
    '    Connection:'#13#10 +
    '      Password: ''it''''s'' # the other one'#13#10 +
    'Auth: DB'#13#10 +
    '  PassepartoutPassword: password'#13#10 +
    '  IsClearPassword: False'#13#10 +
    'HelpChat:'#13#10 +
    '  ApiKey: %MY_KEY%'#13#10 +
    '  Token:'#13#10;

procedure TEFSecretsTests.ExtractNamesSecretsByPath;
var
  LSecrets: TEFSecrets;
  LNew: string;
begin
  LSecrets := ExtractPlainSecrets(CONFIG_TEXT, '', 'MyApp', LNew);
  Assert.AreEqual<Integer>(2, Length(LSecrets));
  Assert.AreEqual('MYAPP_DATABASES_MAIN_CONNECTION_PASSWORD', LSecrets[0].Name);
  Assert.AreEqual('masterkey', LSecrets[0].Value);
  Assert.AreEqual('MYAPP_DATABASES_OTHER_CONNECTION_PASSWORD', LSecrets[1].Name);
  Assert.AreEqual('it''s', LSecrets[1].Value, 'single quotes');
  Assert.IsTrue(LNew.Contains('      Password: %MYAPP_DATABASES_MAIN_CONNECTION_PASSWORD%'#13#10), LNew);
end;

procedure TEFSecretsTests.ExtractKeepsCommentsQuotesAndLineEnds;
var
  LNew: string;
begin
  ExtractPlainSecrets(CONFIG_TEXT, '', 'MyApp', LNew);
  Assert.IsTrue(LNew.Contains('      Password: %MYAPP_DATABASES_OTHER_CONNECTION_PASSWORD% # the other one'#13#10), LNew);
  Assert.AreEqual(CONFIG_TEXT.Replace('masterkey', '%MYAPP_DATABASES_MAIN_CONNECTION_PASSWORD%')
    .Replace('''it''''s''', '%MYAPP_DATABASES_OTHER_CONNECTION_PASSWORD%'), LNew, 'nothing else changes');
  ExtractPlainSecrets('A:'#10'  Password: x'#10, '', '', LNew);
  Assert.AreEqual('A:'#10'  Password: %A_PASSWORD%'#10, LNew, 'LF only, no prefix');
end;

procedure TEFSecretsTests.MacrosEmptyValuesAndOtherNodesStay;
var
  LNew: string;
  LText: string;
begin
  LText := 'Password: %DB%'#10'Token:'#10'Key: # later'#10'PassepartoutPassword: p'#10 +
    'ValidatePassword:'#10'  RegEx: .{8,}'#10'Secret: |'#10'  multi'#10'Password: pre%X%'#10'SigningKey: env:MY_JWT_KEY'#10;
  Assert.AreEqual<Integer>(0, Length(ExtractPlainSecrets(LText, '', 'A', LNew)));
  Assert.AreEqual(LText, LNew);
end;

procedure TEFSecretsTests.ExtraNodeNamesAreExtracted;
var
  LNew: string;
begin
  Assert.AreEqual<Integer>(0, Length(ExtractPlainSecrets('ChiaveApi: abc', '', 'A', LNew)), 'not declared');
  Assert.AreEqual<Integer>(1, Length(ExtractPlainSecrets('ChiaveApi: abc', 'ChiaveApi, Pin', 'A', LNew)), 'declared');
  Assert.AreEqual('ChiaveApi: %A_CHIAVEAPI%', LNew);
end;

procedure TEFSecretsTests.SameNameTwiceGetsASuffix;
var
  LSecrets: TEFSecrets;
  LNew: string;
begin
  LSecrets := ExtractPlainSecrets('A-B:'#10'  Key: 1'#10'A_B:'#10'  Key: 2'#10, '', '', LNew);
  Assert.AreEqual('A_B_KEY', LSecrets[0].Name);
  Assert.AreEqual('A_B_KEY_2', LSecrets[1].Name);
  LSecrets := ExtractPlainSecrets('Key: 1', '', '1st', LNew);
  Assert.AreEqual('KX_1ST_KEY', LSecrets[0].Name, 'starts with a letter');
end;

procedure TEFSecretsTests.FindPlainSecretSaysWhere;
var
  LLine: Integer;
  LPath: string;
begin
  Assert.IsTrue(FindPlainSecret(CONFIG_TEXT, '', LLine, LPath));
  Assert.AreEqual(6, LLine);
  Assert.AreEqual('Databases/Main/Connection/Password', LPath);
  Assert.IsFalse(FindPlainSecret('Password: %X%', '', LLine, LPath));
end;

function TempFile: string;
begin
  Result := TPath.Combine(TPath.GetTempPath, 'KittoXSecretsTest.dat');
end;

function MakeSecrets(const ANames, AValues: array of string): TEFSecrets;
var
  I: Integer;
begin
  SetLength(Result, Length(ANames));
  for I := 0 to High(ANames) do
  begin
    Result[I].Name := ANames[I];
    Result[I].Value := AValues[I];
  end;
end;

procedure TEFSecretsTests.FileRoundTrip;
var
  LKey: TBytes;
  LRead: TEFSecrets;
begin
  LKey := DecodeDataKey(GenerateDataKey);
  WriteSecretsFile(TempFile, MakeSecrets(['KX_T_A', 'KX_T_B'], ['pass word €', 'x=y']), LKey);
  try
    Assert.IsFalse(TFile.ReadAllText(TempFile).Contains('pass word'), 'encrypted');
    LRead := ReadSecretsFile(TempFile, LKey);
    Assert.AreEqual<Integer>(2, Length(LRead));
    Assert.AreEqual('KX_T_A', LRead[0].Name);
    Assert.AreEqual('pass word €', LRead[0].Value);
    Assert.AreEqual('x=y', LRead[1].Value);
  finally
    TFile.Delete(TempFile);
  end;
end;

procedure TEFSecretsTests.FileWithAnotherKeyIsRefused;
begin
  WriteSecretsFile(TempFile, MakeSecrets(['KX_T_A'], ['a']), DecodeDataKey(GenerateDataKey));
  try
    Assert.WillRaise(
      procedure
      begin
        ReadSecretsFile(TempFile, DecodeDataKey(GenerateDataKey));
      end, EEFSecretsError);
  finally
    TFile.Delete(TempFile);
  end;
end;

procedure TEFSecretsTests.FileNotValidIsRefused;
var
  LKey: TBytes;
begin
  LKey := DecodeDataKey(GenerateDataKey);
  try
    TFile.WriteAllText(TempFile, 'lower=' + EncryptData('x', LKey) + #13#10, TEncoding.UTF8);
    Assert.WillRaise(
      procedure
      begin
        ReadSecretsFile(TempFile, LKey);
      end, EEFSecretsError, 'name');
    TFile.WriteAllText(TempFile, 'NO_EQUAL_SIGN'#13#10, TEncoding.UTF8);
    Assert.WillRaise(
      procedure
      begin
        ReadSecretsFile(TempFile, LKey);
      end, EEFSecretsError, 'line');
    TFile.WriteAllText(TempFile, 'A=' + EncryptData('x', LKey) + #13#10'A=' + EncryptData('y', LKey) + #13#10, TEncoding.UTF8);
    Assert.WillRaise(
      procedure
      begin
        ReadSecretsFile(TempFile, LKey);
      end, EEFSecretsError, 'twice');
    Assert.WillRaise(
      procedure
      begin
        WriteSecretsFile(TempFile, MakeSecrets(['bad name'], ['x']), LKey);
      end, EEFSecretsError, 'write a bad name');
  finally
    if TFile.Exists(TempFile) then
      TFile.Delete(TempFile);
  end;
end;

procedure TEFSecretsTests.EnvironmentAlreadySetWins;
begin
  SetProcessEnvironmentVariable('KX_T_SET', 'machine');
  try
    Assert.AreEqual<Integer>(1, PutSecretsInEnvironment(MakeSecrets(['KX_T_SET', 'KX_T_NEW'], ['file', 'new'])));
    Assert.AreEqual('machine', GetEnvironmentVariable('KX_T_SET'));
    Assert.AreEqual('new', GetEnvironmentVariable('KX_T_NEW'));
  finally
    SetProcessEnvironmentVariable('KX_T_SET', '');
    SetProcessEnvironmentVariable('KX_T_NEW', '');
  end;
end;

initialization
  TDUnitX.RegisterTestFixture(TEFCryptoTests);
  TDUnitX.RegisterTestFixture(TEFSecretsTests);

end.
