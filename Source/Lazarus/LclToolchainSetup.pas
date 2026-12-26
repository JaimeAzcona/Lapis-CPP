// SPDX-License-Identifier: GPL-2.0-or-later
unit LclToolchainSetup;

{$mode delphi}{$H+}

interface

uses Classes, StdCtrls, LclOptions, CompilerProfile;

// Append user sets after the bundled ones, preserving existing compiler indexes.
// The caller owns the objects. No custom executable is run at startup.
procedure RestoreToolchains(Items: TStrings; const SettingsFile: String);
function ShowToolchainSetup(Owner: TComponent; Compilers: TComboBox;
  const SettingsFile, PythonFolder: String; var Prefs: TPreferences;
  out Retired: TdevCompilerSet): Boolean;
function ResolveCompiler(Items: TStrings; const Key: String; LegacyIndex: Integer): Integer;
function NewToolchainKey: String;
// The caller retires the returned old instance after refreshing language sessions.
// A nil replacement removes a profile, never any files in the compiler folder.
function ChangeToolchain(Compilers: TComboBox; const SettingsFile, Key: String;
  Replacement: TdevCompilerSet; var Prefs: TPreferences): TdevCompilerSet;
procedure SelectCompiler(Compilers: TComboBox; const SettingsFile: String; var Prefs: TPreferences);
function SetupReport(Profile: TdevCompilerSet; const SettingsFile, PythonFolder: String;
  const Prefs: TPreferences): String;
function ExistingCompiler(Items: TStrings; const Exe: String): String;

implementation

uses Forms, Controls, SysUtils, StrUtils, Dialogs, ExtCtrls, IniFiles, LclPrompt,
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

function NewToolchainKey: String;
var Id: TGUID;
begin
  if CreateGUID(Id) <> 0 then raise Exception.Create('Cannot create a profile identity.');
  Result := 'user-' + LowerCase(StringReplace(Copy(GUIDToString(Id), 2, 36), '-', '', [rfReplaceAll]));
end;

function CustomKey(const Key: String): Boolean;
var I, N: Integer;
begin
  Result := False;
  if not StartsText('user-', Key) then Exit;
  if Length(Key) = 37 then begin
    for I := 6 to Length(Key) do if not (Key[I] in ['0'..'9','a'..'f','A'..'F']) then Exit;
    Exit(True);
  end;
  N := StrToIntDef(Copy(Key, 6, MaxInt), 0);
  Result := (N >= 1) and (N <= MaxUserSets) and SameText(Key, 'user-' + IntToStr(N));
end;

procedure CustomKeys(Ini: TCustomIniFile; Keys: TStrings);
const Prefix = 'CompilerSet ';
var Sections: TStringList; I: Integer; Key, Section: String;
begin
  // Keep the old numbered order for INIs that used only a compiler index.
  for I := 1 to MaxUserSets do begin
    Key := 'user-' + IntToStr(I);
    if Ini.SectionExists(Prefix + Key) then Keys.Add(Key);
  end;
  Sections := TStringList.Create;
  try
    Ini.ReadSections(Sections);
    for Section in Sections do begin
      if Keys.Count >= MaxUserSets then Break;
      if not StartsText(Prefix, Section) then Continue;
      Key := LowerCase(Copy(Section, Length(Prefix) + 1, MaxInt));
      if (Length(Key) = 37) and CustomKey(Key) and (Keys.IndexOf(Key) < 0) then Keys.Add(Key);
    end;
  finally Sections.Free end;
end;

function KeyIndex(Items: TStrings; const Key: String): Integer;
var I: Integer;
begin
  for I := 0 to Items.Count - 1 do
    if SameText(TdevCompilerSet(Items.Objects[I]).Key, Key) then Exit(I);
  Result := -1;
end;

function ResolveCompiler(Items: TStrings; const Key: String; LegacyIndex: Integer): Integer;
var I: Integer;
begin
  // Never substitute another custom executable for an unavailable profile.
  if Key <> '' then Result := KeyIndex(Items, Key)
  else if LegacyIndex = -1 then Exit(-1)
  else Result := LegacyIndex;
  if (Result >= 0) and (Result < Items.Count) and
     TdevCompilerSet(Items.Objects[Result]).Available then Exit;
  for I := 0 to Items.Count - 1 do
    with TdevCompilerSet(Items.Objects[I]) do if not Custom and Available then Exit(I);
  Result := -1;
