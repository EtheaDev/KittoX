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
///  KittoX Form controller — renders a modal form dialog for CRUD operations.
///  Processes layout YAML to build form fields (text, number, date, checkbox,
///  reference selects), grouped in rows and fieldsets.
///  Phase 2a: All simple editors + reference <select> for all FK fields.
/// </summary>
unit Kitto.Html.Form;

{$I Kitto.Defines.inc}

interface

uses
  System.SysUtils,
  EF.Tree,
  EF.YAML.Attributes,
  Kitto.Metadata.Types,
  Kitto.Html.DataPanel,
  Kitto.Html.Controller,
  Kitto.Metadata.DataView,
  Kitto.Metadata.Views,
  Kitto.Store;

const
  DEFAULT_DETAIL_PANEL_HEIGHT = 200;
  DEFAULT_DETAIL_STYLE = 'Tabs';

type
  /// <summary>
  ///  CRUD form controller. Builds the form fields from the Form layout
  ///  (text/number/date/checkbox editors, reference selects and large-reference
  ///  lookups, picture and file editors), grouped in rows, fieldsets and tabs,
  ///  and renders master-detail tables (Tabs, Bottom or Popup style). Drives
  ///  the add/edit/view/dup operations. Modal dialog on its own; hosted in a
  ///  region of a List (EastController: Form) it is the presenter of the
  ///  current record: the List keeps it on the selected row, in view mode,
  ///  and Edit/Save happen in place (see KittoX_KideXPreview.md sez. 20).
  /// </summary>
  {$RTTI EXPLICIT PROPERTIES([vcPublic])}
  TKXFormPanelController = class(TKXDataPanelLeafController)
  strict private
  const
    // Default scale factors (configurable via Config/Defaults/Layout/Char_Width_Factor|Char_Height_Factor).
    // Kitto1 used narrower glyphs and tighter line heights; override < 1.0 to match Kitto1 look.
    DEFAULT_CHAR_WIDTH_FACTOR = 1.0;
    DEFAULT_CHAR_HEIGHT_FACTOR = 1.0;
    // Default layout width limits (configurable via Config/Defaults/Layout)
    LAYOUT_MEMOWIDTH = 60;
    LAYOUT_MAXFIELDWIDTH = 60;
    LAYOUT_MINFIELDWIDTH = 5;
    // Default label width in pixels (configurable via Config/Defaults/FormPanel/LabelWidth)
    FORM_LABELWIDTH = 120;
    // Default required label template and label separator
    DEFAULT_REQUIREDLABELTEMPLATE = '<b>{label}*</b>';
    DEFAULT_LABELSEPARATOR = ': ';
    // Threshold for rendering a string field as textarea (same as Kitto1)
    MULTILINE_EDIT_THRESHOLD = 200;
  strict private
    FOperation: string;
    FLabelWidth: Integer;
    FLabelAlign: string;
    FLabelSeparator: string;
    FRequiredLabelTemplate: string;
    FViewName: string;
    FRecord: TKViewTableRecord;
    FIsViewMode: Boolean;
    FMemoWidth: Integer;
    FMaxFieldWidth: Integer;
    FMinFieldWidth: Integer;
    FCharWidthFactor: Double;
    FCharHeightFactor: Double;
    FFKFieldName: string;

    function RenderEditor(AViewField: TKViewField;
      ALayoutNode: TEFNode): string;
    procedure RenderPictureEditor(SB: TStringBuilder;
      AViewField: TKViewField; const AFieldName: string);
    procedure RenderFileEditor(SB: TStringBuilder;
      AViewField: TKViewField; const AFieldName: string);
    function GetRecordKeyString: string;
    // True for the operations that create a record: add and dup.
    function IsInsertOperation: Boolean;
    function RenderReferenceSelect(AViewField: TKViewField): string;
    function RenderLargeReferenceEditor(AViewField: TKViewField;
      AInputName, AInputId: string; AIsReadOnly, AIsRequired: Boolean;
      AWidthStyle: string): string;
    function RenderLayoutNode(ANode: TEFNode;
      AViewTable: TKViewTable): string;
    // Editors for every visible field of a form without a layout file,
    // in field order. A FileNameField companion is left out: the file
    // editor of its blob shows it.
    function RenderAutoFields(AViewTable: TKViewTable): string;
    function RenderTabbedLayout(ALayout: TKLayout;
      AViewTable: TKViewTable; AIncludeDetails: Boolean): string;
    function RenderBottomDetails(AViewTable: TKViewTable;
      AHeight: Integer): string;
    function RenderFormButtons: string;
    function RenderFormToolViews: string;
    /// <summary>Wraps the form body in the regions declared under BorderPanel
    /// (NorthView, SouthView, WestView, EastView), or returns it as it is when
    /// there are none.</summary>
    function RenderBorderRegions(const ABodyHtml: string): string;
    function RenderPopupDetailButtons(AViewTable: TKViewTable;
      AHeight: Integer): string;
    function GetFieldValue(AField: TKViewTableField;
      AViewField: TKViewField): string;
    function GetCloneButton: Boolean;
    function GetKeepOpenAfterOperation: Boolean;
    function GetHideLabels: Boolean;
    function GetFilterExpression: string;
    function GetFormLabelWidth: Integer;
    function GetExtraHeight: Integer;
    function GetBorderPanel: string;
    function GetPopupWindow: string;
    function GetLayoutName: string;
    function FindFormLayout(AViewTable: TKViewTable): TKLayout;
  strict protected
    function GetDefaultIsModal: Boolean; override;
    function GetPanelCssClass: string; override;
    procedure DoDisplay; override;
    function RenderContent: string; override;
  public
    [YamlNode('Operation', 'edit', 'Form operation mode (add/edit/view/dup)')]
    [YamlEnumType(TypeInfo(TKFormOperation))]
    property Operation: string read FOperation write FOperation;
    [YamlNode('CloneButton', 'False', 'Show a Clone button that duplicates the current record')]
    property CloneButton: Boolean read GetCloneButton;
    [YamlNode('KeepOpenAfterOperation', 'False', 'Keep the form open after Save instead of closing it')]
    property KeepOpenAfterOperation: Boolean read GetKeepOpenAfterOperation;
    [YamlNode('HideLabels', 'False', 'Hide field labels in the form layout')]
    property HideLabels: Boolean read GetHideLabels;
    [YamlNode('FilterExpression', 'SQL expression restricting which records the form can load/edit')]
    property FilterExpression: string read GetFilterExpression;
    [YamlNode('LabelWidth', 'Field label width in pixels for this form')]
    property FormLabelWidth: Integer read GetFormLabelWidth;
    [YamlNode('ExtraHeight', '0', 'Extra height in pixels added to the form dialog')]
    property ExtraHeight: Integer read GetExtraHeight;
    /// <summary>RTTI carrier for a BorderPanel node wrapping the form (regions
    /// around it). Read by path.</summary>
    [YamlNode('BorderPanel', 'Optional border regions around the form')]
    property BorderPanel: string read GetBorderPanel;
    /// <summary>RTTI carrier for the PopupWindow node (modal dialog size).</summary>
    [YamlNode('PopupWindow', 'Modal window size for the form (Width/Height)')]
    property PopupWindow: string read GetPopupWindow;
    /// <summary>Name of the form layout to use instead of the view table's
    /// (MainTable/Controller/Form/Layout or the {View}_Form convention). Meant
    /// for a form hosted beside the grid, which usually wants a narrower layout;
    /// the heir of Kitto1's LayoutNamePrefix: Auto, made explicit.</summary>
    [YamlNode('Layout', 'Form layout name overriding the view table''s Form layout')]
    property LayoutName: string read GetLayoutName;
    /// <summary>The record shown/edited by the form.</summary>
    property FormRecord: TKViewTableRecord read FRecord write FRecord;
    /// <summary>When opened from a detail grid, the FK field pre-filled from the master key.</summary>
    property FKFieldName: string read FFKFieldName write FFKFieldName;
    /// <summary>
    ///  Hosted in a region of a List: renders the stable container the client
    ///  swaps the current record's form into, plus the script that selects the
    ///  grid's first row (kxDataPanel.initRecordPanel), so the form and its
    ///  session store always come from the one /form endpoint. The form's own
    ///  regions (NorthController: StatusBar) wrap the container.
    /// </summary>
    function RenderHosted: string; override;
    /// <summary>The form of FormRecord alone (no chrome, no regions): what the
    /// /form endpoint returns for a hosted form (host=1).</summary>
    function RenderHostedRecord: string;
  end;

implementation

uses
  EF.SQL,
  Kitto.AccessControl,
  System.Classes,
  System.StrUtils,
  System.Variants,
  System.Math,
  System.NetEncoding,
  Data.DB,
  EF.Classes,
  EF.Types,
  EF.DB,
  EF.Localization,
  EF.Macros,
  Kitto.Metadata,
  Kitto.Config,
  Kitto.SQL,
  Kitto.Metadata.Models,
  Kitto.Html.Base,
  Kitto.Html.BorderPanel,
  Kitto.Html.Editors,
  Kitto.Html.Tools,
  Kitto.Html.Files,
  Kitto.Html.Utils,
  Kitto.Web.Session;

/// <summary>Returns HTML attributes for client-side field rules
/// (ForceUpperCase, ForceLowerCase, ForceCamelCaps, MinValue, MaxValue, MaxLength).
/// These are applied as oninput/pattern/min/max attributes on the input element.</summary>
function GetFieldRuleAttrs(AViewField: TKViewField): string;
var
  LRules: TKRules;
  I: Integer;
  LRule: TKRule;
begin
  Result := '';
  // ViewField rules take priority; fall back to ModelField rules
  LRules := AViewField.Rules;
  if (LRules.RuleCount = 0) and Assigned(AViewField.ModelField) then
    LRules := AViewField.ModelField.Rules;
  for I := 0 to LRules.RuleCount - 1 do
  begin
    LRule := LRules[I];
    if SameText(LRule.Name, 'ForceUpperCase') then
      Result := Result + ' oninput="this.value=this.value.toUpperCase()" data-case="upper"'
    else if SameText(LRule.Name, 'ForceLowerCase') then
      Result := Result + ' oninput="this.value=this.value.toLowerCase()" data-case="lower"'
    else if SameText(LRule.Name, 'ForceCamelCaps') then
      Result := Result + ' oninput="this.value=this.value.replace(/\b\w/g,function(c){return c.toUpperCase()})" data-case="capitalize"'
    else if SameText(LRule.Name, 'MinValue') and (LRule.AsString <> '') then
      Result := Result + ' min="' + LRule.AsString + '"'
    else if SameText(LRule.Name, 'MaxValue') and (LRule.AsString <> '') then
      Result := Result + ' max="' + LRule.AsString + '"';
    // MaxLength is already handled by RenderTextInput via AMaxLength parameter
  end;
end;

/// <summary>
///  True when a detail of AViewField's table shows this field through its
///  reference back to that table: either as the caption of that reference, or
///  as one of the fields its AutoAddFields declares.
/// </summary>
function IsShownByADetail(AViewField: TKViewField): Boolean;
var
  LModel: TKModel;
  LDetailReference: TKModelDetailReference;
  LBackReference: TKModelField;
  LAutoAddFields: TEFNode;
  I, J: Integer;
begin
  Result := False;
  if not AViewField.HasModelField then
    Exit;
  LModel := AViewField.Table.Model;

  // FindCaptionField, not CaptionField: the latter asserts, and assertions are
  // compiled out of a Release build.
  if AViewField.ModelField = LModel.FindCaptionField then
    Exit(True);

  // The model's detail references, not the view's detail tables: what a detail
  // asks of its master is declared on the model. This only decides whether to
  // notify, where being generous costs one request and being short of it costs
  // an empty column.
  for I := 0 to LModel.DetailReferenceCount - 1 do
  begin
    LDetailReference := LModel.DetailReferences[I];
    // Resolved here rather than through TKModelDetailReference.ReferenceField,
    // which RAISES when it cannot find the back-reference. A malformed
    // DetailReferences node produces an entry that can never resolve, and
    // deciding whether to notify a field is no place to bring the form down.
    LBackReference := LDetailReference.DetailModel.FindReferenceField(LModel);
    if not Assigned(LBackReference) and (LDetailReference.ReferenceFieldName <> '') then
      LBackReference := LDetailReference.DetailModel.FindField(
        LDetailReference.ReferenceFieldName);
    if not Assigned(LBackReference) or not LBackReference.IsReference then
      Continue;
    LAutoAddFields := LBackReference.FindNode('AutoAddFields');
    if not Assigned(LAutoAddFields) then
      Continue;
    for J := 0 to LAutoAddFields.ChildCount - 1 do
      if SameText(LAutoAddFields.Children[J].Name, AViewField.ModelField.FieldName) then
        Exit(True);
  end;
end;

