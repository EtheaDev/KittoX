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
///  SMS provider <c>ArubaSMS</c> (Aruba SMS): the same REST API as Skebby
///  (Kitto.SMS.Skebby: token, then POST sms with user_key and Access_token), at
///  its own address, with message type <c>N</c> (high quality, with delivery
///  notification), the only one its documentation lists.
///  <para>An alphanumeric sender must be registered in the Aruba SMS panel and
///  approved before use.</para>
/// </summary>
unit Kitto.SMS.Aruba;

{$I Kitto.Defines.inc}

interface

uses
  Kitto.SMS.Skebby;

const
  KX_SMS_PROVIDER_ARUBA = 'ArubaSMS';
  KX_ARUBA_DEF_BASEURL = 'https://smspanel.aruba.it/API/v1.0/REST';
  KX_ARUBA_DEF_MESSAGETYPE = 'N';

type
  TKXArubaSMSProvider = class(TKXSkebbyCompatibleProvider)
  protected
    function DefaultBaseURL: string; override;
    function DefaultMessageType: string; override;
    function ServiceTitle: string; override;
  end;

implementation

uses
  Kitto.SMS;

{ TKXArubaSMSProvider }

function TKXArubaSMSProvider.DefaultBaseURL: string;
begin
  Result := KX_ARUBA_DEF_BASEURL;
end;

function TKXArubaSMSProvider.DefaultMessageType: string;
begin
  Result := KX_ARUBA_DEF_MESSAGETYPE;
end;

function TKXArubaSMSProvider.ServiceTitle: string;
begin
  Result := 'Aruba SMS';
end;

initialization
  TKXSMSProviderRegistry.RegisterProvider(KX_SMS_PROVIDER_ARUBA, TKXArubaSMSProvider);

finalization
  TKXSMSProviderRegistry.UnregisterProvider(KX_SMS_PROVIDER_ARUBA);

end.
