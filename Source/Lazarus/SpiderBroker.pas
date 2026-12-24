// SPDX-License-Identifier: GPL-2.0-or-later
// Sends graph requests over the editor's language-server connections without
// letting them delay, reorder or outlive the editor's own work.
//
// Nothing in the product creates a broker. The isolation gate (M8.3a) must be
// approved first, and then only for the methods named in the permit.
unit SpiderBroker;

{$mode delphi}{$H+}

interface

uses Windows, Classes, SysUtils, SyncObjs, ExtCtrls, Generics.Collections, LspClient, LspSession, LspManager, LspCapabilities, LspFrames;

const
  GraphReplyLimit = 8 * 1024 * 1024; // a larger reply is read and dropped
  GraphReservation = 2 * GraphReplyLimit; // all reply text not yet decoded
  GraphRetainLimit = 2 * 1024 * 1024; // items kept from one reply
  GraphItemLimit = 1000;
  GraphDepthLimit = 128;
  GraphErrorLimit = 4096;

type
  // Exactly one for each ticket.
  TGraphOutcome = (goAnswered, goEmpty, goCapped, goError, goInvalid, goOversized, goOverloaded,
    goCancelled, goPreempted, goStale, goTimedOut, goUnsupported, goUnavailable, goDisconnected);

  // Where an item came from. It is only usable while both values still hold.
  TGraphOrigin = record Lease, Stamp: Int64 end;

  // Items are the exact JSON text of each element, unknown fields included, so
  // a hierarchy item can be sent back as the server wrote it.
  TGraphReply = class
    Items: array of String;
    Seen, Skipped: Integer;
    Bytes: Int64;
    Error: String;
    Origin: TGraphOrigin;
  end;

  // Runs on the UI thread, never inside Submit. Reply is nil unless the server
  // answered, and is freed after the call.
  TGraphReceiver = procedure(Ticket: Int64; Outcome: TGraphOutcome; Reply: TGraphReply) of object;

  TGraphIntent = record
    Method, Path: String;
    Params: String; // JSON text
    Needs: TLspFeatures;
    Focus: Boolean; // before any breadth work
    Origin: TGraphOrigin; // of an item in Params; zero for none
    Receiver: TGraphReceiver;
  end;

  // Which method may be sent to which server. There is no default.
  TGraphPermit = function(Session: TLspSession; const Method: String): Boolean;

  TGraphLimits = record
    InFlight, Queued, StartsPerSecond: Integer;
    Owed: Integer; // replies a server may still owe, cancelled ones included
    QuietMs, RequestMs, BatchMs: Integer;
  end;

  // Why nothing starts now.
  TGraphHold = (ghNone, ghIdle, ghHidden, ghBatch, ghInFlight, ghRate, ghTyping, ghEditor, ghUnsynchronized, ghOwed);

  TGraphStats = record
    Started, Finished: Integer;
    Outcomes: array[TGraphOutcome] of Integer;
    StoredPeak: Int64; // reply text
    LongestTickUs: Int64; // by the clock
    BusiestTick: QWord;   // most processor cycles the UI thread used in a tick
  end;

  // Counts reply text from the first stored byte until the decoder frees it.
  IGraphMeter = interface
    function Reserve(Size: Integer): Boolean;
    procedure Release(Size: Integer);
    function Stored: Int64;
    function Peak: Int64;
  end;

  TLaneState = (lnWaiting, lnDecoding, lnDone, lnInvalid, lnOversized, lnOverloaded, lnPreempted, lnDown);

  TGraphDecoder = class;

  // One connection. Outlives the broker while the client's reader needs it.
  TGraphLane = class(TInterfacedObject, ILspSideLane, ILspSideLoss)
  private type
    TEntry = class
      State: TLaneState;
      Reply: TGraphReply;
      Reserved: Integer;
      destructor Destroy; override;
    end;
  private
    FLock: TCriticalSection;
    FEntries: TObjectDictionary<Integer, TEntry>;
    FHeld: TDictionary<Integer, Integer>; // reserved bytes of the body being read
    FDown: Boolean;
    FMeter: IGraphMeter;
    FDecoder: TGraphDecoder; // used only under FLock while not FDown
    procedure Free1(Id: Integer);
  public
    constructor Create(const Meter: IGraphMeter; Decoder: TGraphDecoder);
    destructor Destroy; override;
    function Accept(Id, Size: Integer): Boolean;
    function Wanted(Id: Integer): Boolean;
    procedure Receive(Id: Integer; const Text: ILspText);
    procedure Dropped(Id: Integer);
    procedure Expect(Id: Integer);
    procedure Unsent(Id: Integer);
    procedure Lost(Id: Integer);
    function Preempt: TArray<Integer>;
    procedure Down;
    // Decoder thread
    procedure Decoded(Id: Integer; Reply: TGraphReply);
    // UI thread. True once the request has ended; the entry is then gone.
    function Poll(Id: Integer; out State: TLaneState; out Reply: TGraphReply): Boolean;
    procedure Abandon(Id: Integer);
  end;

  // One low-priority thread turns reply text into bounded items.
  TGraphDecoder = class(TThread)
  private type
    TJob = record Id, Size: Integer; Text: ILspText; Lane: TGraphLane; Hold: ILspSideLane end;
  private
    FLock: TCriticalSection;
    FWake: TEvent;
    FJobs: TQueue<TJob>;
    FMeter: IGraphMeter;
    FStop: Boolean;
    procedure Execute; override;
  public
    constructor Create(const Meter: IGraphMeter);
    destructor Destroy; override;
    procedure Push(Lane: TGraphLane; Id: Integer; const Text: ILspText);
    // Returns at once. The thread drops its jobs and ends by itself.
    procedure Retire;
  end;

  TGraphBroker = class
  private type
    TWork = class
      Ticket: Int64;
      Intent: TGraphIntent;
      Origin: TGraphOrigin;
      Revision: Int64;
      Sent, Doomed: Boolean;
      Verdict: TGraphOutcome; // when Doomed
      Id: Integer;
      Deadline: QWord;
      Lane: TGraphLane;
      Hold: ILspSideLane;
    end;
  private
    FServers: TLspManager;
    FPermit: TGraphPermit;
    FWork: TList<TWork>;
    FLanes: TDictionary<Int64, ILspSideLane>;
    FServed: TDictionary<Int64, Int64>;
    FMeter: IGraphMeter;
    FDecoder: TGraphDecoder;
    FTimer: TTimer;
    FNext, FServedCount: Int64;
    FStarts: TQueue<QWord>;
    FBatchLeft: Integer;
    FBatchEnd, FInput: QWord;
    FTicking, FVisible, FGone: Boolean;
    FAlive: PBoolean;
    FStats: TGraphStats;
    procedure Timer(Sender: TObject);
    // Around everything that calls receivers: any of them may free the broker,
    // raise, or come back in. Unguard may run when the broker is gone.
    procedure Guard(var Alive: Boolean; out Outer: PBoolean);
    procedure Unguard(const Alive: Boolean; Outer: PBoolean);
    function Finish(Work: TWork; Outcome: TGraphOutcome; Reply: TGraphReply = nil): Boolean;
    function Current(Work: TWork): Boolean;
    // The session that still has this work's connection and document, or nil.
    function Holder(Work: TWork): TLspSession;
    function Leased(Lease: Int64): TLspSession;
    procedure StopRequest(Work: TWork);
    function Collect: Boolean;
    function Choose(out Session: TLspSession; out Hold: TGraphHold): TWork;
    procedure Start(Work: TWork; Session: TLspSession);
    procedure SetVisible(Value: Boolean);
    function GetStats: TGraphStats;
  protected
    function Clock: QWord; virtual;
  public
    Limits: TGraphLimits;
    // Without a timer the owner calls Tick, as the tests do.
    constructor Create(Servers: TLspManager; Permit: TGraphPermit; WithTimer: Boolean = True);
    // Ends every ticket with goCancelled. May be called from a receiver. What a
    // receiver raises meanwhile goes to the debugger only, since cleanup must finish.
    destructor Destroy; override;
    // Permits this many starts within Limits.BatchMs and cancels older work.
    // If CancelAll raises, the batch is open all the same.
    procedure BeginBatch(Starts: Integer);
    // Zero: refused, and the receiver will not run. Only an open batch accepts work. An intent equal to waiting
    // work of the same receiver joins it and returns its ticket.
    function Submit(const Intent: TGraphIntent): Int64;
    procedure Cancel(Ticket: Int64);
    // Every ticket gets its outcome even if receivers raise. The first of their
    // exceptions is then raised again, after the last receiver.
    procedure CancelAll;
    // Typing, clicking or scrolling anywhere in the IDE.
    procedure NoteInput;
    procedure Tick;
    function Hold: TGraphHold;
    function Waiting: Integer;
    function InFlight: Integer;
    property Visible: Boolean read FVisible write SetVisible;
    property Stats: TGraphStats read GetStats;
    property Stored: IGraphMeter read FMeter;
    // Frees decoder threads that have ended, without waiting for the others.
    class procedure ReapRetired; static;
    // Call before the process ends.
    class procedure WaitForShutdown; static;
    class function Decoders: Integer; static;
  end;

