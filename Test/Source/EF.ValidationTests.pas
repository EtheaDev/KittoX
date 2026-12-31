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
///  The identifier checks of EF.Validation. Only public example values, or
///  values made up for the test: no real person's code.
/// </summary>
unit EF.ValidationTests;

interface

uses
  DUnitX.TestFramework;

type
  [TestFixture]
  TEFValidationTests = class
  public
    [Test]
    procedure NormalizeCodeRemovesBlanksAndRaisesCase;
    [Test]
    procedure TaxCodeOfAPerson;
    [Test]
    procedure TaxCodeWithHomocody;
    [Test]
    procedure TaxCodeOfElevenDigits;
    [Test]
    procedure TaxCodeRefusesWrongStructureAndCheck;
    [Test]
    procedure VATNumber;
    [Test]
    procedure IBAN;
    [Test]
    procedure SdICode;
    [Test]
    procedure SEPACreditorId;
  end;

implementation

uses
  EF.Validation;

{ TEFValidationTests }

procedure TEFValidationTests.NormalizeCodeRemovesBlanksAndRaisesCase;
begin
  Assert.AreEqual('IT60X0542811101000000123456', NormalizeCode(' it60 x054 2811 1010 0000 0123 456 '));
end;

procedure TEFValidationTests.TaxCodeOfAPerson;
begin
  // The usual textbook example.
  Assert.IsTrue(IsValidItalianTaxCode('RSSMRA85T10A562S'));
  Assert.IsTrue(IsValidItalianTaxCode('rssmra85t10a562s'), 'lower case');
  Assert.IsTrue(IsValidItalianTaxCode('RSS MRA 85T10 A562S'), 'blanks');
end;

procedure TEFValidationTests.TaxCodeWithHomocody;
begin
  // The last digit of the town code (2) replaced by N: new check character H.
  Assert.IsTrue(IsValidItalianTaxCode('RSSMRA85T10A56NH'));
  Assert.IsFalse(IsValidItalianTaxCode('RSSMRA85T10A56NS'), 'old check character');
end;

procedure TEFValidationTests.TaxCodeOfElevenDigits;
begin
  Assert.IsTrue(IsValidItalianTaxCode('01234567897'));
  Assert.IsFalse(IsValidItalianTaxCode('01234567890'));
end;

procedure TEFValidationTests.TaxCodeRefusesWrongStructureAndCheck;
begin
  Assert.IsFalse(IsValidItalianTaxCode(''), 'empty');
  Assert.IsFalse(IsValidItalianTaxCode('RSSMRA85T10A562T'), 'check character');
  Assert.IsFalse(IsValidItalianTaxCode('RSSMRA85Z10A562S'), 'month');
  Assert.IsFalse(IsValidItalianTaxCode('RSSMR185T10A562S'), 'digit among the letters');
  Assert.IsFalse(IsValidItalianTaxCode('RSSMRA85T10A562'), '15 characters');
end;

procedure TEFValidationTests.VATNumber;
begin
  Assert.IsTrue(IsValidItalianVATNumber('01234567897'));
  Assert.IsTrue(IsValidItalianVATNumber(' 0123 4567 897 '), 'blanks');
  Assert.IsFalse(IsValidItalianVATNumber('01234567890'), 'check digit');
  Assert.IsFalse(IsValidItalianVATNumber('0123456789'), '10 digits');
  Assert.IsFalse(IsValidItalianVATNumber('0123456789A'), 'letter');
  Assert.IsFalse(IsValidItalianVATNumber('IT01234567897'), 'country prefix');
end;

procedure TEFValidationTests.IBAN;
begin
  Assert.IsTrue(IsValidIBAN('IT60X0542811101000000123456'));
  Assert.IsTrue(IsValidIBAN('IT60 X054 2811 1010 0000 0123 456'), 'blanks');
  Assert.IsTrue(IsValidIBAN('DE89370400440532013000'), 'Germany');
  Assert.IsTrue(IsValidIBAN('GB82WEST12345698765432'), 'United Kingdom');
  Assert.IsFalse(IsValidIBAN('IT61X0542811101000000123456'), 'check digits');
  Assert.IsFalse(IsValidIBAN('IT60X054281110100000012345'), 'Italian, 26 characters');
  Assert.IsFalse(IsValidIBAN('IT60X05428111010000001234-6'), 'punctuation');
  Assert.IsFalse(IsValidIBAN(''), 'empty');
end;

procedure TEFValidationTests.SdICode;
begin
  Assert.IsTrue(IsValidSdICode('0000000'));
  Assert.IsTrue(IsValidSdICode('abc1234'), 'lower case');
  Assert.IsFalse(IsValidSdICode('ABC123'), '6 characters');
  Assert.IsFalse(IsValidSdICode('ABC-123'), 'punctuation');
end;

procedure TEFValidationTests.SEPACreditorId;
begin
  Assert.IsTrue(IsValidSEPACreditorId('IT66ZZZA1B2C3D4E5F6G7H8'));
  // The business code is free: changing it keeps the ID valid.
  Assert.IsTrue(IsValidSEPACreditorId('IT66001A1B2C3D4E5F6G7H8'), 'business code');
  Assert.IsFalse(IsValidSEPACreditorId('IT67ZZZA1B2C3D4E5F6G7H8'), 'check digits');
  Assert.IsFalse(IsValidSEPACreditorId('IT66ZZ'), 'too short');
end;

initialization
  TDUnitX.RegisterTestFixture(TEFValidationTests);

end.
