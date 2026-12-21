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
///  PDF generation (MergePDFTool) with PDFium, end to end: the engine merges a
///  layout over a base PDF, and the result is read back with PDFium itself --
///  text, positions, fonts, colors, images, QR codes, metadata.
///
///  pdfium.dll and its binding (Kitto.PdfiumLib / Kitto.PdfiumCore) have to
///  match: the DLL comes from the PDFium repository (Redist\PDFium, an
///  svn:externals), the binding is a copy in KittoX. A new DLL that changed a
///  function the binding declares fails here, at build time, and not at a
///  customer's.
///
///  The record the layouts are bound to is an ActivityInput record of TasKitto,
///  built in memory: no database is opened. The post-build step of the test
///  project copies the pdfium.dll of the platform beside the executable.
/// </summary>
unit Kitto.PDFiumTests;

interface

{$IFDEF MSWINDOWS}
uses
  System.SysUtils,
  System.Classes,
  DUnitX.TestFramework,
  Kitto.Metadata.DataView,
  Kitto.Store;

type
  [TestFixture]
  TKPDFiumTests = class
  strict private
    FTempPath: string;
    FStore: TKViewTableStore;
    FRecord: TKViewTableRecord;
    FAuthenticator: TObject;
    FAccessController: TObject;
    FComInitialized: Boolean;
    function TasKittoHome: string;
    function BlankBasePDF: string;
    function AllElementsLayout: string;
    function Generate(const ALayoutFileName, ABaseFileName: string): string;
  public
    [Setup]
    procedure Setup;
    [TearDown]
    procedure TearDown;

    [Test]
    procedure TasKittoLayout_OverItsBasePDF;
    [Test]
    procedure Metadata_ExpandedFromTheRecord;
    [Test]
    procedure Text_FieldsMacrosAndAccents;
    [Test]
    procedure Text_Alignment;
    [Test]
    procedure Text_LeftTopPlacement;
    [Test]
    procedure Text_Colors;
    [Test]
    procedure Text_StandardFonts;
    [Test]
    procedure TextBox_WrapsInsideAndAligns;
    [Test]
    procedure QRCode_FourRotations;
    [Test]
    procedure Image_FromAppAndSystemResources;
    [Test]
    procedure ConcurrentGenerations;
    [Test]
    procedure MissingBasePDF_Raises;
    [Test]
    procedure MissingLayout_Raises;
  end;
{$ENDIF}

implementation

{$IFDEF MSWINDOWS}
uses
  Winapi.Windows,
  Winapi.ActiveX,
  System.Math,
  System.IOUtils,
  System.Generics.Collections,
  EF.Tree,
  Kitto.Config,
  Kitto.Metadata.Views,
  Kitto.Auth,
  Kitto.AccessControl,
  Kitto.PdfiumLib,
  Kitto.PdfiumCore,
  Kitto.PDFium,
  Kitto.TestUtils;

const
  DESCRIPTION = 'PDFium test 42';
  PAGE_WIDTH = 595;
  PAGE_HEIGHT = 842;
  // Position tolerance, in points: glyphs have side bearings.
  TOLERANCE = 2.5;

type
  /// <summary>A generated PDF opened for reading, with helpers over PDFium.</summary>
  TPDFReader = class
  strict private
    FDocument: TPdfDocument;
    FPage: TPdfPage;
    FText: string;
    FTextPage: FPDF_TEXTPAGE;
    FSavedMask: TArithmeticExceptionMask;
  public
    constructor Create(const AFileName: string);
    destructor Destroy; override;
    function PageCount: Integer;
    function Meta(const ATag: string): string;
    /// <summary>Text of the first page, one character per PDFium character
    /// index (Text[I + 1] is the character I).</summary>
    property Text: string read FText;
    /// <summary>Index of the first character of AText, or -1.</summary>
    function IndexOf(const AText: string; const AFrom: Integer = 0): Integer;
    function CharBox(const AIndex: Integer): TPdfRect;
    /// <summary>Bounds of the visible characters from AFirst to ALast.</summary>
    function TextBounds(const AFirst, ALast: Integer): TPdfRect;
    function ObjectCount(const AType: Integer): Integer;
    function ObjectText(const AObject: FPDF_PAGEOBJECT): string;
    function FindTextObject(const AText: string): FPDF_PAGEOBJECT;
    function FontNames: TArray<string>;
    function Objects(const AType: Integer): TArray<FPDF_PAGEOBJECT>;
  end;

  /// <summary>One generation on a thread of its own.</summary>
  TPDFWorker = class(TThread)
  strict private
    FLayout: string;
    FBase: string;
    FRecord: TKViewTableRecord;
  protected
    procedure Execute; override;
  public
    FileName: string;
    Error: string;
    constructor Create(const AFileName, ALayout, ABase: string; const ARecord: TKViewTableRecord);
  end;

