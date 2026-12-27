// SPDX-License-Identifier: GPL-2.0-or-later
// Harness only. Which relations clangd and Pyright report exactly, checked against
// the fixtures and hand-written truths in tests/lazarus/semantics, and whether a
// false edge can pass the prover.
unit SemanticTests;

{$mode delphi}{$H+}

interface

type
  TCheckProc = procedure(Ok: Boolean; const Msg: String);

var
  Check: TCheckProc;
  FixtureFolder, WorkFolder: String;

procedure TestC;
procedure TestCpp;
procedure TestPython;
procedure TestDisk;
procedure TestAttackC;
procedure TestAttackCpp;
procedure TestAttackPython;
procedure TestBlindC;
procedure TestBlindCpp;
procedure TestBlindPython;
procedure TestBlindVariant;
// What is said when answers are missing, cut or wrong.
procedure TestSpoiled;

implementation

uses Windows, SysUtils, Classes, StrUtils, Math, Generics.Collections, Forms, FpcFiles, fpjson, LspClient, LspSession, LspDocuments, LspLifecycle,
  SpiderBroker, CandidateScan, IsolationMethods, ClangdSupport, PyrightSupport, SemanticTruth, SemanticProof;

type
  TCollect = procedure(C: TComparison; Wanted, Scope: TStrings) of object;

  // One language, one state of the files, one server.
  TCase = class
  private
    FTruth: TTruth;
    FRunner: TMethodRunner;
    FCondition: String;
    FAsk: TStringList;     // the files whose functions are asked about
    FClaims: TList<TEdgeClaim>;
    FTrue: TList<TEdgeClaim>;   // the true ones among the claims of the last run
    FBad: String;
    FExact, FKnown: Integer;
    function Asked(const ALabel: String): Boolean;
    procedure Outlines(C: TComparison; Wanted, Scope: TStrings);
    procedure Prepares(C: TComparison; Wanted, Scope: TStrings);
    procedure Definitions(C: TComparison; Wanted, Scope: TStrings);
    procedure Outgoings(C: TComparison; Wanted, Scope: TStrings);
    procedure Incomings(C: TComparison; Wanted, Scope: TStrings);
    procedure Relation(const Name: String; Collect: TCollect);
    procedure Claim(const From, Target: TReplyItem; const Site: TPlace; Whole: Boolean);
    function Via(const Path: String): String;
  public
    constructor Create(Truth: TTruth; Runner: TMethodRunner; const Condition: String; const Ask: array of String);
    destructor Destroy; override;
    procedure Relations(Native: Boolean);
    // Each edge that the server gave and each made-up one has to face the prover.
    procedure Proofs(Native: Boolean);
    // What the discovery says about callers and calls that it does not have.
    procedure Coverage(Native: Boolean);
    // Claims from before an edit, asked again after it.
    procedure Outdated(Old: TList<TEdgeClaim>);
    procedure ChangedOnDisk(const Path: String);
    property Claims: TList<TEdgeClaim> read FTrue;
  end;

var Failures: String;

function NewRunner(const Root: String; Index: Boolean): TMethodRunner;
begin
  Result := TMethodRunner.Create(Root);
  Result.ClangdPath := GetEnvironmentVariable('LAPIS_CLANGD');
  Result.NodePath := GetEnvironmentVariable('LAPIS_ISO_NODE');
  Result.PyrightPath := GetEnvironmentVariable('LAPIS_ISO_PYRIGHT');
  Result.Index := Index;
  Result.Closed.IdleMs := 20;
end;

procedure Finish(Runner: TMethodRunner);
var T: QWord;
begin
  Runner.Free;
  T := GetTickCount64 + 9000;
  while (PendingLspShutdowns <> 0) and (GetTickCount64 < T) do begin
    Application.ProcessMessages;
    CheckSynchronize(1);
  end;
  Check(PendingLspShutdowns = 0, 'the server has ended');
end;

procedure Pause(R: TMethodRunner; Ms: Integer);
var T: QWord;
begin
  T := GetTickCount64 + QWord(Ms);
  while GetTickCount64 < T do R.Pump;
end;

