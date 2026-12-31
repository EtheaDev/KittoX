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
///  The sink a streaming AI provider hands to the HTTP client: a write-only
///  stream that cuts the bytes of a server-sent-events body into lines and
///  gives each line to <see cref="TKXChatSSEStream.ProcessLine" />, which is
///  all a provider has to write - the rest of the machinery is the same
///  whatever the service.
///  <para>This is the point where streaming crosses three layers without
///  anybody opening a channel towards the browser: the tokens are appended to
///  the conversation store as they arrive, and the client sees them growing
///  because it is polling.</para>
/// </summary>
unit Kitto.Chat.Stream;

{$I Kitto.Defines.inc}

interface

uses
  System.Classes
  , System.SysUtils
  , System.Net.URLClient
  , System.Net.HttpClient
  , Kitto.Chat.Provider
  ;

const
  /// <summary>The most a streamed reply may weigh, as bytes on the wire.</summary>
  KX_CHAT_STREAM_MAX_BYTES = 16 * 1024 * 1024;
  /// <summary>The longest a streamed reply may last, in minutes.</summary>
  KX_CHAT_STREAM_MAX_MINUTES = 20;

type
  /// <summary>
  ///  Base of the streaming sinks. A provider derives from it and overrides
  ///  <see cref="ProcessLine" /> with the shape of its own events, calling
  ///  <see cref="Emit" /> for each piece of text and <see cref="Fail" /> for an
  ///  error the service reports mid-stream.
  /// </summary>
  TKXChatSSEStream = class abstract (TStream)
  strict private
    FOnToken: TKXChatTokenProc;
    FCancel: IKXChatCancelToken;
    FPending: TBytes;       // bytes not yet forming a complete line
    FText: TStringBuilder;  // accumulated assistant text (the returned reply)
    FRaw: TStringBuilder;   // full decoded body (for error extraction)
    FError: string;         // set by Fail
    FWritten: Int64;
    FStarted: TDateTime;
    procedure Drain(const AFlushRemainder: Boolean);
    function GetText: string;
    function GetRaw: string;
  protected
    /// <summary>One line of the body, already decoded and without its line
    /// break. Everything a provider has to know about its own stream.</summary>
    procedure ProcessLine(const ALine: string); virtual; abstract;
    /// <summary>A piece of the reply: it is accumulated and handed at once to
    /// whoever is listening, which is what makes it appear in the panel while
    /// it is still being written.</summary>
    procedure Emit(const AToken: string);
    /// <summary>The service said something went wrong while the reply was
    /// being produced. The first one wins, and it is raised at the end.</summary>
    procedure Fail(const AMessage: string);
  public
    constructor Create(const AOnToken: TKXChatTokenProc;
      const ACancel: IKXChatCancelToken);
    destructor Destroy; override;
    function Read(var Buffer; Count: Longint): Longint; override;
    function Write(const Buffer; Count: Longint): Longint; override;
    function Seek(const Offset: Int64; Origin: TSeekOrigin): Int64; override;
    /// <summary>Flushes any trailing partial line (the body may not end in a
    /// newline).</summary>
    procedure Finish;
    /// <summary>Empties what the base received, before the request is sent
    /// again: only when it carried no reply (an error of the service, or
    /// nothing at all).</summary>
    procedure Restart;
    /// <summary>Bytes received so far.</summary>
    property BytesWritten: Int64 read FWritten;
    /// <summary>The reply as it stands.</summary>
    property Text: string read GetText;
    /// <summary>The whole decoded body, for extracting an error out of a
    /// response that was not a stream at all.</summary>
    property Raw: string read GetRaw;
    /// <summary>What the service reported mid-stream, or empty.</summary>
    property Error: string read FError;
  end;

const
  /// <summary>Times a request refused by a busy service is sent again.</summary>
  KX_CHAT_MAX_RETRIES = 3;
  /// <summary>A request that took longer than this is not sent again: the
  /// service probably processed it, and the user has waited enough.</summary>
  KX_CHAT_RETRY_MAX_ELAPSED_MS = 20000;
  /// <summary>The longest wait before sending again; a service asking for
  /// more (retry-after) is not waited for.</summary>
  KX_CHAT_RETRY_MAX_DELAY_MS = 30000;

/// <summary>True for an answer of a service that is busy or failing for the
/// moment (408, 429, 5xx, 529 overloaded included).</summary>
function KXChatIsTransientStatus(const AStatus: Integer): Boolean;

