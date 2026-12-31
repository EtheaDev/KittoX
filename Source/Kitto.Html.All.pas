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

unit Kitto.Html.All;

{$I Kitto.Defines.inc}

interface

uses
  Kitto.Metadata.ModelImplementation,
  Kitto.Metadata.ViewBuilders,
  Kitto.Html.BorderPanel,
  Kitto.Html.TabPanel,
  Kitto.Html.TilePanel,
  Kitto.Html.TreePanel,
  Kitto.Html.HtmlPanel,
  Kitto.Html.StatusBar,
  Kitto.Html.ThemeSwitcher,
  Kitto.Html.HelpChatPanel,
  Kitto.Html.LanguageSwitcher,
  Kitto.Html.ToolBar,
  Kitto.Html.Login,
  Kitto.Web.Handler.Auth,
  Kitto.Web.Handler.View,
  Kitto.Web.Handler.SetLang,
  // NOTE: the optional feature subsystems are NOT included here — they are
  // opt-in units added to each app's UseKitto.pas only when the feature is used
  // (and gated by Config.yaml). The core startup guard raises a clear error if a
  // feature is Enabled in Config but its unit is missing:
  //   Help Chat          -> Kitto.Web.Handler.Chat + a provider
  //                         (Kitto.Chat.DocSearch and/or Kitto.Chat.Provider.Claude)
  //   Notification Center -> Kitto.Web.Handler.Notification
  Kitto.Html.FormController,
  Kitto.Html.ResetPassword,
  Kitto.Html.RegisterNewUser,
  Kitto.Html.ChangePassword,
  Kitto.Html.TwoFactor,
  Kitto.Web.Handler.TwoFactor,
  Kitto.Html.DataPanel,
  Kitto.Html.Editors,
  Kitto.Html.Filters,
  Kitto.Html.List,
  Kitto.Html.GridPanel,
  Kitto.Html.GroupingList,
  Kitto.Html.Form,
  Kitto.Html.FlexPanel,
  Kitto.Html.Wizard,
  Kitto.Html.TemplateDataPanel,
  Kitto.Html.Tools,
  Kitto.Html.Files,
  Kitto.Tool.Export,
  Kitto.Tool.SQL,
  Kitto.Tool.Standard,
  Kitto.Tool.Indy,
  Kitto.Tool.SMS,
  Kitto.Email.Receive,
  Kitto.Tool.ReceiveEmail,
  Kitto.Tool.OutboundMessages,
  Kitto.Tool.TemporaryPassword,
  Kitto.Tool.AskAssistant,
  Kitto.SMS.SMSAPI,
  Kitto.SMS.Twilio,
  Kitto.SMS.Skebby,
  Kitto.SMS.Aruba,
  {$IFDEF MSWINDOWS}
  // PDF with PDFium: MergePDFTool and PDFReportTool. pdfium.dll is loaded only
  // when a PDF is made, so an application without it still starts.
  Kitto.Tool.PDFium,
  Kitto.Tool.PDFReport,
  {$ENDIF}
  Kitto.Html.Controller,
  // Attribute-based routing infrastructure
  Kitto.Web.Routing.Providers;

implementation

end.