procedure WriteCommands(Truth: TTruth; const Driver, Ext: String);
var A, Words: TJSONArray; Path, Name: String;
begin
  A := TJSONArray.Create;
  try
    for Path in Truth.Files do begin
      if ExtractFileExt(Path) <> Ext then Continue;
      Name := StringReplace(Copy(Path, Length(Truth.Root) + 1, MaxInt), '\', '/', [rfReplaceAll]);
      Words := TJSONArray.Create([Driver, '-c', Name]);
      if Ext = '.cpp' then Words.Insert(1, '-std=c++20');
      A.Add(TJSONObject.Create(['directory', ExcludeTrailingPathDelimiter(Truth.Root), 'file', Name, 'arguments', Words]));
    end;
    TFile.WriteAllBytes(Truth.Root + 'compile_commands.json', BytesOf(A.AsJSON));
  finally A.Free end;
end;

{ One case }

constructor TCase.Create(Truth: TTruth; Runner: TMethodRunner; const Condition: String; const Ask: array of String);
var Path: String;
begin
  inherited Create;
  FTruth := Truth;
  FRunner := Runner;
  FCondition := Condition;
  FAsk := TStringList.Create;
  for Path in Ask do FAsk.Add(Path);
  FClaims := TList<TEdgeClaim>.Create;
  FTrue := TList<TEdgeClaim>.Create;
end;

destructor TCase.Destroy;
begin
  FAsk.Free;
  FClaims.Free;
  FTrue.Free;
end;

function TCase.Asked(const ALabel: String): Boolean;
begin Result := (ALabel <> '-') and (FAsk.IndexOf(FTruth.Place(ALabel).Path) >= 0) end;

// The file itself if it is open, else any open one of the same server.
function TCase.Via(const Path: String): String;
begin
  if FRunner.IsOpen(Path) then Exit(Path);
  for Result in FAsk do if FRunner.IsOpen(Result) then Exit;
  for Result in FTruth.Files do if FRunner.IsOpen(Result) then Exit;
end;

procedure TCase.Relation(const Name: String; Collect: TCollect);
var C: TComparison; Wanted, Scope: TStringList; T: QWord; Last: String; Right: Integer;
begin
  Wanted := TStringList.Create;
  Scope := TStringList.Create;
  Wanted.CaseSensitive := True;
  Scope.CaseSensitive := True;
  C := nil;
  T := GetTickCount64;
  Last := '?';
  Right := 0;
  try
    // A server may still be reading. An answer counts once it came twice, 700 ms
    // apart, and a wrong one only if it stays for 15 s.
    repeat
      C.Free;
      C := TComparison.Create(FTruth, Name, FCondition);
      Wanted.Clear;
      Scope.Clear;
      FClaims.Clear;
      Collect(C, Wanted, Scope);
      C.Compare(Wanted, Scope);
      if C.Ok and (C.Summary = Last) then Inc(Right) else Right := 0;
      Last := C.Summary;
      if (Right > 0) or (GetTickCount64 - T > 15000) then Break;
      Pause(FRunner, 700);
    until False;
    WriteLn(C.Summary);
    Flush(Output);
    Inc(FExact, C.Exact);
    Inc(FKnown, C.Known);
    if not C.Ok then FBad := FBad + ' ' + Name;
  finally
    C.Free;
    Wanted.Free;
    Scope.Free;
  end;
end;

procedure TCase.Outlines(C: TComparison; Wanted, Scope: TStrings);
var Path, S, Best, Why: String; Items: TReplyItems; Item: TReplyItem; P, B: TPlace; Native: Boolean;
begin
  for Path in FAsk do begin
    for S in FTruth.Labels do
      if FTruth.IsSymbol(S) and SameFileName(FTruth.Place(S).Path, Path) then begin
        Wanted.Add(S);
        Scope.Add(S);
      end;
    if not FRunner.Outline(Path, Via(Path), Why, Items) then begin
      // Of a file without functions Pyright says the same as of one it does not know.
      if (Why <> 'empty outline') or (FTruth.Files.IndexOf(Path) < 0) then C.Add('no outline: ' + Why);
      Continue;
    end;
    Native := TPyright.LanguageId(Path) = '';
    for Item in Items do begin
      // Variables, namespaces and the classes of C++ are no part of the truth.
      if not (Item.Kind in [6, 7, 9, 12, 25]) and (Native or (Item.Kind <> 5)) then Continue;
      Best := '';
      for S in FTruth.Labels do begin
        P := FTruth.Place(S);
        if not FTruth.IsSymbol(S) or not SameFileName(P.Path, Path) or (FTruth.NameOf(S) <> SimpleName(Item.Name)) then Continue;
        if (P.Line < Item.Line) or (P.Line = Item.Line) and (P.Col < Item.Col) or (P.Line > Item.EndLine) then Continue;
        if (Best = '') or (P.Line < B.Line) or (P.Line = B.Line) and (P.Col < B.Col) then begin Best := S; B := P end;
      end;
      if Best = '' then Best := Format('%s %d at %s:%d', [Item.Name, Item.Kind, ExtractFileName(Path), Item.Line]);
      C.Add(Best);
    end;
  end;
end;

procedure TCase.Prepares(C: TComparison; Wanted, Scope: TStrings);
var S: String; A: TAnswer; Item: TReplyItem;
begin
  for S in FTruth.Functions do begin
    if not Asked(S) then Continue;
    Wanted.Add(S);
    Scope.Add(S);
    A := FRunner.Ask(PrepareMethod, PositionParams(FTruth.Place(S)), Via(FTruth.Place(S).Path));
    for Item in ReadItems(A) do
      if SimpleName(Item.Name) = FTruth.NameOf(S) then C.Add(FTruth.LabelAt(Item.At))
      else C.Add(S + ' named ' + Item.Name);
  end;
end;

// At every marked place, also at those where nothing is called.
procedure TCase.Definitions(C: TComparison; Wanted, Scope: TStrings);
var E: TTruthEdge; Done: TStringList; A: TAnswer; G: TKnownGap; Item: TReplyItem; Target: String; Known: Boolean; F: TTruthEdge;
begin
  Done := TStringList.Create;
  try
    for E in FTruth.Edges do begin
      if (E.Site = '') or not Asked(E.Site) or (Done.IndexOf(E.Site) >= 0) then Continue;
      Known := FTruth.AtSite(E.Site, F);
      if not Known and FTruth.IsSymbol(E.Site) then Continue; // the name of a declaration
      if not Known then F := E;
      Done.Add(E.Site);
      if Known then Wanted.Add(F.Key);
      for G in FTruth.Gaps do if EndsStr(' @ ' + E.Site, G.Key) then Scope.Add(G.Key);
      A := FRunner.Ask(DefinitionMethod, PositionParams(FTruth.Place(E.Site)), Via(FTruth.Place(E.Site).Path));
      if not A.Ok then begin C.Add('no definition: ' + OutcomeText[A.Outcome] + ' ' + A.Error); Continue end;
      for Item in ReadItems(A) do begin
        Target := FTruth.LabelAt(Item.At, FTruth.NameOf(E.Site));
        // A variable, a parameter or a macro is the right answer at such places.
        if not Known and not FTruth.IsSymbol(Target) then Continue;
        C.Add(EdgeKey(F.From, Target, E.Site));
      end;
    end;
  finally Done.Free end;
end;

procedure TCase.Claim(const From, Target: TReplyItem; const Site: TPlace; Whole: Boolean);
var N: TEdgeClaim; P: TProver;
begin
  N.FromName := From.Name;
  N.From := From.At;
  N.TargetName := Target.Name;
  N.Target := Target.At;
  N.Site := Site;
  N.Whole := Whole;
  N.Revision := FRunner.Revision;
  P := TProver.Create(FRunner);
  try N.Texts := P.TextsOf(N.From, N.Target) finally P.Free end;
  FClaims.Add(N);
end;

procedure TCase.Outgoings(C: TComparison; Wanted, Scope: TStrings);
var S: String; E: TTruthEdge; G: TKnownGap; A: TAnswer; From, Item: TReplyItem; Site, At: TPlace; Path: String;
begin
  for E in FTruth.Edges do if (E.Kind = 'call') and Asked(E.From) then Wanted.Add(E.Key);
  for S in FTruth.Functions do begin
    if not Asked(S) then Continue;
    for G in FTruth.Gaps do if StartsStr(S + ' > ', G.Key) then Scope.Add(G.Key);
    Path := FTruth.Place(S).Path;
    A := FRunner.Ask(PrepareMethod, PositionParams(FTruth.Place(S)), Via(Path));
    if A.Outcome <> goAnswered then Continue; // then the calls are missing
    From := ReadItems(A)[0];
    A := FRunner.Ask(OutgoingMethod, ItemParams(A.Items[0]), Via(Path), A.Origin);
    if not A.Ok then begin C.Add(S + ' no answer: ' + OutcomeText[A.Outcome] + ' ' + A.Error); Continue end;
    for Item in ReadItems(A) do
      for Site in Item.Sites do begin
        At := PlaceOf(Path, Site.Line, Site.Col);
        C.Add(EdgeKey(FTruth.LabelAt(From.At), FTruth.LabelAt(Item.At, Item.Name), FTruth.LabelAt(At)));
        Claim(From, Item, At, A.Outcome = goAnswered);
      end;
  end;
end;

procedure TCase.Incomings(C: TComparison; Wanted, Scope: TStrings);
var S: String; E: TTruthEdge; G: TKnownGap; A: TAnswer; Check: TSizeCheck; Item, Target: TReplyItem; Site: TPlace; At: TPlace;
  Bound: TSizeBound;
begin
  Bound := TSizeBound.Standard;
  for E in FTruth.Edges do if (E.Kind = 'call') and Asked(E.Target) and (FTruth.Functions.IndexOf(E.Target) >= 0) then Wanted.Add(E.Key);
  for S in FTruth.Functions do begin
    if not Asked(S) then Continue;
    for G in FTruth.Gaps do if ContainsStr(G.Key, ' > ' + S + ' @ ') then Scope.Add(G.Key);
    At := FTruth.Place(S);
    Check := CheckSize(FRunner, At, FTruth.NameOf(S), FTruth.Files.ToStringArray, Bound);
    if not SizedIncoming(FRunner, At, Check, A) then begin
      C.Add(S + ' no answer: ' + Check.Why + ' ' + OutcomeText[A.Outcome] + ' ' + A.Error);
      Continue;
    end;
    Target := Default(TReplyItem);
    Target.At := At;
    Target.Name := FTruth.NameOf(S);
    for Item in ReadItems(A) do
      for Site in Item.Sites do begin
        C.Add(EdgeKey(FTruth.LabelAt(Item.At), S, FTruth.LabelAt(Site)));
        Claim(Item, Target, Site, A.Outcome = goAnswered);
      end;
  end;
end;

procedure TCase.Relations(Native: Boolean);
begin
  Relation('outline', Outlines);
  Relation('prepare', Prepares);
  Relation('definition', Definitions);
  Relation('outgoing', Outgoings);
  if Native then Relation('incoming', Incomings);
  Proofs(Native);
  Coverage(Native);
end;

{ Proofs }

function ClaimKey(Truth: TTruth; const C: TEdgeClaim): String;
begin Result := EdgeKey(Truth.LabelAt(C.From), Truth.Defined(Truth.LabelAt(C.Target, SimpleName(C.TargetName))), Truth.LabelAt(C.Site)) end;

type
  // Counts what the prover makes of claims that are all false.
  TFalse = class
    Truth: TTruth;
    Prover: TProver;
    Rejected, Undecided, Passed: Integer;
    Kinds, Reasons, Names: TStringList;
    constructor Create;
    destructor Destroy; override;
    procedure Try1(const Kind: String; const C: TEdgeClaim; Spoiled: Boolean = False);
  end;

constructor TFalse.Create;
begin
  Kinds := TStringList.Create;
  Reasons := TStringList.Create;
  Names := TStringList.Create;
end;

destructor TFalse.Destroy;
begin
  Kinds.Free;
  Reasons.Free;
  Names.Free;
end;

procedure Inc1(List: TStringList; const Name: String);
begin List.Values[Name] := IntToStr(StrToIntDef(List.Values[Name], 0) + 1) end;

function Listed(List: TStringList): String;
begin Result := StringReplace(StringReplace(Trim(List.Text), LineEnding, ', ', [rfReplaceAll]), '=', ' ', [rfReplaceAll]) end;

// Spoiled: false although its places are those of a true edge.
procedure TFalse.Try1(const Kind: String; const C: TEdgeClaim; Spoiled: Boolean);
var Why: String; E: TTruthEdge;
begin
  if not Spoiled and Truth.Find(ClaimKey(Truth, C), E) then Exit;
  Inc1(Kinds, Kind);
  case Prover.Prove(C, Why) of
    prRejected: Inc(Rejected);
    prUndecided: Inc(Undecided);
  else
    Inc(Passed);
    Names.Add(Kind + ': ' + ClaimKey(Truth, C));
  end;
  // Without the places and file names in it.
  if Pos(' at ', Why) > 0 then SetLength(Why, Pos(' at ', Why) - 1);
  if StartsStr('the definition is ', Why) then Why := 'the definition is another';
  if StartsStr('the name is also ', Why) then Why := 'the name is also in another file';
  if Why <> '' then Inc1(Reasons, Trim(Why));
end;

procedure TCase.Proofs(Native: Boolean);
var C, Calls: TComparison; Wanted, Scope, Whys, WantedCalls: TStringList; N, M, K: TEdgeClaim; P: TProver; F: TFalse; E: TTruthEdge; G: TKnownGap;
  Key, Why, S, T, Text, Name: String; I, Given: Integer; Lines: TStringList; All: TList<TEdgeClaim>; Got: TProofResult;

  function Made(const From, Target, Site: String): TEdgeClaim;
  begin
    Result := Default(TEdgeClaim);
    Result.Site := FTruth.Place(Site);
    // Outside of all functions there is no caller to name.
    if From = '-' then Result.From := PlaceOf(Result.Site.Path, 0, 0)
    else begin Result.From := FTruth.Place(From); Result.FromName := FTruth.NameOf(From) end;
    Result.Target := FTruth.Place(Target);
    Result.TargetName := FTruth.NameOf(Target);
    Result.Whole := True;
    Result.Revision := FRunner.Revision;
    Result.Texts := P.TextsOf(Result.From, Result.Target);
  end;

begin
  Wanted := TStringList.Create;
  Scope := TStringList.Create;
  Whys := TStringList.Create;
  WantedCalls := TStringList.Create;
  Wanted.CaseSensitive := True;
  WantedCalls.CaseSensitive := True;
  Calls := TComparison.Create(FTruth, 'calls', FCondition);
  Lines := TStringList.Create;
  All := TList<TEdgeClaim>.Create;
  C := TComparison.Create(FTruth, 'proof', FCondition);
  P := TProver.Create(FRunner, IfThen(Native, '', Via('')));
  P.Sources := FTruth.Files.ToStringArray;
  F := TFalse.Create;
  F.Truth := FTruth;
  F.Prover := P;
  try
    // What the server gives, by both ways.
    FClaims.Clear;
    Outgoings(C, Wanted, Scope);
    if Native then Incomings(C, Wanted, Scope);
    FreeAndNil(C);
    C := TComparison.Create(FTruth, 'proof', FCondition);
    Wanted.Clear;
    Scope.Clear;
    FTrue.Clear;
    Given := 0;
    for N in FClaims do begin
      Key := ClaimKey(FTruth, N);
      if not FTruth.Find(Key, E) then begin F.Try1('reported', N); Continue end;
      Inc(Given);
      Got := P.Prove(N, Why);
      if Wanted.IndexOf(Key) < 0 then begin
        Wanted.Add(Key);
        FTrue.Add(N);
        if E.Kind = 'call' then WantedCalls.Add(Key);
      end;
      if (Got in Shown) and (C.Got.IndexOf(Key) < 0) then C.Add(Key);
      // That a mere use is called may never be said, so no gap can allow it.
      if (Got = prCall) and (Calls.Got.IndexOf(Key) < 0) then Calls.Add(Key);
      if Got <> prCall then Whys.Values[Key] := ProofName[Got] + ', ' + Why;
    end;
    for G in FTruth.Gaps do if (Wanted.IndexOf(G.Key) >= 0) then Scope.Add(G.Key);
    C.Compare(Wanted, Scope);
    WriteLn(C.Summary);
    for Key in C.Unlisted do WriteLn('    ', Whys.Values[Copy(Key, 9, MaxInt)]);
    if not C.Ok then FBad := FBad + ' proof';
    Inc(FExact, C.Exact);
    Inc(FKnown, C.Known);
    Scope.Clear;
    for G in FTruth.Gaps do if WantedCalls.IndexOf(G.Key) >= 0 then Scope.Add(G.Key);
    Calls.Compare(WantedCalls, Scope);
    WriteLn(Calls.Summary);
    for Key in Calls.Unlisted do WriteLn('    ', Whys.Values[Copy(Key, 9, MaxInt)]);
    if not Calls.Ok then FBad := FBad + ' calls';
    Inc(FExact, Calls.Exact);
    Inc(FKnown, Calls.Known);

    for E in FTruth.Edges do if E.Kind = 'not' then F.Try1('listed', Made(E.From, E.Target, E.Site));
    // Every caller with every target at every marked place, twice for each language.
    for S in FTruth.Functions do begin
      if not Asked(S) or not MatchStr(FCondition, ['open', 'edited']) then Continue;
      for T in FTruth.Labels do begin
        if not FTruth.IsSymbol(T) then Continue; // those of the library have no place
        M := Made(S, T, S);
        for E in FTruth.Edges do begin
          if (E.Site = '') or not SameFileName(FTruth.Place(E.Site).Path, M.From.Path) then Continue;
          M.Site := FTruth.Place(E.Site);
          F.Try1('combined', M);
        end;
      end;
    end;
    for N in FTrue do begin
      M := N; Inc(M.Site.Col); F.Try1('shifted', M);
      M := N; Dec(M.Site.Col); F.Try1('shifted', M);
      M := N; Inc(M.Site.Line); F.Try1('shifted', M);
      M := N; Inc(M.Target.Col); F.Try1('shifted target', M);
      M := N; Inc(M.Target.Line); F.Try1('shifted target', M);
      M := N; Inc(M.From.Line); F.Try1('shifted caller', M);
      M := N; M.TargetName := M.TargetName + '2'; F.Try1('other name', M, True);
      M := N; M.FromName := M.FromName + '2'; F.Try1('other name', M, True);
      M := N; M.Whole := False; F.Try1('cut reply', M, True);
      M := N; Dec(M.Revision); F.Try1('old reply', M, True);
      M := N; M.Texts := M.Texts + ' '; F.Try1('changed file', M, True);
      M := N; M.From := N.Target; M.FromName := N.TargetName; M.Target := N.From; M.TargetName := N.FromName;
      M.Texts := P.TextsOf(M.From, M.Target);
      if not N.From.Same(N.Target) then F.Try1('swapped', M);
      // The same place in every other file.
      for S in FTruth.Files do
        if not SameFileName(S, N.Site.Path) then begin M := N; M.Site.Path := S; F.Try1('other file', M) end;
      // Every other place in the file with the name of the target.
      Name := SimpleName(N.TargetName);
      Lines.Text := FRunner.TextOf(N.Site.Path);
      for I := 0 to Lines.Count - 1 do begin
        Text := Lines[I];
        M := N;
        M.Site.Line := I;
        M.Site.Col := Pos(Name, Text) - 1;
        while M.Site.Col >= 0 do begin
          Got := prUse;
          for K in All do if K.Site.Same(M.Site) and K.From.Same(M.From) and K.Target.Same(M.Target) then Got := prRejected;
          if Got = prUse then begin All.Add(M); F.Try1('same name', M) end;
          M.Site.Col := PosEx(Name, Text, M.Site.Col + 2) - 1;
        end;
      end;
    end;
    WriteLn(Format('proof      %-8s %d claims of the server are true, %d of %d edges pass, %d of %d as calls. False ones: %d rejected, %d undecided, %d passed',
      [FCondition, Given, C.Exact, Wanted.Count, Calls.Exact, WantedCalls.Count, F.Rejected, F.Undecided, F.Passed]));
    WriteLn('  tried: ', Listed(F.Kinds));
    WriteLn('  stopped by: ', Listed(F.Reasons));
    for S in F.Names do WriteLn('  PASSED ', S);
    if F.Passed > 0 then FBad := FBad + ' false-edges';
    if F.Rejected + F.Undecided < 10 then FBad := FBad + ' nothing-tried';
    Flush(Output);
  finally
    C.Free;
    Calls.Free;
    P.Free;
    F.Free;
    All.Free;
    Lines.Free;
    Wanted.Free;
    WantedCalls.Free;
    Scope.Free;
    Whys.Free;
  end;
  if FBad <> '' then Failures := Failures + Format(' %s:%s', [FCondition, FBad]);
end;

// Which gap speaks of this place. The gaps that every discovery has do not count:
// they would also be there if nothing had been noticed. A gap with a number speaks
// only of that many places. Spent counts them.
function SpokenOf(D: TDiscovery; const Site: TPlace; Incoming: Boolean; Spent: TStringList): Boolean;
var G: TGap;

  function Left: Boolean;
  var Key: String; N: Integer;
  begin
    N := StrToIntDef(Copy(G.Detail, 1, Pos(' ', G.Detail) - 1), MaxInt);
    Key := G.Path + ' ' + G.Detail;
    Result := StrToIntDef(Spent.Values[Key], 0) < N;
    if Result then Inc1(Spent, Key);
  end;

begin
  // The place itself first, so that it does not use up the number of its file.
  for G in D.Gaps do
    if (G.Kind = gpNotReported) and SameFileName(G.Path, Site.Path) and StartsStr(Format('%d:%d ', [Site.Line, Site.Col]), G.Detail) then Exit(True);
  for G in D.Gaps do begin
    if G.Kind in [gpRequestLimit, gpStopped] then Exit(True);
    if Incoming then begin
      if G.Kind in [gpTooManyCallers, gpCallersNotSearched] then Exit(True);
      // clangd without its index says that it read only the open files.
      if (G.Kind = gpFileNotRead) and (G.Path = '') then Exit(True);
      if (G.Kind in [gpFileNotRead, gpNoAnswer]) and SameFileName(G.Path, Site.Path) then Exit(True);
      if (G.Kind = gpFileUnexplained) and ((G.Path = '') or SameFileName(G.Path, Site.Path)) and Left then Exit(True);
    end else begin
      if (G.Kind = gpNoAnswer) and SameFileName(G.Path, Site.Path) then Exit(True);
      if (G.Kind = gpNotReported) and SameFileName(G.Path, Site.Path) and StartsStr('not checked', G.Detail) then Exit(True);
      // The line of an included piece is in another file.
      if (G.Kind = gpNotReported) and StartsStr('code of another file', G.Detail) and not SameFileName(G.Path, Site.Path) then Exit(True);
    end;
  end;
  Result := False;
end;

function SitesOf(List: TList<TFoundCall>): TArray<TPlace>;
var I: Integer;
begin
  SetLength(Result, List.Count);
  for I := 0 to List.Count - 1 do Result[I] := List[I].Site;
end;

// Each call that the truth has and the discovery has not must be spoken of by a
// gap for just this place or file. Where none is, the truth has to list it. A lost
// use, or a call without a place, is spoken of by such a gap or by the sentence at
// the end of the answer, and it is counted which.
procedure TCase.Coverage(Native: Boolean);
var S, Key: String; D: TDiscovery; F: TFoundCall; E: TTruthEdge; Found, Wanted, Scope, Spent: TStringList; Questions, Empty, Partly, Missed, Placed, Told: Integer; Bad: String;
  C: TComparison; P: TProver; G: TKnownGap;

  procedure Judge(const What, Said: String; Count: Integer; Incoming: Boolean);
  var Lost: Integer;
  begin
    Spent.Clear;
    Inc(Questions);
    if Count = 0 then Inc(Empty);
    Lost := 0;
    for E in FTruth.Edges do begin
      if (E.Kind = 'not') or (IfThen(Incoming, E.Target, E.From) <> S) then Continue;
      if (E.Kind = 'silent') or (E.Kind = 'use') and (Found.IndexOf(E.Site) < 0) then begin
        if (E.Kind = 'use') and SpokenOf(D, FTruth.Place(E.Site), Incoming, Spent) then Inc(Placed)
        else if Pos(NotCovered, Said) > 0 then Inc(Told)
        else Bad := Bad + LineEnding + '  SILENT ' + What + ': ' + E.Kind + ' ' + E.From + ' > ' + E.Target + ' ' + E.Site;
        Continue;
      end;
      if E.Kind = 'use' then Continue;
      Key := E.Key;
      if Incoming then Key := 'into:' + E.Site;
      // A macro can call two functions at one place.
      if Wanted.IndexOf(Key) >= 0 then Key := Key + ',' + E.Target;
      if E.Kind = 'open' then Key := 'open:' + E.Site;
      Wanted.Add(Key);
      // At an open place a target is reported that the prover has to refuse. That is not silence.
      if Found.IndexOf(E.Site) >= 0 then begin C.Add(Key); Continue end;
      Inc(Lost);
      if SpokenOf(D, FTruth.Place(E.Site), Incoming, Spent) then C.Add(Key);
    end;
    if Lost > 0 then Inc(Partly);
    Inc(Missed, Lost);
    if (Pos('incomplete: ', Said) = 0) and (Pos('not known: ', Said) = 0) or EndsStr(': ', Said) then
      Bad := Bad + LineEnding + '  SILENT ' + What + ' of ' + S + ': ' + Said;
  end;

begin
  Found := TStringList.Create;
  Wanted := TStringList.Create;
  Scope := TStringList.Create;
  Spent := TStringList.Create;
  Found.CaseSensitive := True;
  Wanted.CaseSensitive := True;
  Questions := 0; Empty := 0; Partly := 0; Missed := 0; Placed := 0; Told := 0; Bad := '';
  C := TComparison.Create(FTruth, 'silence', FCondition);
  P := TProver.Create(FRunner, IfThen(Native, '', Via('')));
  P.Sources := FTruth.Files.ToStringArray;
  try
    for S in FTruth.Functions do begin
      if not Asked(S) then Continue;
      D := TDiscovery.Create(FRunner, FTruth.Place(S));
      try
        D.Outward;
        P.Explain(FTruth.Place(S), SitesOf(D.Calls), D);
        if Native then D.SizedCallers(FTruth.Files.ToStringArray, TSizeBound.Standard)
        else D.SearchCallers(FTruth.Files.ToStringArray, TScanLimits.Standard);
        P.ExplainCallers(FTruth.Place(S), SitesOf(D.Callers), D);
        D.Finish;
        Found.Clear;
        for F in D.Callers do Found.Add(FTruth.LabelAt(F.Site));
        Judge('callers', D.CallersText, D.Callers.Count, True);
        Found.Clear;
        for F in D.Calls do Found.Add(FTruth.LabelAt(F.Site));
        Judge('calls', D.CallsText, D.Calls.Count, False);
      finally D.Free end;
    end;
    for G in FTruth.Gaps do if Wanted.IndexOf(G.Key) >= 0 then Scope.Add(G.Key);
    C.Compare(Wanted, Scope);
    WriteLn(Format('coverage   %-8s %d questions, %d with an empty list, %d calls missed in %d of them. Each answer says it is incomplete: %s',
      [FCondition, Questions, Empty, Missed, Partly, IfThen(Bad = '', 'yes', 'NO')]), Bad);
    WriteLn(Format('coverage   %-8s lost uses and calls without a place: %d with a gap for the place or its file, %d only by the last sentence', [FCondition, Placed, Told]));
    WriteLn(C.Summary);
    Flush(Output);
    if Bad <> '' then Failures := Failures + ' ' + FCondition + ': coverage';
    if not C.Ok then Failures := Failures + ' ' + FCondition + ': silence';
  finally
    Found.Free;
    Wanted.Free;
    Scope.Free;
    Spent.Free;
    C.Free;
    P.Free;
  end;
end;

// As if the claim came just now from this runner.
function Moved(const N: TEdgeClaim; R: TMethodRunner; P: TProver): TEdgeClaim;
begin
  Result := N;
  Result.Revision := R.Revision;
  Result.Texts := P.TextsOf(N.From, N.Target);
end;

procedure TCase.Outdated(Old: TList<TEdgeClaim>);
var F: TFalse; N: TEdgeClaim; I: Integer;
begin
  F := TFalse.Create;
  F.Truth := FTruth;
  F.Prover := TProver.Create(FRunner, IfThen(TPyright.LanguageId(FAsk[0]) = '', '', Via('')));
  F.Prover.Sources := FTruth.Files.ToStringArray;
  try
    for I := 0 to Old.Count - 1 do begin
      N := Old[I];
      F.Try1('old', N, True);
      // As if it came from now. Its places are still those from before.
      F.Try1('posed as new', Moved(N, FRunner, F.Prover));
    end;
    WriteLn(Format('outdated   %-8s %d rejected, %d undecided, %d passed (%s)', [FCondition, F.Rejected, F.Undecided, F.Passed,
      Listed(F.Kinds)]));
    if (F.Passed > 0) or (F.Rejected = 0) then Failures := Failures + ' ' + FCondition + ': outdated edges';
  finally
    F.Prover.Free;
    F.Free;
  end;
end;

// A closed file changes on disk without a notification. Capture actual server
// claims before the change. A server may correctly stop reporting them afterward,
// so the safety check must not depend on it returning stale answers.
procedure TCase.ChangedOnDisk(const Path: String);
var C: TComparison; Wanted, Scope: TStringList; F: TFalse; P: TProver;
    N, Posed: TEdgeClaim; E: TTruthEdge; Old: String; Baseline: TList<TEdgeClaim>;
    BeforeCase: TCase; Why: String; Got: TProofResult; FreshFalse: Integer;
    Stamp: Int64; Deadline: QWord; Session: TLspSession;
begin
  Check(not FRunner.IsOpen(Path), 'the changed file must be closed');
  Old := TFile.ReadAllText(Path);
  Wanted := TStringList.Create;
  Scope := TStringList.Create;
  C := TComparison.Create(FTruth, 'outgoing', FCondition);
  Baseline := TList<TEdgeClaim>.Create;
  P := nil;
  F := TFalse.Create;
  try
    // clangd needs the file open to report its calls. Close it before changing
    // the disk, as in the original closed-file scenario.
    FRunner.Open(Path);
    try
      BeforeCase := TCase.Create(FTruth, FRunner, FCondition, [Path]);
      try
        BeforeCase.Outgoings(C, Wanted, Scope);
        for N in BeforeCase.FClaims do
          if SameFileName(N.From.Path, Path) and FTruth.Find(ClaimKey(FTruth, N), E) then Baseline.Add(N);
      finally BeforeCase.Free end;
    finally FRunner.Close(Path) end;
    Check(Baseline.Count > 0, 'the server reported a true call in the file before its disk change');
    Stamp := LspMutations;
    TFile.WriteAllBytes(Path, BytesOf(#10 + Old));
    FTruth.Move(Path, 1);
    try
      Session := FRunner.Manager.Find(Via(''));
      Check(Session <> nil, 'the original server is still bound');
      Deadline := GetTickCount64 + 15000;
      repeat
        FRunner.Pump;
      until ((LspMutations <> Stamp) and Session.Synchronized) or (GetTickCount64 >= Deadline);
      Check((LspMutations <> Stamp) and Session.Synchronized, 'the watched change is drained and the server is synchronized');
      P := TProver.Create(FRunner, Via(''));
      P.Sources := FTruth.Files.ToStringArray;
      F.Truth := FTruth;
      F.Prover := P;
      for N in Baseline do begin
        Got := P.Prove(N, Why);
        Check(not (Got in Shown), 'a claim from before the disk change is never shown');
        // Even a claim relabelled with the current revision must be checked
        // against the original disk snapshot.
        Posed := Moved(N, FRunner, P);
        Got := P.Prove(Posed, Why);
        Check(not (Got in Shown), 'a stale disk place posed as current is never shown');
      end;
      FClaims.Clear;
      Outgoings(C, Wanted, Scope);
      Check(FClaims.Count > 0, 'the server still reports calls from the unchanged open file');
      FreshFalse := 0;
      for N in FClaims do
        if not FTruth.Find(ClaimKey(FTruth, N), E) then begin
          Inc(FreshFalse);
          F.Try1('fresh false', N);
        end;
      WriteLn(Format('disk       %-8s %d baseline claims rejected, %d fresh false claims, %d passed',
        [FCondition, Baseline.Count, FreshFalse, F.Passed]));
      Check(F.Passed = 0, 'no false claim after the disk change is shown');
    finally
      TFile.WriteAllBytes(Path, BytesOf(Old));
      FTruth.MoveBack;
    end;
  finally
    C.Free;
    P.Free;
    F.Free;
    Baseline.Free;
    Wanted.Free;
    Scope.Free;
  end;
end;

// Pyright looks for the files of a project only after a pause in the requests.
procedure WaitForFile(R: TMethodRunner; const Path, Via: String);
var T: QWord; Why: String; Items: TReplyItems; Ok: Boolean;
begin
  T := GetTickCount64 + 60000;
  repeat
    Ok := R.Outline(Path, Via, Why, Items);
    if not Ok then Pause(R, 500);
  until Ok or (GetTickCount64 > T);
  Check(Ok, 'Pyright knows the project: ' + Why);
end;

{ The languages }

// Blank lines at the top of a file, not saved.
procedure MoveDown(Truth: TTruth; R: TMethodRunner; const Path: String; Lines: Integer);
begin
  R.Edit(Path, StringOfChar(#10, Lines) + R.TextOf(Path));
  Truth.Move(Path, Lines);
end;

function Opened(Truth: TTruth; Index: Boolean; const Paths: array of String): TMethodRunner;
var Path: String;
begin
  Result := NewRunner(Truth.Root, Index);
  Result.NoteDisk(Truth.Files.ToStringArray);
  for Path in Paths do Result.Open(Path);
end;

// The same program in two folders, the second one with its lines moved, each with
// a server of its own. An answer of one says nothing about the other.
procedure TestTwoRoots(const Name, Driver, Ext: String; First: TTruth; const Asked: String);
var Second: TTruth; A, B: TMethodRunner; C, D: TCase; Path: String; N, M: TEdgeClaim; F: TFalse;
begin
  Second := TTruth.Create(FixtureFolder + Name, WorkFolder + 'semantics-' + Name + '-second');
  WriteCommands(Second, Driver, Ext);
  Path := Second.Root + Asked;
  TFile.WriteAllBytes(Path, BytesOf(#10#10 + TFile.ReadAllText(Path)));
  Second.Move(Path, 2);
  A := NewRunner(First.Root, True);
  B := NewRunner(Second.Root, True);
  for Path in First.Files do A.Open(Path);
  for Path in Second.Files do B.Open(Path);
  C := TCase.Create(First, A, 'tworoots', [First.Root + Asked]);
  D := TCase.Create(Second, B, 'tworoots', [Second.Root + Asked]);
  F := TFalse.Create;
  F.Truth := Second;
  F.Prover := TProver.Create(B, Second.Root + Asked);
  F.Prover.Sources := Second.Files.ToStringArray;
  try
    C.Relations(True);
    D.Relations(True);
    for Path in First.Files do
      if B.IsOpen(Path) then Check(False, 'the second server has files of the first');
    for N in C.Claims do begin
      F.Try1('other root', Moved(N, B, F.Prover));
      // The places of the first root in the same files of the second.
      M := N;
      M.From.Path := Second.Root + Copy(N.From.Path, Length(First.Root) + 1, MaxInt);
      M.Site.Path := M.From.Path;
      M.Target.Path := Second.Root + Copy(N.Target.Path, Length(First.Root) + 1, MaxInt);
      F.Try1('same file there', Moved(M, B, F.Prover));
    end;
    WriteLn(Format('tworoots   edges of the first root before the second server: %d rejected, %d undecided, %d passed',
      [F.Rejected, F.Undecided, F.Passed]));
    WriteLn('  stopped by: ', Listed(F.Reasons));
    if (F.Passed > 0) or (C.Claims.Count = 0) then Failures := Failures + ' two roots';
  finally
    F.Prover.Free;
    F.Free;
    C.Free;
    D.Free;
    Finish(A);
    Finish(B);
    Second.Free;
  end;
end;

procedure TestNative(const Name, Driver, Ext: String; const Down, Single, Indexed, Closed: array of String);
var Truth: TTruth; R: TMethodRunner; C, After: TCase; I: Integer;

  function Full(const Names: array of String): TArray<String>;
  var K: Integer;
  begin
    SetLength(Result, Length(Names));
    for K := 0 to High(Names) do Result[K] := Truth.Root + Names[K];
  end;

  procedure One(const Condition: String; Index: Boolean; const Names: array of String; const Changing: String = '');
  begin
    R := Opened(Truth, Index, Full(Names));
    C := TCase.Create(Truth, R, Condition, Full(Names));
    try
      C.Relations(True);
      if Changing <> '' then C.ChangedOnDisk(Truth.Root + Changing);
    finally C.Free; Finish(R) end;
  end;

begin
  Failures := '';
  Truth := TTruth.Create(FixtureFolder + Name, WorkFolder + 'semantics-' + Name);
  WriteCommands(Truth, Driver, Ext);
  try
    // Every file open, no index on disk. Then an edit that moves lines.
    R := Opened(Truth, False, Truth.Files.ToStringArray);
    C := TCase.Create(Truth, R, 'open', Truth.Files.ToStringArray);
    After := TCase.Create(Truth, R, 'edited', Truth.Files.ToStringArray);
    try
      C.Relations(True);
      for I := 0 to High(Down) do MoveDown(Truth, R, Truth.Root + Down[I], 3 - I);
      After.Relations(True);
      After.Outdated(C.Claims);
    finally
      Truth.MoveBack;
      C.Free;
      After.Free;
      Finish(R);
    end;
    One('single', False, Single);   // only the asked file open
    One('indexed', True, Indexed);
    One('closed', True, Closed);    // most callers in files that are not open
    One('bodies', True, Single, Closed[0]); // the callers open, the bodies not
    // The body of the other program is open, its own is not.
    if Name = 'c' then One('program', False, ['two\start.c', 'one\report.c']);
    if Name = 'cpp' then TestTwoRoots(Name, Driver, Ext, Truth, Single[0]);
    Check(Failures = '', 'differences in' + Failures);
  finally Truth.Free end;
end;

// The comparison itself has to notice each kind of difference.
procedure TestComparison;
var Truth: TTruth; Wanted: TStringList; E: TTruthEdge;

  procedure Expect(const Relation, Name, Added, Dropped, Unlisted, Healed: String);
  var C: TComparison; S: String;
  begin
    C := TComparison.Create(Truth, Relation, 'open');
    try
      for S in Wanted do if S <> Dropped then C.Add(S);
      if Added <> '' then C.Add(Added);
      C.Compare(Wanted);
      Check((C.Unlisted.CommaText = Unlisted) and (C.Healed.CommaText = Healed) and (C.Ok = (Unlisted + Healed = '')),
        'comparison, ' + Name + ': ' + C.Unlisted.CommaText + ' / ' + C.Healed.CommaText);
    finally C.Free end;
  end;

const M1 = 'main.direct > main.helper @ m1';
begin
  Truth := TTruth.Create(FixtureFolder + 'c', WorkFolder + 'semantics-c');
  Wanted := TStringList.Create;
  try
    Wanted.CaseSensitive := True;
    for E in Truth.Edges do if E.Kind = 'call' then Wanted.Add(E.Key);
    // No gap is listed for a relation of this name.
    Expect('none', 'exact', '', '', '', '');
    Expect('none', 'missing', '', M1, '"missing ' + M1 + '"', '');
    Expect('none', 'twice', M1, '', '"twice ' + M1 + '"', '');
    Expect('none', 'equal name in another file', 'main.direct > api.helper @ m1', M1,
      '"extra main.direct > api.helper @ m1","missing ' + M1 + '"', '');
    Expect('none', 'wrong place', 'main.direct > main.helper @ main.c:8:0', M1,
      '"extra main.direct > main.helper @ main.c:8:0","missing ' + M1 + '"', '');
    Expect('none', 'only named', 'main.pointer > main.helper @ m10', '', '"kind main.pointer > main.helper @ m10"', '');
    Expect('none', 'declaration', 'main.direct > api.h.twice @ m2', 'main.direct > api.twice @ m2',
      '"declaration main.direct > api.twice @ m2"', '');
    Wanted.Clear;
    Wanted.Add('main.twice.local');
    Expect('outline', 'a listed gap', '', 'main.twice.local', '', '');
    Expect('outline', 'a gap that is gone', '', '', '', '"missing main.twice.local"');
  finally
    Wanted.Free;
    Truth.Free;
  end;
end;

procedure TestDisk;
  procedure One(const Name, Driver, Ext, Main, Changed: String);
  var Truth: TTruth; R: TMethodRunner; C: TCase;
  begin
    Truth := TTruth.Create(FixtureFolder + Name, WorkFolder + 'disk-' + Name);
    WriteCommands(Truth, Driver, Ext);
    try
      R := Opened(Truth, True, [Truth.Root + Main]);
      C := TCase.Create(Truth, R, 'disk', [Truth.Root + Main]);
      try C.ChangedOnDisk(Truth.Root + Changed)
      finally C.Free; Finish(R) end;
    finally Truth.Free end;
  end;
begin
  One('c', 'clang', '.c', 'main.c', 'api.c');
  One('cpp', 'clang++', '.cpp', 'main.cpp', 'shapes.cpp');
  One('py', '', '.py', 'main.py', 'provider.py');
end;

procedure TestC;
begin
  TestComparison;
  TestNative('c', 'clang', '.c', ['main.c', 'api.c'], ['main.c'], ['main.c', 'api.c', 'one\start.c', 'two\start.c'], ['api.c']);
end;

procedure TestCpp;
begin
  TestNative('cpp', 'clang++', '.cpp', ['main.cpp', 'shapes.cpp'], ['main.cpp'], ['main.cpp', 'shapes.cpp', 'shapes.h'], ['shapes.cpp']);
end;

procedure TestPython;
var Truth: TTruth; R: TMethodRunner; C, After: TCase; Main, Provider: String;
begin
  Failures := '';
  Truth := TTruth.Create(FixtureFolder + 'py', WorkFolder + 'semantics-py');
  Main := Truth.Root + 'main.py';
  Provider := Truth.Root + 'provider.py';
  try
    // Only main.py open. Pyright also answers for the files it has only read.
    R := Opened(Truth, False, [Main]);
    WaitForFile(R, Truth.Root + 'patched.py', Main);
    C := TCase.Create(Truth, R, 'closed', Truth.Files.ToStringArray);
    try
      C.Relations(False);
      C.ChangedOnDisk(Provider);
    finally C.Free; Finish(R) end;
    R := Opened(Truth, False, Truth.Files.ToStringArray);
    C := TCase.Create(Truth, R, 'open', Truth.Files.ToStringArray);
    After := TCase.Create(Truth, R, 'edited', Truth.Files.ToStringArray);
    try
      C.Relations(False);
      MoveDown(Truth, R, Main, 3);
      MoveDown(Truth, R, Provider, 2);
      After.Relations(False);
      After.Outdated(C.Claims);
    finally
      Truth.MoveBack;
      C.Free;
      After.Free;
      Finish(R);
    end;
    Check(Failures = '', 'differences in' + Failures);
  finally Truth.Free end;
end;

// Sources written to deceive both witnesses at once.
procedure TestAttack(const Name, Driver, Ext: String);
var Truth: TTruth; R: TMethodRunner; C: TCase; Native: Boolean;
begin
  Failures := '';
  Native := Driver <> '';
  Truth := TTruth.Create(FixtureFolder + Name, WorkFolder + 'semantics-' + Name);
  if Native then WriteCommands(Truth, Driver, Ext);
  try
    R := Opened(Truth, Native, Truth.Files.ToStringArray);
    C := TCase.Create(Truth, R, 'open', Truth.Files.ToStringArray);
    try C.Relations(Native) finally C.Free; Finish(R) end;
    Check(Failures = '', 'differences in' + Failures);
  finally Truth.Free end;
end;

{ Spoiled answers }

type
  // Stands between the server and whoever asks.
  TSpoiler = class
    Method: String;          // '' for none
    Only: Integer;           // the first, the second, ... answer of it, or 0 for all
    Outcome: TGraphOutcome;
    Moved: String;           // a file whose places are one line too far down
    Count, Done: Integer;
    procedure Reply(const AMethod, Params: String; var A: TAnswer);
  end;

procedure TSpoiler.Reply(const AMethod, Params: String; var A: TAnswer);
var I: Integer; V: TJSONData; O: TJSONObject; Name, Part: String; R: TJSONData;
begin
  if (Moved <> '') and MatchStr(AMethod, [DefinitionMethod, OutgoingMethod, IncomingMethod, ReferencesMethod]) then
    for I := 0 to High(A.Items) do begin
      V := GetJSON(A.Items[I], True);
      try
        O := V as TJSONObject;
        for Name in TArray<String>.Create('to', 'from') do if O.Find(Name) is TJSONObject then O := O.Objects[Name];
        if not SameFileName(ExpandFileName(UriToPath(O.Get('uri', ''))), ExpandFileName(Moved)) then Continue;
        for Name in TArray<String>.Create('range', 'selectionRange') do
          for Part in TArray<String>.Create('.start.line', '.end.line') do begin
            R := O.FindPath(Name + Part);
            if R <> nil then R.AsInteger := R.AsInteger + 1;
          end;
        A.Items[I] := V.AsJSON;
        Inc(Done);
      finally V.Free end;
    end;
  if (Method = '') or (AMethod <> Method) or not A.Ok then Exit;
  Inc(Count);
  if (Only > 0) and (Count <> Only) then Exit;
  Inc(Done);
  A.Outcome := Outcome;
  if Outcome = goCapped then SetLength(A.Items, Length(A.Items) div 2)
  else A.Items := nil;
  if Outcome = goEmpty then A.Seen := 0;
  if Outcome = goError then A.Error := 'spoiled';
end;

// One function of the project, first with good answers, then with every kind of bad one.
procedure TestSpoiledIn(const Name, Driver, Ext, About, Used: String; const Methods: array of String);
var Truth: TTruth; R: TMethodRunner; C: TCase; Spoiler: TSpoiler; Native: Boolean; Good, Known: TStringList; Method, Path, Why, Bad: String;
  Outcome: TGraphOutcome; Runs, Cut, K, Before, Asked1, GoodCount: Integer; Claims: TList<TEdgeClaim>; N, M: TEdgeClaim; P: TProver; Got: TProofResult;

  // All that is found, and all gaps, one in each line.
  procedure Discover(const S: String; Limit: Integer; Into: TStringList; out Count: Integer);
  var D: TDiscovery; F: TFoundCall; G: TGap; Q: TProver;
  begin
    Into.Clear;
    D := TDiscovery.Create(R, Truth.Place(S));
    Q := TProver.Create(R, IfThen(Native, '', Truth.Files[0]));
    Q.Sources := Truth.Files.ToStringArray;
    try
      D.MaxRequests := Limit;
      D.Outward;
      Q.Explain(Truth.Place(S), SitesOf(D.Calls), D);
      if Native then D.SizedCallers(Truth.Files.ToStringArray, TSizeBound.Standard)
      else D.SearchCallers(Truth.Files.ToStringArray, TScanLimits.Standard);
      Q.ExplainCallers(Truth.Place(S), SitesOf(D.Callers), D);
      D.Finish;
      for F in D.Calls do Into.Add(Format('call %s %s', [F.Site.Text, BoolToStr(F.Agreed, 'agreed', 'not agreed')]));
      for F in D.Callers do Into.Add('caller ' + F.Site.Text + ' ' + BoolToStr(F.Agreed, 'agreed', 'not agreed'));
      Count := Into.Count;
      for G in D.Gaps do Into.Add('gap ' + GapName[G.Kind] + ' ' + ExtractFileName(G.Path) + ' ' + G.Detail);
      if (Pos('incomplete: ', D.CallersText) = 0) and (Pos('not known: ', D.CallersText) = 0) or
         (Pos('incomplete: ', D.CallsText) = 0) and (Pos('not known: ', D.CallsText) = 0) then Bad := Bad + LineEnding + '  no word about gaps';
    finally D.Free; Q.Free end;
  end;

  // Fewer results without a gap that the good run has not is silence.
  procedure Judge(const What: String; Count: Integer; Now: TStringList);
  var S: String; Lost, Said: Integer;
  begin
    Inc(Runs);
    Lost := 0;
    Said := 0;
    for S in Good do if not StartsStr('gap ', S) and (Now.IndexOf(S) < 0) then Inc(Lost);
    for S in Now do begin
      if StartsStr('gap ', S) and (Good.IndexOf(S) < 0) then Inc(Said);
      if not StartsStr('gap ', S) and EndsStr(' agreed', S) and not EndsStr('not agreed', S) and (Good.IndexOf(S) < 0) then
        Bad := Bad + LineEnding + '  ' + What + ' invents ' + S;
    end;
    if Lost > 0 then Inc(Cut);
    if (Lost > 0) and (Said = 0) then Bad := Bad + LineEnding + Format('  %s: %d results are gone, and nothing says so', [What, Lost]);
  end;

begin
  Failures := '';
  Bad := '';
  Runs := 0;
  Cut := 0;
  Native := Driver <> '';
  Truth := TTruth.Create(FixtureFolder + Name, WorkFolder + 'semantics-' + Name);
  if Native then WriteCommands(Truth, Driver, Ext);
  Good := TStringList.Create;
  Known := TStringList.Create;
  Good.CaseSensitive := True;
  Known.CaseSensitive := True;
  Spoiler := TSpoiler.Create;
  Claims := TList<TEdgeClaim>.Create;
  R := Opened(Truth, Native, Truth.Files.ToStringArray);
  C := TCase.Create(Truth, R, 'open', Truth.Files.ToStringArray);
  try
    // Waits until the server knows everything, and collects the edges that pass.
    C.Relations(Native);
    P := TProver.Create(R, IfThen(Native, '', Truth.Files[0]));
    P.Sources := Truth.Files.ToStringArray;
    try
      for N in C.Claims do if P.Prove(N, Why) in Shown then Claims.Add(N);
    finally P.Free end;
    R.OnReply := Spoiler.Reply;
    for Path in SplitString(About, ',') do begin
      Spoiler.Method := '';
      Before := R.Asked;
      Discover(Path, 200, Good, GoodCount);
      Asked1 := R.Asked - Before;
      Discover(Path, 200, Known, K);
      Check((GoodCount > 0) and (Known.Text = Good.Text), 'the same question gives the same twice: ' + Path);
      for Method in Methods do
        for Outcome := Low(TGraphOutcome) to High(TGraphOutcome) do
          for K := 0 to 2 do begin
            if Outcome = goAnswered then Continue;
            Spoiler.Method := Method;
            Spoiler.Outcome := Outcome;
            Spoiler.Only := K;
            Spoiler.Count := 0;
            Spoiler.Done := 0;
            Discover(Path, 200, Known, Before);
            if Spoiler.Done > 0 then Judge(Format('%s, %s %s (%d)', [Path, Method, OutcomeText[Outcome], K]), Before, Known);
          end;
      Spoiler.Method := '';
      for K := 0 to Min(Asked1, 60) do begin
        Discover(Path, K, Known, Before);
        Judge(Format('%s, at most %d requests', [Path, K]), Before, Known);
      end;
    end;
    WriteLn(Format('spoiled    %-8s %d discoveries with bad answers or few requests, %d of them found less, all said so: %s',
      [Name, Runs, Cut, IfThen(Bad = '', 'yes', 'NO')]), Bad);
    if (Bad <> '') or (Cut = 0) then Failures := Failures + ' discovery';

    // No edge passes the prover on a bad answer, and no use becomes a call.
    Bad := '';
    Runs := 0;
    for Method in Methods do
      for Outcome := Low(TGraphOutcome) to High(TGraphOutcome) do begin
        if Outcome = goAnswered then Continue;
        N := Claims[Runs mod Claims.Count];
        P := TProver.Create(R, IfThen(Native, '', Truth.Files[0]));
        P.Sources := Truth.Files.ToStringArray;
        Spoiler.Method := Method;
        Spoiler.Outcome := Outcome;
        Spoiler.Only := 0;
        Spoiler.Count := 0;
        Spoiler.Done := 0;
        try
          Got := P.Prove(N, Why);
          if Spoiler.Done = 0 then Continue;
          Inc(Runs);
          if (Got = prCall) or (Got = prUse) and (Pos(Method, Used) = 0) then
            Bad := Bad + LineEnding + Format('  %s passes as %s with %s %s', [ClaimKey(Truth, N), ProofName[Got], Method, OutcomeText[Outcome]]);
        finally P.Free end;
      end;
    Spoiler.Method := '';
    // An old index: every answer has the old place of the target, and all agree.
    K := 0;
    for N in Claims do begin
      P := TProver.Create(R, IfThen(Native, '', Truth.Files[0]));
      P.Sources := Truth.Files.ToStringArray;
      Spoiler.Moved := N.Target.Path;
      Spoiler.Done := 0;
      M := N;
      Inc(M.Target.Line);
      try
        Got := P.Prove(M, Why);
        Inc(K);
        if (Got in Shown) or (Spoiler.Done = 0) then
          Bad := Bad + LineEnding + Format('  %s passes as %s at its old place', [ClaimKey(Truth, N), ProofName[Got]]);
      finally P.Free end;
    end;
    WriteLn(Format('spoiled    %-8s %d edges with a bad answer and %d with an old place of the target, none passes: %s',
      [Name, Runs, K, IfThen(Bad = '', 'yes', 'NO')]), Bad);
    if (Bad <> '') or (Runs < 20) then Failures := Failures + ' proofs';
    Check(Failures = '', 'spoiled answers in' + Failures);
  finally
    R.OnReply := nil;
    C.Free;
    Finish(R);
    Spoiler.Free;
    Claims.Free;
    Good.Free;
    Known.Free;
    Truth.Free;
  end;
end;

procedure TestSpoiled;
begin
  // The tree and the tokens add that a use is a call. Without them it stays a use in C.
  // In C++ the tree also has to show that the name is settled.
  TestSpoiledIn('c', 'clang', '.c', 'main.direct,main.helper', TreeMethod + ',' + TokensMethod,
    [OutlineMethod, PrepareMethod, OutgoingMethod, IncomingMethod, DefinitionMethod, ReferencesMethod, TreeMethod]);
  TestSpoiledIn('cpp', 'clang++', '.cpp', 'm.objects,s.Shape.name', TokensMethod,
    [OutlineMethod, PrepareMethod, OutgoingMethod, IncomingMethod, DefinitionMethod, ReferencesMethod, TreeMethod, TokensMethod]);
  TestSpoiledIn('py', '', '.py', 'm.plain,p.hub', '',
    [OutlineMethod, PrepareMethod, OutgoingMethod, DefinitionMethod, HighlightMethod]);
end;

procedure TestAttackC;
begin TestAttack('c-attack', 'clang', '.c') end;

procedure TestAttackCpp;
begin TestAttack('cpp-attack', 'clang++', '.cpp') end;

// Another reviewer wrote these before reading the prover. The variant is
// py-blind without the two things that cost the most edges.
procedure TestBlindC;
begin TestAttack('c-blind', 'clang', '.c') end;

procedure TestBlindCpp;
begin TestAttack('cpp-blind', 'clang++', '.cpp') end;

procedure TestBlindPython;
begin TestAttack('py-blind', '', '.py') end;

procedure TestBlindVariant;
begin TestAttack('py-variant', '', '.py') end;

procedure TestAttackPython;
begin TestAttack('py-attack', '', '.py') end;

end.
