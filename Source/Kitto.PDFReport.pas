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
///  PDF report engine based on PDFium: generates a PDF from scratch following
///  a YAML template (page setup, page header and footer, and a flow of items:
///  Text, Table, Repeat, Block, Image, Line, Space, PageBreak), bound to a
///  tree of data (values and datasets) given by the caller or read with the
///  SQL statements declared in the template. Unlike the merge engine
///  (Kitto.PDFium), which draws at fixed positions over an existing PDF, here
///  the content flows: text wraps, tables break across pages repeating their
///  header, and the pages are numbered once their count is known.
///  See KittoX_PDFReport.md for the template reference.
/// </summary>
unit Kitto.PDFReport;

{$I Kitto.Defines.inc}

interface

uses
  System.SysUtils,
  System.Classes,
  System.UITypes,
  System.SyncObjs,
  System.Generics.Collections,
  Data.DB,
  Kitto.PdfiumLib,
  Kitto.PdfiumCore,
  Kitto.PDFium,
  EF.Tree;

type
  EKPDFReportError = class(Exception);

  TKPDFReportDataSet = class;

  /// <summary>
  ///  A set of named values (one row of a dataset, or the root of the report
  ///  data) with its own named child datasets, so that a row can carry its
  ///  details. Names are case-insensitive.
  /// </summary>
  TKPDFReportRow = class
  strict private
    FValues: TDictionary<string, Variant>;
    FDataSets: TObjectDictionary<string, TKPDFReportDataSet>;
  public
    constructor Create;
    destructor Destroy; override;
    /// <summary>Sets a value; returns Self to chain the calls.</summary>
    function SetValue(const AName: string; const AValue: Variant): TKPDFReportRow;
    function TryGetValue(const AName: string; out AValue: Variant): Boolean;
    /// <summary>Adds (or replaces) a child dataset.</summary>
    function AddDataSet(const AName: string): TKPDFReportDataSet;
    function FindDataSet(const AName: string): TKPDFReportDataSet;
  end;

  /// <summary>An ordered list of rows.</summary>
  TKPDFReportDataSet = class
  strict private
    FRows: TObjectList<TKPDFReportRow>;
    function GetRow(const AIndex: Integer): TKPDFReportRow;
    function GetRowCount: Integer;
  public
    constructor Create;
    destructor Destroy; override;
    function AddRow: TKPDFReportRow;
    /// <summary>Appends a row for each record of ADataSet, from the current
    /// one to the last, with a value for each field.</summary>
    procedure LoadFromDataSet(const ADataSet: TDataSet);
    property Rows[const AIndex: Integer]: TKPDFReportRow read GetRow; default;
    property RowCount: Integer read GetRowCount;
  end;

  /// <summary>The data of a report: the root values and datasets.</summary>
  TKPDFReportData = class(TKPDFReportRow);

  /// <summary>
  ///  Generates a PDF from a YAML template and a tree of data. An instance
  ///  serves one generation at a time; generations of different instances are
  ///  serialized by the PDFium lock.
  /// </summary>
  TKPDFReportEngine = class
  strict private
    type
      TFontSpec = record
        Font: TPDFStandardFont;
        Size: Single;
        Color: TAlphaColor;
      end;
      TTokenKind = (tkWord, tkLineBreak, tkParagraph);
      TToken = record
        Kind: TTokenKind;
        Text: string;
        Font: TFontSpec;
      end;
      TLine = record
        Words: TArray<TToken>;
        Width: Single;
        Height: Single;
        // The largest font size of the line: it places the baseline.
        Size: Single;
        // Ended by wrapping, not by a break: the one a justified text stretches.
        Wrapped: Boolean;
        SpaceAfter: Single;
      end;
      TAlign = (alLeft, alCenter, alRight, alJustified);
      TCell = record
        Text: string;
        Bold: Boolean;
        Indent: Single;
      end;
      TColumn = record
        Header: string;
        Node: TEFNode;
        // The expression of the cell; a repeated column reads the value its
        // Field names (the name comes from the row the column stands for).
        Expression: string;
        Align: TAlign;
        NoWrap: Boolean;
        FixedWidth: Single;
      end;
  strict private
    FDocument: TPdfDocument;
    FPages: TList<TPdfPage>;
    FPage: TPdfPage;
    FFonts: array[TPDFStandardFont] of FPDF_FONT;
    FCharWidths: array[TPDFStandardFont] of TDictionary<Char, Single>;
    FTemplate: TEFTree;
    FTemplatePath: string;
    FData: TKPDFReportData;
    FScope: TList<TKPDFReportRow>;
    FQueried: TObjectList<TKPDFReportDataSet>;
    FIncludes: TObjectDictionary<string, TEFTree>;
    FFormatSettings: TFormatSettings;
    FDefaultFont: TFontSpec;
    FPageWidth, FPageHeight: Single;
    FLandscape: Boolean;
    FMarginLeft, FMarginTop, FMarginRight, FMarginBottom: Single;
    FHeaderHeight, FFooterHeight, FBandGap: Single;
    // Top edge of the next item, in PDF coordinates (it decreases going down).
    FY: Single;
    FLastTop: Single;
    FLastPage: TPdfPage;
    // Measuring: nothing is drawn and the page never ends.
    FMeasuring: Boolean;
    // Inside the page header or footer: no page breaks.
    FInBand: Boolean;
    FPageNumber, FPageCount: Integer;
    function GetFont(const AFont: TPDFStandardFont): FPDF_FONT;
    procedure CloseFonts;
    function CharWidth(const AChar: Char; const AFont: TPDFStandardFont): Single;
    function TextWidth(const AText: string; const AFont: TFontSpec): Single;
    function StyledFont(const AFont: TPDFStandardFont; const ABold, AItalic: Boolean): TPDFStandardFont;
    function ReadFont(const ANode: TEFTree; const ADefault: TFontSpec;
      const ANodeName: string = 'Font'): TFontSpec;
    function ReadColor(const ANode: TEFTree; const AName: string; const ADefault: TAlphaColor): TAlphaColor;
    function ReadLength(const ANode: TEFTree; const AName: string; const ADefault, ABase: Single): Single;
    function ReadAlign(const ANode: TEFTree; const ADefault: TAlign): TAlign;
    procedure SetupPage;
    function BodyLeft: Single;
    function BodyWidth: Single;
    function BodyTop: Single;
    function BodyBottom: Single;
    procedure NewPage;
    procedure Reserve(const AHeight: Single);
    procedure DrawText(const AText: string; const AX, ABaseline: Single; const AFont: TFontSpec);
    procedure DrawRect(const AX, ATop, AWidth, AHeight: Single; const AFill: Boolean;
      const AColor: TAlphaColor; const AThickness: Single = 0.5);
    procedure DrawLine(const AX1, AY1, AX2, AY2: Single; const AColor: TAlphaColor;
      const AThickness: Single);
    procedure DrawImage(const AFileName: string; const AX, ATop: Single; var AWidth, AHeight: Single);
    function LookupValue(const AName: string; out AValue: Variant): Boolean;
    function FormatValue(const AValue: Variant; const AFormat: string): string;
    function ExpandValues(const ASource: string; const AHtml: Boolean; out AAllFilled: Boolean): string;
    function Expand(const AExpression: string; const AHtml: Boolean = False): string;
    function IsTrue(const ANode: TEFTree; const AName: string; const ADefault: Boolean): Boolean;
    function FindDataSet(const AName: string): TKPDFReportDataSet;
    function PlainTokens(const AText: string; const AFont: TFontSpec): TArray<TToken>;
    function HtmlTokens(const AHtml: string; const AFont: TFontSpec): TArray<TToken>;
    function LayoutText(const ATokens: TArray<TToken>; const AWidth, ALineSpacing: Single;
      const ADefaultFont: TFontSpec): TArray<TLine>;
    procedure DrawTextLine(const ALine: TLine; const AX, AWidth: Single; const AAlign: TAlign);
    procedure RenderItems(const AItems: TEFNode);
    procedure RenderText(const ANode: TEFNode);
    procedure RenderTable(const ANode: TEFNode);
    procedure RenderRepeat(const ANode: TEFNode);
    procedure RenderBlock(const ANode: TEFNode);
    procedure RenderInclude(const ANode: TEFNode);
    procedure RenderImage(const ANode: TEFNode);
    procedure RenderLine(const ANode: TEFNode);
    procedure RenderPageBreak(const ANode: TEFNode);
    function MeasureItems(const AItems: TEFNode): Single;
    procedure RenderBands;
    procedure DoGenerate(const AStream: TStream);
  public
    constructor Create;
    destructor Destroy; override;
    /// <summary>Generates the PDF described by the template file with the
    /// given data and writes it to AFileName.</summary>
    procedure Generate(const ATemplateFileName: string; const AData: TKPDFReportData;
      const AStream: TStream); overload;
    procedure Generate(const ATemplateFileName: string; const AData: TKPDFReportData;
      const AFileName: string); overload;
    /// <summary>Generates the PDF described by the template tree with the
    /// given data and writes it to AStream. ATemplatePath is the folder the
    /// relative file names of the images refer to.</summary>
    procedure Generate(const ATemplate: TEFTree; const ATemplatePath: string;
      const AData: TKPDFReportData; const AStream: TStream); overload;
    /// <summary>Formats of dates and numbers; by default those of the user
    /// of the current session, or of the configuration.</summary>
    property FormatSettings: TFormatSettings read FFormatSettings write FFormatSettings;
  end;

implementation

uses
  Winapi.Windows,
  Winapi.ActiveX,
  Winapi.Wincodec,
  System.Win.ComObj,
  System.Math,
  System.StrUtils,
  System.Variants,
  System.TypInfo,
  System.UIConsts,
  System.NetEncoding,
  System.IOUtils,
  Data.FmtBcd,
  EF.DB,
  EF.Classes,
  EF.Localization,
  EF.Macros,
  Kitto.Config;

