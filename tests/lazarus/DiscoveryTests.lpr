// SPDX-License-Identifier: GPL-2.0-or-later
// SpiderDiscovery against a small language server whose true relationships are known.
//   DiscoveryTests [part-part-…]
program DiscoveryTests;

{$mode delphi}{$H+}{$codepage utf8}

uses
  Windows, Interfaces, Classes, SysUtils, StrUtils, Forms, Generics.Collections, LspClient, LspSession, LspManager, LspDocuments,
  SpiderGraph, SpiderWalk, SpiderBroker, SpiderDiscovery, SpiderProof, SpiderStructure, SpiderExplore, DiscoveryPeer;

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
    function PlacesOld(const FileName: String): Boolean; override;
  end;

  TPythonPeer = class(TPeerSession)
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
    procedure Settle(const What: String; Ms: Integer = 30000); // until nothing is asked by itself any more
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
function TPeerSession.PlacesOld(const FileName: String): Boolean;
begin
  Result := ClosedChanged(FileName);
end;

class function TPeerSession.ServerName: String; begin Result := 'clangd' end;
class function TPeerSession.LanguageId(const FileName: String): String; begin Result := 'cpp' end;
class function TPythonPeer.ServerName: String; begin Result := 'Pyright' end;
class function TPythonPeer.LanguageId(const FileName: String): String; begin Result := 'python' end;
function TPythonPeer.AnswerScope(const Method: String): String;
begin
  Result := '';
  if Method = OutgoingMethod then Result := 'It always leaves something out.';
