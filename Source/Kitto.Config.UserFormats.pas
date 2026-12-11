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
///  Typed config reader for the user format-settings domain (Config.yaml node
///  <c>UserFormats</c>), and the per-session formats built from it.
///  <para>The formats of a session (date, time, decimal and thousand
///  separators, currency) are resolved key by key, the first non-empty level
///  winning: the user's own preference (an AuthData item named in
///  <c>UserFields</c>), the session language (<c>Languages/&lt;id&gt;</c>, a
///  regional id falling back to its base language), the root of
///  <c>UserFormats</c>, the operating-system locale.</para>
///  <para>The result is an immutable <see cref="IKUserFormats" />: a session
///  replaces its reference when the inputs change, it never rewrites the
///  object, so a request on another thread that holds a reference keeps
///  reading consistent values.</para>
/// </summary>
unit Kitto.Config.UserFormats;

{$I Kitto.Defines.inc}

interface

uses
  System.SysUtils,
  System.Generics.Collections,
  EF.Tree,
  EF.YAML.Attributes,
  Kitto.Config.Reader;

type
  /// <summary>The format keys that a level can set.</summary>
  TKUserFormatKey = (ufDate, ufTime, ufDecimal, ufThousand, ufCurrency);

  /// <summary>One value per key; '' = not set at this level.</summary>
  TKUserFormatValues = array[TKUserFormatKey] of string;

const
  /// <summary>Names of the keys, as written in Config.yaml.</summary>
  USER_FORMAT_KEY_NAMES: array[TKUserFormatKey] of string =
    ('Date', 'Time', 'Decimal', 'Thousand', 'Currency');

