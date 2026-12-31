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
///  Kitto.DB.Migrations on every engine of TestDatabases.yaml: the register,
///  the order, a file that fails, the baseline, the files without a
///  transaction, the checks. The databases already have tables, as the
///  databases of a real application would.
/// </summary>
unit Kitto.DBMigrationsTests;

interface

uses
  DUnitX.TestFramework;

type
  [TestFixture]
  TKXMigrationsTests = class
  private
    FFolder: string;
    FDatabase: string;
    function Connect: Boolean;
    procedure Cleanup;
    procedure WriteFile(const AName, AText: string);
    function Scalar(const ASQL: string): Integer;
  public
    [Setup]
    procedure Setup;
    [TearDown]
    procedure TearDown;
    [Test]
    [TestCase('MSSQL', 'MSSQL')]
    [TestCase('Firebird', 'Firebird')]
    [TestCase('PostgreSQL', 'PostgreSQL')]
    [TestCase('Oracle', 'Oracle')]
    procedure SchemaWithoutRegister_Refused(const ADatabase: string);
    [Test]
    [TestCase('MSSQL', 'MSSQL')]
    [TestCase('Firebird', 'Firebird')]
    [TestCase('PostgreSQL', 'PostgreSQL')]
    [TestCase('Oracle', 'Oracle')]
    procedure Apply_InOrder_ThenNothing(const ADatabase: string);
    [Test]
    [TestCase('MSSQL', 'MSSQL')]
    [TestCase('Firebird', 'Firebird')]
    [TestCase('PostgreSQL', 'PostgreSQL')]
    [TestCase('Oracle', 'Oracle')]
    procedure FileThatFails_LeavesNothing(const ADatabase: string);
    [Test]
    [TestCase('MSSQL', 'MSSQL')]
    [TestCase('Firebird', 'Firebird')]
    [TestCase('PostgreSQL', 'PostgreSQL')]
    [TestCase('Oracle', 'Oracle')]
    procedure Baseline_OnlyOnAnEmptyRegister(const ADatabase: string);
    [Test]
    [TestCase('MSSQL', 'MSSQL')]
    [TestCase('Firebird', 'Firebird')]
    [TestCase('PostgreSQL', 'PostgreSQL')]
    [TestCase('Oracle', 'Oracle')]
    procedure NoTransaction_RowAfterTheFile(const ADatabase: string);
    [Test]
    [TestCase('MSSQL', 'MSSQL')]
    [TestCase('Firebird', 'Firebird')]
    [TestCase('PostgreSQL', 'PostgreSQL')]
    [TestCase('Oracle', 'Oracle')]
    procedure Verify_ChangedAndBelowTheLast(const ADatabase: string);
    [Test]
    [TestCase('MSSQL', 'MSSQL')]
    [TestCase('Firebird', 'Firebird')]
    [TestCase('PostgreSQL', 'PostgreSQL')]
    [TestCase('Oracle', 'Oracle')]
    procedure Dialect_BlocksAndSeparators(const ADatabase: string);
    [Test]
    procedure CommandLine_TheDatabasesOfTheApplicationToo;
    [Test]
    procedure CommandLine_OneFailsTheOthersGoOn;
    [Test]
    procedure AtStart_TheDatabasesOfTheApplicationDoNotStopIt;
    [Test]
    procedure SameNumberTwice_Refused;
    [Test]
    procedure Hash_IgnoresLineEndsAndBom;
  end;

implementation

uses
  System.SysUtils,
  System.IOUtils,
  FireDAC.Comp.Client,
  EF.DB,
  EF.DB.FD,
  Kitto.Config,
  Kitto.DB.Migrations,
  Kitto.TestUtils,
  Kitto.TestDB;

const
  REG = 'KX_TEST_MIG_VER';
  // Literals FireDAC must not read as parameters, macros or escapes.
  TRICKY = 'R:1 a::b :name !x &y {fn z}';

{ TKXMigrationsTests }

procedure TKXMigrationsTests.Setup;
begin
  FFolder := TPath.Combine(TPath.GetTempPath, 'kx_mig_' + TGUID.NewGuid.ToString);
  TDirectory.CreateDirectory(FFolder);
  FDatabase := '';
end;

procedure TKXMigrationsTests.TearDown;
begin
  if FDatabase <> '' then
    Cleanup;
  if TDirectory.Exists(FFolder) then
    TDirectory.Delete(FFolder, True);
end;

function TKXMigrationsTests.Connect: Boolean;
var
  LConnection: TEFDBConnection;
  LWhyNot: string;
