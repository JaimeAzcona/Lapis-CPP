// SPDX-License-Identifier: GPL-2.0-or-later
unit PythonDebugRunnerTests;
{$mode delphi}{$H+}{$codepage utf8}
interface
type TRunnerCheck = procedure(Ok: Boolean; const Msg: String);
procedure FakePython;
procedure RunnerTests(Check: TRunnerCheck);

implementation
uses Windows, SysUtils, Classes, fpjson, PythonEnvironment, PythonDebugRunner, DapProtocol,
  PythonPackages;

type
  TReceiver = class
    Logs: String;
    procedure Message(O: TJSONObject);
    procedure Log(const S: String);
  end;

procedure TReceiver.Message(O: TJSONObject);
begin Logs := Logs + 'unexpected message'; end;
procedure TReceiver.Log(const S: String);
begin Logs := Logs + S + LineEnding; end;

procedure WriteText(const Path, Text: String);
var F: TFileStream;
begin
  F := TFileStream.Create(Path, fmCreate);
  try if Text <> '' then F.WriteBuffer(Text[1],Length(Text)); finally F.Free end;
end;

function ReadText(const Path: String): String;
var F: TFileStream;
begin
  F := TFileStream.Create(Path, fmOpenRead or fmShareDenyNone);
  try SetLength(Result,F.Size); if Length(Result)>0 then F.ReadBuffer(Result[1],Length(Result)); finally F.Free end;
end;

procedure FakePython;
var Dir, Cmd: String; WideCmd, WideExe: UnicodeString; SI: TStartupInfoW; PI: TProcessInformation; N: DWORD;
begin
  if ParamStr(1)='--runner-child' then begin Sleep(30000); Halt(0) end;
  Dir := ExtractFileDir(ParamStr(0))+'\';
  WriteText(Dir+'started.txt',IntToStr(GetCurrentProcessId));
  if ParamStr(ParamCount)='crash' then begin
    Cmd := 'deliberate crash';
    WriteFile(GetStdHandle(STD_ERROR_HANDLE),Cmd[1],Length(Cmd),N,nil);
    Halt(19);
  end;
  if ParamStr(ParamCount)='hang' then begin
    FillChar(SI,SizeOf(SI),0); SI.cb := SizeOf(SI);
    FillChar(PI,SizeOf(PI),0);
    Cmd := QuotePackageArgument(ParamStr(0))+' --runner-child';
    WideCmd := UTF8Decode(Cmd); WideExe := UTF8Decode(ParamStr(0)); UniqueString(WideCmd);
    if not CreateProcessW(PWideChar(WideExe),PWideChar(WideCmd),nil,nil,False,CREATE_NO_WINDOW,nil,nil,SI,PI) then Halt(20);
    WriteText(Dir+'child.txt',IntToStr(PI.dwProcessId));
    CloseHandle(PI.hThread); CloseHandle(PI.hProcess);
    Sleep(30000);
  end;
  Halt(21);
end;

procedure RunnerTests(Check: TRunnerCheck);
var Base, One, Two, Kit, Script, Exe, Logs: String;
  A, B: TPythonSettings;
  R, Other: TPythonDebugRunner;
  Sink: TReceiver;
  Deadline: QWord;
  Done, OtherDone, Failed: Boolean;
  Child: THandle;
  procedure CopySelf(const Dest: String);
  var Src, OutFile: TFileStream;
  begin
    Src := TFileStream.Create(ParamStr(0),fmOpenRead or fmShareDenyNone);
    try
      OutFile := TFileStream.Create(Dest,fmCreate);
      try OutFile.CopyFrom(Src,0) finally OutFile.Free end;
    finally Src.Free end;
  end;
  procedure Reject(const Settings: TPythonSettings; const KitPath: String; const LabelText: String);
  var Test: TPythonDebugRunner; Bad: Boolean;
  begin
    Test := nil; Bad := False;
    try
      try Test := TPythonDebugRunner.Create(Settings,Script,Base,KitPath,False,Sink.Message,Sink.Log)
      except on EDapError do Bad := True end;
      Check(Bad,LabelText);
    finally Test.Free end;
  end;
  procedure Finish(var Runner: TPythonDebugRunner);
  begin
    Runner.Free; Runner := nil;
  end;
