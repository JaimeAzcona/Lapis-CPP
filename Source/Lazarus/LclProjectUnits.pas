// SPDX-License-Identifier: GPL-2.0-or-later
// Remove-from-project chooser based on RemoveUnitFrm.pas.
// Copyright (c) 2004 Bloodshed Software and Lapis++ contributors.
unit LclProjectUnits;

{$mode delphi}{$H+}

interface

uses Classes, SysUtils, Forms, Controls, StdCtrls, ExtCtrls;

// Indexes of the units chosen for removal; empty when cancelled.
function ChooseUnitsToRemove(const Units: array of String): TArray<Integer>;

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

end.
