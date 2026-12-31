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
///  The use of the help chat (Kitto.Chat.Usage): tokens, documents described,
///  the table of the use on the four databases; and the requests sent again
///  when a service is busy (Kitto.Chat.Stream), against a local server.
/// </summary>
unit Kitto.ChatUsageTests;

interface

uses
  DUnitX.TestFramework,
  EF.DB;

type
  [TestFixture]
  TKXChatUsageTests = class
  public
    [Test]
    procedure Usage_AddAndTotal;
    [Test]
    procedure UserOfKey_DropsTheProfile;
    [Test]
    procedure DescribeDocuments_KindAndSizeOnly;
    [Test]
    procedure ResolveMacroValue_EnvironmentOrEmpty;
    [Test]
    procedure RetryDelay_Rules;
    [Test]
    procedure Post_BusyThenAnswered_SentAgain;
    [Test]
    procedure Post_DefaultWait_OneSecond;
    [Test]
    procedure Post_Refused_NotSentAgain;
    [Test]
    procedure Post_InvalidAddress_NotSentAgain;
    [Test]
    procedure Post_AlwaysBusy_GivesUpAfterThreeRetries;
  end;

  [TestFixture]
  TKXChatUsageTableTests = class
  private
    const TABLE_NAME = 'KX_TEST_CHAT_USAGE';
    var FConnection: TEFDBConnection;
    procedure Execute(const ASQL: string);
    procedure CreateTable(const ADatabaseName: string);
  public
    [TearDown]
    procedure TearDown;
    [Test]
    [TestCase('MSSQL', 'MSSQL')]
    [TestCase('Firebird', 'Firebird')]
    [TestCase('PostgreSQL', 'PostgreSQL')]
    [TestCase('Oracle', 'Oracle')]
    procedure Write_ThenReadTheDay(const ADatabaseName: string);
  end;

implementation

uses
  System.SysUtils,
  System.Classes,
  System.DateUtils,
  System.SyncObjs,
  System.Generics.Collections,
  System.Net.URLClient,
  System.Net.HttpClient,
  IdContext,
  IdCustomHTTPServer,
  IdHTTPServer,
  Kitto.Chat.Attachments,
  Kitto.Chat.Provider,
  Kitto.Chat.History,
  Kitto.Chat.Stream,
  Kitto.Chat.Usage,
  Kitto.TestDB;

const
  MOCK_PORT = 18766;
  MOCK_URL = 'http://127.0.0.1:18766/v1/messages';

type
  /// <summary>Keeps the text of the data lines.</summary>
  TKXTestSSEStream = class(TKXChatSSEStream)
  protected
    procedure ProcessLine(const ALine: string); override;
  end;

  TKXBusyAnswer = record
    Status: Integer;
    RetryAfter: string;
  end;

  /// <summary>Answers with the statuses given, in order (the last repeats);
  /// a 200 is a short stream.</summary>
  TKXBusyServer = class
  private
    FServer: TIdHTTPServer;
    FLock: TCriticalSection;
    FAnswers: TArray<TKXBusyAnswer>;
    FCount: Integer;
    procedure CommandGet(AContext: TIdContext; ARequestInfo: TIdHTTPRequestInfo;
      AResponseInfo: TIdHTTPResponseInfo);
    function GetCount: Integer;
  public
    constructor Create(const AAnswers: TArray<TKXBusyAnswer>);
    destructor Destroy; override;
    property Count: Integer read GetCount;
  end;

function Answer(const AStatus: Integer; const ARetryAfter: string = ''): TKXBusyAnswer;
begin
  Result.Status := AStatus;
  Result.RetryAfter := ARetryAfter;
end;

{ TKXTestSSEStream }

procedure TKXTestSSEStream.ProcessLine(const ALine: string);
begin
  if ALine.StartsWith('data: ') then
    Emit(ALine.Substring(6));
end;

{ TKXBusyServer }

constructor TKXBusyServer.Create(const AAnswers: TArray<TKXBusyAnswer>);
begin
  inherited Create;
  FLock := TCriticalSection.Create;
  FAnswers := AAnswers;
  FServer := TIdHTTPServer.Create(nil);
  FServer.DefaultPort := MOCK_PORT;
  FServer.Bindings.Clear;
  FServer.Bindings.Add.SetBinding('127.0.0.1', MOCK_PORT);
  FServer.OnCommandGet := CommandGet;
  FServer.OnCommandOther := CommandGet;
  FServer.Active := True;
