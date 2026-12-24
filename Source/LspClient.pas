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
  {$IFDEF FPC}fpjson, FpcJsonAccess, SyncObjs, Generics.Collections, LspOutbox, LspFrames;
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
    // exactly one Receive or Dropped.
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

  // Highest and current sizes of everything the connection stores.
  TLspLoad = record
    InboxBytes, InboxPeak: Int64; // text of messages parsed but not dispatched
    InboxCost, InboxCostPeak: Int64; // estimated memory of those messages once parsed
    InboxCount, InboxMost: Integer;
    FramePeak: Integer; // one incomplete message
    OutBytes, OutPeak, SideOutPeak: Int64;
    Waits: Integer; // times the reader waited for the UI thread
    Rejected: Integer; // malformed headers, unusable or oversized bodies
    Skipped: Int64; // bytes read and dropped
  end;

  // For measurements only. Runs on the thread that does the work.
  TLspStage = (lsQueued, lsWritten, lsFrame, lsParsed, lsDispatch, lsHandled, lsFreed);
  TLspProbe = procedure(Stage: TLspStage; Id: Integer; Bytes: Int64);
  {$ELSE}
  TLspResponseProc = reference to procedure(Result: TJSONValue; const Error: String);
  TLspOutbox = TThreadedQueue<TBytes>;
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
    fClosing, fOverflow: Boolean;
    fExitReason: String;
    fSideLane: ILspSideLane;
    fNextSideId: Integer;
    // Graph requests the server has not answered yet, cancelled ones included.
    fOwed: TList<Integer>;
    fSideLock: TCriticalSection; // guards fSideLane and fOwed
    fHurry: TEvent; // set while an editor request waits for its answer
    {$ENDIF}
    {$IFDEF FPC}fOnRequest: TLspRequestHandler;{$ENDIF}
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
    // A reply arrived that nobody can be matched with. Graph requests up to this
    // ID stop being owed; their late replies are dropped.
    procedure DropOwed(UpTo: Integer);
    // Sends the requests that waited for an abandoned one, oldest first.
    procedure SendWaiting;
    {$ENDIF}
    procedure Send(Msg: TJSONObject{$IFDEF FPC}; Id: Integer = 0{$ENDIF}); // takes ownership
    procedure DispatchMessage(Msg: TJSONValue); // UI thread
    procedure ReaderDone; // UI thread
    procedure CloseHandles;
  public
    constructor Create;
    destructor Destroy; override;
    // Starts Exe with CommandLineArgs (already quoted as needed). Returns false with Error on failure.
    function Start(const Exe, CommandLineArgs, WorkDir: String; out Error: String): boolean;
    {$IFDEF FPC}
    // A launch worker owns a new client exclusively until BeginIO on the UI thread.
    function Launch(const Exe, CommandLineArgs, WorkDir: String; out Error: String): Boolean;
    procedure BeginIO;
    procedure BeginClose;
    function ReadyToFree(Force: Boolean): Boolean;
    {$ENDIF}
    // Polite shutdown (shutdown request + exit notification), then terminates the process if it is
    // still running after TimeoutMs. Safe to call more than once.
    procedure Stop(TimeoutMs: Cardinal = 2000);
    procedure Notify(const Method: String; Params: TJSONValue); // takes ownership of Params
    // Takes Params and (FPC) Owner, even when offline. Zero means not sent.
    function Request(const Method: String; Params: TJSONValue; const OnResponse: TLspResponseProc
      {$IFDEF FPC}; Owner: TObject = nil; NoCancel: Boolean = False{$ENDIF}): Integer;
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
    // offline, no lane, a frame over LspSideFrame, or too many of them waiting.
    function SideRequest(const Method, Params: String): Integer;
    // Takes the request back if it is still queued, else asks the server to stop.
    procedure SideCancel(RequestId: Integer);
    // Cancels all graph requests before the editor's next message.
    procedure PreemptSide;
    // Too much waits for the server: hold back edits and refuse requests.
    function Congested: Boolean;
    function OutboxIdle: Boolean;
    // Editor requests without an answer.
    function PendingCount: Integer;
    // Graph requests the server still owes a reply, cancelled ones included.
    function SideOwed: Integer;
    function Load: TLspLoad;
    property SideLane: ILspSideLane read GetLane write SetLane;
    // Why the connection ended, if the client knows. Valid in OnExit.
    property ExitReason: String read fExitReason;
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
  // Read from a graph reply before the reader pauses.
  SidePortion = 128 * 1024;

