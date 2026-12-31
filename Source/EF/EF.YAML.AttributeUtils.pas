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
///  RTTI-based discovery utilities for YAML-mapped properties.
///  Used by KIDE to enumerate a class's YAML metadata at runtime,
///  replacing the external MetadataTemplates YAML files.
/// </summary>
unit EF.YAML.AttributeUtils;

interface

uses
  System.SysUtils,
  System.Rtti,
  System.TypInfo,
  System.Generics.Collections,
  EF.YAML.Attributes;

type
  /// <summary>
  ///  Identifies the kind of YAML mapping on a property.
  /// </summary>
  TYamlAttributeKind = (
    yakScalar,     // YamlNodeAttribute — optional scalar value
    yakRequired,   // YamlRequiredNodeAttribute — required scalar value
    yakContainer,  // YamlContainerAttribute — N homogeneous children
    yakSubNode,    // YamlSubNodeAttribute — single config block
    yakViewRef     // YamlViewNodeAttribute — a view: name reference or inline definition
  );

  /// <summary>
  ///  Describes a single enum value mapping (YAML string to ordinal).
  /// </summary>
  TYamlEnumValueInfo = record
    /// <summary>Ordinal value in the Delphi enum.</summary>
    OrdinalValue: Integer;
    /// <summary>Delphi enum name (e.g. 'laTop').</summary>
    EnumName: string;
    /// <summary>YAML string representation (e.g. 'Top').</summary>
    YamlValue: string;
    /// <summary>English description for KIDE combo box items.</summary>
    Description: string;
  end;

  /// <summary>
  ///  Describes a single YAML-mapped property discovered via RTTI.
  /// </summary>
  TYamlPropertyInfo = record
    /// <summary>Delphi property name (e.g. 'IsVisible').</summary>
    PropertyName: string;
    /// <summary>YAML node path (e.g. 'IsVisible', 'PreviewWindow/Width').</summary>
    NodePath: string;
    /// <summary>Kind of YAML attribute (Scalar, Required, Container, SubNode).</summary>
    AttributeKind: TYamlAttributeKind;
    /// <summary>Default value for scalar nodes (empty string if none).</summary>
    DefaultValue: string;
    /// <summary>True if the attribute constructor provided an explicit default.</summary>
    HasDefaultValue: Boolean;
    /// <summary>English description for KIDE tooltips.</summary>
    Description: string;
    /// <summary>True if the property supports alternate language (DisplayLabel2).</summary>
    IsLocalizable: Boolean;
    /// <summary>RTTI type of the Delphi property (for enum detection, etc.).</summary>
    PropertyType: TRttiType;
    /// <summary>
    ///  For Container: the class of each child element.
    ///  For SubNode: the class of the sub-object.
    ///  Nil for scalar properties.
    /// </summary>
    ChildOrSubNodeClass: TClass;
    /// <summary>
    ///  Allowed/suggested values declared with [YamlEnumValue] DIRECTLY on this
    ///  property (a string node with a fixed value set, without a Delphi enum
    ///  type). Empty when none are declared. Independent of the enum-TYPE path
    ///  (a property typed as an enum carries its values on the type, read via
    ///  GetYamlEnumValues). On a SubNode or Container property they are the
    ///  values of the node itself, which also has children (Auth: DB with the
    ///  settings below it).
    /// </summary>
    EnumValues: TArray<TYamlEnumValueInfo>;
    /// <summary>
    ///  True when the property carries [YamlEnumOpen]: the EnumValues are only
    ///  suggestions (free values allowed, validator warns, combo box editable).
    ///  When False the property-level set is closed (only listed values valid).
    /// </summary>
    EnumIsOpen: Boolean;
  end;

  /// <summary>
  ///  Maps a config node path (from a class-level YamlConfigNode attribute) to
  ///  the class that reads/describes it. Built by scanning the linked types.
  /// </summary>
  TYamlConfigNodeInfo = record
    /// <summary>Full slash-separated node path (e.g. 'HelpChat/Claude').</summary>
    NodePath: string;
    /// <summary>Class carrying the YamlConfigNode attribute for that path.</summary>
    NodeClass: TClass;
  end;

  /// <summary>
  ///  Describes a child type that can be added to a container class.
  /// </summary>
  TYamlChildTypeInfo = record
    /// <summary>Node name (e.g. 'StringField', 'ForceUpperCase').</summary>
    Name: string;
    /// <summary>Descriptor class for the child, or nil for scalar/marker children.
    /// When assigned, KIDE resolves the added child node to this class and edits
    /// its per-type properties (see GetSubNodeClassFromParent).</summary>
    ChildClass: TClass;
    /// <summary>Default value (e.g. 'String(10)', 'Integer').</summary>
    DefaultValue: string;
    /// <summary>English description for KIDE tooltip.</summary>
    Description: string;
  end;

  /// <summary>
  ///  Static utility class for discovering YAML attributes via RTTI.
  /// </summary>
  TYamlAttributeReader = class
  private
    class var FContext: TRttiContext;
    class function GetAttributeKind(AAttr: TCustomAttribute): TYamlAttributeKind; static;
  public
    /// <summary>
    ///  Enumerates all properties of AClass that carry a YAML attribute,
    ///  returning a sorted array of TYamlPropertyInfo records.
    ///  Properties are sorted: Required first, then by NodePath alphabetically.
    /// </summary>
    class function GetYamlProperties(AClass: TClass): TArray<TYamlPropertyInfo>; static;

    /// <summary>
    ///  Returns the YAML attribute on a specific property, or nil if none.
    ///  The returned object is owned by the RTTI system — do not free it.
    /// </summary>
    class function GetYamlAttribute(AProp: TRttiProperty): TCustomAttribute; static;

    /// <summary>
    ///  Quick check: returns True if the property carries any YAML attribute.
    /// </summary>
    class function IsYamlMapped(AProp: TRttiProperty): Boolean; static;

    /// <summary>
    ///  Reads YamlEnumValue attributes from an enumerated type.
    ///  Returns one entry per enum ordinal, in ordinal order.
    ///  If ATypeInfo is not an enum or has no YamlEnumValue attributes,
    ///  returns an empty array.
    /// </summary>
    class function GetYamlEnumValues(ATypeInfo: PTypeInfo): TArray<TYamlEnumValueInfo>; static;

    /// <summary>
    ///  Reads [YamlEnumValue] attributes declared DIRECTLY on a property (the
    ///  string-node-with-fixed-values form, no Delphi enum type). Each attribute
    ///  contributes one allowed/suggested value, in declaration order — there is
    ///  no positional-to-ordinal constraint here. Returns an empty array when the
    ///  property carries none.
    /// </summary>
    class function GetYamlEnumValuesFromProperty(
      AProp: TRttiProperty): TArray<TYamlEnumValueInfo>; static;

    /// <summary>
    ///  True if the property carries [YamlEnumOpen] (its property-level
    ///  [YamlEnumValue] set is an open list: suggestions, free values allowed).
    /// </summary>
    class function IsYamlEnumOpen(AProp: TRttiProperty): Boolean; static;

    /// <summary>
    ///  Returns the enum type info bound to a property via [YamlEnumType], or nil
    ///  if the property carries none. GetYamlEnumValues on the result yields the
    ///  allowed values (reusing the enum type's [YamlEnumValue] attributes).
    /// </summary>
    class function GetYamlEnumTypeFromProperty(AProp: TRttiProperty): PTypeInfo; static;

    /// <summary>
    ///  Converts a YAML string value to the corresponding enum ordinal,
    ///  using YamlEnumValue attributes on the enum type.
    ///  Raises an exception if the value is not found.
    /// </summary>
    class function YamlValueToOrdinal(ATypeInfo: PTypeInfo;
      const AYamlValue: string): Integer; static;

    /// <summary>
    ///  Converts an enum ordinal to its YAML string representation,
    ///  using YamlEnumValue attributes on the enum type.
    ///  Raises an exception if the ordinal has no YamlEnumValue attribute.
    /// </summary>
    class function OrdinalToYamlValue(ATypeInfo: PTypeInfo;
      AOrdinal: Integer): string; static;

    /// <summary>
    ///  Reads YamlChildType attributes from a container class.
    ///  Returns one entry per child type, in declaration order.
    ///  If AClass has no YamlChildType attributes, returns an empty array.
    /// </summary>
    class function GetYamlChildTypes(AClass: TClass): TArray<TYamlChildTypeInfo>; static;

    /// <summary>
    ///  Returns the node path declared by a class-level YamlConfigNode attribute,
    ///  or '' if the class has none.
    /// </summary>
    class function GetConfigNodePath(AClass: TClass): string; static;

    /// <summary>
    ///  Scans all linked RTTI types for classes carrying a YamlConfigNode
    ///  attribute and returns their NodePath -> class mapping. Used by KIDE to
    ///  discover config classes that live in their own feature/domain unit
    ///  (no parent YamlSubNode type-reference). Enumerates all types, so callers
    ///  should cache the result (call once).
    /// </summary>
    class function GetConfigNodeClasses: TArray<TYamlConfigNodeInfo>; static;
  end;

