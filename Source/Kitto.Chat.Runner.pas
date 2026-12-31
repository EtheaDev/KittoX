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
///  In-memory conversation store and asynchronous runner for the help chat.
///  <see cref="TKXChatStore" /> keeps one conversation per user (v1: single
///  thread, no DB persistence — the history lives for the session). Sending a
///  message appends the user message plus a <c>Pending</c> assistant message and
///  submits a request to <see cref="TKXChatRunner" />, a small worker pool
///  separate from the Indy request threads (so a slow provider call — e.g. an
///  LLM HTTP round-trip — never blocks the web server) and separate from the
///  notification job queue (so chat replies do not surface in the bell). The
///  worker calls the configured provider and writes the reply back into the
///  store; the client retrieves it by polling the chat poll endpoint.
/// </summary>
unit Kitto.Chat.Runner;

{$I Kitto.Defines.inc}

interface

uses
  System.SysUtils,
  System.Classes,
  System.SyncObjs,
  System.Generics.Collections,
  Kitto.Chat.Provider;

type
  /// <summary>
  ///  In-memory conversation store, one conversation per key. Thread-safe: the
  ///  web (request) threads append messages and read history, while runner
  ///  (worker) threads complete the pending assistant messages. Process-global
  ///  singleton.
  ///  <para>The key is the <b>conversation</b>, which
  ///  <see cref="KXChatConversationKey" /> builds: the user alone while the
  ///  application declares one assistant - which is the usual case, and the key
  ///  it always had - the user and the assistant when it declares more, so that
  ///  the expert of one field and the expert of another do not end up answering
  ///  each other's questions in a single thread.</para>
  /// </summary>
  TKXChatStore = class
  strict private
    FLock: TCriticalSection;
    FConversations: TObjectDictionary<string, TList<TKXChatMessage>>;
    FMaxStoredMessages: Integer;
    FOnChanged: TProc<string>;
    // When each conversation last got a message: what DropIdle goes by.
    FTouched: TDictionary<string, TDateTime>;
    /// <summary>Tells OnChanged, outside the lock, that the conversation AKey
    /// has a message more or one completed. A failure there is never the
    /// caller's: the conversation is kept in memory whatever happens.</summary>
    procedure NotifyChanged(const AKey: string);
    function EnsureList(const AKey: string): TList<TKXChatMessage>;
    function IndexOfId(const AList: TList<TKXChatMessage>; const AId: string): Integer;
    procedure PruneLocked(const AList: TList<TKXChatMessage>);
  public
    constructor Create;
    destructor Destroy; override;

    /// <summary>Appends a user message to the user's conversation and returns it.</summary>
    function AddUserMessage(const AKey, AContent: string): TKXChatMessage;
    /// <summary>Appends a placeholder assistant message (Pending) and returns its id;
    /// the runner later completes it in place.</summary>
    function AddPendingAssistant(const AKey: string): string;
    /// <summary>Appends AToken to the (still pending) assistant message AId,
    /// leaving it pending. A streaming provider calls this for each token, so the
    /// poll endpoint returns the growing partial reply and the drawer fills in
    /// incrementally without any server-push machinery.</summary>
    procedure AppendAssistantToken(const AKey, AId, AToken: string);
    /// <summary>Marks the pending assistant message AId as completed with AContent.</summary>
    procedure CompleteAssistant(const AKey, AId, AContent: string);
    /// <summary>Closes a pending assistant message keeping whatever it already
    /// holds (the partial of a streaming reply that was cancelled); when it holds
    /// nothing, AFallback is used instead. Returns False if the message is not
    /// there or is already complete.</summary>
    function CompletePending(const AKey, AId, AFallback: string): Boolean;
    /// <summary>Marks the pending assistant message AId as failed with an error text.</summary>
    procedure FailAssistant(const AKey, AId, AError: string);
    /// <summary>Sets (or, with an empty AAction, clears) what the pending
    /// assistant message AId waits for the browser to do. False if the message
    /// is not there or no longer pending.</summary>
    function SetAssistantAction(const AKey, AId, AAction: string): Boolean;
    /// <summary>Returns a copy of the assistant message AId, if present.</summary>
    function TryGetMessage(const AKey, AId: string; out AMessage: TKXChatMessage): Boolean;
    /// <summary>Returns the full conversation of the user, in order.</summary>
    function GetMessages(const AKey: string): TArray<TKXChatMessage>;
    /// <summary>Returns the completed (non-pending, non-error) messages to feed the
    /// provider as context, most recent AMaxMessages kept (0 = all).</summary>
    function GetHistory(const AKey: string; const AMaxMessages: Integer): TArray<TKXChatMessage>;
    /// <summary>Clears the user's conversation.</summary>
    procedure Clear(const AKey: string);
    /// <summary>
    ///  Drops from memory the conversations that got no message since
    ///  ABefore and have no reply being written, and returns their keys - so
    ///  that the caller drops what went with them (the attachments, and the
    ///  note that the history was already loaded). Nothing is saved or told to
    ///  OnChanged: a conversation with a history is in its file and comes back
    ///  from there; one without lived in memory, and memory is not for ever.
    /// </summary>
    function DropIdle(const ABefore: TDateTime): TArray<string>;
    /// <summary>Says that the conversation AKey is being used now: a request
    /// calls it first, so that DropIdle does not take the conversation away
    /// from under it.</summary>
    procedure Touch(const AKey: string);
    /// <summary>The finished messages of the conversation AKey as JSON
    /// (<c>{"version":1,"messages":[{"id","role","content","created","error"}]}</c>),
    /// the format of the chat history: a reply still being written, or
    /// waiting for the browser, is not part of it.</summary>
    function ConversationJSON(const AKey: string): string;
    /// <summary>Replaces the conversation AKey with the one in AJson (as
    /// <see cref="ConversationJSON" /> writes it). False, and nothing changed,
    /// when AJson is not a conversation.</summary>
    function LoadConversation(const AKey, AJson: string): Boolean;
    /// <summary>True when the conversation AKey holds at least one message.</summary>
    function HasMessages(const AKey: string): Boolean;

    /// <summary>The process-global conversation store.</summary>
    class function Instance: TKXChatStore; static;

    /// <summary>Cap on the messages kept per user. The conversation is in memory
    /// for the life of the process: without a cap it only grows, which on a
    /// long-lived server with many users is a slow leak. Completed messages are
    /// dropped oldest-first; a pending one is never dropped, or the client would
    /// poll an id that no longer exists.</summary>
    property MaxStoredMessages: Integer read FMaxStoredMessages write FMaxStoredMessages;
    /// <summary>Called with the key of a conversation when a question is added
    /// or a reply is finished (completed, failed or closed): what the chat
    /// history keeps the open chat saved with. Called on request and worker
    /// threads, outside the lock of the store.</summary>
    property OnChanged: TProc<string> read FOnChanged write FOnChanged;
  end;

  /// <summary>
  ///  Worker-pool runner that produces assistant replies off the request thread.
  ///  Submitted requests run the configured provider and write the reply into the
  ///  <see cref="TKXChatStore" />. Pool size from <c>HelpChat/PoolSize</c>
  ///  (default 2). Process-global singleton.
  /// </summary>
  TKXChatRunner = class
  private
  type
    TKXChatRequest = record
      /// <summary>The conversation this reply belongs to, not the user:
      /// one conversation per assistant (see KXChatConversationKey).</summary>
      ConversationKey: string;
      AssistantId: string;
      ProviderName: string;
      Context: TKXChatContext;
      MaxHistory: Integer;
      /// <summary>When the reply was paused waiting for the browser.</summary>
      PausedAt: TDateTime;
      /// <summary>When the question was queued.</summary>
      SubmittedAt: TDateTime;
      /// <summary>The tokens of the rounds before a pause.</summary>
      Usage: TKXChatUsage;
    end;
  private
    FSubmissions: TThreadedQueue<TKXChatRequest>;
    FWorkers: TObjectList<TThread>;
    FTokens: TDictionary<string, IKXChatCancelToken>;
    FTokensLock: TCriticalSection;
    // Replies waiting for the browser to carry out a skill, by TokenKey. Guarded
    // by FTokensLock. The worker is free meanwhile: a confirmation can take
    // minutes and the pool is small.
    FPaused: TDictionary<string, TKXChatRequest>;
    procedure RunRequest(const ARequest: TKXChatRequest);
    /// <summary>The reply ended: counted and written in the register of
    /// the use. AOnWorker: the tokens reported on this thread are its own.</summary>
    procedure RecordEnd(const ARequest: TKXChatRequest; const AOutcome: TKXChatReplyOutcome;
      const AError: string; const AOnWorker: Boolean);
    procedure Pause(const ARequest: TKXChatRequest; const ARound: TKXChatToolRound;
      const ACalls: TArray<TKXChatToolCall>);
    procedure DropExpiredPauses;
    class function TokenKey(const AKey, AId: string): string; static;
    function TakeToken(const AKey, AId: string): IKXChatCancelToken;
    /// <summary>Queues a request for the workers; with the queue full for
    /// longer than a moment, fails its reply instead of waiting.</summary>
    procedure Enqueue(const ARequest: TKXChatRequest);
    procedure ReleaseToken(const AKey, AId: string);
    procedure CancelAll;
  public
    constructor Create(const APoolSize: Integer);
    destructor Destroy; override;

    /// <summary>Submits a request: the worker will run AProviderName against the
    /// user's current history and complete the assistant message AAssistantId.</summary>
    procedure Submit(const AKey, AAssistantId, AProviderName: string;
      const AContext: TKXChatContext; const AMaxHistory: Integer);

    /// <summary>How many replies of the conversation AKey are queued or being
    /// written (those waiting for the browser, and those stopped, are not counted): what a new
    /// question is checked against, so that one conversation cannot fill the
    /// queue of everybody.</summary>
    function ActiveCount(const AKey: string): Integer;

    /// <summary>Asks the reply identified by AAssistantId to stop. Cooperative:
    /// the provider decides how soon it notices, and keeps what it has already
    /// streamed. True when a request with that id was still running.</summary>
    function Cancel(const AKey, AAssistantId: string): Boolean;

    /// <summary>Resumes a reply paused on a skill with what the browser
    /// reported, one text per call in the order of the calls. False when no
    /// reply with that id waits in that conversation (already resumed,
    /// cancelled, expired, or never paused).</summary>
    function Resume(const AKey, AAssistantId: string; const AResults: TArray<string>): Boolean;

    /// <summary>True while the reply AAssistantId waits for the browser.</summary>
    function IsPaused(const AKey, AAssistantId: string): Boolean;

    /// <summary>
    ///  Closes every reply of the conversation AKey that waits for the
    ///  browser, and those of any conversation that waited longer than its
    ///  Skills/ConfirmTimeout. Called when the user asks something new and
    ///  when the page is opened again: a reply left waiting would otherwise
    ///  stay pending for ever, and its actions would run again in a screen
    ///  that has changed. AReason closes the reply, after what it had already
    ///  written: the model reads in the history that it did not go on.
    ///  Returns how many replies of AKey were closed.
    /// </summary>
    function ClosePaused(const AKey, AReason: string): Integer;

    /// <summary>
    ///  Stops everything the conversation AKey is waiting for, because the
    ///  conversation is being replaced (cleared, another chat opened, deleted):
    ///  the replies waiting for the browser are closed as by
    ///  <see cref="ClosePaused" />, those being written or queued are asked to
    ///  stop. A reply left running would go on being paid for, and its next
    ///  round would read the history of the chat that took its place.
    /// </summary>
    procedure CancelConversation(const AKey, AReason: string);

    /// <summary>The process-global chat runner, created on first use.</summary>
    class function Instance: TKXChatRunner; static;
  end;