begin
  LConnection := TKTestDB.TryOpenConnection(FDatabase, LWhyNot);
  Result := Assigned(LConnection);
  LConnection.Free;
  if not Result then
  begin
    FDatabase := '';
    Assert.Pass('SKIPPED: ' + LWhyNot);
  end
  else
    Cleanup;
end;

function NewRunner(const ADatabase, AFolder: string): TKXMigrationRunner;
begin
  Result := TKXMigrationRunner.Create(
    function: TEFDBConnection
    var
      LWhyNot: string;
    begin
      Result := TKTestDB.TryOpenConnection(ADatabase, LWhyNot);
      if not Assigned(Result) then
        raise Exception.Create(LWhyNot);
    end, AFolder, REG);
end;

procedure TKXMigrationsTests.Cleanup;
var
  LConnection: TEFDBConnection;
  LWhyNot, LTable, LPool, LPurge: string;
begin
  // Firebird does not drop a table that a pooled connection has used: the
  // pool is closed first, and again after.
  LConnection := TKTestDB.TryOpenConnection(FDatabase, LWhyNot);
  if not Assigned(LConnection) then
    Exit;
  LPool := (LConnection as TEFDBFDConnection).PoolDefName;
  LConnection.Free;
  if LPool <> '' then
    FDManager.CloseConnectionDef(LPool);
  LConnection := TKTestDB.TryOpenConnection(FDatabase, LWhyNot);
  if not Assigned(LConnection) then
    Exit;
  try
    // Oracle: not into the recycle bin.
    if SameText(FDatabase, 'Oracle') then
      LPurge := ' PURGE'
    else
      LPurge := '';
    for LTable in ['DROP VIEW KX_TEST_MIG_V', 'DROP FUNCTION KX_TEST_MIG_F', 'DROP PROCEDURE KX_TEST_MIG_P'] do
      try
        (LConnection.GetConnection as TFDCustomConnection).ExecSQL(LTable);
      except
        // Not there.
      end;
    for LTable in ['KX_TEST_MIG_A', 'KX_TEST_MIG_B', REG] do
      try
        (LConnection.GetConnection as TFDCustomConnection).ExecSQL('DROP TABLE ' + LTable + LPurge);
      except
        // Not there.
      end;
  finally
    LConnection.Free;
  end;
  if LPool <> '' then
    FDManager.CloseConnectionDef(LPool);
end;

procedure TKXMigrationsTests.WriteFile(const AName, AText: string);
begin
  TFile.WriteAllText(TPath.Combine(FFolder, AName), AText, TEncoding.UTF8);
end;

function TKXMigrationsTests.Scalar(const ASQL: string): Integer;
var
  LConnection: TEFDBConnection;
  LWhyNot: string;
begin
  LConnection := TKTestDB.TryOpenConnection(FDatabase, LWhyNot);
  try
    Result := (LConnection.GetConnection as TFDCustomConnection).ExecSQLScalar(ASQL);
  finally
    LConnection.Free;
  end;
end;

