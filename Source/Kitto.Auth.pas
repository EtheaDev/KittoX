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
///   Defines the base authenticator and related classes and services.
///   Authenticators allow the creation of applications that require user
///   anthentication at startup.
/// </summary>
unit Kitto.Auth;

{$I Kitto.Defines.inc}

interface

uses
  System.Classes,
  EF.Types,
  EF.Classes,
  EF.Tree;

type
  /// <summary>Whether users log in with a second factor (Auth/TwoFactor):
  /// never, when they have turned it on, or always (those who have not are
  /// made to turn it on right after the login).</summary>
  TKTwoFactorMode = (tfmNone, tfmOptional, tfmRequired);

  /// <summary>The stored state of a user's second factor.</summary>
  TKTwoFactorData = record
    /// <summary>The TOTP secret, Base32, in clear (already passed through
    /// TKAuthenticator.DecryptTwoFactorSecret). Empty: not turned on.</summary>
    Secret: string;
    /// <summary>The last time step accepted: a code of this step or of an
    /// earlier one is not accepted again.</summary>
    LastStep: Int64;
    /// <summary>The SHA-256 hashes of the unused recovery codes, separated by
    /// spaces.</summary>
    RecoveryCodes: string;
    /// <summary>True when the user has a second factor.</summary>
    function IsEnabled: Boolean;
  end;

  /// <summary>
  ///   <para>Abstract base authenticator. An authenticator defines a method
  ///   for user authentication.</para>
  ///   <para>Only one authenticator may be active at any one time.</para>
  ///   <para>Applications wanting to use a custom authentication scheme should
  ///   create and register an authenticator, and then make it active through
  ///   the configuration.</para>
  /// </summary>
  TKAuthenticator = class(TEFComponent)
  strict private
    class threadvar FCurrent: TKAuthenticator;
    procedure ClearAuthData;
    procedure AssignSessionAuthData(const AAuthData: TEFNode);
    /// <summary>The second-factor step of Authenticate, after the password
    /// matched. True when no code is needed (mode None, factor off,
    /// passepartout) or AOtpCode is valid. Without a code where one is needed
    /// it sets SecondFactorRequired in AAuthData, so the login can ask for it.
    /// Records TwoFactorEnabled in AAuthData for MustSetupTwoFactor.</summary>
    function CheckSecondFactor(const AAuthData: TEFNode; const AOtpCode: string): Boolean;
  strict
  private
    FIsBCrypted: Boolean;
    /// <summary>Opaque per-authenticator state owned and populated by the JWT
    /// engine (Kitto.Auth.JWT) — its parsed TKJWTConfig for this authenticator.
    /// Held as TObject so the core carries no JOSE dependency; freed with the
    /// authenticator (and by the setter when replaced).</summary>
    FJWTState: TObject;
    procedure SetJWTState(const AValue: TObject);
    function GetAuthData: TEFNode; protected
    class function GetCurrent: TKAuthenticator; static;
    class procedure SetCurrent(const AValue: TKAuthenticator); static; protected
    function GetIsAuthenticated: Boolean; virtual;
    function GetIsBCrypted: Boolean; virtual;

    /// <summary>
    ///  Implements the IsClearPassword property.
    /// </summary>
    function GetIsClearPassword: Boolean; virtual;

    /// <summary>Called at the beginning of the authentication process, before
    /// InternalAuthenticate.</summary>
    procedure InternalBeforeAuthenticate(const AAuthData: TEFNode); virtual;

    /// <summary>Called at the end of the authentication process, in case of
    /// successful authentication.</summary>
    procedure InternalAfterAuthenticate(const AAuthData: TEFNode); virtual;

    /// <summary>Implements Authenticate. Descendants should verify that
    /// AAuthData contains all required items, query whatever authentication
    /// mechanism they encapsulate, and return True if a match is found and
    /// False otherwise.</summary>
    function InternalAuthenticate(const AAuthData: TEFNode): Boolean; virtual; abstract;

    /// <summary>Implements DefineAuthData.</summary>
    procedure InternalDefineAuthData(const AAuthData: TEFNode); virtual; abstract;

    /// <summary>Assign default values to AuthData.</summary>
    procedure InternalDefaultToAuthData(const AAuthData: TEFNode); virtual;

    /// <summary>
    ///  The body of the default InternalDefaultToAuthData: fills each auth item
    ///  from Config's Defaults/&lt;ItemName&gt; node. Not virtual, and kept apart
    ///  from the virtual method so that a subclass which re-declares
    ///  InternalDefaultToAuthData can still reach this behaviour when it has to
    ///  answer locally.
    /// </summary>
    procedure ApplyConfigDefaults(const AAuthData: TEFNode);

    /// <summary>This function should return a unique user identifier, to be
    /// used for example for access control. The default implementation returns
    /// 'PUBLIC', while a descendant will return the user name or something
    /// else, as needed.</summary>
    function GetUserName: string; virtual;

    /// <summary>For password-based authenticators, this function should return
    /// the current user's password (or hash). The default implementation
    /// returns a blank string.</summary>
    function GetPassword: string; virtual;

    /// <summary>Changes the current user's password in whatever underlying
    /// storage the authenticator uses. Only makes sense for password-based
    /// authenticator. The default implementation does nothing.</summary>
    /// <remarks>After calling this method, the user stays authenticated and
    /// the session's password is updated (the password used when first
    /// authenticating is lost). This allows a user to change his password more
    /// than once per session.</remarks>
    procedure SetPassword(const AValue: string); virtual;

    /// <summary>Returns True if the authentication data contains a custom field
    /// called MUST_CHANGE_PASSWORD with value 1. Override this method to implement a
    /// custom way of signaling that the user needs to change his password.</summary>
    function GetMustChangePassword: Boolean; virtual;

    /// <summary>Returns True if the authentication data contains a custom field
    /// called MUST_CONFIRM_ACCESS with value 1. Override this method to implement a
    /// custom way of signaling that the user needs to confirm the access to the system.</summary>
    function GetMustConfirmAccess: Boolean; virtual;

    /// <summary>
    ///  Reads the second-factor state of AUserName from wherever the
    ///  authenticator keeps it. False when it cannot (unknown user, or no
    ///  storage: the default). Implementations return the secret decrypted.
    /// </summary>
    function ReadTwoFactorData(const AUserName: string;
      out AData: TKTwoFactorData): Boolean; virtual;
    /// <summary>Stores the whole second-factor state of AUserName (secret
    /// encrypted by the implementation). An empty secret turns the factor off.
    /// The default raises: no storage.</summary>
    procedure WriteTwoFactorData(const AUserName: string;
      const AData: TKTwoFactorData); virtual;
    /// <summary>
    ///  Records AStep as the last step accepted for AUserName, only if it is
    ///  after the stored one, and says whether it was: False means that the
    ///  code was used meanwhile by another request. The default reads and
    ///  writes the whole state; the DB authenticator does it with one
    ///  conditional update, which is atomic.
    /// </summary>
    function WriteTwoFactorLastStep(const AUserName: string;
      const AStep: Int64): Boolean; virtual;
    /// <summary>Stores the recovery-code hashes of AUserName. The default
    /// reads and writes the whole state.</summary>
    procedure WriteTwoFactorRecoveryCodes(const AUserName, AHashes: string); virtual;
    /// <summary>Turns the TOTP secret into what is stored. The default
    /// encrypts it with Secrets/DataKey when that is set (EF.Crypto, "v1:..."),
    /// and stores it as it is otherwise.</summary>
    function EncryptTwoFactorSecret(const ASecret: string): string; virtual;
    /// <summary>The inverse of EncryptTwoFactorSecret. The default decrypts a
    /// value written as "v1:..." and returns any other as it is, so the
    /// secrets stored before the key was set keep working.</summary>
    function DecryptTwoFactorSecret(const AStoredSecret: string): string; virtual;
    /// <summary>Implements MustSetupTwoFactor.</summary>
    function GetMustSetupTwoFactor: Boolean; virtual;
  public
    /// <summary>Defines the auth data on the current session and creates the
    /// auth macro expander.</summary>
    procedure AfterConstruction; override;
    /// <summary>Frees the auth macro expander.</summary>
    destructor Destroy; override;
  public
    /// <summary>
    ///   <para>Receives an empty node which it should fill with the
    ///   definitions (names and types, not values) of all required auth items.
    ///   The system uses this information at login time, so that the user can
    ///   supply any auth data needed by the currently active authenticator.
    ///   The most common example of auth data is a UserName + Password
    ///   combination.</para>
    ///   <para>If no auth items are defined, then the system will not prompt
    ///   the user but will still call Authenticate passing in an empty
    ///   node.</para>
    /// </summary>
    procedure DefineAuthData(const AAuthData: TEFNode);

    /// <summary>
    ///  Checks whether the specified auth data designates a valid user
    ///  or not, and returns False if the authentication fails.
    /// </summary>
    function Authenticate(const AAuthData: TEFNode): Boolean;

    /// <summary>
    ///   Refills AAuthData from the user record WITHOUT checking a password,
    ///   for an identity already proven by other means — a validated JWT whose
    ///   server-side session was lost (timeout, restart) and re-created empty.
    ///   Authenticate seeds the auth data at login (the imposed-step flags
    ///   MUST_CHANGE_PASSWORD / MUST_CONFIRM_ACCESS, and any %Auth:field% a view
    ///   reads), but that state lives on the session and is gone once the
    ///   session is; a token outlives the session, so the identity survives
    ///   while the data behind it does not, and the imposed-step gate — which
    ///   reads the flags out of the auth data — would wave the request through.
    ///   Returns False when the user can no longer be established (unknown,
    ///   deactivated, deleted), so the caller can refuse the token: this is also
    ///   how a disabled account's still-valid token stops working. The default
    ///   does nothing and returns True (authenticators with no user record to
    ///   reload, e.g. TextFile/OSDB, carry all they need in the token).
    /// </summary>
    function RehydrateAuthData(const AUserName: string;
      const AAuthData: TEFNode): Boolean; virtual;

    /// <summary>Gives access to a copy of the auth data that was last passed
    /// to Authenticate (and possibly modified by the object during
    /// authentication).</summary>
    property AuthData: TEFNode read GetAuthData;

    /// <summary>Clears AuthData and turns off IsAuthenticated.</summary>
    procedure Logout; virtual;

    /// <summary>A unique identifier for the currently logged in user. The
    /// value depends on the particular descendant. By default, it's
    /// 'PUBLIC'.</summary>
    property UserName: string read GetUserName;

    /// <summary>For password-based authenticators, returns the current user's
    /// password or hash. The default implementation returns a blank
    /// string.</summary>
    property Password: string read GetPassword write SetPassword;

    /// <summary>Returns True if the autheticator uses clear passwords, False
    /// if hashing is used. Only meaningful for password-based authenticators.
    /// By default, returns True.</summary>
    property IsClearPassword: Boolean read GetIsClearPassword;

    /// <summary>Returns True if authentication has successfully taken
    /// place.</summary>
    property IsAuthenticated: Boolean read GetIsAuthenticated;

    /// <summary>Returns True if the authentication data signals that the user
    /// must change his password. By default, this happens when a custom field
    /// called MUST_CHANGE_PASSWORD with value 1 is added to the authentication data.
    /// Querying this property is only meaningful after successful authentication.</summary>
    property MustChangePassword: Boolean read GetMustChangePassword;

    /// <summary>Returns True if the authentication need to confirm
    /// a pre-requisite to access to system.</summary>
    property MustConfirmAccess: Boolean read GetMustConfirmAccess;

    /// <summary>True when Auth/TwoFactor is Required and the authenticated
    /// user has not turned the second factor on yet: the TwoFactorSetup view
    /// is imposed, as ChangePassword is by MustChangePassword. Never for a
    /// passepartout login.</summary>
    property MustSetupTwoFactor: Boolean read GetMustSetupTwoFactor;

    /// <summary>
    ///  Called (with no authenticated user) when a password reset is initiated.
    ///  Override this method to implement an application-defined scheme, such
    ///  as generating a random password and emailing it to the user.
    ///  The specified params depend on the calling controller.
    ///  A standard controller might specify the user name (UserName) or
    ///  email address (EmailAddress) to which the generated password should be sent.
    /// </summary>
    procedure ResetPassword(const AParams: TEFNode); virtual; abstract;

    /// <summary>
    ///  Registers a new user from the login page (endpoint
    ///  kx/registernewuser, controller RegisterNewUser), with no
    ///  authenticated user. AParams has UserName, EmailAddress and the extra
    ///  fields of the view. Raise EKRegistrationRefused for a refusal the
    ///  person must read; any other error is only logged. Not available by
    ///  default; TKDBAuthenticator implements it.
    /// </summary>
    procedure RegisterNewUser(const AParams: TEFNode); virtual;

    /// <summary>Thread-local reference to the currently active authenticator
    /// instance for the request being served.</summary>
    class property Current: TKAuthenticator read GetCurrent write SetCurrent;

    /// <summary>Returns True if the supplied password hash matches the stored
    /// one. Concrete authenticators define the actual matching rules.</summary>
    function IsPasswordMatching(const ASuppliedPasswordHash: string;
      const AStoredPasswordHash: string): Boolean; virtual; abstract;

    /// <summary>Indicates whether the stored password is hashed with the BCrypt
    /// algorithm (as opposed to the legacy hash or clear text).</summary>
    property IsBCrypted: Boolean read GetIsBCrypted write FIsBCrypted;
  public
    /// <summary>
    ///  Tells whether this authenticator is able to write a new password to
    ///  wherever it keeps credentials. The default is True: every password-based
    ///  authenticator overrides SetPassword and can honour a change.
    ///
    ///  Authenticators that do NOT own the credentials return False — the
    ///  directory-backed ones (Auth: LDAP) being the case in point: passwords
    ///  live in the directory and must be changed there. Returning False is not
    ///  cosmetic: SetPassword's base implementation has an EMPTY body, so
    ///  without this the change-password handler would report success and write
    ///  nothing at all. Callers MUST consult this before writing (see
    ///  Kitto.Web.Handler.Auth.HandleChangePassword) and SHOULD consult it
    ///  before offering the UI (see Kitto.Html.ChangePassword).
    /// </summary>
    function SupportsPasswordChange: Boolean; virtual;

    /// <summary>
    ///  Returns the configuration node callers consult for user-facing auth
    ///  options (DatabaseChoices, ValidatePassword, IsPassepartoutEnabled, ...).
    ///  It is the authenticator's own Config: with the flat Auth model those keys
    ///  live directly under the Auth node, whether or not a JWT block is present.
    /// </summary>
    function EffectiveConfigNode: TEFTree; virtual;

    /// <summary>
    ///  Per-request hook invoked by TKWebApplication just after ActivateInstance
    ///  and before any route dispatch. When IsJWTEnabled it delegates to the
    ///  registered IKXJWTEngine to validate the request token, hydrate the
    ///  session and slide the expiration; otherwise it does nothing. Kept virtual
    ///  so a custom authenticator can still add per-request work.
    /// </summary>
    procedure AuthorizeRequest; virtual;

    /// <summary>
    ///  True when this authenticator is configured to issue/validate a JWT — i.e.
    ///  a JWT sub-node is present under its Auth config. When True the base
    ///  delegates token issue/validate/clear to the registered IKXJWTEngine, and
    ///  the credential itself carries the session id ('sid' claim), so the engine
    ///  must NOT emit a separate session-id cookie.
    /// </summary>
    function IsJWTEnabled: Boolean;

    /// <summary>
    ///  Issues the JWT cookie for the just-authenticated user and returns the
    ///  compact token when IsJWTEnabled; otherwise returns ''. Delegates to the
    ///  registered IKXJWTEngine. Used by the REST /token endpoint.
    /// </summary>
    function IssueToken: string;

    /// <summary>Opaque per-authenticator state owned by the JWT engine (see the
    /// field). Public so the engine can attach/read its parsed config; the base
    /// frees it. Assigning a new value frees the previous one.</summary>
    property JWTState: TObject read FJWTState write SetJWTState;
  public
    /// <summary>True when the authenticator can store a second factor
    /// (overrides ReadTwoFactorData and WriteTwoFactorData). Default False.</summary>
    function SupportsTwoFactor: Boolean; virtual;
    /// <summary>Auth/TwoFactor: None (default), Optional or Required. Always
    /// None when the authenticator does not support a second factor.</summary>
    function TwoFactorMode: TKTwoFactorMode;
    /// <summary>The issuer an authenticator app shows next to the account:
    /// Auth/TwoFactor/Issuer, or the application title.</summary>
    function TwoFactorIssuer: string;
    /// <summary>True when AUserName has turned the second factor on.</summary>
    function IsTwoFactorEnabledFor(const AUserName: string): Boolean;
    /// <summary>
    ///  Checks a code for AUserName: a TOTP code of the current time step (one
    ///  step either side, never one already accepted), or one of the unused
    ///  recovery codes, which is then spent. Records what it used.
    /// </summary>
    function VerifySecondFactor(const AUserName, ACode: string): Boolean;
    /// <summary>
    ///  Turns the second factor on for AUserName with ASecret (Base32, the one
    ///  shown to the user), if ACode is a valid code of it: stores it with new
    ///  recovery codes, returned in clear in ARecoveryCodes (shown once, only
    ///  their hashes are stored). False when the code is wrong.
    /// </summary>
    function EnableTwoFactor(const AUserName, ASecret, ACode: string;
      out ARecoveryCodes: TArray<string>): Boolean;
    /// <summary>Turns the second factor off for AUserName (secret, last step
    /// and recovery codes cleared). Also what an administrator's reset does.</summary>
    procedure DisableTwoFactor(const AUserName: string);
    /// <summary>Replaces the recovery codes of AUserName with new ones,
    /// returned in clear.</summary>
    function RenewTwoFactorRecoveryCodes(const AUserName: string): TArray<string>;
    /// <summary>How many unused recovery codes AUserName has.</summary>
    function TwoFactorRecoveryCodeCount(const AUserName: string): Integer;
  end;
  /// <summary>Metaclass reference used to register and create authenticators
  /// by class.</summary>
  TKAuthenticatorClass = class of TKAuthenticator;

  /// <summary>
  ///  Crypto/transport engine for the optional JWT envelope. The base
  ///  TKAuthenticator decides WHEN to issue/validate/clear a token (from the
  ///  presence of a JWT sub-node in its config) but delegates the actual signing
  ///  and validation — and the third-party JOSE dependency — to an engine
  ///  registered by an opt-in unit (Kitto.Auth.JWT). Applications that do not use
  ///  JWT never link JOSE.
  /// </summary>
  IKXJWTEngine = interface
    ['{7E2A1B4C-9D6F-4A31-8C22-1F5E7B9A0D34}']
    /// <summary>Builds and writes the JWT cookie for a just-authenticated user;
    /// returns the compact token (for diagnostics).</summary>
    function IssueToken(const AAuthenticator: TKAuthenticator): string;
    /// <summary>Validates the request's token, hydrates the session and slides
    /// the expiration. Returns True when the request carries a valid token.</summary>
    function AuthorizeRequest(const AAuthenticator: TKAuthenticator): Boolean;
    /// <summary>Clears the JWT cookie (logout).</summary>
    procedure ClearToken(const AAuthenticator: TKAuthenticator);
  end;

  /// <summary>
  ///   <para>An abstract authenticator that requires UserName and Password as
  ///   auth data.</para>
  ///   <para>How the auth data is checked is deferred to the concrete
  ///   descendants. The value of the UserName auth item is also used as the
  ///   value for the UserName property.</para>
  /// </summary>
  TKClassicAuthenticator = class(TKAuthenticator)
  protected
    procedure InternalDefineAuthData(const AAuthData: TEFNode); override;
    function GetUserName: string; override;
    function GetPassword: string; override;

    /// <summary>
    ///  The body of InternalDefineAuthData: declares the UserName, Password
    ///  and Language auth items. Not virtual, and kept apart from the
    ///  virtual method for the same reason as TKAuthenticator.ApplyConfigDefaults
    ///  — a decorator that re-declares InternalDefineAuthData as abstract can
    ///  still reach this behaviour when it has to answer locally.
    /// </summary>
    procedure DefineStandardAuthData(const AAuthData: TEFNode);
  end;

  /// <summary>The Null authenticator does not require authentication data and
  /// always grants authentication. It is used by default.</summary>
  TKNullAuthenticator = class(TKAuthenticator)
  protected
    procedure InternalDefineAuthData(const AAuthData: TEFNode); override;
    function InternalAuthenticate(
      const AAuthData: TEFNode): Boolean; override;
    function GetIsAuthenticated: Boolean; override;
  public
    /// <summary>
    ///  There is no credential store at all here, so the three members below
    ///  cannot do anything meaningful. They are implemented rather than left
    ///  abstract because abstract members of a factory-created class do not
    ///  fail at build time: they raise "Abstract Error" the first time a user
    ///  reaches the feature, which is a crash instead of an explanation.
    /// </summary>
    function SupportsPasswordChange: Boolean; override;
    /// <summary>Raises: there is no account whose password could be reset.</summary>
    procedure ResetPassword(const AParams: TEFNode); override;
    /// <summary>Always False. No password is stored, so nothing can match one,
    /// and returning True would make an empty password look verified.</summary>
    function IsPasswordMatching(const ASuppliedPasswordHash: string;
      const AStoredPasswordHash: string): Boolean; override;
  end;

  /// <summary>This class holds a list of registered authenticator
  /// classes.</summary>
  TKAuthenticatorRegistry = class(TEFRegistry)
  private
    class var FInstance: TKAuthenticatorRegistry;
    class function GetInstance: TKAuthenticatorRegistry; static;
  public
    /// <summary>Frees the singleton registry instance.</summary>
    class destructor Destroy;
    /// <summary>The lazily-created singleton registry instance.</summary>
    class property Instance: TKAuthenticatorRegistry read GetInstance;

    /// <summary>Adds an authenticator class to the registry.</summary>
    procedure RegisterClass(const AId: string; const AClass: TKAuthenticatorClass);
  end;

  /// <summary>Creates authenticators by Id.</summary>
  TKAuthenticatorFactory = class(TEFFactory)
  private
    class var FInstance: TKAuthenticatorFactory;
    class function GetInstance: TKAuthenticatorFactory; static;
  public
    /// <summary>Frees the singleton factory instance.</summary>
    class destructor Destroy;
    /// <summary>The lazily-created singleton factory instance.</summary>
    class property Instance: TKAuthenticatorFactory read GetInstance;

    /// <summary>Creates and returns an instance of the authenticator class
    /// identified by AClassId. Raises an exception if said class is not
    /// registered.</summary>
    function CreateObject(const AClassId: string): TKAuthenticator;
  end;

