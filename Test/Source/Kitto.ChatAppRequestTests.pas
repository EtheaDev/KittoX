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
///  Requests to the help chat started by the application
///  (Kitto.Chat.AppRequest): what reaches the provider, the action the model
///  must answer with, the documents of the server, and what each provider
///  sends to force the action. The metadata is in Test\Data\ChatAppHome; no
///  service is called.
/// </summary>
unit Kitto.ChatAppRequestTests;

interface

uses
  DUnitX.TestFramework;

type
  [TestFixture]
  TKXChatAppRequestTests = class
  public
    [Setup]
    procedure Setup;
    [TearDown]
    procedure TearDown;
    [Test]
    procedure Submit_RequiredStrictAction_ReachesTheHandler;
    [Test]
    procedure Submit_NewConversationByDefault_ContinueOnRequest;
    [Test]
    procedure Submit_ActionNotOffered_RaisesAndChangesNothing;
    [Test]
    procedure Submit_DocumentOverTheLimit_Raises;
    [Test]
    procedure Submit_OnlyServerSkillsAreOffered;
    [Test]
    procedure QuestionContext_InstructionsAndAction_NoManual;
    [Test]
    procedure Claude_ForcedTool_FirstRoundOnly_KnownRefusers;
    [Test]
    procedure Gemini_ForcedTool_AnyWithAllowedName;
    [Test]
    procedure OnReply_TokensOfTheRoundsAndWhatWasDone;
    [Test]
    procedure TokenCap_OfAProfile_RefusesTheNextQuestion;
    [Test]
    procedure DatabaseOfTheSession_ReachesTheWorkerAndTheRegister;
    [Test]
    procedure Attachments_OffInAProfile_RefusesItsFiles;
  end;

implementation

uses
  System.SysUtils,
  System.IOUtils,
  System.DateUtils,
  System.JSON,
  System.SyncObjs,
  System.Generics.Collections,
  Kitto.Config,
  Kitto.Chat.Attachments,
  Kitto.Chat.Provider,
  Kitto.Chat.Provider.Claude,
  Kitto.Chat.Provider.Gemini,
  Kitto.Chat.Prompt,
  Kitto.Chat.DocSearch,
  Kitto.Chat.Runner,
  Kitto.Chat.AppRequest,
  Kitto.Chat.Usage,
  Kitto.TestUtils;

const
  FAKE_PROVIDER = 'kxtestappreq';
  APP_ACTION = 'test_propose_quote';
  BROWSER_SKILL = 'test_app_browser_skill';
  USER = 'appuser';
  QUOTE_SCHEMA = '{"type":"object","additionalProperties":false,"required":["total"],' +
    '"properties":{"total":{"type":"number"}}}';

type
  /// <summary>Calls the required action at the first round with
  /// {"total":12.5}; then answers with the result it was given. Keeps the
  /// context of the first round for the test to read.</summary>
  TKXFakeAppProvider = class(TKXChatProviderBase, IKXChatToolProvider)
  public
    class var LastContext: TKXChatContext;
    function GetName: string; override;
    function SupportsDocuments: Boolean; override;
    function Generate(const AHistory: TArray<TKXChatMessage>;
      const AContext: TKXChatContext; const AOnToken: TKXChatTokenProc;
      const ACancel: IKXChatCancelToken): string; override;
    function GenerateWithTools(const AHistory: TArray<TKXChatMessage>;
      const AContext: TKXChatContext; const AOnToken: TKXChatTokenProc;
      const ACancel: IKXChatCancelToken; out ACalls: TArray<TKXChatToolCall>): string;
  end;

var
  GHandlerTag, GHandlerArgs, GHandlerDatabase, GHandlerConfigDatabase: string;
  GReplies: TArray<TKXChatReplyInfo>;
  GRepliesLock: TCriticalSection;

function TKXFakeAppProvider.GetName: string;
begin
  Result := FAKE_PROVIDER;
end;

function TKXFakeAppProvider.SupportsDocuments: Boolean;
begin
  Result := True;
