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
unit Kitto.UserFormatsTests;

interface

uses
  System.SysUtils,
  DUnitX.TestFramework;

type
  /// <summary>
  ///  The reader of the UserFormats node: both the short keys (Decimal,
  ///  Thousand) and the long ones (DecimalSeparator, ThousandSeparator) are
  ///  declared, so both must be read.
  /// </summary>
  [TestFixture]
  TKUserFormatsReaderTests = class
  public
    [Test]
    procedure ShortKeys_AreRead;

    /// <summary>
    ///  The long keys were declared as aliases (and used by the
    ///  SportClubManager example) but ReadConfig read only the short ones, so
    ///  a Config.yaml written with the long keys kept the OS separators.
    /// </summary>
    [Test]
    procedure LongKeys_AreRead;

    [Test]
    procedure ShortKey_WinsOverLongKey;
  end;

  /// <summary>
  ///  TKConfig.UserFormatSettings built from the UserFormats node of a real
  ///  Config.yaml (written to a temp folder): what grids, forms and templates
  ///  use to show dates, times and numbers.
  /// </summary>
  [TestFixture]
  TKConfigUserFormatsTests = class
  strict private
    FTempPath: string;
    FConfigFileName: string;
    FSavedFormatSettings: TFormatSettings;
    procedure WriteConfig(const AUserFormats: string);
  public
    [Setup]
    procedure Setup;
    [TearDown]
    procedure TearDown;

    [Test]
    procedure DateAndTime_FollowUserFormats;

    /// <summary>
    ///  A config reload (InvalidateConfig) refreshed the UserFormats reader but
    ///  not UserFormatSettings, which kept the date format read the first time.
    /// </summary>
    [Test]
    procedure DateFormat_FollowsConfigReload;

    [Test]
    procedure NumberSeparators_FromShortKeys;

    [Test]
    procedure NumberSeparators_FromLongKeys;
  end;

  /// <summary>
  ///  Formats of a session, key by key: the first non-empty level wins among
  ///  user preference (AuthData item named in UserFields), session language,
  ///  its base language, root of UserFormats, OS locale.
  /// </summary>
  [TestFixture]
  TKUserFormatsResolutionTests = class
  public
    [Test]
    procedure NoLanguagesNoUserFields_RootAsToday;
    [Test]
    procedure Language_OverridesRoot_KeyByKey;
    [Test]
    procedure RegionalLanguage_FallsBackToBase;
    [Test]
    procedure RegionalLanguage_OwnEntryWins;
    [Test]
    procedure UnknownLanguage_UsesRoot;
    [Test]
    procedure UserPreference_WinsOverLanguage;
    [Test]
    procedure EmptyUserValue_FallsThrough;
    [Test]
    procedure InvalidUserValue_FallsThroughWithoutError;
    [Test]
    procedure NothingAnywhere_KeepsOSLocale;
    [Test]
    procedure SessionObject_FormatsAndPickerData;
  end;

  /// <summary>
  ///  BaseLanguageId must make the choice gnugettext makes when a regional
  ///  catalog is missing (TDomain.OpenMoFile: the first two letters), so that
  ///  formats and translations fall back to the same language.
  /// </summary>
  [TestFixture]
  TKBaseLanguageTests = class
  public
    [Test]
    [TestCase('it', 'it')]
    [TestCase('it_IT', 'it_IT')]
    [TestCase('de_AT', 'de_AT')]
    [TestCase('de-CH', 'de-CH')]
    [TestCase('es_ES', 'es_ES')]
    [TestCase('pt_BR', 'pt_BR')]
    [TestCase('en-US', 'en-US')]
    [TestCase('DE_at', 'DE_at')]
    procedure SameChoiceAsGnuGettext(const ALanguageId: string);
  end;

  /// <summary>
  ///  The formats reach the code that runs below the web layer and outside a
  ///  session: AsString of dates (EF.Tree, through EFUserFormatSettingsProvider)
  ///  and the worker thread of a background job (SetThreadUserFormats).
  /// </summary>
  [TestFixture]
  TKUserFormatsReachTests = class
  public
    [Test]
    procedure AsString_UsesTheProvidedFormats;
    [Test]
    procedure AsString_ParsesBackWhatItWrote;
    [Test]
    procedure JobThread_SeesTheSubmitterFormats;
  end;

  /// <summary>The date and time formats that a field can show and parse.</summary>
  [TestFixture]
  TKUserFormatsValidationTests = class
  public
    [Test]
    [TestCase('dd/mm/yyyy', 'dd/mm/yyyy')]
    [TestCase('d/m/yy', 'd/m/yy')]
    [TestCase('mm/dd/yyyy', 'mm/dd/yyyy')]
    [TestCase('dd.mm.yyyy', 'dd.mm.yyyy')]
    [TestCase('yyyy-mm-dd', 'yyyy-mm-dd')]
    [TestCase('dd mm yyyy', 'dd mm yyyy')]
    [TestCase('DD/MM/YYYY', 'DD/MM/YYYY')]
    procedure ValidDate(const AFormat: string);

    [Test]
    [TestCase('empty', '')]
    [TestCase('month name', 'dd/mmm/yyyy')]
    [TestCase('day name', 'ddd dd/mm/yyyy')]
    [TestCase('one-letter year', 'dd/mm/y')]
    [TestCase('mixed separators', 'dd/mm.yyyy')]
    [TestCase('missing year', 'dd/mm')]
    [TestCase('day twice', 'dd/dd/yyyy')]
    [TestCase('other separator', 'dd_mm_yyyy')]
    [TestCase('no separator', 'ddmmyyyy')]
    [TestCase('with time', 'dd/mm/yyyy hh:nn')]
    procedure InvalidDate(const AFormat: string);

    [Test]
    [TestCase('hh:nn', 'hh:nn')]
    [TestCase('hh:mm', 'hh:mm')]
    [TestCase('h:nn', 'h:nn')]
    [TestCase('hh:nn:ss', 'hh:nn:ss')]
    [TestCase('hh.nn', 'hh.nn')]
    [TestCase('h:nn ampm', 'h:nn ampm')]
    [TestCase('hh:nn am/pm', 'hh:nn am/pm')]
    procedure ValidTime(const AFormat: string);

    [Test]
    [TestCase('empty', '')]
    [TestCase('no minutes', 'hh')]
    [TestCase('bad token', 'hh:xx')]
    [TestCase('mixed separators', 'hh:nn.ss')]
    procedure InvalidTime(const AFormat: string);

    [Test]
    procedure InvalidRootDate_RaisesWithKeyAndValue;
    [Test]
    procedure InvalidLanguageDate_RaisesWithKeyAndValue;
    [Test]
    procedure InvalidRootTime_Raises;
  end;

  /// <summary>Delphi date/time tokens to flatpickr tokens.</summary>
  [TestFixture]
  TKUserFormatsPickerTests = class
  public
    [Test]
    [TestCase('dd/mm/yyyy', 'dd/mm/yyyy,d/m/Y')]
    [TestCase('d/m/yy', 'd/m/yy,j/n/y')]
    [TestCase('mm/dd/yyyy', 'mm/dd/yyyy,m/d/Y')]
    [TestCase('dd.mm.yyyy', 'dd.mm.yyyy,d.m.Y')]
    [TestCase('yyyy-mm-dd', 'yyyy-mm-dd,Y-m-d')]
    procedure DateTokens(const ADelphi, AExpected: string);

    [Test]
    [TestCase('hh:nn', 'hh:nn,H:i')]
    [TestCase('h:nn', 'h:nn,H:i')]
    [TestCase('hh:nn:ss', 'hh:nn:ss,H:i:S')]
    [TestCase('hh.nn', 'hh.nn,H.i')]
    [TestCase('h:nn ampm', 'h:nn ampm,h:i K')]
    [TestCase('hh:nn ampm', 'hh:nn ampm,G:i K')]
    procedure TimeTokens(const ADelphi, AExpected: string);
  end;

  /// <summary>Placeholder of a date field: order, digits and separators from
  /// the format, letters from the translation of 'dd/mm/yyyy'.</summary>
  [TestFixture]
  TKUserFormatsPlaceholderTests = class
  public
    [Test]
    [TestCase('it', 'dd/mm/yyyy,gg/mm/aaaa,gg/mm/aaaa')]
    [TestCase('de', 'dd.mm.yyyy,TT.MM.JJJJ,TT.MM.JJJJ')]
    [TestCase('en with Italian format', 'dd/mm/yyyy,dd/mm/yyyy,dd/mm/yyyy')]
    [TestCase('it with US format', 'mm/dd/yyyy,gg/mm/aaaa,mm/gg/aaaa')]
    [TestCase('de with slashes', 'dd/mm/yyyy,TT.MM.JJJJ,TT/MM/JJJJ')]
    [TestCase('short tokens', 'd/m/yy,gg/mm/aaaa,g/m/aa')]
    [TestCase('mixed case kept', 'dd/mm/yyyy,Gg/mM/aAaA,GG/mm/aaaa')]
    procedure Derived(const AFormat, APattern, AExpected: string);

    [Test]
    [TestCase('missing', 'dd/mm/yyyy,,dd/mm/yyyy')]
    [TestCase('two groups', 'dd.mm.yyyy,TT.MM,dd.mm.yyyy')]
    [TestCase('four groups', 'dd/mm/yyyy,a/b/c/d,dd/mm/yyyy')]
    [TestCase('no letters', 'dd/mm/yyyy,12/34/5678,dd/mm/yyyy')]
    procedure MalformedTranslation_EnglishLetters(const AFormat, APattern, AExpected: string);

    [Test]
    [TestCase('hh:nn', 'hh:nn,hh:mm')]
    [TestCase('hh:nn:ss', 'hh:nn:ss,hh:mm:ss')]
    [TestCase('h:nn ampm', 'h:nn ampm,h:mm AM/PM')]
    procedure TimePlaceholder(const AFormat, AExpected: string);
  end;