end;

destructor TKXBusyServer.Destroy;
begin
  FServer.Active := False;
  FreeAndNil(FServer);
  FreeAndNil(FLock);
  inherited;
end;

function TKXBusyServer.GetCount: Integer;
begin
  FLock.Enter;
  try
    Result := FCount;
  finally
    FLock.Leave;
  end;
end;

procedure TKXBusyServer.CommandGet(AContext: TIdContext; ARequestInfo: TIdHTTPRequestInfo;
  AResponseInfo: TIdHTTPResponseInfo);
var
  LAnswer: TKXBusyAnswer;
begin
  FLock.Enter;
  try
    if FCount < Length(FAnswers) then
      LAnswer := FAnswers[FCount]
    else
      LAnswer := FAnswers[High(FAnswers)];
    Inc(FCount);
  finally
    FLock.Leave;
  end;
  AResponseInfo.ResponseNo := LAnswer.Status;
  if LAnswer.RetryAfter <> '' then
    AResponseInfo.CustomHeaders.Values['retry-after'] := LAnswer.RetryAfter;
  if LAnswer.Status = 200 then
  begin
    AResponseInfo.ContentType := 'text/event-stream';
    AResponseInfo.ContentText := 'data: hello' + #10#10;
  end
  else
  begin
    AResponseInfo.ContentType := 'application/json';
    AResponseInfo.ContentText := '{"type":"error","error":{"type":"overloaded_error","message":"Overloaded"}}';
  end;
end;

function PostTo(out AText: string; out AStatus: Integer): Integer;
var
  LClient: THTTPClient;
  LStream: TKXTestSSEStream;
  LResponse: IHTTPResponse;
  LStart: TDateTime;
begin
  LClient := THTTPClient.Create;
  LStream := TKXTestSSEStream.Create(nil, nil);
  try
    LStart := Now;
    LResponse := KXChatPostWithRetries(LClient, MOCK_URL, '{}',
      [TNetHeader.Create('content-type', 'application/json')], LStream, nil, 'test');
    LStream.Finish;
    AText := LStream.Text;
    AStatus := LResponse.StatusCode;
    Result := MilliSecondsBetween(Now, LStart);
  finally
    LStream.Free;
    LClient.Free;
  end;
end;

{ TKXChatUsageTests }

procedure TKXChatUsageTests.Usage_AddAndTotal;
var
  LA, LB: TKXChatUsage;
begin
  LA := Default(TKXChatUsage);
  LA.InputTokens := 100; LA.OutputTokens := 20; LA.CacheReadTokens := 300; LA.Requests := 1;
  LB := Default(TKXChatUsage);
  LB.InputTokens := 10; LB.CacheWriteTokens := 5; LB.Requests := 1;
  LA.Add(LB);
  Assert.AreEqual(Int64(110), LA.InputTokens);
  Assert.AreEqual(2, LA.Requests);
  Assert.AreEqual(Int64(435), LA.Total, 'all of them');
end;

procedure TKXChatUsageTests.UserOfKey_DropsTheProfile;
begin
  Assert.AreEqual('mario', KXChatUserOfKey(KXChatConversationKey('mario', 'Clerk')));
  Assert.AreEqual('mario', KXChatUserOfKey(KXChatConversationKey('mario', '')));
  // The database of the session goes with the user, and never shows.
  Assert.AreEqual('mario', KXChatQualifiedUser('mario', ''));
  Assert.AreNotEqual('mario', KXChatQualifiedUser('mario', 'S_alfa'));
  Assert.AreNotEqual(KXChatQualifiedUser('mario', 'S_beta'), KXChatQualifiedUser('mario', 'S_alfa'));
  Assert.AreEqual('S_alfa', KXChatDatabaseOfUser(KXChatQualifiedUser('mario', 'S_alfa')));
  Assert.AreEqual('', KXChatDatabaseOfUser('mario'));
  Assert.AreEqual('mario', KXChatUserLabel(KXChatQualifiedUser('mario', 'S_alfa')));
  Assert.AreEqual(KXChatQualifiedUser('mario', 'S_alfa'),
    KXChatUserOfKey(KXChatConversationKey(KXChatQualifiedUser('mario', 'S_alfa'), 'Clerk')));
  Assert.AreNotEqual(TKXChatHistory.OwnerOf('mario', ''),
    TKXChatHistory.OwnerOf(KXChatQualifiedUser('mario', 'S_alfa'), ''), 'a history of its own');
