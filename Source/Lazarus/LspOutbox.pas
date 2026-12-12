// SPDX-License-Identifier: GPL-2.0-or-later
unit LspOutbox;

{$mode delphi}{$H+}

interface

uses SysUtils, Classes, SyncObjs, Generics.Collections;

type
  // One UI producer, one pipe writer. A zero-length frame stops the writer.
  TLspOutbox = class
  private
    FLock: TCriticalSection;
    FReady: TEvent;
    FFrames: TQueue<TBytes>;
  public
    constructor Create;
    destructor Destroy; override;
    procedure PushItem(const Data: TBytes);
    function PopItem(out Data: TBytes): TWaitResult;
    procedure Clear;
  end;

implementation

constructor TLspOutbox.Create;
begin
  inherited;
  FLock := TCriticalSection.Create;
  FReady := TEvent.Create(nil, True, False, '');
  FFrames := TQueue<TBytes>.Create;
end;

destructor TLspOutbox.Destroy;
begin
  FFrames.Free;
  FReady.Free;
  FLock.Free;
  inherited;
end;

procedure TLspOutbox.PushItem(const Data: TBytes);
begin
  FLock.Enter;
  try
    FFrames.Enqueue(Data);
    FReady.SetEvent;
  finally FLock.Leave end;
end;

function TLspOutbox.PopItem(out Data: TBytes): TWaitResult;
begin
  Result := FReady.WaitFor(INFINITE);
  if Result <> wrSignaled then Exit;
  FLock.Enter;
  try
    Data := FFrames.Dequeue;
    if FFrames.Count = 0 then FReady.ResetEvent;
  finally FLock.Leave end;
end;

procedure TLspOutbox.Clear;
begin
  // Called only after the writer has been joined.
  FFrames.Clear;
  FReady.ResetEvent;
end;

end.
