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
///  The database authenticators against a real table of users, on every
///  database of TestDatabases.yaml: a table of its own (KX_TEST_USERS) with
///  the columns of KITTO_USERS, and the default commands pointed at it.
/// </summary>
unit Kitto.AuthDBTests;

interface

uses
  DUnitX.TestFramework,
  EF.DB,
  EF.Tree,
  Kitto.Auth.DB;

type
  /// <summary>A BCrypt authenticator on the test table and connection.</summary>
  TTestDBCryptAuthenticator = class(TKDBCryptAuthenticator)
  private
    FConnection: TEFDBConnection;
  protected
    procedure BeforeRegisterNewUser(const AParams: TEFNode); override;
    procedure AfterRegisterNewUser(const ADBConnection: TEFDBConnection; const AParams: TEFNode); override;
  public
    /// <summary>The password the registration would have mailed.</summary>
    RegisteredPassword: string;
    RefuseRegistration: Boolean;
    FailAfterRegistration: Boolean;
  public
    function GetDatabase: TEFDBConnection; override;
  public
    constructor CreateFor(const AConnection: TEFDBConnection; const ATableName: string);
    function Login(const AUserName, APassword: string): Boolean;
  end;

  [TestFixture]
  TKDBAuthenticatorDBTests = class
  strict private
    const TABLE_NAME = 'KX_TEST_USERS';
    var FConnection: TEFDBConnection;
    function OpenOrSkip(const ADatabaseName: string): TEFDBConnection;
    procedure Execute(const ASQL: string);
    procedure CreateTable(const ADatabaseName: string);
    function Value(const ASQL: string): Variant;
    function NewAuthenticator(const ADatabaseName: string): TTestDBCryptAuthenticator;
    procedure AddUser(const AUserName, AEmailAddress, ABCryptHash: string;
      const AMustChangePassword: Boolean; const AIsActive: Boolean = True);
    function StoredHash(const AUserName: string): string;
    function MustChangePassword(const AUserName: string): Boolean;
  public
    [Setup]
    procedure Setup;
    [TearDown]
    procedure TearDown;

    /// <summary>A weak hash is upgraded at login, and the user is not asked
    /// to change the password.</summary>
    [Test]
    [TestCase('MSSQL', 'MSSQL')]
    [TestCase('Firebird', 'Firebird')]
    [TestCase('PostgreSQL', 'PostgreSQL')]
    [TestCase('Oracle', 'Oracle')]
    procedure WeakHash_IsUpgradedAtLogin(const ADatabaseName: string);

    /// <summary>A provisional password with a weak hash stays provisional:
    /// the upgrade used to clear MUST_CHANGE_PASSWORD at its first use.</summary>
    [Test]
    [TestCase('MSSQL', 'MSSQL')]
    [TestCase('Firebird', 'Firebird')]
    [TestCase('PostgreSQL', 'PostgreSQL')]
    [TestCase('Oracle', 'Oracle')]
    procedure ProvisionalPassword_StaysProvisionalAfterLogin(const ADatabaseName: string);

    /// <summary>The provisional password opens the account, asks for a
    /// change, and the old password no longer works.</summary>
    [Test]
    [TestCase('MSSQL', 'MSSQL')]
    [TestCase('Firebird', 'Firebird')]
    [TestCase('PostgreSQL', 'PostgreSQL')]
    [TestCase('Oracle', 'Oracle')]
    procedure SetTemporaryPassword_ReplacesThePassword(const ADatabaseName: string);

    /// <summary>A user who is not active gets nothing: raises, password
    /// unchanged.</summary>
    [Test]
    [TestCase('MSSQL', 'MSSQL')]
    [TestCase('Firebird', 'Firebird')]
    [TestCase('PostgreSQL', 'PostgreSQL')]
    [TestCase('Oracle', 'Oracle')]
    procedure SetTemporaryPassword_RefusesAnInactiveUser(const ADatabaseName: string);

    /// <summary>In the caller's transaction: rolled back, the password does
    /// not change.</summary>
    [Test]
    [TestCase('MSSQL', 'MSSQL')]
    [TestCase('Firebird', 'Firebird')]
    [TestCase('PostgreSQL', 'PostgreSQL')]
    [TestCase('Oracle', 'Oracle')]
    procedure SetTemporaryPassword_RolledBack_LeavesThePassword(const ADatabaseName: string);

    /// <summary>The new user is active, with a provisional password that
    /// opens the account and asks for a change.</summary>
    [Test]
    [TestCase('MSSQL', 'MSSQL')]
    [TestCase('Firebird', 'Firebird')]
    [TestCase('PostgreSQL', 'PostgreSQL')]
    [TestCase('Oracle', 'Oracle')]
    procedure RegisterNewUser_WritesAProvisionalUser(const ADatabaseName: string);

    /// <summary>A user name already taken fails, and the user is untouched.</summary>
    [Test]
    [TestCase('MSSQL', 'MSSQL')]
    [TestCase('Firebird', 'Firebird')]
    [TestCase('PostgreSQL', 'PostgreSQL')]
    [TestCase('Oracle', 'Oracle')]
    procedure RegisterNewUser_TakenUserName_Fails(const ADatabaseName: string);

    /// <summary>Refused by BeforeRegisterNewUser, or failed in
    /// AfterRegisterNewUser (the e-mail): nothing is written.</summary>
    [Test]
    [TestCase('MSSQL', 'MSSQL')]
    [TestCase('Firebird', 'Firebird')]
    [TestCase('PostgreSQL', 'PostgreSQL')]
    [TestCase('Oracle', 'Oracle')]
    procedure RegisterNewUser_RefusedOrFailed_WritesNothing(const ADatabaseName: string);

    /// <summary>A parameter of the command other than the three standard
    /// ones takes the param of the same name; PASSWORD_HASH never does.</summary>
    [Test]
    [TestCase('MSSQL', 'MSSQL')]
    [TestCase('Firebird', 'Firebird')]
    [TestCase('PostgreSQL', 'PostgreSQL')]
    [TestCase('Oracle', 'Oracle')]
    procedure RegisterNewUser_ExtraParam_FillsTheCommand(const ADatabaseName: string);
  end;

