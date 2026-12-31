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
///  Second authentication factor (Auth/TwoFactor), user interface:
///  TKXTwoFactorSetupController ('TwoFactorSetup') is the dialog where the
///  logged-in user turns the factor on (QR code, key, first code), gets new
///  recovery codes or turns it off; its body is the template
///  TwoFactorSetup.html, which an application overrides as it does Login.html.
///  It posts to kx/twofactor (Kitto.Web.Handler.TwoFactor).
///  TKXResetTwoFactorToolController ('ResetTwoFactor') is the administrator's
///  tool that turns it off for the user of the selected record.
/// </summary>
unit Kitto.Html.TwoFactor;

{$I Kitto.Defines.inc}

interface

uses
  EF.YAML.Attributes,
  Kitto.Html.Base,
  Kitto.Html.Controller,
  Kitto.Html.FormController,
  Kitto.Html.Tools;

type
  {$RTTI EXPLICIT PROPERTIES([vcPublic])}
  /// <summary>
  ///  The dialog of the second factor. Registered as controller type
  ///  'TwoFactorSetup'. Imposed after the login when Auth/TwoFactor is
  ///  Required and the user has not turned it on (view TwoFactorSetup).
  /// </summary>
  TKXTwoFactorSetupController = class(TKXFormController)
  strict private
    FEnabled: Boolean;
    FImposed: Boolean;
    function GetIntroText: string;
    function GetCodeLabel: string;
    function GetLabelWidth: Integer;
  strict protected
    procedure DoDisplay; override;
    function RenderFormBody: string; override;
    function RenderFormButtons: string; override;
    function GetFormId: string; override;
    function GetFormAction: string; override;
    function GetFormTarget: string; override;
    function RenderFormScript: string; override;
  public
    /// <summary>The default display label of the dialog.</summary>
    class function GetDefaultDisplayLabel: string;
    /// <summary>The default icon name.</summary>
    class function GetDefaultImageName: string;
    [YamlNode('IntroText', 'Text above the QR code, when the factor is not active yet')]
    property IntroText: string read GetIntroText;
    [YamlNode('CodeLabel', 'Label of the code field')]
    property CodeLabel: string read GetCodeLabel;
    [YamlNode('LabelWidth', '100', 'Label width in pixels')]
    property LabelWidth: Integer read GetLabelWidth;
  end;

  /// <summary>
  ///  Turns the second factor off for the user of the selected record (a user
  ///  who lost the phone and the recovery codes), who will be asked to turn it
  ///  on again if it is Required. Registered as 'ResetTwoFactor'. The user name
  ///  is read from the field UserNameField (default USER_NAME).
  /// </summary>
  TKXResetTwoFactorToolController = class(TKXDataToolController)
  strict private
    function GetUserNameField: string;
  protected
    procedure ExecuteTool; override;
  public
    /// <summary>The default icon name.</summary>
    class function GetDefaultImageName: string; override;
    [YamlNode('UserNameField', 'USER_NAME', 'Field of the record holding the user name')]
    property UserNameField: string read GetUserNameField;
  end;

implementation

uses
  System.SysUtils,
  System.Rtti,
  System.NetEncoding,
  EF.Localization,
  Kitto.Types,
  Kitto.Auth,
  Kitto.Auth.TOTP,
  Kitto.TemplatePro,
  Kitto.Metadata.DataView,
  Kitto.Web.Application,
  Kitto.Web.Session,
  Kitto.Html.TemplateEngine,
  Kitto.Html.Utils;

{ TKXTwoFactorSetupController }

class function TKXTwoFactorSetupController.GetDefaultDisplayLabel: string;
begin
  Result := _('Two-factor authentication');
end;

class function TKXTwoFactorSetupController.GetDefaultImageName: string;
begin
  Result := 'key';
end;

function TKXTwoFactorSetupController.GetIntroText: string;
begin
  Result := Config.GetString('IntroText');
end;

function TKXTwoFactorSetupController.GetCodeLabel: string;
begin
  Result := Config.GetString('CodeLabel');
end;

function TKXTwoFactorSetupController.GetLabelWidth: Integer;
begin
  Result := Config.GetInteger('LabelWidth', 100);
