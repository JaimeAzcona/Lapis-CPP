// SPDX-License-Identifier: GPL-2.0-or-later
// M8.3a review, findings on lifecycle and recovery: I5, I6 and I7. All of them
// use real processes, some with a grandchild that inherits the server's pipes.
unit TransportLife;

{$mode delphi}{$H+}{$modeswitch nestedprocvars}

interface

procedure TestI5;
procedure TestI6;
procedure TestI7;
// The program started again to measure how long the process needs to end.
procedure RunExitCase(Phase: Integer);

implementation

uses Windows, SysUtils, Classes, Generics.Collections, fpjson, LspFrames, LspClient, LspSession, LspLifecycle, SpiderBroker,
  TransportPeer, TransportKit;

const
  // Stop(0) terminates the server at once. Nothing it waits for takes this long.
  StopLimit = 1500;
  // The grandchild lives longer than that, so a wait for it shows.
  HolderLife = 3500;

function RunSelf(const Arguments: String; Ms: DWORD; out Code: DWORD): Boolean;
var SI: TStartupInfoA; PI: TProcessInformation; Command: String;
begin
  SI := Default(TStartupInfoA);
  SI.cb := SizeOf(SI);
  Command := '"' + ParamStr(0) + '" ' + Arguments;
  UniqueString(Command);
  if not CreateProcessA(nil, PChar(Command), nil, nil, False, CREATE_NO_WINDOW, nil, nil, SI, PI) then RaiseLastOSError;
  Result := WaitForSingleObject(PI.hProcess, Ms) = WAIT_OBJECT_0;
  if not Result then TerminateProcess(PI.hProcess, 99);
  WaitForSingleObject(PI.hProcess, 5000);
  GetExitCodeProcess(PI.hProcess, Code);
  CloseHandle(PI.hProcess);
  CloseHandle(PI.hThread);
end;

{ I5 }

type TStopKind = (skIdle, skReply, skFullInbox, skGraph, skChatty);

procedure TestI5;
const
  Title: array[TStopKind] of String = ('an idle connection', 'an editor reply arriving', 'a full inbox',
    'a graph reply arriving', 'a grandchild that goes on writing');
  Rounds: array[TStopKind] of Integer = (6, 30, 6, 12, 6);
  // The review measured only replies in progress. A full inbox and a busy
  // grandchild lead to the same wait: the reader is between two reads.
  Open: array[TStopKind] of Boolean = (False, True, True, True, True);
var Kind: TStopKind; I, Slow, Done, Baseline, Code: Integer; W: TWire; T, Took, Worst: QWord; Lane: TPlainLane; Hold: ILspSideLane;
    Call: TCall; Ok: Boolean; Exited: DWORD; Handle1, Handle2, Exits, Left: Integer; Launch: TLspLaunch; Connection: TLspClient;
  function Closed: Boolean; begin Result := PendingLspShutdowns = 0 end;
