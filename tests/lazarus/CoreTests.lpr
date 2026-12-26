// SPDX-License-Identifier: GPL-2.0-or-later
program CoreTests;

{$mode delphi}{$H+}{$codepage utf8}

uses SysUtils, Classes, IniFiles, StrUtils, Math, ShellApi, Windows, DebugReader, EditorPositions, CompileCommands, FpcFiles,
  CompilerProfile, ProjectTypes, CMakeSupport, VcpkgSupport, Process, fpjson, jsonparser, ProcessRun, LspTestPeer, LspWorkspace, LspClient, LspSync, LspCapabilities, FpcJsonAccess,
  ProjectTemplates, DevProject, ConPtySession, TerminalScreen, TerminalKeys, PythonPackages, PythonPackageRunner, DapProtocol, DapTransport, PythonDebugRunnerTests, PythonDebugInspection, SpiderTests;

var
  Checks: Integer;

procedure Check(Ok: Boolean; const Msg: String);
begin
  if not Ok then raise Exception.Create(Msg);
  Inc(Checks);
end;

type
  TRefuseJob = class(TDapTransport)
    function Contain(Job, ProcessHandle: THandle): Boolean; override;
  end;

function TRefuseJob.Contain(Job, ProcessHandle: THandle): Boolean;
begin Result := False end;

procedure FakeDap;
var Buf: array[0..511] of Byte; N: DWORD; S: String;
begin
  if not ReadFile(GetStdHandle(STD_INPUT_HANDLE),Buf,SizeOf(Buf),N,nil) then Halt(3);
  S := StringOfChar('x',80000) + 'diagnostic';
  WriteFile(GetStdHandle(STD_ERROR_HANDLE),S[1],Length(S),N,nil);
  S := DapFrame('{"type":"event","seq":1,"event":"initialized"}');
  WriteFile(GetStdHandle(STD_OUTPUT_HANDLE),S[1],7,N,nil);
  Sleep(10);
  WriteFile(GetStdHandle(STD_OUTPUT_HANDLE),S[8],Length(S)-7,N,nil);
  if ParamStr(2)='hang' then Sleep(30000);
  Halt(19);
end;

procedure TransportCore;
var W: TDapTransport; I: Integer; Cmd, Exe, Data, Errors, S, E: String; Code: DWORD;
  Deadline: QWord; Finished: Boolean;
begin
  for I := 0 to 3 do begin
    Exe := ParamStr(0);
    Cmd := QuotePackageArgument(Exe) + ' --fake-dap';
    if I=1 then Cmd := Cmd+' hang';
    if I=3 then Exe := Exe+'.missing';
    if I=2 then W := TRefuseJob.Create(Exe,Cmd,ExtractFileDir(Exe),nil)
    else W := TDapTransport.Create(Exe,Cmd,ExtractFileDir(Exe),nil);
    try
      W.Send(DapFrame('{"seq":1,"type":"request","command":"initialize"}'));
      W.Start;
      Deadline := GetTickCount64+5000;
      Data := ''; Errors := '';
      repeat
        Finished := W.Poll(S,E,Code);
        Data := Data+S;
        Errors := Errors+E;
        if (I=1) and ContainsStr(Data,'initialized') then W.Terminate;
        if not Finished then Sleep(5);
      until Finished or (GetTickCount64>=Deadline);
      Check(Finished,'bounded DAP transport close');
      case I of
        0,1: begin
          Check((Data=DapFrame('{"type":"event","seq":1,"event":"initialized"}')) and
            ContainsStr(Errors,'diagnostic'),'DAP stdout separate from stderr flood');
          if I=0 then Check(Code=19,'fake adapter exit code')
          else Check(Code<>19,'cancel stalled adapter');
        end;
        2: Check((Data='') and ContainsStr(Errors,'contain'),'no resume on job failure');
        3: Check((Data='') and (Errors<>''),'missing adapter executable');
      end;
    finally W.Free end;
  end;
end;

procedure PythonInspectionCore;
var C: TPythonCapabilities; M: TPythonInspection; O: TJSONObject; G: Integer; S: String;
begin
  O := TJSONObject.Create;
  try
    C.ReadFrom(O);
    Check(C.Allows(3,dsStopped,False,True),'continue when paused');
    Check(not C.Allows(3,dsRunning,False,True),'continue requires stop');
    Check(not C.Allows(4,dsStopped,True,True),'pending control blocks stepping');
    Check(not C.Allows(8,dsStopped,False,False),'evaluation requires frame');
    Check(C.Allows(15,dsRunning,False,False),'pause while running');
    Check(not C.Allows(16,dsStopped,False,True),'unadvertised raised filter disabled');
    O.Add('supportsNextRequest',False);
    O.Add('supportsPauseRequest',False);
    O.Add('supportsEvaluateRequest',False);
    O.Add('exceptionBreakpointFilters',TJSONArray.Create(
      [TJSONObject.Create(['filter','raised']),TJSONObject.Create(['filter','uncaught'])]));
    C.ReadFrom(O);
    Check(not C.Allows(4,dsStopped,False,True),'unsupported next disabled');
    Check(not C.Allows(15,dsRunning,False,False),'unsupported pause disabled');
    Check(not C.Allows(9,dsStopped,False,True),'unsupported evaluation disabled');
    Check(C.Raised and C.Uncaught and C.Allows(16,dsRunning,False,False),'advertised exception filters');
  finally O.Free end;
  M := TPythonInspection.Create;
  try
    M.SelectFrame(12,4); G := M.Generation;
    Check(M.Valid(G) and (M.Frame=12) and (M.Thread=4),'selected frame references');
    M.SelectFrame(13,4);
    Check(not M.Valid(G) and (M.Frame=13),'frame change invalidates old replies');
    G := M.Generation; M.Invalidate;
    Check(not M.Valid(G) and (M.Frame=0) and (M.Thread=0),'resume clears references');
  finally M.Free end;
  S := StringOfChar('x',PythonValueLimit+100);
  Check(Length(PythonDisplayValue(S))<=PythonValueLimit,'value display byte limit');
  S := StringOfChar('x',PythonValueLimit-4)+#$C3#$A9+StringOfChar('x',20);
  Check((Length(PythonDisplayValue(S))<=PythonValueLimit) and
    (UTF8Encode(UTF8Decode(PythonDisplayValue(S)))=PythonDisplayValue(S)),'UTF-8 truncation');
  S := 'E+00001.000: /handling #7 request "disconnect" from Client[1]/'+LineEnding+
    ' Handler ''Client.disconnect_request'''+LineEnding+
    'debugpy.common.messaging.NoMoreMessages: No more messages';
  Check(ExpectedDisconnectDiagnostic(S),'expected disconnect classified');
  Check(not ExpectedDisconnectDiagnostic('E+00001.000: unexpected NoMoreMessages'),'unrelated error retained');
  Check(Pos('real failure',FilterDisconnectDiagnostics(S+LineEnding+'E+00002.000: real failure'))>0,
    'other errors survive disconnect filtering');
  Check(Pos('NoMoreMessages',FilterDisconnectDiagnostics(S))=0,'disconnect artifact removed');
end;

procedure DapCore;
const
  Event = '{"seq":3,"type":"event","event":"stopped","body":{"path":"C:\\café 😀.py"}}';
  Reply = '{"seq":4,"type":"response","command":"threads","request_seq":2,"success":true}';
var Peer: TDapFramer; S: TDapSession; O: TJSONObject; P: TDapPending; A, B: String;
  I: Integer; Failed: Boolean;
  procedure Invalid(const Bytes: String);
  var F: TDapFramer; Bad: Boolean;
  begin
    F := TDapFramer.Create;
    try
      Bad := False;
      try F.Feed(Bytes); F.Pop.Free; F.EndOfStream except on EDapError do Bad := True end;
      Check(Bad, 'reject invalid DAP stream');
    finally F.Free end;
  end;
  procedure BadContract(const Version, Contract, Build: String);
  var Bad: Boolean;
  begin
    Bad := False;
    try CheckDebugpy(Version,Contract,Build) except on EDapError do Bad := True end;
    Check(Bad, 'debugpy private entry point lock must fail closed');
  end;
