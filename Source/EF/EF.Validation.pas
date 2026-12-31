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
///  Formal checks of identifiers: the Italian tax code (codice fiscale) and
///  VAT number (partita IVA), the recipient code of the Italian e-invoicing
///  system (SdI), the IBAN and the SEPA Creditor ID. Pure functions: they
///  check structure and check digits, not that the identifier exists.
///  The field rules ItalianTaxCode, ItalianVATNumber, IBAN, SdICode and
///  SEPACreditorId (Kitto.Rules) are built on them.
/// </summary>
unit EF.Validation;

{$I EF.Defines.inc}

interface

/// <summary>AValue in upper case, without blanks: the form in which the
/// identifiers below are checked and stored.</summary>
function NormalizeCode(const AValue: string): string;

/// <summary>True if AValue is an Italian tax code: 16 characters for a person
/// (homocody included) with the right check character, or 11 digits for any
/// other subject with the right check digit.</summary>
function IsValidItalianTaxCode(const AValue: string): Boolean;

/// <summary>True if AValue is an Italian VAT number: 11 digits with the right
/// check digit.</summary>
function IsValidItalianVATNumber(const AValue: string): Boolean;

/// <summary>True if AValue is an IBAN with the right structure and modulo 97
/// check. An Italian IBAN must be 27 characters long.</summary>
function IsValidIBAN(const AValue: string): Boolean;

/// <summary>True if AValue is a recipient code of the Italian e-invoicing
/// system (codice destinatario SdI): 7 letters or digits.</summary>
function IsValidSdICode(const AValue: string): Boolean;

/// <summary>True if AValue is a SEPA Creditor ID (e.g. IT66ZZZA1B2C3D4E5F6G7H8):
/// country, 2 check digits (modulo 97 of the national code followed by the
/// country and "00"), a free 3-character business code, the national
/// code.</summary>
function IsValidSEPACreditorId(const AValue: string): Boolean;

implementation

uses
  System.SysUtils;

function NormalizeCode(const AValue: string): string;
begin
  Result := UpperCase(StringReplace(Trim(AValue), ' ', '', [rfReplaceAll]));
end;

function IsDigit(const C: Char): Boolean;
begin
  Result := CharInSet(C, ['0'..'9']);
end;

function IsLetter(const C: Char): Boolean;
begin
  Result := CharInSet(C, ['A'..'Z']);
end;

function IsAlnum(const C: Char): Boolean;
begin
  Result := IsDigit(C) or IsLetter(C);
end;

// Check digit of 11 digits (VAT number, and tax code of a non-person).
function IsValidElevenDigits(const S: string): Boolean;
var
  I, D, LSum: Integer;
begin
  Result := False;
  if Length(S) <> 11 then
    Exit;
  for I := 1 to 11 do
    if not IsDigit(S[I]) then
      Exit;
  LSum := 0;
  for I := 1 to 10 do
  begin
    D := Ord(S[I]) - Ord('0');
    if not Odd(I) then
    begin
      D := D * 2;
      if D > 9 then
        D := D - 9;
    end;
    Inc(LSum, D);
  end;
  Result := (10 - LSum mod 10) mod 10 = Ord(S[11]) - Ord('0');
end;

function IsValidPersonTaxCode(const S: string): Boolean;
const
  // Values of the characters in odd positions (1, 3, 5...), by digit 0-9 and
  // by letter A-Z.
  ODD_DIGITS: array[0..9] of Integer = (1, 0, 5, 7, 9, 13, 15, 17, 19, 21);
  ODD_LETTERS: array[0..25] of Integer = (1, 0, 5, 7, 9, 13, 15, 17, 19, 21,
    2, 4, 18, 20, 11, 3, 6, 8, 12, 14, 16, 10, 22, 25, 24, 23);
  // Letters that replace digits in a homocody.
  HOMOCODY = 'LMNPQRSTUV';
  MONTHS = 'ABCDEHLMPRST';
var
  I, V, LSum: Integer;
  C: Char;

  function IsDigitOrHomocody(const AChar: Char): Boolean;
  begin
    Result := IsDigit(AChar) or (Pos(AChar, HOMOCODY) > 0);
  end;