type
  /// <summary>
  ///  The formats of one session, resolved and immutable. Holders take a local
  ///  copy of the interface and use it for the whole operation.
  /// </summary>
  IKUserFormats = interface
    ['{8B7F3C52-1E4A-4C6B-9A7D-2F5E8C1D3A90}']
    function GetFormatSettings: TFormatSettings;
    function GetLanguageId: string;
    function GetDateFormat: string;
    function GetTimeFormat: string;
    function GetPickerDateFormat: string;
    function GetPickerTimeFormat: string;
    function GetIs24Hour: Boolean;
    function GetHasSeconds: Boolean;
    function GetDatePlaceholder: string;
    function GetTimePlaceholder: string;

    /// <summary>Delphi format settings for formatting and parsing.</summary>
    property FormatSettings: TFormatSettings read GetFormatSettings;
    /// <summary>The session language the formats were resolved for.</summary>
    property LanguageId: string read GetLanguageId;
    /// <summary>Date format, Delphi tokens (e.g. dd/mm/yyyy).</summary>
    property DateFormat: string read GetDateFormat;
    /// <summary>Time format, Delphi tokens (e.g. hh:nn).</summary>
    property TimeFormat: string read GetTimeFormat;
    /// <summary>Date format in flatpickr tokens (e.g. d/m/Y).</summary>
    property PickerDateFormat: string read GetPickerDateFormat;
    /// <summary>Time format in flatpickr tokens (e.g. H:i).</summary>
    property PickerTimeFormat: string read GetPickerTimeFormat;
    /// <summary>False when the time format has AM/PM.</summary>
    property Is24Hour: Boolean read GetIs24Hour;
    /// <summary>True when the time format shows the seconds.</summary>
    property HasSeconds: Boolean read GetHasSeconds;
    /// <summary>Placeholder of an empty date field (e.g. gg/mm/aaaa).</summary>
    property DatePlaceholder: string read GetDatePlaceholder;
    /// <summary>Placeholder of an empty time field (e.g. hh:mm).</summary>
    property TimePlaceholder: string read GetTimePlaceholder;
  end;

  /// <summary>Implementation of IKUserFormats. Every field is set by the
  /// constructor and never changed afterwards.</summary>
  TKUserFormats = class(TInterfacedObject, IKUserFormats)
  private
    FFormatSettings: TFormatSettings;
    FLanguageId: string;
    FDateFormat: string;
    FTimeFormat: string;
    FPickerDateFormat: string;
    FPickerTimeFormat: string;
    FIs24Hour: Boolean;
    FHasSeconds: Boolean;
    FDatePlaceholder: string;
    FTimePlaceholder: string;
    function GetFormatSettings: TFormatSettings;
    function GetLanguageId: string;
    function GetDateFormat: string;
    function GetTimeFormat: string;
    function GetPickerDateFormat: string;
    function GetPickerTimeFormat: string;
    function GetIs24Hour: Boolean;
    function GetHasSeconds: Boolean;
    function GetDatePlaceholder: string;
    function GetTimePlaceholder: string;
  public
    /// <summary>Builds the formats from resolved (and already validated)
    /// values; '' keys keep the operating-system locale. ADatePattern is the
    /// translation, in ALanguageId, of the placeholder pattern 'dd/mm/yyyy'
    /// (see DeriveDatePlaceholder).</summary>
    constructor Create(const AValues: TKUserFormatValues;
      const ALanguageId, ADatePattern: string);
  end;

  /// <summary>
  ///  The format keys of one language.
  ///  YAML path: UserFormats/Languages/&lt;language id&gt;
  /// </summary>
  TKUserFormatsLanguageConfig = class(TKConfigReader)
  private
    FValues: TKUserFormatValues;
    function GetValue(const AIndex: Integer): string;
  protected
    procedure ReadConfig; override;
  public
    [YamlNode('Date', 'Date format for this language: d/dd, m/mm, yy/yyyy, one separator among / . - space (e.g. dd.mm.yyyy)')]
    property Date: string index Ord(ufDate) read GetValue;

    [YamlNode('Time', 'Time format for this language (e.g. hh:nn, hh:nn:ss, h:nn ampm)')]
    property Time: string index Ord(ufTime) read GetValue;

    [YamlNode('Decimal', 'Decimal separator for this language, single char')]
    property Decimal: string index Ord(ufDecimal) read GetValue;

    [YamlNode('Thousand', 'Thousand separator for this language, single char')]
    property Thousand: string index Ord(ufThousand) read GetValue;

    [YamlNode('Currency', 'Currency string/symbol for this language')]
    property Currency: string index Ord(ufCurrency) read GetValue;

    property Values: TKUserFormatValues read FValues;
  end;

  /// <summary>
  ///  For each format key, the name of the AuthData item that holds the
  ///  user's own preference (a column of the user record read at login).
  ///  YAML path: UserFormats/UserFields
  /// </summary>
  TKUserFormatsUserFieldsConfig = class(TKConfigReader)
  private
    FFields: TKUserFormatValues;
    function GetField(const AIndex: Integer): string;
  protected
    procedure ReadConfig; override;
  public
    [YamlNode('Date', 'AuthData item (user record column) with the user''s date format, e.g. DATE_FORMAT')]
    property Date: string index Ord(ufDate) read GetField;

    [YamlNode('Time', 'AuthData item (user record column) with the user''s time format, e.g. TIME_FORMAT')]
    property Time: string index Ord(ufTime) read GetField;

    [YamlNode('Decimal', 'AuthData item (user record column) with the user''s decimal separator')]
    property Decimal: string index Ord(ufDecimal) read GetField;

    [YamlNode('Thousand', 'AuthData item (user record column) with the user''s thousand separator')]
    property Thousand: string index Ord(ufThousand) read GetField;

    [YamlNode('Currency', 'AuthData item (user record column) with the user''s currency symbol')]
    property Currency: string index Ord(ufCurrency) read GetField;

    property Fields: TKUserFormatValues read FFields;
  end;

  /// <summary>
  ///  Format settings for the users. Every value is optional: an empty or
  ///  absent entry falls through to the next level (see the unit summary).
  ///  An invalid Date or Time anywhere in this node is a configuration error,
  ///  raised when the node is read.
  ///  YAML path: UserFormats
  /// </summary>
  /// <example>
  ///  UserFormats:
  ///    Date: dd/mm/yyyy
  ///    Time: hh:nn
  ///    Decimal: ','
  ///    Thousand: '.'
  ///    Currency: '&#8364;'
  ///    Languages:
  ///      en:
  ///        Date: mm/dd/yyyy
  ///        Decimal: '.'
  ///        Thousand: ','
  ///      de:
  ///        Date: dd.mm.yyyy
  ///    UserFields:
  ///      Date: DATE_FORMAT
  /// </example>
  TKUserFormatsConfig = class(TKConfigReader)
  private
    FValues: TKUserFormatValues;
    FLanguages: TObjectDictionary<string, TKUserFormatsLanguageConfig>;
    FUserFields: TKUserFormatsUserFieldsConfig;
    function FindLanguageValues(const ALanguageId: string;
      out AValues: TKUserFormatValues): Boolean;
    function GetLanguages: TKUserFormatsLanguageConfig;
    function GetValue(const AIndex: Integer): string;
  protected
    procedure ReadConfig; override;
  public
    destructor Destroy; override;

    [YamlNode('Date', 'Default date format: d/dd, m/mm, yy/yyyy, one separator among / . - space (empty = OS locale)')]
    property Date: string index Ord(ufDate) read GetValue;

    [YamlNode('Time', 'Default time format, e.g. hh:nn (empty = OS locale)')]
    property Time: string index Ord(ufTime) read GetValue;

    [YamlNode('Decimal', 'Default decimal separator, single char (empty = OS locale)')]
    property Decimal: string index Ord(ufDecimal) read GetValue;

    [YamlNode('Thousand', 'Default thousand separator, single char (empty = OS locale)')]
    property Thousand: string index Ord(ufThousand) read GetValue;

    [YamlNode('Currency', 'Default currency string/symbol (empty = OS locale)')]
    property Currency: string index Ord(ufCurrency) read GetValue;

    [YamlNode('DecimalSeparator', 'Decimal separator, single char (long alias of Decimal)')]
    property DecimalSeparator: string index Ord(ufDecimal) read GetValue;

    [YamlNode('ThousandSeparator', 'Thousand separator, single char (long alias of Thousand)')]
    property ThousandSeparator: string index Ord(ufThousand) read GetValue;

    /// <summary>Per-language overrides: one child per language id (en, de,
    /// de_AT...), each with the same keys as the root.</summary>
    [YamlContainer('Languages', TKUserFormatsLanguageConfig, 'Format overrides by session language, one child per language id (en, de, ...)')]
    property Languages: TKUserFormatsLanguageConfig read GetLanguages;

    [YamlSubNode('UserFields', TKUserFormatsUserFieldsConfig, 'Per-user preferences: for each key, the AuthData item (user record column) that holds it')]
    property UserFields: TKUserFormatsUserFieldsConfig read FUserFields;

    /// <summary>The root values.</summary>
    property RootValues: TKUserFormatValues read FValues;

    /// <summary>Resolves every key for a session: user preference in
    /// AAuthData (nil = none), language, base language, root. A key left ''
    /// keeps the OS locale. An invalid user preference is logged and skipped.</summary>
    function Resolve(const ALanguageId: string; const AAuthData: TEFTree): TKUserFormatValues;

    /// <summary>Resolve + TKUserFormats.Create.</summary>
    function CreateUserFormats(const ALanguageId: string; const AAuthData: TEFTree;
      const ADatePattern: string): IKUserFormats;
  end;

