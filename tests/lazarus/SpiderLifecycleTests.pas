// SPDX-License-Identifier: GPL-2.0-or-later
unit SpiderLifecycleTests;

{$mode delphi}{$H+}

interface

uses Windows, Classes, SpiderStructure;

type
  TSpiderCheck = procedure(OK: Boolean; const Name: String);
  TSpiderResources = record
    PrivateBytes, WorkingSet, PeakWorkingSet: PtrUInt;
    Handles, GDI, UserObjects: DWORD;
  end;

function SpiderResources: TSpiderResources;
procedure ReportSpiderResources(const LabelText: String; const R: TSpiderResources);
procedure TestWorkerPriority(Check: TSpiderCheck);
procedure TestSpiderWorker(Check: TSpiderCheck);
procedure TestSpiderRecordedPaths(Check: TSpiderCheck);
// Sorted "container -origin-> member" lines for every containment fact.
function StructuralManifest(Model: TSpiderStructure): TStringList;

implementation

uses SysUtils, Math, MMSystem, SyncObjs, SpiderGraph, SpiderWorker, SpiderWorkerLock;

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

  TWorkerPriorityProbe = class(TThread)
    Lock: TRTLCriticalSection;
    Arrived, Resume: TEvent;
    BeforePriority, HeldPriority, AfterPriority: LongInt;
    constructor Create;
    destructor Destroy; override;
    procedure Execute; override;
  end;


  TResourceSampler = class(TThread)
    Peak: TSpiderResources;
    Count: Integer;
    MaxGapMs: Double;
    procedure Execute; override;
  end;

  TFileStatProbe = class
  public
    Calls: Integer;
    function Attributes(const Path: UnicodeString): LongWord;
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
  if not Close then LabelText := 'root change during build'
  else if Stage = scBuild then LabelText := 'shutdown during build'
  else LabelText := 'shutdown during freeze';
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

function TFileStatProbe.Attributes(const Path: UnicodeString): LongWord;
begin
  Inc(Calls);
  Result := FILE_ATTRIBUTE_REPARSE_POINT;
end;

procedure TestSpiderRecordedPaths(Check: TSpiderCheck);
var Probe: TFileStatProbe; Worker: TSpiderWorker;
    Scene: TSpiderScene; Input: TSpiderCapture; View: TSpiderView; Item: TSpiderItem;
    ExistingPath, MissingPath: String; Node: TSpiderVisual; ExistingSeen, MissingSeen: Boolean;
begin
  Worker := nil;
  Input := nil;
  Scene := nil;
  Probe := TFileStatProbe.Create;
  try
    View := Default(TSpiderView);
    View.Epoch := 1;
    View.Grouping := sgProject;
    Worker := TSpiderWorker.StartWorker(nil, Probe.Attributes);
    if Worker = nil then raise Exception.Create('Cannot start recorded inventory worker');
    Worker.SetView(View, True);
    Input := Worker.NewCapture;
    CaptureRoot(Input, View.Epoch, False);
    ExistingPath := ExpandFileName('tests\toolchain\devproject\main.cpp');
    MissingPath := ExpandFileName('tests\toolchain\devproject\recorded-only.cpp');
    if not FileExists(ExistingPath) or FileExists(MissingPath) then
      raise Exception.Create('Recorded inventory fixture requires one existing and one absent file');
    Item := Default(TSpiderItem);
    Item.Kind := siMember;
    Item.Root := 0;
    Item.Path := ExistingPath;
    Input.Add(Item);
    Item.Path := MissingPath;
    Input.Add(Item);
    Item.Path := ChangeFileExt(ExistingPath, '.exe');
    Input.Add(Item);
    SendCapture(Worker, Input);
    AwaitScene(Worker, Scene, View);
    ExistingSeen := False;
    MissingSeen := False;
    for Node in Scene.Nodes do
      if (Node.State = spUnverified) and (Node.Parent >= 0) and
         (Scene.Nodes[Node.Parent].Title = 'Root 1') then begin
        if Node.Path = ExistingPath then ExistingSeen := True;
        if Node.Path = MissingPath then MissingSeen := True;
      end;
    Check((Scene.RootCount = 1) and (Scene.Files = 2) and (Scene.Unverified = 2) and
      (Scene.Omitted = 1) and ExistingSeen and MissingSeen,
      'settled inventory publishes recorded membership as unverified and excludes unsafe paths');
    DisposeWorker(Worker, Scene, Input);
    TSpiderWorker.WaitForShutdown;
    WriteLn('RECORDED_INVENTORY stat_callbacks=', Probe.Calls);
    Check(Probe.Calls = 0, 'the production inventory worker never enters the file-stat callback');
    Check((SpiderPathState(ExistingPath, spCheckOpen, Probe.Attributes) = spBlocked) and
      (Probe.Calls = 1), 'explicit open validation still probes parents and rejects a reparse point');
  finally
    DisposeWorker(Worker, Scene, Input);
    TSpiderWorker.WaitForShutdown;
    Probe.Free;
  end;
