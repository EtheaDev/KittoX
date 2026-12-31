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
///   Self-contained attribute-based handler for the authentication family
///   (Sprint E.1.d of the routing refactor): login, reset-password,
///   change-password and logout. Replaces the delegating handler that used to
///   live in Kitto.Html.Login and call TKWebApplication.HandleKX*Request.
///
///   The endpoints are [TKXAnonymous] (reachable without prior authentication)
///   and the orchestration is split into virtual hooks so an application can
///   override individual steps by deriving from TKXAuthHandlerBase — e.g. to
///   accept an identity minted by a host web app instead of the built-in login.
///
///   The login PAGE (GET '/') is still served by TKWebApplication.Home; this
///   unit only handles the POST/action endpoints under /kx.
/// </summary>
unit Kitto.Web.Handler.Auth;

{$I Kitto.Defines.inc}

interface

uses
  EF.Tree,
  Kitto.Web.Routing.Attributes;

type
  {$RTTI EXPLICIT METHODS([vcPublic, vcPublished]) PROPERTIES([vcPublic, vcPublished])}
  /// <summary>
  ///   Default auth handler. Register in the resource registry; applications
  ///   override behaviour by subclassing and overriding a hook (or a whole
  ///   endpoint method).
  /// </summary>
  [TKXPath('/kx')]
  TKXAuthHandlerBase = class
  protected
    /// <summary>Populates the auth data node from the POST form (UserName /
    /// Password). Override to source credentials elsewhere.</summary>
    procedure BuildAuthData(const AAuthData: TEFNode); virtual;
    /// <summary>Runs after a successful Authenticate: persists the chosen
    /// database cookie, declares the %Auth:* macros and emits the success
    /// marker the login form's JS reacts to.</summary>
    procedure AfterAuthenticateOK(const ADatabaseName: string); virtual;
    /// <summary>True when the request carries X-KittoX: true, i.e. comes from
    /// the single-page client. A native form submission does not.</summary>
    function IsSPARequest: Boolean;
    /// <summary>Runs after a failed Authenticate: emits the "invalid login"
    /// fragment.</summary>
    procedure AfterAuthenticateFail; virtual;
    /// <summary>Runs when the password matched and the user has a second
    /// factor but posted no code: emits the marker that turns the login form
    /// to its second step. Not counted as a failure.</summary>
    procedure AfterSecondFactorRequired; virtual;
    /// <summary>Performs the actual password reset (default: delegates to the
    /// authenticator). Override to plug a custom reset/e-mail flow.</summary>
    procedure ResetPasswordEmail(const AParams: TEFNode); virtual;
    /// <summary>Performs the registration (default: delegates to the
    /// authenticator).</summary>
    procedure RegisterNewUser(const AParams: TEFNode); virtual;
  public
    /// POST form fields: UserName, Password, Language, DatabaseName, and
    /// OtpCode in the second step of a login with a second factor.
    [TKXPath('/login')] [TKXPOST] [TKXAnonymous]
    procedure HandleLogin; virtual;
    /// <summary>POST form fields: UserName, EmailAddress. Triggers a password
    /// reset for the matching user and shows a confirmation (or error) dialog.</summary>
    [TKXPath('/resetpassword')] [TKXPOST] [TKXAnonymous]
    procedure HandleResetPassword; virtual;
    /// <summary>POST form fields: UserName, EmailAddress and the ExtraFields
    /// of the view RegisterNewUser (no other field is read). Registers the
    /// user and answers the same way whatever happened, except for a refusal
    /// of the application (EKRegistrationRefused), which is shown.</summary>
    [TKXPath('/registernewuser')] [TKXPOST] [TKXAnonymous]
    procedure HandleRegisterNewUser; virtual;
    /// <summary>POST form fields: OldPassword, NewPassword, ConfirmNewPassword.
    /// Validates and applies the new password, then logs out and redirects to
    /// the login page.</summary>
    [TKXPath('/changepassword')] [TKXPOST] [TKXAnonymous]
    procedure HandleChangePassword; virtual;
    /// Ends the current session. Canonical endpoint the menu renderers post to
    /// (see GetMenuActionVerb). POST only: a cross-site GET (a link or an <img>)
    /// must not be able to log the user out (logout-CSRF).
    [TKXPath('/logout')] [TKXPOST] [TKXAnonymous]
    procedure HandleLogout; virtual;
    /// <summary>Announces a page reload issued by the application, so that the
    /// root does not end the session when it serves the reloaded page.
    /// Counterpart of /logout: that one drops the credential, this one keeps it
    /// across a reload the user did not ask for.
    ///
    /// Reaching the root drops the credential on purpose, so that a fresh page
    /// load starts from the login. Server-side paths that send the user back to
    /// the home raise ReloadingHome themselves; a reload started from the
    /// browser cannot, because by the time it reaches the root there is no
    /// earlier request in which to raise it. This endpoint is that earlier
    /// request: the client POSTs here and only then calls location.reload().
    /// It backs the [Reset] / [Retry] buttons of the standard error dialog
    /// (kxReloadApp in kxgrid.js), which reload to recover from a transient
    /// failure on a session that is still valid.
    ///
    /// It grants nothing: the flag is raised only for an already authenticated
    /// session and merely stops a valid credential from being dropped. It is
    /// one-shot, cleared by ServeHomePage, so a second reload — the user
    /// pressing F5 — signs out as it should. [TKXAnonymous] so the call never
    /// fails on the login page, where the same dialog can appear.</summary>
    [TKXPath('/reloadhome')] [TKXPOST] [TKXAnonymous]
    procedure HandleReloadHome; virtual;
  end;

