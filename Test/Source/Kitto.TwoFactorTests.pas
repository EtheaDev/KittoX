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
///  Second authentication factor: the TOTP primitives against the test
///  vectors of RFC 6238 and RFC 4648, the one-step window, the refusal of a
///  code already used, the recovery codes; and the two-factor members of
///  TKAuthenticator on an in-memory store (no database, no session).
/// </summary>
unit Kitto.TwoFactorTests;

interface

uses
  System.SysUtils,
  DUnitX.TestFramework,
  EF.Tree,
  Kitto.Auth;

type
  [TestFixture]
  TKTOTPTests = class
  public
    /// <summary>RFC 4648, section 10.</summary>
    [Test]
    procedure Base32MatchesTheRFCVectors;
    [Test]
    procedure Base32DecodeIgnoresCaseSpacesAndPadding;
    [Test]
    procedure Base32DecodeRefusesForeignCharacters;
    /// <summary>RFC 6238, appendix B (SHA-1, 8 digits).</summary>
    [Test]
    procedure ComputeCodeMatchesTheRFC6238Vectors;
    [Test]
    procedure GeneratedSecretsAre20RandomBytes;
    [Test]
    procedure VerifyAcceptsOneStepEitherSide;
    [Test]
    procedure VerifyRefusesTwoStepsAway;
    [Test]
    procedure VerifyRefusesACodeAlreadyUsed;
    [Test]
    procedure VerifyRefusesMalformedCodes;
    [Test]
    procedure RecoveryCodesAreSpentOnce;
    [Test]
    procedure RecoveryCodesIgnoreCaseAndDashes;
    [Test]
    procedure RecoveryHashesMayBeOnePerLine;
    [Test]
    procedure URIHasTheKeyUriFormat;
    [Test]
    procedure QRCodeIsAnSVG;
  end;

  /// <summary>A classic authenticator whose second factor lives in fields.</summary>
  TKMemoryTwoFactorAuthenticator = class(TKClassicAuthenticator)
  public
    Data: TKTwoFactorData;
    HasUser: Boolean;
    Writes: Integer;
  protected
    function InternalAuthenticate(const AAuthData: TEFNode): Boolean; override;
    function ReadTwoFactorData(const AUserName: string;
      out AData: TKTwoFactorData): Boolean; override;
    procedure WriteTwoFactorData(const AUserName: string;
      const AData: TKTwoFactorData); override;
    function EncryptTwoFactorSecret(const ASecret: string): string; override;
  public
    function SupportsTwoFactor: Boolean; override;
    procedure ResetPassword(const AParams: TEFNode); override;
    function IsPasswordMatching(const ASuppliedPasswordHash: string;
      const AStoredPasswordHash: string): Boolean; override;
  end;

  [TestFixture]
  TKAuthenticatorTwoFactorTests = class
  private
    FAuth: TKMemoryTwoFactorAuthenticator;
  public
    [Setup]
    procedure Setup;
    [TearDown]
    procedure TearDown;
    [Test]
    procedure ModeDefaultsToNone;
    [Test]
    procedure ModeIsNoneWithoutStorage;
    [Test]
    procedure UnknownModeIsRefused;
    [Test]
    procedure EnableNeedsACodeOfTheSecret;
    [Test]
    procedure EnableSpendsItsCodeAndStoresHashes;
    [Test]
    procedure VerifyAcceptsARecoveryCodeOnce;
    [Test]
    procedure DisableClearsEverything;
    [Test]
    procedure RenewReplacesTheRecoveryCodes;
  end;

implementation

uses
  System.DateUtils,
  Kitto.Auth.TOTP;

function AsciiBytes(const AText: string): TBytes;
begin
  Result := TEncoding.ASCII.GetBytes(AText);
end;

{ TKTOTPTests }

