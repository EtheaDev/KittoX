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
///  Sending SMS messages. An application calls
///  <see cref="TKXSMS.Send" /> with a number and a text; the account named in
///  Config.yaml (<c>SMS/Accounts/&lt;Name&gt;</c>, Default unless told otherwise)
///  says which provider sends it.
///  <para>Providers derive from <see cref="TKXSMSProvider" /> and register
///  themselves in <see cref="TKXSMSProviderRegistry" /> by name, the value of
///  the account's <c>Provider</c> key. The framework ships <c>Log</c> (here: it
///  sends nothing and writes each message to the log) and <c>SMSAPI</c>
///  (Kitto.SMS.SMSAPI); an application can register its own.</para>
///  <para>A failure raises <see cref="EKXSMSError" />, which says whether
///  trying again can help (<c>IsPermanent</c>): a wrong number or a refused
///  sender will fail every time, a provider that is busy or out of credit
///  may not.</para>
/// </summary>
unit Kitto.SMS;

{$I Kitto.Defines.inc}

interface

uses
  System.SysUtils,
  System.Generics.Collections,
  EF.Tree,
  Kitto.Types,
  Kitto.Config.SMS;

const
  /// <summary>Error code of a failure found before the provider is called (a
  /// number that is not one, an empty text, an unknown provider...).</summary>
  KX_SMS_ERR_LOCAL = -1;
  /// <summary>Error code of a failure to reach the provider or to read its
  /// answer: network errors, timeouts, an answer that is not what it should be.</summary>
  KX_SMS_ERR_TRANSPORT = -2;

