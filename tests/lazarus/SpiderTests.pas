// SPDX-License-Identifier: GPL-2.0-or-later
unit SpiderTests;
{$mode delphi}{$H+}

interface

type
  TSpiderCheck = procedure(Ok: Boolean; const Msg: String);

procedure RunSpiderTests(Check: TSpiderCheck);

implementation

uses SysUtils, SpiderGraph, SpiderWalk;

type
  TFixture = class
    G: TWebGraph;
    Check: TSpiderCheck;
    A,B,C,D,F,H,S,T,U,X,Y: Integer;
    CancelAfter, CancelAtCount, StageChargePeak: Integer;
    StageHeapPeak: PtrUInt;
    procedure Reset;
    function Node(const Name: String; Kind: TNodeKind = nkCallable): Integer;
    function Fact(Src,Dst: Integer; K: TRelation; Pos: Integer): TWebFact;
    procedure Link(Src,Dst: Integer; K: TRelation; Pos: Integer);
    function Cancel: Boolean;
    function CancelStaged: Boolean;
    procedure Expect(const Pass: TWebPass; const Expected: String);
    function Routes(const Pass: TWebPass; Dest: Integer): String;
    function Search(Mode: TWebMode; Src,Dst: Integer; Dir: TDirection = wdForward): TWebResult;
    procedure Identity;
    procedure Evidence;
    procedure Refresh;
    procedure Contradictions;
    procedure Inventory;
    procedure CoverageLoss;
    procedure NormalizationRefresh;
    procedure FactStorage;
    procedure OrderedResults;
    procedure Recovery;
    procedure Binding;
    procedure BindingCompetition;
    procedure Boundaries;
    procedure Mixed;
    procedure Diamond(Shuffle: Integer);
    procedure Limits;
    procedure Layers;
    procedure Witnesses;
  end;

procedure TFixture.Reset;
begin
  FreeAndNil(G);
  G := TWebGraph.Create;
end;

function TFixture.Node(const Name: String; Kind: TNodeKind): Integer;
var N: TWebNode;
begin
  N := Default(TWebNode);
  N.Root := 'root'; N.Config := 'profile';
  N.Source := 'fixture'; N.Qualified := Name; N.Kind := Kind;
  if Kind=nkUnresolved then N.Binding := 'site-of-'+Name;
  Result := G.Intern(N);
end;

function TFixture.Fact(Src,Dst: Integer; K: TRelation; Pos: Integer): TWebFact;
begin
  Result := Default(TWebFact);
  Result.Src := Src; Result.Dst := Dst; Result.Kind := K;
  Result.Origin := 'query'+IntToStr(Pos);
  Result.Provider := 'fixture'; Result.Method := 'direct';
  Result.Site.Source := G.Nodes[Src].Source;
  Result.Site.Incarnation := 'v1';
  Result.Site.First := Pos; Result.Site.Limit := Pos+1;
  Result.Site.Encoding := 'utf-16';
  Result.Applies := waApplicable; Result.SiteState := wfMatched;
  Result.TargetState := wfMatched; Result.InputState := wfMatched;
  Result.Support := wsProof; Result.Proof := 'supplied';
  Result.ProofFence := G.Fence;
end;

procedure TFixture.Link(Src,Dst: Integer; K: TRelation; Pos: Integer);
begin
  Check(G.Add(Fact(Src,Dst,K,Pos),G.Fence),'admit fixture fact');
end;

function TFixture.Cancel: Boolean;
begin
  Dec(CancelAfter);
  Result := CancelAfter<=0;
end;

procedure TFixture.Expect(const Pass: TWebPass; const Expected: String);
var I: Integer; Actual: String;
begin
  Actual := '';
  for I := 0 to Pass.Count-1 do with Pass.Hits[I] do begin
    if I>0 then Actual := Actual+',';
    Actual := Actual+G.Nodes[Node].Qualified+':'+IntToStr(Distance);
    if not Proven then Actual := Actual+'?';
  end;
  Check(Actual=Expected,'hits expected ['+Expected+'] got ['+Actual+']');
end;

function TFixture.Routes(const Pass: TWebPass; Dest: Integer): String;
var I,J,K,V: Integer; E: TWebEdge; W: TWebFact; Grade: TGrade;
begin
  Result := '';
  K := Pass.Find(Dest);
  if K<0 then Exit;
  for I := 0 to Pass.Hits[K].PathCount-1 do with Pass.Hits[K].Paths[I] do begin
    if I>0 then Result := Result+',';
    V := Seed;
    Result := Result+G.Nodes[V].Qualified;
    for J := 0 to Length-1 do begin
      E := G.Edges[Steps[J].Edge];
      W := G.Evidence(Steps[J].Edge,E.Witness,Grade);
      Check((Grade=E.Best) and (W.Kind=E.Kind),'step evidence');
      if Steps[J].Reversed then begin
        Check(V=E.Dst,'reverse endpoint');
        Result := Result+'<'; V := E.Src;
      end else begin
        Check(V=E.Src,'forward endpoint');
        Result := Result+'>'; V := E.Dst;
      end;
      Result := Result+IntToStr(W.Site.First)+G.Nodes[V].Qualified;
    end;
    Check(V=Dest,'route terminus');
  end;
end;

function TFixture.Search(Mode: TWebMode; Src,Dst: Integer; Dir: TDirection): TWebResult;
var Opt: TWebOptions;
begin
  G.Freeze;
  Opt := WebOptions(Mode);
  Opt.Direction := Dir;
  Opt.ForwardDepth := MaxDepth; Opt.ReverseDepth := MaxDepth;
  Result := Walk(G,[Src],[Dst],Opt);
end;

procedure TFixture.Identity;
var N,M: TWebNode; W: TWebFact; R: TWebResult;
begin
  Reset;
  A := Node('a'); B := Node('b');
  N := G.Nodes[B];
  Check((G.Intern(N)=B) and (Node('B')<>B),'exact identity and case');
  M := N; M.Source := 'Fixture';
  Check(G.Intern(M)<>B,'ambiguous path case');
  M := N; M.Signature := '(float)';
  X := G.Intern(M); Check(X<>B,'overload');
  M := N; M.Binding := 'def2'; Check(G.Intern(M)<>B,'rebind');
  M := N; M.Root := 'two'; Y := G.Intern(M);
  Check((Y<>B) and not G.Add(Fact(A,Y,wrCalls,1),G.Fence),'different root');
  M := N; M.Config := 'two'; Y := G.Intern(M);
  Check((Y<>B) and not G.Add(Fact(A,Y,wrCalls,1),G.Fence),'different profile');
  M := N; M.Linkage := 'internal/tu1'; Y := G.Intern(M);
  M.Linkage := 'internal/tu2';
  Check(G.Intern(M)<>Y,'shared header internal linkage');
  M := N; M.Provisional := True; M.Binding := 'decl'; M.Source := 'header';
  C := G.Intern(M);
  Link(A,C,wrCalls,1);
  Check(not G.Add(Fact(C,X,wrAlias,2),G.Fence),'reject overload alias');
  W := Fact(C,B,wrAlias,2); W.Origin := 'declaration';
  Check(G.Add(W,G.Fence),'alias proof');
  Link(A,B,wrCalls,1);
  R := Search(wmImpact,B,A);
  Expect(R.Validated,'a:1');
  Check((G.Canonical(C)=B) and (G.EdgeCount=1) and (G.Edges[0].Sites[wgValidated]=1),'aliases merge sites');
  G.Thaw;
  M := N; M.Source := 'other'; D := G.Intern(M);
  Link(C,D,wrAlias,3);
  G.Freeze;
  Check((G.Canonical(C)=C) and not R.Current(G),'ambiguous alias split, old result discarded');
  G.Thaw; G.RemoveOrigin('query3'); G.Freeze;
  Check(G.Canonical(C)=B,'single proof restored');
  G.Thaw; G.Invalidate('header'); G.Freeze;
  Check(G.Canonical(C)=C,'stale alias split');
end;

procedure TFixture.Evidence;
var W,V: TWebFact; E: TWebEdge; Gr: TGrade; Opt: TWebOptions; R: TWebResult;
  Cov: TCoverage; State: TAnswer;
