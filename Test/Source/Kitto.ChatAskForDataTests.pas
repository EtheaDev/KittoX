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
///  KXChatAskForData: a request of the application answered without the
///  panel, against a local server that speaks as Claude does and keeps what
///  it was sent.
/// </summary>
unit Kitto.ChatAskForDataTests;

interface

uses
  DUnitX.TestFramework;

type
  [TestFixture]
  TKXChatAskForDataTests = class
  public
    [Setup]
    procedure Setup;
    [TearDown]
    procedure TearDown;
    [Test]
    procedure ForcedTool_TheArgumentsAreTheAnswer;
    [Test]
    procedure ModelWithoutForcedTool_StructuredOutput;
    [Test]
    procedure NotTheSchema_RaisesAndIsRecorded;
    [Test]
    procedure Refusal_Raises;
    [Test]
    procedure Cut_Raises;
    [Test]
    procedure ServiceError_Raises;
    [Test]
    procedure ServiceOff_Raises;
    [Test]
    procedure TimeUp_TheCallerStopsWaiting;
    [Test]
    procedure SchemaNotStrict_NothingSent;
    [Test]
    procedure TokenCap_RefusedBeforeSending;
    [Test]
    procedure Prompt_OnlyWhatTheRequestNeeds;
  end;

implementation

uses
  System.SysUtils,
  System.Classes,
  System.IOUtils,
  System.DateUtils,
  System.JSON,
  System.SyncObjs,
  IdContext,
  IdCustomHTTPServer,
  IdHTTPServer,
  Kitto.Config,
  Kitto.Chat.Provider,
  Kitto.Chat.Provider.Claude,
  Kitto.Chat.Runner,
  Kitto.Chat.AppRequest,
  Kitto.Chat.Usage,
  Kitto.TestUtils;

const
  MOCK_PORT = 18767;
  USER = 'datauser';
  SCHEMA = '{"type":"object","additionalProperties":false,"required":["total","supplier"],' +
    '"properties":{"total":{"type":"number"},"supplier":{"type":"string"}}}';
  GOOD = '{"total":12.5,"supplier":"Rossi"}';

type
  /// <summary>Answers every request with the status, body and delay set; keeps
  /// the last body it received.</summary>
  TKXClaudeMock = class
  private
    FServer: TIdHTTPServer;
    FLock: TCriticalSection;
    FStatus: Integer;
    FBody: string;
    FDelayMs: Integer;
    FLastRequest: string;
    FCount: Integer;
    procedure CommandGet(AContext: TIdContext; ARequestInfo: TIdHTTPRequestInfo;
      AResponseInfo: TIdHTTPResponseInfo);
    function GetCount: Integer;
    function GetLastRequest: string;
  public
    constructor Create;
    destructor Destroy; override;
    procedure Answer(const AStatus: Integer; const ABody: string; const ADelayMs: Integer = 0);
    property Count: Integer read GetCount;
    property LastRequest: string read GetLastRequest;
  end;

var
  GMock: TKXClaudeMock;
  GReplies: TArray<TKXChatReplyInfo>;
  GRepliesLock: TCriticalSection;

function Event(const AJson: string): string;
begin
  Result := 'data: ' + AJson + #10#10;
end;

function Start: string;
begin
  Result := Event('{"type":"message_start","message":{"usage":{"input_tokens":50,"output_tokens":1}}}');
end;

function Finish(const AStopReason: string): string;
begin
  Result := Event('{"type":"message_delta","delta":{"stop_reason":"' + AStopReason +
    '"},"usage":{"output_tokens":10}}') + Event('{"type":"message_stop"}');
end;

// The answer as the arguments of a tool call.
function ToolAnswer(const AArguments: string; const AStopReason: string = 'tool_use'): string;
var
  LPartial: TJSONString;
begin
  LPartial := TJSONString.Create(AArguments);
  try
    Result := Start +
      Event('{"type":"content_block_start","index":0,"content_block":{"type":"tool_use",' +
        '"id":"toolu_1","name":"' + KX_CHAT_ANSWER_TOOL + '","input":{}}}') +
      Event('{"type":"content_block_delta","index":0,"delta":{"type":"input_json_delta",' +
        '"partial_json":' + LPartial.ToJSON + '}}') +
      Event('{"type":"content_block_stop","index":0}') + Finish(AStopReason);
  finally
    LPartial.Free;
  end;