/// <summary>Registers the JWT engine — called from Kitto.Auth.JWT's
/// initialization. The last registration wins.</summary>
procedure RegisterJWTEngine(const AEngine: IKXJWTEngine);
/// <summary>The registered JWT engine, or nil when no JWT-capable unit is
/// linked into the application.</summary>
function GetJWTEngine: IKXJWTEngine;

implementation

uses
  System.SysUtils,
  EF.StrUtils,
  EF.Localization,
  EF.Logger,
  EF.Crypto,
  Kitto.Types,
  Kitto.Config,
  Kitto.Auth.TOTP,
  Kitto.Web.Application,
  Kitto.Web.Session;

var
  FJWTEngine: IKXJWTEngine;

procedure RegisterJWTEngine(const AEngine: IKXJWTEngine);
begin
  FJWTEngine := AEngine;
end;

function GetJWTEngine: IKXJWTEngine;
begin
  Result := FJWTEngine;
end;

// Returns the registered JWT engine, or raises a clear, actionable error when a
// JWT block is configured but no JWT-capable unit was linked into the app.
function RequireJWTEngine: IKXJWTEngine;
begin
  Result := FJWTEngine;
  if not Assigned(Result) then
    raise EKError.Create(_('Auth JWT is configured (a "JWT" block is present under Auth) ' +
      'but JWT support is not linked into this application. Add "Kitto.Auth.JWT" to your ' +
      'project''s UseKitto.pas.'));
