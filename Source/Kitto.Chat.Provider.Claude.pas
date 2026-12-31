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
///  Claude-backed help-chat provider (name <c>claude</c>). It sends the
///  conversation to Anthropic's Messages API (<c>POST /v1/messages</c>) with
///  <c>stream: true</c> and forwards each token to the runner via the
///  <c>AOnToken</c> callback as it arrives, so the poll endpoint returns the
///  growing partial reply and the drawer fills in incrementally with no
///  server-push (SSE-to-the-browser) machinery — the existing 1.2s client poll
///  is enough. There is no official Anthropic SDK for Delphi, so the call is
///  made with <c>System.Net.HttpClient</c> and the Anthropic Server-Sent-Events
///  response is parsed by <see cref="TKXAnthropicStream" /> as bytes arrive.
///
///  Answers are grounded on the bundled documentation index (RAG): the pages
///  best matching the question are injected into the system prompt via
///  <see cref="KXSearchHelpPages" /> so the model answers from the real docs and
///  cites the published page instead of inventing details.
///
///  Configuration (Config.yaml, all under <c>HelpChat/Claude/</c>):
///  <code>
///  HelpChat:
///    Provider: claude
///    Claude:
///      ApiKey: %ENV(ANTHROPIC_API_KEY)%   # or the key directly; env var is the fallback
///      Model: claude-haiku-4-5            # default
///      MaxTokens: 1024
///      Version: 2023-06-01                # anthropic-version header
///      BaseUrl: https://api.anthropic.com
///      GroundingMaxPages: 3               # doc pages injected as context (0 = off)
///      SystemPrompt: ''                   # optional override of the base instruction
///      ConnectTimeoutMs: 15000
///      ResponseTimeoutMs: 120000
///  </code>
///  The API key is read from <c>HelpChat/Claude/ApiKey</c> (macro-expanded, so
///  <c>%ENV(...)%</c> works) and falls back to the <c>ANTHROPIC_API_KEY</c>
///  environment variable. When neither is set the provider raises a clear
///  configuration error (surfaced in the chat as an error bubble).
/// </summary>
unit Kitto.Chat.Provider.Claude;

{$I Kitto.Defines.inc}

interface

uses
  EF.Tree,
  EF.YAML.Attributes,
  Kitto.Chat.Provider,
  Kitto.Chat.Attachments;

const
  // Claude provider default values — single source of truth, shared by the reader
  // below (getter defaults), its [YamlNode] attributes and the KIDE frame.
  KX_CLAUDE_DEF_MODEL = 'claude-haiku-4-5';
  KX_CLAUDE_DEF_MAXTOKENS = 4096;
  KX_CLAUDE_DEF_GROUNDING = 3;
  KX_CLAUDE_DEF_VERSION = '2023-06-01';
  KX_CLAUDE_DEF_BASEURL = 'https://api.anthropic.com';
  KX_CLAUDE_DEF_CONNECTTIMEOUTMS = 15000;
  KX_CLAUDE_DEF_RESPONSETIMEOUTMS = 120000;
  KX_CLAUDE_DEF_PROMPTCACHING = True;

