// SPDX-License-Identifier: GPL-2.0-or-later
program ToolchainSetupTests;
{$mode delphi}{$H+}

uses Interfaces, Forms, Classes, SysUtils, Windows, IniFiles, Controls, StdCtrls,
  CompilerProfile, LclCompilerSets, LclOptions, LclToolchainSetup, ToolchainProbe,
  PythonEnvironment, FpcFiles;

var Checks: Integer;

procedure Check(Condition: Boolean; const What: String);
begin
  if not Condition then raise Exception.Create('FAIL ' + What);
  Inc(Checks);
end;

procedure ProbeFixture;
var Name: String;
begin
  Name := ExtractFileName(ParamStr(0));
  if SameText(Name, 'slow.exe') then Sleep(8000);
  if SameText(Name, 'clang.exe') or SameText(Name, 'clang++.exe') then
    TFile.WriteAllText(ExtractFilePath(ParamStr(0)) + 'unexpected-probe.txt', 'called');
  if ParamStr(1) = '-dumpmachine' then begin
    if SameText(Name, 'wrong.exe') then WriteLn('x86_64-linux-gnu')
    else if SameText(Name, 'other.exe') then WriteLn('i686-w64-mingw32')
    else WriteLn('x86_64-w64-mingw32');
    Halt(0);
  end;
  if ParamStr(1) = '-dumpversion' then begin
    if SameText(Name, 'stale.exe') then WriteLn('13') else WriteLn('14');
    Halt(0)
  end;
  if ParamStr(1) = '--version' then begin
    if SameText(Name, 'different.exe') then WriteLn('clang version 14')
    else WriteLn('Copyright Free Software Foundation');
    Halt(0);
  end;
  if ParamStr(1) = '--nx' then begin
    if SameText(Name, 'gdb.exe') and (ParamStr(2) = '--version') then WriteLn('GNU gdb 15')
    else WriteLn('Other program');
    Halt(0);
  end;
end;

type
  TVisitor = class
    Seen, Recovery: Boolean;
    procedure Visit(Data: PtrInt);
    procedure Switch(Data: PtrInt);
  end;

procedure TVisitor.Visit(Data: PtrInt);
var F: TForm; M: TMemo; I: Integer;
begin
  F := Screen.ActiveCustomForm as TForm;
  for I := 0 to F.ControlCount - 1 do
    if F.Controls[I] is TComboBox then begin
      with TComboBox(F.Controls[I]) do Recovery := (AccessibleName <> '') and (Pos('Unavailable', Text) > 0);
    end else if F.Controls[I] is TMemo then begin
      M := TMemo(F.Controls[I]);
      Seen := M.ReadOnly and (M.AccessibleName <> '') and
         (Pos('require a compiler set', M.Text) > 0);
    end;
  F.ModalResult := mrCancel;
end;

procedure TVisitor.Switch(Data: PtrInt);
var F: TForm; Picker: TComboBox; Button: TButton; I: Integer;
begin
  F := Screen.ActiveCustomForm as TForm;
  Picker := nil;
  Button := nil;
  for I := 0 to F.ControlCount - 1 do begin
    if F.Controls[I] is TComboBox then Picker := TComboBox(F.Controls[I]);
    if (F.Controls[I] is TButton) and (TButton(F.Controls[I]).Caption = '&Use compiler') then
      Button := TButton(F.Controls[I]);
  end;
  if (Picker <> nil) and (Button <> nil) and (Picker.Items.Count > Data) then begin
    Picker.ItemIndex := Data;
    Picker.OnChange(Picker);
    if Button.Enabled then begin Button.Click; Exit end;
  end;
  F.ModalResult := mrCancel;
end;

procedure Lifecycle(const Dir, IniName, Target, Release: String);
var F: TForm; Box: TComboBox; Prefs, Loaded: TPreferences; Old, C, G, D: TdevCompilerSet;
    Key: String; Failed: Boolean; Ini: TMemIniFile; Visit: TVisitor; Attr: LongInt;
  procedure ClearProfiles;
  begin
    while Box.Items.Count > 0 do begin
      Box.Items.Objects[0].Free;
      Box.Items.Delete(0);
    end;
  end;
