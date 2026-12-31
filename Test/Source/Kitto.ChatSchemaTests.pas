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
///  The actions with strict arguments of the help chat: the rules of a strict
///  schema, the check of the arguments, the registration and what each
///  provider sends.
/// </summary>
unit Kitto.ChatSchemaTests;

interface

uses
  DUnitX.TestFramework;

type
  [TestFixture]
  TKXChatSchemaTests = class
  public
    [Test]
    procedure StrictSchema_NestedRowsWithOptionalValues_IsValid;
    [Test]
    procedure StrictSchema_ObjectWithoutAdditionalPropertiesFalse_IsRefused;
    [Test]
    procedure StrictSchema_PropertyNotRequired_IsRefused;
    [Test]
    procedure StrictSchema_BoundsAndRefs_AreRefused;
    [Test]
    procedure StrictSchema_RootNotAnObject_IsRefused;
    [Test]
    procedure Validate_MatchingArguments_NoIssue;
    [Test]
    procedure Validate_WrongTypeInARow_NamesThePath;
    [Test]
    procedure Validate_MissingAndExtraProperties;
    [Test]
    procedure Validate_EnumConstAndIntegers;
    [Test]
    procedure Validate_NullOnlyWhereAllowed;
    [Test]
    procedure Validate_TruncatedOrNotJson;
    [Test]
    procedure RegisterAction_Strict_ChecksTheSchema;
    [Test]
    procedure Claude_StrictTool_SendsStrict;
    [Test]
    procedure Gemini_StrictTool_JsonSchemaAndValidatedMode;
  end;

implementation

uses
  System.SysUtils,
  System.JSON,
  Kitto.Chat.Provider,
  Kitto.Chat.Provider.Claude,
  Kitto.Chat.Provider.Gemini,
  Kitto.Chat.Schema;

const
  // An invoice read from a document: the shape of the schemas of an
  // application that extracts data (header, rows, optional values).
  INVOICE_SCHEMA =
    '{"type":"object","additionalProperties":false,' +
    '"required":["supplier","number","date","kind","rows","notes"],' +
    '"properties":{' +
      '"supplier":{"type":"string"},' +
      '"number":{"type":"string"},' +
      '"date":{"type":"string","format":"date"},' +
      '"kind":{"type":"string","enum":["invoice","credit_note"]},' +
      '"notes":{"anyOf":[{"type":"string"},{"type":"null"}]},' +
      '"rows":{"type":"array","items":{"type":"object","additionalProperties":false,' +
        '"required":["description","quantity","amount","vat"],' +
        '"properties":{' +
          '"description":{"type":"string"},' +
          '"quantity":{"type":"integer"},' +
          '"amount":{"type":"number"},' +
          '"vat":{"type":["number","null"]}}}}}}';

  INVOICE_ARGS =
    '{"supplier":"Acme Srl","number":"12/A","date":"2026-12-01","kind":"invoice",' +
    '"notes":null,"rows":[{"description":"Cleaning","quantity":2,"amount":150.5,"vat":22},' +
    '{"description":"Stamp","quantity":1,"amount":2,"vat":null}]}';

function ToolDef(const AName, ASchema: string; const AStrict: Boolean): TKXChatToolDef;
begin
  Result := Default(TKXChatToolDef);
  Result.Name := AName;
  Result.Description := 'test';
  Result.ParametersSchema := ASchema;
  Result.StrictArguments := AStrict;
end;

function History: TArray<TKXChatMessage>;
begin
  SetLength(Result, 1);
  Result[0] := Default(TKXChatMessage);
  Result[0].Role := crUser;
  Result[0].Content := 'read the invoice';
end;

function FindTool(const ATools: TJSONArray; const AName: string): TJSONObject;
var
  I: Integer;
begin
  Result := nil;
  for I := 0 to ATools.Count - 1 do
    if (ATools.Items[I] as TJSONObject).GetValue<string>('name', '') = AName then
      Exit(TJSONObject(ATools.Items[I]));
end;

{ TKXChatSchemaTests }

procedure TKXChatSchemaTests.StrictSchema_NestedRowsWithOptionalValues_IsValid;
begin
  Assert.AreEqual('', KXChatStrictSchemaIssue(INVOICE_SCHEMA));
  Assert.AreEqual('', KXChatStrictSchemaIssue(KX_CHAT_STRICT_EMPTY_SCHEMA), 'no parameters');
end;

procedure TKXChatSchemaTests.StrictSchema_ObjectWithoutAdditionalPropertiesFalse_IsRefused;
var
  LIssue: string;
begin
  LIssue := KXChatStrictSchemaIssue(StringReplace(INVOICE_SCHEMA,
    '"items":{"type":"object","additionalProperties":false,', '"items":{"type":"object",', []));
  Assert.Contains(LIssue, 'rows[]', 'names the nested object');
  Assert.Contains(LIssue, 'additionalProperties');
  Assert.AreNotEqual('', KXChatStrictSchemaIssue(
    '{"type":"object","additionalProperties":true,"required":[],"properties":{}}'), 'true is refused');
