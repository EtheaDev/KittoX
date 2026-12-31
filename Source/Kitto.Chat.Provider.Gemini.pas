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
///  The Google Gemini provider of the help chat (<c>gemini</c>). It speaks the
///  native Gemini API, <c>streamGenerateContent</c> with <c>alt=sse</c>, and
///  not the OpenAI-compatible endpoint Google also offers: the native one takes
///  PDFs and pictures as inline parts, reports the cached part of the prompt
///  and says why a reply ended.
///  <para>As in the other providers, everything that is not the shape of these
///  bytes is shared (<see cref="Kitto.Chat.Prompt" />,
///  <see cref="Kitto.Chat.Stream" />). The system prompt is the stable part
///  and goes in <c>systemInstruction</c>; the time, the screen and the excerpts
///  go as an extra part of the question, so the next request starts with the
///  same bytes and Gemini's implicit cache reads them again.</para>
/// </summary>
unit Kitto.Chat.Provider.Gemini;

{$I Kitto.Defines.inc}

interface

uses
  EF.Tree
  , EF.YAML.Attributes
  , Kitto.Chat.Attachments
  , Kitto.Chat.Provider
  , Kitto.Chat.Stream
  ;

const
  /// <summary>Default model.</summary>
  KX_GEMINI_DEF_MODEL = 'gemini-3.5-flash-lite';
  /// <summary>Default endpoint, without the version: the path is added by the
  /// provider (<c>/v1beta/models/&lt;model&gt;:streamGenerateContent</c>).</summary>
  KX_GEMINI_DEF_BASEURL = 'https://generativelanguage.googleapis.com';
  /// <summary>Default cap on the length of a reply.</summary>
  KX_GEMINI_DEF_MAXTOKENS = 4096;
  /// <summary>Default number of documentation pages injected in the prompt.</summary>
  KX_GEMINI_DEF_GROUNDING = 3;
  KX_GEMINI_DEF_CONNECTTIMEOUTMS = 10000;
  KX_GEMINI_DEF_RESPONSETIMEOUTMS = 120000;
  /// <summary>Least cap for the line of search terms: the current models think
  /// before they answer, and the thoughts count against maxOutputTokens - with
  /// the few tokens the line needs, nothing would be left for it.</summary>
  KX_GEMINI_MIN_TERMS_TOKENS = 1024;

