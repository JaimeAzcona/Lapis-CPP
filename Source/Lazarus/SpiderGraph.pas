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
  TWebAccount = procedure(Bytes: Integer) of object;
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
    ProofFence: QWord; // captured by the independent validator, never by a query refresh
    Seed: Integer;
    Direction: TDirection;
    Inputs: TInputs;
    Support: TSupport;
    SiteState, TargetState, InputState, IndexState: TFreshness;
    Applies: TApplicability;
    function Grade: TGrade;
    function NavigationCurrent: Boolean;
    function VerifiedDenial: Boolean;
  end;
  TAdmissionLoss = (alNone, alCapacity, alInvalidBatch, alLedgerCapacity, alObsolete, alCancelled);
  TCoverage = record
    Scope, Reason: String;
    Seed: Integer;
    Kind: TRelation;
    Direction: TDirection;
    Sequence: QWord;
    Answer: TAnswer;
    Count: Integer; // raw answer size, before normalization
    MappedItems: Integer; // raw items fully represented, when MappedItemsKnown is supplied
    MappedItemsKnown: Boolean;
    NormalizedFacts: Integer; // offered fact records before merging or admission
    Inventory, Partial, Capped, SuspectedCap, Stale, Evicted: Boolean;
    AdmissionLoss: TAdmissionLoss;
    Unmaterialized, Refused: Integer; // latest attempt only
    Materialized, Eligible, ValidationLoss, EdgeOmitted: Integer; // retained observations
    Assessed: Boolean; // eligibility and edge omissions belong to a frozen view
    function Gap: Boolean;
  end;
  TWebEdge = record
    Src, Dst, Start, Count: Integer; // contiguous range in sorted origins
    Kind: TRelation;
    Best: TGrade;
    Witness: Integer; // evidence offset of a strongest site, -1 for excluded edges
    Sites: array[TGrade] of Integer; // unique sites by strongest witness
  end;

  // What a view needs of one observation. No texts, so thousands are read in a moment.
  TWebSketch = record
    Src, Dst, First, Limit: Integer;
    Kind: TRelation;
    Support: TSupport;
    SiteState, TargetState, InputState, IndexState: TFreshness;
    Applies: TApplicability;
    Proven, Outdated: Boolean; // Proven: it has a proof with its own fence
  end;

  TWebStamp = record
    Instance: Int64;
    Version, Fence: QWord;
  end;

  TWebGraph = class
  private
    FKeys, FScopes: TDictionary<String,Integer>;
    FNodes: array of TWebNode;
    FFacts: array of TWebFact;
    FCoverage: array of TCoverage;
    FAttemptFences: array of QWord;
    FScopeStats: array of record
      Eligible, ValidationLoss, EdgeOmitted: Integer;
    end;
    FEdges: array of TWebEdge;
    FCanonical, FOrder, FOut, FIn, FFirstOut, FFirstIn: TWebIds;
    FGrades: array of TGrade;
    FNodeCount, FCount, FEdgeCount, FCoverCount, FBytes, FMaxBytes: Integer;
    FFence, FVersion: QWord;
    FInstance: Int64;
    FFrozen, FCapped, FBuilding, FEdgeCapped: Boolean;
    FIndexedCount: Integer;
    FBasedOn: TWebStamp;
    FCancel: TWebCancel;
    FOnAccount: TWebAccount;
    FGapCount: Integer;
    procedure CheckBuild(Index: Integer);
    procedure ClearView;
    function GetAccountedBytes: Integer;
    function Reserve(Bytes: Int64): Boolean;
    procedure ReportAccount(Extra: Integer);
    function PlanFactCapacity(Added: Integer; ExtraBytes: Int64): Integer;
    procedure FinishCompaction(Kept: Integer);
    procedure Changed;
    procedure Mutable;
    function CompareFacts(A, B: Integer): Integer;
    function CompareSites(A, B: Integer): Integer;
    function CompareBindings(A, B: Integer): Integer;
    function CompareContent(A, B: Integer): Integer;
    procedure CoalesceView;
    procedure AssessCoverage;
    procedure StoreFact(const Fact: TWebFact; Cost: Int64);
    procedure StoreCoverage(Id: Integer; const C: TCoverage);
    procedure DropFact(Id: Integer);
    function GetCapped: Boolean;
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
    // Each scope has one latest attempt and independently retained evidence.
    // Partial answers merge. Complete answers replace only this origin.
    function Submit(const C: TCoverage; const Facts: array of TWebFact;
      ExpectedFence: QWord; Cancel: TWebCancel = nil): Boolean; overload;
    function Submit(const C: TCoverage; const Facts: array of TWebFact;
      ExpectedFence: QWord; out Outcome: TCoverage; Cancel: TWebCancel = nil): Boolean; overload;
    procedure RemoveOrigin(const Origin: String);
    procedure RemoveMembership(Src, Dst: Integer; const Origin: String);
    procedure Invalidate(const InputKey: String; const Root: String = '');
    function TryFreeze(ExpectedFence: QWord; Cancel: TWebCancel): Boolean;
    procedure Freeze;
    procedure Thaw;
    function Stamp: TWebStamp;
    function TryRebuild(const Keep: array of Boolean; const Expected: TWebStamp;
      Cancel: TWebCancel; out Replacement: TWebGraph): Boolean;
    class function TryReplace(var Active, Replacement: TWebGraph;
      out Retired: TWebGraph): Boolean; static;
    function CompareNodes(A, B: Integer): Integer;
    function Canonical(Id: Integer): Integer;
    function Observation(Id: Integer): TWebFact;
    // Without a copy, for a pass over everything. Gives the origin.
    function Glance(Id: Integer; out Kind: TRelation; out Outdated: Boolean): String;
    procedure Sketch(Id: Integer; out S: TWebSketch);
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
    property AccountedBytes: Integer read GetAccountedBytes;
    // Structural construction charges, including the fact resize overlap.
    property OnAccount: TWebAccount read FOnAccount write FOnAccount;
    property Capped: Boolean read GetCapped;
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

