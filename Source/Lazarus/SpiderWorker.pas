// SPDX-License-Identifier: GPL-2.0-or-later
unit SpiderWorker;

{$mode delphi}{$H+}

interface

uses Classes, SysUtils, SyncObjs, SpiderStructure;

const
  SpiderReadyMessage = $8000 + $533; // WM_APP range

type
  TSpiderCheckpoint = (scBuild, scFreeze, scCancelAcknowledged, scReady);
  TSpiderObserver = procedure(Stage: TSpiderCheckpoint; Epoch: LongInt) of object;

  // One producer (the UI). The worker owns models. Each scene has exactly one
  // reader, whose lease transfers to the retirement slot on a later UI turn.
  TSpiderWorker = class(TThread)
  private
    FWake: TEvent;
    FLock: TRTLCriticalSection;
    FLockReady: Boolean;
    FMemory: TSpiderMemory;
    FObserver: TSpiderObserver;
    FFileAttributes: TSpiderFileAttributes;
    FModel: TSpiderStructure;
    FInput: TSpiderCapture;
    FClosingInput: TSpiderCapture;
    FReady, FRetired, FClosingScene: TSpiderScene;
    FView: TSpiderView;
    FEpoch, FLayout, FStop, FSuspended: LongInt;
    FBuildingEpoch, FBuildingLayout: LongInt;
    FNeedView: Boolean;
    FBusy, FError: String;
    FListener: THandle;
    constructor Create(Observer: TSpiderObserver; FileAttributes: TSpiderFileAttributes);
    function CancelBuild: Boolean;
    function PollBuild: Boolean;
    function PollFreeze: Boolean;
    function CancelView: Boolean;
    procedure Build(Input: TSpiderCapture);
    procedure Publish(const View: TSpiderView);
    procedure Execute; override;
    procedure RunMailbox;
  public
    destructor Destroy; override;
    class function StartWorker(Observer: TSpiderObserver = nil;
      FileAttributes: TSpiderFileAttributes = nil): TSpiderWorker; static;
    class procedure ReapRetired; static;
    class function Running: Boolean; static;
    class procedure WaitForShutdown; static;
    function NewCapture: TSpiderCapture;
    procedure SetView(const View: TSpiderView; Visible: Boolean);
    function Submit(var Input: TSpiderCapture): Boolean;
    function Take(var Active: TSpiderScene; const View: TSpiderView; out Busy, ErrorText: String): Boolean;
    procedure Close(var Active: TSpiderScene; var Input: TSpiderCapture);
    // Window that gets one SpiderReadyMessage for each delivered scene. The
    // message carries nothing, and the reader still takes the scene by Take.
    property Listener: THandle read FListener write FListener;
  end;

implementation

uses Windows, SpiderWorkerLock
  {$IFDEF SPIDER_MEMORY_AUDIT}, SpiderMemoryTrace{$ENDIF};

// The UI owns this slot until the native thread has exited. The worker
// releases graph data before exit, and the UI then closes the thread handle.
var CurrentWorker: TSpiderWorker;

constructor TSpiderWorker.Create(Observer: TSpiderObserver; FileAttributes: TSpiderFileAttributes);
begin
  inherited Create(True);
  InitCriticalSection(FLock);
  FLockReady := True;
  FWake := TEvent.Create(nil, False, False, '');
  FMemory := TSpiderMemory.Create;
  FObserver := Observer;
  FFileAttributes := FileAttributes;
  Priority := tpLower;
end;

destructor TSpiderWorker.Destroy;
begin
  FMemory.Free;
  FWake.Free;
  if FLockReady then DoneCriticalSection(FLock);
  inherited Destroy;
end;

class function TSpiderWorker.StartWorker(Observer: TSpiderObserver;
  FileAttributes: TSpiderFileAttributes): TSpiderWorker;
begin
  Result := nil;
  if Running or not SpiderFitsReservation(SpiderStoreLimit, SpiderStoreLimit) then Exit;
  CurrentWorker := TSpiderWorker.Create(Observer, FileAttributes);
  try
    CurrentWorker.Start;
  except
    FreeAndNil(CurrentWorker);
    raise;
  end;
  Result := CurrentWorker;
end;

class procedure TSpiderWorker.ReapRetired;
begin
  if (CurrentWorker <> nil) and (CurrentWorker.FStop <> 0) and
     (WaitForSingleObject(CurrentWorker.Handle, 0) = WAIT_OBJECT_0) then begin
    FreeAndNil(CurrentWorker);
    {$IFDEF SPIDER_MEMORY_AUDIT}
    TraceSpiderMemory('worker_reaped');
    TraceRetainedSpiderBitmap('bitmap_at_reap');
    {$ENDIF}
  end;