type
  /// <summary>
  ///  Settings of the <c>gemini</c> provider, read through the profile like
  ///  the other providers.
  /// </summary>
  /// <example>
  ///  HelpChat:
  ///    Provider: gemini
  ///    Gemini:
  ///      ApiKey: %ENV(GEMINI_API_KEY)%
  ///      Model: gemini-3.5-flash-lite
  /// </example>
  [YamlConfigNode('HelpChat/Gemini')]
  TKGeminiProviderConfig = class
  private
    FApiKey: string;
    FModel: string;
    FMaxTokens: Integer;
    FGroundingMaxPages: Integer;
    FSystemPrompt: string;
    FBaseUrl: string;
    FConnectTimeoutMs: Integer;
    FResponseTimeoutMs: Integer;
    FSectionKey: string;
    FSectionBaseUrl: string;
  public
    constructor Create(const AConfig: TEFTree; const AProfile: string = '');

    /// <summary>The model the user chose replaces the section's model,
    /// endpoint and key where it names them (see KXChatResolveApiKey).</summary>
    procedure ApplyModel(const AEntry: TKXChatModelEntry);

    [YamlNode('ApiKey', 'Google AI Studio API key (macro-expanded; falls back to the GEMINI_API_KEY, then GOOGLE_API_KEY environment variable, for the official endpoint only)')]
    property ApiKey: string read FApiKey;

    [YamlNode('Model', KX_GEMINI_DEF_MODEL, 'Gemini model id')]
    property Model: string read FModel;

    [YamlNode('BaseUrl', KX_GEMINI_DEF_BASEURL, 'Endpoint of the Gemini API, without /v1beta')]
    property BaseUrl: string read FBaseUrl;

    [YamlNode('MaxTokens', KX_GEMINI_DEF_MAXTOKENS, 'Cap on the length of a reply (maxOutputTokens; the thoughts of a thinking model count against it)')]
    property MaxTokens: Integer read FMaxTokens;

    [YamlNode('GroundingMaxPages', KX_GEMINI_DEF_GROUNDING, 'Documentation pages injected in the prompt (0 = no grounding)')]
    property GroundingMaxPages: Integer read FGroundingMaxPages;

    [YamlNode('SystemPrompt', 'Replaces the built-in system prompt. Empty: the built-in one', True)]
    property SystemPrompt: string read FSystemPrompt;

    [YamlNode('ConnectTimeoutMs', KX_GEMINI_DEF_CONNECTTIMEOUTMS, 'Connection timeout in milliseconds')]
    property ConnectTimeoutMs: Integer read FConnectTimeoutMs;

    [YamlNode('ResponseTimeoutMs', KX_GEMINI_DEF_RESPONSETIMEOUTMS, 'Response timeout in milliseconds')]
    property ResponseTimeoutMs: Integer read FResponseTimeoutMs;
  end;

  /// <summary>
  ///  Answers through the native Gemini API, streaming the reply as it is
  ///  produced (name <c>gemini</c>).
  /// </summary>
  TKXGeminiProvider = class(TKXChatProviderBase, IKXChatToolProvider)
  private
    FConfig: TKGeminiProviderConfig;
    function EndpointUrl: string;
    function DoGenerate(const AHistory: TArray<TKXChatMessage>;
      const AContext: TKXChatContext; const AOnToken: TKXChatTokenProc;
      const ACancel: IKXChatCancelToken; const AWithTools: Boolean;
      out ACalls: TArray<TKXChatToolCall>): string;
    function PostRequest(const ABody: string; const AStream: TKXChatSSEStream;
      const ACancel: IKXChatCancelToken): Integer;
  public
    constructor Create; override;
    destructor Destroy; override;
    function GetName: string; override;
    function SupportsStreaming: Boolean; override;
    function SupportsDocuments: Boolean; override;
    procedure Configure(const AProfile: string); override;
    procedure ApplyModel(const AEntry: TKXChatModelEntry); override;
    function ConfigurationIssue: string; override;
    function ModelId: string; override;
    function CompleteText(const APrompt: string; const AMaxTokens: Integer;
      const ACancel: IKXChatCancelToken): string; override;
    function Generate(const AHistory: TArray<TKXChatMessage>;
      const AContext: TKXChatContext; const AOnToken: TKXChatTokenProc;
      const ACancel: IKXChatCancelToken): string; override;
    /// <summary>Generate with the skills offered as
    /// <c>functionDeclarations</c> and the rounds replayed: the model content
    /// with the original <c>functionCall</c> parts (their
    /// <c>thoughtSignature</c> included, or a thinking model refuses the
    /// request), then a user content of <c>functionResponse</c> parts.</summary>
    function GenerateWithTools(const AHistory: TArray<TKXChatMessage>;
      const AContext: TKXChatContext; const AOnToken: TKXChatTokenProc;
      const ACancel: IKXChatCancelToken; out ACalls: TArray<TKXChatToolCall>): string;

    /// <summary>
    ///  The JSON body of a <c>streamGenerateContent</c> request.
    ///  <c>ASystem</c> goes in <c>systemInstruction</c> (omitted when empty);
    ///  every user and assistant turn becomes a content with role <c>user</c>
    ///  or <c>model</c>. The last user turn, the question, carries the
    ///  attachments as <c>inlineData</c> parts before its text, and
    ///  <c>AQuestionContext</c> as a further text part after it.
    ///  Static so that tests read the shape without a request.
    /// </summary>
    class function BuildRequestBody(const AHistory: TArray<TKXChatMessage>;
      const ASystem, AQuestionContext: string;
      const AAttachments: TArray<TKXChatAttachment>;
      const AMaxTokens: Integer): string; overload; static;
    /// <summary>The same with the skills and the rounds of this reply.</summary>
    class function BuildRequestBody(const AHistory: TArray<TKXChatMessage>;
      const ASystem, AQuestionContext: string;
      const AAttachments: TArray<TKXChatAttachment>; const AMaxTokens: Integer;
      const ATools: TArray<TKXChatToolDef>; const ARounds: TArray<TKXChatToolRound>): string; overload; static;
    /// <summary>The same, with <c>AForcedTool</c>, when not empty, as the
    /// function the model must call (mode <c>ANY</c> with
    /// <c>allowedFunctionNames</c>).</summary>
    class function BuildRequestBody(const AHistory: TArray<TKXChatMessage>;
      const ASystem, AQuestionContext: string;
      const AAttachments: TArray<TKXChatAttachment>; const AMaxTokens: Integer;
      const ATools: TArray<TKXChatToolDef>; const ARounds: TArray<TKXChatToolRound>;
      const AForcedTool: string): string; overload; static;

    /// <summary>A readable message out of a failed response: the
    /// <c>error.message</c> of the body - an object, or for a failed stream an
    /// array whose first element holds it - else the status with the URL and
    /// the model. Public for the tests.</summary>
    class function ExtractApiError(const ARaw: string; const AStatus: Integer;
      const AStatusText, AUrl, AModel: string): string; static;
  end;

const
  /// <summary>Name under which this provider registers.</summary>
  KX_CHAT_PROVIDER_GEMINI = 'gemini';