end;

procedure SelectCompiler(Compilers: TComboBox; const SettingsFile: String; var Prefs: TPreferences);
var S: TdevCompilerSet;
begin
  try
    if (Compilers.ItemIndex < 0) or (Compilers.ItemIndex >= Compilers.Items.Count) then raise Exception.Create('Choose a compiler profile.');
    S := TdevCompilerSet(Compilers.Items.Objects[Compilers.ItemIndex]);
    if not S.Available then raise Exception.Create('Compiler missing. Use Tools > Toolchain Setup to replace it.');
    SaveCompilerSets(SettingsFile, [], Compilers.ItemIndex, S.Key);
    Prefs.Profile := Compilers.ItemIndex;
    Prefs.ProfileKey := S.Key;
  except
    Compilers.ItemIndex := ResolveCompiler(Compilers.Items, Prefs.ProfileKey, Prefs.Profile);
    raise;
  end;
end;

function ChangeToolchain(Compilers: TComboBox; const SettingsFile, Key: String;
  Replacement: TdevCompilerSet; var Prefs: TPreferences): TdevCompilerSet;
var Items: TStrings; Index, Active, I: Integer; ActiveKey: String; Keys: TStringList;
    Ini: TMemIniFile; S: TdevCompilerSet;
begin
  if not CustomKey(Key) then raise Exception.Create('Only custom profiles can be changed.');
  Items := Compilers.Items;
  Index := KeyIndex(Items, Key);
  Result := nil;
  if Index >= 0 then begin
    Result := TdevCompilerSet(Items.Objects[Index]);
    if not Result.Custom then raise Exception.Create('Cannot change a bundled compiler.');
  end;
  Keys := TStringList.Create;
  try
    Ini := TMemIniFile.Create(SettingsFile);
    try CustomKeys(Ini, Keys) finally Ini.Free end;
    if Keys.IndexOf(Key) < 0 then begin
      if (Replacement = nil) or (Index >= 0) then raise Exception.Create('Profile already removed.');
      if Keys.Count >= MaxUserSets then raise Exception.Create('Remove or replace a compiler first (32 custom sets maximum).');
    end;
  finally Keys.Free end;
  if Replacement <> nil then begin
    if not Replacement.Custom or not SameText(Replacement.Key, Key) or (Replacement = Result) then
      raise Exception.Create('Invalid replacement profile.');
    if (TargetArchitecture(Replacement.DumpMachine) = '') or not ValidVersion(Replacement.Version) then
      raise Exception.Create('Invalid compiler target or version.');
    Replacement.UpdatePrograms;
    if not Replacement.Available then raise Exception.Create('Damaged or unreadable compiler executable.');
    for I := 0 to Items.Count - 1 do
      if (I <> Index) and SameFileName(TdevCompilerSet(Items.Objects[I]).CC, Replacement.CC) then
        raise Exception.Create('This compiler is already configured.');
    Replacement.AddCompiler := Prefs.AddCompiler;
    Replacement.AddLinker := Prefs.AddLinker;
    Active := Index;
    if Active < 0 then Active := Items.Count;
    ActiveKey := Key;
    SaveCompilerSets(SettingsFile, [Replacement], Active, ActiveKey);
    if Index < 0 then Items.AddObject(Replacement.Name, Replacement)
    else begin
      Items[Index] := Replacement.Name;
      Items.Objects[Index] := Replacement;
    end;
  end else begin
    Active := Compilers.ItemIndex;
    if (Active >= 0) and ((Active >= Items.Count) or (Active = Index) or
       not TdevCompilerSet(Items.Objects[Active]).Available) then
      Active := ResolveCompiler(Items, '', -2);
    ActiveKey := '';
    if Active >= 0 then begin
      S := TdevCompilerSet(Items.Objects[Active]);
      ActiveKey := S.Key;
      if (Index >= 0) and (Index < Active) then Dec(Active);
    end;
    SaveCompilerSets(SettingsFile, [], Active, ActiveKey, LowerCase(Key));
    if Index >= 0 then Items.Delete(Index);
  end;
  Compilers.ItemIndex := Active;
  Prefs.Profile := Active;
  Prefs.ProfileKey := ActiveKey;
end;

