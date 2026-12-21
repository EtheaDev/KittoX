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
///  Kitto's in-memory data store, holding record sets between the database and
///  the UI/serialization layers. Defines TKStore (a record container with a
///  header, key and change tracking), TKRecords (its record collection),
///  TKRecord (a single row with New/Clean/Dirty/Deleted state and optional
///  detail stores), TKField (a typed value with modified tracking and JSON/XML
///  rendering) and the supporting header and key node classes. All classes are
///  built on the EF.Tree node model.
/// </summary>
unit Kitto.Store;

{$I Kitto.Defines.inc}

interface

uses
  System.SysUtils,
  System.Types,
  System.Classes,
  System.Generics.Collections,
  System.Generics.Defaults,
  Data.DB,
  EF.Tree,
  EF.DB,
  EF.Types,
  Kitto.Metadata.Models;

const
  AUTO_ADD_FIELD_SEPARATOR = '.';

type
  TKKey = class;

  /// <summary>A single field of a key definition (TKKey), identified by name.</summary>
  TKKeyField = class(TEFNode)
  private
    function GetKey: TKKey;
    function GetFieldName: string;
  public
    /// <summary>The key this field belongs to.</summary>
    property Key: TKKey read GetKey;
    /// <summary>The name of the field.</summary>
    property FieldName: string read GetFieldName;
  end;

  /// <summary>Ordered set of fields that make up a store/record key.</summary>
  TKKey = class(TEFNode)
  private
    function GetFieldCount: Integer;
    function GetField(I: Integer): TKKeyField;
  protected
    function GetChildClass(const AName: string): TEFNodeClass; override;
  public
    /// <summary>The key fields, by index (default property).</summary>
    property Fields[I: Integer]: TKKeyField read GetField; default;
    /// <summary>Number of fields that make up the key.</summary>
    property FieldCount: Integer read GetFieldCount;

    /// <summary>Defines the key by the given field names (rebuilds the child fields).</summary>
    procedure SetFieldNames(const AFieldNames: TStringDynArray);
    /// <summary>Returns the key's field names, in order.</summary>
    function GetFieldNames: TStringDynArray;
  end;

  TKRecord = class;

  TKField = class;

  /// <summary>Event fired after a field's value changes, carrying the old and new value.</summary>
  TKFieldChangeEvent = procedure(const AField: TKField; const AOldValue, ANewValue: Variant) of object;

  TKHeaderField = class;

  /// <summary>
  ///  A single typed field value within a TKRecord. Wraps an EF.Tree node,
  ///  tracks its modified state, resolves its datatype and name from its
  ///  TKHeaderField, and renders itself as a JSON or XML value.
  /// </summary>
  TKField = class(TEFNode)
  strict private
    FHeaderField: TKHeaderField;
    FIsModified: Boolean;
    function GetFieldName: string;
    function GetParentRecord: TKRecord;
    function GetJSONName: string;
  strict protected
    function GetXMLTagName: string; virtual;
    function GetName: string; override;
    procedure SetValue(const AValue: Variant); override;
    procedure ValueChanging(const AOldValue: Variant; var ANewValue: Variant; var ADoIt: Boolean); override;
    procedure ValueChanged(const AOldValue: Variant; const ANewValue: Variant); override;
    function GetDataType: TEFDataType; override;
    function GetDecimalPrecision: Integer; virtual;
  public
    /// <summary>Copies value and header from ASource (another TKField).</summary>
    procedure Assign(const ASource: TEFTree; const AProc: TEFTree.TAssignNodeProc = nil); override;
    /// <summary>The header field describing this field's metadata (name, datatype).</summary>
    property HeaderField: TKHeaderField read FHeaderField write FHeaderField;
    /// <summary>Clears the modified flag (IsModified := False).</summary>
    procedure MarkAsUnmodified;
    /// <summary>Sets the value to Null; AForceChangeNotification fires the change event even if already null.</summary>
    procedure SetToNull(const AForceChangeNotification: Boolean = False); override;
    /// <summary>True if the value changed since load / MarkAsUnmodified.</summary>
    property IsModified: Boolean read FIsModified;
    /// <summary>The record that owns this field.</summary>
    property ParentRecord: TKRecord read GetParentRecord;
    /// <summary>The field as a JSON "name":value pair ('' if the datatype has no JSON form).</summary>
    function GetAsJSON(const AForDisplay: Boolean): string;
    /// <summary>The field value as a JSON literal (optionally quoted; nulls as '' or null).</summary>
    function GetAsJSONValue(const AForDisplay: Boolean; const AQuote: Boolean = True;
      const AEmptyNulls: Boolean = False): string; virtual;
    /// <summary>The field as an XML element.</summary>
    function GetAsXML(const AForDisplay: Boolean): string;
    /// <summary>The field value formatted for XML.</summary>
    function GetAsXMLValue(const AForDisplay: Boolean;
      const AEmptyNulls: Boolean = False): string; virtual;
    /// <summary>The field's name.</summary>
    property FieldName: string read GetFieldName;
    /// <summary>True if this field aggregates several physical sub-fields.</summary>
    function IsCompositeField: Boolean;
    /// <summary>True if this field is a sub-field of a composite field.</summary>
    function IsPartOfCompositeField: Boolean;

    /// <summary>Sets a transient (non-persisted) property on the field, e.g. a UI hint.</summary>
    procedure SetTransientProperty(const APropertyName: string; const AValue: Variant);
  end;

  TKStore = class;
  TKRecords = class;

  /// <summary>Persistence state of a record: new, clean, dirty or deleted.</summary>
  TKRecordState = (rsNew, rsClean, rsDirty, rsDeleted);

  /// <summary>Predicate deciding whether a field is included in JSON/XML output.</summary>
  TKFieldFilterFunc = TFunc<TKField, Boolean>;

  /// <summary>
  ///  A single record (row) held by a store. Owns its TKField children, tracks
  ///  its persistence state (New/Clean/Dirty/Deleted) driving the save
  ///  instruction, supports value backup/restore, optional detail (child)
  ///  stores, and JSON/XML rendering.
  /// </summary>
  TKRecord = class(TEFNode)
  strict private
    // A record, not a plain node: see Backup.
    FBackup: TKRecord;
    FState: TKRecordState;
    FPreviousState: TKRecordState;
    FDetailStores: TObjectList<TKStore>;
    FOnFieldChange: TKFieldChangeEvent;
    FOnSetTransientProperty: TProc<string, string, string, Variant>;
    function GetRecords: TKRecords;
    function GetKey: TKKey;
    function GetField(I: Integer): TKField;
    function GetFieldCount: Integer;
    function GetDetailsStore(I: Integer): TKStore;
    function GetDetailStoreCount: Integer;
    function GetStore: TKStore;
    function GetIsDeleted: Boolean;
    function GetIsNew: Boolean;
    procedure SetState(const AValue: TKRecordState);
    function GetDetailStores: TObjectList<TKStore>;
  strict protected
    function GetChildClass(const AName: string): TEFNodeClass; override;

    /// <summary>
    ///  Called by ReadFromNode after setting all values. Descendants
    ///  may overwrite some fields.
    /// </summary>
    procedure InternalAfterReadFromNode; virtual;

    /// <summary>
    ///  A function that receives in input a store field name and returns the
    ///  corresponding database field name (see ReadFromFields).
    ///  The default implementation assumes that the store and database field
    ///  names have matching names.
    /// </summary>
    function TranslateFieldName(const AFieldName: string): string; virtual;

    function GetXMLTagName: string; virtual;
  public
    /// <summary>Initializes the record in the New state.</summary>
    procedure AfterConstruction; override;
    /// <summary>Frees the record's detail stores and value backup.</summary>
    destructor Destroy; override;
    /// <summary>Fires before a field value changes; a handler may alter ANewValue or veto via ADoIt.</summary>
    procedure FieldChanging(const AField: TKField; const AOldValue: Variant;
      var ANewValue: Variant; var ADoIt: Boolean); virtual;
    /// <summary>Fires after a field value changed; drives reference cascade and OnFieldChange.</summary>
    procedure FieldChanged(const AField: TKField; const AOldValue, ANewValue: Variant); virtual;
  public
    /// <summary>Persistence state (New/Clean/Dirty/Deleted) driving the SaveRecord instruction.</summary>
    property State: TKRecordState read FState;
    /// <summary>Restores the state captured before the last state change.</summary>
    procedure RestorePreviousState;
    /// <summary>The record collection (TKRecords) this record belongs to.</summary>
    property Records: TKRecords read GetRecords;
    /// <summary>The store owning this record.</summary>
    property Store: TKStore read GetStore;
    /// <summary>The record's key (the key fields with their current values).</summary>
    property Key: TKKey read GetKey;
    /// <summary>The record's fields, by index (default property).</summary>
    property Fields[I: Integer]: TKField read GetField; default;
    /// <summary>Number of fields in the record.</summary>
    property FieldCount: Integer read GetFieldCount;
    /// <summary>Returns the field with the given name, or nil if absent.</summary>
    function FindField(const AFieldName: string): TKField;
    /// <summary>Returns the field with the given name; raises if absent.</summary>
    function FieldByName(const AFieldName: string): TKField;
    /// <summary>Calls AProc for each field until it returns False.</summary>
    procedure EnumFields(const AProc: TFunc<TKField, Boolean>);
    /// <summary>True if every field in AValues matches this record's value for the same name.</summary>
    function MatchesValues(const AValues: TEFNode): Boolean;
    /// <summary>Applies the deferred "set to null" instructions collected during editing.</summary>
    procedure HandleSetToNullInstructions;

    /// <summary>
    ///  Reads field values from the current dataset record, applying
    ///  field name translation by calling TranslateFieldName.
    ///  If AByIndex is True, field values are copied by index instead of by
    ///  name.
    /// </summary>
    procedure ReadFromFields(const AFields: TFields; const AByIndex: Boolean = False);

    /// <summary>Reads any values from the specified node by name. Fields whose
    /// names are not in the passed node are set to Null.</summary>
    procedure ReadFromNode(const ANode: TEFNode);

    /// <summary>The record as a JSON object {field:value,…}; AFieldFilterFunc can exclude fields.</summary>
    function GetAsJSON(const AForDisplay: Boolean; const AFieldFilterFunc: TKFieldFilterFunc = nil): string;
    /// <summary>The record as an XML element; AFieldFilterFunc can exclude fields.</summary>
    function GetAsXML(const AForDisplay: Boolean; const AFieldFilterFunc: TKFieldFilterFunc = nil): string;

    /// <summary>
    ///  Replaces occurrencess of {FieldName} tags in the specified string
    ///  with actual field values, formatted as strings.
    /// </summary>
    procedure ExpandExpression(var AExpression: string); virtual;

    /// <summary>
    ///  As <see cref="ExpandExpression" />, for a piece of SQL (a filter):
    ///  the values come from the browser, so each one goes in as a value and
    ///  nothing else - quoted and with its '%' kept from the macros inside a
    ///  string literal, only a number outside one (see
    ///  <c>EF.SQL.SQLReplaceUserValue</c>). Call
    ///  <c>EF.SQL.SQLRestoreUserText</c> on the statement after its macros.
    /// </summary>
    procedure ExpandSQLExpression(var AExpression: string); virtual;

    /// <summary>
    ///  Marks the record as new. An insert instruction will be executed when
    ///  persisting it.
    /// </summary>
    procedure MarkAsNew;
    /// <summary>
    ///  Marks the record as dirty unless it's already new or deleted.
    /// </summary>
    procedure MarkAsModified;
    /// <summary>
    ///  Marks the record as deleted. A delete instruction will be executed when
    ///  persisting it.
    /// </summary>
    procedure MarkAsDeleted;
    /// <summary>
    ///  Marks the record as clean. No instructions will be performed when
    ///  persisting it.
    /// </summary>
    procedure MarkAsClean;

    /// <summary>True if the record is marked New (will be inserted on save).</summary>
    property IsNew: Boolean read GetIsNew;
    /// <summary>True if the record is marked Deleted (will be deleted on save).</summary>
    property IsDeleted: Boolean read GetIsDeleted;
    /// <summary>Number of detail (child) stores attached to this record.</summary>
    property DetailStoreCount: Integer read GetDetailStoreCount;
    /// <summary>The detail (child) stores, by index.</summary>
    property DetailStores[I: Integer]: TKStore read GetDetailsStore;
    /// <summary>Attaches a detail store to this record and returns it.</summary>
    function AddDetailStore(const AStore: TKStore): TKStore;
    /// <summary>
    ///  Returns the internal detail store list. Use with care — needed for
    ///  temporarily detaching detail stores during master-only save.
    /// </summary>
    function GetDetailStoreList: TObjectList<TKStore>;

    /// <summary>Saves a copy of the current values, for a later Restore.</summary>
    procedure Backup;
    /// <summary>Restores the values saved by the last Backup.</summary>
    procedure Restore;
    /// <summary>Frees the copy taken by Backup. Called on the success path of a
    /// Backup/try/except-Restore block: Restore only ever runs in that same
    /// except, so once the block completes the backup - a full copy of the
    /// record - would otherwise stay in memory for the record's whole life.</summary>
    procedure ClearBackup;

    /// <summary>True if the record (or any detail store) has unsaved changes.</summary>
    function ChangesPending: Boolean;

    /// <summary>Fired after a field value changes; used to run AfterFieldChange rules.</summary>
    property OnFieldChange: TKFieldChangeEvent read FOnFieldChange write FOnFieldChange;

    /// <summary>Adds a field for the given header field and returns it.</summary>
    function AddField(const AHeaderField: TKHeaderField): TKField;

    /// <summary>
    ///  Returns a variant array with an item for each requested field value.
    ///  Raises exceptions if fields are not found.
    /// </summary>
    function GetFieldValues(const AFieldNames: TStringDynArray): Variant;

    /// <summary>
    ///  Returns a concatenation field values using the specified separator.
    ///  Raises exceptions if fields are not found.
    /// </summary>
    function GetFieldValuesAsString(const AFieldNames: TStringDynArray; const ASeparator: string): string;

    /// <summary>Sets a transient (non-persisted) property on a subject (field/record), notifying OnSetTransientProperty.</summary>
    procedure SetTransientProperty(const ASubjectType, ASubjectName, APropertyName: string; const AValue: Variant);
    /// <summary>Callback invoked by SetTransientProperty (subjectType, subjectName, property, value).</summary>
    property OnSetTransientProperty: TProc<string, string, string, Variant>
      read FOnSetTransientProperty write FOnSetTransientProperty;
  end;

  /// <summary>Comparison function used to sort records (returns negative, zero or positive).</summary>
  TKRecordCompareFunc = TFunc<TKRecord, TKRecord, Integer>;

  /// <summary>The collection of records held by a TKStore, sharing a common key.</summary>
  TKRecords = class(TEFNode)
  private
    FKey: TKKey;
    function GetRecordCount: Integer; overload;
    function GetRecordByIndex(I: Integer): TKRecord;
    procedure SetKey(const AValue: TKKey);
    function GetStore: TKStore;
  strict protected
    function GetXMLTagName: string; virtual;
    function GetChildClass(const AName: string): TEFNodeClass; override;
  public
    /// <summary>Creates the record collection's key object.</summary>
    procedure AfterConstruction; override;
    /// <summary>Frees the record collection's key object.</summary>
    destructor Destroy; override;
  public
    /// <summary>Removes and frees all records.</summary>
    procedure Clear; override;
    /// <summary>The store owning this record collection.</summary>
    property Store: TKStore read GetStore;

    /// <summary>The key definition shared by the records.</summary>
    property Key: TKKey read FKey write SetKey;
    /// <summary>Returns the record matching the key values in AValues, or nil.</summary>
    function FindRecord(const AValues: TEFNode): TKRecord;
    /// <summary>Returns the record matching the key values in AValues; raises if absent.</summary>
    function GetRecord(const AValues: TEFNode): TKRecord;
    /// <summary>The records, by index (default property).</summary>
    property Records[I: Integer]: TKRecord read GetRecordByIndex; default;
    /// <summary>Total number of records (including deleted).</summary>
    property RecordCount: Integer read GetRecordCount;
    /// <summary>Number of records for which APredicate returns True.</summary>
    function GetRecordCount(const APredicate: TFunc<TKRecord, Boolean>): Integer; overload;
    /// <summary>Calls AProc for the records in [AFrom, AFrom+AFor) that satisfy APredicate.</summary>
    procedure EnumRecords(const AFrom, AFor: Integer;
      const APredicate: TFunc<TKRecord, Boolean>; const AProc: TProc<TKRecord>);
    /// <summary>
    ///  Predicate for EnumRecord. Allows all records, including deleted ones.
    /// </summary>
    function EnumAllRecords(ARecord: TKRecord): Boolean;
    /// <summary>
    ///  Predicate for EnumRecord. Allows all records, except deleted ones.
    /// </summary>
    function EnumNonDeletedRecords(ARecord: TKRecord): Boolean;

    /// <summary>Appends a new (empty) record and returns it.</summary>
    function Append: TKRecord;
    /// <summary>Appends a new record, applies the header (creates its fields) and returns it.</summary>
    function AppendAndInitialize: TKRecord;
    /// <summary>Removes and frees the given record (no DB effect).</summary>
    procedure Remove(const ARecord: TKRecord);

    /// <summary>The records as a JSON array [{…},…]; AFrom/AFor page, AFieldFilterFunc filters fields.</summary>
    function GetAsJSON(const AForDisplay: Boolean;
      const AFrom: Integer = 0; const AFor: Integer = 0;
      const AFieldFilterFunc: TKFieldFilterFunc = nil): string;

    /// <summary>The records as XML; AFrom/AFor page, AFieldFilterFunc filters fields.</summary>
    function GetAsXML(const AForDisplay: Boolean;
      const AFrom: Integer = 0; const AFor: Integer = 0;
      const AFieldFilterFunc: TKFieldFilterFunc = nil): string;

    /// <summary>Calls AProc for every record (including deleted).</summary>
    procedure ForEach(const AProc: TProc<TKRecord>);

    /// <summary>
    ///  Sorts the records by calling the specified compare function.
    /// </summary>
    procedure Sort(const ACompareFunc: TKRecordCompareFunc); reintroduce;

    /// <summary>Marks all records as clean (no pending changes).</summary>
    procedure MarkAsClean;
  end;

  /// <summary>A field definition in a store header (its name and datatype).</summary>
  TKHeaderField = class(TEFNode)
  private
    function GetFieldName: string;
  public
    /// <summary>The field's name.</summary>
    property FieldName: string read GetFieldName;
  end;

  /// <summary>
  ///  Describes the fields of a store (name + datatype). Apply creates the
  ///  matching field nodes on a record.
  /// </summary>
  TKHeader = class(TEFNode)
  private
    function GetField(I: Integer): TKHeaderField;
    function GetFieldCount: Integer;
  protected
    function GetChildClass(const AName: string): TEFNodeClass; override;
  public
    /// <summary>
    ///  Adds to ARecord one field node with no name and the correct datatype
    ///  for each header field.
    /// </summary>
    /// <remarks>
    ///  Names are not set in all records in order to save space. Fields are
    ///  meant to be accessed by name in the header and by position in records.
    /// </remarks>
    procedure Apply(const ARecord: TKRecord);

    /// <summary>Number of fields defined in the header.</summary>
    property FieldCount: Integer read GetFieldCount;
    /// <summary>The header fields, by index.</summary>
    property Fields[I: Integer]: TKHeaderField read GetField;

    /// <summary>Adds a header field with the given name and returns it.</summary>
    function AddField(const AFieldName: string): TKHeaderField;
    /// <summary>Fills List with the header field names, in order.</summary>
    procedure GetFieldNames(List: TStrings);
    /// <summary>Returns the header field with the given name, or nil.</summary>
    function FindField(const AFieldName: string): TKHeaderField;
    /// <summary>Returns the header field with the given name; raises if absent.</summary>
    function FieldByName(const AFieldName: string): TKHeaderField;
  end;

  /// <summary>Predicate over a record, used to filter records during store iteration.</summary>
  TKRecordPredicate = TPredicate<TKRecord>;

  /// <summary>
  ///  In-memory container of records with a header (field definitions) and a
  ///  key. Loads records from the database, tracks pending changes, supports
  ///  predicate-based iteration and aggregation (Count/Sum/Min/Max/Avg),
  ///  sorting, and JSON/XML rendering.
  /// </summary>
  TKStore = class(TEFTree)
  strict private
    FChangeNotificationsDisabledCount: Integer;
    FHeader: TKHeader;
    function GetRecords: TKRecords;
    function GetKey: TKKey;
    procedure SetKey(const AValue: TKKey);
    function GetRecordCount: Integer;
    function GetHeader: TKHeader;
  strict
  private
    function GetIsEmpty: Boolean; protected
    function GetChildClass(const AName: string): TEFNodeClass; override;
  public
    /// <summary>Frees the store's header.</summary>
    destructor Destroy; override;
  public
    /// <summary>Suspends change notifications (reentrant; pair with EnableChangeNotifications).</summary>
    procedure DisableChangeNotifications;
    /// <summary>Resumes change notifications suspended by DisableChangeNotifications.</summary>
    procedure EnableChangeNotifications;
    /// <summary>True if change notifications are currently enabled.</summary>
    function ChangeNotificationsEnabled: Boolean;
    /// <summary>Runs AProc with change notifications disabled, restoring them afterwards.</summary>
    procedure DoWithChangeNotificationsDisabled(const AProc: TProc);

    /// <summary>The store's key definition.</summary>
    property Key: TKKey read GetKey write SetKey;
    /// <summary>The header describing the store's fields (name + datatype).</summary>
    property Header: TKHeader read GetHeader;
    /// <summary>The records held by the store.</summary>
    property Records: TKRecords read GetRecords;
    /// <summary>Number of records in the store.</summary>
    property RecordCount: Integer read GetRecordCount;
    /// <summary>True if the store holds no records.</summary>
    property IsEmpty: Boolean read GetIsEmpty;

    /// <summary>Loads records by executing ACommandText on ADBConnection (optionally appending).</summary>
    procedure Load(const ADBConnection: TEFDBConnection;
      const ACommandText: string; const AAppend: Boolean = False;
      const AForEachRecord: TProc<TKRecord> = nil); overload;
    /// <summary>Loads records from an already-prepared query (optionally by field index).</summary>
    procedure Load(const ADBQuery: TEFDBQuery; const AAppend: Boolean = False;
      const AFieldsByIndex: Boolean = False;
      const AForEachRecord: TProc<TKRecord> = nil); overload;

    /// <summary>
    ///   Appends a record and fills it with the specified values.
    /// </summary>
    function AppendRecord(const AValues: TEFNode): TKRecord;

    /// <summary>
    ///  Removes the record from the store, if present.
    /// </summary>
    /// <remarks>
    ///  Calling this method will NOT trigger any database operation.
    ///  It is meant to cancel pending changes.
    /// </remarks>
    /// <seealso cref="TKRecord.MarkAsDeleted"></seealso>
    procedure RemoveRecord(const ARecord: TKRecord);

    /// <summary>The store's records as a JSON array; AFrom/AFor page, AFieldFilterFunc filters fields.
    /// This is the ready-made store→JSON entry point (view-aware for a TKViewTableStore).</summary>
    function GetAsJSON(const AForDisplay: Boolean; const AFrom: Integer = 0;
      const AFor: Integer = 0; const AFieldFilterFunc: TKFieldFilterFunc = nil): string;

    /// <summary>The store's records as XML; AFrom/AFor page the result.</summary>
    function GetAsXML(const AForDisplay: Boolean; const AFrom: Integer = 0;
      const AFor: Integer = 0): string;

    /// <summary>True if any record has unsaved changes (new/dirty/deleted).</summary>
    function ChangesPending: Boolean;

    /// <summary>
    ///  Iterates all records in the store (regardless of state)
    ///  calling APredicate for each record and then calling AProc when all
    ///  predicates return True. Use the optional predicate to filter
    ///  records before passing them to AProc.
    /// </summary>
    /// <param name="AProc">A procedure that receives a TKRecord.</param>
    /// <param name="APredicates">An array of functions that receive a TKRecord
    /// and return a Boolean indicating whether to include the record in the
    /// enumeration or not. You can pass predefined predicates such as All
    /// and NotDeleted or code your own.</param>
    procedure Iterate(const AProc: TProc<TKRecord>;
      const APredicates: array of TPredicate<TKRecord>);

    /// <summary>
    ///  Pass this as a predicate to one of the predicate-accepting
    ///  methods to specify that you want to include all records (including
    ///  those marked as deleted).
    /// </summary>
    function All: TPredicate<TKRecord>;

    /// <summary>
    ///  Pass this as a predicate to one of the predicate-accepting
    ///  methods to specify that you want to include all records except
    ///  those marked as deleted.
    /// </summary>
    function ExcludeDeleted: TPredicate<TKRecord>;

    /// <summary>
    ///  Returns the number of records in which all the specified
    ///  predicates hold (that is, all return True for a given record).
    /// </summary>
    function Count(const APredicates: array of TPredicate<TKRecord>): Integer; overload;

    /// <summary>
    ///  Returns the number of non-deleted records in which the specified
    ///  field has the specified value. This is a special case of the more generic
    ///  predicate-based Count method.
    /// </summary>
    function Count(const AFieldName: string; const AValue: Variant): Integer; overload;

    /// <summary>Maximum value of the given field over non-deleted records.</summary>
    function Max(const AFieldName: string): Variant;
    /// <summary>Minimum value of the given field over non-deleted records.</summary>
    function Min(const AFieldName: string): Variant;
    /// <summary>Sum of the given field over non-deleted records.</summary>
    function Sum(const AFieldName: string): Variant;
    /// <summary>Average of the given field over non-deleted records.</summary>
    function Avg(const AFieldName: string): Variant;

    /// <summary>
    ///  Sorts the store records by calling the specified compare function.
    /// </summary>
    procedure Sort(const ACompareFunc: TKRecordCompareFunc);

    /// <summary>
    ///  Locates and returns a record from the key values stored in AKey.
    ///  Raises an exception if the record is not found.
    /// </summary>
    /// <param name="AKey">
    ///  Object containing at least on top-level pair for each key value.
    /// </param>
    /// <param name="AFormatSettings">
    ///  Used to interpret string values (all pair values are read as string and
    ///  then converted according to this settings object).
    /// </param>
    /// <param name="ATranslator">
    ///  Pass a translation function if key names in AKey do not match
    ///  wanted child node names and you need to translate them. The function
    ///  receives the child name and should return the corresponding key name.
    /// </param>
    /// <param name="AValueIndex">
    ///  If each pair in AKey contains more than one value, set this param to
    ///  an index >=0 to consider that value. Normally each pair contains a
    ///  single value, so you just don't pass this param.
    /// </param>
    function GetRecord(const AKey: TEFTree; const AFormatSettings: TFormatSettings;
      const ATranslator: TNameTranslator = nil; const AValueIndex: Integer = -1): TKRecord;
    function FindRecord(const AKey: TEFTree; const AFormatSettings: TFormatSettings;
      const ATranslator: TNameTranslator = nil; const AValueIndex: Integer = -1): TKRecord;
  end;