implementation

uses
  System.SysUtils,
  System.NetEncoding,
  System.DateUtils,
  System.SyncObjs,
  System.Generics.Collections,
  EF.Localization,
  EF.Logger,
  System.StrUtils,
  EF.StrUtils,
  Kitto.Types,
  Kitto.Auth,
  Kitto.Config,
  Kitto.Metadata.Views,
  Kitto.Web.Application,
  Kitto.Web.Session,
  Kitto.Web.Request,
  Kitto.Web.Response,
  Kitto.Web.Routing.Registry;

type
  // How often something happened for a key, in a window that starts at the
  // first time and lasts WindowSeconds.
  TKXAttempts = record
    Count: Integer;
    Start: TDateTime;
    WindowSeconds: Integer;
  end;

var
  // Single-instance throttles of the login and of the password reset. Guarded
  // by their own lock; pruned at every use, so they cannot grow without bound.
  FAttempts: TDictionary<string, TKXAttempts>;
  FAttemptsLock: TCriticalSection;

const
  // Password reset: a reset overwrites the password and raises
  // MUST_CHANGE_PASSWORD, so an anonymous caller who could ask again and again
  // would keep a user locked out and flood them with e-mail. One per (user,
  // e-mail) and one per user a minute, ten per client address in ten minutes.
  RESET_COOLDOWN_SECONDS = 60;
  RESET_IP_MAX = 10;
  RESET_IP_WINDOW_SECONDS = 600;
  // Login: failures allowed per user from one address, and per address, in
  // the window, before the next attempts are refused without being checked.
  // Not per user alone: anyone could then keep a user out. Overridable in
  // Config.yaml under Auth (MaxLoginFailures, MaxLoginFailuresPerAddress,
  // LoginFailureWindowMinutes; 0 = no limit).
  LOGIN_MAX_FAILURES = 5;
  LOGIN_IP_MAX_FAILURES = 50;
  LOGIN_WINDOW_MINUTES = 15;

procedure PruneAttemptsLocked(const ANow: TDateTime);
var
  LPair: TPair<string, TKXAttempts>;
  LStale: TArray<string>;
  LKey: string;
begin
  LStale := [];
  for LPair in FAttempts do
    if SecondsBetween(ANow, LPair.Value.Start) >= LPair.Value.WindowSeconds then
      LStale := LStale + [LPair.Key];
  for LKey in LStale do
    FAttempts.Remove(LKey);
end;

// True when AKey already counts AMax times in its window (AMax <= 0: never).
function AttemptsExceeded(const AKey: string; const AMax: Integer): Boolean;
var
  LAttempts: TKXAttempts;
begin
  if AMax <= 0 then
    Exit(False);
  FAttemptsLock.Enter;
  try
    PruneAttemptsLocked(Now);
    Result := FAttempts.TryGetValue(AKey, LAttempts) and (LAttempts.Count >= AMax);
  finally
    FAttemptsLock.Leave;
  end;
