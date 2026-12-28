// SPDX-License-Identifier: GPL-2.0-or-later
// Sends graph requests over the editor's language-server connections without
// letting them delay, reorder or outlive the editor's own work.
//
// Nothing in the product creates a broker. The isolation gate (M8.3a) must be
// approved first, and then only for the methods named in the permit.
unit SpiderBroker;

{$mode delphi}{$H+}

interface

uses Windows, Classes, SysUtils, ExtCtrls, Generics.Collections, LspClient, LspSession, LspManager, LspCapabilities, LspFrames, SpiderAnalysisPolicy;

const
  GraphTickTracking = {$IFDEF LAPIS_QUAL_TICKS}True{$ELSE}False{$ENDIF};
  GraphReplyLimit = 8 * 1024 * 1024; // a larger reply is read and dropped
  GraphReservation = 2 * GraphReplyLimit; // all reply text not yet decoded
  GraphRetainLimit = 2 * 1024 * 1024; // items kept from one reply
  GraphItemLimit = 1000;
  GraphDepthLimit = 128;
  GraphErrorLimit = 4096;

type
  // Exactly one for each ticket.
  TGraphOutcome = (goAnswered, goEmpty, goCapped, goError, goInvalid, goOversized, goOverloaded,
    goCancelled, goPreempted, goStale, goTimedOut, goUnsupported, goUnavailable, goDisconnected, goDeferred);

  // Where an item came from. It is only usable while both values still hold.
  TGraphOrigin = record Lease, Stamp: Int64 end;

  // Deferred requests were never sent. Their coverage remains incomplete.
  TPassiveDecision = (pdEligible, pdDeepOnly, pdWorkload, pdSlow, pdUnknownServer);


  // Work for the decoder thread. It is its own place in the list, so that leaving it
  // there takes no memory and cannot fail.
  TGraphParcel = class
    Next: TGraphParcel;
  end;

  // Items are the exact JSON text of each element, unknown fields included, so
  // a hierarchy item can be sent back as the server wrote it.
  TGraphReply = class(TGraphParcel)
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
    DocumentBytes: Integer; // legacy hint, ignored for admission; session owns the snapshot size
    Focus: Boolean; // before any breadth work
    Origin: TGraphOrigin; // of an item in Params; zero for none
    Receiver: TGraphReceiver;
  end;

function PassiveDecision(const Server, Method, Path, Params: String; DocumentBytes: Integer; Cost: QWord): TPassiveDecision;

