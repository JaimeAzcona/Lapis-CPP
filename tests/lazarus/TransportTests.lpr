// SPDX-License-Identifier: GPL-2.0-or-later
// Regression tests for the findings of the M8.3a review, written from the
// review and the contract, without a look at the fixes. Shows no window: those that
// some tests open are on a desktop of their own.
//
//   TransportTests [names]    runs all tests, or those named: i5 i12
//   TransportTests --list
//
// Each test runs as a process of its own inside a job with a time limit, so a
// hang or a crash is a failure and leaves nothing behind. "must" is a check that
// an open finding requires: it fails on the base commit 9dd8b2f. "keep" holds
// there already. "note" records behaviour that nobody has decided about.
// The tests of TransportAttack were written after the fixes and use what they
// added. There "must" fails on 4e5c3d3. -dBASE leaves them out.
// Exit code 0 means that every must and keep passed.
program TransportTests;

{$mode delphi}{$H+}{$modeswitch nestedprocvars}{$codepage utf8}

uses Interfaces, Windows, SysUtils, Classes, Forms, LspLifecycle, TransportPeer, TransportKit, TransportFrames, TransportLife, TransportBroker, ReferenceTests
  {$IFNDEF BASE}, TransportAttack, TransportGuards, TransportTurns, SideLaneTests{$ENDIF};

type TTest = record Name: String; Run: procedure; Seconds: Integer; About: String end;