procedure TKTOTPTests.Base32MatchesTheRFCVectors;
begin
  Assert.AreEqual('', TKTOTP.Base32Encode(AsciiBytes('')));
  Assert.AreEqual('MY', TKTOTP.Base32Encode(AsciiBytes('f')));
  Assert.AreEqual('MZXQ', TKTOTP.Base32Encode(AsciiBytes('fo')));
  Assert.AreEqual('MZXW6', TKTOTP.Base32Encode(AsciiBytes('foo')));
  Assert.AreEqual('MZXW6YQ', TKTOTP.Base32Encode(AsciiBytes('foob')));
  Assert.AreEqual('MZXW6YTB', TKTOTP.Base32Encode(AsciiBytes('fooba')));
  Assert.AreEqual('MZXW6YTBOI', TKTOTP.Base32Encode(AsciiBytes('foobar')));
  Assert.AreEqual('foobar', TEncoding.ASCII.GetString(TKTOTP.Base32Decode('MZXW6YTBOI')));
end;

procedure TKTOTPTests.Base32DecodeIgnoresCaseSpacesAndPadding;
begin
  Assert.AreEqual('foobar', TEncoding.ASCII.GetString(TKTOTP.Base32Decode('mzxw 6ytb-oi======')));
end;

procedure TKTOTPTests.Base32DecodeRefusesForeignCharacters;
begin
  Assert.WillRaise(
    procedure
    begin
      TKTOTP.Base32Decode('MZXW1');
    end, EConvertError);
end;

procedure TKTOTPTests.ComputeCodeMatchesTheRFC6238Vectors;
var
  LSecret: TBytes;
begin
  LSecret := AsciiBytes('12345678901234567890');
  Assert.AreEqual('94287082', TKTOTP.ComputeCode(LSecret, TKTOTP.StepOf(59), 8));
  Assert.AreEqual('07081804', TKTOTP.ComputeCode(LSecret, TKTOTP.StepOf(1111111109), 8));
  Assert.AreEqual('14050471', TKTOTP.ComputeCode(LSecret, TKTOTP.StepOf(1111111111), 8));
  Assert.AreEqual('89005924', TKTOTP.ComputeCode(LSecret, TKTOTP.StepOf(1234567890), 8));
  Assert.AreEqual('69279037', TKTOTP.ComputeCode(LSecret, TKTOTP.StepOf(2000000000), 8));
  Assert.AreEqual('65353130', TKTOTP.ComputeCode(LSecret, TKTOTP.StepOf(20000000000), 8));
  // Six digits: the last six of the same value.
  Assert.AreEqual('287082', TKTOTP.ComputeCode(LSecret, TKTOTP.StepOf(59)));
end;

procedure TKTOTPTests.GeneratedSecretsAre20RandomBytes;
var
  LA, LB: string;
begin
  LA := TKTOTP.GenerateSecret;
  LB := TKTOTP.GenerateSecret;
  Assert.AreEqual(32, Length(LA), LA);
  Assert.AreEqual(20, Integer(Length(TKTOTP.Base32Decode(LA))));
  Assert.AreNotEqual(LA, LB);
end;

procedure TKTOTPTests.VerifyAcceptsOneStepEitherSide;
var
  LSecret: string;
  LRaw: TBytes;
  LStep: Int64;
begin
  LSecret := TKTOTP.GenerateSecret;
  LRaw := TKTOTP.Base32Decode(LSecret);
  Assert.IsTrue(TKTOTP.VerifyCode(LSecret, TKTOTP.ComputeCode(LRaw, 1000), 0, LStep, 1000));
  Assert.AreEqual(Int64(1000), LStep);
  Assert.IsTrue(TKTOTP.VerifyCode(LSecret, TKTOTP.ComputeCode(LRaw, 999), 0, LStep, 1000));
  Assert.AreEqual(Int64(999), LStep);
  Assert.IsTrue(TKTOTP.VerifyCode(LSecret, TKTOTP.ComputeCode(LRaw, 1001), 0, LStep, 1000));
  Assert.AreEqual(Int64(1001), LStep);
end;

procedure TKTOTPTests.VerifyRefusesTwoStepsAway;
var
  LSecret: string;
  LRaw: TBytes;
  LStep: Int64;
begin
  LSecret := TKTOTP.GenerateSecret;
  LRaw := TKTOTP.Base32Decode(LSecret);
  Assert.IsFalse(TKTOTP.VerifyCode(LSecret, TKTOTP.ComputeCode(LRaw, 998), 0, LStep, 1000));
  Assert.IsFalse(TKTOTP.VerifyCode(LSecret, TKTOTP.ComputeCode(LRaw, 1002), 0, LStep, 1000));
