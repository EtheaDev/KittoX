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
///  The queue of outbound messages (Kitto.OutboundMessages), on every database
///  of TestDatabases.yaml: a table of its own (KX_TEST_OUTBOX) is created and
///  dropped by each test, and the messages are written to a temporary folder
///  (DeliveryMode Folder).
/// </summary>
unit Kitto.OutboundMessagesTests;

interface

uses
  DUnitX.TestFramework,
  EF.DB,
  Kitto.OutboundMessages;

type
  [TestFixture]
  TKXOutboxTextTests = class
  public
    [Test]
    procedure LooksLikeHtml_TellsTagsFromText;
    [Test]
    procedure HtmlToPlainText_KeepsLinesAndDecodes;
    [Test]
    procedure MimeTypeOf_CommonTypesFromItsOwnTable;
  end;

  [TestFixture]
  TKXOutboxTests = class
  strict private
    const TABLE_NAME = 'KX_TEST_OUTBOX';
    var FConnection: TEFDBConnection;
    FFolder: string;
    function OpenOrSkip(const ADatabaseName: string): TEFDBConnection;
    procedure Execute(const AConnection: TEFDBConnection; const ASQL: string);
    procedure CreateTable(const AConnection: TEFDBConnection; const ADatabaseName: string);
    function DropTable(const AConnection: TEFDBConnection): Boolean;
    function Settings: TKXOutboxSettings;
    function NewOutbox(const ADatabaseName: string): TKXOutbox;
    function Value(const ASQL: string): Variant;
    procedure MakeDue(const AId: string);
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
    procedure Email_IsSentToTheFolder(const ADatabaseName: string);

    [Test]
    [TestCase('MSSQL', 'MSSQL')]
    [TestCase('Firebird', 'Firebird')]
    [TestCase('PostgreSQL', 'PostgreSQL')]
    [TestCase('Oracle', 'Oracle')]
    procedure RolledBackTransaction_LeavesNoMessage(const ADatabaseName: string);

    [Test]
    [TestCase('MSSQL', 'MSSQL')]
    [TestCase('Firebird', 'Firebird')]
    [TestCase('PostgreSQL', 'PostgreSQL')]
    [TestCase('Oracle', 'Oracle')]
    procedure NoRecipient_QueuesNothing(const ADatabaseName: string);

    [Test]
    [TestCase('MSSQL', 'MSSQL')]
    [TestCase('Firebird', 'Firebird')]
    [TestCase('PostgreSQL', 'PostgreSQL')]
    [TestCase('Oracle', 'Oracle')]
    procedure Confidential_LosesItsTextOnceSent(const ADatabaseName: string);

    [Test]
    [TestCase('MSSQL', 'MSSQL')]
    [TestCase('Firebird', 'Firebird')]
    [TestCase('PostgreSQL', 'PostgreSQL')]
    [TestCase('Oracle', 'Oracle')]
    procedure FailedAttempts_WaitLongerThenGiveUp(const ADatabaseName: string);

    [Test]
    [TestCase('MSSQL', 'MSSQL')]
    [TestCase('Firebird', 'Firebird')]
    [TestCase('PostgreSQL', 'PostgreSQL')]
    [TestCase('Oracle', 'Oracle')]
    procedure Retry_OnlyFromFailed(const ADatabaseName: string);

    [Test]
    [TestCase('MSSQL', 'MSSQL')]
    [TestCase('Firebird', 'Firebird')]
    [TestCase('PostgreSQL', 'PostgreSQL')]
    [TestCase('Oracle', 'Oracle')]
    procedure Cancel_OnlyFromQueuedOrFailed(const ADatabaseName: string);

    [Test]
    [TestCase('MSSQL', 'MSSQL')]
    [TestCase('Firebird', 'Firebird')]
    [TestCase('PostgreSQL', 'PostgreSQL')]
    [TestCase('Oracle', 'Oracle')]
    procedure NotBefore_IsRespected(const ADatabaseName: string);

    [Test]
    [TestCase('MSSQL', 'MSSQL')]
    [TestCase('Firebird', 'Firebird')]
    [TestCase('PostgreSQL', 'PostgreSQL')]
    [TestCase('Oracle', 'Oracle')]
    procedure SMS_IsWrittenToTheFolder(const ADatabaseName: string);

    [Test]
    [TestCase('MSSQL', 'MSSQL')]
    [TestCase('Firebird', 'Firebird')]
    [TestCase('PostgreSQL', 'PostgreSQL')]
    [TestCase('Oracle', 'Oracle')]
    procedure TwoSenders_SendEachMessageOnce(const ADatabaseName: string);
    [Test]
    [TestCase('MSSQL', 'MSSQL')]
    [TestCase('Firebird', 'Firebird')]
    [TestCase('PostgreSQL', 'PostgreSQL')]
    [TestCase('Oracle', 'Oracle')]
    procedure AfterDeliver_IsCalledOnceSent(const ADatabaseName: string);
    [Test]
    [TestCase('MSSQL', 'MSSQL')]
    [TestCase('Firebird', 'Firebird')]
    [TestCase('PostgreSQL', 'PostgreSQL')]
    [TestCase('Oracle', 'Oracle')]
    procedure AfterGiveUp_IsCalledAtTheLastAttemptOnly(const ADatabaseName: string);
    [Test]
    [TestCase('MSSQL', 'MSSQL')]
    [TestCase('Firebird', 'Firebird')]
    [TestCase('PostgreSQL', 'PostgreSQL')]
    [TestCase('Oracle', 'Oracle')]
    procedure MissingAttachment_FailsOrIsSkipped(const ADatabaseName: string);
    [Test]
    procedure BodyStyle_WrapsTheHtmlBody;
    [Test]
    [TestCase('MSSQL', 'MSSQL')]
    [TestCase('Firebird', 'Firebird')]
    [TestCase('PostgreSQL', 'PostgreSQL')]
    [TestCase('Oracle', 'Oracle')]
    procedure ProcessAll_EveryDatabaseOfTheApplication(const ADatabaseName: string);
    [Test]
    procedure RunInDatabase_TheThreadDatabaseThenBack;
  end;