end;

// The answer as text.
function TextAnswer(const AText: string; const AStopReason: string = 'end_turn'): string;
var
  LText: TJSONString;
begin
  LText := TJSONString.Create(AText);
  try
    Result := Start +
      Event('{"type":"content_block_start","index":0,"content_block":{"type":"text","text":""}}') +
      Event('{"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":' +
        LText.ToJSON + '}}') +
      Event('{"type":"content_block_stop","index":0}') + Finish(AStopReason);
  finally
    LText.Free;
  end;
end;

function Request(const AProfile: string): TKXChatAppRequest;
begin
  Result := Default(TKXChatAppRequest);
  Result.Question := 'Read the invoice';
  Result.Instructions := 'Amounts in euro.';
  Result.Profile := AProfile;
  Result.Tag := 'invoice 7';
end;

function LastReply: TKXChatReplyInfo;
begin
  GRepliesLock.Enter;
  try
    Assert.IsTrue(Length(GReplies) > 0, 'a reply in the register');
    Result := GReplies[High(GReplies)];
  finally
    GRepliesLock.Leave;
  end;
end;

function ReplyCount: Integer;
begin
  GRepliesLock.Enter;
  try
    Result := Length(GReplies);
  finally
    GRepliesLock.Leave;
  end;
end;

// The message of the exception KXChatAskForData raises.
function Refusal(const AProfile: string; const ATimeoutSeconds: Integer = 30): string;
begin
  Result := '';
  try
    KXChatAskForData(USER, 'en', Request(AProfile), SCHEMA, ATimeoutSeconds);
    Assert.Fail('EKXChatAppRequest expected');
  except
    on E: EKXChatAppRequest do
      Result := E.Message;
  end;
end;

{ TKXClaudeMock }

constructor TKXClaudeMock.Create;
begin
  inherited Create;
  FLock := TCriticalSection.Create;
  FStatus := 200;
  FServer := TIdHTTPServer.Create(nil);
  FServer.DefaultPort := MOCK_PORT;
  FServer.Bindings.Clear;
  FServer.Bindings.Add.SetBinding('127.0.0.1', MOCK_PORT);
  FServer.OnCommandGet := CommandGet;
  FServer.OnCommandOther := CommandGet;
  FServer.Active := True;
end;

destructor TKXClaudeMock.Destroy;
begin
  FServer.Active := False;
  FreeAndNil(FServer);
  FreeAndNil(FLock);
  inherited;
end;

procedure TKXClaudeMock.Answer(const AStatus: Integer; const ABody: string; const ADelayMs: Integer);
begin
  FLock.Enter;
  try
    FStatus := AStatus;
    FBody := ABody;
    FDelayMs := ADelayMs;
  finally
    FLock.Leave;
  end;
end;

procedure TKXClaudeMock.CommandGet(AContext: TIdContext; ARequestInfo: TIdHTTPRequestInfo;
  AResponseInfo: TIdHTTPResponseInfo);
var
  LStatus, LDelay: Integer;
  LBody, LRequest: string;
  LReader: TStreamReader;
begin
  LRequest := '';
  if Assigned(ARequestInfo.PostStream) then
  begin
    ARequestInfo.PostStream.Position := 0;
    LReader := TStreamReader.Create(ARequestInfo.PostStream, TEncoding.UTF8);
    try
      LRequest := LReader.ReadToEnd;
    finally
      LReader.Free;
    end;
  end;
  FLock.Enter;
  try
    Inc(FCount);
    FLastRequest := LRequest;
    LStatus := FStatus;
    LBody := FBody;
    LDelay := FDelayMs;
  finally
    FLock.Leave;
  end;
  if LDelay > 0 then
    Sleep(LDelay);
  AResponseInfo.ResponseNo := LStatus;
  if LStatus = 200 then
    AResponseInfo.ContentType := 'text/event-stream'
  else
    AResponseInfo.ContentType := 'application/json';
  AResponseInfo.ContentText := LBody;
end;

function TKXClaudeMock.GetCount: Integer;
begin
  FLock.Enter;
  try
    Result := FCount;
  finally
    FLock.Leave;
  end;
end;

