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
///	  FireDac-based database access layer.
///	</summary>
unit EF.DB.FD;

{$I EF.Defines.inc}

interface

uses
  System.Classes,
  Data.DB,
  FireDAC.Comp.Client,
  {$IFDEF IBFB_SUPPORT}
  FireDAC.Phys.IBBase,
  FireDAC.Phys.FB,
  FireDAC.Phys.IB,
  {$ENDIF}
  {$IFDEF MSSQL_SUPPORT}
  FireDAC.Phys.MSSQL,
  FireDAC.Phys.MSSQLMeta,
  {$ENDIF}
  {$IFDEF SYBASE_SUPPORT}
  FireDAC.Phys.ASA,
  FireDAC.Phys.ASAWrapper,
  {$ENDIF}
  {$IFDEF ORACLE_SUPPORT}
  FireDAC.Phys.Oracle,
  FireDAC.Phys.OracleMeta,
  {$ENDIF}
  {$IFDEF PGSQL_SUPPORT}
  FireDAC.Phys.PG,
  FireDAC.Phys.PGWrapper,
  {$ENDIF}
  {$IFDEF MYSQL_SUPPORT}
  FireDAC.Phys.MySQL,
  FireDAC.Phys.MySQLWrapper,
  {$ENDIF}
  {$IFDEF SQLITE_SUPPORT}
  FireDAC.Phys.SQLite,
  FireDAC.Phys.SQLiteWrapper,
  {$ENDIF}
  FireDAC.Stan.Pool,
  FireDAC.Stan.Def,
  FireDAC.Stan.Option,
  FireDAC.Stan.Param,
  FireDAC.Stan.Intf,
  FireDAC.Phys.Intf,
  FireDAC.Stan.Async,
  FireDAC.DApt.Intf,
  FireDAC.DApt,
  FireDAC.Comp.DataSet,
  EF.Tree,
  EF.DB,
  EF.YAML.Attributes;