begin
  Base := ExtractFileDir(ParamStr(0))+'\runner-test-'+IntToStr(GetCurrentProcessId)+'-ü';
  One := Base+'\one ü'; Two := Base+'\two';
  Kit := Base+'\kit'; Script := Base+'\target ü.py';
  if DirectoryExists(Base) then raise Exception.Create('Runner test directory already exists.');
  ForceDirectories(One); ForceDirectories(Two); ForceDirectories(Kit);
  Sink := TReceiver.Create; R := nil; Other := nil;
  try
    WriteText(Script,'pass');
    WriteText(Kit+'\adapter.py','fixture');
    WriteText(Kit+'\debuggee.py','fixture');
    CopySelf(One+'\python.exe'); CopySelf(Two+'\python.exe');
    A.Root := Base; A.Interpreter := One+'\missing.exe'; A.Args := ''; A.Env := nil;
    Reject(A,Kit,'missing selected interpreter refused without fallback');
    A.Interpreter := 'python.exe';
    Reject(A,Kit,'missing relative interpreter refused');
    ForceDirectories(Base+'\moved\Scripts');
    CopySelf(Base+'\moved\Scripts\python.exe');
    WriteText(Base+'\moved\pyvenv.cfg','home = '+Base+'\missing');
    A.Interpreter := Base+'\moved\Scripts\python.exe';
    Reject(A,Kit,'moved venv with missing base refused');
    A.Interpreter := One+'\python.exe';
    Reject(A,Base+'\missing-kit','missing kit refused');
    Check(not FileExists(One+'\started.txt') and not FileExists(Two+'\started.txt'),
      'validation never launches another interpreter');
    A.Args := 'hang'; A.Env := ['LAPIS_TEST_SECRET=private-test-value'];
    B := A; B.Root := Base; B.Interpreter := Two+'\python.exe'; B.Args := 'crash';
    R := TPythonDebugRunner.Create(A,Script,Base,Kit,False,Sink.Message,Sink.Log);
    Other := TPythonDebugRunner.Create(B,Script,Base,Kit,False,Sink.Message,Sink.Log);
    A.Interpreter := B.Interpreter; A.Root := Two;
    Check((R.Exe=One+'\python.exe') and (R.Root=Base) and (Other.Exe=Two+'\python.exe'),
      'independent captured roots and executables');
    Deadline := GetTickCount64+DapStartupMS+5000;
    Done := False; OtherDone := False;
    while not (Done and OtherDone) and (GetTickCount64<Deadline) do begin
      if not Done then Done := R.Poll;
      if not OtherDone then OtherDone := Other.Poll;
      Sleep(10);
    end;
    Check(Done and OtherDone,'startup timeout and crash finish within deadline');
    Check(Pos('timed out',Sink.Logs)>0,'startup timeout reported: '+Sink.Logs);
    Check((Pos('19',Sink.Logs)>0) and (Pos('deliberate crash',Sink.Logs)>0),'adapter crash and stderr reported');
    Check(Pos('private-test-value',Sink.Logs)=0,'environment secret absent from logs');
    Check(FileExists(One+'\started.txt') and FileExists(Two+'\started.txt'),'both selected interpreters launched');
    Check(FileExists(One+'\child.txt') and not FileExists(Two+'\child.txt'),'only hanging interpreter spawned child');
    Child := OpenProcess(SYNCHRONIZE,False,StrToInt(ReadText(One+'\child.txt')));
    if Child <> 0 then begin
      try Check(WaitForSingleObject(Child,3000)=WAIT_OBJECT_0,'timeout removes owned descendant')
      finally CloseHandle(Child) end;
    end else Check(True,'owned descendant already exited');
    Finish(R); Finish(Other);
    DeleteFile(One+'\started.txt'); DeleteFile(One+'\child.txt');
    Sink.Logs := '';
    A.Root := Base; A.Interpreter := One+'\python.exe'; A.Args := 'hang';
    R := TPythonDebugRunner.Create(A,Script,Base,Kit,False,Sink.Message,Sink.Log);
    Deadline := GetTickCount64+5000;
    while not FileExists(One+'\child.txt') and (GetTickCount64<Deadline) do begin R.Poll; Sleep(10) end;
    Check(FileExists(One+'\child.txt'),'cancel fixture started');
    R.Stop; Done := False; Deadline := GetTickCount64+5000;
    while not Done and (GetTickCount64<Deadline) do begin Done := R.Poll; Sleep(10) end;
    Check(Done,'cancellation finishes within deadline');
    Child := OpenProcess(SYNCHRONIZE,False,StrToInt(ReadText(One+'\child.txt')));
    if Child <> 0 then begin
      try Check(WaitForSingleObject(Child,3000)=WAIT_OBJECT_0,'cancel removes owned descendant')
      finally CloseHandle(Child) end;
    end else Check(True,'cancelled descendant already exited');
  finally
    Finish(R); Finish(Other); Sink.Free;
    DeleteFile(One+'\started.txt'); DeleteFile(One+'\child.txt'); DeleteFile(Two+'\started.txt');
    DeleteFile(One+'\python.exe'); DeleteFile(Two+'\python.exe');
    DeleteFile(Base+'\moved\Scripts\python.exe'); DeleteFile(Base+'\moved\pyvenv.cfg');
    RemoveDir(Base+'\moved\Scripts'); RemoveDir(Base+'\moved');
    DeleteFile(Kit+'\adapter.py'); DeleteFile(Kit+'\debuggee.py'); DeleteFile(Script);
    RemoveDir(One); RemoveDir(Two); RemoveDir(Kit); RemoveDir(Base);
  end;
end;
end.