/// <summary>True when AFormat is an accepted date format: the numeric tokens
/// d/dd, m/mm, yy/yyyy (any case), each once, separated by one and the same
/// character among / . - space.</summary>
function IsValidUserDateFormat(const AFormat: string): Boolean;

/// <summary>True when AFormat is an accepted time format: h/hh, then n/nn (or
/// m/mm), optionally s/ss, with ':' or '.' between them, optionally followed by
/// ' ampm' or ' am/pm'.</summary>
function IsValidUserTimeFormat(const AFormat: string): Boolean;

/// <summary>Converts a valid date format from Delphi to flatpickr tokens:
/// dd->d, d->j, mm->m, m->n, yyyy->Y, yy->y.</summary>
function DelphiDateFormatToPicker(const AFormat: string): string;

/// <summary>Converts a valid time format from Delphi to flatpickr tokens:
/// hours to H (24h) or G/h (12h), minutes to i, seconds to S, AM/PM to K.</summary>
function DelphiTimeFormatToPicker(const AFormat: string): string;

/// <summary>The placeholder of a date field: the tokens of ADateFormat (order,
/// count and separators) written with the letters of APattern, the translation
/// of 'dd/mm/yyyy' (day, month, year letters, in this order, case kept). A
/// pattern that is not three groups of letters falls back to d, m, y.</summary>
function DeriveDatePlaceholder(const ADateFormat, APattern: string): string;

/// <summary>The placeholder of a time field: the format with n written as m
/// and AM/PM spelled out (hh:nn -> hh:mm). Not translated.</summary>
function DeriveTimePlaceholder(const ATimeFormat: string): string;

