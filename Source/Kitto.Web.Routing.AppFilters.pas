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
///   Application-level request filters (Sprint E.1 of the routing refactor).
///   These are the concrete IKXRequestFilter implementations that need the web
///   application / session / response services; they are kept out of the
///   dependency-free Kitto.Web.Routing.Filters unit to avoid a circular uses.
///
///   Registered globally (in this unit's initialization) in the order that
///   makes the error handler the OUTERMOST layer:
///     1. TKXErrorHandlerFilter  — turns exceptions into a modal error dialog
///     2. TKXJWTAuthFilter       — hydrates the session from the JWT cookie
///     3. TKXAuthorizationFilter — session-lost + unauthenticated gate
///
///   Both the attribute pipeline (TKXRoutingRoute) and the legacy
///   TKWebApplication.DoHandleRequest run their dispatch through this chain, so
///   the gate and the error handling apply uniformly and are defined once.
/// </summary>
unit Kitto.Web.Routing.AppFilters;

{$I Kitto.Defines.inc}

interface

uses
  System.SysUtils,
  Kitto.Web.Routing.Filters;

type
  /// Hydrates the session from the kx_token cookie (no-op for non-JWT auth).
  TKXJWTAuthFilter = class(TInterfacedObject, IKXRequestFilter)
  public
    /// <summary>Validates the JWT cookie and hydrates the session from it (no-op otherwise).</summary>
    procedure BeforeInvoke(const AContext: IKXRequestContext);
    /// <summary>No-op.</summary>
    procedure AfterInvoke(const AContext: IKXRequestContext);
    /// <summary>Does not handle exceptions (returns False).</summary>
    function OnException(const AContext: IKXRequestContext; E: Exception): Boolean;
  end;

  /// Bounces a top-level browser navigation (no X-KittoX header) aimed at an
  /// HTML-fragment endpoint back to the app root, so pasting/typing a `/kx/...`
  /// URL never serves a bare fragment. Navigable endpoints (home, [TKXAnonymous],
  /// [TKXNavigable] — e.g. blob downloads) are exempt via AllowDirectNavigation.
  TKXNavigationGuardFilter = class(TInterfacedObject, IKXRequestFilter)
  public
    /// <summary>Redirects a top-level navigation to a fragment endpoint to the app
    /// root (sets Handled); passes through SPA requests and navigable endpoints.</summary>
    procedure BeforeInvoke(const AContext: IKXRequestContext);
    /// <summary>No-op.</summary>
    procedure AfterInvoke(const AContext: IKXRequestContext);
    /// <summary>Does not handle exceptions (returns False).</summary>
    function OnException(const AContext: IKXRequestContext; E: Exception): Boolean;
  end;

  /// Session-lost check + authentication gate, honouring the context
  /// AllowSessionLost / AllowUnauthenticated flags computed by the pipeline.
  TKXAuthorizationFilter = class(TInterfacedObject, IKXRequestFilter)
  public
    /// <summary>Answers a lost session, and an unauthenticated request to a
    /// protected endpoint, without dispatching it (sets Handled): the fatal
    /// "session expired" dialog for the application's page, 401 JSON for REST,
    /// the opaque 404 for anything else. Honours the context exemptions.</summary>
    procedure BeforeInvoke(const AContext: IKXRequestContext);
    /// <summary>No-op.</summary>
    procedure AfterInvoke(const AContext: IKXRequestContext);
    /// <summary>Does not handle exceptions (returns False).</summary>
    function OnException(const AContext: IKXRequestContext; E: Exception): Boolean;
  end;

  /// Renders any exception escaping the dispatch as a non-fatal modal dialog,
  /// keeping the session alive (same behaviour as the old DoHandleRequest except).
  TKXErrorHandlerFilter = class(TInterfacedObject, IKXRequestFilter)
  public
    /// <summary>No-op.</summary>
    procedure BeforeInvoke(const AContext: IKXRequestContext);
    /// <summary>No-op.</summary>
    procedure AfterInvoke(const AContext: IKXRequestContext);
    /// <summary>Renders the exception as a non-fatal modal dialog and returns True
    /// (session stays alive).</summary>
    function OnException(const AContext: IKXRequestContext; E: Exception): Boolean;
  end;

implementation

