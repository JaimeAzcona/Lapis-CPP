// SPDX-License-Identifier: GPL-2.0-or-later
// M8.3a isolation measurements in the real main form, editor and client.
// Compiled twice by measure-isolation.ps1: against the unmodified M7 sources
// (-dCONTROL) and against this tree. See docs/milestones/M8_3A_HANDOFF.md for
// the frozen matrix and the pass rules.
//   IsolationBench --peer  -c <dir> <round> <attempts> <csv> [scenarios]
//   IsolationBench --live  -c <dir> <round> <attempts> <csv> <cpp|c|py> <index 0|1> [scenarios]
//   IsolationBench --trace -c <dir> <file> <graph 0|1>
//   IsolationBench --memory -c <dir> <case>
//   IsolationBench --files -c <dir> <round> <groups of keys> <csv> <cpp|py> <scenario of FileLoad> <m7|off|candidate>
// The scenario rename-dialog of --peer and --live opens the dialog without a graph.
program IsolationBench;

{$mode delphi}{$H+}{$codepage utf8}

uses Interfaces, {$IFDEF TICKSTEPS}IsolationSteps,{$ENDIF} Windows, SysUtils, Classes, StrUtils, Math, Forms, Controls, ComCtrls, StdCtrls, ExtCtrls, Menus, LCLType, LMessages,
  JwaPsApi, fpjson, jsonparser, SynEditKeyCmds, Generics.Collections, FpcFiles, FpcJsonAccess, LclMain, LclEditor, LclEditPreview, LclLanguage, LspClient, LspSession, LspManager,
  LspCapabilities, LspLifecycle, IsolationPeer, IsolationPressure, IsolationLifecycle, IsolationClientWork, IsolationScenarios, IsolationShort, FileLoad, FileWriter{$IFNDEF CONTROL}, LspFrames, LspFileWatch, LspDocuments, SpiderBroker, IsolationMethods{$ENDIF};

type
  TSessionAccess = class(TLspSession);

  TQualAttempt = record
    Line, Column, Version, TargetVersion: Integer;
    Lease, Stamp: Int64;
  end;

