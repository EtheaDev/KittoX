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
///  SQL generation for Kitto's data access layer. TKSQLBuilder builds the
///  select, count, insert, update, delete and lookup statements for a view
///  table or model on a given query/command, handling joins to referenced
///  models, table aliases, master-detail linking, paging, default filters and
///  dialect-specific identifier delimiting.
/// </summary>
unit Kitto.SQL;

{$I Kitto.Defines.inc}

interface

uses
  System.SysUtils,
  System.Classes,
  System.Generics.Collections,
  Data.DB,
  EF.Classes,
  EF.Tree,
  EF.DB,
  Kitto.Config,
  Kitto.Store,
  Kitto.Metadata.Models,
  Kitto.Metadata.DataView;

type
  /// <summary>
  ///  Builds SQL select statements on request.
  /// </summary>
  TKSQLBuilder = class
  private
    FUsedReferenceFields: TList<TKModelField>;
    FSelectTerms: string;
    FAddedFKColumns: TStringList;
    FViewTable: TKViewTable;
    FModel: TKModel;
    // DB engine type of the connection the current statement is being built
    // for; provides DelimitIdentifier. Set at the start of each build method,
    // cleared by Clear. May be nil → DelimitId is then a no-op.
    FDBEngineType: TEFDBEngineType;
    // Wraps a bare identifier (or dotted multi-part identifier) in the
    // dialect-specific delimiters when the connection has DelimitedIdent on;
    // returns it unchanged otherwise. Never pass expressions/free SQL here.
    function DelimitId(const AName: string): string;
    procedure Clear;
    procedure AddSelectTerm(const ATerm: string);
    procedure AddReferenceFieldTerms(const AViewField: TKViewField);
    function GetFromClause: string;
    function BuildJoin(const AReferenceField: TKModelField): string;
    function GetSelectWhereClause(const AFilter: string; const ADBQuery: TEFDBQuery): string;
    function ExpandSortExpressions(const AOrderBy: string): string;
    class function AddDBColumnName(var ADBColumnNames, AValueNames: string;
      const ADBCommand: TEFDBCommand; const ADBColumnName,
      AParamName: string): TParam; static;
    procedure AddFilterBy(const AViewField: TKViewField; const ADBQuery: TEFDBQuery; const ARecord: TKViewTableRecord);
    procedure AssignSelectQueryParams(const AViewTable: TKViewTable; const ADBQuery: TEFDBQuery;
      const AMasterValues: TEFNode);
    function GetModelKeyWhereClause(const AModel: TKModel; const ADBQuery: TEFDBQuery): string;

    /// <summary>
    ///  Replaces '{Q}' tags in AString with AQualification plus a dot.
    ///  If AQualification is '', tags are simply removed from the string.
    /// </summary>
    procedure ExpandQualification(var AString: string; const AQualification: string);
  public
    /// <summary>Allocates the internal reference-field and FK-column tracking lists.</summary>
    procedure AfterConstruction; override;
    /// <summary>Frees the internal tracking lists.</summary>
    destructor Destroy; override;

    /// <summary>
    ///  <para>
    ///   Builds in the specified query a select statement that selects
    ///   all fields from the specified view table with an optional filter
    ///   clause. Handles joins and table aliases based on model
    ///   information.
    ///  </para>
    ///  <para>
    ///   If the view table is a detail table, a where clause with
    ///   parameters for the master fields is added as well, and param values
    ///   are set based on AMasterValues.
    ///  </para>
    /// </summary>
    procedure BuildSelectQuery(const AViewTable: TKViewTable; const AFilter: string;
      const AOrderBy: string; const ADBQuery: TEFDBQuery; const AMasterValues: TEFNode = nil;
      const AFrom: Integer = 0; const AFor: Integer = 0);

    /// <summary>
    ///  Builds in the specified query a SELECT COUNT(*) statement for the given
    ///  view table, applying the same filter and master-detail linking as
    ///  BuildSelectQuery. Used to compute the total record count for paging.
    /// </summary>
    procedure BuildCountQuery(const AViewTable: TKViewTable;
      const AFilter: string; const ADBQuery: TEFDBQuery;
      const AMasterValues: TEFNode);

    /// <summary>
    ///  Builds in the specified query a select statement that selects
    ///  all fields from a given record of the specified model.
    ///  Handles joins and table aliases based on model information.
    /// </summary>
    procedure BuildSingletonSelectQuery(const AModel: TKModel;
      const ADBQuery: TEFDBQuery; const AKeyValues: Variant); overload;

    /// <summary>
    ///  Builds in the specified query a select statement that selects
    ///  all fields from a given record of the specified view table.
    ///  Handles joins and table aliases based on model information.
    /// </summary>
    procedure BuildSingletonSelectQuery(const AViewTable: TKViewTable;
      const ADBQuery: TEFDBQuery; const AKeyValues: Variant); overload;

    /// <summary>
    ///  Builds and returns a SQL statement that selects the specified
    ///  field plus all key fields from the specified field's table. AViewField
    ///  must be a reference field, otherwise an exception is raised.
    ///  If ASearchString is specified, the statement includes a WHERE clause
    ///  that filters on the specified value.
    /// </summary>
    procedure BuildLookupSelectStatement(const AViewField: TKViewField;
      const ADBQuery: TEFDBQuery; const ASearchString: string; const ARecord: TKViewTableRecord);

    /// <summary>
    ///  Returns the key value of the current row of a dataset opened with
    ///  BuildLookupSelectStatement: the key columns come first, so a multi-field
    ///  key is returned concatenated with TKConfig.Instance.MultiFieldSeparator,
    ///  the form the composite reference field expects.
    /// </summary>
    class function GetLookupKeyValue(const AViewField: TKViewField;
      const ADataSet: TDataSet): string;

    /// <summary>
    ///  Builds in the specified command an insert statement against
    ///  the specified record's table with a parameter for each value in AValues.
    ///  Also sets the parameter values, so that the command is ready for
    ///  execution.
    /// </summary>
    procedure BuildInsertCommand(const ADBCommand: TEFDBCommand; const ARecord: TKViewTableRecord);

    /// <summary>
    ///  Builds in the specified command an update statement against
    ///  the specified record's table with a parameter for each value in ARecord
    ///  plus a where clause with a parameter for each key field.
    ///  Also sets the parameter values, so that the command is ready for
    ///  execution.
    ///  ARecord must contain at least the key fields.
    /// </summary>
    procedure BuildUpdateCommand(const ADBCommand: TEFDBCommand; const ARecord: TKViewTableRecord);

    /// <summary>
    ///  Builds in the specified command a delete statement against
    ///  the specified record's table with a where clause with a parameter for
    ///  each key field.
    ///  Also sets the parameter values, so that the command is ready for
    ///  execution. AValues must contain at least the key fields.
    /// </summary>
    procedure BuildDeleteCommand(const ADBCommand: TEFDBCommand; const ARecord: TKViewTableRecord);

    /// <summary>
    ///  Builds in the specified query a select statement that selects
    ///  all derived fields from the referenced model, locating the record by
    ///  means of the specified key.
    /// </summary>
    /// <param name="AViewField">
    ///  Originating reference field.
    /// </param>
    /// <param name="ADBQuery">
    ///  Query object into which to build the statement
    ///  and the params.
    /// </param>
    /// <param name="AKeyValues">
    ///  Key values for the referenced model row.
    /// </param>
    /// <result>
    ///  True if a query was generated, False if no derived fields were found.
    /// </result>
    /// <exception cref="Assert">
    ///  The field must be a reference field and at
    ///  least one derived field must exist in the view table.
    /// </exception>
    function BuildDerivedSelectQuery(const AViewField: TKViewField;
      const ADBQuery: TEFDBQuery; const AKeyValues: string): Boolean;

    /// <summary>
    ///  Translates the specified field and direction indication into a SQL
    ///  expression compatible with ORDER BY.
    /// </summary>
    function GetSortClause(const AViewField: TKViewField; const AIsDescending: Boolean): string;

    /// <summary>
    ///  Creates a temporary builder instance, passes it to AProc, and frees it
    ///  afterwards. Convenience for one-off SQL building without managing the
    ///  builder's lifetime.
    /// </summary>
    class procedure CreateAndExecute(const AProc: TProc<TKSQLBuilder>);
  end;