uses
  System.Classes,
  System.StrUtils,
  EF.Localization,
  EF.Logger,
  Kitto.Config,
  Kitto.Auth,
  // For EKRuleError: what tells a refusal the application can explain from a
  // failure it cannot.
  Kitto.Rules,
  Kitto.Web.Application,
  Kitto.Web.Session,
  Kitto.Web.Request,
  Kitto.Web.Response;

{ TKXJWTAuthFilter }

procedure TKXJWTAuthFilter.BeforeInvoke(const AContext: IKXRequestContext);
begin
  // Validate the kx_token cookie's signature/claims, hydrate session state from
  // the verified payload, slide the cookie near expiry. No effect for non-JWT auth.
  TKWebApplication.Current.AuthorizeJWTRequest;
end;

procedure TKXJWTAuthFilter.AfterInvoke(const AContext: IKXRequestContext);
begin
end;

function TKXJWTAuthFilter.OnException(const AContext: IKXRequestContext;
  E: Exception): Boolean;
begin
  Result := False;
end;

{ TKXNavigationGuardFilter }

procedure TKXNavigationGuardFilter.BeforeInvoke(const AContext: IKXRequestContext);
var
  LSecFetchMode: string;
begin
  // Endpoints meant to be reached directly (home page, auth recovery, blob/file
  // downloads opened in a new tab) are exempt.
  if AContext.AllowDirectNavigation then
    Exit;

  // A genuine SPA sub-request always carries X-KittoX: true (the body hx-headers
  // for HTMX, an explicit header for every fetch). Its presence means "not a
  // top-level navigation": never bounce it.
  if SameText(TKWebRequest.Current.GetHeaderField('X-KittoX'), 'true') then
    Exit;

  // Only a REAL top-level navigation (address bar / clicked link / window.open)
  // should be bounced. The Fetch Metadata header Sec-Fetch-Mode (sent by all
  // current browsers) tells them apart authoritatively:
  //   'navigate'                      -> top-level navigation      -> bounce
  //   'cors' / 'same-origin' / 'no-cors' -> programmatic fetch/XHR or a
  //     subresource load (img/iframe/script src) -> DO NOT bounce.
  // This is what lets endpoints loaded by a library that cannot add X-KittoX
  // (e.g. the calendar's event fetch via EventCalendar's dataUrl) reach the auth
  // gate normally, instead of being redirected to the app root — which, combined
  // with logout-on-root, was silently logging the user out.
  // Absent header (very old / non-browser clients): fall back to the previous
  // X-KittoX-only heuristic (treat as navigation and bounce).
  LSecFetchMode := TKWebRequest.Current.GetHeaderField('Sec-Fetch-Mode');
  if (LSecFetchMode <> '') and not SameText(LSecFetchMode, 'navigate') then
    Exit;

  if Assigned(TKWebResponse.Current) then
  begin
    TKWebResponse.Current.StatusCode := 302;
    TKWebResponse.Current.SetCustomHeader('Location',
      TKWebApplication.Current.Path + '/');
  end;
  TEFLogger.Instance.LogFmt(
    'Direct navigation to fragment endpoint bounced to home: %s',
    [AContext.Path], TEFLogger.LOG_DETAILED);
  AContext.Handled := True;
end;

procedure TKXNavigationGuardFilter.AfterInvoke(const AContext: IKXRequestContext);
begin
end;

function TKXNavigationGuardFilter.OnException(const AContext: IKXRequestContext;
  E: Exception): Boolean;
begin
  Result := False;
end;

{ TKXAuthorizationFilter }

const
  // The two views an imposed step is completed through. Same names
  // TKWebApplication.DisplayHomeView looks up when it renders the dialog.
  VIEW_CHANGE_PASSWORD = 'ChangePassword';
  VIEW_CONFIRM_ACCESS = 'ConfirmAccess';
  VIEW_TWO_FACTOR_SETUP = 'TwoFactorSetup';

/// <summary>
///  True when the request comes from the application's own page (every HTMX
///  call and every fetch of the client sends X-KittoX: true).
/// </summary>
function IsSPARequest: Boolean;
begin
  Result := SameText(TKWebRequest.Current.GetHeaderField('X-KittoX'), 'true');
end;