function IsMembership(const F: TWebFact): Boolean;
begin
  Result := (F.Kind=wrContains) and (F.Support=wsStructure);
end;

function TWebFact.NavigationCurrent: Boolean;
begin
  Result := (Site.Source<>'') and (Site.Incarnation<>'') and
    (Site.First<Site.Limit) and (SiteState=wfMatched) and
    (IsMembership(Self) or ((Applies=waApplicable) and (TargetState<>wfStale) and
    (InputState<>wfStale) and (IndexState<>wfStale)));
end;

function TWebFact.VerifiedDenial: Boolean;
var I: Integer;
begin
  Result := False;
  if (Support<>wsContradiction) or (Proof='') or (ProofFence=0) or
    (Applies<>waApplicable) or (SiteState<>wfMatched) or (TargetState<>wfMatched) or
    (InputState<>wfMatched) or (IndexState=wfStale) or (Length(Inputs)=0) then Exit;
  for I := 0 to High(Inputs) do
    if (Inputs[I].Key='') or (Inputs[I].Fingerprint='') then Exit;
  Result := True;
end;

function TWebFact.Grade: TGrade;
begin
  if IsMembership(Self) then Exit(wgValidated);
  Result := wgExcluded;
  if (Applies <> waApplicable) or (SiteState <> wfMatched) or
     (TargetState <> wfMatched) or (InputState = wfStale) or
     (IndexState = wfStale) or (Support in [wsUnresolved,wsContradiction]) then Exit;
  if ((Support=wsProof) and ((Proof='') or (ProofFence=0))) or
    (Support=wsStructure) then Exit;
  if InputState=wfUnknown then Exit(wgUncertain);
  if Support in [wsReport,wsInference] then Exit(wgCandidate);
  if Support=wsProof then Result := wgValidated;
end;

function TCoverage.Gap: Boolean;
begin
  Result := not (Answer in [anAnswered,anEmpty]) or Partial or Capped or
    SuspectedCap or Stale or Evicted or (AdmissionLoss<>alNone) or
    (Unmaterialized>0) or (Assessed and ((ValidationLoss>0) or (EdgeOmitted>0)));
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
  FScopes := TDictionary<String,Integer>.Create;
  FInstance := InterlockedIncrement64(NextGraphInstance);
  FFence := 1;
  FMaxBytes := EnsureRange(ByteLimit,0,MaxWebBytes);
end;

destructor TWebGraph.Destroy;
begin
  FScopes.Free;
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

const FactArrayOverhead = 32;

function FactArrayCost(Slots: Integer): Int64;
begin
  if Slots=0 then Exit(0);
  Result := FactArrayOverhead+Int64(Slots)*SizeOf(TWebFact);
end;

function TWebGraph.GetAccountedBytes: Integer;
begin
  Result := FBytes+FactArrayCost(Length(FFacts));
end;

function TWebGraph.Reserve(Bytes: Int64): Boolean;
begin
  Result := Bytes <= FMaxBytes-GetAccountedBytes;
end;

procedure TWebGraph.ReportAccount(Extra: Integer);
begin
  if Assigned(FOnAccount) then FOnAccount(GetAccountedBytes + Extra);
end;

function Capacity(N, Limit: Integer): Integer;
begin
  Result := Min(Limit,Max(8,N + N div 8));
end;

function TWebGraph.PlanFactCapacity(Added: Integer; ExtraBytes: Int64): Integer;
var Needed, Current: Integer; Available, BackingLimit: Int64;
begin
  Current := Length(FFacts);
  Needed := FCount+Added;
  Available := FMaxBytes-GetAccountedBytes;
  if Needed<=Current then begin
    if ExtraBytes>Available then Exit(-1);
    Exit(Current);
  end;
  // Growth can briefly hold both allocations. Allocate before staging payload
  // and bound both that resize and the final staged footprint.
  BackingLimit := Min(Available,Available+FactArrayCost(Current)-ExtraBytes);
  if FactArrayCost(Needed)>BackingLimit then Exit(-1);
  Result := Min(Capacity(Needed,MaxWebSites),(BackingLimit-FactArrayOverhead) div SizeOf(TWebFact));
end;

