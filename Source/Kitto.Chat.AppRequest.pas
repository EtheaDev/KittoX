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
///  A request to the assistant started by the application instead of typed by
///  the user: a button "Read the quote" on a record, or the application's own
///  code. The question is decided by the server, the documents come from the
///  server, the application may add instructions for this request and name
///  the action the model must answer with (usually an action with strict
///  arguments: the data extracted). The conversation is the assistant's
///  ordinary one, so the user sees the question, the answer and the actions
///  in the chat, and may go on asking.
///  <para>Nothing here depends on the web: the caller says who the user is,
///  in which language, and has already checked that the user may talk to the
///  assistant (the web side does it in <c>KXChatAskFromApplication</c>).</para>
/// </summary>
unit Kitto.Chat.AppRequest;

{$I Kitto.Defines.inc}

interface

uses
  System.SysUtils;

type
  /// <summary>A document of the server that goes with the request: a file
  /// name (its extension decides the kind) and its bytes.</summary>
  TKXChatServerFile = record
    FileName: string;
    Data: TBytes;
    class function Create(const AFileName: string; const AData: TBytes): TKXChatServerFile; static;
  end;

  /// <summary>What the application asks the assistant.</summary>
  TKXChatAppRequest = record
    /// <summary>The question, as the user will see it in the chat.</summary>
    Question: string;
    /// <summary>Documents of the server attached to the conversation: the
    /// limits of <c>HelpChat/Attachments</c> apply.</summary>
    Files: TArray<TKXChatServerFile>;
    /// <summary>Further instructions for this request alone.</summary>
    Instructions: string;
    /// <summary>The action the model must answer with; it must be offered to
    /// the assistant (<c>Skills/Enabled</c>, <c>Skills/Allowed</c>, the
    /// profiles and the resource of the action).</summary>
    RequiredAction: string;
    /// <summary>The assistant (a profile of <c>HelpChat/Profiles</c>; empty:
    /// the one at the root).</summary>
    Profile: string;
    /// <summary>The view the request comes from, for the context.</summary>
    ViewName: string;
    /// <summary>The model, by its name in <c>HelpChat/Models</c>; empty: the
    /// assistant's default.</summary>
    Model: string;
    /// <summary>A free label of the application (its function, the
    /// document): passed to the actions and to the register of the replies.</summary>
    Tag: string;
    /// <summary>The record of the application the request is about (its
    /// key): passed to the actions and written in the register of the replies
    /// (REFERENCE_ID), to find the request again from the record.</summary>
    ReferenceId: string;
    /// <summary>False (the default): the request opens a new conversation,
    /// the one of before stays in the history with its documents gone. True:
    /// it goes on in the open one, with what is attached to it.</summary>
    ContinueConversation: Boolean;
  end;

  /// <summary>The request was not sent: the message says why, in words the
  /// user may be shown.</summary>
  EKXChatAppRequest = class(Exception);

/// <summary>
///  Sends ARequest for the chat user AUser (as the conversation key knows it:
///  see KXChatAnonymousUser) in ALanguage, and returns the id of the reply
///  being written. Only the skills that run on the server are offered: a
///  request of the application has no screen for the others to act on.
///  Raises EKXChatAppRequest when the request cannot be sent: the help chat
///  is off, the action is not offered, a document is refused, the quota is
///  used up, the conversation is busy.
/// </summary>
function KXChatSubmitAppRequest(const AUser, ALanguage: string;
  const ARequest: TKXChatAppRequest): string;