type
  /// <summary>
  ///  Typed reader for the Claude help-chat provider settings (Provider: claude).
  ///  Two roles in one class, co-located with the provider it configures:
  ///   (1) runtime — reads every HelpChat/Claude/* value ONCE at construction into
  ///       fields, so the provider accesses them as FConfig.Model instead of
  ///       repeated Config.GetString/GetInteger tree lookups;
  ///   (2) design-time — the [YamlNode] attributes let KIDE discover the schema via
  ///       RTTI, and the class-level [YamlConfigNode('HelpChat/Claude')] binds it to
  ///       that YAML node WITHOUT the parent config class referencing it by type
  ///       (KIDE finds it by scanning the linked types). It is a plain reader
  ///       (not a TEFNode): it reads from the config tree, it does not live in it.
  /// </summary>
  /// <example>
  ///  HelpChat:
  ///    Provider: claude
  ///    Claude:
  ///      ApiKey: %ENV(ANTHROPIC_API_KEY)%
  ///      Model: claude-haiku-4-5
  ///      MaxTokens: 1024
  ///      GroundingMaxPages: 3
  /// </example>
  [YamlConfigNode('HelpChat/Claude')]
  TKClaudeProviderConfig = class
  private
    FApiKey: string;
    FModel: string;
    FMaxTokens: Integer;
    FGroundingMaxPages: Integer;
    FSystemPrompt: string;
    FBaseUrl: string;
    FVersion: string;
    FConnectTimeoutMs: Integer;
    FResponseTimeoutMs: Integer;
    FPromptCaching: Boolean;
    FSectionKey: string;
    FSectionBaseUrl: string;
  public
    /// <summary>Reads HelpChat/Claude/* from AConfig once. ApiKey is macro-expanded
    /// and falls back to the ANTHROPIC_API_KEY env var when empty; BaseUrl is
    /// normalized (no trailing slash); SystemPrompt is the raw override ('' means
    /// the provider applies its localized default). AConfig is normally
    /// TKConfig.Instance.Config.</summary>
    constructor Create(const AConfig: TEFTree; const AProfile: string = '');

    /// <summary>The model the user chose replaces the section's model,
    /// endpoint and key where it names them (see KXChatResolveApiKey).</summary>
    procedure ApplyModel(const AEntry: TKXChatModelEntry);

    [YamlNode('ApiKey', 'Anthropic API key. Supports %ENV(ANTHROPIC_API_KEY)%; falls back to the ANTHROPIC_API_KEY env var when empty')]
    property ApiKey: string read FApiKey;

    [YamlNode('Model', KX_CLAUDE_DEF_MODEL, 'Claude model id')]
    property Model: string read FModel;

    [YamlNode('MaxTokens', KX_CLAUDE_DEF_MAXTOKENS, 'Maximum tokens in the assistant reply')]
    property MaxTokens: Integer read FMaxTokens;

    [YamlNode('GroundingMaxPages', KX_CLAUDE_DEF_GROUNDING, 'Documentation pages injected as RAG context (0 = off)')]
    property GroundingMaxPages: Integer read FGroundingMaxPages;

    [YamlNode('SystemPrompt', 'System prompt override (empty = framework default)', True)]
    property SystemPrompt: string read FSystemPrompt;

    [YamlNode('BaseUrl', KX_CLAUDE_DEF_BASEURL, 'Anthropic API base URL')]
    property BaseUrl: string read FBaseUrl;

    [YamlNode('Version', KX_CLAUDE_DEF_VERSION, 'Value of the anthropic-version header')]
    property Version: string read FVersion;

    [YamlNode('ConnectTimeoutMs', KX_CLAUDE_DEF_CONNECTTIMEOUTMS, 'HTTP connect timeout in milliseconds')]
    property ConnectTimeoutMs: Integer read FConnectTimeoutMs;

    [YamlNode('ResponseTimeoutMs', KX_CLAUDE_DEF_RESPONSETIMEOUTMS, 'HTTP response timeout in milliseconds')]
    property ResponseTimeoutMs: Integer read FResponseTimeoutMs;

    [YamlNode('PromptCaching', 'True', 'Keep the system prompt and the conversation in the prompt cache of the service: the time, the screen and the excerpts go with the question instead of in the system prompt, and the next question reads the rest from the cache')]
    property PromptCaching: Boolean read FPromptCaching;
  end;

  /// <summary>Streams assistant replies from Anthropic's Claude Messages API.</summary>
  TKXClaudeProvider = class(TKXChatProviderBase, IKXChatToolProvider)
  private
    FConfig: TKClaudeProviderConfig;
  public
    /// <summary>Reads the HelpChat/Claude/* config once (the provider is created
    /// per chat request), so Generate accesses typed fields instead of the tree.</summary>
    constructor Create; override;
    destructor Destroy; override;
    function GetName: string; override;
    function SupportsStreaming: Boolean; override;
    function SupportsDocuments: Boolean; override;
    function CompleteText(const APrompt: string; const AMaxTokens: Integer;
      const ACancel: IKXChatCancelToken): string; override;
    procedure Configure(const AProfile: string); override;
    procedure ApplyModel(const AEntry: TKXChatModelEntry); override;
    function ConfigurationIssue: string; override;
    function ModelId: string; override;
    function Generate(const AHistory: TArray<TKXChatMessage>;
      const AContext: TKXChatContext; const AOnToken: TKXChatTokenProc;
      const ACancel: IKXChatCancelToken): string; override;
    /// <summary>Generate with the skills of AContext.Tools offered and the
    /// rounds of AContext.Rounds replayed (IKXChatToolProvider).</summary>
    function GenerateWithTools(const AHistory: TArray<TKXChatMessage>;
      const AContext: TKXChatContext; const AOnToken: TKXChatTokenProc;
      const ACancel: IKXChatCancelToken; out ACalls: TArray<TKXChatToolCall>): string;
    /// <summary>
    ///  The JSON body of a Messages request. With <c>ACache</c> the system prompt
    ///  (<c>ASystem</c>, the stable part) carries a breakpoint of the prompt
    ///  cache and so does the question, the last user turn; the context of the
    ///  question (<c>AQuestionContext</c>: the time, the screen, the excerpts)
    ///  goes right after it - a system message among the turns, the channel of
    ///  the application, or with <c>AAsUserText</c> a text block of the question
    ///  for a model that takes none. It never goes back into the history, so the
    ///  next question finds everything up to it in the cache. Without
    ///  <c>ACache</c> <c>ASystem</c> is the whole system prompt and
    ///  <c>AQuestionContext</c> is ignored. <c>AAttachments</c> go on the last
    ///  user turn.
    /// </summary>
    class function BuildRequestBody(const AHistory: TArray<TKXChatMessage>;
      const ASystem, AQuestionContext: string; const AAttachments: TArray<TKXChatAttachment>;
      const AModel: string; const AMaxTokens: Integer; const ACache, AAsUserText: Boolean): string; overload; static;
    /// <summary>The same, with the skills offered as <c>tools</c> and the
    /// rounds of this reply replayed after the question: an assistant turn
    /// with the <c>tool_use</c> blocks, a user turn with their
    /// <c>tool_result</c>.</summary>
    class function BuildRequestBody(const AHistory: TArray<TKXChatMessage>;
      const ASystem, AQuestionContext: string; const AAttachments: TArray<TKXChatAttachment>;
      const AModel: string; const AMaxTokens: Integer; const ACache, AAsUserText: Boolean;
      const ATools: TArray<TKXChatToolDef>; const ARounds: TArray<TKXChatToolRound>): string; overload; static;
    /// <summary>The same, with <c>AForcedTool</c>, when not empty, as the
    /// tool the model must call (<c>tool_choice</c> of type <c>tool</c>).</summary>
    class function BuildRequestBody(const AHistory: TArray<TKXChatMessage>;
      const ASystem, AQuestionContext: string; const AAttachments: TArray<TKXChatAttachment>;
      const AModel: string; const AMaxTokens: Integer; const ACache, AAsUserText: Boolean;
      const ATools: TArray<TKXChatToolDef>; const ARounds: TArray<TKXChatToolRound>;
      const AForcedTool: string): string; overload; static;
    /// <summary>The same, with <c>AOutputSchema</c>, when not empty, as the
    /// form of the answer (<c>output_config.format</c> of type
    /// <c>json_schema</c>): the text of the reply is JSON matching it.</summary>
    class function BuildRequestBody(const AHistory: TArray<TKXChatMessage>;
      const ASystem, AQuestionContext: string; const AAttachments: TArray<TKXChatAttachment>;
      const AModel: string; const AMaxTokens: Integer; const ACache, AAsUserText: Boolean;
      const ATools: TArray<TKXChatToolDef>; const ARounds: TArray<TKXChatToolRound>;
      const AForcedTool, AOutputSchema: string): string; overload; static;
  strict private
    function DoGenerate(const AHistory: TArray<TKXChatMessage>;
      const AContext: TKXChatContext; const AOnToken: TKXChatTokenProc;
      const ACancel: IKXChatCancelToken; const AWithTools: Boolean;
      out ACalls: TArray<TKXChatToolCall>): string;
  end;

const
  /// <summary>Name of the Claude help-chat provider.</summary>
  KX_CHAT_PROVIDER_CLAUDE = 'claude';

/// <summary>
///  True when AModel (or a dated snapshot of it) takes no system message among
///  the turns, so the context of the question travels as text of the user: the
///  models known to refuse it, and those that refused it since the process
///  started.
/// </summary>
function KXClaudeRefusesSystemMessages(const AModel: string): Boolean;

/// <summary>
///  True when AModel (or a dated snapshot of it) refuses a forced tool
///  (<c>tool_choice</c> of type <c>tool</c> or <c>any</c>): the newer models,
///  and those that refused it since the process started. For them the required
///  action is asked in words, and the strict schema keeps the arguments right.
/// </summary>
function KXClaudeRefusesForcedTool(const AModel: string): Boolean;

implementation

uses
  System.SysUtils,
  System.Classes,
  System.Generics.Collections,
  System.StrUtils,
  System.JSON,
  System.Net.HttpClient,
  System.Net.URLClient,
  EF.Localization,
  EF.Logger,
  Kitto.Config,
  Kitto.Chat.Prompt,
  Kitto.Chat.Stream,
  Kitto.Chat.DocSearch;