type
  // Which method may be sent to which server. There is no default.
  TGraphPermit = function(Session: TLspSession; const Method: String): Boolean;

  TGraphLimits = record
    InFlight, Queued, StartsPerSecond: Integer;
    Owed: Integer; // replies a server may still owe, cancelled ones included
    QuietMs, RequestMs, BatchMs: Integer;
    // Only for a server that computes diagnostics in pauses (NeedsPauses). Rest: from
    // its last answer to the next request, 0 for none. Diagnostics: the longest wait
    // for those of changed documents, since not every change gets some.
    RestMs, DiagnosticsMs: Integer;
  end;

  // Why nothing starts now.
  TGraphHold = (ghNone, ghIdle, ghHidden, ghBatch, ghInFlight, ghRate, ghTyping, ghEditor, ghUnsynchronized, ghOwed,
    ghResting, ghDiagnostics, ghSuspended);

  TGraphStats = record
    Started, Finished: Integer;
    Outcomes: array[TGraphOutcome] of Integer;
    StoredPeak: Int64; // reply text
    LongestTickUs: Int64; // by the clock
    BusiestTick: QWord;   // most processor cycles the UI thread used in a tick
    TickWallTicks, TickThreadCycles: QWord; // cumulative UI tick measurements
    SubmitWallTicks: QWord; // cumulative synchronous SubmitFor time, measured separately
  end;

  // Counts reply text from the first stored byte until the decoder frees it.
  // Any thread, and nobody waits.
  IGraphMeter = interface
    function Reserve(Size: Integer): Boolean;
    procedure Release(Size: Integer);
    function Stored: Int64;
    function Peak: Int64;
  end;

  // Idle: no request. Down: no more requests either.
  TLaneState = (lnIdle, lnWaiting, lnDecoding, lnDone, lnInvalid, lnOversized, lnOverloaded, lnPreempted, lnDown);

  // What the decoder thread has to do. Any thread leaves work here, and nobody
  // waits. Once it is stopped, whoever leaves something clears it away.
  IGraphTray = interface
    procedure Push(Parcel: TGraphParcel);
    // Frees the reply, which can be thousands of blocks, on the thread that made it.
    procedure Discard(Reply: TGraphReply);
    procedure Stop;
  end;

  // One connection. Outlives the broker while the client's reader needs it.
  // It has one request at a time. FWord holds the ID and the state of that request
  // and changes in one processor instruction, so the UI thread never waits for the
  // reader or the decoder, which Windows can suspend at any point for many ms.
  TGraphLane = class(TInterfacedObject, ILspSideLane, ILspSideLoss)
  private
    FWord: Int64;
    FReply: TGraphReply; // written before lnDone, then the UI thread's
    FHeldId, FHeld: Integer; // bytes reserved for the body being read. Reader thread
    FMeter: IGraphMeter;
    FTray: IGraphTray;
    function Move(Id: Integer; Before, After: TLaneState): Boolean;
    procedure Unhold(Id: Integer);
  public
    constructor Create(const Meter: IGraphMeter; const Tray: IGraphTray);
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
    // UI thread. True once the request has ended; the lane then forgets it.
    function Poll(Id: Integer; out State: TLaneState; out Reply: TGraphReply): Boolean;
    procedure Abandon(Id: Integer);
  end;

  // One thread turns reply text into bounded items. Below the normal priority it would
  // not run at all while other programs use every processor, and requests would time out
  // although their replies are here. It must not hold the locks of the heap then either.
  // But being woken gives it no advantage over the UI thread.
  TGraphDecoder = class(TThread)
  private
    FTray: IGraphTray;
    procedure Execute; override;
  public
    constructor Create(const Meter: IGraphMeter);
    // Returns at once. The thread drops its jobs and ends by itself.
    procedure Retire;
    property Tray: IGraphTray read FTray;
  end;

  TGraphBroker = class
  private type
    TWork = class
      Ticket: Int64;
      Intent: TGraphIntent;
      Origin: TGraphOrigin;
      DeepToken: Int64;
      Sent, Doomed: Boolean;
      Verdict: TGraphOutcome; // when Doomed
      Id: Integer;
      Deadline: QWord;
      Lane: TGraphLane;
      Hold: ILspSideLane;
    end;
    TCostKind = (ckOutline, ckPrepare, ckIncoming, ckOutgoing, ckDefinition, ckTypeDefinition, ckOther);
    TTurn = record
      Served: Int64; // number of its last start
      Started, Busy: QWord; // its last start, and when it last had a request to answer
      ResumeAt: QWord;
      CostMs: array[TCostKind] of QWord; // observed wall time, capped
      Expensive: set of TCostKind; // high observed wall cost awaiting a bounded retry
      RetryAt: array[TCostKind] of QWord;
      Suspended: Boolean; // a timed-out request may still be executing
    end;
  private
    FAnalysis: TDeepAnalysisPolicy;
    FDeepBatch, FConfirmToken, FConfirmTicket: Int64;
    FDeepActivity: Int64;
    FServers: TLspManager;
    FPermit: TGraphPermit;
    FWork: TList<TWork>;
    FLanes: TDictionary<Int64, ILspSideLane>;
    FTurns: TDictionary<Int64, TTurn>; // by lease
    FStamp: Int64; // the last change seen
    FChanged: QWord; // and when it was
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
    function SubmitFor(const Intent: TGraphIntent; Token: Int64): Int64;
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
    procedure Discard(var Reply: TGraphReply);
    function Turn(Lease: Int64): TTurn;
    procedure NoteBusy(Lease: Int64);
    procedure ObserveCost(Work: TWork; var Latest: TTurn; Elapsed: QWord; Completed: Boolean);
    function PassiveTurn(Session: TLspSession; const Intent: TGraphIntent; const Latest: TTurn): TPassiveDecision;
    function CostQuiet(Work: TWork; const Latest: TTurn): QWord;
    function Resting(Session: TLspSession; out Hold: TGraphHold): Boolean;
    procedure StopRequest(Work: TWork);
    function StalledDebt: Boolean;
    function Collect: Boolean;
    function Choose(out Session: TLspSession; out Hold: TGraphHold): TWork;
    procedure Start(Work: TWork; Session: TLspSession);
    procedure SetVisible(Value: Boolean);
    function GetStats: TGraphStats;
  protected
    // Virtual for isolated transport fixtures, which never qualify discovery.
    function DecidePassive(Session: TLspSession; const Intent: TGraphIntent; Cost: QWord; Slow: Boolean): TPassiveDecision; virtual;
    function Clock: QWord; virtual;
    function NewMeter: IGraphMeter; virtual;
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
    // Explicit user initiation only. Uses the same admission and debt fences.
    function BeginDeepBatch(Total: Integer): Int64;
    function SubmitDeep(Token: Int64; const Intent: TGraphIntent): Int64;
    procedure InterruptDeep;
    function DeepProgress: TAnalysisProgress;
    // Call only after the consumer has independently validated the semantic result.
    procedure ConfirmDeepVerified(Token, Ticket: Int64);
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

// Client-observed elapsed time is an admission signal, not server execution time.
function PassiveDecision(const Server, Method, Path, Params: String; DocumentBytes: Integer; Cost: QWord): TPassiveDecision;
begin
  // Hierarchy expansion and references can search the workspace. A small
  // answer does not bound their server execution.
  if (Method <> 'textDocument/documentSymbol') and
     (Method <> 'textDocument/prepareCallHierarchy') and
     (Method <> 'textDocument/definition') and
     (Method <> 'textDocument/typeDefinition') then Exit(pdDeepOnly);
  if not SameText(Server, 'clangd') and not SameText(Server, 'Pyright') then Exit(pdUnknownServer);
  // Bound request construction. This does not bound internal server work.
  if (Path = '') or (Length(Path) > 1024) or (Length(Params) > 4096) then Exit(pdWorkload);
  // Only a bounded current document is eligible. Unknown sizes remain gaps.
  if DocumentBytes <= 0 then Exit(pdWorkload);
  if SameText(Server, 'Pyright') then begin
    if (Method = 'textDocument/typeDefinition') or (DocumentBytes > 65536) then Exit(pdWorkload);
  end else if DocumentBytes > 262144 then Exit(pdWorkload);
  if Cost > 40 then Exit(pdSlow);
  Result := pdEligible;
end;


function QueryThreadCycleTime(Thread: THandle; out Cycles: QWord): LongBool; stdcall; external 'kernel32.dll';

var Retired: TList<TGraphDecoder>; // UI thread only

{ Reply text }

type
  TSpan = record At: PAnsiChar; Size: Integer end;
  // Where the kept items stand in the text.
  TReplyScan = record
    Items: array[0..GraphItemLimit - 1] of TSpan;
    Count, Seen, Skipped: Integer;
    Bytes: Int64;
    Error: TSpan;
  end;

