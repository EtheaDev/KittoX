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

unit Controllers;

interface

uses
  Kitto.Html.Controller, Kitto.Html.Tools;

type
  TURLToolController = class(TKXDataToolController)
  protected
    procedure ExecuteTool; override;
  end;

  TTestToolController = class(TKXDataToolController)
  protected
    procedure ExecuteTool; override;
  end;

  /// <summary>The card of the selected doll, in a box with Print and Close
  /// (ShowPrintableDocument). Without a birth date it answers with a message
  /// (ShowMessage).</summary>
  TDollCardToolController = class(TKXDataToolController)
  protected
    procedure ExecuteTool; override;
  end;

implementation

uses
  System.SysUtils
  , System.IOUtils
  , System.Classes
  , System.NetEncoding
  , EF.Localization
  , Kitto.Config
  , Kitto.Web.Application
  , Kitto.Web.Request
  ;

{ TTestToolController }

procedure TTestToolController.ExecuteTool;
const
  LTestFileName = 'test.pdf';
var
  LFileName: TFileName;
  LStream: TFileStream;
begin
  inherited;
  LFileName := TPath.Combine(TKConfig.SystemHomePath, 'Resources');
  LFileName := TPath.Combine(LFileName, LTestFileName);
  try
    TKWebApplication.Current.DownloadStream(LStream, LTestFileName);
  finally
    FreeAndNil(LStream);
  end;
end;

{ TURLToolController }

procedure TURLToolController.ExecuteTool;
var
  LAddr: string;
begin
  inherited;
  LAddr := TKWebRequest.Current.RemoteAddr;
  if LAddr = '127.0.0.1' then
    TKWebApplication.Current.Navigate('http://www.ethea.it')
  else
    TKWebApplication.Current.Navigate('https://htmx.org');
end;

{ TDollCardToolController }

procedure TDollCardToolController.ExecuteTool;

  function Row(const ALabel, AValue: string): string;
  begin
    Result := '<tr><th style="text-align:left;padding:4px 16px 4px 0">' + TNetEncoding.HTML.Encode(ALabel) +
      '</th><td style="padding:4px 0">' + TNetEncoding.HTML.Encode(AValue) + '</td></tr>';
  end;

begin
  inherited;
  if ServerRecord.FieldByName('Date_Bought').IsNull then
  begin
    ShowMessage(Format(_('%s has no birth date yet: there is no card to print.'),
      [ServerRecord.FieldByName('Doll_Name').AsString]));
    Exit;
  end;
  ShowPrintableDocument(
    '<h2 style="margin:0 0 12px">' + TNetEncoding.HTML.Encode(ServerRecord.FieldByName('Doll_Name').AsString) + '</h2>' +
    '<table>' +
      Row(_('Birth Date'), DateToStr(ServerRecord.FieldByName('Date_Bought').AsDateTime)) +
      Row(_('Dress Size'), ServerRecord.FieldByName('Dress_Size').AsString) +
    '</table>',
    _('Doll Card'));
end;

initialization
  TKXControllerRegistry.Instance.RegisterClass('TestTool', TTestToolController);
  TKXControllerRegistry.Instance.RegisterClass('URLTool', TURLToolController);
  TKXControllerRegistry.Instance.RegisterClass('DollCard', TDollCardToolController);

finalization
  TKXControllerRegistry.Instance.UnregisterClass('TestTool');
  TKXControllerRegistry.Instance.UnregisterClass('URLTool');
  TKXControllerRegistry.Instance.UnregisterClass('DollCard');

end.
