// SPDX-License-Identifier: GPL-2.0-or-later
unit SpiderWalk;

{$mode delphi}{$H+}

interface

uses SysUtils, SpiderGraph;

const
  MaxDepth = 6;
  MaxVisits = 5000;
  MaxExams = 20000;
  MaxPaths = 3;
  MaxWalkMs = 100;
  Dependencies = [wrIncludes..wrUsesType];

type
  TWebMode = (wmLocal, wmImpact, wmTrace, wmStructure);
  TWalkLimit = (wlDepth, wlNodes, wlEdges, wlTime, wlCancelled, wlPaths);
  TWalkLimits = set of TWalkLimit;
  TWebOptions = record
    Mode: TWebMode;
    Direction: TDirection;
    Kinds: TRelations;
    ForwardDepth, ReverseDepth, NodeLimit, EdgeLimit, PathLimit, TimeMs: Integer;
    Candidates, UnknownInputs: Boolean;
    Cancel: TWebCancel;
  end;
  TWebStep = record
    Edge: Integer;
    Reversed: Boolean;
  end;
  TWebRoute = record
    Seed, Length: Integer;
    Risk: TGrade;
    Steps: array[0..MaxDepth-1] of TWebStep;
  end;
  TWebHit = record
    Node, Distance, PathCount: Integer;
    Proven, AlternativesCapped, FileBoundary: Boolean;
    Paths: array[0..MaxPaths-1] of TWebRoute;
  end;
  TWebHits = array of TWebHit;
  TBoundary = record
    Node, NextEdge: Integer;
    Reason: TWalkLimit;
  end;
  TWebPass = record
    Hits, OtherLayer: TWebHits; // secondary distance when both file and terminal paths exist
    Frontier: array of TBoundary;
    Limits: TWalkLimits;
    Examined, Excluded, Count: Integer;
    Direction: TDirection;
    function Find(Node: Integer): Integer;
  end;
  TWebResult = record
    Instance: Int64;
    Snapshot: QWord;
    CoverageGaps, Visited, Examined: Integer;
    Validated, Mixed, Incoming, MixedIncoming: TWebPass;
    MixedRequested, Cancelled: Boolean;
    function Current(Graph: TWebGraph): Boolean;
  end;

function WebOptions(Mode: TWebMode): TWebOptions;
// Pass concrete seeds (including any explicitly selected members). Trace
// targets are read from the same frozen graph. No implicit member expansion.
function Walk(Graph: TWebGraph; const Seeds, Targets: array of Integer;
  const Options: TWebOptions): TWebResult;

implementation

uses Math;

function WebOptions(Mode: TWebMode): TWebOptions;
begin
  Result := Default(TWebOptions);
  Result.Mode := Mode;
  Result.Kinds := Dependencies;
  Result.ForwardDepth := MaxDepth;
  Result.ReverseDepth := MaxDepth;
  Result.NodeLimit := MaxVisits;
  Result.EdgeLimit := MaxExams;
  Result.PathLimit := MaxPaths;
  Result.TimeMs := MaxWalkMs;
  case Mode of
    wmLocal: begin Result.ForwardDepth := 1; Result.ReverseDepth := 1 end;
    wmImpact: begin Result.ReverseDepth := 2; Result.Direction := wdReverse end;
    wmStructure: Result.Kinds := [wrContains];
  end;
end;

function TWebPass.Find(Node: Integer): Integer;
begin
  for Result := 0 to Count-1 do if Hits[Result].Node=Node then Exit;
  Result := -1;
end;

function TWebResult.Current(Graph: TWebGraph): Boolean;
begin
  Result := not Cancelled and Graph.Frozen and (Graph.Instance=Instance) and (Graph.Version=Snapshot);
end;

type
  TWalker = class
    G: TWebGraph;
    Opt: TWebOptions;
    StartTime: QWord;
    Answer: TWebResult;
    Seeds: TWebIds;
    IsSeed, Target: array of Boolean;
    Ordering: TWebHits;
    procedure OrderHits(var Hits: TWebHits);
    function HitOrder(A,B: Integer): Integer;
    function RouteOrder(const A,B: TWebRoute): Integer;
    procedure InsertPath(var Hit: TWebHit; const Path: TWebRoute);
    procedure RunPass(var Pass: TWebPass; Direction: TDirection; Allowed: TGrade);
    function Stopped(out Reason: TWalkLimit): Boolean;
  end;

function TWalker.Stopped(out Reason: TWalkLimit): Boolean;
begin
  if Answer.Cancelled or (Assigned(Opt.Cancel) and Opt.Cancel()) then begin
    Answer.Cancelled := True;
    Reason := wlCancelled;
    Exit(True);
  end;
  Reason := wlTime;
  Result := GetTickCount64-StartTime >= QWord(Opt.TimeMs);