// Reads the whole text, but takes no memory.
function ScanReply(Data: PAnsiChar; Size: Integer; out Scan: TReplyScan; Stop: PBoolean): Boolean;
var P, Last, First: PAnsiChar; Name: ShortString; Found: Boolean;

  procedure Keep(Item: PAnsiChar);
  var Size: Integer;
  begin
    Inc(Scan.Seen);
    Size := P - Item;
    if (Scan.Count >= GraphItemLimit) or (Scan.Bytes + Size > GraphRetainLimit) then
      Inc(Scan.Skipped)
    else begin
      Scan.Items[Scan.Count].At := Item;
      Scan.Items[Scan.Count].Size := Size;
      Inc(Scan.Count);
      Inc(Scan.Bytes, Size);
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
  Scan.Count := 0;
  Scan.Seen := 0;
  Scan.Skipped := 0;
  Scan.Bytes := 0;
  Scan.Error.At := nil;
  P := Data;
  Last := P + Size;
  Found := False;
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
      if Name = 'error' then begin
        Scan.Error.At := First;
        Scan.Error.Size := P - First;
      end;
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
  if (Scan.Error.At <> nil) and (Scan.Error.At^ = 'n') then Scan.Error.At := nil;
  Result := Found or (Scan.Error.At <> nil);
end;

// Copies what the scan found. False if the error is unreadable.
function KeepReply(const Scan: TReplyScan; Reply: TGraphReply): Boolean;
var I: Integer; V: TJSONData; Text: String;
begin
  Result := False;
  Reply.Seen := Scan.Seen;
  Reply.Skipped := Scan.Skipped;
  Reply.Bytes := Scan.Bytes;
  SetLength(Reply.Items, Scan.Count);
  for I := 0 to Scan.Count - 1 do SetString(Reply.Items[I], Scan.Items[I].At, Scan.Items[I].Size);
  if Scan.Error.At <> nil then begin
    Reply.Error := 'The server refused the request.';
    if Scan.Error.Size <= 64 * 1024 then begin
      SetString(Text, Scan.Error.At, Scan.Error.Size);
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
  end;
  Result := True;
end;

function SliceReply(Data: PAnsiChar; Size: Integer; Reply: TGraphReply; Stop: PBoolean): Boolean;
var Scan: TReplyScan;
begin
  Result := ScanReply(Data, Size, Scan, Stop) and KeepReply(Scan, Reply);
end;

{ Meter }

type
  TGraphMeter = class(TInterfacedObject, IGraphMeter)
  private
    FStored, FPeak: Int64;
  public
    function Reserve(Size: Integer): Boolean;
    procedure Release(Size: Integer);
    function Stored: Int64;
    function Peak: Int64;
  end;

function TGraphMeter.Reserve(Size: Integer): Boolean;
var Was, Top: Int64;
begin
  repeat
    Was := FStored;
    if Was + Size > GraphReservation then Exit(False);
  until InterlockedCompareExchange64(FStored, Was + Size, Was) = Was;
  repeat
    Top := FPeak;
  until (Was + Size <= Top) or (InterlockedCompareExchange64(FPeak, Was + Size, Top) = Top);
  Result := True;
end;

procedure TGraphMeter.Release(Size: Integer);
begin
  InterlockedExchangeAdd64(FStored, -Int64(Size));
end;

function TGraphMeter.Stored: Int64;
begin
  Result := FStored;
end;

function TGraphMeter.Peak: Int64;
begin
  Result := FPeak;
end;

{ Tray }

type
  // Text to decode for a lane, or a reply to free.
  // Reply text. Any other parcel is only freed.
  TJob = class(TGraphParcel)
    Id: Integer;
    Text: ILspText;
    Lane: TGraphLane;
    Hold: ILspSideLane;
  end;

  TGraphTray = class(TInterfacedObject, IGraphTray)
  private
    FMeter: IGraphMeter;
    FWake: THandle;
    FJobs: TGraphParcel; // latest first
    FStop: Boolean;
    function Take: TGraphParcel;
    procedure Drop(Parcel: TGraphParcel);
    procedure Read(Job: TJob);
    procedure Clear;
  public
    constructor Create(const Meter: IGraphMeter);
    destructor Destroy; override;
    procedure Push(Parcel: TGraphParcel);
    procedure Discard(Reply: TGraphReply);
    procedure Stop;
  end;

constructor TGraphTray.Create(const Meter: IGraphMeter);
begin
  inherited Create;
  FMeter := Meter;
  FWake := CreateEvent(nil, False, False, nil);
  if FWake = 0 then RaiseLastOSError;
end;

destructor TGraphTray.Destroy;
begin
  if FMeter <> nil then Clear;
  if FWake <> 0 then CloseHandle(FWake);
  inherited;
end;

procedure TGraphTray.Push(Parcel: TGraphParcel);
var Was: Pointer;
begin
  repeat
    Was := FJobs;
    Parcel.Next := TGraphParcel(Was);
  until System.InterlockedCompareExchange(Pointer(FJobs), Pointer(Parcel), Was) = Was;
  // Either this thread sees the stop, or the decoder sees the job when it ends.
  if FStop then Clear else SetEvent(FWake);
end;

// All jobs, the oldest first.
function TGraphTray.Take: TGraphParcel;
var Job, Next: TGraphParcel;
begin
  Result := nil;
  Job := TGraphParcel(System.InterlockedExchange(Pointer(FJobs), nil));
  while Job <> nil do begin
    Next := Job.Next;
    Job.Next := Result;
    Result := Job;
    Job := Next;
  end;
end;

// Frees it and gives back the room of its text.
procedure TGraphTray.Drop(Parcel: TGraphParcel);
var Size: Integer;
begin
  Size := 0;
  if (Parcel is TJob) and (TJob(Parcel).Text <> nil) then Size := TJob(Parcel).Text.Size;
  Parcel.Free;
  if Size > 0 then FMeter.Release(Size);
end;

procedure TGraphTray.Clear;
var Job, Next: TGraphParcel;
begin
  Job := Take;
  while Job <> nil do begin
    Next := Job.Next;
    Drop(Job);
    Job := Next;
  end;
end;

procedure TGraphTray.Discard(Reply: TGraphReply);
begin
  if Reply <> nil then Push(Reply);
end;

procedure TGraphTray.Stop;
begin
  FStop := True;
  SetEvent(FWake);
end;

{ TGraphLane }

function LaneWord(Id: Integer; State: TLaneState): Int64;
begin
  Result := Int64(Id) shl 8 or Ord(State);
end;

