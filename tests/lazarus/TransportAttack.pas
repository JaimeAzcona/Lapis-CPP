// SPDX-License-Identifier: GPL-2.0-or-later
// Tests that combine faults, written against the merged fixes of the M8.3a review.
// They use what those fixes added, so they do not compile on 9dd8b2f. "keep" held
// on the merge 4e5c3d3, "must" failed there.
unit TransportAttack;

{$mode delphi}{$H+}{$modeswitch nestedprocvars}

interface

procedure TestLost;
procedure TestSearch;
procedure TestBodies;
procedure TestStuck;
procedure TestStart;
procedure TestZero;
procedure TestReuse;
procedure TestNumber;
procedure TestWild;

implementation

uses Windows, SysUtils, Classes, Generics.Collections, Forms, fpjson, LspFrames, LspClient, LspDocuments, LspSession, LspManager,
  SpiderBroker, TransportPeer, TransportKit;

const Nobody = '{"jsonrpc":"2.0","result":[1,,]}'; // a reply that names no request

type
  // An exception out of a message must not open a dialog.
  TCatcher = class
    Caught: Integer;
    constructor Create;
    procedure Raised(Sender: TObject; E: Exception);
    procedure Pump(Ms: Integer = 1);
    function Await(Condition: TCondition; Ms: Integer): Boolean;
  end;

constructor TCatcher.Create;
begin
  Application.OnException := Raised;
end;

procedure TCatcher.Raised(Sender: TObject; E: Exception);
begin
  Inc(Caught);
end;

procedure TCatcher.Pump(Ms: Integer);
begin
  try TransportKit.Pump(Ms) except on Exception do Inc(Caught) end;
end;

function TCatcher.Await(Condition: TCondition; Ms: Integer): Boolean;
var T: QWord;
begin
  T := GetTickCount64 + QWord(Ms);
  repeat
    if Condition() then Exit(True);
    Pump;
  until GetTickCount64 >= T;
  Result := Condition();
end;

function Dead(Pid: DWORD): Boolean;
var P: THandle;
begin
  P := OpenProcess(PROCESS_TERMINATE or SYNCHRONIZE, False, Pid);
  if P = 0 then Exit(True);
  TerminateProcess(P, 3);
  Result := WaitForSingleObject(P, 5000) = WAIT_OBJECT_0;
  CloseHandle(P);
end;

// The parameters of t/raw for one framed body.
function Raw(const Body: String): String;
begin
  Result := '{"text":"' + StringToJSONString(Framed(Body)) + '"}';
end;

function InLogs(const Part: String): Integer;
var S: String;
begin
  Result := 0;
  for S in ServerLogs do Inc(Result, CountIn(Part, S));
end;

{ A lost reply ends several requests. What do their receivers do meanwhile? }

type
  TAct = (acFree, acStop, acRestart, acPump, acRaise, acCancel);

  TLossLane = class(TPlainLane, ILspSideLoss)
    Wire: TWire;
    Raises, Frees: Boolean;
    Losses: Integer;
    procedure Lost(Id: Integer);
  end;

  TActor = class
    Wire: TWire;
    Act: TAct;
    Done: Boolean;
    Extra: TCall;
    procedure Run(Call: TCall);
  end;

procedure TLossLane.Lost(Id: Integer);
begin
  Inc(Losses);
  if Frees then FreeAndNil(Wire.Client);
  if Raises then raise Exception.Create('a lane raised');
end;

procedure TActor.Run(Call: TCall);
var C: TCall;
begin
  if Act = acRaise then raise Exception.Create('a receiver raised');
  if Done then Exit;
  Done := True;
  case Act of
    acFree: FreeAndNil(Wire.Client);
    acStop: Wire.Client.Stop(0);
    acRestart: begin
      Wire.Client.Stop(0);
      Wire.Start;
      Extra := Wire.Ask('t/sync');
    end;
    acPump: begin
      Extra := Wire.Ask('t/mute');
      Wire.Write(Framed(Nobody));
      PumpFor(400);
    end;
    acCancel: for C in Wire.Calls do if C.Seen = 0 then Wire.Client.Cancel(C.Id);
  end;
end;

procedure TestLost;
const
  Title: array[TAct] of String = ('frees the client', 'stops it', 'restarts it', 'pumps while the next reply is lost',
    'raises, like all others', 'cancels all others');
  Count = 5;
var W: TWire; Act: TAct; Actor: TActor; Catch: TCatcher; Lane: TLossLane; Hold: ILspSideLane; I, Seen, Freed, Twice: Integer; C: TCall;
    Baseline: Integer; Raises: Boolean;

  procedure Tally;
  begin
    Seen := 0;
    Freed := 0;
    Twice := 0;
    for C in W.Calls do begin
      Inc(Seen, C.Seen);
      Inc(Freed, C.Freed);
      if (C.Seen > 1) or (C.Freed > 1) then Inc(Twice);
    end;
  end;
  function Ended: Boolean; begin Tally; Result := Freed = W.Calls.Count end;
  function Written: Boolean; begin Result := W.Client.OutboxIdle end;

