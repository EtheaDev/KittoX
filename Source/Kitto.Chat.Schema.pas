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
///  The JSON Schema of an action with strict arguments
///  (<c>TKXChatToolDef.StrictArguments</c>): the rules such a schema follows, and the
///  check of the arguments a model passed against it.
///  <para>Every service that offers it (Claude, OpenAI, Gemini) guarantees the
///  arguments by its own means; the framework checks them anyway, before the
///  handler runs, because a provider an application adds may offer nothing of
///  the kind, and a reply cut at the limit of tokens leaves the arguments of
///  its last call incomplete whatever the service promised.</para>
///  <para>The rules are the common part of what the three services accept:
///  every object lists all its properties in <c>required</c> and has
///  <c>additionalProperties: false</c>; an optional value is
///  <c>anyOf</c> with <c>{"type": "null"}</c> (or a type list with
///  <c>"null"</c>); no numeric or length bounds, no <c>$ref</c>.</para>
///  <para>Plain System.JSON and no dependency on the web: the same unit serves
///  a desktop chat.</para>
/// </summary>
unit Kitto.Chat.Schema;

{$I Kitto.Defines.inc}

interface

/// <summary>
///  Why ASchema cannot be the schema of an action with strict arguments, or
///  empty when it can. Checked when the action is registered: a schema that a
///  service would refuse, or that would leave a value optional against the
///  rules, is a mistake of the developer and is told at start-up.
/// </summary>
function KXChatStrictSchemaIssue(const ASchema: string): string;

/// <summary>
///  What is wrong with AArguments (the JSON object a model passed) against
///  ASchema, or empty when they match. At most a few problems, each with the
///  path of the value (<c>rows[2].amount</c>), in English: the text goes back
///  to the model, which calls the action again with the arguments corrected.
///  <para>Checked: <c>type</c> (also a list of types), <c>enum</c>,
///  <c>const</c>, <c>anyOf</c>, <c>allOf</c>, <c>properties</c>,
///  <c>required</c>, <c>additionalProperties: false</c>, <c>items</c>.
///  <c>format</c> and <c>description</c> are not checked.</para>
/// </summary>
function KXChatValidateArguments(const ASchema, AArguments: string): string;

/// <summary>
///  The empty schema of an action with strict arguments and no parameters.
/// </summary>
const
  KX_CHAT_STRICT_EMPTY_SCHEMA = '{"type":"object","properties":{},"required":[],"additionalProperties":false}';

implementation

uses
  System.SysUtils,
  System.Classes,
  System.Generics.Collections,
  System.JSON;

const
  // Enough for the model to correct its call; a list of fifty would only cost tokens.
  MAX_PROBLEMS = 5;

function ParseValue(const AText: string): TJSONValue;
begin
  Result := nil;
  if Trim(AText) = '' then
    Exit;
  try
    Result := TJSONObject.ParseJSONValue(AText);
  except
    Result := nil;
  end;
end;

function PropertyPath(const APath, AName: string): string;
begin
  if APath = '' then
    Result := AName
  else
    Result := APath + '.' + AName;
end;

function DisplayPath(const APath: string): string;
begin
  if APath = '' then
    Result := 'the arguments'
  else
    Result := APath;
end;

// The type names of the schema node: a single "type", a list, or none.
function SchemaTypes(const ASchema: TJSONObject): TArray<string>;
var
  LValue: TJSONValue;
  I: Integer;
begin
  Result := nil;
  LValue := ASchema.GetValue('type');
  if LValue is TJSONArray then
  begin
    for I := 0 to TJSONArray(LValue).Count - 1 do
      if TJSONArray(LValue).Items[I] is TJSONString then
        Result := Result + [TJSONArray(LValue).Items[I].Value];
  end
  else if (LValue is TJSONString) and not (LValue is TJSONNumber) then
    Result := [LValue.Value];
end;

{ Strict schema rules }