/// <summary>Formats a fresh URL-safe message id (hyphenated hex, no braces).</summary>
function NewChatId: string;

implementation

uses
  System.DateUtils,
  System.JSON,
  EF.Localization,
  EF.Logger,
  Kitto.Config,
  Kitto.Web.Session,
  Kitto.Chat.Schema,
  Kitto.Chat.Usage;

const
  KX_SKILLS_DEF_MAXROUNDS = 5;
  KX_SKILLS_DEF_CONFIRMTIMEOUT = 10; // minutes
  KX_SKILLS_DEF_MAXACTIONS = 10;
  // How long a request waits for a place in the queue of the workers (ms).
  KX_CHAT_QUEUE_PUSH_TIMEOUT = 2000;

// The skill offered under that name, if any.
function FindTool(const ATools: TArray<TKXChatToolDef>; const AName: string;
  out ADef: TKXChatToolDef): Boolean;
var
  I: Integer;
begin
  for I := 0 to High(ATools) do
    if SameText(ATools[I].Name, AName) then
    begin
      ADef := ATools[I];
      Exit(True);
    end;
  ADef := Default(TKXChatToolDef);
  Result := False;
end;

// A call the server answers itself: a skill offered with an executor. One the
// assistant was not offered goes to the browser, which reports it unknown.
function IsServerCall(const ATools: TArray<TKXChatToolDef>; const ACall: TKXChatToolCall): Boolean;
var
  LDef: TKXChatToolDef;
begin
  Result := FindTool(ATools, ACall.Name, LDef) and Assigned(LDef.Handler);
end;

// A call of the server that runs at once: one that asks the user first (an
// action that writes) goes to the browser for the card, and runs on resume.
function IsImmediateServerCall(const ATools: TArray<TKXChatToolDef>; const ACall: TKXChatToolCall): Boolean;
var
  LDef: TKXChatToolDef;
begin
  Result := FindTool(ATools, ACall.Name, LDef) and Assigned(LDef.Handler) and not LDef.Confirm;
end;

// What is wrong with the arguments of a call to an action with strict
// arguments, or empty: always empty for the others. Deterministic, so that the
// resume of a paused reply finds the same calls already answered.
function StrictArgumentsIssue(const ATools: TArray<TKXChatToolDef>; const ACall: TKXChatToolCall): string;
var
  LDef: TKXChatToolDef;
begin
  Result := '';
  if FindTool(ATools, ACall.Name, LDef) and LDef.StrictArguments then
    Result := KXChatValidateArguments(LDef.ParametersSchema, ACall.Arguments);
end;

// The result the model reads for a call whose arguments do not match: neither
// the handler nor the user ever sees it, and the model calls it again.
function StrictArgumentsResult(const AIssue: string): string;
begin
  Result := 'Not done: the arguments do not match the schema of the action (' + AIssue +
    '). Call it again with all the arguments corrected.';
end;

function ServerHandler(const ATools: TArray<TKXChatToolDef>; const ACall: TKXChatToolCall): TKXChatSkillHandler;
var
  LDef: TKXChatToolDef;
begin
  if FindTool(ATools, ACall.Name, LDef) then
    Result := LDef.Handler
  else
    Result := nil;
  Assert(Assigned(Result), 'Not a skill of the server: ' + ACall.Name);
end;

// Runs a skill of the server on this worker. A failure is a result like any
// other: the model reads it and tells the user, the log keeps the details.
function RunServerCall(const AContext: TKXChatContext; const ACall: TKXChatToolCall;
  const AHandler: TKXChatSkillHandler): string;
var
  LRequest: TKXChatSkillRequest;
