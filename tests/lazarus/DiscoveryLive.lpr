// SPDX-License-Identifier: GPL-2.0-or-later
// The discovery engine with the real clangd and Pyright, against the hand-written
// truths in tests/lazarus/semantics. It asks about every marked place as a user would.
// For c, cpp and py every difference to the truth must be listed there with its reason.
// The other fixtures were never used to correct the engine. What the servers get wrong
// in them is printed and is no failure. Everywhere a failure is: a report that claims to
// be more than one, a function missing in the outline, a question that does not end.
// What the engine validates must be true, also in those fixtures, and must pass the strict
// check of M8.3a (SemanticProof), which asks a server of its own afterwards.
// Shows no window.
//   DiscoveryLive <fixtures> <work folder> [c,cpp,py,...]
// LAPIS_CLANGD, LAPIS_ISO_NODE and LAPIS_ISO_PYRIGHT name the servers.
program DiscoveryLive;

{$mode delphi}{$H+}{$codepage utf8}

uses
  Windows, Interfaces, Classes, SysUtils, StrUtils, Forms, Generics.Collections, FpcFiles, fpjson, LspClient, LspSession, LspManager,
  LspDocuments, LspLifecycle, ClangdSupport, PyrightSupport, SpiderGraph, SpiderDiscovery, IsolationMethods, SemanticTruth, SemanticProof;

type
  TRun = class
    Truth: TTruth;
    Manager: TLspManager;
    Text: TDictionary<String, String>;
    Names: TArray<String>;
    D: TSpiderDiscovery;
    Native: Boolean;
    Claims: TDictionary<String, TEdgeClaim>; // validated by the engine
    function IsUnsaved(const Path: String): Boolean;
    procedure NoteValidated;
    procedure CheckValidated;
    constructor Create(const Name: String);
    destructor Destroy; override;
    procedure Setup(S: TLspSession);
    function Read(const FileName: String; out Value: String): Boolean;
    function Paths: TArray<String>;
    procedure Tick;
    procedure Analyze(const ALabel: String);
    function LabelOf(Node: Integer): String;
    procedure Collect(const Method, Site, Target: String; Into: TStrings);
    procedure Judge(C: TComparison; Wanted: TStrings);
    procedure Passive;
    procedure Outlines;
    procedure Definitions;
    procedure Callers;
  end;

var Bad, Differences, Complete, Incomplete: Integer; Strict: Boolean; Reasons: TStringList;

procedure Fail(const What: String);
begin
  Inc(Bad);
  WriteLn('FAIL ', What);
end;

// The server and the truth do not agree, and the truth does not say why.
procedure Differs(const What: String);
begin
  if Strict then begin Fail(What); Exit end;
  Inc(Differences);
  WriteLn('  differs ', What);
end;

function Permit(Session: TLspSession; const Method: String): Boolean; begin Result := True end;