procedure TWebGraph.FinishCompaction(Kept: Integer);
var I, Slots: Integer;
begin
  for I := Kept to FCount-1 do FFacts[I] := Default(TWebFact);
  FCount := Kept;
  if Kept=0 then FFacts := nil
  else if (Length(FFacts)>2*Kept) and (Length(FFacts)-Kept>=64) then begin
    Slots := Capacity(Kept,MaxWebSites);
    if Reserve(FactArrayCost(Slots)) then SetLength(FFacts,Slots);
  end;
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
  ReportAccount(Cost);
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
  if F.Support=wsStructure then
    Exit(IsMembership(F) and (S.Kind=nkGroup) and ((D.Kind=nkGroup) or D.IsFile));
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
  // Fact slots are accounted from backing capacity. The per-fact allowance
  // covers edges, indexes and transient scratch for submission or freezing.
  // Reserve a string header and alignment for each populated text field
  // even if its contents currently share storage with another observation.
  Result := 160+40*(Ord(F.Origin<>'')+Ord(F.Provider<>'')+
    Ord(F.Method<>'')+Ord(F.Reason<>'')+Ord(F.Proof<>'')+Ord(F.Roles<>'')+
    Ord(F.Site.Source<>'')+Ord(F.Site.Incarnation<>'')+Ord(F.Site.Encoding<>'')+
    Ord(F.Site.OriginalRange<>''))+Length(F.Origin)+Length(F.Provider)+Length(F.Method)+
    Length(F.Reason)+Length(F.Proof)+Length(F.Roles)+Length(F.Site.Source)+
    Length(F.Site.Incarnation)+Length(F.Site.Encoding)+Length(F.Site.OriginalRange);
  for I := 0 to High(F.Inputs) do
    Inc(Result,96+Length(F.Inputs[I].Key)+Length(F.Inputs[I].Fingerprint));
end;

function CoverageCost(const C: TCoverage): Int64;
begin
  // Ledger record, lookup entry, string headers and array slack.
  Result := SizeOf(TCoverage)+176+Length(C.Scope)+Length(C.Reason);
end;

procedure TWebGraph.StoreFact(const Fact: TWebFact; Cost: Int64);
var Inputs: TInputs;
begin
  Inputs := Copy(Fact.Inputs);
  FFacts[FCount] := Fact;
  FFacts[FCount].Inputs := Inputs;
  Inc(FCount);
  Inc(FBytes,Cost);
end;

function AdmittedFact(const Fact: TWebFact; Fence: QWord): TWebFact;
begin
  Result := Fact;
  Result.Fence := Fence;
  // A query fence authenticates delivery only. An independent proof must
  // have been captured against the current inputs, even on a new request.
  if (Result.Support in [wsProof,wsContradiction]) and (Result.ProofFence<>0) and
    (Result.ProofFence<>Fence) then Result.InputState := wfStale;
end;

function TWebGraph.Add(const Fact: TWebFact; ExpectedFence: QWord): Boolean;
var Cost: Int64; Id, Slots: Integer;
begin
  Mutable;
  if (ExpectedFence<>FFence) or not ValidFact(Fact) then Exit(False);
  Cost := FactCost(Fact);
  Slots := PlanFactCapacity(1,Cost);
  if (FCount>=MaxWebSites) or (Slots<0) then begin
    FCapped := True;
    Changed;
    Exit(False);
  end;
  if Slots<>Length(FFacts) then begin
    ReportAccount(FactArrayCost(Slots));
    SetLength(FFacts,Slots);
  end;
  ReportAccount(Cost);
  StoreFact(AdmittedFact(Fact,FFence),Cost);
  if FScopes.TryGetValue(Fact.Origin,Id) then Inc(FCoverage[Id].Materialized);
  Changed;
  Result := True;
end;

procedure TWebGraph.DropFact(Id: Integer);
begin
  Dec(FBytes,FactCost(FFacts[Id]));
end;

procedure TWebGraph.RemoveOrigin(const Origin: String);
var I,N,Id: Integer;
begin
  Mutable;
  N := 0;
  for I := 0 to FCount-1 do
    if FFacts[I].Origin=Origin then DropFact(I)
    else begin
      if N<>I then FFacts[N] := FFacts[I];
      Inc(N);
    end;
  if N<>FCount then begin
    FinishCompaction(N);
    Changed;
  end;
  if FScopes.TryGetValue(Origin,Id) then begin
    FCoverage[Id].Materialized := 0;
    FCoverage[Id].Stale := False; // nothing outdated is left
    FCoverage[Id].Evicted := True;
    Changed;
  end;
end;

procedure TWebGraph.RemoveMembership(Src, Dst: Integer; const Origin: String);
var I,N,Id: Integer; Removed: Boolean;
begin
  Mutable;
  Removed := False;
  N := 0;
  for I := 0 to FCount-1 do
    if IsMembership(FFacts[I]) and (FFacts[I].Src=Src) and
      (FFacts[I].Dst=Dst) and (FFacts[I].Origin=Origin) then begin
      DropFact(I);
      Removed := True;
      if FScopes.TryGetValue(Origin,Id) then begin
        Dec(FCoverage[Id].Materialized);
        FCoverage[Id].Evicted := True;
      end;
    end else begin
      if N<>I then FFacts[N] := FFacts[I];
      Inc(N);
    end;
  if not Removed then Exit;
  FinishCompaction(N);
  Invalidate(FNodes[Dst].Source,FNodes[Dst].Root);