implementation

uses
  System.SysUtils
  , System.Classes
  , System.Generics.Collections
  , System.Math
  , System.StrUtils
  , System.JSON
  , System.Net.HttpClient
  , System.Net.URLClient
  , EF.Localization
  , EF.Logger
  , Kitto.Config
  , Kitto.Chat.Prompt
  , Kitto.Chat.DocSearch
  ;

type
  /// <summary>
  ///  The sink of a Gemini stream: lines of <c>data:</c>, each a
  ///  GenerateContentResponse with the text in
  ///  <c>candidates[0].content.parts[*].text</c>. A part marked
  ///  <c>thought</c> is the model reasoning and is never shown.
  /// </summary>
  TKXGeminiStream = class(TKXChatSSEStream)
  strict private
    FFinishReason: string;
    FInputTokens: Integer;
    FCachedTokens: Integer;
    FOutputTokens: Integer;
    FCalls: TArray<TKXChatToolCall>;
    procedure ReadUsage(const AUsage: TJSONValue);
  protected
    procedure ProcessLine(const ALine: string); override;
  public
    /// <summary>The functionCall parts of the reply. Gemini sends each whole,
    /// in one chunk; <c>Extra</c> holds the part as received.</summary>
    property Calls: TArray<TKXChatToolCall> read FCalls;
    /// <summary>finishReason of the candidate: STOP, MAX_TOKENS, SAFETY...
    /// The last non-empty one.</summary>
    property FinishReason: string read FFinishReason;
    property InputTokens: Integer read FInputTokens;
    property CachedTokens: Integer read FCachedTokens;
    property OutputTokens: Integer read FOutputTokens;
  end;

function IntOf(const AObject: TJSONObject; const AName: string): Integer;
var
  LValue: TJSONValue;
begin
  Result := 0;
  LValue := AObject.GetValue(AName);
  if LValue is TJSONNumber then
    Result := TJSONNumber(LValue).AsInt;
end;

{ TKXGeminiStream }

procedure TKXGeminiStream.ReadUsage(const AUsage: TJSONValue);
var
  LUsage: TJSONObject;
begin
  if not (AUsage is TJSONObject) then
    Exit;
  LUsage := TJSONObject(AUsage);
  // Every chunk repeats the running totals: the last one wins.
  FCachedTokens := IntOf(LUsage, 'cachedContentTokenCount');
  FInputTokens := Max(0, IntOf(LUsage, 'promptTokenCount') - FCachedTokens);
  FOutputTokens := IntOf(LUsage, 'candidatesTokenCount') + IntOf(LUsage, 'thoughtsTokenCount');
end;

procedure TKXGeminiStream.ProcessLine(const ALine: string);
var
  LData: string;
  LValue, LReason: TJSONValue;
  LRoot, LCandidate, LContent, LErr, LPart, LCall: TJSONObject;
  LCandidates, LParts: TJSONArray;
  I: Integer;
begin
  if not ALine.StartsWith('data:') then
    Exit;
  LData := Trim(System.Copy(ALine, 6, MaxInt));
  if (LData = '') or (LData = '[DONE]') then
    Exit;
  try
    LValue := TJSONObject.ParseJSONValue(LData);
  except
    LValue := nil; // a malformed fragment is ignored, not fatal to the reply
  end;
  if LValue = nil then
    Exit;
  try
    if not (LValue is TJSONObject) then
      Exit;
    LRoot := TJSONObject(LValue);
    if LRoot.TryGetValue<TJSONObject>('error', LErr) then
    begin
      Fail(LErr.GetValue<string>('message', _('The AI provider returned an error.')));
      Exit;
    end;
    ReadUsage(LRoot.GetValue('usageMetadata'));
    if not LRoot.TryGetValue<TJSONArray>('candidates', LCandidates) then
      Exit;
    if (LCandidates.Count = 0) or not (LCandidates.Items[0] is TJSONObject) then
      Exit;
    LCandidate := TJSONObject(LCandidates.Items[0]);
    LReason := LCandidate.GetValue('finishReason');
    if (LReason is TJSONString) and (TJSONString(LReason).Value <> '') then
      FFinishReason := TJSONString(LReason).Value;
    if not LCandidate.TryGetValue<TJSONObject>('content', LContent) then
      Exit;
    if not LContent.TryGetValue<TJSONArray>('parts', LParts) then
      Exit;
    for I := 0 to LParts.Count - 1 do
    begin
      if not (LParts.Items[I] is TJSONObject) then
        Continue;
      LPart := TJSONObject(LParts.Items[I]);
      // The reasoning of a thinking model: never part of the answer.
      if LPart.GetValue<Boolean>('thought', False) then
        Continue;
      if LPart.TryGetValue<TJSONObject>('functionCall', LCall) then
      begin
        SetLength(FCalls, Length(FCalls) + 1);
        FCalls[High(FCalls)].Id := LCall.GetValue<string>('id', '');
        if FCalls[High(FCalls)].Id = '' then
          FCalls[High(FCalls)].Id := 'call_' + IntToStr(High(FCalls));
        FCalls[High(FCalls)].Name := LCall.GetValue<string>('name', '');
        if LCall.GetValue('args') is TJSONObject then
          FCalls[High(FCalls)].Arguments := LCall.GetValue('args').ToJSON
        else
          FCalls[High(FCalls)].Arguments := '{}';
        // Sent back exactly as it came, signature and all.
        FCalls[High(FCalls)].Extra := LPart.ToJSON;
        Continue;
      end;
      Emit(LPart.GetValue<string>('text', ''));
    end;
  finally
    LValue.Free;
  end;
