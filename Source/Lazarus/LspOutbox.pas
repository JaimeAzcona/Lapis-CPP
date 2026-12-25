// SPDX-License-Identifier: GPL-2.0-or-later
unit LspOutbox;

{$mode delphi}{$H+}

interface

uses Windows, SysUtils, Classes, SyncObjs, Generics.Collections;

const
  // Above the first limit the client holds back edits and refuses requests.
  // The second is for a server that has stopped reading: the connection fails.
  LspBacklogSoft = 16 * 1024 * 1024;
  LspBacklogHard = 256 * 1024 * 1024;
  // Bytes of graph requests that may wait, and the size of one of them.
  LspSideBacklog = 256 * 1024;
  LspSideFrame = 64 * 1024;

type
  // One UI producer, one pipe writer. A zero-length frame stops the writer.
  // Graph frames wait in a queue of their own, and the writer takes one only
  // when no editor frame is waiting. Waking a thread can cost the UI thread its
  // processor, so a graph frame does not wake the writer: a timer does, moments later.
  TLspOutbox = class
  private type
    TFrame = record Id: Integer; Order: Int64; Data: TBytes end;
  private
    FLock: TCriticalSection;
    FReady, FLater: THandle; // an editor frame, a graph frame
    FFrames: TQueue<TFrame>;
    FSide: TList<TFrame>;
    FBytes, FSideBytes, FWriting, FPeak, FSidePeak, FWritten: Int64;
    FOrder, FTaken: Int64;
    FSideTaken: Integer;
  public
    // The server process, if any. PopItem returns wrAbandoned once it has ended
    // and no frame is waiting. Set before the writer starts, then only by it.
    Server: THandle;
    // Producer thread, after a frame was queued.
    OnQueued: TNotifyEvent;
    constructor Create;
    destructor Destroy; override;
    procedure PushItem(const Data: TBytes; Id: Integer = 0);
    function PushSide(Id: Integer; const Data: TBytes): Boolean;
    // True if the graph frame was still waiting. It is then never written.
    function Withdraw(Id: Integer): Boolean;
    function PopItem(out Data: TBytes; out Id: Integer): TWaitResult;
    procedure Clear;
    // The last requests the writer has begun to write. No other can have been
    // answered. Editor requests count by Order, because one can be sent after a
    // later number; graph requests leave in the order of their IDs. Any thread.
    procedure Taken(out Order: Int64; out SideId: Integer);
    // Producer thread: of the last frame queued with an ID. Never used again.
    property Order: Int64 read FOrder;
    // Writer: the pipe took this many more bytes. Written is their sum, so that
    // a frame of any size shows progress before it is complete.
    procedure Wrote(Bytes: Integer);
    function Written: Int64;
    // Editor bytes queued or being written.
    function Backlog: Int64;
    // More than LspBacklogSoft waits, not counting the largest frame. One large
    // document is no sign of a slow server and must not block every command. A
    // second frame of its size counts, so at most one of them is let through.
    function Crowded: Boolean;
    // Nothing queued, nothing being written. Without Wait also False if the writer
    // has the lock at this moment.
    function Idle(Wait: Boolean = True): Boolean;
    property Peak: Int64 read FPeak;
    property SidePeak: Int64 read FSidePeak;
  end;

implementation

constructor TLspOutbox.Create;
begin
  inherited;
  FLock := TCriticalSection.Create;
  FReady := CreateEvent(nil, False, False, nil);
  FLater := CreateWaitableTimer(nil, False, nil);
  if (FReady = 0) or (FLater = 0) then RaiseLastOSError;
  FFrames := TQueue<TFrame>.Create;
  FSide := TList<TFrame>.Create;
end;

destructor TLspOutbox.Destroy;
begin
  FSide.Free;
  FFrames.Free;
  if FLater <> 0 then CloseHandle(FLater);
  if FReady <> 0 then CloseHandle(FReady);
  FLock.Free;
  inherited;
end;

procedure TLspOutbox.PushItem(const Data: TBytes; Id: Integer);
var Item: TFrame;
begin
  if Id > 0 then Inc(FOrder);
  Item.Id := Id;
  Item.Order := FOrder;
  Item.Data := Data;
  FLock.Enter;
  try
    FFrames.Enqueue(Item);
    Inc(FBytes, Length(Data));
    if FBytes + FWriting > FPeak then FPeak := FBytes + FWriting;
  finally FLock.Leave end;
  // After the lock, which the writer needs next.
  SetEvent(FReady);
  if Assigned(OnQueued) then OnQueued(Self);