end;

procedure TWebGraph.StoreCoverage(Id: Integer; const C: TCoverage);
begin
  ReportAccount(CoverageCost(C));
  if Id=FCoverCount then begin
    if Length(FCoverage)=Id then begin
      SetLength(FCoverage,Capacity(Id+1,MaxWebSites));
      SetLength(FAttemptFences,Length(FCoverage));
    end;
    FScopes.Add(C.Scope,Id);
    Inc(FCoverCount);
  end else
    Dec(FBytes,CoverageCost(FCoverage[Id]));
  FCoverage[Id] := C;
  FAttemptFences[Id] := FFence;
  Inc(FBytes,CoverageCost(C));
end;

function TWebGraph.Submit(const C: TCoverage; const Facts: array of TWebFact;
  ExpectedFence: QWord; Cancel: TWebCancel): Boolean;
var Outcome: TCoverage;
begin
  Result := Submit(C,Facts,ExpectedFence,Outcome,Cancel);
end;

function TWebGraph.Submit(const C: TCoverage; const Facts: array of TWebFact;
  ExpectedFence: QWord; out Outcome: TCoverage; Cancel: TWebCancel): Boolean;
var I,J,N,PriorCount,PriorCapacity,Slots,Drop,Unique: Integer;
    Cost,Meta,PreviousMeta: Int64;
    F: TWebFact; Order: TWebIds; Remove: array of Boolean;
    Complete, Merge, Existing, Staged: Boolean;

  function Abandoned(Loss: TAdmissionLoss): Boolean;
  begin
    Outcome.AdmissionLoss := Loss;
    Outcome.Refused := Length(Facts);
    Result := False;
  end;

  procedure Refuse(Loss: TAdmissionLoss);
  begin
    Outcome.AdmissionLoss := Loss;
    Outcome.Refused := Length(Facts);
    // A refusal needs only a bounded reason code. Existing scopes can
    // always record it. A full ledger still returns the complete scope
    // and reason to the caller through Outcome.
    Outcome.Reason := '';
    if (J>=MaxWebSites) or not Reserve(CoverageCost(Outcome)-PreviousMeta) then begin
      Outcome.AdmissionLoss := alLedgerCapacity;
      FCapped := True;
    end else
      StoreCoverage(J,Outcome);
    Changed;
  end;