function WordState(Value: Int64): TLaneState;
begin
  Result := TLaneState(Value and $FF);
end;

constructor TGraphLane.Create(const Meter: IGraphMeter; const Tray: IGraphTray);
begin
  inherited Create;
  FMeter := Meter;
  FTray := Tray;
end;

destructor TGraphLane.Destroy;
begin
  Unhold(FHeldId);
  FReply.Free;
  inherited;
end;

function TGraphLane.Move(Id: Integer; Before, After: TLaneState): Boolean;
var Old: Int64;
begin
  Old := LaneWord(Id, Before);
  Result := InterlockedCompareExchange64(FWord, LaneWord(Id, After), Old) = Old;
end;

procedure TGraphLane.Unhold(Id: Integer);
begin
  if (FHeld = 0) or (Id <> FHeldId) then Exit;
  FMeter.Release(FHeld);
  FHeld := 0;
end;

procedure TGraphLane.Expect(Id: Integer);
var Was: Int64;
begin
  repeat
    Was := FWord;
    if WordState(Was) = lnDown then Exit;
    Abandon(Was shr 8);
    Was := FWord;
  until (WordState(Was) = lnIdle) and (InterlockedCompareExchange64(FWord, LaneWord(Id, lnWaiting), Was) = Was);
end;

procedure TGraphLane.Unsent(Id: Integer);
begin
  // After Preempt the request stays, because its state is the outcome.
  Move(Id, lnWaiting, lnIdle);
end;

// The ticket ends in the next tick. A reply that has already arrived counts.
procedure TGraphLane.Lost(Id: Integer);
begin
  Move(Id, lnWaiting, lnInvalid);
end;

function TGraphLane.Accept(Id, Size: Integer): Boolean;
begin
  // Also refuses a second reply to one request, and one nobody asked for.
  Result := Wanted(Id);
  if not Result then Exit;
  if Size > GraphReplyLimit then begin
    Move(Id, lnWaiting, lnOversized);
    Exit(False);
  end;
  if not FMeter.Reserve(Size) then begin
    Move(Id, lnWaiting, lnOverloaded);
    Exit(False);
  end;
  Unhold(FHeldId);
  FHeldId := Id;
  FHeld := Size;
end;

function TGraphLane.Wanted(Id: Integer): Boolean;
begin
  Result := FWord = LaneWord(Id, lnWaiting);
end;

procedure TGraphLane.Dropped(Id: Integer);
begin
  Unhold(Id);
end;

// Without memory only this request ends. The editor's messages come the same way.
procedure TGraphLane.Receive(Id: Integer; const Text: ILspText);
var Job: TJob;
begin
  Job := nil;
  try
    Job := TJob.Create;
  except
    on Exception do begin
      Unhold(Id);
      Move(Id, lnWaiting, lnOverloaded);
      Exit;
    end;
  end;
  Job.Id := Id;
  Job.Text := Text;
  Job.Lane := Self;
  Job.Hold := Self;
  if Move(Id, lnWaiting, lnDecoding) then begin
    FHeld := 0; // the decoder releases it
    FTray.Push(Job);
  end else begin
    Job.Free;
    Unhold(Id);
  end;
end;

procedure TGraphLane.Decoded(Id: Integer; Reply: TGraphReply);
begin
  // Nobody else touches FReply before the state is lnDone. One thread decodes for
  // the lane, one reply after the other.
  FReply := Reply;
  if Reply = nil then Move(Id, lnDecoding, lnInvalid)
  else if not Move(Id, lnDecoding, lnDone) then begin
    FReply := nil;
    Reply.Free;
  end;
end;

function TGraphLane.Preempt: TArray<Integer>;
var Id: Integer;
begin
  // A reply that has already arrived costs the server nothing more.
  Result := nil;
  Id := FWord shr 8;
  if Move(Id, lnWaiting, lnPreempted) then Result := [Id];
end;

procedure TGraphLane.Down;
var Reply: TGraphReply;
begin
  if WordState(InterlockedExchange64(FWord, LaneWord(0, lnDown))) <> lnDone then Exit;
  Reply := FReply;
  FReply := nil;
  FTray.Discard(Reply);
end;

function TGraphLane.Poll(Id: Integer; out State: TLaneState; out Reply: TGraphReply): Boolean;
var Now: Int64;
begin
  Reply := nil;
  Now := FWord;
  State := WordState(Now);
  if (Now shr 8 <> Id) or (State = lnIdle) then State := lnDown;
  if State = lnDown then Exit(True);
  Result := not (State in [lnWaiting, lnDecoding]);
  if not Result then Exit;
  // Only the UI thread changes a final state.
  if State = lnDone then begin
    Reply := FReply;
    FReply := nil;
  end;
  InterlockedExchange64(FWord, LaneWord(0, lnIdle));
end;

procedure TGraphLane.Abandon(Id: Integer);
var Was: Int64; Reply: TGraphReply;
begin
  repeat
    Was := FWord;
    if (Was shr 8 <> Id) or (WordState(Was) in [lnIdle, lnDown]) then Exit;
  until InterlockedCompareExchange64(FWord, LaneWord(0, lnIdle), Was) = Was;
  if WordState(Was) <> lnDone then Exit;
  Reply := FReply;
  FReply := nil;
  FTray.Discard(Reply);
end;

{ TGraphDecoder }

function SetThreadPriorityBoost(Thread: THandle; Disable: BOOL): BOOL; stdcall; external 'kernel32.dll';

constructor TGraphDecoder.Create(const Meter: IGraphMeter);
begin
  inherited Create(True);
  FTray := TGraphTray.Create(Meter);
  SetThreadPriorityBoost(Handle, True);
  Start;
end;

procedure TGraphDecoder.Retire;
begin
  FTray.Stop;
  Retired.Add(Self);
end;

