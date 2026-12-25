// SPDX-License-Identifier: GPL-2.0-or-later
unit LclAsk;
// Asks for one line of text, like InputQuery of the LCL. That one draws the images
// of its four bitmap buttons again for every property it sets. This took more than
// half of the time until the dialog could be used, and the window did nothing else.

{$mode delphi}{$H+}

interface

// False if the user cancelled. Value is then unchanged.
function AskText(const Title, Prompt: String; var Value: String): Boolean;

implementation

uses Math, Forms, Controls, StdCtrls, Dialogs;

function AskText(const Title, Prompt: String; var Value: String): Boolean;
var F: TForm; Note: TLabel; Entry: TEdit; Ok, Cancel: TButton; Gap: Integer; Place: TMonitor;

  function Button(const Name: String; Answer: TModalResult): TButton;
  begin
    Result := TButton.Create(F);
    Result.Parent := F;
    Result.AutoSize := True;
    Result.Constraints.MinWidth := F.Scale96ToScreen(80);
    Result.Caption := Name;
    Result.ModalResult := Answer;
    Result.AnchorParallel(akRight, 0, Entry);
    Result.AnchorToNeighbour(akTop, 2 * Gap, Entry);
    Result.Anchors := [akTop, akRight];
  end;

begin
  F := TForm(TForm.NewInstance);
  F.DisableAutoSizing;
  F.CreateNew(nil, 0);
  try
    F.PopupMode := pmAuto;
    F.BorderStyle := bsDialog;
    F.Caption := Title;
    F.Position := poScreenCenter;
    Gap := F.Scale96ToScreen(cInputQuerySpacingSize);
    if Screen.ActiveCustomForm <> nil then Place := Screen.ActiveCustomForm.Monitor else Place := Screen.PrimaryMonitor;
    Note := TLabel.Create(F);
    Note.Parent := F;
    Note.Caption := Prompt;
    Note.ShowAccelChar := False;
    Entry := TEdit.Create(F);
    Entry.Parent := F;
    Entry.Constraints.MinWidth := Min(Place.Width - 20,
      Max(F.Scale96ToScreen(cInputQueryEditSizePixels), Place.Width * cInputQueryEditSizePercents div 100));
    Entry.AnchorToNeighbour(akTop, Gap div 2, Note);
    Entry.Text := Value;
    Ok := Button('OK', mrOK);
    Ok.Default := True;
    Cancel := Button('Cancel', mrCancel);
    Cancel.Cancel := True;
    Ok.AnchorToNeighbour(akRight, Gap, Cancel);
    F.ChildSizing.LeftRightSpacing := Gap;
    F.ChildSizing.TopBottomSpacing := Gap;
    F.AutoSize := True;
    F.EnableAutoSizing;
    Result := F.ShowModal = mrOK;
    if Result then Value := Entry.Text;
  finally F.Free end;
end;

end.
