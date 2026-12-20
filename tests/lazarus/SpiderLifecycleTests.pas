// SPDX-License-Identifier: GPL-2.0-or-later
unit SpiderLifecycleTests;

{$mode delphi}{$H+}

interface

uses Windows;

type
  TSpiderCheck = procedure(OK: Boolean; const Name: String);
  TSpiderResources = record
    PrivateBytes, WorkingSet, PeakWorkingSet: PtrUInt;
    Handles, GDI, UserObjects: DWORD;
  end;

function SpiderResources: TSpiderResources;
procedure ReportSpiderResources(const LabelText: String; const R: TSpiderResources);
procedure TestSpiderWorker(Check: TSpiderCheck);

implementation

uses Classes, SysUtils, Math, MMSystem, SyncObjs, SpiderStructure, SpiderWorker;

type
  TProcessMemory = record
    Size, Faults: DWORD;
    PeakWS, WS, PeakPaged, Paged, PeakNonPaged, NonPaged, Pagefile, PeakPagefile,
      PrivateBytes: PtrUInt;
  end;

  TWorkerGate = class
    Arrived, Resume, Acknowledged: TEvent;
    Stage: TSpiderCheckpoint;
    Epoch, Polls: Integer;
    ReadyCount: LongInt;
    AcknowledgedAt: QWord;
    constructor Create(AStage: TSpiderCheckpoint; AEpoch, APolls: Integer);
    destructor Destroy; override;
    procedure Observe(AtStage: TSpiderCheckpoint; AtEpoch: LongInt);
  end;

  TResourceSampler = class(TThread)
    Peak: TSpiderResources;
    Count: Integer;
    MaxGapMs: Double;
    procedure Execute; override;
  end;

function ProcessMemory(Process: THandle; var Info: TProcessMemory; Size: DWORD): LongBool;
  stdcall; external 'psapi.dll' name 'GetProcessMemoryInfo';
function ProcessHandles(Process: THandle; out Handles: DWORD): LongBool;
  stdcall; external 'kernel32.dll' name 'GetProcessHandleCount';

function SpiderResources: TSpiderResources;
var Info: TProcessMemory; Process: THandle;
begin
  Process := GetCurrentProcess;
  Info.Size := SizeOf(Info);
  if not ProcessMemory(Process, Info, Info.Size) or
     not ProcessHandles(Process, Result.Handles) then RaiseLastOSError;
  Result.PrivateBytes := Info.PrivateBytes;
  Result.WorkingSet := Info.WS;
  Result.PeakWorkingSet := Info.PeakWS;
  Result.GDI := GetGuiResources(Process, 0);
  Result.UserObjects := GetGuiResources(Process, 1);
end;

procedure ReportSpiderResources(const LabelText: String; const R: TSpiderResources);
begin
  WriteLn('RESOURCE ', LabelText, ' private=', R.PrivateBytes, ' ws=', R.WorkingSet,
    ' process_peak_ws=', R.PeakWorkingSet, ' handles=', R.Handles,
    ' gdi=', R.GDI, ' user=', R.UserObjects);
end;

procedure TResourceSampler.Execute;
var Sample: TSpiderResources; Previous, Now, Frequency: Int64;
begin
  if timeBeginPeriod(1) <> TIMERR_NOERROR then raise Exception.Create('Cannot set sample timer resolution');
  try
    QueryPerformanceFrequency(Frequency);
    QueryPerformanceCounter(Previous);
    while not Terminated do begin
      QueryPerformanceCounter(Now);
      MaxGapMs := Max(MaxGapMs, (Now - Previous) * 1000.0 / Frequency);
      Previous := Now;
      Sample := SpiderResources;
      Peak.PrivateBytes := Max(Peak.PrivateBytes, Sample.PrivateBytes);
      Peak.WorkingSet := Max(Peak.WorkingSet, Sample.WorkingSet);
      Peak.PeakWorkingSet := Sample.PeakWorkingSet;
      Peak.Handles := Max(Peak.Handles, Sample.Handles);
      Peak.GDI := Max(Peak.GDI, Sample.GDI);
      Peak.UserObjects := Max(Peak.UserObjects, Sample.UserObjects);
      Inc(Count);
      Sleep(3);
    end;
  finally
    timeEndPeriod(1);
  end;
end;

