// SPDX-License-Identifier: GPL-2.0-or-later
// M8.3a review, findings on graph requests and on documents: the graph side of
// I1, then I9, I11 to I15, I19 and I20. The product creates no broker.
unit TransportBroker;

{$mode delphi}{$H+}{$modeswitch nestedprocvars}

interface

procedure TestI1Graph;
procedure TestI9;
procedure TestI11;
procedure TestI12;
procedure TestI13;
procedure TestI14;
procedure TestI15;
procedure TestI19;
procedure TestI20;
procedure TestGraphAdmission;

implementation

uses Windows, SysUtils, StrUtils, Classes, Generics.Collections, fpjson, LspFrames, LspOutbox, LspClient, LspDocuments, LspSession, LspManager,
  SpiderBroker, TransportPeer, TransportKit;

function InLogs(const Part: String): Integer;
var S: String;
begin
  Result := 0;
  for S in ServerLogs do Inc(Result, CountIn(Part, S));
end;

// The IDs of the graph requests that reached a server, in order.
function GraphIds: TArray<Integer>;
var S, Line: String;
begin
  Result := nil;
  for S in ServerLogs do
    for Line in S.Split([#10]) do
      if Copy(Line, 1, 2) = 'G ' then Result := Result + [StrToInt(Copy(Line, Pos('#', Line) + 1, MaxInt))];
end;

{ I1: a method that a session does not allow }

type
  TNoReferences = class(TPeerSession)
    function SideAllowed(const Method: String): Boolean; override;
  end;

function TNoReferences.SideAllowed(const Method: String): Boolean;
begin
  Result := Method <> 'textDocument/references';
end;

procedure TestI1Graph;
var H: THost; S: TPeerSession; Ticket: Int64; T: QWord; Id: Integer;
  function Answered: Boolean; begin Result := H.Ended.ContainsKey(Id) end;
begin
  KeepLogs;
  H := THost.Create;
  try
    S := H.Open('a.cpp', 'int a;', TNoReferences);
    H.Settle;
    H.Broker.BeginBatch(1);
    Ticket := H.Submit('{"total":300}', 'a.cpp', 'textDocument/references');
    T := GetTickCount64 + 5000;
    while (Ticket <> 0) and (H.Reports = 0) and (GetTickCount64 < T) do H.Tick;
    H.Settle;
    PumpFor(200);
    Must((Ticket = 0) or (H.EveryTicketOnce(1) and (H.Last = goUnsupported)), 'a method that the session does not allow ends as unsupported');
    Must(InLogs('G textDocument/references') = 0, 'and never reaches the server');
    Keep(H.Run('{"total":300}') and (H.Last = goAnswered), 'an allowed method is answered');
    Keep(H.EveryTicketOnce(Ord(Ticket <> 0) + 1), 'each ticket ends once');
    // The editor is not concerned.
    Keep(S.FindDefinition(Files + 'a.cpp', 1, 1, False, H.Located, @Id) and Await(Answered, 5000) and (H.Answers = 1), 'the editor''s requests work');
  finally H.Free end;
end;

{ I9: text that nobody wants }

procedure TestI9;
var W: TWire; Lane: TPlainLane; Hold: ILspSideLane; Size, I: Integer; T, Took, Bound: QWord; H: THost; S: TPeerSession;
    Before: TLspLoad; List: TLspDiagnostics;
  function Noted: Boolean; begin Result := W.LastNote = 'after' end;
  function Free: Boolean; begin Result := S.SideOwed = 0 end;
  function Shown: Boolean;
  begin
    List := S.Diagnostics(Files + 'a.cpp');
    Result := (Length(List) = 1) and (Pos('len=9', List[0].Message) > 0);
  end;
const Sizes: array[0..2] of Integer = (8, 32, 64);
begin
  for I := 0 to High(Sizes) do begin
    Size := Sizes[I];
    W := TWire.Create;
    Lane := TPlainLane.Create;
    Hold := Lane;
    try
      Lane.Refuse := True;
      W.Client.SideLane := Hold;
      W.Works;
      W.Client.SideRequest('g', '{"pressure":{"total":' + IntToStr(Size * MiB) + '}}');
      // A graph request lets everything of the editor go first.
      T := GetTickCount64 + 5000;
      while (Lane.Taken = 0) and (GetTickCount64 < T) do Sleep(1);
      T := GetTickCount64;
      W.Client.Notify('t/raw', TJSONObject.Create(['text', Framed('{"jsonrpc":"2.0","method":"after"}')]));
      Await(Noted, 30000);
      Took := GetTickCount64 - T;
      // The base needs 1 s for each 8 MiB, and well below 0.1 s without pauses.
      if Size = 8 then Bound := 600 else Bound := 1200;
      Say(Format('a notification behind %d MiB of refused graph text took %d ms', [Size, Took]));
      Must(Noted and (Took <= Bound), Format('it arrives within %d ms', [Bound]));
      Keep((Lane.Received = 0) and (W.Client.Load.Skipped >= Size * MiB - 1000), 'the graph text was dropped');
    finally
      W.Free;
      Hold := nil;
    end;
  end;

  H := THost.Create;
  try
    S := H.Open('a.cpp', 'int a;');
    // Without an edit the reply is still delivered.
    Keep(H.Run('{"total":' + IntToStr(8 * MiB - 1000) + '}', 15000) and (H.Last in [goAnswered, goCapped]), 'a wanted reply of 8 MiB is delivered, ' + OutcomeName[H.Last]);
    H.Settle;
    H.Broker.BeginBatch(1);
    H.Submit('{"total":' + IntToStr(8 * MiB - 1000) + '}');
    T := GetTickCount64;
    while (H.Broker.Stored.Stored = 0) and (GetTickCount64 - T < 5000) do H.Tick;
    Keep(H.Broker.Stored.Stored > 0, 'a wanted reply of 8 MiB is arriving');
    T := GetTickCount64;
    H.Edit('a.cpp', 'int a = 1;');
    Await(Free, 10000);
    Took := GetTickCount64 - T;
    Say(Format('the rest of it was read %d ms after an edit', [Took]));
    Must(Free and (Took <= 400), 'an edit ends the pauses of a reply that arrives');
    H.Settle;

    // Above the size limit of the graph, so refused.
    Before := S.Load;
    H.Broker.BeginBatch(1);
    H.Submit('{"total":' + IntToStr(32 * MiB) + '}');
    T := GetTickCount64;
    while (H.Broker.Stats.Outcomes[goOversized] = 0) and (GetTickCount64 - T < 5000) do H.Tick;
    Keep(H.Last = goOversized, 'a reply of 32 MiB is refused');
    T := GetTickCount64;
    H.Edit('a.cpp', 'int a =2;');
    Await(Shown, 15000);
    Took := GetTickCount64 - T;
    Say(Format('the diagnostics for an edit behind it appeared after %d ms, %.1f MiB dropped', [Took, (S.Load.Skipped - Before.Skipped) / MiB]));
    // 400 ms of them are the usual wait for the end of typing.
    Must(Shown and (Took <= 1500), 'diagnostics are not held up by it');
  finally H.Free end;
end;

{ I11: lost replies }

procedure TestI11;
const Kinds: array[0..2] of String = ('malformed', 'deep', 'truncated');
var H: THost; S: TPeerSession; I, Prompt, Before, Id: Integer; Ids: TArray<Integer>;
  function Answered: Boolean; begin Result := H.Ended.ContainsKey(Id) end;
begin
  KeepLogs;
  H := THost.Create;
  try
    S := H.Open('a.cpp', 'int a;');
    Keep(H.Run('{"total":300}') and (H.Last = goAnswered), 'the graph works');
    Prompt := 0;
    for I := 0 to 5 do begin
      Before := H.Reports;
      if H.Run('{"garble":"' + Kinds[I mod 3] + '","n":' + IntToStr(I) + '}', 2500) and
         not (H.Last in [goAnswered, goEmpty, goCapped, goTimedOut]) then Inc(Prompt);
      if H.Reports > Before then Say(Format('unusable graph reply %d, %s: %s, still owed: %d', [I + 1, Kinds[I mod 3], OutcomeName[H.Last], S.SideOwed]))
      else Say(Format('unusable graph reply %d, %s: no outcome in 2.5 s, still owed: %d', [I + 1, Kinds[I mod 3], S.SideOwed]));
    end;
    Must(Prompt = 6, Format('a graph reply that cannot be read ends its ticket within 2.5 s, %d of 6', [Prompt]));
    Must(S.SideOwed = 0, 'and is no longer owed');
    Must(H.Run('{"total":301}') and (H.Last = goAnswered), 'the graph goes on after six of them');

    // Then the real replies after all.
    H.Broker.CancelAll;
    Before := H.Reports;
    Ids := GraphIds;
    for Id in Ids do
      S.Tell('t/raw', Format('{"text":"%s"}', [StringToJSONString(Framed(Format('{"jsonrpc":"2.0","id":%d,"result":["late"]}', [Id])))]));
    H.Settle;
    PumpFor(300);
    H.Broker.Tick;
    Keep((H.Reports = Before) and (S.SideOwed = 0) and (S.State = csReady), 'late replies to all of them change nothing');
    Keep(H.Run('{"total":302}') and (H.Last = goAnswered), 'and the graph works after them');
    Keep(H.EveryTicketOnce(9), 'each ticket ended once');

    // The editor's reply is lost while the graph is idle.
    Id := 0;
    Keep(S.FindDefinition(Files + 'a.cpp', 99, 1, False, H.Located, @Id), 'the editor asks');
    Must(Await(Answered, 2500) and (H.Ended[Id] = loError) and (H.Twice = 0) and (S.Pending = 0), 'a lost editor reply does not stay pending');
    Must(H.Run('{"total":303}') and (H.Last = goAnswered), 'and does not hold the graph');
    if not Answered then S.Cancel(Id);
    H.Broker.CancelAll;
    Keep(H.Run('{"total":304}') and (H.Last = goAnswered), 'at the latest the user''s cancel frees the graph');
    Keep((S.Pending = 0) and (H.Twice = 0) and (S.State = csReady), 'the connection is the same');
  finally H.Free end;
end;

{ I12: receivers that raise }

type TCallKind = (ckBatch, ckCancelAll, ckTick);

procedure Invoke(H: THost; Kind: TCallKind);
// Moves the frames of the broker down, into the middle of the block below.
var Pad: array[0..4095] of Byte;
begin
  Pad[0] := 0;
  case Kind of
    ckBatch: H.Broker.BeginBatch(3 + Pad[0]);
    ckCancelAll: H.Broker.CancelAll;
    ckTick: H.Broker.Tick;
  end;
end;

// Frees the broker and counts the bytes of an unrelated variable that changed.
function FreeUnderBlock(H: THost): Integer;
var Block: array[0..32767] of Byte; I: Integer; B: TClockBroker;
begin
  FillChar(Block, SizeOf(Block), 1);
  B := H.Broker;
  H.Broker := nil;
  B.Free;
  Result := 0;
  for I := 0 to High(Block) do if Block[I] <> 1 then Inc(Result);
end;

procedure TestI12;
const Title: array[TCallKind] of String = ('BeginBatch', 'CancelAll', 'Tick');
var H: THost; Kind: TCallKind; N, I, Calls, Raised, Changed: Integer; Good: Boolean; What: String; Broker: TClockBroker;
begin
  for Kind := Low(Kind) to High(Kind) do
    for N := 1 to 3 do begin
      H := THost.Create;
      try
        H.Open('a.cpp', 'int a;');
        H.Settle;
        H.Broker.BeginBatch(3);
        // Nothing serves x.cpp, so Tick ends these.
        for I := 1 to 3 do if Kind = ckTick then H.Submit(IntToStr(I), 'x.cpp') else H.Submit(IntToStr(I));
        H.Raises := N;
        Calls := 0;
        Raised := 0;
        What := Format('%s with %d of 3 receivers raising', [Title[Kind], N]);
        if Kind = ckTick then begin
          // Whatever is left ends in the next tick.
          repeat
            Inc(Calls);
            try Invoke(H, Kind) except Inc(Raised) end;
          until (H.Reports >= 3) or (Calls = 5);
          Keep(H.EveryTicketOnce(3) and (Raised = N), What + ': every ticket ends once');
        end else begin
          try Invoke(H, Kind) except on E: Exception do if E.Message = 'a receiver raised' then Inc(Raised) end;
          Must(H.EveryTicketOnce(3), What + ': one call ends every ticket once');
          Keep(Raised = 1, What + ': and the caller learns of it');
          // What a client leaves behind must not disturb the checks below.
          while (H.Reports < 3) and (Calls < 5) do begin
            Inc(Calls);
            try Invoke(H, Kind) except end;
          end;
          H.Raises := 0;
        end;
        Good := H.Run('{"total":300}') and (H.Last = goAnswered);
        Keep(Good, What + ': the broker works afterwards');
        // Again, and this time nothing repairs the broker's state before it goes.
        H.Broker.BeginBatch(3);
        if Kind = ckTick then H.Submit('9', 'x.cpp') else H.Submit('9');
        H.Raises := 1;
        try Invoke(H, Kind) except end;
        Changed := FreeUnderBlock(H);
        if Kind = ckBatch then Must(Changed = 0, What + Format(': freeing the broker changes no foreign memory, %d bytes', [Changed]))
        else Keep(Changed = 0, What + Format(': freeing the broker changes no foreign memory, %d bytes', [Changed]));
      finally H.Free end;
    end;

  // The review says nothing about the destructor.
  H := THost.Create;
  try
    H.Open('a.cpp', 'int a;');
    H.Broker.BeginBatch(3);
    for I := 1 to 3 do H.Submit(IntToStr(I));
    H.Raises := 1;
    Broker := H.Broker;
    H.Broker := nil;
    Good := True;
    try Broker.Free except Good := False end;
    Observe(Good and H.EveryTicketOnce(3), Format('freeing the broker while a receiver raises: no exception reaches the caller, tickets ended: %d of 3', [H.Reports]));
  finally H.Free end;
end;

{ I13: saves and files changed on disk }

type TDiskEvent = (deSave, deFiles);

procedure TestI13;
const Title: array[TDiskEvent] of String = ('saving a header', 'files changed on disk');
var H: THost; S: TPeerSession; Event: TDiskEvent; I, Id, Before: Integer; T: QWord; Ok: Boolean; Stale: Boolean;

  procedure Happen;
  begin
    if Event = deSave then S.DocumentSaved(Files + 'b.h') else LspFilesChanged;
  end;

  // Sent and not answered yet.
  procedure Send(const Pressure: String);
  begin
    H.Edit('b.h', 'int b = ' + IntToStr(Random(100000)) + ';');
    H.Settle;
    Before := H.Reports;
    H.Broker.BeginBatch(1);
    H.Submit(Pressure);
    T := GetTickCount64 + 5000;
    while (H.Broker.InFlight = 0) and (GetTickCount64 < T) do H.Tick;
  end;

  procedure Finish;
  begin
    T := GetTickCount64 + 6000;
    while (H.Reports = Before) and (GetTickCount64 < T) do H.Tick;
    Ok := H.Reports = Before + 1;
    Stale := Ok and (H.Last in [goStale, goPreempted]);
  end;

  function Arrived: Boolean; begin Result := S.SideOwed = 0 end;
  function Answered: Boolean; begin Result := H.Ended.ContainsKey(Id) end;

const Commands: array[0..2] of String = ('definition', 'rename', 'code actions');
begin
  KeepLogs;
  H := THost.Create;
  try
    S := H.Open('a.cpp', 'int a;');
    H.Open('b.h', 'int b;');
    for Event := Low(Event) to High(Event) do begin
      Send('{"total":300}');
      Finish;
      Keep(Ok and (H.Last = goAnswered), 'a graph reply is current as long as nothing happens');

      Send('{"total":300,"delay":500}');
      Happen;
      Finish;
      Must(Stale, Title[Event] + ' makes a reply in progress outdated, it was ' + OutcomeName[H.Last]);

      Send('{"total":300}');
      Await(Arrived, 5000);
      PumpFor(150);
      Happen;
      Finish;
      Must(Stale, Title[Event] + ' makes a reply that has arrived outdated, it was ' + OutcomeName[H.Last]);

      // Not sent yet, so its answer may be right.
      H.Settle;
      Before := H.Reports;
      H.Broker.BeginBatch(1);
      H.Submit('{"total":300}');
      Happen;
      Finish;
      Keep(Ok, Title[Event] + ' leaves one outcome for a request that waits, ' + OutcomeName[H.Last]);

      for I := 0 to 2 do begin
        H.Settle;
        H.Answers := 0;
        Id := 0;
        S.Tell('t/deaf', '{"ms":300}');
        case I of
          0: S.FindDefinition(Files + 'a.cpp', 1, 1, False, H.Located, @Id);
          1: S.Rename(Files + 'a.cpp', 1, 1, 'z', H.Renamed, @Id);
          2: S.CodeActions(Files + 'a.cpp', 1, 1, H.Actions, @Id);
        end;
        Happen;
        Keep((Id <> 0) and Await(Answered, 5000) and (H.Ended[Id] = loSuccess) and (H.Answers = 1), Title[Event] + ' does not discard the user''s ' + Commands[I]);
      end;
    end;
    Keep(H.EveryTicketOnce(H.Reports) and (H.Twice = 0), 'everything ended once');
    // The user can go on typing and asking.
    Keep(H.Settle and S.Synchronized, 'the documents are in step');
  finally H.Free end;
end;

{ I14: the backlog drains while the timer hands out the edits }

type
  // Stops the UI thread in the middle of that loop, lets the server read
  // everything, and goes on.
  TStopper = class(TThread)
    Host: THost;
    Session: TPeerSession;
    Main, Gate: THandle;
    Above: Int64;
    Spin, ReadsThen: Integer;
    Caught: Boolean;
    procedure Execute; override;
  end;

procedure TStopper.Execute;
var T: QWord; Start, Now, Rate: Int64;
begin
  T := GetTickCount64 + 4000;
  while (Session.Load.OutBytes <= Above) and (GetTickCount64 < T) do ;
  Caught := GetTickCount64 < T;
  QueryPerformanceFrequency(Rate);
  QueryPerformanceCounter(Start);
  repeat QueryPerformanceCounter(Now) until (Now - Start) * 1000000 div Rate >= Spin;
  SuspendThread(Main);
  ReadsThen := Host.Reads;
  SetEvent(Gate);
  Sleep(300);
  ResumeThread(Main);
end;

function OpenThread(Access: DWORD; Inherit: BOOL; Id: DWORD): THandle; stdcall; external 'kernel32.dll';

procedure TestI14;
const Count = 6000; Tries = 40; Large = LspBacklogSoft + MiB;
var H: THost; S: TPeerSession; I, Try1, Lost, Hits, Reads, Spin, Step: Integer; Stop: TStopper; Name, Text, First, Second: String; Early, WasEarly: Boolean; Above: Int64; Missed: Integer; Round: TStringList;
  function Ready: Boolean; begin Result := S.State = csReady end;
  function Ended: Boolean; begin Result := Stop.Finished end;
  function InStep: Boolean; begin Result := S.Synchronized end;
begin
  Round := nil;
  H := THost.Create;
  try
    for I := 0 to Count - 1 do begin
      Name := Format('d%d.cpp', [I]);
      H.Texts.Add(Name, 'int d;');
      S := H.Manager.Bind(Files + Name, ExcludeTrailingPathDelimiter(Files), TPeerSession) as TPeerSession;
    end;
    Keep(Await(Ready, 10000) and H.Settle(60000), Format('%d documents are open', [Count]));
    // Two large texts at the start of the timer's round make the client hold back
    // the rest. A client that already does so after one never queues the second.
    H.Order := TStringList.Create;
    Round := TStringList.Create;
    for I := 0 to Count - 1 do H.Edit(Format('d%d.cpp', [I]), 'int e;');
    H.Settle(60000);
    First := H.Order[5];
    Second := H.Order[6];
    Round.Assign(H.Order);
    Above := 2 * LspBacklogSoft;
    Lost := 0;
    Hits := 0;
    Spin := 200;
    Step := 400;
    WasEarly := True;
    for Try1 := 1 to Tries do begin
      Stop := TStopper.Create(True);
      try
        Name := Format('Local\transport-gate-%d-%d', [GetCurrentProcessId, Try1]);
        Stop.Gate := CreateEventA(nil, True, False, PChar(Name));
        Stop.Main := OpenThread(THREAD_SUSPEND_RESUME, False, GetCurrentThreadId);
        Stop.Host := H;
        Stop.Session := S;
        Stop.Spin := Spin;
        Stop.Above := Above;
        S.Tell('t/gate', '{"name":"' + StringToJSONString(Name) + '"}');
        Text := 'int d = ' + IntToStr(Try1) + ';';
        for I := 0 to Count - 1 do begin
          Name := Format('d%d.cpp', [I]);
          if (Name = First) or (Name = Second) then H.Edit(Name, StringOfChar(Chr(97 + Try1 mod 26), Large)) else H.Edit(Name, Text);
        end;
        H.Reads := 0;
        H.Order.Clear;
        Stop.Start;
        Await(Ended, 20000);
        PumpFor(30);
        Reads := H.Reads;
        // A document that was held back is missing from its place in the round, while
        // others behind it were sent. Then the backlog has drained inside the round.
        Missed := 0;
        while (Missed < Reads) and (H.Order[Missed] = Round[Missed]) do Inc(Missed);
        // All handed out in order: none was held back yet.
        Early := Reads = Count;
        if Stop.Caught and (Missed < Reads) and (Reads > Stop.ReadsThen) then begin
          Inc(Hits);
          Await(InStep, 4000);
          if not InStep then Inc(Lost);
          Say(Format('try %d, paused %d us after the large text was queued: number %d of the round was held back, %d of %d handed out, later %d, all sent: %s',
            [Try1, Spin, Missed, Reads, Count, H.Reads, BoolToStr(InStep, True)]));
        end else if not Stop.Caught then begin
          Say(Format('try %d, never above %d MiB', [Try1, Above div MiB]));
          Above := LspBacklogSoft;
          Second := '';
          Await(InStep, 4000);
        end else begin
          Await(InStep, 4000);
          if (Early <> WasEarly) and (Step > 20) then Step := Step div 2;
          WasEarly := Early;
          if Early then Inc(Spin, Step) else Dec(Spin, Step);
          if Spin < 0 then Spin := 0;
        end;
        CloseHandle(Stop.Gate);
        CloseHandle(Stop.Main);
      finally Stop.Free end;
      if (Lost > 0) or (Hits = 5) then Break;
    end;
    Must(Lost = 0, 'every edit is sent although the backlog drained while the timer ran');
    Keep(Hits > 0, Format('the test reached the moment it is about, %d times', [Hits]));
    H.Edit(Format('d%d.cpp', [Count - 1]), 'int last;');
    Keep(H.Settle(20000), 'the next edit sends all');
  finally
    Round.Free;
    H.Order.Free;
    H.Free;
  end;
end;

{ I15: a request that needs every buffer }

procedure TestI15;
const Commands: array[0..2] of String = ('rename', 'code actions', 'workspace symbols');
      Small = 60; // so that some come after the large one, whatever their order
      Methods: array[0..2] of String = ('textDocument/rename', 'textDocument/codeAction', 'workspace/symbol');
var H: THost; S: TPeerSession; I, J, Id, Held: Integer; Sent: Boolean; Log, Name: String;

  function Ask: Boolean;
  begin
    Id := 0;
    case I of
      0: Result := S.Rename(Files + 'a.cpp', 1, 1, 'z', H.Renamed, @Id);
      1: Result := S.CodeActions(Files + 'a.cpp', 1, 1, H.Actions, @Id);
    else Result := S.WorkspaceSymbols(Files + 'a.cpp', 'q', H.Symbols, @Id);
    end;
  end;
  function Answered: Boolean; begin Result := H.Ended.ContainsKey(Id) end;

begin
  KeepLogs;
  H := THost.Create;
  try
    S := H.Open('a.cpp', 'int a;');
    H.Open('b.h', 'int b;');
    for J := 0 to Small - 1 do H.Open(Format('c%d.h', [J]), 'int c;');
    for I := 0 to 2 do begin
      H.Settle;
      ClearLogs;
      H.Edit('b.h', Format('int b%d;', [I]));
      H.Unreadable := 'b.h';
      Sent := Ask;
      PumpFor(200);
      Must(not Sent and (InLogs(Methods[I]) = 0), Commands[I] + ' is refused when a changed buffer cannot be read');
      H.Unreadable := '';
      H.Answers := 0;
      H.Edit('b.h', Format('int b%d', [I + 5]));
      Sent := Ask;
      Keep(Sent and Await(Answered, 5000) and (H.Answers = 1), Commands[I] + ' works when it can');
      PumpFor(100);
      Log := String.Join('', ServerLogs);
      Keep((Pos('didChange b.h', Log) > 0) and (Log.LastIndexOf('didChange b.h') < Log.LastIndexOf(Methods[I])), 'and the buffer was sent first');

      // One large buffer makes the client hold back the others.
      H.Settle;
      ClearLogs;
      S.Tell('t/deaf', '{"ms":700}');
      H.Edit('b.h', StringOfChar(Chr(98 + I), LspBacklogSoft + MiB));
      for J := 0 to Small - 1 do H.Edit(Format('c%d.h', [J]), Format('int c%d;', [I]));
      Sent := Ask;
      H.Settle;
      PumpFor(100);
      Log := String.Join('', ServerLogs);
      Held := 0;
      for J := 0 to Small - 1 do begin
        Name := Format('didChange c%d.h', [J]);
        if Pos(Name, Log) > Pos(Methods[I], Log) then Inc(Held);
      end;
      if not Sent then Held := 0;
      Name := Format('%s is not sent before buffers that are held back, %d of %d were', [Commands[I], Held, Small]);
      // The first two look at the backlog after handing out the buffers.
      if I = 2 then Must(Held = 0, Name) else Keep(Held = 0, Name);
      Keep(S.Synchronized, 'all of them are sent in the end');
    end;
  finally H.Free end;
end;

{ I19: one cancel for each request }

procedure TestI19;
type TWay = (wyRequest, wyEdit, wyUser, wyAll, wyTimeout);
const Title: array[TWay] of String = ('preempted by an editor request', 'preempted by an edit', 'cancelled by the user', 'cancelled with all others', 'timed out');
var H: THost; S: TPeerSession; Way: TWay; Id, N: Integer; Ids: TArray<Integer>; Ticket: Int64; T: QWord; Text: String;
  function OnWire: Boolean; begin Ids := GraphIds; Result := Length(Ids) = 1 end;
begin
  KeepLogs;
  // A muted request keeps its wire debt after cancellation. Each case gets
  // a fresh server lease so the next case can actually reach the wire.
  for Way := Low(Way) to High(Way) do begin
    ClearLogs;
    H := THost.Create;
    try
      S := H.Open('a.cpp', 'int a;');
      H.Settle;
      H.Broker.BeginBatch(1);
      Ticket := H.Submit('{"mute":true}');
      T := GetTickCount64 + 5000;
      while (H.Broker.InFlight = 0) and (GetTickCount64 < T) do H.Tick;
      if not Await(OnWire, 3000) then begin Keep(False, 'the request reaches the server'); Continue end;
      case Way of
        wyRequest: S.FindDefinition(Files + 'a.cpp', 1, 1, False, H.Located, @Id);
        wyEdit: H.Edit('a.cpp', 'int a = 5;');
        wyUser: H.Broker.Cancel(Ticket);
        wyAll: H.Broker.CancelAll;
        wyTimeout: Inc(H.Broker.Skew, H.Broker.Limits.RequestMs + 100);
      end;
      T := GetTickCount64 + 1500;
      while GetTickCount64 < T do H.Tick;
      H.Settle;
      N := InLogs('cancel #' + IntToStr(Ids[0]) + #10);
      Text := Format('a request %s is cancelled once, %d times, and ends as %s', [Title[Way], N, OutcomeName[H.Last]]);
      if Way in [wyRequest, wyEdit] then Must((N = 1) and (H.Tickets[Ticket] = 1), Text) else Keep((N = 1) and (H.Tickets[Ticket] = 1), Text);
    finally H.Free end;
  end;
end;

{ I20: the list of owed replies read without its lock. One missed ID cannot be
  provoked reliably, so this only guards what a change of the lock could break. }

procedure TestI20;
var W: TWire; Lane: TPlainLane; Hold: ILspSideLane; I, J, Wrong, Left: Integer;
begin
  Wrong := 0;
  Left := 0;
  W := TWire.Create;
  try
    for I := 1 to 60 do begin
      Lane := TPlainLane.Create;
      Hold := Lane;
      W.Client.SideLane := Hold;
      for J := 1 to 40 do W.Client.SideRequest('g', '{"pressure":{"total":200}}');
      Sleep(I mod 6);
      if I mod 3 = 0 then begin
        W.Client.Stop(0);
        if Lane.Downs <> 1 then Inc(Wrong);
        W.Start;
      end else begin
        W.Client.SideLane := nil;
        if Lane.Downs <> 1 then Inc(Wrong);
        if not W.Works then Inc(Wrong);
      end;
      if W.Client.SideOwed > 0 then PumpFor(300);
      if W.Client.SideOwed > 0 then Inc(Left);
      if Lane.Taken <> Lane.Received + Lane.DroppedCount then Inc(Wrong);
      if Lane.Expected <> 40 then Inc(Wrong);
      Hold := nil;
    end;
    Keep(Wrong = 0, Format('60 lanes closed while 40 replies arrive, %d wrong', [Wrong]));
    Keep(Left = 0, Format('no reply is owed afterwards, %d times', [Left]));
    Keep((W.Exits = 0) and W.Works, 'the connection works');
  finally W.Free end;
end;

procedure TestGraphAdmission;
var H: THost; S: TPeerSession; Ticket: Int64; T: QWord; Id: Integer;
  function OnWire: Boolean; begin Result := Length(GraphIds) > 0 end;
begin
  KeepLogs;
  H := THost.Create;
  try
    ClearLogs;
    S := H.Open('a.cpp', 'int a;');
    H.Settle;
    H.Broker.BeginBatch(2);
    Ticket := H.Submit('{"mute":true}');
    T := GetTickCount64 + 5000;
    while (H.Broker.InFlight = 0) and (GetTickCount64 < T) do H.Tick;
    Must((Ticket <> 0) and (H.Broker.InFlight = 1) and (S.SideOwed = 1), 'one graph request is owed');
    // Cancelled before it is written, it would be owed no more.
    Must(Await(OnWire, 3000), 'and it reached the server');
    Inc(H.Broker.Skew, H.Broker.Limits.RequestMs + 100);
    H.Tick;
    Must((H.Reports = 1) and (H.Last = goTimedOut), 'the stalled request times out');
    H.Broker.BeginBatch(1);
    H.Submit('{"total":300}');
    H.Tick;
    Must((H.Reports = 2) and (H.Last = goUnavailable) and (H.Broker.Stats.Started = 1),
      Format('the timed-out lease cannot start another request (%d reports, outcome %d, %d started, %d owed)',
      [H.Reports, Ord(H.Last), H.Broker.Stats.Started, S.SideOwed]));
    Id := 0;
    Must(S.FindDefinition(Files + 'a.cpp', 1, 1, False, H.Located, @Id) and (Id <> 0),
      'foreground requests remain available');
  finally H.Free end;
  H := THost.Create;
  try
    ClearLogs;
    S := H.Open('a.cpp', 'int a;');
    H.Settle;
    H.Broker.BeginBatch(1);
    Ticket := H.Submit('{"mute":true}');
    T := GetTickCount64 + 5000;
    while (H.Broker.InFlight = 0) and (GetTickCount64 < T) do H.Tick;
    Must((Ticket <> 0) and (S.SideOwed = 1), 'the abandoned request is outstanding');
    Must(Await(OnWire, 3000), 'the abandoned request reached the server');
    H.Broker.Cancel(Ticket);
    Inc(H.Broker.Skew, H.Broker.Limits.RequestMs + 100);
    H.Broker.BeginBatch(1);
    H.Submit('{"total":300}');
    H.Tick;
    Must((H.Last = goUnavailable) and (H.Broker.Stats.Started = 1),
      'an abandoned request that never settles blocks further discovery');
  finally H.Free end;
end;

end.