end;

class function TSpiderWorker.Running: Boolean;
begin
  ReapRetired;
  Result := CurrentWorker <> nil;
end;

class procedure TSpiderWorker.WaitForShutdown;
begin
  if CurrentWorker = nil then Exit;
  Assert(CurrentWorker.FStop <> 0);
  // The worker owns its graph until it exits. Reap it before finalizing RTL.
  if WaitForSingleObject(CurrentWorker.Handle, INFINITE) <> WAIT_OBJECT_0 then
    RaiseLastOSError;
  ReapRetired;
end;

function TSpiderWorker.NewCapture: TSpiderCapture;
begin
  Result := TSpiderCapture.Create(FMemory);
end;

procedure TSpiderWorker.SetView(const View: TSpiderView; Visible: Boolean);
begin
  EnterCriticalSection(FLock);
  try
    InterlockedExchange(FEpoch, View.Epoch);
    InterlockedExchange(FLayout, View.Layout);
    InterlockedExchange(FSuspended, Ord(not Visible));
    FView := View;
    FNeedView := Visible;
    FError := '';
  finally
    LeaveCriticalSection(FLock);
  end;
  FWake.SetEvent;
end;

function TSpiderWorker.Submit(var Input: TSpiderCapture): Boolean;
begin
  EnterCriticalSection(FLock);
  try
    Result := FInput = nil;
    if Result then begin
      FInput := Input;
      Input := nil;
      FBusy := 'Building structural inventory';
    end;
  finally
    LeaveCriticalSection(FLock);
  end;
  if Result then FWake.SetEvent;
end;

function TSpiderWorker.Take(var Active: TSpiderScene; const View: TSpiderView; out Busy, ErrorText: String): Boolean;
var Retire: Boolean;
begin
  Result := False;
  Retire := False;
  EnterCriticalSection(FLock);
  try
    Busy := FBusy;
    ErrorText := FError;
    if (FReady <> nil) and (FRetired = nil) then begin
      if (FReady.View.Epoch = View.Epoch) and (FReady.View.Layout = View.Layout) and
         (View.Epoch = FEpoch) and (View.Layout = FLayout) and (FSuspended = 0) then begin
        FRetired := Active;
        Active := FReady;
        Result := True;
      end else
        FRetired := FReady;
      FReady := nil;
      Retire := True;
    end;
  finally
    LeaveCriticalSection(FLock);
  end;
  if Retire then FWake.SetEvent;
end;

procedure TSpiderWorker.Close(var Active: TSpiderScene; var Input: TSpiderCapture);
begin
  EnterCriticalSection(FLock);
  try
    FClosingInput := Input;
    Input := nil;
    FClosingScene := Active;
    Active := nil;
    InterlockedExchange(FStop, 1);
    FWake.SetEvent;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TSpiderWorker.CancelBuild: Boolean;
begin
  Result := (InterlockedCompareExchange(FStop, 0, 0) <> 0) or
    (InterlockedCompareExchange(FSuspended, 0, 0) <> 0) or
    (InterlockedCompareExchange(FEpoch, 0, 0) <> FBuildingEpoch);
end;

function TSpiderWorker.CancelView: Boolean;
begin
  Result := CancelBuild or (InterlockedCompareExchange(FLayout, 0, 0) <> FBuildingLayout);
end;

function TSpiderWorker.PollBuild: Boolean;
begin
  if Assigned(FObserver) then FObserver(scBuild, FBuildingEpoch);
  Result := CancelBuild;
  if Result and Assigned(FObserver) then FObserver(scCancelAcknowledged, FBuildingEpoch);
end;

function TSpiderWorker.PollFreeze: Boolean;
begin
  if Assigned(FObserver) then FObserver(scFreeze, FBuildingEpoch);
  Result := CancelBuild;
  if Result and Assigned(FObserver) then FObserver(scCancelAcknowledged, FBuildingEpoch);
end;

