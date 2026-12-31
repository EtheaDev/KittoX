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
///  Typed config readers for the e-mail domain (Config.yaml node <c>Email</c>
///  and its <c>SMTP</c> servers). Part of the per-domain organization of the
///  config metadata. Each class reads its subtree once into typed fields (see
///  TKConfigReader) AND carries the [YamlNode]/[YamlSubNode] attributes that
///  KIDE reads via RTTI to drive the Config editor.
///
///  A server is looked up by name, so an application can declare several and
///  pick one per message: the tool that sends mail reads <c>Email/SMTP/Default</c>
///  unless told otherwise.
///  <para>The mailboxes the application reads its incoming mail from are under
///  <c>Email/IMAP/&lt;Name&gt;</c> (Kitto.Email.Receive), with the same
///  organization.</para>
/// </summary>
unit Kitto.Config.Email;

{$I Kitto.Defines.inc}

interface

uses
  EF.Tree,
  EF.YAML.Attributes,
  Kitto.Config.Reader;

const
  /// <summary>The mailbox read when none is named.</summary>
  KX_IMAP_DEF_ACCOUNT = 'Default';
  /// <summary>The archive used when the mailbox names none: it writes each
  /// message to the log and stores nothing.</summary>
  KX_IMAP_DEF_ARCHIVE = 'Log';
  KX_IMAP_DEF_PORT = 993;
  KX_IMAP_DEF_FOLDER = 'INBOX';
  KX_IMAP_DEF_MAXMESSAGES = 50;
  KX_IMAP_DEF_TIMEOUTMS = 30000;
  /// <summary>Values of AfterRead.</summary>
  KX_IMAP_AFTER_MARKSEEN = 'MarkSeen';
  KX_IMAP_AFTER_MOVE = 'Move';
  KX_IMAP_AFTER_DELETE = 'Delete';
  KX_IMAP_AFTER_LEAVE = 'Leave';
  /// <summary>Values of TLSMode, for SMTP and IMAP alike.</summary>
  KX_TLS_EXPLICIT = 'Explicit';
  KX_TLS_IMPLICIT = 'Implicit';
  KX_TLS_REQUIRED = 'Required';
  /// <summary>Accepted as Required. The SMTP tool used to be fixed on Required,
  /// and configurations written then say Require; when TLSMode came in, that
  /// spelling fell back to Explicit without a word.</summary>
  KX_TLS_REQUIRE_ALIAS = 'Require';
  /// <summary>Values of OutboundMessages/DeliveryMode.</summary>
  KX_OUTBOX_DELIVERY_SEND = 'Send';
  KX_OUTBOX_DELIVERY_FOLDER = 'Folder';
  KX_OUTBOX_DELIVERY_NONE = 'None';
  KX_OUTBOX_DEF_TABLE = 'KITTO_OUTBOUND_MESSAGES';
  KX_OUTBOX_DEF_POLLINTERVAL = 60;
  KX_OUTBOX_MIN_POLLINTERVAL = 5;
  KX_OUTBOX_DEF_MAXATTEMPTS = 5;
  KX_OUTBOX_ATTACHMENT_FAIL = 'Fail';
  KX_OUTBOX_ATTACHMENT_SKIP = 'Skip';

