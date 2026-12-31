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
///  Typed config reader for one named database connection (an element of the
///  Config.yaml <c>Databases</c> container). Carries the [YamlNode] attributes
///  that KIDE reads via RTTI for the Config editor.
/// </summary>
unit Kitto.Config.Database;

{$I Kitto.Defines.inc}

interface

uses
  EF.YAML.Attributes,
  Kitto.Config.Reader;

type
  /// <summary>
  ///  The numbered SQL migrations of a database (see Kitto.DB.Migrations).
  ///  YAML path: Databases/&lt;Name&gt;/Migrations
  /// </summary>
  /// <example>
  ///  Migrations:
  ///    Folder: %HOME_PATH%DB/Migrations
  ///    AutoApply: True
  /// </example>
  TKDatabaseMigrationsConfig = class(TKConfigReader)
  private
    FFolder: string;
    FTableName: string;
    FAutoApply: Boolean;
  protected
    procedure ReadConfig; override;
  public
    [YamlNode('Folder', 'Migrations', 'Folder of the NNN_name.sql files, applied in the order of their number; relative to the Home')]
    property Folder: string read FFolder;

    [YamlNode('TableName', 'KITTO_SCHEMA_VERSION', 'Table of the register of the migrations applied (created if missing)')]
    property TableName: string read FTableName;

    [YamlNode('AutoApply', 'False', 'Apply the pending migrations when the application starts; if they fail it does not start')]
    property AutoApply: Boolean read FAutoApply;
  end;

  /// <summary>
  ///  A single named database connection: one child of the Databases container.
  ///  YAML path: Databases/&lt;Name&gt;
  ///
  ///  The node's own value is the DB adapter id (FD / ODAC / DBX / ADO). The
  ///  Connection (and optional Config) sub-blocks are adapter-specific and
  ///  therefore free-form: their child keys depend on the driver, so they are
  ///  described here only as opaque nodes.
  /// </summary>
  /// <example>
  ///  Databases:
  ///    Main: FD
  ///      Connection:
  ///        DriverID: FB
  ///        Database: ...
  ///      DelimitedIdent: False
  /// </example>
  TKDatabaseConfig = class(TKConfigReader)
  private
    FDelimitedIdent: Boolean;
    FConnection: string;
    FExtraConfig: string;
    FDisplayLabel: string;
    FMigrations: TKDatabaseMigrationsConfig;
  protected
    procedure ReadConfig; override;
  public
    destructor Destroy; override;

    [YamlNode('DisplayLabel', 'Human-readable label for this connection (shown e.g. in the login database chooser)')]
    property DisplayLabel: string read FDisplayLabel;

    [YamlNode('DelimitedIdent', 'False', 'Quote/delimit SQL identifiers for this connection')]
    property DelimitedIdent: Boolean read FDelimitedIdent;

    [YamlNode('Connection', 'Adapter-specific connection parameters (free-form; the child keys depend on the driver)')]
    property Connection: string read FConnection;

    [YamlNode('Config', 'Optional adapter-specific extra configuration (free-form)')]
    property ExtraConfig: string read FExtraConfig;

    [YamlSubNode('Migrations', TKDatabaseMigrationsConfig, 'Numbered SQL migrations of this database (FireDAC only)')]
    property Migrations: TKDatabaseMigrationsConfig read FMigrations;
  end;

implementation

{ TKDatabaseMigrationsConfig }

procedure TKDatabaseMigrationsConfig.ReadConfig;
begin
  FFolder := GetExpandedString('Folder', 'Migrations');
  FTableName := GetString('TableName', 'KITTO_SCHEMA_VERSION');
  FAutoApply := GetBoolean('AutoApply', False);
end;

{ TKDatabaseConfig }

destructor TKDatabaseConfig.Destroy;
begin
  FMigrations.Free;
  inherited;
end;

procedure TKDatabaseConfig.ReadConfig;
begin
  FDisplayLabel := GetString('DisplayLabel');
  FDelimitedIdent := GetBoolean('DelimitedIdent', False);
  // Connection/Config are subtrees, not scalars; reading them as strings yields
  // '' and merely marks the nodes as known (their free-form children are then
  // left un-flagged by the tree validator).
  FConnection := GetString('Connection');
  FExtraConfig := GetString('Config');
  if FMigrations = nil then
    FMigrations := TKDatabaseMigrationsConfig.Create(SubNode('Migrations'))
  else
    FMigrations.Refresh(SubNode('Migrations'));
end;

end.
