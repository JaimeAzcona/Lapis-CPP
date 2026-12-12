// SPDX-License-Identifier: GPL-2.0-or-later
// LCL port of the main.dfm document, compiler and log controls.
// Based on Dev-C++ (c) 2004 Bloodshed Software and Lapis++.
unit LclMain;

{$mode delphi}{$H+}

interface

uses Classes, SysUtils, Forms, Controls, ComCtrls, ExtCtrls, StdCtrls, Menus,
  Graphics, Dialogs, LclEditor, LclBuild, CompilerProfile;

type
  TMainForm = class(TForm)
    Statusbar: TStatusBar;
    MessageControl, LeftPageControl, EditorPageControlLeft: TPageControl;
    LeftProjectSheet, LogSheet: TTabSheet;
    ProjectView: TTreeView;
    LogOutput: TMemo;
    LogSplitter, LeftSplitter: TSplitter;
    CompilerBar: TPanel;
    cmbCompilers: TComboBox;
    MainMenu: TMainMenu;
    procedure FormCreate(Sender: TObject);
    procedure FormDestroy(Sender: TObject);
    procedure FormCloseQuery(Sender: TObject; var CanClose: Boolean);
    procedure EditorPageChanged(Sender: TObject);
    procedure ProjectViewDblClick(Sender: TObject);
  private
    FBuild: TBuild;
    FDark: Boolean;
    procedure CreateMenus;
    procedure FileAction(Sender: TObject);
    procedure EditAction(Sender: TObject);
    procedure ThemeAction(Sender: TObject);
    procedure ExecuteActionClick(Sender: TObject);
    procedure LogLine(const S: String);
    procedure Finished(Code: DWORD; Cancelled: Boolean);
    function SaveEditor(E: TEditor; SaveAs: Boolean): Boolean;
    function ConfirmClose(E: TEditor): Boolean;
  public
    function Editor: TEditor;
    procedure OpenFile(const Path: String);
  end;

var MainForm: TMainForm;

implementation

{$R *.lfm}

uses Version, CMakeSupport, LCLProc;

procedure TMainForm.CreateMenus;
var
  Group: TMenuItem;
  procedure Category(const S: String);
  begin
    Group := TMenuItem.Create(MainMenu);
    Group.Caption := S;
    MainMenu.Items.Add(Group);
  end;
  procedure Item(const S, Key: String; Id: Integer; Handler: TNotifyEvent);
  var M: TMenuItem;
  begin
    M := TMenuItem.Create(MainMenu);
    M.Caption := S;
    M.Tag := Id;
    M.OnClick := Handler;
    if Key <> '' then M.ShortCut := TextToShortCutRaw(Key);
    Group.Add(M);
  end;
  procedure Button(const S: String; LeftPos, Id: Integer; Handler: TNotifyEvent);
  var B: TButton;
  begin
    B := TButton.Create(Self);
    B.Parent := CompilerBar;
    B.SetBounds(LeftPos, 5, 88, 27);
    B.Caption := S;
    B.Tag := Id;
    B.OnClick := Handler;
  end;
begin
  Menu := MainMenu;
  Category('&File');
  Item('&New Source File', 'Ctrl+N', 0, FileAction);
  Item('&Open...', 'Ctrl+O', 1, FileAction);
  Item('&Save', 'Ctrl+S', 2, FileAction);
  Item('Save &As...', 'Ctrl+Shift+S', 3, FileAction);
  Item('&Close', 'Ctrl+W', 4, FileAction);
  Item('E&xit', 'Alt+F4', 5, FileAction);
  Category('&Edit');
  Item('&Undo', 'Ctrl+Z', 0, EditAction);
  Item('&Redo', 'Ctrl+Y', 1, EditAction);
  Item('Cu&t', 'Ctrl+X', 2, EditAction);
  Item('&Copy', 'Ctrl+C', 3, EditAction);
  Item('&Paste', 'Ctrl+V', 4, EditAction);
  Item('Select &All', 'Ctrl+A', 5, EditAction);
  Category('&View');
  Item('Lapis++ Light', '', 0, ThemeAction);
  Item('Lapis++ Dark', '', 1, ThemeAction);
  Category('E&xecute');
  Item('&Compile', 'F9', 1, ExecuteActionClick);
  Item('&Run', 'F10', 2, ExecuteActionClick);
  Item('Compile && Run', 'F11', 3, ExecuteActionClick);
  Item('R&ebuild All', 'F12', 4, ExecuteActionClick);
  Item('&Abort Compilation', 'Ctrl+F2', 5, ExecuteActionClick);
  Button('Open', 6, 1, FileAction);
  Button('Save', 100, 2, FileAction);
  Button('Compile', 194, 1, ExecuteActionClick);
  Button('Run', 288, 2, ExecuteActionClick);