// Reads one reply. False if the text is not a valid JSON-RPC answer.
function SliceReply(Data: PAnsiChar; Size: Integer; Reply: TGraphReply; Stop: PBoolean = nil): Boolean;

implementation

uses fpjson, FpcJsonAccess, LspDocuments;

function QueryThreadCycleTime(Thread: THandle; out Cycles: QWord): LongBool; stdcall; external 'kernel32.dll';

var Retired: TList<TGraphDecoder>; // UI thread only

{ Reply text }

function SliceReply(Data: PAnsiChar; Size: Integer; Reply: TGraphReply; Stop: PBoolean): Boolean;
var P, Last, First, ErrorAt, ErrorEnd: PAnsiChar; Name: ShortString; Found: Boolean; V: TJSONData; Text: String;

  procedure Keep(Item: PAnsiChar);
  var Size: Integer;
  begin
    Inc(Reply.Seen);
    Size := P - Item;
    if (Length(Reply.Items) >= GraphItemLimit) or (Reply.Bytes + Size > GraphRetainLimit) then
      Inc(Reply.Skipped)
    else begin
      SetLength(Reply.Items, Length(Reply.Items) + 1);
      SetString(Reply.Items[High(Reply.Items)], Item, Size);
      Inc(Reply.Bytes, Size);
    end;
  end;

  function Elements: Boolean;
  var Item: PAnsiChar;
  begin
    Result := False;
    Inc(P);
    SkipBlank(P, Last);
    if (P < Last) and (P^ = ']') then begin Inc(P); Exit(True) end;
    repeat
      if (Stop <> nil) and Stop^ then Exit;
      SkipBlank(P, Last);
      Item := P;
      if SkipJson(P, Last, GraphDepthLimit) <> jsOk then Exit;
      Keep(Item);
      SkipBlank(P, Last);
      if P >= Last then Exit;
      if P^ = ']' then begin Inc(P); Exit(True) end;
      if P^ <> ',' then Exit;
      Inc(P);
    until False;
  end;