end;

procedure CountAttempt(const AKey: string; const AWindowSeconds: Integer);
var
  LAttempts: TKXAttempts;
begin
  FAttemptsLock.Enter;
  try
    if not FAttempts.TryGetValue(AKey, LAttempts) then
    begin
      LAttempts.Count := 0;
      LAttempts.Start := Now;
      LAttempts.WindowSeconds := AWindowSeconds;
    end;
    Inc(LAttempts.Count);
    FAttempts.AddOrSetValue(AKey, LAttempts);
  finally
    FAttemptsLock.Leave;
  end;
end;

procedure ForgetAttempts(const AKey: string);
begin
  FAttemptsLock.Enter;
  try
    FAttempts.Remove(AKey);
  finally
    FAttemptsLock.Leave;
  end;
end;

function ClientAddressKey: string;
begin
  Result := TKWebRequest.Current.RemoteAddr;
end;

const
  COOKIE_DB_LIFETIME_DAYS = 30;

{ TKXAuthHandlerBase }

procedure TKXAuthHandlerBase.BuildAuthData(const AAuthData: TEFNode);
var
  LUserName, LPassword, LOtpCode: string;
begin
  // Credentials are read from the POST body only (GetFormField), never from the
  // query string. GetField would fall back to the query, so
  // POST /kx/login?UserName=..&Password=.. with an empty body used to
  // authenticate, spilling the password into proxy/IIS/Apache access logs.
  LUserName := TKWebRequest.Current.GetFormField('UserName');
  LPassword := TKWebRequest.Current.GetFormField('Password');
  if LUserName <> '' then
    AAuthData.SetString('UserName', LUserName);
  if LPassword <> '' then
    AAuthData.SetString('Password', LPassword);
  // The second-factor code, posted with the credentials in the second step.
  LOtpCode := TKWebRequest.Current.GetFormField('OtpCode');
  if LOtpCode <> '' then
    AAuthData.SetString('OtpCode', LOtpCode);
end;

procedure TKXAuthHandlerBase.AfterAuthenticateOK(const ADatabaseName: string);
var
  LApp: TKWebApplication;
begin
  LApp := TKWebApplication.Current;

  // Persist the chosen environment as a cookie so the next visit pre-selects
  // the same database (30 days). Skipped when the authenticator carries its own
  // session-bound state (Auth: JWT ships the database in the 'db' claim), to
  // avoid a parallel kx_db cookie.
  if (ADatabaseName <> '')
    and not LApp.Authenticator.IsJWTEnabled then
    TKWebResponse.Current.SetCookie('kx_db', ADatabaseName,
      Now + COOKIE_DB_LIFETIME_DAYS);

  // Expose the active database to macro consumers (%Auth:DatabaseName% /
  // %Auth:Environment%), matching the StatusBar / login combo label.
  LApp.DeclareDatabaseMacros(TKWebSession.Current.AuthData);

  // Prevent Home from calling Logout on the next (redirect) request.
  TKWebSession.Current.ReloadingHome := True;

  // Native form submission (no X-KittoX): there is no HTMX swap to interpret
  // the hidden marker below, so the browser would render it as the whole page.
  // Redirect instead. 303, not 302: after a POST it makes the browser follow
  // with a GET, so the address bar ends on the app root, not on kx/login.
  if not IsSPARequest then
  begin
    TKWebResponse.Current.Items.Clear;
    TKWebResponse.Current.StatusCode := 303;
    TKWebResponse.Current.SetCustomHeader('Location', LApp.Path + '/');
    Exit;
  end;

  // Success: hidden marker with the redirect URL; the login form's JS detects
  // it after the HTMX swap and performs the redirect. (We don't use HX-Redirect
  // because WebBroker formats custom headers as Name=Value instead of Name: Value.)
  TKWebResponse.Current.Items.Clear;
  TKWebResponse.Current.Items.AddHTML(
    '<div id="kx-login-success" data-redirect="' + LApp.Path + '/" style="display:none"></div>');
end;