procedure CheckStrictNode(const ANode: TJSONValue; const APath: string; const AProblems: TStrings);
const
  UNSUPPORTED: array[0..10] of string = ('minimum', 'maximum', 'exclusiveMinimum',
    'exclusiveMaximum', 'multipleOf', 'minLength', 'maxLength', 'minItems', 'maxItems',
    'uniqueItems', '$ref');
  COMBINATORS: array[0..1] of string = ('anyOf', 'allOf');
var
  LNode, LProps: TJSONObject;
  LRequired: TJSONArray;
  LValue: TJSONValue;
  LPair: TJSONPair;
  LNames: TStringList;
  LTypes: TArray<string>;
  LIsObject: Boolean;
  I: Integer;
  LKeyword: string;
begin
  if AProblems.Count >= MAX_PROBLEMS then
    Exit;
  if not (ANode is TJSONObject) then
  begin
    AProblems.Add(Format('%s: a schema must be an object', [DisplayPath(APath)]));
    Exit;
  end;
  LNode := TJSONObject(ANode);
  for LKeyword in UNSUPPORTED do
    if LNode.GetValue(LKeyword) <> nil then
      AProblems.Add(Format('%s: "%s" is not supported in a strict schema', [DisplayPath(APath), LKeyword]));

  LTypes := SchemaTypes(LNode);
  LIsObject := False;
  for I := 0 to High(LTypes) do
    if LTypes[I] = 'object' then
      LIsObject := True;
  LValue := LNode.GetValue('properties');
  if LValue is TJSONObject then
    LIsObject := True;

  if LIsObject then
  begin
    LValue := LNode.GetValue('additionalProperties');
    if not (LValue is TJSONBool) or TJSONBool(LValue).AsBoolean then
      AProblems.Add(Format('%s: an object must have "additionalProperties": false', [DisplayPath(APath)]));
    LProps := nil;
    LValue := LNode.GetValue('properties');
    if LValue is TJSONObject then
      LProps := TJSONObject(LValue)
    else if LValue <> nil then
      AProblems.Add(Format('%s: "properties" must be an object', [DisplayPath(APath)]));
    LNames := TStringList.Create;
    try
      LNames.CaseSensitive := True;
      LValue := LNode.GetValue('required');
      if LValue is TJSONArray then
      begin
        LRequired := TJSONArray(LValue);
        for I := 0 to LRequired.Count - 1 do
          LNames.Add(LRequired.Items[I].Value);
      end
      else if (LProps <> nil) and (LProps.Count > 0) then
        AProblems.Add(Format('%s: an object must list all its properties in "required"', [DisplayPath(APath)]));
      if LProps <> nil then
        for LPair in LProps do
        begin
          if (LValue is TJSONArray) and (LNames.IndexOf(LPair.JsonString.Value) < 0) then
            AProblems.Add(Format('%s: property "%s" is not in "required" (an optional value is ' +
              'anyOf with {"type":"null"})', [DisplayPath(APath), LPair.JsonString.Value]));
          CheckStrictNode(LPair.JsonValue, PropertyPath(APath, LPair.JsonString.Value), AProblems);
        end;
    finally
      LNames.Free;
    end;
  end;

  LValue := LNode.GetValue('items');
  if LValue <> nil then
    CheckStrictNode(LValue, APath + '[]', AProblems);
  for LKeyword in COMBINATORS do
  begin
    LValue := LNode.GetValue(LKeyword);
    if LValue is TJSONArray then
      for I := 0 to TJSONArray(LValue).Count - 1 do
        CheckStrictNode(TJSONArray(LValue).Items[I], APath, AProblems);
  end;
end;

function KXChatStrictSchemaIssue(const ASchema: string): string;
var
  LRoot: TJSONValue;
  LProblems: TStringList;
  LTypes: TArray<string>;
begin
  LRoot := ParseValue(ASchema);
  try
    if not (LRoot is TJSONObject) then
      Exit('the schema is not a JSON object');
    LTypes := SchemaTypes(TJSONObject(LRoot));
    if (Length(LTypes) <> 1) or (LTypes[0] <> 'object') then
      Exit('the schema of the arguments must be of type "object"');
    LProblems := TStringList.Create;
    try
      CheckStrictNode(LRoot, '', LProblems);
      Result := string.Join('; ', LProblems.ToStringArray);
    finally
      LProblems.Free;
    end;
  finally
    LRoot.Free;
  end;