end;

procedure TKXTwoFactorSetupController.DoDisplay;
var
  LAuthenticator: TKAuthenticator;
begin
  LAuthenticator := TKAuthenticator.Current;
  if LAuthenticator.TwoFactorMode = tfmNone then
    raise EKError.Create(_('Two-factor authentication is not enabled in this application.'));
  if not LAuthenticator.IsAuthenticated then
    raise EKError.Create(_('You must be logged in.'));
  if LAuthenticator.AuthData.GetBoolean('IsPassepartoutAuthentication') then
    raise EKError.Create(_('Not available when logged in with the passepartout.'));
  FImposed := LAuthenticator.MustSetupTwoFactor;
  FEnabled := LAuthenticator.IsTwoFactorEnabledFor(LAuthenticator.UserName);
  inherited;
  // Imposed, it is the whole page: there is nothing behind it to go back to.
  if FImposed then
    AllowClose := False;
  if Width = 0 then
    Width := 460;
end;

function TKXTwoFactorSetupController.GetFormId: string;
begin
  Result := 'kx-2fa-form';
end;

function TKXTwoFactorSetupController.GetFormAction: string;
begin
  Result := 'kx/twofactor';
end;

function TKXTwoFactorSetupController.GetFormTarget: string;
begin
  Result := '#kx-2fa-status';
end;

function TKXTwoFactorSetupController.RenderFormBody: string;
var
  LAuthenticator: TKAuthenticator;
  LTemplatePath: string;
  LSecret, LUri, LQrSvg, LIntro, LStatus, LCodeLabel, LLabelStyleAttr: string;
  LCanDisable: Boolean;
begin
  LAuthenticator := TKAuthenticator.Current;
  LSecret := '';
  LUri := '';
  LQrSvg := '';
  if FEnabled then
  begin
    // No secret travels to the client once the factor is on.
    TKWebSession.Current.TwoFactorSetupSecret := '';
    LStatus := Format(_('Two-factor authentication is active. Recovery codes left: %d.'),
      [LAuthenticator.TwoFactorRecoveryCodeCount(LAuthenticator.UserName)]);
  end
  else
  begin
    // A new secret each time the dialog opens, kept in the session until a
    // code of it confirms it: the client never sends it back.
    LSecret := TKTOTP.GenerateSecret;
    TKWebSession.Current.TwoFactorSetupSecret := LSecret;
    LUri := TKTOTP.BuildURI(LAuthenticator.TwoFactorIssuer, LAuthenticator.UserName, LSecret);
    LQrSvg := TKTOTP.RenderQRCodeSVG(LUri);
  end;
  LIntro := IntroText;
  if LIntro = '' then
    LIntro := _('Scan the QR code with an authenticator app (Google Authenticator, Microsoft Authenticator, FreeOTP...), or type the key in it, then enter the code the app shows.')
  else
    LIntro := _(LIntro);
  LCodeLabel := CodeLabel;
  if LCodeLabel = '' then
    LCodeLabel := _('Code')
  else
    LCodeLabel := _(LCodeLabel);
  LCanDisable := FEnabled and (LAuthenticator.TwoFactorMode <> tfmRequired);
  LLabelStyleAttr := Format(' style="min-width: %dpx; width: %0:dpx;"', [LabelWidth]);

  LTemplatePath := TKXTemplateEngine.Instance.FindTemplatePath(View.PersistentName, 'TwoFactorSetup');
  if LTemplatePath = '' then
    raise EKError.Create(_('Template TwoFactorSetup.html not found.'));
  Result := TKXTemplateEngine.Instance.Render(LTemplatePath,
    procedure(ATemplate: ITProCompiledTemplate)
    begin
      ATemplate.SetData('isEnabled', TValue.From<Boolean>(FEnabled));
      ATemplate.SetData('notEnabled', TValue.From<Boolean>(not FEnabled));
      ATemplate.SetData('isImposed', TValue.From<Boolean>(FImposed));
      ATemplate.SetData('canDisable', TValue.From<Boolean>(LCanDisable));
      ATemplate.SetData('userName', TValue.From<string>(LAuthenticator.UserName));
      ATemplate.SetData('issuer', TValue.From<string>(LAuthenticator.TwoFactorIssuer));
      ATemplate.SetData('introText', TValue.From<string>(LIntro));
      ATemplate.SetData('statusText', TValue.From<string>(LStatus));
      ATemplate.SetData('qrSvg', TValue.From<string>(LQrSvg));
      ATemplate.SetData('otpauthUri', TValue.From<string>(LUri));
      ATemplate.SetData('secretKey', TValue.From<string>(LSecret));
      ATemplate.SetData('secretKeyLabel', TValue.From<string>(_('Key')));
      ATemplate.SetData('codeLabel', TValue.From<string>(LCodeLabel));
      ATemplate.SetData('labelStyleAttr', TValue.From<string>(LLabelStyleAttr));
    end);