end;

{ TKGeminiProviderConfig }

constructor TKGeminiProviderConfig.Create(const AConfig: TEFTree;
  const AProfile: string);
const
  PFX = 'Gemini/';
begin
  inherited Create;
  FSectionKey := KXChatSettingResolved(AProfile, PFX + 'ApiKey');
  FModel := KXChatSettingRaw(AProfile, PFX + 'Model', KX_GEMINI_DEF_MODEL);
  FMaxTokens := KXChatSettingInteger(AProfile, PFX + 'MaxTokens', KX_GEMINI_DEF_MAXTOKENS);
  FGroundingMaxPages := KXChatSettingInteger(AProfile, PFX + 'GroundingMaxPages',
    KX_GEMINI_DEF_GROUNDING);
  FSystemPrompt := KXChatSetting(AProfile, PFX + 'SystemPrompt');
  // Expanded, so an address can come from the environment (%NAME%).
  FBaseUrl := KXChatSettingResolved(AProfile, PFX + 'BaseUrl', KX_GEMINI_DEF_BASEURL);
  if FBaseUrl.EndsWith('/') then
    FBaseUrl := FBaseUrl.Substring(0, FBaseUrl.Length - 1);
  FSectionBaseUrl := FBaseUrl;
  FApiKey := KXChatResolveApiKey('', '', FSectionKey, FSectionBaseUrl,
    KX_GEMINI_DEF_BASEURL, ['GEMINI_API_KEY', 'GOOGLE_API_KEY']);
  FConnectTimeoutMs := KXChatSettingInteger(AProfile, PFX + 'ConnectTimeoutMs',
    KX_GEMINI_DEF_CONNECTTIMEOUTMS);
  FResponseTimeoutMs := KXChatSettingInteger(AProfile, PFX + 'ResponseTimeoutMs',
    KX_GEMINI_DEF_RESPONSETIMEOUTMS);
end;

procedure TKGeminiProviderConfig.ApplyModel(const AEntry: TKXChatModelEntry);
begin
  if AEntry.Model <> '' then
    FModel := AEntry.Model;
  if AEntry.BaseUrl <> '' then
    FBaseUrl := AEntry.BaseUrl;
  FApiKey := KXChatResolveApiKey(AEntry.ApiKey, AEntry.BaseUrl, FSectionKey,
    FSectionBaseUrl, KX_GEMINI_DEF_BASEURL, ['GEMINI_API_KEY', 'GOOGLE_API_KEY']);
end;

{ TKXGeminiProvider }

constructor TKXGeminiProvider.Create;
begin
  inherited Create;
  FConfig := TKGeminiProviderConfig.Create(TKConfig.Instance.Config);
end;

destructor TKXGeminiProvider.Destroy;
begin
  FConfig.Free;
  inherited;
end;

procedure TKXGeminiProvider.Configure(const AProfile: string);
begin
  inherited;
  if AProfile <> '' then
  begin
    FreeAndNil(FConfig);
    FConfig := TKGeminiProviderConfig.Create(TKConfig.Instance.Config, AProfile);
  end;
end;

procedure TKXGeminiProvider.ApplyModel(const AEntry: TKXChatModelEntry);
begin
  inherited;
  FConfig.ApplyModel(AEntry);
end;

function TKXGeminiProvider.ConfigurationIssue: string;
begin
  if FConfig.ApiKey = '' then
    Result := _('The Gemini help provider is not configured: set ' +
      'HelpChat/Gemini/ApiKey in Config.yaml (or the GEMINI_API_KEY environment variable).')
  else
    Result := '';
end;

function TKXGeminiProvider.ModelId: string;
begin
  Result := FConfig.Model;
end;

function TKXGeminiProvider.GetName: string;
begin
  Result := KX_CHAT_PROVIDER_GEMINI;