{$I IsolationTimerTypes.inc}

  // Counted attempts of one command.
  TSpread = record
    Count: Integer;
    Halves: Boolean; // decided before the first attempt
    Quarters: array[0..3] of Integer;
    procedure Add(const S: TPressureSample; Live: Boolean);
    function Even(Attempts: Integer): Boolean;
    function Enough(Attempts: Integer; Live: Boolean): Boolean;
  end;

  TBench = class
    Root, MainFile, OtherFile, SecondFile: String;
    Csv: TextFile;
    CsvName: String;
    RowCount, PairNo, Phase, KeyNo: Integer;
    Target, RunId: String;
    Round: Integer;
    Stall: TStall;
    FormWindowProc: TWndMethod;
    FormPainted: Int64;
    Naive: Integer; // M7: unanswered graph requests
    Ticks, Witness: TSlices;
    Timer: TTimer;
    Items: TArray<String>;
    Got, Failures, Pressed, Popups: Integer;
    Preview: String;
    T0, Shown: Int64;
    NewName: String;
    Samples: array[1..2] of TPressureSample;
    Roots: Integer;
    KeyPress: Boolean;
    {$IFNDEF CONTROL}
    Broker: TGraphBroker;
    FormTickets: TDictionary<Int64, Boolean>;
    QualLines: TDictionary<Int64, TQualAttempt>;
    QualUnique: TDictionary<Integer, Boolean>;
    QualRejected: Integer;
    FormSubmitted, FormSent, FormCompleted, FormUnsent, FormHeld: Integer;
    Outcomes: array[0..Ord(High(TGraphOutcome))] of Integer; // of the stream
    Finished, Late: Integer; // single graph requests, and those the product would have given up
    {$ENDIF}
    Limit: Integer; // clangd's --limit-references, 0: none
    Asked: Integer; // graph requests of the live runs
    NaiveAt: Int64;
    // When the editor's request should reach the server, see Plan.
    Firsts: array[0..8,0..3] of Integer; // see FirstOf
    Lags: array[0..8] of Double; // ms from the command to its request
    DialogLag, BeforeWait, DialogWait, LastWait, ThinkMs: Double;
    Accepted: Int64; // the dialog was told to close
    Preemptible: Boolean; // the editor may displace a request made outside a row
    AskLate: Boolean; // the graph asks after the command has begun
    LateMethod, LateParams: String;
    Current: String; // the command of this attempt
    Clean: Boolean; // nothing of an earlier attempt was under way when it began
    TurnMs: Double; // from a change to the first answer of the stream
    Appeared, SentAt: Int64; // when the diagnostic was drawn, and its change was sent
    {$IFNDEF CONTROL}
    // The product's limits and those of the bench. A stream of short requests.
    Default_, Harsh: TGraphLimits;
    SizePath: String;
    SizeValue: Integer;
    Streaming, StreamDeferred, DeepPressure: Boolean;
    StreamUri: String;
    StreamChanged, StreamWritten, StreamArrived: Int64;
    StreamLine, StreamChar, StreamDone, StreamBad, StreamFrom, StreamAt, StreamSent, StreamAll: Integer;
    {$ENDIF}
    procedure Think(Wait: Double; Messages: Boolean);
    procedure BeforeRequest(const Method: String);
    procedure Pause(Wait: Double; Messages: Boolean = True);
    procedure Plan(Op, Quarter: Integer; Answer: Double);
    procedure Learn(Op: Integer);
    function FirstOf(Op, N: Integer): Integer;
    procedure CheckSpread(const S: TSpread; const Op: String; Tried, Attempts: Integer; Live: Boolean);
    procedure TellServers;
    procedure FormKeyPaint(var Message: TLMessage);
    procedure FormTyping(const Kind, Scenario, Condition: String; Groups: Integer);
    {$IFNDEF CONTROL}
    procedure FormGraphStarted(Ticket: Int64);
    procedure DrainFormGraph;
    {$ENDIF}
    procedure Dialogs(const Want, Kind: String; Attempts: Integer);
    {$IFNDEF CONTROL}procedure Memory(const Name: String);{$ENDIF}
    procedure Broken(Sender: TObject; E: Exception);
    procedure StartPressure(const Scenario, Op, Kind: String; Index, Both: Boolean);
    procedure FinishPressure;
    function PressureOverlap(KeyStart: Int64): Boolean;
    function PressureValid: Boolean;
    function PressureFields(KeyStart: Int64): String;
    procedure RequireIndex(const Params: String);
    {$IFNDEF CONTROL}
    function FixtureByteBound(const Path: String): Integer;
    procedure Tick;
    procedure Feed;
    procedure Streamed(Ticket: Int64; Outcome: TGraphOutcome; Reply: TGraphReply);
    procedure StartStream(const Limits: TGraphLimits);
    procedure StopStream;
    procedure Graph(Ticket: Int64; Outcome: TGraphOutcome; Reply: TGraphReply);
    {$ENDIF}
    procedure Beat(Sender: TObject);
    procedure Slices(const Scenario: String);
    procedure NaiveReply(Value: TJSONValue; const Error: String);
    procedure EnterName(Data: PtrInt);
    procedure ClosePreview(Data: PtrInt);
    procedure FormShown(Sender: TObject; Form: TCustomForm);
    function Main: TEditor;
    function Session(const Path: String): TLspSession;
    procedure Submit(const Path, Method, Params: String);
    // Graph work is still under way: with the server, on its way back or not delivered.
    function Owed: Boolean;
    procedure Idle;
    procedure Press(const Method, Params: String; Both: Boolean);
    function Completion(Expect: Integer; const First: String): Double;
    function Definition(Line, Col: Integer): Double;
    function Hover(const Expect: String): Double;
    function EditNow(Line, Col: Integer): Double;
    function CodeAction: Double;
    function GoBack: Double;
    function OtherRoot: Double;
    function Diagnostics(const Bad: String): Double;
    function Rename(const Expect: String): Double;
    procedure Row(const Scenario, Op: String; Took: Double; KeyStart: Int64 = 0);
    procedure Caret(const Line, Before: String; Skip: Integer);
    procedure Ready;
    procedure Peer(const Names: String; Attempts: Integer);
    procedure Typing(const Scenario, Pressure: String; Both: Boolean; Attempts: Integer);
    procedure Live(const Kind: String; Index: Boolean; const Names: String; Attempts: Integer);
  end;

const Variant = {$IFDEF CONTROL}'m7'{$ELSE}'candidate'{$ENDIF};

var
  Frequency: Int64;
  PerMs: Double = 1; // processor cycles
  Bench: TBench;
  {$IFNDEF CONTROL}
  Watched: Integer;
  Stages: array[TLspStage] of Int64;
  {$ENDIF}

function QueryThreadCycleTime(Thread: THandle; out Cycles: QWord): LongBool; stdcall; external 'kernel32.dll';

function Counter: Int64;
begin QueryPerformanceCounter(Result) end;

function Ms(Ticks: Int64): Double;
begin Result := Ticks * 1000.0 / Frequency end;

// Cycles of a busy millisecond. The best of several, as any of them can be interrupted.
function CyclesPerMs: Double;
var I: Integer; T: Int64; A, B: QWord;
begin
  Result := 0;
  for I := 1 to 20 do begin
    T := Counter;
    QueryThreadCycleTime(GetCurrentThread, A);
    repeat until Ms(Counter - T) >= 1;
    QueryThreadCycleTime(GetCurrentThread, B);
    if (B - A) / Ms(Counter - T) > Result then Result := (B - A) / Ms(Counter - T);
  end;
end;

procedure Need(Ok: Boolean; const What: String);
begin
  if not Ok then raise Exception.Create('FAIL ' + What);
end;

// The highest values since the process began, from the system's own counters.
procedure WritePeaks;
var P: PROCESS_MEMORY_COUNTERS;
begin
  P := Default(PROCESS_MEMORY_COUNTERS);
  P.cb := SizeOf(P);
  if GetProcessMemoryInfo(GetCurrentProcess, P, SizeOf(P)) then
    WriteLn('process private_peak=', P.PeakPagefileUsage, ' working_set_peak=', P.PeakWorkingSetSize);
