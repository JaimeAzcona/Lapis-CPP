// SPDX-License-Identifier: GPL-2.0-or-later
// LCL port of the FindFrm find and replace pages for the current editor
// (Find in Files is LclFind). Based on Dev-C++ (c) 2004 Bloodshed Software and Lapis++.
unit LclSearch;

{$mode delphi}{$H+}

interface

uses Classes, SysUtils, Forms, Controls, StdCtrls, ExtCtrls, Dialogs, SynEdit, SynEditTypes, LclPrompt;

type
  TSearchSettings = record
    Find, Replace: String;
    MatchCase, WholeWord, Prompt, Backward, SelectedOnly, EntireScope: Boolean;
  end;

  TSearchDialog = class(TForm)
  private
    FFind, FReplace: TComboBox;
    FCase, FWord, FPrompt: TCheckBox;
    FDirection, FScope, FOrigin: TRadioGroup;
    FReplaceMode: Boolean;
    procedure Run(Sender: TObject);
    procedure RunAll(Sender: TObject);
  public
    constructor CreateFor(ReplaceMode: Boolean; const S: TSearchSettings; History, ReplaceHistory: TStrings);
    procedure Read(var S: TSearchSettings);
  end;

// One find or replace in Ed like TFindForm.Execute; returns the number of matches handled.
// A find selects the match. Prompt asks before each replacement like TEditor.EditorReplaceText.
function RunSearch(Ed: TSynEdit; const S: TSearchSettings; DoReplace, ReplaceAll: Boolean): Integer;

const
  NotFoundText = 'Search string ''%s'' not found';

implementation

type
  TPrompter = class
    procedure Ask(Sender: TObject; const ASearch, AReplace: string; Line, Column: integer;
      var ReplaceAction: TSynReplaceAction);
  end;

procedure TPrompter.Ask(Sender: TObject; const ASearch, AReplace: string; Line, Column: integer;
  var ReplaceAction: TSynReplaceAction);
begin
  case MessageDlg(Format('Replace this occurrence of ''%s''?', [ASearch]), mtConfirmation,
      [mbYes, mbNo, mbCancel, mbAll], 0) of
    mrYes: ReplaceAction := raReplace;
    mrNo: ReplaceAction := raSkip;
    mrAll: ReplaceAction := raReplaceAll;
    else ReplaceAction := raCancel;
  end;
end;

function RunSearch(Ed: TSynEdit; const S: TSearchSettings; DoReplace, ReplaceAll: Boolean): Integer;
var
  Options: TSynSearchOptions;
  Prompter: TPrompter;
  Saved: TReplaceTextEvent;
  Caret, First, Last: TPoint;
  Top: Integer;
begin
  if S.Find = '' then raise Exception.Create('Search field cannot be blank');
  Options := [];
  if S.MatchCase then Include(Options, ssoMatchCase);
  if S.WholeWord then Include(Options, ssoWholeWord);
  if S.Backward then Include(Options, ssoBackwards);
  if S.EntireScope then Include(Options, ssoEntireScope);
  if S.SelectedOnly then begin
    if not Ed.SelAvail then raise Exception.Create('Select text before using Selected only.');
    Include(Options, ssoSelectedOnly);
  end;
  // Save the original position before replace moves the caret to a selection boundary.
  Caret := Ed.LogicalCaretXY;
  First := Ed.BlockBegin;
  Last := Ed.BlockEnd;
  Top := Ed.TopLine;
  if DoReplace then begin
    Include(Options, ssoReplace);
    if ReplaceAll then Include(Options, ssoReplaceAll);
    if S.Prompt then Include(Options, ssoPrompt);
    // Start at the selection so a selected match is replaced, as in TFindForm.Execute.
    if Ed.SelAvail and not (ssoSelectedOnly in Options) and not S.EntireScope then
      if S.Backward then Ed.LogicalCaretXY := Ed.BlockEnd else Ed.LogicalCaretXY := Ed.BlockBegin;
  end else if not S.EntireScope and not (ssoSelectedOnly in Options) then
    // Continue behind (or before) the current match instead of finding it again.
    Include(Options, ssoFindContinue);
  Prompter := nil;
  Saved := Ed.OnReplaceText;
  try
    if ssoPrompt in Options then begin
      Prompter := TPrompter.Create;
      Ed.OnReplaceText := Prompter.Ask;
    end;
    Result := Ed.SearchReplace(S.Find, S.Replace, Options);
    if Result = 0 then begin
      // SynEdit leaves the caret at the end of the searched range; Delphi's editor did not move it.
      Ed.BlockBegin := First;
      Ed.BlockEnd := Last;
      Ed.LogicalCaretXY := Caret;
      Ed.TopLine := Top;
    end;
  finally
    Ed.OnReplaceText := Saved;
    Prompter.Free;
  end;