function GetFieldNotifyChange(AViewField: TKViewField): Boolean;
var
  LNode: TEFNode;
begin
  // Explicit YAML opt-in/out wins (view field, fallback to model field).
  LNode := AViewField.FindNode('NotifyChange');
  if not Assigned(LNode) and Assigned(AViewField.ModelField) then
    LNode := AViewField.ModelField.FindNode('NotifyChange');
  if Assigned(LNode) then
    Exit(LNode.AsBoolean);

  // The application can ask for a notification on every field.
  if TKConfig.Instance.Config.GetBoolean('Defaults/AlwaysNotifyChange', False) then
    Exit(True);

  // No explicit setting: detect the dependencies that need the server to be
  // told about the change, as Kitto1 did in IsChangeHandlerNeeded
  // (Kitto.Ext.Editors.pas). Without the handler the server-side cascade never
  // runs and the dependent values are silently left stale - a read-only total
  // fed by an AfterFieldChange rule, for instance, is never computed.

  // Reference fields: their selection commonly cascades into other fields.
  if AViewField.IsReference then
    Exit(True);

  // The following checks read the model field, so they apply only to fields
  // that have one (an expression-only view field has none).
  if AViewField.HasModelField then
  begin
    // Uploads: the change carries the file name.
    if AViewField.FileNameField <> '' then
      Exit(True);
    // Derived fields must be refreshed from the new value.
    if AViewField.DerivedFieldsExist then
      Exit(True);
    // Rules that run on the server can only be applied there.
    if AViewField.HasServerSideRules then
      Exit(True);
    // A field this table's details display through their reference back to it.
    // While this record has no row in the database no select can resolve those,
    // so the server has to be told the value to hand it to
    // TKViewTableRecord.RefreshMasterReferenceValues. Costs one round trip, on
    // those fields alone, and only on a table that has details.
    if (AViewField.Table.DetailTableCount > 0)
        and IsShownByADetail(AViewField) then
      Exit(True);
  end;

  // Fields whose lookup is filtered by this one must be cleared and refiltered.
  Result := Length(AViewField.Table.GetFilterByFields(
    function (AFilterByViewField: TKFilterByViewField): Boolean
    begin
      Result := AFilterByViewField.SourceField = AViewField;
    end)) > 0;
end;

// Resolves whether a Reference field renders as a lookup popup instead of
// the default combo. A per-field IsLarge override (view-field, then
// model-field) wins over the referenced Model's flag, so a single
// Reference can opt out of the popup even when the target Model is IsLarge
// (for example when a LookupFilter restricts the candidate set to a few
// rows that fit better in a dropdown).
function GetReferenceIsLarge(AViewField: TKViewField): Boolean;
var
  LNode: TEFNode;
begin
  LNode := AViewField.FindNode('IsLarge');
  if not Assigned(LNode) and Assigned(AViewField.ModelField) then
    LNode := AViewField.ModelField.FindNode('IsLarge');
  if Assigned(LNode) then
    Exit(LNode.AsBoolean);
  Result := Assigned(AViewField.ModelField)
    and Assigned(AViewField.ModelField.ReferencedModel)
    and AViewField.ModelField.ReferencedModel.IsLarge;
end;

{ TKXFormPanelController }

function TKXFormPanelController.GetDefaultIsModal: Boolean;
begin
  // A dialog on its own; inline when hosted beside the grid.
  Result := not IsHosted;
end;

function TKXFormPanelController.GetLayoutName: string;
begin
  Result := Config.GetExpandedString('Layout', '');
end;

function TKXFormPanelController.FindFormLayout(AViewTable: TKViewTable): TKLayout;
var
  LName: string;
begin
  Result := nil;
  LName := GetLayoutName;
  if (LName <> '') and Assigned(View) then
    Result := View.Catalog.Layouts.FindLayout(LName);
  if not Assigned(Result) and Assigned(AViewTable) then
    Result := AViewTable.FindLayout('Form');
end;

