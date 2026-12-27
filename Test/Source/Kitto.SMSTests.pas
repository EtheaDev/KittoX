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
///  Sending SMS (Kitto.SMS, Kitto.SMS.SMSAPI): the number in the form the
///  providers want, the request SMSAPI receives and how its answers are read,
///  which errors are worth a new attempt, the registry and the Log provider.
///  <para>The SMSAPI provider is also driven end to end against a local Indy
///  HTTP server that plays SMSAPI: what goes on the wire (path, token,
///  body) is checked there, and nothing leaves the machine.</para>
/// </summary>
unit Kitto.SMSTests;

interface

uses
  DUnitX.TestFramework;

type
  [TestFixture]
  TKXSMSTests = class
  public
    /// <summary>+ and 00 mean international; spaces, dots, dashes go.</summary>
    [Test]
    procedure Normalize_International_KeepsTheNumber;
    /// <summary>A national number gets the default country code in front.</summary>
    [Test]
    procedure Normalize_National_GetsTheCountryCode;
    /// <summary>A national number that starts with the country digits still
    /// gets them: there is no guessing (392... is an Italian mobile).</summary>
    [Test]
    procedure Normalize_DoesNotGuessFromTheFirstDigits;
    /// <summary>No default country code: the number is left as written.</summary>
    [Test]
    procedure Normalize_NoCountryCode_LeavesTheNumber;
    /// <summary>Letters, too few or too many digits: permanent error.</summary>
    [Test]
    procedure Normalize_NotANumber_IsAPermanentError;
    /// <summary>Only the middle of the number is hidden in the log.</summary>
    [Test]
    procedure Mask_HidesTheMiddle;
    /// <summary>UTF-8, percent-encoded; + and &amp; cannot break the form.</summary>
    [Test]
    procedure FormEncode_EncodesUTF8AndSeparators;
    /// <summary>The body carries number, text, sender and test=1 in DryRun.</summary>
    [Test]
    procedure RequestBody_CarriesSenderAndTest;
    /// <summary>No sender and no DryRun: neither from nor test.</summary>
    [Test]
    procedure RequestBody_WithoutSenderAndTest;
    /// <summary>The answer of success gives id, number, parts and points.</summary>
    [Test]
    procedure Parse_Success_ReadsTheMessage;
    /// <summary>Error 13 (number) is permanent, 103 (credit) is not.</summary>
    [Test]
    procedure Parse_Error_IsPermanentOrNot;
    /// <summary>An answer that is not JSON is a temporary transport error.</summary>
    [Test]
    procedure Parse_NotJSON_IsATemporaryTransportError;
    /// <summary>An error on the message of the list is an error too.</summary>
    [Test]
    procedure Parse_ErrorOnTheMessage_Raises;
    /// <summary>Log and SMSAPI are registered; an unknown provider raises.</summary>
    [Test]
    procedure Registry_KnowsTheProviders;
    /// <summary>Log sends nothing and answers with an id and the number.</summary>
    [Test]
    procedure LogProvider_AnswersWithIdAndNumber;
    /// <summary>An empty text is refused before the provider is called.</summary>
    [Test]
    procedure EmptyMessage_IsRefused;
    /// <summary>SMSAPI without a token is refused before any request.</summary>
    [Test]
    procedure SMSAPI_WithoutToken_IsRefused;
    /// <summary>End to end against a local server that plays SMSAPI.</summary>
    [Test]
    procedure SMSAPI_SendsTheRightRequest;
    /// <summary>The error answer of the local server comes back as EKXSMSError.</summary>
    [Test]
    procedure SMSAPI_ErrorAnswer_Raises;
  end;

  /// <summary>
  ///  The other providers: helpers shared by all (GSM-7, Basic header), Twilio,
  ///  Skebby and Aruba SMS, each against the local server: the request on the
  ///  wire, the answers, the errors and what DryRun does without a test mode.
  /// </summary>
  [TestFixture]
  TKXSMSProvidersTests = class
  public
    [Setup]
    procedure Setup;
    /// <summary>Accents, euro and brackets are GSM-7; emoji, Cyrillic and a
    /// capital È are not.</summary>
    [Test]
    procedure IsGSM7_KnowsTheAlphabet;
    /// <summary>The Basic header of RFC 7617, on one line even when long.</summary>
    [Test]
    procedure BasicAuthorization_IsOneLine;
    /// <summary>Twilio: + in front of the number; MG... is a Messaging Service.</summary>
    [Test]
    procedure Twilio_RequestBody_FromOrMessagingService;
    /// <summary>Twilio: sid, number without +, segments as a string, price.</summary>
    [Test]
    procedure Twilio_Parse_Success;
    /// <summary>Twilio: 21211 permanent, 20429 temporary, 401 without code
    /// permanent, a 500 page temporary.</summary>
    [Test]
    procedure Twilio_Parse_Errors;
    /// <summary>Twilio end to end: path with the Account SID, Basic header, body.</summary>
    [Test]
    procedure Twilio_SendsTheRightRequest;
    /// <summary>Twilio with an API Key: the user is the key, the path the account.</summary>
    [Test]
    procedure Twilio_APIKey_UsesAccountIdInThePath;
    /// <summary>Twilio DryRun: reads the account, sends nothing.</summary>
    [Test]
    procedure Twilio_DryRun_ChecksTheCredentialsOnly;
    /// <summary>Twilio without a sender is refused before any request.</summary>
    [Test]
    procedure Twilio_WithoutSender_IsRefused;
    /// <summary>Skebby: the token answer is USER_KEY;ACCESS_TOKEN.</summary>
    [Test]
    procedure Skebby_ParseToken;
    /// <summary>Skebby: JSON body with +number, gsm or ucs2, sender only if given.</summary>
    [Test]
    procedure Skebby_RequestBody;
    /// <summary>Skebby: 201 OK; 400, 401, 404 permanent; 500 temporary.</summary>
    [Test]
    procedure Skebby_Parse;
    /// <summary>Skebby end to end: token with Basic, then sms with the keys;
    /// the second message uses the kept token.</summary>
    [Test]
    procedure Skebby_SendsAndKeepsTheToken;
    /// <summary>Skebby: a kept token refused with 401 is asked again, once.</summary>
    [Test]
    procedure Skebby_RefusedToken_IsAskedAgain;
    /// <summary>Skebby: wrong credentials at the login are a permanent error.</summary>
    [Test]
    procedure Skebby_WrongCredentials_ArePermanent;
    /// <summary>Skebby DryRun: a new token, no message.</summary>
    [Test]
    procedure Skebby_DryRun_ChecksTheCredentialsOnly;
    /// <summary>Aruba SMS: the same API, message type N by default.</summary>
    [Test]
    procedure Aruba_UsesMessageTypeN;
  end;