end;

function NextNode(const E: TWebEdge; Reverse: Boolean): Integer;
begin
  if Reverse then Result := E.Src else Result := E.Dst;
end;

function TWalker.HitOrder(A,B: Integer): Integer;
var X,Y: ^TWebHit;
begin
  X := @Ordering[A]; Y := @Ordering[B];
  Result := X^.Distance-Y^.Distance;
  if Result=0 then Result := G.CompareNodes(X^.Node,Y^.Node);
end;

procedure TWalker.OrderHits(var Hits: TWebHits);
var I,J: Integer; Ids: TWebIds; Sorted: TWebHits;
begin
  Ordering := Hits;
  try
    for I := 1 to High(Hits) do
      if HitOrder(I-1,I)>0 then begin
        SetLength(Ids,Length(Hits));
        SetLength(Sorted,Length(Hits));
        for J := 0 to High(Ids) do Ids[J] := J;
        SortWebIds(Ids,Length(Ids),HitOrder);
        for J := 0 to High(Ids) do Sorted[J] := Hits[Ids[J]];
        Hits := Sorted;
        Break;
      end;
  finally Ordering := nil end;
end;

function TWalker.RouteOrder(const A,B: TWebRoute): Integer;
var I: Integer; X,Y: TWebEdge;
begin
  Result := G.CompareNodes(A.Seed,B.Seed);
  for I := 0 to A.Length-1 do begin
    if Result<>0 then Exit;
    X := G.Edges[A.Steps[I].Edge]; Y := G.Edges[B.Steps[I].Edge];
    Result := G.CompareNodes(NextNode(X,A.Steps[I].Reversed),NextNode(Y,B.Steps[I].Reversed));
    if Result=0 then Result := Ord(X.Kind)-Ord(Y.Kind);
    if Result=0 then Result := G.CompareNodes(X.Src,Y.Src);
    if Result=0 then Result := G.CompareNodes(X.Dst,Y.Dst);
  end;
end;

procedure TWalker.InsertPath(var Hit: TWebHit; const Path: TWebRoute);
var I,J,C: Integer;
begin
  I := 0;
  while I<Hit.PathCount do begin
    C := RouteOrder(Path,Hit.Paths[I]);
    if C=0 then Exit;
    if C<0 then Break;
    Inc(I);
  end;
  if Hit.PathCount=Opt.PathLimit then Hit.AlternativesCapped := True
  else Inc(Hit.PathCount);
  for J := Hit.PathCount-1 downto I+1 do Hit.Paths[J] := Hit.Paths[J-1];
  if I<Opt.PathLimit then Hit.Paths[I] := Path;
end;

procedure TWalker.RunPass(var Pass: TWebPass; Direction: TDirection; Allowed: TGrade);
var
  Visited, Layer, Next: TWebIds;
  LayerCount, NextCount, Depth, MaxHops, Current, Cursor, Node, Dest, EdgeId,
    I,J,P,Q,State,LimitOut,LimitIn,FrontCount,HitIndex,Parent,FirstNew: Integer;
  Rev, Reached, Terminal: Boolean;
  Why: TWalkLimit;
  E: TWebEdge;
  Path: TWebRoute;

  procedure Boundary(V,Edge: Integer; Reason: TWalkLimit);
  begin
    Include(Pass.Limits,Reason);
    if FrontCount=Length(Pass.Frontier) then SetLength(Pass.Frontier,FrontCount*2+8);
    Pass.Frontier[FrontCount].Node := V;
    Pass.Frontier[FrontCount].NextEdge := Edge;
    Pass.Frontier[FrontCount].Reason := Reason;
    Inc(FrontCount);
  end;

  procedure HaltLayer(Reason: TWalkLimit; Pending: Integer);
  var K: Integer;
  begin
    for K := Cursor to LayerCount-1 do begin
      Boundary(Layer[K],Pending,Reason);
      Pending := -1;
    end;
    SortWebIds(Next,NextCount,G.CompareNodes);
    for K := 0 to NextCount-1 do Boundary(Next[K],-1,Reason);
  end;

  function AddHit(V,D,Key: Integer): Integer;
  begin
    if Answer.Visited>=Opt.NodeLimit then Exit(-1);
    Result := Pass.Count;
    if Pass.Count=Length(Pass.Hits) then
      SetLength(Pass.Hits,Min(Opt.NodeLimit,Pass.Count*2+8));
    Inc(Answer.Visited);
    Inc(Pass.Count);
    Pass.Hits[Result].Node := V;
    Pass.Hits[Result].Distance := D;
    Pass.Hits[Result].FileBoundary := Key<>V;
    Visited[Key] := Result;
  end;

  function TakeIncoming: Boolean;
  var X,Y: TWebEdge; C: Integer;
  begin
    if P=LimitOut then Exit(True);
    if Q=LimitIn then Exit(False);
    X := G.Edges[G.Adjacent(P,False)];
    Y := G.Edges[G.Adjacent(Q,True)];
    C := G.CompareNodes(Y.Src,X.Dst);
    if C=0 then C := Ord(Y.Kind)-Ord(X.Kind);
    if C=0 then C := G.CompareNodes(Y.Src,X.Src);
    if C=0 then C := G.CompareNodes(Y.Dst,X.Dst);
    Result := C<0;
  end;

  function Permitted: Boolean;
  begin
    Result := False;
    if not (E.Kind in Opt.Kinds) or (E.Best>Allowed) then Exit;
    if Opt.Mode=wmStructure then Exit(E.Kind=wrContains);
    if not (E.Kind in Dependencies) then Exit;
    // A fallback reference can leave a file seed, never a file reached
    // through an include. In reverse it can arrive only as a terminal.
    if (E.Kind=wrReferences) and G.Nodes[E.Src].IsFile and not Rev and (Depth<>0) then Exit;
    Result := True;
  end;

