// SPDX-License-Identifier: GPL-2.0-or-later
unit SpiderGraph;

{$mode delphi}{$H+}

interface

uses SysUtils, Generics.Collections;

const
  MaxWebNodes = 50000;
  MaxWebEdges = 150000;
  MaxWebSites = 300000;
  MaxWebBytes = 96 * 1024 * 1024;

type
  TNodeKind = (nkGroup, nkFile, nkModule, nkType, nkCallable, nkMember,
    nkVariable, nkExternal, nkUnresolved);
  TRelation = (wrContains, wrIncludes, wrImports, wrReferences, wrCalls,
    wrInherits, wrImplements, wrOverrides, wrUsesType, wrAlias);
  TRelations = set of TRelation;
  TDirection = (wdForward, wdReverse, wdConnection);
  TSupport = (wsUnresolved, wsStructure, wsReport, wsInference, wsProof, wsContradiction);
  TFreshness = (wfUnknown, wfMatched, wfStale);
  TApplicability = (waUnknown, waApplicable, waIncompatible);
  TGrade = (wgValidated, wgCandidate, wgUncertain, wgExcluded);
  TAnswer = (anUnrequested, anQueued, anRunning, anUnsupported, anUnavailable,
    anUnanswered, anCancelled, anEmpty, anAnswered);
  TWebCancel = function: Boolean of object;
  TWebIds = array of Integer;

  // Opaque, case-preserving keys supplied by the workspace. Configuration
  // includes effective translation-unit / interpreter context.
  TWebNode = record
    Root, Config, Source, Qualified, Signature, Linkage, Binding: String;
    Kind: TNodeKind;
    Provisional: Boolean;
    function Key: String;
    function IsFile: Boolean;
    function IsSymbol: Boolean;
  end;

  TWebSite = record
    Source, Incarnation: String;
    First, Limit: Integer; // normalized half-open offsets
    Encoding, OriginalRange: String;
  end;
  TWebInput = record
    Key, Fingerprint: String;
  end;
  TInputs = array of TWebInput;
  TWebFact = record
    Src, Dst: Integer;
    Kind: TRelation;
    Site: TWebSite;
    Origin, Provider, Method, Reason, Proof, Roles: String;
    Session, Sequence, Fence: QWord;
    Seed: Integer;
    Direction: TDirection;
    Inputs: TInputs;
    Support: TSupport;
    SiteState, TargetState, InputState, IndexState: TFreshness;
    Applies: TApplicability;
    function Grade: TGrade;
  end;
  TCoverage = record
    Scope, Reason: String;
    Seed: Integer;
    Kind: TRelation;
    Direction: TDirection;
    Sequence: QWord;
    Answer: TAnswer;
    Count: Integer;
    Capped, SuspectedCap, Stale, Evicted: Boolean;
    function Gap: Boolean;
  end;
  TWebEdge = record
    Src, Dst, Start, Count: Integer; // contiguous range in sorted origins
    Kind: TRelation;
    Best: TGrade;
    Witness: Integer; // evidence offset of a strongest site, -1 for excluded edges
    Sites: array[TGrade] of Integer; // unique sites by strongest witness
  end;

  TWebGraph = class
  private
    FKeys: TDictionary<String,Integer>;
    FNodes: array of TWebNode;
    FFacts: array of TWebFact;
    FCoverage: array of TCoverage;
    FEdges: array of TWebEdge;
    FCanonical, FOrder, FOut, FIn, FFirstOut, FFirstIn: TWebIds;
    FGrades: array of TGrade;
    FNodeCount, FCount, FEdgeCount, FCoverCount, FBytes, FMaxBytes: Integer;
    FFence, FVersion: QWord;
    FInstance: Int64;
    FFrozen, FCapped, FBuilding: Boolean;
    FCancel: TWebCancel;
    FGapCount: Integer;
    procedure CheckBuild(Index: Integer);
    procedure ClearView;
    function Reserve(Bytes: Int64): Boolean;
    procedure Changed;
    procedure Mutable;
    function CompareFacts(A, B: Integer): Integer;
    function CompareSites(A, B: Integer): Integer;
    procedure ResolveAliases;
    procedure ResolveSites;
    procedure BuildEdges;
    function ValidFact(const F: TWebFact): Boolean;
    function GetNode(Id: Integer): TWebNode;
    function GetEdge(Id: Integer): TWebEdge;
    function GetCoverage(Id: Integer): TCoverage;
  public
    constructor Create(ByteLimit: Integer = MaxWebBytes);
    destructor Destroy; override;
    function Intern(const N: TWebNode): Integer;
    function Add(const Fact: TWebFact; ExpectedFence: QWord): Boolean;
    // One atomic query replacement. Scope identifies the provider, seed,
    // kind, direction and configuration. Empty answers replace old origins.
    function Submit(const C: TCoverage; const Facts: array of TWebFact;
      ExpectedFence: QWord; Cancel: TWebCancel = nil): Boolean;
    procedure RemoveOrigin(const Origin: String);
    procedure Invalidate(const InputKey: String; const Root: String = '');
    function TryFreeze(ExpectedFence: QWord; Cancel: TWebCancel): Boolean;
    procedure Freeze;
    procedure Thaw;
    function CompareNodes(A, B: Integer): Integer;
    function Canonical(Id: Integer): Integer;
    function Observation(Id: Integer): TWebFact;
    function Evidence(EdgeId, Offset: Integer; out Grade: TGrade): TWebFact;
    function First(Id: Integer; Reverse: Boolean): Integer;
    function AfterLast(Id: Integer; Reverse: Boolean): Integer;
    function Adjacent(Index: Integer; Reverse: Boolean): Integer;
    function CoverageGaps: Integer;
    property Nodes[Id: Integer]: TWebNode read GetNode;
    property Edges[Id: Integer]: TWebEdge read GetEdge;
    property Coverage[Id: Integer]: TCoverage read GetCoverage;
    property NodeCount: Integer read FNodeCount;
    property EdgeCount: Integer read FEdgeCount;
    property FactCount: Integer read FCount;
    property CoverageCount: Integer read FCoverCount;
    property AccountedBytes: Integer read FBytes;
    property Capped: Boolean read FCapped;
    property Frozen: Boolean read FFrozen;
    property Fence: QWord read FFence;
    property Version: QWord read FVersion;
    property Instance: Int64 read FInstance;
  end;
  TIdCompare = function(A, B: Integer): Integer of object;

