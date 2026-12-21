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
///  The Help Chat skill <c>new_record</c>: the form of a new record, opened
///  with the values the user asked for already in it. The user reads it and
///  saves it: nothing is written by the assistant.
///
///  Three steps, each where it can be done safely:
///  <list type="bullet">
///   <item>the catalog (<see cref="KXChatPrefillCatalogText" />): the fields
///   the model may fill, by view, from the metadata, on the thread of the
///   request;</item>
///   <item>the resolution (<see cref="KXChatResolvePrefill" />): the values
///   of the model checked one by one against the field they are meant for, a
///   lookup resolved by the text the user sees, the outcome described for the
///   model. Values come out in the form the form itself posts (ISO dates, a
///   dot as decimal separator, the key of a lookup);</item>
///   <item>the form (<see cref="KXChatApplyPrefill" />): the Add form of the
///   view writes those values into its new record, after the defaults and
///   the rules for a new record, and checks again that each field may be
///   filled on insert.</item>
///  </list>
///  No record of the view is read; a lookup is searched as the user would
///  search it, and only how many items match goes back to the model.
/// </summary>
unit Kitto.Chat.Prefill;

{$I Kitto.Defines.inc}

interface

uses
  Kitto.Metadata.Views,
  Kitto.Metadata.DataView;

const
  /// <summary>Fields of a view listed at most in the catalog.</summary>
  KX_SKILL_MAX_PREFILL_FIELDS = 40;
  /// <summary>Values a single call may set at most.</summary>
  KX_SKILL_MAX_PREFILL_VALUES = 60;
  /// <summary>Items of a lookup looked at at most while resolving a text.</summary>
  KX_SKILL_MAX_PREFILL_LOOKUP_ROWS = 50;

/// <summary>
///  True when the user could type a value into the field of a new record:
///  visible, insertable, not read-only, and not a file, a picture or a blob.
///  Both the catalog and the form ask this, so a field the model is told about
///  is a field the form accepts.
/// </summary>
function KXChatIsPrefillable(const AField: TKViewField): Boolean;

/// <summary>
///  The fields of the main table of a data view that can be filled, for the
///  catalog: <c>ID "Label" (kind, required)</c>, separated by semicolons; a
///  lookup says what it chooses from, a field with allowed values lists them.
///  Empty for a view that is not a data view or has no such field.
/// </summary>
function KXChatPrefillFieldsText(const AView: TKView): string;

/// <summary>
///  The part of the catalog for <c>new_record</c>: a header that says how
///  values are written, then one line per view with its title and its fields.
///  Views with no field to fill are left out; empty when none is left.
///  ATitles goes with AViews by position (empty: the label of the view).
/// </summary>
function KXChatPrefillCatalogText(const AViews: TArray<TKView>;
  const ATitles: TArray<string>): string;

/// <summary>
///  Checks a value for a field that is not a lookup and turns it into what
///  the form posts: a date as yyyy-mm-dd (also accepted: dd/mm/yyyy), a time as
///  hh:nn, a date and time as "yyyy-mm-dd hh:nn", a number with a dot, a
///  boolean as true/false (also yes/no, si/no, 1/0), a value among the allowed
///  ones as its key (by key or by label). False with the reason in AProblem
///  when the text does not fit the field.
/// </summary>
function KXChatPrefillValue(const AField: TKViewField; const AText: string;
  out ACanonical, AProblem: string): Boolean;

/// <summary>
///  Resolves the values the model asked for (<c>[{"field": id, "value":
///  text}]</c>) against the fields of a new record of AView. A field is found
///  by its id, its column or its label; a lookup by the text of its items
///  (exact first, else the only one containing it). Returns the values to put
///  in the form, as a JSON object keyed by the field names the form posts
///  (empty when none is usable), and in AReport one line per value saying
///  what was set or why not.
/// </summary>
function KXChatResolvePrefill(const AView: TKView; const AValuesJson: string;
  out AReport: string): string;

/// <summary>
///  Writes the values of <see cref="KXChatResolvePrefill" /> into the new
///  record of an Add form. Each field is checked again
///  (<see cref="KXChatIsPrefillable" />) and converted as a posted value is;
///  anything else in the JSON is ignored, as is a value that does not convert.
///  The captions of the lookups are refreshed afterwards.
/// </summary>
procedure KXChatApplyPrefill(const ARecord: TKViewTableRecord;
  const AViewTable: TKViewTable; const ACanonicalJson: string);