begin
  Pass.Direction := Direction;
  if Direction=wdReverse then MaxHops := Opt.ReverseDepth else MaxHops := Opt.ForwardDepth;
  SetLength(Visited,2*G.NodeCount);
  if G.NodeCount>0 then FillChar(Visited[0],Length(Visited)*SizeOf(Integer),$FF);
  Layer := Copy(Seeds); LayerCount := Length(Layer);
  SetLength(Next,Opt.NodeLimit);
  FrontCount := 0; Reached := False;
  try
    for I := 0 to LayerCount-1 do begin
      Node := Layer[I];
      if Stopped(Why) or (Answer.Visited>=Opt.NodeLimit) then begin
        if Answer.Visited>=Opt.NodeLimit then Why := wlNodes;
        for J := I to LayerCount-1 do Boundary(Layer[J],-1,Why);
        Exit;
      end;
      HitIndex := AddHit(Node,0,Node);
      Path := Default(TWebRoute); Path.Seed := Node;
      InsertPath(Pass.Hits[HitIndex],Path);
      Pass.Hits[HitIndex].Proven := True;
      if Target[Node] then Reached := True;
    end;
    Depth := 0;
    while (LayerCount>0) and not Reached do begin
      NextCount := 0;
      FirstNew := Pass.Count;
      for Cursor := 0 to LayerCount-1 do begin
        Node := Layer[Cursor];
        Parent := Visited[Node];
        if Stopped(Why) then begin HaltLayer(Why,-1); Exit end;
        if G.Nodes[Node].Kind in [nkExternal,nkUnresolved] then Continue;
        P := G.First(Node,False); LimitOut := G.AfterLast(Node,False);
        Q := G.First(Node,True); LimitIn := G.AfterLast(Node,True);
        if Direction=wdReverse then P := LimitOut;
        if Direction=wdForward then Q := LimitIn;
        while (P<LimitOut) or (Q<LimitIn) do begin
          Rev := TakeIncoming;
          if Rev then begin EdgeId := G.Adjacent(Q,True); Inc(Q) end
          else begin EdgeId := G.Adjacent(P,False); Inc(P) end;
          if Answer.Examined>=Opt.EdgeLimit then begin HaltLayer(wlEdges,EdgeId); Exit end;
          if ((Answer.Examined and 63)=0) and Stopped(Why) then begin HaltLayer(Why,EdgeId); Exit end;
          Inc(Answer.Examined); Inc(Pass.Examined);
          E := G.Edges[EdgeId];
          if not Permitted then begin Inc(Pass.Excluded); Continue end;
          Dest := NextNode(E,Rev);
          // Reaching F via an ownerless use must never feed a file walk,
          // even when another seed independently reaches F by includes.
          State := Dest;
          if (E.Kind=wrReferences) and Rev and G.Nodes[Dest].IsFile then begin
            if IsSeed[Dest] then Continue;
            Inc(State,G.NodeCount);
          end;
          HitIndex := Visited[State];
          if (HitIndex>=0) and (Pass.Hits[HitIndex].Distance<=Depth) then Continue;
          if Depth=MaxHops then begin Boundary(Node,EdgeId,wlDepth); Break end;
          Terminal := (State<>Dest) or
            (G.Nodes[Dest].Kind=nkExternal);
          if HitIndex<0 then begin
            HitIndex := AddHit(Dest,Depth+1,State);
            if HitIndex<0 then begin HaltLayer(wlNodes,EdgeId); Exit end;
            if not Terminal then begin Next[NextCount] := Dest; Inc(NextCount) end;
            if Target[Dest] then Reached := True;
          end;
          for I := 0 to Pass.Hits[Parent].PathCount-1 do begin
            Path := Pass.Hits[Parent].Paths[I];
            Path.Steps[Depth].Edge := EdgeId;
            Path.Steps[Depth].Reversed := Rev;
            Inc(Path.Length);
            if Path.Risk<E.Best then Path.Risk := E.Best;
            InsertPath(Pass.Hits[HitIndex],Path);
          end;
          if Pass.Hits[Parent].AlternativesCapped then Pass.Hits[HitIndex].AlternativesCapped := True;
          if Pass.Hits[HitIndex].AlternativesCapped then Include(Pass.Limits,wlPaths);
        end;
      end;
      for Current := FirstNew to Pass.Count-1 do Pass.Hits[Current].Proven := True;
      SortWebIds(Next,NextCount,G.CompareNodes);
      Layer := Copy(Next,0,NextCount);
      LayerCount := NextCount;
      Inc(Depth);
    end;
  finally
    // Seeds are only visible results for zero-hop traces.
    J := 0; P := 0;
    for I := 0 to Pass.Count-1 do begin
      Node := Pass.Hits[I].Node;
      if (Pass.Hits[I].Distance=0) and not Target[Node] then Continue;
      if Pass.Hits[I].FileBoundary then Q := Visited[Node]
      else Q := Visited[G.NodeCount+Node];
      if (Q>=0) and (Q<I) then begin
        if P=Length(Pass.OtherLayer) then SetLength(Pass.OtherLayer,P*2+4);
        Pass.OtherLayer[P] := Pass.Hits[I];
        Inc(P);
        Continue;
      end;
      if I<>J then Pass.Hits[J] := Pass.Hits[I];
      Inc(J);
    end;
    SetLength(Pass.OtherLayer,P);
    Pass.Count := J;
    SetLength(Pass.Hits,J);
    OrderHits(Pass.Hits);
    OrderHits(Pass.OtherLayer);
    SetLength(Pass.Frontier,FrontCount);
  end;
