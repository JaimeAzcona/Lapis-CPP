// SPDX-License-Identifier: GPL-2.0-or-later
program ReleaseProjectTests;
{$mode delphi}{$H+}{$codepage utf8}
uses Windows, SysUtils, Classes, StrUtils, FpcFiles, CompilerProfile, DevProject, ProjectTemplates, LclBuild, PythonProject;

var
  Root, Templates: String;
  Created: TStringList;
  Checks: Integer;

procedure Check(Ok: Boolean; const Msg: String);
begin
  if not Ok then raise Exception.Create(Msg);
  Inc(Checks);
end;

procedure Reject(const Template, Path, Name: String; Cpp, SourceOnly: Boolean);
begin
  Created.Clear;
  try
    CreateNewProject(Template, Path, Name, Cpp, '', Created, SourceOnly);
  except
    on E: Exception do begin
      Check((E.Message <> '') and (Created.Count = 0), 'Failure reported output files');
      Exit;
    end;
  end;
  raise Exception.Create('Accepted invalid input: ' + Path + ' / ' + Name);
end;

procedure Safety;
const
  Invalid: array[0..18] of String = ('', ' ', '..', 'Ab.', 'NUL.txt', 'LPT9', 'com2.c', 'a/b', 'a\b', 'a:b',
    'x'#13'y', 'a?', 'a*', ' x', 'aux ', 'COM¹', 'a|b', 'a"b', 'a<b');
  InvalidUnits: array[0..2] of String = ('..\escape.c', 'NUL.c', 'main.c');
var Name, Good, Multi, Path, Bad, Dir: String;
begin
  Good := Templates + 'Hello.template';
  Multi := Templates + '2-MultiFile.template';
  Path := Root + 'test.dev';
  for Name in Invalid do
    Reject(Good, Path, Name, True, False);
  Reject(Good, Root + 'a\missing.dev', 'test', True, False);
  Reject(Good, Root + 'CON.dev', 'test', True, False);
  Reject(Good, Root + 'x.c', 'test', True, True);
  Reject(Multi, Root + 'x.cpp', 'test', True, True);
  Reject(Templates + 'Jackpot.template', Path, 'test', False, False);
  Check(Length(TDirectory.GetFiles(Root)) = 0, 'Validation wrote files');
  TFile.WriteAllText(Root + 'kept.exe', 'existing program');
  Reject(Good, Root + 'kept.dev', 'kept', True, False);
  Reject(Good, Root + 'kept.cpp', 'kept', True, True);
  Check(TFile.ReadAllText(Root + 'kept.exe') = 'existing program', 'Existing binary');
  TFile.WriteAllText(Root + 'libkept.def', 'existing definition');
  Reject(Templates + '4-DLL.template', Root + 'kept.dev', 'kept', False, False);
  Check((TFile.ReadAllText(Root + 'libkept.def') = 'existing definition') and
    not FileExists(Root + 'dllmain.c'), 'Existing DLL export definition');
  TFile.WriteAllText(Path, 'keep');
  Reject(Good, Path, 'test', True, False);
  Check((TFile.ReadAllText(Path) = 'keep') and not FileExists(Root + 'main.cpp'), 'Existing .dev');
  TFile.WriteAllText(Root + 'single.c', 'keep');
  Reject(Good, Root + 'single.c', 'test', False, True);
  Check(TFile.ReadAllText(Root + 'single.c') = 'keep', 'Existing .c');
  Dir := Root + 'another.dev';
  ForceDirectories(Dir);
  Reject(Good, Dir, 'test', True, False);
  Path := Root + 'other.dev';
  ForceDirectories(Root + 'greeting.h');
  Reject(Multi, Path, 'test', True, False);
  Check(DirectoryExists(Dir) and DirectoryExists(Root + 'greeting.h') and
    not FileExists(Root + 'main.cpp') and not FileExists(Path), 'Directory collision');
  Bad := Root + 'broken.template';
  for Name in InvalidUnits do begin
    TFile.WriteAllText(Bad, '[Project]'#13#10'UnitCount=1'#13#10'[Unit0]'#13#10'CName=' +
      Name + #13#10'C=' + IfThen(Name = 'main.c', 'missing.txt', 'int x;'));
    Reject(Bad, Path, 'test', False, False);
  end;
  Check(not FileExists(Path) and not FileExists(Root + 'main.c'), 'Broken template');
end;

procedure ExistingResources;
var Folder, Path: String; P: TDevProject; Refused: Boolean;
begin
  Folder := Root + 'Existing\';
  ForceDirectories(Folder);
  Path := Folder + 'notes.dev';
  TFile.WriteAllText(Path, '[Project]'#13#10'IncludeVersionInfo=1'#13#10'UnitCount=1'#13#10 +
    '[Unit1]'#13#10'FileName=main.c'#13#10);
  TFile.WriteAllText(Folder + 'notes.exe.Manifest', 'custom');
  P := TDevProject.Create(Path);
  try
    P.WritePrivateResource;
    Check(TFile.ReadAllText(Folder + 'notes.exe.Manifest') = 'custom', 'Foreign manifest lost');
    TFile.WriteAllText(Folder + 'notes_private.h', 'hand-written');
    Refused := False;
    try P.WritePrivateResource except on E: Exception do Refused := Pos('overwritten', E.Message) > 0 end;
    Check(Refused and (TFile.ReadAllText(Folder + 'notes_private.h') = 'hand-written'), 'Foreign header overwritten');
  finally P.Free end;
end;

procedure GenerateAll;
var T: TProjectTemplate; Cpp: Boolean; P: TDevProject; Folder, Path: String; I: Integer;
begin
  I := 0;
  for T in ListTemplates(Templates) do
    for Cpp := False to True do begin
      if T.CppOnly and not Cpp then Continue;
      Inc(I);
      Folder := Root + 'niño 東京 ' + IntToStr(I) + '\';
      ForceDirectories(Folder);
      Path := Folder + 'María 世界.dev';
      Created.Clear;
      CreateNewProject(T.FileName, Path, 'María 世界', Cpp, '0;0;0', Created, False);
      P := TDevProject.Create(Path);
      try
        if SameText(ExtractFileName(T.FileName), 'WinAnim.template') then
          Check((TFile.ReadAllText(Folder + 'ball.bmp') = TFile.ReadAllText(Templates + 'ball.bmp')) and
            (TFile.ReadAllText(Folder + 'ballmask.bmp') = TFile.ReadAllText(Templates + 'ballmask.bmp')),
            'Bitmap resources changed');
        Check((P.Name = 'María 世界') and (P.UnitCount = T.UnitCount) and
          (Created.Count = T.UnitCount + 1) and (P.Options.useGPP = Cpp) and
          (Length(P.Options.CompilerOptions) = 3) and FileExists(P.Source), T.Name + ' did not reopen');
      finally P.Free end;
    end;
  Check(I >= 29, 'Some bundled templates missing');
end;

type
  TBuildLog = class
    Done, Success: Boolean;
    Output: String;
    procedure Line(const Text: String);
    procedure Finish(Code: DWORD; Cancelled: Boolean);
  end;

procedure TBuildLog.Line(const Text: String);
begin
  Output := Output + Text + LineEnding;
end;

procedure TBuildLog.Finish(Code: DWORD; Cancelled: Boolean);
begin
  Done := True;
  Success := (Code = 0) and not Cancelled;
end;

procedure OutputAliases;
const SourceName = 'handwritten main.c';
var
  Folder, Source, ProjectFile: String;
  ShortName: UnicodeString;
  ShortLength: DWORD;
  Profile: TdevCompilerSet;
  Log: TBuildLog;
  Builder: TBuild;
  procedure RejectOutput(const Name: String);
  var Project: TDevProject; Refused: Boolean;
  begin
    TFile.WriteAllText(ProjectFile, '[Project]'#13#10'OverrideOutput=1'#13#10'OverrideOutputName=' +
      Name + #13#10'UnitCount=1'#13#10'[Unit1]'#13#10'FileName=' + SourceName + #13#10);
    Project := TDevProject.Create(ProjectFile);
    try
      Refused := False;
      try Builder.Start(Profile, Source, baClean, Project)
      except on E: Exception do Refused := Pos('conflicts with a project input', E.Message) <> 0 end;
      Check(FileExists(Source), 'Clean removed the source via ' + Name);
      Check(Refused and (TFile.ReadAllText(Source) = 'preserve'), 'Clean accepted the source alias ' + Name);
    finally Project.Free end;
  end;
begin
  Folder := Root + 'Output aliases\';
  ForceDirectories(Folder);
  Source := Folder + SourceName;
  ProjectFile := Folder + 'alias.dev';
  TFile.WriteAllText(Source, 'preserve');
  Profile := TdevCompilerSet.CreateCustom(Folder, 'test', 'x86_64-w64-mingw32', '1', False);
  Log := TBuildLog.Create;
  Builder := TBuild.Create('', Log.Line, Log.Finish);
  try
    RejectOutput(SourceName + '.');
    RejectOutput(ExcludeTrailingPathDelimiter(Folder) + '.\' + SourceName);
    SetLength(ShortName, Length(Source) + MAX_PATH);
    ShortLength := GetShortPathNameW(PWideChar(UTF8Decode(Source)), PWideChar(ShortName), Length(ShortName));
    if (ShortLength > 0) and (ShortLength < DWORD(Length(ShortName))) then begin
      SetLength(ShortName, ShortLength);
      if not SameFileName(UTF8Encode(ShortName), Source) then RejectOutput(UTF8Encode(ShortName));
    end;
  finally
    Builder.Free;
    Log.Free;
    Profile.Free;
  end;
end;

procedure PythonStarter(const Interpreter: String);
var Folder, Script, Data: String; P: TPythonProject; B: TBuild; Log: TBuildLog; Deadline: QWord;
  procedure RejectFolder;
  begin
    try CreatePythonProject(Folder)
    except on E: Exception do begin Check(E.Message <> '', 'Missing conflict reason'); Exit end end;
    raise Exception.Create('Overwrote existing Python project');
  end;
begin
  Folder := Root + 'Python 東京';
  Script := CreatePythonProject(Folder);
  P.Load(Folder);
  Check(SameFileName(P.Entry, Script) and (P.Problem = ''), 'Python entry');
  Data := TFile.ReadAllText(Script);
  RejectFolder;
  Check(TFile.ReadAllText(Script) = Data, 'Python project overwritten');
  Folder := Root + 'existing';
  ForceDirectories(Folder);
  TFile.WriteAllText(Folder + '\main.py', 'preserve');
  RejectFolder;
  Check((TFile.ReadAllText(Folder + '\main.py') = 'preserve') and
    not FileExists(Folder + '\' + PythonProjectFile), 'Existing script modified');
  if Interpreter = '' then Exit;
  Log := TBuildLog.Create;
  B := TBuild.Create('', Log.Line, Log.Finish);
  try
    B.CaptureOutput := True;
    try
      B.RunPython(Folder + '\missing.exe', Script, '', P.Root, []);
      raise Exception.Create('Missing interpreter accepted');
    except
      on E: Exception do Check((Pos('Python Interpreter', E.Message) > 0) and
        (B.Stage = bsIdle), 'Interpreter error must be actionable and leave the builder idle');
    end;
    B.RunPython(Interpreter, Script, '', P.Root, ['PYTHONDONTWRITEBYTECODE=1','PYTHONNOUSERSITE=1']);
    Deadline := GetTickCount64 + 15000;
    while not Log.Done and (GetTickCount64 < Deadline) do CheckSynchronize(10);
    if not Log.Done then begin
      B.Cancel;
      while not Log.Done do CheckSynchronize(10);
      raise Exception.Create('Python starter timed out');
    end;
    Check(Log.Success and EndsStr('Hello from Lapis++', Trim(Log.Output)), Log.Output);
    WriteLn('[PASS] Python starter ran through TBuild');
  finally B.Free; Log.Free end;
end;

procedure Build(Cpp, Single: Boolean; Profile: TdevCompilerSet);
var Folder, Name, Path, Expected, Original: String;
  P: TDevProject; Log: TBuildLog; B: TBuild; Deadline: QWord;
  procedure WaitForBuild;
  begin
    Deadline := GetTickCount64 + 45000;
    while not Log.Done and (GetTickCount64 < Deadline) do CheckSynchronize(10);
    if not Log.Done then begin
      B.Cancel;
      while not Log.Done do CheckSynchronize(10);
      raise Exception.Create('Build timeout');
    end;
  end;
begin
  Name := 'C' + IfThen(Cpp, 'pp', '') + IfThen(Single, ' single', ' project');
  Folder := Root + Name + ' niño 東京\';
  ForceDirectories(Folder);
  Created.Clear;
  Log := TBuildLog.Create;
  P := nil;
  B := TBuild.Create(ExtractFileDir(Profile.BinDir[0]), Log.Line, Log.Finish);
  B.UseCMake := False;
  B.CaptureOutput := True;
  try
    if Single then begin
      Path := Folder + 'Ejemplo 世界' + IfThen(Cpp, '.cpp', '.c');
      CreateNewProject(Templates + 'Hello.template', Path, Name, Cpp, '', Created, True);
      Check((Created.Count = 1) and (Length(TDirectory.GetFiles(Folder)) = 1), 'Expected one source');
      Expected := 'Hello world!';
    end else begin
      Path := Folder + 'Ejemplo 世界.dev';
      CreateNewProject(Templates + '2-MultiFile.template', Path, Name, Cpp, '', Created, False);
      P := TDevProject.Create(Path);
      Path := P.Source;
      Expected := 'Hello from another file!';
    end;
    B.Start(Profile, Path, baCompileRun, P);
    WaitForBuild;
    Check(Log.Success and (B.LastStage = bsRun) and EndsStr(Expected, Trim(Log.Output)), Name + ': ' + Log.Output);
    if not Single then Check(FileExists(Folder + 'compile_commands.json'), 'Compilation database');
    WriteLn('[PASS] ', ParamStr(1), ' ', Name, ' ', Expected);
    if not Profile.IsClang and not Cpp then begin
      Original := TFile.ReadAllText(B.Target);
      TFile.WriteAllText(Path, '#error forced failure');
      Log.Done := False;
      B.Start(Profile, Path, baCompile, P);
      WaitForBuild;
      Check(not Log.Success and (Original = TFile.ReadAllText(B.Target)), 'Failed build changed program');
      Check(Length(TDirectory.GetDirectories(Folder)) = Ord(not Single), 'Temporary target directory leaked');
    end;
  finally P.Free; B.Free; Log.Free end;
end;

procedure Compatibility(Profile: TdevCompilerSet);
var Folder: String; Failures: Integer;
  procedure Test(const Name: String; Action: TBuildAction; const Expect: String = ''; Failure: Boolean = False);
  var P: TDevProject; B: TBuild; Log: TBuildLog; Deadline: QWord;
  begin
    P := TDevProject.Create(Folder + Name + '.dev');
    Log := TBuildLog.Create;
    B := TBuild.Create('', Log.Line, Log.Finish);
    try
      try
        B.CaptureOutput := True;
        B.Start(Profile, P.Source, Action, P);
        Deadline := GetTickCount64 + 45000;
        while not Log.Done and (GetTickCount64 < Deadline) do CheckSynchronize(10);
        if not Log.Done then begin
          B.Cancel;
          while not Log.Done do CheckSynchronize(10);
          raise Exception.Create('Timeout');
        end;
        Check(Log.Success <> Failure, 'Unexpected exit code');
        Check(FileExists(P.Target) = (Action <> baClean), 'Wrong target: ' + P.Target);
        if Expect <> '' then Check(EndsStr(Expect, Trim(Log.Output)), 'Unexpected program output');
        if (Action = baClean) or (Action = baRebuild) then
          Check(FileExists(Folder + 'did-clean'), 'Custom clean rule skipped');
        WriteLn('[PASS] ', Name, ' ', Action, IfThen(Failure, ' (expected failure)', ''));
      except on E: Exception do begin
        WriteLn('[FAIL] ', Name, ' ', Action, ' ', E.Message, LineEnding, Log.Output);
        Inc(Failures);
      end end;
    finally B.Free; Log.Free; P.Free end;
  end;
  procedure MakeProject(const Name, Options, Source: String);
  begin
    TFile.WriteAllText(Folder + Name + '.dev', '[Project]'#13#10'Ver=2'#13#10'IsCpp=0'#13#10 +
      Options + #13#10'UnitCount=1'#13#10'[Unit1]'#13#10'FileName=' + Source + #13#10);
  end;
var Original: String; LockedArchive: TFileStream; DirCount: Integer;
begin
  Failures := 0;
  Folder := Root + 'Legacy project 東京\';
  ForceDirectories(Folder);
  TFile.WriteAllText(Folder + 'hello.c', '#include <stdio.h>'#10'int main(void){puts("custom");return 0;}'#10);
  TFile.WriteAllText(Folder + 'My Rules.mak',
    'all:'#10#9'$(CC) hello.c -o custom.exe'#10 +
    'clean:'#10#9'echo clean > did-clean'#10#9'del /q custom.exe'#10);
  MakeProject('custom', 'Type=1'#13#10'UseCustomMakefile=1'#13#10'CustomMakefile=My Rules.mak', 'hello.c');
  Test('custom', baCompileRun, 'custom');
  Test('custom', baRebuild);
  if FileExists(Folder + 'did-clean') then DeleteFile(Folder + 'did-clean');
  Test('custom', baClean);
  MakeProject('nested 世界', 'Type=1'#13#10'ExeOutput=bin files', 'hello.c');
  Test('nested 世界', baCompileRun, 'custom');
  TFile.WriteAllText(Folder + 'math.c', 'int answer(void){return 40;}'#10);
  MakeProject('math', 'Type=2', 'math.c');
  Test('math', baCompile);
  if FileExists(Folder + 'math.a') then begin
    Original := TFile.ReadAllText(Folder + 'math.a');
    DirCount := Length(TDirectory.GetDirectories(Folder));
    LockedArchive := TFileStream.Create(Folder + 'math.a', fmOpenRead or fmShareDenyWrite);
    try
      Test('math', baCompile, '', True);
    finally LockedArchive.Free end;
    Check((Original = TFile.ReadAllText(Folder + 'math.a')) and
      (DirCount = Length(TDirectory.GetDirectories(Folder))), 'Publication failure changed the archive or leaked staging');
    TFile.WriteAllText(Folder + 'math.c', '#error forced failure'#10);
    Test('math', baCompile, '', True);
    if not FileExists(Folder + 'math.a') or (Original <> TFile.ReadAllText(Folder + 'math.a')) then begin
      Inc(Failures);
      WriteLn('[FAIL] Build failure replaced archive');
    end;
  end;
  TFile.WriteAllText(Folder + 'add.c', '__declspec(dllexport) int two(void){return 2;}'#10);
  MakeProject('add', 'Type=3'#13#10'IncludeVersionInfo=1'#13#10'ExeOutput=bin, files\nested', 'add.c');
  Test('add', baCompile);
  Check(FileExists(Folder + 'bin, files\nested\libadd.def'), 'Missing nested DLL definition');
  TFile.WriteAllText(Folder + 'host.c', '#include <stdio.h>'#10'int answer(void); __declspec(dllimport) int two(void);'#10 +
    'int main(void){printf("%d\n",answer()+two());return 0;}'#10);
  MakeProject('host', 'Type=1'#13#10'ExeOutput=bin, files\nested'#13#10 +
    'ObjFiles=math.a;"bin, files\nested\libadd.a"', 'host.c');
  Test('host', baCompileRun, '42');
  Created.Clear;
  CreateNewProject(Templates + 'WinAnim.template', Folder + 'Bitmap Example.dev', 'Bitmap Example', False, '', Created, False);
  Test('Bitmap Example', baCompile);
  Created.Clear;
  Folder := Root + 'OpenMP 東京\';
  ForceDirectories(Folder);
  CreateNewProject(Templates + 'OpenMP.template', Folder + 'Parallel.dev', 'Parallel', True, '', Created, False);
  Test('Parallel', baCompileRun);
  Check(Failures = 0, IntToStr(Failures) + ' compatibility checks failed');
end;

var Profile: TdevCompilerSet; Cpp: Boolean;
begin
  SetMultiByteConversionCodePage(CP_UTF8);
  SetMultiByteFileSystemCodePage(CP_UTF8);
  SetMultiByteRTLFileSystemCodePage(CP_UTF8);
  Templates := TemplateDirectory;
  Check(SameFileName(Templates, ExtractFilePath(ParamStr(0)) + 'Templates\'), 'Portable fallback escaped application folder');
  if ParamStr(1) = '--missing' then begin
    Check(Length(ListTemplates(Templates)) = 0, 'Unexpected templates');
    WriteLn('[PASS] No portable development fallback');
    Exit;
  end;
  Root := ExtractFilePath(ParamStr(0)) + 'projects-' + IntToStr(GetTickCount64) + '\';
  Check(CreateDir(ExcludeTrailingPathDelimiter(Root)), 'Disposable folder');
  Created := TStringList.Create;
  try
    if ParamCount = 0 then begin
      Safety;
      ExistingResources;
      OutputAliases;
      GenerateAll;
      PythonStarter('');
    end else if ParamStr(1) = '--python' then PythonStarter(ParamStr(2))
    else begin
      Profile := TdevCompilerSet.Create(ParamStr(2), ParamStr(1) = 'llvm-mingw');
      try
        for Cpp := False to True do begin
          Build(Cpp, True, Profile);
          Build(Cpp, False, Profile);
        end;
        Compatibility(Profile);
      finally Profile.Free end;
    end;
    // FreeOnTerminate workers resume after the completion callback. Keep
    // the console harness alive for the last queued delivery before RTL exit.
    CheckSynchronize(50);
    WriteLn('[PASS] ', Checks, ' project checks');
  finally Created.Free end;
end.