implementation

uses
  System.Classes,
  System.IOUtils,
  EF.Tree,
  EF.Localization,
  Kitto.Config,
  Kitto.Config.UserFormats,
  Kitto.Types,
  Kitto.Web.Session,
  Kitto.TestUtils;

type
  /// <summary>A TKConfig that reads the given file instead of the Home's Config.yaml.</summary>
  TKTestConfig = class(TKConfig)
  strict protected
    function GetConfigFileName: string; override;
  public
    class var FileName: string;
  end;

function TKTestConfig.GetConfigFileName: string;
begin
  Result := FileName;
end;

function NewReader(const ASetup: TProc<TEFTree>): TKUserFormatsConfig;
var
  LNode: TEFTree;
begin
  LNode := TEFTree.Create;
  try
    ASetup(LNode);
    Result := TKUserFormatsConfig.Create(LNode);
  finally
    LNode.Free;
  end;
end;

{ TKUserFormatsReaderTests }

procedure TKUserFormatsReaderTests.ShortKeys_AreRead;
var
  LReader: TKUserFormatsConfig;
begin
  LReader := NewReader(
    procedure (ANode: TEFTree)
    begin
      ANode.SetString('Decimal', ',');
      ANode.SetString('Thousand', '.');
    end);
  try
    Assert.AreEqual(',', LReader.Decimal);
    Assert.AreEqual('.', LReader.Thousand);
  finally
    LReader.Free;
  end;