end;

procedure TestScopedSearch(Check: TSpiderCheck);
var Memory: TSpiderMemory; Capture: TSpiderCapture; Model: TSpiderStructure;
    Workspace, Scoped: TSpiderScene; View: TSpiderView; Item: TSpiderItem;
    I: Integer; SameHits: Boolean;
begin
  Memory := TSpiderMemory.Create;
  Capture := nil;
  Model := nil;
  Workspace := nil;
  Scoped := nil;
  try
    Capture := TSpiderCapture.Create(Memory);
    Model := TSpiderStructure.Create(Memory);
    CaptureRoot(Capture, 1, False);
    Item := Default(TSpiderItem);
    Item.Kind := siDocument;
    for I := 1 to SpiderHitLimit + 4 do begin
      if I = 1 then Item.Folder := 'First' else Item.Folder := 'Other';
      if I = SpiderHitLimit + 4 then Item.Caption := 'Unrelated'
      else Item.Caption := 'Needle ' + IntToStr(I);
      Item.Document := I;
      Capture.Add(Item);
    end;
    if not Model.Build(Capture, nil, nil) then raise Exception.Create('Cannot build scope search fixture');
    View := Default(TSpiderView);
    View.Epoch := 1;
    View.Search := 'nEEDLE';
    Workspace := Model.Project(View, nil);
    if Workspace = nil then raise Exception.Create('Cannot project workspace search');
    for I := 0 to High(Workspace.Nodes) do
      if Workspace.Nodes[I].Title = 'First' then View.Scope := Workspace.Nodes[I].Key;
    Scoped := Model.Project(View, nil);
    if Scoped = nil then raise Exception.Create('Cannot project scoped search');
    SameHits := Length(Scoped.Hits) = Length(Workspace.Hits);
    if SameHits then
      for I := 0 to High(Scoped.Hits) do
        SameHits := SameHits and (Scoped.Hits[I].Key = Workspace.Hits[I].Key);
    Check((Scoped.Nodes[0].Title = 'First') and SameHits and
      (Scoped.Matches = SpiderHitLimit + 3) and (Workspace.Matches = Scoped.Matches) and
      (Length(Scoped.Hits) = SpiderHitLimit),
      'scoped projection preserves case-insensitive search order, capped hits and the total count');
  finally
    Scoped.Free;
    Workspace.Free;
    Model.Free;
    Capture.Free;
    Memory.Free;
  end;
end;

type
  TLayoutMember = record
    Folder, Name: String;
  end;
  TLayoutMembers = array of TLayoutMember;

function LayoutMembers: TLayoutMembers;
var I: Integer;
  procedure Put(const Folder, Name: String);
  begin
    SetLength(Result, Length(Result)+1);
    Result[High(Result)].Folder := Folder;
    Result[High(Result)].Name := Name;
  end;