// Decoder thread. Whatever fails, such as an allocation, only this reply is lost.
procedure TGraphTray.Read(Job: TJob);
var Reply: TGraphReply; Scan: TReplyScan; Good: Boolean;
begin
  Reply := nil;
  Good := False;
  try
    Reply := TGraphReply.Create;
    Good := ScanReply(Job.Text.Data, Job.Text.Size, Scan, @FStop) and KeepReply(Scan, Reply);
  except
    on Exception do Good := False;
  end;
  if not Good then FreeAndNil(Reply);
  FMeter.Release(Job.Text.Size);
  Job.Text := nil;
  Job.Lane.Decoded(Job.Id, Reply);
end;

procedure TGraphDecoder.Execute;
var Tray: TGraphTray; Job, Next: TGraphParcel;
begin
  Tray := FTray as TGraphTray;
  while not Tray.FStop do begin
    Job := Tray.Take;
    if Job = nil then WaitForSingleObject(Tray.FWake, INFINITE);
    while Job <> nil do begin
      Next := Job.Next;
      if (Job is TJob) and not Tray.FStop then Tray.Read(TJob(Job));
      Tray.Drop(Job);
      Job := Next;
    end;
  end;
  Tray.Clear;
end;

{ TGraphBroker }

constructor TGraphBroker.Create(Servers: TLspManager; Permit: TGraphPermit; WithTimer: Boolean);
begin
  inherited Create;
  ReapRetired;
  FAnalysis := TDeepAnalysisPolicy.Create;
  FServers := Servers;
  FPermit := Permit;
  FVisible := True;
  Limits.InFlight := 1;
  Limits.Queued := 32;
  Limits.StartsPerSecond := 4;
  Limits.Owed := 4;
  Limits.QuietMs := 500;
  Limits.RequestMs := 5000;
  Limits.BatchMs := 10000;
  // Pyright needs 250 ms. The rest is for a machine that is busy. Provisional.
  Limits.RestMs := 400;
  Limits.DiagnosticsMs := 3000;
  FWork := TList<TWork>.Create;
  FLanes := TDictionary<Int64, ILspSideLane>.Create;
  FTurns := TDictionary<Int64, TTurn>.Create;
  FStarts := TQueue<QWord>.Create;
  FMeter := NewMeter;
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
  FTurns.Free;
  FStarts.Free;
  FWork.Free;
  FAnalysis.Free;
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

function TGraphBroker.DecidePassive(Session: TLspSession; const Intent: TGraphIntent; Cost: QWord; Slow: Boolean): TPassiveDecision;
begin
  if Slow then Exit(pdSlow);
  Result := PassiveDecision(Session.ServerName, Intent.Method, Intent.Path, Intent.Params, Session.DocumentSnapshotBytes(Intent.Path), Cost);
end;

// A slow observation fences this method for five seconds. Once that period
// expires, admit one normally paced probe. The per-lease in-flight fence still
// applies, and another slow answer reinstates the fence.
function CostKind(const Method: String): TGraphBroker.TCostKind; forward;

function TGraphBroker.PassiveTurn(Session: TLspSession; const Intent: TGraphIntent; const Latest: TTurn): TPassiveDecision;
var Kind: TCostKind; Cost: QWord; Slow: Boolean;
begin
  Kind := CostKind(Intent.Method);
  Cost := Latest.CostMs[Kind];
  Slow := Kind in Latest.Expensive;
  if Slow and (Clock >= Latest.RetryAt[Kind]) then begin Cost := 0; Slow := False end;
  Result := DecidePassive(Session, Intent, Cost, Slow);
end;

function TGraphBroker.Clock: QWord;
begin
  Result := GetTickCount64;
end;

function TGraphBroker.NewMeter: IGraphMeter;
begin
  Result := TGraphMeter.Create;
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
var Alive: Boolean; Outer: PBoolean; Tray: IGraphTray;
begin
  FWork.Remove(Work);
  if Work.DeepToken <> 0 then begin
    FConfirmToken := 0; FConfirmTicket := 0;
    if (Reply <> nil) and (Outcome in [goAnswered, goEmpty]) then begin
      FConfirmToken := Work.DeepToken; FConfirmTicket := Work.Ticket;
    end;
    FAnalysis.Finished(Work.DeepToken, Work.Ticket, False, Work.Sent and
      not (Outcome in [goAnswered, goEmpty, goCapped, goError, goInvalid, goOversized]));
  end;
  Inc(FStats.Finished);
  Inc(FStats.Outcomes[Outcome]);
  if Work.Sent then NoteBusy(Work.Origin.Lease);
  if Reply <> nil then Tray := FDecoder.Tray; // the receiver may free the broker
  Guard(Alive, Outer);
  try
    if Assigned(Work.Intent.Receiver) then Work.Intent.Receiver(Work.Ticket, Outcome, Reply);
  finally
    if Reply <> nil then Tray.Discard(Reply);
    Work.Free;
    Unguard(Alive, Outer);
  end;
  Result := Alive;
end;

procedure TGraphBroker.Discard(var Reply: TGraphReply);
begin
  if Reply <> nil then FDecoder.Tray.Discard(Reply);
  Reply := nil;
end;

// While nothing has changed, the document is still bound to the session that it
// had, and only that session's connection can have ended. So a tick that finds
// nothing new needs neither the path nor the heap.
function TGraphBroker.Holder(Work: TWork): TLspSession;
begin
  if LspMutations = Work.Origin.Stamp then Exit(Leased(Work.Origin.Lease));
  Result := FServers.Find(Work.Intent.Path);
  if (Result <> nil) and ((Work.Origin.Lease = 0) or (Result.Lease <> Work.Origin.Lease)) then Result := nil;
end;

function TGraphBroker.Leased(Lease: Int64): TLspSession;
var I: Integer;
begin
  if Lease <> 0 then
    for I := 0 to FServers.Count - 1 do begin
      Result := FServers.Items[I];
      if Result.Lease = Lease then Exit;
    end;
  Result := nil;
end;

function TGraphBroker.Current(Work: TWork): Boolean;
begin
  // The stamp counts every change of any document's revision too.
  Result := (LspMutations = Work.Origin.Stamp) and (Leased(Work.Origin.Lease) <> nil);
