{
    This file is part of Lapis++ (a fork of Embarcadero Dev-C++).

    Lapis++ is free software; you can redistribute it and/or modify
    it under the terms of the GNU General Public License as published by
    the Free Software Foundation; either version 2 of the License, or
    (at your option) any later version.

    Lapis++ is distributed in the hope that it will be useful,
    but WITHOUT ANY WARRANTY; without even the implied warranty of
    MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
    GNU General Public License for more details.
}

{ A Language Server Protocol client over a child process's stdin/stdout (JSON-RPC 2.0 with
  Content-Length framing). Nothing here touches the network.

  Threads: a reader thread parses incoming messages; a writer thread sends queued messages, so the
  UI never blocks on a pipe. Incoming messages are handed to the UI thread with TThread.Queue and
  dispatched there; public methods run on the UI thread except isolated Launch.

  FPC: every queue has a limit. The reader stops reading while too much waits for the UI thread,
  edits are held back while too much waits for the server (see Congested), and replies to graph
  requests go to an ILspSideLane, unparsed, without entering the queue the editor's replies use.

  Set the environment variable LAPIS_LSP_LOG to a file name to log every message (for tests). }

unit LspClient;
{$IFDEF FPC}{$mode delphi}{$H+}{$ENDIF}

interface

uses
  Windows, SysUtils, Classes,
  {$IFDEF FPC}fpjson, FpcJsonAccess, SyncObjs, Generics.Collections, LspOutbox, LspFrames, LspLocations;
  {$ELSE}System.JSON, System.SyncObjs, System.Generics.Collections;{$ENDIF}

type
  // Params belongs to the client and is freed after the call
  TLspNotificationEvent = procedure(const Method: String; Params: TJSONValue) of object;
  // Result is nil on error; it is freed after the call
  {$IFDEF FPC}
  // Return a newly allocated result, or nil with a JSON-RPC error code.
  TLspRequestHandler = function(const Method: String; Params: TJSONValue;
    out ErrorCode: Integer): TJSONValue of object;
  TLspResponseProc = procedure(Result: TJSONValue; const Error: String) of object;

  // Receives the replies to requests sent with SideRequest. The client holds
  // a reference until its reader thread has ended.
  ILspSideLane = interface
    ['{6E0C9B0B-5C1C-4F0E-9B5E-0E3C2B4D7A11}']
    // Reader thread. Accept decides from the ID and the size whether to store
    // a reply, Wanted whether to go on storing it. Every reply then ends in
    // exactly one Receive or Dropped. An empty text: the reply cannot be used.
    // Accept can come twice for one reply, if there was no memory for it.
    function Accept(Id, Size: Integer): Boolean;
    function Wanted(Id: Integer): Boolean;
    procedure Receive(Id: Integer; const Text: ILspText);
    procedure Dropped(Id: Integer);
    // UI thread. Expect comes before the request is queued. Unsent takes back
    // a request that never reached the pipe.
    procedure Expect(Id: Integer);
    procedure Unsent(Id: Integer);
    // The editor needs the server. Abandons all requests, returns those to cancel.
    function Preempt: TArray<Integer>;
    // The connection is over. No reply comes after this.
    procedure Down;
  end;

  // Optional for a lane. UI thread: the reply to this request cannot be found,
  // so the request must end now. If the reply still comes, it is dropped.
  ILspSideLoss = interface
    ['{0B5F2C9E-7D0A-4C53-9C0B-6B1D9B6E2F47}']
    procedure Lost(Id: Integer);
  end;

  // System.PInteger points to 16 bits in FPC, too few for a request ID.
  PLspId = ^Integer;

  // Highest and current sizes of everything the connection stores.
  TLspLoad = record
    InboxBytes, InboxPeak: Int64; // text of messages parsed but not dispatched
    InboxCost, InboxCostPeak: Int64; // estimated memory of those messages once parsed
    InboxCount, InboxMost: Integer;
    FramePeak: Integer; // one incomplete message
    OutBytes, OutPeak, SideOutPeak: Int64;
    Waits: Integer; // times the reader waited for the UI thread
    Late: Integer; // messages delivered by a timer, because something else had waited
    Rejected: Integer; // malformed headers, unusable or oversized bodies
    Skipped: Int64; // bytes read and dropped
  end;

  // For measurements only. Runs on the thread that does the work.
  TLspStage = (lsQueued, lsWritten, lsFrame, lsParsed, lsDispatch, lsHandled, lsFreed);
  TLspProbe = procedure(Stage: TLspStage; Id: Integer; Bytes: Int64);
  // For tests only: a thread is in the middle of one of these steps.
  TLspSideStep = (ssLane, ssSettle, ssLastOwed);
  {$ELSE}
  TLspResponseProc = reference to procedure(Result: TJSONValue; const Error: String);
  TLspOutbox = TThreadedQueue<TBytes>;
  {$ENDIF}

  {$IFDEF FPC}
const
  // How many graph requests one server may owe a reply. The broker stops at a few.
  // With all taken, as by a server that never answers, the next request is refused
  // until an answer comes or the server restarts.
  LspSideSlots = 64;

type
  // What the server's processes had used in all: time in 100 ns, bytes read and written.
  TLspUse = record Used, Moved: Int64 end;
  {$ENDIF}

  TLspClient = class
  private
    fProcess: TProcessInformation;
    fStdinWrite: THandle;
    fStdoutRead: THandle;
    fReader: TThread;
    fWriter: TThread;
    fOutQueue: TLspOutbox;
    fNextId: integer;
    fPending: TDictionary<integer, TLspResponseProc>;
    {$IFDEF FPC}fReplyOwners: TObjectDictionary<Integer, TObject>;{$ENDIF}
    fRunning: boolean;
    {$IFDEF FPC}
    fClosing, fMarked: Boolean; // closing has begun; the writer's stop marker is queued
    fGaveUp: Boolean; // a thread outlasted LspStopLimit
    fOverflow: Boolean; // the connection failed: nothing more is sent, OnExit follows
    fExitReason: String;
    fWatching: Boolean; // Poll is due until it returns False
    fPolled: QWord;
    fSeen: Int64; // bytes written at the last poll
    fQuiet, fLost: QWord; // ms in which the server took none of the waiting input, now and in all
    fStuck: QWord; // ms of these in which nothing else came from it and it did not work either
    fRested: QWord; // ms since it last showed any sign of life
    fStarved: Boolean; // ended because of fStuck
    fJob: THandle; // the server and what it starts, 0 if there is none. Only measured
    fHeard: Int64; // bytes received at the last poll
    fUse: TLspUse;
    fEnded: Boolean; // the first process ended with 0 and something else has its pipes
    // When a message was sent to a job whose first process had ended: bytes the job had
    // read, or -1, and bytes received from it.
    fUnread, fUnheard: Int64;
    fEnding: QWord; // ms since the connection failed
    fOnBusy: TNotifyEvent;
    // Nobody waits for anybody here: Windows can suspend the reader at any point, and
    // the UI thread comes by with every key. Only the UI thread changes fSideLane, and
    // fKeptLanes, which it alone uses, holds every lane that ever was in it. So the
    // reader never finds one that has been freed. A client gets few of them.
    fSideLane: Pointer;
    fKeptLanes: TArray<ILspSideLane>;
    fNextSideId: Integer;
    // Graph requests the server has not answered yet: twice the ID, plus 1 once it was
    // told to stop. 0 is free. Only the UI thread fills a slot, either thread frees it.
    fOwed: array[0..LspSideSlots - 1] of Int64;
    fHurryTo: Integer; // see HurrySide. Written by the UI thread, read by the reader
    fHurry: TEvent; // set while an editor request waits for its answer
    // Editor requests the server has not answered yet, cancelled ones included, by
    // their order in the outbox.
    fSent: TDictionary<Integer, Int64>;
    // A reply was lost. It belongs to one of the requests up to these.
    fSuspectTo: Int64;
    fSuspectSide: Integer;
    fLosses: Integer; // of them, how many surely got no other reply
    fLossWhy: String;
    fLossTimer: PtrUInt; // of Windows, because this unit is used without a GUI too
    fLossTick, fLossAge, fLossQuiet: QWord; // ms since the first loss, and since the server did anything
    fLossHeard: Int64;
    fLossUse: TLspUse;
    {$ENDIF}
    {$IFDEF FPC}fOnRequest: TLspRequestHandler;{$ENDIF}
    {$IFDEF FPC}
    // Set when a callback of FailPending frees the client.
    fGone: PBoolean;
    fHandshake: Integer;
    fPlaces: TLspLocationIds; // requests answered with a TLspLocationList
    {$ENDIF}
    fOnNotification: TLspNotificationEvent;
    fOnExit: TNotifyEvent;
    {$IFDEF FPC}
    procedure ShutdownReply(Value: TJSONValue; const Error: String);
    {$ENDIF}
    {$IFDEF FPC}
    function GetLane: ILspSideLane;
    procedure SetLane(const Value: ILspSideLane);
    procedure Settle(RequestId: Integer);
    procedure Unpend(RequestId: Integer);
    procedure DropLane;
    // The highest ID up to this one that is still owed, 0 if there is none. Any thread.
    function LastOwed(UpTo: Integer): Integer;
    // A reply arrived that nobody can be matched with. Graph requests up to this
    // ID stop being owed; their late replies are dropped. The lane may raise, pump
    // messages or free this client: every request ends, and the first exception is
    // raised again after the last.
    procedure DropOwed(UpTo: Integer);
    // True: the request was still queued and is never written. Otherwise the server
    // is told to stop, but only once.
    function TakeBack(RequestId: Integer): Boolean;
    // Sends the requests that waited for an abandoned one, oldest first.
    procedure SendWaiting;
    {$ENDIF}
    procedure Send(Msg: TJSONObject{$IFDEF FPC}; Id: Integer = 0{$ENDIF}); // takes ownership
    procedure DispatchMessage(Msg: TJSONValue); // UI thread
    {$IFDEF FPC}
    // Whether a request ever had this number. Any thread.
    function Given(Id: Integer): Boolean;
    // UI thread, all of these. Call Answered for every reply before its receiver.
    procedure Answered(Id: Integer);
    // Somebody's reply was lost, one of the requests up to these. Sure: nobody else
    // can be meant. The request ends with an error as soon as it is the only one
    // left. Until then the others can still be answered, for as long as the server
    // does anything at all.
    procedure ReplyLost(const UpTo: Int64; SideUpTo: Integer; Sure: Boolean; const Why: String);
    function Suspects: Integer;
    procedure LossTick;
    procedure StopLossTimer;
    procedure ForgetLoss;
    procedure FailSuspects;
    procedure FailPending(const UpTo: Int64; SideUpTo: Integer; const Why: String);
    {$ENDIF}
    procedure ReaderDone; // UI thread
    {$IFDEF FPC}
    procedure WriterDone; // UI thread
    procedure ServerEnded; // UI thread
    // Ends the process. OnExit follows when the replies it still sent are read.
    procedure Fail(const Reason: String);
    procedure Watch(Sender: TObject);
    function Received: Int64;
    // What the server's processes used in all: time in 100 ns, bytes of any input and output.
    procedure Measure(out Used, Moved, Taken: Int64);
    // Whether they worked since the last call for Last, Elapsed ms ago.
    function Worked(var Last: TLspUse; Elapsed: QWord): Boolean;
    // The first process has ended and nothing that it left behind reads our input.
    function Orphaned: Boolean;
    function EndThreads: Boolean;
    {$ENDIF}
    procedure CloseHandles;
  public
    constructor Create;
    destructor Destroy; override;
    {$IFDEF FPC}procedure FreeInstance; override;{$ENDIF}
    // Starts Exe with CommandLineArgs (already quoted as needed). Returns false with Error on failure.
    function Start(const Exe, CommandLineArgs, WorkDir: String; out Error: String): boolean;
    {$IFDEF FPC}
    // A launch worker owns a new client exclusively until BeginIO on the UI thread.
    function Launch(const Exe, CommandLineArgs, WorkDir: String; out Error: String): Boolean;
    procedure BeginIO;
    procedure BeginClose;
    function ReadyToFree(Force: Boolean): Boolean;
    // UI thread. Call it every LspPollMs from OnBusy on until it returns False.
    // It notices a server that takes no input, or that ended while another
    // process holds its pipes. Nothing is due while nothing waits. A server
    // that sends anything or works is only slow: it is reported, never ended.
    // Requests end if it has read all and then does nothing at all for LspStallLimit.
    function Poll: Boolean;
    {$ENDIF}
    // Polite shutdown (shutdown request + exit notification), then terminates the process if it is
    // still running after TimeoutMs. Safe to call more than once.
    {$IFDEF FPC}
    // Never waits longer than TimeoutMs and LspStopLimit.
    {$ENDIF}
    procedure Stop(TimeoutMs: Cardinal = 2000);
    procedure Notify(const Method: String; Params: TJSONValue); // takes ownership of Params
    // Takes Params and (FPC) Owner, even when offline. Zero means not sent.
    {$IFDEF FPC}
    // Places: OnResponse accepts a TLspLocationList in place of an array of
    // locations. It still gets the array if the reply is unusual.
    {$ENDIF}
    function Request(const Method: String; Params: TJSONValue; const OnResponse: TLspResponseProc
      {$IFDEF FPC}; Owner: TObject = nil; NoCancel: Boolean = False; Places: Boolean = False{$ENDIF}): Integer;
    // Removes the callback immediately, even if the server ignores cancellation.
    procedure Cancel(RequestId: Integer);
    {$IFDEF FPC}
    // NoCancel requests are for methods the server cannot cancel safely. Only one
    // per method is with the server; the next waits here. Cancel takes a waiting
    // one back. One already sent is abandoned: its receiver is freed at once, and
    // it stays pending until its late answer or DropAbandoned.
    function Waiting(RequestId: Integer): Boolean;
    // Forgets requests abandoned for LspGiveUpLimit, so that a lost answer blocks
    // nothing for good. Returns the ms until the next one is due, 0 if there is none.
    function DropAbandoned: Cardinal;
    // A graph request. Params is JSON text, sent as it is. Zero means refused:
    // offline, no lane, a frame over LspSideFrame, or too many of them waiting or owed.
    function SideRequest(const Method, Params: String): Integer;
    // Takes the request back if it is still queued, else asks the server to stop.
    procedure SideCancel(RequestId: Integer);
    // Cancels all graph requests before the editor's next message.
    procedure PreemptSide;
    // The editor has sent a document, and the server's diagnostics may come behind
    // graph replies. Those asked for until now are read without pauses.
    procedure HurrySide;
    // Too much waits for the server: hold back edits and refuse requests.
    function Congested: Boolean;
    // Never waits. It can be False by chance, so ask again.
    function OutboxIdle: Boolean;
    // Input waits, and the server has taken none of it for LspStallNotice.
    function Stalled: Boolean;
    // While stalled: all input was read, but the server has ended and only something
    // that it left behind could still answer.
    function Deserted: Boolean;
    // While stalled: the server has worked or sent something since.
    function Working: Boolean;
    // Editor requests without an answer.
    function PendingCount: Integer;
    // Graph requests the server still owes a reply, cancelled ones included.
    function SideOwed: Integer;
    function OwedIds: TArray<Integer>;
    function Load: TLspLoad;
    procedure BeforeDestruction; override;
    property SideLane: ILspSideLane read GetLane write SetLane;
    // The request that a lost reply does not end, since servers may write anything
    // before they answer it. Its sender has a time limit.
    property Handshake: Integer read fHandshake write fHandshake;
    // Why the connection ended, if the client knows. Valid in OnExit.
    property ExitReason: String read fExitReason;
    // The connection failed and OnExit is about to come.
    property Failing: Boolean read fOverflow;
    // How long, in all, input waited and the server took none of it, in ms.
    property LostTime: QWord read fLost;
    // The connection ended because the server also did nothing else for LspStallLimit.
    property Starved: Boolean read fStarved;
    property OnBusy: TNotifyEvent read fOnBusy write fOnBusy;
    {$ENDIF}
    property Running: boolean read fRunning;
    // Zero before launch and after teardown. Diagnostics and tests only.
    property ProcessId: DWORD read fProcess.dwProcessId;
    {$IFDEF FPC}property OnRequest: TLspRequestHandler read fOnRequest write fOnRequest;{$ENDIF}
    property OnNotification: TLspNotificationEvent read fOnNotification write fOnNotification;
    property OnExit: TNotifyEvent read fOnExit write fOnExit;
  end;