/// <summary>Format settings from resolved values; '' keys keep the
/// operating-system locale.</summary>
function BuildUserFormatSettings(const AValues: TKUserFormatValues): TFormatSettings;

implementation

uses
  System.Character,
  EF.Localization,
  EF.Logger,
  Kitto.Types;

type
  TDateToken = (dtNone, dtDay, dtMonth, dtYear);

/// Splits a date format into its tokens and separators. Returns False when the
/// format is not accepted. ATokens/ASeparators are lower case.
function SplitDateFormat(const AFormat: string; out ATokens: TArray<string>;
  out ASeparator: Char): Boolean;
var
  LFormat: string;
  I, LStart: Integer;
  LToken: string;
  LKinds: set of TDateToken;
  LSeparators: string;
begin
  Result := False;
  ATokens := nil;
  ASeparator := #0;
  LFormat := LowerCase(Trim(AFormat));
  if LFormat = '' then
    Exit;
  LKinds := [];
  LSeparators := '';
  I := 1;
  while I <= Length(LFormat) do
  begin
    if CharInSet(LFormat[I], ['d', 'm', 'y']) then
    begin
      LStart := I;
      while (I <= Length(LFormat)) and (LFormat[I] = LFormat[LStart]) do
        Inc(I);
      LToken := Copy(LFormat, LStart, I - LStart);
      if LToken = 'd' then begin if dtDay in LKinds then Exit; Include(LKinds, dtDay); end
      else if LToken = 'dd' then begin if dtDay in LKinds then Exit; Include(LKinds, dtDay); end
      else if (LToken = 'm') or (LToken = 'mm') then begin if dtMonth in LKinds then Exit; Include(LKinds, dtMonth); end
      else if (LToken = 'yy') or (LToken = 'yyyy') then begin if dtYear in LKinds then Exit; Include(LKinds, dtYear); end
      else
        Exit; // ddd, mmm, y, yyy...: names or odd widths are not typeable
      ATokens := ATokens + [LToken];
    end
    else if CharInSet(LFormat[I], ['/', '.', '-', ' ']) then
    begin
      // exactly one separator between two tokens
      if (Length(ATokens) = 0) or (Length(LSeparators) >= Length(ATokens)) then
        Exit;
      LSeparators := LSeparators + LFormat[I];
      Inc(I);
    end
    else
      Exit;
  end;
  if (LKinds <> [dtDay, dtMonth, dtYear]) or (Length(LSeparators) <> 2) then
    Exit;
  if LSeparators[1] <> LSeparators[2] then
    Exit;
  ASeparator := LSeparators[1];
  Result := True;
end;

function IsValidUserDateFormat(const AFormat: string): Boolean;
var
  LTokens: TArray<string>;
  LSeparator: Char;
begin
  Result := SplitDateFormat(AFormat, LTokens, LSeparator);
end;

function NormalizeDateFormat(const AFormat: string): string;
var
  LTokens: TArray<string>;
  LSeparator: Char;
begin
  if SplitDateFormat(AFormat, LTokens, LSeparator) then
    Result := string.Join(LSeparator, LTokens)
  else
    Result := '';
end;

type
  TTimeParts = record
    Hour: string;     // h or hh
    Minute: string;   // n or nn
    Second: string;   // '', s or ss
    Separator: Char;  // ':' or '.'
    AmPm: string;     // '', 'ampm' or 'am/pm'
  end;

/// Parses a time format. Accepts m/mm as minutes (Delphi reads 'mm' after an
/// hour as minutes), normalized to n/nn.
function SplitTimeFormat(const AFormat: string; out AParts: TTimeParts): Boolean;
var
  LFormat, LRest: string;
  LPos, I: Integer;
  LGroups: TArray<string>;

  function ReadRun(const S: string; var AIndex: Integer): string;
  var
    LStart: Integer;
  begin
    LStart := AIndex;
    while (AIndex <= Length(S)) and (S[AIndex] = S[LStart]) do
      Inc(AIndex);
    Result := Copy(S, LStart, AIndex - LStart);
  end;