end;

procedure TMainForm.FormCreate(Sender: TObject);
var
  Tools: String;
  I: Integer;
  procedure Detect(const SubDir: String; Clang: Boolean);
  var Profile: TdevCompilerSet;
  begin
    if not DirectoryExists(Tools + SubDir + '\bin') then Exit;
    try
      Profile := TdevCompilerSet.Create(Tools + SubDir + '\bin', Clang);
      cmbCompilers.Items.AddObject(Profile.Name, Profile);
    except
      on E: Exception do LogLine(E.Message);
    end;
  end;
begin
  Caption := LAPIS + ' ' + LAPIS_VERSION;
  CreateMenus;
  Tools := ExtractFilePath(ParamStr(0)) + 'Toolchains\';
  if not DirectoryExists(Tools) then Tools := ExpandFileName(ExtractFilePath(ParamStr(0)) + '..\..\toolchains\');
  FBuild := TBuild.Create(Tools, LogLine, Finished);
  Detect('winlibs-gcc', False);
  Detect('llvm-mingw', True);
  if cmbCompilers.Items.Count > 0 then cmbCompilers.ItemIndex := 0;
  I := 1;
  while I <= ParamCount do begin
    if ParamStr(I) = '-c' then Inc(I)
    else if FileExists(ParamStr(I)) then OpenFile(ParamStr(I));
    Inc(I);
  end;
  if Editor = nil then OpenFile('');
end;

procedure TMainForm.FormDestroy(Sender: TObject);
var I: Integer;
begin
  FBuild.Free;
  for I := 0 to cmbCompilers.Items.Count - 1 do cmbCompilers.Items.Objects[I].Free;
end;

function TMainForm.Editor: TEditor;
begin
  Result := TEditor(EditorPageControlLeft.ActivePage);
end;

procedure TMainForm.OpenFile(const Path: String);
var E: TEditor; I: Integer;
begin
  if Path <> '' then
    for I := 0 to EditorPageControlLeft.PageCount - 1 do begin
      E := TEditor(EditorPageControlLeft.Pages[I]);
      if (E.FileName <> '') and SameFilePath(E.FileName, Path) then begin
        EditorPageControlLeft.ActivePage := E;
        EditorPageChanged(Self);
        Exit;
      end;
    end;
  E := TEditor.Create(EditorPageControlLeft);
  try
    if Path <> '' then E.OpenFile(Path);
    E.SetTheme(FDark);
    E.PageControl := EditorPageControlLeft;
    EditorPageControlLeft.ActivePage := E;
    ProjectView.Items.AddObject(nil, E.Caption, E);
  except
    E.Free;
    raise;
  end;
  EditorPageChanged(Self);
end;

procedure TMainForm.EditorPageChanged(Sender: TObject);
begin
  Caption := LAPIS + ' ' + LAPIS_VERSION;
  if Editor = nil then Exit;
  if Editor.FileName <> '' then Caption := Editor.FileName + ' - ' + Caption;
  if Editor.Text.CanFocus then Editor.Text.SetFocus;
end;

procedure TMainForm.ProjectViewDblClick(Sender: TObject);
begin
  if ProjectView.Selected = nil then Exit;
  EditorPageControlLeft.ActivePage := TEditor(ProjectView.Selected.Data);
  EditorPageChanged(Self);
end;

function TMainForm.SaveEditor(E: TEditor; SaveAs: Boolean): Boolean;
var Path: String; D: TSaveDialog; N: TTreeNode;
begin
  Result := False;
  Path := E.FileName;
  if SaveAs or (Path = '') then begin
    D := TSaveDialog.Create(Self);
    try
      D.Options := D.Options + [ofOverwritePrompt];
      D.DefaultExt := 'cpp';
      D.FileName := Path;
      if not D.Execute then Exit;
      Path := D.FileName;
    finally D.Free end;
  end;
  E.Save(Path);
  N := ProjectView.Items.FindNodeWithData(E);
  if Assigned(N) then N.Text := E.Caption;
  EditorPageChanged(Self);
  Result := True;
end;

function TMainForm.ConfirmClose(E: TEditor): Boolean;
begin
  Result := True;
  if E.Text.Modified then
    case MessageDlg('Save changes to ' + E.Caption + '?', mtConfirmation,
        [mbYes, mbNo, mbCancel], 0) of
      mrYes: Result := SaveEditor(E, False);
      mrNo: Result := True;
      else Result := False;
    end;
end;

procedure TMainForm.FormCloseQuery(Sender: TObject; var CanClose: Boolean);
var I: Integer;
begin
  CanClose := FBuild.Stage = bsIdle;
  if not CanClose then begin
    FBuild.Cancel;
    Statusbar.SimpleText := 'Stopping the active task. Close again when it finishes.';
    Exit;
  end;
  for I := 0 to EditorPageControlLeft.PageCount - 1 do
    if not ConfirmClose(TEditor(EditorPageControlLeft.Pages[I])) then begin
      CanClose := False;
      Exit;
    end;
end;

procedure TMainForm.FileAction(Sender: TObject);
var D: TOpenDialog; E: TEditor; N: TTreeNode;
begin
  E := Editor;
  case TComponent(Sender).Tag of
    0: OpenFile('');
    1: begin
      D := TOpenDialog.Create(Self);
      try
        D.Options := D.Options + [ofFileMustExist];
        if D.Execute then OpenFile(D.FileName);
      finally D.Free end;
    end;
    2, 3: if E <> nil then SaveEditor(E, TComponent(Sender).Tag = 3);
    4: if (E <> nil) and ConfirmClose(E) then begin
      N := ProjectView.Items.FindNodeWithData(E);
      N.Free;
      E.Free;
      EditorPageChanged(Self);
    end;
    5: Close;
  end;
end;

procedure TMainForm.EditAction(Sender: TObject);
begin
  if Editor = nil then Exit;
  case TComponent(Sender).Tag of
    0: Editor.Text.Undo;
    1: Editor.Text.Redo;
    2: Editor.Text.CutToClipboard;
    3: Editor.Text.CopyToClipboard;
    4: Editor.Text.PasteFromClipboard;
    5: Editor.Text.SelectAll;
  end;
end;

procedure TMainForm.ThemeAction(Sender: TObject);
var I: Integer;
begin
  FDark := TComponent(Sender).Tag = 1;
  for I := 0 to EditorPageControlLeft.PageCount - 1 do
    TEditor(EditorPageControlLeft.Pages[I]).SetTheme(FDark);
  if FDark then begin
    Color := $0029190F;
    Font.Color := $00EBDED6;
  end else begin
    Color := $00F7F2EF;
    Font.Color := clWindowText;
  end;
  CompilerBar.Color := Color;
  ProjectView.Color := Color;
  LogOutput.Color := Color;
  ProjectView.Font.Color := Font.Color;
  LogOutput.Font.Color := Font.Color;
end;

procedure TMainForm.ExecuteActionClick(Sender: TObject);
var Id, I: Integer; E: TEditor;
begin
  Id := TComponent(Sender).Tag;
  if Id = 5 then begin FBuild.Cancel; Exit end;
  if (FBuild.Stage <> bsIdle) or (Editor = nil) then Exit;
  I := cmbCompilers.ItemIndex;
  if I < 0 then begin LogLine('No compiler found. Check the Toolchains folder.'); Exit end;
  E := Editor;
  if (E.FileName = '') or E.Text.Modified then
    if not SaveEditor(E, False) then Exit;
  LogOutput.Clear;
  try
    FBuild.Start(TdevCompilerSet(cmbCompilers.Items.Objects[I]), E.FileName, TBuildAction(Id - 1));
    Statusbar.SimpleText := 'Running...';
  except
    on Err: Exception do begin
      LogLine(Err.Message);
      Statusbar.SimpleText := 'Failed';
    end;
  end;
end;

procedure TMainForm.LogLine(const S: String);
begin
  LogOutput.Lines.Add(S);
end;

procedure TMainForm.Finished(Code: DWORD; Cancelled: Boolean);
begin
  if Cancelled then Statusbar.SimpleText := 'Stopped'
  else Statusbar.SimpleText := 'Exit code ' + IntToStr(Code);
  LogLine(Statusbar.SimpleText);
end;

end.
