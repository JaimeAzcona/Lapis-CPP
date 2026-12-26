// SPDX-License-Identifier: GPL-2.0-or-later
unit LclPythonOptions;
{$mode delphi}{$H+}
interface
uses Classes, SysUtils, Forms, Controls, StdCtrls, Dialogs, PythonEnvironment;

// Hint: the project file's suggestion, offered only when nothing is chosen yet. It runs
// only when the user presses Check version or Use interpreter.
function ChooseInterpreter(var Settings: TPythonSettings; out Version: String; const Hint: String = ''): Boolean;
// Execute > Parameters for Python: arguments, working directory and child-only variables.
// Saves the per-root settings on OK.
function EditPythonRun(var Settings: TPythonSettings): Boolean;
// The working directory Run uses: the saved one (relative to the root) or the root.
function PythonWorkDir(const Settings: TPythonSettings): String;

implementation
uses LclPrompt;

type
  TInterpreterDialog = class(TForm)
  public
    Choice: TComboBox;
    Info: TLabel;
    Folder, Version: String;
    Busy: Boolean;
    Pending: TPythonSettings;
    procedure ImportClick(Sender: TObject);
    procedure ActionClick(Sender: TObject);
    procedure CloseCheck(Sender: TObject; var CanClose: Boolean);
    function RunJob(const Base, Root, Activity: String): String;
    procedure Build(const Settings: TPythonSettings; const Hint: String);
  end;

procedure TInterpreterDialog.Build(const Settings: TPythonSettings; const Hint: String);
  procedure Button(const Title: String; X, Y, W, Id: Integer);
  var B: TButton;
  begin
    B := TButton.Create(Self);
    B.Parent := Self;
    B.Caption := Title;
    B.SetBounds(X,Y,W,32);
    B.Tag := Id;
    if Id = 0 then begin B.Cancel := True; B.ModalResult := mrCancel end
    else B.OnClick := ActionClick;
    B.Default := Id = 1;
  end;
begin
  Pending := Settings;
  Folder := Settings.Root;
  Caption := 'Python Interpreter';
  Position := poOwnerFormCenter;
  BorderStyle := bsDialog;
  ClientWidth := 620;
  ClientHeight := 286;
  with TLabel.Create(Self) do begin
    Parent := Self;
    AutoSize := False;
    SetBounds(16,12,588,44);
    ShowAccelChar := False;
    WordWrap := True;
    Caption := 'Interpreter for ' + Folder;
  end;
  Choice := TComboBox.Create(Self);
  Choice.AccessibleName := 'Python interpreter';
  Choice.Parent := Self;
  Choice.SetBounds(16,60,482,28);
  PythonInterpreters(Folder, Choice.Items);
  Choice.Text := Settings.Executable;
  Button('Browse...',505,57,99,2);
  Info := TLabel.Create(Self);
  Info.Parent := Self;
  Info.AutoSize := False;
  Info.SetBounds(16,100,588,82);
  Info.WordWrap := True;
  Info.ShowAccelChar := False;
  Info.Caption := 'Select a trusted Python 3 executable. Check version runs it. Creating a virtual environment ' +
    'uses the selected interpreter, includes pip from its bundled copy (no network) and requires confirmation.';
  OnCloseQuery := CloseCheck;
  if not SelectedPythonUsable(Settings) and (Hint <> '') then begin
    if FileExists(Hint) then Choice.Text := Hint;
    Info.Caption := 'The project suggests this interpreter. It has not been run. Check version or ' +
      'Use interpreter runs it; only do so if you trust this folder.';
  end;
  Button('Check version',16,196,125,3);
  Button('Create .venv...',150,196,140,4);
  Button('Use interpreter',365,196,132,1);
  Button('Cancel',506,196,98,0);
  with TButton.Create(Self) do begin
    Parent := Self;
    Caption := 'Import previous run settings...';
    SetBounds(16,240,220,30);
    OnClick := ImportClick;
  end;
end;

procedure TInterpreterDialog.ImportClick(Sender: TObject);
var OldRoot, Args, WorkDir, Problem, Config, FileName: String;
  Titles, Paths: array of String; Search: TSearchRec; I, N: Integer;
