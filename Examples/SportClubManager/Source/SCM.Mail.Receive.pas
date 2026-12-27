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
///  The archive of the received e-mail of SportClubManager: each message read
///  from a mailbox (Config.yaml, Email/IMAP/&lt;Name&gt; with Archive: SCM)
///  goes to CODA_EMAIL_RICEVUTE, its attachments to
///  CODA_EMAIL_RICEVUTE_ALLEGATI, in one transaction. The view
///  ADMIN_ReceivedEmails shows them; the office marks a message Handled once
///  it has dealt with it.
/// </summary>
unit SCM.Mail.Receive;

interface

uses
  Kitto.Email.Receive;

type
  TSCMReceivedEmailArchive = class(TKXReceivedEmailArchive)
  public
    /// <summary>True when a message with the same Message-ID is in the archive
    /// already, from any mailbox: the same message sent to two addresses of
    /// the club is kept once.</summary>
    function Contains(const AEmail: TKXReceivedEmail): Boolean; override;
    procedure Store(const AEmail: TKXReceivedEmail); override;
  end;

const
  SCM_RECEIVED_EMAIL_ARCHIVE = 'SCM';

implementation

uses
  System.SysUtils,
  System.Variants,
  Data.DB,
  EF.DB,
  EF.StrUtils,
  Kitto.Config,
  Kitto.DbUtils,
  SCM.Utils;

// The columns are as long as this: longer values are cut, not refused, so
// that one message with a very long recipient list is not lost.
function Fit(const AValue: string; const AMaxLength: Integer): Variant;
begin
  if AValue = '' then
    Result := Null
  else
    Result := Copy(AValue, 1, AMaxLength);
end;

procedure SetMemo(const AParams: TParams; const AName, AValue: string);
var
  LParam: TParam;
begin
  LParam := AParams.FindParam(AName);
  Assert(Assigned(LParam), 'SetMemo: no parameter ' + AName);
  // nvarchar(max): a wide memo, so that neither the length nor the characters
  // of the message are cut.
  LParam.DataType := ftWideMemo;
  if AValue = '' then
    LParam.Clear
  else
    // Value keeps the declared type: AsMemo would turn it into an ansi memo.
    LParam.Value := AValue;
end;

{ TSCMReceivedEmailArchive }

function TSCMReceivedEmailArchive.Contains(const AEmail: TKXReceivedEmail): Boolean;
var
  LQuery: TEFDBQuery;
begin
  LQuery := TKConfig.Database.CreateDBQuery;
  try
    LQuery.CommandText := 'SELECT COUNT(*) FROM CODA_EMAIL_RICEVUTE WHERE MESSAGE_ID = :MESSAGE_ID';
    UpdateParamValue(LQuery.Params, 'MESSAGE_ID', Copy(AEmail.MessageId, 1, 500));
    LQuery.Open;
    try
      Result := LQuery.DataSet.Fields[0].AsInteger > 0;
    finally
      LQuery.Close;
    end;
  finally
    FreeAndNil(LQuery);
  end;
end;

procedure TSCMReceivedEmailArchive.Store(const AEmail: TKXReceivedEmail);
var
  LDB: TEFDBConnection;
  LCommand: TEFDBCommand;
  LId: string;
  LPlainText: string;
  LAttachment: TKXReceivedAttachment;
  LParam: TParam;