begin
  Catch := TCatcher.Create;
  Baseline := Threads;
  try
    for Act := Low(Act) to High(Act) do begin
      W := TWire.Create;
      Actor := TActor.Create;
      Lane := TLossLane.Create;
      Hold := Lane;
      try
        Actor.Wire := W;
        Actor.Act := Act;
        Catch.Caught := 0;
        W.Client.SideLane := Hold;
        W.Client.SideRequest('g', '{"pressure":{"mute":true}}');
        W.Client.SideRequest('g', '{"pressure":{"mute":true}}');
        for I := 1 to Count do W.Ask('t/mute').OnDone := Actor.Run;
        Must(Await(Written, 5000), 'the requests precede the malformed reply on the wire');
        W.Write(Framed(Nobody));
        Catch.Await(Ended, 5000);
        for I := 1 to 20 do Catch.Pump(5);
        Tally;
        Keep((Freed = W.Calls.Count) and (Twice = 0), 'a receiver ' + Title[Act] + ': every receiver is released once');
        case Act of
          acFree, acStop, acCancel: Keep(Seen = 1, 'and the others are not called');
          acRestart: Keep((Seen = 2) and Actor.Extra.Answered('synced'), 'and the others are not called, the new request is answered');
          acPump: Keep((Seen = Count + 1) and Actor.Extra.Failed, 'and all end with an error');
          acRaise: Keep((Seen = Count) and (Catch.Caught = 1), 'and all are called, with one exception for the caller');
        end;
        Keep((Lane.Losses = 2) and (Lane.Downs = Ord(Act in [acFree, acStop, acRestart])), 'the graph lost its requests once');
        if Act in [acPump, acRaise, acCancel] then
          Keep((W.Client.PendingCount = 0) and (W.Client.SideOwed = 0) and W.Works, 'and the connection goes on');
      finally
        W.Free;
        Actor.Free;
        Hold := nil;
      end;
    end;

    // The same from the lane, which is told first.
    for Raises := False to True do begin
      W := TWire.Create;
      Lane := TLossLane.Create;
      Hold := Lane;
      try
        Lane.Wire := W;
        Lane.Raises := Raises;
        Lane.Frees := not Raises;
        Catch.Caught := 0;
        W.Client.SideLane := Hold;
        for I := 1 to 3 do W.Client.SideRequest('g', '{"pressure":{"mute":true}}');
        for I := 1 to 2 do W.Ask('t/mute');
        Must(Await(Written, 5000), 'the requests precede the malformed reply on the wire');
        W.Write(Framed(Nobody));
        Catch.Await(Ended, 5000);
        for I := 1 to 20 do Catch.Pump(5);
        Tally;
        if Raises then Keep((Lane.Losses = 3) and (Catch.Caught = 1) and (Seen = 2) and (Freed = 2) and (W.Client.SideOwed = 0) and W.Works,
          'a lane that raises each time: every request ends, one exception, the connection goes on')
        else Keep((Lane.Losses = 3) and (Lane.Downs = 1) and (Seen = 0) and (Freed = 2), 'a lane that frees the client: every receiver is released once');
      finally
        W.Free;
        Hold := nil;
      end;
    end;

    W := TWire.Create;
    try
      C := W.Ask('t/mute');
      W.Write(Framed('{"jsonrpc":"2.0","id":900000,"result":"x"}'));
      Catch.Await(Ended, 5000);
      Must(C.Failed, 'a reply with an ID that was never given out ends the requests that may have lost theirs');
      C := W.Ask('t/mute');
      W.Write(Framed('{"jsonrpc":"2.0","id":0,"result":[1,,]}'));
      Catch.Await(Ended, 5000);
      Must(C.Failed, 'and so does a malformed one with the ID 0');
    finally W.Free end;
    Keep(Threads <= Baseline, 'no thread is left');
    Keep(Children = 0, 'no server is left');
  finally Catch.Free end;
end;

{ Searches that cannot be cancelled }

type
  TCareful = class(TPeerSession)
    function CancelSafe(const Method: String): Boolean; override;
  end;

  TFound = class
    Count, Errors: Integer;
    procedure Result(const Locations: TLspLocations; const Error: String);
  end;

function TCareful.CancelSafe(const Method: String): Boolean;
begin
  Result := Method <> 'textDocument/references';
end;

procedure TFound.Result(const Locations: TLspLocations; const Error: String);
begin
  if Error = '' then Inc(Count) else Inc(Errors);
end;

