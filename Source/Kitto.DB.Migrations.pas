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
///  Numbered SQL migrations: the files <c>NNN_name.sql</c> of a folder,
///  applied in the order of their number to a database of the application,
///  each in a transaction together with its row in the register
///  (<c>KITTO_SCHEMA_VERSION</c>). The statements are split and run by
///  FireDAC's TFDScript, through the connection of the database: no client
///  program is needed, and every engine FireDAC reaches is supported.
///  <para>Configured in <c>Databases/&lt;name&gt;/Migrations</c>; applied at
///  start (<c>AutoApply</c>) or from the command line of the application
///  (<c>-migrate</c>, <c>-migrate-status</c>, <c>-migrate-baseline N</c>).
///  Forward only: there is no way back.</para>
/// </summary>
unit Kitto.DB.Migrations;

{$I Kitto.Defines.inc}

interface

uses
  System.SysUtils,
  EF.DB;

const
  /// <summary>The table of the register, when Migrations/TableName says
  /// nothing.</summary>
  KX_MIGRATION_TABLE = 'KITTO_SCHEMA_VERSION';
  /// <summary>Written in a comment at the top of a file whose statements
  /// cannot run in a transaction, or that has its own BEGIN/COMMIT: it runs
  /// without one, and its row is written after it.</summary>
  KX_MIGRATION_NO_TRANSACTION = 'kitto:no-transaction';

type
  /// <summary>A migration that cannot be applied, a register that does not
  /// allow it, a folder that is not right. The message says which file.</summary>
  EKXMigration = class(Exception);

  /// <summary>A file of the folder.</summary>
  TKXMigrationFile = record
    /// <summary>The number its name starts with.</summary>
    Version: Integer;
    FileName: string;
    FullPath: string;
    /// <summary><see cref="KXMigrationHash" /> of its text.</summary>
    Hash: string;
    /// <summary>It declares <see cref="KX_MIGRATION_NO_TRANSACTION" />.</summary>
    NoTransaction: Boolean;
  end;

  /// <summary>A row of the register.</summary>
  TKXAppliedMigration = record
    Version: Integer;
    FileName: string;
    Hash: string;
    AppliedAt: TDateTime;
    DurationMs: Integer;
    AppliedBy: string;
    Note: string;
  end;

  /// <summary>A new connection to the database, owned by the caller: the
  /// runner needs two, one of them to hold the lock.</summary>
  TKXMigrationConnect = reference to function: TEFDBConnection;

  /// <summary>
  ///  Applies the migrations of one folder to one database. Every method opens
  ///  what it needs; one runner may be used for several calls.
  /// </summary>
  TKXMigrationRunner = class
  private
    FConnect: TKXMigrationConnect;
    FFolder: string;
    FTableName: string;
    FDatabaseName: string;
    FConnection: TEFDBConnection;
    FLockConnection: TEFDBConnection;
    FOnProgress: TProc<string>;
    FScriptError: string;
    function FDConnection: TObject;
    procedure Progress(const AText: string);
    function OpenConnection: TEFDBConnection;
    procedure CreateRegister;
    function OtherTablesExist: Boolean;
    procedure Lock;
    procedure Unlock;
    procedure RunFile(const AFile: TKXMigrationFile);
    procedure RunScript(const AText: string);
    procedure WriteRow(const AFile: TKXMigrationFile; const ADurationMs: Integer;
      const ANote: string);
    procedure ScriptError(ASender, AInitiator: TObject; var AException: Exception);
  public
    /// <summary>AConnect gives the connections; AFolder holds the files;
    /// ATableName is the register.</summary>
    constructor Create(const AConnect: TKXMigrationConnect; const AFolder: string;
      const ATableName: string = KX_MIGRATION_TABLE);
    destructor Destroy; override;

    /// <summary>The runner of a database of the application, as its node
    /// <c>Databases/&lt;name&gt;/Migrations</c> describes it. Raises
    /// EKXMigration when the database has no such node.</summary>
    class function ForDatabase(const ADatabaseName: string): TKXMigrationRunner;

    /// <summary>The files of the folder, in the order of their number. Files
    /// whose name does not start with a number, and those numbered 0 (the
    /// creation of the database), are not migrations. Two files with the
    /// same number raise EKXMigration.</summary>
    function Files: TArray<TKXMigrationFile>;
    /// <summary>True when the register is there.</summary>
    function RegisterExists: Boolean;
    /// <summary>The rows of the register, in the order of their number; none
    /// when it is not there.</summary>
    function Applied: TArray<TKXAppliedMigration>;
    /// <summary>The files not in the register.</summary>
    function Pending: TArray<TKXMigrationFile>;
    /// <summary>What does not match: files changed after they were applied
    /// (a warning: what ran is in the database), rows whose file is gone, and
    /// files numbered below the last one applied. Empty when all is in
    /// order.</summary>
    function Verify: TArray<string>;
    /// <summary>
    ///  Applies the pending files in order, each in a transaction with its row
    ///  (unless it declares <see cref="KX_MIGRATION_NO_TRANSACTION" />), and
    ///  returns how many. Stops at the first that fails, with nothing of it
    ///  left where the engine keeps the schema in the transaction (not Oracle,
    ///  where every DDL statement commits), and raises EKXMigration naming the
    ///  file. Refused when the register is not there but the database has
    ///  tables: see <see cref="Baseline" />. Another runner applying to the
    ///  same database waits for this one.
    /// </summary>
    function Apply: Integer;
    /// <summary>
    ///  For a database whose schema was made by hand: records the files up to
    ///  AUpTo as applied, without running them, and returns how many. Only
    ///  while the register has no rows; it creates the register, so 0 just
    ///  says "this database is ours, start from the first file".
    /// </summary>
    function Baseline(const AUpTo: Integer): Integer;

    property Folder: string read FFolder;
    property TableName: string read FTableName;
    /// <summary>The name of the database, when the runner comes from
    /// ForDatabase.</summary>
    property DatabaseName: string read FDatabaseName;
    /// <summary>One line for each step: for the command line and the
    /// log.</summary>
    property OnProgress: TProc<string> read FOnProgress write FOnProgress;
  end;

