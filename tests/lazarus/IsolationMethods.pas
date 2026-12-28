// SPDX-License-Identifier: GPL-2.0-or-later
// Harness only. Short graph requests for the qualification of M8.3a, a discovery
// built from them, and the size check before clangd's incoming calls. Two
// answers that agree are called "agreed" here, never validated: both can be wrong.
unit IsolationMethods;

{$mode delphi}{$H+}

interface

uses Windows, Classes, SysUtils, Generics.Collections, fpjson, LspClient, LspSession, LspManager, LspDocuments, SpiderBroker, CandidateScan;

const
  DefinitionMethod = 'textDocument/definition';
  PrepareMethod = 'textDocument/prepareCallHierarchy';
  OutgoingMethod = 'callHierarchy/outgoingCalls';
  IncomingMethod = 'callHierarchy/incomingCalls';
  OutlineMethod = 'textDocument/documentSymbol';
  SymbolsMethod = 'workspace/symbol';
  ReferencesMethod = 'textDocument/references';
  // Only to check edges, see SemanticAst and SemanticBinding.
  TreeMethod = 'textDocument/ast';
  TokensMethod = 'textDocument/semanticTokens/full';
  HighlightMethod = 'textDocument/documentHighlight';

type
  TPlace = record
    Path: String;
    Line, Col: Integer; // as in the protocol: from zero, in UTF-16 units
    function Same(const Other: TPlace): Boolean;
    function Text: String;
  end;

  // One element of a reply, whatever its method.
  TReplyItem = record
    Name: String;
    Kind: Integer;
    At: TPlace;                 // of the name if the server gives it, else of the whole
    Line, Col, EndLine, EndCol: Integer; // the whole
    Sites: TArray<TPlace>;      // of the calls
    Raw: String;
  end;
  TReplyItems = TArray<TReplyItem>;

  TAnswer = record
    Outcome: TGraphOutcome;
    Items: TArray<String>;
    Seen: Integer;     // elements, also those the broker did not keep
    Bytes: Int64;      // body as it arrived, only with Measure
    Error: String;
    Origin: TGraphOrigin;
    function Ok: Boolean; // the whole reply is here; it may be empty
  end;

  { Method units }

  // Incomplete: nothing false, but not all that is expected.
  TVerdict = (vdRight, vdIncomplete, vdWrong, vdNoAnswer);
  PMethodUnit = ^TMethodUnit;
  // One request with its expected answer. Only the check reads what is expected.
  TMethodUnit = record
    Name, Method: String;
    Via: String;        // the open document whose server is asked
    About: TPlace;      // the position or, without one, the document
    Symbol: String;
    NeedsItem: Boolean; // Item is the first item of prepareCallHierarchy at About
    Want: TReplyItems;
    Weaker: TArray<TPlace>; // a declaration where a definition is wanted
    Params: function(U: PMethodUnit; const Item: String): String;
    Check: function(U: PMethodUnit; const Got: TReplyItems; out Why: String): TVerdict;
  end;

  { Running requests }

  TClosedLimits = record
    Bytes, IdleMs: Integer; // a closed file is read only below and after this
  end;

  TMethodRunner = class
  private
    FManager: TLspManager;
    FBroker: TGraphBroker;
    FBuffers: TDictionary<String, String>;
    FNames: TStringList; // open files, as given
    FStamps: TDictionary<String, String>;
    FAnswer: TAnswer;
    FArrived, FSized: Boolean;
    FLastDiskTick: QWord;
    procedure Setup(Session: TLspSession);
    function Read(const FileName: String; out Text: String): Boolean;
    procedure Receive(Ticket: Int64; Outcome: TGraphOutcome; Reply: TGraphReply);
    procedure Renew;
  public
    Root, ClangdPath, NodePath, PyrightPath: String;
    Index: Boolean;
    Closed: TClosedLimits;
    Measure: Boolean;    // a fresh broker for each request, so that Bytes is known
    Uncapped: Boolean;   // calibration only: incoming calls without a size check
    Stop: Boolean;       // nothing more is sent. What was sent is let finish, never cancelled.
    Asked: Integer;      // requests that reached a server
    Revision: Integer;   // grows with every file opened, edited or closed
    QuietMs, BatchMs: Integer;
    OnAnswer: procedure(const Method: String) of object;
    // Tests only: spoils an answer before anybody sees it.
    OnReply: procedure(const Method, Params: String; var Answer: TAnswer) of object;
    constructor Create(const ARoot: String);
    destructor Destroy; override;
    procedure Pump;
    function Open(const Path: String): TLspSession;
    procedure Close(const Path: String);
    procedure Edit(const Path, Text: String);
    function IsOpen(const Path: String): Boolean;
    function TextOf(const Path: String): String; // the open buffer, else the disk
    // No server is told when a closed file changes, so it may go on answering from
    // the old text. NoteDisk comes before the first Open.
    procedure NoteDisk(const Files: TArray<String>);
    function SameOnDisk(const Path: String): Boolean;
    function Unsaved: TArray<TScanBuffer>;
    // An unsaved header of clangd's language, or ''. While there is one, answers may
    // agree and still describe the saved text, so they confirm nothing.
    function UnsavedHeader: String;
    function Ask(const Method, Params, Via: String; const Origin: TGraphOrigin; Quiet: Integer = -1): TAnswer; overload;
    function Ask(const Method, Params, Via: String): TAnswer; overload;
    function Outline(const Path, Via: String; out Why: String; out Items: TReplyItems): Boolean;
    function Run(const U: TMethodUnit; out Why: String): TVerdict;
    property Broker: TGraphBroker read FBroker;
    property Manager: TLspManager read FManager;
  end;

  { Size check for clangd's incoming calls }

  TSizeBound = record
    Callers: Integer;
    Bytes: Int64;
    ServerLimit: Integer; // clangd's --limit-references
    class function Standard: TSizeBound; static;
  end;

  TSizeVerdict = (svSmall, svTooMany, svUnknown);
  TSizeCheck = record
    Verdict: TSizeVerdict;
    TextHits: Integer;    // the name in the text of all files, at most the bound
    References: Integer;  // -1: not asked
    CheckBytes: Int64;    // reply of the check itself, with Measure
    Predicted: Int64;     // bytes of the incoming calls
    Why: String;
  end;

  // Text first, without the server, then references. The larger count decides:
  // an index still being built knows too few uses, a macro hides them from the text.
  function CheckSize(Runner: TMethodRunner; const At: TPlace; const Name: String; const Files: TArray<String>;
    const Bound: TSizeBound; WithText: Boolean = True): TSizeCheck;
  function PredictIncoming(Callers: Integer; UriLength: Integer): Int64;
  // Goes to the server only after a check that gave svSmall.
  function SizedIncoming(Runner: TMethodRunner; const At: TPlace; const Check: TSizeCheck; out Answer: TAnswer): Boolean;

type
  { Discovery from one symbol }

  TGapKind = (gpCallersNotSearched, gpOtherNames, gpModuleLevel, gpIndirect, gpTooManyCallers, gpFileNotRead, gpFileUnexplained,
    gpNoAnswer, gpNotAgreed, gpUnsavedHeader, gpRequestLimit, gpStopped, gpNotReported);
  TGap = record Kind: TGapKind; Path, Detail: String end;

  TFoundCall = record
    Owner: String;   // the innermost function around the call
    OwnerAt, Site, Target: TPlace;
    TargetName: String;
    Agreed: Boolean; // definition at the call names the same single target
  end;

  TDiscovery = class
  private
    FRunner: TMethodRunner;
    FPath: String;
    FAt: TPlace;
    FOutlines: TDictionary<String, TReplyItems>;
    FFirst: Integer;
    FCallersDone: Boolean;
    function May(const Path: String): Boolean;
    function Functions(const Path: String; out Items: TReplyItems): Boolean;
    function Owner(const Path: String; const Site: TPlace; out Item: TReplyItem): Boolean;
    function Prepared(const Path: String; const Item: TReplyItem; out Reply: TAnswer; out At: TPlace): Boolean;
    function Outgoing(const Path: String; const Item: TReplyItem; out At: TPlace; out Calls: TReplyItems): Boolean;
    function Record1(const Path: String; const Site: TPlace; const Target: TReplyItem; out Call: TFoundCall): Boolean;
    procedure CallersIn(const Item: TScanItem);
  public
    Focus: TPlace; // of the name, as the server gave it
    FocusName: String;
    Calls, Callers: TList<TFoundCall>;
    Gaps: TList<TGap>;
    Files: TArray<String>; // those the text search chose
    MaxRequests: Integer;
    constructor Create(Runner: TMethodRunner; const At: TPlace);
    destructor Destroy; override;
    procedure Gap(Kind: TGapKind; const Path, Detail: String);
    function HasGap(Kind: TGapKind): Boolean;
    procedure Outward;
    // Python. Each chosen file is asked for the calls of its functions.
    procedure SearchCallers(const Sources: TArray<String>; const Limits: TScanLimits);
    // clangd answers only for open files, so there its index has to do it.
    procedure SizedCallers(const Sources: TArray<String>; const Bound: TSizeBound);
    // Must be the last step: says what was not looked for.
    procedure Finish;
    // What may be said. An empty list never becomes "no callers" or "no calls".
    function CallersText: String;
    function CallsText: String;
  end;

const
  GapName: array[TGapKind] of String = ('callers not searched', 'callers by other names not searched',
    'calls outside functions not reported', 'calls through values not reported', 'too many callers', 'file not read', 'name in the file not explained',
    'no answer', 'definition does not agree', 'unsaved header', 'request limit', 'stopped', 'calls in the text not reported');
  // Part of every answer. Nothing in the text or in a reply gives these a place.
  NotCovered = 'also not covered: uses of a function that do not call it, and calls that nothing in the text stands for, ' +
    'like constructors, destructors, operators and what a library calls back';
  VerdictName: array[TVerdict] of String = ('right', 'incomplete', 'wrong', 'no answer');
  OutcomeText: array[TGraphOutcome] of String = ('answered', 'empty', 'capped', 'error', 'invalid', 'oversized',
    'overloaded', 'cancelled', 'preempted', 'stale', 'timed out', 'unsupported', 'unavailable', 'disconnected', 'deferred');

function PlaceOf(const Path: String; Line, Col: Integer): TPlace;
function ReadItems(const Answer: TAnswer): TReplyItems;
function PositionParams(const At: TPlace; const More: String = ''): String;
function DocumentParams(const Path: String): String;
function ItemParams(const Item: String): String;
// Which methods may go to which server. Pyright gets only short ones.
function MethodPermit(Session: TLspSession; const Method: String): Boolean;
// All units of one project of matrix.json (folder of the matrix, '40/python').
function MatrixUnits(const Folder, Project: String): TArray<TMethodUnit>;
function ScanAll(const Files: TArray<String>; const Name: String; const Open: TArray<TScanBuffer>;
  const Limits: TScanLimits; Runner: TMethodRunner): TArray<TScanItem>;

implementation

uses Forms, StrUtils, FpcJsonAccess, FpcFiles, EditorPositions, ClangdSupport, PyrightSupport
  {$IFNDEF NO_LIVE_SCENARIOS}, IsolationShort{$ENDIF};

const FunctionKinds = [6, 7, 9, 12]; // method, property of Python, constructor, function

{ Places and replies }

function PlaceOf(const Path: String; Line, Col: Integer): TPlace;
begin
  Result.Path := Path;
  Result.Line := Line;
  Result.Col := Col;
end;

function TPlace.Same(const Other: TPlace): Boolean;
begin
  Result := (Line = Other.Line) and (Col = Other.Col) and SameFileName(ExpandFileName(Path), ExpandFileName(Other.Path));
end;

function TPlace.Text: String;
begin
  Result := Format('%s:%d:%d', [ExtractFileName(Path), Line, Col]);
end;

function TAnswer.Ok: Boolean;
begin
  Result := Outcome in [goAnswered, goEmpty];
end;

function ReadItem(const Text: String): TReplyItem;
var V, Span, Part: TJSONData; O, Body: TJSONObject; I: Integer; Uri: String;
begin
  Result := Default(TReplyItem);
  Result.Raw := Text;
  V := GetJSON(Text, True);
  try
    if not (V is TJSONObject) then raise Exception.Create('reply item is no object');
    O := TJSONObject(V);
    Body := O;
    if O.Find('to') is TJSONObject then Body := O.Objects['to']
    else if O.Find('from') is TJSONObject then Body := O.Objects['from']
    else if O.Find('location') is TJSONObject then Body := O.Objects['location'];
    if Body.Find('name') <> nil then Result.Name := Body.Get('name', '') else Result.Name := O.Get('name', '');
    Result.Kind := Body.Get('kind', O.Get('kind', 0));
    Uri := Body.Get('uri', Body.Get('targetUri', ''));
    if Uri <> '' then Result.At.Path := UriToPath(Uri);
    Span := Body.Find('range');
    if Span = nil then Span := Body.Find('targetRange');
    if Span = nil then raise Exception.Create('reply item without a range');
    Result.Line := Span.FindPath('start.line').AsInteger;
    Result.Col := Span.FindPath('start.character').AsInteger;
    Result.EndLine := Span.FindPath('end.line').AsInteger;
    Result.EndCol := Span.FindPath('end.character').AsInteger;
    Part := Body.Find('selectionRange');
    if Part = nil then Part := Body.Find('targetSelectionRange');
    if Part <> nil then Span := Part;
    Result.At.Line := Span.FindPath('start.line').AsInteger;
    Result.At.Col := Span.FindPath('start.character').AsInteger;
    Part := O.Find('fromRanges');
    if Part <> nil then
      for I := 0 to Part.Count - 1 do begin
        SetLength(Result.Sites, I + 1);
        // Of the caller. Outgoing calls do not repeat its file, so the reader adds it.
        if O.Find('from') <> nil then Result.Sites[I].Path := Result.At.Path;
        Result.Sites[I].Line := Part.Items[I].FindPath('start.line').AsInteger;
        Result.Sites[I].Col := Part.Items[I].FindPath('start.character').AsInteger;
      end;
  finally V.Free end;
end;

function ReadItems(const Answer: TAnswer): TReplyItems;
var I: Integer;
begin
  SetLength(Result, Length(Answer.Items));
  for I := 0 to High(Result) do Result[I] := ReadItem(Answer.Items[I]);
end;

function Document(const Path: String): String;
begin
  Result := '"textDocument":{"uri":"' + PathToUri(Path) + '"}';
end;

function PositionParams(const At: TPlace; const More: String): String;
begin
  Result := Format('{%s,"position":{"line":%d,"character":%d}%s}', [Document(At.Path), At.Line, At.Col, More]);
end;

function DocumentParams(const Path: String): String;
begin
  Result := '{' + Document(Path) + '}';
end;

function ItemParams(const Item: String): String;
begin
  Result := '{"item":' + Item + '}';
end;

function MethodPermit(Session: TLspSession; const Method: String): Boolean;
begin
  Result := MatchStr(Method, [DefinitionMethod, PrepareMethod, OutgoingMethod, OutlineMethod, SymbolsMethod, HighlightMethod]) or
    (Session is TClangd) and MatchStr(Method, [ReferencesMethod, IncomingMethod, TreeMethod, TokensMethod]);
end;

{ Method units }

function UnitAtPosition(U: PMethodUnit; const Item: String): String;
begin Result := PositionParams(U.About) end;

function UnitDocument(U: PMethodUnit; const Item: String): String;
begin Result := DocumentParams(U.About.Path) end;

function UnitItem(U: PMethodUnit; const Item: String): String;
begin Result := ItemParams(Item) end;

function UnitQuery(U: PMethodUnit; const Item: String): String;
begin Result := '{"query":"' + U.Symbol + '"}' end;

function CheckDefinition(U: PMethodUnit; const Got: TReplyItems; out Why: String): TVerdict;
var P: TPlace;
begin
  Why := '';
  if Length(Got) = 0 then begin Why := 'no target'; Exit(vdIncomplete) end;
  if Length(Got) > 1 then begin Why := IntToStr(Length(Got)) + ' targets'; Exit(vdWrong) end;
  if Got[0].At.Same(U.Want[0].At) then Exit(vdRight);
  Why := 'target ' + Got[0].At.Text;
  for P in U.Weaker do
    if Got[0].At.Same(P) then begin Why := 'only the declaration'; Exit(vdIncomplete) end;
  Result := vdWrong;
end;

function CheckPrepare(U: PMethodUnit; const Got: TReplyItems; out Why: String): TVerdict;
begin
  Why := '';
  if Length(Got) = 0 then begin Why := 'no item'; Exit(vdIncomplete) end;
  if (Length(Got) = 1) and (Got[0].Name = U.Want[0].Name) and Got[0].At.Same(U.Want[0].At) then Exit(vdRight);
  Why := Format('%d items, first %s at %s', [Length(Got), Got[0].Name, Got[0].At.Text]);
  Result := vdWrong;
end;

function CheckOutgoing(U: PMethodUnit; const Got: TReplyItems; out Why: String): TVerdict;
var W, G: TReplyItem; Found, Weak: Boolean; P: TPlace; I: Integer;
begin
  Why := '';
  Result := vdRight;
  for W in U.Want do begin
    Found := False;
    for G in Got do begin
      if G.Name <> W.Name then Continue;
      Weak := False;
      for P in U.Weaker do Weak := Weak or G.At.Same(P);
      if not G.At.Same(W.At) and not Weak then Continue;
      Found := Length(G.Sites) = Length(W.Sites);
      for I := 0 to High(W.Sites) do
        Found := Found and (G.Sites[I].Line = W.Sites[I].Line) and (G.Sites[I].Col = W.Sites[I].Col);
      if Found and Weak then begin Why := 'only the declaration'; Result := vdIncomplete end;
    end;
    if not Found then begin Why := 'missing ' + W.Name; Result := vdIncomplete end;
  end;
  if Length(Got) > Length(U.Want) then begin Why := 'more callees than there are'; Exit(vdWrong) end;
  for G in Got do begin
    Found := False;
    for W in U.Want do Found := Found or (W.Name = G.Name);
    if not Found then begin Why := 'false callee ' + G.Name; Exit(vdWrong) end;
  end;
end;

function CheckOutline(U: PMethodUnit; const Got: TReplyItems; out Why: String): TVerdict;
var Lines: TDictionary<String, Integer>; G, W: TReplyItem; Line, Missing: Integer;
begin
  Why := '';
  Missing := 0;
  Lines := TDictionary<String, Integer>.Create;
  try
    for G in Got do if G.Kind in FunctionKinds then begin
      if Lines.ContainsKey(G.Name) then begin Why := 'twice ' + G.Name; Exit(vdWrong) end;
      Lines.Add(G.Name, G.Line);
    end;
    for W in U.Want do
      if not Lines.TryGetValue(W.Name, Line) then Inc(Missing)
      else if Line <> W.At.Line then begin Why := 'misplaced ' + W.Name; Exit(vdWrong) end;
    if Lines.Count + Missing > Length(U.Want) then begin Why := 'functions that do not exist'; Exit(vdWrong) end;
  finally Lines.Free end;
  if Missing = 0 then Exit(vdRight);
  Why := Format('%d of %d functions missing', [Missing, Length(U.Want)]);
  Result := vdIncomplete;
end;

function CheckSymbols(U: PMethodUnit; const Got: TReplyItems; out Why: String): TVerdict;
var G: TReplyItem;
begin
  Why := 'not among ' + IntToStr(Length(Got));
  Result := vdIncomplete;
  for G in Got do
    if G.Name = U.Symbol then begin
      if (G.Line <> U.Want[0].At.Line) or not SameFileName(ExpandFileName(G.At.Path), ExpandFileName(U.Want[0].At.Path)) then begin
        Why := 'misplaced at ' + G.At.Text;
        Exit(vdWrong);
      end;
      Why := '';
      Result := vdRight;
    end;
end;

function MatrixUnits(const Folder, Project: String): TArray<TMethodUnit>;
var Matrix: TJSONData; P, Targets, T: TJSONObject; Root, Entry, Name: String; I, K, N: Integer; U, Base: TMethodUnit;
    Item: TReplyItem; Caller: TJSONArray; Outlines: TDictionary<String, TReplyItems>; List: TReplyItems; Path: String;

  function At(const A: TJSONArray): TPlace;
  begin
    Result := PlaceOf(Root + StringReplace(A.Strings[0], '/', '\', [rfReplaceAll]), A.Integers[1], A.Integers[2]);
  end;

  procedure Add(const Unit_: TMethodUnit);
  begin
    SetLength(Result, Length(Result) + 1);
    Result[High(Result)] := Unit_;
  end;

begin
  Result := nil;
  Outlines := TDictionary<String, TReplyItems>.Create;
  Matrix := GetJSON(TFile.ReadAllText(Folder + 'matrix.json'), True);
  try
    P := TJSONObject(TJSONObject(Matrix).Objects['projects'].Find(Project));
    if P = nil then raise Exception.Create('no project ' + Project);
    Root := Folder + StringReplace(P.Get('root', ''), '/', '\', [rfReplaceAll]) + '\';
    Entry := Root + P.Get('entry', '');
    Targets := P.Objects['targets'];
    for I := 0 to Targets.Count - 1 do begin
      Name := Targets.Names[I];
      T := TJSONObject(Targets.Items[I]);
      for K := 0 to T.Arrays['callers'].Count - 1 do begin
        Caller := T.Arrays['callers'].Arrays[K];
        // Each caller has a line of its own and its name at column 4.
        Item := Default(TReplyItem);
        Item.Name := Caller.Strings[3];
        Item.At := At(Caller);
        Item.At.Col := 4;
        if not Outlines.TryGetValue(LowerCase(Item.At.Path), List) then List := nil;
        SetLength(List, Length(List) + 1);
        List[High(List)] := Item;
        Outlines.AddOrSetValue(LowerCase(Item.At.Path), List);
        if K > 0 then Continue;

        Base := Default(TMethodUnit);
        Base.Via := Entry;
        Base.Symbol := Name;
        SetLength(Base.Want, 1);
        Base.Want[0].Name := Name;
        Base.Want[0].At := At(T.Arrays['definition']);
        if T.Find('declaration') <> nil then Base.Weaker := TArray<TPlace>.Create(At(T.Arrays['declaration']));
        U := Base;
        U.Name := 'definition-' + Name;
        U.Method := DefinitionMethod;
        U.About := At(Caller);
        U.Params := UnitAtPosition;
        U.Check := CheckDefinition;
        Add(U);
        U := Base;
        U.Name := 'outgoing-' + Item.Name;
        U.Method := OutgoingMethod;
        U.About := Item.At;
        U.NeedsItem := True;
        U.Want := Copy(Base.Want);
        U.Want[0].Sites := TArray<TPlace>.Create(At(Caller));
        U.Params := UnitItem;
        U.Check := CheckOutgoing;
        Add(U);
        U.Name := 'prepare-' + Item.Name;
        U.Method := PrepareMethod;
        U.NeedsItem := False;
        U.Weaker := nil;
        U.Want := TReplyItems.Create(Item);
        U.Params := UnitAtPosition;
        U.Check := CheckPrepare;
        Add(U);
      end;
      // The last caller is in a file that is not open.
      U := Default(TMethodUnit);
      U.Name := 'symbols-' + Item.Name;
      U.Method := SymbolsMethod;
      U.Via := Entry;
      U.About := Item.At;
      U.Symbol := Item.Name;
      U.Want := TReplyItems.Create(Item);
      U.Params := UnitQuery;
      U.Check := CheckSymbols;
      Add(U);
    end;
    Item := Default(TReplyItem);
    Item.Name := P.Objects['edit'].Get('caller', '');
    Item.At := PlaceOf(Entry, 1, 4);
    List := Outlines[LowerCase(Entry)];
    SetLength(List, Length(List) + 1);
    List[High(List)] := Item;
    Outlines[LowerCase(Entry)] := List;
    N := 0;
    for I := 0 to P.Arrays['files'].Count - 1 do begin
      Path := Root + StringReplace(P.Arrays['files'].Strings[I], '/', '\', [rfReplaceAll]);
      if not Outlines.TryGetValue(LowerCase(Path), List) then Continue;
      if not SameText(Path, Entry) then begin
        Inc(N);
        if N > 2 then Continue;
      end;
      U := Default(TMethodUnit);
      U.Name := 'outline-' + ExtractFileName(Path);
      U.Method := OutlineMethod;
      U.Via := Entry;
      U.About := PlaceOf(Path, 0, 0);
      U.Want := List;
      U.Params := UnitDocument;
      U.Check := CheckOutline;
      Add(U);
    end;
  finally
    Matrix.Free;
    Outlines.Free;
  end;
end;

{ Optional test-only stage trace. Unlike the message log, lsWritten is
  recorded after the pipe write and lsFrame after the reader receives a frame.
  IDs belong to a connection; use a single-server fixture to correlate them. }
const TraceCapacity = 65536;
type TStageRow = record
  Tick: QWord;
  Id, Thread, Ready: Integer;
  Stage: TLspStage;
  Bytes: Int64;
end;
var StageRows: array[0..TraceCapacity - 1] of TStageRow;
  StageCount, StageEnabled, StageActive: LongInt;
  StageFile: String;
  StageOwner: TObject;
  StageUsed: Boolean; // trace the first runner only

procedure TraceStage(Stage: TLspStage; Id: Integer; Bytes: Int64);
var I: LongInt;
begin
  if Id <= 0 then Exit;
  InterlockedIncrement(StageActive);
  try
    if InterlockedCompareExchange(StageEnabled, 0, 0) = 0 then Exit;
    I := InterlockedIncrement(StageCount) - 1;
    if I >= TraceCapacity then Exit;
    StageRows[I].Tick := GetTickCount64;
    StageRows[I].Id := Id;
    StageRows[I].Thread := GetCurrentThreadId;
    StageRows[I].Stage := Stage;
    StageRows[I].Bytes := Bytes;
    InterlockedExchange(StageRows[I].Ready, 1); // publish the completed row
  finally
    InterlockedDecrement(StageActive);
  end;
end;

procedure SaveStageTrace;
const Names: array[TLspStage] of String = ('queued','written','frame','parsed','dispatch','handled','freed');
var H: THandle; Stream: THandleStream; I, N: Integer; Row: String;
  procedure WriteRow(const Text: String);
  begin
    if Length(Text) > 0 then Stream.WriteBuffer(Text[1], Length(Text));
  end;
begin
  N := InterlockedCompareExchange(StageCount, 0, 0);
  if N > TraceCapacity then N := TraceCapacity;
  H := CreateFileW(PWideChar(UTF8Decode(StageFile)), GENERIC_WRITE, FILE_SHARE_READ, nil,
    CREATE_NEW, FILE_ATTRIBUTE_NORMAL, 0);
  if H = INVALID_HANDLE_VALUE then RaiseLastOSError; // preserve existing evidence
  Stream := THandleStream.Create(H);
  try
    for I := 0 to N - 1 do
      if InterlockedCompareExchange(StageRows[I].Ready, 0, 0) = 1 then
        with StageRows[I] do begin
          Row := IntToStr(Tick) + ' ' + IntToStr(Id) + ' ' + Names[Stage] + ' ' +
            IntToStr(Bytes) + ' thread=' + IntToStr(Thread) + LineEnding;
          WriteRow(Row);
        end
      else WriteRow('unpublished row ' + IntToStr(I) + LineEnding);
    if InterlockedCompareExchange(StageCount, 0, 0) > TraceCapacity then WriteRow('truncated' + LineEnding);
    if InterlockedCompareExchange(StageActive, 0, 0) <> 0 then WriteRow('incomplete active callbacks' + LineEnding);
  finally
    Stream.Free;
    CloseHandle(H);
  end;
end;

{ Running requests }

constructor TMethodRunner.Create(const ARoot: String);
begin
  inherited Create;
  Root := ARoot;
  if not StageUsed then begin
    StageFile := GetEnvironmentVariable('LAPIS_STAGE_TRACE');
    if StageFile <> '' then begin
      StageOwner := Self;
      StageUsed := True;
      StageCount := 0;
      FillChar(StageRows, SizeOf(StageRows), 0);
      // The callback remains installed until process exit. A late transport
      // thread can safely call it after this runner has disabled recording.
      LspProbe := TraceStage;
      InterlockedExchange(StageEnabled, 1);
    end;
  end;
  FBuffers := TDictionary<String, String>.Create;
  FNames := TStringList.Create;
  FStamps := TDictionary<String, String>.Create;
  FManager := TLspManager.Create(Setup);
  Closed.Bytes := 10000; // the review saw 23 ms for 10 KB and 69 ms for 50 KB
  Closed.IdleMs := 2000;
  BatchMs := 60000;
  Renew;
end;

destructor TMethodRunner.Destroy;
var I: Integer;
begin
  FBroker.Free;
  FManager.Free;
  try
    if StageOwner = Self then begin
      InterlockedExchange(StageEnabled, 0);
      // No later callback can write. Wait briefly for an active callback.
      for I := 1 to 100 do begin
        if InterlockedCompareExchange(StageActive, 0, 0) = 0 then Break;
        Sleep(1);
      end;
      try
        SaveStageTrace;
      finally
        StageFile := '';
        StageOwner := nil;
      end;
    end;
  finally
    FBuffers.Free;
    FNames.Free;
    FStamps.Free;
  end;
end;

procedure TMethodRunner.Renew;
begin
  FreeAndNil(FBroker);
  FBroker := TGraphBroker.Create(FManager, MethodPermit, False);
  // Functional runs. Only the lead's measurements use the real pace.
  FBroker.Limits.StartsPerSecond := 1000000;
  FBroker.Limits.RestMs := 0;
  FBroker.Limits.DiagnosticsMs := 0;
end;

procedure TMethodRunner.Setup(Session: TLspSession);
begin
  Session.ReadBuffer := Read;
  if Session is TClangd then begin
    Session.ServerPath := ClangdPath;
    TClangd(Session).BackgroundIndex := Index;
    TClangd(Session).IgnoreCMake := True;
  end else if Session is TPyright then begin
    Session.ServerPath := NodePath;
    TPyright(Session).ScriptPath := PyrightPath;
  end;
end;

function TMethodRunner.Read(const FileName: String; out Text: String): Boolean;
begin
  Result := FBuffers.TryGetValue(LowerCase(ExpandFileName(FileName)), Text);
end;

procedure TMethodRunner.Pump;
var Now: QWord;
begin
  Application.ProcessMessages;
  CheckSynchronize(1);
  // Match the IDE's one-second disk timer. A watcher remains unsettled until
  // TakeFileChanges drains it, even when no document request is pending.
  Now := GetTickCount64;
  if Now - FLastDiskTick >= 1000 then begin
    FLastDiskTick := Now;
    if FManager.TakeFileChanges then LspFilesChanged;
  end;
  FBroker.Tick;
end;

function TMethodRunner.Open(const Path: String): TLspSession;
var Kind: TLspSessionClass; T: QWord;
begin
  Inc(Revision);
  FBuffers.AddOrSetValue(LowerCase(ExpandFileName(Path)), TFile.ReadAllText(Path));
  if FNames.IndexOf(Path) < 0 then FNames.Add(Path);
  if TPyright.LanguageId(Path) <> '' then Kind := TPyright else Kind := TClangd;
  Result := FManager.Bind(Path, Root, Kind);
  T := GetTickCount64 + 30000;
  while ((Result.State <> csReady) or not Result.Synchronized) and (GetTickCount64 < T) do Pump;
  if Result.State <> csReady then raise Exception.Create('FAIL no server for ' + Path);
  if Result.Encoding <> lpeUtf16 then raise Exception.Create('FAIL positions are not in UTF-16 units');
end;

procedure TMethodRunner.Close(const Path: String);
begin
  Inc(Revision);
  FManager.Close(Path);
  FBuffers.Remove(LowerCase(ExpandFileName(Path)));
  FNames.Delete(FNames.IndexOf(Path));
end;

procedure TMethodRunner.Edit(const Path, Text: String);
begin
  Inc(Revision);
  FBuffers.AddOrSetValue(LowerCase(ExpandFileName(Path)), Text);
  FManager.Find(Path).DocumentChanged(Path);
end;

function TMethodRunner.IsOpen(const Path: String): Boolean;
begin
  Result := FBuffers.ContainsKey(LowerCase(ExpandFileName(Path)));
end;

function TMethodRunner.TextOf(const Path: String): String;
begin
  if not Read(Path, Result) then Result := TFile.ReadAllText(Path);
end;

function DiskStamp(const Path: String): String;
var F: TSearchRec;
begin
  Result := '';
  if FindFirst(Path, faAnyFile, F) = 0 then
    Result := Format('%d %d %d', [F.Size, F.FindData.ftLastWriteTime.dwHighDateTime, F.FindData.ftLastWriteTime.dwLowDateTime]);
  SysUtils.FindClose(F);
end;

procedure TMethodRunner.NoteDisk(const Files: TArray<String>);
var Path: String;
begin
  for Path in Files do FStamps.AddOrSetValue(LowerCase(ExpandFileName(Path)), DiskStamp(Path));
end;

function TMethodRunner.SameOnDisk(const Path: String): Boolean;
var Stamp: String;
begin
  Result := FStamps.TryGetValue(LowerCase(ExpandFileName(Path)), Stamp) and (Stamp <> '') and (Stamp = DiskStamp(Path));
end;

function TMethodRunner.Unsaved: TArray<TScanBuffer>;
var I, N: Integer;
begin
  SetLength(Result, FNames.Count);
  N := 0;
  for I := 0 to FNames.Count - 1 do begin
    Result[N].Path := FNames[I];
    Result[N].Text := TextOf(FNames[I]);
    if not FileExists(FNames[I]) or (Result[N].Text <> TFile.ReadAllText(FNames[I])) then Inc(N);
  end;
  SetLength(Result, N);
end;

function TMethodRunner.UnsavedHeader: String;
var B: TScanBuffer;
begin
  for B in Unsaved do
    if (TClangd.LanguageId(B.Path) <> '') and not MatchText(ExtractFileExt(B.Path), ['.c', '.cpp', '.cc', '.cxx']) then Exit(B.Path);
  Result := '';
end;

procedure TMethodRunner.Receive(Ticket: Int64; Outcome: TGraphOutcome; Reply: TGraphReply);
begin
  FAnswer.Outcome := Outcome;
  if Reply <> nil then begin
    FAnswer.Items := Copy(Reply.Items);
    FAnswer.Seen := Reply.Seen;
    FAnswer.Error := Reply.Error;
    FAnswer.Origin := Reply.Origin;
  end;
  FArrived := True;
end;

function TMethodRunner.Ask(const Method, Params, Via: String): TAnswer;
begin
  Result := Ask(Method, Params, Via, Default(TGraphOrigin));
end;

function TMethodRunner.Ask(const Method, Params, Via: String; const Origin: TGraphOrigin; Quiet: Integer): TAnswer;
var I: TGraphIntent; Token: Int64; Before: Integer; S: TLspSession; Trace: String; Began, LastProbe: QWord; Hold: TGraphHold;
begin
  FAnswer := Default(TAnswer);
  FAnswer.Outcome := goCancelled;
  if Stop then Exit(FAnswer);
  if (Method = IncomingMethod) and not FSized and not Uncapped then begin
    FAnswer.Outcome := goUnsupported;
    Exit(FAnswer);
  end;
  if Measure then Renew;
  if Quiet < 0 then Quiet := QuietMs;
  FBroker.Limits.QuietMs := Quiet;
  FBroker.Limits.BatchMs := BatchMs;
  FBroker.Limits.RequestMs := BatchMs; // a time limit would cancel
  Before := FBroker.Stats.Started;
  Token := FBroker.BeginDeepBatch(1);
  I := Default(TGraphIntent);
  I.Method := Method;
  I.Path := Via;
  I.Params := Params;
  I.Focus := True;
  I.Origin := Origin;
  I.Receiver := Receive;
  FArrived := False;
  if FBroker.SubmitDeep(Token, I) = 0 then raise Exception.Create('FAIL the broker takes no request');
  Trace := GetEnvironmentVariable('LAPIS_BROKER_TRACE');
  Began := GetTickCount64;
  LastProbe := Began;
  Hold := ghIdle;
  while not FArrived do begin
    if (Trace <> '') and (GetTickCount64 - LastProbe >= 100) then begin
      Hold := FBroker.Hold;
      LastProbe := GetTickCount64;
    end;
    Pump;
  end;
  Inc(Asked, FBroker.Stats.Started - Before);
  // Optional test instrumentation. Record whether a timed-out request was ever
  // started, and why the broker could not start another one.
  if (Trace <> '') and (FAnswer.Outcome = goTimedOut) then begin
    S := FManager.Find(Via);
    if S <> nil then
      WriteLn(Format('%d %s via=%s started=%d hold=%d state=%d sync=%s quiet=%s pending=%d owed=%d',
        [GetTickCount64, Method, Via, FBroker.Stats.Started - Before, Ord(Hold), Ord(S.State),
         BoolToStr(S.Synchronized, True), BoolToStr(S.Quiet, True), S.Pending, S.SideOwed]))
    else WriteLn(Format('%d %s via=%s no session', [GetTickCount64, Method, Via]));
  end;

  if Measure then FAnswer.Bytes := FBroker.Stored.Peak;
  if Assigned(OnReply) then OnReply(Method, Params, FAnswer);
  Result := FAnswer;
  if Assigned(OnAnswer) then OnAnswer(Method);
end;

function SizeOnDisk(const Path: String): Int64;
var F: TSearchRec;
begin
  Result := -1;
  if FindFirst(Path, faAnyFile, F) = 0 then Result := F.Size;
  SysUtils.FindClose(F);
end;

function TMethodRunner.Outline(const Path, Via: String; out Why: String; out Items: TReplyItems): Boolean;
var A: TAnswer; Quiet: Integer; Size: Int64;
begin
  Items := nil;
  Result := False;
  Quiet := -1;
  if not IsOpen(Path) then begin
    if FManager.Find(Via) is TClangd then begin Why := 'clangd answers only for open files'; Exit end;
    Size := SizeOnDisk(Path);
    if Size < 0 then begin Why := 'missing'; Exit end;
    if Size > Closed.Bytes then begin Why := Format('%d bytes, over the limit for closed files', [Size]); Exit end;
    Quiet := Closed.IdleMs;
  end;
  A := Ask(OutlineMethod, DocumentParams(Path), Via, Default(TGraphOrigin), Quiet);
  Why := OutcomeText[A.Outcome];
  if A.Error <> '' then Why := A.Error;
  Result := A.Outcome = goAnswered;
  // Pyright answers with an empty list for a file it does not know yet. That is
  // not the same as a file without functions, but looks the same.
  if A.Outcome = goEmpty then Why := 'empty outline';
  if Result then Items := ReadItems(A);
end;

function TMethodRunner.Run(const U: TMethodUnit; out Why: String): TVerdict;
var A: TAnswer; Item: String; Origin: TGraphOrigin;
begin
  Item := '';
  Origin := Default(TGraphOrigin);
  if U.NeedsItem then begin
    A := Ask(PrepareMethod, PositionParams(U.About), U.Via);
    if A.Outcome <> goAnswered then begin Why := 'prepare ' + OutcomeText[A.Outcome] + ' ' + A.Error; Exit(vdNoAnswer) end;
    Item := A.Items[0];
    Origin := A.Origin;
  end;
  A := Ask(U.Method, U.Params(@U, Item), U.Via, Origin);
  if not A.Ok then begin Why := OutcomeText[A.Outcome] + ' ' + A.Error; Exit(vdNoAnswer) end;
  Result := U.Check(@U, ReadItems(A), Why);
end;

{ Size check }

class function TSizeBound.Standard: TSizeBound;
begin
  Result.Callers := 200;
  Result.Bytes := 100000;
  Result.ServerLimit := ClangdReferenceLimit;
end;

function ScanAll(const Files: TArray<String>; const Name: String; const Open: TArray<TScanBuffer>;
  const Limits: TScanLimits; Runner: TMethodRunner): TArray<TScanItem>;
var Scan: TCandidateScan; Part: TArray<TScanItem>; Item: TScanItem; N: Integer;
begin
  SetLength(Result, Length(Files));
  N := 0;
  Scan := TCandidateScan.Create(Files, Name, Open, Limits);
  try
    while Scan.Take(64, Part) do begin
      for Item in Part do begin Result[N] := Item; Inc(N) end;
      if Runner <> nil then begin
        if Runner.Stop then Scan.Cancel;
        Runner.Pump;
      end;
    end;
  finally Scan.Free end;
end;

// 23.1.7 writes about 310 bytes for a caller besides its URI and its name. The
// name is not known before, so 64 are assumed for it. A longer one breaks this.
function PredictIncoming(Callers, UriLength: Integer): Int64;
begin
  Result := 40 + Int64(Callers) * (330 + 64 + UriLength);
end;

function CheckSize(Runner: TMethodRunner; const At: TPlace; const Name: String; const Files: TArray<String>;
  const Bound: TSizeBound; WithText: Boolean): TSizeCheck;
var Limits: TScanLimits; Item: TScanItem; A: TAnswer; Uri, Here: Integer; R: TReplyItem;

  // True: too many already.
  function Over(Count: Integer; const What: String): Boolean;
  begin
    Result := (Count >= Bound.Callers) or (PredictIncoming(Count, Uri) > Bound.Bytes);
    CheckSize.Predicted := PredictIncoming(Count, Uri);
    if not Result then Exit;
    CheckSize.Verdict := svTooMany;
    CheckSize.Why := Format('at least %d %s', [Count, What]);
  end;

begin
  Result := Default(TSizeCheck);
  Result.Verdict := svUnknown;
  Result.References := -1;
  Uri := Length(PathToUri(At.Path));
  if WithText then begin
    Limits := TScanLimits.Standard;
    Limits.Hits := Bound.Callers;
    for Item in ScanAll(Files, Name, Runner.Unsaved, Limits, Runner) do begin
      Inc(Result.TextHits, Item.Hits);
      if Item.State = ssAsk then begin
        if Length(PathToUri(Item.Path)) > Uri then Uri := Length(PathToUri(Item.Path));
      end else if (Item.State <> ssNoMatch) and (Item.State <> ssHitLimit) and (Result.Why = '') then
        Result.Why := ExtractFileName(Item.Path) + ' not searched: ' + ScanStateName[Item.State];
    end;
    if Over(Result.TextHits, 'occurrences in the text') then Exit;
    if Result.Why <> '' then Exit;
  end;
  A := Runner.Ask(ReferencesMethod, PositionParams(At, ',"context":{"includeDeclaration":true}'), At.Path);
  Result.CheckBytes := A.Bytes;
  if not (A.Outcome in [goAnswered, goCapped]) then begin
    Result.Why := 'references: ' + OutcomeText[A.Outcome] + ' ' + A.Error;
    Exit;
  end;
  Result.References := A.Seen;
  Here := 0;
  for R in ReadItems(A) do begin
    if R.At.Path = '' then Continue;
    if SameFileName(R.At.Path, At.Path) then Inc(Here);
    if Length(PathToUri(R.At.Path)) > Uri then Uri := Length(PathToUri(R.At.Path));
  end;
  // clangd does not say that it stopped, see TClangd.ReferencesNote.
  if (A.Outcome = goCapped) or (A.Seen + Here + Bound.ServerLimit div 20 >= Bound.ServerLimit) then begin
    Result.Verdict := svTooMany;
    Result.Predicted := PredictIncoming(A.Seen, Uri);
    Result.Why := Format('%d references, at the limit', [A.Seen]);
    Exit;
  end;
  if Over(A.Seen, 'references') then Exit;
  if Over(Result.TextHits, 'occurrences in the text') then Exit;
  if A.Seen > Result.TextHits then Result.Predicted := PredictIncoming(A.Seen, Uri);
  Result.Verdict := svSmall;
  if WithText and (A.Seen < Result.TextHits) then
    Result.Why := Format('%d of %d occurrences are references, or the index is not complete', [A.Seen, Result.TextHits]);
end;

function SizedIncoming(Runner: TMethodRunner; const At: TPlace; const Check: TSizeCheck; out Answer: TAnswer): Boolean;
var A: TAnswer;
begin
  Answer := Default(TAnswer);
  Answer.Outcome := goUnsupported;
  if Check.Verdict <> svSmall then Exit(False);
  A := Runner.Ask(PrepareMethod, PositionParams(At), At.Path);
  Answer := A;
  if A.Outcome <> goAnswered then Exit(False);
  Runner.FSized := True;
  try
    Answer := Runner.Ask(IncomingMethod, ItemParams(A.Items[0]), At.Path, A.Origin);
  finally Runner.FSized := False end;
  Result := Answer.Ok;
end;

{ Discovery }

constructor TDiscovery.Create(Runner: TMethodRunner; const At: TPlace);
begin
  inherited Create;
  FRunner := Runner;
  FPath := At.Path;
  FAt := At;
  FFirst := Runner.Asked;
  FOutlines := TDictionary<String, TReplyItems>.Create;
  Calls := TList<TFoundCall>.Create;
  Callers := TList<TFoundCall>.Create;
  Gaps := TList<TGap>.Create;
  MaxRequests := 200;
end;

destructor TDiscovery.Destroy;
begin
  FOutlines.Free;
  Calls.Free;
  Callers.Free;
  Gaps.Free;
end;

procedure TDiscovery.Gap(Kind: TGapKind; const Path, Detail: String);
var G: TGap;
begin
  for G in Gaps do if (G.Kind = Kind) and (G.Path = Path) and (G.Detail = Detail) then Exit;
  G.Kind := Kind;
  G.Path := Path;
  G.Detail := Detail;
  Gaps.Add(G);
end;

function TDiscovery.HasGap(Kind: TGapKind): Boolean;
var G: TGap;
begin
  for G in Gaps do if G.Kind = Kind then Exit(True);
  Result := False;
end;

function TDiscovery.May(const Path: String): Boolean;
begin
  if FRunner.Stop then Gap(gpStopped, Path, '')
  else if FRunner.Asked - FFirst >= MaxRequests then Gap(gpRequestLimit, Path, IntToStr(MaxRequests) + ' requests')
  else Exit(True);
  Result := False;
end;

function TDiscovery.Functions(const Path: String; out Items: TReplyItems): Boolean;
var All: TReplyItems; I, N: Integer; Why: String;
begin
  if FOutlines.TryGetValue(LowerCase(Path), Items) then Exit(True);
  if not May(Path) then Exit(False);
  Result := FRunner.Outline(Path, FPath, Why, All);
  if not Result then begin
    Gap(gpFileNotRead, Path, Why);
    Exit;
  end;
  SetLength(Items, Length(All));
  N := 0;
  for I := 0 to High(All) do
    if All[I].Kind in FunctionKinds then begin Items[N] := All[I]; Inc(N) end;
  SetLength(Items, N);
  FOutlines.Add(LowerCase(Path), Items);
end;

// Pyright reports a call in a nested function for the function around it too.
function TDiscovery.Owner(const Path: String; const Site: TPlace; out Item: TReplyItem): Boolean;
var F: TReplyItem; Items: TReplyItems;
begin
  Result := False;
  if not Functions(Path, Items) then Exit;
  for F in Items do begin
    if (Site.Line < F.Line) or (Site.Line = F.Line) and (Site.Col < F.Col) or
       (Site.Line > F.EndLine) or (Site.Line = F.EndLine) and (Site.Col >= F.EndCol) then Continue;
    if not Result or (F.Line > Item.Line) or (F.Line = Item.Line) and (F.Col > Item.Col) then Item := F;
    Result := True;
  end;
end;

// Without hierarchical symbols, which the client does not ask for, an outline has
// no position of the name. Its place in the text is only where to ask next: the
// item that comes back must carry the name and lie inside the function.
function TDiscovery.Prepared(const Path: String; const Item: TReplyItem; out Reply: TAnswer; out At: TPlace): Boolean;
const Letters = ['A'..'Z', 'a'..'z', '0'..'9', '_'];
var Lines: TStringList; Line, Name: UnicodeString; L, C: Integer; Got: TReplyItems;
begin
  Result := False;
  Name := UTF8Decode(Item.Name);
  while Pos('::', Name) > 0 do Delete(Name, 1, Pos('::', Name) + 1);
  At := Default(TPlace);
  Lines := TStringList.Create;
  try
    Lines.Text := FRunner.TextOf(Path);
    L := Item.Line;
    while (L <= Item.EndLine) and (L < Lines.Count) and (At.Path = '') do begin
      Line := UTF8Decode(Lines[L]);
      C := 1;
      if L = Item.Line then C := Item.Col + 1;
      while (C + Length(Name) <= Length(Line) + 1) and (At.Path = '') do begin
        if (Copy(Line, C, Length(Name)) = Name) and ((C = 1) or not (AnsiChar(Line[C - 1]) in Letters)) and
           ((C + Length(Name) > Length(Line)) or not (AnsiChar(Line[C + Length(Name)]) in Letters)) then
          At := PlaceOf(Path, L, C - 1);
        Inc(C);
      end;
      Inc(L);
    end;
  finally Lines.Free end;
  if At.Path = '' then begin Gap(gpNoAnswer, Path, 'no name for ' + Item.Name); Exit end;
  if not May(Path) then Exit;
  Reply := FRunner.Ask(PrepareMethod, PositionParams(At), FPath);
  if Reply.Outcome <> goAnswered then begin
    Gap(gpNoAnswer, Path, 'prepare ' + Item.Name + ': ' + OutcomeText[Reply.Outcome]);
    Exit;
  end;
  Got := ReadItems(Reply);
  Result := (Length(Got) = 1) and (Got[0].Name = String(UTF8Encode(Name))) and Got[0].At.Same(At);
  if not Result then Gap(gpNoAnswer, Path, 'another item for ' + Item.Name);
end;

function TDiscovery.Outgoing(const Path: String; const Item: TReplyItem; out At: TPlace; out Calls: TReplyItems): Boolean;
var A: TAnswer; I, K: Integer;
begin
  Calls := nil;
  if not Prepared(Path, Item, A, At) or not May(Path) then Exit(False);
  A := FRunner.Ask(OutgoingMethod, ItemParams(A.Items[0]), FPath, A.Origin);
  Result := A.Ok;
  if not Result then begin
    Gap(gpNoAnswer, Path, 'outgoing ' + Item.Name + ': ' + OutcomeText[A.Outcome] + ' ' + A.Error);
    Exit;
  end;
  Calls := ReadItems(A);
  for I := 0 to High(Calls) do
    for K := 0 to High(Calls[I].Sites) do Calls[I].Sites[K].Path := Path;
end;

function TDiscovery.Record1(const Path: String; const Site: TPlace; const Target: TReplyItem; out Call: TFoundCall): Boolean;
var A: TAnswer; Got: TReplyItems; F: TReplyItem; Header: String;
begin
  Result := Owner(Path, Site, F);
  if not Result then begin
    // For example a call in a default value or a decorator, which runs elsewhere.
    Gap(gpNoAnswer, Path, 'no function around ' + Site.Text);
    Exit;
  end;
  Call := Default(TFoundCall);
  Call.Owner := F.Name;
  Call.OwnerAt := PlaceOf(Path, F.Line, F.Col);
  Call.Site := Site;
  Call.Target := Target.At;
  Call.TargetName := Target.Name;
  if not May(Path) then Exit;
  A := FRunner.Ask(DefinitionMethod, PositionParams(Site), FPath);
  if A.Ok then begin
    Got := ReadItems(A);
    Call.Agreed := (Length(Got) = 1) and Got[0].At.Same(Target.At);
  end;
  Header := FRunner.UnsavedHeader;
  if Header <> '' then begin
    Call.Agreed := False;
    Gap(gpUnsavedHeader, Header, '');
  end else if not Call.Agreed then
    Gap(gpNotAgreed, Path, Format('%s at %s, definition %s with %d targets', [Target.Name, Site.Text, OutcomeText[A.Outcome], A.Seen]));
end;

procedure TDiscovery.Outward;
var F, Callee: TReplyItem; List: TReplyItems; Site: TPlace; Call: TFoundCall;
begin
  if not Owner(FPath, FAt, F) then begin
    Gap(gpNoAnswer, FPath, 'no function at ' + FAt.Text);
    Exit;
  end;
  FocusName := F.Name;
  Gap(gpIndirect, '', '');
  if not Outgoing(FPath, F, Focus, List) then Exit;
  for Callee in List do
    for Site in Callee.Sites do
      // Also the calls of nested functions, but under their own name.
      if Record1(FPath, Site, Callee, Call) then Calls.Add(Call);
end;

procedure TDiscovery.CallersIn(const Item: TScanItem);
var F, Callee: TReplyItem; Items, List: TReplyItems; At, Site: TPlace; Call, Known: TFoundCall; Found: Integer; Seen: Boolean;
begin
  if not Functions(Item.Path, Items) then Exit;
  Found := 0;
  for F in Items do begin
    if not May(Item.Path) then Exit;
    if not Outgoing(Item.Path, F, At, List) then Continue;
    for Callee in List do begin
      if not Callee.At.Same(Focus) then Continue;
      for Site in Callee.Sites do begin
        Seen := False;
        for Known in Callers do Seen := Seen or Known.Site.Same(Site);
        if Seen or not Record1(Item.Path, Site, Callee, Call) then Continue;
        Callers.Add(Call);
        Inc(Found);
      end;
    end;
  end;
  // A comment, a call outside functions, or something the server did not say. The
  // count says only that something is left, never what.
  if Found < Item.Hits then Gap(gpFileUnexplained, Item.Path, Format('%d of %d occurrences', [Item.Hits - Found, Item.Hits]));
end;

procedure TDiscovery.SearchCallers(const Sources: TArray<String>; const Limits: TScanLimits);
var Item: TScanItem;
begin
  if Focus.Path = '' then Exit;
  FCallersDone := True;
  for Item in ScanAll(Sources, FocusName, FRunner.Unsaved, Limits, FRunner) do
    if Item.State = ssAsk then begin
      SetLength(Files, Length(Files) + 1);
      Files[High(Files)] := Item.Path;
      CallersIn(Item);
    end else if Item.State <> ssNoMatch then Gap(gpFileNotRead, Item.Path, ScanStateName[Item.State]);
  Gap(gpOtherNames, '', 'aliases, exports under another name, names built at run time');
  Gap(gpModuleLevel, '', '');
end;

procedure TDiscovery.SizedCallers(const Sources: TArray<String>; const Bound: TSizeBound);
var Check: TSizeCheck; A: TAnswer; Item: TReplyItem; Call: TFoundCall; Site: TPlace;
begin
  if (Focus.Path = '') or not May(FPath) then Exit;
  Check := CheckSize(FRunner, Focus, FocusName, Sources, Bound);
  if Check.Verdict <> svSmall then begin
    if Check.Verdict = svTooMany then Gap(gpTooManyCallers, FPath, Check.Why)
    else Gap(gpCallersNotSearched, FPath, 'size unknown: ' + Check.Why);
    Exit;
  end;
  if not May(FPath) then Exit;
  if not SizedIncoming(FRunner, Focus, Check, A) then begin
    Gap(gpNoAnswer, FPath, 'incoming: ' + OutcomeText[A.Outcome] + ' ' + A.Error);
    Exit;
  end;
  FCallersDone := True;
  Gap(gpOtherNames, '', 'macros, pointers, inactive code, files that no command names');
  if not FRunner.Index then Gap(gpFileNotRead, '', 'without the index only open files were searched');
  if Check.Why <> '' then Gap(gpFileUnexplained, '', Check.Why);
  for Item in ReadItems(A) do
    for Site in Item.Sites do begin
      Call := Default(TFoundCall);
      Call.Owner := Item.Name;
      Call.OwnerAt := Item.At;
      Call.Site := Site;
      Call.Target := Focus;
      Call.TargetName := FocusName;
      Callers.Add(Call); // one answer only, so nothing to agree with
    end;
  // Declarations, addresses and calls that the server left out, without a word which.
  if Callers.Count < Check.References then
    Gap(gpFileUnexplained, '', Format('%d of %d references', [Check.References - Callers.Count, Check.References]));
  if FRunner.UnsavedHeader <> '' then Gap(gpUnsavedHeader, FRunner.UnsavedHeader, '');
end;

function GapList(Gaps: TList<TGap>; const Skip: TGapKind): String;
var K: TGapKind; G: TGap; Detail: String;
begin
  Result := '';
  for K := Low(TGapKind) to High(TGapKind) do begin
    Detail := '';
    for G in Gaps do if G.Kind = K then begin Detail := GapName[K]; if G.Detail <> '' then Detail := Detail + ' (' + G.Detail + ')'; Break end;
    if (Detail <> '') and (K <> Skip) then Result := Result + IfThen(Result <> '', ', ') + Detail;
  end;
end;

function TDiscovery.CallersText: String;
begin
  if Callers.Count = 0 then Result := 'Callers not known: ' else Result := Format('%d callers, incomplete: ', [Callers.Count]);
  Result := Result + GapList(Gaps, gpIndirect) + '; ' + NotCovered;
end;

function TDiscovery.CallsText: String;
begin
  if Calls.Count = 0 then Result := 'Calls not known: ' else Result := Format('%d calls, incomplete: ', [Calls.Count]);
  Result := Result + GapList(Gaps, gpCallersNotSearched) + '; ' + NotCovered;
end;

procedure TDiscovery.Finish;
begin
  if not FCallersDone and not HasGap(gpTooManyCallers) and not HasGap(gpCallersNotSearched) then
    Gap(gpCallersNotSearched, FPath, '');
end;

end.