function TKXFormPanelController.RenderHosted: string;
begin
  Result := RenderWithRegions(
    '<div id="kx-record-panel-' + FViewName + '" class="kx-record-body"' +
      ' data-empty-text="' + TNetEncoding.HTML.Encode(_('No record selected.')) + '">' +
      '<div class="kx-record-empty">' + TNetEncoding.HTML.Encode(_('No record selected.')) + '</div>' +
    '</div>' +
    '<script>kxDataPanel.initRecordPanel(''' + FViewName + ''');</script>');
end;

function TKXFormPanelController.RenderHostedRecord: string;
begin
  Result := RenderContent;
end;

function TKXFormPanelController.GetCloneButton: Boolean;
begin
  Result := GetConfigBoolean('CloneButton');
end;

function TKXFormPanelController.GetHideLabels: Boolean;
begin
  Result := GetConfigBoolean('HideLabels');
end;

function TKXFormPanelController.GetFilterExpression: string;
begin
  Result := Config.GetString('FilterExpression');
end;

function TKXFormPanelController.GetFormLabelWidth: Integer;
begin
  Result := Config.GetInteger('LabelWidth', 0);
end;

function TKXFormPanelController.GetExtraHeight: Integer;
begin
  Result := Config.GetInteger('ExtraHeight', 0);
end;

function TKXFormPanelController.GetBorderPanel: string;
begin
  Result := '';
end;

function TKXFormPanelController.GetPopupWindow: string;
begin
  Result := '';
end;

function TKXFormPanelController.GetKeepOpenAfterOperation: Boolean;
begin
  Result := GetConfigBoolean('KeepOpenAfterOperation');
end;

function TKXFormPanelController.GetPanelCssClass: string;
begin
  // Hosted: the region wrapper the host puts around the record panel.
  if IsHosted then
    Result := 'kx-record-panel'
  else
    Result := 'kx-form-panel';
end;

procedure TKXFormPanelController.DoDisplay;
var
  LEditControllerNode: TEFNode;
  LDefaultLayoutNode: TEFNode;
  LFormLayout: TKLayout;
begin
  FOperation := Config.GetExpandedString('Operation', 'edit');
  FIsViewMode := SameText(FOperation, 'view');

  // Read layout defaults from Config/Defaults/Layout (same as Kitto1 TKExtLayoutDefaults.Init)
  LDefaultLayoutNode := TKConfig.Instance.Config.FindNode('Defaults/Layout');
  if Assigned(LDefaultLayoutNode) then
  begin
    FMemoWidth := LDefaultLayoutNode.GetInteger('MemoWidth', LAYOUT_MEMOWIDTH);
    FMaxFieldWidth := LDefaultLayoutNode.GetInteger('MaxFieldWidth', LAYOUT_MAXFIELDWIDTH);
    FMinFieldWidth := LDefaultLayoutNode.GetInteger('MinFieldWidth', LAYOUT_MINFIELDWIDTH);
    FRequiredLabelTemplate := LDefaultLayoutNode.GetString('RequiredLabelTemplate', DEFAULT_REQUIREDLABELTEMPLATE);
    FLabelSeparator := LDefaultLayoutNode.GetString('LabelSeparator', DEFAULT_LABELSEPARATOR);
    FCharWidthFactor := LDefaultLayoutNode.GetFloat('Char_Width_Factor', DEFAULT_CHAR_WIDTH_FACTOR);
    FCharHeightFactor := LDefaultLayoutNode.GetFloat('Char_Height_Factor', DEFAULT_CHAR_HEIGHT_FACTOR);
  end
  else
  begin
    FMemoWidth := LAYOUT_MEMOWIDTH;
    FMaxFieldWidth := LAYOUT_MAXFIELDWIDTH;
    FMinFieldWidth := LAYOUT_MINFIELDWIDTH;
    FRequiredLabelTemplate := DEFAULT_REQUIREDLABELTEMPLATE;
    FLabelSeparator := DEFAULT_LABELSEPARATOR;
    FCharWidthFactor := DEFAULT_CHAR_WIDTH_FACTOR;
    FCharHeightFactor := DEFAULT_CHAR_HEIGHT_FACTOR;
  end;

  // LabelWidth: global default from Config.yaml, overridable per-view via EditController/LabelWidth
  // (same as Kitto1: Session.Config.Config.GetInteger('Defaults/FormPanel/LabelWidth', FORM_LABELWIDTH))
  FLabelWidth := TKConfig.Instance.Config.GetInteger('Defaults/FormPanel/LabelWidth', FORM_LABELWIDTH);

  // Read EditController config from ViewTable
  if Assigned(ViewTable) then
  begin
    LEditControllerNode := ViewTable.FindNode('EditController');
    if Assigned(LEditControllerNode) then
    begin
      // Override width/height from EditController if not already set in Config
      if Config.GetInteger('Width', 0) = 0 then
        Config.SetInteger('Width', LEditControllerNode.GetInteger('Width', 0));
      if Config.GetInteger('Height', 0) = 0 then
        Config.SetInteger('Height', LEditControllerNode.GetInteger('Height', 0));
      FLabelWidth := LEditControllerNode.GetInteger('LabelWidth', FLabelWidth);
      // Copy CloneButton / KeepOpenAfterOperation from EditController to Config.
      // In Kitto YAML, a node present with empty value (e.g. "CloneButton:") means True.
      if not Config.HasChild('CloneButton') and Assigned(LEditControllerNode.FindNode('CloneButton')) then
        Config.SetBoolean('CloneButton', LEditControllerNode.GetString('CloneButton', 'True') <> 'False');
      if not Config.HasChild('KeepOpenAfterOperation') and Assigned(LEditControllerNode.FindNode('KeepOpenAfterOperation')) then
        Config.SetBoolean('KeepOpenAfterOperation', LEditControllerNode.GetString('KeepOpenAfterOperation', 'True') <> 'False');
    end;
    // LabelAlign/LabelWidth logic matching Kitto1:
    // Kitto.Ext.Form.pas InitFlags sets FLabelAlign default,
    // then Kitto.Ext.Editors.pas InitLabelAlignAndWidth overrides from layout file.
    // Priority: Layout file > EditController > mobile detection > default ('right')
    LFormLayout := FindFormLayout(ViewTable);
    if Assigned(LFormLayout) then
    begin
      FLabelAlign := LFormLayout.GetString('LabelAlign', 'top');
      FLabelWidth := LFormLayout.GetInteger('LabelWidth', FLabelWidth);
    end
    else if Assigned(LEditControllerNode) and Assigned(LEditControllerNode.FindNode('LabelAlign')) then
      FLabelAlign := LEditControllerNode.GetString('LabelAlign')
    else if TKWebSession.Current.IsMobileBrowser then
      FLabelAlign := 'top'
    else
      FLabelAlign := 'right';
  end
  else
  begin
    FLabelAlign := 'right';
  end;

  // Bottom detail style: grow dialog height to fit the detail panel.
  // GetExtraHeight which added DetailPanelHeight + 120.
  // Must be before inherited (which reads Config Height into FHeight).
  if Assigned(ViewTable) and (ViewTable.DetailTableCount > 0) and
     SameText(ViewTable.GetString('DetailTables/Controller/Style', DEFAULT_DETAIL_STYLE), 'Bottom') then
  begin
    var LBaseHeight := Config.GetInteger('Height', 0);
    // If no explicit height, use Defaults/Window/Height as base for the master area
    if LBaseHeight = 0 then
      LBaseHeight := TKConfig.Instance.Config.GetInteger('Defaults/Window/Height', 400);
    var LDetailPanelHeight := ViewTable.GetInteger('DetailTables/Controller/Height',
      ViewTable.GetInteger('DetailTables/Controller/Style/Height', DEFAULT_DETAIL_PANEL_HEIGHT));
    Config.SetInteger('Height', LBaseHeight + LDetailPanelHeight + 80);
  end;

  if Assigned(View) then
    FViewName := View.PersistentName;

  inherited;

  // Hosted beside the grid the form never closes: the List decides what it
  // shows.
  if IsHosted then
    AllowClose := False;

  // Set title based on operation (must be after inherited to override
  // TKXPanelControllerBase.DoDisplay which sets Title from View.DisplayLabel)
  if Assigned(ViewTable) then
  begin
    if SameText(FOperation, 'add') then
      Title := Format(_('Add %s'), [_(ViewTable.DisplayLabel)])
    else if SameText(FOperation, 'edit') then
      Title := Format(_('Edit %s'), [_(ViewTable.DisplayLabel)])
    else if SameText(FOperation, 'view') then
      Title := Format(_('View %s'), [_(ViewTable.DisplayLabel)])
    else if SameText(FOperation, 'dup') then
      Title := Format(_('Duplicate %s'), [_(ViewTable.DisplayLabel)]);
  end;
end;

function TKXFormPanelController.GetFieldValue(AField: TKViewTableField;
  AViewField: TKViewField): string;
begin
  Result := '';
  if not Assigned(AField) then
    Exit;

  try
    if AField.IsNull then
      Exit;
    // Date and time travel to the field in fixed formats (ISO date, hh:nn):
    // the field shows them in the session formats. JSFormatSettings, so that
    // a user time separator never ends up in the value.
    if AViewField.DataType is TEFDateDataType then
      Result := FormatDateTime('yyyy-mm-dd', AField.AsDateTime, TKConfig.JSFormatSettings)
    else if AViewField.DataType is TEFTimeDataType then
      Result := FormatDateTime('hh:nn', AField.AsDateTime, TKConfig.JSFormatSettings)
    else if AViewField.DataType is TEFDateTimeDataType then
      Result := FormatDateTime('yyyy-mm-dd', AField.AsDateTime, TKConfig.JSFormatSettings) // date part
    else if AViewField.DataType is TEFBooleanDataType then
      Result := IfThen(AField.AsBoolean, 'true', 'false')
    else if AViewField.DataType is TEFCurrencyDataType then
    begin
      // Format with user decimal separator, no thousand separator, with symbol
      var LEditFmt := TKWebSession.CurrentFormatSettings;
      LEditFmt.ThousandSeparator := #0;
      Result := FormatFloat('0.' + DupeString('0',
        LEditFmt.CurrencyDecimals), AField.AsCurrency, LEditFmt);
      if LEditFmt.CurrencyString <> '' then
        Result := LEditFmt.CurrencyString + ' ' + Result;
    end
    else
      Result := AField.AsString;
  except
    Result := '';
  end;
end;

function TKXFormPanelController.IsInsertOperation: Boolean;
begin
  Result := SameText(FOperation, 'add') or SameText(FOperation, 'dup');
end;

function TKXFormPanelController.GetRecordKeyString: string;
var
  I: Integer;
  LField: TKViewField;
  LRecordField: TKViewTableField;
  SB: TStringBuilder;
begin
  Result := '';
  if not Assigned(FRecord) or not Assigned(View) or not (View is TKDataView) then
    Exit;
  SB := TStringBuilder.Create;
  try
    for I := 0 to TKDataView(View).MainTable.FieldCount - 1 do
    begin
      LField := TKDataView(View).MainTable.Fields[I];
      if LField.IsKey then
      begin
        LRecordField := FRecord.FindField(LField.AliasedName);
        if Assigned(LRecordField) then
        begin
          if SB.Length > 0 then
            SB.Append('&');
          SB.Append(TNetEncoding.URL.Encode(LField.AliasedName));
          SB.Append('=');
          SB.Append(TNetEncoding.URL.Encode(LRecordField.AsString));
        end;
      end;
    end;
    Result := SB.ToString;
  finally
    SB.Free;
  end;
end;

procedure TKXFormPanelController.RenderPictureEditor(SB: TStringBuilder;
  AViewField: TKViewField; const AFieldName: string);
var
  LThumbW, LThumbH: Integer;
  LHasImage: Boolean;
  LRecordField: TKViewTableField;
  LUploadIcon, LDownloadIcon, LClearIcon, LPreviewIcon: string;
  LPreviewTitle: string;
begin
  LThumbW := AViewField.GetInteger('IsPicture/Thumbnail/Width', 150);
  LThumbH := AViewField.GetInteger('IsPicture/Thumbnail/Height', 150);

  LRecordField := nil;
  if Assigned(FRecord) then
    LRecordField := FRecord.FindField(AFieldName);
  LHasImage := Assigned(LRecordField) and not LRecordField.IsNull;

  LUploadIcon := GetIconHTML('upload');
  LDownloadIcon := GetIconHTML('download');
  LClearIcon := GetIconHTML('clear');
  LPreviewIcon := GetIconHTML('search');
  LPreviewTitle := AViewField.DisplayLabel_Form;
  if LPreviewTitle = '' then
    LPreviewTitle := AViewField.DisplayLabel;

  SB.Append('<div class="kx-picture-editor" id="kx-pic-')
    .Append(FViewName).Append('-').Append(AFieldName).Append('">');

  // Preview area
  SB.Append('<div class="kx-picture-preview" style="width:')
    .Append(IntToStr(LThumbW)).Append('px;height:')
    .Append(IntToStr(LThumbH)).Append('px">');
  SB.Append('<img id="kx-pic-img-').Append(FViewName).Append('-').Append(AFieldName).Append('"');
  if LHasImage then
    SB.Append(' src="kx/view/').Append(FViewName).Append('/blob/')
      .Append(AFieldName).Append('?key=')
      .Append(TNetEncoding.URL.Encode(GetRecordKeyString)).Append('"')
  else
    SB.Append(' style="display:none"');
  SB.Append(' />');
  SB.Append('</div>');

  // Buttons (hidden in view mode)
  if not FIsViewMode then
  begin
    SB.Append('<div class="kx-picture-buttons">');
    // Upload button
    SB.Append('<button type="button" class="kx-toolbar-btn" title="')
      .Append(TNetEncoding.HTML.Encode(_('Upload')))
      .Append('" onclick="kxForm.uploadPicture(''')
      .Append(FViewName).Append(''',''').Append(AFieldName).Append(''')">');
    SB.Append(LUploadIcon).Append('</button>');
    // Download button
    SB.Append('<button type="button" class="kx-toolbar-btn" title="')
      .Append(TNetEncoding.HTML.Encode(_('Download')))
      .Append('" onclick="kxForm.downloadPicture(''')
      .Append(FViewName).Append(''',''').Append(AFieldName).Append(''')"');
    if not LHasImage then SB.Append(' disabled');
    SB.Append('>');
    SB.Append(LDownloadIcon).Append('</button>');
    // Clear button
    SB.Append('<button type="button" class="kx-toolbar-btn" title="')
      .Append(TNetEncoding.HTML.Encode(_('Clear')))
      .Append('" onclick="kxForm.clearPicture(''')
      .Append(FViewName).Append(''',''').Append(AFieldName).Append(''')"');
    if not LHasImage then SB.Append(' disabled');
    SB.Append('>');
    SB.Append(LClearIcon).Append('</button>');
    // Preview button
    SB.Append('<button type="button" class="kx-toolbar-btn" title="')
      .Append(TNetEncoding.HTML.Encode(_('Preview')))
      .Append('" onclick="kxForm.previewPicture(''')
      .Append(FViewName).Append(''',''').Append(AFieldName).Append(''',''')
      .Append(ReplaceStr(LPreviewTitle, '''', '\''')).Append(''')"');
    if not LHasImage then SB.Append(' disabled');
    SB.Append('>');
    SB.Append(LPreviewIcon).Append('</button>');
    SB.Append('</div>');
  end
  else if LHasImage then
  begin
    // View mode: Download + Preview buttons if there's an image
    SB.Append('<div class="kx-picture-buttons">');
    SB.Append('<button type="button" class="kx-toolbar-btn" title="')
      .Append(TNetEncoding.HTML.Encode(_('Download')))
      .Append('" onclick="kxForm.downloadPicture(''')
      .Append(FViewName).Append(''',''').Append(AFieldName).Append(''')">');
    SB.Append(LDownloadIcon).Append('</button>');
    SB.Append('<button type="button" class="kx-toolbar-btn" title="')
      .Append(TNetEncoding.HTML.Encode(_('Preview')))
      .Append('" onclick="kxForm.previewPicture(''')
      .Append(FViewName).Append(''',''').Append(AFieldName).Append(''',''')
      .Append(ReplaceStr(LPreviewTitle, '''', '\''')).Append(''')">');
    SB.Append(LPreviewIcon).Append('</button>');
    SB.Append('</div>');
  end;

  // Hidden file input + clear flag
  SB.Append('<input type="file" id="kx-pic-file-').Append(FViewName).Append('-').Append(AFieldName)
    .Append('" name="').Append(TNetEncoding.HTML.Encode(AFieldName))
    .Append('" accept="image/*" style="display:none"')
    .Append(' onchange="kxForm.onPictureSelected(''').Append(FViewName).Append(''',''')
    .Append(AFieldName).Append(''')" />');
  SB.Append('<input type="hidden" name="').Append(TNetEncoding.HTML.Encode(AFieldName))
    .Append('__clear" id="kx-pic-clear-').Append(FViewName).Append('-').Append(AFieldName)
    .Append('" value="" />');

  SB.Append('</div>');
end;

procedure TKXFormPanelController.RenderFileEditor(SB: TStringBuilder;
  AViewField: TKViewField; const AFieldName: string);
var
  LFileNameField: string;
  LFileName: string;
  LHasFile: Boolean;
  LPreviewWindow: Boolean;
  LPreviewW, LPreviewH: Integer;
  LIsReadOnly: Boolean;
  LRecordField, LFileNameRecordField: TKViewTableField;
  LUploadIcon, LDownloadIcon, LClearIcon, LPreviewIcon: string;
  LCharWidth, LEffWidth: Integer;
  LPreviewTitle: string;
begin
  LFileNameField := AViewField.FileNameField;
  LPreviewWindow := AViewField.GetBoolean('PreviewWindow', False);
  LPreviewW := AViewField.GetInteger('PreviewWindow/Width', 600);
  LPreviewH := AViewField.GetInteger('PreviewWindow/Height', 400);
  LIsReadOnly := FIsViewMode or AViewField.IsReadOnly
    or (IsInsertOperation and not AViewField.CanInsert)
    or ((not IsInsertOperation) and not AViewField.CanUpdate)
    or not AViewField.IsWriteGranted(IsInsertOperation);
  // Preview window title: field's form display label (same as Kitto1 AViewField.DisplayLabel_Form)
  LPreviewTitle := AViewField.DisplayLabel_Form;
  if LPreviewTitle = '' then
    LPreviewTitle := AViewField.DisplayLabel;

  LHasFile := False;
  LFileName := '';
  if Assigned(FRecord) then
  begin
    if LFileNameField <> '' then
    begin
      LFileNameRecordField := FRecord.FindField(LFileNameField);
      if Assigned(LFileNameRecordField) and not LFileNameRecordField.IsNull then
      begin
        LFileName := LFileNameRecordField.AsString;
        LHasFile := LFileName <> '';
      end;
    end;
    if not LHasFile then
    begin
      LRecordField := FRecord.FindField(AFieldName);
      if Assigned(LRecordField) and not LRecordField.IsNull then
      begin
        LHasFile := True;
        // For FileReference the DB field stores the stored filename; use it as display
        // only if no companion field provided the display name.
        if (AViewField.DataType is TKFileReferenceDataType) and (LFileName = '') then
          LFileName := LRecordField.AsString;
      end;
    end;
  end;

  // Width: same calculation as RenderEditor — respect the field's CharWidth/DisplayWidth from YAML.
  // The outer container gets the total field width; inside, the input takes flex:1 and the
  // buttons take their natural size (flex-shrink:0), so the input fills remaining space.
  LCharWidth := AViewField.DisplayWidth;
  if LCharWidth = 0 then
    LCharWidth := Min(IfThen(AViewField.Size = 0, FMemoWidth, AViewField.Size), FMaxFieldWidth);
  LCharWidth := Max(LCharWidth, FMinFieldWidth);
  LEffWidth := Round(LCharWidth * FCharWidthFactor);

  LUploadIcon := GetIconHTML('upload');
  LDownloadIcon := GetIconHTML('download');
  LClearIcon := GetIconHTML('clear');
  LPreviewIcon := GetIconHTML('search');

  // Outer container: width sized like any other field (buttons share this space)
  SB.Append('<div class="kx-file-editor" id="kx-file-')
    .Append(FViewName).Append('-').Append(AFieldName).Append('"')
    .Append(' style="width:').Append(IntToStr(LEffWidth + INPUT_EXTRA_CHS)).Append('ch">');

  // Read-only filename display input — flex:1 fills remaining width after buttons
  SB.Append('<input type="text" class="kx-form-input kx-file-name-display"')
    .Append(' id="kx-file-name-').Append(FViewName).Append('-').Append(AFieldName).Append('"')
    .Append(' value="').Append(TNetEncoding.HTML.Encode(LFileName)).Append('"')
    .Append(' readonly />');

  // Button bar
  SB.Append('<div class="kx-file-buttons">');

  if not LIsReadOnly then
  begin
    // Upload button — extra class kx-file-upload-btn used by JS to skip disabling
    SB.Append('<button type="button" class="kx-toolbar-btn kx-file-upload-btn" title="')
      .Append(TNetEncoding.HTML.Encode(_('Upload')))
      .Append('" onclick="kxForm.uploadFile(''')
      .Append(FViewName).Append(''',''').Append(AFieldName).Append(''')">');
    SB.Append(LUploadIcon).Append('</button>');
  end;

  // Download button (always visible, disabled when no file)
  SB.Append('<button type="button" class="kx-toolbar-btn" title="')
    .Append(TNetEncoding.HTML.Encode(_('Download')))
    .Append('" onclick="kxForm.downloadFile(''')
    .Append(FViewName).Append(''',''').Append(AFieldName).Append(''')"');
  if not LHasFile then SB.Append(' disabled');
  SB.Append('>');
  SB.Append(LDownloadIcon).Append('</button>');

  if not LIsReadOnly then
  begin
    // Clear button
    SB.Append('<button type="button" class="kx-toolbar-btn" title="')
      .Append(TNetEncoding.HTML.Encode(_('Clear')))
      .Append('" onclick="kxForm.clearFile(''')
      .Append(FViewName).Append(''',''').Append(AFieldName).Append(''')"');
    if not LHasFile then SB.Append(' disabled');
    SB.Append('>');
    SB.Append(LClearIcon).Append('</button>');
  end;

  if LPreviewWindow then
  begin
    // Preview button — passes field display label as 5th param for the dialog title
    SB.Append('<button type="button" class="kx-toolbar-btn" title="')
      .Append(TNetEncoding.HTML.Encode(_('Preview')))
      .Append('" onclick="kxForm.previewFile(''')
      .Append(FViewName).Append(''',''').Append(AFieldName).Append(''',')
      .Append(IntToStr(LPreviewW)).Append(',').Append(IntToStr(LPreviewH)).Append(',''')
      .Append(ReplaceStr(LPreviewTitle, '''', '\''')).Append(''')"');
    if not LHasFile then SB.Append(' disabled');
    SB.Append('>');
    SB.Append(LPreviewIcon).Append('</button>');
  end;

  SB.Append('</div>'); // kx-file-buttons

  // Hidden inputs for form submission (edit mode only)
  if not LIsReadOnly then
  begin
    SB.Append('<input type="file" id="kx-file-input-')
      .Append(FViewName).Append('-').Append(AFieldName)
      .Append('" name="').Append(TNetEncoding.HTML.Encode(AFieldName))
      .Append('" style="display:none"')
      .Append(' onchange="kxForm.onFileSelected(''').Append(FViewName).Append(''',''')
      .Append(AFieldName).Append(''',''')
      .Append(TNetEncoding.HTML.Encode(LFileNameField)).Append(''')" />');
    SB.Append('<input type="hidden" name="').Append(TNetEncoding.HTML.Encode(AFieldName))
      .Append('__clear" id="kx-file-clear-').Append(FViewName).Append('-').Append(AFieldName)
      .Append('" value="" />');
    // Temp: stores the GUID filename of the AJAX-uploaded file pending save
    SB.Append('<input type="hidden" name="').Append(TNetEncoding.HTML.Encode(AFieldName))
      .Append('__temp" id="kx-file-temp-').Append(FViewName).Append('-').Append(AFieldName)
      .Append('" value="" />');
    // Hidden companion field: carries original filename in the POST so the server
    // can update the FileNameField string column via the regular field update loop.
    if LFileNameField <> '' then
      SB.Append('<input type="hidden" name="').Append(TNetEncoding.HTML.Encode(LFileNameField))
        .Append('" id="kx-file-name-field-').Append(FViewName).Append('-').Append(AFieldName)
        .Append('" value="').Append(TNetEncoding.HTML.Encode(LFileName)).Append('" />');
  end;

  SB.Append('</div>'); // kx-file-editor
end;

function TKXFormPanelController.RenderReferenceSelect(
  AViewField: TKViewField): string;
var
  LDBConnection: TEFDBConnection;
  LDBQuery: TEFDBQuery;
  LSQLBuilder: TKSQLBuilder;
  LKeyValue, LCaptionValue, LCurrentKeyValue: string;
  LRecordField: TKViewTableField;
  LModelField: TKModelField;
  LEmptyRecord: TKViewTableRecord;
  LStore: TKViewTableStore;
  SB: TStringBuilder;
begin
  LModelField := AViewField.ModelField;
  if not Assigned(LModelField) or not LModelField.IsReference then
  begin
    Result := '<option value="">--</option>';
    Exit;
  end;

  // Get current FK value to pre-select
  // For reference fields, the FK value is stored under the sub-field name
  // (e.g. PHASE_ID), not the reference name (PHASE).
  LCurrentKeyValue := '';
  if Assigned(FRecord) then
  begin
    LRecordField := FRecord.FindField(AViewField.FieldNamesForUpdate);
    if Assigned(LRecordField) and not LRecordField.IsNull then
      LCurrentKeyValue := LRecordField.AsString;
  end;

  // Create a temporary store+record for BuildLookupSelectStatement
  // (it needs a record for expression expansion)
  LStore := ViewTable.CreateStore;
  try
    if Assigned(FRecord) then
      LEmptyRecord := FRecord
    else if LStore.RecordCount > 0 then
      LEmptyRecord := LStore.Records[0]
    else
    begin
      LEmptyRecord := LStore.Records.AppendAndInitialize;
    end;

    LDBConnection := TKConfig.DatabaseFor(ViewTable.DatabaseName);
    LDBQuery := LDBConnection.CreateDBQuery;
    try
      LSQLBuilder := TKSQLBuilder.Create;
      try
        LSQLBuilder.BuildLookupSelectStatement(AViewField, LDBQuery, '', LEmptyRecord);
      finally
        FreeAndNil(LSQLBuilder);
      end;

      LDBQuery.Open;
      try
        SB := TStringBuilder.Create;
          try
            SB.Append('<option value="">--</option>');
            var LFound := False;
            while not LDBQuery.DataSet.Eof do
            begin
              // First field(s) = key, last field = caption (if distinct from key)
              LKeyValue := TKSQLBuilder.GetLookupKeyValue(AViewField, LDBQuery.DataSet);
              if LDBQuery.DataSet.FieldCount > 1 then
                LCaptionValue := LDBQuery.DataSet.Fields[LDBQuery.DataSet.FieldCount - 1].AsString
              else
                LCaptionValue := LKeyValue;

              SB.Append('<option value="').Append(TNetEncoding.HTML.Encode(LKeyValue)).Append('"');
              if SameText(LKeyValue, LCurrentKeyValue) then
              begin
                SB.Append(' selected');
                LFound := True;
              end;
              SB.Append('>').Append(TNetEncoding.HTML.Encode(LCaptionValue)).Append('</option>');

              LDBQuery.DataSet.Next;
            end;
            // The current value is not among the options the database
            // returned: the row it points at is not there yet, as for a master
            // that has only been confirmed. Emit a selected option for it.
            if (LCurrentKeyValue <> '') and not LFound then
            begin
              // The caption the record already carries: for the reference
              // to its own master, what RefreshMasterReferenceValues took from
              // the master record in memory, and what the detail grid
              // renders.
              LCaptionValue := '';
              if Assigned(FRecord) then
              begin
                var LOwnCaption := FRecord.FindField(AViewField.AliasedName);
                if Assigned(LOwnCaption) and not LOwnCaption.IsNull then
                  LCaptionValue := LOwnCaption.AsString;
              end;
              // Nothing on the record: ask the master record directly,
              // through the detail store that owns this record and not by view
              // name -- the master's store is registered under the MASTER
              // view's name, not this form's.
              if (LCaptionValue = '') and Assigned(FRecord) and Assigned(FRecord.Store) then
              begin
                var LMasterRec := FRecord.Store.MasterRecord;
                if Assigned(LMasterRec) then
                begin
                  var LCaptionField := LMasterRec.ViewTable.Model.FindCaptionField;
                  if Assigned(LCaptionField) and (LCaptionField.Expression = '') then
                  begin
                    var LCapField := LMasterRec.FindField(
                      LMasterRec.ViewTable.ApplyFieldAliasedName(LCaptionField.FieldName));
                    if Assigned(LCapField) and not LCapField.IsNull then
                      LCaptionValue := LCapField.AsString;
                  end;
                end;
              end;
              // Still nothing to say: the key is a poor label, but an empty
              // option would hide that the field does hold a value.
              if LCaptionValue = '' then
                LCaptionValue := LCurrentKeyValue;
              SB.Append('<option value="').Append(TNetEncoding.HTML.Encode(LCurrentKeyValue))
                .Append('" selected>').Append(TNetEncoding.HTML.Encode(LCaptionValue))
                .Append('</option>');
            end;
          Result := SB.ToString;
        finally
          SB.Free;
        end;
      finally
        LDBQuery.Close;
      end;
    finally
      FreeAndNil(LDBQuery);
    end;
  finally
    // Always free the temp lookup store (FRecord belongs to a different store)
    FreeAndNil(LStore);
  end;
end;

/// <summary>
///  Finds the lookup view name for a large reference field, mirroring
///  TKExtLookupField.FindLookupView logic: searches the catalog for a
///  TKDataView with IsLookup=True whose MainTable.Model matches the
///  referenced model. Returns '' if not found.
/// </summary>
function FindLookupViewName(AViewField: TKViewField): string;
var
  LRefModel: TKModel;
  LView: TKView;
begin
  Result := '';
  if not Assigned(AViewField.ModelField) then
    Exit;
  LRefModel := AViewField.ModelField.ReferencedModel;
  if not Assigned(LRefModel) then
    Exit;
  LView := AViewField.Table.View.Catalog.FindObjectByPredicate(
    function(const AObject: TKMetadata): Boolean
    begin
      Result := (AObject is TKDataView) and AObject.GetBoolean('IsLookup')
        and (TKDataView(AObject).MainTable.Model = LRefModel);
    end) as TKView;
  if Assigned(LView) then
    Result := LView.PersistentName;
end;

function TKXFormPanelController.RenderLargeReferenceEditor(
  AViewField: TKViewField; AInputName, AInputId: string;
  AIsReadOnly, AIsRequired: Boolean; AWidthStyle: string): string;
var
  LDBConnection: TEFDBConnection;
  LDBQuery: TEFDBQuery;
  LSQLBuilder: TKSQLBuilder;
  LKeyValue, LCaptionValue, LCurrentKeyValue, LCurrentCaption: string;
  LRecordField: TKViewTableField;
  LStore: TKViewTableStore;
  LEmptyRecord: TKViewTableRecord;
  LOptionsJSON: string;
  LSearchIcon, LClearIcon: string;
  LFieldName: string;
  LLookupViewName: string;
  LRefModel: TKModel;
  LCaptionField: TKModelField;
  LCaptionFieldName: string;
  LHiddenAttrs: string;
  SB: TStringBuilder;

  function JSONEncodeStr(const S: string): string;
  begin
    Result := StringReplace(S, '\', '\\', [rfReplaceAll]);
    Result := StringReplace(Result, '"', '\"', [rfReplaceAll]);
    Result := StringReplace(Result, #13, '\r', [rfReplaceAll]);
    Result := StringReplace(Result, #10, '\n', [rfReplaceAll]);
  end;
begin
  LFieldName := AViewField.AliasedName;

  // Get current FK value
  LCurrentKeyValue := '';
  LCurrentCaption := '';
  if Assigned(FRecord) then
  begin
    LRecordField := FRecord.FindField(AViewField.FieldNamesForUpdate);
    if Assigned(LRecordField) and not LRecordField.IsNull then
      LCurrentKeyValue := LRecordField.AsString;
  end;

  // Check for a dedicated lookup view (IsLookup: True) for the referenced model
  LLookupViewName := FindLookupViewName(AViewField);

  if LLookupViewName <> '' then
  begin
    // Lookup view exists: emit data-lookup-view + data-caption-field on hidden input.
    // Only load the current record's caption (not all records).
    LRefModel := AViewField.ModelField.ReferencedModel;
    LCaptionField := LRefModel.FindCaptionField;
    if Assigned(LCaptionField) then
      LCaptionFieldName := LCaptionField.FieldName
    else
      LCaptionFieldName := '';

    // The caption the record already carries wins over any lookup. For the
    // reference to its own master that is what RefreshMasterReferenceValues
    // took from the master record in memory and what the detail grid renders,
    // and it is the only source that works while the master has no row for the
    // select below to find.
    if Assigned(FRecord) then
    begin
      LRecordField := FRecord.FindField(AViewField.AliasedName);
      if Assigned(LRecordField) and not LRecordField.IsNull then
        LCurrentCaption := LRecordField.AsString;
    end;

    // Load caption for the current FK value (single record lookup)
    if (LCurrentCaption = '') and (LCurrentKeyValue <> '') and (LCaptionFieldName <> '') then
    begin
      LDBConnection := TKConfig.DatabaseFor(LRefModel.DatabaseName);
      LDBQuery := LDBConnection.CreateDBQuery;
      try
        // A multi-field key arrives concatenated: match every key column.
        var LKeyParts: TArray<string>;
        if LRefModel.KeyFieldCount > 1 then
          LKeyParts := LCurrentKeyValue.Split([TKConfig.Instance.MultiFieldSeparator], TStringSplitOptions.None)
        else
          LKeyParts := [LCurrentKeyValue];
        var LWhere := '';
        for var LKeyIndex := 0 to Min(LRefModel.KeyFieldCount, Length(LKeyParts)) - 1 do
        begin
          if LWhere <> '' then
            LWhere := LWhere + ' AND ';
          LWhere := LWhere + LRefModel.KeyFields[LKeyIndex].DBColumnNameOrExpression +
            ' = ''' + SQLProtectUserText(ReplaceStr(LKeyParts[LKeyIndex], '''', '''''')) + '''';
        end;
        LDBQuery.CommandText :=
          'SELECT ' + LCaptionField.DBColumnNameOrExpression +
          ' FROM ' + LRefModel.DBTableName +
          ' WHERE ' + LWhere;
        LDBQuery.Open;
        try
          if not LDBQuery.DataSet.Eof then
            LCurrentCaption := LDBQuery.DataSet.Fields[0].AsString;
        finally
          LDBQuery.Close;
        end;
      finally
        FreeAndNil(LDBQuery);
      end;
    end;

    LHiddenAttrs :=
      ' data-lookup-view="' + TNetEncoding.HTML.Encode(LLookupViewName) + '"' +
      ' data-caption-field="' + TNetEncoding.HTML.Encode(LCaptionFieldName) + '"';
  end
  else
  begin
    // No lookup view: fall back to loading all records into data-options JSON
    LStore := ViewTable.CreateStore;
    try
      if Assigned(FRecord) then
        LEmptyRecord := FRecord
      else if LStore.RecordCount > 0 then
        LEmptyRecord := LStore.Records[0]
      else
        LEmptyRecord := LStore.Records.AppendAndInitialize;

      LDBConnection := TKConfig.DatabaseFor(ViewTable.DatabaseName);
      LDBQuery := LDBConnection.CreateDBQuery;
      try
        LSQLBuilder := TKSQLBuilder.Create;
        try
          LSQLBuilder.BuildLookupSelectStatement(AViewField, LDBQuery, '',
            LEmptyRecord);
        finally
          FreeAndNil(LSQLBuilder);
        end;

        LDBQuery.Open;
        try
          SB := TStringBuilder.Create;
          try
            SB.Append('[');
            while not LDBQuery.DataSet.Eof do
            begin
              LKeyValue := TKSQLBuilder.GetLookupKeyValue(AViewField, LDBQuery.DataSet);
              if LDBQuery.DataSet.FieldCount > 1 then
                LCaptionValue := LDBQuery.DataSet.Fields[
                  LDBQuery.DataSet.FieldCount - 1].AsString
              else
                LCaptionValue := LKeyValue;

              // Match current FK value to get display caption
              if SameText(LKeyValue, LCurrentKeyValue) then
                LCurrentCaption := LCaptionValue;

              // Build JSON option entry
              if SB.Length > 1 then
                SB.Append(',');
              SB.Append('{"k":"').Append(JSONEncodeStr(LKeyValue));
              SB.Append('","c":"').Append(JSONEncodeStr(LCaptionValue)).Append('"}');

              LDBQuery.DataSet.Next;
            end;
            SB.Append(']');
            LOptionsJSON := SB.ToString;
          finally
            SB.Free;
          end;
        finally
          LDBQuery.Close;
        end;
      finally
        FreeAndNil(LDBQuery);
      end;
    finally
      FreeAndNil(LStore);
    end;

    LHiddenAttrs :=
      ' data-options="' + TNetEncoding.HTML.Encode(LOptionsJSON) + '"';
  end;

  // Build icons
  LSearchIcon := GetIconHTML('search');
  LClearIcon := GetIconHTML('cancel');

  // Build HTML via factory
  var LCtx: TKXEditorContext;
  LCtx.InputId := AInputId;
  LCtx.InputName := AInputName;
  LCtx.IsReadOnly := AIsReadOnly;
  LCtx.IsRequired := AIsRequired;
  LCtx.CssInputClass := 'kx-form-input';
  LCtx.TriggerWidthStyle := AWidthStyle;

  Result := TKXEditorFactory.RenderLargeReferenceEditor(LCtx,
    LCurrentKeyValue, LCurrentCaption, LHiddenAttrs,
    LSearchIcon, LClearIcon,
    'kxForm', FViewName, LFieldName);
end;

function TKXFormPanelController.RenderEditor(AViewField: TKViewField;
  ALayoutNode: TEFNode): string;
var
  LFieldName, LInputName, LInputId: string;
  LValue, LLabel: string;
  LCharWidth, LEffWidth, LLines: Integer;
  LIsRequired, LIsReadOnly, LIsLocked: Boolean;
  LRecordField: TKViewTableField;
  LAllowedValues: TEFPairs;
  LFieldCss, LWidthStyle, LTriggerWidthStyle: string;
  LLabelStyle: string;
  LTimeValue: string;
  LCtx: TKXEditorContext;
  SB: TStringBuilder;
begin
  // A field the user may not read (ACM_READ denied by the access controller) is
  // not rendered. The view table store leaves it out of the record
  // (TKViewTableStore.SetupFields), so an editor here would show a blank and
  // post a field the save cannot find ("Field ... not found"): the user could
  // not save the record at all. Left out of the form, it is neither shown nor
  // posted, and the update leaves its stored value alone.
  if not AViewField.IsAccessGranted(ACM_READ) then
    Exit('');

  LFieldName := AViewField.AliasedName;
  LInputName := AViewField.FieldNamesForUpdate;
  LInputId := 'kx-field-' + FViewName + '-' + LFieldName;

  // Get display label (layout can override)
  LLabel := '';
  if Assigned(ALayoutNode) then
    LLabel := ALayoutNode.GetString('DisplayLabel');
  if LLabel = '' then
  begin
    LLabel := AViewField.DisplayLabel_Form;
    if LLabel = '' then
      LLabel := AViewField.DisplayLabel;
  end;

  // Get field value from record
  LRecordField := nil;
  if Assigned(FRecord) then
    LRecordField := FRecord.FindField(LFieldName);
  LValue := GetFieldValue(LRecordField, AViewField);

  // For dup operation, clear key fields
  if SameText(FOperation, 'dup') and AViewField.IsKey then
    LValue := '';

  // Determine required/readonly
  LIsRequired := AViewField.IsRequired;
  // Expression / computed fields are non-modifiable at the model level
  // (TKModelField.CanActuallyModify = False), and per-operation CanInsert /
  // CanUpdate may be denied in YAML — both must render as read-only,
  // regardless of the IsReadOnly flag. Mirrors Kitto1's Ext editor behavior
  // (TKExtFormPanelController honours CanInsert/CanUpdate at editor build).
  // Read-only by design, whatever the view/edit mode: the field's flags, the
  // FK of a detail, and the access controller denying MODIFY on the field (as
  // TKViewField.CanEditField does).
  LIsLocked := AViewField.IsReadOnly
    or ((FFKFieldName <> '') and SameText(AViewField.FieldName, FFKFieldName))
    or (IsInsertOperation and not AViewField.CanInsert)
    or ((not IsInsertOperation) and not AViewField.CanUpdate)
    or not AViewField.IsWriteGranted(IsInsertOperation);
  LIsReadOnly := FIsViewMode or LIsLocked;

  // CharWidth calculation (aligned with ExtJS TKExtLayoutProcessor logic)
  // Layout CharWidth, field DisplayWidth or the default; a reference as wide
  // as its caption field, allowed values as wide as their labels.
  LCharWidth := EditorCharWidth(AViewField, ALayoutNode, FMemoWidth, FMinFieldWidth,
    FMaxFieldWidth);
  // Scale width by configurable factor (Defaults/Layout/Char_Width_Factor, default 1.0)
  LEffWidth := Round(LCharWidth * FCharWidthFactor);

  LWidthStyle := 'width:' + IntToStr(LEffWidth + INPUT_EXTRA_CHS) + 'ch';
  LTriggerWidthStyle := 'width:calc(' + IntToStr(LEffWidth + INPUT_EXTRA_CHS) + 'ch + '
    + IntToStr(TRIGGER_PX) + 'px)';

  // Build CSS class
  LFieldCss := 'kx-form-field';
  if SameText(FLabelAlign, 'top') then
    LFieldCss := LFieldCss + ' kx-form-field-top';
  if LIsReadOnly then
    LFieldCss := LFieldCss + ' kx-form-readonly';
  // kx-form-locked: kxForm.setMode leaves it disabled when the form switches
  // from view to edit.
  if LIsLocked then
    LFieldCss := LFieldCss + ' kx-form-locked';

  // Build label style for side-aligned labels (left or right): a fixed width,
  // not a minimum, and kittox.css lets the text wrap, so a long label goes to
  // a second line instead of pushing its editor out of the column.
  if SameText(FLabelAlign, 'left') then
    LLabelStyle := 'width:' + IntToStr(FLabelWidth) + 'px'
  else if SameText(FLabelAlign, 'right') then
    LLabelStyle := 'width:' + IntToStr(FLabelWidth) + 'px;text-align:right'
  else
    LLabelStyle := '';

  // Build editor context for the factory
  LCtx.InputId := LInputId;
  LCtx.InputName := LInputName;
  LCtx.Value := LValue;
  LCtx.WidthStyle := LWidthStyle;
  LCtx.TriggerWidthStyle := LTriggerWidthStyle;
  LCtx.IsReadOnly := LIsReadOnly;
  // Read-only-by-design (vs only-for-current-mode): excludes FIsViewMode.
  LCtx.IsIntrinsicallyReadOnly := LIsLocked;
  LCtx.IsRequired := LIsRequired;
  LCtx.IsKey := AViewField.IsKey;
  LCtx.ExtraAttrs := GetFieldRuleAttrs(AViewField);
  // NotifyChange: emit an onchange that fires the server-side cascade
  // (FieldChanged → derived fields + AfterFieldChange rules). Small reference
  // fields rendered as <select> dispatch change natively; large references
  // (lookup dialog) call kxForm.notifyFieldChange from onLookupSelect.
  // Passing 'this' lets the client filter out partial date/time values fired
  // mid-typing by the browser (see kxForm._isCompleteDateTimeInput).
  if not LIsReadOnly and GetFieldNotifyChange(AViewField) then
    LCtx.ExtraAttrs := LCtx.ExtraAttrs +
      ' onchange="kxForm.notifyFieldChange(''' + FViewName + ''',''' + LFieldName + ''',this)"';
  LCtx.CssInputClass := 'kx-form-input';
  LCtx.EffWidth := LEffWidth;

  SB := TStringBuilder.Create;
  try
    SB.Append('<div class="').Append(LFieldCss).Append('">');
    SB.Append('<label class="kx-form-label"');
    if LLabelStyle <> '' then
      SB.Append(' style="').Append(LLabelStyle).Append('"');
    SB.Append(' for="').Append(LInputId).Append('">');
    if LIsRequired and not LIsReadOnly then
      SB.Append(ReplaceStr(FRequiredLabelTemplate, '{label}', TNetEncoding.HTML.Encode(_(LLabel))))
    else
      SB.Append(TNetEncoding.HTML.Encode(_(LLabel)));
    if FLabelSeparator <> '' then
      SB.Append(TNetEncoding.HTML.Encode(FLabelSeparator));
    SB.Append('</label>');

    // Check for AllowedValues first (static dropdown)
    LAllowedValues := AViewField.AllowedValues;
    if Length(LAllowedValues) > 0 then
    begin
      // Translate display values
      var LTranslated: TEFPairs;
      SetLength(LTranslated, Length(LAllowedValues));
      var I: Integer;
      for I := 0 to Length(LAllowedValues) - 1 do
      begin
        LTranslated[I].Key := LAllowedValues[I].Key;
        LTranslated[I].Value := _(LAllowedValues[I].Value);
      end;
      SB.Append(TKXEditorFactory.RenderSelectInput(LCtx, LTranslated, not LIsRequired));
    end
    // Reference field
    else if AViewField.IsReference then
    begin
      if GetReferenceIsLarge(AViewField) then
      begin
        SB.Append(RenderLargeReferenceEditor(AViewField, LInputName, LInputId,
          LIsReadOnly, LIsRequired, LTriggerWidthStyle));
      end
      else
      begin
        SB.Append(TKXEditorFactory.RenderSmallReferenceSelect(LCtx,
          RenderReferenceSelect(AViewField)));
      end;
    end
    // IsPicture blob → picture editor widget (stays in Form.pas)
    else if AViewField.IsBlob and AViewField.IsPicture then
    begin
      RenderPictureEditor(SB, AViewField, LFieldName);
    end
    // FileReference field or non-picture blob → file editor widget
    // Exclude TEFMemoDataType / TKHTMLMemoDataType: IsBlob=True for memos too,
    // but they are text editors handled by the factory below.
    else if (AViewField.DataType is TKFileReferenceDataType) or
            (AViewField.IsBlob and not AViewField.IsPicture and
             not (AViewField.DataType is TEFMemoDataType) and
             not (AViewField.DataType is TKHTMLMemoDataType)) then
    begin
      RenderFileEditor(SB, AViewField, LFieldName);
    end
    // Memo threshold check for large text fields
    else if not (AViewField.DataType is TEFMemoDataType)
      and not (AViewField.DataType is TKHTMLMemoDataType)
      and (AViewField.Size div SizeOf(Char) >= MULTILINE_EDIT_THRESHOLD) then
    begin
      LLines := AViewField.GetInteger('Lines', 5);
      if Assigned(ALayoutNode) then
        LLines := ALayoutNode.GetInteger('Lines', LLines);
      SB.Append(TKXEditorFactory.RenderMemoInput(LCtx, LLines));
    end
    // All other types: delegate to factory
    else
    begin
      // DateTime needs time value
      if AViewField.DataType is TEFDateTimeDataType then
      begin
        LTimeValue := '';
        if Assigned(LRecordField) and not LRecordField.IsNull then
        begin
          try
            LTimeValue := FormatDateTime('hh:nn', LRecordField.AsDateTime, TKConfig.JSFormatSettings);
          except
            LTimeValue := '';
          end;
        end;
        LCtx.TimeValue := LTimeValue;
      end;

      // Lines for memo/html editors
      LLines := AViewField.GetInteger('Lines', 5);
      if Assigned(ALayoutNode) then
        LLines := ALayoutNode.GetInteger('Lines', LLines);

      SB.Append(TKXEditorFactory.RenderInput(AViewField.DataType, LCtx,
        AViewField.Size,
        AViewField.IsPassword,
        AViewField.UseSpeedButtons,
        TKWebSession.CurrentFormatSettings.CurrencyDecimals,
        TKWebSession.CurrentFormatSettings.DecimalSeparator,
        TKWebSession.CurrentFormatSettings.CurrencyString,
        LLines,
        AViewField.FindNode('HTMLEditor'),
        'kxForm',
        FCharHeightFactor));
    end;

    SB.Append('</div>');
    Result := SB.ToString;
  finally
    SB.Free;
  end;
end;

function TKXFormPanelController.RenderLayoutNode(ANode: TEFNode;
  AViewTable: TKViewTable): string;
var
  LNodeName, LFieldName: string;
  LViewField: TKViewField;
  I: Integer;
  LChild: TEFNode;
  LTitle: string;
  LCollapsible, LCollapsed: Boolean;
  SB: TStringBuilder;
begin
  Result := '';
  LNodeName := ANode.Name;

  // --- Field ---
  if SameText(LNodeName, 'Field') then
  begin
    LFieldName := ANode.AsString;
    LViewField := AViewTable.FindField(LFieldName);
    if Assigned(LViewField) and LViewField.IsVisible then
      Result := RenderEditor(LViewField, ANode);
  end
  // --- Row ---
  else if SameText(LNodeName, 'Row') then
  begin
    SB := TStringBuilder.Create;
    try
      SB.Append('<div class="kx-form-row">');
      for I := 0 to ANode.ChildCount - 1 do
        SB.Append(RenderLayoutNode(ANode.Children[I], AViewTable));
      SB.Append('</div>');
      Result := SB.ToString;
    finally
      SB.Free;
    end;
  end
  // --- FieldSet ---
  else if SameText(LNodeName, 'FieldSet') then
  begin
    LTitle := _(ANode.GetString('Title', ''));
    LCollapsible := ANode.GetBoolean('Collapsible', False);
    LCollapsed := ANode.GetBoolean('Collapsed', False);

    SB := TStringBuilder.Create;
    try
      SB.Append('<fieldset class="kx-form-fieldset');
      if LCollapsible then
        SB.Append(' kx-form-fieldset-collapsible');
      if LCollapsed then
        SB.Append(' kx-collapsed');
      SB.Append('">');
      if LCollapsible then
      begin
        SB.Append('<legend onclick="this.parentElement.classList.toggle(''kx-collapsed'')">');
        SB.Append('<span class="kx-toggle-icon">');
        SB.Append(GetIconHTML('expand_less'));
        SB.Append('</span>');
        if LTitle <> '' then
          SB.Append(TNetEncoding.HTML.Encode(LTitle))
        else
          SB.Append('&nbsp;');
        SB.Append('</legend>');
      end
      else if LTitle <> '' then
        SB.Append('<legend>').Append(TNetEncoding.HTML.Encode(LTitle)).Append('</legend>');
      SB.Append('<div class="kx-form-fieldset-body">');
      for I := 0 to ANode.ChildCount - 1 do
      begin
        LChild := ANode.Children[I];
        if SameText(LChild.Name, 'Title') or
           SameText(LChild.Name, 'Collapsible') or
           SameText(LChild.Name, 'Collapsed') then
          Continue;
        SB.Append(RenderLayoutNode(LChild, AViewTable));
      end;
      SB.Append('</div></fieldset>');
      Result := SB.ToString;
    finally
      SB.Free;
    end;
  end
  // --- Spacer ---
  else if SameText(LNodeName, 'Spacer') then
  begin
    Result := '<div style="height:8px"></div>';
  end
  // --- PageBreak (handled in RenderTabbedLayout) ---
  else if SameText(LNodeName, 'PageBreak') then
  begin
    // PageBreak nodes are processed by RenderTabbedLayout;
    // if we reach here in single-page mode, skip.
  end;
end;

function TKXFormPanelController.RenderAutoFields(AViewTable: TKViewTable): string;
var
  I: Integer;
  LField: TKViewField;
  LCompanions: TStringList;
  SB: TStringBuilder;
begin
  // Collect FileNameField companion names used by file editor widgets:
  // companions are embedded inside the file editor and must not appear standalone.
  LCompanions := TStringList.Create;
  SB := TStringBuilder.Create;
  try
    LCompanions.CaseSensitive := False;
    for I := 0 to AViewTable.FieldCount - 1 do
    begin
      LField := AViewTable.Fields[I];
      if (LField.DataType is TKFileReferenceDataType) or
         (LField.IsBlob and not LField.IsPicture and
          not (LField.DataType is TEFMemoDataType) and
          not (LField.DataType is TKHTMLMemoDataType)) then
      begin
        if LField.FileNameField <> '' then
          LCompanions.Add(LField.FileNameField);
      end;
    end;
    // Every visible field goes to RenderEditor, blobs included: it picks the
    // picture, file or memo editor. Skipping blobs here used to hide Memo and
    // HTMLMemo fields, whose IsBlob is True.
    for I := 0 to AViewTable.FieldCount - 1 do
    begin
      LField := AViewTable.Fields[I];
      if not LField.IsVisible then
        Continue;
      if LCompanions.IndexOf(LField.AliasedName) >= 0 then
        Continue;
      SB.Append(RenderEditor(LField, nil));
    end;
    Result := SB.ToString;
  finally
    SB.Free;
    LCompanions.Free;
  end;
end;

function TKXFormPanelController.RenderTabbedLayout(ALayout: TKLayout;
  AViewTable: TKViewTable; AIncludeDetails: Boolean): string;
var
  LPageTitles: TStringList;
  LPageContents: TStringList;
  I, LPageIndex, LFieldPageCount: Integer;
  LChild: TEFNode;
  LFirstTitle: string;
  LDetailTable: TKViewTable;
  LDetailViewName, LDisplayLabel: string;
  LDetailView: TKView;
  SB, SBPage: TStringBuilder;
begin
  LPageTitles := TStringList.Create;
  LPageContents := TStringList.Create;
  SBPage := TStringBuilder.Create;
  try
    // Page 0 title: model DisplayLabel or 'General'
    if Assigned(AViewTable) and (AViewTable.DisplayLabel <> '') then
      LFirstTitle := _(AViewTable.DisplayLabel)
    else
      LFirstTitle := _('General');
    LPageTitles.Add(LFirstTitle);

    if Assigned(ALayout) then
    begin
      // Iterate layout children, splitting on PageBreak nodes
      for I := 0 to ALayout.ChildCount - 1 do
      begin
        LChild := ALayout.Children[I];
        if SameText(LChild.Name, 'PageBreak') then
        begin
          // Close current page, start a new one
          LPageContents.Add(SBPage.ToString);
          SBPage.Clear;
          LPageTitles.Add(_(LChild.AsString));
        end
        else
          SBPage.Append(RenderLayoutNode(LChild, AViewTable));
      end;
    end
    else
    begin
      // No layout file: render all visible fields as page 0.
      SBPage.Append(RenderAutoFields(AViewTable));
    end;
    // Add the last form page
    LPageContents.Add(SBPage.ToString);

    // Save field page count before adding detail tabs
    LFieldPageCount := LPageTitles.Count;

    // Append detail tabs (empty content, lazy loaded)
    if AIncludeDetails and Assigned(AViewTable) then
    begin
      for I := 0 to AViewTable.DetailTableCount - 1 do
      begin
        LDetailTable := AViewTable.DetailTables[I];
        // Not linked by the model: no tab (logged when the view was loaded).
        if not LDetailTable.HasModelDetailReference then
          Continue;
        LDetailViewName := LDetailTable.GetString('ViewName');
        if LDetailViewName <> '' then
        begin
          LDetailView := TKConfig.Instance.Views.FindView(LDetailViewName);
          if Assigned(LDetailView) then
            LDisplayLabel := _(LDetailView.DisplayLabel)
          else
            LDisplayLabel := _(LDetailTable.PluralDisplayLabel);
        end
        else
          LDisplayLabel := _(LDetailTable.PluralDisplayLabel);
        LPageTitles.Add(LDisplayLabel);
        LPageContents.Add('');
      end;
    end;

    // Build tab strip + page panes
    SB := TStringBuilder.Create;
    try
      // The strip lives in a kx-tab-header providing a scroll button on each
      // side, like the Home tab panel: with many pages (field pages plus one
      // per detail table) the tabs scroll instead of overflowing the form.
      SB.Append('<div class="kx-tab-header kx-form-tab-header">');
      SB.Append('<button type="button" class="kx-tab-scroll-btn" tabindex="-1"');
      SB.Append(' onclick="kxTabs.scrollStrip(''kx-form-tabs-').Append(FViewName)
        .Append(''',-1)">&#9666;</button>');
      SB.Append('<div class="kx-form-tabs" id="kx-form-tabs-').Append(FViewName).Append('">');
      for LPageIndex := 0 to LPageTitles.Count - 1 do
      begin
        SB.Append('<button type="button" class="kx-form-tab');
        if LPageIndex = 0 then
          SB.Append(' kx-form-tab-active');
        SB.Append('" onclick="kxForm.switchTab(''').Append(FViewName).Append(''',');
        SB.Append(IntToStr(LPageIndex)).Append(',');
        SB.Append(IntToStr(LFieldPageCount)).Append(')">');
        SB.Append(TNetEncoding.HTML.Encode(LPageTitles[LPageIndex]));
        SB.Append('</button>');
      end;
      SB.Append('</div>');
      SB.Append('<button type="button" class="kx-tab-scroll-btn" tabindex="-1"');
      SB.Append(' onclick="kxTabs.scrollStrip(''kx-form-tabs-').Append(FViewName)
        .Append(''',1)">&#9656;</button>');
      SB.Append('</div>');
      // Show the scroll buttons only while the tabs do not fit
      SB.Append('<script>if(window.kxTabs)kxTabs.watchStrip("kx-form-tabs-')
        .Append(FViewName).Append('");</script>');

      // Build page panes inside a paged form body
      SB.Append('<div class="kx-form-body kx-form-body-paged">');
      for LPageIndex := 0 to LPageContents.Count - 1 do
      begin
        if LPageIndex >= LFieldPageCount then
        begin
          // Detail page pane
          SB.Append('<div class="kx-form-page kx-detail-page" id="kx-detail-');
          SB.Append(FViewName).Append('-').Append(IntToStr(LPageIndex - LFieldPageCount)).Append('"');
        end
        else
        begin
          // Form field page pane
          SB.Append('<div class="kx-form-page" id="kx-form-page-');
          SB.Append(FViewName).Append('-').Append(IntToStr(LPageIndex)).Append('"');
        end;
        if LPageIndex > 0 then
          SB.Append(' style="display:none"');
        SB.Append('>').Append(LPageContents[LPageIndex]).Append('</div>');
      end;
      SB.Append('</div>');
      Result := SB.ToString;
    finally
      SB.Free;
    end;
  finally
    SBPage.Free;
    FreeAndNil(LPageContents);
    FreeAndNil(LPageTitles);
  end;
end;

function TKXFormPanelController.RenderBottomDetails(AViewTable: TKViewTable;
  AHeight: Integer): string;
var
  I, LFirst: Integer;
  LDetailTable: TKViewTable;
  LDisplayLabel: string;
  SB: TStringBuilder;
begin
  Result := '';
  if not Assigned(AViewTable) or (AViewTable.DetailTableCount = 0) then
    Exit;
  // The first detail the model links: the one shown and loaded at once.
  LFirst := -1;
  for I := 0 to AViewTable.DetailTableCount - 1 do
    if AViewTable.DetailTables[I].HasModelDetailReference then
    begin
      LFirst := I;
      Break;
    end;
  if LFirst < 0 then
    Exit;

  SB := TStringBuilder.Create;
  try
    // Container for all bottom detail panels
    SB.Append('<div class="kx-detail-bottom-container">');

    // Always render tabs header (shows title even with a single detail)
    SB.Append('<div class="kx-detail-bottom-tabs">');
    for I := 0 to AViewTable.DetailTableCount - 1 do
    begin
      LDetailTable := AViewTable.DetailTables[I];
      if not LDetailTable.HasModelDetailReference then
        Continue;
      // Kitto1 used ViewTable.PluralDisplayLabel for detail tab titles
      LDisplayLabel := _(LDetailTable.PluralDisplayLabel);
      SB.Append('<button type="button" class="kx-form-tab');
      if I = LFirst then
        SB.Append(' kx-form-tab-active');
      if AViewTable.DetailTableCount > 1 then
        SB.Append('" onclick="kxForm.switchBottomDetail(''').Append(FViewName).Append(''',')
          .Append(IntToStr(I)).Append(')">')
      else
        SB.Append('">');
      SB.Append(TNetEncoding.HTML.Encode(LDisplayLabel));
      SB.Append('</button>');
    end;
    SB.Append('</div>');

    // Render detail panels (empty, lazy loaded)
    for I := 0 to AViewTable.DetailTableCount - 1 do
    begin
      SB.Append('<div class="kx-detail-bottom-panel" id="kx-detail-');
      SB.Append(FViewName).Append('-').Append(IntToStr(I)).Append('"');
      SB.Append(' style="height:').Append(IntToStr(AHeight)).Append('px');
      if I <> LFirst then
        SB.Append(';display:none');
      SB.Append('">');
      SB.Append('</div>');
    end;

    SB.Append('</div>');

    // Auto-load the first bottom detail panel via inline script
    SB.Append('<script>');
    SB.Append('(function(){var f=document.getElementById("kx-form-').Append(FViewName).Append('");');
    SB.Append('if(f){var k=f.querySelector(''input[name="_key"]'');');
    SB.Append('kxForm.loadDetailTab("').Append(FViewName).Append('",').Append(IntToStr(LFirst))
      .Append(',k?k.value:"");}');
    SB.Append('})();');
    SB.Append('</script>');

    Result := SB.ToString;
  finally
    SB.Free;
  end;
end;

function TKXFormPanelController.RenderFormToolViews: string;
var
  LToolViewsNode, LToolNode: TEFNode;
  I: Integer;
  LToolName, LToolLabel, LToolImageName, LControllerType: string;
  LToolConfirmMsg, LToolAutoRefresh, LAcceptWildcards, LAcceptAttr: string;
  LParts: TArray<string>;
  J: Integer;
  LControllerClass: TKXComponentClass;
  SB: TStringBuilder;
begin
  Result := '';
  if not Assigned(ViewTable) then Exit;

  LToolViewsNode := ViewTable.FindNode('EditController/ToolViews');
  if not Assigned(LToolViewsNode) or (LToolViewsNode.ChildCount = 0) then Exit;

  SB := TStringBuilder.Create;
  try
    SB.Append('<div class="kx-form-toolviews">');
    for I := 0 to LToolViewsNode.ChildCount - 1 do
    begin
      LToolNode := LToolViewsNode.Children[I];
      LToolName := LToolNode.Name;
      LToolLabel := _(LToolNode.GetString('DisplayLabel', LToolName));
      LToolConfirmMsg := LToolNode.GetString('Controller/ConfirmationMessage', '');
      LToolAutoRefresh := LToolNode.GetString('Controller/AutoRefresh', '');
      LControllerType := LToolNode.GetString('Controller');

      // Resolve icon: explicit ImageName > controller class default > generic fallback
      LToolImageName := LToolNode.GetString('ImageName', '');
      if (LToolImageName = '') and (LControllerType <> '') then
      begin
        if TKXControllerRegistry.Instance.HasClass(LControllerType) then
        begin
          LControllerClass := TKXControllerRegistry.Instance.GetClass(LControllerType);
          if LControllerClass.InheritsFrom(TKXToolController) then
            LToolImageName := TKXToolControllerClass(LControllerClass).GetDefaultImageName;
        end;
      end;
      if LToolImageName = '' then
        LToolImageName := 'tool_exec';

      SB.Append('<button type="button" class="kx-form-btn"');
      SB.Append(' title="').Append(TNetEncoding.HTML.Encode(LToolLabel)).Append('"');
      // Data attributes for JS executeTool handler (same as List toolbar).
      // data-key carries the form's current record key so the backend operates
      // on the open record (Kitto1 ServerRecord parity).
      SB.Append(' data-view="').Append(FViewName).Append('"');
      SB.Append(' data-tool="').Append(TNetEncoding.HTML.Encode(LToolName)).Append('"');
      SB.Append(' data-key="').Append(TNetEncoding.HTML.Encode(GetRecordKeyString)).Append('"');
      SB.Append(FileToolSkillAttr(LControllerType, LToolNode.GetString('HelpChatAction')));
      // Offered to run_command too, as the tools of the list toolbar are.
      SB.Append(CommandSkillAttr(LToolName, LToolNode.GetString('HelpChatAction')));
      if LToolConfirmMsg <> '' then
        SB.Append(' data-confirm="').Append(
          TNetEncoding.HTML.Encode(ReplaceStr(_(Trim(LToolConfirmMsg)), #13#10, ' '))).Append('"');
      if LToolAutoRefresh <> '' then
        SB.Append(' data-autorefresh="').Append(TNetEncoding.HTML.Encode(LToolAutoRefresh)).Append('"');

      // Upload tool detection
      if ContainsText(LControllerType, 'Upload') then
      begin
        SB.Append(' data-upload="true"');
        LAcceptWildcards := LToolNode.GetString('Controller/AcceptedWildcards',
          LToolNode.GetString('Controller/WildCard', ''));
        if LAcceptWildcards <> '' then
        begin
          LAcceptAttr := '';
          LParts := LAcceptWildcards.Split([' ']);
          for J := 0 to Length(LParts) - 1 do
          begin
            if LParts[J] = '*.*' then Continue;
            if LAcceptAttr <> '' then
              LAcceptAttr := LAcceptAttr + ',';
            LAcceptAttr := LAcceptAttr + ReplaceStr(LParts[J], '*', '');
          end;
          if LAcceptAttr <> '' then
            SB.Append(' data-accept="').Append(TNetEncoding.HTML.Encode(LAcceptAttr)).Append('"');
        end;
      end;

      SB.Append(' onclick="kxGrid.executeTool(this)"');
      SB.Append('>').Append(GetIconHTML(LToolImageName));
      SB.Append(' ').Append(TNetEncoding.HTML.Encode(LToolLabel));
      SB.Append('</button>');
    end;
    SB.Append('</div>');
    Result := SB.ToString;
  finally
    SB.Free;
  end;
end;

function TKXFormPanelController.RenderPopupDetailButtons(
  AViewTable: TKViewTable; AHeight: Integer): string;
var
  I: Integer;
  LDetailTable: TKViewTable;
  LDisplayLabel: string;
  SB: TStringBuilder;
begin
  Result := '';
  if not Assigned(AViewTable) or (AViewTable.DetailTableCount = 0) then
    Exit;

  SB := TStringBuilder.Create;
  try
    SB.Append('<div class="kx-form-toolviews">');
    for I := 0 to AViewTable.DetailTableCount - 1 do
    begin
      LDetailTable := AViewTable.DetailTables[I];
      if not LDetailTable.HasModelDetailReference then
        Continue;
      // Kitto used ViewTable.PluralDisplayLabel for popup button text
      LDisplayLabel := _(LDetailTable.PluralDisplayLabel);
      SB.Append('<button type="button" class="kx-form-btn"');
      SB.Append(' title="').Append(TNetEncoding.HTML.Encode(LDisplayLabel)).Append('"');
      SB.Append(' onclick="kxForm.openDetailPopup(''').Append(FViewName).Append(''',');
      SB.Append(IntToStr(I)).Append(',''');
      SB.Append(ReplaceStr(LDisplayLabel, '''', '\''')).Append(''',');
      SB.Append(IntToStr(AHeight)).Append(')">');
      SB.Append(GetIconHTML('open_in_new', isMedium));
      SB.Append(' ').Append(TNetEncoding.HTML.Encode(LDisplayLabel));
      SB.Append('</button>');
    end;
    SB.Append('</div>');
    Result := SB.ToString;
  finally
    SB.Free;
  end;
end;

function TKXFormPanelController.RenderFormButtons: string;
var
  LSaveIcon, LCancelIcon, LCloseIcon, LEditIcon: string;
  LAddIcon, LDeleteIcon, LCloneIcon: string;
  LDisplayLabel: string;
  LConfirmTitle, LConfirmMsg, LYesLabel, LNoLabel: string;
  LHasDetails, LHasTabDetails: Boolean;
  LDetailStyle: string;
  LViewHide, LEditHide: string;
  LCanChangeDetails: Boolean;
  LDetailIndex: Integer;
  LDetailTable: TKViewTable;
begin
  LSaveIcon := GetIconHTML('save', isMedium);
  LCancelIcon := GetIconHTML('cancel', isMedium);
  LCloseIcon := GetIconHTML('close', isMedium);
  LEditIcon := GetIconHTML('edit_record', isMedium);

  LHasDetails := Assigned(ViewTable) and (ViewTable.DetailTableCount > 0);
  // All detail styles (Tabs/Bottom/Popup) use the same save workflow
  // (SaveCache + SaveAll)
  LDetailStyle := DEFAULT_DETAIL_STYLE;
  if LHasDetails then
    LDetailStyle := ViewTable.GetString('DetailTables/Controller/Style', DEFAULT_DETAIL_STYLE);
  LHasTabDetails := LHasDetails;
  LDisplayLabel := '';
  if Assigned(ViewTable) then
    LDisplayLabel := _(ViewTable.DisplayLabel);

  // Initial visibility: hide the group that doesn't match the current operation
  if FIsViewMode then
  begin
    LViewHide := '';          // ViewMode buttons visible
    LEditHide := ' style="display:none"'; // EditMode buttons hidden
  end
  else
  begin
    LViewHide := ' style="display:none"'; // ViewMode buttons hidden
    LEditHide := '';          // EditMode buttons visible
  end;

  Result := '<div class="kx-form-toolbar">';

  // Help button (before all other buttons). With HelpChat enabled it opens the
  // in-app assistant with a contextual question about this form (anchored to the
  // Form controller docs); otherwise (legacy) it opens the configured help URL.
  var LShowHelp: Boolean;
  var LHelpHRef, LHelpHRefStyle, LHelpShort, LHelpLong: string;
  TKConfig.Instance.GetHelpSupport(LShowHelp, LHelpHRef, LHelpHRefStyle, LHelpShort, LHelpLong);
  var LHelpChatEnabled := TKConfig.Instance.Config.GetBoolean('HelpChat/Enabled', False);
  if LHelpChatEnabled or LShowHelp then
  begin
    LHelpLong := Format(LHelpLong, [LDisplayLabel]);
    if LHelpChatEnabled then
    begin
      var LHelpView := '';
      if Assigned(View) and (View.PersistentName <> '') then
        LHelpView := View.PersistentName
      else if Assigned(ViewTable) then
        LHelpView := ViewTable.ModelName;
      var LQuestion := Format(_('How can I use the "%s" screen?'), [LDisplayLabel]);
      Result := Result +
        '<button type="button" class="kx-form-btn kx-form-btn-help kx-help-chat-btn"' +
        ' title="' + TNetEncoding.HTML.Encode(LHelpLong) + '"' +
        ' data-view="' + TNetEncoding.HTML.Encode(LHelpView) + '"' +
        ' data-label="' + TNetEncoding.HTML.Encode(LDisplayLabel) + '"' +
        ' data-ctype="Form"' +
        ' data-question="' + TNetEncoding.HTML.Encode(LQuestion) + '">' +
        GetIconHTML('help', isMedium) + ' ' + TNetEncoding.HTML.Encode(LHelpShort) +
        '</button>';
    end
    else
    begin
      var LHelpUrl: string;
      if Assigned(View) and (View.PersistentName <> '') then
        LHelpUrl := Format(LHelpHRef, [View.PersistentName])
      else if Assigned(ViewTable) then
        LHelpUrl := Format(LHelpHRef, [ViewTable.ModelName]);
      // Append table model name after colon (for detail context)
      if Assigned(ViewTable) and (ViewTable.ModelName <> '') then
        LHelpUrl := LHelpUrl + ':' + ViewTable.ModelName;
      Result := Result +
        '<button type="button" class="kx-form-btn kx-form-btn-help"' +
        ' title="' + TNetEncoding.HTML.Encode(LHelpLong) + '"' +
        ' onclick="window.open(''' + TNetEncoding.HTML.Encode(LHelpUrl) + ''',''_blank'')">' +
        GetIconHTML('help', isMedium) + ' ' + TNetEncoding.HTML.Encode(LHelpShort) +
        '</button>';
    end;
  end;

  // ===== ViewMode buttons =====

  // Edit button (ViewMode) — switches to EditMode client-side. A master that
  // cannot be edited still needs it when one of its detail tables can be
  // changed, because detail rows are added, edited and deleted in edit mode;
  // when neither the master nor any detail allows changes, the form is a
  // read-only view and the button would only lead to a dead end.
  LCanChangeDetails := False;
  if LHasTabDetails then
    for LDetailIndex := 0 to ViewTable.DetailTableCount - 1 do
    begin
      LDetailTable := ViewTable.DetailTables[LDetailIndex];
      if (View.GetBoolean('IsReadOnly') or LDetailTable.IsReadOnly) then
        Continue;
      if (not LDetailTable.PreventAdding and LDetailTable.IsAccessGranted(ACM_ADD))
          or (not LDetailTable.PreventEditing and LDetailTable.IsAccessGranted(ACM_MODIFY))
          or (not LDetailTable.PreventDeleting and LDetailTable.IsAccessGranted(ACM_DELETE)) then
      begin
        LCanChangeDetails := True;
        Break;
      end;
    end;
  if IsActionAllowed('Edit') or LCanChangeDetails then
    Result := Result +
      '<button type="button" class="kx-form-btn kx-form-btn-save kx-btn-viewmode"' + LViewHide +
      ' onclick="kxForm.setMode(''' + FViewName + ''',''edit'')">' +
      LEditIcon + ' ' + TNetEncoding.HTML.Encode(_('Edit')) +
      '</button>';

  // Add button (ViewMode, simple forms only — or Bottom/Popup detail style)
  if not LHasTabDetails and IsActionAllowed('Add') then
  begin
    LAddIcon := GetIconHTML('new_record', isMedium);
    Result := Result +
      '<button type="button" class="kx-form-btn kx-btn-viewmode"' + LViewHide +
      ' onclick="' + IfThen(IsHosted, '', 'kxForm.cancel(''' + FViewName + ''');') +
      'kxGrid.openForm(''' + FViewName + ''',''add'')">' +
      LAddIcon + ' ' + TNetEncoding.HTML.Encode(_('Add')) +
      '</button>';
  end;

  // Delete button (ViewMode, simple forms only — or Bottom/Popup detail style)
  if not LHasTabDetails and IsActionAllowed('Delete') then
  begin
    LDeleteIcon := GetIconHTML('delete_record', isMedium);
    LConfirmTitle := ReplaceStr(_('Confirm'), '''', '\''');
    LConfirmMsg := ReplaceStr(
      Format(_('Selected %s will be deleted. Are you sure?'), [LDisplayLabel]),
      '''', '\''');
    LYesLabel := ReplaceStr(_('Yes'), '''', '\''');
    LNoLabel := ReplaceStr(_('No'), '''', '\''');
    Result := Result +
      '<button type="button" class="kx-form-btn kx-form-btn-delete kx-btn-viewmode"' + LViewHide +
      ' onclick="kxForm.deleteAndClose(''' + FViewName + ''',''' +
      LConfirmTitle + ''',''' + LConfirmMsg + ''',''' +
      LYesLabel + ''',''' + LNoLabel + ''')">' +
      LDeleteIcon + ' ' + TNetEncoding.HTML.Encode(_('Delete')) +
      '</button>';
  end;

  // Save All button (Tabs-style detail forms only, initially hidden, enabled when pending changes exist)
  // Visible only in ViewMode when pending changes exist.
  if LHasTabDetails then
    Result := Result +
      '<button type="button" class="kx-form-btn kx-form-btn-saveall kx-btn-viewmode kx-btn-pending"' +
      ' style="display:none" disabled' +
      ' onclick="kxForm.saveAll(''' + FViewName + ''',''edit'')">' +
      GetIconHTML('save_as', isMedium) + ' ' + TNetEncoding.HTML.Encode(_('Save All')) +
      '</button>';

  // Close button (ViewMode) — only if AllowClose
  if AllowClose then
    Result := Result +
      '<button type="button" class="kx-form-btn kx-form-btn-cancel kx-btn-viewmode"' + LViewHide +
      ' onclick="kxForm.cancel(''' + FViewName + ''')">' +
      LCloseIcon + ' ' + TNetEncoding.HTML.Encode(_('Close')) +
      '</button>';

  // ===== EditMode buttons =====

  // Clone button (EditMode, optional)
  if GetConfigBoolean('CloneButton') then
  begin
    LCloneIcon := GetIconHTML('dup_record', isMedium);
    Result := Result +
      '<button type="button" class="kx-form-btn kx-form-btn-clone kx-btn-editmode"' + LEditHide +
      ' onclick="kxForm.saveAndClone(''' + FViewName + ''',''' + FOperation + ''')">' +
      LCloneIcon + ' ' + TNetEncoding.HTML.Encode(_('Save & Clone')) +
      '</button>';
  end;

  // Save/Confirm button (EditMode, type=submit for Enter key)
  // Master-detail forms use "Confirm" (save-cache, no DB persist);
  // simple forms use "Save" (direct DB persist).
  if LHasTabDetails then
    Result := Result +
      '<button type="submit" class="kx-form-btn kx-form-btn-save kx-btn-editmode"' + LEditHide + '>' +
      GetIconHTML('check', isMedium) + ' ' + TNetEncoding.HTML.Encode(_('Confirm')) +
      '</button>'
  else
    Result := Result +
      '<button type="submit" class="kx-form-btn kx-form-btn-save kx-btn-editmode"' + LEditHide + '>' +
      LSaveIcon + ' ' + TNetEncoding.HTML.Encode(_('Save')) +
      '</button>';

  // Cancel button (EditMode)
  Result := Result +
    '<button type="button" class="kx-form-btn kx-form-btn-cancel kx-btn-editmode"' + LEditHide +
    ' onclick="kxForm.cancelEdit(''' + FViewName + ''')">' +
    LCancelIcon + ' ' + TNetEncoding.HTML.Encode(_('Cancel')) +
    '</button>';

  Result := Result + '</div>';
end;

function TKXFormPanelController.RenderBorderRegions(const ABodyHtml: string): string;
begin
  // The regions of the form's own BorderPanel node: a registration form with
  // the logo above and the privacy policy below.
  Result := RenderFormBorderRegions(Config, View, ABodyHtml);
end;

function TKXFormPanelController.RenderContent: string;
var
  LDataView: TKDataView;
  LViewTable: TKViewTable;
  LLayout: TKLayout;
  I: Integer;
  LFormBodyHtml, LBottomDetailsHtml: string;
  LField: TKViewField;
  LRecordField: TKViewTableField;
  J: Integer;
  LHasPageBreaks, LHasDetails, LNeedsTabs: Boolean;
  LDetailStyle: string;
  LDetailHeight: Integer;
  LIncludeDetailsInTabs: Boolean;
  SB, SBBody, SBKey: TStringBuilder;
begin
  Result := '';
  if not Assigned(View) or not (View is TKDataView) then
    Exit;

  LDataView := TKDataView(View);
  LViewTable := LDataView.MainTable;
  if not Assigned(LViewTable) then
    Exit;

  // Determine if we need tabs
  LHasPageBreaks := False;
  LLayout := FindFormLayout(LViewTable);
  if Assigned(LLayout) then
    for I := 0 to LLayout.ChildCount - 1 do
      if SameText(LLayout.Children[I].Name, 'PageBreak') then
      begin
        LHasPageBreaks := True;
        Break;
      end;

  LHasDetails := (LViewTable.DetailTableCount > 0);

  // Read DetailTables/Controller/Style and Height from YAML
  LDetailStyle := DEFAULT_DETAIL_STYLE;
  LDetailHeight := DEFAULT_DETAIL_PANEL_HEIGHT;
  LBottomDetailsHtml := '';
  if LHasDetails then
  begin
    LDetailStyle := LViewTable.GetString('DetailTables/Controller/Style', DEFAULT_DETAIL_STYLE);
    // Height can be a child of Controller or a child of Style (both YAML formats)
    LDetailHeight := LViewTable.GetInteger('DetailTables/Controller/Height',
      LViewTable.GetInteger('DetailTables/Controller/Style/Height', DEFAULT_DETAIL_PANEL_HEIGHT));
  end;

  // Details go into tabs only for Tabs style; Bottom/Popup render separately
  LIncludeDetailsInTabs := LHasDetails and SameText(LDetailStyle, 'Tabs');
  LNeedsTabs := LHasPageBreaks or LIncludeDetailsInTabs;

  // Build form body from layout
  if LNeedsTabs then
    // Tabbed layout: form pages (with optional PageBreaks) + optional detail tabs
    LFormBodyHtml := RenderTabbedLayout(LLayout, LViewTable, LIncludeDetailsInTabs)
  else if Assigned(LLayout) then
  begin
    // Single-page form with layout: process layout nodes
    SBBody := TStringBuilder.Create;
    try
      for I := 0 to LLayout.ChildCount - 1 do
        SBBody.Append(RenderLayoutNode(LLayout.Children[I], LViewTable));
      LFormBodyHtml := SBBody.ToString;
    finally
      SBBody.Free;
    end;
  end
  else
  begin
    // No layout, no tabs: render all visible fields sequentially, as the
    // tabbed branch does
    LFormBodyHtml := RenderAutoFields(LViewTable);
  end;

  // Build key string for hidden field
  SBKey := TStringBuilder.Create;
  try
    if Assigned(FRecord) then
    begin
      for J := 0 to LViewTable.FieldCount - 1 do
      begin
        LField := LViewTable.Fields[J];
        if LField.IsKey then
        begin
          LRecordField := FRecord.FindField(LField.AliasedName);
          if Assigned(LRecordField) then
          begin
            if SBKey.Length > 0 then
              SBKey.Append('&');
            SBKey.Append(TNetEncoding.URL.Encode(LField.AliasedName));
            SBKey.Append('=');
            SBKey.Append(TNetEncoding.URL.Encode(LRecordField.AsString));
          end;
        end;
      end;
    end;

    // Build bottom-detail HTML if Style=Bottom
    if LHasDetails and SameText(LDetailStyle, 'Bottom') then
      LBottomDetailsHtml := RenderBottomDetails(LViewTable, LDetailHeight);

    // Assemble form panel
    SB := TStringBuilder.Create;
    try
      // novalidate: HTML5 suppresses submit silently when a required field on a
      // display:none page (PageBreak) cannot anchor a tooltip; JS validates instead.
      SB.Append('<form class="kx-form-panel" novalidate id="kx-form-').Append(FViewName).Append('"');
      SB.Append(' data-mode="').Append(IfThen(FIsViewMode, 'view', 'edit')).Append('"');
      if LHasDetails then
      begin
        SB.Append(' data-has-details="true"');
        SB.Append(' data-detail-style="').Append(TNetEncoding.HTML.Encode(LDetailStyle)).Append('"');
      end;
      SB.Append(' onsubmit="kxForm.save(''').Append(FViewName).Append(''',''').Append(FOperation).Append(''');return false;"');
      SB.Append(' onkeydown="if(event.key===''Escape''){event.preventDefault();kxForm.cancelEdit(''').Append(FViewName).Append(''');}">');
      SB.Append(RenderFormToolViews);
      // Popup detail buttons: toolbar at top of form (one button per detail table)
      if LHasDetails and SameText(LDetailStyle, 'Popup') then
        SB.Append(RenderPopupDetailButtons(LViewTable, LDetailHeight));
      // Hidden inputs placed early so inline scripts can read _key
      SB.Append('<input type="hidden" name="_op" value="').Append(TNetEncoding.HTML.Encode(FOperation)).Append('" />');
      SB.Append('<input type="hidden" name="_key" value="').Append(TNetEncoding.HTML.Encode(SBKey.ToString)).Append('" />');
      if GetConfigBoolean('KeepOpenAfterOperation') then
        SB.Append('<input type="hidden" name="_keepopen" value="true" />');
      if LNeedsTabs then
        SB.Append(RenderBorderRegions(LFormBodyHtml))
      else
        SB.Append(RenderBorderRegions('<div class="kx-form-body">' + LFormBodyHtml + '</div>'));
      // Bottom details: rendered between form body and buttons
      if LBottomDetailsHtml <> '' then
        SB.Append(LBottomDetailsHtml);
      SB.Append(RenderFormButtons);
      SB.Append('</form>');
      Result := SB.ToString;
    finally
      SB.Free;
    end;
  finally
    SBKey.Free;
  end;
end;

initialization
  TKXControllerRegistry.Instance.RegisterClass('Form', TKXFormPanelController);

end.