begin
  Result := nil;
  Put('A', 'a1.cpp'); Put('A', 'a2.cpp'); Put('A', 'a3.cpp');
  Put('B', 'b1.cpp'); Put('B\Inner', 'needle.cpp'); Put('B', 'b2.cpp');
  Put('', 'main.cpp');
  for I := 1 to SpiderSceneLimit + 5 do Put('Wide', 'w' + IntToStr(1000 + I) + '.cpp');
end;

function BuildLayout(Memory: TSpiderMemory; Reverse: Boolean): TSpiderStructure;
var Capture: TSpiderCapture; Root: TSpiderRoot; Item: TSpiderItem;
    Members: TLayoutMembers; I, K: Integer;
begin
  Capture := TSpiderCapture.Create(Memory);
  try
    Capture.Epoch := 1;
    Root := Default(TSpiderRoot);
    Root.Kind := srDev;
    Root.Path := 'C:\LapisLayout\layout.dev';
    Root.Directory := 'C:\LapisLayout';
    Root.Title := 'Layout';
    Item := Default(TSpiderItem);
    Item.Kind := siMember;
    Item.Root := Capture.AddRoot(Root);
    Members := LayoutMembers;
    for K := 0 to High(Members) do begin
      if Reverse then I := High(Members) - K else I := K;
      Item.Folder := Members[I].Folder;
      Item.Path := 'C:\LapisLayout\' + Members[I].Name;
      Capture.Add(Item);
    end;
    Result := TSpiderStructure.Create(Memory);
    if not Result.Build(Capture, nil, nil) then begin
      Result.Free;
      raise Exception.Create('Cannot build layout fixture');
    end;
  finally Capture.Free end;
end;

function FindTitle(Scene: TSpiderScene; const Title: String): Integer;
begin
  for Result := 0 to High(Scene.Nodes) do
    if Scene.Nodes[Result].Title = Title then Exit;
  Result := -1;
end;

procedure TestStructuralLayout(Check: TSpiderCheck);
var Memory: TSpiderMemory; Forward, Backward: TSpiderStructure;
    Scene, Again, Scoped: TSpiderScene; View: TSpiderView;
    I, J, First, Last, Wide, Inner: Integer; Tidy, Ordered, Same, Placed: Boolean;