/// <summary>SHA-256 of a script, in hex: its text as UTF-8, without a BOM and
/// with LF line ends, so that a change of line ends is not a change.</summary>
function KXMigrationHash(const AText: string): string;

/// <summary>The databases of Config.yaml that have a Migrations
/// node.</summary>
function KXMigrationDatabases: TArray<string>;

type
  /// <summary>Adds to ANames the databases the application knows of only at
  /// run time (one per tenant, read from a register of its own). It may
  /// first add their Databases entries to the configuration, each with its
  /// Migrations node, so that ForDatabase finds them.</summary>
  TKXMigrationDatabasesEvent = reference to procedure(var ANames: TArray<string>);

var
  /// <summary>
  ///  Set by the application (in an initialization section) when some of its
  ///  databases are not in Config.yaml. Called by the commands of the command
  ///  line, after the secrets are applied and before <c>-db</c> is looked up,
  ///  and at start (see <see cref="KXApplyMigrationsAtStart" />).
  /// </summary>
  KXOnCollectMigrationDatabases: TKXMigrationDatabasesEvent;

/// <summary>The databases the commands of the command line work on:
/// those of <see cref="KXMigrationDatabases" />, then those of
/// <see cref="KXOnCollectMigrationDatabases" />, each once.</summary>
function KXCommandLineMigrationDatabases: TArray<string>;

/// <summary>
///  Runs a command of the command line (<c>migrate</c>, <c>status</c>,
///  <c>baseline</c>) on each of ADatabases, telling ASay what happens. A
///  database that fails does not stop the others. Returns the exit code:
///  1 if any failed, else 2 when <c>status</c> found files pending or not
///  matching, else 0.
/// </summary>
function KXRunMigrationCommand(const ACommand: string; const ADatabases: TArray<string>;
  const AUpTo: Integer; const ASay: TProc<string>): Integer;

/// <summary>
///  Called while the web engine starts, before any request is served.
///  The databases of Config.yaml whose Migrations node has AutoApply are
///  applied, and an error is raised: the application does not start.
///  Then those of <see cref="KXOnCollectMigrationDatabases" />: with AutoApply
///  they are applied, without it only checked; a file pending, a file
///  changed or an error is logged, and the application starts all the same,
///  so that one tenant behind does not keep the others out.
/// </summary>
procedure KXApplyMigrationsAtStart;

/// <summary>
///  The commands of the command line: <c>-migrate</c>, <c>-migrate-status</c>,
///  <c>-migrate-baseline N</c>, each on every database with a Migrations node
///  or on the one named by <c>-db NAME</c>. False when the command line has
///  none of them. AExitCode: 0 done, or nothing pending; 1 an error;
///  2 (<c>-migrate-status</c> only) files pending or not matching.
/// </summary>
function KXRunMigrationCommandLine(out AExitCode: Integer): Boolean;

implementation

uses
  System.Classes,
  System.IOUtils,
  System.DateUtils,
  System.Hash,
  System.Generics.Collections,
  System.Generics.Defaults,
  System.StrUtils,
  {$IFDEF MSWINDOWS}
  Winapi.Windows,
  {$ENDIF}
  Data.DB,
  FireDAC.Stan.Intf,
  FireDAC.Stan.Option,
  FireDAC.UI.Intf,
  FireDAC.Phys.Intf,
  FireDAC.Comp.Client,
  FireDAC.Comp.Script,
  FireDAC.Comp.ScriptCommands,
  EF.Tree,
  EF.Sys,
  EF.Logger,
  Kitto.Config;

const
  // How long a runner waits for another one that is applying.
  LOCK_SECONDS = 600;
  // The row that is locked while files are applied.
  LOCK_VERSION = 0;

function KXMigrationHash(const AText: string): string;
var
  LText: string;
  LHash: THashSHA2;
