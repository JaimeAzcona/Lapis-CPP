// SPDX-License-Identifier: GPL-2.0-or-later
// Harness only. What a reported edge has to pass before it could ever be shown.
// Text is never evidence here, it can only stop an edge. There are two results:
// "the code at this place, in this function, names that symbol", and more than that
// "it calls it". The second needs clangd's syntax tree, see SemanticAst, or in
// Python a name that is bound once, see SemanticBinding.
unit SemanticProof;

{$mode delphi}{$H+}

interface

uses SysUtils, Generics.Collections, IsolationMethods, SemanticAst, SemanticBinding;

type
  TEdgeClaim = record
    FromName, TargetName: String;
    From, Target, Site: TPlace; // of the names, and of the code
    Whole: Boolean;             // the reply it comes from was not cut
    Revision: Integer;          // of the runner when the reply was asked for
    Texts: String;              // of both files at that time, see TProver.TextsOf
  end;

  // Undecided: it may be true, but here it cannot be checked. Not shown either.
  // Call: a use, and it is called there.
  TProofResult = (prUse, prRejected, prUndecided, prCall);

  TProver = class
  private
    FRunner: TMethodRunner;
    FVia: String;
    FRevision: Integer;
    FHeader: Boolean; // an unsaved one, looked up once for the revision
    FOutlines, FCalls: TDictionary<String, TReplyItems>;
    FWhys: TDictionary<String, String>;
    FTargets: TDictionary<String, TReplyItems>;
    FPresent: TDictionary<String, String>;
    FTrees: TCallTrees;
    FBinding: TBinding;
    function Functions(const Path: String; out Items: TReplyItems; out Why: String): Boolean;
    function Calls(const Claim: TEdgeClaim; out Items: TReplyItems; out Why: String): TProofResult;
    function Current(const Path: String; out Why: String): Boolean;
    function OwnBody(const Claim: TEdgeClaim; out Why: String): TProofResult;
    function OneProgram(const Claim: TEdgeClaim; out Why: String): TProofResult;
    function Present(const Claim: TEdgeClaim; const Symbol: String; out Why: String): TProofResult;
  public
    Sources: TArray<String>; // all files of the project, for the search for equal names
    // Via is an open file whose server is asked, or '' to ask the one of each claim.
    constructor Create(Runner: TMethodRunner; const Via: String = '');
    destructor Destroy; override;
    function TextsOf(const From, Target: TPlace): String;
    // For a use, Why says what keeps it from being a call.
    function Prove(const Claim: TEdgeClaim; out Why: String): TProofResult;
    // Says of each call in the function around At that is at none of the places why
    // it is missing, or that nobody could look.
    procedure Explain(const At: TPlace; const Sites: TArray<TPlace>; D: TDiscovery);
    // Says where the function may be called under another name. Python only: clangd
    // counts its references itself.
    procedure ExplainCallers(const At: TPlace; const Sites: TArray<TPlace>; D: TDiscovery);
    property Trees: TCallTrees read FTrees;
  end;

const
  ProofName: array[TProofResult] of String = ('use', 'rejected', 'undecided', 'call');
  Shown = [prUse, prCall];

implementation

uses StrUtils, fpjson, jsonparser, FpcFiles, SpiderBroker, CandidateScan, PyrightSupport, SemanticTruth;

// Pyright gives a property a kind of its own.
const BodyKinds = [6, 7, 9, 12];

constructor TProver.Create(Runner: TMethodRunner; const Via: String);
begin
  inherited Create;
  FRunner := Runner;
  FVia := Via;
  FRevision := Runner.Revision;
  FHeader := Runner.UnsavedHeader <> '';
  FOutlines := TDictionary<String, TReplyItems>.Create;
  FCalls := TDictionary<String, TReplyItems>.Create;
  FWhys := TDictionary<String, String>.Create;
  FTargets := TDictionary<String, TReplyItems>.Create;
  FPresent := TDictionary<String, String>.Create;
  FTrees := TCallTrees.Create(Runner);
  FBinding := TBinding.Create(Runner, Via);
end;

destructor TProver.Destroy;
begin
  FOutlines.Free;
  FCalls.Free;
  FWhys.Free;
  FTargets.Free;
  FPresent.Free;
  FTrees.Free;
  FBinding.Free;
end;

function PlaceKey(const At: TPlace): String;
begin Result := Format('%s:%d:%d', [LowerCase(ExpandFileName(At.Path)), At.Line, At.Col]) end;

