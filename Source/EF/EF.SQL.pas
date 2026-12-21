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

///	<summary>
///	  Classes and routines used for building, parsing and modifying SQL
///	  statements.
///	</summary>
unit EF.SQL;

{$I EF.Defines.inc}

interface

uses
  System.Classes,
  Data.DB,
  EF.Types,
  EF.DB;

type
  ///	<summary>
  ///	  Static class that holds SQL-statement building routines.
  ///	</summary>
  TEFSQLBuilder = class
  public
    ///	<summary>Builds a SQL delete command with ATableName as target and no where clause.</summary>
    class procedure BuildEmptyTableCommand(const ATableName: string;
      const ACommand: TEFDBCommand);
    ///	<summary>Builds a parameterized SQL select query with ASelectList in the select clause, ATableName as source and AKeyFieldNames as fields in the where clause.</summary>
    class procedure BuildRecordExistsQuery(const ATableName: string;
      const ASelectList: string; const AKeyFieldNames: TStrings;
      const AQuery: TEFDBQuery);
    ///	<summary>Builds a parameterized SQL select query with ALookupResultFieldNames in the select clause, ALookupTableName as source and ALookupKeyFieldNames as fields in the where clause. AKeyFieldNames are used as names for the params in the where clause.</summary>
    class procedure BuildLookupQuery(const ALookupTableName,
      ALookupResultFieldNames, ALookupKeyFieldNames,
      AKeyFieldNames: string; const AQuery: TEFDBQuery);
    ///	<summary>Builds a parameterized SQL insert command with ATableName as target and AFieldNames as field and param names.</summary>
    class procedure BuildInsertCommand(const ATableName: string;
      const AFieldNames: TStrings; const ACommand: TEFDBCommand);
    ///	<summary>Builds a parameterized SQL update command with ATableName as target, AFieldNames as fields in the set clause and AKeyFieldNames as fields in the where clause.</summary>
    class procedure BuildUpdateCommand(const ATableName: string;
      const AFieldNames, AKeyFieldNames: TStrings; const ACommand: TEFDBCommand);
    ///	<summary>Builds a parameterized SQL delete command with ATableName as target and AKeyFieldNames as fields in the where clause.</summary>
    class procedure BuildDeleteCommand(const ATableName: string;
      const AKeyFieldNames: TStrings; const ACommand: TEFDBCommand);
  end;

