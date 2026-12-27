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
///  Reading incoming e-mail from an IMAP mailbox. An application calls
///  <see cref="TKXEmailReceiver.Receive" /> (or uses the ReceiveEmail tool, or
///  sets <c>PollInterval</c> to have the server read in the background); the
///  mailbox is declared in Config.yaml under <c>Email/IMAP/&lt;Name&gt;</c>,
///  Default unless told otherwise.
///  <para>Each message not yet read is handed, as a
///  <see cref="TKXReceivedEmail" />, to the archive the mailbox names
///  (<c>Archive</c>): a class derived from
///  <see cref="TKXReceivedEmailArchive" /> that the application registers in
///  <see cref="TKXReceivedEmailArchiveRegistry" />, usually to write the
///  message and its attachments to its own tables. The framework ships
///  <c>Log</c>, which writes each message to the log and stores nothing.</para>
///  <para>Only after the archive has taken a message is it marked as read,
///  moved or deleted on the server (<c>AfterRead</c>): a message the archive
///  refuses stays unread and is read again the next time. The archive is
///  asked first whether it has the message already (by Message-ID), so a
///  message that was archived but not marked, because the connection dropped
///  in between, is not stored twice.</para>
/// </summary>
unit Kitto.Email.Receive;

{$I Kitto.Defines.inc}

interface

uses
  System.SysUtils,
  System.Classes,
  System.SyncObjs,
  System.Generics.Collections,
  IdMessage,
  EF.Tree,
  Kitto.Types,
  Kitto.Config.Email;