end;

{ TKNullAuthenticator }

procedure TKNullAuthenticator.InternalDefineAuthData(const AAuthData: TEFNode);
begin
  // No authentication data required.
end;

function TKNullAuthenticator.GetIsAuthenticated: Boolean;
begin
  Result := True;
end;

function TKNullAuthenticator.InternalAuthenticate(const AAuthData: TEFNode): Boolean;
begin
  Result := True;
end;

function TKNullAuthenticator.SupportsPasswordChange: Boolean;
begin
  // No credentials are stored, so there is nothing to change. Without this the
  // base SetPassword — whose body is empty — would run and the dialog would
  // report success while writing nothing.
  Result := False;
end;

procedure TKNullAuthenticator.ResetPassword(const AParams: TEFNode);
begin
  raise EKError.Create(_('Password reset is not available: this application does not authenticate users.'));
end;

function TKNullAuthenticator.IsPasswordMatching(const ASuppliedPasswordHash,
  AStoredPasswordHash: string): Boolean;
begin
  // Never reached: authentication always succeeds without looking at a
  // password, and the password-change flow is refused by
  // SupportsPasswordChange before it gets here.
  Result := False;
end;

{ TKAuthenticatorRegistry }

class destructor TKAuthenticatorRegistry.Destroy;
begin
  FreeAndNil(FInstance);