constructor TRun.Create(const Name: String);
var A, Words: TJSONArray; Path, Ext, Driver: String; Kind: TLspSessionClass; S: TLspSession; T: QWord;
begin
  Truth := TTruth.Create(IncludeTrailingPathDelimiter(ParamStr(1)) + Name, IncludeTrailingPathDelimiter(ParamStr(2)) + Name);
  Native := not StartsStr('py', Name);
  if Native then begin
    if StartsStr('cpp', Name) then Ext := '.cpp' else Ext := '.c';
    Driver := ExtractFilePath(GetEnvironmentVariable('LAPIS_CLANGD')) + IfThen(Ext = '.cpp', 'clang++.exe', 'clang.exe');
    A := TJSONArray.Create;
    try
      for Path in Truth.Files do begin
        if ExtractFileExt(Path) <> Ext then Continue;
        Words := TJSONArray.Create([Driver, '-c', Path]);
        if Ext = '.cpp' then Words.Insert(1, '-std=c++20');
        A.Add(TJSONObject.Create(['directory', ExcludeTrailingPathDelimiter(Truth.Root), 'file', Path, 'arguments', Words]));
      end;
      TFile.WriteAllBytes(Truth.Root + 'compile_commands.json', BytesOf(A.AsJSON));
    finally A.Free end;
  end;
  Text := TDictionary<String, String>.Create;
  Manager := TLspManager.Create(Setup);
  if Native then Kind := TClangd else Kind := TPyright;
  S := nil;
  for Path in Truth.Files do begin
    if Kind.LanguageId(Path) = '' then Continue;
    Text.AddOrSetValue(LowerCase(Path), TFile.ReadAllText(Path));
    Names := Names + [Path];
    S := Manager.Bind(Path, Truth.Root, Kind);
  end;
  T := GetTickCount64 + 30000;
  while ((S.State <> csReady) or not S.Synchronized) and (GetTickCount64 < T) do begin
    Application.ProcessMessages;
    CheckSynchronize(1);
  end;
  if S.State <> csReady then raise Exception.Create('no server');
  D := TSpiderDiscovery.Create(Manager, Paths, Permit, False);
  D.Broker.Limits.QuietMs := 50;
  D.OnUnsaved := IsUnsaved;
  Claims := TDictionary<String, TEdgeClaim>.Create;
  D.Visible := True;
end;

destructor TRun.Destroy;
var T: QWord;
begin
  D.Free;
  Manager.Free;
  Claims.Free;
  Text.Free;
  Truth.Free;
  T := GetTickCount64 + 9000;
  while (PendingLspShutdowns <> 0) and (GetTickCount64 < T) do begin
    Application.ProcessMessages;
    CheckSynchronize(1);
  end;
  if PendingLspShutdowns <> 0 then Fail('the server has not ended');
end;

procedure TRun.Setup(S: TLspSession);
begin
  S.ReadBuffer := Read;
  if S is TClangd then begin
    S.ServerPath := GetEnvironmentVariable('LAPIS_CLANGD');
    TClangd(S).BackgroundIndex := True;
    TClangd(S).IgnoreCMake := True;
  end else begin
    S.ServerPath := GetEnvironmentVariable('LAPIS_ISO_NODE');
    TPyright(S).ScriptPath := GetEnvironmentVariable('LAPIS_ISO_PYRIGHT');
  end;
end;

function TRun.Read(const FileName: String; out Value: String): Boolean;
begin Result := Text.TryGetValue(LowerCase(FileName), Value) end;

function TRun.Paths: TArray<String>; begin Result := Names end;

procedure TRun.Tick;
begin
  Application.ProcessMessages;
  CheckSynchronize(1);
  D.Broker.Tick;
  D.Tick;
end;

procedure TRun.Analyze(const ALabel: String);
var P: TPlace; Why: String; T: QWord;
begin
  P := Truth.Place(ALabel);
  Why := D.Analyze(P.Path, P.Line + 1, P.Col + 1); // the fixtures are plain ASCII
  if Why <> '' then begin Differs(ALabel + ' is not analyzed: ' + Why); Exit end;
  T := GetTickCount64 + 60000;
  while (D.State = asRunning) and (GetTickCount64 < T) do Tick;
  case D.State of
    asComplete: Inc(Complete);
    asIncomplete: begin
      Inc(Incomplete);
      for Why in D.Gaps do if Reasons.IndexOf(Why) < 0 then Reasons.Add(Why);
    end;
  else Fail(ALabel + ' does not end: ' + D.Status) end;
  NoteValidated;
end;

// The place of a node is that of its name.
function TRun.LabelOf(Node: Integer): String;
var N: TWebNode; P: TPlace; I: Integer; S: String;
begin
  N := D.Graph.Nodes[Node];
  if N.IsFile then Exit('-');
  P.Path := N.Source;
  I := Pos(':', N.Binding);
  P.Line := StrToIntDef(Copy(N.Binding, 1, I - 1), -1);
  P.Col := StrToIntDef(Copy(N.Binding, I + 1, MaxInt), -1);
  S := Truth.LabelAt(P, SimpleName(N.Qualified));
  Result := S;
