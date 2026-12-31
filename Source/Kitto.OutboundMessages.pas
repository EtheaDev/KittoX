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
///  The queue of outbound messages: e-mail and SMS written to a table by the
///  application and sent later, in the background, by the server.
///  <para>Queuing writes in the transaction in progress (that of a save or of
///  a tool), so a message exists only if the data it is about was saved. A
///  thread started with the web engine sends what is due every PollInterval
///  seconds, through the SMTP servers of Email/SMTP and the SMS accounts of
///  SMS/Accounts; a message that fails is tried again after 2, 4, 8, 16
///  minutes, then left as Failed with its error, for an operator to retry.</para>
///  <para>A confidential message (credentials) keeps its text only until it is
///  sent or given up: then the text is replaced.</para>
///  <para>Each row is taken by one sender at a time (a conditional update), so
///  two instances of the application on the same database do not send a
///  message twice.</para>
///  <para>Configuration: node OutboundMessages of Config.yaml
///  (TKOutboundMessagesConfig); the sender of the e-mail is the From of the
///  SMTP server. The table: see the DDL in the documentation (Outbound
///  messages); the application may add columns of its own, with a default or
///  nullable, and fill them in the same transaction with the Id that
///  EnqueueEmail returns.</para>
/// </summary>
unit Kitto.OutboundMessages;

{$I Kitto.Defines.inc}

interface

uses
  System.SysUtils,
  System.Classes,
  System.SyncObjs,
  IdMessage,
  IdMessageBuilder,
  EF.Tree,
  EF.DB,
  Kitto.Types;

const
  /// <summary>Values of the column STATUS.</summary>
  KX_OUTBOX_QUEUED = 'Queued';
  KX_OUTBOX_SENDING = 'Sending';
  KX_OUTBOX_SENT = 'Sent';
  KX_OUTBOX_FAILED = 'Failed';
  KX_OUTBOX_CANCELLED = 'Cancelled';
  /// <summary>Values of the column CHANNEL.</summary>
  KX_OUTBOX_EMAIL = 'Email';
  KX_OUTBOX_SMS = 'SMS';
  /// <summary>Lengths of the columns that are cut to fit.</summary>
  KX_OUTBOX_SUBJECT_LENGTH = 200;
  KX_OUTBOX_ERROR_LENGTH = 1000;
  /// <summary>How many messages a round sends at most.</summary>
  KX_OUTBOX_BATCH_SIZE = 50;