implementation

uses
  System.StrUtils,
  System.Types,
  System.Variants,
  EF.Intf,
  EF.Localization,
  EF.Types,
  EF.StrUtils,
  EF.SQL,
  EF.Macros,
  Kitto.Types;

{ TKSQLQueryBuilder }

procedure TKSQLBuilder.BuildSelectQuery(const AViewTable: TKViewTable;
  const AFilter: string; const AOrderBy: string; const ADBQuery: TEFDBQuery;
  const AMasterValues: TEFNode; const AFrom: Integer; const AFor: Integer);
var
  I: Integer;
  LSelectClause, LFromClause, LWhereClause, LOrderByClause: string;
  LCommandText: string;
  LOrderBy: string;
begin
  Assert(Assigned(AViewTable), 'Assigned(AViewTable)');

  Clear;
  FViewTable := AViewTable;
  FDBEngineType := ADBQuery.Connection.DBEngineType;
  for I := 0 to AViewTable.FieldCount - 1 do
  begin
    if AViewTable.Fields[I].IsReference then
      AddReferenceFieldTerms(AViewTable.Fields[I])
    else
      AddSelectTerm(AViewTable.Fields[I].QualifiedAliasedDBNameOrExpression);
  end;

  if ADBQuery.Prepared then
    ADBQuery.Prepared := False;
  ADBQuery.Params.BeginUpdate;
  try
    ADBQuery.Params.Clear;
    ExpandQualification(FSelectTerms, AViewTable.Model.DBTableName);
    LSelectClause := 'select ' +  FSelectTerms;
    LFromClause := 'from ' + GetFromClause;
    LWhereClause := GetSelectWhereClause(AFilter, ADBQuery);
    LOrderBy := AOrderBy;
    if (LOrderBy <> '') or (FViewTable.DefaultSorting <> '') then
    begin
      if LOrderBy = '' then
        LOrderBy := FViewTable.DefaultSorting;
      // A sort term that names a field with an Expression must carry the
      // expression, not its alias: when the query is paged the order by ends up
      // inside row_number() over (...), and no DB engine resolves there an
      // alias defined by the same select list — SQL Server answers "Invalid
      // column name". Unpaged the alias would work, so this only shows up on
      // views declared IsLarge.
      LOrderBy := ExpandSortExpressions(LOrderBy);
      ExpandQualification(LOrderBy, AViewTable.Model.DBTableName);
      LOrderByClause := 'order by ' + LOrderBy;
    end;
    LCommandText := ADBQuery.Connection.DBEngineType.AddLimitClause(
      LSelectClause, LFromClause, LWhereClause, LOrderByClause, AFrom, AFor);
    TEFMacroExpansionEngine.Instance.Expand(LCommandText);
    LCommandText := SQLRestoreUserText(LCommandText);
    ADBQuery.CommandText := LCommandText;
  finally
    ADBQuery.Params.EndUpdate;
  end;
  AssignSelectQueryParams(AViewTable, ADBQuery, AMasterValues);
end;

procedure TKSQLBuilder.BuildSingletonSelectQuery(
  const AViewTable: TKViewTable; const ADBQuery: TEFDBQuery;
  const AKeyValues: Variant);
var
  I: Integer;
  LCommandText: string;
  LWhereClause: string;
begin
  Assert(Assigned(AViewTable), 'Assigned(AViewTable)');

  Clear;
  FViewTable := AViewTable;
  FDBEngineType := ADBQuery.Connection.DBEngineType;
  for I := 0 to AViewTable.FieldCount - 1 do
  begin
    if AViewTable.Fields[I].IsReference then
      AddReferenceFieldTerms(AViewTable.Fields[I])
    else
      AddSelectTerm(AViewTable.Fields[I].QualifiedAliasedDBNameOrExpression);
  end;

  if ADBQuery.Prepared then
    ADBQuery.Prepared := False;
  ADBQuery.Params.BeginUpdate;
  try
    ADBQuery.Params.Clear;
    ExpandQualification(FSelectTerms, AViewTable.Model.DBTableName);
    LWhereClause := GetModelKeyWhereClause(AViewTable.Model, ADBQuery);
    ExpandQualification(LWhereClause, AViewTable.Model.DBTableName);
    LCommandText := 'select ' + FSelectTerms + ' from ' + GetFromClause + ' where ' + LWhereClause;
    TEFMacroExpansionEngine.Instance.Expand(LCommandText);
    LCommandText := SQLRestoreUserText(LCommandText);
    ADBQuery.CommandText := LCommandText;
  finally
    ADBQuery.Params.EndUpdate;
  end;
  for I := 0 to ADBQuery.Params.Count - 1 do
    ADBQuery.Params[I].Value := AKeyValues[I];
end;

procedure TKSQLBuilder.BuildSingletonSelectQuery(const AModel: TKModel;
  const ADBQuery: TEFDBQuery; const AKeyValues: Variant);
var
  LCommandText: string;
  I: Integer;
  LWhereClause: string;
begin
  Assert(Assigned(AModel), 'Assigned(AModel)');

  Clear;
  FModel := AModel;
  FDBEngineType := ADBQuery.Connection.DBEngineType;

  FModel.EnumPhysicalFields(
    procedure (AField: TKModelField)
    begin
      // Bare physical column (or expression, left untouched).
      if AField.Expression <> '' then
        AddSelectTerm(AField.AliasedDBColumnNameOrExpression)
      else
        AddSelectTerm(DelimitId(AField.DBColumnName));
    end);

  if ADBQuery.Prepared then
    ADBQuery.Prepared := False;
  ADBQuery.Params.BeginUpdate;
  try
    ADBQuery.Params.Clear;
    ExpandQualification(FSelectTerms, AModel.DBTableName);
    LWhereClause := GetModelKeyWhereClause(AModel, ADBQuery);
    ExpandQualification(LWhereClause, AModel.DBTableName);
    LCommandText := 'select ' + FSelectTerms + ' from ' + DelimitId(AModel.DBTableName) + ' where ' + LWhereClause;
    TEFMacroExpansionEngine.Instance.Expand(LCommandText);
    LCommandText := SQLRestoreUserText(LCommandText);
    ADBQuery.CommandText := LCommandText;
  finally
    ADBQuery.Params.EndUpdate;
  end;
  for I := 0 to ADBQuery.Params.Count - 1 do
    ADBQuery.Params[I].Value := AKeyValues[I];