type
  /// <summary>An attachment of a received message, held in memory. Inline
  /// images of an HTML body are attachments too, with their ContentId.</summary>
  TKXReceivedAttachment = class
  private
    FFileName: string;
    FContentType: string;
    FContentId: string;
    FData: TBytes;
    function GetSize: Int64;
  public
    property FileName: string read FFileName write FFileName;
    /// <summary>The media type alone (e.g. application/pdf), without parameters.</summary>
    property ContentType: string read FContentType write FContentType;
    /// <summary>The Content-ID without angle brackets: what an HTML body
    /// refers to as cid:...; empty for an ordinary attachment.</summary>
    property ContentId: string read FContentId write FContentId;
    property Data: TBytes read FData write FData;
    property Size: Int64 read GetSize;
  end;

  /// <summary>A message read from a mailbox, decoded.</summary>
  TKXReceivedEmail = class
  private
    FAccountName: string;
    FFolder: string;
    FUID: string;
    FUIDValidity: string;
    FMessageId: string;
    FInReplyTo: string;
    FFromAddress: string;
    FFromName: string;
    FToAddresses: string;
    FCcAddresses: string;
    FReplyTo: string;
    FSubject: string;
    FSentDate: TDateTime;
    FReceivedDate: TDateTime;
    FPlainTextBody: string;
    FHtmlBody: string;
    FAttachments: TObjectList<TKXReceivedAttachment>;
  public
    constructor Create;
    destructor Destroy; override;

    /// <summary>The mailbox (Email/IMAP/&lt;Name&gt;) the message was read from.</summary>
    property AccountName: string read FAccountName write FAccountName;
    property Folder: string read FFolder write FFolder;
    /// <summary>The IMAP UID of the message in its folder.</summary>
    property UID: string read FUID write FUID;
    property UIDValidity: string read FUIDValidity write FUIDValidity;
    /// <summary>
    ///  The Message-ID without angle brackets: the key an archive uses to
    ///  recognize a message it has already. A message without one gets
    ///  UIDValidity.UID@HostName, unique for that folder of that server.
    /// </summary>
    property MessageId: string read FMessageId write FMessageId;
    /// <summary>The Message-ID this message replies to, without angle brackets:
    /// what links an answer to a message the application sent.</summary>
    property InReplyTo: string read FInReplyTo write FInReplyTo;
    property FromAddress: string read FFromAddress write FFromAddress;
    property FromName: string read FFromName write FFromName;
    /// <summary>The recipients, comma separated.</summary>
    property ToAddresses: string read FToAddresses write FToAddresses;
    property CcAddresses: string read FCcAddresses write FCcAddresses;
    property ReplyTo: string read FReplyTo write FReplyTo;
    property Subject: string read FSubject write FSubject;
    /// <summary>The Date header, in local time; 0 when the message has none.</summary>
    property SentDate: TDateTime read FSentDate write FSentDate;
    /// <summary>When the message was read from the mailbox.</summary>
    property ReceivedDate: TDateTime read FReceivedDate write FReceivedDate;
    /// <summary>The text/plain body; empty when the message has only HTML.</summary>
    property PlainTextBody: string read FPlainTextBody write FPlainTextBody;
    /// <summary>The text/html body; empty when the message has only text.</summary>
    property HtmlBody: string read FHtmlBody write FHtmlBody;
    property Attachments: TObjectList<TKXReceivedAttachment> read FAttachments;
  end;

  /// <summary>What a reading of a mailbox did.</summary>
  TKXReceiveResult = record
    /// <summary>Unread messages in the folder.</summary>
    Found: Integer;
    /// <summary>Messages handed to the archive and stored.</summary>
    Stored: Integer;
    /// <summary>Messages the archive had already: not stored again, but
    /// still marked, moved or deleted as AfterRead says.</summary>
    Duplicates: Integer;
    /// <summary>Messages that could not be read or stored: left unread on the
    /// server, to be read again the next time.</summary>
    Failed: Integer;
    /// <summary>Unread messages left for the next time because of MaxMessages.</summary>
    Postponed: Integer;
    /// <summary>The message of the first failure, if any.</summary>
    FirstError: string;
  end;

  /// <summary>A mailbox that could not be read at all: not declared, wrong
  /// settings, server unreachable, credentials refused, folder missing.</summary>
  EKXEmailReceiveError = class(EKError);

  /// <summary>
  ///  Base class of the archives of received mail. One instance per reading of
  ///  a mailbox, created by the registry and freed afterwards, always on the
  ///  thread that reads: an archive that writes to the database uses
  ///  TKConfig.Database, which belongs to that thread.
  /// </summary>
  TKXReceivedEmailArchive = class abstract
  private
    FAccountName: string;
    FConfig: TKIMAPConfig;
  public
    constructor Create(const AAccountName: string; const AConfig: TKIMAPConfig); virtual;

    /// <summary>True when the archive has AEmail already (by MessageId). The
    /// default answers False: an archive that stores should override it.</summary>
    function Contains(const AEmail: TKXReceivedEmail): Boolean; virtual;

    /// <summary>Stores AEmail. Raises to refuse it: the message then stays
    /// unread on the server.</summary>
    procedure Store(const AEmail: TKXReceivedEmail); virtual; abstract;

    property AccountName: string read FAccountName;
    /// <summary>The settings of the mailbox. Owned by the receiver.</summary>
    property Config: TKIMAPConfig read FConfig;
  end;
  TKXReceivedEmailArchiveClass = class of TKXReceivedEmailArchive;

  /// <summary>The archives, by name (case insensitive).</summary>
  TKXReceivedEmailArchiveRegistry = class
  strict private
    class var FArchives: TDictionary<string, TKXReceivedEmailArchiveClass>;
    class var FLock: TObject;
  public
    class constructor Create;
    class destructor Destroy;
    class procedure RegisterArchive(const AName: string; const AClass: TKXReceivedEmailArchiveClass);
    class procedure UnregisterArchive(const AName: string);
    class function IsRegistered(const AName: string): Boolean;
    /// <summary>Creates the archive the mailbox names. An unknown name raises
    /// EKXEmailReceiveError: reading without storing would lose the mail.</summary>
    class function CreateArchive(const AAccountName: string;
      const AConfig: TKIMAPConfig): TKXReceivedEmailArchive;
  end;

  /// <summary>
  ///  Archive <c>Log</c>: stores nothing, writes each message to the log. For
  ///  development and to try the settings of a mailbox; with AfterRead other
  ///  than Leave the messages it logs are marked, moved or deleted all the
  ///  same, so try it on a mailbox whose mail is not needed.
  /// </summary>
  TKXLogReceivedEmailArchive = class(TKXReceivedEmailArchive)
  public
    procedure Store(const AEmail: TKXReceivedEmail); override;
  end;

  /// <summary>Entry point of the applications.</summary>
  TKXEmailReceiver = class
  strict private
    class var FBusyAccounts: TList<string>;
    class var FPollers: TObjectList<TThread>;
    class var FLock: TObject;
    class function TryBeginAccount(const AAccountName: string): Boolean;
    class procedure EndAccount(const AAccountName: string);
  public
    /// <summary>
    ///  False keeps StartPolling from starting anything. A host that loads an
    ///  application without being it (the KIDEX preview) clears it: reading
    ///  the mailbox there would take the mail away from the real server.
    /// </summary>
    class var PollingEnabled: Boolean;

    class constructor Create;
    class destructor Destroy;

    /// <summary>
    ///  Reads the unread messages of the mailbox AAccountName, hands each to
    ///  its archive and applies AfterRead to the ones it took. Raises
    ///  EKXEmailReceiveError when the mailbox cannot be read at all (also when
    ///  it is being read already, by the tool or in the background); a single
    ///  message that fails is counted in the result instead, and left unread.
    /// </summary>
    class function Receive(const AAccountName: string = KX_IMAP_DEF_ACCOUNT): TKXReceiveResult;

    /// <summary>The node Email/IMAP/AAccountName of Config.yaml. Raises
    /// EKXEmailReceiveError if the mailbox is not declared.</summary>
    class function AccountNode(const AAccountName: string): TEFTree;

    /// <summary>Fills AEmail from AMessage, already decoded by Indy: addresses,
    /// subject, dates, the text and HTML bodies and the attachments (which
    /// must be in memory: see PrepareMessage).</summary>
    class procedure ParseMessage(const AMessage: TIdMessage; const AEmail: TKXReceivedEmail);

    /// <summary>Makes AMessage keep its attachments in memory instead of in
    /// temporary files. Call it before loading the message.</summary>
    class procedure PrepareMessage(const AMessage: TIdMessage);

    /// <summary>Starts a background reader for each mailbox with a
    /// PollInterval. Called by the web engine when it starts.</summary>
    class procedure StartPolling;
    /// <summary>Stops the background readers, waiting for a reading in
    /// progress to end. Called by the web engine when it stops.</summary>
    class procedure StopPolling;
  end;