/// <summary>
///  Answers a request of the application's page whose user is no longer
///  signed in: the fatal dialog that says so, whose OK reloads the page and
///  lands on the login, with status 401 and the X-KittoX-Session-Expired
///  marker.
/// </summary>
/// <remarks>
///  This used to be the opaque 404 the gate gives anyone. The client, which
///  can only read the status, reported "Resource not found" and offered Retry,
///  which fails in the same way forever: the user of an application left open
///  overnight, whose token had expired, clicked menu items that opened empty
///  tabs. The marker lets the client show the dialog once, whichever request
///  noticed first (a menu item, a save, the notification poll), and drop the
///  answers that follow instead of stacking dialogs.
///  It gives away nothing the 404 hid: the gate runs before the view is
///  resolved, so an existing view and a missing one get the same answer.
/// </remarks>
procedure RenderSessionExpired;
begin
  TKWebApplication.Current.RenderErrorDialog(
    _('Your session has expired. Press OK to sign in again.'), True, 401);
  TKWebResponse.Current.SetCustomHeader('X-KittoX-Session-Expired', 'true');
end;

procedure TKXAuthorizationFilter.BeforeInvoke(const AContext: IKXRequestContext);
var
  LRequiredView: string;
begin
  // Session lost (expired, or the server restarted) for an authenticator that
  // keeps the identity in the session only. Recovery endpoints (home +
  // login/reset/change) pass through. It used to raise, and the error filter
  // rendered a NON-fatal dialog: dismissed, it left the user on a page where
  // nothing worked any more.
  if TKWebSession.Current.IsSessionLost and not AContext.AllowSessionLost then
  begin
    TEFLogger.Instance.LogFmt('Request on a lost session: %s', [AContext.Path],
      TEFLogger.LOG_DETAILED);
    RenderSessionExpired;
    AContext.Handled := True;
    Exit;
  end;

  // Authentication gate: a protected endpoint must not be served to a session
  // whose IsAuthenticated flag is False. 404 keeps the same response shape used
  // for ACL deny / not-found, so probing cannot distinguish "protected" from
  // "absent". Exempt: the recovery endpoints, and views declared public via
  // ACName (both folded into AllowUnauthenticated by the pipeline).
  if (not TKWebSession.Current.IsAuthenticated) and not AContext.AllowUnauthenticated then
  begin
    if Assigned(TKWebResponse.Current) then
    begin
      // REST (/api) clients get a JSON 401. The envelope shape matches
      // TKXApiErrorFilter; no JSON framework is linked into the core for this.
      if ContainsText(AContext.Path, TKWebApplication.Current.Config.RestBasePath) then
      begin
        TKWebResponse.Current.StatusCode := 401;
        TKWebResponse.Current.ContentType := 'application/json; charset=utf-8';
        TKWebResponse.Current.ReplaceContentStream(TStringStream.Create(
          '{"error":"Authentication required","code":"unauthorized"}', TEncoding.UTF8));
      end
      // The application's own page: its user was signed in and no longer is
      // (the token expired, was revoked, or the session cap was reached).
      // Bell and help chat only start on the authenticated home, so the login
      // page sends nothing that lands here.
      else if IsSPARequest then
        RenderSessionExpired
      // Anything else keeps the opaque 404.
      else
        TKWebResponse.Current.StatusCode := 404;
    end;
    TEFLogger.Instance.LogFmt(
      'Unauthenticated request to protected endpoint: %s',
      [AContext.Path], TEFLogger.LOG_DETAILED);
    AContext.Handled := True;
    Exit;
  end;

  // Imposed-step gate. A user who still has to choose a new password (first
  // access, or after a reset) or to accept the privacy terms IS authenticated,
  // so the gate above lets every endpoint through — and TKWebApplication only
  // uses these two flags to decide which view the HOME PAGE renders. Verified:
  // logging in with MUST_CHANGE_PASSWORD = 1 and then asking for
  // kx/view/<V>/data served the rows, while the home page was correctly showing
  // the imposed dialog. The step was therefore a UI convention, not a control:
  // anything that skipped the home page skipped it too, and for the privacy
  // consent that is a compliance gate that did not hold.
  //
  // Exempt: whatever is already exempt from the authentication gate (the home
  // page — which is what renders the dialog — the [TKXAnonymous] endpoints
  // including kx/changepassword itself, and views declared public), plus every
  // endpoint scoped to the very view the step needs, so that dialog can read
  // and save.
  if not AContext.AllowUnauthenticated then
  begin
    LRequiredView := '';
    if TKAuthenticator.Current.MustChangePassword then
      LRequiredView := VIEW_CHANGE_PASSWORD
    else if TKAuthenticator.Current.MustSetupTwoFactor then
      LRequiredView := VIEW_TWO_FACTOR_SETUP
    else if TKAuthenticator.Current.MustConfirmAccess then
      LRequiredView := VIEW_CONFIRM_ACCESS;

    if (LRequiredView <> '') and not SameText(AContext.MatchedViewName, LRequiredView) then
    begin
      // Same opaque 404 as above, for the same reason.
      if Assigned(TKWebResponse.Current) then
        TKWebResponse.Current.StatusCode := 404;
      TEFLogger.Instance.LogFmt(
        'Request blocked: the user must first complete %s. Endpoint: %s',
        [LRequiredView, AContext.Path], TEFLogger.LOG_DETAILED);
      AContext.Handled := True;
    end;
  end;