procedure TKXAuthHandlerBase.AfterSecondFactorRequired;
begin
  TKWebResponse.Current.Items.Clear;
  // A native submission cannot show the second step: back to the login.
  if not IsSPARequest then
  begin
    TKWebResponse.Current.StatusCode := 303;
    TKWebResponse.Current.SetCustomHeader('Location',
      TKWebApplication.Current.Path + '/');
    Exit;
  end;
  // The marker the login script reacts to (hides the credential rows, shows
  // the code); the user is not authenticated yet.
  TKWebResponse.Current.Items.AddHTML(
    '<div id="kx-login-otp-required" class="kx-login-info">' +
      TNetEncoding.HTML.Encode(_('Enter the authentication code.')) +
    '</div>');
end;

procedure TKXAuthHandlerBase.AfterAuthenticateFail;
begin
  TKWebResponse.Current.Items.Clear;
  // Native submission (see AfterAuthenticateOK): the error fragment would be
  // rendered as the whole page. Back to the root, which shows the login again.
  if not IsSPARequest then
  begin
    TKWebResponse.Current.StatusCode := 303;
    TKWebResponse.Current.SetCustomHeader('Location',
      TKWebApplication.Current.Path + '/');
    Exit;
  end;

  TKWebResponse.Current.Items.AddHTML(
    '<div class="kx-login-error">' +
      TNetEncoding.HTML.Encode(_('Invalid login.')) +
    '</div>');
end;

function TKXAuthHandlerBase.IsSPARequest: Boolean;
begin
  // Same marker the navigation guard keys on: every SPA call carries it, a
  // native form submission does not.
  Result := SameText(TKWebRequest.Current.GetHeaderField('X-KittoX'), 'true');
end;

procedure TKXAuthHandlerBase.HandleLogin;
var
  LApp: TKWebApplication;
  LAuthData: TEFNode;
  LLanguage, LDatabaseName: string;
  LUserKey, LAddressKey: string;
  LMaxFailures, LMaxPerAddress, LWindow: Integer;
begin
  LApp := TKWebApplication.Current;

  // Always regenerate the session ID at login: recovers transparently from a
  // stale session cookie (server restarted / timed out) and hardens against
  // session fixation (the ID changes after successful authentication).
  TKWebSession.Current.RegenerateId;

  // Reset any previously selected database environment. A stale kx_db cookie
  // from another app (or a removed Databases entry) would make DatabaseFor look
  // up a non-existent name and crash. Re-set below only if the user picks one.
  TKWebSession.Current.DatabaseName := '';
  TKWebResponse.Current.SetCookie('kx_db', '', Now - 1);

  LLanguage := TKWebRequest.Current.GetField('Language');
  LDatabaseName := TKWebRequest.Current.GetField('DatabaseName');

  if LLanguage <> '' then
  begin
    TKWebSession.Current.ReloadingHome := True;
    TKWebSession.Current.Language := LLanguage;
  end;

  // Apply the chosen database BEFORE authenticating, so the auth query (to
  // KITTO_USERS via TKConfig.Database) is routed to the picked database.
  if LDatabaseName <> '' then
    TKWebSession.Current.DatabaseName := LDatabaseName;

  LAuthData := TEFNode.Create;
  try
    LApp.Authenticator.DefineAuthData(LAuthData);
    BuildAuthData(LAuthData);
    // Too many failures for this user from this address, or from this address
    // at all: refused without checking, with the answer of a wrong password,
    // so that guessing gets nowhere and nothing tells a locked name apart.
    LMaxFailures := TKConfig.Instance.Config.GetInteger('Auth/MaxLoginFailures', LOGIN_MAX_FAILURES);
    LMaxPerAddress := TKConfig.Instance.Config.GetInteger('Auth/MaxLoginFailuresPerAddress', LOGIN_IP_MAX_FAILURES);
    LWindow := 60 * TKConfig.Instance.Config.GetInteger('Auth/LoginFailureWindowMinutes', LOGIN_WINDOW_MINUTES);
    LUserKey := 'lu:' + LowerCase(Trim(TKWebRequest.Current.GetField('UserName'))) + '|' + ClientAddressKey;
    LAddressKey := 'la:' + ClientAddressKey;
    if AttemptsExceeded(LUserKey, LMaxFailures) or AttemptsExceeded(LAddressKey, LMaxPerAddress) then
    begin
      TEFLogger.Instance.LogFmt('Login refused without checking: too many failures for user %s from %s.',
        [TKWebRequest.Current.GetField('UserName'), ClientAddressKey], TEFLogger.LOG_ALWAYS);
      AfterAuthenticateFail;
    end
    else if LApp.Authenticator.Authenticate(LAuthData) then
    begin
      ForgetAttempts(LUserKey);
      AfterAuthenticateOK(LDatabaseName);
    end
    else if LAuthData.GetBoolean('SecondFactorRequired') then
      AfterSecondFactorRequired
    else
    begin
      CountAttempt(LUserKey, LWindow);
      CountAttempt(LAddressKey, LWindow);
      AfterAuthenticateFail;
    end;
  finally
    LAuthData.Free;
  end;