begin
  Result := False;
  P := Data;
  Last := P + Size;
  Found := False;
  ErrorAt := nil;
  ErrorEnd := nil;
  SkipBlank(P, Last);
  if (P >= Last) or (P^ <> '{') then Exit;
  Inc(P);
  repeat
    if ReadName(P, Last, Name) <> jsOk then Exit;
    SkipBlank(P, Last);
    First := P;
    if P >= Last then Exit;
    if Name = 'result' then begin
      if Found then Exit;
      Found := True;
      if P^ = '[' then begin
        if not Elements then Exit;
      end else begin
        if SkipJson(P, Last, GraphDepthLimit) <> jsOk then Exit;
        if First^ <> 'n' then Keep(First);
      end;
    end else begin
      if SkipJson(P, Last, GraphDepthLimit) <> jsOk then Exit;
      if Name = 'error' then begin ErrorAt := First; ErrorEnd := P end;
    end;
    SkipBlank(P, Last);
    if P >= Last then Exit;
    if P^ = '}' then Break;
    if P^ <> ',' then Exit;
    Inc(P);
  until False;
  Inc(P);
  SkipBlank(P, Last);
  if P <> Last then Exit;
  if (ErrorAt <> nil) and (ErrorAt^ <> 'n') then begin
    Reply.Error := 'The server refused the request.';
    if ErrorEnd - ErrorAt <= 64 * 1024 then begin
      SetString(Text, ErrorAt, ErrorEnd - ErrorAt);
      V := nil;
      try
        try
          V := GetJSON(Text, True);
          if V is TJSONObject then Reply.Error := Copy(V.GetValue<String>('message', Reply.Error), 1, GraphErrorLimit);
        finally V.Free end;
      except
        on Exception do Exit;
      end;
    end;
    Exit(True);
  end;
  Result := Found;
end;

{ Meter }

type
  TGraphMeter = class(TInterfacedObject, IGraphMeter)
  private
    FLock: TCriticalSection;
    FStored, FPeak: Int64;
  public
    constructor Create;
    destructor Destroy; override;
    function Reserve(Size: Integer): Boolean;
    procedure Release(Size: Integer);
    function Stored: Int64;
    function Peak: Int64;
  end;

constructor TGraphMeter.Create;
begin
  inherited;
  FLock := TCriticalSection.Create;
end;

destructor TGraphMeter.Destroy;
begin
  FLock.Free;
  inherited;
end;

function TGraphMeter.Reserve(Size: Integer): Boolean;
begin
  FLock.Enter;
  try
    Result := FStored + Size <= GraphReservation;
    if Result then Inc(FStored, Size);
    if FStored > FPeak then FPeak := FStored;
  finally FLock.Leave end;
end;

procedure TGraphMeter.Release(Size: Integer);
begin
  FLock.Enter;
  try Dec(FStored, Size) finally FLock.Leave end;
end;

function TGraphMeter.Stored: Int64;
begin
  FLock.Enter;
  try Result := FStored finally FLock.Leave end;
end;

function TGraphMeter.Peak: Int64;
begin
  FLock.Enter;
  try Result := FPeak finally FLock.Leave end;