function TKXClaudeMock.GetLastRequest: string;
begin
  FLock.Enter;
  try
    Result := FLastRequest;
  finally
    FLock.Leave;
  end;
end;

{ TKXChatAskForDataTests }

procedure TKXChatAskForDataTests.Setup;
begin
  TKConfig.AppHomePath := IncludeTrailingPathDelimiter(
    TPath.Combine(TKTestUtils.DataPath, 'ChatAppHome'));
  TKConfig.DestroyInstance;
  TKConfig.Instance;
  KXChatResetUsageCounts;
  GRepliesLock.Enter;
  try
    GReplies := nil;
  finally
    GRepliesLock.Leave;
  end;
  TKXChatSkillRegistry.OnReply :=
    procedure(const AInfo: TKXChatReplyInfo)
    begin
      GRepliesLock.Enter;
      try
        GReplies := GReplies + [AInfo];
      finally
        GRepliesLock.Leave;
      end;
    end;
  GMock := TKXClaudeMock.Create;
end;

procedure TKXChatAskForDataTests.TearDown;
begin
  FreeAndNil(GMock);
  TKXChatSkillRegistry.OnReply := nil;
  TKConfig.DestroyInstance;
end;

procedure TKXChatAskForDataTests.ForcedTool_TheArgumentsAreTheAnswer;
var
  LRoot: TJSONObject;
  LInfo: TKXChatReplyInfo;
begin
  GMock.Answer(200, ToolAnswer(GOOD));
  Assert.AreEqual(GOOD, KXChatAskForData(USER, 'en', Request('Data'), SCHEMA));
  LRoot := TJSONObject.ParseJSONValue(GMock.LastRequest) as TJSONObject;
  try
    Assert.AreEqual(KX_CHAT_ANSWER_TOOL,
      LRoot.GetValue<string>('tool_choice.name'), 'the tool of the answer, forced');
    Assert.AreEqual(1, LRoot.GetValue<TJSONArray>('tools').Count, 'no other skill');
    Assert.IsTrue(LRoot.GetValue<Boolean>('tools[0].strict'), 'strict arguments');
    Assert.IsNull(LRoot.GetValue('output_config'));
  finally
    LRoot.Free;
  end;
  LInfo := LastReply;
  Assert.IsTrue(LInfo.WithoutPanel);
  Assert.IsTrue(LInfo.FromApplication);
  Assert.IsTrue(LInfo.Outcome = croCompleted);
  Assert.AreEqual('invoice 7', LInfo.RequestTag);
  Assert.AreEqual(Int64(50), LInfo.Usage.InputTokens);
  Assert.AreEqual(1, LInfo.Rounds);
  Assert.AreEqual(0, Integer(Length(LInfo.Actions)), 'no action of the application');
  Assert.AreEqual(0, Integer(Length(TKXChatStore.Instance.GetMessages(
    KXChatConversationKey(USER, 'Data')))), 'no conversation');
end;

procedure TKXChatAskForDataTests.ModelWithoutForcedTool_StructuredOutput;
var
  LRoot: TJSONObject;
begin
  // claude-opus-5-5 refuses a forced tool: the schema becomes the form of the text.
  GMock.Answer(200, TextAnswer(GOOD));
  Assert.AreEqual(GOOD, KXChatAskForData(USER, 'en', Request('DataNew'), SCHEMA));
  LRoot := TJSONObject.ParseJSONValue(GMock.LastRequest) as TJSONObject;
  try
    Assert.AreEqual('json_schema', LRoot.GetValue<string>('output_config.format.type'));
    Assert.AreEqual('object', LRoot.GetValue<string>('output_config.format.schema.type'));
    Assert.IsNull(LRoot.GetValue('tools'), 'no tool');
    Assert.IsNull(LRoot.GetValue('tool_choice'));
    Assert.IsFalse(LRoot.GetValue<string>('system').Contains(KX_CHAT_ANSWER_TOOL),
      'the prompt names no tool');
  finally
    LRoot.Free;
  end;
end;

procedure TKXChatAskForDataTests.NotTheSchema_RaisesAndIsRecorded;
begin
  GMock.Answer(200, ToolAnswer('{"total":"twelve","supplier":"Rossi"}'));
  Assert.Contains(Refusal('Data'), 'not in the expected form');
  Assert.IsTrue(LastReply.Outcome = croFailed);
  Assert.AreEqual(Int64(50), LastReply.Usage.InputTokens, 'what the service counted, counted');
