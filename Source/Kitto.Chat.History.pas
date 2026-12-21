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
///  The chat history of the help chat: the conversations a user had with an
///  assistant, each kept apart under a title, as HelpChat VCL/FMX keeps them
///  (same model, same JSON).
///
///  A conversation (a user, for one assistant) has one chat open at a time -
///  the one in <see cref="TKXChatStore" /> - and any number of chats kept.
///  The open one is saved as it changes; a new chat leaves it in the history,
///  opening another brings that one back into the store. The title is the
///  first question, cut to one short line, until the user renames it; the id
///  of a chat is that title made into a file name, unique among the chats of
///  the conversation.
///
///  Off unless the application turns it on with <c>HelpChat/History/Path</c>:
///  without it the conversation stays in memory as it always did, and no file
///  holding what the users wrote is ever written. Never for a user who is not
///  authenticated - nobody could come back to it.
///
///  <see cref="IKXChatHistoryStorage" /> is where the texts go: files today
///  (<see cref="TKXChatFileHistoryStorage" />), a database later.
/// </summary>
unit Kitto.Chat.History;

{$I Kitto.Defines.inc}

interface

uses
  System.SysUtils,
  System.SyncObjs,
  System.Generics.Collections;

const
  /// <summary>The longest title made from a question; a longer one is cut at
  /// a word and ends with an ellipsis.</summary>
  KX_CHAT_TITLE_MAX = 60;
  /// <summary>The longest id (file name without extension) of a chat.</summary>
  KX_CHAT_ID_MAX = 60;
  /// <summary>The name of the index among the files of the chats: no chat may
  /// take it as its id.</summary>
  KX_CHAT_INDEX_NAME = 'index';
  /// <summary>Chats kept besides the pinned ones when the application does not
  /// say (<c>History/MaxStoredChats</c>); 0 = no history, -1 = all.</summary>
  KX_CHAT_DEF_MAX_CHATS = 10;
  KX_CHAT_INDEX_VERSION = 1;