begin
  LRequest := Default(TKXChatSkillRequest);
  LRequest.UserName := AContext.UserName;
  LRequest.Profile := AContext.Profile;
  LRequest.Language := AContext.Language;
  LRequest.ViewName := AContext.ViewName;
  LRequest.ScreenViews := AContext.ScreenViews;
  LRequest.LastError := AContext.LastError;
  LRequest.ErrorView := AContext.ErrorView;
  LRequest.ErrorField := AContext.ErrorField;
  LRequest.RequestTag := AContext.RequestTag;
  LRequest.ReferenceId := AContext.ReferenceId;
  LRequest.DatabaseName := AContext.DatabaseName;
  LRequest.Arguments := ACall.Arguments;
  try
    try
      Result := AHandler(LRequest);
    except
      on E: Exception do
      begin
        TEFLogger.Instance.Log(Format('Help Chat: skill %s failed: %s', [ACall.Name, E.Message]),
          TEFLogger.LOG_LOW);
        Result := Format(_('Failed: %s'), [E.Message]);
      end;
    end;
  finally
    // An action of the application may read or write through TKConfig.Database:
    // on a worker no request end releases the connections of the thread.
    TKConfig.ClearDatabase;
  end;
end;

// The last round a reply may take: the model is told to answer with what it has.
procedure NoteLastRound(var ARound: TKXChatToolRound; const ARoundNumber, AMaxRounds: Integer);
var
  I: Integer;
begin
  if ARoundNumber < AMaxRounds then
    Exit;
  for I := 0 to High(ARound.Results) do
    ARound.Results[I] := ARound.Results[I] + ' ' +
      _('No more tool calls are allowed in this reply: answer the user now.');
end;

function CountCalls(const ARounds: TArray<TKXChatToolRound>): Integer;
var
  LRound: TKXChatToolRound;
begin
  Result := 0;
  for LRound in ARounds do
    Inc(Result, Length(LRound.Calls));
end;

procedure NotifyCall(const AContext: TKXChatContext; const ACall: TKXChatToolCall;
  const AResult: string);
var
  LInfo: TKXChatActionInfo;
begin
  LInfo := Default(TKXChatActionInfo);
  LInfo.UserName := AContext.UserName;
  LInfo.Profile := AContext.Profile;
  LInfo.Skill := ACall.Name;
  LInfo.Arguments := ACall.Arguments;
  LInfo.Result := AResult;
  TKXChatSkillRegistry.NotifyAction(LInfo);
end;

// The JSON the panel reads to show and run the calls: never the definition of
// the tool, only what the browser needs, and whether to ask first. A name the
// assistant was not offered is marked so: the browser reports it instead of
// running anything.
function BuildActionJson(const ACalls: TArray<TKXChatToolCall>;
  const ATools: TArray<TKXChatToolDef>): string;
var
  LRoot, LCall: TJSONObject;
  LCalls: TJSONArray;
  LArgs: TJSONValue;
  I, J: Integer;
  LKnown, LConfirm: Boolean;
begin
  LRoot := TJSONObject.Create;
  try
    LCalls := TJSONArray.Create;
    LRoot.AddPair('calls', LCalls);
    for I := 0 to High(ACalls) do
    begin
      LKnown := False;
      LConfirm := True;
      for J := 0 to High(ATools) do
        if SameText(ATools[J].Name, ACalls[I].Name) then
        begin
          LKnown := True;
          LConfirm := ATools[J].Confirm;
          Break;
        end;
      LCall := TJSONObject.Create;
      LCalls.AddElement(LCall);
      LCall.AddPair('id', ACalls[I].Id);
      LCall.AddPair('name', ACalls[I].Name);
      LArgs := nil;
      if ACalls[I].Arguments <> '' then
        LArgs := TJSONObject.ParseJSONValue(ACalls[I].Arguments);
      if not (LArgs is TJSONObject) then
      begin
        LArgs.Free;
        LArgs := TJSONObject.Create;
      end;
      LCall.AddPair('args', LArgs);
      LCall.AddPair('confirm', TJSONBool.Create(LConfirm));
      if not LKnown then
        LCall.AddPair('unknown', TJSONBool.Create(True))
      else
        for J := 0 to High(ATools) do
          if SameText(ATools[J].Name, ACalls[I].Name) then
          begin
            // The server runs it once the user agrees: the browser only asks.
            if Assigned(ATools[J].Handler) then
              LCall.AddPair('server', TJSONBool.Create(True));
            if ATools[J].Title <> '' then
              LCall.AddPair('title', ATools[J].Title);
            Break;
          end;
    end;
    Result := LRoot.ToJSON;
  finally
    LRoot.Free;
  end;
end;

// What the reply said before each round, so the final text keeps it: the store
// shows it while the reply is produced, and replacing it at the end with the
// last round alone would make it vanish.
function RoundsPrefix(const ARounds: TArray<TKXChatToolRound>): string;
var
  I: Integer;
begin
  Result := '';
  for I := 0 to High(ARounds) do
    if Trim(ARounds[I].Text) <> '' then
      Result := Result + ARounds[I].Text + #10#10;
end;

type
  TKXChatWorker = class(TThread)
  strict private
    FRunner: TKXChatRunner;
  protected
    procedure Execute; override;
  public
    constructor Create(const ARunner: TKXChatRunner);
  end;

var
  FStoreInstance: TKXChatStore;
  FRunnerInstance: TKXChatRunner;
  FSingletonLock: TCriticalSection;

function NewChatId: string;
var
  LGuid: TGUID;
begin
  CreateGUID(LGuid);
  Result := Copy(GUIDToString(LGuid), 2, 36);
end;

{ TKXChatStore }

constructor TKXChatStore.Create;
begin
  inherited Create;
  FLock := TCriticalSection.Create;
  FConversations := TObjectDictionary<string, TList<TKXChatMessage>>.Create([doOwnsValues]);
  FTouched := TDictionary<string, TDateTime>.Create;
end;

destructor TKXChatStore.Destroy;
begin
  FTouched.Free;
  FConversations.Free;
  FLock.Free;
  inherited;
end;

function TKXChatStore.EnsureList(const AKey: string): TList<TKXChatMessage>;
begin
  if not FConversations.TryGetValue(AKey, Result) then
  begin
    Result := TList<TKXChatMessage>.Create;
    FConversations.Add(AKey, Result);
  end;
  // Whoever asks for the list is about to add to it.
  FTouched.AddOrSetValue(AKey, Now);
end;

procedure TKXChatStore.Touch(const AKey: string);
begin
  FLock.Enter;
  try
    FTouched.AddOrSetValue(AKey, Now);
  finally
    FLock.Leave;
  end;
end;

function TKXChatStore.DropIdle(const ABefore: TDateTime): TArray<string>;
var
  LPair: TPair<string, TList<TKXChatMessage>>;
  LMessage: TKXChatMessage;
  LTouched: TDateTime;
  LBusy: Boolean;
  LKey: string;
begin
  Result := nil;
  FLock.Enter;
  try
    for LPair in FConversations do
    begin
      // Not seen before (loaded from the history): idle from now on.
      if not FTouched.TryGetValue(LPair.Key, LTouched) then
      begin
        FTouched.Add(LPair.Key, Now);
        Continue;
      end;
      if LTouched >= ABefore then
        Continue;
      LBusy := False;
      for LMessage in LPair.Value do
        if LMessage.Pending then
          LBusy := True;
      if not LBusy then
        Result := Result + [LPair.Key];
    end;
    for LKey in Result do
    begin
      FConversations.Remove(LKey);
      FTouched.Remove(LKey);
    end;
    // The marks of conversations that are no longer here (cleared, or never
    // begun) go too, once old.
    for LKey in FTouched.Keys.ToArray do
      if (FTouched[LKey] < ABefore) and not FConversations.ContainsKey(LKey) then
      begin
        FTouched.Remove(LKey);
        // Returned too: files may have been attached to a question never asked.
        Result := Result + [LKey];
      end;
  finally
    FLock.Leave;
  end;
