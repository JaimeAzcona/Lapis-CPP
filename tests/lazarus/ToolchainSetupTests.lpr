// SPDX-License-Identifier: GPL-2.0-or-later
program ToolchainSetupTests;
{$mode delphi}{$H+}

uses Interfaces, Forms, Classes, SysUtils, Windows, IniFiles, Controls, StdCtrls,
  CompilerProfile, LclCompilerSets, LclOptions, LclToolchainSetup, ToolchainProbe,
  PythonEnvironment;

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
  if ParamStr(1) = '-dumpmachine' then begin
    if SameText(Name, 'wrong.exe') then WriteLn('x86_64-linux-gnu')
    else if SameText(Name, 'other.exe') then WriteLn('i686-w64-mingw32')
    else WriteLn('x86_64-w64-mingw32');
    Halt(0);
  end;
  if ParamStr(1) = '-dumpversion' then begin WriteLn('14'); Halt(0) end;
  if ParamStr(1) = '--nx' then begin
    if SameText(Name, 'gdb.exe') and (ParamStr(2) = '--version') then WriteLn('GNU gdb 15')
    else WriteLn('Other program');
    Halt(0);
  end;
end;

type
  TVisitor = class
    Seen: Boolean;
    procedure Visit(Data: PtrInt);
  end;

procedure TVisitor.Visit(Data: PtrInt);
var F: TForm; M: TMemo; I: Integer;
begin
  F := Screen.ActiveCustomForm as TForm;
  for I := 0 to F.ControlCount - 1 do
    if F.Controls[I] is TMemo then begin
      M := TMemo(F.Controls[I]);
      Seen := M.ReadOnly and (M.AccessibleName <> '') and
         (Pos('require a compiler set', M.Text) > 0);
    end;
  F.ModalResult := mrCancel;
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
    Check(not ShowToolchainSetup(nil, Combo, IniName, '', Prefs), 'cancel modal');
    Check(Visitor.Seen, 'accessible status on first launch');
    Check(not FileExists(IniName), 'opening status makes no changes');
  finally Combo.Free; Visitor.Free end;
  Fixture('gcc.exe');
  Fixture('g++.exe');
  Fixture('gdb.exe');
  Fixture('wrong.exe');
  Fixture('other.exe');
  Fixture('slow.exe');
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
  except on E: Exception do begin WriteLn(E.Message); Halt(1) end end;
end.