function TProver.TextsOf(const From, Target: TPlace): String;
begin
  Result := '';
  if not FRunner.IsOpen(From.Path) and not FileExists(From.Path) then Exit;
  if not FRunner.IsOpen(Target.Path) and not FileExists(Target.Path) then Exit;
  Result := FRunner.TextOf(From.Path) + #0 + FRunner.TextOf(Target.Path);
end;

function TProver.Functions(const Path: String; out Items: TReplyItems; out Why: String): Boolean;
var All: TReplyItems; I, N: Integer; Via: String;
begin
  if FOutlines.TryGetValue(LowerCase(Path), Items) then Exit(True);
  Via := FVia;
  if Via = '' then Via := Path;
  Result := FRunner.Outline(Path, Via, Why, All);
  if not Result then Exit;
  SetLength(Items, Length(All));
  N := 0;
  for I := 0 to High(All) do
    if All[I].Kind in BodyKinds then begin Items[N] := All[I]; Inc(N) end;
  SetLength(Items, N);
  FOutlines.Add(LowerCase(Path), Items);
end;

function Inside(const Item: TReplyItem; const At: TPlace): Boolean;
begin
  Result := ((At.Line > Item.Line) or (At.Line = Item.Line) and (At.Col >= Item.Col)) and
    ((At.Line < Item.EndLine) or (At.Line = Item.EndLine) and (At.Col < Item.EndCol));
end;

function Innermost(const Items: TReplyItems; const At: TPlace; out Item: TReplyItem): Boolean;
var F: TReplyItem;
begin
  Result := False;
  for F in Items do
    if Inside(F, At) and (not Result or Inside(Item, PlaceOf(At.Path, F.Line, F.Col))) then begin
      Item := F;
      Result := True;
    end;
end;

