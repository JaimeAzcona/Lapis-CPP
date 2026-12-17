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
  for I := 1 to High(Times) do begin
    V := Times[I]; J := I;
    while (J>0) and (Times[J-1]>V) do begin Times[J] := Times[J-1]; Dec(J) end;
    Times[J] := V;
  end;
  I := Length(Times) div 2;
  WriteLn(LabelText,' n=',Length(Times),' median_ms=',(Times[I-1]+Times[I])/2:0:4,
    ' p95_ms=',Times[Ceil(Length(Times)*0.95)-1]:0:4,' max_ms=',Times[High(Times)]:0:4);
end;

procedure Run(Files,Symbols,Links: Integer);
var G: TWebGraph; N: TWebNode; W: TWebFact; R: TWebResult; O: TWebOptions;
    Loads,Queries: TTimes; Base,Peak: TMemory; I,J,K,Admitted,Src,Dst,Layer,ExpectedOut,ExpectedIn,Offset,Skipped,Prior: Integer;
    Start: Int64; TotalQueries: Integer; Accounted: Integer;
begin
  Base := Memory;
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
      // The logical graph is independent of the admission budget. Retain
      // only the prefix with both endpoints present and charge every omission.
      Skipped := 0;
      for I := 0 to Links-1 do begin
        Layer := I div Symbols;
        Src := I mod Symbols;
        Dst := (Src+1+Layer*17) mod Symbols;
        if (Src>=Admitted) or (Dst>=Admitted) then begin Inc(Skipped); Continue end;
        W.Src := Files+Src; W.Dst := Files+Dst;
        W.Site.Source := G.Nodes[W.Src].Source;
        W.Site.First := I; W.Site.Limit := I+1;
        if not G.Add(W,G.Fence) then Inc(Skipped);
      end;
      G.Freeze;
      if K>0 then Loads[K-1] := Elapsed(Start);
      Accounted := G.AccountedBytes;
      if (Skipped+G.FactCount<>Links) or (G.EdgeCount<>G.FactCount) or
         (Accounted>MaxWebBytes) or (G.NodeCount>MaxWebNodes) or
         (G.FactCount>MaxWebSites) or ((Links>G.EdgeCount)<>G.Capped) then
        raise Exception.Create('store ceiling or truncation');
      if (Symbols<=10000) and ((Admitted<>Symbols) or (G.EdgeCount<>Links)) then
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
          if (Layer*Symbols+Src<Links) and (Prior+Src<G.FactCount) then begin
            Inc(ExpectedOut);
            if R.Validated.Find(Files+Src+Offset)<0 then raise Exception.Create('missing outgoing');
          end;
          if (Layer*Symbols+Src-Offset<Links) and (Prior+Src-Offset<G.FactCount) then begin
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
    finally G.Free end;
  end;
  Peak := Memory;
  Report('build+freeze',Loads); Report('one-hop both',Queries);
  WriteLn('base_private=',Base.PrivateBytes,' peak_private=',Peak.PeakPrivate,
    ' delta_private=',Int64(Peak.PeakPrivate)-Int64(Base.PrivateBytes),
    ' peak_ws=',Peak.PeakWS,' end_private=',Peak.PrivateBytes);
end;

begin
  QueryPerformanceFrequency(Frequency);
  if ParamStr(1)='small' then Run(50,500,1500)
  else if ParamStr(1)='medium' then Run(1000,10000,35000)
  else if ParamStr(1)='large' then Run(10000,100000,400000)
  else Halt(2);
end.