begin
  Reset; A := Node('A'); B := Node('B'); C := Node('C');
  Link(A,B,wrCalls,1); Link(A,B,wrCalls,2);
  W := Fact(A,B,wrCalls,1); W.Origin := 'duplicate';
  Check(G.Add(W,G.Fence),'second origin');
  Check(G.Add(W,G.Fence),'repeat identical standalone observation');
  G.Freeze;
  E := G.Edges[0];
  Check((G.FactCount=4) and (G.EdgeCount=1) and (E.Count=3) and
    (E.Sites[wgValidated]=2),'two sites three distinct origins, one exact repeat');
  V := G.Evidence(0,0,Gr);
  Check((V.Origin='duplicate') and (V.Site.First=1) and (V.Provider='fixture') and
    (V.IndexState=wfUnknown) and (Gr=wgValidated),'provenance and unknown index');
  G.Thaw; G.RemoveOrigin('duplicate'); G.Freeze;
  Check(G.Edges[0].Sites[wgValidated]=2,'independent duplicate survives');
  G.Thaw; G.RemoveOrigin('query1'); G.Freeze;
  Check(G.Edges[0].Sites[wgValidated]=1,'last proof removed');
  G.Thaw; Link(A,C,wrCalls,2);
  R := Search(wmLocal,A,C); Expect(R.Validated,'');
  G.Thaw; G.RemoveOrigin('query2');
  W := Fact(A,B,wrCalls,1); W.Support := wsReport;
  G.Add(W,G.Fence);
  V := W; V.Origin := 'stale'; V.Support := wsProof; V.SiteState := wfStale; G.Add(V,G.Fence);
  V := W; V.Origin := 'unknown'; V.Support := wsProof; V.Applies := waUnknown; G.Add(V,G.Fence);
  V := W; V.Origin := 'other'; V.Support := wsProof; V.Applies := waIncompatible; G.Add(V,G.Fence);
  W := Fact(B,C,wrCalls,2); W.InputState := wfUnknown; G.Add(W,G.Fence);
  G.Freeze;
  Opt := WebOptions(wmTrace); Opt.Candidates := True;
  R := Walk(G,[A],[C],Opt);
  Expect(R.Validated,''); Expect(R.Mixed,'B:1');
  Opt.UnknownInputs := True;
  R := Walk(G,[A],[C],Opt);
  Expect(R.Mixed,'B:1,C:2');
  Check(R.Mixed.Hits[1].Paths[0].Risk=wgUncertain,'unknown dependency opt-in');
  G.Thaw;
  V := Fact(A,B,wrCalls,1); V.Support := wsContradiction;
  SetLength(V.Inputs,1); V.Inputs[0].Key := 'fixture'; V.Inputs[0].Fingerprint := 'v1';
  G.Add(V,G.Fence); G.Freeze;
  R := Walk(G,[A],[C],Opt);
  Expect(R.Mixed,'');
  Reset; A := Node('A'); B := Node('B');
  Cov := Default(TCoverage); Cov.Scope := 'incoming'; Cov.Kind := wrCalls;
  for State := Low(TAnswer) to High(TAnswer) do begin
    Cov.Answer := State; Cov.Count := Ord(State=anAnswered); Inc(Cov.Sequence);
    Check(G.Submit(Cov,[],G.Fence),'coverage update');
    Check((G.CoverageCount=1) and (G.Coverage[0].Answer=State) and
      (G.Coverage[0].Gap=(State<>anEmpty)),'distinct outcome');
  end;
  W := Fact(A,B,wrCalls,3); W.Origin := Cov.Scope;
  Cov.Count := 1; Cov.Capped := True; Inc(Cov.Sequence);
  Check(G.Submit(Cov,[W],G.Fence),'positive capped answer');
  R := Search(wmImpact,B,A); Expect(R.Validated,'A:1');
  Check(R.CoverageGaps=1,'nonempty result with gaps');
  G.Thaw;
  Check(not G.Submit(Cov,[],G.Fence),'old sequence rejected');
  Inc(Cov.Sequence); CancelAfter := 5;
  Check(not G.Submit(Cov,[W,W],G.Fence,Cancel) and (G.FactCount=1) and
    (G.Coverage[0].Sequence=Cov.Sequence-1) and (G.Coverage[0].Materialized=1),
    'cancel during staging preserves previous scope and evidence');
  V := W; V.Site.First := -1;
  Check(not G.Submit(Cov,[W,V],G.Fence) and (G.FactCount=1),'reject malformed batch atomically');
  Inc(Cov.Sequence); Cov.Evicted := True; Cov.Capped := False;
  Check(G.Submit(Cov,[],G.Fence) and (G.FactCount=0) and G.Coverage[0].Gap,'evict');
  G.Invalidate('fixture'); Check(G.Coverage[0].Stale,'stale coverage');
  Cov.Evicted := False; Cov.Answer := anRunning; Cov.Count := 0; Inc(Cov.Sequence);
  Check(G.Submit(Cov,[],G.Fence),'running');
  Cov.Answer := anEmpty;
  Check(G.Submit(Cov,[],G.Fence) and not G.Coverage[0].Gap,'terminal answer for running sequence');
  Check(not G.Submit(Cov,[],G.Fence),'no duplicate terminal answer');
end;

procedure TFixture.Refresh;
var W,V,Independent,NewProof: TWebFact; Cov,Status: TCoverage; Attempt: TAnswer;
    Stale: Boolean;

  procedure Verify(const Expected: String; Valid, Materialized: Integer);
  var I,Eligible: Integer; Grade: TGrade; Seen: TWebFact; Actual: String;
  begin
    G.Freeze;
    Eligible := 0;
    Actual := '';
    if G.EdgeCount>0 then
      for I := 0 to G.Edges[0].Count-1 do begin
        Seen := G.Evidence(0,I,Grade);
        if Actual<>'' then Actual := Actual+',';
        Actual := Actual+IntToStr(Seen.Site.First)+'/'+Seen.Origin+'/'+
          IntToStr(Seen.Sequence)+'/'+IntToStr(Ord(Grade));
        if Grade=wgValidated then Inc(Eligible);
      end;
    Status := G.Coverage[0];
    Check((Actual=Expected) and (Eligible=Valid),'refresh evidence ['+Expected+'] got ['+Actual+']');
    Check(Status.Assessed and (Status.Materialized=Materialized),'scope materialization');
    G.Thaw;
  end;

var GradeText,Initial,WithIndependent: String; OldFence: QWord;
begin
  for Stale := False to True do begin
    Reset; A := Node('A'); B := Node('B');
    Cov := Default(TCoverage);
    Cov.Scope := 'refresh'; Cov.Seed := A; Cov.Kind := wrCalls;
    Cov.Sequence := 1; Cov.Answer := anAnswered; Cov.Count := 2;
    W := Fact(A,B,wrCalls,1); W.Origin := Cov.Scope;
    V := Fact(A,B,wrCalls,2); V.Origin := Cov.Scope;
    Check(G.Submit(Cov,[W,V],G.Fence),'initial completed two-site answer');
    OldFence := G.Fence;
    if Stale then G.Invalidate('fixture');
    GradeText := IntToStr(Ord(wgExcluded)*Ord(Stale));
    Initial := '1/refresh/1/'+GradeText+',2/refresh/1/'+GradeText;
    Verify(Initial,2*Ord(not Stale),2);
    Inc(Cov.Sequence); Cov.Count := 0;
    for Attempt in [anQueued,anRunning,anUnanswered] do begin
      Cov.Answer := Attempt;
      Check(G.Submit(Cov,[],G.Fence),'refresh transition admitted');
      Verify(Initial,2*Ord(not Stale),2);
      Check((Status.Answer=Attempt) and (Status.Sequence=2) and Status.Gap and
        (Status.Stale=Stale) and (Status.Eligible=2*Ord(not Stale)),'separate attempt and evidence');
    end;
    Inc(Cov.Sequence); Cov.Answer := anQueued;
    Check(G.Submit(Cov,[],G.Fence),'queue second attempt');
    Cov.Answer := anRunning;
    Check(G.Submit(Cov,[],G.Fence),'run second attempt');
    Cov.Answer := anCancelled;
    Check(G.Submit(Cov,[],G.Fence),'cancelled refresh recorded');
    Verify(Initial,2*Ord(not Stale),2);
    Independent := V; Independent.Origin := 'independent';
    if Stale then begin
      Independent.ProofFence := G.Fence;
      Independent.InputState := wfStale;
    end;
    Check(G.Add(Independent,G.Fence),'independent origin at the second site');
    WithIndependent := '1/refresh/1/'+GradeText+',2/independent/0/'+GradeText+
      ',2/refresh/1/'+GradeText;
    Cov.Count := 2; Cov.Answer := anAnswered; Inc(Cov.Sequence);
    Cov.Partial := True;
    if Stale then begin
      Check(not G.Submit(Cov,[W,V],OldFence),'delivery captured before invalidation rejected');
      NewProof := W;
      NewProof.Support := wsReport;
      NewProof.InputState := wfUnknown;
      NewProof.Proof := ''; NewProof.ProofFence := 0;
      NewProof.Site.First := 3; NewProof.Site.Limit := 4;
      Check(G.Submit(Cov,[NewProof],G.Fence),'partial report after invalidation');
      Verify(WithIndependent+',3/refresh/4/2',0,3);
      Check(Status.Stale and (Status.ValidationLoss=3) and (Status.Eligible=0),'unseen evidence stays stale');
      Inc(Cov.Sequence); Cov.Partial := False; Cov.Capped := True; Cov.Count := 1;
      Check(G.Submit(Cov,[W],G.Fence),'replayed proof kept for inspection');
      G.Freeze;
      Check((G.Edges[0].Sites[wgValidated]=0) and (G.Coverage[0].Eligible=0) and
        (G.FactCount=5),'a new attempt cannot reissue the old proof');
      G.Thaw;
      Inc(Cov.Sequence);
      NewProof := W; NewProof.ProofFence := G.Fence; NewProof.Proof := 'independent-H2';
      Check(G.Submit(Cov,[NewProof],G.Fence),'supply a new independent proof');
      G.Freeze;
      Check((G.Edges[0].Sites[wgValidated]=1) and (G.Coverage[0].Eligible=1) and
        (G.FactCount=6),'the new proof qualifies alone');
      G.Thaw;
    end else begin
      NewProof := Fact(A,B,wrCalls,3); NewProof.Origin := Cov.Scope;
      Check(G.Submit(Cov,[W,NewProof],G.Fence),'merge a repeated and a new site');
      Verify(WithIndependent+',3/refresh/4/0',4,3);
      Check(Status.Partial and (Status.Eligible=3),'partial reply did not renew site one');
      Inc(Cov.Sequence); Cov.Partial := False; Cov.Capped := True; Cov.Count := 1;
      Check(G.Submit(Cov,[NewProof],G.Fence),'capped refresh merges without renewal');
      Verify(WithIndependent+',3/refresh/4/0',4,3);
    end;
    Inc(Cov.Sequence); Cov.Count := 0; Cov.Answer := anEmpty; Cov.Capped := False;
    Check(G.Submit(Cov,[],G.Fence),'complete empty replaces only the query origin');
    Verify('2/independent/0/'+GradeText,Ord(not Stale),0);
    Check(not Status.Gap,'complete empty outcome for this scope');
    Inc(Cov.Sequence); Cov.Count := 2; Cov.Answer := anAnswered;
    Check(G.Submit(Cov,[W,V],G.Fence),'repeat answer before explicit eviction');
    G.RemoveOrigin(Cov.Scope);
    Verify('2/independent/0/'+GradeText,Ord(not Stale),0);
    Check(Status.Evicted and (Status.Answer=anAnswered) and (Status.Count=2),'eviction preserves outcome');
  end;