implementation

uses
  System.Generics.Defaults,
  EF.Localization,
  EF.Types;

{ TYamlAttributeReader }

class function TYamlAttributeReader.GetAttributeKind(
  AAttr: TCustomAttribute): TYamlAttributeKind;
begin
  if AAttr is YamlRequiredNodeAttribute then
    Result := yakRequired
  else if AAttr is YamlViewNodeAttribute then
    Result := yakViewRef
  else if AAttr is YamlContainerAttribute then
    Result := yakContainer
  else if AAttr is YamlSubNodeAttribute then
    Result := yakSubNode
  else
    Result := yakScalar;
end;

class function TYamlAttributeReader.GetYamlAttribute(
  AProp: TRttiProperty): TCustomAttribute;
var
  LAttr: TCustomAttribute;
begin
  Result := nil;
  for LAttr in AProp.GetAttributes do
  begin
    if (LAttr is YamlNodeAttribute) or (LAttr is YamlContainerAttribute)
      or (LAttr is YamlSubNodeAttribute) then
      Exit(LAttr);
  end;
end;

class function TYamlAttributeReader.IsYamlMapped(
  AProp: TRttiProperty): Boolean;
begin
  Result := GetYamlAttribute(AProp) <> nil;
end;

class function TYamlAttributeReader.GetYamlProperties(
  AClass: TClass): TArray<TYamlPropertyInfo>;
