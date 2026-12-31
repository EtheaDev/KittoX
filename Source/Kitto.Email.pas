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
///  Sending e-mail through the SMTP servers of Config.yaml
///  (<c>Email/SMTP/&lt;Name&gt;</c>). Shared by the SendEmail tool
///  (Kitto.Tool.Indy) and the queue of outbound messages
///  (Kitto.OutboundMessages), so that both connect the same way: TLS 1.2,
///  TLSMode, certificate check, timeouts.
/// </summary>
unit Kitto.Email;

{$I Kitto.Defines.inc}

interface

uses
  System.SysUtils,
  IdSMTP,
  IdMessage,
  IdSSLOpenSSL,
  EF.Tree,
  Kitto.Types;

type
  EKXEmailError = class(EKError);

  /// <summary>Turns a configured value into the one to use (for instance
  /// expanding the field values of a record). Nil uses the value as it is.</summary>
  TKXEmailExpandFunc = reference to function(const AValue: string): string;

  /// <summary>The SMTP client side of e-mail.</summary>
  TKXSMTP = class
  public
    /// <summary>The node Email/SMTP/AServerName of Config.yaml, or nil.</summary>
    class function FindServerNode(const AServerName: string): TEFNode;

    /// <summary>The node Email/SMTP/AServerName of Config.yaml. Raises
    /// EKXEmailError if the server is not declared or has no HostName.</summary>
    class function GetServerNode(const AServerName: string): TEFNode;

    /// <summary>
    ///  Creates an SMTP client set up from AServerNode (HostName, Port,
    ///  UserName, Password, UseTLS, TLSMode, VerifyCertificate), not connected.
    ///  ASSLHandler receives the TLS handler the client uses, nil without TLS:
    ///  the caller frees it after the client. AExpand, when given, is applied
    ///  to the expanded host name, user name and password.
    /// </summary>
    class function CreateClient(const AServerNode: TEFTree;
      out ASSLHandler: TIdSSLIOHandlerSocketOpenSSL;
      const AExpand: TKXEmailExpandFunc = nil): TIdSMTP;

    /// <summary>Connects to the server AServerNode, sends AMessage and
    /// disconnects.</summary>
    class procedure Send(const AMessage: TIdMessage; const AServerNode: TEFTree); overload;

    /// <summary>Sends AMessage through the server Email/SMTP/AServerName.</summary>
    class procedure Send(const AMessage: TIdMessage; const AServerName: string); overload;

    /// <summary>
    ///  Writes AMessage to AFileName as a .eml file, without the line with a
    ///  single dot that Indy adds at the end for the SMTP protocol.
    /// </summary>
    class procedure SaveToEml(const AMessage: TIdMessage; const AFileName: string);
  end;

implementation

uses
  System.Classes,
  System.IOUtils,
  IdExplicitTLSClientServerBase,
  {$IFDEF MSWINDOWS}
  IdSSLOpenSSLHeaders,
  {$ENDIF}
  EF.Localization,
  Kitto.Config,
  Kitto.Config.Email;

const
  SMTP_CONNECT_TIMEOUT_MS = 20000;
  SMTP_READ_TIMEOUT_MS = 30000;

{ TKXSMTP }

class function TKXSMTP.FindServerNode(const AServerName: string): TEFNode;
var
  LName: string;
begin
  LName := AServerName;
  if LName = '' then
    LName := 'Default';
  Result := TKConfig.Instance.Config.FindNode('Email/SMTP/' + LName);
end;

class function TKXSMTP.GetServerNode(const AServerName: string): TEFNode;
begin
  Result := FindServerNode(AServerName);
  if not Assigned(Result) or (Result.GetExpandedString('HostName') = '') then
    raise EKXEmailError.CreateFmt(_('SMTP server not configured (Email/SMTP/%s in Config.yaml).'),
      [AServerName]);
end;

class function TKXSMTP.CreateClient(const AServerNode: TEFTree;
  out ASSLHandler: TIdSSLIOHandlerSocketOpenSSL; const AExpand: TKXEmailExpandFunc): TIdSMTP;

  function Value(const APath: string): string;
  begin
    Result := AServerNode.GetExpandedString(APath);
    if Assigned(AExpand) then
      Result := AExpand(Result);
  end;

var
  LTLSMode, LServerName: string;