var
  LspProbe: TLspProbe = nil;
  // A server that takes none of the waiting input for this long is reported, then
  // ended and restarted. Variables only so that tests need not wait.
  LspStallNotice: Cardinal = 10000;
  LspStallLimit: Cardinal = 120000;
  // How long an abandoned request may hold back the next one of its method.
  LspGiveUpLimit: Cardinal = 60000;

// When the editor last asked a server for something or changed a document.
function LspActivity: QWord;
procedure NoteLspActivity;
{$ENDIF}

implementation

{$IFDEF FPC}
var LastActivity: QWord;

function LspActivity: QWord;
begin
  Result := LastActivity;
end;

procedure NoteLspActivity;
begin
  LastActivity := GetTickCount64;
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
    if (S[I] = '%') and (I + 2 <= Length(S)) then begin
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
  TInboxItem = record Value: TJSONValue; Bytes, Id: Integer end;

  TClientFramer = class(TLspFramer)
  private
    fReader: TThread;
    fLane: ILspSideLane;
    fId: Integer; // of the current body, 0 if unknown or not a reply
  protected
    function Route(P: PAnsiChar; Have, Need: Integer): TFrameRoute; override;
    function Wanted: Boolean; override;
    procedure Frame(var Body: String); override;
    procedure SideFrame(const Text: ILspText); override;
    procedure Skipped(Size: Integer); override;
    procedure Malformed; override;
    procedure Refuse(const Why: String);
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
    procedure Deliver;
    procedure Post(Value: TJSONValue; Bytes, Id: Integer);
    // Ends any wait for the UI thread. Later messages are dropped.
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
destructor TReaderThread.Destroy;
begin
  inherited;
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
end;

function TReaderThread.Load: TLspLoad;
begin
  fLock.Enter;
  try Result := fLoad finally fLock.Leave end;
end;

procedure TReaderThread.Post(Value: TJSONValue; Bytes, Id: Integer);
var Item: TInboxItem; Room: Boolean;
begin
  Item.Value := Value;
  Item.Bytes := Bytes;
  Item.Id := Id;
  repeat
    fLock.Enter;
    try
      if fClosed then begin
        Value.Free;
        Exit;
      end;
      // An empty inbox takes any message, so no size is ever refused here. A
      // callback that opens a dialog has left the inbox, so it cannot block it.
      Room := (fInbox.Count = 0) or
        ((fLoad.InboxBytes + Bytes <= LspInboxBytes) and (fInbox.Count < LspInboxCount));
      if Room then begin
        fInbox.Enqueue(Item);
        Inc(fLoad.InboxBytes, Bytes);
        fLoad.InboxCount := fInbox.Count;
        if fLoad.InboxBytes > fLoad.InboxPeak then fLoad.InboxPeak := fLoad.InboxBytes;
        if fLoad.InboxCount > fLoad.InboxMost then fLoad.InboxMost := fLoad.InboxCount;
      end else begin
        Inc(fLoad.Waits);
        fRoom.ResetEvent;
      end;
    finally fLock.Leave end;
    // The pipe fills meanwhile and the server waits. Nothing is lost or reordered.
    if not Room then fRoom.WaitFor(INFINITE);
  until Room;
  Queue(Deliver);
end;

procedure TReaderThread.Deliver;
var Item: TInboxItem;
begin
  fLock.Enter;
  try
    Item := fInbox.Dequeue;
    Dec(fLoad.InboxBytes, Item.Bytes);
    fLoad.InboxCount := fInbox.Count;
    fRoom.SetEvent;
  finally fLock.Leave end;
  try
    if Assigned(LspProbe) then LspProbe(lsDispatch, Item.Id, Item.Bytes);
    if fClient.Running then fClient.DispatchMessage(Item.Value);
    if Assigned(LspProbe) then LspProbe(lsHandled, Item.Id, Item.Bytes);
  finally Item.Value.Free end;
  if Assigned(LspProbe) then LspProbe(lsFreed, Item.Id, Item.Bytes);
end;

{ TClientFramer }

// The connection ended inside a reply. The lane still learns that it is over.
destructor TClientFramer.Destroy;
begin
  if Assigned(fLane) then fLane.Dropped(fId);
  inherited;
end;