const
  MM = 72 / 25.4;

  STANDARD_FONT_NAMES: array[TPDFStandardFont] of AnsiString = (
    'Courier', 'Courier-Bold', 'Courier-BoldOblique', 'Courier-Oblique',
    'Helvetica', 'Helvetica-Bold', 'Helvetica-BoldOblique', 'Helvetica-Oblique',
    'Times-Roman', 'Times-Bold', 'Times-Italic', 'Times-BoldItalic',
    'Symbol', 'ZapfDingbats');

  // Position of the styles inside each family of four fonts.
  FONT_IS_BOLD: array[TPDFStandardFont] of Boolean = (
    False, True, True, False, False, True, True, False, False, True, False, True, False, False);
  FONT_IS_ITALIC: array[TPDFStandardFont] of Boolean = (
    False, False, True, True, False, False, True, True, False, False, True, True, False, False);

  DEFAULT_LINE_SPACING = 1.25;
  // Share of the font size between the bottom of the line and the baseline.
  BASELINE_RATIO = 0.25;
  CELL_PADDING_X = 3;
  CELL_PADDING_Y = 2;
  MIN_TABLE_FONT_SIZE = 5.5;
  // A column of text is never squeezed under this width (or its longest word).
  MAX_MIN_TEXT_WIDTH = 60;
  // A text as wide as its column must not wrap for a rounding of the sums.
  WIDTH_TOLERANCE = 0.01;

{ TKPDFReportRow }

constructor TKPDFReportRow.Create;
begin
  inherited Create;
  FValues := TDictionary<string, Variant>.Create;
  FDataSets := TObjectDictionary<string, TKPDFReportDataSet>.Create([doOwnsValues]);
end;

destructor TKPDFReportRow.Destroy;
begin
  FreeAndNil(FValues);
  FreeAndNil(FDataSets);
  inherited;
end;

function TKPDFReportRow.SetValue(const AName: string; const AValue: Variant): TKPDFReportRow;
begin
  FValues.AddOrSetValue(UpperCase(AName), AValue);
  Result := Self;
end;

function TKPDFReportRow.TryGetValue(const AName: string; out AValue: Variant): Boolean;
begin
  Result := FValues.TryGetValue(UpperCase(AName), AValue);
end;

function TKPDFReportRow.AddDataSet(const AName: string): TKPDFReportDataSet;
begin
  Result := TKPDFReportDataSet.Create;
  FDataSets.AddOrSetValue(UpperCase(AName), Result);
end;

function TKPDFReportRow.FindDataSet(const AName: string): TKPDFReportDataSet;
begin
  if not FDataSets.TryGetValue(UpperCase(AName), Result) then
    Result := nil;
end;

{ TKPDFReportDataSet }

constructor TKPDFReportDataSet.Create;
begin
  inherited Create;
  FRows := TObjectList<TKPDFReportRow>.Create(True);
end;

destructor TKPDFReportDataSet.Destroy;
begin
  FreeAndNil(FRows);
  inherited;
end;

function TKPDFReportDataSet.AddRow: TKPDFReportRow;
begin
  Result := TKPDFReportRow.Create;
  FRows.Add(Result);
end;

function TKPDFReportDataSet.GetRow(const AIndex: Integer): TKPDFReportRow;
begin
  Result := FRows[AIndex];
end;

function TKPDFReportDataSet.GetRowCount: Integer;
begin
  Result := FRows.Count;
end;

procedure TKPDFReportDataSet.LoadFromDataSet(const ADataSet: TDataSet);
var
  LRow: TKPDFReportRow;
  I: Integer;
begin
  while not ADataSet.Eof do
  begin
    LRow := AddRow;
    for I := 0 to ADataSet.FieldCount - 1 do
      LRow.SetValue(ADataSet.Fields[I].FieldName, ADataSet.Fields[I].Value);
    ADataSet.Next;
  end;
end;

{ TKPDFReportEngine }

constructor TKPDFReportEngine.Create;
var
  LFont: TPDFStandardFont;
begin
  inherited Create;
  FPages := TList<TPdfPage>.Create;
  FScope := TList<TKPDFReportRow>.Create;
  FQueried := TObjectList<TKPDFReportDataSet>.Create(True);
  FIncludes := TObjectDictionary<string, TEFTree>.Create([doOwnsValues]);
  for LFont := Low(TPDFStandardFont) to High(TPDFStandardFont) do
    FCharWidths[LFont] := TDictionary<Char, Single>.Create;
  FFormatSettings := TKConfig.Instance.UserFormatSettings;
end;

destructor TKPDFReportEngine.Destroy;
var
  LFont: TPDFStandardFont;
begin
  for LFont := Low(TPDFStandardFont) to High(TPDFStandardFont) do
    FreeAndNil(FCharWidths[LFont]);
  FreeAndNil(FIncludes);
  FreeAndNil(FQueried);
  FreeAndNil(FScope);
  FreeAndNil(FPages);
  inherited;
end;

{ Fonts and measures }

function TKPDFReportEngine.GetFont(const AFont: TPDFStandardFont): FPDF_FONT;
begin
  if FFonts[AFont] = nil then
  begin
    FFonts[AFont] := FPDFText_LoadStandardFont(FDocument.Handle, PAnsiChar(STANDARD_FONT_NAMES[AFont]));
    if FFonts[AFont] = nil then
      raise EKPDFReportError.CreateFmt(_('PDFium could not load the font %s.'),
        [string(STANDARD_FONT_NAMES[AFont])]);
  end;
  Result := FFonts[AFont];
end;

procedure TKPDFReportEngine.CloseFonts;
var
  LFont: TPDFStandardFont;
begin
  for LFont := Low(TPDFStandardFont) to High(TPDFStandardFont) do
  begin
    if FFonts[LFont] <> nil then
      FPDFFont_Close(FFonts[LFont]);
    FFonts[LFont] := nil;
    FCharWidths[LFont].Clear;
  end;
end;

function TKPDFReportEngine.CharWidth(const AChar: Char; const AFont: TPDFStandardFont): Single;

  function Extent(const AValue: string): Single;
  var
    LObject: FPDF_PAGEOBJECT;
    LLeft, LBottom, LRight, LTop: Single;
  begin
    LObject := FPDFPageObj_CreateTextObj(FDocument.Handle, GetFont(AFont), 100);
    try
      FPDFText_SetText(LObject, FPDF_WIDESTRING(PWideChar(AValue)));
      FPDFPageObj_GetBounds(LObject, LLeft, LBottom, LRight, LTop);
      Result := LRight - LLeft;
    finally
      FPDFPageObj_Destroy(LObject);
    end;
  end;

begin
  // Advance of the character at size 1. The bounds of a text object are those
  // of its glyphs, so the character is measured between two bars (a space has
  // no glyph of its own).
  if not FCharWidths[AFont].TryGetValue(AChar, Result) then
  begin
    Result := (Extent('|' + AChar + '|') - Extent('||')) / 100;
    FCharWidths[AFont].Add(AChar, Result);
  end;
end;

function TKPDFReportEngine.TextWidth(const AText: string; const AFont: TFontSpec): Single;
var
  LChar: Char;
begin
  Result := 0;
  for LChar in AText do
    Result := Result + CharWidth(LChar, AFont.Font);
  Result := Result * AFont.Size;
end;

function TKPDFReportEngine.StyledFont(const AFont: TPDFStandardFont;
  const ABold, AItalic: Boolean): TPDFStandardFont;
var
  LFont: TPDFStandardFont;
  LFamily: Integer;
  LBold, LItalic: Boolean;
begin
  Result := AFont;
  if AFont >= sfSymbol then
    Exit;
  LBold := ABold or FONT_IS_BOLD[AFont];
  LItalic := AItalic or FONT_IS_ITALIC[AFont];
  LFamily := Ord(AFont) div 4;
  for LFont := TPDFStandardFont(LFamily * 4) to TPDFStandardFont(LFamily * 4 + 3) do
    if (FONT_IS_BOLD[LFont] = LBold) and (FONT_IS_ITALIC[LFont] = LItalic) then
      Exit(LFont);
end;

function TKPDFReportEngine.ReadColor(const ANode: TEFTree; const AName: string;
  const ADefault: TAlphaColor): TAlphaColor;
var
  LValue: string;
begin
  LValue := Trim(ANode.GetString(AName));
  if LValue = '' then
    Exit(ADefault);
  try
    Result := StringToAlphaColor(LValue);
  except
    on E: Exception do
      raise EKPDFReportError.CreateFmt(_('Invalid color "%s".'), [LValue]);
  end;
end;

function TKPDFReportEngine.ReadFont(const ANode: TEFTree; const ADefault: TFontSpec;
  const ANodeName: string): TFontSpec;
var
  LFontNode: TEFNode;
  LName: string;
  LNumber: Integer;
begin
  Result := ADefault;
  LFontNode := ANode.FindNode(ANodeName);
  if not Assigned(LFontNode) then
    Exit;
  LName := Trim(LFontNode.AsString);
  if LName <> '' then
  begin
    LNumber := GetEnumValue(TypeInfo(TPDFStandardFont), 'sf' + LName.Replace('-', ''));
    if LNumber < 0 then
      raise EKPDFReportError.CreateFmt(_('Unknown font "%s".'), [LName]);
    Result.Font := TPDFStandardFont(LNumber);
  end;
  Result.Size := LFontNode.GetFloat('Size', Result.Size);
  Result.Color := ReadColor(LFontNode, 'Color', Result.Color);
  Result.Font := StyledFont(Result.Font, LFontNode.GetBoolean('Bold'), LFontNode.GetBoolean('Italic'));
end;

function TKPDFReportEngine.ReadLength(const ANode: TEFTree; const AName: string;
  const ADefault, ABase: Single): Single;
var
  LValue: string;
  LNumber: Double;
