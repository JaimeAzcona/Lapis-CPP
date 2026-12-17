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
    CancelAfter: Integer;
    procedure Reset;
    function Node(const Name: String; Kind: TNodeKind = nkCallable): Integer;
    function Fact(Src,Dst: Integer; K: TRelation; Pos: Integer): TWebFact;
    procedure Link(Src,Dst: Integer; K: TRelation; Pos: Integer);
    function Cancel: Boolean;
    procedure Expect(const Pass: TWebPass; const Expected: String);
    function Routes(const Pass: TWebPass; Dest: Integer): String;
    function Search(Mode: TWebMode; Src,Dst: Integer; Dir: TDirection = wdForward): TWebResult;
    procedure Identity;
    procedure Evidence;
    procedure Binding;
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
  G.Freeze;
  E := G.Edges[0];
  Check((G.EdgeCount=1) and (E.Count=3) and (E.Sites[wgValidated]=2),'two sites three origins');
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
  G.Add(V,G.Fence); G.Freeze;
  R := Walk(G,[A],[C],Opt);
  Expect(R.Mixed,'');
  Reset; A := Node('A'); B := Node('B');
  Cov := Default(TCoverage); Cov.Scope := 'incoming';
  for State := Low(TAnswer) to High(TAnswer) do begin
    Cov.Answer := State; Cov.Count := Ord(State=anAnswered); Inc(Cov.Sequence);
    Check(G.Submit(Cov,[],G.Fence),'coverage update');
    Check((G.CoverageCount=1) and (G.Coverage[0].Answer=State) and
      (G.Coverage[0].Gap=not (State in [anEmpty,anAnswered])),'distinct outcome');
  end;
  W := Fact(A,B,wrCalls,3); W.Origin := Cov.Scope;
  Cov.Count := 1; Cov.Capped := True; Inc(Cov.Sequence);
  Check(G.Submit(Cov,[W],G.Fence),'positive capped answer');
  R := Search(wmImpact,B,A); Expect(R.Validated,'A:1');
  Check(R.CoverageGaps=1,'nonempty result with gaps');
  G.Thaw;
  Check(not G.Submit(Cov,[],G.Fence),'old sequence rejected');
  Inc(Cov.Sequence); CancelAfter := 2;
  Check(not G.Submit(Cov,[W,W],G.Fence,Cancel) and (G.FactCount=1),'cancel batch atomically');
  V := W; V.Site.First := -1;
  Check(not G.Submit(Cov,[W,V],G.Fence) and (G.FactCount=1),'reject malformed batch atomically');
  Cov.Evicted := True; Cov.Capped := False;
  Check(G.Submit(Cov,[],G.Fence) and (G.FactCount=0) and G.Coverage[0].Gap,'evict');
  G.Invalidate('fixture'); Check(G.Coverage[0].Stale,'stale coverage');
  Cov.Evicted := False; Cov.Answer := anRunning; Cov.Count := 0; Inc(Cov.Sequence);
  Check(G.Submit(Cov,[],G.Fence),'running');
  Cov.Answer := anEmpty;
  Check(G.Submit(Cov,[],G.Fence) and not G.Coverage[0].Gap,'terminal answer for running sequence');
  Check(not G.Submit(Cov,[],G.Fence),'no duplicate terminal answer');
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
    Fixture.Binding;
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
