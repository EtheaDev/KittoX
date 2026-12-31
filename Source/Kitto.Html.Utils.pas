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
///  Utility functions for KittoX HTML controllers.
///  Same logic as Kitto.Ext.Utils, adapted for TKXControllerRegistry.
///  Includes SVG icon support with Material Design Icons mapping.
/// </summary>
unit Kitto.Html.Utils;

{$I Kitto.Defines.inc}

interface

uses
  System.SysUtils,
  System.Classes,
  EF.Tree,
  Kitto.Metadata.Views;

type
  /// <summary>
  ///  Icon sizes for GetIconHTML. Maps to CSS classes kx-icon-sm/md/lg.
  ///  isDefault uses the theme-configured default (set via SetDefaultIconSize).
  /// </summary>
  TKXIconSize = (isDefault, isSmall, isMedium, isLarge);

/// <summary>
///  Returns HTML for an icon. Looks for SVG in Resources/icons/ first
///  (using icon name mapping for legacy Kitto names), falls back to PNG.
///  SVG icons use CSS mask-image and adapt to light/dark themes automatically.
/// </summary>
function GetIconHTML(const AIconName: string;
  ASize: TKXIconSize = isDefault;
  const AExtraCssClass: string = ''): string;

/// <summary>Returns the icon/image name for a tree-view node (its own, or its view's).</summary>
function GetTreeViewNodeImageName(const ANode: TKTreeViewNode; const AView: TKView): string;

/// <summary>
///  Computes and returns a display label based on the underlying view,
///  if any, or the node itself (if no view is found).
/// </summary>
function GetDisplayLabelFromNode(const ANode: TKTreeViewNode; const AViews: TKViews): string;

/// <summary>
///  Invoke a method of a View's controller class that returns a string, using RTTI.
/// </summary>
function CallViewControllerStringMethod(const AView: TKView;
  const AMethodName: string; const ADefaultValue: string): string;

/// <summary>Serves an image stream as a download, first scaling it to the given thumbnail size.</summary>
procedure DownloadThumbnailedStream(const AStream: TStream; const AFileName: string;
  const AThumbnailWidth, AThumbnailHeight: Integer);

/// <summary>
///  Sets the icon style subdirectory (filled, outlined, round, sharp, two-tone).
///  Called from TKWebApplication.ServeHomePage after reading Theme/IconStyle from Config.
/// </summary>
procedure SetIconStyle(const AStyle: string);

/// <summary>
///  Returns the current icon style subdirectory (filled, outlined, round, sharp, two-tone).
/// </summary>
function GetIconStyle: string;

/// <summary>
///  Sets the default icon size used when GetIconHTML is called with isDefault.
///  Called from TKWebApplication.ServeHomePage after reading Theme/IconSize from Config.
/// </summary>
procedure SetDefaultIconSize(const ASize: string);

/// <summary>
///  htmx verb+URL for a main-menu entry. A destructive action that must not be
///  triggerable by a cross-site GET (today only Logout) is emitted as an
///  hx-post to its canonical endpoint (kx/logout); every other entry stays an
///  hx-get that renders the view. Centralized here so all menu renderers
///  (ToolBar, TreePanel, TilePanel) make the same choice.
/// </summary>
function GetMenuActionVerb(const AControllerType, AViewName: string): string;

/// <summary>
///  The attribute that marks a menu item for the help chat skills
///  (<c>data-kx-menu</c>, the view name): the browser collects every marked
///  item of every menu on the page - already filtered by the access control
///  when it was rendered - and the assistant opens one by clicking it, the way
///  the user would. Empty for what an assistant must never trigger (Logout,
///  and a view whose <c>HelpChatAction</c> is <c>Never</c>, passed in
///  <c>AHelpChatAction</c>). Starts with a blank.
///  <para>An item whose controller is a tool does not open a screen: clicking
///  it runs the tool. It is marked <c>data-kx-confirm="ask"</c> as well, and
///  the assistant asks the user before clicking it - as it does for the same
///  tool in a toolbar - unless the view says <c>HelpChatAction: Allowed</c>.</para>
/// </summary>
function MenuSkillAttr(const AControllerType, AViewName: string;
  const AHelpChatAction: string = ''): string;