var
  LType: TRttiType;
  LProp: TRttiProperty;
  LAttr: TCustomAttribute;
  LList: TList<TYamlPropertyInfo>;
  LInfo: TYamlPropertyInfo;
begin
  LType := FContext.GetType(AClass);
  if not Assigned(LType) then
    Exit(nil);

  LList := TList<TYamlPropertyInfo>.Create;
  try
    for LProp in LType.GetProperties do
    begin
      LAttr := GetYamlAttribute(LProp);
      if not Assigned(LAttr) then
        Continue;

      LInfo := Default(TYamlPropertyInfo);
      LInfo.PropertyName := LProp.Name;
      LInfo.PropertyType := LProp.PropertyType;
      LInfo.AttributeKind := GetAttributeKind(LAttr);

      if LAttr is YamlNodeAttribute then
      begin
        // Scalar or Required
        LInfo.NodePath := YamlNodeAttribute(LAttr).NodePath;
        LInfo.DefaultValue := YamlNodeAttribute(LAttr).DefaultValue;
        LInfo.HasDefaultValue := YamlNodeAttribute(LAttr).HasDefaultValue;
        LInfo.Description := YamlNodeAttribute(LAttr).Description;
        LInfo.IsLocalizable := YamlNodeAttribute(LAttr).IsLocalizable;
        LInfo.ChildOrSubNodeClass := nil;
        // A string node may declare its allowed/suggested values inline via
        // property-level [YamlEnumValue], or borrow them from an existing enum
        // type via [YamlEnumType]. Inline values win if both are present.
        LInfo.EnumValues := GetYamlEnumValuesFromProperty(LProp);
        if Length(LInfo.EnumValues) = 0 then
          LInfo.EnumValues := GetYamlEnumValues(GetYamlEnumTypeFromProperty(LProp));
        LInfo.EnumIsOpen := IsYamlEnumOpen(LProp);
      end
      else if LAttr is YamlContainerAttribute then
      begin
        LInfo.NodePath := YamlContainerAttribute(LAttr).NodePath;
        LInfo.Description := YamlContainerAttribute(LAttr).Description;
        LInfo.ChildOrSubNodeClass := YamlContainerAttribute(LAttr).ChildClass;
        // The value of the node itself, beside its children.
        LInfo.EnumValues := GetYamlEnumValuesFromProperty(LProp);
        LInfo.EnumIsOpen := IsYamlEnumOpen(LProp);
      end
      else if LAttr is YamlSubNodeAttribute then
      begin
        LInfo.NodePath := YamlSubNodeAttribute(LAttr).NodePath;
        LInfo.Description := YamlSubNodeAttribute(LAttr).Description;
        LInfo.ChildOrSubNodeClass := YamlSubNodeAttribute(LAttr).SubNodeClass;
        // The value of the node itself, beside its children.
        LInfo.EnumValues := GetYamlEnumValuesFromProperty(LProp);
        LInfo.EnumIsOpen := IsYamlEnumOpen(LProp);
      end;

      LList.Add(LInfo);
    end;

    // Sort: Required first, then alphabetically by NodePath
    LList.Sort(TComparer<TYamlPropertyInfo>.Construct(
      function(const L, R: TYamlPropertyInfo): Integer
      begin
        // Required nodes first
        if (L.AttributeKind = yakRequired) and (R.AttributeKind <> yakRequired) then
          Exit(-1);
        if (L.AttributeKind <> yakRequired) and (R.AttributeKind = yakRequired) then
          Exit(1);
        // Then by NodePath
        Result := CompareText(L.NodePath, R.NodePath);
      end
    ));

    Result := LList.ToArray;
  finally
    LList.Free;
  end;
