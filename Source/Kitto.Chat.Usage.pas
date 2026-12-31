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
///  The use of the help chat: every reply is counted (tokens of the day, per
///  user and per assistant), written in the table of <c>HelpChat/Usage</c>
///  when the application declares one, and passed to
///  <c>TKXChatSkillRegistry.OnReply</c>. The caps of
///  <c>MaxTokensPerUserPerDay</c> are checked here before a question is
///  queued. Nothing here depends on the web.
///  <para>The counts of the day live in the process; with the table they are
///  read back from it the first time a user is counted after a restart.
///  Single instance, like the other throttles.</para>
/// </summary>
unit Kitto.Chat.Usage;

{$I Kitto.Defines.inc}

interface

uses
  System.SysUtils,
  EF.DB,
  Kitto.Chat.Attachments,
  Kitto.Chat.Provider;

type
  /// <summary>The tokens of one assistant, read back from the table.</summary>
  TKXChatProfileTokens = record
    Profile: string;
    Tokens: Int64;
  end;

/// <summary>
///  Counts a reply for the caps, writes it in the table of the use, if there
///  is one, and passes it to OnReply. A table that cannot be written is
///  logged: the reply is not lost for it.
/// </summary>
procedure KXChatRecordReply(const AInfo: TKXChatReplyInfo);

/// <summary>
///  Tokens AUser used today: with all the assistants when AProfile is '*',
///  otherwise with that one ('' the assistant at the root).
/// </summary>
function KXChatTokensToday(const AUser, AProfile: string): Int64;

/// <summary>
///  Empty when AUser may ask the assistant AProfile one more question;
///  otherwise the message for the user. <c>HelpChat/MaxTokensPerUserPerDay</c>
///  caps the tokens of a user with all the assistants; the same node in a
///  profile caps those with that assistant. 0 or absent: no cap.
/// </summary>
function KXChatTokenCapIssue(const AUser, AProfile: string): string;

/// <summary>What the attachments are, never what they say: "PDF of 240 KB,
/// JPG of 27 KB".</summary>
function KXChatDescribeDocuments(const AAttachments: TArray<TKXChatAttachment>): string;

/// <summary>Writes AInfo in the table ATable of the use, through AConnection,
/// in a transaction of its own.</summary>
procedure KXChatWriteUsage(const AConnection: TEFDBConnection; const ATable: string;
  const AInfo: TKXChatReplyInfo);

/// <summary>The tokens AUser used with each assistant from ADay on, as the
/// table ATable has them.</summary>
function KXChatReadUsageSince(const AConnection: TEFDBConnection; const ATable, AUser: string;
  const ADay: TDateTime): TArray<TKXChatProfileTokens>;

/// <summary>Forgets the counts of the day: for the tests.</summary>
procedure KXChatResetUsageCounts;

const
  /// <summary>The value of KXChatTokensToday's profile for all the assistants.</summary>
  KX_CHAT_ALL_PROFILES = '*';

implementation

uses
  System.SyncObjs,
  System.DateUtils,
  System.Variants,
  System.Generics.Collections,
  Data.DB,
  EF.StrUtils,
  EF.Localization,
  EF.Logger,
  Kitto.Config;

type
  // CreateDBConnection is kept for the framework: a connection of one's own.
  TKConfigAccess = class(TKConfig);

const
  OUTCOME_NAMES: array[TKXChatReplyOutcome] of string = ('Completed', 'Failed', 'Cancelled');

var
  // Tokens of today, by user#9profile and by user#9* (all the assistants).
  GTotals: TDictionary<string, Int64>;
  // Users whose counts of today were read back from the table.
  GLoaded: TDictionary<string, Boolean>;
  GDay: TDate;
  GLock: TCriticalSection;

function TotalKey(const AUser, AProfile: string): string;
begin
  Result := AUser + #9 + AProfile;
end;

// Under GLock: a new day starts the counts again.
procedure CheckDayLocked;
begin
  if GDay <> Date then
  begin
    GTotals.Clear;
    GLoaded.Clear;
    GDay := Date;
  end;
end;

procedure AddLocked(const AUser, AProfile: string; const ATokens: Int64);
var
  LValue: Int64;