end;

constructor TSearchDialog.CreateFor(ReplaceMode: Boolean; const S: TSearchSettings;
  History, ReplaceHistory: TStrings);
var Y: Integer;
  function Combo(const Title, Value: String; Items: TStrings): TComboBox;
  begin
    with TLabel.Create(Self) do begin
      Parent := Self;
      SetBounds(12, Y + 4, 110, 24);
      Caption := Title;
    end;
    Result := TComboBox.Create(Self);
    Result.Parent := Self;
    Result.SetBounds(124, Y, 380, 27);
    if Assigned(Items) then Result.Items.Assign(Items);
    Result.Text := Value;
    Inc(Y, 36);
  end;
  function Check(const Caption: String; Value: Boolean): TCheckBox;
  begin
    Result := TCheckBox.Create(Self);
    Result.Parent := Self;
    Result.SetBounds(12, Y, 240, 24);
    Result.Caption := Caption;
    Result.Checked := Value;
    Inc(Y, 26);
  end;
  function Group(const Caption, A, B: String; Second: Boolean; X, Top: Integer): TRadioGroup;
  begin
    Result := TRadioGroup.Create(Self);
    Result.Parent := Self;
    Result.SetBounds(X, Top, 240, 74);
    Result.Caption := Caption;
    Result.Items.Add(A);
    Result.Items.Add(B);
    Result.ItemIndex := Ord(Second);
  end;
  function Button(const Caption: String; X: Integer): TButton;
  begin
    Result := TButton.Create(Self);
    Result.Parent := Self;
    Result.SetBounds(X, Y, 104, 32);
    Result.Caption := Caption;
  end;
begin
  inherited CreateNew(Application.MainForm);
  FReplaceMode := ReplaceMode;
  if ReplaceMode then Caption := 'Replace Text' else Caption := 'Find Text';
  BorderStyle := bsDialog;
  Position := poOwnerFormCenter;
  ClientWidth := 516;
  Y := 12;
  FFind := Combo('Text to find:', S.Find, History);
  if ReplaceMode then FReplace := Combo('Replace with:', S.Replace, ReplaceHistory);
  Inc(Y, 4);
  FCase := Check('C&ase sensitive', S.MatchCase);
  FWord := Check('&Whole words only', S.WholeWord);
  if ReplaceMode then FPrompt := Check('&Prompt on replace', S.Prompt);
  Inc(Y, 6);
  FDirection := Group('Direction', 'Forward', 'Backward', S.Backward, 12, Y);
  FScope := Group('Scope', 'Global', 'Selected only', S.SelectedOnly, 264, Y);
  Inc(Y, 82);
  FOrigin := Group('Origin', 'From cursor', 'Entire scope', S.EntireScope, 12, Y);
  Inc(Y, 90);
  if ReplaceMode then begin
    with Button('&Replace', 180) do begin Default := True; OnClick := Run end;
    with Button('Replace &All', 292) do OnClick := RunAll;
  end else
    with Button('&Find', 292) do begin Default := True; OnClick := Run end;
  with Button('Cancel', 404) do begin Cancel := True; ModalResult := mrCancel end;
  ClientHeight := Y + 44;
  ActiveControl := FFind;
end;

procedure TSearchDialog.Read(var S: TSearchSettings);
begin
  S.Find := FFind.Text;
  if FReplaceMode then begin
    S.Replace := FReplace.Text;
    S.Prompt := FPrompt.Checked;
  end;
  S.MatchCase := FCase.Checked;
  S.WholeWord := FWord.Checked;
  S.Backward := FDirection.ItemIndex = 1;
  S.SelectedOnly := FScope.ItemIndex = 1;
  S.EntireScope := FOrigin.ItemIndex = 1;
end;

procedure TSearchDialog.Run(Sender: TObject);
begin
  if FFind.Text = '' then begin
    MessageDlg('Search field cannot be blank', mtError, [mbOK], 0);
    Exit;
  end;
  ModalResult := mrOK;
end;

procedure TSearchDialog.RunAll(Sender: TObject);
begin
  if FFind.Text = '' then begin
    MessageDlg('Search field cannot be blank', mtError, [mbOK], 0);
    Exit;
  end;
  ModalResult := mrAll;
end;

end.
