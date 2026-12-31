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
///   Attribute-based handler for the "view core" data endpoints (Sprint E.2 of
///   the routing refactor). Migrated incrementally, one endpoint per commit,
///   from TKWebApplication.DoHandleRequest. Endpoints not yet migrated still
///   fall through to the legacy dispatch (the attribute router runs first).
///
///   TKXViewHandlerBase is virtual so an application can subclass it and
///   override an endpoint (or, once introduced, a hook) without forking the
///   framework. Shared logic lives in TKWebApplication as public helpers
///   (FindViewOrSetNotFound, PopulateRecordFromPost, …), reached via
///   TKWebApplication.Current.
///
///   Migrated (E.2): view (bare), data, form, save, save-cache, delete,
///   enter-edit, form-close.
///   Migrated (E.3): lookup, wizard-finish, detail data/save/delete, tool,
///   temp-upload, notify-change, blob. All view-domain endpoints now live here.
/// </summary>
unit Kitto.Web.Handler.View;

{$I Kitto.Defines.inc}

interface

uses
  Kitto.Store,
  Kitto.Metadata.Views,
  Kitto.Metadata.DataView,
  Kitto.Web.Routing.Attributes;

type
  {$RTTI EXPLICIT METHODS([vcPublic, vcPublished]) PROPERTIES([vcPublic, vcPublished])}
  [TKXPath('/kx/view/{ViewName}')]
  TKXViewHandlerBase = class
  protected
    /// CRUD extension hooks (empty by default). Override in a subclass to add
    /// validation, audit or side effects around persistence without forking the
    /// framework. AIsInsert distinguishes add/dup (True) from edit (False).
    procedure OnBeforeSave(const ARecord: TKViewTableRecord; const AIsInsert: Boolean); virtual;
    procedure OnAfterSave(const ARecord: TKViewTableRecord; const AIsInsert: Boolean); virtual;
    procedure OnBeforeDelete(const ARecord: TKViewTableRecord); virtual;
    procedure OnAfterDelete(const ARecord: TKViewTableRecord); virtual;
    /// Record OnFieldChange callback used by HandleNotifyChange. Enumerates the
    /// changed field's ViewField rules and invokes AfterFieldChange. Mirrors
    /// Kitto1's TKExtFormPanelController.FieldChange. Protected (no RTTI) so it
    /// is never treated as a route, but remains overridable by a subclass.
    procedure NotifyFieldChangeHandler(const AField: TKField;
      const AOldValue, ANewValue: Variant); virtual;

    /// <summary>
    ///  Finds a detail record in the master's in-memory detail store, by the
    ///  key the request supplied, or nil. Reads masterView and detailIndex from
    ///  the query string and answers nil when either is missing.
    /// </summary>
    /// <remarks>
    ///  A detail row that has been confirmed but not saved is in that store and
    ///  not in the database, so anything locating a detail record from a request
    ///  has to look here before querying.
    /// </remarks>
    function FindPendingDetailRecord(const AKeyStr: string): TKViewTableRecord;

    /// <summary>
    ///  Combines a record-locating filter (typically built from the key the
    ///  request supplied) with the view's own Controller/FilterExpression, macro
    ///  expanded — the node an application uses to restrict a view to the rows
    ///  the current user may see, e.g. KittoSCM's
    ///  FilterExpression: {Q}CODFISC = '%Auth:USER_NAME%' on the user profile.
    ///
    ///  It MUST be applied wherever a record is located from a request-supplied
    ///  key. It used to be applied only by
    ///  TKWebApplication.PrepareStandaloneFormRecord (the path that renders such
    ///  a view as a page, where the server picks the record and no key is
    ///  involved), while /form and /save loaded by key ALONE. Reproduced: a view
    ///  pinned by FilterExpression to one record returned a DIFFERENT record when
    ///  its key was passed to /form — so any user could open, and save, another
    ///  user's row, and with ACName empty (the documented way to publish a view)
    ///  without logging in at all.
    ///
    ///  The view table's own DefaultFilter needs no help here: TKSQLBuilder
    ///  applies it to every select.
    /// </summary>
    function CombineWithViewFilter(const AView: TKView;
      const AFilter: string): string;

    /// <summary>
    ///  Answers a request that needs the form's session store when the store is
    ///  no longer there: a dialog telling the user to close the form and open
    ///  it again, with status 410.
    /// </summary>
    /// <remarks>
    ///  The store lives in the session, and the session can end while the user
    ///  is still signed in: it expires after Engine/Session/TimeOut minutes of
    ///  inactivity, the JWT token lasts longer, and the next request gets a new
    ///  session rehydrated from the token -- authenticated, with no form open.
    ///  The handlers simply returned there, writing nothing, and the engine
    ///  answered with its own default body, "200 OK": a save that looked like
    ///  it had gone through, or that text printed on the page.
    /// </remarks>
    procedure RenderFormStoreLost(const AViewName: string);
  public
    /// Apply EditRecordRules on the session record (ViewMode -> EditMode).
    [TKXPath('/enter-edit')] [TKXPOST]
    procedure HandleEnterEdit([TKXPathParam('ViewName')] const AViewName: string); virtual;
    /// Release the session store when a form is cancelled/closed without saving.
    [TKXPath('/form-close')] [TKXPOST]
    procedure HandleFormClose([TKXPathParam('ViewName')] const AViewName: string); virtual;
    /// Render a view as an HTML fragment (bare /kx/view/{ViewName}). Falls back
    /// to treating {ViewName} as a controller class id (inline views), else 404.
    [TKXANY]
    procedure HandleView([TKXPathParam('ViewName')] const AViewName: string); virtual;
    /// List/grid data: rows + OOB pager/state. Handles GroupingList,
    /// TemplateDataPanel, selectable cards and the standard paged grid.
    /// TKXANY: the grid uses hx-get for filter/sort/pager and POST for the
    /// toolbar Refresh (kxGrid.refreshData), so /data must accept both methods.
    [TKXPath('/data')] [TKXANY]
    procedure HandleData([TKXPathParam('ViewName')] const AViewName: string); virtual;
    /// Delete a record (by key), then return refreshed rows (+ OOB pager/state).
    [TKXPath('/delete')] [TKXPOST] [TKXNotPublic]
    procedure HandleDelete([TKXPathParam('ViewName')] const AViewName: string); virtual;
    /// Open the form dialog (op=new/add/edit/view/dup); registers the session store.
    [TKXPath('/form')] [TKXGET]
    procedure HandleForm([TKXPathParam('ViewName')] const AViewName: string); virtual;
    /// Persist the record to the DB (with cascading detail stores).
    [TKXPath('/save')] [TKXPOST]
    procedure HandleSave([TKXPathParam('ViewName')] const AViewName: string); virtual;
    /// Write posted values back to the session store only (no DB persist).
    [TKXPath('/save-cache')] [TKXPOST]
    procedure HandleSaveCache([TKXPathParam('ViewName')] const AViewName: string); virtual;
    /// Render a view as a modal lookup dialog (aliased id + kxForm.closeLookup).
    [TKXPath('/lookup')] [TKXGET]
    procedure HandleLookup([TKXPathParam('ViewName')] const AViewName: string); virtual;
    /// Commit a brand-new record built by a wizard, running Controller/Rules
    /// before/after the save; returns a script closing the wizard on success.
    [TKXPath('/wizard-finish')] [TKXPOST]
    procedure HandleWizardFinish([TKXPathParam('ViewName')] const AViewName: string); virtual;
    /// Render a detail grid (toolbar + headers + rows). GET for the initial
    /// loadDetailTab fetch, POST for HX column-sort/pager refreshes — hence ANY.
    [TKXPath('/detail/{Index}/data')] [TKXANY]
    procedure HandleDetailData([TKXPathParam('ViewName')] const AViewName: string;
      [TKXPathParam('Index')] const AIndex: Integer); virtual;
    /// Add/edit a detail record in the master's in-memory detail store (no DB
    /// persist until the master is saved). Returns a script reloading the tab.
    [TKXPath('/detail/{Index}/save')] [TKXPOST]
    procedure HandleDetailSave([TKXPathParam('ViewName')] const AViewName: string;
      [TKXPathParam('Index')] const AIndex: Integer); virtual;
    /// Delete a detail record from the master's in-memory store: a record that
    /// was already persisted is marked rsDeleted, one that was never saved is
    /// removed outright.
    [TKXPath('/detail/{Index}/delete')] [TKXPOST] [TKXNotPublic]
    procedure HandleDetailDelete([TKXPathParam('ViewName')] const AViewName: string;
      [TKXPathParam('Index')] const AIndex: Integer); virtual;
    /// Execute a tool view (Controller/ToolViews or EditController/ToolViews).
    /// The tool controller writes its own response (download stream or HTML).
    [TKXPath('/tool/{ToolName}')] [TKXPOST] [TKXNotPublic]
    procedure HandleTool([TKXPathParam('ViewName')] const AViewName: string;
      [TKXPathParam('ToolName')] const AToolName: string); virtual;
    /// Store an uploaded file in a per-session temp dir before the form is
    /// saved; returns JSON {"ok":true,"temp":"<name>"}.
    [TKXPath('/upload/{FieldName}')] [TKXPOST]
    procedure HandleTempUpload([TKXPathParam('ViewName')] const AViewName: string;
      [TKXPathParam('FieldName')] const AFieldName: string); virtual;
    /// Apply a single changed field to the session record (no save), letting
    /// AfterFieldChange rules fire, then return JSON of the fields that changed
    /// as a side effect.
    [TKXPath('/notify/{FieldName}')] [TKXPOST]
    procedure HandleNotifyChange([TKXPathParam('ViewName')] const AViewName: string;
      [TKXPathParam('FieldName')] const AFieldName: string); virtual;
    /// Serve a BLOB/image or FileReference field as binary (inline or download).
    /// [TKXNavigable]: reachable by a top-level navigation — the client opens
    /// downloads via window.open and renders previews via <img>/<iframe> src,
    /// neither of which can send the X-KittoX header.
    [TKXPath('/blob/{FieldName}')] [TKXGET] [TKXNavigable]
    procedure HandleBlob([TKXPathParam('ViewName')] const AViewName: string;
      [TKXPathParam('FieldName')] const AFieldName: string); virtual;
  end;

implementation

uses
  System.SysUtils,
  System.Classes,
  System.StrUtils,
  System.NetEncoding,
  System.Types,
  System.Math,
  System.Variants,
  System.IOUtils,
  System.Generics.Collections,
  Web.HTTPApp,
  EF.Tree,
  EF.Logger,
  EF.Sys,
  EF.StrUtils,
  EF.SQL,
  EF.JSON,
  EF.Localization,
  Kitto.Rules,
  Kitto.Auth,
  Kitto.AccessControl,
  Kitto.Notification.Jobs,
  Kitto.Notification.ToolJob,
  Kitto.Metadata.Models,
  Kitto.Web.Request,
  Kitto.Web.Session,
  Kitto.Web.Response,
  Kitto.Html.Response,
  Kitto.Html.Base,
  Kitto.Html.Utils,
  Kitto.Html.Controller,
  Kitto.Html.Panel,
  Kitto.Html.Form,
  Kitto.Html.Wizard,
  Kitto.Rules.Wizard,
  Kitto.Html.DataPanel,
  Kitto.Html.List,
  Kitto.Html.GridPanel,
  Kitto.Html.GroupingList,
  Kitto.Html.TemplateDataPanel,
  Kitto.Html.Filters,
  Kitto.Web.Application,
  Kitto.Chat.Prefill,
  Kitto.Web.Routing.Registry,
  Kitto.Config;

/// <summary>
///  AText as the body of a single-quoted JavaScript string: backslash, quotes
///  and line ends escaped, and the characters that would end the string's
///  container (a <c>script</c> element, an attribute) written as escapes. A
///  value of the request goes through here before it is written into script;
///  inside an attribute the result is then HTML-encoded as well.
/// </summary>
function JsStringBody(const AText: string): string;
var
  LChar: Char;
  LBuilder: TStringBuilder;