end;

procedure TKXAuthHandlerBase.ResetPasswordEmail(const AParams: TEFNode);
begin
  TKWebApplication.Current.Authenticator.ResetPassword(AParams);
end;

procedure TKXAuthHandlerBase.HandleResetPassword;
var
  LParams: TEFNode;
  LUserName, LEmailAddress, LKey: string;
begin
  LUserName := TKWebRequest.Current.GetField('UserName');
  LEmailAddress := TKWebRequest.Current.GetField('EmailAddress');

  // The response is deliberately the SAME whether the (user, e-mail) pair
  // matched, did not match, was throttled, or the send failed. Telling them
  // apart let an anonymous caller enumerate which pairs exist, and — since a
  // match overwrites the password and raises MUST_CHANGE_PASSWORD — keep a known
  // user locked out (and flood them with mail) by asking over and over. The
  // real outcome goes only to the log.
  LKey := LowerCase(Trim(LUserName) + '|' + Trim(LEmailAddress));

  LParams := TEFNode.Create;
  try
    LParams.SetString('UserName', LUserName);
    LParams.SetString('EmailAddress', LEmailAddress);
    // One per (user, e-mail) and per user a minute, a few per address.
    // The per-user count starts only after a reset that took place: counting
    // the failed ones too let anyone who knows a user name keep the owner
    // from resetting, by asking with a wrong e-mail once a minute.
    if AttemptsExceeded('rp:' + LKey, 1) or
       AttemptsExceeded('ru:' + LowerCase(Trim(LUserName)), 1) or
       AttemptsExceeded('ri:' + ClientAddressKey, RESET_IP_MAX) then
      TEFLogger.Instance.LogFmt('Reset password throttled for user %s.',
        [LUserName], TEFLogger.LOG_MEDIUM)
    else
      try
        CountAttempt('rp:' + LKey, RESET_COOLDOWN_SECONDS);
        CountAttempt('ri:' + ClientAddressKey, RESET_IP_WINDOW_SECONDS);
        ResetPasswordEmail(LParams);
        CountAttempt('ru:' + LowerCase(Trim(LUserName)), RESET_COOLDOWN_SECONDS);
      except
        on E: Exception do
          // Includes the "user name and e-mail not found" case: logged, never
          // shown, so it cannot be used to probe for existing accounts.
          TEFLogger.Instance.LogFmt('Reset password for user %s did not complete: %s',
            [LUserName, E.Message], TEFLogger.LOG_MEDIUM);
      end;
  finally
    LParams.Free;
  end;

  // The single, neutral confirmation. OK also closes the ResetPassword overlay
  // behind it.
  TKWebResponse.Current.Items.Clear;
  TKWebResponse.Current.SetCustomHeader('HX-Retarget', 'body');
  TKWebResponse.Current.SetCustomHeader('HX-Reswap', 'beforeend');
  TKWebResponse.Current.Items.AddHTML(
    '<div class="kx-msgbox-overlay" onclick="this.remove()">' +
      '<div class="kx-msgbox-dialog" onclick="event.stopPropagation()">' +
        '<div class="kx-msgbox-header kx-msgbox-info">' +
          '<div class="kx-msgbox-icon kx-msgbox-icon-info"></div>' +
          '<span>' + _('Reset Password') + '</span>' +
        '</div>' +
        '<div class="kx-msgbox-body">' +
          TNetEncoding.HTML.Encode(
            _('If the account exists, a new temporary password was generated and sent to the e-mail address on file.')) +
        '</div>' +
        '<div class="kx-msgbox-footer">' +
          '<button onclick="' +
            'var dlg=document.querySelector(''.kx-dialog-overlay'');' +
            'if(dlg)dlg.remove();' +
            'this.closest(''.kx-msgbox-overlay'').remove();">OK</button>' +
        '</div>' +
      '</div>' +
    '</div>');
