// SPDX-License-Identifier: GPL-2.0-or-later
unit LclToolchainSetup;

{$mode delphi}{$H+}

interface

uses Classes, StdCtrls, LclOptions, CompilerProfile;

// Append user sets after the bundled ones, preserving existing compiler indexes.
// The caller owns the objects. No custom executable is run at startup.
procedure RestoreToolchains(Items: TStrings; const SettingsFile: String);
function ShowToolchainSetup(Owner: TComponent; Compilers: TComboBox;
  const SettingsFile, PythonFolder: String; const Prefs: TPreferences): Boolean;
function SetupReport(Profile: TdevCompilerSet; const SettingsFile, PythonFolder: String;
  const Prefs: TPreferences): String;
function ExistingCompiler(Items: TStrings; const Exe: String): String;

implementation

uses Forms, Controls, SysUtils, Dialogs, ExtCtrls, IniFiles, LclPrompt,
  AppLayout, ToolchainProbe, LclCompilerSets, PythonEnvironment, PyrightSupport;

const MaxUserSets = 32;

function ExistingCompiler(Items: TStrings; const Exe: String): String;
var I: Integer; P: TdevCompilerSet;
begin
  for I := 0 to Items.Count - 1 do begin
    P := TdevCompilerSet(Items.Objects[I]);
    if SameFileName(P.CC, Exe) then Exit(P.Name);
  end;
  Result := '';
end;

function SetKey(Index: Integer): String;
begin
  Result := 'user-' + IntToStr(Index);
end;

function NewKey(const FileName: String): String;
var Ini: TMemIniFile; I: Integer;
begin
  Ini := TMemIniFile.Create(FileName);
  try
    for I := 1 to MaxUserSets do
      if not Ini.SectionExists('CompilerSet ' + SetKey(I)) then Exit(SetKey(I));
    raise Exception.Create('Too many custom compiler sets. Edit an existing set in Tools > Compiler Options.');
  finally Ini.Free end;
end;

procedure RestoreToolchains(Items: TStrings; const SettingsFile: String);
var Ini: TMemIniFile; I: Integer; P: TdevCompilerSet;
    Bin, Section, Errors, Base: String;