implementation

uses
  System.Math,
  System.Variants,
  System.StrUtils,
  Data.FMTBcd,
  EF.Macros,
  EF.StrUtils,
  EF.Localization,
  EF.JSON,
  EF.XML,
  EF.SQL,
  Kitto.Types,
  Kitto.Config,
  Kitto.Web.Session;

// A value as text for SQL: numbers without the separators of the locale.
function SQLTextOf(const AValue: Variant; const AText: string): string;
begin
  case VarType(AValue) and varTypeMask of
    varSingle, varDouble, varCurrency:
      Result := FloatToStr(AValue, TFormatSettings.Invariant);
  else
    Result := AText;
  end;
end;

{ TKStore }

function TKStore.AppendRecord(const AValues: TEFNode): TKRecord;
var
  LRecord: TKRecord;
begin
  DoWithChangeNotificationsDisabled(
    procedure
    begin
      LRecord := Records.AppendAndInitialize;
      if Assigned(AValues) then
        LRecord.ReadFromNode(AValues);
    end);
  Result := LRecord;
end;

function TKStore.Avg(const AFieldName: string): Variant;
var
  LSum: Variant;
  LCount: Integer;
begin
  LSum := 0;
  LCount := 0;
  Iterate(
    procedure (ARecord: TKRecord)
    begin
      if not VarIsNull(LSum) then
      begin
        LSum := LSum + ARecord.FieldByName(AFieldName).Value;
        Inc(LCount);
      end;
    end,
    [ExcludeDeleted()]);
  Result := LSum / LCount;