end;

function TKXGeminiProvider.SupportsStreaming: Boolean;
begin
  Result := True;
end;

function TKXGeminiProvider.SupportsDocuments: Boolean;
begin
  Result := True;
end;

function TKXGeminiProvider.EndpointUrl: string;
begin
  // alt=sse is what makes it a stream of events: without it the endpoint
  // answers with one JSON array when the reply is complete.
  Result := FConfig.BaseUrl + '/v1beta/models/' + FConfig.Model +
    ':streamGenerateContent?alt=sse';
end;

class function TKXGeminiProvider.ExtractApiError(const ARaw: string;
  const AStatus: Integer; const AStatusText, AUrl, AModel: string): string;
var
  LValue: TJSONValue;
  LRoot, LErr: TJSONObject;
  LUrl: string;
begin
  Result := '';
  if Trim(ARaw) <> '' then
  begin
    try
      LValue := TJSONObject.ParseJSONValue(ARaw);
    except
      LValue := nil;
    end;
    if Assigned(LValue) then
      try
        LRoot := nil;
        if LValue is TJSONObject then
          LRoot := TJSONObject(LValue)
        // A stream that fails at once answers with an array of one response.
        else if (LValue is TJSONArray) and (TJSONArray(LValue).Count > 0) and
          (TJSONArray(LValue).Items[0] is TJSONObject) then
          LRoot := TJSONObject(TJSONArray(LValue).Items[0]);
        if Assigned(LRoot) and LRoot.TryGetValue<TJSONObject>('error', LErr) then
          Result := LErr.GetValue<string>('message', '');
      finally
        LValue.Free;
      end;
  end;
  if Trim(Result) = '' then
  begin
    // Without the query: it is where alt=sse goes, and nothing else should.
    LUrl := AUrl;
    if Pos('?', LUrl) > 0 then
      LUrl := Copy(LUrl, 1, Pos('?', LUrl) - 1);
    Result := KXChatApiErrorText('Gemini', AStatus, AStatusText, LUrl, AModel);
  end;
end;

class function TKXGeminiProvider.BuildRequestBody(const AHistory: TArray<TKXChatMessage>;
  const ASystem, AQuestionContext: string;
  const AAttachments: TArray<TKXChatAttachment>; const AMaxTokens: Integer): string;
begin
  Result := BuildRequestBody(AHistory, ASystem, AQuestionContext, AAttachments, AMaxTokens,
    nil, nil);
end;

class function TKXGeminiProvider.BuildRequestBody(const AHistory: TArray<TKXChatMessage>;
  const ASystem, AQuestionContext: string;
  const AAttachments: TArray<TKXChatAttachment>; const AMaxTokens: Integer;
  const ATools: TArray<TKXChatToolDef>; const ARounds: TArray<TKXChatToolRound>): string;
begin
  Result := BuildRequestBody(AHistory, ASystem, AQuestionContext, AAttachments, AMaxTokens,
    ATools, ARounds, '');
end;

class function TKXGeminiProvider.BuildRequestBody(const AHistory: TArray<TKXChatMessage>;
  const ASystem, AQuestionContext: string;
  const AAttachments: TArray<TKXChatAttachment>; const AMaxTokens: Integer;
  const ATools: TArray<TKXChatToolDef>; const ARounds: TArray<TKXChatToolRound>;
  const AForcedTool: string): string;

  function TextPart(const AText: string): TJSONObject;
  begin
    Result := TJSONObject.Create;
    Result.AddPair('text', AText);
  end;

  function Content(const ARole: string; const AParts: TJSONArray): TJSONObject;
  begin
    Result := TJSONObject.Create;
    Result.AddPair('role', ARole);
    Result.AddPair('parts', AParts);
  end;

var
  LRoot, LInner, LPart, LConfig, LSchema, LResponse: TJSONObject;
  LContents, LParts, LDecls, LTools: TJSONArray;
  LValue, LProps: TJSONValue;
  I, J, LLastUser: Integer;
  LStrict: Boolean;