end;

procedure TKSQLBuilder.BuildCountQuery(const AViewTable: TKViewTable;
  const AFilter: string; const ADBQuery: TEFDBQuery; const AMasterValues: TEFNode);
var
  I: Integer;
  LCommandText: string;
begin
  Assert(Assigned(AViewTable), 'Assigned(AViewTable)');

  Clear;
  FViewTable := AViewTable;
  FDBEngineType := ADBQuery.Connection.DBEngineType;
{ TODO :
Process all fields to build the from clause. A future refactoring might
build only those that affect the count (inner joins). }
  for I := 0 to AViewTable.FieldCount - 1 do
  begin
    if AViewTable.Fields[I].IsReference then
      AddReferenceFieldTerms(AViewTable.Fields[I])
    else
      AddSelectTerm(AViewTable.Fields[I].QualifiedAliasedDBNameOrExpression);
  end;

  if ADBQuery.Prepared then
    ADBQuery.Prepared := False;
  ADBQuery.Params.BeginUpdate;
  try
    ADBQuery.Params.Clear;
    LCommandText := 'select count(*) from ' + GetFromClause + GetSelectWhereClause(AFilter, ADBQuery);
    TEFMacroExpansionEngine.Instance.Expand(LCommandText);
    LCommandText := SQLRestoreUserText(LCommandText);
    ADBQuery.CommandText := LCommandText;
  finally
    ADBQuery.Params.EndUpdate;
  end;
  AssignSelectQueryParams(AViewTable, ADBQuery, AMasterValues);
end;

class function TKSQLBuilder.AddDBColumnName(var ADBColumnNames, AValueNames: string;
  const ADBCommand: TEFDBCommand; const ADBColumnName, AParamName: string): TParam;
begin
  if ADBColumnNames = '' then
  begin
    ADBColumnNames := ADBColumnName;
    AValueNames := ':' + AParamName;
  end
  else
  begin
    ADBColumnNames := ADBColumnNames + ', ' + ADBColumnName;
    AValueNames := AValueNames + ', :' + AParamName;
  end;
  Result := ADBCommand.Params.CreateParam(ftUnknown, AParamName, ptInput);
end;

procedure TKSQLBuilder.BuildInsertCommand(const ADBCommand: TEFDBCommand; const ARecord: TKViewTableRecord);
var
  LCommandText: string;
  I: Integer;
  LViewField: TKViewField;
  LDBColumnNames: string;
  LValueNames: string;
  J: Integer;
  LProcessedRefFields: TList<TKViewField>;
  LAddedColumns: TStringList;
  LDefaultValues: TDictionary<string, Variant>;
  LDefaultValue: Variant;
  LModelField: TKModelField;
  LDefaultNode: TEFNode;

  function IsRefFieldProcessed(const AViewField: TKViewField): Boolean;
  begin
    Assert(Assigned(AViewField), 'Assigned(AViewField)');
    Assert(AViewField.IsReference, 'AViewField.IsReference');

    Result := LProcessedRefFields.Contains(AViewField);
  end;

  procedure MarkRefFieldAsProcessed(const AViewField: TKViewField);
  begin
    Assert(Assigned(AViewField), 'Assigned(AViewField)');
    Assert(AViewField.IsReference, 'AViewField.IsReference');

    LProcessedRefFields.Add(AViewField);
  end;

  // Skip a column already added: two References sharing the same FK column
  // (e.g. two Reference(MasterModel) fields backed by the same FK) would
  // otherwise produce duplicate column names in the column list.
  procedure AddIfNotDuplicate(const ADBColumnName, AParamName: string);
  begin
    if LAddedColumns.IndexOf(ADBColumnName) < 0 then
    begin
      // Dedup on the raw column name; emit the delimited name into the SQL.
      AddDBColumnName(LDBColumnNames, LValueNames, ADBCommand,
        DelimitId(ADBColumnName), AParamName);
      LAddedColumns.Add(ADBColumnName);
    end;
  end;

begin
  Assert(Assigned(ADBCommand), 'Assigned(ADBCommand)');
  Assert(Assigned(ARecord), 'Assigned(ARecord)');

  FDBEngineType := ADBCommand.Connection.DBEngineType;
  if ADBCommand.Prepared then
    ADBCommand.Prepared := False;
  ADBCommand.Params.BeginUpdate;
  try
    ADBCommand.Params.Clear;
    LCommandText := 'insert into ' + DelimitId(ARecord.ViewTable.Model.DBTableName) + ' (';
    LDBColumnNames := '';
    LValueNames := '';

    LProcessedRefFields := TList<TKViewField>.Create;
    LAddedColumns := TStringList.Create;
    LAddedColumns.CaseSensitive := False;
    LAddedColumns.Sorted := True;
    LAddedColumns.Duplicates := dupIgnore;
    LDefaultValues := TDictionary<string, Variant>.Create;
    try
      for I := 0 to ARecord.FieldCount - 1 do
      begin
        if TKViewField.IsURLFieldName(ARecord[I].FieldName) then
          Continue;

        LViewField := ARecord[I].ViewField;
        if Assigned(LViewField) and ARecord[I].IsModified and LViewField.CanInsert then
        begin
          if LViewField.IsReference then
          begin
            if not IsRefFieldProcessed(LViewField) then
            begin
              for J := 0 to LViewField.ModelField.FieldCount - 1 do
                AddIfNotDuplicate(
                  LViewField.ModelField.Fields[J].DBColumnName,
                  LViewField.ModelField.Fields[J].FieldName);
              MarkRefFieldAsProcessed(LViewField);
            end
          end
          else if LViewField.Model = ARecord.ViewTable.Model then
            AddIfNotDuplicate(
              LViewField.ModelField.DBColumnName, ARecord[I].FieldName);
        end;
      end;

      // Add the model fields that are not in the view and declare a default
      // value of their own. Only a real one counts: TKModelField.DefaultValue
      // is never Null for a String field (it is '' when nothing is declared),
      // and a bare 'DefaultValue:' with nothing after it - which is how models
      // generated from a data dictionary often spell 'no default' - is not a
      // value either. A field without one is left out of the statement, so the
      // column gets the database's default (or NULL). The field is not in the
      // record, so its value cannot be read from there: it is kept aside and
      // assigned once the command text is set (see below). References are
      // left out: their columns are their key sub-fields, and a default for
      // them is applied through the view, never here.
      for I := 0 to ARecord.ViewTable.Model.FieldCount - 1 do
      begin
        LModelField := ARecord.ViewTable.Model.Fields[I];
        if LModelField.IsReference or not LModelField.CanInsert then
          Continue;
        LDefaultNode := LModelField.FindNode('DefaultValue');
        if not Assigned(LDefaultNode) or (VarToStr(LDefaultNode.Value) = '') then
          Continue;
        if Assigned(ARecord.ViewTable.FindFieldByModelField(LModelField)) then
          Continue;
        if LAddedColumns.IndexOf(LModelField.DBColumnName) >= 0 then
          Continue;
        LDefaultValue := LModelField.DefaultValue;
        if VarIsNull(LDefaultValue) then
          Continue;
        AddIfNotDuplicate(LModelField.DBColumnName, LModelField.DBColumnName);
        LDefaultValues.AddOrSetValue(LModelField.DBColumnName, LDefaultValue);
      end;

      // Assemble and execute.
      LCommandText := LCommandText + LDBColumnNames + ') values (' + LValueNames + ')';
      // Setting the command text re-parses it and recreates the parameters
      // (TParams.ParseSQL with DoCreate), so a value assigned to them before
      // this point would be lost: every value is assigned after it.
      ADBCommand.CommandText := LCommandText;
      for I := 0 to ADBCommand.Params.Count - 1 do
      begin
        if LDefaultValues.TryGetValue(ADBCommand.Params[I].Name, LDefaultValue) then
          ADBCommand.Params[I].Value := LDefaultValue
        else if ADBCommand.Params[I].IsNull then
          ARecord.FieldByName(ADBCommand.Params[I].Name).AssignValueToParam(ADBCommand.Params[I]);
      end;
    finally
      FreeAndNil(LProcessedRefFields);
      FreeAndNil(LAddedColumns);
      FreeAndNil(LDefaultValues);
    end;
  finally
    ADBCommand.Params.EndUpdate;
  end;
