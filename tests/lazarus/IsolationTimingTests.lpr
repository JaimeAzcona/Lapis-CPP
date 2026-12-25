// SPDX-License-Identifier: GPL-2.0-or-later
// Deterministic boundary cases. No server, foreground timings or sleeps.
program IsolationTimingTests;
{$mode delphi}{$H+}
{$DEFINE CONTROL}
uses Windows, SysUtils, Classes;

type
{$I IsolationTimerTypes.inc}
  TBench = class
    Ticks, Witness: TSlices;
    procedure Beat(Sender: TObject);
    procedure Slices(const Scenario: String);
  end;

const PerMs = 1;
var Stamp: Int64;

function Counter: Int64;
begin Result := Stamp end;

function QueryThreadCycleTime(Thread: THandle; out Cycles: QWord): LongBool;
begin Cycles := Stamp * 2; Result := True end;

function Ms(Ticks: Int64): Double;
begin Result := Ticks end;

{$I IsolationTimers.inc}

procedure Check(Condition: Boolean; const Name: String);
begin
  if not Condition then raise Exception.Create(Name);
end;

var S: TStall;
begin
  S := TStall.Create(True);
  try
    Stamp := 10;
    S.Arm;
    Stamp := 11;
    S.Finish;
    Check((S.Samples = 1) and (S.Worst = 1) and (S.Busy = 2), 'immediate operation');
    S.Sent := 14;
    S.SentCycles := 28;
    Stamp := 20;
    S.Arm;
    S.Observe(70, 140, True);
    Check((S.Since = 14) and (S.Worst = 56) and (S.Busy = 112), 'wait began before command');
    S.Sent := 75;
    S.SentCycles := 150;
    Stamp := 140;
    S.Finish;
    Check((S.Samples = 2) and (S.Worst = 65) and (S.Busy = 130), 'in-flight at finish');
    S.Observe(150, 300, True);
    Check((S.Samples = 2) and (S.Worst = 65), 'late acknowledgement');
    Stamp := 160;
    S.DialogMs := 5;
    S.Arm;
    Check((S.DialogMs = 0) and (S.Samples = 0) and (S.Worst = 0), 'new attempt');
    S.Sent := 165;
    S.SentCycles := 330;
    S.Observe(180, 360, True);
    Stamp := 182;
    S.Finish;
    Check((S.Samples = 1) and (S.Worst = 20), 'first probe covers command start');
  finally S.Free end;
  WriteLn('6 stall sampler checks passed');
end.