function TClientFramer.Route(P: PAnsiChar; Have, Need: Integer): TFrameRoute;
var E: TLspEnvelope; Known: Boolean;
begin
  Known := (ReadEnvelope(P, P + Have, E) = jsOk) and E.HasId and E.HasAnswer and not E.HasMethod;
  if Known then fId := E.Id else fId := 0;
  if Known and (E.Id >= LspSideIds) then begin
    fLane := TReaderThread(fReader).fClient.GetLane;
    if Assigned(fLane) and fLane.Accept(E.Id, Need) then Result := frSide else Result := frSkip;
  end else if Need > LspFrameLimit then begin
    // Look for the ID as far as the framer allows, then give up on the body.
    if Known or E.HasMethod or (Have >= 16 * 1024) then Result := frSkip else Result := frUnknown;
  end else if Known or E.HasMethod or (Have = Need) then Result := frMain
  else Result := frUnknown;
end;

function TClientFramer.Wanted: Boolean;
begin
  Result := fLane.Wanted(fId);
end;

// The caller of a reply that cannot be used gets an error instead of silence.
procedure TClientFramer.Refuse(const Why: String);
var Reader: TReaderThread;
begin
  Reader := TReaderThread(fReader);
  Malformed;
  LogMessage('invalid', Why);
  if (fId > 0) and (fId < LspSideIds) then
    Reader.Post(TJSONObject.Create(['id', fId, 'error', TJSONObject.Create(['code', -32603, 'message', Why])]), 0, fId);
end;

procedure TClientFramer.Malformed;
var Reader: TReaderThread;
begin
  Reader := TReaderThread(fReader);
  Reader.fLock.Enter;
  try Inc(Reader.fLoad.Rejected) finally Reader.fLock.Leave end;
end;

procedure TClientFramer.Skipped(Size: Integer);
var Reader: TReaderThread;
begin
  Reader := TReaderThread(fReader);
  Reader.fLock.Enter;
  try Inc(Reader.fLoad.Skipped, Size) finally Reader.fLock.Leave end;
  if fId >= LspSideIds then begin
    if Assigned(fLane) then fLane.Dropped(fId);
    fLane := nil;
    Reader.fClient.Settle(fId);
  end else Refuse('The language server sent a reply that is too large.');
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

procedure TClientFramer.Frame(var Body: String);
var Value: TJSONValue; Id, Size: Integer;
begin
  Size := Length(Body);
  Id := fId;
  if Assigned(LspProbe) then LspProbe(lsFrame, Id, Size);
  LogMessage('<-', Body);
  if JsonDepth(PAnsiChar(Body), PAnsiChar(Body) + Size) > LspDepthLimit then begin
    Refuse('The language server sent a reply that is nested too deeply.');
    Exit;
  end;
  Value := nil;
  try
    Value := TJSONObject.ParseJSONValue(Body);
  except
    on E: Exception do begin
      LogMessage('invalid', E.Message);
      Refuse('The language server sent an invalid reply.');
      Exit;
    end;
  end;
  if Assigned(LspProbe) then LspProbe(lsParsed, Id, Size);
  if Assigned(Value) then TReaderThread(fReader).Post(Value, Size, Id);
end;

procedure TReaderThread.Execute;
var
  Chunk: array of Byte;
  Got: DWORD;
  Framer: TClientFramer;
  Portion: Integer;
begin
  Portion := 0;
  SetLength(Chunk, 64 * 1024);
  Framer := TClientFramer.Create;
  try
    Framer.fReader := Self;
    while not Terminated do begin
      if not ReadFile(fHandle, Chunk[0], Length(Chunk), Got, nil) or (Got = 0) then
        Break; // pipe closed: the server exited
      Framer.Feed(@Chunk[0], Got);
      // Megabytes at full speed slow the UI thread down by several ms. Nobody waits
      // for a graph reply, so it comes in portions until an editor request needs
      // the pipe. A pause lasts 1 to 16 ms.
      if not Framer.InSideBody then Portion := 0
      else begin
        Inc(Portion, Got);
        if Portion >= SidePortion then begin
          Portion := 0;
          fClient.fHurry.WaitFor(1);
        end;
      end;
      if Framer.Held > fLoad.FramePeak then fLoad.FramePeak := Framer.Held;
    end;
  finally
    Framer.Free;
    // Also after a failure here, such as no memory: the session restarts.
    Queue(fClient.ReaderDone);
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

procedure TWriterThread.Execute;
var
  Data: TBytes;
  Written, Offset: DWORD;
  {$IFDEF FPC}Id: Integer;{$ENDIF}
