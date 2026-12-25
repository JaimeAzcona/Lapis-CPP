// SPDX-License-Identifier: GPL-2.0-or-later
// Optional diagnostic build only. No writes or allocation inside a timed step.
unit IsolationSteps;
{$mode delphi}{$H+}
interface
procedure StepMark(Step: Integer);
// What the UI thread waits for within the first step: 0 the lane's lock, 1 the receiver and the release.
procedure PartBegin(Part: Integer);
procedure PartEnd(Part: Integer);
procedure CompareWork;
procedure FlushSteps(const Scenario: String);

implementation
uses Windows, SysUtils;

function QueryThreadCycleTime(Thread: THandle; out Cycles: QWord): LongBool; stdcall; external 'kernel32.dll';

type
  TPair = record
    Stamp: array[0..6] of Int64;
    Cycles, FixedCycles: QWord;
    Part: array[0..1] of Int64;
  end;
var
  Pairs: array[0..65535] of TPair;
  Count: Integer;
  Base: QWord;
  PartStart: array[0..1] of Int64;

procedure StepMark(Step: Integer);
begin
  if Count >= Length(Pairs) then raise Exception.Create('FAIL step buffer full');
  if Step = 0 then begin
    QueryThreadCycleTime(GetCurrentThread, Base);
    FillChar(Pairs[Count].Part, SizeOf(Pairs[Count].Part), 0);
  end;
  QueryPerformanceCounter(Pairs[Count].Stamp[Step]);
end;

procedure PartBegin(Part: Integer);
begin
  QueryPerformanceCounter(PartStart[Part]);
end;

procedure PartEnd(Part: Integer);
var T: Int64;
begin
  QueryPerformanceCounter(T);
  Inc(Pairs[Count].Part[Part], T - PartStart[Part]);
end;

procedure CompareWork;
var Started, Current: QWord;
begin
  // Match processor work, not wall time. An interruption of either is visible.
  StepMark(4);
  QueryThreadCycleTime(GetCurrentThread, Started);
  Pairs[Count].Cycles := Started - Base;
  StepMark(5);
  repeat QueryThreadCycleTime(GetCurrentThread, Current)
  until Current - Started >= Pairs[Count].Cycles;
  StepMark(6);
  Pairs[Count].FixedCycles := Current - Started;
  Inc(Count);
end;

procedure FlushSteps(const Scenario: String);
var I, J: Integer; Freq: Int64;
begin
  QueryPerformanceFrequency(Freq);
  WriteLn('EXPERIMENT ', Scenario, ' qpc_hz=', Freq,
    ' start collected chosen launched returned fixedStart fixedEnd cpuCycles fixedCycles lockWait finish');
  for I := 0 to Count - 1 do begin
    Write('step');
    for J := 0 to 6 do Write(' ', Pairs[I].Stamp[J]);
    WriteLn(' ', Pairs[I].Cycles, ' ', Pairs[I].FixedCycles, ' ', Pairs[I].Part[0], ' ', Pairs[I].Part[1]);
  end;
  Count := 0;
end;
end.