procedure SortWebIds(var Ids: TWebIds; Count: Integer; Compare: TIdCompare;
  Cancel: TWebCancel = nil);

implementation

uses Math;

var NextGraphInstance: Int64;
type EWebCancelled = class(Exception);

function Ordinal(const A, B: String): Integer;
var N: Integer;
begin
  N := Min(Length(A),Length(B));
  if N > 0 then begin
    Result := CompareByte(A[1],B[1],N);
    if Result <> 0 then Exit;
  end;
  Result := Length(A)-Length(B);
end;

function TWebNode.Key: String;
begin
  Result := Root+#0+Config+#0+Source+#0+Qualified+#0+Chr(Ord(Kind)+1)+
    Signature+#0+Linkage+#0+Binding+#0+Chr(Ord(Provisional)+1);
end;

function TWebNode.IsFile: Boolean;
begin Result := Kind in [nkFile,nkModule] end;

function TWebNode.IsSymbol: Boolean;
begin Result := Kind in [nkType,nkCallable,nkMember,nkVariable] end;

function TWebFact.Grade: TGrade;
begin
  Result := wgExcluded;
  if (Applies <> waApplicable) or (SiteState <> wfMatched) or
     (TargetState <> wfMatched) or (InputState = wfStale) or
     (IndexState = wfStale) or (Support in [wsUnresolved,wsContradiction]) then Exit;
  if ((Support=wsProof) and (Proof='')) or
     ((Support=wsStructure) and (Kind<>wrContains)) then Exit;
  if InputState = wfUnknown then Exit(wgUncertain);
  if Support in [wsReport,wsInference] then Exit(wgCandidate);
  if ((Support = wsProof) and (Proof <> '')) or
     ((Kind = wrContains) and (Support = wsStructure)) then Result := wgValidated;