type
  /// <summary>What the provider says about a message it accepted.</summary>
  TKXSMSResult = record
    /// <summary>The provider's id of the message: what to store to look it up
    /// later in the provider's portal.</summary>
    MessageId: string;
    /// <summary>The number the message was sent to, as sent: international,
    /// digits only.</summary>
    Recipient: string;
    /// <summary>How many SMS the text took (a long text is sent, and billed,
    /// in parts); 0 if the provider does not say.</summary>
    Parts: Integer;
    /// <summary>What the message cost, in the provider's unit (credits or
    /// money); 0 if the provider does not say.</summary>
    Cost: Double;
    /// <summary>The provider's status of the message (e.g. QUEUE).</summary>
    Status: string;
    /// <summary>True when the account is in DryRun: the provider processed the
    /// request without sending it.</summary>
    DryRun: Boolean;
  end;

  /// <summary>
  ///  A message that was not sent. <c>ErrorCode</c> is the provider's code, or
  ///  KX_SMS_ERR_LOCAL / KX_SMS_ERR_TRANSPORT; <c>IsPermanent</c> says that
  ///  sending the same message again will fail again.
  /// </summary>
  EKXSMSError = class(EKError)
  private
    FErrorCode: Integer;
    FIsPermanent: Boolean;
  public
    constructor Create(const AMessage: string; const AErrorCode: Integer;
      const AIsPermanent: Boolean);
    property ErrorCode: Integer read FErrorCode;
    property IsPermanent: Boolean read FIsPermanent;
  end;

  /// <summary>
  ///  Base class of the SMS providers. One instance per message (or per batch),
  ///  created by the registry on the node of an account and freed after use:
  ///  a provider keeps no state between calls, so nothing is shared among the
  ///  threads that send.
  /// </summary>
  TKXSMSProvider = class abstract
  private
    FAccountName: string;
    FConfig: TKSMSAccountConfig;
  protected
    /// <summary>Sends AMessage to ANumber, already normalized (international,
    /// digits only) and checked. Raises EKXSMSError on failure.</summary>
    function DoSend(const ANumber, AMessage: string): TKXSMSResult; virtual; abstract;
  public
    constructor Create(const AAccountName: string; const AAccountNode: TEFTree); virtual;
    destructor Destroy; override;

    /// <summary>Normalizes and checks the number and the text, sends, and logs
    /// the outcome. Raises EKXSMSError on failure.</summary>
    function Send(const ATo, AMessage: string): TKXSMSResult;

    property AccountName: string read FAccountName;
    property Config: TKSMSAccountConfig read FConfig;
  end;
  TKXSMSProviderClass = class of TKXSMSProvider;

  /// <summary>The providers, by name (case insensitive).</summary>
  TKXSMSProviderRegistry = class
  strict private
    class var FProviders: TDictionary<string, TKXSMSProviderClass>;
    class var FLock: TObject;
  public
    class constructor Create;
    class destructor Destroy;
    class procedure RegisterProvider(const AName: string; const AClass: TKXSMSProviderClass);
    class procedure UnregisterProvider(const AName: string);
    class function IsRegistered(const AName: string): Boolean;
    class function ProviderNames: TArray<string>;
    /// <summary>Creates the provider that the account's <c>Provider</c> key
    /// names. An unknown name raises EKXSMSError: falling back to another
    /// provider would send nothing and say nothing.</summary>
    class function CreateProvider(const AAccountName: string;
      const AAccountNode: TEFTree): TKXSMSProvider;
  end;

  /// <summary>Entry point of the applications.</summary>
  TKXSMS = class
  public
    /// <summary>
    ///  Sends AMessage to ATo through the account AAccountName of Config.yaml.
    ///  Raises EKXSMSError on failure; IsPermanent says whether to try again.
    /// </summary>
    class function Send(const ATo, AMessage: string;
      const AAccountName: string = KX_SMS_DEF_ACCOUNT): TKXSMSResult;

    /// <summary>The node SMS/Accounts/AAccountName of Config.yaml. Raises
    /// EKXSMSError if the account is not declared.</summary>
    class function AccountNode(const AAccountName: string): TEFTree;

    /// <summary>
    ///  The number in the form the providers want: international, digits only,
    ///  no + or 00. Spaces, dots, dashes, slashes and brackets are dropped. A
    ///  number that starts with + or 00 is international already; any other
    ///  gets ADefaultCountryCode in front, when there is one (guessing from the
    ///  first digits is not possible: an Italian mobile can start with 39).
    ///  Raises EKXSMSError (permanent) when what is left is not 8 to 15 digits.
    /// </summary>
    class function NormalizeNumber(const ANumber, ADefaultCountryCode: string): string;

    /// <summary>The number with its middle digits hidden, for the log.</summary>
    class function MaskNumber(const ANumber: string): string;

    /// <summary>Percent-encodes AValue as UTF-8 for a form body or a query
    /// string; only letters, digits and - . _ ~ are left as they are.</summary>
    class function FormEncode(const AValue: string): string;

    /// <summary>The value of an Authorization header for HTTP Basic: "Basic "
    /// and the Base64 of "user:password" in UTF-8, on one line.</summary>
    class function BasicAuthorization(const AUserName, APassword: string): string;

    /// <summary>
    ///  True when every character of AText is in the GSM 03.38 alphabet (with
    ///  its extension: ^ { } \ [ ] ~ | and the euro), so the text travels in
    ///  7-bit parts of 160 characters. Any other character (most accented
    ///  capitals, emoji, other scripts) makes the provider use UCS-2, in parts
    ///  of 70.
    /// </summary>
    class function IsGSM7(const AText: string): Boolean;
  end;

  /// <summary>
  ///  Provider <c>Log</c>: sends nothing, writes each message to the log and
  ///  answers as if the provider had queued it. For development, tests and
  ///  demos.
  /// </summary>
  TKXLogSMSProvider = class(TKXSMSProvider)
  protected
    function DoSend(const ANumber, AMessage: string): TKXSMSResult; override;
  end;

const
  KX_SMS_PROVIDER_LOG = 'Log';

implementation

uses
  System.StrUtils,
  System.NetEncoding,
  EF.Localization,
  EF.Logger,
  Kitto.Config;

{ EKXSMSError }

constructor EKXSMSError.Create(const AMessage: string; const AErrorCode: Integer;
  const AIsPermanent: Boolean);
begin
  inherited Create(AMessage);
  FErrorCode := AErrorCode;
  FIsPermanent := AIsPermanent;
end;

{ TKXSMSProvider }

constructor TKXSMSProvider.Create(const AAccountName: string; const AAccountNode: TEFTree);
begin
  inherited Create;
  FAccountName := AAccountName;
  FConfig := TKSMSAccountConfig.Create(AAccountNode);
end;

destructor TKXSMSProvider.Destroy;
begin
  FreeAndNil(FConfig);
  inherited;
end;

function TKXSMSProvider.Send(const ATo, AMessage: string): TKXSMSResult;
var
  LNumber: string;
