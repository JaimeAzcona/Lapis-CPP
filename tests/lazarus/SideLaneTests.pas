// SPDX-License-Identifier: GPL-2.0-or-later
// The graph's side of a connection between threads. The UI thread never waits for
// a reader that Windows suspended in the middle of its bookkeeping, every request
// ends once whoever comes first, a server that never answers only stops the graph,
// and a failed allocation costs one graph request and never the connection.
unit SideLaneTests;

{$mode delphi}{$H+}{$modeswitch nestedprocvars}

interface

procedure TestSideWait;
procedure TestSideRace;
procedure TestSideFull;
procedure TestSideMemory;
procedure TestSideRank;

implementation

uses Windows, SysUtils, Classes, LspFrames, LspClient, LspSession, SpiderBroker, TransportPeer, TransportKit;

{ A thread that stands still }

type
  // Opens the gate if the UI thread does not come back.
  TRelief = class(TThread)
    Stop: THandle;
    Late: Boolean;
    procedure Execute; override;
  end;

var
  Armed: LongInt; // step + 1, once
  Arrived, Gate: THandle;

procedure StandStill(Step: TLspSideStep);
begin
  if (GetCurrentThreadId = MainThreadID) or (InterlockedCompareExchange(Armed, 0, Ord(Step) + 1) <> Ord(Step) + 1) then Exit;
  SetEvent(Arrived);
  WaitForSingleObject(Gate, 20000);
end;

procedure TRelief.Execute;
begin
  if WaitForSingleObject(Stop, 1500) = WAIT_OBJECT_0 then Exit;
  Late := True;
  SetEvent(Gate);
end;

procedure Prepare;
begin
  Arrived := CreateEvent(nil, True, False, nil);
  Gate := CreateEvent(nil, True, False, nil);
  LspSideProbe := StandStill;
end;

procedure Arm(Step: TLspSideStep);
begin
  ResetEvent(Arrived);
  ResetEvent(Gate);
  InterlockedExchange(Armed, Ord(Step) + 1);
end;

function Stands: Boolean;
var T: QWord;
begin
  T := GetTickCount64 + 5000;
  // Without Pump the UI thread cannot take in what the reader has left before.
  while (WaitForSingleObject(Arrived, 5) <> WAIT_OBJECT_0) and (GetTickCount64 < T) do;
  Result := WaitForSingleObject(Arrived, 0) = WAIT_OBJECT_0;
end;

type
  TWatchman = record
    Relief: TRelief;
    procedure Start;
    function Waited: Boolean; // the UI thread had to be released
  end;

procedure TWatchman.Start;
begin
  Relief := TRelief.Create(True);
  Relief.Stop := CreateEvent(nil, True, False, nil);
  Relief.Start;
end;

function TWatchman.Waited: Boolean;
begin
  SetEvent(Relief.Stop);
  Relief.WaitFor;
  Result := Relief.Late;
  CloseHandle(Relief.Stop);
  Relief.Free;
  InterlockedExchange(Armed, 0);
  SetEvent(Gate);
end;

{ The UI thread does not wait }

procedure TestSideWait;
type TAct = (aTick, aTimeout, aCancel, aType, aAsk, aBroker, aClose);
const
  ActName: array[TAct] of String = ('tick', 'timeout', 'cancel', 'typing', 'editor request', 'end of the broker', 'end of the session');
  StepName: array[TLspSideStep] of String = ('fetches the lane', 'settles a request', 'looks for the last one');