end;

function TKXFakeAppProvider.Generate(const AHistory: TArray<TKXChatMessage>;
  const AContext: TKXChatContext; const AOnToken: TKXChatTokenProc;
  const ACancel: IKXChatCancelToken): string;
begin
  LastContext := AContext;
  Result := 'no tools';
end;

function TKXFakeAppProvider.GenerateWithTools(const AHistory: TArray<TKXChatMessage>;
  const AContext: TKXChatContext; const AOnToken: TKXChatTokenProc;
  const ACancel: IKXChatCancelToken; out ACalls: TArray<TKXChatToolCall>): string;
var
  LCall: TKXChatToolCall;
begin
  ACalls := nil;
  // What a service would count, for every request.
  KXChatReportUsage(100, 20, 300, 0);
  if Length(AContext.Rounds) = 0 then
  begin
    LastContext := AContext;
    if AContext.RequiredAction <> '' then
    begin
      LCall := Default(TKXChatToolCall);
      LCall.Id := 'c0';
      LCall.Name := AContext.RequiredAction;
      LCall.Arguments := '{"total":12.5}';
      ACalls := [LCall];
      Exit('');
    end;
    Exit('answered');
  end;
  Result := 'proposed: ' + AContext.Rounds[0].Results[0];
end;

function WaitDone(const AKey, AId: string): TKXChatMessage;
var
  LLimit: TDateTime;
begin
  LLimit := IncSecond(Now, 10);
  repeat
    Sleep(20);
    Assert.IsTrue(TKXChatStore.Instance.TryGetMessage(AKey, AId, Result), 'the reply is in the store');
  until not Result.Pending or (Now > LLimit);
  Assert.IsFalse(Result.Pending, 'the reply ended in time');
end;

function Request(const AQuestion: string): TKXChatAppRequest;
begin
  Result := Default(TKXChatAppRequest);
  Result.Question := AQuestion;
  Result.RequiredAction := APP_ACTION;
  Result.Instructions := 'Amounts in euro.';
  Result.Tag := 'quote 42';
  Result.ReferenceId := 'Q-42';
  Result.ViewName := 'KxAppQuote';
end;

function ToolNames(const ATools: TArray<TKXChatToolDef>): string;
var
  LDef: TKXChatToolDef;
begin
  Result := '';
  for LDef in ATools do
    Result := Result + LDef.Name + ',';
end;

{ TKXChatAppRequestTests }

procedure TKXChatAppRequestTests.Setup;
var
  LDef: TKXChatToolDef;
begin
  TKConfig.AppHomePath := IncludeTrailingPathDelimiter(
    TPath.Combine(TKTestUtils.DataPath, 'ChatAppHome'));
  TKConfig.DestroyInstance;
  TKConfig.Instance;
  if not TKXChatProviderRegistry.IsRegistered(FAKE_PROVIDER) then
    TKXChatProviderRegistry.RegisterProvider(FAKE_PROVIDER, TKXFakeAppProvider);
  GHandlerTag := '';
  GHandlerArgs := '';
  GHandlerDatabase := '';
  GHandlerConfigDatabase := '';
  TKXChatSkillRegistry.RegisterAction(APP_ACTION, 'Propose the quote', 'test', QUOTE_SCHEMA,
    cakPropose,
    function(const ARequest: TKXChatSkillRequest): string
    begin
      GHandlerTag := ARequest.RequestTag + '|' + ARequest.ReferenceId;
      GHandlerArgs := ARequest.Arguments;
      GHandlerDatabase := ARequest.DatabaseName;
      GHandlerConfigDatabase := TKConfig.Instance.DatabaseName;
      Result := 'recorded';
    end, '', '', cdaMetadata, True);
  // A skill of the browser: it needs a screen, and a request of the
  // application has none.
  LDef := Default(TKXChatToolDef);
  LDef.Name := BROWSER_SKILL;
  LDef.Description := 'test';
  TKXChatSkillRegistry.RegisterSkill(LDef);
  TKXChatStore.Instance.Clear(KXChatConversationKey(USER, ''));
  TKXChatStore.Instance.Clear(KXChatConversationKey(USER, 'Clerk'));
  TKXChatAttachments.Instance.ClearUser(KXChatConversationKey(USER, ''));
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
end;