end;

{ TGraphLane }

destructor TGraphLane.TEntry.Destroy;
begin
  Reply.Free;
  inherited;
end;

constructor TGraphLane.Create(const Meter: IGraphMeter; Decoder: TGraphDecoder);
begin
  inherited Create;
  FMeter := Meter;
  FDecoder := Decoder;
  FLock := TCriticalSection.Create;
  FEntries := TObjectDictionary<Integer, TEntry>.Create([doOwnsValues]);
  FHeld := TDictionary<Integer, Integer>.Create;
end;

destructor TGraphLane.Destroy;
var Size: Integer;
begin
  for Size in FHeld.Values do FMeter.Release(Size);
  FHeld.Free;
  FEntries.Free;
  FLock.Free;
  inherited;
end;

procedure TGraphLane.Free1(Id: Integer);
var Size: Integer;
begin
  if not FHeld.TryGetValue(Id, Size) then Exit;
  FHeld.Remove(Id);
  FMeter.Release(Size);
end;

procedure TGraphLane.Expect(Id: Integer);
begin
  FLock.Enter;
  try if not FDown then FEntries.Add(Id, TEntry.Create) finally FLock.Leave end;
end;

procedure TGraphLane.Unsent(Id: Integer);
var E: TEntry;
begin
  FLock.Enter;
  try
    // After Preempt the entry stays, because it holds the outcome.
    if FEntries.TryGetValue(Id, E) and (E.State = lnWaiting) then FEntries.Remove(Id);
  finally FLock.Leave end;
end;

// The ticket ends in the next tick. A reply that has already arrived counts.
procedure TGraphLane.Lost(Id: Integer);
var E: TEntry;
begin
  FLock.Enter;
  try
    if FEntries.TryGetValue(Id, E) and (E.State = lnWaiting) then E.State := lnInvalid;
  finally FLock.Leave end;
end;

function TGraphLane.Accept(Id, Size: Integer): Boolean;
var E: TEntry;
begin
  FLock.Enter;
  try
    // Also refuses a second reply to one request, and one nobody asked for.
    Result := not FDown and FEntries.TryGetValue(Id, E) and (E.State = lnWaiting);
    if not Result then Exit;
    if Size > GraphReplyLimit then E.State := lnOversized
    else if not FMeter.Reserve(Size) then E.State := lnOverloaded
    else FHeld.AddOrSetValue(Id, Size);
    Result := E.State = lnWaiting;
  finally FLock.Leave end;
end;

function TGraphLane.Wanted(Id: Integer): Boolean;
var E: TEntry;
begin
  FLock.Enter;
  try Result := not FDown and FEntries.TryGetValue(Id, E) and (E.State = lnWaiting) finally FLock.Leave end;
end;

procedure TGraphLane.Dropped(Id: Integer);
begin
  FLock.Enter;
  try Free1(Id) finally FLock.Leave end;
end;

procedure TGraphLane.Receive(Id: Integer; const Text: ILspText);
var E: TEntry;
begin
  FLock.Enter;
  try
    if FDown or not FEntries.TryGetValue(Id, E) or (E.State <> lnWaiting) then begin
      Free1(Id);
      Exit;
    end;
    E.State := lnDecoding;
    FHeld.Remove(Id); // the decoder releases it
    FDecoder.Push(Self, Id, Text);
  finally FLock.Leave end;
end;

procedure TGraphLane.Decoded(Id: Integer; Reply: TGraphReply);
var E: TEntry;
begin
  FLock.Enter;
  try
    if not FDown and FEntries.TryGetValue(Id, E) and (E.State = lnDecoding) then begin
      if Reply = nil then E.State := lnInvalid else E.State := lnDone;
      E.Reply := Reply;
      Reply := nil;
    end;
  finally FLock.Leave end;
  Reply.Free;
end;

function TGraphLane.Preempt: TArray<Integer>;
var Id: Integer; E: TEntry;
begin
  Result := nil;
  FLock.Enter;
  try
    // A reply that has already arrived costs the server nothing more.
    for Id in FEntries.Keys do begin
      E := FEntries[Id];
      if E.State = lnWaiting then begin
        E.State := lnPreempted;
        Result := Result + [Id];
      end;
    end;
  finally FLock.Leave end;
end;

procedure TGraphLane.Down;
begin
  FLock.Enter;
  try
    FDown := True;
    FDecoder := nil;
    FEntries.Clear;
  finally FLock.Leave end;
end;

function TGraphLane.Poll(Id: Integer; out State: TLaneState; out Reply: TGraphReply): Boolean;
var E: TEntry;
begin
  Reply := nil;
  FLock.Enter;
  try
    if FDown or not FEntries.TryGetValue(Id, E) then begin
      State := lnDown;
      Exit(True);
    end;
    State := E.State;
    Result := not (State in [lnWaiting, lnDecoding]);
    if not Result then Exit;
    Reply := E.Reply;
    E.Reply := nil;
    FEntries.Remove(Id);
  finally FLock.Leave end;