begin
  Mutable;
  Result := False;
  Outcome := C;
  Outcome.AdmissionLoss := alNone;
  Outcome.Materialized := 0;
  Outcome.Eligible := 0;
  Outcome.ValidationLoss := 0;
  Outcome.EdgeOmitted := 0;
  Outcome.Assessed := False;
  Outcome.Refused := 0;
  Outcome.NormalizedFacts := Length(Facts);
  if C.MappedItemsKnown then
    Outcome.MappedItems := EnsureRange(C.MappedItems,0,Max(0,C.Count))
  else begin
    Outcome.MappedItems := Min(Max(0,C.Count),Length(Facts));
    // Without a mapping, extra facts cannot establish coverage of every raw item.
    if Length(Facts)>C.Count then Outcome.Partial := True;
  end;
  Outcome.Unmaterialized := Max(0,C.Count)-Outcome.MappedItems;
  if ExpectedFence<>FFence then Exit(Abandoned(alObsolete));
  if (C.Scope='') or (C.Count<0) or (C.Seed<-1) or (C.Seed>=FNodeCount) or
     (C.Inventory and (C.Kind<>wrContains)) or
     (C.MappedItemsKnown and ((C.MappedItems<0) or (C.MappedItems>C.Count) or
      ((Length(Facts)=0) and (C.MappedItems<>0)))) or
     ((C.Answer=anAnswered) and (C.Count=0)) or
     ((C.Answer<>anAnswered) and (C.Count<>0)) or
     ((Length(Facts)>0) and ((C.Answer<>anAnswered) or C.Stale or C.Evicted)) then
    Exit(Abandoned(alInvalidBatch));
  Existing := FScopes.TryGetValue(C.Scope,J);
  PreviousMeta := 0;
  if Existing then begin
    if (C.Seed<>FCoverage[J].Seed) or (C.Kind<>FCoverage[J].Kind) or
       (C.Inventory<>FCoverage[J].Inventory) or (C.Direction<>FCoverage[J].Direction) then
      Exit(Abandoned(alInvalidBatch));
    if C.Sequence<FCoverage[J].Sequence then Exit(Abandoned(alObsolete));
    if (C.Sequence=FCoverage[J].Sequence) and
       ((FAttemptFences[J]<>FFence) or (FCoverage[J].AdmissionLoss<>alNone) or
        not (FCoverage[J].Answer in [anQueued,anRunning]) or
        (C.Answer in [anUnrequested,anQueued]) or
        ((C.Answer=anRunning) and (FCoverage[J].Answer=anRunning))) then
      Exit(Abandoned(alObsolete));
    PreviousMeta := CoverageCost(FCoverage[J]);
    Outcome.Materialized := FCoverage[J].Materialized;
    Outcome.Stale := Outcome.Stale or FCoverage[J].Stale;
    Outcome.Evicted := Outcome.Evicted or FCoverage[J].Evicted;
  end else begin
    J := FCoverCount;
    // A legacy individual observation can precede its first scope record.
    for I := 0 to FCount-1 do begin
      if ((I and 127)=0) and Assigned(Cancel) and Cancel() then Exit(Abandoned(alCancelled));
      if FFacts[I].Origin=C.Scope then Inc(Outcome.Materialized);
    end;
  end;

  Complete := (C.Answer in [anEmpty,anAnswered]) and (Outcome.Unmaterialized=0) and
    not (Outcome.Partial or C.Capped or C.SuspectedCap or C.Stale);
  Merge := (C.Answer=anAnswered) and not Complete and not C.Evicted;
  if (Length(Facts)>MaxWebSites-FCount) or (J>=MaxWebSites) then begin
    Refuse(alCapacity);
    Exit;
  end;
  Cost := 0;
  for I := 0 to High(Facts) do begin
    if Assigned(Cancel) and Cancel() then Exit(Abandoned(alCancelled));
    if not ValidFact(Facts[I]) or (Facts[I].Origin<>C.Scope) or (Facts[I].Kind<>C.Kind) or
       (C.Inventory and not IsMembership(Facts[I])) then begin
      Refuse(alInvalidBatch);
      Exit;
    end;
    Inc(Cost,FactCost(Facts[I]));
  end;
  Meta := CoverageCost(Outcome)-PreviousMeta;
  Slots := PlanFactCapacity(Length(Facts),Cost+Max(Int64(0),Meta));
  if Slots<0 then begin
    Refuse(alCapacity);
    Exit;
  end;
  if Assigned(Cancel) and Cancel() then Exit(Abandoned(alCancelled));
  if ExpectedFence<>FFence then Exit(Abandoned(alObsolete));

  // Stage the entire batch while charging the old data. Compaction starts
  // only after the cancellable sort has completed.
  PriorCount := FCount;
  PriorCapacity := Length(FFacts);
  Staged := False;
  FBuilding := True;
  try
    try
      if Slots<>PriorCapacity then SetLength(FFacts,Slots);
      for I := 0 to High(Facts) do begin
        if Assigned(Cancel) and Cancel() then raise EWebCancelled.Create('Batch cancelled');
        F := AdmittedFact(Facts[I],FFence);
        F.Sequence := C.Sequence;
        F.Seed := C.Seed;
        F.Direction := C.Direction;
        StoreFact(F,FactCost(F));
      end;
      if Complete or Merge or C.Evicted then begin
        SetLength(Remove,FCount);
        SetLength(Order,FCount-PriorCount+Ord(Merge)*Outcome.Materialized);
        Unique := 0;
        for I := 0 to FCount-1 do begin
          if ((I and 127)=0) and Assigned(Cancel) and Cancel() then
            raise EWebCancelled.Create('Batch cancelled');
          if FFacts[I].Origin<>C.Scope then Continue;
          if (I<PriorCount) and not Merge then Remove[I] := True
          else begin
            Order[Unique] := I;
            Inc(Unique);
          end;
        end;
        SortWebIds(Order,Unique,CompareContent,Cancel);
        Drop := 0;
        for I := 1 to Unique-1 do begin
          if ((I and 127)=0) and Assigned(Cancel) and Cancel() then
            raise EWebCancelled.Create('Batch cancelled');
          if CompareContent(Order[I-1],Order[I])<>0 then Continue;
          Remove[Order[I]] := True;
          Inc(Drop);
        end;
        Outcome.Materialized := Unique-Drop;
        if Complete then begin
          Outcome.Stale := False;
          Outcome.Evicted := C.Evicted;
        end;
      end;
      StoreCoverage(J,Outcome);
      Staged := True;
    except
      on EWebCancelled do Exit(Abandoned(alCancelled));
    end;
  finally
    if not Staged then begin
      Order := nil;
      Remove := nil;
      for I := PriorCount to FCount-1 do begin
        DropFact(I);
        FFacts[I] := Default(TWebFact);
      end;
      FCount := PriorCount;
      // The growth preflight reserved both arrays. Once staged data and
      // scratch are released the reverse resize fits the same reservation.
      if Length(FFacts)<>PriorCapacity then SetLength(FFacts,PriorCapacity);
    end;
    FBuilding := False;
  end;
  if Length(Remove)>0 then begin
    N := 0;
    for I := 0 to FCount-1 do
      if Remove[I] then DropFact(I)
      else begin
        if N<>I then FFacts[N] := FFacts[I];
        Inc(N);
      end;
    Order := nil;
    Remove := nil;
    FinishCompaction(N);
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

    if Hit and ((Root='') or (Root=FNodes[Src].Root)) then begin
      if (InputKey='') or (Site.Source=InputKey) then SiteState := wfStale;
      if not IsMembership(FFacts[I]) then begin
        InputState := wfStale;
        if (InputKey='') or (FNodes[Dst].Source=InputKey) then TargetState := wfStale;
      end;
    end;
  end;
  // Negative semantic queries have no site dependency set. Inventory
  // coverage changes with membership or its own scan, not semantic inputs.
  for I := 0 to FCoverCount-1 do
    if not FCoverage[I].Inventory then FCoverage[I].Stale := True;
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

