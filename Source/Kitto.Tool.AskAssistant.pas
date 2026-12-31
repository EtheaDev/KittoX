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
///  The AskAssistant tool: a button of a view that asks the help chat
///  something on the record, with the question, the documents, the
///  instructions and the action decided by the application. The panel of the
///  chat opens on the assistant and the user follows the answer there.
///  <code>
///  ToolViews:
///    ReadQuote:
///      DisplayLabel: Read the quote
///      Controller: AskAssistant
///        Question: Read the quote {Number} of {Supplier} and propose its rows.
///        AttachmentField: Document
///        AttachmentFileNameField: DocumentName
///        RequiredAction: propose_quote
///        Instructions: Amounts are in euro; leave out the VAT summary.
///        Tag: quote {QuoteId}
///        ReferenceId: {QuoteId}
///  </code>
///  An application that takes the documents from elsewhere (an archive on
///  disk), or composes instructions in code, derives the controller and
///  overrides the virtual methods.
/// </summary>
unit Kitto.Tool.AskAssistant;

{$I Kitto.Defines.inc}

interface

uses
  EF.YAML.Attributes,
  Kitto.Metadata.DataView,
  Kitto.Chat.AppRequest,
  Kitto.Html.Tools;

type
  TKXAskAssistantToolController = class(TKXDataToolController)
  private
    function GetQuestion: string;
    function GetInstructions: string;
    function GetRequiredAction: string;
    function GetAssistant: string;
    function GetTag: string;
    function GetReferenceId: string;
    function GetAttachmentField: string;
    function GetAttachmentFileNameField: string;
    function GetContinueConversation: Boolean;
    function GetModel: string;
  strict protected
    procedure ExecuteTool; override;
    /// <summary>The question the user sees in the chat. Default: Question,
    /// with the values of the record expanded.</summary>
    function BuildQuestion(const ARecord: TKViewTableRecord): string; virtual;
    /// <summary>The documents of the server that go with it. Default: the
    /// blob of AttachmentField, named by AttachmentFileNameField (or
    /// "document" with the extension its content tells), when the record has
    /// one.</summary>
    function BuildFiles(const ARecord: TKViewTableRecord): TArray<TKXChatServerFile>; virtual;
    /// <summary>Further instructions for this request. Default: Instructions,
    /// with the values of the record expanded.</summary>
    function BuildInstructions(const ARecord: TKViewTableRecord): string; virtual;
    /// <summary>The label of the request for the actions and the register of
    /// the replies. Default: Tag, expanded.</summary>
    function BuildTag(const ARecord: TKViewTableRecord): string; virtual;
    /// <summary>The record of the application the request is about, written
    /// in the register of the replies (REFERENCE_ID). Default: ReferenceId,
    /// expanded.</summary>
    function BuildReferenceId(const ARecord: TKViewTableRecord): string; virtual;
    /// <summary>The whole request; the default fills it from the methods
    /// above and the configuration.</summary>
    function BuildRequest(const ARecord: TKViewTableRecord): TKXChatAppRequest; virtual;
  public
    class function GetDefaultImageName: string; override;

    [YamlNode('Question', 'The question asked for the user (record values with {FieldName})', True)]
    property Question: string read GetQuestion;

    [YamlNode('Instructions', 'Further instructions for the assistant for this request (record values with {FieldName})')]
    property Instructions: string read GetInstructions;

    [YamlNode('RequiredAction', 'An action of the application (RegisterAction) the assistant must answer with')]
    property RequiredAction: string read GetRequiredAction;

    [YamlNode('Assistant', 'The assistant (a profile of HelpChat/Profiles); empty: the one of the view')]
    property Assistant: string read GetAssistant;

    [YamlNode('AttachmentField', 'A blob field of the record sent as a document')]
    property AttachmentField: string read GetAttachmentField;

    [YamlNode('AttachmentFileNameField', 'The field with the file name of the document (its extension tells the kind); empty: the kind is read from the content')]
    property AttachmentFileNameField: string read GetAttachmentFileNameField;

    [YamlNode('Tag', 'A label of the request for the actions and the register of the replies (record values with {FieldName})')]
    property Tag: string read GetTag;

    [YamlNode('ReferenceId', 'The record the request is about, for the actions and the register of the replies (record values with {FieldName})')]
    property ReferenceId: string read GetReferenceId;

    [YamlNode('ContinueConversation', False, 'Go on in the open conversation instead of starting a new one')]
    property ContinueConversation: Boolean read GetContinueConversation;

    [YamlNode('Model', 'The model, by its name in HelpChat/Models; empty: the assistant''s default')]
    property Model: string read GetModel;
  end;

implementation

uses
  System.SysUtils,
  EF.Sys,
  EF.Localization,
  Kitto.Store,
  Kitto.Web.Response,
  Kitto.Html.Response,
  Kitto.Html.Controller,
  Kitto.Web.Handler.Chat;

const
  DEFAULT_FILE_NAME = 'document';

