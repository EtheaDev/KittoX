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
///  The chat history of the help chat (Kitto.Chat.History): titles and file
///  names, a chat kept from its first question, the limit with the pinned
///  chats, open, delete, rename, the folder of each user, the files on disk,
///  and the conversation of the store written and read back.
/// </summary>
unit Kitto.ChatHistoryTests;

interface

uses
  DUnitX.TestFramework;

type
  [TestFixture]
  TKXChatHistoryTests = class
  strict private
    FRoot: string;
  public
    [Setup]
    procedure Setup;
    [TearDown]
    procedure TearDown;
    [Test]
    procedure TitleOf_CutsAtAWord;
    [Test]
    procedure FileNameOf_IsNeverAPath;
    [Test]
    procedure OwnerOf_KeepsUsersApart;
    [Test]
    procedure Save_KeepsAChatFromItsFirstQuestion;
    [Test]
    procedure Save_NewChatLeavesTheOldOneAndIdsStayUnique;
    [Test]
    procedure Prune_KeepsThePinnedAndTheOpenChat;
    [Test]
    procedure Open_Delete_Rename;
    [Test]
    procedure Rename_TheOpenChatNotKeptYet;
    /// <summary>Two titles that differ in the case of an accented letter are
    /// one file on a file system that ignores case: they are one id too.</summary>
    [Test]
    procedure Ids_AccentedLettersIgnoreCaseAsFilesDo;
    [Test]
    procedure Files_DamagedIndexIsAnEmptyHistory;
    /// <summary>An index that is there and cannot be read now is never
    /// rebuilt from nothing and written back.</summary>
    [Test]
    procedure Index_UnreadableIsNeverWrittenBack;
    /// <summary>A file that is not a conversation does not become the open
    /// chat, or the next question would be written into it.</summary>
    [Test]
    procedure Open_WhatIsNotAConversationStaysClosed;
    /// <summary>A chat whose file cannot be deleted stays in the list.</summary>
    [Test]
    procedure Delete_AFileThatStaysKeepsItsEntry;
    /// <summary>Saving over a chat replaces its file in one step.</summary>
    [Test]
    procedure Files_SavingReplacesTheFile;
    [Test]
    procedure Store_ConversationJsonRoundTrip;
  end;

implementation

uses
  System.SysUtils,
  System.IOUtils,
  Kitto.Chat.Provider,
  Kitto.Chat.Runner,
  Kitto.Chat.History;

type
  // A storage in memory that can be told to fail, as a disk does now and then.
  TFlakyStorage = class(TInterfacedObject, IKXChatHistoryStorage)
  public
    Index: string;
    IndexWrites: Integer;
    FailRead, FailDelete: Boolean;
    function ReadIndex(const AOwner: string): string;
    procedure WriteIndex(const AOwner, AText: string);
    function ReadChat(const AOwner, AId: string): string;
    procedure WriteChat(const AOwner, AId, AText: string);
    procedure DeleteChat(const AOwner, AId: string);
  end;

function TFlakyStorage.ReadIndex(const AOwner: string): string;
begin
  if FailRead then
    raise Exception.Create('the file is in use');
  Result := Index;
end;

procedure TFlakyStorage.WriteIndex(const AOwner, AText: string);
begin
  Index := AText;
  Inc(IndexWrites);
end;

function TFlakyStorage.ReadChat(const AOwner, AId: string): string;
begin
  Result := '{"version":1,"messages":[{"id":"q0","role":"user","content":"x"}]}';
end;

procedure TFlakyStorage.WriteChat(const AOwner, AId, AText: string);
begin
end;

procedure TFlakyStorage.DeleteChat(const AOwner, AId: string);
begin
  if FailDelete then
    raise Exception.Create('the file is in use');
end;

function CountOf(const AChats: TArray<TKXChatInfo>): Integer; overload;
begin
  Result := Length(AChats);
end;

function CountOf(const AMessages: TArray<TKXChatMessage>): Integer; overload;
begin
  Result := Length(AMessages);
end;

function Conversation(const AQuestions: array of string): string;
var
  I: Integer;
begin
  Result := '{"version":1,"messages":[';
  for I := 0 to High(AQuestions) do
  begin
    if I > 0 then
      Result := Result + ',';
    Result := Result + Format('{"id":"q%d","role":"user","content":"%s"},' +
      '{"id":"a%d","role":"assistant","content":"ok"}', [I, AQuestions[I], I]);
  end;
  Result := Result + ']}';
end;

