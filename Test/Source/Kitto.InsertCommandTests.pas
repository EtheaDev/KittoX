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
///  What TKSQLBuilder.BuildInsertCommand writes for a record added from a view
///  that does not list every field of its model:
///  - a model field with a DefaultValue that the view leaves out goes into the
///    insert with that value;
///  - a string field with no DefaultValue is left to the database;
///  - a calculated field (Expression) never goes into the insert, whatever its
///    type and whether the view lists it or not: there is no column behind it.
///
///  The metadata is in Test\Data\InsertHome; the insert runs on the PostgreSQL
///  entry of TestDatabases.yaml, against a table the tests create and drop.
/// </summary>
unit Kitto.InsertCommandTests;

interface

uses
  DUnitX.TestFramework,
  EF.DB;

type
  [TestFixture]
  TKInsertCommandTests = class
  strict private
    const TABLE_NAME = 'kx_test_insert';
    const DATABASE_NAME = 'PostgreSQL';
  strict private
    FConnection: TEFDBConnection;
    FAuthenticator: TObject;
    FAccessController: TObject;
    FLastCommandText: string;
    procedure Execute(const ASQL: string);
    /// <summary>Adds a record with the given Id from the named view of
    /// InsertHome, the way the save handler does, and runs the insert that
    /// TKSQLBuilder builds for it.</summary>
    procedure InsertFromView(const AViewName, AId: string);
    /// <summary>The value of a column of the row with that Id, as text
    /// ('NULL' for a null).</summary>
    function ColumnOf(const AId, AColumnName: string): string;
  public
    [Setup]
    procedure Setup;
    [TearDown]
    procedure TearDown;

    [Test]
    procedure DefaultValuesOfFieldsNotInTheView_AreInserted;
    [Test]
    procedure StringFieldWithoutDefaultValue_IsLeftToTheDatabase;
    [Test]
    procedure CalculatedFieldsNotInTheView_AreNotInserted;
    [Test]
    procedure CalculatedFieldInTheView_IsNotInserted;
  end;

implementation

uses
  System.SysUtils
  , System.IOUtils
  , System.Variants
  , Data.DB
  , EF.Tree
  , Kitto.Config
  , Kitto.Metadata.Views
  , Kitto.Metadata.DataView
  , Kitto.Store
  , Kitto.SQL
  , Kitto.Auth
  , Kitto.AccessControl
  , Kitto.TestDB
  , Kitto.TestUtils
  ;

{ TKInsertCommandTests }

procedure TKInsertCommandTests.Setup;
var
  LWhyNot: string;
begin
  FLastCommandText := '';
  FAuthenticator := nil;
  FAccessController := nil;
  FConnection := TKTestDB.TryOpenConnection(DATABASE_NAME, LWhyNot);
  if not Assigned(FConnection) then
    Exit;

  TKConfig.AppHomePath := IncludeTrailingPathDelimiter(
    TPath.Combine(TKTestUtils.DataPath, 'InsertHome'));
  TKConfig.DestroyInstance;
  TKConfig.Instance;
  // As in Kitto.MasterDetailTests: a store asks every field IsAccessGranted,
  // which goes through these two. The null pair grants everything.
  FAuthenticator := TKNullAuthenticator.Create;
  TKAuthenticator.Current := TKNullAuthenticator(FAuthenticator);
  FAccessController := TKNullAccessController.Create;
  TKAccessController.Current := TKNullAccessController(FAccessController);

  try
    Execute('drop table ' + TABLE_NAME);
  except
    // Not there: nothing to drop.
  end;
  // Flag, Numero and Testo have no database default, so what they hold after
  // an insert can only come from the model. Nota has one.
  Execute('create table ' + TABLE_NAME + ' (' +
    'id varchar(20) not null primary key, ' +
    'nome varchar(40) not null, ' +
    'flag boolean, ' +
    'numero integer, ' +
    'testo varchar(40), ' +
    'nota varchar(40) default ''dal database'')');
end;

procedure TKInsertCommandTests.TearDown;
begin
  if Assigned(FConnection) then
  begin
    try
      Execute('drop table ' + TABLE_NAME);
    except
      // Leave the failure of the case itself as the one reported.
    end;
    FreeAndNil(FConnection);
  end;
  TKAuthenticator.Current := nil;
  TKAccessController.Current := nil;
  FreeAndNil(FAuthenticator);
  FreeAndNil(FAccessController);
  TKConfig.DestroyInstance;
end;

procedure TKInsertCommandTests.Execute(const ASQL: string);
var
  LCommand: TEFDBCommand;