procedure EnsurePDFiumPath;
begin
  // The engine loads the DLL beside the module; the reader of the tests
  // needs the same one, before the engine has run.
  if PDFiumDllFileName = '' then
    PDFiumDllFileName := ExtractFilePath(GetModuleName(HInstance)) + 'pdfium.dll';
end;

{ TPDFReader }

constructor TPDFReader.Create(const AFileName: string);
begin
  inherited Create;
  EnsurePDFiumPath;
  FSavedMask := GetExceptionMask;
  SetExceptionMask(exAllArithmeticExceptions);
  FDocument := TPdfDocument.Create;
  FDocument.LoadFromFile(AFileName);
  FPage := FDocument.Pages[0];
  FText := FPage.ReadText(0, FPage.GetCharCount);
  FTextPage := FPDFText_LoadPage(FPage.Handle);
end;

destructor TPDFReader.Destroy;
begin
  if FTextPage <> nil then
    FPDFText_ClosePage(FTextPage);
  FreeAndNil(FDocument);
  SetExceptionMask(FSavedMask);
  inherited;
end;

function TPDFReader.PageCount: Integer;
begin
  Result := FDocument.PageCount;
end;

function TPDFReader.Meta(const ATag: string): string;
begin
  Result := FDocument.GetMetaText(ATag);
end;

function TPDFReader.IndexOf(const AText: string; const AFrom: Integer): Integer;
begin
  Result := Pos(AText, FText, AFrom + 1) - 1;
end;

function TPDFReader.CharBox(const AIndex: Integer): TPdfRect;
begin
  Result := FPage.GetCharBox(AIndex);
end;

function TPDFReader.TextBounds(const AFirst, ALast: Integer): TPdfRect;
var
  I: Integer;
  LBox: TPdfRect;
  LAny: Boolean;
