// SPDX-License-Identifier: GPL-2.0-or-later
// Standalone Win64 benchmark. One process per size, no IDE or language server.
program SpiderBench;
{$mode delphi}{$H+}

uses Windows, SysUtils, Math, SpiderGraph, SpiderWalk;

type
  TMemory = record
    Size, Faults: DWORD;
    PeakWS, WS, PeakPaged, Paged, PeakNonPaged, NonPaged, PrivateBytes, PeakPrivate: PtrUInt;
  end;
  TTimes = array of Double;
  TPhase = (bpRefuse, bpUpdate, bpCancelRefresh, bpRefresh, bpCancelFreeze, bpFreeze,
    bpCancelRebuild, bpRebuild, bpPublish, bpRetire, bpTeardown);
  TPhaseTimes = array[TPhase] of TTimes;
  TStop = class
    Remaining: Integer;
    function Poll: Boolean;
  end;

function TStop.Poll: Boolean;
begin
  Dec(Remaining);
  Result := Remaining<=0;
end;

function ProcessMemory(Process: THandle; var Info: TMemory; Size: DWORD): LongBool;
  stdcall; external 'psapi.dll' name 'GetProcessMemoryInfo';

function Memory: TMemory;
begin
  Result.Size := SizeOf(Result);
  if not ProcessMemory(GetCurrentProcess,Result,Result.Size) then RaiseLastOSError;
end;

var Frequency: Int64;

function Counter: Int64;
begin QueryPerformanceCounter(Result) end;

function Elapsed(Start: Int64): Double;
begin Result := (Counter-Start)*1000.0/Frequency end;

procedure Report(const LabelText: String; var Times: TTimes);
var I,J: Integer; V: Double;
begin
  if Length(Times)=0 then Exit;
  if ParamStr(3)='raw' then
    for I := 0 to High(Times) do WriteLn('sample ',LabelText,' ',I+1,' ',Times[I]:0:4);
  for I := 1 to High(Times) do begin
    V := Times[I]; J := I;
    while (J>0) and (Times[J-1]>V) do begin Times[J] := Times[J-1]; Dec(J) end;
    Times[J] := V;
  end;
  I := Length(Times) div 2;
  WriteLn(LabelText,' n=',Length(Times),' median_ms=',(Times[(Length(Times)-1) div 2]+Times[I])/2:0:4,
    ' p95_ms=',Times[Ceil(Length(Times)*0.95)-1]:0:4,' max_ms=',Times[High(Times)]:0:4);
end;

procedure Sample(var Times: TTimes; Start: Int64; WarmUp: Boolean);
var Ms: Double; I: Integer;
begin
  Ms := Elapsed(Start);
  if WarmUp then Exit;
  I := Length(Times);
  SetLength(Times,I+1);
  Times[I] := Ms;
end;

procedure UpdatePopulated(var G: TWebGraph; Seed, Links: Integer; WarmUp: Boolean;
  var Times: TPhaseTimes; var Overlap, PostRetire: PtrUInt);
const RefreshSites = 128;
var Batch: array[0..RefreshSites-1] of TWebFact; W: TWebFact; C,Outcome: TCoverage;
    Keep: array of Boolean; Next,Retired: TWebGraph; Stop: TStop;
    Start: Int64; I,Expected,DropNodes,Before,After,Reserved: Integer;
    MemoryNow: TMemory; WasCapped: Boolean;
