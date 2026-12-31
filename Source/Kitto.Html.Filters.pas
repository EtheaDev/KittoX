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
///  KittoX filter support for the List controller.
///  Provides the filter registry, filter base classes for design-time
///  identification (used by KIDE), and the BuildFilterExpression utility
///  that builds SQL WHERE clauses from filter values.
///  Replaces Kitto.Ext.Filters from Kitto3.
/// </summary>
unit Kitto.Html.Filters;

{$I Kitto.Defines.inc}

interface

uses
  System.SysUtils,
  EF.Types,
  EF.Tree;

const
  DEFAULT_FILTER_WIDTH = 20;

type
  /// <summary>
  ///  Callback that returns the filter value for a given filter item index.
  ///  Used by BuildFilterExpression to abstract request parameter reading.
  /// </summary>
  TKXFilterValueGetter = reference to function(AIndex: Integer): string;

  /// <summary>
  ///  Keeps track of all registered filter classes. Used by KIDE designer
  ///  to identify filter types at design time.
  /// </summary>
  TKXFilterRegistry = class(TEFRegistry)
  private
    class var FInstance: TKXFilterRegistry;
    class function GetInstance: TKXFilterRegistry; static;
  public
    /// <summary>The singleton filter-class registry (used by KIDE at design time).</summary>
    class property Instance: TKXFilterRegistry read GetInstance;
    class destructor Destroy;
  end;

  /// <summary>Base class for list-based filters.</summary>
  TKListFilterBase = class
  end;

  /// <summary>Static list filter.</summary>
  TKListFilter = class(TKListFilterBase)
  end;

  /// <summary>Dynamic list filter.</summary>
  TKDynaListFilter = class(TKListFilterBase)
  end;

  /// <summary>Base class for button-list filters.</summary>
  TKButtonListFilterBase = class
  end;

  /// <summary>Button list filter.</summary>
  TKButtonListFilter = class(TKButtonListFilterBase)
  end;

  /// <summary>Dynamic button list filter.</summary>
  TKDynaButtonListFilter = class(TKButtonListFilterBase)
  end;

  /// <summary>Free text search filter.</summary>
  TKFreeSearchFilter = class
  end;

  /// <summary>Date search filter.</summary>
  TKDateSearchFilter = class
  end;

  /// <summary>Boolean search filter.</summary>
  TKBooleanSearchFilter = class
  end;

  /// <summary>Numeric search filter.</summary>
  TKNumericSearchFilter = class
  end;

  /// <summary>Time search filter.</summary>
  TKTimeSearchFilter = class
  end;

  /// <summary>DateTime search filter.</summary>
  TKDateTimeSearchFilter = class
  end;

  /// <summary>Date range filter: two dates, from and to.</summary>
  TKDateRangeSearchFilter = class
  end;

/// <summary>
///  Builds a SQL WHERE clause from all active filter values.
///  AItemsNode: the Filters/Items node from the view config.
///  AConnector: 'and' or 'or'.
///  AGetValue: callback to retrieve the current value for each filter index.
///  AViewTable: the TKViewTable the filters are on, for the filters that
///  name a field; nil: the view AItemsNode belongs to (none for a copy of
///  the node).
/// </summary>
function BuildFilterExpression(AItemsNode: TEFNode;
  const AConnector: string; AGetValue: TKXFilterValueGetter;
  const AViewTable: TObject = nil): string;

/// <summary>
///  The value of the filter at AIndex as posted by the filter panel: field
///  f_N, or for a DateTimeSearch, whose date and time are two fields (f_N__date,
///  f_N__time), the two joined as 'YYYY-MM-DDTHH:MM' (time 00:00 when only the
///  date is set; nothing without a date). AGetField reads a posted field.
/// </summary>
function GetPostedFilterValue(const AIndex: Integer;
  const AGetField: TFunc<string, string>): string;

