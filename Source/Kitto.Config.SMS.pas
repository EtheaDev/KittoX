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
///  Typed config readers for the SMS domain (Config.yaml node <c>SMS</c> and its
///  <c>Accounts</c>). Same organization as Kitto.Config.Email: each class reads
///  its subtree once into typed fields and carries the [YamlNode] attributes
///  that KIDE reads via RTTI to drive the Config editor.
///
///  An account is looked up by name, so an application can declare several (a
///  real one and a Log one, two senders...) and pick one per message: the API
///  and the SendSMS tool use <c>SMS/Accounts/Default</c> unless told otherwise.
/// </summary>
unit Kitto.Config.SMS;

{$I Kitto.Defines.inc}

interface

uses
  EF.Tree,
  EF.YAML.Attributes,
  Kitto.Config.Reader;

const
  KX_SMS_DEF_ACCOUNT = 'Default';
  KX_SMS_DEF_PROVIDER = 'Log';
  KX_SMS_DEF_TIMEOUTMS = 10000;

type
  /// <summary>
  ///  Settings of one SMS account: which provider sends, with which credentials
  ///  and sender name.
  ///  YAML path: SMS/Accounts/&lt;Name&gt;
  /// </summary>
  /// <example>
  ///  SMS:
  ///    Accounts:
  ///      Default:
  ///        Provider: SMSAPI
  ///        Token: %SMSAPI_TOKEN%
  ///        Sender: MyClub
  ///        DefaultCountryCode: 39
  ///        DryRun: False
  /// </example>
  TKSMSAccountConfig = class(TKConfigReader)
  private
    FProvider: string;
    FToken: string;
    FUserName: string;
    FPassword: string;
    FAccountId: string;
    FMessageType: string;
    FSender: string;
    FDefaultCountryCode: string;
    FDryRun: Boolean;
    FBaseURL: string;
    FTimeoutMs: Integer;
  protected
    procedure ReadConfig; override;
  public
    [YamlNode('Provider', KX_SMS_DEF_PROVIDER, 'Who sends the messages: SMSAPI (smsapi.com) | Twilio | Skebby | ArubaSMS | Log (sends nothing, writes each message to the log: for development and tests)')]
    [YamlEnumValue('SMSAPI', 'SMSAPI (smsapi.com), REST API with an OAuth token (Token)')]
    [YamlEnumValue('Twilio', 'Twilio, REST API with Account SID and Auth Token (UserName, Password)')]
    [YamlEnumValue('Skebby', 'Skebby (skebby.it), REST API with the e-mail and the API password of the account (UserName, Password)')]
    [YamlEnumValue('ArubaSMS', 'Aruba SMS, REST API with the e-mail and the API password of the account (UserName, Password)')]
    [YamlEnumValue('Log', 'Sends nothing: each message is written to the log')]
    property Provider: string read FProvider;

    [YamlNode('Token', 'Access token of the provider (SMSAPI: an OAuth token created in its customer portal). Keep it out of the file: write %SMSAPI_TOKEN% and set the environment variable')]
    property Token: string read FToken;

    [YamlNode('UserName', 'User of the provider API. Twilio: the Account SID (or an API Key SID, with AccountId). Skebby and Aruba SMS: the e-mail the account was registered with')]
    property UserName: string read FUserName;

    [YamlNode('Password', 'Password of the provider API. Twilio: the Auth Token (or the API Key secret). Skebby and Aruba SMS: the API password set in the account settings. Keep it out of the file: write %MY_VARIABLE% and set the environment variable')]
    property Password: string read FPassword;

    [YamlNode('AccountId', 'Twilio only: the Account SID (AC...), when UserName is an API Key SID (SK...). Empty means UserName')]
    property AccountId: string read FAccountId;

    [YamlNode('MessageType', 'Quality of the message, for the providers that sell more than one. Skebby: GP (Classic+, the default, custom sender allowed) | TI (Classic) | SI (Basic, no custom sender). Aruba SMS: N (high quality, the default)')]
    property MessageType: string read FMessageType;

    [YamlNode('Sender', 'Sender shown on the phone: a name of up to 11 letters, digits, spaces, dots or dashes, approved in the provider portal; empty means the provider default. Twilio: a Twilio number of the account (+1...) or a Messaging Service SID (MG...)')]
    property Sender: string read FSender;

    [YamlNode('DefaultCountryCode', 'Country calling code (without + or 00, e.g. 39) put in front of a number written without one. A number that starts with + or 00 is left as it is')]
    property DefaultCountryCode: string read FDefaultCountryCode;

    [YamlNode('DryRun', 'False', 'Send nothing and charge nothing: SMSAPI processes each request as for a real one (test=1); Twilio, Skebby and Aruba SMS, which have no such mode, only check the credentials. For a first run against the real service')]
    property DryRun: Boolean read FDryRun;

    [YamlNode('BaseURL', 'Address of the provider API. Leave empty for the provider default (SMSAPI: https://api.smsapi.com; Twilio: https://api.twilio.com; Skebby: https://api.skebby.it/API/v1.0/REST; Aruba SMS: https://smspanel.aruba.it/API/v1.0/REST)')]
    property BaseURL: string read FBaseURL;

    [YamlNode('TimeoutMs', KX_SMS_DEF_TIMEOUTMS, 'Connection and response timeout of each request, in milliseconds')]
    property TimeoutMs: Integer read FTimeoutMs;
  end;

  /// <summary>
  ///  SMS settings from Config.yaml.
  ///  YAML path: SMS
  /// </summary>
  TKSMSConfig = class(TKConfigReader)
  private
    FAccounts: TKSMSAccountConfig;
  protected
    procedure ReadConfig; override;
  public
    destructor Destroy; override;

    /// <summary>
    ///  The default account, i.e. SMS/Accounts/Default. Accounts declared under
    ///  other names are read by name from the node itself; as for Email/SMTP,
    ///  Accounts is a container, so the validator descends into every named
    ///  entry.
    /// </summary>
    [YamlContainer('Accounts', TKSMSAccountConfig, 'SMS accounts, by name. The framework uses the one called Default unless the SendSMS tool or the code names another')]
    property Accounts: TKSMSAccountConfig read FAccounts;
  end;

implementation

{ TKSMSAccountConfig }

procedure TKSMSAccountConfig.ReadConfig;
begin
  FProvider := GetString('Provider', KX_SMS_DEF_PROVIDER);
  FToken := GetExpandedString('Token');
  FUserName := GetExpandedString('UserName');
  FPassword := GetExpandedString('Password');
  FAccountId := GetExpandedString('AccountId');
  FMessageType := GetExpandedString('MessageType');
  FSender := GetExpandedString('Sender');
  FDefaultCountryCode := GetExpandedString('DefaultCountryCode');
  FDryRun := GetBoolean('DryRun', False);
  FBaseURL := GetExpandedString('BaseURL');
  FTimeoutMs := GetInteger('TimeoutMs', KX_SMS_DEF_TIMEOUTMS);
end;

{ TKSMSConfig }

procedure TKSMSConfig.ReadConfig;
begin
  if FAccounts = nil then
    FAccounts := TKSMSAccountConfig.Create(SubNode('Accounts/' + KX_SMS_DEF_ACCOUNT))
  else
    FAccounts.Refresh(SubNode('Accounts/' + KX_SMS_DEF_ACCOUNT));
end;

destructor TKSMSConfig.Destroy;
begin
  FAccounts.Free;
  inherited;
end;

end.