/// <summary>
///  Asks ARequest without the panel and waits for the answer: JSON matching
///  ASchema (a strict schema: see KXChatStrictSchemaIssue), already validated,
///  for the caller to read. For the functions where opening the chat would be
///  in the way: a draft that goes back into the fields of the page, the
///  documents of an upload read one by one.
///  <para>The same assistant as the chat: its provider and model (or
///  ARequest.Model), key and address, the limits of the attachments and
///  Attachments/Enabled of the profile, MaxTokensPerUserPerDay and
///  MaxQuestionsPerHour checked before, the tokens counted after and the reply
///  in the register (OnReply and the table, with WithoutPanel). Not the
///  conversation: the open one is not touched, nothing goes in the history or
///  in the panel. One request to the service, no other skill, no search in
///  the manual. RequiredAction and ContinueConversation are not used.</para>
///  <para>Runs on the caller's thread, which waits at most ATimeoutSeconds.
///  AUser as the chat knows it (KXChatQualifiedUser with the database of the
///  session, when it has one of its own).</para>
///  <para>Raises EKXChatAppRequest, with a message the user may be shown in
///  ALanguage's words, when the assistant is not configured, a limit is
///  reached, the service does not answer or answers with an error, the model
///  declines, the answer is cut or does not match the schema, or the time is
///  up.</para>
/// </summary>
function KXChatAskForData(const AUser, ALanguage: string; const ARequest: TKXChatAppRequest;
  const ASchema: string; const ATimeoutSeconds: Integer = 180): string;

/// <summary>
///  True when the conversation AKey may ask one more question within
///  AMaxPerHour (0 = no limit), and counts it; False when the hour's questions
///  are all used. Shared by the questions typed and those of the application.
/// </summary>
function KXChatTakeQuestionQuota(const AKey: string; const AMaxPerHour: Integer): Boolean;

const
  /// <summary>How many replies of one conversation may be queued or being
  /// written at once.</summary>
  KX_CHAT_MAX_ACTIVE_REPLIES = 3;
  /// <summary>The tool whose arguments are the answer of KXChatAskForData.</summary>
  KX_CHAT_ANSWER_TOOL = 'give_answer';

implementation

uses
  System.Classes,
  System.SyncObjs,
  System.DateUtils,
  System.JSON,
  System.Net.URLClient,
  System.Generics.Collections,
  EF.Localization,
  EF.Logger,
  Kitto.Config,
  Kitto.Metadata.Views,
  Kitto.Chat.Attachments,
  Kitto.Chat.History,
  Kitto.Chat.Provider,
  Kitto.Chat.Runner,
  Kitto.Web.Session,
  Kitto.Chat.Schema,
  Kitto.Chat.Usage;

{ TKXChatServerFile }

class function TKXChatServerFile.Create(const AFileName: string; const AData: TBytes): TKXChatServerFile;
begin
  Result.FileName := AFileName;
  Result.Data := AData;
end;

var
  // The questions of each conversation in the last hour, for the quota.
  // Single instance, like the other throttles.
  GQuestionTimes: TDictionary<string, TArray<TDateTime>>;
  GQuestionTimesLock: TCriticalSection;

function KXChatTakeQuestionQuota(const AKey: string; const AMaxPerHour: Integer): Boolean;
var
  LNow, LFrom: TDateTime;
  LTimes, LKept: TArray<TDateTime>;
  LTime: TDateTime;
  LPair: TPair<string, TArray<TDateTime>>;
  LStale: TArray<string>;
  LStaleKey: string;
begin
  if AMaxPerHour <= 0 then
    Exit(True);
  LNow := Now;
  LFrom := IncHour(LNow, -1);
  GQuestionTimesLock.Enter;
  try
    // Pruned at every use: users that asked nothing for an hour go.
    LStale := [];
    for LPair in GQuestionTimes do
      if (Length(LPair.Value) = 0) or (LPair.Value[High(LPair.Value)] < LFrom) then
        LStale := LStale + [LPair.Key];
    for LStaleKey in LStale do
      GQuestionTimes.Remove(LStaleKey);
    LKept := [];
    if GQuestionTimes.TryGetValue(AKey, LTimes) then
      for LTime in LTimes do
        if LTime >= LFrom then
          LKept := LKept + [LTime];
    Result := Length(LKept) < AMaxPerHour;
    if Result then
      LKept := LKept + [LNow];
    GQuestionTimes.AddOrSetValue(AKey, LKept);
  finally
    GQuestionTimesLock.Leave;
  end;
end;

