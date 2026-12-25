// SPDX-License-Identifier: GPL-2.0-or-later
// What the process really takes for one large editor reply, beside what the client
// estimates. One case for each process, because the system's peaks never fall.
// Cases: <MiB>m-<locations|wide>, or most-wide for the largest reply that the client
// accepts, with -graph while two graph replies are stored. A second process takes the
// samples: a thread in here would wait whenever the heap or the loader does.

type
  TMemoryPoint = record Private_, WorkingSet: Int64 end;

  // Shared with the sampling process.
  PWatched = ^TWatched;
  TWatched = record
    Stop, Samples, Peak, WorkingSet, GapTicks, Stored, StoredThen: Int64;
  end;

  TMemorySampler = class(TThread)
  private
    Lock: TRTLCriticalSection;
  public
    Graph: IGraphMeter;
    Outside: PWatched;
    Large, LargeMost, Arrived: Integer;
    Stages: String;
    constructor Create;
    procedure Sample(const Stage: String = ''; Change: Integer = 0);
    procedure Execute; override;
  end;

var Memories: TMemorySampler;

// The second process: --sample <process> <name of the shared memory>
procedure WatchMemory;
var P: PROCESS_MEMORY_COUNTERS; Process, Map, Timer: THandle; W: PWatched; Due, Last, Now: Int64;
begin
  SetThreadPriority(GetCurrentThread, THREAD_PRIORITY_TIME_CRITICAL);
  Process := OpenProcess(PROCESS_QUERY_INFORMATION or Windows.SYNCHRONIZE, False, StrToInt(ParamStr(2)));
  Map := OpenFileMappingW(FILE_MAP_WRITE, False, PWideChar(UnicodeString(ParamStr(3))));
  if (Process = 0) or (Map = 0) then RaiseLastOSError;
  W := MapViewOfFile(Map, FILE_MAP_WRITE, 0, 0, SizeOf(TWatched));
  Timer := NewSamplerTimer(nil, nil, 2, Windows.SYNCHRONIZE or $2);
  if (W = nil) or (Timer = 0) then RaiseLastOSError;
  Last := 0;
  repeat
    P := Default(PROCESS_MEMORY_COUNTERS);
    P.cb := SizeOf(P);
    if not GetProcessMemoryInfo(Process, P, SizeOf(P)) then RaiseLastOSError;
    Now := Counter;
    if (Last <> 0) and (Now - Last > W^.GapTicks) then W^.GapTicks := Now - Last;
    Last := Now;
    if Int64(P.PagefileUsage) > W^.Peak then begin
      W^.Peak := P.PagefileUsage;
      W^.StoredThen := W^.Stored;
    end;
    if Int64(P.WorkingSetSize) > W^.WorkingSet then W^.WorkingSet := P.WorkingSetSize;
    InterlockedIncrement64(W^.Samples);
    if W^.Stop <> 0 then Break;
    Due := -50000; // 5 ms
    if not SetWaitableTimer(Timer, Due, 0, nil, nil, False) then RaiseLastOSError;
    WaitForSingleObject(Timer, INFINITE);
  until WaitForSingleObject(Process, 0) = WAIT_OBJECT_0;
end;

// The largest text of this shape that the client accepts, with some room, by the
// client's own estimate. A fixed size would miss the limit when the estimate changes.
function MostBytes(const Shape: String): Integer;
const Sample = 4 * 1024 * 1024;
var W: TJsonWatch; Text: String;
begin
  Text := PeerAnswer(Shape, Sample);
  W.Reset;
  W.Read(PAnsiChar(Text), Length(Text));
  Need(W.Cost > Sample div 2, 'the estimate of the client');
  Result := Trunc(Min(63.0 * 1024 * 1024, 0.96 * LspMessageCost / W.Cost * Sample));
end;

function MemoryNow: TMemoryPoint;
var P: PROCESS_MEMORY_COUNTERS;
begin
  P := Default(PROCESS_MEMORY_COUNTERS);
  P.cb := SizeOf(P);
  if not GetProcessMemoryInfo(GetCurrentProcess, P, SizeOf(P)) then RaiseLastOSError;
  Result.Private_ := P.PagefileUsage;
  Result.WorkingSet := P.WorkingSetSize;
end;