begin
  if not GTotals.TryGetValue(TotalKey(AUser, AProfile), LValue) then
    LValue := 0;
  GTotals.AddOrSetValue(TotalKey(AUser, AProfile), LValue + ATokens);
end;

function UsageTable: string;
begin
  Result := Trim(TKConfig.Instance.Config.GetString('HelpChat/Usage/TableName'));
end;

// A connection of its own: this runs on the workers and on the request
// threads, whose cached connection must not be released or shared here. The
// database of HelpChat/Usage, else the one of the user's session (a database
// per customer keeps its own use), else the default.
function OpenConnection(const ASessionDatabase: string): TEFDBConnection;
var
  LName: string;
begin
  LName := Trim(TKConfig.Instance.Config.GetString('HelpChat/Usage/DatabaseName'));
  if LName = '' then
    LName := ASessionDatabase;
  if LName = '' then
    LName := TKConfig.Instance.DatabaseName;
  Result := TKConfigAccess(TKConfig.Instance).CreateDBConnection(LName);
end;

function Cut(const AValue: string; const ALength: Integer): Variant;
begin
  if AValue = '' then
    Result := Null
  else
    Result := Copy(AValue, 1, ALength);
end;

// The counts of today of AUser, read back from the table once: after a
// restart the caps still know what was used. Anonymous users are not: they
// all have the same name in the table.
procedure EnsureLoaded(const AUser: string);
var
  LTable: string;
  LConnection: TEFDBConnection;
  LSums: TArray<TKXChatProfileTokens>;
  LSum: TKXChatProfileTokens;
  LDone: Boolean;
begin
  GLock.Enter;
  try
    CheckDayLocked;
    LDone := GLoaded.ContainsKey(AUser);
  finally
    GLock.Leave;
  end;
  LTable := UsageTable;
  if LDone or (LTable = '') or KXChatIsAnonymousUser(AUser) then
    Exit;
  try
    LConnection := OpenConnection(KXChatDatabaseOfUser(AUser));
    try
      LSums := KXChatReadUsageSince(LConnection, LTable, AUser, Date);
    finally
      FreeAndNil(LConnection);
    end;
  except
    on E: Exception do
    begin
      // Counted from now on, as without a table; tried again tomorrow.
      TEFLogger.Instance.Log('Help Chat: the use of today could not be read: ' + E.Message,
        TEFLogger.LOG_LOW);
      LSums := nil;
    end;
  end;
  GLock.Enter;
  try
    CheckDayLocked;
    if not GLoaded.ContainsKey(AUser) then
    begin
      GLoaded.Add(AUser, True);
      for LSum in LSums do
      begin
        AddLocked(AUser, LSum.Profile, LSum.Tokens);
        AddLocked(AUser, KX_CHAT_ALL_PROFILES, LSum.Tokens);
      end;
    end;
  finally
    GLock.Leave;
  end;
end;

function KXChatReadUsageSince(const AConnection: TEFDBConnection; const ATable, AUser: string;
  const ADay: TDateTime): TArray<TKXChatProfileTokens>;
var
  LQuery: TEFDBQuery;
  LItem: TKXChatProfileTokens;
  LDatabase: string;
begin
  Result := nil;
  LQuery := AConnection.CreateDBQuery;
  try
    // The name in the table is the user's; the database of the session tells
    // apart two users with the same name, if the table is shared.
    LDatabase := KXChatDatabaseOfUser(AUser);
    LQuery.CommandText := 'select PROFILE_NAME, sum(INPUT_TOKENS + OUTPUT_TOKENS + ' +
      'CACHE_READ_TOKENS + CACHE_WRITE_TOKENS) from ' + ATable +
      ' where USER_NAME = :USER_NAME and STARTED_AT >= :DAY_START and ';
    if LDatabase = '' then
      LQuery.CommandText := LQuery.CommandText + 'DATABASE_NAME is null group by PROFILE_NAME'
    else
      LQuery.CommandText := LQuery.CommandText + 'DATABASE_NAME = :DATABASE_NAME group by PROFILE_NAME';
    LQuery.Params.ParamByName('USER_NAME').AsString := KXChatUserLabel(AUser);
    if LDatabase <> '' then
      LQuery.Params.ParamByName('DATABASE_NAME').AsString := LDatabase;
    LQuery.Params.ParamByName('DAY_START').DataType := ftDateTime;
    LQuery.Params.ParamByName('DAY_START').AsDateTime := ADay;
    LQuery.Open;
    try
      while not LQuery.DataSet.Eof do
      begin
        // An empty name (the assistant at the root) is a null for Oracle.
        LItem.Profile := LQuery.DataSet.Fields[0].AsString;
        LItem.Tokens := Round(LQuery.DataSet.Fields[1].AsFloat);
        Result := Result + [LItem];
        LQuery.DataSet.Next;
      end;
    finally
      LQuery.Close;
    end;
  finally
    FreeAndNil(LQuery);
  end;