procedure TestSearch;
const Mute = 98; Quick = 2; // lines
var H: THost; S: TPeerSession; F: TFound; Gone, Next, Third, Calls: Integer; Lease: Int64;

  function Search(Line: Integer): Integer;
  begin
    Result := 0;
    if not S.References(Files + 'a.cpp', Line, 1, F.Result, @Result) then Result := 0;
  end;
  function Ends(Id: Integer; out How: TLspOutcome): Boolean;
    function Done: Boolean; begin Result := H.Ended.ContainsKey(Id) end;
  begin
    Result := (Id <> 0) and Await(Done, 5000) and H.Ended.TryGetValue(Id, How);
  end;
  function Is1(Id: Integer; Want: TLspOutcome): Boolean;
  var How: TLspOutcome;
  begin
    Result := Ends(Id, How) and (How = Want);
  end;
  // One abandoned search with the server, two that wait for it.
  procedure Setup(const What: String);
  begin
    H.Settle;
    H.Ended.Clear;
    H.Twice := 0;
    F.Count := 0;
    F.Errors := 0;
    ClearLogs;
    Gone := Search(Mute);
    PumpFor(50);
    S.Cancel(Gone);
    Next := Search(Quick);
    Third := Search(Quick);
    Keep(Is1(Gone, loCancelled) and S.Waiting(Next) and S.Waiting(Third) and (InLogs('textDocument/references') = 1),
      What + ': two searches wait for an abandoned one');
  end;
  function Recovered: Boolean; begin Result := (S.State = csReady) and (S.Lease <> Lease) end;

begin
  KeepLogs;
  RecoverySpeed := 1000;
  H := THost.Create;
  F := TFound.Create;
  try
    S := H.Open('a.cpp', 'int a;', TCareful);

    Setup('a lost reply');
    S.Tell('t/raw', Raw(Nobody));
    Keep(Is1(Next, loSuccess) and Is1(Third, loSuccess) and (F.Count = 2) and (F.Errors = 0) and (H.Twice = 0),
      'both are sent after it and answered, although they were asked before the reply was lost');
    Keep(H.Run('{"total":300}') and (H.Last = goAnswered), 'and the graph is free again');

    LspGiveUpLimit := 700;
    Setup('no answer at all');
    Keep(Is1(Next, loSuccess) and Is1(Third, loSuccess) and (F.Count = 2) and (H.Twice = 0), 'both are sent after a while');
    Keep((InLogs('cancel #') = 0) and (S.Pending = 0), 'without a cancel');

    Setup('a waiting search is cancelled');
    S.Cancel(Next);
    Keep(Is1(Next, loCancelled) and Is1(Third, loSuccess) and (F.Count = 1) and (InLogs('textDocument/references') = 2),
      'it is never sent and the one behind it is answered');

    Setup('a crash');
    Lease := S.Lease;
    Keep(Dead(S.Pid) and Await(Recovered, 8000), 'the server is replaced');
    Keep(Is1(Next, loDisconnected) and Is1(Third, loDisconnected) and (H.Twice = 0) and (F.Count + F.Errors = 0), 'and both end once');
    H.Settle;
    H.Ended.Clear;
    Gone := Search(Mute); // the timer of the old connection must not touch it
    PumpFor(LspGiveUpLimit + 300);
    Keep(not H.Ended.ContainsKey(Gone) and (S.Pending = 1), 'a search of the new connection that nobody abandoned goes on');
    S.Cancel(Gone);
    Next := Search(Quick);
    Keep(Is1(Next, loSuccess), 'and searches work');

    Setup('the last document closes');
    Calls := F.Count + F.Errors;
    H.Manager.Close(Files + 'a.cpp');
    Keep(H.Ended.ContainsKey(Next) and H.Ended.ContainsKey(Third) and (H.Twice = 0) and (F.Count + F.Errors = Calls), 'both end once');
    PumpFor(LspGiveUpLimit + 300);
    Keep(H.Ended.Count = 3, 'and nothing comes later');
  finally
    H.Free;
    F.Free;
  end;
end;

{ Two servers. One crashes in the middle of a graph reply. }

type TOther = class(TPeerSession);

procedure TestBodies;
const Sizes: array[0..2] of Integer = (6 * MiB, 7 * MiB, 60 * MiB); // the last is only read and dropped
var H: THost; A, B: TPeerSession; I: Integer; Lease, Steady: Int64; First, Second: Int64; T, Start: QWord; Used: Int64;
    Missed: array[0..3] of Integer; Longest: array[0..3] of Integer;
  function Recovered: Boolean; begin Result := (A.State = csReady) and (A.Lease <> Lease) end;
  // What did not happen in time, and for what happened, how long it took at most.
  procedure Note(Part: Integer; Good: Boolean);
  var Took: Integer;
  begin
    Took := GetTickCount64 - Start;
    if Good then begin
      if Took > Longest[Part] then Longest[Part] := Took;
      Exit;
    end;
    Inc(Missed[Part]);
    Say(Format('crash %d (%d MiB), part %d not after %d ms: tickets %d and %d, server %d, stored %d', [I, Sizes[I mod 3] div MiB, Part, Took,
      H.Tickets[First], H.Tickets[Second], Ord(A.State), H.Broker.Stored.Stored]));
  end;