implementation

uses
  {$IFDEF MSWINDOWS}
  Winapi.ActiveX,
  {$ENDIF}
  System.SysUtils,
  System.Classes,
  System.Variants,
  System.IOUtils,
  System.SyncObjs,
  System.Generics.Collections,
  Data.DB,
  IdMessage,
  IdText,
  EF.Tree,
  Kitto.Config,
  Kitto.Config.Email,
  Kitto.TestDB,
  Kitto.TestUtils;

procedure TKXOutboxTests.ProcessAll_EveryDatabaseOfTheApplication(const ADatabaseName: string);
var
  LOutbox: TKXOutbox;
  LId, LSeen: string;
  LNode: TEFNode;
  LTenant: string;
begin
  // One pool per database name, for the whole process: a name per engine.
  LTenant := 'KX_TENANT_' + ADatabaseName;
  LOutbox := NewOutbox(ADatabaseName);
  try
    LId := LOutbox.Enqueue(TKXOutboundMessage.Email('anna@example.com', 'Tenant', 'Hello'));
  finally
    LOutbox.Free;
  end;
  TKConfig.AppHomePath := IncludeTrailingPathDelimiter(TPath.Combine(TKTestUtils.DataPath, 'ChatAppHome'));
  TKConfig.DestroyInstance;
  try
    // A tenant database the application knows of only at run time.
    LNode := TKConfig.Instance.Config.GetNode('Databases/' + LTenant, True);
    LNode.Assign(TKTestDB.Node(ADatabaseName));
    LNode.Name := LTenant;
    TKConfig.Instance.Config.SetString('OutboundMessages/TableName', TABLE_NAME);
    TKConfig.Instance.Config.SetString('OutboundMessages/DeliveryMode', KX_OUTBOX_DELIVERY_FOLDER);
    TKConfig.Instance.Config.SetString('OutboundMessages/Folder', FFolder);
    LSeen := '';
    TKXOutbox.BeforeProcessHandler :=
      procedure(const ADatabase: TEFDBConnection)
      begin
        LSeen := LSeen + TKConfig.Instance.DatabaseName + ';';
      end;
    TKXOutbox.DatabasesHandler :=
      procedure(var ANames: TArray<string>)
      begin
        // The first one does not exist: logged, the second one goes on.
        ANames := ['KX_NO_SUCH_DATABASE', LTenant];
      end;
    Assert.AreEqual(1, TKXOutbox.ProcessAll, 'the message of the tenant');
    Assert.AreEqual(LTenant + ';', LSeen, 'processed in the tenant database');
    Assert.IsTrue(TFile.Exists(TPath.Combine(FFolder, LId + '.eml')), '.eml written');
    Assert.AreEqual(KX_OUTBOX_SENT, string(Value('select STATUS from ' + TABLE_NAME + ' where ID = ''' + LId + '''')));
  finally
    TKXOutbox.DatabasesHandler := nil;
    TKXOutbox.BeforeProcessHandler := nil;
    TKConfig.DestroyInstance;
  end;
end;

procedure TKXOutboxTests.RunInDatabase_TheThreadDatabaseThenBack;
var
  LDefault, LInside, LNested, LAfterNested: string;
begin
  TKConfig.AppHomePath := IncludeTrailingPathDelimiter(TPath.Combine(TKTestUtils.DataPath, 'ChatAppHome'));
  TKConfig.DestroyInstance;
  try
    LDefault := TKConfig.Instance.DatabaseName;
    TKConfig.RunInDatabase('KX_T1',
      procedure
      begin
        LInside := TKConfig.Instance.DatabaseName;
        TKConfig.RunInDatabase('KX_T2',
          procedure
          begin
            LNested := TKConfig.Instance.DatabaseName;
          end);
        LAfterNested := TKConfig.Instance.DatabaseName;
      end);
    Assert.AreEqual('KX_T1', LInside);
    Assert.AreEqual('KX_T2', LNested);
    Assert.AreEqual('KX_T1', LAfterNested, 'back from the nested call');
    Assert.AreEqual(LDefault, TKConfig.Instance.DatabaseName, 'back after the call');
    Assert.WillRaise(
      procedure
      begin
        TKConfig.RunInDatabase('KX_T1',
          procedure
          begin
            raise Exception.Create('boom');
          end);
      end, Exception);
    Assert.AreEqual(LDefault, TKConfig.Instance.DatabaseName, 'back after an exception');
  finally
    TKConfig.DestroyInstance;
  end;
end;

{ TKXOutboxTextTests }

procedure TKXOutboxTextTests.LooksLikeHtml_TellsTagsFromText;
begin
  Assert.IsTrue(KXLooksLikeHtml('Hello<br>world'), 'br');
  Assert.IsTrue(KXLooksLikeHtml('<p class="x">Hello</p>'), 'p with attributes');
  Assert.IsFalse(KXLooksLikeHtml('a < b and c > d'), 'comparison');
  Assert.IsFalse(KXLooksLikeHtml('Write to <info@example.com>'), 'address');
end;

procedure TKXOutboxTextTests.HtmlToPlainText_KeepsLinesAndDecodes;
begin
  Assert.AreEqual('Hello' + sLineBreak + 'Città & co.' + sLineBreak + 'Bye',
    KXHtmlToPlainText('<p>Hello<br/>Citt&agrave; &amp; co.</p><p>Bye</p>'));
  Assert.AreEqual('- one' + sLineBreak + '- two',
    KXHtmlToPlainText('<ul><li>one</li><li>two</li></ul>'));
end;

procedure TKXOutboxTextTests.MimeTypeOf_CommonTypesFromItsOwnTable;
begin
  // Not what the registry of the machine says (image/pjpeg on some).
  Assert.AreEqual('image/jpeg', KXMimeTypeOf('C:\photos\leak.JPG'), 'jpg');
  Assert.AreEqual('application/pdf', KXMimeTypeOf('minutes.pdf'), 'pdf');
  Assert.AreEqual('image/webp', KXMimeTypeOf('a.webp'), 'webp');
  Assert.AreEqual('image/heic', KXMimeTypeOf('a.heic'), 'heic');
  Assert.AreNotEqual('', KXMimeTypeOf('a.unknownextension'), 'unknown: still a type');
end;

{ TKXOutboxTests }

procedure TKXOutboxTests.Setup;
begin
  FConnection := nil;
  FFolder := TKTestUtils.CreateTempPath;
  TKXOutbox.BeforeProcessHandler := nil;
  TKXOutbox.BuildEmailHandler := nil;
  TKXOutbox.DeliverHandler := nil;
end;

procedure TKXOutboxTests.TearDown;
begin
  if Assigned(FConnection) then
  begin
    // Firebird keeps it: see CreateTable.
    if not (FConnection.DBEngineType is TEFFirebirdDBEngineType) then
      DropTable(FConnection);
    FreeAndNil(FConnection);
  end;
  TKTestUtils.RemoveTempPath(FFolder);
end;

function TKXOutboxTests.OpenOrSkip(const ADatabaseName: string): TEFDBConnection;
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

procedure TKXOutboxTests.Execute(const AConnection: TEFDBConnection; const ASQL: string);
var
  LCommand: TEFDBCommand;
begin
  AConnection.StartTransaction;
  try
    LCommand := AConnection.CreateDBCommand;
    try
      LCommand.CommandText := ASQL;
      LCommand.Execute;
    finally
      LCommand.Free;
    end;
    AConnection.CommitTransaction;
  except
    AConnection.RollbackTransaction;
    raise;
  end;
end;

function TKXOutboxTests.DropTable(const AConnection: TEFDBConnection): Boolean;
begin
  try
    if AConnection.DBEngineType is TEFOracleDBEngineType then
      Execute(AConnection, 'drop table ' + TABLE_NAME + ' purge')
    else
      Execute(AConnection, 'drop table ' + TABLE_NAME);
    Result := True;
  except
    // Not there, or (Firebird) still in use by a pooled connection.
    Result := False;
  end;
end;

procedure TKXOutboxTests.CreateTable(const AConnection: TEFDBConnection; const ADatabaseName: string);
var
  LVarChar, LText, LTimestamp, LInt, LSmallInt: string;
begin
  // The DDL of the documentation, one dialect per database.
  if SameText(ADatabaseName, 'MSSQL') then
  begin
    LVarChar := 'nvarchar'; LText := 'nvarchar(max)'; LTimestamp := 'datetime2';
    LInt := 'int'; LSmallInt := 'smallint';
  end
  else if SameText(ADatabaseName, 'Oracle') then
  begin
    LVarChar := 'nvarchar2'; LText := 'nclob'; LTimestamp := 'timestamp';
    LInt := 'number(10)'; LSmallInt := 'number(5)';
  end
  else if SameText(ADatabaseName, 'Firebird') then
  begin
    LVarChar := 'varchar'; LText := 'blob sub_type text'; LTimestamp := 'timestamp';
    LInt := 'integer'; LSmallInt := 'smallint';
  end
  else
  begin
    LVarChar := 'varchar'; LText := 'text'; LTimestamp := 'timestamp';
    LInt := 'integer'; LSmallInt := 'smallint';
  end;
  // Firebird: the pooled connections keep the metadata of the table, so it
  // is created once and then only emptied (a table dropped and created again
  // is "not defined" for them, and one in use cannot be dropped).
  if AConnection.DBEngineType is TEFFirebirdDBEngineType then
  try
    Execute(AConnection, 'delete from ' + TABLE_NAME);
    Exit;
  except
    // Not there yet: create it.
  end
  else
    DropTable(AConnection);
  Execute(AConnection, 'create table ' + TABLE_NAME + ' (' +
    'ID varchar(32) not null, ' +
    'CREATED_AT ' + LTimestamp + ' not null, ' +
    'CHANNEL varchar(10) not null, ' +
    'MESSAGE_TYPE ' + LVarChar + '(50), ' +
    'REFERENCE_ID ' + LVarChar + '(100), ' +
    'ACCOUNT_NAME ' + LVarChar + '(50), ' +
    'RECIPIENT ' + LVarChar + '(320) not null, ' +
    'RECIPIENT_NAME ' + LVarChar + '(200), ' +
    'SUBJECT ' + LVarChar + '(200), ' +
    'BODY ' + LText + ', ' +
    'ATTACHMENT_PATH ' + LVarChar + '(1000), ' +
    'ATTACHMENT_NAME ' + LVarChar + '(200), ' +
    'IS_CONFIDENTIAL ' + LSmallInt + ' default 0 not null, ' +
    'STATUS varchar(10) not null, ' +
    'ATTEMPTS ' + LInt + ' default 0 not null, ' +
    'NEXT_ATTEMPT_AT ' + LTimestamp + ' not null, ' +
    'LOCKED_UNTIL ' + LTimestamp + ', ' +
    'SENT_AT ' + LTimestamp + ', ' +
    'LAST_ERROR ' + LVarChar + '(1000), ' +
    'constraint PK_' + TABLE_NAME + ' primary key (ID))');
  Execute(AConnection, 'create index IX_' + TABLE_NAME + '_DUE on ' + TABLE_NAME + ' (STATUS, NEXT_ATTEMPT_AT)');
end;

function TKXOutboxTests.Settings: TKXOutboxSettings;
begin
  Result := Default(TKXOutboxSettings);
  Result.TableName := TABLE_NAME;
  Result.DeliveryMode := KX_OUTBOX_DELIVERY_FOLDER;
  Result.Folder := FFolder;
  Result.MaxAttempts := 5;
  Result.DefaultSender := 'Test Application <noreply@example.com>';
end;

function TKXOutboxTests.NewOutbox(const ADatabaseName: string): TKXOutbox;
begin
  FConnection := OpenOrSkip(ADatabaseName);
  CreateTable(FConnection, ADatabaseName);
  Result := TKXOutbox.Create(FConnection, Settings);
end;

function TKXOutboxTests.Value(const ASQL: string): Variant;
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

procedure TKXOutboxTests.MakeDue(const AId: string);
begin
  // The wait before the next attempt, skipped.
  Execute(FConnection, 'update ' + TABLE_NAME + ' set NEXT_ATTEMPT_AT = CREATED_AT where ID = ''' + AId + '''');
end;

procedure TKXOutboxTests.Email_IsSentToTheFolder(const ADatabaseName: string);
var
  LOutbox: TKXOutbox;
  LMessage: TKXOutboundMessage;
  LId, LAttachment, LEml: string;
begin
  LOutbox := NewOutbox(ADatabaseName);
  try
    LAttachment := TPath.Combine(FFolder, 'source.pdf');
    TFile.WriteAllText(LAttachment, '%PDF-1.4 test');
    LMessage := TKXOutboundMessage.Email('mario.rossi@example.com', 'Your invoice', '<p>Hello <b>Mario</b>,<br>here it is.</p>');
    LMessage.RecipientName := 'Mario Rossi';
    LMessage.MessageType := 'INVOICE';
    LMessage.ReferenceId := 'INV-1';
    LMessage.AttachmentPath := LAttachment;
    LMessage.AttachmentName := 'Invoice 1.pdf';
    LId := LOutbox.Enqueue(LMessage);
    Assert.AreEqual(KX_OUTBOX_QUEUED, LOutbox.GetStatus(LId), 'queued');

    Assert.AreEqual(1, LOutbox.ProcessQueue, 'one message sent');
    Assert.AreEqual(KX_OUTBOX_SENT, LOutbox.GetStatus(LId), 'sent');
    Assert.AreEqual(1, Integer(Value('select ATTEMPTS from ' + TABLE_NAME + ' where ID = ''' + LId + '''')), 'attempts');
    Assert.IsFalse(VarIsNull(Value('select SENT_AT from ' + TABLE_NAME + ' where ID = ''' + LId + '''')), 'SENT_AT');

    Assert.IsTrue(TFile.Exists(TPath.Combine(FFolder, LId + '.eml')), '.eml written');
    LEml := TFile.ReadAllText(TPath.Combine(FFolder, LId + '.eml'));
    Assert.Contains(LEml, 'From: "Test Application" <noreply@example.com>', 'From');
    Assert.Contains(LEml, 'mario.rossi@example.com', 'To');
    Assert.Contains(LEml, 'Subject: Your invoice', 'Subject');
    Assert.Contains(LEml, 'text/plain', 'plain alternative');
    Assert.Contains(LEml, 'text/html', 'HTML');
    Assert.Contains(LEml, 'Invoice 1.pdf', 'attachment name');
    Assert.IsFalse(LEml.EndsWith(sLineBreak + '.' + sLineBreak), 'no SMTP end dot');

    Assert.AreEqual(0, LOutbox.ProcessQueue, 'nothing more to send');
  finally
    LOutbox.Free;
  end;
end;

procedure TKXOutboxTests.RolledBackTransaction_LeavesNoMessage(const ADatabaseName: string);
var
  LOutbox: TKXOutbox;
begin
  LOutbox := NewOutbox(ADatabaseName);
  try
    FConnection.StartTransaction;
    LOutbox.Enqueue(TKXOutboundMessage.Email('a@example.com', 'Subject', 'Text'));
    FConnection.RollbackTransaction;
    Assert.AreEqual(0, Integer(Value('select count(*) from ' + TABLE_NAME)), 'no row');

    FConnection.StartTransaction;
    LOutbox.Enqueue(TKXOutboundMessage.Email('a@example.com', 'Subject', 'Text'));
    FConnection.CommitTransaction;
    Assert.AreEqual(1, Integer(Value('select count(*) from ' + TABLE_NAME)), 'one row');
  finally
    LOutbox.Free;
  end;
end;

procedure TKXOutboxTests.NoRecipient_QueuesNothing(const ADatabaseName: string);
var
  LOutbox: TKXOutbox;
begin
  LOutbox := NewOutbox(ADatabaseName);
  try
    Assert.AreEqual('', LOutbox.Enqueue(TKXOutboundMessage.Email('  ', 'Subject', 'Text')), 'no Id');
    Assert.AreEqual(0, Integer(Value('select count(*) from ' + TABLE_NAME)), 'no row');
  finally
    LOutbox.Free;
  end;
end;

procedure TKXOutboxTests.Confidential_LosesItsTextOnceSent(const ADatabaseName: string);
var
  LOutbox: TKXOutbox;
  LMessage: TKXOutboundMessage;
  LId: string;
begin
  LOutbox := NewOutbox(ADatabaseName);
  try
    LMessage := TKXOutboundMessage.Email('a@example.com', 'Your password', 'Password: Xy7-secret');
    LMessage.IsConfidential := True;
    LId := LOutbox.Enqueue(LMessage);
    LOutbox.ProcessQueue;
    Assert.AreEqual(KX_OUTBOX_SENT, LOutbox.GetStatus(LId), 'sent');
    Assert.Contains(TFile.ReadAllText(TPath.Combine(FFolder, LId + '.eml')), 'Xy7-secret', 'the message had it');
    Assert.AreEqual(TKXOutbox.ConfidentialPlaceholder,
      VarToStr(Value('select BODY from ' + TABLE_NAME + ' where ID = ''' + LId + '''')), 'text replaced');
  finally
    LOutbox.Free;
  end;
end;

procedure TKXOutboxTests.FailedAttempts_WaitLongerThenGiveUp(const ADatabaseName: string);
var
  LOutbox: TKXOutbox;
  LMessage: TKXOutboundMessage;
  LId: string;
  I: Integer;
  LWait, LPreviousWait: Double;
begin
  LOutbox := NewOutbox(ADatabaseName);
  try
    LOutbox.OnDeliver :=
      procedure (const AMessage: TKXOutboundMessage; var AHandled: Boolean)
      begin
        raise Exception.Create('server down');
      end;
    LMessage := TKXOutboundMessage.Email('a@example.com', 'Credentials', 'Password: Xy7-secret');
    LMessage.IsConfidential := True;
    LId := LOutbox.Enqueue(LMessage);
    LPreviousWait := 0;
    for I := 1 to 4 do
    begin
      Assert.AreEqual(1, LOutbox.ProcessQueue, Format('attempt %d made', [I]));
      Assert.AreEqual(KX_OUTBOX_QUEUED, LOutbox.GetStatus(LId), Format('queued after attempt %d', [I]));
      Assert.AreEqual(0, LOutbox.ProcessQueue, Format('not due after attempt %d', [I]));
      LWait := Double(Value('select NEXT_ATTEMPT_AT from ' + TABLE_NAME + ' where ID = ''' + LId + '''')) -
        Double(Value('select CREATED_AT from ' + TABLE_NAME + ' where ID = ''' + LId + ''''));
      Assert.IsTrue(LWait > LPreviousWait, Format('longer wait after attempt %d', [I]));
      LPreviousWait := LWait;
      MakeDue(LId);
    end;
    LOutbox.ProcessQueue;
    Assert.AreEqual(KX_OUTBOX_FAILED, LOutbox.GetStatus(LId), 'given up');
    Assert.AreEqual(5, Integer(Value('select ATTEMPTS from ' + TABLE_NAME + ' where ID = ''' + LId + '''')), 'attempts');
    Assert.Contains(VarToStr(Value('select LAST_ERROR from ' + TABLE_NAME + ' where ID = ''' + LId + '''')),
      'Exception: server down', 'error');
    Assert.AreEqual(TKXOutbox.ConfidentialPlaceholder,
      VarToStr(Value('select BODY from ' + TABLE_NAME + ' where ID = ''' + LId + '''')), 'confidential text removed');
  finally
    LOutbox.Free;
  end;
end;

procedure TKXOutboxTests.Retry_OnlyFromFailed(const ADatabaseName: string);
var
  LOutbox: TKXOutbox;
  LId, LConfidentialId: string;
  LMessage: TKXOutboundMessage;
begin
  LOutbox := NewOutbox(ADatabaseName);
  try
    LId := LOutbox.Enqueue(TKXOutboundMessage.Email('a@example.com', 'Subject', 'Text'));
    LMessage := TKXOutboundMessage.Email('b@example.com', 'Credentials', 'Password: Xy7-secret');
    LMessage.IsConfidential := True;
    LConfidentialId := LOutbox.Enqueue(LMessage);
    Execute(FConnection, 'update ' + TABLE_NAME + ' set STATUS = ''Failed'', ATTEMPTS = 5');

    Assert.WillRaise(
      procedure
      begin
        LOutbox.Retry(LConfidentialId);
      end, EKXOutboxError, 'confidential: refused');

    LOutbox.Retry(LId);
    Assert.AreEqual(KX_OUTBOX_QUEUED, LOutbox.GetStatus(LId), 'queued again');
    Assert.AreEqual(0, Integer(Value('select ATTEMPTS from ' + TABLE_NAME + ' where ID = ''' + LId + '''')), 'attempts reset');
    LOutbox.ProcessQueue;
    Assert.AreEqual(KX_OUTBOX_SENT, LOutbox.GetStatus(LId), 'sent');
    Assert.WillRaise(
      procedure
      begin
        LOutbox.Retry(LId);
      end, EKXOutboxError, 'sent: refused');
  finally
    LOutbox.Free;
  end;
end;

procedure TKXOutboxTests.Cancel_OnlyFromQueuedOrFailed(const ADatabaseName: string);
var
  LOutbox: TKXOutbox;
  LId, LSentId: string;
begin
  LOutbox := NewOutbox(ADatabaseName);
  try
    LSentId := LOutbox.Enqueue(TKXOutboundMessage.Email('a@example.com', 'Subject', 'Text'));
    LOutbox.ProcessQueue;
    LId := LOutbox.Enqueue(TKXOutboundMessage.Email('b@example.com', 'Subject', 'Text'));
    LOutbox.Cancel(LId);
    Assert.AreEqual(KX_OUTBOX_CANCELLED, LOutbox.GetStatus(LId), 'cancelled');
    Assert.AreEqual(0, LOutbox.ProcessQueue, 'not sent');
    Assert.IsFalse(TFile.Exists(TPath.Combine(FFolder, LId + '.eml')), 'no file');
    Assert.WillRaise(
      procedure
      begin
        LOutbox.Cancel(LSentId);
      end, EKXOutboxError, 'sent: refused');
  finally
    LOutbox.Free;
  end;
end;

procedure TKXOutboxTests.NotBefore_IsRespected(const ADatabaseName: string);
var
  LOutbox: TKXOutbox;
  LMessage: TKXOutboundMessage;
  LId: string;
begin
  LOutbox := NewOutbox(ADatabaseName);
  try
    LMessage := TKXOutboundMessage.Email('a@example.com', 'Tomorrow', 'Text');
    LMessage.NotBefore := Now + 1;
    LId := LOutbox.Enqueue(LMessage);
    Assert.AreEqual(0, LOutbox.ProcessQueue, 'not yet');
    Assert.AreEqual(KX_OUTBOX_QUEUED, LOutbox.GetStatus(LId), 'still queued');
    MakeDue(LId);
    Assert.AreEqual(1, LOutbox.ProcessQueue, 'now');
  finally
    LOutbox.Free;
  end;
end;

procedure TKXOutboxTests.SMS_IsWrittenToTheFolder(const ADatabaseName: string);
var
  LOutbox: TKXOutbox;
  LId, LFileName: string;
begin
  LOutbox := NewOutbox(ADatabaseName);
  try
    LId := LOutbox.Enqueue(TKXOutboundMessage.SMS('+393331234567', 'Your code is 123456'));
    LOutbox.ProcessQueue;
    Assert.AreEqual(KX_OUTBOX_SENT, LOutbox.GetStatus(LId), 'sent');
    Assert.AreEqual(KX_OUTBOX_SMS,
      VarToStr(Value('select CHANNEL from ' + TABLE_NAME + ' where ID = ''' + LId + '''')), 'channel');
    LFileName := TPath.Combine(FFolder, LId + '.sms.txt');
    Assert.IsTrue(TFile.Exists(LFileName), 'file written');
    Assert.AreEqual('To: +393331234567' + sLineBreak + sLineBreak + 'Your code is 123456',
      TFile.ReadAllText(LFileName, TEncoding.UTF8), 'content');
  finally
    LOutbox.Free;
  end;
end;

procedure TKXOutboxTests.TwoSenders_SendEachMessageOnce(const ADatabaseName: string);
const
  MESSAGE_COUNT = 12;
var
  LOutbox: TKXOutbox;
  LDeliveries: TDictionary<string, Integer>;
  LLock: TCriticalSection;
  LThreads: array [0..1] of TThread;
  LErrors: TStringList;
  I: Integer;
  LCount: Integer;
begin
  LOutbox := NewOutbox(ADatabaseName);
  LDeliveries := TDictionary<string, Integer>.Create;
  LLock := TCriticalSection.Create;
  LErrors := TStringList.Create;
  try
    for I := 1 to MESSAGE_COUNT do
      LOutbox.Enqueue(TKXOutboundMessage.Email(Format('user%d@example.com', [I]), 'Subject', 'Text'));

    // Two senders, each with its own connection, as two instances of the
    // application would be: every message must be delivered by one of them.
    for I := 0 to 1 do
      LThreads[I] := TThread.CreateAnonymousThread(
        procedure
        var
          LConnection: TEFDBConnection;
          LSender: TKXOutbox;
          LWhyNot: string;
        begin
          {$IFDEF MSWINDOWS}
          CoInitializeEx(nil, COINIT_MULTITHREADED);
          {$ENDIF}
          try
            try
              LConnection := TKTestDB.TryOpenConnection(ADatabaseName, LWhyNot);
              if LConnection = nil then
                raise Exception.Create(LWhyNot);
              try
                LSender := TKXOutbox.Create(LConnection, Settings);
                try
                  LSender.OnDeliver :=
                    procedure (const AMessage: TKXOutboundMessage; var AHandled: Boolean)
                    var
                      LValue: Integer;
                    begin
                      LLock.Enter;
                      try
                        if not LDeliveries.TryGetValue(AMessage.Id, LValue) then
                          LValue := 0;
                        LDeliveries.AddOrSetValue(AMessage.Id, LValue + 1);
                      finally
                        LLock.Leave;
                      end;
                      Sleep(20);
                      AHandled := True;
                    end;
                  LSender.ProcessQueue;
                finally
                  LSender.Free;
                end;
              finally
                LConnection.Free;
              end;
            except
              on E: Exception do
              begin
                LLock.Enter;
                try
                  LErrors.Add(E.Message);
                finally
                  LLock.Leave;
                end;
              end;
            end;
          finally
            {$IFDEF MSWINDOWS}
            CoUninitialize;
            {$ENDIF}
          end;
        end);
    for I := 0 to 1 do
    begin
      LThreads[I].FreeOnTerminate := False;
      LThreads[I].Start;
    end;
    for I := 0 to 1 do
    begin
      LThreads[I].WaitFor;
      LThreads[I].Free;
    end;

    Assert.AreEqual('', LErrors.Text, 'no errors');
    Assert.AreEqual(MESSAGE_COUNT, Integer(LDeliveries.Count), 'every message delivered');
    for LCount in LDeliveries.Values do
      Assert.AreEqual(1, LCount, 'delivered once');
    Assert.AreEqual(MESSAGE_COUNT, Integer(Value('select count(*) from ' + TABLE_NAME +
      ' where STATUS = ''Sent''')), 'all sent');
  finally
    LErrors.Free;
    LLock.Free;
    LDeliveries.Free;
    LOutbox.Free;
  end;