end;

class function TKAuthenticatorRegistry.GetInstance: TKAuthenticatorRegistry;
begin
  if FInstance = nil then
    FInstance := TKAuthenticatorRegistry.Create;
  Result := FInstance;
end;

procedure TKAuthenticatorRegistry.RegisterClass(const AId: string; const AClass: TKAuthenticatorClass);
begin
  inherited RegisterClass(AId, AClass);
end;

{ TKAuthenticatorFactory }

function TKAuthenticatorFactory.CreateObject(const AClassId: string): TKAuthenticator;
begin
  Result := inherited CreateObject(AClassId) as TKAuthenticator;
end;

class destructor TKAuthenticatorFactory.Destroy;
begin
  FreeAndNil(FInstance);
end;

class function TKAuthenticatorFactory.GetInstance: TKAuthenticatorFactory;
begin
  if FInstance = nil then
    FInstance := TKAuthenticatorFactory.Create(TKAuthenticatorRegistry.Instance);
  Result := FInstance;
end;

{ TKAuthenticator }

function TKAuthenticator.GetAuthData: TEFNode;
begin
  Result := TKWebSession.Current.AuthData;
end;

class function TKAuthenticator.GetCurrent: TKAuthenticator;
begin
  Result := FCurrent;
end;

class procedure TKAuthenticator.SetCurrent(const AValue: TKAuthenticator);
begin
  FCurrent := AValue;