begin
  // Lengths are in millimeters, or in percent of ABase when they end with %.
  LValue := Trim(ANode.GetString(AName));
  if LValue = '' then
    Exit(ADefault);
  if LValue.EndsWith('%') then
  begin
    if not TryStrToFloat(Trim(LValue.TrimRight(['%'])), LNumber, TFormatSettings.Invariant) then
      raise EKPDFReportError.CreateFmt(_('Invalid length "%s" in %s.'), [LValue, AName]);
    Exit(ABase * LNumber / 100);
  end;
  if not TryStrToFloat(LValue.Replace(',', '.'), LNumber, TFormatSettings.Invariant) then
    raise EKPDFReportError.CreateFmt(_('Invalid length "%s" in %s.'), [LValue, AName]);
  Result := LNumber * MM;
end;

function TKPDFReportEngine.ReadAlign(const ANode: TEFTree; const ADefault: TAlign): TAlign;
var
  LValue: string;
begin
  LValue := Trim(ANode.GetString('Align'));
  if LValue = '' then
    Result := ADefault
  else if SameText(LValue, 'Left') then
    Result := alLeft
  else if SameText(LValue, 'Center') then
    Result := alCenter
  else if SameText(LValue, 'Right') then
    Result := alRight
  else if SameText(LValue, 'Justified') then
    Result := alJustified
  else
    raise EKPDFReportError.CreateFmt(_('Invalid alignment "%s".'), [LValue]);
end;

{ Pages }

procedure TKPDFReportEngine.SetupPage;
const
  SIZES: array[0..4] of record Name: string; W, H: Single; end = (
    (Name: 'A4'; W: 210; H: 297), (Name: 'A3'; W: 297; H: 420), (Name: 'A5'; W: 148; H: 210),
    (Name: 'Letter'; W: 215.9; H: 279.4), (Name: 'Legal'; W: 215.9; H: 355.6));
var
  LPage: TEFNode;
  LSize: string;
  LWidth, LHeight, LMargin: Single;
  I: Integer;
begin
  LWidth := SIZES[0].W;
  LHeight := SIZES[0].H;
  LMargin := 20 * MM;
  FLandscape := False;
  FBandGap := 4 * MM;
  LPage := FTemplate.FindNode('Page');
  if Assigned(LPage) then
  begin
    LSize := Trim(LPage.GetString('Size', 'A4'));
    I := 0;
    while (I <= High(SIZES)) and not SameText(SIZES[I].Name, LSize) do
      Inc(I);
    if I > High(SIZES) then
      raise EKPDFReportError.CreateFmt(_('Unknown page size "%s".'), [LSize]);
    // Width and Height (millimeters) replace the named size.
    LWidth := LPage.GetFloat('Width', SIZES[I].W);
    LHeight := LPage.GetFloat('Height', SIZES[I].H);
    FLandscape := SameText(Trim(LPage.GetString('Orientation')), 'Landscape');
    LMargin := ReadLength(LPage, 'Margins', LMargin, 0);
    FBandGap := ReadLength(LPage, 'BandGap', FBandGap, 0);
  end;
  // The short and the long side: the orientation chooses which is the width.
  FPageWidth := Min(LWidth, LHeight) * MM;
  FPageHeight := Max(LWidth, LHeight) * MM;
  FMarginLeft := LMargin;
  FMarginTop := LMargin;
  FMarginRight := LMargin;
  FMarginBottom := LMargin;
  if Assigned(LPage) and Assigned(LPage.FindNode('Margins')) then
  begin
    FMarginLeft := ReadLength(LPage, 'Margins/Left', LMargin, 0);
    FMarginTop := ReadLength(LPage, 'Margins/Top', LMargin, 0);
    FMarginRight := ReadLength(LPage, 'Margins/Right', LMargin, 0);
    FMarginBottom := ReadLength(LPage, 'Margins/Bottom', LMargin, 0);
  end;
end;

function TKPDFReportEngine.BodyLeft: Single;
begin
  Result := FMarginLeft;
end;

function TKPDFReportEngine.BodyWidth: Single;
begin
  if Assigned(FPage) then
    Result := FPage.Width - FMarginLeft - FMarginRight
  else
    Result := IfThen(FLandscape, FPageHeight, FPageWidth) - FMarginLeft - FMarginRight;
end;

function TKPDFReportEngine.BodyTop: Single;
begin
  Result := FPage.Height - FMarginTop - FHeaderHeight;
  if FHeaderHeight > 0 then
    Result := Result - FBandGap;
end;

function TKPDFReportEngine.BodyBottom: Single;
begin
  Result := FMarginBottom + FFooterHeight;
  if FFooterHeight > 0 then
    Result := Result + FBandGap;
end;

procedure TKPDFReportEngine.NewPage;
begin
  if FLandscape then
    FPage := FDocument.NewPage(FPageHeight, FPageWidth)
  else
    FPage := FDocument.NewPage(FPageWidth, FPageHeight);
  if FPage = nil then
    raise EKPDFReportError.Create(_('PDFium could not create the page.'));
  FPages.Add(FPage);
  FY := BodyTop;
end;

procedure TKPDFReportEngine.Reserve(const AHeight: Single);
begin
  if FMeasuring or FInBand then
    Exit;
  // At the top of the page there is nowhere better to go.
  if (FY - AHeight < BodyBottom) and (FY < BodyTop) then
    NewPage;
end;

{ Drawing }

procedure TKPDFReportEngine.DrawText(const AText: string; const AX, ABaseline: Single;
  const AFont: TFontSpec);
var
  LObject: FPDF_PAGEOBJECT;
begin
  if FMeasuring or (AText = '') then
    Exit;
  LObject := FPDFPageObj_CreateTextObj(FDocument.Handle, GetFont(AFont.Font), AFont.Size);
  FPDFText_SetText(LObject, FPDF_WIDESTRING(PWideChar(AText)));
  FPDFPageObj_SetFillColor(LObject, TAlphaColorRec(AFont.Color).R, TAlphaColorRec(AFont.Color).G,
    TAlphaColorRec(AFont.Color).B, 255);
  FPDFPageObj_Transform(LObject, 1, 0, 0, 1, AX, ABaseline);
  FPDFPage_InsertObject(FPage.Handle, LObject);
end;

procedure TKPDFReportEngine.DrawRect(const AX, ATop, AWidth, AHeight: Single;
  const AFill: Boolean; const AColor: TAlphaColor; const AThickness: Single);
var
  LObject: FPDF_PAGEOBJECT;
begin
  if FMeasuring then
    Exit;
  LObject := FPDFPageObj_CreateNewRect(AX, ATop - AHeight, AWidth, AHeight);
  if AFill then
  begin
    FPDFPageObj_SetFillColor(LObject, TAlphaColorRec(AColor).R, TAlphaColorRec(AColor).G,
      TAlphaColorRec(AColor).B, 255);
    FPDFPath_SetDrawMode(LObject, FPDF_FILLMODE_WINDING, 0);
  end
  else
  begin
    FPDFPageObj_SetStrokeColor(LObject, TAlphaColorRec(AColor).R, TAlphaColorRec(AColor).G,
      TAlphaColorRec(AColor).B, 255);
    FPDFPageObj_SetStrokeWidth(LObject, AThickness);
    FPDFPath_SetDrawMode(LObject, FPDF_FILLMODE_NONE, 1);
  end;
  FPDFPage_InsertObject(FPage.Handle, LObject);
end;

procedure TKPDFReportEngine.DrawLine(const AX1, AY1, AX2, AY2: Single;
  const AColor: TAlphaColor; const AThickness: Single);
var
  LObject: FPDF_PAGEOBJECT;
begin
  if FMeasuring then
    Exit;
  LObject := FPDFPageObj_CreateNewPath(AX1, AY1);
  FPDFPath_LineTo(LObject, AX2, AY2);
  FPDFPageObj_SetStrokeColor(LObject, TAlphaColorRec(AColor).R, TAlphaColorRec(AColor).G,
    TAlphaColorRec(AColor).B, 255);
  FPDFPageObj_SetStrokeWidth(LObject, AThickness);
  FPDFPath_SetDrawMode(LObject, FPDF_FILLMODE_NONE, 1);
  FPDFPage_InsertObject(FPage.Handle, LObject);
end;

procedure TKPDFReportEngine.DrawImage(const AFileName: string; const AX, ATop: Single;
  var AWidth, AHeight: Single);
var
  LImageWidth, LImageHeight: UINT;
  LStride: Integer;
  LPixels: TBytes;
  LBitmap: FPDF_BITMAP;
  LImage: FPDF_PAGEOBJECT;
  LPage: FPDF_PAGE;
  LComInitialized: Boolean;

  // Decoded with WIC (any format Windows reads), without VCL. Missing sizes
  // follow the proportions of the image; with neither, 96 pixels per inch.
  // The interfaces are local to this procedure, so that they are released
  // before COM is closed. False: only the size was asked for.
  function Decode: Boolean;
  var
    LFactory: IWICImagingFactory;
    LDecoder: IWICBitmapDecoder;
    LFrame: IWICBitmapFrameDecode;
    LConverter: IWICFormatConverter;
  begin
    OleCheck(CoCreateInstance(CLSID_WICImagingFactory, nil, CLSCTX_INPROC_SERVER,
      IWICImagingFactory, LFactory));
    OleCheck(LFactory.CreateDecoderFromFilename(PWideChar(AFileName), GUID_NULL,
      GENERIC_READ, WICDecodeMetadataCacheOnDemand, LDecoder));
    OleCheck(LDecoder.GetFrame(0, LFrame));
    OleCheck(LFactory.CreateFormatConverter(LConverter));
    OleCheck(LConverter.Initialize(LFrame, GUID_WICPixelFormat32bppBGRA,
      WICBitmapDitherTypeNone, nil, 0, WICBitmapPaletteTypeCustom));
    OleCheck(LConverter.GetSize(LImageWidth, LImageHeight));
    if (LImageWidth = 0) or (LImageHeight = 0) then
      raise EKPDFReportError.Create(_('The image is empty.'));
    if (AWidth <= 0) and (AHeight <= 0) then
      AWidth := LImageWidth * 72 / 96;
    if AHeight <= 0 then
      AHeight := AWidth * LImageHeight / LImageWidth
    else if AWidth <= 0 then
      AWidth := AHeight * LImageWidth / LImageHeight;
    if FMeasuring then
      Exit(False);
    LStride := LImageWidth * 4;
    SetLength(LPixels, LStride * Integer(LImageHeight));
    OleCheck(LConverter.CopyPixels(nil, LStride, Length(LPixels), @LPixels[0]));
    Result := True;
  end;

