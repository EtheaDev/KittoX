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
///  SMS provider <c>Skebby</c> (skebby.it), and the base class of the providers
///  that share its REST API (Aruba SMS, Kitto.SMS.Aruba).
///  <para>The API: <c>GET token</c> with HTTP Basic (the e-mail of the account
///  and its API password) answers <c>USER_KEY;ACCESS_TOKEN</c> as plain text;
///  then <c>POST sms</c> with the headers <c>user_key</c> and
///  <c>Access_token</c> and a JSON body. The access token does not expire, so
///  it is kept per account (base URL and user) and asked again only when the
///  password changes or the service refuses it (401): one login, not one per
///  message.</para>
///  <para>The API has no test mode. With <c>DryRun</c> the provider only asks
///  for a token, which proves the credentials, and sends nothing.</para>
/// </summary>
unit Kitto.SMS.Skebby;

{$I Kitto.Defines.inc}

interface

uses
  System.Generics.Collections,
  System.Net.HttpClient,
  Kitto.SMS;

const
  KX_SMS_PROVIDER_SKEBBY = 'Skebby';
  KX_SKEBBY_DEF_BASEURL = 'https://api.skebby.it/API/v1.0/REST';
  KX_SKEBBY_DEF_MESSAGETYPE = 'GP';

type
  /// <summary>Base class of the providers with the REST API of Skebby.</summary>
  TKXSkebbyCompatibleProvider = class abstract(TKXSMSProvider)
  private
    type
      TToken = record
        Password: string;
        UserKey: string;
        AccessToken: string;
      end;
    class var FTokens: TDictionary<string, TToken>;
    class var FLock: TObject;
    function APIBaseURL: string;
    function TokenKey: string;
    function GetToken(const AClient: THTTPClient; const AForce: Boolean;
      out AUserKey, AAccessToken: string): Boolean;
  protected
    /// <summary>Address of the API when the account gives no BaseURL.</summary>
    function DefaultBaseURL: string; virtual; abstract;
    /// <summary>message_type when the account gives no MessageType.</summary>
    function DefaultMessageType: string; virtual; abstract;
    /// <summary>The name of the service, in the error messages.</summary>
    function ServiceTitle: string; virtual; abstract;
    function DoSend(const ANumber, AMessage: string): TKXSMSResult; override;
  public
    class constructor Create;
    class destructor Destroy;

    /// <summary>Forgets every access token kept (the next message logs in
    /// again). For the tests, and after changing an account.</summary>
    class procedure ClearTokens;

    /// <summary>The JSON body of POST sms: the number with its +, the text
    /// with encoding gsm or ucs2 as TKXSMS.IsGSM7 says, the sender only when
    /// given, and returnCredits to know how many parts were used. Public for
    /// the tests.</summary>
    class function BuildRequestBody(const ANumber, AMessage, ASender,
      AMessageType: string): string;

    /// <summary>Splits the answer of GET token ("USER_KEY;ACCESS_TOKEN").
    /// False if it is not made that way. Public for the tests.</summary>
    class function ParseToken(const ABody: string; out AUserKey, AAccessToken: string): Boolean;

    /// <summary>
    ///  Reads the answer of POST sms. 201 (or 200) with result OK is a message
    ///  accepted; 400 (invalid input: a number, a sender, a message type), 401
    ///  (credentials) and 404 (user unknown) are permanent errors; anything
    ///  else may not be. Public for the tests.
    /// </summary>
    class function ParseResponse(const AStatusCode: Integer; const ABody,
      AServiceTitle: string): TKXSMSResult;
  end;

  /// <summary>Provider <c>Skebby</c>. MessageType: GP (Classic+, the default),
  /// TI (Classic) or SI (Basic, which takes no custom sender).</summary>
  TKXSkebbySMSProvider = class(TKXSkebbyCompatibleProvider)
  protected
    function DefaultBaseURL: string; override;
    function DefaultMessageType: string; override;
    function ServiceTitle: string; override;
  end;

implementation

uses
  System.SysUtils,
  System.Classes,
  System.JSON,
  System.NetConsts,
  System.Net.URLClient,
  EF.Localization;

const
  // How much of an error body goes into the message: it is the provider's
  // explanation, but it must not flood a dialog.
  MAX_ERROR_TEXT = 300;

function ShortText(const AText: string): string;
begin
  Result := Trim(AText);
  if Length(Result) > MAX_ERROR_TEXT then
    Result := Copy(Result, 1, MAX_ERROR_TEXT) + '...';
end;

{ TKXSkebbyCompatibleProvider }

class constructor TKXSkebbyCompatibleProvider.Create;
begin
  FLock := TObject.Create;
  FTokens := TDictionary<string, TToken>.Create;
end;

class destructor TKXSkebbyCompatibleProvider.Destroy;
begin
  FreeAndNil(FTokens);
  FreeAndNil(FLock);
end;