implementation

uses
  System.SysUtils,
  System.Classes,
  System.SyncObjs,
  System.JSON,
  System.Generics.Collections,
  IdContext,
  IdCustomHTTPServer,
  IdHTTPServer,
  EF.Tree,
  Kitto.SMS,
  Kitto.SMS.SMSAPI,
  Kitto.SMS.Twilio,
  Kitto.SMS.Skebby,
  Kitto.SMS.Aruba;

const
  MOCK_PORT = 47811;
  MOCK_URL = 'http://127.0.0.1:47811';

type
  /// <summary>One request the local server received.</summary>
  TMockRequest = record
    Method: string;
    Path: string;
    Authorization: string;
    UserKey: string;
    AccessToken: string;
    ContentType: string;
    Body: string;
  end;

  TMockAnswer = record
    Status: Integer;
    Body: string;
  end;

  /// <summary>A local server that plays an SMS provider: it answers each path
  /// with the answers given for it, in order (the last one repeats), or with
  /// the default answer, and keeps every request it received.</summary>
  TMockSMSAPIServer = class
  private
    FServer: TIdHTTPServer;
    FLock: TCriticalSection;
    FRequests: TList<TMockRequest>;
    FAnswers: TObjectDictionary<string, TQueue<TMockAnswer>>;
    FStatus: Integer;
    FAnswer: string;
    procedure CommandGet(AContext: TIdContext; ARequestInfo: TIdHTTPRequestInfo;
      AResponseInfo: TIdHTTPResponseInfo);
    procedure ParseAuthentication(AContext: TIdContext; const AAuthType, AAuthData: string;
      var VUsername, VPassword: string; var VHandled: Boolean);
    function GetLast: TMockRequest;
    function GetRequest(const AIndex: Integer): TMockRequest;
    function GetRequestCount: Integer;
  public
    constructor Create(const AStatus: Integer = 404; const AAnswer: string = '');
    destructor Destroy; override;
    /// <summary>Adds an answer for APath, after the ones already given.</summary>
    procedure Answer(const APath: string; const AStatus: Integer; const ABody: string);
    function CountOf(const APath: string): Integer;
    property RequestCount: Integer read GetRequestCount;
    property Requests[const AIndex: Integer]: TMockRequest read GetRequest;
    property Last: TMockRequest read GetLast;
    // The last request, for the tests of a single call.
    function Path: string;
    function Method: string;
    function Authorization: string;
    function ContentType: string;
    function Body: string;
  end;

constructor TMockSMSAPIServer.Create(const AStatus: Integer; const AAnswer: string);
begin
  inherited Create;
  FLock := TCriticalSection.Create;
  FRequests := TList<TMockRequest>.Create;
  FAnswers := TObjectDictionary<string, TQueue<TMockAnswer>>.Create([doOwnsValues]);
  FStatus := AStatus;
  FAnswer := AAnswer;
  FServer := TIdHTTPServer.Create(nil);
  FServer.DefaultPort := MOCK_PORT;
  FServer.Bindings.Clear;
  FServer.Bindings.Add.SetBinding('127.0.0.1', MOCK_PORT);
  FServer.OnCommandGet := CommandGet;
  FServer.OnCommandOther := CommandGet;
  // Indy answers 401 by itself to an Authorization scheme it does not know
  // (Bearer): the header is read in CommandGet instead.
  FServer.OnParseAuthentication := ParseAuthentication;
  FServer.Active := True;
end;

destructor TMockSMSAPIServer.Destroy;
begin
  FServer.Active := False;
  FreeAndNil(FServer);
  FreeAndNil(FAnswers);
  FreeAndNil(FRequests);
  FreeAndNil(FLock);
  inherited;
end;

procedure TMockSMSAPIServer.Answer(const APath: string; const AStatus: Integer;
  const ABody: string);
var
  LQueue: TQueue<TMockAnswer>;
  LAnswer: TMockAnswer;
begin
  if not FAnswers.TryGetValue(APath, LQueue) then
  begin
    LQueue := TQueue<TMockAnswer>.Create;
    FAnswers.Add(APath, LQueue);
  end;
  LAnswer.Status := AStatus;
  LAnswer.Body := ABody;
  LQueue.Enqueue(LAnswer);
end;

procedure TMockSMSAPIServer.CommandGet(AContext: TIdContext;
  ARequestInfo: TIdHTTPRequestInfo; AResponseInfo: TIdHTTPResponseInfo);
var
  LRequest: TMockRequest;
  LQueue: TQueue<TMockAnswer>;
  LAnswer: TMockAnswer;
  LBytes: TBytes;