end;

{ Validation of the arguments }

function ValueTypeName(const AValue: TJSONValue): string;
begin
  if AValue is TJSONNull then
    Result := 'null'
  else if AValue is TJSONBool then
    Result := 'boolean'
  else if AValue is TJSONNumber then
    Result := 'number'
  else if AValue is TJSONString then
    Result := 'string'
  else if AValue is TJSONArray then
    Result := 'array'
  else if AValue is TJSONObject then
    Result := 'object'
  else
    Result := 'unknown';
end;

function IsIntegral(const AValue: TJSONNumber): Boolean;
var
  LDouble: Double;
begin
  LDouble := AValue.AsDouble;
  Result := (Abs(LDouble) < 1E15) and (Frac(LDouble) = 0);
end;

function MatchesType(const AValue: TJSONValue; const AType: string): Boolean;
begin
  if AType = 'null' then
    Result := AValue is TJSONNull
  else if AType = 'boolean' then
    Result := AValue is TJSONBool
  else if AType = 'integer' then
    Result := (AValue is TJSONNumber) and IsIntegral(TJSONNumber(AValue))
  else if AType = 'number' then
    Result := AValue is TJSONNumber
  else if AType = 'string' then
    Result := (AValue is TJSONString) and not (AValue is TJSONNumber)
  else if AType = 'array' then
    Result := AValue is TJSONArray
  else if AType = 'object' then
    Result := AValue is TJSONObject
  else
    // A type this check does not know is not held against the model.
    Result := True;
end;

// Two JSON values are the same value: what enum and const ask.
function SameJson(const A, B: TJSONValue): Boolean;
begin
  if (A is TJSONNumber) and (B is TJSONNumber) then
    Result := TJSONNumber(A).AsDouble = TJSONNumber(B).AsDouble
  else
    Result := (ValueTypeName(A) = ValueTypeName(B)) and (A.ToJSON = B.ToJSON);
end;

procedure ValidateNode(const ASchema, AValue: TJSONValue; const APath: string;
  const AProblems: TStrings); forward;

function CountProblems(const ASchema, AValue: TJSONValue; const APath: string): Integer;
var
  LProblems: TStringList;
begin
  LProblems := TStringList.Create;
  try
    ValidateNode(ASchema, AValue, APath, LProblems);
    Result := LProblems.Count;
  finally
    LProblems.Free;
  end;
end;

procedure ValidateNode(const ASchema, AValue: TJSONValue; const APath: string;
  const AProblems: TStrings);
var
  LSchema, LObject, LProps: TJSONObject;
  LValue, LItems: TJSONValue;
  LArray: TJSONArray;
  LPair: TJSONPair;
  LTypes: TArray<string>;
  LMatch: Boolean;
  I: Integer;