end;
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
var T: QWord; Kind: TLspSessionClass;
begin
  Kind := TPeerSession;
  if ExtractFileExt(Name) = '.py' then Kind := TPythonPeer;
  Text.AddOrSetValue(LowerCase(Files + Name), Value);
  Order := Order + [Files + Name];
  Result := Manager.Bind(Files + Name, Files + Copy(Name, 1, Pos('\', Name) - 1), Kind);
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

procedure TBench.Settle(const What: String; Ms: Integer);
var T: QWord; Quiet: Integer;
begin
  T := GetTickCount64 + QWord(Ms);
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
    Check((Length(B.D.Gaps) = 2) and (Pos('two programs', B.D.Gaps[1]) > 0), 'and is named, before the notice that always comes with other files');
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


  // Whether a report leads to a closed file that is not what the server knows.
  function Moved: Boolean;
  var R: TSpiderReport;
  begin
    Result := False;
    for R in B.D.Reports(True) do Result := Result or (R.Outdated and (Pos('closed file has changed', R.Reason) > 0));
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
    // Then another program changes that file. A new analysis gets the old places again.
    Check(not Moved, 'a closed file that is as it was');
    LspFilesChanged(Files + 'one\other.cpp');
    B.Start('one\main.cpp', 5, 6);
    Check(B.Await([asComplete, asIncomplete]) and not Moved, 'an open file is read again');
    LspFilesChanged(Files + 'one\closed.cpp');
    B.Start('one\main.cpp', 5, 6);
    Check(B.Await([asComplete, asIncomplete]) and Moved, 'places in a closed file that has changed are outdated');
    B.Open('one\closed.cpp', '');
    Check(not Moved, 'not once it is open');
    B.Close('one\closed.cpp');
    Check(not Moved, 'nor when it is closed again as it was');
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

  PyPlain =
    'def leaf():'#10 +            // 1
    '    return 1'#10 +
    'def caller():'#10 +          // 3
    '    leaf(); "😀é"; leaf()'#10 + // 4
    '    far(); caller()'#10;     // 5
  PyUses = 'caller caller 5 12'#10'caller leaf 4 20'#10'caller leaf 4 5'#10;

procedure TestText;
var Cpp: Boolean;

  // | marks caller, target and site, in the order of the text: target, caller, site.
  function Refused(const Marked: String): String;
  var Text: String; At: array[0..2] of Integer; I, N: Integer; T: TCText;
  begin
    Text := '';
    N := 0;
    for I := 1 to Length(Marked) do
      if Marked[I] = '|' then begin At[N] := Length(Text) + 1; Inc(N) end else Text := Text + Marked[I];
    Check(N = 3, 'three marks');
    T := TCText.Create(Text, Cpp);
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
  Cpp := False;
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
  Fine('int |f(){} int |g(/* { */) { |f(); }', 'a comment in the head');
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
  Bad('char *s = R"(a)"; int |f(){} int |g(){ |f(); }', 'not understood', 'C has no raw texts');
  Cpp := True;
  Fine('auto s = R"x(" #if )" )x"; int |f(){} int |g(){ |f(); }', 'a raw text');
  Fine('auto s = u8R"(//)"; int |f(){} int |g() const noexcept { |f(); }', 'a raw text with a prefix');
  Fine('int n = 1''000''000; char c = u8''x''; int |f(){} int |g(){ |f(); }', 'long numbers');
  Fine('int n = 1''000; int |f(){} int |g(){ |f(); }', 'a number with one mark');
  Fine('int |f(int a /* {0: no} */ = 1, P p = {}) { return 1; } int |g(){ |f(); }', 'a brace in the head');
  Fine('int |f(){} struct g { |g() : a{1}, b(2), c<int>{3} { |f(); } };', 'values of members');
  Bad('int |f(){} struct g { |g() : a{|f()} { } };', 'in the head', 'in the value of a member');
  Bad('int |f(){} struct g { |g() : a(1), b{2}, c{|f()} { } };', 'in the head', 'in the value of the last one');
  Bad('int |f(){} auto |g() -> Z<int{|f()}> { return {}; }', 'in the head', 'in the type of the result');
  Fine('int |f(){} auto |g() -> Z<Y<int>> { |f(); }', 'a type of the result');
  Fine('int |f(){} // why?? how??'#10'int |g(){ |f(); }', 'two question marks');
  Bad('int |f(){} int a??(2??); int |g(){ |f(); }', 'not understood', 'another spelling of a bracket');
  Fine('int |f(){} int |g(){ |f(); } // x\', 'the last character');
  Fine('int |f(){} struct g { int a, b; |g() : a(1), b{2} { |f(); } };', 'a constructor');
  Bad('int |f(){} int |g(){ return h(R"(|f)"); }', 'in a comment', 'a place in a raw text');
  Bad('int |f(){} int |g(){ |f(); } auto s = R"x( )"; ', 'not understood', 'a raw text without an end');
  Bad('#define X R"(a'#10')"'#10'int |f(){} int |g(){ |f(); }', 'not understood', 'a raw text in a directive');
  Bad('int |f(){} int |g() requires requires { |f(); } { }', 'in the head', 'a condition in the head');
  Bad('int |f(){} int |g() requires B<int{}> { |f(); }', 'in the head', 'another one');
  Bad('int |f(){} struct g { int a; |g() : a(|f()) { } };', 'in the head', 'what a constructor sets first');
end;

procedure TestPythonText;

  // | marks target, caller and site, in the order of the text, and ^ other places that the
  // server has marked.
  function Refused(const Marked: String): String;
  var Text: String; At: array[0..2] of Integer; I, N: Integer; T: TPyText; Marks: TArray<Integer>;
  begin
    Text := '';
    N := 0;
    Marks := nil;
    for I := 1 to Length(Marked) do
      if Marked[I] = '|' then begin
        At[N] := Length(Text) + 1;
        if N <> 1 then Marks := Marks + [At[N]];
        Inc(N);
      end else if Marked[I] = '^' then Marks := Marks + [Length(Text) + 1]
      else Text := Text + Marked[I];
    Check(N = 3, 'three marks');
    T := TPyText.Create(Text);
    N := At[0];
    while Text[N] in ['a'..'z', 'A'..'Z', '_'] do Inc(N);
    try Result := T.Refusal('g', Copy(Text, At[0], N - At[0]), At[1], At[0], At[2], Marks) finally T.Free end;
  end;

  procedure Fine(const Marked, What: String);
  begin
    Check(Refused(Marked) = '', 'not refused: ' + What + ': ' + Refused(Marked));
  end;

  procedure Bad(const Marked, Why, What: String);
  begin
    Check(Pos(Why, Refused(Marked)) > 0, 'refused: ' + What + ': ' + Refused(Marked));
  end;

const
  F = 'def |f():'#10' return 1'#10;
  K = 'class K:'#10' def |f(self): return 1'#10;
begin
  Fine(F + 'def |g():'#10' return |f()', 'plain');
  Fine(#$EF#$BB#$BF + F + 'async def |g(a=1, b="x:y", *, key=lambda x: x) -> "int":'#13#10'  return |f()', 'a long head');
  Fine(F + 'def |g(): return |f() + ^f()', 'one line');
  Fine(F + '# f'#10'"f f"; """ f'#10'"f" """; r"\\"; b"f"'#10'def |g():'#10' return |f()', 'comments and texts');
  Fine(F + 'def |g():'#10' return f"f{{f}} {^f()!r:>{^f()}} {1:#x} {2:%H:%M}" + str(|f())', 'an f-string');
  Fine(F + 'def |g():'#10' return f"{|f()}"', 'in an f-string');
  Fine(F + 'def |g(x):'#10' return x.f() + x . f (1) + |f()', 'methods of the same name');
  Fine(F + 'x = [1,'#10'2]; y = (3 +\'#10'4)'#10'def |g():'#10' return |f()', 'joined lines');
  Fine('@w'#10'def h(): pass'#10 + F + 'def |g():'#10' return |f()', 'another one is decorated');
  Bad(F + 'def |g(x=|f()):'#10' return 1', 'in the head', 'a default value');
  Bad(F + 'def |g() -> |f():'#10' return 1', 'in the head', 'the type of the result');
  Bad(F + 'def |g() -> lambda: |f():'#10' return 1', 'in the head', 'a function in the head');
  Bad(F + 'def |g(self):'#10' return self.|f()', 'at run time', 'a method');
  Fine('class A(B):'#10' x = 1; y = 2'#10' def |f(self): return 1'#10#10' def |g(self, x=1):'#10'  return self.|f() + x.f()', 'a method of the same class');
  Bad('class A:'#10' def |f(self): return 1'#10'class B(A):'#10' def |g(self):'#10'  return self.|f()', 'at run time', 'one of another class');
  Bad('class A:'#10' def |f(self): return 1'#10' def |g(self, x):'#10'  return x.|f()', 'at run time', 'one of another object');
  Bad('class A:'#10' def |f(self): return 1'#10' def |g(self):'#10'  return x.self.|f()', 'at run time', 'one of an attribute');
  Bad('class A:'#10' def |f(self): return 1'#10' def |g(self):'#10'  return self().|f()', 'at run time', 'one of a result');
  Bad('class A:'#10' def |f(self): return 1'#10' @staticmethod'#10' def |g(self):'#10'  return self.|f()', 'at run time', 'a caller without an object');
  Bad('class A:'#10' def |f(self): return 1'#10' if x:'#10'  def |g(self):'#10'   return self.|f()', 'at run time', 'a method under a condition');
  Bad('class A:'#10' def |f(self): return 1'#10' def |g(self):'#10'  return self.|f()'#10'class B(A):'#10' def f(self): return 2', 'something else', 'one that another class overrides');
  Bad('class A:'#10#9'def |f(self): return 1'#10#9'def |g(self):'#10#9#9'return self.|f()', 'at run time', 'tabs');
  Bad('class A:'#10#9' def |f(self): return 1'#10#9' def |g(self):'#10#9#9' return self.|f()', 'at run time', 'tabs and spaces');
  Fine(K + ' def |g(self, o):'#10'  o.x(self, 1); self.y = o'#10'  return self.|f()'#10' def h(self):'#10'  self = 1', 'the object is only used');
  Fine(K + ' def |g(self):'#10'  self.|f()'#10'  return self', 'the object is the result');
  Bad(K + ' def |g(self, o):'#10'  self = o'#10'  return self.|f()', 'another one', 'another object');
  Bad(K + ' def |g(self, o):'#10'  for self in o: self.|f()', 'another one', 'one of many objects');
  Bad(K + ' def |g(self, o):'#10'  return [self.|f() for self in o]', 'another one', 'one in brackets');
  Bad(K + ' def |g(self, o):'#10'  with o as self:'#10'   self.|f()', 'another one', 'one that is opened');
  Bad(K + ' def |g(self, o):'#10'  (self, x) = o'#10'  self.|f()', 'another one', 'one of two');
  Bad(K + ' def |g(self, o):'#10'  match o:'#10'   case P(self): self.|f()', 'another one', 'one that matches');
  Bad(K + ' def |g(x):'#10'  return x.|f()'#10' g = staticmethod(g)', 'another one', 'a method made static later');
  Bad(K + ' import ^f'#10' def |g(self):'#10'  return self.|f()', 'something else', 'an import in the class');
  Bad(K + ' import a, ^f.b'#10' def |g(self):'#10'  return self.|f()', 'something else', 'a part of a package');
  Bad(K + ' match 1:'#10'  case [_, *^f]: pass'#10' def |g(self):'#10'  return self.|f()', 'something else', 'a pattern');
  Fine(F + 'def |g(x):'#10' match x:'#10'  case 1: return |f()'#10'  case 2: return ^f()', 'uses behind patterns');
  Bad('class K:'#10' def |__t(self): return 1'#10' def |g(self): return self.|__t()'#10'K._K__t = 2', 'changes such a name', 'the other name of a private one');
  Bad('def |__t(): return 1'#10'class K:'#10' def |g(self): return |__t()', 'changes such a name', 'a private name in a class');
  Bad('class K:'#10' def |_K__t(self): return 1'#10' def |g(self): return self.|_K__t()', 'changes such a name', 'the long form');
  Fine('class K:'#10' def |__t(self): return 1'#10' def |g(self): return self.|__t()', 'a private one');
  Fine('def |__t__(): return 1'#10'class K:'#10' def |g(self): return |__t__()', 'one with a name of the language');
  Bad(F + 'x = 1 if"{''"else 2; f = 5 #''}"'#10'def |g():'#10' return |f()', 'something else', 'a word before a text');
  Bad(F + 'def |g(self):'#10' return (self. # x'#10' |f())', 'at run time', 'a method in the next line');
  Bad(F + 'def |g(self):'#10' return self.\'#10' |f()', 'at run time', 'one in a joined line');
  Bad(F + 'def |g():'#10' return "|f()"', 'in a comment', 'in a text');
  Bad(F + 'def |g():'#10' pass # |f()', 'in a comment', 'in a comment');
  Bad(F + 'def |g():'#10' return f"{{|f()}}"', 'in a comment', 'braces that compute nothing');
  Bad('@w'#10 + F + 'def |g():'#10' return |f()', 'decorator', 'a decorator');
  Bad('@w(1,'#10' 2) # x'#10#10'async ' + F + 'def |g():'#10' return |f()', 'decorator', 'a decorator with more lines');
  Bad('|f = 1'#10'def |g():'#10' return |f()', 'no plain function', 'no function');
  Bad(F + 'if False:'#10' f = 2'#10'def |g():'#10' return |f()', 'something else', 'a place without a mark');
  Bad(F + 'def h(f): pass'#10'def |g():'#10' return |f()', 'something else', 'a parameter');
  Bad(F + 'me.f = 2'#10'def |g():'#10' return |f()', 'something else', 'an attribute that is set');
  Bad(F + 'del me.f'#10'(1)'#10'def |g():'#10' return |f()', 'something else', 'a bracket in the next line');
  Bad(F + 'x = f"{f}"'#10'def |g():'#10' return |f()', 'something else', 'one that an f-string computes');
  Bad(F + 'from x import *'#10'def |g():'#10' return |f()', 'import *', 'all names of another file');
  Bad(F + 'globals()["f"] = 2'#10'def |g():'#10' return |f()', 'globals', 'the table of the names');
  Bad(F + 'exec("f = 2")'#10'def |g():'#10' return |f()', 'exec', 'code in a text');
  Bad(F + 'ｆ = 2'#10'def |g():'#10' return |f()', 'not understood', 'another spelling');
  Bad(F + 'x = "'#10'def |g():'#10' return |f()', 'not understood', 'a text without an end');
  Bad(F + 'x = """'#10'def |g():'#10' return |f()', 'not understood', 'a long one');
  Bad(F + 'x = (1'#10'def |g():'#10' return |f()', 'not understood', 'a bracket without an end');
  Bad(F + 'x = 1 \ '#10'def |g():'#10' return |f()', 'not understood', 'a backslash that joins nothing');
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

  // Whether the server got the file again.
  procedure Renewed(const What: String; Times: Integer; const Wanted: String = Uses_);
  var Before: Integer;
  begin
    Before := Asked('textDocument/didClose');
    Ask(What, Wanted);
    Check(Asked('textDocument/didClose') - Before = Times, Format('%s: given again %d times', [What, Asked('textDocument/didClose') - Before]));
  end;

  // Another file changes each time that this one was given again.
  procedure Restless;
  var T: QWord; Before, I: Integer;
  begin
    LspFilesChanged(Files + 'one\conf.tbl');
    Before := Asked('textDocument/didClose');
    B.Start('one\use.c', 4, 6);
    for I := 1 to AnalysisRenewals do begin
      T := GetTickCount64 + 20000;
      while (Asked('textDocument/didClose') - Before < I) and (GetTickCount64 < T) do B.Tick;
      Check(Asked('textDocument/didClose') - Before = I, 'given again');
      LspFilesChanged(Files + 'one\conf.tbl');
    end;
    Check(B.Await([asComplete, asIncomplete]), 'it ends');
    Check(Asked('textDocument/didClose') - Before = AnalysisRenewals, 'not given again without an end');
    Check(B.Validated = '', 'nothing from before a change');
    Check(Pos('since the language server read use.c', String.Join(' ', B.D.Gaps)) > 0, 'and says so: ' + String.Join(' ', B.D.Gaps));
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
    Check(Pos('two programs', String.Join(' ', B.D.Gaps)) > 0, 'far is in another file, which clangd may confuse');
    for Why in B.D.Gaps do Check(Copy(Why, Length(Why) - 1, 2) <> ': ', 'withdrawn with a reason: ' + Why);
    B.Unsaved := '';
    Ask('saved again', Uses_);
    // The disk. The server does not say when it has read it.
    LspFilesChanged(Files + 'one\use.c');
    Renewed('the file itself was saved', 0);
    LspFilesChanged(Files + 'one\conf.tbl');
    Renewed('another file was saved', 1);
    Renewed('and nothing since', 0);
    LspFilesChanged(Files + 'one\conf.tbl');
    LspFilesChanged(Files + 'one\use.c');
    Renewed('then the file itself', 1);
    LspFilesChanged;
    Renewed('any file may have changed', 1);
    LspChangesTaken;
    Renewed('only files that no server includes', 0);
    LspFilesChanged(Files + 'one\conf.tbl');
    B.Unsaved := 'api.h';
    Renewed('it would not help', 0, '');
    B.Unsaved := '';
    Restless;
    Ask('quiet again', Uses_);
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
    // C++ has a third witness.
    B.Open('one\use.cpp', StringReplace(StringReplace(Plain, 'leaf', 'twig', [rfReplaceAll]), 'caller', 'user', [rfReplaceAll]));
    Ask('C++', 'user twig 6 21'#10'user twig 6 3'#10'user user 7 10'#10, 'one\use.cpp');
    Command(SyntaxMethod + '|dependent');
    Ask('a name that only a template settles', '', 'one\use.cpp');
    Command(SyntaxMethod + '|error');
    Ask('no syntax tree', '', 'one\use.cpp');
    Command('');
    Check(Pos('did not answer', String.Join(' ', B.D.Gaps)) > 0, 'and says so');
  finally B.Free end;
end;

procedure TestPython;
var B: TBench;

  procedure Ask(const What, Wanted: String; const Words: String = '');
  begin
    Command(Words);
    B.Start('one\use.py', 3, 6);
    Check(B.Await([asComplete, asIncomplete]), What + ' ends');
    Check(B.Validated = Wanted, What + ': '#10 + B.Validated + String.Join(#10, B.D.Gaps));
    Command('');
  end;

begin
  B := TBench.Create(False);
  try
    B.Open('one\use.py', PyPlain);
    B.Open('one\far.py', 'def far():'#10'    return 1'#10);
    B.D.OnUnsaved := B.IsUnsaved;
    Ask('plain', PyUses);
    // No other file has a say in this.
    LspFilesChanged(Files + 'one\far.py');
    B.Unsaved := 'far.py';
    Ask('another file has changed', PyUses);
    Ask('a mark that binds the name', '', MarksMethod + '|bound');
    Check(Pos('bound again', String.Join(' ', B.D.Gaps)) > 0, 'and says so');
    Ask('a place without a mark', '', MarksMethod + '|unmarked');
    Ask('no marks', '', MarksMethod + '|error');
    Ask('marks that cannot be read', '', MarksMethod + '|broken');
    Ask('two definitions', '', DefinitionMethod + '|twice');
    Ask('the target is there twice', '', PrepareMethod + '|twice');
    Ask('calls that are not whole', '', OutgoingMethod + '|outside');
    Ask('and well again', PyUses);
    B.Edit('one\use.py', 'def leaf():'#10'    return 1'#10'def caller():'#10'    def other():'#10'        leaf()'#10'    leaf()'#10);
    Ask('the outline does not have the inner function', '');
    B.Edit('one\use.py', PyPlain);
    Ask('plain again', PyUses);
  finally B.Free end;
end;

// What the views need: results of several analyses, and symbols that are found again.
procedure TestKept;
var B: TBench; F, Caller, Leaf: TSpiderFocus; Why: String; S: TSpiderSketch; R: TArray<TSpiderReport>; Row: TSpiderReport;
  Filter: TReportFilter; Left, I, Proven, Old: Integer;

  procedure Go(const Focus: TSpiderFocus; const What: String);
  begin
    Why := B.D.AnalyzeAt(Focus);
    Check(Why = '', What + ' starts: ' + Why);
    Check(B.Await([asComplete, asIncomplete]), What + ' ends');
  end;

  procedure Count;
  var W: TWebSketch;
  begin
    S := B.D.Sketch;
    Proven := 0;
    Old := 0;
    for W in S.Facts do begin Inc(Proven, Ord(W.Proven and not W.Outdated)); Inc(Old, Ord(W.Outdated)) end;
  end;

const Second = 'taker bud 6 20'#10'taker bud 6 3'#10'taker taker 7 10'#10;
begin
  B := TBench.Create(False);
  try
    B.Open('one\use.c', Plain);
    B.Open('one\second.c', StringReplace(StringReplace(Plain, 'leaf', 'bud', [rfReplaceAll]), 'caller', 'taker', [rfReplaceAll]));
    B.Open('one\api.h', ''#10);
    B.D.OnUnsaved := B.IsUnsaved;
    B.Settle('the outlines');
    Check(not B.D.SubjectFocus(F), 'no subject yet');
    B.Start('one\use.c', 4, 6);
    Check(B.Await([asComplete, asIncomplete]) and (B.Validated = Uses_), 'the first one: '#10 + B.Validated);
    Check(B.D.SubjectFocus(Caller) and (Caller.Name = 'caller') and Caller.Alone, 'its subject');
    // At a use, the subject is what is used.
    B.Start('one\use.c', 6, 4);
    Check(B.Await([asComplete, asIncomplete]) and B.D.SubjectFocus(Leaf) and (Leaf.Plain = 'leaf'), 'the definition: ' + Leaf.Name);
    Go(Caller, 'the caller again');
    Check(Pos(Uses_, B.Validated) > 0, 'its uses: '#10 + B.Validated);
    F := B.D.FocusOn(Files + 'one\second.c', 'taker', 'taker', nkCallable, 3, 4);
    Go(F, 'one of another file');
    Check(B.Validated = Uses_ + Second, 'both stay: '#10 + B.Validated);
    Count;
    Check((Proven = 6) and (Old = 0), Format('the copy has them: %d, %d', [Proven, Old]));
    Check((Length(S.Outlines) = 3) and (S.Files = 3), 'and the outlines');
    Check(MatchText(Caller.Key, S.Asked) and MatchText(F.Key, S.Asked), 'and what was asked');
    // Only what the user points at.
    Filter := Default(TReportFilter);
    Filter.Source := F.Key;
    Filter.Either := True;
    R := B.D.Reports(Filter, 1000, Left);
    Check(R <> nil, 'reports of one symbol');
    for Row in R do Check((Row.Source = 'taker') or (Row.Target = 'taker'), 'and of no other: ' + Row.Source + ' ' + Row.Target);
    Filter.Either := False;
    Filter.Target := PlaceKey(F.Path, 0, 4, 'bud');
    R := B.D.Reports(Filter, 1000, Left);
    Check(R <> nil, 'reports of one relationship');
    for Row in R do Check((Row.Source = 'taker') and (Row.Target = 'bud'), 'from one to the other');
    R := B.D.Reports(Filter, 1, Left);
    Check((Length(R) = 1) and (Left > 0), 'and says how many are left');
    Filter.Source := FileKey(F.Path);
    Filter.Target := FileKey(Caller.Path);
    Check(B.D.Reports(Filter, 1000, Left) = nil, 'nothing between the files');
    // The same one again replaces its uses, and a refusal takes them back.
    Go(F, 'again');
    Check(B.Validated = Uses_ + Second, 'no more and no less: '#10 + B.Validated);
    Command(DefinitionMethod + '|twice');
    Go(F, 'refused');
    Check(B.Validated = Uses_, 'only its own are taken back: '#10 + B.Validated);
    Command('');
    Go(F, 'and back');
    Go(Caller, 'the first is kept');
    Check(B.Validated = Uses_ + Second, 'both again: '#10 + B.Validated);
    // A file gets unsaved, without an edit that a server knows of.
    B.Unsaved := 'api.h';
    B.Run(600);
    Check(B.Validated = '', 'kept ones are withdrawn, too: '#10 + B.Validated);
    Check(not B.D.WasAsked(Caller) and not B.D.WasAsked(F), 'and can be asked about again');
    B.Unsaved := '';
    Go(Caller, 'saved');
    Go(F, 'the other one');
    Check(B.Validated = Uses_ + Second, 'both after saving: '#10 + B.Validated);
    // The command of the menu forgets the earlier ones.
    B.Start('one\second.c', 4, 6);
    Check(B.Await([asComplete, asIncomplete]) and (B.Validated = Second), 'only the last: '#10 + B.Validated);
    Check(not B.D.WasAsked(Caller) and B.D.WasAsked(F), 'the others can be asked about again');
    Go(Caller, 'both once more');
    Check(B.Validated = Uses_ + Second, 'both once more: '#10 + B.Validated);
    // An edit ends everything, and the symbol is found where it is now.
    B.Edit('one\use.c', '// moved'#10 + Plain);
    B.Tick;
    Check(B.Validated = '', 'outdated at once');
    Check(B.D.AnalyzeAt(Caller) <> '', 'an old place is not asked about');
    Leaf := Caller;
    Check(B.D.FindFocus(Leaf) = fsWaiting, 'the outline comes first');
    B.Settle('the new outline');
    Check((B.D.FindFocus(Leaf) = fsCurrent) and (Leaf.Line = Caller.Line + 1), 'found one line below');
    Count;
    Check((Proven = 0) and (Old > 0) and (S.Asked = nil), 'the copy says that all is outdated');
    Go(Leaf, 'at its new place');
    Check(B.Validated = 'caller caller 8 10'#10'caller leaf 7 21'#10'caller leaf 7 3'#10, 'only from the new text: '#10 + B.Validated);
    B.Edit('one\use.c', StringReplace(Plain, 'caller', 'renamed', [rfReplaceAll]));
    B.Settle('renamed');
    Check(B.D.FindFocus(Leaf) = fsLost, 'a renamed symbol is not found');
    B.Edit('one\use.c', Plain + 'int caller()'#10'{'#10'}'#10);
    B.Settle('twice');
    F := Caller;
    Check(B.D.FindFocus(F) = fsLost, 'two of one name are not told apart');
    F := B.D.FocusOn(Files + 'one\closed.c', 'x', 'x', nkCallable, 1, 1);
    Check(Pos('not open', B.D.AnalyzeAt(F)) > 0, 'nor is a closed file asked about');
    F.Kind := nkFile;
    Check(B.D.AnalyzeAt(F) <> '', 'nor a file');
    for I := 1 to 3 do begin
      B.D.AnalyzeAt(B.D.FocusOn(Files + 'one\second.c', 'taker', 'taker', nkCallable, 3, 4));
      B.Run(30);
    end;
    B.D.Cancel;
    Check(B.D.State in [asCancelled, asComplete, asIncomplete], 'cancelled');
    // A closed file has its places, unless its text was another one in between.
    B.Settle('before closing');
    F := B.D.FocusOn(Files + 'one\second.c', 'taker', 'taker', nkCallable, 3, 4);
    Leaf := F;
    B.Close('one\second.c');
    B.Tick; // with an edit in the same moment nobody knows which file has changed
    B.Edit('one\use.c', Plain);
    B.Settle('closed');
    Check(B.D.FindFocus(Leaf) = fsCurrent, 'closed without a change');
    B.Open('one\second.c', StringReplace(StringReplace(Plain, 'leaf', 'bud', [rfReplaceAll]), 'caller', 'taker', [rfReplaceAll]));
    B.Settle('open again');
    Leaf := B.D.FocusOn(Files + 'one\second.c', 'taker', 'taker', nkCallable, 3, 4);
    B.Edit('one\second.c', '// moved'#10 + StringReplace(Plain, 'caller', 'taker', [rfReplaceAll]));
    B.Close('one\second.c');
    B.Settle('changed and closed');
    Check(B.D.FindFocus(Leaf) = fsLost, 'a place of another text is not taken');
    // Nobody asks for the outline of a large file by himself, so nothing may wait for it.
    Leaf := B.D.FocusOn(Files + 'one\use.c', 'caller', 'caller', nkCallable, 3, 4);
    B.Edit('one\use.c', Plain + '// ' + StringOfChar('x', 300000) + #10);
    B.Run(3000);
    Check(B.D.FindFocus(Leaf) = fsUnread, 'the outline of a large file does not come');
  finally B.Free end;
end;

type
  // Relationships by hand: a file is 'x.c', a symbol 'x.c:name'.
  TDraft = class
    S: TSpiderSketch;
    Names: TStringList;
    Stop: Integer; // cancels after so many looks
    constructor Create;
    destructor Destroy; override;
    function Node(const Name: String; Open: Boolean = True; Known: Boolean = True): Integer;
    procedure Link(const Source, Target: String; Proven: Boolean = False; Site: Integer = 0; Old: Boolean = False);
    function Focus(const Name: String): TSpiderFocus;
    function Cancelled: Boolean;
    function View(const Q: TExploreQuery): TExploreView;
  end;

constructor TDraft.Create;
begin
  Names := TStringList.Create;
  Names.CaseSensitive := True;
  S.Epoch := 1;
end;

destructor TDraft.Destroy;
begin
  Names.Free;
end;

function TDraft.Cancelled: Boolean;
begin
  Dec(Stop);
  Result := Stop = 0;
end;

function TDraft.Node(const Name: String; Open, Known: Boolean): Integer;
var P, I, At: Integer; O: TSketchOutline; Y: TOutlineSymbol;
begin
  Result := Names.IndexOf(Name);
  if Result >= 0 then Exit;
  Result := Names.Add(Name);
  SetLength(S.Nodes, Result + 1);
  P := Pos(':', Name);
  S.Nodes[Result] := Default(TSketchNode);
  with S.Nodes[Result] do begin
    Root := 'r';
    Config := 'c';
    Kind := nkFile;
  end;
  S.Nodes[Result].Path := 'C:\p\' + Copy(Name + ':', 1, Pos(':', Name + ':') - 1);
  S.Nodes[Result].Name := ExtractFileName(S.Nodes[Result].Path);
  S.Nodes[Result].Open := Open;
  if P = 0 then Exit;
  S.Nodes[Result].Name := Copy(Name, P + 1, MaxInt);
  S.Nodes[Result].Plain := S.Nodes[Result].Name;
  S.Nodes[Result].Kind := nkCallable;
  S.Nodes[Result].Line := Result * 10;
  S.Nodes[Result].Column := 4;
  if not Open then Exit;
  At := -1;
  for I := 0 to High(S.Outlines) do if S.Outlines[I].Path = S.Nodes[Result].Path then At := I;
  if At < 0 then begin
    O := Default(TSketchOutline);
    O.Root := 'r';
    O.Config := 'c';
    O.Path := S.Nodes[Result].Path;
    At := Length(S.Outlines);
    S.Outlines := S.Outlines + [O];
    Inc(S.Files);
  end;
  if not Known then Exit;
  Y := Default(TOutlineSymbol);
  Y.Name := S.Nodes[Result].Name;
  Y.Plain := Y.Name;
  Y.Qualified := Y.Name;
  Y.Kind := nkCallable;
  Y.Line := Result * 10;
  Y.NameLine := Y.Line;
  Y.NameColumn := 4;
  S.Outlines[At].Symbols := S.Outlines[At].Symbols + [Y];
end;

procedure TDraft.Link(const Source, Target: String; Proven: Boolean; Site: Integer; Old: Boolean);
var W: TWebSketch;
begin
  W := Default(TWebSketch);
  W.Src := Node(Source);
  W.Dst := Node(Target);
  W.Kind := wrReferences;
  W.First := Site;
  if Site = 0 then W.First := 1000 + 10 * Length(S.Facts);
  W.Limit := W.First + 1;
  W.Support := wsReport;
  W.SiteState := wfUnknown;
  if S.Nodes[W.Src].Open then W.SiteState := wfMatched;
  W.TargetState := wfUnknown;
  if S.Nodes[W.Dst].Open then W.TargetState := wfMatched;
  W.Applies := waApplicable;
  if Proven then begin
    W.Support := wsProof;
    W.InputState := wfMatched;
    W.IndexState := wfMatched;
    W.Proven := True;
  end;
  W.Outdated := Old;
  S.Facts := S.Facts + [W];
end;

function TDraft.Focus(const Name: String): TSpiderFocus;
var N: TSketchNode;
begin
  N := S.Nodes[Node(Name)];
  Result := Default(TSpiderFocus);
  Result.Path := N.Path;
  Result.Name := N.Name;
  Result.Plain := N.Plain;
  Result.Kind := N.Kind;
  Result.Line := N.Line;
  Result.Column := N.Column;
  Result.Epoch := 1;
end;

function TDraft.View(const Q: TExploreQuery): TExploreView;
begin
  Result := BuildView(S, Q, Cancelled);
end;

// The shown names by column, then the links with v, r, a or o for the style.
function Picture(V: TExploreView): String;
const Marks: array[TSpiderLinkStyle] of Char = ('v', 'r', 'a', 'o');
var S: TStringList; I: Integer; L: TSpiderLink;
begin
  S := TStringList.Create;
  try
    S.UseLocale := False;
    S.CaseSensitive := True;
    S.Sorted := True;
    S.Delimiter := ' ';
    for I := 0 to High(V.Nodes) do S.Add(IntToStr(V.Layers[I]) + V.Focuses[I].Name);
    Result := S.DelimitedText + ' |';
    S.Clear;
    for L in V.Links do S.Add(V.Focuses[L.Source].Name + Marks[L.Style] + V.Focuses[L.Target].Name);
    Result := TrimRight(Result + ' ' + S.DelimitedText);
  finally S.Free end;
end;

// What no view may ever do.
procedure WellFormed(V: TExploreView);
var L: TSpiderLink; I, K: Integer;
begin
  Check((Length(V.Nodes) <= SpiderSceneLimit) and (Length(V.Links) <= SpiderLinkLimit), 'the view has a limit');
  Check((Length(V.Focuses) = Length(V.Nodes)) and (Length(V.Details) = Length(V.Nodes)) and (Length(V.Layers) = Length(V.Nodes)), 'all of one length');
  Check(V.Center < Length(V.Nodes), 'the centre is a node');
  for L in V.Links do
    Check((L.Source >= 0) and (L.Source < Length(V.Nodes)) and (L.Target >= 0) and (L.Target < Length(V.Nodes)) and (L.Title <> ''), 'a link has two ends and words');
  if Length(V.Nodes) <= 100 then
    for I := 0 to High(V.Nodes) do
      for K := I + 1 to High(V.Nodes) do
        Check((V.Nodes[I].Bounds.Left <> V.Nodes[K].Bounds.Left) or (Abs(V.Nodes[I].Bounds.Top - V.Nodes[K].Bounds.Top) >= 32), 'no two nodes in one place');
end;

procedure TestViews;
var D, E: TDraft; Q, P: TExploreQuery; V, M: TExploreView; Print: QWord; I, K: Integer; T: QWord; F: TWebSketch; L: TFileLink;

  procedure Shows(const What, Wanted: String; const Words: String = '');
  var W, Got: String;
  begin
    V.Free;
    V := nil;
    V := D.View(Q);
    Check(V <> nil, What + ' is there');
    WellFormed(V);
    Got := Picture(V);
    if Wanted <> '*' then Check(Got = Wanted, What + ': ' + Got + ' / ' + V.Summary);
    for W in Words.Split([';']) do if W <> '' then Check(Pos(W, V.Summary) > 0, What + ' says ' + W + ': ' + V.Summary);
  end;

begin
  D := TDraft.Create;
  V := nil;
  try
    D.Link('a.c:top', 'a.c:mid', True);
    D.Link('a.c:mid', 'a.c:low', True);
    D.Link('b.c:far', 'a.c:mid');
    D.Link('a.c:low', 'a.c:mid', True); // a cycle
    D.Node('z.c:shut', False);
    D.Link('z.c:shut', 'a.c:mid');
    D.Link('a.c:top', 'z.c:shut');
    D.Link('b.c:old', 'a.c:mid', False, 0, True);
    // Two reports of one place that name different symbols.
    D.Link('a.c:mid', 'b.c:one', False, 500);
    D.Link('a.c:mid', 'b.c:two', False, 500);
    D.Link('b.c:one', 'b.c:end', True);
    D.Node('b.c:gone', True, False);
    D.Link('b.c:end', 'b.c:gone');
    D.Link('b.c:gone', 'b.c:last', True);

    Q := ExploreQuery(emExplore);
    Shows('nothing chosen', ' |', 'Choose a symbol');
    Q.Center := D.Focus('a.c:mid');
    Shows('around a symbol', '-1far -1low -1old -1shut -1top 0mid 1one 1two |' +
      ' farrmid lowvmid midaone midatwo midvlow oldomid shutamid topashut topvmid', 'Around mid. Used by: 2 validated, 1 reported, 1 not followed, 1 outdated. Uses: 1 validated, 2 not followed.;not fully asked');
    Print := V.Print;
    Check(V.Focuses[V.Center].Name = 'mid', 'the centre');
    Check(Copy(V.Nodes[V.Center].Title, 1, 5) = '+ mid', 'the user can ask about it');
    Shows('again', '*');
    Check(V.Print = Print, 'the same picture');
    // The order in which the answers came must not change anything.
    for I := 0 to High(D.S.Facts) div 2 do begin
      K := High(D.S.Facts) - I;
      F := D.S.Facts[I]; D.S.Facts[I] := D.S.Facts[K]; D.S.Facts[K] := F;
    end;
    Shows('in another order', '*');
    Check(V.Print = Print, 'the same picture from another order');
    Q.Reports := False;
    Shows('only validated ones', '-1low -1top 0mid | lowvmid midvlow topvmid', '1 unverified relationship was left out;not followed;outdated');
    Q.Reports := True;
    Q.InDepth := 0;
    Q.OutDepth := 0;
    Shows('no depth', '0mid |');
    Q.InDepth := 2;
    Q.Center := D.Focus('a.c:low');
    Shows('two steps up', '-1mid -2far -2top 0low | farrmid lowvmid midvlow topvmid');
    Q.InDepth := 0;
    Q.Expanded := [D.Focus('a.c:mid')];
    Shows('expanded what is not shown', '0low |');
    Q.InDepth := 1;
    Shows('expanded', '-1mid -2far -2old -2shut -2top 0low 0one 0two | farrmid lowvmid midaone midatwo midvlow oldomid shutamid topashut topvmid');
    Q := ExploreQuery(emExplore);
    Q.OutDepth := 6;
    Q.Center := D.Focus('b.c:one');
    Shows('not through what the outline does not have', '-1mid 0one 1end | midaone onevend');
    for I := 0 to High(V.Nodes) do
      if V.Focuses[I].Name = 'end' then Check(Pos('Uses: 1 not followed', V.Details[I]) > 0, 'but it says so: ' + V.Details[I]);
    D.S.Asked := [Q.Center.Key];
    D.S.AskedGaps := [2];
    Shows('asked', '*', '2 questions have no full answer');
    Check(Copy(V.Nodes[V.Center].Title, 1, 1) <> '+', 'it was asked about');
    Q.Center := D.Focus('b.c:one');
    Q.Center.Kind := nkFile;
    Shows('a file', '*', 'b.c: 6 symbols');
    D.S.Asked := nil;
    D.S.AskedGaps := nil;

    Q := ExploreQuery(emTrace);
    Shows('no ends', ' |', 'Trace from here');
    Q.Start := D.Focus('a.c:top');
    Shows('one end', '0top |', 'Trace to here');
    Q.Finish := D.Focus('a.c:low');
    Shows('a route', '0top 1mid 2low | midvlow topvmid', 'Validated route of 2 steps: top → mid → low;ever runs this way is not known');
    Check(V.Found, 'found');
    Q.Direction := wdReverse;
    Shows('against the uses', '*', 'No route from top to low;does not show that there is none');
    Check(not V.Found and (V.Frontier <> nil), 'not found, and what to ask');
    Print := V.Print;
    Q.Direction := wdForward;
    Shows('and along them', '*', 'Validated route');
    Check(V.Print <> Print, 'other words are another picture');
    Q.Direction := wdReverse;
    Q.Start := D.Focus('a.c:low');
    Q.Finish := D.Focus('a.c:top');
    Shows('backwards', '0low 1mid 2top | midvlow topvmid', 'low ← mid ← top');
    Q.Direction := wdForward;
    Q.Start := D.Focus('b.c:far');
    Q.Finish := D.Focus('a.c:low');
    Shows('only through a report', '*', 'No route from far to low;1 unverified relationship was left out');
    Q.Reports := True;
    Shows('with reports', '0far 1mid 2low | farrmid midvlow', 'Possible route through unverified reports of 2 steps');
    Check(V.Links[0].Style <> V.Links[1].Style, 'one of them is validated');
    Q.Start := D.Focus('a.c:top');
    Q.Finish := D.Focus('b.c:end');
    Shows('not through reports that contradict each other', '*', 'No route from top to end;not followed');
    Q.Start := D.Focus('b.c:far');
    Q.Finish := D.Focus('a.c:top');
    Shows('no way back', '*', 'No route from far to top');
    Q.Direction := wdConnection;
    Shows('a connection', '0far 1mid 2top | farrmid topvmid', 'far → mid ← top;no dependency');
    Q.Finish := Q.Start;
    Shows('both ends the same', '0far |', 'nothing to walk');

    Q := ExploreQuery(emImpact);
    Shows('no symbol', ' |', 'Choose a symbol');
    Q.Center := D.Focus('a.c:low');
    Shows('who depends on it', '-1mid -2top 0low | lowvmid midvlow topvmid',
      '1 direct, 1 indirect in 1 file (a.c);1 unverified relationship was left out;does not make a change safe;never asked about');
    Check((V.Direct = 1) and (V.Indirect = 1), 'counted');
    K := 0;
    for I := 0 to High(V.Frontier) do Inc(K, Ord(V.Frontier[I].Name = 'far'));
    Check(K = 1, 'who has only reported to use it can be asked about');
    Q.Reports := True;
    Shows('with reports, too', '-1mid -2far -2shut -2top 0low | farrmid lowvmid midvlow shutamid topashut topvmid',
      '1 direct, 2 indirect in 2 files;1 more use is shown but not counted');
    Q.ImpactDepth := 1;
    Shows('one step', '-1mid 0low | lowvmid midvlow', 'beyond the chosen depth');
    Q.Center := D.Focus('b.c:far');
    Shows('nobody', '0far |', '0 direct, 0 indirect;does not make a change safe');

    Q.Center := D.Focus('z.c:shut');
    Shows('in a closed file', '*', '1 symbol is in a file that is not open');
    Q.Center := D.Focus('a.c:low');
    D.S.Asked := [Q.Center.Key];
    D.S.AskedGaps := [1];
    Shows('without all answers', '*', 'For 1 symbol some questions have no full answer');
    D.S.Asked := nil;
    D.S.AskedGaps := nil;

    // The report of a validated use at the same place, and one more place.
    E := TDraft.Create;
    try
      E.Link('p.c:user', 'p.c:used', True, 700);
      E.Link('p.c:user', 'p.c:used', False, 700);
      E.Link('p.c:user', 'p.c:used', False, 800);
      E.Link('p.c:user', 'p.c:used', False, 900, True);
      E.Link('p.c:user', 'p.c:user', True, 950);
      P := ExploreQuery(emMap);
      M := E.View(P);
      try
        Check((Length(M.FileLinks) = 1) and (M.FileLinks[0].Sites[slValidated] = 2) and (M.FileLinks[0].Sites[slReported] = 1) and
          (M.FileLinks[0].Sites[slOutdated] = 1) and (M.FileLinks[0].Sites[slApart] = 0), 'every place counts once');
      finally M.Free end;
      P := ExploreQuery(emExplore);
      P.Center := E.Focus('p.c:user');
      M := E.View(P);
      try Check(Pos('Used by: none known. Uses: 1 validated. It also uses itself.', M.Summary) > 0, 'itself is nobody else: ' + M.Summary)
      finally M.Free end;
      // More users than fit, of which the last ones are shown as used.
      for I := 1 to 20 do begin
        E.Link('p.c:n' + IntToStr(I), 'p.c:used', True);
        E.Link('p.c:used', 'p.c:n' + IntToStr(I), True);
      end;
      P.Center := E.Focus('p.c:used');
      M := E.View(P);
      try Check(Length(M.Nodes) + M.Omitted = 22, Format('nobody is left out twice: %d, %d', [Length(M.Nodes), M.Omitted]))
      finally M.Free end;
    finally E.Free end;

    Q := ExploreQuery(emMap);
    Shows('the files', ' |', 'Relationships found in 2 of 2 open files');
    K := 0;
    for L in V.FileLinks do Inc(K, L.Total);
    Check(K = Length(D.S.Facts), 'every place is counted: ' + IntToStr(K));
    for L in V.FileLinks do
      if (ExtractFileName(L.Source) = 'z.c') then Check((L.Best = slApart) and (ExtractFileName(L.Target) = 'a.c'), 'a closed file');

    // Cancelled at any time, there is no view.
    D.Stop := 1;
    V.Free;
    V := D.View(Q);
    Check(V = nil, 'cancelled');

    // Much more than anybody can look at.
    for I := 1 to 3000 do begin
      D.Link('h.c:u' + IntToStr(I), 'h.c:hub', I mod 3 = 0);
      D.Link('h.c:v' + IntToStr(I mod 97), 'h.c:u' + IntToStr(I));
    end;
    Q := ExploreQuery(emExplore);
    Q.Center := D.Focus('h.c:hub');
    Q.InDepth := 6;
    T := GetTickCount64;
    Shows('a hub', '*', 'more symbols are not shown');
    WriteLn('views: ', Length(D.S.Facts), ' relationships, ', GetTickCount64 - T, ' ms');
    Check((Length(V.Nodes) <= ViewNodes) and (V.Omitted > 1000), 'a few of many');
    Check(V.Links[0].Style = slValidated, 'the best ones first');
    Q.More := True;
    T := GetTickCount64;
    Shows('more of it', '*');
    WriteLn('expanded view: ', Length(V.Nodes), ' nodes, ', Length(V.Links), ' links, ', V.Accounted,
      ' bytes, ', GetTickCount64 - T, ' ms');
    Check((V.Accounted > 0) and (V.Accounted <= ViewStore), 'large view within the presentation budget');
    Check((Length(V.Nodes) > ViewHub * 2) and (Length(V.Nodes) <= ViewNodesMore), 'more of many');
    Q.Mode := emImpact;
    Q.Reports := True;
    Q.ImpactDepth := 6;
    Shows('all that depends on it', '*', 'Potential dependents of hub');
    Q := ExploreQuery(emExplore);
    Q.Center := D.Focus('h.c:hub');
    Q.Center.Kind := nkFile;
    Shows('its file', '*', 'h.c: ');
    for I := 1 to 12 do begin
      D.Stop := I * 7;
      V.Free;
      V := D.View(Q);
      Check(V = nil, 'cancelled in the middle');
    end;
  finally V.Free; D.Free end;
end;

// What the largest views really take, against what they are charged for. The heap of this
// thread stands for that of the worker.
procedure TestMemory;
var D: TDraft; Q: TExploreQuery; V: TExploreView; I: Integer; Mode: TExploreMode; Before, After: TFPCHeapStatus; Path: String; Peak: PtrUInt;
begin
  Path := StringOfChar('p', 90) + '.cpp:' + StringOfChar('n', 60);
  D := TDraft.Create;
  V := nil;
  try
    Before := GetFPCHeapStatus;
    for I := 1 to SketchFacts div 2 do begin
      D.Link(Path + IntToStr(I), Path + 'hub', I mod 3 = 0);
      D.Link(Path + 'v' + IntToStr(I mod 97), Path + IntToStr(I));
    end;
    After := GetFPCHeapStatus;
    WriteLn(Format('memory: a sketch of %d relationships and %d symbols takes %d KB', [Length(D.S.Facts), Length(D.S.Nodes), (After.CurrHeapUsed - Before.CurrHeapUsed) div 1024]));
    for Mode := High(TExploreMode) downto Low(TExploreMode) do begin
      Q := ExploreQuery(Mode);
      Q.Center := D.Focus(Path + 'hub');
      Q.Start := D.Focus(Path + 'v1');
      Q.Finish := Q.Center;
      Q.InDepth := 6;
      Q.ImpactDepth := 6;
      Q.Reports := True;
      Q.More := True;
      Before := GetFPCHeapStatus;
      V := D.View(Q);
      After := GetFPCHeapStatus;
      Check(V <> nil, 'the view is there');
      // The highest use so far. It counts what was there before, so the first one is exact.
      Peak := After.MaxHeapUsed - Before.CurrHeapUsed;
      WriteLn(Format('memory: view %d keeps %d KB, is charged %d KB, and its making took up to %d KB', [Ord(Mode),
        (After.CurrHeapUsed - Before.CurrHeapUsed) div 1024, V.Accounted div 1024, Peak div 1024]));
      Check(After.CurrHeapUsed - Before.CurrHeapUsed <= V.Accounted + 4096, 'no view takes more than it is charged for');
      Check(Peak < 4 * ViewStore, 'what its making takes is bounded, too');
      FreeAndNil(V);
      Check(GetFPCHeapStatus.CurrHeapUsed <= Before.CurrHeapUsed + 4096, 'and all of it is given back');
    end;
  finally V.Free; D.Free end;
end;

procedure TestIncludes;
const Source = '#include "api.h"'#10'#include "api.h"'#10'#include <api.h>'#10 +
    '#if FLAG'#10'#include "api.h"'#10'#include MACRO'#10'#endif'#10'#include "lost.h"'#10'#include <math.h>'#10'#include "API.h"'#10;
var B: TBench; Q: TExploreQuery; V: TExploreView; R: TSpiderReport; Valid, Reports: Integer; G: String;
  MainFile, Base: TSpiderFocus; T: TCText;
  procedure Count;
  begin
    Valid := 0;
    Reports := 0;
    for R in B.D.Reports(False, 100) do
      if (R.Relation = wrIncludes) and not R.Outdated then begin
        Inc(Reports);
        if R.Validated then begin
          Inc(Valid);
          Check((R.Line = 1) and (R.Column = 10), 'only the unambiguous literal is validated');
        end;
      end;
  end;
begin
  T := TCText.Create('/*'#10'#include "lie.h"'#10'*/'#10'R"('#10'#include "lie.h"'#10')"'#10 +
    StringOfChar(' ', 10) + '#include "ok.h"', True, True);
  try Check((Length(T.Includes) = 1) and (T.Includes[0].Literal = '"ok.h"'), 'comments and raw strings are ignored')
  finally T.Free end;
  T := TCText.Create(StringOfChar(' ', 80) + StringOfChar(#10, 30) +
    DupeString('#include "api.h"'#10, IncludeLimit + 1), True, True);
  try Check((Length(T.Includes) = IncludeLimit) and (T.Directives > IncludeLimit), 'directive storage bounded')
  finally T.Free end;
  B := TBench.Create(False);
  try
    B.D.OnUnsaved := B.IsUnsaved;
    B.Open('one\unit.cpp', Source);
    B.Open('one\api.h', '#include "base.h"'#10);
    B.Open('one\base.h', '#pragma once'#10);
    B.Settle('document links');
    Count;
    Check((Valid = 2) and (Reports = 4), Format('local, ambiguous, angle, conditional and macro: %d of %d', [Valid, Reports]));
    G := String.Join(' ', B.D.Gaps);
    Check(Pos('without unique local links', G) > 0, 'macro, duplicate and missing are gaps: ' + G);
    MainFile := B.D.FocusOn(Files + 'one\unit.cpp', 'unit.cpp', '', nkFile, 0, 0);
    Base := B.D.FocusOn(Files + 'one\base.h', 'base.h', '', nkFile, 0, 0);
    Q := ExploreQuery(emMap);
    V := BuildView(B.D.Sketch, Q);
    try Check((Length(V.FileLinks) = 2) and (V.FileLinks[0].Kinds = [wrIncludes]) and (V.Accounted > 0), 'typed map pairs are charged')
    finally V.Free end;
    Q := ExploreQuery(emExplore);
    Q.Center := MainFile;
    Q.FileSymbols := False;
    V := BuildView(B.D.Sketch, Q);
    try Check((Length(V.Links) = 1) and (Pos(' includes api.h', V.Links[0].Title) > 0), 'explore one step')
    finally V.Free end;
    Q := ExploreQuery(emTrace);
    Q.Start := MainFile;
    Q.Finish := Base;
    V := BuildView(B.D.Sketch, Q);
    try Check(V.Found and (Length(V.Links) = 2), 'nested headers require two steps: ' + V.Summary)
    finally V.Free end;
    Q := ExploreQuery(emImpact);
    Q.Center := Base;
    V := BuildView(B.D.Sketch, Q);
    try Check((V.Direct = 1) and (V.Indirect = 1) and (Pos('safe', V.Summary) > 0), 'reverse impact: ' + V.Summary)
    finally V.Free end;
    Q := ExploreQuery(emTrace);
    Q.Start := MainFile;
    Q.Finish := Base;
    Q.Finish.Kind := nkCallable;
    Q.Reports := True;
    V := BuildView(B.D.Sketch, Q);
    try Check(not V.Found and (Length(V.Links) = 0), 'an include cannot reach a symbol')
    finally V.Free end;
    B.Unsaved := 'api.h';
    B.Run(650);
    Count;
    Check(Valid = 0, 'dirty endpoint without server notification revokes validation');
    B.Edit('one\api.h', '// changed'#10);
    B.Settle('unsaved header');
    Count;
    Check(Valid = 0, 'no validation of unsaved targets or of the previous text');
    B.Unsaved := '';
    B.Manager.Find(Files + 'one\api.h').DocumentSaved(Files + 'one\api.h');
    B.Settle('saved header');
    Count;
    Check(Valid = 0, 'saving a target cannot bless a stale preamble');
    B.Reopen('one\unit.cpp');
    B.Settle('new preamble');
    Count;
    Check(Valid = 1, 'reopening permits a fresh witness');
    LspFilesChanged(Files + 'one\api.h');
    B.Settle('external change');
    Count;
    Check(Reports = 0, 'external change invalidates the unchanged source');
    B.Reopen('one\unit.cpp');
    B.Settle('before changing flags');
    Count;
    Check(Valid = 1, 'the source has a proof before the configuration changes');
    LspFilesChanged(Files + 'one\compile_commands.json');
    B.Settle('command change');
    Count;
    Check(Reports = 0, 'stale preambles are not current reports');
    B.Close('one\api.h');
    B.Open('one\moved.h', '#pragma once'#10);
    B.Settle('moved header');
    Count;
    Check(Valid = 0, 'renames never transfer a proof');
  finally B.Free end;
end;

procedure TestImports;
const Source = 'import lib as local'#10'from .lib import x as y'#10'from . import lib'#10 +
    'import lib'#10'import pkg'#10'import missing'#10'from lib import *'#10'import lib'#10;
var Py: TPyText; A: TArray<TImportSite>; K, N: Integer; B: TBench; R: TSpiderReport; G: String;
  V: TExploreView; Q: TExploreQuery;
begin
  Py := TPyText.Create('"""'#10'import ghost'#10'"""'#10'# import fake'#10'import pkg.lib as l'#10 +
    'from ..pkg.lib import name as thing'#10'from . import sub'#10'from lib import *'#10'__import__("runtime")');
  try
    A := Py.Imports(K);
    Check((Length(A) = 3) and (K = 2), 'simple module sites only, gaps for star and dynamic');
    Check((A[0].Name = 'lib') and (A[1].Name = 'lib') and (A[2].Name = 'sub'), 'aliases and members are not module names');
  finally Py.Free end;
  Py := TPyText.Create(DupeString('import lib'#10, ImportLimit + 1));
  try
    A := Py.Imports(K);
    Check((Length(A) = ImportLimit) and (K = 1), 'import questions are bounded');
  finally Py.Free end;
  B := TBench.Create(False);
  try
    B.Open('one\client.py', Source);
    B.Open('one\lib.py', 'x = 2'#10);
    // Earlier tests issue an all-files disk notification. A never-opened
    // package is then correctly treated as potentially outdated by the peer.
    B.Open('one\pkg\__init__.py', '# package'#10);
    B.Settle('imports');
    N := 0;
    for R in B.D.Reports(False) do
      if R.Relation = wrImports then begin
        Inc(N);
        Check(not R.Validated and not R.Outdated, 'only current unverified reports: ' + R.TargetPath + ' ' + R.Reason);
        Check(R.Line in [1, 2, 5], 'no symbol, ambiguous or missing target');
        if R.Line = 5 then Check(R.Target = '__init__.py', 'package file');
        if R.Line = 2 then Check((R.Column = 7) and (Pos('member binding unknown', R.Reason) > 0), 'from site');
      end;
    Check(N = 3, 'three module reports: ' + IntToStr(N));
    G := String.Join(' ', B.D.Gaps);
    Check((Pos('missing', G) > 0) and (Pos('unsupported', G) > 0), G);
    Q := ExploreQuery(emImpact);
    Q.Center := B.D.FocusOn(Files + 'one\lib.py', 'lib.py', '', nkFile, 0, 0);
    V := BuildView(B.D.Sketch, Q);
    try Check(V.Direct = 0, 'no validated import inferred') finally V.Free end;
    Q.Reports := True;
    V := BuildView(B.D.Sketch, Q);
    try Check((V.Direct = 1) and (Length(V.Links) = 1) and (Pos(' imports ', V.Links[0].Title) > 0), 'two sites, one importing module')
    finally V.Free end;
    B.Close('one\pkg\__init__.py');
    B.Settle('closed package');
    LspFilesChanged(Files + 'one\pkg\__init__.py');
    B.Settle('externally changed package');
    for R in B.D.Reports(False) do
      if (R.Relation = wrImports) and (R.Target = '__init__.py') then Check(R.Outdated, 'changed closed package');
    B.Reopen('one\client.py');
    B.Settle('before environment change');
    LspFilesChanged(Files + 'one\pyrightconfig.json');
    B.Settle('environment change');
    for R in B.D.Reports(False) do if R.Relation = wrImports then Check(R.Outdated, 'configuration withdraws hints');
    B.Edit('one\client.py', '# import lib'#10);
    B.Settle('removed import');
    B.Close('one\lib.py');
    B.Open('one\moved.py', 'x = 2'#10);
    B.Settle('renamed module');
    for R in B.D.Reports(False) do if R.Relation = wrImports then Check(R.Outdated, 'no transfer to renamed file');
  finally B.Free end;
end;

// What is written about classes, without any server.
procedure TestBaseText;

  // 'Derived:Base Base,...' with ? after what is not plain, and (why) after a doubtful head.
  function Written(const Text: String; out Skipped: Integer; Only: Integer = 0): String;
  var T: TCText; C: TBaseClause; W: TWrittenBase; Heads: TArray<TClassHead>;
  begin
    Result := '';
    T := TCText.Create(Text, True);
    try
      for C in T.BaseClauses(Heads, Skipped, Only) do begin
        if Result <> '' then Result := Result + ' ';
        Result := Result + C.Head.Name + IfThen(C.Head.Doubt <> '', '!') + ':';
        for W in C.Bases do begin
          Check((W.At = 0) or (Copy(Text, W.At, Length(W.Name)) = W.Name), 'the place of ' + W.Name);
          Result := Result + IfThen(Result[Length(Result)] <> ':', ',') + W.Name + IfThen(not W.Plain, '?');
        end;
        Check(Copy(Text, C.Head.At, Length(C.Head.Name)) = C.Head.Name, 'the place of ' + C.Head.Name);
      end;
    finally T.Free end;
  end;

  procedure Is_(const Text, Wanted: String; WantedSkipped: Integer = 0);
  var Got: String; Skipped: Integer;
  begin
    Got := Written(Text, Skipped);
    Check((Got = Wanted) and (Skipped = WantedSkipped), Format('%s: %s, %d', [Copy(Text, 1, 200), Got, Skipped]));
  end;

  function Heads(const Text: String): String;
  var T: TCText; H: TClassHead; All: TArray<TClassHead>; N: Integer;
  begin
    Result := '';
    T := TCText.Create(Text, True);
    try
      T.BaseClauses(All, N);
      for H in All do Result := Result + IfThen(H.Alias, '=') + H.Name + IfThen(H.Alias, '(' + H.Means + ')') + IfThen(H.Doubt <> '', '!') + ' ';
    finally T.Free end;
  end;

var I, Skipped: Integer; S: String; T: QWord;
begin
  Is_('struct A {}; struct B : A {};', 'B:A');
  Is_('namespace ns {} class B final : public virtual ns::A, private ::C { int x; };', 'B:A,C');
  Is_('class [[nodiscard]] alignas(8) __declspec(dllexport) B : protected A {};', 'B:A');
  Is_('struct final : A {};', 'final:A');
  Is_('struct Out::In : A {};', 'In:A');
  Is_('struct O { struct I : A {}; struct J : I {}; };', 'I:A J:I');
  Is_('struct B : A<int>, C<(1 > 2)>::D, decltype(x) {};', 'B:A?,D?,decltype?');
  Is_('template <class... T> struct B : T... {};', 'B!:T?');
  Is_('template <class T = struct X> class B : public Box<T> {};', 'B!:Box?');
  Is_('template <> struct B<int> : A {};', 'B!:A');
  Is_('template <class T> struct O { struct I : A {}; }; struct P : A {};', 'I!:A P:A');
  Is_('struct B : typename T::U {};', 'B:U?');
  // None of these is a base clause.
  Is_('struct S { struct T t : 3; enum class E : int { a }; enum F : char { b }; struct G : 4; };', '');
  Is_('void f() { for (struct P p : all) { g(); } x ? a : b; } class Fwd; struct Use* p;', '');
  Is_('/* struct B : A {}; */ // struct C : A {};'#10'const char* s = "struct D : A {};"; auto r = R"x(struct E : A {};)x";', '');
  Is_('struct B /* : X */ : /* Y */ A // Z'#10'{};', 'B:A');
  // The preprocessor makes it doubtful.
  Is_('#if X'#10'struct B : A {};'#10'#endif'#10'struct C : A {};', 'B!:A? C:A');
  Is_('struct B :'#10'#if X'#10' A'#10'#else'#10' C'#10'#endif'#10'{};', 'B!:C?');
  Is_('#define A Other'#10'struct B : A {};', 'B:A?');
  Is_('#define B Other'#10'struct B : A {};', 'B!:A');
  Is_('struct EXPORT B : A {};', 'B:A');
  Is_('struct B : WRAP(A) {};', 'B:WRAP?');
  Is_('struct : A {} x;', '', 1);
  // Cut off anywhere, it ends.
  S := 'template <class T> struct B : public A<T>, C { struct I : B {}; using Q = A<int>; typedef struct { int x; } R; };';
  for I := 1 to Length(S) do Written(Copy(S, 1, I), Skipped);
  Check(Heads('struct A {}; using B = A; typedef A C; typedef struct { int i; } D; using N::E; using namespace M; struct F;' +
    ' template <class T> using G = T; union U {}; enum class X { a };') = 'A =B(A) =C(A) =D() =E() =G(T)! U ', 'other names: ' +
    Heads('struct A {}; using B = A; typedef A C; typedef struct { int i; } D; using N::E; using namespace M; struct F;' +
    ' template <class T> using G = T; union U {}; enum class X { a };'));
  Check(Heads('namespace ns {} namespace a {} using A = ns::B; using C = D<int>; using E = const F; using G = typename H::I; typedef ns::J K; typedef J *L; typedef struct M N;' +
    ' using O = decltype(p); using a::Q, a::R;') = '=A(B) =C() =E() =G() =K(J) =L() =N(M) =O() =Q(Q) ', 'what they stand for: ' +
    Heads('namespace ns {} namespace a {} using A = ns::B; using C = D<int>; using E = const F; using G = typename H::I; typedef ns::J K; typedef J *L; typedef struct M N;' +
    ' using O = decltype(p); using a::Q, a::R;'));
  Check(Heads('using A ='#10'#ifdef X'#10'B'#10'#else'#10'C'#10'#endif'#10';'#10'using D = E;') = '=A()! =D(E) ', 'a directive inside: ' +
    Heads('using A ='#10'#ifdef X'#10'B'#10'#else'#10'C'#10'#endif'#10';'#10'using D = E;'));
  Check(Heads('typedef'#10'#ifdef X'#10'B'#10'#else'#10'C'#10'#endif'#10'A;') = '=A(C)! ', 'and in a typedef');
  // Which namespace is meant must not depend on anything.
  Is_('#if X'#10'using namespace a;'#10'#endif'#10'struct B : A {};', 'B!:A');
  Is_('#if X'#10'namespace z = a;'#10'#else'#10'namespace z = b;'#10'#endif'#10'struct B : z::A {};', 'B!:A');
  Is_('#define N a'#10'using namespace N;'#10'struct B : A {};', 'B!:A');
  Is_('using namespace a; namespace z = a::b; namespace c { struct B : A {}; } #10'.Replace('#10', #10), 'B:A');
  // A name before :: that this text does not declare can be a macro of a header.
  Is_('namespace a { struct A {}; } struct B : a::A {}; struct C : N::A {}; struct D : ::a::A {}; struct E : a::N::A {};', 'B:A C:A? D:A E:A?');
  Is_('namespace a::b { struct A { struct I {}; }; } namespace c = a::b; struct B : a::b::A {}; struct C : c::A {}; struct D : a::b::A::I {};', 'B:A C:A D:I');
  Check(Heads('namespace a { struct A {}; } using B = a::A; using C = N::A; typedef a::A D; typedef N::A E; using N::F; using a::G;') = 'A =B(A) =C() =D(A) =E() =F() =G(G) ', 'and in what a name stands for: ' +
    Heads('namespace a { struct A {}; } using B = a::A; using C = N::A; typedef a::A D; typedef N::A E; using N::F; using a::G;'));
  // Limits.
  Is_(DupeString('struct B : A {};'#10, BaseClauseLimit + 3), Trim(DupeString('B:A ', BaseClauseLimit)), 3);
  S := DupeString('struct B : A {};'#10, BaseClauseLimit + 3);
  Check(Written(S, Skipped, Length(S) - 17 + 8) = 'B:A', 'the one that is asked for is beyond no limit');
  S := 'struct B : A0';
  for I := 1 to 40 do S := S + ', A' + IntToStr(I);
  Is_(S + ' {};', 'B:A0,A1,A2,A3,A4,A5,A6,A7');
  Is_(DupeString('struct B {};'#10, ClassLimit + 9) + 'struct C : B {};', 'C!:B');
  T := GetTickCount64;
  Written(DupeString('struct B<', 30000), Skipped);
  Written(DupeString('struct B : A<(', 20000), Skipped);
  Written(DupeString('{ template < struct ', 15000), Skipped);
  Check(GetTickCount64 - T < 1500, Format('text that never closes: %d ms', [GetTickCount64 - T]));
  // Conditions, names and words without end: what the review found to be slow.
  T := GetTickCount64;
  Written(DupeString('#if X'#10'#endif'#10, 10000) + DupeString('struct B {};', 8000), Skipped);
  Written(DupeString('#if X'#10'#endif'#10, 10000) + 'struct B : ' + DupeString('A,', 40000) + 'A {};', Skipped);
  Written('struct B : ' + DupeString('public ', 35000) + 'A {};', Skipped);
  Check(GetTickCount64 - T < 400, Format('many conditions and names: %d ms', [GetTickCount64 - T]));
end;

// The direct bases of classes, from the hierarchy, the text and the definitions together.
procedure TestBases;
const Source =
    'struct Base {};'#10 +                         // 1
    'struct Other {};'#10 +                        // 2
    'struct One : public Base {};'#10 +            // 3
    'struct Two : public Base, virtual Other {};'#10 + // 4
    'using Alias = Base;'#10 +                     // 5
    'struct Three : Alias {};'#10 +                // 6
    'struct Deep : One {};'#10 +                   // 7
    'struct Fwd;'#10 +                             // 8
    'struct Fwd {};'#10 +                          // 9
    'struct Five : Fwd {};'#10 +                   // 10
    'struct Lost : Missing {};'#10 +               // 11
    'struct Held : Base, Box<int> {};'#10 +        // 12
    '#if FLAG'#10 +                                // 13
    'struct Six : Base {};'#10 +                   // 14
    '#endif'#10;
  Proved = 'Deep>One 7 V'#10'Five>Fwd 10 V'#10'Held>Base 12 V'#10'One>Base 3 V'#10'Six>Base 14'#10'Three>Base 6 V'#10'Two>Base 4 V'#10'Two>Other 4 V'#10;
var B: TBench; S, G, W: String; I: Integer; Q: TExploreQuery; T: QWord; V: TExploreView; F: TWebFact; R: TSpiderReport; L: TFileLink;

  // 'derived>base line V|old', sorted
  function Bases(const Path: String = ''): String;
  var R: TSpiderReport; L: TStringList; I, Facts, Seen: Integer; F: TWebFact;
  begin
    L := TStringList.Create;
    try
      L.Sorted := True;
      L.Duplicates := dupError; // in one file nothing is there twice
      if Path = '*' then L.Duplicates := dupAccept;
      L.LineBreak := #10;
      Facts := 0;
      Seen := 0;
      for R in B.D.Reports(False, 1000) do
        if R.Relation = wrInherits then begin
          Inc(Seen, Ord(R.Validated));
          if (Path <> '') and (Path <> '*') and (ExtractFileName(R.Path) <> Path) then Continue;
          L.Add(Format('%s>%s %d%s', [R.Source, R.Target, R.Line, IfThen(R.Validated, ' V') + IfThen(R.Outdated, ' old')]));
          Check(not (R.Validated and R.Outdated), 'nothing outdated is validated');
        end;
      for I := 0 to B.D.Graph.FactCount - 1 do begin
        F := B.D.Graph.Observation(I);
        if F.Grade <> wgValidated then Continue;
        Check((F.Kind = wrInherits) and (F.Support = wsProof) and (F.Proof <> '') and (F.ProofFence = B.D.Graph.Fence), 'only proofs of the current text');
        Check(SameFileName(B.D.Graph.Nodes[F.Src].Source, B.D.Graph.Nodes[F.Dst].Source), 'and both in one file');
        Inc(Facts);
      end;
      Check(Facts = Seen, 'the user sees what is stored');
      Result := L.Text;
    finally L.Free end;
  end;

  procedure Is_(const What, Wanted: String; const Path: String = '');
  begin
    S := Bases(Path);
    Check(S = Wanted, What + ': ' + StringReplace(S, #10, ', ', [rfReplaceAll]) + '/ ' + String.Join(' | ', B.D.Gaps));
  end;

  function Reason(const Source, Target: String): String;
  var R: TSpiderReport;
  begin
    Result := '';
    for R in B.D.Reports(False, 1000) do
      if (R.Relation = wrInherits) and (R.Source = Source) and (R.Target = Target) then Result := Result + R.Reason;
  end;

  procedure Again(const Commands, What: String);
  begin
    Command(Commands);
    B.Edit('one\types.cpp', Source + '// ' + What + #10);
    B.Settle(What);
  end;

  function Focus(const Name: String; Line: Integer): TSpiderFocus;
  begin Result := B.D.FocusOn(Files + 'one\types.cpp', Name, Name, nkType, Line - 1, 7) end;

  procedure Show;
  begin
    V.Free;
    V := BuildView(B.D.Sketch, Q);
  end;

  function Titles: String;
  var L: TStringList; I: Integer;
  begin
    L := TStringList.Create;
    try
      L.Sorted := True;
      L.LineBreak := ';';
      for I := 0 to High(V.Links) do L.Add(Copy(V.Links[I].Title, 1, Pos(#10, StringReplace(V.Links[I].Title, #13, #10, [rfReplaceAll]) + #10) - 1));
      Result := L.Text;
    finally L.Free end;
  end;

begin
  V := nil;
  B := TBench.Create(False);
  try
    B.D.OnUnsaved := B.IsUnsaved;
    B.Open('one\types.cpp', Source);
    B.Open('one\main.cpp', Main);
    B.Settle('bases');
    Is_('all kinds of classes', Proved);
    G := String.Join(' | ', B.D.Gaps);
    Check((Pos('Lost: ', G) > 0) and (Pos('Held: not confirmed as a direct base: Box', G) > 0), 'what is unknown is a gap: ' + G);
    Check(Reason('Two', 'Other') = 'virtual base', 'virtual: ' + Reason('Two', 'Other'));
    Check(Reason('Three', 'Base') = 'base through Alias', 'alias: ' + Reason('Three', 'Base'));
    Check(Pos('condition of the preprocessor', Reason('Six', 'Base')) > 0, 'condition: ' + Reason('Six', 'Base'));
    Check((Asked('typeHierarchy/subtypes') = 0) and (Asked(BasesMethod) = 7), 'one question for each class that has known bases: ' + IntToStr(Asked(BasesMethod)));
    for I := 0 to B.D.Graph.FactCount - 1 do begin
      F := B.D.Graph.Observation(I);
      if F.Kind = wrInherits then Check((F.Site.Source = Files + 'one\types.cpp') and (F.Site.Limit > F.Site.First), 'each has its place in the base clause');
    end;

    // The views. Uses and derivations never come into one picture of symbols.
    Q := ExploreQuery(emMap);
    Show;
    Check(Length(V.FileLinks) = 2, 'only inside of each file');
    for L in V.FileLinks do
      Check((L.Source = L.Target) and ((Pos('types', L.Source) > 0) = (L.Kinds = [wrInherits])), 'and each with its own family');
    Q := ExploreQuery(emExplore);
    Q.Center := Focus('One', 3);
    Show;
    Check((Length(V.Links) = 0) and (Pos('2 relationships to base or derived classes', V.Summary) > 0), 'the uses say that there is more: ' + V.Summary);
    Q.Inheritance := True;
    Show;
    Check(Titles = 'Deep derives from One;One derives from Base;', 'one step: ' + Titles);
    Check((Pos('Derived classes: 1 validated', V.Summary) > 0) and (Pos('Base classes: 1 validated', V.Summary) > 0), V.Summary);
    Q.Center := B.D.FocusOn(Files + 'one\types.cpp', 'types.cpp', '', nkFile, 0, 0);
    Q.FileSymbols := True;
    Show;
    Check((Length(V.Links) = 8) and (Pos('11 classes', V.Summary) > 0), 'all of the file: ' + V.Summary + Titles);
    Q := ExploreQuery(emTrace);
    Q.Start := Focus('Deep', 7);
    Q.Finish := Focus('Base', 1);
    Show;
    Check(not V.Found, 'no use leads there');
    Q.Inheritance := True;
    Show;
    Check(V.Found and (Titles = 'Deep derives from One;One derives from Base;') and (Pos('nothing about calls or overriding', V.Summary) > 0), 'route: ' + V.Summary);
    Q.Start := Focus('Base', 1);
    Q.Finish := Focus('Deep', 7);
    Show;
    Check(not V.Found, 'a base does not derive from the class');
    Q.Direction := wdConnection;
    Show;
    Check(V.Found and (Pos('no dependency', V.Summary) > 0), 'but they are connected: ' + V.Summary);
    Q := ExploreQuery(emImpact);
    Q.Center := Focus('Base', 1);
    Show;
    Check((V.Direct = 0) and (Pos('choose Inheritance', V.Summary) > 0), 'no uses: ' + V.Summary);
    Q.Inheritance := True;
    Q.Reports := False;
    Show;
    Check((V.Direct = 4) and (V.Indirect = 1) and (Pos('Only derived classes', V.Summary) > 0), 'impact: ' + V.Summary);
    Q.Reports := True;
    Show;
    Check((V.Direct = 5) and (Pos('Six', Titles) > 0) and (V.Frontier = nil), 'with the reports: ' + V.Summary);

    // Answers that do not fit together.
    Again(DefinitionMethod + '|around', 'a name that the server does not know in its place');
    S := Bases;
    Check((Pos('V', S) = 0) and (Pos('One>Base 3', S) > 0) and (Pos('not clear', Reason('One', 'Base')) > 0), 'two of three witnesses are a report: ' + S);
    Again(DefinitionMethod + '|around'#10 + ClassMethod + '|around', 'names that stand for the class around them');
    Is_('no name is confirmed', '');
    Again(DefinitionMethod + '|shift|Base'#10, 'a definition in another line');
    S := Bases;
    Check(Pos('V', S) > 0, 'others stay');
    Check((Pos('One>Base 3 V', S) = 0) and (Pos('Two>Base 4 V', S) = 0), 'one that is somewhere else is not validated: ' + S);
    Again(BasesMethod + '|indirect', 'bases of the bases');
    S := Bases;
    Check(Pos('Deep>', S) = 0, 'an answer with another class than its parents is not used: ' + S);
    Again(BasesMethod + '|twice', 'every base two times');
    Is_('nothing of it is used', '');
    Again(BasesMethod + '|broken', 'one base with no place');
    Is_('not used either', '');
    Again(BasesMethod + '|partial', 'one base less');
    Is_('the others are right', 'Two>Base 4 V'#10);
    Again(ClassMethod + '|orphan', 'no parents');
    Is_('without them nothing is known', '');
    Again(ClassMethod + '|number|One', 'a class of another number');
    Check(Pos('V', Bases) > 0, 'its own number is nowhere used');
    Again(ClassMethod + '|twice', 'two classes at one place');
    Is_('which one is not known', '');
    Again(BasesMethod + '|error', 'no answer');
    Is_('an error is no base', '');
    Check(Pos('base classes', String.Join(' ', B.D.Gaps)) > 0, 'but a gap');
    Again(BasesMethod + '|huge', 'too much');
    Is_('nor is too much', '');
    Again('', 'as before');
    Is_('as before', Proved);

    // Another file.
    B.Unsaved := 'main.cpp';
    B.Run(700);
    S := Bases;
    Check(Pos('V', S) = 0, 'an unsaved other file withdraws it at once: ' + S);
    Check((Pos('One>Base 3', S) > 0) and (Pos('main.cpp is not saved', Reason('One', 'Base')) > 0), 'and the report says why: ' + Reason('One', 'Base'));
    B.Unsaved := 'types.cpp';
    B.Edit('one\types.cpp', Source);
    B.Settle('the file itself is not saved');
    Is_('its own text is what the server reads', Proved);
    B.Unsaved := '';
    Q := ExploreQuery(emExplore);
    Q.Center := Focus('One', 3);
    Q.Inheritance := True;

    // An edit: nothing that was there counts any more.
    B.Edit('one\types.cpp', StringReplace(Source, 'One : public Base', 'One : public Other', []));
    B.Tick;
    S := Bases;
    Check(Pos('V', S) = 0, 'outdated at once: ' + S);
    Show;
    Check(Pos('1 validated', V.Summary) = 0, 'in the view, too: ' + V.Summary);
    B.Settle('another base');
    S := Bases;
    Check((Pos('One>Other 3 V', S) > 0) and (Pos('One>Base', S) = 0), 'the new base only: ' + S);
    B.Edit('one\types.cpp', 'struct Base {};'#10);
    B.Settle('no class derives any more');
    for R in B.D.Reports(False) do Check((R.Relation <> wrInherits) or R.Outdated, 'nothing is left');
  finally V.Free; B.Free end;

  // Two programs with a class of the same name, and bases in other files.
  B := TBench.Create(False);
  try
    B.D.OnUnsaved := B.IsUnsaved;
    B.Open('one\types.cpp', 'struct Base {};'#10'struct One : Base {};'#10'struct Two : Far {};'#10);
    B.Open('one\othertypes.cpp', #10#10'struct Base {};'#10'struct One : Base {};'#10);
    B.Open('one\typesfar.h', 'struct Far {};'#10'struct Near : Far {};'#10);
    B.Settle('two programs');
    Is_('each has its own', 'One>Base 2 V'#10'Two>Far 3'#10, 'types.cpp');
    Is_('and the other, too', 'One>Base 4 V'#10, 'othertypes.cpp');
    Is_('a header is never validated', 'Near>Far 2'#10, 'typesfar.h');
    Check((Pos('another file', Reason('Two', 'Far')) > 0) and (Pos('header', Reason('Near', 'Far')) > 0), 'and both say why');
    Q := ExploreQuery(emMap);
    V := BuildView(B.D.Sketch, Q);
    try
      I := 0;
      for L in V.FileLinks do begin
        Check(L.Kinds = [wrInherits], 'nothing else is here');
        if L.Source = L.Target then Continue;
        Inc(I);
        Check((ExtractFileName(L.Source) = 'types.cpp') and (ExtractFileName(L.Target) = 'typesfar.h') and (L.Sites[slValidated] = 0), 'a report between files');
      end;
      Check(I = 1, 'one pair of files in the map');
    finally V.Free end;
    Command(BasesMethod + '|elsewhere');
    B.Edit('one\types.cpp', 'struct Base {};'#10'struct One : Base {};'#10'struct Two : Far {};'#10'//'#10);
    B.Settle('the base of the other program');
    Is_('not one place of the two is believed', 'Two>Far 3'#10, 'types.cpp');
    Check(Pos('One: not confirmed as a direct base: Base', String.Join(' ', B.D.Gaps)) > 0, 'it is a gap');
    Command('');
    B.Close('one\typesfar.h');
    B.Settle('the file of a base is closed');
    for R in B.D.Reports(False) do
      if (R.Relation = wrInherits) and (R.Target = 'Far') then Check(not R.Validated, 'a closed file proves nothing');
  finally B.Free end;

  // The analysis asks about one class itself, also beyond the limit.
  B := TBench.Create(False);
  try
    B.D.OnUnsaved := B.IsUnsaved;
    W := 'struct Base {};'#10;
    for I := 1 to BaseClauseLimit + 4 do W := W + 'struct C' + IntToStr(I) + ' : Base {};'#10;
    B.Open('one\types.cpp', W);
    B.Settle('many classes');
    Check(Length(Bases.Split([#10])) - 1 = BaseClauseLimit, 'as many as the limit');
    Check(Pos('4 base clauses', String.Join(' ', B.D.Gaps)) > 0, 'the others are a gap: ' + String.Join(' ', B.D.Gaps));
    B.Start('one\types.cpp', BaseClauseLimit + 5, 9);
    Check(B.Await([asComplete, asIncomplete]), 'it ends');
    S := Bases;
    Check(Pos(Format('C%d>Base %d V', [BaseClauseLimit + 4, BaseClauseLimit + 5]), S) > 0, 'the one that the user asks about: ' + S);
    Check(Pos('1 direct base is validated', B.D.Status) > 0, B.D.Status);
    Command(BasesMethod + '|delay|400');
    B.Start('one\types.cpp', BaseClauseLimit + 4, 9);
    B.Run(150);
    B.D.Cancel;
    B.Run(700);
    Check((B.D.State = asCancelled) and (Pos(Format('C%d>', [BaseClauseLimit + 3]), Bases) = 0), 'cancelled, nothing comes later');
    Command('');
    B.D.Resume;
    Check(B.Await([asComplete, asIncomplete]), 'it goes on');
    Check(Pos(Format('C%d>Base %d V', [BaseClauseLimit + 3, BaseClauseLimit + 4]), Bases) > 0, 'and finds it');
  finally B.Free end;

  // What a name stands for must not depend on a condition, at no step on the way.
  B := TBench.Create(False);
  try
    B.D.OnUnsaved := B.IsUnsaved;
    B.Open('one\types.cpp', 'struct Base {};'#10'struct Other {};'#10'#ifdef X'#10'using Mid = Base;'#10'#else'#10'using Mid = Other;'#10'#endif'#10 +
      'using End_ = Mid;'#10'struct One : End_ {};'#10'using Plain = Base;'#10'using Again = Plain;'#10'struct Two : Again {};'#10 +
      'struct Three : Hidden {};'#10'struct Hidden {};'#10'namespace n {'#10'#ifdef X'#10'  struct Hidden {};'#10'#endif'#10'}'#10);
    B.Settle('names of names');
    Is_('only the clear one', 'One>Base 9'#10'Three>Hidden 13'#10'Two>Base 12 V'#10);
    Check((Pos('condition', Reason('One', 'Base')) > 0) and (Pos('another Hidden', Reason('Three', 'Hidden')) > 0), 'and why: ' + Reason('One', 'Base') + ', ' + Reason('Three', 'Hidden'));
  finally B.Free end;
  // A name like that of the class, that stands for what a macro of a header says.
  B := TBench.Create(False);
  try
    B.D.OnUnsaved := B.IsUnsaved;
    B.Open('one\types.cpp', 'struct Base {};'#10'using Straight = Base;'#10'struct Two : Straight {};'#10'namespace n {'#10'  using Base = PICK;'#10'}'#10);
    B.Settle('a name like the class');
    Is_('not through a name that could be another', 'Two>Base 3'#10);
    Check(Pos('not clear', Reason('Two', 'Base')) > 0, 'and why: ' + Reason('Two', 'Base'));
  finally B.Free end;

  // The user asks about a class that is validated, and something comes between.
  for I := 0 to 1 do begin
    B := TBench.Create(False);
    try
      B.D.OnUnsaved := B.IsUnsaved;
      B.Open('one\types.cpp', 'struct Base {};'#10'struct One : Base {};'#10'struct Two : Base {};'#10);
      B.Open('one\main.cpp', Main);
      B.Settle('two classes');
      Is_('both', 'One>Base 2 V'#10'Two>Base 3 V'#10);
      Command(ClassMethod + '|delay|500');
      B.Start('one\types.cpp', 2, 8);
      B.Run(100);
      if I = 0 then B.D.Cancel else B.Start('one\main.cpp', 1, 5);
      Is_('what was known is still there', 'One>Base 2 V'#10'Two>Base 3 V'#10);
      B.Unsaved := 'main.cpp';
      B.Run(1200);
      Is_('and is still watched', 'One>Base 2'#10'Two>Base 3'#10);
      B.Unsaved := '';
      Command('');
      B.Start('one\types.cpp', 2, 8);
      Check(B.Await([asComplete, asIncomplete]), 'asked again');
      S := Bases;
      Check(Pos('One>Base 2 V', S) > 0, 'it is validated again: ' + S);
    finally B.Free end;
  end;

  // Too large to be read.
  B := TBench.Create(False);
  try
    B.D.OnUnsaved := B.IsUnsaved;
    B.Open('one\types.cpp', 'struct Base {};'#10'struct One : Base {};'#10'/*'#10 + DupeString(StringOfChar('x', 99) + #10, 3000) + '*/'#10);
    B.Start('one\types.cpp', 2, 8);
    Check(B.Await([asComplete, asIncomplete]), 'a large file');
    Check((B.D.State = asIncomplete) and (Pos('types.cpp is too large to be read', String.Join(' ', B.D.Gaps)) > 0) and (Bases = ''), 'it says so: ' + B.D.Status + String.Join(' ', B.D.Gaps));
  finally B.Free end;

  // What a large file with classes costs the thread of the user.
  B := TBench.Create(False);
  try
    B.D.OnUnsaved := B.IsUnsaved;
    W := 'struct Base {};'#10;
    for I := 1 to 1400 do W := W + Format('struct C%d : Base {}; // %s'#10, [I, StringOfChar('x', 140)]);
    B.Open('one\types.cpp', W);
    B.Settle('a large file with classes');
    WriteLn(Format('  %d bytes with classes, longest part on the UI thread %.1f ms, %s', [Length(W), B.D.LongestUs / 1000, B.D.LongestKind]));
    Check(B.D.LongestUs < 50000, 'no part takes 50 ms');
  finally B.Free end;

  // Many classes in many files do not take the questions that the uses need.
  B := TBench.Create(False);
  try
    B.D.OnUnsaved := B.IsUnsaved;
    W := 'struct Base {};'#10;
    for I := 1 to BaseClauseLimit do W := W + 'struct C' + IntToStr(I) + ' : Base {};'#10;
    for I := 1 to 7 do B.Open('one\types' + IntToStr(I) + '.cpp', W);
    B.Open('one\main.cpp', Main);
    B.Open('one\other.cpp', Other);
    B.Open('one\unit.cpp', '#include "api.h"'#10);
    B.Settle('many files with classes', 90000); // all questions there are, four in a second
    SysUtils.DeleteFile(Control + '.log');
    B.Edit('one\other.cpp', Other + '//'#10);
    T := GetTickCount64;
    while ((Asked(LinksMethod) = 0) or (Pos('use other leaf other.cpp 3 3', B.Found(False)) = 0)) and (GetTickCount64 - T < 60000) do B.Tick;
    I := Asked(ClassMethod);
    Check((Asked(LinksMethod) > 0) and (Pos('use other leaf other.cpp 3 3', B.Found(False)) > 0), 'includes and uses are there again after an edit');
    WriteLn(Format('  %d classes were asked about before that', [I]));
    Check(I <= 12, 'they do not wait for all classes: ' + IntToStr(I));
    B.Settle('again after an edit', 90000);
    Check((Pos('use middle leaf main.cpp 6 3', B.Found(False)) > 0) and (Pos('use other leaf other.cpp 3 3', B.Found(False)) > 0), 'the uses are there: ' + B.Found(False));
    Check(Pos('not fully asked about, there are too many questions', String.Join(' ', B.D.Gaps)) > 0, 'and what was not asked is a gap: ' + String.Join(' ', B.D.Gaps));
    I := Length(Bases('*').Split([#10])) - 1;
    Check((I > BaseQuestions div 4) and (I < 7 * BaseClauseLimit), 'some classes, not all: ' + IntToStr(I));
  finally B.Free end;

  // Python has no such question, and C has no such classes.
  B := TBench.Create(False);
  try
    B.Open('one\types.py', 'class A: pass'#10'class B(A): pass'#10);
    B.Open('one\types.c', 'struct Base {};'#10'struct One : Base {};'#10);
    I := Asked(ClassMethod);
    B.Settle('other languages');
    Check((Asked(ClassMethod) = I) and (Bases = ''), 'nothing is asked');
  finally B.Free end;
end;

type TPart = record Name: String; Run: procedure end;
const Parts: array[0..25] of TPart = (
  (Name: 'gate'; Run: TestGate), (Name: 'names'; Run: TestNames), (Name: 'passive'; Run: TestPassive),
  (Name: 'analysis'; Run: TestAnalysis), (Name: 'interrupted'; Run: TestInterrupted), (Name: 'cancel'; Run: TestCancel),
  (Name: 'edit'; Run: TestEdit), (Name: 'faults'; Run: TestFaults), (Name: 'stuck'; Run: TestStuck),
  (Name: 'crash'; Run: TestCrash), (Name: 'teardown'; Run: TestTeardown), (Name: 'large'; Run: TestLarge),
  (Name: 'symbols'; Run: TestTwoSymbols), (Name: 'honest'; Run: TestHonest), (Name: 'many'; Run: TestManyFiles),
  (Name: 'text'; Run: TestText), (Name: 'pytext'; Run: TestPythonText), (Name: 'validated'; Run: TestValidated),
  (Name: 'python'; Run: TestPython), (Name: 'kept'; Run: TestKept), (Name: 'views'; Run: TestViews), (Name: 'includes'; Run: TestIncludes),
  (Name: 'imports'; Run: TestImports), (Name: 'memory'; Run: TestMemory), (Name: 'basetext'; Run: TestBaseText), (Name: 'bases'; Run: TestBases));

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