end;

function TKStore.ChangeNotificationsEnabled: Boolean;
begin
  Result := FChangeNotificationsDisabledCount <= 0;
end;

function TKStore.ChangesPending: Boolean;
var
  I: Integer;
begin
  Result := False;
  for I := 0 to RecordCount - 1 do
  begin
    if Records[I].ChangesPending then
    begin
      Result := True;
      Break;
    end;
  end;
end;

function TKStore.All: TPredicate<TKRecord>;
begin
  Result := function(ARecord: TKRecord): Boolean
            begin
              Result := True;
            end;
end;

procedure TKStore.EnableChangeNotifications;
begin
  Dec(FChangeNotificationsDisabledCount);
end;

function TKStore.ExcludeDeleted: TPredicate<TKRecord>;
begin
  Result := function(ARecord: TKRecord): Boolean
            begin
              Result := not ARecord.IsDeleted;
            end;
end;

function TKStore.FindRecord(const AKey: TEFTree;
  const AFormatSettings: TFormatSettings; const ATranslator: TNameTranslator;
  const AValueIndex: Integer): TKRecord;
var
  LKeyNode: TEFNode;
begin
  Assert(Assigned(AKey), 'Assigned(AKey)');

  LKeyNode := TEFNode.Create;
  try
    LKeyNode.Assign(Key);
    LKeyNode.CopyChildValues(AKey, True, AFormatSettings, ATranslator, AValueIndex);
    Result := Records.FindRecord(LKeyNode);
  finally
    FreeAndNil(LKeyNode);
  end;