begin
  if (AProblems.Count >= MAX_PROBLEMS) or not (ASchema is TJSONObject) then
    Exit;
  LSchema := TJSONObject(ASchema);

  LTypes := SchemaTypes(LSchema);
  if Length(LTypes) > 0 then
  begin
    LMatch := False;
    for I := 0 to High(LTypes) do
      if MatchesType(AValue, LTypes[I]) then
        LMatch := True;
    if not LMatch then
    begin
      AProblems.Add(Format('%s: expected %s, got %s', [DisplayPath(APath),
        string.Join(' or ', LTypes), ValueTypeName(AValue)]));
      Exit;
    end;
  end;

  LValue := LSchema.GetValue('const');
  if (LValue <> nil) and not SameJson(LValue, AValue) then
    AProblems.Add(Format('%s: must be %s', [DisplayPath(APath), LValue.ToJSON]));

  LValue := LSchema.GetValue('enum');
  if LValue is TJSONArray then
  begin
    LMatch := False;
    for I := 0 to TJSONArray(LValue).Count - 1 do
      if SameJson(TJSONArray(LValue).Items[I], AValue) then
        LMatch := True;
    if not LMatch then
      AProblems.Add(Format('%s: %s is not one of %s', [DisplayPath(APath), AValue.ToJSON,
        LValue.ToJSON]));
  end;

  LValue := LSchema.GetValue('anyOf');
  if (LValue is TJSONArray) and (TJSONArray(LValue).Count > 0) then
  begin
    LMatch := False;
    for I := 0 to TJSONArray(LValue).Count - 1 do
      if CountProblems(TJSONArray(LValue).Items[I], AValue, APath) = 0 then
      begin
        LMatch := True;
        Break;
      end;
    if not LMatch then
    begin
      // The branch that is not null says what was expected; with several, the
      // first one's problems are the most useful thing to tell.
      for I := 0 to TJSONArray(LValue).Count - 1 do
        if not ((TJSONArray(LValue).Items[I] is TJSONObject) and
          (Length(SchemaTypes(TJSONObject(TJSONArray(LValue).Items[I]))) = 1) and
          (SchemaTypes(TJSONObject(TJSONArray(LValue).Items[I]))[0] = 'null')) then
        begin
          ValidateNode(TJSONArray(LValue).Items[I], AValue, APath, AProblems);
          Break;
        end;
      if not LMatch and (AProblems.Count = 0) then
        AProblems.Add(Format('%s: matches none of the allowed forms', [DisplayPath(APath)]));
    end;
  end;

  LValue := LSchema.GetValue('allOf');
  if LValue is TJSONArray then
    for I := 0 to TJSONArray(LValue).Count - 1 do
      ValidateNode(TJSONArray(LValue).Items[I], AValue, APath, AProblems);

  if AValue is TJSONObject then
  begin
    LObject := TJSONObject(AValue);
    LProps := nil;
    LValue := LSchema.GetValue('properties');
    if LValue is TJSONObject then
      LProps := TJSONObject(LValue);
    LValue := LSchema.GetValue('required');
    if LValue is TJSONArray then
      for I := 0 to TJSONArray(LValue).Count - 1 do
        if LObject.GetValue(TJSONArray(LValue).Items[I].Value) = nil then
          AProblems.Add(Format('%s: missing required property "%s"', [DisplayPath(APath),
            TJSONArray(LValue).Items[I].Value]));
    LValue := LSchema.GetValue('additionalProperties');
    if (LValue is TJSONBool) and not TJSONBool(LValue).AsBoolean then
    begin
      for LPair in LObject do
        if (LProps = nil) or (LProps.GetValue(LPair.JsonString.Value) = nil) then
          AProblems.Add(Format('%s: property "%s" is not allowed', [DisplayPath(APath),
            LPair.JsonString.Value]));
    end;
    if LProps <> nil then
      for LPair in LProps do
      begin
        LValue := LObject.GetValue(LPair.JsonString.Value);
        if LValue <> nil then
          ValidateNode(LPair.JsonValue, LValue, PropertyPath(APath, LPair.JsonString.Value), AProblems);
      end;
  end;

  if AValue is TJSONArray then
  begin
    LItems := LSchema.GetValue('items');
    if LItems is TJSONObject then
    begin
      LArray := TJSONArray(AValue);
      for I := 0 to LArray.Count - 1 do
        ValidateNode(LItems, LArray.Items[I], Format('%s[%d]', [APath, I]), AProblems);
    end;
  end;
end;

function KXChatValidateArguments(const ASchema, AArguments: string): string;
var
  LSchema, LArguments: TJSONValue;
  LProblems: TStringList;
begin
  LArguments := nil;
  LSchema := ParseValue(ASchema);
  try
    // No schema, or one that does not parse: nothing to hold the arguments to.
    if not (LSchema is TJSONObject) then
      Exit('');
    LArguments := ParseValue(AArguments);
    if Trim(AArguments) = '' then
      LArguments := TJSONObject.Create;
    if not (LArguments is TJSONObject) then
      Exit('the arguments are not a complete JSON object');
    LProblems := TStringList.Create;
    try
      ValidateNode(LSchema, LArguments, '', LProblems);
      Result := string.Join('; ', LProblems.ToStringArray);
    finally
      LProblems.Free;
    end;
  finally
    LArguments.Free;
    LSchema.Free;
  end;
end;

end.