{ TKXAskAssistantToolController }

class function TKXAskAssistantToolController.GetDefaultImageName: string;
begin
  Result := 'help';
end;

function TKXAskAssistantToolController.GetQuestion: string;
begin
  Result := Config.GetString('Question');
end;

function TKXAskAssistantToolController.GetInstructions: string;
begin
  Result := Config.GetString('Instructions');
end;

function TKXAskAssistantToolController.GetRequiredAction: string;
begin
  Result := Config.GetString('RequiredAction');
end;

function TKXAskAssistantToolController.GetAssistant: string;
begin
  Result := Config.GetString('Assistant');
end;

function TKXAskAssistantToolController.GetTag: string;
begin
  Result := Config.GetString('Tag');
end;

function TKXAskAssistantToolController.GetReferenceId: string;
begin
  Result := Config.GetString('ReferenceId');
end;

function TKXAskAssistantToolController.GetAttachmentField: string;
begin
  Result := Config.GetString('AttachmentField');
end;

function TKXAskAssistantToolController.GetAttachmentFileNameField: string;
begin
  Result := Config.GetString('AttachmentFileNameField');
end;

function TKXAskAssistantToolController.GetContinueConversation: Boolean;
begin
  Result := Config.GetBoolean('ContinueConversation', False);
end;

function TKXAskAssistantToolController.GetModel: string;
begin
  Result := Config.GetString('Model');
end;

function TKXAskAssistantToolController.BuildQuestion(const ARecord: TKViewTableRecord): string;
begin
  Result := ExpandServerRecordValues(_(Question));
end;

function TKXAskAssistantToolController.BuildInstructions(const ARecord: TKViewTableRecord): string;
begin
  Result := ExpandServerRecordValues(Instructions);
end;

function TKXAskAssistantToolController.BuildTag(const ARecord: TKViewTableRecord): string;
begin
  Result := ExpandServerRecordValues(Tag);
end;

function TKXAskAssistantToolController.BuildReferenceId(const ARecord: TKViewTableRecord): string;
begin
  Result := ExpandServerRecordValues(ReferenceId);
end;

function TKXAskAssistantToolController.BuildFiles(const ARecord: TKViewTableRecord): TArray<TKXChatServerFile>;
var
  LField: TKField;
  LFileName: string;
  LData: TBytes;
begin
  Result := nil;
  if (AttachmentField = '') or not Assigned(ARecord) then
    Exit;
  LField := ARecord.FindField(AttachmentField);
  if not Assigned(LField) then
    raise Exception.CreateFmt('AskAssistant: the record has no field %s.', [AttachmentField]);
  if LField.IsNull then
    Exit;
  LData := LField.AsBytes;
  if Length(LData) = 0 then
    Exit;
  LFileName := '';
  if AttachmentFileNameField <> '' then
    LFileName := Trim(ARecord.FieldByName(AttachmentFileNameField).AsString);
  // No name: the content tells the kind (a picture, a PDF).
  if LFileName = '' then
    LFileName := DEFAULT_FILE_NAME + '.' + GetDataType(LData, 'pdf');
  Result := [TKXChatServerFile.Create(LFileName, LData)];
end;

function TKXAskAssistantToolController.BuildRequest(const ARecord: TKViewTableRecord): TKXChatAppRequest;
begin
  Result := Default(TKXChatAppRequest);
  Result.Question := BuildQuestion(ARecord);
  Result.Instructions := BuildInstructions(ARecord);
  Result.Files := BuildFiles(ARecord);
  Result.RequiredAction := RequiredAction;
  Result.Profile := Assistant;
  Result.Tag := BuildTag(ARecord);
  Result.ReferenceId := BuildReferenceId(ARecord);
  Result.Model := Model;
  Result.ContinueConversation := ContinueConversation;
  if Assigned(View) then
    Result.ViewName := View.PersistentName;
end;

procedure TKXAskAssistantToolController.ExecuteTool;
var
  LRecord: TKViewTableRecord;
  LHtml: string;
begin
  inherited;
  LRecord := ServerRecord;
  if RequireSelection and not Assigned(LRecord) then
  begin
    ShowError(_('No record selected.'));
    Exit;
  end;
  try
    LHtml := KXChatAskFromApplication(BuildRequest(LRecord));
  except
    on E: EKXChatAppRequest do
    begin
      ShowError(E.Message);
      Exit;
    end;
  end;
  // Added to the page like the answer of any tool: kxchat.js reads it and
  // opens the chat on the reply.
  TKWebResponse.Current.SetCustomHeader('HX-Retarget', 'body');
  TKWebResponse.Current.SetCustomHeader('HX-Reswap', 'beforeend');
  TKXWebResponse.Current.SendFragment(LHtml);
end;

initialization
  TKXControllerRegistry.Instance.RegisterClass('AskAssistant', TKXAskAssistantToolController);

finalization
  TKXControllerRegistry.Instance.UnregisterClass('AskAssistant');

end.