end;

function TKXChatStore.IndexOfId(const AList: TList<TKXChatMessage>; const AId: string): Integer;
var
  I: Integer;
begin
  for I := 0 to AList.Count - 1 do
    if AList[I].Id = AId then
      Exit(I);
  Result := -1;
end;

function TKXChatStore.AddUserMessage(const AKey, AContent: string): TKXChatMessage;
begin
  Result := Default(TKXChatMessage);
  Result.Id := NewChatId;
  Result.Role := crUser;
  Result.Content := AContent;
  Result.Created := Now;
  FLock.Enter;
  try
    EnsureList(AKey).Add(Result);
    PruneLocked(EnsureList(AKey));
  finally
    FLock.Leave;
  end;
  NotifyChanged(AKey);
end;

function TKXChatStore.AddPendingAssistant(const AKey: string): string;
var
  LMessage: TKXChatMessage;
begin
  LMessage := Default(TKXChatMessage);
  LMessage.Id := NewChatId;
  LMessage.Role := crAssistant;
  LMessage.Created := Now;
  LMessage.Pending := True;
  FLock.Enter;
  try
    EnsureList(AKey).Add(LMessage);
    PruneLocked(EnsureList(AKey));
  finally
    FLock.Leave;
  end;
  Result := LMessage.Id;
end;

procedure TKXChatStore.AppendAssistantToken(const AKey, AId, AToken: string);
var
  LList: TList<TKXChatMessage>;
  LIndex: Integer;
  LMessage: TKXChatMessage;
begin
  if AToken = '' then
    Exit;
  FLock.Enter;
  try
    if FConversations.TryGetValue(AKey, LList) then
    begin
      LIndex := IndexOfId(LList, AId);
      if LIndex >= 0 then
      begin
        LMessage := LList[LIndex];
        LMessage.Content := LMessage.Content + AToken;
        // Stays Pending: the client keeps polling and the bubble shows the
        // partial text until CompleteAssistant flips it.
        LList[LIndex] := LMessage;
      end;
    end;
  finally
    FLock.Leave;
  end;
end;

function TKXChatStore.CompletePending(const AKey, AId, AFallback: string): Boolean;
var
  LList: TList<TKXChatMessage>;
  LIndex: Integer;
  LMessage: TKXChatMessage;
begin
  Result := False;
  FLock.Enter;
  try
    if FConversations.TryGetValue(AKey, LList) then
    begin
      LIndex := IndexOfId(LList, AId);
      if LIndex >= 0 then
      begin
        LMessage := LList[LIndex];
        if LMessage.Pending then
        begin
          if Trim(LMessage.Content) = '' then
            LMessage.Content := AFallback;
          LMessage.Pending := False;
        LMessage.Action := '';
          LMessage.IsError := False;
          LList[LIndex] := LMessage;
          Result := True;
        end;
      end;
    end;
  finally
    FLock.Leave;
  end;
  if Result then
    NotifyChanged(AKey);
end;

procedure TKXChatStore.PruneLocked(const AList: TList<TKXChatMessage>);
var
  I: Integer;
begin
  // Called with the lock held, from the two points where the list grows. Walks
  // from the oldest and removes completed messages until the list is within the
  // cap; a pending message is skipped, never removed.
  if FMaxStoredMessages <= 0 then
    Exit;
  I := 0;
  while (AList.Count > FMaxStoredMessages) and (I < AList.Count) do
    if AList[I].Pending then
      Inc(I)
    else
      AList.Delete(I);
end;

procedure TKXChatStore.CompleteAssistant(const AKey, AId, AContent: string);
var
  LList: TList<TKXChatMessage>;
  LIndex: Integer;
  LMessage: TKXChatMessage;
begin
  FLock.Enter;
  try
    if FConversations.TryGetValue(AKey, LList) then
    begin
      LIndex := IndexOfId(LList, AId);
      if LIndex >= 0 then
      begin
        LMessage := LList[LIndex];
        LMessage.Content := AContent;
        LMessage.Pending := False;
        LMessage.Action := '';
        LMessage.IsError := False;
        LList[LIndex] := LMessage;
      end;
    end;
  finally
    FLock.Leave;
  end;
  NotifyChanged(AKey);
end;

procedure TKXChatStore.FailAssistant(const AKey, AId, AError: string);
var
  LList: TList<TKXChatMessage>;
  LIndex: Integer;
  LMessage: TKXChatMessage;
begin
  FLock.Enter;
  try
    if FConversations.TryGetValue(AKey, LList) then
    begin
      LIndex := IndexOfId(LList, AId);
      if LIndex >= 0 then
      begin
        LMessage := LList[LIndex];
        LMessage.Content := AError;
        LMessage.Pending := False;
        LMessage.Action := '';
        LMessage.IsError := True;
        LList[LIndex] := LMessage;
      end;
    end;
  finally
    FLock.Leave;
  end;
  NotifyChanged(AKey);
end;

function TKXChatStore.SetAssistantAction(const AKey, AId, AAction: string): Boolean;
var
  LList: TList<TKXChatMessage>;
  LIndex: Integer;
  LMessage: TKXChatMessage;
begin
  Result := False;
  FLock.Enter;
  try
    if FConversations.TryGetValue(AKey, LList) then
    begin
      LIndex := IndexOfId(LList, AId);
      if (LIndex >= 0) and LList[LIndex].Pending then
      begin
        LMessage := LList[LIndex];
        LMessage.Action := AAction;
        LList[LIndex] := LMessage;
        Result := True;
      end;
    end;
  finally
    FLock.Leave;
  end;
end;

function TKXChatStore.TryGetMessage(const AKey, AId: string; out AMessage: TKXChatMessage): Boolean;
var
  LList: TList<TKXChatMessage>;
  LIndex: Integer;
begin
  Result := False;
  FLock.Enter;
  try
    if FConversations.TryGetValue(AKey, LList) then
    begin
      LIndex := IndexOfId(LList, AId);
      if LIndex >= 0 then
      begin
        AMessage := LList[LIndex];
        Result := True;
      end;
    end;
  finally
    FLock.Leave;
  end;
end;

function TKXChatStore.GetMessages(const AKey: string): TArray<TKXChatMessage>;
var
  LList: TList<TKXChatMessage>;
begin
  FLock.Enter;
  try
    if FConversations.TryGetValue(AKey, LList) then
      Result := LList.ToArray
    else
      Result := [];
  finally
    FLock.Leave;
  end;
end;

function TKXChatStore.GetHistory(const AKey: string; const AMaxMessages: Integer): TArray<TKXChatMessage>;
var
  LList: TList<TKXChatMessage>;
  LKept: TList<TKXChatMessage>;
  I: Integer;
begin
  FLock.Enter;
  try
    if not FConversations.TryGetValue(AKey, LList) then
      Exit(nil);
    LKept := TList<TKXChatMessage>.Create;
    try
      for I := 0 to LList.Count - 1 do
        if not LList[I].Pending and not LList[I].IsError then
          LKept.Add(LList[I]);
      // Keep only the most recent AMaxMessages (0 or negative = all).
      if (AMaxMessages > 0) and (LKept.Count > AMaxMessages) then
      begin
        LKept.DeleteRange(0, LKept.Count - AMaxMessages);
        // What is left starts with a question: a history cut in the middle of
        // an exchange would begin with a reply, which a service that wants the
        // user to speak first refuses - every question from then on.
        while (LKept.Count > 0) and (LKept[0].Role <> crUser) do
          LKept.Delete(0);
      end;
      Result := LKept.ToArray;
    finally
      LKept.Free;
    end;
  finally
    FLock.Leave;
  end;
