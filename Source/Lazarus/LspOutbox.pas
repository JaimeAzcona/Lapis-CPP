// SPDX-License-Identifier: GPL-2.0-or-later
unit LspOutbox;

{$mode delphi}{$H+}

interface

uses SysUtils, Classes, SyncObjs, Generics.Collections;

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
  // when no editor frame is waiting.
  TLspOutbox = class
  private type
    TFrame = record Id: Integer; Data: TBytes end;
  private
    FLock: TCriticalSection;
    FReady: TEvent;
    FFrames: TQueue<TFrame>;
    FSide: TList<TFrame>;
    FBytes, FSideBytes, FWriting, FPeak, FSidePeak: Int64;
    procedure Wake;
  public
    constructor Create;
    destructor Destroy; override;
    procedure PushItem(const Data: TBytes; Id: Integer = 0);
    function PushSide(Id: Integer; const Data: TBytes): Boolean;
    // True if the graph frame was still waiting. It is then never written.
    function Withdraw(Id: Integer): Boolean;
    function PopItem(out Data: TBytes; out Id: Integer): TWaitResult;
    procedure Clear;
    // Editor bytes queued or being written.
    function Backlog: Int64;
    // Nothing queued, nothing being written.
    function Idle: Boolean;
    property Peak: Int64 read FPeak;
    property SidePeak: Int64 read FSidePeak;
  end;

implementation

constructor TLspOutbox.Create;
begin
  inherited;
  FLock := TCriticalSection.Create;
  FReady := TEvent.Create(nil, True, False, '');
  FFrames := TQueue<TFrame>.Create;
  FSide := TList<TFrame>.Create;
end;

destructor TLspOutbox.Destroy;
begin
  FSide.Free;
  FFrames.Free;
  FReady.Free;
  FLock.Free;
  inherited;
end;

procedure TLspOutbox.Wake;
begin
  if (FFrames.Count = 0) and (FSide.Count = 0) then FReady.ResetEvent
  else FReady.SetEvent;
end;

procedure TLspOutbox.PushItem(const Data: TBytes; Id: Integer);
var Item: TFrame;
begin
  Item.Id := Id;
  Item.Data := Data;
  FLock.Enter;
  try
    FFrames.Enqueue(Item);
    Inc(FBytes, Length(Data));
    if FBytes + FWriting > FPeak then FPeak := FBytes + FWriting;
    Wake;
  finally FLock.Leave end;
end;

function TLspOutbox.PushSide(Id: Integer; const Data: TBytes): Boolean;
var Item: TFrame;
begin
  FLock.Enter;
  try
    Result := (Length(Data) > 0) and (Length(Data) <= LspSideFrame) and
      (FSideBytes + Length(Data) <= LspSideBacklog);
    if not Result then Exit;
    Item.Id := Id;
    Item.Data := Data;
    FSide.Add(Item);
    Inc(FSideBytes, Length(Data));
    if FSideBytes > FSidePeak then FSidePeak := FSideBytes;
    Wake;
  finally FLock.Leave end;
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
        Wake;
        Exit(True);
      end;
  finally FLock.Leave end;
end;

function TLspOutbox.PopItem(out Data: TBytes; out Id: Integer): TWaitResult;
var Item: TFrame;
begin
  // The writer is done with the previous frame.
  FLock.Enter;
  try FWriting := 0 finally FLock.Leave end;
  repeat
    Result := FReady.WaitFor(INFINITE);
    if Result <> wrSignaled then Exit;
    FLock.Enter;
    try
      if FFrames.Count > 0 then begin
        Item := FFrames.Dequeue;
        Dec(FBytes, Length(Item.Data));
      end else if FSide.Count > 0 then begin
        Item := FSide[0];
        FSide.Delete(0);
        Dec(FSideBytes, Length(Item.Data));
      end else Continue; // withdrawn after the event was seen
      Data := Item.Data;
      Id := Item.Id;
      FWriting := Length(Data);
      Wake;
      Exit;
    finally FLock.Leave end;
  until False;
end;

function TLspOutbox.Backlog: Int64;
begin
  FLock.Enter;
  try Result := FBytes + FWriting finally FLock.Leave end;
end;

function TLspOutbox.Idle: Boolean;
begin
  FLock.Enter;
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
  FReady.ResetEvent;
end;

end.