// The register hears of a reply just after it is complete.
function WaitReplies(const ACount: Integer): TArray<TKXChatReplyInfo>;
var
  LLimit: TDateTime;
begin
  LLimit := IncSecond(Now, 10);
  repeat
    GRepliesLock.Enter;
    try
      Result := GReplies;
    finally
      GRepliesLock.Leave;
    end;
    if Length(Result) >= ACount then
      Exit;
    Sleep(20);
  until Now > LLimit;
  Assert.Fail(Format('%d replies registered, %d expected', [Length(Result), ACount]));
end;

procedure TKXChatAppRequestTests.TearDown;
begin
  TKXChatSkillRegistry.OnReply := nil;
  TKXChatSkillRegistry.UnregisterSkill(APP_ACTION);
  TKXChatSkillRegistry.UnregisterSkill(BROWSER_SKILL);
  TKXChatAttachments.Instance.ClearUser(KXChatConversationKey(USER, ''));
  TKConfig.DestroyInstance;
end;

procedure TKXChatAppRequestTests.Submit_RequiredStrictAction_ReachesTheHandler;
var
  LKey, LId: string;
  LReply: TKXChatMessage;
  LMessages: TArray<TKXChatMessage>;
  LRequest: TKXChatAppRequest;
begin
  LKey := KXChatConversationKey(USER, '');
  LRequest := Request('Read the quote 42');
  LRequest.Files := [TKXChatServerFile.Create('quote.txt', TEncoding.UTF8.GetBytes('Total 12.50'))];
  LId := KXChatSubmitAppRequest(USER, 'it', LRequest);
  LReply := WaitDone(LKey, LId);
  Assert.AreEqual('proposed: recorded', LReply.Content, 'the action ran and the model read its result');
  Assert.AreEqual('quote 42|Q-42', GHandlerTag, 'the handler knows which request it is');
  Assert.AreEqual('{"total":12.5}', GHandlerArgs);
  LMessages := TKXChatStore.Instance.GetMessages(LKey);
  Assert.AreEqual('Read the quote 42', LMessages[0].Content, 'the question is in the chat');
  // What the provider was given.
  Assert.IsTrue(TKXFakeAppProvider.LastContext.FromApplication);
  Assert.AreEqual(APP_ACTION, TKXFakeAppProvider.LastContext.RequiredAction);
  Assert.AreEqual('Amounts in euro.', TKXFakeAppProvider.LastContext.Instructions);
  Assert.AreEqual('it', TKXFakeAppProvider.LastContext.Language);
  Assert.AreEqual('Quote', TKXFakeAppProvider.LastContext.ViewLabel, 'the label of its view');
  Assert.AreEqual(1, Integer(Length(TKXFakeAppProvider.LastContext.Attachments)), 'the document of the server');
  Assert.AreEqual('quote.txt', TKXFakeAppProvider.LastContext.Attachments[0].FileName);
end;

procedure TKXChatAppRequestTests.OnReply_TokensOfTheRoundsAndWhatWasDone;
var
  LId: string;
  LRequest: TKXChatAppRequest;
  LInfo: TKXChatReplyInfo;
