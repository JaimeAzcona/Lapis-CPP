// SPDX-License-Identifier: GPL-2.0-or-later
// SpiderDiscovery against a small language server whose true relationships are known.
//   DiscoveryTests [part-part-…]
program DiscoveryTests;

{$mode delphi}{$H+}{$codepage utf8}

uses
  Windows, Interfaces, Classes, SysUtils, Forms, Generics.Collections, LspClient, LspSession, LspManager, LspDocuments,
  SpiderGraph, SpiderBroker, SpiderDiscovery, SpiderProof, DiscoveryPeer;

var Checks: Integer; Files, Control: String; Skew: QWord;

procedure Check(Good: Boolean; const What: String);
begin
  Inc(Checks);
  if not Good then raise Exception.Create('FAIL ' + What);
end;

type
  // Admitted like clangd, but it is the peer.
  TPeerSession = class(TLspSession)
  protected
    function FindServer: String; override;
    function Arguments: String; override;
  public
    class function LanguageId(const FileName: String): String; override;
    class function ServerName: String; override;
    function AnswerScope(const Method: String): String; override;
  end;

  TSkewBroker = class(TGraphBroker)
    function Clock: QWord; override;
  end;

  TTestDiscovery = class(TSpiderDiscovery)
  protected
    function NewBroker(Permit: TGraphPermit): TGraphBroker; override;
    function Clock: QWord; override;
  end;

  TBench = class
    Manager: TLspManager;
    Text: TDictionary<String, String>;
    Order: TArray<String>;
    D: TTestDiscovery;
    Located: Integer;
    Unsaved: String; // a file
    function IsUnsaved(const Path: String): Boolean;
    constructor Create(Open: Boolean = True);
    destructor Destroy; override;
    procedure Setup(S: TLspSession);
    function Read(const FileName: String; out Value: String): Boolean;
    function Paths: TArray<String>;
    procedure Place(const FileName: String; Line, Char: Integer);
    function Open(const Name, Value: String): TLspSession;
    procedure Close(const Name: String);
    procedure Edit(const Name, Value: String);
    procedure Reopen(const Name: String); // with the text that it has
    procedure Tick;
    procedure Run(Ms: Integer);
    function Await(States: array of TAnalysisState; Ms: Integer = 30000): Boolean;
    procedure Settle(const What: String); // until nothing is asked by itself any more
    procedure Start(const Name: String; Line, Column: Integer);
    // 'kind source target file line column', sorted, one in each line
    function Found(AnalysisOnly: Boolean; Outdated: Boolean = False): String;
    procedure Sound; // no fact is ever more than a report
    function Validated: String; // 'source target line column', one in each line
  end;

var Missing: String; // what the server says that it leaves out

function Permit(Session: TLspSession; const Method: String): Boolean; begin Result := True end;

function TPeerSession.FindServer: String; begin Result := ParamStr(0) end;
function TPeerSession.Arguments: String; begin Result := '--discovery-peer' end;
function TPeerSession.AnswerScope(const Method: String): String;
begin
  Result := '';
  if (Method = 'textDocument/references') or (Method = IncomingMethod) then Result := Missing;
end;
class function TPeerSession.ServerName: String; begin Result := 'clangd' end;
class function TPeerSession.LanguageId(const FileName: String): String; begin Result := 'cpp' end;
function TSkewBroker.Clock: QWord; begin Result := inherited Clock + Skew end;
function TTestDiscovery.Clock: QWord; begin Result := inherited Clock + Skew end;
function TTestDiscovery.NewBroker(Permit: TGraphPermit): TGraphBroker;
begin
  Result := TSkewBroker.Create(Servers, Permit, False);
  Result.Limits.QuietMs := 60;
  Result.Limits.StartsPerSecond := 1000000;
end;

procedure Command(const Value: String);
var S: TStringList;
begin
  S := TStringList.Create;
  try
    S.Text := Value;
    S.SaveToFile(Control);
  finally S.Free end;
end;

function Asked(const Method: String): Integer; // how often the peer got it
var S: TStringList; L: String; F: TFileStream;
begin
  Result := 0;
  if not FileExists(Control + '.log') then Exit;
  S := TStringList.Create;
  F := TFileStream.Create(Control + '.log', fmOpenRead or fmShareDenyNone);
  try
    S.LoadFromStream(F);
    for L in S do Inc(Result, Ord((L = Method) or (Method = '')));
  finally F.Free; S.Free end;
end;

procedure Fresh;
begin
  Command('');
  SysUtils.DeleteFile(Control + '.log');
  SysUtils.DeleteFile(Control + '.crashed');
end;

const
  // 😀 is two units of UTF-16, so wrong columns would show.
  Main =
    'int leaf()'#10 +             // 1
    '{'#10'}'#10 +
    'int middle()'#10 +           // 4
    '{'#10 +
    '  leaf(); /* 😀é */ leaf();'#10 + // 6
    '}'#10 +
    'int top()'#10 +              // 8
    '{'#10 +
    '  middle(); other();'#10 +   // 10
    '}'#10;
  Other =
    'int other()'#10 +            // 1
    '{'#10 +
    '  leaf(); nowhere();'#10 +   // 3
    '}'#10;
  Everything =
    'call middle leaf main.cpp 6 21'#10'call middle leaf main.cpp 6 3'#10 +
    'call other leaf other.cpp 3 3'#10 +
    'use middle leaf main.cpp 6 21'#10'use middle leaf main.cpp 6 3'#10 +
    'use other leaf other.cpp 3 3'#10;

constructor TBench.Create(Open: Boolean);
begin
  Fresh;
  Skew := 0;
  Text := TDictionary<String, String>.Create;
  Manager := TLspManager.Create(Setup);
  D := TTestDiscovery.Create(Manager, Paths, Permit, False);
  D.Visible := True;
  if not Open then Exit;
  Self.Open('one\main.cpp', Main);
  Self.Open('one\other.cpp', Other);
end;

destructor TBench.Destroy;
begin
  D.Free;
  Manager.Free;
  Text.Free;
end;

procedure TBench.Setup(S: TLspSession); begin S.ReadBuffer := Read end;
function TBench.Paths: TArray<String>; begin Result := Order end;
function TBench.Read(const FileName: String; out Value: String): Boolean;
begin Result := Text.TryGetValue(LowerCase(FileName), Value) end;
procedure TBench.Place(const FileName: String; Line, Char: Integer); begin Inc(Located) end;