type
  /// <summary>A chat of the history as the index describes it.</summary>
  TKXChatInfo = record
    /// <summary>Its name among the chats of its conversation: the title made
    /// into a file name, unique, without extension.</summary>
    Id: string;
    Title: string;
    Created: TDateTime;
    /// <summary>When it last changed: the order of the list.</summary>
    Updated: TDateTime;
    /// <summary>Kept whatever MaxStoredChats says, and not counted.</summary>
    Pinned: Boolean;
    /// <summary>The chat open in the panel.</summary>
    Current: Boolean;
    /// <summary>Messages it had when it was last saved.</summary>
    Messages: Integer;
    /// <summary>The id of its last message when it was last saved: with
    /// Messages, what tells whether it changed since.</summary>
    LastMessageId: string;
  end;

  /// <summary>Where the history keeps its texts: the index of the chats of a
  /// conversation, and each chat. AOwner names the conversation (a relative
  /// folder made by <see cref="TKXChatHistory.OwnerOf" />). Called from
  /// several threads, always under the lock of the history; may raise.</summary>
  IKXChatHistoryStorage = interface
    ['{6D3E8C51-2F4B-4A7E-9C1D-8B0A5E7F3C24}']
    /// <summary>The index of AOwner, '' when there is none.</summary>
    function ReadIndex(const AOwner: string): string;
    procedure WriteIndex(const AOwner, AText: string);
    /// <summary>The chat AId of AOwner, '' when there is none.</summary>
    function ReadChat(const AOwner, AId: string): string;
    procedure WriteChat(const AOwner, AId, AText: string);
    /// <summary>Forgets the chat; nothing kept is not an error.</summary>
    procedure DeleteChat(const AOwner, AId: string);
  end;

  /// <summary>One UTF-8 JSON file per text under a root folder:
  /// <c>&lt;root&gt;\&lt;owner&gt;\index.json</c> and
  /// <c>&lt;root&gt;\&lt;owner&gt;\&lt;id&gt;.json</c>. A name that would end
  /// outside the root is refused.</summary>
  TKXChatFileHistoryStorage = class(TInterfacedObject, IKXChatHistoryStorage)
  strict private
    FRoot: string;
    function FileOf(const AOwner, AName: string): string;
    function ReadText(const AFileName: string): string;
    procedure WriteText(const AFileName, AText: string);
  public
    constructor Create(const ARoot: string);
    function ReadIndex(const AOwner: string): string;
    procedure WriteIndex(const AOwner, AText: string);
    function ReadChat(const AOwner, AId: string): string;
    procedure WriteChat(const AOwner, AId, AText: string);
    procedure DeleteChat(const AOwner, AId: string);
    property Root: string read FRoot;
  end;

  /// <summary>The chats of the conversations of one storage: see the unit.
  /// Knows nothing about the store: it is given the JSON of a conversation
  /// and hands it back. Thread-safe, under one lock.</summary>
  TKXChatHistory = class
  strict private
    type
      TIndex = record
        Current: string;
        Chats: TArray<TKXChatInfo>;
        // The index is there and could not be read: what is here is not what
        // the folder holds, and must never be written back.
        Unreadable: Boolean;
      end;
    var
      FStorage: IKXChatHistoryStorage;
      FLock: TCriticalSection;
    function ReadIndex(const AOwner: string): TIndex;
    /// <summary>The index, for whoever is about to change it and write it
    /// back: raises when it is there and cannot be read, because writing what
    /// was built on an empty one would orphan every chat it named.</summary>
    function LoadForChange(const AOwner: string): TIndex;
    procedure WriteIndex(const AOwner: string; const AIndex: TIndex);
    function IndexOf(const AIndex: TIndex; const AId: string): Integer;
    function UniqueId(const AIndex: TIndex; const AId, AExcept: string): string;
    procedure Prune(const AOwner: string; var AIndex: TIndex; const AMaxChats: Integer);
    procedure DeleteEntry(var AIndex: TIndex; const APos: Integer);
    function AddChat(const AOwner: string; var AIndex: TIndex;
      const ATitle, AJson: string; const AMessages: Integer; const ALastId: string): Integer;
  public
    constructor Create(const AStorage: IKXChatHistoryStorage);
    destructor Destroy; override;

    /// <summary>The chats of AOwner, the most recently updated first, the
    /// open one marked.</summary>
    function List(const AOwner: string): TArray<TKXChatInfo>;
    /// <summary>The id of the open chat; '' for a new one, not saved yet.</summary>
    function CurrentId(const AOwner: string): string;
    /// <summary>The chat AId of AOwner, if the index has it.</summary>
    function Find(const AOwner, AId: string; out AInfo: TKXChatInfo): Boolean;
    /// <summary>The JSON of the chat AId, '' when nothing is kept. Only an id
    /// of the index is read: never a file named by whoever asks.</summary>
    function ReadChat(const AOwner, AId: string): string;
    /// <summary>Keeps AJson as the open chat. A new chat enters the index with
    /// its first question as title, and the oldest beyond AMaxChats go; a new
    /// chat without a question is not kept. Nothing is written when the chat
    /// has not changed since it was last saved. True when something was
    /// written.</summary>
    function Save(const AOwner, AJson: string; const AMaxChats: Integer): Boolean;
    /// <summary>The next message starts a new chat; the open one stays in the
    /// history as it was last saved.</summary>
    procedure StartNew(const AOwner: string);
    /// <summary>Makes AId the open chat and returns its JSON. False, and
    /// nothing changed, for a chat that is not kept.</summary>
    function Open(const AOwner, AId: string; out AJson: string): Boolean;
    /// <summary>Forgets the chat AId and its file; ACurrent tells whether it
    /// was the open one.</summary>
    function Delete(const AOwner, AId: string; out ACurrent: Boolean): Boolean;
    /// <summary>Pins or unpins the chat AId. A chat that is no longer pinned
    /// counts again against MaxStoredChats from the next chat that is born,
    /// not at once: unpinning a chat must not be what deletes it.</summary>
    function Pin(const AOwner, AId: string; const APinned: Boolean): Boolean;
    /// <summary>Gives the chat AId ('' = the open one) the title ATitle, and
    /// the id made from it. The open chat not kept yet is kept now, with
    /// AJson, so a chat may be named before its first question. False for an
    /// empty title or a chat that is not there.</summary>
    function Rename(const AOwner, AId, ATitle, AJson: string; out ANewId: string): Boolean;

    /// <summary>The title a question gives a chat: one line, cut at a word to
    /// <c>KX_CHAT_TITLE_MAX</c>.</summary>
    class function TitleOf(const AQuestion: string): string; static;
    /// <summary>ATitle as a file name without extension: what a file system
    /// refuses replaced by blanks, no dot or blank at the end, a device name of
    /// Windows prefixed, never empty, never a path.</summary>
    class function FileNameOf(const ATitle: string): string; static;
    /// <summary>The folder of the chats of AUser with the assistant AProfile,
    /// relative to the root: the user's name made a file name and followed by
    /// a short hash of it - two names that differ only in what a file name
    /// drops never share a folder - then the profile (<c>_default</c> for the
    /// assistant of the root).</summary>
    class function OwnerOf(const AUser, AProfile: string): string; static;
    /// <summary>How many messages AJson has, the id of the last one and the
    /// first question. False when it is not a conversation.</summary>
    class function ConversationFacts(const AJson: string; out ACount: Integer;
      out ALastId, AFirstQuestion: string): Boolean; static;
  end;

  /// <summary>
  ///  The chat history as the help chat uses it: settings, the conversations
  ///  of the store, the users. Saves the open chat whenever the store says a
  ///  conversation changed, brings it back the first time a conversation is
  ///  used after a restart, and does what the panel asks (new, open, delete,
  ///  pin, rename). A failure of the storage is logged and never reaches the
  ///  user: a conversation that cannot be saved must not cost the reply.
  /// </summary>
  TKXChatHistoryService = class
  strict private
    FLock: TCriticalSection;
    // Held while the store and the index are changed together (a chat opened,
    // started, deleted, brought back) and while the open chat is saved: a
    // save always finds the conversation of the store and the chat the index
    // calls open to be the same one.
    FSwitchLock: TCriticalSection;
    FHistory: TKXChatHistory;
    // The histories of folders no longer configured: kept until the end,
    // because a request may still be using the one it was handed.
    FRetired: TObjectList<TKXChatHistory>;
    FRoot: string;
    FLoaded: TDictionary<string, Boolean>;
    function History: TKXChatHistory;
    procedure StoreChanged(const AKey: string);
    procedure Failed(const AWhat: string; const AError: Exception);
  public
    constructor Create;
    destructor Destroy; override;

    /// <summary>The folder of the history, macros expanded; '' = no history.</summary>
    class function RootPath: string; static;
    /// <summary>History/MaxStoredChats of AProfile (default 10).</summary>
    class function MaxChats(const AProfile: string): Integer; static;
    /// <summary>History/ShowTitle of AProfile in lowercase: top (default),
    /// bottom or hide.</summary>
    class function ShowTitle(const AProfile: string): string; static;

    /// <summary>True when AUser has a history with AProfile: the application
    /// turned it on, MaxStoredChats is not 0, the user is known.</summary>
    function Available(const AUser, AProfile: string): Boolean;
    /// <summary>The first time the conversation is used since the start, the
    /// chat that was open comes back into the store (if the store has nothing
    /// of its own).</summary>
    procedure EnsureLoaded(const AUser, AProfile: string);
    /// <summary>Drops from the memory of the store the conversations idle
    /// since ABefore (<see cref="TKXChatStore.DropIdle" />) and forgets that
    /// they were loaded, in one step: at their next use they are read again
    /// from the history. Returns their keys.</summary>
    function DropIdle(const ABefore: TDateTime): TArray<string>;
    /// <summary>Saves the open chat now.</summary>
    procedure SaveOpen(const AUser, AProfile: string);
    /// <summary>The open chat stays in the history, the store is emptied.</summary>
    procedure NewChat(const AUser, AProfile: string);
    /// <summary>Brings the chat AId back into the store, the open one saved.</summary>
    function OpenChat(const AUser, AProfile, AId: string): Boolean;
    /// <summary>Deletes the chat AId; ACleared when it was the open one, and
    /// the store is now empty.</summary>
    function DeleteChat(const AUser, AProfile, AId: string; out ACleared: Boolean): Boolean;
    function PinChat(const AUser, AProfile, AId: string; const APinned: Boolean): Boolean;
    /// <summary>Renames the chat AId ('' = the open one).</summary>
    function RenameChat(const AUser, AProfile, AId, ATitle: string): Boolean;
    /// <summary>The list for the panel, as JSON: <c>title</c> of the open chat
    /// ('' for a new one), <c>current</c>, <c>showTitle</c>, <c>items</c> with
    /// <c>id</c>, <c>title</c>, <c>updated</c> (ISO 8601), <c>pinned</c>,
    /// <c>current</c>, the most recent first.</summary>
    function ListJSON(const AUser, AProfile: string): string;

    class function Instance: TKXChatHistoryService; static;
  end;