end;

procedure TGraphLane.Abandon(Id: Integer);
begin
  FLock.Enter;
  try FEntries.Remove(Id) finally FLock.Leave end;
end;

{ TGraphDecoder }

constructor TGraphDecoder.Create(const Meter: IGraphMeter);
begin
  inherited Create(True);
  FMeter := Meter;
  FLock := TCriticalSection.Create;
  FWake := TEvent.Create(nil, False, False, '');
  FJobs := TQueue<TJob>.Create;
  Priority := tpLower;
  Start;
end;

destructor TGraphDecoder.Destroy;
begin
  FJobs.Free;
  FWake.Free;
  FLock.Free;
  inherited;
end;

procedure TGraphDecoder.Push(Lane: TGraphLane; Id: Integer; const Text: ILspText);
var Job: TJob;
begin
  Job.Id := Id;
  Job.Size := Text.Size;
  Job.Text := Text;
  Job.Lane := Lane;
  Job.Hold := Lane;
  FLock.Enter;
  try FJobs.Enqueue(Job) finally FLock.Leave end;
  FWake.SetEvent;
end;

procedure TGraphDecoder.Retire;
begin
  FLock.Enter;
  try
    FStop := True;
    while FJobs.Count > 0 do FMeter.Release(FJobs.Dequeue.Size);
  finally FLock.Leave end;
  FWake.SetEvent;
  Retired.Add(Self);
end;

procedure TGraphDecoder.Execute;
var Job: TJob; Have, Ending: Boolean; Reply: TGraphReply; Good: Boolean;
begin
  repeat
    Have := False;
    FLock.Enter;
    try
      Ending := FStop;
      if not Ending and (FJobs.Count > 0) then begin
        Job := FJobs.Dequeue;
        Have := True;
      end;
    finally FLock.Leave end;
    if Ending then Exit;
    if not Have then begin
      FWake.WaitFor(INFINITE);
      Continue;
    end;
    Reply := TGraphReply.Create;
    try
      try
        Good := SliceReply(Job.Text.Data, Job.Size, Reply, @FStop);
      except
        on Exception do Good := False;
      end;
      if not Good then FreeAndNil(Reply);
    finally
      Job.Text := nil;
      FMeter.Release(Job.Size);
    end;
    Job.Lane.Decoded(Job.Id, Reply);
    Job.Hold := nil;
  until False;
end;

{ TGraphBroker }

constructor TGraphBroker.Create(Servers: TLspManager; Permit: TGraphPermit; WithTimer: Boolean);
begin
  inherited Create;
  ReapRetired;
  FServers := Servers;
  FPermit := Permit;
  FVisible := True;
  Limits.InFlight := 2;
  Limits.Queued := 32;
  Limits.StartsPerSecond := 4;
  Limits.Owed := 4;
  Limits.QuietMs := 500;
  Limits.RequestMs := 5000;
  Limits.BatchMs := 10000;
  FWork := TList<TWork>.Create;
  FLanes := TDictionary<Int64, ILspSideLane>.Create;
  FServed := TDictionary<Int64, Int64>.Create;
  FStarts := TQueue<QWord>.Create;
  FMeter := TGraphMeter.Create;
  if WithTimer then begin
    FTimer := TTimer.Create(nil);
    FTimer.Enabled := False;
    FTimer.Interval := 15;
    FTimer.OnTimer := Timer;
  end;
end;

destructor TGraphBroker.Destroy;
var Session: TLspSession; Lane: ILspSideLane;
begin
  if FAlive <> nil then FAlive^ := False;
  FAlive := nil;
  FGone := True;
  if FWork <> nil then
    try
      CancelAll;
    except
      on E: Exception do OutputDebugString(PChar('A graph receiver failed: ' + E.Message));
    else OutputDebugString('A graph receiver failed');
    end;
  if FLanes <> nil then
    for Session in FServers.All do
      if FLanes.TryGetValue(Session.Lease, Lane) then Session.DetachSide(Lane);
  // Also those of retired sessions, whose clients still wait for the server.
  if FLanes <> nil then
    for Lane in FLanes.Values do Lane.Down;
  Lane := nil;
  FLanes.Free;
  if FDecoder <> nil then FDecoder.Retire;
  FTimer.Free;
  FServed.Free;
  FStarts.Free;
  FWork.Free;
  ReapRetired;
  inherited;
end;

class procedure TGraphBroker.ReapRetired;
var I: Integer; Thread: TGraphDecoder;
begin
  for I := Retired.Count - 1 downto 0 do begin
    Thread := Retired[I];
    if WaitForSingleObject(Thread.Handle, 0) <> WAIT_OBJECT_0 then Continue;
    Retired.Delete(I);
    Thread.Free;
  end;