var H: THost; S: TPeerSession; A: TAct; Step: TLspSideStep; W: TWatchman; Waits: String; Reached, Wrong: Integer; Graph: Boolean; T: QWord;
begin
  Prepare;
  for Graph := False to True do
    for Step := Low(Step) to High(Step) do begin
      // Without a graph request the reader only looks for the last one.
      if not Graph and (Step <> ssLastOwed) then Continue;
      Waits := '';
      Reached := 0;
      Wrong := 0;
      for A := Low(A) to High(A) do begin
        if not Graph and not (A in [aType, aAsk, aClose]) then Continue;
        H := THost.Create;
        try
          S := H.Open('a.cpp');
          H.Settle;
          if Graph then begin
            H.Broker.BeginBatch(1);
            H.Submit('{"total":3000}');
            Arm(Step);
            H.Broker.Tick;
          end else begin
            FreeAndNil(H.Broker);
            PumpFor(100);
            Arm(Step);
            S.FindDefinition(Files + 'a.cpp', 1, 1, False, H.Located);
          end;
          if Stands then Inc(Reached);
          W.Start;
          case A of
            aTick: H.Broker.Tick;
            aTimeout: begin Inc(H.Broker.Skew, 60000); H.Broker.Tick end;
            aCancel: H.Broker.CancelAll;
            aType: H.Edit('a.cpp', 'int typed;');
            aAsk: S.FindDefinition(Files + 'a.cpp', 1, 1, False, H.Located);
            aBroker: FreeAndNil(H.Broker);
            aClose: H.Manager.Close(Files + 'a.cpp');
          end;
          if W.Waited then Waits := Waits + ActName[A] + '; ';
          T := GetTickCount64 + 10000;
          while Graph and (H.Reports = 0) and (GetTickCount64 < T) do
            if H.Broker = nil then Pump else H.Tick;
          if Graph and not H.EveryTicketOnce(1) then Inc(Wrong);
        finally H.Free end;
      end;
      if Graph then Keep(Reached = 7, Format('the reader stood still where it %s, %d of 7', [StepName[Step], Reached]))
      else Keep(Reached = 3, Format('without a broker it stood still where it %s, %d of 3', [StepName[Step], Reached]));
      Must(Waits = '', 'and the UI thread never waited: ' + Waits);
      Keep(Wrong = 0, 'each ticket ended once');
    end;
  LspSideProbe := nil;
end;

{ Reader and UI thread at the same request }

procedure TestSideRace;
var W: TWire; Lane, Next: TPlainLane; Hold, Other: ILspSideLane; I, Id, Told, Wrong: Integer; Guard: TWatchman; Lost: Boolean;
  function Settled: Boolean; begin Result := W.Client.SideOwed = 0 end;
  function Cancels: Integer;
  var S: String;
  begin
    Result := 0;
    for S in ServerLogs do Inc(Result, CountIn('cancel #', S));
  end;
begin
  KeepLogs;
  Prepare;
  W := TWire.Create;
  try
    Lane := TPlainLane.Create;
    Hold := Lane;
    W.Client.SideLane := Hold;
    Wrong := 0;
    for I := 1 to 10 do begin
      Arm(ssSettle);
      Id := W.Client.SideRequest('g', '{"pressure":{"total":500}}');
      if not Stands then Inc(Wrong);
      // The reader has read the slot and not yet freed it; now it is marked.
      Guard.Start;
      W.Client.SideCancel(Id);
      W.Client.SideCancel(Id);
      if Guard.Waited then Inc(Wrong);
      if not Await(Settled, 3000) then Inc(Wrong);
    end;
    Must(Wrong = 0, Format('a request cancelled while its answer is noted is settled, %d wrong of 10', [Wrong]));
    Keep((Lane.Received = 10) and (Lane.Withdrawn = 0) and (Lane.DroppedCount = 0), 'and its answer counts once');
    Keep(W.Works, 'the connection works');
    Told := Cancels;
    Must(Told = 10, Format('the server is told once for each, %d times', [Told]));
    W.Client.SideCancel(Id);
    W.Client.SideCancel(0);
    Keep(W.Works and (Cancels = Told) and (W.Client.SideOwed = 0), 'nothing is told of a request that has ended');

    // The lane is taken away while the reader has only its address.
    Wrong := 0;
    for I := 1 to 20 do begin
      Lane := TPlainLane.Create;
      Hold := Lane;
      Lane := nil;
      W.Client.SideLane := Hold;
      Arm(ssLane);
      W.Client.SideRequest('g', '{"pressure":{"total":500}}');
      if not Stands then Inc(Wrong);
      Guard.Start;
      Next := TPlainLane.Create;
      Other := Next;
      W.Client.SideLane := Other;
      Hold := nil; // the last reference outside the client
      Lost := Guard.Waited;
      if not Await(Settled, 3000) or Lost or (Next.Taken <> 0) then Inc(Wrong);
      if I mod 2 = 0 then W.Client.SideLane := nil;
      Other := nil;
    end;
    Must(Wrong = 0, Format('a lane can be replaced while the reader fetches it, %d wrong of 20', [Wrong]));
    Keep(W.Works and (W.Exits = 0), 'and the connection works');
  finally W.Free; LspSideProbe := nil end;
end;

{ A server that never answers }