type
  /// <summary>
  ///  Write-only TStream that receives the Anthropic SSE response body as it is
  ///  streamed by THTTPClient and parses it incrementally. It accumulates raw
  ///  bytes, splits on newlines, and for each complete <c>data:</c> line decodes
  ///  the JSON event; on a <c>content_block_delta</c> / <c>text_delta</c> it
  ///  appends the token to the running text and invokes the token callback. The
  ///  full decoded body is also kept so a non-SSE error response (HTTP >= 400
  ///  returns a plain JSON error, not a stream) can be reported.
  /// </summary>
  /// <summary>
  ///  The sink of the Anthropic stream: the machinery is the shared one, what
  ///  is Anthropic's is the shape of the events - a content_block_delta
  ///  carrying a text_delta, and an error event.
  /// </summary>
  TKXAnthropicStream = class(TKXChatSSEStream)
  strict private
    FStopReason: string;
    FInputTokens: Integer;
    FCacheReadTokens: Integer;
    FCacheWriteTokens: Integer;
    FOutputTokens: Integer;
    FCalls: TArray<TKXChatToolCall>;
    // Index in FCalls of the tool_use block being streamed, -1 when the
    // current block is not one.
    FCurrentCall: Integer;
    procedure ReadUsage(const AUsage: TJSONValue);
  protected
    procedure ProcessLine(const ALine: string); override;
  public
    procedure AfterConstruction; override;
    /// <summary>The tool_use blocks of the reply, arguments complete.</summary>
    property Calls: TArray<TKXChatToolCall> read FCalls;
    /// <summary>stop_reason of the message_delta event: end_turn, max_tokens,
    /// stop_sequence... Empty until the stream says it.</summary>
    property StopReason: string read FStopReason;
    /// <summary>The usage the stream reported (message_start, then
    /// message_delta): what was read at full price, read from the cache,
    /// written to it, and written in the reply.</summary>
    property InputTokens: Integer read FInputTokens;
    property CacheReadTokens: Integer read FCacheReadTokens;
    property CacheWriteTokens: Integer read FCacheWriteTokens;
    property OutputTokens: Integer read FOutputTokens;
  end;

  /// <summary>The service refused the request (HTTP status of 300 or more):
  /// told apart from an error inside a stream that had started, because only
  /// a refused request may be sent again.</summary>
  EKXClaudeRefused = class(Exception);

{ TKXAnthropicStream }

procedure TKXAnthropicStream.AfterConstruction;
begin
  inherited;
  FCurrentCall := -1;
end;

procedure TKXAnthropicStream.ReadUsage(const AUsage: TJSONValue);

  // A counter the event carries as a number; null or missing keeps the last.
  function Counter(const AName: string; const ALast: Integer): Integer;
  var
    LValue: TJSONValue;
  begin
    LValue := TJSONObject(AUsage).GetValue(AName);
    if LValue is TJSONNumber then
      Result := TJSONNumber(LValue).AsInt
    else
      Result := ALast;
  end;

begin
  if not (AUsage is TJSONObject) then
    Exit;
  FInputTokens := Counter('input_tokens', FInputTokens);
  FCacheReadTokens := Counter('cache_read_input_tokens', FCacheReadTokens);
  FCacheWriteTokens := Counter('cache_creation_input_tokens', FCacheWriteTokens);
  FOutputTokens := Counter('output_tokens', FOutputTokens);
end;

procedure TKXAnthropicStream.ProcessLine(const ALine: string);
var
  LData: string;
  LRoot, LDelta, LErr: TJSONObject;
  LType: string;
begin
  // Only SSE payload lines matter; ignore "event:" lines and blank separators.
  if not ALine.StartsWith('data:') then
    Exit;
  LData := Trim(System.Copy(ALine, 6, MaxInt)); // after 'data:'
  if (LData = '') or (LData = '[DONE]') then
    Exit;

  try
    LRoot := KXChatParseJsonObject(LData);
  except
    LRoot := nil; // ignore a malformed fragment rather than fail the whole reply
  end;
  if LRoot = nil then
    Exit;
  try
    LType := LRoot.GetValue<string>('type', '');
    if LType = 'content_block_delta' then
    begin
      LDelta := KXChatJsonChild(LRoot, 'delta');
      if (LDelta <> nil) and (LDelta.GetValue<string>('type', '') = 'text_delta') then
      begin
        Emit(LDelta.GetValue<string>('text', ''));
      end
      // The arguments of a call come in pieces of JSON text, whole only at the
      // end of the block.
      else if (LDelta <> nil) and (LDelta.GetValue<string>('type', '') = 'input_json_delta')
        and (FCurrentCall >= 0) then
        FCalls[FCurrentCall].Arguments := FCalls[FCurrentCall].Arguments +
          LDelta.GetValue<string>('partial_json', '');
    end
    else if LType = 'content_block_start' then
    begin
      FCurrentCall := -1;
      LDelta := KXChatJsonChild(LRoot, 'content_block');
      if (LDelta <> nil) and (LDelta.GetValue<string>('type', '') = 'tool_use') then
      begin
        SetLength(FCalls, Length(FCalls) + 1);
        FCurrentCall := High(FCalls);
        FCalls[FCurrentCall].Id := LDelta.GetValue<string>('id', '');
        FCalls[FCurrentCall].Name := LDelta.GetValue<string>('name', '');
      end;
    end
    else if LType = 'content_block_stop' then
      FCurrentCall := -1
    else if LType = 'message_start' then
    begin
      LDelta := KXChatJsonChild(LRoot, 'message');
      if LDelta <> nil then
        ReadUsage(LDelta.GetValue('usage'));
    end
    else if LType = 'message_delta' then
    begin
      ReadUsage(LRoot.GetValue('usage'));
      // Why the reply ended: max_tokens means the service cut it.
      LDelta := KXChatJsonChild(LRoot, 'delta');
      if LDelta <> nil then
        FStopReason := LDelta.GetValue<string>('stop_reason', FStopReason);
    end
    else if LType = 'error' then
    begin
      LErr := KXChatJsonChild(LRoot, 'error');
      if LErr <> nil then
        Fail(LErr.GetValue<string>('message', _('The AI provider returned an error.')))
      else
        Fail(_('The AI provider returned an error.'));
    end;
  finally
    LRoot.Free;
  end;
end;

{ Helpers }



// The content of the user turn the attachments belong to: a document block per
// PDF, an image block per picture, and the text last - the order Anthropic
// recommends, because a question read after its documents is answered against
// them. A text attachment is not a block: it was decoded when it arrived and is
// already part of that text. The caller owns the array.
function BuildUserContent(const AText: string;
  const AAttachments: TArray<TKXChatAttachment>): TJSONArray;
var
  LBlock, LSource: TJSONObject;
  I: Integer;