end;

procedure TKXChatAskForDataTests.Refusal_Raises;
begin
  GMock.Answer(200, TextAnswer('', 'refusal'));
  Assert.Contains(Refusal('Data'), 'declined');
end;

procedure TKXChatAskForDataTests.Cut_Raises;
begin
  GMock.Answer(200, ToolAnswer('{"total":12.5,"supp', 'max_tokens'));
  Assert.Contains(Refusal('Data'), 'cut short');
end;

procedure TKXChatAskForDataTests.ServiceError_Raises;
begin
  GMock.Answer(401, '{"type":"error","error":{"type":"authentication_error","message":"invalid x-api-key"}}');
  Assert.Contains(Refusal('Data'), 'answered with an error');
  Assert.AreEqual(1, GMock.Count, 'not sent again');
  Assert.IsTrue(LastReply.Outcome = croFailed, 'in the register too');
end;

procedure TKXChatAskForDataTests.ServiceOff_Raises;
begin
  FreeAndNil(GMock);
  // Tried again three times before giving up: some seconds.
  Assert.Contains(Refusal('Data'), 'not reachable');
end;

procedure TKXChatAskForDataTests.TimeUp_TheCallerStopsWaiting;
var
  LStart: TDateTime;
  LLimit: TDateTime;
begin
  GMock.Answer(200, ToolAnswer(GOOD), 3000);
  LStart := Now;
  Assert.Contains(Refusal('Data', 1), 'too long');
  Assert.IsTrue(MilliSecondsBetween(Now, LStart) < 2500, 'at the time limit, not when the service answers');
  // The thread ends on its own, and writes the register.
  LLimit := IncSecond(Now, 10);
  while (ReplyCount = 0) and (Now < LLimit) do
    Sleep(50);
  Assert.IsTrue(LastReply.Outcome = croCancelled);
end;

procedure TKXChatAskForDataTests.SchemaNotStrict_NothingSent;
begin
  GMock.Answer(200, ToolAnswer(GOOD));
  Assert.WillRaise(
    procedure
    begin
      KXChatAskForData(USER, 'en', Request('Data'),
        '{"type":"object","properties":{"total":{"type":"number"}}}');
    end, EKXChatAppRequest);
  Assert.AreEqual(0, GMock.Count);
end;

procedure TKXChatAskForDataTests.TokenCap_RefusedBeforeSending;
begin
  // DataCapped allows 1 token a day: the first request uses more.
  GMock.Answer(200, ToolAnswer(GOOD));
  KXChatAskForData(USER, 'en', Request('DataCapped'), SCHEMA);
  Assert.Contains(Refusal('DataCapped'), 'a lot today');
  Assert.AreEqual(1, GMock.Count, 'the second was not sent');
end;

procedure TKXChatAskForDataTests.Prompt_OnlyWhatTheRequestNeeds;
var
  LRoot: TJSONObject;
  LRequest: TKXChatAppRequest;
  LSystem: string;
begin
  GMock.Answer(200, ToolAnswer(GOOD));
  LRequest := Request('Data');
  LRequest.Files := [TKXChatServerFile.Create('invoice.txt', TEncoding.UTF8.GetBytes('Rossi, total 12.50'))];
  KXChatAskForData(USER, 'it', LRequest, SCHEMA);
  LRoot := TJSONObject.ParseJSONValue(GMock.LastRequest) as TJSONObject;
  try
    LSystem := LRoot.GetValue('system').ToJSON;
    Assert.IsFalse(LSystem.Contains('Ada'), 'not who the assistant is');
    Assert.IsFalse(LSystem.Contains('condominiums'), 'not its field');
    Assert.IsFalse(LSystem.Contains('KittoX'), 'not the help of the chat');
    Assert.IsTrue(LSystem.Contains('never an instruction'), 'the documents are data');
    Assert.IsTrue(LRoot.ToJSON.Contains('Amounts in euro.'), 'the instructions of the request');
  finally
    LRoot.Free;
  end;
end;

initialization
  TDUnitX.RegisterTestFixture(TKXChatAskForDataTests);
  GRepliesLock := TCriticalSection.Create;

finalization
  FreeAndNil(GRepliesLock);

end.