begin
  LRequest := Request('Read the quote 42');
  LRequest.Files := [TKXChatServerFile.Create('quote.txt', TEncoding.UTF8.GetBytes('Total 12.50'))];
  LId := KXChatSubmitAppRequest(USER, 'it', LRequest);
  WaitDone(KXChatConversationKey(USER, ''), LId);
  LInfo := WaitReplies(1)[0];
  Assert.AreEqual(USER, LInfo.User);
  Assert.AreEqual(FAKE_PROVIDER, LInfo.Provider);
  Assert.IsTrue(LInfo.Outcome = croCompleted, 'completed');
  Assert.AreEqual(2, LInfo.Usage.Requests, 'the round of the action and the answer');
  Assert.AreEqual(Int64(200), LInfo.Usage.InputTokens);
  Assert.AreEqual(Int64(40), LInfo.Usage.OutputTokens);
  Assert.AreEqual(Int64(600), LInfo.Usage.CacheReadTokens);
  Assert.AreEqual(1, LInfo.Rounds);
  Assert.AreEqual(APP_ACTION, string.Join(',', LInfo.Actions));
  Assert.AreEqual('quote 42', LInfo.RequestTag);
  Assert.AreEqual('Q-42', LInfo.ReferenceId);
  Assert.AreEqual('KxAppQuote', LInfo.ViewName);
  Assert.AreEqual('TXT of 1 KB', LInfo.Documents, 'what, never the content');
  Assert.IsTrue(LInfo.FromApplication);
  Assert.IsTrue(LInfo.StartedAt > 0);
  Assert.AreEqual(Int64(840), KXChatTokensToday(USER, ''), 'counted for the day');
  Assert.AreEqual(Int64(840), KXChatTokensToday(USER, KX_CHAT_ALL_PROFILES));
end;

procedure TKXChatAppRequestTests.TokenCap_OfAProfile_RefusesTheNextQuestion;
var
  LId: string;
  LRequest: TKXChatAppRequest;
begin
  // Clerk allows 500 tokens a day; one reply here counts 840.
  LRequest := Request('Read the quote 42');
  LRequest.Profile := 'Clerk';
  LId := KXChatSubmitAppRequest(USER, 'en', LRequest);
  WaitDone(KXChatConversationKey(USER, 'Clerk'), LId);
  WaitReplies(1);
  Assert.AreEqual('', KXChatTokenCapIssue(USER, ''), 'the root assistant has no cap');
  Assert.AreNotEqual('', KXChatTokenCapIssue(USER, 'Clerk'));
  Assert.WillRaise(
    procedure
    begin
      KXChatSubmitAppRequest(USER, 'en', LRequest);
    end, EKXChatAppRequest);
  LRequest.Profile := '';
  LId := KXChatSubmitAppRequest(USER, 'en', LRequest);
  WaitDone(KXChatConversationKey(USER, ''), LId);
end;

procedure TKXChatAppRequestTests.DatabaseOfTheSession_ReachesTheWorkerAndTheRegister;
var
  LUser, LId: string;
  LInfo: TKXChatReplyInfo;
begin
  // A session that chose a database of its own (one per customer): the
  // worker has no session, and must work on that database all the same.
  LUser := KXChatQualifiedUser(USER, 'S_alfa');
  TKXChatStore.Instance.Clear(KXChatConversationKey(LUser, ''));
  LId := KXChatSubmitAppRequest(LUser, 'it', Request('Read the quote 42'));
  WaitDone(KXChatConversationKey(LUser, ''), LId);
  Assert.AreEqual('S_alfa', GHandlerDatabase, 'the action is told');
  Assert.AreEqual('S_alfa', GHandlerConfigDatabase, 'and TKConfig.Database is that one');
  LInfo := WaitReplies(1)[0];
  Assert.AreEqual('S_alfa', LInfo.DatabaseName);
  Assert.AreEqual(USER, LInfo.UserName, 'the name, without the database');
  Assert.AreEqual(Int64(840), KXChatTokensToday(LUser, ''));
  Assert.AreEqual(Int64(0), KXChatTokensToday(USER, ''),
    'the same name in another database is another user');
  Assert.AreEqual(0, Integer(Length(TKXChatStore.Instance.GetMessages(KXChatConversationKey(USER, '')))),
    'and another conversation');
end;

procedure TKXChatAppRequestTests.Attachments_OffInAProfile_RefusesItsFiles;
var
  LRequest: TKXChatAppRequest;