begin
  Result := False;
  AParts := Default(TTimeParts);
  LFormat := LowerCase(Trim(AFormat));
  if LFormat = '' then
    Exit;
  // AM/PM suffix
  if LFormat.EndsWith(' ampm') then
  begin
    AParts.AmPm := 'ampm';
    LFormat := Copy(LFormat, 1, Length(LFormat) - 5);
  end
  else if LFormat.EndsWith(' am/pm') then
  begin
    AParts.AmPm := 'am/pm';
    LFormat := Copy(LFormat, 1, Length(LFormat) - 6);
  end;
  if LFormat = '' then
    Exit;
  // separator
  LPos := LFormat.IndexOfAny([':', '.']);
  if LPos < 0 then
    Exit;
  AParts.Separator := LFormat.Chars[LPos];
  LGroups := LFormat.Split([AParts.Separator]);
  if not (Length(LGroups) in [2, 3]) then
    Exit;
  for I := 0 to High(LGroups) do
  begin
    LRest := LGroups[I];
    LPos := 1;
    if (LRest = '') or (ReadRun(LRest, LPos) <> LRest) then
      Exit; // each group is one repeated letter
  end;
  if (LGroups[0] <> 'h') and (LGroups[0] <> 'hh') then
    Exit;
  AParts.Hour := LGroups[0];
  if (LGroups[1] = 'n') or (LGroups[1] = 'm') then
    AParts.Minute := 'n'
  else if (LGroups[1] = 'nn') or (LGroups[1] = 'mm') then
    AParts.Minute := 'nn'
  else
    Exit;
  if Length(LGroups) = 3 then
  begin
    if (LGroups[2] <> 's') and (LGroups[2] <> 'ss') then
      Exit;
    AParts.Second := LGroups[2];
  end;
  Result := True;
end;

function IsValidUserTimeFormat(const AFormat: string): Boolean;
var
  LParts: TTimeParts;
begin
  Result := SplitTimeFormat(AFormat, LParts);
end;

function NormalizeTimeFormat(const AFormat: string): string;
var
  P: TTimeParts;
begin
  if not SplitTimeFormat(AFormat, P) then
    Exit('');
  Result := P.Hour + P.Separator + P.Minute;
  if P.Second <> '' then
    Result := Result + P.Separator + P.Second;
  if P.AmPm <> '' then
    Result := Result + ' ' + P.AmPm;
end;

function DelphiDateFormatToPicker(const AFormat: string): string;
var
  LTokens: TArray<string>;
  LSeparator: Char;
  I: Integer;
begin
  Result := '';
  if not SplitDateFormat(AFormat, LTokens, LSeparator) then
    Exit;
  for I := 0 to High(LTokens) do
  begin
    if I > 0 then
      Result := Result + LSeparator;
    if LTokens[I] = 'dd' then Result := Result + 'd'
    else if LTokens[I] = 'd' then Result := Result + 'j'
    else if LTokens[I] = 'mm' then Result := Result + 'm'
    else if LTokens[I] = 'm' then Result := Result + 'n'
    else if LTokens[I] = 'yyyy' then Result := Result + 'Y'
    else if LTokens[I] = 'yy' then Result := Result + 'y';
  end;
end;

function DelphiTimeFormatToPicker(const AFormat: string): string;
var
  P: TTimeParts;
begin
  Result := '';
  if not SplitTimeFormat(AFormat, P) then
    Exit;
  if P.AmPm = '' then
    Result := 'H'
  else if P.Hour = 'hh' then
    Result := 'G'
  else
    Result := 'h';
  Result := Result + P.Separator + 'i';
  if P.Second <> '' then
    Result := Result + P.Separator + 'S';
  if P.AmPm <> '' then
    Result := Result + ' K';
end;

function DeriveDatePlaceholder(const ADateFormat, APattern: string): string;
var
  LTokens: TArray<string>;
  LSeparator: Char;
  LLetters: array[TDateToken] of Char;
  LGroup: Integer;
  I: Integer;
  LInLetters: Boolean;
  C: Char;
  LKind: TDateToken;
