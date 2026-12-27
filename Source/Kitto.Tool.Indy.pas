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
///  Email sending tool controller via Indy SMTP for KittoX.
///  Replaces Kitto.Ext.IndyTools.
/// </summary>
unit Kitto.Tool.Indy;

interface

uses
  System.SysUtils,
  IdSMTP,
  IdMessage,
  IdEMailAddress,
  EF.Tree,
  Kitto.Config,
  Kitto.Html.Tools;

type
  /// <summary>Data tool controller that sends an e-mail (via Indy SMTP) for the selected record(s).</summary>
  TSendEmailToolController = class(TKXDataToolController)
  strict protected
    procedure ExecuteTool; override;
  public
    /// <summary>Returns the default toolbar icon name for this tool.</summary>
    class function GetDefaultImageName: string; override;
  end;

implementation

uses
  IdAttachmentFile,
  IdExplicitTLSClientServerBase,
  IdSSLOpenSSL,
  {$IFDEF MSWINDOWS}
  System.Classes,
  IdSSLOpenSSLHeaders,
  {$ENDIF}
  IdText,
  EF.Localization,
  Kitto.Config.Email,
  Kitto.Web.Application,
  Kitto.Html.Controller;

{ TSendEmailToolController }

procedure TSendEmailToolController.ExecuteTool;
var
  LSMTP: TIdSMTP;
  LMessage: TIdMessage;
  LRecipient: TIdEMailAddressItem;
  LAttachments: TEFNode;
  LRelatedAttachments: TEFNode;
  I: Integer;
  LAttachment: TIdAttachmentFile;
  LSender: TIdEMailAddressItem;
  LTLSMode: string;
  LAddressNode: TEFNode;
  LChildNode: TEFNode;
  LServerNode: TEFNode;
  LSingleAddress: string;
  LIdSSLIOHandler: TIdSSLIOHandlerSocketOpenSSL;
  LAddress, LText: string;
  LBody: string;
  LHTMLBody: string;

  procedure AddTextPart(const AContent, AContentType: string; const AParentPart: Integer = -1);
  begin
    with TIdText.Create(LMessage.MessageParts, nil) do
    begin
      Body.Text := AContent;
      ContentType := AContentType;
      ParentPart := AParentPart;
    end;
  end;

  procedure AddFileAttachmentParts(const AAttachmentsNode: TEFNode; const AParentPart: Integer = -1);
  var
    I: Integer;
    LFileName: string;
  begin
    for I := 0 to AAttachmentsNode.ChildCount - 1 do
    begin
      LFileName := ExpandServerRecordValues(AAttachmentsNode.Children[I].AsExpandedString);
      if not FileExists(LFileName) then
        raise Exception.CreateFmt('File not found %s', [LFileName]);
      LAttachment := TIdAttachmentFile.Create(LMessage.MessageParts, LFileName);
      LAttachment.FileName := ExpandServerRecordValues(AAttachmentsNode.Children[I].Name);
      LAttachment.ParentPart := AParentPart;
      LAttachment.ContentID := AAttachmentsNode.Children[I].GetExpandedString('ContentId');
    end;
  end;

