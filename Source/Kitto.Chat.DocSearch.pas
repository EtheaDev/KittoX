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
///  Deterministic help-chat provider (<c>docsearch</c>) that answers by
///  searching the bundled KittoX documentation index and pointing to the
///  matching published page. No API key, no network: it loads
///  <c>Resources/help/kittox-help.json</c> (generated from the VitePress corpus
///  by <c>Tools/build_help_index.py</c>) once, scores the user's terms against
///  each page (title weighted higher than body) and returns the best page's
///  summary plus a "read more" link to <c>HelpChat/DocBaseUrl</c>
///  (default https://ethea.it/docs/kittox/). It is the base example engine for
///  the help chat; a Claude/RAG provider can later reuse the same index.
/// </summary>
unit Kitto.Chat.DocSearch;

{$I Kitto.Defines.inc}

interface

uses
  Kitto.Chat.Provider;

type
  /// <summary>Answers from the local KittoX documentation index (name <c>docsearch</c>).</summary>
  TKXDocSearchProvider = class(TKXChatProviderBase)
  public
    function GetName: string; override;
    function Generate(const AHistory: TArray<TKXChatMessage>;
      const AContext: TKXChatContext; const AOnToken: TKXChatTokenProc;
      const ACancel: IKXChatCancelToken): string; override;
  end;

  /// <summary>A documentation page returned by the shared search: title, absolute
  /// URL (base URL already joined) and one-line summary. Used both by the
  /// docsearch provider and by the Claude provider for RAG grounding.</summary>
  TKXHelpPage = record
    Title: string;
    Url: string;
    Summary: string;
    /// <summary>The passage that answers, not the beginning of the page: windows
    /// of text around the matching terms, merged and joined by an ellipsis. Empty
    /// when the whole page is short enough to be used as it is.</summary>
    Excerpt: string;
    /// <summary>The whole page as indexed: what the grounding uses when Excerpt
    /// is empty. Without it a short page - most pages of a manual - reached the
    /// model as its first paragraph only.</summary>
    Text: string;
    /// <summary>The value the results were ordered by: the counting of the
    /// words weighed by their rarity, plus what the ranking adds. For a
    /// diagnosis; the log of a search writes it.</summary>
    Rank: Double;
  end;

  /// <summary>
  ///  What the ranking of the search adds to the counting of the words - the
  ///  same members, with the same names, as the sibling desktop project.
  ///  <list type="bullet">
  ///   <item><c>srPhrase</c>: two consecutive words of the question next to
  ///   each other in the title, and a title of two words or more written whole
  ///   in the question, weigh more - the page called like the question.</item>
  ///   <item><c>srExactMatch</c>: a word the stemming shortened weighs more
  ///   where the title has it unchanged ("loading" prefers the page about
  ///   loading to the one about "loaded").</item>
  ///   <item><c>srDistinctTitles</c>: the results take pages of different
  ///   titles first (the last "&gt;" or "›" segment of a title), repeated ones
  ///   only when nothing else scores.</item>
  ///   <item><c>srNormalizeHint</c>: the words of the screen are counted once
  ///   each, and a long hint shares the weight of two words, so that it cannot
  ///   drown the question.</item>
  ///   <item><c>srPinHintPage</c>: the page whose title is the hint (or its
  ///   last segment) is always the first result. Off by default: it gives the
  ///   first place to the page of the screen also when the question is about
  ///   something else.</item>
  ///   <item><c>srCapKeywords</c>: the keyword hits of a word count at most
  ///   three times, as the body hits count at most five.</item>
  ///  </list>
  /// </summary>
  TKXSearchRanking = (srPhrase, srExactMatch, srDistinctTitles, srNormalizeHint,
    srPinHintPage, srCapKeywords);
  /// <summary>A set of <see cref="TKXSearchRanking" />.</summary>
  TKXSearchRankings = set of TKXSearchRanking;

  /// <summary>
  ///  One page of the index, with the lowercased copies it is scored on.
  ///  Public so that the ranking can be tested on an index of its own; build
  ///  one with <see cref="KXChatNewDocEntry" />.
  /// </summary>
  TKXDocEntry = record
    Title: string;
    Url: string;
    Summary: string;
    Text: string;      // body as indexed (original case), for the excerpt
    LTitle: string;    // lowercased title (for scoring)
    LKeywords: string; // lowercased keywords, space-joined (for scoring)
    LText: string;     // lowercased body (for scoring)
    /// <summary>The areas of the manual this page belongs to, lowercased, each
    /// one between two commas (',invoices,vat,'), so that belonging is a
    /// substring test and needs no list to walk. Empty when the page declares
    /// none, and a page that declares none is <b>everybody's</b>.</summary>
    LAreas: string;
    /// <summary>The last "&gt;" or "›" segment of the lowercased title: the
    /// title of a page whose title is a path.</summary>
    LLeaf: string;
    /// <summary>The words of the title, and of its last segment, lowercased
    /// and not stemmed.</summary>
    TitleWords: TArray<string>;
    LeafWords: TArray<string>;
  end;

  /// <summary>One result of <see cref="KXChatRankDocEntries" />: the position
  /// of the page in the entries searched, with its two values.</summary>
  TKXRankedEntry = record
    Index: Integer;
    /// <summary>The plain counting of the words, weighed by where they are:
    /// a page must score above zero to be a result at all.</summary>
    Score: Double;
    /// <summary>What the results are ordered by.</summary>
    Rank: Double;
  end;