begin
  Baseline := Threads;
  Handle1 := 0;
  for Kind := Low(Kind) to High(Kind) do begin
    Slow := 0;
    Done := 0;
    Worst := 0;
    Exits := 0;
    Left := 0;
    for I := 1 to Rounds[Kind] do begin
      W := TWire.Create;
      try
        W.Tell('t/spawn', Format('{"ms":%d,"chatty":%s}', [HolderLife, LowerCase(BoolToStr(Kind = skChatty, True))]));
        if not W.Works then Keep(False, 'the server works before ' + Title[Kind]);
        Call := nil;
        case Kind of
          skReply: begin
            Call := W.Ask('t/mute');
            W.Tell('t/big', Format('{"id":%d,"total":%d}', [Call.Id, 24 * MiB]));
            // From the first bytes to the parsing of the whole.
            Sleep(I * 4 mod 90);
          end;
          skFullInbox: begin
            W.Client.Notify('t/burst', TJSONObject.Create(['count', 400, 'text', '{"method":"n#","params":["' + StringOfChar('x', 65000) + '"]}']));
            Sleep(120 + I);
          end;
          skGraph: begin
            Lane := TPlainLane.Create;
            Hold := Lane;
            W.Client.SideLane := Hold;
            W.Client.SideRequest('g', '{"pressure":{"total":' + IntToStr(8 * MiB) + '}}');
            T := GetTickCount64 + 3000;
            while (Lane.Taken = 0) and (GetTickCount64 < T) do Sleep(1);
            Sleep(I * 5);
          end;
          skChatty: Sleep(30 + I);
        end;
        T := GetTickCount64;
        W.Client.Stop(0);
        Took := GetTickCount64 - T;
        if Took > Worst then Worst := Took;
        if Took > StopLimit then Inc(Slow);
        Inc(Done);
        Exits := Exits + W.Exits;
        // Stop drops callbacks, and must release their receivers.
        if (Call <> nil) and ((Call.Seen <> 0) or (Call.Freed <> 1)) then Inc(Left);
      finally
        Hold := nil;
        W.Free;
      end;
      if I = 2 then if Kind = skIdle then Handle1 := Handles;
      if Slow >= 4 then Break; // it is clear, and each one costs seconds
    end;
    Say(Format('%s: %d of %d stops took more than %d ms, longest %d ms', [Title[Kind], Slow, Done, StopLimit, Worst]));
    Ok := (Slow = 0) and (Done = Rounds[Kind]);
    if Open[Kind] then Must(Ok, 'Stop is bounded with a grandchild on the pipes and ' + Title[Kind])
    else Keep(Ok, 'Stop is bounded with a grandchild on the pipes and ' + Title[Kind]);
    Keep((Exits = 0) and (Left = 0), 'Stop reports no exit and releases every receiver, ' + Title[Kind]);
  end;
  Handle2 := Handles;
  Keep(Handle2 <= Handle1 + 3, Format('handles return, %d then %d', [Handle1, Handle2]));
  Keep(Threads <= Baseline + 1, Format('threads return, %d then %d', [Baseline, Threads]));
  Keep(Children = 0, 'no server is left');

  // Retiring while the program runs, the server ignoring all politeness.
  Launch := TLspLaunch.Create(ParamStr(0), '--transport-peer');
  while not Launch.Finished do Pump;
  Connection := Launch.Attach; // starts the threads, so only once
  Connection.Notify('t/spawn', Obj('{"ms":' + IntToStr(3 * HolderLife) + '}'));
  Connection.Notify('t/deaf', Obj('{"ms":60000}'));
  PumpFor(200);
  Launch.Retire;
  Keep(Await(Closed, 5000), 'a retired connection ends within its 2 s and a little');

  // The same at the end of the program, where only finalization runs.
  Slow := 0;
  Worst := 0;
  Code := 0;
  for I := 1 to 8 do begin
    T := GetTickCount64;
    if not RunSelf('--transport-exit ' + IntToStr(I), 6000, Exited) then Inc(Slow)
    else if Exited <> 0 then Inc(Code);
    Took := GetTickCount64 - T;
    if Took > Worst then Worst := Took;
    if Slow >= 3 then Break;
  end;
  Say(Format('ending the program with a connection to close: %d hung, longest %d ms', [Slow, Worst]));
  Must((Slow = 0) and (Code = 0), 'the process ends when the program does');
end;

procedure RunExitCase(Phase: Integer);
var H: THost; S: TPeerSession;
begin
  H := THost.Create;
  S := H.Open('a.cpp');
  S.Tell('t/spawn', '{"ms":20000,"chatty":' + LowerCase(BoolToStr(Phase > 6, True)) + '}');
  PumpFor(300);
  S.Tell('t/big', '{"id":1,"total":' + IntToStr(24 * MiB) + '}');
  Sleep(Phase * 5);
  H.Free;
  // The IDE's window is gone now, and units are finalized.