end;

procedure TKAuthenticator.AfterConstruction;
begin
  inherited;
  // Seeding the session's auth data is SESSION work, and the session is
  // thread-local and established per request by the engine: outside the request
  // pipeline there is none. Constructing any authenticator there -- a test, a
  // command-line tool, KIDE -- dereferenced nil and died in the constructor, and
  // that is why Kitto.MasterDetailTests had to be left out of the test project.
  // Inside the pipeline nothing changes: the session is always there by the time
  // an authenticator is built, so this ran unconditionally before and runs
  // unconditionally now.
  if Assigned(TKWebSession.Current) then
  begin
    DefineAuthData(TKWebSession.Current.AuthData);
    TKWebSession.Current.IsAuthenticated := False;
  end;
  // Object state, not session state — see GetIsBCrypted. Explicit even though
  // Delphi zeroes the field, to mirror Kitto1 and to keep the pairing with the
  // line above readable.
  FIsBCrypted := False;
end;

destructor TKAuthenticator.Destroy;
begin
  FreeAndNil(FJWTState);
  inherited;
end;

procedure TKAuthenticator.DefineAuthData(const AAuthData: TEFNode);
begin
  Assert(Assigned(AAuthData), 'Assigned(AAuthData)');

  InternalDefineAuthData(AAuthData);

  InternalDefaultToAuthData(AAuthData);
end;

function TKAuthenticator.GetIsAuthenticated: Boolean;
begin
  Result := TKWebSession.Current.IsAuthenticated;
end;

function TKAuthenticator.GetIsBCrypted: Boolean;
begin
  // Reads the authenticator's OWN field, not the session's: whether credentials
  // are BCrypt-hashed is a property of the configured authenticator class, the
  // same for every user, and it is set once in TKDBCryptAuthenticator's
  // AfterConstruction. This is what Kitto1 did (Kitto.Auth.pas:370-372 in the
  // 3.x sources).
  //
  // It used to read TKWebSession.Current.IsBCrypted, which could never be True:
  // the port moved AuthData, IsAuthenticated and this flag from the object to the
  // session — right for the first two, which ARE per-user — but only the getter
  // and the initialisation were moved, while the one writer that sets it True
  // kept writing the object field through the property. Nothing ever assigned
  // the session flag anything but False, so IsBCrypted always answered False and
  // the BCrypt branch of the change-password comparison was dead code. On top of
  // that, a per-session home cannot work here anyway: the authenticator is a
  // single instance per application, so its AfterConstruction runs once, in
  // whichever session happened to create it, and every other session would have
  // read False regardless.
  Result := FIsBCrypted;
end;

function TKAuthenticator.GetIsClearPassword: Boolean;
begin
  Result := True;
end;

function TKAuthenticator.GetPassword: string;
begin
  Result := '';