implementation

uses
  {$IFDEF MSWINDOWS}
  Winapi.Windows,
  {$ENDIF}
  System.Classes,
  System.IOUtils,
  System.JSON,
  System.DateUtils,
  System.Hash,
  System.Generics.Defaults,
  EF.Logger,
  Kitto.Config,
  Kitto.Chat.Provider,
  Kitto.Chat.Runner;

const
  INVALID_FILE_CHARS = ['\', '/', ':', '*', '?', '"', '<', '>', '|'];
  DEVICE_NAMES: array[0..21] of string = ('CON', 'PRN', 'AUX', 'NUL',
    'COM1', 'COM2', 'COM3', 'COM4', 'COM5', 'COM6', 'COM7', 'COM8', 'COM9',
    'LPT1', 'LPT2', 'LPT3', 'LPT4', 'LPT5', 'LPT6', 'LPT7', 'LPT8', 'LPT9');
  DEFAULT_PROFILE_FOLDER = '_default';

var
  FServiceInstance: TKXChatHistoryService;
  FServiceLock: TCriticalSection;

// True when two chat ids are one chat. An id is also the name of the chat's
// file, and a file system that ignores case ignores it for every letter:
// "è.json" and "È.json" are one file. SameText only knows the letters of
// ASCII, and took those two for two chats - one of which then lost its file.
function SameChatId(const AId1, AId2: string): Boolean;
begin
  Result := AnsiUpperCase(AId1) = AnsiUpperCase(AId2);
end;

function CollapseBlanks(const AText: string): string;
var
  LChar: Char;
  LBlank: Boolean;
  LBuilder: TStringBuilder;
begin
  LBuilder := TStringBuilder.Create;
  try
    LBlank := False;
    for LChar in AText do
      if (LChar = ' ') or (LChar = #9) or (LChar = #13) or (LChar = #10) or (LChar = #160) then
        LBlank := True
      else
      begin
        if LBlank and (LBuilder.Length > 0) then
          LBuilder.Append(' ');
        LBlank := False;
        LBuilder.Append(LChar);
      end;
    Result := LBuilder.ToString;
  finally
    LBuilder.Free;
  end;
end;

function DateText(const ADate: TDateTime): string;
begin
  if ADate = 0 then
    Result := ''
  else
    Result := DateToISO8601(ADate, False);
end;

function TextDate(const AText: string): TDateTime;
begin
  if not TryISO8601ToDate(AText, Result, False) then
    Result := 0;
end;

{ TKXChatFileHistoryStorage }

constructor TKXChatFileHistoryStorage.Create(const ARoot: string);
begin
  Assert(ARoot <> '', 'TKXChatFileHistoryStorage: the root folder is empty');
  inherited Create;
  FRoot := IncludeTrailingPathDelimiter(ExpandFileName(ARoot));
end;

function TKXChatFileHistoryStorage.FileOf(const AOwner, AName: string): string;
begin
  Result := ExpandFileName(FRoot + AOwner + PathDelim + AName + '.json');
  // The names come from FileNameOf and OwnerOf, which never make a path; this
  // is the last line, should a caller ever pass something else.
  if not SameText(Copy(Result, 1, Length(FRoot)), FRoot) then
    raise Exception.CreateFmt('Help Chat: a chat file outside the history folder: %s', [AName]);
end;

function TKXChatFileHistoryStorage.ReadText(const AFileName: string): string;
var
  LAttempt: Integer;
begin
  Result := '';
  if not FileExists(AFileName) then
    Exit;
  // A file held for a moment by something else (an antivirus, a backup) is
  // read at the next try; the error goes to the caller only if it lasts.
  for LAttempt := 1 to 3 do
    try
      Result := TFile.ReadAllText(AFileName, TEncoding.UTF8);
      Exit;
    except
      if LAttempt = 3 then
        raise;
      Sleep(60);
    end;
end;

procedure TKXChatFileHistoryStorage.WriteText(const AFileName, AText: string);
var
  LTemp: string;
begin
  ForceDirectories(ExtractFilePath(AFileName));
  // Written aside and then put in place: a failure halfway never leaves a
  // chat cut in two.
  LTemp := AFileName + '.tmp';
  // Plain UTF-8, without the mark Delphi puts first: JSON readers refuse it.
  TFile.WriteAllBytes(LTemp, TEncoding.UTF8.GetBytes(AText));
  // One step: deleting the old file and then moving the new one in leaves, if
  // the process stops in between, no file at all - and an index gone is every
  // chat of the user gone from the list.
  {$IFDEF MSWINDOWS}
  if not MoveFileEx(PChar(LTemp), PChar(AFileName), MOVEFILE_REPLACE_EXISTING) then
    RaiseLastOSError;
  {$ELSE}
  // rename() replaces the destination, atomically.
  if not RenameFile(LTemp, AFileName) then
    RaiseLastOSError;
  {$ENDIF}
end;

function TKXChatFileHistoryStorage.ReadIndex(const AOwner: string): string;
begin
  Result := ReadText(FileOf(AOwner, KX_CHAT_INDEX_NAME));
end;

procedure TKXChatFileHistoryStorage.WriteIndex(const AOwner, AText: string);
begin
  WriteText(FileOf(AOwner, KX_CHAT_INDEX_NAME), AText);
end;

function TKXChatFileHistoryStorage.ReadChat(const AOwner, AId: string): string;
begin
  Result := ReadText(FileOf(AOwner, AId));
end;

procedure TKXChatFileHistoryStorage.WriteChat(const AOwner, AId, AText: string);
begin
  WriteText(FileOf(AOwner, AId), AText);
end;

procedure TKXChatFileHistoryStorage.DeleteChat(const AOwner, AId: string);
var
  LFile: string;
begin
  LFile := FileOf(AOwner, AId);
  // Said, not swallowed: the caller keeps the chat in the index, instead of
  // telling the user that a file still on disk was deleted.
  if FileExists(LFile) and not System.SysUtils.DeleteFile(LFile) then
    raise Exception.CreateFmt('Help Chat: the chat file "%s" could not be deleted', [AId]);
end;

{ TKXChatHistory }

constructor TKXChatHistory.Create(const AStorage: IKXChatHistoryStorage);
begin
  Assert(Assigned(AStorage), 'TKXChatHistory: no storage');
  inherited Create;
  FStorage := AStorage;
  FLock := TCriticalSection.Create;
end;

destructor TKXChatHistory.Destroy;
begin
  FLock.Free;
  inherited;
end;

class function TKXChatHistory.TitleOf(const AQuestion: string): string;
var
  LCut: Integer;
begin
  Result := CollapseBlanks(AQuestion);
  if Result.Length <= KX_CHAT_TITLE_MAX then
    Exit;
  // At the last blank that leaves at least half of it, else where it falls.
  LCut := Result.Substring(0, KX_CHAT_TITLE_MAX).LastIndexOf(' ');
  if LCut < KX_CHAT_TITLE_MAX div 2 then
    LCut := KX_CHAT_TITLE_MAX;
  Result := TrimRight(Result.Substring(0, LCut)) + #$2026;
end;

class function TKXChatHistory.FileNameOf(const ATitle: string): string;
var
  LChar: Char;
  LName, LBase, LDevice: string;
  LDot: Integer;
begin
  LName := '';
  for LChar in ATitle do
    if (LChar < ' ') or CharInSet(LChar, INVALID_FILE_CHARS) or (LChar = #$2026) then
      LName := LName + ' '
    else
      LName := LName + LChar;
  LName := CollapseBlanks(LName);
  if LName.Length > KX_CHAT_ID_MAX then
    LName := LName.Substring(0, KX_CHAT_ID_MAX);
  // Windows drops a dot or a blank at the end of a name: two titles would
  // meet in one file. A leading dot is a hidden file, and ".." a way out.
  LName := LName.TrimRight([' ', '.']).TrimLeft([' ', '.']);
  if LName = '' then
    LName := 'Chat';
  LBase := LName;
  LDot := LBase.IndexOf('.');
  if LDot >= 0 then
    LBase := LBase.Substring(0, LDot);
  for LDevice in DEVICE_NAMES do
    if SameText(LBase.Trim, LDevice) then
    begin
      LName := '_' + LName;
      Break;
    end;
  Result := LName;
end;

class function TKXChatHistory.OwnerOf(const AUser, AProfile: string): string;
var
  LProfile: string;
begin
  Assert(AUser <> '', 'TKXChatHistory.OwnerOf: no user');
  if AProfile = '' then
    LProfile := DEFAULT_PROFILE_FOLDER
  else
    LProfile := FileNameOf(AProfile);
  Result := FileNameOf(AUser) + '-' +
    Copy(THashSHA1.GetHashString(AnsiLowerCase(AUser)), 1, 8) + PathDelim + LProfile;
end;

class function TKXChatHistory.ConversationFacts(const AJson: string;
  out ACount: Integer; out ALastId, AFirstQuestion: string): Boolean;
var
  LValue, LItem: TJSONValue;
  LObject: TJSONObject;
begin
  ACount := 0;
  ALastId := '';
  AFirstQuestion := '';
  Result := False;
  if Trim(AJson) = '' then
    Exit;
  try
    LValue := TJSONObject.ParseJSONValue(AJson);
  except
    LValue := nil;
  end;
  try
    if not (LValue is TJSONObject) or not (TJSONObject(LValue).GetValue('messages') is TJSONArray) then
      Exit;
    for LItem in TJSONArray(TJSONObject(LValue).GetValue('messages')) do
    begin
      if not (LItem is TJSONObject) then
        Continue;
      LObject := TJSONObject(LItem);
      Inc(ACount);
      ALastId := LObject.GetValue<string>('id', '');
      if (AFirstQuestion = '') and SameText(LObject.GetValue<string>('role', ''), 'user') then
        AFirstQuestion := LObject.GetValue<string>('content', '');
    end;
    Result := True;
  finally
    LValue.Free;
  end;
end;

function TKXChatHistory.ReadIndex(const AOwner: string): TIndex;
var
  LText: string;
  LValue, LItem: TJSONValue;
  LObject: TJSONObject;
  LInfo: TKXChatInfo;
begin
  Result := Default(TIndex);
  try
    LText := FStorage.ReadIndex(AOwner);
  except
    // An index that cannot be read shows as an empty history, never as an
    // error - to whoever only looks. LoadForChange refuses it.
    LText := '';
    Result.Unreadable := True;
  end;
  if LText = '' then
    Exit;
  try
    LValue := TJSONObject.ParseJSONValue(LText);
  except
    LValue := nil;
  end;
  try
    if not (LValue is TJSONObject) then
      Exit;
    Result.Current := TJSONObject(LValue).GetValue<string>('current', '');
    if TJSONObject(LValue).GetValue('chats') is TJSONArray then
      for LItem in TJSONArray(TJSONObject(LValue).GetValue('chats')) do
      begin
        if not (LItem is TJSONObject) then
          Continue;
        LObject := TJSONObject(LItem);
        LInfo := Default(TKXChatInfo);
        LInfo.Id := FileNameOf(LObject.GetValue<string>('id', ''));
        if LObject.GetValue<string>('id', '') = '' then
          Continue;
        LInfo.Title := LObject.GetValue<string>('title', LInfo.Id);
        LInfo.Created := TextDate(LObject.GetValue<string>('created', ''));
        LInfo.Updated := TextDate(LObject.GetValue<string>('updated', ''));
        LInfo.Pinned := LObject.GetValue<Boolean>('pinned', False);
        LInfo.Messages := LObject.GetValue<Integer>('messages', 0);
        LInfo.LastMessageId := LObject.GetValue<string>('last', '');
        Result.Chats := Result.Chats + [LInfo];
      end;
    if (Result.Current <> '') and (IndexOf(Result, Result.Current) < 0) then
      Result.Current := '';
  finally
    LValue.Free;
  end;
end;

function TKXChatHistory.LoadForChange(const AOwner: string): TIndex;
begin
  Result := ReadIndex(AOwner);
  if Result.Unreadable then
    raise Exception.Create('Help Chat: the index of the chat history cannot be read now; nothing was changed');
end;

procedure TKXChatHistory.WriteIndex(const AOwner: string; const AIndex: TIndex);
var
  LRoot, LObject: TJSONObject;
  LChats: TJSONArray;
  LInfo: TKXChatInfo;
begin
  LRoot := TJSONObject.Create;
  try
    LRoot.AddPair('version', TJSONNumber.Create(KX_CHAT_INDEX_VERSION));
    LRoot.AddPair('current', AIndex.Current);
    LChats := TJSONArray.Create;
    LRoot.AddPair('chats', LChats);
    for LInfo in AIndex.Chats do
    begin
      LObject := TJSONObject.Create;
      LObject.AddPair('id', LInfo.Id);
      LObject.AddPair('title', LInfo.Title);
      LObject.AddPair('created', DateText(LInfo.Created));
      LObject.AddPair('updated', DateText(LInfo.Updated));
      if LInfo.Pinned then
        LObject.AddPair('pinned', TJSONBool.Create(True));
      LObject.AddPair('messages', TJSONNumber.Create(LInfo.Messages));
      LObject.AddPair('last', LInfo.LastMessageId);
      LChats.AddElement(LObject);
    end;
    FStorage.WriteIndex(AOwner, LRoot.ToJSON);
  finally
    LRoot.Free;
  end;
end;

function TKXChatHistory.IndexOf(const AIndex: TIndex; const AId: string): Integer;
var
  I: Integer;
begin
  for I := 0 to High(AIndex.Chats) do
    if SameChatId(AIndex.Chats[I].Id, AId) then
      Exit(I);
  Result := -1;
end;

function TKXChatHistory.UniqueId(const AIndex: TIndex; const AId, AExcept: string): string;

  function Taken(const AName: string): Boolean;
  var
    LPos: Integer;
  begin
    if SameChatId(AName, KX_CHAT_INDEX_NAME) then
      Exit(True);
    LPos := IndexOf(AIndex, AName);
    Result := (LPos >= 0) and not SameChatId(AIndex.Chats[LPos].Id, AExcept);
  end;

var
  N: Integer;
begin
  Result := AId;
  N := 1;
  while Taken(Result) do
  begin
    Inc(N);
    Result := Format('%s (%d)', [AId, N]);
  end;
end;

procedure TKXChatHistory.DeleteEntry(var AIndex: TIndex; const APos: Integer);
var
  I: Integer;
begin
  for I := APos to High(AIndex.Chats) - 1 do
    AIndex.Chats[I] := AIndex.Chats[I + 1];
  SetLength(AIndex.Chats, Length(AIndex.Chats) - 1);
end;

procedure TKXChatHistory.Prune(const AOwner: string; var AIndex: TIndex; const AMaxChats: Integer);
var
  LCount, LOldest, I: Integer;
begin
  if AMaxChats < 0 then
    Exit;
  repeat
    LCount := 0;
    LOldest := -1;
    for I := 0 to High(AIndex.Chats) do
      if not AIndex.Chats[I].Pinned then
      begin
        Inc(LCount);
        if not SameChatId(AIndex.Chats[I].Id, AIndex.Current) and
           ((LOldest < 0) or (AIndex.Chats[I].Updated < AIndex.Chats[LOldest].Updated)) then
          LOldest := I;
      end;
    if (LCount <= AMaxChats) or (LOldest < 0) then
      Break;
    // A file that cannot be deleted now stays in the index, and is tried
    // again at the next chat: never an entry gone with its file still there.
    try
      FStorage.DeleteChat(AOwner, AIndex.Chats[LOldest].Id);
    except
      Break;
    end;
    DeleteEntry(AIndex, LOldest);
  until False;
end;

function TKXChatHistory.AddChat(const AOwner: string; var AIndex: TIndex;
  const ATitle, AJson: string; const AMessages: Integer; const ALastId: string): Integer;
var
  LInfo: TKXChatInfo;
begin
  LInfo := Default(TKXChatInfo);
  LInfo.Title := ATitle;
  LInfo.Id := UniqueId(AIndex, FileNameOf(ATitle), '');
  LInfo.Created := Now;
  LInfo.Updated := LInfo.Created;
  LInfo.Messages := AMessages;
  LInfo.LastMessageId := ALastId;
  FStorage.WriteChat(AOwner, LInfo.Id, AJson);
  AIndex.Chats := AIndex.Chats + [LInfo];
  AIndex.Current := LInfo.Id;
  Result := High(AIndex.Chats);
end;

function TKXChatHistory.List(const AOwner: string): TArray<TKXChatInfo>;
var
  LIndex: TIndex;
  I: Integer;
begin
  FLock.Enter;
  try
    LIndex := ReadIndex(AOwner);
  finally
    FLock.Leave;
  end;
  Result := LIndex.Chats;
  for I := 0 to High(Result) do
    Result[I].Current := SameChatId(Result[I].Id, LIndex.Current);
  TArray.Sort<TKXChatInfo>(Result, TComparer<TKXChatInfo>.Construct(
    function(const ALeft, ARight: TKXChatInfo): Integer
    begin
      if ALeft.Updated > ARight.Updated then
        Result := -1
      else if ALeft.Updated < ARight.Updated then
        Result := 1
      else
        Result := CompareText(ALeft.Title, ARight.Title);
    end));
end;

function TKXChatHistory.CurrentId(const AOwner: string): string;
begin
  FLock.Enter;
  try
    Result := ReadIndex(AOwner).Current;
  finally
    FLock.Leave;
  end;
end;

function TKXChatHistory.Find(const AOwner, AId: string; out AInfo: TKXChatInfo): Boolean;
var
  LIndex: TIndex;
  LPos: Integer;
begin
  AInfo := Default(TKXChatInfo);
  FLock.Enter;
  try
    LIndex := ReadIndex(AOwner);
  finally
    FLock.Leave;
  end;
  LPos := IndexOf(LIndex, AId);
  Result := LPos >= 0;
  if Result then
  begin
    AInfo := LIndex.Chats[LPos];
    AInfo.Current := SameChatId(AInfo.Id, LIndex.Current);
  end;
end;

function TKXChatHistory.ReadChat(const AOwner, AId: string): string;
var
  LIndex: TIndex;
  LPos: Integer;
begin
  Result := '';
  if AId = '' then
    Exit;
  FLock.Enter;
  try
    LIndex := ReadIndex(AOwner);
    LPos := IndexOf(LIndex, AId);
    if LPos >= 0 then
      Result := FStorage.ReadChat(AOwner, LIndex.Chats[LPos].Id);
  finally
    FLock.Leave;
  end;
end;

function TKXChatHistory.Save(const AOwner, AJson: string; const AMaxChats: Integer): Boolean;
var
  LIndex: TIndex;
  LCount, LPos: Integer;
  LLastId, LQuestion: string;
begin
  Result := False;
  if not ConversationFacts(AJson, LCount, LLastId, LQuestion) then
    Exit;
  FLock.Enter;
  try
    LIndex := LoadForChange(AOwner);
    LPos := IndexOf(LIndex, LIndex.Current);
    if LPos < 0 then
    begin
      // A new chat is kept from its first question, titled after it.
      if Trim(LQuestion) = '' then
        Exit;
      AddChat(AOwner, LIndex, TitleOf(LQuestion), AJson, LCount, LLastId);
      Prune(AOwner, LIndex, AMaxChats);
    end
    else
    begin
      if (LIndex.Chats[LPos].Messages = LCount) and (LIndex.Chats[LPos].LastMessageId = LLastId) then
        Exit;
      // An empty store never replaces a chat that had messages.
      if (LCount = 0) and (LIndex.Chats[LPos].Messages > 0) then
        Exit;
      FStorage.WriteChat(AOwner, LIndex.Chats[LPos].Id, AJson);
      LIndex.Chats[LPos].Messages := LCount;
      LIndex.Chats[LPos].LastMessageId := LLastId;
      LIndex.Chats[LPos].Updated := Now;
    end;
    WriteIndex(AOwner, LIndex);
    Result := True;
  finally
    FLock.Leave;
  end;
end;

procedure TKXChatHistory.StartNew(const AOwner: string);
var
  LIndex: TIndex;
begin
  FLock.Enter;
  try
    LIndex := LoadForChange(AOwner);
    if LIndex.Current = '' then
      Exit;
    LIndex.Current := '';
    WriteIndex(AOwner, LIndex);
  finally
    FLock.Leave;
  end;
end;

function TKXChatHistory.Open(const AOwner, AId: string; out AJson: string): Boolean;
var
  LIndex: TIndex;
  LPos, LCount: Integer;
  LLastId, LQuestion: string;
begin
  AJson := '';
  FLock.Enter;
  try
    LIndex := LoadForChange(AOwner);
    LPos := IndexOf(LIndex, AId);
    if LPos < 0 then
      Exit(False);
    AJson := FStorage.ReadChat(AOwner, LIndex.Chats[LPos].Id);
    // Only a chat the store will load becomes the open one: otherwise the
    // store would keep the conversation it had, and the next question would
    // write that conversation into this chat's file.
    if not ConversationFacts(AJson, LCount, LLastId, LQuestion) then
    begin
      AJson := '';
      Exit(False);
    end;
    LIndex.Current := LIndex.Chats[LPos].Id;
    WriteIndex(AOwner, LIndex);
    Result := True;
  finally
    FLock.Leave;
  end;
end;

function TKXChatHistory.Delete(const AOwner, AId: string; out ACurrent: Boolean): Boolean;
var
  LIndex: TIndex;
  LPos: Integer;
begin
  ACurrent := False;
  FLock.Enter;
  try
    LIndex := LoadForChange(AOwner);
    LPos := IndexOf(LIndex, AId);
    if LPos < 0 then
      Exit(False);
    ACurrent := SameChatId(LIndex.Chats[LPos].Id, LIndex.Current);
    FStorage.DeleteChat(AOwner, LIndex.Chats[LPos].Id);
    DeleteEntry(LIndex, LPos);
    if ACurrent then
      LIndex.Current := '';
    WriteIndex(AOwner, LIndex);
    Result := True;
  finally
    FLock.Leave;
  end;
end;

function TKXChatHistory.Pin(const AOwner, AId: string; const APinned: Boolean): Boolean;
var
  LIndex: TIndex;
  LPos: Integer;
begin
  FLock.Enter;
  try
    LIndex := LoadForChange(AOwner);
    LPos := IndexOf(LIndex, AId);
    if LPos < 0 then
      Exit(False);
    if LIndex.Chats[LPos].Pinned <> APinned then
    begin
      LIndex.Chats[LPos].Pinned := APinned;
      WriteIndex(AOwner, LIndex);
    end;
    Result := True;
  finally
    FLock.Leave;
  end;
end;

function TKXChatHistory.Rename(const AOwner, AId, ATitle, AJson: string; out ANewId: string): Boolean;
var
  LIndex: TIndex;
  LPos, LCount: Integer;
  LTitle, LOldId, LText, LLastId, LQuestion: string;
begin
  ANewId := '';
  LTitle := CollapseBlanks(ATitle);
  if LTitle.Length > KX_CHAT_TITLE_MAX * 2 then
    LTitle := LTitle.Substring(0, KX_CHAT_TITLE_MAX * 2);
  if LTitle = '' then
    Exit(False);
  FLock.Enter;
  try
    LIndex := LoadForChange(AOwner);
    if AId = '' then
      LPos := IndexOf(LIndex, LIndex.Current)
    else
      LPos := IndexOf(LIndex, AId);
    if LPos < 0 then
    begin
      if AId <> '' then
        Exit(False);
      // The open chat, not kept yet: kept now, under the name it was given.
      if not ConversationFacts(AJson, LCount, LLastId, LQuestion) then
      begin
        LCount := 0;
        LLastId := '';
      end;
      LText := AJson;
      if LText = '' then
        LText := '{"version":1,"messages":[]}';
      LPos := AddChat(AOwner, LIndex, LTitle, LText, LCount, LLastId);
      ANewId := LIndex.Chats[LPos].Id;
      WriteIndex(AOwner, LIndex);
      Exit(True);
    end;
    LOldId := LIndex.Chats[LPos].Id;
    ANewId := UniqueId(LIndex, FileNameOf(LTitle), LOldId);
    if ANewId <> LOldId then
    begin
      LText := FStorage.ReadChat(AOwner, LOldId);
      if SameChatId(ANewId, LOldId) then
      begin
        // Only the case changes: on a file system that ignores it the two
        // names are one file, which a write followed by a delete would lose.
        FStorage.DeleteChat(AOwner, LOldId);
        FStorage.WriteChat(AOwner, ANewId, LText);
      end
      else
      begin
        // Written under the new name before the old one goes: a failure
        // leaves two copies, never none.
        FStorage.WriteChat(AOwner, ANewId, LText);
        FStorage.DeleteChat(AOwner, LOldId);
      end;
      if SameChatId(LIndex.Current, LOldId) then
        LIndex.Current := ANewId;
      LIndex.Chats[LPos].Id := ANewId;
    end;
    LIndex.Chats[LPos].Title := LTitle;
    WriteIndex(AOwner, LIndex);
    Result := True;
  finally
    FLock.Leave;
  end;
end;

{ TKXChatHistoryService }

constructor TKXChatHistoryService.Create;
begin
  inherited Create;
  FLock := TCriticalSection.Create;
  FSwitchLock := TCriticalSection.Create;
  FLoaded := TDictionary<string, Boolean>.Create;
  FRetired := TObjectList<TKXChatHistory>.Create(True);
  TKXChatStore.Instance.OnChanged :=
    procedure(AKey: string)
    begin
      StoreChanged(AKey);
    end;
end;

destructor TKXChatHistoryService.Destroy;
begin
  // The store outlives this unit (finalized after it): it must not call a
  // handler of an object that is gone.
  TKXChatStore.Instance.OnChanged := nil;
  FHistory.Free;
  FRetired.Free;
  FLoaded.Free;
  FSwitchLock.Free;
  FLock.Free;
  inherited;
end;

class function TKXChatHistoryService.RootPath: string;
begin
  Result := Trim(TKConfig.Instance.Config.GetExpandedString('HelpChat/History/Path'));
end;

class function TKXChatHistoryService.MaxChats(const AProfile: string): Integer;
begin
  Result := KXChatSettingInteger(AProfile, 'History/MaxStoredChats', KX_CHAT_DEF_MAX_CHATS);
end;

class function TKXChatHistoryService.ShowTitle(const AProfile: string): string;
begin
  Result := LowerCase(Trim(KXChatSetting(AProfile, 'History/ShowTitle', 'Top')));
  if (Result <> 'bottom') and (Result <> 'hide') then
    Result := 'top';
end;

function TKXChatHistoryService.History: TKXChatHistory;
var
  LRoot: string;
begin
  LRoot := RootPath;
  FLock.Enter;
  try
    if LRoot = '' then
      Exit(nil);
    if not Assigned(FHistory) or not SameText(FRoot, LRoot) then
    begin
      // History/Path changed while the server runs. The one of before is
      // not freed here: this function hands it out, and whoever got it a
      // moment ago is using it outside this lock.
      if Assigned(FHistory) then
        FRetired.Add(FHistory);
      FHistory := TKXChatHistory.Create(TKXChatFileHistoryStorage.Create(LRoot));
      FRoot := LRoot;
    end;
    Result := FHistory;
  finally
    FLock.Leave;
  end;
end;

procedure TKXChatHistoryService.Failed(const AWhat: string; const AError: Exception);
begin
  try
    TEFLogger.Instance.Log(Format('Help Chat history: %s: %s', [AWhat, AError.Message]),
      TEFLogger.LOG_LOW);
  except
    // The log of a failure must not fail in its turn.
  end;
end;

function TKXChatHistoryService.Available(const AUser, AProfile: string): Boolean;
begin
  // Somebody with a name: the visitors of an application without a login are
  // all "PUBLIC", and their conversations last as long as their session.
  Result := (AUser <> '') and not KXChatIsAnonymousUser(AUser) and
    (RootPath <> '') and (MaxChats(AProfile) <> 0);
end;

procedure TKXChatHistoryService.StoreChanged(const AKey: string);
var
  LUser, LProfile: string;
  LTab: Integer;
begin
  // The key of the store: the user, or the user, a tab and the profile.
  LTab := AKey.IndexOf(#9);
  if LTab >= 0 then
  begin
    LUser := AKey.Substring(0, LTab);
    LProfile := AKey.Substring(LTab + 1);
  end
  else
  begin
    LUser := AKey;
    LProfile := '';
  end;
  SaveOpen(LUser, LProfile);
end;

procedure TKXChatHistoryService.SaveOpen(const AUser, AProfile: string);
var
  LHistory: TKXChatHistory;
begin
  if not Available(AUser, AProfile) then
    Exit;
  // The conversation is read inside the lock, not before: read outside, it
  // could wait behind the deletion of its chat (which then came back), or
  // behind the opening of another (and be written into that one's file).
  FSwitchLock.Enter;
  try
    try
      LHistory := History;
      if Assigned(LHistory) then
        LHistory.Save(TKXChatHistory.OwnerOf(AUser, AProfile),
          TKXChatStore.Instance.ConversationJSON(KXChatConversationKey(AUser, AProfile)),
          MaxChats(AProfile));
    except
      on E: Exception do
        Failed('chat not saved', E);
    end;
  finally
    FSwitchLock.Leave;
  end;
end;

function TKXChatHistoryService.DropIdle(const ABefore: TDateTime): TArray<string>;
var
  LKey: string;
begin
  // Under the lock EnsureLoaded checks with: a request either finds the
  // conversation still there, or finds that it has to be read again - never
  // an empty store it believes loaded, which it would then save over the file.
  FLock.Enter;
  try
    Result := TKXChatStore.Instance.DropIdle(ABefore);
    for LKey in Result do
      FLoaded.Remove(LKey);
  finally
    FLock.Leave;
  end;
end;

procedure TKXChatHistoryService.EnsureLoaded(const AUser, AProfile: string);
var
  LKey, LOwner, LJson: string;
  LHistory: TKXChatHistory;
begin
  if not Available(AUser, AProfile) then
    Exit;
  LKey := KXChatConversationKey(AUser, AProfile);
  FLock.Enter;
  try
    if FLoaded.ContainsKey(LKey) then
      Exit;
    FLoaded.AddOrSetValue(LKey, True);
  finally
    FLock.Leave;
  end;
  FSwitchLock.Enter;
  try
    // What the store holds is newer than any file: it is never replaced.
    if TKXChatStore.Instance.HasMessages(LKey) then
      Exit;
    try
      LHistory := History;
      if not Assigned(LHistory) then
        Exit;
      LOwner := TKXChatHistory.OwnerOf(AUser, AProfile);
      LJson := LHistory.ReadChat(LOwner, LHistory.CurrentId(LOwner));
      if (LJson <> '') and not TKXChatStore.Instance.LoadConversation(LKey, LJson) then
        // A chat that cannot be read: it stays in the history, a new one starts.
        LHistory.StartNew(LOwner);
    except
      on E: Exception do
        Failed('chat not restored', E);
    end;
  finally
    FSwitchLock.Leave;
  end;
end;

procedure TKXChatHistoryService.NewChat(const AUser, AProfile: string);
var
  LHistory: TKXChatHistory;
begin
  FSwitchLock.Enter;
  try
    if Available(AUser, AProfile) then
    begin
      SaveOpen(AUser, AProfile);
      try
        LHistory := History;
        if Assigned(LHistory) then
          LHistory.StartNew(TKXChatHistory.OwnerOf(AUser, AProfile));
      except
        on E: Exception do
          Failed('new chat not recorded', E);
      end;
    end;
    // After the index says that no chat is open: emptying the store saves
    // nothing over the chat that was.
    TKXChatStore.Instance.Clear(KXChatConversationKey(AUser, AProfile));
  finally
    FSwitchLock.Leave;
  end;
end;

function TKXChatHistoryService.OpenChat(const AUser, AProfile, AId: string): Boolean;
var
  LHistory: TKXChatHistory;
  LJson: string;
begin
  Result := False;
  if not Available(AUser, AProfile) then
    Exit;
  FSwitchLock.Enter;
  try
    SaveOpen(AUser, AProfile);
    try
      LHistory := History;
      if Assigned(LHistory) and LHistory.Open(TKXChatHistory.OwnerOf(AUser, AProfile), AId, LJson) then
        Result := TKXChatStore.Instance.LoadConversation(KXChatConversationKey(AUser, AProfile), LJson);
    except
      on E: Exception do
        Failed('chat not opened', E);
    end;
  finally
    FSwitchLock.Leave;
  end;
end;

function TKXChatHistoryService.DeleteChat(const AUser, AProfile, AId: string;
  out ACleared: Boolean): Boolean;
var
  LHistory: TKXChatHistory;
begin
  Result := False;
  ACleared := False;
  if not Available(AUser, AProfile) then
    Exit;
  FSwitchLock.Enter;
  try
    try
      LHistory := History;
      if Assigned(LHistory) then
        Result := LHistory.Delete(TKXChatHistory.OwnerOf(AUser, AProfile), AId, ACleared);
    except
      on E: Exception do
        Failed('chat not deleted', E);
    end;
    if ACleared then
      TKXChatStore.Instance.Clear(KXChatConversationKey(AUser, AProfile));
  finally
    FSwitchLock.Leave;
  end;
end;

function TKXChatHistoryService.PinChat(const AUser, AProfile, AId: string;
  const APinned: Boolean): Boolean;
var
  LHistory: TKXChatHistory;
begin
  Result := False;
  if not Available(AUser, AProfile) then
    Exit;
  try
    LHistory := History;
    if Assigned(LHistory) then
      Result := LHistory.Pin(TKXChatHistory.OwnerOf(AUser, AProfile), AId, APinned);
  except
    on E: Exception do
      Failed('chat not pinned', E);
  end;
end;

function TKXChatHistoryService.RenameChat(const AUser, AProfile, AId, ATitle: string): Boolean;
var
  LHistory: TKXChatHistory;
  LNewId: string;
begin
  Result := False;
  if not Available(AUser, AProfile) then
    Exit;
  FSwitchLock.Enter;
  try
    try
      LHistory := History;
      if Assigned(LHistory) then
        Result := LHistory.Rename(TKXChatHistory.OwnerOf(AUser, AProfile), AId, ATitle,
          TKXChatStore.Instance.ConversationJSON(KXChatConversationKey(AUser, AProfile)), LNewId);
    except
      on E: Exception do
        Failed('chat not renamed', E);
    end;
  finally
    FSwitchLock.Leave;
  end;
end;

function TKXChatHistoryService.ListJSON(const AUser, AProfile: string): string;
var
  LRoot, LItem: TJSONObject;
  LItems: TJSONArray;
  LHistory: TKXChatHistory;
  LInfo: TKXChatInfo;
  LChats: TArray<TKXChatInfo>;
  LTitle, LCurrent: string;
begin
  LChats := nil;
  LTitle := '';
  LCurrent := '';
  if Available(AUser, AProfile) then
    try
      LHistory := History;
      if Assigned(LHistory) then
        LChats := LHistory.List(TKXChatHistory.OwnerOf(AUser, AProfile));
    except
      on E: Exception do
        Failed('chats not listed', E);
    end;
  LRoot := TJSONObject.Create;
  try
    LItems := TJSONArray.Create;
    for LInfo in LChats do
    begin
      if LInfo.Current then
      begin
        LTitle := LInfo.Title;
        LCurrent := LInfo.Id;
      end;
      LItem := TJSONObject.Create;
      LItem.AddPair('id', LInfo.Id);
      LItem.AddPair('title', LInfo.Title);
      LItem.AddPair('updated', DateText(LInfo.Updated));
      LItem.AddPair('pinned', TJSONBool.Create(LInfo.Pinned));
      LItem.AddPair('current', TJSONBool.Create(LInfo.Current));
      LItems.AddElement(LItem);
    end;
    LRoot.AddPair('title', LTitle);
    LRoot.AddPair('current', LCurrent);
    LRoot.AddPair('showTitle', ShowTitle(AProfile));
    LRoot.AddPair('items', LItems);
    Result := LRoot.ToJSON;
  finally
    LRoot.Free;
  end;
end;

class function TKXChatHistoryService.Instance: TKXChatHistoryService;
begin
  if FServiceInstance = nil then
  begin
    FServiceLock.Enter;
    try
      if FServiceInstance = nil then
        FServiceInstance := TKXChatHistoryService.Create;
    finally
      FServiceLock.Leave;
    end;
  end;
  Result := FServiceInstance;
end;

initialization
  FServiceLock := TCriticalSection.Create;

finalization
  FreeAndNil(FServiceInstance);
  FreeAndNil(FServiceLock);

end.
