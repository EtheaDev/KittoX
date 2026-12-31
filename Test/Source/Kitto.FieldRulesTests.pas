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
///  The declarative field rules the server enforces on a record being saved
///  (Kitto.Rules: ValidateFieldValue and ApplyFieldCaseRules, called by
///  TKViewTableRecord.ApplyFieldRules): IsRequired, MinValue, MaxValue,
///  MinLength, MaxLength, AllowedValues and the case rules. The form declares
///  the same constraints on its inputs, but only a browser honours those.
///
///  No database and no running application: the functions take the value, the
///  rules node and the allowed values.
/// </summary>
unit Kitto.FieldRulesTests;

interface

uses
  DUnitX.TestFramework,
  EF.Types,
  Kitto.Metadata.Models;

type
  [TestFixture]
  TKFieldRulesTests = class
  strict private
    FRules: TKRules;
    function Check(const AValue: Variant; const AIsRequired: Boolean = False): string;
    function Allowed(const AValue: Variant): string;
  public
    [Setup]
    procedure Setup;
    [TearDown]
    procedure TearDown;

    [Test]
    procedure Required_RejectsNullEmptyAndBlanks;
    [Test]
    procedure Required_AcceptsZeroAndFalse;
    [Test]
    procedure NotRequired_EmptySkipsEveryOtherRule;
    [Test]
    procedure NoRules_AcceptsAnything;

    [Test]
    procedure MaxValue_RejectsAbove_AcceptsLimit;
    [Test]
    procedure MinValue_RejectsBelow_AcceptsLimit;
    [Test]
    procedure MinMaxValue_DecimalLimit;
    [Test]
    procedure MinMaxValue_IgnoredForStrings;

    [Test]
    procedure MaxLength_RejectsLonger;
    [Test]
    procedure MinLength_RejectsShorter;

    [Test]
    procedure AllowedValues_RejectsUnknown;
    [Test]
    procedure AllowedValues_AcceptsKnown_IgnoringPadding;
    [Test]
    procedure AllowedValues_EmptyValueIsNotChecked;

    [Test]
    procedure Case_ForceUpperCase;
    [Test]
    procedure Case_ForceLowerCase;
    [Test]
    procedure Case_ForceCamelCaps_FirstLetterOfEachWord;
    [Test]
    procedure Case_NoRules_LeavesValueAlone;

    [Test]
    procedure Identifier_RefusesAnInvalidValue;
    [Test]
    procedure Identifier_AcceptsAValidOneAndEmpty;
    [Test]
    procedure Identifier_ErrorMessageReplacesTheMessage;
    [Test]
    procedure Identifier_NormalizesTheValue;
  end;

implementation

uses
  System.SysUtils,
  System.Variants,
  Kitto.Rules;

const
  FIELD = 'Discount';

{ TKFieldRulesTests }

procedure TKFieldRulesTests.Setup;
begin
  FRules := TKRules.Create('Rules');
end;

procedure TKFieldRulesTests.TearDown;
begin
  FreeAndNil(FRules);
end;

function TKFieldRulesTests.Check(const AValue: Variant; const AIsRequired: Boolean): string;
begin
  Result := ValidateFieldValue(FIELD, AValue, AIsRequired, FRules, nil);
end;

function TKFieldRulesTests.Allowed(const AValue: Variant): string;
var
  LPairs: TEFPairs;
begin
  SetLength(LPairs, 3);
  LPairs[0] := TEFPair.Create('S', 'Yes');
  LPairs[1] := TEFPair.Create('N', 'No');
  LPairs[2] := TEFPair.Create(' ', 'Unknown');
  Result := ValidateFieldValue(FIELD, AValue, False, nil, LPairs);
end;

procedure TKFieldRulesTests.Required_RejectsNullEmptyAndBlanks;
begin
  Assert.AreEqual('Discount is required.', Check(Null, True), 'null');
  Assert.AreEqual('Discount is required.', Check('', True), 'empty string');
  Assert.AreEqual('Discount is required.', Check('   ', True), 'blanks');
  Assert.AreEqual('Discount is required.', Check(Unassigned, True), 'unassigned');
end;

procedure TKFieldRulesTests.Required_AcceptsZeroAndFalse;
begin
  Assert.AreEqual('', Check(0, True), 'zero');
  Assert.AreEqual('', Check(False, True), 'false');
  Assert.AreEqual('', Check('x', True), 'text');
end;

procedure TKFieldRulesTests.NotRequired_EmptySkipsEveryOtherRule;
begin
  FRules.AddChild('MinValue', 10);
  FRules.AddChild('MinLength', 3);
  Assert.AreEqual('', Check(Null));
  Assert.AreEqual('', Check(''));
end;

procedure TKFieldRulesTests.NoRules_AcceptsAnything;
begin
  Assert.AreEqual('', ValidateFieldValue(FIELD, 150, False, nil, nil));
  Assert.AreEqual('', Check(150));
end;

procedure TKFieldRulesTests.MaxValue_RejectsAbove_AcceptsLimit;
begin
  FRules.AddChild('MinValue', 0);
  FRules.AddChild('MaxValue', 100);
  Assert.AreEqual('Discount must be less than or equal to 100.', Check(150));
  Assert.AreEqual('Discount must be less than or equal to 100.', Check(100.01));
  Assert.AreEqual('', Check(100));
  Assert.AreEqual('', Check(0));