end;

procedure KXChatWriteUsage(const AConnection: TEFDBConnection; const ATable: string;
  const AInfo: TKXChatReplyInfo);
const
  PARAMS: array[0..20] of string = ('ID', 'STARTED_AT', 'DURATION_MS', 'USER_NAME', 'PROFILE_NAME',
    'PROVIDER', 'MODEL', 'INPUT_TOKENS', 'OUTPUT_TOKENS', 'CACHE_READ_TOKENS', 'CACHE_WRITE_TOKENS',
    'ROUNDS', 'ACTIONS', 'VIEW_NAME', 'REQUEST_TAG', 'DOCUMENTS', 'FROM_APPLICATION', 'OUTCOME',
    'ERROR_MESSAGE', 'DATABASE_NAME', 'REFERENCE_ID');
var
  LCommand: TEFDBCommand;
  LValues: array[0..20] of Variant;
  LParam: TParam;
  LCount, I: Integer;
begin
  LValues[0] := CreateCompactGuidStr;
  LValues[1] := AInfo.StartedAt;
  LValues[2] := Integer(AInfo.DurationMs);
  // The table names a user as the application does; an anonymous one is
  // PUBLIC. The database of the session goes in a column of its own.
  LValues[3] := Copy(KXChatUserLabel(AInfo.User), 1, 100);
  LValues[4] := Cut(AInfo.Profile, 50);
  LValues[5] := Cut(AInfo.Provider, 50);
  LValues[6] := Cut(AInfo.Model, 100);
  LValues[7] := Integer(AInfo.Usage.InputTokens);
  LValues[8] := Integer(AInfo.Usage.OutputTokens);
  LValues[9] := Integer(AInfo.Usage.CacheReadTokens);
  LValues[10] := Integer(AInfo.Usage.CacheWriteTokens);
  LValues[11] := AInfo.Rounds;
  LValues[12] := Cut(string.Join(', ', AInfo.Actions), 1000);
  LValues[13] := Cut(AInfo.ViewName, 100);
  LValues[14] := Cut(AInfo.RequestTag, 200);
  LValues[15] := Cut(AInfo.Documents, 500);
  // 0 a question of the user, 1 a request of the application in the panel,
  // 2 one answered without the panel.
  if AInfo.WithoutPanel then
    LValues[16] := 2
  else if AInfo.FromApplication then
    LValues[16] := 1
  else
    LValues[16] := 0;
  LValues[17] := OUTCOME_NAMES[AInfo.Outcome];
  LValues[18] := Cut(AInfo.Error, 1000);
  LValues[19] := Cut(KXChatDatabaseOfUser(AInfo.User), 100);
  LValues[20] := Cut(AInfo.ReferenceId, 100);
  // REFERENCE_ID (4.7) only when there is one: a table made before it keeps
  // working for every reply that does not name a record.
  LCount := Length(PARAMS);
  if VarIsNull(LValues[20]) then
    Dec(LCount);
  LCommand := AConnection.CreateDBCommand;
  try
    LCommand.CommandText := 'insert into ' + ATable + ' (' +
      string.Join(', ', PARAMS, 0, LCount) + ') values (:' + string.Join(', :', PARAMS, 0, LCount) + ')';
    for I := 0 to LCount - 1 do
    begin
      LParam := LCommand.Params.ParamByName(PARAMS[I]);
      if VarType(LValues[I]) = varDate then
        LParam.DataType := ftDateTime
      else if VarIsOrdinal(LValues[I]) then
        LParam.DataType := ftInteger
      else
        LParam.DataType := ftWideString;
      if VarIsNull(LValues[I]) then
        LParam.Clear
      else
        LParam.Value := LValues[I];
    end;
    AConnection.StartTransaction;
    try
      LCommand.Execute;
      AConnection.CommitTransaction;
    except
      AConnection.RollbackTransaction;
      raise;
    end;
  finally
    FreeAndNil(LCommand);
  end;