begin
  LRequest.Path := ARequestInfo.Document;
  LRequest.Method := ARequestInfo.Command;
  LRequest.Authorization := ARequestInfo.RawHeaders.Values['Authorization'];
  LRequest.UserKey := ARequestInfo.RawHeaders.Values['user_key'];
  LRequest.AccessToken := ARequestInfo.RawHeaders.Values['Access_token'];
  LRequest.ContentType := ARequestInfo.ContentType;
  // A form post: the raw body, before Indy decodes it into Params. Anything
  // else (JSON) stays in PostStream.
  LRequest.Body := ARequestInfo.FormParams;
  if (LRequest.Body = '') and Assigned(ARequestInfo.PostStream) then
  begin
    ARequestInfo.PostStream.Position := 0;
    SetLength(LBytes, ARequestInfo.PostStream.Size);
    if Length(LBytes) > 0 then
      ARequestInfo.PostStream.ReadBuffer(LBytes[0], Length(LBytes));
    LRequest.Body := TEncoding.UTF8.GetString(LBytes);
  end;
  FLock.Enter;
  try
    FRequests.Add(LRequest);
    LAnswer.Status := FStatus;
    LAnswer.Body := FAnswer;
    if FAnswers.TryGetValue(LRequest.Path, LQueue) and (LQueue.Count > 0) then
    begin
      if LQueue.Count > 1 then
        LAnswer := LQueue.Dequeue
      else
        LAnswer := LQueue.Peek;
    end;
  finally
    FLock.Leave;
  end;
  AResponseInfo.ResponseNo := LAnswer.Status;
  AResponseInfo.ContentType := 'application/json';
  AResponseInfo.ContentText := LAnswer.Body;
end;

procedure TMockSMSAPIServer.ParseAuthentication(AContext: TIdContext;
  const AAuthType, AAuthData: string; var VUsername, VPassword: string;
  var VHandled: Boolean);
begin
  VHandled := True;
end;

function TMockSMSAPIServer.GetRequestCount: Integer;
begin
  FLock.Enter;
  try
    Result := FRequests.Count;
  finally
    FLock.Leave;
  end;
end;

function TMockSMSAPIServer.GetRequest(const AIndex: Integer): TMockRequest;
begin
  FLock.Enter;
  try
    Result := FRequests[AIndex];
  finally
    FLock.Leave;
  end;
end;

function TMockSMSAPIServer.GetLast: TMockRequest;
begin
  FLock.Enter;
  try
    if FRequests.Count = 0 then
      Result := Default(TMockRequest)
    else
      Result := FRequests.Last;
  finally
    FLock.Leave;
  end;
end;

function TMockSMSAPIServer.CountOf(const APath: string): Integer;
var
  LRequest: TMockRequest;
begin
  Result := 0;
  FLock.Enter;
  try
    for LRequest in FRequests do
      if LRequest.Path = APath then
        Inc(Result);
  finally
    FLock.Leave;
  end;
end;

function TMockSMSAPIServer.Path: string;
begin
  Result := Last.Path;
end;

function TMockSMSAPIServer.Method: string;
begin
  Result := Last.Method;
end;

function TMockSMSAPIServer.Authorization: string;
begin
  Result := Last.Authorization;
end;

function TMockSMSAPIServer.ContentType: string;
begin
  Result := Last.ContentType;
end;

function TMockSMSAPIServer.Body: string;
begin
  Result := Last.Body;
end;

function AccountNode(const AProvider: string): TEFNode;
begin
  Result := TEFNode.Create;
  Result.SetString('Provider', AProvider);
  Result.SetString('DefaultCountryCode', '39');
end;

/// <summary>Sends through a provider made on ANode, and frees it.</summary>
function SendWith(const ANode: TEFNode; const ATo, AMessage: string): TKXSMSResult;
var
  LProvider: TKXSMSProvider;
begin
  LProvider := TKXSMSProviderRegistry.CreateProvider('Test', ANode);
  try
    Result := LProvider.Send(ATo, AMessage);
  finally
    LProvider.Free;
  end;
end;

/// <summary>The EKXSMSError that AProc raises (code, permanent); fails the
/// test if it raises none.</summary>
procedure ExpectSMSError(const AProc: TProc; const ACode: Integer;
  const APermanent: Boolean; const AWhat: string);
var
  LRaised: Boolean;
begin
  LRaised := False;
  try
    AProc;
  except
    on E: EKXSMSError do
    begin
      LRaised := True;
      Assert.AreEqual(ACode, E.ErrorCode, AWhat + ': code (' + E.Message + ')');
      Assert.AreEqual(APermanent, E.IsPermanent, AWhat + ': permanent (' + E.Message + ')');
    end;
  end;
  Assert.IsTrue(LRaised, AWhat + ': no error');
end;

{ TKXSMSTests }

procedure TKXSMSTests.Normalize_International_KeepsTheNumber;
begin
  Assert.AreEqual('393331234567', TKXSMS.NormalizeNumber('+39 333 123 4567', '44'));
  Assert.AreEqual('393331234567', TKXSMS.NormalizeNumber('0039-333.123/4567', '44'));
  Assert.AreEqual('441234567890', TKXSMS.NormalizeNumber(' +44 (1234) 567890 ', ''));
end;

procedure TKXSMSTests.Normalize_National_GetsTheCountryCode;
begin
  Assert.AreEqual('393331234567', TKXSMS.NormalizeNumber('333 1234567', '39'));
  Assert.AreEqual('393331234567', TKXSMS.NormalizeNumber('333 1234567', '+39'));
  Assert.AreEqual('393331234567', TKXSMS.NormalizeNumber('333 1234567', '0039'));
end;

procedure TKXSMSTests.Normalize_DoesNotGuessFromTheFirstDigits;
begin
  Assert.AreEqual('393921234567', TKXSMS.NormalizeNumber('392 1234567', '39'));
end;

procedure TKXSMSTests.Normalize_NoCountryCode_LeavesTheNumber;
begin
  Assert.AreEqual('3331234567', TKXSMS.NormalizeNumber('333-1234567', ''));
end;

