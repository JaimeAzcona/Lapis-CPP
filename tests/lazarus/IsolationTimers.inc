// The UI acknowledges a probe at dispatch, without charging the sender's
// subsequent scheduling delay. A private tag distinguishes other WM_NULLs.
var StallHook: HHOOK;
    Sampler: TStall;

function StallMessage(Code: Integer; W: WPARAM; L: LPARAM): LRESULT; stdcall;
var Msg: PCWPSTRUCT; Cycles: QWord; Now: Int64;
begin
  if Code = HC_ACTION then begin
    Msg := PCWPSTRUCT(L);
    if (Msg^.message = WM_NULL) and (Msg^.wParam = WPARAM(Sampler)) and
       (Msg^.hwnd = Sampler.Window) then begin
      Now := Counter;
      QueryThreadCycleTime(GetCurrentThread, Cycles);
      Sampler.Observe(Now, Cycles, True);
    end;
  end;
  Result := CallNextHookEx(StallHook, Code, W, L);
end;

function NewSamplerTimer(Attributes: Pointer; Name: PWideChar; Flags, Access: DWORD): THandle;
  stdcall; external 'kernel32.dll' name 'CreateWaitableTimerExW';

constructor TStall.Create(Suspended: Boolean);
const HighResolution = 2;
begin
  inherited Create(True);
  InitCriticalSection(Lock);
  Wake := CreateEvent(nil, False, False, nil);
  Timer := NewSamplerTimer(nil, nil, HighResolution, Windows.SYNCHRONIZE or $2);
  Sampler := Self;
  StallHook := SetWindowsHookExW(WH_CALLWNDPROC, @StallMessage, 0, GetCurrentThreadId);
  if (Timer = 0) or (Wake = 0) or (StallHook = 0) then RaiseLastOSError;
  if not Suspended then Start;
end;

destructor TStall.Destroy;
begin
  Terminate;
  SetEvent(Wake);
  inherited;
  UnhookWindowsHookEx(StallHook);
  CloseHandle(Wake);
  CloseHandle(Timer);
  CloseHandle(UI);
  DoneCriticalSection(Lock);
end;

procedure TStall.Arm;
begin
  Samples := 0;
  DialogMs := 0;
  Worst := 0;
  Late := 0; // Work stays: it may have begun before the command
  Busy := 0;
  Since := 0;
  // Issue a probe now too. An operation shorter than one sampling period
  // still has an interval, even if the sender has yet to be scheduled.
  QueryThreadCycleTime(GetCurrentThread, BoundaryCycles);
  Boundary := Counter;
  Active := True;
  SetEvent(Wake);
end;

procedure TStall.Observe(Stop: Int64; Cycles: QWord; Delivered: Boolean);
var Began: Int64; A: QWord;
begin
  EnterCriticalSection(Lock);
  try
    Began := Sent;
    A := SentCycles;
    if Delivered then Sent := 0;
  finally LeaveCriticalSection(Lock) end;
  if not Active then Exit;
  // Include an earlier wait in full. If the first probe has not reached
  // the UI by completion, the operation boundary itself closes its wait.
  if (Samples = 0) and ((Began = 0) or (Boundary < Began)) then begin
    Began := Boundary;
    A := BoundaryCycles;
  end;
  if (Began = 0) or (Began > Stop) then Exit;
  Inc(Samples);
  if (Work <> 0) and (Stop > Work) and (Stop - Began > Late) then Late := Stop - Began;
  if Stop - Began > Worst then begin
    Since := Began;
    Worst := Stop - Began;
    Busy := Cycles - A;
  end;
end;

procedure TStall.Finish;
var Now: Int64; Cycles: QWord;
begin
  Now := Counter;
  QueryThreadCycleTime(GetCurrentThread, Cycles);
  Observe(Now, Cycles, False);
  Active := False;
end;

procedure TStall.Execute;
var Handles: array[0..1] of THandle; Due: Int64;
begin
  Handles[0] := Wake;
  Handles[1] := Timer;
  while not Terminated do begin
    EnterCriticalSection(Lock);
    try
      QueryThreadCycleTime(UI, SentCycles);
      Sent := Counter;
    finally LeaveCriticalSection(Lock) end;
    SendMessage(Window, WM_NULL, WPARAM(Self), 0);
    Due := -50000; // relative 5 ms in 100 ns units
    if not SetWaitableTimer(Timer, Due, 0, nil, nil, False) or
       (WaitForMultipleObjects(2, @Handles[0], False, INFINITE) = WAIT_FAILED) then
      RaiseLastOSError;
  end;
end;

procedure TSlices.Add(Took: Double);
begin
  Inc(Count);
  if Took > 2 then Inc(Over2);
  if Took > 8 then Inc(Over8);
  if Took > Longest then Longest := Took;
end;

function TSlices.Text: String;
begin Result := Format('%d over2=%d over8=%d longest=%.6f', [Count, Over2, Over8, Longest]) end;

// The witness is a tenth of a millisecond of arithmetic that has nothing to do with
// the graph and also runs in M7. What delays it would delay any work of the UI thread.
procedure TBench.Beat(Sender: TObject);
var T: Int64; A, B: QWord;
begin
  T := Counter;
  QueryThreadCycleTime(GetCurrentThread, A);
  repeat QueryThreadCycleTime(GetCurrentThread, B) until (B - A) / PerMs >= 0.1;
  Witness.Add(Ms(Counter - T));
  {$IFNDEF CONTROL}if Broker <> nil then Tick;{$ENDIF}
end;

{$IFNDEF CONTROL}
procedure TBench.Tick;
var T: Int64;
begin
  {$IFDEF TICKSTEPS}StepMark(0);{$ENDIF}
  T := Counter;
  if Streaming then Feed;
  Broker.Tick;
  Ticks.Add(Ms(Counter - T));
  {$IFDEF TICKSTEPS}CompareWork;{$ENDIF}
end;
{$ENDIF}

procedure TBench.Slices(const Scenario: String);
begin
  {$IFDEF TICKSTEPS}FlushSteps(Scenario);{$ENDIF}
  WriteLn('slices ', Scenario, ' witness ', Witness.Text, ' ticks ', Ticks.Text);
  FillChar(Ticks, SizeOf(Ticks), 0);
  FillChar(Witness, SizeOf(Witness), 0);
end;