end;

procedure TFixture.Contradictions;
var W,V,Seen: TWebFact; Reverse,RemovePositive: Boolean; R: TWebResult;
    Mode,I: Integer; Grade: TGrade; Positive,Negative,Denies: Boolean;
begin
  for Reverse := False to True do
    for RemovePositive := False to True do
      for Mode := 0 to 10 do begin
        Reset; A := Node('A'); B := Node('B'); C := Node('C');
        W := Fact(A,B,wrCalls,1);
        V := W; V.Origin := 'negative'; V.Support := wsContradiction;
        V.Proof := 'independent negative check';
        SetLength(V.Inputs,1);
        V.Inputs[0].Key := 'fixture'; V.Inputs[0].Fingerprint := 'v1';
        case Mode of
          0: V.InputState := wfUnknown;
          2: V.SiteState := wfStale;
          3: V.TargetState := wfStale;
          4: V.InputState := wfStale;
          5: V.Applies := waIncompatible;
          6: V.Proof := '';
          7: V.IndexState := wfStale;
          8: V.Dst := C;
          9: V.Inputs := nil;
          10: V.Inputs[0].Fingerprint := '';
        end;
        Denies := Mode=1;
        if Reverse then Check(G.Add(V,G.Fence),'negative observation admitted first');
        Check(G.Add(W,G.Fence),'independent binding proof');
        if not Reverse then Check(G.Add(V,G.Fence),'negative observation admitted second');
        R := Search(wmImpact,B,A);
        if Denies then Expect(R.Validated,'') else Expect(R.Validated,'A:1');
        Check((G.FactCount=2) and (G.EdgeCount=1+Ord(Mode=8)) and
          (G.Edges[0].Sites[wgValidated]=Ord(not Denies)),'exact contradiction eligibility');
        Positive := False; Negative := False;
        for I := 0 to G.Edges[0].Count-1 do begin
          Seen := G.Evidence(0,I,Grade);
          if Seen.Origin=W.Origin then
            Positive := (Seen.Proof=W.Proof) and (Seen.Dst=B) and ((Grade=wgExcluded)=Denies);
          if Seen.Origin=V.Origin then
            Negative := (Seen.Support=wsContradiction) and (Seen.InputState=V.InputState) and
              (Seen.Proof=V.Proof) and (Grade=wgExcluded);
        end;
        if Mode=8 then begin
          Seen := G.Evidence(1,0,Grade);
          Negative := (Seen.Origin=V.Origin) and (Seen.Dst=C) and (Grade=wgExcluded);
        end;
        Check(Positive and Negative,'both original observations retained');
        G.Thaw;
        if RemovePositive then G.RemoveOrigin(W.Origin) else G.RemoveOrigin(V.Origin);
        R := Search(wmImpact,B,A);
        if RemovePositive then Expect(R.Validated,'') else Expect(R.Validated,'A:1');
        Seen := G.Evidence(0,0,Grade);
        Check((G.FactCount=1) and (Seen.Site.First=1) and
          ((Seen.Origin=V.Origin)=RemovePositive) and ((Grade=wgExcluded)=RemovePositive),
          'revocation leaves the other observation intact');
      end;

  Reset; A := Node('A'); B := Node('B');
  V := Fact(A,B,wrCalls,1); V.Origin := 'retired'; V.Support := wsContradiction;
  G.Invalidate('');
  Link(A,B,wrCalls,1);
  Check(G.Add(V,G.Fence),'late claim retained without current negative proof');
  R := Search(wmImpact,B,A); Expect(R.Validated,'A:1');
  Check((G.Observation(1).InputState=wfStale) and (G.FactCount=2),'retired capture cannot veto');
end;

procedure TFixture.Inventory;
var W,V: TWebFact; R: TWebResult; Grade: TGrade; Cov: TCoverage;
begin
  Reset; A := Node('Project',nkGroup); F := Node('File',nkFile); H := Node('Sibling',nkFile);
  B := Node('Source'); C := Node('Target');
  W := Fact(A,F,wrContains,1); W.Support := wsStructure; W.Origin := 'inventory';
  V := W; V.Dst := H;
  Cov := Default(TCoverage); Cov.Scope := W.Origin; Cov.Seed := A;
  Cov.Inventory := True; Cov.Answer := anAnswered; Cov.Count := 2;
  Check(G.Submit(Cov,[W,V],G.Fence),'two same-origin inventory memberships');
  Link(F,B,wrContains,2); Link(B,C,wrCalls,3);
  R := Search(wmStructure,A,F);
  Expect(R.Validated,'File:1,Sibling:1,Source:2');
  Check(G.Observation(0).NavigationCurrent,'verified structural coordinates');
  G.Thaw; G.Invalidate('fixture');
  R := Search(wmStructure,A,F);
  Expect(R.Validated,'File:1,Sibling:1');
  R := Search(wmImpact,C,B); Expect(R.Validated,'');
  W := G.Evidence(1,0,Grade);
  Check((W.Origin='inventory') and (W.Dst=F) and (Grade=wgValidated) and
    (W.SiteState=wfStale) and not W.NavigationCurrent,'membership is current, coordinates are stale');
  Check(not G.Coverage[0].Gap and (G.Coverage[0].Eligible=2),'inventory scope survives source invalidation');
  Check(not G.Observation(2).NavigationCurrent and not G.Observation(3).NavigationCurrent,
    'lexical anchors and call coordinates expired');
  G.Thaw; G.Invalidate('config','root');
  R := Search(wmStructure,A,F); Expect(R.Validated,'File:1,Sibling:1');
  G.Thaw;
  G.RemoveOrigin('query2'); G.RemoveOrigin('query3');
  Link(F,B,wrContains,2); Link(B,C,wrCalls,3);
  R := Search(wmStructure,A,F); Expect(R.Validated,'File:1,Sibling:1,Source:2');
  R := Search(wmImpact,C,B); Expect(R.Validated,'Source:1');
  G.Thaw; G.Invalidate('','root');
  R := Search(wmStructure,A,F); Expect(R.Validated,'File:1,Sibling:1');
  R := Search(wmImpact,C,B); Expect(R.Validated,'');
  G.Thaw; G.RemoveMembership(A,F,'inventory');
  R := Search(wmStructure,A,F); Expect(R.Validated,'Sibling:1');
  Check((G.FactCount=3) and (G.Edges[1].Dst=H) and
    (G.Coverage[0].Materialized=1) and (G.Coverage[0].Eligible=1) and G.Coverage[0].Evicted,
    'actual inventory removal is specific');
end;

procedure TFixture.CoverageLoss;
var C0,Outcome: TCoverage; W: TWebFact; Batch: array[0..31] of TWebFact;
    I,Budget: Integer; Candidate: TWebGraph;
begin
  FreeAndNil(G); G := TWebGraph.Create(4800);
  A := Node('A'); B := Node('B');
  C0 := Default(TCoverage); C0.Scope := 'outgoing A'; C0.Seed := A;
  C0.Kind := wrCalls; C0.Answer := anAnswered; C0.Count := 3; C0.Sequence := 1;
  W := Fact(A,B,wrCalls,1); W.Origin := C0.Scope; W.Support := wsReport; W.InputState := wfUnknown;
  Check(G.Submit(C0,[W],G.Fence),'positive, unusable answer retained');
  G.Freeze;
  Outcome := G.Coverage[0];
  Check((Outcome.Scope=C0.Scope) and (Outcome.Seed=A) and (Outcome.Direction=wdForward) and
    (Outcome.Kind=wrCalls) and (Outcome.Answer=anAnswered) and (Outcome.Count=3) and
    Outcome.Assessed and (Outcome.Materialized=1) and (Outcome.Eligible=0) and
    (Outcome.ValidationLoss=1) and (Outcome.Unmaterialized=2) and (Outcome.Refused=0) and
    (Outcome.AdmissionLoss=alNone) and Outcome.Gap and (G.CoverageGaps=1),
    'raw answer, normalization loss and validation loss are distinct');
  G.Thaw;
  W.Support := wsProof; W.InputState := wfMatched;
  C0.Count := 1; Inc(C0.Sequence);
  Check(G.Submit(C0,[W],G.Fence),'complete validated refresh');
  for I := 0 to High(Batch) do begin
    Batch[I] := W;
    Batch[I].Site.First := I+10;
    Batch[I].Site.Limit := I+11;
  end;
  Inc(C0.Sequence); C0.Count := Length(Batch)+1;
  Check(not G.Submit(C0,Batch,G.Fence,Outcome),'capacity refuses whole refresh');
  Check((Outcome.Scope=C0.Scope) and (Outcome.Sequence=3) and (Outcome.Refused=Length(Batch)) and
    (Outcome.Materialized=1) and (Outcome.AdmissionLoss=alCapacity),'refusal returned with its scope');
  G.Freeze;
  Outcome := G.Coverage[0];
  Check((Outcome.Answer=anAnswered) and (Outcome.Count=Length(Batch)+1) and (Outcome.Sequence=3) and
    (Outcome.Materialized=1) and (Outcome.Eligible=1) and (Outcome.ValidationLoss=0) and
    (Outcome.Unmaterialized=1) and (Outcome.NormalizedFacts=Length(Batch)) and
    (Outcome.AdmissionLoss=alCapacity) and
    (Outcome.Refused=Length(Batch)) and Outcome.Gap and G.Capped and
    (G.CoverageGaps=1) and (G.FactCount=1),'scope records refusal and previous current evidence');
  G.Thaw;
  C0.Scope := 'never explored'; C0.Seed := -1; C0.Answer := anUnrequested; C0.Count := 0;
  Check(G.Submit(C0,[],G.Fence) and G.Coverage[1].Gap and
    (G.Coverage[1].AdmissionLoss=alNone) and (G.Coverage[1].Materialized=0) and (G.Coverage[1].Seed=-1),
    'unexplored scope distinct from refusal');
  G.Freeze;
  Check(G.TryRebuild([True,False],G.Stamp,nil,Candidate),'rebuild drops the obsolete query target');
  try
    Outcome := Candidate.Coverage[0];
    Check((Candidate.CoverageCount=2) and (Candidate.Coverage[1].Seed=-1),
      'scope-only unexplored frontier survives rebuild');
    Check((Candidate.FactCount=0) and (Outcome.AdmissionLoss=alCapacity) and
      (Outcome.Eligible=0) and (Outcome.Materialized=0) and Outcome.Evicted and Outcome.Gap,
      'rebuild preserves attempt and exposes discarded evidence');
  finally Candidate.Free end;
  Reset; A := Node('A'); B := Node('B'); Budget := G.AccountedBytes;
  FreeAndNil(G); G := TWebGraph.Create(Budget);
  A := Node('A'); B := Node('B');
  C0.Scope := 'no ledger room'; C0.Seed := A; C0.Answer := anAnswered; C0.Count := 1;
  W := Fact(A,B,wrCalls,1); W.Origin := C0.Scope;
  Check(not G.Submit(C0,[W],G.Fence,Outcome) and (G.CoverageCount=0) and
    (Outcome.AdmissionLoss=alLedgerCapacity) and (Outcome.Scope=C0.Scope) and
    (Outcome.Seed=A) and (Outcome.Refused=1) and (Outcome.Unmaterialized=0) and
    (Outcome.NormalizedFacts=1) and
    (Outcome.Materialized=0) and Outcome.Gap,'full ledger returns the exact refused scope to its caller');