end;

procedure Spin;
var None: THandle;
begin
  Application.ProcessMessages;
  None := 0;
  MsgWaitForMultipleObjects(0, None, False, 1, QS_ALLINPUT);
end;

{$IFNDEF CONTROL}
procedure Probe(Stage: TLspStage; Id: Integer; Bytes: Int64);
begin
  if (Id <= 0) or (Id >= $40000000) then Exit;
  if Stage = lsQueued then begin
    Watched := Id;
    FillChar(Stages, SizeOf(Stages), 0);
  end;
  if Id = Watched then Stages[Stage] := Counter;
end;

const OutcomeNames: array[TGraphOutcome] of String = ('answered','empty','capped','error','invalid',
  'oversized','overloaded','cancelled','preempted','stale','timeout','unsupported','unavailable','disconnected', 'deferred');

function Allow(Session: TLspSession; const Method: String): Boolean;
begin Result := True end;

procedure TBench.Graph(Ticket: Int64; Outcome: TGraphOutcome; Reply: TGraphReply);
var I: Integer;
begin
  for I := 1 to Roots do if Samples[I].Ticket = Ticket then begin
    Need(Samples[I].Delivery = 'missing', 'single graph callback');
    Samples[I].Delivery := OutcomeNames[Outcome];
    Samples[I].Taken := Counter;
    if Reply <> nil then Samples[I].Seen := Reply.Seen;
    Exit;
  end;
  if Preemptible and (Outcome in [goCapped, goPreempted, goTimedOut]) then Exit;
  Need(Outcome = goAnswered, 'graph setup ' + OutcomeNames[Outcome]);
  if Reply <> nil then begin
    Items := Copy(Reply.Items);
    Inc(Got);
  end;
end;
{$ENDIF}

{$I IsolationTimers.inc}