const Tests: array[0..{$IFDEF BASE}22{$ELSE}57{$ENDIF}] of TTest = (
  (Name: 'i1'; Run: TestI1Graph; Seconds: 60; About: 'the graph sends a method that the session does not allow'),
  (Name: 'i2'; Run: TestI2; Seconds: 180; About: 'replies that cannot be matched with a request'),
  (Name: 'i3'; Run: TestI3; Seconds: 60; About: 'header lines ending in a lone LF'),
  (Name: 'i4'; Run: TestI4; Seconds: 240; About: 'memory of messages waiting for the UI thread'),
  (Name: 'i5'; Run: TestI5; Seconds: 240; About: 'Stop waits without limit'),
  (Name: 'i6'; Run: TestI6; Seconds: 240; About: 'a server that does not read'),
  (Name: 'i7'; Run: TestI7; Seconds: 120; About: 'the writer ends without notice'),
  (Name: 'i9'; Run: TestI9; Seconds: 120; About: 'text that nobody wants is read slowly'),
  (Name: 'i10'; Run: TestI10; Seconds: 180; About: 'a graph reply with its result before its ID'),
  (Name: 'i11'; Run: TestI11; Seconds: 120; About: 'lost replies block the graph'),
  (Name: 'i12'; Run: TestI12; Seconds: 120; About: 'receivers that raise'),
  (Name: 'i13'; Run: TestI13; Seconds: 120; About: 'saves and files changed on disk'),
  (Name: 'i14'; Run: TestI14; Seconds: 180; About: 'the backlog drains while the timer runs'),
  (Name: 'i15'; Run: TestI15; Seconds: 120; About: 'a request that needs every buffer'),
  (Name: 'i16'; Run: TestI16; Seconds: 60; About: 'the hard limit reports only "server exited"'),
  (Name: 'i17'; Run: TestI17; Seconds: 60; About: 'one document over 16 MiB'),
  (Name: 'i18'; Run: TestI18; Seconds: 60; About: 'a crash while another process holds the pipes'),
  (Name: 'i19'; Run: TestI19; Seconds: 60; About: 'a request is cancelled twice'),
  (Name: 'i20'; Run: TestI20; Seconds: 60; About: 'connections closed while replies arrive, guard only'),
  (Name: 'admission'; Run: TestGraphAdmission; Seconds: 60; About: 'a timed-out graph lease stays suspended'),
  (Name: 'launcher'; Run: TestLauncher; Seconds: 60; About: 'a launcher that ends before the server it started'),
  (Name: 'pyright'; Run: TestPyright; Seconds: 400; About: 'i1 with the real server: a cancelled search breaks Find References'),
  (Name: 'clangd'; Run: TestClangd; Seconds: 400; About: 'i8 with the real server: Find References omits files')
  {$IFNDEF BASE},
  (Name: 'lost'; Run: TestLost; Seconds: 120; About: 'receivers that free, stop, restart, pump or raise while a lost reply ends them'),
  (Name: 'search'; Run: TestSearch; Seconds: 120; About: 'abandoned searches with a lost reply, a crash and a restart'),
  (Name: 'bodies'; Run: TestBodies; Seconds: 120; About: 'two servers, one crashes inside a graph reply'),
  (Name: 'stuck'; Run: TestStuck; Seconds: 60; About: 'a lost reply from a server that then stops reading'),
  (Name: 'start'; Run: TestStart; Seconds: 90; About: 'a message for nobody before the answer to initialize'),
  (Name: 'zero'; Run: TestZero; Seconds: 60; About: 'a server that ends with code 0 while its child has the pipes'),
  (Name: 'reuse'; Run: TestReuse; Seconds: 60; About: 'a client used again after its shutdown gave up once'),
  (Name: 'number'; Run: TestNumber; Seconds: 90; About: 'more than 65536 requests on one connection'),
  (Name: 'busy'; Run: TestBusy; Seconds: 180; About: 'a server that works for long is not ended, one that does nothing is'),
  (Name: 'large'; Run: TestLarge; Seconds: 240; About: 'editor replies over the limit for unknown ones, with their ID last'),
  (Name: 'leave'; Run: TestLeave; Seconds: 120; About: 'the graph and the editor leave a stuck server at once'),
  (Name: 'held'; Run: TestHeld; Seconds: 90; About: 'a search held back by an abandoned one that never settles'),
  (Name: 'flood'; Run: TestFlood; Seconds: 60; About: 'a process that writes without a pause'),
  (Name: 'ended'; Run: TestEnded; Seconds: 120; About: 'an answer that a server which ended, or does nothing, still owes'),
  (Name: 'exact'; Run: TestExact; Seconds: 120; About: 'who is told when a reply cannot be matched'),
  (Name: 'notes'; Run: TestNotes; Seconds: 400; About: 'what is said about an incomplete list of uses, with the real clangd'),
  (Name: 'wild'; Run: TestWild; Seconds: 400; About: 'long random sequences with fixed seeds'),
    (Name: 'turns'; Run: TestTurns; Seconds: 60; About: 'painting and timers while 900 messages wait'),
    (Name: 'order'; Run: TestOrder; Seconds: 240; About: 'callbacks that pump, free, stop, close, ask or raise while others wait'),
    (Name: 'alone'; Run: TestAlone; Seconds: 60; About: 'no delay by the timer while nothing else waits'),
    (Name: 'ending'; Run: TestEnding; Seconds: 90; About: 'what was sent before the end of a connection, and a timer that must stop'),
    (Name: 'rests'; Run: TestRests; Seconds: 60; About: 'a server that works and rests in turn keeps its request'),
    (Name: 'version'; Run: TestVersion; Seconds: 60; About: 'diagnostics with a version out of range'),
    (Name: 'wake'; Run: TestWake; Seconds: 60; About: 'late messages when the message loop sleeps, aborts or is busy'),
    (Name: 'crash'; Run: TestCrash; Seconds: 120; About: 'a crash while the reader waits for room'),
    (Name: 'spoiled'; Run: TestSpoiled; Seconds: 60; About: 'a graph reply of no use while there is no memory'),
    (Name: 'freed'; Run: TestFreed; Seconds: 90; About: 'a message is freed before the exception of its callback is handled'),
    (Name: 'quick'; Run: TestQuick; Seconds: 40; About: 'a flood of messages that take no time'),
    (Name: 'return'; Run: TestReturn; Seconds: 120; About: 'message loops that must end during a flood with slow painting'),
    (Name: 'again'; Run: TestAgain; Seconds: 60; About: 'a client that ends during a rest of the message loop'),
    (Name: 'sidewait'; Run: TestSideWait; Seconds: 240; About: 'the UI thread and a suspended reader'),
    (Name: 'siderace'; Run: TestSideRace; Seconds: 120; About: 'reader and UI thread at the same graph request'),
    (Name: 'sidefull'; Run: TestSideFull; Seconds: 120; About: 'a server that never answers the graph'),
    (Name: 'sidememory'; Run: TestSideMemory; Seconds: 180; About: 'allocations that fail in graph work'),
    (Name: 'siderank'; Run: TestSideRank; Seconds: 60; About: 'the priority of the thread that reads graph replies')
  {$ENDIF});

type
  TLimits = record // JOBOBJECT_EXTENDED_LIMIT_INFORMATION
    ProcessTime, JobTime: Int64;
    Flags: DWORD;
    Least, Most: PtrUInt;
    Active: DWORD;
    Affinity: PtrUInt;
    Priority, Scheduling: DWORD;
    Io: array[0..5] of QWord;
    ProcessMemory, JobMemory, PeakProcess, PeakJob: PtrUInt;
  end;