const
  ///	<summary>
  ///	  Quote character in SQL.
  ///	</summary>
  SQLQuote = '''';

///	<summary>
///	  Works like Delphi's QuotedStr, but uses SQLQuote instead of a hard-coded
///	  quote.
///	</summary>
function SQLQuotedStr(const AString: string): string;

///	<summary>
///	  Removes leading and trailing SQLQuotes from the string.
///	</summary>
function RemoveSQLQuotes(const AString: string): string;

const
  /// <summary>Stands for a '%' typed by a user while the SQL around it still
  /// goes through the macro engine: a value is data, and a '%Auth:...%' in it
  /// must not be expanded. A character of the private use area, which no
  /// user types and no macro contains. <see cref="SQLRestoreUserText" />
  /// puts the '%' back when the macros are done.</summary>
  SQL_USER_PERCENT = #$E000;
  /// <summary>The escape character of the LIKE patterns that hold a value of
  /// the user (<see cref="SQLEscapeLikeValue" />): a '!' is accepted by every
  /// supported engine in an <c>escape '!'</c> clause.</summary>
  SQL_LIKE_ESCAPE = '!';
  /// <summary>The clause that goes after such a LIKE pattern.</summary>
  SQL_LIKE_ESCAPE_CLAUSE = ' escape ''' + SQL_LIKE_ESCAPE + '''';

/// <summary>AValue with the wildcards of LIKE ('%', '_') and the escape
/// character itself preceded by <c>SQL_LIKE_ESCAPE</c>, so that the pattern
/// finds them as written: what the user types is text, not a wildcard. Only
/// valid in a LIKE followed by <c>SQL_LIKE_ESCAPE_CLAUSE</c>.</summary>
function SQLEscapeLikeValue(const AValue: string): string;

/// <summary>AText with its '%' turned into <c>SQL_USER_PERCENT</c>.</summary>
function SQLProtectUserText(const AText: string): string;

/// <summary>The '%' of the users back in a statement whose macros have been
/// expanded: call it last, right before the statement is executed.</summary>
function SQLRestoreUserText(const AText: string): string;

/// <summary>
///  Replaces every APlaceholder (e.g. <c>{value}</c>, <c>{CustomerId}</c>) in
///  the SQL text AExpression with AValue, a value that came from a user, so
///  that it can only ever be a value:
///  <para>inside a string literal (an odd number of quotes before it) its
///  quotes are doubled and its '%' protected from the macros
///  (<see cref="SQLProtectUserText" />); when the literal is the pattern of a
///  LIKE (<c>x like '%{value}%'</c>, also inside functions such as
///  <c>like upper('%{value}%')</c>) its '%' and '_' are text, not wildcards
///  (<see cref="SQLEscapeLikeValue" />), and the LIKE gets
///  <c>escape '!'</c>. A pattern written otherwise (a concatenation, an
///  escape clause of its own) keeps the value as it is;</para>
///  <para>outside one only a number (dot or comma as the decimal separator)
///  or True/False goes in as it is; anything else becomes NULL, which
///  matches nothing.</para>
///  The placeholder is matched ignoring case.
/// </summary>
procedure SQLReplaceUserValue(var AExpression: string; const APlaceholder, AValue: string);

///	<summary>Returns the SQL select clause (field list) from a given SQL
/// statement. The return value does not include the "select" keyword.</summary>
function GetSQLSelectClause(const ASQL: string): string;

///	<summary>Returns the SQL from clause from a given SQL
/// statement. The return value does not include the "from" keyword.</summary>
function GetSQLFromClause(const ASQL: string): string;

///	<summary>Returns the SQL where clause from a given SQL statement. The
///	return value does not include the "where" keyword.</summary>
function GetSQLWhereClause(const ASQL: string): string;

///	<summary>
///	  Changes the SQL where clause of a given SQL statement. If the statement
///	  doesn't initially have a where clause, it is added.
///	</summary>
function SetSQLWhereClause(const ASQL, ANewClause: string): string;

///	<summary>
///	  Adds text to the SQL where clause of a given statement; the new text is
///	  connected to any existing text in the where clause through the specified
///	  connector.
///	</summary>
function AddToSQLWhereClause(const ASQL, ANewClause: string;
  const AConnector: string = 'and'): string;

///	<summary>
///	  Returns the SQL order by clause from a given SQL statement. The return
///	  value does not include the "order by" keywords.
///	</summary>
function GetSQLOrderByClause(const ASQL: string): string;

///	<summary>
///	  Changes the SQL order by clause of a given SQL statement. If the
///	  statement doesn't initially have an order by clause, it is added.
///	</summary>
function SetSQLOrderByClause(const ASQL, ANewClause: string): string;

///	<summary>
///	  Returns the SQL into clause from a given SQL statement. This function
///	  works on the into clause that may precede the from clause in some
///	  databases (namely SQL Server).
///	</summary>
function GetSQLIntoClause(const ASQL: string): string;

///	<summary>
///	  Returns True if the specified statement is a query, that is it returns a
///	  result set. By default all select statements (except the select ... into
///	  form) are queries and everything else is not.
///	</summary>
function IsQuery(const ASQLStatement: string): Boolean;

const
  ///	<summary>
  ///	  Marks the beginning of a part of a SQL statement that the EF parser
  ///	  will ignore.
  ///	</summary>
  EF_PARSER_SKIP_BEGIN_MARKER = '/**EF_PARSER_SKIP_BEGIN**/';

  ///	<summary>
  ///	  Marks the end of a part of a SQL statement that the EF parser will
  ///	  ignore.
  ///	</summary>
  EF_PARSER_SKIP_END_MARKER = '/**EF_PARSER_SKIP_END**/';

implementation

uses
  System.SysUtils,
  System.StrUtils,
  System.Variants,
  EF.StrUtils,
  EF.Localization;

{ TEFSQLBuilder }

class procedure TEFSQLBuilder.BuildDeleteCommand(const ATableName: string;
  const AKeyFieldNames: TStrings; const ACommand: TEFDBCommand);
var
  LKeyFieldNameIndex: Integer;
  LCommandText: string;
begin
  Assert(Assigned(AKeyFieldNames), 'Assigned(AKeyFieldNames)');
  Assert(Assigned(ACommand), 'Assigned(ACommand)');
  if ATableName = '' then
    raise EEFError.Create(_('Unspecified table name.'));
  if AKeyFieldNames.Count = 0 then
    raise EEFError.Create(_('Unspecified key field name list.'));

  if ACommand.Prepared then
    ACommand.Prepared := False;
  ACommand.Params.BeginUpdate;
  try
    ACommand.Params.Clear;
    LCommandText := 'delete from ' + ATableName + ' where ';
    for LKeyFieldNameIndex := 0 to AKeyFieldNames.Count - 1 do
    begin
      if LKeyFieldNameIndex <> 0 then
        LCommandText := LCommandText + ' and ';
      LCommandText := LCommandText + AKeyFieldNames[LKeyFieldNameIndex]
        + ' = :' + AKeyFieldNames[LKeyFieldNameIndex];
      ACommand.Params.CreateParam(ftUnknown, AKeyFieldNames[LKeyFieldNameIndex], ptInput);
    end;
    ACommand.CommandText := LCommandText;
  finally
    ACommand.Params.EndUpdate;
  end;
end;

class procedure TEFSQLBuilder.BuildEmptyTableCommand(const ATableName: string;
  const ACommand: TEFDBCommand);
begin
  Assert(Assigned(ACommand), 'Assigned(ACommand)');
  if ATableName = '' then
    raise EEFError.Create(_('Unspecified table name.'));

  if ACommand.Prepared then
    ACommand.Prepared := False;
  ACommand.CommandText := 'delete from ' + ATableName;
end;

class procedure TEFSQLBuilder.BuildInsertCommand(const ATableName: string;
  const AFieldNames: TStrings; const ACommand: TEFDBCommand);
var
  LFieldNameIndex: Integer;
  LCommandText: string;
begin
  Assert(Assigned(AFieldNames), 'Assigned(AFieldNames)');
  Assert(Assigned(ACommand), 'Assigned(ACommand)');
  if ATableName = '' then
    raise EEFError.Create(_('Unspecified table name.'));
  if AFieldNames.Count = 0 then
    raise EEFError.Create(_('Unspecified field name list.'));

  if ACommand.Prepared then
    ACommand.Prepared := False;
  ACommand.Params.BeginUpdate;
  try
    ACommand.Params.Clear;
    LCommandText := 'insert into ' + ATableName + ' (';
    for LFieldNameIndex := 0 to AFieldNames.Count - 1 do
    begin
      if LFieldNameIndex <> 0 then
        LCommandText := LCommandText + ', ';
      LCommandText := LCommandText + AFieldNames[LFieldNameIndex];
    end;
    LCommandText := LCommandText + ') values (';
    for LFieldNameIndex := 0 to AFieldNames.Count - 1 do
    begin
      if LFieldNameIndex <> 0 then
        LCommandText := LCommandText + ', ';
      LCommandText := LCommandText + ':' + AFieldNames[LFieldNameIndex];
      ACommand.Params.CreateParam(ftUnknown, AFieldNames[LFieldNameIndex], ptInput);
    end;
    LCommandText := LCommandText + ')';
    ACommand.CommandText := LCommandText;
  finally
    ACommand.Params.EndUpdate;
  end;
end;

class procedure TEFSQLBuilder.BuildRecordExistsQuery(
  const ATableName: string; const ASelectList: string;
  const AKeyFieldNames: TStrings; const AQuery: TEFDBQuery);
var
  LKeyFieldNameIndex: Integer;
  LCommandText: string;
begin
  Assert(Assigned(AKeyFieldNames), 'Assigned(AKeyFieldNames)');
  Assert(Assigned(AQuery), 'Assigned(AQuery)');
  if ATableName = '' then
    raise EEFError.Create(_('Unspecified table name.'));
  if ASelectList = '' then
    raise EEFError.Create(_('Unspecified field name list.'));
  if AKeyFieldNames.Count = 0 then
    raise EEFError.Create(_('Unspecified key field name list.'));

  if AQuery.Prepared then
    AQuery.Prepared := False;
  AQuery.Params.BeginUpdate;
  try
    AQuery.Params.Clear;
    LCommandText := 'select ' + ASelectList + ' from ' + ATableName + ' where ';
    for LKeyFieldNameIndex := 0 to AKeyFieldNames.Count - 1 do
    begin
      if LKeyFieldNameIndex <> 0 then
        LCommandText := LCommandText + ' and ';
      LCommandText := LCommandText + AKeyFieldNames[LKeyFieldNameIndex]
        + ' = :' + AKeyFieldNames[LKeyFieldNameIndex];
      AQuery.Params.CreateParam(ftUnknown, AKeyFieldNames[LKeyFieldNameIndex], ptInput);
    end;
    AQuery.CommandText := LCommandText;
  finally
    AQuery.Params.EndUpdate;
  end;
end;

class procedure TEFSQLBuilder.BuildUpdateCommand(const ATableName: string;
  const AFieldNames, AKeyFieldNames: TStrings; const ACommand: TEFDBCommand);
var
  LFieldNameIndex, LKeyFieldNameIndex: Integer;
  LCommandText: string;
  LSetClause: string;
begin
  Assert(Assigned(AFieldNames), 'Assigned(AFieldNames)');
  Assert(Assigned(AKeyFieldNames), 'Assigned(AKeyFieldNames)');
  Assert(Assigned(ACommand), 'Assigned(ACommand)');

  if ATableName = '' then
    raise EEFError.Create(_('Unspecified table name.'));
  if AFieldNames.Count = 0 then
    raise EEFError.Create(_('Unspecified field name list.'));
  if AKeyFieldNames.Count = 0 then
    raise EEFError.Create(_('Unspecified key field name list.'));

  if ACommand.Prepared then
    ACommand.Prepared := False;
  ACommand.Params.BeginUpdate;
  try
    ACommand.Params.Clear;
    LCommandText := 'update ' + ATableName + ' set ';
    LSetClause := '';
    for LFieldNameIndex := 0 to AFieldNames.Count - 1 do
    begin
      // Don't put key fields in the set clause, as we don't support
      // two parameters with the same name in a SQL statement.
      if AKeyFieldNames.IndexOf(AFieldNames[LFieldNameIndex]) < 0 then
      begin
        if LSetClause <> '' then
          LSetClause := LSetClause + ', ';
        LSetClause := LSetClause + AFieldNames[LFieldNameIndex]
          + ' = :' + AFieldNames[LFieldNameIndex];
        ACommand.Params.CreateParam(ftUnknown, AFieldNames[LFieldNameIndex], ptInput);
      end;
    end;
    LCommandText := LCommandText + LSetClause + ' where ';
    for LKeyFieldNameIndex := 0 to AKeyFieldNames.Count - 1 do
    begin
      if LKeyFieldNameIndex <> 0 then
        LCommandText := LCommandText + ' and ';
      LCommandText := LCommandText + AKeyFieldNames[LKeyFieldNameIndex]
        + ' = :' + AKeyFieldNames[LKeyFieldNameIndex];
      ACommand.Params.CreateParam(ftUnknown, AKeyFieldNames[LKeyFieldNameIndex], ptInput);
    end;
    ACommand.CommandText := LCommandText;
  finally
    ACommand.Params.EndUpdate;
  end;
end;

class procedure TEFSQLBuilder.BuildLookupQuery(const ALookupTableName,
  ALookupResultFieldNames, ALookupKeyFieldNames, AKeyFieldNames: string;
  const AQuery: TEFDBQuery);
var
  LStatement: string;

  function BuildSelectStatement(const ASelectFieldNames, ATableNameSpecification: string): string;
  begin
    if Pos('SELECT', AnsiUpperCase(Trim(ATableNameSpecification))) = 1 then
      Result := ATableNameSpecification
    else
      Result := 'select ' + ASelectFieldNames + ' from ' + ATableNameSpecification;
  end;

  procedure AddWhereClause(var AStatement: string; const ALookupKeyFieldNames,
    AKeyFieldNames: string);
  var
    LParamIndex: Integer;
    LParamNameList: TStrings;
    LFieldNameList: TStrings;
  begin
    if Pos('WHERE', AnsiUpperCase(AStatement)) = 0 then
      AStatement := AStatement + ' where '
    else
      AStatement := AStatement + ' and ';
    LParamNameList := TStringList.Create;
    try
      LParamNameList.CommaText := AKeyFieldNames;
      LFieldNameList := TStringList.Create;
      try
        LFieldNameList.CommaText := ALookupKeyFieldNames;
        if LParamNameList.Count <> LFieldNameList.Count then
          raise Exception.CreateFmt(_('List length mismatch between "%s" and "%s".'), [ALookupKeyFieldNames, AKeyFieldNames]);
        for LParamIndex := 0 to LParamNameList.Count - 1 do
        begin
          LStatement := LStatement + LFieldNameList[LParamIndex] + ' = :'
            + LParamNameList[LParamIndex];
          if LParamIndex < LParamNameList.Count - 1 then
            LStatement := LStatement + ' and ';
        end;
      finally
        LFieldNameList.Free;
      end;
    finally
      LParamNameList.Free;
    end;
  end;

begin
  LStatement := BuildSelectStatement(ALookupResultFieldNames, ALookupTableName);
  AddWhereClause(LStatement, ALookupKeyFieldNames, AKeyFieldNames);
  AQuery.CommandText := LStatement;
end;

function SQLQuotedStr(const AString: string): string;
begin
  Result := AString;
  ReplaceAllCaseSensitive(Result, SQLQuote, SQLQuote + SQLQuote);
  // Insert is faster than concatenation + assignment.
  Insert(SQLQuote, Result, 1);
  Insert(SQLQuote, Result, Length(Result) + 1);
end;

function SQLProtectUserText(const AText: string): string;
begin
  Result := StringReplace(AText, '%', SQL_USER_PERCENT, [rfReplaceAll]);
end;

function SQLRestoreUserText(const AText: string): string;
begin
  Result := StringReplace(AText, SQL_USER_PERCENT, '%', [rfReplaceAll]);
end;

// A number as SQL writes it, or '' when AValue is not one.
function SQLNumberLiteral(const AValue: string): string;
var
  LText: string;
  I, LDigits, LSeparators: Integer;
begin
  Result := '';
  LText := Trim(AValue);
  if LText = '' then
    Exit;
  LDigits := 0;
  LSeparators := 0;
  for I := 1 to Length(LText) do
  begin
    if CharInSet(LText[I], ['0'..'9']) then
      Inc(LDigits)
    else if CharInSet(LText[I], ['.', ',']) then
    begin
      Inc(LSeparators);
      LText[I] := '.';
    end
    else if not ((I = 1) and CharInSet(LText[I], ['+', '-'])) then
      Exit;
  end;
  if (LDigits > 0) and (LSeparators <= 1) then
    Result := LText;
end;

function SQLEscapeLikeValue(const AValue: string): string;
begin
  Result := ReplaceStr(AValue, SQL_LIKE_ESCAPE, SQL_LIKE_ESCAPE + SQL_LIKE_ESCAPE);
  Result := ReplaceStr(Result, '%', SQL_LIKE_ESCAPE + '%');
  Result := ReplaceStr(Result, '_', SQL_LIKE_ESCAPE + '_');
end;

type
  // What SQLReplaceUserValue does with a value inside a literal.
  TSQLLikeMode = (
    slmNone,      // not a LIKE pattern: the value as it is
    slmAddClause, // a LIKE pattern: escape the value and add the clause
    slmEscape);   // a LIKE pattern that already has our clause: escape only

// Whether the string literal holding the placeholder at APos (inside it) is the
// pattern of a LIKE, and where the escape clause goes (AInsertPos, the position
// right after the pattern). Recognized: like 'p', like f('p'), like f(g('p')),
// ilike too; anything else is slmNone.
function SQLLikeMode(const AExpression: string; const APos, APlaceholderLength: Integer;
  out AInsertPos: Integer): TSQLLikeMode;
var
  I, LOpen, LLastClose, LParens, LTokens, LStart: Integer;
  LInLiteral, LAfterParen, LFound: Boolean;
  LWord, LRest: string;
begin
  Result := slmNone;
  AInsertPos := 0;
  // The quote that opened the literal ('' inside it is a quote, not an end).
  LOpen := 0;
  LLastClose := -1;
  LInLiteral := False;
  for I := 1 to APos - 1 do
    if AExpression[I] = '''' then
    begin
      if LInLiteral then
      begin
        LInLiteral := False;
        LLastClose := I;
      end
      else
      begin
        LInLiteral := True;
        if LLastClose <> I - 1 then
          LOpen := I;
      end;
    end;
  if LOpen = 0 then
    Exit;
  // Back from the literal: '(' and function names, then LIKE.
  I := LOpen - 1;
  LParens := 0;
  LAfterParen := False;
  LFound := False;
  for LTokens := 1 to 8 do
  begin
    while (I > 0) and (AExpression[I] <= ' ') do
      Dec(I);
    if I < 1 then
      Exit;
    if AExpression[I] = '(' then
    begin
      Inc(LParens);
      LAfterParen := True;
      Dec(I);
      Continue;
    end;
    LStart := I;
    while (LStart > 0) and CharInSet(AExpression[LStart], ['A'..'Z', 'a'..'z', '0'..'9', '_', '.']) do
      Dec(LStart);
    LWord := Copy(AExpression, LStart + 1, I - LStart);
    if SameText(LWord, 'like') or SameText(LWord, 'ilike') then
    begin
      LFound := True;
      Break;
    end;
    // A function name must come right before a '(' already seen.
    if (LWord = '') or not LAfterParen then
      Exit;
    LAfterParen := False;
    I := LStart;
  end;
  if not LFound then
    Exit;
  // Forward from the placeholder: the end of the literal, then the ')'.
  I := APos + APlaceholderLength;
  while I <= Length(AExpression) do
  begin
    if AExpression[I] = '''' then
    begin
      if (I < Length(AExpression)) and (AExpression[I + 1] = '''') then
        Inc(I)
      else
        Break;
    end;
    Inc(I);
  end;
  if I > Length(AExpression) then
    Exit;
  Inc(I);
  while LParens > 0 do
  begin
    while (I <= Length(AExpression)) and (AExpression[I] <= ' ') do
      Inc(I);
    if (I > Length(AExpression)) or (AExpression[I] <> ')') then
      Exit;
    Inc(I);
    Dec(LParens);
  end;
  AInsertPos := I;
  LRest := TrimLeft(Copy(AExpression, I, MaxInt));
  if StartsText('escape', LRest) and ((Length(LRest) = 6) or not CharInSet(LRest[7], ['A'..'Z', 'a'..'z', '0'..'9', '_'])) then
  begin
    // An escape clause of the template: ours is reused, another one is the
    // author's choice and the value is left alone.
    if StartsText(TrimLeft(SQL_LIKE_ESCAPE_CLAUSE), LRest) then
      Result := slmEscape;
  end
  else
    Result := slmAddClause;