end;

procedure TKSQLBuilder.BuildUpdateCommand(const ADBCommand: TEFDBCommand; const ARecord: TKViewTableRecord);
var
  LCommandText: string;
  I: Integer;
  LKeyFields: TStringDynArray;
  LViewField: TKViewField;
  LDBColumnNames: string;
  LParamName: string;
  J: Integer;
  LProcessedRefFields: TList<TKViewField>;
  LAddedColumns: TStringList;

  procedure AddDBColumnName(const ADBColumnName, AParamName: string);
  begin
    // Skip a column already added: two References sharing the same FK column
    // would otherwise emit duplicate `col = :param` pairs in the SET clause.
    if LAddedColumns.IndexOf(ADBColumnName) >= 0 then
      Exit;
    LAddedColumns.Add(ADBColumnName);
    if LDBColumnNames = '' then
      LDBColumnNames := DelimitId(ADBColumnName) + ' = :' + AParamName
    else
      LDBColumnNames := LDBColumnNames + ', ' + DelimitId(ADBColumnName) + ' = :' + AParamName;
    ADBCommand.Params.CreateParam(ftUnknown, AParamName, ptInput);
  end;

  function IsRefFieldProcessed(const AViewField: TKViewField): Boolean;
  begin
    Assert(Assigned(AViewField), 'Assigned(AViewField)');
    Assert(AViewField.IsReference, 'AViewField.IsReference');

    Result := LProcessedRefFields.Contains(AViewField);
  end;

  procedure MarkRefFieldAsProcessed(const AViewField: TKViewField);
  begin
    Assert(Assigned(AViewField), 'Assigned(AViewField)');
    Assert(AViewField.IsReference, 'AViewField.IsReference');

    LProcessedRefFields.Add(AViewField);
  end;

begin
  Assert(Assigned(ADBCommand), 'Assigned(ADBCommand)');
  Assert(Assigned(ARecord), 'Assigned(ARecord)');

  FDBEngineType := ADBCommand.Connection.DBEngineType;
  if ADBCommand.Prepared then
    ADBCommand.Prepared := False;
  ADBCommand.Params.BeginUpdate;
  try
    ADBCommand.Params.Clear;
    LCommandText := 'update ' + DelimitId(ARecord.ViewTable.Model.DBTableName) + ' set ';
    LDBColumnNames := '';

    LProcessedRefFields := TList<TKViewField>.Create;
    LAddedColumns := TStringList.Create;
    LAddedColumns.CaseSensitive := False;
    LAddedColumns.Sorted := True;
    LAddedColumns.Duplicates := dupIgnore;
    try
      for I := 0 to ARecord.FieldCount - 1 do
      begin
        if TKViewField.IsURLFieldName(ARecord[I].FieldName) then
          Continue;

        LViewField := ARecord[I].ViewField;
        if Assigned(LViewField) and ARecord[I].IsModified and LViewField.CanUpdate and not LViewField.IsKey then
        begin
          if LViewField.IsReference then
          begin
            if not IsRefFieldProcessed(LViewField) then
            begin
              for J := 0 to LViewField.ModelField.FieldCount - 1 do
                AddDBColumnName(LViewField.ModelField.Fields[J].DBColumnName,
                  LViewField.ModelField.Fields[J].FieldName);
              MarkRefFieldAsProcessed(LViewField);
            end
          end
          else
            AddDBColumnName(LViewField.ModelField.DBColumnName, ARecord[I].FieldName);
        end;
      end;
    finally
      FreeAndNil(LProcessedRefFields);
      FreeAndNil(LAddedColumns);
    end;
    if LDBColumnNames = '' then
      LCommandText := ''
    else
    begin
      LCommandText := LCommandText + LDBColumnNames + ' where ';
      LKeyFields := ARecord.ViewTable.Model.GetKeyDBColumnNames;
      for I := 0 to Length(LKeyFields) - 1 do
      begin
        // Resolve the key column against the record's scalar (sub-)field so that
        // keys made of reference fields bind their physical FK columns. See
        // TKViewTableRecord.FieldByDBColumnName.
        LParamName := ARecord.FieldByDBColumnName(LKeyFields[I]).FieldName;
        if I > 0 then
          LCommandText := LCommandText + ' and ';
        LCommandText := LCommandText + DelimitId(LKeyFields[I]) + ' = :' + LParamName;
        ADBCommand.Params.CreateParam(ftUnknown, LParamName, ptInput);
      end;
      ADBCommand.CommandText := LCommandText;
    end;
  finally
    ADBCommand.Params.EndUpdate;
  end;
  for I := 0 to ADBCommand.Params.Count - 1 do
    ARecord.FieldByName(ADBCommand.Params[I].Name).AssignValueToParam(ADBCommand.Params[I]);
end;

procedure TKSQLBuilder.BuildDeleteCommand(const ADBCommand: TEFDBCommand; const ARecord: TKViewTableRecord);
var
  LCommandText: string;
  I: Integer;
  LKeyFields: TStringDynArray;
  LParamName: string;
