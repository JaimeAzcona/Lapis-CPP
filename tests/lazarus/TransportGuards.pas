// SPDX-License-Identifier: GPL-2.0-or-later
// The conditions under which the limits of the transport were approved: a server
// that works is never ended, no legitimate reply is lost in silence, a stuck server
// holds up neither the graph nor the editor, and a held back search recovers.
unit TransportGuards;

{$mode delphi}{$H+}{$modeswitch nestedprocvars}

interface

procedure TestBusy;
procedure TestLarge;
procedure TestLeave;
procedure TestHeld;
procedure TestEnded;
procedure TestFlood;
procedure TestExact;

implementation

uses Windows, SysUtils, Classes, Generics.Collections, fpjson, LspFrames, LspClient, LspSession, LspManager, LspLifecycle,
  SpiderBroker, TransportPeer, TransportKit;

function InLogs(const Part: String): Integer;
var S: String;
begin
  Result := 0;
  for S in ServerLogs do Inc(Result, CountIn(Part, S));
end;

{ Work is no stall, and silence is }

type
  TForgiving = class(TPeerSession)
  protected
    function RestartHint: String; override;
  end;

function TForgiving.RestartHint: String; begin Result := 'This is how to restart it.' end;

procedure TestBusy;
const
  Hows: array[0..3] of String = ('burn', 'notes', 'files', 'burn');
  Titles: array[0..3] of String = ('uses the processor', 'writes notifications', 'reads files', 'is the child of a launcher and uses the processor');
var H: THost; S: TPeerSession; I, Id: Integer; Pid: DWORD; Lease: Int64; Long, T: QWord; Text, Said: String; Told, Broken: Boolean;
  function Ended: Boolean; begin Result := H.Ended.ContainsKey(Id) end;
  function Recovered: Boolean; begin Result := (S.State = csReady) and (S.Lease <> Lease) end;
  function Down: Boolean; begin Result := S.State <> csReady end;
  function Starting: Boolean; begin Result := S.State = csStarting end;
  function Busy: Boolean; begin Result := Pos('busy', S.StatusText(Files + 'a.cpp')) > 0 end;
  function Calm: Boolean; begin Result := not S.Stalled and not Busy end;
  function Gone: Boolean; begin Result := not ProcessRuns(Pid) end;
  function Ready: Boolean; begin Result := (S <> nil) and (S.State = csReady) end;