end;

procedure WriteRow(const ATable: string; const AInfo: TKXChatReplyInfo);
var
  LConnection: TEFDBConnection;
begin
  LConnection := OpenConnection(AInfo.DatabaseName);
  try
    KXChatWriteUsage(LConnection, ATable, AInfo);
  finally
    FreeAndNil(LConnection);
  end;
end;

procedure KXChatRecordReply(const AInfo: TKXChatReplyInfo);
var
  LTable: string;
begin
  try
    // Read back before the row is written, or the row would count twice.
    EnsureLoaded(AInfo.User);
    LTable := UsageTable;
    if LTable <> '' then
      try
        WriteRow(LTable, AInfo);
      except
        on E: Exception do
          TEFLogger.Instance.Log(Format('Help Chat: the use of a reply could not be written in %s: %s',
            [LTable, E.Message]), TEFLogger.LOG_LOW);
      end;
    GLock.Enter;
    try
      CheckDayLocked;
      AddLocked(AInfo.User, AInfo.Profile, AInfo.Usage.Total);
      AddLocked(AInfo.User, KX_CHAT_ALL_PROFILES, AInfo.Usage.Total);
    finally
      GLock.Leave;
    end;
  except
    on E: Exception do
      TEFLogger.Instance.Log('Help Chat: the use of a reply could not be counted: ' + E.Message,
        TEFLogger.LOG_LOW);
  end;
  TKXChatSkillRegistry.NotifyReply(AInfo);
end;

function KXChatTokensToday(const AUser, AProfile: string): Int64;
begin
  EnsureLoaded(AUser);
  GLock.Enter;
  try
    CheckDayLocked;
    if not GTotals.TryGetValue(TotalKey(AUser, AProfile), Result) then
      Result := 0;
  finally
    GLock.Leave;
  end;
end;

function KXChatTokenCapIssue(const AUser, AProfile: string): string;
var
  LCap: Int64;
begin
  Result := '';
  LCap := TKConfig.Instance.Config.GetInteger('HelpChat/MaxTokensPerUserPerDay', 0);
  if (LCap > 0) and (KXChatTokensToday(AUser, KX_CHAT_ALL_PROFILES) >= LCap) then
    Exit(_('You have used the assistant a lot today: you can ask again tomorrow.'));
  if AProfile <> '' then
  begin
    LCap := TKConfig.Instance.Config.GetInteger('HelpChat/Profiles/' + AProfile +
      '/MaxTokensPerUserPerDay', 0);
    if (LCap > 0) and (KXChatTokensToday(AUser, AProfile) >= LCap) then
      Exit(_('You have used this assistant a lot today: you can ask again tomorrow.'));
  end;
end;

function KXChatDescribeDocuments(const AAttachments: TArray<TKXChatAttachment>): string;
var
  LAttachment: TKXChatAttachment;
  LKind: string;
  LSize: Int64;
  LParts: TArray<string>;
begin
  LParts := nil;
  for LAttachment in AAttachments do
  begin
    LKind := UpperCase(LAttachment.Extension);
    if LKind = '' then
      LKind := LAttachment.MediaType;
    LSize := LAttachment.OriginalSize;
    if LSize <= 0 then
      LSize := Length(LAttachment.Data);
    LParts := LParts + [Format('%s of %d KB', [LKind, (LSize + 1023) div 1024])];
  end;
  Result := string.Join(', ', LParts);
end;

procedure KXChatResetUsageCounts;
begin
  GLock.Enter;
  try
    GTotals.Clear;
    GLoaded.Clear;
  finally
    GLock.Leave;
  end;
end;

initialization
  GTotals := TDictionary<string, Int64>.Create;
  GLoaded := TDictionary<string, Boolean>.Create;
  GLock := TCriticalSection.Create;
  GDay := Date;

finalization
  FreeAndNil(GTotals);
  FreeAndNil(GLoaded);
  FreeAndNil(GLock);

end.