end;

class function TYamlAttributeReader.GetYamlEnumValues(
  ATypeInfo: PTypeInfo): TArray<TYamlEnumValueInfo>;
var
  LType: TRttiType;
  LAttr: TCustomAttribute;
  LList: TList<TYamlEnumValueInfo>;
  LInfo: TYamlEnumValueInfo;
  LOrdinal: Integer;
  LEnumValueCount: Integer;
begin
  if (ATypeInfo = nil) or (ATypeInfo.Kind <> tkEnumeration) then
    Exit(nil);

  LType := FContext.GetType(ATypeInfo);
  if not Assigned(LType) then
    Exit(nil);

  LEnumValueCount := (LType as TRttiEnumerationType).MaxValue
    - (LType as TRttiEnumerationType).MinValue + 1;

  LList := TList<TYamlEnumValueInfo>.Create;
  try
    // The mapping is POSITIONAL: the Nth YamlEnumValue attribute describes the
    // Nth value of the enumeration, because the attribute carries only the YAML
    // string and not the value it belongs to. Declaration order is therefore
    // part of the contract, and adding a value to the enumeration without
    // adding its attribute in the matching place shifts every mapping after it.
    // The count check below catches that; it cannot catch attributes that are
    // merely out of order. Naming the value in the attribute would, and is the
    // proper fix -- it changes the attribute's signature and every declaration
    // that uses it, so it is recorded as its own piece of work.
    LOrdinal := 0;
    for LAttr in LType.GetAttributes do
    begin
      if LAttr is YamlEnumValueAttribute then
      begin
        LInfo := Default(TYamlEnumValueInfo);
        LInfo.OrdinalValue := LOrdinal;
        LInfo.EnumName := GetEnumName(ATypeInfo, LOrdinal);
        LInfo.YamlValue := YamlEnumValueAttribute(LAttr).YamlValue;
        LInfo.Description := YamlEnumValueAttribute(LAttr).Description;
        LList.Add(LInfo);
        Inc(LOrdinal);
      end;
    end;

    if (LList.Count > 0) and (LList.Count <> LEnumValueCount) then
      raise EEFError.CreateFmt(_('%s declares %d YamlEnumValue attributes for ' +
        '%d enumerated values. The attributes are matched to the values by ' +
        'position, so there has to be exactly one for each, in order.'),
        [LType.Name, LList.Count, LEnumValueCount]);

    Result := LList.ToArray;
  finally
    LList.Free;
  end;
end;

class function TYamlAttributeReader.GetYamlEnumValuesFromProperty(
  AProp: TRttiProperty): TArray<TYamlEnumValueInfo>;
var
  LAttr: TCustomAttribute;
  LList: TList<TYamlEnumValueInfo>;
  LInfo: TYamlEnumValueInfo;
  LIndex: Integer;
begin
  if not Assigned(AProp) then
    Exit(nil);

  LList := TList<TYamlEnumValueInfo>.Create;
  try
    // Unlike the enum-TYPE form, here each attribute simply declares one allowed
    // value: there is no Delphi ordinal to match, so OrdinalValue is just the
    // declaration index and EnumName is empty.
    LIndex := 0;
    for LAttr in AProp.GetAttributes do
      if LAttr is YamlEnumValueAttribute then
      begin
        LInfo := Default(TYamlEnumValueInfo);
        LInfo.OrdinalValue := LIndex;
        LInfo.EnumName := '';
        LInfo.YamlValue := YamlEnumValueAttribute(LAttr).YamlValue;
        LInfo.Description := YamlEnumValueAttribute(LAttr).Description;
        LList.Add(LInfo);
        Inc(LIndex);
      end;
    Result := LList.ToArray;
  finally
    LList.Free;
  end;
end;

class function TYamlAttributeReader.IsYamlEnumOpen(AProp: TRttiProperty): Boolean;
var
  LAttr: TCustomAttribute;