end;

function TRun.IsUnsaved(const Path: String): Boolean; begin Result := False end; // they come from the disk

function PlaceOfNode(const N: TWebNode): TPlace;
var I: Integer;
begin
  Result.Path := N.Source;
  I := Pos(':', N.Binding);
  Result.Line := StrToInt(Copy(N.Binding, 1, I - 1));
  Result.Col := StrToInt(Copy(N.Binding, I + 1, MaxInt));
end;

function OwnName(const S: String): String; // without the scopes that Pyright's outline adds
begin Result := Copy(S, LastDelimiter('.', S) + 1, MaxInt) end;

procedure TRun.NoteValidated;
var I, C: Integer; F: TWebFact; Claim: TEdgeClaim; S: String;
begin
  for I := 0 to D.Graph.FactCount - 1 do begin
    F := D.Graph.Observation(I);
    if F.Grade <> wgValidated then Continue;
    if F.Kind = wrIncludes then begin
      S := D.Graph.Nodes[F.Dst].Source;
      if (F.Method <> LinksMethod) or (Length(F.Inputs) <> 2) or
         (ExtractFilePath(F.Site.Source) <> ExtractFilePath(S)) or
         not Text.ContainsKey(LowerCase(S)) or
         (Copy(Text[LowerCase(F.Site.Source)], F.Site.First + 1, F.Site.Limit - F.Site.First) <> '"' + ExtractFileName(S) + '"') then
        Fail('incorrect include proof: ' + F.Site.Source + ' -> ' + S);
      Continue;
    end;
    if (F.Method <> ValidatedMethod) or (F.Kind <> wrReferences) then Fail('validated without the check: ' + F.Method);
    Claim := Default(TEdgeClaim);
    Claim.FromName := OwnName(D.Graph.Nodes[F.Src].Qualified);
    Claim.TargetName := OwnName(D.Graph.Nodes[F.Dst].Qualified);
    Claim.From := PlaceOfNode(D.Graph.Nodes[F.Src]);
    Claim.Target := PlaceOfNode(D.Graph.Nodes[F.Dst]);
    S := F.Site.OriginalRange;
    C := Pos(':', S);
    Claim.Site.Path := F.Site.Source;
    Claim.Site.Line := StrToInt(Copy(S, 1, C - 1));
    Claim.Site.Col := StrToInt(Copy(S, C + 1, Pos('-', S) - C - 1));
    Claims.AddOrSetValue(EdgeKey(LabelOf(F.Src), LabelOf(F.Dst), Truth.LabelAt(Claim.Site)), Claim);
  end;
end;

