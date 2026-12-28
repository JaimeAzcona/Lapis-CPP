// SPDX-License-Identifier: GPL-2.0-or-later
// What all transport tests share: checks, exact accounting of callbacks,
// processes, threads, handles and heap, and sessions against TransportPeer.
unit TransportKit;

{$mode delphi}{$H+}{$modeswitch nestedprocvars}

interface

uses Windows, SysUtils, Classes, SyncObjs, Generics.Collections, Forms, fpjson, jsonparser, FpcJsonAccess,
  LspFrames, LspClient, LspSession, LspManager, SpiderBroker, TransportTestBroker, TransportPeer;

type
  TCondition = function: Boolean is nested;

var
  // Must: required by an open finding, so it fails on the base commit 9dd8b2f.
  // Keep: holds there already and must not be lost by a fix.
  MustPassed, MustFailed, KeepPassed, KeepFailed: Integer;
  Files: String; // folder of this test, with a trailing backslash

function Must(Ok: Boolean; const What: String): Boolean;
function Keep(Ok: Boolean; const What: String): Boolean;
// Records what happens where nobody has decided what should. Never a failure.
procedure Observe(Ok: Boolean; const What: String);
procedure Skip(const Why: String);
procedure Say(const S: String);

procedure Pump(Ms: Integer = 1);
procedure PumpFor(Ms: Integer);
function Await(Condition: TCondition; Ms: Integer): Boolean;

function Handles: Integer;
function Threads: Integer;
// Processes started by this one that still run.
function Children: Integer;
function ProcessRuns(Pid: DWORD): Boolean;
function PrivateBytes: Int64;

// From the first call on, counts the FPC heap of all threads.
procedure CountHeap;
function HeapUsed: Int64;
function HeapPeak: Int64; // since ResetPeak
procedure ResetPeak;

function Obj(const S: String): TJSONObject;

type
  // One request of the editor, and everything that happened to it.
  TCall = class
    Id, Seen, Freed: Integer;
    Error, Text: String;
    OnDone: procedure(Call: TCall) of object;
    procedure Done(Value: TJSONValue; const Failure: String);
    // Exactly one callback, and its receiver released once.
    function Once: Boolean;
    function Failed: Boolean;
    function Answered(const Want: String): Boolean;
  end;

  // Counts what becomes of each graph request.
  TPlainLane = class(TInterfacedObject, ILspSideLane)
  private
    FLock: TCriticalSection;
  public
    Refuse: Boolean;
    Expected, Taken, Received, DroppedCount, Withdrawn, Downs: Integer;
    Bytes: Int64; // of all texts received
    constructor Create;
    destructor Destroy; override;
    function Accept(Id, Size: Integer): Boolean;
    function Wanted(Id: Integer): Boolean;
    procedure Receive(Id: Integer; const Text: ILspText);
    procedure Dropped(Id: Integer);
    procedure Expect(Id: Integer);
    procedure Unsent(Id: Integer);
    function Preempt: TArray<Integer>;
    procedure Down;
  end;

  TWire = class
    Client: TLspClient;
    Exits, Notes: Integer;
    Reason, LastNote: String;
    Calls: TObjectList<TCall>;
    OnNote: procedure(const Method: String) of object;
    constructor Create;
    destructor Destroy; override;
    procedure Start;
    procedure Gone(Sender: TObject);
    procedure Note(const Method: String; Params: TJSONValue);
    function Ask(const Method: String; const Params: String = ''): TCall;
    procedure Tell(const Method: String; const Params: String = '');
    // The server writes this text exactly.
    procedure Write(const Text: String);
    // A new request is answered.
    function Works(Ms: Integer = 10000): Boolean;
  end;

  // A real session of the product whose server is the peer.
  TPeerSession = class(TLspSession)
  protected
    function FindServer: String; override;
    function Arguments: String; override;
    function RecoveryClock: QWord; override;
  public
    class function LanguageId(const FileName: String): String; override;
    class function ServerName: String; override;
    function Pid: DWORD;
    // The text the server has for this document now.
    function Text(const Name: String): String;
    procedure Tell(const Method: String; const Params: String = '');
  end;

  TClockBroker = class(TSyntheticTransportBroker)
    Skew: QWord;
    function Clock: QWord; override;
  end;

  // One manager, one broker and the buffers.
  THost = class
    Manager: TLspManager;
    Broker: TClockBroker;
    Texts: TDictionary<String, String>;
    Unreadable: String;
    Changes: Integer; // OnChange events
    Reads: Integer; // buffers handed out
    Order: TStringList; // their names, if assigned
    // Editor requests: outcome per ID, and how often one ended twice.
    Ended: TDictionary<Integer, TLspOutcome>;
    Twice, Answers: Integer;
    // Tickets: how often each was reported.
    Tickets: TDictionary<Int64, Integer>;
    Last: TGraphOutcome;
    Reports, Raises: Integer; // Raises: receivers still to raise
    constructor Create;
    destructor Destroy; override;
    procedure Setup(S: TLspSession);
    procedure Changed(Sender: TObject);
    function Read(const FileName: String; out Text: String): Boolean;
    procedure Finished(Sender: TObject; Id: Integer; Outcome: TLspOutcome);
    procedure Graph(Ticket: Int64; Outcome: TGraphOutcome; Reply: TGraphReply);
    procedure Located(const FileName: String; Line, Char: Integer);
    procedure Renamed(const Edits: TLspWorkspaceEdit; const Error: String);
    procedure Symbols(const List: TLspSymbols; const Error: String);
    procedure Actions(const List: TLspCodeActions; Refused: Integer; const Error: String);
    function Open(const Name: String; Text: String = 'int a;'; Kind: TLspSessionClass = nil): TPeerSession;
    procedure Edit(const Name, Text: String);
    function Submit(const Pressure: String; const Name: String = 'a.cpp'; const Method: String = 'callHierarchy/outgoingCalls'): Int64;
    procedure Tick;
    // Waits until all is quiet, and lets the broker's rests pass.
    function Settle(Ms: Integer = 15000): Boolean;
    // One graph request from start to end. False if it never ended.
    function Run(const Pressure: String; Ms: Integer = 5000): Boolean;
    function EveryTicketOnce(Count: Integer): Boolean;
  end;

