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
///  Attribute-routed endpoints for the in-app help chat: the drawer history
///  partial, message send (enqueues the provider call on the chat runner and
///  returns the user bubble plus a pending assistant bubble), the poll endpoint
///  the client uses to fetch the assistant reply once the worker has produced it,
///  and a conversation reset, plus the two the header of the panel asks for: the
///  language switcher of the application and the conversation as a printable
///  document. Requires an authenticated user; all responses are HTML fragments
///  requested by htmx/fetch (with the X-KittoX header), so the navigation guard
///  leaves them alone and no [TKXNavigable] is needed - except the printable
///  document, which is a page opened in a tab of its own and says so.
/// </summary>
unit Kitto.Web.Handler.Chat;

{$I Kitto.Defines.inc}
{$RTTI EXPLICIT METHODS([vcPublic, vcPublished]) PROPERTIES([vcPublic, vcPublished])}

interface

uses
  Kitto.Web.Routing.Attributes,
  Kitto.Chat.AppRequest,
  Kitto.Chat.Usage;

type
  /// <summary>Serves the help-chat drawer history, message send, reply polling
  /// and conversation reset.</summary>
  [TKXPath('/kx/chat')]
  TKXChatHandler = class
  public
    /// <summary>Returns the HTML of the current user's conversation (all bubbles),
    /// or a greeting when empty. Requested when the drawer opens.</summary>
    [TKXPath('/panel')]
    [TKXGET]
    procedure HandlePanel;

    /// <summary>Accepts a user message (form fields <c>message</c> and optional
    /// <c>viewName</c>), appends it plus a pending assistant bubble, submits the
    /// provider call to the chat runner, and returns both bubbles for immediate
    /// display. The assistant bubble carries its id for polling.</summary>
    [TKXPath('/send')]
    [TKXPOST]
    procedure HandleSend;

    /// <summary>Returns the assistant bubble for the given message id. While the
    /// worker is still producing the reply the bubble is marked pending (typing
    /// indicator); once ready it carries the final text (or the error).</summary>
    [TKXPath('/poll/{MsgId}')]
    [TKXGET]
    procedure HandlePoll([TKXPathParam('MsgId')] const AMsgId: string);

    /// <summary>Asks the reply with the given id to stop and returns its bubble.
    /// Cooperative: a provider that cannot be interrupted finishes anyway, but the
    /// bubble is closed as soon as it notices, keeping what it had streamed.</summary>
    [TKXPath('/cancel/{MsgId}')]
    [TKXPOST]
    procedure HandleCancel([TKXPathParam('MsgId')] const AMsgId: string);

    /// <summary>Clears the current user's conversation and returns the greeting.</summary>
    [TKXPath('/clear')]
    [TKXPOST]
    procedure HandleClear;

    /// <summary>What the browser reports after carrying out the skills a
    /// reply asked for (field <c>results</c>: a JSON array of texts, one per
    /// call, in order). Resumes the reply and returns its bubble.</summary>
    [TKXPath('/action/{MsgId}/result')]
    [TKXPOST]
    procedure HandleActionResult([TKXPathParam('MsgId')] const AMsgId: string);

    /// <summary>
    ///  Accepts one file for the conversation of the current user and answers
    ///  with the bar of the attachments, which the panel swaps in place. A file
    ///  that is refused - a type no model reads, a limit reached - comes back
    ///  as the same bar carrying the reason, because a refusal the user cannot
    ///  read is a file that vanished.
    /// </summary>
    [TKXPath('/attach')]
    [TKXPOST]
    procedure HandleAttach;

    /// <summary>Drops one attachment and answers with the bar.</summary>
    [TKXPath('/attach/{AttId}/remove')]
    [TKXPOST]
    procedure HandleAttachRemove([TKXPathParam('AttId')] const AAttId: string);

    /// <summary>The bar as it stands: what the panel asks for when it opens,
    /// so that a reload finds the files that are still attached. The twin
    /// project had the opposite bug - the bar emptied by a reload while the
    /// files kept going out with every question.</summary>
    [TKXPath('/attachments')]
    [TKXGET]
    procedure HandleAttachments;

    /// <summary>Returns the flag dropdown of the interface languages, for the
    /// header of the panel. The chat has no language of its own: this is the
    /// switcher of the application (same endpoint, same reload), so changing it
    /// here changes the whole interface - and the language the model is told to
    /// answer in. Empty when the application ships one language only or does not
    /// let the session choose: the client then shows no flag.</summary>
    [TKXPath('/langs')]
    [TKXGET]
    procedure HandleLangs;

    /// <summary>Returns the conversation as a printable document: a page of its
    /// own, not a fragment, which the client opens in a tab and prints (where
    /// the browser also offers to save it as PDF). The questions and the
    /// answers, nothing of the application around them - a drawer of a dark
    /// theme printed is a black rectangle.</summary>
    [TKXPath('/print')]
    [TKXGET]
    [TKXNavigable]
    procedure HandlePrint;

    /// <summary>
    ///  The values of <c>new_record</c> resolved for the Add form of a view
    ///  (fields <c>view</c>, <c>values</c> and <c>profile</c>), as JSON:
    ///  <c>{"ok", "prefill", "report"}</c>. <c>prefill</c> is what the browser
    ///  passes to the form, <c>report</c> what goes back to the model. Refused
    ///  unless the assistant is offered the skill and the user may add records
    ///  to the view; the form checks the rights again when it opens.
    /// </summary>
    [TKXPath('/prefill')]
    [TKXPOST]
    procedure HandlePrefill;
    /// <summary>
    ///  read_data: the rows the browser read of a list (or the fields of an
    ///  open record), turned into what may go to the service - only the
    ///  readable columns of the view, at most Skills/ReadDataMaxRows rows -
    ///  for an assistant that has read_data and a user who may see the view.
    ///  Answers <c>{ok, text, count, columns, report}</c>: the browser asks
    ///  the user with count and columns, and sends text only if agreed.
    /// </summary>
    [TKXPath('/readdata')]
    [TKXPOST]
    procedure HandleReadData;

    /// <summary>The chat history of the conversation (HelpChat/History), as
    /// JSON: <c>title</c> of the open chat, <c>current</c>, <c>showTitle</c>,
    /// <c>items</c> (<c>id</c>, <c>title</c>, <c>updated</c>, <c>pinned</c>,
    /// <c>current</c>), the most recent first. 405 when the conversation has
    /// no history - never 403, which the page reads as a session gone.</summary>
    [TKXPath('/chats')]
    [TKXGET]
    procedure HandleChats;

    /// <summary>Field <c>id</c>: brings that chat back into the panel, the
    /// open one kept in the history; answers with the conversation, as the
    /// panel does. 404 for a chat that is not kept.</summary>
    [TKXPath('/chats/open')]
    [TKXPOST]
    procedure HandleChatsOpen;

    /// <summary>Field <c>id</c>: deletes that chat; answers with the list
    /// plus <c>cleared</c>, true when it was the open one.</summary>
    [TKXPath('/chats/delete')]
    [TKXPOST]
    procedure HandleChatsDelete;

    /// <summary>Fields <c>id</c>, <c>pinned</c> (1/0): pins or unpins that
    /// chat, kept whatever History/MaxStoredChats says; answers with the list.</summary>
    [TKXPath('/chats/pin')]
    [TKXPOST]
    procedure HandleChatsPin;

    /// <summary>Fields <c>name</c> and <c>id</c> ('' = the open chat): gives
    /// the chat that name; answers with the list. 404 when it is refused.</summary>
    [TKXPath('/chats/rename')]
    [TKXPOST]
    procedure HandleChatsRename;
  end;

/// <summary>Plain text to HTML: encodes the text and turns newlines into &lt;br&gt;.
/// Used for the user's own messages and for error texts, which are never
/// interpreted as Markdown.</summary>
function KXChatTextToHtml(const AText: string): string;

/// <summary>Markdown to a safe HTML fragment (CommonMark, then
/// <see cref="KXChatSanitizeHtml" />). Tolerant of partial input, so it also
/// renders the growing partial of a streaming reply. On any error it falls back
/// to HTML-encoded text.</summary>
function KXChatMarkdownToSafeHtml(const AMarkdown: string): string;

/// <summary>Rebuilds an HTML fragment keeping only the elements and attributes
/// a chat reply needs (text formatting, lists, tables, code, links to
/// <see cref="KXChatIsSafeUrl" /> targets). Any other tag is shown as text, no
/// event handler or style survives, images become links (nothing is fetched
/// from the address a reply names) and unbalanced tags are closed or dropped, so
/// the fragment cannot reach outside the bubble it is put in.</summary>
function KXChatSanitizeHtml(const AHtml: string): string;

/// <summary>True for URLs a chat bubble may link to: http(s), mailto, ftp(s),
/// anchors and relative paths. Anything with another scheme (javascript:,
/// data:, vbscript:, file:...) is rejected. Entity-encoded and whitespace-padded
/// schemes are normalized before the check.</summary>
function KXChatIsSafeUrl(const AUrl: string): Boolean;

/// <summary>Rewrites every href/src attribute of an HTML fragment whose URL is
/// not <see cref="KXChatIsSafeUrl" /> to "#" (the original is dropped). The
/// Markdown library escapes active elements but not dangerous link targets.</summary>
function KXChatSanitizeUrls(const AHtml: string): string;

/// <summary>
///  Sends a request of the application (<see cref="TKXChatAppRequest" />) for
///  the user of the current session, and returns the HTML that, added to the
///  page, opens the chat on that assistant and follows the reply (the answer
///  of a tool: see the AskAssistant tool). The assistant is the request's,
///  or the one of its view when it names none; one the user may not talk to
///  is refused. Raises EKXChatAppRequest when the request cannot be sent.
/// </summary>
function KXChatAskFromApplication(const ARequest: TKXChatAppRequest): string;

/// <summary>
///  <see cref="KXChatAskForData" /> for the user of the current session, in
///  its language: the answer, JSON matching ASchema, without the panel. The
///  assistant is chosen and checked as in KXChatAskFromApplication. Raises
///  EKXChatAppRequest with a message the user may be shown.
/// </summary>
function KXChatAskForDataFromApplication(const ARequest: TKXChatAppRequest;
  const ASchema: string; const ATimeoutSeconds: Integer = 180): string;

implementation

uses
  System.SysUtils,
  System.Classes,
  EF.Logger,
  System.StrUtils,
  System.NetEncoding,
  System.RegularExpressions,
  System.JSON,
  System.SyncObjs,
  System.DateUtils,
  System.Generics.Collections,
  EF.Tree,
  EF.Localization,
  Kitto.Auth,
  Kitto.Metadata,
  Kitto.Config,
  Kitto.Web.Request,
  Kitto.Web.Response,
  Kitto.Metadata.Views,
  Kitto.Metadata.DataView,
  Kitto.Web.Session,
  Kitto.Chat.Attachments,
  Kitto.Chat.History,
  Kitto.Html.LanguageSwitcher,
  Kitto.AccessControl,
  Kitto.Chat.Provider,
  Kitto.Chat.Runner,
  Kitto.Chat.Screen,
  Kitto.Chat.Prefill,
  Kitto.Web.Routing.Registry,
  Kitto.Web.Routing.Filters,
  Kitto.Web.Application,
  Kitto.MarkdownProcessor,
  Kitto.MarkdownUtils;

function RoleToClass(const ARole: TKXChatRole): string;
begin
  case ARole of
    crUser:      Result := 'user';
    crAssistant: Result := 'assistant';
  else
    Result := 'system';
  end;
end;

