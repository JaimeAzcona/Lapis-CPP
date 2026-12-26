// SPDX-License-Identifier: GPL-2.0-or-later
unit IdePolishProjectTests;
{$mode delphi}{$H+}

interface

uses Classes, SysUtils, FPCUnit, TestRegistry;

type
  TProjectFileTests = class(TTestCase)
  private
    FDir, FDev: String;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure RejectTemplateProjectCollision;
    procedure RejectDuplicateBatchBeforeWriting;
    procedure ResolveAddRemoveFromProjectRoot;
    procedure PreserveUndeclaredSections;
    procedure RefuseInputAsBuildOutput;
    procedure ProtectResourceInputsBeforeWriting;
    procedure ProtectSecondaryOutputsOnClean;
    procedure CleanTracksResourceName;
    procedure RejectPlanBeforeCreatingResources;
    procedure GeneratedMakeCleanKeepsLinkInputs;
    procedure MissingSourceNamesFile;
    procedure PreserveDatabaseInputs;
    procedure PreserveUnrelatedDatabaseStage;
  end;

implementation

uses Windows, CompilerProfile, DevProject, ProjectTemplates, FpcFiles, CompileCommands;

const
  ProjectText = '[Project]'#13#10'UnitCount=1'#13#10'Custom=keep'#13#10 +
    '[Unit1]'#13#10'FileName=main.cpp'#13#10;

procedure TProjectFileTests.SetUp;
var ID: TGUID;
begin
  CreateGUID(ID);
  FDir := ExtractFilePath(ParamStr(0)) + 'project ' + GUIDToString(ID) + '\';
  if not CreateDir(ExcludeTrailingPathDelimiter(FDir)) then RaiseLastOSError;
  FDev := FDir + 'sample.dev';
end;

procedure TProjectFileTests.TearDown;
var Name: String;
begin
  for Name in TArray<String>.Create('gcc.exe', 'g++.exe', 'mingw32-make.exe', 'windres.exe', 'ar.exe',
    'sample_private.h', 'sample_private.rc', 'sample.exe.Manifest', 'sample.a',
    'custom_name.rc', 'custom_name.h', '0-main.o', 'libsample.a', 'libsample.def',
    'sample_private.res', 'vendor.o', 'Makefile.win', 'compile_commands.json', 'compile_commands.json.tmp') do
    SysUtils.DeleteFile(FDir + Name);
  SysUtils.DeleteFile(FDev);
  SysUtils.DeleteFile(FDir + 'main.cpp');
  SysUtils.DeleteFile(FDir + 'new file.cpp');
  SysUtils.DeleteFile(FDir + 'fixture.template');
  RemoveDir(ExcludeTrailingPathDelimiter(FDir));
end;