end;

procedure TKTOTPTests.VerifyRefusesACodeAlreadyUsed;
var
  LSecret, LCode: string;
  LStep: Int64;
begin
  LSecret := TKTOTP.GenerateSecret;
  LCode := TKTOTP.ComputeCode(TKTOTP.Base32Decode(LSecret), 1000);
  Assert.IsTrue(TKTOTP.VerifyCode(LSecret, LCode, 0, LStep, 1000));
  // The stored last step is now 1000: the same code is refused...
  Assert.IsFalse(TKTOTP.VerifyCode(LSecret, LCode, LStep, LStep, 1000));
  // ...and so is the one of the step before, still inside the window.
  Assert.IsFalse(TKTOTP.VerifyCode(LSecret,
    TKTOTP.ComputeCode(TKTOTP.Base32Decode(LSecret), 999), 1000, LStep, 1000));
end;

procedure TKTOTPTests.VerifyRefusesMalformedCodes;
var
  LSecret, LCode: string;
  LStep: Int64;
begin
  LSecret := TKTOTP.GenerateSecret;
  LCode := TKTOTP.ComputeCode(TKTOTP.Base32Decode(LSecret), 1000);
  Assert.IsFalse(TKTOTP.VerifyCode(LSecret, '', 0, LStep, 1000));
  Assert.IsFalse(TKTOTP.VerifyCode(LSecret, Copy(LCode, 1, 5), 0, LStep, 1000));
  Assert.IsFalse(TKTOTP.VerifyCode(LSecret, LCode + '0', 0, LStep, 1000));
  Assert.IsFalse(TKTOTP.VerifyCode('not base32!', LCode, 0, LStep, 1000));
  Assert.IsFalse(TKTOTP.VerifyCode('', LCode, 0, LStep, 1000));
  // Spaces are allowed: "123 456" as the apps show it.
  Assert.IsTrue(TKTOTP.VerifyCode(LSecret, Copy(LCode, 1, 3) + ' ' + Copy(LCode, 4, 3), 0, LStep, 1000));
end;

procedure TKTOTPTests.RecoveryCodesAreSpentOnce;
var
  LCodes: TArray<string>;
  LHashes, LRemaining, LAgain: string;
begin
  LCodes := TKTOTP.GenerateRecoveryCodes;
  Assert.AreEqual(TKTOTP.RECOVERY_CODE_COUNT, Integer(Length(LCodes)));
  Assert.AreEqual(11, Length(LCodes[0]), LCodes[0]);
  LHashes := TKTOTP.HashRecoveryCodes(LCodes);
  Assert.IsFalse(LHashes.Contains(LCodes[0]), 'the codes are not stored in clear');
  Assert.IsTrue(TKTOTP.ConsumeRecoveryCode(LHashes, LCodes[3], LRemaining));
  Assert.AreEqual(TKTOTP.RECOVERY_CODE_COUNT - 1, TKTOTP.RecoveryCodeCount(LRemaining));
  Assert.IsFalse(TKTOTP.ConsumeRecoveryCode(LRemaining, LCodes[3], LAgain));
  Assert.IsFalse(TKTOTP.ConsumeRecoveryCode(LHashes, 'AAAAA-AAAAA', LAgain));
end;

procedure TKTOTPTests.RecoveryCodesIgnoreCaseAndDashes;
var
  LCodes: TArray<string>;
  LRemaining: string;
begin
  LCodes := TKTOTP.GenerateRecoveryCodes(1);
  Assert.IsTrue(TKTOTP.ConsumeRecoveryCode(TKTOTP.HashRecoveryCodes(LCodes),
    ' ' + LowerCase(StringReplace(LCodes[0], '-', '', [])) + ' ', LRemaining));
  Assert.AreEqual('', LRemaining);
end;

procedure TKTOTPTests.RecoveryHashesMayBeOnePerLine;
var
  LCodes: TArray<string>;
  LRemaining: string;
