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
///  PDFReportTool: a download tool that generates a PDF with the PDFium report
///  engine (Kitto.PDFReport) from a YAML template. The values of the selected
///  record (or, without a selection, the records of the list as the dataset
///  "Records") are the data of the report, together with the datasets the
///  template reads with its own SQL; an application adds what it computes by
///  deriving a controller and overriding PrepareData. Being a download tool it
///  runs in the background with RunMode: Background.
/// </summary>
unit Kitto.Tool.PDFReport;

{$I Kitto.Defines.inc}

interface

uses
  System.SysUtils,
  System.Classes,
  EF.YAML.Attributes,
  Kitto.Html.Files,
  Kitto.PDFReport;

type
  {$RTTI EXPLICIT PROPERTIES([vcPublic])}
  TKXPDFReportToolController = class(TKXDownloadFileController)
  strict private
    function GetTemplateFileName: string;
  strict protected
    /// <summary>Adds to AData the values and the datasets the application
    /// computes. Called after the values of the record and the "Records"
    /// dataset are loaded, on the thread that runs the tool (a worker thread,
    /// without a web session, when the tool runs in the background).</summary>
    procedure PrepareData(const AData: TKPDFReportData); virtual;
    procedure DoDownloadStream(const AStream: TStream;
      const AFileName: string; const AContentType: string); override;
  protected
    function GetDefaultFileName: string; override;
    procedure PrepareFile(const AFileName: string); override;
    function GetDefaultFileExtension: string; override;
  public
    /// <summary>Returns the default toolbar icon name for this tool.</summary>
    class function GetDefaultImageName: string; override;
    [YamlNode('TemplateFileName', 'Path to the YAML template of the PDF report')]
    property TemplateFileName: string read GetTemplateFileName;
  end;

implementation

uses
  EF.Sys,
  EF.Localization,
  Kitto.Metadata.DataView,
  Kitto.Html.Controller;

{ TKXPDFReportToolController }

procedure TKXPDFReportToolController.DoDownloadStream(const AStream: TStream;
  const AFileName, AContentType: string);
begin
  if AContentType = '' then
    inherited DoDownloadStream(AStream, AFileName, 'application/pdf')
  else
    inherited;
end;

function TKXPDFReportToolController.GetDefaultFileExtension: string;
begin
  Result := '.pdf';
end;

function TKXPDFReportToolController.GetDefaultFileName: string;
begin
  Result := GetTempFileName('.pdf');
  AddTempFilename(Result);
end;

class function TKXPDFReportToolController.GetDefaultImageName: string;
begin
  Result := 'pdf_document';
end;

function TKXPDFReportToolController.GetTemplateFileName: string;
begin
  Result := Config.GetExpandedString('TemplateFileName');
end;

procedure TKXPDFReportToolController.PrepareData(const AData: TKPDFReportData);
begin
end;

procedure TKXPDFReportToolController.PrepareFile(const AFileName: string);
var
  LData: TKPDFReportData;
  LEngine: TKPDFReportEngine;
  LRecords: TKPDFReportDataSet;
  LRecord: TKViewTableRecord;
  LRow: TKPDFReportRow;
  I, J: Integer;
begin
  if TemplateFileName = '' then
    raise EKPDFReportError.Create(_('PDFReportTool: TemplateFileName is not set.'));
  LData := TKPDFReportData.Create;
  try
    // The selected record gives the root values; the records of the store
    // are the dataset "Records" (a list report without a selection).
    LRecord := ServerRecord;
    if Assigned(LRecord) then
      for J := 0 to LRecord.FieldCount - 1 do
        LData.SetValue(LRecord.Fields[J].FieldName, LRecord.Fields[J].Value);
    if Assigned(ServerStore) then
    begin
      LRecords := LData.AddDataSet('Records');
      for I := 0 to ServerStore.RecordCount - 1 do
      begin
        LRow := LRecords.AddRow;
        for J := 0 to ServerStore.Records[I].FieldCount - 1 do
          LRow.SetValue(ServerStore.Records[I].Fields[J].FieldName, ServerStore.Records[I].Fields[J].Value);
      end;
    end;
    PrepareData(LData);
    LEngine := TKPDFReportEngine.Create;
    try
      LEngine.Generate(TemplateFileName, LData, AFileName);
    finally
      FreeAndNil(LEngine);
    end;
  finally
    FreeAndNil(LData);
  end;
end;

initialization
  TKXControllerRegistry.Instance.RegisterClass('PDFReportTool', TKXPDFReportToolController);

finalization
  TKXControllerRegistry.Instance.UnregisterClass('PDFReportTool');

end.