begin
  LBuilder := TStringBuilder.Create(Length(AText) + 8);
  try
    for LChar in AText do
      case LChar of
        '\': LBuilder.Append('\\');
        '''': LBuilder.Append('\x27');
        '"': LBuilder.Append('\x22');
        '<': LBuilder.Append('\x3C');
        '>': LBuilder.Append('\x3E');
        #13: LBuilder.Append('\r');
        #10: LBuilder.Append('\n');
        #$2028: LBuilder.Append('\u2028');
        #$2029: LBuilder.Append('\u2029');
      else
        if LChar < ' ' then
          LBuilder.Append(' ')
        else
          LBuilder.Append(LChar);
      end;
    Result := LBuilder.ToString;
  finally
    LBuilder.Free;
  end;
end;

/// <summary>
///  Records a failed save in the log. Without this the message reaches the
///  browser and nowhere else, which leaves nothing to look at once the dialog
///  is closed - and nothing at all when the failure is reported second-hand.
///  Logged at LOG_ALWAYS, the only level no configuration filters out: it used
///  to be LOG_HIGH, which reads like 'important' and means 'verbose', so the
///  line was written only when Level was raised to 'high' or beyond -- never in
///  the default configuration, which is exactly the one a failure is reported
///  from.
/// </summary>
procedure LogSaveError(const AException: Exception);
begin
  // Whatever the save stored on disk goes, and the old files stay: the
  // record still names them (TKWebApplication.SettlePendingFiles).
  TKWebApplication.SettlePendingFiles(False);
  TEFLogger.Instance.LogFmt('Save failed: %s: %s',
    [AException.ClassName, AException.Message], TEFLogger.LOG_ALWAYS);
end;

/// <summary>
///  Serializes a record's key as the "name=value&..." string used by the form's
///  _key hidden field and by the grid's openForm calls (URL-encoded values).
///  Same shape produced by TKXFormPanelController when rendering the form.
/// </summary>
function BuildRecordKeyString(const ARecord: TKViewTableRecord;
  const AViewTable: TKViewTable): string;
var
  I: Integer;
  LField: TKViewField;
  LRecordField: TKViewTableField;
begin
  Assert(Assigned(ARecord), 'Assigned(ARecord)');
  Assert(Assigned(AViewTable), 'Assigned(AViewTable)');

  Result := '';
  for I := 0 to AViewTable.FieldCount - 1 do
  begin
    LField := AViewTable.Fields[I];
    if not LField.IsKey then
      Continue;
    LRecordField := ARecord.FindField(LField.AliasedName);
    if not Assigned(LRecordField) then
      Continue;
    if Result <> '' then
      Result := Result + '&';
    Result := Result + TNetEncoding.URL.Encode(LField.AliasedName) + '=' +
      TNetEncoding.URL.Encode(LRecordField.AsString);
  end;
end;

/// <summary>
///  Puts ARecord in AState through the public transitions (the state field
///  itself is private to the store).
/// </summary>
procedure SetRecordState(const ARecord: TKRecord; const AState: TKRecordState);
begin
  case AState of
    rsNew: ARecord.MarkAsNew;
    rsDirty:
    begin
      ARecord.MarkAsClean;
      ARecord.MarkAsModified;
    end;
    rsDeleted: ARecord.MarkAsDeleted;
  else
    ARecord.MarkAsClean;
  end;
end;

/// <summary>
///  The detail store of ARecord that corresponds to ASource: the one at the
///  same position if it is on the same model, else the first on that model.
///  The two records may come from different views (the master view's detail
///  table and the detail view), whose detail tables need not be in the same
///  order.
/// </summary>
function FindMatchingDetailStore(const ARecord: TKViewTableRecord;
  const AIndex: Integer; const AModelName: string): TKViewTableStore;
var
  I: Integer;
begin
  if (AIndex < ARecord.DetailStoreCount) and
    SameText(ARecord.DetailStores[AIndex].ViewTable.ModelName, AModelName) then
    Exit(ARecord.DetailStores[AIndex]);
  for I := 0 to ARecord.DetailStoreCount - 1 do
    if SameText(ARecord.DetailStores[I].ViewTable.ModelName, AModelName) then
      Exit(ARecord.DetailStores[I]);
  Result := nil;
end;

/// <summary>
///  Copies the detail rows of ASource into ADest, at every depth, with their
///  state (new, modified, deleted, clean): ADest's detail stores end up holding
///  what ASource's hold. ADest's stores must be empty.
/// </summary>
/// <remarks>
///  Values are copied field by field into fields that ADest's own stores
///  create. Assign would clone the fields together with their header field,
///  which belongs to the SOURCE store: once that store is freed (a detail
///  form that is closed) the copied fields would point into freed memory.
/// </remarks>
procedure CopyDetailRows(const ASource, ADest: TKViewTableRecord);
var
  I: Integer;
  LDestStore, LSourceStore: TKViewTableStore;
begin
  if ASource.DetailStoreCount = 0 then
    Exit;
  ADest.EnsureDetailStores;
  for I := 0 to ADest.DetailStoreCount - 1 do
  begin
    LDestStore := ADest.DetailStores[I];
    LSourceStore := FindMatchingDetailStore(ASource, I, LDestStore.ViewTable.ModelName);
    if not Assigned(LSourceStore) then
      Continue;
    Assert(LDestStore.RecordCount = 0,
      Format('CopyDetailRows: store %s of the destination is not empty (%d rows)',
        [LDestStore.ViewTable.ModelName, LDestStore.RecordCount]));
    LDestStore.DoWithChangeNotificationsDisabled(
      procedure
      var
        R, K: Integer;
        LSourceRecord, LDestRecord: TKViewTableRecord;
        LSourceField: TKViewTableField;
      begin
        for R := 0 to LSourceStore.RecordCount - 1 do
        begin
          LSourceRecord := LSourceStore.Records[R];
          LDestRecord := LDestStore.Records.AppendAndInitialize;
          for K := 0 to LDestRecord.FieldCount - 1 do
          begin
            LSourceField := LSourceRecord.FindField(LDestRecord.Fields[K].FieldName);
            if Assigned(LSourceField) then
              LDestRecord.Fields[K].AssignValue(LSourceField);
          end;
          SetRecordState(LDestRecord, LSourceRecord.State);
          CopyDetailRows(LSourceRecord, LDestRecord);
        end;
      end);
    LDestStore.IsLoaded := LSourceStore.IsLoaded;
  end;
end;

/// <summary>
///  Makes sure the detail stores of ARecord - a row of a master's detail
///  store, about to be opened in its own form - hold its detail rows: read
///  from the database the first time, as they are in memory afterwards. A row
///  that is not in the database yet has nothing to read.
/// </summary>
procedure EnsureDetailRowsLoaded(const ARecord: TKViewTableRecord);
var
  I: Integer;
  LStore: TKViewTableStore;
begin
  ARecord.EnsureDetailStores;
  for I := 0 to ARecord.DetailStoreCount - 1 do
  begin
    LStore := ARecord.DetailStores[I];
    if LStore.IsLoaded then
      Continue;
    if (ARecord.State = rsNew) or not LStore.ViewTable.HasModelDetailReference then
      LStore.IsLoaded := True
    else if LStore.RecordCount = 0 then
      LStore.Load
    else
      // Rows put there by something that did not read the database first (a
      // rule): reading now would throw them away, so they are taken as they are.
      LStore.IsLoaded := True;
  end;
end;

/// <summary>
///  Takes the detail stores away from ARecord, which is left with none, and
///  hands them to the caller (who owns them from then on).
/// </summary>
function DetachDetailStores(const ARecord: TKViewTableRecord): TObjectList<TKStore>;
var
  LList: TObjectList<TKStore>;
begin
  Result := TObjectList<TKStore>.Create(True);
  if ARecord.DetailStoreCount = 0 then
    Exit;
  LList := ARecord.GetDetailStoreList;
  while LList.Count > 0 do
    Result.Add(LList.Extract(LList[0]));
end;

/// <summary>
///  Frees the detail stores ARecord has now and gives it back AStores (taken by
///  DetachDetailStores), which ARecord owns again.
/// </summary>
procedure ReattachDetailStores(const ARecord: TKViewTableRecord;
  const AStores: TObjectList<TKStore>);
var
  LList: TObjectList<TKStore>;
begin
  LList := ARecord.GetDetailStoreList;
  LList.Clear;
  while AStores.Count > 0 do
    LList.Add(AStores.Extract(AStores[0]));
end;

{ TKXViewHandlerBase }

procedure TKXViewHandlerBase.OnBeforeSave(const ARecord: TKViewTableRecord;
  const AIsInsert: Boolean);
begin
end;

procedure TKXViewHandlerBase.OnAfterSave(const ARecord: TKViewTableRecord;
  const AIsInsert: Boolean);
begin
end;

procedure TKXViewHandlerBase.OnBeforeDelete(const ARecord: TKViewTableRecord);
begin
end;

procedure TKXViewHandlerBase.OnAfterDelete(const ARecord: TKViewTableRecord);
begin
end;

function TKXViewHandlerBase.FindPendingDetailRecord(
  const AKeyStr: string): TKViewTableRecord;
var
  LMasterViewName: string;
  LIndexStr: string;
  LIndex: Integer;
  LSessionStore: TKViewTableStore;
  LDetailStore: TKViewTableStore;
  LKeyParts, LPair: TArray<string>;
  LFieldName, LFieldValue: string;
  I, K: Integer;
begin
  Result := nil;
  if AKeyStr = '' then
    Exit;
  LMasterViewName := TNetEncoding.URL.Decode(
    TKWebRequest.Current.GetQueryField('masterView'));
  LIndexStr := TKWebRequest.Current.GetQueryField('detailIndex');
  if (LMasterViewName = '') or not TryStrToInt(LIndexStr, LIndex) or (LIndex < 0) then
    Exit;

  LSessionStore := TKWebSession.Current.FindStore(LMasterViewName);
  if not Assigned(LSessionStore) or (LSessionStore.RecordCount = 0) then
    Exit;
  if LSessionStore.Records[0].DetailStoreCount <= LIndex then
    Exit;
  LDetailStore := TKViewTableStore(LSessionStore.Records[0].DetailStores[LIndex]);

  // Same matching as HandleDetailSave: every field named in the key must be
  // present and equal, and a row already marked deleted is not a candidate.
  LKeyParts := AKeyStr.Split(['&']);
  for I := 0 to LDetailStore.RecordCount - 1 do
  begin
    var LCandidate := LDetailStore.Records[I];
    if LCandidate.State = rsDeleted then
      Continue;
    var LMatch := True;
    for K := 0 to Length(LKeyParts) - 1 do
    begin
      LPair := LKeyParts[K].Split(['=']);
      if Length(LPair) = 2 then
      begin
        LFieldName := TNetEncoding.URL.Decode(LPair[0]);
        LFieldValue := TNetEncoding.URL.Decode(LPair[1]);
        var LF := LCandidate.FindField(LFieldName);
        if not Assigned(LF) or (LF.AsString <> LFieldValue) then
        begin
          LMatch := False;
          Break;
        end;
      end;
    end;
    if LMatch then
      Exit(LCandidate);
  end;
end;

function TKXViewHandlerBase.CombineWithViewFilter(const AView: TKView;
  const AFilter: string): string;
var
  LViewFilter: string;
begin
  Result := AFilter;
  if not Assigned(AView) then
    Exit;
  LViewFilter := AView.GetExpandedString('Controller/FilterExpression');
  if LViewFilter = '' then
    Exit;
  if Result = '' then
    Result := '(' + LViewFilter + ')'
  else
    Result := '(' + Result + ') and (' + LViewFilter + ')';
end;

procedure TKXViewHandlerBase.RenderFormStoreLost(const AViewName: string);
begin
  TEFLogger.Instance.LogFmt('Form session store not found for view %s (session renewed?)',
    [AViewName], TEFLogger.LOG_DETAILED);
  TKWebApplication.Current.RenderErrorDialog(
    _('This form is no longer open on the server, because the session has expired. Close it and open it again.'),
    False, 410);
end;

procedure TKXViewHandlerBase.HandleEnterEdit(const AViewName: string);
begin
  // Apply edit-record rules when transitioning from ViewMode to EditMode.
  // The client calls this before enabling the form fields.
  var LStore := TKWebSession.Current.FindStore(AViewName);
  if Assigned(LStore) and (LStore.RecordCount > 0) then
    LStore.Records[0].ApplyEditRecordRules;
  TKXWebResponse.Current.SendFragment('');
end;

procedure TKXViewHandlerBase.HandleFormClose(const AViewName: string);
begin
  // Release session store when the form is cancelled/closed without saving.
  TKWebSession.Current.UnregisterStore(AViewName);
  TKXWebResponse.Current.SendFragment('');
end;

procedure TKXViewHandlerBase.HandleView(const AViewName: string);
var
  LApp: TKWebApplication;
  LView: TKView;
  LController: IKXController;
  LObject: TKXComponent;
  LHtml: string;

  procedure AdjustForContext;
  begin
    LApp.AdjustControllerForContext(LController);
  end;

begin
  LApp := TKWebApplication.Current;
  // Note: do NOT use FindViewOrSetNotFound here — when the YAML lookup fails this
  // handler has a fallback path (treat AViewName as a controller class id, used
  // by inline views like "Controller: Logout" in tree menus); a premature 404
  // must not stick to a successful fallback.
  LView := LApp.Config.Views.FindView(AViewName);
  if Assigned(LView) then
  begin
    if not LApp.IsViewAccessGranted(LView, ACM_VIEW) then
      Exit;
    try
      // Resolve which controller renders this view through the SHARED
      // application logic -- the same call the home page and the KIDEX live
      // preview use (TKWebApplication.CreateControllerForView) -- so the route is
      // unified and the two paths cannot diverge (which is what let a view render
      // one way here and another way as a page).
      LController := LApp.CreateControllerForView(LView);
      // Standalone Form views load their record here; a no-op for anything else.
      LApp.PrepareStandaloneFormRecord(AViewName, LView, LController);
      LController.Display;
      AdjustForContext;
      LHtml := LController.Render;

      // Wizard modal: replace generic dialog id/close with wizard-specific ones.
      if (LController.AsObject is TKXWizardController) and
        (LController.AsObject as TKXPanelControllerBase).IsModal then
      begin
        LHtml := ReplaceStr(LHtml,
          'id="kx-' + AViewName + '"',
          'id="kx-form-overlay-' + AViewName + '"');
        LHtml := ReplaceStr(LHtml,
          'onclick="this.closest(''.kx-dialog-overlay'').remove();"',
          'onclick="kxWizard.cancel(''' + AViewName + ''');"');
      end;
    except
      on E: Exception do
        LHtml := Format(
          '<div class="kx-msgbox-overlay" onclick="this.remove()">' +
            '<div class="kx-msgbox-dialog" onclick="event.stopPropagation()">' +
              '<div class="kx-msgbox-header kx-msgbox-error">' +
                '<div class="kx-msgbox-icon kx-msgbox-icon-error"></div>' +
                '<span>%s</span>' +
              '</div>' +
              '<div class="kx-msgbox-body">%s</div>' +
              '<div class="kx-msgbox-footer">' +
                '<button onclick="this.closest(''.kx-msgbox-overlay'').remove()">OK</button>' +
              '</div>' +
            '</div>' +
          '</div>',
          [TNetEncoding.HTML.Encode(AViewName),
           TNetEncoding.HTML.Encode(E.Message)]);
    end;
    TKXWebResponse.Current.SendFragment(LHtml);
  end
  else
  begin
    // No named view found. Treat AViewName as a controller type
    // (used by inline views like "Controller: Logout" in tree menus).
    try
      LObject := TKXControllerRegistry.Instance.GetClass(AViewName).Create;
    except
      // Neither YAML view nor registered controller class — genuine 404.
      if Assigned(TKWebResponse.Current) then
        TKWebResponse.Current.StatusCode := 404;
      TEFLogger.Instance.LogFmt('View not found: "%s"', [AViewName],
        TEFLogger.LOG_DETAILED);
      Exit;
    end;
    try
      if Supports(LObject, IKXController, LController) then
      begin
        LObject := nil; // Interface owns the object now; prevent double-free in except
        LController.Display;
        LHtml := LController.Render;
        TKXWebResponse.Current.SendFragment(LHtml);
      end
      else
        FreeAndNil(LObject);
    except
      FreeAndNil(LObject);
      raise;
    end;
  end;
end;

procedure TKXViewHandlerBase.HandleData(const AViewName: string);
var
  LApp: TKWebApplication;
  LView: TKView;
  LDataView: TKDataView;
  LViewTable: TKViewTable;
  LStore: TKViewTableStore;
  LTotal: Integer;
  LStart, LLimit: Integer;
  LSort, LDir: string;
  LFilterExpr, LSortExpr: string;
  LControllerNode: TEFNode;
  LViewField: TKViewField;
  LHtml: string;
  LViewAlias: string;
  LUrlViewName: string;
  LIsGroupingList: Boolean;
  LPagingTools: Boolean;
  LGroupingFieldName: string;
  LGroupingNode: TEFNode;
  LSortFieldNames: TStringDynArray;
  I: Integer;
begin
  LApp := TKWebApplication.Current;
  LView := LApp.FindViewOrSetNotFound(AViewName);
  if not Assigned(LView) then
    Exit;
  if not LApp.IsViewAccessGranted(LView, ACM_VIEW) then
    Exit;
  if not LApp.RequireDataView(LView) then Exit;

  LDataView := TKDataView(LView);
  LViewTable := LDataView.MainTable;
  if not Assigned(LViewTable) then
    Exit;

  // Detect GroupingList or TemplateDataPanel controller
  LIsGroupingList := SameText(LView.GetString('Controller'), 'GroupingList');

  // IsLarge drives the default: PagingTools = IsLarge.
  LPagingTools := LViewTable.GetBoolean('Controller/PagingTools', LViewTable.IsLarge);

  // Read viewAlias from hidden state (set by lookup mode)
  LViewAlias := TKWebRequest.Current.GetField('viewAlias');
  if LViewAlias <> '' then
    LUrlViewName := AViewName   // use real view name for URLs
  else
  begin
    LViewAlias := AViewName;    // no alias: use AViewName for both
    LUrlViewName := '';
  end;

  // Read query parameters
  LStart := StrToIntDef(TKWebRequest.Current.GetField('start'), 0);
  if LPagingTools then
    LLimit := StrToIntDef(TKWebRequest.Current.GetField('limit'),
      LViewTable.GetInteger('Controller/PagingTools/PageRecordCount', DEFAULT_PAGE_RECORD_COUNT))
  else
    LLimit := 0;
  LSort := TKWebRequest.Current.GetField('sort');
  LDir := TKWebRequest.Current.GetField('dir');

  // Filter expression from the filter panel's current values (f_N fields);
  // the same one the chart and calendar endpoints apply.
  LControllerNode := LView.FindNode('Controller');
  LFilterExpr := BuildRequestFilterExpression(LControllerNode);

  // Lookup mode: also apply the calling reference field's LookupFilter, so a
  // dedicated IsLookup grid honors the same restriction as the inline combo
  // (e.g. {MasterRecord.PaganteId}). Persisted via cv/cf in the hidden state.
  begin
    var LLookupCtxFilter := TKXListPanelController.GetLookupContextFilter;
    if LLookupCtxFilter <> '' then
    begin
      if LFilterExpr = '' then
        LFilterExpr := LLookupCtxFilter
      else
        LFilterExpr := '(' + LFilterExpr + ') and (' + LLookupCtxFilter + ')';
    end;
  end;

  // GroupingList: override sort and paging
  if LIsGroupingList then
  begin
    LGroupingNode := LViewTable.FindNode('Controller/Grouping');
    LGroupingFieldName := '';
    if Assigned(LGroupingNode) then
      LGroupingFieldName := LGroupingNode.GetExpandedString('FieldName');

    // Build sort from SortFieldNames or grouping field
    LSortExpr := '';
    LSortFieldNames := LViewTable.GetStringArray('Controller/Grouping/SortFieldNames');
    if Length(LSortFieldNames) > 0 then
    begin
      for I := Low(LSortFieldNames) to High(LSortFieldNames) do
        LSortFieldNames[I] := LViewTable.FieldByName(LSortFieldNames[I]).QualifiedDBNameOrExpression;
      LSortExpr := Join(LSortFieldNames, ', ');
    end
    else if LGroupingFieldName <> '' then
    begin
      LViewField := LViewTable.FindField(LGroupingFieldName);
      if Assigned(LViewField) then
        LSortExpr := LViewField.QualifiedDBNameOrExpression;
    end;

    // Load ALL records (no paging)
    LStore := LViewTable.CreateStore;
    try
      LStore.Load(LFilterExpr, LSortExpr, 0, 0);

      // Build grouped rows only (no pager OOB)
      LHtml := TKXGroupingListController.BuildGroupedRows(
        LStore, LViewTable, LViewAlias, LGroupingFieldName,
        LGroupingNode, LUrlViewName, LViewTable.FindLayout('Grid')) +
        // OOB: hidden state (update filter state, no paging)
        TKXListPanelController.BuildHiddenState(LViewAlias, 0, '', '', LUrlViewName);

      LHtml := ReplaceStr(LHtml,
        'id="kx-list-state-' + LViewAlias + '"',
        'id="kx-list-state-' + LViewAlias + '" hx-swap-oob="true"');

      TKXWebResponse.Current.SendFragment(LHtml);
    finally
      FreeAndNil(LStore);
    end;
  end
  else if SameText(LView.GetString('Controller'), 'TemplateDataPanel') then
  begin
    // TemplateDataPanel: re-render template with all records (no paging)
    LSortExpr := '';
    begin
      var LTplSortFieldNames := LViewTable.GetStringArray('Controller/SortFieldNames');
      if Length(LTplSortFieldNames) > 0 then
      begin
        for I := Low(LTplSortFieldNames) to High(LTplSortFieldNames) do
          LTplSortFieldNames[I] := LViewTable.FieldByName(LTplSortFieldNames[I]).QualifiedDBNameOrExpression;
        LSortExpr := Join(LTplSortFieldNames, ', ');
      end;
    end;

    LStore := LViewTable.CreateStore;
    try
      LStore.Load(LFilterExpr, LSortExpr, 0, 0);

      LHtml := TKXTemplateDataPanelController.BuildTemplateContent(
        LStore, LViewTable, LView.FindNode('Controller'), LViewAlias) +
        // OOB: hidden state (update filter state, no paging)
        TKXListPanelController.BuildHiddenState(LViewAlias, 0, '', '', LUrlViewName);

      LHtml := ReplaceStr(LHtml,
        'id="kx-list-state-' + LViewAlias + '"',
        'id="kx-list-state-' + LViewAlias + '" hx-swap-oob="true"');

      TKXWebResponse.Current.SendFragment(LHtml);
    finally
      FreeAndNil(LStore);
    end;
  end
  else if Assigned(LControllerNode) and
    (LControllerNode.GetString('TemplateFileName') <> '') then
  begin
    // List + TemplateFileName — re-render selectable cards (paged if PageRecordCount defined)
    LSortExpr := '';
    begin
      var LCardSortFieldNames := LViewTable.GetStringArray('Controller/SortFieldNames');
      if Length(LCardSortFieldNames) > 0 then
      begin
        for I := Low(LCardSortFieldNames) to High(LCardSortFieldNames) do
          LCardSortFieldNames[I] := LViewTable.FieldByName(LCardSortFieldNames[I]).QualifiedDBNameOrExpression;
        LSortExpr := Join(LCardSortFieldNames, ', ');
      end;
    end;

    // Paging: only when PagingTools is enabled
    if LPagingTools then
    begin
      var LCardPageSize := LViewTable.GetInteger('Controller/PagingTools/PageRecordCount', DEFAULT_PAGE_RECORD_COUNT);
      LStart := StrToIntDef(TKWebRequest.Current.GetField('start'), 0);
      LLimit := LCardPageSize;
    end
    else
    begin
      LStart := 0;
      LLimit := 0;
    end;

    LStore := LViewTable.CreateStore;
    try
      LTotal := LStore.Load(LFilterExpr, LSortExpr, LStart, LLimit);

      LHtml := TKXTemplateDataPanelController.BuildSelectableCards(
        LStore, LViewTable, LControllerNode,
        LViewAlias);

      // Pager OOB (only when PagingTools is enabled)
      if LPagingTools then
      begin
        LHtml := LHtml +
          TKXListPanelController.BuildPager(LViewAlias, LTotal, LStart, LLimit, LUrlViewName);
        LHtml := ReplaceStr(LHtml,
          'id="kx-list-pager-' + LViewAlias + '"',
          'id="kx-list-pager-' + LViewAlias + '" hx-swap-oob="true"');
      end;

      // OOB: hidden state
      LHtml := LHtml +
        TKXListPanelController.BuildHiddenState(LViewAlias, LLimit, '', '', LUrlViewName);

      LHtml := ReplaceStr(LHtml,
        'id="kx-list-state-' + LViewAlias + '"',
        'id="kx-list-state-' + LViewAlias + '" hx-swap-oob="true"');

      TKXWebResponse.Current.SendFragment(LHtml);
    finally
      FreeAndNil(LStore);
    end;
  end
  else
  begin
    // Standard List controller: paged data with (possibly multi-column) sort
    LSortExpr := LApp.BuildSortExpression(LViewTable, LSort, LDir);

    // Load data
    LStore := LViewTable.CreateStore;
    try
      LTotal := LStore.Load(LFilterExpr, LSortExpr, LStart, LLimit);

      // Main target content: raw rows (swapped into tbody via hx-target),
      // plus OOB updates for pager and state.
      LHtml :=
        TKXGridPanelController.BuildDataRows(LStore, LViewTable, LViewAlias, LUrlViewName,
          LViewTable.FindLayout('Grid'));

      // OOB: pager (only when PagingTools is enabled)
      if LPagingTools then
      begin
        LHtml := LHtml +
          TKXListPanelController.BuildPager(LViewAlias, LTotal, LStart, LLimit, LUrlViewName);
        LHtml := ReplaceStr(LHtml,
          'id="kx-list-pager-' + LViewAlias + '"',
          'id="kx-list-pager-' + LViewAlias + '" hx-swap-oob="true"');
      end;

      // OOB: hidden state (updates sort/dir)
      LHtml := LHtml +
        TKXListPanelController.BuildHiddenState(LViewAlias, LLimit, LSort, LDir, LUrlViewName);

      LHtml := ReplaceStr(LHtml,
        'id="kx-list-state-' + LViewAlias + '"',
        'id="kx-list-state-' + LViewAlias + '" hx-swap-oob="true"');

      TKXWebResponse.Current.SendFragment(LHtml);
    finally
      FreeAndNil(LStore);
    end;
  end;
end;

procedure TKXViewHandlerBase.HandleDelete(const AViewName: string);
var
  LApp: TKWebApplication;
  LView: TKView;
  LDataView: TKDataView;
  LViewTable: TKViewTable;
  LDeleteStore, LStore: TKViewTableStore;
  LRecord: TKViewTableRecord;
  LTotal: Integer;
  LStart, LLimit: Integer;
  LSort, LDir: string;
  LFilterExpr, LSortExpr, LKeyFilter: string;
  LControllerNode: TEFNode;
  LViewField: TKViewField;
  LKeyStr: string;
  LKeyParts: TArray<string>;
  LPair: TArray<string>;
  LFieldName, LFieldValue: string;
  LHtml: string;
  LPagingTools: Boolean;
  I: Integer;
begin
  LApp := TKWebApplication.Current;
  LView := LApp.FindViewOrSetNotFound(AViewName);
  if not Assigned(LView) then
    Exit;
  if not LApp.IsViewAccessGranted(LView, ACM_DELETE) then
    Exit;
  if not LApp.RequireDataView(LView) then Exit;

  LDataView := TKDataView(LView);
  LViewTable := LDataView.MainTable;
  if not Assigned(LViewTable) then
    Exit;

  // IsLarge drives the default: PagingTools = IsLarge.
  LPagingTools := LViewTable.GetBoolean('Controller/PagingTools', LViewTable.IsLarge);

  // Parse key from POST parameter (URL-encoded field=value pairs separated by &)
  LKeyStr := TKWebRequest.Current.GetField('key');
  if LKeyStr = '' then
    Exit;

  // Build SQL filter from key fields (validated against ViewTable)
  LKeyFilter := '';
  LKeyParts := LKeyStr.Split(['&']);
  for I := 0 to Length(LKeyParts) - 1 do
  begin
    LPair := LKeyParts[I].Split(['=']);
    if Length(LPair) = 2 then
    begin
      LFieldName := TNetEncoding.URL.Decode(LPair[0]);
      LFieldValue := TNetEncoding.URL.Decode(LPair[1]);
      // Only accept key fields that exist in the ViewTable (prevents SQL injection)
      LViewField := LViewTable.FindField(LFieldName);
      if Assigned(LViewField) and LViewField.IsKey then
      begin
        if LKeyFilter <> '' then
          LKeyFilter := LKeyFilter + ' and ';
        LKeyFilter := LKeyFilter + LViewField.QualifiedDBNameOrExpression +
          ' = ''' + SQLProtectUserText(ReplaceStr(LFieldValue, '''', '''''')) + '''';
      end;
    end;
  end;

  if LKeyFilter = '' then
    Exit;

  // Load the record to delete, mark as deleted, and save via Model
  LDeleteStore := LViewTable.CreateStore;
  try
    // A delete is the most consequential thing a key can reach: same rule as
    // /form, /save and /blob. See CombineWithViewFilter.
    LDeleteStore.Load(CombineWithViewFilter(LView, LKeyFilter), '', 0, 1);
    if LDeleteStore.RecordCount > 0 then
    begin
      LRecord := LDeleteStore.Records[0];
      LRecord.MarkAsDeleted;
      OnBeforeDelete(LRecord);
      LViewTable.Model.SaveRecord(LRecord, True, nil);
      OnAfterDelete(LRecord);
    end;
  finally
    FreeAndNil(LDeleteStore);
  end;

  // Now return refreshed data (same logic as HandleData).
  LControllerNode := LView.FindNode('Controller');
  LFilterExpr := BuildRequestFilterExpression(LControllerNode);

  // GroupingList: return grouped rows (no paging)
  if SameText(LView.GetString('Controller'), 'GroupingList') then
  begin
    LSortExpr := '';
    begin
      var LSortFieldNames := LViewTable.GetStringArray('Controller/Grouping/SortFieldNames');
      if Length(LSortFieldNames) > 0 then
      begin
        for I := Low(LSortFieldNames) to High(LSortFieldNames) do
          LSortFieldNames[I] := LViewTable.FieldByName(LSortFieldNames[I]).QualifiedDBNameOrExpression;
        LSortExpr := Join(LSortFieldNames, ', ');
      end
      else
      begin
        var LGrpFieldName := LViewTable.GetExpandedString('Controller/Grouping/FieldName');
        if LGrpFieldName <> '' then
        begin
          LViewField := LViewTable.FindField(LGrpFieldName);
          if Assigned(LViewField) then
            LSortExpr := LViewField.QualifiedDBNameOrExpression;
        end;
      end;
    end;

    LStore := LViewTable.CreateStore;
    try
      LStore.Load(LFilterExpr, LSortExpr, 0, 0);
      LHtml := TKXGroupingListController.BuildGroupedRows(
        LStore, LViewTable, AViewName,
        LViewTable.GetExpandedString('Controller/Grouping/FieldName'),
        LViewTable.FindNode('Controller/Grouping'), '',
        LViewTable.FindLayout('Grid')) +
        TKXListPanelController.BuildHiddenState(AViewName, 0, '', '');

      LHtml := ReplaceStr(LHtml,
        'id="kx-list-state-' + AViewName + '"',
        'id="kx-list-state-' + AViewName + '" hx-swap-oob="true"');

      TKXWebResponse.Current.SendFragment(LHtml);
    finally
      FreeAndNil(LStore);
    end;
  end
  else if Assigned(LControllerNode) and
    (LControllerNode.GetString('TemplateFileName') <> '') then
  begin
    // List + TemplateFileName — re-render selectable cards after delete
    LSortExpr := '';
    begin
      var LCardSortFieldNames := LViewTable.GetStringArray('Controller/SortFieldNames');
      if Length(LCardSortFieldNames) > 0 then
      begin
        for I := Low(LCardSortFieldNames) to High(LCardSortFieldNames) do
          LCardSortFieldNames[I] := LViewTable.FieldByName(LCardSortFieldNames[I]).QualifiedDBNameOrExpression;
        LSortExpr := Join(LCardSortFieldNames, ', ');
      end;
    end;

    // Paging: only when PagingTools is enabled
    if LPagingTools then
    begin
      var LCardPageSize := LViewTable.GetInteger('Controller/PagingTools/PageRecordCount', DEFAULT_PAGE_RECORD_COUNT);
      LStart := 0;
      LLimit := LCardPageSize;
    end
    else
    begin
      LStart := 0;
      LLimit := 0;
    end;

    LStore := LViewTable.CreateStore;
    try
      LTotal := LStore.Load(LFilterExpr, LSortExpr, LStart, LLimit);

      LHtml := TKXTemplateDataPanelController.BuildSelectableCards(
        LStore, LViewTable, LControllerNode,
        AViewName);

      // Pager OOB (only when PagingTools is enabled)
      if LPagingTools then
      begin
        LHtml := LHtml +
          TKXListPanelController.BuildPager(AViewName, LTotal, LStart, LLimit);
        LHtml := ReplaceStr(LHtml,
          'id="kx-list-pager-' + AViewName + '"',
          'id="kx-list-pager-' + AViewName + '" hx-swap-oob="true"');
      end;

      // OOB: hidden state
      LHtml := LHtml +
        TKXListPanelController.BuildHiddenState(AViewName, LLimit, '', '');

      LHtml := ReplaceStr(LHtml,
        'id="kx-list-state-' + AViewName + '"',
        'id="kx-list-state-' + AViewName + '" hx-swap-oob="true"');

      TKXWebResponse.Current.SendFragment(LHtml);
    finally
      FreeAndNil(LStore);
    end;
  end
  else
  begin
    // Standard List: refresh after delete
    LStart := 0; // Reset to first page after delete
    if LPagingTools then
      LLimit := StrToIntDef(TKWebRequest.Current.GetField('limit'),
        LViewTable.GetInteger('Controller/PagingTools/PageRecordCount', DEFAULT_PAGE_RECORD_COUNT))
    else
      LLimit := 0;
    LSort := TKWebRequest.Current.GetField('sort');
    LDir := TKWebRequest.Current.GetField('dir');

    LSortExpr := LApp.BuildSortExpression(LViewTable, LSort, LDir);

    // Load data and return response
    LStore := LViewTable.CreateStore;
    try
      LTotal := LStore.Load(LFilterExpr, LSortExpr, LStart, LLimit);
      LHtml :=
        TKXGridPanelController.BuildDataRows(LStore, LViewTable, AViewName, '',
          LViewTable.FindLayout('Grid'));

      // Pager OOB (only when PagingTools is enabled)
      if LPagingTools then
      begin
        LHtml := LHtml +
          TKXListPanelController.BuildPager(AViewName, LTotal, LStart, LLimit);
        LHtml := ReplaceStr(LHtml,
          'id="kx-list-pager-' + AViewName + '"',
          'id="kx-list-pager-' + AViewName + '" hx-swap-oob="true"');
      end;

      LHtml := LHtml +
        TKXListPanelController.BuildHiddenState(AViewName, LLimit, LSort, LDir);

      LHtml := ReplaceStr(LHtml,
        'id="kx-list-state-' + AViewName + '"',
        'id="kx-list-state-' + AViewName + '" hx-swap-oob="true"');

      TKXWebResponse.Current.SendFragment(LHtml);
    finally
      FreeAndNil(LStore);
    end;
  end;
end;

procedure TKXViewHandlerBase.HandleForm(const AViewName: string);
var
  LApp: TKWebApplication;
  LView: TKView;
  LDataView: TKDataView;
  LViewTable: TKViewTable;
  LStore: TKViewTableStore;
  LRecord: TKViewTableRecord;
  LSourceRecord: TKViewTableRecord;
  LPendingRecord: TKViewTableRecord;
  LOperation: string;
  LKeyStr, LKeyFilter: string;
  LKeyParts: TArray<string>;
  LPair: TArray<string>;
  LFieldName, LFieldValue: string;
  LViewField: TKViewField;
  LController: IKXController;
  LFormController: TKXFormPanelController;
  LHtml: string;
  I: Integer;
  LHosted: Boolean;
  LHostIntf: IKXController;
  LRegionNode: TEFNode;
  LRegionName: string;

  // The region of the view's List that hosts a Form ({Region}Controller: Form):
  // its node is the hosted form's config (Width, Layout, ...).
  function FindHostedFormRegion(out ARegionName: string): TEFNode;
  const
    REGIONS: array[0..3] of string = ('East', 'West', 'South', 'North');
  var
    LControllerNode: TEFNode;
    LRegion: string;
  begin
    Result := nil;
    ARegionName := '';
    LControllerNode := LView.FindNode('Controller');
    if not Assigned(LControllerNode) then
      Exit;
    for LRegion in REGIONS do
    begin
      Result := LControllerNode.FindNode(LRegion + 'Controller');
      if Assigned(Result) and SameText(Result.AsString, 'Form') then
      begin
        ARegionName := LRegion;
        Exit;
      end;
    end;
    Result := nil;
  end;

begin
  LApp := TKWebApplication.Current;
  LView := LApp.FindViewOrSetNotFound(AViewName);
  if not Assigned(LView) then
    Exit;
  if not LApp.RequireDataView(LView) then Exit;

  LDataView := TKDataView(LView);
  LViewTable := LDataView.MainTable;
  if not Assigned(LViewTable) then
    Exit;

  // host=1: the form of the current record hosted in a region of the view's
  // List (EastController: Form), swapped by the client into the record panel
  // (kxDataPanel.loadRecord). Same record loading, rules and session store as
  // the dialog; only the rendering differs (bare, no overlay).
  LHosted := TKWebRequest.Current.GetQueryField('host') = '1';

  // Read operation and key from query string
  LOperation := TKWebRequest.Current.GetQueryField('op');
  if LOperation = '' then
    LOperation := 'edit';
  LKeyStr := TKWebRequest.Current.GetQueryField('key');

  // ACL: mode based on the requested form operation.
  if SameText(LOperation, 'new') or SameText(LOperation, 'add') or
     SameText(LOperation, 'dup') then
  begin
    if not LApp.IsViewAccessGranted(LView, ACM_ADD) then Exit;
  end
  else if SameText(LOperation, 'view') then
  begin
    if not LApp.IsViewAccessGranted(LView, ACM_VIEW) then Exit;
  end
  else
  begin
    if not LApp.IsViewAccessGranted(LView, ACM_MODIFY) then Exit;
  end;

  // Create store and load record
  LStore := LViewTable.CreateStore;
  LPendingRecord := nil;
  try
    LRecord := nil;
    if SameText(LOperation, 'edit') or SameText(LOperation, 'view') or
       SameText(LOperation, 'dup') then
    begin
      if LKeyStr = '' then
      begin
        // Writing no response makes the engine answer with its own default
        // body, which is not a fragment. See kxAcceptResponse in kxgrid.js.
        // 400, not 500: nothing failed here, the request arrived without the
        // record it needed.
        LApp.RenderErrorDialog(_('No record was selected.'), False, 400);
        Exit;
      end;

      // A confirmed but unsaved detail row is only in the master's in-memory
      // store. Its values are shown as they stand; the save goes through
      // HandleDetailSave, which finds the same row by the same key.
      LPendingRecord := FindPendingDetailRecord(LKeyStr);
      if Assigned(LPendingRecord) then
      begin
        LRecord := LStore.Records.AppendAndInitialize;
        LRecord.Assign(LPendingRecord);
      end;

      // Build SQL filter from key
      LKeyFilter := '';
      LKeyParts := LKeyStr.Split(['&']);
      for I := 0 to Length(LKeyParts) - 1 do
      begin
        LPair := LKeyParts[I].Split(['=']);
        if Length(LPair) = 2 then
        begin
          LFieldName := TNetEncoding.URL.Decode(LPair[0]);
          LFieldValue := TNetEncoding.URL.Decode(LPair[1]);
          LViewField := LViewTable.FindField(LFieldName);
          if Assigned(LViewField) and LViewField.IsKey then
          begin
            if LKeyFilter <> '' then
              LKeyFilter := LKeyFilter + ' and ';
            LKeyFilter := LKeyFilter + LViewField.QualifiedDBNameOrExpression +
              ' = ''' + SQLProtectUserText(ReplaceStr(LFieldValue, '''', '''''')) + '''';
          end;
        end;
      end;

      // A pending row has no counterpart to select, so the query is skipped.
      if not Assigned(LRecord) then
      begin
        if LKeyFilter = '' then
        begin
          // 409: the request conflicts with the state of the data, it is not a
          // server failure.
          LApp.RenderErrorDialog(_('The record cannot be identified.'), False, 409);
          Exit;
        end;

        // The key alone is not enough: the view's own filter must constrain which
        // record that key may reach. See CombineWithViewFilter.
        LStore.Load(CombineWithViewFilter(LView, LKeyFilter), '', 0, 1);
        if LStore.RecordCount > 0 then
          LRecord := LStore.Records[0]
        else
        begin
          LApp.RenderErrorDialog(_('The record is no longer available.'), False, 409);
          Exit;
        end;
      end;

      if SameText(LOperation, 'edit') then
        LRecord.ApplyEditRecordRules
      else if SameText(LOperation, 'dup') then
      begin
        // Duplicate: apply the rules to the source record, then work on a brand
        // new record initialized with its values (key excluded). The source is
        // dropped from the store so that the form - and the subsequent save -
        // sees the clone as Records[0]. Mirrors Kitto1's
        // TKExtFormPanelController.InitFlags ('Dup' branch), where the source
        // record was cloned into FCloneValues and StoreRecord was replaced by
        // ServerStore.AppendRecord(nil).
        LRecord.ApplyDuplicateRecordRules;
        LSourceRecord := LRecord;
        LRecord := LStore.Records.AppendAndInitialize;
        LRecord.InitAsCloneOf(LSourceRecord);
        LStore.Records.Remove(LSourceRecord);
      end;
    end
    else if SameText(LOperation, 'add') then
    begin
      // Create new record with defaults (macro-expanded)
      LRecord := LStore.Records.AppendAndInitialize;
      var LAddDefaults := LViewTable.GetDefaultValues;
      try
        LRecord.ReadFromNode(LAddDefaults);
      finally
        FreeAndNil(LAddDefaults);
      end;
      LRecord.ApplyNewRecordRules;

      // FK pre-fill from a detail-grid add (fkField + masterKey query params).
      begin
        var LFKFieldName := TNetEncoding.URL.Decode(
          TKWebRequest.Current.GetQueryField('fkField'));
        var LMasterKey := TNetEncoding.URL.Decode(
          TKWebRequest.Current.GetQueryField('masterKey'));
        if (LFKFieldName <> '') and (LMasterKey <> '') then
        begin
          var LRefViewField := LViewTable.FindField(LFKFieldName);
          if Assigned(LRefViewField) and LRefViewField.IsReference and
             Assigned(LRefViewField.ModelField) and
             Assigned(LRefViewField.ModelField.ReferencedModel) then
          begin
            var LFKColumns := LRefViewField.ModelField.GetFieldNames;
            var LMasterKeyNames :=
              LRefViewField.ModelField.ReferencedModel.GetKeyFieldNames;
            var LMKMap := TDictionary<string, string>.Create;
            try
              var LMKParts := LMasterKey.Split(['&']);
              for var K := 0 to Length(LMKParts) - 1 do
              begin
                var LMKPair := LMKParts[K].Split(['=']);
                if Length(LMKPair) = 2 then
                  LMKMap.AddOrSetValue(
                    TNetEncoding.URL.Decode(LMKPair[0]),
                    TNetEncoding.URL.Decode(LMKPair[1]));
              end;
              for var K := 0 to Min(Length(LFKColumns),
                                    Length(LMasterKeyNames)) - 1 do
              begin
                var LMKValue: string;
                if LMKMap.TryGetValue(LMasterKeyNames[K], LMKValue) then
                begin
                  var LFKRecField := LRecord.FindField(LFKColumns[K]);
                  if Assigned(LFKRecField) then
                    LFKRecField.AsString := LMKValue
                  else
                    LRecord.GetNode(LFKColumns[K]).AsString := LMKValue;
                end;
              end;
            finally
              LMKMap.Free;
            end;
          end;
        end;
      end;

      // Values prepared by the help assistant (new_record): written after the
      // defaults and the rules, field by field, only where the user could type.
      // Nothing is saved: the user reads the form and saves it.
      KXChatApplyPrefill(LRecord, LViewTable,
        TKWebRequest.Current.GetQueryField('prefill'));
    end;

    // Detail-grid form context: wire this store to the master record held in
    // the session (registered under the master view name), so {MasterRecord.*}
    // macros in LookupFilter/DefaultFilter resolve when rendering reference
    // lookups on the detail form (e.g. filtering by the master's Pagante).
    // The master record already carries edited field values pushed via
    // NotifyChange, so the filter sees the current selection even before save.
    if Assigned(LStore) then
    begin
      var LMasterViewName := TNetEncoding.URL.Decode(
        TKWebRequest.Current.GetQueryField('masterView'));
      if LMasterViewName <> '' then
      begin
        var LMasterSessionStore := TKWebSession.Current.FindStore(LMasterViewName);
        if Assigned(LMasterSessionStore) and (LMasterSessionStore.RecordCount > 0) then
          LStore.MasterRecord := LMasterSessionStore.Records[0];
      end;
    end;

    // Create form controller (force 'Form' controller type). Hosted: the List
    // host is created too (not rendered) so the form takes its actions and
    // list-level options from it, exactly as at the view's first render, and
    // the form's own config is its region node.
    LHostIntf := nil;
    if LHosted then
    begin
      LRegionNode := FindHostedFormRegion(LRegionName);
      LHostIntf := LApp.CreateControllerForView(LView);
      if not Assigned(LRegionNode)
        or not (LHostIntf.AsObject is TKXDataPanelCompositeController) then
      begin
        LApp.RenderErrorDialog(_('The view does not host a form.'), False, 409);
        Exit;
      end;
      LHostIntf.Display;
      LController := TKXControllerFactory.Instance.CreateController(LView, nil, LRegionNode);
    end
    else
      LController := TKXControllerFactory.Instance.CreateController(LView, nil, nil, 'Form');
    if not (LController is TKXFormPanelController) then
      Exit;
    LFormController := TKXFormPanelController(LController);
    if LHosted then
      LFormController.AttachToHost(
        TKXDataPanelCompositeController(LHostIntf.AsObject), LRegionName);

    LFormController.Operation := LOperation;
    LFormController.FormRecord := LRecord;
    LFormController.Config.SetString('Operation', LOperation);
    LFormController.FKFieldName := TNetEncoding.URL.Decode(
      TKWebRequest.Current.GetQueryField('fkField'));

    LController.Display;
    if LHosted then
      LHtml := LFormController.RenderHostedRecord
    else
    begin
      LApp.AdjustControllerForContext(LController);
      LHtml := LController.Render;

      // Form-specific dialog overlay id + close handler
      LHtml := ReplaceStr(LHtml,
        'id="kx-' + AViewName + '"',
        'id="kx-form-overlay-' + AViewName + '"');
      LHtml := ReplaceStr(LHtml,
        'onclick="this.closest(''.kx-dialog-overlay'').remove();"',
        'onclick="kxForm.cancel(''' + AViewName + ''');"');
    end;

    // Initialize detail stores for master-detail transactional save.
    if Assigned(LRecord) and (LViewTable.DetailTableCount > 0) then
    begin
      LRecord.EnsureDetailStores;
      if Assigned(LPendingRecord) and MatchText(LOperation, ['edit', 'view']) then
      begin
        // A row of a master's detail store, opened in its own form (a project
        // opened from its customer). The form works on a copy, so that Cancel
        // can throw it away; its detail rows are copied too, from the row the
        // master will save - not read from the database, which would show the
        // phases as they were and lose what was changed and confirmed before.
        // Confirming the form copies them back (HandleDetailSave), and the
        // master's Save All writes them, at any depth.
        EnsureDetailRowsLoaded(LPendingRecord);
        CopyDetailRows(LPendingRecord, LRecord);
      end
      // First level only: the detail grids and the transactional save work on
      // the master's own detail stores. The details of each detail record are
      // loaded when that record's form is opened (or on demand by
      // FindDetailStoreByModelName), not for every row up front.
      else if MatchText(LOperation, ['edit', 'view']) then
        LRecord.LoadDetailStores(False)
      else
        // A new record has no rows to read: its stores are complete as they are.
        for I := 0 to LRecord.DetailStoreCount - 1 do
          LRecord.DetailStores[I].IsLoaded := True;
    end;

    // Register store in session for subsequent blob/save/detail requests
    TKWebSession.Current.RegisterStore(AViewName, LStore);
    LStore := nil; // Session owns the store now; prevent finally from freeing it

    TKXWebResponse.Current.SendFragment(LHtml);

    if Assigned(LRecord) then
      LRecord.ApplyAfterShowEditWindowRules;
  finally
    FreeAndNil(LStore);
  end;
end;

procedure TKXViewHandlerBase.HandleSaveCache(const AViewName: string);
var
  LApp: TKWebApplication;
  LStore: TKViewTableStore;
  LRecord: TKViewTableRecord;
  LView: TKView;
  LViewTable: TKViewTable;
  LOperation: string;
  LHtml: string;
  LDefaults: TEFNode;
begin
  LApp := TKWebApplication.Current;

  LStore := TKWebSession.Current.FindStore(AViewName);
  if not Assigned(LStore) then
  begin
    RenderFormStoreLost(AViewName);
    Exit;
  end;

  LView := LApp.FindViewOrSetNotFound(AViewName);
  if not Assigned(LView) then Exit;
  if not LApp.RequireDataView(LView) then Exit;
  LViewTable := TKDataView(LView).MainTable;
  if not Assigned(LViewTable) then
    Exit;

  LOperation := TKWebRequest.Current.GetField('_op');

  // ACL: ADD for new/dup, MODIFY otherwise (empty op = MODIFY).
  if SameText(LOperation, 'add') or SameText(LOperation, 'new') or
     SameText(LOperation, 'dup') then
  begin
    if not LApp.IsViewAccessGranted(LView, ACM_ADD) then Exit;
  end
  else
  begin
    if not LApp.IsViewAccessGranted(LView, ACM_MODIFY) then Exit;
  end;

  try
    if LStore.RecordCount > 0 then
      LRecord := LStore.Records[0]
    else
    begin
      LRecord := LStore.Records.AppendAndInitialize;
      LDefaults := LViewTable.GetDefaultValues;
      try
        LRecord.ReadFromNode(LDefaults);
      finally
        FreeAndNil(LDefaults);
      end;
      LRecord.MarkAsNew;
    end;

    LApp.PopulateRecordFromPost(LRecord, LViewTable, SameText(LOperation, 'add'));

    if LRecord.State = rsClean then
      LRecord.MarkAsModified;

    // AfterConfirm rules may prepare the in-memory details (e.g. fill the
    // detail rows a new master needs) before Save All; onSaveCacheSuccess
    // reloads the detail tabs already displayed, so the user sees them now.
    LRecord.ApplyConfirmRules;

    LHtml := '<script>kxForm.onSaveCacheSuccess(''' + AViewName + ''');</script>';
    TKXWebResponse.Current.SendFragment(LHtml);
  except
    on E: Exception do
    begin
      LogSaveError(E);
      LHtml :=
        '<div class="kx-msgbox-overlay" onclick="this.remove()">' +
          '<div class="kx-msgbox-dialog kx-msgbox-error" onclick="event.stopPropagation()">' +
            '<div class="kx-msgbox-header kx-msgbox-error">' +
              '<div class="kx-msgbox-icon kx-msgbox-icon-error"></div>' +
              '<span>' + TNetEncoding.HTML.Encode(_('Error')) + '</span>' +
              '<button class="kx-msgbox-close" onclick="this.closest(''.kx-msgbox-overlay'').remove()">' + GetIconHTML('close') + '</button>' +
            '</div>' +
            '<div class="kx-msgbox-body">' + TNetEncoding.HTML.Encode(E.Message) + '</div>' +
            '<div class="kx-msgbox-footer">' +
              '<button class="kx-msgbox-btn-yes" onclick="this.closest(''.kx-msgbox-overlay'').remove()">OK</button>' +
            '</div>' +
          '</div>' +
        '</div>';
      TKXWebResponse.Current.SendFragment(LHtml);
    end;
  end;
end;

procedure TKXViewHandlerBase.HandleSave(const AViewName: string);
var
  LApp: TKWebApplication;
  LView: TKView;
  LDataView: TKDataView;
  LViewTable: TKViewTable;
  LStore: TKViewTableStore;
  LRecord: TKViewTableRecord;
  LSourceRecord: TKViewTableRecord;
  LOperation: string;
  LKeyStr, LKeyFilter: string;
  LKeyParts: TArray<string>;
  LPair: TArray<string>;
  LFieldName, LFieldValue: string;
  LViewField: TKViewField;
  LDefaults: TEFNode;
  I: Integer;
  LHtml: string;
  LCloneKey: string;
  LOwnsStore: Boolean;
begin
  LApp := TKWebApplication.Current;
  LView := LApp.FindViewOrSetNotFound(AViewName);
  if not Assigned(LView) then
    Exit;
  if not LApp.RequireDataView(LView) then Exit;

  LDataView := TKDataView(LView);
  LViewTable := LDataView.MainTable;
  if not Assigned(LViewTable) then
    Exit;

  // Read operation and key from POST body
  LOperation := TKWebRequest.Current.GetField('_op');
  if LOperation = '' then
    LOperation := 'edit';
  LKeyStr := TKWebRequest.Current.GetField('_key');

  // ACL: ADD for new/dup commits, MODIFY for edit.
  if SameText(LOperation, 'new') or SameText(LOperation, 'add') or
     SameText(LOperation, 'dup') then
  begin
    if not LApp.IsViewAccessGranted(LView, ACM_ADD) then Exit;
  end
  else
  begin
    if not LApp.IsViewAccessGranted(LView, ACM_MODIFY) then Exit;
  end;

  // Session store (with attached detail stores) if present, else create one.
  LStore := TKWebSession.Current.FindStore(AViewName);
  LOwnsStore := not Assigned(LStore);
  if LOwnsStore then
    LStore := LViewTable.CreateStore;
  try
    try
      // Stays nil for operations handled by neither branch below; the post-save
      // clone step checks it before using it.
      LRecord := nil;
      if SameText(LOperation, 'edit') or SameText(LOperation, 'view') then
      begin
        if LOwnsStore then
        begin
          // No session store: load from DB (fallback)
          if LKeyStr = '' then
            raise Exception.Create(_('Missing record key.'));
          LKeyFilter := '';
          LKeyParts := LKeyStr.Split(['&']);
          for I := 0 to Length(LKeyParts) - 1 do
          begin
            LPair := LKeyParts[I].Split(['=']);
            if Length(LPair) = 2 then
            begin
              LFieldName := TNetEncoding.URL.Decode(LPair[0]);
              LFieldValue := TNetEncoding.URL.Decode(LPair[1]);
              LViewField := LViewTable.FindField(LFieldName);
              if Assigned(LViewField) and LViewField.IsKey then
              begin
                if LKeyFilter <> '' then
                  LKeyFilter := LKeyFilter + ' and ';
                LKeyFilter := LKeyFilter + LViewField.QualifiedDBNameOrExpression +
                  ' = ''' + SQLProtectUserText(ReplaceStr(LFieldValue, '''', '''''')) + '''';
              end;
            end;
          end;
          if LKeyFilter = '' then
            raise Exception.Create(_('Invalid record key.'));
          // The key alone is not enough: the view's own filter must constrain which
          // record that key may reach. See CombineWithViewFilter.
          LStore.Load(CombineWithViewFilter(LView, LKeyFilter), '', 0, 1);
          if LStore.RecordCount = 0 then
            raise Exception.Create(_('Record not found.'));
        end;

        LRecord := LStore.Records[0];

        // SaveAll: record already up-to-date from save-cache, just persist.
        if not SameText(TKWebRequest.Current.GetField('_saveAll'), 'true') then
        begin
          LApp.PopulateRecordFromPost(LRecord, LViewTable, False);
          LRecord.MarkAsModified;
        end;
        OnBeforeSave(LRecord, False);
        LViewTable.Model.SaveRecord(LRecord, True, nil);
        OnAfterSave(LRecord, False);
      end
      else if SameText(LOperation, 'add') or SameText(LOperation, 'dup') then
      begin
        if not LOwnsStore and (LStore.RecordCount > 0) then
        begin
          LRecord := LStore.Records[0];
          // An insert operation must never operate on an already persisted
          // record: that would silently turn the INSERT into an UPDATE of the
          // source row (TKDefaultModel.PersistRecord picks the command from the
          // record state). Reaching this point with a non-new record means the
          // session store was not prepared correctly upstream.
          if not LRecord.IsNew then
            raise Exception.CreateFmt(
              _('Cannot insert a record that is already persisted (operation "%s").'),
              [LOperation]);
          LApp.PopulateRecordFromPost(LRecord, LViewTable, True);
        end
        else
        begin
          // Reached only when the session store is gone (an expired session, or
          // a save posted without the form having been opened first): rebuild a
          // throw-away record the same way HandleForm and HandleView do, so the
          // NewRecord rules run here too. AppendAndInitialize already yields a
          // record in the rsNew state.
          LRecord := LStore.Records.AppendAndInitialize;
          LDefaults := LViewTable.GetDefaultValues;
          try
            LRecord.ReadFromNode(LDefaults);
          finally
            FreeAndNil(LDefaults);
          end;
          LRecord.ApplyNewRecordRules;
          LApp.PopulateRecordFromPost(LRecord, LViewTable, True);
        end;
        OnBeforeSave(LRecord, True);
        LViewTable.Model.SaveRecord(LRecord, True, nil);
        OnAfterSave(LRecord, True);
      end;

      // Success: return script based on post-save mode
      if TKWebRequest.Current.GetField('_clone') = 'true' then
      begin
        // Save & Clone: the record just saved becomes the template for a copy
        // that is inserted right away, so that a single click does what the
        // button's caption promises. The form is then left open on the copy -
        // which is now persisted - in edit mode, so a further Save updates it.
        // Kitto1 (TKExtFormPanelController.ConfirmChangesAndClone) only
        // prepared the copy in memory and required a second confirmation.
        LCloneKey := '';
        if not LOwnsStore and Assigned(LRecord) then
        begin
          LSourceRecord := LRecord;
          LRecord := LStore.Records.AppendAndInitialize;
          LRecord.InitAsCloneOf(LSourceRecord);
          LStore.Records.Remove(LSourceRecord);

          OnBeforeSave(LRecord, True);
          LViewTable.Model.SaveRecord(LRecord, True, nil);
          OnAfterSave(LRecord, True);

          LCloneKey := BuildRecordKeyString(LRecord, LViewTable);
        end;
        LHtml := '<script>kxForm.onCloneSuccess(''' + AViewName + ''',''' +
          LCloneKey + ''');</script>';
      end
      else if TKWebRequest.Current.GetField('_keepopen') = 'true' then
      begin
        // KeepOpenAfterOperation: the client clears the form and switches it to
        // 'add', so the session store must hold a brand new record - otherwise
        // the next save would update the record just persisted instead of
        // inserting a new one. Mirrors Kitto1's
        // TKExtFormPanelController.ConfirmChanges, which replaced StoreRecord
        // with ServerStore.AppendRecord(nil) and re-ran StartOperation.
        if not LOwnsStore and Assigned(LRecord) then
        begin
          LStore.Records.Remove(LRecord);
          LRecord := LStore.Records.AppendAndInitialize;
          LDefaults := LViewTable.GetDefaultValues;
          try
            LRecord.ReadFromNode(LDefaults);
          finally
            FreeAndNil(LDefaults);
          end;
          LRecord.ApplyNewRecordRulesAndFireEvents(LViewTable, False);
        end;
        LHtml := '<script>kxForm.onSaveKeepOpen(''' + AViewName + ''');</script>';
      end
      else
      begin
        LHtml := '<script>kxForm.onSaveSuccess(''' + AViewName + ''');</script>';
        TKWebSession.Current.UnregisterStore(AViewName);
      end;
      TKXWebResponse.Current.SendFragment(LHtml);
    except
      on E: Exception do
      begin
        LogSaveError(E);
        LHtml :=
          '<div class="kx-msgbox-overlay" onclick="this.remove()">' +
            '<div class="kx-msgbox-dialog kx-msgbox-error" onclick="event.stopPropagation()">' +
              '<div class="kx-msgbox-header kx-msgbox-error">' +
                '<div class="kx-msgbox-icon kx-msgbox-icon-error"></div>' +
                '<span>' + TNetEncoding.HTML.Encode(_('Error')) + '</span>' +
                '<button class="kx-msgbox-close" onclick="this.closest(''.kx-msgbox-overlay'').remove()">' + GetIconHTML('close') + '</button>' +
              '</div>' +
              '<div class="kx-msgbox-body">' +
                TNetEncoding.HTML.Encode(E.Message) +
              '</div>' +
              '<div class="kx-msgbox-footer">' +
                '<button class="kx-msgbox-btn-yes" onclick="this.closest(''.kx-msgbox-overlay'').remove()">OK</button>' +
              '</div>' +
            '</div>' +
          '</div>';
        TKXWebResponse.Current.SendFragment(LHtml);
      end;
    end;
  finally
    if LOwnsStore then
      FreeAndNil(LStore);
  end;
end;

procedure TKXViewHandlerBase.HandleLookup(const AViewName: string);
var
  LApp: TKWebApplication;
  LView: TKView;
  LController: IKXController;
  LPanel: TKXPanelControllerBase;
  LHtml: string;
  LViewAlias: string;
begin
  LApp := TKWebApplication.Current;
  LView := LApp.FindViewOrSetNotFound(AViewName);
  if not Assigned(LView) then
    Exit;
  if not LApp.IsViewAccessGranted(LView, ACM_READ) then
    Exit;

  LController := TKXControllerFactory.Instance.CreateController(LView);
  LController.Display;

  // Override panel properties for dialog rendering
  if LController is TKXPanelControllerBase then
  begin
    LPanel := TKXPanelControllerBase(LController);
    LPanel.IsModal := True;
    LPanel.AllowClose := True;
    if LPanel.Title <> '' then
      LPanel.Title := Format(_('Select: %s'), [LPanel.Title]);
  end;

  LHtml := LController.Render;

  // Replace the generic dialog overlay id with a lookup-specific aliased one
  LViewAlias := 'lkp_' + AViewName;
  LHtml := ReplaceStr(LHtml,
    'id="kx-' + AViewName + '"',
    'id="kx-' + LViewAlias + '"');

  // Replace the close button to use kxForm.closeLookup
  LHtml := ReplaceStr(LHtml,
    'onclick="this.closest(''.kx-dialog-overlay'').remove();"',
    'onclick="kxForm.closeLookup(''' + LViewAlias + ''');"');

  TKXWebResponse.Current.SendFragment(LHtml);
end;

procedure TKXViewHandlerBase.HandleWizardFinish(const AViewName: string);
var
  LApp: TKWebApplication;
  LView: TKView;
  LDataView: TKDataView;
  LViewTable: TKViewTable;
  LStore: TKViewTableStore;
  LRecord: TKViewTableRecord;
  LDefaults: TEFNode;
  I: Integer;
  LHtml: string;
  LRulesNode, LRuleNode: TEFNode;
  LRuleImpl: TKXWizardRuleImpl;
  LRules: TObjectList<TKXWizardRuleImpl>;
begin
  LApp := TKWebApplication.Current;
  LView := LApp.FindViewOrSetNotFound(AViewName);
  if not Assigned(LView) then
    Exit;
  if not LApp.RequireDataView(LView) then Exit;
  // Wizard finish always commits a brand-new record → ADD.
  if not LApp.IsViewAccessGranted(LView, ACM_ADD) then
    Exit;

  LDataView := TKDataView(LView);
  LViewTable := LDataView.MainTable;
  if not Assigned(LViewTable) then
    Exit;

  LStore := LViewTable.CreateStore;
  try
    try
      // Create new record with defaults
      LRecord := LStore.Records.AppendAndInitialize;
      LDefaults := LViewTable.GetDefaultValues;
      try
        LRecord.ReadFromNode(LDefaults);
      finally
        FreeAndNil(LDefaults);
      end;
      LRecord.MarkAsNew;
      LApp.PopulateRecordFromPost(LRecord, LViewTable, True);

      // Instantiate wizard rules from Controller/Rules node
      LRules := TObjectList<TKXWizardRuleImpl>.Create(True);
      try
        LRulesNode := LView.FindNode('Controller/Rules');
        if Assigned(LRulesNode) then
        begin
          for I := 0 to LRulesNode.ChildCount - 1 do
          begin
            LRuleNode := LRulesNode.Children[I];
            if TKXWizardRuleRegistry.Instance.HasClass(LRuleNode.Name) then
            begin
              LRuleImpl := TKXWizardRuleRegistry.Instance.CreateObject(LRuleNode.Name);
              LRuleImpl.Config := LRuleNode;
              LRules.Add(LRuleImpl);
            end;
          end;
        end;

        // BeforeExecute callbacks
        for I := 0 to LRules.Count - 1 do
          LRules[I].BeforeExecute(LRecord);

        OnBeforeSave(LRecord, True);
        LViewTable.Model.SaveRecord(LRecord, True, nil);
        OnAfterSave(LRecord, True);

        // AfterExecute callbacks
        for I := 0 to LRules.Count - 1 do
          LRules[I].AfterExecute(LRecord);
      finally
        LRules.Free;
      end;

      // Success: return script to close wizard and refresh
      LHtml := '<script>kxWizard.onFinishSuccess(''' + AViewName + ''');</script>';
      TKXWebResponse.Current.SendFragment(LHtml);
    except
      on E: Exception do
      begin
        LogSaveError(E);
        LHtml :=
          '<div class="kx-msgbox-overlay" onclick="this.remove()">' +
            '<div class="kx-msgbox-dialog kx-msgbox-error" onclick="event.stopPropagation()">' +
              '<div class="kx-msgbox-header kx-msgbox-error">' +
                '<div class="kx-msgbox-icon kx-msgbox-icon-error"></div>' +
                '<span>' + TNetEncoding.HTML.Encode(_('Error')) + '</span>' +
                '<button class="kx-msgbox-close" onclick="this.closest(''.kx-msgbox-overlay'').remove()">' + GetIconHTML('close') + '</button>' +
              '</div>' +
              '<div class="kx-msgbox-body">' +
                TNetEncoding.HTML.Encode(E.Message) +
              '</div>' +
              '<div class="kx-msgbox-footer">' +
                '<button class="kx-msgbox-btn-yes" onclick="this.closest(''.kx-msgbox-overlay'').remove()">OK</button>' +
              '</div>' +
            '</div>' +
          '</div>';
        TKXWebResponse.Current.SendFragment(LHtml);
      end;
    end;
  finally
    FreeAndNil(LStore);
  end;
end;

procedure TKXViewHandlerBase.HandleDetailData(const AViewName: string;
  const AIndex: Integer);
var
  LApp: TKWebApplication;
  LView: TKView;
  LDataView: TKDataView;
  LViewTable: TKViewTable;
  LDetailTable: TKViewTable;
  LDetailViewName: string;
  LDetailView: TKView;
  LDetailDataView: TKDataView;
  LDetailViewTable: TKViewTable;
  LStore: TKViewTableStore;
  LKeyStr, LKeyJs: string;
  LFilterExpr: string;
  LDetailRef: TKModelDetailReference;
  LRefField: TKModelField;
  LKeyParts: TArray<string>;
  LPair: TArray<string>;
  LFieldName, LFieldValue: string;
  LViewAlias: string;
  LHtml: string;
  LToolbar: string;
  LDisplayLabel: string;
  LDetailControllerNode: TEFNode;
  LPreventAdding, LPreventEditing, LPreventDeleting: Boolean;
  LSessionStore: TKViewTableStore;
  I: Integer;
  LViewBuilder: TKViewBuilder;
  LOwnsStore: Boolean;
begin
  LApp := TKWebApplication.Current;
  LView := LApp.FindViewOrSetNotFound(AViewName);
  if not Assigned(LView) then Exit;
  if not LApp.RequireDataView(LView) then Exit;
  if not LApp.IsViewAccessGranted(LView, ACM_VIEW) then
    Exit;

  LDataView := TKDataView(LView);
  LViewTable := LDataView.MainTable;
  if not Assigned(LViewTable) then
    Exit;

  if AIndex >= LViewTable.DetailTableCount then
    Exit;

  LDetailTable := LViewTable.DetailTables[AIndex];
  // Not linked by the model (logged when the view was loaded): no rows.
  if not LDetailTable.HasModelDetailReference then
    Exit;
  LKeyStr := TKWebRequest.Current.GetQueryField('key');
  // The key comes from the request and goes into the onclick of the toolbar
  // buttons: there it is the body of a JavaScript string inside an attribute.
  LKeyJs := TNetEncoding.HTML.Encode(JsStringBody(LKeyStr));

  // Get ViewName from detail table config; auto-build a View if not specified
  LDetailViewName := LDetailTable.GetString('ViewName');
  if LDetailViewName = '' then
  begin
    // Classic mode: auto-build a View for the detail model (like auto-built views)
    LDetailViewName := LDetailTable.ModelName;
    LDetailView := LApp.Config.Views.FindView(LDetailViewName);
    if not Assigned(LDetailView) or not (LDetailView is TKDataView) then
    begin
      LViewBuilder := TKViewBuilderFactory.Instance.CreateObject('AutoList');
      try
        LViewBuilder.SetString('Model', LDetailViewName);
        // Hand the builder the Controller and Fields nodes the master view
        // declares for this detail table; without Fields the builder rebuilds
        // the column list from the model, ignoring IsVisible, labels, widths
        // and order.
        //
        // Not the whole declaration, on purpose: the view built here is
        // registered under the DETAIL MODEL's name and so is shared by every
        // master view with a detail on that model, and a setting carried in
        // from one would apply to all the others.
        var LBuilderMainTable := LViewBuilder.GetNode('MainTable', True);
        var LSourceCtrlNode := LDetailTable.FindNode('Controller');
        if Assigned(LSourceCtrlNode) then
          LBuilderMainTable.GetNode('Controller', True).Assign(LSourceCtrlNode);
        var LSourceFieldsNode := LDetailTable.FindNode('Fields');
        if Assigned(LSourceFieldsNode) and (LSourceFieldsNode.ChildCount > 0) then
          LBuilderMainTable.GetNode('Fields', True).Assign(LSourceFieldsNode);
        LViewBuilder.BuildView(LApp.Config.Views, LDetailViewName, nil);
      finally
        FreeAndNil(LViewBuilder);
      end;
    end;
  end;

  // Load the referenced (or auto-built) view and render it as a detail grid
  LDetailView := LApp.Config.Views.FindView(LDetailViewName);
  if not Assigned(LDetailView) or not (LDetailView is TKDataView) then
    Exit;

  LDetailDataView := TKDataView(LDetailView);
  LDetailViewTable := LDetailDataView.MainTable;
  if not Assigned(LDetailViewTable) then
    Exit;

  // Build FK filter: find the reference from detail model to master model
  LFilterExpr := '';
  LRefField := nil;
  LDetailRef := LViewTable.Model.FindDetailReferenceByModelName(LDetailViewTable.ModelName);
  if Assigned(LDetailRef) then
  begin
    LRefField := LDetailRef.ReferenceField;
    if Assigned(LRefField) and LRefField.IsReference then
    begin
      // The reference field (e.g. PROJECT) has sub-fields (e.g. PROJECT_ID)
      // that are the actual FK columns, and the key string carries the master's
      // key fields by aliased name. Two strategies, in this order:
      //
      // 1) match the name against the sub-fields, as before. This is what has
      //    always worked when the detail's FK column is named like the master's
      //    key (PROJECT_ID on both sides), and it stays first so that no
      //    previously working pairing can change;
      // 2) if no name matches, pair BY POSITION: key field i of the master with
      //    sub-field i of the reference. That is the pairing the rest of the
      //    framework uses (TKViewTableRecord.SetDetailFieldValues,
      //    TKSQLBuilder.GetSelectWhereClause), and it is what makes a prefixed
      //    FK column work (master key column MASTER_ID, detail column
      //    DET_MASTER_ID). Before, such a column matched nothing, the filter
      //    stayed empty and — since an empty filter means "master not saved
      //    yet, Add form" — the grid was left empty with no error at all.
      var LRefSubFields := LRefField.GetReferenceFields;
      var LMasterKeyNames := LViewTable.GetKeyFieldAliasedNames;
      var LPairedCount := 0;
      LKeyParts := LKeyStr.Split(['&']);
      for I := 0 to Length(LKeyParts) - 1 do
      begin
        LPair := LKeyParts[I].Split(['=']);
        if Length(LPair) = 2 then
        begin
          LFieldName := TNetEncoding.URL.Decode(LPair[0]);
          LFieldValue := TNetEncoding.URL.Decode(LPair[1]);
          var LKeyIndex := -1;
          for var J := 0 to Length(LRefSubFields) - 1 do
            if SameText(LRefSubFields[J].FieldName, LFieldName) or
               SameText(LRefSubFields[J].DBColumnName, LFieldName) then
            begin
              LKeyIndex := J;
              Break;
            end;
          if LKeyIndex < 0 then
          begin
            LKeyIndex := IndexText(LFieldName, LMasterKeyNames);
            if LKeyIndex > High(LRefSubFields) then
              LKeyIndex := -1;
          end;
          if LKeyIndex >= 0 then
          begin
            if LFilterExpr <> '' then
              LFilterExpr := LFilterExpr + ' and ';
            LFilterExpr := LFilterExpr +
              LDetailViewTable.Model.DBTableName + '.' +
              LRefSubFields[LKeyIndex].DBColumnName + ' = ''' +
              SQLProtectUserText(ReplaceStr(LFieldValue, '''', '''''')) + '''';
            Inc(LPairedCount);
          end;
        end;
      end;

      // All or nothing: a filter that constrains only SOME of the foreign key
      // columns does not identify the master record — it returns the rows of
      // every master that shares the constrained values, which is silently
      // wrong data in a detail grid. When even one key field cannot be paired,
      // drop the filter entirely and let the grid render empty (the same state
      // used for an unsaved master), which is visible and harmless.
      if LPairedCount <> Length(LRefSubFields) then
      begin
        if LFilterExpr <> '' then
          TEFLogger.Instance.LogFmt(
            'Detail grid %s: only %d of %d foreign key columns could be paired ' +
            'with the master key; filter discarded and grid left empty.',
            [LDetailViewTable.ModelName, LPairedCount, Length(LRefSubFields)],
            TEFLogger.LOG_LOW);
        LFilterExpr := '';
      end;
    end;
  end;

  // Note: LFilterExpr may be empty for new records (Add). That's OK when
  // a session store is available — the detail store is already linked to the
  // master record. The filter is only needed for the DB fallback path.

  // Use an aliased view name to avoid HTML id conflicts with the main grid
  LViewAlias := 'dtl_' + AViewName + '_' + IntToStr(AIndex);

  // Read detail controller config (PreventAdding/Editing/Deleting)
  LDetailControllerNode := LDetailTable.FindNode('Controller');
  if Assigned(LDetailControllerNode) then
  begin
    LPreventAdding := LDetailControllerNode.GetBoolean('PreventAdding');
    LPreventEditing := LDetailControllerNode.GetBoolean('PreventEditing');
    LPreventDeleting := LDetailControllerNode.GetBoolean('PreventDeleting');
  end
  else
  begin
    LPreventAdding := False;
    LPreventEditing := False;
    LPreventDeleting := False;
  end;

  LDisplayLabel := _(LDetailViewTable.DisplayLabel);

  // Build detail toolbar with CRUD buttons.
  // Uses kxForm.openDetailForm / deleteDetailRecord which track detail context
  // for post-save refresh of the correct detail tab.
  // data-kx-title names the grid for the help chat, which has no tab to read
  // it from; data-kx-cmd offers each button to its skills (HelpChatAction on
  // Controller/<Action> of the detail table, as for the main table).
  LToolbar := '<div class="kx-list-toolbar" id="kx-list-toolbar-' + LViewAlias + '"' +
    ' data-kx-title="' + TNetEncoding.HTML.Encode(_(LDetailViewTable.PluralDisplayLabel)) + '">';
  // openDetailForm(detailView, op, aliasView, tabIndex, masterView, masterKey, fkField)
  if not LPreventAdding then
  begin
    var LFKFieldName := '';
    if Assigned(LRefField) then
      LFKFieldName := LRefField.FieldName;
    LToolbar := LToolbar +
      '<button type="button" class="kx-toolbar-btn" title="' + TNetEncoding.HTML.Encode(Format(_('Add %s'), [LDisplayLabel])) + '"' +
      CommandSkillAttr('Add', LDetailTable.GetString('Controller/Add/HelpChatAction')) +
      ' onclick="kxForm.openDetailForm(''' + LDetailViewName + ''',''add'',''' +
      LViewAlias + ''',' + IntToStr(AIndex) + ',''' +
      AViewName + ''',''' + LKeyJs + ''',''' +
      LFKFieldName + ''')">' +
      GetIconHTML('new_record') + '</button>';
  end;
  if not LPreventEditing then
    LToolbar := LToolbar +
      '<button type="button" class="kx-toolbar-btn kx-requires-selection" disabled' +
      ' title="' + TNetEncoding.HTML.Encode(Format(_('Edit %s'), [LDisplayLabel])) + '"' +
      CommandSkillAttr('Edit', LDetailTable.GetString('Controller/Edit/HelpChatAction')) +
      ' onclick="kxForm.openDetailForm(''' + LDetailViewName + ''',''edit'',''' +
      LViewAlias + ''',' + IntToStr(AIndex) + ',''' +
      AViewName + ''',''' + LKeyJs + ''','''')">' +
      GetIconHTML('edit_record') + '</button>';
  if not LPreventDeleting then
    LToolbar := LToolbar +
      '<button type="button" class="kx-toolbar-btn kx-requires-selection" disabled' +
      ' title="' + TNetEncoding.HTML.Encode(Format(_('Delete %s'), [LDisplayLabel])) + '"' +
      CommandSkillAttr('Delete', LDetailTable.GetString('Controller/Delete/HelpChatAction')) +
      ' onclick="kxForm.deleteDetailRecord(''' + LDetailViewName + ''',''' +
      LViewAlias + ''',' + IntToStr(AIndex) + ',''' +
      AViewName + ''',''' + LKeyJs + ''',''' +
      ReplaceStr(_('Confirm'), '''', '\''') + ''',''' +
      ReplaceStr(Format(_('Selected %s will be deleted. Are you sure?'), [LDisplayLabel]), '''', '\''') + ''',''' +
      ReplaceStr(_('Yes'), '''', '\''') + ''',''' +
      ReplaceStr(_('No'), '''', '\''') + ''')">' +
      GetIconHTML('delete_record') + '</button>';
  LToolbar := LToolbar +
    '<input type="hidden" id="kx-selected-key-' + LViewAlias + '" value="" />';
  LToolbar := LToolbar + '</div>';

  // Try to use the detail store from the session (master record's DetailStores).
  // If found, render from in-memory store (supports pending changes: rsNew/rsDirty/rsDeleted).
  // If not found, fall back to loading from DB (backward compatibility).
  LStore := nil;
  LSessionStore := TKWebSession.Current.FindStore(AViewName);
  LOwnsStore := True;
  if Assigned(LSessionStore) and (LSessionStore.RecordCount > 0) then
  begin
    var LMasterRecord := LSessionStore.Records[0];
    if LMasterRecord.DetailStoreCount > AIndex then
    begin
      LStore := TKViewTableStore(LMasterRecord.DetailStores[AIndex]);
      LOwnsStore := False; // Session owns this store
      // On every render, not only when the row is added, so a later edit of
      // the master's caption is reflected.
      for var LRI := 0 to LStore.RecordCount - 1 do
        LStore.Records[LRI].RefreshMasterReferenceValues;
    end;
  end;

  // Read sort state (multi-column CSV: "Field1,Field2" + "asc,desc"),
  // matching the contract used by HandleData.
  var LSort := TKWebRequest.Current.GetField('sort');
  var LDir := TKWebRequest.Current.GetField('dir');
  var LSortExpr := LApp.BuildSortExpression(LDetailViewTable, LSort, LDir);

  if not Assigned(LStore) then
  begin
    // Fallback: load from DB (no session store available).
    LStore := LDetailViewTable.CreateStore;
    LOwnsStore := True;
    // With an FK filter, load the master's detail rows. Without it (master not
    // yet saved / empty key, e.g. an Add form) leave the store EMPTY and keep
    // going: we must still render the full grid (toolbar + headers + empty
    // body) so Add/Refresh stay available — matching Kitto1. Returning here
    // would leave an empty HTTP 200 whose default body ("200 OK") gets shown
    // in the detail panel.
    if LFilterExpr <> '' then
      LStore.Load(LFilterExpr, LSortExpr, 0, 0);
  end
  else if LSort <> '' then
  begin
    // In-memory sort of the session detail store: AliasedName-based compare
    // chain over the requested fields. Mutates record order in place — same
    // behavior as Kitto1's GridPanel sort, which acts on the live ServerStore.
    var LSortFields := LSort.Split([',']);
    var LSortDirs := LDir.Split([',']);
    LStore.Records.Sort(
      function (ALeft, ARight: TKRecord): Integer
      var K: Integer; LFL, LFR: TKField; LDesc: Boolean;
      begin
        Result := 0;
        for K := 0 to High(LSortFields) do
        begin
          LFL := ALeft.FindField(LSortFields[K].Trim);
          LFR := ARight.FindField(LSortFields[K].Trim);
          if not (Assigned(LFL) and Assigned(LFR)) then Continue;
          if LFL.IsNull and LFR.IsNull then Continue
          else if LFL.IsNull then Result := -1
          else if LFR.IsNull then Result := 1
          else Result := CompareText(LFL.AsString, LFR.AsString);
          LDesc := (K <= High(LSortDirs)) and SameText(LSortDirs[K].Trim, 'desc');
          if LDesc then Result := -Result;
          if Result <> 0 then Exit;
        end;
      end);
  end;

  try
    // Detail data endpoint contract — same as HandleData:
    //  - HX-driven request (column sort, filter, pager): tbody rows for the
    //    target swap, plus OOB-swap of the state div carrying updated
    //    sort/dir. No toolbar/headers in the response.
    //  - Direct fetch (initial load via loadDetailTab): full grid (toolbar +
    //    headers + tbody + state) so the panel can be filled in one go.
    // The state div carries the master `key` so hx-include keeps the master
    // filter on every refresh; without it, the LIST endpoint of the detail
    // model would return all detail rows of all masters.
    var LDetailUrlPath := AViewName + '/detail/' + IntToStr(AIndex);
    var LIsHxRequest := SameText(
      TKWebRequest.Current.GetHeaderField('HX-Request'), 'true');

    if LIsHxRequest then
    begin
      // Rows for tbody innerHTML swap + OOB state update.
      LHtml :=
        TKXGridPanelController.BuildDataRows(
          LStore, LDetailViewTable, LViewAlias, LDetailViewName,
          LDetailViewTable.FindLayout('Grid')) +
        ReplaceStr(
          TKXListPanelController.BuildHiddenState(LViewAlias, 0, LSort, LDir, LDetailUrlPath),
          '</div>',
          '<input type="hidden" name="key" value="' +
            TNetEncoding.HTML.Encode(LKeyStr) + '" /></div>');
      LHtml := ReplaceStr(LHtml,
        'id="kx-list-state-' + LViewAlias + '"',
        'id="kx-list-state-' + LViewAlias + '" hx-swap-oob="true"');
    end
    else
    begin
      // Full grid: toolbar + column headers + tbody + rows + state.
      LHtml := LToolbar +
        '<div class="kx-list-grid"><table class="kx-grid-table">' +
        TKXGridPanelController.BuildColumnHeaders(
          LDetailViewTable, LViewAlias, LSort, LDir, LDetailUrlPath,
          LDetailViewTable.FindLayout('Grid')) +
        '<tbody id="kx-list-body-' + LViewAlias + '"' +
        ' data-dblclick="' + IfThen(not LPreventEditing, 'edit', 'view') + '"' +
        ' data-detail-view="' + LDetailViewName + '"' +
        ' data-alias-view="' + LViewAlias + '"' +
        ' data-detail-index="' + IntToStr(AIndex) + '"' +
        ' data-master-view="' + AViewName + '"' +
        ' data-master-key="' + TNetEncoding.HTML.Encode(LKeyStr) + '"' +
        IfThen(Assigned(LRefField), ' data-fk-field="' + LRefField.FieldName + '"', '') +
        '>' +
        TKXGridPanelController.BuildDataRows(
          LStore, LDetailViewTable, LViewAlias, LDetailViewName,
          LDetailViewTable.FindLayout('Grid')) +
        '</tbody></table></div>' +
        ReplaceStr(
          TKXListPanelController.BuildHiddenState(LViewAlias, 0, LSort, LDir, LDetailUrlPath),
          '</div>',
          '<input type="hidden" name="key" value="' +
            TNetEncoding.HTML.Encode(LKeyStr) + '" /></div>');
    end;

    TKXWebResponse.Current.SendFragment(LHtml);
  finally
    if LOwnsStore then
      FreeAndNil(LStore);
  end;
end;

procedure TKXViewHandlerBase.HandleDetailSave(const AViewName: string;
  const AIndex: Integer);
var
  LApp: TKWebApplication;
  LSessionStore: TKViewTableStore;
  LMasterRecord: TKViewTableRecord;
  LDetailStore: TKViewTableStore;
  LRecord: TKViewTableRecord;
  LOperation: string;
  LView: TKView;
  LDataView: TKDataView;
  LViewTable, LDetailViewTable: TKViewTable;
  LDetailTable: TKViewTable;
  LDetailViewName: string;
  LKeyStr, LFieldName, LFieldValue: string;
  LKeyParts, LPair: TArray<string>;
  LHtml: string;
  I: Integer;
  LDefaults: TEFNode;
  LDetailFormView: string;
  LFormStore: TKViewTableStore;
  LOldDetailStores: TObjectList<TKStore>;
  LIsAdd: Boolean;
  LPreviousValues: TKRecord;
  LPreviousState: TKRecordState;

  /// <summary>
  ///  The store of the detail form being confirmed, if it was opened from
  ///  this master: it may hold detail rows of its own (the phases of a
  ///  project opened from its customer).
  /// </summary>
  function FindDetailFormStore: TKViewTableStore;
  begin
    Result := nil;
    if (LDetailFormView = '') or SameText(LDetailFormView, AViewName) then
      Exit;
    Result := TKWebSession.Current.FindStore(LDetailFormView);
    if Assigned(Result) and ((Result.MasterRecord <> LMasterRecord) or
      (Result.RecordCount = 0)) then
      Result := nil;
  end;

  /// <summary>
  ///  Gives LRecord the detail rows of the detail form, as the user left them,
  ///  in place of its own (kept aside in case the save is refused).
  /// </summary>
  procedure TakeDetailRowsFromForm;
  var
    S, R: Integer;
    LStoreOfRecord: TKViewTableStore;
  begin
    if not Assigned(LFormStore) or (LFormStore.Records[0].DetailStoreCount = 0) then
      Exit;
    LOldDetailStores := DetachDetailStores(LRecord);
    CopyDetailRows(LFormStore.Records[0], LRecord);
    // A new row points at the copy's key, which for a new record need not be
    // this one's (each took its own default): make it point here.
    for S := 0 to LRecord.DetailStoreCount - 1 do
    begin
      LStoreOfRecord := LRecord.DetailStores[S];
      LStoreOfRecord.MasterRecord := LRecord;
      for R := 0 to LStoreOfRecord.RecordCount - 1 do
        if LStoreOfRecord.Records[R].State = rsNew then
          LStoreOfRecord.Records[R].SetDetailFieldValues(LRecord);
    end;
  end;

begin
  LApp := TKWebApplication.Current;
  LOldDetailStores := nil;
  LFormStore := nil;
  LIsAdd := False;
  LPreviousValues := nil;
  LPreviousState := rsClean;

  // Find master store in session
  LSessionStore := TKWebSession.Current.FindStore(AViewName);
  if not Assigned(LSessionStore) or (LSessionStore.RecordCount = 0) then
  begin
    RenderFormStoreLost(AViewName);
    Exit;
  end;
  LMasterRecord := LSessionStore.Records[0];
  if LMasterRecord.DetailStoreCount <= AIndex then
    Exit;
  LDetailStore := TKViewTableStore(LMasterRecord.DetailStores[AIndex]);

  // Resolve detail view table
  LView := LApp.FindViewOrSetNotFound(AViewName);
  if not Assigned(LView) then Exit;
  if not LApp.RequireDataView(LView) then Exit;
  if not LApp.IsViewAccessGranted(LView, ACM_MODIFY) then Exit;
  LDataView := TKDataView(LView);
  LViewTable := LDataView.MainTable;
  if not Assigned(LViewTable) or (AIndex >= LViewTable.DetailTableCount) then Exit;
  LDetailTable := LViewTable.DetailTables[AIndex];
  if not LDetailTable.HasModelDetailReference then Exit;

  // Get the detail view's ViewTable for field metadata
  LDetailViewName := LDetailTable.GetString('ViewName');
  if LDetailViewName = '' then
    LDetailViewName := LDetailTable.ModelName;
  var LDetailView := LApp.Config.Views.FindView(LDetailViewName);
  if Assigned(LDetailView) and (LDetailView is TKDataView) then
    LDetailViewTable := TKDataView(LDetailView).MainTable
  else
    LDetailViewTable := LDetailStore.ViewTable;

  LOperation := TKWebRequest.Current.GetField('_op');
  if LOperation = '' then
    LOperation := 'add';

  LDetailFormView := TKWebRequest.Current.GetField('_detailView');

  LRecord := nil;
  try
    if SameText(LOperation, 'add') then
    begin
      LIsAdd := True;
      // Wire master-detail link before appending: AppendAndInitialize calls
      // SetDetailFieldValues (Kitto.Metadata.DataView.pas:3088) when
      // MasterRecord is set, propagating the master key onto the new detail
      // record's FK columns via GetNode (which creates the nodes if absent —
      // tolerating detail views that don't list the back-reference).
      LDetailStore.MasterRecord := LMasterRecord;

      LRecord := LDetailStore.Records.AppendAndInitialize;
      LDefaults := LDetailViewTable.GetDefaultValues;
      try
        LRecord.ReadFromNode(LDefaults);
      finally
        FreeAndNil(LDefaults);
      end;
      LRecord.MarkAsNew;

      // Populate fields from POST data
      LApp.PopulateRecordFromPost(LRecord, LDetailViewTable, True);
    end
    else if SameText(LOperation, 'edit') then
    begin
      // Find existing record by key
      LKeyStr := TKWebRequest.Current.GetField('_key');
      LRecord := nil;
      if LKeyStr <> '' then
      begin
        LKeyParts := LKeyStr.Split(['&']);
        for I := 0 to LDetailStore.RecordCount - 1 do
        begin
          var LCandidate := LDetailStore.Records[I];
          if LCandidate.State = rsDeleted then Continue;
          var LMatch := True;
          for var K := 0 to Length(LKeyParts) - 1 do
          begin
            LPair := LKeyParts[K].Split(['=']);
            if Length(LPair) = 2 then
            begin
              LFieldName := TNetEncoding.URL.Decode(LPair[0]);
              LFieldValue := TNetEncoding.URL.Decode(LPair[1]);
              var LF := LCandidate.FindField(LFieldName);
              if not Assigned(LF) or (LF.AsString <> LFieldValue) then
              begin
                LMatch := False;
                Break;
              end;
            end;
          end;
          if LMatch then
          begin
            LRecord := LCandidate;
            Break;
          end;
        end;
      end;

      if not Assigned(LRecord) then
        raise Exception.Create(_('Detail record not found.'));

      // Kept so that a refused save leaves the row as it was. Not with
      // LRecord.Backup: ApplyBeforeRules takes its own backup in the same
      // place, after the post, and would overwrite this one. A record, not a
      // node, for the reason given in TKRecord.Backup.
      LPreviousState := LRecord.State;
      LPreviousValues := TKRecord.Create;
      LPreviousValues.Assign(LRecord);

      // Update fields from POST data
      LApp.PopulateRecordFromPost(LRecord, LDetailViewTable, False);
      LRecord.MarkAsModified;
    end;

    // The position matters. AFTER PopulateRecordFromPost, which ends in
    // RefreshDerivedReferenceValues and nulls these values when the master has
    // no row yet; BEFORE the rules below, which may compute a stored column
    // out of them.
    if Assigned(LRecord) then
      LRecord.RefreshMasterReferenceValues;

    // After PopulateRecordFromPost, which may have reset the key from the
    // post: a pending row needs its own key to be found again (see
    // TKViewTableRecord.EnsureTemporaryKey).
    if Assigned(LRecord) then
      LRecord.EnsureTemporaryKey;

    // The detail rows of the detail form, after the key (the new ones point at
    // it) and before the rules, which may read them (a total of the phases).
    LFormStore := FindDetailFormStore;
    if Assigned(LRecord) then
      TakeDetailRowsFromForm;

    // Apply each field's AfterFieldChange rules on the freshly-populated
    // record, so computed fields get set (e.g. Descrizione via CalcDescrizione).
    // In Kitto1 these ran during interactive editing; the save-cache flow
    // populates a fresh record with change notifications disabled, so without
    // this a NOT NULL computed column (e.g. DETTAGLI_PAGAMENTO.DX) stays null.
    if Assigned(LRecord) then
    begin
      for var LFI := 0 to LDetailViewTable.FieldCount - 1 do
      begin
        var LFVF := LDetailViewTable.Fields[LFI];
        var LFRF := LRecord.FindField(LFVF.AliasedName);
        if Assigned(LFRF) then
          LFVF.EnumRules(
            function (ARuleImpl: TKRuleImpl): Boolean
            begin
              ARuleImpl.AfterFieldChange(LFRF, LFRF.Value, LFRF.Value);
              Result := False; // continue with the next rule
            end);
      end;
    end;

    // Fire the detail record's Before rules now (at save-to-cache time), so
    // rules that update the master from the in-memory detail store run
    // immediately (e.g. recomputing the master's totals). Mirrors Kitto1,
    // where saving a detail row fired its BeforeAddOrUpdate against the
    // in-memory store; without this the master's computed fields stay stale
    // until (and unless) the master is reloaded from the database.
    if Assigned(LRecord) then
      LRecord.ApplyBeforeRules;

    // Accepted: the detail rows that were set aside are not needed any more,
    // nor is the detail form's store, which the client does not close after a
    // confirm (it used to stay in the session until it expired).
    FreeAndNil(LOldDetailStores);
    FreeAndNil(LPreviousValues);
    if Assigned(LFormStore) then
    begin
      LFormStore := nil;
      TKWebSession.Current.UnregisterStore(LDetailFormView);
    end;

    // Success: close detail form and reload detail tab
    var LDetailViewParam := LDetailFormView;
    if LDetailViewParam = '' then
      LDetailViewParam := LDetailViewName;
    var LMasterKey := TKWebRequest.Current.GetField('_masterKey');
    // Both come from the request: each is the body of a JavaScript string.
    LHtml := '<script>kxForm.onDetailSaveSuccess(''' +
      JsStringBody(LDetailViewParam) + ''',''' + AViewName + ''',' +
      IntToStr(AIndex) + ',''' + JsStringBody(LMasterKey) + ''');</script>';
    TKXWebResponse.Current.SendFragment(LHtml);
  except
    on E: Exception do
    begin
      // A refused row does not stay in the store: the grid is not reloaded on
      // an error, so it would not show, would come back at the next accepted
      // row and would be saved with the master.
      if Assigned(LRecord) then
      begin
        if LIsAdd then
        begin
          // Records owns its children: this frees LRecord and its details.
          LDetailStore.RemoveRecord(LRecord);
          LRecord := nil;
        end
        else
        begin
          if Assigned(LOldDetailStores) then
            ReattachDetailStores(LRecord, LOldDetailStores);
          if Assigned(LPreviousValues) then
          begin
            LRecord.Assign(LPreviousValues);
            SetRecordState(LRecord, LPreviousState);
          end;
        end;
      end;
      FreeAndNil(LOldDetailStores);
      FreeAndNil(LPreviousValues);
      LogSaveError(E);
      LHtml :=
        '<div class="kx-msgbox-overlay" onclick="this.remove()">' +
          '<div class="kx-msgbox-dialog kx-msgbox-error" onclick="event.stopPropagation()">' +
            '<div class="kx-msgbox-header kx-msgbox-error">' +
              '<div class="kx-msgbox-icon kx-msgbox-icon-error"></div>' +
              '<span>' + TNetEncoding.HTML.Encode(_('Error')) + '</span>' +
              '<button class="kx-msgbox-close" onclick="this.closest(''.kx-msgbox-overlay'').remove()">' + GetIconHTML('close') + '</button>' +
            '</div>' +
            '<div class="kx-msgbox-body">' +
              TNetEncoding.HTML.Encode(E.Message) +
            '</div>' +
            '<div class="kx-msgbox-footer">' +
              '<button class="kx-msgbox-btn-yes" onclick="this.closest(''.kx-msgbox-overlay'').remove()">OK</button>' +
            '</div>' +
          '</div>' +
        '</div>';
      TKXWebResponse.Current.SendFragment(LHtml);
    end;
  end;
end;

procedure TKXViewHandlerBase.HandleDetailDelete(const AViewName: string;
  const AIndex: Integer);
var
  LApp: TKWebApplication;
  LSessionStore: TKViewTableStore;
  LMasterRecord: TKViewTableRecord;
  LDetailStore: TKViewTableStore;
  LRecord: TKViewTableRecord;
  LView: TKView;
  LKeyStr, LFieldName, LFieldValue: string;
  LKeyParts, LPair: TArray<string>;
  I: Integer;
begin
  LApp := TKWebApplication.Current;

  LView := LApp.FindViewOrSetNotFound(AViewName);
  if not Assigned(LView) then
    Exit;
  if not LApp.IsViewAccessGranted(LView, ACM_DELETE) then
    Exit;

  // Find master store in session
  LSessionStore := TKWebSession.Current.FindStore(AViewName);
  if not Assigned(LSessionStore) or (LSessionStore.RecordCount = 0) then
  begin
    RenderFormStoreLost(AViewName);
    Exit;
  end;
  LMasterRecord := LSessionStore.Records[0];
  if LMasterRecord.DetailStoreCount <= AIndex then
    Exit;
  LDetailStore := TKViewTableStore(LMasterRecord.DetailStores[AIndex]);

  // Find record by key
  LKeyStr := TKWebRequest.Current.GetField('key');
  if LKeyStr = '' then
    LKeyStr := TKWebRequest.Current.GetQueryField('key');
  if LKeyStr = '' then
    Exit;

  LRecord := nil;
  LKeyParts := LKeyStr.Split(['&']);
  for I := 0 to LDetailStore.RecordCount - 1 do
  begin
    var LCandidate := LDetailStore.Records[I];
    if LCandidate.State = rsDeleted then Continue;
    var LMatch := True;
    for var K := 0 to Length(LKeyParts) - 1 do
    begin
      LPair := LKeyParts[K].Split(['=']);
      if Length(LPair) = 2 then
      begin
        LFieldName := TNetEncoding.URL.Decode(LPair[0]);
        LFieldValue := TNetEncoding.URL.Decode(LPair[1]);
        var LF := LCandidate.FindField(LFieldName);
        if not Assigned(LF) or (LF.AsString <> LFieldValue) then
        begin
          LMatch := False;
          Break;
        end;
      end;
    end;
    if LMatch then
    begin
      LRecord := LCandidate;
      Break;
    end;
  end;

  if not Assigned(LRecord) then
    Exit;

  // A record that was never saved has no row to delete, but it has to LEAVE
  // the store. Marking it rsClean would assert the opposite -- that it is what
  // the database holds -- and the grid, which skips only rsDeleted, would go on
  // drawing it.
  if LRecord.State = rsNew then
    // Records owns its children, so this frees LRecord: nothing may touch it
    // after this point.
    LDetailStore.RemoveRecord(LRecord)
  else
    LRecord.MarkAsDeleted;

  // Return empty response — client will reload the detail tab
  TKXWebResponse.Current.SendFragment('');
end;

procedure TKXViewHandlerBase.HandleTool(const AViewName, AToolName: string);
var
  LApp: TKWebApplication;
  LView: TKView;
  LDataView: TKDataView;
  LViewTable: TKViewTable;
  LToolViewsNode, LToolNode: TEFNode;
  LKeyStr, LLoadFilter, LKeyFilter, LFilterExpr: string;
  LFilterItemsNode: TEFNode;
  LFilterConnector: string;
  LControllerNode: TEFNode;
  LKeyParts: TArray<string>;
  LPair: TArray<string>;
  LFieldName, LFieldValue: string;
  LViewField: TKViewField;
  I: Integer;
  LRunMode, LTitle, LUser: string;
  LResultPath, LResultFile, LContentType: string;
  LStore: TKViewTableStore;
begin
  LApp := TKWebApplication.Current;
  LView := LApp.FindViewOrSetNotFound(AViewName);
  if not Assigned(LView) then Exit;
  if not LApp.RequireDataView(LView) then Exit;
  if not LApp.IsViewAccessGranted(LView, ACM_RUN) then
    Exit;

  LDataView := TKDataView(LView);
  LViewTable := LDataView.MainTable;
  if not Assigned(LViewTable) then
    Exit;

  // Find the tool node: prefer Controller/ToolViews (list toolbar),
  // fall back to EditController/ToolViews (form toolbar) — Kitto1 parity.
  LToolNode := nil;
  LToolViewsNode := LViewTable.FindNode('Controller/ToolViews');
  if Assigned(LToolViewsNode) then
    LToolNode := LToolViewsNode.FindNode(AToolName);
  if not Assigned(LToolNode) then
  begin
    LToolViewsNode := LViewTable.FindNode('EditController/ToolViews');
    if Assigned(LToolViewsNode) then
      LToolNode := LToolViewsNode.FindNode(AToolName);
  end;
  if not Assigned(LToolNode) then
    Exit;

  // Compute the store load filter: the record-key WHERE clause (RequireSelection
  // tools) or the current grid filter expression (export tools). Captured here on
  // the request thread as a plain string, so a background job can rebuild the same
  // store on a worker without touching TKWebRequest.Current.
  LLoadFilter := '';
  LKeyStr := TKWebRequest.Current.GetField('key');
  if LKeyStr <> '' then
  begin
    LKeyFilter := '';
    LKeyParts := LKeyStr.Split(['&']);
    for I := 0 to Length(LKeyParts) - 1 do
    begin
      LPair := LKeyParts[I].Split(['=']);
      if Length(LPair) = 2 then
      begin
        LFieldName := TNetEncoding.URL.Decode(LPair[0]);
        LFieldValue := TNetEncoding.URL.Decode(LPair[1]);
        LViewField := LViewTable.FindField(LFieldName);
        if Assigned(LViewField) and LViewField.IsKey then
        begin
          if LKeyFilter <> '' then
            LKeyFilter := LKeyFilter + ' and ';
          LKeyFilter := LKeyFilter + LViewField.QualifiedDBNameOrExpression +
            ' = ''' + SQLProtectUserText(ReplaceStr(LFieldValue, '''', '''''')) + '''';
        end;
      end;
    end;
    // A key that names no key field would leave the filter empty, and the
    // tool would run on every record of the view.
    // A wrong request from the client, not a server failure: 400.
    if LKeyFilter = '' then
    begin
      LApp.RenderErrorDialog(_('Invalid record key.'), False, 400);
      Exit;
    end;
    LLoadFilter := LKeyFilter;
  end
  else if LToolNode.GetBoolean('Controller/RequireSelection', True) then
  begin
    // The tool works on the selected record: without one it must not get the
    // first record of the view (or all of them) in its place.
    LApp.RenderErrorDialog(_('Missing record key.'), False, 400);
    Exit;
  end
  else
  begin
    LFilterExpr := '';
    LControllerNode := LView.FindNode('Controller');
    if Assigned(LControllerNode) then
    begin
      LFilterItemsNode := LControllerNode.FindNode('Filters/Items');
      if Assigned(LFilterItemsNode) then
      begin
        LFilterConnector := LControllerNode.GetString('Filters/Connector', 'and');
        LFilterExpr := BuildFilterExpression(
          LFilterItemsNode, LFilterConnector,
          function(AIndex: Integer): string
          begin
            Result := GetPostedFilterValue(AIndex,
              function(AName: string): string
              begin
                Result := TKWebRequest.Current.GetField(AName);
              end);
          end);
      end;
    end;
    LLoadFilter := LFilterExpr;
  end;

  // Built here on the request thread (field ACL needs the per-request auth
  // context), for both run modes.
  LStore := TKXToolExecutor.BuildStore(AViewName, LLoadFilter);
  try
    // A key that matches no record (deleted by someone else meanwhile): the tool
    // would run without its record, and a file tool would answer with nothing at
    // all. Tell the user instead.
    if (LKeyStr <> '') and (LStore.RecordCount = 0) then
    begin
      LApp.RenderErrorDialog(_('The record no longer exists.'), False, 404);
      Exit;
    end;

    // RunMode: Background -> submit a job (the tool runs on a worker and its file is
    // downloaded later from the notification center); Foreground (default) -> run the
    // tool now and stream its result to the client, exactly as before.
    LRunMode := LToolNode.GetString('Controller/RunMode');
    if SameText(LRunMode, 'Background') then
    begin
      // Title = "<View> - <Tool>" so the notification center shows where it started.
      // Use the TKDataView-typed variable: TKDataView.DisplayLabel already resolves
      // the view title, falling back to MainTable.PluralDisplayLabel (e.g.
      // "Activities") when the view has no explicit DisplayLabel.
      LTitle := _(LDataView.DisplayLabel) + ' - ' + _(LToolNode.GetString('DisplayLabel', AToolName));
      LUser := TKAuthenticator.Current.UserName;
      // Ownership of the store is transferred to the job, which runs it on a worker.
      TKXJobQueue.Instance.Submit(
        TKXToolJob.Create(AViewName, AToolName, LStore), LTitle, LUser);
      LStore := nil;
      LApp.Toast(_('Operation started in the background; you will be notified when the result is ready.'));
      // And nothing in the body: the job runs on a worker, the user is told
      // through the HX-Trigger toast above, and there is no fragment to attach.
      // 204 says that explicitly. Finishing with an empty body instead makes the
      // engine substitute its own '<HTML><BODY><B>200 OK</B></BODY></HTML>',
      // which the client's response gate (kxAcceptResponse in kxgrid.js) rightly
      // refuses as not ours: the user saw 'The server did not return a valid
      // response (tool)' while the job ran perfectly well. That gate returns
      // false SILENTLY for an empty body, so 204 is all it takes.
      //
      // Set HERE and not in TKWebResponse.Send: turning EVERY empty 200 into a
      // 204 in the engine looked like the general cure and is not one -- it broke
      // authentication outright (the application came up without the login and
      // would not go back to it), because handlers legitimately answer with an
      // empty 200 and the client reads 204 as 'nothing happened'. Reverted.
      TKWebResponse.Current.StatusCode := 204;
    end
    else
    begin
      TKXToolExecutor.RunToolWithStore(AViewName, AToolName, LStore, '',
        LResultPath, LResultFile, LContentType);
      // A tool that only tells something (a toast in HX-Trigger: SendSMS,
      // ReceiveEmail, a command tool) writes nothing in the body. Sent as it is,
      // the response would carry the host's '200 OK' page and the client would
      // show 'The server did not return a valid response (tool)' next to the
      // toast. 204 is the same answer the background branch gives; only here,
      // for the tool route, and only for a 200 with nothing in it.
      if (TKWebResponse.Current.StatusCode = 200) and TKWebResponse.Current.IsEmpty then
        TKWebResponse.Current.StatusCode := 204;
    end;
  finally
    FreeAndNil(LStore);
  end;
end;

procedure TKXViewHandlerBase.HandleTempUpload(const AViewName, AFieldName: string);
var
  LApp: TKWebApplication;
  LView: TKView;
  LViewTable: TKViewTable;
  LViewField: TKViewField;
  LFiles: TAbstractWebRequestFiles;
  LTempDir, LStoredName: string;
  LUploadStream: TFileStream;
  LJson: string;
begin
  LApp := TKWebApplication.Current;
  LView := LApp.FindViewOrSetNotFound(AViewName);
  if not Assigned(LView) then Exit;
  if not LApp.RequireDataView(LView) then Exit;
  if not LApp.IsViewAccessGranted(LView, ACM_MODIFY) then Exit;
  LViewTable := TKDataView(LView).MainTable;
  if not Assigned(LViewTable) then Exit;
  LViewField := LViewTable.FindField(AFieldName);
  if not Assigned(LViewField) or not (LViewField.DataType is TKFileReferenceDataType) then Exit;

  LFiles := TKWebRequest.Current.Files;
  if LFiles.Count = 0 then Exit;
  // The field's MaxUploadSize and AcceptedWildcards, checked here and not
  // only in the browser.
  if not LViewField.CanUpdate and not LViewField.CanInsert or LViewField.IsReadOnly then
    Exit;
  LJson := KXCheckUploadedFile(LViewField, LFiles[0].FileName, LFiles[0].Stream.Size);
  if LJson <> '' then
  begin
    LJson := '{"ok":false,"error":"' + JSONEscape(LJson) + '"}';
    TKWebResponse.Current.ReplaceContentStream(TStringStream.Create(LJson, TEncoding.UTF8));
    TKWebResponse.Current.ContentType := 'application/json; charset=utf-8';
    Exit;
  end;

  // Per-session temp directory (isolated by session ID, cleaned up by age)
  LTempDir := TPath.Combine(TPath.Combine(TPath.GetTempPath, 'kxupload'),
    TKWebSession.Current.SessionId);
  ForceDirectories(LTempDir);

  LStoredName := CreateCompactGuidStr + ExtractFileExt(LFiles[0].FileName);
  LUploadStream := TFileStream.Create(TPath.Combine(LTempDir, LStoredName),
    fmCreate or fmShareExclusive);
  try
    LFiles[0].Stream.Position := 0;
    LUploadStream.CopyFrom(LFiles[0].Stream, 0);
  finally
    LUploadStream.Free;
  end;

  LJson := '{"ok":true,"temp":"' + LStoredName + '"}';
  TKWebResponse.Current.ReplaceContentStream(TStringStream.Create(LJson, TEncoding.UTF8));
  TKWebResponse.Current.ContentType := 'application/json; charset=utf-8';
end;

procedure TKXViewHandlerBase.HandleNotifyChange(const AViewName, AFieldName: string);
var
  LApp: TKWebApplication;
  LView: TKView;
  LDataView: TKDataView;
  LViewTable: TKViewTable;
  LStore: TKViewTableStore;
  LRecord: TKViewTableRecord;
  LOperation: string;
  LFieldsCount: Integer;
  LPreNulls: TArray<Boolean>;
  LPreValues: TArray<string>;
  LPreFKValues: TArray<string>;
  I: Integer;
  LVF: TKViewField;
  LRF: TKViewTableField;
  LFKField: TKViewTableField;
  LJson: TStringBuilder;
  LFirst: Boolean;
  LCurNull: Boolean;
  LCurValue, LCurFK: string;
  LTriggerVF: TKViewField;
begin
  LApp := TKWebApplication.Current;
  LView := LApp.FindViewOrSetNotFound(AViewName);
  if not Assigned(LView) then
    Exit;
  if not LApp.RequireDataView(LView) then Exit;
  if not LApp.IsViewAccessGranted(LView, ACM_READ) then Exit;

  LDataView := TKDataView(LView);
  LViewTable := LDataView.MainTable;
  if not Assigned(LViewTable) then Exit;

  LOperation := TKWebRequest.Current.GetField('_op');
  if LOperation = '' then
    LOperation := 'edit';

  // The session store is registered by HandleForm when the form opens.
  // Without it there's no record to mutate (and no prior edits to preserve),
  // so simply return an empty diff.
  LStore := TKWebSession.Current.FindStore(AViewName);
  if not Assigned(LStore) or (LStore.RecordCount = 0) then
  begin
    TKWebResponse.Current.ContentType := 'application/json; charset=utf-8';
    TKWebResponse.Current.ReplaceContentStream(
      TStringStream.Create('{}', TEncoding.UTF8));
    Exit;
  end;
  LRecord := LStore.Records[0];

  LTriggerVF := LViewTable.FindField(AFieldName);
  if not Assigned(LTriggerVF) then
  begin
    TKWebResponse.Current.ContentType := 'application/json; charset=utf-8';
    TKWebResponse.Current.ReplaceContentStream(
      TStringStream.Create('{}', TEncoding.UTF8));
    Exit;
  end;

  LFieldsCount := LViewTable.FieldCount;

  // Snapshot all top-level field values BEFORE applying the trigger.
  SetLength(LPreNulls, LFieldsCount);
  SetLength(LPreValues, LFieldsCount);
  SetLength(LPreFKValues, LFieldsCount);
  for I := 0 to LFieldsCount - 1 do
  begin
    LVF := LViewTable.Fields[I];
    LRF := LRecord.FindField(LVF.AliasedName);
    if Assigned(LRF) then
    begin
      LPreNulls[I] := LRF.IsNull;
      if not LRF.IsNull then
        LPreValues[I] := LRF.AsString
      else
        LPreValues[I] := '';
    end
    else
    begin
      LPreNulls[I] := True;
      LPreValues[I] := '';
    end;
    LPreFKValues[I] := '';
    if LVF.IsReference then
    begin
      LFKField := LRecord.FindField(LVF.FieldNamesForUpdate);
      if Assigned(LFKField) and not LFKField.IsNull then
        LPreFKValues[I] := LFKField.AsString;
    end;
  end;

  // Wire the field-change handler that drives AfterFieldChange rules.
  // Mirrors Kitto1's TKExtFormPanelController.EnableFieldChangeHandler /
  // FieldChange (Kitto.Ext.Form.pas). Without this, the framework's
  // FieldChanged only refreshes derived reference fields — user rules
  // would not fire on field-change events.
  LRecord.OnFieldChange := NotifyFieldChangeHandler;
  try
    try
      LApp.PopulateRecordFieldFromPost(LRecord, LTriggerVF,
        SameText(LOperation, 'add') or SameText(LOperation, 'dup'));
    except
      // Any exception from an AfterFieldChange rule is surfaced as a dialog,
      // mirroring Kitto1 (TCustomWebSession.HandleRequest catches Exception
      // and routes to OnError → ExtMessageBox.Alert). Without this, debug
      // builds break in the IDE on benign rule failures (e.g. EConvertError
      // when a rule reads an out-of-range value from data).
      on E: Exception do
      begin
        TKWebResponse.Current.ContentType := 'application/json; charset=utf-8';
        TKWebResponse.Current.ReplaceContentStream(
          TStringStream.Create(
            '{"_error":' + QuoteJSONValue(E.Message) + '}',
            TEncoding.UTF8));
        Exit;
      end;
    end;
  finally
    LRecord.OnFieldChange := nil;
  end;

  // Diff and emit JSON of changed top-level fields
  LJson := TStringBuilder.Create;
  try
    LJson.Append('{');
    LFirst := True;
    for I := 0 to LFieldsCount - 1 do
    begin
      LVF := LViewTable.Fields[I];

      // Skip the trigger field itself: the client already has the value
      if SameText(LVF.AliasedName, AFieldName) then
        Continue;
      // Skip blob fields (binary not relevant for fan-out)
      if LVF.IsBlob and not (LVF.DataType is TEFMemoDataType) then
        Continue;

      LRF := LRecord.FindField(LVF.AliasedName);
      if not Assigned(LRF) then
        Continue;

      LCurNull := LRF.IsNull;
      if LCurNull then
        LCurValue := ''
      else
        LCurValue := LRF.AsString;

      if LVF.IsReference then
      begin
        // Reference: only emit when the FK actually changed
        LFKField := LRecord.FindField(LVF.FieldNamesForUpdate);
        if Assigned(LFKField) and not LFKField.IsNull then
          LCurFK := LFKField.AsString
        else
          LCurFK := '';
        if LCurFK = LPreFKValues[I] then
          Continue;
        if not LFirst then
          LJson.Append(',');
        LFirst := False;
        LJson.Append('"').Append(LVF.AliasedName)
          .Append('":{"_ref":true,"key":')
          .Append(QuoteJSONValue(LCurFK))
          .Append(',"display":')
          .Append(QuoteJSONValue(LCurValue))
          .Append('}');
      end
      else
      begin
        // Scalar: skip if unchanged
        if (LPreNulls[I] = LCurNull) and (LPreValues[I] = LCurValue) then
          Continue;
        if not LFirst then
          LJson.Append(',');
        LFirst := False;
        LJson.Append('"').Append(LVF.AliasedName).Append('":');
        if LCurNull then
          LJson.Append('null')
        else if LVF.DataType is TEFBooleanDataType then
          LJson.Append(IfThen(LRF.AsBoolean, 'true', 'false'))
        else if LVF.DataType is TEFNumericDataTypeBase then
          LJson.Append(LRF.GetAsJSONValue(False, False))
        else if LVF.DataType is TEFDateDataType then
          // ISO value, as the date field expects it (it shows it in the
          // session format). Fixed formats: never the user's separators.
          LJson.Append(QuoteJSONValue(FormatDateTime('yyyy-mm-dd', LRF.AsDateTime, TKConfig.JSFormatSettings)))
        else if LVF.DataType is TEFTimeDataType then
          LJson.Append(QuoteJSONValue(FormatDateTime('hh:nn', LRF.AsDateTime, TKConfig.JSFormatSettings)))
        else if LVF.DataType is TEFDateTimeDataType then
          LJson.Append(QuoteJSONValue(FormatDateTime('yyyy-mm-dd', LRF.AsDateTime, TKConfig.JSFormatSettings)))
        else
          LJson.Append(QuoteJSONValue(LRF.AsString));
      end;
    end;
    LJson.Append('}');

    TKWebResponse.Current.ContentType := 'application/json; charset=utf-8';
    TKWebResponse.Current.ReplaceContentStream(
      TStringStream.Create(LJson.ToString, TEncoding.UTF8));
  finally
    LJson.Free;
  end;
end;

procedure TKXViewHandlerBase.NotifyFieldChangeHandler(const AField: TKField;
  const AOldValue, ANewValue: Variant);
var
  LField: TKViewTableField;
  LOldVal, LNewVal: Variant;
begin
  // Mirrors Kitto1's TKExtFormPanelController.FieldChange: enumerates rules
  // of the changed field's ViewField and invokes AfterFieldChange. For a
  // reference FK sub-field set (e.g. NominativoId) the rule body's check on
  // AField.Name will not match the reference name (e.g. 'Nominativo');
  // however the framework's cascade applies derived values back on the
  // parent reference field via AssignValue, and that fires FieldChanged on
  // the parent reference — which is what triggers the rule.
  if not (AField is TKViewTableField) then Exit;
  LField := TKViewTableField(AField);
  if LField.IsPartOfCompositeField then Exit;
  LOldVal := AOldValue;
  LNewVal := ANewValue;
  LField.ViewField.EnumRules(
    function (ARuleImpl: TKRuleImpl): Boolean
    begin
      ARuleImpl.AfterFieldChange(AField, LOldVal, LNewVal);
      Result := False; // Continue with the next rule
    end);
end;

procedure TKXViewHandlerBase.HandleBlob(const AViewName, AFieldName: string);
var
  LApp: TKWebApplication;
  LView: TKView;
  LDataView: TKDataView;
  LViewTable: TKViewTable;
  LStore: TKViewTableStore;
  LRecord: TKViewTableRecord;
  LViewField: TKViewField;
  LKeyStr, LKeyFilter: string;
  LKeyParts: TArray<string>;
  LPair: TArray<string>;
  LFieldNamePart, LFieldValue: string;
  LBytes: TBytes;
  LExt, LContentType, LFileName: string;
  LIsDownload: Boolean;
  LStream: TBytesStream;
  I: Integer;
  LResolvedOk: Boolean;
begin
  LApp := TKWebApplication.Current;
  LView := LApp.FindViewOrSetNotFound(AViewName);
  if not Assigned(LView) then Exit;
  if not LApp.RequireDataView(LView) then Exit;
  if not LApp.IsViewAccessGranted(LView, ACM_READ) then
    Exit;

  LDataView := TKDataView(LView);
  LViewTable := LDataView.MainTable;
  if not Assigned(LViewTable) then
    Exit;

  LViewField := LViewTable.FindField(AFieldName);
  if not Assigned(LViewField) then Exit;
  if not LViewField.IsBlob and not (LViewField.DataType is TKFileReferenceDataType) then Exit;

  // Serve a temp file (uploaded via AJAX before form save) — no record needed
  if LViewField.DataType is TKFileReferenceDataType then
  begin
    var LTempParam := TKWebRequest.Current.GetQueryField('temp');
    if LTempParam <> '' then
    begin
      var LTempDir := TPath.Combine(TPath.Combine(TPath.GetTempPath, 'kxupload'),
        TKWebSession.Current.SessionId);
      var LTempFilePath := TPath.Combine(LTempDir, LTempParam);
      // The legitimate value is the GUID+extension that HandleTempUpload returned;
      // nothing enforces that, so 'temp' is client-controlled. Without a
      // containment check a value like  ..\..\..\Windows\win.ini  (or an absolute
      // path, which TPath.Combine returns verbatim) escapes the per-session upload
      // directory and serves any file the server process can read. Require the
      // resolved path to stay under LTempDir; canonicalise both so '..' and mixed
      // separators cannot slip through. GetFullPath raises on characters illegal
      // for the file system, which cannot name a real temp file → treated as absent.
      try
        LResolvedOk := TPath.GetFullPath(LTempFilePath).StartsWith(
          IncludeTrailingPathDelimiter(TPath.GetFullPath(LTempDir)), True);
      except
        on E: Exception do
          LResolvedOk := False;
      end;
      if not LResolvedOk or not TFile.Exists(LTempFilePath) then
      begin
        TKWebResponse.Current.StatusCode := 404;
        TKWebResponse.Current.ContentType := 'application/json; charset=utf-8';
        TKWebResponse.Current.ReplaceContentStream(TStringStream.Create('{"error":"File not found"}', TEncoding.UTF8));
        Exit;
      end;
      var LDisplayName := TNetEncoding.URL.Decode(TKWebRequest.Current.GetQueryField('name'));
      if LDisplayName = '' then LDisplayName := LTempParam;
      LIsDownload := SameText(TKWebRequest.Current.GetQueryField('download'), '1');
      // Read into memory so the file handle is closed before transfer starts.
      // This avoids EIdSocketError #10053 when PDF viewers make range requests
      // and abort the initial connection mid-stream.
      var LFileBytes: TBytes;
      var LFStream := TFileStream.Create(LTempFilePath, fmOpenRead or fmShareDenyWrite);
      try
        SetLength(LFileBytes, LFStream.Size);
        if Length(LFileBytes) > 0 then
          LFStream.ReadBuffer(LFileBytes[0], Length(LFileBytes));
      finally
        LFStream.Free;
      end;
      var LTempStream := TBytesStream.Create(LFileBytes);
      if LIsDownload then
        LApp.DownloadStream(LTempStream, LDisplayName, '', False)
      else
        LApp.DownloadStream(LTempStream, LDisplayName, '', True);
      Exit;
    end;
  end;

  LStore := nil;

  // Try to get the record from the session store (registered when form was opened).
  // This avoids a full SELECT * query — the blob is lazy-loaded on AsBytes access.
  LStore := TKWebSession.Current.FindStore(AViewName);
  if Assigned(LStore) and (LStore.RecordCount > 0) then
    LRecord := LStore.Records[0]
  else
  begin
    // Fallback: load from DB (for cases where no session store exists).
    // Qualify key fields with table name to avoid ambiguity in JOINs.
    LKeyStr := TKWebRequest.Current.GetQueryField('key');
    if LKeyStr = '' then
      Exit;

    LKeyFilter := '';
    LKeyParts := LKeyStr.Split(['&']);
    for I := 0 to Length(LKeyParts) - 1 do
    begin
      LPair := LKeyParts[I].Split(['=']);
      if Length(LPair) = 2 then
      begin
        LFieldNamePart := TNetEncoding.URL.Decode(LPair[0]);
        LFieldValue := TNetEncoding.URL.Decode(LPair[1]);
        // Qualify field name with table name to avoid ambiguity
        LViewField := LViewTable.FindField(LFieldNamePart);
        if Assigned(LViewField) then
        begin
          if LKeyFilter <> '' then
            LKeyFilter := LKeyFilter + ' and ';
          LKeyFilter := LKeyFilter + LViewField.QualifiedDBNameOrExpression +
            ' = ''' + SQLProtectUserText(ReplaceStr(LFieldValue, '''', '''''')) + '''';
        end;
      end;
    end;

    if LKeyFilter = '' then
      Exit;

    LStore := LViewTable.CreateStore;
    try
      // Same rule as /form and /save: the key may only reach a record the
      // view's own filter allows. Without this, a blob (an image, an attached
      // document) could be fetched for any record by passing its key — and this
      // endpoint is [TKXNavigable], so it is reachable by a plain browser
      // navigation. See CombineWithViewFilter.
      LStore.Load(CombineWithViewFilter(LView, LKeyFilter), '', 0, 1);
      if LStore.RecordCount = 0 then
        Exit;
      LRecord := LStore.Records[0];
    except
      FreeAndNil(LStore);
      raise;
    end;
  end;

  if not Assigned(LRecord) then
    Exit;

  // Re-read the view field (it may have been overwritten by the key field lookup above)
  LViewField := LViewTable.FindField(AFieldName);

  // FileReference fields: file lives on disk; DB field holds the stored filename only.
  if LViewField.DataType is TKFileReferenceDataType then
  begin
    try
      var LStoredName := LRecord.FieldByName(LViewField.FieldNamesForUpdate).AsString;
      if LStoredName = '' then
      begin
        if not Assigned(TKWebSession.Current.FindStore(AViewName)) then
          FreeAndNil(LStore);
        TKWebResponse.Current.StatusCode := 404;
        TKWebResponse.Current.ContentType := 'application/json; charset=utf-8';
        TKWebResponse.Current.ReplaceContentStream(TStringStream.Create('{"error":"File not found"}', TEncoding.UTF8));
        Exit;
      end;
      var LDirPath := LViewField.GetExpandedString('Path');
      if LDirPath = '' then
      begin
        if not Assigned(TKWebSession.Current.FindStore(AViewName)) then
          FreeAndNil(LStore);
        Exit; // config error — leave as 404 "unknown request"
      end;
      var LFilePath := TPath.Combine(LDirPath, LStoredName);
      if not TFile.Exists(LFilePath) then
      begin
        if not Assigned(TKWebSession.Current.FindStore(AViewName)) then
          FreeAndNil(LStore);
        TKWebResponse.Current.StatusCode := 404;
        TKWebResponse.Current.ContentType := 'application/json; charset=utf-8';
        TKWebResponse.Current.ReplaceContentStream(TStringStream.Create('{"error":"File not found"}', TEncoding.UTF8));
        Exit;
      end;
      // Prefer companion field value as display filename (original name)
      var LDisplayName := LStoredName;
      var LFNField := LViewField.FileNameField;
      if LFNField <> '' then
      begin
        var LCompField := LRecord.FindField(LFNField);
        if Assigned(LCompField) and not LCompField.IsNull and (LCompField.AsString <> '') then
          LDisplayName := LCompField.AsString;
      end;
      LIsDownload := SameText(TKWebRequest.Current.GetQueryField('download'), '1');
      // Read into memory before serving to avoid EIdSocketError #10053 when PDF
      // viewers make Range requests and abort the initial connection mid-stream.
      var LDiskBytes: TBytes;
      var LDiskFS := TFileStream.Create(LFilePath, fmOpenRead or fmShareDenyWrite);
      try
        SetLength(LDiskBytes, LDiskFS.Size);
        if Length(LDiskBytes) > 0 then
          LDiskFS.ReadBuffer(LDiskBytes[0], Length(LDiskBytes));
      finally
        LDiskFS.Free;
      end;
      var LFileStream := TBytesStream.Create(LDiskBytes);
      // Empty content type → DownloadStream calls GetFileMimeType(LDisplayName)
      if LIsDownload then
        LApp.DownloadStream(LFileStream, LDisplayName, '', False)
      else
        LApp.DownloadStream(LFileStream, LDisplayName, '', True);
    except
      if not Assigned(TKWebSession.Current.FindStore(AViewName)) then
        FreeAndNil(LStore);
      raise;
    end;
    if not Assigned(TKWebSession.Current.FindStore(AViewName)) then
      FreeAndNil(LStore);
    Exit;
  end;

  try
    LBytes := LRecord.FieldByName(LViewField.FieldNamesForUpdate).AsBytes;
  except
    // If the fallback store was created, free it
    if not Assigned(TKWebSession.Current.FindStore(AViewName)) then
      FreeAndNil(LStore);
    raise;
  end;

  if Length(LBytes) = 0 then
  begin
    if not Assigned(TKWebSession.Current.FindStore(AViewName)) then
      FreeAndNil(LStore);
    TKWebResponse.Current.StatusCode := 404;
    TKWebResponse.Current.ContentType := 'application/json; charset=utf-8';
    TKWebResponse.Current.ReplaceContentStream(TStringStream.Create('{"error":"File not found"}', TEncoding.UTF8));
    Exit;
  end;

  // Detect image format
  LExt := GetDataType(LBytes, 'dat');
  if SameText(LExt, 'jpg') then
    LContentType := 'image/jpeg'
  else if SameText(LExt, 'png') then
    LContentType := 'image/png'
  else if SameText(LExt, 'gif') then
    LContentType := 'image/gif'
  else if SameText(LExt, 'bmp') then
    LContentType := 'image/bmp'
  else if SameText(LExt, 'tif') then
    LContentType := 'image/tiff'
  else
    LContentType := 'application/octet-stream';

  LIsDownload := SameText(TKWebRequest.Current.GetQueryField('download'), '1');
  LFileName := AViewName + '_' + AFieldName + '.' + LExt;
  // A blob with a FileNameField companion (a document stored in the
  // database, e.g. an e-mail attachment) has its real name there: the form
  // already shows it, the download now uses it too. When the bytes are not a
  // known image, the type then comes from the extension of that name
  // (DownloadStream does it for an empty content type).
  if LViewField.FileNameField <> '' then
  begin
    var LNameField := LRecord.FindField(LViewField.FileNameField);
    if Assigned(LNameField) and not LNameField.IsNull and (Trim(LNameField.AsString) <> '') then
    begin
      LFileName := ExtractFileName(Trim(LNameField.AsString));
      if LContentType = 'application/octet-stream' then
        LContentType := '';
    end;
  end;

  LStream := TBytesStream.Create(LBytes);
  if LIsDownload then
    LApp.DownloadStream(LStream, LFileName, LContentType, False)
  else
    LApp.DownloadStream(LStream, LFileName, LContentType, True);

  // Free fallback store (session store is owned by session, don't free it)
  if not Assigned(TKWebSession.Current.FindStore(AViewName)) then
    FreeAndNil(LStore);
end;

initialization
  TKXResourceRegistry.Instance.RegisterResource(TKXViewHandlerBase);

finalization
  TKXResourceRegistry.Instance.UnregisterResource(TKXViewHandlerBase);

end.