end;

procedure TKXChatUsageTests.ResolveMacroValue_EnvironmentOrEmpty;
begin
  // PATH is set everywhere the tests run.
  Assert.AreNotEqual('', GetEnvironmentVariable('PATH'));
  Assert.AreEqual(Trim(GetEnvironmentVariable('PATH')), KXChatResolveMacroValue('%ENV(PATH)%'),
    'the form of the documentation');
  Assert.AreEqual('', KXChatResolveMacroValue('%ENV(KX_TEST_SURELY_NOT_SET_42)%'));
  Assert.AreEqual('', KXChatResolveMacroValue('%KX_TEST_SURELY_NOT_SET_42%'),
    'what the engine leaves of a variable that is not set');
  Assert.AreEqual('http://127.0.0.1:8099', KXChatResolveMacroValue(' http://127.0.0.1:8099 '));
  Assert.AreEqual('http://host/a%20b%', KXChatResolveMacroValue('http://host/a%20b%'),
    'an address with a percent is not a macro');
  Assert.AreEqual('sk-ant-123', KXChatResolveMacroValue('sk-ant-123'));
end;

procedure TKXChatUsageTests.DescribeDocuments_KindAndSizeOnly;
var
  LA, LB: TKXChatAttachment;
begin
  LA := Default(TKXChatAttachment);
  LA.FileName := 'Preventivo Rossi.pdf';
  SetLength(LA.Data, 240 * 1024);
  LB := Default(TKXChatAttachment);
  LB.FileName := 'photo.JPG';
  LB.OriginalSize := 27 * 1024 - 100;
  Assert.AreEqual('PDF of 240 KB, JPG of 27 KB', KXChatDescribeDocuments([LA, LB]),
    'no name: a name can be personal data');
  Assert.AreEqual('', KXChatDescribeDocuments(nil));
end;

procedure TKXChatUsageTests.RetryDelay_Rules;
begin
  Assert.AreEqual(1000, KXChatRetryDelay(1, 429, '', 100), 'first wait');
  Assert.AreEqual(2000, KXChatRetryDelay(2, 529, '', 100), 'second wait');
  Assert.AreEqual(4000, KXChatRetryDelay(3, 503, '', 100), 'third wait');
  Assert.AreEqual(-1, KXChatRetryDelay(4, 503, '', 100), 'three retries at most');
  Assert.AreEqual(5000, KXChatRetryDelay(1, 429, '5', 100), 'retry-after');
  Assert.AreEqual(-1, KXChatRetryDelay(1, 429, '120', 100), 'a wait too long is not waited');
  Assert.AreEqual(1000, KXChatRetryDelay(1, 0, '', 100), 'connection failed at once');
  Assert.AreEqual(-1, KXChatRetryDelay(1, 0, '', 25000), 'after a long wait: probably processed');
  Assert.AreEqual(-1, KXChatRetryDelay(1, 503, '', 25000), 'the same for a busy service');
  Assert.AreEqual(-1, KXChatRetryDelay(1, 400, '', 100), 'a refusal is not temporary');
  Assert.AreEqual(-1, KXChatRetryDelay(1, 401, '', 100), 'nor a key');
end;

procedure TKXChatUsageTests.Post_BusyThenAnswered_SentAgain;
var
  LServer: TKXBusyServer;
  LText: string;
  LStatus: Integer;
begin
  LServer := TKXBusyServer.Create([Answer(529, '0'), Answer(429, '0'), Answer(200)]);
  try
    PostTo(LText, LStatus);
    Assert.AreEqual(200, LStatus);
    Assert.AreEqual('hello', LText, 'the error bodies are not in the reply');
    Assert.AreEqual(3, LServer.Count);
  finally
    LServer.Free;
  end;
end;

procedure TKXChatUsageTests.Post_DefaultWait_OneSecond;
var
  LServer: TKXBusyServer;
  LText: string;
  LStatus, LElapsed: Integer;
begin
  LServer := TKXBusyServer.Create([Answer(503), Answer(200)]);
  try
    LElapsed := PostTo(LText, LStatus);
    Assert.AreEqual(200, LStatus);
    Assert.IsTrue(LElapsed >= 950, 'waited ' + IntToStr(LElapsed) + ' ms');
  finally
    LServer.Free;
  end;
end;

procedure TKXChatUsageTests.Post_InvalidAddress_NotSentAgain;
var
  LClient: THTTPClient;
  LStream: TKXTestSSEStream;
  LStart: TDateTime;