begin
  RecoverySpeed := 1000;
  CountHeap;
  H := THost.Create;
  try
    A := H.Open('a.cpp');
    B := H.Open('b.cpp', 'int b;', TOther);
    Steady := B.Lease;
    FillChar(Missed, SizeOf(Missed), 0);
    FillChar(Longest, SizeOf(Longest), 0);
    Used := 0;
    for I := 0 to 17 do begin
      H.Settle;
      Lease := A.Lease;
      H.Broker.BeginBatch(2);
      First := H.Submit(Format('{"total":%d,"crash":%d}', [Sizes[I mod 3], (Sizes[I mod 3] - 200) div 6 * (I div 3)]));
      Second := H.Submit('{"total":' + IntToStr(5 * MiB) + '}', 'b.cpp');
      Start := GetTickCount64;
      T := Start + 8000;
      while ((H.Tickets[First] = 0) or (H.Tickets[Second] = 0)) and (GetTickCount64 < T) do H.Tick;
      Note(0, H.Tickets[First] = 1);
      Note(1, H.Tickets[Second] = 1);
      Start := GetTickCount64;
      Note(2, Await(Recovered, 8000));
      Start := GetTickCount64;
      T := Start + 3000;
      while (H.Broker.Stored.Stored <> 0) and (GetTickCount64 < T) do Pump;
      Note(3, H.Broker.Stored.Stored = 0);
      if I = 5 then Used := HeapUsed;
    end;
    Keep(Missed[0] = 0, Format('18 crashes inside a reply: its ticket ends once, %d not, longest %d ms', [Missed[0], Longest[0]]));
    Keep(Missed[1] = 0, Format('and that of the other server, %d not, longest %d ms', [Missed[1], Longest[1]]));
    Keep(Missed[2] = 0, Format('the server is replaced, %d not, longest %d ms', [Missed[2], Longest[2]]));
    Keep(Missed[3] = 0, Format('nothing stays reserved, %d not, longest %d ms', [Missed[3], Longest[3]]));
    Keep((B.Lease = Steady) and (B.State = csReady), 'the other server is not touched');
    Keep(H.Broker.Stored.Peak <= GraphReservation, Format('never more than reserved, %.1f MiB', [H.Broker.Stored.Peak / MiB]));
    Keep(H.EveryTicketOnce(36), 'no ticket ends twice');
    Say(Format('heap after the crashes 7 to 18: %d KB more', [(HeapUsed - Used) div 1024]));
    Keep(HeapUsed - Used < MiB, 'no text leaks');
    Keep(H.Run('{"total":300}') and (H.Last = goAnswered), 'the graph works at the end');
  finally H.Free end;
end;

{ A lost reply, then silence }

procedure TestStuck;
type TIds = array[1..3] of Integer;
var H: THost; S: TPeerSession; I, Id, Ends: Integer; Ids: TIds; Later: Integer; Lease: Int64; Ticket: Int64; T: QWord; Ok: Boolean;
  function AllEnded: Boolean;
  var N: Integer;
  begin
    Result := True;
    for N in Ids do Result := Result and H.Ended.ContainsKey(N);
  end;
  function Replaced: Boolean; begin Result := (S.State = csReady) and (S.Lease <> Lease) end;
  function Answered: Boolean; begin Result := H.Ended.ContainsKey(Id) end;
begin
  LspStallNotice := 400;
  LspStallLimit := 1500;
  H := THost.Create;
  try
    S := H.Open('a.cpp');
    H.Settle;
    Lease := S.Lease;
    H.Broker.BeginBatch(4);
    H.Broker.Limits.RequestMs := 60000;
    H.Broker.Limits.BatchMs := 60000;
    Ticket := H.Submit('{"mute":true}');
    T := GetTickCount64 + 3000;
    while (H.Broker.InFlight = 0) and (GetTickCount64 < T) do H.Tick;
    S.Tell('t/raw', Raw(Nobody));
    S.Tell('t/deaf', '{"ms":60000}');
    T := GetTickCount64 + 3000;
    while (H.Tickets[Ticket] = 0) and (GetTickCount64 < T) do H.Tick;
    Keep((H.Tickets[Ticket] = 1) and (H.Last = goInvalid) and (S.SideOwed = 0), 'the graph request ends with the lost reply, ' + OutcomeName[H.Last]);

    // Now nothing is read. These end with the connection, and only once.
    Ids := Default(TIds);
    Later := 0;
    Id := 0;
    for I := 1 to 3 do S.FindDefinition(Files + 'a.cpp', 1, 1, False, H.Located, @Ids[I]);
    H.Edit('a.cpp', StringOfChar('a', 300000));
    Ok := S.FindDefinition(Files + 'a.cpp', 1, 1, False, H.Located, @Later);
    S.Cancel(Ids[2]);
    Keep(Ok and Await(Replaced, 10000), 'the server is replaced');
    Ends := H.Ended.Count;
    Keep(AllEnded and (Ends = 4) and (H.Twice = 0) and (H.Answers = 0), Format('4 requests end once, %d did, %d twice, %d answers', [Ends, H.Twice, H.Answers]));
    H.Settle;
    H.Ended.Clear;
    H.Answers := 0;
    Keep(S.FindDefinition(Files + 'a.cpp', 1, 1, False, H.Located, @Id) and Await(Answered, 5000) and (H.Answers = 1), 'the editor works');
    H.Settle;
    Keep(H.Run('{"total":300}') and (H.Last = goAnswered) and (H.Broker.Stored.Stored = 0), 'and so does the graph');
  finally H.Free end;