/// <summary>
///  The options of a List or ButtonList filter: with a FieldName, the
///  AllowedValues of that field of the view (or of its model), labels
///  translated; then the filter's own Items, if any. Key and label.
///  AViewTable as in BuildFilterExpression.
/// </summary>
function KXFilterListOptions(const ANode: TEFNode; const AViewTable: TObject = nil): TEFPairs;

const
  /// <summary>Joins the two dates of a DateRangeSearch in its value.</summary>
  KX_FILTER_RANGE_SEPARATOR = '..';

implementation

uses
  System.StrUtils,
  System.DateUtils,
  EF.SQL,
  EF.DB,
  EF.Localization,
  Kitto.Config,
  Kitto.Metadata.Models,
  Kitto.Metadata.DataView;

// The table of the view whose filter ANode belongs to: up the tree to the
// view. Nil for a node outside a view (a filter built in code).
function FilterViewTable(const ANode: TEFTree): TKViewTable;
var
  LTree: TEFTree;
begin
  Result := nil;
  LTree := ANode;
  while Assigned(LTree) do
  begin
    if LTree is TKViewTable then
      Exit(TKViewTable(LTree));
    if LTree is TKDataView then
      Exit(TKDataView(LTree).MainTable);
    if not (LTree is TEFNode) then
      Break;
    LTree := TEFNode(LTree).Parent;
  end;
end;

function FilterModelField(const AViewTable: TKViewTable; const AFieldName: string): TKModelField;
var
  LViewTable: TKViewTable;
  LViewField: TKViewField;
begin
  Result := nil;
  LViewTable := AViewTable;
  if not Assigned(LViewTable) or (AFieldName = '') then
    Exit;
  LViewField := LViewTable.FindField(AFieldName);
  if Assigned(LViewField) then
    Result := LViewField.ModelField
  else if Assigned(LViewTable.Model) then
    Result := LViewTable.Model.FindField(AFieldName);
end;

// The SQL of AFieldName: the column of the field of the view, qualified as in
// the query; of the model, by its name; otherwise as written (an expression).
function FilterColumn(const AViewTable: TKViewTable; const AFieldName: string): string;
var
  LViewField: TKViewField;
  LModelField: TKModelField;
begin
  Result := Trim(AFieldName);
  if not Assigned(AViewTable) or (Result = '') then
    Exit;
  LViewField := AViewTable.FindField(Result);
  if Assigned(LViewField) and not LViewField.IsReference then
    Exit(LViewField.QualifiedDBNameOrExpression);
  LModelField := FilterModelField(AViewTable, Result);
  if Assigned(LModelField) then
    Result := LModelField.DBColumnNameOrExpression;
end;

function FilterAllowedValues(const ANode: TEFNode; const AViewTable: TKViewTable): TEFPairs;
var
  LModelField: TKModelField;
  I: Integer;
begin
  Result := nil;
  LModelField := FilterModelField(AViewTable, ANode.GetString('FieldName'));
  if not Assigned(LModelField) then
    Exit;
  Result := Copy(LModelField.AllowedValues);
  for I := 0 to High(Result) do
    Result[I].Value := _(Result[I].Value);
end;

// The view table given, or the one ANode belongs to.
function ResolveViewTable(const ANode: TEFNode; const AViewTable: TObject): TKViewTable;
begin
  if AViewTable is TKViewTable then
    Result := TKViewTable(AViewTable)
  else
    Result := FilterViewTable(ANode);
end;

function KXFilterListOptions(const ANode: TEFNode; const AViewTable: TObject): TEFPairs;
var
  LItems: TEFNode;
  I: Integer;
begin
  Result := FilterAllowedValues(ANode, ResolveViewTable(ANode, AViewTable));
  LItems := ANode.FindNode('Items');
  if Assigned(LItems) then
    for I := 0 to LItems.ChildCount - 1 do
      Result := Result + [TEFPair.Create(LItems.Children[I].Name, _(LItems.Children[I].AsExpandedString))];
end;

