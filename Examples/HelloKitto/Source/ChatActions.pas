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
///  Actions of the application offered to the Help Chat assistant: what the
///  application knows how to do, registered in code with a name, a description
///  for the model, the schema of the parameters and the handler that does it.
///  They are offered only where HelpChat/Skills/Enabled is on (and, when
///  Skills/Allowed lists names, only if listed there).
/// </summary>
unit ChatActions;

interface

implementation

uses
  System.SysUtils,
  System.JSON,
  Data.DB,
  EF.DB,
  EF.Localization,
  Kitto.Config,
  Kitto.Chat.Provider;

const
  ACTION_DOLLS_PER_GIRL = 'dolls_per_girl';
  ACTION_SET_DOLL_ASPECT = 'set_doll_aspect';

// Reads: how many dolls each girl has. It tells the service names and counts,
// so it needs DataAccess: Visible.
function DollsPerGirl(const ARequest: TKXChatSkillRequest): string;
var
  LQuery: TEFDBQuery;
begin
  Result := '';
  LQuery := TKConfig.Database.CreateDBQuery;
  try
    LQuery.CommandText :=
      'select G.Girl_Name, count(D.Doll_Id) as Doll_Count from Girl G ' +
      'left join Doll D on D.Mom_Id = G.Girl_Id ' +
      'group by G.Girl_Name order by G.Girl_Name';
    LQuery.Open;
    try
      while not LQuery.DataSet.Eof do
      begin
        Result := Result + Format('%s: %d; ', [LQuery.DataSet.Fields[0].AsString,
          LQuery.DataSet.Fields[1].AsInteger]);
        LQuery.DataSet.Next;
      end;
    finally
      LQuery.Close;
    end;
  finally
    FreeAndNil(LQuery);
  end;
  if Result = '' then
    Result := 'There are no girls.'
  else
    Result := 'Dolls per girl: ' + Result.TrimRight([' ', ';']) + '.';
end;

// Writes: changes the aspect of a doll. A write is always confirmed by the
// user before it runs (the framework shows the card and waits).
function SetDollAspect(const ARequest: TKXChatSkillRequest): string;
var
  LArgs: TJSONValue;
  LName, LAspect: string;
  LCommand: TEFDBCommand;
  LRows: Integer;
begin
  LArgs := TJSONObject.ParseJSONValue(ARequest.Arguments);
  try
    if not (LArgs is TJSONObject) then
      Exit('Failed: no arguments.');
    LName := UpperCase(Trim(TJSONObject(LArgs).GetValue<string>('doll', '')));
    LAspect := Trim(TJSONObject(LArgs).GetValue<string>('aspect', ''));
  finally
    LArgs.Free;
  end;
  if LName = '' then
    Exit('Failed: which doll? Give its name.');
  LCommand := TKConfig.Database.CreateDBCommand;
  try
    LCommand.CommandText := 'update Doll set Aspect = :Aspect where Doll_Name = :Doll_Name';
    LCommand.Params.ParamByName('Aspect').AsString := LAspect;
    LCommand.Params.ParamByName('Doll_Name').AsString := LName;
    TKConfig.Database.StartTransaction;
    try
      LRows := LCommand.Execute;
      TKConfig.Database.CommitTransaction;
    except
      TKConfig.Database.RollbackTransaction;
      raise;
    end;
  finally
    FreeAndNil(LCommand);
  end;
  if LRows = 0 then
    Result := Format('No doll is called "%s": nothing was changed.', [LName])
  else
    Result := Format('The aspect of %s is now "%s".', [LName, LAspect]);
end;

initialization
  TKXChatSkillRegistry.RegisterAction(ACTION_DOLLS_PER_GIRL, _('Count the dolls of each girl'),
    'Tells how many dolls each girl has, from the database.', '', cakRead,
    DollsPerGirl, '', '', cdaVisible);
  TKXChatSkillRegistry.RegisterAction(ACTION_SET_DOLL_ASPECT, _('Change the aspect of a doll'),
    'Changes the aspect (the free description) of a doll, found by its name. ' +
    'The user is asked to confirm before it is done.',
    '{"type":"object","properties":{' +
      '"doll":{"type":"string","description":"The name of the doll"},' +
      '"aspect":{"type":"string","description":"The new aspect"}},' +
    '"required":["doll","aspect"]}',
    cakWrite, SetDollAspect);

finalization
  TKXChatSkillRegistry.UnregisterSkill(ACTION_DOLLS_PER_GIRL);
  TKXChatSkillRegistry.UnregisterSkill(ACTION_SET_DOLL_ASPECT);

end.