implementation

uses
  {$IFDEF MSWINDOWS}
  Winapi.ActiveX,
  {$ENDIF}
  System.Math,
  System.StrUtils,
  IdIMAP4,
  IdSSLOpenSSL,
  IdExplicitTLSClientServerBase,
  IdMessageParts,
  IdText,
  IdAttachment,
  IdAttachmentMemory,
  EF.Localization,
  EF.Logger,
  Kitto.Config;

type
  /// <summary>Gives TIdMessage the event handler that keeps attachments in
  /// memory: Indy otherwise writes each to a temporary file.</summary>
  TKXAttachmentFactory = class
  public
    class procedure CreateAttachment(const AMsg: TIdMessage; const AHeaders: TStrings;
      var AAttachment: TIdAttachment);
  end;

  /// <summary>Reads one mailbox every PollInterval minutes, until stopped.</summary>
  TKXEmailPoller = class(TThread)
  private
    FAccountName: string;
    FIntervalMs: Cardinal;
    FWakeUp: TEvent;
  protected
    procedure Execute; override;
  public
    constructor Create(const AAccountName: string; const AIntervalMinutes: Integer);
    destructor Destroy; override;
    procedure Stop;
  end;

const
  // The first background reading waits a little after the start, so that it
  // does not slow the start of the server down.
  POLL_FIRST_DELAY_MS = 10000;

function StripAngles(const AValue: string): string;
begin
  Result := Trim(AValue);
  if Result.StartsWith('<') then
    Result := Result.Substring(1);
  if Result.EndsWith('>') then
    Result := Result.Substring(0, Result.Length - 1);
  Result := Trim(Result);
end;

function MediaType(const AContentType: string): string;
var
  P: Integer;
begin
  Result := AContentType;
  P := Pos(';', Result);
  if P > 0 then
    Result := Copy(Result, 1, P - 1);
  Result := LowerCase(Trim(Result));
end;

function BodyText(const ALines: TStrings): string;
begin
  Result := ALines.Text;
  // TStrings.Text ends with a line break the message did not have.
  if Result.EndsWith(sLineBreak) then
    Result := Result.Substring(0, Result.Length - Length(sLineBreak));
end;

{ TKXReceivedAttachment }

function TKXReceivedAttachment.GetSize: Int64;
begin
  Result := Length(FData);
end;

{ TKXReceivedEmail }

constructor TKXReceivedEmail.Create;
begin
  inherited Create;
  FAttachments := TObjectList<TKXReceivedAttachment>.Create(True);
end;

destructor TKXReceivedEmail.Destroy;
begin
  FreeAndNil(FAttachments);
  inherited;
end;

{ TKXReceivedEmailArchive }