// The expression of the option AKey of a List or ButtonList: an item of its
// own, else an allowed value of its FieldName; '' if it is neither.
function FilterListExpression(const ANode: TEFNode; const AViewTable: TKViewTable; const AKey: string): string;
var
  LItems, LItem: TEFNode;
  LPair: TEFPair;
begin
  Result := '';
  LItems := ANode.FindNode('Items');
  if Assigned(LItems) then
  begin
    LItem := LItems.FindNode(AKey);
    if Assigned(LItem) then
      Exit(LItem.GetExpandedString('Expression'));
  end;
  for LPair in FilterAllowedValues(ANode, AViewTable) do
    if LPair.Key = AKey then
    begin
      Result := ANode.GetExpandedString('ExpressionTemplate');
      if Result = '' then
        Result := FilterColumn(AViewTable, ANode.GetString('FieldName')) + ' = ''{value}''';
      SQLReplaceUserValue(Result, '{value}', AKey);
      Exit;
    end;
end;

// A date for the database of the view: the form that every engine reads the
// same way whatever the language of the session.
function FilterDateLiteral(const AViewTable: TKViewTable; const ADate: TDateTime): string;
var
  LIsSQLServer: Boolean;
begin
  LIsSQLServer := False;
  if Assigned(AViewTable) then
    LIsSQLServer := TKConfig.DatabaseFor(AViewTable.DatabaseName).DBEngineType is TEFSQLServerDBEngineType;
  if LIsSQLServer then
    Result := '''' + FormatDateTime('yyyymmdd', ADate) + ''''
  else
    Result := 'DATE ''' + FormatDateTime('yyyy-mm-dd', ADate) + '''';
end;

function TryISODate(const AText: string; out ADate: TDateTime): Boolean;
var
  LYear, LMonth, LDay: Integer;
begin
  Result := (Length(AText) = 10) and (AText[5] = '-') and (AText[8] = '-')
    and TryStrToInt(Copy(AText, 1, 4), LYear) and TryStrToInt(Copy(AText, 6, 2), LMonth)
    and TryStrToInt(Copy(AText, 9, 2), LDay) and (LYear >= 1000)
    and TryEncodeDate(LYear, LMonth, LDay, ADate);
end;

// From and to of a DateRangeSearch: the upper bound is the day after, so that
// the last day is whole on a column with the time too.
function FilterDateRangeExpression(const ANode: TEFNode; const AViewTable: TKViewTable; const AValue: string): string;
var
  LColumn, LFrom, LTo: string;
  LDate: TDateTime;
  LPos: Integer;
begin
  Result := '';
  LColumn := FilterColumn(AViewTable, ANode.GetString('FieldName'));
  if LColumn = '' then
    Exit;
  LPos := Pos(KX_FILTER_RANGE_SEPARATOR, AValue);
  if LPos = 0 then
    Exit;
  LFrom := Trim(Copy(AValue, 1, LPos - 1));
  LTo := Trim(Copy(AValue, LPos + Length(KX_FILTER_RANGE_SEPARATOR), MaxInt));
  if TryISODate(LFrom, LDate) then
    Result := LColumn + ' >= ' + FilterDateLiteral(AViewTable, LDate);
  if TryISODate(LTo, LDate) then
  begin
    if Result <> '' then
      Result := Result + ' and ';
    Result := Result + LColumn + ' < ' + FilterDateLiteral(AViewTable, IncDay(LDate));
  end;
end;

// A NumericSearch on the columns of Fields: equal to any of them; with
// AbsoluteValue, compared without the sign. A value that is not a number
// matches nothing.
function FilterNumericFieldsExpression(const ANode: TEFNode; const AViewTable: TKViewTable; const AValue: string): string;
var
  LNumber: Double;
  LText, LColumn: string;
  LAbsolute: Boolean;
  LFields: TArray<string>;
  LField: string;
begin
  if not TryStrToFloat(StringReplace(Trim(AValue), ',', '.', []), LNumber, TFormatSettings.Invariant) then
    Exit('1 = 0');
  LAbsolute := ANode.GetBoolean('AbsoluteValue');
  if LAbsolute then
    LNumber := Abs(LNumber);
  LText := FloatToStr(LNumber, TFormatSettings.Invariant);
  Result := '';
  LFields := ANode.GetString('Fields').Split([',']);
  for LField in LFields do
  begin
    LColumn := FilterColumn(AViewTable, LField);
    if LColumn = '' then
      Continue;
    if LAbsolute then
      LColumn := 'abs(' + LColumn + ')';
    if Result <> '' then
      Result := Result + ' or ';
    Result := Result + LColumn + ' = ' + LText;
  end;
end;

function GetPostedFilterValue(const AIndex: Integer;
  const AGetField: TFunc<string, string>): string;
var
  LName, LDate, LTime: string;
begin
  LName := 'f_' + IntToStr(AIndex);
  Result := AGetField(LName);
  if Result <> '' then
    Exit;
  // A DateRangeSearch: from and to, either of them may be empty.
  LDate := AGetField(LName + '__from');
  LTime := AGetField(LName + '__to');
  if (LDate <> '') or (LTime <> '') then
    Exit(LDate + KX_FILTER_RANGE_SEPARATOR + LTime);
  LDate := AGetField(LName + '__date');
  if LDate = '' then
    Exit;
  LTime := AGetField(LName + '__time');
  if LTime = '' then
    LTime := '00:00';
  Result := LDate + 'T' + LTime;
end;

{ TKXFilterRegistry }

class destructor TKXFilterRegistry.Destroy;
begin
  FreeAndNil(FInstance);
end;

class function TKXFilterRegistry.GetInstance: TKXFilterRegistry;
begin
  if not Assigned(FInstance) then
    FInstance := TKXFilterRegistry.Create;
  Result := FInstance;
end;

function BuildFilterExpression(AItemsNode: TEFNode;
  const AConnector: string; AGetValue: TKXFilterValueGetter;
  const AViewTable: TObject): string;
var
  LViewTable: TKViewTable;
  I, K: Integer;
  LNode: TEFNode;
  LFilterType, LValue, LExpr, LEscapedValue: string;
  LKeys: TArray<string>;
  LBtnConnector, LSubExpr: string;
begin
  Result := '';
  if not Assigned(AItemsNode) then
    Exit;
  LViewTable := ResolveViewTable(AItemsNode, AViewTable);

  for I := 0 to AItemsNode.ChildCount - 1 do
  begin
    LNode := AItemsNode.Children[I];
    LFilterType := LNode.Name;
    LExpr := '';

    // Skip layout-only nodes
    if SameText(LFilterType, 'ColumnBreak') or
       SameText(LFilterType, 'Spacer') or
       SameText(LFilterType, 'ApplyButton') then
      Continue;

    LValue := AGetValue(I);
    if LValue = '' then
      Continue;

    // HTML date/datetime inputs return ISO values ('YYYY-MM-DD' or
    // 'YYYY-MM-DDTHH:MM[:SS]'). For SQL Server 'datetime' columns, the
    // 'YYYY-MM-DD' form is language-dependent: with an Italian session
    // (DATEFORMAT dmy) '2026-04-15' is parsed as yyyy-dd-mm, i.e. day 04
    // / month 15 -> out of range. The basic 'YYYYMMDD[ HH:MM[:SS]]' form
    // (no separators between date components) is always parsed as
    // year-month-day regardless of DATEFORMAT / language, so we rewrite
    // the value here before it gets substituted into the SQL template.
    if SameText(LFilterType, 'DateSearch') and (Length(LValue) = 10) then
      LValue := Copy(LValue, 1, 4) + Copy(LValue, 6, 2) + Copy(LValue, 9, 2)
    else if SameText(LFilterType, 'DateTimeSearch') and (Length(LValue) >= 16) then
      LValue := Copy(LValue, 1, 4) + Copy(LValue, 6, 2) + Copy(LValue, 9, 2) +
                ' ' + Copy(LValue, 12, MaxInt);

    // The value is the user's: SQLReplaceUserValue lets it be a value and
    // nothing else (quoted inside a literal, a number outside one, its '%'
    // kept from the macros the statement still goes through).
    LEscapedValue := LValue;

    if SameText(LFilterType, 'NumericSearch') and (LNode.GetString('Fields') <> '') then
      LExpr := FilterNumericFieldsExpression(LNode, LViewTable, LValue)
    else if SameText(LFilterType, 'DateRangeSearch') then
      LExpr := FilterDateRangeExpression(LNode, LViewTable, LValue)
    else if SameText(LFilterType, 'FreeSearch') or
       SameText(LFilterType, 'DynaList') or
       SameText(LFilterType, 'DateSearch') or
       SameText(LFilterType, 'TimeSearch') or
       SameText(LFilterType, 'NumericSearch') then
    begin
      LExpr := LNode.GetExpandedString('ExpressionTemplate');
      if LExpr <> '' then
        SQLReplaceUserValue(LExpr, '{value}', LEscapedValue);
    end
    else if SameText(LFilterType, 'List') then
      LExpr := FilterListExpression(LNode, LViewTable, LValue)
    else if SameText(LFilterType, 'DateTimeSearch') then
    begin
      LExpr := LNode.GetExpandedString('ExpressionTemplate');
      if LExpr <> '' then
        SQLReplaceUserValue(LExpr, '{value}', LEscapedValue);
    end
    else if SameText(LFilterType, 'BooleanSearch') then
    begin
      // Checkbox only sends value when checked
      LExpr := LNode.GetExpandedString('ExpressionTemplate');
    end
    else if SameText(LFilterType, 'ButtonList') or
            SameText(LFilterType, 'DynaButtonList') then
    begin
      // Value is comma-separated list of selected item keys (e.g. "Blond,Red")
      LBtnConnector := LNode.GetString('Connector', 'or');
      LKeys := LValue.Split([',']);
      LExpr := '';
      for K := 0 to Length(LKeys) - 1 do
      begin
        LSubExpr := FilterListExpression(LNode, LViewTable, Trim(LKeys[K]));
        if LSubExpr <> '' then
        begin
          if LExpr = '' then
            LExpr := '(' + LSubExpr + ')'
          else
            LExpr := LExpr + ' ' + LBtnConnector + ' (' + LSubExpr + ')';
        end;
      end;
    end;

    if LExpr <> '' then
    begin
      if Result = '' then
        Result := '(' + LExpr + ')'
      else
        Result := Result + ' ' + AConnector + ' (' + LExpr + ')';
    end;
  end;
end;

initialization
  TKXFilterRegistry.Instance.RegisterClass('List', TKListFilter);
  TKXFilterRegistry.Instance.RegisterClass('DynaList', TKDynaListFilter);
  TKXFilterRegistry.Instance.RegisterClass('ButtonList', TKButtonListFilter);
  TKXFilterRegistry.Instance.RegisterClass('DynaButtonList', TKDynaButtonListFilter);
  TKXFilterRegistry.Instance.RegisterClass('FreeSearch', TKFreeSearchFilter);
  TKXFilterRegistry.Instance.RegisterClass('DateSearch', TKDateSearchFilter);
  TKXFilterRegistry.Instance.RegisterClass('TimeSearch', TKTimeSearchFilter);
  TKXFilterRegistry.Instance.RegisterClass('DateTimeSearch', TKDateTimeSearchFilter);
  TKXFilterRegistry.Instance.RegisterClass('DateRangeSearch', TKDateRangeSearchFilter);
  TKXFilterRegistry.Instance.RegisterClass('NumericSearch', TKNumericSearchFilter);
  TKXFilterRegistry.Instance.RegisterClass('BooleanSearch', TKBooleanSearchFilter);

end.