begin
  Result := '';
  if not SplitDateFormat(ADateFormat, LTokens, LSeparator) then
    Exit;
  // Letters of the three groups of the pattern, in the order day-month-year.
  LLetters[dtNone] := ' ';
  LLetters[dtDay] := 'd';
  LLetters[dtMonth] := 'm';
  LLetters[dtYear] := 'y';
  LGroup := 0;
  LInLetters := False;
  for I := 1 to Length(APattern) do
  begin
    C := APattern[I];
    if C.IsLetter then
    begin
      if not LInLetters then
      begin
        Inc(LGroup);
        if LGroup <= 3 then
          LLetters[TDateToken(LGroup)] := C;
      end;
      LInLetters := True;
    end
    else
      LInLetters := False;
  end;
  if LGroup <> 3 then
  begin
    // missing or malformed translation: the English letters
    LLetters[dtDay] := 'd';
    LLetters[dtMonth] := 'm';
    LLetters[dtYear] := 'y';
  end;
  for I := 0 to High(LTokens) do
  begin
    if I > 0 then
      Result := Result + LSeparator;
    case LTokens[I][1] of
      'd': LKind := dtDay;
      'm': LKind := dtMonth;
    else
      LKind := dtYear;
    end;
    Result := Result + StringOfChar(LLetters[LKind], Length(LTokens[I]));
  end;
end;

function DeriveTimePlaceholder(const ATimeFormat: string): string;
var
  P: TTimeParts;
begin
  if not SplitTimeFormat(ATimeFormat, P) then
    Exit('');
  Result := StringOfChar('h', Length(P.Hour)) + P.Separator +
    StringOfChar('m', Length(P.Minute));
  if P.Second <> '' then
    Result := Result + P.Separator + StringOfChar('s', Length(P.Second));
  if P.AmPm <> '' then
    Result := Result + ' AM/PM';
end;

function BuildUserFormatSettings(const AValues: TKUserFormatValues): TFormatSettings;
begin
  // Start from the OS locale: a key that no level sets keeps its value.
  Result := TFormatSettings.Create;

  if AValues[ufTime] <> '' then
    Result.ShortTimeFormat := AValues[ufTime];
  if Pos('.', Result.ShortTimeFormat) > 0 then
    Result.TimeSeparator := '.'
  else
    Result.TimeSeparator := ':';

  if AValues[ufDate] <> '' then
    Result.ShortDateFormat := AValues[ufDate];
  if Pos('.', Result.ShortDateFormat) > 0 then
    Result.DateSeparator := '.'
  else if Pos('-', Result.ShortDateFormat) > 0 then
    Result.DateSeparator := '-'
  else if Pos(' ', Result.ShortDateFormat) > 0 then
    Result.DateSeparator := ' '
  else
    Result.DateSeparator := '/';

  if AValues[ufDecimal] <> '' then
    Result.DecimalSeparator := AValues[ufDecimal][1];
  if AValues[ufThousand] <> '' then
    Result.ThousandSeparator := AValues[ufThousand][1];
  if AValues[ufCurrency] <> '' then
    Result.CurrencyString := AValues[ufCurrency];
end;

/// Normalizes and validates one configured value. AWhere names the node in the
/// error message. Raises EKError for an invalid Date or Time.
function CheckConfigValue(const AKey: TKUserFormatKey; const AValue, AWhere: string): string;
begin
  Result := AValue;
  if AValue = '' then
    Exit;
  case AKey of
    ufDate:
    begin
      Result := NormalizeDateFormat(AValue);
      if Result = '' then
        raise EKError.CreateFmt('%s/Date: "%s" is not a supported date format. ' +
          'Use the numeric tokens d or dd, m or mm, yy or yyyy, each once, with one ' +
          'separator among / . - and space (e.g. dd/mm/yyyy, dd.mm.yyyy, mm/dd/yyyy).',
          [AWhere, AValue]);
    end;
    ufTime:
    begin
      Result := NormalizeTimeFormat(AValue);
      if Result = '' then
        raise EKError.CreateFmt('%s/Time: "%s" is not a supported time format. ' +
          'Use h or hh, then nn, optionally ss, separated by : or . and optionally ' +
          'followed by " ampm" (e.g. hh:nn, hh:nn:ss, h:nn ampm).', [AWhere, AValue]);
    end;
  end;
end;

/// Reads the five keys from ANode (nil-safe): the short and long names of the
/// separators are both accepted, the short one wins.
function ReadKeyValues(const ANode: TEFTree): TKUserFormatValues;

  function Get(const AName: string): string;
  begin
    if Assigned(ANode) then
      Result := ANode.GetString(AName)
    else
      Result := '';
  end;

begin
  Result[ufDate] := Get('Date');
  Result[ufTime] := Get('Time');
  Result[ufDecimal] := Get('Decimal');
  if Result[ufDecimal] = '' then
    Result[ufDecimal] := Get('DecimalSeparator');
  Result[ufThousand] := Get('Thousand');
  if Result[ufThousand] = '' then
    Result[ufThousand] := Get('ThousandSeparator');
  Result[ufCurrency] := Get('Currency');
