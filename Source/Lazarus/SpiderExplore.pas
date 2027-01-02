// SPDX-License-Identifier: GPL-2.0-or-later
// The views of what Spiderweb has learned: the surroundings of a symbol, routes between
// two symbols and what depends on one. Each is made from a copy, in any thread, and never
// has more than a few hundred items.
//
// SpiderWalk finds the ways. It follows validated uses, and reports only if the user wants
// them. For it a symbol counts only if the outline of the current text has it at exactly
// its place. Everything else is shown beside the view, but nothing is concluded from it:
// what lies in files that are not open, what is outdated, and reports that contradict each
// other.
unit SpiderExplore;

{$mode delphi}{$H+}{$codepage utf8}

interface

uses Classes, SysUtils, Types, SpiderGraph, SpiderWalk, SpiderStructure, SpiderDiscovery;

const
  ViewNodes = 90;       // shown at once, and after "Show more"
  ViewNodesMore = 280;
  ViewHub = 16;         // neighbours of one symbol in one direction, and after "Show more"
  ViewHubMore = 80;
  ViewStore = 16 * 1024 * 1024;
  LinkVerbs: array[TLinkFamily] of String = ('uses', 'includes', 'imports', 'derives from');

type
  TExploreMode = (emMap, emExplore, emTrace, emImpact);

  TExploreQuery = record
    Mode: TExploreMode;
    Center: TSpiderFocus;             // of emExplore and emImpact
    Expanded: TArray<TSpiderFocus>;   // their neighbours are shown, too
    Start, Finish: TSpiderFocus;      // of emTrace
    Direction: TDirection;
    InDepth, OutDepth, ImpactDepth: Integer;
    Reports: Boolean;                 // also what nobody has validated
    More: Boolean;
    FileSymbols: Boolean; // retain the M8.4 view inside a file
    Inheritance: Boolean; // of symbols: which class derives from which, in place of the uses
    function Kinds: TRelations;
  end;

  // All relationships from one file to another, or inside of one.
  TFileLink = record
    Source, Target: String;
    Kinds: TRelations;
    Sites: array[TSpiderLinkStyle] of Integer;
    function Best: TSpiderLinkStyle;
    function Total: Integer;
  end;

  TExploreView = class(TSpiderScene)
  public
    Mode: TExploreMode;
    Focuses: TArray<TSpiderFocus>; // of each node
    Encodings: TArray<Integer>;    // Ord(TLspEncoding) of each node
    Layers: TArray<Integer>;
    Frontier: TArray<TSpiderFocus>; // in open files and never asked about, the nearest first
    FileLinks: TArray<TFileLink>;   // of emMap
    Center: Integer;                // or -1
    Found: Boolean;                 // a route
    Direct, Indirect: Integer;      // of emImpact
    Omitted: Integer;               // nodes that are known and not shown
    Print: QWord;                   // equal for equal pictures
  end;

function ExploreQuery(Mode: TExploreMode): TExploreQuery;
// Nil if it was cancelled.
function BuildView(const Sketch: TSpiderSketch; const Query: TExploreQuery; Cancel: TWebCancel = nil): TExploreView;
function Several(Count: Integer; const One, Many: String): String;

implementation

uses Math, StrUtils, Generics.Collections;

const
  Unplaced = MaxInt;
  NodeWidth = 236;
  NodeHeight = 32;
  ColumnPitch = 316;
  RowPitch = 45;
  Outdated = 'o';
  Closed_ = 'c';

type
  EViewCancelled = class(Exception);

  TVertex = record
    Root, Config: String;
    Focus: TSpiderFocus;
    Encoding: Integer;
    Known, Open: Boolean; // Known: the current outline has it
    Asked, Gaps: Integer; // Asked: 1 if it was analyzed
  end;

  // Everything between two symbols in one direction.
  TPair = record
    Src, Dst: Integer;
    Sites: array[TSpiderLinkStyle] of Integer;
    Calls: Boolean;
    Kinds: TRelations;
    Why: String; // of slApart
    function Best: TSpiderLinkStyle;
  end;

  TBuilder = class
    Sketch: TSpiderSketch;
    Query: TExploreQuery;
    Cancel: TWebCancel;
    V: TArray<TVertex>;
    Count: Integer;
    Keys: TDictionary<String, Integer>;
    Asked: TDictionary<String, Integer>;
    G: TWebGraph;
    Ids, Back: TArray<Integer>; // vertex to node of G, and back
    Pairs: TArray<TPair>;
    OutOf, Into: TArray<TArray<Integer>>; // pairs of each vertex
    Lost: Integer; // facts that do not fit
    Layer: TArray<Integer>;
    Shown: TArray<Integer>; // vertices in the order of the view
    Slot: TArray<Integer>;  // vertex to node of the view
    Chosen: TArray<Integer>; // pairs
    LinksOmitted: Integer;
    Derivations: Integer; // at the centre, in a view that does not show them
    Skipped: TArray<Boolean>; // vertices that had no room, unless they are shown for another reason
    View: TExploreView;
    destructor Destroy; override;
    procedure Look;
    function AddVertex(const Root, Config: String; const Focus: TSpiderFocus; Encoding: Integer; Known, Open: Boolean): Integer;
    procedure ReadVertices(out Numbers: TArray<Integer>);
    function VertexOf(const Focus: TSpiderFocus): Integer;
    procedure BuildGraph(const Numbers: TArray<Integer>);
    procedure CollectPairs;
    function Compare(A, B: Integer): Integer;
    function Wanted(const P: TPair): Boolean;
    function Has(Pair: Integer; Vertex: Integer): Boolean;
    procedure Show(Vertex: Integer; ALayer: Integer);
    procedure ShowNeighbours(Vertex: Integer; Incoming: Boolean);
    procedure ShowHits(const Pass: TWebPass; Sign, FirstDistance: Integer);
    procedure LinkShown(const First: TArray<Integer>);
    procedure Arrange;
    procedure Finish;
    function Describe(Vertex: Integer): String;
    function TitleOf(const P: TPair): String;
    procedure Seek(const Vertices: TArray<Integer>);
    function WithUnproven(const Vertices: TArray<Integer>; Reverse, Forwards: Boolean): TArray<Integer>;
    function LimitText(const Pass: TWebPass): String;
    function Counts(const List: TArray<Integer>; Self_: Integer): String;
    function Incomplete(const Vertices: TArray<Integer>): String;
    function Apart: String;
    function LeftOut(const Vertices: TArray<Integer>; Reverse, Forwards: Boolean): String;
    procedure Map;
    procedure ExploreFile(Center: Integer);
    procedure Explore;
    procedure Trace;
    procedure Impact;
    function Build: TExploreView;
  end;

function Several(Count: Integer; const One, Many: String): String;
begin
  if Count = 1 then Result := '1 ' + One else Result := IntToStr(Count) + ' ' + Many;
end;

function ExploreQuery(Mode: TExploreMode): TExploreQuery;
begin
  Result := Default(TExploreQuery);
  Result.Mode := Mode;
  Result.FileSymbols := True;
  Result.InDepth := 1;
  Result.OutDepth := 1;
  Result.ImpactDepth := 2;
  // The surroundings are there to look around. A route or an effect is a conclusion, so
  // reports take part only when the user says so.
  Result.Reports := Mode in [emMap, emExplore];
end;

function TExploreQuery.Kinds: TRelations;
  function Files(const Focus: TSpiderFocus): TRelations;
  begin
    if MatchText(ExtractFileExt(Focus.Path), ['.py', '.pyw', '.pyi']) then Result := [wrImports]
    else Result := [wrIncludes];
  end;