implementation

uses
  System.SysUtils,
  System.StrUtils,
  System.JSON,
  System.Generics.Collections,
  Data.DB,
  EF.Tree,
  EF.Types,
  EF.DB,
  EF.Localization,
  Kitto.Config,
  Kitto.SQL,
  Kitto.Auth,
  Kitto.AccessControl,
  Kitto.Chat.Provider;

function KXChatIsPrefillable(const AField: TKViewField): Boolean;
begin
  // A field the access controller denies is not in the form, nor in its
  // record (TKViewTableStore.SetupFields leaves it out): offered to the model,
  // its value would stop the form from opening.
  Result := Assigned(AField) and AField.IsVisible and AField.CanInsert and
    not AField.IsReadOnly and
    // (Asked only where there is a user to ask about: within a request.)
    ((TKAccessController.Current = nil) or (TKAuthenticator.Current = nil) or
      AField.IsAccessGranted(ACM_READ)) and
    not (AField.IsBlob and not (AField.DataType is TEFMemoDataType)) and
    not (AField.DataType is TKFileReferenceDataType);
end;

function FieldId(const AField: TKViewField): string;
begin
  Result := AField.AliasedName;
end;

function KindOfValue(const AField: TKViewField): string;
var
  LType: TEFDataType;
begin
  if AField.IsReference then
  begin
    Result := 'chosen from a list';
    if Assigned(AField.ModelField) and Assigned(AField.ModelField.ReferencedModel) then
      Result := Result + ' of ' +
        KXChatPromptField(AField.ModelField.ReferencedModel.PluralDisplayLabel, 60);
    Result := Result + ': give the text the user sees';
    Exit;
  end;
  LType := AField.DataType;
  if LType is TEFMemoDataType then
    Result := 'long text'
  else if LType is TEFStringDataType then
  begin
    Result := 'text';
    if AField.Size > 0 then
      Result := Result + Format(' up to %d characters', [AField.Size]);
  end
  else if LType is TEFDateTimeDataType then
    Result := 'date and time, yyyy-mm-dd hh:nn'
  else if LType is TEFDateDataType then
    Result := 'date, yyyy-mm-dd'
  else if LType is TEFTimeDataType then
    Result := 'time, hh:nn'
  else if LType is TEFBooleanDataType then
    Result := 'true or false'
  else if LType is TEFIntegerDataType then
    Result := 'whole number'
  else if LType is TEFCurrencyDataType then
    Result := 'amount'
  else if (LType is TEFFloatDataType) or (LType is TEFDecimalDataType) then
    Result := 'number'
  else
    Result := '';
end;

procedure AppendField(const ASb: TStringBuilder; const AField: TKViewField);
var
  LText: string;
  LValues: TEFPairs;
  I: Integer;
begin
  ASb.Append(KXChatPromptField(FieldId(AField), 60));
  LText := KXChatPromptField(_(AField.DisplayLabel), 80);
  if (LText <> '') and not SameText(LText, FieldId(AField)) then
    ASb.Append(' "').Append(LText).Append('"');
  LValues := AField.AllowedValues;
  if Length(LValues) > 0 then
  begin
    ASb.Append(' (one of:');
    for I := 0 to High(LValues) do
    begin
      if I >= 20 then
      begin
        ASb.Append(' ...');
        Break;
      end;
      if I > 0 then
        ASb.Append(',');
      ASb.Append(' ').Append(KXChatPromptField(_(LValues[I].Value), 40));
    end;
  end
  else
  begin
    LText := KindOfValue(AField);
    ASb.Append(' (').Append(LText);
  end;
  if AField.IsRequired then
    ASb.Append(', required');
  ASb.Append(')');
end;

function KXChatPrefillFieldsText(const AView: TKView): string;
var
  LSb: TStringBuilder;
  LTable: TKViewTable;
  I, LCount: Integer;