// file:///C:/a%20b/c.cpp <-> C:\a b\c.cpp
function PathToUri(const Path: String): String;
function UriToPath(const Uri: String): String;

{$IFDEF FPC}
const
  // Text of parsed messages that may wait for the UI thread, and their number.
  LspInboxBytes = 8 * 1024 * 1024;
  LspInboxCount = 1024;
  // Deliveries without a break, of all clients together. After so many ms, but not
  // before so many messages, the UI thread looks whether input or painting waits.
  // After LspTurnMost ms it takes a break anyway.
  LspTurnTime = 12;
  LspTurnLeast = 32;
  LspTurnMost = 50;
  // The break in ms. While something else always waits it is as long as the turn, up to
  // LspTurnTime, so both get half of the time. Otherwise it only lets the message loop
  // come to its end.
  LspBreakLeast = 2;
  // Deliveries can cause painting that outlasts every break, and then the message loop
  // never comes to its end: ProcessMessages does not return, and no timer runs. So after
  // so many ms one break lasts until nothing waits, but no longer than LspTurnMost. If
  // something waits even then, it is not ours, and the next one comes much later.
  LspRestEvery = 100;
  LspRestSeldom = 1000;
  LspIdleLeast = 50; // us between two messages that is not just the way to the next
  // Estimated memory of the same messages. Lists of small objects take 15 to 30
  // times their text, so this limit usually comes first, at 2 to 4 MiB of text.
  LspInboxCost = 64 * 1024 * 1024;
  // The same for one message. A larger one is refused before it is parsed. This
  // leaves room for about 150,000 locations, far more than any list can show.
  LspMessageCost = 512 * 1024 * 1024;
  // While the server owes a graph reply, a longer body must name its owner within
  // the first LspLastPeek bytes. The graph takes no longer reply either.
  LspUnknownLimit = 8 * 1024 * 1024;
  // The reader pauses while it takes in a graph reply, 1 to 16 ms each time. At least
  // this much is read before a pause, and a reply of any size gets at most this many.
  SidePortion = 128 * 1024;
  SidePauses = 32;
  // The same for text that is only read and dropped, such as a cancelled reply.
  SideDropPortion = 1024 * 1024;
  SideDropPauses = 8;

var
  LspProbe: TLspProbe = nil;
  LspSideProbe: procedure(Step: TLspSideStep) = nil;
  // A server that takes none of the waiting input for this long is reported. One that
  // also sends nothing and does not work for the second time is ended and restarted.
  // Variables only so that tests need not wait.
  LspStallNotice: Cardinal = 10000;
  LspStallLimit: Cardinal = 120000;
  // How long an abandoned request may hold back the next one of its method.
  LspGiveUpLimit: Cardinal = 60000;
  // After a lost reply: how long the server must have sent nothing and done nothing
  // before nobody can expect an answer any more.
  LspLossQuiet: Cardinal = 1000;
  // The timer that ends a break if WakeLoop does not. Windows has no shorter one. 0
  // stands for a Windows without a free timer, for tests.
  LspLateMs: Cardinal = 10;
  LspWakeOff: Boolean = False; // for tests: as if Windows gave no thread for WakeLoop

const
  // Longest wait for a killed process and the two threads, in ms. Stop takes at
  // most this and its own timeout.
  LspStopLimit = 5000;

// Time between two calls of TLspClient.Poll.
function LspPollMs: Cardinal;

// When the editor last asked a server for something or changed a document.
function LspActivity: QWord;
function LspActivityGeneration: Int64;
procedure NoteLspActivity;
{$ENDIF}

implementation

{$IFDEF FPC}
var
  ActivityGeneration: Int64;
  LastActivity: QWord;
  Connected: Integer; // clients whose threads may still run. UI thread

function LspActivity: QWord;
begin
  Result := LastActivity;
end;

function LspActivityGeneration: Int64;
begin
  Result := InterlockedExchangeAdd64(ActivityGeneration, 0);
end;

procedure NoteLspActivity;
begin
  LastActivity := GetTickCount64;
  InterlockedIncrement64(ActivityGeneration);
end;

function LspPollMs: Cardinal;
begin
  Result := LspStallNotice div 4; // for tests with short limits
  if Result > 1000 then Result := 1000;
  if Result < 10 then Result := 10;
end;
{$ENDIF}

var
  LogLock: TCriticalSection;
  LogFile: String;

procedure LogMessage(const Direction, Text: String);
var
  {$IFDEF FPC}S: TFileStream;
  Row: String;{$ELSE}S: TStreamWriter;{$ENDIF}
begin
  if LogFile = '' then
    Exit;
  LogLock.Enter;
  try
    try
      {$IFDEF FPC}
      if FileExists(LogFile) then S := TFileStream.Create(LogFile, fmOpenWrite or fmShareDenyNone)
      else S := TFileStream.Create(LogFile, fmCreate);
      try
        S.Seek(0, soEnd);
        Row := FormatDateTime('hh:nn:ss.zzz', Now) + ' ' + Direction + ' ' + Text + LineEnding;
        S.WriteBuffer(Row[1], Length(Row));
      {$ELSE}
      S := TStreamWriter.Create(LogFile, True, TEncoding.UTF8);
      try
        S.WriteLine(FormatDateTime('hh:nn:ss.zzz', Now) + ' ' + Direction + ' ' + Text);
      {$ENDIF}
      finally
        S.Free;
      end;
    except
      // logging must never break the client
    end;
  finally
    LogLock.Leave;
  end;
end;

function PathToUri(const Path: String): String;
const
  Unreserved = ['A'..'Z', 'a'..'z', '0'..'9', '-', '.', '_', '~', '/', ':'];
var
  Bytes: TBytes;
  B: Byte;
  P: String;
