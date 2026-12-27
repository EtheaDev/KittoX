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
///  Tests of Kitto.Email.Receive: decoding of the messages and the reading of
///  a mailbox end to end, against a local server that plays IMAP4rev1 (the
///  commands Indy's client sends, answered as a real server does), with an
///  archive that records what it is given. No real mailbox is touched.
/// </summary>
unit Kitto.EmailReceiveTests;

interface

uses
  DUnitX.TestFramework;

type
  [TestFixture]
  TKXEmailReceiveTests = class
  public
    [Setup]
    procedure Setup;
    [TearDown]
    procedure TearDown;
    /// <summary>Multipart: text, HTML, an attachment and an inline image;
    /// encoded subject and sender name; Message-ID and In-Reply-To without
    /// angle brackets.</summary>
    [Test]
    procedure Parse_Multipart_ReadsBodiesAndAttachments;
    /// <summary>A single-part HTML message: the body goes to HtmlBody.</summary>
    [Test]
    procedure Parse_SinglePartHtml_IsTheHtmlBody;
    /// <summary>Log is the archive of the framework; an unknown name raises.</summary>
    [Test]
    procedure Registry_KnowsLogAndRefusesUnknown;
    /// <summary>The unread messages are archived, the oldest first, and marked
    /// as read; the message already read is not fetched.</summary>
    [Test]
    procedure Receive_StoresTheUnreadAndMarksThemSeen;
    /// <summary>A message the archive has already is not stored again, but is
    /// marked as read.</summary>
    [Test]
    procedure Receive_Duplicate_IsNotStoredTwice;
    /// <summary>A message the archive refuses stays unread; the others go on.</summary>
    [Test]
    procedure Receive_Refused_StaysUnread;
    /// <summary>Move: copied to the folder, deleted and expunged.</summary>
    [Test]
    procedure Receive_Move_CopiesDeletesAndExpunges;
    /// <summary>Delete: deleted and expunged, not copied.</summary>
    [Test]
    procedure Receive_Delete_DeletesAndExpunges;
    /// <summary>Leave: nothing is stored on the server.</summary>
    [Test]
    procedure Receive_Leave_TouchesNothing;
    /// <summary>MaxMessages: the oldest are read, the others are postponed.</summary>
    [Test]
    procedure Receive_MaxMessages_PostponesTheRest;
    /// <summary>A message without Message-ID gets UIDValidity.UID@host.</summary>
    [Test]
    procedure Receive_NoMessageId_GetsOne;
    /// <summary>Refused credentials raise EKXEmailReceiveError.</summary>
    [Test]
    procedure Receive_WrongPassword_Raises;
    /// <summary>A folder that does not exist raises EKXEmailReceiveError.</summary>
    [Test]
    procedure Receive_MissingFolder_Raises;
    /// <summary>Settings that cannot work are refused before connecting.</summary>
    [Test]
    procedure Receive_BadSettings_AreRefusedBeforeConnecting;
    /// <summary>A TLSMode outside the list is refused before connecting, instead
    /// of falling back to the default; Require is the older spelling of
    /// Required.</summary>
    [Test]
    procedure TLSMode_UnknownIsRefused_RequireIsRequired;
    /// <summary>A mailbox that is not declared raises.</summary>
    [Test]
    procedure Receive_UndeclaredMailbox_Raises;
  end;

implementation

uses
  System.SysUtils,
  System.Classes,
  System.IOUtils,
  System.SyncObjs,
  System.Generics.Collections,
  IdGlobal,
  IdContext,
  IdCustomTCPServer,
  IdTCPServer,
  IdMessage,
  IdMessageHelper,
  Kitto.Config,
  Kitto.Config.Email,
  Kitto.Email.Receive,
  Kitto.TestUtils;

const
  MOCK_PORT = 47812;
  ARCHIVE_NAME = 'TestArchive';
  ACCOUNT = 'Test';
  CRLF = #13#10;