end;

function TCoverage.Gap: Boolean;
begin
  Result := not (Answer in [anAnswered,anEmpty]) or Capped or SuspectedCap or Stale or Evicted;
end;

// Stable bottom-up merge. No dependence on locale or input permutation.
procedure SortWebIds(var Ids: TWebIds; Count: Integer; Compare: TIdCompare; Cancel: TWebCancel);
var Tmp: TWebIds; Width, L, M, R, A, B, I: Integer;
begin
  if Count < 2 then Exit;
  SetLength(Tmp,Count);
  Width := 1;
  while Width < Count do begin
    L := 0;
    while L < Count do begin
      M := Min(L+Width,Count);
      R := Min(M+Width,Count);
      A := L; B := M;
      for I := L to R-1 do begin
        if ((I and 127)=0) and Assigned(Cancel) and Cancel() then raise EWebCancelled.Create('Sort cancelled');
        if (B=R) or ((A<M) and (Compare(Ids[A],Ids[B]) <= 0)) then begin
          Tmp[I] := Ids[A]; Inc(A);
        end else begin
          Tmp[I] := Ids[B]; Inc(B);
        end;
      end;
      L := R;
    end;
    Move(Tmp[0],Ids[0],Count*SizeOf(Integer));
    Width := Width*2;
  end;
end;

constructor TWebGraph.Create(ByteLimit: Integer);
begin
  inherited Create;
  FKeys := TDictionary<String,Integer>.Create;
  FInstance := InterlockedIncrement64(NextGraphInstance);
  FFence := 1;
  FMaxBytes := EnsureRange(ByteLimit,0,MaxWebBytes);
end;

destructor TWebGraph.Destroy;
begin
  FKeys.Free;
  inherited;
end;

procedure TWebGraph.Mutable;
begin
  if FFrozen or FBuilding then raise EInvalidOp.Create('Graph snapshot is read-only');
end;

procedure TWebGraph.Changed;
begin
  Inc(FVersion);
end;

function TWebGraph.Reserve(Bytes: Int64): Boolean;
begin
  Result := Bytes <= FMaxBytes-FBytes;
  if not Result then FCapped := True;
end;

function Capacity(N, Limit: Integer): Integer;
begin
  Result := Min(Limit,Max(8,N + N div 8));
end;