begin
  LspStallNotice := 500;
  LspStallLimit := 1500;
  Long := 4 * LspStallLimit;
  for I := 0 to High(Hows) do begin
    H := THost.Create;
    try
      S := H.Open('a.cpp', 'int a;', TForgiving);
      if I = 3 then S.Tell('t/launch');
      H.Settle;
      if I = 3 then PumpFor(300);
      Lease := S.Lease;
      S.Tell('t/busy', Format('{"ms":%d,"how":"%s"}', [Long, Hows[I]]));
      Text := StringOfChar('a', 300000) + ' typed while the server ' + Hows[I];
      H.Edit('a.cpp', Text);
      Id := 0;
      Keep(S.FindDefinition(Files + 'a.cpp', 1, 1, False, H.Located, @Id), 'a request behind a large edit is accepted');
      Told := False;
      Broken := False;
      Said := '';
      T := GetTickCount64;
      while not Ended and (GetTickCount64 - T < 4 * Long) do begin
        Pump;
        if S.Stalled and Busy and (Said = '') then begin
          Told := True;
          Said := S.StatusText(Files + 'a.cpp') + '" and "' + S.NotReadyReason(Files + 'a.cpp');
        end;
        Broken := Broken or (Pos('not responding', S.StatusText(Files + 'a.cpp')) > 0);
      end;
      T := GetTickCount64 - T;
      Must((S.Lease = Lease) and Ended and (H.Ended[Id] = loSuccess) and (H.Answers = 1) and (T > 2 * LspStallLimit),
        Format('a server that %s for %d ms and reads nothing is not ended, and its answer arrives', [Titles[I], T]));
      Must(Told and not Broken and (Pos('This is how to restart it.', Said) > 0), 'it is called busy, not broken: "' + Said + '"');
      Keep(H.Settle and Await(Calm, 1000), 'then nothing is reported any more');
      Said := S.Text('a.cpp');
      Keep(Said = Text, 'and it has the edit, ends with "' + Copy(Said, Length(Said) - 40, 41) + '"');
    finally H.Free end;
  end;

  // Work never ends by itself here, so the user must be able to.
  H := THost.Create;
  try
    S := H.Open('a.cpp', 'int a;');
    H.Settle;
    Pid := S.Pid;
    S.Tell('t/busy', '{"ms":60000}');
    H.Edit('a.cpp', StringOfChar('a', 300000) + ' unsaved');
    Keep(Await(Busy, 5000), 'a server spins and is called busy');
    T := GetTickCount64;
    H.Manager.Retire(TPeerSession); // what turning the server off and on does
    S := H.Manager.Bind(Files + 'a.cpp', ExcludeTrailingPathDelimiter(Files), TPeerSession) as TPeerSession;
    T := GetTickCount64 - T;
    Keep(Await(Ready, 10000) and (S.Pid <> Pid) and H.Settle and (S.Text('a.cpp') = StringOfChar('a', 300000) + ' unsaved'),
      Format('turning it off and on takes %d ms and gives a server with the current text', [T]));
    Keep(Await(Gone, 10000), 'the old one is ended');
  finally H.Free end;

  // It neither reads nor works. Everything typed must reach the next server.
  H := THost.Create;
  try
    S := H.Open('a.cpp', 'int a;');
    H.Open('b.cpp', 'int b;');
    H.Open('c.cpp', 'int c; // é中'#13#10#9'"quoted\path"');
    H.Settle;
    Lease := S.Lease;
    Pid := S.Pid;
    S.Tell('t/deaf', '{"ms":60000}');
    H.Edit('a.cpp', StringOfChar('a', 300000));
    Id := 0;
    S.FindDefinition(Files + 'a.cpp', 1, 1, False, H.Located, @Id);
    PumpFor(300);
    H.Edit('b.cpp', 'typed during the stall: é中'#13#10#9'"\"');
    Keep(Await(Down, 10000), 'a server that sleeps is ended');
    Keep(Ended and (H.Ended[Id] = loDisconnected) and (H.Twice = 0) and (H.Answers = 0), 'its request ends once');
    H.Edit('a.cpp', 'typed while no server runs'#10);
    Keep(Await(Starting, 5000), 'the next one starts');
    H.Edit('a.cpp', H.Texts['a.cpp'] + 'and while it starts'#10);
    Keep(Await(Recovered, 10000) and not ProcessRuns(Pid) and H.Settle, 'and becomes ready');
    Keep((S.Text('a.cpp') = 'typed while no server runs'#10'and while it starts'#10) and (S.Text('b.cpp') = H.Texts['b.cpp']) and
      (S.Text('c.cpp') = 'int c; // é中'#13#10#9'"quoted\path"'), 'it has the exact text of all three documents');
    H.Edit('b.cpp', 'typed after it');
    H.Ended.Clear;
    Id := 0;
    Keep(S.FindDefinition(Files + 'b.cpp', 1, 1, False, H.Located, @Id) and Await(Ended, 5000) and (H.Ended[Id] = loSuccess) and
      (S.Text('b.cpp') = 'typed after it') and (H.Answers = 1), 'edits and requests work again');
  finally H.Free end;
end;

{ Large replies of the editor }

type
  TKind = (kCompletion, kDefinition, kReferences, kRename, kHover);
  TGuard = class
    Host: THost;
    Count: array[TKind] of Integer; // results delivered
    Size: array[TKind] of Integer; // of the last one
    Failure, Shown: String; // reported with the outcome, given to the receiver
    procedure Finished(Sender: TObject; Id: Integer; Outcome: TLspOutcome);
    procedure Items(const List: TLspCompletionItems; Incomplete: Boolean);
    procedure Defined(const List: TLspLocations; const Error: String);
    procedure Used(const List: TLspLocations; const Error: String);
    procedure Renamed(const Edits: TLspWorkspaceEdit; const Error: String);
    procedure Hover(const Text: String);
    function Ask(S: TLspSession; Kind: TKind; const Name: String = 'a.cpp'): Integer;
  end;

const KindName: array[TKind] of String = ('completion', 'definition', 'references', 'rename', 'hover');

procedure TGuard.Finished(Sender: TObject; Id: Integer; Outcome: TLspOutcome);
begin
  if Outcome = loError then Failure := (Sender as TLspSession).ReplyError;
  Host.Finished(Sender, Id, Outcome);
end;

procedure TGuard.Items(const List: TLspCompletionItems; Incomplete: Boolean); begin Inc(Count[kCompletion]); Size[kCompletion] := Length(List) end;
procedure TGuard.Defined(const List: TLspLocations; const Error: String); begin Inc(Count[kDefinition]); Size[kDefinition] := Length(List); Shown := Error end;
procedure TGuard.Used(const List: TLspLocations; const Error: String); begin Inc(Count[kReferences]); Size[kReferences] := Length(List); Shown := Error end;
procedure TGuard.Hover(const Text: String); begin Inc(Count[kHover]); Size[kHover] := Length(Text); Shown := Text end;

procedure TGuard.Renamed(const Edits: TLspWorkspaceEdit; const Error: String);
begin
  Inc(Count[kRename]);
  Shown := Error;
  Size[kRename] := 0;
  if Length(Edits) = 1 then Size[kRename] := Length(Edits[0].Edits);
end;

function TGuard.Ask(S: TLspSession; Kind: TKind; const Name: String): Integer;
var Ok: Boolean;
begin
  Result := 0;
  Ok := False;
  case Kind of
    kCompletion: Ok := S.Complete(Files + Name, 1, 1, Items, @Result);
    kDefinition: Ok := S.FindDefinitions(Files + Name, 1, 1, False, Defined, @Result);
    kReferences: Ok := S.References(Files + Name, 1, 1, Used, @Result);
    kRename: Ok := S.Rename(Files + Name, 1, 1, 'z', Renamed, @Result);
    kHover: Ok := S.Hover(Files + Name, 1, 1, Hover, @Result);
  end;
  if not Ok then Result := 0;
end;

procedure TestLarge;
const Heavy = LspUnknownLimit + 1024 * 1024;
var H: THost; S: TPeerSession; G: TGuard; Kind, Other: TKind; Big, Small, Again, Sent: Integer; Ticket, Lease: Int64; Owing: Boolean; T: QWord;
  function BigEnded: Boolean; begin Result := H.Ended.ContainsKey(Big) end;
  function SmallEnded: Boolean; begin Result := H.Ended.ContainsKey(Small) end;
  function AgainEnded: Boolean; begin Result := H.Ended.ContainsKey(Again) end;
  function How(Id: Integer): TLspOutcome; begin if not H.Ended.TryGetValue(Id, Result) then Result := loRetired end;
begin
  KeepLogs;
  for Owing := False to True do
    for Kind := Low(TKind) to High(TKind) do begin
      ClearLogs;
      H := THost.Create;
      G := TGuard.Create;
      G.Host := H;
      try
        S := H.Open('a.cpp', 'int a;');
        S.OnFinished := G.Finished;
        H.Settle;
        Ticket := 0;
        if Owing then begin
          // One graph request that the server owes for good.
          H.Broker.BeginBatch(1);
          Ticket := H.Submit('{"mute":true}');
          T := GetTickCount64 + 5000;
          while (InLogs('G call') = 0) and (GetTickCount64 < T) do H.Tick;
          if (Ticket = 0) or (S.SideOwed = 0) then Keep(False, 'a graph reply is due before ' + KindName[Kind]);
        end;
        Lease := S.Lease;
        S.Tell('t/heavy', '{"bytes":' + IntToStr(Heavy) + '}');
        // Its answer comes behind the large one and has another shape.
        if Kind = kRename then Other := kDefinition else Other := kRename;
        Big := G.Ask(S, Kind);
        Small := G.Ask(S, Other);
        T := GetTickCount64;
        Await(BigEnded, 40000);
        Sent := G.Size[Kind];
        Await(SmallEnded, 5000);
        T := GetTickCount64 - T;
        if Owing then begin
          Must((How(Big) = loError) and (G.Failure <> '') and (H.Twice = 0) and (G.Count[Kind] = 1),
            KindName[Kind] + ' with graph replies due ends once with an error: "' + G.Failure + '"');
          if Kind <> kCompletion then Keep(G.Shown = '', 'the reply behind it brings no error');
        end else
          Keep((How(Big) = loSuccess) and (G.Failure = '') and (G.Count[Kind] = 1) and (Sent > 1000),
            Format('%s without graph replies due arrives with %d entries or characters (%d ms)', [KindName[Kind], Sent, T]));
        Keep((How(Small) = loSuccess) and (G.Count[Other] = 1) and (G.Size[Other] = 1), 'the ' + KindName[Other] + ' asked with it gets its own answer');
        FillChar(G.Count, SizeOf(G.Count), 0);
        Again := G.Ask(S, Kind);
        Keep((Again <> 0) and Await(AgainEnded, 5000) and (How(Again) = loSuccess) and (G.Count[Kind] = 1) and (S.Lease = Lease),
          'the next ' + KindName[Kind] + ' on the same connection works');
        if Owing then begin
          T := GetTickCount64 + 3000;
          while (H.Tickets[Ticket] = 0) and (GetTickCount64 < T) do H.Tick;
          Keep((H.Tickets[Ticket] = 1) and (H.Last <> goAnswered), 'the graph request ended once, without an answer (' + OutcomeName[H.Last] + ')');
        end;
        if S.Load.InboxBytes <> 0 then Keep(False, 'nothing is left over');
      finally
        H.Free;
        G.Free;
      end;
    end;
end;

{ A stuck server holds nobody up }

procedure TestLeave;
const Acknowledge = 100; Finish = 250; // ms, the limits for cancelling graph work
var H: THost; S: TPeerSession; Ticket: Int64; I, Worst, Used, Threads0: Integer; T: QWord; Missed: String;
  procedure Need(Ok: Boolean; const What: String);
  begin
    if not Ok and (Pos(What, Missed) = 0) then Missed := Missed + ', not: ' + What;
  end;
  procedure Setup(const Pressure: String; Fill: Boolean);
  begin
    ClearLogs;
    S := H.Open('a.cpp', 'int a;');
    H.Settle;
    H.Broker.BeginBatch(1);
    Ticket := H.Submit(Pressure);
    T := GetTickCount64 + 5000;
    while (InLogs('G call') = 0) and (GetTickCount64 < T) do H.Tick;
    Need((Ticket <> 0) and (InLogs('G call') = 1), 'the server has the request');
    Need((Fill = False) or (S.SideOwed > 0), 'it owes the reply');
    if Fill then begin
      S.Tell('t/deaf', '{"ms":60000}');
      H.Edit('a.cpp', StringOfChar('a', 300000));
      T := GetTickCount64 + 5000;
      while S.Synchronized = False do if GetTickCount64 < T then Pump else Break;
      PumpFor(50);
      Need(not S.Quiet, 'input waits');
    end;
  end;
  procedure Took(Since: QWord);
  begin
    Used := GetTickCount64 - Since;
    if Used > Worst then Worst := Used;
  end;
  function Closed: Boolean; begin TGraphBroker.ReapRetired; Result := (PendingLspShutdowns = 0) and (TGraphBroker.Decoders = 0) and (Children = 0) end;
begin
  KeepLogs;
  Threads0 := Threads;
  Missed := '';

  Worst := 0;
  for I := 1 to 5 do begin
    H := THost.Create;
    try
      Setup('{"mute":true}', I > 1);
      T := GetTickCount64;
      H.Broker.CancelAll;
      H.Broker.Tick;
      Took(T);
      Need(H.Tickets[Ticket] = 1, 'each ends once');
    finally H.Free end;
  end;
  Keep(Missed = '', 'graph requests are with servers that stopped reading, and end once when cancelled' + Missed);
  Missed := '';
  Keep(Worst <= Acknowledge, Format('cancelling them takes %d ms at most, allowed are %d', [Worst, Acknowledge]));

  // What closing the last graph tab will do, also while a large reply comes in.
  Worst := 0;
  for I := 1 to 6 do begin
    H := THost.Create;
    try
      if I mod 2 = 0 then Setup('{"mute":true}', True) else Setup('{"total":' + IntToStr(7 * MiB) + '}', False);
      T := GetTickCount64;
      FreeAndNil(H.Broker);
      while (TGraphBroker.Decoders > 0) and (GetTickCount64 - T < 5000) do begin Pump; TGraphBroker.ReapRetired end;
      Took(T);
      Need(TGraphBroker.Decoders = 0, 'the thread ends');
      Need(H.Tickets[Ticket] = 1, 'the request ends once');
      Need(S.State = csReady, 'the server stays');
    finally H.Free end;
  end;
  Keep(Missed = '', 'the graph is closed while a reply is due or on its way, and its thread ends' + Missed);
  Missed := '';
  Keep(Worst <= Finish, Format('closing it takes %d ms at most, allowed are %d', [Worst, Finish]));

  // The last document of a stuck server closes, or its settings change.
  Worst := 0;
  for I := 1 to 3 do begin
    H := THost.Create;
    try
      Setup('{"mute":true}', True);
      T := GetTickCount64;
      H.Manager.Close(Files + 'a.cpp');
      Took(T);
      Need(H.Manager.Count = 0, 'the session is gone');
    finally H.Free end;
  end;
  Keep((Missed = '') and (Worst <= Acknowledge), Format('closing the last document of a stuck server takes %d ms at most, allowed are %d', [Worst, Acknowledge]) + Missed);
  Await(Closed, 15000);
  Keep(Closed and (Threads <= Threads0 + 1), Format('no process or thread stays (%d threads before, %d after, %d servers, %d processes)',
    [Threads0, Threads, PendingLspShutdowns, Children]));
end;

{ A search held back }

type
  TOnePerMethod = class(TPeerSession)
    function CancelSafe(const Method: String): Boolean; override;
  end;

function TOnePerMethod.CancelSafe(const Method: String): Boolean;
begin
  Result := Method <> 'textDocument/references';
end;

procedure TestHeld;
const Mute = 98;
var H: THost; S: TPeerSession; G: TGuard; Old, Next, Id: Integer; T, Since: QWord; Kind: TKind; Fine: Boolean; Lease: Int64;
  function NextEnded: Boolean; begin Result := H.Ended.ContainsKey(Next) end;
  function IdEnded: Boolean; begin Result := H.Ended.ContainsKey(Id) end;
begin
  KeepLogs;
  LspGiveUpLimit := 2500;
  H := THost.Create;
  G := TGuard.Create;
  G.Host := H;
  try
    S := H.Open('a.cpp', 'int a;', TOnePerMethod);
    S.OnFinished := G.Finished;
    H.Settle;
    Lease := S.Lease;
    Old := 0;
    Keep(S.References(Files + 'a.cpp', Mute, 1, G.Used, @Old), 'a search that the server never answers');
    PumpFor(100);
    T := GetTickCount64;
    S.Cancel(Old);
    T := GetTickCount64 - T;
    Since := GetTickCount64;
    Keep(H.Ended.ContainsKey(Old) and (H.Ended[Old] = loCancelled) and (T <= 100), Format('ends for the user at once when cancelled (%d ms)', [T]));
    Next := G.Ask(S, kReferences);
    Keep((Next <> 0) and S.Waiting(Next), 'the next search is accepted and reported as waiting');
    Fine := True;
    while not NextEnded and (GetTickCount64 - Since < 1500) do
      for Kind := Low(TKind) to High(TKind) do if Kind <> kReferences then begin
        Id := G.Ask(S, Kind);
        Fine := Fine and (Id <> 0) and Await(IdEnded, 1000) and (H.Ended[Id] = loSuccess);
      end;
    Keep(Fine and S.Waiting(Next) and (InLogs('textDocument/references') = 1), 'completion, definition, rename and hover work all the time');
    Keep(Await(NextEnded, 5000) and (H.Ended[Next] = loSuccess) and (G.Count[kReferences] = 1), 'the waiting search is answered');
    T := GetTickCount64 - Since;
    Keep((T >= LspGiveUpLimit - 50) and (InLogs('textDocument/references') = 2) and (InLogs('cancel #') = 0),
      Format('after the limit, here %d of %d ms, without a cancel', [T, LspGiveUpLimit]));
    Next := G.Ask(S, kReferences);
    Keep(not S.Waiting(Next) and Await(NextEnded, 1000) and (S.Lease = Lease) and (H.Twice = 0), 'and the one after it at once');
  finally
    H.Free;
    G.Free;
  end;
end;

{ Answers that nobody will send }

procedure TestEnded;
const Mute = 98;
var H: THost; S: TPeerSession; G: TGuard; Id: Integer; Lease: Int64; Pid: DWORD; T: QWord; Said: String;
  function Gone: Boolean; begin Result := not ProcessRuns(Pid) end;
  function Ended: Boolean; begin Result := H.Ended.ContainsKey(Id) end;
  function Told: Boolean; begin Result := S.Stalled and (S.NotReadyReason(Files + 'a.cpp') <> '') and (S.StatusText(Files + 'a.cpp') <> '') end;
  function Recovered: Boolean; begin Result := (S.State = csReady) and (S.Lease <> Lease) end;
  function Dropped: Boolean; begin H.Broker.Tick; Result := S.SideOwed = 0 end;
  procedure Again;
  begin
    H.Ended.Clear;
    Id := G.Ask(S, kDefinition);
    Keep((Id <> 0) and Await(Ended, 5000) and (H.Ended[Id] = loSuccess), 'then commands work');
  end;
begin
  LspStallNotice := 400;
  LspStallLimit := 1500;
  H := THost.Create;
  G := TGuard.Create;
  G.Host := H;
  try
    S := H.Open('a.cpp', 'int a;');
    S.OnFinished := G.Finished;
    H.Open('b.cpp', 'int b;');
    H.Settle;

    // The server has read the request. Its child only holds the pipes.
    Lease := S.Lease;
    Pid := S.Pid;
    H.Edit('b.cpp', 'typed and not saved: é中');
    H.Settle;
    S.Tell('t/spawn', '{"ms":30000}');
    Id := 0;
    S.FindDefinitions(Files + 'a.cpp', Mute, 1, False, G.Defined, @Id);
    S.Tell('exit');
    Keep((Id <> 0) and Await(Gone, 5000) and not Ended, 'a server ends with code 0 and owes an answer, its child has the pipes');
    T := GetTickCount64;
    Must(Await(Told, 3000), 'the user is told');
    Said := S.StatusText(Files + 'a.cpp') + '" and "' + S.NotReadyReason(Files + 'a.cpp');
    Say('"' + Said + '"');
    Must(Await(Ended, 6000) and (H.Ended[Id] = loDisconnected) and (H.Twice = 0) and (G.Count[kDefinition] = 0), 'the request ends once');
    Say(Format('after %d ms, the limit is %d', [GetTickCount64 - T, LspStallLimit]));
    Must(Await(Recovered, 8000), 'and the server is replaced');
    if not Recovered then Exit;
    Keep(H.Settle and (S.Text('a.cpp') = 'int a;') and (S.Text('b.cpp') = 'typed and not saved: é中'), 'the new one has both texts');
    Again;

    Lease := S.Lease;
    // Nothing has ended. The server has read the request and does nothing at all.
    H.Ended.Clear;
    Id := 0;
    S.FindDefinitions(Files + 'a.cpp', Mute, 1, False, G.Defined, @Id);
    Must(Await(Ended, 6000) and (H.Ended[Id] = loError) and (G.Failure <> '') and (H.Twice = 0), 'an answer that never comes from an idle server is an error');
    Say('"' + G.Failure + '"');
    Keep((S.Lease = Lease) and (S.State = csReady), 'the server stays');
    if not Ended then S.Cancel(Id);
    Again;
    H.Broker.BeginBatch(1);
    H.Submit('{"mute":true}');
    T := GetTickCount64 + 5000;
    while (S.SideOwed = 0) and (GetTickCount64 < T) do H.Tick;
    Keep(S.SideOwed = 1, 'the server owes a graph reply');
    Must(Await(Dropped, 6000), 'which it does not owe for ever');
    Keep((S.Lease = Lease) and (S.State = csReady), 'and stays');

    // The child is the server and needs long for its answer.
    Lease := S.Lease;
    Pid := S.Pid;
    S.Tell('t/launch');
    Keep(Await(Gone, 5000), 'a launcher ends');
    S.Tell('t/busy', Format('{"ms":%d}', [3 * LspStallLimit]));
    H.Ended.Clear;
    T := GetTickCount64;
    Id := G.Ask(S, kDefinition);
    Await(Ended, 6 * LspStallLimit);
    T := GetTickCount64 - T;
    Keep(Ended and (H.Ended[Id] = loSuccess) and (S.Lease = Lease) and (T > 2 * LspStallLimit),
      Format('the server that it started answers after %d ms and is not replaced', [T]));
  finally
    H.Free;
    G.Free;
  end;
end;

{ Whose reply was lost? }

type
  TLane = class(TPlainLane, ILspSideLoss)
    Losses: Integer;
    procedure Lost(Id: Integer);
  end;

procedure TLane.Lost(Id: Integer); begin Inc(Losses) end;

procedure TestExact;
const
  Nobody = '{"jsonrpc":"2.0","result":[1,,]}';
  Strange: array[0..6] of String = (
    '{"jsonrpc":"2.0","id":900000,"result":"x"}', '{"jsonrpc":"2.0","id":0,"result":"x"}', '{"jsonrpc":"2.0","id":0,"result":[1,,]}',
    '{"jsonrpc":"2.0","result":[1,,],"id":0}', '{"jsonrpc":"2.0","id":-3,"result":"x"}', '{"jsonrpc":"2.0","id":1200000000,"result":"x"}',
    '{"jsonrpc":"2.0","id":99999999999,"result":"x"}');
var W: TWire; A, B, C: TCall; S: String; Lane: TLane; Hold: ILspSideLane; T: QWord; Door: THandle;
  function EndedA: Boolean; begin Result := A.Freed > 0 end;
  function EndedB: Boolean; begin Result := B.Freed > 0 end;
  function EndedC: Boolean; begin Result := C.Freed > 0 end;
  function Received: Boolean; begin Result := Lane.Received = 1 end;
  procedure Answer(Call: TCall);
  begin
    W.Write(Framed(Format('{"jsonrpc":"2.0","id":%d,"result":"mine"}', [Call.Id])));
  end;
begin
  W := TWire.Create;
  Lane := TLane.Create;
  Hold := Lane;
  try
    W.Works;
    for S in Strange do begin
      A := W.Ask('t/mute');
      W.Write(Framed(S));
      Must(Await(EndedA, 4000) and A.Failed, 'ends the only request with an error: ' + S);
      if not EndedA then W.Client.Cancel(A.Id);
      Keep(W.Works and (W.Client.PendingCount = 0) and (W.Exits = 0), 'and the connection goes on');
    end;

    // One of two is lost, and the server works long for the other.
    A := W.Ask('t/mute');
    B := W.Ask('t/mute');
    W.Write(Framed(Nobody));
    W.Tell('t/busy', '{"ms":2500}');
    Answer(B);
    Await(EndedB, 6000);
    Must(B.Answered('mine'), 'an answer that comes late, from a working server, still counts');
    T := GetTickCount64;
    Must(Await(EndedA, 4000) and A.Failed and (GetTickCount64 - T < 500), 'then only one request is left, and it ends at once');

    // The number is wrong, but nothing was lost.
    A := W.Ask('t/mute');
    W.Write(Framed(Strange[0]));
    W.Tell('t/busy', '{"ms":2500}');
    Answer(A);
    Await(EndedA, 6000);
    Keep(A.Answered('mine'), 'a strange reply does not end a request that the server works for');

    // The user had cancelled the request whose reply is lost.
    A := W.Ask('t/mute');
    B := W.Ask('t/mute');
    W.Client.Cancel(A.Id);
    W.Write(Framed(Nobody));
    W.Tell('t/deaf', '{"ms":400}');
    Answer(B);
    Await(EndedB, 6000);
    Must(B.Answered('mine'), 'the lost reply can be that of a cancelled request');

    // The third request and the second of the graph are still queued here.
    W.Works;
    W.Client.SideLane := Hold;
    Door := CreateEvent(nil, True, False, PChar('Local\transport-exact-' + IntToStr(GetCurrentProcessId)));
    A := W.Ask('t/mute');
    W.Client.SideRequest('g', '{"pressure":{"mute":true}}');
    PumpFor(200);
    W.Tell('t/deaf', '{"ms":500}');
    W.Write(Framed(Nobody));
    W.Tell('t/gate', Format('{"name":"Local\\transport-exact-%d"}', [GetCurrentProcessId]));
    W.Tell('t/pad', '{"x":"' + StringOfChar('x', 2 * MiB) + '"}');
    C := W.Ask('t/sync');
    W.Client.SideRequest('g', '{"pressure":{"total":300}}');
    Keep(Await(EndedA, 5000) and A.Failed and (Lane.Losses >= 1), 'a reply is lost while the server reads nothing');
    PumpFor(300);
    Must((C.Freed = 0) and (Lane.Losses = 1), Format('what was still queued goes on (%d, %d)', [C.Freed, Lane.Losses]));
    SetEvent(Door);
    Must(Await(EndedC, 5000) and C.Answered('synced'), 'and is answered');
    Must(Await(Received, 5000), 'for the graph as well');
    CloseHandle(Door);
    Keep(W.Works and (W.Client.PendingCount = 0) and (W.Client.SideOwed = 0) and (W.Exits = 0), 'nothing stays open');
  finally
    W.Free;
    Hold := nil;
  end;
end;

{ A process that never stops writing }

type
  TSlowReader = class
    procedure Note(const Method: String);
  end;

// As a small message with diagnostics takes, and longer than writing one.
procedure TSlowReader.Note(const Method: String);
var Now, Till, Rate: Int64;
begin
  QueryPerformanceFrequency(Rate);
  QueryPerformanceCounter(Till);
  Inc(Till, Rate div 5000);
  repeat QueryPerformanceCounter(Now) until Now >= Till;
end;

// What this thread has worked, in ms. Unlike the time it does not grow while others
// have the processor.
function Worked: QWord;
var Made, Ended, Kernel, User: TFileTime;
begin
  GetThreadTimes(GetCurrentThread, Made, Ended, Kernel, User);
  Result := (QWord(Kernel) + QWord(User)) div 10000;
end;

procedure TestFlood;
const Limit = 250; LongLimit = 1500; Writers = 3; Life = 6000;
var W: TWire; Slow: TSlowReader; C: TCall; I, Before, Most: Integer; T, Took, Longest, Work, Busiest, Sum: QWord; Answers: Integer; Full: Boolean;
  function Arrived: Boolean; begin Result := W.Notes >= 900 end;
  function Done: Boolean; begin Result := C.Freed > 0 end;
begin
  Slow := TSlowReader.Create;
  W := TWire.Create;
  try
    W.OnNote := Slow.Note;
    for I := 1 to Writers do W.Tell('t/spawn', Format('{"ms":%d,"chatty":true}', [Life]));
    Longest := 0;
    Busiest := 0;
    Most := 0;
    Answers := 0;
    T := GetTickCount64;
    repeat
      Before := W.Notes;
      Work := Worked;
      Took := GetTickCount64;
      TransportKit.Pump;
      Took := GetTickCount64 - Took;
      if W.Notes - Before > Most then Most := W.Notes - Before;
      if Took > Longest then Longest := Took;
      Work := Worked - Work;
      if Work > Busiest then Busiest := Work;
    until GetTickCount64 - T >= Life div 2;
    // Work does not show a thread that is blocked. The time does, but it shows the load
    // of the computer as well, so its limit is wider.
    Must(Longest < LongLimit, Format('the UI thread is not blocked, longest wait %d ms', [Longest]));
    Must(Busiest < Limit, Format('and gets to its other work after %d ms of work at most', [Busiest]));
    Must(Most < 900, Format('a call of the message loop ends, after %d messages at most', [Most]));
    Keep(W.Notes > 1000, Format('while messages arrive, %d', [W.Notes]));
    for I := 1 to 3 do begin
      C := W.Ask('t/sync');
      Await(Done, 5000);
      if C.Answered('synced') then Inc(Answers);
    end;
    Keep(Answers = 3, 'and requests are answered');
  finally
    W.Free;
    W := nil;
  end;
  // A burst that is over must not hold back what comes later.
  W := TWire.Create;
  try
    W.OnNote := Slow.Note;
    Sum := 0;
    Full := True;
    for I := 1 to 5 do begin
      W.Notes := 0;
      W.Tell('t/burst', '{"count":900,"text":"{\"method\":\"n#\",\"params\":[]}"}');
      Await(Arrived, 5000);
      PumpFor(60);
      T := GetTickCount64;
      C := W.Ask('t/sync');
      Await(Done, 5000);
      T := GetTickCount64 - T;
      Inc(Sum, T);
      // The UI thread dispatches nothing now, and the reader goes on.
      W.Tell('t/burst', '{"count":900,"text":"{\"method\":\"n#\",\"params\":[]}"}');
      Sleep(400);
      Full := Full and (W.Client.Load.InboxCount = 900);
      W.Notes := 0;
      Await(Arrived, 5000);
    end;
    Must(Sum <= 64, Format('after a burst the next answer comes at once, five took %d ms', [Sum]));
    Keep(Full, 'and the reader takes all of the next burst');
  finally
    W.Free;
    Slow.Free;
  end;
end;

end.
