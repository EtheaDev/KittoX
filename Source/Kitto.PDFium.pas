{-------------------------------------------------------------------------------
   Copyright 2019-2026 Ethea S.r.l.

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
///  PDF merge engine based on PDFium (pdfium.dll, loaded from the folder of
///  the module, which is the Home).
/// </summary>
unit Kitto.PDFium;

{$I Kitto.Defines.inc}

interface

uses
  System.SysUtils,
  System.Classes,
  System.UITypes,
  System.SyncObjs,
  Kitto.PdfiumLib,
  Kitto.PdfiumCore,
  Kitto.Metadata.DataView,
  EF.Tree;

type
  EMergePDFError = class(Exception) end;

  //Layout structure
  TMergePDFLayout = class helper for TEFPersistentTree
  strict private
    function GetAuthor: string;
    function GetCreationDate: TDateTime;
    function GetCreator: string;
    function GetSubject: string;
    function GetTitle: string;
    function GetItems: TEFNode;
    function GetNodeValue(const ANodeName: string): string;
  private
    function GetKeywords: string;
  public
    /// <summary>The Items node listing the layout elements (text/image/QR) to draw on the PDF.</summary>
    property Items: TEFNode read GetItems;
    /// <summary>PDF document Author metadata declared in the layout.</summary>
    property Author: string read GetAuthor;
    /// <summary>PDF document Title metadata declared in the layout.</summary>
    property Title: string read GetTitle;
    /// <summary>PDF document Subject metadata declared in the layout.</summary>
    property Subject: string read GetSubject;
    /// <summary>PDF document Creator metadata declared in the layout.</summary>
    property Creator: string read GetCreator;
    /// <summary>PDF document Keywords metadata declared in the layout.</summary>
    property Keywords: string read GetKeywords;
    /// <summary>PDF document CreationDate metadata declared in the layout.</summary>
    property CreationDate: TDateTime read GetCreationDate;
  end;

  //PDF standard fonts
  TPDFStandardFont = (
    sfCourier,                 //0
    sfCourierBold,             //1
    sfCourierBoldOblique,      //2
    sfCourierOblique,          //3
    sfHelvetica,               //4
    sfHelveticaBold,           //5
    sfHelveticaBoldOblique,    //6
    sfHelveticaOblique,        //7
    sfTimesRoman,              //8
    sfTimesBold,               //9
    sfTimesItalic,             //10
    sfTimesBoldItalic,         //11
    sfSymbol,                  //12
    sfZapfDingbats);           //13

  TPDFTextAlign = (
    taLeft,                    //0
    taCenter,                  //1
    taRight,                   //2
    taJustified,               //3
    taForcejustified,          //4
    taLastlinejustified);      //5

  TPDFVertAlign = (
    vaCenter,                  //0
    vaTop,                     //1
    vaBottom,                  //2
    vaCenterNoWrap,            //3
    vaTopNoWrap,               //4
    vaBottomNoWrap);           //5

  /// <summary>
  ///  Generates a PDF for a view-table record by merging a YAML layout
  ///  (text, images, QR codes and metadata) over a base PDF, using PDFium.
  /// </summary>
  TKMergePDFEngine = class(TComponent)
  strict private
    FRecord: TKViewTableRecord;
    FDocument: TPdfDocument;
    FPage: TPdfPage;
    FFonts: array[TPDFStandardFont] of FPDF_FONT;
    FDefaultFontColor: TAlphaColor;
    FDefaultFontSize: Double;
    FDefaultFontNumber: Integer;
    FFontNumber: Integer;
    FFontSize: Double;
    FFontColor: TAlphaColor;
    function LoadLayout(const ALayoutFileName: string): TEFPersistentTree;
    function GetFont: FPDF_FONT;
    function CreateTextObject(const AText: string): FPDF_PAGEOBJECT;
    function GetTextWidth(const AText: string): Single;
    procedure InsertTextObject(const AText: string; const AX, AY: Single);
    procedure InsertRect(const AX, AY, AWidth, AHeight: Single; const AColor: TAlphaColor);
    procedure CloseFonts;
    procedure DoMergePDF(const AFileName, ALayoutFileName, ABaseFileName: string);

    procedure AddImage(const AImageFileName: string; ALeft, ATop, AWidth, AHeight: Integer);
    procedure SetupFont(const AFontSize: Double; const AFontColor: TAlphaColor;
      const AFontNumber: integer);
    procedure AddText(const AText: string; const AFontSize: Double; const AFontColor: TAlphaColor;
      const AFontNumber, AXPos, AYPos, AAlign: Integer);
    procedure DrawQRCode(const AText: string; AXPos, AYPos: Integer; ASize: Double; ARotation: Integer);
    procedure AddTextBox(const AText: string; const AFontSize: Double; const AFontColor: TAlphaColor;
      const AFontNumber, ALeft, ATop, AWidth, AHeight: Integer; const AAlign, AVertAlign: Integer);
    procedure GetFontAttributes(AParentNode: TEFTree; const NodeName: string;
      out AFontNumber: Integer; out AFontSize: double; out AColor: TAlphaColor);
    function ExpandExpression(const AExpression: string): string;
    procedure SaveWithInformation(const AFileName, ATitle, AAuthor, ASubject, ACreator,
      AKeyWords: string; ACreationDate: TDateTime);
  public
    /// <summary>
    ///  Produces the output PDF AFileName by applying the layout ALayoutFileName
    ///  (its elements bound to ARecord) over the base PDF ABaseFileName.
    /// </summary>
    procedure MergePDF(const AFileName: string;
      const ALayoutFileName: string;
      const ABaseFileName: string;
      const ARecord: TKViewTableRecord);
  end;

/// <summary>The process-wide lock of PDFium, which is not thread-safe: every
/// engine that calls it (merge, report) generates under this lock.</summary>
function PDFiumLock: TCriticalSection;

/// <summary>Full path of pdfium.dll: in the folder of the module (exe, ISAPI
/// or Apache DLL), which is also the Home.</summary>
function GetPDFiumDllFileName: string;

implementation

uses
  Winapi.Windows,
  Winapi.ActiveX,
  Winapi.Wincodec,
  System.Win.ComObj,
  System.Math,
  System.StrUtils,
  System.TypInfo,
  System.UIConsts,
  System.DateUtils,
  System.TimeSpan,
  System.RegularExpressions,
  EF.Classes,
  EF.StrUtils,
  EF.Localization,
  EF.Macros,
  Kitto.DelphiZXIngQRCode,
  Kitto.Config,
  Kitto.Web.Session;

const
  STANDARD_FONT_NAMES: array[TPDFStandardFont] of AnsiString = (
    'Courier', 'Courier-Bold', 'Courier-BoldOblique', 'Courier-Oblique',
    'Helvetica', 'Helvetica-Bold', 'Helvetica-BoldOblique', 'Helvetica-Oblique',
    'Times-Roman', 'Times-Bold', 'Times-Italic', 'Times-BoldItalic',
    'Symbol', 'ZapfDingbats');

  // FontBBox (yMin, yMax) of the 14 standard fonts, from their Adobe AFM files,
  // in thousandths of the font size: text boxes use them for the line height
  // and for the first baseline.
  STANDARD_FONT_BBOX_Y: array[TPDFStandardFont, 0..1] of Integer = (
    (-250, 805), (-250, 801), (-250, 801), (-250, 805),
    (-225, 931), (-228, 962), (-228, 962), (-225, 931),
    (-218, 898), (-218, 935), (-217, 883), (-218, 921),
    (-293, 1010), (-143, 820));

var
  // PDFium is not thread-safe: every generation runs under this lock.
  GPDFiumLock: TCriticalSection;

function PDFiumLock: TCriticalSection;
begin
  Result := GPDFiumLock;
end;

function GetPDFiumDllFileName: string;
begin
  // The folder of the module (exe, ISAPI or Apache DLL), which is also the
  // Home: a bare name would be searched from the folder of the host process.
  Result := ExtractFilePath(GetModuleName(HInstance)) + 'pdfium.dll';
end;

function PDFHexString(const AText: string): string;
var
  I: Integer;
begin
  Result := '<FEFF';
  for I := 1 to Length(AText) do
    Result := Result + IntToHex(Ord(AText[I]), 4);
  Result := Result + '>';
end;

function PDFLiteralString(const AText: string): string;
begin
  Result := '(' + AText.Replace('\', '\\').Replace('(', '\(').Replace(')', '\)') + ')';
end;

{ TKMergePDFEngine }

function TKMergePDFEngine.GetFont: FPDF_FONT;
var
  LFont: TPDFStandardFont;
begin
  LFont := TPDFStandardFont(FFontNumber);
  if FFonts[LFont] = nil then
  begin
    FFonts[LFont] := FPDFText_LoadStandardFont(FDocument.Handle, PAnsiChar(STANDARD_FONT_NAMES[LFont]));
    if FFonts[LFont] = nil then
      raise EMergePDFError.CreateFmt(_('Error on file "%s": %s'), [STANDARD_FONT_NAMES[LFont], SysErrorMessage(ERROR_FILE_NOT_FOUND)]);
  end;
  Result := FFonts[LFont];
end;

procedure TKMergePDFEngine.CloseFonts;
var
  LFont: TPDFStandardFont;
begin
  for LFont := Low(TPDFStandardFont) to High(TPDFStandardFont) do
  begin
    if FFonts[LFont] <> nil then
      FPDFFont_Close(FFonts[LFont]);
    FFonts[LFont] := nil;
  end;
end;

function TKMergePDFEngine.CreateTextObject(const AText: string): FPDF_PAGEOBJECT;
begin
  Result := FPDFPageObj_CreateTextObj(FDocument.Handle, GetFont, FFontSize);
  FPDFText_SetText(Result, FPDF_WIDESTRING(PWideChar(AText)));
end;

function TKMergePDFEngine.GetTextWidth(const AText: string): Single;

  function GetExtent(const AValue: string): Single;
  var
    LObject: FPDF_PAGEOBJECT;
    LLeft, LBottom, LRight, LTop: Single;
  begin
    LObject := CreateTextObject(AValue);
    try
      FPDFPageObj_GetBounds(LObject, LLeft, LBottom, LRight, LTop);
      Result := LRight - LLeft;
    finally
      FPDFPageObj_Destroy(LObject);
    end;
  end;

begin
  if AText = '' then
    Exit(0);
  // The bounds of a text object are those of its glyphs, not its advance: two
  // bars around the text and the two bars alone give the advance of the text,
  // spaces included.
  Result := GetExtent('|' + AText + '|') - GetExtent('||');
end;

procedure TKMergePDFEngine.InsertTextObject(const AText: string; const AX, AY: Single);
var
  LObject: FPDF_PAGEOBJECT;
begin
  if AText = '' then
    Exit;
  LObject := CreateTextObject(AText);
  FPDFPageObj_SetFillColor(LObject, TAlphaColorRec(FFontColor).R,
    TAlphaColorRec(FFontColor).G, TAlphaColorRec(FFontColor).B, 255);
  FPDFPageObj_Transform(LObject, 1, 0, 0, 1, AX, AY);
  FPDFPage_InsertObject(FPage.Handle, LObject);
end;

procedure TKMergePDFEngine.InsertRect(const AX, AY, AWidth, AHeight: Single;
  const AColor: TAlphaColor);
var
  LObject: FPDF_PAGEOBJECT;
begin
  LObject := FPDFPageObj_CreateNewRect(AX, AY, AWidth, AHeight);
  FPDFPageObj_SetFillColor(LObject, TAlphaColorRec(AColor).R,
    TAlphaColorRec(AColor).G, TAlphaColorRec(AColor).B, 255);
  FPDFPath_SetDrawMode(LObject, FPDF_FILLMODE_WINDING, 0);
  FPDFPage_InsertObject(FPage.Handle, LObject);
end;

procedure TKMergePDFEngine.AddImage(const AImageFileName: string; ALeft, ATop,
  AWidth, AHeight: Integer);
var
  LFactory: IWICImagingFactory;
  LDecoder: IWICBitmapDecoder;
  LFrame: IWICBitmapFrameDecode;
  LConverter: IWICFormatConverter;
  LImageWidth, LImageHeight: UINT;
  LStride: Integer;
  LPixels: TBytes;
  LBitmap: FPDF_BITMAP;
  LImage: FPDF_PAGEOBJECT;
  LPage: FPDF_PAGE;
begin
  if not FileExists(AImageFileName) then
    Exit;
  // Decoded with WIC (any format Windows reads), without VCL.
  try
    OleCheck(CoCreateInstance(CLSID_WICImagingFactory, nil, CLSCTX_INPROC_SERVER,
      IWICImagingFactory, LFactory));
    OleCheck(LFactory.CreateDecoderFromFilename(PWideChar(AImageFileName), GUID_NULL,
      GENERIC_READ, WICDecodeMetadataCacheOnDemand, LDecoder));
    OleCheck(LDecoder.GetFrame(0, LFrame));
    OleCheck(LFactory.CreateFormatConverter(LConverter));
    OleCheck(LConverter.Initialize(LFrame, GUID_WICPixelFormat32bppBGRA,
      WICBitmapDitherTypeNone, nil, 0, WICBitmapPaletteTypeCustom));
    OleCheck(LConverter.GetSize(LImageWidth, LImageHeight));
    LStride := LImageWidth * 4;
    SetLength(LPixels, LStride * Integer(LImageHeight));
    OleCheck(LConverter.CopyPixels(nil, LStride, Length(LPixels), @LPixels[0]));
  except
    on E: Exception do
      raise EMergePDFError.CreateFmt(_('Error on file "%s": %s'), [AImageFileName, E.Message]);
  end;

  LBitmap := FPDFBitmap_CreateEx(LImageWidth, LImageHeight, FPDFBitmap_BGRA, @LPixels[0], LStride);
  try
    LImage := FPDFPageObj_NewImageObj(FDocument.Handle);
    LPage := FPage.Handle;
    FPDFImageObj_SetBitmap(@LPage, 1, LImage, LBitmap);
    // ATop is the top edge of the image.
    FPDFImageObj_SetMatrix(LImage, AWidth, 0, 0, AHeight, ALeft, ATop - AHeight);
    FPDFPage_InsertObject(FPage.Handle, LImage);
  finally
    FPDFBitmap_Destroy(LBitmap);
  end;
end;

procedure TKMergePDFEngine.AddText(const AText: string; const AFontSize: Double;
  const AFontColor: TAlphaColor; const AFontNumber, AXPos, AYPos, AAlign: Integer);
var
  LOffset: Single;
begin
  SetupFont(AFontSize, AFontColor, AFontNumber);
  // (AXPos, AYPos) is the alignment point on the baseline.
  case AAlign of
    1: LOffset := GetTextWidth(AText) / 2;
    2: LOffset := GetTextWidth(AText);
  else
    LOffset := 0;
  end;
  InsertTextObject(AText, AXPos - LOffset, AYPos);
end;

procedure TKMergePDFEngine.AddTextBox(const AText: string;
  const AFontSize: Double; const AFontColor: TAlphaColor; const AFontNumber,
  ALeft, ATop, AWidth, AHeight, AAlign, AVertAlign: Integer);
type
  TBoxLine = record
    Text: string;
    LastOfParagraph: Boolean;
  end;
var
  LLines: TArray<TBoxLine>;
  LAlign, LVertAlign: Integer;
  LNoWrap: Boolean;
  LParagraphs, LWords: TArray<string>;
  LParagraph, LWord, LLine, LCandidate: string;
  LLineHeight, LAscent, LOffset, LBaseline, LX, LWidth, LGap: Single;
  LCount, I, J: Integer;

  procedure AddLine(const ALineText: string; const ALastOfParagraph: Boolean);
  begin
    SetLength(LLines, Length(LLines) + 1);
    LLines[High(LLines)].Text := ALineText;
    LLines[High(LLines)].LastOfParagraph := ALastOfParagraph;
  end;

  function IsJustified(const ALine: TBoxLine): Boolean;
  begin
    case LAlign of
      3: Result := not ALine.LastOfParagraph;
      4, 5: Result := True;
    else
      Result := False;
    end;
  end;

begin
  SetupFont(AFontSize, AFontColor, AFontNumber);
  LAlign := IfThen(AAlign <> -1, AAlign, 0);
  LVertAlign := IfThen(AVertAlign <> -1, AVertAlign, 0);
  LNoWrap := LVertAlign >= 3;

  // Lines: a paragraph for each line break, split into lines of whole words
  // that fit in AWidth (one line per paragraph with the NoWrap alignments).
  LParagraphs := AText.Replace(#13#10, #10).Replace(#13, #10).TrimRight([#10]).Split([#10]);
  for LParagraph in LParagraphs do
  begin
    // The spaces of the text count, as they are: only those at the end of a
    // line are dropped.
    if LNoWrap then
    begin
      AddLine(LParagraph.TrimRight, True);
      Continue;
    end;
    LWords := LParagraph.Split([' ']);
    LLine := '';
    for LWord in LWords do
    begin
      if LLine = '' then
      begin
        if LWord <> '' then
          LLine := LWord;
        Continue;
      end;
      LCandidate := LLine + ' ' + LWord;
      if GetTextWidth(LCandidate.TrimRight) <= AWidth then
        LLine := LCandidate
      else
      begin
        AddLine(LLine.TrimRight, False);
        LLine := LWord;
      end;
    end;
    AddLine(LLine.TrimRight, True);
  end;

  // Line height and first baseline from the FontBBox of the font.
  LLineHeight := (STANDARD_FONT_BBOX_Y[TPDFStandardFont(FFontNumber), 1] -
    STANDARD_FONT_BBOX_Y[TPDFStandardFont(FFontNumber), 0]) * FFontSize / 1000;
  LAscent := STANDARD_FONT_BBOX_Y[TPDFStandardFont(FFontNumber), 1] * FFontSize / 1000;

  // Lines that do not fit in AHeight are not drawn.
  LCount := Length(LLines);
  if LCount * LLineHeight > AHeight then
  begin
    LCount := Max(Trunc(AHeight / LLineHeight), 0);
    LOffset := 0;
  end
  else
  begin
    case LVertAlign mod 3 of
      0: LOffset := (AHeight - LCount * LLineHeight) / 2;
      2: LOffset := AHeight - LCount * LLineHeight;
    else
      LOffset := 0;
    end;
  end;

  // ATop is the top edge of the box.
  for I := 0 to LCount - 1 do
  begin
    LBaseline := ATop - LOffset - LAscent - I * LLineHeight;
    LWords := LLines[I].Text.Split([' '], TStringSplitOptions.ExcludeEmpty);
    if IsJustified(LLines[I]) and (Length(LWords) > 1) then
    begin
      LWidth := 0;
      for LWord in LWords do
        LWidth := LWidth + GetTextWidth(LWord);
      LGap := (AWidth - LWidth) / (Length(LWords) - 1);
      LX := ALeft;
      for J := 0 to High(LWords) do
      begin
        InsertTextObject(LWords[J], LX, LBaseline);
        LX := LX + GetTextWidth(LWords[J]) + LGap;
      end;
    end
    else
    begin
      case LAlign of
        1: LX := ALeft + (AWidth - GetTextWidth(LLines[I].Text)) / 2;
        2: LX := ALeft + AWidth - GetTextWidth(LLines[I].Text);
      else
        LX := ALeft;
      end;
      InsertTextObject(LLines[I].Text, LX, LBaseline);
    end;
  end;
end;

procedure TKMergePDFEngine.DrawQRCode(const AText: string; AXPos,
  AYPos: Integer; ASize: Double; ARotation: Integer);
var
  LQRCode: TDelphiZXingQRCode;
  LQuadrants, LCount, LRow, LColumn, LDrawRow, LDrawColumn: Integer;
  LModule: Single;
begin
  if (ARotation >= 0) and (ARotation < 90) then
    LQuadrants := 0
  else if (ARotation >= 90) and (ARotation < 180) then
    LQuadrants := 1
  else if (ARotation >= 180) and (ARotation < 270) then
    LQuadrants := 2
  else
    LQuadrants := 3;

  LQRCode := TDelphiZXingQRCode.Create;
  try
    LQRCode.Encoding := qrAuto;
    LQRCode.QuietZone := 0;
    LQRCode.Data := AText;
    LCount := LQRCode.Rows;
    if LCount = 0 then
      Exit;
    LModule := ASize / LCount;
    // (AXPos, AYPos) is the top-left corner of a white square of side ASize;
    // the symbol turns counterclockwise inside it, a quadrant at a time.
    InsertRect(AXPos, AYPos - ASize, ASize, ASize, claWhite);
    for LRow := 0 to LCount - 1 do
      for LColumn := 0 to LCount - 1 do
        if LQRCode.IsBlack[LRow, LColumn] then
        begin
          case LQuadrants of
            1: begin LDrawRow := LCount - 1 - LColumn; LDrawColumn := LRow; end;
            2: begin LDrawRow := LCount - 1 - LRow; LDrawColumn := LCount - 1 - LColumn; end;
            3: begin LDrawRow := LColumn; LDrawColumn := LCount - 1 - LRow; end;
          else
            LDrawRow := LRow;
            LDrawColumn := LColumn;
          end;
          InsertRect(AXPos + LDrawColumn * LModule, AYPos - (LDrawRow + 1) * LModule,
            LModule, LModule, claBlack);
        end;
  finally
    LQRCode.Free;
  end;
end;

function TKMergePDFEngine.ExpandExpression(const AExpression: string): string;
begin
  Result := AExpression;
  FRecord.ExpandExpression(Result);
  TEFMacroExpansionEngine.Instance.Expand(Result);
end;

procedure TKMergePDFEngine.GetFontAttributes(AParentNode: TEFTree;
  const NodeName: string; out AFontNumber: Integer; out AFontSize: double;
  out AColor: TAlphaColor);
var
  LFontName, LColorName: string;
  LFontNode: TEFNode;
begin
  LFontNode := AParentNode.FindNode(NodeName);
  if Assigned(LFontNode) then
  begin
    LFontName := LFontNode.AsString;
    AFontNumber := GetEnumValue(TypeInfo(TPDFStandardFont),'sf'+LFontName);
    AFontSize := LFontNode.GetFloat('Size',-1);
    LColorName := LFontNode.GetString('Color');
    if LColorName <> '' then
      AColor := StringToAlphaColor(LColorName)
    else
      AColor := FDefaultFontColor;
  end
  else
  begin
    AFontNumber := FDefaultFontNumber;
    AFontSize := FDefaultFontSize;
    AColor := FDefaultFontColor;
  end;
end;

function TKMergePDFEngine.LoadLayout(
  const ALayoutFileName: string): TEFPersistentTree;
begin
  Assert(FileExists(ALayoutFileName), 'Layout file at node Layout not found');
  Result := TEFTreeFactory.LoadFromFile<TEFComponentConfig>(ALayoutFileName);
end;

procedure TKMergePDFEngine.MergePDF(const AFileName, ALayoutFileName,
  ABaseFileName: string; const ARecord: TKViewTableRecord);
{$IFDEF WIN64}
var
  LSavedMask: TArithmeticExceptionMask;
{$ENDIF}
begin
  FRecord := ARecord;
  GPDFiumLock.Enter;
  try
    if PDFiumDllFileName = '' then
      PDFiumDllFileName := GetPDFiumDllFileName;
    if not FileExists(PDFiumDllFileName) then
      raise EMergePDFError.CreateFmt(_('Error loading %s: %s'),
        [PDFiumDllFileName, SysErrorMessage(ERROR_FILE_NOT_FOUND)]);
    {$IFDEF WIN64}
    // PDFium needs the arithmetic exceptions masked, and the mask is per thread.
    LSavedMask := GetExceptionMask;
    SetExceptionMask(exAllArithmeticExceptions);
    try
    {$ENDIF}
      DoMergePDF(AFileName, ALayoutFileName, ABaseFileName);
    {$IFDEF WIN64}
    finally
      SetExceptionMask(LSavedMask);
    end;
    {$ENDIF}
  finally
    GPDFiumLock.Leave;
  end;
end;

procedure TKMergePDFEngine.DoMergePDF(const AFileName, ALayoutFileName,
  ABaseFileName: string);
var
  LExpression, LImageFileName, LText: string;
  LNode, LItems: TEFNode;
  I, LLeft, LTop, LWidth, LHeight, LXPos, LYPos, LFontNumber, LRotation: Integer;
  LFontSize : Double;
  LFontColor: TAlphaColor;
  LVertAlign, LAlign: Integer;
  LLayoutFileName: TEFPersistentTree;
  LPageHeight: Integer;
begin
  LLayoutFileName := LoadLayout(ALayoutFileName);
  try
    try
      FDocument := TPdfDocument.Create;
    except
      on E: Exception do
        raise EMergePDFError.CreateFmt(_('Error loading %s: %s'), [PDFiumDllFileName, E.Message]);
    end;
    try
      try
        FDocument.LoadFromFile(ABaseFileName, '', dloMemory);
        FPage := FDocument.Pages[0];
      except
        on E: Exception do
          raise EMergePDFError.CreateFmt(_('Error on file "%s": %s'), [ABaseFileName, E.Message]);
      end;
      LPageHeight := Trunc(FPage.Height);

      //Initialize default font informations
      FDefaultFontNumber := 0;
      FDefaultFontSize := 10;
      FDefaultFontColor := claBlack;
      GetFontAttributes(LLayoutFileName.Root, 'DefaultFont', FDefaultFontNumber, FDefaultFontSize, FDefaultFontColor);
      FFontNumber := IfThen(FDefaultFontNumber <> -1, FDefaultFontNumber, Ord(sfHelvetica));
      FFontSize := IfThen(FDefaultFontSize > 0, FDefaultFontSize, 10);
      FFontColor := FDefaultFontColor;

      //Images node
      LItems := LLayoutFileName.Items;
      if Assigned(LItems) then
      begin
        for I := 0 to LItems.ChildCount - 1 do
        begin
          LNode := LItems.Children[I];
          if SameText(LNode.Name,'Image') then
          begin
            //image properties
            LImageFileName := LNode.GetString('FileName');
            LImageFileName := ExpandExpression(LImageFileName);
            LLeft := LNode.GetInteger('Left');
            //fa in modo che il top parte da 0
            LTop := LPageHeight - LNode.GetInteger('Top');
            LWidth := LNode.GetInteger('Width');
            LHeight := LNode.GetInteger('Height');

            //Add an image
            // TKConfig.Instance is the configuration of the current application
            // (TKWebApplication installs it), and the global one where there is
            // no application, as in the tests.
            LImageFileName := TKConfig.Instance.FindResourcePathName(LImageFileName);
            AddImage(LImageFileName,LLeft,LTop,LWidth,LHeight);
          end
          else if SameText(LNode.Name,'Text') then
          begin
            LExpression := LNode.GetString('Expression');
            LText := ExpandExpression(LExpression);
            LTop := LNode.GetInteger('Top', -1);
            LLeft := LNode.GetInteger('Left', -1);
            //se assegnato Top eLeft vengono assegnati Xpos e Ypos
            if (LTop = -1) and (LLeft = -1) then
            begin
              LXPos := LNode.GetInteger('XPos');
              LYPos := LNode.GetInteger('YPos');
            end
            else
            begin
              LXPos := LLeft;
              LYPos := LPageHeight - LTop;
            end;

            GetFontAttributes(LNode, 'Font', LFontNumber, LFontSize, LFontColor);

            LAlign := GetEnumValue(TypeInfo(TPDFTextAlign),'ta'+LNode.GetString('Align'));
            //Add a Text
            AddText(LText, LFontSize, LFontColor, LFontNumber, LXPos, LYPos, LAlign);
          end
          else if SameText(LNode.Name,'QRCode') then
          begin
            LExpression := LNode.GetString('Expression');
            LText := ExpandExpression(LExpression);
            LTop := LNode.GetInteger('Top', -1);
            LLeft := LNode.GetInteger('Left', -1);
            //se assegnato Top eLeft vengono assegnati Xpos e Ypos
            if (LTop = -1) and (LLeft = -1) then
            begin
              LXPos := LNode.GetInteger('XPos');
              LYPos := LNode.GetInteger('YPos');
            end
            else
            begin
              LXPos := LLeft;
              LYPos := LPageHeight - LTop;
            end;
            LWidth := LNode.GetInteger('Size', 10);
            LRotation := LNode.GetInteger('Rotation');
            //Add a QRCode
            DrawQRCode(LText, LXPos, LYPos, LWidth, LRotation);
          end
          else if SameText(LNode.Name,'TextBox') then
          begin
            //TextBox properties
            LExpression := LNode.GetString('Expression');
            LText := ExpandExpression(LExpression);
            LLeft := LNode.GetInteger('Left');
            //fa in modo che il top parte da 0
            LTop := LPageHeight - LNode.GetInteger('Top');
            LWidth := LNode.GetInteger('Width');
            LHeight := LNode.GetInteger('Height');

            GetFontAttributes(LNode, 'Font', LFontNumber, LFontSize, LFontColor);
            LVertAlign := GetEnumValue(TypeInfo(TPDFVertAlign),'va'+LNode.GetString('VertAlign'));
            LAlign := GetEnumValue(TypeInfo(TPDFTextAlign),'ta'+LNode.GetString('Align'));
            //Add a TextBox
            AddTextBox(LText, LFontSize, LFontColor, LFontNumber, LLeft, LTop, LWidth, LHeight, LAlign, LVertAlign);
          end;
        end;
      end;
      FPDFPage_GenerateContent(FPage.Handle);

      //Salva il file, con le informazioni del documento
      SaveWithInformation(AFileName,
        ExpandExpression(LLayoutFileName.Title),
        ExpandExpression(LLayoutFileName.Author),
        ExpandExpression(LLayoutFileName.Subject),
        ExpandExpression(LLayoutFileName.Creator),
        ExpandExpression(LLayoutFileName.Keywords),
        LLayoutFileName.CreationDate);
    finally
      CloseFonts;
      FPage := nil;
      FreeAndNil(FDocument);
    end;
  finally
    FreeAndNil(LLayoutFileName);
  end;
end;

procedure TKMergePDFEngine.SaveWithInformation(const AFileName, ATitle, AAuthor,
  ASubject, ACreator, AKeyWords: string; ACreationDate: TDateTime);
const
  INFO_KEYS: array[0..7] of string = ('Title', 'Author', 'Subject', 'Keywords',
    'Creator', 'Producer', 'CreationDate', 'ModDate');
var
  LStream: TMemoryStream;
  LValues: array[0..7] of string;
  LBytes: TBytes;
  LRaw, LTrailer, LUpdate, LDict, LRoot, LID: string;
  LStartXRef, LSize, LInfoOffset, LXRefOffset, I, P: Integer;
  LMatch: TMatch;
  LUtcOffset: TTimeSpan;
  LFile: TFileStream;

  function GetMetaText(const AKey: string): string;
  var
    LLength: LongWord;
    LBuffer: TBytes;
  begin
    LLength := FPDF_GetMetaText(FDocument.Handle, PAnsiChar(AnsiString(AKey)), nil, 0);
    if LLength <= 2 then
      Exit('');
    SetLength(LBuffer, LLength);
    FPDF_GetMetaText(FDocument.Handle, PAnsiChar(AnsiString(AKey)), @LBuffer[0], LLength);
    Result := TEncoding.Unicode.GetString(LBuffer, 0, LLength - 2);
  end;

  function RawString(const ABytes: TBytes; AStart, ACount: Integer): string;
  var
    J: Integer;
  begin
    SetLength(Result, ACount);
    for J := 0 to ACount - 1 do
      Result[J + 1] := Char(ABytes[AStart + J]);
  end;

  function FormatDate(const ADate: TDateTime): string;
  var
    LTimeZone: TTimeZoneInformation;
    LTimeZoneGap: string;
  begin
    // Same format the engine has always written.
    GetTimeZoneInformation(LTimeZone);
    LTimeZoneGap := PadLeft(IntToStr(LTimeZone.Bias div -60),2);
    Result := 'D:'+FormatDateTime('yyyymmddhhmmss', ADate)+'Z'+LTimeZoneGap+'''00''';
  end;

begin
  // PDFium does not write the document information: it is added after the
  // save as an incremental update (ISO 32000-1, 7.5.6), on top of the values
  // of the base PDF.
  for I := Low(INFO_KEYS) to High(INFO_KEYS) do
    LValues[I] := GetMetaText(INFO_KEYS[I]);
  if ATitle <> '' then LValues[0] := ATitle;
  if AAuthor <> '' then LValues[1] := AAuthor;
  if ASubject <> '' then LValues[2] := ASubject;
  if AKeyWords <> '' then LValues[3] := AKeyWords;
  if ACreator <> '' then LValues[4] := ACreator;
  if ACreationDate <> 0 then LValues[6] := FormatDate(ACreationDate);
  LUtcOffset := TTimeZone.Local.GetUtcOffset(Now);
  LValues[7] := Format('D:%s%s%.2d''%.2d''', [FormatDateTime('yyyymmddhhnnss', Now),
    IfThen(LUtcOffset.Ticks < 0, '-', '+'), Abs(LUtcOffset.Hours), Abs(LUtcOffset.Minutes)]);

  LStream := TMemoryStream.Create;
  try
    try
      FDocument.SaveToStream(LStream, dsoNoIncremental);
      if LStream.Size = 0 then
        raise EMergePDFError.Create(SysErrorMessage(ERROR_WRITE_FAULT));

      SetLength(LBytes, LStream.Size);
      Move(LStream.Memory^, LBytes[0], LStream.Size);
      // The last cross-reference section: a table followed by its trailer, or
      // a cross-reference stream with the same keys in its dictionary.
      LRaw := RawString(LBytes, Max(0, Length(LBytes) - 64), Min(64, Length(LBytes)));
      LMatch := TRegEx.Match(LRaw, 'startxref\s+(\d+)');
      if not LMatch.Success then
        raise EMergePDFError.Create(SysErrorMessage(ERROR_INVALID_DATA));
      LStartXRef := StrToInt(LMatch.Groups[1].Value);
      LRaw := RawString(LBytes, LStartXRef, Length(LBytes) - LStartXRef);
      if LRaw.StartsWith('xref') then
      begin
        P := LRaw.IndexOf('trailer');
        LTrailer := LRaw.Substring(P, LRaw.IndexOf('startxref', P) - P);
      end
      else
        LTrailer := LRaw.Substring(0, LRaw.IndexOf('stream'));
      LMatch := TRegEx.Match(LTrailer, '/Size\s+(\d+)');
      if not LMatch.Success then
        raise EMergePDFError.Create(SysErrorMessage(ERROR_INVALID_DATA));
      LSize := StrToInt(LMatch.Groups[1].Value);
      LMatch := TRegEx.Match(LTrailer, '/Root\s+(\d+\s+\d+\s+R)');
      if not LMatch.Success then
        raise EMergePDFError.Create(SysErrorMessage(ERROR_INVALID_DATA));
      LRoot := LMatch.Groups[1].Value;
      LMatch := TRegEx.Match(LTrailer, '/ID\s*\[[^\]]*\]');
      if LMatch.Success then
        LID := ' ' + LMatch.Value
      else
        LID := '';

      LDict := '';
      for I := Low(INFO_KEYS) to High(INFO_KEYS) do
        if LValues[I] <> '' then
        begin
          if I >= 6 then
            LDict := LDict + '/' + INFO_KEYS[I] + ' ' + PDFLiteralString(LValues[I]) + ' '
          else
            LDict := LDict + '/' + INFO_KEYS[I] + ' ' + PDFHexString(LValues[I]) + ' ';
        end;

      LUpdate := '';
      if LBytes[High(LBytes)] <> 10 then
        LUpdate := #10;
      LInfoOffset := Length(LBytes) + Length(LUpdate);
      LUpdate := LUpdate + Format('%d 0 obj'#10'<< %s>>'#10'endobj'#10, [LSize, LDict]);
      LXRefOffset := Length(LBytes) + Length(LUpdate);
      LUpdate := LUpdate + Format('xref'#10'%d 1'#10'%.10d 00000 n'#13#10 +
        'trailer'#10'<< /Size %d /Root %s /Info %d 0 R /Prev %d%s >>'#10 +
        'startxref'#10'%d'#10'%%%%EOF'#10,
        [LSize, LInfoOffset, LSize + 1, LRoot, LSize, LStartXRef, LID, LXRefOffset]);
      LStream.Position := LStream.Size;
      LBytes := TEncoding.ANSI.GetBytes(LUpdate);
      LStream.WriteBuffer(LBytes[0], Length(LBytes));

      LFile := TFileStream.Create(AFileName, fmCreate or fmShareDenyWrite);
      try
        LStream.Position := 0;
        LFile.CopyFrom(LStream, LStream.Size);
      finally
        LFile.Free;
      end;
    except
      on E: EMergePDFError do
        raise EMergePDFError.CreateFmt(_('Error on file "%s": %s'), [AFileName, E.Message]);
      on E: Exception do
        raise EMergePDFError.CreateFmt(_('Error on file "%s": %s'), [AFileName, E.Message]);
    end;
  finally
    LStream.Free;
  end;
end;

procedure TKMergePDFEngine.SetupFont(const AFontSize: Double;
  const AFontColor: TAlphaColor; const AFontNumber: integer);
begin
  // A font that is not one of the standard ones, or a missing size, leaves
  // the current one in use.
  if AFontNumber <> -1 then
    FFontNumber := AFontNumber;
  if AFontSize > 0 then
    FFontSize := AFontSize;
  FFontColor := AFontColor;
end;

{ TMergePDFLayout }

function TMergePDFLayout.GetAuthor: string;
begin
  Result := GetNodeValue('Author');
end;

function TMergePDFLayout.GetCreationDate: TDateTime;
var
  LDateStr: string;
begin
  LDateStr := GetNodeValue('CreationDate');
  try
    Result := StrToDateTime(LDateStr, TKWebSession.CurrentFormatSettings);
  except
    Result := 0;
  end;
end;

function TMergePDFLayout.GetCreator: string;
begin
  Result := GetNodeValue('Creator');
end;

function TMergePDFLayout.GetItems: TEFNode;
begin
  Result := FindNode('Items');
end;

function TMergePDFLayout.GetKeywords: string;
begin
  Result := GetNodeValue('Keywords');
end;

function TMergePDFLayout.GetNodeValue(const ANodeName: string): string;
var
  LNode: TEFNode;
begin
  LNode := FindNode('Information');
  if Assigned(LNode) then
    Result := LNode.GetExpandedString(ANodeName)
  else
    Result := '';
end;

function TMergePDFLayout.GetSubject: string;
begin
  Result := GetNodeValue('Subject');
end;

function TMergePDFLayout.GetTitle: string;
begin
  Result := GetNodeValue('Title');
end;

initialization
  GPDFiumLock := TCriticalSection.Create;

finalization
  FreeAndNil(GPDFiumLock);

end.