end;

procedure TKXAuthHandlerBase.RegisterNewUser(const AParams: TEFNode);
begin
  TKWebApplication.Current.Authenticator.RegisterNewUser(AParams);
end;

procedure TKXAuthHandlerBase.HandleRegisterNewUser;

  procedure SendBox(const AText, AKind: string; const ACloseDialog: Boolean);
  var
    LCloseDialog: string;
  begin
    if ACloseDialog then
      LCloseDialog := 'var dlg=document.querySelector(''.kx-dialog-overlay'');if(dlg)dlg.remove();'
    else
      LCloseDialog := '';
    TKWebResponse.Current.Items.Clear;
    TKWebResponse.Current.SetCustomHeader('HX-Retarget', 'body');
    TKWebResponse.Current.SetCustomHeader('HX-Reswap', 'beforeend');
    TKWebResponse.Current.Items.AddHTML(
      '<div class="kx-msgbox-overlay" onclick="this.remove()">' +
        '<div class="kx-msgbox-dialog" onclick="event.stopPropagation()">' +
          '<div class="kx-msgbox-header kx-msgbox-' + AKind + '">' +
            '<div class="kx-msgbox-icon kx-msgbox-icon-' + AKind + '"></div>' +
            '<span>' + TNetEncoding.HTML.Encode(_('Registration')) + '</span>' +
          '</div>' +
          '<div class="kx-msgbox-body" id="kx-register-result">' + TNetEncoding.HTML.Encode(AText) + '</div>' +
          '<div class="kx-msgbox-footer">' +
            '<button onclick="' + LCloseDialog + 'this.closest(''.kx-msgbox-overlay'').remove();">OK</button>' +
          '</div>' +
        '</div>' +
      '</div>');
  end;

var
  LParams: TEFNode;
  LUserName, LValue: string;
  LView: TKView;
  LExtraFields: TEFNode;
  I, LUserCooldown: Integer;
begin
  LUserName := Trim(TKWebRequest.Current.GetField('UserName'));
  LParams := TEFNode.Create;
  try
    LParams.SetString('UserName', LUserName);
    LParams.SetString('EmailAddress', Trim(TKWebRequest.Current.GetField('EmailAddress')));
    // Only the fields the view declares reach the authenticator, and so the
    // parameters of RegisterNewUserCommandText.
    LView := TKConfig.Instance.Views.FindView('RegisterNewUser');
    if Assigned(LView) then
      LExtraFields := LView.FindNode('Controller/ExtraFields')
    else
      LExtraFields := nil;
    if Assigned(LExtraFields) then
      for I := 0 to LExtraFields.ChildCount - 1 do
      begin
        LValue := Trim(TKWebRequest.Current.GetField(LExtraFields.Children[I].Name));
        if SameText(LExtraFields.Children[I].GetString('Type'), 'Checkbox') then
          LValue := IfThen(LValue <> '', 'True', 'False');
        if LExtraFields.Children[I].GetBoolean('Required') and ((LValue = '') or (LValue = 'False')) then
        begin
          SendBox(_('Fill in all the required fields.'), 'error', False);
          Exit;
        end;
        LParams.SetString(LExtraFields.Children[I].Name, LValue);
      end;

    // A few per address in the window, every request counted; one per user
    // name in the cooldown, counted only when the request went through (a
    // refusal of the application wrote nothing, and the person corrects and
    // tries again). Said as such: it tells nothing about who exists.
    LUserCooldown := TKConfig.Instance.Config.GetInteger('Auth/RegistrationUserCooldownSeconds', RESET_COOLDOWN_SECONDS);
    if ((LUserCooldown > 0) and AttemptsExceeded('gu:' + LowerCase(LUserName), 1)) or
       AttemptsExceeded('gi:' + ClientAddressKey,
         TKConfig.Instance.Config.GetInteger('Auth/MaxRegistrationsPerAddress', RESET_IP_MAX)) then
    begin
      TEFLogger.Instance.LogFmt('Registration throttled for user %s.', [LUserName], TEFLogger.LOG_MEDIUM);
      SendBox(_('Too many attempts: try again in a few minutes.'), 'error', False);
      Exit;
    end;
    CountAttempt('gi:' + ClientAddressKey,
      60 * TKConfig.Instance.Config.GetInteger('Auth/RegistrationWindowMinutes', RESET_IP_WINDOW_SECONDS div 60));
    try
      RegisterNewUser(LParams);
    except
      on E: EKRegistrationRefused do
      begin
        SendBox(E.Message, 'error', False);
        Exit;
      end;
      on E: Exception do
        // A user name already taken among them: logged, never said.
        TEFLogger.Instance.LogFmt('Registration of user %s did not complete: %s',
          [LUserName, E.Message], TEFLogger.LOG_MEDIUM);
    end;
    if LUserCooldown > 0 then
      CountAttempt('gu:' + LowerCase(LUserName), LUserCooldown);
  finally
    LParams.Free;
  end;
  SendBox(_('If the data can be accepted, you will receive an e-mail with your user name and a provisional password.'), 'info', True);