end;

{ Something for nobody while the server starts }

procedure TestStart;
const
  First: array[0..4] of String = (
    '{"jsonrpc":"2.0","method":"window/logMessage","params":{"message":[1,,]}}',
    '{"jsonrpc":"2.0","id":null,"error":{"code":-32700,"message":"Parse error"}}',
    '{"jsonrpc":"2.0"}',
    '{"jsonrpc":"2.0","result":[1,,]}',
    'not JSON');
  Title: array[0..4] of String = ('a malformed notification', 'an error with the ID null', 'an empty message', 'a malformed reply without an ID', 'text that is no JSON');
var H: THost; S: TPeerSession; I: Integer;
  function Settled: Boolean; begin Result := S.State in [csReady, csStopped] end;
begin
  for I := 0 to High(First) do begin
    Windows.SetEnvironmentVariable('TRANSPORT_FIRST', PChar(Framed(First[I])));
    H := THost.Create;
    try
      H.Texts.Add('a.cpp', 'int a;');
      S := H.Manager.Bind(Files + 'a.cpp', ExcludeTrailingPathDelimiter(Files), TPeerSession) as TPeerSession;
      Await(Settled, 12000);
      PumpFor(1500);
      if I = 0 then Keep(S.State = csReady, Title[I] + ' before the answer to initialize: the server is used')
      else Must(S.State = csReady, Title[I] + ' before the answer to initialize: the healthy server is used, "' +
        S.StatusText(Files + 'a.cpp') + '"');
    finally H.Free end;
  end;
end;

{ The server ends by itself with code 0, and a process that it started has the pipes }

procedure TestZero;
var H: THost; S: TPeerSession; Id: Integer; Pid: DWORD; Lease: Int64;
  function Gone: Boolean; begin Result := not ProcessRuns(Pid) end;
  function Ended: Boolean; begin Result := H.Ended.ContainsKey(Id) end;
  function Told: Boolean; begin Result := S.Stalled and (S.NotReadyReason(Files + 'a.cpp') <> '') end;
  function Recovered: Boolean; begin Result := (S.State = csReady) and (S.Lease <> Lease) end;
begin
  LspStallNotice := 300;
  LspStallLimit := 1000;
  H := THost.Create;
  try
    S := H.Open('a.cpp');
    H.Settle;
    Lease := S.Lease;
    Pid := S.Pid;
    S.Tell('t/spawn', '{"ms":12000}');
    S.Tell('exit');
    Keep(Await(Gone, 5000), 'the server has ended');
    Id := 0;
    Keep(S.FindDefinition(Files + 'a.cpp', 1, 1, False, H.Located, @Id) and Await(Told, 3 * LspStallNotice + 500),
      'a small request after that is not answered, and the user is told');
    Say(S.StatusText(Files + 'a.cpp') + ', ' + BoolToStr(S.State = csReady, True) + ' ' + BoolToStr(S.Lease = Lease, True));
    Must(Await(Recovered, 4 * LspStallLimit + 8000), 'the server is replaced');
    Must(Ended and (H.Ended[Id] = loDisconnected) and (H.Twice = 0), 'and the request ends once');
    H.Settle;

    // The same with an edit that fills the pipe.
    Lease := S.Lease;
    Pid := S.Pid;
    S.Tell('t/spawn', '{"ms":12000}');
    S.Tell('exit');
    Keep(Await(Gone, 5000), 'the next server has ended, too');
    H.Edit('a.cpp', StringOfChar('a', 300000));
    Keep(Await(Recovered, 12000), 'a large edit fills the pipe, and the server is replaced');
  finally H.Free end;
end;

{ A client used again }

type
  // The reader sticks in Receive until the gate opens.
  TStuckLane = class(TPlainLane, ILspSideLane)
    Gate: THandle;
    Inside: Boolean;
    procedure Receive(Id: Integer; const Text: ILspText);
  end;

procedure TStuckLane.Receive(Id: Integer; const Text: ILspText);
begin
  Inside := True;
  WaitForSingleObject(Gate, 30000);
end;

procedure TestReuse;
const Rounds = 10;
var W: TWire; Lane: TStuckLane; Hold: ILspSideLane; T: QWord; I, Left: Integer; Baseline: Integer;
  function Stuck: Boolean; begin Result := Lane.Inside end;