constructor TKXReceivedEmailArchive.Create(const AAccountName: string;
  const AConfig: TKIMAPConfig);
begin
  inherited Create;
  FAccountName := AAccountName;
  FConfig := AConfig;
end;

function TKXReceivedEmailArchive.Contains(const AEmail: TKXReceivedEmail): Boolean;
begin
  Result := False;
end;

{ TKXReceivedEmailArchiveRegistry }

class constructor TKXReceivedEmailArchiveRegistry.Create;
begin
  FLock := TObject.Create;
  FArchives := TDictionary<string, TKXReceivedEmailArchiveClass>.Create;
end;

class destructor TKXReceivedEmailArchiveRegistry.Destroy;
begin
  FreeAndNil(FArchives);
  FreeAndNil(FLock);
end;

class procedure TKXReceivedEmailArchiveRegistry.RegisterArchive(const AName: string;
  const AClass: TKXReceivedEmailArchiveClass);
begin
  Assert(AName <> '', 'TKXReceivedEmailArchiveRegistry.RegisterArchive: empty name');
  Assert(Assigned(AClass), 'TKXReceivedEmailArchiveRegistry.RegisterArchive: no class for ' + AName);
  TMonitor.Enter(FLock);
  try
    FArchives.AddOrSetValue(AName.ToLower, AClass);
  finally
    TMonitor.Exit(FLock);
  end;
end;

class procedure TKXReceivedEmailArchiveRegistry.UnregisterArchive(const AName: string);
begin
  TMonitor.Enter(FLock);
  try
    FArchives.Remove(AName.ToLower);
  finally
    TMonitor.Exit(FLock);
  end;
end;

class function TKXReceivedEmailArchiveRegistry.IsRegistered(const AName: string): Boolean;
begin
  TMonitor.Enter(FLock);
  try
    Result := FArchives.ContainsKey(AName.ToLower);
  finally
    TMonitor.Exit(FLock);
  end;
end;

class function TKXReceivedEmailArchiveRegistry.CreateArchive(const AAccountName: string;
  const AConfig: TKIMAPConfig): TKXReceivedEmailArchive;
var
  LName: string;
  LClass: TKXReceivedEmailArchiveClass;
  LFound: Boolean;
begin
  Assert(Assigned(AConfig), 'TKXReceivedEmailArchiveRegistry.CreateArchive: no config for ' + AAccountName);
  LName := AConfig.Archive;
  if LName = '' then
    LName := KX_IMAP_DEF_ARCHIVE;
  TMonitor.Enter(FLock);
  try
    LFound := FArchives.TryGetValue(LName.ToLower, LClass);
  finally
    TMonitor.Exit(FLock);
  end;
  if not LFound then
    raise EKXEmailReceiveError.CreateFmt(_('Mailbox %s: unknown archive "%s".'),
      [AAccountName, LName]);
  Result := LClass.Create(AAccountName, AConfig);
end;

{ TKXLogReceivedEmailArchive }

procedure TKXLogReceivedEmailArchive.Store(const AEmail: TKXReceivedEmail);
begin
  TEFLogger.Instance.LogFmt('E-mail received (Log archive, not stored): mailbox %s, from %s, subject "%s", %d attachment(s), id %s',
    [AccountName, AEmail.FromAddress, AEmail.Subject, AEmail.Attachments.Count, AEmail.MessageId]);
end;

{ TKXAttachmentFactory }

class procedure TKXAttachmentFactory.CreateAttachment(const AMsg: TIdMessage;
  const AHeaders: TStrings; var AAttachment: TIdAttachment);
begin
  AAttachment := TIdAttachmentMemory.Create(AMsg.MessageParts);
end;

{ TKXEmailReceiver }

class constructor TKXEmailReceiver.Create;
begin
  PollingEnabled := True;
  FLock := TObject.Create;
  FBusyAccounts := TList<string>.Create;
  FPollers := TObjectList<TThread>.Create(False);
end;

class destructor TKXEmailReceiver.Destroy;
begin
  StopPolling;
  FreeAndNil(FPollers);
  FreeAndNil(FBusyAccounts);
  FreeAndNil(FLock);
end;

class function TKXEmailReceiver.TryBeginAccount(const AAccountName: string): Boolean;
begin
  TMonitor.Enter(FLock);
  try
    Result := not FBusyAccounts.Contains(AAccountName.ToLower);
    if Result then
      FBusyAccounts.Add(AAccountName.ToLower);
  finally
    TMonitor.Exit(FLock);
  end;
