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
///  The Secrets node of Config.yaml: the extra node names that hold a secret
///  and the key of the data encrypted in the database. Where the secrets are
///  kept says SecretKeysStorage, at the root of Config.yaml
///  (TKConfig.ApplySecrets, EF.Secrets, EF.Crypto).
/// </summary>
/// <example>
///  SecretKeysStorage: %HOME_PATH%Secrets.dat
///  Secrets:
///    PlainSecretNodes: MyApiKey
///    DataKey: %MYAPP_DATA_KEY%
/// </example>
unit Kitto.Config.Secrets;

{$I Kitto.Defines.inc}

interface

uses
  EF.Tree,
  EF.YAML.Attributes,
  Kitto.Config.Reader;

type
  TKSecretsConfig = class(TKConfigReader)
  private
    FPlainSecretNodes: string;
    function GetDataKey: string;
  protected
    procedure ReadConfig; override;
  public
    [YamlNode('PlainSecretNodes', 'More node names that hold a secret, separated by commas, besides Password, ApiKey, Secret, SecretKey, Key, Token, SigningKey and DataKey: SecretKeysStorage stores them too')]
    property PlainSecretNodes: string read FPlainSecretNodes;

    [YamlNode('DataKey', 'Key of the data encrypted in the database (32 bytes in base64): write it as a macro, %MYAPP_DATA_KEY%. When set, the secrets of the two-factor authentication are stored encrypted. Keep a copy apart from the backups: without it the data do not decrypt')]
    property DataKey: string read GetDataKey;

    /// <summary>True if DataKey is set.</summary>
    function HasDataKey: Boolean;
    /// <summary>AText encrypted with DataKey (EF.Crypto.EncryptData). Raises
    /// if DataKey is missing or not valid.</summary>
    function EncryptData(const AText: string): string;
    /// <summary>The inverse of EncryptData. Raises if the value was altered
    /// or encrypted with another key.</summary>
    function DecryptData(const AData: string): string;
  end;

implementation

uses
  EF.Crypto;

{ TKSecretsConfig }

procedure TKSecretsConfig.ReadConfig;
begin
  FPlainSecretNodes := GetString('PlainSecretNodes');
end;

function TKSecretsConfig.GetDataKey: string;
begin
  // Expanded at each use, not cached: the macro names an environment variable
  // that the secrets file may set after this reader was created.
  Result := GetExpandedString('DataKey');
end;

function TKSecretsConfig.HasDataKey: Boolean;
begin
  Result := DataKey <> '';
end;

function TKSecretsConfig.EncryptData(const AText: string): string;
begin
  Result := EF.Crypto.EncryptData(AText, DecodeDataKey(DataKey));
end;

function TKSecretsConfig.DecryptData(const AData: string): string;
begin
  Result := EF.Crypto.DecryptData(AData, DecodeDataKey(DataKey));
end;

end.
