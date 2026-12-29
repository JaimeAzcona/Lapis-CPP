// SPDX-License-Identifier: GPL-2.0-or-later
// LCL build coordinator. Keep project discovery and process execution in
// the same units used by TCompiler in the Delphi application.
unit LclBuild;

{$mode delphi}{$H+}

interface

uses Windows, Classes, SysUtils, CompilerProfile, ProcessRun, DevProject;

type
  // baSyntax: Execute > Syntax Check Current File; baClean: Execute > Clean.
  TBuildAction = (baCompile, baRun, baCompileRun, baRebuild, baDebug, baSyntax, baClean);
  TBuildStage = (bsIdle, bsInstall, bsProject, bsConfigure, bsCompile, bsRun);
  TBuild = class
  private
    FWorker: TProcessRun;
    FStage, FLastStage: TBuildStage;
    FAction: TBuildAction;
    FProfile: TdevCompilerSet;
    FFile, FRoot, FBuild, FExe, FCMake, FTools, FWork: String;
    FStagedExe: String;
    FProject: TDevProject;
    FCommands: TStringList;
    FManifest, FInstallDir, FVcpkg: String;
    FLog: TRunLineEvent;
    FDone: TRunDoneEvent;
    function LinkOutput: String;
    procedure DiscardStagedExe(Published: Boolean = False);
    procedure PublishStagedExe;
    procedure StartTool(Stage: TBuildStage; const Command: String);
    procedure StartProcess(Stage: TBuildStage; const Command, PathPrefix: String; const Env: array of String);
    function Paused(const Command: String): String;
    procedure ProjectBuild;
    procedure Build;
    function SyntaxOrClean: Boolean;
    procedure Run;
    procedure Finished(Code: DWORD; Cancelled: Boolean);
  public
    UseCMake, CaptureOutput, ConsolePause: Boolean;
    CMakePath, VcpkgPath: String;
    RunParams: String; // Execute > Parameters for single files; projects keep theirs in the .dev
    OnLines: TRunLinesEvent; // optional batch receiver for output (see TProcessRun.OnLines)
    function VcpkgRoot: String;
    constructor Create(const Tools: String; Log: TRunLineEvent; Done: TRunDoneEvent);
    destructor Destroy; override;
    procedure Start(Profile: TdevCompilerSet; const FileName: String; Action: TBuildAction; Project: TDevProject);
    // Runs Script with Interpreter in Dir. No shell and no compiler PATH: the interpreter's
    // folder goes in front of PATH and Env (NAME=value) applies to the child only.
    procedure RunPython(const Interpreter, Script, Args, Dir: String; const Env: array of String);
    procedure Cancel;
    function CMakeRootFor(const FileName: String): String;
    property Target: String read FExe;
    property WorkDir: String read FWork;
    property Profile: TdevCompilerSet read FProfile;
    property Project: TDevProject read FProject;
    property Action: TBuildAction read FAction;
    property LastStage: TBuildStage read FLastStage;
    property Stage: TBuildStage read FStage;
  end;

implementation

uses CMakeSupport, VcpkgSupport, StrUtils, PythonEnvironment, ProjectTypes;

function TBuild.CMakeRootFor(const FileName: String): String;
begin
  Result := '';
  if UseCMake and (FileName <> '') and SameFileName(FileName, FFile) and (FProject = nil) then
    Result := FRoot;
end;

function IsSingleSource(const Name: String): Boolean;
begin
  Result := MatchText(ExtractFileExt(Name), ['.c', '.cpp', '.cc', '.cxx']);
end;

function Q(const S: String): String;
begin
  Result := '"' + S + '"';
end;

function CMakeCompiler(const Driver: String; Clang: Boolean): String;
var Option: String;
begin
  Result := Driver;
  Option := BuildDriverOption(Driver, Clang);
  // CMake accepts a list containing the compiler and its required arguments.
  // This keeps the GNU option on both ABI probes and ordinary builds.
  if Option <> '' then Result := BuildProgram(Driver) + ';' + Option;
end;