end;

class procedure TKXEmailReceiver.EndAccount(const AAccountName: string);
begin
  TMonitor.Enter(FLock);
  try
    FBusyAccounts.Remove(AAccountName.ToLower);
  finally
    TMonitor.Exit(FLock);
  end;
end;

class function TKXEmailReceiver.AccountNode(const AAccountName: string): TEFTree;
var
  LName: string;
begin
  LName := AAccountName;
  if LName = '' then
    LName := KX_IMAP_DEF_ACCOUNT;
  Result := TKConfig.Instance.Config.FindNode('Email/IMAP/' + LName);
  if not Assigned(Result) then
    raise EKXEmailReceiveError.CreateFmt(_('Mailbox %s is not declared in Config.yaml (Email/IMAP/%s).'),
      [LName, LName]);
end;

class procedure TKXEmailReceiver.PrepareMessage(const AMessage: TIdMessage);
begin
  AMessage.OnCreateAttachment := TKXAttachmentFactory.CreateAttachment;
end;

class procedure TKXEmailReceiver.ParseMessage(const AMessage: TIdMessage;
  const AEmail: TKXReceivedEmail);
var
  I: Integer;
  LPart: TIdMessagePart;
  LType: string;
  LAttachment: TKXReceivedAttachment;
  LStream: TStream;
begin
  Assert(Assigned(AMessage), 'TKXEmailReceiver.ParseMessage: no message');
  Assert(Assigned(AEmail), 'TKXEmailReceiver.ParseMessage: no e-mail');
  AEmail.MessageId := StripAngles(AMessage.MsgId);
  AEmail.InReplyTo := StripAngles(AMessage.InReplyTo);
  AEmail.FromAddress := AMessage.From.Address;
  AEmail.FromName := AMessage.From.Name;
  AEmail.ToAddresses := AMessage.Recipients.EMailAddresses;
  AEmail.CcAddresses := AMessage.CCList.EMailAddresses;
  AEmail.ReplyTo := AMessage.ReplyTo.EMailAddresses;
  AEmail.Subject := AMessage.Subject;
  AEmail.SentDate := AMessage.Date;

  if AMessage.MessageParts.Count = 0 then
  begin
    // A single-part message: the body is the message itself.
    if MediaType(AMessage.ContentType) = 'text/html' then
      AEmail.HtmlBody := BodyText(AMessage.Body)
    else
      AEmail.PlainTextBody := BodyText(AMessage.Body);
    Exit;
  end;

  for I := 0 to AMessage.MessageParts.Count - 1 do
  begin
    LPart := AMessage.MessageParts[I];
    LType := MediaType(LPart.ContentType);
    if LPart is TIdText then
    begin
      // The first text and the first HTML are the body; a multipart/alternative
      // holds both, and the containers themselves are TIdText with no body.
      if (LType = 'text/html') and (AEmail.HtmlBody = '') then
        AEmail.HtmlBody := BodyText(TIdText(LPart).Body)
      else if ((LType = 'text/plain') or (LType = '')) and (AEmail.PlainTextBody = '') then
        AEmail.PlainTextBody := BodyText(TIdText(LPart).Body);
    end
    else if LPart is TIdAttachment then
    begin
      LAttachment := TKXReceivedAttachment.Create;
      try
        LAttachment.FileName := TIdAttachment(LPart).FileName;
        LAttachment.ContentType := LType;
        LAttachment.ContentId := StripAngles(LPart.ContentID);
        LStream := TIdAttachment(LPart).OpenLoadStream;
        try
          LStream.Position := 0;
          var LData: TBytes;
          SetLength(LData, LStream.Size);
          if LStream.Size > 0 then
            LStream.ReadBuffer(LData[0], LStream.Size);
          LAttachment.Data := LData;
        finally
          TIdAttachment(LPart).CloseLoadStream;
        end;
      except
        LAttachment.Free;
        raise;
      end;
      AEmail.Attachments.Add(LAttachment);
    end;
  end;
end;