type
  ///	<summary>
  ///	  Utility class used to adapt FireDAC's TFDParams to the standard TParams.
  ///	</summary>
  TEFDBFDParams = class(TParams)
  public
    ///	<summary>
    ///	  Sets the Value property of every parameter in ADestination whose name
    ///	  matches the name of a parameter in the current object to that of the
    ///	  current object's parameter.
    ///	</summary>
    procedure AssignValuesTo(const ADestination: TFDParams; AUseBooleanFields : boolean);
  end;

  ///	<summary>
  ///	  Retrieves metadata from a database through FireDAC.
  ///	</summary>
  TEFDBFDInfo = class(TEFDBInfo)
  private
    FConnection: TFDConnection;
    function FDDataTypeToEFDataType(const AFDDataType: TFDDataType;
      const AAttributes: TFDDataAttributes): TEFDataType;
  protected
    /// <summary>Reads the columns of the named index into ColumnNames, each at
    /// the place its COLUMN_POSITION says. Override to work around a driver
    /// that reports index columns in a shape of its own.</summary>
    procedure FetchTableIndexColumns(const ATable: TEFDBTableInfo;
      const AIndexName: string; const ColumnNames: TStrings); virtual;
    /// <summary>Reads the local and referenced columns of the named foreign key
    /// into the two lists, each at the place its COLUMN_POSITION says. The two
    /// lists come out coupled by position. Override to work around a driver
    /// that reports foreign key columns in a shape of its own.</summary>
    procedure FetchTableForeignKeysColumns(const ATable: TEFDBTableInfo;
      const AForeignKeyName: string; const ColumnNames, ReferencedColumnNames: TStrings); virtual;
    procedure BeforeFetchInfo; override;
    procedure FetchTables(const ASchema: TEFDBSchemaInfo); override;
    procedure FetchTableColumns(const ATable: TEFDBTableInfo);
    procedure FetchTableColumnDescriptions(const ATable: TEFDBTableInfo);
    procedure FetchTableForeignKeys(const ATable: TEFDBTableInfo);
    procedure FetchTablePrimaryKey(const ATable: TEFDBTableInfo);
    /// <summary>Reads the columns of the primary key through mkPrimaryKeyFields,
    /// for a driver whose primary key index has no readable columns (SQLite).</summary>
    procedure FetchTablePrimaryKeyFields(const ATable: TEFDBTableInfo; const ColumnNames: TStrings);
  public
    /// <summary>Creates the metadata reader bound to the given FireDAC connection.</summary>
    constructor Create(const AConnection: TFDConnection);
    /// <summary>The FireDAC connection used to read the database metadata.</summary>
    property Connection: TFDConnection read FConnection write FConnection;

    /// <summary>
    ///  Appends to the target lists the column names the open metadata dataset
    ///  reports, each at the place its COLUMN_POSITION says rather than the
    ///  place its row happened to arrive in. ADataSet is read from the current
    ///  record to the end. AReferencedColumnFieldName and ReferencedColumnNames
    ///  are for a foreign key, which has two lists that come out coupled by
    ///  position; pass '' and nil for an index. AWhat names the key in the
    ///  error message.
    ///
    ///  Public because the two Fetch...Columns methods above are meant to be
    ///  overridden, and an override needs this to build its lists the same way.
    ///
    ///  Raises EEFDBError when the positions are not 1..n, each exactly once.
    /// </summary>
    class procedure AddKeyColumnsInPositionOrder(const ADataSet: TDataSet;
      const AColumnFieldName, AReferencedColumnFieldName: string;
      const ColumnNames, ReferencedColumnNames: TStrings; const AWhat: string);
  end;

  /// <summary>Metaclass reference to a TEFDBFDQuery descendant.</summary>
  TEFDBFDQueryClass = class of TEFDBFDQuery;

  ///	<summary>TEFDBConnection implementation over a FireDAC TFDConnection.
  ///	Applies per-driver connection parameters (MSSQL, FB/IB, Oracle, PostgreSQL,
  ///	MySQL) and registers a pooled FDManager connection definition so each query
  ///	can run on its own connection.</summary>
  TEFDBFDConnection = class(TEFDBConnection)
  private
    FConnection: TFDConnection;
    FConnectionString: TStrings;
    FPoolDefName: string;
    function GetDriverId: string;
    function GetIsolation: string;
  public
    /// <summary>
    ///  Name of the FDManager pooled connection definition. CreateDBQuery
    ///  uses this to acquire a fresh TFDConnection from the pool, so that
    ///  each query is isolated and nested rules can iterate datasets without
    ///  the FireDAC MARS-on-shared-connection issue.
    /// </summary>
    property PoolDefName: string read FPoolDefName;
    /// <summary>
    ///  The statement that prepares a freshly opened TFDConnection for this
    ///  database's session: on PostgreSQL "SET search_path TO <Schema>,
    ///  public", empty elsewhere. Run on the shared connection and on every
    ///  private one a query takes from the pool - the search path is session
    ///  state, and a pooled connection only had it if it had once served as a
    ///  shared one.
    /// </summary>
    function GetSessionSetupStatement: string;
  protected
    function GetQueryClass: TEFDBFDQueryClass; virtual;
    function CreateDBEngineType: TEFDBEngineType; override;
    procedure AfterConnectionOpen(Sender: TObject); override;
    procedure InternalOpen; override;
    procedure InternalClose; override;
    function InternalCreateDBInfo: TEFDBInfo; override;
    property Isolation: string read GetIsolation;
  public
    /// <summary>The FireDAC DriverID for this connection (read from the
    /// Connection/DriverID config: e.g. MSSQL, FB, IB, Ora, PG, MySQL).</summary>
    property DriverId: string read GetDriverId;
    /// <summary>Creates the underlying TFDConnection (login prompt disabled) and
    /// the connection-string list.</summary>
    procedure AfterConstruction; override;
    /// <summary>Frees the underlying TFDConnection and the connection-string list.</summary>
    destructor Destroy; override;
  public
    /// <summary>Returns True if the underlying TFDConnection is connected.</summary>
    function IsOpen: Boolean; override;
    /// <summary>Executes the statement via TFDConnection.ExecSQL and returns the
    /// number of affected rows; wraps errors in EEFDBError.</summary>
    function ExecuteImmediate(const AStatement: string): Integer; override;
    /// <summary>Starts a transaction on the underlying TFDConnection.</summary>
    procedure InternalStartTransaction; override;
    /// <summary>Commits the current transaction on the underlying TFDConnection.</summary>
    procedure InternalCommitTransaction; override;
    /// <summary>Rolls back the current transaction on the underlying TFDConnection.</summary>
    procedure InternalRollbackTransaction; override;
    /// <summary>Returns True if the underlying TFDConnection is in a transaction.</summary>
    function IsInTransaction: Boolean; override;
    /// <summary>Auto-inc value retrieval is not currently supported; always returns 0.</summary>
    function GetLastAutoincValue(const ATableName: string = ''): Int64; override;
    /// <summary>Creates a TEFDBFDCommand linked to this connection.</summary>
    function CreateDBCommand: TEFDBCommand; override;
    /// <summary>Creates a query (of GetQueryClass) linked to this connection.</summary>
    function CreateDBQuery: TEFDBQuery; override;
    /// <summary>Returns the underlying FireDAC TFDConnection object.</summary>
    function GetConnection: TObject; override;
  end;

  ///	<summary>TEFDBCommand implementation wrapping a FireDAC TFDQuery, used to
  ///	execute statements that do not return a dataset.</summary>
  TEFDBFDCommand = class(TEFDBCommand)
  private
    FCommand: TFDQuery;
    FParams: TEFDBFDParams;
    FCommandText: string;
    // Copies the values in FParams to FCommand.Parameters.
    procedure UpdateInternalCommandParams;
    // Updates FCommand's command, if necessary, and prepares the command.
    procedure UpdateInternalCommandCommandText;
  protected
    procedure ConnectionChanged; override;
    function GetCommandText: string; override;
    procedure SetCommandText(const AValue: string); override;
    function GetPrepared: Boolean; override;
    procedure SetPrepared(const AValue: Boolean); override;
    function GetParams: TParams; override;
    procedure SetParams(const AValue: TParams); override;
  public
    /// <summary>Creates the internal TFDQuery and parameter list.</summary>
    procedure AfterConstruction; override;
    /// <summary>Frees the internal TFDQuery and parameter list.</summary>
    destructor Destroy; override;
  public
    /// <summary>Executes the command and returns the number of affected rows;
    /// wraps errors in EEFDBError.</summary>
    function Execute: Integer; override;
  end;

  ///	<summary>TEFDBQuery implementation wrapping a FireDAC TFDQuery. Outside a
  ///	transaction it acquires a private pooled TFDConnection so concurrent
  ///	queries stay isolated; inside a transaction it shares the parent
  ///	connection.</summary>
  TEFDBFDQuery = class(TEFDBQuery)
  private
    FQuery: TFDQuery;
    /// <summary>
    ///  Per-query private TFDConnection acquired from the FDManager pool.
    ///  Owned by this query — keeps each TFDQuery isolated from other
    ///  queries that may run concurrently on the application's shared
    ///  TKConfig.Database connection (rule cascades, joined SELECTs, etc.).
    ///  Nil when the parent connection is in a transaction: in that case
    ///  the query reuses the shared TFDConnection so it stays inside the
    ///  transaction.
    /// </summary>
    FOwnedConnection: TFDConnection;
    /// <summary>
    ///  The parent's session setup statement (see
    ///  TEFDBFDConnection.GetSessionSetupStatement), copied when the private
    ///  connection is created: the query may outlive the parent wrapper, so the
    ///  handler must not reach back to it.
    /// </summary>
    FSessionSetupStatement: string;
    FParams: TEFDBFDParams;
    FCommandText: string;
    /// <summary>Runs FSessionSetupStatement on the private connection each time
    /// it is (re)acquired from the pool.</summary>
    procedure OwnedConnectionAfterConnect(Sender: TObject);
    /// <summary>
    ///  Picks the TFDConnection this query must run on - the parent's shared
    ///  one, or a private one from the pool. Called both when the connection is
    ///  assigned and before each execution: deciding only at assignment time
    ///  meant a query created before StartTransaction kept a private connection
    ///  and executed OUTSIDE the transaction that was opened afterwards.
    /// </summary>
    procedure EnsureQueryConnection;
    // Copies the values in FParams to FQuery.Parameters.
    procedure UpdateInternalQueryParams;
    // Updates FQuery's command, if necessary, and prepares the query.
    procedure UpdateInternalQueryCommandText;
  protected
    procedure ConnectionChanged; override;

    function GetCommandText: string; override;
    procedure SetCommandText(const AValue: string); override;
    function GetPrepared: Boolean; override;
    procedure SetPrepared(const AValue: Boolean); override;
    function GetParams: TParams; override;
    procedure SetParams(const AValue: TParams); override;
    function GetDataSet: TDataSet; override;
    function GetMasterSource: TDataSource; override;
    procedure SetMasterSource(const AValue: TDataSource); override;
  public
    /// <summary>Creates the internal TFDQuery and parameter list.</summary>
    procedure AfterConstruction; override;
    /// <summary>Frees the internal TFDQuery, the owned connection and the
    /// parameter list.</summary>
    destructor Destroy; override;
  public
    ///	<summary>Execute and Open are synonims in this class. Execute always
    ///	returns 0.</summary>
    function Execute: Integer; override;
    /// <summary>Opens the underlying TFDQuery, expanding macros and binding
    /// parameters; wraps errors in EEFDBError.</summary>
    procedure Open; override;
    /// <summary>Closes the underlying TFDQuery.</summary>
    procedure Close; override;
    /// <summary>Returns True if the underlying TFDQuery is active.</summary>
    function IsOpen: Boolean; override;
  end;

  {$RTTI EXPLICIT PROPERTIES([vcPublic])}
  /// <summary>
  ///  FireDAC connection parameters.
  ///  YAML path: DatabaseRouter/DatabaseName/Connection
  /// </summary>
  TEFDBFDConnectionConfig = class(TEFNode)
  private
    function GetDriverID: string;
    function GetServer: string;
    function GetApplicationName: string;
    function GetDatabase: string;
    function GetOSAuthent: string;
    function GetIsolation: string;
    function GetUser_Name: string;
    function GetPassword: string;
    function GetCharacterSet: string;
    function GetProtocol: string;
  public
    [YamlNode('DriverID', 'FireDAC driver identifier (e.g. MSSQL, FB, PG)')]
    property DriverID: string read GetDriverID;

    [YamlNode('Server', 'Database server host name or address')]
    property Server: string read GetServer;

    [YamlNode('ApplicationName', 'Application name reported to the server')]
    property ApplicationName: string read GetApplicationName;

    [YamlNode('Database', 'Database name or path')]
    property Database: string read GetDatabase;

    [YamlNode('OSAuthent', 'OS-level authentication (Yes/No)')]
    property OSAuthent: string read GetOSAuthent;

    [YamlNode('Isolation', 'Transaction isolation level')]
    property Isolation: string read GetIsolation;

    [YamlNode('User_Name', 'Database user name')]
    property User_Name: string read GetUser_Name;

    [YamlNode('Password', 'Database password')]
    property Password: string read GetPassword;

    [YamlNode('CharacterSet', 'Connection character set')]
    property CharacterSet: string read GetCharacterSet;

    [YamlNode('Protocol', 'Network protocol')]
    property Protocol: string read GetProtocol;
  end;

  {$RTTI EXPLICIT PROPERTIES([vcPublic])}
  ///	<summary>Data access adapter that creates FireDAC-based connections.
  ///	Registered in the adapter registry under the id 'FD'.</summary>
  TEFDBFDAdapter = class(TEFDBAdapter)
  private
    function GetConnectionConfig: TEFDBFDConnectionConfig;
  protected
    function InternalCreateDBConnection: TEFDBConnection; override;
    class function InternalGetClassId: string; override;
  public
    [YamlSubNode('Connection', TEFDBFDConnectionConfig, 'FireDAC connection parameters')]
    property ConnectionConfig: TEFDBFDConnectionConfig read GetConnectionConfig;
  end;


  /// <summary>Returns True if the given FireDAC DriverID binds boolean values as
  /// native boolean parameters (True for MSSQL and PG), False when they must be
  /// converted to integers (FB, IB, Ora).</summary>
  function GetUseBooleanFields(ADriverID: string) : boolean;


implementation

uses
  System.SysUtils,
  System.StrUtils,
  System.TypInfo,
  System.SyncObjs,
  {$IFNDEF MSWINDOWS}
  FireDAC.UI.Intf,
  {$ENDIF}
  EF.StrUtils,
  EF.Localization,
  EF.Types;

var
  // Guards the process-wide FDManager connection definitions. See InternalOpen.
  _PoolDefLock: TCriticalSection;

const
  // FireDAC driver definition for the Firebird client of the Home.
  HOME_FB_DRIVER_ID = 'KittoFB_Home';