end;

{ I6 }

// Servers that wrote it, and how often it was written.
function LogsWith(const Part: String): Integer;
var S: String;
begin
  Result := 0;
  for S in ServerLogs do if Pos(Part, S) > 0 then Inc(Result);
end;

function InLogs(const Part: String): Integer;
var S: String;
begin
  Result := 0;
  for S in ServerLogs do Inc(Result, CountIn(Part, S));
end;

procedure TestI6;
var H: THost; S: TPeerSession; Pid, First: DWORD; Lease: Int64; Id, I, Changes, Count: Integer; Said, Ready: String; T: QWord;
  Seen: Boolean; Fast: Boolean;
  function IsStalled: Boolean; begin Result := S.Stalled end;
  function Replaced: Boolean; begin Result := (S.State = csReady) and (S.Lease <> Lease) end;
  function Answered: Boolean; begin Result := H.Ended.ContainsKey(Id) end;
  function Stopped: Boolean; begin Result := (S.State = csStopped) and (Pos('restarting', S.StatusText(Files + 'a.cpp')) = 0) end;
  function Written: Boolean; begin Result := S.Quiet end;
begin
  KeepLogs;
  LspStallNotice := 500;
  LspStallLimit := 1500;

  // A server that stops reading while the user types and saves.
  H := THost.Create;
  try
    S := H.Open('a.cpp', 'int a;');
    H.Open('b.cpp', 'int b;');
    Keep(H.Settle, 'both documents are sent');
    Pid := S.Pid;
    Lease := S.Lease;
    Ready := S.StatusText(Files + 'a.cpp');
    Changes := H.Changes;
    S.Tell('t/deaf', '{"ms":60000}');
    H.Edit('a.cpp', StringOfChar('a', 300000));
    Id := 0;
    Seen := S.FindDefinition(Files + 'a.cpp', 1, 1, False, H.Located, @Id);
    Keep(Seen and (Id <> 0), 'a request is accepted before anyone can know');
    Must(Await(IsStalled, 1400), 'the stall is reported before the server is ended');
    Must(S.NotReadyReason(Files + 'a.cpp') <> '', 'with a reason for refused commands: "' + S.NotReadyReason(Files + 'a.cpp') + '"');
    Said := S.StatusText(Files + 'a.cpp');
    Must((Said <> Ready) and (Pos('checking', Said) = 0), 'and in the status text: "' + Said + '"');
    Must(H.Changes > Changes, 'and the editor is told to show it');
    H.Edit('a.cpp', StringOfChar('a', 1000) + 'the current text');
    H.Edit('b.cpp', 'also the current text');
    Must(Await(Replaced, 8000), 'a new server is started');
    Must(not ProcessRuns(Pid), 'the stuck process is ended');
    Must(H.Settle, 'both documents reach the new server');
    PumpFor(300);
    Must(InLogs('didOpen a.cpp v1 len=1016 end=aaaathe current text'#10) = 1, 'with the text typed meanwhile, once');
    Must(InLogs('didOpen b.cpp v1 len=21 end=lso the current text'#10) = 1,
      'for every document');
    Must(Answered and (H.Ended[Id] <> loSuccess) and (H.Twice = 0) and (H.Answers = 0), 'the request before the stall ends once, without a result');
    Id := 0;
    Must((S.Pid <> Pid) and S.FindDefinition(Files + 'a.cpp', 1, 1, False, H.Located, @Id) and Await(Answered, 5000) and (H.Answers = 1),
      'and the editor works again');
    Must(not S.Stalled and (S.NotReadyReason(Files + 'a.cpp') = ''), 'nothing is reported any more');
  finally H.Free end;

  // Slow is not stuck: every pause is shorter than the limits, the whole is not.
  for Fast := True downto False do begin
    H := THost.Create;
    try
      S := H.Open('a.cpp', 'int a;');
      H.Settle;
      Lease := S.Lease;
      S.Tell('t/slow', '{"piece":32768,"ms":60}');
      if Fast then begin
        Said := 'many small messages';
        for I := 1 to 60 do S.Tell('t/pad', '{"x":"' + StringOfChar('s', 40000) + '"}');
      end else begin
        Said := 'one message of 2.4 MB';
        H.Edit('a.cpp', StringOfChar('l', 2400000));
        PumpFor(450);
      end;
      T := GetTickCount64;
      Seen := False;
      while not S.Quiet and (GetTickCount64 - T < 30000) do begin Pump; Seen := Seen or S.Stalled end;
      T := GetTickCount64 - T;
      Say(Format('%s took %d ms to send', [Said, T]));
      Keep((T > 2 * LspStallLimit) and (S.Lease = Lease) and (S.State = csReady), 'a slow server that takes ' + Said + ' is not ended');
      Keep(not Seen, 'nor called stuck');
    finally H.Free end;
  end;

  // Nothing waits, so silence is no stall.
  H := THost.Create;
  try
    S := H.Open('a.cpp');
    H.Settle;
    Lease := S.Lease;
    PumpFor(2 * LspStallLimit + 500);
    Keep((S.Lease = Lease) and (S.State = csReady) and not S.Stalled, 'an idle server is left alone');
    // It computes for longer than the limit but has taken all its input.
    S.Tell('t/deaf', '{"ms":' + IntToStr(2 * LspStallLimit) + '}');
    Await(Written, 1000);
    PumpFor(2 * LspStallLimit + 300);
    Keep((S.Lease = Lease) and (S.State = csReady) and H.Settle, 'so is one that computes for long while nothing waits for it');
  finally H.Free end;

  // A server that gets stuck again each time. The second run lets the session's
  // clock pass 60 s until each stall, as with the real limits: 120 s stuck is
  // more than the 60 s of readiness that restore the restart budget.
  Windows.SetEnvironmentVariable('TRANSPORT_DEAF', '1');
  LspStallNotice := 200;
  LspStallLimit := 600;
  for Fast := False to True do begin
    if Fast then begin RecoverySpeed := 200; Said := ', with the real proportions of the limits' end
    else begin RecoverySpeed := 1; Said := '' end;
    ClearLogs;
    H := THost.Create;
    try
      S := H.Open('a.cpp', StringOfChar('d', 300000));
      Await(Stopped, 15000);
      Count := LogsWith('initialize');
      First := S.Pid;
      Say(Format('a server that is always stuck was started %d times, state %d, "%s"', [Count, Ord(S.State), S.StatusText(Files + 'a.cpp')]));
      Must(Stopped and (First = 0), 'recovery gives up in the end' + Said);
      Must(Stopped and (Count >= 2) and (Count <= 5), 'after a few attempts' + Said);
      PumpFor(3000);
      Must(Stopped and (LogsWith('initialize') = Count), 'and stays so' + Said);
      Must(Stopped and (S.StatusText(Files + 'a.cpp') <> ''), 'the status says so' + Said);
    finally H.Free end;
  end;
  RecoverySpeed := 1;
  Windows.SetEnvironmentVariable('TRANSPORT_DEAF', nil);
end;

{ I7 }

procedure TestI7;
var W: TWire; I, Wrong, Id: Integer; Call: TCall; Pid: DWORD; H: THost; S: TPeerSession; Lease: Int64; Said: String; Ended: Boolean;
  function Gone: Boolean; begin Result := W.Exits > 0 end;
  function Recovered: Boolean;
  begin
    if S.State = csStopped then Said := S.StatusText(Files + 'a.cpp');
    Result := (S.State = csReady) and (S.Lease <> Lease);
  end;
  function Answered: Boolean; begin Result := H.Ended.ContainsKey(Id) end;
begin
  KeepLogs;
  W := TWire.Create;
  try
    Keep(W.Works, 'the connection works');
    Pid := W.Client.ProcessId;
    // Another process holds the output, so its end alone tells the client nothing.
    W.Tell('t/closeinput', '{"ms":60000}');
    Sleep(300);
    Call := W.Ask('t/sync');
    Must(Await(Gone, 5000), 'a server that closes its input and lives on ends the connection');
    PumpFor(1000);
    Must((W.Exits = 1) and not W.Client.Running, 'with exactly one exit event');
    Must((Call.Freed = 1) and (Call.Seen <= 1), 'the request waiting for it is released once');
    Must(W.Reason <> '', 'the event has a reason: "' + W.Reason + '"');
    Must(not ProcessRuns(Pid), 'its process is ended');
  finally W.Free end;

  W := TWire.Create;
  try
    // The grandchild keeps the output pipe open after the process has gone, so
    // ending the process alone is not enough for the reader to notice.
    W.Tell('t/spawn', '{"ms":60000,"output":true}');
    Keep(W.Works, 'the connection works with a grandchild on the output');
    W.Tell('t/closeinput', '{"ms":60000}');
    Sleep(300);
    Call := W.Ask('t/sync');
    Must(Await(Gone, 5000), 'it ends too while another process holds the output');
    PumpFor(500);
    Must((W.Exits = 1) and (W.Reason <> ''), 'with exactly one exit event and a reason: "' + W.Reason + '"');
    Must((Call.Freed = 1) and (Call.Seen <= 1), 'and the waiting request is released once');
  finally W.Free end;

  // The end of the output and the failed write come at nearly the same time.
  Wrong := 0;
  for I := 1 to 20 do begin
    W := TWire.Create;
    try
      W.Works;
      W.Tell('t/closeinput', '{"ms":' + IntToStr(I) + '}');
      Sleep(10);
      W.Ask('t/sync');
      W.Ask('t/sync');
      Await(Gone, 3000);
      PumpFor(60);
      if W.Exits <> 1 then Inc(Wrong);
    finally W.Free end;
  end;
  Keep(Wrong = 0, Format('one exit event when both ends fail together, wrong in %d of 20', [Wrong]));

  // What the old connection had to say must not end the next one.
  W := TWire.Create;
  try
    W.Works;
    W.Tell('t/closeinput', '{"ms":60000}');
    Sleep(200);
    W.Ask('t/sync');
    Sleep(300);
    W.Client.Stop(0);
    W.Start;
    PumpFor(500);
    Keep((W.Exits = 0) and W.Client.Running and W.Works, 'a client started again is not ended by its former writer');
  finally W.Free end;

  // An ordinary end is no failure.
  W := TWire.Create;
  try
    W.Works;
    W.Client.Stop(2000);
    PumpFor(200);
    Keep((W.Exits = 0) and not W.Client.Running, 'a polite stop reports nothing');
  finally W.Free end;

  H := THost.Create;
  try
    S := H.Open('a.cpp', 'int a;');
    H.Settle;
    Lease := S.Lease;
    Said := '';
    S.Tell('t/closeinput', '{"ms":60000}');
    Sleep(300);
    H.Edit('a.cpp', 'typed before it was known');
    Id := 0;
    S.FindDefinition(Files + 'a.cpp', 1, 1, False, H.Located, @Id);
    Ended := Await(Recovered, 8000);
    Must(Ended, 'the session starts a new server');
    Must((Said <> '') and (Pos('server exited', Said) = 0), 'and says why: "' + Said + '"');
    Must(Answered and (H.Ended[Id] <> loSuccess) and (H.Twice = 0) and (H.Answers = 0), 'the request ends once, without a result');
    H.Settle(3000);
    PumpFor(200);
    Must(InLogs('didOpen a.cpp v1 len=25 end= before it was known'#10) = 1,
      'the new server has the current text');
  finally H.Free end;
end;

end.