begin
  Memory := TSpiderMemory.Create;
  Forward := nil; Backward := nil; Scene := nil; Again := nil; Scoped := nil;
  try
    Forward := BuildLayout(Memory, False);
    Backward := BuildLayout(Memory, True);
    View := Default(TSpiderView);
    View.Epoch := 1;
    View.Search := 'needle';
    Scene := Forward.Project(View, nil);
    Again := Backward.Project(View, nil);
    if (Scene = nil) or (Again = nil) then raise Exception.Create('Cannot project layout fixture');

    // Every shown group is centred on its first and last shown member, and
    // boxes in one column keep strictly increasing rows in index order.
    Tidy := True;
    Ordered := True;
    for I := 0 to High(Scene.Nodes) do begin
      First := -1;
      Last := -1;
      for J := I+1 to High(Scene.Nodes) do
        if Scene.Nodes[J].Parent = I then begin
          if First < 0 then First := J;
          Last := J;
        end;
      if First >= 0 then
        Tidy := Tidy and (Scene.Nodes[I].Bounds.Top =
          (Scene.Nodes[First].Bounds.Top + Scene.Nodes[Last].Bounds.Top) div 2) and
          (Last - First + 1 + Scene.Nodes[I].Hidden = Scene.Nodes[I].Children);
      for J := I+1 to High(Scene.Nodes) do
        if Scene.Nodes[J].Bounds.Left = Scene.Nodes[I].Bounds.Left then
          Ordered := Ordered and (Scene.Nodes[J].Bounds.Top >= Scene.Nodes[I].Bounds.Top + 45);
    end;
    Check(Tidy and Ordered, 'hierarchical layout centres groups on their members without overlapping subtrees');

    Same := Length(Scene.Nodes) = Length(Again.Nodes);
    if Same then
      for I := 0 to High(Scene.Nodes) do
        Same := Same and (Scene.Nodes[I].Key = Again.Nodes[I].Key) and
          EqualRect(Scene.Nodes[I].Bounds, Again.Nodes[I].Bounds) and
          (Scene.Nodes[I].Hidden = Again.Nodes[I].Hidden);
    Check(Same, 'reversed inventory order projects identical keys, bounds and hidden counts');

    Wide := FindTitle(Scene, 'Wide');
    Check((Wide >= 0) and (Scene.Nodes[Wide].Children = SpiderSceneLimit + 5) and
      (Scene.Nodes[Wide].Hidden > 0) and (Scene.NodesHidden > 0),
      'a capped group reports its total members and how many are not shown');

    Inner := FindTitle(Scene, 'Inner');
    Placed := (Length(Scene.Hits) = 1) and (Inner >= 0) and
      (Scene.Hits[0].Container = Scene.Nodes[Inner].Key);
    Check(Placed, 'a search result names its containing virtual folder');
    if Placed then begin
      View.Scope := Scene.Hits[0].Container;
      Scoped := Forward.Project(View, nil);
      Placed := False;
      if Scoped <> nil then
        for I := 0 to High(Scoped.Nodes) do
          Placed := Placed or ((Scoped.Nodes[I].Key = Scene.Hits[0].Key) and
            (Scoped.Nodes[I].Container = Scoped.Nodes[0].Key));
      Check(Placed and (Scoped.Nodes[0].Title = 'Inner'),
        'scoping to the containing group projects the selected search result');
    end;
    FreeAndNil(Scoped);
    View.Scope := '';
    View.Search := '';
    View.Target := 'C:\LapisLayout\NEEDLE.CPP';
    Scoped := Forward.Project(View, nil);
    Placed := (Scoped <> nil) and Scoped.HasLocated and (Inner >= 0) and (Length(Scene.Hits) = 1) and
      (Scoped.Located.Key = Scene.Hits[0].Key) and (Scoped.Located.Container = Scene.Nodes[Inner].Key);
    FreeAndNil(Scoped);
    View.Target := 'C:\LapisLayout\absent.cpp';
    Scoped := Forward.Project(View, nil);
    Check(Placed and (Scoped <> nil) and not Scoped.HasLocated and (Scoped.Located.Key = ''),
      'a requested source is located with its container by case-insensitive path, and an absent one is not');
  finally
    Scoped.Free; Again.Free; Scene.Free;
    Backward.Free; Forward.Free; Memory.Free;
  end;
end;

// One line per containment origin: "container -origin-> member". Groups use
// their title and kind, files their source. Sorted for an exact comparison.
function StructuralManifest(Model: TSpiderStructure): TStringList;
var I, K: Integer; E: TWebEdge; Grade: TGrade;

  function Name(Id: Integer): String;
  var N: TWebNode;
  begin
    N := Model.Graph.Nodes[Id];
    if N.IsFile then Result := N.Source
    else Result := N.Qualified + ' [' + N.Config + ' @ ' + N.Source + ']';
    // Folders are per root, so equal titles under two roots stay distinct.
    if (N.Config = 'Virtual folder') or (N.Config = 'Physical folder') then
      Result := Result + ' in ' + N.Root;
  end;

begin
  Result := TStringList.Create;
  for I := 0 to Model.Graph.EdgeCount-1 do begin
    E := Model.Graph.Edges[I];
    if E.Kind <> wrContains then Continue;
    for K := 0 to E.Count-1 do
      Result.Add(Name(E.Src) + ' -' + Model.Graph.Evidence(I, K, Grade).Origin + '-> ' + Name(E.Dst));
  end;
  Result.Sort;
end;