constructor TMemorySampler.Create;
begin
  InitCriticalSection(Lock);
  inherited Create(True);
end;

// Any thread. Large counts editor replies of 1 MiB and more from the last byte
// until the tree is freed, and the graph replies whose text is stored.
procedure TMemorySampler.Sample(const Stage: String; Change: Integer);
var Stored: Int64;
begin
  EnterCriticalSection(Lock);
  try
    Stored := Graph.Stored;
    Outside^.Stored := Stored;
    Inc(Large, Change);
    LargeMost := Max(LargeMost, Large + Stored div GraphReplyLimit);
    if Stage <> '' then Stages := Stages + ' ' + Stage + '=' + IntToStr(MemoryNow.Private_);
  finally LeaveCriticalSection(Lock) end;
end;

procedure TMemorySampler.Execute;
var Timer: THandle; Due: Int64;
begin
  Timer := NewSamplerTimer(nil, nil, 2, Windows.SYNCHRONIZE or $2);
  if Timer = 0 then RaiseLastOSError;
  while not Terminated do begin
    Sample;
    Due := -50000; // 5 ms
    if not SetWaitableTimer(Timer, Due, 0, nil, nil, False) then RaiseLastOSError;
    WaitForSingleObject(Timer, INFINITE);
  end;
  CloseHandle(Timer);
end;

procedure MemoryStage(Stage: TLspStage; Id: Integer; Bytes: Int64);
const Names: array[TLspStage] of String = ('', '', 'received', 'parsed', 'dispatched', 'shown', 'freed');
begin
  // The meter counts a graph reply from its header on. This is the last byte.
  if (Stage = lsFrame) and (Id >= $40000000) and (Bytes = GraphReplyLimit) then InterlockedIncrement(Memories.Arrived);
  if (Bytes < 1024 * 1024) or (Id >= $40000000) or (Names[Stage] = '') then Exit;
  Memories.Sample(Names[Stage], Ord(Stage = lsFrame) - Ord(Stage = lsFreed));
end;

procedure TBench.Memory(const Name: String);
var Parts: TArray<String>; Bytes: Integer; Map: THandle; Shared: String; SI: TStartupInfoW; Watcher: TProcessInformation; Command: UnicodeString; Before, After: TMemoryPoint; T: QWord; Graph_: Boolean; Text, Outcome: String; Stored: Int64; Ended: DWORD;
  procedure Rest(Wait: Integer);
  begin
    T := GetTickCount64 + QWord(Wait);
    while GetTickCount64 < T do Spin;
  end;