procedure TKXSMSTests.Normalize_NotANumber_IsAPermanentError;

  procedure Check(const ANumber: string);
  var
    LRaised: Boolean;
  begin
    LRaised := False;
    try
      TKXSMS.NormalizeNumber(ANumber, '39');
    except
      on E: EKXSMSError do
      begin
        LRaised := True;
        Assert.IsTrue(E.IsPermanent, ANumber + ': not permanent');
        Assert.AreEqual(KX_SMS_ERR_LOCAL, E.ErrorCode, ANumber);
      end;
    end;
    Assert.IsTrue(LRaised, ANumber + ': accepted');
  end;

begin
  Check('');
  Check('abc');
  Check('333 12x4567');
  Check('+123');
  Check('+1234567890123456');
end;

procedure TKXSMSTests.Mask_HidesTheMiddle;
begin
  Assert.AreEqual('393******567', TKXSMS.MaskNumber('393331234567'));
end;

procedure TKXSMSTests.FormEncode_EncodesUTF8AndSeparators;
begin
  Assert.AreEqual('%C3%A8%20ok%2B1%26a%3Db~-._', TKXSMSAPIProvider.FormEncode('è ok+1&a=b~-._'));
  Assert.AreEqual('%E2%82%AC', TKXSMSAPIProvider.FormEncode('€'));
end;

procedure TKXSMSTests.RequestBody_CarriesSenderAndTest;
begin
  Assert.AreEqual('to=393331234567&message=Ciao%20Anna&encoding=utf-8&format=json&from=My%20Club&test=1',
    TKXSMSAPIProvider.BuildRequestBody('393331234567', 'Ciao Anna', 'My Club', True));
end;

procedure TKXSMSTests.RequestBody_WithoutSenderAndTest;
begin
  Assert.AreEqual('to=393331234567&message=Ciao&encoding=utf-8&format=json',
    TKXSMSAPIProvider.BuildRequestBody('393331234567', 'Ciao', '', False));
end;

procedure TKXSMSTests.Parse_Success_ReadsTheMessage;
var
  LResult: TKXSMSResult;
begin
  LResult := TKXSMSAPIProvider.ParseResponse(200,
    '{"count":1,"list":[{"id":"5ABC123","points":0.046,"number":"393331234567",' +
    '"date_sent":1735000000,"submitted_number":"393331234567","status":"QUEUE",' +
    '"error":null,"idx":null,"parts":2}]}', True);
  Assert.AreEqual('5ABC123', LResult.MessageId);
  Assert.AreEqual('393331234567', LResult.Recipient);
  Assert.AreEqual(2, LResult.Parts);
  Assert.AreEqual(Double(0.046), LResult.Cost, 0.0000001);
  Assert.AreEqual('QUEUE', LResult.Status);
  Assert.IsTrue(LResult.DryRun, 'DryRun');
end;

procedure TKXSMSTests.Parse_Error_IsPermanentOrNot;

  procedure Check(const ACode: Integer; const APermanent: Boolean);
  var
    LRaised: Boolean;
  begin
    LRaised := False;
    try
      TKXSMSAPIProvider.ParseResponse(400, Format('{"error":%d,"message":"Something"}', [ACode]), False);
    except
      on E: EKXSMSError do
      begin
        LRaised := True;
        Assert.AreEqual(ACode, E.ErrorCode);
        Assert.AreEqual(APermanent, E.IsPermanent, 'code ' + ACode.ToString);
        Assert.Contains(E.Message, 'Something');
      end;
    end;
    Assert.IsTrue(LRaised, 'code ' + ACode.ToString + ': no error');
  end;

begin
  Check(13, True);
  Check(14, True);
  Check(98, True);
  Check(101, True);
  Check(102, True);
  Check(105, True);
  Check(103, False);
  Check(200, False);
  Check(202, False);
  Check(999, False);
end;

procedure TKXSMSTests.Parse_NotJSON_IsATemporaryTransportError;
var
  LRaised: Boolean;
begin
  LRaised := False;
  try
    TKXSMSAPIProvider.ParseResponse(502, '<html>Bad gateway</html>', False);
  except
    on E: EKXSMSError do
    begin
      LRaised := True;
      Assert.AreEqual(KX_SMS_ERR_TRANSPORT, E.ErrorCode);
      Assert.IsFalse(E.IsPermanent, 'permanent');
    end;
  end;
  Assert.IsTrue(LRaised, 'no error');
end;

procedure TKXSMSTests.Parse_ErrorOnTheMessage_Raises;
begin
  Assert.WillRaise(
    procedure
    begin
      TKXSMSAPIProvider.ParseResponse(200,
        '{"count":1,"list":[{"id":"X","number":"393331234567","error":13}]}', False);
    end, EKXSMSError);
end;

procedure TKXSMSTests.Registry_KnowsTheProviders;
var
  LNode: TEFNode;
begin
  Assert.IsTrue(TKXSMSProviderRegistry.IsRegistered('Log'), 'Log');
  Assert.IsTrue(TKXSMSProviderRegistry.IsRegistered('smsapi'), 'SMSAPI');
  LNode := AccountNode('Nobody');
  try
    Assert.WillRaise(
      procedure
      begin
        TKXSMSProviderRegistry.CreateProvider('Test', LNode).Free;
      end, EKXSMSError);
  finally
    LNode.Free;
  end;
end;

procedure TKXSMSTests.LogProvider_AnswersWithIdAndNumber;
var
  LNode: TEFNode;
  LProvider: TKXSMSProvider;
  LResult: TKXSMSResult;
begin
  LNode := AccountNode('Log');
  try
    LProvider := TKXSMSProviderRegistry.CreateProvider('Test', LNode);
    try
      Assert.IsTrue(LProvider is TKXLogSMSProvider, LProvider.ClassName);
      LResult := LProvider.Send('333 1234567', 'Ciao');
      Assert.AreEqual('393331234567', LResult.Recipient);
      Assert.StartsWith('log-', LResult.MessageId);
    finally
      LProvider.Free;
    end;
  finally
    LNode.Free;
  end;