begin
  LStrict := False;
  LRoot := TJSONObject.Create;
  try
    if ASystem <> '' then
    begin
      LParts := TJSONArray.Create;
      LParts.AddElement(TextPart(ASystem));
      LInner := TJSONObject.Create;
      LInner.AddPair('parts', LParts);
      LRoot.AddPair('systemInstruction', LInner);
    end;

    LLastUser := -1;
    for I := High(AHistory) downto Low(AHistory) do
      if (AHistory[I].Role = crUser) and (Trim(AHistory[I].Content) <> '') then
      begin
        LLastUser := I;
        Break;
      end;

    LContents := TJSONArray.Create;
    LRoot.AddPair('contents', LContents);
    for I := Low(AHistory) to High(AHistory) do
    begin
      if (AHistory[I].Role = crSystem) or (Trim(AHistory[I].Content) = '') then
        Continue;
      LParts := TJSONArray.Create;
      if I = LLastUser then
      begin
        // The bytes first, the question after them: a PDF and a picture travel
        // inline; a text attachment was decoded on arrival and is in the text.
        for J := Low(AAttachments) to High(AAttachments) do
        begin
          if (AAttachments[J].Kind = cakText) or (Length(AAttachments[J].Data) = 0) then
            Continue;
          LInner := TJSONObject.Create;
          LInner.AddPair('mimeType', AAttachments[J].MediaType);
          LInner.AddPair('data', AAttachments[J].Base64);
          LPart := TJSONObject.Create;
          LPart.AddPair('inlineData', LInner);
          LParts.AddElement(LPart);
        end;
        LParts.AddElement(TextPart(KXChatQuestionWithText(AHistory[I].Content, AAttachments)));
        // The context of this question only: next time the question goes up
        // again without it, and everything before it stays the prefix the
        // implicit cache has seen.
        if AQuestionContext <> '' then
          LParts.AddElement(TextPart(AQuestionContext));
        LContents.AddElement(Content('user', LParts));
      end
      else
      begin
        LParts.AddElement(TextPart(AHistory[I].Content));
        if AHistory[I].Role = crUser then
          LContents.AddElement(Content('user', LParts))
        else
          LContents.AddElement(Content('model', LParts));
      end;
    end;
    if LContents.Count = 0 then
    begin
      LParts := TJSONArray.Create;
      LParts.AddElement(TextPart(KXChatLastUserMessage(AHistory)));
      if AQuestionContext <> '' then
        LParts.AddElement(TextPart(AQuestionContext));
      LContents.AddElement(Content('user', LParts));
    end;

    // The rounds of this reply, after the question.
    for I := 0 to High(ARounds) do
    begin
      LParts := TJSONArray.Create;
      if Trim(ARounds[I].Text) <> '' then
        LParts.AddElement(TextPart(ARounds[I].Text));
      for J := 0 to High(ARounds[I].Calls) do
      begin
        LValue := nil;
        if ARounds[I].Calls[J].Extra <> '' then
          LValue := TJSONObject.ParseJSONValue(ARounds[I].Calls[J].Extra);
        if not (LValue is TJSONObject) then
        begin
          // No part as received (a round built elsewhere): rebuilt from the call.
          LValue.Free;
          LInner := TJSONObject.Create;
          LInner.AddPair('name', ARounds[I].Calls[J].Name);
          LValue := TJSONObject.ParseJSONValue(ARounds[I].Calls[J].Arguments);
          if not (LValue is TJSONObject) then
          begin
            LValue.Free;
            LValue := TJSONObject.Create;
          end;
          LInner.AddPair('args', LValue);
          LValue := TJSONObject.Create;
          TJSONObject(LValue).AddPair('functionCall', LInner);
        end;
        LParts.AddElement(LValue);
      end;
      LContents.AddElement(Content('model', LParts));
      LParts := TJSONArray.Create;
      for J := 0 to High(ARounds[I].Calls) do
      begin
        LResponse := TJSONObject.Create;
        if J <= High(ARounds[I].Results) then
          LResponse.AddPair('result', ARounds[I].Results[J])
        else
          LResponse.AddPair('result', '');
        LInner := TJSONObject.Create;
        // The id only when the service gave one: a made-up one means nothing to it.
        if not ARounds[I].Calls[J].Id.StartsWith('call_') then
          LInner.AddPair('id', ARounds[I].Calls[J].Id);
        LInner.AddPair('name', ARounds[I].Calls[J].Name);
        LInner.AddPair('response', LResponse);
        LPart := TJSONObject.Create;
        LPart.AddPair('functionResponse', LInner);
        LParts.AddElement(LPart);
      end;
      LContents.AddElement(Content('user', LParts));
    end;

    if Length(ATools) > 0 then
    begin
      LDecls := TJSONArray.Create;
      for I := 0 to High(ATools) do
      begin
        LInner := TJSONObject.Create;
        LInner.AddPair('name', ATools[I].Name);
        LInner.AddPair('description', ATools[I].Description);
        // An object schema with no properties is refused: no parameters at all.
        LSchema := nil;
        if ATools[I].ParametersSchema <> '' then
        begin
          LValue := TJSONObject.ParseJSONValue(ATools[I].ParametersSchema);
          if LValue is TJSONObject then
            LSchema := TJSONObject(LValue)
          else
            LValue.Free;
        end;
        if Assigned(LSchema) then
        begin
          LProps := LSchema.GetValue('properties');
          // A strict schema is plain JSON Schema (additionalProperties, anyOf
          // with null), which the OpenAPI subset of "parameters" does not
          // take: it goes in parametersJsonSchema.
          if (LProps is TJSONObject) and (TJSONObject(LProps).Count > 0) and ATools[I].StrictArguments then
            LInner.AddPair('parametersJsonSchema', LSchema)
          else if (LProps is TJSONObject) and (TJSONObject(LProps).Count > 0) then
            LInner.AddPair('parameters', LSchema)
          else
            LSchema.Free;
        end;
        if ATools[I].StrictArguments then
          LStrict := True;
        LDecls.AddElement(LInner);
      end;
      LInner := TJSONObject.Create;
      LInner.AddPair('functionDeclarations', LDecls);
      LTools := TJSONArray.Create;
      LTools.AddElement(LInner);
      LRoot.AddPair('tools', LTools);
      // The function the application requires: ANY, limited to it, which
      // also decodes the call against its schema.
      if AForcedTool <> '' then
      begin
        LInner := TJSONObject.Create;
        LInner.AddPair('mode', 'ANY');
        LInner.AddPair('allowedFunctionNames', TJSONArray.Create(TJSONString.Create(AForcedTool)));
        LSchema := TJSONObject.Create;
        LSchema.AddPair('functionCallingConfig', LInner);
        LRoot.AddPair('toolConfig', LSchema);
      end
      // Calls decoded against their schema: Gemini's mode applies to every
      // function of the request, which costs the others nothing.
      else if LStrict then
      begin
        LInner := TJSONObject.Create;
        LInner.AddPair('mode', 'VALIDATED');
        LSchema := TJSONObject.Create;
        LSchema.AddPair('functionCallingConfig', LInner);
        LRoot.AddPair('toolConfig', LSchema);
      end;
    end;

    LConfig := TJSONObject.Create;
    LConfig.AddPair('maxOutputTokens', TJSONNumber.Create(AMaxTokens));
    LRoot.AddPair('generationConfig', LConfig);
    Result := LRoot.ToJSON;
  finally
    LRoot.Free;
  end;