type
  TMockMessage = class
    UID: Integer;
    Seen: Boolean;
    Deleted: Boolean;
    Raw: string;
  end;

  /// <summary>
  ///  A local IMAP4rev1 server with one folder (INBOX) and the folder
  ///  Archived as the only target of COPY. It answers the commands Indy's
  ///  client sends and records them.
  /// </summary>
  TMockIMAPServer = class
  private
    FServer: TIdTCPServer;
    FLock: TCriticalSection;
    FMessages: TObjectList<TMockMessage>;
    FCommands: TStringList;
    FCopied: TStringList;
    procedure Execute(AContext: TIdContext);
    procedure Connect(AContext: TIdContext);
    function FindMessage(const AUID: Integer): TMockMessage;
  public
    constructor Create;
    destructor Destroy; override;
    procedure AddMessage(const AUID: Integer; const ARaw: string; const ASeen: Boolean = False);
    function Message(const AUID: Integer): TMockMessage;
    function CommandCount(const APrefix: string): Integer;
    function Copied: string;
    function MessageCount: Integer;
  end;

  /// <summary>Records what it is given; Known says which Message-IDs it has
  /// already, RefuseSubject which message it refuses.</summary>
  TTestArchive = class(TKXReceivedEmailArchive)
  public
    class var Stored: TStringList;
    class var Known: TStringList;
    class var RefuseSubject: string;
    class var Attachments: string;
    function Contains(const AEmail: TKXReceivedEmail): Boolean; override;
    procedure Store(const AEmail: TKXReceivedEmail); override;
  end;

var
  GServer: TMockIMAPServer;