function TWebGraph.CompareBindings(A,B: Integer): Integer;
begin
  Result := CompareSites(A,B);
  if Result=0 then Result := CompareNodes(FCanonical[FFacts[A].Src],FCanonical[FFacts[B].Src]);
  if Result=0 then Result := CompareNodes(FCanonical[FFacts[A].Dst],FCanonical[FFacts[B].Dst]);
end;

procedure TWebGraph.ResolveSites;
var I,J,K,L,Target,Owner,S,D,P,Possible,ReportedOwner: Integer;
    Ambiguous,Several,OwnerConflict,Denied: Boolean;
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
  SortWebIds(FOrder,FCount,CompareBindings,FCancel);
  I := 0;
  while I<FCount do begin
    CheckBuild(I);
    J := I+1;
    while (J<FCount) and (CompareSites(FOrder[I],FOrder[J])=0) do begin CheckBuild(J); Inc(J) end;
    if not (FFacts[FOrder[I]].Kind in [wrAlias,wrContains]) then begin
      // Quarantine exact canonical pairs before choosing a target or owner.
      // A denied proof must not suppress a different binding or file fallback.
      K := I;
      while K<J do begin
        L := K;
        Denied := False;
        repeat
          CheckBuild(L);
          P := FOrder[L];
          if FFacts[P].VerifiedDenial then Denied := True;
          Inc(L);
        until (L=J) or (CompareBindings(FOrder[K],FOrder[L])<>0);
        if Denied then
          while K<L do begin
            CheckBuild(K);
            FGrades[FOrder[K]] := wgExcluded;
            Inc(K);
          end
        else K := L;
      end;

      Target := -1; Owner := -1; Ambiguous := False;
      Possible := -1; Several := False;
      ReportedOwner := -1; OwnerConflict := False;
      for K := I to J-1 do begin
        CheckBuild(K);
        P := FOrder[K];
        with FFacts[P] do begin
          S := FCanonical[Src]; D := FCanonical[Dst];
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
          if Ambiguous or (Several and (Target<0)) or
             ((Target>=0) and (FCanonical[Dst]<>Target)) or
             ((Owner<0) and OwnerConflict and FNodes[Src].IsSymbol) or
             ((Owner>=0) and (FCanonical[Src]<>Owner)) then FGrades[P] := wgExcluded;
      end;
    end;
    I := J;
  end;
end;

function CompareNumber(A,B: QWord): Integer;
begin
  if A<B then Exit(-1);
  Result := Ord(A>B);
end;

function TWebGraph.CompareContent(A,B: Integer): Integer;
var X,Y: ^TWebFact; I: Integer;
begin
  X := @FFacts[A]; Y := @FFacts[B];
  Result := CompareNodes(X^.Src,Y^.Src);
  if Result=0 then Result := CompareNodes(X^.Dst,Y^.Dst);
  if Result=0 then Result := CompareSites(A,B);
  if Result=0 then Result := Ordinal(X^.Origin,Y^.Origin);
  if Result=0 then Result := Ordinal(X^.Provider,Y^.Provider);
  if Result=0 then Result := Ordinal(X^.Method,Y^.Method);
  if Result=0 then Result := Ordinal(X^.Roles,Y^.Roles);
  if Result=0 then Result := Ordinal(X^.Proof,Y^.Proof);
  if Result=0 then Result := Ordinal(X^.Reason,Y^.Reason);
  if Result=0 then Result := Ordinal(X^.Site.Encoding,Y^.Site.Encoding);
  if Result=0 then Result := Ordinal(X^.Site.OriginalRange,Y^.Site.OriginalRange);
  if Result=0 then Result := Ord(X^.Support)-Ord(Y^.Support);
  if Result=0 then Result := Ord(X^.Applies)-Ord(Y^.Applies);
  if Result=0 then Result := Ord(X^.SiteState)-Ord(Y^.SiteState);
  if Result=0 then Result := Ord(X^.TargetState)-Ord(Y^.TargetState);
  if Result=0 then Result := Ord(X^.InputState)-Ord(Y^.InputState);
  if Result=0 then Result := Ord(X^.IndexState)-Ord(Y^.IndexState);
  if Result=0 then Result := CompareNumber(X^.ProofFence,Y^.ProofFence);
  if Result=0 then Result := Length(X^.Inputs)-Length(Y^.Inputs);
  if Result=0 then
    for I := 0 to High(X^.Inputs) do begin
      Result := Ordinal(X^.Inputs[I].Key,Y^.Inputs[I].Key);
      if Result=0 then Result := Ordinal(X^.Inputs[I].Fingerprint,Y^.Inputs[I].Fingerprint);
      if Result<>0 then Break;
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
  if Result=0 then Result := CompareContent(A,B);
  if Result=0 then Result := CompareNumber(X^.Sequence,Y^.Sequence);
end;