begin
  Assert(Assigned(ADBCommand), 'Assigned(ADBCommand)');
  Assert(Assigned(ARecord), 'Assigned(ARecord)');

  FDBEngineType := ADBCommand.Connection.DBEngineType;
  if ADBCommand.Prepared then
    ADBCommand.Prepared := False;
  ADBCommand.Params.BeginUpdate;
  try
    ADBCommand.Params.Clear;
    LCommandText := 'delete from ' + DelimitId(ARecord.ViewTable.Model.DBTableName) + ' where ';
    LKeyFields := ARecord.ViewTable.Model.GetKeyDBColumnNames;
    for I := 0 to Length(LKeyFields) - 1 do
    begin
      // Resolve the key column against the record's scalar (sub-)field so that
      // keys made of reference fields bind their physical FK columns. See
      // TKViewTableRecord.FieldByDBColumnName.
      LParamName := ARecord.FieldByDBColumnName(LKeyFields[I]).FieldName;
      if I > 0 then
        LCommandText := LCommandText + ' and ';
      LCommandText := LCommandText + DelimitId(LKeyFields[I]) + ' = :' + LParamName;
      ADBCommand.Params.CreateParam(ftUnknown, LParamName, ptInput);
    end;
    ADBCommand.CommandText := LCommandText;
  finally
    ADBCommand.Params.EndUpdate;
  end;
  for I := 0 to ADBCommand.Params.Count - 1 do
    ARecord.FieldByName(ADBCommand.Params[I].Name).AssignValueToParam(ADBCommand.Params[I]);
end;

function TKSQLBuilder.BuildDerivedSelectQuery(const AViewField: TKViewField;
  const ADBQuery: TEFDBQuery; const AKeyValues: string): Boolean;
var
  LDerivedFields: TArray<TKViewField>;
  LCommandText: string;
  I: Integer;
  LDerivedField: TKViewField;
  LKeyDBColumnNames: TStringDynArray;
  LModel: TKModel;
  LClause: string;
  LDBColumnName: string;
  LKeyValues: TArray<string>;
begin
  Assert(Assigned(AViewField), 'Assigned(AViewField)');
  Assert(AViewField.IsReference, 'AViewField.IsReference');
  Assert(Assigned(ADBQuery), 'Assigned(ADBQuery)');
  LDerivedFields := AViewField.GetDerivedFields;
  Assert(Length(LDerivedFields) > 0, 'Length(LDerivedFields) > 0');

  Result := False;
  LModel := AViewField.ModelField.ReferencedModel;
  FDBEngineType := ADBQuery.Connection.DBEngineType;

  LCommandText := '';
  for LDerivedField in LDerivedFields do
  begin
    if SameText(LDerivedField.FieldName, AViewField.FieldName) then
    begin
      // Caption may be a plain column (delimited) or an expression (left as-is).
      if LModel.CaptionField.Expression <> '' then
        LDBColumnName := LModel.CaptionField.Expression
      else
        LDBColumnName := DelimitId(LModel.CaptionField.DBColumnName);
      ExpandQualification(LDBColumnName, '');
      Insert(' ' + DelimitId(LDerivedField.ModelField.DBColumnName), LDBColumnName, Length(LDBColumnName) + 1);
    end
    else
      LDBColumnName := DelimitId(LDerivedField.ModelField.DBColumnName);

    if LCommandText = '' then
      LCommandText := LDBColumnName
    else
      LCommandText := LCommandText + ', ' + LDBColumnName;
  end;
  LCommandText := 'select ' + LCommandText + ' from ' + DelimitId(LModel.DBTableName);

  if ADBQuery.Prepared then
    ADBQuery.Prepared := False;
  ADBQuery.Params.BeginUpdate;
  try
    ADBQuery.Params.Clear;

    LKeyDBColumnNames := LModel.GetKeyDBColumnNames;
    Assert(Length(LKeyDBColumnNames) > 0, 'Length(LKeyDBColumnNames) > 0');
    if Length(LKeyDBColumnNames) <> 1 then
      LKeyValues := AKeyValues.Split([TKConfig.Instance.MultiFieldSeparator], TStringSplitOptions.None)
    else
    begin
      SetLength(LKeyValues, 1);
      LKeyValues[0] := AKeyValues;
    end;

    if Length(LKeyValues) = Length(LKeyDBColumnNames) then
    begin
      LClause := '';
      for I := 0 to High(LKeyDBColumnNames) do
      begin
        LDBColumnName := LKeyDBColumnNames[I];
        // Left side delimited; param name keeps the raw column name.
        if LClause = '' then
          LClause := DelimitId(LDBColumnName) + ' = :' + LDBColumnName
        else
          LClause := LClause + ' and ' + DelimitId(LDBColumnName) + ' = :' + LDBColumnName;
        ADBQuery.Params.CreateParam(ftUnknown, LDBColumnName, ptInput);
      end;
      LCommandText := SetSQLWhereClause(LCommandText, LClause);
      TEFMacroExpansionEngine.Instance.Expand(LCommandText);
    LCommandText := SQLRestoreUserText(LCommandText);
      ADBQuery.CommandText := LCommandText;
      for I := 0 to ADBQuery.Params.Count - 1 do
        ADBQuery.Params[I].Value := LKeyValues[I];
      Result := True;
    end;
  finally
    ADBQuery.Params.EndUpdate;
  end;
end;

procedure TKSQLBuilder.AfterConstruction;
begin
  inherited;
  FUsedReferenceFields := TList<TKModelField>.Create;
  FAddedFKColumns := TStringList.Create;
  FAddedFKColumns.CaseSensitive := False;
  FAddedFKColumns.Sorted := True;
  FAddedFKColumns.Duplicates := dupIgnore;
end;

destructor TKSQLBuilder.Destroy;
begin
  inherited;
  FreeAndNil(FUsedReferenceFields);
  FreeAndNil(FAddedFKColumns);
end;

procedure TKSQLBuilder.ExpandQualification(var AString: string; const AQualification: string);
begin
  if AQualification = '' then
    ReplaceAllCaseSensitive(AString, '{Q}', '')
  else
    // The qualifier is a table name or correlation/alias: delimit it so the
    // {Q}-prefixed references match the delimited table/alias emitted elsewhere.
    ReplaceAllCaseSensitive(AString, '{Q}', DelimitId(AQualification) + '.');
end;

procedure TKSQLBuilder.Clear;
begin
  FViewTable := nil;
  FDBEngineType := nil;
  FSelectTerms := '';
  FUsedReferenceFields.Clear;
  FAddedFKColumns.Clear;
end;

function TKSQLBuilder.DelimitId(const AName: string): string;
begin
  if Assigned(FDBEngineType) then
    Result := FDBEngineType.DelimitIdentifier(AName)
  else
    Result := AName;
end;

class procedure TKSQLBuilder.CreateAndExecute(const AProc: TProc<TKSQLBuilder>);
var
  LSQLBuilder: TKSQLBuilder;
begin
  Assert(Assigned(AProc), 'Assigned(AProc)');

  LSQLBuilder := TKSQLBuilder.Create;
  try
    AProc(LSQLBuilder);
  finally
    FreeAndNil(LSQLBuilder);
  end;
end;