const
  /// <summary>Name of the deterministic documentation-search provider.</summary>
  KX_CHAT_PROVIDER_DOCSEARCH = 'docsearch';

  /// <summary>The ranking of a configuration that says nothing: every member
  /// but the pinning, as in the sibling desktop project.</summary>
  KX_DEF_SEARCH_RANKING = [srPhrase, srExactMatch, srDistinctTitles,
    srNormalizeHint, srCapKeywords];

  /// <summary>How a configuration names each member of
  /// <see cref="TKXSearchRanking" /> (<c>HelpChat/SearchRanking</c>).</summary>
  KX_SEARCH_RANKING_NAMES: array[TKXSearchRanking] of string = (
    'phrase', 'exactMatch', 'distinctTitles', 'normalizeHint', 'pinHintPage',
    'capKeywords');

/// <summary>
///  Searches the bundled documentation index for the pages best matching
///  <c>AQuery</c> (optionally biased by <c>AControllerType</c>, so a chat opened
///  from a List/Form view surfaces the matching framework page), most relevant
///  first, up to <c>AMaxPages</c> (&lt;= 0 defaults to 3). Returns <c>[]</c> when
///  the index is unavailable or nothing scores. Shared entry point for RAG
///  grounding: the Claude provider injects these pages into the system prompt.
/// </summary>
function KXSearchHelpPages(const AQuery, AControllerType: string;
  const AMaxPages: Integer; const AAreas: string = '';
  const ARanking: TKXSearchRankings = KX_DEF_SEARCH_RANKING): TArray<TKXHelpPage>;

/// <summary>
///  The ranking an assistant searches with: <c>HelpChat/SearchRanking</c> (or
///  the profile's), the names of the members separated by commas, semicolons
///  or spaces. A configuration that does not name it gets
///  <see cref="KX_DEF_SEARCH_RANKING" />; one that declares it empty gets the
///  plain counting of the words.
/// </summary>
function KXChatSearchRanking(const AProfile: string): TKXSearchRankings;

/// <summary>The members named in <c>AText</c> (commas, semicolons or spaces
/// between them, case ignored, an <c>sr</c> prefix accepted); names nobody
/// knows are ignored.</summary>
function KXChatSearchRankingFromText(const AText: string): TKXSearchRankings;

/// <summary>A page of the index, ready to be scored: what the loading of the
/// index does for each page, for a test or for code that builds an index by
/// itself.</summary>
function KXChatNewDocEntry(const ATitle, AUrl, ASummary, AText: string;
  const AKeywords: string = ''; const AAreas: string = ''): TKXDocEntry;

/// <summary>
///  The ranking itself, on the entries it is given and nothing else: up to
///  <c>AMaxPages</c> results (&lt;= 0 means 3), best first. The words of
///  <c>AQuery</c> and of <c>AHint</c> (the screen) are counted where they begin
///  a word, in the title, the keywords and the body, each weighed by its
///  rarity among <c>AEntries</c> - so a word every page has decides nothing -
///  and <c>ARanking</c> adds what it says. A page that no word reaches is not
///  a result.
/// </summary>
function KXChatRankDocEntries(const AEntries: TArray<TKXDocEntry>;
  const AQuery, AHint: string; const AMaxPages: Integer;
  const ARanking: TKXSearchRankings): TArray<TKXRankedEntry>;

/// <summary>The words of AText as the search sees them, not stemmed:
/// lowercase, split on anything that is not a letter or a digit, without
/// the words shorter than three characters and the stopwords.</summary>
function KXChatTokenizeWords(const AText: string): TArray<string>;

/// <summary>Truncating stemmer, language-neutral: eight characters or more keep
/// six, six or seven keep five, shorter ones stay whole. Brings singular and
/// plural, and most conjugations, to the same token without a dictionary for
/// each language — the documentation is English, the questions are not.</summary>
function KXChatStemToken(const AToken: string): string;

/// <summary>Lowercases, splits on anything that is not a letter or a digit,
/// drops words shorter than three characters and stopwords, and stems the
/// rest.</summary>
function KXChatTokenize(const AText: string): TArray<string>;

/// <summary>Counts the occurrences of ANeedle at the **start of a word** in
/// AHaystack (both already lowercased). Counting it anywhere would make "form"
/// match "information" and rank the wrong page.</summary>
function KXChatCountPrefixOccurrences(const AHaystack, ANeedle: string): Integer;

/// <summary>The passage of AText that answers: a window of characters around
/// each matching token, overlapping windows merged, pieces joined by an ellipsis,
/// the whole within AMaxChars. Returns the empty string when AText is already
/// shorter than the budget (the caller then uses it whole).</summary>
function KXChatBuildExcerpt(const AText, ALowerText: string;
  const ATokens: TArray<string>; const AMaxChars: Integer): string;

implementation

uses
  System.SysUtils,
  System.StrUtils,
  System.Classes,
  System.IOUtils,
  System.JSON,
  System.SyncObjs,
  System.Character,
  System.Generics.Collections,
  EF.Localization,
  EF.Logger,
  EF.Tree,
  Kitto.Config;