constructor TWorkerGate.Create(AStage: TSpiderCheckpoint; AEpoch, APolls: Integer);
begin
  inherited Create;
  Stage := AStage;
  Epoch := AEpoch;
  Polls := APolls;
  Arrived := TEvent.Create(nil, True, False, '');
  Resume := TEvent.Create(nil, True, False, '');
  Acknowledged := TEvent.Create(nil, True, False, '');
end;

destructor TWorkerGate.Destroy;
begin
  Acknowledged.Free;
  Resume.Free;
  Arrived.Free;
  inherited Destroy;
end;

procedure TWorkerGate.Observe(AtStage: TSpiderCheckpoint; AtEpoch: LongInt);
begin
  if AtEpoch <> Epoch then Exit;
  if AtStage = scReady then InterlockedIncrement(ReadyCount);
  if AtStage = scCancelAcknowledged then begin
    AcknowledgedAt := GetTickCount64;
    Acknowledged.SetEvent;
  end;
  if AtStage <> Stage then Exit;
  Dec(Polls);
  if Polls <> 0 then Exit;
  Arrived.SetEvent;
  if Resume.WaitFor(15000) <> wrSignaled then raise Exception.Create('Worker test gate timed out');
end;

procedure CaptureRoot(Input: TSpiderCapture; Epoch: Integer; Large: Boolean);
var Root: TSpiderRoot; Item: TSpiderItem; I: Integer; FolderTail: String;
begin
  Input.Epoch := Epoch;
  Root := Default(TSpiderRoot);
  Root.Kind := srOpen;
  Root.Title := 'Root ' + IntToStr(Epoch);
  Root.Path := Root.Title;
  Item := Default(TSpiderItem);
  Item.Root := Input.AddRoot(Root);
  if not Large then Exit;
  // Long, unique nested paths exercise both the store and capture limits
  // without involving disk enumeration or language sessions.
  FolderTail := StringReplace(StringOfChar('x', 48), 'xxx', '\group', [rfReplaceAll]);
  for I := 1 to SpiderItemLimit do begin
    if I mod 4 = 0 then begin
      Item.Kind := siMember;
      Item.Path := 'C:\LapisSpiderFixture\' + IntToStr(I) + '.cpp';
    end else begin
      Item.Kind := siFolder;
      Item.Path := IntToStr(I) + FolderTail;
    end;
    Item.Caption := StringOfChar('a', 512);
    Input.Add(Item);
    if Input.Omitted <> 0 then Break;
  end;
end;

procedure SendCapture(Worker: TSpiderWorker; var Input: TSpiderCapture);
begin
  if not Worker.Submit(Input) then raise Exception.Create('Worker did not accept test capture');
end;

procedure AwaitScene(Worker: TSpiderWorker; var Scene: TSpiderScene; const View: TSpiderView);
var Deadline: QWord; Busy, ErrorText: String;
begin
  Deadline := GetTickCount64 + 8000;
  repeat
    if Worker.Take(Scene, View, Busy, ErrorText) then Exit;
    if ErrorText <> '' then raise Exception.Create(ErrorText);
    Sleep(1);
  until GetTickCount64 >= Deadline;
  raise Exception.CreateFmt('Timed out waiting for Spiderweb epoch %d', [View.Epoch]);
end;

procedure DisposeWorker(var Worker: TSpiderWorker; var Scene: TSpiderScene; var Input: TSpiderCapture);
begin
  if Worker = nil then Exit;
  Worker.Close(Scene, Input);
  Worker := nil;
end;

procedure TestCancellation(Check: TSpiderCheck; Stage: TSpiderCheckpoint; Close: Boolean);
var Worker: TSpiderWorker; Gate: TWorkerGate; Input: TSpiderCapture; Scene: TSpiderScene;
    View: TSpiderView; Started, Stopped: QWord; LabelText: String;