begin
  Baseline := Threads;
  W := TWire.Create;
  Lane := TStuckLane.Create;
  Hold := Lane;
  try
    Lane.Gate := CreateEvent(nil, True, False, nil);
    W.Client.SideLane := Hold;
    W.Client.SideRequest('g', '{"pressure":{"total":1000}}');
    Keep(Await(Stuck, 5000), 'the reader is stuck outside of any pipe call');
    T := GetTickCount64;
    W.Client.Stop(0);
    T := GetTickCount64 - T;
    Keep((T >= LspStopLimit - 100) and (T < LspStopLimit + 1500) and (W.Client.ProcessId <> 0), Format('Stop gives up after %d ms and frees nothing', [T]));
    T := GetTickCount64;
    W.Client.Stop(0);
    Keep(GetTickCount64 - T < 500, 'a second Stop does not wait again');
    SetEvent(Lane.Gate);
    Sleep(300);
    W.Client.Stop(0);
    Keep(W.Client.ProcessId = 0, 'once the thread has ended, the next Stop cleans up');

    Left := 0;
    for I := 1 to Rounds do begin
      W.Start;
      if not W.Works then Keep(False, 'the client works again');
      W.Client.Stop(0);
      if W.Client.ProcessId <> 0 then Inc(Left);
      Sleep(100);
      W.Client.Stop(0);
    end;
    Must(Left = 0, Format('a client that gave up once stops cleanly later, %d of %d times it gave up at once', [Left, Rounds]));
  finally
    W.Free;
    CloseHandle(Lane.Gate);
    Hold := nil;
  end;
  Keep(Threads <= Baseline, 'no thread is left');
end;

{ Many requests on one connection }

type
  TMany = class(TPeerSession)
    procedure Skip(Count: Integer);
  end;

procedure TMany.Skip(Count: Integer);
begin
  for Count := Count downto 1 do Client.Request('t/pad', nil, nil);
end;

procedure TestNumber;
var H: THost; S: TPeerSession; Id: Integer; Lower: Boolean; Problem: String;
  function Any: Boolean; begin Result := H.Ended.Count > 0 end;
  function Follow: Boolean;
  begin
    H.Settle(30000);
    H.Ended.Clear;
    Id := 0;
    Problem := '';
    try S.FindDefinition(Files + 'a.cpp', 1, 1, False, H.Located, @Id) except on E: Exception do Problem := ', ' + E.Message end;
    Await(Any, 5000);
    Result := H.Ended.ContainsKey(Id);
  end;
begin
  H := THost.Create;
  try
    S := H.Open('a.cpp', 'int a;', TMany);
    (S as TMany).Skip(32000);
    Lower := Follow;
    Keep(Lower, Format('request %d ends under the number that its caller was given', [Id]));
    (S as TMany).Skip(40000);
    Lower := Follow;
    Must(Lower, Format('so does one after more than 65536, the caller got %d%s', [Id, Problem]));
  finally H.Free end;
end;

{ Random sequences }

type
  TOpenSession = class(TLspSession); // for the client

  TWild = class
    H: THost;
    Catch: TCatcher;
    Seed: QWord;
    Names: array[0..1] of String;
    Sessions: array[0..1] of TPeerSession;
    Open: TDictionary<Int64, Boolean>; // requests without an outcome
    Extra, Asked, Submitted, Crashes, Freed, Raised: Integer;
    Quiet: Boolean; // receivers behave at the end
    function Dice(Sides: Integer): Integer;
    function KeyOf(Sender: TObject; Id: Integer): Int64;
    procedure Finished(Sender: TObject; Id: Integer; Outcome: TLspOutcome);
    procedure Graph(Ticket: Int64; Outcome: TGraphOutcome; Reply: TGraphReply);
    procedure Submit;
    procedure Ask(I: Integer);
    procedure Tick;
    procedure Step;
    function Finish: Boolean;
    constructor Create(ASeed: Integer);
    destructor Destroy; override;
  end;

constructor TWild.Create(ASeed: Integer);
var I: Integer;
begin
  Seed := ASeed;
  Catch := TCatcher.Create;
  Open := TDictionary<Int64, Boolean>.Create;
  H := THost.Create;
  Names[0] := 'a.cpp';
  Names[1] := 'b.cpp';
  Sessions[0] := H.Open(Names[0], 'int a;');
  Sessions[1] := H.Open(Names[1], 'int b;', TOther);
  for I := 0 to 1 do Sessions[I].OnFinished := Finished;
end;

destructor TWild.Destroy;
begin
  Quiet := True;
  H.Free;
  Open.Free;
  Catch.Free;
  inherited;
end;

function TWild.Dice(Sides: Integer): Integer;
begin
  Seed := (Seed * 1103515245 + 12345) and $7FFFFFFF;
  Result := (Seed shr 12) mod QWord(Sides);
end;

function TWild.KeyOf(Sender: TObject; Id: Integer): Int64;
begin
  Result := Int64(Ord(Sender = Sessions[1])) shl 32 + Id;
end;

procedure TWild.Finished(Sender: TObject; Id: Integer; Outcome: TLspOutcome);
begin
  if Open.ContainsKey(KeyOf(Sender, Id)) then Open.Remove(KeyOf(Sender, Id)) else Inc(Extra);
end;

procedure TWild.Graph(Ticket: Int64; Outcome: TGraphOutcome; Reply: TGraphReply);
begin
  H.Tickets[Ticket] := H.Tickets[Ticket] + 1;
  if Quiet then Exit;
  case Dice(14) of
    0: Submit;
    1: if H.Broker <> nil then H.Broker.CancelAll;
    2: Ask(Dice(2));
    3: if Dice(3) = 0 then begin Inc(Freed); FreeAndNil(H.Broker) end;
    4: TransportKit.Pump;
    5: begin Inc(Raised); raise Exception.Create('a receiver raised') end;
  end;
end;

