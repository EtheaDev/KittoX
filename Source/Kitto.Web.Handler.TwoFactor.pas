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
///  The endpoint of the two-factor dialog (Kitto.Html.TwoFactor):
///  POST kx/twofactor with Action (enable, codes, disable) and Code.
/// </summary>
unit Kitto.Web.Handler.TwoFactor;

{$I Kitto.Defines.inc}

interface

uses
  Kitto.Web.Routing.Attributes;

type
  {$RTTI EXPLICIT METHODS([vcPublic, vcPublished]) PROPERTIES([vcPublic, vcPublished])}
  /// <summary>
  ///  Handles the two-factor dialog. Subclass and register as an override to
  ///  change a step (e.g. RenderRecoveryCodes).
  /// </summary>
  [TKXPath('/kx')]
  TKXTwoFactorHandler = class
  protected
    /// <summary>The message that shows the new recovery codes, once.</summary>
    procedure RenderRecoveryCodes(const ACodes: TArray<string>; const AReloadHome: Boolean); virtual;
    /// <summary>An informational message; OK closes the dialog.</summary>
    procedure RenderInfo(const AMessage: string); virtual;
    /// <summary>An error inside the dialog's status line.</summary>
    procedure RenderError(const AMessage: string); virtual;
  public
    /// <summary>
    ///  POST fields: Action (enable | codes | disable), Code. [TKXAnonymous]
    ///  like kx/changepassword, so that the dialog imposed by
    ///  Auth/TwoFactor: Required can post to it, but it requires an
    ///  authenticated session itself.
    /// </summary>
    [TKXPath('/twofactor')] [TKXPOST] [TKXAnonymous]
    procedure HandleTwoFactor; virtual;
  end;

implementation

uses
  System.SysUtils,
  System.NetEncoding,
  System.DateUtils,
  System.SyncObjs,
  System.Generics.Collections,
  EF.Localization,
  Kitto.Auth,
  Kitto.Auth.TOTP,
  Kitto.Web.Application,
  Kitto.Web.Session,
  Kitto.Web.Request,
  Kitto.Web.Response,
  Kitto.Web.Routing.Registry,
  Kitto.Html.Utils;

const
  // Wrong codes allowed per user in the window: a stolen session must not be
  // able to try codes until one turns the factor off.
  MAX_WRONG_CODES = 5;
  WRONG_CODES_WINDOW_MINUTES = 15;

type
  TKXWrongCodes = record
    Count: Integer;
    Start: TDateTime;
  end;

var
  FWrongCodes: TDictionary<string, TKXWrongCodes>;
  FWrongCodesLock: TCriticalSection;

function TooManyWrongCodes(const AUserName: string): Boolean;
var
  LEntry: TKXWrongCodes;
begin
  FWrongCodesLock.Enter;
  try
    Result := FWrongCodes.TryGetValue(LowerCase(AUserName), LEntry)
      and (MinutesBetween(Now, LEntry.Start) < WRONG_CODES_WINDOW_MINUTES)
      and (LEntry.Count >= MAX_WRONG_CODES);
  finally
    FWrongCodesLock.Leave;
  end;
end;

procedure CountWrongCode(const AUserName: string);
var
  LEntry: TKXWrongCodes;
begin
  FWrongCodesLock.Enter;
  try
    if not FWrongCodes.TryGetValue(LowerCase(AUserName), LEntry)
      or (MinutesBetween(Now, LEntry.Start) >= WRONG_CODES_WINDOW_MINUTES) then
    begin
      LEntry.Count := 0;
      LEntry.Start := Now;
    end;
    Inc(LEntry.Count);
    FWrongCodes.AddOrSetValue(LowerCase(AUserName), LEntry);
  finally
    FWrongCodesLock.Leave;
  end;
end;

procedure ForgetWrongCodes(const AUserName: string);
begin
  FWrongCodesLock.Enter;
  try
    FWrongCodes.Remove(LowerCase(AUserName));
  finally
    FWrongCodesLock.Leave;
  end;
end;

procedure SetTwoFactorEnabledFlag(const AValue: Boolean);
begin
  TKWebSession.Current.LockAuthData;
  try
    TKWebSession.Current.AuthData.SetBoolean('TwoFactorEnabled', AValue);
  finally
    TKWebSession.Current.UnlockAuthData;
  end;
end;

{ TKXTwoFactorHandler }

procedure TKXTwoFactorHandler.RenderError(const AMessage: string);
begin
  TKWebResponse.Current.Items.Clear;
  TKWebResponse.Current.Items.AddHTML(
    '<div class="kx-login-error">' + TNetEncoding.HTML.Encode(AMessage) + '</div>');
end;

const
  // Closes the message and the two-factor dialog behind it.
  CLOSE_DIALOGS_SCRIPT =
    'var f=document.getElementById(''kx-2fa-form'');' +
    'var o=f?f.closest(''.kx-dialog-overlay''):null;if(o)o.remove();' +
    'this.closest(''.kx-msgbox-overlay'').remove();';

procedure TKXTwoFactorHandler.RenderInfo(const AMessage: string);
begin
  TKWebResponse.Current.Items.Clear;
  TKWebResponse.Current.SetCustomHeader('HX-Retarget', 'body');
  TKWebResponse.Current.SetCustomHeader('HX-Reswap', 'beforeend');
  TKWebResponse.Current.Items.AddHTML(KXMessageBoxHTML(_('Two-factor authentication'),
    TNetEncoding.HTML.Encode(AMessage), 'info', CLOSE_DIALOGS_SCRIPT));
end;