end;

function TLspOutbox.PushSide(Id: Integer; const Data: TBytes): Boolean;
const Soon: Int64 = -10000; // 1 ms, rounded up to the next clock tick
var Item: TFrame; Due: Int64;
begin
  FLock.Enter;
  try
    Result := (Length(Data) > 0) and (Length(Data) <= LspSideFrame) and
      (FSideBytes + Length(Data) <= LspSideBacklog);
    if not Result then Exit;
    Item.Id := Id;
    Item.Order := 0;
    Item.Data := Data;
    FSide.Add(Item);
    Inc(FSideBytes, Length(Data));
    if FSideBytes > FSidePeak then FSidePeak := FSideBytes;
  finally FLock.Leave end;
  Due := Soon;
  // Without the timer the frame must still leave.
  if not SetWaitableTimer(FLater, Due, 0, nil, nil, False) then SetEvent(FReady);
  if Assigned(OnQueued) then OnQueued(Self);
end;

function TLspOutbox.Withdraw(Id: Integer): Boolean;
var I: Integer;
begin
  Result := False;
  FLock.Enter;
  try
    for I := 0 to FSide.Count - 1 do
      if FSide[I].Id = Id then begin
        Dec(FSideBytes, Length(FSide[I].Data));
        FSide.Delete(I);
        Exit(True);
      end;
  finally FLock.Leave end;
end;

function TLspOutbox.PopItem(out Data: TBytes; out Id: Integer): TWaitResult;
var Item: TFrame; Any: array[0..2] of THandle; Have: Boolean; Count: DWORD;
begin
  Any[0] := FReady;
  Any[1] := FLater;
  Any[2] := Server;
  if Server <> 0 then Count := 3 else Count := 2;
  Result := wrSignaled;
  repeat
    FLock.Enter;
    try
      FWriting := 0; // the previous frame is done
      Have := (FFrames.Count > 0) or (FSide.Count > 0);
      if FFrames.Count > 0 then begin
        Item := FFrames.Dequeue;
        Dec(FBytes, Length(Item.Data));
        FTaken := Item.Order;
      end else if FSide.Count > 0 then begin
        Item := FSide[0];
        FSide.Delete(0);
        Dec(FSideBytes, Length(Item.Data));
        FSideTaken := Item.Id;
      end;
      if Have then begin
        Data := Item.Data;
        Id := Item.Id;
        FWriting := Length(Data);
        Exit;
      end;
    finally FLock.Leave end;
    // A frame queued since then sets one of these.
    case WaitForMultipleObjects(Count, @Any, False, INFINITE) of
      WAIT_FAILED: Exit(wrError);
      WAIT_OBJECT_0 + 2: Exit(wrAbandoned);
    end;
  until False;
end;

procedure TLspOutbox.Taken(out Order: Int64; out SideId: Integer);
begin
  FLock.Enter;
  try
    Order := FTaken;
    SideId := FSideTaken;
  finally FLock.Leave end;
end;

function TLspOutbox.Backlog: Int64;
begin
  FLock.Enter;
  try Result := FBytes + FWriting finally FLock.Leave end;
end;

procedure TLspOutbox.Wrote(Bytes: Integer);
begin
  FLock.Enter;
  try Inc(FWritten, Bytes) finally FLock.Leave end;
end;

function TLspOutbox.Written: Int64;
begin
  FLock.Enter;
  try Result := FWritten finally FLock.Leave end;
end;

function TLspOutbox.Crowded: Boolean;
var Item: TFrame; Largest: Int64;
begin
  FLock.Enter;
  try
    Result := FBytes + FWriting > LspBacklogSoft;
    if not Result then Exit;
    Largest := FWriting;
    for Item in FFrames do
      if Length(Item.Data) > Largest then Largest := Length(Item.Data);
    Result := FBytes + FWriting - Largest > LspBacklogSoft;
  finally FLock.Leave end;
end;

function TLspOutbox.Idle(Wait: Boolean): Boolean;
begin
  if Wait then FLock.Enter else if not FLock.TryEnter then Exit(False);
  try Result := (FFrames.Count = 0) and (FSide.Count = 0) and (FWriting = 0) finally FLock.Leave end;
end;

procedure TLspOutbox.Clear;
begin
  // Called only after the writer has been joined.
  FFrames.Clear;
  FSide.Clear;
  FBytes := 0;
  FSideBytes := 0;
  FWriting := 0;
  ResetEvent(FReady);
  CancelWaitableTimer(FLater);
end;

end.