class function TKXEmailReceiver.Receive(const AAccountName: string): TKXReceiveResult;
var
  LName: string;
  LConfig: TKIMAPConfig;
  LArchive: TKXReceivedEmailArchive;
  LIMAP: TIdIMAP4;
  LSSL: TIdSSLIOHandlerSocketOpenSSL;
  LUIDs: TArray<UInt32>;
  LSearch: array[0..0] of TIdIMAP4SearchRec;
  LUIDValidity: string;
  LCount: Integer;
  LExpunge: Boolean;
  I: Integer;

  procedure Fail(const AUID: string; const AError: string);
  begin
    Inc(Result.Failed);
    if Result.FirstError = '' then
      Result.FirstError := AError;
    TEFLogger.Instance.LogFmt('E-mail: mailbox %s, message UID %s not archived: %s',
      [LName, AUID, AError]);
  end;

  // Marks, moves or deletes a message the archive took.
  procedure ApplyAfterRead(const AUID: string);
  begin
    if SameText(LConfig.AfterRead, KX_IMAP_AFTER_LEAVE) then
      Exit;
    if SameText(LConfig.AfterRead, KX_IMAP_AFTER_MOVE) then
    begin
      // IMAP4rev1 has no MOVE: copy, then delete (expunged at the end).
      if not LIMAP.UIDCopyMsg(AUID, LConfig.MoveToFolder) then
        raise EKXEmailReceiveError.CreateFmt(_('cannot move the message to the folder "%s": %s'),
          [LConfig.MoveToFolder, LIMAP.LastCmdResult.Text.Text.Trim]);
      LIMAP.UIDStoreFlags(AUID, sdAdd, [mfSeen, mfDeleted]);
      LExpunge := True;
    end
    else if SameText(LConfig.AfterRead, KX_IMAP_AFTER_DELETE) then
    begin
      LIMAP.UIDStoreFlags(AUID, sdAdd, [mfSeen, mfDeleted]);
      LExpunge := True;
    end
    else
      LIMAP.UIDStoreFlags(AUID, sdAdd, [mfSeen]);
  end;

  procedure ReadOne(const AUID: string);
  var
    LMessage: TIdMessage;
    LEmail: TKXReceivedEmail;
  begin
    LEmail := nil;
    LMessage := TIdMessage.Create(nil);
    try
      PrepareMessage(LMessage);
      // Peek: reading does not set \Seen, so a message the archive refuses
      // stays unread.
      if not LIMAP.UIDRetrievePeek(AUID, LMessage) then
      begin
        Fail(AUID, _('the server did not return the message'));
        Exit;
      end;
      LEmail := TKXReceivedEmail.Create;
      LEmail.AccountName := LName;
      LEmail.Folder := LConfig.Folder;
      LEmail.UID := AUID;
      LEmail.UIDValidity := LUIDValidity;
      LEmail.ReceivedDate := Now;
      ParseMessage(LMessage, LEmail);
      if LEmail.MessageId = '' then
        LEmail.MessageId := Format('%s.%s@%s', [LUIDValidity, AUID, LConfig.HostName]);
      if LArchive.Contains(LEmail) then
        Inc(Result.Duplicates)
      else
      begin
        LArchive.Store(LEmail);
        Inc(Result.Stored);
      end;
      ApplyAfterRead(AUID);
    finally
      LEmail.Free;
      LMessage.Free;
    end;
  end;