implementation

uses
  System.SysUtils,
  System.Variants,
  Data.DB,
  Kitto.Types,
  Kitto.BCrypt,
  Kitto.TestDB;

{ TTestDBCryptAuthenticator }

constructor TTestDBCryptAuthenticator.CreateFor(const AConnection: TEFDBConnection;
  const ATableName: string);

  function OnTable(const ACommandText: string): string;
  begin
    Result := StringReplace(ACommandText, 'KITTO_USERS', ATableName, [rfReplaceAll]);
  end;

begin
  inherited Create;
  FConnection := AConnection;
  Config.SetBoolean('IsClearPassword', False);
  Config.SetString('ReadUserCommandText', OnTable(DEFAULT_BCRYPT_READUSERCOMMANDTEXT));
  Config.SetString('SetPasswordCommandText', OnTable(DEFAULT_BCRYPT_SETPASSWORDCOMMANDTEXT));
  Config.SetString('ResetPasswordCommandText', OnTable(DEFAULT_BCRYPT_RESETPASSWORDCOMMANDTEXT));
  Config.SetString('SetTemporaryPasswordCommandText', OnTable(DEFAULT_BCRYPT_SETTEMPORARYPASSWORDCOMMANDTEXT));
  Config.SetString('RegisterNewUserCommandText', OnTable(DEFAULT_BCRYPT_REGISTERNEWUSERCOMMANDTEXT));
  Config.SetString('BCryptCostValue', '10');
end;

function TTestDBCryptAuthenticator.GetDatabase: TEFDBConnection;
begin
  Result := FConnection;
end;