type
  /// <summary>
  ///  Settings of one SMTP server.
  ///  YAML path: Email/SMTP/&lt;Name&gt; (the framework reads 'Default' unless
  ///  a tool names another one).
  /// </summary>
  /// <example>
  ///  Email:
  ///    SMTP:
  ///      Default:
  ///        HostName: smtp.example.com
  ///        Port: 587
  ///        UserName: user@example.com
  ///        Password: secret
  ///        UseTLS: True
  ///        TLSMode: Explicit
  ///        From: My Application <noreply@example.com>
  /// </example>
  TKSMTPConfig = class(TKConfigReader)
  private
    FFrom: string;
    FHostName: string;
    FPort: Integer;
    FUserName: string;
    FPassword: string;
    FUseTLS: Boolean;
    FTLSMode: string;
    FVerifyCertificate: Boolean;
  protected
    procedure ReadConfig; override;
  public
    [YamlNode('HostName', 'SMTP server host name')]
    property HostName: string read FHostName;

    [YamlNode('Port', '25', 'SMTP server port. Usually 25 without encryption, 587 with explicit TLS (STARTTLS), 465 with implicit TLS')]
    property Port: Integer read FPort;

    [YamlNode('UserName', 'User name for SMTP authentication. Leave empty on a server that does not authenticate')]
    property UserName: string read FUserName;

    [YamlNode('Password', 'Password for SMTP authentication')]
    property Password: string read FPassword;

    [YamlNode('UseTLS', 'True', 'Encrypt the connection. Leave it on unless the server truly does not support TLS: without it the credentials travel in clear')]
    property UseTLS: Boolean read FUseTLS;

    [YamlNode('TLSMode', 'Explicit', 'How TLS is established: Explicit (STARTTLS on the plain port, the usual choice on 587) | Implicit (TLS from the first byte, port 465) | Required (explicit, and refuse to send if the server does not offer it)')]
    [YamlEnumValue('Explicit', 'STARTTLS on the plain port (usually 587)')]
    [YamlEnumValue('Implicit', 'TLS from the first byte (port 465)')]
    [YamlEnumValue('Required', 'Explicit, and refuse to send if the server does not offer it')]
    property TLSMode: string read FTLSMode;

    [YamlNode('VerifyCertificate', 'True', 'Check the server certificate. Set to False only for an internal server with a self-signed certificate, knowing that the connection is then open to interception')]
    property VerifyCertificate: Boolean read FVerifyCertificate;

    [YamlNode('From', 'The sender of the messages the outbound queue (OutboundMessages) sends through this server, as Name <address>')]
    property From: string read FFrom;
  end;

  /// <summary>
  ///  Settings of one mailbox the application reads its incoming mail from.
  ///  YAML path: Email/IMAP/&lt;Name&gt; (the framework reads 'Default' unless
  ///  a tool or the code names another one).
  /// </summary>
  /// <example>
  ///  Email:
  ///    IMAP:
  ///      Default:
  ///        HostName: imap.example.com
  ///        UserName: %SCM_IMAP_USER%
  ///        Password: %SCM_IMAP_PASSWORD%
  ///        Archive: SCM
  ///        AfterRead: Move
  ///        MoveToFolder: Archived
  ///        PollInterval: 5
  /// </example>
  TKIMAPConfig = class(TKConfigReader)
  private
    FHostName: string;
    FPort: Integer;
    FUserName: string;
    FPassword: string;
    FUseTLS: Boolean;
    FTLSMode: string;
    FVerifyCertificate: Boolean;
    FFolder: string;
    FAfterRead: string;
    FMoveToFolder: string;
    FMaxMessages: Integer;
    FPollInterval: Integer;
    FArchive: string;
    FTimeoutMs: Integer;
  protected
    procedure ReadConfig; override;
  public
    [YamlNode('HostName', 'IMAP server host name')]
    property HostName: string read FHostName;

    [YamlNode('Port', '993', 'IMAP server port. 993 with implicit TLS (the usual choice), 143 without encryption or with explicit TLS (STARTTLS)')]
    property Port: Integer read FPort;

    [YamlNode('UserName', 'User name of the mailbox, usually its e-mail address. Write it as a macro (%ENV_VAR%), not in clear')]
    property UserName: string read FUserName;

    [YamlNode('Password', 'Password of the mailbox. A provider that asks for two-step verification (Gmail, Outlook.com) wants an app password here. Write it as a macro (%ENV_VAR%), not in clear')]
    property Password: string read FPassword;

    [YamlNode('UseTLS', 'True', 'Encrypt the connection. Leave it on unless the server truly does not support TLS: without it the credentials travel in clear')]
    property UseTLS: Boolean read FUseTLS;

    [YamlNode('TLSMode', 'Implicit', 'How TLS is established: Implicit (TLS from the first byte, port 993, the usual choice) | Explicit (STARTTLS on port 143) | Required (explicit, and refuse to read if the server does not offer it)')]
    [YamlEnumValue('Implicit', 'TLS from the first byte (port 993)')]
    [YamlEnumValue('Explicit', 'STARTTLS on the plain port (143)')]
    [YamlEnumValue('Required', 'Explicit, and refuse to read if the server does not offer it')]
    property TLSMode: string read FTLSMode;

    [YamlNode('VerifyCertificate', 'True', 'Check the server certificate. Set to False only for an internal server with a self-signed certificate, knowing that the connection is then open to interception')]
    property VerifyCertificate: Boolean read FVerifyCertificate;

    [YamlNode('Folder', 'INBOX', 'The folder to read. Only the messages not yet read (without the Seen flag) are taken')]
    property Folder: string read FFolder;

    [YamlNode('AfterRead', 'MarkSeen', 'What to do on the server with a message once it is archived: MarkSeen (mark it as read) | Move (to MoveToFolder) | Delete | Leave (touch nothing: it is read again each time, and the archive skips it as a duplicate)')]
    [YamlEnumValue('MarkSeen', 'Mark the message as read')]
    [YamlEnumValue('Move', 'Move the message to MoveToFolder')]
    [YamlEnumValue('Delete', 'Delete the message from the server')]
    [YamlEnumValue('Leave', 'Leave the message as it is')]
    property AfterRead: string read FAfterRead;

    [YamlNode('MoveToFolder', 'The folder messages are moved to when AfterRead is Move. It must exist on the server')]
    property MoveToFolder: string read FMoveToFolder;

    [YamlNode('MaxMessages', '50', 'At most this many messages are read at a time, the oldest first; the others wait for the next time')]
    property MaxMessages: Integer read FMaxMessages;

    [YamlNode('PollInterval', '0', 'Minutes between two automatic readings of the mailbox, done by the server in the background. 0 reads only on request (the ReceiveEmail tool, or the code)')]
    property PollInterval: Integer read FPollInterval;

    [YamlNode('Archive', 'Log', 'Where the messages read are stored: the name an archive is registered with by the application (TKXReceivedEmailArchiveRegistry). Log writes each message to the log and stores nothing')]
    property Archive: string read FArchive;

    [YamlNode('TimeoutMs', '30000', 'How long to wait for the server, in milliseconds, to connect and for each answer')]
    property TimeoutMs: Integer read FTimeoutMs;
  end;

  /// <summary>
  ///  E-mail settings from Config.yaml.
  ///  YAML path: Email
  /// </summary>
  TKEmailConfig = class(TKConfigReader)
  private
    FSMTP: TKSMTPConfig;
    FIMAP: TKIMAPConfig;
  protected
    procedure ReadConfig; override;
  public
    destructor Destroy; override;

    /// <summary>
    ///  The default SMTP server, i.e. Email/SMTP/Default. Servers declared
    ///  under other names are read by name from the node itself; this property
    ///  exists so the common case is typed, and so KIDE has something to show.
    ///  SMTP is a container: each child is one named server (Default, ...), so
    ///  the RTTI marker is [YamlContainer] and the validator descends into every
    ///  named entry rather than treating 'Default' as an unknown node.
    /// </summary>
    [YamlContainer('SMTP', TKSMTPConfig, 'SMTP servers, by name. The framework uses the one called Default unless a tool names another')]
    property SMTP: TKSMTPConfig read FSMTP;

    /// <summary>
    ///  The default mailbox, i.e. Email/IMAP/Default; the others are read by
    ///  name from the node itself, as for SMTP.
    /// </summary>
    [YamlContainer('IMAP', TKIMAPConfig, 'Mailboxes the application reads its incoming mail from, by name. The framework reads the one called Default unless a tool names another')]
    property IMAP: TKIMAPConfig read FIMAP;
  end;

  /// <summary>
  ///  Settings of the queue of outbound messages (e-mail and SMS) that the
  ///  server sends in the background (Kitto.OutboundMessages). The servers
  ///  are those of Email/SMTP and the accounts those of SMS/Accounts: this
  ///  node holds only what the queue itself needs.
  ///  YAML path: OutboundMessages
  /// </summary>
  /// <example>
  ///  OutboundMessages:
  ///    DeliveryMode: Send
  ///    PollInterval: 60
  ///    MaxAttempts: 5
  /// </example>
  TKOutboundMessagesConfig = class(TKConfigReader)
  private
    FDeliveryMode: string;
    FFolder: string;
    FPollInterval: Integer;
    FMaxAttempts: Integer;
    FTableName: string;
    FSendInBackground: Boolean;
    FMissingAttachment: string;
    FBodyStyle: string;
  protected
    procedure ReadConfig; override;
  public
    [YamlNode('DeliveryMode', 'None', 'What happens to the queued messages: Send (e-mail through Email/SMTP, SMS through SMS/Accounts) | Folder (written as files to Folder, for development and tests) | None (they stay in the queue)')]
    [YamlEnumValue('Send', 'E-mail through the SMTP servers of Email/SMTP, SMS through the accounts of SMS/Accounts')]
    [YamlEnumValue('Folder', 'Each message written to Folder: <Id>.eml for an e-mail, <Id>.sms.txt for an SMS')]
    [YamlEnumValue('None', 'Nothing is sent: the messages stay in the queue')]
    property DeliveryMode: string read FDeliveryMode;

    [YamlNode('Folder', '%HOME_PATH%Outbox', 'Where DeliveryMode: Folder writes the messages')]
    property Folder: string read FFolder;

    [YamlNode('PollInterval', '60', 'Seconds between two rounds of the background sender (at least 5). Queuing a message wakes it up before')]
    property PollInterval: Integer read FPollInterval;

    [YamlNode('MaxAttempts', '5', 'Attempts before a message is given up as Failed; the wait between two grows: 2, 4, 8, 16 minutes')]
    property MaxAttempts: Integer read FMaxAttempts;

    [YamlNode('TableName', 'KITTO_OUTBOUND_MESSAGES', 'The table of the queue, in the default database')]
    property TableName: string read FTableName;

    [YamlNode('SendInBackground', 'True', 'False stops the framework from sending in the background: the application calls TKXOutbox.Process itself (for instance once per database)')]
    property SendInBackground: Boolean read FSendInBackground;

    [YamlNode('MissingAttachment', 'Fail', 'What happens to an e-mail whose attachment no longer exists: Fail (a failed attempt) | Skip (sent without it)')]
    [YamlEnumValue('Fail', 'The attempt fails, and the message is tried again')]
    [YamlEnumValue('Skip', 'The e-mail is sent without the attachment, and the log says so')]
    property MissingAttachment: string read FMissingAttachment;

    [YamlNode('BodyStyle', '', 'CSS style of the HTML body of the e-mail, e.g. font-family: Arial, sans-serif; font-size: 14px')]
    property BodyStyle: string read FBodyStyle;
  end;