{ TKXChatHistoryTests }

procedure TKXChatHistoryTests.Setup;
begin
  FRoot := TPath.Combine(TPath.GetTempPath, 'kxchathistory-' + TGUID.NewGuid.ToString);
end;

procedure TKXChatHistoryTests.TearDown;
begin
  if TDirectory.Exists(FRoot) then
    TDirectory.Delete(FRoot, True);
end;

procedure TKXChatHistoryTests.TitleOf_CutsAtAWord;
var
  LTitle: string;
begin
  Assert.AreEqual('How do I add a doll?', TKXChatHistory.TitleOf('  How do I'#13#10'add a doll?  '));
  LTitle := TKXChatHistory.TitleOf('Which girls have more than three dolls and which of them ' +
    'have black hair and live in Milan');
  Assert.IsTrue(LTitle.Length <= KX_CHAT_TITLE_MAX + 1, 'cut to the limit: ' + LTitle);
  Assert.IsTrue(LTitle.EndsWith(#$2026), 'ends with an ellipsis: ' + LTitle);
  Assert.IsFalse(LTitle.Contains('  '), 'one line, blanks collapsed: ' + LTitle);
end;

procedure TKXChatHistoryTests.FileNameOf_IsNeverAPath;
begin
  Assert.AreEqual('a b c', TKXChatHistory.FileNameOf('a/b\c'));
  Assert.AreEqual('Chat', TKXChatHistory.FileNameOf('..'));
  Assert.AreEqual('etc passwd', TKXChatHistory.FileNameOf('../etc/passwd'));
  Assert.AreEqual('_CON', TKXChatHistory.FileNameOf('CON'));
  Assert.AreEqual('_nul.txt', TKXChatHistory.FileNameOf('nul.txt'));
  Assert.AreEqual('end', TKXChatHistory.FileNameOf('end. '));
  Assert.AreEqual('Chat', TKXChatHistory.FileNameOf('  ?*  '));
end;

procedure TKXChatHistoryTests.OwnerOf_KeepsUsersApart;
var
  LA, LB: string;
begin
  LA := TKXChatHistory.OwnerOf('mario/rossi', '');
  LB := TKXChatHistory.OwnerOf('mario rossi', '');
  Assert.AreNotEqual(LA, LB, 'two names that a file name makes equal stay apart');
  Assert.IsFalse(LA.Contains('/'), 'no separator from the name: ' + LA);
  Assert.IsTrue(LA.EndsWith(PathDelim + '_default'), 'the default assistant: ' + LA);
  Assert.IsTrue(TKXChatHistory.OwnerOf('mario', 'Accounting').EndsWith(PathDelim + 'Accounting'),
    'a profile has its own folder');
  Assert.AreEqual(TKXChatHistory.OwnerOf('Mario', ''), TKXChatHistory.OwnerOf('Mario', ''),
    'the same user, the same folder');
end;

procedure TKXChatHistoryTests.Save_KeepsAChatFromItsFirstQuestion;
var
  LHistory: TKXChatHistory;
  LList: TArray<TKXChatInfo>;
begin
  LHistory := TKXChatHistory.Create(TKXChatFileHistoryStorage.Create(FRoot));
  try
    Assert.IsFalse(LHistory.Save('u', '{"version":1,"messages":[]}', 10), 'no question, nothing kept');
    Assert.IsTrue(LHistory.Save('u', Conversation(['How do I add a doll?']), 10), 'first question');
    LList := LHistory.List('u');
    Assert.AreEqual(1, CountOf(LList), 'one chat');
    Assert.AreEqual('How do I add a doll?', LList[0].Title, 'titled after the question');
    Assert.IsTrue(LList[0].Current, 'and open');
    Assert.IsTrue(FileExists(TPath.Combine(FRoot, 'u' + PathDelim + LList[0].Id + '.json')),
      'its file is there');
    Assert.IsFalse(LHistory.Save('u', Conversation(['How do I add a doll?']), 10),
      'unchanged, not written again');
    Assert.IsTrue(LHistory.Save('u', Conversation(['How do I add a doll?', 'And a girl?']), 10),
      'a message more');
    Assert.AreEqual(1, CountOf(LHistory.List('u')), 'still one chat');
    Assert.IsFalse(LHistory.Save('u', '{"version":1,"messages":[]}', 10),
      'an empty store never replaces a chat');
  finally
    LHistory.Free;
  end;
end;

procedure TKXChatHistoryTests.Save_NewChatLeavesTheOldOneAndIdsStayUnique;
var
  LHistory: TKXChatHistory;
  LList: TArray<TKXChatInfo>;
begin
  LHistory := TKXChatHistory.Create(TKXChatFileHistoryStorage.Create(FRoot));
  try
    LHistory.Save('u', Conversation(['Same question']), 10);
    LHistory.StartNew('u');
    Assert.AreEqual('', LHistory.CurrentId('u'), 'no chat open after a new one');
    LHistory.Save('u', Conversation(['Same question']), 10);
    LList := LHistory.List('u');
    Assert.AreEqual(2, CountOf(LList), 'the old chat stays');
    Assert.AreNotEqual(LList[0].Id, LList[1].Id, 'two ids');
    Assert.IsTrue((LList[0].Id = 'Same question (2)') or (LList[1].Id = 'Same question (2)'),
      'the second is numbered');
  finally
    LHistory.Free;
  end;
end;

procedure TKXChatHistoryTests.Prune_KeepsThePinnedAndTheOpenChat;
var
  LHistory: TKXChatHistory;
  LList: TArray<TKXChatInfo>;
  LInfo: TKXChatInfo;
  I: Integer;
  LPinnedThere: Boolean;
begin
  LHistory := TKXChatHistory.Create(TKXChatFileHistoryStorage.Create(FRoot));
  try
    LHistory.Save('u', Conversation(['First']), 2);
    Assert.IsTrue(LHistory.Pin('u', 'First', True), 'pinned');
    for I := 1 to 4 do
    begin
      LHistory.StartNew('u');
      Sleep(5);
      LHistory.Save('u', Conversation(['Chat ' + IntToStr(I)]), 2);
    end;
    LList := LHistory.List('u');
    Assert.AreEqual(3, CountOf(LList), 'two kept besides the pinned one');
    LPinnedThere := False;
    for LInfo in LList do
      if LInfo.Id = 'First' then
        LPinnedThere := LInfo.Pinned;
    Assert.IsTrue(LPinnedThere, 'the pinned chat is never pruned');
    Assert.IsTrue(LList[0].Current and (LList[0].Id = 'Chat 4'), 'the open one is the newest');
    Assert.IsFalse(FileExists(TPath.Combine(FRoot, 'u' + PathDelim + 'Chat 1.json')),
      'the file of a pruned chat goes');
  finally
    LHistory.Free;
  end;
end;

procedure TKXChatHistoryTests.Open_Delete_Rename;
var
  LHistory: TKXChatHistory;
  LJson, LNewId: string;
  LCurrent: Boolean;
  LInfo: TKXChatInfo;
begin
  LHistory := TKXChatHistory.Create(TKXChatFileHistoryStorage.Create(FRoot));
  try
    LHistory.Save('u', Conversation(['One']), 10);
    LHistory.StartNew('u');
    LHistory.Save('u', Conversation(['Two']), 10);
    Assert.IsTrue(LHistory.Open('u', 'One', LJson), 'opened');
    Assert.Contains(LJson, '"One"', 'its conversation');
    Assert.AreEqual('One', LHistory.CurrentId('u'), 'and now the open one');
    Assert.IsFalse(LHistory.Open('u', '..\..\x', LJson), 'an id not in the index is never read');
    Assert.IsTrue(LHistory.Rename('u', 'Two', 'Second chat', '', LNewId), 'renamed');
    Assert.AreEqual('Second chat', LNewId, 'the id follows the title');
    Assert.IsTrue(FileExists(TPath.Combine(FRoot, 'u' + PathDelim + 'Second chat.json')), 'new file');
    Assert.IsFalse(FileExists(TPath.Combine(FRoot, 'u' + PathDelim + 'Two.json')), 'old file gone');
    Assert.IsTrue(LHistory.Rename('u', 'Second chat', 'second CHAT', '', LNewId), 'case only');
    Assert.IsTrue(LHistory.Find('u', LNewId, LInfo) and (LInfo.Title = 'second CHAT'), 'title changed');
    Assert.IsTrue(LHistory.ReadChat('u', LNewId) <> '', 'the file survived a change of case');
    Assert.IsFalse(LHistory.Rename('u', LNewId, '   ', '', LNewId), 'an empty title is refused');
    Assert.IsTrue(LHistory.Delete('u', 'One', LCurrent), 'deleted');
    Assert.IsTrue(LCurrent, 'it was the open one');
    Assert.AreEqual('', LHistory.CurrentId('u'), 'no chat open');
    Assert.AreEqual(1, CountOf(LHistory.List('u')), 'one left');
  finally
    LHistory.Free;
  end;
end;

procedure TKXChatHistoryTests.Ids_AccentedLettersIgnoreCaseAsFilesDo;
var
  LHistory: TKXChatHistory;
  LNewId, LJson: string;
  LChats: TArray<TKXChatInfo>;
begin
  LHistory := TKXChatHistory.Create(TKXChatFileHistoryStorage.Create(FRoot));
  try
    LHistory.Save('u', Conversation(['è una prova']), 10);
    Assert.IsTrue(LHistory.Rename('u', '', 'È una prova', '', LNewId), 'renamed');
    Assert.IsTrue(LHistory.ReadChat('u', LNewId) <> '', 'the file survived the change of case');
    Assert.IsTrue(LHistory.Open('u', LNewId, LJson), 'and the chat still opens');

    // A second chat whose title differs in that letter only: its own file.
    LHistory.StartNew('u');
    LHistory.Save('u', Conversation(['è una prova']), 10);
    LChats := LHistory.List('u');
    Assert.AreEqual(2, CountOf(LChats), 'two chats');
    Assert.AreNotEqual(AnsiUpperCase(LChats[0].Id), AnsiUpperCase(LChats[1].Id), 'two files');
    Assert.Contains(LHistory.ReadChat('u', LNewId), '"q0"', 'the first one was not overwritten');
  finally
    LHistory.Free;
  end;
end;

procedure TKXChatHistoryTests.Rename_TheOpenChatNotKeptYet;
var
  LHistory: TKXChatHistory;
  LNewId: string;
begin
  LHistory := TKXChatHistory.Create(TKXChatFileHistoryStorage.Create(FRoot));
  try
    Assert.IsTrue(LHistory.Rename('u', '', 'Planning', '', LNewId), 'named before any question');
    Assert.AreEqual('Planning', LHistory.CurrentId('u'), 'kept and open');
    LHistory.Save('u', Conversation(['A question']), 10);
    Assert.AreEqual(1, CountOf(LHistory.List('u')), 'the question went into the named chat');
    Assert.AreEqual('Planning', LHistory.List('u')[0].Title, 'with its name');
  finally
    LHistory.Free;
  end;
end;

procedure TKXChatHistoryTests.Files_DamagedIndexIsAnEmptyHistory;
var
  LHistory: TKXChatHistory;
begin
  TDirectory.CreateDirectory(TPath.Combine(FRoot, 'u'));
  TFile.WriteAllText(TPath.Combine(FRoot, 'u' + PathDelim + 'index.json'), '{ not json');
  LHistory := TKXChatHistory.Create(TKXChatFileHistoryStorage.Create(FRoot));
  try
    Assert.AreEqual(0, CountOf(LHistory.List('u')), 'a damaged index is an empty history');
    Assert.IsTrue(LHistory.Save('u', Conversation(['Fresh start']), 10), 'and a new chat is kept');
  finally
    LHistory.Free;
  end;
end;

procedure TKXChatHistoryTests.Index_UnreadableIsNeverWrittenBack;
var
  LStorage: TFlakyStorage;
  LHistory: TKXChatHistory;
  LWrites: Integer;
  LRaised: Boolean;
begin
  LStorage := TFlakyStorage.Create;
  LHistory := TKXChatHistory.Create(LStorage);
  try
    Assert.IsTrue(LHistory.Save('u', Conversation(['First']), 10));
    LHistory.StartNew('u');
    Assert.IsTrue(LHistory.Save('u', Conversation(['Second']), 10));
    LWrites := LStorage.IndexWrites;

    LStorage.FailRead := True;
    Assert.AreEqual(0, CountOf(LHistory.List('u')), 'whoever only looks sees an empty list');
    LRaised := False;
    try
      LHistory.StartNew('u');
      LHistory.Save('u', Conversation(['Third']), 10);
    except
      LRaised := True;
    end;
    Assert.IsTrue(LRaised, 'a change is refused');
    Assert.AreEqual(LWrites, LStorage.IndexWrites, 'and nothing was written');

    LStorage.FailRead := False;
    Assert.AreEqual(2, CountOf(LHistory.List('u')), 'the two chats are still listed');
  finally
    LHistory.Free;
  end;
end;

procedure TKXChatHistoryTests.Open_WhatIsNotAConversationStaysClosed;
var
  LHistory: TKXChatHistory;
  LFirst, LSecond, LJson: string;
begin
  LHistory := TKXChatHistory.Create(TKXChatFileHistoryStorage.Create(FRoot));
  try
    LHistory.Save('u', Conversation(['First']), 10);
    LFirst := LHistory.CurrentId('u');
    LHistory.StartNew('u');
    LHistory.Save('u', Conversation(['Second']), 10);
    LSecond := LHistory.CurrentId('u');
    TFile.WriteAllText(TPath.Combine(FRoot, 'u' + PathDelim + LFirst + '.json'), 'not a conversation');

    Assert.IsFalse(LHistory.Open('u', LFirst, LJson), 'not opened');
    Assert.AreEqual('', LJson);
    Assert.AreEqual(LSecond, LHistory.CurrentId('u'), 'the open chat is still the one of before');
  finally
    LHistory.Free;
  end;
end;

procedure TKXChatHistoryTests.Delete_AFileThatStaysKeepsItsEntry;
var
  LStorage: TFlakyStorage;
  LHistory: TKXChatHistory;
  LCurrent, LRaised: Boolean;
  LId: string;
begin
  LStorage := TFlakyStorage.Create;
  LHistory := TKXChatHistory.Create(LStorage);
  try
    LHistory.Save('u', Conversation(['First']), 10);
    LId := LHistory.CurrentId('u');
    LStorage.FailDelete := True;
    LRaised := False;
    try
      LHistory.Delete('u', LId, LCurrent);
    except
      LRaised := True;
    end;
    Assert.IsTrue(LRaised, 'the failure is told');
    Assert.AreEqual(1, CountOf(LHistory.List('u')), 'and the chat is still listed');

    // The limit of chats meets the same failure: the oldest stays, listed.
    LHistory.StartNew('u');
    Assert.IsTrue(LHistory.Save('u', Conversation(['Second']), 1), 'the new chat is kept all the same');
    Assert.AreEqual(2, CountOf(LHistory.List('u')), 'none is listed without its file, none lost from the list');
  finally
    LHistory.Free;
  end;
end;

procedure TKXChatHistoryTests.Files_SavingReplacesTheFile;
var
  LHistory: TKXChatHistory;
  LFile: string;
begin
  LHistory := TKXChatHistory.Create(TKXChatFileHistoryStorage.Create(FRoot));
  try
    LHistory.Save('u', Conversation(['First']), 10);
    LFile := TPath.Combine(FRoot, 'u' + PathDelim + LHistory.CurrentId('u') + '.json');
    Assert.IsTrue(LHistory.Save('u', Conversation(['First', 'Second']), 10), 'saved over itself');
    Assert.Contains(TFile.ReadAllText(LFile, TEncoding.UTF8), '"q1"', 'the new content is in place');
    Assert.IsFalse(TFile.Exists(LFile + '.tmp'), 'and nothing is left aside');
    Assert.IsFalse(TFile.Exists(TPath.Combine(FRoot, 'u' + PathDelim + 'index.json.tmp')));
  finally
    LHistory.Free;
  end;
end;

procedure TKXChatHistoryTests.Store_ConversationJsonRoundTrip;
var
  LStore: TKXChatStore;
  LJson: string;
  LId: string;
  LMessages: TArray<TKXChatMessage>;
begin
  LStore := TKXChatStore.Create;
  try
    LStore.AddUserMessage('k', 'Hello "there"');
    LId := LStore.AddPendingAssistant('k');
    LJson := LStore.ConversationJSON('k');
    Assert.DoesNotContain(LJson, LId, 'a reply still pending is not saved');
    LStore.CompleteAssistant('k', LId, 'Hi!');
    LJson := LStore.ConversationJSON('k');
    Assert.Contains(LJson, LId, 'a finished reply is');
    Assert.IsTrue(LStore.LoadConversation('other', LJson), 'read back');
    LMessages := LStore.GetMessages('other');
    Assert.AreEqual(2, CountOf(LMessages), 'both messages');
    Assert.AreEqual('Hello "there"', LMessages[0].Content, 'question');
    Assert.IsTrue(LMessages[0].Role = crUser, 'role of the question');
    Assert.AreEqual('Hi!', LMessages[1].Content, 'answer');
    Assert.IsFalse(LStore.LoadConversation('other', 'nonsense'), 'not a conversation');
    Assert.AreEqual(2, CountOf(LStore.GetMessages('other')), 'left as it was');
  finally
    LStore.Free;
  end;
end;

initialization
  TDUnitX.RegisterTestFixture(TKXChatHistoryTests);

end.