end;

procedure TKXSMSTests.EmptyMessage_IsRefused;
var
  LNode: TEFNode;
  LProvider: TKXSMSProvider;
begin
  LNode := AccountNode('Log');
  try
    LProvider := TKXSMSProviderRegistry.CreateProvider('Test', LNode);
    try
      Assert.WillRaise(
        procedure
        begin
          LProvider.Send('333 1234567', '   ');
        end, EKXSMSError);
    finally
      LProvider.Free;
    end;
  finally
    LNode.Free;
  end;
end;

procedure TKXSMSTests.SMSAPI_WithoutToken_IsRefused;
var
  LNode: TEFNode;
  LProvider: TKXSMSProvider;
  LRaised: Boolean;
begin
  LNode := AccountNode('SMSAPI');
  try
    // A base URL nobody answers on: if the check failed, the request would fail
    // as a transport error, not as the local one expected here.
    LNode.SetString('BaseURL', 'http://127.0.0.1:1');
    LProvider := TKXSMSProviderRegistry.CreateProvider('Test', LNode);
    try
      LRaised := False;
      try
        LProvider.Send('333 1234567', 'Ciao');
      except
        on E: EKXSMSError do
        begin
          LRaised := True;
          Assert.AreEqual(KX_SMS_ERR_LOCAL, E.ErrorCode);
          Assert.IsTrue(E.IsPermanent, 'permanent');
        end;
      end;
      Assert.IsTrue(LRaised, 'no error');
    finally
      LProvider.Free;
    end;
  finally
    LNode.Free;
  end;
end;

procedure TKXSMSTests.SMSAPI_SendsTheRightRequest;
var
  LServer: TMockSMSAPIServer;
  LNode: TEFNode;
  LProvider: TKXSMSProvider;
  LResult: TKXSMSResult;
begin
  LServer := TMockSMSAPIServer.Create(200,
    '{"count":1,"list":[{"id":"ID42","points":0.046,"number":"393331234567",' +
    '"status":"QUEUE","error":null,"parts":1}]}');
  try
    LNode := AccountNode('SMSAPI');
    try
      LNode.SetString('Token', 'tok-123');
      LNode.SetString('Sender', 'My Club');
      LNode.SetString('DryRun', 'True');
      LNode.SetString('BaseURL', Format('http://127.0.0.1:%d/', [MOCK_PORT]));
      LProvider := TKXSMSProviderRegistry.CreateProvider('Test', LNode);
      try
        LResult := LProvider.Send('+39 333 1234567', 'Ciao è & +');
      finally
        LProvider.Free;
      end;
    finally
      LNode.Free;
    end;
    Assert.AreEqual('ID42', LResult.MessageId);
    Assert.IsTrue(LResult.DryRun, 'DryRun');
    Assert.AreEqual('POST', LServer.Method);
    Assert.AreEqual('/sms.do', LServer.Path);
    Assert.AreEqual('Bearer tok-123', LServer.Authorization);
    Assert.AreEqual('application/x-www-form-urlencoded', LServer.ContentType);
    Assert.AreEqual('to=393331234567&message=Ciao%20%C3%A8%20%26%20%2B&encoding=utf-8' +
      '&format=json&from=My%20Club&test=1', LServer.Body);
  finally
    LServer.Free;
  end;
end;

procedure TKXSMSTests.SMSAPI_ErrorAnswer_Raises;
var
  LServer: TMockSMSAPIServer;
  LNode: TEFNode;
  LProvider: TKXSMSProvider;
  LRaised: Boolean;
begin
  LServer := TMockSMSAPIServer.Create(401, '{"error":101,"message":"Authorization failed"}');
  try
    LNode := AccountNode('SMSAPI');
    try
      LNode.SetString('Token', 'wrong');
      LNode.SetString('BaseURL', Format('http://127.0.0.1:%d', [MOCK_PORT]));
      LProvider := TKXSMSProviderRegistry.CreateProvider('Test', LNode);
      try
        LRaised := False;
        try
          LProvider.Send('3331234567', 'Ciao');
        except
          on E: EKXSMSError do
          begin
            LRaised := True;
            Assert.AreEqual(101, E.ErrorCode);
            Assert.IsTrue(E.IsPermanent, 'permanent');
          end;
        end;
        Assert.IsTrue(LRaised, 'no error');
      finally
        LProvider.Free;
      end;
    finally
      LNode.Free;
    end;
  finally
    LServer.Free;
  end;
end;

{ TKXSMSProvidersTests }

procedure TKXSMSProvidersTests.Setup;
begin
  TKXSkebbyCompatibleProvider.ClearTokens;
end;

procedure TKXSMSProvidersTests.IsGSM7_KnowsTheAlphabet;
begin
  Assert.IsTrue(TKXSMS.IsGSM7('Ciao, è già ora: 10€ {ok} [x] ~ | \ ^ @'), 'GSM');
  Assert.IsTrue(TKXSMS.IsGSM7(''), 'empty');
  Assert.IsFalse(TKXSMS.IsGSM7('Ciao 😀'), 'emoji');
  Assert.IsFalse(TKXSMS.IsGSM7('Привет'), 'Cyrillic');
  Assert.IsFalse(TKXSMS.IsGSM7('È ora'), 'capital E grave');
end;

procedure TKXSMSProvidersTests.BasicAuthorization_IsOneLine;
var
  LValue: string;