begin
  Config := ExtractFileDir(ExtractFileDir(Pending.StateFile));
  if FindFirst(IncludeTrailingPathDelimiter(Config) + 'python\*.ini', faAnyFile, Search) = 0 then
  try
    repeat
      if (Search.Attr and faDirectory) <> 0 then Continue;
      FileName := IncludeTrailingPathDelimiter(Config) + 'python\' + Search.Name;
      if ReadPreviousPythonRunSettings(Config, FileName, Folder, OldRoot, Args, WorkDir, Problem) then begin
        N := Length(Titles);
        SetLength(Titles, N + 1);
        SetLength(Paths, N + 1);
        Titles[N] := OldRoot;
        Paths[N] := FileName;
      end;
    until FindNext(Search) <> 0;
  finally SysUtils.FindClose(Search) end;
  if Length(Titles) = 0 then begin
    MessageDlg('No other saved Python project settings were found.', mtInformation, [mbOK], 0);
    Exit;
  end;
  I := InputCombo('Previous Python settings', 'Select the previous project root.', Titles);
  if I < 0 then Exit;
  if not ReadPreviousPythonRunSettings(Config, Paths[I], Folder, OldRoot, Args, WorkDir, Problem) then begin
    MessageDlg(Problem, mtWarning, [mbOK], 0);
    Exit;
  end;
  if MessageDlg('Import run arguments and the project-relative working directory from:' + LineEnding +
    OldRoot + LineEnding + 'Arguments: ' + Args + LineEnding + 'Working directory: ' + WorkDir +
    LineEnding + Problem + LineEnding + 'The previous interpreter and environment variables will not be copied.',
    mtConfirmation, [mbYes, mbNo], 0, mbNo) <> mrYes then Exit;
  Pending.Args := Args;
  Pending.WorkDir := WorkDir;
  Info.Caption := 'Run settings staged. Use interpreter to save them, or Cancel to discard.';
end;

procedure TInterpreterDialog.ActionClick(Sender: TObject);
var Exe: String;
begin
  try
    if TButton(Sender).Tag = 2 then begin
      with TOpenDialog.Create(Self) do try
        Filter := 'Python interpreter (*.exe)|*.exe';
        Options := Options + [ofFileMustExist];
        if Execute then Choice.Text := FileName;
      finally Free end;
      Exit;
    end;
    Exe := Trim(Choice.Text);
    if (Length(Exe) >= 2) and (Exe[1] = '"') and (Exe[Length(Exe)] = '"') then
      Exe := Copy(Exe, 2, Length(Exe) - 2);
    if Exe = '' then begin
      Info.Caption := 'Choose a trusted Python 3 executable or use Browse to locate python.exe.';
      Choice.SetFocus;
      Exit;
    end;
    Choice.Text := Exe;
    if TButton(Sender).Tag = 4 then begin
      if MessageDlg('Create .venv in ' + Folder + ' using ' + Exe + '?', mtConfirmation,
        [mbYes,mbNo],0,mbNo) <> mrYes then Exit;
      Exe := RunJob(Exe, Folder, 'Creating .venv with pip in ' + Folder + '...');
      if Exe = '' then Exit;
      Choice.Text := Exe;
    end;
    // The check runs the selected program: on a worker, so a slow or hung
    // interpreter cannot freeze the IDE during its 3 s limit.
    Version := RunJob(Exe, '', 'Checking ' + Exe + '...');
    if Version = '' then Exit;
    Info.Caption := Version + '  ' + Exe;
    if TButton(Sender).Tag = 1 then ModalResult := mrOK;
  except on E: Exception do Info.Caption := E.Message end;
end;

procedure TInterpreterDialog.CloseCheck(Sender: TObject; var CanClose: Boolean);
begin
  CanClose := not Busy;
end;

// Creation can take a while (pip comes from the interpreter's own wheel), a version check
// up to 3 s. Keep the dialog painting and refuse to close it until the worker has finished.
// Returns '' after showing the error.
function TInterpreterDialog.RunJob(const Base, Root, Activity: String): String;
var Job: TEnvironmentJob; I: Integer;
begin
  Result := '';
  Busy := True;
  for I := 0 to ControlCount - 1 do Controls[I].Enabled := False;
  Info.Enabled := True;
  Info.Caption := Activity;
  Job := TEnvironmentJob.Create(Base, Root);
  try
    while not Job.Done do begin
      Application.ProcessMessages;
      Sleep(15);
    end;
    Job.WaitFor;
    if Job.Error <> '' then Info.Caption := Job.Error
    else Result := Job.Created;
  finally
    Job.Free;
    Busy := False;
    for I := 0 to ControlCount - 1 do Controls[I].Enabled := True;
  end;