end;

function TKXGeminiProvider.PostRequest(const ABody: string;
  const AStream: TKXChatSSEStream; const ACancel: IKXChatCancelToken): Integer;
var
  LClient: THTTPClient;
  LResponse: IHTTPResponse;
begin
  LClient := THTTPClient.Create;
  try
    LClient.ConnectionTimeout := FConfig.ConnectTimeoutMs;
    LClient.ResponseTimeout := FConfig.ResponseTimeoutMs;
    // No redirect is followed: the client would repeat the headers - the key
    // among them - at whatever address the answer names.
    LClient.HandleRedirects := False;
    // The key in a header and never as ?key=, which ends up in every log that
    // records a URL. Sent again when the service is busy (429, 5xx) or the
    // connection fails before anything arrives.
    LResponse := KXChatPostWithRetries(LClient, EndpointUrl, ABody, [
      TNetHeader.Create('content-type', 'application/json'),
      TNetHeader.Create('accept', 'text/event-stream'),
      TNetHeader.Create('x-goog-api-key', FConfig.ApiKey)], AStream, ACancel, 'gemini');
    AStream.Finish;
    if LResponse.StatusCode >= 300 then
      raise Exception.Create(ExtractApiError(AStream.Raw, LResponse.StatusCode,
        LResponse.StatusText, EndpointUrl, FConfig.Model));
    if AStream.Error <> '' then
      raise Exception.Create(AStream.Error);
    Result := LResponse.StatusCode;
  finally
    LClient.Free;
  end;
end;

function TKXGeminiProvider.CompleteText(const APrompt: string;
  const AMaxTokens: Integer; const ACancel: IKXChatCancelToken): string;
var
  LHistory: TArray<TKXChatMessage>;
  LStream: TKXGeminiStream;
begin
  Result := '';
  if (Trim(APrompt) = '') or (FConfig.ApiKey = '') then
    Exit;
  if Assigned(ACancel) and ACancel.IsCancelled then
    Exit;
  // Nothing here reaches the user, and nothing here may cost the user the
  // answer: whatever goes wrong leaves the result empty.
  try
    SetLength(LHistory, 1);
    LHistory[0] := Default(TKXChatMessage);
    LHistory[0].Role := crUser;
    LHistory[0].Content := APrompt;
    LStream := TKXGeminiStream.Create(nil, ACancel);
    try
      PostRequest(BuildRequestBody(LHistory, '', '', [],
        Max(AMaxTokens, KX_GEMINI_MIN_TERMS_TOKENS)), LStream, ACancel);
      Result := LStream.Text;
    finally
      LStream.Free;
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