procedure TestStructuralManifest(Check: TSpiderCheck);
const Expected: array[0..41] of String = (
    'App [.dev project @ C:\M\app.dev] -Physical grouping-> C:\M\main.cpp',
    'App [.dev project @ C:\M\app.dev] -Physical grouping-> Outside project [Physical folder @ Outside project] in 0:C:\M\app.dev',
    'App [.dev project @ C:\M\app.dev] -Physical grouping-> src [Physical folder @ src] in 0:C:\M\app.dev',
    'App [.dev project @ C:\M\app.dev] -Project membership-> C:\M\main.cpp',
    'App [.dev project @ C:\M\app.dev] -Project membership-> C:\M\src\core.cpp',
    'App [.dev project @ C:\M\app.dev] -Project membership-> C:\M\src\inner\deep.h',
    'App [.dev project @ C:\M\app.dev] -Project membership-> C:\Other\ext.cpp',
    'App [.dev project @ C:\M\app.dev] -Virtual grouping-> C:\M\main.cpp',
    'App [.dev project @ C:\M\app.dev] -Virtual grouping-> C:\Other\ext.cpp',
    'App [.dev project @ C:\M\app.dev] -Virtual grouping-> Core [Virtual folder @ Core] in 0:C:\M\app.dev',
    'App [.dev project @ C:\M\app.dev] -Virtual grouping-> Empty [Virtual folder @ Empty] in 0:C:\M\app.dev',
    'C: [Physical folder @ C:] in 3:open-documents -Physical grouping-> Loose [Physical folder @ C:\Loose] in 3:open-documents',
    'C: [Physical folder @ Outside project\C:] in 0:C:\M\app.dev -Physical grouping-> Other [Physical folder @ Outside project\C:\Other] in 0:C:\M\app.dev',
    'Core [Virtual folder @ Core] in 0:C:\M\app.dev -Virtual grouping-> C:\M\src\core.cpp',
    'Core [Virtual folder @ Core] in 0:C:\M\app.dev -Virtual grouping-> Inner [Virtual folder @ Core/Inner] in 0:C:\M\app.dev',
    'inner [Physical folder @ src\inner] in 0:C:\M\app.dev -Physical grouping-> C:\M\src\inner\deep.h',
    'Inner [Virtual folder @ Core/Inner] in 0:C:\M\app.dev -Virtual grouping-> C:\M\src\inner\deep.h',
    'Loose [Physical folder @ C:\Loose] in 3:open-documents -Physical grouping-> C:\Loose\note.txt',
    'Open documents [Open documents @ open-documents] -Physical grouping-> C: [Physical folder @ C:] in 3:open-documents',
    'Open documents [Open documents @ open-documents] -Physical grouping-> untitled:7',
    'Open documents [Open documents @ open-documents] -Project membership-> C:\Loose\note.txt',
    'Open documents [Open documents @ open-documents] -Project membership-> untitled:7',
    'Open documents [Open documents @ open-documents] -Virtual grouping-> C:\Loose\note.txt',
    'Open documents [Open documents @ open-documents] -Virtual grouping-> untitled:7',
    'Other [Physical folder @ Outside project\C:\Other] in 0:C:\M\app.dev -Physical grouping-> C:\Other\ext.cpp',
    'Outside project [Physical folder @ Outside project] in 0:C:\M\app.dev -Physical grouping-> C: [Physical folder @ Outside project\C:] in 0:C:\M\app.dev',
    'Python: pkg [Python folder @ C:\Py\pkg] -Physical grouping-> C:\Py\pkg\b.py',
    'Python: pkg [Python folder @ C:\Py\pkg] -Physical grouping-> sub [Physical folder @ sub] in 1:C:\Py\pkg',
    'Python: pkg [Python folder @ C:\Py\pkg] -Project membership-> C:\Py\pkg\b.py',
    'Python: pkg [Python folder @ C:\Py\pkg] -Project membership-> C:\Py\pkg\sub\c.py',
    'Python: pkg [Python folder @ C:\Py\pkg] -Virtual grouping-> C:\Py\pkg\b.py',
    'Python: pkg [Python folder @ C:\Py\pkg] -Virtual grouping-> C:\Py\pkg\sub\c.py',
    'Python: Py [Python folder @ C:\Py] -Physical grouping-> C:\Py\a.py',
    'Python: Py [Python folder @ C:\Py] -Project membership-> C:\Py\a.py',
    'Python: Py [Python folder @ C:\Py] -Virtual grouping-> C:\Py\a.py',
    'src [Physical folder @ src] in 0:C:\M\app.dev -Physical grouping-> C:\M\src\core.cpp',
    'src [Physical folder @ src] in 0:C:\M\app.dev -Physical grouping-> inner [Physical folder @ src\inner] in 0:C:\M\app.dev',
    'sub [Physical folder @ sub] in 1:C:\Py\pkg -Physical grouping-> C:\Py\pkg\sub\c.py',
    'Workspace [Workspace @ workspace] -Workspace membership-> App [.dev project @ C:\M\app.dev]',
    'Workspace [Workspace @ workspace] -Workspace membership-> Open documents [Open documents @ open-documents]',
    'Workspace [Workspace @ workspace] -Workspace membership-> Python: pkg [Python folder @ C:\Py\pkg]',
    'Workspace [Workspace @ workspace] -Workspace membership-> Python: Py [Python folder @ C:\Py]');
