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
///  <c>TemporaryPassword</c>: gives the user of the selected record a new
///  provisional password (TKDBAuthenticator.SetTemporaryPassword), to be
///  changed at the next login. DeliveryMode Show shows it once; Email queues
///  it, as a confidential message, to the address of the record.
///  <example>
///   ToolViews:
///     TemporaryPassword:
///       DisplayLabel: _(Provisional password)
///       Controller: TemporaryPassword
///         RequireSelection: True
///         ConfirmationMessage: _(Give the user a new provisional password?)
///         UserNameField: UserName
///         DeliveryMode: Email
///         EmailField: EmailAddress
///  </example>
///  <para>Who may use it is up to the application: the access control of the
///  tool, and CanAssign in a descendant.</para>
/// </summary>
unit Kitto.Tool.TemporaryPassword;

{$I Kitto.Defines.inc}

interface

uses
  EF.YAML.Attributes,
  Kitto.Metadata.DataView,
  Kitto.Html.Tools;

const
  KX_TEMPPWD_SHOW = 'Show';
  KX_TEMPPWD_EMAIL = 'Email';
  /// <summary>The id of the element that shows the password.</summary>
  KX_TEMPPWD_ELEMENT_ID = 'kx-temporary-password';

type
  /// <summary>Registered as 'TemporaryPassword'.</summary>
  TKXTemporaryPasswordToolController = class(TKXDataToolController)
  private
    function GetUserNameField: string;
    function GetDeliveryMode: string;
    function GetEmailField: string;
  strict protected
    procedure ExecuteTool; override;
    /// <summary>False, with AReason, refuses the record: a user the
    /// application does not want to be given a password this way. True by
    /// default.</summary>
    function CanAssign(const ARecord: TKViewTableRecord; out AReason: string): Boolean; virtual;
    /// <summary>The subject of the e-mail (DeliveryMode Email).</summary>
    function GetEmailSubject(const ARecord: TKViewTableRecord): string; virtual;
    /// <summary>The HTML body of the e-mail (DeliveryMode Email).</summary>
    function GetEmailBody(const ARecord: TKViewTableRecord; const AUserName, APassword: string): string; virtual;
  public
    class function GetDefaultImageName: string; override;

    [YamlNode('UserNameField', 'UserName', 'The field of the model with the user name')]
    property UserNameField: string read GetUserNameField;

    [YamlNode('DeliveryMode', 'Show', 'Show: the password is shown once, to be passed on to the user | Email: queued to the user as a confidential message, not shown')]
    [YamlEnumValue('Show', 'Shown once in a box, to be passed on to the user')]
    [YamlEnumValue('Email', 'Queued as a confidential e-mail to the address of EmailField, not shown')]
    property DeliveryMode: string read GetDeliveryMode;

    [YamlNode('EmailField', 'EmailAddress', 'The field of the model with the e-mail address (DeliveryMode: Email)')]
    property EmailField: string read GetEmailField;
  end;

implementation

uses
  System.SysUtils,
  System.NetEncoding,
  EF.DB,
  EF.Localization,
  Kitto.Types,
  Kitto.Config,
  Kitto.Auth,
  Kitto.Auth.DB,
  Kitto.OutboundMessages,
  Kitto.Web.Application,
  Kitto.Html.Controller;

{ TKXTemporaryPasswordToolController }

class function TKXTemporaryPasswordToolController.GetDefaultImageName: string;
begin
  Result := 'password';
end;

function TKXTemporaryPasswordToolController.GetUserNameField: string;
begin
  Result := Config.GetString('UserNameField', 'UserName');
end;

function TKXTemporaryPasswordToolController.GetDeliveryMode: string;
begin
  Result := Config.GetString('DeliveryMode', KX_TEMPPWD_SHOW);
end;

function TKXTemporaryPasswordToolController.GetEmailField: string;
begin
  Result := Config.GetString('EmailField', 'EmailAddress');
end;

function TKXTemporaryPasswordToolController.CanAssign(const ARecord: TKViewTableRecord;
  out AReason: string): Boolean;
begin
  AReason := '';
  Result := True;
end;