begin
  Worker := nil;
  Input := nil;
  Scene := nil;
  View := Default(TSpiderView);
  View.Epoch := 1;
  if Close then LabelText := 'shutdown during freeze' else LabelText := 'root change during build';
  Gate := TWorkerGate.Create(Stage, View.Epoch, 4);
  try
    Worker := TSpiderWorker.StartWorker(Gate.Observe);
    if Worker = nil then raise Exception.Create('Cannot start cancellation worker');
    Worker.SetView(View, True);
    Input := Worker.NewCapture;
    CaptureRoot(Input, View.Epoch, True);
    SendCapture(Worker, Input);
    if Gate.Arrived.WaitFor(8000) <> wrSignaled then raise Exception.Create('Cancellation gate not reached');
    Started := GetTickCount64;
    if Close then DisposeWorker(Worker, Scene, Input)
    else begin
      Inc(View.Epoch);
      Worker.SetView(View, True);
    end;
    if Close then
      Check(TSpiderWorker.StartWorker = nil, 'closed worker retains its reservation while cancellation drains');
    Gate.Resume.SetEvent;
    if Gate.Acknowledged.WaitFor(2000) <> wrSignaled then raise Exception.Create('Cancellation was not acknowledged');
    Check(Gate.AcknowledgedAt - Started <= 100, LabelText + ' acknowledges cancellation within 100 ms');
    WriteLn('TIMING ', LabelText, ' ack_ms=', Gate.AcknowledgedAt - Started);
    if Close then begin
      TSpiderWorker.WaitForShutdown;
      Stopped := GetTickCount64 - Started;
      WriteLn('TIMING ', LabelText, ' stop_ms=', Stopped);
      Check((Stopped <= 250) and not TSpiderWorker.Running, LabelText + ' retires its thread within 250 ms');
    end else begin
      Input := Worker.NewCapture;
      CaptureRoot(Input, View.Epoch, False);
      SendCapture(Worker, Input);
      AwaitScene(Worker, Scene, View);
      Stopped := GetTickCount64 - Started;
      WriteLn('TIMING ', LabelText, ' replacement_ms=', Stopped);
      Check((Stopped <= 250) and (Scene.View.Epoch = 2) and (Scene.Nodes[1].Title = 'Root 2'),
        LabelText + ' discards the cancelled model and delivers the replacement within 250 ms');
    end;
    Check(InterlockedCompareExchange(Gate.ReadyCount, 0, 0) = 0,
      LabelText + ' never publishes the cancelled epoch');
  finally
    Gate.Resume.SetEvent;
    DisposeWorker(Worker, Scene, Input);
    TSpiderWorker.WaitForShutdown;
    Gate.Free;
  end;
end;

procedure TestStaleReady(Check: TSpiderCheck);
var Worker: TSpiderWorker; Gate: TWorkerGate; Input: TSpiderCapture; Scene: TSpiderScene;
    View, Old: TSpiderView; Busy, ErrorText: String;
begin
  Worker := nil;
  Input := nil;
  Scene := nil;
  Gate := TWorkerGate.Create(scReady, 1, 1);
  try
    Worker := TSpiderWorker.StartWorker(Gate.Observe);
    if Worker = nil then raise Exception.Create('Cannot start delivery worker');
    Old := Default(TSpiderView);
    Old.Epoch := 1;
    Worker.SetView(Old, True);
    Input := Worker.NewCapture;
    CaptureRoot(Input, Old.Epoch, False);
    SendCapture(Worker, Input);
    if Gate.Arrived.WaitFor(8000) <> wrSignaled then raise Exception.Create('No published old scene');
    View := Old;
    Inc(View.Epoch);
    Worker.SetView(View, True);
    Check(not Worker.Take(Scene, Old, Busy, ErrorText) and (Scene = nil),
      'root change rejects a waiting scene even with the previous view token');
    Input := Worker.NewCapture;
    CaptureRoot(Input, View.Epoch, False);
    SendCapture(Worker, Input);
    Gate.Resume.SetEvent;
    AwaitScene(Worker, Scene, View);
    Check((Scene.View.Epoch = 2) and (Scene.Nodes[1].Title = 'Root 2'), 'new root publishes after retiring an obsolete ready scene');
  finally
    Gate.Resume.SetEvent;
    DisposeWorker(Worker, Scene, Input);
    TSpiderWorker.WaitForShutdown;
    Gate.Free;
  end;
end;

procedure TestOverlap(Check: TSpiderCheck);
var Worker: TSpiderWorker; Gate: TWorkerGate; Input, Excess: TSpiderCapture; Scene: TSpiderScene;
    View: TSpiderView; Base, Overlap: TSpiderResources; OldStore, CappedInputs: Integer;
    Sampler: TResourceSampler; Refused: Boolean;
