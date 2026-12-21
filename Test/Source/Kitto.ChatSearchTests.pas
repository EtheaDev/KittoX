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
///  What the help chat answers depends on how the documentation is searched,
///  and the search is made of four pure steps: stemming, tokenizing, counting a
///  term at the start of a word, and cutting the passage that answers out of a
///  long page. They are tested here on their own, without an index, a config or
///  a provider.
/// </summary>
unit Kitto.ChatSearchTests;

interface

uses
  DUnitX.TestFramework,
  Kitto.Chat.DocSearch;

type
  [TestFixture]
  TKXChatSearchTests = class
  public
    /// <summary>Truncation by length: long words lose more, short ones nothing.</summary>
    [Test]
    procedure Stem_TruncatesByLength;
    /// <summary>Singular and plural, and a conjugation, reach the same token.</summary>
    [Test]
    procedure Stem_BringsFormsTogether;
    /// <summary>Lowercase, no short words, no stopwords, everything stemmed.</summary>
    [Test]
    procedure Tokenize_DropsNoiseAndStems;
    /// <summary>A term is counted where a word begins, not inside another word.</summary>
    [Test]
    procedure CountPrefix_OnlyAtWordStart;
    /// <summary>A page shorter than the budget is left to the caller.</summary>
    [Test]
    procedure Excerpt_ShortPage_IsEmpty;
    /// <summary>A long page gives back the passage around the term, within budget.</summary>
    [Test]
    procedure Excerpt_LongPage_KeepsTheMatchingPassage;
    /// <summary>Two distant terms give two pieces, joined by an ellipsis.</summary>
    [Test]
    procedure Excerpt_TwoMatches_AreJoined;
  end;

  /// <summary>
  ///  The ranking of the search, on an index of its own: the cases that each
  ///  member of <c>TKXSearchRanking</c> exists for, the same ones the sibling
  ///  desktop project tests, each asserted with the member off - where the
  ///  wrong page wins - and on.
  /// </summary>
  [TestFixture]
  TKXChatRankingTests = class
  strict private
    FEntries: TArray<TKXDocEntry>;
    procedure AddPage(const ATitle, AUrl, AText: string; const AKeywords: string = '');
    procedure AddFillers;
    function FirstTitle(const AQuery, AHint: string; const ARanking: TKXSearchRankings): string;
    function Titles(const AQuery, AHint: string; const AMax: Integer;
      const ARanking: TKXSearchRankings): string;
  public
    [Setup]
    procedure Setup;
    [Test]
    procedure Default_IsEverythingButThePin;
    [Test]
    procedure Names_AreReadAsTheConfigurationWritesThem;
    [Test]
    procedure RareWord_OutweighsACommonOne;
    [Test]
    procedure NoWordReachesIt_IsNoResult;
    [Test]
    procedure Phrase_TitleCalledLikeTheQuestion_Wins;
    [Test]
    procedure ExactMatch_PrefersTheUnstemmedWord;
    [Test]
    procedure DistinctTitles_LetsTheSecondTopicIn;
    [Test]
    procedure DistinctTitles_FallsBackToRepeatedTitles;
    [Test]
    procedure NormalizeHint_LongHintDoesNotDrownTheQuestion;
    [Test]
    procedure PinHintPage_PutsTheScreenPageFirst;
    [Test]
    procedure CapKeywords_RepeatedKeywordDoesNotBuryTheGuide;
    [Test]
    procedure CapKeywords_KeywordStillOutweighsTheBody;
  end;

implementation

uses
  System.SysUtils,
  Kitto.Chat.Provider;

procedure TKXChatSearchTests.Stem_TruncatesByLength;
begin
  Assert.AreEqual('config', KXChatStemToken('configure'), '9 characters keep 6');
  Assert.AreEqual('calend', KXChatStemToken('calendar'), '8 characters keep 6');
  Assert.AreEqual('filte', KXChatStemToken('filter'), '6 characters keep 5');
  Assert.AreEqual('panel', KXChatStemToken('panel'), 'shorter words are left alone');
  Assert.AreEqual('', KXChatStemToken(''));
end;

procedure TKXChatSearchTests.Stem_BringsFormsTogether;
begin
  Assert.AreEqual(KXChatStemToken('calendar'), KXChatStemToken('calendars'),
    'singular and plural must score the same page');
  Assert.AreEqual(KXChatStemToken('configure'), KXChatStemToken('configuration'));
  Assert.AreNotEqual(KXChatStemToken('calendar'), KXChatStemToken('controller'),
    'truncation must not make different words equal');