begin
  while fQueue.PopItem(Data{$IFDEF FPC}, Id{$ENDIF}) = wrSignaled do begin
    if Length(Data) = 0 then
      Break; // stop marker
    Offset := 0;
    while Offset < DWORD(Length(Data)) do begin
      if not WriteFile(fHandle, Data[Offset], DWORD(Length(Data)) - Offset, Written, nil) then
        Exit; // pipe closed
      Inc(Offset, Written);
    end;
    {$IFDEF FPC}if Assigned(LspProbe) then LspProbe(lsWritten, Id, Length(Data));{$ENDIF}
  end;
end;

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
  {$ELSE}fOutQueue := TLspOutbox.Create(1024, INFINITE, INFINITE);{$ENDIF}
  {$IFDEF FPC}
  fReplyOwners := TObjectDictionary<Integer, TObject>.Create([doOwnsValues]);
  fOwed := TList<Integer>.Create;
  fSideLock := TCriticalSection.Create;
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
  FreeAndNil(fOutQueue);
  FreeAndNil(fPending);
  {$IFDEF FPC}
  FreeAndNil(fReplyOwners);
  FreeAndNil(fOwed);
  FreeAndNil(fSideLock);
  FreeAndNil(fHurry);
  {$ENDIF}
  inherited;
end;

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
  if not CreateProcessW(nil, PWideChar(Cmd), nil, nil, True, CREATE_NO_WINDOW, nil,
    PWideChar(Dir), SI, fProcess) then begin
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
  Result := True;
end;

procedure TLspClient.BeginIO;
begin
  fClosing := False;
  fOverflow := False;
  fOwed.Clear;
  fReader := TReaderThread.Create(Self, fStdoutRead);
  {$ELSE}
  fReader := TReaderThread.Create(True);
  TReaderThread(fReader).fClient := Self;
  TReaderThread(fReader).fHandle := fStdoutRead;
  {$ENDIF}
  fWriter := TWriterThread.Create(True);
  TWriterThread(fWriter).fQueue := fOutQueue;
  TWriterThread(fWriter).fHandle := fStdinWrite;
  fReader.Start;
  fWriter.Start;
  fRunning := True;
  {$IFNDEF FPC}Result := True;{$ENDIF}
end;

{$IFDEF FPC}
procedure TLspClient.BeginClose;
begin
  fOnRequest := nil;
  fOnNotification := nil;
  fOnExit := nil;
  DropLane;
  fPending.Clear;
  fReplyOwners.Clear;
  if fRunning then Request('shutdown', nil, ShutdownReply);
end;

procedure TLspClient.ShutdownReply(Value: TJSONValue; const Error: String);
begin
  Notify('exit', nil);
  fRunning := False;
end;

function CancelPipeIO(Thread: THandle): BOOL; stdcall; external 'kernel32.dll' name 'CancelSynchronousIo';

function TLspClient.ReadyToFree(Force: Boolean): Boolean;
begin
  if fProcess.hProcess = 0 then Exit(True);
  if WaitForSingleObject(fProcess.hProcess, 0) <> WAIT_OBJECT_0 then begin
    // A launch abandoned before BeginIO has no protocol connection.
    if Force or not Assigned(fReader) then TerminateProcess(fProcess.hProcess, 1);
    Exit(False);
  end;
  if Assigned(fWriter) and not fClosing then begin
    fClosing := True;
    fOutQueue.PushItem(nil);
  end;
  // Another process may still hold an inherited pipe handle.
  if Force then begin
    if Assigned(fReader) then TReaderThread(fReader).Close;
    if Assigned(fReader) and not fReader.Finished then CancelPipeIO(fReader.Handle);
    if Assigned(fWriter) and not fWriter.Finished then CancelPipeIO(fWriter.Handle);
  end;
  Result := (not Assigned(fReader) or fReader.Finished) and
            (not Assigned(fWriter) or fWriter.Finished);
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
  DropLane;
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
    WaitForSingleObject(fProcess.hProcess, 5000);
    {$IFDEF FPC}
    if not fWriter.Finished then CancelPipeIO(fWriter.Handle);
    if Assigned(fReader) and not fReader.Finished then CancelPipeIO(fReader.Handle);
    {$ENDIF}
    fWriter.WaitFor;
    FreeAndNil(fWriter);
    {$IFDEF FPC}fOutQueue.Clear;{$ENDIF}
  end;
  // The pipe is closed once the process is gone, so the reader finishes
  if Assigned(fReader) then begin
    fReader.WaitFor;
    TThread.RemoveQueuedEvents(fReader); // nothing may run after the client is gone
    FreeAndNil(fReader);
  end;
  if fProcess.hProcess <> 0 then begin
    {$IFDEF FPC}
    if WaitForSingleObject(fProcess.hProcess, 0) = WAIT_TIMEOUT then
      TerminateProcess(fProcess.hProcess, 1);
    {$ENDIF}
    CloseHandle(fProcess.hProcess);
    CloseHandle(fProcess.hThread);
    FillChar(fProcess, SizeOf(fProcess), 0);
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
    fOverflow := True;
    LogMessage('overflow', 'the server does not read its input');
    TerminateProcess(fProcess.hProcess, 1);
    Exit;
  end;
  if Assigned(LspProbe) then LspProbe(lsQueued, Id, Length(Data));
  fOutQueue.PushItem(Data, Id);
  {$ELSE}
  fOutQueue.PushItem(Data);
  {$ENDIF}