const
  /// <summary>Weight of a hit in the title: a page named like the question is
  /// the page about it.</summary>
  KX_DOC_TITLE_WEIGHT = 6.0;
  /// <summary>Weight of a hit in the page keywords (its headings): between the
  /// title and the body.</summary>
  KX_DOC_KEYWORD_WEIGHT = 3.0;
  /// <summary>Hits of one token in the body counted at most this many times, so
  /// a long page full of a common word does not bury the short page that
  /// answers.</summary>
  KX_DOC_BODY_HITS_CAP = 5;
  /// <summary>Hits of one token in the keywords counted at most this many
  /// times. A page reached from dozens of menu items repeats a common word in
  /// its keywords as many times, and without a cap it came before the page
  /// whose title and text are about the question - which the model then never
  /// received (measured in the sibling desktop project: the page asked for by
  /// its title came first 140 times out of 153 instead of 75).</summary>
  KX_DOC_KEYWORD_HITS_CAP = 3;
  /// <summary>Multiplier of the tokens coming from the screen context: they name
  /// the page the user is on and must beat the words of a generic question.</summary>
  KX_DOC_HINT_WEIGHT = 2.0;
  /// <summary>With srNormalizeHint, the distinct words of the screen that keep
  /// the whole KX_DOC_HINT_WEIGHT: a longer hint shares the weight of this
  /// many, so it cannot outweigh the words of the question.</summary>
  KX_DOC_HINT_BUDGET = 2;
  /// <summary>With srPhrase: two consecutive words of the question found next
  /// to each other in the title add their rarity this many times over.</summary>
  KX_DOC_PHRASE_WEIGHT = 3.0;
  /// <summary>With srPhrase: a title of two words or more (its last segment)
  /// written whole in the question adds the rarity of its words this many
  /// times over.</summary>
  KX_DOC_TITLE_MATCH_WEIGHT = 6.0;
  /// <summary>With srExactMatch: a word of the question that the stemming
  /// shortened, found unchanged in the title, adds its rarity this many times
  /// over - as much as a second hit in the title.</summary>
  KX_DOC_EXACT_WEIGHT = 6.0;
  /// <summary>Results when the caller asks for zero or fewer.</summary>
  KX_DOC_DEFAULT_MAX_PAGES = 3;
  /// <summary>Characters of context kept around each matching term.</summary>
  KX_DOC_EXCERPT_WINDOW = 600;
  /// <summary>Size of the excerpt handed to the provider, per page.</summary>
  KX_DOC_EXCERPT_MAXCHARS = 2000;

var
  FIndex: TArray<TKXDocEntry>;
  FLoaded: Boolean;
  FLoadLock: TCriticalSection;

const
  // The same list as the sibling desktop project.
  STOPWORDS: array[0..84] of string = (
    // English
    'the', 'and', 'for', 'with', 'that', 'this', 'from', 'how', 'can', 'you',
    'are', 'what', 'when', 'where', 'which', 'your', 'not', 'use', 'does', 'have',
    'into', 'about', 'there', 'their', 'will', 'would', 'should', 'want', 'need',
    'please', 'could',
    // Italian
    'come', 'che', 'per', 'con', 'non', 'una', 'uno', 'gli', 'dei', 'del',
    'della', 'delle', 'degli', 'nel', 'nella', 'nelle', 'negli', 'sul', 'sulla',
    'sullo', 'alla', 'allo', 'alle', 'agli', 'dalla', 'dallo', 'dal', 'tra', 'fra',
    'cosa', 'quando', 'dove', 'quale', 'quali', 'questo', 'questa', 'questi', 'queste',
    'posso', 'puoi', 'devo', 'deve', 'vorrei', 'voglio', 'viene', 'essere', 'sono',
    'fare', 'anche', 'oppure', 'tutti', 'tutte', 'mio', 'mia');

function IsStopWord(const AWord: string): Boolean;
var
  S: string;
begin
  for S in STOPWORDS do
    if S = AWord then
      Exit(True);
  Result := False;
end;

// Resolves the help index file: HelpChat/DocIndex if set, else
// Resources/help/kittox-help.json under the app home, then the system home.
function ResolveIndexPath: string;
var
  LConfigured: string;
begin
  LConfigured := TKConfig.Instance.Config.GetExpandedString('HelpChat/DocIndex');
  if (LConfigured <> '') and TFile.Exists(LConfigured) then
    Exit(LConfigured);
  Result := TPath.Combine(TKConfig.AppHomePath, 'Resources\help\kittox-help.json');
  if TFile.Exists(Result) then
    Exit;
  Result := TPath.Combine(TKConfig.SystemHomePath, 'Resources\help\kittox-help.json');
end;

// The index may or may not carry keywords: an index built before they existed
// is still valid, it simply scores on title and body alone.
function ReadKeywords(const AObj: TJSONObject): string;
var
  LValue: TJSONValue;
  LArray: TJSONArray;
  I: Integer;
begin
  Result := '';
  LValue := AObj.GetValue('keywords');
  if LValue = nil then
    Exit;
  if LValue is TJSONArray then
  begin
    LArray := TJSONArray(LValue);
    for I := 0 to LArray.Count - 1 do
      Result := Result + ' ' + LArray.Items[I].Value;
  end
  else
    Result := LValue.Value;
  Result := Trim(Result);
end;

// The areas a page declares. Like the keywords, they may simply not be there:
// an index built before areas existed, or a manual that has no areas at all,
// is still a valid index - every page of it belongs to everybody.
function ReadAreas(const AObj: TJSONObject): string;
var
  LValue: TJSONValue;
  LArray: TJSONArray;
  I: Integer;
