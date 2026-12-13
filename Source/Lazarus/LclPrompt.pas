// SPDX-License-Identifier: GPL-2.0-or-later
// MessageDlg for the Lazarus IDE. LCL's Win32 MessageDlg is a native task dialog, which has
// no documented dark mode; in the dark style the same message is shown in LCL's own
// message form instead, which LclTheme themes like every other form. List this unit after
// Dialogs so its MessageDlg is the one called.
unit LclPrompt;

{$mode delphi}{$H+}

interface

uses Controls, Dialogs, System.UITypes;

var
  // Set by LclTheme: True in the dark style.
  UseFormPrompts: Boolean;

function MessageDlg(const Msg: String; DlgType: TMsgDlgType; Buttons: TMsgDlgButtons;
  HelpCtx: Longint): TModalResult; overload;
function MessageDlg(const Msg: String; DlgType: TMsgDlgType; Buttons: TMsgDlgButtons;
  HelpCtx: Longint; DefaultButton: TMsgDlgBtn): TModalResult; overload;

implementation

uses Forms, StdCtrls;

const
  Results: array[TMsgDlgBtn] of TModalResult = (mrYes, mrNo, mrOK, mrCancel, mrAbort,
    mrRetry, mrIgnore, mrAll, mrNoToAll, mrYesToAll, mrNone, mrClose);

function FormPrompt(const Msg: String; DlgType: TMsgDlgType; Buttons: TMsgDlgButtons;
  Default: TModalResult): TModalResult;
var F: TForm; I: Integer;
begin
  F := CreateMessageDialog(Msg, DlgType, Buttons);
  try
    if Default <> mrNone then
      for I := 0 to F.ComponentCount - 1 do
        if (F.Components[I] is TCustomButton) and (TCustomButton(F.Components[I]).ModalResult = Default) then begin
          F.ActiveControl := TWinControl(F.Components[I]);
          TCustomButton(F.Components[I]).Default := True;
        end else if F.Components[I] is TCustomButton then
          TCustomButton(F.Components[I]).Default := False;
    Result := F.ShowModal;
  finally
    F.Free;
  end;
end;

function MessageDlg(const Msg: String; DlgType: TMsgDlgType; Buttons: TMsgDlgButtons;
  HelpCtx: Longint): TModalResult;
begin
  if UseFormPrompts then Result := FormPrompt(Msg, DlgType, Buttons, mrNone)
  else Result := Dialogs.MessageDlg(Msg, DlgType, Buttons, HelpCtx);
end;

function MessageDlg(const Msg: String; DlgType: TMsgDlgType; Buttons: TMsgDlgButtons;
  HelpCtx: Longint; DefaultButton: TMsgDlgBtn): TModalResult;
begin
  if UseFormPrompts then Result := FormPrompt(Msg, DlgType, Buttons, Results[DefaultButton])
  else Result := Dialogs.MessageDlg(Msg, DlgType, Buttons, HelpCtx, DefaultButton);
end;

end.