begin
  P := StringReplace(ExpandFileName(Path), '\', '/', [rfReplaceAll]);
  {$IFDEF FPC}Bytes := BytesOf(P);{$ELSE}Bytes := TEncoding.UTF8.GetBytes(P);{$ENDIF}
  Result := 'file:///';
  for B in Bytes do
    if (B < 128) and CharInSet(Char(B), Unreserved) then
      Result := Result + Char(B)
    else
      Result := Result + '%' + IntToHex(B, 2);
end;

function UriToPath(const Uri: String): String;
var
  S: String;
  Bytes: TBytes;
  I, N: integer;
begin
  S := Uri;
  if SameText(Copy(S, 1, 8), 'file:///') then
    Delete(S, 1, 8)
  else if SameText(Copy(S, 1, 7), 'file://') then
    Delete(S, 1, 7);
  // percent-decode as UTF-8
  SetLength(Bytes, Length(S) * 3);
  N := 0;
  I := 1;
  while I <= Length(S) do begin
    if (S[I] = '%') and (I + 2 <= Length(S))
      {$IFDEF FPC}
      // Anything else stands for itself. An exception here would leave a command without an answer.
      and (S[I + 1] in ['0'..'9', 'A'..'F', 'a'..'f']) and (S[I + 2] in ['0'..'9', 'A'..'F', 'a'..'f'])
      {$ENDIF} then begin
      Bytes[N] := StrToInt('$' + Copy(S, I + 1, 2));
      Inc(N);
      Inc(I, 3);
    end else begin
      // ASCII expected in URIs; encode anything else as UTF-8 to be safe
      {$IFDEF FPC}
      Bytes[N] := Ord(S[I]);
      Inc(N);
      {$ELSE}
      var Chunk := TEncoding.UTF8.GetBytes(String(S[I]));
      Move(Chunk[0], Bytes[N], Length(Chunk));
      Inc(N, Length(Chunk));
      {$ENDIF}
      Inc(I);
    end;
  end;
  {$IFDEF FPC}
  SetLength(Result, N);
  if N > 0 then Move(Bytes[0], Result[1], N);
  {$ELSE}
  Result := TEncoding.UTF8.GetString(Bytes, 0, N);
  {$ENDIF}
  Result := StringReplace(Result, '/', '\', [rfReplaceAll]);
end;

type
  {$IFDEF FPC}
  // A message, an answer to a request of the server that could not be read, or
  // the news that a reply was lost, in the order in which they arrived. The last two
  // stand for calls of FailSuspects and ReaderDone, which must not overtake these.
  TInboxKind = (ikMessage, ikAnswer, ikLost, ikSuspects, ikDone);
  TInboxItem = record
    Kind: TInboxKind;
    Value: TJSONValue;
    Bytes, Id: Integer;
    Order: Int64; // ikLost: the last requests that may be meant
    SideId: Integer;
    Sure: Boolean;
    Cost: Int64;
    Why: String;
  end;

  TClientFramer = class(TLspFramer)
  private
    fReader: TThread;
    fLane: ILspSideLane;
    // Of the current body: the ID, 0 if unknown or not a reply. fKnown and fCall
    // (it has a method) say what its first bytes proved, fBad that they are no JSON.
    fId: Integer;
    fKnown, fCall, fBad: Boolean;
    fLastOrder: Int64; // sent before the body began
    fLastSide: Integer; // the same for the graph, 0 if it waits for nothing
  protected
    procedure Started; override;
    function Route(P: PAnsiChar; Have, Need: Integer): TFrameRoute; override;
    function Wanted: Boolean; override;
    function Keep: Boolean; override;
    function Apart: Boolean; override;
    procedure Frame(var Body: String); override;
    procedure ApartFrame(var Text: ILspText); override;
    procedure Take(var Body: String; var Text: ILspText); // one of them
    procedure SideFrame(const Text: ILspText); override;
    procedure Skipped(Size: Integer); override;
    procedure Malformed; override;
    procedure TooLong; override;
    procedure Refuse(const Why: String; Size: Integer; Trust: Boolean = True);
    procedure Lose(Sure: Boolean; const Why: String);
    procedure NoteSent;
    procedure SpoilSide(Id, Size: Integer);
  public
    destructor Destroy; override;
  end;
  {$ENDIF}

  TReaderThread = class(TThread)
  private
    fClient: TLspClient;
    fHandle: THandle;
    {$IFDEF FPC}
    fLock: TCriticalSection;
    fRoom: TEvent; // set when a message leaves the inbox, and for good by Close
    fInbox: TQueue<TInboxItem>;
    fLoad: TLspLoad;
    fClosed: Boolean;
    fReceived: Int64; // bytes read from the pipe
    // While this is set LateTimer delivers whatever is in the inbox. Otherwise a call
    // of Deliver is queued for each message there. There can be more calls than that.
    fTimed: Boolean;
    fSealed: Boolean; // the inbox takes no more, but is still delivered
    fLate: Boolean; // is in LateReaders. UI thread, like all of these
    procedure Deliver;
    procedure DeliverNext;
    // One message, from LateTimer. False if there is none, and then it is not late.
    function DeliverLate: Boolean;
    // Leaves the inbox to LateTimer. False if there is no timer.
    function GoLate: Boolean;
    procedure Requeue;
    procedure LeaveLate;
    procedure Post(const Item: TInboxItem);
    // For what must come after everything received so far. Any thread, never waits.
    procedure PostLast(Kind: TInboxKind);
    // Waits until the inbox can take a message. False if the connection is closing.
    function Admit(Bytes: Integer; Cost: Int64): Boolean;
    // Ends any wait for the UI thread. What is in the inbox still comes. UI thread.
    procedure Seal;
    // Ends any wait for the UI thread. Later messages are dropped. UI thread.
    procedure Close;
    function Load: TLspLoad;
  public
    constructor Create(Client: TLspClient; Handle: THandle);
    destructor Destroy; override;
    {$ENDIF}
  protected
    procedure Execute; override;
  end;

  TWriterThread = class(TThread)
  private
    fQueue: TLspOutbox;
    fHandle: THandle;
    {$IFDEF FPC}
    fClient: TLspClient;
    fReader: TThread; // outlives this thread
    fProcess: THandle;
    procedure Lost;
    {$ENDIF}
  protected
    procedure Execute; override;
  end;

{ TReaderThread }

{$IFDEF FPC}
constructor TReaderThread.Create(Client: TLspClient; Handle: THandle);
begin
  inherited Create(True);
  fClient := Client;
  fHandle := Handle;
  fLock := TCriticalSection.Create;
  fRoom := TEvent.Create(nil, True, False, '');
  fInbox := TQueue<TInboxItem>.Create;
end;

// The reader owns all parsed values until delivery or shutdown. Removing
// callbacks alone would leak their payloads when closing a busy server.
// Runs on the UI thread, like everything that ends a connection: only BeginIO
// creates a reader, and a launch worker is finished before that.
destructor TReaderThread.Destroy;
begin
  inherited;
  LeaveLate;
  while fInbox.Count > 0 do fInbox.Dequeue.Value.Free;
  fInbox.Free;
  fRoom.Free;
  fLock.Free;
end;

procedure TReaderThread.Close;
begin
  fLock.Enter;
  try
    fClosed := True;
    fRoom.SetEvent;
  finally fLock.Leave end;
  // The client can outlive this if its threads do not end in time.
  LeaveLate;
end;

procedure TReaderThread.Seal;
begin
  fLock.Enter;
  fSealed := True;
  fRoom.SetEvent;
  fLock.Leave;
end;

function TReaderThread.Load: TLspLoad;
begin
  fLock.Enter;
  try Result := fLoad finally fLock.Leave end;
end;

function TReaderThread.Admit(Bytes: Integer; Cost: Int64): Boolean;
begin
  repeat
    fLock.Enter;
    try
      if fClosed or fSealed then Exit(False);
      // An empty inbox takes any message, so no size is ever refused here. A
      // callback that opens a dialog has left the inbox, so it cannot block it.
      Result := (fInbox.Count = 0) or ((fLoad.InboxBytes + Bytes <= LspInboxBytes) and
        (fLoad.InboxCost + Cost <= LspInboxCost) and (fInbox.Count < LspInboxCount));
      if not Result then begin
        Inc(fLoad.Waits);
        fRoom.ResetEvent;
      end;
    finally fLock.Leave end;
    // The pipe fills meanwhile and the server waits. Nothing is lost or reordered.
    if not Result then fRoom.WaitFor(INFINITE);
  until Result;
end;

procedure TReaderThread.Post(const Item: TInboxItem);
var Timed: Boolean;
begin
  // Only this thread adds messages, so the room cannot go again.
  if not Admit(Item.Bytes, Item.Cost) then begin
    Item.Value.Free;
    Exit;
  end;
  fLock.Enter;
  try
    try
      fInbox.Enqueue(Item);
    except
      Item.Value.Free; // no memory. The connection ends, see Execute
      raise;
    end;
    Inc(fLoad.InboxBytes, Item.Bytes);
    Inc(fLoad.InboxCost, Item.Cost);
    fLoad.InboxCount := fInbox.Count;
    if fLoad.InboxBytes > fLoad.InboxPeak then fLoad.InboxPeak := fLoad.InboxBytes;
    if fLoad.InboxCost > fLoad.InboxCostPeak then fLoad.InboxCostPeak := fLoad.InboxCost;
    if fLoad.InboxCount > fLoad.InboxMost then fLoad.InboxMost := fLoad.InboxCount;
    Timed := fTimed;
  finally fLock.Leave end;
  if not Timed then Queue(Deliver);
end;

procedure TReaderThread.PostLast(Kind: TInboxKind);
var Item: TInboxItem; Timed: Boolean;
begin
  Item := Default(TInboxItem);
  Item.Kind := Kind;
  fLock.Enter;
  try
    fInbox.Enqueue(Item);
    fLoad.InboxCount := fInbox.Count;
    Timed := fTimed;
  finally fLock.Leave end;
  if Timed then Exit;
  // Queue would run it at once on the UI thread.
  TThread.ForceQueue(Self, Deliver);
  // Post may have failed between the message and its call.
  if Kind = ikDone then TThread.ForceQueue(Self, Deliver);
end;

const
  BulkyCost = 4 * 1024 * 1024;

var
  Released: LongInt; // messages of that cost that the UI thread has freed, all clients

var
  // UI thread, all clients together. TurnIdle is the time since TurnBegan in which the
  // last delivery had left nothing to deliver.
  TurnBegan, TurnLook, TurnIdle, TurnEnded, LastEnded, ClockRate: Int64;
  BreakBegan, RestTime: Int64; // the last wait for a wake-up; begin or end of the last rest
  LeftNone: Boolean;
  TurnLimit, TurnCount, TurnBreak: Integer;
  Crowded: Boolean; // something else waited when the turn ended
  Resting, RestFull: Boolean; // the break became a rest; something waited when last seen
  // Those whose messages wait for LateTimer. The first one is the next to deliver.
  LateReaders: TList<TReaderThread>;
  LateId: PtrUInt; // set as long as there are any
  // Made when they are needed first, and kept: one waiting thread.
  WakeTimer: THandle;
  Waking: Boolean;
  Asked: LongInt; // wake-ups since LateTimer last ran

function Clock: Int64;
begin
  QueryPerformanceCounter(Result);
end;

function Ms(Ticks: Int64): Integer;
begin
  if Ticks > ClockRate then Result := 1000 else Result := Ticks * 1000 div ClockRate;
end;

procedure NewTurn;
begin
  if ClockRate = 0 then QueryPerformanceFrequency(ClockRate);
  TurnBegan := Clock;
  TurnLook := TurnBegan;
  TurnIdle := 0;
  LastEnded := TurnBegan;
  TurnCount := 0;
  TurnLimit := LspTurnTime;
end;

function Waits(Kinds: UINT): Boolean;
begin
  Result := GetQueueStatus(Kinds) shr 16 <> 0;
  // From here on MsgWaitForMultipleObjects takes it for known, and would sleep.
  if Result then PostThreadMessage(GetCurrentThreadId, WM_NULL, 0, 0);
end;

// CheckSynchronize returns when nothing is queued any more, and what is queued also
// wakes the message loop, before input, painting and timers. So deliveries must stop
// by themselves for these to get their turn.
function MayDeliver: Boolean;
var Now: Int64;
begin
  Now := Clock;
  // Messages that come one by one, such as answers, are no reason for a break. Between
  // them is a while with nothing to deliver, and nothing else waits. A shorter while is
  // the way from one delivery to the next, and with messages left another process had
  // the processor. The queue of a flood is full of the wake-ups of its messages.
  if LeftNone and ((Now - LastEnded) * 1000000 >= LspIdleLeast * ClockRate) then Inc(TurnIdle, Now - LastEnded);
  if (TurnBegan = 0) or (Ms(TurnIdle) >= LspBreakLeast) then begin
    TurnIdle := 0;
    // One while as long as a break is as good as a break.
    if (TurnBegan = 0) or (LeftNone and (Ms(Now - LastEnded) >= LspBreakLeast)) or not Waits(QS_POSTMESSAGE or QS_INPUT or QS_PAINT) then begin
      NewTurn;
      Exit(True);
    end;
  end;
  Crowded := False;
  // The break is a short one, whatever waits: on a busy machine most of the time was not
  // ours, and painting would get far more than its half. Rest takes care of the others.
  if Ms(Now - TurnBegan) >= LspTurnMost then Exit(False);
  // On a busy computer the time goes by without many messages.
  if (Ms(Now - TurnLook) < TurnLimit) or (TurnCount < LspTurnLeast) then Exit(True);
  // Timers and posted messages wait for LspTurnMost at most. They are not asked for:
  // our own wake-ups are posted, and a timer of the graph is nearly always due.
  Crowded := Waits(QS_INPUT or QS_PAINT);
  TurnLook := Now;
  Result := not Crowded;
end;

type
  // Raises the exception of a late message out of CheckSynchronize, where one of any
  // other message comes from. Not in the timer's procedure: Windows calls that, and
  // need not let an exception through.
  TLateFailure = class
    Error: TObject;
    procedure Throw;
  end;

procedure TLateFailure.Throw;
var E: TObject;
begin
  E := Error;
  Free;
  raise E;
end;

procedure LateTimer(Wnd: HWND; Msg: UINT; Id: PtrUInt; Time: DWORD); stdcall; forward;

function CreateWaitableTimerExW(Security: Pointer; Name: PWideChar; Flags, Access: DWORD): THandle; stdcall; external 'kernel32.dll';
function SetWaitableTimer(Timer: THandle; Due: PInt64; Period: LongInt; Routine, Arg: Pointer; Resume: BOOL): BOOL; stdcall; external 'kernel32.dll';
function CancelWaitableTimer(Timer: THandle): BOOL; stdcall; external 'kernel32.dll';

// A thread that must use nothing but Windows. It posts what the timer would send:
// posted messages come before input and painting, and wake a message loop that takes
// the due timer for known. One message is enough while the UI thread is busy, and
// another one now and then in case that it got lost. LateTimer leaves out surplus ones.
function WakeLoop(Unused: Pointer): DWORD; stdcall;
begin
  while WaitForSingleObject(WakeTimer, INFINITE) = WAIT_OBJECT_0 do
    if InterlockedIncrement(Asked) and 63 = 1 then PostThreadMessage(MainThreadID, WM_TIMER, LateId, LPARAM(@LateTimer));
  Result := 0;
end;

function CanWake: Boolean;
const Precise = 2; Everything = $1F0003;
var Thread: THandle; Id: DWORD;
begin
  if WakeTimer = 0 then WakeTimer := CreateWaitableTimerExW(nil, nil, Precise, Everything);
  // Before Windows 10 1803. The breaks are longer then.
  if WakeTimer = 0 then WakeTimer := CreateWaitableTimerExW(nil, nil, 0, Everything);
  if not Waking and (WakeTimer <> 0) then begin
    Thread := CreateThread(nil, 65536, @WakeLoop, nil, 0, Id);
    if Thread <> 0 then begin
      Waking := True;
      // It works for microseconds, and all the time that it comes late is lost.
      SetThreadPriority(Thread, THREAD_PRIORITY_TIME_CRITICAL);
      CloseHandle(Thread);
    end;
  end;
  Result := Waking;
end;

// The timer would go on by itself, but then it could be due again before all others.
// Without the thread it does alone. Then there is no delivery while painting always waits.
function Rouse(Time: Integer): Boolean;
var Due: Int64;
begin
  if LspLateMs = 0 then Exit(False);
  LateId := SetTimer(0, LateId, LspLateMs, TIMERPROC(@LateTimer));
  if LateId = 0 then Exit(False);
  BreakBegan := Clock;
  TurnBreak := Time;
  if not LspWakeOff and CanWake then begin
    InterlockedExchange(Asked, 0);
    Due := -10000 * Int64(Time);
    SetWaitableTimer(WakeTimer, @Due, LspTurnTime, nil, nil, False);
  end;
  Result := True;
end;

function EndTurn: Boolean;
var Time: Integer;
begin
  TurnEnded := Clock;
  // The last client can end during a rest. That says nothing about the next one.
  if Resting then RestFull := False;
  Resting := False;
  Time := LspBreakLeast;
  if Crowded then begin
    Time := Ms(TurnEnded - TurnBegan);
    if Time < LspBreakLeast then Time := LspBreakLeast;
    if Time > LspTurnTime then Time := LspTurnTime;
  end;
  Result := Rouse(Time);
end;

// True as long as the message loop shall come to its end before the next delivery. It
// has when there was a break with nothing waiting at its beginning.
function Rest: Boolean;
var Every: Integer; Over: Boolean;
begin
  if not Resting then begin
    if RestFull then Every := LspRestSeldom else Every := LspRestEvery;
    if Clock - RestTime < Every * ClockRate div 1000 then Exit(False);
    Over := False;
    RestTime := Clock;
  end else Over := not RestFull;
  if not Over then begin
    RestFull := Waits(QS_INPUT or QS_PAINT);
    Over := RestFull and (Ms(Clock - RestTime) >= LspTurnMost);
  end;
  Resting := not Over;
  if Over then RestTime := Clock;
  Result := Resting and Rouse(LspBreakLeast);
end;

// Nobody would come back to them: everything is delivered at once.
procedure GiveUpLate;
var Reader: TReaderThread;
begin
  while LateReaders.Count > 0 do begin
    Reader := LateReaders[0];
    Reader.LeaveLate;
    Reader.Requeue;
  end;
end;

procedure LateTimer(Wnd: HWND; Msg: UINT; Id: PtrUInt; Time: DWORD); stdcall;
var Reader: TReaderThread; Failure: TLateFailure; Waited, At: Integer; Failed: Boolean;
begin
  InterlockedExchange(Asked, 0);
  if (Id <> LateId) or (LateReaders.Count = 0) then Exit;
  // The wake-up may have been posted while the last turn went on. Another one so soon
  // would leave no time for the rest, and Application.ProcessMessages would not return.
  if (Clock - BreakBegan) * 2000 < TurnBreak * ClockRate then Exit;
  if Rest then Exit;
  Waited := Ms(Clock - TurnEnded);
  NewTurn;
  // Painting that takes long gets its half as well, but we do not get less.
  if Crowded and (Waited > TurnLimit) then TurnLimit := Waited;
  Failed := False;
  // A callback can pump messages, or end any reader, which takes it from the list.
  repeat
    Reader := LateReaders[0];
    try
      Reader.DeliverLate;
    except
      Failure := TLateFailure.Create;
      Failure.Error := TObject(AcquireExceptionObject);
      TThread.ForceQueue(nil, Failure.Throw);
      Failed := True; // as without a timer, it is handled before the next message comes
    end;
    if LateReaders.Count = 0 then Exit;
    At := LateReaders.IndexOf(Reader);
    if (At >= 0) and (LateReaders.Count > 1) then LateReaders.Move(At, LateReaders.Count - 1);
  until Failed or not MayDeliver;
  if not EndTurn then GiveUpLate;
end;

// A wake-up that is on its way finds no reader.
procedure StopWaking;
begin
  if WakeTimer <> 0 then CancelWaitableTimer(WakeTimer);
  if LateId <> 0 then KillTimer(0, LateId);
  LateId := 0;
end;

function TReaderThread.GoLate: Boolean;
begin
  if fLate then Exit(True);
  if fClosed then Exit(False);
  if LateReaders.Count = 0 then begin
    if ClockRate = 0 then NewTurn;
    if not EndTurn then begin
      StopWaking;
      Exit(False);
    end;
  end;
  try
    LateReaders.Add(Self);
  except
    if LateReaders.Count = 0 then StopWaking; // no memory
    Exit(False);
  end;
  fLate := True;
  fLock.Enter;
  fTimed := True;
  fLock.Leave;
  Result := True;
end;

procedure TReaderThread.Requeue;
var I, Count: Integer;
begin
  fLock.Enter;
  Count := fInbox.Count;
  fLock.Leave;
  for I := 1 to Count do TThread.ForceQueue(Self, Deliver);
end;

procedure TReaderThread.LeaveLate;
begin
  if not fLate then Exit;
  {$PUSH}{$C+}Assert(GetCurrentThreadId = MainThreadID, 'late messages belong to the UI thread');{$POP}
  if LateReaders <> nil then LateReaders.Remove(Self);
  if (LateReaders = nil) or (LateReaders.Count = 0) then StopWaking;
  fLate := False;
  fLock.Enter;
  fTimed := False;
  fLock.Leave;
end;

// Without a timer everything is delivered at once.
procedure TReaderThread.Deliver;
begin
  if fLate then Exit;
  if MayDeliver or not GoLate then DeliverNext;
end;

function TReaderThread.DeliverLate: Boolean;
begin
  fLock.Enter;
  Result := fInbox.Count > 0;
  // From here on the reader queues a call again.
  if Result then Inc(fLoad.Late) else fTimed := False;
  fLock.Leave;
  if Result then DeliverNext else LeaveLate;
end;

procedure TReaderThread.DeliverNext;
var Item: TInboxItem; Client: TLspClient; Answer: TJSONObject;
begin
  Client := fClient;
  fLock.Enter;
  try
    if fInbox.Count = 0 then Exit; // the timer was faster than this call
    Item := fInbox.Dequeue;
    Dec(fLoad.InboxBytes, Item.Bytes);
    Dec(fLoad.InboxCost, Item.Cost);
    fLoad.InboxCount := fInbox.Count;
    LeftNone := fInbox.Count = 0;
    fRoom.SetEvent;
  finally fLock.Leave end;
  Inc(TurnCount);
  // A callback may free the client and this thread.
  try
    if Assigned(LspProbe) then LspProbe(lsDispatch, Item.Id, Item.Bytes);
    if Client.Running then
      case Item.Kind of
        ikMessage: Client.DispatchMessage(Item.Value);
        ikLost: Client.ReplyLost(Item.Order, Item.SideId, Item.Sure, Item.Why);
        ikAnswer: begin
          Answer := TJSONObject(Item.Value);
          Item.Value := nil;
          Client.Send(Answer);
        end;
        ikSuspects: Client.FailSuspects;
        ikDone: Client.ReaderDone;
      end;
    if Assigned(LspProbe) then LspProbe(lsHandled, Item.Id, Item.Bytes);
  finally
    Item.Value.Free;
    LastEnded := Clock;
  end;
  if Item.Cost >= BulkyCost then InterlockedIncrement(Released);
  if Assigned(LspProbe) then LspProbe(lsFreed, Item.Id, Item.Bytes);
end;

{ TClientFramer }

const
  // For the small messages made here.
  SmallCost = 4096;
  SLost = 'The language server sent a reply that belongs to no request. Try again.';
  SInvalid = 'The language server sent an invalid reply.';
  STooLarge = 'The language server sent a reply that is too large.';
  STooDeep = 'The language server sent a reply that is nested too deeply.';
  SNoMemory = 'There is not enough memory for the reply of the language server.';
  SSilent = 'The language server did not answer. Try again.';

type TParsed = (paCall, paReply, paNobody);

// The ID of a reply as a number. Outside our own range it is 0, which is never used.
function ReplyId(Value: TJSONValue; out Id: Integer): Boolean;
var N: Double;
begin
  Id := 0;
  Result := Value is TJSONNumber;
  if not Result then Exit;
  N := Value.AsFloat;
  if (N <= 0) or (N > High(Integer)) then Exit;
  Id := Trunc(N);
  if Id <> N then Exit(False);
end;

// Who is meant by a message, as its handler will see it.
function Addressee(Value: TJSONValue; out Id: Integer): TParsed;
var I: Integer;
begin
  Result := paNobody;
  Id := 0;
  if Value is TJSONObject then begin
    if ReplyId(TJSONObject(Value).Find('id'), Id) then Result := paReply;
    if TJSONObject(Value).Find('method') <> nil then Result := paCall;
  end else if (Value is TJSONArray) and (Value.Count > 0) then begin
    // LSP has no batches. One without replies does no harm.
    for I := 0 to Value.Count - 1 do
      if not (Value.Items[I] is TJSONObject) or (TJSONObject(Value.Items[I]).Find('method') = nil) then Exit;
    Result := paCall;
  end;
end;

// The connection ended inside a reply. The lane still learns that it is over.
destructor TClientFramer.Destroy;
begin
  if Assigned(fLane) then fLane.Dropped(fId);
  inherited;
end;

procedure TClientFramer.Started;
begin
  fId := 0;
  fKnown := False;
  fCall := False;
  fBad := False;
  NoteSent;
end;

// The server had seen the request before it began to answer.
procedure TClientFramer.NoteSent;
var Client: TLspClient;
begin
  Client := TReaderThread(fReader).fClient;
  Client.fOutQueue.Taken(fLastOrder, fLastSide);
  fLastSide := Client.LastOwed(fLastSide);
end;

function TClientFramer.Route(P: PAnsiChar; Have, Need: Integer): TFrameRoute;
var E: TLspEnvelope; Scan: TJsonScan; Id: Int64;
begin
  Scan := ReadEnvelope(P, P + Have, E);
  fBad := Scan = jsBad;
  fCall := (Scan = jsOk) and E.HasMethod;
  fKnown := (Scan = jsOk) and E.HasId and E.HasAnswer and not fCall;
  if (Scan = jsDeep) and (Have = Need) and Watch.Whole and Watch.HasAnswer and not Watch.HasMethod and
     Watch.IdNumber(Id) and (Id >= 0) and (Id <= High(Integer)) then begin
    // The ID stands behind a result that is too deep for the envelope.
    fKnown := True;
    E.Id := Id;
  end;
  // A number that no request had names nobody.
  fKnown := fKnown and TReaderThread(fReader).fClient.Given(E.Id);
  if fKnown then fId := E.Id else fId := 0;
  if fKnown and (E.Id >= LspSideIds) then begin
    fLane := TReaderThread(fReader).fClient.GetLane;
    if Assigned(fLane) and fLane.Accept(E.Id, Need) then Result := frSide else Result := frSkip;
  end else if fKnown or fCall or (Have = Need) then Result := frMain
  else Result := frUnknown;
  // What may still be a graph reply gets no more room than one. The rest is only
  // looked through for its owner.
  if ((Need > LspFrameLimit) and ((Result = frMain) or (Have >= LspLastPeek))) or
     ((Result = frUnknown) and (Have >= LspLastPeek) and (fLastSide > 0) and (Need > LspUnknownLimit)) then
    Result := frSkip;
  if (Result = frSkip) and fKnown then Watching := False;
end;

function TClientFramer.Wanted: Boolean;
begin
  Result := fLane.Wanted(fId);
end;

function TClientFramer.Keep: Boolean;
begin
  Result := Watch.Cost <= LspMessageCost;
end;

procedure TClientFramer.Lose(Sure: Boolean; const Why: String);
var Item: TInboxItem;
begin
  Item := Default(TInboxItem);
  Item.Kind := ikLost;
  Item.Order := fLastOrder;
  Item.SideId := fLastSide;
  Item.Sure := Sure;
  Item.Cost := SmallCost;
  Item.Why := Why;
  TReaderThread(fReader).Post(Item);
end;

// The reply to one graph request arrived, but its text is of no use. The lane
// takes note of a reply that is too large. Otherwise it gets an empty text.
var NoText: ILspText; // made beforehand, for a reader without memory

procedure TClientFramer.SpoilSide(Id, Size: Integer);
var Client: TLspClient; Lane: ILspSideLane;
begin
  Client := TReaderThread(fReader).fClient;
  Lane := Client.GetLane;
  if Size <= LspUnknownLimit then Size := 0;
  if Assigned(Lane) then
    if Lane.Accept(Id, Size) then Lane.Receive(Id, NoText) else Lane.Dropped(Id);
  Client.Settle(Id);
end;

// A body of Size bytes cannot be used. The caller gets an error instead of
// silence, and so does the server if it asked for something. If nobody can be
// named, see TLspClient.ReplyLost. Trust: the
// parser has not found the text invalid, so an ID far inside it counts.
procedure TClientFramer.Refuse(const Why: String; Size: Integer; Trust: Boolean);
var Item: TInboxItem; Id: Int64; Asked: TJSONValue;
begin
  Malformed;
  LogMessage('invalid', Why);
  if not fKnown and not fCall and Watch.Whole then
    if Watch.HasMethod and not Watch.HasAnswer then fCall := True
    else if Trust and not fBad and Watch.HasAnswer and not Watch.HasMethod and Watch.IdNumber(Id) and
      (Id <= High(Integer)) and TReaderThread(fReader).fClient.Given(Id) then begin
      fKnown := True;
      fId := Id;
    end;
  Item := Default(TInboxItem);
  Item.Cost := SmallCost;
  if fCall then begin
    // Nobody waits for a notification. It is only counted and logged.
    if (Watch.IdText = '') or not (Watch.IdText[1] in ['"', '-', '0'..'9']) then Exit;
    try Asked := TJSONObject.ParseJSONValue(Watch.IdText) except on Exception do Exit end;
    Item.Kind := ikAnswer;
    Item.Value := TJSONObject.Create(['jsonrpc', '2.0', 'id', Asked,
      'error', TJSONObject.Create(['code', -32603, 'message', 'The message could not be read'])]);
    TReaderThread(fReader).Post(Item);
  end else if not fKnown then Lose(Watch.HasAnswer and not Watch.HasMethod and (Watch.IdText = ''), SLost)
  else if fId >= LspSideIds then SpoilSide(fId, Size) // its ID came too late
  else begin
    Item.Id := fId;
    Item.Value := TJSONObject.Create(['id', fId, 'error', TJSONObject.Create(['code', -32603, 'message', Why])]);
    TReaderThread(fReader).Post(Item);
  end;
end;

procedure TClientFramer.Malformed;
var Reader: TReaderThread;
begin
  Reader := TReaderThread(fReader);
  Reader.fLock.Enter;
  try Inc(Reader.fLoad.Rejected) finally Reader.fLock.Leave end;
end;

procedure TClientFramer.TooLong;
begin
  Malformed;
  LogMessage('invalid', 'a body of more than 2 GiB');
  NoteSent;
  Lose(False, SLost);
end;

procedure TClientFramer.Skipped(Size: Integer);
var Reader: TReaderThread;
begin
  Reader := TReaderThread(fReader);
  Reader.fLock.Enter;
  try Inc(Reader.fLoad.Skipped, Size) finally Reader.fLock.Leave end;
  if fKnown and (fId >= LspSideIds) then begin
    if Assigned(fLane) then fLane.Dropped(fId);
    fLane := nil;
    // Without memory the lane had taken it and still waits.
    if Starved then SpoilSide(fId, 0) else Reader.fClient.Settle(fId);
  end else if Starved then Refuse(SNoMemory, Size)
  else Refuse(STooLarge, Size);
end;

procedure TClientFramer.SideFrame(const Text: ILspText);
var Start: String;
begin
  if Assigned(LspProbe) then LspProbe(lsFrame, fId, Text.Size);
  if LogFile <> '' then begin
    if Text.Size < 4096 then SetString(Start, Text.Data, Text.Size) else SetString(Start, Text.Data, 4096);
    LogMessage('<-', Start);
  end;
  fLane.Receive(fId, Text);
  fLane := nil;
  TReaderThread(fReader).fClient.Settle(fId);
end;

function TClientFramer.Apart: Boolean;
begin
  with TReaderThread(fReader).fClient do
    if fKnown then Result := fPlaces.Has(fId) else Result := not fCall and fPlaces.Any;
end;

procedure TClientFramer.Frame(var Body: String);
var None: ILspText;
begin
  Take(Body, None);
end;

procedure TClientFramer.ApartFrame(var Text: ILspText);
var Body: String;
begin
  Body := '';
  Take(Body, Text);
end;

procedure TClientFramer.Take(var Body: String; var Text: ILspText);
var Item: TInboxItem; Size, Id: Integer; Kind: TParsed; Why: String; Start: PAnsiChar;

  procedure Read;
  begin
    if TReaderThread(fReader).fClient.fPlaces.Take(fId) then Item.Value := ReadLocationReply(Start, Size, fId);
    if Item.Value <> nil then Item.Cost := SmallCost + TLspLocationList(TJSONObject(Item.Value).Find('result')).Cost
    else begin
      if Text <> nil then SetString(Body, Start, Size);
      Text := nil;
      Item.Value := TJSONObject.ParseJSONValue(Body);
    end;
  end;

begin
  if Text <> nil then begin
    Start := Text.Data;
    Size := Text.Size;
    if LogFile <> '' then SetString(Body, Start, Size);
  end else begin
    Start := PAnsiChar(Body);
    Size := Length(Body);
  end;
  if Assigned(LspProbe) then LspProbe(lsFrame, fId, Size);
  LogMessage('<-', Body);
  Why := '';
  if Watch.Deepest > LspDepthLimit then Why := STooDeep
  else if Watch.Cost > LspMessageCost then Why := STooLarge;
  if Why <> '' then begin
    Refuse(Why, Size);
    Exit;
  end;
  // Single quotes, or a line break in a string of an incomplete message, can hide
  // any depth from the watch.
  if Watch.Unsure then begin
    Refuse(SInvalid, Size, False);
    Exit;
  end;
  Item := Default(TInboxItem);
  Item.Bytes := Size;
  Item.Cost := Watch.Cost + SmallCost;
  Item.Id := fId;
  // The tree is built only when there is room for it.
  if not TReaderThread(fReader).Admit(Item.Bytes, Item.Cost) then Exit;
  try
    Read;
  except
    on E: Exception do begin
      LogMessage('invalid', E.Message);
      if E is EOutOfMemory then Refuse(SNoMemory, Size) else Refuse(SInvalid, Size, False);
      Exit;
    end;
  end;
  Body := '';
  Text := nil;
  if Assigned(LspProbe) then LspProbe(lsParsed, fId, Size);
  Kind := Addressee(Item.Value, Id);
  if (Kind = paReply) and not TReaderThread(fReader).fClient.Given(Id) then Kind := paNobody;
  if (Kind = paReply) and (Id >= LspSideIds) then begin
    // A graph reply with an unusual ID, such as 1073741824.0.
    Item.Value.Free;
    Malformed;
    SpoilSide(Id, Size);
  end else if Kind = paNobody then begin
    Item.Value.Free;
    Refuse(SLost, Size, False);
  end else TReaderThread(fReader).Post(Item);
end;

// What to read of the current body before the next pause. It grows with the body,
// so the delay for the messages behind it does not.
function PauseAfter(Framer: TClientFramer): Integer;
var Most: Integer;
begin
  if Framer.BodyRoute = frSide then begin
    Result := SidePortion;
    Most := SidePauses;
  end else begin
    Result := SideDropPortion;
    Most := SideDropPauses;
  end;
  if Framer.BodySize div Most >= Result then Result := Framer.BodySize div Most + 1;
end;

procedure TReaderThread.Execute;
var
  Chunk: array of Byte;
  Got: DWORD;
  Framer: TClientFramer;
  Portion, Collected: Integer;
begin
  Collected := Released;
  Portion := 0;
  SetLength(Chunk, 64 * 1024);
  Framer := TClientFramer.Create;
  try
    Framer.fReader := Self;
    while not Terminated do begin
      if not ReadFile(fHandle, Chunk[0], Length(Chunk), Got, nil) or (Got = 0) then
        Break; // pipe closed: the server exited
      InterlockedExchangeAdd64(fReceived, Got);
      if Collected <> Released then begin
        Collected := Released;
        CollectHeap;
      end;
      Framer.Feed(@Chunk[0], Got);
      // Megabytes at full speed slow the UI thread down by several ms. Nobody waits
      // for a graph reply, so it comes in portions until an editor request needs
      // the pipe or the editor has sent a document since.
      if not Framer.InSideBody or ((Framer.fId >= LspSideIds) and (Framer.fId <= fClient.fHurryTo)) then Portion := 0
      else begin
        Inc(Portion, Got);
        if Portion >= PauseAfter(Framer) then begin
          Portion := Portion mod PauseAfter(Framer); // it may stem from a larger body
          fClient.fHurry.WaitFor(1);
        end;
      end;
      if Framer.Held > fLoad.FramePeak then fLoad.FramePeak := Framer.Held;
    end;
  finally
    Framer.Free;
    // Also after a failure here, such as no memory: the session restarts.
    PostLast(ikDone);
  end;
end;
{$ELSE}
// The procedure that hands one message to the UI thread. It must be made here, not inline in the
// reader's loop: an anonymous method captures variables, not values, so procedures queued from the
// loop would all share its last message (one dispatched twice and freed twice, another leaked) as
// soon as two messages arrive before the UI thread runs the first.
function MakeDispatch(Client: TLspClient; Value: TJSONValue): TThreadProcedure;
begin
  Result :=
    procedure
    begin
      try
        Client.DispatchMessage(Value);
      finally
        Value.Free;
      end;
    end;
end;

procedure TReaderThread.Execute;
var
  Buf: TBytes;
  Chunk: array[0..8191] of Byte;
  Got: DWORD;
  HeaderEnd, ContentLength, I: integer;
  Header, Body, Line: String;
  Value: TJSONValue;
  Client: TLspClient;

  function FindHeaderEnd: integer;
  var
    J: integer;
  begin
    for J := 0 to Length(Buf) - 4 do
      if (Buf[J] = 13) and (Buf[J + 1] = 10) and (Buf[J + 2] = 13) and (Buf[J + 3] = 10) then
        Exit(J);
    Result := -1;
  end;

begin
  Client := fClient;
  Buf := nil;
  while not Terminated do begin
    if not ReadFile(fHandle, Chunk, SizeOf(Chunk), Got, nil) or (Got = 0) then
      Break; // pipe closed: the server exited
    I := Length(Buf);
    SetLength(Buf, I + integer(Got));
    Move(Chunk, Buf[I], Got);

    // Extract every complete message in the buffer
    while True do begin
      HeaderEnd := FindHeaderEnd;
      if HeaderEnd < 0 then
        Break;
      Header := TEncoding.ASCII.GetString(Buf, 0, HeaderEnd);
      ContentLength := -1;
      for Line in Header.Split([#13, #10]) do
        if SameText(Copy(Line, 1, 15), 'Content-Length:') then
          ContentLength := StrToIntDef(Trim(Copy(Line, 16, MaxInt)), -1);
      if ContentLength < 0 then begin
        // Malformed header: drop it and resynchronise
        Buf := Copy(Buf, HeaderEnd + 4, MaxInt);
        Continue;
      end;
      if Length(Buf) < HeaderEnd + 4 + ContentLength then
        Break; // body not complete yet
      Body := TEncoding.UTF8.GetString(Buf, HeaderEnd + 4, ContentLength);
      Buf := Copy(Buf, HeaderEnd + 4 + ContentLength, MaxInt);
      LogMessage('<-', Body);
      Value := TJSONObject.ParseJSONValue(Body);
      if Assigned(Value) then
        TThread.Queue(Self, MakeDispatch(Client, Value));
    end;
  end;
  TThread.Queue(Self,
    procedure
    begin
      Client.ReaderDone;
    end);
end;
{$ENDIF}

{ TWriterThread }

{$IFDEF FPC}
type
  TJobUse = record // JOBOBJECT_BASIC_AND_IO_ACCOUNTING_INFORMATION
    UserTime, KernelTime, PeriodUser, PeriodKernel: Int64;
    PageFaults, Processes, Active, Terminated: DWORD;
    Io: record ReadCount, WriteCount, OtherCount, ReadBytes, WriteBytes, OtherBytes: Int64 end;
  end;

function CreateJobObjectW(Security: Pointer; Name: PWideChar): THandle; stdcall; external 'kernel32.dll';
function AssignProcessToJobObject(Job, Process: THandle): BOOL; stdcall; external 'kernel32.dll';
function QueryInformationJobObject(Job: THandle; Kind: Integer; Info: Pointer; Size: DWORD; Needed: PDWORD): BOOL; stdcall;
  external 'kernel32.dll';

function GetProcessIoCounters(Process: THandle; Io: Pointer): BOOL; stdcall; external 'kernel32.dll';

function CancelPipeIO(Thread: THandle): BOOL; stdcall; external 'kernel32.dll' name 'CancelSynchronousIo';

// A server that ends by itself reports an error. One that ended with 0 can be a
// launcher, whose child goes on serving over the same pipes.
function Crashed(Process: THandle): Boolean;
var Code: DWORD;
begin
  Result := (WaitForSingleObject(Process, 0) = WAIT_OBJECT_0) and
    not (GetExitCodeProcess(Process, Code) and (Code = 0));
end;

procedure TWriterThread.Execute;
const
  Portion = 64 * 1024; // a large document shows progress while it is written
var
  Data: TBytes;
  Written, Offset, Size: DWORD;
  Id: Integer;
  Stopped: Boolean;
begin
  Stopped := False;
  try
    while not Terminated do begin
      case fQueue.PopItem(Data, Id) of
        wrSignaled: ;
        wrAbandoned: begin
          if Crashed(fProcess) then Break;
          fQueue.Server := 0; // only the pipes tell from now on
          Queue(fClient.ServerEnded);
          Continue;
        end;
        else Break;
      end;
      if Length(Data) = 0 then begin
        Stopped := True; // only the stop marker ends the loop on purpose
        Break;
      end;
      Offset := 0;
      while Offset < DWORD(Length(Data)) do begin
        Size := DWORD(Length(Data)) - Offset;
        if Size > Portion then Size := Portion;
        if Terminated or not WriteFile(fHandle, Data[Offset], Size, Written, nil) then
          Exit; // pipe closed
        Inc(Offset, Written);
        fQueue.Wrote(Written);
      end;
      if Assigned(LspProbe) then LspProbe(lsWritten, Id, Length(Data));
    end;
  finally
    // Also after an exception.
    if not Stopped and not Terminated then Lost;
  end;
end;

// The server has ended or closed its input, or this thread failed.
procedure TWriterThread.Lost;
begin
  // A crash closes the pipe a moment before the process counts as ended.
  WaitForSingleObject(fProcess, 200);
  Queue(fClient.WriterDone);
  // That ends the process, unless the connection is closing anyway.
  while not Terminated and (WaitForSingleObject(fProcess, 0) <> WAIT_OBJECT_0) do Sleep(10);
  // A process started by the server may still hold the pipe, so its end never
  // shows. A read waits only while the pipe is empty: nothing the server wrote
  // is lost by cancelling it.
  while not Terminated and not fReader.Finished do begin
    CancelPipeIO(fReader.Handle);
    Sleep(10);
  end;
end;
{$ELSE}
procedure TWriterThread.Execute;
var
  Data: TBytes;
  Written, Offset: DWORD;
begin
  while fQueue.PopItem(Data) = wrSignaled do begin
    if Length(Data) = 0 then
      Break; // stop marker
    Offset := 0;
    while Offset < DWORD(Length(Data)) do begin
      if not WriteFile(fHandle, Data[Offset], DWORD(Length(Data)) - Offset, Written, nil) then
        Exit; // pipe closed
      Inc(Offset, Written);
    end;
  end;
end;
{$ENDIF}

{$IFDEF FPC}
{ THeldRequest }

type
  // A NoCancel request. Owned by fReplyOwners in place of the receiver, so it
  // ends with the answer or with the connection, like any other.
  THeldRequest = class
    FClient: TLspClient;
    FId: Integer;
    FMethod: String;
    FMessage: TJSONObject; // while it waits, nil once it is sent
    FOnResponse: TLspResponseProc;
    FReceiver: TObject;
    FGivenUp: Boolean;
    FSince: QWord; // when it was given up
    destructor Destroy; override;
    procedure Reply(Value: TJSONValue; const Error: String);
  end;

destructor THeldRequest.Destroy;
begin
  FMessage.Free;
  FReceiver.Free;
  inherited;
end;

// The client has already let go of this request, so the next one may start. It
// starts first, because the callback may show a dialog or retire the session.
procedure THeldRequest.Reply(Value: TJSONValue; const Error: String);
begin
  FClient.SendWaiting;
  if not FGivenUp then FOnResponse(Value, Error);
end;
{$ENDIF}

{ TLspClient }

constructor TLspClient.Create;
begin
  inherited Create;
  fPending := TDictionary<integer, TLspResponseProc>.Create;
  {$IFDEF FPC}fOutQueue := TLspOutbox.Create;
  fOutQueue.OnQueued := Watch;
  {$ELSE}fOutQueue := TLspOutbox.Create(1024, INFINITE, INFINITE);{$ENDIF}
  {$IFDEF FPC}
  fReplyOwners := TObjectDictionary<Integer, TObject>.Create([doOwnsValues]);
  fSent := TDictionary<Integer, Int64>.Create;
  fHurry := TEvent.Create(nil, True, False, '');
  fNextSideId := LspSideIds;
  {$ENDIF}
  fNextId := 1;
  fStdinWrite := 0;
  fStdoutRead := 0;
end;

destructor TLspClient.Destroy;
begin
  Stop(0);
  {$IFDEF FPC}
  if Assigned(fReader) then Exit; // see FreeInstance
  {$ENDIF}
  FreeAndNil(fOutQueue);
  FreeAndNil(fPending);
  {$IFDEF FPC}
  FreeAndNil(fReplyOwners);
  FreeAndNil(fSent);
  StopLossTimer;
  FreeAndNil(fHurry);
  {$ENDIF}
  inherited;
end;

{$IFDEF FPC}
// A thread that did not end in time still uses this object. Both then stay in
// memory until the program ends, which is better than waiting without limit.
procedure TLspClient.FreeInstance;
begin
  if fReader = nil then inherited;
end;
{$ENDIF}

function TLspClient.Start(const Exe, CommandLineArgs, WorkDir: String; out Error: String): boolean;
{$IFDEF FPC}
begin
  if fRunning then Exit(True);
  if Assigned(fReader) then Stop(0);
  Result := Launch(Exe, CommandLineArgs, WorkDir, Error);
  if Result then BeginIO;
end;

function TLspClient.Launch(const Exe, CommandLineArgs, WorkDir: String; out Error: String): Boolean;
{$ENDIF}
var
  SA: TSecurityAttributes;
  StdinRead, StdoutWrite, NulHandle: THandle;
  SI: TStartupInfoW;
  Cmd, Dir: UnicodeString;
begin
  Result := False;
  Error := '';
  if fRunning then
    Exit(True);
  {$IFDEF FPC}
  if Assigned(fReader) then begin
    Error := 'the previous connection has not ended';
    Exit;
  end;
  {$ENDIF}

  {$IFNDEF FPC}if Assigned(fReader) then Stop(0);{$ENDIF}
  SA.nLength := SizeOf(SA);
  SA.bInheritHandle := True;
  SA.lpSecurityDescriptor := nil;
  if not CreatePipe(StdinRead, fStdinWrite, @SA, 0) then begin
    Error := SysErrorMessage(GetLastError);
    Exit;
  end;
  // FPC: the default pipe holds 4 KB, so a large reply crosses in thousands of turns.
  if not CreatePipe(fStdoutRead, StdoutWrite, @SA, {$IFDEF FPC}1024 * 1024{$ELSE}0{$ENDIF}) then begin
    Error := SysErrorMessage(GetLastError);
    CloseHandle(StdinRead);
    CloseHandle(fStdinWrite);
    fStdinWrite := 0;
    Exit;
  end;
  // Our ends must not be inherited
  SetHandleInformation(fStdinWrite, HANDLE_FLAG_INHERIT, 0);
  SetHandleInformation(fStdoutRead, HANDLE_FLAG_INHERIT, 0);
  // The server's log (stderr) is discarded
  NulHandle := CreateFile('NUL', GENERIC_WRITE, FILE_SHARE_WRITE, @SA, OPEN_EXISTING, 0, 0);

  FillChar(SI, SizeOf(SI), 0);
  SI.cb := SizeOf(SI);
  SI.dwFlags := STARTF_USESTDHANDLES;
  SI.hStdInput := StdinRead;
  SI.hStdOutput := StdoutWrite;
  SI.hStdError := NulHandle;

  {$IFDEF FPC}
  Cmd := UTF8Decode('"' + Exe + '" ' + CommandLineArgs);
  Dir := UTF8Decode(WorkDir);
  {$ELSE}
  Cmd := '"' + Exe + '" ' + CommandLineArgs;
  Dir := WorkDir;
  {$ENDIF}
  UniqueString(Cmd);
  LogMessage('start', {$IFDEF FPC}UTF8Encode(Cmd){$ELSE}Cmd{$ENDIF});
  if not CreateProcessW(nil, PWideChar(Cmd), nil, nil, True,
    CREATE_NO_WINDOW {$IFDEF FPC}or CREATE_SUSPENDED{$ENDIF}, nil, PWideChar(Dir), SI, fProcess) then begin
    Error := SysErrorMessage(GetLastError);
    CloseHandle(StdinRead);
    CloseHandle(StdoutWrite);
    CloseHandle(NulHandle);
    CloseHandles;
    Exit;
  end;
  // The child has its copies now
  CloseHandle(StdinRead);
  CloseHandle(StdoutWrite);
  CloseHandle(NulHandle);

  {$IFDEF FPC}
  // The job has no limits and ends nothing. It only counts what the server and its
  // children do, so it must have the server before the first child exists.
  fJob := CreateJobObjectW(nil, nil);
  if (fJob <> 0) and not AssignProcessToJobObject(fJob, fProcess.hProcess) then begin
    CloseHandle(fJob);
    fJob := 0;
  end;
  ResumeThread(fProcess.hThread);
  Result := True;
end;

procedure TLspClient.BeginIO;
begin
  fClosing := False;
  fGaveUp := False;
  fHandshake := 0;
  fMarked := False;
  fOverflow := False;
  fExitReason := '';
  fWatching := False;
  fQuiet := 0;
  fLost := 0;
  fUnread := -1;
  fStarved := False;
  fEnded := False;
  ForgetLoss;
  fSent.Clear;
  FillChar(fOwed, SizeOf(fOwed), 0);
  fHurry.ResetEvent;
  fOutQueue.Server := fProcess.hProcess;
  fReader := TReaderThread.Create(Self, fStdoutRead);
  {$ELSE}
  fReader := TReaderThread.Create(True);
  TReaderThread(fReader).fClient := Self;
  TReaderThread(fReader).fHandle := fStdoutRead;
  {$ENDIF}
  fWriter := TWriterThread.Create(True);
  TWriterThread(fWriter).fQueue := fOutQueue;
  TWriterThread(fWriter).fHandle := fStdinWrite;
  {$IFDEF FPC}
  TWriterThread(fWriter).fClient := Self;
  TWriterThread(fWriter).fReader := fReader;
  TWriterThread(fWriter).fProcess := fProcess.hProcess;
  {$ENDIF}
  fReader.Start;
  fWriter.Start;
  {$IFDEF FPC}Inc(Connected);{$ENDIF}
  fRunning := True;
  {$IFNDEF FPC}Result := True;{$ENDIF}
end;

{$IFDEF FPC}
procedure TLspClient.BeginClose;
begin
  // From here on a server may close its input or end without being told off.
  fClosing := True;
  fOnRequest := nil;
  fOnNotification := nil;
  fOnExit := nil;
  fOnBusy := nil;
  DropLane;
  ForgetLoss;
  fPending.Clear;
  fReplyOwners.Clear;
  if fRunning then Request('shutdown', nil, ShutdownReply);
end;

procedure TLspClient.ShutdownReply(Value: TJSONValue; const Error: String);
begin
  Notify('exit', nil);
  fRunning := False;
end;

function TLspClient.ReadyToFree(Force: Boolean): Boolean;
begin
  if fProcess.hProcess = 0 then Exit(True);
  if WaitForSingleObject(fProcess.hProcess, 0) <> WAIT_OBJECT_0 then begin
    // A launch abandoned before BeginIO has no protocol connection.
    if Force or not Assigned(fReader) then TerminateProcess(fProcess.hProcess, 1);
    Exit(False);
  end;
  if Assigned(fWriter) and not fMarked then begin
    fMarked := True;
    fOutQueue.PushItem(nil);
  end;
  // Another process may still hold an inherited pipe handle.
  if Force then begin
    if Assigned(fReader) then TReaderThread(fReader).Close;
    if Assigned(fReader) then fReader.Terminate;
    if Assigned(fWriter) then fWriter.Terminate;
    if Assigned(fReader) and not fReader.Finished then CancelPipeIO(fReader.Handle);
    if Assigned(fWriter) and not fWriter.Finished then CancelPipeIO(fWriter.Handle);
  end;
  Result := (not Assigned(fReader) or fReader.Finished) and
            (not Assigned(fWriter) or fWriter.Finished);
end;

procedure TLspClient.Fail(const Reason: String);
begin
  if not fRunning or fClosing or fOverflow then Exit;
  fOverflow := True;
  fExitReason := Reason;
  fEnding := 0;
  if Reason <> '' then LogMessage('failed', Reason);
  TerminateProcess(fProcess.hProcess, 1);
  // Another process may hold the other end of the pipe this thread writes to.
  if not fWriter.Finished then CancelPipeIO(fWriter.Handle);
  Watch(nil);
end;

procedure TLspClient.WriterDone;
begin
  if fClosing or not fRunning then Exit;
  if WaitForSingleObject(fProcess.hProcess, 0) = WAIT_OBJECT_0 then Fail('')
  else Fail('the server closed the connection');
end;

// The writer waits for input and the process has ended without an error. Its child
// may go on serving. If it only holds the pipes, whoever waits must not wait forever.
procedure TLspClient.ServerEnded;
begin
  fEnded := True;
  Watch(nil);
end;

procedure TLspClient.Watch(Sender: TObject);
begin
  if fWatching or fClosing or not fRunning then Exit;
  fWatching := True;
  fPolled := GetTickCount64;
  fSeen := fOutQueue.Written;
  fHeard := Received;
  Worked(fUse, 0);
  fQuiet := 0;
  fStuck := 0;
  fRested := 0;
  if Assigned(fOnBusy) then fOnBusy(Self);
end;

function TLspClient.Received: Int64;
begin
  Result := InterlockedExchangeAdd64(TReaderThread(fReader).fReceived, 0);
end;

procedure TLspClient.Measure(out Used, Moved, Taken: Int64);
var Use: TJobUse; Born, Ended, Kernel, User: TFileTime;
begin
  Use := Default(TJobUse);
  if (fJob <> 0) and QueryInformationJobObject(fJob, 8, @Use, SizeOf(Use), nil) then begin
    Used := Use.UserTime + Use.KernelTime;
  end else begin
    Used := 0;
    if GetProcessTimes(fProcess.hProcess, Born, Ended, Kernel, User) then Used := Int64(Kernel) + Int64(User);
    GetProcessIoCounters(fProcess.hProcess, @Use.Io);
  end;
  Taken := Use.Io.ReadBytes;
  Moved := Use.Io.ReadBytes + Use.Io.WriteBytes;
end;

// Working is a twentieth of one processor, or more than a few lines of a log. The
// timers of an idle server stay far below both.
function TLspClient.Worked(var Last: TLspUse; Elapsed: QWord): Boolean;
const MsPerShare = 20; Units = 10000; FewBytes = 4096;
var Used, Moved, Taken: Int64;
begin
  Measure(Used, Moved, Taken);
  Result := ((Used > Last.Used) and ((Used - Last.Used) * MsPerShare >= Int64(Elapsed) * Units)) or (Moved - Last.Moved > FewBytes);
  Last.Used := Used;
  Last.Moved := Moved;
end;

function TLspClient.Orphaned: Boolean;
var Used, Moved, Taken: Int64;
begin
  if fUnread < 0 then Exit(False);
  Measure(Used, Moved, Taken);
  Result := (Taken = fUnread) and (Received = fUnheard);
  if not Result then fUnread := -1;
end;

function TLspClient.Poll: Boolean;
var Elapsed, Step: QWord; Done, Heard: Int64; Busy, AllRead: Boolean;
begin
  if fClosing or not fRunning then fWatching := False;
  if not fWatching then Exit(False);
  // Time in which this thread did not run, or the computer slept, says nothing
  // about the server.
  Elapsed := GetTickCount64 - fPolled;
  Inc(fPolled, Elapsed);
  Step := Elapsed;
  if Step > 2 * LspPollMs then Step := 2 * LspPollMs;
  if Crashed(fProcess.hProcess) then Fail('');
  if fOverflow then begin
    if not fWriter.Finished then CancelPipeIO(fWriter.Handle);
    // The writer does this if it knows of the end. It may be waiting for input instead.
    if not fReader.Finished and (WaitForSingleObject(fProcess.hProcess, 0) = WAIT_OBJECT_0) then CancelPipeIO(fReader.Handle);
    // Something else keeps the pipe busy, or the process cannot be ended.
    Inc(fEnding, Step);
    if fEnding < LspStopLimit then Exit(True);
    // What the server still sent comes first, and OnExit follows the last of it. The
    // reader may still wait for room, or something may write without an end.
    TReaderThread(fReader).Seal;
    if Load.InboxCount > 0 then begin
      if not TReaderThread(fReader).GoLate then TReaderThread(fReader).Requeue;
      Exit(True);
    end;
    ReaderDone; // its receiver may free this client
    Exit(False);
  end;
  AllRead := fOutQueue.Idle and not Orphaned;
  if AllRead and (fPending.Count = 0) and (SideOwed = 0) then begin
    fWatching := False;
    fQuiet := 0;
    Exit(False);
  end;
  Done := fOutQueue.Written;
  Heard := Received;
  Busy := Worked(fUse, Elapsed);
  if (Done <> fSeen) or (AllRead and (not fEnded or Busy or (Heard <> fHeard))) then fQuiet := 0
  else begin
    Inc(fQuiet, Step);
    Inc(fLost, Step);
  end;
  // Work turns this clock back only as fast as rest advances it: it proves no
  // progress, and a dead server may still have timers.
  if (Done <> fSeen) or (Heard <> fHeard) then fStuck := 0
  else if not Busy then Inc(fStuck, Step)
  else if fStuck > Step then Dec(fStuck, Step)
  else fStuck := 0;
  if Busy or (Heard <> fHeard) or (Done <> fSeen) then fRested := 0 else Inc(fRested, Step);
  fSeen := Done;
  fHeard := Heard;
  fStarved := fStuck >= LspStallLimit;
  if fStarved then
    if not AllRead then Fail(Format('the server read none of its input and did nothing for %d s', [LspStallLimit div 1000]))
    else if fEnded then Fail(Format('the server ended, and nothing that it left behind did anything for %d s', [LspStallLimit div 1000]))
    else begin
      // It takes input, so it stays. What it owes will not come any more.
      fStarved := False;
      fStuck := 0;
      fOutQueue.Taken(fSuspectTo, fSuspectSide);
      fLossWhy := SSilent;
      TReaderThread(fReader).PostLast(ikSuspects); // may free this client
    end;
  Result := True;
end;

function TLspClient.Stalled: Boolean;
begin
  Result := fRunning and fWatching and (fQuiet >= LspStallNotice);
end;

function TLspClient.Deserted: Boolean;
begin
  Result := Stalled and fEnded and fOutQueue.Idle and not Orphaned;
end;

function TLspClient.Working: Boolean;
begin
  Result := Stalled and (fRested < LspStallNotice);
end;

// Ends both threads and waits for the killed process, together at most
// LspStopLimit. A cancel only reaches a thread that is inside a pipe call at
// that moment, so it is repeated. Dispatches nothing, unlike TThread.WaitFor.
function TLspClient.EndThreads: Boolean;
var Limit: QWord;

  function Ended(Thread: TThread): Boolean;
  begin
    Result := WaitForSingleObject(Thread.Handle, 0) = WAIT_OBJECT_0;
    if not Result then CancelPipeIO(Thread.Handle);
  end;

begin
  Limit := GetTickCount64;
  if not fGaveUp then Inc(Limit, LspStopLimit);
  fReader.Terminate;
  fWriter.Terminate;
  repeat
    Result := Ended(fReader);
    Result := Ended(fWriter) and Result;
    if Result and (WaitForSingleObject(fProcess.hProcess, 0) = WAIT_OBJECT_0) then Exit;
    if GetTickCount64 >= Limit then begin
      fGaveUp := not Result; // the next call only looks
      Exit;
    end;
    if Result then WaitForSingleObject(fProcess.hProcess, 5)
    else if WaitForSingleObject(fWriter.Handle, 0) = WAIT_OBJECT_0 then WaitForSingleObject(fReader.Handle, 5)
    else WaitForSingleObject(fWriter.Handle, 5);
  until False;
end;
{$ENDIF}

procedure TLspClient.CloseHandles;
begin
  if fStdinWrite <> 0 then
    CloseHandle(fStdinWrite);
  if fStdoutRead <> 0 then
    CloseHandle(fStdoutRead);
  fStdinWrite := 0;
  fStdoutRead := 0;
end;

procedure TLspClient.Stop(TimeoutMs: Cardinal);
var
  Shutdown: TJSONObject;
begin
  {$IFDEF FPC}
  fClosing := True;
  DropLane;
  ForgetLoss;
  // This thread dispatches nothing from here on, so the reader must not wait for it.
  if Assigned(fReader) then TReaderThread(fReader).Close;
  {$ENDIF}
  if Assigned(fWriter) then begin
    if fRunning and (TimeoutMs > 0) then begin
      // shutdown request (its answer is not awaited) and exit notification
      Shutdown := TJSONObject.Create;
      Shutdown.AddPair('jsonrpc', '2.0');
      Shutdown.AddPair('id', {$IFDEF FPC}TJSONIntegerNumber{$ELSE}TJSONNumber{$ENDIF}.Create(fNextId));
      Inc(fNextId);
      Shutdown.AddPair('method', 'shutdown');
      Send(Shutdown);
      Notify('exit', nil);
    end;
    fRunning := False;
    fOutQueue.PushItem(nil); // stop marker for the writer
    if WaitForSingleObject(fProcess.hProcess, TimeoutMs) <> WAIT_OBJECT_0 then
      TerminateProcess(fProcess.hProcess, 1);
    {$IFDEF FPC}
    fPending.Clear;
    fReplyOwners.Clear;
    // The threads still use the pipes and this object: nothing is closed or freed.
    if not EndThreads then Exit;
    TThread.RemoveQueuedEvents(fWriter);
    {$ELSE}
    WaitForSingleObject(fProcess.hProcess, 5000);
    fWriter.WaitFor;
    {$ENDIF}
    FreeAndNil(fWriter);
    {$IFDEF FPC}fOutQueue.Clear;{$ENDIF}
  end;
  // The pipe is closed once the process is gone, so the reader finishes
  if Assigned(fReader) then begin
    {$IFNDEF FPC}fReader.WaitFor;{$ENDIF}
    TThread.RemoveQueuedEvents(fReader); // nothing may run after the client is gone
    FreeAndNil(fReader);
    {$IFDEF FPC}Dec(Connected);{$ENDIF}
  end;
  if fProcess.hProcess <> 0 then begin
    {$IFDEF FPC}
    if WaitForSingleObject(fProcess.hProcess, 0) = WAIT_TIMEOUT then
      TerminateProcess(fProcess.hProcess, 1);
    {$ENDIF}
    CloseHandle(fProcess.hProcess);
    CloseHandle(fProcess.hThread);
    FillChar(fProcess, SizeOf(fProcess), 0);
    {$IFDEF FPC}
    if fJob <> 0 then CloseHandle(fJob);
    fJob := 0;
    {$ENDIF}
  end;
  CloseHandles;
  fPending.Clear;
  {$IFDEF FPC}fReplyOwners.Clear;{$ENDIF}
  fRunning := False;
end;

procedure TLspClient.Send(Msg: TJSONObject{$IFDEF FPC}; Id: Integer = 0{$ENDIF});
var
  Body: String;
  BodyBytes, Header, Data: TBytes;
  {$IFDEF FPC}Used, Moved: Int64;{$ENDIF}
begin
  try
    Body := Msg.ToJSON;
  finally
    Msg.Free;
  end;
  if not fRunning {$IFDEF FPC}or fOverflow{$ENDIF} then
    Exit;
  LogMessage('->', Body);
  {$IFDEF FPC}
  BodyBytes := BytesOf(Body);
  Header := BytesOf('Content-Length: ' + IntToStr(Length(BodyBytes)) + #13#10#13#10);
  {$ELSE}
  BodyBytes := TEncoding.UTF8.GetBytes(Body);
  Header := TEncoding.ASCII.GetBytes('Content-Length: ' + IntToStr(Length(BodyBytes)) + #13#10#13#10);
  {$ENDIF}
  Data := Header + BodyBytes;
  {$IFDEF FPC}
  if fOutQueue.Backlog > LspBacklogHard then begin
    // The server has not read for a long time. Dropping one message would leave
    // it with wrong documents, so the connection ends and the session recovers
    // as after a crash: it starts a new server with the current buffers.
    Fail(Format('the server fell behind by %d MB of input', [LspBacklogHard div (1024 * 1024)]));
    Exit;
  end;
  if Assigned(LspProbe) then LspProbe(lsQueued, Id, Length(Data));
  // Before the server can read it. A child that only holds the pipes never does.
  if (fJob <> 0) and (WaitForSingleObject(fProcess.hProcess, 0) = WAIT_OBJECT_0) then begin
    Watch(nil);
    Measure(Used, Moved, fUnread);
    fUnheard := Received;
  end;
  fOutQueue.PushItem(Data, Id);
  if Id > 0 then fSent.AddOrSetValue(Id, fOutQueue.Order);
  {$ELSE}
  fOutQueue.PushItem(Data);
  {$ENDIF}
end;

{$IFDEF FPC}
// UI thread and reader.
function TLspClient.GetLane: ILspSideLane;
var Lane: Pointer;
begin
  Lane := fSideLane;
  if Assigned(LspSideProbe) then LspSideProbe(ssLane);
  Result := ILspSideLane(Lane);
end;

procedure TLspClient.SetLane(const Value: ILspSideLane);
var Old, Lane: ILspSideLane; Kept: Boolean;
begin
  Kept := Value = nil;
  for Lane in fKeptLanes do Kept := Kept or (Lane = Value);
  if not Kept then fKeptLanes := fKeptLanes + [Value];
  Old := ILspSideLane(fSideLane);
  System.InterlockedExchange(fSideLane, Pointer(Value));
  if Assigned(Old) and (Old <> Value) then Old.Down;
end;

procedure TLspClient.DropLane;
var Id: Integer; Lane: ILspSideLane;
begin
  Lane := GetLane;
  if Lane = nil then Exit;
  for Id in OwedIds do fOutQueue.Withdraw(Id);
  SetLane(nil);
end;

// In ascending order. The reader can free some of them meanwhile.
function TLspClient.OwedIds: TArray<Integer>;
var I: Integer; Slot: Int64;
begin
  Result := nil;
  for I := 0 to High(fOwed) do begin
    Slot := fOwed[I];
    if Slot <> 0 then Result := Result + [Integer(Slot shr 1)];
  end;
  TArrayHelper<Integer>.Sort(Result);
end;

// What is added meanwhile has a higher ID than anything that was sent.
function TLspClient.LastOwed(UpTo: Integer): Integer;
var I: Integer; Id: Int64;
begin
  Result := 0;
  for I := 0 to High(fOwed) do begin
    Id := fOwed[I] shr 1;
    if (Id > Result) and (Id <= UpTo) then Result := Id;
  end;
  if Assigned(LspSideProbe) then LspSideProbe(ssLastOwed);
end;

procedure TLspClient.DropOwed(UpTo: Integer);
var Id: Integer; Ids: TArray<Integer>; Lane: ILspSideLane; Loss: ILspSideLoss; Failure: TObject;
begin
  Ids := OwedIds;
  Lane := GetLane;
  if not Supports(Lane, ILspSideLoss, Loss) then Loss := nil;
  // A reply may still come in meanwhile. It then counts, and nothing below harms it.
  for Id in Ids do
    if Id <= UpTo then begin
      TakeBack(Id);
      Settle(Id);
    end;
  if Lane = nil then Exit;
  // Only local variables from here on: the client may be gone.
  Failure := nil;
  for Id in Ids do
    if Id <= UpTo then
      try
        if Assigned(Loss) then Loss.Lost(Id) else Lane.Unsent(Id);
      except
        if Failure = nil then Failure := TObject(AcquireExceptionObject);
      end;
  if Failure <> nil then raise Failure;
end;

// Any thread. No ID is used twice, so its slot can only be marked or freed meanwhile.
procedure TLspClient.Settle(RequestId: Integer);
var I: Integer; Slot: Int64;
begin
  for I := 0 to High(fOwed) do
    repeat
      Slot := fOwed[I];
      if Slot shr 1 <> RequestId then Break;
      if Assigned(LspSideProbe) then LspSideProbe(ssSettle);
      if InterlockedCompareExchange64(fOwed[I], 0, Slot) = Slot then Exit;
    until False;
end;

function TLspClient.SideOwed: Integer;
var I: Integer;
begin
  Result := 0;
  for I := 0 to High(fOwed) do if fOwed[I] <> 0 then Inc(Result);
end;

function TLspClient.SideRequest(const Method, Params: String): Integer;
var Body: String; Data: TBytes; Lane: ILspSideLane; Slot: Integer; Queued: Boolean;
begin
  Lane := GetLane;
  if not fRunning or fOverflow or (Lane = nil) or (fNextSideId = High(Integer)) or
     (Length(Params) > LspSideFrame) then Exit(0);
  Slot := 0;
  while (Slot < LspSideSlots) and (fOwed[Slot] <> 0) do Inc(Slot);
  if Slot = LspSideSlots then Exit(0);
  Result := fNextSideId;
  // Also if the queue refuses it: no number is used twice.
  Inc(fNextSideId);
  Body := '{"jsonrpc":"2.0","id":' + IntToStr(Result) + ',"method":"' + Method + '","params":' + Params + '}';
  Data := BytesOf('Content-Length: ' + IntToStr(Length(Body)) + #13#10#13#10 + Body);
  InterlockedExchange64(fOwed[Slot], Int64(Result) shl 1);
  Lane.Expect(Result);
  if Assigned(LspProbe) then LspProbe(lsQueued, Result, Length(Body));
  Queued := False;
  try
    Queued := fOutQueue.PushSide(Result, Data);
  finally
    // Also without memory for the queue.
    if not Queued then begin
      Settle(Result);
      Lane.Unsent(Result);
    end;
  end;
  if not Queued then Exit(0);
  LogMessage('->', Body);
end;

procedure TLspClient.SideCancel(RequestId: Integer);
var Lane: ILspSideLane;
begin
  if not TakeBack(RequestId) then Exit;
  Lane := GetLane;
  if Assigned(Lane) then Lane.Unsent(RequestId);
end;

function TLspClient.TakeBack(RequestId: Integer): Boolean;
var I: Integer; Tell: Boolean;
begin
  Result := fOutQueue.Withdraw(RequestId);
  if Result then begin
    Settle(RequestId);
    Exit;
  end;
  // Both the editor's preemption and the owner of the request come here.
  if RequestId <= 0 then Exit;
  // The answer can come at any moment. Whoever changes the slot first decides.
  Tell := False;
  for I := 0 to High(fOwed) do
    Tell := Tell or (InterlockedCompareExchange64(fOwed[I], Int64(RequestId) shl 1 or 1, Int64(RequestId) shl 1) = Int64(RequestId) shl 1);
  if Tell and fRunning then
    Notify('$/cancelRequest', TJSONObject.Create(['id', RequestId]));
end;

procedure TLspClient.Unpend(RequestId: Integer);
begin
  fPending.Remove(RequestId);
  if fPending.Count = 0 then fHurry.ResetEvent;
end;

procedure TLspClient.PreemptSide;
var Id: Integer; Lane: ILspSideLane;
begin
  Lane := GetLane;
  if Assigned(Lane) then
    for Id in Lane.Preempt do SideCancel(Id);
end;

procedure TLspClient.HurrySide;
begin
  fHurryTo := fNextSideId - 1;
end;

function TLspClient.Congested: Boolean;
begin
  Result := fOverflow or fOutQueue.Crowded;
end;

function TLspClient.OutboxIdle: Boolean;
begin
  Result := fOutQueue.Idle(False);
end;

function TLspClient.PendingCount: Integer;
begin
  Result := fPending.Count;
end;

function TLspClient.Load: TLspLoad;
begin
  if Assigned(fReader) then Result := TReaderThread(fReader).Load
  else Result := Default(TLspLoad);
  Result.OutBytes := fOutQueue.Backlog;
  Result.OutPeak := fOutQueue.Peak;
  Result.SideOutPeak := fOutQueue.SidePeak;
end;
{$ENDIF}

procedure TLspClient.Notify(const Method: String; Params: TJSONValue);
var
  Msg: TJSONObject;
begin
  Msg := TJSONObject.Create;
  Msg.AddPair('jsonrpc', '2.0');
  Msg.AddPair('method', Method);
  if Assigned(Params) then
    Msg.AddPair('params', Params);
  Send(Msg);
end;

{$IFDEF FPC}
procedure TLspClient.SendWaiting;
var Owner: TObject; Held, Next: THeldRequest; Msg: TJSONObject; Sent: TStringList;
begin
  Sent := TStringList.Create;
  try
    for Owner in fReplyOwners.Values do
      if (Owner is THeldRequest) and (THeldRequest(Owner).FMessage = nil) then Sent.Add(THeldRequest(Owner).FMethod);
    repeat
      Next := nil;
      for Owner in fReplyOwners.Values do begin
        if not (Owner is THeldRequest) then Continue;
        Held := THeldRequest(Owner);
        if Assigned(Held.FMessage) and (Sent.IndexOf(Held.FMethod) < 0) and
           ((Next = nil) or (Held.FId < Next.FId)) then Next := Held;
      end;
      if Next = nil then Break;
      Sent.Add(Next.FMethod);
      Msg := Next.FMessage;
      Next.FMessage := nil;
      NoteLspActivity;
      PreemptSide;
      Send(Msg, Next.FId);
    until False;
  finally Sent.Free end;
end;

function TLspClient.Waiting(RequestId: Integer): Boolean;
var Owner: TObject;
begin
  Result := fReplyOwners.TryGetValue(RequestId, Owner) and (Owner is THeldRequest) and
    Assigned(THeldRequest(Owner).FMessage);
end;

function TLspClient.DropAbandoned: Cardinal;
var Owner: TObject; Held: THeldRequest; Id: Integer; Late: TArray<Integer>; Age: QWord;
begin
  Result := 0;
  Late := nil;
  for Owner in fReplyOwners.Values do begin
    if not (Owner is THeldRequest) then Continue;
    Held := THeldRequest(Owner);
    if not Held.FGivenUp then Continue;
    Age := GetTickCount64 - Held.FSince;
    if Age >= LspGiveUpLimit then Late := Late + [Held.FId]
    else if (Result = 0) or (LspGiveUpLimit - Age < Result) then Result := LspGiveUpLimit - Age;
  end;
  if Late = nil then Exit;
  for Id in Late do begin
    Unpend(Id);
    fReplyOwners.Remove(Id);
  end;
  SendWaiting;
end;
{$ENDIF}

function TLspClient.Request(const Method: String; Params: TJSONValue; const OnResponse: TLspResponseProc
      {$IFDEF FPC}; Owner: TObject = nil; NoCancel: Boolean = False; Places: Boolean = False{$ENDIF}): Integer;
var
  Msg: TJSONObject;
  {$IFDEF FPC}Held: THeldRequest;{$ENDIF}
begin
  if not fRunning then begin
    Params.Free;
    {$IFDEF FPC}Owner.Free;{$ENDIF}
    Exit(0);
  end;
  {$IFDEF FPC}
  NoteLspActivity;
  PreemptSide;
  {$ENDIF}
  Result := fNextId;
  Msg := TJSONObject.Create;
  Msg.AddPair('jsonrpc', '2.0');
  Msg.AddPair('id', {$IFDEF FPC}TJSONIntegerNumber{$ELSE}TJSONNumber{$ENDIF}.Create(fNextId));
  Msg.AddPair('method', Method);
  if Assigned(Params) then
    Msg.AddPair('params', Params);
  Inc(fNextId);
  {$IFDEF FPC}
  if Places then fPlaces.Add(Result);
  if NoCancel and Assigned(OnResponse) then begin
    Held := THeldRequest.Create;
    Held.FClient := Self;
    Held.FId := Result;
    Held.FMethod := Method;
    Held.FMessage := Msg;
    Held.FOnResponse := OnResponse;
    Held.FReceiver := Owner;
    fPending.Add(Result, Held.Reply);
    fHurry.SetEvent;
    fReplyOwners.Add(Result, Held);
    SendWaiting;
    Exit;
  end;
  {$ENDIF}
  if Assigned(OnResponse) then begin
    fPending.Add(Result, OnResponse);
    {$IFDEF FPC}fHurry.SetEvent;
    if Assigned(Owner) then fReplyOwners.Add(Result, Owner);{$ENDIF}
  end else begin
    {$IFDEF FPC}Owner.Free;{$ENDIF}
  end;
  Send(Msg{$IFDEF FPC}, Result{$ENDIF});
end;

procedure TLspClient.Cancel(RequestId: Integer);
{$IFDEF FPC}var Owner: TObject; Held: THeldRequest;{$ENDIF}
begin
  if not fPending.ContainsKey(RequestId) then Exit;
  {$IFDEF FPC}
  if fReplyOwners.TryGetValue(RequestId, Owner) and (Owner is THeldRequest) then begin
    Held := THeldRequest(Owner);
    if Assigned(Held.FMessage) then begin // never sent
      Unpend(RequestId);
      fReplyOwners.Remove(RequestId);
    end else if not Held.FGivenUp then begin
      Held.FGivenUp := True;
      Held.FSince := GetTickCount64;
      FreeAndNil(Held.FReceiver);
    end;
    Exit;
  end;
  {$ENDIF}
  {$IFDEF FPC}Unpend(RequestId){$ELSE}fPending.Remove(RequestId){$ENDIF};
  {$IFDEF FPC}fReplyOwners.Remove(RequestId);{$ENDIF}
  if fRunning then
    Notify('$/cancelRequest', TJSONObject.Create.AddPair('id',
      {$IFDEF FPC}TJSONIntegerNumber{$ELSE}TJSONNumber{$ENDIF}.Create(RequestId)));
end;

procedure TLspClient.DispatchMessage(Msg: TJSONValue);
var
  Obj: TJSONObject;
  IdValue, Params, Res, Err: TJSONValue;
  Method, ErrText: String;
  Id: integer;
  Handler: TLspResponseProc;
  {$IFDEF FPC}Owner: TObject; Code: Integer;{$ENDIF}
  Reply: TJSONObject;
begin
  if not (Msg is TJSONObject) then
    Exit;
  Obj := TJSONObject(Msg);
  IdValue := Obj.GetValue('id');
  Method := '';
  Obj.TryGetValue<String>('method', Method);

  {$IFDEF FPC}
  // An ID with an answer is a reply, whatever else stands beside it.
  if Assigned(IdValue) and (Assigned(Obj.Find('result')) or Assigned(Obj.Find('error'))) then Method := '';
  {$ENDIF}

  if Method <> '' then begin
    if Assigned(IdValue) then begin
      // Preserve the server's ID type. Server IDs are separate from fPending.
      Reply := TJSONObject.Create;
      Reply.AddPair('jsonrpc', '2.0');
      Reply.AddPair('id', IdValue.Clone as TJSONValue);
      {$IFDEF FPC}
      Code := -32601;
      Res := nil;
      if Assigned(fOnRequest) then begin
        try
          Res := fOnRequest(Method, Obj.GetValue('params'), Code);
        except
          on E: Exception do Code := -32603;
        end;
      end;
      if Assigned(Res) then Reply.Add('result', Res)
      else begin
        case Code of
          -32601: ErrText := 'Method not found';
          -32602: ErrText := 'Invalid params';
          else begin Code := -32603; ErrText := 'Internal error' end;
        end;
        Reply.Add('error', TJSONObject.Create(['code',Code,'message',ErrText]));
      end;
      {$ELSE}
      Reply.AddPair('result', TJSONNull.Create);
      {$ENDIF}
      Send(Reply);
    end else if Assigned(fOnNotification) then begin
      Params := Obj.GetValue('params');
      fOnNotification(Method, Params);
    end;
    Exit;
  end;

  // A response to one of our requests
  if Assigned(IdValue) and (IdValue is TJSONNumber) then begin
    {$IFDEF FPC}
    if not ReplyId(IdValue, Id) or Waiting(Id) then Exit; // never sent, so it is no answer
    Answered(Id);
    {$ELSE}Id := TJSONNumber(IdValue).AsInt;{$ENDIF}
    if fPending.TryGetValue(Id, Handler) then begin
      {$IFDEF FPC}Unpend(Id){$ELSE}fPending.Remove(Id){$ENDIF};
      {$IFDEF FPC}
      // A callback can pump messages. EOF must not free its receiver mid-call.
      Owner := fReplyOwners.ExtractPair(Id).Value;
      try
      {$ENDIF}
      Res := Obj.GetValue('result');
      Err := Obj.GetValue('error');
      ErrText := '';
      if Assigned(Err) then begin
        if not (Err.TryGetValue<String>('message', ErrText)) then
          ErrText := Err.ToJSON;
        Handler(nil, ErrText);
      end else
        Handler(Res, '');
      {$IFDEF FPC}finally Owner.Free end;{$ENDIF}
    end;
  end;
end;

{$IFDEF FPC}
// The UI thread counts on before it sends a request.
function TLspClient.Given(Id: Integer): Boolean;
begin
  if Id >= LspSideIds then Result := Id < InterlockedExchangeAdd(fNextSideId, 0)
  else Result := (Id > 0) and (Id < InterlockedExchangeAdd(fNextId, 0));
end;

function LossInterval: Cardinal;
begin
  Result := LspLossQuiet div 5 + 1;
end;

procedure TLspClient.Answered(Id: Integer);
begin
  fSent.Remove(Id);
  // The receiver of this reply comes first, and it may free this client.
  if (fLosses > 0) and (Suspects <= fLosses) then TReaderThread(fReader).PostLast(ikSuspects);
end;

function TLspClient.Suspects: Integer;
var Id: Integer; Sent: TPair<Integer, Int64>;
begin
  Result := 0;
  for Sent in fSent do if (Sent.Value <= fSuspectTo) and (Sent.Key <> fHandshake) then Inc(Result);
  for Id in OwedIds do if Id <= fSuspectSide then Inc(Result);
end;

var
  LossTimers: TDictionary<PtrUInt, TLspClient>; // UI thread

procedure LossTimer(Wnd: HWND; Msg: UINT; Id: PtrUInt; Time: DWORD); stdcall;
var Client: TLspClient;
begin
  if LossTimers.TryGetValue(Id, Client) then Client.LossTick;
end;

procedure TLspClient.StopLossTimer;
begin
  if fLossTimer = 0 then Exit;
  KillTimer(0, fLossTimer);
  LossTimers.Remove(fLossTimer);
  fLossTimer := 0;
end;

procedure TLspClient.ReplyLost(const UpTo: Int64; SideUpTo: Integer; Sure: Boolean; const Why: String);
begin
  if UpTo > fSuspectTo then fSuspectTo := UpTo;
  if SideUpTo > fSuspectSide then fSuspectSide := SideUpTo;
  if Sure then Inc(fLosses);
  fLossWhy := Why;
  if Suspects <= fLosses then FailSuspects
  else if fLossTimer = 0 then begin
    fLossTimer := SetTimer(0, 0, LossInterval, TIMERPROC(@LossTimer));
    if fLossTimer = 0 then begin
      FailSuspects; // an error too early is better than none
      Exit;
    end;
    LossTimers.AddOrSetValue(fLossTimer, Self);
    fLossTick := GetTickCount64;
    fLossAge := 0;
    fLossQuiet := 0;
    fLossHeard := Received;
    Worked(fLossUse, 0);
  end;
end;

procedure TLspClient.LossTick;
var Elapsed, Step: QWord; Heard: Int64; Alive: Boolean;
begin
  // As in Poll: time in which this thread did not run proves nothing.
  Elapsed := GetTickCount64 - fLossTick;
  Inc(fLossTick, Elapsed);
  Step := Elapsed;
  if Step > 2 * LossInterval then Step := 2 * LossInterval;
  Heard := Received;
  Alive := Worked(fLossUse, Elapsed) or (Heard <> fLossHeard) or (Load.InboxCount > 0);
  fLossHeard := Heard;
  Inc(fLossAge, Step);
  if Alive then fLossQuiet := 0 else Inc(fLossQuiet, Step);
  if (Suspects > fLosses) and (fLossQuiet < LspLossQuiet) and (fLossAge < LspStallLimit) then Exit;
  StopLossTimer;
  TReaderThread(fReader).PostLast(ikSuspects); // may free this client
end;

procedure TLspClient.ForgetLoss;
begin
  StopLossTimer;
  fSuspectTo := 0;
  fSuspectSide := 0;
  fLosses := 0;
end;

procedure TLspClient.FailSuspects;
var UpTo: Int64; SideUpTo: Integer;
begin
  UpTo := fSuspectTo;
  SideUpTo := fSuspectSide;
  ForgetLoss;
  if fRunning and not fClosing then FailPending(UpTo, SideUpTo, fLossWhy);
end;

procedure TLspClient.BeforeDestruction;
begin
  if fGone <> nil then fGone^ := True;
  inherited;
end;

// A callback can pump messages, cancel or send requests, close the connection or
// free the client, so each request is looked up again when its turn comes. An
// exception does not keep the others from their error.
procedure TLspClient.FailPending(const UpTo: Int64; SideUpTo: Integer; const Why: String);
var
  Ids: TArray<Integer>;
  Sent: TPair<Integer, Int64>;
  Id: Integer;
  Handler: TLspResponseProc;
  Owner, Failure: TObject;
  Gone: Boolean;
  Outer: PBoolean;
begin
  Gone := False;
  Outer := fGone;
  fGone := @Gone;
  Failure := nil;
  Ids := nil;
  try
    // The lane may raise as well.
    try
      if SideUpTo > 0 then DropOwed(SideUpTo);
    except
      Failure := TObject(AcquireExceptionObject);
    end;
    // Only what was sent. A request that waits here is sent when the one before it
    // ends below, and can then be answered.
    if not Gone then
      for Sent in fSent do if (Sent.Value <= UpTo) and (Sent.Key <> fHandshake) then Ids := Ids + [Sent.Key];
    for Id in Ids do fSent.Remove(Id);
    TArrayHelper<Integer>.Sort(Ids);
    for Id in Ids do begin
      if not fPending.TryGetValue(Id, Handler) then Continue;
      Unpend(Id);
      Owner := fReplyOwners.ExtractPair(Id).Value;
      try
        try
          Handler(nil, Why);
        except
          if Failure = nil then Failure := TObject(AcquireExceptionObject);
        end;
      finally Owner.Free end;
      if Gone then Break;
    end;
  finally
    if not Gone then fGone := Outer
    else if Outer <> nil then Outer^ := True;
  end;
  if Failure <> nil then raise Failure;
end;
{$ENDIF}

procedure TLspClient.ReaderDone;
begin
  if not fRunning then Exit;
  fRunning := False;
  {$IFDEF FPC}DropLane;
  ForgetLoss;{$ENDIF}
  fPending.Clear;
  {$IFDEF FPC}fReplyOwners.Clear;{$ENDIF}
  if Assigned(fOnExit) then
    fOnExit(Self);
end;

initialization
  LogLock := TCriticalSection.Create;
  LogFile := GetEnvironmentVariable('LAPIS_LSP_LOG');
  {$IFDEF FPC}
  LossTimers := TDictionary<PtrUInt, TLspClient>.Create;
  LateReaders := TList<TReaderThread>.Create;
  NoText := NewLspText(0);
  {$ENDIF}

finalization
  {$IFDEF FPC}
  FreeAndNil(LossTimers);
  FreeAndNil(LateReaders);
  // A thread that did not end in time may still write to the log.
  if Connected = 0 then
  {$ENDIF}
  FreeAndNil(LogLock);

end.