/// <summary>
///  True when a <c>HelpChatAction</c> value forbids the assistant the thing it
///  is set on. The values: <c>Allowed</c> (no confirmation), <c>Confirm</c>
///  (the default) and <c>Never</c>.
/// </summary>
function IsHelpChatNever(const AHelpChatAction: string): Boolean;

/// <summary>
///  The attributes that offer a toolbar command to the help chat skills:
///  <c>data-kx-cmd</c> with the command, and <c>data-kx-confirm="no"</c> when
///  its <c>HelpChatAction</c> is <c>Allowed</c>. Empty when it is
///  <c>Never</c>. Starts with a blank.
/// </summary>
function CommandSkillAttr(const ACommand, AHelpChatAction: string): string;

/// <summary>
///  Expands the macros of a text that is HTML -- an HtmlPanel's markup, a
///  status bar's text -- encoding what each macro brings in, not the markup
///  around it. A macro's value can be data (<c>%Auth:UserName%</c>, a user's
///  e-mail, a field of a record): as is, it would become markup in the page.
///  A macro that expands to markup on purpose is written with a trailing
///  <c>$</c> before the closing percent sign, like the raw output of the
///  templates (<c>%Config:Banner$%</c>), and goes in unchanged.
/// </summary>
function ExpandHtmlMacros(const AText: string): string;

/// <summary>
///  The HTML of a message box in the style of the theme (kx-msgbox-*): an
///  overlay, a header with the icon of AKind (info, error, warning) and
///  ATitle (empty: the AppTitle of the Config), the body, and a footer with AExtraButtonsHTML followed by the OK
///  button. ABodyHTML is HTML: encode the text that goes in it. AOkScript is
///  the script of the OK button; empty, it closes the box. AWide makes a box
///  for a document (up to 64em wide, as tall as the window allows).
///  The tools send it with TKXToolController.ShowMessage and the like;
///  anything else sends it as a fragment, the client adds it to the page.
/// </summary>
function KXMessageBoxHTML(const ATitle, ABodyHTML: string; const AKind: string = 'info';
  const AOkScript: string = ''; const AExtraButtonsHTML: string = '';
  const AWide: Boolean = False; const AOkLabel: string = ''): string;

/// <summary>
///  A wide message box holding the document ADocumentHTML, with the buttons
///  Print (the document alone, in a new window: print it or save it as PDF)
///  and Close. ATitle is the title of the box and of the printed page.
/// </summary>
function KXPrintableDocumentHTML(const ADocumentHTML, ATitle: string): string;

implementation

uses
  System.Types,
  System.StrUtils,
  System.NetEncoding,
  System.Rtti,
  System.Generics.Collections,
  {$IFDEF MSWINDOWS}
  Vcl.Graphics,
  Vcl.Imaging.jpeg,
  Vcl.Imaging.pngimage,
  {$ENDIF}
  EF.Localization,
  EF.Macros,
  Kitto.Config,
  Kitto.Html.Controller,
  Kitto.Web.Application;

function KXMessageBoxHTML(const ATitle, ABodyHTML, AKind, AOkScript,
  AExtraButtonsHTML: string; const AWide: Boolean; const AOkLabel: string): string;
var
  LTitle, LKind, LOkScript, LOkLabel, LWide: string;
begin
  LTitle := ATitle;
  if LTitle = '' then
    LTitle := _(TKConfig.Instance.AppTitle);
  LKind := AKind;
  if not MatchText(LKind, ['info', 'error', 'warning']) then
    LKind := 'info';
  LOkScript := AOkScript;
  if LOkScript = '' then
    LOkScript := 'this.closest(''.kx-msgbox-overlay'').remove()';
  LOkLabel := AOkLabel;
  if LOkLabel = '' then
    LOkLabel := 'OK';
  if AWide then
    LWide := ' kx-msgbox-wide'
  else
    LWide := '';
  Result :=
    '<div class="kx-msgbox-overlay">' +
      '<div class="kx-msgbox-dialog kx-msgbox-' + LKind + LWide + '" role="dialog" onclick="event.stopPropagation()">' +
        '<div class="kx-msgbox-header kx-msgbox-' + LKind + '">' +
          '<div class="kx-msgbox-icon kx-msgbox-icon-' + LKind + '"></div>' +
          '<span>' + TNetEncoding.HTML.Encode(LTitle) + '</span>' +
        '</div>' +
        '<div class="kx-msgbox-body">' + ABodyHTML + '</div>' +
        '<div class="kx-msgbox-footer">' + AExtraButtonsHTML +
          '<button type="button" class="kx-msgbox-btn-yes" onclick="' + LOkScript + '">' +
            TNetEncoding.HTML.Encode(LOkLabel) + '</button>' +
        '</div>' +
      '</div>' +
    '</div>';