end;

class procedure TGraphBroker.WaitForShutdown;
var Thread: TGraphDecoder;
begin
  for Thread in Retired do WaitForSingleObject(Thread.Handle, INFINITE);
  ReapRetired;
end;

class function TGraphBroker.Decoders: Integer;
begin
  Result := Retired.Count;
end;

function TGraphBroker.Clock: QWord;
begin
  Result := GetTickCount64;
end;

function TGraphBroker.GetStats: TGraphStats;
begin
  Result := FStats;
  Result.StoredPeak := FMeter.Peak;
end;

procedure TGraphBroker.Guard(var Alive: Boolean; out Outer: PBoolean);
begin
  Alive := True;
  Outer := FAlive;
  FAlive := @Alive;
end;

procedure TGraphBroker.Unguard(const Alive: Boolean; Outer: PBoolean);
begin
  if Alive then FAlive := Outer
  else if Outer <> nil then Outer^ := False;
end;

// Removes the work before the receiver runs, so a receiver can cancel, submit,
// pump messages or free the broker. False if the broker is gone.
function TGraphBroker.Finish(Work: TWork; Outcome: TGraphOutcome; Reply: TGraphReply): Boolean;
var Alive: Boolean; Outer: PBoolean;
begin
  FWork.Remove(Work);
  Inc(FStats.Finished);
  Inc(FStats.Outcomes[Outcome]);
  Guard(Alive, Outer);
  try
    if Assigned(Work.Intent.Receiver) then Work.Intent.Receiver(Work.Ticket, Outcome, Reply);
  finally
    Reply.Free;
    Work.Free;
    Unguard(Alive, Outer);
  end;
  Result := Alive;
end;

function TGraphBroker.Holder(Work: TWork): TLspSession;
begin
  Result := FServers.Find(Work.Intent.Path);
  if (Result <> nil) and ((Work.Origin.Lease = 0) or (Result.Lease <> Work.Origin.Lease)) then Result := nil;
end;

function TGraphBroker.Leased(Lease: Int64): TLspSession;
begin
  if Lease <> 0 then
    for Result in FServers.All do if Result.Lease = Lease then Exit;
  Result := nil;
end;

function TGraphBroker.Current(Work: TWork): Boolean;
var Session: TLspSession;
begin
  Session := Holder(Work);
  Result := (Session <> nil) and (LspMutations = Work.Origin.Stamp) and
    (Session.DocumentRevision(Work.Intent.Path) = Work.Revision);
end;

function TGraphBroker.Submit(const Intent: TGraphIntent): Int64;
var Work: TWork; Session: TLspSession; Permitted: Boolean;
  procedure Doom(Why: TGraphOutcome);
  begin
    if Work.Doomed then Exit;
    Work.Doomed := True;
    Work.Verdict := Why;
  end;
begin
  if FGone or (Clock >= FBatchEnd) then Exit(0);
  for Work in FWork do
    if (Work.Intent.Method = Intent.Method) and (Work.Intent.Params = Intent.Params) and
       SameFileName(Work.Intent.Path, Intent.Path) and (Work.Origin.Stamp = LspMutations) and not Work.Doomed and
       (TMethod(Work.Intent.Receiver).Code = TMethod(Intent.Receiver).Code) and
       (TMethod(Work.Intent.Receiver).Data = TMethod(Intent.Receiver).Data) then begin
      if Intent.Focus then Work.Intent.Focus := True;
      Exit(Work.Ticket);
    end;
  if Waiting >= Limits.Queued then Exit(0);
  Session := FServers.Find(Intent.Path);
  // Foreign code, called while nothing of this ticket exists yet.
  Permitted := (Session <> nil) and (Session.Lease <> 0) and Assigned(FPermit) and
    FPermit(Session, Intent.Method) and Session.SideAllowed(Intent.Method);
  Work := TWork.Create;
  Inc(FNext);
  Work.Ticket := FNext;
  Work.Intent := Intent;
  Work.Origin.Stamp := LspMutations;
  if (Session = nil) or (Session.Lease = 0) then Doom(goUnavailable)
  else begin
    Work.Origin.Lease := Session.Lease;
    Work.Revision := Session.DocumentRevision(Intent.Path);
    if (Intent.Origin.Lease <> 0) and ((Intent.Origin.Lease <> Work.Origin.Lease) or
       (Intent.Origin.Stamp <> Work.Origin.Stamp)) then Doom(goStale);
    if not Permitted or (Intent.Needs - Session.Features <> []) then
      Doom(goUnsupported);
  end;
  FWork.Add(Work);
  if FTimer <> nil then FTimer.Enabled := True;
  Result := Work.Ticket;
end;