procedure TestSideFull;
const Slots = 64;
var W: TWire; Lane: TPlainLane; Hold: ILspSideLane; I, Sent, Id: Integer; H: THost; S: TPeerSession; T: QWord; Ticket, Lease: Int64; Pid: DWORD;
  function Room: Boolean; begin Result := W.Client.SideOwed < Slots end;
  function Gone: Boolean; begin Result := W.Client.OutboxIdle end;
  function Written: Boolean; begin Result := S.Quiet end;
  function Again: Boolean; begin Result := (S.State = csReady) and (S.Lease <> Lease) end;
begin
  KeepLogs;
  W := TWire.Create;
  try
    Lane := TPlainLane.Create;
    Hold := Lane;
    W.Client.SideLane := Hold;
    Sent := 0;
    for I := 1 to Slots - 1 do begin
      Id := W.Client.SideRequest('g', '{"pressure":{"mute":true}}');
      if Id <> 0 then Inc(Sent);
      Await(Gone, 5000); // out of the queue, or cancelling it would give its place back
      if I mod 8 = 0 then PumpFor(20);
      W.Client.SideCancel(Id);
    end;
    PumpFor(100);
    Keep(W.Client.SideRequest('g', '{"pressure":{"total":200,"delay":400}}') <> 0, 'the last place is taken');
    Keep((Sent = Slots - 1) and (Lane.Expected = Slots), 'all were sent');
    I := Lane.Expected;
    if W.Client.SideOwed = Slots then
      Must((W.Client.SideRequest('g', '{"pressure":{"total":200}}') = 0) and (Lane.Expected = I), 'one more is refused at once')
    else Keep(False, Format('all places taken, %d', [W.Client.SideOwed]));
    Keep(W.Works, 'the editor is not concerned');
    Keep(Await(Room, 5000) and (W.Client.SideRequest('g', '{"pressure":{"total":200}}') <> 0), 'an answer makes room');
    W.Client.Stop(0);
    W.Start;
    W.Client.SideLane := Hold;
    Keep((W.Client.SideOwed = 0) and W.Works, 'a restart clears them');
  finally W.Free end;

  // With a broker that would allow more than there is room for.
  H := THost.Create;
  try
    S := H.Open('a.cpp');
    H.Settle;
    H.Broker.Limits.Owed := 1000;
    H.Broker.Limits.StartsPerSecond := 100000;
    H.Broker.Limits.RestMs := 0;
    for I := 1 to Slots do begin
      H.Settle;
      H.Broker.BeginBatch(1);
      H.Submit('{"mute":true}');
      H.Tick;
      Await(Written, 1000);
      PumpFor(5);
      H.Broker.CancelAll;
    end;
    Keep(S.SideOwed = Slots, Format('the server owes %d', [S.SideOwed]));
    H.Settle;
    H.Broker.BeginBatch(1);
    Ticket := H.Submit('{"total":300}');
    T := GetTickCount64 + 5000;
    while (H.Tickets[Ticket] = 0) and (GetTickCount64 < T) do H.Tick;
    Must((H.Tickets[Ticket] = 1) and (H.Last = goOverloaded), 'the next ticket is refused and reported: ' + OutcomeName[H.Last]);
    Keep((S.State = csReady) and (S.Text('a.cpp') = 'int a;'), 'the editor goes on');
    Lease := S.Lease;
    Pid := S.Pid;
    S.Tell('exit');
    Keep(Await(Again, 10000) and (S.Pid <> Pid) and (S.SideOwed = 0), 'a new server owes nothing');
    Keep(H.Run('{"total":300}') and (H.Last = goAnswered), 'and the graph works again');
  finally H.Free end;
end;

{ Memory runs out }

var
  Whole: TMemoryManager;
  Victim: DWORD; // the thread, 0 for none
  Left, Failures: LongInt;

procedure Allow;
begin
  if (Victim = 0) or (GetCurrentThreadId <> Victim) then Exit;
  Dec(Left);
  if Left > 0 then Exit;
  Victim := 0;
  Inc(Failures);
  raise EOutOfMemory.Create('no memory, on purpose');
end;

function LackGet(Size: PtrUInt): Pointer; begin Allow; Result := Whole.GetMem(Size) end;
function LackAll(Size: PtrUInt): Pointer; begin Allow; Result := Whole.AllocMem(Size) end;
function LackMore(var P: Pointer; Size: PtrUInt): Pointer; begin if Size > 0 then Allow; Result := Whole.ReAllocMem(P, Size) end;

