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
///  Tool controller <c>SendSMS</c>: sends an SMS built from the fields of the
///  selected record, through an account of Config.yaml (see Kitto.SMS).
///  <example>
///   ToolViews:
///     SendSMS:
///       DisplayLabel: _(Send SMS)
///       Controller: SendSMS
///         Account: Default
///         To: {MOBILE}
///         Message: Hello {FIRST_NAME}, your card expires on {CARD_EXPIRY}.
///         ConfirmationMessage: _(Send the SMS?)
///  </example>
///  <para>With <c>RequireSelection: False</c> the tool sends one SMS to every
///  record the grid shows (its current filter), skips the records without a
///  number and tells how many went: put a ConfirmationMessage on it.</para>
/// </summary>
unit Kitto.Tool.SMS;

{$I Kitto.Defines.inc}

interface

uses
  EF.YAML.Attributes,
  Kitto.Config.SMS,
  Kitto.Html.Tools;

type
  /// <summary>Data tool controller that sends an SMS for the selected record,
  /// or for every record of the grid.</summary>
  TSendSMSToolController = class(TKXDataToolController)
  private
    function GetAccount: string;
    function GetTo: string;
    function GetMessage: string;
  strict protected
    procedure ExecuteTool; override;
  public
    class function GetDefaultImageName: string; override;

    [YamlNode('Account', KX_SMS_DEF_ACCOUNT, 'SMS account to send with, by name (SMS/Accounts)')]
    property Account: string read GetAccount;

    [YamlRequiredNode('To', 'Phone number of the recipient: a field of the record ({MOBILE}) or a fixed number')]
    property &To: string read GetTo;

    [YamlRequiredNode('Message', 'Text of the SMS; {FieldName} placeholders take the values of the record', True)]
    property Message: string read GetMessage;
  end;

implementation

uses
  System.SysUtils,
  EF.Localization,
  Kitto.Metadata.DataView,
  Kitto.SMS,
  Kitto.Web.Application,
  Kitto.Html.Controller;

{ TSendSMSToolController }

function TSendSMSToolController.GetAccount: string;
begin
  Result := Config.GetString('Account', KX_SMS_DEF_ACCOUNT);
end;

function TSendSMSToolController.GetTo: string;
begin
  Result := Config.GetExpandedString('To');
end;

function TSendSMSToolController.GetMessage: string;
begin
  Result := Config.GetExpandedString('Message');
end;

procedure TSendSMSToolController.ExecuteTool;
var
  LAccountName: string;
  LToTemplate: string;
  LMessageTemplate: string;
  LProvider: TKXSMSProvider;
  LSent, LSkipped, LFailed: Integer;
  LFirstError: string;
  LDryRun: Boolean;
  I: Integer;

  procedure Expand(const ARecord: TKViewTableRecord; out ATo, AMessage: string);
  begin
    ATo := LToTemplate;
    AMessage := LMessageTemplate;
    if Assigned(ARecord) then
    begin
      ARecord.ExpandExpression(ATo);
      ARecord.ExpandExpression(AMessage);
    end;
    ATo := Trim(ATo);
  end;

  procedure SendOne(const ARecord: TKViewTableRecord);
  var
    LTo, LMessage: string;
  begin
    Expand(ARecord, LTo, LMessage);
    if LTo = '' then
    begin
      Inc(LSkipped);
      Exit;
    end;
    try
      LProvider.Send(LTo, LMessage);
      Inc(LSent);
    except
      on E: EKXSMSError do
      begin
        Inc(LFailed);
        if LFirstError = '' then
          LFirstError := E.Message;
      end;
    end;
  end;

  procedure SendSelected;
  var
    LTo, LMessage: string;
  begin
    if not Assigned(ServerRecord) then
      raise EKXSMSError.Create(_('No record selected.'), KX_SMS_ERR_LOCAL, True);
    Expand(ServerRecord, LTo, LMessage);
    if LTo = '' then
      raise EKXSMSError.Create(_('The record has no phone number.'), KX_SMS_ERR_LOCAL, True);
    // A single message: its error is shown as it is.
    LProvider.Send(LTo, LMessage);
    if LDryRun then
      TKWebApplication.Current.Toast(_('SMS processed in test mode (DryRun): nothing was sent.'))
    else
      TKWebApplication.Current.Toast(_('SMS sent successfully.'));
  end;

begin
  inherited;
  LAccountName := Account;
  LToTemplate := &To;
  LMessageTemplate := Message;
  if LToTemplate = '' then
    raise EKXSMSError.Create(_('SendSMS: the tool does not say where the number is (To).'),
      KX_SMS_ERR_LOCAL, True);

  LProvider := TKXSMSProviderRegistry.CreateProvider(LAccountName, TKXSMS.AccountNode(LAccountName));
  try
    LDryRun := LProvider.Config.DryRun;
    if RequireSelection then
      SendSelected
    else
    begin
      LSent := 0;
      LSkipped := 0;
      LFailed := 0;
      LFirstError := '';
      if Assigned(ServerStore) then
        for I := 0 to ServerStore.RecordCount - 1 do
          SendOne(ServerStore.Records[I]);
      if LFailed > 0 then
        TKWebApplication.Current.Toast(Format(
          _('SMS sent: %d; without a number: %d; not sent: %d (%s).'),
          [LSent, LSkipped, LFailed, LFirstError]))
      else if LDryRun then
        TKWebApplication.Current.Toast(Format(
          _('SMS processed in test mode (DryRun): %d; without a number: %d. Nothing was sent.'),
          [LSent, LSkipped]))
      else
        TKWebApplication.Current.Toast(Format(_('SMS sent: %d; without a number: %d.'),
          [LSent, LSkipped]));
    end;
  finally
    FreeAndNil(LProvider);
  end;
end;

class function TSendSMSToolController.GetDefaultImageName: string;
begin
  Result := 'sms';
end;

initialization
  TKXControllerRegistry.Instance.RegisterClass('SendSMS', TSendSMSToolController);

finalization
  TKXControllerRegistry.Instance.UnregisterClass('SendSMS');

end.