begin
  LCommand := FConnection.CreateDBCommand;
  try
    LCommand.CommandText := ASQL;
    LCommand.Execute;
  finally
    LCommand.Free;
  end;
end;

procedure TKInsertCommandTests.InsertFromView(const AViewName, AId: string);
var
  LView: TKView;
  LTable: TKViewTable;
  LStore: TKViewTableStore;
  LRecord: TKViewTableRecord;
  LDefaults: TEFNode;
  LCommand: TEFDBCommand;
begin
  if not Assigned(FConnection) then
    Assert.Pass('SKIPPED: the PostgreSQL entry of TestDatabases.yaml is off or unreachable.');

  LView := TKConfig.Instance.Views.FindView(AViewName);
  Assert.IsTrue(LView is TKDataView, AViewName + ' is not a data view of InsertHome.');
  LTable := TKDataView(LView).MainTable;

  LStore := LTable.CreateStore;
  try
    // The same steps as the save handler: append, read the view table's
    // default values, then the values typed by the user.
    LRecord := LStore.Records.AppendAndInitialize;
    LDefaults := LTable.GetDefaultValues;
    try
      LRecord.ReadFromNode(LDefaults);
    finally
      FreeAndNil(LDefaults);
    end;
    LRecord.MarkAsNew;
    LRecord.FieldByName('Id').AsString := AId;
    LRecord.FieldByName('Nome').AsString := 'Nome ' + AId;

    LCommand := FConnection.CreateDBCommand;
    try
      TKSQLBuilder.CreateAndExecute(
        procedure (ABuilder: TKSQLBuilder)
        begin
          ABuilder.BuildInsertCommand(LCommand, LRecord);
        end);
      FLastCommandText := LCommand.CommandText;
      Assert.AreEqual(1, LCommand.Execute, 'The insert did not add one row.');
    finally
      LCommand.Free;
    end;
  finally
    LStore.Free;
  end;
end;

function TKInsertCommandTests.ColumnOf(const AId, AColumnName: string): string;
var
  LQuery: TEFDBQuery;
begin
  LQuery := FConnection.CreateDBQuery;
  try
    LQuery.CommandText := Format('select %s from %s where id = ''%s''',
      [AColumnName, TABLE_NAME, AId]);
    LQuery.Open;
    try
      Assert.IsFalse(LQuery.DataSet.IsEmpty, 'Row ' + AId + ' not found.');
      if LQuery.DataSet.Fields[0].IsNull then
        Result := 'NULL'
      else
        Result := LQuery.DataSet.Fields[0].AsString;
    finally
      LQuery.Close;
    end;
  finally
    LQuery.Free;
  end;
end;

procedure TKInsertCommandTests.DefaultValuesOfFieldsNotInTheView_AreInserted;
begin
  InsertFromView('KxInsDefaults', 'D1');
  Assert.AreEqual('True', ColumnOf('D1', 'flag'), 'Flag (Boolean, DefaultValue: True)');
  Assert.AreEqual('7', ColumnOf('D1', 'numero'), 'Numero (Integer, DefaultValue: 7)');
  Assert.AreEqual('dal modello', ColumnOf('D1', 'testo'), 'Testo (String, DefaultValue: dal modello)');
end;

procedure TKInsertCommandTests.StringFieldWithoutDefaultValue_IsLeftToTheDatabase;
begin
  InsertFromView('KxInsDefaults', 'D2');
  Assert.AreEqual('dal database', ColumnOf('D2', 'nota'),
    'Nota has no DefaultValue: the insert must not name it. Command: ' + FLastCommandText);
end;

procedure TKInsertCommandTests.CalculatedFieldsNotInTheView_AreNotInserted;
begin
  InsertFromView('KxInsCalculated', 'C1');
  Assert.AreEqual('Nome C1', ColumnOf('C1', 'nome'));
  Assert.IsFalse(FLastCommandText.ToLower.Contains('calc'),
    'A calculated field went into the insert: ' + FLastCommandText);
end;

procedure TKInsertCommandTests.CalculatedFieldInTheView_IsNotInserted;
begin
  InsertFromView('KxInsCalcInView', 'V1');
  Assert.AreEqual('Nome V1', ColumnOf('V1', 'nome'));
  Assert.IsFalse(FLastCommandText.ToLower.Contains('calc'),
    'A calculated field went into the insert: ' + FLastCommandText);
end;

initialization
  TDUnitX.RegisterTestFixture(TKInsertCommandTests);

end.
