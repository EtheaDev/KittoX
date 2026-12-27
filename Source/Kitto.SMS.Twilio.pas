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
///  SMS provider <c>Twilio</c>: one POST to
///  <c>/2010-04-01/Accounts/{AccountSid}/Messages.json</c> per message, with HTTP
///  Basic authentication (Account SID and Auth Token, or API Key SID and secret).
///  <para><c>Sender</c> is a Twilio number of the account (E.164, +1...) or a
///  Messaging Service SID (MG...), sent as From or as MessagingServiceSid.</para>
///  <para>Twilio has no flag that processes a message without sending it: its
///  test credentials do that (they send nothing and charge nothing, and the
///  magic numbers +15005550006 and others produce success and errors). With
///  <c>DryRun</c> this provider only checks the credentials, reading the
///  account, and sends nothing; test credentials cannot read the account, so
///  use them with DryRun off.</para>
/// </summary>
unit Kitto.SMS.Twilio;

{$I Kitto.Defines.inc}

interface

uses
  Kitto.SMS;

const
  KX_SMS_PROVIDER_TWILIO = 'Twilio';
  KX_TWILIO_DEF_BASEURL = 'https://api.twilio.com';

type
  TKXTwilioSMSProvider = class(TKXSMSProvider)
  private
    function AccountSid: string;
    function APIBaseURL: string;
  protected
    function DoSend(const ANumber, AMessage: string): TKXSMSResult; override;
  public
    /// <summary>The form body of the request. ASender starting with MG is a
    /// Messaging Service. Public for the tests.</summary>
    class function BuildRequestBody(const ANumber, AMessage, ASender: string): string;

    /// <summary>Reads the answer of Messages.json; raises EKXSMSError on an
    /// error answer. Public for the tests.</summary>
    class function ParseResponse(const AStatusCode: Integer; const ABody: string): TKXSMSResult;

    /// <summary>
    ///  Whether a Twilio error code will come back on a new attempt: wrong
    ///  credentials or permissions (20003), unknown account (20404), invalid
    ///  numbers (21211, 21212, 21614), a sender that is not the account's
    ///  (21606, 21659), a region not enabled (21408), an unverified number on a
    ///  trial account (21608), an unsubscribed recipient (21610) or a pair of
    ///  numbers that cannot work together (21612) do; too many requests (20429),
    ///  a full queue (21611) and any other code may not.
    /// </summary>
    class function IsPermanentError(const ACode: Integer): Boolean;
  end;

implementation

uses
  System.SysUtils,
  System.Classes,
  System.Generics.Collections,
  System.JSON,
  System.NetConsts,
  System.Net.HttpClient,
  System.Net.URLClient,
  EF.Localization;

function JSONString(const AObject: TJSONObject; const AName: string): string;
var
  LValue: TJSONValue;
begin
  LValue := AObject.GetValue(AName);
  if Assigned(LValue) and not (LValue is TJSONNull) then
    Result := LValue.Value
  else
    Result := '';
end;

function JSONInteger(const AObject: TJSONObject; const AName: string): Integer;
var
  LValue: TJSONValue;
begin
  LValue := AObject.GetValue(AName);
  if LValue is TJSONNumber then
    Result := TJSONNumber(LValue).AsInt
  else if Assigned(LValue) and not (LValue is TJSONNull) then
    Result := StrToIntDef(LValue.Value, 0)
  else
    Result := 0;
end;

{ TKXTwilioSMSProvider }

function TKXTwilioSMSProvider.AccountSid: string;
begin
  Result := Config.AccountId;
  if Result = '' then
    Result := Config.UserName;
end;

function TKXTwilioSMSProvider.APIBaseURL: string;
begin
  Result := Config.BaseURL;
  if Result = '' then
    Result := KX_TWILIO_DEF_BASEURL;
  while Result.EndsWith('/') do
    Result := Result.Substring(0, Result.Length - 1);
end;

class function TKXTwilioSMSProvider.BuildRequestBody(const ANumber, AMessage,
  ASender: string): string;
begin
  // Twilio wants E.164: the normalized number with its +.
  Result := 'To=' + TKXSMS.FormEncode('+' + ANumber);
  if ASender.StartsWith('MG') then
    Result := Result + '&MessagingServiceSid=' + TKXSMS.FormEncode(ASender)
  else
    Result := Result + '&From=' + TKXSMS.FormEncode(ASender);
  Result := Result + '&Body=' + TKXSMS.FormEncode(AMessage);
end;

class function TKXTwilioSMSProvider.IsPermanentError(const ACode: Integer): Boolean;
begin
  case ACode of
    20003, 20404, 21211, 21212, 21408, 21606, 21608, 21610, 21612, 21614, 21659:
      Result := True;
  else
    Result := False;
  end;
end;

class function TKXTwilioSMSProvider.ParseResponse(const AStatusCode: Integer;
  const ABody: string): TKXSMSResult;
var
  LValue: TJSONValue;
  LObject: TJSONObject;
  LCode: Integer;