end;

procedure TKXChatStore.Clear(const AKey: string);
begin
  FLock.Enter;
  try
    FConversations.Remove(AKey);
    FTouched.Remove(AKey);
  finally
    FLock.Leave;
  end;
end;

procedure TKXChatStore.NotifyChanged(const AKey: string);
var
  LHandler: TProc<string>;
begin
  LHandler := FOnChanged;
  if not Assigned(LHandler) then
    Exit;
  try
    LHandler(AKey);
  except
    on E: Exception do
      TEFLogger.Instance.Log(Format('Help Chat: conversation not saved: %s', [E.Message]),
        TEFLogger.LOG_LOW);
  end;
end;

function TKXChatStore.ConversationJSON(const AKey: string): string;
var
  LList: TList<TKXChatMessage>;
  LMessage: TKXChatMessage;
  LRoot, LItem: TJSONObject;
  LMessages: TJSONArray;
begin
  LRoot := TJSONObject.Create;
  try
    LRoot.AddPair('version', TJSONNumber.Create(1));
    LMessages := TJSONArray.Create;
    LRoot.AddPair('messages', LMessages);
    FLock.Enter;
    try
      if FConversations.TryGetValue(AKey, LList) then
        for LMessage in LList do
        begin
          if LMessage.Pending then
            Continue;
          LItem := TJSONObject.Create;
          LItem.AddPair('id', LMessage.Id);
          if LMessage.Role = crUser then
            LItem.AddPair('role', 'user')
          else
            LItem.AddPair('role', 'assistant');
          LItem.AddPair('content', LMessage.Content);
          LItem.AddPair('created', DateToISO8601(LMessage.Created, False));
          if LMessage.IsError then
            LItem.AddPair('error', TJSONBool.Create(True));
          LMessages.AddElement(LItem);
        end;
    finally
      FLock.Leave;
    end;
    Result := LRoot.ToJSON;
  finally
    LRoot.Free;
  end;
end;

function TKXChatStore.LoadConversation(const AKey, AJson: string): Boolean;
var
  LValue, LItem: TJSONValue;
  LList: TList<TKXChatMessage>;
  LMessage: TKXChatMessage;
  LObject: TJSONObject;
  LDate: TDateTime;
begin
  Result := False;
  try
    LValue := TJSONObject.ParseJSONValue(AJson);
  except
    LValue := nil;
  end;
  try
    if not (LValue is TJSONObject) or not (TJSONObject(LValue).GetValue('messages') is TJSONArray) then
      Exit;
    LList := TList<TKXChatMessage>.Create;
    try
      for LItem in TJSONArray(TJSONObject(LValue).GetValue('messages')) do
      begin
        if not (LItem is TJSONObject) then
          Continue;
        LObject := TJSONObject(LItem);
        LMessage := Default(TKXChatMessage);
        LMessage.Id := LObject.GetValue<string>('id', '');
        if LMessage.Id = '' then
          LMessage.Id := NewChatId;
        if SameText(LObject.GetValue<string>('role', ''), 'user') then
          LMessage.Role := crUser
        else
          LMessage.Role := crAssistant;
        LMessage.Content := LObject.GetValue<string>('content', '');
        if TryISO8601ToDate(LObject.GetValue<string>('created', ''), LDate, False) then
          LMessage.Created := LDate
        else
          LMessage.Created := Now;
        LMessage.IsError := LObject.GetValue<Boolean>('error', False);
        LList.Add(LMessage);
      end;
      FLock.Enter;
      try
        // The dictionary owns its lists: AddOrSetValue frees the one replaced.
        FConversations.AddOrSetValue(AKey, LList);
        LList := nil;
        PruneLocked(EnsureList(AKey));
      finally
        FLock.Leave;
      end;
      Result := True;
    finally
      LList.Free;
    end;
  finally
    LValue.Free;
  end;
end;

function TKXChatStore.HasMessages(const AKey: string): Boolean;
var
  LList: TList<TKXChatMessage>;
begin
  FLock.Enter;
  try
    Result := FConversations.TryGetValue(AKey, LList) and (LList.Count > 0);
  finally
    FLock.Leave;
  end;
end;

class function TKXChatStore.Instance: TKXChatStore;
begin
  if FStoreInstance = nil then
  begin
    FSingletonLock.Enter;
    try
      if FStoreInstance = nil then
      begin
        FStoreInstance := TKXChatStore.Create;
        FStoreInstance.MaxStoredMessages := TKConfig.Instance.Config.GetInteger(
          'HelpChat/MaxStoredMessages', KX_HELPCHAT_DEF_MAXSTORED);
      end;
    finally
      FSingletonLock.Leave;
    end;
  end;
  Result := FStoreInstance;
end;

{ TKXChatWorker }

constructor TKXChatWorker.Create(const ARunner: TKXChatRunner);
begin
  FRunner := ARunner;
  inherited Create(False);
end;

procedure TKXChatWorker.Execute;
var
  LRequest: TKXChatRunner.TKXChatRequest;
begin
  while not Terminated do
  begin
    if FRunner.FSubmissions.PopItem(LRequest) = wrSignaled then
    begin
      // On DoShutDown some RTL versions unblock PopItem with wrSignaled but a
      // default (empty) item; a real request always carries a user name, so an
      // empty user name is the shutdown sentinel.
      if LRequest.ConversationKey = '' then
        Break;
      FRunner.RunRequest(LRequest);
    end
    else
      Break; // shutdown / abandoned
  end;
end;

{ TKXChatRunner }

constructor TKXChatRunner.Create(const APoolSize: Integer);
var
  I, LSize: Integer;
begin
  inherited Create;
  LSize := APoolSize;
  if LSize < 1 then
    LSize := 1;
  // The workers wait for work as long as it takes; whoever brings it does
  // not: with the queue full a request thread would stay there for ever.
  FSubmissions := TThreadedQueue<TKXChatRequest>.Create(1000, KX_CHAT_QUEUE_PUSH_TIMEOUT, INFINITE);
  FTokens := TDictionary<string, IKXChatCancelToken>.Create;
  FTokensLock := TCriticalSection.Create;
  FPaused := TDictionary<string, TKXChatRequest>.Create;
  FWorkers := TObjectList<TThread>.Create(True);
  for I := 1 to LSize do
    FWorkers.Add(TKXChatWorker.Create(Self));
end;

destructor TKXChatRunner.Destroy;
var
  LThread: TThread;
begin
  // Cancel first: a worker inside an HTTP round-trip to a model would otherwise
  // be waited for until its response timeout, which is minutes, not seconds.
  if Assigned(FTokens) then
    CancelAll;
  if Assigned(FSubmissions) then
    FSubmissions.DoShutDown; // wakes the workers blocked in PopItem
  if Assigned(FWorkers) then
    for LThread in FWorkers do
      LThread.Terminate;
  FreeAndNil(FWorkers); // frees/joins each worker
  FreeAndNil(FSubmissions);
  FreeAndNil(FTokens);
  FreeAndNil(FPaused);
  FreeAndNil(FTokensLock);
  inherited;
end;

procedure TKXChatRunner.RunRequest(const ARequest: TKXChatRequest);
var
  LProvider: IKXChatProvider;
  LToolProvider: IKXChatToolProvider;
  LCancel: IKXChatCancelToken;
  LReply, LKey, LAssistantId: string;
  LCalls: TArray<TKXChatToolCall>;
  LOnToken: TKXChatTokenProc;
  LContext: TKXChatContext;
  LRequest: TKXChatRequest;
  LRound: TKXChatToolRound;
  LBrowserCalls: TArray<TKXChatToolCall>;
  LDef: TKXChatToolDef;
  LMaxActions, LMaxRounds, LOver, I: Integer;