{$IFDEF MSWINDOWS}
function IsModuleOfThisPlatform(const AFileName: string): Boolean;
const
  MACHINE = {$IFDEF WIN64}$8664{$ELSE}$014C{$ENDIF};
var
  LStream: TFileStream;
  LOffset: Integer;
  LMachine: Word;
begin
  Result := False;
  if not FileExists(AFileName) then
    Exit;
  LStream := TFileStream.Create(AFileName, fmOpenRead or fmShareDenyNone);
  try
    // PE header: its offset is at $3C, the machine follows the signature.
    LStream.Position := $3C;
    if LStream.Read(LOffset, SizeOf(LOffset)) <> SizeOf(LOffset) then
      Exit;
    LStream.Position := LOffset + 4;
    Result := (LStream.Read(LMachine, SizeOf(LMachine)) = SizeOf(LMachine)) and
      (LMachine = MACHINE);
  finally
    LStream.Free;
  end;
end;
{$ENDIF}

/// <summary>
///  The FireDAC driver for a Firebird connection: the Firebird client in the
///  folder of the module (the Home), when there is one of the platform of the
///  module, else the standard FB driver. FireDAC would search fbclient.dll by
///  name, from the folder of the host process, which under Apache is not the
///  Home. Called under _PoolDefLock.
/// </summary>
function GetFirebirdDriverId: string;
{$IFDEF MSWINDOWS}
var
  LVendorLib: string;
  LDef: IFDStanDefinition;
{$ENDIF}
begin
  Result := 'FB';
  {$IFDEF MSWINDOWS}
  LVendorLib := ExtractFilePath(GetModuleName(HInstance)) + 'fbclient.dll';
  if not IsModuleOfThisPlatform(LVendorLib) then
    Exit;
  if FDManager.DriverDefs.FindDefinition(HOME_FB_DRIVER_ID) = nil then
  begin
    LDef := FDManager.DriverDefs.Add;
    LDef.Name := HOME_FB_DRIVER_ID;
    LDef.Params.Values['BaseDriverID'] := 'FB';
    LDef.Params.Values['VendorLib'] := LVendorLib;
  end;
  Result := HOME_FB_DRIVER_ID;
  {$ENDIF}
end;

function GetUseBooleanFields(ADriverID: string) : boolean;
begin
  Result := False;

  if SameText(ADriverID, 'MSSQL') then
  begin
    Result := True;
  end
  else if SameText(ADriverID, 'FB') or
          SameText(ADriverID, 'IB') then
  begin
    Result := False;
  end
  else if SameText(ADriverID, 'Ora') then
    Result := False
  else if SameText(ADriverID, 'PG') then
    Result := True;
end;

{ TEFDBFDParams }

procedure TEFDBFDParams.AssignValuesTo(const ADestination: TFDParams;
  AUseBooleanFields : boolean);
var
  LParamIndex: Integer;
  LDestinationParameter: TFDParam;
  LSourceParam: TParam;

function ConvertBlobData(const Bytes: TBytes): RawByteString;
  begin
    SetLength(Result, Length(Bytes));
    if length(Result) > 0 then
      Move(Bytes[0], Result[1], Length(Bytes))
  end;

begin
  // Causes for errors such as "parameter incomplete or undefined" are
  // column name and type mismatches.
  for LParamIndex := 0 to Count - 1 do
  begin

    LSourceParam := Items[LParamIndex];
    LDestinationParameter := ADestination.FindParam(LSourceParam.Name);
    if Assigned(LDestinationParameter) then
    begin
      // NULL is settled here, before the case: only the ftDateTime, ftDate and
      // ftUnknown branches below used to check IsNull, so every other type read
      // the value anyway and got the default a null TParam returns - writing 0
      // for a Currency the user left empty, '' for a nullable string (and ''
      // is not NULL: IS NULL filters and required-field checks stop working),
      // an empty blob for a cleared attachment. Same shape as the ODAC adapter.
      if LSourceParam.IsNull then
      begin
        // Keep a concrete type so a typed NULL is bound. ftUnknown is typical of
        // detail queries with an empty master.
        if LSourceParam.DataType = ftUnknown then
          LDestinationParameter.DataType := ftString
        else
          LDestinationParameter.DataType := LSourceParam.DataType;
        LDestinationParameter.Clear;
        LDestinationParameter.Bound := True;
        Continue;
      end;

      case LSourceParam.DataType of
        ftBoolean:
          if AUseBooleanFields then
          LDestinationParameter.Assign(LSourceParam) else
          LDestinationParameter.AsInteger := ord(LSourceParam.AsBoolean);
        ftBlob:
          LDestinationParameter.AsBlob := ConvertBlobData(LSourceParam.AsBlob);
        ftDateTime:
          begin
            LDestinationParameter.DataType := ftTimeStamp;
            if not LSourceParam.IsNull then
              LDestinationParameter.Value := LSourceParam.AsDateTime;
          end;
        ftDate:
          begin
            // Promote ftDate to ftTimeStamp so that a Date value (time = 00:00)
            // binds as datetime. Required by SQL Server ODBC Driver 18, which
            // rejects implicit date → datetime conversion on parameter binding.
            // Harmless on other engines: date columns truncate the time part.
            LDestinationParameter.DataType := ftTimeStamp;
            if not LSourceParam.IsNull then
              LDestinationParameter.Value := LSourceParam.AsDateTime;
          end;
        ftCurrency:
          begin
            LDestinationParameter.DataType := ftBCD;
            LDestinationParameter.Value := LSourceParam.AsCurrency;
          end;
        ftString:
          begin
            LDestinationParameter.DataType := ftWideString;
            LDestinationParameter.Value := LSourceParam.AsWideString;
          end;
        ftUnknown:
          begin
            // Untyped param (DirectExecute: FireDAC cannot infer the type and
            // would reject it as "data type is unknown").
            if LSourceParam.IsNull then
            begin
              // Truly unassigned (e.g. optional SQL columns left unset): bind
              // NULL with a benign type — a NULL binds regardless of the
              // declared type for a nullable column.
              LDestinationParameter.DataType := ftWideString;
              LDestinationParameter.Clear;
              LDestinationParameter.Bound := True;
            end
            else
              // Has a value but no explicit type (e.g. set via AsString on a
              // freshly parsed param): bind it as a (wide) string so the value
              // is NOT lost. Must not be cleared to NULL.
              LDestinationParameter.AsWideString := LSourceParam.AsString;
          end;
        else
          LDestinationParameter.Assign(Items[LParamIndex]);
      end;
    end;
  end;
end;

{ TEFDBFDConnection }

procedure TEFDBFDConnection.AfterConstruction;
begin
  inherited;
  FConnection := TFDConnection.Create(nil);
  FConnection.LoginPrompt := False;
  FConnection.AfterConnect := AfterConnectionOpen;
  FConnectionString := TStringList.Create;
end;

function TEFDBFDConnection.GetSessionSetupStatement: string;
begin
  if SameText(GetDriverId, 'PG') then
    Result := Format('SET search_path TO %s, public',
      [Config.GetString('Connection/Schema', 'public')])
  else
    Result := '';
end;

procedure TEFDBFDConnection.AfterConnectionOpen(Sender: TObject);
var
  LStatement: string;
begin
  inherited;
  LStatement := GetSessionSetupStatement;
  if LStatement <> '' then
    FConnection.ExecSQL(LStatement);
end;

procedure TEFDBFDConnection.InternalOpen;
var
  LDriverId: string;
  LIsolation: Integer;
  LServer, LPort, LProtocol: string;
  LDefName: string;
  LPoolMaxItems: Integer;
  LPoolParams: TStrings;