begin
  F := TForm.CreateNew(nil);
  Box := TComboBox.Create(F);
  Box.Parent := F;
  Box.Style := csDropDownList;
  Prefs.Defaults;
  Prefs.UsePyright := False;
  Prefs.ProfileKey := 'user-1';
  try
    // This legacy profile lost its C++ executable in the preceding test.
    Visit := TVisitor.Create;
    try
      Application.QueueAsyncCall(Visit.Visit, 0);
      Check(not ShowToolchainSetup(nil, Box, IniName, '', Prefs, Old), 'cancel recovery');
      Check(Visit.Recovery and (Old = nil), 'unavailable profile remains selectable for recovery');
    finally Visit.Free end;
    C := TdevCompilerSet.CreateCustom(Dir, 'user-1', Target, Release, True);
    Old := ChangeToolchain(Box, IniName, C.Key, C, Prefs);
    Check((Old = nil) and (Box.ItemIndex = 0) and (Prefs.ProfileKey = 'user-1'), 'repair unavailable profile');
    ClearProfiles;
    RestoreToolchains(Box.Items, IniName);
    Check((Box.Items.Count = 1) and not FileExists(Dir + 'unexpected-probe.txt'), 'restore never runs saved paths');
    C := TdevCompilerSet(Box.Items.Objects[0]);
    Check(C.IsClang and (C.CC = Dir + 'clang.exe'), 'persist repaired compiler family');
    Key := NewToolchainKey;
    Check((Key <> NewToolchainKey) and (Key <> 'user-1'), 'fresh unique profile keys');
    D := TdevCompilerSet.CreateCustom(Dir, Key, Target, Release, True);
    try
      Failed := False;
      try ChangeToolchain(Box, IniName, Key, D, Prefs) except Failed := True end;
      Check(Failed and (Box.Items.Count = 1), 'duplicate blocked without mutation');
    finally D.Free end;
    if not CopyFileW(PWideChar(UTF8Decode(Dir + 'gcc.exe')), PWideChar(UTF8Decode(Dir + 'g++.exe')), True) then
      RaiseLastOSError;
    G := TdevCompilerSet.CreateCustom(Dir, Key, Target, Release, False);
    Old := ChangeToolchain(Box, IniName, Key, G, Prefs);
    Check((Old = nil) and (Box.ItemIndex = 1) and (Prefs.ProfileKey = Key), 'add and select');
    Loaded.Read(IniName);
    Check((Loaded.Profile = 1) and (Loaded.ProfileKey = Key), 'save selection with profile');
    Check(ResolveCompiler(Box.Items, 'user-1', 1) = 0, 'key overrides stale index');
    Check(ResolveCompiler(Box.Items, '', 1) = 1, 'legacy position');
    Check(ResolveCompiler(Box.Items, 'missing', 1) = -1, 'no substitution with unrelated custom profile');
    Visit := TVisitor.Create;
    try
      Application.QueueAsyncCall(Visit.Switch, 0);
      Check(ShowToolchainSetup(nil, Box, IniName, '', Prefs, Old) and
        (Box.ItemIndex = 0) and (Old = nil), 'switch compiler through modal picker');
    finally Visit.Free end;
    Loaded.Read(IniName);
    Check((Loaded.ProfileKey = 'user-1') and (Loaded.Profile = 0), 'switch and persist');
    Attr := FileGetAttr(IniName);
    if FileSetAttr(IniName, Attr or faReadOnly) <> 0 then RaiseLastOSError;
    try
      Failed := False;
      Box.ItemIndex := 1;
      try SelectCompiler(Box, IniName, Prefs) except Failed := True end;
      Check(Failed and (Box.ItemIndex = 0) and (Prefs.Profile = 0), 'rollback failed switch');
      Failed := False;
      try ChangeToolchain(Box, IniName, C.Key, nil, Prefs) except Failed := True end;
      Check(Failed and (Box.Items.Objects[0] = C) and (Box.Items.Count = 2), 'rollback failed removal');
    finally FileSetAttr(IniName, Attr) end;
    ClearProfiles;
    RestoreToolchains(Box.Items, IniName);
    Check((Box.Items.Count = 2) and (ResolveCompiler(Box.Items, Key, 0) = 1), 'GUID and legacy reload in order');
    G := TdevCompilerSet(Box.Items.Objects[1]);
    D := TdevCompilerSet.CreateCustom(Dir, Key, Target, '15', False);
    Old := ChangeToolchain(Box, IniName, Key, D, Prefs);
    Check((Old = G) and (Box.ItemIndex = 1) and (Box.Items.Objects[1] = D) and
      (D.Key = G.Key) and (D.Version = '15'), 'replacement keeps identity and retires previous object');
    Old.Free;
    Old := ChangeToolchain(Box, IniName, 'user-1', nil, Prefs);
    Old.Free;
    Check((Box.ItemIndex = 0) and (Prefs.ProfileKey = Key) and (Prefs.Profile = 0), 'inactive removal shifts index');
    Check(FileExists(Dir + 'clang.exe') and FileExists(Dir + 'clang++.exe'), 'remove only config');
    G := TdevCompilerSet.CreateCustom(Dir, 'winlibs-gcc', Target, Release, True);
    G.Custom := False;
    G.UpdatePrograms;
    Box.Items.AddObject(G.Name, G);
    Failed := False;
    try ChangeToolchain(Box, IniName, G.Key, nil, Prefs) except Failed := True end;
    Check(Failed and (Box.Items.Count = 2), 'cannot remove bundled sets');
    Check(ResolveCompiler(Box.Items, 'missing', 0) = 1, 'missing key falls back only to bundle');
    Old := ChangeToolchain(Box, IniName, Key, nil, Prefs);
    Old.Free;
    Check((Box.Items.Count = 1) and (Box.ItemIndex = 0) and (Prefs.ProfileKey = G.Key), 'active removal falls back to bundle');
    ClearProfiles;
    RestoreToolchains(Box.Items, IniName);
    Check(Box.Items.Count = 0, 'removed sets stay removed');
    Ini := TMemIniFile.Create(IniName);
    try
      Check(Ini.ReadString('Other', 'Keep', '') = 'yes', 'unrelated settings survive lifecycle');
      Ini.WriteString('CompilerSet user-2', 'DetectedBin', 'C:relative\bin');
      Ini.WriteString('CompilerSet user-3', 'DetectedBin', Dir);
      Ini.WriteString('CompilerSet user-3', 'DetectedTarget', 'arm64-linux');
      Ini.WriteString('CompilerSet user-3', 'DetectedVersion', '14');
      Ini.UpdateFile;
    finally Ini.Free end;
    D := TdevCompilerSet.CreateCustom(Dir, 'user-4', Target, Release, False);
    try
      TFile.WriteAllText(Dir + 'broken.exe', 'not a program');
      D.GccName := 'broken.exe';
      SaveCompilerSets(IniName, [D]);
    finally D.Free end;
    Failed := False;
    try RestoreToolchains(Box.Items, IniName)
    except on E: Exception do Failed := (Pos('user-2 skipped', E.Message) > 0) and
      (Pos('user-3 skipped', E.Message) > 0) and (Pos('user-4 skipped', E.Message) > 0) end;
    Check(Failed and (Box.Items.Count = 0), 'quarantine invalid target and drive-relative folder');
    ChangeToolchain(Box, IniName, 'user-2', nil, Prefs);
    ChangeToolchain(Box, IniName, 'user-3', nil, Prefs);
    ChangeToolchain(Box, IniName, 'user-4', nil, Prefs);
    Check((Prefs.Profile = -1) and (Prefs.ProfileKey = ''), 'removal with no active profile');
    C := TdevCompilerSet.CreateCustom(Dir, NewToolchainKey, Target, Release, True);
    ChangeToolchain(Box, IniName, C.Key, C, Prefs);
    Old := ChangeToolchain(Box, IniName, C.Key, nil, Prefs);
    Old.Free;
    Loaded.Read(IniName);
    Check((Loaded.Profile = -1) and (Loaded.ProfileKey = '') and (Box.ItemIndex = -1), 'last active removed');
    Check(not FileExists(Dir + 'unexpected-probe.txt'), 'no implicit execution throughout lifecycle');
  finally ClearProfiles; F.Free end;