begin
  Parts := Name.Split(['-']);
  Need(Length(Parts) in [2, 3], 'memory case');
  Graph_ := Length(Parts) = 3;
  if Parts[0] = 'most' then Bytes := MostBytes(Parts[1])
  else Bytes := StrToInt(Copy(Parts[0], 1, Length(Parts[0]) - 1)) * 1024 * 1024;
  MainFile := Root + 'one\main.cpp';
  OtherFile := '';
  SecondFile := Root + 'two\main.cpp';
  ForceDirectories(Root + 'one');
  ForceDirectories(Root + 'two');
  Text := 'int area(int, int);'#10'int main() { return area(1, 2); }'#10;
  TFile.WriteAllText(MainFile, Text);
  TFile.WriteAllText(SecondFile, Text);
  MainForm.Language.Configure(True, False, False, ParamStr(0));
  MainForm.OpenFile(SecondFile);
  MainForm.OpenFile(MainFile);
  Ready;
  Idle;
  TSessionAccess(Session(MainFile)).Client.Notify('lapis/references', TJSONObject.Create(
    ['bytes', Bytes, 'shape', Parts[1]]));
  Caret('int main', 'area', 1);
  Rest(1000);
  Memories := TMemorySampler.Create;
  Memories.Graph := Broker.Stored;
  Shared := 'Local\LapisMemory' + IntToStr(GetCurrentProcessId);
  Map := CreateFileMappingW(INVALID_HANDLE_VALUE, nil, PAGE_READWRITE, 0, SizeOf(TWatched), PWideChar(UnicodeString(Shared)));
  if Map = 0 then RaiseLastOSError;
  Memories.Outside := MapViewOfFile(Map, FILE_MAP_WRITE, 0, 0, SizeOf(TWatched));
  if Memories.Outside = nil then RaiseLastOSError;
  Before := MemoryNow;
  FillChar(SI, SizeOf(SI), 0);
  SI.cb := SizeOf(SI);
  Command := UnicodeString(Format('"%s" --sample %d %s', [ParamStr(0), GetCurrentProcessId, Shared]));
  UniqueString(Command);
  if not CreateProcessW(nil, PWideChar(Command), nil, nil, False, CREATE_NO_WINDOW, nil, nil, SI, Watcher) then RaiseLastOSError;
  T := GetTickCount64 + 10000;
  while (Memories.Outside^.Samples = 0) and (GetTickCount64 < T) do Spin;
  Need(Memories.Outside^.Samples > 0, 'the second process takes samples');
  LspProbe := MemoryStage;
  Memories.Start;
  if Graph_ then begin
    // Their text waits for the decoder, the most the graph may store.
    WireHoldDecoder(True);
    Roots := 0;
    Preemptible := True; // the editor's request comes to one of the two servers
    Submit(MainFile, 'textDocument/references', '{"pressure":{"bytes":8388608}}');
    Submit(SecondFile, 'textDocument/references', '{"pressure":{"bytes":8388608}}');
    T := GetTickCount64 + 30000;
    while (Broker.Stored.Stored < 2 * GraphReplyLimit) and (GetTickCount64 < T) do Spin;
    // The editor's request withdraws a graph reply that is still arriving. The product
    // keeps both only if they came in full before, and that is the most it can hold.
    while (Memories.Arrived < 2) and (GetTickCount64 < T) do Spin;
    Rest(200);
    Need((Memories.Arrived = 2) and (Broker.Stored.Stored = 2 * GraphReplyLimit), 'two whole graph replies are stored');
  end;
  Stored := Broker.Stored.Stored;
  MainForm.Statusbar.SimpleText := '';
  MenuPath('Search|Find References').Click;
  T := GetTickCount64 + 120000;
  repeat
    Spin;
    Outcome := MainForm.Statusbar.SimpleText;
  until ((Outcome <> '') and (Session(MainFile).Pending = 0)) or (GetTickCount64 > T);
  Need(Session(MainFile).Pending = 0, 'the reply is settled');
  Memories.Sample('settled');
  Need(not Graph_ or (Broker.Stored.Stored = 2 * GraphReplyLimit), 'both graph replies stay until the end');
  WireHoldDecoder(False);
  // What remains is taken when the decoder has ended, also on a busy machine.
  T := GetTickCount64 + 30000;
  while (Broker.Stored.Stored > 0) and (GetTickCount64 < T) do Spin;
  Need(Broker.Stored.Stored = 0, 'the graph replies are freed');
  Rest(1000);
  Memories.Outside^.Stop := 1;
  Need((WaitForSingleObject(Watcher.hProcess, 10000) = WAIT_OBJECT_0) and GetExitCodeProcess(Watcher.hProcess, Ended) and (Ended = 0),
    'the second process ends well');
  Memories.Terminate;
  Memories.WaitFor;
  LspProbe := nil;
  After := MemoryNow;
  Need((Memories.Large = 0) and (Memories.Outside^.Samples > 10), 'memory samples');
  WriteLn('memory case=', Name, ' before=', Before.Private_, ' peak=', Memories.Outside^.Peak, ' after=', After.Private_,
    ' ws_before=', Before.WorkingSet, ' ws_peak=', Memories.Outside^.WorkingSet, ' samples=', Memories.Outside^.Samples,
    ' gap_ms=', Format('%.3f', [Ms(Memories.Outside^.GapTicks)]), ' sampler=outside bytes=', Bytes, ' large_most=', Memories.LargeMost,
    ' stored=', Stored, ' stored_at_peak=', Memories.Outside^.StoredThen, ' stored_peak=', Broker.Stats.StoredPeak);
  WriteLn('stages', Memories.Stages);
  with Session(MainFile).Load do WriteLn('load inbox_text=', InboxPeak, ' inbox_cost=', InboxCostPeak,
    ' frame=', FramePeak, ' skipped=', Skipped, ' rejected=', Rejected);
  WriteLn('outcome ', Outcome);
  WritePeaks;
end;