begin
  Result := Default(TKXReceiveResult);
  LName := AAccountName;
  if LName = '' then
    LName := KX_IMAP_DEF_ACCOUNT;
  if not TryBeginAccount(LName) then
    raise EKXEmailReceiveError.CreateFmt(_('Mailbox %s is being read already. Try again in a moment.'), [LName]);
  try
    LConfig := TKIMAPConfig.Create(AccountNode(LName));
    try
      if LConfig.HostName = '' then
        raise EKXEmailReceiveError.CreateFmt(_('Mailbox %s: HostName is missing.'), [LName]);
      if LConfig.UserName = '' then
        raise EKXEmailReceiveError.CreateFmt(_('Mailbox %s: UserName is missing.'), [LName]);
      if SameText(LConfig.AfterRead, KX_IMAP_AFTER_MOVE) and (LConfig.MoveToFolder = '') then
        raise EKXEmailReceiveError.CreateFmt(_('Mailbox %s: AfterRead is Move but MoveToFolder is missing.'), [LName]);
      if not MatchText(LConfig.AfterRead, [KX_IMAP_AFTER_MARKSEEN, KX_IMAP_AFTER_MOVE,
        KX_IMAP_AFTER_DELETE, KX_IMAP_AFTER_LEAVE]) then
        raise EKXEmailReceiveError.CreateFmt(_('Mailbox %s: unknown AfterRead "%s".'), [LName, LConfig.AfterRead]);
      if LConfig.UseTLS and not IsValidTLSMode(LConfig.TLSMode) then
        raise EKXEmailReceiveError.CreateFmt(_('Mailbox %s: unknown TLSMode "%s" (Implicit, Explicit or Required).'),
          [LName, LConfig.TLSMode]);

      LArchive := TKXReceivedEmailArchiveRegistry.CreateArchive(LName, LConfig);
      try
        LSSL := nil;
        LIMAP := TIdIMAP4.Create(nil);
        try
          LIMAP.Host := LConfig.HostName;
          LIMAP.Port := LConfig.Port;
          LIMAP.Username := LConfig.UserName;
          LIMAP.Password := LConfig.Password;
          LIMAP.ConnectTimeout := LConfig.TimeoutMs;
          LIMAP.ReadTimeout := LConfig.TimeoutMs;
          if LConfig.UseTLS then
          begin
            // Same policy as the SMTP tool: TLS 1.2, the certificate checked
            // unless VerifyCertificate says otherwise.
            LSSL := TIdSSLIOHandlerSocketOpenSSL.Create(nil);
            LSSL.SSLOptions.SSLVersions := [sslvTLSv1_2];
            LSSL.SSLOptions.Mode := sslmClient;
            if LConfig.VerifyCertificate then
              LSSL.SSLOptions.VerifyMode := [sslvrfPeer]
            else
              LSSL.SSLOptions.VerifyMode := [];
            LSSL.SSLOptions.VerifyDepth := 9;
            LSSL.Host := LConfig.HostName;
            LSSL.Port := LConfig.Port;
            LSSL.ConnectTimeout := LConfig.TimeoutMs;
            LSSL.ReadTimeout := LConfig.TimeoutMs;
            LIMAP.IOHandler := LSSL;
            if SameText(LConfig.TLSMode, KX_TLS_EXPLICIT) then
              LIMAP.UseTLS := utUseExplicitTLS
            else if IsRequiredTLSMode(LConfig.TLSMode) then
              LIMAP.UseTLS := utUseRequireTLS
            else
              LIMAP.UseTLS := utUseImplicitTLS;
          end
          else
            LIMAP.UseTLS := utNoTLSSupport;

          try
            LIMAP.Connect(True);
          except
            on E: Exception do
              raise EKXEmailReceiveError.CreateFmt(_('Mailbox %s: cannot connect to %s: %s'),
                [LName, LConfig.HostName, E.Message]);
          end;
          try
            try
              if not LIMAP.SelectMailBox(LConfig.Folder) then
                raise EKXEmailReceiveError.CreateFmt(_('Mailbox %s: cannot open the folder "%s".'),
                  [LName, LConfig.Folder]);
              LUIDValidity := LIMAP.MailBox.UIDValidity;
              LSearch[0] := Default(TIdIMAP4SearchRec);
              LSearch[0].SearchKey := skUnseen;
              if not LIMAP.UIDSearchMailBox(LSearch) then
                raise EKXEmailReceiveError.CreateFmt(_('Mailbox %s: the server refused to list the unread messages.'),
                  [LName]);
              SetLength(LUIDs, Length(LIMAP.MailBox.SearchResult));
              for I := 0 to High(LUIDs) do
                LUIDs[I] := LIMAP.MailBox.SearchResult[I];
            except
              on E: EKXEmailReceiveError do
                raise;
              on E: Exception do
                raise EKXEmailReceiveError.CreateFmt(_('Mailbox %s: %s'), [LName, E.Message]);
            end;
            TArray.Sort<UInt32>(LUIDs);
            Result.Found := Length(LUIDs);
            LCount := Result.Found;
            if (LConfig.MaxMessages > 0) and (LCount > LConfig.MaxMessages) then
              LCount := LConfig.MaxMessages;
            Result.Postponed := Result.Found - LCount;

            LExpunge := False;
            for I := 0 to LCount - 1 do
            begin
              try
                ReadOne(UIntToStr(LUIDs[I]));
              except
                on E: Exception do
                begin
                  Fail(UIntToStr(LUIDs[I]), E.Message);
                  // A dropped connection fails every message after it.
                  if not LIMAP.Connected then
                    Break;
                end;
              end;
            end;
            if LExpunge and LIMAP.Connected then
              LIMAP.ExpungeMailBox;
          finally
            if LIMAP.Connected then
              try
                LIMAP.Disconnect;
              except
                // The mail is read: a failed goodbye changes nothing.
              end;
          end;
        finally
          LIMAP.IOHandler := nil;
          FreeAndNil(LIMAP);
          FreeAndNil(LSSL);
        end;
      finally
        FreeAndNil(LArchive);
      end;
    finally
      FreeAndNil(LConfig);
    end;
  finally
    EndAccount(LName);
  end;

  if (Result.Found > 0) or (Result.Failed > 0) then
    TEFLogger.Instance.LogFmt('E-mail: mailbox %s: %d unread, %d archived, %d already archived, %d failed, %d postponed',
      [LName, Result.Found, Result.Stored, Result.Duplicates, Result.Failed, Result.Postponed]);