end;

procedure Tests;
var Dir, IniName, Bin, C, Cpp, Target, Release, S: String;
    Items: TStringList; P, Saved: TdevCompilerSet; Prefs: TPreferences;
    Ini: TMemIniFile; Python: TPythonSettings; Visitor: TVisitor; Combo: TComboBox;
    Failed: Boolean;
  procedure Fixture(const Name: String);
  begin
    if not CopyFileW(PWideChar(UTF8Decode(ParamStr(0))), PWideChar(UTF8Decode(Dir + Name)), True) then
      RaiseLastOSError;
  end;
  procedure Reject(const CC, CXX, Why: String);
  var Problem: String; A, B: String;
  begin
    Problem := '';
    try CheckCompilerPair(Dir + CC, Dir + CXX, A, B)
    except on E: Exception do Problem := E.Message end;
    Check(Pos(Why, Problem) > 0, CC + ' / ' + CXX + ': ' + Problem);
  end;
begin
  Dir := ExtractFilePath(ParamStr(0)) + UTF8Encode('Pruebas ñ 漢字\');
  Check(Pos(UTF8Encode('漢字'), Dir) > 0, 'UTF-8 destination');
  if not CreateDir(ExcludeTrailingPathDelimiter(Dir)) then RaiseLastOSError;
  IniName := Dir + 'devcpp.ini';
  Prefs.Defaults;
  Prefs.UsePyright := False;
  Prefs.UseClangd := False;
  Visitor := TVisitor.Create;
  Combo := TComboBox.Create(nil);
  try
    Application.QueueAsyncCall(Visitor.Visit, 0);
    Check(not ShowToolchainSetup(nil, Combo, IniName, '', Prefs, Saved), 'cancel modal');
    Check(Visitor.Seen, 'accessible status on first launch');
    Check(not FileExists(IniName), 'opening status makes no changes');
  finally Combo.Free; Visitor.Free end;
  Fixture('gcc.exe');
  Fixture('g++.exe');
  Fixture('gdb.exe');
  Fixture('wrong.exe');
  Fixture('other.exe');
  Fixture('slow.exe');
  Fixture('clang.exe');
  Fixture('clang++.exe');
  Fixture('stale.exe');
  Fixture('different.exe');
  C := Dir + 'gcc.exe';
  Cpp := Dir + 'g++.exe';
  CheckCompilerPair(C, Cpp, Target, Release);
  Check(Target = 'x86_64-w64-mingw32', 'target');
  Check(Release = '14', 'version');
  Check(DebuggerVersion(Dir + 'gdb.exe') = 'GNU gdb 15', 'GDB no init');
  Failed := False;
  try DebuggerVersion(C) except on E: Exception do Failed := Pos('Expected GNU GDB', E.Message) > 0 end;
  Check(Failed, 'unexpected debugger');
  Reject('gcc.exe', 'missing.exe', 'existing executable');
  Reject('wrong.exe', 'g++.exe', 'Select MinGW');
  Reject('gcc.exe', 'other.exe', 'matching pair');
  Reject('slow.exe', 'g++.exe', 'timed out');
  Reject('gcc.exe', 'stale.exe', 'versions differ');
  Reject('gcc.exe', 'different.exe', 'families differ');
  Reject('gcc.exe', 'gcc.exe', 'separate');
  Check(not ToolPathAbsolute('C:relative.exe'), 'reject drive-relative executable');
  Check(not ValidVersion('14' + LineEnding + 'bad'), 'reject multiline version');
  Check(TargetArchitecture('i686-w64-mingw32') = 'Windows x86', 'x86 architecture');
  Check(TargetArchitecture('x86_64-w64-windows-gnu') = 'Windows x64', 'x64 architecture');
  Ini := TMemIniFile.Create(IniName);
  try Ini.WriteString('Other', 'Keep', 'yes'); Ini.UpdateFile finally Ini.Free end;
  P := TdevCompilerSet.CreateCustom(Dir, 'user-1', Target, Release, False);
  Items := TStringList.Create;
  try
    P.UpdatePrograms;
    SaveCompilerSets(IniName, [P]);
    Ini := TMemIniFile.Create(IniName);
    try
      Check(Ini.ReadString('Other', 'Keep', '') = 'yes', 'preserve unrelated preferences');
      Check(Pos('%path%\', Ini.ReadString(P.SettingsSection, 'DetectedBin', '')) = 1, 'portable metadata');
    finally Ini.Free end;
    RestoreToolchains(Items, IniName);
    Check(Items.Count = 1, 'restore custom set');
    Saved := TdevCompilerSet(Items.Objects[0]);
    Check(ExistingCompiler(Items, Dir + 'GCC.exe') = P.Name, 'duplicate compiler blocked');
    Check(ExistingCompiler(Items, Dir + 'clang.exe') = '', 'other compiler allowed');
    Check((Saved.CC = C) and (Saved.CXX = Cpp) and (Saved.Version = Release) and
      (Saved.DumpMachine = Target) and Saved.Custom, 'custom metadata and paths');
    S := SetupReport(Saved, IniName, Dir, Prefs);
    Check(Pos('GDB found', S) > 0, 'debug path');
    Saved.GdbName := 'unavailable.exe';
    Check(GdbPath(Saved) = '', 'missing explicit debugger never replaced');
    Saved.GdbName := 'gdb.exe';
    Check(Pos('Make missing', S) > 0, 'Make status');
    Check(Pos('No interpreter selected', S) > 0, 'unconfigured Python');
    Check(Pos('Pyright disabled', S) > 0, 'Pyright disabled');
    Python.Load(Dir, Dir);
    Python.Interpreter := Dir + 'nonexistent.exe';
    Python.Save;
    Prefs.UsePyright := True;
    Prefs.UseClangd := True;
    Prefs.NodePath := C;
    Prefs.PyrightPath := Dir + 'no-script.js';
    Prefs.ClangdPath := Dir + 'no-clangd.exe';
    S := SetupReport(Saved, IniName, Dir, Prefs);
    Check(Pos('Python interpreter missing', S) > 0, 'bad interpreter');
    Check(Pos('Pyright unavailable', S) > 0, 'bad server script');
    Check(Pos('clangd missing', S) > 0, 'bad clangd');
    Items.Objects[0].Free;
    Items.Clear;
    Check(SysUtils.DeleteFile(Cpp), 'remove test compiler');
    Failed := False;
    try RestoreToolchains(Items, IniName)
    except on E: Exception do Failed := Pos('skipped', E.Message) > 0 end;
    Check(Failed and (Items.Count = 0), 'skip a missing set');
  finally
    while Items.Count > 0 do begin Items.Objects[0].Free; Items.Delete(0) end;
    Items.Free;
    P.Free;
  end;
  Lifecycle(Dir, IniName, Target, Release);
  if ParamCount > 0 then begin
    Bin := IncludeTrailingPathDelimiter(ParamStr(1)) + 'winlibs-gcc\bin\';
    CheckCompilerPair(Bin + 'gcc.exe', Bin + 'g++.exe', Target, Release);
    WriteLn('GCC ', Target, ' ', Release, ' / ', DebuggerVersion(Bin + 'gdb.exe'));
    Bin := IncludeTrailingPathDelimiter(ParamStr(1)) + 'llvm-mingw\bin\';
    CheckCompilerPair(Bin + 'clang.exe', Bin + 'clang++.exe', Target, Release);
    WriteLn('Clang ', Target, ' ', Release);
  end;
end;

begin
  ProbeFixture;
  Application.Initialize;
  try
    Tests;
    WriteLn(Checks, ' toolchain setup checks passed');
  except on E: Exception do begin
    WriteLn('After ', Checks, ' checks: ', E.Message);
    DumpExceptionBackTrace(Output);
    Halt(1)
  end end;
end.