/// <summary>
///  How long to wait before sending a request again, in ms, or -1 not to.
///  AAttempt: the attempt that failed (1 = the first); AStatus: its HTTP
///  status, 0 for a connection that failed before anything arrived;
///  ARetryAfter: the retry-after header, seconds (empty: none); AElapsedMs:
///  how long the attempt took. Waits 1, 2, 4 seconds, or what the service
///  asks.
/// </summary>
function KXChatRetryDelay(const AAttempt, AStatus: Integer; const ARetryAfter: string;
  const AElapsedMs: Int64): Integer;

/// <summary>
///  Posts ABody to AUrl into AStream and returns the response, sending it
///  again (KXChatRetryDelay) when the service is busy or the connection
///  fails before anything arrives. A reply that started is never sent again.
///  Cancelled through ACancel, also while waiting; ALabel names the service in
///  the log.
/// </summary>
function KXChatPostWithRetries(const AClient: THTTPClient; const AUrl, ABody: string;
  const AHeaders: TNetHeaders; const AStream: TKXChatSSEStream;
  const ACancel: IKXChatCancelToken; const ALabel: string): IHTTPResponse;

implementation

uses
  System.DateUtils,
  EF.Localization,
  EF.Logger;

function KXChatIsTransientStatus(const AStatus: Integer): Boolean;
begin
  Result := (AStatus = 408) or (AStatus = 429) or ((AStatus >= 500) and (AStatus <= 599));
end;

function KXChatRetryDelay(const AAttempt, AStatus: Integer; const ARetryAfter: string;
  const AElapsedMs: Int64): Integer;
var
  LSeconds: Integer;
begin
  Result := -1;
  if (AAttempt < 1) or (AAttempt > KX_CHAT_MAX_RETRIES) then
    Exit;
  if AElapsedMs > KX_CHAT_RETRY_MAX_ELAPSED_MS then
    Exit;
  if (AStatus <> 0) and not KXChatIsTransientStatus(AStatus) then
    Exit;
  if TryStrToInt(Trim(ARetryAfter), LSeconds) and (LSeconds >= 0) then
  begin
    if LSeconds * 1000 > KX_CHAT_RETRY_MAX_DELAY_MS then
      Exit;
    Result := LSeconds * 1000;
  end
  else
    Result := 1000 shl (AAttempt - 1);
end;

function KXChatPostWithRetries(const AClient: THTTPClient; const AUrl, ABody: string;
  const AHeaders: TNetHeaders; const AStream: TKXChatSSEStream;
  const ACancel: IKXChatCancelToken; const ALabel: string): IHTTPResponse;
var
  LSource: TStringStream;
  LAttempt, LStatus, LDelay, LWaited: Integer;
  LStart: TDateTime;
  LRetryAfter, LWhy: string;
begin
  LAttempt := 0;
  while True do
  begin
    Inc(LAttempt);
    LStart := Now;
    LRetryAfter := '';
    LStatus := 0;
    LSource := TStringStream.Create(ABody, TEncoding.UTF8);
    try
      try
        Result := AClient.Post(AUrl, LSource, AStream, AHeaders);
        LStatus := Result.StatusCode;
        if KXChatIsTransientStatus(LStatus) then
        begin
          LRetryAfter := Result.HeaderValue['retry-after'];
          LWhy := 'HTTP ' + IntToStr(LStatus);
        end;
      except
        on E: Exception do
        begin
          // The HTTP layer may wrap what the destination stream raised: when
          // the token is the reason, say so plainly, whatever came out of it.
          if Assigned(ACancel) and ACancel.IsCancelled then
            raise EKXChatCancelled.Create('cancelled');
          // A connection that broke after the reply started is not sent
          // again: part of it is already in the panel.
          // Nor is an address that is not one: it would fail the same way.
          if (E is EKXChatCancelled) or (E is ENetURIException) or (AStream.BytesWritten > 0) then
            raise;
          LWhy := E.Message;
          LDelay := KXChatRetryDelay(LAttempt, 0, '', MilliSecondsBetween(Now, LStart));
          if LDelay < 0 then
            raise;
        end;
      end;
    finally
      LSource.Free;
    end;
    if (LStatus <> 0) and not KXChatIsTransientStatus(LStatus) then
      Exit;
    LDelay := KXChatRetryDelay(LAttempt, LStatus, LRetryAfter, MilliSecondsBetween(Now, LStart));
    if LDelay < 0 then
      Exit;
    TEFLogger.Instance.Log(Format('Help Chat: %s busy (%s), sent again in %d ms (attempt %d)',
      [ALabel, LWhy, LDelay, LAttempt + 1]), TEFLogger.LOG_MEDIUM);
    LWaited := 0;
    while LWaited < LDelay do
    begin
      if Assigned(ACancel) and ACancel.IsCancelled then
        raise EKXChatCancelled.Create('cancelled');
      Sleep(50);
      Inc(LWaited, 50);
    end;
    AStream.Restart;
  end;