begin
  Result := TJSONArray.Create;
  try
    for I := Low(AAttachments) to High(AAttachments) do
    begin
      if (AAttachments[I].Kind = cakText) or (Length(AAttachments[I].Data) = 0) then
        Continue;
      LSource := TJSONObject.Create;
      LSource.AddPair('type', 'base64');
      LSource.AddPair('media_type', AAttachments[I].MediaType);
      LSource.AddPair('data', AAttachments[I].Base64);
      LBlock := TJSONObject.Create;
      if AAttachments[I].Kind = cakImage then
        LBlock.AddPair('type', 'image')
      else
      begin
        LBlock.AddPair('type', 'document');
        // Not part of the API for an image, and useful on a document: the model
        // quotes the name back when it says where a value came from, and with
        // two invoices attached that is the only way the user tells the two
        // answers apart.
        LBlock.AddPair('title', AAttachments[I].FileName);
      end;
      LBlock.AddPair('source', LSource);
      Result.AddElement(LBlock);
    end;

    LBlock := TJSONObject.Create;
    LBlock.AddPair('type', 'text');
    LBlock.AddPair('text', KXChatQuestionWithText(AText, AAttachments));
    Result.AddElement(LBlock);
  except
    Result.Free;
    raise;
  end;
end;


// Extracts a human-readable message from a refused Anthropic response body;
// when the body has none, the address called and the model are named.
function ExtractApiError(const ARaw: string; const AStatus: Integer;
  const AStatusText, AUrl, AModel: string): string;
var
  LRoot, LErr: TJSONObject;
begin
  Result := '';
  if Trim(ARaw) <> '' then
  begin
    try
      LRoot := KXChatParseJsonObject(Trim(ARaw));
    except
      LRoot := nil;
    end;
    if LRoot <> nil then
      try
        LErr := KXChatJsonChild(LRoot, 'error');
        if LErr <> nil then
          Result := LErr.GetValue<string>('message', '');
      finally
        LRoot.Free;
      end;
  end;
  if Result = '' then
    Result := KXChatApiErrorText('Claude', AStatus, AStatusText, AUrl, AModel);
end;

{ TKClaudeProviderConfig }

constructor TKClaudeProviderConfig.Create(const AConfig: TEFTree;
  const AProfile: string);
const
  PFX = 'Claude/';
begin
  inherited Create;
  // Every value is read through the profile: HelpChat/Profiles/<p>/Claude/X
  // when that node exists, HelpChat/Claude/X otherwise. An assistant may
  // therefore be answered by another model, with another key and another
  // endpoint, without a second copy of everything else.
  // ApiKey: macro-expanded (so %ENV(...)% works), env-var fallback when empty.
  FSectionKey := KXChatSettingResolved(AProfile, PFX + 'ApiKey');
  FModel := KXChatSettingRaw(AProfile, PFX + 'Model', KX_CLAUDE_DEF_MODEL);
  FMaxTokens := KXChatSettingInteger(AProfile, PFX + 'MaxTokens', KX_CLAUDE_DEF_MAXTOKENS);
  FGroundingMaxPages := KXChatSettingInteger(AProfile, PFX + 'GroundingMaxPages', KX_CLAUDE_DEF_GROUNDING);
  // Raw override; '' means the provider applies its localized default prompt.
  FSystemPrompt := KXChatSetting(AProfile, PFX + 'SystemPrompt');
  // Expanded, so an address can come from the environment (%NAME%).
  FBaseUrl := KXChatSettingResolved(AProfile, PFX + 'BaseUrl', KX_CLAUDE_DEF_BASEURL);
  if FBaseUrl.EndsWith('/') then
    FBaseUrl := FBaseUrl.Substring(0, FBaseUrl.Length - 1);
  FSectionBaseUrl := FBaseUrl;
  // The environment variable only for the official endpoint: a proxy or a
  // compatible server must not receive the key of Anthropic's service.
  FApiKey := KXChatResolveApiKey('', '', FSectionKey, FSectionBaseUrl,
    KX_CLAUDE_DEF_BASEURL, ['ANTHROPIC_API_KEY']);
  FVersion := KXChatSettingRaw(AProfile, PFX + 'Version', KX_CLAUDE_DEF_VERSION);
  FConnectTimeoutMs := KXChatSettingInteger(AProfile, PFX + 'ConnectTimeoutMs', KX_CLAUDE_DEF_CONNECTTIMEOUTMS);
  FResponseTimeoutMs := KXChatSettingInteger(AProfile, PFX + 'ResponseTimeoutMs', KX_CLAUDE_DEF_RESPONSETIMEOUTMS);
  FPromptCaching := KXChatSettingBoolean(AProfile, PFX + 'PromptCaching', KX_CLAUDE_DEF_PROMPTCACHING);
end;

procedure TKClaudeProviderConfig.ApplyModel(const AEntry: TKXChatModelEntry);
begin
  if AEntry.Model <> '' then
    FModel := AEntry.Model;
  if AEntry.BaseUrl <> '' then
    FBaseUrl := AEntry.BaseUrl;
  FApiKey := KXChatResolveApiKey(AEntry.ApiKey, AEntry.BaseUrl, FSectionKey,
    FSectionBaseUrl, KX_CLAUDE_DEF_BASEURL, ['ANTHROPIC_API_KEY']);
end;

{ TKXClaudeProvider }

constructor TKXClaudeProvider.Create;
begin
  inherited Create;
  FConfig := TKClaudeProviderConfig.Create(TKConfig.Instance.Config);
end;

procedure TKXClaudeProvider.Configure(const AProfile: string);
begin
  inherited;
  // Read once, but read again when it turns out this instance answers for one
  // of the declared assistants: its model, its key and its endpoint may be its
  // own. Nothing has been asked of the provider yet at this point.
  if AProfile <> '' then
  begin
    FreeAndNil(FConfig);
    FConfig := TKClaudeProviderConfig.Create(TKConfig.Instance.Config, AProfile);
  end;
end;

destructor TKXClaudeProvider.Destroy;
begin
  FConfig.Free;
  inherited;
end;

procedure TKXClaudeProvider.ApplyModel(const AEntry: TKXChatModelEntry);
begin
  inherited;
  FConfig.ApplyModel(AEntry);
end;

function TKXClaudeProvider.ConfigurationIssue: string;
begin
  if FConfig.ApiKey = '' then
    Result := _('The Claude help provider is not configured: set ' +
      'HelpChat/Claude/ApiKey in Config.yaml (or the ANTHROPIC_API_KEY environment variable).')
  else
    Result := '';
end;

function TKXClaudeProvider.ModelId: string;
begin
  Result := FConfig.Model;
end;

function TKXClaudeProvider.GetName: string;
begin
  Result := KX_CHAT_PROVIDER_CLAUDE;
end;

function TKXClaudeProvider.SupportsStreaming: Boolean;
begin
  Result := True;
end;

function TKXClaudeProvider.SupportsDocuments: Boolean;
begin
  Result := True;