type
  // Tells which thread gives room back: the decoder.
  TTellMeter = class(TInterfacedObject, IGraphMeter)
    Inner: IGraphMeter;
    function Reserve(Size: Integer): Boolean;
    procedure Release(Size: Integer);
    function Stored: Int64;
    function Peak: Int64;
  end;
  TTellBroker = class(TClockBroker)
    Meter: TTellMeter;
    function NewMeter: IGraphMeter; override;
  end;

var Decoder: DWORD;

function TTellMeter.Reserve(Size: Integer): Boolean;
begin
  Result := Inner.Reserve(Size);
end;

procedure TTellMeter.Release(Size: Integer);
begin
  if GetCurrentThreadId <> MainThreadID then Decoder := GetCurrentThreadId;
  Inner.Release(Size);
end;

function TTellMeter.Stored: Int64; begin Result := Inner.Stored end;
function TTellMeter.Peak: Int64; begin Result := Inner.Peak end;

function TTellBroker.NewMeter: IGraphMeter;
begin
  Meter := TTellMeter.Create;
  Meter.Inner := inherited NewMeter;
  Result := Meter;
end;

type
  TFailingReader = class(TThread)
    Lane: TGraphLane;
    Text: ILspText;
    Escaped: Boolean;
    procedure Execute; override;
  end;

// What the client's reader does with one reply, without memory for a moment.
procedure TFailingReader.Execute;
begin
  if not Lane.Accept(1, Text.Size) then Exit;
  Left := 1;
  Victim := GetCurrentThreadId;
  try
    Lane.Receive(1, Text);
  except
    Escaped := True;
  end;
  Victim := 0;
end;

procedure TestSideMemory;
const Reply = '{"id":1,"result":[1,[2],"three"]}'; Most = 14;
var
  H: THost; S: TPeerSession; Lack: TMemoryManager; I, Broken, Unanswered, Restarts, Kept, Ran: Integer; Lease: Int64; Meter: IGraphMeter;
  D: TGraphDecoder; Lane: TGraphLane; Hold: ILspSideLane; R: TFailingReader; State: TLaneState; Got: TGraphReply; Raised: Boolean;
  function Empty: Boolean; begin Result := Meter.Stored = 0 end;
begin
  GetMemoryManager(Whole);
  Lack := Whole;
  Lack.GetMem := LackGet;
  Lack.AllocMem := LackAll;
  Lack.ReAllocMem := LackMore;
  SetMemoryManager(Lack);
  H := THost.Create;
  try
    H.Broker.Free;
    H.Broker := TTellBroker.Create(H.Manager, Permit, False);
    Meter := H.Broker.Stored;
    S := H.Open('a.cpp');
    Lease := S.Lease;
    Keep(H.Run('{"total":3000,"items":3}') and (H.Last = goAnswered) and (Decoder <> 0), 'a first request shows the decoder thread');

    // Each allocation of the decoder in turn.
    Broken := 0; Unanswered := 0; Kept := 0; Ran := 0;
    for I := 1 to Most do begin
      H.Settle(3000);
      Failures := 0;
      Left := I;
      Victim := Decoder;
      if not H.Run('{"total":3000,"items":3}') then Inc(Broken);
      Victim := 0;
      if Failures > 0 then begin
        Inc(Ran);
        if H.Last <> goInvalid then Inc(Broken);
      end;
      if not H.Run('{"total":3000,"items":3}') or (H.Last <> goAnswered) then Inc(Unanswered);
      if not Await(Empty, 1000) then Inc(Kept);
      if Unanswered > 2 then Break; // the decoder is gone
    end;
    Keep(Ran >= 2, Format('%d allocations of the decoder failed', [Ran]));
    Must(Broken = 0, Format('each costs its own request, %d wrong', [Broken]));
    Must(Unanswered = 0, Format('the next one is answered, %d not', [Unanswered]));
    Must(Kept = 0, Format('no room is kept, %d times', [Kept]));
    Keep((S.State = csReady) and (S.Lease = Lease), 'the connection stays');
    Meter := nil;
  finally H.Free end;

  // The reader, at the lane itself.
  H := THost.Create;
  Meter := H.Broker.Stored;
  D := TGraphDecoder.Create(Meter);
  Restarts := 0; Kept := 0; Broken := 0;
  try
    for I := 1 to 3 do begin
      Lane := TGraphLane.Create(Meter, D.Tray);
      Hold := Lane;
      Lane.Expect(1);
      R := TFailingReader.Create(True);
      R.Lane := Lane;
      R.Text := NewLspText(Length(Reply));
      Move(Reply[1], R.Text.Data^, Length(Reply));
      Failures := 0;
      R.Start;
      R.WaitFor;
      if R.Escaped then Inc(Restarts);
      if Failures <> 1 then Inc(Broken);
      if not Lane.Poll(1, State, Got) or (State <> lnOverloaded) then Inc(Broken);
      if not Await(Empty, 500) then Inc(Kept);
      // The same lane goes on.
      Lane.Abandon(1);
      Lane.Expect(2);
      if not Lane.Accept(2, R.Text.Size) then Inc(Broken);
      Lane.Receive(2, R.Text);
      PumpFor(30);
      if not Lane.Poll(2, State, Got) or (State <> lnDone) then Inc(Broken);
      // Handing it back takes no memory. This is the UI thread.
      Raised := False;
      if Got <> nil then begin
        Left := 1;
        Victim := MainThreadID;
        try D.Tray.Discard(Got) except Raised := True end;
        Victim := 0;
      end;
      if Raised then Inc(Restarts);
      R.Free;
      Hold := nil;
    end;
    Must(Restarts = 0, Format('nothing escapes from Receive or Discard, %d times', [Restarts]));
    Must(Broken = 0, Format('the request ends as overloaded and the next is answered, %d wrong', [Broken]));
    Must(Kept = 0, Format('no room is kept, %d times', [Kept]));
  finally
    D.Retire;
    Meter := nil;
    H.Free;
  end;
  TGraphBroker.WaitForShutdown;
  SetMemoryManager(Whole);