begin
  LCodes := TKTOTP.GenerateRecoveryCodes(2);
  Assert.IsTrue(TKTOTP.ConsumeRecoveryCode(TKTOTP.HashRecoveryCode(LCodes[0]) + sLineBreak +
    TKTOTP.HashRecoveryCode(LCodes[1]), LCodes[1], LRemaining));
  Assert.AreEqual(TKTOTP.HashRecoveryCode(LCodes[0]), LRemaining);
end;

procedure TKTOTPTests.URIHasTheKeyUriFormat;
begin
  Assert.AreEqual('otpauth://totp/My%20App:mario?secret=ABC&issuer=My%20App' +
    '&algorithm=SHA1&digits=6&period=30', TKTOTP.BuildURI('My App', 'mario', 'ABC'));
end;

procedure TKTOTPTests.QRCodeIsAnSVG;
var
  LSvg: string;
begin
  LSvg := TKTOTP.RenderQRCodeSVG('otpauth://totp/A:b?secret=ABC');
  Assert.StartsWith('<svg ', LSvg);
  Assert.EndsWith('</svg>', LSvg);
  Assert.Contains(LSvg, 'h1v1h-1z');
end;

{ TKMemoryTwoFactorAuthenticator }

function TKMemoryTwoFactorAuthenticator.SupportsTwoFactor: Boolean;
begin
  Result := True;
end;

function TKMemoryTwoFactorAuthenticator.InternalAuthenticate(const AAuthData: TEFNode): Boolean;
begin
  Result := False;
end;

procedure TKMemoryTwoFactorAuthenticator.ResetPassword(const AParams: TEFNode);
begin
end;

function TKMemoryTwoFactorAuthenticator.IsPasswordMatching(const ASuppliedPasswordHash,
  AStoredPasswordHash: string): Boolean;
begin
  Result := False;
end;

function TKMemoryTwoFactorAuthenticator.ReadTwoFactorData(const AUserName: string;
  out AData: TKTwoFactorData): Boolean;
begin
  Result := HasUser;
  AData := Data;
  // As a real store does: what was written encrypted is read back decrypted.
  if AData.Secret.StartsWith('enc:') then
    AData.Secret := AData.Secret.Substring(4);
end;

procedure TKMemoryTwoFactorAuthenticator.WriteTwoFactorData(const AUserName: string;
  const AData: TKTwoFactorData);
begin
  Data := AData;
  if Data.Secret <> '' then
    Data.Secret := EncryptTwoFactorSecret(Data.Secret);
  Inc(Writes);
end;

function TKMemoryTwoFactorAuthenticator.EncryptTwoFactorSecret(const ASecret: string): string;
begin
  Result := 'enc:' + ASecret;
end;

{ TKAuthenticatorTwoFactorTests }

procedure TKAuthenticatorTwoFactorTests.Setup;
begin
  FAuth := TKMemoryTwoFactorAuthenticator.Create;
  FAuth.HasUser := True;
end;

procedure TKAuthenticatorTwoFactorTests.TearDown;
begin
  FreeAndNil(FAuth);
end;

procedure TKAuthenticatorTwoFactorTests.ModeDefaultsToNone;
begin
  Assert.AreEqual(Ord(tfmNone), Ord(FAuth.TwoFactorMode));
  FAuth.Config.SetString('TwoFactor', 'Required');
  Assert.AreEqual(Ord(tfmRequired), Ord(FAuth.TwoFactorMode));
  FAuth.Config.SetString('TwoFactor', 'optional');
  Assert.AreEqual(Ord(tfmOptional), Ord(FAuth.TwoFactorMode));
end;

procedure TKAuthenticatorTwoFactorTests.ModeIsNoneWithoutStorage;
var
  LNull: TKNullAuthenticator;
begin
  LNull := TKNullAuthenticator.Create;
  try
    LNull.Config.SetString('TwoFactor', 'Required');
    Assert.AreEqual(Ord(tfmNone), Ord(LNull.TwoFactorMode));
  finally
    LNull.Free;
  end;
end;

procedure TKAuthenticatorTwoFactorTests.UnknownModeIsRefused;
begin
  FAuth.Config.SetString('TwoFactor', 'Always');
  Assert.WillRaise(
    procedure
    begin
      FAuth.TwoFactorMode;
    end);
end;