var Memory: TSpiderMemory; Capture: TSpiderCapture; Model: TSpiderStructure;
    Scene: TSpiderScene; View: TSpiderView; Root: TSpiderRoot; Item: TSpiderItem;
    Dev, Outer, Inner, Open: Integer; Lines: TStringList; I: Integer; Same: Boolean;

  procedure Member(RootId: Integer; Kind: TSpiderItemKind; const Path, Folder: String);
  begin
    Item := Default(TSpiderItem);
    Item.Kind := Kind;
    Item.Root := RootId;
    Item.Path := Path;
    Item.Folder := Folder;
    Capture.Add(Item);
  end;

  function AddRoot(Kind: TSpiderRootKind; const Path, Directory, Title: String): Integer;
  begin
    Root := Default(TSpiderRoot);
    Root.Kind := Kind;
    Root.Path := Path;
    Root.Directory := Directory;
    Root.Title := Title;
    Result := Capture.AddRoot(Root);
  end;

begin
  Memory := TSpiderMemory.Create;
  Capture := nil; Model := nil; Scene := nil; Lines := nil;
  try
    Capture := TSpiderCapture.Create(Memory);
    Capture.Epoch := 1;
    Dev := AddRoot(srDev, 'C:\M\app.dev', 'C:\M', 'App');
    Open := AddRoot(srOpen, 'open-documents', '', 'Open documents');
    Outer := AddRoot(srPython, 'C:\Py', 'C:\Py', 'Python: Py');
    Inner := AddRoot(srPython, 'C:\Py\pkg', 'C:\Py\pkg', 'Python: pkg');
    // Open documents are captured before project folders and members.
    Item := Default(TSpiderItem);
    Item.Kind := siDocument;
    Item.Root := Open;
    Item.Path := 'C:\M\main.cpp';
    Item.Document := 5;
    Capture.Add(Item);
    Item.Path := 'C:\Loose\note.txt';
    Item.Document := 6;
    Capture.Add(Item);
    Item.Path := '';
    Item.Caption := 'Untitled1';
    Item.Document := 7;
    Capture.Add(Item);
    Member(Dev, siFolder, 'Core', '');
    Member(Dev, siFolder, 'Core/Inner', '');
    Member(Dev, siFolder, 'Empty', '');
    Member(Dev, siMember, 'C:\M\main.cpp', '');
    Member(Dev, siMember, 'C:\M\src\core.cpp', 'Core');
    Member(Dev, siMember, 'C:\M\src\inner\deep.h', 'Core/Inner');
    Member(Dev, siMember, 'C:\Other\ext.cpp', '');
    Member(Dev, siMember, 'C:\M\run.bat', '');
    Member(Dev, siMember, 'C:\M\aux.c', 'Core');
    Member(Dev, siMember, 'relative\x.cpp', '');
    // The outer folder enumerates the nested package too; ownership goes to
    // the longest root.
    Member(Outer, siMember, 'C:\Py\a.py', '');
    Member(Outer, siMember, 'C:\Py\pkg\b.py', '');
    Member(Inner, siMember, 'C:\Py\pkg\b.py', '');
    Member(Inner, siMember, 'C:\Py\pkg\sub\c.py', '');
    Model := TSpiderStructure.Create(Memory);
    if not Model.Build(Capture, nil, nil) then raise Exception.Create('Cannot build manifest fixture');
    Lines := StructuralManifest(Model);
    Same := Lines.Count = Length(Expected);
    if Same then
      for I := 0 to Lines.Count-1 do Same := Same and (Lines[I] = Expected[I]);
    if not Same then
      for I := 0 to Lines.Count-1 do WriteLn('MANIFEST ', Lines[I]);
    Check(Same, 'structural membership manifest matches exactly for .dev, Python, open and untitled roots');
    View := Default(TSpiderView);
    View.Epoch := 1;
    Scene := Model.Project(View, nil);
    Check((Scene <> nil) and (Scene.RootCount = 4) and (Scene.Files = 9) and
      (Scene.Unverified = 8) and (Scene.Omitted = 3),
      'manifest counts roots, files, unverified paths and omitted unsafe members');
  finally
    Scene.Free; Lines.Free; Model.Free; Capture.Free; Memory.Free;
  end;