function MenuPath(const Path: String): TMenuItem;
var Part, S: String; I: Integer; Next: TMenuItem;
begin
  Result := MainForm.MainMenu.Items;
  for Part in Path.Split(['|']) do begin
    Next := nil;
    for I := 0 to Result.Count - 1 do begin
      S := StringReplace(StringReplace(Result.Items[I].Caption, '&', '', [rfReplaceAll]), '...', '', [rfReplaceAll]);
      if Pos(#9, S) > 0 then S := Copy(S, 1, Pos(#9, S) - 1);
      if SameText(S, Part) then Next := Result.Items[I];
    end;
    Need(Next <> nil, 'menu ' + Path);
    Result := Next;
  end;
end;

{ Graph pressure. The candidate uses the broker, M7 the client directly. }

procedure TBench.NaiveReply(Value: TJSONValue; const Error: String);
var I: Integer; Paths: TStringList;
begin
  Dec(Naive);
  NaiveAt := Counter;
  Need((Error = '') and (Value is TJSONArray), 'M7 setup ' + Error);
  if Roots = 1 then begin
    Paths := TStringList.Create;
    try
      Paths.Sorted := True;
      Paths.Duplicates := dupIgnore;
      for I := 0 to Value.Count - 1 do Paths.Add(Value.Items[I].GetPath('uri').AsString);
      Samples[1].Items := Value.Count;
      Samples[1].Files := Paths.Count;
    finally Paths.Free end;
    Exit;
  end;
  if Value is TJSONArray then begin
    Items := nil;
    if Value.Count < 5 then
      for I := 0 to Value.Count - 1 do Items := Items + [TJSONArray(Value)[I].AsJSON];
    Inc(Got);
  end;
end;

function TBench.Session(const Path: String): TLspSession;
begin
  Result := MainForm.Language.SessionFor(Path);
end;

{$IFNDEF CONTROL}
function TBench.FixtureByteBound(const Path: String): Integer;
var Info: TSearchRec;
begin
  // Generated fixtures are saved before the run. The only edits in this bench
  // are bounded single-character changes. Reserve 4096 bytes for those edits.
  if SizePath <> Path then begin
    SizeValue := 0;
    if FindFirst(Path, faAnyFile, Info) = 0 then begin
      if (Info.Size > 0) and (Info.Size <= MaxInt - 4096) then SizeValue := Info.Size + 4096;
      FindClose(Info);
    end;
    SizePath := Path;
  end;
  Result := SizeValue;
end;
{$ENDIF}
procedure TBench.Submit(const Path, Method, Params: String);
{$IFDEF CONTROL}
begin
  Inc(Naive);
  Need(TSessionAccess(Session(Path)).Client.Request(Method, GetJSON(Params, True), NaiveReply) <> 0, 'naive request');
end;
{$ELSE}
var I: TGraphIntent; Ticket, Token: Int64;
begin
  I := Default(TGraphIntent);
  I.Method := Method;
  I.Path := Path;
  I.DocumentBytes := FixtureByteBound(Path);
  I.Params := Params;
  I.Receiver := Graph;
  // From here on a wait can be the graph's doing.
  if (Stall <> nil) and (Stall.Work = 0) then Stall.Work := Counter;
  // Deliberate expensive pressure is explicitly initiated and remains serial.
  if ((Roots = 0) and (Method = 'textDocument/prepareCallHierarchy')) or
     (Method = 'textDocument/references') or (Method = 'callHierarchy/incomingCalls') or
     (Method = 'callHierarchy/outgoingCalls') then begin
    DeepPressure := True;
    Token := Broker.BeginDeepBatch(1);
    Ticket := Broker.SubmitDeep(Token, I);
  end else begin
    if DeepPressure then begin Broker.BeginBatch(MaxInt); DeepPressure := False end;
    Ticket := Broker.Submit(I);
  end;
  Need(Ticket <> 0, 'graph intent');
  if Roots > 0 then Samples[1 + Ord(Path = SecondFile)].Ticket := Ticket;
end;
{$ENDIF}

function TBench.Owed: Boolean;
{$IFDEF CONTROL}
begin Result := Naive > 0 end;
{$ELSE}
var S: TLspSession;
begin
  Result := Assigned(Broker) and (Broker.InFlight > 0);
  for S in MainForm.Language.Servers.All do Result := Result or (S.SideOwed > 0);
end;
{$ENDIF}

procedure TBench.Idle;
var T: QWord; Busy: Boolean; S: TLspSession; Path: String;
begin
  T := GetTickCount64 + 30000;
  repeat
    Spin;
    Busy := Owed;
    {$IFNDEF CONTROL}
    if Broker <> nil then Busy := Busy or (Broker.Stored.Stored > 0) or (Broker.InFlight + Broker.Waiting > 0);
    {$ENDIF}
    for Path in TArray<String>.Create(MainFile, OtherFile, SecondFile) do if Path <> '' then begin
      S := Session(Path);
      Busy := Busy or (S = nil) or (S.State <> csReady) or
        {$IFDEF CONTROL}not TSessionAccess(S).Client.ProbeQuiet{$ELSE}not S.Quiet{$ENDIF};
    end;
  until not Busy or (GetTickCount64 > T);
  Need(not Busy, 'the previous graph work ends');
end;

{$I IsolationPressureRun.inc}

// Wait for all graph writes. Collection state does not prove wire overlap.
procedure TBench.Press(const Method, Params: String; Both: Boolean);
var Began: Int64;
begin
  Need(Roots = 1 + Ord(Both), 'armed graph pressure');
  Submit(MainFile, Method, Params);
  // No editor request goes there that could release a held reply.
  if Both then Submit(SecondFile, Method, StringReplace(Params, '"hold":true,', '', []));
  // No messages here at first: a fast server would answer before the command.
  Began := Counter;
  {$IFDEF CONTROL}
  Need(False, 'M7 is a control only');
  {$ELSE}
  repeat
    if WireSent(1) and (not Both or WireSent(2)) then Break;
    Tick;
    if (Ms(Counter - Began) > 2) and (LastWait < 0) then Application.ProcessMessages;
    ThreadSwitch;
  until (Broker.InFlight + Broker.Waiting = 0) or (Ms(Counter - Began) > 5000);
  {$ENDIF}
end;

{ Foreground commands, from the menu to the visible, verified result }

function TBench.Main: TEditor;
begin
  Result := MainForm.FindEditor(MainFile);
end;

procedure TBench.Caret(const Line, Before: String; Skip: Integer);
var I, X: Integer;
begin
  if MainForm.Editor <> Main then MainForm.OpenFile(MainFile);
  for I := 0 to Main.Text.Lines.Count - 1 do
    if Pos(Line, Main.Text.Lines[I]) > 0 then begin
      X := Pos(Before, Main.Text.Lines[I]);
      Need(X > 0, 'fixture column');
      Main.Text.LogicalCaretXY := Point(X + Skip, I + 1);
      Exit;
    end;
  Need(False, 'fixture line ' + Line);
end;

{$I IsolationVisible.inc}

{$I IsolationDiagnostics.inc}

{$I IsolationRows.inc}

procedure TBench.Ready;
var T: QWord; Path: String;
begin
  T := GetTickCount64 + 60000;
  for Path in TArray<String>.Create(MainFile, OtherFile, SecondFile) do
    if Path <> '' then
      while ((Session(Path) = nil) or (Session(Path).State <> csReady)) and (GetTickCount64 < T) do Spin;
  Need((Session(MainFile) <> nil) and (Session(MainFile).State = csReady), 'the server is ready: ' + MainForm.LanguageStatus.Caption);
  Pressed := 0;
  Limit := StrToInt(GetEnvironmentVariable('LAPIS_ISO_REFLIMIT'));
  Timer := TTimer.Create(nil);
  Timer.Interval := 15; // that of the broker, which gets its ticks from here
  Timer.OnTimer := Beat;
  {$IFNDEF CONTROL}
  Broker := TGraphBroker.Create(MainForm.Language.Servers, Allow, False);
  Default_ := Broker.Limits;
  // The end of a batch gives up what was never sent. Without it each timeout of a stream
  // is a request that was sent and had no answer within the product's limit.
  Default_.BatchMs := 3600000;
  // Harsher than the product: no quiet time and no rate limit.
  Broker.Limits.QuietMs := 0;
  Broker.Limits.StartsPerSecond := 1000000;
  Broker.Limits.RequestMs := 30000;
  Broker.Limits.RestMs := 0;
  Broker.Limits.DiagnosticsMs := 0;
  Broker.Limits.BatchMs := 3600000;
  Harsh := Broker.Limits;
  Broker.BeginBatch(MaxInt);
  {$ENDIF}
end;

// One process for each project. A second one would be a restart, or a clone.
procedure TBench.TellServers;
var Path, Exe: String; Seen: TArray<TLspSession>; S, Known: TLspSession; N: Integer;
begin
  Seen := nil;
  for Path in TArray<String>.Create(MainFile, OtherFile, SecondFile) do if Path <> '' then begin
    S := Session(Path);
    for Known in Seen do if Known = S then S := nil;
    if S <> nil then Seen := Seen + [S];
  end;
  N := WireStarts(Exe);
  WriteLn('servers starts=', N, ' sessions=', Length(Seen), ' exe=', Exe);
end;

{$I IsolationSchedule.inc}

{$I IsolationFiles.inc}

{$IFNDEF CONTROL}{$I IsolationMemory.inc}{$ENDIF}

{ Session traces: the same script on both trees, and with graph pressure }

type
  TPeerSession = class(TLspSession)
  protected
    function FindServer: String; override;
    function Arguments: String; override;
  public
    class function LanguageId(const FileName: String): String; override;
    class function ServerName: String; override;
  end;

  TTrace = class
    Rows, Texts: TStringList;
    Manager: TLspManager;
    A, B, C: String;
    S: TLspSession;
    Chain, Kill: Boolean;
    Results: Integer;
    {$IFNDEF CONTROL}Broker: TGraphBroker; Sent: Integer;
    procedure Graph(Ticket: Int64; Outcome: TGraphOutcome; Reply: TGraphReply);{$ENDIF}
    procedure Setup(Session: TLspSession);
    function Read(const FileName: String; out Text: String): Boolean;
    procedure Finished(Sender: TObject; Id: Integer; Outcome: TLspOutcome);
    procedure Located(const FileName: String; Line, Char: Integer);
    procedure Places(const Locations: TLspLocations; const Error: String);
    procedure Hovered(const Text: String);
    procedure Renamed(const Changes: TLspWorkspaceEdit; const Error: String);
    procedure Acted(const Actions: TLspCodeActions; Refused: Integer; const Error: String);
    procedure Edit(const Path, Text: String);
    procedure Settle;
    procedure Step(const Name: String);
    procedure Run(const FileName: String; Pressure: Boolean);
  end;

function TPeerSession.FindServer: String; begin Result := ParamStr(0) end;
function TPeerSession.Arguments: String; begin Result := '--background-index=false' end;
class function TPeerSession.ServerName: String; begin Result := 'peer' end;
class function TPeerSession.LanguageId(const FileName: String): String; begin Result := 'cpp' end;

{$IFNDEF CONTROL}
procedure TTrace.Graph(Ticket: Int64; Outcome: TGraphOutcome; Reply: TGraphReply);
begin end;
{$ENDIF}

procedure TTrace.Setup(Session: TLspSession);
begin
  Session.ReadBuffer := Read;
  Session.OnFinished := Finished;
end;

function TTrace.Read(const FileName: String; out Text: String): Boolean;
begin
  Text := Texts.Values[ExtractFileName(FileName)];
  Result := True;
end;

procedure TTrace.Finished(Sender: TObject; Id: Integer; Outcome: TLspOutcome);
const Names: array[TLspOutcome] of String = ('disconnected', 'retired', 'cancelled', 'stale', 'error', 'success');
begin
  Rows.Add(Format('  finished #%d %s', [Id, Names[Outcome]]));
  Inc(Results);
end;

procedure TTrace.Located(const FileName: String; Line, Char: Integer);
var Id: Integer; T: QWord;
begin
  Rows.Add(Format('  definition %s %d:%d', [ExtractFileName(FileName), Line, Char]));
  if Chain then begin
    Chain := False;
    Rows.Add('  asked from a callback ' + BoolToStr(S.Hover(A, 1, 5, Hovered, @Id), 'yes', 'no') + ' #' + IntToStr(Id));
  end;
  if Kill then begin
    Kill := False;
    TSessionAccess(S).Client.Notify('exit', nil);
    T := GetTickCount64 + 5000;
    while (S.State = csReady) and (GetTickCount64 < T) do Spin;
    Rows.Add('  connection ended inside the callback ' + BoolToStr(S.State <> csReady, 'yes', 'no'));
  end;
end;

procedure TTrace.Places(const Locations: TLspLocations; const Error: String);
begin
  Rows.Add(Format('  definitions %d "%s"', [Length(Locations), Error]));
end;

procedure TTrace.Hovered(const Text: String);
begin
  Rows.Add('  hover "' + Text + '"');
end;

procedure TTrace.Renamed(const Changes: TLspWorkspaceEdit; const Error: String);
begin
  Rows.Add(Format('  rename %d files "%s"', [Length(Changes), Error]));
end;

procedure TTrace.Acted(const Actions: TLspCodeActions; Refused: Integer; const Error: String);
begin
  Rows.Add(Format('  actions %d refused %d "%s"', [Length(Actions), Refused, Error]));
end;

procedure TTrace.Edit(const Path, Text: String);
begin
  Texts.Values[ExtractFileName(Path)] := Text;
  Manager.Find(Path).DocumentChanged(Path);
end;

// 500 ms: longer than the edit timer, and than any late reply here.
procedure TTrace.Settle;
var T: QWord; D: TLspDiagnostic;
begin
  T := GetTickCount64 + 500;
  while GetTickCount64 < T do Spin;
  for D in S.Diagnostics(A) do Rows.Add('  diagnostic ' + D.Message);
end;

procedure TTrace.Step(const Name: String);
{$IFNDEF CONTROL}var I: TGraphIntent; T: QWord;{$ENDIF}
begin
  Rows.Add(Name);
  {$IFNDEF CONTROL}
  if (Broker = nil) or (S.State <> csReady) then Exit;
  Broker.BeginBatch(8);
  I := Default(TGraphIntent);
  I.Method := 'textDocument/references';
  I.Path := A;
  I.Params := '{"pressure":{"hold":true,"bytes":2097152,"n":' + IntToStr(Rows.Count) + '}}';
  I.Receiver := Graph;
  Broker.Submit(I);
  I.Path := C;
  Broker.Submit(I);
  T := GetTickCount64 + 1000;
  repeat Spin; Broker.Tick until (Broker.InFlight = 2) or (Broker.Hold = ghUnsynchronized) or (GetTickCount64 > T);
  Inc(Sent, Broker.InFlight);
  {$ENDIF}
end;

procedure TTrace.Run(const FileName: String; Pressure: Boolean);
var Id: Integer; T: QWord; Dir: String; F: TSearchRec; Names, Log: TStringList; I, K: Integer; Ok: Boolean;
begin
  Rows := TStringList.Create;
  Texts := TStringList.Create;
  // The same for every build: open files are sent again in the order of their path's hash.
  Dir := ExtractFilePath(FileName) + 'trace-log\';
  ForceDirectories(Dir);
  if FindFirst(Dir + '*.log', faAnyFile, F) = 0 then repeat SysUtils.DeleteFile(Dir + F.Name) until FindNext(F) <> 0;
  SysUtils.FindClose(F);
  Windows.SetEnvironmentVariable('LAPIS_PEER_LOG', PChar(Dir));
  A := Dir + 'one\main.cpp';
  B := Dir + 'one\head.cpp';
  C := Dir + 'two\main.cpp';
  Texts.Values['main.cpp'] := 'int area;';
  Texts.Values['head.cpp'] := 'int area;';
  Manager := TLspManager.Create(Setup);
  Rows.Add('open');
  S := Manager.Bind(A, '', TPeerSession);
  Manager.Bind(B, '', TPeerSession);
  Manager.Bind(C, '', TPeerSession);
  T := GetTickCount64 + 5000;
  while ((S.State <> csReady) or (Manager.Find(C).State <> csReady)) and (GetTickCount64 < T) do Spin;
  Settle;
  {$IFNDEF CONTROL}
  if Pressure then begin
    Broker := TGraphBroker.Create(Manager, Allow);
    Broker.Limits.QuietMs := 0;
    Broker.Limits.StartsPerSecond := 1000000;
  end;
  {$ENDIF}
  Step('definition');
  S.FindDefinition(A, 1, 5, False, Located); Settle;
  Step('protocol error');
  S.FindDefinitions(A, 99, 1, False, Places); Settle;
  Step('hover');
  S.Hover(A, 1, 5, Hovered); Settle;
  Step('rename');
  S.Rename(A, 1, 5, 'surface', Renamed); Settle;
  Step('code actions');
  S.CodeActions(A, 1, 5, Acted); Settle;
  Step('request, then edit its document');
  S.FindDefinition(A, 1, 5, False, Located); Edit(A, 'int area1;'); Settle;
  Step('hover, then edit another document');
  S.Hover(A, 1, 5, Hovered); Edit(B, 'int area2;'); Settle;
  Step('rename, then edit another document');
  S.Rename(A, 1, 5, 'surface', Renamed); Edit(B, 'int area3;'); Settle;
  Step('code actions, then edit another document');
  S.CodeActions(A, 1, 5, Acted); Edit(B, 'int area4;'); Settle;
  Step('edit both, then ask');
  Edit(A, 'int area5;'); Edit(B, 'int area6;'); S.FindDefinition(A, 1, 5, False, Located); Settle;
  Step('cancel');
  S.FindDefinition(A, 1, 5, False, Located, @Id);
  Rows.Add('  id ' + IntToStr(Id));
  S.Cancel(Id);
  Rows.Add('  after cancel');
  S.Cancel(Id); Settle;
  Step('cancel, then ask again');
  S.FindDefinition(A, 1, 5, False, Located, @Id);
  S.Cancel(Id);
  S.Hover(A, 1, 5, Hovered, @Id); Settle;
  Step('refused');
  Ok := S.FindDefinition(Dir + 'closed.cpp', 1, 1, False, Located, @Id);
  Rows.Add(Format('  accepted %d id %d', [Ord(Ok), Id])); Settle;
  Step('ask from a callback');
  Chain := True;
  S.FindDefinition(A, 1, 5, False, Located); Settle;
  Step('save');
  Edit(A, 'int area7;'); S.DocumentSaved(A); S.DocumentSaved(B); Settle;
  Step('second root');
  Manager.Find(C).FindDefinition(C, 1, 5, False, Located); S.FindDefinition(A, 1, 5, False, Located);
  // Two servers may answer in either order.
  K := Rows.Count;
  Settle;
  Names := TStringList.Create;
  while Rows.Count > K do begin Names.Add(Rows[K]); Rows.Delete(K) end;
  Names.Sort;
  Rows.AddStrings(Names);
  Names.Clear;
  Step('close and reopen');
  Manager.Close(B); Manager.Bind(B, '', TPeerSession); Edit(B, 'int area8;'); Settle;
  Step('connection ends inside a callback');
  Kill := True;
  S.FindDefinition(A, 1, 5, False, Located);
  S.Hover(A, 1, 5, Hovered);
  T := GetTickCount64 + 10000;
  repeat Spin until ((S.State = csReady) and not Kill) or (GetTickCount64 > T);
  Settle;
  Step('after the restart');
  S.FindDefinition(A, 1, 5, False, Located, @Id);
  Rows.Add('  id ' + IntToStr(Id)); Settle;
  Step('retire');
  S.FindDefinition(A, 1, 5, False, Located);
  Manager.Close(A);
  Manager.Close(B);
  Rows.Add('  retired');
  T := GetTickCount64 + 500;
  while GetTickCount64 < T do Spin;
  {$IFNDEF CONTROL}
  if Broker <> nil then begin
    WriteLn('graph requests in flight during the script: ', Sent);
    Need(Sent >= 16, 'graph pressure during the script');
  end;
  Broker.Free;
  {$ENDIF}
  Manager.Free;
  T := GetTickCount64 + 9000;
  while (PendingLspShutdowns <> 0) and (GetTickCount64 < T) do Spin;
  // What each server saw from the editor.
  if FindFirst(Dir + '*.log', faAnyFile, F) = 0 then repeat Names.Add(F.Name) until FindNext(F) <> 0;
  SysUtils.FindClose(F);
  Names.Sort;
  Log := TStringList.Create;
  for I := 0 to Names.Count - 1 do begin
    Log.LoadFromFile(Dir + Names[I]);
    // The two first servers start at the same time. Tell them by their documents.
    if Pos('head.cpp', Log.Text) = 0 then Names[I] := '9' + Names[I] else Names[I] := '0' + Names[I];
  end;
  Names.Sort;
  for I := 0 to Names.Count - 1 do begin
    Log.LoadFromFile(Dir + Copy(Names[I], 2, MaxInt));
    Rows.Add('server ' + IntToStr(I + 1));
    for K := 0 to Log.Count - 1 do
      if (Copy(Log[K], 1, 2) <> 'G ') and (Log[K] <> 'exit') and (Pos('shutdown', Log[K]) <> 1) then Rows.Add('  ' + Log[K]);
  end;
  Rows.SaveToFile(FileName);
end;

var I: Integer; T: QWord;
begin
  AddCommands;
  if Pos('--background-index', ParamStr(1)) = 1 then begin RunIsolationPeer; Halt(0) end;
  if ParamStr(1) = '--write' then begin WriteFiles; Halt(0) end;
  {$IFNDEF CONTROL}
  if ParamStr(1) = '--sample' then begin
    QueryPerformanceFrequency(Frequency);
    WatchMemory;
    Halt(0);
  end;
  {$ENDIF}
  QueryPerformanceFrequency(Frequency);
  Need(Frequency = 10000000, 'a clock of 10 MHz, as the report expects');
  Application.Initialize;
  try
    if ParamStr(1) = '--trace' then begin
      with TTrace.Create do Run(ExpandFileName(ParamStr(4)), ParamStr(5) = '1');
      WriteLn('DONE');
      Halt(0);
    end;
    Need((ParamStr(2) = '-c') and ((ParamCount >= 6) or (ParamStr(1) = '--memory')), 'arguments');
    Application.CreateForm(TMainForm, MainForm);
    MainForm.SetBounds(0, 0, 1200, 800);
    MainForm.Show;
    Bench := TBench.Create;
    Application.OnException := Bench.Broken;
    DefaultFormatSettings.DecimalSeparator := '.';
    Bench.Root := IncludeTrailingPathDelimiter(ExpandFileName(ParamStr(3))) + 'work\';
    {$IFNDEF CONTROL}
    if ParamStr(1) = '--memory' then begin
      Bench.Memory(ParamStr(4));
      WriteLn('DONE');
      Flush(Output);
      ClientWorkFlush; WireFlush; TerminateProcess(GetCurrentProcess, 0);
    end;
    {$ENDIF}
    SeparateArm := GetEnvironmentVariable('LAPIS_ISO_ARM');
    if SeparateArm <> '' then begin
      Need((ParamStr(1) = '--live') and
        ((GetEnvironmentVariable('LAPIS_POLICY_FIXED_PRESSURE') = '1') or
         ((GetEnvironmentVariable('LAPIS_POLICY_NATURAL') = '1') and (ParamStr(9) = 'stream'))),
        'separate arms require explicit fixed pressure or natural stream');
      {$IFDEF CONTROL}
      Need(SeparateArm = 'm7', 'invalid control arm');
      {$ELSE}
      Need((SeparateArm = 'graph-on') or (SeparateArm = 'graph-off'), 'invalid candidate arm');
      {$ENDIF}
      Sides := 1;
    end;
    Bench.RunId := GetEnvironmentVariable('LAPIS_ISO_RUN');
    Need(Bench.RunId <> '', 'missing run id');
    RandSeed := StrToInt(GetEnvironmentVariable('LAPIS_ISO_SEED'));
    Bench.CsvName := ExpandFileName(ParamStr(6));
    AssignFile(Bench.Csv, Bench.CsvName);
    Rewrite(Bench.Csv);
    Bench.Round := StrToInt(ParamStr(4));
    Bench.Stall := TStall.Create(True);
    Bench.Stall.Window := MainForm.Handle;
    PerMs := CyclesPerMs;
    DuplicateHandle(GetCurrentProcess, GetCurrentThread, GetCurrentProcess, @Bench.Stall.UI, 0, False, DUPLICATE_SAME_ACCESS);
    Bench.Stall.Priority := tpHighest;
    if GetEnvironmentVariable('LAPIS_POLICY_NATURAL') = '1' then WriteLn('EXPERIMENT fixed natural stream; not qualification');
    if GetEnvironmentVariable('LAPIS_POLICY_FIXED_PRESSURE') = '1' then WriteLn('EXPERIMENT fixed explicit pressure; not qualification');
    Bench.Stall.Start;
    OnBefore := Bench.BeforeRequest;
    Screen.AddHandlerFormVisibleChanged(Bench.FormShown);
    {$IFNDEF CONTROL}LspProbe := Probe;{$ENDIF}
    if ParamStr(1) = '--files' then Bench.FormTyping(ParamStr(7), ParamStr(8), ParamStr(9), StrToInt(ParamStr(5)))
    else if ParamStr(1) = '--peer' then Bench.Peer(ParamStr(7), StrToInt(ParamStr(5)))
    else Bench.Live(ParamStr(7), ParamStr(8) = '1', ParamStr(9), StrToInt(ParamStr(5)));
    CloseFile(Bench.Csv);
    Bench.TellServers;
    Bench.Timer.Enabled := False;
    Bench.Stall.Terminate;
    {$IFNDEF CONTROL}
    with Bench.Broker.Stats do WriteLn(Format('graph started=%d longest_tick_ms=%.3f busiest_tick_ms=%.3f stored_peak=%d decoders=%d',
      [Started, LongestTickUs / 1000, BusiestTick / PerMs, StoredPeak, TGraphBroker.Decoders]));
    // The bench waits longer than the product. An answer that came after the product's
    // limit would be a timeout there, so each is counted.
    WriteLn(Format('graph late=%d of %d limit_ms=%d', [Bench.Late, Bench.Finished, Bench.Default_.RequestMs]));
    with Bench.Session(Bench.MainFile).Load do WriteLn(Format('load inbox_peak=%d inbox_most=%d frame_peak=%d out_peak=%d side_out_peak=%d waits=%d skipped=%d',
      [InboxPeak, InboxMost, FramePeak, OutPeak, SideOutPeak, Waits, Skipped]));
    Bench.Broker.Free;
    {$ENDIF}
    WritePeaks;
    WriteLn('rows ', Bench.RowCount);
    if Bench.Failures = 0 then WriteLn('DONE');
    for I := 0 to MainForm.EditorPageControlLeft.PageCount - 1 do
      TEditor(MainForm.EditorPageControlLeft.Pages[I]).Text.Modified := False;
    // The peer ends with this process; nothing here needs a clean exit.
    Flush(Output);
    T := GetTickCount64 + 100;
    while GetTickCount64 < T do Spin;
    ClientWorkFlush; WireFlush; TerminateProcess(GetCurrentProcess, Ord(Bench.Failures > 0));
  except
    on E: Exception do begin
      WriteLn(E.Message);
      DumpExceptionBackTrace(Output);
      Flush(Output);
      ClientWorkFlush; WireFlush; TerminateProcess(GetCurrentProcess, 1);
    end;
  end;
end.