begin
  // A report may be generated in a thread that never opened COM (a
  // background job): it is opened here, and closed only if it was.
  LComInitialized := Succeeded(CoInitializeEx(nil, COINIT_MULTITHREADED));
  try
    try
      if not Decode then
        Exit;
    except
      on E: EKPDFReportError do
        raise;
      on E: Exception do
        raise EKPDFReportError.CreateFmt(_('Error on file "%s": %s'), [AFileName, E.Message]);
    end;
  finally
    if LComInitialized then
      CoUninitialize;
  end;

  LBitmap := FPDFBitmap_CreateEx(LImageWidth, LImageHeight, FPDFBitmap_BGRA, @LPixels[0], LStride);
  try
    LImage := FPDFPageObj_NewImageObj(FDocument.Handle);
    LPage := FPage.Handle;
    FPDFImageObj_SetBitmap(@LPage, 1, LImage, LBitmap);
    FPDFImageObj_SetMatrix(LImage, AWidth, 0, 0, AHeight, AX, ATop - AHeight);
    FPDFPage_InsertObject(FPage.Handle, LImage);
  finally
    FPDFBitmap_Destroy(LBitmap);
  end;
end;

{ Data and expressions }

function TKPDFReportEngine.LookupValue(const AName: string; out AValue: Variant): Boolean;
var
  I: Integer;
begin
  if SameText(AName, 'PageNumber') then
  begin
    AValue := FPageNumber;
    Exit(True);
  end;
  if SameText(AName, 'PageCount') then
  begin
    AValue := FPageCount;
    Exit(True);
  end;
  // The innermost row first, then the rows around it, then the root.
  for I := FScope.Count - 1 downto 0 do
    if FScope[I].TryGetValue(AName, AValue) then
      Exit(True);
  Result := False;
end;

function TKPDFReportEngine.FormatValue(const AValue: Variant; const AFormat: string): string;
var
  LDate: TDateTime;
begin
  if VarIsNull(AValue) or VarIsEmpty(AValue) then
    Exit('');
  case VarType(AValue) and varTypeMask of
    varDate:
    begin
      LDate := VarToDateTime(AValue);
      if AFormat <> '' then
        Result := FormatDateTime(AFormat, LDate, FFormatSettings)
      else if Frac(LDate) = 0 then
        Result := DateToStr(LDate, FFormatSettings)
      else if Trunc(LDate) = 0 then
        Result := FormatDateTime(FFormatSettings.ShortTimeFormat, LDate, FFormatSettings)
      else
        Result := DateToStr(LDate, FFormatSettings) + ' ' +
          FormatDateTime(FFormatSettings.ShortTimeFormat, LDate, FFormatSettings);
    end;
    varSingle, varDouble, varCurrency:
      Result := FormatFloat(IfThen(AFormat <> '', AFormat, '#,##0.00'), Double(AValue), FFormatSettings);
    varSmallint, varInteger, varShortInt, varByte, varWord, varLongWord, varInt64, varUInt64:
      if AFormat <> '' then
        Result := FormatFloat(AFormat, Double(AValue), FFormatSettings)
      else
        Result := VarToStr(AValue);
  else
    if VarIsFMTBcd(AValue) then
      Result := FormatFloat(IfThen(AFormat <> '', AFormat, '#,##0.00'), Double(AValue), FFormatSettings)
    else
      Result := VarToStr(AValue);
  end;
end;

function TKPDFReportEngine.ExpandValues(const ASource: string; const AHtml: Boolean;
  out AAllFilled: Boolean): string;
var
  LName, LFormat, LText: string;
  LValue: Variant;
  LBuilder: TStringBuilder;
  I, J, K: Integer;