end;



function TGraphBroker.Submit(const Intent: TGraphIntent): Int64;
begin
  if FDeepBatch <> 0 then Exit(0);
  Result := SubmitFor(Intent, 0);
end;

function TGraphBroker.SubmitDeep(Token: Int64; const Intent: TGraphIntent): Int64;
begin
  if (Token = 0) or (Token <> FDeepBatch) or not FAnalysis.Allows(Token) then Exit(0);
  // Foreground activity can arrive between timer ticks. Refuse the submission immediately.
  if (LspActivityGeneration <> FDeepActivity) or (Clock >= FBatchEnd) then begin
    InterruptDeep;
    Exit(0);
  end;
  Result := SubmitFor(Intent, Token);
end;

function TGraphBroker.SubmitFor(const Intent: TGraphIntent; Token: Int64): Int64;
var Work: TWork; Session: TLspSession; Permitted: Boolean; Latest: TTurn; Kind: TCostKind;
  {$IFDEF LAPIS_QUAL_TICKS}Began, Ended: Int64;{$ENDIF}
  procedure Doom(Why: TGraphOutcome);
  begin
    if Work.Doomed then Exit;
    Work.Doomed := True;
    Work.Verdict := Why;
  end;
begin
  {$IFDEF LAPIS_QUAL_TICKS}QueryPerformanceCounter(Began); try{$ENDIF}
  if FGone or (Clock >= FBatchEnd) then Exit(0);
  // Shared hard limits apply to explicit analysis as well as passive work.
  if (Length(Intent.Path) > 1024) or (Length(Intent.Params) > 65536) then Exit(0);
  for Work in FWork do
    if (Work.DeepToken = Token) and (Work.Intent.Method = Intent.Method) and (Work.Intent.Params = Intent.Params) and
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
  Work.DeepToken := Token;
  Work.Intent := Intent;
  Work.Origin.Stamp := LspMutations;
  if (Session = nil) or (Session.Lease = 0) then Doom(goUnavailable)
  else begin
    Work.Origin.Lease := Session.Lease;
    if (Intent.Origin.Lease <> 0) and ((Intent.Origin.Lease <> Work.Origin.Lease) or
       (Intent.Origin.Stamp <> Work.Origin.Stamp)) then Doom(goStale);
    if not Permitted or (Intent.Needs - Session.Features <> []) then
      Doom(goUnsupported);
    if not Work.Doomed and (Token = 0) then begin
      Latest := Turn(Session.Lease);
      Kind := CostKind(Intent.Method);
      if PassiveTurn(Session, Intent, Latest) <> pdEligible then Doom(goDeferred);
    end;
  end;
  FWork.Add(Work);
  if Work.DeepToken <> 0 then FAnalysis.Submitted(Work.DeepToken, Work.Ticket);
  if FTimer <> nil then FTimer.Enabled := True;
  Result := Work.Ticket;
  {$IFDEF LAPIS_QUAL_TICKS}
  finally
    QueryPerformanceCounter(Ended);
    Inc(FStats.SubmitWallTicks, QWord(Ended - Began));
  end;
  {$ENDIF}
end;

procedure TGraphBroker.BeginBatch(Starts: Integer);
var Alive: Boolean; Outer: PBoolean;
begin
  Guard(Alive, Outer);
  try
    FAnalysis.Interrupt;
    FDeepBatch := 0;
    CancelAll;
  finally
    Unguard(Alive, Outer);
    if Alive then begin
      FBatchLeft := Starts;
      FBatchEnd := Clock + QWord(Limits.BatchMs);
    end;
  end;
end;

// Hierarchy searches can touch many files. Keep their history separate from
// outlines and preparation, so a cheap request cannot erase an expensive one.
function CostKind(const Method: String): TGraphBroker.TCostKind;
begin
  if Method = 'textDocument/documentSymbol' then Result := ckOutline
  else if Method = 'textDocument/prepareCallHierarchy' then Result := ckPrepare
  else if Method = 'callHierarchy/incomingCalls' then Result := ckIncoming
  else if Method = 'callHierarchy/outgoingCalls' then Result := ckOutgoing
  else if Method = 'textDocument/definition' then Result := ckDefinition
  else if Method = 'textDocument/typeDefinition' then Result := ckTypeDefinition
  else Result := ckOther;
end;

procedure TGraphBroker.ObserveCost(Work: TWork; var Latest: TTurn; Elapsed: QWord; Completed: Boolean);
var Kind: TCostKind; Previous: QWord;
begin
  Kind := CostKind(Work.Intent.Method);
  if Elapsed > 40 then begin
    Include(Latest.Expensive, Kind);
    Latest.RetryAt[Kind] := Clock + 5000;
  end else if Kind in Latest.Expensive then begin
    if Completed then begin
      Exclude(Latest.Expensive, Kind);
      Latest.CostMs[Kind] := 0;
    end else Latest.RetryAt[Kind] := Clock + 5000;
  end;
  if Elapsed > 1000 then Elapsed := 1000;
  Previous := Latest.CostMs[Kind] * 3 div 4;
  if Elapsed < Previous then Elapsed := Previous;
  Latest.CostMs[Kind] := Elapsed;
end;

// A pause after recent input reduces the chance that expensive server work
// collides with a new editor command. It cannot preempt a request already sent.
function TGraphBroker.CostQuiet(Work: TWork; const Latest: TTurn): QWord;
var Kind: TCostKind; Cost: QWord;
begin
  Kind := CostKind(Work.Intent.Method);
  Cost := Latest.CostMs[Kind];
  Result := 2 * Cost;
  if Result < QWord(Limits.QuietMs) then Result := Limits.QuietMs;
end;