function TKXTemporaryPasswordToolController.GetEmailSubject(const ARecord: TKViewTableRecord): string;
begin
  Result := Format(_('Your access to %s'), [_(TKConfig.Instance.AppTitle)]);
end;

function TKXTemporaryPasswordToolController.GetEmailBody(const ARecord: TKViewTableRecord;
  const AUserName, APassword: string): string;
begin
  Result :=
    '<p>' + TNetEncoding.HTML.Encode(Format(_('Your user name is %s and your provisional password is:'), [AUserName])) + '</p>' +
    '<p><b>' + TNetEncoding.HTML.Encode(APassword) + '</b></p>' +
    '<p>' + TNetEncoding.HTML.Encode(_('You will be asked to change it at your first login.')) + '</p>';
end;

procedure TKXTemporaryPasswordToolController.ExecuteTool;
var
  LAuthenticator: TKDBAuthenticator;
  LRecord: TKViewTableRecord;
  LUserName, LEmail, LReason, LPassword: string;
  LDatabase: TEFDBConnection;
  LOutbox: TKXOutbox;
  LMessage: TKXOutboundMessage;
  LByEmail: Boolean;
begin
  inherited;
  if not (TKWebApplication.Current.Authenticator is TKDBAuthenticator) then
    raise EKError.Create(_('The authenticator of the application does not keep passwords in a database.'));
  LAuthenticator := TKDBAuthenticator(TKWebApplication.Current.Authenticator);
  LRecord := ServerRecord;
  if not Assigned(LRecord) then
    raise EKError.Create(_('No record selected.'));
  LUserName := LRecord.FieldByName(UserNameField).AsString;
  if LUserName = '' then
    raise EKError.Create(_('The record has no user name.'));
  if not CanAssign(LRecord, LReason) then
  begin
    if LReason = '' then
      LReason := _('A provisional password cannot be given to this user.');
    ShowError(LReason);
    Exit;
  end;

  LByEmail := SameText(DeliveryMode, KX_TEMPPWD_EMAIL);
  if LByEmail then
  begin
    LEmail := Trim(LRecord.FieldByName(EmailField).AsString);
    if LEmail = '' then
    begin
      // Said before anything is written: the password stays as it was.
      ShowError(_('The user has no e-mail address: the password was not changed.'));
      Exit;
    end;
  end;

  LDatabase := LAuthenticator.GetDatabase;
  LDatabase.StartTransaction;
  try
    LPassword := LAuthenticator.SetTemporaryPassword(LUserName, LDatabase);
    if LByEmail then
    begin
      // Queued in the same transaction: no message, no new password.
      LMessage := TKXOutboundMessage.Email(LEmail, GetEmailSubject(LRecord),
        GetEmailBody(LRecord, LUserName, LPassword));
      LMessage.MessageType := 'TemporaryPassword';
      LMessage.ReferenceId := LUserName;
      LMessage.IsConfidential := True;
      LOutbox := TKXOutbox.Create(LDatabase, TKXOutboxSettings.FromConfig);
      try
        LOutbox.Enqueue(LMessage);
      finally
        FreeAndNil(LOutbox);
      end;
    end;
    LDatabase.CommitTransaction;
  except
    LDatabase.RollbackTransaction;
    raise;
  end;

  if LByEmail then
  begin
    TKXOutbox.WakeUp;
    ShowMessage(Format(_('The provisional password of %s was sent to %s.'), [LUserName, LEmail]));
  end
  else
    ShowMessage(Format(_('The provisional password of %s is:'), [LUserName]), '',
      '<p class="kx-temporary-password" id="' + KX_TEMPPWD_ELEMENT_ID + '">' +
        TNetEncoding.HTML.Encode(LPassword) + '</p>' +
      '<p class="kx-msgbox-text">' +
        TNetEncoding.HTML.Encode(_('Pass it on to the user: it will have to be changed at the first login, and it will not be shown again.')) +
      '</p>');
end;

initialization
  TKXControllerRegistry.Instance.RegisterClass('TemporaryPassword', TKXTemporaryPasswordToolController);

finalization
  TKXControllerRegistry.Instance.UnregisterClass('TemporaryPassword');

end.