end;

procedure TKXOutboxTests.AfterDeliver_IsCalledOnceSent(const ADatabaseName: string);
var
  LOutbox: TKXOutbox;
  LId, LCalledId, LStatusThen: string;
  LCalls: Integer;
begin
  LOutbox := NewOutbox(ADatabaseName);
  try
    LCalls := 0;
    LOutbox.OnAfterDeliver :=
      procedure (const AMessage: TKXOutboundMessage; const ADatabase: TEFDBConnection)
      begin
        Inc(LCalls);
        LCalledId := AMessage.Id;
        LStatusThen := LOutbox.GetStatus(AMessage.Id);
      end;
    LId := LOutbox.Enqueue(TKXOutboundMessage.Email('a@example.com', 'Meeting', 'Text'));
    LOutbox.ProcessQueue;
    Assert.AreEqual(1, LCalls, 'called once');
    Assert.AreEqual(LId, LCalledId, 'with the message');
    Assert.AreEqual(KX_OUTBOX_SENT, LStatusThen, 'once marked Sent');

    // An exception of the handler does not undo the sending.
    LOutbox.OnAfterDeliver :=
      procedure (const AMessage: TKXOutboundMessage; const ADatabase: TEFDBConnection)
      begin
        raise Exception.Create('bookkeeping failed');
      end;
    LId := LOutbox.Enqueue(TKXOutboundMessage.Email('b@example.com', 'Meeting', 'Text'));
    Assert.AreEqual(1, LOutbox.ProcessQueue, 'sent');
    Assert.AreEqual(KX_OUTBOX_SENT, LOutbox.GetStatus(LId), 'still Sent');
  finally
    LOutbox.Free;
  end;