begin
  Result := False;
  if Length(S) <> 16 then
    Exit;
  // 6 letters, 2 digits, month, 2 digits, letter, 3 digits, check character.
  for I := 1 to 6 do
    if not IsLetter(S[I]) then
      Exit;
  if not (IsDigitOrHomocody(S[7]) and IsDigitOrHomocody(S[8])) then
    Exit;
  if Pos(S[9], MONTHS) = 0 then
    Exit;
  if not (IsDigitOrHomocody(S[10]) and IsDigitOrHomocody(S[11])) then
    Exit;
  if not IsLetter(S[12]) then
    Exit;
  for I := 13 to 15 do
    if not IsDigitOrHomocody(S[I]) then
      Exit;
  if not IsLetter(S[16]) then
    Exit;

  LSum := 0;
  for I := 1 to 15 do
  begin
    C := S[I];
    if Odd(I) then
    begin
      if IsDigit(C) then
        V := ODD_DIGITS[Ord(C) - Ord('0')]
      else
        V := ODD_LETTERS[Ord(C) - Ord('A')];
    end
    else
    begin
      if IsDigit(C) then
        V := Ord(C) - Ord('0')
      else
        V := Ord(C) - Ord('A');
    end;
    Inc(LSum, V);
  end;
  Result := Chr(Ord('A') + LSum mod 26) = S[16];
end;

function IsValidItalianTaxCode(const AValue: string): Boolean;
var
  S: string;
begin
  S := NormalizeCode(AValue);
  case Length(S) of
    16: Result := IsValidPersonTaxCode(S);
    11: Result := IsValidElevenDigits(S);
  else
    Result := False;
  end;
end;

function IsValidItalianVATNumber(const AValue: string): Boolean;
begin
  Result := IsValidElevenDigits(NormalizeCode(AValue));
end;

// Modulo 97 of AText, letters counting 10..35 (ISO 7064, as IBAN wants it).
function Mod97(const AText: string): Integer;
var
  C: Char;
begin
  Result := 0;
  for C in AText do
    if IsDigit(C) then
      Result := (Result * 10 + Ord(C) - Ord('0')) mod 97
    else
      Result := (Result * 100 + Ord(C) - Ord('A') + 10) mod 97;
end;

// Country (2 letters), 2 check digits, then letters and digits only.
function HasCountryAndCheckDigits(const S: string): Boolean;
var
  I: Integer;
begin
  Result := False;
  if not (IsLetter(S[1]) and IsLetter(S[2]) and IsDigit(S[3]) and IsDigit(S[4])) then
    Exit;
  for I := 5 to Length(S) do
    if not IsAlnum(S[I]) then
      Exit;
  Result := True;
end;

function IsValidIBAN(const AValue: string): Boolean;
var
  S: string;
begin
  Result := False;
  S := NormalizeCode(AValue);
  if (Length(S) < 15) or (Length(S) > 34) or not HasCountryAndCheckDigits(S) then
    Exit;
  if (Copy(S, 1, 2) = 'IT') and (Length(S) <> 27) then
    Exit;
  // The first 4 characters go to the end.
  Result := Mod97(Copy(S, 5, MaxInt) + Copy(S, 1, 4)) = 1;
end;

function IsValidSEPACreditorId(const AValue: string): Boolean;
var
  S: string;
begin
  Result := False;
  S := NormalizeCode(AValue);
  if (Length(S) < 9) or (Length(S) > 35) or not HasCountryAndCheckDigits(S) then
    Exit;
  // The business code (characters 5-7) is left out of the check.
  Result := Mod97(Copy(S, 8, MaxInt) + Copy(S, 1, 4)) = 1;
end;

function IsValidSdICode(const AValue: string): Boolean;
var
  S: string;
  C: Char;
begin
  S := NormalizeCode(AValue);
  Result := Length(S) = 7;
  if Result then
    for C in S do
      if not IsAlnum(C) then
        Exit(False);
end;

end.
