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
///  KittoX help chat host. A region of the home that hosts the help chat: when
///  the page has one, kxchat.js puts the panel of the chat inside it instead of
///  opening it as a floating window, so the assistant stays visible beside the
///  workspace. Every chat that opens - the F1 key, the "?" button of a view -
///  lands there.
///
///  Typical placement, the east region of the home:
///    EastView:
///      DisplayLabel: _(Help)
///      Controller: HelpChatPanel
///        Width: 360
///        Split: True
///        Collapsible: True
///
///  With <c>Split</c> the user drags the edge to widen it; with
///  <c>Collapsible</c> the close button of the chat and F1 fold the region
///  instead of hiding a panel. Without HelpChat/Enabled the controller emits a
///  marker that hides its region, so a home declared with the host does not
///  show an empty band where the chat is off.
/// </summary>
unit Kitto.Html.HelpChatPanel;

{$I Kitto.Defines.inc}

interface

uses
  Kitto.Html.Base,
  Kitto.Html.Controller;

type
  {$RTTI EXPLICIT PROPERTIES([vcPublic])}
  /// <summary>
  ///  Controller that marks a region as the host of the help chat. It renders
  ///  an empty container that the client fills with the panel of the chat.
  ///  Registered as controller type 'HelpChatPanel'.
  /// </summary>
  TKXHelpChatPanelController = class(TKXComponent, IKXController)
  public
    /// <summary>The container of the docked chat, a marker that hides the
    /// region when the help chat is off, or a placeholder in the preview of
    /// KIDEX, where the chat never runs.</summary>
    function Render: string; override;
  end;

implementation

uses
  System.SysUtils,
  System.NetEncoding,
  EF.Localization,
  Kitto.Config;

{ TKXHelpChatPanelController }

function TKXHelpChatPanelController.Render: string;
begin
{$IFDEF KITTOX_PREVIEW_MODE}
  // The chat is off in the preview (it is chrome of the application, not part
  // of the view being designed): show where it would go.
  Result := '<div id="' + GetHtmlId + '" class="kx-chat-host kx-chat-host-preview">' +
    TNetEncoding.HTML.Encode(_('Help chat')) + '</div>';
{$ELSE}
  if not TKConfig.Instance.Config.GetBoolean('HelpChat/Enabled', False) then
    // The region would be an empty band: the stylesheet hides a region that
    // carries this marker.
    Exit('<div class="kx-chat-host-off"></div>');
  // Filled by kxchat.js, which finds it by the attribute.
  Result := '<div id="' + GetHtmlId + '" class="kx-chat-host" data-kx-chat-host="1"></div>';
{$ENDIF}
end;

initialization
  TKXControllerRegistry.Instance.RegisterClass('HelpChatPanel', TKXHelpChatPanelController);

end.