end;

class procedure TKXEmailReceiver.StartPolling;
var
  LNode: TEFNode;
  LConfig: TKIMAPConfig;
  I: Integer;
begin
  if not PollingEnabled then
    Exit;
  if not Assigned(TKConfig.Instance.Config.FindNode('Email/IMAP')) then
    Exit;
  LNode := TKConfig.Instance.Config.FindNode('Email/IMAP');
  TMonitor.Enter(FLock);
  try
    if FPollers.Count > 0 then
      Exit;
    for I := 0 to LNode.ChildCount - 1 do
    begin
      LConfig := TKIMAPConfig.Create(LNode.Children[I]);
      try
        if LConfig.PollInterval > 0 then
        begin
          FPollers.Add(TKXEmailPoller.Create(LNode.Children[I].Name, LConfig.PollInterval));
          TEFLogger.Instance.LogFmt('E-mail: mailbox %s is read every %d minute(s)',
            [LNode.Children[I].Name, LConfig.PollInterval]);
        end;
      finally
        LConfig.Free;
      end;
    end;
  finally
    TMonitor.Exit(FLock);
  end;
end;

class procedure TKXEmailReceiver.StopPolling;
var
  LPollers: TArray<TThread>;
  LPoller: TThread;
begin
  if not Assigned(FLock) then
    Exit;
  TMonitor.Enter(FLock);
  try
    LPollers := FPollers.ToArray;
    FPollers.Clear;
  finally
    TMonitor.Exit(FLock);
  end;
  for LPoller in LPollers do
    TKXEmailPoller(LPoller).Stop;
  for LPoller in LPollers do
  begin
    LPoller.WaitFor;
    LPoller.Free;
  end;
end;

{ TKXEmailPoller }

constructor TKXEmailPoller.Create(const AAccountName: string; const AIntervalMinutes: Integer);
begin
  FAccountName := AAccountName;
  FIntervalMs := Cardinal(Max(1, AIntervalMinutes)) * 60000;
  FWakeUp := TEvent.Create(nil, True, False, '');
  inherited Create(False);
end;

destructor TKXEmailPoller.Destroy;
begin
  inherited;
  FreeAndNil(FWakeUp);
end;

procedure TKXEmailPoller.Stop;
begin
  Terminate;
  FWakeUp.SetEvent;
end;

procedure TKXEmailPoller.Execute;
var
  LWaitMs: Cardinal;
begin
  NameThreadForDebugging('KittoX e-mail poller ' + FAccountName);
  {$IFDEF MSWINDOWS}
  // FireDAC's MSSQL driver (and ADO) need COM on the thread that uses them.
  CoInitializeEx(nil, COINIT_MULTITHREADED);
  {$ENDIF}
  try
    LWaitMs := POLL_FIRST_DELAY_MS;
    while not Terminated do
    begin
      FWakeUp.WaitFor(LWaitMs);
      if Terminated then
        Break;
      try
        TKXEmailReceiver.Receive(FAccountName);
      except
        on E: Exception do
          TEFLogger.Instance.LogFmt('E-mail: mailbox %s not read: %s', [FAccountName, E.Message]);
      end;
      // The connection belongs to this thread: give it back between readings,
      // so that a database restart in the meantime is not a broken connection.
      TKConfig.ClearDatabase;
      LWaitMs := FIntervalMs;
    end;
  finally
    TKConfig.ClearDatabase;
    {$IFDEF MSWINDOWS}
    CoUninitialize;
    {$ENDIF}
  end;
end;

initialization
  TKXReceivedEmailArchiveRegistry.RegisterArchive(KX_IMAP_DEF_ARCHIVE, TKXLogReceivedEmailArchive);

finalization
  TKXReceivedEmailArchiveRegistry.UnregisterArchive(KX_IMAP_DEF_ARCHIVE);

end.