end;

function KXPrintableDocumentHTML(const ADocumentHTML, ATitle: string): string;
begin
  // kxPrintDocument (kxgrid.js) copies the document into a new window.
  Result := KXMessageBoxHTML(ATitle,
    '<div class="kx-printable-document">' + ADocumentHTML + '</div>', 'info', '',
    '<button type="button" class="kx-msgbox-btn-print" data-title="' +
      TNetEncoding.HTML.Encode(ATitle) + '" onclick="kxPrintDocument(this)">' +
      TNetEncoding.HTML.Encode(_('Print')) + '</button>',
    True, _('Close'));
end;

// The '_(...)' of a text translated, as the macro engine does, with the
// macros still in it: the catalogue holds 'User: %Auth:UserName%'.
function TranslateDirectives(const AText: string): string;
var
  LStart, LEnd, LFrom: Integer;
  LLocalized: string;
begin
  Result := AText;
  LFrom := 1;
  LStart := Pos('_(', Result, LFrom);
  while LStart > 0 do
  begin
    LEnd := Pos(')', Result, LStart + 2);
    if LEnd > LStart + 2 then
    begin
      LLocalized := _(Copy(Result, LStart + 2, LEnd - LStart - 2));
      Result := Copy(Result, 1, LStart - 1) + LLocalized + Copy(Result, LEnd + 1, MaxInt);
      LFrom := LStart + Length(LLocalized);
    end
    else
      LFrom := LStart + 2;
    LStart := Pos('_(', Result, LFrom);
  end;
end;

function ExpandHtmlMacros(const AText: string): string;
var
  I, LStart, LEnd: Integer;
  LText, LToken, LValue: string;
  LRaw: Boolean;