begin
  inherited;
  FConnection.Params.Clear;
  LDriverId := DriverId;
  //Common FireDAC parameters
  FConnection.Params.Values['DriverID'] := LDriverId;
  //Isolation Level
  LIsolation := GetEnumValue(TypeInfo(TFDTxIsolation),'xi'+Isolation);
  FConnection.TxOptions.Isolation := TFDTxIsolation(LIsolation);

  if SameText(LDriverID, 'MSSQL') then
  begin
    // Use Specific parameters for MS-SQL
    LPort := Config.GetString('Connection/Port');
    LServer := Config.GetExpandedString('Connection/Server');
    if LPort <> '' then
      FConnection.Params.Values['Server'] := LServer+', '+LPort
    else
      FConnection.Params.Values['Server'] := LServer;
    FConnection.Params.Values['User_Name'] := Config.GetExpandedString('Connection/User_Name');
    FConnection.Params.Values['Password'] := Config.GetExpandedString('Connection/Password');
    FConnection.Params.Values['Network'] := Config.GetExpandedString('Connection/Network');
    FConnection.Params.Values['Address'] := Config.GetExpandedString('Connection/Address');
    FConnection.Params.Values['Language'] := Config.GetExpandedString('Connection/Language');
    FConnection.Params.Values['ApplicationName'] := Config.GetExpandedString('Connection/ApplicationName');
    FConnection.Params.Values['Database'] := Config.GetExpandedString('Connection/Database');
    FConnection.Params.Values['OSAuthent'] := Config.GetString('Connection/OSAuthent', 'No');
    FConnection.Params.Values['MARS'] := 'Yes';
    FConnection.Params.Values['ODBCAdvanced'] :=
      Config.GetString('Connection/ODBCAdvanced', 'TrustServerCertificate=no');
    FConnection.Params.Values['MetaDefSchema'] := Config.GetString('Connection/MetaDefSchema', 'dbo');
  end
  else if SameText(LDriverID, 'FB') or SameText(LDriverID, 'IB') then
  begin
    LProtocol := Config.GetExpandedString('Connection/Protocol');
    // Use Specific parameters for Firebird
    FConnection.Params.Values['Database'] := Config.GetExpandedString('Connection/Database');
    FConnection.Params.Values['OSAuthent'] := Config.GetString('Connection/OSAuthent', 'No');
    FConnection.Params.Values['User_Name'] := Config.GetExpandedString('Connection/User_Name');
    FConnection.Params.Values['Password'] := Config.GetExpandedString('Connection/Password');
    FConnection.Params.Values['CharacterSet'] := Config.GetExpandedString('Connection/CharacterSet');
    FConnection.Params.Values['Protocol'] := LProtocol;
    if not SameText(LProtocol, 'Local') then
      FConnection.Params.Values['Port'] := Config.GetString('Connection/Port', '3050');
    FConnection.Params.Values['Server'] := Config.GetExpandedString('Connection/Server');
    FConnection.Params.Values['SQLDialect'] := Config.GetExpandedString('Connection/SQLDialect');
    FConnection.Params.Values['RoleName'] := Config.GetExpandedString('Connection/RoleName');
    if SameText(LDriverID, 'FB') then
    begin
      _PoolDefLock.Enter;
      try
        LDriverId := GetFirebirdDriverId;
      finally
        _PoolDefLock.Leave;
      end;
      FConnection.Params.Values['DriverID'] := LDriverId;
    end;
  end
  else if SameText(LDriverID, 'Ora') then
  begin
    // Use Specific parameters for Oracle
    FConnection.Params.Values['Database'] := Config.GetExpandedString('Connection/Database');
    FConnection.Params.Values['OSAuthent'] := Config.GetString('Connection/OSAuthent', 'No');
    FConnection.Params.Values['User_Name'] := Config.GetExpandedString('Connection/User_Name');
    FConnection.Params.Values['Password'] := Config.GetExpandedString('Connection/Password');
    FConnection.Params.Values['AuthMode'] := Config.GetExpandedString('Connection/AuthMode', 'Normal');
    FConnection.Params.Values['CharacterSet'] := Config.GetExpandedString('Connection/CharacterSet');
    FConnection.Params.Values['BooleanFormat'] := Config.GetExpandedString('Connection/BooleanFormat', 'Integer');
    FConnection.Params.Values['ApplicationName'] := Config.GetExpandedString('Connection/ApplicationName');
    FConnection.Params.Values['MetaDefSchema'] := Config.GetExpandedString('Connection/MetaDefSchema');
  end
  else if SameText(LDriverID, 'PG') then
  begin
    // PostgreSQL-specific parameters
    FConnection.Params.Values['Server'] := Config.GetExpandedString('Connection/Server', 'localhost');
    FConnection.Params.Values['Port'] := Config.GetString('Connection/Port', '5432');
    FConnection.Params.Values['Database'] := Config.GetExpandedString('Connection/Database');
    FConnection.Params.Values['OSAuthent'] := Config.GetString('Connection/OSAuthent', 'No');
    FConnection.Params.Values['User_Name'] := Config.GetExpandedString('Connection/User_Name');
    FConnection.Params.Values['Password'] := Config.GetExpandedString('Connection/Password');
    FConnection.Params.Values['CharacterSet'] := Config.GetString('Connection/CharacterSet', 'UTF8');
    FConnection.Params.Values['ApplicationName'] := Config.GetExpandedString('Connection/ApplicationName');
    FConnection.Params.Values['MetaDefSchema'] := Config.GetString('Connection/Schema', 'public');
  end;

  //Those parameters speed-up reading
  FConnection.ResourceOptions.DirectExecute := True;
  //Esclude use of Macros for SQL-Statements
  FConnection.ResourceOptions.MacroCreate := False;
  FConnection.ResourceOptions.MacroExpand := False;
  FConnection.FetchOptions.Mode := fmAll;

  //Register a pooled FDManager connection definition so each CreateDBQuery
  //can acquire its own TFDConnection from the pool — isolating queries from
  //each other and bypassing the FireDAC MARS-on-shared-connection issue.
  //POOL_MaximumItems defaults to 100 (overridable via Config.yaml).
  // The pool is identified by the name this database has in the configuration:
  // unique by construction, and the same name the rest of the framework refers
  // it by. Naming it after driver and parameters described the connection by
  // approximation instead - two entries can differ by user or schema alone, and
  // the second one would have found the first one's definition already there,
  // reused it credentials included, and worked on the wrong data in silence.
  if DatabaseName <> '' then
    LDefName := 'KittoPool_' + DatabaseName
  else
    // Connection built outside a configuration (tools, tests): keep the former
    // scheme rather than have all of them share a single pool.
    LDefName := 'KittoPool_' + LDriverId + '_' +
      FConnection.Params.Values['Database'];
  FPoolDefName := LDefName;
  // FDManager is global to the process, and this is a check-then-act on it: two
  // threads opening their first connection would both find nothing and both try
  // to add the definition.
  _PoolDefLock.Enter;
  try
    if FDManager.ConnectionDefs.FindConnectionDef(LDefName) = nil then
    begin
      LPoolMaxItems := Config.GetInteger('Connection/POOL_MaximumItems', 100);
      LPoolParams := TStringList.Create;
      try
        LPoolParams.Assign(FConnection.Params);
        LPoolParams.Values['Pooled'] := 'True';
        LPoolParams.Values['POOL_MaximumItems'] := IntToStr(LPoolMaxItems);
        FDManager.AddConnectionDef(LDefName, LDriverId, LPoolParams);
      finally
        LPoolParams.Free;
      end;
    end;
  finally
    _PoolDefLock.Leave;
  end;
  FConnection.ConnectionDefName := LDefName;

  FConnection.Open;
end;

procedure TEFDBFDConnection.InternalClose;
begin
  if FConnection.Connected then
    FConnection.Close;
end;

function TEFDBFDConnection.InternalCreateDBInfo: TEFDBInfo;
begin
  Result := TEFDBFDInfo.Create(FConnection);
end;

procedure TEFDBFDConnection.InternalStartTransaction;
begin
  FConnection.StartTransaction;
end;

procedure TEFDBFDConnection.InternalCommitTransaction;
begin
  FConnection.Commit;
end;

procedure TEFDBFDConnection.InternalRollbackTransaction;
begin
  FConnection.Rollback;
end;

function TEFDBFDConnection.CreateDBCommand: TEFDBCommand;
begin
  Result := TEFDBFDCommand.Create;
  try
    // Open first, then hand the connection over: a component binds itself to
    // this connection the moment it is given one, and it has to find it ready.
    // Open is idempotent, so this costs nothing when it is already open.
    Open;
    Result.Connection := Self;
  except
    FreeAndNil(Result);
    raise;
  end;
end;

function TEFDBFDConnection.CreateDBEngineType: TEFDBEngineType;
var
  LDriverId: string;
begin
  LDriverId := DriverId;
  if SameText(LDriverId, 'MSSQL') then
    Result := TEFSQLServerDBEngineType.Create
  else if SameText(LDriverId, 'FB') or SameText(LDriverId, 'IB') then
    Result := TEFFirebirdDBEngineType.Create
  else if SameText(LDriverId, 'PG') then
    Result := TEFPostgreSQLDBEngineType.Create
  else if SameText(LDriverId, 'Ora') then
    Result := TEFOracleDBEngineType.Create
  else if SameText(LDriverId, 'MySQL') then
    Result := TEFMySQLDBEngineType.Create
  else
    Result := inherited CreateDBEngineType;