begin
  Result := '';
  LValue := AObj.GetValue('areas');
  if LValue = nil then
    Exit;
  if LValue is TJSONArray then
  begin
    LArray := TJSONArray(LValue);
    for I := 0 to LArray.Count - 1 do
      Result := Result + ',' + Trim(LArray.Items[I].Value);
  end
  else
    Result := ',' + StringReplace(LValue.Value, ';', ',', [rfReplaceAll]);
  Result := Trim(Result);
  if Result <> '' then
    Result := KXChatNormalizeAreas(Result);
end;

procedure EnsureLoaded;
var
  LPath, LJson: string;
  LArray: TJSONArray;
  LValue: TJSONValue;
  LObj: TJSONObject;
  LList: TList<TKXDocEntry>;
  LEntry: TKXDocEntry;
  I: Integer;
begin
  if FLoaded then
    Exit;
  FLoadLock.Enter;
  try
    if FLoaded then
      Exit;
    FIndex := nil;
    try
      LPath := ResolveIndexPath;
      if TFile.Exists(LPath) then
      begin
        LJson := TFile.ReadAllText(LPath, TEncoding.UTF8);
        LArray := TJSONObject.ParseJSONValue(LJson) as TJSONArray;
        if LArray <> nil then
          try
            LList := TList<TKXDocEntry>.Create;
            try
              for I := 0 to LArray.Count - 1 do
              begin
                LValue := LArray.Items[I];
                if LValue is TJSONObject then
                begin
                  LObj := TJSONObject(LValue);
                  LEntry := KXChatNewDocEntry(LObj.GetValue<string>('title', ''),
                    LObj.GetValue<string>('url', ''), LObj.GetValue<string>('summary', ''),
                    LObj.GetValue<string>('text', ''), ReadKeywords(LObj));
                  LEntry.LAreas := ReadAreas(LObj);
                  if LEntry.Title <> '' then
                    LList.Add(LEntry);
                end;
              end;
              FIndex := LList.ToArray;
            finally
              LList.Free;
            end;
          finally
            LArray.Free;
          end;
      end;
    except
      // A missing/corrupt index must not break the chat: leave FIndex empty and
      // let Generate return a graceful fallback.
      FIndex := nil;
    end;
    FLoaded := True;
  finally
    FLoadLock.Leave;
  end;
end;

function KXChatStemToken(const AToken: string): string;
begin
  if AToken.Length >= 8 then
    Result := AToken.Substring(0, 6)
  else if AToken.Length >= 6 then
    Result := AToken.Substring(0, 5)
  else
    Result := AToken;
end;

function KXChatTokenize(const AText: string): TArray<string>;
var
  I: Integer;
begin
  // The stopword list is checked on the whole word, before stemming: stemming
  // it first would make "come" and "cosa" different tokens again.
  Result := KXChatTokenizeWords(AText);
  for I := 0 to High(Result) do
    Result[I] := KXChatStemToken(Result[I]);
end;

function KXChatTokenizeWords(const AText: string): TArray<string>;
var
  LList: TList<string>;
  LCur: string;
  C: Char;

  procedure Flush;
  begin
    if (LCur.Length >= 3) and not IsStopWord(LCur) then
      LList.Add(LCur);
    LCur := '';
  end;

begin
  LList := TList<string>.Create;
  try
    LCur := '';
    for C in AText.ToLower do
      if C.IsLetterOrDigit then
        LCur := LCur + C
      else
        Flush;
    Flush;
    Result := LList.ToArray;
  finally
    LList.Free;
  end;
end;

function Tokenize(const AText: string): TArray<string>;
begin
  Result := KXChatTokenize(AText);
end;

function KXChatCountPrefixOccurrences(const AHaystack, ANeedle: string): Integer;
var
  P: Integer;
begin
  Result := 0;
  if (ANeedle = '') or (AHaystack = '') then
    Exit;
  P := PosEx(ANeedle, AHaystack, 1);
  while P > 0 do
  begin
    // Only at the start of a word: counting anywhere would make "form" match
    // "information", and the page about information would win.
    if (P = 1) or not AHaystack[P - 1].IsLetterOrDigit then
      Inc(Result);
    P := PosEx(ANeedle, AHaystack, P + 1);
  end;
end;

/// <summary>Position (1-based) of the first occurrence of ANeedle at the start
/// of a word, or 0.</summary>
function FindPrefix(const AHaystack, ANeedle: string): Integer;
var
  P: Integer;
begin
  Result := 0;
  if (ANeedle = '') or (AHaystack = '') then
    Exit;
  P := PosEx(ANeedle, AHaystack, 1);
  while P > 0 do
  begin
    if (P = 1) or not AHaystack[P - 1].IsLetterOrDigit then
      Exit(P);
    P := PosEx(ANeedle, AHaystack, P + 1);
  end;
end;

// The title of a page whose title is a path ("Tables > Ports", "Tables › Ports"):
// its last segment.
function LeafOf(const ALowerTitle: string): string;
var
  P, Q: Integer;
