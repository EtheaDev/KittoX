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
///  SMS provider <c>SMSAPI</c> (smsapi.com, LINK Mobility): REST API with an
///  OAuth token, one POST to <c>sms.do</c> per message.
///  <para>The account's <c>DryRun</c> becomes <c>test=1</c>: SMSAPI processes
///  the request and answers as for a real one, but sends nothing and charges
///  nothing. It has no separate sandbox.</para>
///  <para>A new SMSAPI account may send only to the number it was registered
///  with until SMSAPI activates it (error 98), and accepts as sender only the
///  names approved in its portal (error 14).</para>
/// </summary>
unit Kitto.SMS.SMSAPI;

{$I Kitto.Defines.inc}

interface

uses
  Kitto.SMS;

const
  KX_SMS_PROVIDER_SMSAPI = 'SMSAPI';
  KX_SMSAPI_DEF_BASEURL = 'https://api.smsapi.com';

type
  TKXSMSAPIProvider = class(TKXSMSProvider)
  protected
    function DoSend(const ANumber, AMessage: string): TKXSMSResult; override;
  public
    /// <summary>The body of the request, application/x-www-form-urlencoded,
    /// UTF-8. Public for the tests.</summary>
    class function BuildRequestBody(const ANumber, AMessage, ASender: string;
      const ADryRun: Boolean): string;

    /// <summary>Percent-encodes AValue as UTF-8; only letters, digits and
    /// - . _ ~ are left as they are.</summary>
    class function FormEncode(const AValue: string): string;

    /// <summary>
    ///  Reads the answer of sms.do. An answer with an error (an "error" code,
    ///  or a message of the list with one) raises EKXSMSError, permanent or not
    ///  as IsPermanentError says; an answer that cannot be read raises it as
    ///  temporary, with code KX_SMS_ERR_TRANSPORT. Public for the tests.
    /// </summary>
    class function ParseResponse(const AStatusCode: Integer; const ABody: string;
      const ADryRun: Boolean): TKXSMSResult;

    /// <summary>
    ///  Whether an SMSAPI error code will come back on a new attempt: a wrong
    ///  number (13), a refused sender (14), a restricted account (98), wrong
    ///  credentials (101, 102) or an IP filter (105) do; no credit (103), a
    ///  failed submission (200), too many requests (202) and any code not known
    ///  here may not.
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

function JSONToDouble(const AValue: TJSONValue): Double;
begin
  if AValue is TJSONNumber then
    Result := TJSONNumber(AValue).AsDouble
  else if Assigned(AValue) and not (AValue is TJSONNull) then
    Result := StrToFloatDef(AValue.Value, 0, TFormatSettings.Invariant)
  else
    Result := 0;
end;

function JSONToInteger(const AValue: TJSONValue): Integer;
begin
  if AValue is TJSONNumber then
    Result := TJSONNumber(AValue).AsInt
  else if Assigned(AValue) and not (AValue is TJSONNull) then
    Result := StrToIntDef(AValue.Value, 0)
  else
    Result := 0;
end;

function JSONToString(const AValue: TJSONValue): string;
begin
  if Assigned(AValue) and not (AValue is TJSONNull) then
    Result := AValue.Value
  else
    Result := '';
end;

{ TKXSMSAPIProvider }

class function TKXSMSAPIProvider.FormEncode(const AValue: string): string;
begin
  Result := TKXSMS.FormEncode(AValue);
end;

class function TKXSMSAPIProvider.BuildRequestBody(const ANumber, AMessage,
  ASender: string; const ADryRun: Boolean): string;
begin
  Result := 'to=' + FormEncode(ANumber) +
    '&message=' + FormEncode(AMessage) +
    '&encoding=utf-8&format=json';
  // Without a name SMSAPI uses its default sender ("Test" on a new account).
  if ASender <> '' then
    Result := Result + '&from=' + FormEncode(ASender);
  if ADryRun then
    Result := Result + '&test=1';
end;

class function TKXSMSAPIProvider.IsPermanentError(const ACode: Integer): Boolean;
begin
  case ACode of
    13, 14, 98, 101, 102, 105:
      Result := True;
  else
    Result := False;
  end;
end;

class function TKXSMSAPIProvider.ParseResponse(const AStatusCode: Integer;
  const ABody: string; const ADryRun: Boolean): TKXSMSResult;
var
  LValue: TJSONValue;
  LObject: TJSONObject;
  LList: TJSONArray;
  LItem: TJSONObject;
  LCode: Integer;
  LMessage: string;