procedure TKSQLBuilder.AddSelectTerm(const ATerm: string);
begin
  if FSelectTerms = '' then
    FSelectTerms := ATerm
  else
    FSelectTerms := FSelectTerms + ', ' + ATerm;
end;

function TKSQLBuilder.GetFromClause: string;
var
  I: Integer;
begin
  Assert(Assigned(FViewTable), 'Assigned(FViewTable)');

  Result := DelimitId(FViewTable.Model.DBTableName);
  for I := 0 to FUsedReferenceFields.Count - 1 do
    Result := Result + sLineBreak + BuildJoin(FUsedReferenceFields[I]);
end;

class function TKSQLBuilder.GetLookupKeyValue(const AViewField: TKViewField;
  const ADataSet: TDataSet): string;
var
  I: Integer;
begin
  Assert(Assigned(AViewField), 'Assigned(AViewField)');
  Assert(Assigned(ADataSet), 'Assigned(ADataSet)');
  Assert(AViewField.IsReference, 'AViewField.IsReference');

  Result := ADataSet.Fields[0].AsString;
  for I := 1 to AViewField.ModelField.ReferencedModel.KeyFieldCount - 1 do
    Result := Result + TKConfig.Instance.MultiFieldSeparator + ADataSet.Fields[I].AsString;
end;

procedure TKSQLBuilder.BuildLookupSelectStatement(const AViewField: TKViewField;
  const ADBQuery: TEFDBQuery; const ASearchString: string; const ARecord: TKViewTableRecord);
var
  LLookupModel: TKModel;
  LDefaultFilter: string;
  LLookupModelDefaultFilter: string;
  LColumnNames: TStringDynArray;
  LQueryText: string;
  LLookupFilter: string;
  LCaptionField: string;
  LSearchTerm: string;
  LOrderBy: string;
  LLookupSearchModel, LSearchOperator, LSearchValue, LSearchClause: string;
  LSearchParam: TParam;
  I: Integer;
const
  LOOKUP_SEARCH_PARAM = 'KXLOOKUPSEARCH';
begin
  Assert(Assigned(AViewField), 'Assigned(AViewField)');
  Assert(Assigned(ADBQuery), 'Assigned(ADBQuery)');
  Assert(AViewField.IsReference, 'AViewField.IsReference');

  FDBEngineType := ADBQuery.Connection.DBEngineType;
  LLookupModel := AViewField.ModelField.ReferencedModel;
  LColumnNames := LLookupModel.GetKeyDBColumnNames(False, True);
  for I := 0 to High(LColumnNames) do
    LColumnNames[I] := DelimitId(LColumnNames[I]);
  LQueryText := 'select ' + Join(LColumnNames, ', ');
  // Ensure caption field is contained in select list.
  if not LLookupModel.CaptionField.IsKey then
  begin
    if LLookupModel.CaptionField.Expression <> '' then
      LCaptionField := LLookupModel.CaptionField.Expression
    else
      LCaptionField := DelimitId(LLookupModel.CaptionField.DBColumnName);
    ExpandQualification(LCaptionField, '');
    LQueryText := LQueryText + ', ' + LCaptionField;
  end;
  LQueryText := LQueryText + ' from ' + DelimitId(LLookupModel.DBTableName);

  LLookupModelDefaultFilter := LLookupModel.DefaultFilter;
  if LLookupModelDefaultFilter <> '' then
  begin
    ARecord.ExpandSQLExpression(LLookupModelDefaultFilter);
    ExpandQualification(LLookupModelDefaultFilter, '');
    LQueryText := AddToSQLWhereClause(LQueryText, '(' + LLookupModelDefaultFilter + ')');
  end;

  LDefaultFilter := AViewField.DefaultFilter;
  if LDefaultFilter <> '' then
  begin
    ARecord.ExpandSQLExpression(LDefaultFilter);
    ExpandQualification(LDefaultFilter, '');
    LQueryText := AddToSQLWhereClause(LQueryText, '(' + LDefaultFilter + ')', AViewField.DefaultFilterConnector);
  end;

  LLookupFilter := AViewField.LookupFilter;
  if LLookupFilter <> '' then
  begin
    ARecord.ExpandSQLExpression(LLookupFilter);
    ExpandQualification(LLookupFilter, '');
    LQueryText := AddToSQLWhereClause(LQueryText, '(' + LLookupFilter + ')');
  end;

  if ASearchString <> '' then
  begin
    if LLookupModel.CaptionField.Expression <> '' then
      LSearchTerm := LLookupModel.CaptionField.Expression
    else
      LSearchTerm := DelimitId(LLookupModel.CaptionField.DBColumnName);
    ExpandQualification(LSearchTerm, '');
    //At model level you can specify a model for the lookup search:
    //for example: LookupSearchModel: {Value}%
    //to search only values from first.
    //Default is %{Value}%
    LLookupSearchModel := LLookupModel.GetString('LookupSearchModel','%{Value}%');
    if pos('%', LLookupSearchModel) > 0 then
    begin
      // The wildcards are the template's: a '%' or '_' the user types is text.
      LSearchOperator := 'like';
      LSearchValue := StringReplace(LLookupSearchModel,'{Value}',
        SQLEscapeLikeValue(ASearchString), [rfIgnoreCase]);
    end
    else
    begin
      LSearchOperator := '=';
      LSearchValue := ASearchString;
    end;
    // A parameter, never a literal: what the user typed (or what the help
    // chat passes for new_record) would otherwise be SQL, and the macros and
    // {Field} placeholders expanded below would be expanded inside it too.
    LSearchClause := Format('(%s %s :%s)', [LSearchTerm, LSearchOperator, LOOKUP_SEARCH_PARAM]);
    if LSearchOperator = 'like' then
      Insert(SQL_LIKE_ESCAPE_CLAUSE, LSearchClause, Length(LSearchClause));
    LQueryText := AddToSQLWhereClause(LQueryText, LSearchClause);
  end;

  LOrderBy := LLookupModel.LookupSorting;

  ExpandQualification(LOrderBy, '');
  LQueryText := LQueryText + ' order by ' + LOrderBy;

  TEFMacroExpansionEngine.Instance.Expand(LQueryText);
  ARecord.ExpandSQLExpression(LQueryText);
  LQueryText := SQLRestoreUserText(LQueryText);
  ADBQuery.CommandText := LQueryText;
  AddFilterBy(AViewField, ADBQuery, ARecord);
  // Last: setting the command text re-creates the parameters from it, and
  // AddFilterBy replaces them with its own.
  if ASearchString <> '' then
  begin
    LSearchParam := ADBQuery.Params.FindParam(LOOKUP_SEARCH_PARAM);
    if not Assigned(LSearchParam) then
      LSearchParam := ADBQuery.Params.CreateParam(ftString, LOOKUP_SEARCH_PARAM, ptInput);
    LSearchParam.DataType := ftString;
    LSearchParam.AsString := LSearchValue;
  end;
end;