class procedure TKXSkebbyCompatibleProvider.ClearTokens;
begin
  TMonitor.Enter(FLock);
  try
    FTokens.Clear;
  finally
    TMonitor.Exit(FLock);
  end;
end;

function TKXSkebbyCompatibleProvider.APIBaseURL: string;
begin
  Result := Config.BaseURL;
  if Result = '' then
    Result := DefaultBaseURL;
  while Result.EndsWith('/') do
    Result := Result.Substring(0, Result.Length - 1);
end;

function TKXSkebbyCompatibleProvider.TokenKey: string;
begin
  Result := LowerCase(APIBaseURL) + #9 + LowerCase(Config.UserName);
end;

class function TKXSkebbyCompatibleProvider.ParseToken(const ABody: string;
  out AUserKey, AAccessToken: string): Boolean;
var
  LParts: TArray<string>;
begin
  LParts := Trim(ABody).Split([';']);
  Result := (Length(LParts) = 2) and (Trim(LParts[0]) <> '') and (Trim(LParts[1]) <> '');
  if Result then
  begin
    AUserKey := Trim(LParts[0]);
    AAccessToken := Trim(LParts[1]);
  end;
end;

function TKXSkebbyCompatibleProvider.GetToken(const AClient: THTTPClient;
  const AForce: Boolean; out AUserKey, AAccessToken: string): Boolean;
var
  LKey: string;
  LToken: TToken;
  LFound: Boolean;
  LResponse: IHTTPResponse;
  LStatus: Integer;
begin
  LKey := TokenKey;
  if not AForce then
  begin
    TMonitor.Enter(FLock);
    try
      LFound := FTokens.TryGetValue(LKey, LToken) and (LToken.Password = Config.Password);
    finally
      TMonitor.Exit(FLock);
    end;
    if LFound then
    begin
      AUserKey := LToken.UserKey;
      AAccessToken := LToken.AccessToken;
      // Kept: the caller asks a new one if the service refuses it.
      Exit(True);
    end;
  end;

  LResponse := AClient.Get(APIBaseURL + '/token', nil,
    [TNetHeader.Create('Authorization', TKXSMS.BasicAuthorization(Config.UserName, Config.Password))]);
  LStatus := LResponse.StatusCode;
  if LStatus = 401 then
    raise EKXSMSError.Create(Format(_('%s: wrong credentials (UserName, Password).'), [ServiceTitle]),
      LStatus, True);
  if (LStatus < 200) or (LStatus > 299) then
    raise EKXSMSError.Create(Format(_('%s: login refused (HTTP %d): %s'),
      [ServiceTitle, LStatus, ShortText(LResponse.ContentAsString(TEncoding.UTF8))]),
      LStatus, LStatus = 400);
  if not ParseToken(LResponse.ContentAsString(TEncoding.UTF8), AUserKey, AAccessToken) then
    raise EKXSMSError.Create(Format(_('%s: unexpected answer to the login.'), [ServiceTitle]),
      KX_SMS_ERR_TRANSPORT, False);

  LToken.Password := Config.Password;
  LToken.UserKey := AUserKey;
  LToken.AccessToken := AAccessToken;
  TMonitor.Enter(FLock);
  try
    FTokens.AddOrSetValue(LKey, LToken);
  finally
    TMonitor.Exit(FLock);
  end;
  // A new token: no point in asking again if the service refuses it.
  Result := False;
end;

class function TKXSkebbyCompatibleProvider.BuildRequestBody(const ANumber, AMessage,
  ASender, AMessageType: string): string;
var
  LBody: TJSONObject;
  LRecipients: TJSONArray;
begin
  LBody := TJSONObject.Create;
  try
    LBody.AddPair('message_type', AMessageType);
    LBody.AddPair('message', AMessage);
    LRecipients := TJSONArray.Create;
    LRecipients.Add('+' + ANumber);
    LBody.AddPair('recipient', LRecipients);
    // Empty: the sender of the account (and the only choice for the types
    // that take no custom sender).
    if ASender <> '' then
      LBody.AddPair('sender', ASender);
    if TKXSMS.IsGSM7(AMessage) then
      LBody.AddPair('encoding', 'gsm')
    else
      LBody.AddPair('encoding', 'ucs2');
    LBody.AddPair('returnCredits', TJSONBool.Create(True));
    Result := LBody.ToJSON;
  finally
    LBody.Free;
  end;
end;

class function TKXSkebbyCompatibleProvider.ParseResponse(const AStatusCode: Integer;
  const ABody, AServiceTitle: string): TKXSMSResult;
var
  LValue: TJSONValue;
  LObject: TJSONObject;
  LResult: string;