begin
  Assert(Assigned(AServerNode), 'TKXSMTP.CreateClient: AServerNode is nil');
  ASSLHandler := nil;
  if AServerNode is TEFNode then
    LServerName := TEFNode(AServerNode).Name
  else
    LServerName := '';
  Result := TIdSMTP.Create(nil);
  try
    Result.Host := Value('HostName');
    Result.Username := Value('UserName');
    Result.Password := Value('Password');
    Result.Port := AServerNode.GetInteger('Port', 25);
    if Result.Username <> '' then
      Result.AuthType := satDefault
    else
      Result.AuthType := satNone;
    Result.ConnectTimeout := SMTP_CONNECT_TIMEOUT_MS;
    Result.ReadTimeout := SMTP_READ_TIMEOUT_MS;
    if AServerNode.GetBoolean('UseTLS', True) then
    begin
      ASSLHandler := TIdSSLIOHandlerSocketOpenSSL.Create;
      // TLS 1.2 only: 1.0 and 1.1 are deprecated and refused by most providers,
      // and leaving the version list to the Indy default silently allowed them.
      ASSLHandler.SSLOptions.SSLVersions := [sslvTLSv1_2];
      ASSLHandler.SSLOptions.Mode := sslmClient;
      // Check the server certificate. Without this, encryption stops anyone
      // reading the traffic but not anyone impersonating the server, so the
      // credentials can still be handed to the wrong party. VerifyCertificate:
      // False is there for an internal server with a self-signed certificate -
      // an explicit choice, not a silent default.
      if AServerNode.GetBoolean('VerifyCertificate', True) then
        ASSLHandler.SSLOptions.VerifyMode := [sslvrfPeer]
      else
        ASSLHandler.SSLOptions.VerifyMode := [];
      ASSLHandler.SSLOptions.VerifyDepth := 9;
      ASSLHandler.Host := Result.Host;
      ASSLHandler.Port := Result.Port;
      Result.IOHandler := ASSLHandler;
      // How TLS is established. Explicit (STARTTLS) is the common case on 587;
      // Implicit is TLS from the first byte, on 465. A value outside the three
      // is refused: it used to fall back to Explicit without a word. "Require",
      // the spelling of the configurations written when the tool was fixed on
      // Required, means Required again.
      LTLSMode := AServerNode.GetString('TLSMode', KX_TLS_EXPLICIT);
      if not IsValidTLSMode(LTLSMode) then
        raise EKXEmailError.CreateFmt(_('SMTP server %s: unknown TLSMode "%s" (Explicit, Implicit or Required).'),
          [LServerName, LTLSMode]);
      if SameText(LTLSMode, KX_TLS_IMPLICIT) then
        Result.UseTLS := utUseImplicitTLS
      else if IsRequiredTLSMode(LTLSMode) then
        Result.UseTLS := utUseRequireTLS
      else
        Result.UseTLS := utUseExplicitTLS;
    end
    else
      Result.UseTLS := utNoTLSSupport;
  except
    FreeAndNil(Result);
    FreeAndNil(ASSLHandler);
    raise;
  end;
end;

class procedure TKXSMTP.Send(const AMessage: TIdMessage; const AServerNode: TEFTree);
var
  LSMTP: TIdSMTP;
  LSSL: TIdSSLIOHandlerSocketOpenSSL;
begin
  LSMTP := CreateClient(AServerNode, LSSL);
  try
    LSMTP.Connect;
    try
      LSMTP.Send(AMessage);
    finally
      LSMTP.Disconnect;
    end;
  finally
    FreeAndNil(LSMTP);
    FreeAndNil(LSSL);
  end;
end;

class procedure TKXSMTP.Send(const AMessage: TIdMessage; const AServerName: string);
begin
  Send(AMessage, GetServerNode(AServerName));
end;

class procedure TKXSMTP.SaveToEml(const AMessage: TIdMessage; const AFileName: string);
const
  SMTP_END: array [0..4] of Byte = (13, 10, Ord('.'), 13, 10);
var
  LStream: TBytesStream;
  LBytes: TBytes;
  LLength, I: Integer;
  LEndsWithDot: Boolean;
begin
  LStream := TBytesStream.Create;
  try
    AMessage.SaveToStream(LStream);
    LBytes := Copy(LStream.Bytes, 0, LStream.Size);
  finally
    LStream.Free;
  end;
  LLength := Length(LBytes);
  LEndsWithDot := LLength >= Length(SMTP_END);
  if LEndsWithDot then
    for I := 0 to High(SMTP_END) do
      if LBytes[LLength - Length(SMTP_END) + I] <> SMTP_END[I] then
      begin
        LEndsWithDot := False;
        Break;
      end;
  // Keep the line end before the dot, drop the dot and its line end.
  if LEndsWithDot then
    SetLength(LBytes, LLength - 3);
  TFile.WriteAllBytes(AFileName, LBytes);
end;

{$IFDEF MSWINDOWS}
function IsModuleOfThisPlatform(const AFileName: string): Boolean;
const
  MACHINE = {$IFDEF WIN64}$8664{$ELSE}$014C{$ENDIF};
var
  LStream: TFileStream;
  LOffset: Integer;
  LMachine: Word;
begin
  Result := False;
  if not FileExists(AFileName) then
    Exit;
  LStream := TFileStream.Create(AFileName, fmOpenRead or fmShareDenyNone);
  try
    // PE header: its offset is at $3C, the machine follows the signature.
    LStream.Position := $3C;
    if LStream.Read(LOffset, SizeOf(LOffset)) <> SizeOf(LOffset) then
      Exit;
    LStream.Position := LOffset + 4;
    Result := (LStream.Read(LMachine, SizeOf(LMachine)) = SizeOf(LMachine)) and
      (LMachine = MACHINE);
  finally
    LStream.Free;
  end;
end;

procedure SetOpenSSLLibPath;
var
  LPath: string;
begin
  // OpenSSL (libeay32.dll, ssleay32.dll) in the System Home: one copy for every
  // application. Under Apache or IIS all the modules share a process, and two
  // copies of OpenSSL in one process do not work together; a bare name would
  // also be searched from the folder of the host process. Used only when it is
  // of the platform of the module: otherwise Indy keeps searching as before.
  LPath := ExcludeTrailingPathDelimiter(TKConfig.SystemHomePath);
  if IsModuleOfThisPlatform(LPath + PathDelim + 'libeay32.dll') then
    IdOpenSSLSetLibPath(LPath);
end;
{$ENDIF}

initialization
  {$IFDEF MSWINDOWS}
  SetOpenSSLLibPath;
  {$ENDIF}

end.