// Every one must be in the truth, and pass the strict check with another server.
procedure TRun.CheckValidated;
var Key, Path, Why, Via: String; E: TTruthEdge; Claim: TEdgeClaim; R: TMethodRunner; P: TProver; Wanted, Strictly: Integer; T: QWord;
begin
  Wanted := 0;
  for E in Truth.Edges do
    if MatchStr(E.Kind, ['call', 'use']) and (Truth.Functions.IndexOf(E.Target) >= 0) and (E.From <> '-') and
       MatchText(ExtractFileExt(Truth.Place(E.Site).Path), ['.c', '.cpp', '.py']) and SameFileName(Truth.Place(E.Site).Path, Truth.Place(E.Target).Path) then begin
      Inc(Wanted);
      if not Claims.ContainsKey(E.Key) then WriteLn('  not validated: ', E.Key, ' ', Truth.NameOf(E.Site));
    end;
  Strictly := 0;
  if Claims.Count > 0 then begin
    FreeAndNil(D);
    FreeAndNil(Manager);
    T := GetTickCount64 + 9000;
    while (PendingLspShutdowns <> 0) and (GetTickCount64 < T) do begin Application.ProcessMessages; CheckSynchronize(1) end;
    R := TMethodRunner.Create(Truth.Root);
    try
      R.ClangdPath := GetEnvironmentVariable('LAPIS_CLANGD');
      R.NodePath := GetEnvironmentVariable('LAPIS_ISO_NODE');
      R.PyrightPath := GetEnvironmentVariable('LAPIS_ISO_PYRIGHT');
      R.Index := True;
      for Path in Names do R.Open(Path);
      Via := '';
      if not Native then Via := Names[0]; // one Pyright has them all
      P := TProver.Create(R, Via);
      try
        P.Sources := Truth.Files.ToStringArray;
        for Key in Claims.Keys do begin
          if not Truth.Find(Key, E) then Fail('validated, but not true: ' + Key);
          Claim := Claims[Key];
          Claim.Whole := True;
          Claim.Revision := R.Revision;
          Claim.Texts := P.TextsOf(Claim.From, Claim.Target);
          if P.Prove(Claim, Why) in Shown then Inc(Strictly)
          // The product says that it does not look at what other files do at run time.
          else if StartsStr('an attribute of this name is set in ', Why) then WriteLn('  the strict check leaves it open: ', Key, ', ', Why)
          else Fail('validated, but the strict check refuses: ' + Key + ', ' + Why);
        end;
      finally P.Free end;
    finally R.Free end;
  end;
  WriteLn('  validated uses: ', Claims.Count, ' of ', Wanted, ' true ones inside of one file, ', Strictly, ' pass the strict check');
  if Strict and (Claims.Count = 0) then Fail('nothing is validated');
end;

// 'from > target @ site' of the current analysis.
procedure TRun.Collect(const Method, Site, Target: String; Into: TStrings);
var I, C: Integer; F: TWebFact; P: TPlace; Key, At: String; E: TTruthEdge; From: String;
begin
  for I := 0 to D.Graph.FactCount - 1 do begin
    F := D.Graph.Observation(I);
    if (F.Method = ValidatedMethod) or ((F.Kind = wrIncludes) and (F.Grade = wgValidated)) then Continue; // see NoteValidated
    if (F.Support <> wsReport) or (F.Proof <> '') then Fail('more than a report');
    if F.Kind = wrImports then begin
      if (F.Method <> DefinitionMethod) or not D.Graph.Nodes[F.Dst].IsFile or not D.Graph.Nodes[F.Src].IsFile then
        Fail('invalid module report');
      Continue; // module locations are not function definitions
    end;
    if (F.Method <> Method) or (F.Fence < D.Graph.Fence) then Continue;
    P.Path := F.Site.Source;
    C := Pos(':', F.Site.OriginalRange);
    P.Line := StrToInt(Copy(F.Site.OriginalRange, 1, C - 1));
    P.Col := StrToInt(Copy(F.Site.OriginalRange, C + 1, Pos('-', F.Site.OriginalRange) - C - 1));
    At := Truth.LabelAt(P);
    if (Site <> '') and (At <> Site) then Continue;
    if (Target <> '') and (Truth.Defined(LabelOf(F.Dst)) <> Target) then Continue;
    // A server can name the caller by its declaration.
    From := Truth.Defined(LabelOf(F.Src));
    // Whose code it is, a definition does not say. The engine knows it from the outline.
    if (Method = DefinitionMethod) and Truth.AtSite(At, E) then From := E.From;
    Key := LabelOf(F.Dst);
    // The callers of a declaration and of its definition are the same.
    if Method <> DefinitionMethod then Key := Truth.Defined(Key);
    Key := EdgeKey(From, Key, At);
    if Into.IndexOf(Key) < 0 then Into.Add(Key);
  end;
end;