procedure TSpiderWorker.Build(Input: TSpiderCapture);
var Candidate, Retired: TSpiderStructure; OldBytes, Previous: Integer;
begin
  FBuildingEpoch := Input.Epoch;
  if CancelBuild then Exit;
  OldBytes := 0;
  if FModel <> nil then OldBytes := FModel.Graph.AccountedBytes;
  // The unused part of the lease remains reserved during freeze and resize.
  // Reclaim the retired store here, before taking another input from the queue.
  if not SpiderFitsReservation(OldBytes, SpiderStoreLimit) then
    raise Exception.Create('The current graph leaves too little memory for a new one. Close and reopen Spiderweb.');
  {$IFDEF SPIDER_MEMORY_AUDIT}
  TraceSpiderMemory('build', Input.Epoch, Ord(Input.Preview), OldBytes, Input.Count);
  {$ENDIF}
  Candidate := TSpiderStructure.Create(FMemory, FFileAttributes);
  try
    if not Candidate.Build(Input, PollBuild, PollFreeze) then Exit;
    {$IFDEF SPIDER_MEMORY_AUDIT}
    TraceSpiderMemory('stores', Input.Epoch, Ord(Input.Preview), OldBytes, Candidate.Graph.AccountedBytes);
    {$ENDIF}
    Previous := EnterSpiderWorkerLock(FLock);
    try
      if CancelBuild then Exit;
      Retired := FModel;
      FModel := Candidate;
      Candidate := nil;
      FNeedView := True;
    finally
      LeaveSpiderWorkerLock(FLock, Previous);
    end;
    Retired.Free;
  finally
    {$IFDEF SPIDER_MEMORY_AUDIT}
    TraceSpiderMemory('build_end', Input.Epoch, Ord(Input.Preview), Ord(Candidate <> nil));
    {$ENDIF}
    Candidate.Free;
    {$IFDEF SPIDER_MEMORY_AUDIT}
    TraceSpiderMemory('build_freed', Input.Epoch, Ord(Input.Preview));
    {$ENDIF}
  end;
end;

procedure TSpiderWorker.Publish(const View: TSpiderView);
var Scene, Obsolete: TSpiderScene; Delivered: Boolean; Previous: LongInt;
begin
  if (FModel = nil) or (FModel.Epoch <> View.Epoch) then Exit;
  FBuildingEpoch := View.Epoch;
  FBuildingLayout := View.Layout;
  if CancelView then Exit;
  Scene := FModel.Project(View, CancelView);
  if Scene = nil then Exit;
  Obsolete := nil;
  Delivered := False;
  try
    Scene.PeakAccounted := FMemory.Peak;
    Scene.PeakCapture := FMemory.CapturePeak;
    Previous := EnterSpiderWorkerLock(FLock);
    try
      if not CancelView then begin
        Obsolete := FReady;
        FReady := Scene;
        Scene := nil;
        Delivered := True;
      end;
    finally
      LeaveSpiderWorkerLock(FLock, Previous);
    end;
  finally
    Obsolete.Free;
    Scene.Free;
  end;
  if Delivered and (FListener <> 0) then PostMessageW(FListener, SpiderReadyMessage, 0, 0);
  if Delivered and Assigned(FObserver) then FObserver(scReady, View.Epoch);
end;

procedure TSpiderWorker.Execute;
begin
  try
    RunMailbox;
  finally
    FModel.Free;
    FReady.Free;
    FRetired.Free;
    FClosingScene.Free;
    FClosingInput.Free;
    FInput.Free;
  end;
end;

procedure TSpiderWorker.RunMailbox;
var Input: TSpiderCapture; Retired: TSpiderScene; View: TSpiderView;
    NeedView, Stopping: Boolean; Previous: LongInt;
begin
  repeat
    Input := nil;
    Previous := EnterSpiderWorkerLock(FLock);
    try
      Stopping := FStop <> 0;
      Retired := FRetired;
      FRetired := nil;
      NeedView := FNeedView;
      FNeedView := False;
      View := FView;
      if not Stopping and not NeedView and (FReady = nil) then begin
        Input := FInput;
        FInput := nil;
      end;
      if (Input = nil) and not NeedView then FBusy := '';
    finally
      LeaveSpiderWorkerLock(FLock, Previous);
    end;
    Retired.Free;
    if Stopping then Exit;
    try
      if NeedView then Publish(View)
      else if Input <> nil then begin
        try Build(Input) finally Input.Free end;
      end else
        FWake.WaitFor(INFINITE);
    except
      on E: Exception do begin
        Previous := EnterSpiderWorkerLock(FLock);
        try FError := Copy(E.Message, 1, SpiderTextLimit)
        finally LeaveSpiderWorkerLock(FLock, Previous) end;
      end;
    end;
  until False;
end;

end.
