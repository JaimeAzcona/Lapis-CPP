// SPDX-License-Identifier: GPL-2.0-or-later
unit LclFind;

{$mode delphi}{$H+}

interface

uses Classes, SysUtils, Forms, Controls, StdCtrls, FolderSearch;

type
  TFindFiles = class
  private
    FHits: TArray<TFolderSearchHit>;
    procedure Batch(const Hits: TArray<TFolderSearchHit>; Final: Boolean;
      Total, Files: Integer; const Note: String);
    procedure Follow(Sender: TObject);
    function Prompt(var Opt: TFolderSearchOptions): Boolean;
  public
    destructor Destroy; override;
    procedure Execute(Sender: TObject);
  end;

implementation

uses LclMain, LclEditor, Dialogs;

function TFindFiles.Prompt(var Opt: TFolderSearchOptions): Boolean;
var
  D: TForm;
  Needle, Folder, Mask: TEdit;
  Scope: TComboBox;
  Match, WordOnly: TCheckBox;
  I: Integer;
  E: TEditor;
  function Field(const Title, Value: String; Y: Integer): TEdit;
  begin
    with TLabel.Create(D) do begin
      Parent := D;
      SetBounds(12, Y + 4, 95, 22);
      Caption := Title;
    end;
    Result := TEdit.Create(D);
    Result.Parent := D;
    Result.SetBounds(115, Y, 380, 26);
    Result.Text := Value;
  end;
begin
  Result := False;
  D := TForm.CreateNew(MainForm);
  try
    D.Caption := 'Find in Files';
    D.BorderStyle := bsDialog;
    D.Position := poOwnerFormCenter;
    D.ClientWidth := 510;
    D.ClientHeight := 233;
    Needle := Field('Find what', Opt.Text, 12);
    Folder := Field('Folder', Opt.Folder, 48);
    Mask := Field('File masks', DEFAULT_SEARCH_MASKS, 84);
    Scope := TComboBox.Create(D);
    Scope.Parent := D;
    Scope.SetBounds(12, 122, 188, 26);
    Scope.Style := csDropDownList;
    Scope.Items.Add('Folder and subfolders');
    Scope.Items.Add('Open files');
    if Assigned(MainForm.Project) then Scope.Items.Add('Project files');
    Scope.ItemIndex := 0;
    Match := TCheckBox.Create(D);
    Match.Parent := D;
    Match.SetBounds(215, 124, 115, 24);
    Match.Caption := 'Match case';
    WordOnly := TCheckBox.Create(D);
    WordOnly.Parent := D;
    WordOnly.SetBounds(345, 124, 145, 24);
    WordOnly.Caption := 'Whole words';
    with TButton.Create(D) do begin
      Parent := D;
      SetBounds(290, 182, 98, 32);
      Caption := 'Find All';
      Default := True;
      ModalResult := mrOK;
    end;
    with TButton.Create(D) do begin
      Parent := D;
      SetBounds(397, 182, 98, 32);
      Caption := 'Cancel';
      Cancel := True;
      ModalResult := mrCancel;
    end;
    D.ActiveControl := Needle;
    if (D.ShowModal <> mrOK) or (Needle.Text = '') then Exit;
    Opt.Text := Needle.Text;
    Opt.Folder := Folder.Text;
    Opt.Masks := Mask.Text;
    Opt.MatchCase := Match.Checked;
    Opt.WholeWord := WordOnly.Checked;
    if Scope.ItemIndex = 0 then begin
      if not DirectoryExists(Opt.Folder) then raise Exception.Create('Folder does not exist.');
    end else begin
      if Scope.ItemIndex = 2 then Opt.Files := MainForm.Project.UnitFiles
      else SetLength(Opt.Files, MainForm.EditorPageControlLeft.PageCount);
      if Length(Opt.Files) = 0 then Exit;
      SetLength(Opt.Texts, Length(Opt.Files));
      SetLength(Opt.HasText, Length(Opt.Files));
      for I := 0 to High(Opt.Files) do begin
        if Scope.ItemIndex = 2 then E := MainForm.FindEditor(Opt.Files[I])
        else begin
          E := TEditor(MainForm.EditorPageControlLeft.Pages[I]);
          Opt.Files[I] := E.FileName;
          if E.FileName = '' then Opt.Files[I] := Format('<untitled %d>', [I+1]);
        end;
        if Assigned(E) then begin
          Opt.HasText[I] := True;
          Opt.Texts[I] := E.Text.Text;
        end;
      end;
    end;
    Result := True;
  finally D.Free end;
end;

procedure TFindFiles.Execute(Sender: TObject);
var Opt: TFolderSearchOptions;
begin
  if TComponent(Sender).Tag = 1 then begin
    if FolderSearchRunning then begin
      StopFolderSearch;
      MainForm.Statusbar.SimpleText := Format('Stopped after %d matches.', [Length(FHits)]);
    end;
    Exit;
  end;
  Opt := Default(TFolderSearchOptions);
  Opt.Folder := GetCurrentDir;
  if Assigned(MainForm.Editor) then begin
    if MainForm.Editor.FileName <> '' then Opt.Folder := ExtractFileDir(MainForm.Editor.FileName);
    Opt.Text := MainForm.Editor.Text.SelText;
  end;
  if Assigned(MainForm.Project) then Opt.Folder := MainForm.Project.Root;
  if not Prompt(Opt) then Exit;
  MainForm.FindOutput.Clear;
  MainForm.FindOutput.OnDblClick := Follow;
  MainForm.MessageControl.ActivePage := MainForm.FindSheet;
  MainForm.FindSheet.Caption := 'Find results';
  MainForm.Statusbar.SimpleText := 'Searching...';
  OnSearchBatch := Batch;
  FHits := nil;
  StartFolderSearch(Opt);
end;

procedure TFindFiles.Batch(const Hits: TArray<TFolderSearchHit>; Final: Boolean;
  Total, Files: Integer; const Note: String);
var H: TFolderSearchHit;
begin
  FHits := FHits + Hits;
  MainForm.FindOutput.Items.BeginUpdate;
  try
    for H in Hits do MainForm.FindOutput.Items.Add(Format('%s  %d:%d  %s',
      [H.FileName, H.Line, H.Col, Trim(H.LineText)]));
  finally MainForm.FindOutput.Items.EndUpdate end;
  if Final then MainForm.Statusbar.SimpleText := Format('%d matches in %d files searched.%s', [Total, Files, Note]);
end;

procedure TFindFiles.Follow(Sender: TObject);
var I: Integer; H: TFolderSearchHit;
begin
  I := MainForm.FindOutput.ItemIndex;
  if (I < 0) or (I >= Length(FHits)) then Exit;
  H := FHits[I];
  if not FileExists(H.FileName) and not Assigned(MainForm.FindEditor(H.FileName)) then Exit;
  MainForm.OpenFile(H.FileName);
  MainForm.Editor.SetLspCaret(H.Line - 1, H.Col - 1);
end;

destructor TFindFiles.Destroy;
begin
  CancelFolderSearch;
  OnSearchBatch := nil;
  while FolderSearchRunning do CheckSynchronize(20);
  inherited;
end;

end.