procedure RestoreToolchains(Items: TStrings; const SettingsFile: String);
var Ini: TMemIniFile; Keys: TStringList; P: TdevCompilerSet;
    Key, Bin, Section, Errors, Base: String;
begin
  if not FileExists(SettingsFile) then Exit;
  Errors := '';
  Base := ExtractFilePath(ParamStr(0));
  Ini := TMemIniFile.Create(SettingsFile);
  Keys := TStringList.Create;
  try
    CustomKeys(Ini, Keys);
    for Key in Keys do begin
      Section := 'CompilerSet ' + Key;
      Bin := Ini.ReadString(Section, 'DetectedBin', '');
      if SameText(Copy(Bin, 1, 7), '%path%\') then Bin := Base + Copy(Bin, 8, MaxInt);
      P := nil;
      try
        try
          if not ToolPathAbsolute(Bin) then raise Exception.Create('Invalid binary directory. ' + Bin);
          P := TdevCompilerSet.CreateCustom(Bin, Key, Ini.ReadString(Section, 'DetectedTarget', ''),
            Ini.ReadString(Section, 'DetectedVersion', ''), Ini.ReadBool(Section, 'DetectedClang', False));
          if (TargetArchitecture(P.DumpMachine) = '') or not ValidVersion(P.Version) then
            raise Exception.Create('Missing or invalid compiler target or version.');
          P.ReadSettings(Ini, Section, Base);
          P.UpdatePrograms;
          if not P.Available then
            raise Exception.Create('Damaged or unreadable compiler executable.');
          if ExistingCompiler(Items, P.CC) <> '' then raise Exception.Create('Duplicate compiler.');
          Items.AddObject(P.Name, P);
          P := nil;
        except
          on E: Exception do Errors := Errors + Section + ' skipped. ' + E.Message + LineEnding;
        end;
      finally P.Free end;
    end;
  finally Keys.Free; Ini.Free end;
  if Errors <> '' then raise Exception.Create(Errors + 'Open Tools > Toolchain Setup to replace or remove unavailable profiles.');
end;

// Expose only the existing path resolver, never Ensure/Start or a client.
type TPyrightPaths = class(TPyright);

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
      Lines.Add(Profile.Name + '    ' + TargetArchitecture(Profile.DumpMachine) + '    ' + Profile.DumpMachine);
      if Profile.Custom then Lines.Add('Saved details. Check versions after moving or updating tools.')
      else Lines.Add('Bundled compiler.');
      Lines.Add('Edit flags and program names in Tools > Compiler Options.');
      FileStatus('C', Profile.CC, 'Check Tools > Compiler Options > Programs.');
      FileStatus('C++', Profile.CXX, 'Check Tools > Compiler Options > Programs.');
      FileStatus('Make', Profile.FindTool(Profile.MakeName), 'Needed for Makefile projects.');
      FileStatus('GDB', GdbPath(Profile), 'Set the debugger in Tools > Compiler Options > Programs.');
      FileStatus('Resource compiler', Profile.FindTool(Profile.WindresName), 'Needed for Windows resources.');
      Lines.Add('Debugging needs GNU GDB with MI support for the compiler target.');
      Lines.Add('A version check does not test linking or a live debugging session.');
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
    Picker: TComboBox;
    Keys: TStringList;
    Compilers: TComboBox;
    AddButton, ReplaceButton, RemoveButton, SelectButton, CheckButton, CloseButton: TButton;
    Poll: TTimer;
    Profile, Retired: TdevCompilerSet;
    SettingsFile, PythonFolder, NewBin, NewKey: String;
    NewClang: Boolean;
    CustomCount: Integer;
    Prefs: TPreferences;
    Job: TToolCheck;
    procedure Build;
    procedure Changed(Sender: TObject);
    procedure EnableControls;
    procedure SelectOrRemove(Sender: TObject);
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
var Ini: TMemIniFile; Saved: TStringList; Key: String; I: Integer; S: TdevCompilerSet;
  function Button(const S: String; X, W: Integer): TButton;
  begin
    Result := TButton.Create(Self);
    Result.Parent := Self;
    Result.Caption := S;
    Result.SetBounds(X, 420, W, 32);
    Result.Anchors := [akLeft, akBottom];
  end;
begin
  Caption := 'Toolchain Setup';
  Position := poOwnerFormCenter;
  ClientWidth := 720;
  ClientHeight := 466;
  Constraints.MinWidth := 730;
  Constraints.MinHeight := 280;
  OnCloseQuery := CloseCheck;
  Picker := TComboBox.Create(Self);
  Picker.Parent := Self;
  Picker.Style := csDropDownList;
  Picker.AccessibleName := 'Compiler profile';
  Picker.SetBounds(12, 12, 572, 26);
  Picker.Anchors := [akLeft, akTop, akRight];
  Keys := TStringList.Create;
  for I := 0 to Compilers.Items.Count - 1 do begin
    S := TdevCompilerSet(Compilers.Items.Objects[I]);
    Keys.Add(S.Key);
    if Compilers.ItemIndex = I then Picker.Items.AddObject(S.Name + ' (active)', S)
    else Picker.Items.AddObject(S.Name, S);
  end;
  Ini := TMemIniFile.Create(SettingsFile);
  Saved := TStringList.Create;
  try
    CustomKeys(Ini, Saved);
    CustomCount := Saved.Count;
    for Key in Saved do
      if Keys.IndexOf(Key) < 0 then begin
        Keys.Add(Key);
        Picker.Items.Add('Unavailable   ' + Key + '   ' + Ini.ReadString('CompilerSet ' + Key, 'DetectedBin', ''));
      end;
  finally Saved.Free; Ini.Free end;
  Picker.ItemIndex := Keys.IndexOf(Prefs.ProfileKey);
  if Picker.ItemIndex < 0 then Picker.ItemIndex := Compilers.ItemIndex;
  if (Picker.ItemIndex < 0) and (Keys.Count > 0) then Picker.ItemIndex := 0;
  Picker.OnChange := Changed;
  SelectButton := Button('&Use compiler', 596, 112);
  SelectButton.Top := 8;
  SelectButton.Anchors := [akRight, akTop];
  SelectButton.OnClick := SelectOrRemove;
  Report := TMemo.Create(Self);
  Report.Parent := Self;
  Report.AccessibleName := 'Toolchain status';
  Report.SetBounds(12, 52, 696, 356);
  Report.Anchors := [akLeft, akTop, akRight, akBottom];
  Report.ReadOnly := True;
  Report.ScrollBars := ssAutoVertical;
  AddButton := Button('&Add compiler...', 12, 134);
  AddButton.OnClick := Check;
  ReplaceButton := Button('&Replace...', 154, 112);
  ReplaceButton.OnClick := Check;
  RemoveButton := Button('Re&move...', 274, 106);
  RemoveButton.OnClick := SelectOrRemove;
  CheckButton := Button('Check &versions', 388, 142);
  CheckButton.OnClick := Check;
  CloseButton := Button('&Close', 608, 100);
  CloseButton.Anchors := [akRight, akBottom];
  CloseButton.ModalResult := mrCancel;
  CloseButton.Cancel := True;
  Poll := TTimer.Create(Self);
  Poll.Enabled := False;
  Poll.Interval := 50;
  Poll.OnTimer := Finish;
  Changed(nil);
end;

procedure TSetup.EnableControls;
begin
  Picker.Enabled := (Job = nil) and (Keys.Count > 0);
  SelectButton.Enabled := (Job = nil) and (Profile <> nil) and Profile.Available and
    (Picker.ItemIndex <> Compilers.ItemIndex);
  AddButton.Enabled := (Job = nil) and (CustomCount < MaxUserSets);
  ReplaceButton.Enabled := Picker.Enabled and (Picker.ItemIndex >= 0) and
    CustomKey(Keys[Picker.ItemIndex]);
  RemoveButton.Enabled := ReplaceButton.Enabled;
  CheckButton.Enabled := (Job = nil) and (Profile <> nil) and Profile.Available;
  CloseButton.Enabled := Job = nil;
end;

procedure TSetup.Changed(Sender: TObject);
begin
  Profile := nil;
  if Picker.ItemIndex >= 0 then Profile := TdevCompilerSet(Picker.Items.Objects[Picker.ItemIndex]);
  EnableControls;
  Report.Text := SetupReport(Profile, SettingsFile, PythonFolder, Prefs);
  if (Picker.ItemIndex >= 0) and ((Profile = nil) or not Profile.Available) then begin
    if ReplaceButton.Enabled then
      Report.Text := 'This profile is unavailable. Replace it with a trusted pair or remove its settings.' +
        LineEnding + Picker.Text + LineEnding + LineEnding + Report.Text
    else Report.Text := 'Restore the bundled files or add a trusted compiler.' + LineEnding + Report.Text;
  end;
  if CustomCount >= MaxUserSets then
    Report.Text := '32 custom profiles saved. Remove or replace one before adding another.' + LineEnding + Report.Text;
end;

procedure TSetup.SelectOrRemove(Sender: TObject);
begin
  if (Job <> nil) or (Picker.ItemIndex < 0) then Exit;
  try
    if Sender = RemoveButton then begin
      if MessageDlg('Remove this custom profile and its options?' + LineEnding + Picker.Text +
        LineEnding + 'Compiler files and projects are kept.', mtConfirmation,
        [mbYes, mbNo], 0, mbNo) <> mrYes then Exit;
      Retired := ChangeToolchain(Compilers, SettingsFile, Keys[Picker.ItemIndex], nil, Prefs);
    end else begin
      Compilers.ItemIndex := Picker.ItemIndex;
      SelectCompiler(Compilers, SettingsFile, Prefs);
    end;
    ModalResult := mrOK;
  except on E: Exception do MessageDlg(E.Message, mtError, [mbOK], 0) end;
end;

destructor TSetup.Destroy;
begin
  Job.Free;
  Keys.Free;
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
  if (Sender = AddButton) or (Sender = ReplaceButton) then begin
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
    Prompt := ExistingCompiler(Compilers.Items, CC);
    if (Prompt <> '') and not ((Sender = ReplaceButton) and (Profile <> nil) and
       SameFileName(Profile.CC, CC)) then begin
      MessageDlg('Already configured. Select ' + Prompt + ' on the compiler toolbar.',
        mtInformation, [mbOK], 0);
      Exit;
    end;
    if Sender = ReplaceButton then begin
      NewKey := Keys[Picker.ItemIndex];
      Prompt := 'Run these compilers and replace ' + Picker.Text + '?' + LineEnding +
        'This resets its programs, folders and flags and selects the new compiler.';
    end else begin
      NewKey := NewToolchainKey;
      Prompt := 'Run these compilers to check the target and version, then save and select this set?';
    end;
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
  try Job.Start except FreeAndNil(Job); raise end;
  Report.Text := 'Checking tool versions...';
  EnableControls;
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
    EnableControls;
  end;
end;

procedure TSetup.ApplyResult;
var P: TdevCompilerSet; Summary: String;
begin
  Summary := Job.Details;
  if (Job.Problem = '') and (NewBin = '') and (Profile <> nil) and
     ((Profile.DumpMachine <> Job.Target) or (Profile.Version <> Job.Release)) then begin
    if Profile.Custom then Summary := Summary + LineEnding + 'Saved details differ. Use Replace to refresh this profile.'
    else Summary := Summary + LineEnding + 'Details differ from the bundled compiler. Check Compiler Options.';
  end;
  if Job.Problem <> '' then Summary := 'Compiler check failed. ' + Job.Problem
  else if NewBin <> '' then begin
    P := TdevCompilerSet.CreateCustom(NewBin, NewKey, Job.Target, Job.Release, NewClang);
    try
      Retired := ChangeToolchain(Compilers, SettingsFile, NewKey, P, Prefs);
      Profile := P;
    except P.Free; raise end;
    ModalResult := mrOK;
    Exit;
  end;
  Report.Text := Summary + LineEnding + LineEnding +
    SetupReport(Profile, SettingsFile, PythonFolder, Prefs);
end;

function ShowToolchainSetup(Owner: TComponent; Compilers: TComboBox;
  const SettingsFile, PythonFolder: String; var Prefs: TPreferences;
  out Retired: TdevCompilerSet): Boolean;
var D: TSetup;
begin
  Retired := nil;
  D := TSetup.CreateNew(Owner);
  try
    D.SettingsFile := SettingsFile;
    D.PythonFolder := PythonFolder;
    D.Prefs := Prefs;
    D.Compilers := Compilers;
    D.Build;
    Result := D.ShowModal = mrOK;
    if Result then begin
      Retired := D.Retired;
      Prefs.Profile := D.Prefs.Profile;
      Prefs.ProfileKey := D.Prefs.ProfileKey;
    end;
  finally D.Free end;
end;

end.
