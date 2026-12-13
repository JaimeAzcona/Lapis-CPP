// SPDX-License-Identifier: GPL-2.0-or-later
// LCL port of the main.dfm document, compiler and log controls.
// Based on Dev-C++ (c) 2004 Bloodshed Software and Lapis++.
unit LclMain;

{$mode delphi}{$H+}

interface

uses Classes, SysUtils, Forms, Controls, ComCtrls, ExtCtrls, StdCtrls, Menus,
  Graphics, Dialogs, LclTheme, LclEditor, LclBuild, CompilerProfile, LclLanguage, DevProject, LclFind, LclGit, LclDebug, LclOptions, LclMessages;

type
  TMainForm = class(TForm)
    LanguageStatus: TLabel;
    FindSheet: TTabSheet;
    FindOutput: TListBox;
    Statusbar: TLapisStatusBar;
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
    FProject: TDevProject;
    FFind: TFindFiles;
    FGit: TGitTab;
    FDebug: TDebugController;
    FBuild: TBuild;
    FMessages: TBuildMessages;
    FLanguage: TLanguageActions;
    FPrefs: TPreferences;
    FSettings: String;
    FFormatOnSave: TMenuItem;
    procedure RestoreSession(Sender: TObject);
    procedure GoLine(Sender: TObject);
    procedure RefreshTree;
    procedure ProjectAction(Sender: TObject);
    procedure OptionsAction(Sender: TObject);
    procedure ApplySettings;
    procedure ApplyTheme;
    procedure StyleEditor(E: TEditor);
    procedure FormVisible(Sender: TObject; Form: TCustomForm);
    procedure FormatAction(Sender: TObject);
    procedure ProfileChanged(Sender: TObject);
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
    property Language: TLanguageActions read FLanguage;
    property Project: TDevProject read FProject;
    function Editor: TEditor;
    function FindEditor(const Path: String): TEditor;
    procedure OpenFile(const Path: String);
    procedure SaveAssemblySyntax(UseATT: Boolean);
  end;

var MainForm: TMainForm;

implementation

{$R *.lfm}