end;

procedure TKXChatSearchTests.Tokenize_DropsNoiseAndStems;
var
  LTokens: TArray<string>;
begin
  LTokens := KXChatTokenize('How can I configure the Calendar panel?');
  Assert.AreEqual(3, Integer(Length(LTokens)), 'how/can/the are stopwords, "I" is too short');
  Assert.AreEqual('config', LTokens[0]);
  Assert.AreEqual('calend', LTokens[1]);
  Assert.AreEqual('panel', LTokens[2]);
  Assert.AreEqual(0, Integer(Length(KXChatTokenize('how can I use this?'))),
    'a question made of noise alone produces nothing');
end;

procedure TKXChatSearchTests.CountPrefix_OnlyAtWordStart;
begin
  // "form" is in "information" too, but a page about information is not a page
  // about forms: counting it there would rank the wrong page.
  Assert.AreEqual(2, KXChatCountPrefixOccurrences('information form forms', 'form'));
  Assert.AreEqual(0, KXChatCountPrefixOccurrences('information', 'form'));
  Assert.AreEqual(1, KXChatCountPrefixOccurrences('form', 'form'), 'the start of the text counts');
  Assert.AreEqual(0, KXChatCountPrefixOccurrences('anything', ''));
  Assert.AreEqual(0, KXChatCountPrefixOccurrences('', 'form'));
end;

procedure TKXChatSearchTests.Excerpt_ShortPage_IsEmpty;
var
  LText: string;
begin
  LText := 'A short page about the calendar panel.';
  Assert.AreEqual('', KXChatBuildExcerpt(LText, LText.ToLower, ['calend'], 2000),
    'nothing to cut: the caller uses the page as it is');
end;

procedure TKXChatSearchTests.Excerpt_LongPage_KeepsTheMatchingPassage;
var
  LText, LExcerpt: string;
begin
  LText := StringOfChar('x', 3000) + ' thecalendarpanel ' + StringOfChar('y', 3000);
  LExcerpt := KXChatBuildExcerpt(LText, LText.ToLower, ['thecal'], 1000);
  Assert.IsTrue(LExcerpt.Contains('thecalendarpanel'), 'the passage that answers must be in it');
  Assert.IsTrue(Length(LExcerpt) <= 1000, 'the budget is a budget');
  Assert.IsTrue(Length(LExcerpt) > 0);
end;

procedure TKXChatSearchTests.Excerpt_TwoMatches_AreJoined;
var
  LText, LExcerpt: string;
begin
  LText := 'alpha ' + StringOfChar('x', 4000) + ' omega ' + StringOfChar('y', 4000);
  LExcerpt := KXChatBuildExcerpt(LText, LText.ToLower, ['alpha', 'omega'], 2000);
  Assert.IsTrue(LExcerpt.Contains('alpha'));
  Assert.IsTrue(LExcerpt.Contains('omega'));
  Assert.IsTrue(LExcerpt.Contains('...'), 'distant pieces are joined by an ellipsis');
end;

{ TKXChatRankingTests }

const
  ALL_OFF: TKXSearchRankings = [];

procedure TKXChatRankingTests.Setup;
begin
  FEntries := nil;
end;

procedure TKXChatRankingTests.AddPage(const ATitle, AUrl, AText, AKeywords: string);
begin
  FEntries := FEntries + [KXChatNewDocEntry(ATitle, AUrl, '', AText, AKeywords)];
end;

procedure TKXChatRankingTests.AddFillers;
begin
  // Pages about nothing the questions ask, so that a word of two pages is rare
  // enough to matter.
  AddPage('Getting Started', 'start.md', 'Install the application and log in.');
  AddPage('Keyboard Shortcuts', 'keys.md', 'Every key the windows understand.');
  AddPage('Release History', 'history.md', 'What changed in every version.');
end;

function TKXChatRankingTests.FirstTitle(const AQuery, AHint: string;
  const ARanking: TKXSearchRankings): string;
var
  LRanked: TArray<TKXRankedEntry>;
begin
  LRanked := KXChatRankDocEntries(FEntries, AQuery, AHint, 3, ARanking);
  if Length(LRanked) = 0 then
    Exit('');
  Result := FEntries[LRanked[0].Index].Title;
end;

function TKXChatRankingTests.Titles(const AQuery, AHint: string; const AMax: Integer;
  const ARanking: TKXSearchRankings): string;
var
  LItem: TKXRankedEntry;