end;

procedure TKXAuthorizationFilter.AfterInvoke(const AContext: IKXRequestContext);
begin
end;

function TKXAuthorizationFilter.OnException(const AContext: IKXRequestContext;
  E: Exception): Boolean;
begin
  Result := False;
end;

{ TKXErrorHandlerFilter }

procedure TKXErrorHandlerFilter.BeforeInvoke(const AContext: IKXRequestContext);
begin
end;

procedure TKXErrorHandlerFilter.AfterInvoke(const AContext: IKXRequestContext);
begin
end;

function TKXErrorHandlerFilter.OnException(const AContext: IKXRequestContext;
  E: Exception): Boolean;
begin
  // Log before rendering. The dialog reaches the user, not the operator: an
  // exception used to leave NO trace at all, so an access violation or any
  // other failure escaping a handler was invisible in the log even at
  // Level: 5 — which makes a bug report impossible to act on. Class, message
  // and endpoint, at LOG_ALWAYS. It was LOG_HIGH, which reads like 'important'
  // and means 'verbose': the levels are thresholds and Log emits only when
  // LogLevel >= ALogLevel, so this line was written only where Level had been
  // raised to 'high' or beyond -- never in the default configuration, which is
  // LOG_LOW. An exception escaping a handler therefore still left no trace at
  // all, which is how a 200 carrying an error dialog looks untrapped from the
  // outside. Same reasoning as LogSaveError in Kitto.Web.Handler.View.
  TEFLogger.Instance.LogFmt('Unhandled %s on %s: %s',
    [E.ClassName, AContext.Path, E.Message], TEFLogger.LOG_ALWAYS);

  // Every exception bubbling out of a handler is shown as a NON-FATAL modal
  // dialog so the session stays alive and the user can retry. E.Message already
  // carries the formatted "Errore <sql-error> nella query: {GUID}" wrapping for
  // EEFDBError (see EF.DB.pas). Matches the legacy DoHandleRequest except block.
  //
  // Two kinds: a rule error is the application refusing something and saying
  // why -- a delete held back by the rows referring to the record, a validation
  // that did not pass -- so it is a warning. Anything else is a failure and
  // stays an error.
  //
  // And no prefix: this is the last resort for the WHOLE filter chain, so it
  // sees saves, deletes, tools and lookups alike, and cannot name the
  // operation. Which endpoint it was is in the log line above.
  if E is EKRuleError then
    TKWebApplication.Current.RenderWarningDialog(E.Message)
  else
    TKWebApplication.Current.RenderErrorDialog(E.Message, False);
  Result := True;
end;

initialization
  // Order matters: first registered = outermost. Error handler first so it wraps
  // both the auth filters and the dispatch.
  TKXFilterRegistry.Instance.RegisterFilter(TKXErrorHandlerFilter.Create);
  TKXFilterRegistry.Instance.RegisterFilter(TKXJWTAuthFilter.Create);
  // Navigation guard before the authorization gate: a bounced top-level
  // navigation redirects to the app root instead of getting the 404 the auth
  // gate would return for an anonymous session.
  TKXFilterRegistry.Instance.RegisterFilter(TKXNavigationGuardFilter.Create);
  TKXFilterRegistry.Instance.RegisterFilter(TKXAuthorizationFilter.Create);

end.