begin
  Result := '';
  LText := TranslateDirectives(AText);
  I := 1;
  while I <= Length(LText) do
  begin
    LStart := Pos('%', LText, I);
    if LStart = 0 then
      Break;
    LEnd := Pos('%', LText, LStart + 1);
    if LEnd = 0 then
      Break;
    LToken := Copy(LText, LStart, LEnd - LStart + 1);
    // A macro has no blank and no markup inside: '50% and 60%' is text.
    if (Length(LToken) < 3) or (LToken.IndexOfAny([' ', #9, #10, #13, '<', '>', '"', '''']) >= 0) then
    begin
      Result := Result + Copy(LText, I, LStart - I + 1);
      I := LStart + 1;
      Continue;
    end;
    LRaw := LToken[Length(LToken) - 1] = '$';
    if LRaw then
      LValue := Copy(LToken, 1, Length(LToken) - 2) + '%'
    else
      LValue := LToken;
    TEFMacroExpansionEngine.Instance.Expand(LValue);
    Result := Result + Copy(LText, I, LStart - I);
    if LRaw then
      Result := Result + LValue
    else if LValue = LToken then
      // Not a macro, or one nobody knows: left as written.
      Result := Result + LToken
    else
      // Its '%' as an entity: the same on screen, never a macro.
      Result := Result + StringReplace(TNetEncoding.HTML.Encode(LValue), '%', '&#37;', [rfReplaceAll]);
    I := LEnd + 1;
  end;
  Result := Result + Copy(LText, I, MaxInt);
end;

var
  _IconMap: TDictionary<string, string>;
  _IconStyle: string;
  _DefaultIconSize: TKXIconSize;

function IsHelpChatNever(const AHelpChatAction: string): Boolean;
begin
  Result := SameText(Trim(AHelpChatAction), 'Never');
end;

function CommandSkillAttr(const ACommand, AHelpChatAction: string): string;
begin
  if (ACommand = '') or IsHelpChatNever(AHelpChatAction) then
    Exit('');
  Result := ' data-kx-cmd="' + TNetEncoding.HTML.Encode(ACommand) + '"';
  if SameText(Trim(AHelpChatAction), 'Allowed') then
    Result := Result + ' data-kx-confirm="no"';
end;

// True when the controller registered as AControllerType is a tool: something
// that runs when its menu item is clicked, instead of opening a screen. Told
// by the name of the ancestor, not to make this unit depend on the tools.
function IsToolControllerType(const AControllerType: string): Boolean;
var
  LClass: TClass;
begin
  Result := False;
  if AControllerType = '' then
    Exit;
  try
    if not TKXControllerRegistry.Instance.HasClass(AControllerType) then
      Exit;
    LClass := TKXControllerRegistry.Instance.GetClass(AControllerType);
    while Assigned(LClass) do
    begin
      if LClass.ClassNameIs('TKXToolController') then
        Exit(True);
      LClass := LClass.ClassParent;
    end;
  except
    Result := False;
  end;
end;

function MenuSkillAttr(const AControllerType, AViewName: string;
  const AHelpChatAction: string): string;
begin
  if (AViewName = '') or SameText(AControllerType, 'Logout') or IsHelpChatNever(AHelpChatAction) then
    Result := ''
  else
  begin
    Result := ' data-kx-menu="' + TNetEncoding.HTML.Encode(AViewName) + '"';
    if IsToolControllerType(AControllerType) and not SameText(Trim(AHelpChatAction), 'Allowed') then
      Result := Result + ' data-kx-confirm="ask"';
  end;
end;

function GetMenuActionVerb(const AControllerType, AViewName: string): string;
begin
  if SameText(AControllerType, 'Logout') then
    // Logout ends the session: it must be a POST so a cross-site GET (a link or
    // an <img>) cannot trigger it. The canonical POST endpoint is kx/logout.
    Result := 'hx-post="kx/logout"'
  else
    Result := 'hx-get="kx/view/' + AViewName + '"';
end;

function GetIconStyle: string;
begin
  if _IconStyle = '' then
    _IconStyle := 'filled';
  Result := _IconStyle;
end;

procedure SetIconStyle(const AStyle: string);
begin
  if AStyle <> '' then
    _IconStyle := LowerCase(AStyle)
  else
    _IconStyle := 'filled';
end;

procedure SetDefaultIconSize(const ASize: string);
var
  S: string;
begin
  S := LowerCase(ASize);
  if S = 'small' then
    _DefaultIconSize := isSmall
  else if S = 'large' then
    _DefaultIconSize := isLarge
  else
    _DefaultIconSize := isMedium; // default
end;

procedure InitIconMap;
begin
  _IconMap := TDictionary<string, string>.Create;
  // Actions
  _IconMap.Add('accept', 'check_circle');
  _IconMap.Add('accept_clone', 'save_as');
  _IconMap.Add('cancel', 'cancel');
  _IconMap.Add('clear', 'clear');
  _IconMap.Add('close', 'close');
  _IconMap.Add('delete_record', 'delete');
  _IconMap.Add('dup_record', 'content_copy');
  _IconMap.Add('edit_record', 'edit');
  _IconMap.Add('new_record', 'add_circle');
  _IconMap.Add('view_record', 'visibility');
  _IconMap.Add('save', 'save');
  _IconMap.Add('save_all', 'save_as');
  _IconMap.Add('refresh', 'refresh');
  _IconMap.Add('find', 'search');
  _IconMap.Add('preview', 'visibility');
  // Navigation
  _IconMap.Add('back', 'arrow_back');
  _IconMap.Add('next', 'chevron_right');
  _IconMap.Add('previous', 'chevron_left');
  // Auth
  _IconMap.Add('login', 'login');
  _IconMap.Add('logout', 'logout');
  _IconMap.Add('password', 'vpn_key');
  _IconMap.Add('user', 'person');
  // Documents
  _IconMap.Add('excel_document', 'table_chart');
  _IconMap.Add('html_document', 'code');
  _IconMap.Add('pdf_document', 'picture_as_pdf');
  _IconMap.Add('text_document', 'description');
  _IconMap.Add('xml_document', 'integration_instructions');
  _IconMap.Add('image_jpg', 'image');
  _IconMap.Add('image_png', 'image');
  _IconMap.Add('picture', 'image');
  // Communication
  _IconMap.Add('email_go', 'email');
  // Tools & commands
  _IconMap.Add('tool_exec', 'build');
  _IconMap.Add('tool', 'handyman');
  _IconMap.Add('execute_command', 'play_circle');
  _IconMap.Add('exec_sqlcommand', 'terminal');
  _IconMap.Add('exec_storedproc', 'settings');
  // Misc
  _IconMap.Add('help', 'help');
  _IconMap.Add('www_page', 'public');
  _IconMap.Add('default_model', 'storage');
  _IconMap.Add('default_view', 'window');
  _IconMap.Add('text_signature', 'draw');
  _IconMap.Add('home', 'home');
  _IconMap.Add('settings', 'settings');
  _IconMap.Add('print', 'print');
  _IconMap.Add('project', 'view_kanban');
  _IconMap.Add('operator', 'badge');
  _IconMap.Add('people', 'group');
  _IconMap.Add('folder-open', 'folder_open');
  // Business
  _IconMap.Add('basket_put', 'shopping_bag');
  _IconMap.Add('building_edit', 'business');
  _IconMap.Add('chart_bar', 'bar_chart');
  _IconMap.Add('chart_column_bar', 'bar_chart');
  _IconMap.Add('chart_pie', 'pie_chart');
  _IconMap.Add('creditcard', 'credit_card');

  // Bootstrap Icons → MDI compatibility aliases
  // (for YAML files that already used BSI names; resolution first
  // converts hyphen→underscore, then looks up in the map)
  _IconMap.Add('check-circle', 'check_circle');
  _IconMap.Add('x-circle', 'cancel');
  _IconMap.Add('x-lg', 'close');
  _IconMap.Add('pencil-square', 'edit');
  _IconMap.Add('plus-circle', 'add_circle');
  _IconMap.Add('arrow-clockwise', 'refresh');
  _IconMap.Add('arrow-left', 'arrow_back');
  _IconMap.Add('chevron-right', 'chevron_right');
  _IconMap.Add('chevron-left', 'chevron_left');
  _IconMap.Add('chevron-up', 'expand_less');
  _IconMap.Add('chevron-down', 'expand_more');
  _IconMap.Add('chevron-double-left', 'first_page');
  _IconMap.Add('chevron-double-right', 'last_page');
  _IconMap.Add('box-arrow-in-right', 'login');
  _IconMap.Add('box-arrow-right', 'logout');
  _IconMap.Add('play-circle', 'play_circle');
  _IconMap.Add('question-circle', 'help');
  _IconMap.Add('bar-chart-line', 'bar_chart');
  _IconMap.Add('pie-chart', 'pie_chart');
  _IconMap.Add('person-badge', 'badge');
  _IconMap.Add('folder2-open', 'folder_open');
  _IconMap.Add('file-earmark-spreadsheet', 'table_chart');
  _IconMap.Add('file-earmark-code', 'code');
  _IconMap.Add('file-earmark-pdf', 'picture_as_pdf');
  _IconMap.Add('file-earmark-text', 'description');
  _IconMap.Add('file-earmark-image', 'image');
  _IconMap.Add('bag-plus', 'shopping_bag');
  _IconMap.Add('credit-card', 'credit_card');
end;

function GetIconSizeClass(ASize: TKXIconSize): string;
var
  LEffective: TKXIconSize;
begin
  if ASize = isDefault then
    LEffective := _DefaultIconSize
  else
    LEffective := ASize;
  case LEffective of
    isSmall:  Result := 'kx-icon-sm';
    isMedium: Result := 'kx-icon-md';
    isLarge:  Result := 'kx-icon-lg';
  else
    Result := 'kx-icon-md';
  end;
end;

function GetIconHTML(const AIconName: string;
  ASize: TKXIconSize = isDefault;
  const AExtraCssClass: string = ''): string;
var
  LSvgURL, LMappedName, LPngURL, LSizeClass, LClassList, LIconStyle: string;
begin
  Result := '';
  if AIconName = '' then
    Exit;

  LSizeClass := GetIconSizeClass(ASize);
  LSvgURL := '';
  LIconStyle := GetIconStyle;

  // 1. Try mapped name (Kitto legacy → MDI name)
  if _IconMap.TryGetValue(LowerCase(AIconName), LMappedName) then
    LSvgURL := TKWebApplication.Current.FindResourceURL(
      'icons/' + LIconStyle + '/' + LMappedName + '.svg');

  // 2. Try direct name with underscores (MDI native name)
  if LSvgURL = '' then
    LSvgURL := TKWebApplication.Current.FindResourceURL(
      'icons/' + LIconStyle + '/' + AIconName + '.svg');

  // 3. Try with hyphen→underscore conversion
  if (LSvgURL = '') and (Pos('-', AIconName) > 0) then
    LSvgURL := TKWebApplication.Current.FindResourceURL(
      'icons/' + LIconStyle + '/' + StringReplace(AIconName, '-', '_', [rfReplaceAll]) + '.svg');

  // 4. Try filled as universal fallback (icon may not exist in all styles)
  if (LSvgURL = '') and not SameText(LIconStyle, 'filled') then
  begin
    if _IconMap.TryGetValue(LowerCase(AIconName), LMappedName) then
      LSvgURL := TKWebApplication.Current.FindResourceURL(
        'icons/filled/' + LMappedName + '.svg');
    if LSvgURL = '' then
      LSvgURL := TKWebApplication.Current.FindResourceURL(
        'icons/filled/' + AIconName + '.svg');
    if (LSvgURL = '') and (Pos('-', AIconName) > 0) then
      LSvgURL := TKWebApplication.Current.FindResourceURL(
        'icons/filled/' + StringReplace(AIconName, '-', '_', [rfReplaceAll]) + '.svg');
  end;

  // 5. Try svg file as Application Resource
  if LSvgURL = '' then
    LSvgURL := TKWebApplication.Current.FindImageURL(AIconName, '.svg');

  if LSvgURL <> '' then
  begin
    // SVG icon: render as span with CSS mask-image (theme-adaptive)
    LClassList := 'kx-icon ' + LSizeClass;
    if AExtraCssClass <> '' then
      LClassList := LClassList + ' ' + AExtraCssClass;
    Result := '<span class="' + LClassList +
      '" style="-webkit-mask-image: url(''' + LSvgURL +
      '''); mask-image: url(''' + LSvgURL + ''')"></span>';
  end
  else
  begin
    // 6. Fall back to PNG
    LPngURL := TKWebApplication.Current.FindImageURL(AIconName, '.png');
    if LPngURL <> '' then
    begin
      LClassList := 'kx-icon-img ' + LSizeClass;
      if AExtraCssClass <> '' then
        LClassList := LClassList + ' ' + AExtraCssClass;
      Result := '<img src="' + LPngURL + '" class="' + LClassList + '" alt="">';
    end;
  end;
end;

function CallViewControllerStringMethod(const AView: TKView;
  const AMethodName: string; const ADefaultValue: string): string;
var
  LControllerClass: TClass;
  LContext: TRttiContext;
  LMethod: TRttiMethod;
  LType: string;
begin
  Assert(Assigned(AView), 'Assigned(AView)');
  Assert(AMethodName <> '', 'AMethodName <> ''''');

  Result := ADefaultValue;

  LType := AView.ControllerType;
  if LType <> '' then
  begin
    LControllerClass := TKXControllerRegistry.Instance.FindClass(LType);
    if Assigned(LControllerClass) then
    begin
      LMethod := LContext.GetType(LControllerClass).GetMethod(AMethodName);
      if Assigned(LMethod) then
        Result := LMethod.Invoke(LControllerClass, []).AsString;
    end;
  end;
end;

function GetDisplayLabelFromNode(const ANode: TKTreeViewNode; const AViews: TKViews): string;
var
  LView: TKView;
begin
  Assert(Assigned(ANode), 'Assigned(ANode)');

  LView := ANode.FindView(AViews);
  if Assigned(LView) then
  begin
    Result := _(LView.DisplayLabel);
    if Result = '' then
      // Fallback (e.g. a DataView without an explicit DisplayLabel resolves to the
      // model's plural label): translate it too, otherwise it would be shown raw
      // (untranslated) as the tab caption / data-tab-label.
      Result := _(CallViewControllerStringMethod(LView, 'GetDefaultDisplayLabel', Result));
    if Result = '' then
      Result := _(LView.ControllerType);
  end
  else
  begin
    Result := _(ANode.AsString);
    TEFMacroExpansionEngine.Instance.Expand(Result);
  end;
end;

function GetTreeViewNodeImageName(const ANode: TKTreeViewNode; const AView: TKView): string;
begin
  Assert(Assigned(ANode), 'Assigned(ANode)');
  Assert(Assigned(AView), 'Assigned(AView)');

  Result := ANode.GetString('ImageName');
  if Result = '' then
    Result := CallViewControllerStringMethod(AView, 'GetDefaultImageName', '');
end;

procedure DownloadThumbnailedStream(const AStream: TStream; const AFileName: string;
  const AThumbnailWidth, AThumbnailHeight: Integer);
{$IFDEF MSWINDOWS}
{ Paradox graphic BLOB header }

type
  TPDoxGraphicHeader = record
    Count: Word;                { Fixed at 1 }
    HType: Word;                { Fixed at $0100 }
    Size: Integer              { Size not including header }
  end;

var
  LFileExt: string;
  LBytes: TBytes;
  Size: Longint;
  Header: TBytes;
  GraphicHeader: TPDoxGraphicHeader;

  function CreateThumbnail(const AMaxWidth, AMaxHeight: Integer;
    const AImageClass: TGraphicClass): TBytes;
  var
    LImage: TGraphic;
    LScale: Extended;
    LBitmap: TBitmap;

    function GetImageBytes: TBytes;
    var
      LStream: TBytesStream;
    begin
      LStream := TBytesStream.Create;
      try
        LImage.SaveToStream(LStream);
        Result := Copy(LStream.Bytes, 0, LStream.Size);
      finally
        FreeAndNil(LStream);
      end;
    end;

  begin
    LImage := AImageClass.Create;
    try
      Size := AStream.Size;
      if Size >= SizeOf(TPDoxGraphicHeader) then
      begin
        SetLength(Header, SizeOf(TPDoxGraphicHeader));
        AStream.Read(Header, 0, Length(Header));
        Move(Header[0], GraphicHeader, SizeOf(TPDoxGraphicHeader));
        if (GraphicHeader.Count <> 1) or (GraphicHeader.HType <> $0100) or
          (GraphicHeader.Size <> Size - SizeOf(GraphicHeader)) then
          AStream.Position := 0;
      end;
      LImage.LoadFromStream(AStream);
      if (LImage.Height <= AMaxHeight) and (LImage.Width <= AMaxWidth) then
        Exit(GetImageBytes);

      if LImage.Height > LImage.Width then
        LScale := AMaxHeight / LImage.Height
      else
        LScale := AMaxWidth / LImage.Width;
      LBitmap := TBitmap.Create;
      try
        LBitmap.Width := Round(LImage.Width * LScale);
        LBitmap.Height := Round(LImage.Height * LScale);
        LBitmap.Canvas.StretchDraw(LBitmap.Canvas.ClipRect, LImage);

        LImage.Assign(LBitmap);

        Exit(GetImageBytes);
      finally
        LBitmap.Free;
      end;
    finally
      LImage.Free;
    end;
  end;
{$ENDIF}

begin
  Assert(Assigned(AStream), 'Assigned(AStream)');

  {$IFDEF MSWINDOWS}
  LFileExt := ExtractFileExt(AFileName);
  if MatchText(LFileExt, ['.jpg', '.jpeg', '.png']) then
  begin
    try
      if MatchText(LFileExt, ['.jpg', '.jpeg']) then
        LBytes := CreateThumbnail(AThumbnailWidth, AThumbnailHeight, TJPEGImage)
      else
        LBytes := CreateThumbnail(AThumbnailWidth, AThumbnailHeight, TPngImage);
    finally
      AStream.Free;
    end;
    TKWebApplication.Current.DownloadBytes(LBytes, AFileName);
  end
  else if MatchText(LFileExt, ['.bmp']) then
  begin
    try
      LBytes := CreateThumbnail(AThumbnailWidth, AThumbnailHeight, TBitmap);
    finally
      AStream.Free;
    end;
    TKWebApplication.Current.DownloadBytes(LBytes, AFileName);
  end
  else
  {$ENDIF}
    TKWebApplication.Current.DownloadStream(AStream, AFileName);
end;

initialization
  _DefaultIconSize := isMedium;
  InitIconMap;

finalization
  FreeAndNil(_IconMap);

end.