end;

procedure TKStore.Iterate(const AProc: TProc<TKRecord>;
  const APredicates: array of TPredicate<TKRecord>);
var
  I: Integer;
  LPredicate: TPredicate<TKRecord>;
  LAllowed: Boolean;
begin
  if Assigned(AProc) then
  begin
    for I := 0 to RecordCount - 1 do
    begin
      LAllowed := True;
      for LPredicate in APredicates do
      begin
        if LAllowed then
          LAllowed := LPredicate(Records[I]);
        if not LAllowed then
          Break;
      end;
      if LAllowed then
        AProc(Records[I]);
    end;
  end;
end;

function TKStore.Count(const APredicates: array of TPredicate<TKRecord>): Integer;
var
  LCount: Integer;
begin
  LCount := 0;
  Iterate(
    procedure (ARecord: TKRecord)
    begin
      Inc(LCount);
    end,
    APredicates);
  Result := LCount;
end;

function TKStore.Count(const AFieldName: string; const AValue: Variant): Integer;
var
  LValue: Variant;
  LPredicate: TPredicate<TKRecord>;
begin
  LValue := AValue;
  LPredicate :=
    function (ARecord: TKRecord): Boolean
    begin
      Result := ARecord.FieldByName(AFieldName).Value = LValue; // Cannot capture AValue.
    end;
  Result := Count([ExcludeDeleted(), LPredicate]);
end;