begin
  inherited;
  LIdSSLIOHandler := nil;
  LSMTP := TIdSMTP.Create(nil);
  try
    LSMTP.AuthType := satDefault;
    LServerNode := TKConfig.Instance.Config.FindNode('Email/SMTP/' + Config.GetString('SMTP', 'Default'));
    if Assigned(LServerNode) then
      LServerNode.Merge(Config.FindNode('SMTP'))
    else
      LServerNode := Config.GetNode('SMTP');
    LSMTP.Host := ExpandServerRecordValues(LServerNode.GetExpandedString('HostName'));
    LSMTP.Username := ExpandServerRecordValues(LServerNode.GetExpandedString('UserName'));
    LSMTP.Password := ExpandServerRecordValues(LServerNode.GetExpandedString('Password'));
    LSMTP.Port := LServerNode.GetInteger('Port');
    if (LServerNode.GetBoolean('UseTLS', True)) then
    begin
      LIdSSLIOHandler := TIdSSLIOHandlerSocketOpenSSL.Create;
      // TLS 1.2 only: 1.0 and 1.1 are deprecated and refused by most providers,
      // and leaving the version list to the Indy default silently allowed them.
      LIdSSLIOHandler.SSLOptions.SSLVersions := [sslvTLSv1_2];
      LIdSSLIOHandler.SSLOptions.Mode := sslmClient;
      // Check the server certificate. Without this, encryption stops anyone
      // reading the traffic but not anyone impersonating the server, so the
      // credentials can still be handed to the wrong party. VerifyCertificate:
      // False is there for an internal server with a self-signed certificate -
      // an explicit choice, not a silent default.
      if LServerNode.GetBoolean('VerifyCertificate', True) then
        LIdSSLIOHandler.SSLOptions.VerifyMode := [sslvrfPeer]
      else
        LIdSSLIOHandler.SSLOptions.VerifyMode := [];
      LIdSSLIOHandler.SSLOptions.VerifyDepth := 9;
      LIdSSLIOHandler.Host := LSMTP.Host;
      LIdSSLIOHandler.Port := LSMTP.Port;
      LSMTP.IOHandler := LIdSSLIOHandler;
      // How TLS is established. Explicit (STARTTLS) is the common case on 587;
      // Implicit is TLS from the first byte, on 465. It used to be hardcoded to
      // Required, so a server on 465 could not be configured at all. A value
      // outside the three is refused: it used to fall back to Explicit without
      // a word. "Require", the spelling of the configurations written when the
      // tool was fixed on Required, means Required again.
      LTLSMode := LServerNode.GetString('TLSMode', KX_TLS_EXPLICIT);
      if not IsValidTLSMode(LTLSMode) then
        raise Exception.CreateFmt(_('SMTP server %s: unknown TLSMode "%s" (Explicit, Implicit or Required).'),
          [LServerNode.Name, LTLSMode]);
      if SameText(LTLSMode, KX_TLS_IMPLICIT) then
        LSMTP.UseTLS := utUseImplicitTLS
      else if IsRequiredTLSMode(LTLSMode) then
        LSMTP.UseTLS := utUseRequireTLS
      else
        LSMTP.UseTLS := utUseExplicitTLS;
    end
    else
      LSMTP.UseTLS := utNoTLSSupport;

    LMessage := TIdMessage.Create;
    try
      // Try single sender first.
      LAddressNode := Config.GetNode('Message/From');
      LMessage.From.Text := ExpandServerRecordValues(LAddressNode.AsExpandedString);
      if LMessage.From.Text = '' then
      begin
        // Multiple senders.
        for I := 0 to LAddressNode.ChildCount - 1 do
        begin
          LChildNode := LAddressNode[I];
          if SameText(LChildNode.Name, 'Sender') then
          begin
            LText := ExpandServerRecordValues(LChildNode.AsExpandedString);
            if LText <> '' then
            begin
              LSender := LMessage.FromList.Add;
              LSender.Text := LText;
            end
            else
            begin
              LAddress := ExpandServerRecordValues(LChildNode.GetExpandedString('Address'));
              if LAddress <> '' then
              begin
                LSender := LMessage.FromList.Add;
                LSender.Name := ExpandServerRecordValues(LChildNode.GetExpandedString('Name'));
                LSender.Address := LAddress;
              end;
            end;
          end;
        end;
      end;

      // Try single recipient first.
      LAddressNode := Config.GetNode('Message/To');
      LSingleAddress := ExpandServerRecordValues(LAddressNode.AsExpandedString);
      if LSingleAddress <> '' then
      begin
        LRecipient := LMessage.Recipients.Add;
        LRecipient.Text := LSingleAddress;
      end
      else
      begin
        // Multiple recipients.
        for I := 0 to LAddressNode.ChildCount - 1 do
        begin
          LChildNode := LAddressNode[I];
          if SameText(LChildNode.Name, 'Recipient') then
          begin
            LText := ExpandServerRecordValues(LChildNode.AsExpandedString);
            if LText <> '' then
            begin
              LRecipient := LMessage.Recipients.Add;
              LRecipient.Text := LText;
            end
            else
            begin
              LAddress := ExpandServerRecordValues(LChildNode.GetExpandedString('Address'));
              if LAddress <> '' then
              begin
                LRecipient := LMessage.Recipients.Add;
                LRecipient.Name := ExpandServerRecordValues(LChildNode.GetExpandedString('Name'));
                LRecipient.Address := LAddress;
              end;
            end;
          end;
        end;
      end;

      // Optional CCs.
      LAddressNode := Config.FindNode('Message/CC');
      if Assigned(LAddressNode) then
      begin
        LSingleAddress := ExpandServerRecordValues(LAddressNode.AsExpandedString);
        if LSingleAddress <> '' then
        begin
          LRecipient := LMessage.CCList.Add;
          LRecipient.Text := LSingleAddress;
        end
        else
        begin
          // Multiple CC recipients.
          for I := 0 to LAddressNode.ChildCount - 1 do
          begin
            LChildNode := LAddressNode[I];
            if SameText(LChildNode.Name, 'Recipient') then
            begin
              LText := ExpandServerRecordValues(LChildNode.AsExpandedString);
              if LText <> '' then
              begin
                LRecipient := LMessage.CCList.Add;
                LRecipient.Text := LText;
              end
              else
              begin
                LAddress := ExpandServerRecordValues(LChildNode.GetExpandedString('Address'));
                if LAddress <> '' then
                begin
                  LRecipient := LMessage.CCList.Add;
                  LRecipient.Name := ExpandServerRecordValues(LChildNode.GetExpandedString('Name'));
                  LRecipient.Address := LAddress;
                end;
              end;
            end;
          end;
        end;
      end;

      // Optional BCCs.
      LAddressNode := Config.FindNode('Message/BCC');
      if Assigned(LAddressNode) then
      begin
        LSingleAddress := ExpandServerRecordValues(LAddressNode.AsExpandedString);
        if LSingleAddress <> '' then
        begin
          LRecipient := LMessage.BccList.Add;
          LRecipient.Text := LSingleAddress;
        end
        else
        begin
          // Multiple BCC recipients.
          for I := 0 to LAddressNode.ChildCount - 1 do
          begin
            LChildNode := LAddressNode[I];
            if SameText(LChildNode.Name, 'Recipient') then
            begin
              LText := ExpandServerRecordValues(LChildNode.AsExpandedString);
              if LText <> '' then
              begin
                LRecipient := LMessage.BccList.Add;
                LRecipient.Text := LText;
              end
              else
              begin
                LAddress := ExpandServerRecordValues(LChildNode.GetExpandedString('Address'));
                if LAddress <> '' then
                begin
                  LRecipient := LMessage.BccList.Add;
                  LRecipient.Name := ExpandServerRecordValues(LChildNode.GetExpandedString('Name'));
                  LRecipient.Address := LAddress;
                end;
              end;
            end;
          end;
        end;
      end;

      // Subject
      LMessage.Subject := ExpandServerRecordValues(Config.GetExpandedString('Message/Subject'));

      // Body and attachments.
      LBody := ExpandServerRecordValues(Config.GetExpandedString('Message/Body'));
      LHTMLBody := ExpandServerRecordValues(Config.GetExpandedString('Message/HTMLBody'));
      LAttachments := Config.FindNode('Message/Attachments');
      LRelatedAttachments := Config.FindNode('Message/RelatedAttachments');
      if LHTMLBody <> '' then
      begin
        LHTMLBody := StringReplace(LHTMLBody,'','&euro;',[rfReplaceAll]);
        // HTML body present.
        if LBody = '' then
        begin
          // HTML only.
          // no attachments
          if not Assigned(LAttachments) and not Assigned(LRelatedAttachments) then
          begin
            LMessage.ContentType := 'text/html';
            LMessage.Body.Text := LHTMLBody;
          end
          // related attachments only
          else if not Assigned(LAttachments) and Assigned(LRelatedAttachments) then
          begin
            LMessage.ContentType := 'multipart/related; type="text/html"';
            AddTextPart(LHTMLBody, 'text/html');
            AddFileAttachmentParts(LRelatedAttachments);
          end
          // unrelated attachments only
          else if Assigned(LAttachments) and not Assigned(LRelatedAttachments) then
          begin
            LMessage.ContentType := 'multipart/mixed';
            AddTextPart(LHTMLBody, 'text/html');
            AddFileAttachmentParts(LAttachments);
          end
          // both related and unrelated attachments.
          else
          begin
            LMessage.ContentType := 'multipart/mixed';
            AddTextPart('', 'multipart/related');
            AddTextPart(LHTMLBody, 'text/html', 0);
            AddFileAttachmentParts(LRelatedAttachments, 0);
            AddFileAttachmentParts(LAttachments);
          end;
        end
        else
        begin
          // HTML + plaintext
          // no attachments
          if not Assigned(LAttachments) and not Assigned(LRelatedAttachments) then
          begin
            LMessage.ContentType := 'multipart/alternative';
            AddTextPart(LBody, 'text/plain');
            AddTextPart(LHTMLBody, 'text/html');
          end
          // related attachments only
          else if not Assigned(LAttachments) and Assigned(LRelatedAttachments) then
          begin
            LMessage.ContentType := 'multipart/related; type="multipart/alternative"';
            AddTextPart('', 'multipart/alternative');
            AddTextPart(LBody, 'text/plain', 0);
            AddTextPart(LHTMLBody, 'text/html', 0);
            AddFileAttachmentParts(LRelatedAttachments);
          end
          // unrelated attachments only
          else if Assigned(LAttachments) and not Assigned(LRelatedAttachments) then
          begin
            LMessage.ContentType := 'multipart/mixed';
            AddTextPart('', 'multipart/alternative');
            AddTextPart(LBody, 'text/plain', 0);
            AddTextPart(LHTMLBody, 'text/html', 0);
            AddFileAttachmentParts(LAttachments);
          end
          // both related and unrelated attachments.
          else
          begin
            LMessage.ContentType := 'multipart/mixed';
            AddTextPart('', 'multipart/related; type="multipart/alternative"');
            AddTextPart('', 'multipart/alternative', 0);
            AddTextPart(LBody, 'text/plain', 1);
            AddTextPart(LHTMLBody, 'text/html', 1);
            AddFileAttachmentParts(LRelatedAttachments, 0);
            AddFileAttachmentParts(LAttachments);
          end;
        end;
      end
      else
      begin
        if not Assigned(LAttachments) then
        begin
          LMessage.ContentType := 'text/plain';
          LMessage.Body.Text := LBody;
        end
        else
        begin
          LMessage.ContentType := 'multipart/mixed';
          AddTextPart(LBody, 'text/plain');
          AddFileAttachmentParts(LAttachments);
        end;
      end;

      LSMTP.Connect;
      try
        LSMTP.Send(LMessage);
      finally
        LSMTP.Disconnect;
      end;
      TKWebApplication.Current.Toast(_('E-mail message sent successfully.'));
    finally
      FreeAndNil(LMessage);
    end;
  finally
    FreeAndNil(LSMTP);
    LIdSSLIOHandler.Free;
  end;
end;

class function TSendEmailToolController.GetDefaultImageName: string;
begin
  Result := 'email_go';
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
  TKXControllerRegistry.Instance.RegisterClass('SendEmail', TSendEmailToolController);
  {$IFDEF MSWINDOWS}
  SetOpenSSLLibPath;
  {$ENDIF}

finalization
  TKXControllerRegistry.Instance.UnregisterClass('SendEmail');

end.