begin
  Result := '';
  for LItem in KXChatRankDocEntries(FEntries, AQuery, AHint, AMax, ARanking) do
    Result := Result + FEntries[LItem.Index].Title + '|';
end;

procedure TKXChatRankingTests.Default_IsEverythingButThePin;
begin
  Assert.IsTrue(KX_DEF_SEARCH_RANKING = [srPhrase, srExactMatch, srDistinctTitles,
    srNormalizeHint, srCapKeywords], 'pinning is opt-in');
  Assert.IsTrue(KXChatSearchRankingFromText(KX_HELPCHAT_DEF_SEARCHRANKING) = KX_DEF_SEARCH_RANKING,
    'the default written in the configuration node is the same set');
end;

procedure TKXChatRankingTests.Names_AreReadAsTheConfigurationWritesThem;
begin
  Assert.IsTrue(KXChatSearchRankingFromText('phrase, exactMatch, distinctTitles, ' +
    'normalizeHint, capKeywords') = KX_DEF_SEARCH_RANKING, 'the names of the default');
  Assert.IsTrue(KXChatSearchRankingFromText('PinHintPage;srPhrase  unknown') =
    [srPinHintPage, srPhrase], 'case, separators and prefix do not matter, unknown names are ignored');
  Assert.IsTrue(KXChatSearchRankingFromText('') = ALL_OFF, 'nothing named, nothing added');
end;

procedure TKXChatRankingTests.RareWord_OutweighsACommonOne;
begin
  // "report" is on every page and decides nothing; "pivot" is on one.
  AddPage('Reports', 'reports.md', 'Report report report report report: every report.');
  AddPage('Pivot Tables', 'pivot.md', 'A pivot of the report.');
  AddPage('Printing', 'print.md', 'Print the report.');
  AddPage('Exporting', 'export.md', 'Export the report.');
  Assert.AreEqual('Pivot Tables', FirstTitle('pivot report', '', ALL_OFF),
    'the rare word decides, not the one that every page repeats');
end;

procedure TKXChatRankingTests.NoWordReachesIt_IsNoResult;
begin
  AddFillers;
  Assert.AreEqual('', Titles('spaceship', '', 3, KX_DEF_SEARCH_RANKING));
  Assert.AreEqual('', Titles('', '', 3, KX_DEF_SEARCH_RANKING), 'no words, no results');
end;

procedure TKXChatRankingTests.Phrase_TitleCalledLikeTheQuestion_Wins;
const
  QUERY = 'How do I set the billing profile?';
begin
  AddFillers;
  AddPage('Billing Profile', 'billing-profile.md', 'Settings of the account.');
  AddPage('Billing', 'billing.md',
    'Billing billing billing billing billing: each profile, the profile of a ' +
    'customer, profile after profile, the last profile.');
  Assert.AreEqual('Billing', FirstTitle(QUERY, '', ALL_OFF),
    'the words apart win without the phrase');
  Assert.AreEqual('Billing Profile', FirstTitle(QUERY, '', [srPhrase]));
end;

procedure TKXChatRankingTests.ExactMatch_PrefersTheUnstemmedWord;
const
  QUERY = 'item_loading';
begin
  AddFillers;
  AddPage('Item_Loading', 'item-loading.md', 'Fires while the item is prepared.');
  AddPage('Item_Loaded', 'item-loaded.md',
    'Fires after the item finished loading: loading done, no loading left, ' +
    'loading over, loading complete.', 'item loading events');
  Assert.AreEqual('Item_Loaded', FirstTitle(QUERY, '', ALL_OFF),
    'the sibling page wins on the stem');
  Assert.AreEqual('Item_Loading', FirstTitle(QUERY, '', [srExactMatch]));
end;

procedure TKXChatRankingTests.DistinctTitles_LetsTheSecondTopicIn;
const
  QUERY = 'How does item_loading differ from item_loaded?';
  BODY = 'The item is loaded: item loaded, item loaded, item loaded, item loaded, item loaded.';