function TBench.Open(const Name, Value: String): TLspSession;
var T: QWord;
begin
  Text.AddOrSetValue(LowerCase(Files + Name), Value);
  Order := Order + [Files + Name];
  Result := Manager.Bind(Files + Name, Files + Copy(Name, 1, Pos('\', Name) - 1), TPeerSession);
  T := GetTickCount64 + 10000;
  while (Result.State <> csReady) and (GetTickCount64 < T) do begin Application.ProcessMessages; CheckSynchronize(5) end;
  Check(Result.State = csReady, 'the peer is ready');
end;

procedure TBench.Close(const Name: String);
var P: String; Kept: TArray<String>;
begin
  Kept := nil;
  for P in Order do if P <> Files + Name then Kept := Kept + [P];
  Order := Kept;
  Manager.Close(Files + Name);
end;

procedure TBench.Reopen(const Name: String);
begin
  Close(Name);
  Open(Name, Text[LowerCase(Files + Name)]);
end;

procedure TBench.Edit(const Name, Value: String);
begin
  Text.AddOrSetValue(LowerCase(Files + Name), Value);
  Manager.Find(Files + Name).DocumentChanged(Files + Name);
end;

procedure TBench.Tick;
begin
  Application.ProcessMessages;
  CheckSynchronize(2);
  D.Broker.Tick;
  D.Tick;
end;

procedure TBench.Run(Ms: Integer);
var T: QWord;
begin
  T := GetTickCount64 + QWord(Ms);
  while GetTickCount64 < T do Tick;
end;

function TBench.Await(States: array of TAnalysisState; Ms: Integer): Boolean;
var T: QWord; S: TAnalysisState;
begin
  T := GetTickCount64 + QWord(Ms);
  repeat
    Tick;
    for S in States do if D.State = S then Exit(True);
  until GetTickCount64 > T;
  WriteLn('state ', Ord(D.State), ': ', D.Status);
  Result := False;
end;

procedure TBench.Settle(const What: String);
var T: QWord; Quiet: Integer;
begin
  T := GetTickCount64 + 30000;
  Quiet := 0;
  repeat
    Tick;
    if (Pos('to go', D.Status) = 0) and (D.Outlined = Length(Order)) then Inc(Quiet) else Quiet := 0;
  until (Quiet > 20) or (GetTickCount64 > T);
  Check(Quiet > 20, What + ': ' + D.Status);
end;

procedure TBench.Start(const Name: String; Line, Column: Integer);
var Why: String;
begin
  Why := D.Analyze(Files + Name, Line, Column);
  Check(Why = '', 'the analysis starts: ' + Why);
end;

function TBench.Found(AnalysisOnly, Outdated: Boolean): String;
var R: TSpiderReport; S: TStringList;
begin
  S := TStringList.Create;
  try
    S.Sorted := True;
    S.CaseSensitive := True;
    S.Duplicates := dupIgnore;
    S.LineBreak := #10;
    for R in D.Reports(AnalysisOnly) do
      if R.Outdated = Outdated then
        S.Add(Format('%s %s %s %s %d %d', [BoolToStr(R.Relation = wrCalls, 'call', 'use'), R.Source, R.Target,
          ExtractFileName(R.Path), R.Line, R.Column]));
    Result := S.Text;
  finally S.Free end;
end;

procedure TBench.Sound;
var I: Integer; F: TWebFact;
begin
  for I := 0 to D.Graph.FactCount - 1 do begin
    F := D.Graph.Observation(I);
    Check((F.Support = wsReport) and (F.Grade in [wgUncertain, wgExcluded]), 'nothing is validated or a candidate');
    Check(F.Proof = '', 'and nothing has a proof');
  end;
end;

function TBench.IsUnsaved(const Path: String): Boolean; begin Result := SameFileName(ExtractFileName(Path), Unsaved) end;

function TBench.Validated: String;
var I: Integer; F: TWebFact; R: TSpiderReport; Facts: Integer; S: TStringList;
begin
  Facts := 0;
  for I := 0 to D.Graph.FactCount - 1 do begin
    F := D.Graph.Observation(I);
    if F.Grade = wgValidated then Check((F.Kind = wrReferences) and (F.Support = wsProof), 'only uses are validated');
    if (F.Support = wsProof) and (F.Grade = wgValidated) then Inc(Facts);
  end;
  S := TStringList.Create;
  try
    S.Sorted := True;
    S.LineBreak := #10;
    for R in D.Reports(False) do
      if R.Validated then S.Add(Format('%s %s %d %d', [R.Source, R.Target, R.Line, R.Column]));
    Check(S.Count = Facts, 'the user sees what is stored');
    Result := S.Text;
  finally S.Free end;
end;

{ Parts }

procedure TestGate;
var B: TBench; Closed: TTestDiscovery;
begin
  B := TBench.Create;
  try
    // The product's own permit.
    Closed := TTestDiscovery.Create(B.Manager, B.Paths, nil, False);
    try
      Check(SemanticDiscoveryAdmitted = {$IFDEF LAPIS_SPIDER_SEMANTICS}True{$ELSE}False{$ENDIF}, 'the gate is what the build says');
      Check(SemanticPermit(B.Manager.Items[0], OutlineMethod) = SemanticDiscoveryAdmitted, 'and the permit follows it');
      Check(not SemanticPermit(B.Manager.Items[0], 'workspace/executeCommand'), 'other methods are never permitted');
      Closed.Visible := True;
      Check(Closed.Analyze(Files + 'one\main.cpp', 1, 5) = '', 'asked by the user');
      while B.D.Broker.Stats.Started < 3 do begin B.Tick; Closed.Broker.Tick; Closed.Tick end;
      if not SemanticDiscoveryAdmitted then
        Check(Closed.Broker.Stats.Started = 0, 'nothing is sent while the gate is closed');
    finally Closed.Free end;
  finally B.Free end;
end;

procedure TestNames;
  function Names(const Text: String; Python: Boolean = False): String;
  var P: TNamePlace;
  begin
    Result := '';
    for P in CalledNames(Text, Python) do Result := Result + Format('%s %d:%d;', [P.Name, P.Line, P.First]);
  end;
begin
  Check(Names('int f() { g(1); if (x) h (2); }') = 'f 1:5;g 1:11;h 1:24;', 'names with a bracket');
  Check(Names('// a()'#10'/* b()'#10' c() */ d();') = 'd 3:9;', 'no comments');
  Check(Names('s = "a()"; t = ''b''; u("\"v()");') = 'u 1:21;', 'no texts');
  Check(Names('auto r = R"x(a()")x"; g();') = 'g 1:23;', 'no raw text');
  Check(Names('#define M(x) \'#10' f(x)'#10'g(1''000);'#10'  # if y()'#10) = 'g 3:1;', 'no preprocessor lines');
  Check(Names('"never closed'#10'g();') = 'g 2:1;', 'a text ends with its line');
  Check(Names('def f(a):'#10'  """ x()'#10'"""'#10'  return g(a) # h()'#10'class C(f()): pass', True) = 'g 4:10;f 5:9;', 'Python');
  Check(Names('') + Names('(') + Names('a') + Names('/*') + Names('"') + Names('\') + Names('R"') + Names('#') + Names('"\') = '', 'cut texts');
end;

procedure TestPassive;
var B: TBench; Was: Integer; T: QWord; Early: String;
begin
  B := TBench.Create;
  try
    // It says that it is done only when no answer is missing any more.
    T := GetTickCount64 + 20000;
    repeat B.Tick until ((B.D.Outlined = 2) and (Pos('to go', B.D.Status) = 0) and (Pos('Looking', B.D.Status) = 0)) or (GetTickCount64 > T);
    Check(B.D.Broker.InFlight = 0, 'done with an answer missing: ' + B.D.Status);
    Early := B.Found(False);
    B.Settle('discovery ends by itself');
    Check(Early = B.Found(False), 'done too early');
    Check(B.D.Outlined = 2, 'both outlines');
    // Each name once for each function. "nowhere" has no definition.
    Check(B.Found(False) = 'use middle leaf main.cpp 6 3'#10'use other leaf other.cpp 3 3'#10 +
      'use top middle main.cpp 10 3'#10'use top other main.cpp 10 13'#10, 'definitions: '#10 + B.Found(False));
    B.Sound;
    Check((Asked(ReferencesMethod) = 0) and (Asked(IncomingMethod) = 0), 'nothing that searches the project');
    Was := Asked('');
    B.Run(700);
    Check(Asked('') = Was, 'then it asks no more');
    // Opening a file says nothing new about the others.
    B.Open('one\third.cpp', 'int third()'#10'{'#10'}'#10);
    B.Settle('the third file');
    Check(Asked('') = Was + 1, 'only the new outline is asked');
    // A change makes everything outdated, and it is asked again.
    B.Edit('one\other.cpp', #10 + Other);
    B.Tick;
    Check(B.Found(False) = '', 'nothing stays current after an edit');
    Check(B.Found(False, True) <> '', 'what is outdated is still there');
    B.Settle('after the edit');
    Check(Pos('use other leaf other.cpp 4 3', B.Found(False)) > 0, 'the new place');
    Check(Pos('other.cpp 3 3', B.Found(False)) = 0, 'and not the old one');
    Check(B.Found(False, True) = '', 'nothing outdated is left: ' + B.Found(False, True));
    B.Sound;
  finally B.Free end;
end;

procedure TestAnalysis;
var B: TBench; R: TSpiderReport;
begin
  B := TBench.Create;
  try
    B.Start('one\main.cpp', 1, 6);
    Check(B.Await([asComplete, asIncomplete]) and (B.D.State = asComplete), 'complete: ' + B.D.Status);
    Check(B.Found(True) = Everything, 'all uses and callers: '#10 + B.Found(True));
    Check(Pos('validated', B.D.Status) > 0, 'it says that nothing is validated');
    Check(not B.D.CanResume, 'nothing is left');
    B.Sound;
    // The outline only says where a function begins, but a target is its name.
    for R in B.D.Reports(True) do
      if R.Target = 'leaf' then Check((R.TargetLine = 1) and (R.TargetColumn = 5), 'the target is the name');
    // At a use, of a function in another file.
    B.Start('one\main.cpp', 10, 14);
    Check(B.Await([asComplete]), 'at a use');
    Check(B.Found(True) = 'call other leaf other.cpp 3 3'#10'call top other main.cpp 10 13'#10 +
      'use top other main.cpp 10 13'#10, 'the function that is used there: '#10 + B.Found(True));
    // Behind characters that take two units.
    B.Start('one\main.cpp', 6, 26);
    Check(B.D.Subject = 'leaf', 'the name behind them');
    Check(B.Await([asComplete]) and (Pos('main.cpp 6 21', B.Found(True)) > 0), 'is found');
    // A name without a definition.
    B.Start('one\other.cpp', 3, 13);
    Check(B.Await([asComplete]) and (B.Found(True) = 'use other nowhere other.cpp 3 11'#10), 'an unknown name: '#10 + B.Found(True));
    Check(B.D.Analyze(Files + 'one\main.cpp', 2, 1) <> '', 'no name here');
    Check(B.D.Analyze(Files + 'one\main.cpp', 99, 1) <> '', 'nor there');
    Check(B.D.Analyze(Files + 'one\none.cpp', 1, 1) <> '', 'nor in a file that is not open');
    // The same symbol twice must neither repeat nor stop anything.
    Command('*|twice');
    B.Start('one\main.cpp', 1, 6);
    Check(B.Await([asComplete, asIncomplete]), 'a server that repeats itself');
    Check(B.Found(True) = Everything, 'gives the same: '#10 + B.Found(True));
    // A call that the server cannot place is no relationship, but it is not kept quiet.
    Command('callHierarchy/incomingCalls|nowhere');
    B.Start('one\main.cpp', 1, 6);
    Check(B.Await([asComplete, asIncomplete]) and (B.D.State = asIncomplete), 'calls without a place');
    Check((Pos('call ', B.Found(True)) = 0) and (Pos('2 calls without a place', B.D.Gaps[0]) > 0), 'are a gap: ' + B.D.Gaps[0]);
    // What Pyright says of another name for an imported function.
    Command('textDocument/prepareCallHierarchy|alias');
    B.Start('one\main.cpp', 1, 6);
    Check(B.Await([asComplete, asIncomplete]) and (B.D.State = asComplete), 'callers of a module: ' + B.D.Status);
    Check(Pos('use other leaf other.cpp 3 3', B.Found(True)) > 0, 'are kept as uses');
    // A call inside of a function with the same name. The server names two definitions,
    // so it stays open which one it is. It is not the function around it.
    Command('');
    B.Open('one\third.cpp', 'int leaf()'#10'{'#10'  leaf();'#10'}'#10);
    B.Start('one\third.cpp', 3, 4);
    Check(B.Await([asComplete, asIncomplete]), 'a call in a function of the same name');
    for R in B.D.Reports(True) do
      Check((R.Relation <> wrReferences) or (ExtractFileName(R.Path) = 'third.cpp') or (R.TargetPath <> Files + 'one\third.cpp') or
        (R.TargetLine <> 1), 'uses elsewhere are not given to the function around the call');
    B.Sound;
  finally B.Free end;
end;

// H4: only the user ends an analysis.
procedure TestInterrupted;
var B: TBench; T: QWord; I, Was: Integer;
begin
  B := TBench.Create;
  try
    B.Settle('ready');
    Command('*|delay|80');
    B.Start('one\main.cpp', 1, 6);
    T := GetTickCount64;
    I := 0;
    // The user works for three seconds, with short pauses.
    while GetTickCount64 - T < 3000 do begin
      NoteLspActivity;
      if I mod 4 = 0 then
        Check(B.Manager.Items[0].FindDefinition(Files + 'one\main.cpp', 6, 4, False, B.Place), 'the editor asks');
      B.Run(150);
      Inc(I);
    end;
    Check(B.D.State in [asRunning, asComplete], 'work in the editor does not end it');
    Check(B.Await([asComplete]), 'it ends by itself');
    Check(B.Found(True) = Everything, 'with everything');
    Check(B.Located > 0, 'the editor got its answers');
    Command('*|delay|80');
    B.Start('one\main.cpp', 1, 6);
    while B.D.Done < 1 do B.Tick;
    B.D.Visible := False;
    B.Run(300);
    Was := Asked('');
    I := B.D.Done;
    B.Run(500);
    Check((Asked('') = Was) and (B.D.State = asRunning) and (B.D.Done >= I), 'hidden, it waits');
    Check(Pos('when Spiderweb is shown', B.D.Status) > 0, 'and says so');
    // Opening a file from the graph does not start it again.
    B.Open('one\third.cpp', 'int third()'#10'{'#10'}'#10);
    B.D.Visible := True;
    B.Tick;
    Check(B.D.Done >= I, 'what was answered stays');
    Check(B.Await([asComplete]) and (B.Found(True) = Everything), 'and it goes on');
  finally B.Free end;
end;

procedure TestCancel;
var B: TBench; Was, References: Integer;
begin
  B := TBench.Create;
  try
    B.Settle('ready');
    Command('*|delay|60');
    B.Start('one\main.cpp', 1, 6);
    while B.D.Done < 2 do B.Tick;
    B.D.Cancel;
    Check((B.D.State = asCancelled) and B.D.CanResume, 'cancelled');
    Check(Pos('Cancelled', B.D.Status) = 1, 'and it says so');
    B.Run(300);
    Was := Asked('');
    References := Asked(ReferencesMethod);
    B.Run(500);
    Check((B.D.State = asCancelled), 'it stays cancelled');
    Check(Asked(ReferencesMethod) = References, 'and asks nothing of it any more');
    B.D.Resume;
    Check(B.Await([asComplete]) and (B.Found(True) = Everything), 'it goes on where it stopped');
    Check(Asked(ReferencesMethod) <= References + 1, 'without repeating what it knew');
    Check(Asked('') > Was, 'but with what was missing');
    // The text changes in between.
    B.Start('one\main.cpp', 1, 6);
    B.D.Cancel;
    B.Edit('one\main.cpp', #10 + Main);
    B.D.Resume;
    Check(B.Await([asComplete]) and (Pos('call middle leaf main.cpp 7 3', B.Found(True)) > 0), 'after an edit it asks anew');
    B.D.Cancel;
    Check(B.D.State = asComplete, 'nothing to cancel');
  finally B.Free end;
end;

procedure TestEdit;
var B: TBench;
begin
  B := TBench.Create;
  try
    B.Settle('ready');
    Command('*|delay|60');
    B.Start('one\main.cpp', 1, 6);
    while B.D.Done < 2 do B.Tick;
    // It moves, and gets another caller.
    B.Edit('one\main.cpp', 'int extra()'#10'{'#10'  leaf();'#10'}'#10 + Main);
    B.Tick;
    Check((B.Found(True) = ''), 'nothing from before the edit is current');
    // The name is there once more, so which one was meant is not sure.
    Check((B.D.State = asIncomplete) and (Pos('has changed', B.D.Status) > 0), 'it does not guess: ' + B.D.Status);
    B.Start('one\main.cpp', 5, 6);
    while B.D.Done < 2 do B.Tick;
    B.Edit('one\main.cpp', #10#10'int extra()'#10'{'#10'  leaf();'#10'}'#10 + Main);
    Check(B.Await([asComplete]), 'moved without doubt');
    Check(Pos('call extra leaf main.cpp 5 3', B.Found(True)) > 0, 'with the new caller at its new place: '#10 + B.Found(True));
    Check(Pos('main.cpp 3 3', B.Found(True)) = 0, 'and nothing at the old one');
    // Another function gets the place.
    B.Start('one\other.cpp', 1, 6);
    B.Edit('one\other.cpp', StringReplace(Other, 'other', 'another', []));
    Check(B.Await([asIncomplete]), 'the name is gone');
    B.Close('one\other.cpp');
    B.Start('one\main.cpp', 7, 6);
    B.Close('one\main.cpp');
    Check(B.Await([asIncomplete]), 'the file is closed');
    B.Sound;
  finally B.Free end;
end;

// H3 and the faults: the other server and the editor go on, and nothing is lost.
procedure TestFaults;
var B: TBench; Second: TLspSession; T: QWord; Before: Integer;
begin
  B := TBench.Create;
  try
    B.Settle('ready');
    // A server that searched only a part, though it answered every question.
    Missing := 'the index is off';
    B.Start('one\main.cpp', 1, 6);
    B.Await([asComplete, asIncomplete]);
    Check((B.D.State = asIncomplete) and (Pos(Missing, B.D.Gaps[0]) > 0), 'a part of the project is not everything');
    Check(Pos('call middle leaf', B.Found(True)) > 0, 'what it found is kept');
    // It learned the rest while it was answering, so the answer can still lack it.
    B.Start('one\main.cpp', 1, 6);
    T := GetTickCount64 + 10000;
    while (B.D.Broker.InFlight = 0) and (GetTickCount64 < T) do B.Tick;
    Missing := '';
    B.Await([asComplete, asIncomplete]);
    Check(B.D.State = asIncomplete, 'an index finished during the question completes nothing');
    B.Start('one\main.cpp', 1, 6);
    Check(B.Await([asComplete]), 'asked again it is complete');
    Command('textDocument/references|error');
    B.Start('one\main.cpp', 1, 6);
    Check(B.Await([asIncomplete]), 'one refusal');
    Check(Pos('call middle leaf', B.Found(True)) > 0, 'does not keep back the rest');
    Check(Length(B.D.Gaps) = 1, 'and is named');
    Check(Pos('made to fail', B.D.Gaps[0]) > 0, 'with its reason: ' + B.D.Gaps[0]);
    Check(not B.D.CanResume, 'asking again would not help');
    Command('textDocument/references|huge');
    B.Start('one\main.cpp', 1, 6);
    Check(B.Await([asIncomplete], 60000) and (Pos('too large', B.D.Gaps[0]) > 0), 'a huge answer');

    // One server stops answering.
    Command('callHierarchy/incomingCalls|mute');
    Before := Asked(IncomingMethod);
    B.Start('one\main.cpp', 1, 6);
    while Asked(IncomingMethod) = Before do B.Tick;
    B.Run(100);
    Inc(Skew, 6000);
    B.Run(200);
    Check(B.D.State = asRunning, 'it waits for the server');
    Check(Pos('does not answer', B.D.Status) > 0, 'and says so: ' + B.D.Status);
    Before := B.D.Broker.Stats.Started;
    Second := B.Open('two\main.cpp', Main);
    Check(B.D.State = asRunning, 'a new server does not disturb the analysis');
    T := GetTickCount64 + 10000;
    while (B.D.Outlined < 3) and (GetTickCount64 < T) do B.Tick;
    B.D.Cancel;
    Check((B.D.Outlined = 3) and (B.D.Broker.Stats.Started > Before) and (Second.SideOwed = 0), 'another server is used all the same');
    Before := B.Located;
    T := GetTickCount64 + 5000;
    Check(Second.FindDefinition(Files + 'two\main.cpp', 6, 4, False, B.Place), 'and the editor works');
    while (B.Located = Before) and (GetTickCount64 < T) do B.Tick;
    Check(B.Located > Before, 'with it');
  finally B.Free end;
end;

procedure TestStuck;
var B: TBench; I: Integer;
begin
  B := TBench.Create;
  try
    B.Settle('ready');
    // It never answers one question.
    Command('textDocument/references|mute');
    B.Start('one\main.cpp', 1, 6);
    while Asked(ReferencesMethod) < 1 do B.Tick;
    for I := 1 to 80 do begin
      Inc(Skew, 6000);
      B.Run(30);
      if B.D.State <> asRunning then Break;
    end;
    Check(B.D.State = asIncomplete, 'it gives up some time: ' + B.D.Status);
    Check(B.D.CanResume, 'but can go on');
    Check(B.D.Broker.InFlight = 0, 'nothing is left with the broker');
  finally B.Free end;
end;

procedure TestCrash;
var B: TBench;
begin
  B := TBench.Create;
  try
    B.Settle('ready');
    Command('callHierarchy/incomingCalls|crash');
    B.Start('one\main.cpp', 1, 6);
    Check(B.Await([asComplete], 60000), 'the server is started again, and the analysis ends');
    Check(FileExists(Control + '.crashed'), 'it did crash');
    Check(B.Found(True) = Everything, 'with everything: '#10 + B.Found(True));
    B.Settle('and discovery goes on too');
    B.Sound;
  finally B.Free end;
end;

procedure TestTeardown;
var B: TBench; I: Integer;
begin
  for I := 1 to 12 do begin
    B := TBench.Create;
    try
      Command('*|delay|' + IntToStr(I * 10));
      if Odd(I) then B.Start('one\main.cpp', 1, 6);
      B.Run(I * 25);
      if I mod 4 = 0 then B.Close('one\main.cpp');
    finally B.Free end;
  end;
  Check(True, 'freed at any time');
end;

// The time that the UI thread needs for one tick or one answer of a large file.
procedure TestLarge;
var B: TBench; S: TStringList; I: Integer; Big: String; T: QWord; Began, Ended, Rate: Int64;
begin
  S := TStringList.Create;
  B := TBench.Create(False);
  try
    S.LineBreak := #10;
    S.Add('int hub()'); S.Add('{'); S.Add('}');
    for I := 1 to 1200 do begin
      S.Add(Format('int function_%d()', [I]));
      S.Add('{');
      S.Add(Format('  hub(); function_%d(); /* %s */', [I - 1, StringOfChar('x', 150)]));
      S.Add('}');
    end;
    Big := S.Text;
    B.Open('one\big.cpp', Big);
    T := GetTickCount64;
    while (B.D.Outlined < 1) and (GetTickCount64 - T < 20000) do B.Tick;
    Check(B.D.Outlined = 1, 'a large outline');
    Check(Pos('left out', B.D.Status) + Pos('to go', B.D.Status) > 0, 'with more than it asks: ' + B.D.Status);
    B.Start('one\big.cpp', 1, 6);
    Check(B.Await([asIncomplete, asComplete], 60000), 'a function with many uses');
    Check((B.D.State = asIncomplete) and (Length(B.D.Gaps) > 0), 'is cut off, and says so: ' + B.D.Status);
    B.Sound;
    WriteLn(Format('  %d bytes, %d facts, longest part on the UI thread %.1f ms, %s', [Length(Big), B.D.Graph.FactCount, B.D.LongestUs / 1000, B.D.LongestKind]));
    Check(B.D.LongestUs < 50000, 'no part takes 50 ms');
    // What the list costs while the user looks on.
    QueryPerformanceFrequency(Rate);
    QueryPerformanceCounter(Began);
    for I := 1 to 10 do begin B.D.Reports(True); B.D.Gaps end;
    QueryPerformanceCounter(Ended);
    WriteLn(Format('  the list takes %.1f ms', [(Ended - Began) * 100 / Rate]));
    Check((Ended - Began) * 100 / Rate < 20, 'the list is quick');
  finally B.Free; S.Free end;
end;

// What the review of 2026-12-28 found. Each of these gave a wrong or a silent result.

procedure TestTwoSymbols; // an answer that is half stored when the next analysis begins
var B: TBench; S: TStringList; I, Before: Integer; T: QWord; R: TSpiderReport;
begin
  S := TStringList.Create;
  B := TBench.Create(False);
  try
    S.LineBreak := #10;
    S.Add('int hub()'); S.Add('{'); S.Add('}');
    S.Add('int quiet()'); S.Add('{'); S.Add('}');
    for I := 1 to 480 do S.Add(Format('int function_%d()'#10'{'#10'  hub(); /* %s */'#10'}', [I, StringOfChar('x', 300)]));
    B.Open('one\big.cpp', S.Text);
    B.Settle('ready');
    Before := Asked(ReferencesMethod);
    B.Start('one\big.cpp', 1, 6);
    T := GetTickCount64 + 20000;
    while (Asked(ReferencesMethod) = Before) and (GetTickCount64 < T) do B.Tick;
    // The answer arrives, but nobody looks at the graph, so only its beginning is stored.
    T := GetTickCount64 + 500;
    while GetTickCount64 < T do begin Application.ProcessMessages; CheckSynchronize(2); B.D.Broker.Tick end;
    B.Start('one\big.cpp', 4, 6);
    Check(B.Await([asComplete, asIncomplete]), 'the second analysis ends');
    for R in B.D.Reports(True) do Check(R.Target <> 'hub', 'nothing of the first symbol is in it');
    Check((B.D.State = asComplete) and (Length(B.D.Reports(True)) = 0), 'nobody uses it: ' + B.D.Status);
  finally B.Free; S.Free end;
end;

procedure TestHonest; // whatever is missing or outdated is said
var B: TBench; S: String; I, All, Left: Integer; R: TArray<TSpiderReport>; G: String; Row: TSpiderReport;

  function GapWith(const Part: String): Boolean;
  var Each: String;
  begin
    Result := False;
    for Each in B.D.Gaps do Result := Result or (Pos(Part, Each) > 0);
  end;

begin
  B := TBench.Create;
  try
    B.Settle('ready');
    // Complete, and then the text changes.
    B.Start('one\main.cpp', 1, 6);
    Check(B.Await([asComplete]), 'complete');
    B.Edit('one\main.cpp', #10 + Main);
    B.Tick;
    Check((B.D.State = asIncomplete) and (Pos('every question', B.D.Status) = 0), 'an edit ends that: ' + B.D.Status);
    Check(Pos('has changed', B.D.Status) > 0, 'with the reason');
    Check(B.D.CanResume, 'and it can be asked again');
    B.D.Resume;
    Check(B.Await([asComplete]) and (Pos('call middle leaf main.cpp 7 3', B.Found(True)) > 0), 'which finds the new places');
    // The real reason, not that nobody has asked.
    Missing := 'the index is off';
    B.Start('one\main.cpp', 2, 6);
    B.Await([asIncomplete, asComplete]);
    B.Edit('one\other.cpp', Other + #10);
    B.Tick;
    B.Start('one\main.cpp', 2, 6);
    B.Await([asIncomplete, asComplete]);
    Check(GapWith(Missing) and not GapWith('not asked again'), 'the reason of the last answer');
    Missing := '';
    // Places that the text does not have.
    Command('callHierarchy/incomingCalls|outside');
    B.Start('one\main.cpp', 2, 6);
    Check(B.Await([asComplete, asIncomplete]) and (B.D.State = asIncomplete) and GapWith('not in the text'), 'a call outside of the text');
    Check(Pos('call middle leaf', B.Found(True)) > 0, 'keeps the others');
    // The function is in a closed file, and the server calls it a module.
    Command('textDocument/prepareCallHierarchy|closed');
    B.Start('one\main.cpp', 5, 6);
    Check(B.Await([asComplete, asIncomplete]), 'a module in a closed file');
    Check(Pos('call middle leaf closed.cpp 7 3', B.Found(True)) > 0, 'its calls are kept: '#10 + B.Found(True) + B.D.Status);
    // A damaged answer is dropped once, and says so.
    for G in TArray<String>.Create('textDocument/documentSymbol', 'textDocument/definition', 'textDocument/prepareCallHierarchy') do begin
      Command(G + '|broken');
      B.Edit('one\other.cpp', Other + #10#10);
      B.Start('one\main.cpp', 2, 6);
      Check(B.Await([asComplete, asIncomplete]) and (B.D.State = asIncomplete) and (Length(B.D.Gaps) > 0), 'a damaged answer to ' + G);
      B.Run(100);
    end;
    Command('');
    B.Edit('one\other.cpp', Other);
    B.Start('one\main.cpp', 2, 6);
    Check(B.Await([asComplete]), 'the next answers are taken again: ' + B.D.Status);
    // One caller with more calls than are stored.
    S := 'int many()'#10'{'#10;
    for I := 1 to 600 do S := S + '  leaf();'#10;
    B.Open('one\many.cpp', S + '}'#10);
    B.Start('one\many.cpp', 1, 6);
    Check(B.Await([asComplete, asIncomplete]) and (B.D.State = asIncomplete) and GapWith('there is more'), 'the cut in the last item: ' + B.D.Status);
    // A short list says how much is left, and has the current ones first.
    All := Length(B.D.Reports(False));
    R := B.D.Reports(False, 5, Left);
    Check((Length(R) = 5) and (Left = All - 5), 'a list that is cut');
    B.Edit('one\other.cpp', Other + #10);
    B.Settle('asked again');
    B.Start('one\main.cpp', 2, 6);
    B.Await([asComplete, asIncomplete]);
    for Row in B.D.Reports(False, 5, Left) do Check(not Row.Outdated, 'current ones first');
    Check(Left > 0, 'the others are counted');
    B.Sound;
  finally B.Free end;
end;

procedure TestManyFiles;
var B: TBench; I: Integer; T: QWord;
begin
  B := TBench.Create;
  try
    for I := 1 to 66 do B.Open(Format('one\file%d.cpp', [I]), Format('int file_%d()'#10'{'#10'}'#10, [I]));
    T := GetTickCount64 + 30000;
    while (B.D.Outlined < 64) and (GetTickCount64 < T) do B.Tick;
    Check(B.D.Outlined = 64, 'as many as it takes');
    Check(Pos('64 of 68', B.D.Status) > 0, 'and not all: ' + B.D.Status);
    Check((Length(B.D.Gaps) > 0) and (Pos('4 open files', B.D.Gaps[0]) > 0), 'with a gap');
    B.Start('one\main.cpp', 1, 6);
    Check(B.Await([asComplete, asIncomplete]) and (B.D.State = asIncomplete), 'an analysis without them is not complete');
  finally B.Free end;
end;

const
  // 😀 is two units of UTF-16, so wrong columns would show.
  Plain =
    'int leaf()'#10 +             // 1
    '{'#10'}'#10 +
    'int caller()'#10 +           // 4
    '{'#10 +
    '  leaf(); /* 😀é */ leaf();'#10 + // 6
    '  far(); caller();'#10 +     // 7
    '}'#10;
  Uses_ = 'caller caller 7 10'#10'caller leaf 6 21'#10'caller leaf 6 3'#10;

procedure TestText;

  // | marks caller, target and site, in the order of the text: target, caller, site.
  function Refused(const Marked: String): String;
  var Text: String; At: array[0..2] of Integer; I, N: Integer; T: TCText;
  begin
    Text := '';
    N := 0;
    for I := 1 to Length(Marked) do
      if Marked[I] = '|' then begin At[N] := Length(Text) + 1; Inc(N) end else Text := Text + Marked[I];
    Check(N = 3, 'three marks');
    T := TCText.Create(Text);
    try Result := T.Refusal('g', 'f', At[1], At[0], At[2]) finally T.Free end;
  end;

  procedure Fine(const Marked, What: String);
  begin
    Check(Refused(Marked) = '', 'not refused: ' + What + ': ' + Refused(Marked));
  end;

  // For this reason and no other: a reader that lost its way refuses everything.
  procedure Bad(const Marked, Why, What: String);
  begin
    Check(Pos(Why, Refused(Marked)) > 0, 'refused: ' + What + ': ' + Refused(Marked));
  end;

begin
  Fine('int |f(void){} int |g(int a[2]) { return |f(); }', 'plain');
  Fine('#include <x.h>'#13#10'#define A 1 // it''s'#13#10'int |f(){}'#13#10'int |g(){ |f(); }', 'other directives');
  Fine('#if A'#10'int b;'#10'#endif'#10'int |f(){}'#10'int |g(){ |f(); }', 'after a condition');
  Fine('/*'#10'#if A'#10'*/ int |f(){} int |g(){ |f(); }', 'a directive in a comment');
  Fine('char *s = "\"#if";'#10'int |f(){} int |g(){ char c = ''"''; |f(); }', 'texts');
  Fine('#define A(x) \'#10'  #x'#10'int |f(){} int |g(){ |f(); }', 'a directive of two lines');
  Bad('int |f(){} int |g(){ |ff(); }', 'another name stands there', 'another name');
  Bad('int |f(){} int |g(){ h|f(); }', 'another name stands there', 'the end of a name');
  Bad('int |e(){} int |g(){ |f(); }', 'at the target', 'another target');
  Bad('#define f h'#10'int |f(){} int |g(){ |f(); }', 'also a macro', 'a macro of that name');
  Bad('int |f(){} int |g(){ |f(); }'#10'  #  undef f', 'also a macro', 'a macro that is removed');
  Bad('#define X "/*"'#10'#define f h'#10'int |f(){} int |g(){ |f(); }', 'also a macro', 'a comment that is none');
  Bad('#define X // /*'#10'#define f h'#10'int |f(){} int |g(){ |f(); }', 'also a macro', 'a comment in a comment');
  Bad('/* */ #define f h'#10'int |f(){} int |g(){ |f(); }', 'also a macro', 'a directive after a comment');
  Bad('#define /**/ f h'#10'int |f(){} int |g(){ |f(); }', 'not understood', 'a comment before the name');
  Bad('%:define f h'#10'int |f(){} int |g(){ |f(); }', 'not understood', 'another spelling of #');
  Bad('??=define f h'#10'int |f(){} int |g(){ |f(); }', 'not understood', 'and one more');
  Bad('#if A'#10'int |f(){}'#10'#else'#10'int f(){}'#10'#endif'#10'int |g(){ |f(); }', 'condition', 'a target under a condition');
  Bad('int |f(){} int |g(){'#10'#ifdef A'#10'|f();'#10'#endif'#10'}', 'condition', 'a place under a condition');
  Bad('int |f(){}'#10'#if A'#10'int |g(){ |f(); }'#10'#endif', 'condition', 'a caller under a condition');
  Bad('int |f(){} int |g(){ |f(); }'#10'#endif', 'not understood', 'conditions that do not match');
  Bad('int |f(){} int |g(int a[sizeof(|f())]) { }', 'in the head', 'in the head');
  Bad('int |f(){} int (|g)(void) { |f(); }', 'in the head', 'a name in brackets');
  Bad('int |f(){} int |g(a) int a; { |f(); }', 'in the head', 'an old head');
  Bad('int |f(){} int |g(/* { */) { |f(); }', 'in the head', 'a comment in the head');
  Bad('int |f(){} int |g(){ /* |f(); */ }', 'in a comment', 'a place in a comment');
  Bad('int |f(){} int |g(){ // |f();'#10'}', 'in a comment', 'one in a comment of one line');
  Bad('int |f(){} int |g(){ puts("|f"); }', 'in a comment', 'one in a text');
  Bad('int |f(){} int |g(){'#10'#pragma x |f'#10'}', 'in a comment', 'one in a directive');
  Bad('int |f(){} int |g(){'#10'#define X /*'#10'*/ |f'#10'}', 'in a comment', 'one in a directive that a comment makes longer');
  Bad('#i\'#10'f 1'#10'int |f(){} int |g(){ |f(); }'#10'#end\'#10'if', 'not understood', 'a joined condition');
  Bad('#def\'#10'ine f h'#10'int |f(){} int |g(){ |f(); }', 'not understood', 'a joined definition');
  Bad('#define f\'#10'f h'#10'int |f(){} int |g(){ |f(); }', 'not understood', 'a joined name');
  Bad('/\'#10'* #define X'#10'*/ int |f(){} int |g(){ |f(); }', 'not understood', 'a joined comment');
  Bad('/* *\'#10'/'#10'#if A'#10'/* */ int |f(){} int |g(){ |f(); }', 'not understood', 'a joined end of a comment');
  Bad('// x\ '#10'int |f(){} int |g(){ |f(); }', 'not understood', 'a comment that may go on');
  Bad('#unknown'#10'int |f(){} int |g(){ |f(); }', 'not understood', 'an unknown directive');
  Fine('#define X 1 /* a'#10'#if b */'#10'int |f(){} int |g(){ /* f */ |f(); /* f */ }', 'comments around');
  Bad('int |f(){} int |g(){ |f(); } /*', 'not understood', 'a comment without an end');
end;

procedure TestValidated;
var B: TBench; Why: String;

  procedure Ask(const What, Wanted: String; const Name: String = 'one\use.c'; Line: Integer = 4);
  var Got: String;
  begin
    B.Start(Name, Line, 6);
    Check(B.Await([asComplete, asIncomplete]), What + ' ends');
    Got := B.Validated;
    Check(Got = Wanted, What + ': '#10 + Got);
    Check((B.D.Validated > 0) = (Wanted <> ''), What + ', counted');
  end;

  procedure Misled(const What, Words: String; const Wanted: String = '');
  begin
    Command(Words);
    Ask(What, Wanted);
    Command('');
  end;

  procedure Changed(const What, Text, Wanted: String; Line: Integer = 4);
  begin
    B.Edit('one\use.c', Text);
    Ask(What, Wanted, 'one\use.c', Line);
  end;

begin
  B := TBench.Create(False);
  try
    B.Open('one\use.c', Plain);
    B.Open('one\far.c', 'int far()'#10'{'#10'}'#10);
    B.Open('one\api.h', ''#10);
    B.Settle('the outlines');
    Ask('nobody knows whether a header is unsaved', '');
    B.D.OnUnsaved := B.IsUnsaved;
    // far is in another file.
    Ask('plain', Uses_);
    Check(Pos('3 uses are validated', B.D.Status) > 0, 'and it says so: ' + B.D.Status);
    Check(B.Validated = Uses_, 'they stay');
    // A change makes them outdated at once, also in another file.
    B.Edit('one\far.c', 'int far()'#10'{'#10#10'}'#10);
    B.Tick;
    Check(B.Validated = '', 'nothing stays validated after an edit');
    Ask('again', Uses_);
    B.Unsaved := 'api.h';
    Ask('an unsaved header', '');
    Check(Pos('api.h is not saved', String.Join(' ', B.D.Gaps)) > 0, 'and says why');
    // A source can be included, too.
    B.Unsaved := 'far.c';
    Ask('another unsaved source', '');
    B.Unsaved := 'use.c';
    Ask('the server has the unsaved text of the file itself', Uses_);
    Check(Pos('check', String.Join(' ', B.D.Gaps)) = 0, 'nothing to explain');
    // Not every file has a server that counts its edits.
    B.Unsaved := 'api.h';
    B.Run(600);
    Check((B.Validated = '') and (B.D.Validated = 0), 'withdrawn when a file gets unsaved');
    for Why in B.D.Gaps do Check(Copy(Why, Length(Why) - 1, 2) <> ': ', 'withdrawn with a reason: ' + Why);
    B.Unsaved := '';
    Ask('saved again', Uses_);
    // The disk. The server does not say when it has read it.
    LspFilesChanged(Files + 'one\use.c');
    Ask('the file itself was saved', Uses_);
    LspFilesChanged(Files + 'one\conf.tbl');
    Ask('another file was saved', '');
    Check(Pos('since use.c was opened', String.Join(' ', B.D.Gaps)) > 0, 'and says so');
    LspFilesChanged(Files + 'one\use.c');
    Ask('then the file itself', '');
    B.Reopen('one\use.c');
    Ask('opened again', Uses_);
    LspFilesChanged;
    Ask('any file may have changed', '');
    B.Reopen('one\use.c');
    Ask('opened once more', Uses_);
    LspChangesTaken;
    Ask('only files that no server includes', Uses_);
    Misled('the target has another number', PrepareMethod + '|number');
    Misled('the target is there twice', PrepareMethod + '|twice');
    Misled('the definition is elsewhere', DefinitionMethod + '|shift');
    // Only one of the names, so that there is something to compare.
    Misled('leaf has another number', PrepareMethod + '|number|leaf', 'caller caller 7 10'#10);
    Misled('leaf is defined elsewhere', DefinitionMethod + '|shift|leaf', 'caller caller 7 10'#10);
    Misled('two definitions', DefinitionMethod + '|twice');
    Misled('no definition', DefinitionMethod + '|error');
    Misled('an answer that cannot be read', DefinitionMethod + '|broken');
    Misled('calls that are not whole', OutgoingMethod + '|outside');
    Misled('calls without places', OutgoingMethod + '|nowhere');
    Ask('and well again', Uses_);
    Changed('a condition', '#if A'#10 + Plain + '#endif'#10, '', 5);
    Changed('a macro', '#define leaf leaf'#10 + Plain, 'caller caller 8 10'#10, 5);
    Changed('a second body', Plain + 'int leaf()'#10'{'#10'}'#10, 'caller caller 7 10'#10);
    Changed('no body', StringReplace(Plain, '{'#10'}'#10, '', []), 'caller caller 5 10'#10, 2);
    Changed('plain again', Plain, Uses_);
    // Interrupted, cancelled and resumed.
    Command('*|delay|60');
    B.Start('one\use.c', 4, 6);
    B.Run(400);
    B.D.Cancel;
    B.Run(300);
    Check(B.Validated = '', 'nothing while it is cancelled');
    B.D.Resume;
    Check(B.Await([asComplete, asIncomplete]) and (B.Validated = Uses_), 'resumed: '#10 + B.Validated);
    Command('');
    // In another file, and nothing is left without a reason.
    B.Open('one\second.c', StringReplace(StringReplace(Plain, 'leaf', 'bud', [rfReplaceAll]), 'caller', 'taker', [rfReplaceAll]));
    Ask('another file', 'taker bud 6 20'#10'taker bud 6 3'#10'taker taker 7 10'#10, 'one\second.c');
    for Why in B.D.Gaps do Check(Copy(Why, Length(Why) - 1, 2) <> ': ', 'a gap without a reason: ' + Why);
    Check(Pos('check', String.Join(' ', B.D.Gaps)) = 0, 'no check is missing');
    Ask('and back', Uses_);
    // C++ would need more than this.
    B.Open('one\use.cpp', StringReplace(StringReplace(Plain, 'leaf', 'twig', [rfReplaceAll]), 'caller', 'user', [rfReplaceAll]));
    Ask('C++', '', 'one\use.cpp');
  finally B.Free end;
end;

type TPart = record Name: String; Run: procedure end;
const Parts: array[0..16] of TPart = (
  (Name: 'gate'; Run: TestGate), (Name: 'names'; Run: TestNames), (Name: 'passive'; Run: TestPassive),
  (Name: 'analysis'; Run: TestAnalysis), (Name: 'interrupted'; Run: TestInterrupted), (Name: 'cancel'; Run: TestCancel),
  (Name: 'edit'; Run: TestEdit), (Name: 'faults'; Run: TestFaults), (Name: 'stuck'; Run: TestStuck),
  (Name: 'crash'; Run: TestCrash), (Name: 'teardown'; Run: TestTeardown), (Name: 'large'; Run: TestLarge),
  (Name: 'symbols'; Run: TestTwoSymbols), (Name: 'honest'; Run: TestHonest), (Name: 'many'; Run: TestManyFiles),
  (Name: 'text'; Run: TestText), (Name: 'validated'; Run: TestValidated));

var I, Before: Integer; Only: String; T: QWord; Failed: Boolean;
begin
  if ParamStr(1) = '--discovery-peer' then begin RunDiscoveryPeer; Halt(0) end;
  Only := ParamStr(1);
  Files := ExtractFilePath(ParamStr(0)) + 'discovery-' + IntToStr(GetCurrentProcessId) + '\';
  ForceDirectories(Files + 'one');
  ForceDirectories(Files + 'two');
  Control := Files + 'control.txt';
  Windows.SetEnvironmentVariable('LAPIS_DISCOVERY_CONTROL', PChar(Control));
  Application.Initialize;
  Failed := False;
  for I := 0 to High(Parts) do begin
    if (Only <> '') and (Pos('-' + Parts[I].Name + '-', '-' + Only + '-') = 0) then Continue;
    Before := Checks;
    T := GetTickCount64;
    try
      Parts[I].Run();
      WriteLn(Format('PASS %s %d checks, %d ms', [Parts[I].Name, Checks - Before, GetTickCount64 - T]));
    except
      on E: Exception do begin
        Failed := True;
        WriteLn(Parts[I].Name, ': ', E.Message);
        DumpExceptionBackTrace(Output);
      end;
    end;
  end;
  if Failed then Halt(1);
  WriteLn(Checks, ' discovery checks passed');
end.