var
  // Multiplies the time the sessions use for their restart budget.
  RecoverySpeed: Integer = 1;

const
  OutcomeName: array[TGraphOutcome] of String = ('answered', 'empty', 'capped', 'error', 'invalid', 'oversized', 'overloaded',
    'cancelled', 'preempted', 'stale', 'timed out', 'unsupported', 'unavailable', 'disconnected', 'deferred');

// Allows the broker everything.
function Permit(Session: TLspSession; const Method: String): Boolean;

// What the servers received since ClearLogs, one entry for each process.
procedure KeepLogs;
procedure ClearLogs;
function ServerLogs: TArray<String>;
function ServerLog(Pid: DWORD): String;
function CountIn(const Part, Text: String): Integer;

implementation

uses JwaTlHelp32;

procedure Say(const S: String);
begin
  WriteLn('         ', S);
  Flush(Output);
end;

procedure Print(Ok: Boolean; const Kind, What: String);
begin
  if Ok then Write('  pass ') else Write('  FAIL ');
  WriteLn(Kind, ' ', What);
  Flush(Output);
end;

function Must(Ok: Boolean; const What: String): Boolean;
begin
  if Ok then Inc(MustPassed) else Inc(MustFailed);
  Print(Ok, 'must', What);
  Result := Ok;
end;

function Keep(Ok: Boolean; const What: String): Boolean;
begin
  if Ok then Inc(KeepPassed) else Inc(KeepFailed);
  Print(Ok, 'keep', What);
  Result := Ok;
end;

procedure Observe(Ok: Boolean; const What: String);
begin
  if Ok then WriteLn('  yes  note ', What) else WriteLn('  no   note ', What);
  Flush(Output);
end;

procedure Skip(const Why: String);
begin
  WriteLn('  SKIP ', Why);
  Flush(Output);
end;

procedure Pump(Ms: Integer);
begin
  Application.ProcessMessages;
  CheckSynchronize(Ms);
end;

procedure PumpFor(Ms: Integer);
var T: QWord;
begin
  T := GetTickCount64 + QWord(Ms);
  repeat Pump until GetTickCount64 >= T;
end;

function Await(Condition: TCondition; Ms: Integer): Boolean;
var T: QWord;
begin
  T := GetTickCount64 + QWord(Ms);
  repeat
    if Condition() then Exit(True);
    Pump;
  until GetTickCount64 >= T;
  Result := Condition();
end;