procedure TWebGraph.CoalesceView;
var I,N,A,B: Integer;
begin
  N := 0;
  for I := 0 to FCount-1 do begin
    CheckBuild(I);
    B := FOrder[I];
    if N>0 then begin
      A := FOrder[N-1];
      if (FFacts[A].Src=FFacts[B].Src) and (FFacts[A].Dst=FFacts[B].Dst) and
        (FFacts[A].Site.First=FFacts[B].Site.First) and
        (FFacts[A].Site.Limit=FFacts[B].Site.Limit) and
        (FFacts[A].Session=FFacts[B].Session) and (FFacts[A].Fence=FFacts[B].Fence) and
        (FFacts[A].Seed=FFacts[B].Seed) and (FFacts[A].Direction=FFacts[B].Direction) and
        (CompareFacts(A,B)=0) then Continue;
    end;
    FOrder[N] := B;
    Inc(N);
  end;
  SetLength(FOrder,N);
end;

procedure TWebGraph.BuildEdges;
var I,J,P,S,D,E,ViewCount: Integer; K: TRelation; Grade: TGrade;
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
  CoalesceView;
  ViewCount := Length(FOrder);
  SetLength(FEdges,Min(ViewCount,MaxWebEdges));
  FEdgeCount := 0; I := 0;
  while I<ViewCount do begin
    CheckBuild(I);
    P := FOrder[I]; K := FFacts[P].Kind;
    if K=wrAlias then begin Inc(I); Continue end;
    if FEdgeCount=MaxWebEdges then begin FEdgeCapped := True; Break end;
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
        if I=ViewCount then Break;
        P := FOrder[I];
        if (FCanonical[FFacts[P].Src]<>S) or (FCanonical[FFacts[P].Dst]<>D) then Break;
      until CompareSites(FOrder[J],P)<>0;
    until (I=ViewCount) or (FCanonical[FFacts[P].Src]<>S) or
      (FCanonical[FFacts[P].Dst]<>D) or (FFacts[P].Kind<>K);
    FEdges[E].Count := I-FEdges[E].Start;
    Inc(FEdgeCount);
  end;
  FIndexedCount := I;
  Index(FFirstOut,FOut,False);
  Index(FFirstIn,FIn,True);
end;

procedure TWebGraph.AssessCoverage;
var I,J,P: Integer;
begin
  SetLength(FScopeStats,FCoverCount);
  if FCoverCount>0 then
    for I := 0 to High(FOrder) do begin
      CheckBuild(I);
      P := FOrder[I];
      if not FScopes.TryGetValue(FFacts[P].Origin,J) then Continue;
      with FScopeStats[J] do begin
        if FGrades[P]<>wgValidated then Inc(ValidationLoss);
        if (I>=FIndexedCount) and (FFacts[P].Kind<>wrAlias) then Inc(EdgeOmitted)
        else if FGrades[P]=wgValidated then Inc(Eligible);
      end;
    end;
  FGapCount := Ord(FCapped or FEdgeCapped);
  for I := 0 to FCoverCount-1 do begin
    CheckBuild(I);
    if FCoverage[I].Gap or (FScopeStats[I].ValidationLoss>0) or
      (FScopeStats[I].EdgeOmitted>0) then Inc(FGapCount);
  end;
end;

function TWebGraph.TryFreeze(ExpectedFence: QWord; Cancel: TWebCancel): Boolean;
begin
  if (ExpectedFence<>FFence) or (Assigned(Cancel) and Cancel()) then Exit(False);
  if FFrozen then Exit(True);
  Mutable;
  FBuilding := True;
  FCancel := Cancel;
  try
    try
      ResolveAliases;
      ResolveSites;
      BuildEdges;
      AssessCoverage;
      CheckBuild(0);
      FFrozen := ExpectedFence=FFence;
    except
      on EWebCancelled do FFrozen := False;
    end;
  finally
    FBuilding := False;
    FCancel := nil;
    if not FFrozen then ClearView;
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
  FEdgeCapped := False;
  FScopeStats := nil;
end;

function TWebGraph.Stamp: TWebStamp;
begin
  Result.Instance := FInstance;
  Result.Version := FVersion;
  Result.Fence := FFence;
end;

function SameStamp(const A,B: TWebStamp): Boolean;
begin
  Result := (A.Instance=B.Instance) and (A.Version=B.Version) and (A.Fence=B.Fence);
end;

function TWebGraph.TryRebuild(const Keep: array of Boolean; const Expected: TWebStamp;
  Cancel: TWebCancel; out Replacement: TWebGraph): Boolean;
var NewGraph: TWebGraph; Map: TWebIds; I,J,Kept: Integer; F: TWebFact; C: TCoverage;
    Cost: Int64;

  procedure CheckCancel(Index: Integer);
  begin
    if ((Index and 127)=0) and Assigned(Cancel) and Cancel() then
      raise EWebCancelled.Create('Rebuild cancelled');
  end;