procedure TWild.Submit;
const Kinds: array[0..9] of String = ('{"total":300}', '{"total":70000,"last":true}', '{"total":3000000}', '{"total":7000000}',
  '{"total":9000000}', '{"mute":true}', '{"garble":"malformed"}', '{"garble":"deep"}', '{"garble":"truncated"}', '{"total":12000000,"last":true}');
var I: TGraphIntent; Ticket: Int64;
begin
  if H.Broker = nil then Exit;
  I := Default(TGraphIntent);
  I.Method := 'callHierarchy/outgoingCalls';
  I.Path := Files + Names[Dice(2)];
  I.Params := '{"pressure":' + Kinds[Dice(10)] + ',"n":' + IntToStr(Submitted) + '}';
  I.Focus := Dice(4) = 0;
  I.Receiver := Graph;
  Ticket := H.Broker.Submit(I);
  if Ticket = 0 then Exit;
  Inc(Submitted);
  H.Tickets.AddOrSetValue(Ticket, 0);
end;

procedure TWild.Ask(I: Integer);
const Lines: array[0..5] of Integer = (1, 2, 3, 98, 99, 4);
var Id: Integer; Ok: Boolean;
begin
  Id := 0;
  case Dice(5) of
    0: Ok := Sessions[I].Rename(Files + Names[I], 1, 1, 'z', H.Renamed, @Id);
    1: Ok := Sessions[I].WorkspaceSymbols(Files + Names[I], 'q', H.Symbols, @Id);
  else Ok := Sessions[I].FindDefinition(Files + Names[I], Lines[Dice(6)], 1, False, H.Located, @Id);
  end;
  if not Ok then Exit;
  Inc(Asked);
  Open.AddOrSetValue(KeyOf(Sessions[I], Id), True);
end;

procedure TWild.Tick;
begin
  Catch.Pump;
  if H.Broker = nil then begin
    // Its tickets count from the start again.
    H.Broker := TClockBroker.Create(H.Manager, Permit, False);
    H.Tickets.Clear;
  end;
  Inc(H.Broker.Skew, 100);
  try H.Broker.Tick except on E: Exception do if E.Message <> 'a receiver raised' then raise end;
end;

procedure TWild.Step;
const Wrong: array[0..8] of String = (Nobody, '{"jsonrpc":"2.0","result":[1,2', '{"jsonrpc":"2.0","id":null,"error":{}}', '[]',
  '{"jsonrpc":"2.0","method":"x","params":[1,,]}', '{"jsonrpc":"2.0","id":"s","method":"x","params":[1,,]}',
  '{"jsonrpc":"2.0","id":3,"result":[1,,]}', '{"jsonrpc":"2.0","id":1073741826,"result":[1,,]}', '{"jsonrpc":"2.0","id":5,"method":"y"}');
var I: Integer; Key: Int64; S: TPeerSession;
begin
  I := Dice(2);
  S := Sessions[I];
  case Dice(24) of
    0..5: Ask(I);
    6: for Key in Open.Keys.ToArray do
      if (Key shr 32 = I) and (Dice(3) = 0) then begin S.Cancel(Key and $7FFFFFFF); Break end;
    7, 8: H.Edit(Names[I], StringOfChar(Chr(97 + Dice(26)), 10 + Dice(3) * 40000));
    9: S.DocumentSaved(Files + Names[I]);
    10..13: Submit;
    14: if H.Broker <> nil then try H.Broker.BeginBatch(3) except end;
    15, 16: if S.State = csReady then S.Tell('t/raw', Raw(Wrong[Dice(9)]));
    17: if S.State = csReady then S.Tell('t/deaf', '{"ms":' + IntToStr(Dice(120)) + '}');
    18: if S.State = csReady then S.Tell('t/burst', '{"count":40,"text":"{\"method\":\"n#\",\"params\":[]}"}');
    19: if (Dice(5) = 0) and (S.State = csReady) and Dead(S.Pid) then Inc(Crashes);
    20: if H.Broker <> nil then H.Broker.NoteInput;
    21: if (H.Broker <> nil) and (Dice(6) = 0) then try H.Broker.CancelAll except end;
    22: LspFilesChanged;
  else for I := 1 to Dice(30) do Tick;
  end;
  for I := 0 to Dice(3) do Tick;
end;

// Ends what is still open. True if every request and ticket had its outcome.
function TWild.Finish: Boolean;
var T: QWord; I, N: Integer;
  function Ready: Boolean; begin Result := (Sessions[0].State = csReady) and (Sessions[1].State = csReady) end;
  function AllDone: Boolean;
  var K: Integer;
  begin
    Result := (Open.Count = 0) and (H.Broker <> nil);
    for K in H.Tickets.Values do Result := Result and (K > 0);
  end;
begin
  Quiet := True;
  Catch.Await(Ready, 20000);
  T := GetTickCount64 + 20000;
  N := 0;
  repeat
    if (N mod 200 = 0) and Ready then
      for I := 0 to 1 do Sessions[I].Tell('t/raw', Raw(Nobody));
    Inc(N);
    Tick;
  until AllDone or (GetTickCount64 >= T);
  Result := AllDone;
  for N in H.Tickets.Values do Result := Result and (N = 1);