begin
  Result := '';
  if not (AView is TKDataView) then
    Exit;
  LTable := TKDataView(AView).MainTable;
  LSb := TStringBuilder.Create;
  try
    LCount := 0;
    for I := 0 to LTable.FieldCount - 1 do
    begin
      if not KXChatIsPrefillable(LTable.Fields[I]) then
        Continue;
      if LCount >= KX_SKILL_MAX_PREFILL_FIELDS then
      begin
        LSb.Append('; ...');
        Break;
      end;
      if LCount > 0 then
        LSb.Append('; ');
      AppendField(LSb, LTable.Fields[I]);
      Inc(LCount);
    end;
    Result := LSb.ToString;
  finally
    LSb.Free;
  end;
end;

function KXChatPrefillCatalogText(const AViews: TArray<TKView>;
  const ATitles: TArray<string>): string;
var
  I: Integer;
  LFields, LTitle: string;
begin
  Result := '';
  for I := 0 to High(AViews) do
  begin
    if not Assigned(AViews[I]) then
      Continue;
    LFields := KXChatPrefillFieldsText(AViews[I]);
    if LFields = '' then
      Continue;
    LTitle := '';
    if I <= High(ATitles) then
      LTitle := ATitles[I];
    if LTitle = '' then
      LTitle := _(AViews[I].DisplayLabel);
    Result := Result + #10'- view ' + KXChatPromptField(AViews[I].PersistentName, 80) +
      ' "' + KXChatPromptField(LTitle, 80) + '": ' + LFields;
  end;
  if Result <> '' then
    Result := 'New records the assistant can prepare (new_record, by view; values by field ' +
      'id, as the user said them; the form opens filled in and the user saves it):' + Result;
end;

// yyyy-mm-dd, or dd/mm/yyyy (dd.mm.yyyy, dd-mm-yyyy) as people write it here.
function ParseDate(const AText: string; out ADate: TDateTime): Boolean;
var
  LParts: TArray<string>;
  LY, LM, LD: Integer;
begin
  Result := False;
  LParts := Trim(AText).Split(['-', '/', '.']);
  if Length(LParts) <> 3 then
    Exit;
  if Length(LParts[0]) = 4 then
  begin
    if not (TryStrToInt(LParts[0], LY) and TryStrToInt(LParts[1], LM) and TryStrToInt(LParts[2], LD)) then
      Exit;
  end
  else if Length(LParts[2]) = 4 then
  begin
    if not (TryStrToInt(LParts[2], LY) and TryStrToInt(LParts[1], LM) and TryStrToInt(LParts[0], LD)) then
      Exit;
  end
  else
    Exit;
  Result := TryEncodeDate(LY, LM, LD, ADate);
end;

function ParseTime(const AText: string; out ATime: TDateTime): Boolean;
var
  LParts: TArray<string>;
  LH, LN, LS: Integer;
begin
  Result := False;
  LParts := Trim(AText).Split([':', '.']);
  if not (Length(LParts) in [2, 3]) then
    Exit;
  LS := 0;
  if not (TryStrToInt(LParts[0], LH) and TryStrToInt(LParts[1], LN)) then
    Exit;
  if (Length(LParts) = 3) and not TryStrToInt(LParts[2], LS) then
    Exit;
  Result := TryEncodeTime(LH, LN, LS, 0, ATime);
end;

function KXChatPrefillValue(const AField: TKViewField; const AText: string;
  out ACanonical, AProblem: string): Boolean;
var
  LType: TEFDataType;
  LText, LNumber: string;
  LValues: TEFPairs;
  LDate, LTime: TDateTime;
  LInt: Int64;
  LFloat: Double;
  LAt, I: Integer;