end;

function TEFDBFDConnection.CreateDBQuery: TEFDBQuery;
begin
  Result := GetQueryClass.Create;
  try
    // Open before assigning, and not the other way round: EnsureQueryConnection
    // runs as soon as the query is given this connection, and it reads
    // PoolDefName to decide whether to take a private TFDConnection out of the
    // pool or to share this wrapper's one. PoolDefName is set by InternalOpen,
    // so with the assignment first every query built on a closed connection --
    // that is, the first query of every connection -- was bound to the shared
    // TFDConnection. TEFDBFDQuery.Open decides again and repaired it before
    // anything executed, but a query should not depend on that repair to stay
    // off a connection the rest of this class works to keep it off.
    Open;
    Result.Connection := Self;
  except
    FreeAndNil(Result);
    raise;
  end;
end;

destructor TEFDBFDConnection.Destroy;
begin
  FreeAndNil(FConnection);
  FreeAndNIl(FConnectionString);
  inherited;
end;

function TEFDBFDConnection.IsInTransaction: Boolean;
begin
  Result := FConnection.InTransaction; 
end;

function TEFDBFDConnection.ExecuteImmediate(const AStatement: string): Integer;
begin
  Assert(Assigned(FConnection), 'Assigned(FConnection)');

  if AStatement = '' then
    raise EEFError.Create(_('Unspecified Statement text.'));
  try
    Result := FConnection.ExecSQL(AStatement);
  except
    on E: Exception do
      raise EEFDBError.CreateForQuery(E.Message, AStatement);
  end;
end;

function TEFDBFDConnection.GetQueryClass: TEFDBFDQueryClass;
begin
  Result := TEFDBFDQuery;
end;

function TEFDBFDConnection.GetConnection: TObject;
begin
  Result := FConnection;
end;

function TEFDBFDConnection.GetDriverId: string;
begin
  Result := Config.GetExpandedString('Connection/DriverID');
end;

function TEFDBFDConnection.GetIsolation: string;
begin
  Result := Config.GetExpandedString('Connection/Isolation','ReadCommitted');
end;

function TEFDBFDConnection.GetLastAutoincValue(
  const ATableName: string = ''): Int64;
begin
  // Auto-inc fields currently not supported in FireDac.
  Result := 0;
end;

function TEFDBFDConnection.IsOpen: Boolean;
begin
  if FConnection = nil then
    Result := False
  else
    Result := FConnection.Connected;
end;

{ TEFDBFDCommand }

procedure TEFDBFDCommand.AfterConstruction;
begin
  inherited;
  FCommand := TFDQuery.Create(nil);
  FParams := TEFDBFDParams.Create(nil);
end;

destructor TEFDBFDCommand.Destroy;
begin
  FreeAndNil(FCommand);
  FreeAndNil(FParams);
  inherited;
end;

function TEFDBFDCommand.Execute: Integer;
begin
  UpdateInternalCommandCommandText;
  try
    Connection.DBEngineType.BeforeExecute(FCommandText, FParams);
    UpdateInternalCommandParams;
    inherited;
    FCommand.Execute;
    Result := FCommand.RowsAffected;
  except
    on E: Exception do
      raise EEFDBError.CreateForQuery(E.Message, FCommandText);
  end;
end;

function TEFDBFDCommand.GetCommandText: string;
begin
  Result := FCommandText;
end;

function TEFDBFDCommand.GetParams: TParams;
begin
  Result := FParams;
end;

function TEFDBFDCommand.GetPrepared: Boolean;
begin
  Result := FCommand.Prepared;
end;

procedure TEFDBFDCommand.SetCommandText(const AValue: string);
var
  LThrowaway: string;
begin
  FCommandText := AValue;
  LThrowaway := FCommandText;
  UniqueString(LThrowaway);
  // Note: ParseSQL incorrectly behaves as if its first parameter was passed
  // by reference and modifies it. So we must pass a disposable string to it.
  FParams.ParseSQL(LThrowaway, True);
end;

procedure TEFDBFDCommand.SetParams(const AValue: TParams);
begin
  FParams.Assign(AValue);
end;

procedure TEFDBFDCommand.SetPrepared(const AValue: Boolean);
begin
  FCommand.Prepared := AValue;
end;

procedure TEFDBFDCommand.ConnectionChanged;
begin
  inherited;
  FCommand.Connection := (Connection.AsObject as TEFDBFDConnection).FConnection;
end;

procedure TEFDBFDCommand.UpdateInternalCommandCommandText;
begin
  if FCommand.SQL.Text <> FCommandText then
    FCommand.SQL.Text := ExpandCommandText(FCommandText);
end;

procedure TEFDBFDCommand.UpdateInternalCommandParams;
var
  LUseBooleanFields: boolean;
begin
  LUseBooleanFields := GetUseBooleanFields(TEFDBFDConnection(Connection).DriverID);

  FParams.AssignValuesTo(FCommand.Params, LUseBooleanFields);
end;

{ TEFDBFDQuery }

procedure TEFDBFDQuery.AfterConstruction;
begin
  inherited;
  FQuery := TFDQuery.Create(nil);
  FParams := TEFDBFDParams.Create(nil);
end;

destructor TEFDBFDQuery.Destroy;
begin
  FreeAndNil(FQuery);
  FreeAndNil(FOwnedConnection);
  FreeAndNil(FParams);
  inherited;
end;

procedure TEFDBFDQuery.ConnectionChanged;
begin
  inherited;
  EnsureQueryConnection;
end;

procedure TEFDBFDQuery.EnsureQueryConnection;
var
  LParent: TEFDBFDConnection;
begin
  if not Assigned(Connection) then
    Exit;
  LParent := Connection.AsObject as TEFDBFDConnection;
  // If the parent wrapper is currently in a transaction, share its
  // TFDConnection so the query participates in the transaction. Otherwise
  // acquire a private TFDConnection from the FDManager pool — isolating
  // this query from any sibling queries on the parent. The Microsoft ODBC
  // Driver 17/18 for SQL Server invalidates the outer dataset's Fields
  // list when a sibling TFDQuery opens on the same TFDConnection (the
  // legacy SQL Server Native Client 11.0 did not), so we never share a
  // TFDConnection across queries outside an active transaction.
  if LParent.FConnection.InTransaction or (LParent.PoolDefName = '') then
  begin
    FreeAndNil(FOwnedConnection);
    FQuery.Connection := LParent.FConnection;
  end
  else
  begin
    if not Assigned(FOwnedConnection) then
    begin
      FOwnedConnection := TFDConnection.Create(nil);
      FOwnedConnection.LoginPrompt := False;
      FOwnedConnection.ConnectionDefName := LParent.PoolDefName;
      FOwnedConnection.FetchOptions.Mode := LParent.FConnection.FetchOptions.Mode;
      FOwnedConnection.ResourceOptions.DirectExecute := LParent.FConnection.ResourceOptions.DirectExecute;
      FOwnedConnection.ResourceOptions.MacroCreate := False;
      FOwnedConnection.ResourceOptions.MacroExpand := False;
      // Same session state as the shared connection (the PostgreSQL search
      // path): without it the query resolved unqualified names against
      // whatever schema the pooled connection happened to have.
      FSessionSetupStatement := LParent.GetSessionSetupStatement;
      if FSessionSetupStatement <> '' then
        FOwnedConnection.AfterConnect := OwnedConnectionAfterConnect;
    end;
    FQuery.Connection := FOwnedConnection;
  end;
end;

procedure TEFDBFDQuery.OwnedConnectionAfterConnect(Sender: TObject);
begin
  if Assigned(FOwnedConnection) and (FSessionSetupStatement <> '') then
    FOwnedConnection.ExecSQL(FSessionSetupStatement);
end;

function TEFDBFDQuery.Execute: Integer;
begin
  inherited;
  Open;
  Result := 0;
end;

procedure TEFDBFDQuery.Open;
begin
  try
    // Re-decide here, not only when the connection was assigned: a transaction
    // may have been opened in the meantime, and the query has to join it.
    EnsureQueryConnection;
    UpdateInternalQueryCommandText;
    Connection.DBEngineType.BeforeExecute(FCommandText, FParams);
    UpdateInternalQueryParams;
    InternalBeforeExecute;
    FQuery.Open;
  except
    on E: Exception do
      raise EEFDBError.CreateForQuery(E.Message, FCommandText);
  end;