procedure WriteBasics(const ATest: TKXMigrationsTests);
begin
  ATest.WriteFile('001_create.sql',
    '-- The table of the tests'#13#10 +
    'CREATE TABLE KX_TEST_MIG_A (ID INTEGER NOT NULL PRIMARY KEY, TXT VARCHAR(100));'#13#10);
  ATest.WriteFile('002_rows.sql',
    'INSERT INTO KX_TEST_MIG_A (ID, TXT) VALUES (1, ''' + TRICKY + ''');'#10 +
    'INSERT INTO KX_TEST_MIG_A (ID, TXT) VALUES (2, ''two; with a semicolon'');'#10);
end;

procedure TKXMigrationsTests.SchemaWithoutRegister_Refused(const ADatabase: string);
var
  LRunner: TKXMigrationRunner;
begin
  FDatabase := ADatabase;
  if not Connect then
    Exit;
  WriteBasics(Self);
  LRunner := NewRunner(FDatabase, FFolder);
  try
    Assert.WillRaiseWithMessageRegex(
      procedure
      begin
        LRunner.Apply;
      end, EKXMigration, 'baseline');
    Assert.IsFalse(LRunner.RegisterExists, 'nothing created');
  finally
    LRunner.Free;
  end;
end;

procedure TKXMigrationsTests.Apply_InOrder_ThenNothing(const ADatabase: string);
var
  LRunner: TKXMigrationRunner;
  LApplied: TArray<TKXAppliedMigration>;
begin
  FDatabase := ADatabase;
  if not Connect then
    Exit;
  WriteBasics(Self);
  LRunner := NewRunner(FDatabase, FFolder);
  try
    Assert.AreEqual(0, LRunner.Baseline(0), 'the database is ours');
    Assert.AreEqual(2, Integer(Length(LRunner.Pending)));
    Assert.AreEqual(2, LRunner.Apply);
    LApplied := LRunner.Applied;
    Assert.AreEqual(2, Integer(Length(LApplied)));
    Assert.AreEqual('001_create.sql', LApplied[0].FileName);
    Assert.AreEqual(2, LApplied[1].Version);
    Assert.AreEqual(64, LApplied[0].Hash.Length);
    Assert.AreEqual(0, LRunner.Apply, 'nothing more');
    Assert.AreEqual(0, Integer(Length(LRunner.Verify)), 'all in order');
  finally
    LRunner.Free;
  end;
  Assert.AreEqual(1, Scalar('SELECT COUNT(*) FROM KX_TEST_MIG_A WHERE TXT = ''' + TRICKY + ''''),
    'the literal as written');
  Assert.AreEqual(2, Scalar('SELECT COUNT(*) FROM KX_TEST_MIG_A'));
end;

procedure TKXMigrationsTests.FileThatFails_LeavesNothing(const ADatabase: string);
var
  LRunner: TKXMigrationRunner;
begin
  FDatabase := ADatabase;
  if not Connect then
    Exit;
  WriteBasics(Self);
  WriteFile('003_half.sql',
    'INSERT INTO KX_TEST_MIG_A (ID, TXT) VALUES (3, ''three'');'#10 +
    'INSERT INTO KX_TEST_MIG_NOWHERE (ID) VALUES (4);'#10);
  LRunner := NewRunner(FDatabase, FFolder);
  try
    LRunner.Baseline(0);
    Assert.WillRaiseWithMessageRegex(
      procedure
      begin
        LRunner.Apply;
      // The line where the statement starts (on SQL Server, the batch: GO).
      end, EKXMigration, '003_half\.sql: line \d+:');
    Assert.AreEqual(2, Integer(Length(LRunner.Applied)), 'the two before it stay');
    Assert.AreEqual(0, Scalar('SELECT COUNT(*) FROM KX_TEST_MIG_A WHERE ID = 3'), 'nothing of it');
    // Corrected, it goes.
    WriteFile('003_half.sql', 'INSERT INTO KX_TEST_MIG_A (ID, TXT) VALUES (3, ''three'');'#10);
    Assert.AreEqual(1, LRunner.Apply);
  finally
    LRunner.Free;
  end;
end;

procedure TKXMigrationsTests.Baseline_OnlyOnAnEmptyRegister(const ADatabase: string);
var
  LRunner: TKXMigrationRunner;
  LApplied: TArray<TKXAppliedMigration>;
begin
  FDatabase := ADatabase;
  if not Connect then
    Exit;
  WriteBasics(Self);
  WriteFile('003_more.sql', 'CREATE TABLE KX_TEST_MIG_B (ID INTEGER NOT NULL PRIMARY KEY);'#10);
  LRunner := NewRunner(FDatabase, FFolder);
  try
    Assert.AreEqual(2, LRunner.Baseline(2));
    LApplied := LRunner.Applied;
    Assert.AreEqual('baseline', LApplied[0].Note);
    Assert.WillRaise(
      procedure
      begin
        LRunner.Baseline(3);
      end, EKXMigration);
    // Only 003 runs: 001 and 002 were recorded, not run.
    Assert.AreEqual(1, LRunner.Apply);
  finally
    LRunner.Free;
  end;
  Assert.AreEqual(0, Scalar('SELECT COUNT(*) FROM KX_TEST_MIG_B'));
end;

procedure TKXMigrationsTests.NoTransaction_RowAfterTheFile(const ADatabase: string);
var
  LRunner: TKXMigrationRunner;
  LApplied: TArray<TKXAppliedMigration>;
begin
  FDatabase := ADatabase;
  if not Connect then
    Exit;
  WriteBasics(Self);
  WriteFile('003_own.sql',
    '-- Runs on its own.'#10 +
    '-- ' + KX_MIGRATION_NO_TRANSACTION + #10 +
    'CREATE TABLE KX_TEST_MIG_B (ID INTEGER NOT NULL PRIMARY KEY);'#10 +
    'INSERT INTO KX_TEST_MIG_B (ID) VALUES (7);'#10);
  LRunner := NewRunner(FDatabase, FFolder);
  try
    LRunner.Baseline(0);
    Assert.AreEqual(3, LRunner.Apply);
    LApplied := LRunner.Applied;
    Assert.AreEqual('no transaction', LApplied[2].Note);
    Assert.AreEqual('', LApplied[1].Note);
  finally
    LRunner.Free;
  end;
  Assert.AreEqual(1, Scalar('SELECT COUNT(*) FROM KX_TEST_MIG_B'));
end;

procedure TKXMigrationsTests.Verify_ChangedAndBelowTheLast(const ADatabase: string);
var
  LRunner: TKXMigrationRunner;
  LIssues: TArray<string>;
begin
  FDatabase := ADatabase;
  if not Connect then
    Exit;
  WriteBasics(Self);
  TFile.Move(TPath.Combine(FFolder, '002_rows.sql'), TPath.Combine(FFolder, '005_rows.sql'));
  LRunner := NewRunner(FDatabase, FFolder);
  try
    LRunner.Baseline(0);
    Assert.AreEqual(2, LRunner.Apply);
    // The same text with other line ends is the same file.
    WriteFile('001_create.sql',
      '-- The table of the tests'#10 +
      'CREATE TABLE KX_TEST_MIG_A (ID INTEGER NOT NULL PRIMARY KEY, TXT VARCHAR(100));'#10);
    Assert.AreEqual(0, Integer(Length(LRunner.Verify)));
    WriteFile('001_create.sql', 'CREATE TABLE KX_TEST_MIG_A (ID INTEGER NOT NULL PRIMARY KEY);'#10);
    WriteFile('003_late.sql', 'INSERT INTO KX_TEST_MIG_A (ID) VALUES (9);'#10);
    LIssues := LRunner.Verify;
    Assert.AreEqual(2, Integer(Length(LIssues)), string.Join(' | ', LIssues));
    Assert.Contains(string.Join(' | ', LIssues), 'changed');
    Assert.Contains(string.Join(' | ', LIssues), 'below');
    Assert.WillRaiseWithMessageRegex(
      procedure
      begin
        LRunner.Apply;
      end, EKXMigration, 'below');
  finally
    LRunner.Free;
  end;
  Assert.AreEqual(0, Scalar('SELECT COUNT(*) FROM KX_TEST_MIG_A WHERE ID = 9'), 'not run');
end;

procedure TKXMigrationsTests.Dialect_BlocksAndSeparators(const ADatabase: string);
var
  LRunner: TKXMigrationRunner;
  LText: string;
begin
  FDatabase := ADatabase;
  if not Connect then
    Exit;
  WriteBasics(Self);
  // A block with semicolons inside, written as each engine's scripts write it.
  if SameText(ADatabase, 'MSSQL') then
    LText := 'CREATE VIEW KX_TEST_MIG_V AS SELECT ID FROM KX_TEST_MIG_A;'#10'GO'#10 +
      'CREATE PROCEDURE KX_TEST_MIG_P AS'#10'BEGIN'#10'  SET NOCOUNT ON;'#10 +
      '  UPDATE KX_TEST_MIG_A SET TXT = ''p'' WHERE ID = 2;'#10'END;'#10'GO'#10 +
      'EXEC KX_TEST_MIG_P;'#10'GO'#10
  else if SameText(ADatabase, 'PostgreSQL') then
    LText := 'CREATE FUNCTION KX_TEST_MIG_F() RETURNS integer AS $$'#10 +
      'BEGIN'#10'  UPDATE KX_TEST_MIG_A SET TXT = ''p'' WHERE ID = 2;'#10'  RETURN 1;'#10'END;'#10 +
      '$$ LANGUAGE plpgsql;'#10'SELECT KX_TEST_MIG_F();'#10
  else if SameText(ADatabase, 'Firebird') then
    LText := 'SET TERM ^ ;'#10 +
      'CREATE PROCEDURE KX_TEST_MIG_P AS'#10'BEGIN'#10 +
      '  UPDATE KX_TEST_MIG_A SET TXT = ''p'' WHERE ID = 2;'#10'END^'#10 +
      'SET TERM ; ^'#10'EXECUTE PROCEDURE KX_TEST_MIG_P;'#10
  else
    // Anonymous blocks: the user of the tests may not create procedures.
    LText := 'DECLARE'#10'  N INTEGER := 2;'#10'BEGIN'#10 +
      '  UPDATE KX_TEST_MIG_A SET TXT = ''q'' WHERE ID = N;'#10'END;'#10'/'#10 +
      'BEGIN'#10'  UPDATE KX_TEST_MIG_A SET TXT = ''p'' WHERE TXT = ''q'';'#10'END;'#10'/'#10;
  // Saved with CRLF, as on Windows.
  WriteFile('003_block.sql', StringReplace(LText, #10, #13#10, [rfReplaceAll]));
  LRunner := NewRunner(FDatabase, FFolder);
  try
    LRunner.Baseline(0);
    Assert.AreEqual(3, LRunner.Apply);
  finally
    LRunner.Free;
  end;
  Assert.AreEqual(1, Scalar('SELECT COUNT(*) FROM KX_TEST_MIG_A WHERE TXT = ''p'''), 'the block ran');