end;

procedure TKUserFormatsReaderTests.LongKeys_AreRead;
var
  LReader: TKUserFormatsConfig;
begin
  LReader := NewReader(
    procedure (ANode: TEFTree)
    begin
      ANode.SetString('DecimalSeparator', ',');
      ANode.SetString('ThousandSeparator', '.');
    end);
  try
    Assert.AreEqual(',', LReader.Decimal, 'Decimal from DecimalSeparator');
    Assert.AreEqual('.', LReader.Thousand, 'Thousand from ThousandSeparator');
    Assert.AreEqual(',', LReader.DecimalSeparator);
    Assert.AreEqual('.', LReader.ThousandSeparator);
  finally
    LReader.Free;
  end;
end;

procedure TKUserFormatsReaderTests.ShortKey_WinsOverLongKey;
var
  LReader: TKUserFormatsConfig;
begin
  LReader := NewReader(
    procedure (ANode: TEFTree)
    begin
      ANode.SetString('Decimal', ',');
      ANode.SetString('DecimalSeparator', '.');
      ANode.SetString('Thousand', '.');
      ANode.SetString('ThousandSeparator', ',');
    end);
  try
    Assert.AreEqual(',', LReader.Decimal);
    Assert.AreEqual('.', LReader.Thousand);
  finally
    LReader.Free;
  end;