procedure TKSQLBuilder.AddFilterBy(const AViewField: TKViewField; const ADBQuery: TEFDBQuery; const ARecord: TKViewTableRecord);
var
  LFilterByFields: TArray<TKFilterByViewField>;
  LClause: string;
  I: Integer;
  LParams: TParams;

  function GetReferenceClause(const AReferenceField: TKModelField; const AForeignFieldName: string): string;
  var
    I: Integer;
    LForeignField: TKModelField;
    LForeignFieldName: string;
    LFieldName: string;
    LParamName: string;
    LParam: TParam;
  begin
    LForeignField := AViewField.ModelField.ReferencedModel.FieldByName(AForeignFieldName);
    Assert(LForeignField.FieldCount = AReferenceField.FieldCount, 'LForeignField.FieldCount = AReferenceField.FieldCount');
    for I := 0 to AReferenceField.FieldCount - 1 do
    begin
      if LForeignField.Fields[I].Expression <> '' then
        LForeignFieldName := LForeignField.Fields[I].Expression
      else
        LForeignFieldName := DelimitId(LForeignField.Fields[I].DBColumnName);
      LFieldName := AReferenceField.Fields[I].FieldName;
      LParamName := AReferenceField.Fields[I].DBColumnName;
      Result := LForeignFieldName + ' = :' + LParamName;
      LParam := LParams.CreateParam(ftUnknown, LParamName, ptInput);
      ARecord.FieldByName(LFieldName).AssignValueToParam(LParam);
      if I < AReferenceField.FieldCount - 1 then
        Result := Result + ' and ';
    end;
  end;

begin
  Assert(Assigned(AViewField), 'Assigned(AViewField)');
  Assert(Assigned(ADBQuery), 'Assigned(ADBQuery)');
  Assert(Assigned(ARecord), 'Assigned(ARecord)');

  LFilterByFields := AViewField.GetFilterByFields;
  if Length(LFilterByFields) > 0 then
  begin
    LParams := TParams.Create(nil);
    try
      LClause := '';
      for I := Low(LFilterByFields) to High(LFilterByFields) do
      begin
        Assert(LFilterByFields[I].SourceField.IsReference, 'LFilterByFields[I].SourceField.IsReference');
        LClause := LClause + GetReferenceClause(LFilterByFields[I].SourceField.ModelField, LFilterByFields[I].ForeignFieldName);
        if I < High(LFilterByFields) then
          LClause := LClause + ' and ';
      end;
      ADBQuery.CommandText := AddToSQLWhereClause(ADBQuery.CommandText, '(' + LClause + ')');
      ADBQuery.Params.Assign(LParams);
    finally
      FreeAndNil(LParams);
    end;
  end;
end;

function TKSQLBuilder.BuildJoin(const AReferenceField: TKModelField): string;

  function GetJoinKeyword: string;
  begin
    if AReferenceField.IsRequired then
      Result := 'join'
    else
      Result := 'left join';
  end;

var
  I: Integer;
  LLocalFields: TKModelFieldArray;
  LForeignDBColumnNames: TStringDynArray;
  LCorrelationName: string;
  LReferencedModelDefaultFilter: string;
  LFieldDefaultFilter: string;
begin
  Assert(Assigned(AReferenceField), 'Assigned(AReferenceField)');

  LCorrelationName := AReferenceField.DBColumnName;

  // The correlation (table alias) is referenced both here and in
  // AddReferenceFieldTerms / ExpandQualification, so it must be delimited
  // consistently. ExpandQualification delimits it internally, so the raw
  // LCorrelationName is passed there; here we delimit explicitly.
  Result := GetJoinKeyword + ' ' + DelimitId(AReferenceField.ReferencedModel.DBTableName)
    + ' ' + DelimitId(LCorrelationName) + ' on (';
  LLocalFields := AReferenceField.GetReferenceFields;
  Assert(Length(LLocalFields) > 0, 'Length(LLocalFields) > 0');
  LForeignDBColumnNames := AReferenceField.ReferencedModel.GetKeyDBColumnNames;
  Assert(Length(LForeignDBColumnNames) = Length(LLocalFields), 'Length(LForeignDBColumnNames) = Length(LLocalFields)');

  for I := Low(LLocalFields) to High(LLocalFields) do
  begin
    Result := Result + DelimitId(FViewTable.Model.DBTableName) + '.' + DelimitId(LLocalFields[I].DBColumnName) + ' = '
      + DelimitId(LCorrelationName) + '.' + DelimitId(LForeignDBColumnNames[I]);
    if I < High(LLocalFields) then
      Result := Result + ' and ';
  end;

  LReferencedModelDefaultFilter := AReferenceField.ReferencedModel.DefaultFilter;
  if LReferencedModelDefaultFilter <> '' then
  begin
    ExpandQualification(LReferencedModelDefaultFilter, LCorrelationName);
    Result := Result + ' and (' + LReferencedModelDefaultFilter + ')';
  end;

  LFieldDefaultFilter := AReferenceField.DefaultFilter;
  if LFieldDefaultFilter <> '' then
  begin
    ExpandQualification(LFieldDefaultFilter, LCorrelationName);
    Result := Result + ' and (' + LFieldDefaultFilter + ')';
  end;

  Result := Result + ')';
end;

procedure TKSQLBuilder.AddReferenceFieldTerms(const AViewField: TKViewField);
var
  LFields: TKModelFieldArray;
  I: Integer;

  function GetQualifiedExpression(const AModelField: TKModelField): string;
  begin
    if AModelField.Expression <> '' then
    begin
      Result := AModelField.Expression;
      ExpandQualification(Result, AViewField.ModelField.DBColumnName);
    end
    else
      Result := DelimitId(AViewField.ModelField.DBColumnName) + '.' + DelimitId(AModelField.DBColumnName);
  end;

begin
  Assert(Assigned(FViewTable), 'Assigned(FViewTable)');
  Assert(Assigned(AViewField), 'Assigned(AViewField)');
  Assert(AViewField.IsReference, 'AViewField.IsReference');

  if not FUsedReferenceFields.Contains(AViewField.ModelField) then
    FUsedReferenceFields.Add(AViewField.ModelField);

  // Add the caption field of the referenced model as well.
  // The reference field name is used as table alias.
  AddSelectTerm(GetQualifiedExpression(AViewField.ModelField.ReferencedModel.CaptionField)
    + ' ' + AViewField.ModelField.FieldName);
  LFields := AViewField.ModelField.GetReferenceFields;
  for I := Low(LFields) to High(LFields) do
  begin
    // De-duplicate FK columns: when multiple Reference fields on this view
    // table share the same physical FK column (e.g. two References to the
    // same master via the same key), emit it only once. SQL Server's outer
    // ROW_NUMBER wrapper rejects duplicate output column names.
    if FAddedFKColumns.IndexOf(LFields[I].DBColumnName) < 0 then
    begin
      AddSelectTerm(DelimitId(FViewTable.Model.DBTableName) + '.' + DelimitId(LFields[I].DBColumnName));
      FAddedFKColumns.Add(LFields[I].DBColumnName);
    end;
  end;
end;

function TKSQLBuilder.ExpandSortExpressions(const AOrderBy: string): string;
var
  I: Integer;
  LTerms: TArray<string>;
  LTerm, LName, LDirection: string;
  LSpacePos: Integer;
  LViewField: TKViewField;