// The skills of the assistant that run on the server: the browser's need the
// screen the user is on, and a request of the application has none.
function ServerTools(const AProfile: string): TArray<TKXChatToolDef>;
var
  LDef: TKXChatToolDef;
begin
  Result := nil;
  for LDef in KXChatSkillTools(AProfile) do
    if Assigned(LDef.Handler) then
      Result := Result + [LDef];
end;

function HasTool(const ATools: TArray<TKXChatToolDef>; const AName: string): Boolean;
var
  LDef: TKXChatToolDef;
begin
  for LDef in ATools do
    if SameText(LDef.Name, AName) then
      Exit(True);
  Result := False;
end;

function KXChatSubmitAppRequest(const AUser, ALanguage: string;
  const ARequest: TKXChatAppRequest): string;
var
  LProfile, LKey, LError, LProvider, LAssistantId: string;
  LTools: TArray<TKXChatToolDef>;
  LFile: TKXChatServerFile;
  LAttachment: TKXChatAttachment;
  LContext: TKXChatContext;
  LView: TKView;
begin
  if not TKConfig.Instance.Config.GetBoolean('HelpChat/Enabled') then
    raise EKXChatAppRequest.Create(_('The assistant is not enabled in this application.'));
  if Trim(ARequest.Question) = '' then
    raise EKXChatAppRequest.Create('A request to the assistant needs a question.');
  LProfile := KXChatCanonicalProfile(Trim(ARequest.Profile));
  LKey := KXChatConversationKey(AUser, LProfile);

  // Checked before anything changes: a mistake of the configuration must not
  // cost the user the open conversation.
  LTools := ServerTools(LProfile);
  if (ARequest.RequiredAction <> '') and not HasTool(LTools, ARequest.RequiredAction) then
    raise EKXChatAppRequest.CreateFmt('The action %s is not offered to the assistant "%s": ' +
      'check HelpChat/Skills (Enabled, Allowed), DataAccess, and the profiles and resource of the action.',
      [ARequest.RequiredAction, LProfile]);
  if (Length(ARequest.Files) > 0) and not KXChatAttachmentsEnabled(LProfile) then
    raise EKXChatAppRequest.Create(_('Attachments are not enabled for this application.'));
  LError := KXChatTokenCapIssue(AUser, LProfile);
  if LError <> '' then
    raise EKXChatAppRequest.Create(LError);
  if not KXChatTakeQuestionQuota(LKey, KXChatSettingInteger(LProfile, 'MaxQuestionsPerHour', 0)) then
    raise EKXChatAppRequest.Create(
      _('You have asked the assistant many questions in the last hour: please try again later.'));

  TKXChatStore.Instance.Touch(LKey);
  TKXChatHistoryService.Instance.EnsureLoaded(AUser, LProfile);
  if ARequest.ContinueConversation then
  begin
    TKXChatRunner.Instance.ClosePaused(LKey, _('Not continued: a new question was asked.'));
    if TKXChatRunner.Instance.ActiveCount(LKey) >= KX_CHAT_MAX_ACTIVE_REPLIES then
      raise EKXChatAppRequest.Create(
        _('The assistant is still answering: wait for it, or stop it, then ask again.'));
  end
  else
  begin
    // A conversation of its own: the documents of an earlier request do not
    // travel with this one, and the earlier conversation stays in the history.
    TKXChatRunner.Instance.CancelConversation(LKey, _('Not continued: a new conversation was started.'));
    TKXChatHistoryService.Instance.NewChat(AUser, LProfile);
    TKXChatAttachments.Instance.ClearUser(LKey);
  end;

  for LFile in ARequest.Files do
    if not TKXChatAttachments.Instance.TryAdd(LKey, LFile.FileName, LFile.Data,
      KXChatAttachmentLimits, LAttachment, LError) then
      raise EKXChatAppRequest.Create(LFile.FileName + ': ' + LError);

  TKXChatStore.Instance.AddUserMessage(LKey, Trim(ARequest.Question));
  LAssistantId := TKXChatStore.Instance.AddPendingAssistant(LKey);
  try
    LContext := Default(TKXChatContext);
    LContext.UserName := KXChatUserLabel(AUser);
    LContext.Profile := LProfile;
    LContext.Language := ALanguage;
    LContext.FromApplication := True;
    LContext.Instructions := ARequest.Instructions;
    LContext.RequiredAction := ARequest.RequiredAction;
    LContext.RequestTag := ARequest.Tag;
    LContext.ReferenceId := ARequest.ReferenceId;
    LContext.ViewName := ARequest.ViewName;
    if ARequest.ViewName <> '' then
    begin
      LView := TKConfig.Instance.Views.FindView(ARequest.ViewName);
      if Assigned(LView) then
      begin
        LContext.ViewLabel := LView.DisplayLabel;
        LContext.ControllerType := LView.GetString('Controller');
        LContext.ScreenViews := [LView.PersistentName];
      end
      else
        LContext.ViewName := '';
    end;
    if KXChatAttachmentsEnabled(LProfile) then
      LContext.Attachments := TKXChatAttachments.Instance.ItemsOf(LKey);
    LContext.Tools := LTools;
    LContext.Model := KXChatResolveModel(LProfile, Trim(ARequest.Model));
    if LContext.Model.Name <> '' then
      LProvider := LContext.Model.Provider
    else
      LProvider := KXChatSettingRaw(LProfile, 'Provider', KX_CHAT_PROVIDER_STUB);
    TKXChatRunner.Instance.Submit(LKey, LAssistantId, LProvider, LContext,
      KXChatSettingInteger(LProfile, 'HistoryMaxMessages', KX_HELPCHAT_DEF_HISTMAXMSG));
  except
    on E: Exception do
    begin
      TEFLogger.Instance.Log(Format('Help Chat: request of the application not sent (%s): %s',
        [E.ClassName, E.Message]), TEFLogger.LOG_LOW);
      TKXChatStore.Instance.FailAssistant(LKey, LAssistantId,
        _('The question could not be prepared. Please try again.'));
      raise;
    end;
  end;
  // How many, not which: the documents are the application's data.
  TEFLogger.Instance.Log(Format('Help Chat: request of the application, %d document(s)',
    [Length(ARequest.Files)]), TEFLogger.LOG_DETAILED);
  Result := LAssistantId;