// Plain-text -> safe HTML: encode, then turn newlines into <br>.
function KXChatTextToHtml(const AText: string): string;
begin
  Result := TNetEncoding.HTML.Encode(AText);
  Result := StringReplace(Result, #13#10, '<br>', [rfReplaceAll]);
  Result := StringReplace(Result, #10, '<br>', [rfReplaceAll]);
  Result := StringReplace(Result, #13, '<br>', [rfReplaceAll]);
end;

function KXChatIsSafeUrl(const AUrl: string): Boolean;
var
  LUrl: string;
  C: Char;
  LColon, LSlash: Integer;
begin
  // Normalize what a browser would tolerate before looking at the scheme:
  // entities (java&#115;cript:), control characters and spaces (java\tscript:).
  LUrl := '';
  for C in TNetEncoding.HTML.Decode(AUrl) do
    if Ord(C) > 32 then
      LUrl := LUrl + C;
  if LUrl = '' then
    Exit(True); // empty: harmless
  LUrl := LUrl.ToLower;
  if LUrl.StartsWith('#') or LUrl.StartsWith('/') or LUrl.StartsWith('./') or LUrl.StartsWith('../') then
    Exit(True);
  if LUrl.StartsWith('http://') or LUrl.StartsWith('https://') or LUrl.StartsWith('mailto:') or
     LUrl.StartsWith('ftp://') or LUrl.StartsWith('ftps://') then
    Exit(True);
  // No scheme at all (no ':' before the first '/', '?' or '#'): a relative path.
  LColon := LUrl.IndexOf(':');
  if LColon < 0 then
    Exit(True);
  LSlash := LUrl.IndexOfAny(['/', '?', '#']);
  Result := (LSlash >= 0) and (LSlash < LColon);
end;

type
  // TMatchEvaluator is a method pointer ("of object"), hence the tiny holder.
  TKXUrlAttributeSanitizer = class
    function Evaluate(const AMatch: TMatch): string;
  end;

function TKXUrlAttributeSanitizer.Evaluate(const AMatch: TMatch): string;
var
  LQuoted, LUrl: string;
begin
  // Group 2 is the quoted value, whichever quote was used: strip the delimiters
  // (the optional inner groups are not reliable across RTL versions).
  LQuoted := AMatch.Groups[2].Value;
  LUrl := LQuoted.Substring(1, LQuoted.Length - 2);
  if KXChatIsSafeUrl(LUrl) then
    Result := AMatch.Value
  else
    Result := AMatch.Groups[1].Value + '"#"';
end;

function KXChatSanitizeUrls(const AHtml: string): string;
var
  LSanitizer: TKXUrlAttributeSanitizer;
begin
  // (href|src) = "..." or '...': the value is checked, never rewritten in
  // place; an unsafe target becomes a harmless anchor.
  LSanitizer := TKXUrlAttributeSanitizer.Create;
  try
    Result := TRegEx.Replace(AHtml, '(\b(?:href|src)\s*=\s*)("[^"]*"|''[^'']*'')',
      LSanitizer.Evaluate, [roIgnoreCase]);
  finally
    LSanitizer.Free;
  end;
end;

// --- Allowlist filter of the rendered fragment --------------------------------
//
// The Markdown library passes inline HTML through: its safe mode only escapes a
// handful of elements, so <img onerror=...>, <a href=javascript:...> without
// quotes or an attribute smuggled through the info string of a code fence used
// to reach the page as live markup. The fragment is therefore rebuilt here:
// only the elements below survive, each with the few attributes listed for it,
// every value re-quoted and re-encoded; anything else is shown as the text it
// was written as. Images are never loaded (a remote image is a request to a
// third party that the reply itself can address): they become plain links.

const
  KX_CHAT_HTML_SPACE = [' ', #9, #10, #12, #13];
  // Space-delimited so that a name is looked up with Pos.
  KX_CHAT_HTML_TAGS =
    ' p br hr strong b em i u s del ins mark sub sup code pre blockquote ul ol li' +
    ' h1 h2 h3 h4 h5 h6 table thead tbody tfoot tr th td caption a abbr div span' +
    ' kbd dl dt dd ';
  KX_CHAT_HTML_VOID_TAGS = ' br hr ';
  KX_CHAT_MATH_IMAGE = 'https://latex.codecogs.com/';

function KXChatHtmlAttr(const AName, AValue: string): string;
begin
  Result := ' ' + AName + '="' + TNetEncoding.HTML.Encode(AValue) + '"';
end;

// The href of a link of a reply, and where it opens: in a new tab, so that
// following it does not take the user out of the application; an address
// handled by the system (mailto:, tel:) or one that goes nowhere stays put.
function KXChatLinkAttrs(const AHref: string): string;
begin
  Result := KXChatHtmlAttr('href', AHref);
  if (AHref <> '') and not StartsText('#', AHref) and not StartsText('mailto:', AHref)
    and not StartsText('tel:', AHref) then
    Result := Result + ' target="_blank" rel="noopener noreferrer"';
end;

// Reads the tag starting at AHtml[APos] ('<'). False when what follows is not
// a complete tag, in which case the '<' is just text. Attribute names are
// lowercased and stored as name=value (raw value, entities not decoded); of a
// repeated attribute the first one counts, as in a browser.
function KXChatReadHtmlTag(const AHtml: string; const APos: Integer;
  out AEnd: Integer; out AName: string; out AClosing: Boolean;
  const AAttrs: TStrings): Boolean;
var
  I, N, LStart: Integer;
  LAttr, LValue: string;
  LQuote: Char;
begin
  Result := False;
  N := Length(AHtml);
  I := APos + 1;
  AClosing := (I <= N) and (AHtml[I] = '/');
  if AClosing then
    Inc(I);
  LStart := I;
  while (I <= N) and CharInSet(AHtml[I], ['A'..'Z', 'a'..'z', '0'..'9']) do
    Inc(I);
  if (I = LStart) or CharInSet(AHtml[LStart], ['0'..'9']) then
    Exit;
  AName := LowerCase(Copy(AHtml, LStart, I - LStart));
  if (I > N) or not CharInSet(AHtml[I], KX_CHAT_HTML_SPACE + ['/', '>']) then
    Exit;
  while True do
  begin
    while (I <= N) and CharInSet(AHtml[I], KX_CHAT_HTML_SPACE + ['/']) do
      Inc(I);
    if I > N then
      Exit;
    if AHtml[I] = '>' then
    begin
      AEnd := I;
      Exit(True);
    end;
    LStart := I;
    Inc(I); // a leading '=' belongs to the name
    while (I <= N) and not CharInSet(AHtml[I], KX_CHAT_HTML_SPACE + ['/', '>', '=']) do
      Inc(I);
    LAttr := LowerCase(Copy(AHtml, LStart, I - LStart));
    while (I <= N) and CharInSet(AHtml[I], KX_CHAT_HTML_SPACE) do
      Inc(I);
    LValue := '';
    if (I <= N) and (AHtml[I] = '=') then
    begin
      Inc(I);
      while (I <= N) and CharInSet(AHtml[I], KX_CHAT_HTML_SPACE) do
        Inc(I);
      if I > N then
        Exit;
      if CharInSet(AHtml[I], ['"', '''']) then
      begin
        LQuote := AHtml[I];
        LStart := I + 1;
        I := PosEx(LQuote, AHtml, LStart);
        if I = 0 then
          Exit;
        LValue := Copy(AHtml, LStart, I - LStart);
        Inc(I);
      end
      else
      begin
        LStart := I;
        while (I <= N) and not CharInSet(AHtml[I], KX_CHAT_HTML_SPACE + ['>']) do
          Inc(I);
        LValue := Copy(AHtml, LStart, I - LStart);
      end;
    end;
    if AAttrs.IndexOfName(LAttr) < 0 then
      AAttrs.Add(LAttr + '=' + LValue);
  end;
end;

// The attributes an allowed element keeps, each checked against what it may
// hold. No "style" (only the text-align the table cells need), no "class"
// outside a code block, no id, and of course no event handler.
function KXChatAllowedHtmlAttrs(const AName: string; const AAttrs: TStrings): string;
var
  LValue: string;

  function Has(const AAttr: string): Boolean;
  begin
    Result := AAttrs.IndexOfName(AAttr) >= 0;
    if Result then
      LValue := Trim(TNetEncoding.HTML.Decode(AAttrs.Values[AAttr]))
    else
      LValue := '';
  end;

  function IsNumber: Boolean;
  begin
    Result := TRegEx.IsMatch(LValue, '^[0-9]{1,6}$');
  end;

begin
  Result := '';
  if AName = 'a' then
  begin
    if Has('href') then
    begin
      // A link the reply may not point to keeps its text and goes nowhere.
      if not KXChatIsSafeUrl(LValue) then
        LValue := '#';
      Result := Result + KXChatLinkAttrs(LValue);
    end;
  end;
  if ((AName = 'a') or (AName = 'abbr')) and Has('title') then
    Result := Result + KXChatHtmlAttr('title', LValue);
  if (AName = 'code') and Has('class') and
     TRegEx.IsMatch(LValue, '^[A-Za-z0-9_+#. -]{1,60}$') then
    Result := Result + KXChatHtmlAttr('class', LValue);
  if (AName = 'ol') and Has('start') and IsNumber then
    Result := Result + KXChatHtmlAttr('start', LValue);
  if (AName = 'td') or (AName = 'th') then
  begin
    if Has('colspan') and IsNumber then
      Result := Result + KXChatHtmlAttr('colspan', LValue);
    if Has('rowspan') and IsNumber then
      Result := Result + KXChatHtmlAttr('rowspan', LValue);
  end;
  if (AName = 'td') or (AName = 'th') or (AName = 'p') or (AName = 'div') then
  begin
    if Has('align') and MatchText(LValue, ['left', 'right', 'center']) then
      Result := Result + KXChatHtmlAttr('align', LowerCase(LValue))
    else if Has('style') and
       TRegEx.IsMatch(LValue, '^text-align:\s*(left|right|center);?$', [roIgnoreCase]) then
      Result := Result + KXChatHtmlAttr('style', LowerCase(LValue));
  end;
end;

// What an <img> becomes: never an image. A formula the library turned into a
// request to an equation service goes back to the text it was ("$10 and $12"
// is a price list far more often than a formula); any other picture is a link
// to its address, or just its description when the address is not acceptable.
function KXChatImageAsText(const AAttrs: TStrings): string;
var
  LSrc, LAlt: string;
begin
  LSrc := Trim(TNetEncoding.HTML.Decode(AAttrs.Values['src']));
  LAlt := TNetEncoding.HTML.Decode(AAttrs.Values['alt']);
  if StartsText(KX_CHAT_MATH_IMAGE, LSrc) then
    Exit(TNetEncoding.HTML.Encode('$' + TrimRight(LAlt) + '$'));
  if Trim(LAlt) = '' then
    LAlt := LSrc;
  if (LSrc <> '') and KXChatIsSafeUrl(LSrc) then
    Result := '<a' + KXChatLinkAttrs(LSrc) + '>' + TNetEncoding.HTML.Encode(LAlt) + '</a>'
  else
    Result := TNetEncoding.HTML.Encode(LAlt);
end;

function KXChatSanitizeHtml(const AHtml: string): string;
var
  LOut: TStringBuilder;
  LOpen, LAttrs: TStringList;
  I, N, LEnd, LIndex: Integer;
  LName: string;
  LClosing: Boolean;
begin
  LOpen := nil;
  LAttrs := nil;
  LOut := TStringBuilder.Create;
  try
    LOpen := TStringList.Create;
    LAttrs := TStringList.Create;
    N := Length(AHtml);
    I := 1;
    while I <= N do
    begin
      if AHtml[I] = '>' then
        LOut.Append('&gt;')
      else if AHtml[I] <> '<' then
        LOut.Append(AHtml[I])
      else
      begin
        LAttrs.Clear;
        if not KXChatReadHtmlTag(AHtml, I, LEnd, LName, LClosing, LAttrs) then
          LOut.Append('&lt;')
        else
        begin
          if (LName = 'img') and not LClosing then
            LOut.Append(KXChatImageAsText(LAttrs))
          else if (LName = 'input') and not LClosing and
             SameText(Trim(LAttrs.Values['type']), 'checkbox') then
            // The box of a task list: always inert.
            LOut.Append('<input type="checkbox" disabled' +
              IfThen(LAttrs.IndexOfName('checked') >= 0, ' checked', '') + '>')
          else if Pos(' ' + LName + ' ', KX_CHAT_HTML_TAGS) = 0 then
            // Not an element of a reply: shown as it was written.
            LOut.Append(TNetEncoding.HTML.Encode(Copy(AHtml, I, LEnd - I + 1)))
          else if Pos(' ' + LName + ' ', KX_CHAT_HTML_VOID_TAGS) > 0 then
            LOut.Append('<' + LName + '>')
          else if not LClosing then
          begin
            LOut.Append('<' + LName + KXChatAllowedHtmlAttrs(LName, LAttrs) + '>');
            LOpen.Add(LName);
          end
          else
          begin
            // A closing tag closes what the fragment itself opened, and nothing
            // else: unmatched, it would close the bubble the fragment sits in.
            LIndex := LOpen.Count - 1;
            while (LIndex >= 0) and (LOpen[LIndex] <> LName) do
              Dec(LIndex);
            if LIndex >= 0 then
              while LOpen.Count > LIndex do
              begin
                LOut.Append('</' + LOpen[LOpen.Count - 1] + '>');
                LOpen.Delete(LOpen.Count - 1);
              end;
          end;
          I := LEnd;
        end;
      end;
      Inc(I);
    end;
    while LOpen.Count > 0 do
    begin
      LOut.Append('</' + LOpen[LOpen.Count - 1] + '>');
      LOpen.Delete(LOpen.Count - 1);
    end;
    Result := LOut.ToString;
  finally
    LAttrs.Free;
    LOpen.Free;
    LOut.Free;
  end;
end;

// Renders the assistant's Markdown reply to a safe HTML fragment using Ethea's
// MarkdownProcessor (vendored under Source\ThirdParty\MarkdownProcessor):
// CommonMark dialect in safe mode (AllowUnsafe = False). Safe mode is not
// enough on its own: it escapes a few elements (script, iframe, object...) and
// lets every other inline tag through with its attributes, and it does not
// restrict link targets. What makes the fragment safe is KXChatSanitizeHtml,
// which rebuilds it from an allowlist of elements and attributes. Tolerant of
// partial input, so it also renders the growing partial while a streaming
// provider is still producing the reply. On any error it falls back to plain
// HTML-encoded text.
function KXChatMarkdownToSafeHtml(const AMarkdown: string): string;
var
  LProcessor: TMarkdownProcessor;
begin
  if Trim(AMarkdown) = '' then
    Exit('');
  try
    LProcessor := TMarkdownProcessor.CreateDialect(mdCommonMark);
    try
      LProcessor.AllowUnsafe := False;
      Result := KXChatSanitizeHtml(LProcessor.Process(AMarkdown));
    finally
      LProcessor.Free;
    end;
  except
    on E: Exception do
      Result := KXChatTextToHtml(AMarkdown);
  end;
end;

// Renders one message as a chat bubble. A pending assistant message shows a
// typing indicator instead of text; an error message gets the error class.
function RenderBubble(const AMessage: TKXChatMessage): string;
var
  LExtra, LBody: string;
begin
  LExtra := '';
  if AMessage.Pending then
  begin
    // The client keeps polling while data-pending is set. A streaming provider
    // fills Content token by token: show the partial reply (same restricted
    // markdown as the final bubble) once there is any text, otherwise the
    // typing indicator.
    LExtra := ' data-pending="1"';
    // Waiting for the browser to carry out a skill: the panel reads what to do
    // from here, and asks the user first when it says so.
    if AMessage.Action <> '' then
      LExtra := LExtra + ' data-action="' + TNetEncoding.HTML.Encode(AMessage.Action) + '"';
    if AMessage.Content <> '' then
      LBody := KXChatMarkdownToSafeHtml(AMessage.Content)
    // Waiting for the user, not writing: no typing dots above the card.
    else if AMessage.Action <> '' then
      LBody := ''
    else
      LBody := '<span class="kx-chat-typing"><span></span><span></span><span></span></span>';
  end
  else if AMessage.IsError then
  begin
    LExtra := ' data-error="1"';
    LBody := KXChatTextToHtml(AMessage.Content);
  end
  else if AMessage.Role = crAssistant then
    // Completed assistant reply: render its Markdown as safe HTML.
    LBody := KXChatMarkdownToSafeHtml(AMessage.Content)
  else
    LBody := KXChatTextToHtml(AMessage.Content);

  Result :=
    '<div class="kx-chat-msg kx-chat-' + RoleToClass(AMessage.Role) +
      IfThen(AMessage.IsError, ' kx-chat-msg-error', '') + '"' +
      ' data-msgid="' + AMessage.Id + '"' + LExtra + '>' +
      '<div class="kx-chat-bubble">' + LBody + '</div>' +
    '</div>';
end;

// Who the conversation of this request belongs to: the user who logged in.
// Where nobody logs in (Auth: Null, every visitor is "PUBLIC") it is the
// session, or all the visitors would read and write one conversation, send
// each other's attachments and empty each other's chat.
// Whether the user may reach AView in AMode. Not IsViewAccessGranted of the
// application: that one also sets 404 on the response, which is right for the
// endpoint of a view and wrong here, where the refusal is a sentence in the
// body for the model - the client throws the body of a 404 away, and on send
// proposes to try again a question that was in fact recorded.
function ChatMaySee(const AView: TKView; const AMode: string): Boolean;
begin
  Result := Assigned(AView) and AView.IsAccessGranted(AMode);
end;

// A field of the request the browser fills from what is on the screen (the
// catalog of the skills, the rows of a list, the results of the actions), ''
// when it is longer than anything the page could have sent. What reaches the
// model is cut elsewhere, field by field; this is for what would otherwise be
// parsed whole first: megabytes of JSON written by hand, not by the panel.
function ChatScreenField(const AFields: TStrings; const AName: string;
  const AMaxChars: Integer): string;
begin
  Result := AFields.Values[AName];
  if Length(Result) > AMaxChars then
  begin
    TEFLogger.Instance.LogFmt('Help Chat: field "%s" of %d characters ignored (the limit is %d)',
      [AName, Length(Result), AMaxChars], TEFLogger.LOG_LOW);
    Result := '';
  end;
end;

function ChatUser: string;
begin
  Result := TKAuthenticator.Current.UserName;
  if (TKAuthenticator.Current is TKNullAuthenticator) or (Trim(Result) = '') then
    Result := KXChatAnonymousUser(TKWebSession.Current.SessionId)
  else
    // A session that chose a database of its own (one per customer): the same
    // name in two databases is two people, with their own conversations,
    // history and counts; the worker works on that database.
    Result := KXChatQualifiedUser(Result, TKWebSession.Current.DatabaseName);
end;

// The home view of the current user, nil when it cannot be told (no
// application or session on this thread): the root assistant then answers.
function HomeViewOfUser: TKView;
begin
  try
    if Assigned(TKWebApplication.Current) and Assigned(TKWebSession.Current) then
      Result := TKWebApplication.Current.GetHomeView
    else
      Result := nil;
  except
    Result := nil;
  end;
end;

// The profile a view declares with its HelpChatProfile node, if it is one the
// application declares: a typo in a view must not take the help away.
function DeclaredProfileOfView(const AView: TKView): string;
begin
  Result := '';
  if Assigned(AView) then
    // As the configuration spells it, whatever the view wrote: the name enters
    // the key of the conversation.
    Result := KXChatCanonicalProfile(Trim(AView.GetString('HelpChatProfile')));
end;

// The assistant of the user's home view: the one that answers wherever no
// screen says otherwise. An application with a home per role (staff and
// customers) gives each role its assistant by declaring it on the home alone.
function HomeProfile: string;
begin
  Result := DeclaredProfileOfView(HomeViewOfUser);
end;

var
  // Which views declare which profile (profile in upper case -> view names),
  // built once per generation of the metadata: reading every view on each
  // request would load the whole catalog every time.
  GProfileViews: TDictionary<string, TArray<string>>;
  GProfileViewsGeneration: Integer;
  GProfileViewsLock: TCriticalSection;

function ViewsDeclaringProfile(const AProfile: string): TArray<string>;
var
  I: Integer;
  LView: TKView;
  LProfile, LKey: string;
  LNames: TArray<string>;
begin
  GProfileViewsLock.Enter;
  try
    if GProfileViewsGeneration <> _KMetadataCacheGeneration then
    begin
      GProfileViews.Clear;
      for I := 0 to TKConfig.Instance.Views.ViewCount - 1 do
      begin
        LView := nil;
        try
          LView := TKConfig.Instance.Views[I];
          LProfile := DeclaredProfileOfView(LView);
        except
          // A view that does not load declares nothing; opening it says why.
          LProfile := '';
        end;
        if (LProfile = '') or not Assigned(LView) then
          Continue;
        LKey := UpperCase(LProfile);
        if not GProfileViews.TryGetValue(LKey, LNames) then
          LNames := nil;
        GProfileViews.AddOrSetValue(LKey, LNames + [LView.PersistentName]);
      end;
      GProfileViewsGeneration := _KMetadataCacheGeneration;
    end;
    if not GProfileViews.TryGetValue(UpperCase(AProfile), Result) then
      Result := nil;
  finally
    GProfileViewsLock.Leave;
  end;
end;

// True when the user may talk to the assistant AProfile ('' is the one at the
// root): the one of the home view, or one declared by a view the user may see.
// The root is the home's only: a user whose home names an assistant never gets
// the root one, whatever the request says.
function IsProfileAllowed(const AProfile: string): Boolean;
var
  LName: string;
  LView: TKView;
begin
  if SameText(AProfile, HomeProfile) then
    Exit(True);
  if AProfile = '' then
    Exit(False);
  for LName in ViewsDeclaringProfile(AProfile) do
  begin
    LView := TKConfig.Instance.Views.FindView(LName);
    if Assigned(LView) and LView.IsAccessGranted(ACM_VIEW) then
      Exit(True);
  end;
  Result := False;
end;

// Which assistant answers a chat opened from AViewName: the one the view
// declares with HelpChatProfile, otherwise the one of the user's home view -
// which in an application with one assistant is the one at the root.
//
// With no screen open (AViewName empty: the user is on the home page, e.g. the
// tile menu of a phone) the home view decides.
//
// The client says which screen it is on, and what that screen means is decided
// here: a view the user may not see does not count, so naming another role's
// screen does not buy that role's assistant.
function ProfileOfView(const AViewName: string): string;
var
  LView: TKView;
begin
  LView := nil;
  if AViewName <> '' then
    LView := TKConfig.Instance.Views.FindView(AViewName);
  if Assigned(LView) and not LView.IsAccessGranted(ACM_VIEW) then
    LView := nil;
  Result := DeclaredProfileOfView(LView);
  if Result = '' then
    Result := HomeProfile;
end;

// The assistant the panel says it is talking to. It comes back from the client,
// which got it from the panel endpoint, because the screen may well have
// changed since - and a reply must not get lost because the user clicked
// another tab while it was being written.
//
// It is not taken on trust: a profile decides what the assistant may tell the
// service (DataAccess), which skills it has and which actions of the
// application it is offered. One the user is not entitled to - not the home's,
// not declared by a view the user may see - becomes the home's.
function RequestedProfile: string;
begin
  // The name as the configuration spells it, not as the request does: the
  // profile is part of the key of the conversation, and "SALES", "sales" and
  // "Sales" would otherwise be three conversations, with three quotas.
  Result := KXChatCanonicalProfile(Trim(TKWebRequest.Current.GetField('profile')));
  if not IsProfileAllowed(Result) then
    Result := HomeProfile;
end;

// The identity of the assistant, for the header of the panel: it travels with
// the conversation and not with the page, because the page is loaded once and
// the assistant depends on where the chat was opened from.
// The models the panel offers for an assistant, as the JSON the menu is built
// from: name, provider, model id and icon. Never the endpoint nor the key, which
// stay on the server. Empty when there is nothing to choose (fewer than two).
function ModelsJson(const AProfile: string): string;
var
  LModels: TArray<TKXChatModelEntry>;
  LArray: TJSONArray;
  LItem: TJSONObject;
  I: Integer;
begin
  LModels := KXChatOfferedModels(AProfile);
  if Length(LModels) < 2 then
    Exit('');
  LArray := TJSONArray.Create;
  try
    for I := 0 to High(LModels) do
    begin
      LItem := TJSONObject.Create;
      LItem.AddPair('name', LModels[I].Name);
      LItem.AddPair('provider', LModels[I].Provider);
      LItem.AddPair('model', LModels[I].Model);
      LItem.AddPair('icon', KXChatModelIcon(LModels[I]));
      LArray.AddElement(LItem);
    end;
    Result := LArray.ToJSON;
  finally
    LArray.Free;
  end;
end;

function IdentityHtml(const AProfile: string): string;
var
  LModels, LSkills, LPlaceholder: string;
  LDef: TKXChatToolDef;
  LSole: TKXChatModelEntry;
begin
  Result := '<span class="kx-chat-ident" hidden data-profile="' +
    TNetEncoding.HTML.Encode(AProfile) + '" data-name="' +
    TNetEncoding.HTML.Encode(KXChatPromptField(
      KXChatSetting(AProfile, 'AssistantName', _('Help')))) + '" data-icon="' +
    TNetEncoding.HTML.Encode(KXChatAssistantIcon(AProfile)) + '"';
  // The hint of the question box: HelpChat/Placeholder (or the profile's),
  // translated like the other texts of the application; empty, the default.
  // The chat history, and where the title of the open chat goes.
  if TKXChatHistoryService.Instance.Available(ChatUser, AProfile) then
    Result := Result + ' data-history="' +
      TNetEncoding.HTML.Encode(TKXChatHistoryService.ShowTitle(AProfile)) + '"';
  LPlaceholder := Trim(KXChatSetting(AProfile, 'Placeholder', ''));
  if LPlaceholder <> '' then
    Result := Result + ' data-placeholder="' + TNetEncoding.HTML.Encode(_(LPlaceholder)) + '"';
  // The menu of the models travels with the identity: it belongs to the
  // assistant, and a profile may offer fewer of them than the root.
  LModels := ModelsJson(AProfile);
  if LModels <> '' then
    // The user too: the browser remembers the choice per user, and two users
    // may well share a browser.
    Result := Result + ' data-models="' + TNetEncoding.HTML.Encode(LModels) +
      '" data-model-default="' + TNetEncoding.HTML.Encode(KXChatDefaultModelName(AProfile)) +
      '" data-user="' + TNetEncoding.HTML.Encode(ChatUser) + '"'
  else
  begin
    // Nothing to choose: the panel still shows what is answering, as a badge,
    // when its icon is known (a stub or a docsearch has none, and no badge).
    LSole := KXChatSoleModel(AProfile);
    if KXChatModelIcon(LSole) <> '' then
      Result := Result + ' data-model-icon="' + TNetEncoding.HTML.Encode(KXChatModelIcon(LSole)) +
        '" data-model-label="' + TNetEncoding.HTML.Encode(
          IfThen(LSole.Name <> '', LSole.Name, LSole.Provider) +
          IfThen(LSole.Model <> '', ' ' + #$00B7 + ' ' + LSole.Model)) + '"';
  end;
  // Which skills are on: the browser collects what they can reach (the menu
  // items) only when one of them needs it.
  LSkills := '';
  for LDef in KXChatSkillTools(AProfile) do
    LSkills := LSkills + IfThen(LSkills <> '', ',') + LDef.Name;
  if LSkills <> '' then
    Result := Result + ' data-skills="' + TNetEncoding.HTML.Encode(LSkills) + '"';
  // The paper clip of this assistant: a profile may refuse files that another
  // one, or the root, accepts.
  Result := Result + ' data-attach="' + IfThen(KXChatAttachmentsEnabled(AProfile), '1', '0') + '"';
  Result := Result + '></span>';
end;

// The bar of the attachments: one chip per file, with its name, its size and
// the button that drops it, plus the reason of a refusal when there is one.
// Empty - no element at all - when there is nothing to show: the stylesheet
// hides an empty bar, so the composer does not grow a blank strip.
function RenderAttachmentBar(const AUser, AError: string): string;
var
  LItems: TArray<TKXChatAttachment>;
  LSb: TStringBuilder;
  I: Integer;
begin
  LItems := TKXChatAttachments.Instance.ItemsOf(AUser);
  if (Length(LItems) = 0) and (AError = '') then
    Exit('');

  LSb := TStringBuilder.Create;
  try
    for I := Low(LItems) to High(LItems) do
    begin
      LSb.Append('<span class="kx-chat-att" data-id="')
        .Append(TNetEncoding.HTML.Encode(LItems[I].Id)).Append('">');
      LSb.Append('<span class="kx-chat-att-name" title="')
        .Append(TNetEncoding.HTML.Encode(LItems[I].FileName)).Append('">')
        .Append(TNetEncoding.HTML.Encode(LItems[I].FileName)).Append('</span>');
      LSb.Append('<span class="kx-chat-att-size">')
        .Append(TNetEncoding.HTML.Encode(KXChatFormatSize(LItems[I].OriginalSize))).Append('</span>');
      LSb.Append('<button type="button" class="kx-chat-att-del" data-id="')
        .Append(TNetEncoding.HTML.Encode(LItems[I].Id)).Append('" title="')
        .Append(TNetEncoding.HTML.Encode(_('Remove'))).Append('">&times;</button>');
      LSb.Append('</span>');
    end;
    if AError <> '' then
      LSb.Append('<span class="kx-chat-att-error">')
        .Append(TNetEncoding.HTML.Encode(AError)).Append('</span>');
    Result := LSb.ToString;
  finally
    LSb.Free;
  end;
end;

function GreetingHtml(const AProfile: string): string;
var
  LGreeting: string;
begin
  // NB: keep the literal here (not KX_HELPCHAT_DEF_GREETING) so dxgettext can
  // extract it for translation. The constant carries the same text and is used
  // by the config class, the [YamlNode] default and the KIDE frame.
  LGreeting := KXChatSetting(AProfile, 'Greeting',
    _('Hi! Ask me anything about how to use the application.'));
  Result :=
    '<div class="kx-chat-msg kx-chat-assistant kx-chat-greeting">' +
      '<div class="kx-chat-bubble">' + KXChatTextToHtml(LGreeting) + '</div>' +
    '</div>';
end;

function RenderHistory(const AKey, AProfile: string): string;
var
  LMessages: TArray<TKXChatMessage>;
  LMessage: TKXChatMessage;
begin
  LMessages := TKXChatStore.Instance.GetMessages(AKey);
  if Length(LMessages) = 0 then
    Exit(GreetingHtml(AProfile));
  Result := '';
  for LMessage in LMessages do
    Result := Result + RenderBubble(LMessage);
end;

procedure WritePartial(const AHtml: string);
begin
  TKWebResponse.Current.Items.Clear;
  TKWebResponse.Current.Items.AddHTML(AHtml);
  TKWebResponse.Current.ContentType := 'text/html; charset=utf-8';
end;

// --- the printable document -------------------------------------------------
// Not the panel: a document. It knows nothing of bubbles, of the theme of the
// application or of its stylesheet - it carries its own, black on white, and
// stands on its own with no resource to fetch. The browser prints it, and from
// the same dialog saves it as PDF.
const
  PRINT_CSS =
    'html,body{margin:0;padding:0;background:#fff;color:#1a1a1a}' +
    'body{font-family:"Segoe UI","Segoe UI Variable",system-ui,-apple-system,sans-serif;' +
      'font-size:10.5pt;line-height:1.55;padding:18mm 16mm}' +
    '.kx-doc-head{border-bottom:1.5pt solid #555;padding-bottom:6pt;margin-bottom:14pt}' +
    '.kx-doc-head h1{margin:0;font-size:18pt;line-height:1.25}' +
    '.kx-doc-meta{margin-top:3pt;font-size:8.5pt;color:#5c6660}' +
    '.kx-doc-turn{margin:0 0 12pt 0;page-break-inside:avoid}' +
    '.kx-doc-who{margin:0 0 2pt 0;font-size:9pt;font-weight:600;color:#444;' +
      'text-transform:uppercase;letter-spacing:.04em}' +
    '.kx-doc-text{margin:0;padding-left:8pt;border-left:2pt solid #ddd}' +
    '.kx-doc-text > :first-child{margin-top:0}' +
    '.kx-doc-text > :last-child{margin-bottom:0}' +
    '.kx-doc-text p{margin:.35em 0}' +
    '.kx-doc-text ul,.kx-doc-text ol{margin:.3em 0;padding-left:1.5em}' +
    '.kx-doc-text code{font-family:ui-monospace,Consolas,monospace;font-size:.92em}' +
    '.kx-doc-text pre{padding:6pt 8pt;background:#f4f4f4;border-radius:3pt;' +
      'white-space:pre-wrap;word-wrap:break-word}' +
    '.kx-doc-text table{border-collapse:collapse;margin:.4em 0}' +
    '.kx-doc-text th,.kx-doc-text td{border:.5pt solid #bbb;padding:3pt 6pt;' +
      'font-size:9.5pt;text-align:left}' +
    '.kx-doc-text a{color:#1a4f8a}' +
    '.kx-doc-empty{color:#777;font-style:italic}' +
    '@media print{body{padding:0}a{text-decoration:none}}';

// One turn of the conversation. The pending reply and the errors are left out:
// a document records what was said, not what was being written.
function PrintableTurn(const AMessage: TKXChatMessage; const AUserLabel, AAssistantLabel: string): string;
var
  LWho, LBody: string;
begin
  if AMessage.Pending or AMessage.IsError or (Trim(AMessage.Content) = '') then
    Exit('');
  if AMessage.Role = crUser then
  begin
    LWho := AUserLabel;
    LBody := KXChatTextToHtml(AMessage.Content);
  end
  else
  begin
    LWho := AAssistantLabel;
    LBody := KXChatMarkdownToSafeHtml(AMessage.Content);
  end;
  Result :=
    '<section class="kx-doc-turn">' +
      '<p class="kx-doc-who">' + TNetEncoding.HTML.Encode(LWho) + '</p>' +
      '<div class="kx-doc-text">' + LBody + '</div>' +
    '</section>';
end;

function PrintableDocument(const AUser, AProfile: string): string;
var
  LMessages: TArray<TKXChatMessage>;
  LMessage: TKXChatMessage;
  LTitle, LAssistant, LBody, LMeta: string;
begin
  // NB: the literal default of the name is repeated here (not the constant) so
  // dxgettext can extract it, as at the other use sites.
  LAssistant := KXChatSetting(AProfile, 'AssistantName', _('Help'));
  if Trim(LAssistant) = '' then
    LAssistant := _('Help');
  LTitle := Format('%s - %s', [TKConfig.Instance.AppTitle, LAssistant]);

  LBody := '';
  LMessages := TKXChatStore.Instance.GetMessages(KXChatConversationKey(AUser, AProfile));
  for LMessage in LMessages do
    LBody := LBody + PrintableTurn(LMessage, _('Question'), LAssistant);
  if LBody = '' then
    LBody := '<p class="kx-doc-empty">' + TNetEncoding.HTML.Encode(_('There is nothing to print yet.')) + '</p>';

  LMeta := Format(_('%0:s - printed on %1:s'),
    [KXChatUserLabel(AUser), FormatDateTime('dddd, d mmmm yyyy, hh:nn', Now)]);

  Result :=
    '<!DOCTYPE html><html><head><meta charset="utf-8">' +
    '<meta name="viewport" content="width=device-width, initial-scale=1">' +
    '<title>' + TNetEncoding.HTML.Encode(LTitle) + '</title>' +
    '<style>' + PRINT_CSS + '</style></head><body>' +
    '<div class="kx-doc-head"><h1>' + TNetEncoding.HTML.Encode(LTitle) + '</h1>' +
    '<div class="kx-doc-meta">' + TNetEncoding.HTML.Encode(LMeta) + '</div></div>' +
    LBody +
    // The dialog opens by itself: the button said print. Cancelling it leaves
    // the document on the screen, which is a fair second use of the page.
    '<script>window.addEventListener("load",function(){window.print();});</script>' +
    '</body></html>';
end;

{ TKXChatHandler }

// The skills of the framework. Their executors are in kxchat.js; the browser
// is what can see the screen and act on it.
procedure RegisterStandardSkills;
var
  LDef: TKXChatToolDef;
begin
  LDef := Default(TKXChatToolDef);
  LDef.Name := 'get_screen';
  LDef.Description := 'Tells which screen of the application the user is looking at ' +
    'and which screens are open in tabs. Use it when the answer depends on where the ' +
    'user is and the question does not say.';
  LDef.ParametersSchema := '{"type":"object","properties":{}}';
  TKXChatSkillRegistry.RegisterSkill(LDef);

  LDef := Default(TKXChatToolDef);
  LDef.Name := KX_SKILL_OPEN_MENU;
  LDef.Description := 'Opens a function of the application, as if the user clicked its item ' +
    'in a menu. Use it when the user asks to open, show or go to a screen. The id must be ' +
    'one of the menu items listed under "What the tools can reach".';
  LDef.ParametersSchema := '{"type":"object","properties":{"id":{"type":"string",' +
    '"description":"The id of the menu item"}},"required":["id"]}';
  TKXChatSkillRegistry.RegisterSkill(LDef);

  LDef := Default(TKXChatToolDef);
  LDef.Name := KX_SKILL_SEARCH;
  LDef.Description := 'Fills the search filters of a list on screen and runs the search, ' +
    'as the user would. Use it when the user asks to find, filter or search records. ' +
    'The view and the field ids must be among the search filters listed under "What the ' +
    'tools can reach"; a choice takes its key (or its label), several choices are ' +
    'separated by commas, a checkbox takes true or false, an empty value clears a field.';
  LDef.ParametersSchema := '{"type":"object","properties":{' +
    '"view":{"type":"string","description":"The view of the filter panel"},' +
    '"filters":{"type":"array","items":{"type":"object","properties":{' +
    '"id":{"type":"string","description":"The field id"},' +
    '"value":{"type":"string","description":"The value to search for"}},' +
    '"required":["id","value"]}}},"required":["view","filters"]}';
  TKXChatSkillRegistry.RegisterSkill(LDef);

  LDef := Default(TKXChatToolDef);
  LDef.Name := KX_SKILL_COMMAND;
  LDef.Description := 'Presses a command of a toolbar on screen, as the user would: of a list, ' +
    'of a detail grid, or a tool of the record open in a form (add, edit, delete, export and ' +
    'the like; never save). The user is asked to confirm first. The view and the command id ' +
    'must be among the toolbar commands listed under "What the tools can reach". A command ' +
    'that needs a selected row, when none is selected, takes "row": the position of the row ' +
    'in the list (1 = first), which is selected first and shown to the user in the ' +
    'confirmation. When the user did not say which row: if the list shows only one, pass ' +
    'row 1 (the user sees it and confirms); otherwise ask which one, never stop without.';
  LDef.ParametersSchema := '{"type":"object","properties":{' +
    '"view":{"type":"string","description":"The view of the toolbar"},' +
    '"command":{"type":"string","description":"The command id"},' +
    '"row":{"type":"integer","description":"The position of the row to select first, from 1"}},' +
    '"required":["view","command"]}';
  // It changes things (a deletion, an import): never without the user.
  LDef.Confirm := True;
  TKXChatSkillRegistry.RegisterSkill(LDef);

  LDef := Default(TKXChatToolDef);
  LDef.Name := KX_SKILL_OPEN_RECORD;
  LDef.Description := 'Opens a record of a list on screen, as the user would: with filters ' +
    'it runs the search first (same filters as search), then opens the only row shown; ' +
    'with row it opens the row at that position (1 = first). When several rows are shown ' +
    'and no row is given, nothing is opened: the user sees them, so ask which one. ' +
    'The view must be among the lists listed under "What the tools can reach".';
  LDef.ParametersSchema := '{"type":"object","properties":{' +
    '"view":{"type":"string","description":"The view of the list"},' +
    '"filters":{"type":"array","items":{"type":"object","properties":{' +
    '"id":{"type":"string","description":"The field id"},' +
    '"value":{"type":"string","description":"The value to search for"}},' +
    '"required":["id","value"]}},' +
    '"row":{"type":"integer","description":"The position of the row in the list, from 1"}},' +
    '"required":["view"]}';
  TKXChatSkillRegistry.RegisterSkill(LDef);

  LDef := Default(TKXChatToolDef);
  LDef.Name := KX_SKILL_NEW_RECORD;
  LDef.Description := 'Opens the form of a new record of a list on screen with the values the ' +
    'user asked for already filled in: fields by their id, as listed under "What the tools can ' +
    'reach", values as the user said them (a field chosen from a list takes the text the user ' +
    'sees). Nothing is saved: the user checks the form and saves it. The result says which ' +
    'values were set and which were not, and why: tell the user.';
  LDef.ParametersSchema := '{"type":"object","properties":{' +
    '"view":{"type":"string","description":"The view of the list"},' +
    '"values":{"type":"array","items":{"type":"object","properties":{' +
    '"field":{"type":"string","description":"The field id"},' +
    '"value":{"type":"string","description":"The value, as the user said it"}},' +
    '"required":["field","value"]}}},' +
    '"required":["view","values"]}';
  // The fields come from the metadata; no record is read.
  LDef.DataAccess := cdaMetadata;
  TKXChatSkillRegistry.RegisterSkill(LDef);

  LDef := Default(TKXChatToolDef);
  LDef.Name := KX_SKILL_EXPLAIN;
  LDef.Description := 'Explains a screen of the application from its definition: what it is ' +
    'for, what each field means, which fields are required or read-only, which values are ' +
    'allowed and what the hints say. It reads no record. Use it when the user asks what a ' +
    'screen or a field is for, or what to fill in. The view must be one of the screens ' +
    'open listed under "What the tools can reach"; without one, the active screen.';
  LDef.ParametersSchema := '{"type":"object","properties":{' +
    '"view":{"type":"string","description":"The view of the screen; empty for the active one"}}}';
  // On the server: hints, allowed values and rules are not all on screen.
  LDef.Handler := KXChatExplainScreenSkill;
  LDef.DataAccess := cdaMetadata;
  TKXChatSkillRegistry.RegisterSkill(LDef);

  LDef := Default(TKXChatToolDef);
  LDef.Name := KX_SKILL_EXPORT_FILE;
  LDef.Description := 'Produces a file with a tool of a list or of an open record (an export ' +
    'to Excel or CSV, a printed report, a PDF), as the user would by pressing its button, and ' +
    'offers it to the user as a link in the chat. Nothing is changed. The view and the tool ' +
    'must be among the files listed under "What the tools can reach"; a tool for the selected ' +
    'row needs one selected. Use it when the user asks to print, export or download.';
  LDef.ParametersSchema := '{"type":"object","properties":{' +
    '"view":{"type":"string","description":"The view of the list or of the open record"},' +
    '"tool":{"type":"string","description":"The tool id"}},' +
    '"required":["view","tool"]}';
  // The file goes to the user, not to the service: no data access needed.
  TKXChatSkillRegistry.RegisterSkill(LDef);

  LDef := Default(TKXChatToolDef);
  LDef.Name := KX_SKILL_READ_DATA;
  LDef.Description := 'Reads the data the user sees, to answer about it: the rows of a list on ' +
    'screen (all those its filters select, up to a limit) or the fields of the record open in a ' +
    'form. Only visible columns; some fields are never sent. The user is asked every time and ' +
    'may refuse. Use it only when the question is about the data itself (totals, which rows, ' +
    'a comparison), not for how to use the application. The view must be among those listed ' +
    'under data that can be read.';
  LDef.ParametersSchema := '{"type":"object","properties":{' +
    '"view":{"type":"string","description":"The view of the list or of the open record"},' +
    '"what":{"type":"string","enum":["list","record"],' +
    '"description":"The rows of the list, or the record open in a form"}},' +
    '"required":["view"]}';
  // The data itself goes to the service. The browser asks the user every time
  // with the rows and columns that would leave, so the confirmation of the
  // framework, which knows neither, is not asked as well.
  LDef.DataAccess := cdaVisible;
  TKXChatSkillRegistry.RegisterSkill(LDef);

  LDef := Default(TKXChatToolDef);
  LDef.Name := KX_SKILL_EXPLAIN_ERROR;
  LDef.Description := 'Reads the last error message the user was shown (a value the form ' +
    'refused, a rule that stopped a save) with the field it is about, its rules and the ' +
    'pages of the manual about it. Use it when the user asks about an error, or why ' +
    'something did not save, and "What the tools can reach" says an error was shown.';
  LDef.ParametersSchema := '{"type":"object","properties":{}}';
  // On the server, which searches the manual with the message itself.
  LDef.Handler := KXChatExplainErrorSkill;
  // The message can carry values: below Visible they are hidden.
  LDef.DataAccess := cdaMetadata;
  TKXChatSkillRegistry.RegisterSkill(LDef);
end;

// The last error the user was shown, as the browser noted it (field "error":
// {text, view, field}): its view checked against the rights, its field against
// the view, its text shortened and, unless the assistant may read what the
// screen shows, with the values hidden. The catalog says only that there is
// one: the text goes out when the model asks for it.
function ResolveLastError(var AContext: TKXChatContext; const ACatalogJson: string): string;
var
  LValue: TJSONValue;
  LError: TJSONObject;
  LView: TKView;
  LField: TKViewField;
  LAccess: TKXChatDataAccess;
begin
  Result := '';
  AContext.LastError := '';
  AContext.ErrorView := '';
  AContext.ErrorField := '';
  LValue := nil;
  if Trim(ACatalogJson) <> '' then
    LValue := TJSONObject.ParseJSONValue(ACatalogJson);
  try
    if not ((LValue is TJSONObject) and (TJSONObject(LValue).GetValue('error') is TJSONObject)) then
      Exit;
    LError := TJSONObject(TJSONObject(LValue).GetValue('error'));
    LView := TKConfig.Instance.Views.FindView(Trim(LError.GetValue<string>('view', '')));
    if Assigned(LView) and not ChatMaySee(LView, ACM_VIEW) then
      LView := nil;
    LField := nil;
    if Assigned(LView) then
      LField := KXChatFindErrorField(LView, Trim(LError.GetValue<string>('field', '')));
    // Values go out as they are only when the assistant may read the screen
    // AND the error belongs to a field read_data could send: the text of an
    // error is not shown to the user before it goes, as read_data's rows are,
    // so a field kept out of it (HelpChatExclude, a password) or an error of
    // no known field is masked as with Metadata.
    LAccess := KXChatDataAccess(AContext.Profile);
    if (LAccess = cdaVisible) and not KXChatIsReadableField(LField,
      SameText(KXChatSetting(AContext.Profile, 'Skills/ReadDataFields', 'All'), 'Marked')) then
      LAccess := cdaMetadata;
    AContext.LastError := KXChatPrepareError(LError.GetValue<string>('text', ''), LAccess);
    if AContext.LastError = '' then
      Exit;
    if Assigned(LView) then
    begin
      AContext.ErrorView := LView.PersistentName;
      if Assigned(LField) then
        AContext.ErrorField := LField.AliasedName;
      Result := Format('An error message was shown to the user on the screen "%s" ' +
        '(explain_error reads it).', [KXChatPromptField(LView.DisplayLabel, 80)]);
    end
    else
      Result := 'An error message was shown to the user (explain_error reads it).';
  finally
    LValue.Free;
  end;
end;

// The screens the user has open, as the browser listed them (the active one
// first) plus the one the chat was opened from: only views that exist and that
// the user may see, checked here where the rights are known. The skills of the
// server run on a worker, which has neither.
procedure ResolveScreenViews(var AContext: TKXChatContext; const ACatalogJson: string;
  out ALabels: TArray<string>);

  procedure AddView(const AName: string);
  var
    LView: TKView;
    LOpen: string;
  begin
    if (AName = '') or (Length(AContext.ScreenViews) >= KX_SKILL_MAX_SCREEN_VIEWS) then
      Exit;
    for LOpen in AContext.ScreenViews do
      if SameText(LOpen, AName) then
        Exit;
    LView := TKConfig.Instance.Views.FindView(AName);
    if not Assigned(LView) then
      Exit;
    if not ChatMaySee(LView, ACM_VIEW) then
      Exit;
    AContext.ScreenViews := AContext.ScreenViews + [LView.PersistentName];
    ALabels := ALabels + [LView.DisplayLabel];
  end;

var
  LValue: TJSONValue;
  LScreens: TJSONArray;
  I: Integer;
begin
  AContext.ScreenViews := nil;
  ALabels := nil;
  LValue := nil;
  if Trim(ACatalogJson) <> '' then
    LValue := TJSONObject.ParseJSONValue(ACatalogJson);
  try
    if (LValue is TJSONObject) and (TJSONObject(LValue).GetValue('screens') is TJSONArray) then
    begin
      LScreens := TJSONArray(TJSONObject(LValue).GetValue('screens'));
      for I := 0 to LScreens.Count - 1 do
        if LScreens.Items[I] is TJSONString then
          AddView(Trim(LScreens.Items[I].Value));
    end;
  finally
    LValue.Free;
  end;
  AddView(AContext.ViewName);
end;

// The lists on screen where the user may add records, as the browser listed
// them (field "adds": [{view, title}]), checked here against the rights; their
// fields are described from the metadata, which the browser does not have.
function NewRecordCatalogText(const ACatalogJson: string): string;
var
  LValue: TJSONValue;
  LAdds: TJSONArray;
  LViews: TArray<TKView>;
  LTitles: TArray<string>;
  LView: TKView;
  LName: string;
  I: Integer;
begin
  Result := '';
  LViews := nil;
  LTitles := nil;
  LValue := nil;
  if Trim(ACatalogJson) <> '' then
    LValue := TJSONObject.ParseJSONValue(ACatalogJson);
  try
    if not ((LValue is TJSONObject) and (TJSONObject(LValue).GetValue('adds') is TJSONArray)) then
      Exit;
    LAdds := TJSONArray(TJSONObject(LValue).GetValue('adds'));
    for I := 0 to LAdds.Count - 1 do
    begin
      if Length(LViews) >= KX_SKILL_MAX_NEW_RECORD_VIEWS then
        Break;
      if not (LAdds.Items[I] is TJSONObject) then
        Continue;
      LName := Trim(TJSONObject(LAdds.Items[I]).GetValue<string>('view', ''));
      LView := nil;
      if LName <> '' then
        LView := TKConfig.Instance.Views.FindView(LName);
      if not Assigned(LView) or not ChatMaySee(LView, ACM_ADD) then
        Continue;
      LViews := LViews + [LView];
      LTitles := LTitles + [Trim(TJSONObject(LAdds.Items[I]).GetValue<string>('title', ''))];
    end;
  finally
    LValue.Free;
  end;
  Result := KXChatPrefillCatalogText(LViews, LTitles);
end;

procedure TKXChatHandler.HandlePrefill;
var
  LProfile, LViewName, LPrefill, LReport: string;
  LDef: TKXChatToolDef;
  LOffered, LOk: Boolean;
  LView: TKView;
  LOut: TJSONObject;
begin
  LProfile := RequestedProfile;
  LOffered := False;
  for LDef in KXChatSkillTools(LProfile) do
    if SameText(LDef.Name, KX_SKILL_NEW_RECORD) then
      LOffered := True;
  LViewName := Trim(TKWebRequest.Current.GetContentFields.Values['view']);
  LView := nil;
  if LOffered and (LViewName <> '') then
    LView := TKConfig.Instance.Views.FindView(LViewName);
  LPrefill := '';
  LOk := False;
  if not LOffered then
    LReport := 'Not done: this assistant may not prepare new records.'
  else if not Assigned(LView) or not ChatMaySee(LView, ACM_ADD) then
    LReport := 'Not done: the user may not add records to ' + KXChatPromptField(LViewName, 80) + '.'
  else
  begin
    LOk := True;
    LPrefill := KXChatResolvePrefill(LView,
      TKWebRequest.Current.GetContentFields.Values['values'], LReport);
  end;
  LOut := TJSONObject.Create;
  try
    LOut.AddPair('ok', TJSONBool.Create(LOk));
    LOut.AddPair('prefill', LPrefill);
    LOut.AddPair('report', LReport);
    TKWebResponse.Current.Items.Clear;
    TKWebResponse.Current.Items.AddHTML(LOut.ToJSON);
    TKWebResponse.Current.ContentType := 'application/json; charset=utf-8';
  finally
    LOut.Free;
  end;
end;

// The service and the model a question of AProfile goes to with the model
// ARequested chosen in the panel ('' = the default), as the user reads it.
function ReadDataService(const AProfile, ARequested: string): string;
var
  LEntry: TKXChatModelEntry;
begin
  LEntry := KXChatResolveModel(AProfile, ARequested);
  if LEntry.Provider = '' then
    LEntry := KXChatSoleModel(AProfile);
  Result := LEntry.Provider;
  if LEntry.Model <> '' then
    Result := Result + ' / ' + LEntry.Model
  else if (LEntry.Name <> '') and not SameText(LEntry.Name, LEntry.Provider) then
    Result := Result + ' / ' + LEntry.Name;
end;

procedure TKXChatHandler.HandleReadData;
var
  LProfile, LViewName, LScope, LText, LColumns, LReport, LTitle: string;
  LDef: TKXChatToolDef;
  LOffered, LOk: Boolean;
  LView: TKView;
  LCount: Integer;
  LOut: TJSONObject;
  LFields: TStrings;
begin
  LProfile := RequestedProfile;
  LOffered := False;
  for LDef in KXChatSkillTools(LProfile) do
    if SameText(LDef.Name, KX_SKILL_READ_DATA) then
      LOffered := True;
  LFields := TKWebRequest.Current.GetContentFields;
  LViewName := Trim(LFields.Values['view']);
  LScope := Trim(LFields.Values['scope']);
  LView := nil;
  if LOffered and (LViewName <> '') then
    LView := TKConfig.Instance.Views.FindView(LViewName);
  LText := '';
  LTitle := '';
  LColumns := '';
  LCount := 0;
  LOk := False;
  if not LOffered then
    LReport := 'Not done: this assistant may not read the data.'
  else if not Assigned(LView) or not ChatMaySee(LView, ACM_VIEW) then
    LReport := 'Not done: the user may not see ' + KXChatPromptField(LViewName, 80) + '.'
  else
  begin
    // The browser names the screen by its tab; where there is none (a phone,
    // a portal of cards) it can only send the view's name: the title is then
    // the view's own.
    LTitle := Trim(LFields.Values['title']);
    if (LTitle = '') or SameText(LTitle, LViewName) then
      LTitle := _(LView.DisplayLabel);
    LText := KXChatReadDataText(LView, LTitle, LScope, ChatScreenField(LFields, 'rows', 4 * 1024 * 1024),
      StrToIntDef(LFields.Values['total'], 0),
      KXChatSettingInteger(LProfile, 'Skills/ReadDataMaxRows', KX_SKILL_DEF_READ_MAXROWS),
      LCount, LColumns,
      SameText(KXChatSetting(LProfile, 'Skills/ReadDataFields', 'All'), 'Marked'));
    LOk := LText <> '';
    if not LOk then
      LReport := 'Nothing to read: no row, or no column that may be sent.';
  end;
  LOut := TJSONObject.Create;
  try
    LOut.AddPair('ok', TJSONBool.Create(LOk));
    LOut.AddPair('text', LText);
    LOut.AddPair('count', TJSONNumber.Create(LCount));
    LOut.AddPair('columns', LColumns);
    LOut.AddPair('title', LTitle);
    LOut.AddPair('report', LReport);
    // Where the rows would go, for the card that asks the user.
    if LOk then
      LOut.AddPair('service', ReadDataService(LProfile, Trim(LFields.Values['model'])));
    TKWebResponse.Current.Items.Clear;
    TKWebResponse.Current.Items.AddHTML(LOut.ToJSON);
    TKWebResponse.Current.ContentType := 'application/json; charset=utf-8';
  finally
    LOut.Free;
  end;
end;

function KXChatAskFromApplication(const ARequest: TKXChatAppRequest): string;
var
  LRequest: TKXChatAppRequest;
begin
  LRequest := ARequest;
  LRequest.Profile := KXChatCanonicalProfile(Trim(LRequest.Profile));
  if LRequest.Profile = '' then
    LRequest.Profile := ProfileOfView(LRequest.ViewName)
  else if not IsProfileAllowed(LRequest.Profile) then
    raise EKXChatAppRequest.Create(_('You may not use this assistant.'));
  KXChatSubmitAppRequest(ChatUser, TKXLanguageCatalog.NormalizeCode(TKWebSession.Current.Language),
    LRequest);
  // Read by kxchat.js, which removes it: the panel reloads on the assistant
  // and follows the reply that is being written.
  Result := '<div class="kx-chat-request" hidden' +
    KXChatHtmlAttr('data-profile', LRequest.Profile) +
    KXChatHtmlAttr('data-view', LRequest.ViewName) + '></div>';
end;

function KXChatAskForDataFromApplication(const ARequest: TKXChatAppRequest;
  const ASchema: string; const ATimeoutSeconds: Integer): string;
var
  LRequest: TKXChatAppRequest;
begin
  LRequest := ARequest;
  LRequest.Profile := KXChatCanonicalProfile(Trim(LRequest.Profile));
  if LRequest.Profile = '' then
    LRequest.Profile := ProfileOfView(LRequest.ViewName)
  else if not IsProfileAllowed(LRequest.Profile) then
    raise EKXChatAppRequest.Create(_('You may not use this assistant.'));
  Result := KXChatAskForData(ChatUser, TKXLanguageCatalog.NormalizeCode(TKWebSession.Current.Language),
    LRequest, ASchema, ATimeoutSeconds);
end;

procedure TKXChatHandler.HandlePanel;
var
  LProfile, LRequested: string;
begin
  // Opening is the one moment the screen decides: from here on the panel says
  // which assistant it is talking to, and the identity travels with the
  // conversation.
  LProfile := ProfileOfView(Trim(TKWebRequest.Current.GetField('viewName')));
  // A request of the application names its assistant: the panel opens on it,
  // if the user may talk to it.
  if TKWebRequest.Current.GetField('profile') <> '' then
  begin
    LRequested := KXChatCanonicalProfile(Trim(TKWebRequest.Current.GetField('profile')));
    if IsProfileAllowed(LRequested) then
      LProfile := LRequested;
  end;
  // The page was opened again: the conversation goes on from where it was,
  // but a reply that waited for the old page is closed, and its actions do
  // not run again in a screen that has changed.
  if TKWebRequest.Current.GetField('fresh') = '1' then
    TKXChatRunner.Instance.ClosePaused(KXChatConversationKey(ChatUser, LProfile),
      _('Not continued: the page was opened again.'));
  // After a restart the chat that was open comes back from the history.
  TKXChatHistoryService.Instance.EnsureLoaded(ChatUser, LProfile);
  WritePartial(IdentityHtml(LProfile) +
    RenderHistory(KXChatConversationKey(ChatUser, LProfile),
      LProfile));
end;

var
  // When the idle conversations were last looked for. Two requests writing it
  // together at worst look twice.
  GLastIdleCheck: TDateTime;

// Now and then (a question is the occasion, not the cause): the conversations
// nobody used for HelpChat/IdleTimeout minutes leave the memory, with the
// files attached to them. One kept in the history comes back from its file.
procedure DropIdleConversations;
var
  LMinutes: Integer;
  LKey: string;
begin
  LMinutes := TKConfig.Instance.Config.GetInteger('HelpChat/IdleTimeout', KX_HELPCHAT_DEF_IDLETIMEOUT);
  if (LMinutes <= 0) or (MinutesBetween(Now, GLastIdleCheck) < 5) then
    Exit;
  GLastIdleCheck := Now;
  for LKey in TKXChatHistoryService.Instance.DropIdle(IncMinute(Now, -LMinutes)) do
    TKXChatAttachments.Instance.ClearUser(LKey);
end;

// The id of the last message of a conversation, '' when it has none.
function LastMessageId(const AKey: string): string;
var
  LMessages: TArray<TKXChatMessage>;
begin
  LMessages := TKXChatStore.Instance.GetMessages(AKey);
  if Length(LMessages) > 0 then
    Result := LMessages[High(LMessages)].Id
  else
    Result := '';
end;

procedure TKXChatHandler.HandleSend;
var
  LUser, LKey, LProfile, LText, LViewName, LControllerType, LProvider: string;
  LCatalog, LScreenText, LActiveScreen: string;
  LScreenLabels: TArray<string>;
  LDef: TKXChatToolDef;
  LView: TKView;
  LMaxLen: Integer;
  LUserMessage, LAssistantMessage: TKXChatMessage;
  LAssistantId, LCapIssue: string;
  LContext: TKXChatContext;
begin
  LUser := ChatUser;
  LProfile := RequestedProfile;
  LKey := KXChatConversationKey(LUser, LProfile);
  // In use from now: the idle ones are dropped, never this one.
  TKXChatStore.Instance.Touch(LKey);
  DropIdleConversations;
  TKXChatHistoryService.Instance.EnsureLoaded(LUser, LProfile);
  LText := Trim(TKWebRequest.Current.GetContentFields.Values['message']);
  LViewName := Trim(TKWebRequest.Current.GetContentFields.Values['viewName']);
  LControllerType := Trim(TKWebRequest.Current.GetContentFields.Values['controllerType']);

  LMaxLen := KXChatSettingInteger(LProfile, 'MessageMaxLength', KX_HELPCHAT_DEF_MSGMAXLEN);
  if (LText = '') then
  begin
    WritePartial('');
    Exit;
  end;
  if (LMaxLen > 0) and (Length(LText) > LMaxLen) then
    LText := Copy(LText, 1, LMaxLen);

  // The panel says which message it shows last. When it is not the last of the
  // conversation, the conversation changed behind it - another tab opened
  // another chat or asked a question, or an earlier send was recorded and its
  // answer lost on the way: the question would join a conversation the user is
  // not looking at. Nothing is recorded; the panel reloads and shows it.
  if (TKWebRequest.Current.GetContentFields.IndexOfName('last') >= 0) and
     (LastMessageId(LKey) <> Trim(TKWebRequest.Current.GetContentFields.Values['last'])) then
  begin
    TKWebResponse.Current.StatusCode := 409;
    WritePartial('');
    Exit;
  end;

  // A reply still waiting for the browser (its page was closed, its card
  // never answered) is closed first: the new question supersedes it, and the
  // chat must follow the new reply, not wait for the old one.
  TKXChatRunner.Instance.ClosePaused(LKey, _('Not continued: a new question was asked.'));

  // Replies still being written are left to finish, but only so many: one
  // conversation must not fill the queue every user's questions go through.
  // Nothing is recorded; the panel puts the question back and says why.
  if TKXChatRunner.Instance.ActiveCount(LKey) >= KX_CHAT_MAX_ACTIVE_REPLIES then
  begin
    TKWebResponse.Current.StatusCode := 429;
    WritePartial('');
    Exit;
  end;

  // Record the user message and a pending assistant placeholder, then hand the
  // provider call to the runner (off the request thread).
  LUserMessage := TKXChatStore.Instance.AddUserMessage(LKey, LText);
  LAssistantId := TKXChatStore.Instance.AddPendingAssistant(LKey);

  // The quota of the assistant (MaxQuestionsPerHour, per user) and the tokens
  // of the day (MaxTokensPerUserPerDay): over them the question is answered
  // here, and nothing goes to the service.
  LCapIssue := KXChatTokenCapIssue(ChatUser, LProfile);
  if (LCapIssue = '') and
    not KXChatTakeQuestionQuota(LKey, KXChatSettingInteger(LProfile, 'MaxQuestionsPerHour', 0)) then
    LCapIssue := _('You have asked the assistant many questions in the last hour: please try again later.');
  if LCapIssue <> '' then
  begin
    TKXChatStore.Instance.FailAssistant(LKey, LAssistantId, LCapIssue);
    if TKXChatStore.Instance.TryGetMessage(LKey, LAssistantId, LAssistantMessage) then
      WritePartial(RenderBubble(LUserMessage) + RenderBubble(LAssistantMessage))
    else
      WritePartial(RenderBubble(LUserMessage));
    Exit;
  end;

  // From here to the runner the question is recorded and its reply is waiting:
  // whatever goes wrong while the request is prepared (the catalog of a screen,
  // a view that does not load) must close that reply, or the bubble would wait
  // for a worker that was never told.
  try
    LContext := Default(TKXChatContext);
    // The name, for the log and for the application's OnAction.
    LContext.UserName := KXChatUserLabel(LUser);
    LContext.Profile := LProfile;
    // Read here and carried along: the reply is produced on a worker, and a
    // session is thread-local. It is what the prompt names as the language of the
    // chat.
    LContext.Language := TKXLanguageCatalog.NormalizeCode(TKWebSession.Current.Language);
    LContext.ViewName := LViewName;
    LContext.ControllerType := LControllerType;
    // The client says which screen it is on, nothing more: label and controller
    // type are read here from the metadata. Trusting the client for those would
    // mean answering about a screen the user may not even be allowed to see.
    if LViewName <> '' then
    begin
      LView := TKConfig.Instance.Views.FindView(LViewName);
      // The name comes from the client: of a view the user may not see, not
      // even the label goes into the prompt.
      if Assigned(LView) and ChatMaySee(LView, ACM_VIEW) then
      begin
        LContext.ViewLabel := LView.DisplayLabel;
        if LContext.ControllerType = '' then
          LContext.ControllerType := LView.GetString('Controller');
      end
      else if Assigned(LView) then
      begin
        // A view that exists and is denied: the prompt says nothing of the
        // screen, rather than name it the way the request did.
        LContext.ViewName := '';
        LContext.ControllerType := '';
      end;
    end;

    // A copy, taken here: the user may drop a file while the reply is being
    // written, and a request answers against what it was given. They belong to
    // the conversation, so they travel again with every later question.
    if KXChatAttachmentsEnabled(LProfile) then
      LContext.Attachments := TKXChatAttachments.Instance.ItemsOf(LKey);

    // The model the browser remembers for this assistant, checked here against
    // the ones offered: a name from the outside is never used as it is.
    // The skills this assistant may use; the runner offers them only to a
    // provider that can call them.
    LContext.Tools := KXChatSkillTools(LProfile);
    // What they can reach on this page, as the browser collected it.
    LCatalog := ChatScreenField(TKWebRequest.Current.GetContentFields, 'skillCatalog', 512 * 1024);
    LContext.SkillCatalog := KXChatSkillCatalogText(LCatalog, LContext.Tools);
    // The new records the assistant may prepare: fields from the metadata.
    for LDef in LContext.Tools do
      if SameText(LDef.Name, KX_SKILL_NEW_RECORD) then
      begin
        LScreenText := NewRecordCatalogText(LCatalog);
        if LScreenText <> '' then
          LContext.SkillCatalog := LContext.SkillCatalog +
            IfThen(LContext.SkillCatalog <> '', #10) + LScreenText;
        Break;
      end;
    // The last error shown, for explain_error.
    for LDef in LContext.Tools do
      if SameText(LDef.Name, KX_SKILL_EXPLAIN_ERROR) then
      begin
        LScreenText := ResolveLastError(LContext, LCatalog);
        if LScreenText <> '' then
          LContext.SkillCatalog := LContext.SkillCatalog +
            IfThen(LContext.SkillCatalog <> '', #10) + LScreenText;
        Break;
      end;
    // The screens open, for the skills of the server: checked here.
    if Length(LContext.Tools) > 0 then
    begin
      ResolveScreenViews(LContext, LCatalog, LScreenLabels);
      // Not IfThen: a function evaluates both arguments, and ScreenViews[0] of an
      // empty array is a range error (an access violation without range checks).
      if Length(LContext.ScreenViews) > 0 then
        LActiveScreen := LContext.ScreenViews[0]
      else
        LActiveScreen := '';
      LScreenText := KXChatScreenCatalogText(LContext.ScreenViews, LScreenLabels,
        LActiveScreen, LContext.Tools);
      if LScreenText <> '' then
      begin
        if LContext.SkillCatalog <> '' then
          LContext.SkillCatalog := LContext.SkillCatalog + #10;
        LContext.SkillCatalog := LContext.SkillCatalog + LScreenText;
      end;
    end;
    LContext.Model := KXChatResolveModel(LProfile,
      Trim(TKWebRequest.Current.GetContentFields.Values['model']));
    // The provider too is read through the profile: one assistant may be answered
    // by Claude and another by an OpenAI-compatible service. With a model list,
    // the chosen model says which provider speaks to it.
    if LContext.Model.Name <> '' then
      LProvider := LContext.Model.Provider
    else
      LProvider := KXChatSettingRaw(LProfile, 'Provider', KX_CHAT_PROVIDER_STUB);
    TKXChatRunner.Instance.Submit(LKey, LAssistantId, LProvider,
      LContext, KXChatSettingInteger(LProfile, 'HistoryMaxMessages',
        KX_HELPCHAT_DEF_HISTMAXMSG));
  except
    on E: Exception do
    begin
      TEFLogger.Instance.Log(Format('Help Chat: question not sent (%s): %s',
        [E.ClassName, E.Message]), TEFLogger.LOG_LOW);
      TKXChatStore.Instance.FailAssistant(LKey, LAssistantId,
        _('The question could not be prepared. Please try again.'));
    end;
  end;

  // Return both bubbles: the user message and the pending assistant placeholder
  // (the client starts polling the latter by its id).
  TKXChatStore.Instance.TryGetMessage(LKey, LAssistantId, LAssistantMessage);
  WritePartial(RenderBubble(LUserMessage) + RenderBubble(LAssistantMessage));
end;

procedure TKXChatHandler.HandlePoll(const AMsgId: string);
var
  LMessage: TKXChatMessage;
begin
  if TKXChatStore.Instance.TryGetMessage(
    KXChatConversationKey(ChatUser, RequestedProfile),
    AMsgId, LMessage) then
    WritePartial(RenderBubble(LMessage))
  else
  begin
    // Not in this conversation (another chat was opened, the server was
    // restarted): said, so that the panel stops asking for it.
    TKWebResponse.Current.StatusCode := 404;
    WritePartial('');
  end;
end;

procedure TKXChatHandler.HandleCancel(const AMsgId: string);
var
  LUser: string;
  LMessage: TKXChatMessage;
begin
  LUser := KXChatConversationKey(ChatUser, RequestedProfile);
  TKXChatRunner.Instance.Cancel(LUser, AMsgId);
  // The bubble goes back whatever the outcome: if the provider noticed at once
  // the client sees it closed, otherwise its next poll will.
  if TKXChatStore.Instance.TryGetMessage(LUser, AMsgId, LMessage) then
    WritePartial(RenderBubble(LMessage))
  else
    WritePartial('');
end;

procedure TKXChatHandler.HandleActionResult(const AMsgId: string);
const
  // What one result may bring back to the model: a skill reports an outcome,
  // not a page of data. read_data builds its text within this size.
  MAX_RESULT_LENGTH = KX_SKILL_MAX_RESULT_LENGTH;
var
  LKey: string;
  LValue: TJSONValue;
  LResults: TArray<string>;
  LMessage: TKXChatMessage;
  I: Integer;
begin
  LKey := KXChatConversationKey(ChatUser, RequestedProfile);
  LResults := nil;
  LValue := TJSONObject.ParseJSONValue(
    ChatScreenField(TKWebRequest.Current.GetContentFields, 'results', 512 * 1024));
  try
    if LValue is TJSONArray then
      for I := 0 to TJSONArray(LValue).Count - 1 do
      begin
        if TJSONArray(LValue).Items[I] is TJSONString then
          LResults := LResults + [Copy(TJSONString(TJSONArray(LValue).Items[I]).Value, 1, MAX_RESULT_LENGTH)]
        else
          LResults := LResults + [Copy(TJSONArray(LValue).Items[I].ToJSON, 1, MAX_RESULT_LENGTH)];
      end;
  finally
    LValue.Free;
  end;
  // Only a reply of this conversation that is waiting: anything else (resumed
  // twice, cancelled, expired, another user's id) changes nothing.
  TKXChatRunner.Instance.Resume(LKey, AMsgId, LResults);
  if TKXChatStore.Instance.TryGetMessage(LKey, AMsgId, LMessage) then
    WritePartial(RenderBubble(LMessage))
  else
    WritePartial('');
end;

procedure TKXChatHandler.HandleClear;
var
  LUser, LProfile: string;
begin
  LProfile := RequestedProfile;
  LUser := KXChatConversationKey(ChatUser, LProfile);
  // With a history it is a new conversation: the one of before stays there.
  // A reply that waited for the browser does not go on in the new one, and
  // one being written stops: nobody is there to read it.
  TKXChatRunner.Instance.CancelConversation(LUser, _('Not continued: a new conversation was started.'));
  TKXChatHistoryService.Instance.NewChat(ChatUser, LProfile);
  // The attachments go with the conversation they belonged to. It is the one
  // place where the two are tied, and it is the only way the user has to take
  // back everything that was sent out.
  TKXChatAttachments.Instance.ClearUser(LUser);
  WritePartial(GreetingHtml(LProfile));
end;

procedure TKXChatHandler.HandleAttach;
var
  LUser, LError: string;
  LLimits: TKXChatAttachmentLimits;
  LData: TBytes;
  LStream: TStream;
  LAttachment: TKXChatAttachment;
  LDeclared: Int64;
begin
  LUser := KXChatConversationKey(ChatUser, RequestedProfile);
  // Marked as used: files attached to a question never asked leave the memory
  // with the idle conversations, instead of staying until the restart.
  TKXChatStore.Instance.Touch(LUser);
  if not KXChatAttachmentsEnabled(RequestedProfile) then
  begin
    // Not an error of the user's making: the endpoint exists whatever the
    // configuration says, and says no when the application has not opted in.
    WritePartial(RenderAttachmentBar(LUser,
      _('Attachments are not enabled for this application.')));
    Exit;
  end;

  LLimits := KXChatAttachmentLimits;

  // What the request declares, refused before the body is touched. The bytes
  // have already arrived by now - the host parses the multipart body before a
  // handler sees it - but nothing of them is read or kept. The slack is the
  // framing of the multipart envelope, which is not part of the file.
  LDeclared := StrToInt64Def(TKWebRequest.Current.GetHeaderField('Content-Length'), 0);
  if (LLimits.MaxSizeBytes > 0) and (LDeclared > LLimits.MaxSizeBytes + 64 * 1024) then
  begin
    WritePartial(RenderAttachmentBar(LUser,
      Format(_('That file is too large: the limit is %s.'),
        [KXChatFormatSize(LLimits.MaxSizeBytes)])));
    Exit;
  end;

  if TKWebRequest.Current.Files.Count = 0 then
  begin
    WritePartial(RenderAttachmentBar(LUser, _('No file was sent.')));
    Exit;
  end;

  LStream := TKWebRequest.Current.Files[0].Stream;
  LStream.Position := 0;
  SetLength(LData, LStream.Size);
  if Length(LData) > 0 then
    LStream.ReadBuffer(LData[0], Length(LData));

  if TKXChatAttachments.Instance.TryAdd(LUser, TKWebRequest.Current.Files[0].FileName,
    LData, LLimits, LAttachment, LError)
  then
    WritePartial(RenderAttachmentBar(LUser, ''))
  else
    WritePartial(RenderAttachmentBar(LUser, LError));
end;

procedure TKXChatHandler.HandleAttachRemove(const AAttId: string);
var
  LUser: string;
begin
  LUser := KXChatConversationKey(ChatUser, RequestedProfile);
  // Nothing is said when the id is not there: the bar that comes back is the
  // truth, whatever the client believed.
  TKXChatAttachments.Instance.Remove(LUser, AAttId);
  WritePartial(RenderAttachmentBar(LUser, ''));
end;

procedure TKXChatHandler.HandleAttachments;
begin
  WritePartial(RenderAttachmentBar(
    KXChatConversationKey(ChatUser, RequestedProfile), ''));
end;

procedure TKXChatHandler.HandleLangs;
begin
  // The switcher of the application, rendered where the panel wants it. Reusing
  // it means one list of languages, one validated endpoint (kx/setlang) and one
  // behaviour: the page reloads and everything speaks the new language.
  WritePartial(TKXLanguageCatalog.RenderSwitcherHtml('kx-chat-lang'));
end;

procedure TKXChatHandler.HandlePrint;
begin
  TKWebResponse.Current.Items.Clear;
  // The conversation of the assistant the panel is showing, like every
  // other endpoint: with profiles the one of the root is another, or empty.
  TKXChatHistoryService.Instance.EnsureLoaded(ChatUser, RequestedProfile);
  TKWebResponse.Current.Items.AddHTML(PrintableDocument(ChatUser, RequestedProfile));
  TKWebResponse.Current.ContentType := 'text/html; charset=utf-8';
end;

// --- the chat history ---------------------------------------------------------

// The list, or 405 when this conversation has no history.
procedure WriteChatList(const AUser, AProfile: string; const ACleared: Boolean = False);
var
  LJson: string;
begin
  if not TKXChatHistoryService.Instance.Available(AUser, AProfile) then
  begin
    TKWebResponse.Current.StatusCode := 405;
    WritePartial('');
    Exit;
  end;
  LJson := TKXChatHistoryService.Instance.ListJSON(AUser, AProfile);
  if ACleared then
    LJson := Copy(LJson, 1, Length(LJson) - 1) + ',"cleared":true}';
  TKWebResponse.Current.Items.Clear;
  TKWebResponse.Current.Items.AddHTML(LJson);
  TKWebResponse.Current.ContentType := 'application/json; charset=utf-8';
end;

procedure TKXChatHandler.HandleChats;
begin
  WriteChatList(ChatUser, RequestedProfile);
end;

procedure TKXChatHandler.HandleChatsOpen;
var
  LUser, LProfile, LKey: string;
begin
  LUser := ChatUser;
  LProfile := RequestedProfile;
  LKey := KXChatConversationKey(LUser, LProfile);
  TKXChatHistoryService.Instance.EnsureLoaded(LUser, LProfile);
  // The chat that was open is left as it is: a reply that waited for the
  // browser is closed, one being written stops, and the attachments went
  // with it.
  TKXChatRunner.Instance.CancelConversation(LKey, _('Not continued: another conversation was opened.'));
  if not TKXChatHistoryService.Instance.OpenChat(LUser, LProfile,
    Trim(TKWebRequest.Current.GetContentFields.Values['id'])) then
  begin
    TKWebResponse.Current.StatusCode := 404;
    WritePartial('');
    Exit;
  end;
  TKXChatAttachments.Instance.ClearUser(LKey);
  WritePartial(RenderHistory(LKey, LProfile));
end;

procedure TKXChatHandler.HandleChatsDelete;
var
  LUser, LProfile, LKey: string;
  LCleared: Boolean;
begin
  LUser := ChatUser;
  LProfile := RequestedProfile;
  LKey := KXChatConversationKey(LUser, LProfile);
  TKXChatHistoryService.Instance.EnsureLoaded(LUser, LProfile);
  LCleared := False;
  if not TKXChatHistoryService.Instance.DeleteChat(LUser, LProfile,
    Trim(TKWebRequest.Current.GetContentFields.Values['id']), LCleared) then
  begin
    TKWebResponse.Current.StatusCode := 404;
    WritePartial('');
    Exit;
  end;
  if LCleared then
  begin
    TKXChatRunner.Instance.CancelConversation(LKey, _('Not continued: the conversation was deleted.'));
    TKXChatStore.Instance.Clear(LKey);
    TKXChatAttachments.Instance.ClearUser(LKey);
  end;
  WriteChatList(LUser, LProfile, LCleared);
end;

procedure TKXChatHandler.HandleChatsPin;
var
  LUser, LProfile: string;
begin
  LUser := ChatUser;
  LProfile := RequestedProfile;
  if not TKXChatHistoryService.Instance.PinChat(LUser, LProfile,
    Trim(TKWebRequest.Current.GetContentFields.Values['id']),
    TKWebRequest.Current.GetContentFields.Values['pinned'] = '1') then
  begin
    TKWebResponse.Current.StatusCode := 404;
    WritePartial('');
    Exit;
  end;
  WriteChatList(LUser, LProfile);
end;

procedure TKXChatHandler.HandleChatsRename;
var
  LUser, LProfile: string;
begin
  LUser := ChatUser;
  LProfile := RequestedProfile;
  TKXChatHistoryService.Instance.EnsureLoaded(LUser, LProfile);
  if not TKXChatHistoryService.Instance.RenameChat(LUser, LProfile,
    Trim(TKWebRequest.Current.GetContentFields.Values['id']),
    TKWebRequest.Current.GetContentFields.Values['name']) then
  begin
    TKWebResponse.Current.StatusCode := 404;
    WritePartial('');
    Exit;
  end;
  WriteChatList(LUser, LProfile);
end;


type
  // HelpChat/Enabled: False switches the chat off, and not only its bubble:
  // every endpoint answers 404. Without this the page showed nothing, while a
  // logged-in user could still post to kx/chat/send and have the service
  // queried with the application's key.
  TKXChatEnabledFilter = class(TInterfacedObject, IKXRequestFilter)
  public
    procedure BeforeInvoke(const AContext: IKXRequestContext);
    procedure AfterInvoke(const AContext: IKXRequestContext);
    function OnException(const AContext: IKXRequestContext; E: Exception): Boolean;
  end;

procedure TKXChatEnabledFilter.BeforeInvoke(const AContext: IKXRequestContext);
begin
  if not ContainsText(AContext.Path + '/', '/kx/chat/') then
    Exit;
  if TKConfig.Instance.Config.GetBoolean('HelpChat/Enabled', False) then
    Exit;
  TKWebResponse.Current.StatusCode := 404;
  WritePartial('');
  AContext.Handled := True;
end;

procedure TKXChatEnabledFilter.AfterInvoke(const AContext: IKXRequestContext);
begin
end;

function TKXChatEnabledFilter.OnException(const AContext: IKXRequestContext; E: Exception): Boolean;
begin
  Result := False;
end;

initialization
  GProfileViewsLock := TCriticalSection.Create;
  GProfileViews := TDictionary<string, TArray<string>>.Create;
  TKXResourceRegistry.Instance.RegisterResource(TKXChatHandler);
  TKXFilterRegistry.Instance.RegisterFilter(TKXChatEnabledFilter.Create);
  // Signals to the core that the Help Chat subsystem is linked, so the startup
  // guard can tell an app that enabled HelpChat but forgot to add this unit (and
  // a provider) to its UseKitto.pas.
  TKXOptionalFeatureRegistry.Declare('HelpChat');
  RegisterStandardSkills;

finalization
  FreeAndNil(GProfileViews);
  FreeAndNil(GProfileViewsLock);
  TKXResourceRegistry.Instance.UnregisterResource(TKXChatHandler);

end.