begin
  LValue := TJSONObject.ParseJSONValue(ABody);
  try
    if not (LValue is TJSONObject) then
      raise EKXSMSError.Create(Format(_('SMSAPI: unexpected answer (HTTP %d).'), [AStatusCode]),
        KX_SMS_ERR_TRANSPORT, False);
    LObject := TJSONObject(LValue);

    // The error answer: {"error":13,"message":"...","invalid_numbers":[...]}.
    LCode := JSONToInteger(LObject.GetValue('error'));
    if LCode <> 0 then
    begin
      LMessage := JSONToString(LObject.GetValue('message'));
      raise EKXSMSError.Create(Format(_('SMSAPI: error %d: %s'), [LCode, LMessage]),
        LCode, IsPermanentError(LCode));
    end;

    if (AStatusCode < 200) or (AStatusCode > 299) then
      raise EKXSMSError.Create(Format(_('SMSAPI: unexpected answer (HTTP %d).'), [AStatusCode]),
        KX_SMS_ERR_TRANSPORT, False);

    // The answer of success: {"count":1,"list":[{"id":...,"points":...}]}.
    if not (LObject.GetValue('list') is TJSONArray) then
      raise EKXSMSError.Create(_('SMSAPI: the answer has no list of messages.'),
        KX_SMS_ERR_TRANSPORT, False);
    LList := TJSONArray(LObject.GetValue('list'));
    if (LList.Count = 0) or not (LList.Items[0] is TJSONObject) then
      raise EKXSMSError.Create(_('SMSAPI: the answer has no list of messages.'),
        KX_SMS_ERR_TRANSPORT, False);
    LItem := TJSONObject(LList.Items[0]);

    LCode := JSONToInteger(LItem.GetValue('error'));
    if LCode <> 0 then
      raise EKXSMSError.Create(Format(_('SMSAPI: error %d on the message.'), [LCode]),
        LCode, IsPermanentError(LCode));

    Result := Default(TKXSMSResult);
    Result.MessageId := JSONToString(LItem.GetValue('id'));
    Result.Recipient := JSONToString(LItem.GetValue('number'));
    Result.Parts := JSONToInteger(LItem.GetValue('parts'));
    Result.Cost := JSONToDouble(LItem.GetValue('points'));
    Result.Status := JSONToString(LItem.GetValue('status'));
    Result.DryRun := ADryRun;
  finally
    LValue.Free;
  end;
end;

function TKXSMSAPIProvider.DoSend(const ANumber, AMessage: string): TKXSMSResult;
var
  LBaseURL: string;
  LClient: THTTPClient;
  LBody: TStringStream;
  LResponse: IHTTPResponse;
begin
  if Config.Token = '' then
    raise EKXSMSError.Create(Format(_('SMS account %s: the SMSAPI token is missing (Token).'),
      [AccountName]), KX_SMS_ERR_LOCAL, True);

  LBaseURL := Config.BaseURL;
  if LBaseURL = '' then
    LBaseURL := KX_SMSAPI_DEF_BASEURL;
  while LBaseURL.EndsWith('/') do
    LBaseURL := LBaseURL.Substring(0, LBaseURL.Length - 1);

  LClient := THTTPClient.Create;
  try
    LClient.ConnectionTimeout := Config.TimeoutMs;
    LClient.ResponseTimeout := Config.TimeoutMs;
    LClient.ContentType := 'application/x-www-form-urlencoded';
    LClient.Accept := 'application/json';
    // After FormEncode the body is plain ASCII.
    LBody := TStringStream.Create(BuildRequestBody(ANumber, AMessage, Config.Sender,
      Config.DryRun), TEncoding.ASCII);
    try
      try
        LResponse := LClient.Post(LBaseURL + '/sms.do', LBody, nil,
          [TNetHeader.Create('Authorization', 'Bearer ' + Config.Token)]);
      except
        on E: ENetException do
          raise EKXSMSError.Create(Format(_('SMSAPI: %s'), [E.Message]),
            KX_SMS_ERR_TRANSPORT, False);
      end;
      Result := ParseResponse(LResponse.StatusCode,
        LResponse.ContentAsString(TEncoding.UTF8), Config.DryRun);
    finally
      LBody.Free;
    end;
  finally
    LClient.Free;
  end;
end;

initialization
  TKXSMSProviderRegistry.RegisterProvider(KX_SMS_PROVIDER_SMSAPI, TKXSMSAPIProvider);

finalization
  TKXSMSProviderRegistry.UnregisterProvider(KX_SMS_PROVIDER_SMSAPI);

end.