end;

function TKXTwoFactorSetupController.RenderFormButtons: string;

  function Button(const AAction, ALabel, AIcon: string): string;
  begin
    Result :=
      '<button type="submit" class="kx-login-button kx-2fa-button" data-action="' + AAction + '">' +
        GetIconHTML(AIcon, isLarge, 'kx-rp-button-icon') +
        TNetEncoding.HTML.Encode(ALabel) +
      '</button>';
  end;

begin
  Result :=
    '<div id="kx-2fa-status" class="kx-login-status">' +
      '<div class="kx-login-indicator htmx-indicator">' +
        '<span class="kx-login-spinner"></span>' +
        TNetEncoding.HTML.Encode(_('Please wait...')) +
      '</div>' +
    '</div>';
  if not FEnabled then
    Result := Result + Button('enable', _('Activate'), 'key')
  else
  begin
    Result := Result + Button('codes', _('New recovery codes'), 'refresh');
    if TKAuthenticator.Current.TwoFactorMode <> tfmRequired then
      Result := Result + Button('disable', _('Turn off'), 'key_off');
  end;
end;

function TKXTwoFactorSetupController.RenderFormScript: string;
begin
  // The clicked button says what to do: copied into the hidden Action field
  // before htmx collects the form.
  Result :=
    '(function() {' +
    '  var f = document.getElementById("kx-2fa-form");' +
    '  if (!f) return;' +
    '  f.querySelectorAll("button[data-action]").forEach(function(b) {' +
    '    b.addEventListener("click", function() {' +
    '      var a = f.querySelector("input[name=Action]");' +
    '      if (a) a.value = b.dataset.action;' +
    '    });' +
    '  });' +
    '  var c = document.getElementById("kx-2fa-code");' +
    '  if (c) c.focus();' +
    '})();';
end;

{ TKXResetTwoFactorToolController }

class function TKXResetTwoFactorToolController.GetDefaultImageName: string;
begin
  Result := 'key';
end;

function TKXResetTwoFactorToolController.GetUserNameField: string;
begin
  Result := Config.GetString('UserNameField', 'USER_NAME');
end;

procedure TKXResetTwoFactorToolController.ExecuteTool;
var
  LUserName: string;
begin
  inherited;
  if TKAuthenticator.Current.TwoFactorMode = tfmNone then
    raise EKError.Create(_('Two-factor authentication is not enabled in this application.'));
  if not Assigned(ServerRecord) then
    raise EKError.Create(_('No record selected.'));
  LUserName := ServerRecord.FieldByName(UserNameField).AsString;
  if LUserName = '' then
    raise EKError.Create(_('The record has no user name.'));
  TKAuthenticator.Current.DisableTwoFactor(LUserName);
  TKWebApplication.Current.Toast(Format(_('Two-factor authentication turned off for %s.'), [LUserName]));
end;

initialization
  TKXControllerRegistry.Instance.RegisterClass('TwoFactorSetup', TKXTwoFactorSetupController);
  TKXControllerRegistry.Instance.RegisterClass('ResetTwoFactor', TKXResetTwoFactorToolController);

finalization
  TKXControllerRegistry.Instance.UnregisterClass('TwoFactorSetup');
  TKXControllerRegistry.Instance.UnregisterClass('ResetTwoFactor');

end.