end;

procedure TKXChatSchemaTests.StrictSchema_PropertyNotRequired_IsRefused;
var
  LIssue: string;
begin
  LIssue := KXChatStrictSchemaIssue(StringReplace(INVOICE_SCHEMA, '"rows","notes"]', '"rows"]', []));
  Assert.Contains(LIssue, '"notes"', 'names the property');
  Assert.Contains(LIssue, 'null', 'and says how to make it optional');
  Assert.AreNotEqual('', KXChatStrictSchemaIssue(
    '{"type":"object","additionalProperties":false,"properties":{"a":{"type":"string"}}}'),
    'no required at all');
end;

procedure TKXChatSchemaTests.StrictSchema_BoundsAndRefs_AreRefused;
var
  LIssue: string;
begin
  LIssue := KXChatStrictSchemaIssue(
    '{"type":"object","additionalProperties":false,"required":["a","b","c"],"properties":{' +
    '"a":{"type":"integer","minimum":1},"b":{"type":"string","maxLength":5},' +
    '"c":{"$ref":"#/$defs/x"}}}');
  Assert.Contains(LIssue, '"minimum"');
  Assert.Contains(LIssue, '"maxLength"');
  Assert.Contains(LIssue, '"$ref"');
end;

procedure TKXChatSchemaTests.StrictSchema_RootNotAnObject_IsRefused;
begin
  Assert.AreNotEqual('', KXChatStrictSchemaIssue('{"type":"array","items":{"type":"string"}}'));
  Assert.AreNotEqual('', KXChatStrictSchemaIssue('not json'));
end;

procedure TKXChatSchemaTests.Validate_MatchingArguments_NoIssue;
begin
  Assert.AreEqual('', KXChatValidateArguments(INVOICE_SCHEMA, INVOICE_ARGS));
  Assert.AreEqual('', KXChatValidateArguments(KX_CHAT_STRICT_EMPTY_SCHEMA, ''), 'no arguments, none expected');
  Assert.AreEqual('', KXChatValidateArguments(KX_CHAT_STRICT_EMPTY_SCHEMA, '{}'));
end;

procedure TKXChatSchemaTests.Validate_WrongTypeInARow_NamesThePath;
var
  LIssue: string;
begin
  LIssue := KXChatValidateArguments(INVOICE_SCHEMA,
    StringReplace(INVOICE_ARGS, '"amount":2,', '"amount":"two",', []));
  Assert.Contains(LIssue, 'rows[1].amount', 'the path of the value');
  Assert.Contains(LIssue, 'expected number, got string');
end;

procedure TKXChatSchemaTests.Validate_MissingAndExtraProperties;
var
  LIssue: string;
begin
  LIssue := KXChatValidateArguments(INVOICE_SCHEMA,
    StringReplace(INVOICE_ARGS, '"supplier":"Acme Srl",', '"vendor":"Acme Srl",', []));
  Assert.Contains(LIssue, 'missing required property "supplier"');
  Assert.Contains(LIssue, 'property "vendor" is not allowed');
end;

procedure TKXChatSchemaTests.Validate_EnumConstAndIntegers;
var
  LSchema: string;
begin
  Assert.Contains(KXChatValidateArguments(INVOICE_SCHEMA,
    StringReplace(INVOICE_ARGS, '"invoice"', '"receipt"', [])), 'is not one of');
  Assert.Contains(KXChatValidateArguments(INVOICE_SCHEMA,
    StringReplace(INVOICE_ARGS, '"quantity":2', '"quantity":2.5', [])), 'rows[0].quantity');
  Assert.AreEqual('', KXChatValidateArguments(INVOICE_SCHEMA,
    StringReplace(INVOICE_ARGS, '"quantity":2', '"quantity":2.0', [])), 'a whole number is an integer');
  LSchema := '{"type":"object","additionalProperties":false,"required":["v"],' +
    '"properties":{"v":{"const":"yes"}}}';
  Assert.AreEqual('', KXChatValidateArguments(LSchema, '{"v":"yes"}'));
  Assert.Contains(KXChatValidateArguments(LSchema, '{"v":"no"}'), 'must be "yes"');
end;

procedure TKXChatSchemaTests.Validate_NullOnlyWhereAllowed;
var
  LIssue: string;
begin
  // notes (anyOf with null) and vat (type list with null) take null; amount does not.
  LIssue := KXChatValidateArguments(INVOICE_SCHEMA,
    StringReplace(INVOICE_ARGS, '"amount":150.5', '"amount":null', []));
  Assert.Contains(LIssue, 'rows[0].amount');
  Assert.Contains(LIssue, 'got null');
  LIssue := KXChatValidateArguments(INVOICE_SCHEMA,
    StringReplace(INVOICE_ARGS, '"notes":null', '"notes":12', []));
  Assert.Contains(LIssue, 'notes: expected string', 'the branch that is not null says what was expected');
end;