procedure TGraphBroker.BeginBatch(Starts: Integer);
var Alive: Boolean; Outer: PBoolean;
begin
  Guard(Alive, Outer);
  try
    CancelAll;
  finally
    Unguard(Alive, Outer);
    if Alive then begin
      FBatchLeft := Starts;
      FBatchEnd := Clock + QWord(Limits.BatchMs);
    end;
  end;
end;

// The server may go on working, but its reply has nowhere to go any more.
procedure TGraphBroker.StopRequest(Work: TWork);
var Session: TLspSession;
begin
  if not Work.Sent then Exit;
  Work.Lane.Abandon(Work.Id);
  // The document may have closed while its server goes on.
  Session := Leased(Work.Origin.Lease);
  if Session <> nil then Session.SideCancel(Work.Id);
end;

procedure TGraphBroker.Cancel(Ticket: Int64);
var Work: TWork;
begin
  for Work in FWork do
    if Work.Ticket = Ticket then begin
      try StopRequest(Work) finally Finish(Work, goCancelled) end;
      Exit;
    end;
end;

procedure TGraphBroker.CancelAll;
var Last: Int64; Work: TWork; Alive: Boolean; Outer: PBoolean; Failure: TObject;
begin
  // Not what a receiver submits meanwhile.
  Last := FNext;
  Failure := nil;
  Guard(Alive, Outer);
  try
    while Alive and (FWork.Count > 0) and (FWork[0].Ticket <= Last) do
      try
        Work := FWork[0];
        try StopRequest(Work) finally Finish(Work, goCancelled) end;
      except
        if Failure = nil then Failure := TObject(AcquireExceptionObject);
      end;
  finally Unguard(Alive, Outer) end;
  if Failure <> nil then raise Failure;
end;

procedure TGraphBroker.SetVisible(Value: Boolean);
begin
  FVisible := Value;
end;

procedure TGraphBroker.NoteInput;
begin
  FInput := Clock;
end;

function TGraphBroker.Waiting: Integer;
var Work: TWork;
begin
  Result := 0;
  for Work in FWork do if not Work.Sent then Inc(Result);
end;

function TGraphBroker.InFlight: Integer;
begin
  Result := FWork.Count - Waiting;
end;

procedure TGraphBroker.Timer(Sender: TObject);
begin
  Tick;
end;

// Ends whatever can end now. False if the broker is gone.
function TGraphBroker.Collect: Boolean;
var I: Integer; Work: TWork; State: TLaneState; Reply: TGraphReply; Outcome: TGraphOutcome; Now: QWord;
begin
  Result := True;
  Now := Clock;
  I := 0;
  while I < FWork.Count do begin
    Work := FWork[I];
    Reply := nil;
    if Work.Doomed then Outcome := Work.Verdict
    else if Work.Sent and Work.Lane.Poll(Work.Id, State, Reply) then begin
      case State of
        lnDown: Outcome := goDisconnected;
        lnOversized: Outcome := goOversized;
        lnOverloaded: Outcome := goOverloaded;
        lnInvalid: Outcome := goInvalid;
        lnPreempted: Outcome := goPreempted;
      else
        if Reply.Error <> '' then Outcome := goError
        else if Reply.Skipped > 0 then Outcome := goCapped
        else if Reply.Seen = 0 then Outcome := goEmpty
        else Outcome := goAnswered;
      end;
      // Nothing about text that has changed since is ever published.
      if (State <> lnDown) and not Current(Work) then begin
        if Leased(Work.Origin.Lease) = nil then Outcome := goDisconnected else Outcome := goStale;
        FreeAndNil(Reply);
      end;
      if Reply <> nil then Reply.Origin := Work.Origin;
    end else if Leased(Work.Origin.Lease) = nil then Outcome := goDisconnected
    else if not Current(Work) then Outcome := goStale
    else if Now >= FBatchEnd then Outcome := goTimedOut
    else if Work.Sent and (Now >= Work.Deadline) then Outcome := goTimedOut
    else begin
      Inc(I);
      Continue;
    end;
    if Work.Sent and (Reply = nil) then StopRequest(Work);
    State := lnWaiting;
    if Reply <> nil then State := lnDone;
    if not Finish(Work, Outcome, Reply) then Exit(False);
    // One reply for each turn of the UI thread. Other work comes first.
    if State = lnDone then Exit;
    I := 0; // the receiver may have changed the list
  end;
end;