function TKStore.Max(const AFieldName: string): Variant;
var
  LMaxValue: Variant;
begin
  LMaxValue := Null;
  Iterate(
    procedure (ARecord: TKRecord)
    begin
      if VarIsNull(LMaxValue) or (LMaxValue < ARecord.FieldByName(AFieldName).Value) then
        LMaxValue := ARecord.FieldByName(AFieldName).Value;
    end,
    [ExcludeDeleted()]);
  Result := LMaxValue;
end;

function TKStore.Min(const AFieldName: string): Variant;
var
  LMinValue: Variant;
begin
  LMinValue := Null;
  Iterate(
    procedure (ARecord: TKRecord)
    begin
      if VarIsNull(LMinValue) or (LMinValue < ARecord.FieldByName(AFieldName).Value) then
        LMinValue := ARecord.FieldByName(AFieldName).Value;
    end,
    [ExcludeDeleted()]);
  Result := LMinValue;
end;

destructor TKStore.Destroy;
begin
  FreeAndNil(FHeader);
  inherited;
end;

procedure TKStore.DisableChangeNotifications;
begin
  Inc(FChangeNotificationsDisabledCount);
end;

procedure TKStore.DoWithChangeNotificationsDisabled(const AProc: TProc);
begin
  if Assigned(AProc) then
  begin
    DisableChangeNotifications;
    try
      AProc;
    finally
      EnableChangeNotifications;
    end;
  end;
end;

function TKStore.GetAsJSON(const AForDisplay: Boolean; const AFrom: Integer;
  const AFor: Integer; const AFieldFilterFunc: TKFieldFilterFunc): string;
begin
  Result := Records.GetAsJSON(AForDisplay, AFrom, AFor, AFieldFilterFunc);
end;

function TKStore.GetAsXML(const AForDisplay: Boolean; const AFrom: Integer;
  const AFor: Integer): string;
begin
  Result := Records.GetAsXML(AForDisplay, AFrom, AFor);
end;

function TKStore.GetChildClass(const AName: string): TEFNodeClass;
begin
  if SameText(AName, 'Header') then
    Result := TKHeader
  else if SameText(AName, 'Records') then
    Result := TKRecords
  else
    Result := inherited GetChildClass(AName);
end;

function TKStore.GetHeader: TKHeader;
begin
  Result := FindChild('Header', True) as TKHeader;
end;

function TKStore.GetIsEmpty: Boolean;
begin
  Result := RecordCount = 0;
end;

function TKStore.GetKey: TKKey;
begin
  Result := Records.Key;
end;

function TKStore.GetRecord(const AKey: TEFTree; const AFormatSettings: TFormatSettings;
  const ATranslator: TNameTranslator; const AValueIndex: Integer): TKRecord;
var
  LKeyNode: TEFNode;
begin
  Assert(Assigned(AKey), 'Assigned(AKey)');

  LKeyNode := TEFNode.Create;
  try
    LKeyNode.Assign(Key);
    LKeyNode.CopyChildValues(AKey, True, AFormatSettings, ATranslator, AValueIndex);
    Result := Records.GetRecord(LKeyNode);
  finally
    FreeAndNil(LKeyNode);
  end;
end;

function TKStore.GetRecordCount: Integer;
begin
  Result := Records.RecordCount;
end;

function TKStore.GetRecords: TKRecords;
begin
  Result := FindChild('Records', True) as TKRecords;
end;

procedure TKStore.Load(const ADBQuery: TEFDBQuery; const AAppend: Boolean;
  const AFieldsByIndex: Boolean; const AForEachRecord: TProc<TKRecord>);
var
  LRecord: TKRecord;
begin
  Assert(Assigned(ADBQuery), 'Assigned(ADBQuery)');

  DoWithChangeNotificationsDisabled(
    procedure
    begin
      if not AAppend then
        Records.Clear;
      if not ADBQuery.IsOpen then
        ADBQuery.Open;
      TEFMacroExpansionEngine.Instance.DisableForCurrentThread;
      try
        while not ADBQuery.DataSet.Eof do
        begin
          LRecord := Records.AppendAndInitialize;
          LRecord.ReadFromFields(ADBQuery.DataSet.Fields, AFieldsByIndex);
          if Assigned(AForEachRecord) then
            AForEachRecord(LRecord);
          ADBQuery.DataSet.Next;
        end;
      finally
        TEFMacroExpansionEngine.Instance.EnableForCurrentThread;
      end;
    end);
end;

procedure TKStore.Load(const ADBConnection: TEFDBConnection;
  const ACommandText: string; const AAppend: Boolean;
  const AForEachRecord: TProc<TKRecord>);
var
  LDBQuery: TEFDBQuery;