// A declaration is the right symbol, and the engine stores what comes twice only once.
// A name that is only used and reported as a call is "possible" for the engine too.
procedure TRun.Judge(C: TComparison; Wanted: TStrings);
var S: String; Kinds, Others, Twice: Integer;
begin
  C.Compare(Wanted);
  Kinds := 0;
  Others := 0;
  Twice := 0;
  for S in C.Unlisted do
    if StartsStr('declaration ', S) then Inc(Others)
    else if StartsStr('twice ', S) then Inc(Twice) // the declaration and the definition
    else if StartsStr('kind ', S) then Inc(Kinds)
    else Differs(S);
  WriteLn(C.Got.Count, ' reported, ', C.Exact, ' exact, ', C.Known, ' known gaps, ', Others, ' at a declaration, ', Twice, ' at both, ', Kinds,
    ' only named, wanted ', Wanted.Count);
end;

procedure TRun.Passive;
var T: QWord; Quiet, I, Right, Wrong: Integer; F: TWebFact; Got: TStringList; S, From, Meant: String; Parts: TStringArray; E: TTruthEdge; G: TKnownGap; Listed: Boolean;
begin
  T := GetTickCount64;
  Quiet := 0;
  while (Quiet < 100) and (GetTickCount64 - T < 120000) do begin
    Tick;
    if (Pos('to go', D.Status) = 0) and (D.Outlined = Length(Names)) then Inc(Quiet) else Quiet := 0;
  end;
  WriteLn('  by itself in ', GetTickCount64 - T, ' ms: ', D.Status);
  if Quiet < 100 then Fail('discovery does not end');
  Got := TStringList.Create;
  try
    Collect(DefinitionMethod, '', '', Got);
    Right := 0;
    Wrong := 0;
    for S in Got do begin
      Parts := S.Split([' > ', ' @ ']);
      if not Truth.AtSite(Parts[2], E) then Continue; // the truth says nothing about it
      Meant := EdgeKey(E.From, Truth.Defined(Parts[1]), Parts[2]);
      if Truth.Find(Meant, E) then begin Inc(Right); Continue end;
      Listed := False;
      for G in Truth.Gaps do Listed := Listed or ((G.Relation = 'definition') and (G.Key = S));
      if Listed then Continue;
      Inc(Wrong);
      Differs('by itself: ' + S);
    end;
    WriteLn('  by itself: ', Got.Count, ' definitions, ', Right, ' at marked places right, ', Wrong, ' wrong');
    // Whose code a place is comes from the outline.
    Wrong := 0;
    for I := 0 to D.Graph.FactCount - 1 do begin
      F := D.Graph.Observation(I);
      if F.Kind <> wrReferences then Continue;
      Got.Clear;
      From := LabelOf(F.Src);
      S := F.Site.OriginalRange;
      for E in Truth.Edges do
        if MatchStr(E.Kind, ['call', 'use']) and SameFileName(Truth.Place(E.Site).Path, F.Site.Source) and
           StartsStr(Format('%d:%d-', [Truth.Place(E.Site).Line, Truth.Place(E.Site).Col]), S) and
           (Truth.Defined(From) <> E.From) then begin
          Inc(Wrong);
          WriteLn('  owner of ', E.Site, ': ', From, ', by the truth ', E.From);
        end;
    end;
    WriteLn('  by itself: ', Wrong, ' with another owner than the truth names');
  finally Got.Free end;
end;

procedure TRun.Outlines;
var S, Path: String; I: Integer; P: TPlace; Known, Missing: Integer; Found: Boolean; G: TKnownGap; N: TWebNode;
begin
  Known := 0;
  Missing := 0;
  for S in Truth.Functions do begin
    P := Truth.Place(S);
    Found := False;
    // Its name in the outline. Without a place of its own the line has to do.
    for I := 0 to D.Graph.NodeCount - 1 do begin
      N := D.Graph.Nodes[I];
      Path := N.Source;
      if N.IsSymbol and SameFileName(Path, P.Path) and (SimpleName(StringReplace(N.Qualified, '.', '::', [rfReplaceAll])) = Truth.NameOf(S)) then Found := True;
    end;
    if Found then Continue;
    Inc(Missing);
    for G in Truth.Gaps do
      if (G.Relation = 'outline') and (G.Key = S) then begin Inc(Known); Break end;
    WriteLn('  not in the outline: ', S);
  end;
  WriteLn('  outline: ', Truth.Functions.Count - Missing, ' of ', Truth.Functions.Count, ' functions, ', Known, ' known to be missing');
  if Missing > Known then Fail('outline entries are missing');