procedure TKXChatSchemaTests.Validate_TruncatedOrNotJson;
begin
  // A reply cut at the limit of tokens leaves the last call incomplete.
  Assert.Contains(KXChatValidateArguments(INVOICE_SCHEMA, Copy(INVOICE_ARGS, 1, 60)),
    'not a complete JSON object');
  Assert.Contains(KXChatValidateArguments(INVOICE_SCHEMA, '[1,2]'), 'not a complete JSON object');
  Assert.AreEqual('', KXChatValidateArguments('', '{"anything":1}'), 'no schema: nothing to check');
end;

procedure TKXChatSchemaTests.RegisterAction_Strict_ChecksTheSchema;
var
  LHandler: TKXChatSkillHandler;
  LDef: TKXChatToolDef;
  LFound: Boolean;
begin
  LHandler :=
    function(const ARequest: TKXChatSkillRequest): string
    begin
      Result := 'done';
    end;
  Assert.WillRaise(
    procedure
    begin
      TKXChatSkillRegistry.RegisterAction('test_strict_bad', 'Bad', 'test',
        '{"type":"object","properties":{"a":{"type":"string"}}}', cakPropose, LHandler,
        '', '', cdaMetadata, True);
    end, Exception, 'a schema against the rules raises at registration');
  TKXChatSkillRegistry.RegisterAction('test_strict_empty', 'Empty', 'test', '', cakPropose,
    LHandler, '', '', cdaMetadata, True);
  TKXChatSkillRegistry.RegisterAction('test_strict_invoice', 'Invoice', 'test', INVOICE_SCHEMA,
    cakPropose, LHandler, '', '', cdaMetadata, True);
  try
    LFound := False;
    for LDef in TKXChatSkillRegistry.Skills do
    begin
      Assert.AreNotEqual('test_strict_bad', LDef.Name, 'the refused one is not registered');
      if LDef.Name = 'test_strict_empty' then
      begin
        Assert.IsTrue(LDef.StrictArguments);
        Assert.AreEqual(KX_CHAT_STRICT_EMPTY_SCHEMA, LDef.ParametersSchema, 'the empty strict schema');
      end;
      if LDef.Name = 'test_strict_invoice' then
      begin
        LFound := True;
        Assert.IsTrue(LDef.StrictArguments);
        Assert.IsFalse(LDef.Confirm, 'a proposal does not ask');
      end;
    end;
    Assert.IsTrue(LFound, 'registered');
  finally
    TKXChatSkillRegistry.UnregisterSkill('test_strict_empty');
    TKXChatSkillRegistry.UnregisterSkill('test_strict_invoice');
  end;
end;

procedure TKXChatSchemaTests.Claude_StrictTool_SendsStrict;
var
  LRoot: TJSONObject;
  LTools: TJSONArray;
begin
  LRoot := TJSONObject.ParseJSONValue(TKXClaudeProvider.BuildRequestBody(History, 'system', '',
    nil, 'claude-haiku-4-5', 100, False, False,
    [ToolDef('read_invoice', INVOICE_SCHEMA, True), ToolDef('open_menu', '', False)], nil)) as TJSONObject;
  try
    LTools := LRoot.GetValue('tools') as TJSONArray;
    Assert.IsTrue(FindTool(LTools, 'read_invoice').GetValue<Boolean>('strict', False), 'strict tool');
    Assert.IsNull(FindTool(LTools, 'open_menu').GetValue('strict'), 'the others say nothing');
  finally
    LRoot.Free;
  end;
end;

procedure TKXChatSchemaTests.Gemini_StrictTool_JsonSchemaAndValidatedMode;
var
  LRoot, LDecl: TJSONObject;
  LDecls: TJSONArray;
begin
  LRoot := TJSONObject.ParseJSONValue(TKXGeminiProvider.BuildRequestBody(History, 'system', '',
    nil, 100, [ToolDef('read_invoice', INVOICE_SCHEMA, True)], nil)) as TJSONObject;
  try
    LDecls := (LRoot.GetValue<TJSONArray>('tools').Items[0] as TJSONObject).GetValue<TJSONArray>('functionDeclarations');
    LDecl := FindTool(LDecls, 'read_invoice');
    Assert.IsNotNull(LDecl.GetValue('parametersJsonSchema'), 'plain JSON Schema');
    Assert.IsNull(LDecl.GetValue('parameters'), 'not the OpenAPI subset');
    Assert.AreEqual('VALIDATED', LRoot.GetValue<string>('toolConfig.functionCallingConfig.mode'));
  finally
    LRoot.Free;
  end;
  LRoot := TJSONObject.ParseJSONValue(TKXGeminiProvider.BuildRequestBody(History, 'system', '',
    nil, 100, [ToolDef('read_invoice', INVOICE_SCHEMA, False)], nil)) as TJSONObject;
  try
    Assert.IsNull(LRoot.GetValue('toolConfig'), 'no strict tool: the default mode');
  finally
    LRoot.Free;
  end;
end;

end.