procedure TProjectFileTests.RejectTemplateProjectCollision;
var Created: TStringList; Refused: Boolean;
begin
  TFile.WriteAllText(FDir + 'fixture.template', '[Project]'#13#10'UnitCount=2'#13#10 +
    '[Unit0]'#13#10'CName=main.cpp'#13#10'[Unit1]'#13#10'CName=SAMPLE.dev'#13#10'C=source text');
  Created := TStringList.Create;
  try
    Refused := False;
    try
      CreateProjectFromTemplate(FDir + 'fixture.template', FDev, 'sample', False, '', Created);
    except on E: Exception do Refused := Pos('sample.dev', LowerCase(E.Message)) > 0 end;
    AssertTrue('A source must not be replaced by its project', Refused);
    AssertEquals(0, Created.Count);
    AssertFalse(FileExists(FDir + 'main.cpp') or FileExists(FDev));
  finally Created.Free end;
end;

procedure TProjectFileTests.RejectDuplicateBatchBeforeWriting;
var P: TDevProject; Refused: Boolean;
begin
  TFile.WriteAllText(FDev, ProjectText);
  TFile.WriteAllText(FDir + 'new file.cpp', '');
  P := TDevProject.Create(FDev);
  try
    Refused := False;
    try P.AddUnits([FDir + 'new file.cpp', FDir + '.\NEW FILE.cpp'])
    except on E: Exception do Refused := Pos('already', E.Message) > 0 end;
    AssertTrue('Duplicate path in one selection', Refused);
    AssertEquals(1, P.UnitCount);
    AssertEquals(ProjectText, TFile.ReadAllText(FDev));
  finally P.Free end;
end;

procedure TProjectFileTests.ResolveAddRemoveFromProjectRoot;
var P: TDevProject;
begin
  TFile.WriteAllText(FDev, ProjectText);
  TFile.WriteAllText(FDir + 'new file.cpp', 'content');
  P := TDevProject.Create(FDev);
  try
    P.AddUnits(['.\new file.cpp']);
    AssertEquals(FDir + 'new file.cpp', P.UnitAt(1).Path);
    AssertTrue(P.HasFile('new file.cpp'));
    AssertEquals(FDir + 'new file.cpp', P.Source); // skip the missing first unit
    P.RemoveUnit('main.cpp');
    AssertEquals(1, P.UnitCount);
    AssertEquals('content', TFile.ReadAllText(FDir + 'new file.cpp'));
    AssertTrue(Pos('Custom=keep', TFile.ReadAllText(FDev)) > 0);
  finally P.Free end;
end;

procedure TProjectFileTests.PreserveUndeclaredSections;
const Original = ProjectText + '[Unit2]'#13#10'Other=keep'#13#10;
var P: TDevProject; Refused: Boolean;
begin
  TFile.WriteAllText(FDev, Original);
  TFile.WriteAllText(FDir + 'new file.cpp', '');
  P := TDevProject.Create(FDev);
  try
    Refused := False;
    try P.AddUnits([FDir + 'new file.cpp']) except on E: Exception do Refused := True end;
    AssertTrue('Do not silently activate stale unit sections', Refused);
    AssertEquals(Original, TFile.ReadAllText(FDev));
    AssertEquals(1, P.UnitCount);
  finally P.Free end;
end;

procedure TProjectFileTests.RefuseInputAsBuildOutput;
  procedure CheckCollision(const Target: String);
  var P: TDevProject; Refused: Boolean;
  begin
    TFile.WriteAllText(FDev, '[Project]'#13#10'UnitCount=1'#13#10'OverrideOutput=1'#13#10 +
      'OverrideOutputName=' + Target + #13#10'[Unit1]'#13#10'FileName=main.cpp');
    P := TDevProject.Create(FDev);
    try
      Refused := False;
      try P.BuildOutputs(nil) except on E: Exception do Refused := Pos('output', E.Message) > 0 end;
      AssertTrue('Clean must not delete ' + Target, Refused);
    finally P.Free end;
  end;
begin
  TFile.WriteAllText(FDir + 'main.cpp', 'content');
  CheckCollision('.\MAIN.cpp');
  CheckCollision('sample.dev');
end;

function ProjectWithInput(const Settings, Input: String): String;
begin
  Result := '[Project]'#13#10'UnitCount=2'#13#10'ObjectOutput=.'#13#10 + Settings +
    #13#10'[Unit1]'#13#10'FileName=main.cpp'#13#10'[Unit2]'#13#10'Compile=0'#13#10'FileName=' + Input;
end;

procedure TProjectFileTests.ProtectResourceInputsBeforeWriting;
  procedure Protect(const Settings, Input: String);
  var P: TDevProject; Refused: Boolean;
  begin
    TFile.WriteAllText(FDev, ProjectWithInput('IncludeVersionInfo=1'#13#10 + Settings, Input));
    TFile.WriteAllText(FDir + Input, 'keep');
    P := TDevProject.Create(FDev);
    try
      Refused := False;
      try P.WritePrivateResource except on E: Exception do Refused := Pos('output', E.Message) > 0 end;
      AssertTrue('Input survives: ' + Input, FileExists(FDir + Input));
      AssertEquals('keep', TFile.ReadAllText(FDir + Input));
      AssertFalse('Reject before first write', FileExists(FDir + 'sample_private.rc'));
      AssertTrue('Report resource conflict: ' + Input, Refused);
    finally P.Free end;
  end;
begin
  Protect('PrivateResource=.\MAIN.cpp', 'main.cpp');
  Protect('', 'sample_private.h');
  Protect('', 'sample.exe.Manifest'); // themes off previously deleted the manifest
  Protect('SupportXPThemes=1', 'sample.exe.Manifest');
end;

procedure TProjectFileTests.ProtectSecondaryOutputsOnClean;
  procedure Protect(const Settings, Input: String);
  var P: TDevProject; Refused: Boolean;
  begin
    TFile.WriteAllText(FDev, ProjectWithInput(Settings, Input));
    TFile.WriteAllText(FDir + Input, 'keep');
    P := TDevProject.Create(FDev);
    try
      Refused := False;
      try P.BuildOutputs(nil) except on E: Exception do Refused := Pos('output', E.Message) > 0 end;
      AssertTrue('Reject entire deletion list for ' + Input, Refused);
      AssertEquals('keep', TFile.ReadAllText(FDir + Input));
    finally P.Free end;
  end;
begin
  Protect('', '0-main.o');
  Protect('Type=3', 'libsample.a');
  Protect('Type=3', 'libsample.def');
  Protect('IncludeVersionInfo=1', 'sample_private.res');
end;

procedure TProjectFileTests.CleanTracksResourceName;
  procedure CheckList(const Settings, Expected: String);
  var P: TDevProject; S, Found: String;
  begin
    TFile.WriteAllText(FDev, ProjectWithInput(Settings, 'vendor.o'));
    P := TDevProject.Create(FDev);
    try
      Found := '';
      for S in P.BuildOutputs(nil) do
        if SameText(ExtractFileExt(S), '.res') then Found := Found + ExtractFileName(S);
      AssertEquals('Only the resource windres would create', Expected, Found);
      AssertFalse('Clean must not create a private resource', FileExists(FDir + 'custom_name.rc'));
    finally P.Free end;
  end;
begin
  CheckList('IncludeVersionInfo=1'#13#10'PrivateResource=custom name.rc', 'custom_name.res');
  CheckList('', '');
end;

function FixtureCompiler(const Dir: String): TdevCompilerSet;
var Name: String;
begin
  if not CopyFileW(PWideChar(UTF8Decode(ParamStr(0))), PWideChar(UTF8Decode(Dir + 'gcc.exe')), True) then
    RaiseLastOSError;
  for Name in TArray<String>.Create('g++.exe', 'mingw32-make.exe', 'windres.exe', 'ar.exe') do
    TFile.WriteAllText(Dir + Name, '');
  Result := TdevCompilerSet.Create(ExcludeTrailingPathDelimiter(Dir), False);
end;

procedure TProjectFileTests.RejectPlanBeforeCreatingResources;
var Profile: TdevCompilerSet;
  procedure Protect(const Settings, Input, Sentinel: String);
  var P: TDevProject; Commands, Log: TStringList; Refused: Boolean;
  begin
    TFile.WriteAllText(FDev, ProjectWithInput('IncludeVersionInfo=1'#13#10 + Settings, Input));
    TFile.WriteAllText(FDir + Sentinel, 'keep');
    P := TDevProject.Create(FDev);
    Commands := TStringList.Create;
    Log := TStringList.Create;
    try
      Refused := False;
      try P.Plan(Profile, Commands, Log, False)
      except on E: Exception do Refused := Pos('output', E.Message) > 0 end;
      AssertTrue('Input survives: ' + Sentinel, FileExists(FDir + Sentinel));
      AssertEquals('keep', TFile.ReadAllText(FDir + Sentinel));
      AssertFalse('Reject before creating resources', FileExists(FDir + 'sample_private.rc'));
      AssertTrue('Reject build for ' + Sentinel, Refused);
      AssertEquals(0, Commands.Count);
    finally Log.Free; Commands.Free; P.Free end;
  end;
begin
  TFile.WriteAllText(FDir + 'main.cpp', 'int main() {}');
  Profile := FixtureCompiler(FDir);
  try
    Protect('Type=2'#13#10'ObjFiles=.\SAMPLE.a', 'vendor.o', 'sample.a');
    Protect('MakeIncludes=Makefile.win', 'vendor.o', 'Makefile.win');
    Protect('', '0-main.o', '0-main.o');
    Protect('Type=3', 'libsample.def', 'libsample.def');
  finally Profile.Free end;
end;

procedure TProjectFileTests.GeneratedMakeCleanKeepsLinkInputs;
var P: TDevProject; Commands, Log, Lines: TStringList; Profile: TdevCompilerSet;
  S, Clean, Link: String;
begin
  TFile.WriteAllText(FDir + 'main.cpp', 'int main() {}');
  TFile.WriteAllText(FDir + 'vendor.o', 'keep');
  TFile.WriteAllText(FDev, ProjectWithInput('MakeIncludes=extra.mk'#13#10'ObjFiles=vendor.o'#13#10 +
    'IncludeVersionInfo=1'#13#10'PrivateResource=custom name.rc', 'vendor.o'));
  Profile := FixtureCompiler(FDir);
  P := TDevProject.Create(FDev);
  Commands := TStringList.Create;
  Log := TStringList.Create;
  Lines := TStringList.Create;
  try
    P.Plan(Profile, Commands, Log, False);
    AssertTrue('Generated script contains version information',
      Pos('VERSIONINFO', TFile.ReadAllText(FDir + 'custom_name.rc')) > 0);
    AssertTrue('Generated header exists', FileExists(FDir + 'custom_name.h'));
    Lines.LoadFromFile(FDir + 'Makefile.win');
    Clean := '';
    Link := '';
    for S in Lines do begin
      if Pos('$(DEL)', S) > 0 then Clean := S;
      if Pos('LINKOBJ ', S) = 1 then Link := S;
    end;
    AssertTrue('Generated object is cleaned', Pos('0-main.o', Clean) > 0);
    AssertTrue('Generated resource is cleaned', Pos('custom_name.res', Clean) > 0);
    AssertTrue('External object is linked', Pos('vendor.o', Link) > 0);
    AssertEquals('External object is never cleaned', 0, Pos('vendor.o', Clean));
  finally Lines.Free; Log.Free; Commands.Free; P.Free; Profile.Free end;
end;

procedure TProjectFileTests.MissingSourceNamesFile;
var P: TDevProject; Msg: String;
begin
  TFile.WriteAllText(FDev, ProjectText);
  P := TDevProject.Create(FDev);
  try
    Msg := '';
    try P.Source except on E: Exception do Msg := E.Message end;
    AssertTrue('Identify the missing source', Pos(FDir + 'main.cpp', Msg) > 0);
  finally P.Free end;
end;

procedure TProjectFileTests.PreserveDatabaseInputs;
var P: TDevProject; Profile: TdevCompilerSet; Commands, Log: TStringList; DB, Err, Before: String;
begin
  TFile.WriteAllText(FDev, '[Project]'#13#10'UnitCount=2'#13#10 +
    '[Unit1]'#13#10'FileName=main.cpp'#13#10'[Unit2]'#13#10'FileName=compile_commands.json'#13#10);
  TFile.WriteAllText(FDir + 'main.cpp', 'int main() {}');
  AssertEquals(Ord(ccrWritten), Ord(WriteCompileCommands(FDir, nil, DB, Err, FDev)));
  Before := TFile.ReadAllText(DB);
  TFile.WriteAllText(FDir + 'compile_commands.json.tmp', 'unrelated');
  Profile := FixtureCompiler(FDir);
  P := TDevProject.Create(FDev);
  Commands := TStringList.Create;
  Log := TStringList.Create;
  try
    P.Plan(Profile, Commands, Log, False);
    AssertEquals(Before, TFile.ReadAllText(DB));
    AssertEquals('unrelated', TFile.ReadAllText(FDir + 'compile_commands.json.tmp'));
  finally Log.Free; Commands.Free; P.Free; Profile.Free end;
end;
procedure TProjectFileTests.PreserveUnrelatedDatabaseStage;
var P: TDevProject; Profile: TdevCompilerSet; Commands, Log: TStringList;
begin
  TFile.WriteAllText(FDev, ProjectText);
  TFile.WriteAllText(FDir + 'main.cpp', 'int main() {}');
  TFile.WriteAllText(FDir + 'compile_commands.json.tmp', 'unrelated');
  Profile := FixtureCompiler(FDir);
  P := TDevProject.Create(FDev);
  Commands := TStringList.Create;
  Log := TStringList.Create;
  try
    P.Plan(Profile, Commands, Log, False);
    AssertTrue(FileExists(FDir + 'compile_commands.json'));
    AssertEquals('unrelated', TFile.ReadAllText(FDir + 'compile_commands.json.tmp'));
  finally Log.Free; Commands.Free; P.Free; Profile.Free end;
end;

initialization
  RegisterTest(TProjectFileTests);
end.