end;

function TKAuthenticator.GetMustChangePassword: Boolean;
begin
  Result := TKWebSession.Current.AuthData.GetInteger('MUST_CHANGE_PASSWORD') = 1;
end;

function TKAuthenticator.GetMustConfirmAccess: Boolean;
begin
  Result := TKWebSession.Current.AuthData.GetInteger('MUST_CONFIRM_ACCESS') = 1;
end;

function TKAuthenticator.GetUserName: string;
begin
  Result := 'PUBLIC';
end;

procedure TKAuthenticator.InternalBeforeAuthenticate(const AAuthData: TEFNode);
begin
end;

procedure TKAuthenticator.InternalDefaultToAuthData(const AAuthData: TEFNode);
begin
  ApplyConfigDefaults(AAuthData);
end;

procedure TKAuthenticator.ApplyConfigDefaults(const AAuthData: TEFNode);
var
  I: Integer;
  LDefaultNode: TEFNode;
  LDefaultsNode: TEFNode;
begin
  // Get meaningful defaults, from configuration.
  //
  // These come from Auth/Defaults, which is authored by whoever writes the
  // application config, so they are trusted and may legitimately carry a macro:
  // Auth/Defaults/Password: %ENV_VAR% pulls a service password from the
  // environment, %Config:...% reads another config node, and so on. They are
  // expanded HERE, as they enter the auth data from configuration.
  //
  // The credential a user TYPES at the login form must never be expanded (see
  // GetSuppliedUserName / GetSuppliedPasswordHash, which now compare it
  // verbatim): expanding it would let anyone type %Config:Auth/PassepartoutPassword%
  // and have it resolve to the real passepartout, logging in as any user. That
  // is why the expansion lives on the config side of the fence and not on the
  // supplied side.
  for I := 0 to AAuthData.ChildCount - 1 do
  begin
    LDefaultNode := Config.FindNode('Defaults/' + AAuthData.Children[I].Name);
    if Assigned(LDefaultNode) then
      AAuthData.Children[I].AsString := LDefaultNode.AsExpandedString
    else
      AAuthData.Children[I].AssignValue(nil);
  end;

  // Seed any EXTRA default that is not one of the standard auth items handled
  // above (UserName/Password/Language). This lets the config pre-set
  // an application-specific auth field the standard flow does not declare -- most
  // usefully the user profile that a %Auth:<field>% macro reads to resolve a
  // profile-dependent HomeView. Example: with
  //   Auth: <Authenticator>
  //     Defaults:
  //       UserName: SYSDBA
  //       Password: ...
  //       PROFILEID: ADMIN
  // %Auth:PROFILEID% resolves to ADMIN before login, so %Auth:PROFILEID%_Home is
  // found. A real login overwrites these with the user record's own fields (the
  // authenticator reads them from the DB), so a seeded value only stands in the
  // pre-/failed-authentication state -- which is exactly what a deliberate
  // default login, and a design-time preview (KIDEX) that cannot link an app's
  // custom authenticator, need. The name is the auth field the app reads, not a
  // fixed 'Profile' keyword: every app names its profile field its own way (SCM
  // uses PROFILEID). Trusted, config-authored, and expanded like the items above.
  LDefaultsNode := Config.FindNode('Defaults');
  if Assigned(LDefaultsNode) then
    for I := 0 to LDefaultsNode.ChildCount - 1 do
      if not Assigned(AAuthData.FindNode(LDefaultsNode.Children[I].Name)) then
        AAuthData.SetString(LDefaultsNode.Children[I].Name,
          LDefaultsNode.Children[I].AsExpandedString);
end;

function TKAuthenticator.SupportsPasswordChange: Boolean;
begin
  // Every password-based authenticator overrides SetPassword and can honour a
  // change. Those that do not own the credentials (Auth: LDAP) override this
  // with False, so callers can refuse instead of reporting a silent success.
  Result := True;
end;

function TKAuthenticator.EffectiveConfigNode: TEFTree;
begin
  Result := Config;
end;

procedure TKAuthenticator.SetJWTState(const AValue: TObject);
begin
  if FJWTState <> AValue then
  begin
    FJWTState.Free;
    FJWTState := AValue;
  end;
end;

function TKAuthenticator.IsJWTEnabled: Boolean;
begin
  // A JWT sub-node under the auth config turns on the token envelope; the base
  // then delegates issue/validate/clear to the registered IKXJWTEngine.
  Result := Assigned(Config.FindNode('JWT'));
end;

function TKAuthenticator.IssueToken: string;
begin
  if IsJWTEnabled then
    Result := RequireJWTEngine.IssueToken(Self)
  else
    Result := '';
end;

procedure TKAuthenticator.AuthorizeRequest;
begin
  // When a JWT envelope is configured, delegate to the engine to validate the
  // request token, hydrate the session and slide the expiration. Otherwise
  // there is nothing to do (plain session-cookie authenticators).
  if IsJWTEnabled then
    RequireJWTEngine.AuthorizeRequest(Self);
end;

procedure TKAuthenticator.Logout;
var
  LEngine: IKXJWTEngine;
begin
  // Clear the JWT cookie first (when configured) so the browser stops sending a
  // stale token, then drop the server-side auth data and session flag.
  if IsJWTEnabled then
  begin
    LEngine := GetJWTEngine;
    if Assigned(LEngine) then
      LEngine.ClearToken(Self);
  end;
  ClearAuthData;
  TKWebSession.Current.IsAuthenticated := False;
end;

procedure TKAuthenticator.SetPassword(const AValue: string);
begin
end;

procedure TKAuthenticator.RegisterNewUser(const AParams: TEFNode);
begin
  raise EKError.Create(_('Self-registration is not available with this login type.'));
end;

procedure TKAuthenticator.ClearAuthData;
begin
  // Under the session's auth lock: a page refresh of the same session, on
  // another thread, may be copying this tree right now (RenewSession).
  TKWebSession.Current.LockAuthData;
  try
    TKWebSession.Current.AuthData.Clear;
    DefineAuthData(TKWebSession.Current.AuthData);
  finally
    TKWebSession.Current.UnlockAuthData;
  end;
  // No user any more: back to the formats of the language and the defaults.
  TKWebSession.Current.RefreshUserFormats;