end;

{ TKUserFormats }

constructor TKUserFormats.Create(const AValues: TKUserFormatValues;
  const ALanguageId, ADatePattern: string);
var
  LParts: TTimeParts;
begin
  inherited Create;
  FLanguageId := ALanguageId;
  FFormatSettings := BuildUserFormatSettings(AValues);
  // The client needs a typeable format even when the OS locale supplies it:
  // if the OS short formats are not accepted ones, fall back to fixed ones.
  FDateFormat := NormalizeDateFormat(FFormatSettings.ShortDateFormat);
  if FDateFormat = '' then
    FDateFormat := 'dd/mm/yyyy';
  FTimeFormat := NormalizeTimeFormat(FFormatSettings.ShortTimeFormat);
  if FTimeFormat = '' then
    FTimeFormat := 'hh:nn';
  FPickerDateFormat := DelphiDateFormatToPicker(FDateFormat);
  FPickerTimeFormat := DelphiTimeFormatToPicker(FTimeFormat);
  SplitTimeFormat(FTimeFormat, LParts);
  FIs24Hour := LParts.AmPm = '';
  FHasSeconds := LParts.Second <> '';
  FDatePlaceholder := DeriveDatePlaceholder(FDateFormat, ADatePattern);
  FTimePlaceholder := DeriveTimePlaceholder(FTimeFormat);
end;

function TKUserFormats.GetDateFormat: string;
begin
  Result := FDateFormat;
end;

function TKUserFormats.GetDatePlaceholder: string;
begin
  Result := FDatePlaceholder;
end;

function TKUserFormats.GetFormatSettings: TFormatSettings;
begin
  Result := FFormatSettings;
end;

function TKUserFormats.GetHasSeconds: Boolean;
begin
  Result := FHasSeconds;
end;

function TKUserFormats.GetIs24Hour: Boolean;
begin
  Result := FIs24Hour;
end;

function TKUserFormats.GetLanguageId: string;
begin
  Result := FLanguageId;
end;

function TKUserFormats.GetPickerDateFormat: string;
begin
  Result := FPickerDateFormat;
end;

function TKUserFormats.GetPickerTimeFormat: string;
begin
  Result := FPickerTimeFormat;
end;

function TKUserFormats.GetTimeFormat: string;
begin
  Result := FTimeFormat;
end;

function TKUserFormats.GetTimePlaceholder: string;
begin
  Result := FTimePlaceholder;
end;

{ TKUserFormatsLanguageConfig }

procedure TKUserFormatsLanguageConfig.ReadConfig;
begin
  FValues := ReadKeyValues(Node);
end;

function TKUserFormatsLanguageConfig.GetValue(const AIndex: Integer): string;
begin
  Result := FValues[TKUserFormatKey(AIndex)];
end;

{ TKUserFormatsUserFieldsConfig }

procedure TKUserFormatsUserFieldsConfig.ReadConfig;
var
  K: TKUserFormatKey;
begin
  for K := Low(TKUserFormatKey) to High(TKUserFormatKey) do
    FFields[K] := Trim(GetString(USER_FORMAT_KEY_NAMES[K]));
end;

function TKUserFormatsUserFieldsConfig.GetField(const AIndex: Integer): string;
begin
  Result := FFields[TKUserFormatKey(AIndex)];
end;

{ TKUserFormatsConfig }

function TKUserFormatsConfig.GetValue(const AIndex: Integer): string;
begin
  Result := FValues[TKUserFormatKey(AIndex)];
end;

destructor TKUserFormatsConfig.Destroy;
begin
  FreeAndNil(FLanguages);
  FreeAndNil(FUserFields);
  inherited;
end;

function TKUserFormatsConfig.GetLanguages: TKUserFormatsLanguageConfig;
begin
  // Only for the RTTI of the YamlContainer attribute (KIDE): the children are
  // read in ReadConfig and resolved by language id.
  Result := nil;
end;

procedure TKUserFormatsConfig.ReadConfig;
var
  K: TKUserFormatKey;
  LLanguagesNode: TEFTree;
  LChild: TEFNode;
  LLanguage: TKUserFormatsLanguageConfig;
  LValues: TKUserFormatValues;
  I: Integer;
  LId: string;