begin
  Result := AOrderBy;
  if (AOrderBy = '') or not Assigned(FViewTable) then
    Exit;

  LTerms := AOrderBy.Split([',']);
  for I := Low(LTerms) to High(LTerms) do
  begin
    LTerm := Trim(LTerms[I]);
    // Split off a trailing asc/desc, so that "MyField desc" is recognized as a
    // sort on MyField.
    LDirection := '';
    LSpacePos := LastDelimiter(' ', LTerm);
    if LSpacePos > 0 then
    begin
      LName := Copy(LTerm, 1, LSpacePos - 1);
      LDirection := Copy(LTerm, LSpacePos + 1, MaxInt);
      if not MatchText(LDirection, ['asc', 'desc']) then
      begin
        LName := LTerm;
        LDirection := '';
      end;
    end
    else
      LName := LTerm;

    LViewField := FViewTable.FindField(Trim(LName));
    if Assigned(LViewField) and (LViewField.Expression <> '') then
    begin
      LTerm := '(' + LViewField.Expression + ')';
      if LDirection <> '' then
        LTerm := LTerm + ' ' + LDirection;
      LTerms[I] := LTerm;
    end
    else
      LTerms[I] := LTerms[I];
  end;
  Result := string.Join(',', LTerms);
end;

function TKSQLBuilder.GetSelectWhereClause(const AFilter: string;
  const ADBQuery: TEFDBQuery): string;
var
  I: Integer;
  LMasterFieldDBColumnNames: TStringDynArray;
  LDetailFieldDBColumnNames: TStringDynArray;
  LClause, LParamName: string;
  LDefaultFilter: string;
  LFilter: string;
begin
  Result := '';
  LDefaultFilter := FViewTable.DefaultFilter;
  if LDefaultFilter <> '' then
  begin
    ExpandQualification(LDefaultFilter, FViewTable.Model.DBTableName);
    Result := Result + ' where (' + LDefaultFilter + ')';
  end;

  LFilter := AFilter;
  if LFilter <> '' then
  begin
    ExpandQualification(LFilter, FViewTable.Model.DBTableName);
    Result := AddToSQLWhereClause(Result, LFilter);
  end;

  if FViewTable.IsDetail then
  begin
    // Get master and detail field names...
    // The parameter is named after the master's key COLUMN: it stays a physical
    // identifier, independent of any Alias declared by the view.
    // AssignSelectQueryParams translates it back to the master's field name.
    LMasterFieldDBColumnNames := FViewTable.MasterTable.Model.GetKeyDBColumnNames;
    Assert(Length(LMasterFieldDBColumnNames) > 0, 'Length(LMasterFieldDBColumnNames) > 0');
    LDetailFieldDBColumnNames := FViewTable.ModelDetailReference.ReferenceField.GetDBColumnNames;
    Assert(Length(LDetailFieldDBColumnNames) = Length(LMasterFieldDBColumnNames), 'Length(LDetailFieldDBColumnNames) = Length(LMasterFieldDBColumnNames)');
    LClause := '';
    for I := 0 to High(LDetailFieldDBColumnNames) do
    begin
      // Don't alias detail field names used in the where clause.
      LParamName := LMasterFieldDBColumnNames[I];
      LClause := LClause + DelimitId(FViewTable.Model.DBTableName) + '.' + DelimitId(LDetailFieldDBColumnNames[I]) + ' = :' + LParamName;
      ADBQuery.Params.CreateParam(ftUnknown, LParamName, ptInput);
      if I < High(LDetailFieldDBColumnNames) then
        LClause := LClause + ' and ';
    end;
    Result := AddToSQLWhereClause(Result, '(' + LClause + ')');
  end;
end;

function TKSQLBuilder.GetSortClause(const AViewField: TKViewField; const AIsDescending: Boolean): string;
begin
  if AViewField.Expression <> '' then
  begin
    Result := AViewField.Expression;
    ExpandQualification(Result, AViewField.Table.Model.DBTableName);
  end
  else if AViewField.IsReference then
    if AViewField.ModelField.ReferencedModel.CaptionField.Expression <> '' then begin
      Result := AViewField.ModelField.ReferencedModel.CaptionField.Expression;
      ExpandQualification(Result, AViewField.DBName);
    end
    else
      Result := AViewField.QualifiedDBNameOrExpression
  else begin
    Result := '{Q}' + DelimitId(AViewField.DBNameOrExpression);
    ExpandQualification(Result, AViewField.Table.Model.DBTableName);
  end;
  if AIsDescending then
    Result := Result + ' desc';
end;

function TKSQLBuilder.GetModelKeyWhereClause(const AModel: TKModel; const ADBQuery: TEFDBQuery): string;
var
  I: Integer;
  LKeyDBColumnNames: TStringDynArray;
begin
  LKeyDBColumnNames := AModel.GetKeyDBColumnNames();
  Result := '';
  for I := Low(LKeyDBColumnNames) to High(LKeyDBColumnNames) do
  begin
    Result := Result + '{Q}' + DelimitId(LKeyDBColumnNames[I]) + ' = :' + LKeyDBColumnNames[I];
    ADBQuery.Params.CreateParam(ftUnknown, LKeyDBColumnNames[I], ptInput);
    if I < High(LKeyDBColumnNames) then
      Result := Result + ' and ';
  end;
end;

procedure TKSQLBuilder.AssignSelectQueryParams(const AViewTable: TKViewTable;
  const ADBQuery: TEFDBQuery; const AMasterValues: TEFNode);
var
  I: Integer;
  LField: TKModelField;
  LParam: TParam;
  LFieldName: string;
begin
  Assert((ADBQuery.Params.Count = 0) or Assigned(AMasterValues), '(ADBQuery.Params.Count = 0) or Assigned(AMasterValues)');
  for I := 0 to ADBQuery.Params.Count - 1 do
  begin
    LParam := ADBQuery.Params[I];
    // Each parameter is created by GetSelectWhereClause and named after a key
    // COLUMN of the master, while the master record addresses its values by
    // FIELD name (aliased as the store names them). Resolve the column on the
    // MASTER model: the lookup used to be done on AViewTable.Model, which is
    // the DETAIL model and has no field named after the master's key column,
    // so it always missed and fell back to using the column name as a field
    // name — which worked only while the two coincided, and broke as soon as
    // they diverged (models imported from Oracle: column MASTER_ID, field
    // MasterId). FindFieldByPhysicalName descends into reference sub-fields,
    // so a master key that lives inside a reference resolves as well.
    // The fallback is kept for the cases that do not resolve.
    LField := nil;
    if Assigned(AViewTable.MasterTable) then
      LField := AViewTable.MasterTable.Model.FindFieldByPhysicalName(LParam.Name);
    if Assigned(LField) then
      LFieldName := AViewTable.MasterTable.ApplyFieldAliasedName(LField.FieldName)
    else
      LFieldName := LParam.Name;
    AMasterValues.GetNode(LFieldName).AssignValueToParam(LParam);
  end;
end;

end.

