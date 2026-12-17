// SPDX-License-Identifier: GPL-2.0-or-later
unit SpiderWorker;

{$mode delphi}{$H+}

interface

uses Classes, SysUtils, SyncObjs, SpiderStructure;

type
  // One producer (the UI). The worker owns models. Each scene has exactly one
  // reader, whose lease transfers to the retirement slot on a later UI turn.
  TSpiderWorker = class(TThread)
  private
    FWake: TEvent;
    FLock: TRTLCriticalSection;
    FLockReady: Boolean;
    FModel: TSpiderStructure;
    FInput: TSpiderCapture;
    FClosingInput: TSpiderCapture;
    FReady, FRetired, FClosingScene: TSpiderScene;
    FView: TSpiderView;
    FEpoch, FLayout, FStop, FSuspended: LongInt;
    FBuildingEpoch, FBuildingLayout: LongInt;
    FNeedView: Boolean;
    FPeak: Integer;
    FBusy, FError: String;
    constructor Create;
    function CancelBuild: Boolean;
    function CancelView: Boolean;
    procedure Build(Input: TSpiderCapture);
    procedure Publish(const View: TSpiderView);
    procedure Execute; override;
  public
    destructor Destroy; override;
    class function StartWorker: TSpiderWorker; static;
    class function Running: Boolean; static;
    procedure SetView(const View: TSpiderView; Visible: Boolean);
    function Submit(var Input: TSpiderCapture): Boolean;
    function Take(var Active: TSpiderScene; const View: TSpiderView; out Busy, ErrorText: String): Boolean;
    procedure Close(var Active: TSpiderScene; var Input: TSpiderCapture);
  end;

implementation

uses Math, SpiderGraph;

var WorkerReservation: LongInt;

constructor TSpiderWorker.Create;
begin
  inherited Create(True);
  InitCriticalSection(FLock);
  FLockReady := True;
  FWake := TEvent.Create(nil, False, False, '');
  Priority := tpLower;
end;

destructor TSpiderWorker.Destroy;
begin
  FModel.Free;
  FReady.Free;
  FRetired.Free;
  FClosingScene.Free;
  FClosingInput.Free;
  FInput.Free;
  FWake.Free;
  if FLockReady then DoneCriticalSection(FLock);
  inherited Destroy;
  InterlockedExchange(WorkerReservation, 0);
end;

class function TSpiderWorker.StartWorker: TSpiderWorker;
begin
  Result := nil;
  if (SpiderReservation > MaxWebBytes) or
     (InterlockedCompareExchange(WorkerReservation, SpiderReservation, 0) <> 0) then Exit;
  try
    Result := TSpiderWorker.Create;
    Result.FreeOnTerminate := True;
    Result.Start;
  except
    InterlockedExchange(WorkerReservation, 0);
    raise;
  end;
end;

class function TSpiderWorker.Running: Boolean;
begin
  Result := InterlockedCompareExchange(WorkerReservation, 0, 0) <> 0;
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
      if (FReady.View.Epoch = View.Epoch) and (FReady.View.Layout = View.Layout) then begin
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
    // The worker cannot destroy this event until it acquires the lock.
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

procedure TSpiderWorker.Build(Input: TSpiderCapture);
var Candidate, Retired: TSpiderStructure; OldBytes: Integer;
begin
  FBuildingEpoch := Input.Epoch;
  if CancelBuild then Exit;
  OldBytes := 0;
  if FModel <> nil then OldBytes := FModel.Graph.AccountedBytes;
  // The unused part of the lease remains reserved during freeze and resize.
  // Reclaim the retired store here, before taking another input from the queue.
  if OldBytes + SpiderStoreLimit > 2 * SpiderStoreLimit then Exit;
  Candidate := TSpiderStructure.Create;
  try
    if not Candidate.Build(Input, CancelBuild) or CancelBuild then Exit;
    FPeak := Max(FPeak, OldBytes + Candidate.Graph.AccountedBytes + Input.PeakBytes);
    Retired := FModel;
    FModel := Candidate;
    Candidate := nil;
    Retired.Free;
    EnterCriticalSection(FLock);
    try FNeedView := True finally LeaveCriticalSection(FLock) end;
  finally
    Candidate.Free;
  end;
end;

procedure TSpiderWorker.Publish(const View: TSpiderView);
var Scene, Obsolete: TSpiderScene;
begin
  if (FModel = nil) or (FModel.Epoch <> View.Epoch) then Exit;
  FBuildingEpoch := View.Epoch;
  FBuildingLayout := View.Layout;
  if CancelView then Exit;
  Scene := FModel.Project(View, CancelView);
  if Scene = nil then Exit;
  Obsolete := nil;
  try
    Scene.PeakAccounted := FPeak;
    EnterCriticalSection(FLock);
    try
      if not CancelView then begin
        Obsolete := FReady;
        FReady := Scene;
        Scene := nil;
      end;
    finally
      LeaveCriticalSection(FLock);
    end;
  finally
    Obsolete.Free;
    Scene.Free;
  end;
end;

procedure TSpiderWorker.Execute;
var Input: TSpiderCapture; Retired: TSpiderScene; View: TSpiderView;
    NeedView, Stopping: Boolean;
begin
  repeat
    Input := nil;
    EnterCriticalSection(FLock);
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
      LeaveCriticalSection(FLock);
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
        EnterCriticalSection(FLock);
        try FError := Copy(E.Message, 1, SpiderTextLimit)
        finally LeaveCriticalSection(FLock) end;
      end;
    end;
  until False;
end;

end.