begin
  LCancel := TakeToken(ARequest.ConversationKey, ARequest.AssistantId);
  if LCancel = nil then
    LCancel := TKXChatCancelToken.Create;
  // The tokens of this run: whatever an earlier one left on the thread is not.
  KXChatTakeReportedUsage;
  LRequest := ARequest;
  // The worker has no session: what the actions and the registers read through
  // TKConfig.Database comes from the database of the session that asked. The
  // worker is pooled and caches its connections: released before and after.
  TKConfig.ClearDatabase;
  TKWebSession.SetThreadDatabaseName(ARequest.Context.DatabaseName);
  try
    try
      // Cancelled while still queued: nothing was asked of the provider, so the
      // bubble is closed at once instead of leaving the client polling.
      if LCancel.IsCancelled then
      begin
        TKXChatStore.Instance.CompletePending(ARequest.ConversationKey, ARequest.AssistantId,
          _('Reply cancelled.'));
        RecordEnd(LRequest, croCancelled, '', True);
        Exit;
      end;
      // Which assistant is answering: the provider reads its own settings
      // through it, down to the model and the key.
      // And which model: the one the user chose, already checked against the
      // ones the assistant may use. Its endpoint and key replace the section's.
      LProvider := TKXChatProviderRegistry.CreateProvider(ARequest.ProviderName,
        ARequest.Context.Profile, ARequest.Context.Model);
      // Copy to locals so the token callback (invoked synchronously during
      // Generate) does not depend on the const-parameter's lifetime.
      LKey := ARequest.ConversationKey;
      LAssistantId := ARequest.AssistantId;
      // A streaming provider appends each token to the store as it arrives, so
      // the poll endpoint returns the growing partial. Non-streaming providers
      // (stub, docsearch) ignore this callback.
      LOnToken :=
        procedure(const AToken: string)
        begin
          TKXChatStore.Instance.AppendAssistantToken(LKey, LAssistantId, AToken);
        end;
      // Skills only with a provider that can call them: the others answer as
      // they always did, and the panel simply has nothing to run.
      if (Length(ARequest.Context.Tools) > 0) and Supports(LProvider, IKXChatToolProvider, LToolProvider) then
      begin
        LMaxActions := StrToIntDef(KXChatSetting(LRequest.Context.Profile, 'Skills/MaxActions'),
          KX_SKILLS_DEF_MAXACTIONS);
        LMaxRounds := StrToIntDef(KXChatSetting(LRequest.Context.Profile, 'Skills/MaxToolRounds'),
          KX_SKILLS_DEF_MAXROUNDS);
        LOver := 0;
        while True do
        begin
          LReply := LToolProvider.GenerateWithTools(
            TKXChatStore.Instance.GetHistory(LRequest.ConversationKey, LRequest.MaxHistory),
            LRequest.Context, LOnToken, LCancel, LCalls);
          if Length(LCalls) = 0 then
            Break;
          // The rounds are over and the model was told so: what it wrote is
          // the reply, the calls are not run.
          if Length(LRequest.Context.Rounds) >= LMaxRounds then
            Break;
          LRound := Default(TKXChatToolRound);
          LRound.Text := LReply;
          LRound.Calls := LCalls;
          SetLength(LRound.Results, Length(LCalls));
          if CountCalls(LRequest.Context.Rounds) + Length(LCalls) <= LMaxActions then
          begin
            // The skills of the server run here, at once; those of the browser
            // pause the reply, and the worker goes back to the pool.
            LBrowserCalls := nil;
            for I := 0 to High(LCalls) do
              // Arguments that do not match a strict schema go back to the
              // model: no handler runs on them and no card asks the user.
              if StrictArgumentsIssue(LRequest.Context.Tools, LCalls[I]) <> '' then
              begin
                LRound.Results[I] := StrictArgumentsResult(
                  StrictArgumentsIssue(LRequest.Context.Tools, LCalls[I]));
                NotifyCall(LRequest.Context, LCalls[I], LRound.Results[I]);
              end
              else if FindTool(LRequest.Context.Tools, LCalls[I].Name, LDef) and Assigned(LDef.Handler) and
                not LDef.Confirm then
              begin
                LRound.Results[I] := RunServerCall(LRequest.Context, LCalls[I], LDef.Handler);
                NotifyCall(LRequest.Context, LCalls[I], LRound.Results[I]);
              end
              else
                LBrowserCalls := LBrowserCalls + [LCalls[I]];
            if Length(LBrowserCalls) > 0 then
            begin
              LRequest.Usage.Add(KXChatTakeReportedUsage);
              Pause(LRequest, LRound, LBrowserCalls);
              Exit;
            end;
            NoteLastRound(LRound, Length(LRequest.Context.Rounds) + 1, LMaxRounds);
          end
          else
          begin
            // Over the actions one reply may take: answered here, nothing reaches
            // the browser, and the model is told to answer. Once: a model that
            // keeps calling gets its text as the reply.
            Inc(LOver);
            if LOver > 1 then
              Break;
            for I := 0 to High(LCalls) do
            begin
              LRound.Results[I] := Format(
                _('Not done: one reply may take at most %d actions. Answer the user now with what was done.'),
                [LMaxActions]);
              NotifyCall(LRequest.Context, LCalls[I], LRound.Results[I]);
            end;
          end;
          LRequest.Context.Rounds := LRequest.Context.Rounds + [LRound];
          if Trim(LReply) <> '' then
            TKXChatStore.Instance.AppendAssistantToken(LKey, LAssistantId, #10#10);
        end;
        LReply := RoundsPrefix(LRequest.Context.Rounds) + LReply;
        // The rounds or the actions ran out and the model wrote nothing: a
        // bubble with no text would say less than this does.
        if (Trim(LReply) = '') and (Length(LRequest.Context.Rounds) > 0) then
          LReply := _('The assistant carried out what it could, but did not write an answer. Ask again if something is missing.');
      end
      else if ARequest.Context.RequiredAction <> '' then
        // The application asked for an action this provider cannot call: said
        // plainly, rather than an answer that does what was not asked.
        raise Exception.CreateFmt(_('This assistant cannot use the actions of the application (required: %s).'),
          [ARequest.Context.RequiredAction])
      else
      begin
        // A provider that cannot call skills hears nothing of them: a prompt
        // that offered tools it cannot use would have it promise actions.
        LContext := ARequest.Context;
        LContext.Tools := nil;
        LContext.Rounds := nil;
        LReply := LProvider.Generate(
          TKXChatStore.Instance.GetHistory(ARequest.ConversationKey, ARequest.MaxHistory),
          LContext, LOnToken, LCancel);
      end;
      // Files were attached and this back-end reads none: said, instead of
      // an answer that silently knows nothing of them.
      if (Length(ARequest.Context.Attachments) > 0) and not LProvider.SupportsDocuments then
        LReply := LReply + #10#10 + _('Note: the attached files were not read, because this assistant cannot read files.');
      TKXChatStore.Instance.CompleteAssistant(ARequest.ConversationKey, ARequest.AssistantId, LReply);
      RecordEnd(LRequest, croCompleted, '', True);
    except
      // A cancelled reply is a short reply, not a failed one: what the provider
      // had already streamed is in the store and stays there.
      on EKXChatCancelled do
      begin
        TKXChatStore.Instance.CompletePending(ARequest.ConversationKey, ARequest.AssistantId,
          _('Reply cancelled.'));
        RecordEnd(LRequest, croCancelled, '', True);
      end;
      on E: Exception do
      begin
        // In the log too: the bubble is the user's, the log is whoever runs
        // the application's.
        TEFLogger.Instance.Log(Format('Help Chat: reply failed (%s): %s',
          [E.ClassName, E.Message]), TEFLogger.LOG_LOW);
        TKXChatStore.Instance.FailAssistant(ARequest.ConversationKey, ARequest.AssistantId, E.Message);
        RecordEnd(LRequest, croFailed, E.Message, True);
      end;
    end;
  finally
    ReleaseToken(ARequest.ConversationKey, ARequest.AssistantId);
    TKWebSession.SetThreadDatabaseName('');
    TKConfig.ClearDatabase;
  end;
end;

procedure TKXChatRunner.RecordEnd(const ARequest: TKXChatRequest;
  const AOutcome: TKXChatReplyOutcome; const AError: string; const AOnWorker: Boolean);
var
  LInfo: TKXChatReplyInfo;
  LRound: TKXChatToolRound;
  LCall: TKXChatToolCall;
begin
  try
    LInfo := Default(TKXChatReplyInfo);
    LInfo.User := KXChatUserOfKey(ARequest.ConversationKey);
    LInfo.UserName := ARequest.Context.UserName;
    LInfo.Profile := ARequest.Context.Profile;
    LInfo.Provider := ARequest.ProviderName;
    LInfo.Model := ARequest.Context.Model.Model;
    if LInfo.Model = '' then
      LInfo.Model := ARequest.Context.Model.Name;
    if LInfo.Model = '' then
      LInfo.Model := KXChatSoleModel(ARequest.Context.Profile).Model;
    LInfo.Usage := ARequest.Usage;
    if AOnWorker then
      LInfo.Usage.Add(KXChatTakeReportedUsage);
    LInfo.StartedAt := ARequest.SubmittedAt;
    if ARequest.SubmittedAt > 0 then
      LInfo.DurationMs := MilliSecondsBetween(Now, ARequest.SubmittedAt);
    LInfo.Outcome := AOutcome;
    LInfo.Error := AError;
    LInfo.Rounds := Length(ARequest.Context.Rounds);
    for LRound in ARequest.Context.Rounds do
      for LCall in LRound.Calls do
        LInfo.Actions := LInfo.Actions + [LCall.Name];
    LInfo.ViewName := ARequest.Context.ViewName;
    LInfo.RequestTag := ARequest.Context.RequestTag;
    LInfo.ReferenceId := ARequest.Context.ReferenceId;
    LInfo.Documents := KXChatDescribeDocuments(ARequest.Context.Attachments);
    LInfo.FromApplication := ARequest.Context.FromApplication;
    LInfo.DatabaseName := ARequest.Context.DatabaseName;
  except
    on E: Exception do
    begin
      TEFLogger.Instance.Log('Help Chat: the use of a reply could not be described: ' + E.Message,
        TEFLogger.LOG_LOW);
      Exit;
    end;
  end;
  KXChatRecordReply(LInfo);
end;

class function TKXChatRunner.TokenKey(const AKey, AId: string): string;
begin
  Result := AKey + '|' + AId;
end;

function TKXChatRunner.TakeToken(const AKey, AId: string): IKXChatCancelToken;
begin
  FTokensLock.Enter;
  try
    if not FTokens.TryGetValue(TokenKey(AKey, AId), Result) then
      Result := nil;
  finally
    FTokensLock.Leave;
  end;
end;

procedure TKXChatRunner.ReleaseToken(const AKey, AId: string);
begin
  FTokensLock.Enter;
  try
    FTokens.Remove(TokenKey(AKey, AId));
  finally
    FTokensLock.Leave;
  end;
end;

procedure TKXChatRunner.CancelAll;
var
  LToken: IKXChatCancelToken;
begin
  FTokensLock.Enter;
  try
    for LToken in FTokens.Values do
      LToken.Cancel;
  finally
    FTokensLock.Leave;
  end;
end;

procedure TKXChatRunner.Pause(const ARequest: TKXChatRequest; const ARound: TKXChatToolRound;
  const ACalls: TArray<TKXChatToolCall>);
var
  LRequest: TKXChatRequest;
begin
  // The round keeps every call and the results of those the server already
  // answered; the browser is handed only its own calls.
  LRequest := ARequest;
  LRequest.Context.Rounds := LRequest.Context.Rounds + [ARound];
  LRequest.PausedAt := Now;
  FTokensLock.Enter;
  try
    FPaused.AddOrSetValue(TokenKey(ARequest.ConversationKey, ARequest.AssistantId), LRequest);
  finally
    FTokensLock.Leave;
  end;
  TKXChatStore.Instance.SetAssistantAction(ARequest.ConversationKey, ARequest.AssistantId,
    BuildActionJson(ACalls, ARequest.Context.Tools));
end;

procedure TKXChatRunner.DropExpiredPauses;
var
  LPair: TPair<string, TKXChatRequest>;
  LExpired: TList<TKXChatRequest>;
  LRequest: TKXChatRequest;
  LLimit: TDateTime;
begin
  LExpired := TList<TKXChatRequest>.Create;
  try
    FTokensLock.Enter;
    try
      for LPair in FPaused do
      begin
        LLimit := IncMinute(LPair.Value.PausedAt, StrToIntDef(KXChatSetting(
          LPair.Value.Context.Profile, 'Skills/ConfirmTimeout'), KX_SKILLS_DEF_CONFIRMTIMEOUT));
        if Now > LLimit then
          LExpired.Add(LPair.Value);
      end;
      for LRequest in LExpired do
        FPaused.Remove(TokenKey(LRequest.ConversationKey, LRequest.AssistantId));
    finally
      FTokensLock.Leave;
    end;
    // Outside the lock: the store has its own.
    for LRequest in LExpired do
    begin
      TKXChatStore.Instance.CompletePending(LRequest.ConversationKey, LRequest.AssistantId,
        _('The action was not confirmed in time.'));
      RecordEnd(LRequest, croCancelled, '', False);
    end;
  finally
    LExpired.Free;
  end;
end;

function TKXChatRunner.ClosePaused(const AKey, AReason: string): Integer;
var
  LPair: TPair<string, TKXChatRequest>;
  LClosed: TList<TKXChatRequest>;
  LRequest: TKXChatRequest;
  LMessage: TKXChatMessage;
begin
  DropExpiredPauses;
  LClosed := TList<TKXChatRequest>.Create;
  try
    FTokensLock.Enter;
    try
      for LPair in FPaused do
        if LPair.Value.ConversationKey = AKey then
          LClosed.Add(LPair.Value);
      for LRequest in LClosed do
        FPaused.Remove(TokenKey(LRequest.ConversationKey, LRequest.AssistantId));
    finally
      FTokensLock.Leave;
    end;
    // Outside the lock: the store has its own. The reason follows what the
    // reply had already written, or replaces nothing when it had written none.
    for LRequest in LClosed do
    begin
      if TKXChatStore.Instance.TryGetMessage(LRequest.ConversationKey, LRequest.AssistantId, LMessage) and
        (Trim(LMessage.Content) <> '') then
        TKXChatStore.Instance.AppendAssistantToken(LRequest.ConversationKey, LRequest.AssistantId,
          #10#10'_' + AReason + '_');
      TKXChatStore.Instance.CompletePending(LRequest.ConversationKey, LRequest.AssistantId, AReason);
      RecordEnd(LRequest, croCancelled, '', False);
    end;
    Result := LClosed.Count;
  finally
    LClosed.Free;
  end;
end;

procedure TKXChatRunner.CancelConversation(const AKey, AReason: string);
var
  LPair: TPair<string, IKXChatCancelToken>;
  LPrefix: string;
begin
  ClosePaused(AKey, AReason);
  LPrefix := TokenKey(AKey, '');
  FTokensLock.Enter;
  try
    // The tokens of this conversation: its key, then the id of a message.
    for LPair in FTokens do
      if LPair.Key.StartsWith(LPrefix) and
         (LPair.Key.IndexOf('|', LPrefix.Length) < 0) then
        LPair.Value.Cancel;
  finally
    FTokensLock.Leave;
  end;
end;

function TKXChatRunner.IsPaused(const AKey, AAssistantId: string): Boolean;
begin
  FTokensLock.Enter;
  try
    Result := FPaused.ContainsKey(TokenKey(AKey, AAssistantId));
  finally
    FTokensLock.Leave;
  end;
end;

function TKXChatRunner.Resume(const AKey, AAssistantId: string;
  const AResults: TArray<string>): Boolean;
var
  LRequest: TKXChatRequest;
  LLast, I, J, LMaxRounds: Integer;
  LRound: TKXChatToolRound;
  LResult: string;
begin
  DropExpiredPauses;
  FTokensLock.Enter;
  try
    Result := FPaused.TryGetValue(TokenKey(AKey, AAssistantId), LRequest);
    if Result then
    begin
      FPaused.Remove(TokenKey(AKey, AAssistantId));
      // Registered before the request is queued, as in Submit.
      FTokens.AddOrSetValue(TokenKey(AKey, AAssistantId), TKXChatCancelToken.Create);
    end;
  finally
    FTokensLock.Leave;
  end;
  if not Result then
    Exit;
  LLast := High(LRequest.Context.Rounds);
  Assert(LLast >= 0, 'A paused reply has no round: ' + AAssistantId);
  LRound := LRequest.Context.Rounds[LLast];
  // The browser answered its own calls, in the order it was given them; the
  // server's are already answered. One result per call, whatever the browser
  // sent: a missing one is said so, because every call must be answered or
  // the service refuses the request.
  SetLength(LRound.Results, Length(LRound.Calls));
  J := 0;
  for I := 0 to High(LRound.Calls) do
  begin
    if IsImmediateServerCall(LRequest.Context.Tools, LRound.Calls[I]) or
      (StrictArgumentsIssue(LRequest.Context.Tools, LRound.Calls[I]) <> '') then
      Continue;
    if J <= High(AResults) then
      LResult := AResults[J]
    else
      LResult := _('No result was reported.');
    Inc(J);
    // An action of the server the user was asked about: it runs now, if the
    // browser says the user agreed; otherwise its result is the refusal.
    if IsServerCall(LRequest.Context.Tools, LRound.Calls[I]) then
    begin
      if LResult = KX_SKILL_CONFIRMED then
        LResult := RunServerCall(LRequest.Context, LRound.Calls[I], ServerHandler(LRequest.Context.Tools, LRound.Calls[I]))
      else if Trim(LResult) = '' then
        LResult := _('The user refused this action.');
    end;
    // The register hears what the browser reported, before the note to the model.
    NotifyCall(LRequest.Context, LRound.Calls[I], LResult);
    LRound.Results[I] := LResult;
  end;
  LMaxRounds := StrToIntDef(KXChatSetting(LRequest.Context.Profile, 'Skills/MaxToolRounds'),
    KX_SKILLS_DEF_MAXROUNDS);
  NoteLastRound(LRound, Length(LRequest.Context.Rounds), LMaxRounds);
  LRequest.Context.Rounds[LLast] := LRound;
  TKXChatStore.Instance.SetAssistantAction(AKey, AAssistantId, '');
  // The next round's text follows what the bubble already shows.
  if Trim(LRequest.Context.Rounds[LLast].Text) <> '' then
    TKXChatStore.Instance.AppendAssistantToken(AKey, AAssistantId, #10#10);
  Enqueue(LRequest);
end;

function TKXChatRunner.Cancel(const AKey, AAssistantId: string): Boolean;
var
  LToken: IKXChatCancelToken;
  LRequest: TKXChatRequest;
  LWasPaused: Boolean;
begin
  // Waiting for the browser: nothing runs, so the reply is closed here.
  FTokensLock.Enter;
  try
    LWasPaused := FPaused.TryGetValue(TokenKey(AKey, AAssistantId), LRequest);
    if LWasPaused then
      FPaused.Remove(TokenKey(AKey, AAssistantId));
  finally
    FTokensLock.Leave;
  end;
  if LWasPaused then
  begin
    TKXChatStore.Instance.CompletePending(AKey, AAssistantId, _('Reply cancelled.'));
    RecordEnd(LRequest, croCancelled, '', False);
    Exit(True);
  end;
  LToken := TakeToken(AKey, AAssistantId);
  Result := Assigned(LToken);
  if Result then
    LToken.Cancel;
end;

procedure TKXChatRunner.Submit(const AKey, AAssistantId, AProviderName: string;
  const AContext: TKXChatContext; const AMaxHistory: Integer);
var
  LRequest: TKXChatRequest;
begin
  LRequest := Default(TKXChatRequest);
  LRequest.ConversationKey := AKey;
  LRequest.AssistantId := AAssistantId;
  LRequest.ProviderName := AProviderName;
  LRequest.Context := AContext;
  // The database of the session that asked, carried by its chat user: the
  // worker has no session to read it from.
  LRequest.Context.DatabaseName := KXChatDatabaseOfUser(KXChatUserOfKey(AKey));
  LRequest.MaxHistory := AMaxHistory;
  LRequest.SubmittedAt := Now;
  DropExpiredPauses;
  // Registered before the request is queued: a cancel arriving while it is still
  // in the queue must find the token, or it would have nothing to cancel.
  FTokensLock.Enter;
  try
    FTokens.AddOrSetValue(TokenKey(AKey, AAssistantId), TKXChatCancelToken.Create);
  finally
    FTokensLock.Leave;
  end;
  Enqueue(LRequest);
end;

procedure TKXChatRunner.Enqueue(const ARequest: TKXChatRequest);
begin
  if FSubmissions.PushItem(ARequest) = wrSignaled then
    Exit;
  // The queue stayed full: the reply is closed here, with a reason the user
  // can act on, instead of leaving the request waiting and the bubble pending.
  ReleaseToken(ARequest.ConversationKey, ARequest.AssistantId);
  TKXChatStore.Instance.FailAssistant(ARequest.ConversationKey, ARequest.AssistantId,
    _('The assistant is busy: please try again in a moment.'));
end;

function TKXChatRunner.ActiveCount(const AKey: string): Integer;
var
  LPair: TPair<string, IKXChatCancelToken>;
  LPrefix: string;
begin
  Result := 0;
  LPrefix := TokenKey(AKey, '');
  FTokensLock.Enter;
  try
    // A reply the user stopped is not counted, even while its worker has yet
    // to notice (it is waiting for the service): whoever pressed Stop must be
    // able to ask again at once.
    for LPair in FTokens do
      if LPair.Key.StartsWith(LPrefix) and (LPair.Key.IndexOf('|', LPrefix.Length) < 0) and
         not LPair.Value.IsCancelled and not FPaused.ContainsKey(LPair.Key) then
        Inc(Result);
  finally
    FTokensLock.Leave;
  end;
end;

class function TKXChatRunner.Instance: TKXChatRunner;
begin
  if FRunnerInstance = nil then
  begin
    FSingletonLock.Enter;
    try
      if FRunnerInstance = nil then
        FRunnerInstance := TKXChatRunner.Create(
          TKConfig.Instance.Config.GetInteger('HelpChat/PoolSize', KX_HELPCHAT_DEF_POOLSIZE));
    finally
      FSingletonLock.Leave;
    end;
  end;
  Result := FRunnerInstance;
end;

initialization
  FSingletonLock := TCriticalSection.Create;

finalization
  FreeAndNil(FRunnerInstance);
  FreeAndNil(FStoreInstance);
  FreeAndNil(FSingletonLock);

end.