end;

{ The rank of the decoder }

function GetThreadPriorityBoost(Thread: THandle; out Disabled: BOOL): BOOL; stdcall; external 'kernel32.dll';

type
  // Tells the priority of the thread that reads it.
  TRankText = class(TInterfacedObject, ILspText)
    Text: ILspText;
    Rank: Integer;
    function Data: PAnsiChar;
    function Size: Integer;
  end;

function TRankText.Data: PAnsiChar;
begin
  Rank := GetThreadPriority(GetCurrentThread);
  Result := Text.Data;
end;

function TRankText.Size: Integer;
begin
  Result := Text.Size;
end;

// A thread below the normal priority may wait for seconds until it runs, while other
// programs use every processor. This shows without such programs.
procedure TestSideRank;
const Reply = '{"id":1,"result":[1,[2],"three"]}';
var H: THost; D: TGraphDecoder; Lane: TGraphLane; Hold: ILspSideLane; Text: TRankText; Held: ILspText; State: TLaneState; Got: TGraphReply;
  Ended: Boolean; Least: Integer; T: QWord; NoBoost: BOOL;
begin
  H := THost.Create;
  D := TGraphDecoder.Create(H.Broker.Stored);
  try
    Lane := TGraphLane.Create(H.Broker.Stored, D.Tray);
    Hold := Lane;
    Text := TRankText.Create;
    Held := Text;
    Text.Text := NewLspText(Length(Reply));
    Move(Reply[1], Text.Text.Data^, Length(Reply));
    Text.Rank := -100;
    Lane.Expect(1);
    Lane.Accept(1, Length(Reply));
    Lane.Receive(1, Held);
    T := GetTickCount64 + 20000;
    repeat Ended := Lane.Poll(1, State, Got); Sleep(1) until Ended or (GetTickCount64 > T);
    Keep(Ended and (State = lnDone), 'a reply is decoded');
    if Got <> nil then D.Tray.Discard(Got);
    Must(Text.Rank = THREAD_PRIORITY_NORMAL, Format('at the normal priority, which is 0: %d', [Text.Rank]));
    // It goes to sleep at some time now.
    Least := 100;
    T := GetTickCount64 + 300;
    while GetTickCount64 < T do begin
      if GetThreadPriority(D.Handle) < Least then Least := GetThreadPriority(D.Handle);
      Sleep(1);
    end;
    Must(Least = THREAD_PRIORITY_NORMAL, Format('and waits for the next one at it: %d', [Least]));
    Must(GetThreadPriorityBoost(D.Handle, NoBoost) and NoBoost, 'and is not put before the UI thread when it wakes');
  finally
    Hold := nil;
    D.Retire;
    H.Free;
  end;
  TGraphBroker.WaitForShutdown;
end;

end.