procedure TKXTwoFactorHandler.RenderRecoveryCodes(const ACodes: TArray<string>;
  const AReloadHome: Boolean);
var
  LCodes, LOkScript: string;
  I: Integer;
begin
  LCodes := '';
  for I := 0 to High(ACodes) do
    LCodes := LCodes + TNetEncoding.HTML.Encode(ACodes[I]) + sLineBreak;
  if AReloadHome then
    // The step was imposed: on into the application. ReloadingHome (set by
    // the caller) keeps the session across the reload.
    LOkScript := 'window.location.href=''' + TKWebApplication.Current.Path + '/'';'
  else
    LOkScript := CLOSE_DIALOGS_SCRIPT;
  TKWebResponse.Current.Items.Clear;
  TKWebResponse.Current.SetCustomHeader('HX-Retarget', 'body');
  TKWebResponse.Current.SetCustomHeader('HX-Reswap', 'beforeend');
  // Copy in the footer, beside OK: in the body it ended below the fold of a
  // short window.
  TKWebResponse.Current.Items.AddHTML(KXMessageBoxHTML(_('Recovery codes'),
    '<p>' + TNetEncoding.HTML.Encode(_('Keep these codes in a safe place. Each one lets you log in once without the authenticator app, for instance if you lose the phone. They are not shown again.')) +
    '</p><pre class="kx-2fa-codes">' + LCodes + '</pre>', 'info', LOkScript,
    '<button type="button" class="kx-2fa-copy" onclick="navigator.clipboard&&navigator.clipboard.writeText(' +
      'this.closest(''.kx-msgbox-dialog'').querySelector(''.kx-2fa-codes'').textContent)">' +
      TNetEncoding.HTML.Encode(_('Copy')) + '</button>'));
end;

procedure TKXTwoFactorHandler.HandleTwoFactor;
var
  LAuthenticator: TKAuthenticator;
  LUserName, LAction, LCode, LSecret: string;
  LCodes: TArray<string>;
  LImposed: Boolean;
begin
  LAuthenticator := TKWebApplication.Current.Authenticator;
  if not TKWebSession.Current.IsAuthenticated then
  begin
    RenderError(_('You must be logged in.'));
    Exit;
  end;
  if LAuthenticator.TwoFactorMode = tfmNone then
  begin
    RenderError(_('Two-factor authentication is not enabled in this application.'));
    Exit;
  end;
  // The technician's master key does not enrol, renew or remove the user's
  // own factor.
  if LAuthenticator.AuthData.GetBoolean('IsPassepartoutAuthentication') then
  begin
    RenderError(_('Not available when logged in with the passepartout.'));
    Exit;
  end;
  LUserName := LAuthenticator.UserName;
  LAction := LowerCase(TKWebRequest.Current.GetFormField('Action'));
  LCode := Trim(TKWebRequest.Current.GetFormField('Code'));
  if TooManyWrongCodes(LUserName) then
  begin
    RenderError(_('Too many wrong codes. Try again later.'));
    Exit;
  end;

  if LAction = 'enable' then
  begin
    LSecret := TKWebSession.Current.TwoFactorSetupSecret;
    if LSecret = '' then
    begin
      RenderError(_('The setup has expired: close the window and open it again.'));
      Exit;
    end;
    LImposed := LAuthenticator.MustSetupTwoFactor;
    if not LAuthenticator.EnableTwoFactor(LUserName, LSecret, LCode, LCodes) then
    begin
      CountWrongCode(LUserName);
      RenderError(_('Wrong code.'));
      Exit;
    end;
    ForgetWrongCodes(LUserName);
    TKWebSession.Current.TwoFactorSetupSecret := '';
    SetTwoFactorEnabledFlag(True);
    if LImposed then
      TKWebSession.Current.ReloadingHome := True;
    RenderRecoveryCodes(LCodes, LImposed);
  end
  else if (LAction = 'codes') or (LAction = 'disable') then
  begin
    if (LAction = 'disable') and (LAuthenticator.TwoFactorMode = tfmRequired) then
    begin
      RenderError(_('Two-factor authentication is required and cannot be turned off.'));
      Exit;
    end;
    // A code of the app, not a recovery code: whoever holds only a recovery
    // code (no phone) logs in with it and then turns the factor off.
    if not TKTOTP.IsNumericCode(LCode) and (LAction = 'codes') then
    begin
      RenderError(_('Enter the code shown by your authenticator app.'));
      Exit;
    end;
    if not LAuthenticator.VerifySecondFactor(LUserName, LCode) then
    begin
      CountWrongCode(LUserName);
      RenderError(_('Wrong code.'));
      Exit;
    end;
    ForgetWrongCodes(LUserName);
    if LAction = 'codes' then
      RenderRecoveryCodes(LAuthenticator.RenewTwoFactorRecoveryCodes(LUserName), False)
    else
    begin
      LAuthenticator.DisableTwoFactor(LUserName);
      SetTwoFactorEnabledFlag(False);
      RenderInfo(_('Two-factor authentication has been turned off.'));
    end;
  end
  else
    RenderError(_('Unknown action.'));
end;

initialization
  FWrongCodesLock := TCriticalSection.Create;
  FWrongCodes := TDictionary<string, TKXWrongCodes>.Create;
  TKXResourceRegistry.Instance.RegisterResource(TKXTwoFactorHandler);

finalization
  TKXResourceRegistry.Instance.UnregisterResource(TKXTwoFactorHandler);
  FreeAndNil(FWrongCodes);
  FreeAndNil(FWrongCodesLock);

end.