end;

procedure TKAuthenticator.InternalAfterAuthenticate(
  const AAuthData: TEFNode);
begin
end;

function TKAuthenticator.RehydrateAuthData(const AUserName: string;
  const AAuthData: TEFNode): Boolean;
begin
  // Default: nothing to reload. Overridden by authenticators that own a user
  // record (TKDBAuthenticator).
  Result := True;
end;

procedure TKAuthenticator.AssignSessionAuthData(const AAuthData: TEFNode);
begin
  // See ClearAuthData for the lock.
  TKWebSession.Current.LockAuthData;
  try
    TKWebSession.Current.AuthData.Assign(AAuthData);
  finally
    TKWebSession.Current.UnlockAuthData;
  end;
  // The user record may carry format preferences (UserFormats/UserFields).
  TKWebSession.Current.RefreshUserFormats;
end;

function TKAuthenticator.Authenticate(const AAuthData: TEFNode): Boolean;
var
  LOtpCode: string;
begin
  Assert(Assigned(AAuthData), 'Assigned(AAuthData)');

  Result := False;
  // The second-factor code, if the caller supplied one, is taken out of the
  // auth data before anything copies it to the session: it is a credential,
  // and the auth data is what the %Auth:...% macros read.
  LOtpCode := Trim(AAuthData.GetString('OtpCode'));
  AAuthData.DeleteNode('OtpCode');
  AAuthData.DeleteNode('SecondFactorRequired');
  // Make sure the macros are enabled while authenticating.
  AssignSessionAuthData(AAuthData);
  try
    InternalBeforeAuthenticate(AAuthData);
    Result := InternalAuthenticate(AAuthData);
    if Result then
      Result := CheckSecondFactor(AAuthData, LOtpCode);
    TKWebSession.Current.IsAuthenticated := Result;
    if Result then
    begin
      InternalAfterAuthenticate(AAuthData);
      // Pick up any data changed by InternalAfterAuthenticate.
      AssignSessionAuthData(AAuthData);
      // Issue the JWT cookie once the session carries the final identity, when a
      // JWT envelope is configured. The engine reads the user name and the
      // session claims (display name, database, language).
      if IsJWTEnabled then
        RequireJWTEngine.IssueToken(Self);
    end;
  finally
    if not Result then
      // Make sure we don't expand any macro that hasn't passed
      // authentication.
      Logout;
  end;
end;

function TKAuthenticator.CheckSecondFactor(const AAuthData: TEFNode;
  const AOtpCode: string): Boolean;
var
  LUserName: string;
  LEnabled: Boolean;
begin
  Result := True;
  if TwoFactorMode = tfmNone then
    Exit;
  // The passepartout is the technician's master key: it opens every account
  // as it always did, without the user's phone.
  if AAuthData.GetBoolean('IsPassepartoutAuthentication') then
    Exit;
  LUserName := AAuthData.GetString('UserName');
  LEnabled := IsTwoFactorEnabledFor(LUserName);
  AAuthData.SetBoolean('TwoFactorEnabled', LEnabled);
  if not LEnabled then
    Exit;
  if AOtpCode = '' then
  begin
    AAuthData.SetBoolean('SecondFactorRequired', True);
    Result := False;
  end
  else
  begin
    Result := VerifySecondFactor(LUserName, AOtpCode);
    if not Result then
      TEFLogger.Instance.LogFmt('Authentication refused for user %s: wrong second-factor code.',
        [LUserName], TEFLogger.LOG_DETAILED);
  end;
end;

{ TKTwoFactorData }

function TKTwoFactorData.IsEnabled: Boolean;
begin
  Result := Secret <> '';
end;

{ TKAuthenticator: second factor }

function TKAuthenticator.SupportsTwoFactor: Boolean;
begin
  Result := False;
end;

function TKAuthenticator.TwoFactorMode: TKTwoFactorMode;
var
  LValue: string;
begin
  Result := tfmNone;
  if not SupportsTwoFactor then
    Exit;
  LValue := Config.GetString('TwoFactor');
  if SameText(LValue, 'Optional') then
    Result := tfmOptional
  else if SameText(LValue, 'Required') then
    Result := tfmRequired
  else if (LValue <> '') and not SameText(LValue, 'None') then
    raise EKError.CreateFmt(_('Auth/TwoFactor: unknown value "%s" (None, Optional or Required).'), [LValue]);
end;

function TKAuthenticator.TwoFactorIssuer: string;
begin
  Result := Config.GetExpandedString('TwoFactor/Issuer');
  if Result = '' then
    Result := _(TKConfig.Instance.AppTitle);
end;

function TKAuthenticator.ReadTwoFactorData(const AUserName: string;
  out AData: TKTwoFactorData): Boolean;
begin
  AData := Default(TKTwoFactorData);
  Result := False;
end;

procedure TKAuthenticator.WriteTwoFactorData(const AUserName: string;
  const AData: TKTwoFactorData);
begin
  raise EKError.Create(_('This login type cannot store a second authentication factor.'));
end;

function TKAuthenticator.WriteTwoFactorLastStep(const AUserName: string;
  const AStep: Int64): Boolean;
var
  LData: TKTwoFactorData;
begin
  Result := ReadTwoFactorData(AUserName, LData) and (AStep > LData.LastStep);
  if Result then
  begin
    LData.LastStep := AStep;
    WriteTwoFactorData(AUserName, LData);
  end;
end;

procedure TKAuthenticator.WriteTwoFactorRecoveryCodes(const AUserName, AHashes: string);
var
  LData: TKTwoFactorData;
begin
  if ReadTwoFactorData(AUserName, LData) then
  begin
    LData.RecoveryCodes := AHashes;
    WriteTwoFactorData(AUserName, LData);
  end;
end;