// The server may go on working, but its reply has nowhere to go any more.
function TGraphBroker.BeginDeepBatch(Total: Integer): Int64;
var Alive: Boolean; Outer: PBoolean;
begin
  Result := 0;
  if FGone or (Total < 1) or (Total > DeepAnalysisLimit) then Exit;
  Guard(Alive, Outer);
  try BeginBatch(Total) finally Unguard(Alive, Outer) end;
  if not Alive then Exit;
  FDeepActivity := LspActivityGeneration;
  Result := FAnalysis.BeginExplicit(Total);
  FDeepBatch := Result;
end;

function TGraphBroker.DeepProgress: TAnalysisProgress;
var I: Integer; Settled: Boolean;
begin
  Result := FAnalysis.Progress;
  if Result.ContentionPossible and (Result.Submitted = Result.Finished) then begin
    Settled := True;
    for I := 0 to FServers.Count - 1 do
      if FServers.Items[I].SideOwed <> 0 then begin Settled := False; Break end;
    if Settled then begin
      FAnalysis.DebtSettled;
      Result := FAnalysis.Progress;
    end;
  end;
end;

procedure TGraphBroker.ConfirmDeepVerified(Token, Ticket: Int64);
begin
  if (Token = FConfirmToken) and (Ticket = FConfirmTicket) and (Ticket <> 0) then begin
    FAnalysis.ConfirmVerified(Token, Ticket);
    FConfirmToken := 0; FConfirmTicket := 0;
  end;
end;

procedure TGraphBroker.InterruptDeep;
begin
  if (FDeepBatch = 0) or (FAnalysis.Progress.State <> asRunning) then Exit;
  FAnalysis.Interrupt;
  FBatchLeft := 0;
  CancelAll;
end;

procedure TGraphBroker.StopRequest(Work: TWork);
var Session: TLspSession; Latest: TTurn; Elapsed: QWord;
begin
  if not Work.Sent then Exit;
  Latest := Turn(Work.Origin.Lease);
  Elapsed := Clock - Latest.Started;
  if Elapsed > 1000 then Elapsed := 1000;
  ObserveCost(Work, Latest, Elapsed, False);
  Latest.ResumeAt := Clock + 2 * Elapsed;
  FTurns.AddOrSetValue(Work.Origin.Lease, Latest);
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
  InterruptDeep;
end;

function TGraphBroker.Waiting: Integer;
var I: Integer;
begin
  Result := 0;
  for I := 0 to FWork.Count - 1 do if not FWork[I].Sent then Inc(Result);
end;

function TGraphBroker.InFlight: Integer;
begin
  Result := FWork.Count - Waiting;
end;

procedure TGraphBroker.Timer(Sender: TObject);
begin
  Tick;
end;

// An abandoned frame may never receive a terminal reply. Keep its debt and
// suspend the lease even after the ticket has been delivered to its owner.
function TGraphBroker.StalledDebt: Boolean;
var S: TLspSession; Latest: TTurn; I: Integer;
begin
  Result := False;
  for I := 0 to FServers.Count - 1 do begin
    S := FServers.Items[I];
    if S.SideOwed = 0 then Continue;
    Latest := Turn(S.Lease);
    if Clock < Latest.Started + QWord(Limits.RequestMs) then Continue;
    Latest.Suspended := True;
    FTurns.AddOrSetValue(S.Lease, Latest);
    Result := True;
  end;
end;

// Ends whatever can end now. False if the broker is gone.
function TGraphBroker.Collect: Boolean;
var I: Integer; Work: TWork; State: TLaneState; Reply: TGraphReply; Outcome: TGraphOutcome; Now, Elapsed: QWord; Latest: TTurn; Stalled: Boolean;
begin
  Result := True;
  Now := Clock;
  Stalled := StalledDebt;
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
        Discard(Reply);
      end;
      if Reply <> nil then Reply.Origin := Work.Origin;
    end else if Leased(Work.Origin.Lease) = nil then Outcome := goDisconnected
    else if not Current(Work) then Outcome := goStale
    else if Turn(Work.Origin.Lease).Suspended then Outcome := goUnavailable
    else if not Work.Sent and Stalled then Outcome := goUnavailable
    else if Now >= FBatchEnd then Outcome := goTimedOut
    else if Work.Sent and (Now >= Work.Deadline) then Outcome := goTimedOut
    else begin
      Inc(I);
      Continue;
    end;
    // A delayed UI tick must not turn a reply beyond the budget into a pass.
    if Work.Sent and ((Now >= Work.Deadline) or (Now >= FBatchEnd)) and (Outcome <> goDisconnected) then begin
      Discard(Reply);
      Outcome := goTimedOut;
    end;
    if Work.Sent then begin
      Latest := Turn(Work.Origin.Lease);
      if (Outcome = goTimedOut) and (Leased(Work.Origin.Lease) <> nil) and
         (Leased(Work.Origin.Lease).SideOwed > 0) then Latest.Suspended := True
      else if Reply <> nil then begin
        Elapsed := Now - Latest.Started;
        if Elapsed > 1000 then Elapsed := 1000;
        // Slow answers earn a bounded rest. Timeouts suspend the lease.
        ObserveCost(Work, Latest, Elapsed, True);
        Latest.ResumeAt := Now + 2 * Elapsed;
      end;
      FTurns.AddOrSetValue(Work.Origin.Lease, Latest);
      if (Reply = nil) and (Outcome in [goTimedOut, goStale, goDisconnected, goPreempted]) then StopRequest(Work);
    end;
    State := lnWaiting;
    if Reply <> nil then State := lnDone;
    if not Finish(Work, Outcome, Reply) then Exit(False);
    // One reply for each turn of the UI thread. Other work comes first.
    if State = lnDone then Exit;
    I := 0; // the receiver may have changed the list
  end;
end;

function TGraphBroker.Turn(Lease: Int64): TTurn;
begin
  if not FTurns.TryGetValue(Lease, Result) then Result := Default(TTurn);
end;

procedure TGraphBroker.NoteBusy(Lease: Int64);
var Latest: TTurn;
begin
  Latest := Turn(Lease);
  Latest.Busy := Clock;
  FTurns.AddOrSetValue(Lease, Latest);