begin
  AAllFilled := True;
  if not ASource.Contains('{') then
    Exit(ASource);
  LBuilder := TStringBuilder.Create;
  try
    I := 1;
    while I <= Length(ASource) do
    begin
      J := 0;
      if ASource[I] = '{' then
      begin
        J := I + 1;
        while (J <= Length(ASource)) and not CharInSet(ASource[J], ['{', '}', #10, #13]) do
          Inc(J);
        if (J > Length(ASource)) or (ASource[J] <> '}') then
          J := 0;
      end;
      if J = 0 then
      begin
        LBuilder.Append(ASource[I]);
        Inc(I);
        Continue;
      end;
      // {Name} or {Name:format}
      LName := Copy(ASource, I + 1, J - I - 1);
      LFormat := '';
      K := Pos(':', LName);
      if K > 0 then
      begin
        LFormat := Copy(LName, K + 1, MaxInt);
        LName := Copy(LName, 1, K - 1);
      end;
      LText := '';
      if LookupValue(Trim(LName), LValue) then
        if SameText(LFormat, 'html') then
          LText := FormatValue(LValue, '')
        else
        begin
          LText := FormatValue(LValue, LFormat);
          // In a rich text the value is text, not markup.
          if AHtml then
            LText := TNetEncoding.HTML.Encode(LText).Replace(#13#10, '<br>').Replace(#10, '<br>');
        end;
      if Trim(LText) = '' then
        AAllFilled := False;
      LBuilder.Append(LText);
      I := J + 1;
    end;
    Result := LBuilder.ToString;
  finally
    FreeAndNil(LBuilder);
  end;
end;

function TKPDFReportEngine.Expand(const AExpression: string; const AHtml: Boolean): string;
var
  LSource, LPart: string;
  LFilled: Boolean;
  I, J: Integer;
begin
  // The macros of the template first: the data is never expanded as a macro.
  LSource := AExpression;
  if LSource.Contains('%') then
    TEFMacroExpansionEngine.Instance.Expand(LSource);
  // [[...]] is an optional part: it stays only if every value in it is filled.
  Result := '';
  I := 1;
  while I <= Length(LSource) do
  begin
    J := PosEx('[[', LSource, I);
    if J = 0 then
      J := Length(LSource) + 1;
    Result := Result + ExpandValues(Copy(LSource, I, J - I), AHtml, LFilled);
    if J > Length(LSource) then
      Break;
    I := PosEx(']]', LSource, J + 2);
    if I = 0 then
    begin
      Result := Result + ExpandValues(Copy(LSource, J, MaxInt), AHtml, LFilled);
      Break;
    end;
    LPart := ExpandValues(Copy(LSource, J + 2, I - J - 2), AHtml, LFilled);
    if LFilled then
      Result := Result + LPart;
    Inc(I, 2);
  end;
end;

function TKPDFReportEngine.IsTrue(const ANode: TEFTree; const AName: string;
  const ADefault: Boolean): Boolean;
var
  LNode: TEFNode;
  LValue: string;
  LNot: Boolean;
begin
  LNode := ANode.FindNode(AName);
  if not Assigned(LNode) then
    Exit(ADefault);
  LValue := Trim(LNode.AsString);
  LNot := StartsText('not ', LValue);
  if LNot then
    LValue := Trim(Copy(LValue, 5, MaxInt));
  LValue := Trim(Expand(LValue));
  Result := not MatchText(LValue, ['', '0', 'False', 'No', 'N', 'F', '0,00', '0.00']);
  if LNot then
    Result := not Result;
end;

function TKPDFReportEngine.FindDataSet(const AName: string): TKPDFReportDataSet;
var
  I: Integer;
  LNode: TEFNode;
  LQuery: TEFDBQuery;
  LConnection: TEFDBConnection;
  LDatabaseName: string;
  LValue: Variant;
begin
  for I := FScope.Count - 1 downto 0 do
  begin
    Result := FScope[I].FindDataSet(AName);
    if Assigned(Result) then
      Exit;
  end;
  // Declared in the template: read now, with the parameters taken from the
  // values in scope (so a query inside a Repeat is the detail of its row).
  LNode := FTemplate.FindNode('DataSets/' + AName);
  if not Assigned(LNode) then
    raise EKPDFReportError.CreateFmt(_('Dataset "%s" not found.'), [AName]);
  LDatabaseName := LNode.GetExpandedString('DatabaseName');
  if LDatabaseName <> '' then
    LConnection := TKConfig.DatabaseFor(LDatabaseName)
  else
    LConnection := TKConfig.Database;
  Result := TKPDFReportDataSet.Create;
  FQueried.Add(Result);
  LQuery := LConnection.CreateDBQuery;
  try
    LQuery.CommandText := LNode.GetString('SQL');
    for I := 0 to LQuery.Params.Count - 1 do
      if LookupValue(LQuery.Params[I].Name, LValue) and not VarIsNull(LValue) and not VarIsEmpty(LValue) then
        LQuery.Params[I].Value := LValue
      else
      begin
        LQuery.Params[I].DataType := ftString;
        LQuery.Params[I].Clear;
      end;
    LQuery.Open;
    try
      Result.LoadFromDataSet(LQuery.DataSet);
    finally
      LQuery.Close;
    end;
  finally
    FreeAndNil(LQuery);
  end;
end;

{ Text }

function TKPDFReportEngine.PlainTokens(const AText: string; const AFont: TFontSpec): TArray<TToken>;
var
  LLines: TArray<string>;
  LWord: string;
  LToken: TToken;
  I: Integer;
begin
  Result := nil;
  LLines := AText.Replace(#13#10, #10).Replace(#13, #10).Replace(#9, ' ').Split([#10]);
  LToken.Font := AFont;
  for I := 0 to High(LLines) do
  begin
    if I > 0 then
    begin
      LToken.Kind := tkLineBreak;
      LToken.Text := '';
      Result := Result + [LToken];
    end;
    for LWord in LLines[I].Split([' '], TStringSplitOptions.ExcludeEmpty) do
    begin
      LToken.Kind := tkWord;
      LToken.Text := LWord;
      Result := Result + [LToken];
    end;
  end;
end;

function TKPDFReportEngine.HtmlTokens(const AHtml: string; const AFont: TFontSpec): TArray<TToken>;
var
  LTokens: TList<TToken>;
  LBold, LItalic, I, J: Integer;
  LTag, LName, LPrefix: string;
  LClosing, LPending: Boolean;
  LOrdered: TList<Integer>;

  procedure AddBreak(const AKind: TTokenKind);
  var
    LToken: TToken;
  begin
    // No break at the start, and a paragraph break absorbs the line breaks.
    if LTokens.Count = 0 then
      Exit;
    if LTokens.Last.Kind <> tkWord then
    begin
      if AKind = tkParagraph then
      begin
        LToken := LTokens.Last;
        LToken.Kind := tkParagraph;
        LTokens[LTokens.Count - 1] := LToken;
      end;
      Exit;
    end;
    LToken.Kind := AKind;
    LToken.Text := '';
    LToken.Font := AFont;
    LTokens.Add(LToken);
  end;

  procedure AddText(const AText: string);
  var
    LText, LWord: string;
    LToken: TToken;
  begin
    LText := TNetEncoding.HTML.Decode(AText.Replace('&nbsp;', ' ')).Replace(#160, ' ')
      .Replace(#13, ' ').Replace(#10, ' ').Replace(#9, ' ');
    LToken.Kind := tkWord;
    LToken.Font := AFont;
    LToken.Font.Font := StyledFont(AFont.Font, LBold > 0, LItalic > 0);
    for LWord in LText.Split([' '], TStringSplitOptions.ExcludeEmpty) do
    begin
      LToken.Text := LPrefix + LWord;
      LPrefix := '';
      LTokens.Add(LToken);
    end;
  end;

begin
  // The markup of a rich text field: bold, italic, line and paragraph
  // breaks, headings (bold) and lists. Anything else is ignored.
  LTokens := TList<TToken>.Create;
  LOrdered := TList<Integer>.Create;
  try
    LBold := 0;
    LItalic := 0;
    LPrefix := '';
    LPending := False;
    I := 1;
    while I <= Length(AHtml) do
    begin
      if AHtml[I] <> '<' then
      begin
        J := PosEx('<', AHtml, I);
        if J = 0 then
          J := Length(AHtml) + 1;
        if not LPending then
          AddText(Copy(AHtml, I, J - I));
        I := J;
        Continue;
      end;
      J := PosEx('>', AHtml, I);
      if J = 0 then
        Break;
      LTag := Copy(AHtml, I + 1, J - I - 1);
      I := J + 1;
      LClosing := LTag.StartsWith('/');
      LTag := LTag.TrimLeft(['/']);
      J := 1;
      while (J <= Length(LTag)) and CharInSet(LTag[J], ['a'..'z', 'A'..'Z', '0'..'9']) do
        Inc(J);
      LName := LowerCase(Copy(LTag, 1, J - 1));
      if (LName = 'style') or (LName = 'script') then
        LPending := not LClosing
      else if LPending then
        Continue
      else if (LName = 'b') or (LName = 'strong') then
        LBold := Max(0, LBold + IfThen(LClosing, -1, 1))
      else if (LName = 'i') or (LName = 'em') then
        LItalic := Max(0, LItalic + IfThen(LClosing, -1, 1))
      else if LName = 'br' then
        AddBreak(tkLineBreak)
      else if (LName = 'p') or (LName = 'div') or (LName = 'blockquote') then
        AddBreak(tkParagraph)
      else if (Length(LName) = 2) and (LName[1] = 'h') and CharInSet(LName[2], ['1'..'6']) then
      begin
        AddBreak(tkParagraph);
        LBold := Max(0, LBold + IfThen(LClosing, -1, 1));
      end
      else if (LName = 'ul') or (LName = 'ol') then
      begin
        AddBreak(tkParagraph);
        if LClosing then
        begin
          if LOrdered.Count > 0 then
            LOrdered.Delete(LOrdered.Count - 1);
        end
        else
          LOrdered.Add(IfThen(LName = 'ol', 1, 0));
      end
      else if LName = 'li' then
      begin
        AddBreak(tkLineBreak);
        if not LClosing then
          if (LOrdered.Count > 0) and (LOrdered.Last > 0) then
          begin
            LPrefix := IntToStr(LOrdered.Last) + '. ';
            LOrdered[LOrdered.Count - 1] := LOrdered.Last + 1;
          end
          else
            LPrefix := '- ';
      end;
    end;
    // No break at the end.
    while (LTokens.Count > 0) and (LTokens.Last.Kind <> tkWord) do
      LTokens.Delete(LTokens.Count - 1);
    Result := LTokens.ToArray;
  finally
    FreeAndNil(LOrdered);
    FreeAndNil(LTokens);
  end;
end;

function TKPDFReportEngine.LayoutText(const ATokens: TArray<TToken>; const AWidth,
  ALineSpacing: Single; const ADefaultFont: TFontSpec): TArray<TLine>;
var
  LLines: TList<TLine>;
  LLine: TLine;
  LToken, LPiece, LHead: TToken;
  LWidth, LSpace: Single;
  I: Integer;

  procedure NewLine;
  begin
    LLine.Words := nil;
    LLine.Width := 0;
    LLine.Height := 0;
    LLine.Size := 0;
    LLine.Wrapped := False;
    LLine.SpaceAfter := 0;
  end;

  procedure CloseLine(const AWrapped: Boolean; const ASpaceAfter: Single);
  begin
    if LLine.Height = 0 then
      LLine.Height := ADefaultFont.Size * ALineSpacing;
    LLine.Wrapped := AWrapped;
    LLine.SpaceAfter := ASpaceAfter;
    LLines.Add(LLine);
    NewLine;
  end;

  procedure Append(const AToken: TToken; const AWidth: Single);
  begin
    if Length(LLine.Words) > 0 then
      LLine.Width := LLine.Width + CharWidth(' ', AToken.Font.Font) * AToken.Font.Size;
    LLine.Words := LLine.Words + [AToken];
    LLine.Width := LLine.Width + AWidth;
    LLine.Height := Max(LLine.Height, AToken.Font.Size * ALineSpacing);
    LLine.Size := Max(LLine.Size, AToken.Font.Size);
  end;

begin
  LLines := TList<TLine>.Create;
  try
    NewLine;
    for LToken in ATokens do
    begin
      case LToken.Kind of
        tkLineBreak: CloseLine(False, 0);
        tkParagraph: CloseLine(False, ADefaultFont.Size * ALineSpacing * 0.5);
        tkWord:
        begin
          LWidth := TextWidth(LToken.Text, LToken.Font);
          LSpace := 0;
          if Length(LLine.Words) > 0 then
            LSpace := CharWidth(' ', LToken.Font.Font) * LToken.Font.Size;
          if (LLine.Width + LSpace + LWidth > AWidth + WIDTH_TOLERANCE) and (Length(LLine.Words) > 0) then
            CloseLine(True, 0);
          // A word wider than the line breaks where it happens.
          LPiece := LToken;
          while (Length(LPiece.Text) > 1) and (TextWidth(LPiece.Text, LPiece.Font) > AWidth + WIDTH_TOLERANCE) do
          begin
            I := Length(LPiece.Text) - 1;
            while (I > 1) and (TextWidth(Copy(LPiece.Text, 1, I), LPiece.Font) > AWidth) do
              Dec(I);
            LHead := LPiece;
            LHead.Text := Copy(LPiece.Text, 1, I);
            Append(LHead, TextWidth(LHead.Text, LHead.Font));
            CloseLine(False, 0);
            LPiece.Text := Copy(LPiece.Text, I + 1, MaxInt);
          end;
          Append(LPiece, TextWidth(LPiece.Text, LPiece.Font));
        end;
      end;
    end;
    if (Length(LLine.Words) > 0) or (LLines.Count = 0) then
      CloseLine(False, 0);
    Result := LLines.ToArray;
  finally
    FreeAndNil(LLines);
  end;
end;

procedure TKPDFReportEngine.DrawTextLine(const ALine: TLine; const AX, AWidth: Single;
  const AAlign: TAlign);
var
  LX, LBaseline, LExtra: Single;
  LSegment: string;
  LFont: TFontSpec;
  I: Integer;

  procedure Flush;
  begin
    if LSegment <> '' then
      DrawText(LSegment, LX, LBaseline, LFont);
    LX := LX + TextWidth(LSegment, LFont);
    LSegment := '';
  end;

begin
  // The top of the line is FY; the caller moves FY.
  if FMeasuring or (Length(ALine.Words) = 0) then
    Exit;
  LBaseline := FY - ALine.Height + ALine.Size * BASELINE_RATIO;
  LExtra := 0;
  LX := AX;
  case AAlign of
    alCenter: LX := AX + (AWidth - ALine.Width) / 2;
    alRight: LX := AX + AWidth - ALine.Width;
    alJustified:
      if ALine.Wrapped and (Length(ALine.Words) > 1) then
        LExtra := (AWidth - ALine.Width) / (Length(ALine.Words) - 1);
  end;
  LSegment := '';
  LFont := ALine.Words[0].Font;
  for I := 0 to High(ALine.Words) do
  begin
    // Words of the same font go in one text object, unless justified.
    if (I > 0) and ((LExtra > 0) or (ALine.Words[I].Font.Font <> LFont.Font) or
      (ALine.Words[I].Font.Size <> LFont.Size) or (ALine.Words[I].Font.Color <> LFont.Color)) then
    begin
      Flush;
      LX := LX + CharWidth(' ', ALine.Words[I].Font.Font) * ALine.Words[I].Font.Size + LExtra;
      LFont := ALine.Words[I].Font;
    end
    else if I > 0 then
      LSegment := LSegment + ' ';
    LSegment := LSegment + ALine.Words[I].Text;
  end;
  Flush;
end;

{ Items }

procedure TKPDFReportEngine.RenderText(const ANode: TEFNode);
var
  LText: string;
  LFont: TFontSpec;
  LTokens: TArray<TToken>;
  LLines: TArray<TLine>;
  LLine: TLine;
  LLeft, LWidth, LSpacing, LHeight, LKeep: Single;
  LAlign: TAlign;
  LHtml: Boolean;
begin
  LHtml := SameText(Trim(ANode.GetString('Format')), 'Html');
  LText := Expand(ANode.GetString('Expression', ANode.AsString), LHtml);
  if Trim(LText) = '' then
    Exit;
  LFont := ReadFont(ANode, FDefaultFont);
  if LHtml then
    LTokens := HtmlTokens(LText, LFont)
  else
    LTokens := PlainTokens(LText, LFont);
  if Length(LTokens) = 0 then
    Exit;
  LLeft := ReadLength(ANode, 'Left', 0, BodyWidth);
  LWidth := ReadLength(ANode, 'Width', BodyWidth - LLeft, BodyWidth);
  LSpacing := ANode.GetFloat('LineSpacing', DEFAULT_LINE_SPACING);
  LAlign := ReadAlign(ANode, alLeft);
  LLines := LayoutText(LTokens, LWidth, LSpacing, LFont);

  LHeight := 0;
  for LLine in LLines do
    LHeight := LHeight + LLine.Height + LLine.SpaceAfter;
  // KeepWithNext: millimeters that must stay free under the text, for the
  // item that follows (a title is not left alone at the bottom of a page).
  LKeep := ReadLength(ANode, 'KeepWithNext', 0, 0);
  if ANode.GetBoolean('KeepTogether') or (LKeep > 0) then
    Reserve(LHeight + LKeep);

  for LLine in LLines do
  begin
    Reserve(LLine.Height);
    DrawTextLine(LLine, BodyLeft + LLeft, LWidth, LAlign);
    FY := FY - LLine.Height - LLine.SpaceAfter;
  end;
end;

procedure TKPDFReportEngine.RenderTable(const ANode: TEFNode);
var
  LDataSet: TKPDFReportDataSet;
  LColumns: TArray<TColumn>;
  LRows: TList<TArray<TCell>>;
  LHeader: TArray<TCell>;
  LFont, LHeaderFont: TFontSpec;
  LNatural, LMinimum, LWidths: TArray<Single>;
  LAvailable, LTotal, LFixed, LTextNatural, LTextMinimum, LSize, LLeft, LSpacing: Single;
  LCompact, LBorders, LShowHeader: Boolean;
  LBorderColor, LHeaderBackground: TAlphaColor;
  LColumnsNode: TEFNode;
  LCells: TArray<TCell>;
  I, J: Integer;

  procedure AddColumn(const AColumnNode: TEFNode);
  var
    LColumn: TColumn;
    LField, LFormat: string;
    LIndex: Integer;
  begin
    LColumn.Node := AColumnNode;
    LColumn.Header := Expand(AColumnNode.GetString('Header'));
    LColumn.Expression := AColumnNode.GetString('Expression', AColumnNode.AsString);
    // Field: the name of the value, itself an expression. It is expanded
    // now, with the row of a repeated column in scope.
    LField := Trim(Expand(AColumnNode.GetString('Field')));
    if LField <> '' then
    begin
      LFormat := AColumnNode.GetString('Format');
      LColumn.Expression := '{' + LField + IfThen(LFormat <> '', ':' + LFormat, '') + '}';
    end;
    LColumn.Align := ReadAlign(AColumnNode, alLeft);
    // Numbers on the right do not wrap, unless told otherwise.
    LColumn.NoWrap := AColumnNode.GetBoolean('NoWrap', LColumn.Align = alRight);
    LColumn.FixedWidth := ReadLength(AColumnNode, 'Width', 0, LAvailable);
    LIndex := Length(LColumns);
    SetLength(LColumns, LIndex + 1);
    SetLength(LHeader, LIndex + 1);
    LColumns[LIndex] := LColumn;
    LHeader[LIndex].Text := LColumn.Header;
    LHeader[LIndex].Bold := False;
    LHeader[LIndex].Indent := 0;
  end;

  // Columns: Column nodes, and Repeat nodes that give one column (or one
  // group of columns) for every row of a dataset: a pivot.
  procedure AddColumns(const ANodes: TEFNode);
  var
    LIndex, LRow: Integer;
    LChild, LItems: TEFNode;
    LRepeat: TKPDFReportDataSet;
  begin
    for LIndex := 0 to ANodes.ChildCount - 1 do
    begin
      LChild := ANodes.Children[LIndex];
      if SameText(LChild.Name, 'Repeat') then
      begin
        LRepeat := FindDataSet(LChild.GetString('DataSet', LChild.AsString));
        LItems := LChild.FindNode('Columns');
        if not Assigned(LItems) then
          LItems := LChild;
        for LRow := 0 to LRepeat.RowCount - 1 do
        begin
          FScope.Add(LRepeat[LRow]);
          try
            AddColumns(LItems);
          finally
            FScope.Delete(FScope.Count - 1);
          end;
        end;
      end
      else if SameText(LChild.Name, 'Column') then
        AddColumn(LChild);
    end;
  end;

  function CellFont(const ACell: TCell; const AHeader: Boolean): TFontSpec;
  begin
    if AHeader then
      Result := LHeaderFont
    else
      Result := LFont;
    Result.Size := LSize;
    if ACell.Bold then
      Result.Font := StyledFont(Result.Font, True, False);
  end;

  function Padding(const ACell: TCell): Single;
  begin
    Result := 2 * CELL_PADDING_X + ACell.Indent;
  end;

  procedure Measure;
  var
    LCol, LRow: Integer;
    LWord: string;
    LCell: TCell;
    LWidth: Single;
  begin
    SetLength(LNatural, Length(LColumns));
    SetLength(LMinimum, Length(LColumns));
    for LCol := 0 to High(LColumns) do
    begin
      LNatural[LCol] := 0;
      if LColumns[LCol].FixedWidth > 0 then
      begin
        LNatural[LCol] := LColumns[LCol].FixedWidth;
        LMinimum[LCol] := LNatural[LCol];
        Continue;
      end;
      // The header wraps: its longest word counts. A compact table has
      // room to spare, and keeps its headers on one line.
      if LShowHeader then
      begin
        for LWord in LHeader[LCol].Text.Split([' ', #10]) do
          LNatural[LCol] := Max(LNatural[LCol], TextWidth(LWord, CellFont(LHeader[LCol], True)) + 2 * CELL_PADDING_X);
        LMinimum[LCol] := LNatural[LCol];
        if LCompact then
          LNatural[LCol] := TextWidth(LHeader[LCol].Text, CellFont(LHeader[LCol], True)) + 2 * CELL_PADDING_X;
      end
      else
        LMinimum[LCol] := 0;
      for LRow := 0 to LRows.Count - 1 do
      begin
        LCell := LRows[LRow][LCol];
        LWidth := 0;
        for LWord in LCell.Text.Split([#10]) do
          LWidth := Max(LWidth, TextWidth(LWord, CellFont(LCell, False)));
        LWidth := LWidth + Padding(LCell);
        LNatural[LCol] := Max(LNatural[LCol], LWidth);
        if LColumns[LCol].NoWrap then
          LMinimum[LCol] := Max(LMinimum[LCol], LWidth)
        else
          for LWord in LCell.Text.Split([' ', #10]) do
            LMinimum[LCol] := Max(LMinimum[LCol], Min(TextWidth(LWord, CellFont(LCell, False)) + Padding(LCell),
              MAX_MIN_TEXT_WIDTH + Padding(LCell)));
      end;
    end;
  end;

  function IsFixed(const ACol: Integer): Boolean;
  begin
    Result := LColumns[ACol].NoWrap or (LColumns[ACol].FixedWidth > 0);
  end;

  function Compute: Boolean;
  var
    LCol: Integer;
    LRest: Single;
  begin
    SetLength(LWidths, Length(LColumns));
    LTotal := 0;
    LFixed := 0;
    LTextNatural := 0;
    LTextMinimum := 0;
    for LCol := 0 to High(LColumns) do
    begin
      LTotal := LTotal + LNatural[LCol];
      if IsFixed(LCol) then
        LFixed := LFixed + LNatural[LCol]
      else
      begin
        LTextNatural := LTextNatural + LNatural[LCol];
        LTextMinimum := LTextMinimum + LMinimum[LCol];
      end;
    end;
    Result := True;
    if LTotal <= LAvailable then
    begin
      // It fits: a compact table stays as wide as its content, the others
      // widen the columns of text (or all of them, when there is none).
      LRest := IfThen(LCompact, 0, LAvailable - LTotal);
      for LCol := 0 to High(LColumns) do
        if LTextNatural > 0 then
          LWidths[LCol] := LNatural[LCol] + IfThen(IsFixed(LCol), 0, LRest * LNatural[LCol] / LTextNatural)
        else
          LWidths[LCol] := LNatural[LCol] + LRest * LNatural[LCol] / Max(LTotal, 0.001);
    end
    else if LFixed + LTextMinimum <= LAvailable then
    begin
      // Whole numbers; the text shares what is left, and wraps.
      LRest := LAvailable - LFixed - LTextMinimum;
      for LCol := 0 to High(LColumns) do
        if IsFixed(LCol) then
          LWidths[LCol] := LNatural[LCol]
        else
          LWidths[LCol] := LMinimum[LCol] + LRest * (LNatural[LCol] - LMinimum[LCol]) /
            Max(LTextNatural - LTextMinimum, 0.001);
    end
    else
      Result := False;
  end;

  function LayoutRow(const ARow: TArray<TCell>; const AHeader: Boolean): TArray<TArray<TLine>>;
  var
    LCol: Integer;
    LCellFont: TFontSpec;
  begin
    SetLength(Result, Length(LColumns));
    for LCol := 0 to High(LColumns) do
    begin
      LCellFont := CellFont(ARow[LCol], AHeader);
      if LColumns[LCol].NoWrap and not AHeader then
        // As wide as it takes: the column was sized on it.
        Result[LCol] := LayoutText(PlainTokens(ARow[LCol].Text, LCellFont), MaxInt, LSpacing, LCellFont)
      else
        Result[LCol] := LayoutText(PlainTokens(ARow[LCol].Text, LCellFont),
          Max(LWidths[LCol] - Padding(ARow[LCol]), 1), LSpacing, LCellFont);
    end;
  end;

  function RowHeight(const ALines: TArray<TArray<TLine>>): Single;
  var
    LCol: Integer;
    LLine: TLine;
    LHeight: Single;
  begin
    Result := LSize * LSpacing;
    for LCol := 0 to High(ALines) do
    begin
      LHeight := 0;
      for LLine in ALines[LCol] do
        LHeight := LHeight + LLine.Height;
      Result := Max(Result, LHeight);
    end;
    Result := Result + 2 * CELL_PADDING_Y;
  end;

  procedure DrawRow(const ARow: TArray<TCell>; const ALines: TArray<TArray<TLine>>;
    const AHeight: Single; const AHeader: Boolean);
  var
    LCol: Integer;
    LX, LTop: Single;
    LLine: TLine;
    LAlign: TAlign;
  begin
    LTop := FY;
    LX := BodyLeft + LLeft;
    if AHeader then
      DrawRect(LX, LTop, Sum(LWidths), AHeight, True, LHeaderBackground);
    for LCol := 0 to High(LColumns) do
    begin
      if LBorders then
        DrawRect(LX, LTop, LWidths[LCol], AHeight, False, LBorderColor);
      LAlign := LColumns[LCol].Align;
      if AHeader and (LAlign = alJustified) then
        LAlign := alLeft;
      FY := LTop - CELL_PADDING_Y;
      for LLine in ALines[LCol] do
      begin
        DrawTextLine(LLine, LX + CELL_PADDING_X + ARow[LCol].Indent,
          LWidths[LCol] - Padding(ARow[LCol]), LAlign);
        FY := FY - LLine.Height;
      end;
      LX := LX + LWidths[LCol];
    end;
    FY := LTop - AHeight;
  end;

var
  LHeaderLines, LLines: TArray<TArray<TLine>>;
  LHeaderHeight, LHeight: Single;
  LRowBold: Boolean;
  LEmptyText: string;
  LEmptyLine: TLine;
begin
  LDataSet := FindDataSet(ANode.GetString('DataSet', ANode.AsString));
  LColumnsNode := ANode.FindNode('Columns');
  if not Assigned(LColumnsNode) or (LColumnsNode.ChildCount = 0) then
    raise EKPDFReportError.Create(_('The table has no columns.'));
  if LDataSet.RowCount = 0 then
  begin
    // EmptyText replaces the table; without it nothing is printed.
    LEmptyText := Expand(ANode.GetString('EmptyText'));
    if LEmptyText <> '' then
      for LEmptyLine in LayoutText(PlainTokens(LEmptyText, FDefaultFont), BodyWidth,
        DEFAULT_LINE_SPACING, FDefaultFont) do
      begin
        Reserve(LEmptyLine.Height);
        DrawTextLine(LEmptyLine, BodyLeft, BodyWidth, alLeft);
        FY := FY - LEmptyLine.Height;
      end;
    Exit;
  end;

  LFont := ReadFont(ANode, FDefaultFont);
  if not Assigned(ANode.FindNode('Font/Size')) then
    LFont.Size := Max(FDefaultFont.Size - 1, MIN_TABLE_FONT_SIZE);
  LHeaderFont := LFont;
  LHeaderFont.Font := StyledFont(LFont.Font, True, False);
  LHeaderFont := ReadFont(ANode, LHeaderFont, 'HeaderFont');
  LSpacing := ANode.GetFloat('LineSpacing', DEFAULT_LINE_SPACING);
  LLeft := ReadLength(ANode, 'Left', 0, BodyWidth);
  LCompact := SameText(Trim(ANode.GetString('Width')), 'Auto');
  if LCompact then
    LAvailable := BodyWidth - LLeft
  else
    LAvailable := ReadLength(ANode, 'Width', BodyWidth - LLeft, BodyWidth);
  LBorders := ANode.GetBoolean('Borders', True);
  LShowHeader := ANode.GetBoolean('ShowHeader', True);
  LBorderColor := ReadColor(ANode, 'BorderColor', $FF999999);
  LHeaderBackground := ReadColor(ANode, 'HeaderBackground', $FFEBEBEB);

  LColumns := nil;
  LHeader := nil;
  AddColumns(LColumnsNode);
  if Length(LColumns) = 0 then
    raise EKPDFReportError.Create(_('The table has no columns.'));

  LRows := TList<TArray<TCell>>.Create;
  try
    // The cells of every row, with the row in scope.
    for J := 0 to LDataSet.RowCount - 1 do
    begin
      FScope.Add(LDataSet[J]);
      try
        LRowBold := IsTrue(ANode, 'RowBold', False);
        SetLength(LCells, Length(LColumns));
        for I := 0 to High(LColumns) do
        begin
          LCells[I].Text := Expand(LColumns[I].Expression);
          LCells[I].Bold := LRowBold or IsTrue(LColumns[I].Node, 'Bold', False);
          LCells[I].Indent := 0;
          if IsTrue(LColumns[I].Node, 'IndentIf', False) then
            LCells[I].Indent := ReadLength(LColumns[I].Node, 'Indent', 4 * MM, 0);
        end;
        LRows.Add(Copy(LCells));
      finally
        FScope.Delete(FScope.Count - 1);
      end;
    end;
    // The font shrinks until the columns fit; at the smallest size they share
    // the width in proportion and the text wraps.
    LSize := LFont.Size;
    Measure;
    while not Compute do
    begin
      if LSize - 0.5 < MIN_TABLE_FONT_SIZE then
      begin
        for I := 0 to High(LColumns) do
          LWidths[I] := LNatural[I] * LAvailable / LTotal;
        Break;
      end;
      LSize := LSize - 0.5;
      Measure;
    end;

    LHeaderHeight := 0;
    if LShowHeader then
    begin
      LHeaderLines := LayoutRow(LHeader, True);
      LHeaderHeight := RowHeight(LHeaderLines);
    end;
    // The header and the first row together.
    Reserve(LHeaderHeight + RowHeight(LayoutRow(LRows[0], False)));
    if LShowHeader then
      DrawRow(LHeader, LHeaderLines, LHeaderHeight, True);
    for J := 0 to LRows.Count - 1 do
    begin
      LLines := LayoutRow(LRows[J], False);
      LHeight := RowHeight(LLines);
      if not FMeasuring and not FInBand and (FY - LHeight < BodyBottom) then
      begin
        NewPage;
        if LShowHeader and ANode.GetBoolean('RepeatHeader', True) then
          DrawRow(LHeader, LHeaderLines, LHeaderHeight, True);
      end;
      DrawRow(LRows[J], LLines, LHeight, False);
    end;
  finally
    FreeAndNil(LRows);
  end;
end;

procedure TKPDFReportEngine.RenderRepeat(const ANode: TEFNode);
var
  LDataSet: TKPDFReportDataSet;
  LItems: TEFNode;
  LNewPage: Boolean;
  I: Integer;
begin
  LDataSet := FindDataSet(ANode.GetString('DataSet', ANode.AsString));
  LItems := ANode.FindNode('Items');
  if not Assigned(LItems) then
    Exit;
  LNewPage := ANode.GetBoolean('NewPage');
  for I := 0 to LDataSet.RowCount - 1 do
  begin
    if LNewPage and (I > 0) and not FMeasuring and not FInBand then
      NewPage;
    FScope.Add(LDataSet[I]);
    try
      RenderItems(LItems);
    finally
      FScope.Delete(FScope.Count - 1);
    end;
  end;
end;

procedure TKPDFReportEngine.RenderBlock(const ANode: TEFNode);
var
  LItems: TEFNode;
  LHeight: Single;
begin
  LItems := ANode.FindNode('Items');
  if not Assigned(LItems) then
    Exit;
  if ANode.GetBoolean('KeepTogether') and not FMeasuring and not FInBand then
  begin
    LHeight := MeasureItems(LItems);
    if LHeight <= BodyTop - BodyBottom then
      Reserve(LHeight);
  end;
  RenderItems(LItems);
end;

procedure TKPDFReportEngine.RenderInclude(const ANode: TEFNode);
var
  LFileName: string;
  LTree: TEFTree;
  LItems: TEFNode;
begin
  // The Items of another template file, as if they were written here: a
  // letterhead shared by all the reports, for instance.
  LFileName := Expand(ANode.GetString('FileName', ANode.AsString));
  if LFileName = '' then
    Exit;
  if not TPath.IsPathRooted(LFileName) then
    LFileName := TPath.Combine(FTemplatePath, LFileName);
  if not FIncludes.TryGetValue(LowerCase(LFileName), LTree) then
  begin
    if not FileExists(LFileName) then
      raise EKPDFReportError.CreateFmt(_('Report template "%s" not found.'), [LFileName]);
    LTree := TEFTreeFactory.LoadFromFile<TEFComponentConfig>(LFileName);
    FIncludes.Add(LowerCase(LFileName), LTree);
  end;
  LItems := LTree.FindNode('Items');
  if Assigned(LItems) then
    RenderItems(LItems);
end;

procedure TKPDFReportEngine.RenderImage(const ANode: TEFNode);
var
  LFileName: string;
  LWidth, LHeight, LLeft: Single;
begin
  LFileName := Expand(ANode.GetString('FileName', ANode.AsString));
  if LFileName = '' then
    Exit;
  if not TPath.IsPathRooted(LFileName) then
    LFileName := TPath.Combine(FTemplatePath, LFileName);
  // A missing image is not an error: an optional logo, for instance.
  if not FileExists(LFileName) then
    Exit;
  LWidth := ReadLength(ANode, 'Width', 0, BodyWidth);
  LHeight := ReadLength(ANode, 'Height', 0, 0);
  LLeft := ReadLength(ANode, 'Left', 0, BodyWidth);
  if not FMeasuring then
  begin
    // Measured first, to know the size and whether it fits the page.
    FMeasuring := True;
    try
      DrawImage(LFileName, 0, 0, LWidth, LHeight);
    finally
      FMeasuring := False;
    end;
    Reserve(LHeight);
  end;
  if SameText(Trim(ANode.GetString('Align')), 'Right') then
    LLeft := BodyWidth - LWidth
  else if SameText(Trim(ANode.GetString('Align')), 'Center') then
    LLeft := (BodyWidth - LWidth) / 2;
  DrawImage(LFileName, BodyLeft + LLeft, FY, LWidth, LHeight);
  FY := FY - LHeight;
end;

procedure TKPDFReportEngine.RenderLine(const ANode: TEFNode);
var
  LLeft, LWidth: Single;
begin
  LLeft := ReadLength(ANode, 'Left', 0, BodyWidth);
  LWidth := ReadLength(ANode, 'Width', BodyWidth - LLeft, BodyWidth);
  Reserve(1);
  DrawLine(BodyLeft + LLeft, FY, BodyLeft + LLeft + LWidth, FY,
    ReadColor(ANode, 'Color', $FF999999), ANode.GetFloat('Thickness', 0.5));
end;

procedure TKPDFReportEngine.RenderPageBreak(const ANode: TEFNode);
var
  LOrientation: string;
begin
  if FMeasuring or FInBand then
    Exit;
  LOrientation := Trim(ANode.GetString('Orientation'));
  if LOrientation <> '' then
    FLandscape := SameText(LOrientation, 'Landscape');
  NewPage;
end;

procedure TKPDFReportEngine.RenderItems(const AItems: TEFNode);
var
  LNode: TEFNode;
  LName: string;
  LBottom, LTop: Single;
  LSameLine: Boolean;
  LPage: TPdfPage;
  I: Integer;
begin
  for I := 0 to AItems.ChildCount - 1 do
  begin
    LNode := AItems.Children[I];
    LName := LNode.Name;
    if not IsTrue(LNode, 'Visible', True) then
      Continue;
    // SameLine: starts at the top of the item before (two texts side by
    // side); the flow then goes on from the lower of the two.
    LSameLine := LNode.GetBoolean('SameLine') and (FLastPage = FPage);
    LBottom := FY;
    if LSameLine then
      FY := FLastTop
    // At the top of a page the space before an item is of no use.
    else if FMeasuring or FInBand or (FY < BodyTop) then
      FY := FY - ReadLength(LNode, 'SpaceBefore', 0, 0);
    LTop := FY;
    LPage := FPage;

    if SameText(LName, 'Text') then
      RenderText(LNode)
    else if SameText(LName, 'Table') then
      RenderTable(LNode)
    else if SameText(LName, 'Repeat') then
      RenderRepeat(LNode)
    else if SameText(LName, 'Block') then
      RenderBlock(LNode)
    else if SameText(LName, 'Include') then
      RenderInclude(LNode)
    else if SameText(LName, 'Image') then
      RenderImage(LNode)
    else if SameText(LName, 'Line') then
      RenderLine(LNode)
    else if SameText(LName, 'Space') then
      FY := FY - ReadLength(LNode, 'Height',
        StrToFloatDef(Trim(LNode.AsString).Replace(',', '.'), 0, TFormatSettings.Invariant) * MM, 0)
    else if SameText(LName, 'PageBreak') then
      RenderPageBreak(LNode)
    else
      raise EKPDFReportError.CreateFmt(_('Unknown item "%s".'), [LName]);

    // An item that printed nothing takes no space at all.
    if (FY = LTop) and (LPage = FPage) and not SameText(LName, 'Line') then
    begin
      FY := LBottom;
      Continue;
    end;
    FY := FY - ReadLength(LNode, 'SpaceAfter', 0, 0);
    if LSameLine then
      FY := Min(FY, LBottom);
    if not MatchText(LName, ['Repeat', 'Block', 'Include']) then
    begin
      // The page of the item is the one it started on, if it did not change.
      if LPage = FPage then
        FLastTop := LTop
      else
        FLastTop := BodyTop;
      FLastPage := FPage;
    end;
  end;
end;

function TKPDFReportEngine.MeasureItems(const AItems: TEFNode): Single;
var
  LY, LLastTop: Single;
  LWasMeasuring: Boolean;
  LLastPage: TPdfPage;
begin
  LY := FY;
  LLastTop := FLastTop;
  LLastPage := FLastPage;
  LWasMeasuring := FMeasuring;
  FMeasuring := True;
  try
    RenderItems(AItems);
    Result := LY - FY;
  finally
    FMeasuring := LWasMeasuring;
    FY := LY;
    FLastTop := LLastTop;
    FLastPage := LLastPage;
  end;
end;

procedure TKPDFReportEngine.RenderBands;
var
  LHeader, LFooter: TEFNode;
  I: Integer;
begin
  LHeader := FTemplate.FindNode('PageHeader/Items');
  LFooter := FTemplate.FindNode('PageFooter/Items');
  FInBand := True;
  try
    FPageCount := FPages.Count;
    for I := 0 to FPages.Count - 1 do
    begin
      FPage := FPages[I];
      FPageNumber := I + 1;
      FLastPage := nil;
      if Assigned(LHeader) then
      begin
        FY := FPage.Height - FMarginTop;
        RenderItems(LHeader);
      end;
      FLastPage := nil;
      if Assigned(LFooter) then
      begin
        FY := FMarginBottom + FFooterHeight;
        RenderItems(LFooter);
      end;
      FPage.ApplyChanges;
    end;
  finally
    FInBand := False;
  end;
end;

procedure TKPDFReportEngine.DoGenerate(const AStream: TStream);
var
  LItems, LBand: TEFNode;
  LBytes: TBytes;
begin
  try
    FDocument := TPdfDocument.Create;
  except
    on E: Exception do
      raise EKPDFReportError.CreateFmt(_('Error loading %s: %s'), [PDFiumDllFileName, E.Message]);
  end;
  try
    if not FDocument.NewDocument then
      raise EKPDFReportError.Create(_('PDFium could not create the document.'));
    try
      FPages.Clear;
      FQueried.Clear;
      FScope.Clear;
      FScope.Add(FData);
      FPage := nil;
      FLastPage := nil;
      FMeasuring := False;
      FInBand := False;
      FPageNumber := 0;
      FPageCount := 0;
      FDefaultFont.Font := sfHelvetica;
      FDefaultFont.Size := 9;
      FDefaultFont.Color := TAlphaColors.Black;
      FDefaultFont := ReadFont(FTemplate, FDefaultFont, 'DefaultFont');
      SetupPage;

      // The height of the bands, measured once on the first orientation.
      FHeaderHeight := 0;
      FFooterHeight := 0;
      FInBand := True;
      try
        FY := 0;
        LBand := FTemplate.FindNode('PageHeader/Items');
        if Assigned(LBand) then
          FHeaderHeight := MeasureItems(LBand);
        LBand := FTemplate.FindNode('PageFooter/Items');
        if Assigned(LBand) then
          FFooterHeight := MeasureItems(LBand);
      finally
        FInBand := False;
      end;

      NewPage;
      LItems := FTemplate.FindNode('Items');
      if Assigned(LItems) then
        RenderItems(LItems);
      RenderBands;
      FDocument.SaveToBytes(LBytes);
      if Length(LBytes) > 0 then
        AStream.WriteBuffer(LBytes[0], Length(LBytes));
    finally
      CloseFonts;
    end;
  finally
    FPages.Clear;
    FPage := nil;
    FreeAndNil(FDocument);
  end;
end;

procedure TKPDFReportEngine.Generate(const ATemplate: TEFTree; const ATemplatePath: string;
  const AData: TKPDFReportData; const AStream: TStream);
{$IFDEF WIN64}
var
  LSavedMask: TArithmeticExceptionMask;
{$ENDIF}
begin
  Assert(Assigned(ATemplate), 'Assigned(ATemplate)');
  Assert(Assigned(AData), 'Assigned(AData)');
  FTemplate := ATemplate;
  FTemplatePath := ATemplatePath;
  FData := AData;
  PDFiumLock.Enter;
  try
    if PDFiumDllFileName = '' then
      PDFiumDllFileName := GetPDFiumDllFileName;
    if not FileExists(PDFiumDllFileName) then
      raise EKPDFReportError.CreateFmt(_('Error loading %s: %s'),
        [PDFiumDllFileName, SysErrorMessage(ERROR_FILE_NOT_FOUND)]);
    {$IFDEF WIN64}
    // PDFium needs the arithmetic exceptions masked, and the mask is per thread.
    LSavedMask := GetExceptionMask;
    SetExceptionMask(exAllArithmeticExceptions);
    try
    {$ENDIF}
      DoGenerate(AStream);
    {$IFDEF WIN64}
    finally
      SetExceptionMask(LSavedMask);
    end;
    {$ENDIF}
  finally
    PDFiumLock.Leave;
  end;
end;

procedure TKPDFReportEngine.Generate(const ATemplateFileName: string;
  const AData: TKPDFReportData; const AStream: TStream);
var
  LTemplate: TEFComponentConfig;
begin
  if not FileExists(ATemplateFileName) then
    raise EKPDFReportError.CreateFmt(_('Report template "%s" not found.'), [ATemplateFileName]);
  LTemplate := TEFTreeFactory.LoadFromFile<TEFComponentConfig>(ATemplateFileName);
  try
    Generate(LTemplate, ExtractFilePath(ATemplateFileName), AData, AStream);
  finally
    FreeAndNil(LTemplate);
  end;
end;

procedure TKPDFReportEngine.Generate(const ATemplateFileName: string;
  const AData: TKPDFReportData; const AFileName: string);
var
  LStream: TFileStream;
begin
  if not FileExists(ATemplateFileName) then
    raise EKPDFReportError.CreateFmt(_('Report template "%s" not found.'), [ATemplateFileName]);
  LStream := TFileStream.Create(AFileName, fmCreate);
  try
    Generate(ATemplateFileName, AData, LStream);
  finally
    FreeAndNil(LStream);
  end;
end;

end.