uses SynEdit, SynEditTypes, Version, CMakeSupport, LCLProc, FormatSupport, Recovery, LclProjectOptions, PackagesFrm;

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
  Category('&Search');
  Item('Find in Files...', 'Ctrl+Shift+F', 0, FFind.Execute);
  Item('Stop Search', '', 1, FFind.Execute);
  Item('Go to Line...', 'Ctrl+G', 0, GoLine);
  Item('Goto Implementation', 'Shift+F12', 0, FLanguage.Execute);
  Item('Goto Declaration', 'Ctrl+Shift+F12', 1, FLanguage.Execute);
  Item('Code Completion', 'Ctrl+Space', 2, FLanguage.Execute);
  Item('Signature Help', 'Ctrl+Shift+Space', 3, FLanguage.Execute);
  Item('Find References', 'Shift+F6', 4, FLanguage.Execute);
  Item('Rename Symbol...', 'Ctrl+Shift+R', 5, FLanguage.Execute);
  Item('Diagnostics', '', 6, FLanguage.Execute);
  Category('&View');
  Item('Lapis++ Light', '', 0, ThemeAction);
  Item('Lapis++ Dark', '', 1, ThemeAction);
  Category('F&ormat');
  Item('Format Current File', 'Ctrl+Shift+I', 0, FormatAction);
  Item('Format on Save', '', 1, FormatAction);
  FFormatOnSave := Group.Items[1];
  Item('Format Options...', '', 1, OptionsAction);
  Category('&Project');
  Item('Project Options...', 'Alt+P', 0, ProjectAction);
  Item('Packages...', '', 1, ProjectAction);
  Category('&Tools');
  Item('Environment Options...', '', 0, OptionsAction);
  Item('Editor Options...', '', 2, OptionsAction);
  Category('E&xecute');
  Item('&Compile', 'F9', 1, ExecuteActionClick);
  Item('&Run', 'F10', 2, ExecuteActionClick);
  Item('Compile && Run', 'F11', 3, ExecuteActionClick);
  Item('R&ebuild All', 'F12', 4, ExecuteActionClick);
  Item('&Abort Compilation', 'Ctrl+F2', 5, ExecuteActionClick);
  Category('&Debug');
  Item('Start Debugging', 'F5', 6, ExecuteActionClick);
  Item('Toggle Breakpoint', 'F4', 1, FDebug.Execute);
  Item('Stop Debugging', 'Shift+F5', 2, FDebug.Execute);
  Item('Continue', 'F6', 3, FDebug.Execute);
  Item('Next Line', 'F7', 4, FDebug.Execute);
  Item('Step Into', 'F8', 5, FDebug.Execute);
  Item('Step Out', 'Shift+F8', 6, FDebug.Execute);
  Item('Run to Cursor', 'Shift+F4', 7, FDebug.Execute);
  Item('Evaluate...', 'Ctrl+F5', 8, FDebug.Execute);
  Item('Add Watch...', '', 9, FDebug.Execute);
  Item('Remove Watch', '', 10, FDebug.Execute);
  Item('CPU Information', '', 11, FDebug.Execute);
  Item('Next Instruction', '', 12, FDebug.Execute);
  Item('Step Instruction', '', 13, FDebug.Execute);
  Item('GDB Command', 'Ctrl+L', 14, FDebug.Execute);
  Category('&Git');
  Item('Refresh', '', 0, FGit.Execute);
  Item('Stage', '', 1, FGit.Execute);
  Item('Unstage', '', 2, FGit.Execute);
  Item('Diff', '', 3, FGit.Execute);
  Item('Discard...', '', 4, FGit.Execute);
  Item('Commit', '', 5, FGit.Execute);
  Item('History', '', 6, FGit.Execute);
  Item('Branches', '', 7, FGit.Execute);
  Item('New Branch...', '', 8, FGit.Execute);
  Item('Switch Branch...', '', 9, FGit.Execute);
  Item('Delete Branch...', '', 10, FGit.Execute);
  Item('Merge...', '', 11, FGit.Execute);
  Item('Remotes', '', 12, FGit.Execute);
  Item('Stashes', '', 13, FGit.Execute);
  Item('Stash Changes...', '', 14, FGit.Execute);
  Item('Show Stash...', '', 15, FGit.Execute);
  Item('Apply Stash...', '', 16, FGit.Execute);
  Item('Drop Stash...', '', 17, FGit.Execute);
  Item('Fetch...', '', 18, FGit.Execute);
  Item('Pull...', '', 19, FGit.Execute);
  Item('Push...', '', 20, FGit.Execute);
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
  Tools := ExtractFilePath(ParamStr(0)) + 'Toolchains\';
  if not DirectoryExists(Tools) then Tools := ExpandFileName(ExtractFilePath(ParamStr(0)) + '..\..\toolchains\');
  FMessages := TBuildMessages.Create(MessageControl);
  FBuild := TBuild.Create(Tools, LogLine, Finished);
  Detect('winlibs-gcc', False);
  Detect('llvm-mingw', True);
  RecoveryConfig := ExtractFilePath(ParamStr(0)) + 'config-lazarus';
  for I := 1 to ParamCount - 1 do
    if ParamStr(I) = '-c' then RecoveryConfig := ExpandFileName(ParamStr(I+1));
  FSettings := IncludeTrailingPathDelimiter(RecoveryConfig) + 'devcpp.ini';
  FPrefs.Read(FSettings);
  if not FileExists(FSettings) then FPrefs.Save(FSettings);
  Screen.AddHandlerFormVisibleChanged(FormVisible);
  if cmbCompilers.Items.Count > 0 then begin
    if (FPrefs.Profile < 0) or (FPrefs.Profile >= cmbCompilers.Items.Count) then FPrefs.Profile := 0;
    cmbCompilers.ItemIndex := FPrefs.Profile;
  end;
  FLanguage := TLanguageActions.Create(Tools, nil);
  ProfileChanged(Self);
  cmbCompilers.OnChange := ProfileChanged;
  FFind := TFindFiles.Create;
  FDebug := TDebugController.Create(LeftPageControl, MessageControl);
  FDebug.UseATTSyntax := FPrefs.UseATTSyntax;
  FGit := TGitTab.Create(LeftPageControl, MessageControl);
  CreateMenus;
  Statusbar.Top := ClientHeight;
  ApplySettings;
  if Assigned(EditorRecovery) then OnShow := RestoreSession;
  I := 1;
  while I <= ParamCount do begin
    if ParamStr(I) = '-c' then Inc(I)
    else if FileExists(ParamStr(I)) then OpenFile(ParamStr(I));
    Inc(I);
  end;
  if Editor = nil then OpenFile('');
end;

procedure TMainForm.ApplySettings;
begin
  FBuild.CaptureOutput := FPrefs.CaptureOutput;
  FBuild.ConsolePause := FPrefs.ConsolePause;
  FBuild.UseCMake := FPrefs.UseCMake;
  FBuild.CMakePath := FPrefs.CMakePath;
  FBuild.VcpkgPath := FPrefs.VcpkgPath;
  FFormatOnSave.Checked := FPrefs.FormatOnSave;
  DefaultFormatStyle := FPrefs.Command;
  FLanguage.Configure(FPrefs.UseClangd, FPrefs.UseCMake, FPrefs.ClangdPath);
  ApplyTheme;
  if Assigned(EditorRecovery) then EditorRecovery.SetInterval(FPrefs.Recovery)
  else if FPrefs.Recovery > 0 then EditorRecovery := TRecovery.Create(FPrefs.Recovery);
end;

procedure TMainForm.ProjectAction(Sender: TObject);
var D: TProjectDialog; I: Integer;
begin
  if not Assigned(FProject) then begin
    Statusbar.SimpleText := 'Open a .dev project first.';
    Exit;
  end;
  if (FBuild.Stage <> bsIdle) or FDebug.Running then begin
    Statusbar.SimpleText := 'Wait until building and debugging finish.';
    Exit;
  end;
  I := cmbCompilers.ItemIndex;
  if I < 0 then raise Exception.Create('No compiler profile available.');
  if TComponent(Sender).Tag = 1 then begin
    if ShowPackageManager(FProject, TdevCompilerSet(cmbCompilers.Items.Objects[I]), FBuild.VcpkgRoot) then
      FLanguage.Server.SettingsChanged;
    Exit;
  end;
  D := TProjectDialog.CreateFor(FProject, TdevCompilerSet(cmbCompilers.Items.Objects[I]));
  try
    if D.ShowModal = mrOK then Statusbar.SimpleText := 'Project options saved. Compile to refresh the database.';
  finally D.Free end;
end;

procedure TMainForm.OptionsAction(Sender: TObject);
var D: TOptionsDialog; Value: TPreferences;
begin
  Value := FPrefs;
  D := TOptionsDialog.Create(Self);
  try
    if not D.Edit(Value, TComponent(Sender).Tag) then Exit;
    Value.Save(FSettings);
    FPrefs := Value;
    ApplySettings;
  finally D.Free end;
end;

procedure TMainForm.RestoreSession(Sender: TObject);
begin
  OnShow := nil;
  if Assigned(EditorRecovery) then EditorRecovery.OfferRestore;
end;

procedure TMainForm.FormDestroy(Sender: TObject);
var I: Integer;
begin
  Screen.RemoveHandlerFormVisibleChanged(FormVisible);
  FreeAndNil(EditorRecovery);
  FreeAndNil(FDebug);
  FreeAndNil(FGit);
  FreeAndNil(FFind);
  FreeAndNil(FLanguage);
  FMessages.Free;
  FBuild.Free;
  FProject.Free;
  for I := 0 to cmbCompilers.Items.Count - 1 do cmbCompilers.Items.Objects[I].Free;
end;

function TMainForm.Editor: TEditor;
begin
  Result := TEditor(EditorPageControlLeft.ActivePage);
end;

procedure TMainForm.SaveAssemblySyntax(UseATT: Boolean);
begin
  if FPrefs.UseATTSyntax = UseATT then Exit;
  FPrefs.UseATTSyntax := UseATT;
  FPrefs.Save(FSettings);
end;

procedure TMainForm.ProfileChanged(Sender: TObject);
begin
  if cmbCompilers.ItemIndex < 0 then Exit;
  if Sender = cmbCompilers then begin
    FPrefs.Profile := cmbCompilers.ItemIndex;
    FPrefs.Save(FSettings);
  end;
  FLanguage.Server.Profile := TdevCompilerSet(cmbCompilers.Items.Objects[cmbCompilers.ItemIndex]);
  FLanguage.Server.SettingsChanged;
end;

function TMainForm.FindEditor(const Path: String): TEditor;
var I: Integer; E: TEditor;
begin
  Result := nil;
  if Path = '' then Exit;
  for I := 0 to EditorPageControlLeft.PageCount - 1 do begin
    E := TEditor(EditorPageControlLeft.Pages[I]);
    if (E.FileName <> '') and SameFilePath(E.FileName, Path) then Exit(E);
  end;
end;

procedure TMainForm.OpenFile(const Path: String);
var E: TEditor; Project: TDevProject;
begin
  if SameText(ExtractFileExt(Path), '.dev') then begin
    if FBuild.Stage <> bsIdle then raise Exception.Create('Wait for the current task to finish.');
    Project := TDevProject.Create(Path);
    try
      OpenFile(Project.Source);
    except Project.Free; raise end;
    FProject.Free;
    FProject := Project;
    FLanguage.Server.ProjectDir := Project.Root;
    FLanguage.Server.SettingsChanged;
    LeftProjectSheet.Caption := ExtractFileName(Path);
    RefreshTree;
    Exit;
  end;
  E := FindEditor(Path);
  if Assigned(E) then begin
    EditorPageControlLeft.ActivePage := E;
    EditorPageChanged(Self);
    Exit;
  end;
  E := TEditor.Create(EditorPageControlLeft);
  try
    if Path <> '' then E.OpenFile(Path);
    StyleEditor(E);
    E.PageControl := EditorPageControlLeft;
    EditorPageControlLeft.ActivePage := E;
    FDebug.Bind(E);
    FLanguage.Attach(E);
    RefreshTree;
  except
    E.Free;
    raise;
  end;
  EditorPageChanged(Self);
end;

procedure TMainForm.EditorPageChanged(Sender: TObject);
begin
  if Assigned(FGit) then FGit.RefreshIfVisible;
  if Assigned(FLanguage) then begin
    FLanguage.Dismiss(nil);
    FLanguage.Refresh;
  end;
  Caption := LAPIS + ' ' + LAPIS_VERSION;
  if Editor = nil then Exit;
  if Editor.FileName <> '' then Caption := Editor.FileName + ' - ' + Caption;
  if Showing and Editor.Text.CanFocus then Editor.Text.SetFocus;
end;

procedure TMainForm.GoLine(Sender: TObject);
var S: String; N: Integer;
begin
  if Editor = nil then Exit;
  S := IntToStr(Editor.Text.CaretY);
  if not InputQuery('Go to Line', 'Line number', S) then Exit;
  N := StrToIntDef(S, 0);
  if not Editor.SetLspCaret(N - 1, 0) then
    Statusbar.SimpleText := 'Line number outside this file.';
end;

procedure TMainForm.RefreshTree;
var I: Integer; E: TEditor; Path: String;
begin
  ProjectView.Items.BeginUpdate;
  try
    ProjectView.Items.Clear;
    if Assigned(FProject) then
      for Path in FProject.UnitFiles do
        ProjectView.Items.Add(nil, ExtractRelativePath(IncludeTrailingPathDelimiter(FProject.Root), Path));
    for I := 0 to EditorPageControlLeft.PageCount - 1 do begin
      E := TEditor(EditorPageControlLeft.Pages[I]);
      if not Assigned(FProject) or not FProject.HasFile(E.FileName) then
        ProjectView.Items.AddObject(nil, E.Caption, E);
    end;
  finally ProjectView.Items.EndUpdate end;
end;

procedure TMainForm.ProjectViewDblClick(Sender: TObject);
begin
  if ProjectView.Selected = nil then Exit;
  if ProjectView.Selected.Data = nil then begin
    OpenFile(FProject.UnitFiles[ProjectView.Selected.Index]);
    Exit;
  end;
  EditorPageControlLeft.ActivePage := TEditor(ProjectView.Selected.Data);
  EditorPageChanged(Self);
end;

function TMainForm.SaveEditor(E: TEditor; SaveAs: Boolean): Boolean;
var Path, OldPath, Err: String; D: TSaveDialog;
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
  OldPath := E.FileName;
  if SameFilePath(Path, OldPath) and E.ChangedOnDisk and
    (MessageDlg('This file changed or was removed on disk. Overwrite it?' + LineEnding +
      Path, mtWarning, [mbYes, mbNo], 0, mbNo) <> mrYes) then Exit;
  if Assigned(FindEditor(Path)) and (FindEditor(Path) <> E) then
    raise Exception.Create('This file is already open in another tab.');
  if FFormatOnSave.Checked and SameText(Path, OldPath) and
     not ClangFormatEditor(E, Err) then begin
    MessageDlg(Err, mtWarning, [mbOK], 0);
    Exit;
  end;
  E.Save(Path);
  if Assigned(EditorRecovery) then EditorRecovery.Forget(E);
  if (OldPath <> '') and not SameFilePath(OldPath, Path) then FLanguage.Server.DocumentClosed(OldPath);
  if FPrefs.UseClangd then FLanguage.Server.DocumentSaved(E.FileName);
  RefreshTree;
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
  if FGit.Running then begin
    Statusbar.SimpleText := 'Wait for Git to finish before closing.';
    CanClose := False;
    Exit;
  end;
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
  if Assigned(EditorRecovery) then EditorRecovery.Finish;
end;

procedure TMainForm.FileAction(Sender: TObject);
var D: TOpenDialog; E: TEditor;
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
      if Assigned(EditorRecovery) then EditorRecovery.Forget(E);
      FLanguage.Server.DocumentClosed(E.FileName);
      E.Free;
      RefreshTree;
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

procedure TMainForm.FormatAction(Sender: TObject);
var Err: String;
begin
  if Sender = FFormatOnSave then begin
    FPrefs.FormatOnSave := not FFormatOnSave.Checked;
    FPrefs.Save(FSettings);
    FFormatOnSave.Checked := FPrefs.FormatOnSave;
    Exit;
  end;
  if (Editor <> nil) and not ClangFormatEditor(Editor, Err) then
    MessageDlg(Err, mtWarning, [mbOK], 0);
end;

procedure TMainForm.ThemeAction(Sender: TObject);
begin
  FPrefs.SystemStyle := False;
  FPrefs.Dark := TComponent(Sender).Tag = 1;
  FPrefs.Scheme := 14 + Ord(FPrefs.Dark);
  FPrefs.Save(FSettings);
  ApplyTheme;
end;

procedure TMainForm.StyleEditor(E: TEditor);
begin
  E.SetScheme(FPrefs.Scheme);
  E.Text.Font.Name := FPrefs.EditorFont;
  E.Text.Font.Size := FPrefs.EditorSize;
  E.Text.TabWidth := FPrefs.EditorTab;
  E.Text.RightEdge := FPrefs.Ruler;
  if FPrefs.AutoIndent then E.Text.Options := E.Text.Options + [eoAutoIndent]
  else E.Text.Options := E.Text.Options - [eoAutoIndent];
  if FPrefs.Spaces then E.Text.Options := E.Text.Options + [eoTabsToSpaces]
  else E.Text.Options := E.Text.Options - [eoTabsToSpaces];
end;

procedure TMainForm.FormVisible(Sender: TObject; Form: TCustomForm);
begin
  if Form.Visible then ThemeControls(Form, FPrefs.InterfaceStyle);
end;

procedure TMainForm.ApplyTheme;
var I: Integer;
begin
  for I := 0 to EditorPageControlLeft.PageCount - 1 do
    StyleEditor(TEditor(EditorPageControlLeft.Pages[I]));
  ThemeControls(Self, FPrefs.InterfaceStyle);
  for I := 0 to Screen.CustomFormCount - 1 do
    if Screen.CustomForms[I] <> Self then FormVisible(Self, Screen.CustomForms[I]);
end;

procedure TMainForm.ExecuteActionClick(Sender: TObject);
var Id, I, J: Integer; E, Other: TEditor; Project: TDevProject;
begin
  Id := TComponent(Sender).Tag;
  if Id = 5 then begin FBuild.Cancel; Exit end;
  if Id = 6 then Id := Ord(baDebug) + 1;
  if FDebug.Running then begin Statusbar.SimpleText := 'Stop debugging before rebuilding.'; Exit end;
  if (FBuild.Stage <> bsIdle) or (Editor = nil) then Exit;
  I := cmbCompilers.ItemIndex;
  if I < 0 then begin LogLine('No compiler found. Check the Toolchains folder.'); Exit end;
  E := Editor;
  if (E.FileName = '') or E.Text.Modified then
    if not SaveEditor(E, False) then Exit;
  Project := nil;
  if Assigned(FProject) and FProject.HasFile(E.FileName) then begin
    Project := FProject;
    for J := 0 to EditorPageControlLeft.PageCount - 1 do begin
      Other := TEditor(EditorPageControlLeft.Pages[J]);
      if Other.Text.Modified and Project.HasFile(Other.FileName) and not SaveEditor(Other, False) then Exit;
    end;
  end;
  MessageControl.ActivePage := LogSheet;
  FMessages.Clear;
  LogOutput.Clear;
  try
    if FLanguage.Server.Profile <> cmbCompilers.Items.Objects[I] then ProfileChanged(Self);
    FBuild.Start(TdevCompilerSet(cmbCompilers.Items.Objects[I]), E.FileName, TBuildAction(Id - 1), Project);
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
  if FBuild.Stage in [bsInstall, bsProject, bsConfigure, bsCompile] then
    FMessages.Parse(S, FBuild.WorkDir, FBuild.Stage = bsInstall);
end;

procedure TMainForm.Finished(Code: DWORD; Cancelled: Boolean);
var Args: String;
begin
  if Cancelled then Statusbar.SimpleText := 'Stopped'
  else Statusbar.SimpleText := 'Exit code ' + IntToStr(Code);
  LogLine(Statusbar.SimpleText);
  if FBuild.LastStage <> bsRun then FMessages.Finish(Code, Cancelled);
  if (Code = 0) and not Cancelled then begin
    FLanguage.Server.SettingsChanged;
    if FBuild.Action = baDebug then begin
      Args := '';
      if Assigned(FBuild.Project) then Args := FBuild.Project.Options.CmdLineArgs;
      try
        FDebug.Start(FBuild.Profile, FBuild.Target, FBuild.WorkDir, Args);
      except on E: Exception do begin
        MessageControl.ActivePage := LogSheet;
        LogLine(E.Message);
      end end;
    end;
  end;
end;

end.