end;

function Walk(Graph: TWebGraph; const Seeds, Targets: array of Integer;
  const Options: TWebOptions): TWebResult;
var W: TWalker; I,V,N: Integer; D: TDirection; MaxGrade: TGrade;
begin
  if not Graph.Frozen then raise EInvalidOp.Create('Freeze graph before traversal');
  if (Length(Seeds)>MaxVisits) or (Length(Targets)>MaxVisits) then
    raise ERangeError.Create('Too many explicit endpoints');
  W := TWalker.Create;
  try
    W.StartTime := GetTickCount64;
    W.G := Graph;
    W.Answer.Instance := Graph.Instance;
    W.Answer.Snapshot := Graph.Version;
    W.Answer.CoverageGaps := Graph.CoverageGaps;
    W.Opt := Options;
    with W.Opt do begin
      ForwardDepth := EnsureRange(ForwardDepth,0,MaxDepth);
      ReverseDepth := EnsureRange(ReverseDepth,0,MaxDepth);
      EdgeLimit := EnsureRange(EdgeLimit,0,MaxExams);
      NodeLimit := EnsureRange(NodeLimit,0,MaxVisits);
      PathLimit := EnsureRange(PathLimit,1,MaxPaths);
      TimeMs := EnsureRange(TimeMs,0,MaxWalkMs);
    end;
    SetLength(W.Target,Graph.NodeCount);
    SetLength(W.IsSeed,Graph.NodeCount);
    SetLength(W.Seeds,Length(Seeds));
    N := 0;
    for I := 0 to High(Seeds) do begin
      V := Graph.Canonical(Seeds[I]);
      if W.IsSeed[V] then Continue;
      W.IsSeed[V] := True;
      W.Seeds[N] := V;
      Inc(N);
    end;
    SetLength(W.Seeds,N);
    SortWebIds(W.Seeds,N,Graph.CompareNodes);
    if Options.Mode=wmTrace then
      for I := 0 to High(Targets) do W.Target[Graph.Canonical(Targets[I])] := True;
    D := Options.Direction;
    if Options.Mode=wmLocal then D := wdForward;
    if Options.Mode=wmImpact then D := wdReverse;
    W.RunPass(W.Answer.Validated,D,wgValidated);
    if Options.Mode=wmLocal then W.RunPass(W.Answer.Incoming,wdReverse,wgValidated);
    if Options.Candidates then begin
      W.Answer.MixedRequested := True;
      if Options.UnknownInputs then MaxGrade := wgUncertain else MaxGrade := wgCandidate;
      W.RunPass(W.Answer.Mixed,D,MaxGrade);
      if Options.Mode=wmLocal then W.RunPass(W.Answer.MixedIncoming,wdReverse,MaxGrade);
    end;
    Result := W.Answer;
  finally W.Free end;
end;

end.