begin
  Result := False;
  if not Assigned(AProp) then
    Exit;
  for LAttr in AProp.GetAttributes do
    if LAttr is YamlEnumOpenAttribute then
      Exit(True);
end;

class function TYamlAttributeReader.GetYamlEnumTypeFromProperty(
  AProp: TRttiProperty): PTypeInfo;
var
  LAttr: TCustomAttribute;
begin
  Result := nil;
  if not Assigned(AProp) then
    Exit;
  for LAttr in AProp.GetAttributes do
    if LAttr is YamlEnumTypeAttribute then
      Exit(YamlEnumTypeAttribute(LAttr).EnumTypeInfo);
end;

class function TYamlAttributeReader.YamlValueToOrdinal(ATypeInfo: PTypeInfo;
  const AYamlValue: string): Integer;
var
  LValues: TArray<TYamlEnumValueInfo>;
  I: Integer;
begin
  LValues := GetYamlEnumValues(ATypeInfo);
  for I := 0 to High(LValues) do
    if SameText(LValues[I].YamlValue, AYamlValue) then
      Exit(LValues[I].OrdinalValue);
  raise Exception.CreateFmt('Unknown YAML enum value "%s" for type %s',
    [AYamlValue, ATypeInfo.Name]);
end;

class function TYamlAttributeReader.OrdinalToYamlValue(ATypeInfo: PTypeInfo;
  AOrdinal: Integer): string;
var
  LValues: TArray<TYamlEnumValueInfo>;
  I: Integer;
begin
  LValues := GetYamlEnumValues(ATypeInfo);
  for I := 0 to High(LValues) do
    if LValues[I].OrdinalValue = AOrdinal then
      Exit(LValues[I].YamlValue);
  raise Exception.CreateFmt('No YAML mapping for ordinal %d of type %s',
    [AOrdinal, ATypeInfo.Name]);
end;

class function TYamlAttributeReader.GetYamlChildTypes(
  AClass: TClass): TArray<TYamlChildTypeInfo>;
var
  LType: TRttiType;
  LAttr: TCustomAttribute;
  LList: TList<TYamlChildTypeInfo>;
  LInfo: TYamlChildTypeInfo;
begin
  LType := FContext.GetType(AClass);
  if not Assigned(LType) then
    Exit(nil);

  LList := TList<TYamlChildTypeInfo>.Create;
  try
    for LAttr in LType.GetAttributes do
    begin
      if LAttr is YamlChildTypeAttribute then
      begin
        LInfo := Default(TYamlChildTypeInfo);
        LInfo.Name := YamlChildTypeAttribute(LAttr).Name;
        LInfo.ChildClass := YamlChildTypeAttribute(LAttr).ChildClass;
        LInfo.DefaultValue := YamlChildTypeAttribute(LAttr).DefaultValue;
        LInfo.Description := YamlChildTypeAttribute(LAttr).Description;
        LList.Add(LInfo);
      end;
    end;
    Result := LList.ToArray;
  finally
    LList.Free;
  end;
end;

class function TYamlAttributeReader.GetConfigNodePath(AClass: TClass): string;
var
  LType: TRttiType;
  LAttr: TCustomAttribute;
begin
  Result := '';
  LType := FContext.GetType(AClass);
  if not Assigned(LType) then
    Exit;
  for LAttr in LType.GetAttributes do
    if LAttr is YamlConfigNodeAttribute then
      Exit(YamlConfigNodeAttribute(LAttr).NodePath);
end;

class function TYamlAttributeReader.GetConfigNodeClasses: TArray<TYamlConfigNodeInfo>;
var
  LType: TRttiType;
  LAttr: TCustomAttribute;
  LList: TList<TYamlConfigNodeInfo>;
  LInfo: TYamlConfigNodeInfo;
begin
  LList := TList<TYamlConfigNodeInfo>.Create;
  try
    for LType in FContext.GetTypes do
    begin
      if not (LType is TRttiInstanceType) then
        Continue;
      for LAttr in LType.GetAttributes do
        if LAttr is YamlConfigNodeAttribute then
        begin
          LInfo := Default(TYamlConfigNodeInfo);
          LInfo.NodePath := YamlConfigNodeAttribute(LAttr).NodePath;
          LInfo.NodeClass := TRttiInstanceType(LType).MetaclassType;
          LList.Add(LInfo);
          Break;
        end;
    end;
    Result := LList.ToArray;
  finally
    LList.Free;
  end;
end;

end.