begin
  if not FileExists(SettingsFile) then Exit;
  Errors := '';
  Base := ExtractFilePath(ParamStr(0));
  Ini := TMemIniFile.Create(SettingsFile);
  try
    for I := 1 to MaxUserSets do begin
      Section := 'CompilerSet ' + SetKey(I);
      Bin := Ini.ReadString(Section, 'DetectedBin', '');
      if Bin = '' then Continue;
      if SameText(Copy(Bin, 1, 7), '%path%\') then Bin := Base + Copy(Bin, 8, MaxInt);
      P := nil;
      try
        try
          if ExtractFileDrive(Bin) = '' then raise Exception.Create('Invalid binary directory. ' + Bin);
          P := TdevCompilerSet.CreateCustom(Bin, SetKey(I), Ini.ReadString(Section, 'DetectedTarget', ''),
            Ini.ReadString(Section, 'DetectedVersion', ''), Ini.ReadBool(Section, 'DetectedClang', False));
          P.ReadSettings(Ini, Section, Base);
          try P.UpdatePrograms
          except
            // Match LoadCompilerSets: an invalid override can still be reset.
            P.DefaultSettings;
            P.UpdatePrograms;
          end;
          Items.AddObject(P.Name, P);
          P := nil;
        except
          on E: Exception do Errors := Errors + Section + ' skipped. ' + E.Message + LineEnding;
        end;
      finally P.Free end;
    end;
  finally Ini.Free end;
  if Errors <> '' then raise Exception.Create(Errors + 'Use Tools > Toolchain Setup to add a working compiler.');
end;

// Expose only the existing path resolver, never Ensure/Start or a client.
type TPyrightPaths = class(TPyright);

function GdbPath(P: TdevCompilerSet): String;
begin
  Result := P.FindTool(P.GdbName);
  if Result = '' then begin
    // Same fallback as TDebugController.Start.
    Result := ExpandFileName(P.BinDir[0] + '\..\..\winlibs-gcc\bin\gdb.exe');
    if not FileExists(Result) then Result := '';
  end;
end;

function SetupReport(Profile: TdevCompilerSet; const SettingsFile, PythonFolder: String;
  const Prefs: TPreferences): String;
var Lines: TStringList; Python: TPythonSettings; Paths: TPyrightPaths; S: String;
  procedure FileStatus(const Caption, Path, Hint: String);
  begin
    if FileExists(Path) and SameText(ExtractFileExt(Path), '.exe') then
      Lines.Add(Caption + ' found    ' + Path)
    else Lines.Add(Caption + ' missing. ' + Hint);
  end;
begin
  Lines := TStringList.Create;
  try
    if Profile = nil then begin
      Lines.Add('C and C++ build, run and debug require a compiler set.');
      Lines.Add('Choose gcc.exe or clang.exe from a trusted MinGW bin folder.');
    end else begin
      Lines.Add('Detected compiler    ' + Profile.Name + '    ' + Profile.DumpMachine);
      FileStatus('C', Profile.CC, 'Check Tools > Compiler Options > Programs.');
      FileStatus('C++', Profile.CXX, 'Check Tools > Compiler Options > Programs.');
      FileStatus('Make', Profile.FindTool(Profile.MakeName), 'Needed for Makefile projects.');
      FileStatus('GDB', GdbPath(Profile), 'Set the debugger in Tools > Compiler Options > Programs.');
      Lines.Add('Check versions to test these compilers and GDB. Try Execute > Compile & Run.');
    end;
    Lines.Add('');
    if PythonFolder = '' then Lines.Add('Python    Open a Python folder or save a script to select an interpreter.')
    else begin
      Python.Load(ExtractFileDir(SettingsFile), PythonFolder);
      if Python.Interpreter = '' then Lines.Add('Python    No interpreter selected for ' + PythonFolder)
      else if SelectedPythonUsable(Python) then Lines.Add('Python interpreter found    ' + Python.Executable)
      else Lines.Add('Python interpreter missing or invalid    ' + Python.Executable);
      Lines.Add('Use Tools > Python Interpreter to choose or test Python for this folder.');
    end;
    Lines.Add('');
    Lines.Add('Language servers    File checks only');
    if not Prefs.UseClangd then Lines.Add('clangd disabled in Environment Options.')
    else begin
      S := Prefs.ClangdPath;
      if S = '' then S := ToolchainDirectory + 'llvm-mingw\bin\clangd.exe';
      FileStatus('clangd', S, 'Select clangd.exe in Environment Options > Tools.');
    end;
    if not Prefs.UsePyright then Lines.Add('Pyright disabled in Editor Options > Python.')
    else begin
      Paths := TPyrightPaths.Create;
      try
        Paths.ServerPath := Prefs.NodePath;
        Paths.ScriptPath := Prefs.PyrightPath;
        S := Paths.FindServer;
        if S = '' then Lines.Add('Pyright unavailable. ' + Paths.Problem)
        else Lines.Add('Pyright files found    ' + S);
      finally Paths.Free end;
    end;
    Result := TrimRight(Lines.Text);
  finally Lines.Free end;
end;

type
  TToolCheck = class(TThread)
  public
    C, Cpp, Gdb, Target, Release, Problem, Details: String;
    procedure Execute; override;
  end;

  TSetup = class(TForm)
  public
    Report: TMemo;
    AddButton, CheckButton, CloseButton: TButton;
    Poll: TTimer;
    Sets: TStrings;
    Profile: TdevCompilerSet;
    SettingsFile, PythonFolder, NewBin: String;
    NewClang: Boolean;
    Prefs: TPreferences;
    Job: TToolCheck;
    procedure Build;
    procedure Check(Sender: TObject);
    procedure Finish(Sender: TObject);
    procedure ApplyResult;
    procedure CloseCheck(Sender: TObject; var CanClose: Boolean);
    destructor Destroy; override;
  end;

procedure TToolCheck.Execute;
begin
  try
    CheckCompilerPair(C, Cpp, Target, Release);
    Details := 'C and C++ report version ' + Release + ' for ' + Target + '.';
    if Gdb <> '' then
      try Details := Details + LineEnding + DebuggerVersion(Gdb)
      except on E: Exception do Details := Details + LineEnding + 'Debugger check failed. ' + E.Message end;
  except on E: Exception do Problem := E.Message end;
end;

procedure TSetup.Build;
  function Button(const S: String; X, W: Integer): TButton;
  begin
    Result := TButton.Create(Self);
    Result.Parent := Self;
    Result.Caption := S;
    Result.SetBounds(X, 380, W, 32);
    Result.Anchors := [akLeft, akBottom];
  end;
begin
  Caption := 'Toolchain Setup';
  Position := poOwnerFormCenter;
  ClientWidth := 660;
  ClientHeight := 426;
  Constraints.MinWidth := 480;
  Constraints.MinHeight := 280;
  OnCloseQuery := CloseCheck;
  Report := TMemo.Create(Self);
  Report.Parent := Self;
  Report.AccessibleName := 'Toolchain status';
  Report.SetBounds(12, 12, 636, 356);
  Report.Anchors := [akLeft, akTop, akRight, akBottom];
  Report.ReadOnly := True;
  Report.ScrollBars := ssAutoVertical;
  Report.Text := SetupReport(Profile, SettingsFile, PythonFolder, Prefs);
  AddButton := Button('&Add compiler...', 12, 154);
  AddButton.OnClick := Check;
  CheckButton := Button('Check &versions', 178, 152);
  CheckButton.OnClick := Check;
  CheckButton.Enabled := Profile <> nil;
  CloseButton := Button('&Close', 548, 100);
  CloseButton.Anchors := [akRight, akBottom];
  CloseButton.ModalResult := mrCancel;
  CloseButton.Cancel := True;
  Poll := TTimer.Create(Self);
  Poll.Enabled := False;
  Poll.Interval := 50;
  Poll.OnTimer := Finish;
end;

destructor TSetup.Destroy;
begin
  Job.Free;
  inherited;
end;

procedure TSetup.CloseCheck(Sender: TObject; var CanClose: Boolean);
begin
  CanClose := Job = nil;
end;

procedure TSetup.Check(Sender: TObject);
var D: TOpenDialog; CC, Cpp, Gdb, Prompt: String;
begin
  if Job <> nil then Exit;
  NewBin := '';
  Gdb := '';
  if Sender = AddButton then begin
    D := TOpenDialog.Create(Self);
    try
      D.Title := 'Select the C compiler in a trusted MinGW bin folder';
      D.Filter := 'C compilers (gcc.exe, clang.exe)|gcc.exe;clang.exe';
      D.Options := D.Options + [ofFileMustExist, ofNoChangeDir];
      if not D.Execute then Exit;
      CC := ExpandFileName(D.FileName);
    finally D.Free end;
    NewBin := ExtractFilePath(CC);
    NewClang := SameText(ExtractFileName(CC), 'clang.exe');
    if NewClang then Cpp := NewBin + 'clang++.exe'
    else if SameText(ExtractFileName(CC), 'gcc.exe') then Cpp := NewBin + 'g++.exe'
    else begin
      MessageDlg('Select gcc.exe or clang.exe.', mtError, [mbOK], 0);
      Exit;
    end;
    if not FileExists(Cpp) then begin
      MessageDlg('The matching C++ compiler is missing. ' + Cpp, mtError, [mbOK], 0);
      Exit;
    end;
    Prompt := ExistingCompiler(Sets, CC);
    if Prompt <> '' then begin
      MessageDlg('Already configured. Select ' + Prompt + ' on the compiler toolbar.',
        mtInformation, [mbOK], 0);
      Exit;
    end;
    Prompt := 'Run these compilers to check the target and version, then save and select this set?';
  end else begin
    CC := Profile.CC;
    Cpp := Profile.CXX;
    Gdb := GdbPath(Profile);
    Prompt := 'Run these tools to check their versions?';
  end;
  Prompt := Prompt + LineEnding + CC + LineEnding + Cpp;
  if Gdb <> '' then Prompt := Prompt + LineEnding + Gdb;
  if MessageDlg(Prompt + LineEnding + 'Only run tools you trust.', mtConfirmation,
      [mbYes, mbNo], 0, mbNo) <> mrYes then Exit;
  Job := TToolCheck.Create(True);
  Job.C := CC;
  Job.Cpp := Cpp;
  Job.Gdb := Gdb;
  Job.Start;
  Report.Text := 'Checking tool versions...';
  AddButton.Enabled := False;
  CheckButton.Enabled := False;
  CloseButton.Enabled := False;
  Poll.Enabled := True;
end;

procedure TSetup.Finish(Sender: TObject);
begin
  if (Job = nil) or not Job.Finished then Exit;
  Poll.Enabled := False;
  try
    try
      Job.WaitFor;
      ApplyResult;
    except
      on E: Exception do begin
        Report.Text := 'Could not complete toolchain setup. Check the program paths and write access to ' +
          SettingsFile + LineEnding + E.Message;
        MessageDlg(Report.Text, mtError, [mbOK], 0);
      end;
    end;
  finally
    FreeAndNil(Job);
    AddButton.Enabled := True;
    CheckButton.Enabled := Profile <> nil;
    CloseButton.Enabled := True;
  end;
end;

procedure TSetup.ApplyResult;
var P: TdevCompilerSet; Summary: String;
begin
  Summary := Job.Details;
  if Job.Problem <> '' then Summary := 'Compiler check failed. ' + Job.Problem
  else if NewBin <> '' then begin
    P := TdevCompilerSet.CreateCustom(NewBin, NewKey(SettingsFile), Job.Target, Job.Release, NewClang);
    try
      P.UpdatePrograms;
      SaveCompilerSets(SettingsFile, [P]);
      Profile := P;
    except P.Free; raise end;
    ModalResult := mrOK;
    Exit;
  end;
  Report.Text := Summary + LineEnding + LineEnding +
    SetupReport(Profile, SettingsFile, PythonFolder, Prefs);
end;

function ShowToolchainSetup(Owner: TComponent; Compilers: TComboBox;
  const SettingsFile, PythonFolder: String; const Prefs: TPreferences): Boolean;
var D: TSetup;
begin
  D := TSetup.CreateNew(Owner);
  try
    D.SettingsFile := SettingsFile;
    D.PythonFolder := PythonFolder;
    D.Prefs := Prefs;
    D.Sets := Compilers.Items;
    if Compilers.ItemIndex >= 0 then
      D.Profile := TdevCompilerSet(Compilers.Items.Objects[Compilers.ItemIndex]);
    D.Build;
    Result := D.ShowModal = mrOK;
    if Result then Compilers.ItemIndex := Compilers.Items.AddObject(D.Profile.Name, D.Profile);
  finally D.Free end;
end;

end.
