// SPDX-License-Identifier: GPL-2.0-or-later
unit IdePolishBuildTests;

{$mode delphi}{$H+}

interface

uses Classes, SysUtils, Windows, fpcunit, testregistry, LclBuild;

type
  TBuildTests = class(TTestCase)
  private
    FDir, FLog: String;
    FBuild: TBuild;
    FDone, FCancelled: Boolean;
    FCode: DWORD;
    procedure Line(const S: String);
    procedure Finish(Code: DWORD; Cancelled: Boolean);
    procedure RunCompiler(Stop: Boolean);
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure EnvironmentOverridesCaptureDefaults;
    procedure CleanRefusesUnrelatedExecutable;
    procedure CompilerFailureAfterClosingOutput;
    procedure CancelAfterClosingOutput;
  end;

implementation

uses CompilerProfile, FpcFiles, ProcessRun;

procedure TBuildTests.EnvironmentOverridesCaptureDefaults;
var Entry, Env: String; Count: Integer;
begin
  Env := BuildEnvironment('', ['PYTHONIOENCODING=utf-8', 'PythonIOEncoding=ascii', 'KEY=a=b', 'invalid', '=empty']);
  Count := 0;
  for Entry in Env.Split([#0]) do
    if SameText(Copy(Entry, 1, Pos('=', Entry) - 1), 'PYTHONIOENCODING') then begin
      Inc(Count);
      AssertEquals('PythonIOEncoding=ascii', Entry);
    end;
  AssertEquals(1, Count);
  AssertTrue(Pos(#0'KEY=a=b'#0, Env) > 0);
  AssertEquals(0, Pos(#0'invalid'#0, Env));
  AssertEquals(0, Pos(#0'=empty'#0, Env));
end;

// Act as the compiler, checking the exact argument boundaries and working
// directory. Closing the last pipe writer does not end this process.
procedure CompilerPeer;
var OutH, ErrH: THandle; S: RawByteString; Written: DWORD;
begin
  if (ParamCount <> 4) or (ParamStr(2) <> GetCurrentDir + '\my program.cpp') or
    (ParamStr(3) <> '-o') or (ParamStr(4) <> GetCurrentDir + '\my program.exe') then Halt(21);
  OutH := GetStdHandle(STD_OUTPUT_HANDLE);
  ErrH := GetStdHandle(STD_ERROR_HANDLE);
  S := 'compiler diagnostic'#10;
  Windows.WriteFile(ErrH, S[1], Length(S), Written, nil);
  CloseHandle(ErrH);
  if OutH <> ErrH then CloseHandle(OutH);
  // Outlive the old five-second post-EOF timeout. Terminating a compiled
  // program uses the same worker as terminating a compiler.
  Sleep(5500);
  Halt(37);
end;

procedure TBuildTests.SetUp;
var ID: TGUID;
begin
  CreateGUID(ID);
  FDir := ExtractFilePath(ParamStr(0)) + 'compiler path ' + GUIDToString(ID);
  if not CreateDir(FDir) then RaiseLastOSError;
  FBuild := TBuild.Create(FDir, Line, Finish);
  FBuild.UseCMake := False;
  FBuild.CaptureOutput := True;
end;

procedure TBuildTests.TearDown;
begin
  FBuild.Free;
  SysUtils.DeleteFile(FDir + '\gcc.exe');
  SysUtils.DeleteFile(FDir + '\g++.exe');
  SysUtils.DeleteFile(FDir + '\my program.cpp');
  SysUtils.DeleteFile(FDir + '\my program.txt');
  SysUtils.DeleteFile(FDir + '\my program.exe');
  RemoveDir(FDir);
end;

procedure TBuildTests.Line(const S: String);
begin
  FLog := FLog + S + LineEnding;
end;

procedure TBuildTests.Finish(Code: DWORD; Cancelled: Boolean);
begin
  FDone := True;
  FCancelled := Cancelled;
  FCode := Code;
end;

procedure TBuildTests.CleanRefusesUnrelatedExecutable;
var Doc, Exe, Error: String;
begin
  Doc := FDir + '\my program.txt';
  Exe := ChangeFileExt(Doc, '.exe');
  TFile.WriteAllText(Doc, 'notes');
  TFile.WriteAllText(Exe, 'unrelated');
  Error := '';
  try FBuild.Start(nil, Doc, baClean, nil)
  except on E: Exception do Error := E.Message end;
  AssertTrue('Unrelated executable must survive Clean', FileExists(Exe));
  AssertEquals('unrelated', TFile.ReadAllText(Exe));
  AssertTrue(Pos('C or C++', Error) > 0);
  Doc := ChangeFileExt(Doc, '.cpp');
  TFile.WriteAllText(Doc, 'int main() {}');
  FBuild.Start(nil, Doc, baClean, nil);
  AssertTrue(FDone and (FCode = 0) and not FileExists(Exe));
end;

procedure TBuildTests.RunCompiler(Stop: Boolean);
var Profile: TdevCompilerSet; Source: String; Deadline: QWord;
  procedure CopyRunner(const Name: String);
  begin
    if not CopyFileW(PWideChar(UTF8Decode(ParamStr(0))), PWideChar(UTF8Decode(FDir + '\' + Name)), True) then
      RaiseLastOSError;
  end;
begin
  CopyRunner('gcc.exe');
  CopyRunner('g++.exe');
  Source := FDir + '\my program.cpp';
  TFile.WriteAllText(Source, 'bad source');
  Profile := TdevCompilerSet.Create(FDir, False);
  try
    Profile.CompOpt := '--polish-compiler-peer';
    FBuild.Start(Profile, Source, baCompileRun, nil);
    Deadline := GetTickCount64 + 15000;
    while not FDone and (GetTickCount64 < Deadline) do begin
      CheckSynchronize(20);
      if Stop and not FDone and (Pos('compiler diagnostic', FLog) > 0) then begin
        // Let the worker observe EOF before requesting cancellation.
        Sleep(200);
        FBuild.Cancel;
        Stop := False;
      end;
    end;
    if not FDone then begin
      FBuild.Cancel;
      while not FDone do CheckSynchronize(20);
      Fail('Compiler did not terminate');
    end;
    AssertTrue(FLog, Pos('compiler diagnostic', FLog) > 0);
    AssertTrue(FBuild.Stage = bsIdle);
    AssertTrue(FBuild.LastStage = bsCompile);
  finally Profile.Free end;
end;

procedure TBuildTests.CompilerFailureAfterClosingOutput;
begin
  RunCompiler(False);
  AssertFalse(FCancelled);
  AssertEquals('Report the actual compiler exit code', 37, Integer(FCode));
end;

procedure TBuildTests.CancelAfterClosingOutput;
begin
  RunCompiler(True);
  AssertTrue(FCancelled);
  AssertEquals('Stop must terminate the process even after EOF', 1, Integer(FCode));
end;

initialization
  if ParamStr(1) = '--polish-compiler-peer' then CompilerPeer;
  RegisterTest(TBuildTests);
end.
