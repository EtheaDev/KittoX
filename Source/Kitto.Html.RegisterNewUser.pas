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
///  KittoX RegisterNewUser controller: the self-registration dialog opened by
///  the link of the login page. User name, e-mail address and the extra
///  fields of the view; posts to kx/registernewuser, which calls
///  TKAuthenticator.RegisterNewUser. The password is not chosen here: a
///  provisional one is sent to the e-mail address.
///  <example>
///   # Views/RegisterNewUser.yaml
///   DisplayLabel: _(New user registration)
///   ACName:
///   Controller: RegisterNewUser
///     ExtraFields:
///       FullName: _(Name and surname)
///         Required: True
///         Hint: _(As written on the contract)
///       PrivacyConsent: _(I have read the privacy policy)
///         Type: Checkbox
///         Required: True
///  </example>
/// </summary>
unit Kitto.Html.RegisterNewUser;

{$I Kitto.Defines.inc}

interface

uses
  EF.YAML.Attributes,
  Kitto.Html.ResetPassword;

type
  {$RTTI EXPLICIT PROPERTIES([vcPublic])}
  /// <summary>
  ///  Self-registration dialog. Registered as controller type
  ///  'RegisterNewUser'.
  /// </summary>
  TKXRegisterNewUserController = class(TKXResetPasswordController)
  strict private
    function GetExtraFields: string;
  strict protected
    procedure DoDisplay; override;
    function GetHintCount: Integer; override;
    function RenderFormBody: string; override;
    function RenderFormButtons: string; override;
    function GetFormId: string; override;
    function GetFormAction: string; override;
  public
    /// <summary>RTTI carrier for the ExtraFields node: each child is a field,
    /// named as the parameter it fills in RegisterNewUserCommandText, with
    /// the label as value and the sub-nodes Type and Required.</summary>
    [YamlNode('ExtraFields', 'More fields of the registration: name = parameter of RegisterNewUserCommandText, value = label; sub-nodes Type (Text, Email, Checkbox), Required and Hint')]
    property ExtraFields: string read GetExtraFields;
  end;

implementation

uses
  System.SysUtils,
  System.NetEncoding,
  EF.Tree,
  EF.Localization,
  Kitto.Html.Utils,
  Kitto.Html.Controller;

{ TKXRegisterNewUserController }

function TKXRegisterNewUserController.GetExtraFields: string;
begin
  Result := Config.GetString('ExtraFields');
end;

procedure TKXRegisterNewUserController.DoDisplay;
var
  LExtraFields: TEFNode;
begin
  inherited;
  // A row more for each extra field.
  LExtraFields := Config.FindNode('ExtraFields');
  if Assigned(LExtraFields) and (Height > 0) then
    Height := Height + 45 * LExtraFields.ChildCount;
end;

function TKXRegisterNewUserController.GetHintCount: Integer;
var
  LExtraFields: TEFNode;
  I: Integer;
begin
  Result := inherited GetHintCount;
  LExtraFields := Config.FindNode('ExtraFields');
  if Assigned(LExtraFields) then
    for I := 0 to LExtraFields.ChildCount - 1 do
      if LExtraFields.Children[I].GetString('Hint') <> '' then
        Inc(Result);
end;

function TKXRegisterNewUserController.GetFormId: string;
begin
  Result := 'kx-register-form';
end;

function TKXRegisterNewUserController.GetFormAction: string;
begin
  Result := 'kx/registernewuser';
end;

function TKXRegisterNewUserController.RenderFormBody: string;
var
  LExtraFields, LField: TEFNode;
  LType, LLabel, LId, LRequired, LLabelStyleAttr: string;
  I: Integer;
begin
  Result := inherited RenderFormBody;
  LExtraFields := Config.FindNode('ExtraFields');
  if not Assigned(LExtraFields) or (LExtraFields.ChildCount = 0) then
    Exit;
  LLabelStyleAttr := Format(' style="min-width: %dpx; width: %0:dpx;"', [LabelWidth]);
  // Inside the block of the inherited fields, for the same spacing.
  Assert(Result.EndsWith('</div>'), Result);
  SetLength(Result, Length(Result) - Length('</div>'));
  for I := 0 to LExtraFields.ChildCount - 1 do
  begin
    LField := LExtraFields.Children[I];
    LType := LField.GetString('Type', 'Text');
    LLabel := _(LField.AsString);
    if LLabel = '' then
      LLabel := LField.Name;
    LId := 'kx-rg-' + LowerCase(LField.Name);
    if LField.GetBoolean('Required') then
      LRequired := ' required'
    else
      LRequired := '';
    if SameText(LType, 'Checkbox') then
      Result := Result +
        '<div class="kx-login-field-row kx-register-check">' +
          '<label for="' + LId + '">' +
            '<input type="checkbox" id="' + LId + '" name="' + TNetEncoding.HTML.Encode(LField.Name) + '"' + LRequired + '> ' +
            TNetEncoding.HTML.Encode(LLabel) +
          '</label>' +
        '</div>' +
        RenderFieldHint(LField.GetString('Hint'))
    else
    begin
      if SameText(LType, 'Email') then
        LType := 'email'
      else
        LType := 'text';
      Result := Result +
        '<div class="kx-login-field-row">' +
          '<label class="kx-login-field-label" for="' + LId + '"' + LLabelStyleAttr + '>' +
            TNetEncoding.HTML.Encode(LLabel) + '</label>' +
          '<input type="' + LType + '" id="' + LId + '" name="' + TNetEncoding.HTML.Encode(LField.Name) + '"' +
            ' class="kx-login-field-input"' + LRequired + '>' +
        '</div>' +
        RenderFieldHint(LField.GetString('Hint'));
    end;
  end;
  Result := Result + '</div>';
end;

function TKXRegisterNewUserController.RenderFormButtons: string;
begin
  Result :=
    '<div id="kx-rp-status" class="kx-login-status">' +
      '<div class="kx-login-indicator htmx-indicator">' +
        '<span class="kx-login-spinner"></span>' +
        TNetEncoding.HTML.Encode(_('Registering...')) +
      '</div>' +
    '</div>' +
    '<button type="submit" class="kx-login-button" id="kx-rp-btn" disabled>' +
      GetIconHTML('person_add', isLarge, 'kx-rp-button-icon') +
      TNetEncoding.HTML.Encode(_('Register')) +
    '</button>';
end;

initialization
  TKXControllerRegistry.Instance.RegisterClass('RegisterNewUser', TKXRegisterNewUserController);

finalization
  TKXControllerRegistry.Instance.UnregisterClass('RegisterNewUser');

end.