function TWebGraph.Intern(const N: TWebNode): Integer;
var K: String; Cost: Int64;
begin
  Mutable;
  if (N.Root='') or (N.Source='') or (N.Qualified='') or
     ((N.Provisional or (N.Kind=nkUnresolved)) and (N.Binding='')) or
     (Pos(#0,N.Root+N.Config+N.Source+N.Qualified+N.Signature+N.Linkage+N.Binding)<>0) then Exit(-1);
  K := N.Key;
  if FKeys.TryGetValue(K,Result) then Exit;
  // Charge both copies of key text, string headers, hash table, capacity
  // slack, canonical map, adjacency offsets and sort scratch up front.
  Cost := 480 + 2*Int64(Length(K));
  if (FNodeCount >= MaxWebNodes) or not Reserve(Cost) then begin
    FCapped := True; Exit(-1);
  end;
  Result := FNodeCount;
  if Result = Length(FNodes) then SetLength(FNodes,Capacity(Result+1,MaxWebNodes));
  FNodes[Result] := N;
  FKeys.Add(K,Result);
  Inc(FBytes,Cost);
  Inc(FNodeCount);
  Changed;
end;

function TWebGraph.CompareNodes(A,B: Integer): Integer;
begin
  if A=B then Exit(0);
  Result := Ordinal(FNodes[A].Root,FNodes[B].Root);
  if Result=0 then Result := Ordinal(FNodes[A].Config,FNodes[B].Config);
  if Result=0 then Result := Ordinal(FNodes[A].Source,FNodes[B].Source);
  if Result=0 then Result := Ordinal(FNodes[A].Qualified,FNodes[B].Qualified);
  if Result=0 then Result := Ord(FNodes[A].Kind)-Ord(FNodes[B].Kind);
  if Result=0 then Result := Ordinal(FNodes[A].Signature,FNodes[B].Signature);
  if Result=0 then Result := Ordinal(FNodes[A].Linkage,FNodes[B].Linkage);
  if Result=0 then Result := Ordinal(FNodes[A].Binding,FNodes[B].Binding);
  if Result=0 then Result := Ord(FNodes[A].Provisional)-Ord(FNodes[B].Provisional);
end;

function TWebGraph.ValidFact(const F: TWebFact): Boolean;
var S,D: TWebNode;
begin
  Result := False;
  if ((F.Fence<>0) and (F.Fence<>FFence)) or (F.Src<0) or (F.Src>=FNodeCount) or (F.Dst<0) or (F.Dst>=FNodeCount) or
     (F.Origin='') or (F.Site.First<0) or (F.Site.Limit<F.Site.First) then Exit;
  S := FNodes[F.Src]; D := FNodes[F.Dst];
  if F.Kind=wrContains then Exit((S.Kind<>nkUnresolved) and (D.Kind<>nkUnresolved));
  if (S.Root<>D.Root) or (S.Config='') or (S.Config<>D.Config) or
     (S.Kind in [nkGroup,nkUnresolved]) then Exit;
  if F.Kind=wrAlias then
    Exit(S.IsSymbol and S.Provisional and not D.Provisional and (S.Kind=D.Kind) and
      (S.Linkage=D.Linkage) and (S.Signature=D.Signature) and
      (S.Qualified=D.Qualified) and (F.Support=wsProof) and (F.Proof<>''));
  if (F.Site.Source='') or (F.Site.Incarnation='') or (F.Site.First=F.Site.Limit) then Exit;
  if D.Kind=nkUnresolved then Exit(True);
  case F.Kind of
    wrIncludes,wrImports: Result := S.IsFile and (D.IsFile or (D.Kind=nkExternal));
    wrReferences: Result := (S.IsFile or S.IsSymbol) and (D.IsSymbol or (D.Kind=nkExternal));
    wrCalls,wrOverrides: Result := (S.Kind=nkCallable) and (D.Kind in [nkCallable,nkExternal]);
    wrInherits,wrImplements: Result := (S.Kind=nkType) and (D.Kind in [nkType,nkExternal]);
    wrUsesType: Result := S.IsSymbol and (D.Kind in [nkType,nkExternal]);
  end;
end;

function FactCost(const F: TWebFact): Int64;
var I: Integer;
begin
  // Includes edge, sorted indexes, grade, both directions and sort scratch.
  // Reserve a string header and alignment for each populated text field
  // even if its contents currently share storage with another observation.
  Result := SizeOf(TWebFact)+160+40*(Ord(F.Origin<>'')+Ord(F.Provider<>'')+
    Ord(F.Method<>'')+Ord(F.Reason<>'')+Ord(F.Proof<>'')+Ord(F.Roles<>'')+
    Ord(F.Site.Source<>'')+Ord(F.Site.Incarnation<>'')+Ord(F.Site.Encoding<>'')+
    Ord(F.Site.OriginalRange<>''))+Length(F.Origin)+Length(F.Provider)+Length(F.Method)+
    Length(F.Reason)+Length(F.Proof)+Length(F.Roles)+Length(F.Site.Source)+
    Length(F.Site.Incarnation)+Length(F.Site.Encoding)+Length(F.Site.OriginalRange);
  for I := 0 to High(F.Inputs) do
    Inc(Result,96+Length(F.Inputs[I].Key)+Length(F.Inputs[I].Fingerprint));
end;

function TWebGraph.Add(const Fact: TWebFact; ExpectedFence: QWord): Boolean;
var Cost: Int64;
begin
  Mutable;
  if (ExpectedFence<>FFence) or not ValidFact(Fact) then Exit(False);
  Cost := FactCost(Fact);
  if (FCount>=MaxWebSites) or not Reserve(Cost) then begin FCapped:=True; Exit(False) end;
  if FCount=Length(FFacts) then SetLength(FFacts,Capacity(FCount+1,MaxWebSites));
  FFacts[FCount] := Fact;
  FFacts[FCount].Fence := FFence;
  FFacts[FCount].Inputs := Copy(Fact.Inputs);
  Inc(FCount);
  Inc(FBytes,Cost);
  Changed;
  Result := True;
end;

procedure TWebGraph.RemoveOrigin(const Origin: String);
var I,N: Integer;
begin
  Mutable;
  N := 0;
  for I := 0 to FCount-1 do
    if FFacts[I].Origin=Origin then Dec(FBytes,FactCost(FFacts[I]))
    else begin
      if N<>I then FFacts[N] := FFacts[I];
      Inc(N);
    end;
  if N=FCount then Exit;
  FCount := N;
  SetLength(FFacts,N);
  for I := 0 to FCoverCount-1 do
    if FCoverage[I].Scope=Origin then FCoverage[I].Evicted := True;
  Changed;
end;

function TWebGraph.Submit(const C: TCoverage; const Facts: array of TWebFact;
  ExpectedFence: QWord; Cancel: TWebCancel): Boolean;
var I,J: Integer; Cost,Meta: Int64; F: TWebFact;
begin
  Mutable;
  Result := False;
  if (Length(Facts)>0) and (C.Stale or C.Evicted or (C.Count=0)) then Exit;
  if ((C.Answer=anAnswered) and (C.Count=0)) or (C.Scope='') or (ExpectedFence<>FFence) or (C.Count<0) or
     ((C.Answer=anEmpty) and (C.Count<>0)) or
     ((C.Answer<>anAnswered) and (Length(Facts)>0)) then Exit;
  J := 0;
  while (J<FCoverCount) and (FCoverage[J].Scope<>C.Scope) do Inc(J);
  if J<FCoverCount then begin
    if C.Sequence<FCoverage[J].Sequence then Exit;
    if (C.Sequence=FCoverage[J].Sequence) and
       (FCoverage[J].Stale or not (FCoverage[J].Answer in [anQueued,anRunning]) or
        (C.Answer in [anUnrequested,anQueued])) then Exit;
  end;
  Meta := SizeOf(TCoverage)+96+Length(C.Scope)+Length(C.Reason);
  Cost := 0;
  for I := 0 to High(Facts) do begin
    if Assigned(Cancel) and Cancel() then Exit;
    if not ValidFact(Facts[I]) or (Facts[I].Origin<>C.Scope) then Exit;
    Inc(Cost,FactCost(Facts[I]));
  end;
  if (Length(Facts)>MaxWebSites-FCount) or not Reserve(Cost+Meta) then begin
    FCapped := True; Exit;
  end;
  if (Assigned(Cancel) and Cancel()) or (ExpectedFence<>FFence) then Exit;
  // Commit only after the whole batch passes the fence and capacity check.
  if J=FCoverCount then begin
    Inc(FCoverCount);
    SetLength(FCoverage,FCoverCount);
  end else
    Dec(FBytes,SizeOf(TCoverage)+96+Length(C.Scope)+Length(FCoverage[J].Reason));
  RemoveOrigin(C.Scope);
  FCoverage[J] := C;
  Inc(FBytes,Meta);
  for I := 0 to High(Facts) do begin
    F := Facts[I];
    F.Sequence := C.Sequence;
    Add(F,ExpectedFence);
  end;
  Changed;
  Result := True;
end;

procedure TWebGraph.Invalidate(const InputKey,Root: String);
var I,J: Integer; Hit: Boolean;
begin
  Mutable;
  Inc(FFence);
  for I := 0 to FCount-1 do with FFacts[I] do begin
    Hit := (InputKey='') or (Site.Source=InputKey) or
      (FNodes[Src].Source=InputKey) or (FNodes[Dst].Source=InputKey);
    for J := 0 to High(Inputs) do
      if Inputs[J].Key=InputKey then Hit := True;
    if Hit and ((Root='') or (Root=FNodes[Src].Root)) then InputState := wfStale;
  end;
  // Negative queries have no site dependency set. Invalidate conservatively.
  for I := 0 to FCoverCount-1 do FCoverage[I].Stale := True;
  Changed;
end;

procedure TWebGraph.CheckBuild(Index: Integer);
begin
  if ((Index and 127)=0) and Assigned(FCancel) and FCancel() then
    raise EWebCancelled.Create('Snapshot cancelled');
end;

procedure TWebGraph.ResolveAliases;
var I,S,D: Integer;
begin
  SetLength(FCanonical,FNodeCount);
  for I := 0 to FNodeCount-1 do begin CheckBuild(I); FCanonical[I] := I end;
  // Only provisional -> concrete. A second target revokes the entire join.
  // Rebuild from original endpoints every time so invalidation can split it.
  for I := 0 to FCount-1 do with FFacts[I] do begin
    CheckBuild(I);
    if (Kind=wrAlias) and (Grade=wgValidated) then begin
      S := Src; D := Dst;
      if FCanonical[S]=S then FCanonical[S] := D
      else if FCanonical[S]<>D then FCanonical[S] := -1;
    end;
  end;
  for I := 0 to FNodeCount-1 do begin
    CheckBuild(I);
    if FCanonical[I]<0 then FCanonical[I] := I;
  end;
end;

function TWebGraph.CompareSites(A,B: Integer): Integer;
var X,Y: ^TWebFact;
begin
  X := @FFacts[A]; Y := @FFacts[B];
  Result := Ordinal(FNodes[X^.Src].Root,FNodes[Y^.Src].Root);
  if Result=0 then Result := Ordinal(FNodes[X^.Src].Config,FNodes[Y^.Src].Config);
  if Result=0 then Result := Ord(X^.Kind)-Ord(Y^.Kind);
  if Result=0 then Result := Ordinal(X^.Site.Source,Y^.Site.Source);
  if Result=0 then Result := Ordinal(X^.Site.Incarnation,Y^.Site.Incarnation);
  if Result=0 then Result := X^.Site.First-Y^.Site.First;
  if Result=0 then Result := X^.Site.Limit-Y^.Site.Limit;
end;

procedure TWebGraph.ResolveSites;
var I,J,K,Target,Owner,S,D,P,Possible,Denied,ReportedOwner: Integer;
    Ambiguous,Several,OwnerConflict: Boolean;
begin
  SetLength(FOrder,FCount);
  SetLength(FGrades,FCount);
  for I := 0 to FCount-1 do begin
    CheckBuild(I);
    FOrder[I] := I;
    FGrades[I] := FFacts[I].Grade;
    with FFacts[I] do
      if (FNodes[Dst].Kind=nkUnresolved) or
         FNodes[FCanonical[Src]].Provisional or FNodes[FCanonical[Dst]].Provisional then
        FGrades[I] := wgExcluded;
  end;
  SortWebIds(FOrder,FCount,CompareSites,FCancel);
  I := 0;
  while I<FCount do begin
    CheckBuild(I);
    J := I+1;
    while (J<FCount) and (CompareSites(FOrder[I],FOrder[J])=0) do begin CheckBuild(J); Inc(J) end;
    if not (FFacts[FOrder[I]].Kind in [wrAlias,wrContains]) then begin
      Target := -1; Owner := -1; Ambiguous := False;
      Possible := -1; Denied := -1; Several := False;
      ReportedOwner := -1; OwnerConflict := False;
      for K := I to J-1 do begin
        CheckBuild(K);
        P := FOrder[K];
        with FFacts[P] do begin
          S := FCanonical[Src]; D := FCanonical[Dst];
          if (Support=wsContradiction) and (Applies=waApplicable) and
             (SiteState=wfMatched) and (InputState<>wfStale) then begin
            if (Denied>=0) and (Denied<>D) then Ambiguous := True;
            Denied := D;
          end;
          if FGrades[P]<>wgExcluded then begin
            if (Possible>=0) and (Possible<>D) then Several := True;
            Possible := D;
            if FNodes[S].IsSymbol then begin
              if (ReportedOwner>=0) and (ReportedOwner<>S) then OwnerConflict := True;
              ReportedOwner := S;
            end;
          end;
          if FGrades[P]<>wgValidated then Continue;
          if (Target>=0) and (Target<>D) then Ambiguous := True;
          Target := D;
          if FNodes[S].IsSymbol then begin
            if (Owner>=0) and (Owner<>S) then Ambiguous := True;
            Owner := S;
          end;
        end;
      end;
      for K := I to J-1 do begin
        CheckBuild(K);
        P := FOrder[K];
        with FFacts[P] do
          if Ambiguous or (FCanonical[Dst]=Denied) or (Several and (Target<0)) or
             ((Target>=0) and (FCanonical[Dst]<>Target)) or
             ((Owner<0) and OwnerConflict and FNodes[Src].IsSymbol) or
             ((Owner>=0) and (FCanonical[Src]<>Owner)) then FGrades[P] := wgExcluded;
      end;
    end;
    I := J;
  end;
end;

function TWebGraph.CompareFacts(A,B: Integer): Integer;
var X,Y: ^TWebFact;
begin
  X := @FFacts[A]; Y := @FFacts[B];
  Result := CompareNodes(FCanonical[X^.Src],FCanonical[Y^.Src]);
  if Result=0 then Result := CompareNodes(FCanonical[X^.Dst],FCanonical[Y^.Dst]);
  if Result=0 then Result := CompareSites(A,B);
  if Result=0 then Result := Ord(FGrades[A])-Ord(FGrades[B]);
  if Result=0 then Result := Ordinal(X^.Origin,Y^.Origin);
end;

procedure TWebGraph.BuildEdges;
var I,J,P,S,D,E: Integer; K: TRelation; Grade: TGrade;
  procedure Index(var Offsets,Ids: TWebIds; Reverse: Boolean);
  var N,V: Integer;
  begin
    SetLength(Offsets,FNodeCount+1);
    FillChar(Offsets[0],Length(Offsets)*SizeOf(Integer),0);
    SetLength(Ids,FEdgeCount);
    for N := 0 to FEdgeCount-1 do begin
      CheckBuild(N);
      if Reverse then V := FEdges[N].Dst else V := FEdges[N].Src;
      Inc(Offsets[V]);
    end;
    for N := 1 to FNodeCount do begin CheckBuild(N); Inc(Offsets[N],Offsets[N-1]) end;
    for N := FEdgeCount-1 downto 0 do begin
      CheckBuild(N);
      if Reverse then V := FEdges[N].Dst else V := FEdges[N].Src;
      Dec(Offsets[V]);
      Ids[Offsets[V]] := N;
    end;
  end;
begin
  SortWebIds(FOrder,FCount,CompareFacts,FCancel);
  SetLength(FEdges,Min(FCount,MaxWebEdges));
  FEdgeCount := 0; I := 0;
  while I<FCount do begin
    CheckBuild(I);
    P := FOrder[I]; K := FFacts[P].Kind;
    if K=wrAlias then begin Inc(I); Continue end;
    if FEdgeCount=MaxWebEdges then begin FCapped := True; Break end;
    S := FCanonical[FFacts[P].Src]; D := FCanonical[FFacts[P].Dst];
    E := FEdgeCount;
    FEdges[E] := Default(TWebEdge);
    with FEdges[E] do begin
      Src := S; Dst := D; Kind := K; Start := I; Best := wgExcluded; Witness := -1;
    end;
    repeat
      // Strongest grade comes first within each site. Never combine fields
      // from different proofs to make one eligible witness.
      Grade := FGrades[FOrder[I]];
      if Grade<FEdges[E].Best then begin
        FEdges[E].Best := Grade;
        FEdges[E].Witness := I-FEdges[E].Start;
      end;
      Inc(FEdges[E].Sites[Grade]);
      J := I;
      repeat
        CheckBuild(I);
        Inc(I);
        if I=FCount then Break;
        P := FOrder[I];
        if (FCanonical[FFacts[P].Src]<>S) or (FCanonical[FFacts[P].Dst]<>D) then Break;
      until CompareSites(FOrder[J],P)<>0;
    until (I=FCount) or (FCanonical[FFacts[P].Src]<>S) or
      (FCanonical[FFacts[P].Dst]<>D) or (FFacts[P].Kind<>K);
    FEdges[E].Count := I-FEdges[E].Start;
    Inc(FEdgeCount);
  end;
  Index(FFirstOut,FOut,False);
  Index(FFirstIn,FIn,True);
end;

function TWebGraph.TryFreeze(ExpectedFence: QWord; Cancel: TWebCancel): Boolean;
var I: Integer; WasCapped: Boolean;
begin
  if (ExpectedFence<>FFence) or (Assigned(Cancel) and Cancel()) then Exit(False);
  if FFrozen then Exit(True);
  Mutable;
  WasCapped := FCapped;
  FBuilding := True;
  FCancel := Cancel;
  try
    try
      ResolveAliases;
      ResolveSites;
      BuildEdges;
      FGapCount := Ord(FCapped);
      for I := 0 to FCoverCount-1 do begin
        CheckBuild(I);
        if FCoverage[I].Gap then Inc(FGapCount);
      end;
      CheckBuild(0);
      FFrozen := ExpectedFence=FFence;
    except
      on EWebCancelled do FFrozen := False;
    end;
  finally
    FBuilding := False;
    FCancel := nil;
    if not FFrozen then begin ClearView; FCapped := WasCapped end;
  end;
  Result := FFrozen;
end;

procedure TWebGraph.Freeze;
begin
  TryFreeze(FFence,nil);
end;

procedure TWebGraph.Thaw;
begin
  // Single writer. Finish all readers before discarding the frozen view.
  if not FFrozen then Exit;
  FFrozen := False;
  ClearView;
  Changed;
end;

procedure TWebGraph.ClearView;
begin
  FCanonical := nil; FOrder := nil; FGrades := nil; FEdges := nil;
  FOut := nil; FIn := nil; FFirstOut := nil; FFirstIn := nil;
  FEdgeCount := 0;
end;

function TWebGraph.GetNode(Id: Integer): TWebNode;
begin
  if (Id<0) or (Id>=FNodeCount) then raise ERangeError.Create('Unknown node');
  Result := FNodes[Id];
end;

function TWebGraph.GetEdge(Id: Integer): TWebEdge;
begin
  if (Id<0) or (Id>=FEdgeCount) then raise ERangeError.Create('Unknown edge');
  Result := FEdges[Id];
end;

function TWebGraph.Canonical(Id: Integer): Integer;
begin
  if not FFrozen or (Id<0) or (Id>=FNodeCount) then raise ERangeError.Create('Invalid snapshot node');
  Result := FCanonical[Id];
end;

function TWebGraph.Observation(Id: Integer): TWebFact;
begin
  if (Id<0) or (Id>=FCount) then raise ERangeError.Create('Unknown observation');
  Result := FFacts[Id];
  Result.Inputs := Copy(Result.Inputs);
end;

function TWebGraph.Evidence(EdgeId, Offset: Integer; out Grade: TGrade): TWebFact;
var P: Integer; E: TWebEdge;
begin
  E := GetEdge(EdgeId);
  if (Offset<0) or (Offset>=E.Count) then raise ERangeError.Create('Unknown origin');
  P := FOrder[E.Start+Offset];
  Grade := FGrades[P];
  Result := Observation(P);
end;

function TWebGraph.First(Id: Integer; Reverse: Boolean): Integer;
begin
  if Reverse then Result := FFirstIn[Id] else Result := FFirstOut[Id];
end;

function TWebGraph.AfterLast(Id: Integer; Reverse: Boolean): Integer;
begin
  if Reverse then Result := FFirstIn[Id+1] else Result := FFirstOut[Id+1];
end;

function TWebGraph.Adjacent(Index: Integer; Reverse: Boolean): Integer;
begin
  if Reverse then Result := FIn[Index] else Result := FOut[Index];
end;

function TWebGraph.GetCoverage(Id: Integer): TCoverage;
begin
  Result := FCoverage[Id];
end;

function TWebGraph.CoverageGaps: Integer;
var I: Integer;
begin
  if FFrozen then Exit(FGapCount);
  Result := Ord(FCapped);
  for I := 0 to FCoverCount-1 do if FCoverage[I].Gap then Inc(Result);
end;

end.