end;

{ TKXChatSSEStream }

constructor TKXChatSSEStream.Create(const AOnToken: TKXChatTokenProc;
  const ACancel: IKXChatCancelToken);
begin
  inherited Create;
  FOnToken := AOnToken;
  FCancel := ACancel;
  FText := TStringBuilder.Create;
  FRaw := TStringBuilder.Create;
  FStarted := Now;
end;

destructor TKXChatSSEStream.Destroy;
begin
  FText.Free;
  FRaw.Free;
  inherited;
end;

procedure TKXChatSSEStream.Emit(const AToken: string);
begin
  if AToken = '' then
    Exit;
  FText.Append(AToken);
  if Assigned(FOnToken) then
    FOnToken(AToken);
end;

procedure TKXChatSSEStream.Fail(const AMessage: string);
begin
  if FError = '' then
    FError := AMessage;
end;

procedure TKXChatSSEStream.Restart;
begin
  FPending := nil;
  FText.Clear;
  FRaw.Clear;
  FError := '';
  FWritten := 0;
end;

function TKXChatSSEStream.GetText: string;
begin
  Result := FText.ToString;
end;

function TKXChatSSEStream.GetRaw: string;
begin
  Result := FRaw.ToString;
end;

function TKXChatSSEStream.Read(var Buffer; Count: Longint): Longint;
begin
  Result := 0; // write-only sink
end;

function TKXChatSSEStream.Seek(const Offset: Int64; Origin: TSeekOrigin): Int64;
begin
  // THTTPClient treats the response stream as an append sink; report the end.
  Result := FWritten;
end;

function TKXChatSSEStream.Write(const Buffer; Count: Longint): Longint;
var
  LOld: Integer;
begin
  // The one place where the provider has control while the answer is arriving:
  // raising here aborts the HTTP read at once. What was already streamed is in
  // the store, and the runner keeps it.
  if Assigned(FCancel) and FCancel.IsCancelled then
    raise EKXChatCancelled.Create('cancelled');
  // A reply has an end. The timeout of the client is between one piece and
  // the next, so a service that keeps sending - a fault, or an endpoint that
  // is not what the configuration believes - would hold a worker, and fill
  // the memory, for as long as it likes. Far above any real answer.
  if (FWritten > KX_CHAT_STREAM_MAX_BYTES) or
     ((Now - FStarted) * MinsPerDay > KX_CHAT_STREAM_MAX_MINUTES) then
    raise Exception.Create(_('The reply of the service went on for too long and was stopped.'));
  if Count > 0 then
  begin
    LOld := Length(FPending);
    SetLength(FPending, LOld + Count);
    Move(Buffer, FPending[LOld], Count);
    Inc(FWritten, Count);
    Drain(False);
  end;
  Result := Count;
end;

procedure TKXChatSSEStream.Finish;
begin
  Drain(True);
end;

procedure TKXChatSSEStream.Drain(const AFlushRemainder: Boolean);
var
  I, LStart, LLen: Integer;
  LLineBytes: TBytes;
  LRemainder: TBytes;

  procedure EmitLine(const ABytes: TBytes);
  var
    LDecoded: string;
    LTrimmed: TBytes;
    LN: Integer;
  begin
    LN := Length(ABytes);
    // A complete line ends before the #10; strip a trailing #13 (CRLF).
    if (LN > 0) and (ABytes[LN - 1] = 13) then
    begin
      LTrimmed := System.Copy(ABytes, 0, LN - 1);
      LDecoded := TEncoding.UTF8.GetString(LTrimmed);
    end
    else
      LDecoded := TEncoding.UTF8.GetString(ABytes);
    FRaw.Append(LDecoded).Append(#10);
    ProcessLine(LDecoded);
  end;

begin
  LStart := 0;
  I := 0;
  while I < Length(FPending) do
  begin
    if FPending[I] = 10 then // #10 line feed
    begin
      LLineBytes := System.Copy(FPending, LStart, I - LStart);
      EmitLine(LLineBytes);
      LStart := I + 1;
    end;
    Inc(I);
  end;

  LLen := Length(FPending) - LStart;
  if LLen > 0 then
    LRemainder := System.Copy(FPending, LStart, LLen)
  else
    LRemainder := nil;

  if AFlushRemainder and (Length(LRemainder) > 0) then
  begin
    EmitLine(LRemainder);
    LRemainder := nil;
  end;

  FPending := LRemainder;
end;

end.