constructor TBuild.Create(const Tools: String; Log: TRunLineEvent; Done: TRunDoneEvent);
begin
  inherited Create;
  UseCMake := True;
  FTools := IncludeTrailingPathDelimiter(Tools);
  if DirectoryExists(ExtractFilePath(ParamStr(0)) + 'Tools') then
    FTools := ExtractFilePath(ParamStr(0)) + 'Tools\';
  FCommands := TStringList.Create;
  FLog := Log;
  FDone := Done;
end;

destructor TBuild.Destroy;
begin
  FCommands.Free;
  inherited;
end;

function TBuild.VcpkgRoot: String;
begin
  // Prefer the configured folder, VCPKG_ROOT or the portable installation.
  Result := FindVcpkgRoot(VcpkgPath);
  if (Result = '') and not DirectoryExists(ExtractFilePath(ParamStr(0)) + 'Tools') then
    Result := FindVcpkgRoot(ExtractFileDir(ExcludeTrailingPathDelimiter(FTools)) + '\vcpkg');
end;

// WinLibs ld can silently create a different file when passed a non-ASCII
// output name. Use a relative argument in Unicode folders. For a Unicode
// executable name, link privately then publish it with a wide Windows call.
function TBuild.LinkOutput: String;
var Id: TGUID; Dir, Name, Leaf: String;
begin
  Result := FExe;
  // Always create a fresh static archive. A failed compile or ar must
  // neither remove the previous archive nor retain obsolete members.
  if Assigned(FProject) and (FProject.Options.typ = dptStat) then Leaf := 'library.a'
  else begin
    if FProfile.IsClang or (Length(FExe) = Length(UTF8Decode(FExe))) or
      not SameText(ExtractFileExt(FExe), '.exe') then Exit;
    Name := ExtractRelativePath(IncludeTrailingPathDelimiter(FWork), FExe);
    if Length(Name) = Length(UTF8Decode(Name)) then begin
      if ExtractFileDrive(Name) = '' then Exit('.\' + Name);
      Exit;
    end;
    Leaf := 'program.exe';
  end;
  CreateGUID(Id);
  Name := 'lapis-' + GUIDToString(Id);
  Dir := IncludeTrailingPathDelimiter(FWork) + Name;
  if not CreateDirectoryW(PWideChar(UTF8Decode(Dir)), nil) then RaiseLastOSError;
  FStagedExe := Dir + '\' + Leaf;
  Result := '.\' + Name + '\' + Leaf;
end;

procedure TBuild.DiscardStagedExe(Published: Boolean);
begin
  if FStagedExe = '' then Exit;
  if not Published then SysUtils.DeleteFile(FStagedExe);
  RemoveDir(ExtractFileDir(FStagedExe));
  FStagedExe := '';
end;

procedure TBuild.PublishStagedExe;
var
  Id: TGUID;
  Source, Target, CopyDir, CopyPath: UnicodeString;
  Error: DWORD;
const
  MoveFlags = MOVEFILE_REPLACE_EXISTING or $8 {MOVEFILE_WRITE_THROUGH};
begin
  Source := UTF8Decode(FStagedExe);
  Target := UTF8Decode(FExe);
  if MoveFileExW(PWideChar(Source), PWideChar(Target), MoveFlags) then begin
    DiscardStagedExe(True);
    Exit;
  end;
  Error := GetLastError;
  if Error <> ERROR_NOT_SAME_DEVICE then RaiseLastOSError(Error);

  // Copy into a private directory on the destination volume, then rename.
  // A failed copy or replace must leave the previous build in place.
  CreateGUID(Id);
  CopyDir := UTF8Decode(ExtractFilePath(FExe) + 'lapis-' + GUIDToString(Id));
  if not CreateDirectoryW(PWideChar(CopyDir), nil) then RaiseLastOSError;
  CopyPath := CopyDir + '\output.tmp';
  try
    if not CopyFileW(PWideChar(Source), PWideChar(CopyPath), True) then RaiseLastOSError;
    if not MoveFileExW(PWideChar(CopyPath), PWideChar(Target), MoveFlags) then RaiseLastOSError;
  finally
    DeleteFileW(PWideChar(CopyPath));
    RemoveDirectoryW(PWideChar(CopyDir));
  end;
  DiscardStagedExe;
end;

procedure TBuild.ProjectBuild;
var Logs: TStringList; S: String;
begin
  Logs := TStringList.Create;
  try
    FCommands.Clear;
    try
      FProject.Plan(FProfile, FCommands, Logs, FAction = baDebug, LinkOutput);
      // A hand-written Makefile owns both the outputs and its clean rule.
      // Run the two goals in sequence even when -j is configured.
      if FProject.Options.UseCustomMakefile then
        case FAction of
          baClean: FCommands[0] := FCommands[0] + ' clean';
          baRebuild: FCommands.Insert(0, FCommands[0] + ' clean');
        end;
      for S in Logs do FLog(S);
      StartTool(bsProject, FCommands[0]);
    except
      DiscardStagedExe;
      raise;
    end;
  finally Logs.Free end;
end;

procedure TBuild.StartTool(Stage: TBuildStage; const Command: String);
var Prefix, Dir: String; Vars: TArray<String>;
begin
  Prefix := '';
  for Dir in FProfile.BinDir do
    if Trim(Dir) <> '' then Prefix := Prefix + BuildDirectory(Trim(Dir)) + ';';
  Vars := ['VCPKG_DISABLE_METRICS=1'];
  // Makefile assignments still take precedence over these defaults.
  if (Stage = bsProject) and FProject.Options.UseCustomMakefile then begin
    if GetEnvironmentVariable('CC') = '' then Vars := Vars + ['CC=' + BuildDriver(FProfile.CC, FProfile.IsClang)];
    if GetEnvironmentVariable('CXX') = '' then Vars := Vars + ['CXX=' + BuildDriver(FProfile.CXX, FProfile.IsClang)];
  end;
  StartProcess(Stage, Command, Prefix + FTools + 'ninja;' + FTools + 'cmake\bin', Vars);
end;

procedure TBuild.StartProcess(Stage: TBuildStage; const Command, PathPrefix: String; const Env: array of String);
var Dir: String;
begin
  FLog(Command);
  Dir := FWork;
  // LLVM-MinGW's GNU make can fail even on 'readdir .' in a Unicode
  // directory. Use the existing DOS alias for this child only, when present.
  if (Stage = bsProject) and (FProject.Options.UseCustomMakefile or (FCommands.Count = 1)) and
    (Length(Dir) <> Length(UTF8Decode(Dir))) and
    StartsText(Q(BuildProgram(FProfile.FindTool(FProfile.MakeName))) + ' ', Command) then
    Dir := BuildDirectory(Dir);
  FWorker := TProcessRun.Create(Command, Dir, PathPrefix, Env, FLog, Finished);
  FWorker.NewConsole := (Stage = bsRun) and not CaptureOutput;
  FWorker.OnLines := OnLines;
  FStage := Stage;
  FWorker.Start;
end;

// Wrap a console program in ConsolePauser when its own console window should stay open.
function TBuild.Paused(const Command: String): String;
var Pauser: String;
begin
  Result := Command;
  if CaptureOutput or not ConsolePause then Exit;
  Pauser := ExtractFilePath(ParamStr(0)) + 'ConsolePauser.exe';
  if FileExists(Pauser) then Result := Q(Pauser) + ' ' + Command
  else FLog('ConsolePauser.exe was not found. Running without a pause.');
end;

procedure TBuild.RunPython(const Interpreter, Script, Args, Dir: String; const Env: array of String);
var Vars: TArray<String>; I: Integer; Name: String;
begin
  if FStage <> bsIdle then Exit;
  if Interpreter = '' then
    raise Exception.Create('No Python interpreter found. Select one in Tools > Python Interpreter.');
  if not FileExists(Interpreter) then
    raise Exception.Create('The selected Python interpreter is missing: ' + Interpreter +
      '. Select another in Tools > Python Interpreter.');
  if not SameText(ExtractFileExt(Interpreter), '.exe') then
    raise Exception.Create('Select a Python executable (.exe) in Tools > Python Interpreter.');
  if not UsableInterpreter(Interpreter) then
    raise Exception.Create('The selected virtual environment is broken (missing or invalid pyvenv.cfg or base): ' + Interpreter +
      '. Recreate it or select another interpreter in Tools > Python Interpreter.');
  if not FileExists(Script) then raise Exception.Create('Cannot find ' + Script);
  if not DirectoryExists(Dir) then
    raise Exception.Create('The working directory does not exist: ' + Dir + '. Change it in Execute > Parameters.');
  Vars := nil;
  for I := 0 to High(Env) do begin
    Name := Copy(Env[I], 1, Pos('=', Env[I]) - 1);
    if (Trim(Name) = '') or (Name <> Trim(Name)) then
      raise Exception.Create('Environment entries need NAME=value: ' + Env[I]);
    Vars := Vars + [Env[I]];
  end;
  // Pipes have no console code page: keep output UTF-8 and unbuffered so it arrives in order.
  // A variable set in Env wins over these defaults.
  if CaptureOutput then Vars := ['PYTHONIOENCODING=utf-8', 'PYTHONUNBUFFERED=1'] + Vars;
  FProfile := nil;
  FProject := nil;
  FFile := Script;
  FAction := baRun;
  FRoot := '';
  FExe := Interpreter;
  FWork := Dir;
  StartProcess(bsRun, Paused(Q(Interpreter) + ' ' + Q(Script) + IfThen(Args <> '', ' ' + Args, '')),
    ExtractFileDir(Interpreter), Vars);
end;

procedure TBuild.Start(Profile: TdevCompilerSet; const FileName: String; Action: TBuildAction; Project: TDevProject);
var
  Ninja, Configure, Vcpkg, Driver: String;
begin
  if FStage <> bsIdle then Exit;
  FProfile := Profile;
  FFile := FileName;
  FAction := Action;
  FProject := Project;
  if Assigned(Profile) and not Profile.IsClang and (Length(Profile.CC) <> Length(UTF8Decode(Profile.CC))) then begin
    Driver := BuildProgram(Profile.CC);
    if Length(Driver) <> Length(UTF8Decode(Driver)) then
      FLog('This drive has no usable short path. If GNU tools fail to link, select a compiler installed in an ASCII path.');
  end;
  if Action in [baSyntax, baClean] then begin
    if SyntaxOrClean then Exit;
  end;
  if Assigned(FProject) then begin
    FRoot := '';
    with Profile.Flags(Project.Options.CompilerOptions, Action = baDebug) do
      if not Project.Options.UseCustomMakefile and (SyntaxOnly or Assembly) and
        (Action in [baRun, baCompileRun, baDebug]) then
        raise Exception.Create('Syntax-only and assembly builds have no executable. Use Compile.');
    FExe := Project.Target;
    FWork := Project.Root;
    if Action = baRun then begin Run; Exit end;
    FManifest := FWork + '\' + VCPKG_MANIFEST;
    if FileExists(FManifest) then begin
      FVcpkg := VcpkgRoot;
      if FVcpkg = '' then raise Exception.Create('Cannot find vcpkg for this project.');
      FInstallDir := VcpkgInstallRoot(FWork, Profile);
      if VcpkgNeedsInstall(FManifest, FInstallDir, FVcpkg) then begin
        FLog('Installing the packages in vcpkg.json');
        StartTool(bsInstall, VcpkgInstallCommand(FVcpkg, FWork, FInstallDir, VcpkgTriplet(Profile)));
        Exit;
      end;
    end;
    ProjectBuild;
    Exit;
  end;
  if UseCMake then FRoot := FindCMakeRoot(FFile) else FRoot := '';
  FWork := ExtractFileDir(FFile);
  if FRoot = '' then begin
    FExe := ChangeFileExt(FFile, '.exe');
    if SameFilePath(FExe, FFile) or not IsSingleSource(FFile) then
      raise Exception.Create('Select a C or C++ source file to compile.');
    if Action = baRun then Run else Build;
    Exit;
  end;
  FWork := FRoot;
  FBuild := CMakeBuildDir(FRoot, Profile);
  if Action = baRun then begin
    FExe := CMakeExecutableFor(FBuild, FFile);
    Run;
    Exit;
  end;
  if CMakePath <> '' then FCMake := CMakePath
  else FCMake := FindCMakeTool('cmake.exe', FTools + 'cmake\bin\cmake.exe', Profile);
  Ninja := FindCMakeTool('ninja.exe', FTools + 'ninja\ninja.exe', Profile);
  if (FCMake = '') or (Ninja = '') then raise Exception.Create('CMake and Ninja are required.');
  Configure := Q(FCMake) + ' -S ' + Q(FRoot) + ' -B ' + Q(FBuild) + ' -G Ninja ' +
    Q('-DCMAKE_C_COMPILER=' + CMakeCompiler(Profile.CC, Profile.IsClang)) + ' ' +
    Q('-DCMAKE_CXX_COMPILER=' + CMakeCompiler(Profile.CXX, Profile.IsClang)) +
    ' ' + Q('-DCMAKE_MAKE_PROGRAM=' + Ninja) + ' -DCMAKE_EXPORT_COMPILE_COMMANDS=ON';
  if FileExists(FRoot + '\' + VCPKG_MANIFEST) then begin
    Vcpkg := VcpkgRoot;
    if Vcpkg = '' then raise Exception.Create('Cannot find vcpkg for this manifest.');
    Configure := Configure + ' ' + Q('-DCMAKE_TOOLCHAIN_FILE=' + Vcpkg + 'scripts\buildsystems\vcpkg.cmake') +
      ' -DVCPKG_TARGET_TRIPLET=' + VcpkgTriplet(Profile) + ' -DVCPKG_HOST_TRIPLET=' + VcpkgTriplet(Profile);
  end;
  if FAction = baDebug then Configure := Configure + ' -DCMAKE_BUILD_TYPE=Debug'
  else Configure := Configure + ' -DCMAKE_BUILD_TYPE=Release';
  CMakeEnsureFileApiQuery(FBuild);
  StartTool(bsConfigure, Configure);
end;

// Syntax check of one file, or Clean of a project or single file. True when handled here;
// a CMake Clean goes on through Start (configure, then build --target clean).
function TBuild.SyntaxOrClean: Boolean;
var Path, Ext: String; Removed: Integer;
begin
  Result := True;
  Ext := LowerCase(ExtractFileExt(FFile));
  if FAction = baSyntax then begin
    if Assigned(FProject) then begin
      FWork := FProject.Root;
      StartTool(bsCompile, FProject.SyntaxCommand(FProfile, FFile));
      Exit;
    end;
    if not IsSingleSource(FFile) then
      raise Exception.Create('Select a C or C++ source file to check.');
    if UseCMake and (FindCMakeRoot(FFile) <> '') then
      raise Exception.Create('Syntax Check works on single files and .dev projects. Compile the CMake project instead.');
    FWork := ExtractFileDir(FFile);
    if Ext = '.c' then Path := BuildDriver(FProfile.CC, FProfile.IsClang)
    else Path := BuildDriver(FProfile.CXX, FProfile.IsClang);
    StartTool(bsCompile, Path + FProfile.CompileExtras(Ext = '.c') + ' -fsyntax-only ' + Q(FFile));
    Exit;
  end;
  // Clean: delete what a build writes, nothing else.
  if not Assigned(FProject) and UseCMake and (FindCMakeRoot(FFile) <> '') then Exit(False);
  Removed := 0;
  if Assigned(FProject) then begin
    if FProject.Options.UseCustomMakefile then begin
      FRoot := '';
      FWork := FProject.Root;
      FExe := FProject.Target;
      ProjectBuild;
      Exit;
    end;
    for Path in FProject.BuildOutputs(FProfile) do
      if FileExists(Path) then begin
        if not SysUtils.DeleteFile(Path) then raise Exception.Create('Could not delete ' + Path);
        FLog('Deleted ' + Path);
        Inc(Removed);
      end;
  end else begin
    Path := ChangeFileExt(FFile, '.exe');
    if SameFilePath(Path, FFile) or not IsSingleSource(FFile) then
      raise Exception.Create('Select a C or C++ source file to clean.');
    if FileExists(Path) then begin
      if not SysUtils.DeleteFile(Path) then raise Exception.Create('Could not delete ' + Path);
      FLog('Deleted ' + Path);
      Inc(Removed);
    end;
  end;
  if Removed = 0 then FLog('Nothing to clean.');
  FLastStage := bsIdle;
  FDone(0, False);
end;

procedure TBuild.Build;
var Command: String;
begin
  if FRoot <> '' then begin
    Command := Q(FCMake) + ' --build ' + Q(FBuild);
    if FAction = baRebuild then Command := Command + ' --clean-first';
    if FAction = baClean then Command := Command + ' --target clean';
  end else begin
    if ExtractFileExt(FFile) = '.c' then Command := BuildDriver(FProfile.CC, FProfile.IsClang)
    else Command := BuildDriver(FProfile.CXX, FProfile.IsClang);
    if FAction = baDebug then Command := Command + ' -g3 -O0 -D__DEBUG__';
    Command := Command + FProfile.CompileExtras(ExtractFileExt(FFile) = '.c');
    Command := Command + ' ' + Q(FFile) + ' -o ' + Q(LinkOutput);
    Command := Command + FProfile.LinkExtras;
  end;
  try
    StartTool(bsCompile, Command);
  except
    DiscardStagedExe;
    raise;
  end;
end;

// As in Utils.ProgramHasConsole, read the subsystem. The field offset is
// shared by PE32 and PE32+, independent of the bitness of the IDE.
function ProgramHasConsole(const Path: String): Boolean;
var F: TFileStream; Offset, Signature: DWORD; Magic, Subsystem: Word;
begin
  Result := False;
  F := TFileStream.Create(Path, fmOpenRead or fmShareDenyNone);
  try
    if F.Size < 64 then Exit;
    F.Position := $3C;
    F.ReadBuffer(Offset, SizeOf(Offset));
    if Int64(Offset) + 24 + 70 > F.Size then Exit;
    F.Position := Offset;
    F.ReadBuffer(Signature, SizeOf(Signature));
    if Signature <> $4550 then Exit;
    F.Position := Offset + 24;
    F.ReadBuffer(Magic, SizeOf(Magic));
    if (Magic <> $10B) and (Magic <> $20B) then Exit;
    F.Position := Offset + 24 + 68;
    F.ReadBuffer(Subsystem, SizeOf(Subsystem));
    Result := Subsystem = IMAGE_SUBSYSTEM_WINDOWS_CUI;
  finally F.Free end;
end;

procedure TBuild.Run;
var Command, Exe, Args, Dir: String;
begin
  if not FileExists(FExe) then raise Exception.Create('Compile the program before running it.');
  Exe := FExe;
  Args := RunParams;
  if Assigned(FProject) then begin
    // Static libraries cannot run; a DLL runs its host application (Compiler.Run).
    FProject.RunCommand(Exe, Args, Dir);
    FWork := Dir;
  end;
  Command := Q(Exe);
  if Args <> '' then Command := Command + ' ' + Args;
  if ProgramHasConsole(Exe) then Command := Paused(Command);
  StartTool(bsRun, Command);
end;

procedure TBuild.Finished(Code: DWORD; Cancelled: Boolean);
var Previous: TBuildStage;
begin
  Previous := FStage;
  FLastStage := Previous;
  FStage := bsIdle;
  FWorker := nil;
  if (Code = 0) and not Cancelled then
    try
      if Previous = bsInstall then begin
        VcpkgMarkInstalled(FManifest, FInstallDir, FVcpkg);
        ProjectBuild;
        Exit;
      end;
      if Previous = bsProject then begin
        FCommands.Delete(0);
        if FCommands.Count > 0 then begin
          StartTool(bsProject, FCommands[0]);
          Exit;
        end;
        Previous := bsCompile;
      end;
      if Previous = bsConfigure then begin
        Build;
        Exit;
      end;
      if (Previous = bsCompile) and (FStagedExe <> '') then PublishStagedExe;
      if (Previous = bsCompile) and (FAction in [baCompileRun, baDebug]) then begin
        if FRoot <> '' then FExe := CMakeExecutableFor(FBuild, FFile);
        if FAction = baCompileRun then begin Run; Exit end;
      end;
    except
      on E: Exception do begin
        FLog(E.Message);
        Code := 1;
      end;
    end;
  DiscardStagedExe;
  FDone(Code, Cancelled);
end;

procedure TBuild.Cancel;
begin
  if Assigned(FWorker) then FWorker.Cancel;
end;

end.