begin
  Assert(Assigned(ADBConnection), 'Assigned(ADBConnection)');
  Assert(ACommandText <> '', 'ACommandText <> ''''');

  LDBQuery := ADBConnection.CreateDBQuery;
  try
    LDBQuery.CommandText := ACommandText;
    LDBQuery.Open;
    try
      Load(LDBQuery, AAppend, False, AForEachRecord);
    finally
      LDBQuery.Close;
    end;
  finally
    FreeAndNil(LDBQuery);
  end;
end;

procedure TKStore.RemoveRecord(const ARecord: TKRecord);
begin
  Records.Remove(ARecord);
end;

procedure TKStore.SetKey(const AValue: TKKey);
begin
  Records.Key := AValue;
end;

procedure TKStore.Sort(const ACompareFunc: TKRecordCompareFunc);
begin
  Records.Sort(ACompareFunc);
end;

function TKStore.Sum(const AFieldName: string): Variant;
var
  LSum: Variant;
begin
  LSum := 0;
  Iterate(
    procedure (ARecord: TKRecord)
    begin
      if not VarIsNull(LSum) then
        LSum := LSum + ARecord.FieldByName(AFieldName).Value;
    end,
    [ExcludeDeleted()]);
  Result := LSum;
end;

{ TKRecords }

function TKRecords.Append: TKRecord;
begin
  Result := AddChild('Record') as TKRecord;
end;

function TKRecords.AppendAndInitialize: TKRecord;
begin
  Result := Append;
  Store.Header.Apply(Result);
  Assert(Result.FieldCount = Store.Header.ChildCount, 'Result.FieldCount = Store.Header.ChildCount');
end;

procedure TKRecords.Clear;
begin
  inherited;
  // Must keep the name even when cleared.
  Name := 'Records';
end;

procedure TKRecords.AfterConstruction;
begin
  inherited;
  FKey := TKKey.Create;
end;

destructor TKRecords.Destroy;
begin
  FreeAndNil(FKey);
  inherited;
end;

function TKRecords.FindRecord(const AValues: TEFNode): TKRecord;
var
  I: Integer;
begin
  Assert(Assigned(AValues), 'Assigned(AValues)');

  Result := nil;
  for I := 0 to RecordCount - 1 do
  begin
    if Records[I].MatchesValues(AValues) then
    begin
      Result := Records[I];
      Break;
    end;
  end;
end;

procedure TKRecords.ForEach(const AProc: TProc<TKRecord>);
var
  I: Integer;
begin
  if Assigned(AProc) then
    for I := 0 to RecordCount - 1 do
      AProc(Records[I]);
end;

function TKRecords.EnumAllRecords(ARecord: TKRecord): Boolean;
begin
  Result := True;
end;

function TKRecords.EnumNonDeletedRecords(ARecord: TKRecord): Boolean;
begin
  Result := not ARecord.IsDeleted;
end;

procedure TKRecords.EnumRecords(const AFrom, AFor: Integer;
  const APredicate: TFunc<TKRecord, Boolean>; const AProc: TProc<TKRecord>);
var
  I: Integer;
  LTo: Integer;
  LCount: Integer;
  LRecordCount: Integer;
begin
  LRecordCount := GetRecordCount(APredicate);

  if AFor > 0 then
    LTo := Min(LRecordCount - 1, AFrom + AFor - 1)
  else
    LTo := LRecordCount - 1;

  LCount := LTo - AFrom + 1;
  I := AFrom;
  while LCount > 0 do
  begin
    if APredicate(Records[I]) then
    begin
      AProc(Records[I]);
      Dec(LCount);
    end;
    Inc(I);
  end;
end;

function TKRecords.GetAsJSON(const AForDisplay: Boolean;
  const AFrom: Integer; const AFor: Integer;
  const AFieldFilterFunc: TKFieldFilterFunc): string;
var
  LResult: string;
begin
  LResult := '';
  EnumRecords(AFrom, AFor, EnumNonDeletedRecords,
    procedure(ARecord: TKRecord)
    begin
      if LResult = '' then
        LResult := ARecord.GetAsJSON(AForDisplay, AFieldFilterFunc)
      else
        LResult := LResult + ',' + ARecord.GetAsJSON(AForDisplay, AFieldFilterFunc);
    end);
  Result := '[' + LResult + ']';
end;

function TKRecords.GetAsXML(const AForDisplay: Boolean;
  const AFrom, AFor: Integer; const AFieldFilterFunc: TKFieldFilterFunc): string;
var
  LTagName: string;
  LResult: string;
begin
  LResult := '';
  EnumRecords(AFrom, AFor, EnumNonDeletedRecords,
    procedure(ARecord: TKRecord)
    begin
      if LResult = '' then
        LResult := ARecord.GetAsXML(AForDisplay, AFieldFilterFunc)
      else
        LResult := LResult + ARecord.GetAsXML(AForDisplay, AFieldFilterFunc);
    end);
  LTagName := GetXMLTagName;
  Result := Format(XMLTagFormat,[LTagName, LResult, LTagName]);
end;

function TKRecords.GetChildClass(const AName: string): TEFNodeClass;
begin
  Result := TKRecord;
end;

function TKRecords.GetRecord(const AValues: TEFNode): TKRecord;
begin
  Result := FindRecord(AValues);
  if not Assigned(Result) then
    raise EKError.CreateFmt(_('Record not found for predicate {%s}.'), [AValues.GetChildStrings(' and ', '=')]);
end;

function TKRecords.GetRecordCount: Integer;
begin
  Result := ChildCount;
end;

function TKRecords.GetRecordCount(const APredicate: TFunc<TKRecord, Boolean>): Integer;
var
  I: Integer;
begin
  Result := ChildCount;
  for I := 0 to RecordCount - 1 do
    if not APredicate(Records[I]) then
      Dec(Result);
end;

function TKRecords.GetStore: TKStore;
begin
  Result := Parent as TKStore;
end;

function TKRecords.GetXMLTagName: string;
begin
  Result := Name;
end;

procedure TKRecords.MarkAsClean;
begin
  ForEach(
    procedure (ARecord: TKRecord)
    begin
      ARecord.MarkAsClean;
    end);
end;

procedure TKRecords.Remove(const ARecord: TKRecord);
begin
  RemoveChild(ARecord);
end;

procedure TKRecords.SetKey(const AValue: TKKey);
begin
  FKey.Assign(AValue);
end;

procedure TKRecords.Sort(const ACompareFunc: TKRecordCompareFunc);
begin
  inherited Sort(
    function (ALeft, ARight: TEFNode): Integer
    begin
      Result := ACompareFunc(TKRecord(ALeft), TKRecord(ARight));
    end
  );
end;

function TKRecords.GetRecordByIndex(I: Integer): TKRecord;
begin
  Result := Children[I] as TKRecord;
end;

{ TKKey }

function TKKey.GetChildClass(const AName: string): TEFNodeClass;
begin
  Result := TKKeyField;
end;

function TKKey.GetField(I: Integer): TKKeyField;
begin
  Result := Children[I] as TKKeyField;
end;

function TKKey.GetFieldCount: Integer;
begin
  Result := ChildCount;
end;

function TKKey.GetFieldNames: TStringDynArray;
var
  I: Integer;
begin
  SetLength(Result, FieldCount);
  for I := 0 to FieldCount - 1 do
    Result[I] := Fields[I].Name;
end;

procedure TKKey.SetFieldNames(const AFieldNames: TStringDynArray);
var
  I: Integer;
begin
  Assert(Length(AFieldNames) > 0, 'Length(AFieldNames) > 0');

  Clear;
  for I := Low(AFieldNames) to High(AFieldNames) do
    AddChild(TKKeyField.Create(AFieldNames[I]));
end;

{ TKRecord }

procedure TKRecord.EnumFields(const AProc: TFunc<TKField, Boolean>);
var
  I: Integer;
begin
  if Assigned(AProc) then
  begin
    for I := 0 to FieldCount - 1 do
    begin
      if not AProc(Fields[I]) then
        Break;
    end;
  end;
end;

procedure TKRecord.ExpandExpression(var AExpression: string);
var
  I: Integer;
  LField: TKField;
begin
  // Case-insensitive {FieldName} lookup: two field names differing only in
  // case can't usefully coexist (TEFTree.FindChild uses SameText), so
  // accepting any case in the macro is unambiguous and lets developers write
  // {Description} naturally even when the field is declared DESCRIPTION.
  for I := 0 to FieldCount - 1 do
  begin
    LField := Fields[I];
    AExpression := StringReplace(AExpression, Format('{%s}', [LField.FieldName]),
      LField.AsString, [rfReplaceAll, rfIgnoreCase]);
  end;
end;

procedure TKRecord.ExpandSQLExpression(var AExpression: string);
var
  I: Integer;
  LField: TKField;
begin
  for I := 0 to FieldCount - 1 do
  begin
    LField := Fields[I];
    if Pos('{', AExpression) = 0 then
      Break;
    SQLReplaceUserValue(AExpression, Format('{%s}', [LField.FieldName]),
      SQLTextOf(LField.Value, LField.AsString));
  end;
end;

function TKRecord.AddDetailStore(const AStore: TKStore): TKStore;
begin
  GetDetailStores.Add(AStore);
  Result := AStore;
end;

function TKRecord.AddField(const AHeaderField: TKHeaderField): TKField;
begin
  Result := AddChild(AHeaderField.Name) as TKField;
  Result.HeaderField := AHeaderField;
end;

procedure TKRecord.AfterConstruction;
begin
  inherited;
  SetState(rsNew);
end;

procedure TKRecord.Backup;
begin
  if not Assigned(FBackup) then
    // The backup must be a record, not a plain node. TEFTree.Assign builds the
    // copy by cloning each child through the *destination's* GetChildClass, so
    // only a TKRecord yields TKField children - the sole class able to carry
    // over the header field, which is what gives a field its name, data type
    // and view field. With a plain TEFNode the copy would hold anonymous
    // nodes, and Restore would clone our fields back from them, leaving every
    // field headerless (TKField.Assign can only take the header from another
    // TKField).
    FBackup := TKRecord.Create;
  FBackup.Assign(Self);
end;

procedure TKRecord.ClearBackup;
begin
  FreeAndNil(FBackup);
end;

function TKRecord.ChangesPending: Boolean;
var
  I: Integer;
begin
  Result := FState <> rsClean;
  if not Result then
  begin
    for I := 0 to DetailStoreCount - 1 do
    begin
      if DetailStores[I].ChangesPending then
      begin
        Result := True;
        Break;
      end;
    end;
  end;
end;

destructor TKRecord.Destroy;
begin
  FreeAndNil(FDetailStores);
  FreeAndNil(FBackup);
  inherited;
end;

function TKRecord.FieldByName(const AFieldName: string): TKField;
begin
  Result := FindField(AFieldName);
  if not Assigned(Result) then
    raise EKError.CreateFmt(_('Field %s not found.'), [AFieldName]);
end;

procedure TKRecord.FieldChanging(const AField: TKField; const AOldValue: Variant;
  var ANewValue: Variant; var ADoIt: Boolean);
begin
end;

procedure TKRecord.FieldChanged(const AField: TKField; const AOldValue, ANewValue: Variant);
begin
  if Assigned(FOnFieldChange) then
    FOnFieldChange(AField, AOldValue, ANewValue);
end;

function TKRecord.FindField(const AFieldName: string): TKField;
var
  I: Integer;
begin
  Result := nil;
  for I := 0 to FieldCount - 1 do
  begin
    if SameText(Fields[I].FieldName, AFieldName) then
    begin
      Result := Fields[I];
      Break;
    end;
  end;
end;

function TKRecord.GetAsJSON(const AForDisplay: Boolean; const AFieldFilterFunc: TKFieldFilterFunc): string;
var
  I: Integer;
  LJSON: string;
begin
  Result := '';
  for I := 0 to FieldCount - 1 do
  begin
    if not Assigned(AFieldFilterFunc) or AFieldFilterFunc(Fields[I]) then
    begin
      LJSON := Fields[I].GetAsJSON(AForDisplay);
      if LJSON <> '' then
      begin
        if Result <> '' then
          Result := Result + ',' + LJSON
        else
          Result := LJSON;
      end;
    end;
  end;
  Result := '{' + Result + '}';
end;

function TKRecord.GetAsXML(const AForDisplay: Boolean; const AFieldFilterFunc: TKFieldFilterFunc): string;
var
  I: Integer;
  LXML, LTagName: string;
  LDetailStore: TKStore;
begin
  Result := '';
  for I := 0 to FieldCount - 1 do
  begin
    if not Assigned(AFieldFilterFunc) or not AFieldFilterFunc(Fields[I]) then
    begin
      LXML := Fields[I].GetAsXML(AForDisplay);
      if LXML <> '' then
        Result := Result + sLineBreak + LXML
      else
        Result := LXML;
    end;
  end;
  for I := 0 to DetailStoreCount -1 do
  begin
    LDetailStore := DetailStores[I];
    Result := Result + LDetailStore.GetAsXML(AForDisplay);
  end;
  LTagName := GetXMLTagName;
  Result := Format(XMLTagFormat,[LTagName, Result, LTagName]);
end;

function TKRecord.GetChildClass(const AName: string): TEFNodeClass;
begin
  Result := TKField;
end;

function TKRecord.GetDetailsStore(I: Integer): TKStore;
begin
  Assert(Assigned(FDetailStores), 'Assigned(FDetailStores)');

  Result := FDetailStores[I];
end;

function TKRecord.GetDetailStoreCount: Integer;
begin
  if Assigned(FDetailStores) then
    Result := FDetailStores.Count
  else
    Result := 0;
end;

function TKRecord.GetDetailStores: TObjectList<TKStore>;
begin
  if not Assigned(FDetailStores) then
    FDetailStores := TObjectList<TKStore>.Create;
  Result := FDetailStores;
end;

function TKRecord.GetDetailStoreList: TObjectList<TKStore>;
begin
  Result := GetDetailStores;
end;

function TKRecord.GetField(I: Integer): TKField;
begin
  Result := Children[I] as TKField;
end;

function TKRecord.GetFieldCount: Integer;
begin
  Result := ChildCount;
end;

function TKRecord.GetFieldValues(const AFieldNames: TStringDynArray): Variant;
var
  I: Integer;
begin
  Result := VarArrayCreate([Low(AFieldNames), High(AFieldNames)], varVariant);
  for I := Low(AFieldNames) to High(AFieldNames) do
    Result[I] := FieldByName(AFieldNames[I]).Value;
end;

function TKRecord.GetFieldValuesAsString(const AFieldNames: TStringDynArray; const ASeparator: string): string;
var
  I: Integer;
begin
  for I := Low(AFieldNames) to High(AFieldNames) do
    if I = Low(AFieldNames) then
      Result := FieldByName(AFieldNames[I]).AsString
    else
      Result := Result + ASeparator + FieldByName(AFieldNames[I]).AsString;
end;

function TKRecord.GetIsDeleted: Boolean;
begin
  Result := FState = rsDeleted;
end;

function TKRecord.GetIsNew: Boolean;
begin
  Result := FState = rsNew;
end;

function TKRecord.GetKey: TKKey;
begin
  Result := Records.Key;
end;

function TKRecord.GetRecords: TKRecords;
begin
  Result := Parent as TKRecords;
end;

function TKRecord.GetStore: TKStore;
begin
  Result := Records.Store;
end;

function TKRecord.GetXMLTagName: string;
begin
  Result := Name;
end;

procedure TKRecord.HandleSetToNullInstructions;
begin
  EnumFields(
    function (AField: TKField): Boolean
    begin
      if AField.GetBoolean('Sys/SetToNull') then
        AField.SetToNull;
      Result := True;
    end
  );
end;

procedure TKRecord.MarkAsClean;
begin
  SetState(rsClean);
end;

procedure TKRecord.MarkAsDeleted;
begin
  SetState(rsDeleted);
end;

procedure TKRecord.MarkAsModified;
begin
  if not (FState in [rsNew, rsDeleted]) then
    SetState(rsDirty);
end;

procedure TKRecord.MarkAsNew;
begin
  SetState(rsNew);
end;

function TKRecord.MatchesValues(const AValues: TEFNode): Boolean;
var
  I: Integer;
begin
  Assert(Assigned(AValues), 'Assigned(AValues)');

  Result := True;
  for I := 0 to AValues.ChildCount - 1 do
  begin
    if not FieldByName(AValues[I].Name).EqualsValue(AValues[I].Value) then
    begin
      Result := False;
      Break;
    end;
  end;
end;

procedure TKRecord.ReadFromFields(const AFields: TFields; const AByIndex: Boolean);
var
  I: Integer;
  LDBField: TField;
  LFieldName: string;
  LValue: string;
  LFirst: Boolean;
begin
  Assert(Assigned(AFields), 'Assigned(AFields)');
  if AByIndex then
    Assert(FieldCount = AFields.Count, 'FieldCount = AFields.Count');

  Backup;
  try
    for I := 0 to FieldCount - 1 do
    begin
      if AByIndex then
        LDBField := AFields[I]
      else
      begin
        if (I < AFields.Count) then
          LDBField := AFields[I]
        else
          LDBField := nil;
        if not Assigned(LDBField) or not SameText(LDBField.FieldName, Fields[I].FieldName) then
          LDBField := AFields.FindField(TranslateFieldName(Fields[I].FieldName));
      end;
      if Assigned(LDBField) then
      begin
        Fields[I].AssignFieldValue(LDBField);
        Fields[I].MarkAsUnmodified;
      end
      // Field not found - might be a concatenation.
      else if Fields[I].FieldName.Contains(TKConfig.Instance.MultiFieldSeparator) then
      begin
        LValue := '';
        LFirst := True;
        // Use a flag rather than testing LValue = '': a leading empty part must
        // still be followed by the separator, or the part count gets lost.
        for LFieldName in Split(Fields[I].FieldName, TKConfig.Instance.MultiFieldSeparator) do
        begin
          if LFirst then
            LValue := AFields.FieldByName(TranslateFieldName(LFieldName)).AsString
          else
            LValue := LValue + TKConfig.Instance.MultiFieldSeparator + AFields.FieldByName(TranslateFieldName(LFieldName)).AsString;
          LFirst := False;
        end;
        Fields[I].AsString := LValue;
        Fields[I].MarkAsUnmodified;
      end;
      // Still not found - must be a reference.
    end;
    SetState(rsClean);
  except
    Restore;
    raise;
  end;
  // Load succeeded: the backup is only a rollback for the block above.
  ClearBackup;
end;

procedure TKRecord.ReadFromNode(const ANode: TEFNode);
var
  I: Integer;
  LSourceNode: TEFNode;
begin
  Assert(Assigned(ANode), 'Assigned(ANode)');

  Backup;
  try
    for I := 0 to FieldCount - 1 do
    begin
      LSourceNode := ANode.FindNode(Fields[I].FieldName);
      if Assigned(LSourceNode) then
        Fields[I].AssignValue(LSourceNode);
    end;
    InternalAfterReadFromNode;
    if FState = rsClean then
      SetState(rsDirty);
  except
    Store.DoWithChangeNotificationsDisabled(
      procedure
      begin
        Restore;
      end);
    raise;
  end;
  // Read succeeded: the backup is only a rollback for the block above.
  ClearBackup;
end;

procedure TKRecord.InternalAfterReadFromNode;
begin
end;

procedure TKRecord.Restore;
begin
  Assert(Assigned(FBackup), 'Assigned(FBackup)');

  // Fields are re-created by cloning the backup's ones, which carry the header
  // field along (see Backup): the restored record is therefore fully usable,
  // as Restore runs while an exception is propagating and the record lives on
  // in the session store.
  Assign(FBackup);
end;

procedure TKRecord.RestorePreviousState;
begin
  SetState(FPreviousState);
end;

procedure TKRecord.SetState(const AValue: TKRecordState);
begin
  FPreviousState := FState;
  FState := AValue;
end;

procedure TKRecord.SetTransientProperty(const ASubjectType, ASubjectName, APropertyName: string; const AValue: Variant);
begin
  if Assigned(FOnSetTransientProperty) then
    FOnSetTransientProperty(ASubjectType, ASubjectName, APropertyName, AValue);
end;

function TKRecord.TranslateFieldName(const AFieldName: string): string;
begin
  Result := AFieldName;
end;

{ TKField }

function TKField.GetJSONName: string;
begin
  Result := FieldName;
end;

procedure TKField.Assign(const ASource: TEFTree; const AProc: TEFTree.TAssignNodeProc);
begin
  if ASource is TKField then
    FHeaderField := TKField(ASource).HeaderField;
  inherited;
end;

function TKField.GetAsJSON(const AForDisplay: Boolean): string;
begin
  if DataType.SupportsJSON then
  begin
    // Always quote when AForDisplay = True, so that thousand separators don't get in the way.
    Result := QuoteJSONStr(GetJSONName) + ':' + GetAsJSONValue(AForDisplay, AForDisplay or DataType.NeedsQuotes);
    if AForDisplay then
    begin
      Result := ReplaceStr(Result, #13#10, '<br/>');
      Result := ReplaceStr(Result, #10, '<br/>');
      Result := ReplaceStr(Result, #13, '<br/>');
    end;
  end
  else
    Result := '';
end;

function TKField.GetAsJSONValue(const AForDisplay: Boolean; const AQuote: Boolean;
  const AEmptyNulls: Boolean): string;
var
  LJSFormatSettings: TFormatSettings;
begin
  LJSFormatSettings := TKConfig.JSFormatSettings;
  // Store the number of decimal digits so that decimal values can be formatted correctly.
  LJSFormatSettings.CurrencyDecimals := GetDecimalPrecision;
  Result := DataType.NodeToJSONValue(AForDisplay, Self, LJSFormatSettings, AQuote, AEmptyNulls);
end;

function TKField.GetDecimalPrecision: Integer;
begin
  Result := 2;
end;

function TKField.GetAsXML(const AForDisplay: Boolean): string;
begin
  if DataType.SupportsXML then
    Result := GetAsXMLValue(AForDisplay)
  else
    Result := '';
end;

function TKField.GetAsXMLValue(const AForDisplay: Boolean;
  const AEmptyNulls: Boolean = False): string;
begin
  Result := DataType.NodeToXMLValue(AForDisplay, Self, TKWebSession.CurrentFormatSettings, AEmptyNulls);
end;

function TKField.GetDataType: TEFDataType;
begin
  Assert(Assigned(FHeaderField), 'Assigned(FHeaderField)');

  Result := FHeaderField.DataType;
end;

function TKField.GetFieldName: string;
begin
  Assert(Assigned(FHeaderField), 'Assigned(FHeaderField)');

  Result := FHeaderField.FieldName;
end;

function TKField.GetName: string;
begin
  // Needed for when the field is passed to clients expecting a plain node.
  Result := FieldName;
end;

function TKField.GetParentRecord: TKRecord;
begin
  Result := Parent as TKRecord;
end;

function TKField.GetXMLTagName: string;
begin
  Result := FieldName;
end;

function TKField.IsCompositeField: Boolean;
begin
  Result := FieldName.Contains(TKConfig.Instance.MultiFieldSeparator);
end;

function TKField.IsPartOfCompositeField: Boolean;
var
  LFound: Boolean;
begin
  LFound := False;
  ParentRecord.EnumFields(
    function(AField: TKField): Boolean
    begin
      if AField.IsCompositeField then
        LFound := MatchText(FieldName, AField.FieldName.Split([TKConfig.Instance.MultiFieldSeparator], TStringSplitOptions.None));
      Result := not LFound;
    end);
  Result := LFound;
end;

procedure TKField.MarkAsUnmodified;
begin
  FIsModified := False;
end;

procedure TKField.SetToNull(const AForceChangeNotification: Boolean);
begin
  if AForceChangeNotification or not VarIsNull(Value) then
  begin
    FIsModified := True;
    if Assigned(ParentRecord) then
      ParentRecord.MarkAsModified;
  end;
  inherited;
end;

procedure TKField.SetTransientProperty(const APropertyName: string; const AValue: Variant);
begin
  if Assigned(ParentRecord) then
    ParentRecord.SetTransientProperty('Field', FieldName, APropertyName, AValue);
end;

procedure TKField.SetValue(const AValue: Variant);
begin
  if not CompareValues(AValue, Value) then
  begin
    FIsModified := True;
    if ParentRecord <> nil then
      ParentRecord.MarkAsModified;
  end;
  inherited;
end;

procedure TKField.ValueChanged(const AOldValue, ANewValue: Variant);
begin
  inherited;
  if Assigned(ParentRecord) and Assigned(ParentRecord.Store) and ParentRecord.Store.ChangeNotificationsEnabled then
    ParentRecord.FieldChanged(Self, AOldValue, ANewValue);
end;

procedure TKField.ValueChanging(const AOldValue: Variant;
  var ANewValue: Variant; var ADoIt: Boolean);
begin
  inherited;
  if Assigned(ParentRecord) and Assigned(ParentRecord.Store) and ParentRecord.Store.ChangeNotificationsEnabled then
    ParentRecord.FieldChanging(Self, AOldValue, ANewValue, ADoIt);
end;

{ TKHeader }

function TKHeader.AddField(const AFieldName: string): TKHeaderField;
begin
  Result := AddChild(AFieldName) as TKHeaderField;
end;

procedure TKHeader.Apply(const ARecord: TKRecord);
var
  I: Integer;
begin
  Assert(Assigned(ARecord), 'Assigned(ARecord)');

  ARecord.ClearChildren;
  for I := 0 to FieldCount - 1 do
    ARecord.AddField(Fields[I]);
end;

function TKHeader.FieldByName(const AFieldName: string): TKHeaderField;
begin
  Result := FindField(AFieldName);
  if not Assigned(Result) then
    raise EKError.CreateFmt(_('Field %s not found.'), [AFieldName]);
end;

function TKHeader.FindField(const AFieldName: string): TKHeaderField;
var
  I: Integer;
begin
  Result := nil;
  for I := 0 to FieldCount - 1 do
  begin
    if SameText(Fields[I].FieldName, AFieldName) then
    begin
      Result := Fields[I];
      break;
    end;
  end;
end;

function TKHeader.GetChildClass(const AName: string): TEFNodeClass;
begin
  Result := TKHeaderField;
end;

function TKHeader.GetField(I: Integer): TKHeaderField;
begin
  Result := Children[I] as TKHeaderField;
end;

function TKHeader.GetFieldCount: Integer;
begin
  Result := ChildCount;
end;

procedure TKHeader.GetFieldNames(List: TStrings);
var
  I: integer;
begin
  List.Clear;
  for I := 0 to FieldCount - 1 do
    List.Add(Fields[I].FieldName);
end;

{ TKHeaderField }

function TKHeaderField.GetFieldName: string;
begin
  Result := Name;
end;

{ TKKeyField }

function TKKeyField.GetFieldName: string;
begin
  Result := Name;
end;

function TKKeyField.GetKey: TKKey;
begin
  Result := Parent as TKKey;
end;

end.
