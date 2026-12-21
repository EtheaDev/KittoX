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
unit EF.SQLJSONTests;

interface

uses
  DUnitX.TestFramework;

type
  [TestFixture]
  TEFSQLTests = class
  public
    [Test]
    [TestCase('quoted',       '''ABC''|ABC', '|')]
    [TestCase('empty quoted', '''''|', '|')]
    procedure RemoveSQLQuotes_WithQuotedString_StripsTheQuotes(
      const AInput, AExpected: string);

    /// <summary>
    ///  KNOWN DEFECT (review 4.1, finding 36). When the string is long enough
    ///  but not quoted, no branch assigns Result: for a managed type the return
    ///  slot is the caller's own variable, so the function hands back whatever
    ///  that variable held before the call.
    /// </summary>
    [Test]
    procedure RemoveSQLQuotes_WithUnquotedString_ReturnsItUnchanged;

    /// <summary>Inside a literal a user value cannot close it: its quotes
    /// are doubled (IACondominio K2/K3).</summary>
    [Test]
    procedure SQLReplaceUserValue_InLiteral_DoublesQuotes;
    /// <summary>Outside a literal only a number or a boolean goes in: an SQL
    /// condition becomes NULL.</summary>
    [Test]
    procedure SQLReplaceUserValue_OutsideLiteral_OnlyNumbers;
    /// <summary>A '%' of the user survives the macro engine as a character
    /// and comes back as '%'.</summary>
    [Test]
    procedure SQLReplaceUserValue_PercentIsProtectedThenRestored;
    /// <summary>In a LIKE pattern the '%' and '_' of the user are text: they
    /// are escaped and the LIKE gets escape '!'.</summary>
    [Test]
    procedure SQLReplaceUserValue_LikePattern_WildcardsAreText;
    /// <summary>The pattern inside functions (like upper('%{value}%')): the
    /// clause goes after the closing parenthesis.</summary>
    [Test]
    procedure SQLReplaceUserValue_LikeInsideFunction_ClauseAfterParens;
    /// <summary>Two placeholders in one statement, each LIKE its own clause;
    /// an equality is left alone.</summary>
    [Test]
    procedure SQLReplaceUserValue_TwoLikes_OneClauseEach;
    /// <summary>A template with an escape clause of its own keeps the value
    /// as it is.</summary>
    [Test]
    procedure SQLReplaceUserValue_TemplateEscape_IsLeftAlone;
  end;

  [TestFixture]
  TEFJSONTests = class
  public
    [Test]
    [TestCase('backslash', 'a\b')]
    procedure JSONEscape_EscapesBackslash(const AInput: string);

    /// <summary>
    ///  KNOWN DEFECT (review 4.1, finding 23). Only backslash and line breaks
    ///  are escaped: a TAB (or any other character below #32) travels raw into
    ///  a JSON string, which RFC 8259 forbids. One such character in a database
    ///  field makes JSON.parse fail on the client and the whole grid stays
    ///  empty.
    /// </summary>
    [Test]
    procedure JSONEscape_EscapesControlCharacters;
  end;

implementation

uses
  System.SysUtils,
  System.JSON,
  EF.SQL,
  EF.JSON;

{ TEFSQLTests }

procedure TEFSQLTests.RemoveSQLQuotes_WithQuotedString_StripsTheQuotes(
  const AInput, AExpected: string);
begin
  Assert.AreEqual(AExpected, RemoveSQLQuotes(AInput));
end;

procedure TEFSQLTests.RemoveSQLQuotes_WithUnquotedString_ReturnsItUnchanged;
var
  LResult: string;
begin
  // Seed the destination: if the function leaves Result untouched, this is
  // what comes back.
  LResult := 'left over from an earlier call';
  LResult := RemoveSQLQuotes('ABC');
  Assert.AreEqual('ABC', LResult,
    'An unquoted string must be returned as it is, not the previous content ' +
    'of the caller''s variable.');
end;

procedure TEFSQLTests.SQLReplaceUserValue_InLiteral_DoublesQuotes;
var
  LExpr: string;
begin
  LExpr := 'NAME like ''{value}%''';
  SQLReplaceUserValue(LExpr, '{value}', 'x'' or ''a''=''a');
  // The '%' of the template stays a wildcard.
  Assert.AreEqual('NAME like ''x'''' or ''''a''''=''''a%'' escape ''!''', LExpr);
end;

procedure TEFSQLTests.SQLReplaceUserValue_OutsideLiteral_OnlyNumbers;
var
  LExpr: string;
begin
  LExpr := 'AGE = {value}';
  SQLReplaceUserValue(LExpr, '{VALUE}', '12');
  Assert.AreEqual('AGE = 12', LExpr);
  LExpr := 'AGE = {value}';
  SQLReplaceUserValue(LExpr, '{value}', '1 or 1=1');
  Assert.AreEqual('AGE = NULL', LExpr);
end;

procedure TEFSQLTests.SQLReplaceUserValue_PercentIsProtectedThenRestored;
var
  LExpr: string;
begin
  LExpr := 'NAME = ''{value}''';
  SQLReplaceUserValue(LExpr, '{value}', '%Auth:UserName%');
  Assert.IsFalse(LExpr.Contains('%'), LExpr);
  Assert.AreEqual('NAME = ''%Auth:UserName%''', SQLRestoreUserText(LExpr));
end;

procedure TEFSQLTests.SQLReplaceUserValue_LikePattern_WildcardsAreText;
var
  LExpr: string;
begin
  LExpr := '(NAME like ''%{value}%'')';
  SQLReplaceUserValue(LExpr, '{value}', '50%_a!');
  Assert.AreEqual('(NAME like ''%50!%!_a!!%'' escape ''!'')', SQLRestoreUserText(LExpr));
end;

procedure TEFSQLTests.SQLReplaceUserValue_LikeInsideFunction_ClauseAfterParens;
var
  LExpr: string;
begin
  LExpr := 'upper(ADDRESS) like upper( ''%{value}%'' ) or X = 1';
  SQLReplaceUserValue(LExpr, '{value}', '%');
  Assert.AreEqual('upper(ADDRESS) like upper( ''%!%%'' ) escape ''!'' or X = 1',
    SQLRestoreUserText(LExpr));
end;

procedure TEFSQLTests.SQLReplaceUserValue_TwoLikes_OneClauseEach;
var
  LExpr: string;
begin
  LExpr := '(A like ''%{value}%'') or (B = ''{value}'') or (C LIKE ''{value}%'')';
  SQLReplaceUserValue(LExpr, '{value}', 'a_b');
  Assert.AreEqual('(A like ''%a!_b%'' escape ''!'') or (B = ''a_b'') or ' +
    '(C LIKE ''a!_b%'' escape ''!'')', SQLRestoreUserText(LExpr));
end;

procedure TEFSQLTests.SQLReplaceUserValue_TemplateEscape_IsLeftAlone;
var
  LExpr: string;
begin
  LExpr := 'A like ''%{value}%'' escape ''''';
  SQLReplaceUserValue(LExpr, '{value}', '5%');
  Assert.AreEqual('A like ''%5%%'' escape ''''', SQLRestoreUserText(LExpr));
end;

{ TEFJSONTests }

procedure TEFJSONTests.JSONEscape_EscapesBackslash(const AInput: string);
begin
  Assert.AreEqual('a\\b', JSONEscape(AInput));
end;

procedure TEFJSONTests.JSONEscape_EscapesControlCharacters;
var
  LEscaped: string;
  LParsed: TJSONValue;
begin
  LEscaped := JSONEscape('before' + #9 + 'after');
  Assert.AreEqual('before\tafter', LEscaped, 'A TAB must be escaped as \t.');

  // The point of escaping: the result must survive a real JSON parser.
  LParsed := TJSONObject.ParseJSONValue('{"v":"' + LEscaped + '"}');
  try
    Assert.IsNotNull(LParsed, 'The escaped value does not parse as JSON.');
  finally
    LParsed.Free;
  end;
end;

initialization
  TDUnitX.RegisterTestFixture(TEFSQLTests);
  TDUnitX.RegisterTestFixture(TEFJSONTests);

end.
