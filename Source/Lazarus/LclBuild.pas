// SPDX-License-Identifier: GPL-2.0-or-later
// LCL build coordinator. Keep project discovery and process execution in
// the same units used by TCompiler in the Delphi application.
unit LclBuild;

{$mode delphi}{$H+}

interface

uses Windows, Classes, SysUtils, CompilerProfile, ProcessRun;

type
  TBuildAction = (baCompile, baRun, baCompileRun, baRebuild);
  TBuildStage = (bsIdle, bsConfigure, bsCompile, bsRun);
  TBuild = class
  private
    FWorker: TProcessRun;
    FStage: TBuildStage;
    FAction: TBuildAction;
    FProfile: TdevCompilerSet;
    FFile, FRoot, FBuild, FExe, FCMake, FTools, FWork: String;
    FLog: TRunLineEvent;
    FDone: TRunDoneEvent;
    procedure StartTool(Stage: TBuildStage; const Command: String);
    procedure Build;
    procedure Run;
    procedure Finished(Code: DWORD; Cancelled: Boolean);
  public
    constructor Create(const Tools: String; Log: TRunLineEvent; Done: TRunDoneEvent);
    procedure Start(Profile: TdevCompilerSet; const FileName: String; Action: TBuildAction);
    procedure Cancel;
    property Stage: TBuildStage read FStage;
  end;

implementation

uses CMakeSupport, VcpkgSupport;

function Q(const S: String): String;
begin
  Result := '"' + S + '"';
end;

constructor TBuild.Create(const Tools: String; Log: TRunLineEvent; Done: TRunDoneEvent);
begin
  inherited Create;
  FTools := IncludeTrailingPathDelimiter(Tools);
  if DirectoryExists(ExtractFilePath(ParamStr(0)) + 'Tools') then
    FTools := ExtractFilePath(ParamStr(0)) + 'Tools\';
  FLog := Log;
  FDone := Done;
end;

procedure TBuild.StartTool(Stage: TBuildStage; const Command: String);
begin
  FLog(Command);
  FWorker := TProcessRun.Create(Command, FWork, FProfile.BinDir[0] + ';' +
    FTools + 'ninja;' + FTools + 'cmake\bin', ['VCPKG_DISABLE_METRICS=1'], FLog, Finished);
  FStage := Stage;
  FWorker.Start;
end;

procedure TBuild.Start(Profile: TdevCompilerSet; const FileName: String; Action: TBuildAction);
var
  Ninja, Configure, Vcpkg: String;
begin
  if FStage <> bsIdle then Exit;
  FProfile := Profile;
  FFile := FileName;
  FAction := Action;
  FRoot := FindCMakeRoot(FFile);
  FWork := ExtractFileDir(FFile);
  if FRoot = '' then begin
    FExe := ChangeFileExt(FFile, '.exe');
    if SameFilePath(FExe, FFile) or
       not (SameText(ExtractFileExt(FFile), '.c') or SameText(ExtractFileExt(FFile), '.cpp') or
            SameText(ExtractFileExt(FFile), '.cc') or SameText(ExtractFileExt(FFile), '.cxx')) then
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
  FCMake := FindCMakeTool('cmake.exe', FTools + 'cmake\bin\cmake.exe', Profile);
  Ninja := FindCMakeTool('ninja.exe', FTools + 'ninja\ninja.exe', Profile);
  if (FCMake = '') or (Ninja = '') then raise Exception.Create('CMake and Ninja are required.');
  Configure := Q(FCMake) + ' -S ' + Q(FRoot) + ' -B ' + Q(FBuild) + ' -G Ninja ' +
    Q('-DCMAKE_C_COMPILER=' + Profile.CC) + ' ' + Q('-DCMAKE_CXX_COMPILER=' + Profile.CXX) +
    ' ' + Q('-DCMAKE_MAKE_PROGRAM=' + Ninja) + ' -DCMAKE_EXPORT_COMPILE_COMMANDS=ON';
  if FileExists(FRoot + '\' + VCPKG_MANIFEST) then begin
    Vcpkg := FindVcpkgRoot(ExtractFileDir(ExcludeTrailingPathDelimiter(FTools)) + '\vcpkg');
    if Vcpkg = '' then raise Exception.Create('Cannot find vcpkg for this manifest.');
    Configure := Configure + ' ' + Q('-DCMAKE_TOOLCHAIN_FILE=' + Vcpkg + 'scripts\buildsystems\vcpkg.cmake') +
      ' -DVCPKG_TARGET_TRIPLET=' + VcpkgTriplet(Profile) + ' -DVCPKG_HOST_TRIPLET=' + VcpkgTriplet(Profile);
  end;
  CMakeEnsureFileApiQuery(FBuild);
  StartTool(bsConfigure, Configure);
end;

procedure TBuild.Build;
var Command: String;
begin
  if FRoot <> '' then begin
    Command := Q(FCMake) + ' --build ' + Q(FBuild);
    if FAction = baRebuild then Command := Command + ' --clean-first';
  end else begin
    if ExtractFileExt(FFile) = '.c' then Command := Q(FProfile.CC)
    else Command := Q(FProfile.CXX);
    Command := Command + ' ' + Q(FFile) + ' -o ' + Q(FExe);
  end;
  StartTool(bsCompile, Command);
end;

procedure TBuild.Run;
begin
  if not FileExists(FExe) then raise Exception.Create('Compile the program before running it.');
  StartTool(bsRun, Q(FExe));
end;

procedure TBuild.Finished(Code: DWORD; Cancelled: Boolean);
var Previous: TBuildStage;
begin
  Previous := FStage;
  FStage := bsIdle;
  FWorker := nil;
  if (Code = 0) and not Cancelled then
    try
      if Previous = bsConfigure then begin
        Build;
        Exit;
      end;
      if (Previous = bsCompile) and (FAction = baCompileRun) then begin
        if FRoot <> '' then FExe := CMakeExecutableFor(FBuild, FFile);
        Run;
        Exit;
      end;
    except
      on E: Exception do begin
        FLog(E.Message);
        Code := 1;
      end;
    end;
  FDone(Code, Cancelled);
end;

procedure TBuild.Cancel;
begin
  if Assigned(FWorker) then FWorker.Cancel;
end;

end.