end;

procedure TEFDBFDQuery.Close;
begin
  FQuery.Close;
end;

function TEFDBFDQuery.GetCommandText: string;
begin
  Result := FCommandText;
end;

function TEFDBFDQuery.GetDataSet: TDataSet;
begin
  Result := FQuery;
end;

function TEFDBFDQuery.GetMasterSource: TDataSource;
begin
  Result := FQuery.DataSource;
end;

function TEFDBFDQuery.GetParams: TParams;
begin
  Result := FParams;
end;

function TEFDBFDQuery.GetPrepared: Boolean;
begin
  Result := FQuery.Prepared;
end;

function TEFDBFDQuery.IsOpen: Boolean;
begin
  Result := FQuery.Active;
end;

procedure TEFDBFDQuery.SetCommandText(const AValue: string);
var
  LThrowaway: string;
begin
  FCommandText := AValue;
  LThrowaway := FCommandText;
  UniqueString(LThrowaway);
  // Note: ParseSQL incorrectly behaves as if its first parameter was passed
  // by reference and modifies it. So we pass a disposable string to it.
  FParams.ParseSQL(LThrowaway, True);
end;

procedure TEFDBFDQuery.SetMasterSource(const AValue: TDataSource);
begin
  FQuery.DataSource := AValue;
end;

procedure TEFDBFDQuery.SetParams(const AValue: TParams);
begin
  FParams.Assign(AValue);
end;

procedure TEFDBFDQuery.SetPrepared(const AValue: Boolean);
begin
  FQuery.Prepared := AValue;
end;

procedure TEFDBFDQuery.UpdateInternalQueryCommandText;
begin
  FQuery.SQL.Text := ExpandCommandText(FCommandText);
end;

procedure TEFDBFDQuery.UpdateInternalQueryParams;
var
  LUseBooleanFields: boolean;
begin
  LUseBooleanFields := GetUseBooleanFields(TEFDBFDConnection(Connection).DriverID);

  FParams.AssignValuesTo(FQuery.Params, LUseBooleanFields);
end;

{ TEFDBFDInfo }

function TEFDBFDInfo.FDDataTypeToEFDataType(const AFDDataType: TFDDataType;
  const AAttributes: TFDDataAttributes): TEFDataType;
var
  LClass: TEFDataTypeClass;
begin
  case AFDDataType of
    dtBoolean: LClass := TEFBooleanDataType;
    dtSByte, dtInt16, dtInt32, dtInt64, dtByte,
    dtUInt16, dtUInt32, dtUInt64: LClass := TEFIntegerDataType;
    dtSingle, dtDouble, dtExtended: LClass := TEFFloatDataType;
    dtCurrency, dtBCD, dtFmtBCD: LClass := TEFDecimalDataType;
    dtDateTime, dtDate, dtDateTimeStamp: LClass := TEFDateDataType;
    dtTime, dtTimeIntervalFull, dtTimeIntervalYM, dtTimeIntervalDS: LClass := TEFTimeDataType;
    // On SQL Server a LOB is not identified by its type: varchar(max),
    // nvarchar(max) and varbinary(max) arrive as dtAnsiString, dtWideString
    // and dtByteString, the same types as sized columns, and only the
    // caBlobData attribute tells them apart -- one this reader already
    // reads for caAllowNull and used to discard, so an nvarchar(max) came
    // back String(2147483647) and a varbinary(max) as text. Columns
    // without the attribute keep their mapping: a binary(16) is not a LOB.
    dtAnsiString, dtWideString:
      if caBlobData in AAttributes then
        LClass := TEFMemoDataType
      else
        LClass := TEFStringDataType;
    dtByteString:
      if caBlobData in AAttributes then
        LClass := TEFBlobDataType
      else
        LClass := TEFStringDataType;
    // Oracle instead signals a LOB by type: CLOB as dtHMemo/dtWideHMemo
    // and BLOB as dtHBlob. Unmapped they fell through to String, which for
    // a CLOB is a model the validator rejects. Measured on Oracle 21c XE.
    dtBlob, dtHBlob: LClass := TEFBlobDataType;
    dtMemo, dtWideMemo, dtXML, dtHMemo, dtWideHMemo:
      LClass := TEFMemoDataType;
  else
    LClass := TEFStringDataType;
  end;
  Result := TEFDataTypeFactory.Instance.GetDataType(LClass);
end;

procedure TEFDBFDInfo.BeforeFetchInfo;
begin
  inherited;
  Assert(Assigned(FConnection), 'Assigned(FConnection)');
end;

procedure TEFDBFDInfo.FetchTables(const ASchema: TEFDBSchemaInfo);
var
  LTableDataSet: TFDMetaInfoQuery;
  LTable: TEFDBTableInfo;
  LTableType: TFDPhysTableKind;
begin
  LTableDataSet := TFDMetaInfoQuery.Create(nil);
  try
    LTableDataSet.Connection := FConnection;
    LTableDataSet.MetaInfoKind := mkTables;
    LTableDataSet.TableKinds := [tkTable, tkView];
    LTableDataSet.Open;
    while not LTableDataSet.Eof do
    begin
      LTableType := TFDPhysTableKind(LTableDataSet.FieldByName('TABLE_TYPE').AsInteger);
      // Views only on request (ViewsAsTables, the "Use views" option of the
      // Model Wizard): the flag was set but never read, and every view became
      // a model whatever the option said.
      if (LTableType = tkTable) or ((LTableType = tkView) and ViewsAsTables) then
      begin
        LTable := TEFDBTableInfo.Create;
        try
          LTable.Name := LTableDataSet.FieldByName('TABLE_NAME').AsString;
          FetchTableColumns(LTable);
          if LTableType = tkTable then
          begin
            FetchTablePrimaryKey(LTable);
            FetchTableForeignKeys(LTable);
          end;
          ASchema.AddTable(LTable);
        except
          FreeAndNil(LTable);
        end;
      end;
      LTableDataSet.Next;
    end;
    LTableDataSet.Close;
  finally
    LTableDataSet.Free;
  end;
end;

constructor TEFDBFDInfo.Create(const AConnection: TFDConnection);
begin
  inherited Create;
  FConnection := AConnection;
end;

procedure TEFDBFDInfo.FetchTableColumns(const ATable: TEFDBTableInfo);
var
  I: Integer;
  LColumnDataSet: TFDMetaInfoQuery;
  LColumn: TEFDBColumnInfo;
  LColumnAttributes : TFDDataAttributes;
  LColumnDataType: TFDDataType;
begin
  LColumnDataSet := TFDMetaInfoQuery.Create(nil);
  try
    LColumnDataSet.Connection := FConnection;
    LColumnDataSet.ObjectName := ATable.Name;
    LColumnDataSet.MetaInfoKind := mkTableFields;
    LColumnDataSet.Open;
    while not LColumnDataSet.Eof do
    begin
      LColumn := TEFDBColumnInfo.Create;
      try
        LColumnDataType := TFDDataType(LColumnDataSet.FieldByName('COLUMN_DATATYPE').AsInteger);
        I := LColumnDataSet.FieldByName('COLUMN_ATTRIBUTES').AsInteger;
        LColumnAttributes := TFDDataAttributes(Pointer(@I)^);
        LColumn.Name := LColumnDataSet.FieldByName('COLUMN_NAME').AsString;
        LColumn.DataType := FDDataTypeToEFDataType(LColumnDataType,
          LColumnAttributes);
        LColumn.Size := LColumnDataSet.FieldByName('COLUMN_LENGTH').AsInteger;
        LColumn.Scale := LColumnDataSet.FieldByName('COLUMN_SCALE').AsInteger;
        if LColumn.Size = 0 then
          LColumn.Size :=  LColumnDataSet.FieldByName('COLUMN_PRECISION').AsInteger;
        LColumn.IsRequired := not (caAllowNull in LColumnAttributes);
        ATable.AddColumn(LColumn);
      except
        FreeAndNil(LColumn);
      end;
      LColumnDataSet.Next;
    end;
  finally
    LColumnDataSet.Free;
  end;
  // FireDAC's mkTableFields does NOT surface the native field comment
  // for any of the supported engines. We fetch them separately with
  // a per-driver SQL query so the values land in
  // TEFDBColumnInfo.Description and propagate to Metadata.DisplayLabel
  // when the model is generated by the KIDEX wizard or by the MCP
  // tool models_create_from_db.
  FetchTableColumnDescriptions(ATable);