function TKXGeminiProvider.Generate(const AHistory: TArray<TKXChatMessage>;
  const AContext: TKXChatContext; const AOnToken: TKXChatTokenProc;
  const ACancel: IKXChatCancelToken): string;
var
  LCalls: TArray<TKXChatToolCall>;
begin
  Result := DoGenerate(AHistory, AContext, AOnToken, ACancel, False, LCalls);
end;

function TKXGeminiProvider.GenerateWithTools(const AHistory: TArray<TKXChatMessage>;
  const AContext: TKXChatContext; const AOnToken: TKXChatTokenProc;
  const ACancel: IKXChatCancelToken; out ACalls: TArray<TKXChatToolCall>): string;
begin
  Result := DoGenerate(AHistory, AContext, AOnToken, ACancel, True, ACalls);
end;

function TKXGeminiProvider.DoGenerate(const AHistory: TArray<TKXChatMessage>;
  const AContext: TKXChatContext; const AOnToken: TKXChatTokenProc;
  const ACancel: IKXChatCancelToken; const AWithTools: Boolean;
  out ACalls: TArray<TKXChatToolCall>): string;
var
  LSystem, LQuestionContext, LTerms, LForced: string;
  LGrounded: TArray<TKXHelpPage>;
  LStream: TKXGeminiStream;
  LCtx: TKXChatContext;
begin
  ACalls := nil;
  if ConfigurationIssue <> '' then
    raise Exception.Create(ConfigurationIssue);
  // Without skills the prompt says nothing of them.
  LCtx := AContext;
  if not AWithTools then
  begin
    LCtx.Tools := nil;
    LCtx.Rounds := nil;
  end;

  LTerms := KXChatSearchTerms(Self, AHistory, AContext, ACancel);
  LSystem := KXChatBuildStablePrompt(LCtx, FConfig.SystemPrompt);
  LQuestionContext := KXChatBuildQuestionContext(AHistory, LCtx,
    FConfig.GroundingMaxPages, LTerms, LGrounded);

  LStream := TKXGeminiStream.Create(AOnToken, ACancel);
  try
    // The action the application requires, forced at the first round only.
    if (LCtx.RequiredAction <> '') and (Length(LCtx.Tools) > 0) and (Length(LCtx.Rounds) = 0) then
      LForced := LCtx.RequiredAction
    else
      LForced := '';
    PostRequest(BuildRequestBody(AHistory, LSystem, LQuestionContext,
      AContext.Attachments, FConfig.MaxTokens, LCtx.Tools, LCtx.Rounds, LForced), LStream, ACancel);
    // Counted first: a round of tool calls costs as much as an answer.
    TEFLogger.Instance.Log(Format('Help Chat: gemini tokens (%s): input %d, cache read %d, ' +
      'output %d', [FConfig.Model, LStream.InputTokens, LStream.CachedTokens,
       LStream.OutputTokens]), TEFLogger.LOG_DETAILED);
    KXChatReportUsage(LStream.InputTokens, LStream.OutputTokens, LStream.CachedTokens, 0);
    if LStream.FinishReason = 'MAX_TOKENS' then
      KXChatReportStop(cstCut)
    else if MatchText(LStream.FinishReason, ['SAFETY', 'RECITATION', 'BLOCKLIST',
      'PROHIBITED_CONTENT', 'SPII', 'IMAGE_SAFETY']) then
      KXChatReportStop(cstRefused);
    if AWithTools and (Length(LStream.Calls) > 0) then
    begin
      ACalls := LStream.Calls;
      Exit(LStream.Text);
    end;
    Result := LStream.Text;
    // An answer in a given form is data: nothing is added to it.
    if AContext.ResponseSchema <> '' then
      Exit;
    if LStream.FinishReason = 'MAX_TOKENS' then
      Result := KXChatAppendReplyCut(Result);
    if Trim(Result) <> '' then
      Result := Result + KXChatSourcesLine(Result, LGrounded);
    if Trim(Result) = '' then
    begin
      // A reply stopped by the filters of the service arrives empty: say why.
      if (LStream.FinishReason <> '') and (LStream.FinishReason <> 'STOP') then
        Result := Format(_('The assistant did not return any content (%s).'),
          [LStream.FinishReason])
      else
        Result := _('The assistant did not return any content.');
    end;
  finally
    LStream.Free;
  end;
end;

initialization
  TKXChatProviderRegistry.RegisterProvider(KX_CHAT_PROVIDER_GEMINI, TKXGeminiProvider);

finalization
  if TKXChatProviderRegistry.IsRegistered(KX_CHAT_PROVIDER_GEMINI) then
    TKXChatProviderRegistry.UnregisterProvider(KX_CHAT_PROVIDER_GEMINI);

end.
