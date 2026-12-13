// SPDX-License-Identifier: GPL-2.0-or-later
// Remove-from-project chooser (RemoveUnitFrm.pas) and Execute > Parameters (ParamsFrm.pas).
// Copyright (c) 2004 Bloodshed Software and Lapis++ contributors.
unit LclProjectUnits;

{$mode delphi}{$H+}

interface

uses Classes, SysUtils, Forms, Controls, StdCtrls, ExtCtrls, Dialogs;

// Indexes of the units chosen for removal; empty when cancelled.
function ChooseUnitsToRemove(const Units: array of String): TArray<Integer>;
// Program arguments and, for DLL projects, the host application.
function EditRunParameters(var Args, Host: String; HostEnabled: Boolean): Boolean;
// Index into Folders of the chosen folder, -1 for the project root, -2 when cancelled.
function ChooseFolder(const Title: String; const Folders: array of String; Current: Integer): Integer;

implementation

function ChooseUnitsToRemove(const Units: array of String): TArray<Integer>;
var
  F: TForm;
  List: TListBox;
  Buttons: TPanel;
  Ok, Cancel: TButton;
  S: String;
  I: Integer;
begin
  Result := nil;
  F := TForm.CreateNew(nil);
  try
    F.Caption := 'Remove from project';
    F.Position := poMainFormCenter;
    F.BorderStyle := bsSizeable;
    F.Width := 420;
    F.Height := 320;
    F.BorderIcons := [biSystemMenu];
    Buttons := TPanel.Create(F);
    Buttons.Parent := F;
    Buttons.Align := alBottom;
    Buttons.Height := 40;
    Buttons.BevelOuter := bvNone;
    Cancel := TButton.Create(F);
    Cancel.Parent := Buttons;
    Cancel.Caption := 'Cancel';
    Cancel.ModalResult := mrCancel;
    Cancel.Cancel := True;
    Cancel.SetBounds(Buttons.ClientWidth - 88, 8, 80, 26);
    Cancel.Anchors := [akTop, akRight];
    Ok := TButton.Create(F);
    Ok.Parent := Buttons;
    Ok.Caption := '&Remove';
    Ok.ModalResult := mrOK;
    Ok.Default := True;
    Ok.SetBounds(Buttons.ClientWidth - 176, 8, 80, 26);
    Ok.Anchors := [akTop, akRight];
    List := TListBox.Create(F);
    List.Parent := F;
    List.Align := alClient;
    List.BorderSpacing.Around := 8;
    List.MultiSelect := True;
    for S in Units do List.Items.Add(S);
    if List.Count > 0 then List.Selected[0] := True;
    F.ActiveControl := List;
    if F.ShowModal <> mrOK then Exit;
    for I := 0 to List.Count - 1 do
      if List.Selected[I] then Result := Result + [I];
  finally
    F.Free;
  end;
end;

type
  TParamsDialog = class(TForm)
  private
    FHost: TEdit;
    procedure Browse(Sender: TObject);
  end;

procedure TParamsDialog.Browse(Sender: TObject);
begin
  with TOpenDialog.Create(Self) do try
    Filter := 'Applications (*.exe)|*.exe|All files (*.*)|*.*';
    if Execute then FHost.Text := FileName;
  finally Free end;
end;

function EditRunParameters(var Args, Host: String; HostEnabled: Boolean): Boolean;
var
  F: TParamsDialog;
  Params: TEdit;
  Load, Ok, Cancel: TButton;
  function Group(const Title: String; Top: Integer): TGroupBox;
  begin
    Result := TGroupBox.Create(F);
    Result.Parent := F;
    Result.Caption := Title;
    Result.SetBounds(8, Top, 404, 56);
  end;
begin
  F := TParamsDialog.CreateNew(nil);
  try
    F.Caption := 'Parameters';
    F.Position := poMainFormCenter;
    F.BorderStyle := bsDialog;
    F.ClientWidth := 420;
    F.ClientHeight := 170;
    Params := TEdit.Create(F);
    Params.Parent := Group('Parameters to pass to your program:', 8);
    Params.SetBounds(8, 4, 384, 24);
    Params.Text := Args;
    F.FHost := TEdit.Create(F);
    F.FHost.Parent := Group('Host Application:', 70);
    F.FHost.SetBounds(8, 4, 300, 24);
    F.FHost.Text := Host;
    F.FHost.Enabled := HostEnabled;
    Load := TButton.Create(F);
    Load.Parent := F.FHost.Parent;
    Load.Caption := '&Browse...';
    Load.SetBounds(314, 3, 78, 26);
    Load.Enabled := HostEnabled;
    Load.OnClick := F.Browse;
    Ok := TButton.Create(F);
    Ok.Parent := F;
    Ok.Caption := 'OK';
    Ok.Default := True;
    Ok.ModalResult := mrOK;
    Ok.SetBounds(248, 136, 80, 26);
    Cancel := TButton.Create(F);
    Cancel.Parent := F;
    Cancel.Caption := 'Cancel';
    Cancel.Cancel := True;
    Cancel.ModalResult := mrCancel;
    Cancel.SetBounds(332, 136, 80, 26);
    F.ActiveControl := Params;
    Result := F.ShowModal = mrOK;
    if Result then begin
      Args := Params.Text;
      if HostEnabled then Host := F.FHost.Text;
    end;
  finally F.Free end;
end;

function ChooseFolder(const Title: String; const Folders: array of String; Current: Integer): Integer;
var
  F: TForm;
  List: TListBox;
  S: String;
begin
  Result := -2;
  F := TForm.CreateNew(nil);
  try
    F.Caption := Title;
    F.Position := poMainFormCenter;
    F.BorderStyle := bsDialog;
    F.ClientWidth := 360;
    F.ClientHeight := 300;
    List := TListBox.Create(F);
    List.Parent := F;
    List.SetBounds(8, 8, 344, 248);
    List.Items.Add('(project root)');
    for S in Folders do List.Items.Add(S);
    List.ItemIndex := Current + 1;
    with TButton.Create(F) do begin
      Parent := F;
      Caption := 'OK';
      Default := True;
      ModalResult := mrOK;
      SetBounds(184, 266, 80, 26);
    end;
    with TButton.Create(F) do begin
      Parent := F;
      Caption := 'Cancel';
      Cancel := True;
      ModalResult := mrCancel;
      SetBounds(272, 266, 80, 26);
    end;
    F.ActiveControl := List;
    if (F.ShowModal = mrOK) and (List.ItemIndex >= 0) then Result := List.ItemIndex - 1;
  finally F.Free end;
end;

end.