begin
  Assert.AreEqual('Basic QWxhZGRpbjpvcGVuIHNlc2FtZQ==', TKXSMS.BasicAuthorization('Aladdin', 'open sesame'));
  LValue := TKXSMS.BasicAuthorization(StringOfChar('u', 60), StringOfChar('p', 60));
  Assert.AreEqual(0, Pos(#10, LValue), 'line break');
  Assert.AreEqual(0, Pos(#13, LValue), 'carriage return');
end;

procedure TKXSMSProvidersTests.Twilio_RequestBody_FromOrMessagingService;
begin
  Assert.AreEqual('To=%2B393331234567&From=%2B15005550006&Body=Ciao%20%C3%A8',
    TKXTwilioSMSProvider.BuildRequestBody('393331234567', 'Ciao è', '+15005550006'));
  Assert.AreEqual('To=%2B393331234567&MessagingServiceSid=MG0123&Body=Ciao',
    TKXTwilioSMSProvider.BuildRequestBody('393331234567', 'Ciao', 'MG0123'));
end;

procedure TKXSMSProvidersTests.Twilio_Parse_Success;
var
  LResult: TKXSMSResult;
begin
  LResult := TKXTwilioSMSProvider.ParseResponse(201,
    '{"sid":"SM0123456789abcdef0123456789abcdef","status":"queued","to":"+393331234567",' +
    '"num_segments":"2","price":"-0.07500","price_unit":"USD","error_code":null,"error_message":null}');
  Assert.AreEqual('SM0123456789abcdef0123456789abcdef', LResult.MessageId);
  Assert.AreEqual('393331234567', LResult.Recipient);
  Assert.AreEqual(2, LResult.Parts);
  Assert.AreEqual(Double(0.075), LResult.Cost, 0.0000001);
  Assert.AreEqual('queued', LResult.Status);
end;

procedure TKXSMSProvidersTests.Twilio_Parse_Errors;
begin
  ExpectSMSError(procedure begin TKXTwilioSMSProvider.ParseResponse(400,
    '{"code":21211,"message":"Invalid ''To'' Phone Number","status":400}') end, 21211, True, '21211');
  ExpectSMSError(procedure begin TKXTwilioSMSProvider.ParseResponse(429,
    '{"code":20429,"message":"Too many requests","status":429}') end, 20429, False, '20429');
  ExpectSMSError(procedure begin TKXTwilioSMSProvider.ParseResponse(401,
    '{"message":"Authenticate","status":401}') end, KX_SMS_ERR_TRANSPORT, True, '401');
  ExpectSMSError(procedure begin TKXTwilioSMSProvider.ParseResponse(500,
    '<html>Error</html>') end, KX_SMS_ERR_TRANSPORT, False, '500');
  ExpectSMSError(procedure begin TKXTwilioSMSProvider.ParseResponse(201,
    '{"sid":"SMx","status":"failed","error_code":21610,"error_message":"Unsubscribed"}') end,
    21610, True, 'error_code');
end;

procedure TKXSMSProvidersTests.Twilio_SendsTheRightRequest;
var
  LServer: TMockSMSAPIServer;
  LNode: TEFNode;
  LResult: TKXSMSResult;
begin
  LServer := TMockSMSAPIServer.Create;
  try
    LServer.Answer('/2010-04-01/Accounts/AC123/Messages.json', 201,
      '{"sid":"SM42","status":"queued","to":"+393331234567","num_segments":"1","price":null,"error_code":null}');
    LNode := AccountNode('Twilio');
    try
      LNode.SetString('UserName', 'AC123');
      LNode.SetString('Password', 'secret');
      LNode.SetString('Sender', '+15005550006');
      LNode.SetString('BaseURL', MOCK_URL + '/');
      LResult := SendWith(LNode, '333 1234567', 'Ciao & +');
    finally
      LNode.Free;
    end;
    Assert.AreEqual('SM42', LResult.MessageId);
    Assert.AreEqual(1, LServer.RequestCount);
    Assert.AreEqual('POST', LServer.Method);
    Assert.AreEqual('/2010-04-01/Accounts/AC123/Messages.json', LServer.Path);
    Assert.AreEqual(TKXSMS.BasicAuthorization('AC123', 'secret'), LServer.Authorization);
    Assert.AreEqual('application/x-www-form-urlencoded', LServer.ContentType);
    Assert.AreEqual('To=%2B393331234567&From=%2B15005550006&Body=Ciao%20%26%20%2B', LServer.Body);
  finally
    LServer.Free;
  end;
end;

procedure TKXSMSProvidersTests.Twilio_APIKey_UsesAccountIdInThePath;
var
  LServer: TMockSMSAPIServer;
  LNode: TEFNode;
begin
  LServer := TMockSMSAPIServer.Create;
  try
    LServer.Answer('/2010-04-01/Accounts/AC999/Messages.json', 201,
      '{"sid":"SM1","status":"queued","num_segments":"1"}');
    LNode := AccountNode('Twilio');
    try
      LNode.SetString('UserName', 'SK555');
      LNode.SetString('Password', 'keysecret');
      LNode.SetString('AccountId', 'AC999');
      LNode.SetString('Sender', 'MG777');
      LNode.SetString('BaseURL', MOCK_URL);
      SendWith(LNode, '3331234567', 'Ciao');
    finally
      LNode.Free;
    end;
    Assert.AreEqual('/2010-04-01/Accounts/AC999/Messages.json', LServer.Path);
    Assert.AreEqual(TKXSMS.BasicAuthorization('SK555', 'keysecret'), LServer.Authorization);
    Assert.Contains(LServer.Body, 'MessagingServiceSid=MG777');
  finally
    LServer.Free;
  end;
end;

procedure TKXSMSProvidersTests.Twilio_DryRun_ChecksTheCredentialsOnly;
var
  LServer: TMockSMSAPIServer;
  LNode: TEFNode;
  LResult: TKXSMSResult;
begin
  LServer := TMockSMSAPIServer.Create;
  try
    LServer.Answer('/2010-04-01/Accounts/AC123.json', 200, '{"sid":"AC123","status":"active"}');
    LNode := AccountNode('Twilio');
    try
      LNode.SetString('UserName', 'AC123');
      LNode.SetString('Password', 'secret');
      LNode.SetString('DryRun', 'True');
      LNode.SetString('BaseURL', MOCK_URL);
      LResult := SendWith(LNode, '3331234567', 'Ciao');
    finally
      LNode.Free;
    end;
    Assert.IsTrue(LResult.DryRun, 'DryRun');
    Assert.AreEqual('CREDENTIALS_OK', LResult.Status);
    Assert.AreEqual(1, LServer.RequestCount);
    Assert.AreEqual('GET', LServer.Method);
    Assert.AreEqual(0, LServer.CountOf('/2010-04-01/Accounts/AC123/Messages.json'), 'sent');
  finally
    LServer.Free;
  end;
end;

procedure TKXSMSProvidersTests.Twilio_WithoutSender_IsRefused;
var
  LNode: TEFNode;
begin
  LNode := AccountNode('Twilio');
  try
    LNode.SetString('UserName', 'AC123');
    LNode.SetString('Password', 'secret');
    LNode.SetString('BaseURL', 'http://127.0.0.1:1');
    ExpectSMSError(procedure begin SendWith(LNode, '3331234567', 'Ciao') end,
      KX_SMS_ERR_LOCAL, True, 'no sender');
  finally
    LNode.Free;
  end;
end;

procedure TKXSMSProvidersTests.Skebby_ParseToken;
var
  LUserKey, LToken: string;
begin
  Assert.IsTrue(TKXSkebbyCompatibleProvider.ParseToken('UK123;AT456'#13#10, LUserKey, LToken), 'good');
  Assert.AreEqual('UK123', LUserKey);
  Assert.AreEqual('AT456', LToken);
  Assert.IsFalse(TKXSkebbyCompatibleProvider.ParseToken('<html>error</html>', LUserKey, LToken), 'html');
  Assert.IsFalse(TKXSkebbyCompatibleProvider.ParseToken('UK123;', LUserKey, LToken), 'half');
end;

procedure TKXSMSProvidersTests.Skebby_RequestBody;
var
  LValue: TJSONValue;
  LObject: TJSONObject;
begin
  LValue := TJSONObject.ParseJSONValue(
    TKXSkebbyCompatibleProvider.BuildRequestBody('393331234567', 'Ciao è', 'MyClub', 'GP'));
  try
    Assert.IsTrue(LValue is TJSONObject, 'JSON');
    LObject := TJSONObject(LValue);
    Assert.AreEqual('GP', LObject.GetValue('message_type').Value);
    Assert.AreEqual('Ciao è', LObject.GetValue('message').Value);
    Assert.AreEqual('+393331234567', TJSONArray(LObject.GetValue('recipient')).Items[0].Value);
    Assert.AreEqual('MyClub', LObject.GetValue('sender').Value);
    Assert.AreEqual('gsm', LObject.GetValue('encoding').Value);
    Assert.AreEqual('true', LObject.GetValue('returnCredits').ToJSON);
  finally
    LValue.Free;
  end;
  LValue := TJSONObject.ParseJSONValue(
    TKXSkebbyCompatibleProvider.BuildRequestBody('393331234567', 'Ciao 😀', '', 'SI'));
  try
    LObject := TJSONObject(LValue);
    Assert.AreEqual('ucs2', LObject.GetValue('encoding').Value);
    Assert.IsNull(LObject.GetValue('sender'), 'sender');
    Assert.AreEqual('Ciao 😀', LObject.GetValue('message').Value);
  finally
    LValue.Free;
  end;
end;

procedure TKXSMSProvidersTests.Skebby_Parse;
var
  LResult: TKXSMSResult;
begin
  LResult := TKXSkebbyCompatibleProvider.ParseResponse(201,
    '{"result":"OK","order_id":"ORD1","total_sent":2}', 'Skebby');
  Assert.AreEqual('ORD1', LResult.MessageId);
  Assert.AreEqual(2, LResult.Parts);
  ExpectSMSError(procedure begin TKXSkebbyCompatibleProvider.ParseResponse(400, 'Invalid recipient', 'Skebby') end,
    400, True, '400');
  ExpectSMSError(procedure begin TKXSkebbyCompatibleProvider.ParseResponse(401, '', 'Skebby') end,
    401, True, '401');
  ExpectSMSError(procedure begin TKXSkebbyCompatibleProvider.ParseResponse(404, '', 'Skebby') end,
    404, True, '404');
  ExpectSMSError(procedure begin TKXSkebbyCompatibleProvider.ParseResponse(500, '', 'Skebby') end,
    KX_SMS_ERR_TRANSPORT, False, '500');
  ExpectSMSError(procedure begin TKXSkebbyCompatibleProvider.ParseResponse(201, '{"result":"KO"}', 'Skebby') end,
    KX_SMS_ERR_TRANSPORT, False, 'KO');
end;

function SkebbyNode(const AProvider: string): TEFNode;
begin
  Result := AccountNode(AProvider);
  Result.SetString('UserName', 'me@example.com');
  Result.SetString('Password', 'apipass');
  Result.SetString('BaseURL', MOCK_URL + '/API/v1.0/REST/');
end;

procedure TKXSMSProvidersTests.Skebby_SendsAndKeepsTheToken;
var
  LServer: TMockSMSAPIServer;
  LNode: TEFNode;
  LResult: TKXSMSResult;
  LRequest: TMockRequest;
  LValue: TJSONValue;
begin
  LServer := TMockSMSAPIServer.Create;
  try
    LServer.Answer('/API/v1.0/REST/token', 200, 'UK1;AT1');
    LServer.Answer('/API/v1.0/REST/sms', 201, '{"result":"OK","order_id":"O1","total_sent":1}');
    LNode := SkebbyNode('Skebby');
    try
      LNode.SetString('Sender', 'MyClub');
      LResult := SendWith(LNode, '333 1234567', 'Ciao');
      SendWith(LNode, '333 7654321', 'Ciao di nuovo');
    finally
      LNode.Free;
    end;
    Assert.AreEqual('O1', LResult.MessageId);
    Assert.AreEqual(1, LServer.CountOf('/API/v1.0/REST/token'), 'logins');
    Assert.AreEqual(2, LServer.CountOf('/API/v1.0/REST/sms'), 'messages');
    LRequest := LServer.Requests[0];
    Assert.AreEqual('GET', LRequest.Method);
    Assert.AreEqual(TKXSMS.BasicAuthorization('me@example.com', 'apipass'), LRequest.Authorization);
    LRequest := LServer.Requests[1];
    Assert.AreEqual('POST', LRequest.Method);
    Assert.AreEqual('UK1', LRequest.UserKey);
    Assert.AreEqual('AT1', LRequest.AccessToken);
    Assert.AreEqual('application/json', LRequest.ContentType);
    LValue := TJSONObject.ParseJSONValue(LRequest.Body);
    try
      Assert.IsTrue(LValue is TJSONObject, 'JSON body: ' + LRequest.Body);
      Assert.AreEqual('GP', TJSONObject(LValue).GetValue('message_type').Value);
      Assert.AreEqual('MyClub', TJSONObject(LValue).GetValue('sender').Value);
      Assert.AreEqual('+393331234567',
        TJSONArray(TJSONObject(LValue).GetValue('recipient')).Items[0].Value);
    finally
      LValue.Free;
    end;
  finally
    LServer.Free;
  end;
end;

procedure TKXSMSProvidersTests.Skebby_RefusedToken_IsAskedAgain;
var
  LServer: TMockSMSAPIServer;
  LNode: TEFNode;
  LResult: TKXSMSResult;
begin
  LServer := TMockSMSAPIServer.Create;
  try
    LServer.Answer('/API/v1.0/REST/token', 200, 'UK1;AT1');
    LServer.Answer('/API/v1.0/REST/token', 200, 'UK1;AT2');
    // First message fine; then the kept token is refused once.
    LServer.Answer('/API/v1.0/REST/sms', 201, '{"result":"OK","order_id":"O1","total_sent":1}');
    LServer.Answer('/API/v1.0/REST/sms', 401, '');
    LServer.Answer('/API/v1.0/REST/sms', 201, '{"result":"OK","order_id":"O2","total_sent":1}');
    LNode := SkebbyNode('Skebby');
    try
      SendWith(LNode, '3331234567', 'Uno');
      LResult := SendWith(LNode, '3331234567', 'Due');
    finally
      LNode.Free;
    end;
    Assert.AreEqual('O2', LResult.MessageId);
    Assert.AreEqual(2, LServer.CountOf('/API/v1.0/REST/token'), 'logins');
    Assert.AreEqual('AT2', LServer.Last.AccessToken);
  finally
    LServer.Free;
  end;
end;

procedure TKXSMSProvidersTests.Skebby_WrongCredentials_ArePermanent;
var
  LServer: TMockSMSAPIServer;
  LNode: TEFNode;
begin
  LServer := TMockSMSAPIServer.Create;
  try
    LServer.Answer('/API/v1.0/REST/token', 401, '');
    LNode := SkebbyNode('Skebby');
    try
      ExpectSMSError(procedure begin SendWith(LNode, '3331234567', 'Ciao') end, 401, True, 'login');
    finally
      LNode.Free;
    end;
    Assert.AreEqual(0, LServer.CountOf('/API/v1.0/REST/sms'), 'sent');
  finally
    LServer.Free;
  end;
end;

procedure TKXSMSProvidersTests.Skebby_DryRun_ChecksTheCredentialsOnly;
var
  LServer: TMockSMSAPIServer;
  LNode: TEFNode;
  LResult: TKXSMSResult;
begin
  LServer := TMockSMSAPIServer.Create;
  try
    LServer.Answer('/API/v1.0/REST/token', 200, 'UK1;AT1');
    LNode := SkebbyNode('Skebby');
    try
      LNode.SetString('DryRun', 'True');
      LResult := SendWith(LNode, '3331234567', 'Ciao');
    finally
      LNode.Free;
    end;
    Assert.IsTrue(LResult.DryRun, 'DryRun');
    Assert.AreEqual('CREDENTIALS_OK', LResult.Status);
    Assert.AreEqual(1, LServer.CountOf('/API/v1.0/REST/token'), 'login');
    Assert.AreEqual(0, LServer.CountOf('/API/v1.0/REST/sms'), 'sent');
  finally
    LServer.Free;
  end;
end;

procedure TKXSMSProvidersTests.Aruba_UsesMessageTypeN;
var
  LServer: TMockSMSAPIServer;
  LNode: TEFNode;
  LValue: TJSONValue;
begin
  Assert.IsTrue(TKXSMSProviderRegistry.IsRegistered('ArubaSMS'), 'ArubaSMS');
  Assert.IsTrue(TKXSMSProviderRegistry.IsRegistered('skebby'), 'Skebby');
  Assert.IsTrue(TKXSMSProviderRegistry.IsRegistered('TWILIO'), 'Twilio');
  LServer := TMockSMSAPIServer.Create;
  try
    LServer.Answer('/API/v1.0/REST/token', 200, 'UK9;AT9');
    LServer.Answer('/API/v1.0/REST/sms', 201, '{"result":"OK","order_id":"A1","total_sent":1}');
    LNode := SkebbyNode('ArubaSMS');
    try
      SendWith(LNode, '3331234567', 'Ciao');
    finally
      LNode.Free;
    end;
    LValue := TJSONObject.ParseJSONValue(LServer.Last.Body);
    try
      Assert.AreEqual('N', TJSONObject(LValue).GetValue('message_type').Value);
    finally
      LValue.Free;
    end;
  finally
    LServer.Free;
  end;
end;

initialization
  TDUnitX.RegisterTestFixture(TKXSMSTests);
  TDUnitX.RegisterTestFixture(TKXSMSProvidersTests);

end.