end;

constructor TWorkerPriorityProbe.Create;
begin
  inherited Create(True);
  InitCriticalSection(Lock);
  Arrived := TEvent.Create(nil, True, False, '');
  Resume := TEvent.Create(nil, True, False, '');
  Priority := tpLower;
end;

destructor TWorkerPriorityProbe.Destroy;
begin
  Resume.SetEvent;
  inherited Destroy;
  Resume.Free;
  Arrived.Free;
  DoneCriticalSection(Lock);
end;

procedure TWorkerPriorityProbe.Execute;
var Previous: LongInt;
begin
  BeforePriority := GetThreadPriority(GetCurrentThread);
  Previous := EnterSpiderWorkerLock(Lock);
  try
    HeldPriority := GetThreadPriority(GetCurrentThread);
    Arrived.SetEvent;
    Resume.WaitFor(5000);
  finally
    LeaveSpiderWorkerLock(Lock, Previous);
  end;
  AfterPriority := GetThreadPriority(GetCurrentThread);
end;

procedure TestWorkerPriority(Check: TSpiderCheck);
var Probe: TWorkerPriorityProbe; Arrived: Boolean;
begin
  Probe := TWorkerPriorityProbe.Create;
  try
    Probe.Start;
    Arrived := Probe.Arrived.WaitFor(5000) = wrSignaled;
    Check(Arrived, 'worker priority probe acquires lock');
    if Arrived then begin
      Check(Probe.BeforePriority = THREAD_PRIORITY_BELOW_NORMAL, 'worker starts below normal');
      Check(Probe.HeldPriority = THREAD_PRIORITY_NORMAL, 'worker owns UI lock at normal priority');
      Check(GetThreadPriority(Probe.Handle) = THREAD_PRIORITY_NORMAL, 'native worker priority agrees while held');
    end;
    Probe.Resume.SetEvent;
    Probe.WaitFor;
    Check(Probe.AfterPriority = Probe.BeforePriority, 'worker restores priority after releasing UI lock');
  finally
    Probe.Resume.SetEvent;
    Probe.Free;
  end;
end;


procedure TestSpiderWorker(Check: TSpiderCheck);
begin
  TestWorkerPriority(Check);
  TestCancellation(Check, scBuild, False);
  TestCancellation(Check, scBuild, True);
  TestCancellation(Check, scFreeze, True);
  TestStaleReady(Check);
  TestOverlap(Check);
  TestScopedSearch(Check);
  TestStructuralLayout(Check);
  TestStructuralManifest(Check);
end;

end.