begin
  P := ALowerTitle.LastIndexOf('>');
  Q := ALowerTitle.LastIndexOf(#$203A);
  if Q > P then
    P := Q;
  if P >= 0 then
    Result := Trim(ALowerTitle.Substring(P + 1))
  else
    Result := Trim(ALowerTitle);
end;

function KXChatNewDocEntry(const ATitle, AUrl, ASummary, AText, AKeywords,
  AAreas: string): TKXDocEntry;
begin
  Result := Default(TKXDocEntry);
  Result.Title := ATitle;
  Result.Url := AUrl;
  Result.Summary := ASummary;
  Result.Text := AText;
  Result.LTitle := ATitle.ToLower;
  Result.LKeywords := AKeywords.ToLower;
  Result.LText := AText.ToLower;
  if Trim(AAreas) <> '' then
    Result.LAreas := KXChatNormalizeAreas(AAreas);
  Result.LLeaf := LeafOf(Result.LTitle);
  Result.TitleWords := KXChatTokenizeWords(Result.LTitle);
  Result.LeafWords := KXChatTokenizeWords(Result.LLeaf);
end;

function KXChatSearchRankingFromText(const AText: string): TKXSearchRankings;
var
  LName: string;
  LMember: TKXSearchRanking;
begin
  Result := [];
  for LName in AText.Split([',', ';', ' ', #9, #10, #13], TStringSplitOptions.ExcludeEmpty) do
    for LMember := Low(TKXSearchRanking) to High(TKXSearchRanking) do
      if SameText(Trim(LName), KX_SEARCH_RANKING_NAMES[LMember]) or
         SameText(Trim(LName), 'sr' + KX_SEARCH_RANKING_NAMES[LMember]) then
        Include(Result, LMember);
end;

function KXChatSearchRanking(const AProfile: string): TKXSearchRankings;
var
  LNode: TEFNode;
  LText: string;
  I: Integer;
begin
  // The node, not its value: absent is the default, declared empty is none.
  LNode := TKConfig.Instance.Config.FindNode(KXChatSettingPath(AProfile, 'SearchRanking'));
  if not Assigned(LNode) then
    Exit(KX_DEF_SEARCH_RANKING);
  // One line ("phrase, exactMatch") or one child per member, as YAML makes
  // of a list written on several lines.
  LText := LNode.AsString;
  for I := 0 to LNode.ChildCount - 1 do
    LText := LText + ',' + LNode.Children[I].Name + ',' + LNode.Children[I].AsString;
  Result := KXChatSearchRankingFromText(LText);
end;

function KXChatBuildExcerpt(const AText, ALowerText: string;
  const ATokens: TArray<string>; const AMaxChars: Integer): string;
type
  TWindow = record
    Start, Stop: Integer; // 0-based, Stop exclusive
  end;
var
  LWindows: TList<TWindow>;
  LWindow, LOther: TWindow;
  LToken, LPiece: string;
  P, I, LLen, LHalf, LBudget: Integer;
  LMerged: Boolean;
  LSb: TStringBuilder;
begin
  Result := '';
  LLen := AText.Length;
  if (AMaxChars <= 0) or (LLen = 0) or (LLen <= AMaxChars) then
    Exit; // short enough: the caller uses the page as it is
  LHalf := KX_DOC_EXCERPT_WINDOW div 2;
  LWindows := TList<TWindow>.Create;
  try
    for LToken in ATokens do
    begin
      P := FindPrefix(ALowerText, LToken);
      if P <= 0 then
        Continue;
      LWindow.Start := P - 1 - LHalf;
      if LWindow.Start < 0 then
        LWindow.Start := 0;
      LWindow.Stop := P - 1 + LToken.Length + LHalf;
      if LWindow.Stop > LLen then
        LWindow.Stop := LLen;
      // Merge with an overlapping window instead of repeating the same text.
      LMerged := False;
      for I := 0 to LWindows.Count - 1 do
      begin
        LOther := LWindows[I];
        if (LWindow.Start <= LOther.Stop) and (LWindow.Stop >= LOther.Start) then
        begin
          if LWindow.Start < LOther.Start then
            LOther.Start := LWindow.Start;
          if LWindow.Stop > LOther.Stop then
            LOther.Stop := LWindow.Stop;
          LWindows[I] := LOther;
          LMerged := True;
          Break;
        end;
      end;
      if not LMerged then
        LWindows.Add(LWindow);
    end;
    if LWindows.Count = 0 then
      Exit;
    LSb := TStringBuilder.Create;
    try
      LBudget := AMaxChars;
      for I := 0 to LWindows.Count - 1 do
      begin
        if LBudget <= 0 then
          Break;
        LWindow := LWindows[I];
        LPiece := Copy(AText, LWindow.Start + 1, LWindow.Stop - LWindow.Start);
        if Length(LPiece) > LBudget then
          LPiece := Copy(LPiece, 1, LBudget);
        Dec(LBudget, Length(LPiece));
        if LSb.Length > 0 then
          LSb.Append(' ... ');
        LSb.Append(Trim(LPiece));
      end;
      Result := LSb.ToString;
    finally
      LSb.Free;
    end;
  finally
    LWindows.Free;
  end;
end;

// The prefix of the links to the manual. The default is the published
// documentation of the framework; an application that has a manual of its own
// says where it is published, or declares the node empty to say that it is not
// published at all - and then its pages are named without being linked.
function DocBaseUrl: string;
begin
  Result := TKConfig.Instance.Config.GetExpandedString('HelpChat/DocBaseUrl',
    'https://ethea.it/docs/kittox/');
  if (Result <> '') and not Result.EndsWith('/') then
    Result := Result + '/';
end;

function KXChatRankDocEntries(const AEntries: TArray<TKXDocEntry>;
  const AQuery, AHint: string; const AMaxPages: Integer;
  const ARanking: TKXSearchRankings): TArray<TKXRankedEntry>;

  // Word W of a title matches the stem S the way the counting does: W starts with S.
  function WordMatches(const AWord, AStem: string): Boolean;
  begin
    Result := AWord.StartsWith(AStem);
  end;

  function HasAdjacent(const AWords: TArray<string>; const AFirst, ASecond: string): Boolean;
  var
    K: Integer;
  begin
    for K := 0 to High(AWords) - 1 do
      if WordMatches(AWords[K], AFirst) and WordMatches(AWords[K + 1], ASecond) then
        Exit(True);
    Result := False;
  end;

  function HasWord(const AWords: TArray<string>; const AWord: string): Boolean;
  var
    W: string;
  begin
    for W in AWords do
      if W = AWord then
        Exit(True);
    Result := False;
  end;

var
  LWords, LTokens, LHintTokens, LDistinct: TArray<string>;
  LScores, LRank, LIdf: TArray<Double>;
  LUsed: TArray<Boolean>;
  LLeaves: TList<string>;
  LResult: TList<TKXRankedEntry>;
  LItem: TKXRankedEntry;
  LQueryCount, LMax, LBestIdx, LPinIdx, I, J, K, S, T, LDf, LTitleHits,
    LKeywordHits, LBodyHits: Integer;
  LBestRank, LWeight, LHintWeight, LRunIdf: Double;
  LToken, LHint, LHintLeaf: string;
  LRun, LDistinctOnly: Boolean;
begin
  Result := [];
  if Length(AEntries) = 0 then
    Exit;

  // Stems, not words: counting at the start of a word then matches the
  // inflected forms. The words of the question first, those of the screen
  // after; LWords keeps the words of the question as they were, index by index.
  LWords := KXChatTokenizeWords(AQuery);
  LTokens := Copy(LWords);
  for I := 0 to High(LTokens) do
    LTokens[I] := KXChatStemToken(LTokens[I]);
  LQueryCount := Length(LTokens);
  if AHint <> '' then
    LHintTokens := KXChatTokenize(AHint)
  else
    LHintTokens := nil;
  LHintWeight := KX_DOC_HINT_WEIGHT;
  if (srNormalizeHint in ARanking) and (Length(LHintTokens) > 0) then
  begin
    // Once per word, and a long hint shares the weight of KX_DOC_HINT_BUDGET words.
    LDistinct := nil;
    for LToken in LHintTokens do
      if not HasWord(LDistinct, LToken) then
        LDistinct := LDistinct + [LToken];
    LHintTokens := LDistinct;
    if Length(LHintTokens) > KX_DOC_HINT_BUDGET then
      LHintWeight := KX_DOC_HINT_WEIGHT * KX_DOC_HINT_BUDGET / Length(LHintTokens);
  end;
  LTokens := LTokens + LHintTokens;
  if Length(LTokens) = 0 then
    Exit;

  SetLength(LScores, Length(AEntries));
  SetLength(LRank, Length(AEntries));
  SetLength(LUsed, Length(AEntries));
  SetLength(LIdf, Length(LTokens));

  // Whether a page is a result at all: the plain counting, nothing capped.
  for I := 0 to High(AEntries) do
    for LToken in LTokens do
      LScores[I] := LScores[I] +
        KXChatCountPrefixOccurrences(AEntries[I].LTitle, LToken) * KX_DOC_TITLE_WEIGHT +
        KXChatCountPrefixOccurrences(AEntries[I].LKeywords, LToken) * KX_DOC_KEYWORD_WEIGHT +
        KXChatCountPrefixOccurrences(AEntries[I].LText, LToken);

  // The order: rare words weigh more (idf), body hits are capped - and keyword
  // hits too, with srCapKeywords - so the page about the topic beats the long
  // page that merely mentions a common word, and the page whose keywords
  // repeat it.
  for T := 0 to High(LTokens) do
  begin
    LToken := LTokens[T];
    if T >= LQueryCount then
      LWeight := LHintWeight
    else
      LWeight := 1;
    LDf := 0;
    for I := 0 to High(AEntries) do
      if (FindPrefix(AEntries[I].LTitle, LToken) > 0) or
         (FindPrefix(AEntries[I].LKeywords, LToken) > 0) or
         (FindPrefix(AEntries[I].LText, LToken) > 0) then
        Inc(LDf);
    if LDf = 0 then
      Continue;
    // Both numbers are the assistant's: the entries are already those of its
    // areas, so a word common in the manual and rare in the area weighs as a
    // rare one.
    LIdf[T] := Ln(1 + Length(AEntries) / LDf);
    for I := 0 to High(AEntries) do
    begin
      LTitleHits := KXChatCountPrefixOccurrences(AEntries[I].LTitle, LToken);
      LKeywordHits := KXChatCountPrefixOccurrences(AEntries[I].LKeywords, LToken);
      if (srCapKeywords in ARanking) and (LKeywordHits > KX_DOC_KEYWORD_HITS_CAP) then
        LKeywordHits := KX_DOC_KEYWORD_HITS_CAP;
      LBodyHits := KXChatCountPrefixOccurrences(AEntries[I].LText, LToken);
      if LBodyHits > KX_DOC_BODY_HITS_CAP then
        LBodyHits := KX_DOC_BODY_HITS_CAP;
      LRank[I] := LRank[I] + LIdf[T] * LWeight * (LTitleHits * KX_DOC_TITLE_WEIGHT +
        LKeywordHits * KX_DOC_KEYWORD_WEIGHT + LBodyHits);
    end;
  end;

  // What the title says beyond the single words: the words of the question
  // only, never those of the screen.
  if (ARanking * [srPhrase, srExactMatch] <> []) and (LQueryCount > 0) then
    for I := 0 to High(AEntries) do
    begin
      if LScores[I] <= 0 then
        Continue;
      if srPhrase in ARanking then
      begin
        // Two consecutive words of the question next to each other in the title.
        for T := 0 to LQueryCount - 2 do
          if (LIdf[T] > 0) and (LIdf[T + 1] > 0) and
             HasAdjacent(AEntries[I].TitleWords, LTokens[T], LTokens[T + 1]) then
            LRank[I] := LRank[I] + KX_DOC_PHRASE_WEIGHT * (LIdf[T] + LIdf[T + 1]);
        // A title of two words or more written whole in the question: the page
        // called like the question. Its last segment, for a title that is a path.
        K := Length(AEntries[I].LeafWords);
        if K >= 2 then
          for S := 0 to LQueryCount - K do
          begin
            LRun := True;
            LRunIdf := 0;
            for J := 0 to K - 1 do
              if WordMatches(AEntries[I].LeafWords[J], LTokens[S + J]) then
                LRunIdf := LRunIdf + LIdf[S + J]
              else
              begin
                LRun := False;
                Break;
              end;
            if LRun then
            begin
              LRank[I] := LRank[I] + KX_DOC_TITLE_MATCH_WEIGHT * LRunIdf;
              Break;
            end;
          end;
      end;
      if srExactMatch in ARanking then
        // A word the stemming shortened ("loading" -> "loadi"), unchanged in
        // the title: the page about it, not the one about a sibling word.
        for T := 0 to LQueryCount - 1 do
          if (LWords[T] <> LTokens[T]) and (LIdf[T] > 0) and
             HasWord(AEntries[I].TitleWords, LWords[T]) then
            LRank[I] := LRank[I] + KX_DOC_EXACT_WEIGHT * LIdf[T];
    end;

  LMax := AMaxPages;
  if LMax <= 0 then
    LMax := KX_DOC_DEFAULT_MAX_PAGES;

  // The page of the screen, when asked for: the one whose title is the hint or
  // its last segment, the best ranked if several are.
  LPinIdx := -1;
  if (srPinHintPage in ARanking) and (Trim(AHint) <> '') then
  begin
    LHint := Trim(AHint).ToLower;
    LHintLeaf := LeafOf(LHint);
    for I := 0 to High(AEntries) do
      if ((Trim(AEntries[I].LTitle) = LHint) or (AEntries[I].LLeaf = LHintLeaf)) and
         ((LPinIdx < 0) or (LRank[I] > LRank[LPinIdx])) then
        LPinIdx := I;
  end;

  LResult := TList<TKXRankedEntry>.Create;
  LLeaves := TList<string>.Create;
  try
    // Greedy top-N by rank; a page must score above zero to be a result at all.
    for J := 1 to LMax do
    begin
      LBestIdx := -1;
      if (J = 1) and (LPinIdx >= 0) then
        LBestIdx := LPinIdx
      else
      begin
        // With distinct titles a title already taken waits until no other page
        // scores; a page with no title of its own never waits.
        LDistinctOnly := srDistinctTitles in ARanking;
        repeat
          LBestRank := 0;
          for I := 0 to High(AEntries) do
            if (not LUsed[I]) and (LScores[I] > 0) and (LRank[I] > LBestRank) and
               not (LDistinctOnly and (AEntries[I].LLeaf <> '') and
                    LLeaves.Contains(AEntries[I].LLeaf)) then
            begin
              LBestRank := LRank[I];
              LBestIdx := I;
            end;
          if (LBestIdx >= 0) or not LDistinctOnly then
            Break;
          LDistinctOnly := False;
        until False;
      end;
      if LBestIdx < 0 then
        Break;
      LUsed[LBestIdx] := True;
      LLeaves.Add(AEntries[LBestIdx].LLeaf);
      LItem.Index := LBestIdx;
      LItem.Score := LScores[LBestIdx];
      LItem.Rank := LRank[LBestIdx];
      LResult.Add(LItem);
    end;
    Result := LResult.ToArray;
  finally
    LLeaves.Free;
    LResult.Free;
  end;
end;

function KXSearchHelpPages(const AQuery, AControllerType: string;
  const AMaxPages: Integer; const AAreas: string;
  const ARanking: TKXSearchRankings): TArray<TKXHelpPage>;
var
  LIndex, LVisible: TArray<TKXDocEntry>;
  LRanked: TArray<TKXRankedEntry>;
  LTokens: TArray<string>;
  LAreas, LBase, LLog: string;
  LEntry: TKXDocEntry;
  I: Integer;
  LPage: TKXHelpPage;
begin
  Result := [];
  EnsureLoaded;
  LIndex := FIndex;
  if Length(LIndex) = 0 then
    Exit;

  // The areas this assistant reads. A page that belongs to none is everybody's,
  // and an assistant that declares none reads the whole manual. The pages of
  // other areas are left out before the ranking, not after: the rarity of a
  // word is measured on the pages this assistant reads.
  LAreas := KXChatNormalizeAreas(AAreas);
  if LAreas = '' then
    LVisible := LIndex
  else
  begin
    LVisible := nil;
    for LEntry in LIndex do
      if KXChatAreaMatches(LEntry.LAreas, LAreas) then
        LVisible := LVisible + [LEntry];
  end;

  // The words of the screen the chat was opened from name the page the user is
  // on and must beat the words of a generic "how do I use this screen?".
  LRanked := KXChatRankDocEntries(LVisible, AQuery, AControllerType, AMaxPages, ARanking);
  if Length(LRanked) = 0 then
    Exit;

  LTokens := KXChatTokenize(AQuery) + KXChatTokenize(AControllerType);
  LBase := DocBaseUrl;
  SetLength(Result, Length(LRanked));
  LLog := '';
  for I := 0 to High(LRanked) do
  begin
    LEntry := LVisible[LRanked[I].Index];
    LPage := Default(TKXHelpPage);
    LPage.Title := LEntry.Title;
    // No base: the manual of this application is not published anywhere, and
    // a page of it has no address. Half an address - 'invoices.html' against
    // the root of the application - is a link that leads to a 404, which is
    // worse for the user than a page named and not linked.
    if LBase = '' then
      LPage.Url := ''
    else
      LPage.Url := LBase + LEntry.Url;
    LPage.Summary := LEntry.Summary;
    // The passage that answers, not the first paragraph of a long page.
    LPage.Excerpt := KXChatBuildExcerpt(LEntry.Text, LEntry.LText, LTokens,
      KX_DOC_EXCERPT_MAXCHARS);
    LPage.Text := LEntry.Text;
    LPage.Rank := LRanked[I].Rank;
    Result[I] := LPage;
    LLog := LLog + Format(' [%s %.1f/%.2f]', [LEntry.Title, LRanked[I].Score, LRanked[I].Rank]);
  end;
  // The pages found, not the words of the question: those are the user's,
  // and a log is read by others.
  TEFLogger.Instance.Log(Format('Help Chat: search (%d characters):', [Length(AQuery)]) + LLog,
    TEFLogger.LOG_DETAILED);
end;

{ TKXDocSearchProvider }

function TKXDocSearchProvider.GetName: string;
begin
  Result := KX_CHAT_PROVIDER_DOCSEARCH;
end;

function TKXDocSearchProvider.Generate(const AHistory: TArray<TKXChatMessage>;
  const AContext: TKXChatContext; const AOnToken: TKXChatTokenProc;
  const ACancel: IKXChatCancelToken): string;
var
  LQuestion, LBody: string;
  LPages: TArray<TKXHelpPage>;
  I: Integer;
begin
  EnsureLoaded;

  // The last user message is the question.
  LQuestion := '';
  for I := High(AHistory) downto Low(AHistory) do
    if AHistory[I].Role = crUser then
    begin
      LQuestion := AHistory[I].Content;
      Break;
    end;

  // Without DocBaseUrl there is no manual to link: the sentences end before
  // the link, instead of offering one that leads nowhere.
  if (Length(FIndex) = 0) then
  begin
    if DocBaseUrl = '' then
      Exit(_('The help index is not available.'));
    Exit(Format(_('The help index is not available. See the [documentation](%s).'),
      [DocBaseUrl]));
  end;

  // Same search the AI provider grounds on: one scoring, one behaviour.
  // Restricted to the areas of the manual this assistant reads, if it says.
  LPages := KXSearchHelpPages(LQuestion, AContext.ControllerType, 2,
    KXChatSetting(AContext.Profile, 'DocAreas'), KXChatSearchRanking(AContext.Profile));
  if Length(LPages) = 0 then
  begin
    if DocBaseUrl = '' then
      Exit(_('I could not find a specific page for your question.'));
    Exit(Format(_('I could not find a specific page for your question. Browse the [documentation](%s).'),
      [DocBaseUrl]));
  end;

  // The passage that answers when the page is long, the summary when it is not.
  LBody := LPages[0].Excerpt;
  if Trim(LBody) = '' then
    LBody := LPages[0].Summary;

  // Markdown: the chat renderer turns links and bold into safe HTML.
  Result := Format('**%s**'#10#10'%s', [LPages[0].Title, LBody]);
  if LPages[0].Url <> '' then
    Result := Result + Format(#10#10'[%s](%s)', [_('Read more'), LPages[0].Url]);

  if Length(LPages) > 1 then
  begin
    if LPages[1].Url <> '' then
      Result := Result + Format(#10#10'%s [%s](%s)',
        [_('See also:'), LPages[1].Title, LPages[1].Url])
    else
      Result := Result + Format(#10#10'%s %s', [_('See also:'), LPages[1].Title]);
  end;
end;

initialization
  FLoadLock := TCriticalSection.Create;
  TKXChatProviderRegistry.RegisterProvider(KX_CHAT_PROVIDER_DOCSEARCH, TKXDocSearchProvider);

finalization
  if TKXChatProviderRegistry.IsRegistered(KX_CHAT_PROVIDER_DOCSEARCH) then
    TKXChatProviderRegistry.UnregisterProvider(KX_CHAT_PROVIDER_DOCSEARCH);
  FLoadLock.Free;

end.