end;

procedure SQLReplaceUserValue(var AExpression: string; const APlaceholder, AValue: string);
var
  LPos, LQuotes, I, LInsertPos: Integer;
  LValue: string;
  LLikeMode: TSQLLikeMode;
begin
  if APlaceholder = '' then
    Exit;
  LPos := Pos(UpperCase(APlaceholder), UpperCase(AExpression));
  while LPos > 0 do
  begin
    LQuotes := 0;
    for I := 1 to LPos - 1 do
      if AExpression[I] = '''' then
        Inc(LQuotes);
    if Odd(LQuotes) then
    begin
      LValue := ReplaceStr(AValue, '''', '''''');
      LLikeMode := SQLLikeMode(AExpression, LPos, Length(APlaceholder), LInsertPos);
      if LLikeMode <> slmNone then
        LValue := SQLEscapeLikeValue(LValue);
      // The clause goes after the placeholder: inserted first, LPos holds.
      if LLikeMode = slmAddClause then
        Insert(SQL_LIKE_ESCAPE_CLAUSE, AExpression, LInsertPos);
      LValue := SQLProtectUserText(LValue);
    end
    else
    begin
      LValue := SQLNumberLiteral(AValue);
      if (LValue = '') and (SameText(Trim(AValue), 'True') or SameText(Trim(AValue), 'False')) then
        LValue := Trim(AValue);
      if LValue = '' then
        LValue := 'NULL';
    end;
    AExpression := Copy(AExpression, 1, LPos - 1) + LValue +
      Copy(AExpression, LPos + Length(APlaceholder), MaxInt);
    LPos := PosEx(UpperCase(APlaceholder), UpperCase(AExpression), LPos + Length(LValue));
  end;
end;

function RemoveSQLQuotes(const AString: string): string;
var
  LStringLength: Integer;
begin
  // Start from the input: a string long enough but not quoted used to leave
  // Result unassigned, and for a managed type the return slot is often the
  // caller's own variable, so the function handed back whatever that variable
  // happened to hold.
  Result := AString;
  LStringLength := Length(AString);
  if (LStringLength >= 2) and (AString[1] = SQLQuote)
      and (AString[LStringLength] = SQLQuote) then
    Result := Copy(AString, 2, LStringLength - 2);
end;

const
  sqlSelect = 'select';
  sqlInto = 'into';
  sqlFrom = 'from';
  sqlWhere = 'where';
  sqlOrder = 'order';
  sqlGroup = 'group';
  sqlBy = 'by';
  sqlHaving = 'having';
  sqlPlan = 'plan';
  sqlUnion = 'union';

type
  {
    Strips from a given SQL string all the parts that EF cannot or shouldn't
    parse, and replaces them with known identifier strings. It can then replace
    back the identifier strings with the stripped parts they represent.

    This class is meant to be uses this way: pass a SQL string to it and get back
    the stripped version; parse the stripped version; pass back the stripped
    version (or part of it) to have it "unstripped".
  }
  TEFSQLStripper = class
  private
    FStrippedParts: TStrings;
    function RecursiveStrip(const ASQLString: string): string;
  public
    procedure AfterConstruction; override;
    destructor Destroy; override;
    {
      Strips any skippable parts from the passed string and replaces them with
      identifiers. Keeps track of each stripped part and its identifier.
    }
    function Strip(const ASQLString: string): string;
    {
      replaces back the identifiers in the passed string with the previously
      stripped parts.
    }
    function Unstrip(const AStrippedSQLString: string): string;
  end;

{ TEFSQLStripper }

procedure TEFSQLStripper.AfterConstruction;
begin
  inherited;
  FStrippedParts := TStringList.Create;
end;

destructor TEFSQLStripper.Destroy;
begin
  FreeAndNil(FStrippedParts);
  inherited;
end;

function TEFSQLStripper.Strip(const ASQLString: string): string;
begin
  FStrippedParts.Clear;
  Result := RecursiveStrip(ASQLString);
end;

function TEFSQLStripper.RecursiveStrip(const ASQLString: string): string;
var
  LBeginPos: Integer;
  LEndPos: Integer;
  LOffset: Integer;
  LStrippedPart: string;
  LId: string;
begin
  LOffset := 1;
  LBeginPos := PosEx(EF_PARSER_SKIP_BEGIN_MARKER, ASQLString, LOffset);
  if LBeginPos = 0 then
    Result := ASQLString
  else
  begin
    LOffset := LBeginPos + Length(EF_PARSER_SKIP_BEGIN_MARKER) + 1;
    LEndPos := PosEx(EF_PARSER_SKIP_END_MARKER, ASQLString, LOffset);
    if LEndPos = 0 then
      raise EEFError.CreateFmt(_('Unmatched SQL skip marker pair in "%s".'), [ASQLString]);
    LStrippedPart := Copy(ASQLString, LBeginPos, LEndPos - LBeginPos + Length(EF_PARSER_SKIP_END_MARKER));
    LId := '/**EF_STRIPPED_PART_' + IntToStr(FStrippedParts.Count) + '**/';
    FStrippedParts.Add(LId + '=' + LStrippedPart);
    Result := RecursiveStrip(Copy(ASQLString, 1, LBeginPos - 1) +
      LId + Copy(ASQLString, LEndPos + Length(EF_PARSER_SKIP_END_MARKER) + 1, MaxInt));
  end;
end;

function TEFSQLStripper.Unstrip(const AStrippedSQLString: string): string;
var
  LPartIndex: Integer;
begin
  Result := AStrippedSQLString;
  for LPartIndex := 0 to FStrippedParts.Count - 1 do
    ReplaceAllCaseSensitive(Result, FStrippedParts.Names[LPartIndex],
      FStrippedParts.ValueFromIndex[LPartIndex]);
end;

{
  Returns the contents of a given SQL clause. AOtherClauses should contain a
  list of clauses that syntactically may follow the requested clause. 
  Implements the GetSQL*Clause functions.
}
function GetSQLClause(const ASQL, AClause: string;
  const AOtherClauses: array of string): string;
var
  LSQL: string;
  LAfterFoundClause: string;
  LFoundClausePos, LOtherClausesPos: Integer;
  LStripper: TEFSQLStripper;
begin
  Result := '';
  LStripper := TEFSQLStripper.Create;
  try
    LSQL := LStripper.Strip(ASQL);

    LFoundClausePos := WordPos(AClause, LSQL);
    if LFoundClausePos > 0 then
    begin
      LAfterFoundClause := Copy(LSQL, LFoundClausePos + Length(AClause),
        Length(LSQL) - LFoundClausePos);
      LOtherClausesPos := WordPos(AOtherClauses, LAfterFoundClause);
      if LOtherClausesPos > 0 then
        Result := Trim(Copy(LAfterFoundClause, 1, LOtherClausesPos - 1))
      else
        Result := Trim(LAfterFoundClause);
      Result := LStripper.Unstrip(Result);
    end;
  finally
    FreeAndNil(LStripper);
  end;
end;

{
  Replaces the contents of a given SQL clause in a specified SQL statement.
  AOtherClauses should contain a list of clauses that syntactically may
  follow the requested clause. Implements the SetSQL*Clause functions.
}
function SetSQLClause(const ASQL, AClause, ANewClause: string;
  AOtherClauses: array of string): string;
var
  LSQL: string;
  LFoundClausePos: Integer;
  LCurrentOtherClausePos, LFirstOtherClausePos: Integer;
  LStripper: TEFSQLStripper;

  function TranslateClause(const AClause: string): string;
  begin
    if (AClause = sqlOrder) or (AClause = sqlGroup) then
      Result := AClause + ' ' + sqlBy
    else
      Result := AClause;
  end;

  {
    Returns the position of the first clause, among those in AOtherClauses,
    in the ASQL string. Returns 0 if no clauses are found.
  }
  function GetFirstOtherClausePos(const ASQL: string): Integer;
  var
    LClauseIndex: Integer;
  begin
    Result := MaxInt;
    for LClauseIndex := Low(AOtherClauses) to High(AOtherClauses) do
    begin
      LCurrentOtherClausePos := WordPos(AOtherClauses[LClauseIndex], ASQL);
      if (LCurrentOtherClausePos <> 0) and (LCurrentOtherClausePos < Result) then
        Result := LCurrentOtherClausePos;
    end;
    if Result = MaxInt then
      Result := 0;
  end;

begin
  LStripper := TEFSQLStripper.Create;
  try
    LSQL := LStripper.Strip(ASQL);

    Result := LSQL;
    LFoundClausePos := WordPos(AClause, Result);
    if LFoundClausePos > 0 then
    begin
      Result := Copy(Result, 1, LFoundClausePos - 1);
      if ANewClause <> '' then
        Result := Result + ' ' + TranslateClause(AClause) + ' ' + ANewClause;
      // Other clauses are appended to the tail.
      LFirstOtherClausePos := GetFirstOtherClausePos(LSQL);
      if LFirstOtherClausePos <> 0 then
        Result := Result + ' ' + Copy(LSQL, LFirstOtherClausePos, MaxInt);
    end
    else if ANewClause <> '' then
    begin
      // No clause, but other clauses found - insert my clause before them.
      LFirstOtherClausePos := GetFirstOtherClausePos(LSQL);
      if LFirstOtherClausePos <> 0 then
        Insert(' ' + AClause + ' ' + ANewClause + ' ', Result, LFirstOtherClausePos)
      else
        // No other clauses - append.
        Result := Result + ' ' + AClause + ' ' + ANewClause;
    end;
    Result := LStripper.Unstrip(Result);
  finally
    FreeAndNil(LStripper);
  end;
end;

function GetSQLSelectClause(const ASQL: string): string;
begin
  Result := GetSQLClause(ASQL, sqlSelect, [sqlFrom]);
end;

function GetSQLFromClause(const ASQL: string): string;
begin
  Result := GetSQLClause(ASQL, sqlFrom,
    [sqlWhere, sqlGroup, sqlHaving, sqlUnion, sqlPlan, sqlOrder]);
end;

function GetSQLWhereClause(const ASQL: string): string;
begin
  Result := GetSQLClause(
    ASQL, sqlWhere, [sqlGroup, sqlHaving, sqlUnion, sqlPlan, sqlOrder]);
end;

function GetSQLIntoClause(const ASQL: string): string;
begin
  Result := GetSQLClause(
    ASQL, sqlInto, [sqlFrom]);
end;

function SetSQLWhereClause(const ASQL, ANewClause: string): string;
begin
  Result := SetSQLClause(ASQL, sqlWhere, ANewClause,
    [sqlGroup, sqlHaving, sqlUnion, sqlPlan, sqlOrder]);
end;

function AddToSQLWhereClause(const ASQL, ANewClause: string;
  const AConnector: string = 'and'): string;
var
  LCurrentClause: string;
begin
  if ANewClause <> '' then
  begin
    LCurrentClause := GetSQLWhereClause(ASQL);
    if LCurrentClause = '' then
      LCurrentClause := ANewClause
    else
      LCurrentClause := LCurrentClause + ' ' + AConnector + ' ' + ANewClause;
    Result := SetSQLWhereClause(ASQL, LCurrentClause);
  end
  else
    Result := ASQL;
end;

function GetSQLOrderByClause(const ASQL: string): string;
begin
  Result := GetSQLClause(ASQL, sqlOrder, ['']);
  if Result <> '' then
    Result := GetSQLClause(Result, sqlBy, ['']);
end;

function SetSQLOrderByClause(const ASQL, ANewClause: string): string;
const
  sqlOrderBy = ' ' + sqlOrder + ' ' + sqlBy + ' ';
var
  FoundClausePos: Integer;
begin
  Result := ASQL;
  FoundClausePos := WordPos(sqlOrder, Result);
  if FoundClausePos > 0 then
    Result := Copy(Result, 1, FoundClausePos - 1);
  if ANewClause <> '' then
    Result := Result + sqlOrderBy + ANewClause;
end;

function IsQuery(const ASQLStatement: string): Boolean;
var
  LSQLStatement: string;
  LFirstToken: string;
  LStripper: TEFSQLStripper;
begin
  LStripper := TEFSQLStripper.Create;
  try
    LSQLStatement := LStripper.Strip(ASQLStatement);

    Result := False;
    LSQLStatement := Trim(LSQLStatement);
    LFirstToken := Copy(LSQLStatement, 1, Pos(' ', LSQLStatement) - 1);
    if SameText(LFirstToken, 'select') and (GetSQLIntoClause(LSQLStatement) = '') then
      Result := True;
  finally
    FreeAndNil(LStripper);
  end;
end;

end.