type
  EKXOutboxError = class(EKError);

  /// <summary>One message of the queue.</summary>
  TKXOutboundMessage = record
    /// <summary>Set by Enqueue; read from the table when sending.</summary>
    Id: string;
    /// <summary>KX_OUTBOX_EMAIL or KX_OUTBOX_SMS.</summary>
    Channel: string;
    /// <summary>Free text of the application (what the message is about),
    /// for the view of the queue and for its own queries.</summary>
    MessageType: string;
    /// <summary>Free text of the application, typically the key of the record
    /// the message is about.</summary>
    ReferenceId: string;
    /// <summary>The SMTP server (Email/SMTP/&lt;Name&gt;) or the SMS account
    /// (SMS/Accounts/&lt;Name&gt;) to send through; empty is Default.</summary>
    AccountName: string;
    /// <summary>E-mail address or phone number.</summary>
    Recipient: string;
    RecipientName: string;
    /// <summary>E-mail only; cut to KX_OUTBOX_SUBJECT_LENGTH characters.</summary>
    Subject: string;
    /// <summary>The text. An e-mail body with HTML tags is sent as HTML with a
    /// plain text alternative; otherwise as plain text.</summary>
    Body: string;
    /// <summary>E-mail only: a file to attach, and the name it gets in the
    /// message (empty: its own name).</summary>
    AttachmentPath: string;
    AttachmentName: string;
    /// <summary>The text is removed once the message is sent or given up.</summary>
    IsConfidential: Boolean;
    /// <summary>Not sent before this time; 0 is as soon as possible.</summary>
    NotBefore: TDateTime;
    /// <summary>Read from the table when sending: attempts made so far.</summary>
    Attempts: Integer;

    /// <summary>An e-mail message, to complete and queue.</summary>
    class function Email(const ARecipient, ASubject, ABody: string): TKXOutboundMessage; static;
    /// <summary>An SMS message, to complete and queue.</summary>
    class function SMS(const ARecipient, AText: string): TKXOutboundMessage; static;
  end;

  /// <summary>What a queue works with. FromConfig reads it from Config.yaml;
  /// a test or a special host fills it by hand.</summary>
  TKXOutboxSettings = record
    TableName: string;
    /// <summary>Send, Folder or None (KX_OUTBOX_DELIVERY_*).</summary>
    DeliveryMode: string;
    /// <summary>Where Folder writes the messages, expanded.</summary>
    Folder: string;
    MaxAttempts: Integer;
    /// <summary>The node Email/SMTP, whose children are the servers; nil when
    /// there is none.</summary>
    SMTPNode: TEFTree;
    /// <summary>The sender of an e-mail whose server has no From (in Folder
    /// mode, and when no server is configured).</summary>
    DefaultSender: string;
    /// <summary>Fail or Skip (KX_OUTBOX_ATTACHMENT_*): what happens to an
    /// e-mail whose attachment no longer exists.</summary>
    MissingAttachment: string;
    /// <summary>CSS style of the HTML body; '' leaves it unstyled.</summary>
    BodyStyle: string;

    class function FromConfig: TKXOutboxSettings; static;
  end;

  /// <summary>Called before each round, with the connection of the queue: an
  /// application queues there what has become due (scheduled notices).</summary>
  TKXOutboxBeforeProcessEvent = reference to procedure(const ADatabase: TEFDBConnection);

  /// <summary>Called when an e-mail is built, before the builder fills the
  /// message: set a Reply-To on AEmail, add an inline image to ABuilder
  /// (HtmlFiles.Add(FileName, ContentId), referred to as cid:ContentId).</summary>
  TKXOutboxBuildEmailEvent = reference to procedure(const AMessage: TKXOutboundMessage;
    const AEmail: TIdMessage; const ABuilder: TIdMessageBuilderHtml);

  /// <summary>Called before a message is delivered: set AHandled to deliver it
  /// in another way. An exception counts as a failed attempt.</summary>
  TKXOutboxDeliverEvent = reference to procedure(const AMessage: TKXOutboundMessage;
    var AHandled: Boolean);

  /// <summary>Called once a message is sent and marked Sent, with the
  /// connection of the queue: the application marks there what the message
  /// was about. An exception is logged; the message stays Sent.</summary>
  TKXOutboxAfterDeliverEvent = reference to procedure(const AMessage: TKXOutboundMessage;
    const ADatabase: TEFDBConnection);

  /// <summary>Called once a message is given up as Failed, after its last
  /// attempt, with the error of that attempt. An exception is logged.</summary>
  TKXOutboxAfterGiveUpEvent = reference to procedure(const AMessage: TKXOutboundMessage;
    const AError: string; const ADatabase: TEFDBConnection);

  /// <summary>The databases the background sender serves, each with its own
  /// queue table: one per tenant, for instance. Empty: the default
  /// database.</summary>
  TKXOutboxDatabasesEvent = reference to procedure(var ANames: TArray<string>);

  /// <summary>
  ///  The queue on one database. The class methods work on the default
  ///  database with the settings of Config.yaml, and are what an application
  ///  normally calls; an instance is for another connection or other settings.
  /// </summary>
  TKXOutbox = class
  strict private
    class var FSender: TThread;
    class var FLock: TObject;
  private
    FDatabase: TEFDBConnection;
    FSettings: TKXOutboxSettings;
    FOnBeforeProcess: TKXOutboxBeforeProcessEvent;
    FOnBuildEmail: TKXOutboxBuildEmailEvent;
    FOnDeliver: TKXOutboxDeliverEvent;
    FOnAfterDeliver: TKXOutboxAfterDeliverEvent;
    FOnAfterGiveUp: TKXOutboxAfterGiveUpEvent;
    function ExecuteCommand(const ASQL: string; const AParams: array of string;
      const AValues: array of Variant): Integer;
    function ReadMessage(const AId: string; out AMessage: TKXOutboundMessage;
      out AStatus: string): Boolean;
    function Claim(const AId: string): Boolean;
    procedure Deliver(const AMessage: TKXOutboundMessage);
    procedure DeliverToFolder(const AMessage: TKXOutboundMessage);
    procedure MarkSent(const AMessage: TKXOutboundMessage);
    /// <summary>True if the message was given up (Failed).</summary>
    function MarkFailed(const AMessage: TKXOutboundMessage; const AError: string): Boolean;
    function FindServerNode(const AAccountName: string): TEFTree;
    function GetSender(const AServerNode: TEFTree): string;
  public
    /// <summary>Fills AEmail with AMessage: sender (the From of its SMTP
    /// server), recipient, subject, HTML body with a plain text alternative
    /// (or plain text), the attachment; then calls OnBuildEmail.</summary>
    procedure BuildEmail(const AMessage: TKXOutboundMessage; const AEmail: TIdMessage);

    /// <summary>
    ///  Replaces the text of a confidential message once it is sent or given
    ///  up. Translated when written.
    /// </summary>
    class function ConfidentialPlaceholder: string;

    /// <summary>Called on every queue created afterwards, as its
    /// OnBeforeProcess, OnBuildEmail, OnDeliver, OnAfterDeliver and
    /// OnAfterGiveUp. Set them at start.</summary>
    class var BeforeProcessHandler: TKXOutboxBeforeProcessEvent;
    class var BuildEmailHandler: TKXOutboxBuildEmailEvent;
    class var DeliverHandler: TKXOutboxDeliverEvent;
    class var AfterDeliverHandler: TKXOutboxAfterDeliverEvent;
    class var AfterGiveUpHandler: TKXOutboxAfterGiveUpEvent;

    /// <summary>
    ///  Set by an application with a database per tenant: at every round the
    ///  background sender asks it which databases to serve, and processes
    ///  each in TKConfig.RunInDatabase, so that what the handlers above read
    ///  through TKConfig.Database is that database. One that fails is logged
    ///  and the others go on. Not set: the default database.
    /// </summary>
    class var DatabasesHandler: TKXOutboxDatabasesEvent;

    /// <summary>One round of the background sender: Process on every
    /// database of DatabasesHandler, or on the default one. Returns the
    /// messages handled.</summary>
    class function ProcessAll: Integer;

    /// <summary>
    ///  False keeps StartSending from starting anything. A host that loads an
    ///  application without being it (the KIDEX preview) clears it: sending
    ///  from there would send the real server's mail.
    /// </summary>
    class var SendingEnabled: Boolean;

    class constructor Create;
    class destructor Destroy;

    constructor Create(const ADatabase: TEFDBConnection; const ASettings: TKXOutboxSettings);

    /// <summary>
    ///  Writes AMessage to the queue, in the transaction in progress on the
    ///  database, and returns its Id. Without a recipient it does nothing and
    ///  returns ''.
    /// </summary>
    function Enqueue(const AMessage: TKXOutboundMessage): string;

    /// <summary>
    ///  One round: calls OnBeforeProcess, then sends the messages that are due
    ///  (at most KX_OUTBOX_BATCH_SIZE) and returns how many it tried. A message
    ///  that fails does not stop the others. With DeliveryMode None it sends
    ///  nothing.
    /// </summary>
    function ProcessQueue: Integer;

    /// <summary>Puts back in the queue a message that Failed, with its attempts
    /// reset. Raises EKXOutboxError for a message in another state, and for a
    /// confidential one, whose text is gone.</summary>
    procedure Retry(const AId: string);

    /// <summary>Cancels a message that is Queued or Failed; a confidential
    /// one loses its text. Raises EKXOutboxError in another state.</summary>
    procedure Cancel(const AId: string);

    /// <summary>The STATUS of the message AId, '' if there is none.</summary>
    function GetStatus(const AId: string): string;

    property Database: TEFDBConnection read FDatabase;
    property Settings: TKXOutboxSettings read FSettings;
    property OnBeforeProcess: TKXOutboxBeforeProcessEvent read FOnBeforeProcess write FOnBeforeProcess;
    property OnBuildEmail: TKXOutboxBuildEmailEvent read FOnBuildEmail write FOnBuildEmail;
    property OnDeliver: TKXOutboxDeliverEvent read FOnDeliver write FOnDeliver;
    property OnAfterDeliver: TKXOutboxAfterDeliverEvent read FOnAfterDeliver write FOnAfterDeliver;
    property OnAfterGiveUp: TKXOutboxAfterGiveUpEvent read FOnAfterGiveUp write FOnAfterGiveUp;

    /// <summary>Queues AMessage on the default database (TKConfig.Database),
    /// in the transaction in progress, and wakes the sender.</summary>
    class function EnqueueMessage(const AMessage: TKXOutboundMessage): string;

    /// <summary>Queues an e-mail on the default database, in the transaction
    /// in progress, and returns its Id ('' without a recipient).</summary>
    class function EnqueueEmail(const ARecipient, ASubject, ABody: string;
      const AMessageType: string = ''; const AReferenceId: string = '';
      const ARecipientName: string = ''; const AAttachmentPath: string = '';
      const AAttachmentName: string = ''; const AIsConfidential: Boolean = False;
      const AServerName: string = ''): string;

    /// <summary>Queues an SMS on the default database, in the transaction in
    /// progress, and returns its Id ('' without a recipient).</summary>
    class function EnqueueSMS(const ARecipient, AText: string;
      const AMessageType: string = ''; const AReferenceId: string = '';
      const AIsConfidential: Boolean = False; const AAccountName: string = ''): string;

    /// <summary>One round on ADatabase (nil: the default database), with the
    /// settings of Config.yaml. For an application that sends by itself
    /// (SendInBackground: False), for instance once per database.</summary>
    class function Process(const ADatabase: TEFDBConnection = nil): Integer;

    /// <summary>Retry and Cancel on the default database.</summary>
    class procedure RetryMessage(const AId: string);
    class procedure CancelMessage(const AId: string);

    /// <summary>Starts the background sender, if OutboundMessages is in
    /// Config.yaml with SendInBackground. Called by the web engine.</summary>
    class procedure StartSending;
    /// <summary>Stops the background sender, waiting for a round in progress
    /// to end. Called by the web engine.</summary>
    class procedure StopSending;
    /// <summary>Makes the background sender start a round now.</summary>
    class procedure WakeUp;
  end;