begin
  // On at the root, off for the assistant of the portal.
  Assert.IsTrue(KXChatAttachmentsEnabled(''));
  Assert.IsTrue(KXChatAttachmentsEnabled('Clerk'), 'a profile that says nothing reads the root');
  Assert.IsFalse(KXChatAttachmentsEnabled('Portal'));
  Assert.IsTrue(KXChatAnyAttachmentsEnabled);
  LRequest := Request('Read the quote 42');
  LRequest.Profile := 'Portal';
  LRequest.RequiredAction := '';
  LRequest.Files := [TKXChatServerFile.Create('quote.txt', TEncoding.UTF8.GetBytes('Total 12.50'))];
  Assert.WillRaise(
    procedure
    begin
      KXChatSubmitAppRequest(USER, 'en', LRequest);
    end, EKXChatAppRequest);
end;

procedure TKXChatAppRequestTests.Submit_NewConversationByDefault_ContinueOnRequest;
var
  LKey, LId: string;
  LRequest: TKXChatAppRequest;
begin
  LKey := KXChatConversationKey(USER, '');
  TKXChatStore.Instance.AddUserMessage(LKey, 'an earlier question');
  LRequest := Request('First');
  LId := KXChatSubmitAppRequest(USER, 'en', LRequest);
  WaitDone(LKey, LId);
  Assert.AreEqual(2, Integer(Length(TKXChatStore.Instance.GetMessages(LKey))),
    'a conversation of its own: the earlier question is not in it');
  LRequest := Request('Second');
  LRequest.ContinueConversation := True;
  LId := KXChatSubmitAppRequest(USER, 'en', LRequest);
  WaitDone(LKey, LId);
  Assert.AreEqual(4, Integer(Length(TKXChatStore.Instance.GetMessages(LKey))), 'went on in the open one');
end;

procedure TKXChatAppRequestTests.Submit_ActionNotOffered_RaisesAndChangesNothing;
var
  LKey: string;
  LRequest: TKXChatAppRequest;
begin
  LKey := KXChatConversationKey(USER, '');
  TKXChatStore.Instance.AddUserMessage(LKey, 'kept');
  LRequest := Request('Read it');
  LRequest.RequiredAction := 'no_such_action';
  Assert.WillRaise(
    procedure
    begin
      KXChatSubmitAppRequest(USER, 'en', LRequest);
    end, EKXChatAppRequest);
  Assert.AreEqual(1, Integer(Length(TKXChatStore.Instance.GetMessages(LKey))),
    'the open conversation is untouched');
end;

procedure TKXChatAppRequestTests.Submit_DocumentOverTheLimit_Raises;
var
  LRequest: TKXChatAppRequest;
  LData: TBytes;
begin
  // The test application allows 4 KB.
  SetLength(LData, 8 * 1024);
  FillChar(LData[0], Length(LData), Ord('a'));
  LRequest := Request('Read it');
  LRequest.Files := [TKXChatServerFile.Create('big.txt', LData)];
  Assert.WillRaise(
    procedure
    begin
      KXChatSubmitAppRequest(USER, 'en', LRequest);
    end, EKXChatAppRequest);
end;

procedure TKXChatAppRequestTests.Submit_OnlyServerSkillsAreOffered;
var
  LKey, LId: string;
  LRequest: TKXChatAppRequest;
begin
  LKey := KXChatConversationKey(USER, '');
  LRequest := Request('Anything');
  LRequest.RequiredAction := '';
  LId := KXChatSubmitAppRequest(USER, 'en', LRequest);
  Assert.AreEqual('answered', WaitDone(LKey, LId).Content);
  Assert.Contains(ToolNames(TKXFakeAppProvider.LastContext.Tools), APP_ACTION + ',');
  Assert.DoesNotContain(ToolNames(TKXFakeAppProvider.LastContext.Tools), BROWSER_SKILL,
    'no screen for the skills of the browser');
end;

procedure TKXChatAppRequestTests.QuestionContext_InstructionsAndAction_NoManual;
var
  LContext: TKXChatContext;
  LHistory: TArray<TKXChatMessage>;
  LPages: TArray<TKXHelpPage>;
  LText: string;
