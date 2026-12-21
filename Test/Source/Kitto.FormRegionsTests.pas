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
///  The regions a Form view declares around itself under BorderPanel
///  (NorthView, SouthView, WestView, EastView): a registration form with the
///  logo above and the privacy policy below, as in SportClubManager. They are
///  drawn inside the form, around its body and above its buttons, also when
///  the form opens as a dialog.
///
///  The metadata is in Test\Data\FormRegionsHome. No database and no web
///  session: the views have a layout, so the form never asks the session
///  whether the browser is a mobile one, and the regions are HtmlPanels with
///  inline Html.
/// </summary>
unit Kitto.FormRegionsTests;

interface

uses
  DUnitX.TestFramework;

type
  [TestFixture]
  TKFormRegionsTests = class
  strict private
    FAuthenticator: TObject;
    FAccessController: TObject;
    FApplication: TObject;
    function RenderForm(const AViewName: string): string;
  public
    [Setup]
    procedure Setup;
    [TearDown]
    procedure TearDown;

    [Test]
    procedure NorthAndSouthRegions_SurroundTheFormBody;
    [Test]
    procedure WestAndEastRegions_AreDrawn;
    [Test]
    procedure CollapsibleRegion_HasItsTitle;
    [Test]
    procedure FormWithoutRegions_HasNoRegionMarkup;
    [Test]
    procedure ResetPassword_RegionsSurroundTheFields;
    [Test]
    procedure ResetPassword_LabelsFromFormPanel;
    [Test]
    procedure ResetPassword_WithoutRegions_IsUnchanged;
  end;

implementation

uses
  System.SysUtils
  , System.IOUtils
  , Kitto.Config
  , Kitto.Metadata.Views
  , Kitto.Auth
  , Kitto.AccessControl
  , Kitto.Html.Base
  , Kitto.Html.Controller
  , Kitto.Html.All
  , Kitto.Web.Application
  , Kitto.TestUtils
  ;

{ TKFormRegionsTests }

procedure TKFormRegionsTests.Setup;
begin
  TKConfig.AppHomePath := IncludeTrailingPathDelimiter(
    TPath.Combine(TKTestUtils.DataPath, 'FormRegionsHome'));
  TKConfig.DestroyInstance;
  TKConfig.Instance;
  // The form looks for its icons and its default size through the web
  // application. Created without a server: it only opens its configuration.
  FApplication := TKWebApplication.Create;
  TKWebApplication.Current := TKWebApplication(FApplication);
  // As in Kitto.MasterDetailTests: rendering asks for access rights through
  // these two. The null pair grants everything.
  FAuthenticator := TKNullAuthenticator.Create;
  TKAuthenticator.Current := TKNullAuthenticator(FAuthenticator);
  FAccessController := TKNullAccessController.Create;
  TKAccessController.Current := TKNullAccessController(FAccessController);
end;

procedure TKFormRegionsTests.TearDown;
begin
  TKWebApplication.Current := nil;
  FreeAndNil(FApplication);
  TKAuthenticator.Current := nil;
  TKAccessController.Current := nil;
  FreeAndNil(FAuthenticator);
  FreeAndNil(FAccessController);
  TKConfig.DestroyInstance;
end;

function TKFormRegionsTests.RenderForm(const AViewName: string): string;
var
  LView: TKView;
  LController: IKXController;
  LStep: string;
begin
  LView := TKConfig.Instance.Views.FindView(AViewName);
  Assert.IsNotNull(LView, AViewName + ' is not a view of FormRegionsHome.');
  LStep := 'CreateController';
  try
    LController := TKXControllerFactory.Instance.CreateController(LView);
    LStep := 'Display';
    LController.Display;
    LStep := 'Render';
    Result := LController.Render;
  except
    on E: Exception do
      Assert.Fail(Format('%s raised %s at step "%s": %s', [AViewName, E.ClassName, LStep, E.Message]));
  end;
end;

procedure TKFormRegionsTests.NorthAndSouthRegions_SurroundTheFormBody;
var
  LHtml: string;
  LNorth, LBody, LSouth, LButtons: Integer;