end;


function TKXClaudeProvider.CompleteText(const APrompt: string;
  const AMaxTokens: Integer; const ACancel: IKXChatCancelToken): string;
var
  LClient: THTTPClient;
  LSource: TStringStream;
  LHeaders: TNetHeaders;
  LResponse: IHTTPResponse;
  LRoot, LMsg: TJSONObject;
  LMessages: TJSONArray;
  LBody, LText: string;
  LContent: TJSONArray;
begin
  Result := '';
  if (Trim(APrompt) = '') or (FConfig.ApiKey = '') then
    Exit;
  if Assigned(ACancel) and ACancel.IsCancelled then
    Exit;

  // Nothing here reaches the user, and nothing here may cost the user the
  // answer: whatever goes wrong - the network, the key, a body that is not what
  // we expect - leaves the result empty and the caller carries on without it.
  try
    LRoot := TJSONObject.Create;
    try
      LRoot.AddPair('model', FConfig.Model);
      LRoot.AddPair('max_tokens', TJSONNumber.Create(AMaxTokens));
      // The same question must give the same terms: this is a lookup, not a
      // piece of writing.
      LRoot.AddPair('temperature', TJSONNumber.Create(0));
      LMessages := TJSONArray.Create;
      LMsg := TJSONObject.Create;
      LMsg.AddPair('role', 'user');
      LMsg.AddPair('content', APrompt);
      LMessages.AddElement(LMsg);
      LRoot.AddPair('messages', LMessages);
      LBody := LRoot.ToJSON;
    finally
      LRoot.Free;
    end;

    LClient := THTTPClient.Create;
    LSource := TStringStream.Create(LBody, TEncoding.UTF8);
    try
      LClient.ConnectionTimeout := FConfig.ConnectTimeoutMs;
      LClient.ResponseTimeout := FConfig.ResponseTimeoutMs;
      // No redirect is followed: the client would repeat the headers - the
      // key among them - at whatever address the answer names.
      LClient.HandleRedirects := False;
      LHeaders := [
        TNetHeader.Create('x-api-key', FConfig.ApiKey),
        TNetHeader.Create('anthropic-version', FConfig.Version),
        TNetHeader.Create('content-type', 'application/json')
      ];
      LResponse := LClient.Post(FConfig.BaseUrl + '/v1/messages', LSource, nil, LHeaders);
      if LResponse.StatusCode >= 300 then
        Exit;

      LRoot := KXChatParseJsonObject(LResponse.ContentAsString(TEncoding.UTF8));
      if not Assigned(LRoot) then
        Exit;
      try
        // { "content": [ { "type": "text", "text": "..." } ], ... }
        if LRoot.TryGetValue<TJSONArray>('content', LContent) and (LContent.Count > 0) and
          (LContent.Items[0] is TJSONObject) and
          TJSONObject(LContent.Items[0]).TryGetValue<string>('text', LText)
        then
          Result := LText;
      finally
        LRoot.Free;
      end;
    finally
      LSource.Free;
      LClient.Free;
    end;
  except
    on E: Exception do
    begin
      TEFLogger.Instance.Log('Help Chat: the search terms were not obtained: ' +
        E.Message, TEFLogger.LOG_DETAILED);
      Result := '';
    end;
  end;
end;


var
  // The models that refused a system message among the turns: their requests
  // carry the context of the question as text of the user, from the first
  // refusal for as long as the process runs.
  GRefusingModels: TStringList;
  GRefusingLock: TObject;

// AModel is AName or a dated snapshot of it: AName, a dash and eight digits.
// Not any longer name: claude-sonnet-5-5 is not a snapshot of claude-sonnet-5.
function IsModelOrSnapshot(const AModel, AName: string): Boolean;
var
  LDate: string;
  I: Integer;
begin
  if SameText(AModel, AName) then
    Exit(True);
  Result := False;
  if not StartsText(AName + '-', AModel) then
    Exit;
  LDate := Copy(AModel, Length(AName) + 2, MaxInt);
  if Length(LDate) <> 8 then
    Exit;
  for I := 1 to Length(LDate) do
    if not CharInSet(LDate[I], ['0'..'9']) then
      Exit;
  Result := True;
end;

function KXClaudeRefusesSystemMessages(const AModel: string): Boolean;
var
  I: Integer;
begin
  TMonitor.Enter(GRefusingLock);
  try
    // The name as it is, or a dated snapshot of it (claude-haiku-4-5-20251001).
    Result := False;
    for I := 0 to GRefusingModels.Count - 1 do
      if IsModelOrSnapshot(AModel, GRefusingModels[I]) then
        Exit(True);
  finally
    TMonitor.Exit(GRefusingLock);
  end;
end;

procedure RememberRefusingModel(const AModel: string);
begin
  TMonitor.Enter(GRefusingLock);
  try
    if GRefusingModels.IndexOf(AModel) < 0 then
      GRefusingModels.Add(AModel);
  finally
    TMonitor.Exit(GRefusingLock);
  end;
end;

// The refusal of a model that takes no system message among the turns (Claude
// Haiku 4.5 and the older ones), told by its words: the service gives it no
// code of its own.
function IsSystemRoleRefusal(const AMessage: string): Boolean;
begin
  Result := ContainsText(AMessage, 'system') and ContainsText(AMessage, 'role') and
    (ContainsText(AMessage, 'not supported') or ContainsText(AMessage, 'unsupported') or
     ContainsText(AMessage, 'not allowed') or ContainsText(AMessage, 'not permitted'));
end;

var
  // The models that refused a forced tool: from the first refusal, for as long
  // as the process runs, the required action is asked in words.
  GForcedToolRefusing: TStringList;

function KXClaudeRefusesForcedTool(const AModel: string): Boolean;
var
  I: Integer;
begin
  TMonitor.Enter(GRefusingLock);
  try
    Result := False;
    for I := 0 to GForcedToolRefusing.Count - 1 do
      if IsModelOrSnapshot(AModel, GForcedToolRefusing[I]) then
        Exit(True);
  finally
    TMonitor.Exit(GRefusingLock);
  end;
end;

procedure RememberForcedToolRefusing(const AModel: string);
begin
  TMonitor.Enter(GRefusingLock);
  try
    if GForcedToolRefusing.IndexOf(AModel) < 0 then
      GForcedToolRefusing.Add(AModel);
  finally
    TMonitor.Exit(GRefusingLock);
  end;
end;

// The refusal of a forced tool ("tool_choice: type "tool" and "any" are not
// supported for this model."), told by its words.
function IsForcedToolRefusal(const AMessage: string): Boolean;
begin
  Result := ContainsText(AMessage, 'tool_choice');
end;

function CacheControl: TJSONObject;
begin
  Result := TJSONObject.Create;
  Result.AddPair('type', 'ephemeral');
end;