/// <summary>A plain text version of an HTML text: line breaks for the block
/// elements, no tags, entities decoded.</summary>
function KXHtmlToPlainText(const AHtml: string): string;

/// <summary>True if AText contains HTML tags.</summary>
function KXLooksLikeHtml(const AText: string): Boolean;

/// <summary>The MIME type of a file by its extension: the common types from
/// a table of its own, the same on every machine; the others from the
/// system, which on Windows reads the registry.</summary>
function KXMimeTypeOf(const AFileName: string): string;

implementation

uses
  {$IFDEF MSWINDOWS}
  Winapi.ActiveX,
  {$ENDIF}
  System.Math,
  System.Character,
  System.StrUtils,
  System.Variants,
  System.IOUtils,
  System.RegularExpressions,
  System.NetEncoding,
  Data.DB,
  IdGlobalProtocols,
  EF.Localization,
  EF.Logger,
  EF.StrUtils,
  Kitto.Config,
  Kitto.Config.Email,
  Kitto.Email,
  Kitto.Config.SMS,
  Kitto.SMS;

const
  // A row taken by a sender stays its own this long; past it, a sender that
  // died in the middle is assumed, and another one takes the row again.
  CLAIM_LEASE_MINUTES = 10;
  // The first round waits a little after the start, so that the application
  // has finished starting; a wake-up waits a moment for its transaction.
  SENDER_FIRST_DELAY_MS = 15000;
  SENDER_WAKEUP_DELAY_MS = 2000;

type
  /// <summary>Sends the queue of the default database every PollInterval
  /// seconds, or when woken up, until stopped.</summary>
  TKXOutboxSender = class(TThread)
  private
    FWakeUp: TEvent;
  protected
    procedure Execute; override;
  public
    constructor Create;
    destructor Destroy; override;
    procedure Stop;
    procedure WakeUp;
  end;

function KXLooksLikeHtml(const AText: string): Boolean;
begin
  Result := TRegEx.IsMatch(AText,
    '<(html|body|p|br|div|span|table|tr|td|a|b|i|u|strong|em|ul|ol|li|h[1-6]|img|hr)\b[^>]*>',
    [roIgnoreCase]);
end;

const
  // The named entities of HTML 4 for the characters 160..255, in order.
  LATIN1_ENTITIES: array [160..255] of string = (
    'nbsp', 'iexcl', 'cent', 'pound', 'curren', 'yen', 'brvbar', 'sect', 'uml', 'copy', 'ordf',
    'laquo', 'not', 'shy', 'reg', 'macr', 'deg', 'plusmn', 'sup2', 'sup3', 'acute', 'micro',
    'para', 'middot', 'cedil', 'sup1', 'ordm', 'raquo', 'frac14', 'frac12', 'frac34', 'iquest',
    'Agrave', 'Aacute', 'Acirc', 'Atilde', 'Auml', 'Aring', 'AElig', 'Ccedil', 'Egrave', 'Eacute',
    'Ecirc', 'Euml', 'Igrave', 'Iacute', 'Icirc', 'Iuml', 'ETH', 'Ntilde', 'Ograve', 'Oacute',
    'Ocirc', 'Otilde', 'Ouml', 'times', 'Oslash', 'Ugrave', 'Uacute', 'Ucirc', 'Uuml', 'Yacute',
    'THORN', 'szlig', 'agrave', 'aacute', 'acirc', 'atilde', 'auml', 'aring', 'aelig', 'ccedil',
    'egrave', 'eacute', 'ecirc', 'euml', 'igrave', 'iacute', 'icirc', 'iuml', 'eth', 'ntilde',
    'ograve', 'oacute', 'ocirc', 'otilde', 'ouml', 'divide', 'oslash', 'ugrave', 'uacute', 'ucirc',
    'uuml', 'yacute', 'thorn', 'yuml');

function DecodeEntity(const AName: string): string;
var
  LCode, I: Integer;