function Handles: Integer;
var F: function(P: THandle; out N: DWORD): BOOL; stdcall; N: DWORD;
begin
  Pointer(@F) := GetProcAddress(GetModuleHandle('kernel32.dll'), 'GetProcessHandleCount');
  F(GetCurrentProcess, N);
  Result := N;
end;

function Threads: Integer;
var Snap: THandle; E: TThreadEntry32;
begin
  Result := 0;
  Snap := CreateToolhelp32Snapshot(TH32CS_SNAPTHREAD, 0);
  E := Default(TThreadEntry32);
  E.dwSize := SizeOf(E);
  if Thread32First(Snap, E) then
    repeat if E.th32OwnerProcessID = GetCurrentProcessId then Inc(Result) until not Thread32Next(Snap, E);
  CloseHandle(Snap);
end;

function Children: Integer;
var Snap: THandle; E: TProcessEntry32;
begin
  Result := 0;
  Snap := CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
  E := Default(TProcessEntry32);
  E.dwSize := SizeOf(E);
  if Process32First(Snap, E) then
    repeat
      if (E.th32ParentProcessID = GetCurrentProcessId) and SameText(ExtractFileName(E.szExeFile), ExtractFileName(ParamStr(0))) then Inc(Result);
    until not Process32Next(Snap, E);
  CloseHandle(Snap);
end;

function ProcessRuns(Pid: DWORD): Boolean;
var H: THandle;
begin
  if Pid = 0 then Exit(False);
  H := OpenProcess(SYNCHRONIZE, False, Pid);
  Result := (H <> 0) and (WaitForSingleObject(H, 0) = WAIT_TIMEOUT);
  if H <> 0 then CloseHandle(H);
end;

function PrivateBytes: Int64;
type TCounters = record cb, Faults: DWORD; A: array[0..7] of PtrUInt; PrivateUse: PtrUInt end;
var C: TCounters; Get: function(P: THandle; out C: TCounters; cb: DWORD): BOOL; stdcall;
begin
  Pointer(@Get) := GetProcAddress(GetModuleHandle('kernel32.dll'), 'K32GetProcessMemoryInfo');
  C := Default(TCounters);
  C.cb := SizeOf(C);
  Get(GetCurrentProcess, C, SizeOf(C));
  Result := C.PrivateUse;
end;