begin
  Stop := TStop.Create;
  Next := nil; Retired := nil;
  try
    C := G.Coverage[0]; C.Count := Length(Batch);
    W := G.Observation(0);
    for I := 0 to High(Batch) do begin
      Batch[I] := W;
      Batch[I].Site.First := Links+I+1;
      Batch[I].Site.Limit := Links+I+2;
      Batch[I].Fence := 0;
    end;
    WasCapped := G.Capped;
    G.Thaw;
    if WasCapped then begin
      Inc(C.Sequence);
      Start := Counter;
      if G.Submit(C,Batch,G.Fence,Outcome) or (Outcome.AdmissionLoss<>alCapacity) or
        (Outcome.Refused<>Length(Batch)) or (Outcome.Materialized<>1) then
        raise Exception.Create('missing scope-level refresh refusal');
      Sample(Times[bpRefuse],Start,WarmUp);
    end;
    Before := G.FactCount;
    Start := Counter;
    G.Invalidate('src/0');
    G.RemoveOrigin('evict');
    Sample(Times[bpUpdate],Start,WarmUp);
    if G.FactCount<>Before-256 then raise Exception.Create('wrong eviction count');

    Inc(C.Sequence);
    for I := 0 to High(Batch) do begin
      Batch[I].ProofFence := G.Fence;
      Batch[I].Site.Incarnation := 'v2';
    end;
    Stop.Remaining := 20;
    Start := Counter;
    if G.Submit(C,Batch,G.Fence,Stop.Poll) or (G.FactCount<>Before-256) then
      raise Exception.Create('cancelled refresh changed evidence');
    Sample(Times[bpCancelRefresh],Start,WarmUp);
    Start := Counter;
    if not G.Submit(C,Batch,G.Fence) then raise Exception.Create('refresh after capacity recovery');
    Sample(Times[bpRefresh],Start,WarmUp);

    Stop.Remaining := 32;
    Start := Counter;
    if G.TryFreeze(G.Fence,Stop.Poll) or G.Frozen then raise Exception.Create('cancelled freeze published');
    Sample(Times[bpCancelFreeze],Start,WarmUp);
    Start := Counter;
    G.Freeze;
    Sample(Times[bpFreeze],Start,WarmUp);
    C := G.Coverage[0];
    After := G.FactCount;
    if (C.Eligible<>Length(Batch)) or (C.Materialized<>Length(Batch)) or C.Gap or
      (After<>Before-257+Length(Batch)) then raise Exception.Create('wrong frozen refresh coverage');

    SetLength(Keep,G.NodeCount);
    DropNodes := 0;
    for I := 0 to High(Keep) do begin
      Keep[I] := (I mod 32<>0) or (I=Seed) or (I=Seed+1);
      if not Keep[I] then Inc(DropNodes);
    end;
    Expected := 0;
    for I := 0 to G.FactCount-1 do begin
      W := G.Observation(I);
      if Keep[W.Src] and Keep[W.Dst] then Inc(Expected);
    end;
    Stop.Remaining := 32;
    Start := Counter;
    if G.TryRebuild(Keep,G.Stamp,Stop.Poll,Next) or (Next<>nil) then
      raise Exception.Create('cancelled rebuild published');
    Sample(Times[bpCancelRebuild],Start,WarmUp);
    Start := Counter;
    if not G.TryRebuild(Keep,G.Stamp,nil,Next) then raise Exception.Create('rebuild failed');
    Sample(Times[bpRebuild],Start,WarmUp);
    C := Next.Coverage[0];
    if (Next.NodeCount<>G.NodeCount-DropNodes) or (Next.FactCount<>Expected) or
      (C.Eligible<>Length(Batch)) then raise Exception.Create('rebuild changed retained scope');
    MemoryNow := Memory;
    Overlap := Max(Overlap,MemoryNow.PrivateBytes);
    Reserved := G.AccountedBytes+Next.AccountedBytes;
    Start := Counter;
    if not TWebGraph.TryReplace(G,Next,Retired) then raise Exception.Create('replacement refused');
    Sample(Times[bpPublish],Start,WarmUp);
    Start := Counter;
    FreeAndNil(Retired);
    Sample(Times[bpRetire],Start,WarmUp);
    MemoryNow := Memory;
    PostRetire := Max(PostRetire,MemoryNow.PrivateBytes);
    if not WarmUp then
      WriteLn('populated_work before=',Before,' evicted=256 refreshed=',Length(Batch),
        ' refused=',Length(Batch)*Ord(WasCapped),' retained_after_refresh=',After,
        ' rebuild_nodes=',G.NodeCount,' rebuild_omitted_nodes=',DropNodes,' rebuild_facts=',Expected,
        ' rebuild_omitted_facts=',After-Expected,' overlap_reserved_bytes=',Reserved,
        ' final_reserved_bytes=',G.AccountedBytes);
  finally
    Retired.Free;
    Next.Free;
    Stop.Free;
  end;