begin
  Replacement := nil;
  Result := False;
  // A pinned, immutable source can be read by a worker. Keep is a liveness
  // mask from the owner (includes isolated live inventory and scope seeds).
  if not FFrozen or not SameStamp(Stamp,Expected) or (Length(Keep)<>FNodeCount) then Exit;
  NewGraph := TWebGraph.Create(FMaxBytes);
  try
    try
      NewGraph.FFence := FFence;
      NewGraph.FBasedOn := Expected;
      NewGraph.FCapped := FCapped;
      SetLength(Map,FNodeCount);
      for I := 0 to FNodeCount-1 do begin
        CheckCancel(I);
        if Keep[I] then begin
          Map[I] := NewGraph.Intern(FNodes[I]);
          if Map[I]<0 then Exit;
        end else
          Map[I] := -1;
      end;
      for I := 0 to FCoverCount-1 do begin
        CheckCancel(I);
        C := FCoverage[I];
        if C.Seed>=0 then begin
          C.Seed := Map[C.Seed];
          if C.Seed<0 then Continue;
        end;
        C.Materialized := 0;
        C.Assessed := False;
        if C.Answer in [anQueued,anRunning] then begin
          C.Answer := anCancelled;
          C.Reason := '';
        end;
        NewGraph.StoreCoverage(NewGraph.FCoverCount,C);
      end;
      // The compact copy has a known size. Allocate the backing array once.
      Kept := 0;
      for I := 0 to FCount-1 do begin
        CheckCancel(I);
        if Keep[FFacts[I].Src] and Keep[FFacts[I].Dst] then Inc(Kept);
      end;
      if not NewGraph.Reserve(FactArrayCost(Kept)) then Exit;
      SetLength(NewGraph.FFacts,Kept);
      for I := 0 to FCount-1 do begin
        CheckCancel(I);
        F := FFacts[I];
        if not NewGraph.FScopes.TryGetValue(F.Origin,J) then J := -1;
        F.Src := Map[F.Src];
        F.Dst := Map[F.Dst];
        if (F.Src<0) or (F.Dst<0) then begin
          if J>=0 then NewGraph.FCoverage[J].Evicted := True;
          Continue;
        end;
        if (F.Seed>=0) and (F.Seed<FNodeCount) then F.Seed := Map[F.Seed];
        // Copy provenance and stale states verbatim, without re-admission.
        Cost := FactCost(F);
        if not NewGraph.Reserve(Cost) then Exit;
        NewGraph.StoreFact(F,Cost);
        if J>=0 then Inc(NewGraph.FCoverage[J].Materialized);
      end;
      if not NewGraph.TryFreeze(NewGraph.Fence,Cancel) then Exit;
      Replacement := NewGraph;
      NewGraph := nil;
      Result := True;
    except
      on EWebCancelled do Exit;
    end;
  finally NewGraph.Free end;
end;

class function TWebGraph.TryReplace(var Active, Replacement: TWebGraph;
  out Retired: TWebGraph): Boolean;
begin
  // Serialize publication on the owner. Retired can be reaped off-thread
  // when its last reader is done. A rejection leaves both inputs owned.
  Retired := nil;
  Result := (Active<>nil) and (Replacement<>nil) and Active.Frozen and
    Replacement.Frozen and SameStamp(Active.Stamp,Replacement.FBasedOn);
  if not Result then Exit;
  Retired := Active;
  Active := Replacement;
  Replacement := nil;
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

function TWebGraph.Glance(Id: Integer; out Kind: TRelation; out Outdated: Boolean): String;
begin
  if (Id<0) or (Id>=FCount) then raise ERangeError.Create('Unknown observation');
  Kind := FFacts[Id].Kind;
  Outdated := (FFacts[Id].Fence<FFence) or (FFacts[Id].SiteState=wfStale);
  Result := FFacts[Id].Origin;
end;

procedure TWebGraph.Sketch(Id: Integer; out S: TWebSketch);
var F: ^TWebFact;
begin
  if (Id<0) or (Id>=FCount) then raise ERangeError.Create('Unknown observation');
  F := @FFacts[Id];
  S.Src := F^.Src; S.Dst := F^.Dst;
  S.First := F^.Site.First; S.Limit := F^.Site.Limit;
  S.Kind := F^.Kind; S.Support := F^.Support;
  S.SiteState := F^.SiteState; S.TargetState := F^.TargetState;
  S.InputState := F^.InputState; S.IndexState := F^.IndexState;
  S.Applies := F^.Applies;
  S.Proven := (F^.Proof<>'') and (F^.ProofFence<>0);
  S.Outdated := (F^.Fence<FFence) or (F^.SiteState=wfStale);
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
  if (Id<0) or (Id>=FCoverCount) then raise ERangeError.Create('Unknown scope');
  Result := FCoverage[Id];
  Result.Assessed := FFrozen;
  if FFrozen then begin
    Result.Eligible := FScopeStats[Id].Eligible;
    Result.ValidationLoss := FScopeStats[Id].ValidationLoss;
    Result.EdgeOmitted := FScopeStats[Id].EdgeOmitted;
  end;
end;

function TWebGraph.GetCapped: Boolean;
var I: Integer;
begin
  if FCapped or FEdgeCapped then Exit(True);
  for I := 0 to FCoverCount-1 do
    if FCoverage[I].AdmissionLoss in [alCapacity,alLedgerCapacity] then Exit(True);
  Result := False;
end;

function TWebGraph.CoverageGaps: Integer;
var I: Integer;
begin
  if FFrozen then Exit(FGapCount);
  Result := Ord(FCapped);
  for I := 0 to FCoverCount-1 do if Coverage[I].Gap then Inc(Result);
end;

end.