class function TKXClaudeProvider.BuildRequestBody(const AHistory: TArray<TKXChatMessage>;
  const ASystem, AQuestionContext: string; const AAttachments: TArray<TKXChatAttachment>;
  const AModel: string; const AMaxTokens: Integer; const ACache, AAsUserText: Boolean): string;
begin
  Result := BuildRequestBody(AHistory, ASystem, AQuestionContext, AAttachments, AModel,
    AMaxTokens, ACache, AAsUserText, nil, nil);
end;

// A JSON object from text, or an empty object: the arguments of a call come
// from the model and are not trusted to parse. The caller owns the result.
function ParseObjectOrEmpty(const AText: string): TJSONObject;
var
  LValue: TJSONValue;
begin
  LValue := nil;
  if Trim(AText) <> '' then
    LValue := TJSONObject.ParseJSONValue(AText);
  if LValue is TJSONObject then
    Result := TJSONObject(LValue)
  else
  begin
    LValue.Free;
    Result := TJSONObject.Create;
  end;
end;

class function TKXClaudeProvider.BuildRequestBody(const AHistory: TArray<TKXChatMessage>;
  const ASystem, AQuestionContext: string; const AAttachments: TArray<TKXChatAttachment>;
  const AModel: string; const AMaxTokens: Integer; const ACache, AAsUserText: Boolean;
  const ATools: TArray<TKXChatToolDef>; const ARounds: TArray<TKXChatToolRound>): string;
begin
  Result := BuildRequestBody(AHistory, ASystem, AQuestionContext, AAttachments, AModel,
    AMaxTokens, ACache, AAsUserText, ATools, ARounds, '');
end;

class function TKXClaudeProvider.BuildRequestBody(const AHistory: TArray<TKXChatMessage>;
  const ASystem, AQuestionContext: string; const AAttachments: TArray<TKXChatAttachment>;
  const AModel: string; const AMaxTokens: Integer; const ACache, AAsUserText: Boolean;
  const ATools: TArray<TKXChatToolDef>; const ARounds: TArray<TKXChatToolRound>;
  const AForcedTool: string): string;
begin
  Result := BuildRequestBody(AHistory, ASystem, AQuestionContext, AAttachments, AModel,
    AMaxTokens, ACache, AAsUserText, ATools, ARounds, AForcedTool, '');
end;

class function TKXClaudeProvider.BuildRequestBody(const AHistory: TArray<TKXChatMessage>;
  const ASystem, AQuestionContext: string; const AAttachments: TArray<TKXChatAttachment>;
  const AModel: string; const AMaxTokens: Integer; const ACache, AAsUserText: Boolean;
  const ATools: TArray<TKXChatToolDef>; const ARounds: TArray<TKXChatToolRound>;
  const AForcedTool, AOutputSchema: string): string;
var
  LTools, LResults: TJSONArray;
  LTool: TJSONObject;
  J: Integer;
  LRoot, LMsg, LBlock: TJSONObject;
  LMessages, LContent: TJSONArray;
  I, LLastUser: Integer;