begin
  LDB := TKConfig.Database;
  LId := CreateCompactGuidStr;
  // A message with only HTML gets a plain text too: it is what the free
  // search of the view looks into.
  LPlainText := AEmail.PlainTextBody;
  if (LPlainText = '') and (AEmail.HtmlBody <> '') then
    LPlainText := Trim(StripHTML(AEmail.HtmlBody));

  LDB.StartTransaction;
  try
    LCommand := LDB.CreateDBCommand;
    try
      LCommand.CommandText :=
        'INSERT INTO CODA_EMAIL_RICEVUTE (ID, ACCOUNT, CARTELLA, IMAP_UID, MESSAGE_ID, IN_REPLY_TO, ' +
        'EMAIL_FROM, EMAIL_FROM_NOME, EMAIL_TO, EMAIL_CC, EMAIL_REPLY_TO, EMAIL_SUBJECT, ' +
        'EMAIL_BODY, EMAIL_BODYHTML, NUM_ALLEGATI, DATA_ORA_INVIO, DATA_ORA_RICEZIONE, GESTITA) ' +
        'VALUES (:ID, :ACCOUNT, :CARTELLA, :IMAP_UID, :MESSAGE_ID, :IN_REPLY_TO, ' +
        ':EMAIL_FROM, :EMAIL_FROM_NOME, :EMAIL_TO, :EMAIL_CC, :EMAIL_REPLY_TO, :EMAIL_SUBJECT, ' +
        ':EMAIL_BODY, :EMAIL_BODYHTML, :NUM_ALLEGATI, :DATA_ORA_INVIO, :DATA_ORA_RICEZIONE, 0)';
      UpdateParamValue(LCommand.Params, 'ID', LId);
      UpdateParamValue(LCommand.Params, 'ACCOUNT', Copy(AEmail.AccountName, 1, 50));
      UpdateParamValue(LCommand.Params, 'CARTELLA', Fit(AEmail.Folder, 200));
      UpdateParamValue(LCommand.Params, 'IMAP_UID', Fit(AEmail.UID, 20));
      UpdateParamValue(LCommand.Params, 'MESSAGE_ID', Copy(AEmail.MessageId, 1, 500));
      UpdateParamValue(LCommand.Params, 'IN_REPLY_TO', Fit(AEmail.InReplyTo, 500));
      UpdateParamValue(LCommand.Params, 'EMAIL_FROM', Fit(AEmail.FromAddress, 320));
      UpdateParamValue(LCommand.Params, 'EMAIL_FROM_NOME', Fit(AEmail.FromName, 200));
      UpdateParamValue(LCommand.Params, 'EMAIL_TO', Fit(AEmail.ToAddresses, 2000));
      UpdateParamValue(LCommand.Params, 'EMAIL_CC', Fit(AEmail.CcAddresses, 2000));
      UpdateParamValue(LCommand.Params, 'EMAIL_REPLY_TO', Fit(AEmail.ReplyTo, 500));
      UpdateParamValue(LCommand.Params, 'EMAIL_SUBJECT', Fit(AEmail.Subject, 1000));
      SetMemo(LCommand.Params, 'EMAIL_BODY', LPlainText);
      SetMemo(LCommand.Params, 'EMAIL_BODYHTML', AEmail.HtmlBody);
      UpdateParamValue(LCommand.Params, 'NUM_ALLEGATI', AEmail.Attachments.Count);
      if AEmail.SentDate > 0 then
        UpdateParamValue(LCommand.Params, 'DATA_ORA_INVIO', AEmail.SentDate)
      else
        UpdateParamValue(LCommand.Params, 'DATA_ORA_INVIO', Null);
      UpdateParamValue(LCommand.Params, 'DATA_ORA_RICEZIONE', AEmail.ReceivedDate);
      LCommand.Execute;
    finally
      FreeAndNil(LCommand);
    end;

    for LAttachment in AEmail.Attachments do
    begin
      LCommand := LDB.CreateDBCommand;
      try
        LCommand.CommandText :=
          'INSERT INTO CODA_EMAIL_RICEVUTE_ALLEGATI (ID, CODA_EMAIL_RICEVUTEID, NOME_FILE, ' +
          'CONTENT_TYPE, CONTENT_ID, DIMENSIONE, CONTENUTO) ' +
          'VALUES (:ID, :CODA_EMAIL_RICEVUTEID, :NOME_FILE, :CONTENT_TYPE, :CONTENT_ID, :DIMENSIONE, :CONTENUTO)';
        UpdateParamValue(LCommand.Params, 'ID', CreateCompactGuidStr);
        UpdateParamValue(LCommand.Params, 'CODA_EMAIL_RICEVUTEID', LId);
        UpdateParamValue(LCommand.Params, 'NOME_FILE', Fit(LAttachment.FileName, 260));
        UpdateParamValue(LCommand.Params, 'CONTENT_TYPE', Fit(LAttachment.ContentType, 200));
        UpdateParamValue(LCommand.Params, 'CONTENT_ID', Fit(LAttachment.ContentId, 500));
        UpdateParamValue(LCommand.Params, 'DIMENSIONE', Integer(LAttachment.Size));
        LParam := LCommand.Params.FindParam('CONTENUTO');
        Assert(Assigned(LParam), 'TSCMReceivedEmailArchive.Store: no parameter CONTENUTO');
        LParam.DataType := ftBlob;
        if LAttachment.Size = 0 then
          LParam.Clear
        else
          LParam.AsBlob := LAttachment.Data;
        LCommand.Execute;
      finally
        FreeAndNil(LCommand);
      end;
    end;
    LDB.CommitTransaction;
  except
    LDB.RollbackTransaction;
    raise;
  end;
end;

initialization
  TKXReceivedEmailArchiveRegistry.RegisterArchive(SCM_RECEIVED_EMAIL_ARCHIVE, TSCMReceivedEmailArchive);

finalization
  TKXReceivedEmailArchiveRegistry.UnregisterArchive(SCM_RECEIVED_EMAIL_ARCHIVE);

end.