end;

{ TKConfigUserFormatsTests }

procedure TKConfigUserFormatsTests.Setup;
begin
  // TKConfig also sets the global FormatSettings: put it back afterwards.
  FSavedFormatSettings := FormatSettings;
  FTempPath := TKTestUtils.CreateTempPath;
  FConfigFileName := TPath.Combine(FTempPath, 'Config.yaml');
  TKTestConfig.FileName := FConfigFileName;
end;

procedure TKConfigUserFormatsTests.TearDown;
begin
  FormatSettings := FSavedFormatSettings;
  TKTestConfig.FileName := '';
  TKTestUtils.RemoveTempPath(FTempPath);
end;

procedure TKConfigUserFormatsTests.WriteConfig(const AUserFormats: string);
begin
  TFile.WriteAllText(FConfigFileName,
    'AppTitle: UserFormatsTest' + sLineBreak +
    'UserFormats:' + sLineBreak + AUserFormats, TEncoding.UTF8);
end;

procedure TKConfigUserFormatsTests.DateAndTime_FollowUserFormats;
var
  LConfig: TKConfig;
begin
  WriteConfig(
    '  Date: dd/mm/yyyy' + sLineBreak +
    '  Time: hh:mm' + sLineBreak);
  LConfig := TKTestConfig.Create;
  try
    Assert.AreEqual('08/06/2021', DateToStr(EncodeDate(2021, 6, 8), LConfig.UserFormatSettings));
    // UserFormats/Time is the SHORT time format ('t'); TimeToStr would use the long one.
    Assert.AreEqual('14:05', FormatDateTime('t', EncodeTime(14, 5, 0, 0), LConfig.UserFormatSettings));
  finally
    LConfig.Free;
  end;
end;

procedure TKConfigUserFormatsTests.DateFormat_FollowsConfigReload;
var
  LConfig: TKConfig;
begin
  WriteConfig('  Date: dd/mm/yyyy' + sLineBreak);
  LConfig := TKTestConfig.Create;
  try
    Assert.AreEqual('08/06/2021', DateToStr(EncodeDate(2021, 6, 8), LConfig.UserFormatSettings));

    WriteConfig('  Date: dd.mm.yyyy' + sLineBreak);
    LConfig.InvalidateConfig;
    Assert.AreEqual('08.06.2021', DateToStr(EncodeDate(2021, 6, 8), LConfig.UserFormatSettings),
      'date format after the config reload');
  finally
    LConfig.Free;
  end;
end;

procedure TKConfigUserFormatsTests.NumberSeparators_FromShortKeys;
var
  LConfig: TKConfig;
begin
  // Separators that no common OS locale uses together, so the test cannot
  // pass by inheriting them from the machine it runs on.
  WriteConfig(
    '  Decimal: "."' + sLineBreak +
    '  Thousand: "''"' + sLineBreak);
  LConfig := TKTestConfig.Create;
  try
    Assert.AreEqual('15''068.00', FormatFloat(',0.00', 15068, LConfig.UserFormatSettings));
  finally
    LConfig.Free;
  end;
end;

procedure TKConfigUserFormatsTests.NumberSeparators_FromLongKeys;
var
  LConfig: TKConfig;