begin
  Result := '';
  if AName.StartsWith('#x', True) then
  begin
    if TryStrToInt('$' + AName.Substring(2), LCode) and (LCode > 0) and (LCode <= $10FFFF) then
      Result := Char.ConvertFromUtf32(LCode);
  end
  else if AName.StartsWith('#') then
  begin
    if TryStrToInt(AName.Substring(1), LCode) and (LCode > 0) and (LCode <= $10FFFF) then
      Result := Char.ConvertFromUtf32(LCode);
  end
  else if AName = 'amp' then Result := '&'
  else if AName = 'lt' then Result := '<'
  else if AName = 'gt' then Result := '>'
  else if AName = 'quot' then Result := '"'
  else if AName = 'apos' then Result := ''''
  else if AName = 'euro' then Result := #$20AC
  else if AName = 'hellip' then Result := #$2026
  else if AName = 'ndash' then Result := #$2013
  else if AName = 'mdash' then Result := #$2014
  else if AName = 'lsquo' then Result := #$2018
  else if AName = 'rsquo' then Result := #$2019
  else if AName = 'ldquo' then Result := #$201C
  else if AName = 'rdquo' then Result := #$201D
  else
    for I := Low(LATIN1_ENTITIES) to High(LATIN1_ENTITIES) do
      // Case matters: Agrave is not agrave.
      if LATIN1_ENTITIES[I] = AName then
        Exit(Char(I));
  if Result = '' then
    Result := '&' + AName + ';';
end;

function DecodeEntities(const AText: string): string;
var
  LMatch: TMatch;
  LBuilder: TStringBuilder;
  LPosition: Integer;
begin
  // One pass, so that &amp;lt; stays &lt; instead of becoming <.
  LBuilder := TStringBuilder.Create;
  try
    LPosition := 1;
    for LMatch in TRegEx.Matches(AText, '&(#x[0-9a-fA-F]+|#[0-9]+|[A-Za-z][A-Za-z0-9]*);') do
    begin
      LBuilder.Append(Copy(AText, LPosition, LMatch.Index - LPosition));
      LBuilder.Append(DecodeEntity(LMatch.Groups[1].Value));
      LPosition := LMatch.Index + LMatch.Length;
    end;
    LBuilder.Append(Copy(AText, LPosition, MaxInt));
    Result := LBuilder.ToString;
  finally
    FreeAndNil(LBuilder);
  end;
end;

function KXHtmlToPlainText(const AHtml: string): string;
begin
  Result := TRegEx.Replace(AHtml, '<(script|style)\b.*?</\1\s*>', '', [roIgnoreCase, roSingleLine]);
  Result := TRegEx.Replace(Result, '<br\s*/?>', sLineBreak, [roIgnoreCase]);
  Result := TRegEx.Replace(Result, '</(p|div|li|tr|h[1-6]|table|ul|ol)\s*>', sLineBreak, [roIgnoreCase]);
  Result := TRegEx.Replace(Result, '<li\b[^>]*>', '- ', [roIgnoreCase]);
  Result := TRegEx.Replace(Result, '<[^>]*>', '');
  Result := DecodeEntities(Result);
  Result := StringReplace(Result, #$00A0, ' ', [rfReplaceAll]);
  Result := TRegEx.Replace(Result, '[ \t]+(\r?\n)', '$1');
  Result := TRegEx.Replace(Result, '(\r?\n){3,}', sLineBreak + sLineBreak);
  Result := Trim(Result);
end;

// A TDateTime in an array of Variant is a Double: the parameter would not be
// typed as a date.
function DateValue(const AValue: TDateTime): Variant;
begin
  Result := VarFromDateTime(AValue);
end;

function NullIfEmpty(const AValue: string; const AMaxLength: Integer = 0): Variant;
begin
  if AValue = '' then
    Result := Null
  else if AMaxLength > 0 then
    Result := Copy(AValue, 1, AMaxLength)
  else
    Result := AValue;
end;

function KXMimeTypeOf(const AFileName: string): string;
const
  // The registry of a Windows machine says image/pjpeg for a .jpg, or
  // nothing for a .webp: the attachments of the common types must not
  // depend on where the server runs.
  TYPES: array[0..24, 0..1] of string = (
    ('.pdf', 'application/pdf'), ('.jpg', 'image/jpeg'), ('.jpeg', 'image/jpeg'),
    ('.png', 'image/png'), ('.gif', 'image/gif'), ('.webp', 'image/webp'),
    ('.heic', 'image/heic'), ('.heif', 'image/heif'), ('.bmp', 'image/bmp'),
    ('.tif', 'image/tiff'), ('.tiff', 'image/tiff'), ('.svg', 'image/svg+xml'),
    ('.txt', 'text/plain'), ('.csv', 'text/csv'), ('.htm', 'text/html'),
    ('.html', 'text/html'), ('.xml', 'application/xml'), ('.zip', 'application/zip'),
    ('.p7m', 'application/pkcs7-mime'), ('.eml', 'message/rfc822'),
    ('.ics', 'text/calendar'),
    ('.doc', 'application/msword'),
    ('.docx', 'application/vnd.openxmlformats-officedocument.wordprocessingml.document'),
    ('.xls', 'application/vnd.ms-excel'),
    ('.xlsx', 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet'));
var
  LExt: string;
  I: Integer;
begin
  LExt := LowerCase(ExtractFileExt(AFileName));
  for I := Low(TYPES) to High(TYPES) do
    if TYPES[I, 0] = LExt then
      Exit(TYPES[I, 1]);
  Result := GetMIMETypeFromFile(AFileName);
  if Result = '' then
    Result := 'application/octet-stream';
end;

{ TKXOutboundMessage }

class function TKXOutboundMessage.Email(const ARecipient, ASubject, ABody: string): TKXOutboundMessage;
begin
  Result := Default(TKXOutboundMessage);
  Result.Channel := KX_OUTBOX_EMAIL;
  Result.Recipient := ARecipient;
  Result.Subject := ASubject;
  Result.Body := ABody;
end;

class function TKXOutboundMessage.SMS(const ARecipient, AText: string): TKXOutboundMessage;
begin
  Result := Default(TKXOutboundMessage);
  Result.Channel := KX_OUTBOX_SMS;
  Result.Recipient := ARecipient;
  Result.Body := AText;
end;

{ TKXOutboxSettings }

class function TKXOutboxSettings.FromConfig: TKXOutboxSettings;
var
  LConfig: TKConfig;
  LFolder: string;
begin
  LConfig := TKConfig.Instance;
  Result := Default(TKXOutboxSettings);
  Result.TableName := LConfig.OutboundMessages.TableName;
  Result.DeliveryMode := LConfig.OutboundMessages.DeliveryMode;
  // The macros of the application: the global engine does not know %HOME_PATH%.
  LFolder := LConfig.OutboundMessages.Folder;
  LConfig.MacroExpansionEngine.Expand(LFolder);
  if (LFolder <> '') and TPath.IsRelativePath(LFolder) then
    LFolder := TPath.Combine(TKConfig.AppHomePath, LFolder);
  Result.Folder := LFolder;
  Result.MaxAttempts := LConfig.OutboundMessages.MaxAttempts;
  Result.SMTPNode := LConfig.Config.FindNode('Email/SMTP');
  Result.DefaultSender := LConfig.AppTitle + ' <noreply@localhost>';
  Result.MissingAttachment := LConfig.OutboundMessages.MissingAttachment;
  Result.BodyStyle := LConfig.OutboundMessages.BodyStyle;
end;

{ TKXOutbox }

class constructor TKXOutbox.Create;
begin
  SendingEnabled := True;
  FLock := TObject.Create;
end;

class destructor TKXOutbox.Destroy;
begin
  StopSending;
  FreeAndNil(FLock);
end;

class function TKXOutbox.ConfidentialPlaceholder: string;
begin
  Result := _('(confidential content, removed after sending)');
end;

constructor TKXOutbox.Create(const ADatabase: TEFDBConnection; const ASettings: TKXOutboxSettings);
begin
  Assert(Assigned(ADatabase), 'TKXOutbox.Create: ADatabase is nil');
  Assert(ASettings.TableName <> '', 'TKXOutbox.Create: no TableName');
  inherited Create;
  FDatabase := ADatabase;
  FSettings := ASettings;
  if FSettings.MaxAttempts < 1 then
    FSettings.MaxAttempts := 1;
  FOnBeforeProcess := BeforeProcessHandler;
  FOnBuildEmail := BuildEmailHandler;
  FOnDeliver := DeliverHandler;
  FOnAfterDeliver := AfterDeliverHandler;
  FOnAfterGiveUp := AfterGiveUpHandler;
end;

function TKXOutbox.ExecuteCommand(const ASQL: string; const AParams: array of string;
  const AValues: array of Variant): Integer;
var
  LCommand: TEFDBCommand;
  LParam: TParam;
  I: Integer;
begin
  Assert(Length(AParams) = Length(AValues), 'TKXOutbox.ExecuteCommand: parameters and values differ');
  LCommand := FDatabase.CreateDBCommand;
  try
    LCommand.CommandText := ASQL;
    for I := 0 to High(AParams) do
    begin
      LParam := LCommand.Params.FindParam(AParams[I]);
      Assert(Assigned(LParam), 'TKXOutbox.ExecuteCommand: no parameter ' + AParams[I]);
      // A null needs a type: the type of the column it goes to.
      if SameText(AParams[I], 'BODY') then
        LParam.DataType := ftWideMemo
      else if VarType(AValues[I]) = varDate then
        LParam.DataType := ftDateTime
      else if VarIsOrdinal(AValues[I]) then
        LParam.DataType := ftInteger
      else
        LParam.DataType := ftWideString;
      if VarIsNull(AValues[I]) then
        LParam.Clear
      else
        LParam.Value := AValues[I];
    end;
    Result := LCommand.Execute;
  finally
    FreeAndNil(LCommand);
  end;
end;

function TKXOutbox.Enqueue(const AMessage: TKXOutboundMessage): string;
var
  LChannel: string;
  LNotBefore: TDateTime;
begin
  Result := '';
  if Trim(AMessage.Recipient) = '' then
    Exit;
  LChannel := AMessage.Channel;
  if LChannel = '' then
    LChannel := KX_OUTBOX_EMAIL;
  if not SameText(LChannel, KX_OUTBOX_EMAIL) and not SameText(LChannel, KX_OUTBOX_SMS) then
    raise EKXOutboxError.CreateFmt(_('Unknown channel "%s" of an outbound message (Email or SMS).'), [LChannel]);
  if SameText(LChannel, KX_OUTBOX_EMAIL) then
    LChannel := KX_OUTBOX_EMAIL
  else
    LChannel := KX_OUTBOX_SMS;
  LNotBefore := AMessage.NotBefore;
  if LNotBefore = 0 then
    LNotBefore := Now;
  Result := CreateCompactGuidStr;
  ExecuteCommand('insert into ' + FSettings.TableName + ' (ID, CREATED_AT, CHANNEL, MESSAGE_TYPE, ' +
    'REFERENCE_ID, ACCOUNT_NAME, RECIPIENT, RECIPIENT_NAME, SUBJECT, BODY, ATTACHMENT_PATH, ' +
    'ATTACHMENT_NAME, IS_CONFIDENTIAL, STATUS, ATTEMPTS, NEXT_ATTEMPT_AT) values (:ID, :CREATED_AT, ' +
    ':CHANNEL, :MESSAGE_TYPE, :REFERENCE_ID, :ACCOUNT_NAME, :RECIPIENT, :RECIPIENT_NAME, :SUBJECT, ' +
    ':BODY, :ATTACHMENT_PATH, :ATTACHMENT_NAME, :IS_CONFIDENTIAL, :STATUS, :ATTEMPTS, :NEXT_ATTEMPT_AT)',
    ['ID', 'CREATED_AT', 'CHANNEL', 'MESSAGE_TYPE', 'REFERENCE_ID', 'ACCOUNT_NAME', 'RECIPIENT',
     'RECIPIENT_NAME', 'SUBJECT', 'BODY', 'ATTACHMENT_PATH', 'ATTACHMENT_NAME', 'IS_CONFIDENTIAL',
     'STATUS', 'ATTEMPTS', 'NEXT_ATTEMPT_AT'],
    [Result, DateValue(Now), LChannel, NullIfEmpty(AMessage.MessageType, 50), NullIfEmpty(AMessage.ReferenceId, 100),
     NullIfEmpty(AMessage.AccountName, 50), Copy(Trim(AMessage.Recipient), 1, 320),
     NullIfEmpty(AMessage.RecipientName, 200), NullIfEmpty(AMessage.Subject, KX_OUTBOX_SUBJECT_LENGTH),
     NullIfEmpty(AMessage.Body), NullIfEmpty(AMessage.AttachmentPath, 1000),
     NullIfEmpty(AMessage.AttachmentName, 200), IfThen(AMessage.IsConfidential, 1, 0),
     KX_OUTBOX_QUEUED, 0, DateValue(LNotBefore)]);
end;

function TKXOutbox.ReadMessage(const AId: string; out AMessage: TKXOutboundMessage;
  out AStatus: string): Boolean;
var
  LQuery: TEFDBQuery;
  LDataSet: TDataSet;
begin
  AMessage := Default(TKXOutboundMessage);
  AStatus := '';
  LQuery := FDatabase.CreateDBQuery;
  try
    LQuery.CommandText := 'select ID, CHANNEL, MESSAGE_TYPE, REFERENCE_ID, ACCOUNT_NAME, RECIPIENT, ' +
      'RECIPIENT_NAME, SUBJECT, BODY, ATTACHMENT_PATH, ATTACHMENT_NAME, IS_CONFIDENTIAL, STATUS, ' +
      'ATTEMPTS from ' + FSettings.TableName + ' where ID = :ID';
    LQuery.Params.ParamByName('ID').DataType := ftWideString;
    LQuery.Params.ParamByName('ID').Value := AId;
    LQuery.Open;
    try
      LDataSet := LQuery.DataSet;
      Result := not LDataSet.IsEmpty;
      if Result then
      begin
        AMessage.Id := LDataSet.Fields[0].AsString;
        AMessage.Channel := LDataSet.Fields[1].AsString;
        AMessage.MessageType := LDataSet.Fields[2].AsString;
        AMessage.ReferenceId := LDataSet.Fields[3].AsString;
        AMessage.AccountName := LDataSet.Fields[4].AsString;
        AMessage.Recipient := LDataSet.Fields[5].AsString;
        AMessage.RecipientName := LDataSet.Fields[6].AsString;
        AMessage.Subject := LDataSet.Fields[7].AsString;
        AMessage.Body := LDataSet.Fields[8].AsString;
        AMessage.AttachmentPath := LDataSet.Fields[9].AsString;
        AMessage.AttachmentName := LDataSet.Fields[10].AsString;
        AMessage.IsConfidential := LDataSet.Fields[11].AsInteger <> 0;
        AStatus := LDataSet.Fields[12].AsString;
        AMessage.Attempts := LDataSet.Fields[13].AsInteger;
      end;
    finally
      LQuery.Close;
    end;
  finally
    FreeAndNil(LQuery);
  end;
end;

function TKXOutbox.GetStatus(const AId: string): string;
var
  LMessage: TKXOutboundMessage;
begin
  ReadMessage(AId, LMessage, Result);
end;

function TKXOutbox.Claim(const AId: string): Boolean;
var
  LNow: TDateTime;
begin
  // Whoever changes the row first owns it: a second sender, in this process or
  // in another instance of the application, finds the condition false and
  // leaves it. A row left Sending by a sender that died is taken again once
  // its lease is over.
  LNow := Now;
  FDatabase.StartTransaction;
  try
    Result := ExecuteCommand('update ' + FSettings.TableName + ' set STATUS = :SENDING, ' +
      'LOCKED_UNTIL = :LOCKED_UNTIL where ID = :ID and ((STATUS = :QUEUED and NEXT_ATTEMPT_AT <= :NOW1) ' +
      'or (STATUS = :SENDING2 and LOCKED_UNTIL < :NOW2))',
      ['SENDING', 'LOCKED_UNTIL', 'ID', 'QUEUED', 'NOW1', 'SENDING2', 'NOW2'],
      [KX_OUTBOX_SENDING, DateValue(LNow + CLAIM_LEASE_MINUTES / MinsPerDay), AId, KX_OUTBOX_QUEUED,
       DateValue(LNow), KX_OUTBOX_SENDING, DateValue(LNow)]) = 1;
    FDatabase.CommitTransaction;
  except
    FDatabase.RollbackTransaction;
    raise;
  end;
end;

function TKXOutbox.FindServerNode(const AAccountName: string): TEFTree;
var
  LName: string;
begin
  Result := nil;
  LName := AAccountName;
  if LName = '' then
    LName := 'Default';
  if Assigned(FSettings.SMTPNode) then
    Result := FSettings.SMTPNode.FindNode(LName);
end;

function TKXOutbox.GetSender(const AServerNode: TEFTree): string;
var
  LUserName: string;
begin
  Result := '';
  if Assigned(AServerNode) then
  begin
    Result := AServerNode.GetExpandedString('From');
    if Result = '' then
    begin
      // Many servers want the sender to be the account itself.
      LUserName := AServerNode.GetExpandedString('UserName');
      if Pos('@', LUserName) > 0 then
        Result := LUserName;
    end;
  end;
  if Result = '' then
    Result := FSettings.DefaultSender;
end;

procedure TKXOutbox.BuildEmail(const AMessage: TKXOutboundMessage; const AEmail: TIdMessage);
var
  LBuilder: TIdMessageBuilderHtml;
  LAttachment: TIdMessageBuilderAttachment;
  LBody: string;
begin
  AEmail.CharSet := 'utf-8';
  AEmail.Encoding := meMIME;
  AEmail.From.Text := GetSender(FindServerNode(AMessage.AccountName));
  with AEmail.Recipients.Add do
  begin
    Address := AMessage.Recipient;
    Name := AMessage.RecipientName;
  end;
  AEmail.Subject := AMessage.Subject;
  AEmail.Date := Now;
  AEmail.MsgId := '<' + AMessage.Id + '@kittox>';
  LBuilder := TIdMessageBuilderHtml.Create;
  try
    LBuilder.PlainTextCharSet := 'utf-8';
    LBuilder.HtmlCharSet := 'utf-8';
    LBody := AMessage.Body;
    if KXLooksLikeHtml(LBody) then
    begin
      LBuilder.PlainText.Text := KXHtmlToPlainText(LBody);
      if not ContainsText(LBody, '<html') then
      begin
        // A div rather than the body: some clients drop the style of <body>.
        if FSettings.BodyStyle <> '' then
          LBody := '<div style="' + TNetEncoding.HTML.Encode(FSettings.BodyStyle) + '">' + LBody + '</div>';
        LBody := '<html><body>' + LBody + '</body></html>';
      end;
      LBuilder.Html.Text := LBody;
    end
    else
      LBuilder.PlainText.Text := LBody;
    if AMessage.AttachmentPath <> '' then
    begin
      if FileExists(AMessage.AttachmentPath) then
      begin
        LAttachment := LBuilder.Attachments.Add(AMessage.AttachmentPath);
        if AMessage.AttachmentName <> '' then
          LAttachment.WantedFileName := AMessage.AttachmentName;
        LAttachment.ContentType := KXMimeTypeOf(AMessage.AttachmentPath);
      end
      else if SameText(FSettings.MissingAttachment, KX_OUTBOX_ATTACHMENT_SKIP) then
        TEFLogger.Instance.LogFmt('Outbound messages: message %s sent without its attachment, not found: %s',
          [AMessage.Id, AMessage.AttachmentPath], TEFLogger.LOG_LOW)
      else
        raise EKXOutboxError.CreateFmt(_('Attachment not found: %s'), [AMessage.AttachmentPath]);
    end;
    if Assigned(FOnBuildEmail) then
      FOnBuildEmail(AMessage, AEmail, LBuilder);
    LBuilder.FillMessage(AEmail);
  finally
    FreeAndNil(LBuilder);
  end;
end;

procedure TKXOutbox.Deliver(const AMessage: TKXOutboundMessage);
var
  LHandled: Boolean;
  LServerNode: TEFTree;
  LEmail: TIdMessage;
  LAccount: string;
begin
  LHandled := False;
  if Assigned(FOnDeliver) then
    FOnDeliver(AMessage, LHandled);
  if LHandled then
    Exit;
  if SameText(FSettings.DeliveryMode, KX_OUTBOX_DELIVERY_FOLDER) then
    DeliverToFolder(AMessage)
  else if SameText(AMessage.Channel, KX_OUTBOX_SMS) then
  begin
    LAccount := AMessage.AccountName;
    if LAccount = '' then
      LAccount := KX_SMS_DEF_ACCOUNT;
    TKXSMS.Send(AMessage.Recipient, AMessage.Body, LAccount);
  end
  else
  begin
    LServerNode := FindServerNode(AMessage.AccountName);
    if not Assigned(LServerNode) or (LServerNode.GetExpandedString('HostName') = '') then
      raise EKXEmailError.CreateFmt(_('SMTP server not configured (Email/SMTP/%s in Config.yaml).'),
        [IfThen(AMessage.AccountName = '', 'Default', AMessage.AccountName)]);
    LEmail := TIdMessage.Create(nil);
    try
      BuildEmail(AMessage, LEmail);
      TKXSMTP.Send(LEmail, LServerNode);
    finally
      FreeAndNil(LEmail);
    end;
  end;
end;

procedure TKXOutbox.DeliverToFolder(const AMessage: TKXOutboundMessage);
var
  LEmail: TIdMessage;
begin
  if FSettings.Folder = '' then
    raise EKXOutboxError.Create(_('No folder for the outbound messages (OutboundMessages/Folder).'));
  ForceDirectories(FSettings.Folder);
  if SameText(AMessage.Channel, KX_OUTBOX_SMS) then
    TFile.WriteAllText(TPath.Combine(FSettings.Folder, AMessage.Id + '.sms.txt'),
      'To: ' + AMessage.Recipient + sLineBreak + sLineBreak + AMessage.Body, TEncoding.UTF8)
  else
  begin
    LEmail := TIdMessage.Create(nil);
    try
      BuildEmail(AMessage, LEmail);
      TKXSMTP.SaveToEml(LEmail, TPath.Combine(FSettings.Folder, AMessage.Id + '.eml'));
    finally
      FreeAndNil(LEmail);
    end;
  end;
end;

procedure TKXOutbox.MarkSent(const AMessage: TKXOutboundMessage);
var
  LBody: Variant;
begin
  if AMessage.IsConfidential then
    LBody := ConfidentialPlaceholder
  else
    LBody := NullIfEmpty(AMessage.Body);
  FDatabase.StartTransaction;
  try
    ExecuteCommand('update ' + FSettings.TableName + ' set STATUS = :STATUS, SENT_AT = :SENT_AT, ' +
      'LOCKED_UNTIL = null, LAST_ERROR = null, ATTEMPTS = :ATTEMPTS, BODY = :BODY where ID = :ID',
      ['STATUS', 'SENT_AT', 'ATTEMPTS', 'BODY', 'ID'],
      [KX_OUTBOX_SENT, DateValue(Now), AMessage.Attempts + 1, LBody, AMessage.Id]);
    FDatabase.CommitTransaction;
  except
    FDatabase.RollbackTransaction;
    raise;
  end;
end;

function TKXOutbox.MarkFailed(const AMessage: TKXOutboundMessage; const AError: string): Boolean;
var
  LAttempts: Integer;
  LStatus: string;
  LBody: Variant;
begin
  LAttempts := AMessage.Attempts + 1;
  if LAttempts >= FSettings.MaxAttempts then
    LStatus := KX_OUTBOX_FAILED
  else
    LStatus := KX_OUTBOX_QUEUED;
  Result := LStatus = KX_OUTBOX_FAILED;
  if AMessage.IsConfidential and (LStatus = KX_OUTBOX_FAILED) then
    LBody := ConfidentialPlaceholder
  else
    LBody := NullIfEmpty(AMessage.Body);
  FDatabase.StartTransaction;
  try
    // Tried again after 2, 4, 8, 16 minutes.
    ExecuteCommand('update ' + FSettings.TableName + ' set STATUS = :STATUS, ATTEMPTS = :ATTEMPTS, ' +
      'LAST_ERROR = :LAST_ERROR, NEXT_ATTEMPT_AT = :NEXT_ATTEMPT_AT, LOCKED_UNTIL = null, BODY = :BODY ' +
      'where ID = :ID',
      ['STATUS', 'ATTEMPTS', 'LAST_ERROR', 'NEXT_ATTEMPT_AT', 'BODY', 'ID'],
      [LStatus, LAttempts, Copy(AError, 1, KX_OUTBOX_ERROR_LENGTH),
       DateValue(Now + IntPower(2, Min(LAttempts, 20)) / MinsPerDay), LBody, AMessage.Id]);
    FDatabase.CommitTransaction;
  except
    FDatabase.RollbackTransaction;
    raise;
  end;
end;

function TKXOutbox.ProcessQueue: Integer;
var
  LQuery: TEFDBQuery;
  LIds: TArray<string>;
  LId, LStatus, LError: string;
  LNow: TDateTime;
  LMessage: TKXOutboundMessage;
begin
  Result := 0;
  if Assigned(FOnBeforeProcess) then
    FOnBeforeProcess(FDatabase);
  if SameText(FSettings.DeliveryMode, KX_OUTBOX_DELIVERY_NONE) or (FSettings.DeliveryMode = '') then
    Exit;
  if not SameText(FSettings.DeliveryMode, KX_OUTBOX_DELIVERY_SEND)
    and not SameText(FSettings.DeliveryMode, KX_OUTBOX_DELIVERY_FOLDER) then
    raise EKXOutboxError.CreateFmt(_('Unknown OutboundMessages/DeliveryMode "%s" (Send, Folder or None).'),
      [FSettings.DeliveryMode]);

  LIds := [];
  LNow := Now;
  LQuery := FDatabase.CreateDBQuery;
  try
    LQuery.CommandText := 'select ID from ' + FSettings.TableName +
      ' where (STATUS = :QUEUED and NEXT_ATTEMPT_AT <= :NOW1) or (STATUS = :SENDING and LOCKED_UNTIL < :NOW2)' +
      ' order by NEXT_ATTEMPT_AT, ID';
    LQuery.Params.ParamByName('QUEUED').DataType := ftWideString;
    LQuery.Params.ParamByName('QUEUED').Value := KX_OUTBOX_QUEUED;
    LQuery.Params.ParamByName('SENDING').DataType := ftWideString;
    LQuery.Params.ParamByName('SENDING').Value := KX_OUTBOX_SENDING;
    LQuery.Params.ParamByName('NOW1').DataType := ftDateTime;
    LQuery.Params.ParamByName('NOW1').Value := LNow;
    LQuery.Params.ParamByName('NOW2').DataType := ftDateTime;
    LQuery.Params.ParamByName('NOW2').Value := LNow;
    LQuery.Open;
    try
      while not LQuery.DataSet.Eof and (Length(LIds) < KX_OUTBOX_BATCH_SIZE) do
      begin
        LIds := LIds + [LQuery.DataSet.Fields[0].AsString];
        LQuery.DataSet.Next;
      end;
    finally
      LQuery.Close;
    end;
  finally
    FreeAndNil(LQuery);
  end;

  for LId in LIds do
  begin
    try
      if not Claim(LId) then
        Continue;
      if not ReadMessage(LId, LMessage, LStatus) then
        Continue;
      Inc(Result);
      try
        Deliver(LMessage);
      except
        on E: Exception do
        begin
          LError := E.ClassName + ': ' + E.Message;
          if MarkFailed(LMessage, LError) and Assigned(FOnAfterGiveUp) then
            try
              FOnAfterGiveUp(LMessage, LError, FDatabase);
            except
              on E2: Exception do
                TEFLogger.Instance.LogFmt('Outbound messages: message %s, OnAfterGiveUp: %s', [LId, E2.Message]);
            end;
          Continue;
        end;
      end;
      MarkSent(LMessage);
      if Assigned(FOnAfterDeliver) then
        try
          FOnAfterDeliver(LMessage, FDatabase);
        except
          // Sent is sent: the application's own bookkeeping cannot undo it.
          on E: Exception do
            TEFLogger.Instance.LogFmt('Outbound messages: message %s, OnAfterDeliver: %s', [LId, E.Message]);
        end;
    except
      // A message whose state cannot be written does not stop the others.
      on E: Exception do
        TEFLogger.Instance.LogFmt('Outbound messages: message %s: %s', [LId, E.Message]);
    end;
  end;
end;

procedure TKXOutbox.Retry(const AId: string);
var
  LMessage: TKXOutboundMessage;
  LStatus: string;
begin
  if not ReadMessage(AId, LMessage, LStatus) or (LStatus <> KX_OUTBOX_FAILED) then
    raise EKXOutboxError.Create(_('Only a message that was not sent (Failed) can be retried.'));
  if LMessage.IsConfidential then
    raise EKXOutboxError.Create(_('The confidential content of this message was removed: create it again.'));
  FDatabase.StartTransaction;
  try
    if ExecuteCommand('update ' + FSettings.TableName + ' set STATUS = :QUEUED, ATTEMPTS = 0, ' +
      'NEXT_ATTEMPT_AT = :NEXT_ATTEMPT_AT where ID = :ID and STATUS = :FAILED',
      ['QUEUED', 'NEXT_ATTEMPT_AT', 'ID', 'FAILED'],
      [KX_OUTBOX_QUEUED, DateValue(Now), AId, KX_OUTBOX_FAILED]) <> 1 then
      raise EKXOutboxError.Create(_('Only a message that was not sent (Failed) can be retried.'));
    FDatabase.CommitTransaction;
  except
    FDatabase.RollbackTransaction;
    raise;
  end;
  WakeUp;
end;

procedure TKXOutbox.Cancel(const AId: string);
var
  LMessage: TKXOutboundMessage;
  LStatus: string;
  LBody: Variant;
begin
  if not ReadMessage(AId, LMessage, LStatus)
    or ((LStatus <> KX_OUTBOX_QUEUED) and (LStatus <> KX_OUTBOX_FAILED)) then
    raise EKXOutboxError.Create(_('Only a message still in the queue or not sent can be cancelled.'));
  if LMessage.IsConfidential then
    LBody := ConfidentialPlaceholder
  else
    LBody := NullIfEmpty(LMessage.Body);
  FDatabase.StartTransaction;
  try
    // The condition on the state: a sender may have taken it in the meantime.
    if ExecuteCommand('update ' + FSettings.TableName + ' set STATUS = :CANCELLED, BODY = :BODY ' +
      'where ID = :ID and STATUS in (:QUEUED, :FAILED)',
      ['CANCELLED', 'BODY', 'ID', 'QUEUED', 'FAILED'],
      [KX_OUTBOX_CANCELLED, LBody, AId, KX_OUTBOX_QUEUED, KX_OUTBOX_FAILED]) <> 1 then
      raise EKXOutboxError.Create(_('Only a message still in the queue or not sent can be cancelled.'));
    FDatabase.CommitTransaction;
  except
    FDatabase.RollbackTransaction;
    raise;
  end;
end;

class function TKXOutbox.EnqueueMessage(const AMessage: TKXOutboundMessage): string;
var
  LOutbox: TKXOutbox;
begin
  LOutbox := TKXOutbox.Create(TKConfig.Database, TKXOutboxSettings.FromConfig);
  try
    Result := LOutbox.Enqueue(AMessage);
  finally
    FreeAndNil(LOutbox);
  end;
  if Result <> '' then
    WakeUp;
end;

class function TKXOutbox.EnqueueEmail(const ARecipient, ASubject, ABody, AMessageType,
  AReferenceId, ARecipientName, AAttachmentPath, AAttachmentName: string;
  const AIsConfidential: Boolean; const AServerName: string): string;
var
  LMessage: TKXOutboundMessage;
begin
  LMessage := TKXOutboundMessage.Email(ARecipient, ASubject, ABody);
  LMessage.MessageType := AMessageType;
  LMessage.ReferenceId := AReferenceId;
  LMessage.RecipientName := ARecipientName;
  LMessage.AttachmentPath := AAttachmentPath;
  LMessage.AttachmentName := AAttachmentName;
  LMessage.IsConfidential := AIsConfidential;
  LMessage.AccountName := AServerName;
  Result := EnqueueMessage(LMessage);
end;

class function TKXOutbox.EnqueueSMS(const ARecipient, AText, AMessageType, AReferenceId: string;
  const AIsConfidential: Boolean; const AAccountName: string): string;
var
  LMessage: TKXOutboundMessage;
begin
  LMessage := TKXOutboundMessage.SMS(ARecipient, AText);
  LMessage.MessageType := AMessageType;
  LMessage.ReferenceId := AReferenceId;
  LMessage.IsConfidential := AIsConfidential;
  LMessage.AccountName := AAccountName;
  Result := EnqueueMessage(LMessage);
end;

class function TKXOutbox.Process(const ADatabase: TEFDBConnection): Integer;
var
  LOutbox: TKXOutbox;
  LDatabase: TEFDBConnection;
begin
  LDatabase := ADatabase;
  if LDatabase = nil then
    LDatabase := TKConfig.Database;
  LOutbox := TKXOutbox.Create(LDatabase, TKXOutboxSettings.FromConfig);
  try
    Result := LOutbox.ProcessQueue;
  finally
    FreeAndNil(LOutbox);
  end;
end;

class function TKXOutbox.ProcessAll: Integer;
var
  LNames: TArray<string>;
  LName: string;
  LCount: Integer;
begin
  LNames := nil;
  if Assigned(DatabasesHandler) then
    DatabasesHandler(LNames);
  if Length(LNames) = 0 then
    Exit(Process);
  Result := 0;
  for LName in LNames do
  begin
    if Trim(LName) = '' then
      Continue;
    try
      LCount := 0;
      TKConfig.RunInDatabase(LName,
        procedure
        begin
          LCount := Process;
        end);
      Inc(Result, LCount);
    except
      on E: Exception do
        TEFLogger.Instance.LogFmt('Outbound messages: round not completed on %s: %s', [LName, E.Message]);
    end;
  end;
end;

class procedure TKXOutbox.RetryMessage(const AId: string);
var
  LOutbox: TKXOutbox;
begin
  LOutbox := TKXOutbox.Create(TKConfig.Database, TKXOutboxSettings.FromConfig);
  try
    LOutbox.Retry(AId);
  finally
    FreeAndNil(LOutbox);
  end;
end;

class procedure TKXOutbox.CancelMessage(const AId: string);
var
  LOutbox: TKXOutbox;
begin
  LOutbox := TKXOutbox.Create(TKConfig.Database, TKXOutboxSettings.FromConfig);
  try
    LOutbox.Cancel(AId);
  finally
    FreeAndNil(LOutbox);
  end;
end;

class procedure TKXOutbox.StartSending;
var
  LConfig: TKConfig;
begin
  if not SendingEnabled then
    Exit;
  LConfig := TKConfig.Instance;
  if not Assigned(LConfig.Config.FindNode('OutboundMessages')) or not LConfig.OutboundMessages.SendInBackground then
    Exit;
  TMonitor.Enter(FLock);
  try
    if Assigned(FSender) then
      Exit;
    FSender := TKXOutboxSender.Create;
  finally
    TMonitor.Exit(FLock);
  end;
  TEFLogger.Instance.LogFmt('Outbound messages: sent in the background every %d second(s) (%s)',
    [LConfig.OutboundMessages.PollInterval, LConfig.OutboundMessages.DeliveryMode]);
end;

class procedure TKXOutbox.StopSending;
var
  LSender: TThread;
begin
  if not Assigned(FLock) then
    Exit;
  TMonitor.Enter(FLock);
  try
    LSender := FSender;
    FSender := nil;
  finally
    TMonitor.Exit(FLock);
  end;
  if Assigned(LSender) then
  begin
    TKXOutboxSender(LSender).Stop;
    LSender.WaitFor;
    LSender.Free;
  end;
end;

class procedure TKXOutbox.WakeUp;
begin
  if not Assigned(FLock) then
    Exit;
  TMonitor.Enter(FLock);
  try
    if Assigned(FSender) then
      TKXOutboxSender(FSender).WakeUp;
  finally
    TMonitor.Exit(FLock);
  end;
end;

{ TKXOutboxSender }

constructor TKXOutboxSender.Create;
begin
  FWakeUp := TEvent.Create(nil, False, False, '');
  inherited Create(False);
end;

destructor TKXOutboxSender.Destroy;
begin
  inherited;
  FreeAndNil(FWakeUp);
end;

procedure TKXOutboxSender.Stop;
begin
  Terminate;
  FWakeUp.SetEvent;
end;

procedure TKXOutboxSender.WakeUp;
begin
  FWakeUp.SetEvent;
end;

procedure TKXOutboxSender.Execute;
var
  LWaitMs: Cardinal;
begin
  NameThreadForDebugging('KittoX outbound messages');
  {$IFDEF MSWINDOWS}
  // FireDAC's MSSQL driver (and ADO) need COM on the thread that uses them.
  CoInitializeEx(nil, COINIT_MULTITHREADED);
  {$ENDIF}
  try
    LWaitMs := SENDER_FIRST_DELAY_MS;
    while not Terminated do
    begin
      if (FWakeUp.WaitFor(LWaitMs) = wrSignaled) and not Terminated then
        // Woken by a message just queued: give its transaction time to end.
        FWakeUp.WaitFor(SENDER_WAKEUP_DELAY_MS);
      if Terminated then
        Break;
      try
        TKXOutbox.ProcessAll;
      except
        on E: Exception do
          TEFLogger.Instance.LogFmt('Outbound messages: round not completed: %s', [E.Message]);
      end;
      // The connection belongs to this thread: give it back between rounds,
      // so that a database restart in the meantime is not a broken connection.
      try
        TKConfig.ClearDatabase;
      except
        on E: Exception do
          TEFLogger.Instance.LogFmt('Outbound messages: %s', [E.Message]);
      end;
      try
        LWaitMs := Cardinal(TKConfig.Instance.OutboundMessages.PollInterval) * 1000;
      except
        LWaitMs := KX_OUTBOX_DEF_POLLINTERVAL * 1000;
      end;
    end;
  finally
    try
      TKConfig.ClearDatabase;
    except
      // Nothing more to do at the end of the thread.
    end;
    {$IFDEF MSWINDOWS}
    CoUninitialize;
    {$ENDIF}
  end;
end;

end.