function Lines(const AText: string): string;
begin
  // The raw messages are written with LF in the source; the wire wants CRLF.
  Result := StringReplace(StringReplace(AText, CRLF, #10, [rfReplaceAll]), #10, CRLF, [rfReplaceAll]);
end;

function SimpleMessage(const ASubject: string; const AMessageId: string = ''): string;
begin
  Result := 'From: Mario Rossi <mario@example.com>' + CRLF +
    'To: club@example.com' + CRLF +
    'Subject: ' + ASubject + CRLF +
    'Date: Thu, 24 Dec 2026 10:15:00 +0100' + CRLF;
  if AMessageId <> '' then
    Result := Result + 'Message-ID: <' + AMessageId + '>' + CRLF;
  Result := Result + 'MIME-Version: 1.0' + CRLF +
    'Content-Type: text/plain; charset=utf-8' + CRLF +
    'Content-Transfer-Encoding: 7bit' + CRLF + CRLF +
    'Body of ' + ASubject + CRLF;
end;

const
  MULTIPART_MESSAGE =
    'From: =?UTF-8?B?TmljY29sw7IgQmlhbmNoaQ==?= <niccolo@example.com>'#10 +
    'To: club@example.com, segreteria@example.com'#10 +
    'Cc: coach@example.com'#10 +
    'Reply-To: niccolo.home@example.com'#10 +
    'Subject: =?UTF-8?Q?Iscrizione_e_certificato_m=C3=A9dico?='#10 +
    'Date: Wed, 23 Dec 2026 18:30:00 +0100'#10 +
    'Message-ID: <abc.123@mail.example.com>'#10 +
    'In-Reply-To: <out.42@club.example.com>'#10 +
    'MIME-Version: 1.0'#10 +
    'Content-Type: multipart/mixed; boundary="MIX"'#10 +
    #10 +
    '--MIX'#10 +
    'Content-Type: multipart/related; boundary="REL"'#10 +
    #10 +
    '--REL'#10 +
    'Content-Type: multipart/alternative; boundary="ALT"'#10 +
    #10 +
    '--ALT'#10 +
    'Content-Type: text/plain; charset=utf-8'#10 +
    'Content-Transfer-Encoding: quoted-printable'#10 +
    #10 +
    'Buongiorno, allego il certificato. Perch=C3=A9 no?'#10 +
    '--ALT'#10 +
    'Content-Type: text/html; charset=utf-8'#10 +
    'Content-Transfer-Encoding: quoted-printable'#10 +
    #10 +
    '<p>Buongiorno, allego il <b>certificato</b>. Perch=C3=A9 no?</p><img src=3D"cid:logo1">'#10 +
    '--ALT--'#10 +
    '--REL'#10 +
    'Content-Type: image/png'#10 +
    'Content-Transfer-Encoding: base64'#10 +
    'Content-ID: <logo1>'#10 +
    'Content-Disposition: inline; filename="logo.png"'#10 +
    #10 +
    'iVBORw0KGgo='#10 +
    '--REL--'#10 +
    '--MIX'#10 +
    'Content-Type: application/pdf; name="certificato.pdf"'#10 +
    'Content-Transfer-Encoding: base64'#10 +
    'Content-Disposition: attachment; filename="certificato.pdf"'#10 +
    #10 +
    'JVBERi0xLjQKJcOkw7zDtsOfCg=='#10 +
    '--MIX--'#10;

{ TMockIMAPServer }

constructor TMockIMAPServer.Create;
begin
  inherited Create;
  FLock := TCriticalSection.Create;
  FMessages := TObjectList<TMockMessage>.Create(True);
  FCommands := TStringList.Create;
  FCopied := TStringList.Create;
  FServer := TIdTCPServer.Create(nil);
  FServer.DefaultPort := MOCK_PORT;
  with FServer.Bindings.Add do
  begin
    IP := '127.0.0.1';
    Port := MOCK_PORT;
  end;
  FServer.OnConnect := Connect;
  FServer.OnExecute := Execute;
  FServer.Active := True;
end;

destructor TMockIMAPServer.Destroy;
begin
  FServer.Active := False;
  FreeAndNil(FServer);
  FreeAndNil(FCopied);
  FreeAndNil(FCommands);
  FreeAndNil(FMessages);
  FreeAndNil(FLock);
  inherited;
end;

procedure TMockIMAPServer.AddMessage(const AUID: Integer; const ARaw: string; const ASeen: Boolean);
var
  LMessage: TMockMessage;
begin
  LMessage := TMockMessage.Create;
  LMessage.UID := AUID;
  LMessage.Raw := Lines(ARaw);
  LMessage.Seen := ASeen;
  FLock.Enter;
  try
    FMessages.Add(LMessage);
  finally
    FLock.Leave;
  end;
end;

function TMockIMAPServer.FindMessage(const AUID: Integer): TMockMessage;
var
  LMessage: TMockMessage;
begin
  for LMessage in FMessages do
    if LMessage.UID = AUID then
      Exit(LMessage);
  Result := nil;
end;

function TMockIMAPServer.Message(const AUID: Integer): TMockMessage;
begin
  FLock.Enter;
  try
    Result := FindMessage(AUID);
  finally
    FLock.Leave;
  end;
end;

function TMockIMAPServer.MessageCount: Integer;
begin
  FLock.Enter;
  try
    Result := FMessages.Count;
  finally
    FLock.Leave;
  end;
end;

function TMockIMAPServer.CommandCount(const APrefix: string): Integer;
var
  S: string;
begin
  Result := 0;
  FLock.Enter;
  try
    for S in FCommands do
      if S.StartsWith(APrefix, True) then
        Inc(Result);
  finally
    FLock.Leave;
  end;
end;

function TMockIMAPServer.Copied: string;
begin
  FLock.Enter;
  try
    Result := FCopied.CommaText;
  finally
    FLock.Leave;
  end;
end;

procedure TMockIMAPServer.Connect(AContext: TIdContext);
begin
  AContext.Connection.IOHandler.WriteLn('* OK Mock IMAP4rev1 ready');
end;

procedure TMockIMAPServer.Execute(AContext: TIdContext);
var
  LLine, LTag, LCommand, LArgs, LUpper: string;
  P: Integer;
  LMessage: TMockMessage;
  LBytes: TIdBytes;
  LUIDs: string;
  I: Integer;

  procedure Answer(const AText: string);
  begin
    AContext.Connection.IOHandler.WriteLn(AText);
  end;

  function ArgUID: Integer;
  begin
    // "<uid> <rest>" -> uid
    Result := StrToIntDef(Copy(LArgs, 1, Pos(' ', LArgs + ' ') - 1), -1);
  end;

begin
  LLine := AContext.Connection.IOHandler.ReadLn;
  if LLine = '' then
    Exit;
  P := Pos(' ', LLine);
  LTag := Copy(LLine, 1, P - 1);
  LCommand := Copy(LLine, P + 1, MaxInt);
  LUpper := UpperCase(LCommand);
  FLock.Enter;
  try
    // The password does not go to the record.
    if LUpper.StartsWith('LOGIN ') then
      FCommands.Add('LOGIN')
    else
      FCommands.Add(LCommand);

    if LUpper = 'CAPABILITY' then
    begin
      Answer('* CAPABILITY IMAP4rev1 AUTH=PLAIN');
      Answer(LTag + ' OK CAPABILITY completed');
    end
    else if LUpper.StartsWith('LOGIN ') then
    begin
      if LCommand = 'LOGIN club@example.com "s3cret"' then
        Answer(LTag + ' OK LOGIN completed')
      else
        Answer(LTag + ' NO [AUTHENTICATIONFAILED] Invalid credentials');
    end
    else if LUpper.StartsWith('SELECT ') then
    begin
      if SameText(LCommand, 'SELECT "INBOX"') then
      begin
        Answer(Format('* %d EXISTS', [FMessages.Count]));
        Answer('* 0 RECENT');
        Answer('* OK [UIDVALIDITY 777] UIDs valid');
        Answer('* FLAGS (\Answered \Flagged \Deleted \Seen \Draft)');
        Answer(LTag + ' OK [READ-WRITE] SELECT completed');
      end
      else
        Answer(LTag + ' NO Mailbox does not exist');
    end
    else if LUpper.StartsWith('UID SEARCH') then
    begin
      LUIDs := '';
      // Out of order on purpose: the client must sort.
      for I := FMessages.Count - 1 downto 0 do
        if not FMessages[I].Seen and not FMessages[I].Deleted then
          LUIDs := LUIDs + ' ' + IntToStr(FMessages[I].UID);
      Answer('* SEARCH' + LUIDs);
      Answer(LTag + ' OK SEARCH completed');
    end
    else if LUpper.StartsWith('UID FETCH ') then
    begin
      LArgs := Copy(LCommand, 11, MaxInt);
      LMessage := FindMessage(ArgUID);
      if Assigned(LMessage) then
      begin
        LBytes := ToBytes(LMessage.Raw, IndyTextEncoding_UTF8);
        AContext.Connection.IOHandler.Write(Format('* %d FETCH (UID %d BODY[] {%d}', [FMessages.IndexOf(LMessage) + 1,
          LMessage.UID, Length(LBytes)]) + CRLF);
        AContext.Connection.IOHandler.Write(LBytes);
        AContext.Connection.IOHandler.Write(')' + CRLF);
      end;
      Answer(LTag + ' OK FETCH completed');
    end
    else if LUpper.StartsWith('UID STORE ') then
    begin
      LArgs := Copy(LCommand, 11, MaxInt);
      LMessage := FindMessage(ArgUID);
      if Assigned(LMessage) then
      begin
        if Pos('\SEEN', UpperCase(LArgs)) > 0 then
          LMessage.Seen := True;
        if Pos('\DELETED', UpperCase(LArgs)) > 0 then
          LMessage.Deleted := True;
      end;
      Answer(LTag + ' OK STORE completed');
    end
    else if LUpper.StartsWith('UID COPY ') then
    begin
      LArgs := Copy(LCommand, 10, MaxInt);
      if LArgs.EndsWith(' "Archived"') then
      begin
        FCopied.Add(IntToStr(ArgUID));
        Answer(LTag + ' OK COPY completed');
      end
      else
        Answer(LTag + ' NO [TRYCREATE] Mailbox does not exist');
    end
    else if LUpper = 'EXPUNGE' then
    begin
      for I := FMessages.Count - 1 downto 0 do
        if FMessages[I].Deleted then
        begin
          Answer(Format('* %d EXPUNGE', [I + 1]));
          FMessages.Delete(I);
        end;
      Answer(LTag + ' OK EXPUNGE completed');
    end
    else if LUpper = 'LOGOUT' then
    begin
      Answer('* BYE Mock logging out');
      Answer(LTag + ' OK LOGOUT completed');
      AContext.Connection.Disconnect;
    end
    else if LUpper = 'NOOP' then
      Answer(LTag + ' OK NOOP completed')
    else
      Answer(LTag + ' BAD Unknown command');
  finally
    FLock.Leave;
  end;
end;

{ TTestArchive }

function TTestArchive.Contains(const AEmail: TKXReceivedEmail): Boolean;
begin
  Result := Known.IndexOf(AEmail.MessageId) >= 0;
end;

procedure TTestArchive.Store(const AEmail: TKXReceivedEmail);
var
  LAttachment: TKXReceivedAttachment;
begin
  if (RefuseSubject <> '') and (AEmail.Subject = RefuseSubject) then
    raise Exception.Create('refused by the archive');
  Stored.Add(AEmail.Subject + '|' + AEmail.MessageId + '|' + AEmail.UID);
  for LAttachment in AEmail.Attachments do
    Attachments := Attachments + LAttachment.FileName + ':' + IntToStr(LAttachment.Size) + ';';
end;

{ helpers }

/// <summary>Runs AProc and checks that it raises EKXEmailReceiveError, with
/// AMessage when it is not empty.</summary>
procedure ExpectReceiveError(const AProc: TProc; const AMessage: string);
begin
  try
    AProc();
  except
    on E: EKXEmailReceiveError do
    begin
      if AMessage <> '' then
        Assert.AreEqual(AMessage, E.Message, 'error message');
      Exit;
    end;
  end;
  Assert.Fail('EKXEmailReceiveError expected: ' + AMessage);
end;

function LoadMessage(const ARaw: string): TIdMessage;
var
  LStream: TStringStream;
begin
  Result := TIdMessage.Create(nil);
  try
    TKXEmailReceiver.PrepareMessage(Result);
    LStream := TStringStream.Create(Lines(ARaw), TEncoding.UTF8);
    try
      // IMAP data is not dot-stuffed: the same call Indy's IMAP client makes.
      Result.LoadFromStream(LStream, False, False);
    finally
      LStream.Free;
    end;
  except
    Result.Free;
    raise;
  end;
end;

procedure SetMailbox(const APath, AValue: string);
begin
  TKConfig.Instance.Config.SetString('Email/IMAP/' + ACCOUNT + '/' + APath, AValue);
end;

{ TKXEmailReceiveTests }

procedure TKXEmailReceiveTests.Setup;
begin
  TKConfig.AppHomePath := IncludeTrailingPathDelimiter(
    TPath.Combine(TKTestUtils.DataPath, 'ChatScreenHome'));
  TKConfig.DestroyInstance;
  TKConfig.Instance;
  SetMailbox('HostName', '127.0.0.1');
  SetMailbox('Port', IntToStr(MOCK_PORT));
  SetMailbox('UseTLS', 'False');
  SetMailbox('UserName', 'club@example.com');
  SetMailbox('Password', 's3cret');
  SetMailbox('Archive', ARCHIVE_NAME);
  SetMailbox('TimeoutMs', '5000');
  if not TKXReceivedEmailArchiveRegistry.IsRegistered(ARCHIVE_NAME) then
    TKXReceivedEmailArchiveRegistry.RegisterArchive(ARCHIVE_NAME, TTestArchive);
  TTestArchive.Stored := TStringList.Create;
  TTestArchive.Known := TStringList.Create;
  TTestArchive.RefuseSubject := '';
  TTestArchive.Attachments := '';
  GServer := TMockIMAPServer.Create;
end;

procedure TKXEmailReceiveTests.TearDown;
begin
  FreeAndNil(GServer);
  FreeAndNil(TTestArchive.Stored);
  FreeAndNil(TTestArchive.Known);
  TKXReceivedEmailArchiveRegistry.UnregisterArchive(ARCHIVE_NAME);
  TKConfig.DestroyInstance;
end;

procedure TKXEmailReceiveTests.Parse_Multipart_ReadsBodiesAndAttachments;
var
  LMessage: TIdMessage;
  LEmail: TKXReceivedEmail;
begin
  LMessage := LoadMessage(MULTIPART_MESSAGE);
  LEmail := TKXReceivedEmail.Create;
  try
    TKXEmailReceiver.ParseMessage(LMessage, LEmail);
    Assert.AreEqual('abc.123@mail.example.com', LEmail.MessageId, 'Message-ID');
    Assert.AreEqual('out.42@club.example.com', LEmail.InReplyTo, 'In-Reply-To');
    Assert.AreEqual('niccolo@example.com', LEmail.FromAddress, 'from');
    Assert.AreEqual('Niccolò Bianchi', LEmail.FromName, 'encoded sender name');
    Assert.AreEqual('Iscrizione e certificato médico', LEmail.Subject, 'encoded subject');
    Assert.IsTrue(Pos('segreteria@example.com', LEmail.ToAddresses) > 0, 'second recipient: ' + LEmail.ToAddresses);
    Assert.AreEqual('coach@example.com', LEmail.CcAddresses, 'cc');
    Assert.AreEqual('niccolo.home@example.com', LEmail.ReplyTo, 'reply-to');
    Assert.AreEqual('Buongiorno, allego il certificato. Perché no?', LEmail.PlainTextBody, 'text body');
    Assert.IsTrue(Pos('<b>certificato</b>. Perché no?', LEmail.HtmlBody) > 0, 'html body: ' + LEmail.HtmlBody);
    Assert.IsTrue(LEmail.SentDate > 0, 'date');
    Assert.AreEqual(2, Integer(LEmail.Attachments.Count), 'inline image and pdf');
    Assert.AreEqual('logo.png', LEmail.Attachments[0].FileName, 'inline name');
    Assert.AreEqual('logo1', LEmail.Attachments[0].ContentId, 'inline content id');
    Assert.AreEqual('image/png', LEmail.Attachments[0].ContentType, 'inline type');
    Assert.AreEqual('certificato.pdf', LEmail.Attachments[1].FileName, 'pdf name');
    Assert.AreEqual('application/pdf', LEmail.Attachments[1].ContentType, 'pdf type');
    Assert.AreEqual('', LEmail.Attachments[1].ContentId, 'pdf has no content id');
    Assert.AreEqual(Int64(19), LEmail.Attachments[1].Size, 'pdf decoded from base64');
    Assert.AreEqual(Byte(Ord('%')), LEmail.Attachments[1].Data[0], 'pdf content');
  finally
    LEmail.Free;
    LMessage.Free;
  end;
end;

procedure TKXEmailReceiveTests.Parse_SinglePartHtml_IsTheHtmlBody;
var
  LMessage: TIdMessage;
  LEmail: TKXReceivedEmail;
begin
  LMessage := LoadMessage(
    'From: a@example.com'#10 +
    'Subject: Html'#10 +
    'MIME-Version: 1.0'#10 +
    'Content-Type: text/html; charset=utf-8'#10 +
    #10 +
    '<p>Hello</p>'#10);
  LEmail := TKXReceivedEmail.Create;
  try
    TKXEmailReceiver.ParseMessage(LMessage, LEmail);
    Assert.AreEqual('<p>Hello</p>', LEmail.HtmlBody, 'html');
    Assert.AreEqual('', LEmail.PlainTextBody, 'no text');
    Assert.AreEqual(0, Integer(LEmail.Attachments.Count), 'no attachments');
    Assert.AreEqual('', LEmail.MessageId, 'no Message-ID in the message');
  finally
    LEmail.Free;
    LMessage.Free;
  end;
end;

procedure TKXEmailReceiveTests.Registry_KnowsLogAndRefusesUnknown;
begin
  Assert.IsTrue(TKXReceivedEmailArchiveRegistry.IsRegistered('Log'), 'Log');
  Assert.IsTrue(TKXReceivedEmailArchiveRegistry.IsRegistered('log'), 'case insensitive');
  SetMailbox('Archive', 'NoSuchArchive');
  ExpectReceiveError(
    procedure begin TKXEmailReceiver.Receive(ACCOUNT); end,
    'Mailbox Test: unknown archive "NoSuchArchive".');
  Assert.AreEqual(0, GServer.CommandCount('LOGIN'), 'refused before connecting');
end;

procedure TKXEmailReceiveTests.Receive_StoresTheUnreadAndMarksThemSeen;
var
  LResult: TKXReceiveResult;
begin
  GServer.AddMessage(11, MULTIPART_MESSAGE);
  GServer.AddMessage(12, SimpleMessage('Already read', 'r@x'), True);
  GServer.AddMessage(13, SimpleMessage('Second', 'm13@x'));
  LResult := TKXEmailReceiver.Receive(ACCOUNT);
  Assert.AreEqual(2, LResult.Found, 'found');
  Assert.AreEqual(2, LResult.Stored, 'stored');
  Assert.AreEqual(0, LResult.Failed, 'failed: ' + LResult.FirstError);
  Assert.AreEqual(2, Integer(TTestArchive.Stored.Count), 'archive');
  Assert.AreEqual('Iscrizione e certificato médico|abc.123@mail.example.com|11',
    TTestArchive.Stored[0], 'oldest first');
  Assert.AreEqual('Second|m13@x|13', TTestArchive.Stored[1], 'then the next');
  Assert.AreEqual('logo.png:8;certificato.pdf:19;', TTestArchive.Attachments,
    'attachments handed to the archive');
  Assert.IsTrue(GServer.Message(11).Seen, '11 marked as read');
  Assert.IsTrue(GServer.Message(13).Seen, '13 marked as read');
  Assert.IsFalse(GServer.Message(11).Deleted, '11 not deleted');
  Assert.AreEqual(2, GServer.CommandCount('UID FETCH'), 'the read one is not fetched');
  Assert.AreEqual(2, GServer.CommandCount('UID FETCH 1'), 'by UID');
  Assert.AreEqual(0, GServer.CommandCount('EXPUNGE'), 'nothing to expunge');
  Assert.AreEqual(1, GServer.CommandCount('LOGOUT'), 'logged out');
end;

procedure TKXEmailReceiveTests.Receive_Duplicate_IsNotStoredTwice;
var
  LResult: TKXReceiveResult;
begin
  GServer.AddMessage(5, SimpleMessage('Old one', 'dup@x'));
  GServer.AddMessage(6, SimpleMessage('New one', 'new@x'));
  TTestArchive.Known.Add('dup@x');
  LResult := TKXEmailReceiver.Receive(ACCOUNT);
  Assert.AreEqual(1, LResult.Stored, 'stored');
  Assert.AreEqual(1, LResult.Duplicates, 'duplicates');
  Assert.AreEqual(1, Integer(TTestArchive.Stored.Count), 'archive');
  Assert.IsTrue(GServer.Message(5).Seen, 'the duplicate is marked as read too');
end;

procedure TKXEmailReceiveTests.Receive_Refused_StaysUnread;
var
  LResult: TKXReceiveResult;
begin
  GServer.AddMessage(1, SimpleMessage('Bad', 'bad@x'));
  GServer.AddMessage(2, SimpleMessage('Good', 'good@x'));
  TTestArchive.RefuseSubject := 'Bad';
  LResult := TKXEmailReceiver.Receive(ACCOUNT);
  Assert.AreEqual(1, LResult.Stored, 'stored');
  Assert.AreEqual(1, LResult.Failed, 'failed');
  Assert.AreEqual('refused by the archive', LResult.FirstError, 'first error');
  Assert.IsFalse(GServer.Message(1).Seen, 'the refused one stays unread');
  Assert.IsTrue(GServer.Message(2).Seen, 'the other one is read');
end;

procedure TKXEmailReceiveTests.Receive_Move_CopiesDeletesAndExpunges;
var
  LResult: TKXReceiveResult;
begin
  SetMailbox('AfterRead', 'Move');
  SetMailbox('MoveToFolder', 'Archived');
  GServer.AddMessage(21, SimpleMessage('To move', 'mv@x'));
  GServer.AddMessage(22, SimpleMessage('Was read', 'wr@x'), True);
  LResult := TKXEmailReceiver.Receive(ACCOUNT);
  Assert.AreEqual(1, LResult.Stored, 'stored');
  Assert.AreEqual('21', GServer.Copied, 'copied to Archived');
  Assert.AreEqual(1, GServer.CommandCount('EXPUNGE'), 'expunged');
  Assert.IsNull(GServer.Message(21), 'gone from INBOX');
  Assert.IsNotNull(GServer.Message(22), 'the read one stays');
end;

procedure TKXEmailReceiveTests.Receive_Delete_DeletesAndExpunges;
begin
  SetMailbox('AfterRead', 'Delete');
  GServer.AddMessage(31, SimpleMessage('To delete', 'del@x'));
  TKXEmailReceiver.Receive(ACCOUNT);
  Assert.AreEqual('', GServer.Copied, 'not copied');
  Assert.AreEqual(1, GServer.CommandCount('EXPUNGE'), 'expunged');
  Assert.AreEqual(0, GServer.MessageCount, 'gone');
end;

procedure TKXEmailReceiveTests.Receive_Leave_TouchesNothing;
var
  LResult: TKXReceiveResult;
begin
  SetMailbox('AfterRead', 'Leave');
  GServer.AddMessage(41, SimpleMessage('Stays', 'st@x'));
  LResult := TKXEmailReceiver.Receive(ACCOUNT);
  Assert.AreEqual(1, LResult.Stored, 'stored');
  Assert.AreEqual(0, GServer.CommandCount('UID STORE'), 'no flag set');
  Assert.IsFalse(GServer.Message(41).Seen, 'still unread');
end;

procedure TKXEmailReceiveTests.Receive_MaxMessages_PostponesTheRest;
var
  LResult: TKXReceiveResult;
begin
  SetMailbox('MaxMessages', '2');
  GServer.AddMessage(103, SimpleMessage('Third', 'c@x'));
  GServer.AddMessage(101, SimpleMessage('First', 'a@x'));
  GServer.AddMessage(102, SimpleMessage('Second', 'b@x'));
  LResult := TKXEmailReceiver.Receive(ACCOUNT);
  Assert.AreEqual(3, LResult.Found, 'found');
  Assert.AreEqual(2, LResult.Stored, 'stored');
  Assert.AreEqual(1, LResult.Postponed, 'postponed');
  Assert.AreEqual('First|a@x|101', TTestArchive.Stored[0], 'oldest first');
  Assert.AreEqual('Second|b@x|102', TTestArchive.Stored[1], 'second oldest');
  Assert.IsFalse(GServer.Message(103).Seen, 'the newest waits');
end;

procedure TKXEmailReceiveTests.Receive_NoMessageId_GetsOne;
begin
  GServer.AddMessage(7, SimpleMessage('No id'));
  TKXEmailReceiver.Receive(ACCOUNT);
  Assert.AreEqual('No id|777.7@127.0.0.1|7', TTestArchive.Stored[0], 'UIDValidity.UID@host');
end;

procedure TKXEmailReceiveTests.Receive_WrongPassword_Raises;
begin
  SetMailbox('Password', 'wrong');
  GServer.AddMessage(1, SimpleMessage('Never', 'n@x'));
  ExpectReceiveError(
    procedure begin TKXEmailReceiver.Receive(ACCOUNT); end, '');
  Assert.AreEqual(0, Integer(TTestArchive.Stored.Count), 'nothing stored');
  Assert.IsFalse(GServer.Message(1).Seen, 'nothing marked');
end;

procedure TKXEmailReceiveTests.Receive_MissingFolder_Raises;
begin
  SetMailbox('Folder', 'Nowhere');
  ExpectReceiveError(
    procedure begin TKXEmailReceiver.Receive(ACCOUNT); end,
    'Mailbox Test: cannot open the folder "Nowhere".');
end;

procedure TKXEmailReceiveTests.Receive_BadSettings_AreRefusedBeforeConnecting;
begin
  SetMailbox('AfterRead', 'Move');
  ExpectReceiveError(
    procedure begin TKXEmailReceiver.Receive(ACCOUNT); end,
    'Mailbox Test: AfterRead is Move but MoveToFolder is missing.');
  SetMailbox('AfterRead', 'Archive');
  ExpectReceiveError(
    procedure begin TKXEmailReceiver.Receive(ACCOUNT); end,
    'Mailbox Test: unknown AfterRead "Archive".');
  SetMailbox('AfterRead', 'MarkSeen');
  SetMailbox('HostName', '');
  ExpectReceiveError(
    procedure begin TKXEmailReceiver.Receive(ACCOUNT); end,
    'Mailbox Test: HostName is missing.');
  Assert.AreEqual(0, GServer.CommandCount('LOGIN'), 'never connected');
end;

procedure TKXEmailReceiveTests.TLSMode_UnknownIsRefused_RequireIsRequired;
begin
  Assert.IsTrue(IsValidTLSMode('Explicit'), 'Explicit');
  Assert.IsTrue(IsValidTLSMode('implicit'), 'case ignored');
  Assert.IsTrue(IsValidTLSMode('Required'), 'Required');
  Assert.IsTrue(IsValidTLSMode('Require'), 'the older spelling');
  Assert.IsFalse(IsValidTLSMode('STARTTLS'), 'outside the list');
  Assert.IsFalse(IsValidTLSMode(''), 'empty');
  Assert.IsTrue(IsRequiredTLSMode('Require'), 'Require means Required');
  Assert.IsFalse(IsRequiredTLSMode('Explicit'), 'Explicit is not Required');

  SetMailbox('UseTLS', 'True');
  SetMailbox('TLSMode', 'Requierd');
  ExpectReceiveError(
    procedure begin TKXEmailReceiver.Receive(ACCOUNT); end,
    'Mailbox Test: unknown TLSMode "Requierd" (Implicit, Explicit or Required).');
  Assert.AreEqual(0, GServer.CommandCount('LOGIN'), 'never connected');
end;

procedure TKXEmailReceiveTests.Receive_UndeclaredMailbox_Raises;
begin
  ExpectReceiveError(
    procedure begin TKXEmailReceiver.Receive('Nobody'); end,
    'Mailbox Nobody is not declared in Config.yaml (Email/IMAP/Nobody).');
end;

initialization
  TDUnitX.RegisterTestFixture(TKXEmailReceiveTests);

end.