begin
  LHtml := RenderForm('KxFormRegions');
  LNorth := LHtml.IndexOf('id="kx-test-north"');
  LBody := LHtml.IndexOf('class="kx-form-body"');
  LSouth := LHtml.IndexOf('id="kx-test-south"');
  LButtons := LHtml.IndexOf('</form>');
  Assert.IsTrue(LNorth >= 0, 'The NorthView region is missing: ' + LHtml);
  Assert.IsTrue(LSouth >= 0, 'The SouthView region is missing: ' + LHtml);
  Assert.IsTrue(LBody >= 0, 'The form body is missing: ' + LHtml);
  Assert.IsTrue(LNorth < LBody, 'The NorthView region is not above the form body.');
  Assert.IsTrue(LBody < LSouth, 'The SouthView region is not below the form body.');
  Assert.IsTrue(LSouth < LButtons, 'The SouthView region is outside the form.');
end;

procedure TKFormRegionsTests.WestAndEastRegions_AreDrawn;
var
  LHtml: string;
begin
  LHtml := RenderForm('KxFormRegions');
  Assert.IsTrue(LHtml.Contains('id="kx-test-west"'), 'The WestView region is missing.');
  Assert.IsTrue(LHtml.Contains('id="kx-test-east"'), 'The EastView region is missing.');
end;

procedure TKFormRegionsTests.CollapsibleRegion_HasItsTitle;
var
  LHtml: string;
begin
  LHtml := RenderForm('KxFormRegions');
  Assert.IsTrue(LHtml.Contains('kx-region-collapsible'),
    'The SouthView region is declared Collapsible.');
  Assert.IsTrue(LHtml.Contains('Informativa di prova'),
    'The SouthView region has lost its title.');
  Assert.IsTrue(LHtml.Contains('height: 200px'),
    'The SouthView region has lost its height.');
end;

procedure TKFormRegionsTests.FormWithoutRegions_HasNoRegionMarkup;
var
  LHtml: string;
begin
  LHtml := RenderForm('KxFormNoRegions');
  Assert.IsTrue(LHtml.Contains('class="kx-form-body"'), 'The form body is missing.');
  Assert.IsFalse(LHtml.Contains('kx-region-'), 'A form without regions got region markup.');
  Assert.IsFalse(LHtml.Contains('kx-border-panel'), 'A form without regions got a border panel.');
end;

procedure TKFormRegionsTests.ResetPassword_RegionsSurroundTheFields;
var
  LHtml: string;
  LNorth, LFields, LSouth, LButton: Integer;
begin
  // The reset-password dialog of a portal: the logo above, a note below,
  // as the registration form.
  LHtml := RenderForm('KxResetPwRegions');
  LNorth := LHtml.IndexOf('id="kx-test-rp-north"');
  LFields := LHtml.IndexOf('id="kx-rp-username"');
  LSouth := LHtml.IndexOf('id="kx-test-rp-south"');
  LButton := LHtml.IndexOf('id="kx-rp-btn"');
  Assert.IsTrue(LNorth >= 0, 'The NorthView region is missing: ' + LHtml);
  Assert.IsTrue(LSouth >= 0, 'The SouthView region is missing: ' + LHtml);
  Assert.IsTrue(LNorth < LFields, 'The NorthView region is not above the fields.');
  Assert.IsTrue(LFields < LSouth, 'The SouthView region is not below the fields.');
  Assert.IsTrue(LSouth < LButton, 'The SouthView region is not above the button.');
  Assert.IsTrue(LHtml.Contains('kx-form-border-panel'), 'The regions are not in a border panel.');
end;

procedure TKFormRegionsTests.ResetPassword_LabelsFromFormPanel;
var
  LHtml: string;
begin
  // As in the Login: a portal where people sign in with their tax code.
  LHtml := RenderForm('KxResetPwRegions');
  Assert.IsTrue(LHtml.Contains('>Codice fiscale o nome utente</label>'),
    'The FormPanel/UserName label is ignored: ' + LHtml);
  Assert.IsTrue(LHtml.Contains('>Indirizzo e-mail registrato</label>'),
    'The FormPanel/EmailAddress label is ignored.');
  Assert.IsTrue(LHtml.Contains('width: 180px'), 'The FormPanel/LabelWidth is ignored.');
end;

procedure TKFormRegionsTests.ResetPassword_WithoutRegions_IsUnchanged;
var
  LHtml: string;
begin
  LHtml := RenderForm('KxResetPwPlain');
  Assert.IsTrue(LHtml.Contains('id="kx-rp-username"'), 'The fields are missing.');
  Assert.IsTrue(LHtml.Contains('width: 100px'), 'The default label width has changed.');
  Assert.IsFalse(LHtml.Contains('kx-border-panel'), 'A dialog without regions got a border panel.');
end;

initialization
  TDUnitX.RegisterTestFixture(TKFormRegionsTests);

end.
