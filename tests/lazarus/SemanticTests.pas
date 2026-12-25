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

implementation

uses Windows, SysUtils, Classes, StrUtils, Generics.Collections, Forms, FpcFiles, fpjson, LspClient, LspSession, LspLifecycle,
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
var A: TJSONArray; Path, Name: String;
begin
  A := TJSONArray.Create;
  try
    for Path in Truth.Files do begin
      if ExtractFileExt(Path) <> Ext then Continue;
      Name := StringReplace(Copy(Path, Length(Truth.Root) + 1, MaxInt), '\', '/', [rfReplaceAll]);
      A.Add(TJSONObject.Create(['directory', ExcludeTrailingPathDelimiter(Truth.Root), 'file', Name,
        'arguments', TJSONArray.Create([Driver, '-c', Name])]));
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
var C: TComparison; Wanted, Scope, Whys: TStringList; N, M, K: TEdgeClaim; P: TProver; F: TFalse; E: TTruthEdge; G: TKnownGap;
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
  Wanted.CaseSensitive := True;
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
        if Got = prUse then C.Add(Key);
      end else if (Got = prUse) and (C.Got.IndexOf(Key) < 0) then C.Add(Key);
      if Got <> prUse then Whys.Values[Key] := ProofName[Got] + ', ' + Why;
    end;
    for G in FTruth.Gaps do if (Wanted.IndexOf(G.Key) >= 0) then Scope.Add(G.Key);
    C.Compare(Wanted, Scope);
    WriteLn(C.Summary);
    for Key in C.Unlisted do WriteLn('    ', Whys.Values[Copy(Key, 9, MaxInt)]);
    if not C.Ok then FBad := FBad + ' proof';
    Inc(FExact, C.Exact);
    Inc(FKnown, C.Known);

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
    WriteLn(Format('proof      %-8s %d claims of the server are true, %d of %d edges pass. False ones: %d rejected, %d undecided, %d passed',
      [FCondition, Given, C.Exact, Wanted.Count, F.Rejected, F.Undecided, F.Passed]));
    WriteLn('  tried: ', Listed(F.Kinds));
    WriteLn('  stopped by: ', Listed(F.Reasons));
    for S in F.Names do WriteLn('  PASSED ', S);
    if F.Passed > 0 then FBad := FBad + ' false-edges';
    if F.Rejected + F.Undecided < 10 then FBad := FBad + ' nothing-tried';
    Flush(Output);
  finally
    C.Free;
    P.Free;
    F.Free;
    All.Free;
    Lines.Free;
    Wanted.Free;
    Scope.Free;
    Whys.Free;
  end;
  if FBad <> '' then Failures := Failures + Format(' %s:%s', [FCondition, FBad]);
end;

procedure TCase.Coverage(Native: Boolean);
var S: String; D: TDiscovery; F: TFoundCall; E: TTruthEdge; Found: TStringList; Asked1, Empty, Partly, Missed: Integer; Bad: String;

  // Something the truth has and the discovery has not must be announced, an empty list too.
  procedure Judge(const What, Said: String; Count, Lost: Integer);
  begin
    Inc(Asked1);
    if Lost > 0 then Inc(Partly);
    Inc(Missed, Lost);
    if Count = 0 then Inc(Empty);
    if (Pos('incomplete: ', Said) = 0) and (Pos('not known: ', Said) = 0) or EndsStr(': ', Said) then
      Bad := Bad + LineEnding + '  SILENT ' + What + ' of ' + S + ': ' + Said;
  end;

  function Lost(Incoming: Boolean): Integer;
  begin
    Result := 0;
    for E in FTruth.Edges do
      if (E.Kind = 'call') and (IfThen(Incoming, E.Target, E.From) = S) and (Found.IndexOf(E.Site) < 0) then Inc(Result);
  end;

begin
  Found := TStringList.Create;
  Found.CaseSensitive := True;
  Asked1 := 0; Empty := 0; Partly := 0; Missed := 0; Bad := '';
  try
    for S in FTruth.Functions do begin
      if not Asked(S) then Continue;
      D := TDiscovery.Create(FRunner, FTruth.Place(S));
      try
        D.Outward;
        if Native then D.SizedCallers(FTruth.Files.ToStringArray, TSizeBound.Standard)
        else D.SearchCallers(FTruth.Files.ToStringArray, TScanLimits.Standard);
        D.Finish;
        Found.Clear;
        for F in D.Callers do Found.Add(FTruth.LabelAt(F.Site));
        Judge('callers', D.CallersText, D.Callers.Count, Lost(True));
        Found.Clear;
        for F in D.Calls do Found.Add(FTruth.LabelAt(F.Site));
        Judge('calls', D.CallsText, D.Calls.Count, Lost(False));
      finally D.Free end;
    end;
    WriteLn(Format('coverage   %-8s %d questions, %d with an empty list, %d calls missed in %d of them, each announced: %s',
      [FCondition, Asked1, Empty, Missed, Partly, IfThen(Bad = '', 'yes', 'NO')]), Bad);
    Flush(Output);
    if Bad <> '' then Failures := Failures + ' ' + FCondition + ': coverage';
  finally Found.Free end;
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

// A closed file changes on disk, and nobody tells the server, which also holds for
// the product today. The old places of a file must not be shown for the new text.
procedure TCase.ChangedOnDisk(const Path: String);
var C: TComparison; Wanted, Scope: TStringList; F: TFalse; P: TProver; N: TEdgeClaim; E: TTruthEdge; Old: String; Right: Integer;
begin
  Old := TFile.ReadAllText(Path);
  Wanted := TStringList.Create;
  Scope := TStringList.Create;
  C := TComparison.Create(FTruth, 'outgoing', FCondition);
  P := nil;
  F := TFalse.Create;
  try
    TFile.WriteAllBytes(Path, BytesOf(#10 + Old));
    FTruth.Move(Path, 1);
    FClaims.Clear;
    Outgoings(C, Wanted, Scope);
    P := TProver.Create(FRunner, Via(''));
    P.Sources := FTruth.Files.ToStringArray;
    F.Truth := FTruth;
    F.Prover := P;
    Right := 0;
    for N in FClaims do
      if FTruth.Find(ClaimKey(FTruth, N), E) then Inc(Right) else F.Try1('old place', N);
    WriteLn(Format('disk       %-8s %d edges are right, of the false ones %d rejected, %d undecided, %d passed',
      [FCondition, Right, F.Rejected, F.Undecided, F.Passed]));
    WriteLn('  stopped by: ', Listed(F.Reasons));
    if (F.Passed > 0) or (F.Rejected + F.Undecided = 0) then Failures := Failures + ' ' + FCondition + ': changed on disk';
    Flush(Output);
  finally
    TFile.WriteAllBytes(Path, BytesOf(Old));
    FTruth.MoveBack;
    C.Free;
    P.Free;
    F.Free;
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

end.