end;

procedure TKXAuthHandlerBase.HandleChangePassword;
var
  LApp: TKWebApplication;
  LAuthenticator: TKAuthenticator;
  LOldPassword, LNewPassword, LConfirmNewPassword: string;
  LOldPasswordHash, LStoredHash: string;
  LErrorMsg: string;

  function GetPasswordHash(const AClearPassword: string): string;
  begin
    if LAuthenticator.IsClearPassword then
      Result := AClearPassword
    else
    begin
      Result := GetStringHash(AClearPassword);
      // With BCrypt the stored value is a salted hash that cannot be recomputed
      // from the clear password: the comparison is delegated to the
      // authenticator's own verifier, which expects the clear password. Mirrors
      // Kitto1 (Kitto.Ext.ChangePassword.pas:67-77).
      if LAuthenticator.IsBCrypted then
        Result := AClearPassword;
    end;
  end;

  procedure RespondError(const AMsg: string);
  begin
    TKWebResponse.Current.Items.Clear;
    TKWebResponse.Current.Items.AddHTML(
      '<div class="kx-login-error">' +
        TNetEncoding.HTML.Encode(AMsg) +
      '</div>');
  end;

begin
  LApp := TKWebApplication.Current;
  LAuthenticator := LApp.Authenticator;

  // The endpoint is [TKXAnonymous] so the imposed-change dialog (shown right
  // after a login that raised MUST_CHANGE_PASSWORD) can post to it — and that
  // session IS authenticated. A change still requires a logged-in user: with no
  // user name the default SetPasswordCommandText updates no row, but a custom one
  // without a USER_NAME filter would let an anonymous caller rewrite a password.
  // Require authentication explicitly.
  if not TKWebSession.Current.IsAuthenticated then
  begin
    RespondError(_('You must be logged in to change your password.'));
    Exit;
  end;

  // Refuse before touching anything when the authenticator cannot write a
  // password at all (Auth: LDAP keeps them in the directory). SetPassword's base
  // implementation has an empty body, so without this check the whole flow below
  // would succeed and report "Password changed successfully" while nothing was
  // written anywhere.
  if not LAuthenticator.SupportsPasswordChange then
  begin
    RespondError(_('Changing the password is not supported for this login type. Please contact your administrator.'));
    Exit;
  end;

  LOldPassword := TKWebRequest.Current.GetField('OldPassword');
  LNewPassword := TKWebRequest.Current.GetField('NewPassword');
  LConfirmNewPassword := TKWebRequest.Current.GetField('ConfirmNewPassword');

  LStoredHash := LAuthenticator.Password;
  LOldPasswordHash := GetPasswordHash(LOldPassword);

  LErrorMsg := '';
  // The old password is neither asked for nor checked when the change is
  // imposed (first access, or after a reset): the user has never chosen one.
  // Mirrors Kitto1, where the field was not even rendered and the check was
  // short-circuited by FShowOldPassword.
  // Both comparisons go through IsPasswordMatching, which every authenticator
  // may implement its own way: against a bcrypt credential, which is salted, a
  // literal comparison of hashes could never succeed. Kitto1 did the same, one
  // comparison at a time (Kitto.Ext.ChangePassword.pas:81 and 86).
  // There is nothing to differ from when no password is stored: an account
  // created without one, or an authenticator that keeps none (OSDB on the
  // system user name reports every password as matching, so the check would
  // fire on any new password and make the change impossible).
  if not LAuthenticator.MustChangePassword
     and not LAuthenticator.IsPasswordMatching(LOldPasswordHash, LStoredHash) then
    LErrorMsg := _('Old Password is wrong.')
  else if (LStoredHash <> '')
     and LAuthenticator.IsPasswordMatching(GetPasswordHash(LNewPassword), LStoredHash) then
    LErrorMsg := _('New Password must be different than old password.')
  else if LNewPassword <> LConfirmNewPassword then
    LErrorMsg := _('Confirm New Password is wrong.');

  if LErrorMsg <> '' then
  begin
    RespondError(LErrorMsg);
    Exit;
  end;

  try
    LAuthenticator.Password := LConfirmNewPassword;
    // The session is dropped so the user has to log in again with the new
    // password. The authenticator's own Logout is used here on purpose:
    // TKWebApplication.Logout also calls Reload, which clears the response
    // items - and would therefore wipe the confirmation dialog built below,
    // leaving the user with a silent page reload back to the login screen.
    LAuthenticator.Logout;
    // Success: info dialog, then redirect to home (forces re-login).
    TKWebResponse.Current.Items.Clear;
    TKWebResponse.Current.SetCustomHeader('HX-Retarget', 'body');
    TKWebResponse.Current.SetCustomHeader('HX-Reswap', 'beforeend');
    TKWebResponse.Current.Items.AddHTML(
      '<div class="kx-msgbox-overlay">' +
        '<div class="kx-msgbox-dialog" onclick="event.stopPropagation()">' +
          '<div class="kx-msgbox-header kx-msgbox-info">' +
            '<div class="kx-msgbox-icon kx-msgbox-icon-info"></div>' +
            '<span>' + _('Change Password') + '</span>' +
          '</div>' +
          '<div class="kx-msgbox-body">' +
            TNetEncoding.HTML.Encode(
              _('Password changed successfully. You will be redirected to the login page.')) +
          '</div>' +
          '<div class="kx-msgbox-footer">' +
            '<button onclick="window.location.href=''' + LApp.Path + '/'';">OK</button>' +
          '</div>' +
        '</div>' +
      '</div>');
  except
    on E: Exception do
      RespondError(E.Message);
  end;