end;

procedure TKXMigrationsTests.CommandLine_TheDatabasesOfTheApplicationToo;
var
  LNames: TArray<string>;
begin
  TKConfig.AppHomePath := IncludeTrailingPathDelimiter(
    TPath.Combine(TKTestUtils.DataPath, 'ChatAppHome'));
  TKConfig.DestroyInstance;
  try
    KXOnCollectMigrationDatabases :=
      procedure(var ANames: TArray<string>)
      begin
        ANames := ANames + ['S_1', 'S_2', 's_1', ''];
      end;
    LNames := KXCommandLineMigrationDatabases;
    Assert.AreEqual('S_1,S_2', string.Join(',', LNames), 'each once, after those of the file');
  finally
    KXOnCollectMigrationDatabases := nil;
    TKConfig.DestroyInstance;
  end;
end;

procedure TKXMigrationsTests.AtStart_TheDatabasesOfTheApplicationDoNotStopIt;
var
  LCalled: Boolean;
begin
  TKConfig.AppHomePath := IncludeTrailingPathDelimiter(
    TPath.Combine(TKTestUtils.DataPath, 'ChatAppHome'));
  TKConfig.DestroyInstance;
  try
    LCalled := False;
    KXOnCollectMigrationDatabases :=
      procedure(var ANames: TArray<string>)
      begin
        LCalled := True;
        // Not declared anywhere: its check fails, and is only logged.
        ANames := ANames + ['S_1'];
      end;
    Assert.WillNotRaise(
      procedure
      begin
        KXApplyMigrationsAtStart;
      end);
    Assert.IsTrue(LCalled, 'the event is called at start');
  finally
    KXOnCollectMigrationDatabases := nil;
    TKConfig.DestroyInstance;
  end;