end;

procedure TEFDBFDInfo.FetchTableColumnDescriptions(const ATable: TEFDBTableInfo);
var
  LDriverID: string;
  LQuery: TFDQuery;
  LSQL: string;
  LColumnName, LDescription: string;
  LColumn: TEFDBColumnInfo;
begin
  // Get the FireDAC driver short name to dispatch the right query.
  // ActualDriverID returns 'MSSQL', 'PG', 'FB', 'IB', 'MySQL', 'Ora'
  // (Oracle), 'SQLite', etc.: the base driver, also for a driver definition
  // such as the Firebird client of the Home.
  LDriverID := FConnection.ActualDriverID;
  if LDriverID = '' then
    Exit;

  // Build the per-driver SQL. Each statement returns two columns:
  // (column_name, description). When the engine has no native
  // comment storage, or we don't (yet) support it, we exit silently.
  LSQL := '';
  if SameText(LDriverID, 'MSSQL') then
    LSQL :=
      'SELECT c.name AS column_name, ' +
      '       CONVERT(NVARCHAR(MAX), ep.value) AS description ' +
      'FROM sys.columns c ' +
      '  INNER JOIN sys.extended_properties ep ' +
      '    ON ep.major_id = c.object_id ' +
      '   AND ep.minor_id = c.column_id ' +
      '   AND ep.name = ''MS_Description'' ' +
      '   AND ep.class = 1 ' +  // OBJECT_OR_COLUMN class
      'WHERE c.object_id = OBJECT_ID(' + QuotedStr(ATable.Name) + ')'
  else if SameText(LDriverID, 'PG') then
    LSQL :=
      'SELECT a.attname AS column_name, ' +
      '       d.description AS description ' +
      'FROM pg_catalog.pg_attribute a ' +
      '  INNER JOIN pg_catalog.pg_description d ' +
      '    ON d.objoid = a.attrelid AND d.objsubid = a.attnum ' +
      'WHERE a.attrelid = ' + QuotedStr(ATable.Name) + '::regclass ' +
      '  AND a.attnum > 0 AND NOT a.attisdropped'
  else if SameText(LDriverID, 'FB') or SameText(LDriverID, 'IB') then
    // Firebird stores the comment in RDB$DESCRIPTION (a BLOB SUB_TYPE
    // TEXT). FireDAC fetches BLOBs transparently as strings on the
    // dataset side.
    LSQL :=
      'SELECT TRIM(RF.RDB$FIELD_NAME) AS column_name, ' +
      '       RF.RDB$DESCRIPTION AS description ' +
      'FROM RDB$RELATION_FIELDS RF ' +
      'WHERE RF.RDB$RELATION_NAME = ' +
      QuotedStr(UpperCase(ATable.Name)) +
      '  AND RF.RDB$DESCRIPTION IS NOT NULL'
  else if SameText(LDriverID, 'MySQL') then
    LSQL :=
      'SELECT COLUMN_NAME AS column_name, ' +
      '       COLUMN_COMMENT AS description ' +
      'FROM INFORMATION_SCHEMA.COLUMNS ' +
      'WHERE TABLE_SCHEMA = DATABASE() ' +
      '  AND TABLE_NAME = ' + QuotedStr(ATable.Name) +
      '  AND COLUMN_COMMENT <> '''''
  else if SameText(LDriverID, 'Ora') then
    LSQL :=
      'SELECT COLUMN_NAME AS column_name, ' +
      '       COMMENTS AS description ' +
      'FROM USER_COL_COMMENTS ' +
      'WHERE TABLE_NAME = ' + QuotedStr(UpperCase(ATable.Name)) +
      '  AND COMMENTS IS NOT NULL';

  if LSQL = '' then
    Exit;

  LQuery := TFDQuery.Create(nil);
  try
    LQuery.Connection := FConnection;
    LQuery.SQL.Text := LSQL;
    try
      LQuery.Open;
    except
      // A failing comment query must not break model creation. The
      // table may be a view, the catalog may be locked, the DB user
      // may lack metadata permissions -- swallow the error and leave
      // descriptions empty.
      Exit;
    end;
    while not LQuery.Eof do
    begin
      LColumnName := LQuery.FieldByName('column_name').AsString.Trim;
      LDescription := LQuery.FieldByName('description').AsString;
      if (LColumnName <> '') and (LDescription <> '') then
      begin
        LColumn := ATable.FindColumn(LColumnName);
        if Assigned(LColumn) then
          LColumn.Description := LDescription;
      end;
      LQuery.Next;
    end;
  finally
    LQuery.Free;
  end;
end;

// Position is not decoration here: throughout the framework a master's key and
// a detail's reference are coupled to each other by position, so a list built
// in the wrong order silently reads another master's rows. This code used to
// Assert that the driver had already sorted the rows -- comparing
// COLUMN_POSITION against the index the name landed on -- which reported a
// driver's ordering as a programming error in Debug and, with assertions off in
// Release since EF.Defines.inc stopped forcing {$C+}, let the wrong order
// through in silence. A key quietly built out of unusable metadata is worse
// than a view that fails to open, hence the raise rather than a best effort.
class procedure TEFDBFDInfo.AddKeyColumnsInPositionOrder(const ADataSet: TDataSet;
  const AColumnFieldName, AReferencedColumnFieldName: string;
  const ColumnNames, ReferencedColumnNames: TStrings; const AWhat: string);
var
  LPositions: TArray<Integer>;
  LNames, LReferencedNames: TArray<string>;
  LOrdered, LOrderedReferenced: TArray<string>;
  LTaken: TArray<Boolean>;
  LCount, I, LPosition: Integer;
begin
  Assert(Assigned(ADataSet), 'Assigned(ADataSet)');
  Assert(Assigned(ColumnNames), 'Assigned(ColumnNames)');

  LCount := 0;
  while not ADataSet.Eof do
  begin
    SetLength(LPositions, LCount + 1);
    SetLength(LNames, LCount + 1);
    SetLength(LReferencedNames, LCount + 1);
    LPositions[LCount] := ADataSet.FieldByName('COLUMN_POSITION').AsInteger;
    LNames[LCount] := ADataSet.FieldByName(AColumnFieldName).AsString;
    if AReferencedColumnFieldName <> '' then
      LReferencedNames[LCount] := ADataSet.FieldByName(AReferencedColumnFieldName).AsString;
    Inc(LCount);
    ADataSet.Next;
  end;

  SetLength(LOrdered, LCount);
  SetLength(LOrderedReferenced, LCount);
  SetLength(LTaken, LCount);
  for I := 0 to LCount - 1 do
  begin
    LPosition := LPositions[I];
    if (LPosition < 1) or (LPosition > LCount) or LTaken[LPosition - 1] then
      raise EEFDBError.CreateFmt(_('The database driver reports column position ' +
        '%d for %s, which does not fit a key of %d column(s): the positions have ' +
        'to be 1 to %d, each of them once. The key cannot be built from this ' +
        'metadata.'), [LPosition, AWhat, LCount, LCount]);
    LTaken[LPosition - 1] := True;
    LOrdered[LPosition - 1] := LNames[I];
    LOrderedReferenced[LPosition - 1] := LReferencedNames[I];
  end;

  for I := 0 to LCount - 1 do
  begin
    ColumnNames.Add(LOrdered[I]);
    if Assigned(ReferencedColumnNames) then
      ReferencedColumnNames.Add(LOrderedReferenced[I]);
  end;
end;

procedure TEFDBFDInfo.FetchTablePrimaryKey(const ATable: TEFDBTableInfo);
var
  LPrimaryKeyDataSet: TFDMetaInfoQuery;
  LIndexName: string;
begin
  LPrimaryKeyDataSet := TFDMetaInfoQuery.Create(nil);
  try
    LPrimaryKeyDataSet.Connection := FConnection;
    LPrimaryKeyDataSet.ObjectName := ATable.Name;
    LPrimaryKeyDataSet.MetaInfoKind := mkPrimaryKey;
    LPrimaryKeyDataSet.Open;
    // A table has one primary key, so one index: read the first row and stop.
    // The former loop called FetchTableIndexColumns once per row, appending to
    // the same list -- a driver reporting the key twice built a list of twice
    // the columns, which is the state the Assert in there used to catch.
    if not LPrimaryKeyDataSet.Eof then
    begin
      LIndexName := LPrimaryKeyDataSet.FieldByName('INDEX_NAME').AsString;
      ATable.PrimaryKey.Name := LIndexName;
      FetchTableIndexColumns(ATable, LIndexName, ATable.PrimaryKey.ColumnNames);
      // SQLite reports the primary key as an index named PRIMARY, which
      // mkIndexFields does not know (the real index is sqlite_autoindex_*):
      // the columns came back empty and the model lost its key. The
      // mkPrimaryKeyFields query names the columns of the key directly,
      // whatever the driver calls its index.
      if ATable.PrimaryKey.ColumnNames.Count = 0 then
        FetchTablePrimaryKeyFields(ATable, ATable.PrimaryKey.ColumnNames);
    end;
  finally
    LPrimaryKeyDataSet.Free;
  end;
end;

procedure TEFDBFDInfo.FetchTablePrimaryKeyFields(const ATable: TEFDBTableInfo;
  const ColumnNames: TStrings);
var
  LDataSet: TFDMetaInfoQuery;
begin
  LDataSet := TFDMetaInfoQuery.Create(nil);
  try
    LDataSet.Connection := FConnection;
    LDataSet.BaseObjectName := ATable.Name;
    LDataSet.MetaInfoKind := mkPrimaryKeyFields;
    LDataSet.Open;
    AddKeyColumnsInPositionOrder(LDataSet, 'COLUMN_NAME', '', ColumnNames, nil,
      Format('primary key of table %s', [ATable.Name]));
  finally
    LDataSet.Free;
  end;
end;

procedure TEFDBFDInfo.FetchTableIndexColumns(const ATable: TEFDBTableInfo;
  const AIndexName: string; const ColumnNames: TStrings);
var
  LIndexFieldsDataSet: TFDMetaInfoQuery;
begin
  LIndexFieldsDataSet := TFDMetaInfoQuery.Create(nil);
  try
    LIndexFieldsDataSet.Connection := FConnection;
    LIndexFieldsDataSet.BaseObjectName := ATable.Name;
    LIndexFieldsDataSet.ObjectName := AIndexName;
    LIndexFieldsDataSet.MetaInfoKind := mkIndexFields;
    LIndexFieldsDataSet.Open;
    AddKeyColumnsInPositionOrder(LIndexFieldsDataSet, 'COLUMN_NAME', '',
      ColumnNames, nil, Format('index %s of table %s', [AIndexName, ATable.Name]));
  finally
    LIndexFieldsDataSet.Free;
  end;
end;

procedure TEFDBFDInfo.FetchTableForeignKeysColumns(const ATable: TEFDBTableInfo;
  const AForeignKeyName: string; const ColumnNames, ReferencedColumnNames: TStrings);
var
  LFKFieldsDataSet: TFDMetaInfoQuery;
begin
  LFKFieldsDataSet := TFDMetaInfoQuery.Create(nil);
  try
    LFKFieldsDataSet.Connection := FConnection;
    LFKFieldsDataSet.BaseObjectName := ATable.Name;
    LFKFieldsDataSet.ObjectName := AForeignKeyName;
    LFKFieldsDataSet.MetaInfoKind := mkForeignKeyFields;
    LFKFieldsDataSet.Open;
    // One pass fills both lists, so they come out coupled by position: the
    // local column at index I references the foreign column at index I.
    AddKeyColumnsInPositionOrder(LFKFieldsDataSet, 'COLUMN_NAME',
      'PKEY_COLUMN_NAME', ColumnNames, ReferencedColumnNames,
      Format('foreign key %s of table %s', [AForeignKeyName, ATable.Name]));
  finally
    LFKFieldsDataSet.Free;
  end;
end;


procedure TEFDBFDInfo.FetchTableForeignKeys(const ATable: TEFDBTableInfo);
var
  LForeignKeyDataSet: TFDMetaInfoQuery;
  LForeignKey: TEFDBForeignKeyInfo;
  LForeignKeyName: string;
begin
  LForeignKeyDataSet := TFDMetaInfoQuery.Create(nil);
  try
    LForeignKeyDataSet.Connection := FConnection;
    LForeignKeyDataSet.ObjectName := ATable.Name;
    LForeignKeyDataSet.MetaInfoKind := mkForeignKeys;
    LForeignKeyDataSet.Open;
    // No exception handler freeing LForeignKey here. The foreign key belongs to
    // ATable.ForeignKeys -- a TObjectList with OwnsObjects -- from the instant
    // AddForeignKey accepts it, and AddForeignKey is called right after the
    // Create: there is no moment in which the foreign key is ours to free. The
    // handler that used to be here freed it in every case (one just added to
    // the table, one FindForeignKey had returned from a previous round, or an
    // unassigned local when the very first FieldByName raised), leaving a
    // dangling entry in the list. The raise then reached FetchTables, whose own
    // handler frees the table, which freed the same foreign key a second time:
    // an access violation inside that cleanup, reported as a failure to load
    // the model with nothing pointing back to the cause.
    while not LForeignKeyDataSet.Eof do
    begin
      LForeignKeyName := LForeignKeyDataSet.FieldByName('FKEY_NAME').AsString;
      LForeignKey := ATable.FindForeignKey(LForeignKeyName);
      if not Assigned(LForeignKey) then
      begin
        LForeignKey := TEFDBForeignKeyInfo.Create;
        LForeignKey.Name := LForeignKeyName;
        ATable.AddForeignKey(LForeignKey);
      end;
      LForeignKey.ForeignTableName := LForeignKeyDataSet.FieldByName('PKEY_TABLE_NAME').AsString;
      FetchTableForeignKeysColumns(ATable, LForeignKeyName,
        LForeignKey.ColumnNames, LForeignKey.ForeignColumnNames);
      LForeignKeyDataSet.Next;
    end;
  finally
    LForeignKeyDataSet.Free;
  end;
end;

{ TEFDBFDAdapter }

function TEFDBFDAdapter.InternalCreateDBConnection: TEFDBConnection;
begin
  Result := TEFDBFDConnection.Create;
end;

class function TEFDBFDAdapter.InternalGetClassId: string;
begin
  Result := 'FD';
end;

function TEFDBFDAdapter.GetConnectionConfig: TEFDBFDConnectionConfig;
begin
  Result := nil; // RTTI discovery only
end;

{ TEFDBFDConnectionConfig }

function TEFDBFDConnectionConfig.GetDriverID: string;
begin
  Result := GetString('DriverID');
end;

function TEFDBFDConnectionConfig.GetServer: string;
begin
  Result := GetString('Server');
end;

function TEFDBFDConnectionConfig.GetApplicationName: string;
begin
  Result := GetString('ApplicationName');
end;

function TEFDBFDConnectionConfig.GetDatabase: string;
begin
  Result := GetString('Database');
end;

function TEFDBFDConnectionConfig.GetOSAuthent: string;
begin
  Result := GetString('OSAuthent');
end;

function TEFDBFDConnectionConfig.GetIsolation: string;
begin
  Result := GetString('Isolation');
end;

function TEFDBFDConnectionConfig.GetUser_Name: string;
begin
  Result := GetString('User_Name');
end;

function TEFDBFDConnectionConfig.GetPassword: string;
begin
  Result := GetString('Password');
end;

function TEFDBFDConnectionConfig.GetCharacterSet: string;
begin
  Result := GetString('CharacterSet');
end;

function TEFDBFDConnectionConfig.GetProtocol: string;
begin
  Result := GetString('Protocol');
end;

initialization
  // Serializes the check-then-add on FDManager's connection definitions, which
  // are global to the process. Created here, before any connection can be
  // opened, so it never has to be created lazily by whoever gets there first.
  _PoolDefLock := TCriticalSection.Create;
  {$IFNDEF MSWINDOWS}
  // On Windows FireDAC turns silent mode on by itself for console programs
  // (IsConsole), and a KittoX server has no use for wait cursors or dialogs.
  // On POSIX it does not: a query on the main thread (startup, tests) asks for
  // a TFDGUIxWaitCursor nobody registered and fails with "Object factory for
  // class {3E9B315B...} is missing". Worker threads are silent anyway.
  FFDGUIxSilentMode := True;
  {$ENDIF}
  TEFDBAdapterRegistry.Instance.RegisterDBAdapter(TEFDBFDAdapter.GetClassId, TEFDBFDAdapter.Create);

finalization
  TEFDBAdapterRegistry.Instance.UnregisterDBAdapter(TEFDBFDAdapter.GetClassId);
  FreeAndNil(_PoolDefLock);


end.
