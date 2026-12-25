// SPDX-License-Identifier: GPL-2.0-or-later
// What the process really takes for one large editor reply, beside what the client
// estimates. One case for each process, because the system's peaks never fall.
// Cases: <MiB>m-<locations|wide>, with -graph while two graph replies are stored.

type
  TMemoryPoint = record Private_, WorkingSet: Int64 end;

  TMemorySampler = class(TThread)
  private
    Lock: TRTLCriticalSection;
    Last: Int64;
  public
    Graph: IGraphMeter;
    Peak: TMemoryPoint;
    Samples, Large, LargeMost: Integer;
    Gap: Double; // longest time between two samples in ms
    StoredThen: Int64; // graph text at the private peak
    Stages: String;
    constructor Create;
    procedure Sample(const Stage: String = ''; Change: Integer = 0);
    procedure Execute; override;
  end;

var Memories: TMemorySampler;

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
var M: TMemoryPoint; T, Stored: Int64;
begin
  EnterCriticalSection(Lock);
  try
    M := MemoryNow;
    T := Counter;
    Stored := Graph.Stored;
    if (Last <> 0) and (Ms(T - Last) > Gap) then Gap := Ms(T - Last);
    Last := T;
    Inc(Samples);
    Inc(Large, Change);
    LargeMost := Max(LargeMost, Large + Stored div GraphReplyLimit);
    if M.Private_ > Peak.Private_ then begin
      Peak.Private_ := M.Private_;
      StoredThen := Stored;
    end;
    Peak.WorkingSet := Max(Peak.WorkingSet, M.WorkingSet);
    if Stage <> '' then Stages := Stages + ' ' + Stage + '=' + IntToStr(M.Private_);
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
  if (Bytes < 1024 * 1024) or (Id >= $40000000) or (Names[Stage] = '') then Exit;
  Memories.Sample(Names[Stage], Ord(Stage = lsFrame) - Ord(Stage = lsFreed));
end;

procedure TBench.Memory(const Name: String);
var Parts: TArray<String>; Before, After: TMemoryPoint; T: QWord; Graph_: Boolean; Text, Outcome: String; Stored: Int64;
  procedure Rest(Wait: Integer);
  begin
    T := GetTickCount64 + QWord(Wait);
    while GetTickCount64 < T do Spin;
  end;
begin
  Parts := Name.Split(['-']);
  Need(Length(Parts) in [2, 3], 'memory case');
  Graph_ := Length(Parts) = 3;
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
    ['bytes', StrToInt(Copy(Parts[0], 1, Length(Parts[0]) - 1)) * 1024 * 1024, 'shape', Parts[1]]));
  Caret('int main', 'area', 1);
  Rest(1000);
  Memories := TMemorySampler.Create;
  Memories.Graph := Broker.Stored;
  Memories.Priority := tpTimeCritical;
  Before := MemoryNow;
  LspProbe := MemoryStage;
  Memories.Start;
  if Graph_ then begin
    // Their text waits for the decoder, the most the graph may store.
    WireHoldDecoder(True);
    Roots := 0;
    Preemptible := True; // the editor's request comes to one of the two servers
    Submit(MainFile, 'textDocument/references', '{"pressure":{"bytes":8388608}}');
    Submit(SecondFile, 'textDocument/references', '{"pressure":{"bytes":8388608}}');
    T := GetTickCount64 + 20000;
    while (Broker.Stored.Stored < 2 * GraphReplyLimit) and (GetTickCount64 < T) do Spin;
    Need(Broker.Stored.Stored = 2 * GraphReplyLimit, 'two stored graph replies');
    // Sent and received in full, so the next sample counts them.
    Rest(200);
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
  WireHoldDecoder(False);
  Rest(1000);
  Memories.Terminate;
  Memories.WaitFor;
  LspProbe := nil;
  After := MemoryNow;
  Need((Memories.Large = 0) and (Memories.Samples > 10), 'memory samples');
  WriteLn('memory case=', Name, ' before=', Before.Private_, ' peak=', Memories.Peak.Private_, ' after=', After.Private_,
    ' ws_before=', Before.WorkingSet, ' ws_peak=', Memories.Peak.WorkingSet, ' samples=', Memories.Samples,
    ' gap_ms=', Format('%.3f', [Memories.Gap]), ' large_most=', Memories.LargeMost,
    ' stored=', Stored, ' stored_at_peak=', Memories.StoredThen, ' stored_peak=', Broker.Stats.StoredPeak);
  WriteLn('stages', Memories.Stages);
  with Session(MainFile).Load do WriteLn('load inbox_text=', InboxPeak, ' inbox_cost=', InboxCostPeak,
    ' frame=', FramePeak, ' skipped=', Skipped, ' rejected=', Rejected);
  WriteLn('outcome ', Outcome);
  WritePeaks;
end;