begin
  Result := TPdfRect.Empty;
  LAny := False;
  for I := AFirst to ALast do
  begin
    if CharInSet(FText[I + 1], [#0..' ']) then
      Continue;
    LBox := FPage.GetCharBox(I);
    if (LBox.Right - LBox.Left <= 0) then
      Continue;
    if not LAny then
    begin
      Result := LBox;
      LAny := True;
    end
    else
    begin
      Result.Left := Min(Result.Left, LBox.Left);
      Result.Right := Max(Result.Right, LBox.Right);
      Result.Top := Max(Result.Top, LBox.Top);
      Result.Bottom := Min(Result.Bottom, LBox.Bottom);
    end;
  end;
end;

function TPDFReader.Objects(const AType: Integer): TArray<FPDF_PAGEOBJECT>;
var
  I: Integer;
  LObject: FPDF_PAGEOBJECT;
  LList: TList<FPDF_PAGEOBJECT>;
begin
  LList := TList<FPDF_PAGEOBJECT>.Create;
  try
    for I := 0 to FPDFPage_CountObjects(FPage.Handle) - 1 do
    begin
      LObject := FPDFPage_GetObject(FPage.Handle, I);
      if FPDFPageObj_GetType(LObject) = AType then
        LList.Add(LObject);
    end;
    Result := LList.ToArray;
  finally
    LList.Free;
  end;
end;

function TPDFReader.ObjectCount(const AType: Integer): Integer;
begin
  Result := Length(Objects(AType));
end;

function TPDFReader.ObjectText(const AObject: FPDF_PAGEOBJECT): string;
var
  LLength: Cardinal;
begin
  LLength := FPDFTextObj_GetText(AObject, FTextPage, nil, 0);
  if LLength <= 2 then
    Exit('');
  SetLength(Result, LLength div SizeOf(WideChar));
  FPDFTextObj_GetText(AObject, FTextPage, PWideChar(Result), LLength);
  Result := PWideChar(Result);
end;

function TPDFReader.FindTextObject(const AText: string): FPDF_PAGEOBJECT;
var
  LObject: FPDF_PAGEOBJECT;
begin
  for LObject in Objects(FPDF_PAGEOBJ_TEXT) do
    // PDFium can add a space at the end, where another object follows on the line.
    if TrimRight(ObjectText(LObject)) = AText then
      Exit(LObject);
  Result := nil;
end;

function TPDFReader.FontNames: TArray<string>;
var
  LObject: FPDF_PAGEOBJECT;
  LFont: FPDF_FONT;
  LBuffer: AnsiString;
  LLength: NativeUInt;
  LList: TList<string>;
  LName: string;
begin
  LList := TList<string>.Create;
  try
    for LObject in Objects(FPDF_PAGEOBJ_TEXT) do
    begin
      LFont := FPDFTextObj_GetFont(LObject);
      if LFont = nil then
        Continue;
      LLength := FPDFFont_GetBaseFontName(LFont, nil, 0);
      if LLength <= 1 then
        Continue;
      SetLength(LBuffer, LLength);
      FPDFFont_GetBaseFontName(LFont, PAnsiChar(LBuffer), LLength);
      LName := string(PAnsiChar(LBuffer));
      if not LList.Contains(LName) then
        LList.Add(LName);
    end;
    Result := LList.ToArray;
  finally
    LList.Free;
  end;
end;

{ TPDFWorker }

constructor TPDFWorker.Create(const AFileName, ALayout, ABase: string;
  const ARecord: TKViewTableRecord);
begin
  inherited Create(True);
  FreeOnTerminate := False;
  FileName := AFileName;
  FLayout := ALayout;
  FBase := ABase;
  FRecord := ARecord;
end;

procedure TPDFWorker.Execute;
var
  LEngine: TKMergePDFEngine;
begin
  // Images are decoded with WIC, which is COM.
  CoInitializeEx(nil, COINIT_APARTMENTTHREADED);
  try
    try
      LEngine := TKMergePDFEngine.Create(nil);
      try
        LEngine.MergePDF(FileName, FLayout, FBase, FRecord);
      finally
        LEngine.Free;
      end;
    except
      on E: Exception do
        Error := E.ClassName + ': ' + E.Message;
    end;
  finally
    CoUninitialize;
  end;
end;

{ TKPDFiumTests }

function TKPDFiumTests.TasKittoHome: string;
begin
  // Test\Data\..\..\Examples\TasKitto\Home
  Result := IncludeTrailingPathDelimiter(TPath.GetFullPath(TPath.Combine(TKTestUtils.DataPath,
    '..' + PathDelim + '..' + PathDelim + 'Examples' + PathDelim + 'TasKitto' + PathDelim + 'Home')));
end;

procedure TKPDFiumTests.Setup;
var
  LView: TKView;
  LTable: TKViewTable;
begin
  FComInitialized := Succeeded(CoInitializeEx(nil, COINIT_APARTMENTTHREADED));
  FTempPath := TKTestUtils.CreateTempPath;
  EnsurePDFiumPath;

  Assert.IsTrue(TFile.Exists(TasKittoHome + 'Metadata' + PathDelim + 'Config.yaml'),
    'TasKitto configuration not found: ' + TasKittoHome);
  TKConfig.AppHomePath := TasKittoHome;
  TKConfig.DestroyInstance;
  // A store needs an authenticator and an access controller (every field asks
  // IsAccessGranted): the null pair grants everything and needs no session.
  FAuthenticator := TKNullAuthenticator.Create;
  TKAuthenticator.Current := TKNullAuthenticator(FAuthenticator);
  FAccessController := TKNullAccessController.Create;
  TKAccessController.Current := TKNullAccessController(FAccessController);

  LView := TKConfig.Instance.Views.FindView('ActivityInput');
  Assert.IsTrue(Assigned(LView) and (LView is TKDataView), 'TasKitto view ActivityInput not found');
  LTable := TKDataView(LView).MainTable;
  FStore := LTable.CreateStore;
  FRecord := FStore.Records.AppendAndInitialize;
  FRecord.FieldByName('ACTIVITY_ID').AsString := '0123456789ABCDEF0123456789ABCDEF';
  FRecord.FieldByName('DESCRIPTION').AsString := DESCRIPTION;
end;

procedure TKPDFiumTests.TearDown;
begin
  FRecord := nil;
  FreeAndNil(FStore);
  TKAuthenticator.Current := nil;
  TKAccessController.Current := nil;
  FreeAndNil(FAuthenticator);
  FreeAndNil(FAccessController);
  TKConfig.DestroyInstance;
  TKTestUtils.RemoveTempPath(FTempPath);
  if FComInitialized then
    CoUninitialize;
end;

function TKPDFiumTests.BlankBasePDF: string;
var
  LDocument: TPdfDocument;
  LSavedMask: TArithmeticExceptionMask;
begin
  Result := TPath.Combine(FTempPath, 'Blank.pdf');
  if TFile.Exists(Result) then
    Exit;
  LSavedMask := GetExceptionMask;
  SetExceptionMask(exAllArithmeticExceptions);
  try
    LDocument := TPdfDocument.Create;
    try
      LDocument.NewDocument;
      LDocument.NewPage(PAGE_WIDTH, PAGE_HEIGHT);
      LDocument.SaveToFile(Result);
    finally
      LDocument.Free;
    end;
  finally
    SetExceptionMask(LSavedMask);
  end;
end;

function TKPDFiumTests.AllElementsLayout: string;
begin
  Result := TKTestUtils.DataFile('PDFium' + PathDelim + 'AllElements.yaml');
end;

function TKPDFiumTests.Generate(const ALayoutFileName, ABaseFileName: string): string;
var
  LEngine: TKMergePDFEngine;
begin
  Result := TPath.Combine(FTempPath, TPath.GetGUIDFileName + '.pdf');
  LEngine := TKMergePDFEngine.Create(nil);
  try
    LEngine.MergePDF(Result, ALayoutFileName, ABaseFileName, FRecord);
  finally
    LEngine.Free;
  end;
  Assert.IsTrue(TFile.Exists(Result), 'no PDF generated');
end;

procedure TKPDFiumTests.TasKittoLayout_OverItsBasePDF;
var
  LBase, LFileName: string;
  LBaseReader, LReader: TPDFReader;
begin
  // The layout MergePDFTool uses in TasKitto (ActivityInput, "Activity report
  // PDF"), over its own base PDF: what a customer actually gets.
  LBase := TasKittoHome + 'ReportTemplates' + PathDelim + 'ActivityReport.pdf';
  LFileName := Generate(TasKittoHome + 'ReportTemplates' + PathDelim + 'ActivityPDFMerge.yaml', LBase);
  LBaseReader := TPDFReader.Create(LBase);
  try
    LReader := TPDFReader.Create(LFileName);
    try
      Assert.AreEqual(LBaseReader.PageCount, LReader.PageCount, 'pages of the base PDF');
      Assert.IsTrue(LReader.IndexOf('Activity: ' + DESCRIPTION) >= 0, 'activity text');
      Assert.IsTrue(LReader.IndexOf('Lorem ipsum') >= 0, 'text box');
      Assert.AreEqual(LBaseReader.ObjectCount(FPDF_PAGEOBJ_IMAGE) + 2,
        LReader.ObjectCount(FPDF_PAGEOBJ_IMAGE), 'the two logos');
      Assert.IsTrue(LReader.ObjectCount(FPDF_PAGEOBJ_PATH) > LBaseReader.ObjectCount(FPDF_PAGEOBJ_PATH) + 20,
        'QR code modules');
      Assert.AreEqual('Activity Form', LReader.Meta('Title'));
      Assert.AreEqual(DESCRIPTION, LReader.Meta('Subject'));
      Assert.AreEqual('Taskitto', LReader.Meta('Creator'));
    finally
      LReader.Free;
    end;
  finally
    LBaseReader.Free;
  end;
end;

procedure TKPDFiumTests.Metadata_ExpandedFromTheRecord;
var
  LReader: TPDFReader;
begin
  LReader := TPDFReader.Create(Generate(AllElementsLayout, BlankBasePDF));
  try
    Assert.AreEqual('PDFium test ' + DESCRIPTION, LReader.Meta('Title'));
    Assert.AreEqual('KittoX tests', LReader.Meta('Author'));
    Assert.AreEqual(DESCRIPTION, LReader.Meta('Subject'));
    Assert.AreEqual('Kitto.PDFiumTests', LReader.Meta('Creator'));
    Assert.AreEqual('PDFium, MergePDFTool, ' + DESCRIPTION, LReader.Meta('Keywords'));
    Assert.StartsWith('D:', LReader.Meta('CreationDate'), 'creation date');
  finally
    LReader.Free;
  end;
end;

procedure TKPDFiumTests.Text_FieldsMacrosAndAccents;
var
  LReader: TPDFReader;
begin
  LReader := TPDFReader.Create(Generate(AllElementsLayout, BlankBasePDF));
  try
    Assert.IsTrue(LReader.IndexOf('FIELD=' + DESCRIPTION) >= 0, 'record field');
    // The accented letters and the euro sign, written with their codes: this
    // source file has no BOM.
    Assert.IsTrue(LReader.IndexOf('ACCENTS '#$00E0#$00E8#$00E9#$00EC#$00F2#$00F9' '#$20AC) >= 0,
      'accented letters and euro sign, read back: ' + LReader.Text);
  finally
    LReader.Free;
  end;
end;

procedure TKPDFiumTests.Text_Alignment;
var
  LReader: TPDFReader;
  I: Integer;
  LBounds: TPdfRect;
begin
  LReader := TPDFReader.Create(Generate(AllElementsLayout, BlankBasePDF));
  try
    // Left: starts at XPos.
    I := LReader.IndexOf('LEFTALIGNED');
    Assert.IsTrue(I >= 0, 'LEFTALIGNED');
    LBounds := LReader.TextBounds(I, I + Length('LEFTALIGNED') - 1);
    Assert.AreEqual(100.0, LBounds.Left, TOLERANCE, 'left aligned: left edge');
    Assert.AreEqual(780.0, LBounds.Bottom, TOLERANCE, 'left aligned: baseline');
    // Center: centered on XPos.
    I := LReader.IndexOf('CENTERALIGNED');
    Assert.IsTrue(I >= 0, 'CENTERALIGNED');
    LBounds := LReader.TextBounds(I, I + Length('CENTERALIGNED') - 1);
    Assert.AreEqual(300.0, (LBounds.Left + LBounds.Right) / 2, TOLERANCE, 'centered: middle');
    // Right: ends at XPos.
    I := LReader.IndexOf('RIGHTALIGNED');
    Assert.IsTrue(I >= 0, 'RIGHTALIGNED');
    LBounds := LReader.TextBounds(I, I + Length('RIGHTALIGNED') - 1);
    Assert.AreEqual(500.0, LBounds.Right, TOLERANCE, 'right aligned: right edge');
  finally
    LReader.Free;
  end;
end;

procedure TKPDFiumTests.Text_LeftTopPlacement;
var
  LReader: TPDFReader;
  I: Integer;
  LBounds: TPdfRect;
begin
  LReader := TPDFReader.Create(Generate(AllElementsLayout, BlankBasePDF));
  try
    // Left/Top: Top is measured from the top of the page, to the baseline.
    I := LReader.IndexOf('TOPLEFTPLACED');
    Assert.IsTrue(I >= 0, 'TOPLEFTPLACED');
    LBounds := LReader.TextBounds(I, I + Length('TOPLEFTPLACED') - 1);
    Assert.AreEqual(40.0, LBounds.Left, TOLERANCE, 'left edge');
    Assert.AreEqual(Double(PAGE_HEIGHT - 130), LBounds.Bottom, TOLERANCE, 'baseline');
  finally
    LReader.Free;
  end;
end;

procedure TKPDFiumTests.Text_Colors;
var
  LReader: TPDFReader;

  procedure CheckColor(const AText: string; const AR, AG, AB: Cardinal);
  var
    LObject: FPDF_PAGEOBJECT;
    R, G, B, A: Cardinal;
    LTexts: string;
  begin
    LObject := LReader.FindTextObject(AText);
    if LObject = nil then
    begin
      LTexts := '';
      for LObject in LReader.Objects(FPDF_PAGEOBJ_TEXT) do
        LTexts := LTexts + '[' + LReader.ObjectText(LObject) + ']';
      Assert.Fail(AText + ': text object not found among ' + LTexts);
    end;
    Assert.IsTrue(FPDFPageObj_GetFillColor(LObject, R, G, B, A) <> 0, AText + ': fill color');
    Assert.AreEqual(Format('%d,%d,%d', [AR, AG, AB]), Format('%d,%d,%d', [R, G, B]), AText);
  end;

begin
  LReader := TPDFReader.Create(Generate(AllElementsLayout, BlankBasePDF));
  try
    // Green is the web Green, #008000, not #00FF00.
    CheckColor('COLORGREEN', 0, 128, 0);
    CheckColor('COLORHEX', 255, 128, 0);
    CheckColor('LEFTALIGNED', 0, 0, 0);
  finally
    LReader.Free;
  end;
end;

procedure TKPDFiumTests.Text_StandardFonts;
const
  FONTS: array[0..13] of string = (
    'Courier', 'Courier-Bold', 'Courier-BoldOblique', 'Courier-Oblique',
    'Helvetica', 'Helvetica-Bold', 'Helvetica-BoldOblique', 'Helvetica-Oblique',
    'Times-Roman', 'Times-Bold', 'Times-Italic', 'Times-BoldItalic',
    'Symbol', 'ZapfDingbats');
var
  LReader: TPDFReader;
  LNames: TArray<string>;
  LFont, LName: string;
  LFound: Boolean;
begin
  LReader := TPDFReader.Create(Generate(AllElementsLayout, BlankBasePDF));
  try
    LNames := LReader.FontNames;
    for LFont in FONTS do
    begin
      LFound := False;
      for LName in LNames do
        if SameText(LName, LFont) then
          LFound := True;
      Assert.IsTrue(LFound, Format('font %s not in the PDF (%s)', [LFont, string.Join(', ', LNames)]));
    end;
  finally
    LReader.Free;
  end;
end;

procedure TKPDFiumTests.TextBox_WrapsInsideAndAligns;
var
  LReader: TPDFReader;

  function BoxBounds(const AMarker, ALastWord: string; out ALines: Integer): TPdfRect;
  var
    LFirst, LLast, I: Integer;
  begin
    LFirst := LReader.IndexOf(AMarker);
    Assert.IsTrue(LFirst >= 0, AMarker);
    LLast := LReader.IndexOf(ALastWord, LFirst);
    Assert.IsTrue(LLast >= 0, AMarker + ': last word ' + ALastWord);
    LLast := LLast + Length(ALastWord) - 1;
    ALines := 1;
    for I := LFirst to LLast do
      if LReader.Text[I + 1] = #10 then
        Inc(ALines);
    Result := LReader.TextBounds(LFirst, LLast);
  end;

  procedure CheckInside(const AName: string; const ABounds: TPdfRect;
    const ALeft, ATop, AWidth, AHeight: Double);
  var
    LTop: Double;
  begin
    LTop := PAGE_HEIGHT - ATop;
    Assert.IsTrue(ABounds.Left >= ALeft - TOLERANCE, AName + ': past the left edge');
    Assert.IsTrue(ABounds.Right <= ALeft + AWidth + TOLERANCE, AName + ': past the right edge');
    Assert.IsTrue(ABounds.Top <= LTop + TOLERANCE, AName + ': above the top edge');
    Assert.IsTrue(ABounds.Bottom >= LTop - AHeight - TOLERANCE, AName + ': below the bottom edge');
  end;

var
  LBounds: TPdfRect;
  LLines: Integer;
begin
  LReader := TPDFReader.Create(Generate(AllElementsLayout, BlankBasePDF));
  try
    // Left, top.
    LBounds := BoxBounds('BOXONE', 'natoque.', LLines);
    CheckInside('BOXONE', LBounds, 40, 300, 240, 90);
    Assert.IsTrue(LLines > 1, 'BOXONE: wrapped');
    Assert.AreEqual(40.0, LBounds.Left, TOLERANCE, 'BOXONE: left aligned');
    Assert.IsTrue(LBounds.Top > PAGE_HEIGHT - 300 - 14, 'BOXONE: top aligned');
    // Center, center.
    LBounds := BoxBounds('BOXTWO', 'natoque.', LLines);
    CheckInside('BOXTWO', LBounds, 310, 300, 240, 90);
    Assert.AreEqual(430.0, (LBounds.Left + LBounds.Right) / 2, TOLERANCE, 'BOXTWO: centered');
    Assert.AreEqual(PAGE_HEIGHT - 300 - 45.0, (LBounds.Top + LBounds.Bottom) / 2, 6, 'BOXTWO: vertically centered');
    // Right, bottom.
    LBounds := BoxBounds('BOXTHREE', 'natoque.', LLines);
    CheckInside('BOXTHREE', LBounds, 40, 410, 240, 90);
    Assert.AreEqual(280.0, LBounds.Right, TOLERANCE, 'BOXTHREE: right aligned');
    Assert.IsTrue(LBounds.Bottom < PAGE_HEIGHT - 410 - 90 + 10, 'BOXTHREE: bottom aligned');
    // Justified, top, two paragraphs: the full lines span the whole width.
    LBounds := BoxBounds('BOXFOUR', 'short.', LLines);
    CheckInside('BOXFOUR', LBounds, 310, 410, 240, 90);
    Assert.IsTrue(LLines >= 3, 'BOXFOUR: wrapped, two paragraphs');
    Assert.AreEqual(310.0, LBounds.Left, TOLERANCE, 'BOXFOUR: justified, left edge');
    Assert.AreEqual(550.0, LBounds.Right, TOLERANCE, 'BOXFOUR: justified, right edge');
  finally
    LReader.Free;
  end;
end;

procedure TKPDFiumTests.QRCode_FourRotations;
type
  TCorner = (cTopLeft, cTopRight, cBottomLeft, cBottomRight);
var
  LReader: TPDFReader;

  // The black modules inside the square (ALeft, ATop) of side ASize, as a
  // grid: the three finder patterns say how the symbol is turned.
  function FinderCorners(const ALeft, ATop, ASize: Double): TArray<TCorner>;
  var
    LObject: FPDF_PAGEOBJECT;
    L, B, R, T: Single;
    CR, CG, CB, CA: Cardinal;
    LRects: TList<TPdfRect>;
    LRect: TPdfRect;
    LModule: Double;
    LCount, LRow, LCol: Integer;
    LBlack: array of array of Boolean;
    LTopY: Double;
    LCorner: TCorner;

    function IsFinderAt(const ARow, ACol: Integer): Boolean;
    var
      X, Y: Integer;
      LExpected: Boolean;
    begin
      for Y := 0 to 6 do
        for X := 0 to 6 do
        begin
          LExpected := (X = 0) or (X = 6) or (Y = 0) or (Y = 6) or
            ((X in [2..4]) and (Y in [2..4]));
          if LBlack[ARow + Y][ACol + X] <> LExpected then
            Exit(False);
        end;
      Result := True;
    end;

  begin
    LTopY := PAGE_HEIGHT - ATop;
    LRects := TList<TPdfRect>.Create;
    try
      for LObject in LReader.Objects(FPDF_PAGEOBJ_PATH) do
      begin
        if FPDFPageObj_GetBounds(LObject, L, B, R, T) = 0 then
          Continue;
        if (L < ALeft - 0.5) or (R > ALeft + ASize + 0.5) or (B < LTopY - ASize - 0.5) or (T > LTopY + 0.5) then
          Continue;
        if (FPDFPageObj_GetFillColor(LObject, CR, CG, CB, CA) = 0) or (CR + CG + CB <> 0) then
          Continue;
        LRects.Add(TPdfRect.New(L, T, R, B));
      end;
      Assert.IsTrue(LRects.Count > 20, Format('QR at %g,%g: %d black modules', [ALeft, ATop, LRects.Count]));
      LModule := ASize;
      for LRect in LRects do
        LModule := Min(LModule, LRect.Right - LRect.Left);
      LCount := Round(ASize / LModule);
      SetLength(LBlack, LCount, LCount);
      // The engine draws one rectangle per black module.
      for LRect in LRects do
      begin
        LCol := Round((LRect.Left - ALeft) / LModule);
        LRow := Round((LTopY - LRect.Top) / LModule);
        if (LRow >= 0) and (LRow < LCount) and (LCol >= 0) and (LCol < LCount) then
          LBlack[LRow][LCol] := True;
      end;
      Result := [];
      for LCorner := Low(TCorner) to High(TCorner) do
        case LCorner of
          cTopLeft: if IsFinderAt(0, 0) then Result := Result + [LCorner];
          cTopRight: if IsFinderAt(0, LCount - 7) then Result := Result + [LCorner];
          cBottomLeft: if IsFinderAt(LCount - 7, 0) then Result := Result + [LCorner];
          cBottomRight: if IsFinderAt(LCount - 7, LCount - 7) then Result := Result + [LCorner];
        end;
    finally
      LRects.Free;
    end;
  end;

  procedure CheckMissingCorner(const AName: string; const ALeft, ATop: Double; const AMissing: TCorner);
  var
    LCorners: TArray<TCorner>;
    LCorner: TCorner;
  begin
    LCorners := FinderCorners(ALeft, ATop, 100);
    Assert.AreEqual<Integer>(3, Length(LCorners), AName + ': finder patterns');
    for LCorner in LCorners do
      Assert.IsTrue(LCorner <> AMissing, AName + ': symbol turned the wrong way');
  end;

begin
  LReader := TPDFReader.Create(Generate(AllElementsLayout, BlankBasePDF));
  try
    // Unturned the finder patterns are top left, top right and bottom left;
    // each quadrant counterclockwise moves the free corner.
    CheckMissingCorner('rotation 0', 40, 560, cBottomRight);
    CheckMissingCorner('rotation 90', 170, 560, cTopRight);
    CheckMissingCorner('rotation 180', 300, 560, cTopLeft);
    CheckMissingCorner('rotation 270', 430, 560, cBottomLeft);
  finally
    LReader.Free;
  end;
end;

procedure TKPDFiumTests.Image_FromAppAndSystemResources;
var
  LReader: TPDFReader;
  LImages: TArray<FPDF_PAGEOBJECT>;
  L, B, R, T: Single;
begin
  LReader := TPDFReader.Create(Generate(AllElementsLayout, BlankBasePDF));
  try
    // One logo from the Resources of TasKitto, one from those of the framework:
    // a file that is not found is skipped in silence, so both must be there.
    LImages := LReader.Objects(FPDF_PAGEOBJ_IMAGE);
    Assert.AreEqual<Integer>(2, Length(LImages), 'images');
    Assert.IsTrue(FPDFPageObj_GetBounds(LImages[0], L, B, R, T) <> 0, 'bounds');
    Assert.AreEqual(300.0, Double(L), TOLERANCE, 'image left');
    Assert.AreEqual(Double(PAGE_HEIGHT - 40), Double(T), TOLERANCE, 'image top');
    Assert.AreEqual(220.0, Double(R - L), TOLERANCE, 'image width');
    Assert.AreEqual(47.0, Double(T - B), TOLERANCE, 'image height');
  finally
    LReader.Free;
  end;
end;

procedure TKPDFiumTests.ConcurrentGenerations;
const
  THREADS = 4;
var
  LThreads: array[0..THREADS - 1] of TPDFWorker;
  I: Integer;
  LReader: TPDFReader;
begin
  // PDFium is not thread-safe: the engine runs one generation at a time.
  // Several requests asking for a PDF together must all get a whole one.
  for I := 0 to THREADS - 1 do
    LThreads[I] := TPDFWorker.Create(TPath.Combine(FTempPath, Format('Concurrent%d.pdf', [I])),
      AllElementsLayout, BlankBasePDF, FRecord);
  try
    for I := 0 to THREADS - 1 do
      LThreads[I].Start;
    for I := 0 to THREADS - 1 do
      LThreads[I].WaitFor;
    for I := 0 to THREADS - 1 do
    begin
      Assert.AreEqual('', LThreads[I].Error, Format('thread %d', [I]));
      LReader := TPDFReader.Create(LThreads[I].FileName);
      try
        Assert.IsTrue(LReader.IndexOf('FIELD=' + DESCRIPTION) >= 0, Format('thread %d: text', [I]));
      finally
        LReader.Free;
      end;
    end;
  finally
    for I := 0 to THREADS - 1 do
      LThreads[I].Free;
  end;
end;

procedure TKPDFiumTests.MissingBasePDF_Raises;
var
  LLayout, LBase: string;
begin
  LLayout := AllElementsLayout;
  LBase := TPath.Combine(FTempPath, 'NoSuchBase.pdf');
  Assert.WillRaise(
    procedure
    begin
      Generate(LLayout, LBase);
    end, EMergePDFError, 'a missing base PDF went through');
end;

procedure TKPDFiumTests.MissingLayout_Raises;
var
  LLayout, LBase: string;
begin
  LLayout := TPath.Combine(FTempPath, 'NoSuchLayout.yaml');
  LBase := BlankBasePDF;
  Assert.WillRaiseAny(
    procedure
    begin
      Generate(LLayout, LBase);
    end, 'a missing layout went through');
end;

initialization
  TDUnitX.RegisterTestFixture(TKPDFiumTests);
{$ENDIF}

end.