/// <summary>
///  True if AValue is a TLSMode the SMTP and IMAP clients understand
///  (Explicit, Implicit, Required or its older spelling Require; case
///  ignored). A value outside the list used to fall back silently to the
///  default: the clients now refuse it instead.
/// </summary>
function IsValidTLSMode(const AValue: string): Boolean;

/// <summary>True if AValue asks for Required (Require included).</summary>
function IsRequiredTLSMode(const AValue: string): Boolean;

implementation

uses
  System.SysUtils;

function IsValidTLSMode(const AValue: string): Boolean;
begin
  Result := SameText(AValue, KX_TLS_EXPLICIT) or SameText(AValue, KX_TLS_IMPLICIT)
    or IsRequiredTLSMode(AValue);
end;

function IsRequiredTLSMode(const AValue: string): Boolean;
begin
  Result := SameText(AValue, KX_TLS_REQUIRED) or SameText(AValue, KX_TLS_REQUIRE_ALIAS);
end;

{ TKSMTPConfig }

procedure TKSMTPConfig.ReadConfig;
begin
  FHostName := GetExpandedString('HostName');
  FPort := GetInteger('Port', 25);
  FUserName := GetExpandedString('UserName');
  FPassword := GetExpandedString('Password');
  FUseTLS := GetBoolean('UseTLS', True);
  FTLSMode := GetString('TLSMode', 'Explicit');
  // On by default: an unverified certificate makes the encryption pointless
  // against anyone able to sit in the middle.
  FVerifyCertificate := GetBoolean('VerifyCertificate', True);
  FFrom := GetExpandedString('From');