begin
  FValues := ReadKeyValues(Node);
  for K := Low(TKUserFormatKey) to High(TKUserFormatKey) do
    FValues[K] := CheckConfigValue(K, FValues[K], 'UserFormats');

  if FLanguages = nil then
    FLanguages := TObjectDictionary<string, TKUserFormatsLanguageConfig>.Create([doOwnsValues])
  else
    FLanguages.Clear;
  LLanguagesNode := SubNode('Languages');
  if Assigned(LLanguagesNode) then
    for I := 0 to LLanguagesNode.ChildCount - 1 do
    begin
      LChild := LLanguagesNode.Children[I];
      LId := LowerCase(Trim(LChild.Name)).Replace('-', '_');
      if LId = '' then
        Continue;
      LLanguage := TKUserFormatsLanguageConfig.Create(LChild);
      try
        LValues := LLanguage.Values;
        for K := Low(TKUserFormatKey) to High(TKUserFormatKey) do
          LValues[K] := CheckConfigValue(K, LValues[K], 'UserFormats/Languages/' + LChild.Name);
        LLanguage.FValues := LValues;
      except
        LLanguage.Free;
        raise;
      end;
      FLanguages.AddOrSetValue(LId, LLanguage);
    end;

  if FUserFields = nil then
    FUserFields := TKUserFormatsUserFieldsConfig.Create(SubNode('UserFields'))
  else
    FUserFields.Refresh(SubNode('UserFields'));
end;

function TKUserFormatsConfig.FindLanguageValues(const ALanguageId: string;
  out AValues: TKUserFormatValues): Boolean;
var
  LLanguage: TKUserFormatsLanguageConfig;
begin
  Result := Assigned(FLanguages) and (ALanguageId <> '') and
    FLanguages.TryGetValue(ALanguageId, LLanguage);
  if Result then
    AValues := LLanguage.Values;
end;

function TKUserFormatsConfig.Resolve(const ALanguageId: string;
  const AAuthData: TEFTree): TKUserFormatValues;
var
  K: TKUserFormatKey;
  LId, LUserValue, LUserName: string;
  LExact, LBaseValues: TKUserFormatValues;
  LHasExact, LHasBase: Boolean;
  LNode: TEFNode;
begin
  LId := LowerCase(Trim(ALanguageId)).Replace('-', '_');
  LHasExact := FindLanguageValues(LId, LExact);
  // A regional id falls back to its base language, as the translations do.
  LHasBase := (BaseLanguageId(LId) <> LId) and FindLanguageValues(BaseLanguageId(LId), LBaseValues);
  LUserName := '';
  if Assigned(AAuthData) then
    LUserName := AAuthData.GetString('UserName');

  for K := Low(TKUserFormatKey) to High(TKUserFormatKey) do
  begin
    Result[K] := '';
    // 1. the user's own preference
    if Assigned(AAuthData) and Assigned(FUserFields) and (FUserFields.Fields[K] <> '') then
    begin
      LNode := AAuthData.FindNode(FUserFields.Fields[K]);
      if Assigned(LNode) and not LNode.IsNull then
      begin
        LUserValue := Trim(LNode.AsString);
        if LUserValue <> '' then
        begin
          case K of
            ufDate: LUserValue := NormalizeDateFormat(LUserValue);
            ufTime: LUserValue := NormalizeTimeFormat(LUserValue);
          end;
          if LUserValue <> '' then
            Result[K] := LUserValue
          else
            TEFLogger.Instance.LogFmt('UserFormats: user %s has an invalid %s preference ' +
              '"%s" (%s); falling back to the language and default formats.',
              [LUserName, USER_FORMAT_KEY_NAMES[K], LNode.AsString, FUserFields.Fields[K]],
              TEFLogger.LOG_LOW);
        end;
      end;
    end;
    // 2. the session language, 3. its base language
    if (Result[K] = '') and LHasExact then
      Result[K] := LExact[K];
    if (Result[K] = '') and LHasBase then
      Result[K] := LBaseValues[K];
    // 4. the root ('' = OS locale)
    if Result[K] = '' then
      Result[K] := FValues[K];
  end;
end;

function TKUserFormatsConfig.CreateUserFormats(const ALanguageId: string;
  const AAuthData: TEFTree; const ADatePattern: string): IKUserFormats;
begin
  Result := TKUserFormats.Create(Resolve(ALanguageId, AAuthData), ALanguageId, ADatePattern);
end;

end.