begin
  case AStatusCode of
    200, 201: ;
    400:
      raise EKXSMSError.Create(Format(_('%s: the message was refused: %s'),
        [AServiceTitle, ShortText(ABody)]), AStatusCode, True);
    401:
      raise EKXSMSError.Create(Format(_('%s: wrong credentials (UserName, Password).'), [AServiceTitle]),
        AStatusCode, True);
    404:
      raise EKXSMSError.Create(Format(_('%s: unknown user (UserName).'), [AServiceTitle]),
        AStatusCode, True);
  else
    raise EKXSMSError.Create(Format(_('%s: unexpected answer (HTTP %d).'), [AServiceTitle, AStatusCode]),
      KX_SMS_ERR_TRANSPORT, False);
  end;

  LValue := TJSONObject.ParseJSONValue(ABody);
  try
    if not (LValue is TJSONObject) then
      raise EKXSMSError.Create(Format(_('%s: unexpected answer (HTTP %d).'), [AServiceTitle, AStatusCode]),
        KX_SMS_ERR_TRANSPORT, False);
    LObject := TJSONObject(LValue);
    LResult := '';
    if Assigned(LObject.GetValue('result')) then
      LResult := LObject.GetValue('result').Value;
    if not SameText(LResult, 'OK') then
      raise EKXSMSError.Create(Format(_('%s: the message was not accepted: %s'),
        [AServiceTitle, ShortText(ABody)]), KX_SMS_ERR_TRANSPORT, False);

    Result := Default(TKXSMSResult);
    if Assigned(LObject.GetValue('order_id')) then
      Result.MessageId := LObject.GetValue('order_id').Value;
    // With returnCredits, the credits used: the parts of the message.
    if LObject.GetValue('total_sent') is TJSONNumber then
      Result.Parts := TJSONNumber(LObject.GetValue('total_sent')).AsInt;
    Result.Status := 'OK';
  finally
    LValue.Free;
  end;
end;

function TKXSkebbyCompatibleProvider.DoSend(const ANumber, AMessage: string): TKXSMSResult;
var
  LClient: THTTPClient;
  LBody: TStringStream;
  LResponse: IHTTPResponse;
  LUserKey, LAccessToken: string;
  LCached: Boolean;
  LMessageType: string;

  function Post: IHTTPResponse;
  begin
    LBody.Position := 0;
    Result := LClient.Post(APIBaseURL + '/sms', LBody, nil,
      [TNetHeader.Create('user_key', LUserKey), TNetHeader.Create('Access_token', LAccessToken)]);
  end;

begin
  if (Config.UserName = '') or (Config.Password = '') then
    raise EKXSMSError.Create(Format(_('SMS account %s: %s needs the e-mail and the API password of the account (UserName, Password).'),
      [AccountName, ServiceTitle]), KX_SMS_ERR_LOCAL, True);
  LMessageType := Config.MessageType;
  if LMessageType = '' then
    LMessageType := DefaultMessageType;

  LClient := THTTPClient.Create;
  try
    LClient.ConnectionTimeout := Config.TimeoutMs;
    LClient.ResponseTimeout := Config.TimeoutMs;
    LClient.Accept := 'application/json';
    try
      if Config.DryRun then
      begin
        // No test mode in the API: a new token proves the credentials.
        GetToken(LClient, True, LUserKey, LAccessToken);
        Result := Default(TKXSMSResult);
        Result.Recipient := ANumber;
        Result.Status := 'CREDENTIALS_OK';
        Result.DryRun := True;
        Exit;
      end;

      LCached := GetToken(LClient, False, LUserKey, LAccessToken);
      LClient.ContentType := 'application/json';
      LBody := TStringStream.Create(BuildRequestBody(ANumber, AMessage, Config.Sender, LMessageType),
        TEncoding.UTF8);
      try
        LResponse := Post;
        // A kept token that the service no longer accepts (account
        // reactivated, password changed elsewhere): one new login, one retry.
        if (LResponse.StatusCode = 401) and LCached then
        begin
          GetToken(LClient, True, LUserKey, LAccessToken);
          LResponse := Post;
        end;
      finally
        LBody.Free;
      end;
    except
      on E: ENetException do
        raise EKXSMSError.Create(Format(_('%s: %s'), [ServiceTitle, E.Message]),
          KX_SMS_ERR_TRANSPORT, False);
    end;
    Result := ParseResponse(LResponse.StatusCode, LResponse.ContentAsString(TEncoding.UTF8),
      ServiceTitle);
  finally
    LClient.Free;
  end;
end;

{ TKXSkebbySMSProvider }

function TKXSkebbySMSProvider.DefaultBaseURL: string;
begin
  Result := KX_SKEBBY_DEF_BASEURL;
end;

function TKXSkebbySMSProvider.DefaultMessageType: string;
begin
  Result := KX_SKEBBY_DEF_MESSAGETYPE;
end;

function TKXSkebbySMSProvider.ServiceTitle: string;
begin
  Result := 'Skebby';
end;

initialization
  TKXSMSProviderRegistry.RegisterProvider(KX_SMS_PROVIDER_SKEBBY, TKXSkebbySMSProvider);

finalization
  TKXSMSProviderRegistry.UnregisterProvider(KX_SMS_PROVIDER_SKEBBY);

end.