end;

procedure TestWild;
const Seeds = 6; Steps = 700;
var W: TWild; I, N, Baseline: Integer; Ok: Boolean; Used, Left: Int64; Lost: Boolean;
  function Closed: Boolean; begin Result := (Children = 0) and (Threads <= Baseline) end;
  // A cancelled request stays owed until its late reply has arrived.
  function Settled: Boolean;
  var K: Integer;
  begin
    Result := W.H.Broker.Stored.Stored = 0;
    for K := 0 to 1 do
      Result := Result and (W.Sessions[K].State = csReady) and (W.Sessions[K].Pending = 0) and (W.Sessions[K].SideOwed = 0);
  end;
  // What the servers still owe, and whether each of them really gave no answer.
  function OnlyMuted(out Owed: Integer): Boolean;
  var K, Id: Integer; Log: String;
  begin
    Result := True;
    Owed := 0;
    for K := 0 to 1 do begin
      Log := #10 + ServerLog(W.Sessions[K].Pid);
      for Id in TOpenSession(W.Sessions[K]).Client.OwedIds do begin
        Inc(Owed);
        if Pos(#10'mute #' + IntToStr(Id) + #10, Log) = 0 then begin
          Result := False;
          Say(Format('server %d owes #%d, which it did not leave unanswered', [K, Id]));
        end;
      end;
    end;
  end;
  // A request that a server never answers stays owed until the server has done nothing
  // for LspStallLimit. That time is made short here.
  function Expires: Boolean;
  var Limit: Cardinal; Owed: Integer;
  begin
    if not OnlyMuted(Owed) or (Owed = 0) then Exit(False);
    Say(Format('owed: %d that the servers left unanswered', [Owed]));
    Limit := LspStallLimit;
    LspStallLimit := 1500;
    try Result := Await(Settled, 15000) finally LspStallLimit := Limit end;
  end;
  procedure Mute;
  var I: TGraphIntent; T: QWord; Ticket: Int64;
  begin
    // The random run may have suspended a previous broker lease. Start a
    // separate broker for this deliberate abandoned-request recovery probe.
    FreeAndNil(W.H.Broker);
    W.H.Broker := TClockBroker.Create(W.H.Manager, Permit, False);
    W.H.Tickets.Clear;
    I := Default(TGraphIntent);
    I.Method := 'callHierarchy/outgoingCalls';
    I.Path := Files + W.Names[0];
    I.Params := '{"pressure":{"mute":true}}';
    I.Receiver := W.Graph;
    W.H.Broker.BeginBatch(1);
    Ticket := W.H.Broker.Submit(I);
    W.H.Tickets.AddOrSetValue(Ticket, 0);
    T := GetTickCount64 + 10000;
    while (W.Sessions[0].SideOwed = 0) and (GetTickCount64 < T) do W.Tick;
    PumpFor(300); // it is with the server
    W.H.Broker.CancelAll;
    Keep((Ticket <> 0) and (W.H.Tickets[Ticket] = 1) and (W.Sessions[0].SideOwed = 1), Format('a cancelled request without an answer stays owed: ticket %d, outcomes %d, owed %d', [Ticket, W.H.Tickets[Ticket], W.Sessions[0].SideOwed]));
    Must(Expires, 'until the server has done nothing for the time limit');
  end;
begin
  KeepLogs;
  RecoverySpeed := 1000;
  CountHeap;
  Baseline := Threads;
  Used := 0;
  for I := 1 to Seeds do begin
    W := TWild.Create(I * 7919);
    try
      for N := 1 to Steps do W.Step;
      Ok := W.Finish;
      Keep(Ok and (W.Extra = 0), Format('seed %d: %d requests, %d tickets, %d crashes, broker freed %d times: each has one outcome; open %d, extra %d',
        [I, W.Asked, W.Submitted, W.Crashes, W.Freed, W.Open.Count, W.Extra]));
      Lost := not Await(Settled, 3000) and not Expires;
      if not Ok or Lost then
        for N := 0 to 1 do with W.Sessions[N] do
          WriteLn(Format('       server %d: state %d, pending %d, owed %d, stored %d, "%s"',
            [N, Ord(State), Pending, SideOwed, W.H.Broker.Stored.Stored, NotReadyReason(Files + W.Names[N])]));
      Keep(Ok and not Lost and (W.H.Broker.Stored.Peak <= GraphReservation),
        Format('seed %d: both servers are ready, nothing is owed or reserved, peak %.1f MiB', [I, W.H.Broker.Stored.Peak / MiB]));
      if (I = 1) and not Lost then Mute;
    finally W.Free end;
    Keep(Await(Closed, 8000), Format('seed %d: no server and no thread is left', [I]));
    TGraphBroker.ReapRetired;
    Left := HeapUsed;
    if I >= 2 then Keep(Left - Used < 32 * 1024, Format('seed %d: %d KB more heap than after the one before', [I, (Left - Used) div 1024]));
    Used := Left;
  end;
end;

end.