procedure TTestDBCryptAuthenticator.BeforeRegisterNewUser(const AParams: TEFNode);
begin
  if RefuseRegistration then
    raise EKRegistrationRefused.Create('Refused by the application.');
end;

procedure TTestDBCryptAuthenticator.AfterRegisterNewUser(const ADBConnection: TEFDBConnection;
  const AParams: TEFNode);
begin
  // Not the queue: the test reads the password from here.
  RegisteredPassword := AParams.GetString('Password');
  if FailAfterRegistration then
    raise Exception.Create('The e-mail could not be queued.');
end;

function TTestDBCryptAuthenticator.Login(const AUserName, APassword: string): Boolean;
var
  LAuthData: TEFNode;
begin
  LAuthData := TEFNode.Create;
  try
    LAuthData.SetString('UserName', AUserName);
    LAuthData.SetString('Password', APassword);
    Result := InternalAuthenticate(LAuthData);
  finally
    LAuthData.Free;
  end;
end;

{ TKDBAuthenticatorDBTests }

procedure TKDBAuthenticatorDBTests.Setup;
begin
  FConnection := nil;
end;

procedure TKDBAuthenticatorDBTests.TearDown;
begin
  if Assigned(FConnection) then
  begin
    // Firebird keeps it: see CreateTable.
    if not (FConnection.DBEngineType is TEFFirebirdDBEngineType) then
    try
      if FConnection.DBEngineType is TEFOracleDBEngineType then
        Execute('drop table ' + TABLE_NAME + ' purge')
      else
        Execute('drop table ' + TABLE_NAME);
    except
      // Not there.
    end;
    FreeAndNil(FConnection);
  end;
end;

function TKDBAuthenticatorDBTests.OpenOrSkip(const ADatabaseName: string): TEFDBConnection;
var
  LWhyNot: string;
begin
  Result := TKTestDB.TryOpenConnection(ADatabaseName, LWhyNot);
  if Result = nil then
  begin
    if LWhyNot = '' then
      LWhyNot := Format('%s is not declared in TestDatabases.yaml.', [ADatabaseName]);
    Assert.Pass('SKIPPED: ' + LWhyNot);
  end;
end;

procedure TKDBAuthenticatorDBTests.Execute(const ASQL: string);
var
  LCommand: TEFDBCommand;
begin
  FConnection.StartTransaction;
  try
    LCommand := FConnection.CreateDBCommand;
    try
      LCommand.CommandText := ASQL;
      LCommand.Execute;
    finally
      LCommand.Free;
    end;
    FConnection.CommitTransaction;
  except
    FConnection.RollbackTransaction;
    raise;
  end;
end;

procedure TKDBAuthenticatorDBTests.CreateTable(const ADatabaseName: string);
var
  LBool: string;
begin
  // IS_ACTIVE and MUST_CHANGE_PASSWORD as the scripts of KITTO_USERS declare
  // them: the %DB.TRUE% of the default commands matches either.
  if SameText(ADatabaseName, 'MSSQL') then
    LBool := 'bit'
  else if SameText(ADatabaseName, 'Oracle') then
    LBool := 'number(1)'
  else
    LBool := 'boolean';
  // Firebird: the pooled connections keep the metadata of the table, so it
  // is created once and then only emptied.
  if FConnection.DBEngineType is TEFFirebirdDBEngineType then
  try
    Execute('delete from ' + TABLE_NAME);
    Exit;
  except
    // Not there yet: create it.
  end
  else
  try
    if FConnection.DBEngineType is TEFOracleDBEngineType then
      Execute('drop table ' + TABLE_NAME + ' purge')
    else
      Execute('drop table ' + TABLE_NAME);
  except
    // Not there.
  end;
  Execute('create table ' + TABLE_NAME + ' (' +
    'USER_NAME varchar(100) not null, ' +
    'PASSWORD_HASH varchar(100), ' +
    'PASSWORD_B_HASH varchar(100), ' +
    'EMAIL_ADDRESS varchar(200), ' +
    'IS_ACTIVE ' + LBool + ' not null, ' +
    'MUST_CHANGE_PASSWORD ' + LBool + ' not null, ' +
    'constraint PK_' + TABLE_NAME + ' primary key (USER_NAME))');