begin
  LText := AText;
  if LText.StartsWith(#$FEFF) then
    Delete(LText, 1, 1);
  LText := StringReplace(LText, #13#10, #10, [rfReplaceAll]);
  LText := StringReplace(LText, #13, #10, [rfReplaceAll]);
  LHash := THashSHA2.Create(SHA256);
  LHash.Update(TEncoding.UTF8.GetBytes(LText));
  Result := LowerCase(LHash.HashAsString);
end;

function ReadScript(const APath: string): string;
begin
  Result := TFile.ReadAllText(APath, TEncoding.UTF8);
  if Result.StartsWith(#$FEFF) then
    Delete(Result, 1, 1);
end;

// The comment lines at the top of the file declare it.
function DeclaresNoTransaction(const AText: string): Boolean;
var
  LLines: TStringList;
  LLine: string;
begin
  Result := False;
  LLines := TStringList.Create;
  try
    LLines.Text := AText;
    for LLine in LLines do
    begin
      if Trim(LLine) = '' then
        Continue;
      if not Trim(LLine).StartsWith('--') then
        Break;
      if Pos(KX_MIGRATION_NO_TRANSACTION, LowerCase(LLine)) > 0 then
        Exit(True);
    end;
  finally
    LLines.Free;
  end;
end;

function VersionOf(const AFileName: string): Integer;
var
  I: Integer;
begin
  I := 1;
  while (I <= Length(AFileName)) and CharInSet(AFileName[I], ['0'..'9']) do
    Inc(I);
  if (I = 1) or (I > 10) then
    Exit(-1);
  Result := StrToInt(Copy(AFileName, 1, I - 1));
end;

function WhoApplies: string;
var
  LUser, LHost: string;
begin
  LUser := GetEnvironmentVariable('USERNAME');
  if LUser = '' then
    LUser := GetEnvironmentVariable('USER');
  LHost := GetEnvironmentVariable('COMPUTERNAME');
  if LHost = '' then
    LHost := GetEnvironmentVariable('HOSTNAME');
  Result := LUser;
  if LHost <> '' then
    Result := Result + '@' + LHost;
  Result := Copy(Result, 1, 100);
end;

{ TKXMigrationRunner }

constructor TKXMigrationRunner.Create(const AConnect: TKXMigrationConnect;
  const AFolder, ATableName: string);
begin
  Assert(Assigned(AConnect), 'TKXMigrationRunner needs a way to connect');
  inherited Create;
  FConnect := AConnect;
  FFolder := AFolder;
  FTableName := Trim(ATableName);
  if FTableName = '' then
    FTableName := KX_MIGRATION_TABLE;
end;

destructor TKXMigrationRunner.Destroy;
begin
  Unlock;
  FreeAndNil(FConnection);
  inherited;
end;

class function TKXMigrationRunner.ForDatabase(const ADatabaseName: string): TKXMigrationRunner;
var
  LNode: TEFNode;
  LFolder, LName: string;
begin
  LName := ADatabaseName;
  LNode := TKConfig.Instance.Config.FindNode('Databases/' + LName + '/Migrations');
  if not Assigned(LNode) then
    raise EKXMigration.CreateFmt('The database %s has no Migrations node.', [LName]);
  LFolder := LNode.GetExpandedString('Folder', 'Migrations');
  if TPath.IsRelativePath(LFolder) then
    LFolder := TPath.Combine(TKConfig.AppHomePath, LFolder);
  Result := TKXMigrationRunner.Create(
    function: TEFDBConnection
    begin
      Result := TKConfig.CreateStandaloneDBConnection(LName);
    end, LFolder, LNode.GetExpandedString('TableName', KX_MIGRATION_TABLE));
  Result.FDatabaseName := LName;
end;

procedure TKXMigrationRunner.Progress(const AText: string);
begin
  TEFLogger.Instance.Log('Migrations: ' + AText, TEFLogger.LOG_MEDIUM);
  if Assigned(FOnProgress) then
    FOnProgress(AText);
end;

function TKXMigrationRunner.OpenConnection: TEFDBConnection;
begin
  // No wait cursor: the runner works at start, from the command line and in
  // services, where the application may have linked none. On the main thread
  // of a GUI program FireDAC asks for one already to open the connection,
  // and TFDScript whatever the options say: the switch of FireDAC for the
  // whole process (as EF.DB.FD does on POSIX), before anything is opened. A
  // KittoX server has no use for wait cursors anyway.
  FFDGUIxSilentMode := True;
  Result := FConnect();
  try
    if not Result.IsOpen then
      Result.Open;
    if not (Result.GetConnection is TFDCustomConnection) then
      raise EKXMigration.Create('Migrations need a database connected through FireDAC.');
    TFDCustomConnection(Result.GetConnection).ResourceOptions.SilentMode := True;
  except
    FreeAndNil(Result);
    raise;
  end;
end;

function TKXMigrationRunner.FDConnection: TObject;
begin
  if not Assigned(FConnection) then
    FConnection := OpenConnection;
  Result := FConnection.GetConnection;
end;

function TKXMigrationRunner.Files: TArray<TKXMigrationFile>;
var
  LPath, LName, LText: string;
  LFile: TKXMigrationFile;
  LList: TList<TKXMigrationFile>;
  I: Integer;
begin
  if not TDirectory.Exists(FFolder) then
    raise EKXMigration.CreateFmt('The folder of the migrations %s does not exist.', [FFolder]);
  LList := TList<TKXMigrationFile>.Create;
  try
    for LPath in TDirectory.GetFiles(FFolder, '*.sql') do
    begin
      LName := TPath.GetFileName(LPath);
      LFile := Default(TKXMigrationFile);
      LFile.Version := VersionOf(LName);
      if LFile.Version <= 0 then
        Continue;
      LFile.FileName := LName;
      LFile.FullPath := LPath;
      LText := ReadScript(LPath);
      LFile.Hash := KXMigrationHash(LText);
      LFile.NoTransaction := DeclaresNoTransaction(LText);
      LList.Add(LFile);
    end;
    LList.Sort(TComparer<TKXMigrationFile>.Construct(
      function(const A, B: TKXMigrationFile): Integer
      begin
        Result := A.Version - B.Version;
        if Result = 0 then
          Result := CompareText(A.FileName, B.FileName);
      end));
    for I := 1 to LList.Count - 1 do
      if LList[I].Version = LList[I - 1].Version then
        raise EKXMigration.CreateFmt('Two migrations have the number %d: %s and %s.',
          [LList[I].Version, LList[I - 1].FileName, LList[I].FileName]);
    Result := LList.ToArray;
  finally
    LList.Free;
  end;
end;

function TKXMigrationRunner.RegisterExists: Boolean;
var
  LFD: TFDCustomConnection;
begin
  LFD := FDConnection as TFDCustomConnection;
  // Asked of the table itself: the catalogs of the engines do not agree on
  // the case and the schema of a name. Outside a transaction, so that an
  // error does not spoil one.
  Assert(not LFD.InTransaction, 'RegisterExists in a transaction');
  try
    // Not the row of the lock: on SQL Server reading it would wait for the
    // lock that this same runner holds.
    LFD.ExecSQLScalar('SELECT COUNT(*) FROM ' + FTableName + ' WHERE 1 = 0');
    Result := True;
  except
    Result := False;
  end;
end;

function TKXMigrationRunner.Applied: TArray<TKXAppliedMigration>;
var
  LFD: TFDCustomConnection;
  LQuery: TFDQuery;
  LRow: TKXAppliedMigration;
  LList: TList<TKXAppliedMigration>;
begin
  Result := nil;
  if not RegisterExists then
    Exit;
  LFD := FDConnection as TFDCustomConnection;
  LList := TList<TKXAppliedMigration>.Create;
  try
    LQuery := TFDQuery.Create(nil);
    try
      LQuery.Connection := LFD;
      LQuery.SQL.Text := 'SELECT VERSION, FILE_NAME, SHA256, APPLIED_AT, DURATION_MS, APPLIED_BY, NOTE FROM ' +
        FTableName + ' WHERE VERSION > ' + IntToStr(LOCK_VERSION) + ' ORDER BY VERSION';
      LQuery.Open;
      while not LQuery.Eof do
      begin
        LRow := Default(TKXAppliedMigration);
        LRow.Version := LQuery.Fields[0].AsInteger;
        LRow.FileName := LQuery.Fields[1].AsString;
        LRow.Hash := LQuery.Fields[2].AsString;
        LRow.AppliedAt := LQuery.Fields[3].AsDateTime;
        LRow.DurationMs := LQuery.Fields[4].AsInteger;
        LRow.AppliedBy := LQuery.Fields[5].AsString;
        LRow.Note := LQuery.Fields[6].AsString;
        LList.Add(LRow);
        LQuery.Next;
      end;
    finally
      LQuery.Free;
    end;
    Result := LList.ToArray;
  finally
    LList.Free;
  end;
end;

function TKXMigrationRunner.Pending: TArray<TKXMigrationFile>;
var
  LDone: TDictionary<Integer, Boolean>;
  LRow: TKXAppliedMigration;
  LFile: TKXMigrationFile;
begin
  Result := nil;
  LDone := TDictionary<Integer, Boolean>.Create;
  try
    for LRow in Applied do
      LDone.AddOrSetValue(LRow.Version, True);
    for LFile in Files do
      if not LDone.ContainsKey(LFile.Version) then
        Result := Result + [LFile];
  finally
    LDone.Free;
  end;
end;

function TKXMigrationRunner.Verify: TArray<string>;
var
  LFiles: TDictionary<Integer, TKXMigrationFile>;
  LFile: TKXMigrationFile;
  LRow: TKXAppliedMigration;
  LLast: Integer;
  LApplied: TArray<TKXAppliedMigration>;
begin
  Result := nil;
  LApplied := Applied;
  LFiles := TDictionary<Integer, TKXMigrationFile>.Create;
  try
    for LFile in Files do
      LFiles.Add(LFile.Version, LFile);
    LLast := 0;
    for LRow in LApplied do
    begin
      if LRow.Version > LLast then
        LLast := LRow.Version;
      if not LFiles.TryGetValue(LRow.Version, LFile) then
        Result := Result + [Format('%s (applied) is not in the folder.', [LRow.FileName])]
      else if (LRow.Hash <> '') and not SameText(LRow.Hash, LFile.Hash) then
        Result := Result + [Format('%s was changed after it was applied.', [LFile.FileName])];
    end;
  finally
    LFiles.Free;
  end;
  for LFile in Pending do
    if LFile.Version < LLast then
      Result := Result + [Format('%s is numbered below the last one applied (%d).',
        [LFile.FileName, LLast])];
end;

function TKXMigrationRunner.OtherTablesExist: Boolean;
var
  LNames: TStringList;
  LName, LTable, LSchema: string;
begin
  LNames := TStringList.Create;
  try
    // Full names, to leave out the catalogs: a superuser sees them too, and
    // an empty database would look like one with tables.
    (FDConnection as TFDCustomConnection).GetTableNames('', '', '', LNames, [osMy], [tkTable], True);
    Result := False;
    for LName in LNames do
    begin
      LTable := StringReplace(LName, '"', '', [rfReplaceAll]);
      LSchema := '';
      if LastDelimiter('.', LTable) > 0 then
      begin
        LSchema := Copy(LTable, 1, LastDelimiter('.', LTable) - 1);
        LTable := Copy(LTable, LastDelimiter('.', LTable) + 1, MaxInt);
      end;
      if LSchema.Contains('.') then
        LSchema := Copy(LSchema, LastDelimiter('.', LSchema) + 1, MaxInt);
      if MatchText(LSchema, ['pg_catalog', 'information_schema', 'sys', 'pg_toast']) then
        Continue;
      if not SameText(LTable, FTableName) then
        Exit(True);
    end;
  finally
    LNames.Free;
  end;
end;

procedure TKXMigrationRunner.CreateRegister;
var
  LFD: TFDCustomConnection;
  LInt, LText, LTime: string;
begin
  LFD := FDConnection as TFDCustomConnection;
  LInt := 'INTEGER';
  LText := 'VARCHAR';
  LTime := 'TIMESTAMP';
  case LFD.RDBMSKind of
    TFDRDBMSKinds.MSSQL:
    begin
      LText := 'NVARCHAR';
      LTime := 'DATETIME2';
    end;
    TFDRDBMSKinds.Oracle:
    begin
      LInt := 'NUMBER(10)';
      LText := 'VARCHAR2';
    end;
  end;
  // Committed on its own: Firebird does not let a transaction write into a
  // table it created.
  LFD.ExecSQL('CREATE TABLE ' + FTableName + ' (' +
    'VERSION ' + LInt + ' NOT NULL PRIMARY KEY, ' +
    'FILE_NAME ' + LText + '(255) NOT NULL, ' +
    'SHA256 ' + LText + '(64), ' +
    'APPLIED_AT ' + LTime + ' NOT NULL, ' +
    'DURATION_MS ' + LInt + ', ' +
    'APPLIED_BY ' + LText + '(100), ' +
    'NOTE ' + LText + '(500))');
  // The row the lock is held on.
  LFD.ExecSQL('INSERT INTO ' + FTableName + ' (VERSION, FILE_NAME, APPLIED_AT) VALUES (:V, :F, :A)',
    [LOCK_VERSION, '(lock)', Now]);
  Progress(Format('register %s created', [FTableName]));
end;

procedure TKXMigrationRunner.Lock;
var
  LFD: TFDCustomConnection;
  LLimit: TDateTime;
begin
  Assert(not Assigned(FLockConnection), 'TKXMigrationRunner.Lock twice');
  FLockConnection := OpenConnection;
  LFD := FLockConnection.GetConnection as TFDCustomConnection;
  LLimit := IncSecond(Now, LOCK_SECONDS);
  // An UPDATE of the row, held until Unlock: a second runner waits on it
  // (or, where the engine answers at once with a conflict, tries again).
  repeat
    LFD.StartTransaction;
    try
      LFD.ExecSQL('UPDATE ' + FTableName + ' SET APPLIED_AT = :A WHERE VERSION = :V',
        [Now, LOCK_VERSION]);
      Exit;
    except
      on E: Exception do
      begin
        if LFD.InTransaction then
          LFD.Rollback;
        if Now > LLimit then
        begin
          FreeAndNil(FLockConnection);
          raise EKXMigration.CreateFmt('Another process is applying migrations: %s', [E.Message]);
        end;
        Sleep(1000);
      end;
    end;
  until False;
end;

procedure TKXMigrationRunner.Unlock;
var
  LFD: TFDCustomConnection;
begin
  if not Assigned(FLockConnection) then
    Exit;
  try
    LFD := FLockConnection.GetConnection as TFDCustomConnection;
    if LFD.InTransaction then
      LFD.Commit;
  finally
    FreeAndNil(FLockConnection);
  end;
end;

procedure TKXMigrationRunner.ScriptError(ASender, AInitiator: TObject; var AException: Exception);
var
  LScript: TFDScript;
begin
  if not Assigned(AException) or (FScriptError <> '') then
    Exit;
  FScriptError := AException.Message;
  LScript := ASender as TFDScript;
  if Assigned(LScript.CurrentCommand) then
    FScriptError := Format('line %d: %s', [LScript.CurrentCommand.Position.Y + 1, FScriptError]);
end;

procedure TKXMigrationRunner.RunScript(const AText: string);
var
  LScript: TFDScript;
  LDone: Boolean;
begin
  FScriptError := '';
  LScript := TFDScript.Create(nil);
  try
    LScript.Connection := FDConnection as TFDCustomConnection;
    LScript.ScriptOptions.BreakOnError := True;
    LScript.ScriptOptions.ConsoleOutput := False;
    LScript.ScriptOptions.EchoCommands := ecNone;
    LScript.ScriptOptions.FeedbackCommands := False;
    LScript.ScriptOptions.FeedbackScript := False;
    LScript.ScriptOptions.Timing := False;
    // The text is SQL and nothing else: no macros (&name, !name), no
    // parameters (:name, also in ::varchar), no escapes ({fn ...}).
    LScript.ScriptOptions.MacroExpand := False;
    LScript.ResourceOptions.MacroCreate := False;
    LScript.ResourceOptions.MacroExpand := False;
    LScript.ResourceOptions.ParamCreate := False;
    LScript.ResourceOptions.ParamExpand := False;
    LScript.ResourceOptions.EscapeExpand := False;
    LScript.ResourceOptions.SilentMode := True;
    // An error is an error, also on a DROP of something that is not there:
    // in PostgreSQL it spoils the transaction anyway.
    LScript.ScriptOptions.DropNonexistObj := False;
    LScript.OnError := ScriptError;
    // NB: whatever the line ends of the file, FireDAC sends each statement
    // with those of the platform (CRLF on Windows): the body of a function
    // keeps them.
    LScript.SQLScripts.Add.SQL.Text := AText;
    try
      LDone := LScript.ExecuteAll;
    except
      on E: Exception do
      begin
        if FScriptError = '' then
          FScriptError := E.Message;
        LDone := False;
      end;
    end;
    if not LDone or (LScript.TotalErrors > 0) or (FScriptError <> '') then
    begin
      if FScriptError = '' then
        FScriptError := 'the script did not complete';
      raise EKXMigration.Create(FScriptError);
    end;
  finally
    LScript.Free;
  end;
end;

procedure TKXMigrationRunner.WriteRow(const AFile: TKXMigrationFile;
  const ADurationMs: Integer; const ANote: string);
begin
  (FDConnection as TFDCustomConnection).ExecSQL('INSERT INTO ' + FTableName +
    ' (VERSION, FILE_NAME, SHA256, APPLIED_AT, DURATION_MS, APPLIED_BY, NOTE) ' +
    'VALUES (:V, :F, :H, :A, :D, :B, :N)',
    [AFile.Version, Copy(AFile.FileName, 1, 255), AFile.Hash, Now, ADurationMs, WhoApplies,
     Copy(ANote, 1, 500)]);
end;

procedure TKXMigrationRunner.RunFile(const AFile: TKXMigrationFile);
var
  LFD: TFDCustomConnection;
  LStart: TDateTime;
  LText: string;
begin
  LFD := FDConnection as TFDCustomConnection;
  LText := ReadScript(AFile.FullPath);
  // Read once: what is recorded is what ran.
  if KXMigrationHash(LText) <> AFile.Hash then
    raise EKXMigration.CreateFmt('%s changed while the migrations were applied.', [AFile.FileName]);
  LStart := Now;
  if not AFile.NoTransaction then
    LFD.StartTransaction;
  try
    RunScript(LText);
    if AFile.NoTransaction then
      WriteRow(AFile, MilliSecondsBetween(Now, LStart), 'no transaction')
    else
    begin
      WriteRow(AFile, MilliSecondsBetween(Now, LStart), '');
      LFD.Commit;
    end;
  except
    on E: Exception do
    begin
      if LFD.InTransaction then
        LFD.Rollback;
      raise EKXMigration.CreateFmt('%s: %s', [AFile.FileName, E.Message]);
    end;
  end;
  Progress(Format('%s applied (%d ms)', [AFile.FileName, MilliSecondsBetween(Now, LStart)]));
end;

function TKXMigrationRunner.Apply: Integer;
var
  LPending: TArray<TKXMigrationFile>;
  LFile: TKXMigrationFile;
  LLast: Integer;
  LRow: TKXAppliedMigration;
begin
  Result := 0;
  // Before the lock: a broken folder is not worth waiting for.
  Files;
  if not RegisterExists then
  begin
    if OtherTablesExist then
      raise EKXMigration.CreateFmt('The database already has tables but not the register %s: ' +
        'record what it has with a baseline first.', [FTableName]);
    CreateRegister;
  end;
  Lock;
  try
    // Read under the lock: another runner may have just applied them.
    LLast := 0;
    for LRow in Applied do
      if LRow.Version > LLast then
        LLast := LRow.Version;
    LPending := Pending;
    for LFile in LPending do
      if LFile.Version < LLast then
        raise EKXMigration.CreateFmt('%s is numbered below the last migration applied (%d).',
          [LFile.FileName, LLast]);
    for LFile in LPending do
    begin
      RunFile(LFile);
      Inc(Result);
    end;
  finally
    Unlock;
  end;
  if Result = 0 then
    Progress('nothing to apply');
end;

function TKXMigrationRunner.Baseline(const AUpTo: Integer): Integer;
var
  LFile: TKXMigrationFile;
  LFD: TFDCustomConnection;
begin
  Result := 0;
  if AUpTo < 0 then
    raise EKXMigration.Create('A baseline needs the number of the last file to record.');
  if not RegisterExists then
    CreateRegister
  else if Length(Applied) > 0 then
    raise EKXMigration.CreateFmt('The register %s already has migrations: a baseline is only for an empty one.',
      [FTableName]);
  LFD := FDConnection as TFDCustomConnection;
  Lock;
  try
    LFD.StartTransaction;
    try
      for LFile in Files do
        if LFile.Version <= AUpTo then
        begin
          WriteRow(LFile, 0, 'baseline');
          Inc(Result);
        end;
      LFD.Commit;
    except
      if LFD.InTransaction then
        LFD.Rollback;
      raise;
    end;
  finally
    Unlock;
  end;
  Progress(Format('baseline: %d file(s) recorded up to %d', [Result, AUpTo]));
end;

function KXMigrationDatabases: TArray<string>;
var
  LName: string;
begin
  Result := nil;
  for LName in TKConfig.Instance.DBConnectionNames do
    if Assigned(TKConfig.Instance.Config.FindNode('Databases/' + LName + '/Migrations')) then
      Result := Result + [LName];
end;

function KXCommandLineMigrationDatabases: TArray<string>;
var
  LMore: TArray<string>;
  LName: string;
begin
  Result := KXMigrationDatabases;
  if not Assigned(KXOnCollectMigrationDatabases) then
    Exit;
  LMore := nil;
  KXOnCollectMigrationDatabases(LMore);
  for LName in LMore do
    if (Trim(LName) <> '') and (IndexText(LName, Result) < 0) then
      Result := Result + [LName];
end;

function KXRunMigrationCommand(const ACommand: string; const ADatabases: TArray<string>;
  const AUpTo: Integer; const ASay: TProc<string>): Integer;
var
  LName, LText: string;
  LRunner: TKXMigrationRunner;
  LApplied: TKXAppliedMigration;
  LFile: TKXMigrationFile;
  LFailed: Integer;
  LOdd: Boolean;
begin
  Assert(Assigned(ASay), 'KXRunMigrationCommand needs ASay');
  LFailed := 0;
  LOdd := False;
  for LName in ADatabases do
  begin
    try
      LRunner := TKXMigrationRunner.ForDatabase(LName);
      try
        LRunner.OnProgress :=
          procedure(AText: string)
          begin
            ASay('  ' + AText);
          end;
        ASay(Format('%s (%s):', [LName, LRunner.Folder]));
        if SameText(ACommand, 'migrate') then
          LRunner.Apply
        else if SameText(ACommand, 'baseline') then
          LRunner.Baseline(AUpTo)
        else
        begin
          for LApplied in LRunner.Applied do
            ASay(Format('  %s applied %s', [LApplied.FileName, DateTimeToStr(LApplied.AppliedAt)]));
          for LFile in LRunner.Pending do
          begin
            ASay(Format('  %s pending', [LFile.FileName]));
            LOdd := True;
          end;
          for LText in LRunner.Verify do
          begin
            ASay('  ! ' + LText);
            LOdd := True;
          end;
        end;
      finally
        LRunner.Free;
      end;
    except
      // One database that fails does not stop the others.
      on E: Exception do
      begin
        ASay(Format('%s: migrations failed: %s', [LName, E.Message]));
        Inc(LFailed);
      end;
    end;
  end;
  if LFailed > 0 then
  begin
    ASay(Format('Migrations failed on %d of %d database(s).', [LFailed, Length(ADatabases)]));
    Result := 1;
  end
  else if LOdd then
    Result := 2
  else
    Result := 0;
end;

procedure CheckCollectedDatabasesAtStart;
var
  LConfigured, LAll: TArray<string>;
  LName, LText: string;
  LRunner: TKXMigrationRunner;
  LPending: Integer;
begin
  if not Assigned(KXOnCollectMigrationDatabases) then
    Exit;
  LConfigured := KXMigrationDatabases;
  try
    LAll := KXCommandLineMigrationDatabases;
  except
    on E: Exception do
    begin
      TEFLogger.Instance.Log('Migrations: the databases of the application not read: ' + E.Message,
        TEFLogger.LOG_ALWAYS);
      Exit;
    end;
  end;
  for LName in LAll do
  begin
    if IndexText(LName, LConfigured) >= 0 then
      Continue;
    try
      LRunner := TKXMigrationRunner.ForDatabase(LName);
      try
        if TKConfig.Instance.Config.GetBoolean('Databases/' + LName + '/Migrations/AutoApply') then
          LRunner.Apply
        else
        begin
          LPending := Length(LRunner.Pending);
          if LPending > 0 then
            TEFLogger.Instance.Log(Format('Migrations of %s: %d file(s) not applied', [LName, LPending]),
              TEFLogger.LOG_ALWAYS);
          for LText in LRunner.Verify do
            TEFLogger.Instance.Log(Format('Migrations of %s: %s', [LName, LText]), TEFLogger.LOG_ALWAYS);
        end;
      finally
        LRunner.Free;
      end;
    except
      on E: Exception do
        TEFLogger.Instance.Log(Format('Migrations of %s failed: %s', [LName, E.Message]),
          TEFLogger.LOG_ALWAYS);
    end;
  end;
end;

procedure KXApplyMigrationsAtStart;
var
  LName: string;
  LRunner: TKXMigrationRunner;
begin
  if Assigned(KXOnCollectMigrationDatabases) then
    FFDGUIxSilentMode := True;
  for LName in KXMigrationDatabases do
    if TKConfig.Instance.Config.GetBoolean('Databases/' + LName + '/Migrations/AutoApply') then
    begin
      FFDGUIxSilentMode := True;
      LRunner := TKXMigrationRunner.ForDatabase(LName);
      try
        try
          LRunner.Apply;
        except
          on E: Exception do
          begin
            TEFLogger.Instance.Log(Format('Migrations of %s failed: %s', [LName, E.Message]),
              TEFLogger.LOG_ALWAYS);
            raise EKXMigration.CreateFmt('Migrations of %s failed: %s', [LName, E.Message]);
          end;
        end;
      finally
        LRunner.Free;
      end;
    end;
  CheckCollectedDatabasesAtStart;
end;

{$IFDEF MSWINDOWS}
var
  GConsoleAttached: Boolean;
{$ENDIF}

// A line for whoever runs the command: on the console of a console program,
// on the one the GUI program was started from, and in the log.
procedure Say(const AText: string);
begin
  TEFLogger.Instance.Log(AText, TEFLogger.LOG_ALWAYS);
  {$IFDEF MSWINDOWS}
  if not IsConsole and not GConsoleAttached then
    Exit;
  {$ENDIF}
  try
    Writeln(AText);
  except
    // No console after all: the log has it.
  end;
end;

function KXRunMigrationCommandLine(out AExitCode: Integer): Boolean;
var
  LCommand, LDatabase, LText: string;
  LDatabases: TArray<string>;
  LUpTo: Integer;
begin
  AExitCode := 0;
  if FindCmdLineSwitch('migrate', ['-', '/'], True) then
    LCommand := 'migrate'
  else if FindCmdLineSwitch('migrate-status', ['-', '/'], True) then
    LCommand := 'status'
  else if FindCmdLineSwitch('migrate-baseline', ['-', '/'], True) then
    LCommand := 'baseline'
  else
    Exit(False);
  Result := True;
  // Before anything opens a connection, the event of the application
  // included: on the main thread of a GUI program FireDAC would ask for a
  // wait cursor (see TKXMigrationRunner.OpenConnection).
  FFDGUIxSilentMode := True;
  {$IFDEF MSWINDOWS}
  if not IsConsole then
  begin
    GConsoleAttached := AttachConsole(ATTACH_PARENT_PROCESS);
    if GConsoleAttached then
    begin
      // Standard output to the console just attached.
      AssignFile(Output, 'CONOUT$');
      Rewrite(Output);
    end;
  end;
  {$ENDIF}
  try
    // Passwords and keys of the connections come from the secrets.
    TKConfig.Instance.ApplySecrets;
    // Before -db is looked up: the application may add the entry it names.
    LDatabases := KXCommandLineMigrationDatabases;
    LDatabase := GetCmdLineParamValue('db');
    if LDatabase <> '' then
      LDatabases := [LDatabase];
    if Length(LDatabases) = 0 then
      raise EKXMigration.Create('No database has a Migrations node.');
    LUpTo := 0;
    if LCommand = 'baseline' then
    begin
      LText := GetCmdLineParamValue('migrate-baseline');
      if not TryStrToInt(LText, LUpTo) or (LUpTo < 0) then
        raise EKXMigration.CreateFmt('-migrate-baseline needs the number of the last file to record, not "%s".',
          [LText]);
    end;
    AExitCode := KXRunMigrationCommand(LCommand, LDatabases, LUpTo,
      procedure(AText: string)
      begin
        Say(AText);
      end);
  except
    on E: Exception do
    begin
      Say('Migrations failed: ' + E.Message);
      AExitCode := 1;
    end;
  end;
end;

end.
