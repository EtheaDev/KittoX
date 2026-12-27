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
///  The ReceiveEmail tool: reads the unread messages of a mailbox
///  (Email/IMAP/&lt;Account&gt;) into its archive, typically from the toolbar
///  of the list that shows the archive. See Kitto.Email.Receive.
/// </summary>
unit Kitto.Tool.ReceiveEmail;

{$I Kitto.Defines.inc}

interface

uses
  Kitto.Html.Tools;

type
  /// <summary>Data tool controller that reads a mailbox into its archive and
  /// tells how many messages arrived. It works on no record: give it
  /// RequireSelection: False, and AutoRefresh: All to see the new messages.</summary>
  TReceiveEmailToolController = class(TKXDataToolController)
  strict protected
    procedure ExecuteTool; override;
  public
    class function GetDefaultImageName: string; override;
  end;

implementation

uses
  System.SysUtils,
  EF.Localization,
  Kitto.Config.Email,
  Kitto.Email.Receive,
  Kitto.Web.Application,
  Kitto.Html.Controller;

{ TReceiveEmailToolController }

procedure TReceiveEmailToolController.ExecuteTool;
var
  LResult: TKXReceiveResult;
  LText: string;
begin
  inherited;
  LResult := TKXEmailReceiver.Receive(Config.GetString('Account', KX_IMAP_DEF_ACCOUNT));
  if LResult.Found = 0 then
    LText := _('No new e-mail.')
  else
  begin
    LText := Format(_('E-mail received: %d.'), [LResult.Stored]);
    if LResult.Duplicates > 0 then
      LText := LText + ' ' + Format(_('Already archived: %d.'), [LResult.Duplicates]);
    if LResult.Postponed > 0 then
      LText := LText + ' ' + Format(_('Left for the next time: %d.'), [LResult.Postponed]);
    if LResult.Failed > 0 then
      LText := LText + ' ' + Format(_('Not archived: %d (%s).'), [LResult.Failed, LResult.FirstError]);
  end;
  TKWebApplication.Current.Toast(LText);
end;

class function TReceiveEmailToolController.GetDefaultImageName: string;
begin
  Result := 'move_to_inbox';
end;

initialization
  TKXControllerRegistry.Instance.RegisterClass('ReceiveEmail', TReceiveEmailToolController);

finalization
  TKXControllerRegistry.Instance.UnregisterClass('ReceiveEmail');

end.