end;

procedure TFixture.NormalizationRefresh;
var InventoryScope: Boolean; W,V,Extra,Seen: TWebFact; Cov,Outcome: TCoverage;
    I,OldSightings,OldEligible: Integer; Grade: TGrade;

  procedure InspectOldSite;
  var E,J: Integer;
  begin
    OldSightings := 0;
    OldEligible := 0;
    for E := 0 to G.EdgeCount-1 do
      for J := 0 to G.Edges[E].Count-1 do begin
        Seen := G.Evidence(E,J,Grade);
        if (Seen.Dst<>C) or (Seen.Origin<>Cov.Scope) then Continue;
        Inc(OldSightings);
        if Grade=wgValidated then Inc(OldEligible);
        Check((Seen.Sequence=1) and (Seen.ProofFence=V.ProofFence) and
          (Seen.Fence=V.ProofFence),'unseen evidence keeps its original provenance');
      end;
  end;

begin
  for InventoryScope := False to True do begin
    Reset;
    if InventoryScope then begin
      A := Node('project',nkGroup); B := Node('first.pas',nkFile); C := Node('second.pas',nkFile);
      W := Fact(A,B,wrContains,1); W.Support := wsStructure;
    end else begin
      A := Node('A'); B := Node('B'); C := Node('C');
      W := Fact(A,B,wrCalls,1);
    end;
    Cov := Default(TCoverage);
    Cov.Scope := 'normalization'; Cov.Seed := A; Cov.Kind := W.Kind;
    Cov.Inventory := InventoryScope; Cov.Answer := anAnswered; Cov.Count := 2; Cov.Sequence := 1;
    W.Origin := Cov.Scope; V := W; V.Dst := C; V.Site.First := 2; V.Site.Limit := 3;
    Check(G.Submit(Cov,[W,V],G.Fence),'seed complete two-item materialization');
    Inc(Cov.Sequence);
    Check(G.Submit(Cov,[W],G.Fence,Outcome),'admit normalized subset of nominally complete answer');
    G.Freeze;
    InspectOldSite;
    Check((OldSightings=1) and (OldEligible=1) and (G.FactCount=2),
      'normalization loss retains the unseen site or file');
    Outcome := G.Coverage[0];
    Check((Outcome.Count=2) and (Outcome.MappedItems=1) and (Outcome.NormalizedFacts=1) and
      (Outcome.Unmaterialized=1) and (Outcome.Materialized=2) and (Outcome.Eligible=2) and
      (Outcome.Refused=0) and Outcome.Gap,'scope exposes normalization loss');
    G.Thaw;
    if not InventoryScope then begin
      G.Invalidate('fixture');
      W.ProofFence := G.Fence;
      W.Site.Incarnation := 'v2';
      Inc(Cov.Sequence);
      Check(G.Submit(Cov,[W],G.Fence),'admit one freshly proven site');
      G.Freeze;
      InspectOldSite;
      Check((OldSightings=1) and (OldEligible=0) and (G.Coverage[0].Eligible=1) and
        G.Coverage[0].Stale,'missing old proof stays stale after the incomplete refresh');
      G.Thaw;
    end;
    V.Origin := 'independent'; V.ProofFence := G.Fence;
    Check(G.Add(V,G.Fence),'independent origin for omitted item');
    Inc(Cov.Sequence); Cov.Count := 1;
    Check(G.Submit(Cov,[W],G.Fence),'complete refresh replaces the producing origin');
    G.Freeze;
    InspectOldSite;
    I := G.Coverage[0].Materialized;
    Check((OldSightings=0) and (G.FactCount=2) and (I=1) and not G.Coverage[0].Gap,
      'complete refresh retires obsolete evidence and preserves independent origin');
  end;

  Reset; A := Node('A'); B := Node('B'); C := Node('C');
  Cov := Default(TCoverage);
  Cov.Scope := 'mapped normalization'; Cov.Seed := A; Cov.Kind := wrCalls;
  Cov.Answer := anAnswered; Cov.Count := 2; Cov.Sequence := 1;
  W := Fact(A,B,wrCalls,1); W.Origin := Cov.Scope;
  V := W; V.Dst := C; V.Site.First := 2; V.Site.Limit := 3;
  Extra := W; Extra.Site.First := 3; Extra.Site.Limit := 4;
  Check(G.Submit(Cov,[W,V],G.Fence),'seed two mapped items');
  Inc(Cov.Sequence); Cov.MappedItemsKnown := True; Cov.MappedItems := 1;
  Check(G.Submit(Cov,[W,Extra],G.Fence,Outcome) and (Outcome.Count=2) and
    (Outcome.NormalizedFacts=2) and (Outcome.MappedItems=1) and (Outcome.Unmaterialized=1) and
    (Outcome.Materialized=3) and Outcome.Gap,
    'two facts from one raw item cannot hide the missing raw item');
  Inc(Cov.Sequence); Cov.MappedItems := 2;
  Check(not G.Submit(Cov,[],G.Fence,Outcome) and (Outcome.AdmissionLoss=alInvalidBatch) and
    (G.FactCount=3) and (G.Coverage[0].Sequence=2),'empty output cannot attest full normalization');

  Cov.MappedItemsKnown := False; Cov.Count := 1;
  Check(G.Submit(Cov,[W,Extra],G.Fence,Outcome) and Outcome.Partial and
    (Outcome.Materialized=3) and Outcome.Gap,'unexplained expansion supplies no completeness proof');
  Inc(Cov.Sequence); Cov.MappedItemsKnown := True; Cov.MappedItems := 1;
  Check(G.Submit(Cov,[W,Extra],G.Fence,Outcome) and (Outcome.Materialized=2) and
    (Outcome.Count=1) and (Outcome.NormalizedFacts=2) and not Outcome.Gap,
    'confirmed one-to-many normalization permits complete replacement');
  Inc(Cov.Sequence); Cov.Count := 2; Cov.MappedItems := 2;
  Check(G.Submit(Cov,[W],G.Fence,Outcome) and (Outcome.Materialized=1) and
    (Outcome.MappedItems=2) and (Outcome.NormalizedFacts=1) and not Outcome.Gap,
    'confirmed many-to-one normalization permits complete replacement');
end;

function TFixture.CancelStaged: Boolean;
var Used: PtrUInt;
begin
  Used := GetFPCHeapStatus.CurrHeapUsed;
  if Used>StageHeapPeak then StageHeapPeak := Used;
  if G.AccountedBytes>StageChargePeak then StageChargePeak := G.AccountedBytes;
  Result := G.FactCount>=CancelAtCount;
end;

procedure TFixture.FactStorage;
const BatchSize = 2048;
      Limit = 2*1024*1024;
      HeapTolerance = 64*1024;
var Cov,Outcome: TCoverage; W: TWebFact; Batch: array of TWebFact;
    Candidate,Retired: TWebGraph;
    I,EmptyCharge,BeforeCancel,CompactCharge,TightLimit: Integer;
    EmptyHeap,LoadedHeap,ReleasedHeap,BeforeHeap,AfterHeap: PtrUInt;