begin
  Assert(Assigned(AField), 'KXChatPrefillValue needs a field');
  ACanonical := '';
  AProblem := '';
  LText := Trim(AText);
  LValues := AField.AllowedValues;
  if Length(LValues) > 0 then
  begin
    for I := 0 to High(LValues) do
      if SameText(LText, LValues[I].Key) or SameText(LText, _(LValues[I].Value)) or
        SameText(LText, LValues[I].Value) then
      begin
        ACanonical := LValues[I].Key;
        Exit(True);
      end;
    AProblem := 'it is not one of the allowed values';
    Exit(False);
  end;
  LType := AField.DataType;
  if LType is TEFDateTimeDataType then
  begin
    LText := StringReplace(LText, 'T', ' ', []);
    LAt := Pos(' ', LText);
    if LAt = 0 then
    begin
      Result := ParseDate(LText, LDate);
      LTime := 0;
    end
    else
      Result := ParseDate(Copy(LText, 1, LAt - 1), LDate) and
        ParseTime(Copy(LText, LAt + 1, MaxInt), LTime);
    if Result then
      ACanonical := FormatDateTime('yyyy-mm-dd', LDate) + ' ' + FormatDateTime('hh:nn', LTime)
    else
      AProblem := 'it is not a date and time (yyyy-mm-dd hh:nn)';
  end
  else if LType is TEFDateDataType then
  begin
    Result := ParseDate(LText, LDate);
    if Result then
      ACanonical := FormatDateTime('yyyy-mm-dd', LDate)
    else
      AProblem := 'it is not a date (yyyy-mm-dd)';
  end
  else if LType is TEFTimeDataType then
  begin
    Result := ParseTime(LText, LTime);
    if Result then
      ACanonical := FormatDateTime('hh:nn', LTime)
    else
      AProblem := 'it is not a time (hh:nn)';
  end
  else if LType is TEFBooleanDataType then
  begin
    Result := True;
    if MatchText(LText, ['true', 'yes', 'si', 's'#$00EC, '1', 'y', 'on']) then
      ACanonical := 'true'
    else if MatchText(LText, ['false', 'no', '0', 'n', 'off']) then
      ACanonical := 'false'
    else
    begin
      Result := False;
      AProblem := 'it is neither true nor false';
    end;
  end
  else if LType is TEFIntegerDataType then
  begin
    Result := TryStrToInt64(LText, LInt);
    if Result then
      ACanonical := IntToStr(LInt)
    else
      AProblem := 'it is not a whole number';
  end
  else if LType is TEFDecimalNumericDataTypeBase then
  begin
    // A dot or a comma as the decimal separator; no thousands separator.
    LNumber := StringReplace(LText, ',', '.', []);
    Result := TryStrToFloat(LNumber, LFloat, TFormatSettings.Invariant);
    if Result then
      ACanonical := FloatToStr(LFloat, TFormatSettings.Invariant)
    else
      AProblem := 'it is not a number';
  end
  else
  begin
    Result := True;
    if (LType is TEFStringDataType) and not (LType is TEFMemoDataType) and
      (AField.Size > 0) and (Length(LText) > AField.Size) then
    begin
      Result := False;
      AProblem := Format('it is longer than %d characters', [AField.Size]);
    end
    else
      ACanonical := LText;
  end;
end;

// The field of a new record the model means: by id, by column, by label.
function FindPrefillField(const ATable: TKViewTable; const AName: string): TKViewField;
var
  I: Integer;
  LField: TKViewField;
begin
  for I := 0 to ATable.FieldCount - 1 do
  begin
    LField := ATable.Fields[I];
    if SameText(LField.AliasedName, AName) or SameText(LField.FieldNamesForUpdate, AName) or
      SameText(LField.FieldName, AName) then
      Exit(LField);
  end;
  for I := 0 to ATable.FieldCount - 1 do
  begin
    LField := ATable.Fields[I];
    if SameText(_(LField.DisplayLabel), AName) or SameText(LField.DisplayLabel, AName) then
      Exit(LField);
  end;
  Result := nil;
end;

// The item of a lookup whose text is AText: searched as the lookup of the form
// searches (LookupSearchModel, by default "contains"), the exact text first,
// else the only item found. ACount is how many items were found.
function ResolveReference(const AField: TKViewField; const AText: string;
  out AKey, ACaption: string; out ACount: Integer): Boolean;
var
  LStore: TKViewTableStore;
  LRecord: TKViewTableRecord;
  LQuery: TEFDBQuery;
  LBuilder: TKSQLBuilder;
  LKey, LCaption, LFirstKey, LFirstCaption: string;
  LExact: Integer;
begin
  AKey := '';
  ACaption := '';
  ACount := 0;
  LExact := 0;
  LStore := AField.Table.CreateStore;
  try
    LRecord := LStore.Records.AppendAndInitialize;
    LQuery := TKConfig.DatabaseFor(AField.Table.DatabaseName).CreateDBQuery;
    try
      LBuilder := TKSQLBuilder.Create;
      try
        LBuilder.BuildLookupSelectStatement(AField, LQuery, AText, LRecord);
      finally
        LBuilder.Free;
      end;
      LQuery.Open;
      try
        while not LQuery.DataSet.Eof and (ACount < KX_SKILL_MAX_PREFILL_LOOKUP_ROWS) do
        begin
          LKey := TKSQLBuilder.GetLookupKeyValue(AField, LQuery.DataSet);
          if LQuery.DataSet.FieldCount > 1 then
            LCaption := LQuery.DataSet.Fields[LQuery.DataSet.FieldCount - 1].AsString
          else
            LCaption := LKey;
          Inc(ACount);
          if ACount = 1 then
          begin
            LFirstKey := LKey;
            LFirstCaption := LCaption;
          end;
          if SameText(Trim(LCaption), Trim(AText)) then
          begin
            Inc(LExact);
            AKey := LKey;
            ACaption := LCaption;
          end;
          LQuery.DataSet.Next;
        end;
      finally
        LQuery.Close;
      end;
    finally
      LQuery.Free;
    end;
  finally
    LStore.Free;
  end;
  if LExact = 1 then
    Exit(True);
  if (LExact = 0) and (ACount = 1) then
  begin
    AKey := LFirstKey;
    ACaption := LFirstCaption;
    Exit(True);
  end;
  if LExact > 1 then
    ACount := LExact;
  AKey := '';
  ACaption := '';
  Result := False;
end;

function KXChatResolvePrefill(const AView: TKView; const AValuesJson: string;
  out AReport: string): string;
var
  LTable: TKViewTable;
  LValue: TJSONValue;
  LItems: TJSONArray;
  LResult: TJSONObject;
  LField: TKViewField;
  LName, LText, LCanonical, LProblem, LCaption, LLabel: string;
  LCount, I, LSet: Integer;
  LUnknown: Boolean;

  procedure Line(const AText: string);
  begin
    AReport := AReport + IfThen(AReport <> '', #10) + '- ' + AText;
  end;

begin
  Result := '';
  AReport := '';
  if not (AView is TKDataView) then
  begin
    AReport := 'This screen has no records to prepare.';
    Exit;
  end;
  LTable := TKDataView(AView).MainTable;
  LValue := nil;
  if Trim(AValuesJson) <> '' then
    LValue := TJSONObject.ParseJSONValue(AValuesJson);
  LResult := TJSONObject.Create;
  try
    LSet := 0;
    LUnknown := False;
    if LValue is TJSONArray then
    begin
      LItems := TJSONArray(LValue);
      for I := 0 to LItems.Count - 1 do
      begin
        if I >= KX_SKILL_MAX_PREFILL_VALUES then
        begin
          Line('the other values were ignored: too many');
          Break;
        end;
        if not (LItems.Items[I] is TJSONObject) then
          Continue;
        LName := Trim(TJSONObject(LItems.Items[I]).GetValue<string>('field', ''));
        LText := Trim(TJSONObject(LItems.Items[I]).GetValue<string>('value', ''));
        if LName = '' then
          Continue;
        LField := FindPrefillField(LTable, LName);
        if not Assigned(LField) then
        begin
          Line(KXChatPromptField(LName, 60) + ': there is no such field in the form');
          LUnknown := True;
          Continue;
        end;
        LLabel := KXChatPromptField(FieldId(LField), 60);
        if not KXChatIsPrefillable(LField) then
        begin
          Line(LLabel + ': it cannot be filled in a new record');
          Continue;
        end;
        if LText = '' then
        begin
          Line(LLabel + ': no value given, left as it is');
          Continue;
        end;
        if LField.IsReference and (Length(LField.AllowedValues) = 0) then
        begin
          if ResolveReference(LField, LText, LCanonical, LCaption, LCount) then
          begin
            LResult.AddPair(LField.FieldNamesForUpdate, LCanonical);
            Inc(LSet);
            if SameText(Trim(LCaption), LText) then
              Line(LLabel + ': set')
            else
              // Which item it is the user sees on the form. Its text is not
              // told to the model: the items of a list are the application's
              // data, and this skill is offered without access to the data.
              Line(LLabel + ': set to the only item containing "' +
                KXChatPromptField(LText, 60) + '"');
          end
          else if LCount = 0 then
            Line(LLabel + ': no item of the list matches "' + KXChatPromptField(LText, 60) + '", left empty')
          else
            Line(LLabel + Format(': %d items of the list match "', [LCount]) +
              KXChatPromptField(LText, 60) + '", left empty: the user picks one in the form, or says more');
          Continue;
        end;
        if KXChatPrefillValue(LField, LText, LCanonical, LProblem) then
        begin
          LResult.AddPair(LField.FieldNamesForUpdate, LCanonical);
          Inc(LSet);
          Line(LLabel + ': set');
        end
        else
          Line(LLabel + ': "' + KXChatPromptField(LText, 60) + '" not set, ' + LProblem);
      end;
    end;
    // A name the model made up, often a word of the user's ("company name"
    // for a field labelled "Name"): it is told the fields, to try again.
    if LUnknown then
      Line('the fields of this form are: ' + KXChatPrefillFieldsText(AView));
    if AReport = '' then
      AReport := '- no value was given';
    if LSet > 0 then
      Result := LResult.ToJSON;
  finally
    LResult.Free;
    LValue.Free;
  end;
end;

procedure KXChatApplyPrefill(const ARecord: TKViewTableRecord;
  const AViewTable: TKViewTable; const ACanonicalJson: string);
var
  LValue: TJSONValue;
  LPair: TJSONPair;
  LField: TKViewField;
  LText: string;
  LApplied: Boolean;
  I, J: Integer;
begin
  Assert(Assigned(ARecord), 'KXChatApplyPrefill needs a record');
  Assert(Assigned(AViewTable), 'KXChatApplyPrefill needs a view table');
  if Trim(ACanonicalJson) = '' then
    Exit;
  LApplied := False;
  LValue := TJSONObject.ParseJSONValue(ACanonicalJson);
  try
    if not (LValue is TJSONObject) then
      Exit;
    for J := 0 to TJSONObject(LValue).Count - 1 do
    begin
      LPair := TJSONObject(LValue).Pairs[J];
      if not (LPair.JsonValue is TJSONString) then
        Continue;
      LField := nil;
      for I := 0 to AViewTable.FieldCount - 1 do
        if SameText(AViewTable.Fields[I].FieldNamesForUpdate, LPair.JsonString.Value) then
        begin
          LField := AViewTable.Fields[I];
          Break;
        end;
      if not KXChatIsPrefillable(LField) then
        Continue;
      LText := LPair.JsonValue.Value;
      try
        // As a posted value is written (TKWebApplication.PopulateRecordFieldFromPost).
        if LField.DataType is TEFBooleanDataType then
          ARecord.FieldByName(LField.FieldNamesForUpdate).Value := SameText(LText, 'true')
        else if LField.DataType is TEFDateTimeDataType then
          ARecord.FieldByName(LField.FieldNamesForUpdate).Value := LField.DataType.ValueToDateTime(LText)
        else if LField.DataType is TEFDateDataType then
          ARecord.FieldByName(LField.FieldNamesForUpdate).Value := LField.DataType.ValueToDate(LText)
        else if LField.DataType is TEFTimeDataType then
          ARecord.FieldByName(LField.FieldNamesForUpdate).Value := LField.DataType.ValueToTime(LText)
        else if LField.DataType is TEFIntegerDataType then
          ARecord.FieldByName(LField.FieldNamesForUpdate).Value := StrToInt64(LText)
        else if LField.DataType is TEFDecimalNumericDataTypeBase then
          ARecord.FieldByName(LField.FieldNamesForUpdate).Value :=
            StrToFloat(LText, TFormatSettings.Invariant)
        else
          ARecord.FieldByName(LField.FieldNamesForUpdate).Value := LText;
        LApplied := True;
      except
        // A value that does not convert stays out: the form opens without it.
        on EConvertError do ;
        on EVariantError do ;
      end;
    end;
  finally
    LValue.Free;
  end;
  if LApplied then
    ARecord.RefreshDerivedReferenceValues;
end;

end.