end;

procedure TKXAuthHandlerBase.HandleLogout;
begin
  TKWebApplication.Current.Logout;
  // Reply with the reload marker the global htmx:afterSettle listener in
  // _Page.html detects, so the client does a full page reload back to the
  // login. Same contract as TKXLogoutController.Render; the menu posts here
  // with hx-target="body" hx-swap="beforeend", so the marker lands in the body.
  TKWebResponse.Current.Items.Clear;
  TKWebResponse.Current.ContentType := 'text/html; charset=utf-8';
  TKWebResponse.Current.Items.AddHTML(
    '<div class="kx-reload-trigger" data-action="reload" style="display:none"></div>');
end;

procedure TKXAuthHandlerBase.HandleReloadHome;
begin
  // Nothing to preserve for a visitor who is not signed in: leave the flag
  // alone so the reload behaves exactly as a plain page load would.
  if TKWebSession.Current.IsAuthenticated then
    TKWebSession.Current.ReloadingHome := True;
  // Empty 200: the client only reloads, it does not read the body.
  TKWebResponse.Current.Items.Clear;
  TKWebResponse.Current.ContentType := 'text/plain; charset=utf-8';
  TKWebResponse.Current.Items.AddHTML('');
end;

initialization
  FAttemptsLock := TCriticalSection.Create;
  FAttempts := TDictionary<string, TKXAttempts>.Create;
  TKXResourceRegistry.Instance.RegisterResource(TKXAuthHandlerBase);

finalization
  TKXResourceRegistry.Instance.UnregisterResource(TKXAuthHandlerBase);
  FreeAndNil(FAttempts);
  FreeAndNil(FAttemptsLock);

end.