end;

procedure TKXMigrationsTests.CommandLine_OneFailsTheOthersGoOn;
var
  LSaid: string;
  LCode: Integer;
begin
  TKConfig.AppHomePath := IncludeTrailingPathDelimiter(
    TPath.Combine(TKTestUtils.DataPath, 'ChatAppHome'));
  TKConfig.DestroyInstance;
  try
    LSaid := '';
    LCode := KXRunMigrationCommand('status', ['S_1', 'S_2'], 0,
      procedure(AText: string)
      begin
        LSaid := LSaid + AText + #10;
      end);
    Assert.AreEqual(1, LCode);
    Assert.Contains(LSaid, 'S_1: migrations failed');
    Assert.Contains(LSaid, 'S_2: migrations failed', 'the second one too');
    Assert.Contains(LSaid, 'on 2 of 2');
  finally
    TKConfig.DestroyInstance;
  end;
end;

procedure TKXMigrationsTests.SameNumberTwice_Refused;
var
  LRunner: TKXMigrationRunner;
begin
  WriteFile('001_a.sql', 'SELECT 1;');
  WriteFile('0001_b.sql', 'SELECT 1;');
  WriteFile('000_create_database.sql', 'not a migration');
  WriteFile('readme.sql', 'not a migration');
  LRunner := TKXMigrationRunner.Create(
    function: TEFDBConnection
    begin
      Result := nil;
      Assert.Fail('no connection needed');
    end, FFolder, REG);
  try
    Assert.WillRaiseWithMessageRegex(
      procedure
      begin
        LRunner.Files;
      end, EKXMigration, 'number 1');
    TFile.Delete(TPath.Combine(FFolder, '0001_b.sql'));
    Assert.AreEqual(1, Integer(Length(LRunner.Files)), 'neither 000 nor a name without a number');
  finally
    LRunner.Free;
  end;
end;

procedure TKXMigrationsTests.Hash_IgnoresLineEndsAndBom;
begin
  Assert.AreEqual(KXMigrationHash('a'#10'b'#10), KXMigrationHash(#$FEFF'a'#13#10'b'#13#10));
  Assert.AreNotEqual(KXMigrationHash('a'#10'b'), KXMigrationHash('a'#10'c'));
  // SHA-256 of "abc".
  Assert.AreEqual('ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad', KXMigrationHash('abc'));
end;

initialization
  TDUnitX.RegisterTestFixture(TKXMigrationsTests);

end.