end;

type
  // One request without the panel, shared by the caller and the thread that
  // runs it: whichever finishes last frees it. The caller may stop waiting at
  // the time limit; the thread then ends on its own and still writes the
  // register, with what the service really counted.
  IKXChatDataJob = interface
    ['{6E2E8C2B-6A1B-4F07-9B5E-2B7B0B4B3C11}']
    procedure Run;
    function Done: TEvent;
    procedure GiveUp;
    function ResultJson: string;
    function ErrorMessage: string;
  end;

  TKXChatDataJob = class(TInterfacedObject, IKXChatDataJob)
  private
    FProvider: IKXChatToolProvider;
    FContext: TKXChatContext;
    FHistory: TArray<TKXChatMessage>;
    FSchema: string;
    FProviderName: string;
    FUser: string;
    FCancel: IKXChatCancelToken;
    FDone: TEvent;
    FLock: TCriticalSection;
    FGivenUp: Boolean;
    FResult: string;
    FError: string;
    FStart: TDateTime;
    function IsGivenUp: Boolean;
  public
    constructor Create(const AProvider: IKXChatToolProvider; const AContext: TKXChatContext;
      const AQuestion, ASchema, AProviderName, AUser: string);
    destructor Destroy; override;
    procedure Run;
    function Done: TEvent;
    procedure GiveUp;
    function ResultJson: string;
    function ErrorMessage: string;
  end;

// The JSON of an answer given as text (structured output, or a model that
// wrote instead of calling): a fence of Markdown around it is dropped.
function AnswerJson(const AText: string): string;
var
  LStart, LEnd: Integer;
