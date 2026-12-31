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

/// <summary>E-mail helpers: reads a message template, expands its macros and
/// queues the message in the outbound queue of KittoX (KITTO_OUTBOUND_MESSAGES),
/// which sends it in the background.</summary>
unit SCM.Mail;

interface

/// <summary>Reads the template AMailMessageId of the TESTI_EMAIL table, with
/// its macros expanded.</summary>
procedure GetEmailMsg(const AMailMessageId: string; out ASubject, AHTMLBody: string);

/// <summary>Queues the e-mail for AEmailAddresses (one message per address,
/// separated by ';'), in the transaction in progress. The sender is the From
/// of the Email/SMTP/Default server. AIsConfidential for a message carrying
/// a password: its text is removed from the queue once it is sent.</summary>
procedure InsertMailQueue(const AEmailTemplateId, AEmailAddresses, ASubject, AHTMLBody: string;
  const AObjectId: string = ''; const AIsConfidential: Boolean = False);

implementation

uses
  System.SysUtils
  , System.StrUtils
  , Data.DB
  , EF.DB
  , EF.Macros
  , Kitto.Config
  , Kitto.OutboundMessages;

procedure GetEmailMsg(const AMailMessageId: string; out ASubject, AHTMLBody: string);
var
  LQuery: TEFDBQuery;

  function GetExpandedFieldString(const AField: TField): string;
  begin
    Result := AField.AsString;
    TEFMacroExpansionEngine.Instance.Expand(Result);
  end;

begin
  ASubject := '';
  AHTMLBody := '';
  LQuery := TKConfig.Database.CreateDBQuery;
  try
    LQuery.CommandText := 'SELECT EMAIL_SUBJECT, EMAIL_BODYHTML FROM TESTI_EMAIL WHERE ID = :ID';
    LQuery.Params.ParamByName('ID').AsString := UpperCase(AMailMessageId);
    LQuery.Open;
    try
      if not LQuery.DataSet.IsEmpty then
      begin
        ASubject := GetExpandedFieldString(LQuery.DataSet.FieldByName('EMAIL_SUBJECT'));
        AHTMLBody := GetExpandedFieldString(LQuery.DataSet.FieldByName('EMAIL_BODYHTML'));
      end;
    finally
      LQuery.Close;
    end;
  finally
    FreeAndNil(LQuery);
  end;
end;

procedure InsertMailQueue(const AEmailTemplateId, AEmailAddresses, ASubject, AHTMLBody: string;
  const AObjectId: string; const AIsConfidential: Boolean);
var
  LAddress: string;
begin
  for LAddress in SplitString(AEmailAddresses, ';,') do
    if Trim(LAddress) <> '' then
      TKXOutbox.EnqueueEmail(Trim(LAddress), ASubject, AHTMLBody,
        UpperCase(AEmailTemplateId), AObjectId, '', '', '', AIsConfidential);
end;

end.
