// SPDX-License-Identifier: GPL-2.0-or-later
// Shows a validated edit plan and asks before anything is applied.
unit LclEditPreview;

{$mode delphi}{$H+}

interface

uses SysUtils, Classes, Forms, Controls, StdCtrls, ComCtrls, LspEditPlan;

const
  PreviewCaption = 'Preview Changes';

// True only when the user presses Apply. Each file node lists its edits with
// line:column, the old and new text and the line they are on. Unopened files are marked.
function PreviewEdits(const Summary: String; const Plan: TEditPlan; const Unopened: TStrings): Boolean;

implementation

function Shown(const S: String): String;
begin
  Result := StringReplace(S, #10, '\n', [rfReplaceAll]);
  if Length(Result) > 80 then Result := Copy(Result, 1, 77) + '...';
end;

function PreviewEdits(const Summary: String; const Plan: TEditPlan; const Unopened: TStrings): Boolean;
var F: TForm; Tree: TTreeView; Node: TTreeNode; Info: TLabel; Apply, Cancel: TButton;
  P: TPlannedFile; E: TPlannedEdit; Name: String;
begin
  F := TForm.CreateNew(Application.MainForm);
  try
    F.Caption := PreviewCaption;
    F.Position := poOwnerFormCenter;
    F.BorderStyle := bsSizeable;
    F.ClientWidth := 760;
    F.ClientHeight := 440;
    Info := TLabel.Create(F);
    Info.Parent := F;
    Info.Align := alTop;
    Info.BorderSpacing.Around := 8;
    Info.WordWrap := True;
    Info.ShowAccelChar := False;
    Info.Caption := Summary + LineEnding + 'Changes go into the editor buffers, unsaved, ' +
      'with one undo step per file. Nothing is written to disk.';
    Apply := TButton.Create(F);
    Apply.Parent := F;
    Apply.Caption := 'Apply';
    Apply.Default := True;
    Apply.ModalResult := mrOK;
    Apply.Anchors := [akRight, akBottom];
    Apply.SetBounds(F.ClientWidth - 196, F.ClientHeight - 40, 88, 30);
    Cancel := TButton.Create(F);
    Cancel.Parent := F;
    Cancel.Caption := 'Cancel';
    Cancel.Cancel := True;
    Cancel.ModalResult := mrCancel;
    Cancel.Anchors := [akRight, akBottom];
    Cancel.SetBounds(F.ClientWidth - 100, F.ClientHeight - 40, 88, 30);
    Tree := TTreeView.Create(F);
    Tree.Parent := F;
    Tree.Anchors := [akLeft, akTop, akRight, akBottom];
    Tree.SetBounds(8, 64, F.ClientWidth - 16, F.ClientHeight - 116);
    Tree.ReadOnly := True;
    Tree.Items.BeginUpdate;
    try
      for P in Plan do begin
        Name := P.FileName;
        if Assigned(Unopened) and (Unopened.IndexOf(P.FileName) >= 0) then Name := Name + '  (not open, will be opened)';
        Node := Tree.Items.Add(nil, Format('%s  (%d edit(s))', [Name, Length(P.Edits)]));
        for E in P.Edits do
          Tree.Items.AddChild(Node, Format('%d:%d   %s  ->  %s      %s',
            [E.Line, E.StartX, Shown(E.OldText), Shown(E.NewText), Shown(E.Context)]));
      end;
      Tree.FullExpand;
    finally Tree.Items.EndUpdate end;
    Result := F.ShowModal = mrOK;
  finally F.Free end;
end;

end.