begin
  FreeAndNil(G); G := TWebGraph.Create(Limit);
  A := Node('A'); B := Node('B');
  Cov := Default(TCoverage);
  Cov.Scope := 'fact storage'; Cov.Seed := A; Cov.Kind := wrCalls; Cov.Sequence := 1; Cov.Answer := anEmpty;
  Check(G.Submit(Cov,[],G.Fence),'create scope with empty storage');
  SetLength(Batch,BatchSize);
  W := Fact(A,B,wrCalls,1); W.Origin := Cov.Scope;
  for I := 0 to High(Batch) do begin
    W.Site.First := I+1; W.Site.Limit := I+2;
    Batch[I] := W;
  end;

  EmptyCharge := G.AccountedBytes;
  EmptyHeap := GetFPCHeapStatus.CurrHeapUsed;
  Inc(Cov.Sequence); Cov.Answer := anAnswered; Cov.Count := BatchSize;
  Check(G.Submit(Cov,Batch,G.Fence) and (G.FactCount=BatchSize) and
    (G.AccountedBytes<=Limit),'admit large batch under constrained bytes');
  LoadedHeap := GetFPCHeapStatus.CurrHeapUsed;
  Inc(Cov.Sequence);
  Check(not G.Submit(Cov,Batch,G.Fence,Outcome) and (Outcome.AdmissionLoss=alCapacity) and
    (G.FactCount=BatchSize),'replacement preflight charges staged and old facts together');
  Inc(Cov.Sequence); Cov.Answer := anEmpty; Cov.Count := 0;
  Check(G.Submit(Cov,[],G.Fence) and (G.FactCount=0) and
    (G.AccountedBytes=EmptyCharge),'complete empty retires the populated batch');
  ReleasedHeap := GetFPCHeapStatus.CurrHeapUsed;
  Check((LoadedHeap>EmptyHeap+HeapTolerance) and (ReleasedHeap<=EmptyHeap+HeapTolerance),
    'complete empty releases the fact backing array');

  Inc(Cov.Sequence); Cov.Answer := anAnswered; Cov.Count := 1;
  // Measure rollback with a fresh, small backing array.
  FreeAndNil(G); G := TWebGraph.Create(Limit);
  A := Node('A'); B := Node('B');
  Check(G.Submit(Cov,[Batch[0]],G.Fence),'seed witness before late cancellation');
  BeforeCancel := G.AccountedBytes;
  BeforeHeap := GetFPCHeapStatus.CurrHeapUsed;
  Inc(Cov.Sequence); Cov.Count := BatchSize;
  CancelAtCount := BatchSize+1; StageChargePeak := 0; StageHeapPeak := 0;
  Check(not G.Submit(Cov,Batch,G.Fence,Outcome,CancelStaged) and
    (Outcome.AdmissionLoss=alCancelled),'cancel after the entire batch has been staged');
  AfterHeap := GetFPCHeapStatus.CurrHeapUsed;
  Check((StageChargePeak>BeforeCancel+HeapTolerance) and (StageChargePeak<=Limit) and
    (StageHeapPeak>BeforeHeap+HeapTolerance),'staged backing storage contributes to the measured peak');
  Check((G.FactCount=1) and (G.AccountedBytes=BeforeCancel) and
    (G.Coverage[0].Sequence=Cov.Sequence-1) and (G.Observation(0).Sequence=Cov.Sequence-1),
    'rollback restores the prior witness, ledger and accounting');
  Check(AfterHeap<=BeforeHeap+HeapTolerance,'late rollback releases speculative backing capacity');
  Check(G.Submit(Cov,Batch,G.Fence) and (G.FactCount=BatchSize) and
    (G.AccountedBytes<=Limit),'retry uses the recovered budget and unchanged sequence');
  WriteLn('Spiderweb fact storage bytes: empty_heap=',EmptyHeap,' loaded_heap=',LoadedHeap,
    ' released_heap=',ReleasedHeap,' before_cancel_heap=',BeforeHeap,' staged_heap=',StageHeapPeak,
    ' rollback_heap=',AfterHeap,' staged_accounted=',StageChargePeak,' budget=',Limit);

  G.Freeze;
  Check(G.TryRebuild([True,True],G.Stamp,nil,Candidate),'calibrate exact compact capacity');
  CompactCharge := Candidate.AccountedBytes;
  Candidate.Free;
  TightLimit := CompactCharge+4096;
  FreeAndNil(G); G := TWebGraph.Create(TightLimit);
  A := Node('A'); B := Node('B');
  Check(G.Submit(Cov,Batch,G.Fence),'a single array and its payload fit the tight budget');
  G.Freeze;
  Check(G.TryRebuild([True,True],G.Stamp,nil,Candidate),'prepare exact array at tight budget');
  Check(TWebGraph.TryReplace(G,Candidate,Retired),'publish exact array at tight budget');
  Retired.Free;
  G.Thaw;
  W.Site.First := BatchSize+1; W.Site.Limit := BatchSize+2;
  Check((G.AccountedBytes=CompactCharge) and not G.Add(W,G.Fence) and
    (G.FactCount=BatchSize) and (G.AccountedBytes=CompactCharge),
    'reject growth when the final record fits but overlapping arrays exceed the ceiling');
  Inc(Cov.Sequence); Cov.Answer := anEmpty; Cov.Count := 0;
  Check(G.Submit(Cov,[],G.Fence),'release array without temporary growth');
  Inc(Cov.Sequence); Cov.Answer := anAnswered; Cov.Count := BatchSize;
  Check(G.Submit(Cov,Batch,G.Fence) and (G.FactCount=BatchSize) and
    (G.AccountedBytes<=TightLimit),'large batch fits again after complete replacement');
  WriteLn('Spiderweb resize reservation bytes: compact_accounted=',CompactCharge,
    ' ceiling=',TightLimit,' minimum_overlap_accounted=',
    CompactCharge+Int64(BatchSize+1)*SizeOf(TWebFact),' readmitted_accounted=',G.AccountedBytes);
end;

procedure TFixture.OrderedResults;
const Src: array[0..3] of Integer = (0,0,1,2);
      Dst: array[0..3] of Integer = (1,2,4,3);
      Names: array[0..4] of String = ('A','B','C','D','Z');
var Id: array[0..4] of Integer; Input,Batch: array[0..5] of TWebFact;
    I,J,K: Integer; Cov: TCoverage; R: TWebResult; Opt: TWebOptions;
    Want,Seen: TWebFact; E: TWebEdge; Grade: TGrade;
begin
  for I := 0 to 11 do begin
    Reset;
    for J := 0 to 4 do begin
      K := (I+J*3) mod 5;
      Id[K] := Node(Names[K]);
    end;
    for K := 0 to 3 do begin
      Input[K] := Fact(Id[Src[K]],Id[Dst[K]],wrCalls,K+1);
      Input[K].Origin := 'ordered';
    end;
    Input[0].Site.OriginalRange := 'line0:1-2';
    Input[0].Roles := 'invocation';
    Input[0].Reason := 'resolved in captured fixture';
    Input[0].Session := 19;
    SetLength(Input[0].Inputs,1);
    Input[0].Inputs[0].Key := 'input';
    Input[0].Inputs[0].Fingerprint := 'a';
    Input[4] := Input[0]; Input[4].Inputs := Copy(Input[0].Inputs);
    Input[4].Inputs[0].Fingerprint := 'z';
    Input[5] := Input[0]; // exact repeated observation
    for J := 0 to 5 do begin
      if I<6 then K := (I+J) mod 6 else K := (I+5*J) mod 6;
      Batch[J] := Input[K];
    end;
    Cov := Default(TCoverage); Cov.Scope := 'ordered'; Cov.Seed := Id[0];
    Cov.Kind := wrCalls; Cov.Sequence := 9; Cov.Count := Length(Batch); Cov.Answer := anAnswered;
    Check(G.Submit(Cov,Batch,G.Fence),'shuffled batch');
    G.Freeze;
    Opt := WebOptions(wmTrace);
    R := Walk(G,[Id[0]],[Id[3],Id[4]],Opt);
    Expect(R.Validated,'B:1,C:1,D:2,Z:2');
    Check((Routes(R.Validated,Id[3])='A>2C>4D') and (Routes(R.Validated,Id[4])='A>1B>3Z'),
      'exact witnesses for equal-distance hits');
    E := G.Edges[R.Validated.Hits[0].Paths[0].Steps[0].Edge];
    Seen := G.Evidence(R.Validated.Hits[0].Paths[0].Steps[0].Edge,E.Witness,Grade);
    Want := Input[0];
    Check((G.FactCount=5) and (E.Count=2) and (E.Sites[wgValidated]=1) and (Grade=wgValidated),
      'exact duplicates merged, distinct proof inputs retained');
    Check((G.Nodes[Seen.Src].Key=G.Nodes[Want.Src].Key) and
      (G.Nodes[Seen.Dst].Key=G.Nodes[Want.Dst].Key) and (Seen.Kind=Want.Kind) and
      (Seen.Site.Source=Want.Site.Source) and (Seen.Site.Incarnation=Want.Site.Incarnation) and
      (Seen.Site.First=Want.Site.First) and (Seen.Site.Limit=Want.Site.Limit) and
      (Seen.Site.Encoding=Want.Site.Encoding) and (Seen.Site.OriginalRange=Want.Site.OriginalRange) and
      (Seen.Origin=Want.Origin) and (Seen.Provider=Want.Provider) and (Seen.Method=Want.Method) and
      (Seen.Proof=Want.Proof) and (Seen.Reason=Want.Reason) and (Seen.Roles=Want.Roles) and
      (Seen.Session=Want.Session) and (Seen.Sequence=9) and (Seen.Fence=G.Fence) and
      (Seen.ProofFence=Want.ProofFence) and (Seen.Seed=Id[0]) and (Seen.Direction=wdForward) and
      (Seen.Support=Want.Support) and (Seen.Applies=Want.Applies) and
      (Seen.InputState=Want.InputState) and (Seen.TargetState=Want.TargetState) and
      (Seen.SiteState=Want.SiteState) and (Seen.IndexState=Want.IndexState) and
      (Length(Seen.Inputs)=1) and (Seen.Inputs[0].Key='input') and
      (Seen.Inputs[0].Fingerprint='a'),'complete selected witness identity');
  end;
end;

procedure TFixture.Recovery;
var Candidate,Retired: TWebGraph; Keep: array of Boolean; Captured: TWebStamp;
    W: TWebFact; R: TWebResult; Before,Round,I,P: Integer;
