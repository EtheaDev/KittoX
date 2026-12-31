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
///  Tool controllers of the view of the outbound queue (Kitto.OutboundMessages):
///  <c>RetryOutboundMessage</c> puts back in the queue a message that Failed,
///  <c>CancelOutboundMessage</c> cancels one that is Queued or Failed.
///  <example>
///   ToolViews:
///     Retry:
///       DisplayLabel: _(Retry)
///       Controller: RetryOutboundMessage
///         AutoRefresh: Current
///     Cancel:
///       DisplayLabel: _(Cancel)
///       Controller: CancelOutboundMessage
///         ConfirmationMessage: _(Cancel the message?)
///         AutoRefresh: Current
///  </example>
///  <para>IdField names the field with the Id of the message (default Id).</para>
/// </summary>
unit Kitto.Tool.OutboundMessages;

{$I Kitto.Defines.inc}

interface

uses
  EF.YAML.Attributes,
  Kitto.Html.Tools;

type
  /// <summary>Base of the two tools: the Id of the selected message.</summary>
  TKXOutboundMessageToolController = class(TKXDataToolController)
  private
    function GetIdField: string;
  strict protected
    function GetMessageId: string;
  public
    [YamlNode('IdField', 'Id', 'The field of the model with the Id of the message')]
    property IdField: string read GetIdField;
  end;

  /// <summary>Puts back in the queue the selected message, if it Failed.
  /// Registered as 'RetryOutboundMessage'.</summary>
  TKXRetryOutboundMessageToolController = class(TKXOutboundMessageToolController)
  strict protected
    procedure ExecuteTool; override;
  public
    class function GetDefaultImageName: string; override;
  end;

  /// <summary>Cancels the selected message, if it is Queued or Failed.
  /// Registered as 'CancelOutboundMessage'.</summary>
  TKXCancelOutboundMessageToolController = class(TKXOutboundMessageToolController)
  strict protected
    procedure ExecuteTool; override;
  public
    class function GetDefaultImageName: string; override;
  end;

implementation

uses
  System.SysUtils,
  EF.Localization,
  Kitto.Types,
  Kitto.OutboundMessages,
  Kitto.Web.Application,
  Kitto.Html.Controller;

{ TKXOutboundMessageToolController }

function TKXOutboundMessageToolController.GetIdField: string;
begin
  Result := Config.GetString('IdField', 'Id');
end;

function TKXOutboundMessageToolController.GetMessageId: string;
begin
  if not Assigned(ServerRecord) then
    raise EKError.Create(_('No record selected.'));
  Result := ServerRecord.FieldByName(IdField).AsString;
  if Result = '' then
    raise EKError.Create(_('No record selected.'));
end;

{ TKXRetryOutboundMessageToolController }

class function TKXRetryOutboundMessageToolController.GetDefaultImageName: string;
begin
  Result := 'replay';
end;

procedure TKXRetryOutboundMessageToolController.ExecuteTool;
begin
  inherited;
  try
    TKXOutbox.RetryMessage(GetMessageId);
  except
    // Not possible in the state of the message: said, not an error.
    on E: EKXOutboxError do
    begin
      ShowError(E.Message);
      Exit;
    end;
  end;
  TKWebApplication.Current.Toast(_('The message is in the queue again.'));
end;

{ TKXCancelOutboundMessageToolController }

class function TKXCancelOutboundMessageToolController.GetDefaultImageName: string;
begin
  Result := 'cancel_schedule_send';
end;

procedure TKXCancelOutboundMessageToolController.ExecuteTool;
begin
  inherited;
  try
    TKXOutbox.CancelMessage(GetMessageId);
  except
    // Not possible in the state of the message: said, not an error.
    on E: EKXOutboxError do
    begin
      ShowError(E.Message);
      Exit;
    end;
  end;
  TKWebApplication.Current.Toast(_('Message cancelled.'));
end;

initialization
  TKXControllerRegistry.Instance.RegisterClass('RetryOutboundMessage', TKXRetryOutboundMessageToolController);
  TKXControllerRegistry.Instance.RegisterClass('CancelOutboundMessage', TKXCancelOutboundMessageToolController);

finalization
  TKXControllerRegistry.Instance.UnregisterClass('RetryOutboundMessage');
  TKXControllerRegistry.Instance.UnregisterClass('CancelOutboundMessage');

end.