begin
  if Trim(AMessage) = '' then
    raise EKXSMSError.Create(_('The text of the SMS is empty.'), KX_SMS_ERR_LOCAL, True);
  LNumber := TKXSMS.NormalizeNumber(ATo, FConfig.DefaultCountryCode);
  try
    Result := DoSend(LNumber, AMessage);
  except
    on E: EKXSMSError do
    begin
      TEFLogger.Instance.LogFmt('SMS: account %s (%s), to %s: not sent (%d, %s): %s',
        [FAccountName, FConfig.Provider, TKXSMS.MaskNumber(LNumber), E.ErrorCode,
         IfThen(E.IsPermanent, 'permanent', 'temporary'), E.Message]);
      raise;
    end;
  end;
  if Result.Recipient = '' then
    Result.Recipient := LNumber;
  TEFLogger.Instance.LogFmt('SMS: account %s (%s), to %s: %s, id %s, parts %d, cost %s',
    [FAccountName, FConfig.Provider, TKXSMS.MaskNumber(LNumber),
     IfThen(Result.DryRun, 'processed in DryRun, not sent', 'sent'),
     Result.MessageId, Result.Parts, FloatToStr(Result.Cost, TFormatSettings.Invariant)]);
end;

{ TKXSMSProviderRegistry }

class constructor TKXSMSProviderRegistry.Create;
begin
  FLock := TObject.Create;
  FProviders := TDictionary<string, TKXSMSProviderClass>.Create;
end;

class destructor TKXSMSProviderRegistry.Destroy;
begin
  FreeAndNil(FProviders);
  FreeAndNil(FLock);
end;

class procedure TKXSMSProviderRegistry.RegisterProvider(const AName: string;
  const AClass: TKXSMSProviderClass);
begin
  Assert(AName <> '', 'TKXSMSProviderRegistry.RegisterProvider: empty name');
  Assert(Assigned(AClass), 'TKXSMSProviderRegistry.RegisterProvider: no class for ' + AName);
  TMonitor.Enter(FLock);
  try
    FProviders.AddOrSetValue(AName.ToLower, AClass);
  finally
    TMonitor.Exit(FLock);
  end;
end;

class procedure TKXSMSProviderRegistry.UnregisterProvider(const AName: string);
begin
  TMonitor.Enter(FLock);
  try
    FProviders.Remove(AName.ToLower);
  finally
    TMonitor.Exit(FLock);
  end;
end;

class function TKXSMSProviderRegistry.IsRegistered(const AName: string): Boolean;
begin
  TMonitor.Enter(FLock);
  try
    Result := FProviders.ContainsKey(AName.ToLower);
  finally
    TMonitor.Exit(FLock);
  end;
end;

class function TKXSMSProviderRegistry.ProviderNames: TArray<string>;
begin
  TMonitor.Enter(FLock);
  try
    Result := FProviders.Keys.ToArray;
  finally
    TMonitor.Exit(FLock);
  end;
end;

class function TKXSMSProviderRegistry.CreateProvider(const AAccountName: string;
  const AAccountNode: TEFTree): TKXSMSProvider;
var
  LName: string;
  LClass: TKXSMSProviderClass;
  LFound: Boolean;
begin
  if Assigned(AAccountNode) then
    LName := AAccountNode.GetString('Provider', KX_SMS_DEF_PROVIDER)
  else
    LName := KX_SMS_DEF_PROVIDER;
  TMonitor.Enter(FLock);
  try
    LFound := FProviders.TryGetValue(LName.ToLower, LClass);
  finally
    TMonitor.Exit(FLock);
  end;
  if not LFound then
    raise EKXSMSError.Create(Format(_('SMS account %s: unknown provider "%s".'),
      [AAccountName, LName]), KX_SMS_ERR_LOCAL, True);
  Result := LClass.Create(AAccountName, AAccountNode);
end;

{ TKXSMS }

class function TKXSMS.AccountNode(const AAccountName: string): TEFTree;
var
  LName: string;
begin
  LName := AAccountName;
  if LName = '' then
    LName := KX_SMS_DEF_ACCOUNT;
  Result := TKConfig.Instance.Config.FindNode('SMS/Accounts/' + LName);
  if not Assigned(Result) then
    raise EKXSMSError.Create(Format(_('SMS account %s is not declared in Config.yaml (SMS/Accounts/%s).'),
      [LName, LName]), KX_SMS_ERR_LOCAL, True);
end;

class function TKXSMS.Send(const ATo, AMessage, AAccountName: string): TKXSMSResult;
var
  LName: string;
  LProvider: TKXSMSProvider;
begin
  LName := AAccountName;
  if LName = '' then
    LName := KX_SMS_DEF_ACCOUNT;
  LProvider := TKXSMSProviderRegistry.CreateProvider(LName, AccountNode(LName));
  try
    Result := LProvider.Send(ATo, AMessage);
  finally
    FreeAndNil(LProvider);
  end;
end;

class function TKXSMS.NormalizeNumber(const ANumber, ADefaultCountryCode: string): string;
var
  LChar: Char;
  LInternational: Boolean;
  LCode: string;