begin
  if Mode = emMap then Exit(Dependencies);
  if Mode = emTrace then begin
    if Start.IsFile then Exit(Files(Start));
    if Finish.IsFile then Exit(Files(Finish));
  end else if Center.IsFile and ((Mode = emImpact) or not FileSymbols) then Exit(Files(Center));
  if Inheritance then Exit([wrInherits]);
  Result := [wrReferences, wrCalls];
end;

function BestOf(const Sites: array of Integer): TSpiderLinkStyle;
begin
  for Result := Low(Result) to High(Result) do if Sites[Ord(Result)] > 0 then Exit;
  Result := slOutdated;
end;

function TFileLink.Best: TSpiderLinkStyle;
begin
  Result := BestOf(Sites);
end;

function TFileLink.Total: Integer;
begin
  Result := SumInt(Sites);
end;

function TPair.Best: TSpiderLinkStyle;
begin
  Result := BestOf(Sites);
end;

{ TBuilder }

destructor TBuilder.Destroy;
begin
  Keys.Free;
  Asked.Free;
  G.Free;
  View.Free;
  inherited;
end;

procedure TBuilder.Look;
begin
  if Assigned(Cancel) and Cancel() then raise EViewCancelled.Create('Cancelled');
end;

// Two reports of one place are about one symbol. If a server did not say what it is, the
// other one does.
function TBuilder.AddVertex(const Root, Config: String; const Focus: TSpiderFocus; Encoding: Integer; Known, Open: Boolean): Integer;
var Key: String;
begin
  Key := Root + #1 + Config + #1 + Focus.Key;
  if Keys.TryGetValue(Key, Result) then begin
    if (V[Result].Focus.Kind = Focus.Kind) or (Focus.Kind = nkExternal) then Exit;
    if V[Result].Focus.Kind = nkExternal then begin V[Result].Focus.Kind := Focus.Kind; Exit end;
    Key := Key + #1 + IntToStr(Ord(Focus.Kind));
    if Keys.TryGetValue(Key, Result) then Exit;
  end;
  if Count = Length(V) then SetLength(V, Count * 2 + 64);
  Result := Count;
  Inc(Count);
  Keys.Add(Key, Result);
  V[Result].Root := Root;
  V[Result].Config := Config;
  V[Result].Focus := Focus;
  V[Result].Encoding := Encoding;
  V[Result].Known := Known;
  V[Result].Open := Open;
  if Asked.TryGetValue(Focus.Key, V[Result].Gaps) then V[Result].Asked := 1;
end;

function FocusOf(const O: TSketchOutline; Index: Integer; Epoch: Int64): TSpiderFocus;
var K, Same: Integer;
begin
  Result := Default(TSpiderFocus);
  Result.Path := O.Path;
  with O.Symbols[Index] do begin
    Result.Name := Qualified;
    Result.Plain := Plain;
    Result.Kind := Kind;
    Result.Line := NameLine;
    Result.Column := NameColumn;
  end;
  Result.Epoch := Epoch;
  Same := 0;
  for K := 0 to High(O.Symbols) do
    if (O.Symbols[K].Kind = Result.Kind) and (O.Symbols[K].Qualified = Result.Name) then Inc(Same);
  Result.Alone := Same = 1;
end;