end;

{$IFDEF FPC}
function TLspClient.GetLane: ILspSideLane;
begin
  fSideLock.Enter;
  try Result := fSideLane finally fSideLock.Leave end;
end;

procedure TLspClient.SetLane(const Value: ILspSideLane);
var Old: ILspSideLane;
begin
  fSideLock.Enter;
  try
    Old := fSideLane;
    fSideLane := Value;
  finally fSideLock.Leave end;
  if Assigned(Old) and (Old <> Value) then Old.Down;
end;

procedure TLspClient.DropLane;
var Id: Integer; Lane: ILspSideLane;
begin
  Lane := GetLane;
  if Lane = nil then Exit;
  for Id in fOwed.ToArray do fOutQueue.Withdraw(Id);
  SetLane(nil);
end;

procedure TLspClient.DropOwed(UpTo: Integer);
begin
end;

procedure TLspClient.Settle(RequestId: Integer);
begin
  fSideLock.Enter;
  try fOwed.Remove(RequestId) finally fSideLock.Leave end;
end;

function TLspClient.SideOwed: Integer;
begin
  fSideLock.Enter;
  try Result := fOwed.Count finally fSideLock.Leave end;
end;

function TLspClient.SideRequest(const Method, Params: String): Integer;
var Body: String; Lane: ILspSideLane;
begin
  Lane := GetLane;
  if not fRunning or fOverflow or (Lane = nil) or (fNextSideId = High(Integer)) or
     (Length(Params) > LspSideFrame) then Exit(0);
  Result := fNextSideId;
  Body := '{"jsonrpc":"2.0","id":' + IntToStr(Result) + ',"method":"' + Method + '","params":' + Params + '}';
  fSideLock.Enter;
  try fOwed.Add(Result) finally fSideLock.Leave end;
  Lane.Expect(Result);
  if Assigned(LspProbe) then LspProbe(lsQueued, Result, Length(Body));
  if not fOutQueue.PushSide(Result, BytesOf('Content-Length: ' + IntToStr(Length(Body)) + #13#10#13#10 + Body)) then begin
    Settle(Result);
    Lane.Unsent(Result);
    Exit(0);
  end;
  LogMessage('->', Body);
  Inc(fNextSideId);
end;

procedure TLspClient.SideCancel(RequestId: Integer);
var Lane: ILspSideLane; Owed: Boolean;
begin
  if fOutQueue.Withdraw(RequestId) then begin
    Settle(RequestId);
    Lane := GetLane;
    if Assigned(Lane) then Lane.Unsent(RequestId);
    Exit;
  end;
  fSideLock.Enter;
  try Owed := fOwed.Contains(RequestId) finally fSideLock.Leave end;
  if Owed and fRunning then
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

function TLspClient.Congested: Boolean;
begin
  Result := fOverflow or (fOutQueue.Backlog > LspBacklogSoft);
end;

function TLspClient.OutboxIdle: Boolean;
begin
  Result := fOutQueue.Idle;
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
      {$IFDEF FPC}; Owner: TObject = nil; NoCancel: Boolean = False{$ENDIF}): Integer;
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
    {$IFDEF FPC}Id := IdValue.AsInteger;{$ELSE}Id := TJSONNumber(IdValue).AsInt;{$ENDIF}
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

procedure TLspClient.ReaderDone;
begin
  if not fRunning then Exit;
  fRunning := False;
  {$IFDEF FPC}DropLane;{$ENDIF}
  fPending.Clear;
  {$IFDEF FPC}fReplyOwners.Clear;{$ENDIF}
  if Assigned(fOnExit) then
    fOnExit(Self);
end;

initialization
  LogLock := TCriticalSection.Create;
  LogFile := GetEnvironmentVariable('LAPIS_LSP_LOG');

finalization
  FreeAndNil(LogLock);

end.
