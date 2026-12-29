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

type TPart = record Name: String; Run: procedure end;
const Parts: array[0..18] of TPart = (
  (Name: 'gate'; Run: TestGate), (Name: 'names'; Run: TestNames), (Name: 'passive'; Run: TestPassive),
  (Name: 'analysis'; Run: TestAnalysis), (Name: 'interrupted'; Run: TestInterrupted), (Name: 'cancel'; Run: TestCancel),
  (Name: 'edit'; Run: TestEdit), (Name: 'faults'; Run: TestFaults), (Name: 'stuck'; Run: TestStuck),
  (Name: 'crash'; Run: TestCrash), (Name: 'teardown'; Run: TestTeardown), (Name: 'large'; Run: TestLarge),
  (Name: 'symbols'; Run: TestTwoSymbols), (Name: 'honest'; Run: TestHonest), (Name: 'many'; Run: TestManyFiles),
  (Name: 'text'; Run: TestText), (Name: 'pytext'; Run: TestPythonText), (Name: 'validated'; Run: TestValidated),
  (Name: 'python'; Run: TestPython));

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