end;

function TKDBAuthenticatorDBTests.Value(const ASQL: string): Variant;
var
  LQuery: TEFDBQuery;
begin
  LQuery := FConnection.CreateDBQuery;
  try
    LQuery.CommandText := ASQL;
    LQuery.Open;
    try
      if LQuery.DataSet.IsEmpty then
        Result := Null
      else
        Result := LQuery.DataSet.Fields[0].Value;
    finally
      LQuery.Close;
    end;
  finally
    LQuery.Free;
  end;
end;

function TKDBAuthenticatorDBTests.NewAuthenticator(const ADatabaseName: string): TTestDBCryptAuthenticator;
begin
  FConnection := OpenOrSkip(ADatabaseName);
  CreateTable(ADatabaseName);
  Result := TTestDBCryptAuthenticator.CreateFor(FConnection, TABLE_NAME);
end;

procedure TKDBAuthenticatorDBTests.AddUser(const AUserName, AEmailAddress,
  ABCryptHash: string; const AMustChangePassword: Boolean; const AIsActive: Boolean);
const
  FLAGS: array[Boolean] of string = ('%DB.FALSE%', '%DB.TRUE%');
begin
  Execute('insert into ' + TABLE_NAME +
    ' (USER_NAME, PASSWORD_B_HASH, EMAIL_ADDRESS, IS_ACTIVE, MUST_CHANGE_PASSWORD) values (''' +
    AUserName + ''', ''' + ABCryptHash + ''', ''' + AEmailAddress + ''', ' +
    FLAGS[AIsActive] + ', ' + FLAGS[AMustChangePassword] + ')');
end;

function TKDBAuthenticatorDBTests.StoredHash(const AUserName: string): string;
begin
  Result := VarToStr(Value('select PASSWORD_B_HASH from ' + TABLE_NAME +
    ' where USER_NAME = ''' + AUserName + ''''));
end;

function TKDBAuthenticatorDBTests.MustChangePassword(const AUserName: string): Boolean;
var
  LValue: Variant;
begin
  LValue := Value('select MUST_CHANGE_PASSWORD from ' + TABLE_NAME +
    ' where USER_NAME = ''' + AUserName + '''');
  if VarIsType(LValue, varBoolean) then
    Result := Boolean(LValue)
  else
    Result := StrToIntDef(VarToStr(LValue), 0) <> 0;
end;

procedure TKDBAuthenticatorDBTests.WeakHash_IsUpgradedAtLogin(const ADatabaseName: string);
var
  LAuth: TTestDBCryptAuthenticator;
  LWeakHash: string;
begin
  LAuth := NewAuthenticator(ADatabaseName);
  try
    // Cost 4 hashes in no time: BCrypt always asks to hash it again.
    LWeakHash := TBCrypt.HashPassword('Correct-Horse-9', 4);
    AddUser('mario', 'mario@example.com', LWeakHash, False);
    Assert.IsTrue(LAuth.Login('mario', 'Correct-Horse-9'), 'login');
    Assert.AreNotEqual(LWeakHash, StoredHash('mario'), 'hash upgraded');
    Assert.IsTrue(LAuth.Login('mario', 'Correct-Horse-9'), 'login with the upgraded hash');
    Assert.IsFalse(MustChangePassword('mario'), 'no change asked');
  finally
    LAuth.Free;
  end;
end;

procedure TKDBAuthenticatorDBTests.ProvisionalPassword_StaysProvisionalAfterLogin(const ADatabaseName: string);
var
  LAuth: TTestDBCryptAuthenticator;
  LWeakHash: string;
begin
  LAuth := NewAuthenticator(ADatabaseName);
  try
    LWeakHash := TBCrypt.HashPassword('Provisional-7x', 4);
    AddUser('anna', 'anna@example.com', LWeakHash, True);
    Assert.IsTrue(LAuth.Login('anna', 'Provisional-7x'), 'login');
    Assert.IsTrue(MustChangePassword('anna'), 'still to be changed');
    Assert.AreEqual(LWeakHash, StoredHash('anna'), 'hash left as it was');
    Assert.IsTrue(LAuth.Login('anna', 'Provisional-7x'), 'second login');
    Assert.IsTrue(MustChangePassword('anna'), 'still to be changed after the second login');
  finally
    LAuth.Free;
  end;
end;

procedure TKDBAuthenticatorDBTests.SetTemporaryPassword_ReplacesThePassword(const ADatabaseName: string);
var
  LAuth: TTestDBCryptAuthenticator;
  LPassword: string;
begin
  LAuth := NewAuthenticator(ADatabaseName);
  try
    AddUser('mario', 'mario@example.com', TBCrypt.HashPassword('Old-Password-1', 10), False);
    LPassword := LAuth.SetTemporaryPassword('mario');
    Assert.AreEqual(12, Length(LPassword), 'twelve characters');
    Assert.IsTrue(MustChangePassword('mario'), 'to be changed');
    Assert.IsFalse(LAuth.Login('mario', 'Old-Password-1'), 'the old password no longer works');
    Assert.IsTrue(LAuth.Login('mario', LPassword), 'the provisional one does');
    Assert.IsTrue(MustChangePassword('mario'), 'still to be changed after the login');
  finally
    LAuth.Free;
  end;
end;

procedure TKDBAuthenticatorDBTests.SetTemporaryPassword_RefusesAnInactiveUser(const ADatabaseName: string);
var
  LAuth: TTestDBCryptAuthenticator;
  LHash: string;
begin
  LAuth := NewAuthenticator(ADatabaseName);
  try
    LHash := TBCrypt.HashPassword('Old-Password-1', 10);
    AddUser('gone', 'gone@example.com', LHash, False, False);
    Assert.WillRaiseDescendant(
      procedure
      begin
        LAuth.SetTemporaryPassword('gone');
      end, Exception, 'inactive');
    Assert.WillRaiseDescendant(
      procedure
      begin
        LAuth.SetTemporaryPassword('nobody');
      end, Exception, 'unknown');
    Assert.AreEqual(LHash, StoredHash('gone'), 'password unchanged');
    Assert.IsFalse(MustChangePassword('gone'), 'flag unchanged');
  finally
    LAuth.Free;
  end;
end;

procedure TKDBAuthenticatorDBTests.SetTemporaryPassword_RolledBack_LeavesThePassword(const ADatabaseName: string);
var
  LAuth: TTestDBCryptAuthenticator;
  LHash: string;
begin
  LAuth := NewAuthenticator(ADatabaseName);
  try
    LHash := TBCrypt.HashPassword('Old-Password-1', 10);
    AddUser('anna', 'anna@example.com', LHash, False);
    FConnection.StartTransaction;
    LAuth.SetTemporaryPassword('anna', FConnection);
    // The message with the password could not be queued.
    FConnection.RollbackTransaction;
    Assert.AreEqual(LHash, StoredHash('anna'), 'password unchanged');
    Assert.IsFalse(MustChangePassword('anna'), 'flag unchanged');
  finally
    LAuth.Free;
  end;
end;

function RegistrationParams(const AUserName, AEmailAddress: string): TEFNode;
begin
  Result := TEFNode.Create;
  Result.SetString('UserName', AUserName);
  Result.SetString('EmailAddress', AEmailAddress);
end;

procedure TKDBAuthenticatorDBTests.RegisterNewUser_WritesAProvisionalUser(const ADatabaseName: string);
var
  LAuth: TTestDBCryptAuthenticator;
  LParams: TEFNode;
begin
  LAuth := NewAuthenticator(ADatabaseName);
  LParams := RegistrationParams(' nuovo ', 'nuovo@example.com');
  try
    LAuth.RegisterNewUser(LParams);
    Assert.AreEqual(12, Length(LAuth.RegisteredPassword), 'password generated');
    Assert.IsTrue(MustChangePassword('nuovo'), 'user name trimmed, to be changed');
    Assert.IsTrue(LAuth.Login('nuovo', LAuth.RegisteredPassword), 'it opens the account');
  finally
    LParams.Free;
    LAuth.Free;
  end;
end;

procedure TKDBAuthenticatorDBTests.RegisterNewUser_TakenUserName_Fails(const ADatabaseName: string);
var
  LAuth: TTestDBCryptAuthenticator;
  LParams: TEFNode;
  LHash: string;
begin
  LAuth := NewAuthenticator(ADatabaseName);
  LParams := RegistrationParams('mario', 'other@example.com');
  try
    LHash := TBCrypt.HashPassword('Old-Password-1', 10);
    AddUser('mario', 'mario@example.com', LHash, False);
    Assert.WillRaiseAny(
      procedure
      begin
        LAuth.RegisterNewUser(LParams);
      end, 'taken');
    Assert.AreEqual(LHash, StoredHash('mario'), 'password unchanged');
    Assert.AreEqual(1, Integer(Value('select count(*) from ' + TABLE_NAME)), 'one user');
  finally
    LParams.Free;
    LAuth.Free;
  end;
end;

procedure TKDBAuthenticatorDBTests.RegisterNewUser_RefusedOrFailed_WritesNothing(const ADatabaseName: string);
var
  LAuth: TTestDBCryptAuthenticator;
  LParams: TEFNode;
begin
  LAuth := NewAuthenticator(ADatabaseName);
  LParams := RegistrationParams('anna', 'anna@example.com');
  try
    LAuth.RefuseRegistration := True;
    Assert.WillRaise(
      procedure
      begin
        LAuth.RegisterNewUser(LParams);
      end, EKRegistrationRefused, 'refused');
    LAuth.RefuseRegistration := False;
    LAuth.FailAfterRegistration := True;
    Assert.WillRaiseAny(
      procedure
      begin
        LAuth.RegisterNewUser(LParams);
      end, 'failed');
    Assert.AreEqual(0, Integer(Value('select count(*) from ' + TABLE_NAME)), 'no user');
  finally
    LParams.Free;
    LAuth.Free;
  end;
end;

procedure TKDBAuthenticatorDBTests.RegisterNewUser_ExtraParam_FillsTheCommand(const ADatabaseName: string);
var
  LAuth: TTestDBCryptAuthenticator;
  LParams: TEFNode;
begin
  LAuth := NewAuthenticator(ADatabaseName);
  LParams := RegistrationParams('luca', 'luca@example.com');
  try
    // PASSWORD_HASH (the old column) carries the extra field NOTE here.
    LAuth.Config.SetString('RegisterNewUserCommandText', 'insert into ' + TABLE_NAME +
      ' (USER_NAME, PASSWORD_B_HASH, PASSWORD_HASH, IS_ACTIVE, MUST_CHANGE_PASSWORD, EMAIL_ADDRESS)' +
      ' values (:USER_NAME, :PASSWORD_HASH, :NOTE, %DB.TRUE%, %DB.TRUE%, :EMAIL_ADDRESS)');
    LParams.SetString('NOTE', 'from the form');
    LParams.SetString('PASSWORD_HASH', 'chosen by the caller');
    LAuth.RegisterNewUser(LParams);
    Assert.AreEqual('from the form', string(Value('select PASSWORD_HASH from ' + TABLE_NAME)), 'NOTE');
    Assert.IsTrue(LAuth.Login('luca', LAuth.RegisteredPassword), 'the hash is the generated one');
  finally
    LParams.Free;
    LAuth.Free;
  end;
end;

initialization
  TDUnitX.RegisterTestFixture(TKDBAuthenticatorDBTests);

end.