end;

function ChooseInterpreter(var Settings: TPythonSettings; out Version: String; const Hint: String): Boolean;
var D: TInterpreterDialog;
begin
  D := TInterpreterDialog.CreateNew(Application.MainForm);
  try
    D.Build(Settings, Hint);
    Result := D.ShowModal = mrOK;
    if Result then begin
      D.Pending.Interpreter := Trim(D.Choice.Text);
      D.Pending.Save;
      Settings := D.Pending;
      Version := D.Version;
    end;
  finally D.Free end;
end;
function PythonWorkDir(const Settings: TPythonSettings): String;
begin
  Result := Settings.WorkDir;
  if Result = '' then Exit(Settings.Root);
  if ExtractFileDrive(Result) = '' then Result := IncludeTrailingPathDelimiter(Settings.Root) + Result;
  Result := ExpandFileName(Result);
end;

function EditPythonRun(var Settings: TPythonSettings): Boolean;
var F: TForm; Args, Dir: TEdit; Vars: TMemo; Ok, Cancel: TButton; S: String; Bad: Boolean;
  Pending: TPythonSettings;
  function Caption(const Text: String; Y: Integer): TLabel;
  begin
    Result := TLabel.Create(F);
    Result.Parent := F;
    Result.Caption := Text;
    Result.SetBounds(12, Y, 560, 20);
  end;
begin
  Result := False;
  F := TForm.CreateNew(Application.MainForm);
  try
    F.Caption := 'Python Run Parameters';
    F.Position := poOwnerFormCenter;
    F.BorderStyle := bsDialog;
    F.ClientWidth := 584;
    F.ClientHeight := 344;
    Caption('Arguments (a command line: quote values that contain spaces)', 10);
    Args := TEdit.Create(F);
    Args.AccessibleName := 'Program arguments';
    Args.Parent := F;
    Args.SetBounds(12, 32, 560, 26);
    Args.Text := Settings.Args;
    Caption('Working directory (leave blank to use the project folder)', 68);
    Dir := TEdit.Create(F);
    Dir.AccessibleName := 'Working directory';
    Dir.Hint := Settings.Root;
    Dir.ShowHint := True;
    Dir.Parent := F;
    Dir.SetBounds(12, 90, 560, 26);
    Dir.Text := Settings.WorkDir;
    Caption('Environment for the program only, one NAME=value per line', 126);
    Vars := TMemo.Create(F);
    Vars.AccessibleName := 'Environment variables';
    Vars.Parent := F;
    Vars.SetBounds(12, 148, 560, 140);
    Vars.ScrollBars := ssAutoBoth;
    Vars.WordWrap := False;
    for S in Settings.Env do Vars.Lines.Add(S);
    Ok := TButton.Create(F);
    Ok.Parent := F;
    Ok.Caption := 'OK';
    Ok.Default := True;
    Ok.ModalResult := mrOK;
    Ok.SetBounds(392, 302, 86, 30);
    Cancel := TButton.Create(F);
    Cancel.Parent := F;
    Cancel.Caption := 'Cancel';
    Cancel.Cancel := True;
    Cancel.ModalResult := mrCancel;
    Cancel.SetBounds(486, 302, 86, 30);
    repeat
      if F.ShowModal <> mrOK then Exit;
      Pending := Settings;
      Pending.WorkDir := Trim(Dir.Text);
      if not DirectoryExists(PythonWorkDir(Pending)) then begin
        MessageDlg('Select an existing working directory or clear it to use the project folder.', mtWarning, [mbOK], 0);
        F.ActiveControl := Dir;
        Dir.SelectAll;
        Bad := True;
        Continue;
      end;
      Bad := False;
      for S in Vars.Lines do
        if (Trim(S) <> '') and ((Pos('=', S) < 2) or (Trim(Copy(S, 1, Pos('=', S) - 1)) <> Copy(S, 1, Pos('=', S) - 1))) then begin
          MessageDlg('Use NAME=value for each variable. Check the names for extra spaces.', mtWarning, [mbOK], 0);
          F.ActiveControl := Vars;
          Bad := True;
          Break;
        end;
    until not Bad;
    Pending.Args := Trim(Args.Text);
    Pending.Env := nil;
    for S in Vars.Lines do
      if Trim(S) <> '' then Pending.Env := Pending.Env + [S];
    Pending.Save;
    Settings := Pending;
    Result := True;
  finally F.Free end;
end;
end.