begin
  FreeAndNil(G); G := TWebGraph.Create(4200); // room for the first fact allocation and obsolete nodes
  A := Node('project',nkGroup); B := Node('previous',nkFile);
  W := Fact(A,B,wrContains,0); W.Support := wsStructure; W.Origin := 'inventory';
  Check(G.Add(W,G.Fence),'seed bounded inventory');
  for Round := 1 to 20 do begin
    I := 0;
    repeat
      P := Node('old-'+IntToStr(I),nkFile);
      Inc(I);
    until P<0;
    Check(G.Capped and (G.NodeCount>2),'capacity reached by obsolete nodes');
    Before := G.AccountedBytes;
    R := Search(wmStructure,A,B);
    Check((R.Validated.Count=1) and (R.Validated.Hits[0].Node=B),'inventory available before recovery');
    Keep := nil;
    SetLength(Keep,G.NodeCount);
    Keep[A] := True; Keep[B] := True;
    Captured := G.Stamp;
    CancelAfter := 3;
    Check(not G.TryRebuild(Keep,Captured,Cancel,Candidate) and (Candidate=nil) and R.Current(G),
      'cancelled rebuild preserves source ownership and view');
    Check(G.TryRebuild(Keep,Captured,nil,Candidate),'recover bounded snapshot');
    try
      Check((Candidate.NodeCount=2) and (Candidate.AccountedBytes<Before),'obsolete handles reclaimed');
      if Round=1 then begin
        G.Thaw;
        G.Invalidate('','root');
        G.Freeze;
        Check(not TWebGraph.TryReplace(G,Candidate,Retired) and (Candidate<>nil) and (Retired=nil),
          'obsolete replacement is rejected without taking ownership');
        FreeAndNil(Candidate);
        Check(not G.TryRebuild(Keep,Captured,nil,Candidate) and (Candidate=nil),'obsolete capture rejected');
        Check(G.TryRebuild(Keep,G.Stamp,nil,Candidate),'rebuild against fresh capture');
      end;
      Check(TWebGraph.TryReplace(G,Candidate,Retired) and (Candidate=nil) and not R.Current(G) and
        (Retired.Instance=Captured.Instance),'replacement transfers ownership and invalidates prior handles');
      Retired.Free;
    finally Candidate.Free end;
    G.Thaw;
    B := 1; // the only retained file follows the project in the new registry
    G.RemoveMembership(A,B,'inventory');
    P := Node('renamed-'+IntToStr(Round),nkFile);
    Check(P>=0,'usable capacity for rename');
    W.Dst := P; W.SiteState := wfStale;
    Check(G.Add(W,G.Fence),'record replacement membership');
    R := Search(wmStructure,A,P);
    Check((R.Validated.Count=1) and (R.Validated.Hits[0].Node=P) and
      not G.Observation(0).NavigationCurrent,'rename replaces only the inventory relationship');
    G.Thaw;
    B := P;
  end;

  Reset;
  A := Node('project',nkGroup); B := Node('live',nkFile);
  for I := 2 to MaxWebNodes-1 do
    if Node(IntToStr(I),nkFile)<0 then raise Exception.Create('fixture could not fill node limit');
  Check((G.NodeCount=MaxWebNodes) and (Node('refused',nkFile)<0),'hard node ceiling enforced');
  G.Freeze;
  Keep := nil; SetLength(Keep,G.NodeCount); Keep[A] := True; Keep[B] := True;
  Check(G.TryRebuild(Keep,G.Stamp,nil,Candidate),'hard-cap recovery');
  try
    Check(TWebGraph.TryReplace(G,Candidate,Retired),'publish hard-cap recovery');
    Retired.Free;
    G.Thaw;
    Check((G.NodeCount=2) and (Node('admitted after recovery',nkFile)=2),'hard-cap capacity reclaimed');
  finally Candidate.Free end;
end;

procedure TFixture.Binding;
var W,V: TWebFact; N: TWebNode; Old: QWord; R: TWebResult;
begin
  Reset;
  N := Default(TWebNode);
  N.Root := 'app'; N.Config := 'one'; N.Kind := nkCallable;
  N.Qualified := 'wrap'; N.Source := 'caller.cpp'; A := G.Intern(N);
  N.Source := 'choice.h'; N.Qualified := 'Red.leaf'; B := G.Intern(N);
  N.Qualified := 'Blu.leaf'; C := G.Intern(N);
  W := Fact(A,B,wrCalls,20); W.Site.Limit := 24; W.Site.OriginalRange := '1:20-1:24';
  SetLength(W.Inputs,1);
  W.Inputs[0].Key := 'choice.h'; W.Inputs[0].Fingerprint := 'H1';
  Old := G.Fence; G.Add(W,Old);
  X := Node('X'); Y := Node('Y'); Link(X,Y,wrCalls,8);
  N.Root := 'second'; N.Source := 'other.cpp'; N.Qualified := 'other'; D := G.Intern(N);
  N.Qualified := 'service'; S := G.Intern(N);
  V := Fact(D,S,wrCalls,5); V.Inputs := W.Inputs; G.Add(V,Old);
  W.Inputs[0].Key := 'mutated outside store';
  R := Search(wmImpact,B,A); Expect(R.Validated,'wrap:1');
  R := Search(wmTrace,A,B); Check(Routes(R.Validated,B)='wrap>20Red.leaf','initial H1');
  G.Thaw; G.Invalidate('choice.h');
  Check(not G.Add(W,Old),'late H1');
  Check(not G.Add(G.Observation(0),G.Fence),'cannot replay stamped H1 as H2');
  R := Search(wmImpact,B,A); Expect(R.Validated,'');
  R := Search(wmImpact,C,A); Expect(R.Validated,'');
  R := Search(wmImpact,S,D); Expect(R.Validated,'');
  R := Search(wmImpact,Y,X); Expect(R.Validated,'X:1');
  Check((G.Observation(0).InputState=wfStale) and
    (G.Observation(0).Inputs[0].Fingerprint='H1'),'old proof retained and stale');
  G.Thaw; W.Inputs[0].Key := 'choice.h';
  W.Support := wsReport; W.InputState := wfUnknown;
  W.Origin := 'newRed'; G.Add(W,G.Fence);
  W.Origin := 'agreeRed'; G.Add(W,G.Fence);
  R := Search(wmTrace,A,B); Expect(R.Validated,'');
  G.Thaw;
  W.Dst := C; W.Origin := 'newBlu'; G.Add(W,G.Fence);
  R := Search(wmTrace,A,C); Expect(R.Validated,'');
  G.Thaw;
  W.Inputs[0].Fingerprint := 'H2'; W.Support := wsProof;
  W.Origin := 'proofH2'; W.InputState := wfMatched;
  W.ProofFence := G.Fence;
  G.Add(W,G.Fence);
  R := Search(wmTrace,A,C); Check(Routes(R.Validated,C)='wrap>20Blu.leaf','H2 binding');
  R := Search(wmImpact,C,A); Expect(R.Validated,'wrap:1');
  R := Search(wmImpact,B,A); Expect(R.Validated,'');
  G.Thaw; G.Invalidate('','app');
  N := G.Nodes[A]; N.Config := 'two'; W.Src := G.Intern(N);
  N := G.Nodes[C]; N.Config := 'two'; W.Dst := G.Intern(N);
  W.Applies := waUnknown; W.Origin := 'newProfile'; G.Add(W,G.Fence);
  R := Search(wmTrace,A,C); Expect(R.Validated,'');
  R := Search(wmTrace,W.Src,W.Dst); Expect(R.Validated,'');
  G.Thaw; G.Invalidate('');
  W.Src := A; W.Dst := B; W.Applies := waApplicable;
  W.Origin := 'reopen-v1'; W.Inputs[0].Fingerprint := 'H1';
  W.Support := wsReport; W.InputState := wfUnknown;
  Check(G.Add(W,G.Fence),'reopen v1 report');
  R := Search(wmImpact,Y,X); Expect(R.Validated,'');
  R := Search(wmTrace,A,B); Expect(R.Validated,'');
end;

procedure TFixture.BindingCompetition;
var I,J: Integer; W: array[0..3] of TWebFact; R: TWebResult; Opt: TWebOptions;
    Seen: TWebFact; Grade: TGrade;

  function Denial(Src,Dst: Integer; K: TRelation): TWebFact;
  begin
    Result := Fact(Src,Dst,K,7);
    Result.Origin := 'denial'; Result.Support := wsContradiction;
    SetLength(Result.Inputs,1);
    Result.Inputs[0].Key := 'deny.h'; Result.Inputs[0].Fingerprint := 'v1';
  end;