begin
  // What a value written in quotes gives (EF.YAML keeps them): no address.
  LClient := THTTPClient.Create;
  LStream := TKXTestSSEStream.Create(nil, nil);
  try
    LStart := Now;
    Assert.WillRaise(
      procedure
      begin
        KXChatPostWithRetries(LClient, '''http://127.0.0.1:18766''/v1/messages', '{}',
          [TNetHeader.Create('content-type', 'application/json')], LStream, nil, 'test');
      end, ENetURIException);
    Assert.IsTrue(MilliSecondsBetween(Now, LStart) < 900, 'at once, without waiting to try again');
  finally
    LStream.Free;
    LClient.Free;
  end;
end;

procedure TKXChatUsageTests.Post_Refused_NotSentAgain;
var
  LServer: TKXBusyServer;
  LText: string;
  LStatus: Integer;
begin
  LServer := TKXBusyServer.Create([Answer(400), Answer(200)]);
  try
    PostTo(LText, LStatus);
    Assert.AreEqual(400, LStatus, 'the caller reads the error');
    Assert.AreEqual(1, LServer.Count);
  finally
    LServer.Free;
  end;
end;

procedure TKXChatUsageTests.Post_AlwaysBusy_GivesUpAfterThreeRetries;
var
  LServer: TKXBusyServer;
  LText: string;
  LStatus: Integer;
begin
  LServer := TKXBusyServer.Create([Answer(503, '0')]);
  try
    PostTo(LText, LStatus);
    Assert.AreEqual(503, LStatus, 'the caller reads the error');
    Assert.AreEqual(4, LServer.Count, 'the first and three more');
  finally
    LServer.Free;
  end;
end;

{ TKXChatUsageTableTests }

procedure TKXChatUsageTableTests.Execute(const ASQL: string);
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

procedure TKXChatUsageTableTests.CreateTable(const ADatabaseName: string);
var
  LVarChar, LTimestamp, LInt, LSmallInt: string;
begin
  // The DDL of the documentation, one dialect per database.
  if SameText(ADatabaseName, 'MSSQL') then
  begin
    LVarChar := 'nvarchar'; LTimestamp := 'datetime2'; LInt := 'int'; LSmallInt := 'smallint';
  end
  else if SameText(ADatabaseName, 'Oracle') then
  begin
    LVarChar := 'nvarchar2'; LTimestamp := 'timestamp'; LInt := 'number(10)'; LSmallInt := 'number(5)';
  end
  else
  begin
    LVarChar := 'varchar'; LTimestamp := 'timestamp'; LInt := 'integer'; LSmallInt := 'smallint';
  end;
  // Firebird: created once and then emptied (see the tests of the outbox).
  if FConnection.DBEngineType is TEFFirebirdDBEngineType then
  try
    // The last column added: a table made before it fails, and is made again.
    Execute('delete from ' + TABLE_NAME + ' where REFERENCE_ID is null or REFERENCE_ID is not null');
    Exit;
  except
    // Not there yet, or made before a column was added.
    try
      Execute('drop table ' + TABLE_NAME);
    except
      // Not there.
    end;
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
    'ID varchar(32) not null, ' +
    'STARTED_AT ' + LTimestamp + ' not null, ' +
    'DURATION_MS ' + LInt + ', ' +
    'USER_NAME ' + LVarChar + '(100) not null, ' +
    'PROFILE_NAME ' + LVarChar + '(50), ' +
    'PROVIDER varchar(50), ' +
    'MODEL varchar(100), ' +
    'INPUT_TOKENS ' + LInt + ' default 0 not null, ' +
    'OUTPUT_TOKENS ' + LInt + ' default 0 not null, ' +
    'CACHE_READ_TOKENS ' + LInt + ' default 0 not null, ' +
    'CACHE_WRITE_TOKENS ' + LInt + ' default 0 not null, ' +
    'ROUNDS ' + LInt + ', ' +
    'ACTIONS ' + LVarChar + '(1000), ' +
    'VIEW_NAME ' + LVarChar + '(100), ' +
    'REQUEST_TAG ' + LVarChar + '(200), ' +
    'DOCUMENTS ' + LVarChar + '(500), ' +
    'FROM_APPLICATION ' + LSmallInt + ' default 0 not null, ' +
    'OUTCOME varchar(10) not null, ' +
    'ERROR_MESSAGE ' + LVarChar + '(1000), ' +
    'DATABASE_NAME ' + LVarChar + '(100), ' +
    'REFERENCE_ID ' + LVarChar + '(100), ' +
    'constraint PK_' + TABLE_NAME + ' primary key (ID))');
  Execute('create index IX_' + TABLE_NAME + '_USER on ' + TABLE_NAME + ' (USER_NAME, STARTED_AT)');
end;

procedure TKXChatUsageTableTests.TearDown;
begin
  if Assigned(FConnection) then
  begin
    if not (FConnection.DBEngineType is TEFFirebirdDBEngineType) then
    try
      if FConnection.DBEngineType is TEFOracleDBEngineType then
        Execute('drop table ' + TABLE_NAME + ' purge')
      else
        Execute('drop table ' + TABLE_NAME);
    except
      // Already gone.
    end;
    FreeAndNil(FConnection);
  end;
end;

procedure TKXChatUsageTableTests.Write_ThenReadTheDay(const ADatabaseName: string);
var
  LWhyNot: string;
  LInfo: TKXChatReplyInfo;
  LSums: TArray<TKXChatProfileTokens>;
  LSum: TKXChatProfileTokens;
  LRoot, LClerk: Int64;
begin
  FConnection := TKTestDB.TryOpenConnection(ADatabaseName, LWhyNot);
  if FConnection = nil then
    Assert.Pass('SKIPPED: ' + LWhyNot);
  CreateTable(ADatabaseName);
  LInfo := Default(TKXChatReplyInfo);
  LInfo.User := 'mario';
  LInfo.UserName := 'mario';
  LInfo.Provider := 'claude';
  LInfo.Model := 'claude-haiku-4-5';
  LInfo.Usage.InputTokens := 100;
  LInfo.Usage.OutputTokens := 20;
  LInfo.Usage.CacheReadTokens := 300;
  LInfo.StartedAt := Now;
  LInfo.DurationMs := 1500;
  LInfo.Outcome := croCompleted;
  LInfo.Rounds := 1;
  LInfo.Actions := ['propose_quote'];
  LInfo.RequestTag := 'quote 42';
  LInfo.ReferenceId := 'Q-42';
  LInfo.Documents := 'PDF of 240 KB';
  LInfo.FromApplication := True;
  // The assistant at the root: an empty profile, a null for Oracle.
  KXChatWriteUsage(FConnection, TABLE_NAME, LInfo);
  Assert.AreEqual(1, Integer(FConnection.GetSingletonValue('select count(*) from ' + TABLE_NAME +
    ' where REFERENCE_ID = ''Q-42''')), 'the record of the application');
  // Without a record the column is left out of the insert (a table of before 4.7).
  LInfo.ReferenceId := '';
  LInfo.Profile := 'Clerk';
  LInfo.Outcome := croFailed;
  LInfo.Error := 'HTTP 503';
  KXChatWriteUsage(FConnection, TABLE_NAME, LInfo);
  KXChatWriteUsage(FConnection, TABLE_NAME, LInfo);
  // Yesterday's does not count.
  LInfo.StartedAt := IncDay(Now, -1);
  KXChatWriteUsage(FConnection, TABLE_NAME, LInfo);
  // Another user's neither.
  LInfo.StartedAt := Now;
  LInfo.User := 'anna';
  KXChatWriteUsage(FConnection, TABLE_NAME, LInfo);
  // Nor a user with the same name in another database.
  LInfo.User := KXChatQualifiedUser('mario', 'S_beta');
  LInfo.DatabaseName := 'S_beta';
  LInfo.Profile := '';
  KXChatWriteUsage(FConnection, TABLE_NAME, LInfo);
  LSums := KXChatReadUsageSince(FConnection, TABLE_NAME, LInfo.User, Date);
  Assert.AreEqual(1, Integer(Length(LSums)), 'mario of S_beta');
  Assert.AreEqual(Int64(420), LSums[0].Tokens);

  LSums := KXChatReadUsageSince(FConnection, TABLE_NAME, 'mario', Date);
  LRoot := -1;
  LClerk := -1;
  for LSum in LSums do
    if LSum.Profile = '' then
      LRoot := LSum.Tokens
    else if LSum.Profile = 'Clerk' then
      LClerk := LSum.Tokens;
  Assert.AreEqual(Int64(420), LRoot, 'the root assistant');
  Assert.AreEqual(Int64(840), LClerk, 'two replies of Clerk today');
  Assert.AreEqual(2, Integer(Length(LSums)));
end;

end.