begin
  // Same separators as NumberSeparators_FromShortKeys, through the long keys.
  WriteConfig(
    '  DecimalSeparator: "."' + sLineBreak +
    '  ThousandSeparator: "''"' + sLineBreak);
  LConfig := TKTestConfig.Create;
  try
    Assert.AreEqual('15''068.00', FormatFloat(',0.00', 15068, LConfig.UserFormatSettings));
  finally
    LConfig.Free;
  end;
end;

{ helpers for the resolution tests }

function NewFullReader: TKUserFormatsConfig;
begin
  Result := NewReader(
    procedure (ANode: TEFTree)
    begin
      ANode.SetString('Date', 'dd/mm/yyyy');
      ANode.SetString('Time', 'hh:nn');
      ANode.SetString('Decimal', ',');
      ANode.SetString('Thousand', '.');
      ANode.SetString('Currency', 'EUR');
      ANode.SetString('Languages/en/Date', 'mm/dd/yyyy');
      ANode.SetString('Languages/en/Decimal', '.');
      ANode.SetString('Languages/en/Thousand', ',');
      ANode.SetString('Languages/de/Date', 'dd.mm.yyyy');
      ANode.SetString('Languages/de_CH/Thousand', '''');
      ANode.SetString('UserFields/Date', 'DATE_FORMAT');
      ANode.SetString('UserFields/Time', 'TIME_FORMAT');
    end);
end;

{ TKUserFormatsResolutionTests }

procedure TKUserFormatsResolutionTests.NoLanguagesNoUserFields_RootAsToday;
var
  LReader: TKUserFormatsConfig;
  LValues: TKUserFormatValues;
begin
  LReader := NewReader(
    procedure (ANode: TEFTree)
    begin
      ANode.SetString('Date', 'dd/mm/yyyy');
      ANode.SetString('Decimal', ',');
    end);
  try
    LValues := LReader.Resolve('de', nil);
    Assert.AreEqual('dd/mm/yyyy', LValues[ufDate]);
    Assert.AreEqual(',', LValues[ufDecimal]);
    Assert.AreEqual('', LValues[ufTime], 'not set anywhere: OS locale');
  finally
    LReader.Free;
  end;
end;

procedure TKUserFormatsResolutionTests.Language_OverridesRoot_KeyByKey;
var
  LReader: TKUserFormatsConfig;
  LValues: TKUserFormatValues;
begin
  LReader := NewFullReader;
  try
    LValues := LReader.Resolve('en', nil);
    Assert.AreEqual('mm/dd/yyyy', LValues[ufDate], 'from Languages/en');
    Assert.AreEqual('.', LValues[ufDecimal], 'from Languages/en');
    Assert.AreEqual(',', LValues[ufThousand], 'from Languages/en');
    Assert.AreEqual('hh:nn', LValues[ufTime], 'en does not set it: root');
    Assert.AreEqual('EUR', LValues[ufCurrency], 'en does not set it: root');
  finally
    LReader.Free;
  end;
end;

procedure TKUserFormatsResolutionTests.RegionalLanguage_FallsBackToBase;
var
  LReader: TKUserFormatsConfig;
begin
  LReader := NewFullReader;
  try
    Assert.AreEqual('dd.mm.yyyy', LReader.Resolve('de_AT', nil)[ufDate], 'de_AT -> de');
    Assert.AreEqual('dd.mm.yyyy', LReader.Resolve('de-AT', nil)[ufDate], 'de-AT -> de');
    Assert.AreEqual('mm/dd/yyyy', LReader.Resolve('en_US', nil)[ufDate], 'en_US -> en');
  finally
    LReader.Free;
  end;
end;

procedure TKUserFormatsResolutionTests.RegionalLanguage_OwnEntryWins;
var
  LReader: TKUserFormatsConfig;
  LValues: TKUserFormatValues;
begin
  LReader := NewFullReader;
  try
    LValues := LReader.Resolve('de_CH', nil);
    Assert.AreEqual('''', LValues[ufThousand], 'de_CH has its own Thousand');
    Assert.AreEqual('dd.mm.yyyy', LValues[ufDate], 'de_CH has no Date: base de');
    Assert.AreEqual(',', LValues[ufDecimal], 'neither de_CH nor de: root');
  finally
    LReader.Free;
  end;
end;

procedure TKUserFormatsResolutionTests.UnknownLanguage_UsesRoot;
var
  LReader: TKUserFormatsConfig;
begin
  LReader := NewFullReader;
  try
    Assert.AreEqual('dd/mm/yyyy', LReader.Resolve('fr', nil)[ufDate]);
    Assert.AreEqual('dd/mm/yyyy', LReader.Resolve('', nil)[ufDate]);
  finally
    LReader.Free;
  end;
end;

procedure TKUserFormatsResolutionTests.UserPreference_WinsOverLanguage;
var
  LReader: TKUserFormatsConfig;
  LAuth: TEFTree;
  LValues: TKUserFormatValues;
begin
  LReader := NewFullReader;
  LAuth := TEFTree.Create;
  try
    LAuth.SetString('UserName', 'mrossi');
    LAuth.SetString('DATE_FORMAT', 'yyyy-mm-dd');
    LValues := LReader.Resolve('en', LAuth);
    Assert.AreEqual('yyyy-mm-dd', LValues[ufDate], 'user > language');
    Assert.AreEqual('.', LValues[ufDecimal], 'no user field for Decimal: language');
    Assert.AreEqual('hh:nn', LValues[ufTime], 'user field declared but absent: root');
  finally
    LAuth.Free;
    LReader.Free;
  end;
end;

procedure TKUserFormatsResolutionTests.EmptyUserValue_FallsThrough;
var
  LReader: TKUserFormatsConfig;
  LAuth: TEFTree;
begin
  LReader := NewFullReader;
  LAuth := TEFTree.Create;
  try
    LAuth.SetString('DATE_FORMAT', '');
    Assert.AreEqual('dd.mm.yyyy', LReader.Resolve('de', LAuth)[ufDate]);
    LAuth.FindNode('DATE_FORMAT').SetToNull;
    Assert.AreEqual('dd.mm.yyyy', LReader.Resolve('de', LAuth)[ufDate], 'NULL column');
  finally
    LAuth.Free;
    LReader.Free;
  end;
end;

procedure TKUserFormatsResolutionTests.InvalidUserValue_FallsThroughWithoutError;
var
  LReader: TKUserFormatsConfig;
  LAuth: TEFTree;
  LValues: TKUserFormatValues;
begin
  LReader := NewFullReader;
  LAuth := TEFTree.Create;
  try
    LAuth.SetString('UserName', 'mrossi');
    LAuth.SetString('DATE_FORMAT', 'dd mmmm yyyy');
    LAuth.SetString('TIME_FORMAT', 'xx');
    LValues := LReader.Resolve('de', LAuth);
    Assert.AreEqual('dd.mm.yyyy', LValues[ufDate], 'invalid user date: language');
    Assert.AreEqual('hh:nn', LValues[ufTime], 'invalid user time: root');
  finally
    LAuth.Free;
    LReader.Free;
  end;
end;

procedure TKUserFormatsResolutionTests.NothingAnywhere_KeepsOSLocale;
var
  LValues: TKUserFormatValues;
  LSettings: TFormatSettings;
begin
  LValues[ufDate] := ''; LValues[ufTime] := ''; LValues[ufDecimal] := '';
  LValues[ufThousand] := ''; LValues[ufCurrency] := '';
  LSettings := BuildUserFormatSettings(LValues);
  Assert.AreEqual(TFormatSettings.Create.ShortDateFormat, LSettings.ShortDateFormat);
  Assert.AreEqual(TFormatSettings.Create.DecimalSeparator, LSettings.DecimalSeparator);
end;

procedure TKUserFormatsResolutionTests.SessionObject_FormatsAndPickerData;
var
  LReader: TKUserFormatsConfig;
  LFormats: IKUserFormats;
begin
  LReader := NewFullReader;
  try
    LFormats := LReader.CreateUserFormats('de', nil, 'TT.MM.JJJJ');
    Assert.AreEqual('24.12.2026', DateToStr(EncodeDate(2026, 12, 24), LFormats.FormatSettings));
    Assert.AreEqual('1.234,50', FormatFloat(',0.00', 1234.5, LFormats.FormatSettings));
    Assert.AreEqual('d.m.Y', LFormats.PickerDateFormat);
    Assert.AreEqual('H:i', LFormats.PickerTimeFormat);
    Assert.IsTrue(LFormats.Is24Hour);
    Assert.AreEqual('TT.MM.JJJJ', LFormats.DatePlaceholder);
    Assert.AreEqual('hh:mm', LFormats.TimePlaceholder);
    Assert.AreEqual('de', LFormats.LanguageId);
  finally
    LReader.Free;
  end;
end;

{ TKUserFormatsReachTests }

function GermanFormats: IKUserFormats;
var
  LValues: TKUserFormatValues;
begin
  LValues[ufDate] := 'dd.mm.yyyy';
  LValues[ufTime] := 'hh:nn';
  LValues[ufDecimal] := ',';
  LValues[ufThousand] := '.';
  LValues[ufCurrency] := '';
  Result := TKUserFormats.Create(LValues, 'de', 'TT.MM.JJJJ');
end;

procedure TKUserFormatsReachTests.AsString_UsesTheProvidedFormats;
var
  LSaved: TFunc<TFormatSettings>;
  LFormats: IKUserFormats;
  LNode: TEFNode;
begin
  LSaved := EFUserFormatSettingsProvider;
  LFormats := GermanFormats;
  LNode := TEFNode.Create('D');
  try
    EFUserFormatSettingsProvider :=
      function: TFormatSettings
      begin
        Result := LFormats.FormatSettings;
      end;
    LNode.AsDate := EncodeDate(2026, 12, 24);
    Assert.AreEqual('24.12.2026', LNode.AsString);
  finally
    LNode.Free;
    EFUserFormatSettingsProvider := LSaved;
  end;
end;

procedure TKUserFormatsReachTests.AsString_ParsesBackWhatItWrote;
var
  LSaved: TFunc<TFormatSettings>;
  LFormats: IKUserFormats;
  LSource, LCopy: TEFNode;
begin
  // A value copied through AsString (node to node) must not get lost when
  // the session format differs from the global one.
  LSaved := EFUserFormatSettingsProvider;
  LFormats := GermanFormats;
  LSource := TEFNode.Create('A');
  LCopy := TEFNode.Create('B');
  try
    EFUserFormatSettingsProvider :=
      function: TFormatSettings
      begin
        Result := LFormats.FormatSettings;
      end;
    LSource.AsDate := EncodeDate(2026, 12, 24);
    LCopy.DataType := LSource.DataType;
    LCopy.AsString := LSource.AsString;
    Assert.AreEqual(EncodeDate(2026, 12, 24), LCopy.AsDate);
  finally
    LCopy.Free;
    LSource.Free;
    EFUserFormatSettingsProvider := LSaved;
  end;
end;

procedure TKUserFormatsReachTests.JobThread_SeesTheSubmitterFormats;
var
  LFormats: IKUserFormats;
  LSeen, LAfter: string;
  LThread: TThread;
begin
  LFormats := GermanFormats;
  LThread := TThread.CreateAnonymousThread(
    procedure
    begin
      TKWebSession.SetThreadUserFormats(LFormats);
      try
        LSeen := TKWebSession.CurrentUserFormats.DateFormat;
      finally
        TKWebSession.SetThreadUserFormats(nil);
      end;
    end);
  LThread.FreeOnTerminate := False;
  try
    LThread.Start;
    LThread.WaitFor;
    LAfter := '';
    if Assigned(LThread.FatalException) then
      LAfter := Exception(LThread.FatalException).Message;
  finally
    LThread.Free;
  end;
  Assert.AreEqual('', LAfter, 'exception in the job thread');
  Assert.AreEqual('dd.mm.yyyy', LSeen);
end;

{ TKBaseLanguageTests }

procedure TKBaseLanguageTests.SameChoiceAsGnuGettext(const ALanguageId: string);
begin
  // gnugettext: MidStr(curlang, 1, 2) when the regional catalog is missing.
  Assert.AreEqual(LowerCase(Copy(ALanguageId, 1, 2)), BaseLanguageId(ALanguageId));
end;

{ TKUserFormatsValidationTests }

procedure TKUserFormatsValidationTests.ValidDate(const AFormat: string);
begin
  Assert.IsTrue(IsValidUserDateFormat(AFormat), AFormat);
end;

procedure TKUserFormatsValidationTests.InvalidDate(const AFormat: string);
begin
  Assert.IsFalse(IsValidUserDateFormat(AFormat), AFormat);
end;

procedure TKUserFormatsValidationTests.ValidTime(const AFormat: string);
begin
  Assert.IsTrue(IsValidUserTimeFormat(AFormat), AFormat);
end;

procedure TKUserFormatsValidationTests.InvalidTime(const AFormat: string);
begin
  Assert.IsFalse(IsValidUserTimeFormat(AFormat), AFormat);
end;

procedure TKUserFormatsValidationTests.InvalidRootDate_RaisesWithKeyAndValue;
begin
  Assert.WillRaiseWithMessageRegex(
    procedure
    begin
      NewReader(
        procedure (ANode: TEFTree)
        begin
          ANode.SetString('Date', 'dd/mmm/yyyy');
        end).Free;
    end, EKError, 'UserFormats/Date.*dd/mmm/yyyy');
end;

procedure TKUserFormatsValidationTests.InvalidLanguageDate_RaisesWithKeyAndValue;
begin
  Assert.WillRaiseWithMessageRegex(
    procedure
    begin
      NewReader(
        procedure (ANode: TEFTree)
        begin
          ANode.SetString('Date', 'dd/mm/yyyy');
          ANode.SetString('Languages/de/Date', 'dd.mm');
        end).Free;
    end, EKError, 'UserFormats/Languages/de/Date.*dd\.mm');
end;

procedure TKUserFormatsValidationTests.InvalidRootTime_Raises;
begin
  Assert.WillRaise(
    procedure
    begin
      NewReader(
        procedure (ANode: TEFTree)
        begin
          ANode.SetString('Time', 'hh:xx');
        end).Free;
    end, EKError);
end;

{ TKUserFormatsPickerTests }

procedure TKUserFormatsPickerTests.DateTokens(const ADelphi, AExpected: string);
begin
  Assert.AreEqual(AExpected, DelphiDateFormatToPicker(ADelphi));
end;

procedure TKUserFormatsPickerTests.TimeTokens(const ADelphi, AExpected: string);
begin
  Assert.AreEqual(AExpected, DelphiTimeFormatToPicker(ADelphi));
end;

{ TKUserFormatsPlaceholderTests }

procedure TKUserFormatsPlaceholderTests.Derived(const AFormat, APattern, AExpected: string);
begin
  Assert.AreEqual(AExpected, DeriveDatePlaceholder(AFormat, APattern));
end;

procedure TKUserFormatsPlaceholderTests.MalformedTranslation_EnglishLetters(
  const AFormat, APattern, AExpected: string);
begin
  Assert.AreEqual(AExpected, DeriveDatePlaceholder(AFormat, APattern));
end;

procedure TKUserFormatsPlaceholderTests.TimePlaceholder(const AFormat, AExpected: string);
begin
  Assert.AreEqual(AExpected, DeriveTimePlaceholder(AFormat));
end;

initialization
  TDUnitX.RegisterTestFixture(TKUserFormatsReaderTests);
  TDUnitX.RegisterTestFixture(TKConfigUserFormatsTests);
  TDUnitX.RegisterTestFixture(TKUserFormatsResolutionTests);
  TDUnitX.RegisterTestFixture(TKBaseLanguageTests);
  TDUnitX.RegisterTestFixture(TKUserFormatsReachTests);
  TDUnitX.RegisterTestFixture(TKUserFormatsValidationTests);
  TDUnitX.RegisterTestFixture(TKUserFormatsPickerTests);
  TDUnitX.RegisterTestFixture(TKUserFormatsPlaceholderTests);

end.
