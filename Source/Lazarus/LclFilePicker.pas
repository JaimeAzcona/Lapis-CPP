// SPDX-License-Identifier: GPL-2.0-or-later
unit LclFilePicker;

{$mode delphi}{$H+}

interface

uses Classes, SysUtils, Forms, Controls, StdCtrls, LCLType;

const FilePickerLimit = 500;

// Filter an existing snapshot. True means at least one further result exists.
function FilterWorkspaceFiles(Files: TStrings; const Query: String; Results: TStrings;
  Limit: Integer = FilePickerLimit): Boolean;

type
  TFilePicker = class(TForm)
  private
    FFiles, FOpen, FResults: TStringList;
    FFilter: TEdit;
    FList: TListBox;
    FInfo: TLabel;
    FSelected: String;
    procedure Refill(Sender: TObject);
    procedure KeyDownList(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure OpenSelected(Sender: TObject);
  public
    constructor CreateFor(Files, OpenFiles: TStrings);
    destructor Destroy; override;
    property SelectedFile: String read FSelected;
  end;

implementation

uses LazUTF8;

function FilterWorkspaceFiles(Files: TStrings; const Query: String; Results: TStrings;
  Limit: Integer): Boolean;
var I: Integer; Needle: String;
begin
  Results.Clear;
  Result := False;
  Needle := UTF8LowerCase(Trim(Query));
  for I := 0 to Files.Count - 1 do begin
    if (Needle <> '') and (Pos(Needle, UTF8LowerCase(Files[I])) = 0) then Continue;
    if Results.Count >= Limit then Exit(True);
    Results.Add(Files[I]);
  end;
end;

constructor TFilePicker.CreateFor(Files, OpenFiles: TStrings);
var B: TButton;
begin
  inherited CreateNew(Application.MainForm);
  FFiles := TStringList.Create;
  FOpen := TStringList.Create;
  FResults := TStringList.Create;
  FFiles.Assign(Files);
  FOpen.Assign(OpenFiles);
  Caption := 'Quick Open File';
  Position := poOwnerFormCenter;
  BorderStyle := bsDialog;
  ClientWidth := 720;
  ClientHeight := 440;
  FFilter := TEdit.Create(Self);
  FFilter.Parent := Self;
  FFilter.SetBounds(12, 12, 696, 28);
  FFilter.OnChange := Refill;
  FFilter.OnKeyDown := KeyDownList;
  FList := TListBox.Create(Self);
  FList.Parent := Self;
  FList.SetBounds(12, 48, 696, 338);
  FList.OnKeyDown := KeyDownList;
  FList.OnDblClick := OpenSelected;
  FInfo := TLabel.Create(Self);
  FInfo.Parent := Self;
  FInfo.SetBounds(12, 392, 480, 32);
  B := TButton.Create(Self);
  B.Parent := Self;
  B.SetBounds(510, 398, 94, 30);
  B.Caption := 'Open';
  B.OnClick := OpenSelected;
  B := TButton.Create(Self);
  B.Parent := Self;
  B.SetBounds(614, 398, 94, 30);
  B.Caption := 'Cancel';
  B.Cancel := True;
  B.ModalResult := mrCancel;
  Refill(Self);
  ActiveControl := FFilter;
end;

destructor TFilePicker.Destroy;
begin
  FResults.Free;
  FOpen.Free;
  FFiles.Free;
  inherited;
end;

procedure TFilePicker.Refill(Sender: TObject);
var I: Integer; Truncated: Boolean;
begin
  Truncated := FilterWorkspaceFiles(FFiles, FFilter.Text, FResults);
  FList.Items.BeginUpdate;
  try
    FList.Clear;
    for I := 0 to FResults.Count - 1 do
      FList.Items.Add(ExtractFileName(FResults[I]) + '  —  ' + ExtractFileDir(FResults[I]));
    if FList.Count > 0 then FList.ItemIndex := 0;
  finally FList.Items.EndUpdate end;
  if Truncated then FInfo.Caption := 'Showing the first 500 matches. Type to narrow the list.'
  else FInfo.Caption := IntToStr(FResults.Count) + ' file(s)';
end;

procedure TFilePicker.KeyDownList(Sender: TObject; var Key: Word; Shift: TShiftState);
var I: Integer;
begin
  case Key of
    VK_RETURN: begin Key := 0; OpenSelected(Self) end;
    VK_ESCAPE: begin Key := 0; ModalResult := mrCancel end;
    VK_UP, VK_DOWN: if Sender = FFilter then begin
      I := FList.ItemIndex;
      if Key = VK_UP then Dec(I) else Inc(I);
      if I < 0 then I := 0;
      if I >= FList.Count then I := FList.Count - 1;
      FList.ItemIndex := I;
      Key := 0;
    end;
  end;
end;

procedure TFilePicker.OpenSelected(Sender: TObject);
var I: Integer; Path: String;
begin
  I := FList.ItemIndex;
  if (I < 0) or (I >= FResults.Count) then Exit;
  Path := FResults[I];
  if not FileExists(Path) and (FOpen.IndexOf(Path) < 0) then begin
    FFiles.Delete(FFiles.IndexOf(Path));
    Refill(Self);
    FInfo.Caption := 'File no longer exists: ' + ExtractFileName(Path);
    Exit;
  end;
  FSelected := Path;
  ModalResult := mrOk;
end;

end.