function CreateJobObjectW(Security: Pointer; Name: PWideChar): THandle; stdcall; external 'kernel32.dll';
function SetInformationJobObject(Job: THandle; Kind: Integer; Info: Pointer; Size: DWORD): BOOL; stdcall; external 'kernel32.dll';
function AssignProcessToJobObject(Job, Process: THandle): BOOL; stdcall; external 'kernel32.dll';

// Runs one test in this process. 0 passed, 1 failed checks, 2 an exception.
procedure RunHere(const Test: TTest);
  function Closed: Boolean; begin Result := PendingLspShutdowns = 0 end;
begin
  Files := ExtractFilePath(ParamStr(0)) + 'transport\' + Test.Name + '\';
  ForceDirectories(Files);
  Application.Initialize;
  try
    Test.Run();
    // Otherwise finalization has to end them, which only i5 is about.
    Await(Closed, 6000);
  except
    on E: Exception do begin
      WriteLn('  FAIL must ', E.ClassName, ': ', E.Message);
      DumpExceptionBackTrace(Output);
      Flush(Output);
      Halt(2);
    end;
  end;
  Flush(Output);
  Halt(Ord(MustFailed + KeepFailed > 0));
end;

type TResult = record MustPassed, MustFailed, KeepPassed, KeepFailed, Skipped: Integer; Problem: String; Ms: QWord end;

function CreateDesktopA(Name, Device: PChar; Mode: Pointer; Flags, Access: DWORD; Security: Pointer): THandle; stdcall; external 'user32.dll';

var Desktop: THandle; // for the windows of the tests, never shown

function RunChild(const Test: TTest): TResult;
var Job, Print: THandle; Limits: TLimits; SI: TStartupInfoA; PI: TProcessInformation; SA: TSecurityAttributes;
    Command, FileName, Line, Place: String; Code: DWORD; Lines: TStringList; Text: TFileStream; Raw: String;
begin
  Result := Default(TResult);
  Result.Ms := GetTickCount64;
  ForceDirectories(ExtractFilePath(ParamStr(0)) + 'transport');
  FileName := ExtractFilePath(ParamStr(0)) + 'transport\' + Test.Name + '.txt';
  SA := Default(TSecurityAttributes);
  SA.nLength := SizeOf(SA);
  SA.bInheritHandle := True;
  Print := CreateFileA(PChar(FileName), GENERIC_WRITE, FILE_SHARE_READ, @SA, CREATE_ALWAYS, 0, 0);
  if Print = INVALID_HANDLE_VALUE then RaiseLastOSError;
  Job := CreateJobObjectW(nil, nil);
  Limits := Default(TLimits);
  Limits.Flags := $2000; // everything in the job ends with its handle
  if not SetInformationJobObject(Job, 9, @Limits, SizeOf(Limits)) then RaiseLastOSError;
  SI := Default(TStartupInfoA);
  SI.cb := SizeOf(SI);
  SI.dwFlags := STARTF_USESTDHANDLES;
  SI.hStdOutput := Print;
  SI.hStdError := Print;
  Place := Format('TransportTests-%d', [GetCurrentProcessId]);
  if Desktop = 0 then Desktop := CreateDesktopA(PChar(Place), nil, nil, 0, GENERIC_ALL, nil);
  if Desktop = 0 then RaiseLastOSError;
  SI.lpDesktop := PChar(Place);
  Command := '"' + ParamStr(0) + '" --transport-test ' + Test.Name;
  UniqueString(Command);
  if not CreateProcessA(nil, PChar(Command), nil, nil, True, CREATE_NO_WINDOW or CREATE_SUSPENDED, nil, nil, SI, PI) then RaiseLastOSError;
  if not AssignProcessToJobObject(Job, PI.hProcess) then Result.Problem := 'no job';
  ResumeThread(PI.hThread);
  if WaitForSingleObject(PI.hProcess, Test.Seconds * 1000) <> WAIT_OBJECT_0 then
    Result.Problem := Format('hung, ended after %d s', [Test.Seconds]);
  GetExitCodeProcess(PI.hProcess, Code);
  CloseHandle(Job);
  WaitForSingleObject(PI.hProcess, 5000);
  CloseHandle(PI.hProcess);
  CloseHandle(PI.hThread);
  CloseHandle(Print);
  Lines := TStringList.Create;
  try
    // A process of the job may hold the file for a moment longer.
    Text := TFileStream.Create(FileName, fmOpenRead or fmShareDenyNone);
    try
      SetLength(Raw, Text.Size);
      if Raw <> '' then Text.ReadBuffer(Raw[1], Length(Raw));
    finally Text.Free end;
    Lines.Text := Raw;
    for Line in Lines do begin
      WriteLn(Line);
      if Pos('  pass must ', Line) = 1 then Inc(Result.MustPassed)
      else if Pos('  FAIL must ', Line) = 1 then Inc(Result.MustFailed)
      else if Pos('  pass keep ', Line) = 1 then Inc(Result.KeepPassed)
      else if Pos('  FAIL keep ', Line) = 1 then Inc(Result.KeepFailed)
      else if Pos('  SKIP ', Line) = 1 then Inc(Result.Skipped);
    end;
  finally Lines.Free end;
  if (Result.Problem = '') and (Code > 1) then Result.Problem := Format('ended with code %x', [Code]);
  if (Result.Problem = '') and (Code = 1) and (Result.MustFailed + Result.KeepFailed = 0) then Result.Problem := 'failed without a message';
  Result.Ms := GetTickCount64 - Result.Ms;