end;

procedure Run(Files,Symbols,Links: Integer; Populated: Boolean);
const PhaseNames: array[TPhase] of String = ('refused refresh','invalidate + evict',
  'cancel refresh','refresh','cancel freeze','freeze','cancel rebuild',
  'rebuild + freeze','publish','retire','teardown');
var G: TWebGraph; N: TWebNode; W: TWebFact; R: TWebResult; O: TWebOptions;
    Loads,Queries: TTimes; Base,Peak: TMemory; I,J,K,Admitted,Src,Dst,Layer,ExpectedOut,ExpectedIn,Offset,Skipped,Prior: Integer;
    Start: Int64; TotalQueries,Accounted,Generated: Integer;
    C: TCoverage; Phase: TPhase; Phases: TPhaseTimes;
    Live,Overlap,PostRetire: PtrUInt;
begin
  Base := Memory;
  Live := 0; Overlap := 0; PostRetire := 0;
  SetLength(Loads,20); SetLength(Queries,200);
  TotalQueries := 0;
  N := Default(TWebNode); N.Config := 'fixed'; N.Root := 'workspace';
  W := Default(TWebFact); W.Kind := wrCalls; W.Site.Incarnation := 'v1';
  W.Support := wsProof; W.Proof := 'fixture'; W.Provider := 'synthetic';
  W.Origin := 'batch'; W.Method := 'direct'; W.Site.Encoding := 'bytes';
  W.SiteState := wfMatched; W.TargetState := wfMatched; W.InputState := wfMatched;
  W.Applies := waApplicable;
  O := WebOptions(wmLocal);
  for K := 0 to Length(Loads) do begin
    Start := Counter;
    G := TWebGraph.Create;
    try
      for I := 0 to Files+Symbols-1 do begin
        N.Source := 'src/'+IntToStr(I mod Files);
        N.Qualified := 'n'+IntToStr(I);
        if I<Files then N.Kind := nkFile else N.Kind := nkCallable;
        if (G.Intern(N)<0) and not G.Capped then raise Exception.Create('invalid node');
      end;
      Admitted := G.NodeCount-Files;
      if Admitted<4 then raise Exception.Create('node admission');
      if Populated then begin
        C := Default(TCoverage);
        C.Scope := 'refresh'; C.Seed := Files; C.Kind := wrCalls;
        C.Answer := anAnswered; C.Count := 1; C.Sequence := 1;
        W.Origin := C.Scope; W.Src := Files; W.Dst := Files+1;
        W.Site.Source := G.Nodes[W.Src].Source;
        W.Site.First := Links; W.Site.Limit := Links+1;
        W.ProofFence := G.Fence;
        if not G.Submit(C,[W],G.Fence) then raise Exception.Create('could not seed scope');
      end;
      // The logical graph is independent of the admission budget. Retain
      // only the prefix with both endpoints present and charge every omission.
      Skipped := 0;
      for I := 0 to Links-1 do begin
        Layer := I div Symbols;
        Src := I mod Symbols;
        Dst := (Src+1+Layer*17) mod Symbols;
        if (Src>=Admitted) or (Dst>=Admitted) then begin Inc(Skipped); Continue end;
        W.Src := Files+Src; W.Dst := Files+Dst;
        W.ProofFence := G.Fence;
        if Populated and (I<256) then W.Origin := 'evict' else W.Origin := 'batch';
        W.Site.Source := G.Nodes[W.Src].Source;
        W.Site.First := I; W.Site.Limit := I+1;
        if not G.Add(W,G.Fence) then Inc(Skipped);
      end;
      G.Freeze;
      if K>0 then Loads[K-1] := Elapsed(Start);
      Accounted := G.AccountedBytes;
      Generated := G.FactCount-Ord(Populated);
      if Populated then Live := Max(Live,Memory.PrivateBytes);
      if (Skipped+Generated<>Links) or (G.EdgeCount<>Generated) or
         (Accounted>MaxWebBytes) or (G.NodeCount>MaxWebNodes) or
         (G.FactCount>MaxWebSites) or ((Links>Generated)<>G.Capped) then
        raise Exception.Create('store ceiling or truncation');
      if (Symbols<=10000) and ((Admitted<>Symbols) or (Generated<>Links)) then
        raise Exception.Create('missing admitted edges');
      for J := 0 to 9 do begin
        Src := 100+(J*37 + K*13) mod (Admitted-200);
        Start := Counter;
        R := Walk(G,[Files+Src],[],O);
        if K>0 then begin
          Queries[TotalQueries] := Elapsed(Start);
          Inc(TotalQueries);
        end;
        ExpectedIn := 0; ExpectedOut := 0;
        for Layer := 0 to (Links-1) div Symbols do begin
          Offset := 1+Layer*17;
          Prior := Layer*Admitted;
          if Admitted<Symbols then Dec(Prior,Layer+17*Layer*(Layer-1) div 2);
          // Samples are interior to the admitted prefix. Only edges to
          // the right of the cut are missing in a partially admitted layer.
          if (Layer*Symbols+Src<Links) and (Prior+Src<Generated) then begin
            Inc(ExpectedOut);
            if R.Validated.Find(Files+Src+Offset)<0 then raise Exception.Create('missing outgoing');
          end;
          if (Layer*Symbols+Src-Offset<Links) and (Prior+Src-Offset<Generated) then begin
            Inc(ExpectedIn);
            if R.Incoming.Find(Files+Src-Offset)<0 then raise Exception.Create('missing incoming');
          end;
        end;
        if (R.Validated.Count<>ExpectedOut) or (R.Incoming.Count<>ExpectedIn) or
           not R.Current(G) then raise Exception.Create('wrong cached neighbors');
      end;
      if K=1 then WriteLn('files=',Files,' symbols=',Symbols,' links=',Links,
        ' nodes=',G.NodeCount,' facts=',G.FactCount,' edges=',G.EdgeCount,
        ' omitted=',Skipped,' capped=',G.Capped,' accounted_bytes=',Accounted);
      if Populated then UpdatePopulated(G,Files,Links,K=0,Phases,Overlap,PostRetire);
    finally
      Start := Counter;
      G.Free;
      if Populated then Sample(Phases[bpTeardown],Start,K=0);
    end;
  end;
  Peak := Memory;
  Report('build+freeze',Loads); Report('one-hop both',Queries);
  if Populated then begin
    for Phase := Low(TPhase) to High(TPhase) do Report(PhaseNames[Phase],Phases[Phase]);
    WriteLn('live_private_max=',Live,' overlap_private_max=',Overlap,
      ' post_retire_private_max=',PostRetire);
  end;
  WriteLn('base_private=',Base.PrivateBytes,' peak_private=',Peak.PeakPrivate,
    ' delta_private=',Int64(Peak.PeakPrivate)-Int64(Base.PrivateBytes),
    ' peak_ws=',Peak.PeakWS,' end_private=',Peak.PrivateBytes);
end;

begin
  QueryPerformanceFrequency(Frequency);
  if ParamStr(1)='small' then Run(50,500,1500,ParamStr(2)='populated')
  else if ParamStr(1)='medium' then Run(1000,10000,35000,ParamStr(2)='populated')
  else if ParamStr(1)='large' then Run(10000,100000,400000,ParamStr(2)='populated')
  else Halt(2);
end.