end;

procedure TRun.Definitions;
var E: TTruthEdge; Wanted: TStringList; C: TComparison;
begin
  Wanted := TStringList.Create;
  C := TComparison.Create(Truth, 'definition', 'open');
  try
    Wanted.CaseSensitive := True;
    for E in Truth.Edges do begin
      if not MatchStr(E.Kind, ['call', 'use']) then Continue;
      if not ((Truth.NameOf(E.Site) + ' ')[1] in ['A'..'Z', 'a'..'z', '_']) then Continue; // no name, but an operator
      Wanted.Add(E.Key);
      Analyze(E.Site);
      Collect(DefinitionMethod, E.Site, '', C.Got);
    end;
    Write('  definitions: ');
    Judge(C, Wanted);
  finally C.Free; Wanted.Free end;
end;

procedure TRun.Callers;
var S: String; E: TTruthEdge; Wanted, Uses_: TStringList; C: TComparison;
begin
  Wanted := TStringList.Create;
  Uses_ := TStringList.Create;
  C := TComparison.Create(Truth, 'incoming', 'open');
  try
    Wanted.CaseSensitive := True;
    for S in Truth.Functions do begin
      if not ((Truth.NameOf(S) + ' ')[1] in ['A'..'Z', 'a'..'z', '_']) then Continue;
      for E in Truth.Edges do if (E.Kind = 'call') and (E.Target = S) then Wanted.Add(E.Key);
      Analyze(S);
      Collect(IncomingMethod, '', S, C.Got);
      Collect(ReferencesMethod, '', S, Uses_);
    end;
    Write('  possible callers: ');
    Judge(C, Wanted);
    if not Native then Exit; // not asked, which the engine says
    C.Free;
    C := TComparison.Create(Truth, 'references', 'open');
    C.Got.Assign(Uses_);
    Wanted.Clear;
    for E in Truth.Edges do
      if MatchStr(E.Kind, ['call', 'use']) and (Truth.Functions.IndexOf(E.Target) >= 0) then Wanted.Add(E.Key);
    Write('  references: ');
    Judge(C, Wanted);
  finally C.Free; Uses_.Free; Wanted.Free end;
end;

var R: TRun; Name, List, All: String; T: QWord; Before: Integer;
begin
  Application.Initialize;
  Reasons := TStringList.Create;
  All := ParamStr(3);
  if All = '' then All := 'c,cpp,py,c-attack,cpp-attack,py-attack,c-blind,cpp-blind,py-blind';
  for Name in All.Split(',') do begin
    WriteLn(Name);
    T := GetTickCount64;
    Before := Bad;
    Differences := 0;
    Strict := MatchStr(Name, ['c', 'cpp', 'py']);
    Complete := 0;
    Incomplete := 0;
    Reasons.Clear;
    try
      R := TRun.Create(Name);
      try
        R.Passive;
        R.Outlines;
        R.Definitions;
        R.Callers;
        WriteLn(Format('  %d analyses complete, %d incomplete, longest step %.1f ms (%s)', [Complete, Incomplete, R.D.LongestUs / 1000, R.D.LongestKind]));
        for List in Reasons do WriteLn('    ', List);
        R.CheckValidated;
      finally R.Free end;
    except
      on E: Exception do begin
        Fail(E.Message);
        DumpExceptionBackTrace(Output);
      end;
    end;
    WriteLn(IfThen(Bad = Before, 'PASS ', 'FAIL '), Name, ' in ', (GetTickCount64 - T) div 1000, ' s, ', Differences, ' differences');
    Flush(Output);
  end;
  if Bad > 0 then Halt(1);
end.