begin
  Worker := nil;
  Input := nil;
  Scene := nil;
  Sampler := nil;
  Gate := TWorkerGate.Create(scFreeze, 2, 4);
  try
    Sampler := TResourceSampler.Create(False);
    Base := SpiderResources;
    Worker := TSpiderWorker.StartWorker(Gate.Observe);
    if Worker = nil then raise Exception.Create('Cannot start overlap worker');
    View := Default(TSpiderView);
    View.Epoch := 1;
    Worker.SetView(View, True);
    Input := Worker.NewCapture;
    CaptureRoot(Input, View.Epoch, True);
    CappedInputs := Ord(Input.Omitted <> 0);
    SendCapture(Worker, Input);
    AwaitScene(Worker, Scene, View);
    OldStore := Scene.Accounted;
    Inc(View.Epoch);
    Worker.SetView(View, True);
    Input := Worker.NewCapture;
    CaptureRoot(Input, View.Epoch, True);
    Inc(CappedInputs, Ord(Input.Omitted <> 0));
    SendCapture(Worker, Input);
    if Gate.Arrived.WaitFor(8000) <> wrSignaled then raise Exception.Create('Overlap freeze gate not reached');
    Input := Worker.NewCapture;
    CaptureRoot(Input, 3, True);
    Inc(CappedInputs, Ord(Input.Omitted <> 0));
    SendCapture(Worker, Input);
    Input := Worker.NewCapture;
    CaptureRoot(Input, 4, True);
    Inc(CappedInputs, Ord(Input.Omitted <> 0));
    Refused := False;
    try
      Excess := Worker.NewCapture;
      Excess.Free;
    except
      on E: EInvalidOp do Refused := True;
    end;
    Check(Refused, 'the reservation refuses a fourth concurrent capture');
    Overlap := SpiderResources;
    Gate.Resume.SetEvent;
    AwaitScene(Worker, Scene, View);
    WriteLn('ACCOUNT reservation=', SpiderReservation, ' old_store=', OldStore,
      ' new_store=', Scene.Accounted, ' peak=', Scene.PeakAccounted, ' capture_peak=', Scene.PeakCapture);
    Check((CappedInputs = 4) and (Scene.PeakCapture > 2 * SpiderCaptureLimit) and
      (Scene.PeakCapture <= SpiderCaptureSlots * SpiderCaptureLimit), 'three overlapping captures charge growth and refuse excess input');
    Check((OldStore > 35 * 1024 * 1024) and (Scene.Accounted > 35 * 1024 * 1024) and
      (Scene.PeakAccounted >= OldStore + Scene.Accounted + 2 * SpiderCaptureLimit + SpiderAuxiliaryLimit) and
      (Scene.PeakAccounted <= SpiderReservation), 'overlapping populated stores, captures and auxiliary allowance fit one reservation');
    DisposeWorker(Worker, Scene, Input);
    TSpiderWorker.WaitForShutdown;
    Sampler.Terminate;
    Sampler.WaitFor;
    if Sampler.FatalException <> nil then raise Exception.Create('Process sampling failed');
    ReportSpiderResources('overlap_base', Base);
    ReportSpiderResources('overlap_freeze_with_three_captures', Overlap);
    ReportSpiderResources('overlap_sampled_max', Sampler.Peak);
    WriteLn('TIMING overlap_samples=', Sampler.Count, ' max_sample_gap_ms=', Sampler.MaxGapMs:0:3);
    Check(Int64(Max(Sampler.Peak.PrivateBytes, Overlap.PrivateBytes)) <= Int64(Base.PrivateBytes) + SpiderReservation,
      'sampled private-byte increase during worker overlap fits the 96 MiB reservation');
    Check(not SpiderFitsReservation(97872661, 97872661) and
      SpiderFitsReservation(SpiderStoreLimit, SpiderStoreLimit),
      'admission rejects the historical 195745322-byte store pair and admits two bounded stores');
  finally
    Gate.Resume.SetEvent;
    DisposeWorker(Worker, Scene, Input);
    TSpiderWorker.WaitForShutdown;
    Sampler.Free;
    Gate.Free;
  end;
end;

procedure TestSpiderWorker(Check: TSpiderCheck);
begin
  TestCancellation(Check, scBuild, False);
  TestCancellation(Check, scFreeze, True);
  TestStaleReady(Check);
  TestOverlap(Check);
end;

end.