begin
  Result := Trim(AText);
  if Result.StartsWith('```') then
  begin
    LStart := Pos(#10, Result);
    LEnd := Result.LastIndexOf('```');
    if (LStart > 0) and (LEnd >= LStart) then
      Result := Trim(Copy(Result, LStart + 1, LEnd - LStart));
  end;
end;

{ TKXChatDataJob }

constructor TKXChatDataJob.Create(const AProvider: IKXChatToolProvider;
  const AContext: TKXChatContext; const AQuestion, ASchema, AProviderName, AUser: string);
begin
  inherited Create;
  FProvider := AProvider;
  FContext := AContext;
  SetLength(FHistory, 1);
  FHistory[0] := Default(TKXChatMessage);
  FHistory[0].Role := crUser;
  FHistory[0].Content := AQuestion;
  FHistory[0].Created := Now;
  FSchema := ASchema;
  FProviderName := AProviderName;
  FUser := AUser;
  FCancel := TKXChatCancelToken.Create;
  FDone := TEvent.Create(nil, True, False, '');
  FLock := TCriticalSection.Create;
  FStart := Now;
end;

destructor TKXChatDataJob.Destroy;
begin
  FreeAndNil(FDone);
  FreeAndNil(FLock);
  inherited;
end;

function TKXChatDataJob.Done: TEvent;
begin
  Result := FDone;
end;

procedure TKXChatDataJob.GiveUp;
begin
  FLock.Enter;
  try
    FGivenUp := True;
  finally
    FLock.Leave;
  end;
  FCancel.Cancel;
end;

function TKXChatDataJob.IsGivenUp: Boolean;
begin
  FLock.Enter;
  try
    Result := FGivenUp;
  finally
    FLock.Leave;
  end;
end;

function TKXChatDataJob.ResultJson: string;
begin
  Result := FResult;
end;

function TKXChatDataJob.ErrorMessage: string;
begin
  Result := FError;
end;

procedure TKXChatDataJob.Run;
var
  LReply, LJson, LDetail: string;
  LCalls: TArray<TKXChatToolCall>;
  LCall: TKXChatToolCall;
  LStop: TKXChatStop;
  LInfo: TKXChatReplyInfo;
begin
  LDetail := '';
  KXChatTakeReportedUsage;
  KXChatTakeReportedStop;
  // A thread with no session: OnReply, which the application may write to its
  // database, works on the database of the session that asked.
  TKConfig.ClearDatabase;
  TKWebSession.SetThreadDatabaseName(FContext.DatabaseName);
  try
    try
      LReply := FProvider.GenerateWithTools(FHistory, FContext,
        procedure(const AToken: string)
        begin
        end, FCancel, LCalls);
      LStop := KXChatTakeReportedStop;
      if LStop = cstRefused then
      begin
        FError := _('The assistant declined this request.');
        LDetail := 'refusal';
      end
      else if LStop = cstCut then
      begin
        FError := _('The answer of the assistant was cut short: the request may be too long.');
        LDetail := 'max_tokens';
      end
      else
      begin
        LJson := '';
        for LCall in LCalls do
          if SameText(LCall.Name, KX_CHAT_ANSWER_TOOL) then
          begin
            LJson := LCall.Arguments;
            Break;
          end;
        if LJson = '' then
          LJson := AnswerJson(LReply);
        LDetail := KXChatValidateArguments(FSchema, LJson);
        if LDetail <> '' then
          FError := _('The answer of the assistant was not in the expected form: please try again.')
        else
          FResult := LJson;
      end;
    except
      on E: Exception do
      begin
        LDetail := E.Message;
        if IsGivenUp then
          FError := _('The assistant took too long to answer: please try again later.')
        else if E is ENetException then
          FError := _('The assistant service is not reachable: please try again later.')
        else
          FError := _('The assistant service answered with an error: please try again later.');
      end;
    end;
    if IsGivenUp and (FError = '') then
      FError := _('The assistant took too long to answer: please try again later.');

    // In the register as any reply, whatever the outcome.
    LInfo := Default(TKXChatReplyInfo);
    LInfo.User := FUser;
    LInfo.UserName := FContext.UserName;
    LInfo.Profile := FContext.Profile;
    LInfo.Provider := FProviderName;
    LInfo.Model := FContext.Model.Model;
    if LInfo.Model = '' then
      LInfo.Model := KXChatSoleModel(FContext.Profile).Model;
    LInfo.Usage := KXChatTakeReportedUsage;
    LInfo.StartedAt := FStart;
    LInfo.DurationMs := MilliSecondsBetween(Now, FStart);
    if FError = '' then
      LInfo.Outcome := croCompleted
    else if IsGivenUp then
      LInfo.Outcome := croCancelled
    else
      LInfo.Outcome := croFailed;
    LInfo.Error := FError;
    LInfo.Rounds := 1;
    LInfo.ViewName := FContext.ViewName;
    LInfo.RequestTag := FContext.RequestTag;
    LInfo.ReferenceId := FContext.ReferenceId;
    LInfo.Documents := KXChatDescribeDocuments(FContext.Attachments);
    LInfo.FromApplication := True;
    LInfo.WithoutPanel := True;
    LInfo.DatabaseName := FContext.DatabaseName;
    if LDetail <> '' then
      TEFLogger.Instance.Log(Format('Help Chat: request without the panel failed (%s): %s',
        [FContext.RequestTag, LDetail]), TEFLogger.LOG_LOW);
    KXChatRecordReply(LInfo);
  finally
    TKWebSession.SetThreadDatabaseName('');
    TKConfig.ClearDatabase;
    FDone.SetEvent;
  end;
end;

function KXChatAskForData(const AUser, ALanguage: string; const ARequest: TKXChatAppRequest;
  const ASchema: string; const ATimeoutSeconds: Integer): string;
var
  LProfile, LKey, LError, LProviderName, LAttachKey, LDetail: string;
  LFile: TKXChatServerFile;
  LAttachment: TKXChatAttachment;
  LContext: TKXChatContext;
  LView: TKView;
  LProvider: IKXChatProvider;
  LToolProvider: IKXChatToolProvider;
  LAnswerTool: TKXChatToolDef;
  LJob: IKXChatDataJob;
  LTimeout: Cardinal;
begin
  if not TKConfig.Instance.Config.GetBoolean('HelpChat/Enabled') then
    raise EKXChatAppRequest.Create(_('The assistant is not enabled in this application.'));
  if Trim(ARequest.Question) = '' then
    raise EKXChatAppRequest.Create('A request to the assistant needs a question.');
  LError := KXChatStrictSchemaIssue(ASchema);
  if LError <> '' then
    raise EKXChatAppRequest.Create('The schema of the answer is not strict: ' + LError);
  LProfile := KXChatCanonicalProfile(Trim(ARequest.Profile));
  LKey := KXChatConversationKey(AUser, LProfile);
  if (Length(ARequest.Files) > 0) and not KXChatAttachmentsEnabled(LProfile) then
    raise EKXChatAppRequest.Create(_('Attachments are not enabled for this application.'));

  LContext := Default(TKXChatContext);
  LContext.Model := KXChatResolveModel(LProfile, Trim(ARequest.Model));
  if LContext.Model.Name <> '' then
    LProviderName := LContext.Model.Provider
  else
    LProviderName := KXChatSettingRaw(LProfile, 'Provider', KX_CHAT_PROVIDER_STUB);
  LProvider := TKXChatProviderRegistry.CreateProvider(LProviderName, LProfile, LContext.Model);
  LDetail := '';
  if (LProvider as TObject) is TKXChatProviderBase then
    LDetail := TKXChatProviderBase(LProvider as TObject).ConfigurationIssue;
  if not Supports(LProvider, IKXChatToolProvider, LToolProvider) or (LDetail <> '') then
  begin
    TEFLogger.Instance.Log(Format('Help Chat: request without the panel, %s cannot answer it: %s',
      [LProviderName, LDetail]), TEFLogger.LOG_LOW);
    raise EKXChatAppRequest.Create(
      _('The assistant is not configured to answer this request: ask the administrator.'));
  end;

  LError := KXChatTokenCapIssue(AUser, LProfile);
  if LError <> '' then
    raise EKXChatAppRequest.Create(LError);
  if not KXChatTakeQuestionQuota(LKey, KXChatSettingInteger(LProfile, 'MaxQuestionsPerHour', 0)) then
    raise EKXChatAppRequest.Create(
      _('You have asked the assistant many questions in the last hour: please try again later.'));

  // The documents go through the checks of the chat, under a key of their own
  // that no conversation has, and leave at once: the context keeps a copy.
  LAttachKey := 'kx-data:' + TGUID.NewGuid.ToString;
  try
    for LFile in ARequest.Files do
      if not TKXChatAttachments.Instance.TryAdd(LAttachKey, LFile.FileName, LFile.Data,
        KXChatAttachmentLimits, LAttachment, LError) then
        raise EKXChatAppRequest.Create(LFile.FileName + ': ' + LError);
    LContext.Attachments := TKXChatAttachments.Instance.ItemsOf(LAttachKey);
  finally
    TKXChatAttachments.Instance.ClearUser(LAttachKey);
  end;

  LContext.UserName := KXChatUserLabel(AUser);
  LContext.Profile := LProfile;
  LContext.Language := ALanguage;
  LContext.FromApplication := True;
  LContext.Instructions := ARequest.Instructions;
  LContext.RequestTag := ARequest.Tag;
  LContext.ReferenceId := ARequest.ReferenceId;
  LContext.DatabaseName := KXChatDatabaseOfUser(AUser);
  LContext.ViewName := ARequest.ViewName;
  if ARequest.ViewName <> '' then
  begin
    LView := TKConfig.Instance.Views.FindView(ARequest.ViewName);
    if Assigned(LView) then
    begin
      LContext.ViewLabel := LView.DisplayLabel;
      LContext.ControllerType := LView.GetString('Controller');
    end
    else
      LContext.ViewName := '';
  end;
  // The answer is the arguments of the one tool offered, forced; a model that
  // takes no forced tool gets the schema as the form of its text.
  LAnswerTool := Default(TKXChatToolDef);
  LAnswerTool.Name := KX_CHAT_ANSWER_TOOL;
  LAnswerTool.Description := 'Gives the answer to the request: its arguments are the answer.';
  LAnswerTool.ParametersSchema := ASchema;
  LAnswerTool.StrictArguments := True;
  LContext.Tools := [LAnswerTool];
  LContext.RequiredAction := KX_CHAT_ANSWER_TOOL;
  LContext.ResponseSchema := ASchema;

  // On a thread of its own: the caller stops waiting at the time limit even
  // while the HTTP client is still waiting for the service, which no cancel
  // token can interrupt.
  LJob := TKXChatDataJob.Create(LToolProvider, LContext, Trim(ARequest.Question), ASchema,
    LProviderName, AUser);
  TThread.CreateAnonymousThread(
    procedure
    begin
      LJob.Run;
    end).Start;
  if ATimeoutSeconds > 0 then
    LTimeout := Cardinal(ATimeoutSeconds) * 1000
  else
    LTimeout := INFINITE;
  if LJob.Done.WaitFor(LTimeout) <> wrSignaled then
  begin
    LJob.GiveUp;
    TEFLogger.Instance.Log(Format('Help Chat: request without the panel (%s) over %d s',
      [ARequest.Tag, ATimeoutSeconds]), TEFLogger.LOG_LOW);
    raise EKXChatAppRequest.Create(_('The assistant took too long to answer: please try again later.'));
  end;
  if LJob.ErrorMessage <> '' then
    raise EKXChatAppRequest.Create(LJob.ErrorMessage);
  Result := LJob.ResultJson;
end;

initialization
  GQuestionTimes := TDictionary<string, TArray<TDateTime>>.Create;
  GQuestionTimesLock := TCriticalSection.Create;

finalization
  FreeAndNil(GQuestionTimes);
  FreeAndNil(GQuestionTimesLock);

end.