{ The heap manager's own numbers are kept for each thread, so they are counted here. }

var
  Real: TMemoryManager;
  Counting: Boolean;
  Used, Peak: Int64;

procedure Account(Change: Int64);
var Now: Int64;
begin
  Now := InterlockedExchangeAdd64(Used, Change) + Change;
  if Now > Peak then Peak := Now;
end;

function CountGet(Size: PtrUInt): Pointer;
begin
  Result := Real.GetMem(Size);
  if Result <> nil then Account(Real.MemSize(Result));
end;

function CountFree(P: Pointer): PtrUInt;
begin
  if P <> nil then Account(-Int64(Real.MemSize(P)));
  Result := Real.FreeMem(P);
end;

function CountFreeSize(P: Pointer; Size: PtrUInt): PtrUInt;
begin
  if P <> nil then Account(-Int64(Real.MemSize(P)));
  Result := Real.FreeMemSize(P, Size);
end;

function CountAlloc(Size: PtrUInt): Pointer;
begin
  Result := Real.AllocMem(Size);
  if Result <> nil then Account(Real.MemSize(Result));
end;

function CountReAlloc(var P: Pointer; Size: PtrUInt): Pointer;
var Before: Int64;
begin
  Before := 0;
  if P <> nil then Before := Real.MemSize(P);
  Result := Real.ReAllocMem(P, Size);
  if P <> nil then Account(Int64(Real.MemSize(P)) - Before) else Account(-Before);
end;

procedure CountHeap;
var M: TMemoryManager;
begin
  if Counting then Exit;
  Counting := True;
  GetMemoryManager(Real);
  M := Real;
  M.GetMem := CountGet;
  M.FreeMem := CountFree;
  M.FreeMemSize := CountFreeSize;
  M.AllocMem := CountAlloc;
  M.ReAllocMem := CountReAlloc;
  SetMemoryManager(M);
end;

function HeapUsed: Int64;
begin
  Result := InterlockedExchangeAdd64(Used, 0);
end;

function HeapPeak: Int64;
begin
  Result := Peak;
end;

procedure ResetPeak;
begin
  Peak := HeapUsed;
end;

function Obj(const S: String): TJSONObject;
begin
  if S = '' then Exit(nil);
  Result := GetJSON(S, True) as TJSONObject;
end;

{ TCall }

type
  TReceiver = class
    Call: TCall;
    destructor Destroy; override;
  end;

destructor TReceiver.Destroy;
begin
  Inc(Call.Freed);
  inherited;
end;

procedure TCall.Done(Value: TJSONValue; const Failure: String);
begin
  Inc(Seen);
  Error := Failure;
  if Value is TJSONString then Text := Value.AsString
  else if Value is TJSONObject then begin
    // t/items: the server's count against what arrived.
    if Value.FindPath('items') is TJSONArray then
      Text := Format('%d of %d', [Value.FindPath('items').Count, Value.GetValue<Integer>('count', -1)]);
  end else if (Value is TJSONArray) and (Value.Count > 0) then Text := IntToStr(Length(Value.Items[0].AsJSON))
  else if Value <> nil then Text := Value.AsJSON;
  if Assigned(OnDone) then OnDone(Self);
end;

function TCall.Once: Boolean;
begin
  Result := (Seen = 1) and (Freed = 1);
end;

function TCall.Failed: Boolean;
begin
  Result := Once and (Error <> '');
end;

function TCall.Answered(const Want: String): Boolean;
begin
  Result := Once and (Error = '') and (Text = Want);
end;

{ TPlainLane }

constructor TPlainLane.Create;
begin
  inherited;
  FLock := TCriticalSection.Create;
end;

destructor TPlainLane.Destroy;
begin
  FLock.Free;
  inherited;
end;

function TPlainLane.Accept(Id, Size: Integer): Boolean;
begin
  InterlockedIncrement(Taken);
  Result := not Refuse and (Downs = 0);
end;

function TPlainLane.Wanted(Id: Integer): Boolean;
begin
  Result := not Refuse and (Downs = 0);
end;


procedure TPlainLane.Receive(Id: Integer; const Text: ILspText);
begin
  InterlockedExchangeAdd64(Bytes, Text.Size);
  InterlockedIncrement(Received);
end;

procedure TPlainLane.Dropped(Id: Integer); begin InterlockedIncrement(DroppedCount) end;
procedure TPlainLane.Expect(Id: Integer); begin InterlockedIncrement(Expected) end;
procedure TPlainLane.Unsent(Id: Integer); begin InterlockedIncrement(Withdrawn) end;
function TPlainLane.Preempt: TArray<Integer>; begin Result := nil end;
procedure TPlainLane.Down; begin InterlockedIncrement(Downs) end;

{ TWire }

constructor TWire.Create;
begin
  Calls := TObjectList<TCall>.Create(True);
  Client := TLspClient.Create;
  Client.OnExit := Gone;
  Client.OnNotification := Note;
  Start;
end;

destructor TWire.Destroy;
begin
  Client.Free;
  Calls.Free;
  inherited;
end;

procedure TWire.Start;
var Error: String;
begin
  if not Client.Start(ParamStr(0), '--transport-peer', ExtractFilePath(ParamStr(0)), Error) then
    raise Exception.Create('cannot start the peer: ' + Error);
end;

procedure TWire.Gone(Sender: TObject);
begin
  Inc(Exits);
  Reason := Client.ExitReason;
end;

procedure TWire.Note(const Method: String; Params: TJSONValue);
begin
  Inc(Notes);
  LastNote := Method;
  if Assigned(OnNote) then OnNote(Method);
end;

function TWire.Ask(const Method, Params: String): TCall;
var R: TReceiver;
begin
  Result := TCall.Create;
  Calls.Add(Result);
  R := TReceiver.Create;
  R.Call := Result;
  Result.Id := Client.Request(Method, Obj(Params), Result.Done, R);
end;

procedure TWire.Tell(const Method, Params: String);
begin
  Client.Notify(Method, Obj(Params));
end;

procedure TWire.Write(const Text: String);
begin
  Client.Notify('t/raw', TJSONObject.Create(['text', Text]));
end;

function TWire.Works(Ms: Integer): Boolean;
var Call: TCall;
  function Ended: Boolean; begin Result := Call.Freed > 0 end;
begin
  Call := Ask('t/sync');
  Await(Ended, Ms);
  Result := Call.Answered('synced');
end;

{ Sessions }

function TPeerSession.FindServer: String; begin Result := ParamStr(0) end;
function TPeerSession.Arguments: String; begin Result := '--transport-peer' end;
class function TPeerSession.ServerName: String; begin Result := 'Peer' end;

class function TPeerSession.LanguageId(const FileName: String): String;
begin
  if (ExtractFileExt(FileName) = '.cpp') or (ExtractFileExt(FileName) = '.h') then Result := 'cpp' else Result := '';
end;

function TPeerSession.RecoveryClock: QWord;
begin
  Result := inherited RecoveryClock * QWord(RecoverySpeed);
end;

function TPeerSession.Pid: DWORD;
begin
  if Client = nil then Result := 0 else Result := Client.ProcessId;
end;

function TPeerSession.Text(const Name: String): String;
var Call: TCall; R: TReceiver;
  function Ended: Boolean; begin Result := Call.Freed > 0 end;
begin
  Call := TCall.Create;
  try
    R := TReceiver.Create;
    R.Call := Call;
    Client.Request('t/text', TJSONObject.Create(['name', Name]), Call.Done, R);
    if Await(Ended, 10000) and Call.Once then Result := Call.Text else Result := 'no answer: ' + Call.Error;
  finally
    if Call.Freed > 0 then Call.Free;
  end;
end;

procedure TPeerSession.Tell(const Method, Params: String);
begin
  Client.Notify(Method, Obj(Params));
end;

function TClockBroker.Clock: QWord;
begin
  Result := inherited Clock + Skew;
end;

function Permit(Session: TLspSession; const Method: String): Boolean;
begin
  Result := True;
end;

constructor THost.Create;
begin
  Texts := TDictionary<String, String>.Create;
  Ended := TDictionary<Integer, TLspOutcome>.Create;
  Tickets := TDictionary<Int64, Integer>.Create;
  Manager := TLspManager.Create(Setup);
  Broker := TClockBroker.Create(Manager, Permit, False);
end;

destructor THost.Destroy;
begin
  Broker.Free;
  Manager.Free;
  Tickets.Free;
  Ended.Free;
  Texts.Free;
  inherited;
end;

procedure THost.Setup(S: TLspSession);
begin
  S.ReadBuffer := Read;
  S.OnFinished := Finished;
  S.OnChange := Changed;
end;

procedure THost.Changed(Sender: TObject);
begin
  Inc(Changes);
end;

function THost.Read(const FileName: String; out Text: String): Boolean;
begin
  Inc(Reads);
  if Order <> nil then Order.Add(ExtractFileName(FileName));
  Result := not SameText(ExtractFileName(FileName), Unreadable) and Texts.TryGetValue(LowerCase(ExtractFileName(FileName)), Text);
end;

procedure THost.Finished(Sender: TObject; Id: Integer; Outcome: TLspOutcome);
begin
  if Ended.ContainsKey(Id) then Inc(Twice);
  Ended.AddOrSetValue(Id, Outcome);
end;

procedure THost.Graph(Ticket: Int64; Outcome: TGraphOutcome; Reply: TGraphReply);
var N: Integer;
begin
  if not Tickets.TryGetValue(Ticket, N) then N := 0;
  Tickets.AddOrSetValue(Ticket, N + 1);
  Inc(Reports);
  Last := Outcome;
  if Raises > 0 then begin
    Dec(Raises);
    raise Exception.Create('a receiver raised');
  end;
end;

procedure THost.Located(const FileName: String; Line, Char: Integer); begin Inc(Answers) end;
procedure THost.Renamed(const Edits: TLspWorkspaceEdit; const Error: String); begin if Error = '' then Inc(Answers) end;
procedure THost.Symbols(const List: TLspSymbols; const Error: String); begin Inc(Answers) end;
procedure THost.Actions(const List: TLspCodeActions; Refused: Integer; const Error: String); begin Inc(Answers) end;

function THost.Open(const Name: String; Text: String; Kind: TLspSessionClass): TPeerSession;
var S: TPeerSession;
  function Ready: Boolean; begin Result := S.State = csReady end;
begin
  Texts.AddOrSetValue(LowerCase(Name), Text);
  if Kind = nil then Kind := TPeerSession;
  S := Manager.Bind(Files + Name, ExcludeTrailingPathDelimiter(Files), Kind) as TPeerSession;
  if not Await(Ready, 10000) then raise Exception.Create('the peer session does not become ready');
  Result := S;
end;

procedure THost.Edit(const Name, Text: String);
begin
  Texts.AddOrSetValue(LowerCase(Name), Text);
  Manager.Find(Files + Name).DocumentChanged(Files + Name);
end;

function THost.Submit(const Pressure, Name, Method: String): Int64;
var I: TGraphIntent;
begin
  I := Default(TGraphIntent);
  I.Method := Method;
  I.Path := Files + Name;
  I.Params := '{"pressure":' + Pressure + '}';
  I.Receiver := Graph;
  Result := Broker.Submit(I);
  if Result <> 0 then Tickets.Add(Result, 0);
end;

procedure THost.Tick;
begin
  Pump;
  Broker.Tick;
end;

function THost.Settle(Ms: Integer): Boolean;
  function Quiet: Boolean;
  var S: TLspSession;
  begin
    Result := True;
    for S in Manager.All do Result := Result and (S.State = csReady) and S.Quiet and S.Synchronized;
  end;
begin
  Result := Await(Quiet, Ms);
  Inc(Broker.Skew, 2000);
end;

function THost.Run(const Pressure: String; Ms: Integer): Boolean;
var Ticket: Int64; T: QWord;
begin
  Settle(3000);
  Broker.BeginBatch(1);
  Ticket := Submit(Pressure);
  if Ticket = 0 then Exit(False);
  T := GetTickCount64 + QWord(Ms);
  while (Tickets[Ticket] = 0) and (GetTickCount64 < T) do Tick;
  Result := Tickets[Ticket] = 1;
end;

function THost.EveryTicketOnce(Count: Integer): Boolean;
var N: Integer;
begin
  Result := Tickets.Count = Count;
  for N in Tickets.Values do Result := Result and (N = 1);
end;

{ Logs }

var LogDir: String;

procedure KeepLogs;
begin
  LogDir := Files + 'log\';
  ForceDirectories(LogDir);
  ClearLogs;
  Windows.SetEnvironmentVariable('TRANSPORT_LOG', PChar(LogDir));
end;

procedure ClearLogs;
var F: TSearchRec; S: TFileStream;
begin
  if FindFirst(LogDir + '*.log', faAnyFile, F) = 0 then
    repeat
      // A running server keeps its file and goes on writing at its own place.
      if not SysUtils.DeleteFile(LogDir + F.Name) then begin
        S := TFileStream.Create(LogDir + F.Name, fmOpenWrite or fmShareDenyNone);
        S.Size := 0;
        S.Free;
      end;
    until FindNext(F) <> 0;
  SysUtils.FindClose(F);
end;

function ServerLogs: TArray<String>;
var F: TSearchRec; S: TFileStream; Names: TStringList; I: Integer; Text: String;
begin
  Result := nil;
  Names := TStringList.Create;
  try
    if FindFirst(LogDir + '*.log', faAnyFile, F) = 0 then
      repeat Names.Add(F.Name) until FindNext(F) <> 0;
    SysUtils.FindClose(F);
    Names.Sort;
    for I := 0 to Names.Count - 1 do begin
      S := TFileStream.Create(LogDir + Names[I], fmOpenRead or fmShareDenyNone);
      try
        SetLength(Text, S.Size);
        if Text <> '' then S.ReadBuffer(Text[1], Length(Text));
      finally S.Free end;
      // A log emptied while its server runs starts with zeros.
      Result := Result + [StringReplace(Text, #0, '', [rfReplaceAll])];
    end;
  finally Names.Free end;
end;

function ServerLog(Pid: DWORD): String;
var F: TSearchRec; S: TFileStream; Name: String;
begin
  Result := '';
  Name := '';
  if FindFirst(LogDir + '*-' + IntToStr(Pid) + '.log', faAnyFile, F) = 0 then
    repeat if F.Name > Name then Name := F.Name until FindNext(F) <> 0; // an ID can come back
  SysUtils.FindClose(F);
  if Name = '' then Exit;
  S := TFileStream.Create(LogDir + Name, fmOpenRead or fmShareDenyNone);
  try
    SetLength(Result, S.Size);
    if Result <> '' then S.ReadBuffer(Result[1], Length(Result));
  finally S.Free end;
end;

function CountIn(const Part, Text: String): Integer;
var At: Integer;
begin
  Result := 0;
  At := Pos(Part, Text);
  while At > 0 do begin
    Inc(Result);
    At := Pos(Part, Text, At + Length(Part));
  end;
end;

end.