begin
  LValue := TJSONObject.ParseJSONValue(ABody);
  try
    if (AStatusCode < 200) or (AStatusCode > 299) then
    begin
      // {"code": 21211, "message": "...", "more_info": "...", "status": 400};
      // code is missing on some answers (a 401, a 404).
      if LValue is TJSONObject then
      begin
        LCode := JSONInteger(TJSONObject(LValue), 'code');
        if LCode <> 0 then
          raise EKXSMSError.Create(Format(_('Twilio: error %d: %s'),
            [LCode, JSONString(TJSONObject(LValue), 'message')]), LCode, IsPermanentError(LCode));
      end;
      // Without a code: wrong credentials and unknown resources will not
      // change on their own; anything else (429, 5xx) may.
      raise EKXSMSError.Create(Format(_('Twilio: unexpected answer (HTTP %d).'), [AStatusCode]),
        KX_SMS_ERR_TRANSPORT, (AStatusCode = 401) or (AStatusCode = 403) or (AStatusCode = 404));
    end;

    if not (LValue is TJSONObject) then
      raise EKXSMSError.Create(Format(_('Twilio: unexpected answer (HTTP %d).'), [AStatusCode]),
        KX_SMS_ERR_TRANSPORT, False);
    LObject := TJSONObject(LValue);

    // A message that failed at once carries its code in error_code.
    LCode := JSONInteger(LObject, 'error_code');
    if LCode <> 0 then
      raise EKXSMSError.Create(Format(_('Twilio: error %d: %s'),
        [LCode, JSONString(LObject, 'error_message')]), LCode, IsPermanentError(LCode));

    Result := Default(TKXSMSResult);
    Result.MessageId := JSONString(LObject, 'sid');
    if Result.MessageId = '' then
      raise EKXSMSError.Create(_('Twilio: the answer has no message id.'),
        KX_SMS_ERR_TRANSPORT, False);
    Result.Recipient := JSONString(LObject, 'to');
    if Result.Recipient.StartsWith('+') then
      Result.Recipient := Result.Recipient.Substring(1);
    // A string, "1"; 0 at first through a Messaging Service.
    Result.Parts := JSONInteger(LObject, 'num_segments');
    // Known only after sending, and negative (what was billed): null at first.
    Result.Cost := Abs(StrToFloatDef(JSONString(LObject, 'price'), 0, TFormatSettings.Invariant));
    Result.Status := JSONString(LObject, 'status');
  finally
    LValue.Free;
  end;
end;

function TKXTwilioSMSProvider.DoSend(const ANumber, AMessage: string): TKXSMSResult;
var
  LClient: THTTPClient;
  LBody: TStringStream;
  LResponse: IHTTPResponse;
  LHeaders: TNetHeaders;
begin
  if (Config.UserName = '') or (Config.Password = '') then
    raise EKXSMSError.Create(Format(_('SMS account %s: Twilio needs the Account SID and the Auth Token (UserName, Password).'),
      [AccountName]), KX_SMS_ERR_LOCAL, True);
  if not Config.DryRun and (Config.Sender = '') then
    raise EKXSMSError.Create(Format(_('SMS account %s: Twilio needs a sender, a number of the account or a Messaging Service SID (Sender).'),
      [AccountName]), KX_SMS_ERR_LOCAL, True);

  LHeaders := [TNetHeader.Create('Authorization',
    TKXSMS.BasicAuthorization(Config.UserName, Config.Password))];
  LClient := THTTPClient.Create;
  try
    LClient.ConnectionTimeout := Config.TimeoutMs;
    LClient.ResponseTimeout := Config.TimeoutMs;
    LClient.Accept := 'application/json';
    try
      if Config.DryRun then
      begin
        // No test flag in the API: read the account, which proves the
        // credentials, and send nothing.
        LResponse := LClient.Get(APIBaseURL + '/2010-04-01/Accounts/' +
          TKXSMS.FormEncode(AccountSid) + '.json', nil, LHeaders);
        if (LResponse.StatusCode < 200) or (LResponse.StatusCode > 299) then
          ParseResponse(LResponse.StatusCode, LResponse.ContentAsString(TEncoding.UTF8));
        Result := Default(TKXSMSResult);
        Result.Recipient := ANumber;
        Result.Status := 'CREDENTIALS_OK';
        Result.DryRun := True;
        Exit;
      end;

      LClient.ContentType := 'application/x-www-form-urlencoded';
      LBody := TStringStream.Create(BuildRequestBody(ANumber, AMessage, Config.Sender),
        TEncoding.ASCII);
      try
        LResponse := LClient.Post(APIBaseURL + '/2010-04-01/Accounts/' +
          TKXSMS.FormEncode(AccountSid) + '/Messages.json', LBody, nil, LHeaders);
      finally
        LBody.Free;
      end;
    except
      on E: ENetException do
        raise EKXSMSError.Create(Format(_('Twilio: %s'), [E.Message]),
          KX_SMS_ERR_TRANSPORT, False);
    end;
    Result := ParseResponse(LResponse.StatusCode, LResponse.ContentAsString(TEncoding.UTF8));
  finally
    LClient.Free;
  end;
end;

initialization
  TKXSMSProviderRegistry.RegisterProvider(KX_SMS_PROVIDER_TWILIO, TKXTwilioSMSProvider);

finalization
  TKXSMSProviderRegistry.UnregisterProvider(KX_SMS_PROVIDER_TWILIO);

end.