begin
  LRoot := TJSONObject.Create;
  try
    LRoot.AddPair('model', AModel);
    LRoot.AddPair('max_tokens', TJSONNumber.Create(AMaxTokens));
    LRoot.AddPair('stream', TJSONBool.Create(True));
    // An empty text block is refused by the service.
    if ACache and (ASystem <> '') then
    begin
      LBlock := TJSONObject.Create;
      LBlock.AddPair('type', 'text');
      LBlock.AddPair('text', ASystem);
      LBlock.AddPair('cache_control', CacheControl);
      LRoot.AddPair('system', TJSONArray.Create(LBlock));
    end
    else if ASystem <> '' then
      LRoot.AddPair('system', ASystem);

    // The question being asked is the last user turn: the attachments go
    // with it - they belong to the conversation and go up again with every
    // later question, once per request - and so does the context.
    LLastUser := -1;
    for I := High(AHistory) downto Low(AHistory) do
      if (AHistory[I].Role = crUser) and (Trim(AHistory[I].Content) <> '') then
      begin
        LLastUser := I;
        Break;
      end;

    LMessages := TJSONArray.Create;
    LRoot.AddPair('messages', LMessages);
    for I := Low(AHistory) to High(AHistory) do
    begin
      // System messages of the store are not sent; empties are skipped.
      if (AHistory[I].Role = crSystem) or (Trim(AHistory[I].Content) = '') then
        Continue;
      LMsg := TJSONObject.Create;
      if AHistory[I].Role = crUser then
        LMsg.AddPair('role', 'user')
      else
        LMsg.AddPair('role', 'assistant');
      if (I = LLastUser) and (ACache or (Length(AAttachments) > 0)) then
      begin
        LContent := BuildUserContent(AHistory[I].Content, AAttachments);
        LMsg.AddPair('content', LContent);
        if ACache then
        begin
          (LContent.Items[LContent.Count - 1] as TJSONObject).AddPair('cache_control', CacheControl);
          if AAsUserText and (AQuestionContext <> '') then
          begin
            LBlock := TJSONObject.Create;
            LBlock.AddPair('type', 'text');
            LBlock.AddPair('text', AQuestionContext);
            LContent.AddElement(LBlock);
          end;
        end;
      end
      else
        LMsg.AddPair('content', AHistory[I].Content);
      LMessages.AddElement(LMsg);
      if (I = LLastUser) and ACache and not AAsUserText and (AQuestionContext <> '') then
      begin
        LMsg := TJSONObject.Create;
        LMsg.AddPair('role', 'system');
        LMsg.AddPair('content', AQuestionContext);
        LMessages.AddElement(LMsg);
      end;
    end;
    // The API requires a non-empty messages array starting with a user turn;
    // our history always ends with the current user question, but guard anyway.
    if LMessages.Count = 0 then
    begin
      LMsg := TJSONObject.Create;
      LMsg.AddPair('role', 'user');
      if ACache and (AQuestionContext <> '') then
        LMsg.AddPair('content', AQuestionContext + #10#10 + KXChatLastUserMessage(AHistory))
      else
        LMsg.AddPair('content', KXChatLastUserMessage(AHistory));
      LMessages.AddElement(LMsg);
    end;

    // The skills: before the system prompt in the cached prefix, so they are
    // fixed and the same at every request; what they reach is in the context.
    if Length(ATools) > 0 then
    begin
      LTools := TJSONArray.Create;
      LRoot.AddPair('tools', LTools);
      for I := 0 to High(ATools) do
      begin
        LTool := TJSONObject.Create;
        LTool.AddPair('name', ATools[I].Name);
        LTool.AddPair('description', ATools[I].Description);
        if ATools[I].ParametersSchema <> '' then
          LTool.AddPair('input_schema', ParseObjectOrEmpty(ATools[I].ParametersSchema))
        else
          LTool.AddPair('input_schema', TJSONObject.ParseJSONValue('{"type":"object","properties":{}}'));
        // Arguments guaranteed to match the schema: the service decodes them
        // against it.
        if ATools[I].StrictArguments then
          LTool.AddPair('strict', TJSONBool.Create(True));
        LTools.AddElement(LTool);
      end;
      if AForcedTool <> '' then
      begin
        LBlock := TJSONObject.Create;
        LBlock.AddPair('type', 'tool');
        LBlock.AddPair('name', AForcedTool);
        LRoot.AddPair('tool_choice', LBlock);
      end;
    end;

    // The form of the answer, for a model that takes no forced tool.
    if AOutputSchema <> '' then
    begin
      LBlock := TJSONObject.Create;
      LBlock.AddPair('type', 'json_schema');
      LBlock.AddPair('schema', ParseObjectOrEmpty(AOutputSchema));
      LMsg := TJSONObject.Create;
      LMsg.AddPair('format', LBlock);
      LRoot.AddPair('output_config', LMsg);
    end;

    // The rounds of this reply, after the question and its context.
    for I := 0 to High(ARounds) do
    begin
      LMsg := TJSONObject.Create;
      LMsg.AddPair('role', 'assistant');
      LContent := TJSONArray.Create;
      LMsg.AddPair('content', LContent);
      if Trim(ARounds[I].Text) <> '' then
      begin
        LBlock := TJSONObject.Create;
        LBlock.AddPair('type', 'text');
        LBlock.AddPair('text', ARounds[I].Text);
        LContent.AddElement(LBlock);
      end;
      for J := 0 to High(ARounds[I].Calls) do
      begin
        LBlock := TJSONObject.Create;
        LBlock.AddPair('type', 'tool_use');
        LBlock.AddPair('id', ARounds[I].Calls[J].Id);
        LBlock.AddPair('name', ARounds[I].Calls[J].Name);
        LBlock.AddPair('input', ParseObjectOrEmpty(ARounds[I].Calls[J].Arguments));
        LContent.AddElement(LBlock);
      end;
      LMessages.AddElement(LMsg);
      // Every call answered, or the service refuses the request.
      LMsg := TJSONObject.Create;
      LMsg.AddPair('role', 'user');
      LResults := TJSONArray.Create;
      LMsg.AddPair('content', LResults);
      for J := 0 to High(ARounds[I].Calls) do
      begin
        LBlock := TJSONObject.Create;
        LBlock.AddPair('type', 'tool_result');
        LBlock.AddPair('tool_use_id', ARounds[I].Calls[J].Id);
        if J <= High(ARounds[I].Results) then
          LBlock.AddPair('content', ARounds[I].Results[J])
        else
          LBlock.AddPair('content', '');
        LResults.AddElement(LBlock);
      end;
      LMessages.AddElement(LMsg);
    end;
    Result := LRoot.ToJSON;
  finally
    LRoot.Free; // frees the whole tree
  end;
end;

function TKXClaudeProvider.Generate(const AHistory: TArray<TKXChatMessage>;
  const AContext: TKXChatContext; const AOnToken: TKXChatTokenProc;
  const ACancel: IKXChatCancelToken): string;
var
  LCalls: TArray<TKXChatToolCall>;
begin
  Result := DoGenerate(AHistory, AContext, AOnToken, ACancel, False, LCalls);
end;

function TKXClaudeProvider.GenerateWithTools(const AHistory: TArray<TKXChatMessage>;
  const AContext: TKXChatContext; const AOnToken: TKXChatTokenProc;
  const ACancel: IKXChatCancelToken; out ACalls: TArray<TKXChatToolCall>): string;
begin
  Result := DoGenerate(AHistory, AContext, AOnToken, ACancel, True, ACalls);
end;

function TKXClaudeProvider.DoGenerate(const AHistory: TArray<TKXChatMessage>;
  const AContext: TKXChatContext; const AOnToken: TKXChatTokenProc;
  const ACancel: IKXChatCancelToken; const AWithTools: Boolean;
  out ACalls: TArray<TKXChatToolCall>): string;
var
  LTools: TArray<TKXChatToolDef>;
  LRounds: TArray<TKXChatToolRound>;
  LCtx: TKXChatContext;
  LSystem, LQuestionContext, LTerms, LUrl, LForced, LOutput: string;
  LGrounded: TArray<TKXHelpPage>;
  LCache, LAsUserText, LDone: Boolean;
  LStream: TKXAnthropicStream;
  LAttempt: Integer;

  // One request; the caller frees the stream. The response body is streamed
  // into it, which parses the SSE tokens and forwards them via AOnToken.
  function Post(const ABody: string): TKXAnthropicStream;
  var
    LClient: THTTPClient;
    LHeaders: TNetHeaders;
    LResponse: IHTTPResponse;
  begin
    Result := TKXAnthropicStream.Create(AOnToken, ACancel);
    LClient := THTTPClient.Create;
    try
      try
        LClient.ConnectionTimeout := FConfig.ConnectTimeoutMs;
        LClient.ResponseTimeout := FConfig.ResponseTimeoutMs;
        // No redirect is followed: the client would repeat the headers - the key
        // among them - at whatever address the answer names.
        LClient.HandleRedirects := False;
        LHeaders := [
          TNetHeader.Create('x-api-key', FConfig.ApiKey),
          TNetHeader.Create('anthropic-version', FConfig.Version),
          TNetHeader.Create('content-type', 'application/json'),
          TNetHeader.Create('accept', 'text/event-stream')
        ];
        // Sent again when the service is busy (429, 529, 5xx) or the connection
        // fails before anything arrives.
        LResponse := KXChatPostWithRetries(LClient, LUrl, ABody, LHeaders, Result, ACancel, 'claude');
        Result.Finish;
        // A refused request is a plain JSON object, not a stream: it went
        // through the same sink, so it is in Raw. A redirect is an error too:
        // it was not followed.
        if LResponse.StatusCode >= 300 then
          raise EKXClaudeRefused.Create(ExtractApiError(Result.Raw, LResponse.StatusCode,
            LResponse.StatusText, LUrl, FConfig.Model));
        if Result.Error <> '' then
          raise Exception.Create(Result.Error);
      except
        FreeAndNil(Result);
        raise;
      end;
    finally
      LClient.Free;
    end;
  end;

begin
  ACalls := nil;
  // FConfig was read once at construction (see Create); no per-request tree lookups.
  if ConfigurationIssue <> '' then
    raise Exception.Create(ConfigurationIssue);
  if AWithTools then
  begin
    LTools := AContext.Tools;
    LRounds := AContext.Rounds;
  end;
  // Without skills the prompt says nothing of them.
  LCtx := AContext;
  if not AWithTools then
  begin
    LCtx.Tools := nil;
    LCtx.Rounds := nil;
  end;

  // The action the application requires, forced at the first round only: once
  // it was called, the model reads its result and answers.
  LForced := '';
  if AWithTools and (AContext.RequiredAction <> '') and (Length(LRounds) = 0) and
    not KXClaudeRefusesForcedTool(FConfig.Model) then
    LForced := AContext.RequiredAction;
  // An answer in a given form, from a model that takes no forced tool: asked
  // as structured output, with no tool to call, and the prompt says so.
  LOutput := '';
  if AWithTools and (AContext.ResponseSchema <> '') and (LForced = '') then
  begin
    LTools := nil;
    LOutput := AContext.ResponseSchema;
    LCtx.Tools := nil;
    LCtx.RequiredAction := '';
  end;

  // Asked before the prompt is built, because the prompt carries the pages the
  // terms find. It is a request of its own: if it fails, or is not due, the
  // search runs as it did before.
  LTerms := KXChatSearchTerms(Self, AHistory, AContext, ACancel);

  // Two parts: what stays the same for every question of this assistant, and
  // what goes with the question - the time, the screen, the excerpts. Without
  // caching they are one system prompt, as they always were.
  LCache := FConfig.PromptCaching;
  if LCache then
  begin
    LSystem := KXChatBuildStablePrompt(LCtx, FConfig.SystemPrompt);
    LQuestionContext := KXChatBuildQuestionContext(AHistory, LCtx,
      FConfig.GroundingMaxPages, LTerms, LGrounded);
  end
  else
    LSystem := KXChatBuildSystemPrompt(AHistory, LCtx, FConfig.SystemPrompt,
      FConfig.GroundingMaxPages, LTerms, LGrounded);

  LUrl := FConfig.BaseUrl + '/v1/messages';
  LAsUserText := KXClaudeRefusesSystemMessages(FConfig.Model);
  LStream := nil;
  LDone := False;
  LAttempt := 0;
  while not LDone do
  begin
    Inc(LAttempt);
    try
      LStream := Post(BuildRequestBody(AHistory, LSystem, LQuestionContext,
        AContext.Attachments, FConfig.Model, FConfig.MaxTokens, LCache, LAsUserText, LTools,
        LRounds, LForced, LOutput));
      LDone := True;
    except
      // What a model refuses is learned once, then the request goes again
      // without it, for this request and for the process. Only a refused
      // request: one that failed while streaming has already written part of
      // the reply.
      on E: EKXClaudeRefused do
      begin
        if LAttempt > 2 then
          raise;
        // A model that refuses a system message among the turns: the context
        // goes in the turn of the user.
        if LCache and not LAsUserText and IsSystemRoleRefusal(E.Message) then
        begin
          RememberRefusingModel(FConfig.Model);
          TEFLogger.Instance.Log(Format('Help Chat: %s takes no system message among the ' +
            'turns, the context goes with the question as text (%s)', [FConfig.Model, E.Message]),
            TEFLogger.LOG_MEDIUM);
          LAsUserText := True;
        end
        // A model that refuses a forced tool: the context asks for it in words.
        else if (LForced <> '') and IsForcedToolRefusal(E.Message) then
        begin
          RememberForcedToolRefusing(FConfig.Model);
          TEFLogger.Instance.Log(Format('Help Chat: %s takes no forced tool, the required ' +
            'action is asked in words (%s)', [FConfig.Model, E.Message]), TEFLogger.LOG_MEDIUM);
          LForced := '';
          if AContext.ResponseSchema <> '' then
          begin
            LTools := nil;
            LOutput := AContext.ResponseSchema;
          end;
        end
        else
          raise;
      end;
    end;
  end;
  try
    TEFLogger.Instance.Log(Format('Help Chat: claude tokens (%s): input %d, cache read %d, ' +
      'cache written %d, output %d', [FConfig.Model, LStream.InputTokens,
       LStream.CacheReadTokens, LStream.CacheWriteTokens, LStream.OutputTokens]),
      TEFLogger.LOG_DETAILED);
    KXChatReportUsage(LStream.InputTokens, LStream.OutputTokens, LStream.CacheReadTokens,
      LStream.CacheWriteTokens);
    if LStream.StopReason = 'max_tokens' then
      KXChatReportStop(cstCut)
    else if LStream.StopReason = 'refusal' then
      KXChatReportStop(cstRefused);

    Result := LStream.Text;
    // The model asked for skills: what it wrote before is the text of the
    // round, nothing is added to it.
    if AWithTools and (Length(LStream.Calls) > 0) then
    begin
      ACalls := LStream.Calls;
      Exit;
    end;
    // An answer in a given form is data: nothing is added to it.
    if AContext.ResponseSchema <> '' then
      Exit;
    // Cut at the limit of tokens: say so, or the answer just stops.
    if LStream.StopReason = 'max_tokens' then
      Result := KXChatAppendReplyCut(Result);
    // The model was asked to cite; when it names a page without linking it, the
    // line is added here from the pages that were actually injected.
    if Trim(Result) <> '' then
      Result := Result + KXChatSourcesLine(Result, LGrounded);
    if Trim(Result) = '' then
      Result := _('The assistant did not return any content.');
  finally
    LStream.Free;
  end;
end;

initialization
  TKXChatProviderRegistry.RegisterProvider(KX_CHAT_PROVIDER_CLAUDE, TKXClaudeProvider);

  GRefusingLock := TObject.Create;
  GRefusingModels := TStringList.Create;
  // The models known to take no system message among the turns: only the newer
  // ones do (Opus 4.8 and later, Sonnet 5.5, Haiku 5.5, Fable). Knowing them
  // saves the first request of the process, refused; the others are learned
  // from the refusal.
  GRefusingModels.CommaText := 'claude-haiku-4-5,claude-sonnet-4-5,claude-sonnet-4-6,' +
    'claude-sonnet-5,claude-opus-4-1,claude-opus-4-5,claude-opus-4-6,claude-opus-4-7,' +
    'claude-sonnet-4-0,claude-opus-4-0,claude-3-7-sonnet,claude-3-5-haiku';
  // The models known to refuse a forced tool; the others are learned from the
  // refusal.
  GForcedToolRefusing := TStringList.Create;
  GForcedToolRefusing.CommaText := 'claude-opus-5-5,claude-sonnet-5-5,claude-fable-5-1,' +
    'claude-fable-5-2,claude-mythos-5-1,claude-mythos-5-2';

finalization
  if TKXChatProviderRegistry.IsRegistered(KX_CHAT_PROVIDER_CLAUDE) then
    TKXChatProviderRegistry.UnregisterProvider(KX_CHAT_PROVIDER_CLAUDE);
  FreeAndNil(GRefusingModels);
  FreeAndNil(GForcedToolRefusing);
  FreeAndNil(GRefusingLock);

end.