begin
  for I := 0 to 3 do begin
    Reset; A := Node('A');
    if Odd(I) then begin C := Node('C'); B := Node('B') end
    else begin B := Node('B'); C := Node('C') end;
    W[0] := Fact(A,B,wrCalls,7); W[0].Origin := 'first';
    W[1] := Fact(A,B,wrCalls,7); W[1].Origin := 'second';
    W[2] := Fact(A,C,wrCalls,7); W[2].Origin := 'rival';
    SetLength(W[2].Inputs,1);
    W[2].Inputs[0].Key := 'rival.h'; W[2].Inputs[0].Fingerprint := 'v1';
    W[3] := Denial(A,C,wrCalls);
    for J := 0 to 3 do Check(G.Add(W[(I+3*J) mod 4],G.Fence),'competition input');
    R := Search(wmTrace,A,B);
    Check(Routes(R.Validated,B)='A>7B','denied rival cannot suppress independent target');
    Check((G.EdgeCount=2) and (G.Edges[0].Sites[wgValidated]=1) and
      (G.Edges[1].Count=2) and (G.Edges[1].Witness=-1),'denied evidence retained');
    Seen := G.Evidence(0,G.Edges[0].Witness,Grade);
    Check((Seen.Origin='first') and (Grade=wgValidated),'stable competing witness');
    G.Thaw; G.RemoveOrigin('first');
    R := Search(wmImpact,B,A); Expect(R.Validated,'A:1');
    G.Thaw;
    if Odd(I) then G.RemoveOrigin('denial') else G.Invalidate('deny.h');
    R := Search(wmLocal,A,B); Expect(R.Validated,'');
    G.Thaw; G.Invalidate('rival.h');
    R := Search(wmImpact,B,A); Expect(R.Validated,'A:1');
    G.Thaw; G.RemoveOrigin('second');
    R := Search(wmLocal,A,B); Expect(R.Validated,'');
  end;

  // Quarantining a specific owner must leave independent file evidence intact.
  Reset; F := Node('F',nkFile); A := Node('A'); S := Node('S');
  Link(F,S,wrReferences,7); Link(A,S,wrReferences,7);
  Check(G.Add(Denial(A,S,wrReferences),G.Fence),'owner denial');
  R := Search(wmImpact,S,F); Expect(R.Validated,'F:1');
  G.Thaw; B := Node('B');
  W[0] := Fact(B,S,wrReferences,7); W[0].Origin := 'other owner';
  Check(G.Add(W[0],G.Fence),'independent specific owner');
  R := Search(wmImpact,S,B); Expect(R.Validated,'B:1');
  G.Thaw; G.RemoveOrigin('denial');
  R := Search(wmImpact,S,B); Expect(R.Validated,'');
  G.Thaw; G.RemoveOrigin('other owner');
  R := Search(wmImpact,S,A); Expect(R.Validated,'A:1');

  // Removing a denied alternative cannot promote a report into a proof.
  Reset; A := Node('A'); B := Node('B'); C := Node('C');
  W[0] := Fact(A,B,wrCalls,7); W[0].Support := wsReport;
  Check(G.Add(W[0],G.Fence),'candidate competition');
  Link(A,C,wrCalls,7);
  Check(G.Add(Denial(A,C,wrCalls),G.Fence),'candidate rival denial');
  G.Freeze;
  Opt := WebOptions(wmLocal); Opt.Candidates := True;
  R := Walk(G,[A],[],Opt);
  Expect(R.Validated,''); Expect(R.Mixed,'B:1');
end;

procedure TFixture.Boundaries;
var R: TWebResult; Opt: TWebOptions; W: TWebFact;
begin
  Reset;
  A := Node('main',nkFile); B := Node('api',nkFile); C := Node('base',nkFile);
  F := Node('f'); H := Node('g');
  Link(A,B,wrIncludes,1); Link(B,C,wrIncludes,2);
  Link(B,F,wrContains,3); Link(A,H,wrContains,4);
  Check(not G.Add(Fact(A,B,wrCalls,5),G.Fence),'reject projected call');
  R := Search(wmLocal,A,F); Expect(R.Validated,'api:1,base:2');
  R := Search(wmImpact,C,A); Expect(R.Validated,'api:1,main:2');
  R := Search(wmImpact,F,A); Expect(R.Validated,'');
  R := Search(wmTrace,A,F); Check(R.Validated.Find(F)<0,'header membership cannot create use');
  R := Search(wmTrace,H,F); Expect(R.Validated,'');
  R := Search(wmStructure,B,F); Expect(R.Validated,'f:1');
  Reset;
  F := Node('F',nkFile); S := Node('S'); T := Node('T'); H := Node('H',nkFile);
  A := Node('g'); U := Node('?',nkUnresolved);
  Link(F,S,wrReferences,1); Link(S,T,wrCalls,2);
  Link(H,F,wrIncludes,3); Link(F,A,wrContains,4);
  Link(S,U,wrReferences,5); Link(T,U,wrReferences,6);
  Check(not G.Add(Fact(U,H,wrReferences,7),G.Fence),'unresolved cannot relay');
  R := Search(wmImpact,S,F); Expect(R.Validated,'F:1');
  R := Search(wmImpact,T,F); Expect(R.Validated,'S:1,F:2');
  R := Search(wmTrace,F,T); Check(Routes(R.Validated,T)='F>1S>2T','fallback reference');
  R := Search(wmTrace,H,S); Expect(R.Validated,'F:1');
  G.Thaw; G.RemoveOrigin('query2');
  Link(F,T,wrReferences,8);
  R := Search(wmTrace,S,T,wdConnection); Expect(R.Validated,'F:1');
  R := Search(wmTrace,T,S,wdConnection); Expect(R.Validated,'F:1');
  G.Thaw; W := Fact(A,S,wrReferences,1); W.Origin := 'owner'; G.Add(W,G.Fence);
  R := Search(wmImpact,S,A); Expect(R.Validated,'g:1');
  G.Thaw; G.RemoveOrigin('owner');
  R := Search(wmImpact,S,A); Expect(R.Validated,'F:1');
  Reset;
  A := Node('A'); D := Node('D'); X := Node('X.f'); Y := Node('X.g');
  F := Node('F',nkFile); H := Node('X',nkType);
  Link(A,X,wrCalls,1); Link(Y,D,wrCalls,2);
  Link(F,H,wrContains,3); Link(H,X,wrContains,4); Link(H,Y,wrContains,5);
  R := Search(wmImpact,D,A); Expect(R.Validated,'X.g:1');
  R := Search(wmTrace,A,D); Expect(R.Validated,'X.f:1');
  R := Search(wmImpact,X,A); Expect(R.Validated,'A:1');
  Opt := WebOptions(wmImpact);
  R := Walk(G,[Y,X,X],[],Opt); Expect(R.Validated,'A:1');
  Check(Routes(R.Validated,A)='X.f<1A','explicit member seed');
end;

procedure TFixture.Mixed;
var R: TWebResult; Opt: TWebOptions; W: TWebFact;
begin
  Reset;
  A := Node('A'); B := Node('B'); C := Node('C'); D := Node('D',nkType);
  Link(A,B,wrCalls,1); Link(B,C,wrReferences,2); Link(C,D,wrUsesType,3);
  R := Search(wmTrace,A,D); Check(Routes(R.Validated,D)='A>1B>2C>3D','mixed route');
  R := Search(wmTrace,D,A,wdReverse); Check(Routes(R.Validated,A)='D<3C<2B<1A','reverse');
  R := Search(wmImpact,D,A); Expect(R.Validated,'C:1,B:2,A:3');
  Opt := WebOptions(wmImpact); Exclude(Opt.Kinds,wrReferences);
  R := Walk(G,[D],[],Opt); Expect(R.Validated,'C:1');
  Opt.Mode := wmTrace; Opt.Direction := wdForward;
  R := Walk(G,[A],[D],Opt); Expect(R.Validated,'B:1');
  Reset;
  A := Node('A'); B := Node('B'); C := Node('C');
  Link(A,B,wrCalls,1); Link(C,B,wrCalls,2);
  R := Search(wmLocal,A,C); Expect(R.Validated,'B:1'); Expect(R.Incoming,'');
  R := Search(wmTrace,A,C); Expect(R.Validated,'B:1');
  R := Search(wmTrace,A,C,wdReverse); Expect(R.Validated,'');
  R := Search(wmTrace,A,C,wdConnection);
  Check((R.Validated.Direction=wdConnection) and (Routes(R.Validated,C)='A>1B<2C'),'connection only');
  Reset;
  A := Node('A'); B := Node('B'); D := Node('D');
  Link(A,B,wrCalls,1); Link(B,D,wrCalls,2);
  W := Fact(A,D,wrCalls,3); W.Support := wsInference; G.Add(W,G.Fence);
  G.Freeze;
  Opt := WebOptions(wmTrace); Opt.Candidates := True;
  R := Walk(G,[A],[D],Opt);
  Check((Routes(R.Validated,D)='A>1B>2D') and (Routes(R.Mixed,D)='A>3D') and
    (R.Mixed.Hits[R.Mixed.Find(D)].Paths[0].Risk=wgCandidate),'shorter candidate never replaces proof');
  Opt.Mode := wmImpact;
  R := Walk(G,[D],[],Opt);
  Expect(R.Validated,'B:1,A:2'); Expect(R.Mixed,'A:1,B:1');
  Opt.EdgeLimit := 2; R := Walk(G,[D],[],Opt);
  Check((R.Examined=2) and (wlEdges in R.Mixed.Limits),'shared budget');
end;

procedure TFixture.Diamond(Shuffle: Integer);
const Src: array[0..5] of Integer = (0,0,1,2,1,3);
      Dst: array[0..5] of Integer = (1,2,3,3,1,1);
var Id: array[0..3] of Integer; I,K: Integer; R: TWebResult; Opt: TWebOptions;
  Cov: TCoverage;
begin
  Reset;
  for I := 0 to 3 do begin
    K := (I*3+Shuffle) mod 4;
    Id[K] := Node(Chr(65+K));
  end;
  A := Id[0]; B := Id[1]; C := Id[2]; D := Id[3];
  for I := 0 to 5 do begin
    K := (I*5+Shuffle) mod 6;
    Link(Id[Src[K]],Id[Dst[K]],wrCalls,K+1);
  end;
  R := Search(wmImpact,D,A);
  Expect(R.Validated,'B:1,C:1,A:2');
  R := Search(wmTrace,A,D);
  Check((G.EdgeCount=6) and (Routes(R.Validated,D)='A>1B>3D,A>2C>4D'),'ordered witnesses');
  R := Search(wmTrace,B,B);
  Check((R.Examined=0) and (Routes(R.Validated,B)='B'),'zero hop');
  G.Thaw; G.RemoveOrigin('query5'); G.RemoveOrigin('query6');
  Cov := Default(TCoverage);
  Cov.Scope := 'incoming D'; Cov.Answer := anUnanswered; Cov.Seed := D;
  G.Submit(Cov,[],G.Fence); Cov.Scope := 'file'; Cov.Answer := anUnrequested;
  G.Submit(Cov,[],G.Fence);
  G.Freeze;
  Opt := WebOptions(wmLocal); Opt.EdgeLimit := 1; Opt.ForwardDepth := 6;
  R := Walk(G,[A],[],Opt); Expect(R.Validated,'B:1?');
  Check((Length(R.Validated.Frontier)=2) and (R.Validated.Frontier[0].Node=A) and
    (G.Edges[R.Validated.Frontier[0].NextEdge].Dst=C) and
    (R.Validated.Frontier[1].Node=B),'exact cutoff frontier');
  Opt.Mode := wmTrace;
  R := Walk(G,[A],[D],Opt);
  Check((R.Validated.Find(D)<0) and (wlEdges in R.Validated.Limits),'limited missing path');
  Opt.EdgeLimit := 3; R := Walk(G,[A],[D],Opt);
  Expect(R.Validated,'B:1,C:1,D:2?');
  Check((Routes(R.Validated,D)='A>1B>3D') and
    (R.Validated.Frontier[0].Node=C) and (G.Edges[R.Validated.Frontier[0].NextEdge].Dst=D),'unfinished tie');
  Opt.EdgeLimit := 4; R := Walk(G,[A],[D],Opt);
  Expect(R.Validated,'B:1,C:1,D:2');
  Check((R.CoverageGaps=2) and (Routes(R.Validated,D)='A>1B>3D,A>2C>4D'),'snapshot only with provider gap');
  Check((G.CoverageGaps=2) and (Walk(G,[D],[],WebOptions(wmImpact)).CoverageGaps=2),
    'same frontier on global and impact');
  Opt.PathLimit := 1; R := Walk(G,[A],[D],Opt);
  Check((Routes(R.Validated,D)='A>1B>3D') and R.Validated.Hits[2].Proven and
    (wlPaths in R.Validated.Limits),'alternatives limited only');