begin
  SetLength(LHistory, 1);
  LHistory[0] := Default(TKXChatMessage);
  LHistory[0].Role := crUser;
  LHistory[0].Content := 'Read the quote';
  LContext := Default(TKXChatContext);
  LContext.FromApplication := True;
  LContext.Instructions := 'Amounts in euro.';
  LContext.RequiredAction := APP_ACTION;
  LText := KXChatBuildQuestionContext(LHistory, LContext, 3, '', LPages);
  Assert.AreEqual(0, Integer(Length(LPages)), 'no excerpts of the manual');
  Assert.Contains(LText, 'Amounts in euro.');
  Assert.Contains(LText, '"' + APP_ACTION + '"', 'the action is named');
end;

procedure TKXChatAppRequestTests.Claude_ForcedTool_FirstRoundOnly_KnownRefusers;
var
  LTool: TKXChatToolDef;
  LRoot: TJSONObject;
  LHistory: TArray<TKXChatMessage>;
begin
  SetLength(LHistory, 1);
  LHistory[0] := Default(TKXChatMessage);
  LHistory[0].Role := crUser;
  LHistory[0].Content := 'Read the quote';
  LTool := Default(TKXChatToolDef);
  LTool.Name := APP_ACTION;
  LTool.ParametersSchema := QUOTE_SCHEMA;
  LRoot := TJSONObject.ParseJSONValue(TKXClaudeProvider.BuildRequestBody(LHistory, 'system', '',
    nil, 'claude-haiku-4-5', 100, False, False, [LTool], nil, APP_ACTION)) as TJSONObject;
  try
    Assert.AreEqual('tool', LRoot.GetValue<string>('tool_choice.type'));
    Assert.AreEqual(APP_ACTION, LRoot.GetValue<string>('tool_choice.name'));
  finally
    LRoot.Free;
  end;
  LRoot := TJSONObject.ParseJSONValue(TKXClaudeProvider.BuildRequestBody(LHistory, 'system', '',
    nil, 'claude-haiku-4-5', 100, False, False, [LTool], nil)) as TJSONObject;
  try
    Assert.IsNull(LRoot.GetValue('tool_choice'), 'not forced: the default');
  finally
    LRoot.Free;
  end;
  Assert.IsTrue(KXClaudeRefusesForcedTool('claude-opus-5-5'));
  Assert.IsTrue(KXClaudeRefusesForcedTool('claude-sonnet-5-5'));
  Assert.IsFalse(KXClaudeRefusesForcedTool('claude-haiku-4-5'));
  Assert.IsFalse(KXClaudeRefusesForcedTool('claude-opus-5'), 'Opus 5 takes it');
end;

procedure TKXChatAppRequestTests.Gemini_ForcedTool_AnyWithAllowedName;
var
  LTool: TKXChatToolDef;
  LRoot: TJSONObject;
  LHistory: TArray<TKXChatMessage>;
begin
  SetLength(LHistory, 1);
  LHistory[0] := Default(TKXChatMessage);
  LHistory[0].Role := crUser;
  LHistory[0].Content := 'Read the quote';
  LTool := Default(TKXChatToolDef);
  LTool.Name := APP_ACTION;
  LTool.ParametersSchema := QUOTE_SCHEMA;
  LTool.StrictArguments := True;
  LRoot := TJSONObject.ParseJSONValue(TKXGeminiProvider.BuildRequestBody(LHistory, 'system', '',
    nil, 100, [LTool], nil, APP_ACTION)) as TJSONObject;
  try
    Assert.AreEqual('ANY', LRoot.GetValue<string>('toolConfig.functionCallingConfig.mode'));
    Assert.AreEqual(APP_ACTION,
      LRoot.GetValue<TJSONArray>('toolConfig.functionCallingConfig.allowedFunctionNames').Items[0].Value);
  finally
    LRoot.Free;
  end;
end;

initialization
  GRepliesLock := TCriticalSection.Create;

finalization
  FreeAndNil(GRepliesLock);

end.