begin
  CheckDebugpy('1.8.22','lapis-stdio-v1','native');
  CheckDebugpy('1.8.22','lapis-stdio-v1','universal');
  BadContract('1.8.23',DebugpyContract,'native');
  BadContract(DebugpyVersion,'unknown','native');
  BadContract(DebugpyVersion,DebugpyContract,'other');
  Invalid('Content-Length: 0'#13#10#13#10);
  Invalid('Content-Length: -1'#13#10#13#10);
  Invalid('Content-Length: 999999999999999999'#13#10#13#10);
  Invalid('Content-Length: 8388609'#13#10#13#10);
  Invalid('Content-Length: 2'#13#10'Content-Length: 2'#13#10#13#10'{}');
  Invalid('Content-Length: 2'#10#10'{}');
  Invalid(StringOfChar('X', DapHeaderLimit+1));
  Invalid(DapFrame('{'));
  Invalid(DapFrame('{"seq":1,"type":"bad"}'));
  Invalid(DapFrame('{"seq":1,"type":"response","command":"x","request_seq":1}'));
  Invalid(DapFrame(StringOfChar('[',100)));
  Invalid(DapFrame(Event + #255));
  Invalid(Copy(DapFrame(Event),1,22));
  Peer := TDapFramer.Create;
  S := TDapSession.Create(0);
  try
    A := S.Request('initialize',nil,1);
    B := S.Request('threads',nil,1);
    Peer.Feed(A+B);
    O := Peer.Pop;
    try Check((O.Get('seq',0)=1) and (O.Get('command','')='initialize'),'first DAP request') finally O.Free end;
    O := Peer.Pop;
    try Check(O.Get('seq',0)=2,'second DAP request') finally O.Free end;
    A := DapFrame(Event);
    for I := 1 to Length(A)-1 do begin
      Peer.Feed(A[I]);
      if Peer.Pop <> nil then raise Exception.Create('partial DAP frame accepted');
    end;
    Peer.Feed(A[Length(A)]+DapFrame(Reply));
    O := Peer.Pop;
    try Check(O.GetPath('body.path').AsString='C:\café 😀.py','DAP fragmented byte counts') finally O.Free end;
    S.Transition(dsStopped,2);
    O := Peer.Pop;
    try
      Check(S.Resolve(O,P) and (P.Id=2) and (P.Epoch<>S.Epoch),'stale out-of-order DAP response');
      Check(not S.Resolve(O,P),'ignore duplicate response');
    finally O.Free end;
    Peer.EndOfStream;
    Failed := False;
    try S.CheckDeadline(10001) except on EDapError do Failed := True end;
    Check(Failed,'pending request timeout');
    S.Transition(dsClosing,3);
    S.Transition(dsRunning,4);
    Check(S.State=dsClosing,'late event cannot restart cancelled DAP');
    S.CheckDeadline(1000);
    S.Transition(dsEnded,1001);
    S.CheckDeadline(20000);
    Check(S.State=dsEnded,'DAP close retires pending requests');
  finally Peer.Free; S.Free end;
  S := TDapSession.Create(0);
  try
    S.Transition(dsStopped,1);
    S.Request('scopes',nil,10,'frame 1',drInspection);
    S.Request('variables',nil,10,'frame 1',drInspection);
    S.Discard(drInspection);
    S.Request('evaluate',nil,20,'frame 2',drInspection);
    S.CheckDeadline(10+DapRequestMS);
    O := TJSONObject.Create(['command','scopes','request_seq',1]);
    try Check(not S.Resolve(O,P),'retired frame inspection ignores late response') finally O.Free end;
    S.CheckDeadline(20+DapRequestMS);
    O := TJSONObject.Create(['command','evaluate','request_seq',3]);
    try Check(not S.Resolve(O,P),'slow evaluation ignores late response') finally O.Free end;
    Check(S.State=dsStopped,'inspection timeouts preserve the stopped session');
    S.Request('continue',nil,10000);
    Failed := False;
    try S.CheckDeadline(10000+DapRequestMS) except on EDapError do Failed := True end;
    Check(Failed,'run control retains its required response deadline');
  finally S.Free end;
end;

procedure Positions;
const
  Line: UTF8String = #9'é中😀é';
  Columns: array[0..7] of Integer = (1, 2, 4, 7, -1, 11, 12, 14);
var
  I, Col, Offset: Integer;
begin
  for I := 0 to High(Columns) do begin
    Check(TryEditorColumn(Line, I, Col) = (Columns[I] > 0), 'UTF-16 boundary');
    Check(Col = Columns[I], 'UTF-8 byte position');
    if Col > 0 then
      Check(TryLspOffset(Line, Col, Offset) and (Offset = I), 'round trip');
  end;
  Check(not TryLspOffset(Line, 8, Offset), 'split UTF-8');
  Check(not TryEditorColumn(Line, 8, Col), 'past end');
  Check(not TryEditorColumn(#$C0#$80, 1, Col), 'overlong');
  Check(not TryEditorColumn(#$F0#$90, 2, Col), 'truncated');
  Check(not TryEditorColumn(#$ED#$A0#$80, 1, Col), 'encoded surrogate');
  Check(TryEditorColumn('', 0, Col) and (Col = 1), 'empty line');
end;

type
  TReceiver = class
    Received: Integer;
    Done: Boolean;
    procedure Got(R: TMIRecord; Session: Integer);
  end;

procedure TReceiver.Got(R: TMIRecord; Session: Integer);
begin
  Check(GetCurrentThreadId = MainThreadID, 'dispatch thread');
  Check(Session = 7, 'obsolete session');
  if R.Kind = mrGdbExited then Done := True
  else begin
    Inc(Received);
    Check(R.Token = Received, 'MI ordering');
  end;
end;

procedure Reader;
var
  Input, Output: THandle;
  Written: DWORD;
  Sink: TReceiver;
  S: String;
  Deadline: QWord;
begin
  Sink := TReceiver.Create;
  CurrentDebugSession := 7;
  try
    Check(CreatePipe(Input, Output, nil, 0), 'test pipe');
    TDebugReader.Create(Input, Sink.Got, 7);
    S := '1^done'#13#10'2^do';
    Check(WriteFile(Output, S[1], Length(S), Written, nil), 'first fragment');
    S := 'ne'#10'3^done'#10;
    Check(WriteFile(Output, S[1], Length(S), Written, nil), 'second fragment');
    CloseHandle(Output);
    Deadline := GetTickCount64 + 5000;
    while not Sink.Done and (GetTickCount64 < Deadline) do CheckSynchronize(20);
    Check(Sink.Done and (Sink.Received = 3), 'MI EOF');
  finally
    CurrentDebugSession := -1;
    Sink.Free;
  end;
end;

type
  TRunner = class
    Worker: TProcessRun;
    Output: String;
    Code: DWORD;
    Done, Aborted, StopAtLine: Boolean;
    procedure Line(const S: String);
    procedure Finish(ExitCode: DWORD; Cancelled: Boolean);
    procedure Run(const Args: String; Stop, RequireJob: Boolean);
  end;

procedure TRunner.Line(const S: String);
begin
  Check(GetCurrentThreadId = MainThreadID, 'worker dispatch thread');
  Output := Output + S + '|';
  if StopAtLine then Worker.Cancel;
end;

procedure TRunner.Finish(ExitCode: DWORD; Cancelled: Boolean);
begin
  Code := ExitCode;
  Aborted := Cancelled;
  Done := True;
end;

procedure TRunner.Run(const Args: String; Stop, RequireJob: Boolean);
var Deadline: QWord;
begin
  Done := False;
  Output := '';
  StopAtLine := Stop;
  Worker := TProcessRun.Create('"' + ParamStr(0) + '" ' + Args, ExtractFileDir(ParamStr(0)),
    '', ['LAPIS_TEST_VALUE=ok'], Line, Finish);
  Worker.RequireJob := RequireJob;
  Worker.Start;
  Deadline := GetTickCount64 + 5000;
  while not Done and (GetTickCount64 < Deadline) do CheckSynchronize(20);
  Check(Done and (Aborted = Stop), 'completion or timeout ' + Output);
end;

procedure Workers;
var Sink: TRunner;
begin
  Sink := TRunner.Create;
  try
    Sink.Run('--output', False, True);
    Check((Sink.Code = 17) and (Sink.Output = UTF8String('ok|café😀|last|')), 'UTF-8 output ' + Sink.Output);
    Sink.Run('--wait', True, False);
    Check((Sink.Code <> 0) and (Sink.Output = 'ready|'), 'cancel worker');
  finally Sink.Free end;
end;

// Invoked only by the offline Python suite with a disposable venv.
procedure RequirementsFixture;
var Runner: TPythonPackageRunner; Deadline: QWord; Argv: PPWideChar; Count: Integer;
  Exe, ReqFile: String;
begin
  Argv := CommandLineToArgvW(GetCommandLineW, @Count);
  if Argv = nil then RaiseLastOSError;
  try
    if Count <> 4 then raise Exception.Create('Expected interpreter and requirements paths.');
    Exe := UTF8Encode(UnicodeString(Argv[2]));
    ReqFile := UTF8Encode(UnicodeString(Argv[3]));
  finally LocalFree(HLOCAL(Argv)) end;
  if (PackageEnvironmentType(Exe) <> 'virtual environment') or
    (SysUtils.GetEnvironmentVariable('PIP_NO_INDEX') <> '1') then
    raise Exception.Create('Expected an offline requirements fixture in a virtual environment.');
  Runner := TPythonPackageRunner.Create(nil, nil);
  try
    Runner.Start(Exe, 'install', PackagePipArguments('install', ['-r', ReqFile]));
    Deadline := GetTickCount64 + 90000;
    while Runner.Running and (GetTickCount64 < Deadline) do CheckSynchronize(20);
    if Runner.Running then raise Exception.Create('Offline requirements fixture timed out.');
    if Runner.State <> posSucceeded then raise Exception.Create(Runner.OutputText);
  finally
    Runner.Free;
  end;
end;

procedure PythonPackageCore;
var P: TPythonPackages; Details: TPythonPackageDetails; A: TArray<String>;
  S, ReqFile, WheelFile, VenvRoot, VenvExe: String; Raised: Boolean;
begin
  P := ParsePackageList('[{"name":"Café_Pkg","version":"1.2"},{"name":"demo","version":"2"}]');
  Check((Length(P) = 2) and (P[0].Name = 'Café_Pkg') and (P[0].Version = '1.2'), 'pip JSON and Unicode package names');
  P := ParsePackageList('WARNING: Ignoring invalid distribution ~umpy'#10 +
    '[{"name":"demo","version":"1.0"}]'#10 + 'WARNING: index retry was exhausted');
  Check((Length(P) = 1) and (P[0].Name = 'demo'), 'pip warnings before and after JSON do not break package parsing');
  P := ParsePackageList('[notice] index warning'#10 + '[{"name":"demo","version":"1.0"}]');
  Check((Length(P) = 1) and (P[0].Name = 'demo'), 'bracketed warning does not hide package JSON');
  P := ParsePackageList('WARNING: previous empty result []'#10 + '[{"name":"demo","version":"1.0"}]');
  Check((Length(P) = 1) and (P[0].Name = 'demo'), 'warning JSON fragment does not hide nonempty pip result');
  Check(Length(ParsePackageList('[]')) = 0, 'empty package list');
  Check(NormalizePackageName('Foo._BAR') = 'foo-bar', 'PEP package name normalization');
  Check(AbsolutePackagePath('C:\Python\python.exe') and not AbsolutePackagePath('C:python.exe'), 'interpreter paths must be absolute');
  Check(ValidPackageSpec('requests') and ValidPackageSpec('foo_bar>=1.2.3'), 'package name and version constraint');
  Check(ValidPackageSpec('requests[socks]') and ValidPackageSpec('foo[http2,secure]>=1.2'), 'package extras and constrained extras');
  Check(not ValidPackageSpec('foo[bad!extra]') and not ValidPackageSpec('foo[socks,,http]') and
    not ValidPackageSpec('foo[]'), 'package extras reject invalid charset and empty entries');
  Check(not ValidPackageSpec('--index-url=https://example') and not ValidPackageSpec('foo;bar') and
    not ValidPackageSpec('foo @ https://example') and not ValidPackageSpec('foo=='), 'reject option, marker and URL input');
  A := PackagePipArguments('upgrade', ['demo']);
  Check((Length(A) = 8) and (A[0] = '-E') and (A[1] = '-m') and (A[3] = '--no-input') and (A[5] = 'install') and
    (A[6] = '--upgrade') and (A[7] = 'demo'), 'upgrade argument structure');
  A := PackagePipArguments('list', []);
  Check((A[0] = '-E') and (A[1] = '-m') and (A[0] <> '-I'),
    'pip invocation preserves normal and user site discovery');
  Check((PackageOperationTimeoutMS('list') = 600000) and (PackageOperationTimeoutMS('outdated') = 600000) and
    (PackageOperationTimeoutMS('install') = 0) and (PackageOperationTimeoutMS('upgrade') = 0) and
    (PackageOperationTimeoutMS('uninstall') = 0), 'read-only timeout bounded; mutations are user-cancelled');
  Check(PackageIndexUnavailable('WARNING: Retrying (Retry(total=4)) after connection error') and
    not PackageIndexUnavailable('WARNING: Ignoring invalid distribution ~umpy'), 'offline index failure recognized separately from package warnings');
  Check(QuotePackageArgument('C:\path with spaces\') = '"C:\path with spaces\\"', 'Windows quoting preserves trailing slash');
  ReqFile := IncludeTrailingPathDelimiter(GetTempDir(False)) + 'lapis m6 requirements ü.txt';
  WheelFile := IncludeTrailingPathDelimiter(GetTempDir(False)) + 'lapis m6 fixture ü.whl';
  VenvRoot := IncludeTrailingPathDelimiter(GetTempDir(False)) + 'lapis m6 venv ü';
  VenvExe := IncludeTrailingPathDelimiter(VenvRoot) + 'Scripts\python.exe';
  TFile.WriteAllText(ReqFile, 'demo==1.0'); TFile.WriteAllText(WheelFile, 'fixture');
  ForceDirectories(IncludeTrailingPathDelimiter(VenvRoot) + 'Scripts');
  TFile.WriteAllText(IncludeTrailingPathDelimiter(VenvRoot) + 'pyvenv.cfg', 'home = python');
  Check(PackageEnvironmentType(VenvExe) = 'virtual environment', 'venv detection uses pyvenv.cfg marker');
  try
    A := PackagePipArguments('install', ['-r', ReqFile]);
    Check((A[0] = '-E') and (A[1] = '-c') and (Pos(ReqFile, A[2]) = 0),
      'requirements retain site discovery and keep the file path out of Python code');
    Check((A[5] = 'install') and (A[6] = '-r') and (A[7] = ReqFile), 'requirements argument remains a single path');
    A := PackagePipArguments('install', [WheelFile]);
    Check((A[0] = '-E') and (A[1] = '-m') and (A[2] = 'pip'), 'ordinary wheel keeps module launch');
    Check(A[6] = WheelFile, 'selected wheel path remains a single argument');
  finally
    DeleteFile(PChar(ReqFile)); DeleteFile(PChar(WheelFile));
    DeleteFile(PChar(IncludeTrailingPathDelimiter(VenvRoot) + 'pyvenv.cfg'));
    RemoveDir(PChar(IncludeTrailingPathDelimiter(VenvRoot) + 'Scripts'));
    RemoveDir(PChar(VenvRoot));
  end;
  S := AppendBoundedOutput('', StringOfChar('x', 50), 16);
  Check(Length(S) <= 16, 'bounded operation output');
  Check(RedactPackageOutput('index https://user:secret@example.test/simple') = 'index https://[redacted]@example.test/simple', 'redact package index credentials');
  P := ParsePackageList('[{"name":"demo","version":"1.0","latest_version":"2.0"}]');
  Check((Length(P) = 1) and (P[0].LatestVersion = '2.0'), 'structured outdated package data');
  Details := ParsePackageDetails('{"name":"Café","version":"1","summary":"Résumé","location":"C:\\site","home_page":"https://example.test","editable":true,"requires":["dep>=1"]}');
  Check((Details.Name = 'Café') and (Details.Summary = 'Résumé') and Details.Editable and
    (Details.Requirements = 'dep>=1'), 'structured local package metadata');
  Details := ParsePackageDetails('{}');
  Check((Details.Name = '') and not Details.Editable, 'missing optional package metadata is allowed');
  Check(ContainsText(PackageDetailsScript('not-executed'),'importlib.metadata'), 'package details inspect metadata without import');
  Check(PackageResultState(0,False,False) = posSucceeded, 'package operation success state');
  Check(PackageResultState(1,False,False) = posFailed, 'package operation failure state');
  Check(PackageResultState(1,True,False) = posCancelled, 'package operation cancellation state');
  Check(PackageResultState(0,True,True) = posFailed, 'package operation timeout state');
  Raised := False; try ParsePackageList('{bad') except on E: Exception do Raised := True end;
  Check(Raised, 'malformed package JSON rejected');
  Raised := False; try PackagePipArguments('all', []) except on E: Exception do Raised := True end;
  Check(Raised, 'unknown package operation rejected');
  Raised := False; try PackagePipArguments('install', ['--index-url=https://example']) except on E: Exception do Raised := True end;
  Check(Raised, 'pip option injection rejected');
  Raised := False; try PackagePipArguments('upgrade', ['demo==1']) except on E: Exception do Raised := True end;
  Check(Raised, 'upgrade constraint injection rejected');
end;

procedure Child;
var
  Raw: UTF8String;
  Written: DWORD;
begin
  if ParamStr(1) = '--wait' then begin
    Raw := 'ready'#10;
    WriteFile(GetStdHandle(STD_OUTPUT_HANDLE), Raw[1], Length(Raw), Written, nil);
    Sleep(15000);
  end else begin
    Raw := SysUtils.GetEnvironmentVariable('LAPIS_TEST_VALUE') + UTF8String(#13#10'café😀'#10'last');
    WriteFile(GetStdHandle(STD_OUTPUT_HANDLE), Raw[1], Length(Raw), Written, nil);
  end;
  Halt(17);
end;

procedure Database;
var
  Root, DB, Err: String;
  Commands: TArray<TCompileCommand>;
begin
  Root := ExtractFilePath(ParamStr(0)) + 'database';
  ForceDirectories(Root);
  DB := Root + '\compile_commands.json';
  if FileExists(DB) then SysUtils.DeleteFile(DB);
  SetLength(Commands, 1);
  Commands[0].Directory := Root;
  Commands[0].FileName := Root + UTF8String('\café😀.cpp');
  Commands[0].Arguments := SplitCommandLine('g++ "-Ia b" "" -c "café😀.cpp"');
  Check((Length(Commands[0].Arguments) = 5) and (Commands[0].Arguments[1] = '-Ia b')
    and (Commands[0].Arguments[2] = ''), 'quoted arguments');
  Check(WriteCompileCommands(Root, Commands, DB, Err, Root + '\sample.dev') = ccrWritten, 'write ' + Err);
  Check(Pos('café😀', TFile.ReadAllText(DB)) > 0, 'UTF-8 source name');
  Check(WriteCompileCommands(Root, Commands, DB, Err, Root + '\sample.dev') = ccrUnchanged, 'timestamp');
  Commands[0].Output := 'main.o';
  Check(WriteCompileCommands(Root, Commands, DB, Err, Root + '\sample.dev') = ccrWritten, 'replace own');
  Check(WriteCompileCommands(Root, Commands, DB, Err, Root + '\other.dev') = ccrForeignFileKept, 'other owner');
  Check(CompileCommandsReplaceable(DB, Root + '\sample.dev'), 'owned marker');
  TFile.WriteAllText(DB, '[]'); // a foreign empty database is never adopted
  Check(WriteCompileCommands(Root, Commands, DB, Err, Root + '\sample.dev') = ccrForeignFileKept, 'foreign');
  TFile.WriteAllText(DB, '{bad');
  Check(WriteCompileCommands(Root, Commands, DB, Err, Root + '\sample.dev') = ccrForeignFileKept, 'invalid');
  Check(TFile.ReadAllText(DB) = '{bad', 'foreign bytes');
end;

procedure Packages;
var
  Root, Manifest, Flags, Libs: String;
  Names: TArray<String>;
  Ports: TArray<TVcpkgPort>;
  Obj: TJSONData;
  Issues: TStringList;
begin
  Root := ExtractFilePath(ParamStr(0)) + 'packages';
  ForceDirectories(Root + '\ports\fmt');
  Manifest := Root + '\vcpkg.json';
  TFile.WriteAllText(Manifest, '{"name":"test","dependencies":[{"name":"fmt","features":["a"]},"drop"]}');
  WriteManifestDeps(Manifest, ['fmt', 'zlib']);
  Names := ReadManifestDeps(Manifest);
  Check((Length(Names) = 2) and (Names[0] = 'fmt') and (Names[1] = 'zlib'), 'dependencies');
  Obj := GetJSON(TFile.ReadAllText(Manifest));
  try
    Check(Obj.GetPath('dependencies[0].features[0]').AsString = 'a', 'retain features');
    Check(Obj.GetPath('name').AsString = 'test', 'retain manifest name');
  finally Obj.Free end;
  TFile.WriteAllText(Root + '\ports\fmt\vcpkg.json',
    '{"name":"fmt","version":"12.2","port-version":3,"description":["one","two"]}');
  Ports := LoadVcpkgPorts(Root);
  Check((Length(Ports) = 1) and (Ports[0].Version = '12.2#3') and
    (Ports[0].Description = 'one two'), 'port metadata');
  TFile.WriteAllText(Root + '\ports\fmt\vcpkg.json',
    '{"name":"fmt","version-semver":"3.12.0","port-version":2}');
  Ports := LoadVcpkgPorts(Root);
  Check((Length(Ports) = 1) and (Ports[0].Version = '3.12.0#2'), 'semver with port revision');
  VcpkgMarkInstalled(Manifest, Root, Root);
  Check(not VcpkgNeedsInstall(Manifest, Root, Root), 'install marker');
  WriteManifestDeps(Manifest, ['fmt']);
  Check(VcpkgNeedsInstall(Manifest, Root, Root), 'changed dependencies');
  Issues := TStringList.Create;
  try
    VcpkgBuildFlags(Manifest, Root, 'x64-mingw-static', Flags, Libs, Issues);
    Check((Issues.Count = 1) and (Pos('fmt', Issues[0]) > 0), 'missing dependency');
  finally Issues.Free end;
end;

type
  TLanguageProbe = class
    Ready, Changed: Boolean;
    Diagnostics, Offset: Integer;
    procedure Initialized(Value: TJSONValue; const Error: String);
    procedure Notify(const Method: String; Params: TJSONValue);
  end;

procedure TLanguageProbe.Initialized(Value: TJSONValue; const Error: String);
begin
  Check((Error = '') and Assigned(Value.FindPath('capabilities')), 'clangd initialize ' + Error);
  Ready := True;
end;

procedure TLanguageProbe.Notify(const Method: String; Params: TJSONValue);
var Items: TJSONArray;
begin
  if Method <> 'textDocument/publishDiagnostics' then Exit;
  Items := Params.FindPath('diagnostics') as TJSONArray;
  Diagnostics := Items.Count;
  if Diagnostics > 0 then Offset := Items.Items[0].GetPath('range.start.character').AsInteger;
  Changed := True;
end;

procedure Await(var Flag: Boolean; const Name: String);
var Deadline: QWord;
begin
  Deadline := GetTickCount64 + 15000;
  while not Flag and (GetTickCount64 < Deadline) do CheckSynchronize(20);
  Check(Flag, Name);
end;

type
  TResponseOwner = class
    destructor Destroy; override;
  end;

  TTransportProbe = class
    Exited, Received: Boolean;
    Replies: Integer;
    Last: String;
    procedure Closed(Sender: TObject);
    function Setting(const Section, ScopeUri: String): TJSONData;
    procedure Response(Value: TJSONValue; const Error: String);
  end;

var Released: Integer;

destructor TResponseOwner.Destroy;
begin
  Inc(Released);
  inherited;
end;

function TTransportProbe.Setting(const Section, ScopeUri: String): TJSONData;
begin
  if Section = 'example' then Result := TJSONString.Create(Section + '@' + ScopeUri)
  else Result := nil;
end;

procedure TTransportProbe.Closed(Sender: TObject);
begin
  Exited := True;
end;

procedure TTransportProbe.Response(Value: TJSONValue; const Error: String);
begin
  Inc(Replies);
  Received := True;
  Last := Value.AsString;
end;

procedure SyncOptions;
var S: TLspSync; V: TJSONObject; N: Integer; Data: TJSONData;
  function Parse(const Caps: String): Boolean;
  begin
    Data := GetJSON('{"capabilities":' + Caps + '}');
    try Result := ReadSync(Data, S) finally Data.Free end;
  end;
  procedure Delta(const A, B, Inserted: UTF8String; Encoding: TLspEncoding;
    L1, C1, L2, C2: Integer);
  begin
    V := IncrementalChange(A, B, Encoding);
    try
      Check((V.Get('text','?') = Inserted) and
        (V.GetPath('range.start.line').AsInteger = L1) and
        (V.GetPath('range.start.character').AsInteger = C1) and
        (V.GetPath('range.end.line').AsInteger = L2) and
        (V.GetPath('range.end.character').AsInteger = C2), 'incremental change ' + V.AsJSON);
    finally V.Free end;
  end;
begin
  Check(Parse('{}') and (S.Encoding = lpeUtf16) and not S.OpenClose and
    (S.Change = lcNone) and not S.Save, 'sync defaults');
  Check(Parse('{"textDocumentSync":1}') and S.OpenClose and (S.Change = lcFull), 'numeric sync');
  Check(Parse('{"positionEncoding":"utf-32","textDocumentSync":{"change":2,"openClose":true,' +
    '"save":{"includeText":true}}}') and S.Save and S.IncludeText and S.OpenClose and
    (S.Encoding = lpeUtf32) and (S.Change = lcIncremental), 'sync options and encoding');
  Check(Parse('{"textDocumentSync":{"save":false}}') and not S.Save and not S.IncludeText,
    'disabled save after reconnect');
  Check(not Parse('{"positionEncoding":"other"}'), 'reject unknown encoding');
  Check(TryLspOffset('é😀x', 7, N, lpeUtf8) and (N = 6) and
    TryEditorColumn('é😀x', 6, N, lpeUtf8) and (N = 7), 'UTF-8 scalar round trip');
  Check(not TryEditorColumn('é😀x', 3, N, lpeUtf8), 'UTF-8 split scalar rejected');
  Check(TryLspOffset('é😀x', 7, N, lpeUtf32) and (N = 2) and
    TryEditorColumn('é😀x', 2, N, lpeUtf32) and (N = 7), 'UTF-32 scalar round trip');
  Delta('a'#13#10'b', 'a'#10'b', #10, lpeUtf16, 0,1,1,0);
  Delta('a'#13#10'b', 'a'#13'b', #13, lpeUtf8, 0,1,1,0);
  Delta('é😀a', 'é😁a', '😁', lpeUtf16, 0,1,0,3);
  Delta('é😀a', 'é😀', '', lpeUtf32, 0,2,0,3);
  Delta('é😀a', 'é😀b', 'b', lpeUtf8, 0,6,0,7);
  Delta('', 'one'#10'two', 'one'#10'two', lpeUtf16, 0,0,0,0);
  Delta('one'#13'two'#10'x', 'one'#13'two'#10'x!', '!', lpeUtf16, 2,1,2,1);
end;

procedure FeatureNegotiation;
  function Features(const JSON: String): TLspFeatures;
  var Reply: TJSONData;
  begin
    Reply := GetJSON(JSON);
    try Result := ReadLspFeatures(Reply) finally Reply.Free end;
  end;
begin
  Check((ReadLspFeatures(nil) = []) and (Features('{}') = []) and
    (Features('{"capabilities":null}') = []), 'no providers from an absent initialize result');
  Check(Features('{"capabilities":{"definitionProvider":true,"declarationProvider":false,' +
    '"completionProvider":{},"signatureHelpProvider":{"triggerCharacters":["("]},' +
    '"referencesProvider":null,"renameProvider":{"prepareProvider":false}}}') =
    [lfDefinition, lfCompletion, lfSignatureHelp, lfRename], 'mixed LSP provider options and flags');
  Check(Features('{"capabilities":{"declarationProvider":{},"referencesProvider":true,' +
    '"renameProvider":false,"signatureHelpProvider":false,"completionProvider":"false"}}') =
    [lfDeclaration, lfReferences], 'feature sets are independent and malformed providers stay disabled');
end;

procedure Transport;
var
  Client: TLspClient;
  Probe: TTransportProbe;
  Workspace: TLspWorkspace;
  Init: TJSONObject;
  Dir, Err: String;
  Id: Integer;
begin
  Released := 0;
  Dir := ExtractFileDir(ParamStr(0));
  Client := TLspClient.Create;
  Probe := TTransportProbe.Create;
  Workspace := TLspWorkspace.Create(Dir);
  Workspace.OnSetting := Probe.Setting;
  Client.OnRequest := Workspace.Request;
  try
    Init := Workspace.InitializeParams;
    try
      Check((Init.GetPath('rootUri').AsString = PathToUri(Dir)) and
        (Init.GetPath('workspaceFolders[0].uri').AsString = PathToUri(Dir)) and
        Init.GetPath('capabilities.workspace.configuration').AsBoolean, 'initial workspace folder');
    finally Init.Free end;
    Client.OnExit := Probe.Closed;
    Check(not Client.Start(Dir + '\missing-lsp-' + IntToHex(GetTickCount64, 16) + '.exe', '', Dir, Err)
      and (Err <> '') and not Client.Running, 'missing server reports launch error');
    Check(Client.Start(ParamStr(0), '--rpc-peer', Dir, Err), 'start after missing server');
    Client.Request('crash', nil, Probe.Response, TResponseOwner.Create);
    Await(Probe.Exited, 'detect transport EOF');
    Check(not Client.Running and (Probe.Replies = 0) and (Released = 1),
      'server exit must release pending response owners before restart');
    Check(Client.Request('offline', nil, Probe.Response, TResponseOwner.Create) = 0,
      'no request ID when stopped');
    Check(Released = 2, 'stopped transport must not retain new requests');
    Check(Client.Start(ParamStr(0), '--rpc-peer', Dir, Err), 'restart after EOF');
    Client.Request('probe', nil, Probe.Response, TResponseOwner.Create);
    Await(Probe.Received, 'receive after restart');
    Check((Probe.Replies = 1) and (Probe.Last = 'cancellations=0') and (Released = 3),
      'only the restarted session replies');
    Probe.Received := False;
    Id := Client.Request('hold', nil, Probe.Response, TResponseOwner.Create);
    Client.Cancel(Id);
    Client.Cancel(Id);
    Check((Id > 0) and (Released = 4), 'cancel frees the owner exactly once');
    Client.Request('probe', nil, Probe.Response, TResponseOwner.Create);
    Await(Probe.Received, 'response following cancellation');
    Check((Probe.Replies = 2) and (Probe.Last = 'cancellations=1') and (Released = 5),
      'one cancellation on the wire, late response ignored');
    Probe.Received := False;
    Client.Request('ask', nil, Probe.Response);
    Await(Probe.Received, 'server initiated requests');
    Check(Probe.Last = PathToUri(Dir) + '|example@file:///scope|-32601',
      'workspace folders, ordered settings and unknown method error, got ' + Probe.Last);
    Client.Stop;
  finally
    Client.Free;
    Workspace.Free;
    Probe.Free;
  end;
end;

procedure LanguageServer;
var
  Client: TLspClient;
  Probe: TLanguageProbe;
  Exe, Path, Uri, Err, Prefix: String;
  Expected: Integer;
begin
  Exe := ExpandFileName('third_party\toolchains\llvm-mingw\bin\clangd.exe');
  Path := ExtractFilePath(ParamStr(0)) + UTF8String('probe café😀.cpp');
  Uri := PathToUri(Path);
  Check((UriToPath(Uri) = Path) and (Pos('%F0%9F%98%80', Uri) > 0), 'UTF-8 file URI ' + Uri);
  Check(UriToPath('file:///C:/a%zz%2') = 'C:\a%zz%2', 'a badly encoded file URI is taken literally');
  Prefix := UTF8String('int main(){ /* é中😀 */ return ');
  Check(TryLspOffset(Prefix, Length(Prefix) + 1, Expected), 'expected LSP position');
  Client := TLspClient.Create;
  Probe := TLanguageProbe.Create;
  try
    Client.OnNotification := Probe.Notify;
    Check(Client.Start(Exe, '--background-index=false --pch-storage=memory --log=error',
      ExtractFileDir(Exe), Err), 'clangd startup ' + Err);
    Client.Request('initialize', TJSONObject.Create(['capabilities', TJSONObject.Create]), Probe.Initialized);
    Await(Probe.Ready, 'initialize response');
    Client.Notify('initialized', TJSONObject.Create);
    Client.Notify('textDocument/didOpen', TJSONObject.Create(['textDocument',
      TJSONObject.Create(['uri', Uri, 'languageId', 'cpp', 'version', 1, 'text', Prefix + 'missing; }'])]));
    Await(Probe.Changed, 'diagnostics');
    Check((Probe.Diagnostics = 1) and (Probe.Offset = Expected), 'clangd UTF-16 range');
    Probe.Changed := False;
    Client.Notify('textDocument/didChange', TJSONObject.Create(['textDocument',
      TJSONObject.Create(['uri', Uri, 'version', 2]), 'contentChanges',
      TJSONArray.Create([TJSONObject.Create(['text', Prefix + '42; }'])])]));
    Await(Probe.Changed, 'updated diagnostics');
    Check(Probe.Diagnostics = 0, 'fixed buffer');
    Client.Notify('textDocument/didClose', TJSONObject.Create(['textDocument', TJSONObject.Create(['uri', Uri])]));
    Client.Stop;
    Check(not Client.Running and not FileExists(Path), 'clangd shutdown');
  finally
    Client.Free;
    Probe.Free;
  end;
end;

function VersionValue(const Path, Key: String): String;
var Size, Handle, Len: DWORD; Buf: TBytes; Value: PWideChar;
begin
  Result := '';
  Size := GetFileVersionInfoSizeW(PWideChar(UnicodeString(Path)), Handle);
  if Size = 0 then Exit;
  SetLength(Buf, Size);
  if GetFileVersionInfoW(PWideChar(UnicodeString(Path)), 0, Size, @Buf[0]) and
     VerQueryValueW(@Buf[0], PWideChar(UnicodeString('\StringFileInfo\040904E4\' + Key)), Pointer(Value), Len) then
    Result := UTF8Encode(UnicodeString(Value));
end;
// Library targets and private resources (Project.BuildPrivateResource, Compiler make rules)
// built with a real toolchain: a DLL with version info, a static library, and a host
// program whose own .rc string table and XP manifest are linked in.
procedure ProjectTargets(Clang: Boolean);
var
  Compiler: TdevCompilerSet;
  Root, Bin, Dir, Output, Exe, Args, RunDir: String;
  Commands, Log: TStringList;
  P: TDevProject;
  Refused: Boolean;
  Outputs: TArray<String>;
  S: String;
  Found: Integer;
  function Make(const Name, Body: String): TDevProject;
  begin
    TFile.WriteAllText(Dir + '\' + Name, Body);
    Result := TDevProject.Create(Dir + '\' + Name);
  end;
  function Build(Project: TDevProject): Boolean;
  var C: String;
  begin
    Commands.Clear;
    Project.Plan(Compiler, Commands, Log, False);
    Result := True;
    for C in Commands do
      if not RunCommandInDir(Dir, C, Output) then begin
        WriteLn(C, LineEnding, Output);
        Exit(False);
      end;
  end;
  function Units(const List: array of String): String;
  var I: Integer;
  begin
    Result := 'UnitCount=' + IntToStr(Length(List)) + #13#10;
    for I := 0 to High(List) do
      Result := Result + #13#10'[Unit' + IntToStr(I + 1) + ']'#13#10'FileName=' + List[I] + #13#10 +
        'CompileCpp=1'#13#10'Compile=1'#13#10'Link=' + IntToStr(Ord(ExtractFileExt(List[I]) <> '.rc')) + #13#10;
  end;
begin
  Root := ExpandFileName('third_party\toolchains\');
  if Clang then Bin := 'llvm-mingw' else Bin := 'winlibs-gcc';
  Dir := ExtractFilePath(ParamStr(0)) + 'targets-' + Bin + '-' + IntToStr(GetTickCount64);
  ForceDirectories(Dir);
  // GNU windres runs the preprocessor from PATH, as the IDE's build environment provides.
  SetEnvironmentVariable('PATH', PChar(Root + Bin + '\bin;' + SysUtils.GetEnvironmentVariable('PATH')));
  Compiler := TdevCompilerSet.Create(Root + Bin + '\bin', Clang);
  Commands := TStringList.Create;
  Log := TStringList.Create;
  try
    TFile.WriteAllText(Dir + '\shapes.cpp', 'extern "C" __declspec(dllexport) int lapis_area(int w, int h) { return w * h; }'#10);
    TFile.WriteAllText(Dir + '\host.cpp',
      '#include <windows.h>'#10'#include <stdio.h>'#10'#include "Host_private.h"'#10 +
      'int main() {'#10'  char text[64] = "";'#10'  LoadStringA(GetModuleHandleA(0), 7, text, sizeof text);'#10 +
      '  HMODULE lib = LoadLibraryA("Shapes Lib.dll");'#10 +
      '  typedef int (*area_t)(int, int);'#10'  area_t area = lib ? (area_t)GetProcAddress(lib, "lapis_area") : 0;'#10 +
      '  printf("%s %d %s\n", text, area ? area(3, 4) : -1, VER_STRING);'#10'  return 0;'#10'}'#10);
    TFile.WriteAllText(Dir + '\strings.rc', 'STRINGTABLE'#10'{'#10'  7, "lapis resource"'#10'}'#10);
    P := Make('Shapes Lib.dev', '[Project]'#13#10'Name=Shapes Lib'#13#10'Type=3'#13#10'IsCpp=1'#13#10 +
      'IncludeVersionInfo=1'#13#10'HostApplication=Host.exe'#13#10 + Units(['shapes.cpp']) +
      #13#10'[VersionInfo]'#13#10'Major=2'#13#10'Minor=5'#13#10'ProductName=Lapis Shapes'#13#10);
    try
      Check(SameFileName(P.Target, Dir + '\Shapes Lib.dll'), 'DLL target name');
      Check(Build(P) and FileExists(P.Target) and FileExists(Dir + '\libShapes Lib.a') and
        FileExists(Dir + '\libShapes Lib.def') and FileExists(Dir + '\Shapes_Lib_private.rc') and
        FileExists(Dir + '\Shapes_Lib_private.h'), Bin + ' DLL with import library and private resource');
      Check(VersionValue(P.Target, 'ProductName') = 'Lapis Shapes', Bin + ' DLL version resource');
    finally P.Free end;
    P := Make('Host.dev', '[Project]'#13#10'Name=Host'#13#10'Type=1'#13#10'IsCpp=1'#13#10'SupportXPThemes=1'#13#10 +
      Units(['host.cpp', 'strings.rc']));
    try
      Check(Build(P) and FileExists(Dir + '\Host.exe.Manifest'), Bin + ' program with resources');
      Check(RunCommandInDir(Dir, '"' + P.Target + '"', Output) and (Trim(Output) = 'lapis resource 12 0.1.1.1'),
        Bin + ' host output ' + Output);
      Check(Pos('1 24 "Host.exe.Manifest"', TFile.ReadAllText(Dir + '\Host_private.rc')) > 0, 'manifest resource line');
    finally P.Free end;
    P := TDevProject.Create(Dir + '\Shapes Lib.dev');
    try
      P.RunCommand(Exe, Args, RunDir);
      Check(SameFileName(Exe, Dir + '\Host.exe') and SameFileName(RunDir, Dir), 'DLL runs its host application');
    finally P.Free end;
    // Custom unit build command and a make include, as Delphi's Makefile.win ran them.
    TFile.WriteAllText(Dir + '\custom.cpp', 'int custom_value() { return CUSTOM_VALUE; }'#10);
    TFile.WriteAllText(Dir + '\usecustom.cpp', '#include <stdio.h>'#10'int custom_value();'#10 +
      'int main() { printf("%d\n", custom_value() + 1); return 0; }'#10);
    TFile.WriteAllText(Dir + '\extra.mak', 'all-after:'#10#9'echo included> after.txt'#10);
    P := Make('Custom.dev', '[Project]'#13#10'Name=Custom'#13#10'Type=1'#13#10'IsCpp=1'#13#10 +
      'MakeIncludes=extra.mak'#13#10'UnitCount=2'#13#10#13#10'[Unit1]'#13#10'FileName=usecustom.cpp'#13#10 +
      'CompileCpp=1'#13#10'Compile=1'#13#10'Link=1'#13#10#13#10'[Unit2]'#13#10'FileName=custom.cpp'#13#10 +
      'CompileCpp=1'#13#10'Compile=1'#13#10'Link=1'#13#10'OverrideBuildCmd=1'#13#10 +
      'BuildCmd=$(CPP) -c custom.cpp -o $@ $(CXXFLAGS) -DCUSTOM_VALUE=41<CRTAB>echo custom> custom.txt'#13#10);
    try
      Check(Build(P) and (Commands.Count = 1) and (Pos('mingw32-make.exe', Commands[0]) > 0) and
        FileExists(Dir + '\Makefile.win') and FileExists(Dir + '\custom.o') and FileExists(Dir + '\custom.txt') and
        FileExists(Dir + '\after.txt'), Bin + ' custom build command and make include');
      Check(RunCommandInDir(Dir, '"' + P.Target + '"', Output) and (Trim(Output) = '42'), Bin + ' custom object linked ' + Output);
    finally P.Free end;
    // Compiler Options > 'Add the following commands' reach the compiler and the linker.
    TFile.WriteAllText(Dir + '\added.cpp', '#include <stdio.h>'#10'int main() { printf("%d\n", ADDED_VALUE); return 0; }'#10);
    P := Make('Added.dev', '[Project]'#13#10'Name=Added'#13#10'Type=1'#13#10'IsCpp=1'#13#10 + Units(['added.cpp']));
    Compiler.AddCompiler := '-DADDED_VALUE=5';
    Compiler.AddLinker := '-Wl,--major-image-version,3';
    try
      Check(Build(P) and RunCommandInDir(Dir, '"' + P.Target + '"', Output) and (Trim(Output) = '5') and
        (Pos('--major-image-version,3', Log.Text + Commands.Text) > 0), Bin + ' added compiler and linker commands');
    finally
      Compiler.AddCompiler := '';
      Compiler.AddLinker := '';
      P.Free;
    end;
    // Tools > Compiler Options of this set: include and library folders, extra commands.
    ForceDirectories(Dir + '\set incs');
    TFile.WriteAllText(Dir + '\set incs\setvalue.h', '#define SET_VALUE 7'#10);
    TFile.WriteAllText(Dir + '\usesinc.cpp', '#include <stdio.h>'#10'#include "setvalue.h"'#10 +
      'int main() { printf("%d %d\n", SET_VALUE, SET_OPT); return 0; }'#10);
    P := Make('SetDirs.dev', '[Project]'#13#10'Name=SetDirs'#13#10'Type=1'#13#10'IsCpp=1'#13#10 + Units(['usesinc.cpp']));
    Compiler.CppDir.Add(Dir + '\set incs');
    Compiler.LibDir.Add(Dir + '\set libs');
    Compiler.CompOpt := '-DSET_OPT=8';
    try
      Check(Build(P) and RunCommandInDir(Dir, '"' + P.Target + '"', Output) and (Trim(Output) = '7 8') and
        (Pos('-L"' + Dir + '\set libs"', Log.Text + Commands.Text) > 0), Bin + ' compiler set folders and commands ' + Output);
    finally
      Compiler.CppDir.Clear;
      Compiler.LibDir.Clear;
      Compiler.CompOpt := '';
      P.Free;
    end;
    // Execute > Syntax Check Current File and Clean for a project unit.
    TFile.WriteAllText(Dir + '\checked.cpp', '#include "setvalue.h"'#10'int main() { return SET_VALUE; }'#10);
    TFile.WriteAllText(Dir + '\broken.cpp', 'int main() { return missing_name; }'#10);
    P := Make('Checked.dev', '[Project]'#13#10'Name=Checked'#13#10'Type=1'#13#10'IsCpp=1'#13#10 +
      'Includes="set incs"'#13#10 + Units(['checked.cpp', 'broken.cpp']));
    try
      S := P.SyntaxCommand(Compiler, Dir + '\checked.cpp');
      Check((Pos('-fsyntax-only', S) > 0) and (Pos('set incs', S) > 0) and RunCommandInDir(Dir, S, Output),
        Bin + ' syntax check of a unit with the project include folder ' + Output);
      Check(not RunCommandInDir(Dir, P.SyntaxCommand(Compiler, Dir + '\broken.cpp'), Output),
        Bin + ' syntax check fails on an error');
      Check(not FileExists(ChangeFileExt(Dir + '\checked.cpp', '.o')), 'syntax check writes no object');
      TFile.WriteAllText(Dir + '\broken.cpp', 'int helper() { return 1; }'#10);
      Check(Build(P), Bin + ' Checked project builds');
      Outputs := P.BuildOutputs(Compiler);
      Found := 0;
      for S in Outputs do if FileExists(S) then Inc(Found);
      Check((Found = 3) and FileExists(P.Target), Bin + ' Clean lists the two objects and the target that exist: ' + IntToStr(Found));
      for S in Outputs do
        Check(StartsText(Dir + '\', S) and not SameText(ExtractFileExt(S), '.cpp') and not SameText(ExtractFileExt(S), '.dev'),
          'Clean never lists a source or the project: ' + S);
    finally P.Free end;    P := Make('Static.dev', '[Project]'#13#10'Name=Static'#13#10'Type=2'#13#10'IsCpp=1'#13#10 + Units(['shapes.cpp']));
    try
      Check(Build(P) and FileExists(Dir + '\Static.a') and not FileExists(Dir + '\Static_private.rc'),
        Bin + ' static library without private resource');
      Check(RunCommandInDir(Dir, '"' + Root + Bin + '\bin\ar.exe" t Static.a', Output) and
        (Pos('shapes.o', Output) > 0), 'archive members ' + Output);
      Refused := False;
      try P.RunCommand(Exe, Args, RunDir) except Refused := True end;
      Check(Refused, 'static library is not executable');
    finally P.Free end;
  finally
    Log.Free;
    Commands.Free;
    Compiler.Free;
  end;
end;
procedure ProfileOptions(Profile: TdevCompilerSet); forward;
procedure ProfileSettings(Profile: TdevCompilerSet); forward;

procedure BuildFixture(Clang: Boolean);
var
  Compiler: TdevCompilerSet;
  Root, Bin, Build, Source, Output, Target, Working: String;
  Args: TArray<String>;
begin
  Root := ExpandFileName('third_party\toolchains\');
  if Clang then Bin := 'llvm-mingw' else Bin := 'winlibs-gcc';
  Compiler := TdevCompilerSet.Create(Root + Bin + '\bin', Clang);
  try
    ProfileOptions(Compiler);
    ProfileSettings(Compiler);
    Check(VcpkgTriplet(Compiler) = 'x64-mingw-static', 'target architecture');
    Check(Pos(Compiler.Version, VcpkgCompilerKey(Compiler)) > 0, 'compiler key');
    Source := ExpandFileName('tests\cmake\project\src\main.cpp');
    Check(FindCMakeRoot(Source) = ExpandFileName('tests\cmake\project'), 'CMake root');
    Build := CMakeBuildDir(ExtractFilePath(ParamStr(0)), Compiler);
    CMakeEnsureFileApiQuery(Build);
    Check(RunCommand(Root + 'cmake\bin\cmake.exe',
      ['-S', FindCMakeRoot(Source), '-B', Build, '-G', 'Ninja',
       '-DCMAKE_MAKE_PROGRAM=' + Root + 'ninja\ninja.exe',
       '-DCMAKE_C_COMPILER=' + Compiler.CC, '-DCMAKE_CXX_COMPILER=' + Compiler.CXX,
       '-DCMAKE_EXPORT_COMPILE_COMMANDS=ON'], Output, [poNoConsole,poStderrToOutput]),
      'configure failed ' + Output);
    Target := CMakeExecutableFor(Build, Source);
    Check(ExtractFileName(Target) = 'shapes.exe', 'File API executable ' + Target);
    Check(CMakeCompileCommandFor(Build, Source, Working, Args) and
      (Length(Args) > 1) and SameFilePath(Working, Build), 'CMake command');
    Check(RunCommand(Root + 'cmake\bin\cmake.exe', ['--build', Build], Output,
      [poNoConsole,poStderrToOutput]), 'build failed ' + Output);
    Check(RunCommand(Target, [], Output, [poNoConsole]) and
      (Trim(Output) = '3x4 area=12 checksum=102740997'), 'fixture output ' + Output);
  finally Compiler.Free end;
end;

// Delphi's [CompilerSets_N] keys, %path%\ folders, and programs found in later binary folders.
procedure ProfileSettings(Profile: TdevCompilerSet);
var Ini: TMemIniFile; Dir, Own, Name: String; Refused: Boolean;
begin
  Own := Profile.BinDir[0];
  Check(Profile.Key <> '', 'compiler set key ' + Profile.Key);
  Check(SameFileName(Profile.Make, Own + '\mingw32-make.exe') or (Profile.FindTool('mingw32-make.exe') = ''),
    'make found in the toolchain');
  Dir := ExtractFilePath(ParamStr(0)) + 'set-' + IntToStr(GetTickCount64);
  ForceDirectories(Dir + '\tools');
  TFile.WriteAllText(Dir + '\tools\lapis-tool.exe', '');
  Name := Dir + '\sets.ini';
  Ini := TMemIniFile.Create(Name);
  try
    // As Delphi wrote it: folders inside the IDE folder as %path%\, CompAdd off keeps the text unused.
    Ini.WriteString('S', 'Bins', '%path%\' + ExtractFileName(Dir) + '\tools;' + Own);
    Ini.WriteString('S', 'C', 'C:\c one;C:\c two');
    Ini.WriteString('S', 'Cpp', 'C:\cpp');
    Ini.WriteString('S', 'Lib', 'C:\lib');
    Ini.WriteString('S', 'make', 'lapis-tool.exe');
    Ini.WriteString('S', 'CompOpt', '-DUNUSED');
    Ini.WriteBool('S', 'CompAdd', False);
    Ini.WriteString('S', 'LinkOpt', '-static');
    Ini.WriteBool('S', 'LinkAdd', True);
    Profile.ReadSettings(Ini, 'S', ExtractFilePath(ParamStr(0)));
    Check((Profile.BinDir.Count = 2) and SameFileName(Profile.BinDir[0], Own) and
      SameFileName(Profile.BinDir[1], Dir + '\tools'), 'own folder first, %path% resolved ' + Profile.BinDir.CommaText);
    Check(SameFileName(Profile.Make, Dir + '\tools\lapis-tool.exe'), 'program found in a later binary folder');
    Check((Profile.CompOpt = '') and (Profile.LinkOpt = '-static'), 'CompAdd and LinkAdd');
    Check((Pos('-I"C:\c one" -I"C:\c two"', Profile.CompileExtras(True)) > 0) and
      (Pos('-I"C:\cpp"', Profile.CompileExtras(False)) > 0) and (Pos('-I"C:\c one"', Profile.CompileExtras(False)) = 0) and
      (Profile.LinkExtras = ' -static -L"C:\lib"'), 'include and library flags ' + Profile.CompileExtras(True));
    Profile.WriteSettings(Ini, 'T', ExtractFilePath(ParamStr(0)));
    Check(Ini.ReadString('T', 'Bins', '') = Own + ';%path%\' + ExtractFileName(Dir) + '\tools',
      'folders inside the IDE folder written as %path%');
    Refused := False;
    Profile.GppName := 'missing++.exe';
    try Profile.UpdatePrograms except Refused := True end;
    Check(Refused, 'missing compiler refused');
    Profile.DefaultSettings;
    Profile.CompOpt := '';
    Profile.LinkOpt := '';
    Profile.UpdatePrograms;
    Check((Profile.BinDir.Count = 1) and (Profile.MakeName = 'mingw32-make.exe') and
      (Profile.CompileExtras(False) = '') and (Profile.LinkExtras = ''), 'defaults restored');
  finally Ini.Free end;
end;

procedure ProfileOptions(Profile: TdevCompilerSet);
var Flags: TCompilerFlags; Values: TCompilerOptionsValues; Bad: Boolean;
begin
  Values := TCompilerOptionsValues.FromString('0000002200100000000000000');
  Flags := Profile.Flags(Values, False);
  Check((Flags.C = ' -O2 -m64 -Wall') and (Flags.Cpp = Flags.C) and
    (Flags.Link = ' -m64'), 'legacy options');
  Values := TCompilerOptionsValues.FromString('0;0;0;0;0;0;3;2;18;0;1;1;0;0;0;0;0;0;1;0;0;1;1;0;0;1');
  Flags := Profile.Flags(Values, False);
  Check((Pos('-std=c++17', Flags.Cpp) <> 0) and (Pos('-std=', Flags.C) = 0)
    and (Pos('-Wextra', Flags.C) <> 0) and (Pos('-pipe', Flags.Cpp) <> 0), 'C++ dialect and common flags');
  Check((Flags.Make = ' -j1') and (Flags.Link = ' -m64 -g3 -s'), 'make and link flags');
  Values[8] := 13;
  Flags := Profile.Flags(Values, True);
  Check((Pos('-std=c17', Flags.C) <> 0) and (Pos('-std=', Flags.Cpp) = 0)
    and (Pos('-O3', Flags.Cpp) = 0) and (Pos(' -s', Flags.Link) = 0), 'C dialect, debug preserves symbols');
  Bad := False;
  Values[8] := 999;
  try Profile.Flags(Values, False) except on E: Exception do Bad := True end;
  Check(Bad, 'bad compiler option rejected');
end;

procedure NewProjects;
var
  Templates, Dir, Dev, Source: String;
  List: TArray<TProjectTemplate>;
  T: TProjectTemplate;
  Created: TStringList;
  P: TDevProject;
  Refused, Console: Boolean;
  function Make(const Template, Path, Name: String; Cpp: Boolean): Boolean;
  begin
    Created.Clear;
    Result := True;
    try
      CreateProjectFromTemplate(Templates + Template, Path, Name, Cpp, '0;0;0', Created);
    except on E: Exception do Result := False end;
  end;
  function Same(const A, B: String): Boolean;
  begin
    Result := TFile.ReadAllText(A) = TFile.ReadAllText(B);
  end;
begin
  Templates := IncludeTrailingPathDelimiter(ExpandFileName('Templates'));
  List := ListTemplates(Templates);
  Console := False;
  for T in List do begin
    Check(T.UnitCount > 0, 'templates without units are hidden');
    if T.Name = 'Console Application' then Console := (T.ProjectType = 1) and (T.Category = 'Basic');
  end;
  Check((Length(List) >= 15) and (ExtractFileName(List[0].FileName) = '1-WinApp.template') and Console,
    'template list in file order');
  Created := TStringList.Create;
  try
    Dir := ExtractFilePath(ParamStr(0)) + 'newproject-' + IntToStr(GetTickCount64);
    ForceDirectories(Dir + '\cpp');
    ForceDirectories(Dir + '\c');
    ForceDirectories(Dir + '\dll');
    Dev := Dir + '\cpp\Hello.dev';
    TFile.WriteAllText(Dev, 'replace me');
    Check(Make('2-ConsoleApp.template', Dev, 'Hello', True) and (Created.Count = 2) and
      SameFileName(Created[1], Dev), 'C++ console project written');
    Check(Same(Dir + '\cpp\main.cpp', Templates + 'ConsoleApp_cpp.txt'), 'C++ unit text');
    P := TDevProject.Create(Dev);
    try
      Check((Length(P.UnitFiles) = 1) and SameFileName(P.Source, Dir + '\cpp\main.cpp') and
        P.Options.useGPP and (P.Options.typ = dptCon) and SameFileName(P.Target, Dir + '\cpp\Hello.exe') and
        (Length(P.Options.CompilerOptions) = 3), 'generated project loads');
    finally P.Free end;
    Source := TFile.ReadAllText(Dir + '\cpp\main.cpp');
    TFile.WriteAllText(Dir + '\cpp\main.cpp', Source + '// edited');
    Refused := not Make('2-ConsoleApp.template', Dir + '\cpp\Other.dev', 'Other', True);
    Check(Refused and (Created.Count = 0) and not FileExists(Dir + '\cpp\Other.dev') and
      (TFile.ReadAllText(Dir + '\cpp\main.cpp') = Source + '// edited'), 'existing unit protected');
    Check(Make('2-ConsoleApp.template', Dir + '\c\Plain.dev', 'Plain', False) and
      Same(Dir + '\c\main.c', Templates + 'ConsoleApp_c.txt') and not FileExists(Dir + '\c\main.cpp'),
      'C console project');
    P := TDevProject.Create(Dir + '\c\Plain.dev');
    try
      Check(not P.Options.useGPP and SameFileName(P.Source, Dir + '\c\main.c'), 'C project loads');
    finally P.Free end;
    TFile.WriteAllText(Dir + '\dll\dll.h', 'keep');
    Check(not Make('4-DLL.template', Dir + '\dll\Lib.dev', 'Lib', True) and
      not FileExists(Dir + '\dll\dllmain.cpp') and (TFile.ReadAllText(Dir + '\dll\dll.h') = 'keep'),
      'second unit conflict writes nothing');
    SysUtils.DeleteFile(Dir + '\dll\dll.h');
    Check(Make('4-DLL.template', Dir + '\dll\Lib.dev', 'Lib', True) and (Created.Count = 3), 'DLL project');
    P := TDevProject.Create(Dir + '\dll\Lib.dev');
    try
      Check((P.Options.typ = dptDyn) and (P.Options.CppCompilerCmd = '-DBUILDING_DLL=1') and
        (Length(P.UnitFiles) = 2), 'template options kept');
    finally P.Free end;
    Check(not Make('5-Empty.template', Dir + '\empty\Blank.dev', 'Blank', True), 'missing folder refused');
    ForceDirectories(Dir + '\empty');
    Check(Make('5-Empty.template', Dir + '\empty\Blank.dev', 'Blank', True) and
      FileExists(Dir + '\empty\main.cpp') and (Length(TFile.ReadAllBytes(Dir + '\empty\main.cpp')) = 0),
      'empty project');
    Check(not Make('2-ConsoleApp.template', Dir + '\x\Bad.txt', 'Bad', True), '.dev extension required');
  finally Created.Free end;
end;

procedure ProjectUnits;
var
  Dir, Dev, Before, After, Tail: String;
  P: TDevProject;
  Ini: TIniFile;
  Refused: Boolean;
begin
  Dir := ExtractFilePath(ParamStr(0)) + 'projectunits-' + IntToStr(GetTickCount64);
  ForceDirectories(Dir + '\src');
  Dev := Dir + '\Units.dev';
  // Unit numbers out of order, a custom key and a trailing section the writer must keep.
  Before := '[Project]'#13#10'FileName=Units.dev'#13#10'Name=Units'#13#10'UnitCount=2'#13#10'Type=1'#13#10 +
    'IsCpp=1'#13#10'Custom=keep me'#13#10#13#10'[Unit2]'#13#10'FileName=b.cpp'#13#10'CompileCpp=1'#13#10 +
    'Folder='#13#10'Compile=1'#13#10'Link=1'#13#10'Priority=1000'#13#10'OverrideBuildCmd=0'#13#10'BuildCmd='#13#10 +
    #13#10'[Unit1]'#13#10'FileName=a.cpp'#13#10'CompileCpp=1'#13#10'Folder='#13#10'Compile=1'#13#10'Link=1'#13#10 +
    'Priority=1000'#13#10'OverrideBuildCmd=0'#13#10'BuildCmd='#13#10;
  Tail := #13#10'[VersionInfo]'#13#10'Major=1'#13#10'Minor=2'#13#10;
  TFile.WriteAllText(Dev, Before + Tail);
  TFile.WriteAllText(Dir + '\a.cpp', 'int main() { return 0; }');
  TFile.WriteAllText(Dir + '\b.cpp', '');
  TFile.WriteAllText(Dir + '\src\c.h', '');
  TFile.WriteAllText(Dir + '\src\notes.txt', '');
  P := TDevProject.Create(Dev);
  try
    P.AddUnits([Dir + '\src\c.h', Dir + '\src\notes.txt']);
    Check((Length(P.UnitFiles) = 4) and SameFileName(P.UnitFiles[0], Dir + '\a.cpp') and
      SameFileName(P.UnitFiles[2], Dir + '\src\c.h'), 'units added after existing ones');
    Refused := False;
    try P.AddUnits([Dir + '\a.cpp']) except Refused := True end;
    Check(Refused, 'duplicate unit refused');
  finally P.Free end;
  After := TFile.ReadAllText(Dev);
  Ini := TIniFile.Create(Dev);
  try
    Check((Ini.ReadInteger('Project', 'UnitCount', 0) = 4) and (Ini.ReadString('Project', 'Custom', '') = 'keep me') and
      (Ini.ReadString('Unit3', 'FileName', '') = 'src\c.h') and Ini.ReadBool('Unit3', 'Link', False) and
      Ini.ReadBool('Unit3', 'CompileCpp', False) and not Ini.ReadBool('Unit4', 'Compile', True) and
      (Ini.ReadString('Unit1', 'FileName', '') = 'a.cpp') and (Ini.ReadInteger('VersionInfo', 'Minor', 0) = 2),
      'added units written like TProject.SaveUnits');
  finally Ini.Free end;
  Check(StartsStr('[Project]'#13#10'FileName=Units.dev'#13#10'Name=Units'#13#10'UnitCount=4'#13#10'Type=1'#13#10 +
    'IsCpp=1'#13#10'Custom=keep me'#13#10#13#10'[VersionInfo]'#13#10'Major=1'#13#10'Minor=2'#13#10#13#10'[Unit1]', After) and
    EndsStr('BuildCmd='#13#10, After) and (Pos('[Unit2]'#13#10'FileName=b.cpp', After) > 0),
    'other sections keep their text');
  P := TDevProject.Create(Dev);
  try
    P.RemoveUnit(Dir + '\b.cpp');
    Check((Length(P.UnitFiles) = 3) and SameFileName(P.UnitFiles[1], Dir + '\src\c.h'), 'unit removed and renumbered');
    Refused := False;
    try P.RemoveUnit(Dir + '\b.cpp') except Refused := True end;
    Check(Refused, 'removing a non-member refused');
    TFile.WriteAllText(Dev, TFile.ReadAllText(Dev) + '; edited outside');
    Refused := False;
    try P.RemoveUnit(Dir + '\src\notes.txt') except Refused := True end;
    Check(Refused and (Pos('notes.txt', TFile.ReadAllText(Dev)) > 0), 'external edits not overwritten');
  finally P.Free end;
  P := TDevProject.Create(Dev);
  try
    P.RemoveUnit(Dir + '\src\notes.txt');
    P.RemoveUnit(Dir + '\src\c.h');
    Refused := False;
    try P.RemoveUnit(Dir + '\a.cpp') except Refused := True end;
    Check(Refused and (Length(P.UnitFiles) = 1) and FileExists(Dir + '\b.cpp'), 'last unit kept and files stay on disk');
    TFile.WriteAllText(Dir + '\res.rc', '');
    P.AddUnits([Dir + '\res.rc']);
  finally P.Free end;
  Ini := TIniFile.Create(Dev);
  try
    Check((Ini.ReadString('Unit2', 'FileName', '') = 'res.rc') and Ini.ReadBool('Unit2', 'Compile', False) and
      not Ini.ReadBool('Unit2', 'Link', True), 'resource unit compiles but does not link');
  finally Ini.Free end;
end;

procedure ProjectOptions;
var
  Dir, Dev, Before, After: String;
  P: TDevProject;
  O: TProjOptions;
  U: TArray<TUnitInfo>;
  Ini: TIniFile;
  Refused: Boolean;
begin
  Dir := ExtractFilePath(ParamStr(0)) + 'projectoptions-' + IntToStr(GetTickCount64);
  ForceDirectories(Dir);
  Dev := Dir + '\Opts.dev';
  // Includes written by Delphi's TStrings.DelimitedText: quoted when a path has spaces.
  Before := '[Project]'#13#10'FileName=Opts.dev'#13#10'Name=Opts'#13#10'UnitCount=2'#13#10'Type=1'#13#10 +
    'IsCpp=1'#13#10'Includes="C:\Program Files\inc";C:\x'#13#10'Custom=keep'#13#10#13#10 +
    '[Unit1]'#13#10'FileName=a.cpp'#13#10'Priority=1000'#13#10#13#10'[Unit2]'#13#10'FileName=b.cpp'#13#10 +
    'Priority=1000'#13#10;
  TFile.WriteAllText(Dev, Before);
  P := TDevProject.Create(Dev);
  O := TProjOptions.Create;
  try
    Check((P.Options.Includes.Count = 2) and (P.Options.Includes[0] = 'C:\Program Files\inc') and
      (P.Options.Includes[1] = 'C:\x'), 'quoted include list');
    O.Assign(P.Options);
    O.CompilerOptions := Copy(P.Options.CompilerOptions);
    P.SaveOptions('Opts', O, P.Units);
    Check(TFile.ReadAllText(Dev) = Before, 'unchanged options write nothing');
    O.typ := dptGUI;
    O.Libs.Add('C:\lib dir');
    O.Libs.Add('lib2');
    O.IncludeVersionInfo := True;
    O.VersionInfo.Major := 3;
    O.VersionInfo.ProductName := 'Opts Pro';
    O.OverrideOutput := True;
    O.OverridenOutput := 'Custom.exe';
    U := P.Units;
    U[1].Compile := False;
    U[0].Priority := 5;
    P.SaveOptions('Opts Renamed', O, U);
    Check((P.Name = 'Opts Renamed') and (P.Options.typ = dptGUI) and (P.Options.Libs.Count = 2) and
      (P.Options.Libs[0] = 'C:\lib dir') and SameFileName(P.Target, Dir + '\Custom.exe'), 'options reloaded');
    Refused := False;
    try P.SaveOptions('', O, U) except Refused := True end;
    Check(Refused, 'blank project name refused');
  finally
    O.Free;
    P.Free;
  end;
  After := TFile.ReadAllText(Dev);
  Ini := TIniFile.Create(Dev);
  try
    Check((Ini.ReadString('Project', 'Name', '') = 'Opts Renamed') and (Ini.ReadInteger('Project', 'Type', -1) = 0) and
      (Ini.ReadString('Project', 'Custom', '') = 'keep') and (Ini.ReadInteger('VersionInfo', 'Major', 0) = 3) and
      (Ini.ReadString('VersionInfo', 'ProductName', '') = 'Opts Pro') and
      (Ini.ReadInteger('Project', 'OverrideOutput', 0) = 1) and (Ini.ReadInteger('Unit2', 'Compile', 1) = 0) and
      (Ini.ReadInteger('Unit1', 'Priority', 0) = 5), 'changed keys written like TProject.SaveOptions');
  finally Ini.Free end;
  Check((Pos('Libs="C:\lib dir";lib2', After) > 0) and
    (Pos('Includes="C:\Program Files\inc";C:\x', After) > 0), 'list encoding');
  Check(Pos(#13#10'[VersionInfo]'#13#10, After) > 0, 'missing section appended');
end;
procedure VirtualFolders;
var
  Dir, Dev: String;
  P: TDevProject;
  F: TStringList;
  U: TArray<TUnitInfo>;
  Ini: TIniFile;
  Refused: Boolean;
begin
  Dir := ExtractFilePath(ParamStr(0)) + 'folders-' + IntToStr(GetTickCount64);
  ForceDirectories(Dir);
  Dev := Dir + '\Folders.dev';
  TFile.WriteAllText(Dev, '[Project]'#13#10'Name=Folders'#13#10'UnitCount=3'#13#10'Type=1'#13#10 +
    'Folders="Header Files",Sources,Sources/Sub'#13#10#13#10'[Unit1]'#13#10'FileName=a.cpp'#13#10'Folder=Sources'#13#10 +
    #13#10'[Unit2]'#13#10'FileName=b.cpp'#13#10'Folder=Sources/Sub'#13#10#13#10'[Unit3]'#13#10'FileName=a.h'#13#10 +
    'Folder=Header Files'#13#10);
  TFile.WriteAllText(Dir + '\c.cpp', '');
  P := TDevProject.Create(Dev);
  F := TStringList.Create;
  try
    Check((P.Folders.Count = 3) and (P.Folders[0] = 'Header Files') and (P.Units[1].Folder = 'Sources/Sub'),
      'folders and unit folders load');
    P.AddUnits([Dir + '\c.cpp'], 'Sources/Sub');
    Check(P.Units[3].Folder = 'Sources/Sub', 'unit added into the selected folder');
    F.Assign(P.Folders);
    U := P.Units;
    RenameVirtualFolder(F, U, 'Sources', 'Code');
    Check((F[1] = 'Code') and (F[2] = 'Code/Sub') and (U[0].Folder = 'Code') and (U[1].Folder = 'Code/Sub') and
      (U[2].Folder = 'Header Files'), 'rename moves subfolders and units');
    Refused := False;
    try RenameVirtualFolder(F, U, 'Code/Sub', 'Code') except Refused := True end;
    Check(Refused, 'rename onto an existing folder refused');
    RemoveVirtualFolder(F, U, 'Code/Sub');
    Check((F.Count = 2) and (U[1].Folder = 'Code') and (U[3].Folder = 'Code'), 'removed folder hands units to its parent');
    P.SaveFolders(F, U);
    Check((P.Folders.CommaText = '"Header Files",Code') and (P.Units[1].Folder = 'Code'), 'folders saved and reloaded');
  finally
    F.Free;
    P.Free;
  end;
  Ini := TIniFile.Create(Dev);
  try
    Check((Ini.ReadString('Project', 'Folders', '') = '"Header Files",Code') and
      (Ini.ReadString('Unit1', 'Folder', '') = 'Code') and (Ini.ReadString('Unit3', 'Folder', '') = 'Header Files') and
      FileExists(Dir + '\c.cpp'), 'folder keys written like TProject.SaveToFile');
  finally Ini.Free end;
end;

procedure MI;
var
  R: TMIRecord;
begin
  Check(ParseMILine(BytesOf('(gdb) '#13#10)) = nil, 'prompt');
  R := ParseMILine(BytesOf('78^done,stack=[frame={level="0",func="main"},frame={level="1",func="caller"}]'#13#10));
  try
    Check((R.Kind = mrResult) and (R.Token = 78) and (R.Cls = 'done'), 'result');
    Check(R.Results.Get('stack').Items[1].S('func') = 'caller', 'nested frame');
  finally R.Free end;
  R := ParseMILine(BytesOf('~"a\042b\n"'));
  try
    Check((R.Kind = mrConsole) and (R.Text = 'a"b'#10), 'stream');
  finally R.Free end;
  Check(MIQuote('a\"b') = '"a\\\"b"', 'quote');
end;

procedure TerminalPeer;
var
  H, Input: THandle;
  N: DWORD;
  S, Line, Block: RawByteString;
  B: Byte;
  I: Integer;
  Info: TConsoleScreenBufferInfo;
  SI: TStartupInfoW;
  PI: TProcessInformation;
  Cmd: UnicodeString;
  procedure Put(const Text: RawByteString);
  var Written: DWORD;
  begin
    if Length(Text) > 0 then
      if not Windows.WriteFile(H, Text[1], Length(Text), Written, nil) or
        (Written <> DWORD(Length(Text))) then Halt(91);
  end;
begin
  H := CreateFile('CONOUT$', GENERIC_READ or GENERIC_WRITE, FILE_SHARE_READ or FILE_SHARE_WRITE,
    nil, OPEN_EXISTING, 0, 0);
  Input := CreateFile('CONIN$', GENERIC_READ or GENERIC_WRITE, FILE_SHARE_READ or FILE_SHARE_WRITE,
    nil, OPEN_EXISTING, 0, 0);
  if (H = INVALID_HANDLE_VALUE) or (Input = INVALID_HANDLE_VALUE) then Halt(92);
  if ParamStr(2) = 'wait' then begin Sleep(INFINITE); Halt(0) end;
  SetConsoleOutputCP(CP_UTF8);
  SetConsoleCP(CP_UTF8);
  if ParamStr(2) = 'flood' then begin
    Block := '';
    for I := 1 to 64 do Block := Block + StringOfChar('x', 62) + #13#10;
    for I := 1 to 12800 do Put(Block); // 50 MiB
    Put('FLOOD-DONE'#13#10);
    Halt(37);
  end;
  Put('PEER-READY'#13#10);
  Put('DIR=' + UTF8String(GetCurrentDir) + #13#10);
  Line := '';
  while Windows.ReadFile(Input, B, 1, N, nil) and (N = 1) do begin
    if B = 10 then begin
      S := TrimRight(Line); Line := '';
      if S = 'size' then begin
        if GetConsoleScreenBufferInfo(H, Info) then
          Put('SIZE=' + IntToStr(Info.dwSize.X) + 'x' + IntToStr(Info.dwSize.Y) + #13#10);
      end else if S = 'wait' then begin
        Put('WAITING'#13#10);
        Sleep(INFINITE);
      end else if S = 'spawn' then begin
        FillChar(SI, SizeOf(SI), 0);
        SI.cb := SizeOf(SI);
        Cmd := UTF8Decode(QuoteTerminalArgument(ParamStr(0)) + ' --terminal-peer wait');
        UniqueString(Cmd);
        if not CreateProcessW(nil, PWideChar(Cmd), nil, nil, False, 0, nil, nil, SI, PI) then Halt(93);
        CloseHandle(PI.hThread); CloseHandle(PI.hProcess);
        Put('CHILD=' + IntToStr(PI.dwProcessId) + ';'#13#10);
      end else if S = 'exit' then Halt(37)
      else Put('ECHO=' + S + #13#10);
    end else if B <> 13 then Line := Line + AnsiChar(B);
  end;
  Halt(0);
end;

procedure TerminalBackend;
var
  Session: TConPtySession;
  State: TConPtyState;
  Fault: TConPtyFault;
  Problem: String;
  Code: DWORD;
  Deadline: QWord;
  Part, Seen: RawByteString;
  Total: Int64;
  Child: THandle;
  Pid, I, ResizeCount: Integer;
  Failed: Boolean;
  Shell: String;
  procedure WaitForText(const Wanted: RawByteString);
  begin
    Deadline := GetTickCount64 + 15000;
    repeat
      Part := Session.ReadOutput(65536);
      Seen := Seen + Part;
      if Session.QueuedOutput > TerminalOutputCapacity then raise Exception.Create('terminal output bound');
      if Pos(Wanted, Seen) <> 0 then Exit;
      Session.Status(State, Problem, Code);
      if State = psFailed then raise Exception.Create(Problem);
      Sleep(5);
    until GetTickCount64 >= Deadline;
    raise Exception.Create('Terminal timed out waiting for ' + String(Wanted) + ': ' + String(Seen));
  end;
  procedure WaitForEnd;
  begin
    Deadline := GetTickCount64 + 120000;
    repeat
      Part := Session.ReadOutput(65536);
      Inc(Total, Length(Part));
      if Length(Part) > 0 then begin
        Seen := Copy(Seen + Part, Max(1, Length(Seen + Part) - 255), 256);
      end;
      Session.Status(State, Problem, Code);
      if (State in [psExited, psFailed]) and (Session.QueuedOutput = 0) then Exit;
      if Length(Part) = 0 then Sleep(2);
    until GetTickCount64 >= Deadline;
    raise Exception.Create('Terminal shutdown timed out');
  end;
begin
  Failed := False;
  try
    Session := TConPtySession.Create(ParamStr(0), GetCurrentDir, '', nil, nil, 80, 25, pfEventCreation);
    Session.Free;
  except
    on E: Exception do Failed := True;
  end;
  Check(Failed, 'event initialization failure cleans up without waiting on an unstarted thread');
  for Fault := pfMissingCreate to pfMissingClose do begin
    Check(not ConPtyAvailable(Fault), 'missing ConPTY export');
    Session := TConPtySession.Create(ParamStr(0), GetCurrentDir, '', ['--terminal-peer'], nil, 80, 25, Fault);
    try
      Total := 0; Seen := ''; WaitForEnd;
      Check((State = psFailed) and (Pos('1809', Problem) > 0), 'unavailable terminal message');
    finally Session.Free end;
  end;
  if not ConPtyAvailable then begin WriteLn('ConPTY unavailable; live backend tests skipped'); Exit end;
  for Fault := pfAfterPipes to pfAfterProcess do begin
    Session := TConPtySession.Create(ParamStr(0), GetCurrentDir, '', ['--terminal-peer'], nil, 80, 25, Fault);
    try
      Total := 0; Seen := ''; WaitForEnd;
      Check(State = psFailed, 'injected startup failure');
    finally Session.Free end;
  end;
  Session := TConPtySession.Create(ParamStr(0), GetCurrentDir, '', ['--terminal-peer'], nil, 80, 25, pfResizeOnceFailure);
  try
    Seen := ''; Total := 0;
    WaitForText('PEER-READY');
    Check(not Session.Send(StringOfChar('x', TerminalInputCapacity + 1)), 'oversized input rejected');
    WaitForText('DIR=' + UTF8String(GetCurrentDir));
    Check(Session.Send(UTF8String('hello '#$E4#$B8#$AD#$F0#$9F#$98#$80#13)), 'send Unicode');
    WaitForText('ECHO=hello '#$E4#$B8#$AD#$F0#$9F#$98#$80);
    Check(not Session.Resize(90, 30), 'failed resize is reported');
    Check((Session.Cols = 80) and (Session.Rows = 25), 'failed resize keeps the actual dimensions');
    Check(Session.Resize(90, 30) and (Session.Cols = 90) and (Session.Rows = 30), 'failed resize can be retried');
    ResizeCount := Session.ResizeCallCount;
    Check(Session.Resize(90, 30) and (Session.ResizeCallCount = ResizeCount), 'unchanged dimensions skip ConPTY resize');
    Check(Session.Resize(100, 35), 'genuine terminal resize accepted');
    ResizeCount := Session.ResizeCallCount;
    Check(Session.Send('size'#13), 'send size');
    WaitForText('SIZE=100x35');
    Check(Session.ResizeCallCount = ResizeCount, 'output processing adds no redundant resize');
    Check(Session.Resize(MaxTerminalCols + 500, MaxTerminalRows + 500), 'maximum terminal size accepted');
    Check((Session.Cols = MaxTerminalCols) and (Session.Rows = MaxTerminalRows), 'backend clamps maximum dimensions');
    ResizeCount := Session.ResizeCallCount;
    Check(Session.Resize(MaxTerminalCols, MaxTerminalRows) and (Session.ResizeCallCount = ResizeCount),
      'maximum dimensions remain unchanged without another resize');
    Check(Session.Send('size'#13), 'send maximum size query');
    WaitForText('SIZE=400x200');
    Check(Session.Send('exit'#13), 'send exit');
    WaitForEnd;
    Check((State = psExited) and (Code = 37), 'terminal exit code');
  finally Session.Free end;
  Session := TConPtySession.Create(ParamStr(0), GetCurrentDir, '', ['--terminal-peer'], nil, 80, 25);
  try
    Seen := ''; Total := 0;
    WaitForText('PEER-READY');
    Check(Session.Send('wait'#13), 'start interruptible peer');
    WaitForText('WAITING');
    Check(Session.Send(#3), 'send terminal interrupt');
    WaitForEnd;
    Check((State = psExited) and (Code <> 0), 'interrupt exits peer');
  finally Session.Free end;
  Session := TConPtySession.Create(ParamStr(0), GetCurrentDir, '', ['--terminal-peer'], nil, 80, 25);
  try
    Seen := ''; Total := 0;
    WaitForText('PEER-READY');
    Check(Session.Send('spawn'#13), 'spawn contained child');
    WaitForText('CHILD=');
    Delete(Seen, 1, Pos('CHILD=', Seen) - 1);
    WaitForText(';');
    I := Pos('CHILD=', Seen) + 6;
    Pid := StrToInt(Copy(Seen, I, Pos(';', Copy(Seen, I, MaxInt)) - 1));
    Child := OpenProcess(SYNCHRONIZE, False, Pid);
    Check(Child <> 0, 'open contained child');
    try
      Session.Stop;
      WaitForEnd;
      Check(WaitForSingleObject(Child, 5000) = WAIT_OBJECT_0, 'contained child stopped');
    finally CloseHandle(Child) end;
  finally Session.Free end;
  for I := 1 to 5 do begin
    Session := TConPtySession.Create(ParamStr(0), GetCurrentDir, '', ['--terminal-peer'], nil, 80, 25);
    Session.Stop;
    Session.Free;
    Check(True, 'rapid session shutdown');
  end;
  for I := 1 to 2 do begin
    if I = 1 then Shell := SysUtils.GetEnvironmentVariable('SystemRoot') + '\System32\cmd.exe'
    else Shell := SysUtils.GetEnvironmentVariable('SystemRoot') + '\System32\WindowsPowerShell\v1.0\powershell.exe';
    if not FileExists(Shell) then Continue;
    Session := TConPtySession.Create(Shell, GetCurrentDir, '', nil, nil, 80, 25);
    try
      Seen := ''; Total := 0;
      if I = 1 then begin
        Check(Session.Send('set /a 17*19'#13), 'send cmd smoke');
        WaitForText('323');
      end else begin
        Check(Session.Send('Write-Output (''PS-''+''OK'')'#13), 'send PowerShell smoke');
        WaitForText('PS-OK');
      end;
      Check(Session.Send('exit'#13), 'exit shell smoke');
      WaitForEnd;
      Check((State = psExited) and (Code = 0), 'shell smoke exit');
    finally Session.Free end;
  end;
  Session := TConPtySession.Create(ParamStr(0), GetCurrentDir, '', ['--terminal-peer', 'flood'], nil, 80, 25);
  try
    Seen := ''; Total := 0; WaitForEnd;
    Check((State = psExited) and (Code = 37) and (Pos('FLOOD-DONE', Seen) > 0), 'streamed flood completed');
    WriteLn('ConPTY flood bytes drained: ', Total);
  finally Session.Free end;
end;

procedure TerminalModel;
var
  S: TTerminalScreen;
  C: TTerminalCell;
  T: UTF8String;
  I: Integer;
begin
  S := TTerminalScreen.Create(8, 3);
  try
    S.Feed('abc'#13#10'de');
    Check(S.DisplayText(0, 0, 7, 1) = 'abc'#13#10'de', 'terminal printable, CR and LF');
    S.Feed(#8'Z'#9'Q');
    Check(S.Cell(1, 1).Text = 'Z', 'terminal backspace');
    Check(S.Cell(7, 1).Text = 'Q', 'terminal tab stop');
    S.Feed(#27'[2;3H@');
    Check((S.CursorX = 3) and (S.CursorY = 1) and (S.Cell(2, 1).Text = '@'), 'terminal absolute cursor');
    S.Feed(#27'[1A'#27'[2C');
    Check((S.CursorX = 5) and (S.CursorY = 0), 'terminal relative cursor');
    S.Feed(#27'[1;31;44mX');
    C := S.Cell(5, 0);
    Check((C.Fore = 1) and (C.Back = 4), 'terminal SGR 16 colors');
    S.Feed(#27'[0;38;5;201;48;2;1;2;3mY');
    C := S.Cell(6, 0);
    Check((C.Fore = 201) and (C.Back = TrueColorFlag or $010203), 'terminal indexed and RGB colors');
    S.Feed(#27'[1;4;7mZ');
    C := S.Cell(7, 0);
    Check((C.Attr and (AttrBold or AttrUnderline or AttrInverse)) =
      (AttrBold or AttrUnderline or AttrInverse), 'terminal text attributes');
    S.Feed(#27'[?25l');
    Check(not S.CursorVisible, 'terminal cursor visibility');
    S.Feed(#27'[?1h');
    Check(S.ApplicationCursor, 'terminal application cursor mode');
    S.Feed(#27'[?2004h');
    Check(S.BracketedPaste, 'terminal bracketed paste mode');
    S.Feed(#27'[?1049hALT'#27'[?1049l');
    Check(not S.Alternate and (S.Cell(0, 0).Text = 'a'), 'terminal alternate buffer restores primary');
    S.Feed(#27'[2J');
    Check(S.Cell(0, 0).Text = ' ', 'terminal erase display');
    S.Feed('12'#27'[1K');
    Check((S.Cell(0, 0).Text = ' ') and (S.Cell(2, 0).Text = ' '), 'terminal erase line');
    S.Feed(#27'[2;3r'#27'[3;1H'#13#10'R');
    Check(S.Cell(0, 2).Text = 'R', 'terminal scroll region');
    S.Feed(#27'[?7l');
    S.Resize(4, 4);
    Check((S.Cols = 4) and (S.Rows = 4), 'terminal resize bounds');
    S.Feed(#27'[?7h'#27'[2J'#27'[H');
    T := #$E4#$B8#$AD#$CC#$81#$F0#$9F#$98#$80;
    for I := 1 to Length(T) do S.Feed(T[I]);
    Check((S.Cell(0, 0).Text = #$E4#$B8#$AD#$CC#$81) and
      (S.Cell(0, 0).Width = 2) and (S.Cell(1, 0).Width = 0), 'terminal incremental Unicode, wide and combining');
    S.Feed(#27'[?1049h');
    Check(S.Cell(0, 0).Text = ' ', 'terminal alternate buffer starts blank');
    S.Feed(#27'[?1049l');
    Check(S.Cell(0, 0).Text = #$E4#$B8#$AD#$CC#$81, 'terminal alternate buffer retains primary');
    S.Feed(#27'[?25h'#27'[?2004l'#27'[?1l');
    S.Feed(#27'[999;999H');
    Check((S.CursorX = 3) and (S.CursorY = 3), 'terminal cursor clamps to resized screen');
    S.Resize(MaxTerminalCols + 500, MaxTerminalRows + 500);
    Check((S.Cols = MaxTerminalCols) and (S.Rows = MaxTerminalRows), 'terminal model clamps maximum dimensions');
  finally S.Free end;
  S := TTerminalScreen.Create(4, 2);
  try
    S.Feed('abcdE');
    Check((S.Cell(0, 1).Text = 'E') and (S.CursorX = 1), 'terminal delayed wrap');
    S.Feed(#27'[?7l'#27'[1;4HXY');
    Check(S.Cell(3, 0).Text = 'Y', 'terminal no-wrap edge behavior');
  finally S.Free end;
  S := TTerminalScreen.Create(5, 2);
  try
    for I := 1 to 30 do S.Feed('L'#13#10);
    Check((S.HistoryCount <= 5000) and (S.DisplayCell(0, S.HistoryCount).Text = 'L'),
      'terminal bounded scrollback');
    S.Resize(2, 2);
    Check(S.HistoryCount <= MaxHistoryCells div 2, 'terminal scrollback memory bound after resize');
    S.Feed(#27'[?1049h'#27'[?1049l'#27'[2J'#27'[H'#27'[?');
    S.Feed(StringOfChar('9', 180) + 'mOK');
    Check(S.Cell(0, 0).Text = 'O', 'terminal malformed and oversized CSI recovers without garbage');
    S.Feed(#27']0;ignored title'#7'Z');
    Check(S.Cell(1, 0).Text = 'K', 'terminal OSC ignored safely');
  finally S.Free end;
end;

procedure TerminalKeyRouting;
var M: TTerminalKeyResult;
begin
  M := RouteTerminalKey(Ord('C'), True, False, False, True, False);
  Check((M.Route = trCopy) and (M.Data = ''), 'selected Ctrl+C copies');
  M := RouteTerminalKey(Ord('C'), True, False, False, False, False);
  Check((M.Route = trInterrupt) and (M.Data = #3), 'unselected Ctrl+C interrupts');
  M := RouteTerminalKey(Ord('C'), True, True, False, False, False);
  Check(M.Route = trCopy, 'Ctrl+Shift+C copies');
  M := RouteTerminalKey(Ord('V'), True, True, False, False, False);
  Check(M.Route = trPaste, 'Ctrl+Shift+V pastes');
  M := RouteTerminalKey(VK_INSERT, False, True, False, False, False);
  Check(M.Route = trPaste, 'Shift+Insert pastes');
  M := RouteTerminalKey(VK_INSERT, False, False, False, False, False);
  Check((M.Route = trInput) and (M.Data = #27'[2~'), 'Insert key sequence');
  M := RouteTerminalKey(VK_UP, False, False, False, False, False);
  Check(M.Data = #27'[A', 'normal cursor key');
  M := RouteTerminalKey(VK_UP, False, False, False, False, True);
  Check(M.Data = #27'OA', 'application cursor key');
  M := RouteTerminalKey(Ord('A'), True, False, False, False, False);
  Check(M.Data = #1, 'Ctrl+A');
  Check(IsAltGrCombination(Ord('E'), True, True), 'Ctrl+Alt letter identified as AltGr');
  M := RouteTerminalKey(Ord('E'), True, False, True, False, False);
  Check((M.Route = trNone) and (M.Data = ''), 'AltGr does not generate a terminal control byte');
  Check(TerminalKeyTypes(Ord('A'), False, False) and TerminalKeyTypes(VK_SPACE, False, False) and
    TerminalKeyTypes(VK_OEM_1, False, False) and TerminalKeyTypes(VK_NUMPAD7, False, False) and
    TerminalKeyTypes(VK_PACKET, False, False) and TerminalKeyTypes(Ord('E'), True, True), 'typing keys pass to the terminal as characters');
  Check(not TerminalKeyTypes(Ord('A'), True, False) and not TerminalKeyTypes(Ord('A'), False, True) and
    not TerminalKeyTypes(VK_RETURN, False, False) and not TerminalKeyTypes(VK_F5, False, False) and
    not TerminalKeyTypes(VK_DELETE, False, False), 'shortcuts and editing keys do not count as typing');
  Check(TerminalBindingConflicts(Ord('E'), True, False, True), 'AltGr binding is reserved for text');
  Check(not TerminalBindingConflicts(VK_OEM_3, True, False, False), 'default terminal toggle leaves shell input available');
  Check(SafeTerminalToggleBinding(VK_OEM_3, True, False, False), 'default terminal toggle binding is safe');
  Check(SafeTerminalToggleBinding(VK_OEM_3, True, True, False), 'custom terminal toggle binding is safe');
  Check(TerminalShortcutDispatchAllowed(VK_OEM_3, True, False, False,
    VK_OEM_3, True, False, False, True, True), 'default terminal toggle dispatch allowed');
  Check(TerminalShortcutDispatchAllowed(VK_OEM_3, True, True, False,
    VK_OEM_3, True, True, False, True, False), 'custom terminal toggle dispatch allowed');
  Check(not TerminalShortcutDispatchAllowed(VK_OEM_3, True, False, False,
    VK_OEM_3, True, True, False, True, False), 'customized toggle uses current binding');
  Check(TerminalShortcutDispatchAllowed(VK_F10, False, False, False,
    VK_F10, False, False, False, False, True), 'default Compile reaches IDE from terminal focus');
  Check(TerminalShortcutDispatchAllowed(VK_F9, False, False, False,
    VK_F9, False, False, False, False, True), 'default Run reaches IDE from terminal focus');
  Check(TerminalShortcutDispatchAllowed(VK_F11, False, False, False,
    VK_F11, False, False, False, False, True), 'default Compile and Run reaches IDE from terminal focus');
  Check(TerminalShortcutDispatchAllowed(VK_F11, False, True, False,
    VK_F11, False, True, False, False, True), 'default Full Screen reaches IDE from terminal focus');
  Check(not TerminalShortcutDispatchAllowed(Ord('C'), True, False, False,
    Ord('C'), True, False, False, False, False), 'custom IDE binding yields conflicting Ctrl+C to shell');
  Check(TerminalShortcutDispatchAllowed(VK_OEM_3, True, True, False,
    VK_OEM_3, True, True, False, False, False), 'custom nonconflicting IDE binding reaches IDE');
  Check(not SafeTerminalToggleBinding(Ord('C'), True, False, False), 'terminal toggle cannot replace Ctrl+C');
  Check(not SafeTerminalToggleBinding(Ord('E'), True, False, True), 'terminal toggle cannot replace AltGr');
  Check(TerminalBindingConflicts(VK_F10, False, False, False), 'terminal function key remains an input conflict');
  M := TerminalCharacter(#$E4#$B8#$AD, False);
  Check(M.Data = #$E4#$B8#$AD, 'Unicode key input');
  Check(TerminalPaste('a'#13#10'b', True) = #27'[200~a'#10'b'#27'[201~', 'bracketed paste framing');
end;

procedure SpiderChecks;
var Before: Integer;
begin
  Before := Checks;
  RunSpiderTests(Check);
  WriteLn(Checks-Before, ' Spiderweb checks passed');
end;

begin
  SetMultiByteConversionCodePage(CP_UTF8);
  SetMultiByteFileSystemCodePage(CP_UTF8);
  SetMultiByteRTLFileSystemCodePage(CP_UTF8);
  if ParamStr(1) = '--spider' then begin
    SpiderChecks;
    Exit;
  end;
  if ParamStr(1) = '--requirements-fixture' then begin RequirementsFixture; Halt(0) end;
  if ParamStr(1) = '--terminal-peer' then TerminalPeer;
  if ParamStr(1) = '--terminal' then begin TerminalBackend; WriteLn(Checks, ' terminal checks passed'); Halt(0) end;
  if (ParamStr(1) = '-I') or (ParamStr(1) = '--runner-child') then FakePython;
  if ParamStr(1) = '--fake-dap' then FakeDap;
  PythonInspectionCore;
  DapCore;
  TransportCore;
  TerminalModel;
  TerminalKeyRouting;
  if (ParamStr(1) = '--output') or (ParamStr(1) = '--wait') then Child;
  RunnerTests(Check);
  if ParamStr(1) = '--rpc-peer' then begin RpcPeer; Halt(0) end;
  SpiderChecks;
  SyncOptions;
  FeatureNegotiation;
  Transport;
  Workers;
  PythonPackageCore;
  Check(SizeOf(Pointer) = 8, 'expected 64-bit');
  Positions;
  MI;
  Reader;
  Database;
  Packages;
  NewProjects;
  ProjectUnits;
  ProjectOptions;
  VirtualFolders;
  if (ParamStr(1) = '--lsp') or (ParamStr(1) = '--toolchains') then LanguageServer;
  if ParamStr(1) = '--toolchains' then begin
    BuildFixture(False);
    BuildFixture(True);
    ProjectTargets(False);
    ProjectTargets(True);
  end;
  WriteLn(Checks, ' checks passed');
end.