function TKAuthenticator.EncryptTwoFactorSecret(const ASecret: string): string;
begin
  if (ASecret <> '') and TKConfig.Instance.Secrets.HasDataKey then
    Result := TKConfig.Instance.Secrets.EncryptData(ASecret)
  else
    Result := ASecret;
end;

function TKAuthenticator.DecryptTwoFactorSecret(const AStoredSecret: string): string;
begin
  if IsEncryptedData(AStoredSecret) then
    Result := TKConfig.Instance.Secrets.DecryptData(AStoredSecret)
  else
    Result := AStoredSecret;
end;

function TKAuthenticator.IsTwoFactorEnabledFor(const AUserName: string): Boolean;
var
  LData: TKTwoFactorData;
begin
  Result := (AUserName <> '') and ReadTwoFactorData(AUserName, LData) and LData.IsEnabled;
end;

function TKAuthenticator.VerifySecondFactor(const AUserName, ACode: string): Boolean;
var
  LData: TKTwoFactorData;
  LStep: Int64;
  LRemaining: string;
begin
  Result := False;
  if (AUserName = '') or (Trim(ACode) = '') then
    Exit;
  if not ReadTwoFactorData(AUserName, LData) or not LData.IsEnabled then
    Exit;
  if TKTOTP.IsNumericCode(ACode) then
    // The conditional write is what makes the code single-use when two
    // requests bring it at the same time: only one of them records the step.
    Result := TKTOTP.VerifyCode(LData.Secret, ACode, LData.LastStep, LStep)
      and WriteTwoFactorLastStep(AUserName, LStep)
  else if TKTOTP.ConsumeRecoveryCode(LData.RecoveryCodes, ACode, LRemaining) then
  begin
    WriteTwoFactorRecoveryCodes(AUserName, LRemaining);
    TEFLogger.Instance.LogFmt('User %s logged in with a recovery code (%d left).',
      [AUserName, TKTOTP.RecoveryCodeCount(LRemaining)], TEFLogger.LOG_ALWAYS);
    Result := True;
  end;
end;

function TKAuthenticator.EnableTwoFactor(const AUserName, ASecret, ACode: string;
  out ARecoveryCodes: TArray<string>): Boolean;
var
  LData: TKTwoFactorData;
  LStep: Int64;
begin
  ARecoveryCodes := [];
  Result := (AUserName <> '') and (ASecret <> '')
    and TKTOTP.VerifyCode(ASecret, ACode, 0, LStep);
  if not Result then
    Exit;
  ARecoveryCodes := TKTOTP.GenerateRecoveryCodes;
  LData.Secret := ASecret;
  // The code just typed is spent: it cannot also open the next login.
  LData.LastStep := LStep;
  LData.RecoveryCodes := TKTOTP.HashRecoveryCodes(ARecoveryCodes);
  WriteTwoFactorData(AUserName, LData);
  TEFLogger.Instance.LogFmt('Second factor turned on for user %s.', [AUserName], TEFLogger.LOG_ALWAYS);
end;

procedure TKAuthenticator.DisableTwoFactor(const AUserName: string);
begin
  WriteTwoFactorData(AUserName, Default(TKTwoFactorData));
  TEFLogger.Instance.LogFmt('Second factor turned off for user %s.', [AUserName], TEFLogger.LOG_ALWAYS);
end;

function TKAuthenticator.RenewTwoFactorRecoveryCodes(const AUserName: string): TArray<string>;
begin
  if not IsTwoFactorEnabledFor(AUserName) then
    raise EKError.Create(_('The second authentication factor is not active.'));
  Result := TKTOTP.GenerateRecoveryCodes;
  WriteTwoFactorRecoveryCodes(AUserName, TKTOTP.HashRecoveryCodes(Result));
end;

function TKAuthenticator.TwoFactorRecoveryCodeCount(const AUserName: string): Integer;
var
  LData: TKTwoFactorData;
begin
  if ReadTwoFactorData(AUserName, LData) then
    Result := TKTOTP.RecoveryCodeCount(LData.RecoveryCodes)
  else
    Result := 0;
end;

function TKAuthenticator.GetMustSetupTwoFactor: Boolean;
var
  LNode: TEFNode;
  LEnabled: Boolean;
begin
  Result := (TwoFactorMode = tfmRequired) and IsAuthenticated
    and not AuthData.GetBoolean('IsPassepartoutAuthentication');
  if not Result then
    Exit;
  // Asked on every request by the imposed-step gate: the answer is kept in
  // the auth data, set at the login and by the setup. A session rebuilt from
  // a token (RehydrateAuthData) does not have it, and reads it once.
  LNode := AuthData.FindNode('TwoFactorEnabled');
  if Assigned(LNode) then
    LEnabled := LNode.AsBoolean
  else
  begin
    LEnabled := IsTwoFactorEnabledFor(UserName);
    TKWebSession.Current.LockAuthData;
    try
      AuthData.SetBoolean('TwoFactorEnabled', LEnabled);
    finally
      TKWebSession.Current.UnlockAuthData;
    end;
  end;
  Result := not LEnabled;
end;

{ TKClassicAuthenticator }

function TKClassicAuthenticator.GetPassword: string;
begin
  Result := TKWebSession.Current.AuthData.GetString('Password');
end;

function TKClassicAuthenticator.GetUserName: string;
begin
  Result := TKWebSession.Current.AuthData.GetString('UserName');
end;

procedure TKClassicAuthenticator.InternalDefineAuthData(const AAuthData: TEFNode);
begin
  DefineStandardAuthData(AAuthData);
end;

procedure TKClassicAuthenticator.DefineStandardAuthData(const AAuthData: TEFNode);
begin
  AAuthData.SetString('UserName', '');
  AAuthData.SetString('Password', '');
  AAuthData.SetString('Language', '');
end;

initialization
  TKAuthenticatorRegistry.Instance.RegisterClass(NODE_NULL_VALUE, TKNullAuthenticator);

finalization
  TKAuthenticatorRegistry.Instance.UnregisterClass(NODE_NULL_VALUE);

end.