end;

procedure TFixture.Layers;
var R: TWebResult; Opt: TWebOptions; I: Integer; W: TWebFact; Cov: TCoverage;
begin
  // In a connection search from S, F occurs as a terminal at distance
  // one and as a traversable file at distance two from a second seed.
  Reset;
  S := Node('S'); F := Node('F',nkFile);
  A := Node('A',nkFile); B := Node('B',nkFile); C := Node('C',nkFile);
  Link(F,S,wrReferences,1);
  Link(A,B,wrIncludes,2); Link(B,F,wrIncludes,3); Link(F,C,wrIncludes,4);
  G.Freeze;
  Opt := WebOptions(wmTrace); Opt.Direction := wdConnection;
  R := Walk(G,[A,S],[C],Opt);
  Check((Routes(R.Validated,F)='S<1F') and (Routes(R.Validated,C)='A>2B>3F>4C') and
    (Length(R.Validated.OtherLayer)=1) and (R.Validated.OtherLayer[0].Distance=2),
    'terminal fallback cannot contaminate or suppress independent file path');
  R := Walk(G,[S],[C],Opt); Expect(R.Validated,'F:1');
  Reset;
  A := Node('A'); B := Node('B'); C := Node('C'); D := Node('outside',nkExternal);
  Link(A,D,wrCalls,1);
  Link(B,D,wrCalls,2);
  W := Fact(A,B,wrCalls,3); W.Support := wsInference; G.Add(W,G.Fence);
  W.Dst := C; W.Origin := 'ambiguous'; G.Add(W,G.Fence);
  W := Fact(A,C,wrCalls,4); W.Proof := ''; G.Add(W,G.Fence);
  G.Freeze;
  Opt.Candidates := True;
  R := Walk(G,[A],[B],Opt);
  Expect(R.Validated,'outside:1'); Expect(R.Mixed,'outside:1');
  Check(R.Current(G),'live snapshot');
  G.Thaw;
  W := Fact(A,B,wrCalls,5);
  Cov := Default(TCoverage); Cov.Scope := W.Origin; Cov.Answer := anAnswered;
  Cov.Kind := W.Kind;
  Cov.Count := 1; Cov.Stale := True;
  Check(not G.Submit(Cov,[W],G.Fence),'stale batch rejected');
  Cov.Stale := False; Cov.Sequence := 2;
  Check(G.Submit(Cov,[W],G.Fence),'new batch');
  Cov.Sequence := 1;
  Check(not G.Submit(Cov,[W],G.Fence),'late lower sequence');
  R := Search(wmImpact,B,A); Expect(R.Validated,'A:1');
  G.Thaw;
  Cov.Sequence := 3; Cov.Count := 0; Cov.Answer := anEmpty;
  Check(G.Submit(Cov,[],G.Fence),'empty replacement');
  R := Search(wmImpact,B,A); Expect(R.Validated,'');
  // Deterministic response order, including duplicate evidence per site.
  for I := 0 to 1 do begin
    Reset; A := Node('A'); B := Node('B');
    W := Fact(A,B,wrReferences,1); W.Origin := 'one';
    if I=0 then G.Add(W,G.Fence);
    Link(A,B,wrReferences,2);
    Link(A,B,wrReferences,1);
    if I=1 then G.Add(W,G.Fence);
    G.Freeze;
    Check((G.EdgeCount=1) and (G.Edges[0].Count=3) and
      (G.Edges[0].Sites[wgValidated]=2),'stable site counts');
    R := Search(wmTrace,A,B);
    Check(Routes(R.Validated,B)='A>1B','same first witness in either order');
  end;
end;

procedure TFixture.Witnesses;
var I,J: Integer; R: TWebResult; Opt: TWebOptions; W: TWebFact;
begin
  Opt := WebOptions(wmImpact);
  Opt.Candidates := True;
  for I := 0 to 4 do begin
    Reset;
    A := Node('A'); B := Node('B'); S := Node('S'); F := Node('F',nkFile);
    for J := 0 to 4 do begin
      case (I+J*3) mod 5 of
        0: begin W := Fact(A,S,wrReferences,1); W.SiteState := wfStale end;
        1: W := Fact(A,S,wrReferences,2);
        2: begin W := Fact(A,S,wrReferences,3); W.Support := wsReport end;
        3: begin W := Fact(B,S,wrReferences,3); W.Support := wsReport end;
        4: W := Fact(F,S,wrReferences,3);
      end;
      Check(G.Add(W,G.Fence),'shuffled witness');
    end;
    G.Freeze;
    R := Walk(G,[S],[],Opt);
    Expect(R.Validated,'A:1,F:1'); Expect(R.Mixed,'A:1,F:1');
    Check((G.EdgeCount=3) and (G.Edges[0].Sites[wgValidated]=1) and
      (G.Edges[0].Sites[wgExcluded]=2) and (G.Edges[1].Witness=-1),
      'ambiguous owners never displace file fallback');
    Check(Routes(R.Validated,A)='S<2A','qualifying site after stale site');
    G.Thaw; G.RemoveOrigin('query3');
    W := Fact(A,S,wrReferences,4); W.Support := wsReport; G.Add(W,G.Fence);
    W.Src := B; W.Origin := 'other owner'; G.Add(W,G.Fence);
    G.Freeze;
    R := Walk(G,[S],[],Opt);
    Expect(R.Mixed,'A:1');
    Check(G.Edges[0].Sites[wgCandidate]=0,'ambiguous owners without fallback');
  end;
end;

procedure TFixture.Limits;
var R: TWebResult; Opt: TWebOptions;
begin
  Reset;
  A := Node('A'); B := Node('B'); C := Node('C');
  Link(A,B,wrCalls,1); Link(B,C,wrCalls,2); G.Freeze;
  Opt := WebOptions(wmImpact); Opt.ReverseDepth := 1;
  R := Walk(G,[C],[],Opt); Expect(R.Validated,'B:1');
  Check((wlDepth in R.Validated.Limits) and (R.Validated.Frontier[0].Node=B),'depth frontier');
  Opt := WebOptions(wmTrace); Opt.ForwardDepth := 1;
  R := Walk(G,[A],[C],Opt); Expect(R.Validated,'B:1');
  Opt.ForwardDepth := 2; R := Walk(G,[A],[C],Opt);
  Check(Routes(R.Validated,C)='A>1B>2C','within depth');
  Opt.NodeLimit := 2; R := Walk(G,[A],[C],Opt);
  Check((R.Visited=2) and (wlNodes in R.Validated.Limits),'node budget');
  Opt.TimeMs := 0; R := Walk(G,[A],[C],Opt);
  Check(wlTime in R.Validated.Limits,'deadline');
  Opt := WebOptions(wmTrace); CancelAfter := 3; Opt.Cancel := Cancel;
  R := Walk(G,[A],[C],Opt);
  Check(R.Cancelled and not R.Current(G) and (wlCancelled in R.Validated.Limits),'cancel walk');
  G.Thaw;
  CancelAfter := 6;
  Check(not G.TryFreeze(G.Fence,Cancel) and not G.Frozen and (G.EdgeCount=0),
    'cancel during indexing without publishing partial view');
  Check(not G.TryFreeze(G.Fence+1,nil),'stale snapshot fence');
  Check(G.TryFreeze(G.Fence,nil) and (G.EdgeCount=2),'clean freeze after cancel');
  FreeAndNil(G); G := TWebGraph.Create(100);
  Check((Node('A')=-1) and G.Capped and (G.NodeCount=0),'byte limit before mutation');
end;

procedure RunSpiderTests(Check: TSpiderCheck);
var Fixture: TFixture; I: Integer;
begin
  Fixture := TFixture.Create;
  try
    Fixture.Check := Check;
    Fixture.Identity;
    Fixture.Evidence;
    Fixture.Refresh;
    Fixture.Contradictions;
    Fixture.Inventory;
    Fixture.CoverageLoss;
    Fixture.NormalizationRefresh;
    Fixture.FactStorage;
    Fixture.OrderedResults;
    Fixture.Recovery;
    Fixture.Binding;
    Fixture.BindingCompetition;
    Fixture.Boundaries;
    Fixture.Mixed;
    for I := 0 to 11 do Fixture.Diamond(I);
    Fixture.Limits;
    Fixture.Layers;
    Fixture.Witnesses;
  finally
    Fixture.G.Free;
    Fixture.Free;
  end;
end;

end.