function TGraphBroker.Choose(out Session: TLspSession; out Hold: TGraphHold): TWork;
var Work: TWork; S, Other: TLspSession; Now: QWord; Served, Best: Int64; Busy, Clean: Boolean; Mine: TWork;
begin
  Result := nil;
  Session := nil;
  Now := Clock;
  if Waiting = 0 then begin Hold := ghIdle; Exit end;
  if not FVisible then begin Hold := ghHidden; Exit end;
  if (FBatchLeft <= 0) or (Now >= FBatchEnd) then begin Hold := ghBatch; Exit end;
  if InFlight >= Limits.InFlight then begin Hold := ghInFlight; Exit end;
  while (FStarts.Count > 0) and (Now - FStarts.Peek >= 1000) do FStarts.Dequeue;
  if FStarts.Count >= Limits.StartsPerSecond then begin Hold := ghRate; Exit end;
  if (Now < LspActivity + QWord(Limits.QuietMs)) or (Now < FInput + QWord(Limits.QuietMs)) then begin
    Hold := ghTyping;
    Exit;
  end;
  for S in FServers.All do
    if S.Pending > 0 then begin Hold := ghEditor; Exit end;
  Hold := ghIdle;
  Best := 0;
  for Work in FWork do begin
    if Work.Sent or Work.Doomed then Continue;
    S := Holder(Work);
    if S = nil then Continue;
    Busy := False;
    for Mine in FWork do Busy := Busy or (Mine.Sent and (Mine.Origin.Lease = S.Lease));
    if Busy then begin Hold := ghInFlight; Continue end;
    if S.SideOwed >= Limits.Owed then begin Hold := ghOwed; Continue end;
    // A header can be open in another root, so every server of the language
    // must have seen every buffer. The broker waits; it never sends them.
    Clean := S.Quiet;
    for Other in FServers.All do
      if Other.ClassType = S.ClassType then Clean := Clean and Other.Synchronized;
    if not Clean then begin Hold := ghUnsynchronized; Continue end;
    if not FServed.TryGetValue(S.Lease, Served) then Served := 0;
    if (Result = nil) or (Work.Intent.Focus and not Result.Intent.Focus) or
       ((Work.Intent.Focus = Result.Intent.Focus) and (Served < Best)) then begin
      Result := Work;
      Session := S;
      Best := Served;
    end;
  end;
  if Result <> nil then Hold := ghNone;
end;

procedure TGraphBroker.Start(Work: TWork; Session: TLspSession);
var Lane: ILspSideLane; Now: QWord; Lease: Int64;
begin
  Now := Clock;
  Dec(FBatchLeft);
  FStarts.Enqueue(Now);
  Inc(FServedCount);
  FServed.AddOrSetValue(Session.Lease, FServedCount);
  if FDecoder = nil then FDecoder := TGraphDecoder.Create(FMeter);
  if not FLanes.TryGetValue(Session.Lease, Lane) then begin
    // Forget connections that have ended.
    for Lease in FLanes.Keys.ToArray do
      if Leased(Lease) = nil then begin
        FLanes[Lease].Down;
        FLanes.Remove(Lease);
        FServed.Remove(Lease);
      end;
    Lane := TGraphLane.Create(FMeter, FDecoder);
    FLanes.Add(Session.Lease, Lane);
  end;
  Session.AttachSide(Lane);
  Work.Hold := Lane;
  Work.Lane := Lane as TGraphLane;
  Work.Id := Session.SideRequest(Work.Intent.Method, Work.Intent.Params);
  if Work.Id = 0 then begin
    Work.Doomed := True;
    Work.Verdict := goOverloaded;
    Exit;
  end;
  Work.Sent := True;
  Work.Deadline := Now + QWord(Limits.RequestMs);
  Inc(FStats.Started);
end;

function TGraphBroker.Hold: TGraphHold;
var Session: TLspSession;
begin
  Choose(Session, Result);
end;

procedure TGraphBroker.Tick;
var Work: TWork; Session: TLspSession; Why: TGraphHold; Began, Ended, Rate: Int64; Used, Now: QWord; Alive: Boolean; Outer: PBoolean;
begin
  if FTicking or FGone then Exit;
  QueryPerformanceCounter(Began);
  QueryThreadCycleTime(GetCurrentThread, Used);
  FTicking := True;
  Guard(Alive, Outer);
  try
    Collect;
  finally
    Unguard(Alive, Outer);
    if Alive then FTicking := False;
  end;
  if not Alive then Exit;
  Work := Choose(Session, Why);
  if Work <> nil then Start(Work, Session);
  if (FTimer <> nil) and (FWork.Count = 0) then FTimer.Enabled := False;
  QueryPerformanceCounter(Ended);
  QueryPerformanceFrequency(Rate);
  Ended := (Ended - Began) * 1000000 div Rate;
  if Ended > FStats.LongestTickUs then FStats.LongestTickUs := Ended;
  QueryThreadCycleTime(GetCurrentThread, Now);
  if Now - Used > FStats.BusiestTick then FStats.BusiestTick := Now - Used;
end;

initialization
  Retired := TList<TGraphDecoder>.Create;
finalization
  TGraphBroker.WaitForShutdown;
  Retired.Free;
end.