// A node that was stored before the outline of its file came is found in it now, by the
// same rule as in SpiderDiscovery: the place, the name, and what it is.
procedure TBuilder.ReadVertices(out Numbers: TArray<Integer>);
var Outline: TDictionary<String, Integer>; I, K, At: Integer; Key: String; F: TSpiderFocus;
begin
  Numbers := nil;
  SetLength(Numbers, Length(Sketch.Nodes));
  Outline := TDictionary<String, Integer>.Create;
  try
    for I := 0 to High(Sketch.Outlines) do
      with Sketch.Outlines[I] do Outline.AddOrSetValue(Root + #1 + Config + #1 + FileKey(Path), I);
    for I := 0 to High(Sketch.Nodes) do begin
      if I and 63 = 0 then Look;
      with Sketch.Nodes[I] do begin
        F := Default(TSpiderFocus);
        F.Path := Path;
        F.Name := Name;
        F.Plain := Plain;
        F.Kind := Kind;
        F.Line := Line;
        F.Column := Column;
        F.Epoch := Sketch.Epoch;
        Key := Root + #1 + Config + #1 + FileKey(Path);
        if (Kind <> nkFile) and Outline.TryGetValue(Key, At) then
          for K := High(Sketch.Outlines[At].Symbols) downto 0 do
            if (((Sketch.Outlines[At].Symbols[K].NameLine = Line) and (Sketch.Outlines[At].Symbols[K].NameColumn = Column)) or
                ((Sketch.Outlines[At].Symbols[K].Line = Line) and (Sketch.Outlines[At].Symbols[K].Column = Column))) and
               (Sketch.Outlines[At].Symbols[K].Plain = Plain) and
               ((Sketch.Outlines[At].Symbols[K].Kind = Kind) or
                ((Kind = nkExternal) and (Sketch.Outlines[At].Symbols[K].Kind <> nkGroup))) then begin
              F := FocusOf(Sketch.Outlines[At], K, Sketch.Epoch);
              Numbers[I] := AddVertex(Root, Config, F, Ord(Encoding), True, True);
              F.Path := '';
              Break;
            end;
        if F.Path <> '' then Numbers[I] := AddVertex(Root, Config, F, Ord(Encoding), Kind = nkFile, Open);
      end;
    end;
  finally Outline.Free end;
end;

// Also a symbol that nothing is known about yet gets its place in the view.
function TBuilder.VertexOf(const Focus: TSpiderFocus): Integer;
var I, K: Integer; Key: String;
begin
  if Focus.Path = '' then Exit(-1);
  Key := Focus.Key;
  Result := -1;
  for I := 0 to Count - 1 do
    if (V[I].Focus.Line = Focus.Line) and (V[I].Focus.Key = Key) then
      if (Result < 0) or V[I].Known then Result := I;
  if Result >= 0 then Exit;
  for I := 0 to High(Sketch.Outlines) do
    if FileKey(Sketch.Outlines[I].Path) = FileKey(Focus.Path) then begin
      with Sketch.Outlines[I] do begin
        if Focus.IsFile then Exit(AddVertex(Root, Config, Focus, Ord(Encoding), True, True));
        for K := 0 to High(Symbols) do
          if (Symbols[K].NameLine = Focus.Line) and (Symbols[K].NameColumn = Focus.Column) and (Symbols[K].Plain = Focus.Plain) then
            Exit(AddVertex(Root, Config, FocusOf(Sketch.Outlines[I], K, Sketch.Epoch), Ord(Encoding), True, True));
      end;
    end;
  Result := AddVertex('(unknown)', '(unknown)', Focus, 0, Focus.IsFile, False);
end;

procedure TBuilder.BuildGraph(const Numbers: TArray<Integer>);
var I: Integer; N: TWebNode; F: TWebFact; S: TWebSketch;
begin
  G := TWebGraph.Create(ViewStore);
  SetLength(Ids, Count);
  SetLength(Back, Count);
  for I := 0 to Count - 1 do begin
    if I and 127 = 0 then Look;
    N := Default(TWebNode);
    N.Root := V[I].Root;
    N.Config := V[I].Config;
    N.Source := V[I].Focus.Path;
    N.Qualified := V[I].Focus.Name;
    N.Kind := V[I].Focus.Kind;
    if N.Kind <> nkFile then begin
      N.Binding := IntToStr(V[I].Focus.Line) + ':' + IntToStr(V[I].Focus.Column);
      // This copy is about one state of the texts, and is thrown away with it. In it the
      // place in the current outline tells a symbol from all others. Without that the
      // walk does not enter it.
      N.Provisional := not V[I].Known;
    end;
    Ids[I] := G.Intern(N);
    if Ids[I] < 0 then raise Exception.Create('there is no room for so many symbols');
    Back[Ids[I]] := I;
  end;
  for I := 0 to High(Sketch.Facts) do begin
    if I and 127 = 0 then Look;
    S := Sketch.Facts[I];
    if not (S.Kind in Query.Kinds) then Continue;
    F := Default(TWebFact);
    F.Src := Ids[Numbers[S.Src]];
    F.Dst := Ids[Numbers[S.Dst]];
    F.Kind := S.Kind;
    F.Site.Source := Sketch.Nodes[S.Src].Path;
    F.Site.Incarnation := 'current';
    F.Site.First := S.First;
    F.Site.Limit := S.Limit;
    F.Support := S.Support;
    F.SiteState := S.SiteState;
    F.TargetState := S.TargetState;
    F.InputState := S.InputState;
    F.IndexState := S.IndexState;
    F.Applies := S.Applies;
    F.Origin := 'copy';
    if S.Proven then begin
      F.Proof := 'copy';
      F.ProofFence := G.Fence;
    end;
    if S.Outdated or Sketch.Nodes[S.Src].Moved or Sketch.Nodes[S.Dst].Moved then begin
      F.Site.Incarnation := 'old';
      F.SiteState := wfStale;
      F.Reason := Outdated;
    end else if (S.SiteState <> wfMatched) or (S.TargetState <> wfMatched) then F.Reason := Closed_;
    if not G.Add(F, G.Fence) then Inc(Lost);
  end;
  if not G.TryFreeze(G.Fence, Cancel) then raise EViewCancelled.Create('Cancelled');
end;

procedure TBuilder.CollectPairs;
var I, K, N, Place: Integer; E: TWebEdge; Grade: TGrade; F: TWebFact; Counts, Inward: TArray<Integer>;
  Places: TDictionary<Integer, TSpiderLinkStyle>; Style, Before: TSpiderLinkStyle; Reason: String;

  // A call is also reported as a use at the same place, and a validated use was a report
  // before. Every place counts once, as the best that is known about it.
  procedure CountPlaces;
  var S: TSpiderLinkStyle;
  begin
    if N > 0 then for S in Places.Values do Inc(Pairs[N - 1].Sites[S]);
    Places.Clear;
  end;

begin
  SetLength(Pairs, G.EdgeCount);
  N := 0;
  Places := TDictionary<Integer, TSpiderLinkStyle>.Create;
  try
    for I := 0 to G.EdgeCount - 1 do begin
      if I and 63 = 0 then Look;
      E := G.Edges[I];
      // Edges are sorted by their ends, and then by their kinds.
      if (N = 0) or (Pairs[N - 1].Src <> Back[E.Src]) or (Pairs[N - 1].Dst <> Back[E.Dst]) or
         (FamilyOf(Pairs[N - 1].Kinds) <> FamilyOf([E.Kind])) then begin
        CountPlaces;
        Pairs[N] := Default(TPair);
        Pairs[N].Src := Back[E.Src];
        Pairs[N].Dst := Back[E.Dst];
        Inc(N);
      end;
      with Pairs[N - 1] do begin
        Include(Kinds, E.Kind);
        Calls := Calls or (E.Kind = wrCalls);
        for K := 0 to E.Count - 1 do begin
          F := G.Evidence(I, K, Grade);
          case Grade of
            wgValidated: Style := slValidated;
            wgCandidate, wgUncertain: Style := slReported;
          else
            Style := slApart;
            if F.Reason = Outdated then Style := slOutdated;
          end;
          // All places of a pair are in the file of its source.
          Place := F.Site.First;
          if not Places.TryGetValue(Place, Before) or (Style < Before) then Places.AddOrSetValue(Place, Style);
          if (Style <> slApart) or (Why <> '') then Continue;
          Reason := 'the reports name different symbols at the place';
          if F.Reason = Closed_ then begin
            Reason := 'a file is not open';
            if V[Src].Open and V[Dst].Open then Reason := 'it was reported before the file was opened, so analyze the symbol again';
          end else if not V[Src].Known or not V[Dst].Known then Reason := 'the outline does not have both symbols';
          Why := Reason;
        end;
      end;
    end;
    CountPlaces;
  finally Places.Free end;
  SetLength(Pairs, N);
  Counts := nil;
  Inward := nil;
  SetLength(Counts, Count);
  SetLength(Inward, Count);
  SetLength(OutOf, Count);
  SetLength(Into, Count);
  for I := 0 to N - 1 do begin Inc(Counts[Pairs[I].Src]); Inc(Inward[Pairs[I].Dst]) end;
  for I := 0 to Count - 1 do begin
    SetLength(OutOf[I], Counts[I]);
    SetLength(Into[I], Inward[I]);
    Counts[I] := 0;
    Inward[I] := 0;
  end;
  for I := 0 to N - 1 do
    with Pairs[I] do begin
      OutOf[Src][Counts[Src]] := I;
      Inc(Counts[Src]);
      Into[Dst][Inward[Dst]] := I;
      Inc(Inward[Dst]);
    end;
end;

function TBuilder.Compare(A, B: Integer): Integer;
begin
  Result := G.CompareNodes(Ids[A], Ids[B]);
end;

function TBuilder.Wanted(const P: TPair): Boolean;
begin
  Result := Query.Reports or (P.Sites[slValidated] > 0);
end;

function TBuilder.Has(Pair: Integer; Vertex: Integer): Boolean;
begin
  Result := (Pairs[Pair].Src = Vertex) or (Pairs[Pair].Dst = Vertex);
end;

procedure TBuilder.Show(Vertex: Integer; ALayer: Integer);
var Limit: Integer;
begin
  if (Vertex < 0) or (Layer[Vertex] <> Unplaced) then Exit;
  Limit := ViewNodes;
  if Query.More then Limit := ViewNodesMore;
  if Length(Shown) >= Limit then begin Skipped[Vertex] := True; Exit end;
  Layer[Vertex] := ALayer;
  Shown := Shown + [Vertex];
end;

// The best known ones first, and not more than a reader can take in.
procedure TBuilder.ShowNeighbours(Vertex: Integer; Incoming: Boolean);
var Style: TSpiderLinkStyle; I, Other, Number, Limit: Integer; List: TArray<Integer>;
begin
  List := OutOf[Vertex];
  if Incoming then List := Into[Vertex];
  Limit := ViewHub;
  if Query.More then Limit := ViewHubMore;
  Number := 0;
  for Style := Low(Style) to High(Style) do
    for I in List do begin
      if (Pairs[I].Best <> Style) or not Wanted(Pairs[I]) then Continue;
      Other := Pairs[I].Dst;
      if Incoming then Other := Pairs[I].Src;
      if Other = Vertex then Continue;
      Inc(Number);
      if Layer[Other] <> Unplaced then Continue;
      if Number > Limit then Skipped[Other] := True
      else if Incoming then Show(Other, Layer[Vertex] - 1)
      else Show(Other, Layer[Vertex] + 1);
    end;
end;

procedure TBuilder.ShowHits(const Pass: TWebPass; Sign, FirstDistance: Integer);
var I, Number, Distance, Limit: Integer;
begin
  Limit := ViewHub;
  if Query.More then Limit := ViewHubMore;
  Number := 0;
  Distance := 0;
  for I := 0 to Pass.Count - 1 do begin
    if Pass.Hits[I].Distance < FirstDistance then Continue;
    if Pass.Hits[I].Distance <> Distance then begin Distance := Pass.Hits[I].Distance; Number := 0 end;
    if Layer[Back[Pass.Hits[I].Node]] <> Unplaced then Continue;
    Inc(Number);
    if Number > Limit then Skipped[Back[Pass.Hits[I].Node]] := True else Show(Back[Pass.Hits[I].Node], Sign * Distance);
  end;
end;

// Relationships among what is shown. Those of First come first, if there are too many.
procedure TBuilder.LinkShown(const First: TArray<Integer>);
var Turn, I, F, Vertex: Integer; Taken: TArray<Boolean>; Near: Boolean;
begin
  Taken := nil;
  SetLength(Taken, Length(Pairs));
  for Turn := 0 to 1 do
    for Vertex in Shown do
      for I in OutOf[Vertex] do begin
        if Taken[I] or (Layer[Pairs[I].Dst] = Unplaced) or not Wanted(Pairs[I]) then Continue;
        Near := Turn = 1;
        for F in First do Near := Near or Has(I, F);
        if not Near then Continue;
        Taken[I] := True;
        if Length(Chosen) >= SpiderLinkLimit then Inc(LinksOmitted) else Chosen := Chosen + [I];
      end;
end;

// Columns by layer. In each one a node stands near those that it is linked with in the
// column before, so few links cross.
procedure TBuilder.Arrange;
var Lowest, Highest, L, Step, I, K, Vertex, Row: Integer; Column: TArray<Integer>; Rows: TArray<Double>; Weight: TArray<Double>;

  function Before(A, B: Integer): Boolean;
  begin
    if Weight[A] <> Weight[B] then Exit(Weight[A] < Weight[B]);
    Result := Compare(A, B) < 0;
  end;

  procedure Place(ALayer, Toward: Integer);
  var Total: Double; Links, P, Other, M, N: Integer;
  begin
    Column := nil;
    for M in Shown do
      if Layer[M] = ALayer then begin
        Total := 0;
        Links := 0;
        if Toward <> ALayer then
          for P in Chosen do begin
            if not Has(P, M) then Continue;
            Other := Pairs[P].Src + Pairs[P].Dst - M;
            if (Other <> M) and (Layer[Other] = Toward) then begin Total := Total + Rows[Other]; Inc(Links) end;
          end;
        Weight[M] := 1000000; // without a link, at the end
        if Links > 0 then Weight[M] := Total / Links;
        Column := Column + [M];
      end;
    for M := 1 to High(Column) do begin
      Vertex := Column[M];
      N := M - 1;
      while (N >= 0) and Before(Vertex, Column[N]) do begin Column[N + 1] := Column[N]; Dec(N) end;
      Column[N + 1] := Vertex;
    end;
    for M := 0 to High(Column) do Rows[Column[M]] := M - High(Column) / 2;
  end;

begin
  Rows := nil;
  Weight := nil;
  SetLength(Rows, Count);
  SetLength(Weight, Count);
  Lowest := 0;
  Highest := 0;
  for I in Shown do begin
    Lowest := Min(Lowest, Layer[I]);
    Highest := Max(Highest, Layer[I]);
  end;
  Place(0, 0);
  for Step := 1 to Highest do Place(Step, Step - 1);
  for Step := -1 downto Lowest do Place(Step, Step + 1);
  // In the order of the list: from the left, and from above.
  Column := nil;
  for L := Lowest to Highest do begin
    K := Length(Column);
    for Vertex in Shown do
      if Layer[Vertex] = L then begin
        Row := High(Column);
        Column := Column + [Vertex];
        while (Row >= K) and (Rows[Column[Row]] > Rows[Vertex]) do begin Column[Row + 1] := Column[Row]; Dec(Row) end;
        Column[Row + 1] := Vertex;
      end;
  end;
  Shown := Column;
  SetLength(View.Nodes, Length(Shown));
  SetLength(View.Focuses, Length(Shown));
  SetLength(View.Details, Length(Shown));
  SetLength(View.Encodings, Length(Shown));
  SetLength(View.Layers, Length(Shown));
  SetLength(Slot, Count);
  for I := 0 to High(Shown) do begin
    Vertex := Shown[I];
    Slot[Vertex] := I;
    View.Focuses[I] := V[Vertex].Focus;
    View.Encodings[I] := V[Vertex].Encoding;
    View.Layers[I] := Layer[Vertex];
    View.Details[I] := Describe(Vertex);
    with View.Nodes[I], V[Vertex] do begin
      Key := Focus.Key;
      Title := Focus.Name;
      if Focus.Kind <> nkFile then Title := Title + ' · ' + ExtractFileName(Focus.Path) + ':' + IntToStr(Focus.Line + 1);
      // The user can go on from here.
      if Known and Open and (Asked = 0) and (Focus.Kind <> nkFile) then Title := '+ ' + Title;
      Path := Focus.Path;
      case Focus.Kind of
        nkFile: Kind := 'File';
        nkType: Kind := 'Type';
        nkCallable: Kind := 'Function';
        nkMember: Kind := 'Member';
        nkVariable: Kind := 'Variable';
      else Kind := 'Symbol' end;
      Parent := -1;
      State := spUnverified;
      // The centre has the same place in every view, so the picture does not jump.
      Bounds.Left := Layer[Vertex] * ColumnPitch;
      Bounds.Top := Round(Rows[Vertex] * RowPitch);
      Bounds.Right := Bounds.Left + NodeWidth;
      Bounds.Bottom := Bounds.Top + NodeHeight;
    end;
  end;
end;

function StyleText(Style: TSpiderLinkStyle; Sites: Integer): String;
const Names: array[TSpiderLinkStyle] of String = ('validated', 'reported, not validated', 'reported, not followed', 'outdated');
begin
  Result := Names[Style] + ' in ' + Several(Sites, 'place', 'places');
end;

function TBuilder.TitleOf(const P: TPair): String;
var Style: TSpiderLinkStyle; Verb: String;
begin
  Verb := ' ' + LinkVerbs[FamilyOf(P.Kinds)] + ' ';
  if P.Calls and (P.Sites[slValidated] = 0) then Verb := ' may call ';
  Result := V[P.Src].Focus.Name + Verb + V[P.Dst].Focus.Name;
  for Style := Low(Style) to High(Style) do
    if P.Sites[Style] > 0 then Result := Result + LineEnding + StyleText(Style, P.Sites[Style]);
  if P.Sites[slApart] > 0 then Result := Result + ': ' + P.Why;
end;

// The symbols at the other ends, each by the best that is known. Without the symbol itself.
function TBuilder.Counts(const List: TArray<Integer>; Self_: Integer): String;
var Total: array[TSpiderLinkStyle] of Integer; I: Integer; Style: TSpiderLinkStyle;
const Names: array[TSpiderLinkStyle] of String = ('validated', 'reported', 'not followed', 'outdated');
begin
  Result := '';
  FillChar(Total, SizeOf(Total), 0);
  for I in List do
    if (Pairs[I].Src <> Self_) or (Pairs[I].Dst <> Self_) then Inc(Total[Pairs[I].Best]);
  for Style := Low(Style) to High(Style) do
    if Total[Style] > 0 then begin
      if Result <> '' then Result := Result + ', ';
      Result := Result + IntToStr(Total[Style]) + ' ' + Names[Style];
    end;
  if Result = '' then Result := 'none known';
end;

// What keeps the answer about these symbols from being complete, besides those that were
// never asked about.
function TBuilder.Incomplete(const Vertices: TArray<Integer>): String;
var I, Gaps_, Shut: Integer;
begin
  Gaps_ := 0;
  Shut := 0;
  for I in Vertices do begin
    if V[I].Focus.Kind = nkFile then Continue;
    if not V[I].Open then Inc(Shut)
    else if (V[I].Asked > 0) and (V[I].Gaps > 0) then Inc(Gaps_);
  end;
  Result := '';
  if Gaps_ > 0 then Result := ' For ' + Several(Gaps_, 'symbol', 'symbols') + ' some questions have no full answer.';
  if Shut > 0 then Result := Result + ' ' + Several(Shut, 'symbol is in a file that is', 'symbols are in files that are') + ' not open and cannot be asked about.';
end;

function TBuilder.Describe(Vertex: Integer): String;
var In_, Out_: String;
begin
  In_ := Counts(Into[Vertex], Vertex);
  Out_ := Counts(OutOf[Vertex], Vertex);
  with V[Vertex] do begin
    Result := 'Used by: ' + In_ + LineEnding + 'Uses: ' + Out_ + LineEnding;
    if Query.Kinds = [wrInherits] then
      Result := 'Derived classes: ' + In_ + LineEnding + 'Base classes: ' + Out_ + LineEnding;
    if (Focus.Kind = nkFile) and (Query.Kinds = [wrIncludes]) then
      Result := 'Included by: ' + In_ + LineEnding + 'Includes: ' + Out_ + LineEnding + 'Open files only.'
    else if (Focus.Kind = nkFile) and (Query.Kinds = [wrImports]) then
      Result := 'Imported by: ' + In_ + LineEnding + 'Imports: ' + Out_ + LineEnding + 'Module hints only.'
    else if Focus.Kind = nkFile then Result := Result + 'Code outside of functions.'
    else if not Open then Result := Result + 'Its file is not open. Open it to ask about this symbol.'
    else if not Known then Result := Result + 'The current outline does not have it at this place.'
    else if Query.Kinds = [wrInherits] then Result := Result + 'Base clauses are read without an analysis.'
    else if Asked = 0 then Result := Result + 'Not asked about yet, or to be asked again, so there may be more.'
    else if Gaps > 0 then Result := Result + 'Asked, ' + Several(Gaps, 'question has', 'questions have') + ' no full answer.'
    else Result := Result + 'Asked, every question was answered.';
    Result := Result + LineEnding + Focus.Path;
  end;
end;

procedure Mix(var Print: QWord; const S: String);
var I: Integer;
begin
  {$PUSH}{$Q-}{$R-}
  for I := 1 to Length(S) do Print := (Print xor Ord(S[I])) * QWord(1099511628211);
  Print := (Print xor 255) * QWord(1099511628211);
  {$POP}
end;

procedure TBuilder.Finish;
var I, N: Integer; FileLink: TFileLink; Style: TSpiderLinkStyle;
begin
  SetLength(View.Links, Length(Chosen));
  for I := 0 to High(Chosen) do
    with View.Links[I] do begin
      Source := Slot[Pairs[Chosen[I]].Src];
      Target := Slot[Pairs[Chosen[I]].Dst];
      Style := Pairs[Chosen[I]].Best;
      Kinds := Pairs[Chosen[I]].Kinds;
      Title := TitleOf(Pairs[Chosen[I]]);
    end;
  for I := 0 to Count - 1 do Inc(View.Omitted, Ord(Skipped[I] and (Layer[I] = Unplaced)));
  if View.Omitted > 0 then View.Summary := View.Summary + ' ' + Several(View.Omitted, 'more symbol is', 'more symbols are') + ' not shown.';
  if LinksOmitted > 0 then View.Summary := View.Summary + ' ' + Several(LinksOmitted, 'more link is', 'more links are') + ' not drawn.';
  N := Sketch.Left + Lost;
  if N > 0 then View.Summary := View.Summary + ' ' + Several(N, 'report was', 'reports were') + ' left out of this view.';
  // Separately bound the retained presentation, including the map's file pairs.
  // Strings are charged at every reference even when shared with discovery.
  View.Accounted := 512 + Length(View.Summary) + View.InstanceSize + Length(View.FileLinks) * SizeOf(TFileLink) +
    Length(View.Nodes) * (SizeOf(TSpiderVisual) + SizeOf(TSpiderFocus) + 64) +
    Length(View.Links) * (SizeOf(TSpiderLink) + 32) + Length(View.Frontier) * SizeOf(TSpiderFocus);
  for FileLink in View.FileLinks do Inc(View.Accounted, 64 + Length(FileLink.Source) + Length(FileLink.Target));
  for I := 0 to High(View.Nodes) do
    with View.Nodes[I] do Inc(View.Accounted, Length(Title) + Length(Path) + Length(Key) + Length(View.Details[I]));
  for I := 0 to High(View.Frontier) do
    with View.Frontier[I] do Inc(View.Accounted, 96 + Length(Name) + Length(Plain) + Length(Path));
  for I := 0 to High(View.Focuses) do
    with View.Focuses[I] do Inc(View.Accounted, 192 + Length(Name) + Length(Plain) + Length(Path));
  for I := 0 to High(View.Links) do Inc(View.Accounted, Length(View.Links[I].Title));
  if View.Accounted > ViewStore then raise Exception.Create('The view exceeds its memory limit.');
  if G.Capped then View.Summary := View.Summary + ' There was no room for all reports.';
  View.Print := QWord(14695981039346656037);
  Mix(View.Print, IntToStr(Ord(View.Mode)) + #1 + View.Summary);
  for I := 0 to High(View.Nodes) do
    with View.Nodes[I] do Mix(View.Print, Key + #1 + Title + #1 + IntToStr(Bounds.Left) + ':' + IntToStr(Bounds.Top) + #1 + View.Details[I]);
  for I := 0 to High(View.Links) do
    with View.Links[I] do Mix(View.Print, IntToStr(Source) + '>' + IntToStr(Target) + #1 + Title);
  for FileLink in View.FileLinks do begin
    Mix(View.Print, FileLink.Source + '>' + FileLink.Target + IntToStr(Ord(FamilyOf(FileLink.Kinds))));
    for Style := Low(Style) to High(Style) do Mix(View.Print, IntToStr(FileLink.Sites[Style]));
  end;
end;

// What the user can ask about next.
procedure TBuilder.Seek(const Vertices: TArray<Integer>);
var I: Integer;
begin
  // Base clauses are read without the user, and no question finds more derived classes.
  if Query.Kinds = [wrInherits] then Exit;
  for I in Vertices do
    if V[I].Known and V[I].Open and (V[I].Asked = 0) and (V[I].Focus.Kind in [nkCallable, nkType, nkMember, nkVariable]) then
      View.Frontier := View.Frontier + [V[I].Focus];
end;

// The other ends of reports that were not followed. Asking about them can validate a use,
// so without them the user would get no further.
function TBuilder.WithUnproven(const Vertices: TArray<Integer>; Reverse, Forwards: Boolean): TArray<Integer>;
var I, P: Integer; Seen: TArray<Boolean>; List: TArray<Integer>;

  procedure Add(Vertex: Integer);
  begin
    if Seen[Vertex] or (Pairs[P].Best <> slReported) then Exit;
    Seen[Vertex] := True;
    List := List + [Vertex];
  end;

begin
  if Query.Reports then Exit(Vertices);
  List := Copy(Vertices);
  Seen := nil;
  SetLength(Seen, Count);
  for I in Vertices do Seen[I] := True;
  for I in Vertices do begin
    if Reverse then for P in Into[I] do Add(Pairs[P].Src);
    if Forwards then for P in OutOf[I] do Add(Pairs[P].Dst);
  end;
  Result := List;
end;

function TBuilder.LimitText(const Pass: TWebPass): String;
begin
  Result := '';
  if wlDepth in Pass.Limits then Result := Result + ' It goes on beyond the chosen depth.';
  if Pass.Limits * [wlNodes, wlEdges, wlTime] <> [] then Result := Result + ' The search was stopped at its limit.';
end;

// So that nobody takes the uses of a class for everything.
function TBuilder.Apart: String;
begin
  Result := '';
  if Derivations > 0 then Result := ' ' + Several(Derivations, 'relationship', 'relationships') + ' to base or derived classes: choose Inheritance.';
end;

// Relationships at these symbols that were not followed.
function TBuilder.LeftOut(const Vertices: TArray<Integer>; Reverse, Forwards: Boolean): String;
var I, P, Reported, Apart, Old: Integer; Seen: TArray<Boolean>;

  procedure Count_(const List: TArray<Integer>);
  begin
    for P in List do begin
      if Seen[P] then Continue;
      Seen[P] := True;
      case Pairs[P].Best of
        slReported: if not Query.Reports then Inc(Reported);
        slApart: Inc(Apart);
        slOutdated: Inc(Old);
      end;
    end;
  end;

begin
  Reported := 0;
  Apart := 0;
  Old := 0;
  Seen := nil;
  SetLength(Seen, Length(Pairs));
  for I in Vertices do begin
    if Reverse then Count_(Into[I]);
    if Forwards then Count_(OutOf[I]);
  end;
  Result := '';
  if Reported > 0 then Result := Result + ' ' + Several(Reported, 'unverified relationship was', 'unverified relationships were') + ' left out.';
  if Apart > 0 then Result := Result + ' ' + Several(Apart, 'was', 'were') + ' not followed: a file is not open or was opened later, or the reports do not agree.';
  if Old > 0 then Result := Result + ' ' + Several(Old, 'is', 'are') + ' outdated.';
end;

procedure TBuilder.Map;
var I, K: Integer; Known: TDictionary<String, Integer>; Key: String; Style: TSpiderLinkStyle; N: Integer;
begin
  Known := TDictionary<String, Integer>.Create;
  try
    N := 0;
    for I := 0 to High(Pairs) do
      with Pairs[I] do begin
        Key := FileKey(V[Src].Focus.Path) + FileKey(V[Dst].Focus.Path) + IntToStr(Ord(FamilyOf(Kinds)));
        if not Known.TryGetValue(Key, K) then begin
          K := N;
          Inc(N);
          Known.Add(Key, K);
          if K = Length(View.FileLinks) then SetLength(View.FileLinks, K * 2 + 16);
          View.FileLinks[K] := Default(TFileLink);
          View.FileLinks[K].Source := V[Src].Focus.Path;
          View.FileLinks[K].Target := V[Dst].Focus.Path;
        end;
        View.FileLinks[K].Kinds := View.FileLinks[K].Kinds + Kinds;
        for Style := Low(Style) to High(Style) do Inc(View.FileLinks[K].Sites[Style], Sites[Style]);
      end;
    SetLength(View.FileLinks, N);
  finally Known.Free end;
  View.Summary := Format('Relationships found in %d of %s.', [Length(Sketch.Outlines), Several(Sketch.Files, 'open file', 'open files')]) +
    ' Files that are not open were not looked at.';
end;

// The symbols of one file and what they have to do with each other. Who uses stands to
// the left of what is used.
procedure TBuilder.ExploreFile(Center: Integer);
const Rounds = 6;
var I, P, Turn, Outside: Integer; Members: TArray<Integer>; Inside: TArray<Boolean>; Depth: TArray<Integer>; Changed: Boolean; Path: String;

  procedure Add(Linked: Boolean);
  var M: Integer;
  begin
    for M in Members do
      if ((Length(OutOf[M]) + Length(Into[M])) > 0) = Linked then Show(M, Depth[M]);
  end;

begin
  Path := FileKey(V[Center].Focus.Path);
  Inside := nil;
  Depth := nil;
  SetLength(Inside, Count);
  SetLength(Depth, Count);
  Members := nil;
  for I := 0 to Count - 1 do
    if V[I].Known and ((V[I].Focus.Kind = nkType) or
         (not Query.Inheritance and (V[I].Focus.Kind in [nkCallable, nkMember, nkVariable]))) and (FileKey(V[I].Focus.Path) = Path) then begin
      Inside[I] := True;
      Members := Members + [I];
    end;
  // Cycles end with the rounds.
  for Turn := 1 to Rounds do begin
    Changed := False;
    for P := 0 to High(Pairs) do
      with Pairs[P] do
        if Inside[Src] and Inside[Dst] and (Src <> Dst) and Wanted(Pairs[P]) and (Best <> slOutdated) and
           (Depth[Dst] < Min(Rounds, Depth[Src] + 1)) and (Depth[Src] < Turn) then begin
          Depth[Dst] := Min(Rounds, Depth[Src] + 1);
          Changed := True;
        end;
    if not Changed then Break;
  end;
  Add(True);
  Add(False);
  Outside := 0;
  for I in Members do begin
    for P in OutOf[I] do Inc(Outside, Ord(not Inside[Pairs[P].Dst]));
    for P in Into[I] do Inc(Outside, Ord(not Inside[Pairs[P].Src]));
  end;
  LinkShown([]);
  View.Center := -1;
  View.Summary := ExtractFileName(V[Center].Focus.Path) + ': ' + IfThen(Query.Inheritance, Several(Length(Members), 'class or other type', 'classes and other types'),
    Several(Length(Members), 'symbol', 'symbols')) + '.';
  if Members = nil then View.Summary := View.Summary + ' Its outline is not known. The file must be open.';
  if Outside > 0 then View.Summary := View.Summary + ' ' + Several(Outside, 'relationship leads', 'relationships lead') + ' to other files.';
  Seek(Members);
end;

procedure TBuilder.Explore;
var Center, I, Turn, Placed: Integer; Expanded, Focused: TArray<Integer>; O: TWebOptions; R: TWebResult; E: TSpiderFocus; Capped: TWalkLimits;
begin
  Center := VertexOf(Query.Center);
  if Center < 0 then begin
    View.Summary := 'Choose a symbol: put the cursor on it in the source and press Analyze symbol at cursor, or select a file and press Explore from here.';
    Exit;
  end;
  if V[Center].Focus.IsFile and Query.FileSymbols then begin ExploreFile(Center); Exit end;
  Show(Center, 0);
  Expanded := nil;
  for E in Query.Expanded do begin
    I := VertexOf(E);
    if I >= 0 then Expanded := Expanded + [I];
  end;
  Focused := [Center];
  if Query.InDepth > 0 then ShowNeighbours(Center, True);
  if Query.OutDepth > 0 then ShowNeighbours(Center, False);
  // What the user has expanded comes before what is merely farther away.
  repeat
    Placed := Length(Focused);
    for I in Expanded do begin
      Turn := High(Focused);
      while (Turn >= 0) and (Focused[Turn] <> I) do Dec(Turn);
      if (Turn >= 0) or (Layer[I] = Unplaced) then Continue;
      Focused := Focused + [I];
      ShowNeighbours(I, True);
      ShowNeighbours(I, False);
    end;
  until Length(Focused) = Placed;
  O := WebOptions(wmLocal);
  O.ReverseDepth := Query.InDepth;
  O.ForwardDepth := Query.OutDepth;
  O.Candidates := Query.Reports;
  O.UnknownInputs := Query.Reports;
  O.Kinds := Query.Kinds;
  O.Cancel := Cancel;
  R := Walk(G, [Ids[Center]], [], O);
  if R.Cancelled then raise EViewCancelled.Create('Cancelled');
  if Query.Reports then begin
    ShowHits(R.MixedIncoming, -1, 2);
    ShowHits(R.Mixed, 1, 2);
  end else begin
    ShowHits(R.Incoming, -1, 2);
    ShowHits(R.Validated, 1, 2);
  end;
  LinkShown(Focused);
  View.Center := Center; // the slot, later
  View.Summary := 'Around ' + V[Center].Focus.Name + '. Used by: ' + Counts(Into[Center], Center) + '. Uses: ' + Counts(OutOf[Center], Center) + '.';
  if Query.Kinds = [wrInherits] then
    View.Summary := 'Around ' + V[Center].Focus.Name + '. Derived classes: ' + Counts(Into[Center], Center) +
      '. Base classes: ' + Counts(OutOf[Center], Center) + '. Classes that derive from it elsewhere are not searched for.';
  for I in OutOf[Center] do if Pairs[I].Dst = Center then View.Summary := View.Summary + ' It also uses itself.';
  if Query.Kinds = [wrImports] then
    View.Summary := 'Around ' + V[Center].Focus.Name + '. Imported by: ' + Counts(Into[Center], Center) +
      '. Imports: ' + Counts(OutOf[Center], Center) + '. Module hints only. Environment unverified.'
  else if V[Center].Focus.IsFile then
    View.Summary := 'Around ' + V[Center].Focus.Name + '. Included by: ' + Counts(Into[Center], Center) +
      '. Includes: ' + Counts(OutOf[Center], Center) + '. Only open files are checked.'
  else if (V[Center].Asked = 0) and (Query.Kinds <> [wrInherits]) then View.Summary := View.Summary + ' It was not fully asked about yet.'
  else if V[Center].Gaps > 0 then View.Summary := View.Summary + ' ' + Several(V[Center].Gaps, 'question has', 'questions have') + ' no full answer, so there may be more.';
  View.Summary := View.Summary + Apart;
  if not Query.Reports then View.Summary := View.Summary + LeftOut(Focused, True, True);
  Capped := R.Validated.Limits + R.Incoming.Limits;
  if Query.Reports then Capped := Capped + R.Mixed.Limits + R.MixedIncoming.Limits;
  if Capped * [wlNodes, wlEdges, wlTime] <> [] then View.Summary := View.Summary + ' The search was stopped at its limit.';
  Seek(Shown);
end;

procedure TBuilder.Trace;
var A, B, I, K, S, Steps, Vertex, P: Integer; O: TWebOptions; R: TWebResult; Pass: TWebPass; Route: TWebRoute; E: TWebEdge;
  Path, Visited: TArray<Integer>; Text: String;

  procedure ShowRoutes(const Pass: TWebPass);
  var N, M, X: Integer;
  begin
    N := Pass.Find(Ids[B]);
    if N < 0 then Exit;
    for M := 0 to Pass.Hits[N].PathCount - 1 do begin
      Route := Pass.Hits[N].Paths[M];
      Vertex := Back[Route.Seed];
      Show(Vertex, 0);
      for X := 0 to Route.Length - 1 do begin
        E := G.Edges[Route.Steps[X].Edge];
        P := 0;
        while (P <= High(Pairs)) and ((Pairs[P].Src <> Back[E.Src]) or (Pairs[P].Dst <> Back[E.Dst])) do Inc(P);
        Vertex := Back[E.Dst];
        if Route.Steps[X].Reversed then Vertex := Back[E.Src];
        Show(Vertex, X + 1);
        K := High(Chosen);
        while (K >= 0) and (Chosen[K] <> P) do Dec(K);
        if K < 0 then Chosen := Chosen + [P];
      end;
    end;
  end;

  // In words, so that it can be read without the picture.
  function InWords(const Pass: TWebPass): String;
  var N, X: Integer;
  begin
    N := Pass.Find(Ids[B]);
    Result := V[A].Focus.Name;
    Route := Pass.Hits[N].Paths[0];
    for X := 0 to Route.Length - 1 do begin
      E := G.Edges[Route.Steps[X].Edge];
      if Route.Steps[X].Reversed then Result := Result + ' ← ' + V[Back[E.Src]].Focus.Name
      else Result := Result + ' → ' + V[Back[E.Dst]].Focus.Name;
    end;
  end;

  function RouteText(const Pass: TWebPass; const What: String): String;
  var N: Integer;
  begin
    N := Pass.Find(Ids[B]);
    Result := What + ' of ' + Several(Pass.Hits[N].Distance, 'step', 'steps') + ': ' + InWords(Pass) + '.';
    if Pass.Hits[N].PathCount > 1 then Result := Result + ' ' + IntToStr(Pass.Hits[N].PathCount) + ' equally short ones are shown.';
    if Pass.Hits[N].AlternativesCapped then Result := Result + ' There are more.';
    if not Pass.Hits[N].Proven then Result := Result + ' There may be a shorter one.';
  end;

begin
  A := VertexOf(Query.Start);
  B := VertexOf(Query.Finish);
  if (A < 0) or (B < 0) then begin
    Show(A, 0);
    Show(B, 1);
    if (A < 0) and (B < 0) then View.Summary := 'Select a symbol in the graph and press Trace from here, then another one and press Trace to here.'
    else if B < 0 then View.Summary := 'From ' + V[A].Focus.Name + '. Now select where the route shall end and press Trace to here.'
    else View.Summary := 'To ' + V[B].Focus.Name + '. Now select where the route shall begin and press Trace from here.';
    Exit;
  end;
  if V[A].Focus.IsFile <> V[B].Focus.IsFile then begin
    View.Summary := 'Select two files for a dependency route, or two symbols.';
    Exit;
  end;
  O := WebOptions(wmTrace);
  O.Direction := Query.Direction;
  O.Candidates := Query.Reports;
  O.UnknownInputs := Query.Reports;
  O.Kinds := Query.Kinds;
  O.Cancel := Cancel;
  R := Walk(G, [Ids[A]], [Ids[B]], O);
  if R.Cancelled then raise EViewCancelled.Create('Cancelled');
  Pass := R.Validated;
  if Query.Reports then Pass := R.Mixed;
  Visited := [A];
  for I := 0 to Pass.Count - 1 do if Back[Pass.Hits[I].Node] <> A then Visited := Visited + [Back[Pass.Hits[I].Node]];
  View.Found := (R.Validated.Find(Ids[B]) >= 0) or (Query.Reports and (R.Mixed.Find(Ids[B]) >= 0));
  Text := '';
  if A = B then begin
    Show(A, 0);
    for P in OutOf[A] do if Pairs[P].Dst = A then Chosen := Chosen + [P];
    Text := 'Both ends are ' + V[A].Focus.Name + ', so there is nothing to walk.';
    if Chosen <> nil then Text := Text + ' It uses itself.';
  end else if View.Found then begin
    ShowRoutes(R.Validated);
    if Query.Reports then ShowRoutes(R.Mixed);
    if R.Validated.Find(Ids[B]) >= 0 then Text := RouteText(R.Validated, 'Validated route');
    if Query.Reports then begin
      I := R.Mixed.Find(Ids[B]);
      if (I >= 0) and ((R.Validated.Find(Ids[B]) < 0) or
         (R.Mixed.Hits[I].Distance < R.Validated.Hits[R.Validated.Find(Ids[B])].Distance)) then begin
        if Text <> '' then Text := Text + ' ';
        Text := Text + RouteText(R.Mixed, 'Possible route through unverified reports');
      end;
    end;
    if Query.Kinds = [wrInherits] then Text := Text + ' Each step is a base clause. It says nothing about calls or overriding.'
    else Text := Text + ' It follows the source text. That a program ever runs this way is not known.';
    if Query.Direction = wdConnection then Text := Text + ' Steps can point either way, so this is a connection and no dependency.';
  end else begin
    // What was looked at shows where the user can ask further.
    Show(A, 0);
    for I := 0 to Pass.Count - 1 do Show(Back[Pass.Hits[I].Node], Pass.Hits[I].Distance);
    LinkShown([A]);
    Steps := 0;
    for I in Shown do Steps := Max(Steps, Layer[I]);
    if Layer[B] = Unplaced then begin
      Layer[B] := Steps + 1;
      Shown := Shown + [B];
    end;
    Text := 'No route from ' + V[A].Focus.Name + ' to ' + V[B].Focus.Name + ' in what is known: ' +
      Several(Length(Visited), 'symbol was', 'symbols were') + ' looked at. This does not show that there is none.' + LimitText(Pass);
    Path := Visited;
    Text := Text + LeftOut(Path, Query.Direction <> wdForward, Query.Direction <> wdReverse);
    if Pass.Find(Ids[B]) < 0 then Path := Path + [B];
    Text := Text + Incomplete(Path);
  end;
  View.Summary := Text;
  if not View.Found then begin
    // Asking about the end finds the way from there, too.
    Path := [A, B];
    for S in Visited do if (S <> A) and (S <> B) then Path := Path + [S];
    if A <> B then Seek(WithUnproven(Path, Query.Direction <> wdForward, Query.Direction <> wdReverse));
    if (View.Frontier <> nil) and (A <> B) then
      View.Summary := View.Summary + ' ' + Several(Length(View.Frontier), 'symbol on the way was', 'symbols on the way were') + ' never asked about.';
  end;
  View.Center := A;
end;

procedure TBuilder.Impact;
var Center, I, K, Unknown: Integer; O: TWebOptions; R: TWebResult; Pass: TWebPass; Visited: TArray<Integer>; Files: TStringList;
  Text: String; P: Integer; Hidden: Integer;
begin
  Center := VertexOf(Query.Center);
  if Center < 0 then begin
    View.Summary := 'Choose a symbol: put the cursor on it in the source and press Analyze symbol at cursor.';
    Exit;
  end;
  O := WebOptions(wmImpact);
  O.ReverseDepth := Query.ImpactDepth;
  O.Candidates := Query.Reports;
  O.UnknownInputs := Query.Reports;
  O.Kinds := Query.Kinds;
  O.Cancel := Cancel;
  R := Walk(G, [Ids[Center]], [], O);
  if R.Cancelled then raise EViewCancelled.Create('Cancelled');
  Pass := R.Validated;
  if Query.Reports then Pass := R.Mixed;
  Show(Center, 0);
  Visited := [Center];
  Files := TStringList.Create;
  try
    Files.CaseSensitive := False;
    for I := 0 to Pass.Count - 1 do begin
      if Pass.Hits[I].Distance = 1 then Inc(View.Direct) else Inc(View.Indirect);
      K := Back[Pass.Hits[I].Node];
      Visited := Visited + [K];
      if Files.IndexOf(V[K].Focus.Path) < 0 then Files.Add(V[K].Focus.Path);
    end;
    ShowHits(Pass, -1, 1);
    // Users in files that nobody has read. They are shown, but not counted.
    Unknown := 0;
    if Query.Reports then
      for I in Copy(Shown) do
        for P in Into[I] do
          if (Pairs[P].Best = slApart) and (Layer[Pairs[P].Src] = Unplaced) and (Abs(Layer[I]) < Query.ImpactDepth) then begin
            Show(Pairs[P].Src, Layer[I] - 1);
            if Layer[Pairs[P].Src] <> Unplaced then Inc(Unknown);
          end;
    LinkShown([Center]);
    Text := 'Potential dependents of ' + V[Center].Focus.Name + ' in what is known: ' + IntToStr(View.Direct) + ' direct, ' +
      IntToStr(View.Indirect) + ' indirect';
    if Files.Count > 0 then begin
      Text := Text + ' in ' + Several(Files.Count, 'file', 'files') + ' (';
      Hidden := Max(0, Files.Count - 4);
      // Show full paths for names which would otherwise be indistinguishable.
      for I := 0 to Min(3, Files.Count - 1) do begin
        K := 0;
        for P := 0 to Files.Count - 1 do
          if SameText(ExtractFileName(Files[P]), ExtractFileName(Files[I])) then Inc(K);
        if K = 1 then Files[I] := ExtractFileName(Files[I]);
      end;
      while Files.Count > 4 do Files.Delete(4);
      Text := Text + String.Join(', ', Files.ToStringArray);
      if Hidden > 0 then Text := Text + ' and ' + IntToStr(Hidden) + ' more';
      Text := Text + ')';
    end;
    Text := Text + '.' + LimitText(Pass);
    if Unknown > 0 then
      if Query.Inheritance then Text := Text + ' ' + Several(Unknown, 'more class is', 'more classes are') + ' shown but not counted.'
      else Text := Text + ' ' + Several(Unknown, 'more use is', 'more uses are') + ' shown but not counted.';
    Text := Text + Apart;
    if Query.Kinds = [wrInherits] then Text := Text + ' Only derived classes, not the code that uses them or the functions that they override.';
    Text := Text + LeftOut(Visited, True, False);
    Seek(WithUnproven(Visited, True, False));
    if View.Frontier <> nil then Text := Text + ' ' + Several(Length(View.Frontier), 'symbol here was', 'symbols here were') + ' never asked about.';
    Text := Text + Incomplete(Visited);
    Text := Text + ' Finding nobody does not make a change safe, and what a program does at run time is not known.';
    View.Summary := Text;
  finally Files.Free end;
  View.Center := Center;
end;

function TBuilder.Build: TExploreView;
var Numbers: TArray<Integer>; I, K, Center: Integer; E: TSpiderFocus;
begin
  Keys := TDictionary<String, Integer>.Create;
  Asked := TDictionary<String, Integer>.Create;
  for I := 0 to High(Sketch.Asked) do Asked.AddOrSetValue(Sketch.Asked[I], Sketch.AskedGaps[I]);
  View := TExploreView.Create;
  View.Semantic := True;
  View.FileWalk := (Query.Kinds = [wrIncludes]) or (Query.Kinds = [wrImports]);
  View.Mode := Query.Mode;
  View.Center := -1;
  ReadVertices(Numbers);
  // They have to be there before the graph is built.
  if Query.Mode in [emExplore, emImpact] then begin
    VertexOf(Query.Center);
    for E in Query.Expanded do VertexOf(E);
    if Query.Center.IsFile and (Query.Mode = emExplore) and Query.FileSymbols then
      for I := 0 to High(Sketch.Outlines) do
        if FileKey(Sketch.Outlines[I].Path) = Query.Center.Key then
          for K := 0 to High(Sketch.Outlines[I].Symbols) do begin
            if K and 63 = 0 then Look;
            if (Sketch.Outlines[I].Symbols[K].Kind in [nkCallable, nkType]) and (K < 2000) then
              VertexOf(FocusOf(Sketch.Outlines[I], K, Sketch.Epoch));
          end;
  end else if Query.Mode = emTrace then begin
    VertexOf(Query.Start);
    VertexOf(Query.Finish);
  end;
  SetLength(V, Count);
  BuildGraph(Numbers);
  CollectPairs;
  SetLength(Layer, Count);
  SetLength(Skipped, Count);
  for I := 0 to Count - 1 do Layer[I] := Unplaced;
  if (Query.Mode in [emExplore, emImpact]) and (Query.Kinds * [wrReferences] <> []) and not Query.Center.IsFile then begin
    Center := VertexOf(Query.Center);
    for I := 0 to High(Sketch.Facts) do
      with Sketch.Facts[I] do
        if (Kind = wrInherits) and not Outdated and ((Numbers[Src] = Center) or (Numbers[Dst] = Center)) then Inc(Derivations);
  end;
  case Query.Mode of
    emMap: Map;
    emExplore: Explore;
    emTrace: Trace;
    emImpact: Impact;
  end;
  if (Query.Kinds = [wrIncludes]) and (Query.Mode in [emTrace, emImpact]) then
    View.Summary := View.Summary + ' Include dependencies only, between open files.';
  if (Query.Kinds = [wrImports]) and (Query.Mode in [emTrace, emImpact]) then
    View.Summary := View.Summary + ' Import hints between open modules only. Environment and execution unknown.';
  Center := View.Center;
  Arrange;
  if Center >= 0 then View.Center := Slot[Center];
  Finish;
  Result := View;
  View := nil;
end;

function BuildView(const Sketch: TSpiderSketch; const Query: TExploreQuery; Cancel: TWebCancel): TExploreView;
var B: TBuilder;
begin
  B := TBuilder.Create;
  try
    B.Sketch := Sketch;
    B.Query := Query;
    B.Cancel := Cancel;
    try
      Result := B.Build;
    except
      on EViewCancelled do Result := nil;
    end;
  finally B.Free end;
end;

end.