end;

{ TKOutboundMessagesConfig }

procedure TKOutboundMessagesConfig.ReadConfig;
begin
  FDeliveryMode := GetString('DeliveryMode', KX_OUTBOX_DELIVERY_NONE);
  // Expanded by the reader of the queue, with the macros of the application.
  FFolder := GetString('Folder', '%HOME_PATH%Outbox');
  FPollInterval := GetInteger('PollInterval', KX_OUTBOX_DEF_POLLINTERVAL);
  if FPollInterval < KX_OUTBOX_MIN_POLLINTERVAL then
    FPollInterval := KX_OUTBOX_MIN_POLLINTERVAL;
  FMaxAttempts := GetInteger('MaxAttempts', KX_OUTBOX_DEF_MAXATTEMPTS);
  if FMaxAttempts < 1 then
    FMaxAttempts := 1;
  FTableName := GetString('TableName', KX_OUTBOX_DEF_TABLE);
  FSendInBackground := GetBoolean('SendInBackground', True);
  FMissingAttachment := GetString('MissingAttachment', KX_OUTBOX_ATTACHMENT_FAIL);
  FBodyStyle := GetString('BodyStyle');
end;

{ TKIMAPConfig }

procedure TKIMAPConfig.ReadConfig;
begin
  FHostName := GetExpandedString('HostName');
  FPort := GetInteger('Port', KX_IMAP_DEF_PORT);
  FUserName := GetExpandedString('UserName');
  FPassword := GetExpandedString('Password');
  FUseTLS := GetBoolean('UseTLS', True);
  FTLSMode := GetString('TLSMode', 'Implicit');
  FVerifyCertificate := GetBoolean('VerifyCertificate', True);
  FFolder := GetExpandedString('Folder', KX_IMAP_DEF_FOLDER);
  FAfterRead := GetString('AfterRead', KX_IMAP_AFTER_MARKSEEN);
  FMoveToFolder := GetExpandedString('MoveToFolder');
  FMaxMessages := GetInteger('MaxMessages', KX_IMAP_DEF_MAXMESSAGES);
  FPollInterval := GetInteger('PollInterval', 0);
  FArchive := GetString('Archive', KX_IMAP_DEF_ARCHIVE);
  FTimeoutMs := GetInteger('TimeoutMs', KX_IMAP_DEF_TIMEOUTMS);
end;

{ TKEmailConfig }

procedure TKEmailConfig.ReadConfig;
begin
  if FSMTP = nil then
    FSMTP := TKSMTPConfig.Create(SubNode('SMTP/Default'))
  else
    FSMTP.Refresh(SubNode('SMTP/Default'));
  if FIMAP = nil then
    FIMAP := TKIMAPConfig.Create(SubNode('IMAP/Default'))
  else
    FIMAP.Refresh(SubNode('IMAP/Default'));
end;

destructor TKEmailConfig.Destroy;
begin
  FIMAP.Free;
  FSMTP.Free;
  inherited;
end;

end.