end;

var I, Bad: Integer; R: TResult; Table, Row: String; Wanted: Boolean; J: Integer; Total: TResult; Ran: Integer;
begin
  // No dialog of Windows, here or in any process started from here.
  SetErrorMode(SEM_FAILCRITICALERRORS or SEM_NOGPFAULTERRORBOX or SEM_NOOPENFILEERRORBOX);
  if ParamStr(1) = '--transport-peer' then begin RunTransportPeer; Halt(0) end;
  if ParamStr(1) = '--transport-grandchild' then begin RunGrandchild(ParamStr(2) = '1', StrToInt(ParamStr(3))); Halt(0) end;
  if ParamStr(1) = '--transport-exit' then begin
    Files := ExtractFilePath(ParamStr(0)) + 'transport\exit\';
    ForceDirectories(Files);
    Application.Initialize;
    RunExitCase(StrToInt(ParamStr(2)));
    Halt(0);
  end;
  if ParamStr(1) = '--transport-test' then
    for I := 0 to High(Tests) do if Tests[I].Name = ParamStr(2) then RunHere(Tests[I]);
  if ParamStr(1) = '--list' then begin
    for I := 0 to High(Tests) do WriteLn(Tests[I].Name:12, '  ', Tests[I].About);
    Halt(0);
  end;
  for J := 1 to ParamCount do begin
    Wanted := False;
    for I := 0 to High(Tests) do Wanted := Wanted or SameText(ParamStr(J), Tests[I].Name);
    if not Wanted then begin WriteLn('no test is called ', ParamStr(J)); Halt(3) end;
  end;
  Table := '';
  Total := Default(TResult);
  Bad := 0;
  Ran := 0;
  for I := 0 to High(Tests) do begin
    Wanted := ParamCount = 0;
    for J := 1 to ParamCount do Wanted := Wanted or SameText(ParamStr(J), Tests[I].Name);
    if not Wanted then Continue;
    WriteLn('== ', Tests[I].Name, '  ', Tests[I].About);
    R := RunChild(Tests[I]);
    Inc(Ran);
    if R.Problem <> '' then WriteLn('  FAIL ', R.Problem);
    if (R.Problem <> '') or (R.MustFailed + R.KeepFailed > 0) then Inc(Bad);
    Row := Format('%-12s must %3d passed %3d failed   keep %3d passed %3d failed  %6d ms', [Tests[I].Name, R.MustPassed, R.MustFailed,
      R.KeepPassed, R.KeepFailed, R.Ms]);
    if R.Skipped > 0 then Row := Row + '  SKIPPED in part';
    if R.Problem <> '' then Row := Row + '  ' + R.Problem;
    Table := Table + Row + LineEnding;
    Inc(Total.MustPassed, R.MustPassed);
    Inc(Total.MustFailed, R.MustFailed);
    Inc(Total.KeepPassed, R.KeepPassed);
    Inc(Total.KeepFailed, R.KeepFailed);
    Flush(Output);
  end;
  WriteLn;
  Write(Table);
  WriteLn(Format('%d tests, %d not passed. Must %d passed, %d failed. Keep %d passed, %d failed.', [Ran, Bad, Total.MustPassed, Total.MustFailed,
    Total.KeepPassed, Total.KeepFailed]));
  if Bad > 0 then Halt(1);
end.