end;

// Whether this server must be left alone, so that diagnostics can come. The wait
// for those of a change is bounded, and after every request comes a rest in which
// the server gets on with them. So neither side can keep the other from its work.
function TGraphBroker.Resting(Session: TLspSession; out Hold: TGraphHold): Boolean;
var Latest: TTurn; Now: QWord;
begin
  Now := Clock;
  Latest := Turn(Session.Lease);
  Hold := ghResting;
  if Now < Latest.Busy + QWord(Limits.RestMs) then Exit(True);
  // A cancelled request still takes its turn at the server.
  if (Limits.RestMs > 0) and (Session.SideOwed > 0) and (Now < Latest.Started + QWord(Limits.RequestMs)) then begin
    NoteBusy(Session.Lease);
    Exit(True);
  end;
  Hold := ghDiagnostics;
  if LspMutations <> FStamp then begin
    FStamp := LspMutations;
    FChanged := LspActivity;
  end;
  Result := (Now < FChanged + QWord(Limits.DiagnosticsMs)) and (Session.Undiagnosed > 0);
end;

function TGraphBroker.Choose(out Session: TLspSession; out Hold: TGraphHold): TWork;
var Work: TWork; S, Other: TLspSession; Now: QWord; Served, Best: Int64; Busy, Clean: Boolean; I, K: Integer; Latest: TTurn; Kind: TCostKind;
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
  for I := 0 to FServers.Count - 1 do
    if FServers.Items[I].Pending > 0 then begin
      NoteBusy(FServers.Items[I].Lease);
      Hold := ghEditor;
      Exit;
    end;
  // A cancelled or abandoned request still occupies the server until settled.
  for I := 0 to FServers.Count - 1 do
    if FServers.Items[I].SideOwed > 0 then begin Hold := ghOwed; Exit end;
  Hold := ghIdle;
  Best := 0;
  for I := 0 to FWork.Count - 1 do begin
    Work := FWork[I];
    if Work.Sent or Work.Doomed then Continue;
    S := Holder(Work);
    if S = nil then Continue;
    Latest := Turn(S.Lease);
    // A previously queued request may have become expensive while waiting.
    // Finish it on the next collection pass, outside Choose and Hold.

    if (Work.DeepToken <> 0) and not FAnalysis.CanStart(Work.DeepToken) then Continue;
    if (Work.DeepToken = 0) and
       (PassiveTurn(S, Work.Intent, Latest) <> pdEligible) then begin
      Work.Doomed := True; Work.Verdict := goDeferred; Continue;
    end;
    if Latest.Suspended then begin Hold := ghSuspended; Continue end;
    if Now < Latest.ResumeAt then begin Hold := ghResting; Continue end;
    Busy := False;
    for K := 0 to FWork.Count - 1 do Busy := Busy or (FWork[K].Sent and (FWork[K].Origin.Lease = S.Lease));
    if Busy then begin Hold := ghInFlight; Continue end;
    if S.NeedsPauses then begin
      if (Now < LspActivity + CostQuiet(Work, Latest)) or
         (Now < FInput + CostQuiet(Work, Latest)) then begin Hold := ghResting; Continue end;
      if Resting(S, Hold) then Continue;
    end;
    if S.SideOwed >= Limits.Owed then begin Hold := ghOwed; Continue end;
    // A header can be open in another root, so every server of the language
    // must have seen every buffer. The broker waits; it never sends them.
    Clean := S.Quiet;
    for K := 0 to FServers.Count - 1 do begin
      Other := FServers.Items[K];
      if Clean and (Other.ClassType = S.ClassType) then Clean := Other.Synchronized;
    end;
    if not Clean then begin Hold := ghUnsynchronized; Continue end;
    Served := Turn(S.Lease).Served;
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
var Lane: ILspSideLane; Now: QWord; Lease: Int64; Latest: TTurn;
begin
  Now := Clock;
  Dec(FBatchLeft);
  FStarts.Enqueue(Now);
  Inc(FServedCount);
  Latest := Turn(Session.Lease);
  Latest.Served := FServedCount;
  Latest.Started := Now;
  FTurns.AddOrSetValue(Session.Lease, Latest);
  if FDecoder = nil then FDecoder := TGraphDecoder.Create(FMeter);
  if not FLanes.TryGetValue(Session.Lease, Lane) then begin
    // Forget connections that have ended.
    for Lease in FLanes.Keys.ToArray do
      if Leased(Lease) = nil then begin
        FLanes[Lease].Down;
        FLanes.Remove(Lease);
      end;
    for Lease in FTurns.Keys.ToArray do
      if Leased(Lease) = nil then FTurns.Remove(Lease);
    Lane := TGraphLane.Create(FMeter, FDecoder.Tray);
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
    if (FDeepBatch <> 0) and (FAnalysis.Progress.State = asRunning) and
       ((LspActivityGeneration <> FDeepActivity) or (Clock >= FBatchEnd)) then InterruptDeep;
    if Alive then Collect;
    if Alive and (FDeepBatch <> 0) and (FAnalysis.Progress.State = asRunning) and
       (LspActivityGeneration <> FDeepActivity) then InterruptDeep;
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
  {$IFDEF LAPIS_QUAL_TICKS}Inc(FStats.TickWallTicks, QWord(Ended - Began));{$ENDIF}
  Ended := (Ended - Began) * 1000000 div Rate;
  if Ended > FStats.LongestTickUs then FStats.LongestTickUs := Ended;
  QueryThreadCycleTime(GetCurrentThread, Now);
  {$IFDEF LAPIS_QUAL_TICKS}Inc(FStats.TickThreadCycles, Now - Used);{$ENDIF}
  if Now - Used > FStats.BusiestTick then FStats.BusiestTick := Now - Used;
end;

initialization
  Retired := TList<TGraphDecoder>.Create;
finalization
  TGraphBroker.WaitForShutdown;
  Retired.Free;
end.