// Whether the place comes after the head of the function. Default values stand in
// the head, and they are computed by whoever calls or by the module. In C++ also
// noexcept(...) and the type of the result, which are never computed. Quotes and
// comments in the head are not read, then the answer is no.
function InBody(const Text: String; const Name, Site: TPlace; NameLength: Integer; Python: Boolean): Boolean;
var I, Line, Col, Depth: Integer; Closed: Boolean;
begin
  Result := False;
  I := 1;
  Line := 0;
  while (I <= Length(Text)) and (Line < Name.Line) do begin
    if Text[I] = #10 then Inc(Line);
    Inc(I);
  end;
  Col := Name.Col + NameLength;
  Inc(I, Col);
  Depth := 0;
  Closed := False; // the parameters of a C++ function
  while I <= Length(Text) do begin
    if (Line > Site.Line) or (Line = Site.Line) and (Col >= Site.Col) then Exit(False);
    case Text[I] of
      '(', '[': Inc(Depth);
      ')', ']': begin
        Dec(Depth);
        if Depth < 0 then Exit(False); // the name itself is in brackets
        if Depth = 0 then Closed := True;
      end;
      '{': if Python then Inc(Depth) else if Depth = 0 then Exit(Closed);
      '}': if Python then Dec(Depth) else if Depth = 0 then Exit(False);
      ':': if Depth = 0 then
        if Python then Exit(True)
        // The members that a constructor sets.
        else if (Copy(Text, I, 2) = '::') or (I > 1) and (Text[I - 1] = ':') then else Exit(Closed);
      ';': if not Python and (Depth = 0) then Exit(False);
      '"', '''', '#': Exit(False);
      '/': if not Python then Exit(False);
      'r': if not Python and (Copy(Text, I, 8) = 'requires') then Exit(False);
      #10: begin Inc(Line); Col := -1 end;
    end;
    Inc(I);
    Inc(Col);
  end;
end;

// The place lies in the function itself and not in one nested in it.
function TProver.OwnBody(const Claim: TEdgeClaim; out Why: String): TProofResult;
var Items: TReplyItems; Around, Named: TReplyItem;
begin
  Result := prUndecided;
  if not Functions(Claim.From.Path, Items, Why) then begin Why := 'outline: ' + Why; Exit end;
  Result := prRejected;
  Why := 'no function around the place';
  if not Innermost(Items, Claim.Site, Around) then Exit;
  Why := 'the caller is no function';
  if not Innermost(Items, Claim.From, Named) then Exit;
  Why := 'the place is not in the caller';
  if (Around.Line <> Named.Line) or (Around.Col <> Named.Col) then Exit;
  Why := 'the caller has another name';
  if SimpleName(Named.Name) <> SimpleName(Claim.FromName) then Exit;
  // Of functions with the same name Pyright lists only the last. The code of an
  // earlier one then seems to belong to the function around it.
  Result := prUndecided;
  Why := 'a function that the outline does not have is in between';
  if (TPyright.LanguageId(Claim.From.Path) <> '') and
     FBinding.TextOf(Claim.From.Path).HiddenDef(Claim.From.Line, Claim.Site.Line, Items) then Exit;
  // The columns count bytes here, so a head outside ASCII may cost an edge.
  Result := prUndecided;
  Why := 'the place may be in the head of the function';
  if not InBody(FRunner.TextOf(Claim.From.Path), Claim.From, Claim.Site, Length(SimpleName(Claim.FromName)),
    TPyright.LanguageId(Claim.From.Path) <> '') then Exit;
  Why := '';
  Result := prUse;
end;

function TProver.Calls(const Claim: TEdgeClaim; out Items: TReplyItems; out Why: String): TProofResult;
var A: TAnswer; Got: TReplyItems; Key, Via: String;
begin
  Key := PlaceKey(Claim.From);
  if FCalls.TryGetValue(Key, Items) then Exit(prUse);
  Via := FVia;
  if Via = '' then Via := Claim.From.Path;
  A := FRunner.Ask(PrepareMethod, PositionParams(Claim.From), Via);
  Why := 'prepare: ' + OutcomeText[A.Outcome] + ' ' + A.Error;
  if A.Outcome = goEmpty then Exit(prRejected);
  if A.Outcome <> goAnswered then Exit(prUndecided);
  Got := ReadItems(A);
  Why := 'another symbol at the place of the caller';
  if (Length(Got) <> 1) or not Got[0].At.Same(Claim.From) or
     (SimpleName(Got[0].Name) <> SimpleName(Claim.FromName)) then Exit(prRejected);
  A := FRunner.Ask(OutgoingMethod, ItemParams(A.Items[0]), Via, A.Origin);
  Why := 'outgoing: ' + OutcomeText[A.Outcome] + ' ' + A.Error;
  if not A.Ok then Exit(prUndecided);
  Items := ReadItems(A);
  FCalls.Add(Key, Items);
  Why := '';
  Result := prUse;
end;

// clangd takes two external functions of the same name for one, also if they
// belong to different programs, and then both witnesses name the same wrong one.
// An overridden method looks the same, because clangd counts the uses of both
// together. Text decides here only that an edge is not shown.
function TProver.OneProgram(const Claim: TEdgeClaim; out Why: String): TProofResult;
var All, Used: TReplyItems; R, U: TReplyItem; F: TScanItem; Key: String; Known: Boolean;

  function Ask(const Declarations: String; out Items: TReplyItems): Boolean;
  var A: TAnswer;
  begin
    A := FRunner.Ask(ReferencesMethod, PositionParams(Claim.Site, ',"context":{"includeDeclaration":' + Declarations + '}'), Claim.Site.Path);
    Result := A.Ok;
    Why := 'references: ' + OutcomeText[A.Outcome] + ' ' + A.Error;
    if Result then Items := ReadItems(A);
  end;

  // Whether a brace comes before a semicolon after the place. A macro can hide the
  // body, so only the usual end of a declaration says that there is none.
  function HasBody(const At: TPlace): Boolean;
  var Text: String; I, Line: Integer; Last: Char;
  begin
    Text := FRunner.TextOf(At.Path);
    Line := 0;
    I := 1;
    while (I <= Length(Text)) and (Line < At.Line) do begin
      if Text[I] = #10 then Inc(Line);
      Inc(I);
    end;
    Inc(I, At.Col);
    Line := 0;
    Last := ',';
    // report(void); but not DEFINE(report, 1);
    while (I <= Length(Text)) and not (Text[I] in [';', '{']) do begin
      case Text[I] of
        '(': Inc(Line);
        ')': Dec(Line);
      end;
      if Line < 0 then Exit(True);
      if Text[I] > ' ' then Last := Text[I];
      Inc(I);
    end;
    Result := (I > Length(Text)) or (Text[I] = '{') or (Last = ',');
  end;

begin
  Why := '';
  if (TPyright.LanguageId(Claim.Site.Path) <> '') or
     SameFileName(ExpandFileName(Claim.Site.Path), ExpandFileName(Claim.Target.Path)) then Exit(prUse);
  Key := PlaceKey(Claim.Target);
  if FWhys.TryGetValue(Key, Why) then begin
    if Why = '' then Exit(prUse) else Exit(prUndecided);
  end;
  Result := prUndecided;
  if not Ask('true', All) or not Ask('false', Used) then Exit;
  for R in All do begin
    Known := R.At.Same(Claim.Target);
    for U in Used do Known := Known or U.At.Same(R.At);
    if not Known and HasBody(R.At) then Why := 'another body at ' + R.At.Text;
  end;
  if Pos('another', Why) <> 1 then begin
    Why := '';
    for F in ScanAll(Sources, SimpleName(Claim.TargetName), FRunner.Unsaved, TScanLimits.Standard, FRunner) do begin
      if F.State = ssNoMatch then Continue;
      Known := SameFileName(ExpandFileName(F.Path), ExpandFileName(Claim.Target.Path));
      for R in All do Known := Known or SameFileName(ExpandFileName(R.At.Path), ExpandFileName(F.Path));
      if (F.State <> ssAsk) or not Known then Why := 'the name is also in ' + ExtractFileName(F.Path) + ', and the server does not say why';
    end;
  end;
  FWhys.Add(Key, Why);
  if Why = '' then Result := prUse;
end;

// A server that has not heard of a change on disk gives old places, both witnesses
// alike. clangd may also start with an old index, so there only an open file counts.
function TProver.Current(const Path: String; out Why: String): Boolean;
begin
  Why := '';
  if FRunner.IsOpen(Path) then Exit(True);
  Why := 'a closed file, so its places may be old';
  Result := (TPyright.LanguageId(Path) <> '') and FRunner.SameOnDisk(Path);
end;

// The number that clangd gives a symbol. It depends on the types of the
// parameters, so overloads have different ones. Pyright has none.
function SymbolOf(const Item: TReplyItem): String;
var V: TJSONData; O: TJSONObject;
begin
  Result := '';
  V := GetJSON(Item.Raw, True);
  try
    if not (V is TJSONObject) then Exit;
    O := V as TJSONObject;
    if O.Find('to') is TJSONObject then O := O.Objects['to'];
    if O.Find('data') is TJSONString then Result := O.Strings['data'];
  finally V.Free end;
end;

// Both witnesses can come from the same old index. So the server is asked at the
// target itself, where it answers from the text that is there now. An overload may
// stand at the old place, so for clangd the name is not enough.
function TProver.Present(const Claim: TEdgeClaim; const Symbol: String; out Why: String): TProofResult;
var A: TAnswer; Got: TReplyItems; Key, Via, Name: String;
begin
  Name := SimpleName(Claim.TargetName);
  // Of an import under another name Pyright reports that name.
  if TPyright.LanguageId(Claim.Site.Path) <> '' then
    if UTF8Encode(FBinding.TextOf(Claim.Site.Path).NameAt(Claim.Site.Line, Claim.Site.Col)) = Name then
      Name := UTF8Encode(FBinding.TextOf(Claim.Target.Path).NameAt(Claim.Target.Line, Claim.Target.Col));
  Result := prUndecided;
  Why := 'the server gives the target no number';
  if (TPyright.LanguageId(Claim.Site.Path) = '') and (Symbol = '') then Exit;
  Key := PlaceKey(Claim.Target) + ' ' + Name + ' ' + Symbol;
  if not FPresent.TryGetValue(Key, Why) then begin
    Via := FVia;
    if Via = '' then Via := Claim.Target.Path;
    A := FRunner.Ask(PrepareMethod, PositionParams(Claim.Target), Via);
    Why := '';
    if A.Outcome <> goAnswered then Why := 'at the target: ' + Trim(OutcomeText[A.Outcome] + ' ' + A.Error)
    else begin
      Got := ReadItems(A);
      if (Length(Got) <> 1) or not Got[0].At.Same(Claim.Target) or (SimpleName(Got[0].Name) <> Name) then
        Why := 'the target is not there'
      else if (Symbol <> '') and (SymbolOf(Got[0]) <> Symbol) then Why := 'another function of this name is there';
    end;
    FPresent.Add(Key, Why);
  end;
  Result := prUse;
  if Why <> '' then Result := prUndecided;
end;

function TProver.Prove(const Claim: TEdgeClaim; out Why: String): TProofResult;
var Items, Targets: TReplyItems; Item: TReplyItem; Site: TPlace; A: TAnswer; Via, Symbol: String; Reported, Named, Loose: Boolean; InTree: TInTree;
begin
  Result := prRejected;
  if FRevision <> FRunner.Revision then raise Exception.Create('FAIL a prover serves one revision');
  Why := 'from a reply that was cut';
  if not Claim.Whole then Exit;
  Why := 'from before an edit';
  if Claim.Revision <> FRunner.Revision then Exit;
  Why := 'the place is in another file';
  if not SameFileName(ExpandFileName(Claim.Site.Path), ExpandFileName(Claim.From.Path)) then Exit;
  Result := prUndecided;
  Why := 'an unsaved header';
  if FHeader then Exit;
  Result := OwnBody(Claim, Why);
  if Result <> prUse then Exit;
  Result := prRejected;
  Why := 'a file changed';
  if (Claim.Texts = '') or (Claim.Texts <> TextsOf(Claim.From, Claim.Target)) then Exit;

  Result := prUndecided;
  if not Current(Claim.From.Path, Why) or not Current(Claim.Target.Path, Why) then Exit;

  // First witness: the calls of the caller name the symbol at this place.
  Result := Calls(Claim, Items, Why);
  if Result <> prUse then Exit;
  Reported := False;
  Named := True;
  Symbol := '';
  for Item in Items do
    for Site in Item.Sites do
      if (Site.Line = Claim.Site.Line) and (Site.Col = Claim.Site.Col) and Item.At.Same(Claim.Target) then begin
        Reported := True;
        Named := SimpleName(Item.Name) = SimpleName(Claim.TargetName);
        Symbol := SymbolOf(Item);
      end;
  Result := prRejected;
  Why := 'the server does not report it';
  if not Reported then Exit;
  Why := 'the target has another name';
  if not Named then Exit;

  // Second witness: the definition of what stands at the place.
  if not FTargets.TryGetValue(PlaceKey(Claim.Site), Targets) then begin
    Via := FVia;
    if Via = '' then Via := Claim.Site.Path;
    A := FRunner.Ask(DefinitionMethod, PositionParams(Claim.Site), Via);
    Result := prUndecided;
    Why := 'definition: ' + OutcomeText[A.Outcome] + ' ' + A.Error;
    if not A.Ok then Exit;
    Targets := ReadItems(A);
    FTargets.Add(PlaceKey(Claim.Site), Targets);
  end;
  Result := prUndecided;
  Why := Format('the definition has %d targets', [Length(Targets)]);
  if Length(Targets) <> 1 then Exit;
  Why := 'the definition is ' + Targets[0].At.Text;
  if not Targets[0].At.Same(Claim.Target) then Exit;
  Result := Present(Claim, Symbol, Why);
  if Result <> prUse then Exit;
  if TPyright.LanguageId(Claim.Site.Path) <> '' then begin
    FBinding.Sources := Sources;
    Result := prUndecided;
    if not FBinding.Settled(Claim.Site, Claim.Target, Loose, Why) then Exit;
    if FBinding.IsCall(Claim.Site, Claim.Target, Loose, Why) then Result := prCall else Result := prUse;
    Exit;
  end;
  Result := OneProgram(Claim, Why);
  if (Result <> prUse) or not Functions(Claim.Site.Path, Items, Why) or not Innermost(Items, Claim.Site, Item) then Exit;
  if FTrees.IsCall(Item, Claim.Site, SimpleName(Claim.TargetName), InTree, Why) then Exit(prCall);
  // In a template clangd names the function it can see, and an instance may call
  // another one. Only the tree tells, so C++ gets no edge without it.
  if (InTree = itAbsent) or (InTree = itNoTree) and not SameText(ExtractFileExt(Claim.Site.Path), '.c') then Result := prUndecided;
end;

procedure TProver.Explain(const At: TPlace; const Sites: TArray<TPlace>; D: TDiscovery);
var Items, All: TReplyItems; F, Item, Around: TReplyItem; Why: String;
begin
  if not Functions(At.Path, Items, Why) then begin D.Gap(gpNotReported, At.Path, 'not checked, outline: ' + Why); Exit end;
  if not Innermost(Items, At, F) then begin D.Gap(gpNotReported, At.Path, 'not checked, no function at ' + At.Text); Exit end;
  if TPyright.LanguageId(At.Path) <> '' then begin FBinding.Explain(F, At.Path, Sites, D); Exit end;
  Around := Default(TReplyItem);
  // The class or struct that a constructor is in, for the default values of its members.
  if (F.Kind = 9) and FRunner.Outline(At.Path, IfThen(FVia = '', At.Path, FVia), Why, All) then
    for Item in All do
      if (Item.Kind in ClassKinds) and Inside(Item, At) and ((Around.Name = '') or Inside(Around, PlaceOf(At.Path, Item.Line, Item.Col))) then Around := Item;
  FTrees.Explain(F, Around, At.Path, Sites, D);
end;

procedure TProver.ExplainCallers(const At: TPlace; const Sites: TArray<TPlace>; D: TDiscovery);
begin
  if TPyright.LanguageId(At.Path) = '' then Exit;
  FBinding.Sources := Sources;
  FBinding.ExplainCallers(At, Sites, D);
end;

end.