end;

procedure TKFieldRulesTests.MinValue_RejectsBelow_AcceptsLimit;
begin
  FRules.AddChild('MinValue', 0);
  FRules.AddChild('MaxValue', 100);
  Assert.AreEqual('Discount must be greater than or equal to 0.', Check(-1));
  Assert.AreEqual('Discount must be greater than or equal to 0.', Check(-0.5));
end;

procedure TKFieldRulesTests.MinMaxValue_DecimalLimit;
begin
  // Limits are written in YAML with a dot, whatever the locale of the server.
  FRules.AddChild('MaxValue', '99.5');
  Assert.AreEqual('', Check(99.5));
  Assert.AreEqual('Discount must be less than or equal to 99.5.', Check(99.6));
end;

procedure TKFieldRulesTests.MinMaxValue_IgnoredForStrings;
begin
  FRules.AddChild('MaxValue', 100);
  Assert.AreEqual('', Check('150'), 'a string is not compared as a number');
end;

procedure TKFieldRulesTests.MaxLength_RejectsLonger;
begin
  FRules.AddChild('MaxLength', 5);
  Assert.AreEqual('', Check('12345'));
  Assert.AreEqual('Discount must be at most 5 characters long.', Check('123456'));
end;

procedure TKFieldRulesTests.MinLength_RejectsShorter;
begin
  FRules.AddChild('MinLength', 3);
  Assert.AreEqual('', Check('abc'));
  Assert.AreEqual('Discount must be at least 3 characters long.', Check('ab'));
end;

procedure TKFieldRulesTests.AllowedValues_RejectsUnknown;
begin
  Assert.AreEqual('Discount: "X" is not one of the allowed values.', Allowed('X'));
  Assert.AreEqual('Discount: "s" is not one of the allowed values.', Allowed('s'), 'case matters');
end;

procedure TKFieldRulesTests.AllowedValues_AcceptsKnown_IgnoringPadding;
begin
  Assert.AreEqual('', Allowed('S'));
  Assert.AreEqual('', Allowed('N'));
  Assert.AreEqual('', Allowed('N '), 'char columns come back padded');
end;

procedure TKFieldRulesTests.AllowedValues_EmptyValueIsNotChecked;
begin
  Assert.AreEqual('', Allowed(''));
  Assert.AreEqual('', Allowed(' '));
  Assert.AreEqual('', Allowed(Null));
end;

procedure TKFieldRulesTests.Case_ForceUpperCase;
begin
  FRules.AddChild('ForceUpperCase');
  Assert.AreEqual('ABC 12', ApplyFieldCaseRules('aBc 12', FRules));
end;

procedure TKFieldRulesTests.Case_ForceLowerCase;
begin
  FRules.AddChild('ForceLowerCase');
  Assert.AreEqual('abc 12', ApplyFieldCaseRules('aBc 12', FRules));
end;

procedure TKFieldRulesTests.Case_ForceCamelCaps_FirstLetterOfEachWord;
begin
  FRules.AddChild('ForceCamelCaps');
  Assert.AreEqual('Mario De Rossi-Bianchi', ApplyFieldCaseRules('mario de rossi-bianchi', FRules));
  Assert.AreEqual('McDonald', ApplyFieldCaseRules('mcDonald', FRules), 'the rest is left as typed');
end;

procedure TKFieldRulesTests.Case_NoRules_LeavesValueAlone;
begin
  Assert.AreEqual('aBc', ApplyFieldCaseRules('aBc', FRules));
  Assert.AreEqual('aBc', ApplyFieldCaseRules('aBc', nil));
  Assert.AreEqual('', ApplyFieldCaseRules('', FRules));
end;

procedure TKFieldRulesTests.Identifier_RefusesAnInvalidValue;
begin
  FRules.AddChild('ItalianVATNumber');
  Assert.AreEqual('Discount: "01234567890" is not a valid VAT number.', Check('01234567890'));
end;

procedure TKFieldRulesTests.Identifier_AcceptsAValidOneAndEmpty;
begin
  FRules.AddChild('IBAN');
  Assert.AreEqual('', Check('IT60X0542811101000000123456'), 'valid');
  Assert.AreEqual('', Check(''), 'empty: only IsRequired applies');
  Assert.AreEqual('', Check(Null), 'null');
end;

procedure TKFieldRulesTests.Identifier_ErrorMessageReplacesTheMessage;
begin
  FRules.AddChild('SdICode').SetString('ErrorMessage', 'Seven characters, please.');
  Assert.AreEqual('Seven characters, please.', Check('ABC'));
end;

procedure TKFieldRulesTests.Identifier_NormalizesTheValue;
begin
  FRules.AddChild('ItalianTaxCode');
  Assert.AreEqual('RSSMRA85T10A562S', ApplyFieldCaseRules(' rss mra 85t10 a562s', FRules));
end;

initialization
  TDUnitX.RegisterTestFixture(TKFieldRulesTests);

end.