end;

procedure TKXOutboxTests.AfterGiveUp_IsCalledAtTheLastAttemptOnly(const ADatabaseName: string);
var
  LOutbox: TKXOutbox;
  LSettings: TKXOutboxSettings;
  LId, LError: string;
  LCalls: Integer;
begin
  NewOutbox(ADatabaseName).Free;
  LSettings := Settings;
  LSettings.MaxAttempts := 2;
  LOutbox := TKXOutbox.Create(FConnection, LSettings);
  try
    LCalls := 0;
    LOutbox.OnDeliver :=
      procedure (const AMessage: TKXOutboundMessage; var AHandled: Boolean)
      begin
        raise Exception.Create('mailbox full');
      end;
    LOutbox.OnAfterGiveUp :=
      procedure (const AMessage: TKXOutboundMessage; const AError: string; const ADatabase: TEFDBConnection)
      begin
        Inc(LCalls);
        LError := AError;
      end;
    LId := LOutbox.Enqueue(TKXOutboundMessage.Email('a@example.com', 'Meeting', 'Text'));
    LOutbox.ProcessQueue;
    Assert.AreEqual(0, LCalls, 'not after the first attempt');
    MakeDue(LId);
    LOutbox.ProcessQueue;
    Assert.AreEqual(KX_OUTBOX_FAILED, LOutbox.GetStatus(LId), 'given up');
    Assert.AreEqual(1, LCalls, 'called at the last attempt');
    Assert.Contains(LError, 'mailbox full', 'with the error');
  finally
    LOutbox.Free;
  end;