procedure TKAuthenticatorTwoFactorTests.EnableNeedsACodeOfTheSecret;
var
  LSecret: string;
  LCodes: TArray<string>;
begin
  LSecret := TKTOTP.GenerateSecret;
  Assert.IsFalse(FAuth.EnableTwoFactor('mario', LSecret, 'abcdef', LCodes));
  Assert.IsFalse(FAuth.EnableTwoFactor('mario', '', '123456', LCodes));
  Assert.AreEqual(0, FAuth.Writes);
  Assert.IsFalse(FAuth.IsTwoFactorEnabledFor('mario'));
end;

procedure TKAuthenticatorTwoFactorTests.EnableSpendsItsCodeAndStoresHashes;
var
  LSecret, LCode: string;
  LCodes: TArray<string>;
begin
  LSecret := TKTOTP.GenerateSecret;
  LCode := TKTOTP.ComputeCode(TKTOTP.Base32Decode(LSecret), TKTOTP.CurrentStep);
  Assert.IsTrue(FAuth.EnableTwoFactor('mario', LSecret, LCode, LCodes));
  Assert.AreEqual(TKTOTP.RECOVERY_CODE_COUNT, Integer(Length(LCodes)));
  Assert.IsTrue(FAuth.IsTwoFactorEnabledFor('mario'));
  Assert.AreEqual('enc:' + LSecret, FAuth.Data.Secret, 'stored through EncryptTwoFactorSecret');
  Assert.IsFalse(FAuth.Data.RecoveryCodes.Contains(LCodes[0]), 'recovery codes stored as hashes');
  // The code of the activation does not open a login.
  Assert.IsFalse(FAuth.VerifySecondFactor('mario', LCode));
end;

procedure TKAuthenticatorTwoFactorTests.VerifyAcceptsARecoveryCodeOnce;
var
  LSecret: string;
  LCodes: TArray<string>;
begin
  LSecret := TKTOTP.GenerateSecret;
  Assert.IsTrue(FAuth.EnableTwoFactor('mario', LSecret,
    TKTOTP.ComputeCode(TKTOTP.Base32Decode(LSecret), TKTOTP.CurrentStep), LCodes));
  Assert.IsTrue(FAuth.VerifySecondFactor('mario', LCodes[0]));
  Assert.IsFalse(FAuth.VerifySecondFactor('mario', LCodes[0]));
  Assert.AreEqual(TKTOTP.RECOVERY_CODE_COUNT - 1, FAuth.TwoFactorRecoveryCodeCount('mario'));
  Assert.IsFalse(FAuth.VerifySecondFactor('mario', ''));
end;

procedure TKAuthenticatorTwoFactorTests.DisableClearsEverything;
var
  LSecret: string;
  LCodes: TArray<string>;
begin
  LSecret := TKTOTP.GenerateSecret;
  Assert.IsTrue(FAuth.EnableTwoFactor('mario', LSecret,
    TKTOTP.ComputeCode(TKTOTP.Base32Decode(LSecret), TKTOTP.CurrentStep), LCodes));
  FAuth.DisableTwoFactor('mario');
  Assert.IsFalse(FAuth.IsTwoFactorEnabledFor('mario'));
  Assert.AreEqual('', FAuth.Data.RecoveryCodes);
  Assert.IsFalse(FAuth.VerifySecondFactor('mario', LCodes[1]));
end;

procedure TKAuthenticatorTwoFactorTests.RenewReplacesTheRecoveryCodes;
var
  LSecret: string;
  LOld, LNew: TArray<string>;
begin
  LSecret := TKTOTP.GenerateSecret;
  Assert.IsTrue(FAuth.EnableTwoFactor('mario', LSecret,
    TKTOTP.ComputeCode(TKTOTP.Base32Decode(LSecret), TKTOTP.CurrentStep), LOld));
  LNew := FAuth.RenewTwoFactorRecoveryCodes('mario');
  Assert.IsFalse(FAuth.VerifySecondFactor('mario', LOld[0]));
  Assert.IsTrue(FAuth.VerifySecondFactor('mario', LNew[0]));
end;

initialization
  TDUnitX.RegisterTestFixture(TKTOTPTests);
  TDUnitX.RegisterTestFixture(TKAuthenticatorTwoFactorTests);

end.