begin
  Result := '';
  for LChar in Trim(ANumber) do
    if not CharInSet(LChar, [' ', #9, '.', '-', '/', '(', ')']) then
      Result := Result + LChar;
  LInternational := False;
  if StartsStr('+', Result) then
  begin
    Delete(Result, 1, 1);
    LInternational := True;
  end
  else if StartsStr('00', Result) then
  begin
    Delete(Result, 1, 2);
    LInternational := True;
  end;
  if not LInternational and (Result <> '') then
  begin
    LCode := Trim(ADefaultCountryCode);
    if StartsStr('+', LCode) then
      Delete(LCode, 1, 1)
    else if StartsStr('00', LCode) then
      Delete(LCode, 1, 2);
    Result := LCode + Result;
  end;
  if (Length(Result) < 8) or (Length(Result) > 15) then
    raise EKXSMSError.Create(Format(_('"%s" is not a valid phone number.'), [ANumber]),
      KX_SMS_ERR_LOCAL, True);
  for LChar in Result do
    if not CharInSet(LChar, ['0'..'9']) then
      raise EKXSMSError.Create(Format(_('"%s" is not a valid phone number.'), [ANumber]),
        KX_SMS_ERR_LOCAL, True);
end;

class function TKXSMS.MaskNumber(const ANumber: string): string;
var
  I: Integer;
begin
  Result := ANumber;
  // The country and the last three digits are enough to recognize it in the log.
  for I := 4 to Length(Result) - 3 do
    Result[I] := '*';
end;

class function TKXSMS.FormEncode(const AValue: string): string;
const
  HEX: array[0..15] of Char = ('0', '1', '2', '3', '4', '5', '6', '7', '8', '9',
    'A', 'B', 'C', 'D', 'E', 'F');
var
  LBytes: TBytes;
  LByte: Byte;
  LBuilder: TStringBuilder;
begin
  LBytes := TEncoding.UTF8.GetBytes(AValue);
  LBuilder := TStringBuilder.Create(Length(LBytes) * 3);
  try
    for LByte in LBytes do
      if AnsiChar(LByte) in ['A'..'Z', 'a'..'z', '0'..'9', '-', '.', '_', '~'] then
        LBuilder.Append(Char(LByte))
      else
        LBuilder.Append('%').Append(HEX[LByte shr 4]).Append(HEX[LByte and $0F]);
    Result := LBuilder.ToString;
  finally
    LBuilder.Free;
  end;
end;

class function TKXSMS.BasicAuthorization(const AUserName, APassword: string): string;
var
  LEncoding: TBase64Encoding;
begin
  // No line breaks: the default Base64 encoder breaks lines every 76
  // characters, and a header must stay on one.
  LEncoding := TBase64Encoding.Create(0);
  try
    Result := 'Basic ' + LEncoding.Encode(AUserName + ':' + APassword);
  finally
    LEncoding.Free;
  end;
end;

class function TKXSMS.IsGSM7(const AText: string): Boolean;
const
  // GSM 03.38: the basic alphabet, then the characters of the extension table.
  GSM7 = '@£$¥èéùìòÇ'#10'Øø'#13'ÅåΔ_ΦΓΛΩΠΨΣΘΞÆæßÉ !"#¤%&''()*+,-./0123456789:;<=>?' +
    '¡ABCDEFGHIJKLMNOPQRSTUVWXYZÄÖÑÜ§¿abcdefghijklmnopqrstuvwxyzäöñüà' +
    '^{}\[~]|€'#12;
var
  LChar: Char;
begin
  for LChar in AText do
    if Pos(LChar, GSM7) = 0 then
      Exit(False);
  Result := True;
end;

{ TKXLogSMSProvider }

function TKXLogSMSProvider.DoSend(const ANumber, AMessage: string): TKXSMSResult;
begin
  // The whole point of this provider is to show what would have been sent.
  TEFLogger.Instance.LogFmt('SMS (Log provider, not sent): account %s, to %s, from "%s": %s',
    [AccountName, ANumber, Config.Sender, AMessage]);
  Result := Default(TKXSMSResult);
  Result.MessageId := 'log-' + TGUID.NewGuid.ToString;
  Result.Recipient := ANumber;
  Result.Parts := 1;
  Result.Status := 'LOGGED';
  Result.DryRun := Config.DryRun;
end;

initialization
  TKXSMSProviderRegistry.RegisterProvider(KX_SMS_PROVIDER_LOG, TKXLogSMSProvider);

finalization
  TKXSMSProviderRegistry.UnregisterProvider(KX_SMS_PROVIDER_LOG);

end.