end;

procedure TKXOutboxTests.MissingAttachment_FailsOrIsSkipped(const ADatabaseName: string);
var
  LOutbox: TKXOutbox;
  LSettings: TKXOutboxSettings;
  LMessage: TKXOutboundMessage;
  LId: string;
begin
  LOutbox := NewOutbox(ADatabaseName);
  try
    LMessage := TKXOutboundMessage.Email('a@example.com', 'Report', 'Text');
    LMessage.AttachmentPath := TPath.Combine(FFolder, 'deleted.jpg');
    LId := LOutbox.Enqueue(LMessage);
    LOutbox.ProcessQueue;
    Assert.AreEqual(KX_OUTBOX_QUEUED, LOutbox.GetStatus(LId), 'Fail: a failed attempt');
    Assert.Contains(VarToStr(Value('select LAST_ERROR from ' + TABLE_NAME + ' where ID = ''' + LId + '''')),
      'deleted.jpg', 'Fail: the error names the file');
  finally
    LOutbox.Free;
  end;
  LSettings := Settings;
  LSettings.MissingAttachment := KX_OUTBOX_ATTACHMENT_SKIP;
  LOutbox := TKXOutbox.Create(FConnection, LSettings);
  try
    MakeDue(LId);
    LOutbox.ProcessQueue;
    Assert.AreEqual(KX_OUTBOX_SENT, LOutbox.GetStatus(LId), 'Skip: sent');
    Assert.IsFalse(TFile.ReadAllText(TPath.Combine(FFolder, LId + '.eml')).Contains('deleted.jpg'),
      'Skip: without the attachment');
  finally
    LOutbox.Free;
  end;
end;

procedure TKXOutboxTests.BodyStyle_WrapsTheHtmlBody;
var
  LOutbox: TKXOutbox;
  LSettings: TKXOutboxSettings;
  LEmail: TIdMessage;
  LHtml: string;
  I: Integer;
begin
  // BuildEmail touches no database: any open connection does.
  FConnection := OpenOrSkip('MSSQL');
  LSettings := Settings;
  LSettings.BodyStyle := 'font-family: Arial; color: #333';
  LOutbox := TKXOutbox.Create(FConnection, LSettings);
  try
    LEmail := TIdMessage.Create(nil);
    try
      LOutbox.BuildEmail(TKXOutboundMessage.Email('a@example.com', 'S', '<p>Hello</p>'), LEmail);
      LHtml := '';
      for I := 0 to LEmail.MessageParts.Count - 1 do
        if (LEmail.MessageParts[I] is TIdText) and SameText(LEmail.MessageParts[I].ContentType, 'text/html') then
          LHtml := TIdText(LEmail.MessageParts[I]).Body.Text;
      Assert.Contains(LHtml, '<div style="font-family: Arial; color: #333"><p>Hello</p></div>', 'styled');
    finally
      LEmail.Free;
    end;
  finally
    LOutbox.Free;
  end;
end;

initialization
  TDUnitX.RegisterTestFixture(TKXOutboxTextTests);
  TDUnitX.RegisterTestFixture(TKXOutboxTests);

end.