begin
  AddFillers;
  AddPage('Section A > Item_Loaded', 'a/item-loaded.md', BODY);
  AddPage('Section B > Item_Loaded', 'b/item-loaded.md', BODY);
  AddPage('Section C ' + #$203A + ' Item_Loaded', 'c/item-loaded.md', BODY);
  AddPage('Item_Loading', 'item-loading.md', 'Before.');
  Assert.DoesNotContain(Titles(QUERY, '', 3, ALL_OFF), 'Item_Loading|',
    'one topic in three sections takes every place');
  Assert.Contains(Titles(QUERY, '', 3, [srDistinctTitles]), 'Item_Loading|',
    'the second topic gets in, "›" and ">" being the same separator');
end;

procedure TKXChatRankingTests.DistinctTitles_FallsBackToRepeatedTitles;
begin
  AddPage('Section A > Item_Loaded', 'a/item-loaded.md', 'The item is loaded.');
  AddPage('Section B > Item_Loaded', 'b/item-loaded.md', 'The item is loaded.');
  AddPage('Keyboard Shortcuts', 'keys.md', 'Every key.');
  Assert.AreEqual(2, Integer(Length(KXChatRankDocEntries(FEntries, 'item loaded', '', 3,
    [srDistinctTitles]))), 'a repeated title still comes when nothing else scores');
end;

procedure TKXChatRankingTests.NormalizeHint_LongHintDoesNotDrownTheQuestion;
const
  QUERY = 'How do I export to Excel?';
  HINT = 'Orders > Customers > Invoices > Payments';
begin
  AddFillers;
  AddPage('Export to Excel', 'export.md',
    'Export export export export export the grid to Excel excel excel excel excel.');
  AddPage('Orders and Customers', 'orders.md', 'The two lists.');
  Assert.AreEqual('Orders and Customers', FirstTitle(QUERY, HINT, ALL_OFF),
    'four words of the screen, each weighing double, beat the question');
  Assert.AreEqual('Export to Excel', FirstTitle(QUERY, HINT, [srNormalizeHint]));
  // A hint of one word keeps its whole weight.
  Assert.AreEqual(FirstTitle(QUERY, 'Orders', ALL_OFF), FirstTitle(QUERY, 'Orders', [srNormalizeHint]));
end;

procedure TKXChatRankingTests.PinHintPage_PutsTheScreenPageFirst;
const
  QUERY = 'Show me an example';
  HINT = 'Sales > Customers';
begin
  AddFillers;
  AddPage('Customers', 'customers.md', 'The list of the companies.');
  AddPage('Examples', 'examples.md',
    'An example, another example, one more example, the example, a last example.', 'example');
  Assert.AreEqual('Examples', FirstTitle(QUERY, HINT, ALL_OFF));
  Assert.AreEqual('Customers', FirstTitle(QUERY, HINT, [srPinHintPage]),
    'the page whose title is the last segment of the hint comes first');
  Assert.AreEqual('Customers', FirstTitle(QUERY, 'Customers', [srPinHintPage]),
    'and the page whose title is the hint');
  Assert.AreEqual('Examples', FirstTitle(QUERY, 'Nothing like it', [srPinHintPage]),
    'no such page: the ranking as it is');
end;

procedure TKXChatRankingTests.CapKeywords_RepeatedKeywordDoesNotBuryTheGuide;
const
  QUERY = 'How do I print the invoice?';
var
  LKeywords: string;
  I: Integer;
begin
  AddFillers;
  LKeywords := '';
  for I := 1 to 30 do
    LKeywords := LKeywords + 'Sales > Invoice > Entry ' + IntToStr(I) + '; ';
  AddPage('Documents Group', 'group.md', 'The documents of the group.', LKeywords);
  AddPage('Print the Invoice', 'print-invoice.md', 'To print the invoice open it and press Print.');
  Assert.AreEqual('Print the Invoice', FirstTitle(QUERY, '', KX_DEF_SEARCH_RANKING),
    'the keyword hits are capped: the page about the question wins');
  Assert.AreEqual('Documents Group', FirstTitle(QUERY, '', KX_DEF_SEARCH_RANKING - [srCapKeywords]),
    'uncapped, the repeated keyword buries the guide');
end;

procedure TKXChatRankingTests.CapKeywords_KeywordStillOutweighsTheBody;
const
  QUERY = 'archive';
begin
  // One keyword hit is 3 * idf, two body hits 2 * idf: the cap leaves the
  // weight of a keyword alone.
  AddFillers;
  AddPage('Notes', 'notes.md', 'Old notes go to the archive, the archive keeps them.');
  AddPage('Storage', 'storage.md', 'Where the files go.', 'archive');
  Assert.AreEqual('Storage', FirstTitle(QUERY, '', KX_DEF_SEARCH_RANKING));
  Assert.AreEqual('Storage', FirstTitle(QUERY, '', [srCapKeywords]));
end;

initialization
  TDUnitX.RegisterTestFixture(TKXChatSearchTests);
  TDUnitX.RegisterTestFixture(TKXChatRankingTests);

end.
