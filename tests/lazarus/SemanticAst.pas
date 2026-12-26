// SPDX-License-Identifier: GPL-2.0-or-later
// Harness only. Tells a call from any other use in C and C++, by the tree that
// clangd gives for the function around the place. The compiler built that tree, so
// nothing here reads brackets in the text. What the tree does not show clearly is
// never a call: every kind of node between the function and the call must be known
// to be computed when the function runs.
unit SemanticAst;

{$mode delphi}{$H+}

interface

uses SysUtils, Classes, Generics.Collections, fpjson, IsolationMethods;

const
  ClassKinds = [5, 23]; // class and struct in an outline

type
  TNodePath = TList<TJSONObject>;
  // Absent: there is a tree, and it does not settle this name at the place.
  TInTree = (itNoTree, itAbsent, itNamed);

  TCallTrees = class
  private
    FRunner: TMethodRunner;
    FTrees: TObjectList<TJSONObject>;
    FKnown: TDictionary<String, TJSONObject>;
    FWhys: TDictionary<String, String>;
    FTokens: TObjectDictionary<String, TDictionary<Int64, Integer>>;
    function Tree(const Path: String; const F: TReplyItem; out Root: TJSONObject; out Why: String): Boolean;
    function MayBeVirtual(const At: TPlace; out Why: String): Boolean;
  public
    // The reply has up to 150 bytes for each byte of the function, and the broker
    // keeps 2 MB. A longer function is not asked about.
    TextLimit: Integer;
    Bytes: Int64; // of the trees and tokens that were kept
    constructor Create(Runner: TMethodRunner);
    destructor Destroy; override;
    // F is the function around the place, from the outline.
    function IsCall(const F: TReplyItem; const Site: TPlace; const Name: String; out Found: TInTree; out Why: String): Boolean;
    // One gap for each call, constructor and named function in the tree that is at
    // none of the reported places. Around is the class of a constructor, which also
    // runs the default values of the members, or has no name.
    procedure Explain(const F, Around: TReplyItem; const Path: String; const Sites: TArray<TPlace>; D: TDiscovery);
  end;

implementation

uses StrUtils, SpiderBroker;

const
  VirtualToken = 1 shl 7; // in the list of clangd 23.1.7. The tests of virtual calls fail if it moves.
  Callables: array[0..3] of String = ('Call', 'CXXMemberCall', 'CXXOperatorCall', 'UserDefinedLiteral');
  // Computed where they stand, whenever the statement around them runs.
  Plain: array[0..43] of String = ('Compound', 'Return', 'If', 'For', 'While', 'Do', 'Switch', 'Case', 'Default', 'Decl', 'Label',
    'CXXForRange', 'CXXTry', 'CXXCatch', 'Attributed', 'Stmt', 'Var', 'MemberInitializer', 'BinaryOperator', 'CompoundAssignOperator',
    'UnaryOperator', 'ConditionalOperator', 'BinaryConditionalOperator', 'Paren', 'ImplicitCast', 'CStyleCast', 'CXXStaticCast',
    'CXXReinterpretCast', 'CXXConstCast', 'CXXDynamicCast', 'CXXFunctionalCast', 'Call', 'CXXMemberCall', 'CXXOperatorCall',
    'CXXConstruct', 'CXXTemporaryObject', 'MaterializeTemporary', 'CXXBindTemporary', 'ExprWithCleanups', 'InitList',
    'ArraySubscript', 'Member', 'CXXNew', 'CXXDelete');

function Kind(Node: TJSONObject): String;
begin Result := Node.Get('kind', '') end;

function Child(Node: TJSONObject; I: Integer): TJSONObject;
var A: TJSONData;
begin
  Result := nil;
  A := Node.Find('children');
  if (A is TJSONArray) and (I < A.Count) then Result := A.Items[I] as TJSONObject;
end;

function SpanOf(Node: TJSONObject; out Line, Col, EndLine, EndCol: Integer): Boolean;
var R: TJSONData;
begin
  R := Node.Find('range');
  Result := R is TJSONObject;
  if not Result then Exit;
  Line := R.FindPath('start.line').AsInteger;
  Col := R.FindPath('start.character').AsInteger;
  EndLine := R.FindPath('end.line').AsInteger;
  EndCol := R.FindPath('end.character').AsInteger;
end;

function Covers(Node: TJSONObject; Line, Col: Integer): Boolean;
var L, C, EL, EC: Integer;
begin
  Result := SpanOf(Node, L, C, EL, EC) and ((Line > L) or (Line = L) and (Col >= C)) and ((Line < EL) or (Line = EL) and (Col < EC));
end;

constructor TCallTrees.Create(Runner: TMethodRunner);
begin
  inherited Create;
  FRunner := Runner;
  TextLimit := 13000;
  FTrees := TObjectList<TJSONObject>.Create;
  FKnown := TDictionary<String, TJSONObject>.Create;
  FWhys := TDictionary<String, String>.Create;
  FTokens := TObjectDictionary<String, TDictionary<Int64, Integer>>.Create([doOwnsValues]);
end;

destructor TCallTrees.Destroy;
begin
  FKnown.Free;
  FTrees.Free;
  FWhys.Free;
  FTokens.Free;
end;

function TextSize(const Text: String; const F: TReplyItem): Integer;
var I, Line: Integer;
begin
  Result := 0;
  Line := 0;
  for I := 1 to Length(Text) do begin
    if (Line >= F.Line) and (Line <= F.EndLine) then Inc(Result);
    if Text[I] = #10 then Inc(Line);
  end;
end;

function TCallTrees.Tree(const Path: String; const F: TReplyItem; out Root: TJSONObject; out Why: String): Boolean;
var Key, Name: String; A: TAnswer; Size, L, C, EL, EC: Integer; Data: TJSONData;
begin
  Key := Format('%s:%d:%d', [LowerCase(ExpandFileName(Path)), F.Line, F.Col]);
  if FKnown.TryGetValue(Key, Root) then begin Why := ''; Exit(True) end;
  Result := False;
  Root := nil;
  if FWhys.TryGetValue(Key, Why) then Exit;
  Why := 'no tree, clangd answers only for open files';
  Size := TextSize(FRunner.TextOf(Path), F);
  if FRunner.IsOpen(Path) then
    if Size > TextLimit then Why := Format('no tree, the function has %d bytes and %d are the limit', [Size, TextLimit])
    else begin
      A := FRunner.Ask(TreeMethod, Format('{%s,"range":{"start":{"line":%d,"character":%d},"end":{"line":%d,"character":%d}}}',
        [Copy(DocumentParams(Path), 2, Length(DocumentParams(Path)) - 2), F.Line, F.Col, F.EndLine, F.EndCol]), Path);
      Why := 'no tree: ' + Trim(OutcomeText[A.Outcome] + ' ' + A.Error);
      if (A.Outcome = goAnswered) and (Length(A.Items) = 1) then begin
        Data := GetJSON(A.Items[0], True);
        if Data is TJSONObject then begin
          FTrees.Add(TJSONObject(Data));
          Name := F.Name;
          Why := 'the tree is of something else';
          // The whole function, or the template around it.
          if SpanOf(TJSONObject(Data), L, C, EL, EC) and (L <= F.Line) and (EL >= F.EndLine) and
             (MatchStr(Kind(TJSONObject(Data)), ['Function', 'FunctionTemplate', 'CXXMethod', 'CXXConstructor', 'CXXDestructor', 'CXXConversion']) or
              (F.Kind in ClassKinds) and MatchStr(Kind(TJSONObject(Data)), ['CXXRecord', 'ClassTemplate'])) then begin
            Inc(Bytes, Length(A.Items[0]));
            Root := TJSONObject(Data);
            FKnown.Add(Key, Root);
            Why := '';
            Exit(True);
          end;
        end else Data.Free;
      end;
    end;
  FWhys.Add(Key, Why);
end;

// By the colours that clangd gives to the names, which know more than the tree.
function TCallTrees.MayBeVirtual(const At: TPlace; out Why: String): Boolean;
var Key: String; A: TAnswer; List: TDictionary<Int64, Integer>; Data: TJSONObject; D: TJSONArray; I, Line, Col, Modifiers: Integer;
begin
  Result := True;
  Key := LowerCase(ExpandFileName(At.Path));
  if not FTokens.TryGetValue(Key, List) then begin
    A := FRunner.Ask(TokensMethod, DocumentParams(At.Path), At.Path);
    Why := 'no tokens: ' + Trim(OutcomeText[A.Outcome] + ' ' + A.Error);
    if (A.Outcome <> goAnswered) or (Length(A.Items) <> 1) then Exit;
    Data := GetJSON(A.Items[0], True) as TJSONObject;
    try
      Why := 'no tokens in the reply';
      if not (Data.Find('data') is TJSONArray) then Exit;
      Inc(Bytes, Length(A.Items[0]));
      List := TDictionary<Int64, Integer>.Create;
      FTokens.Add(Key, List);
      D := Data.Arrays['data'];
      Line := 0;
      Col := 0;
      for I := 0 to D.Count div 5 - 1 do begin
        if D.Integers[5 * I] <> 0 then Col := 0;
        Inc(Line, D.Integers[5 * I]);
        Inc(Col, D.Integers[5 * I + 1]);
        List.AddOrSetValue(Int64(Line) shl 32 or Col, D.Integers[5 * I + 4]);
      end;
    finally Data.Free end;
  end;
  Why := 'nothing says whether the method is virtual';
  if not List.TryGetValue(Int64(At.Line) shl 32 or At.Col, Modifiers) then Exit;
  Why := 'a virtual method, so the object decides';
  Result := Modifiers and VirtualToken <> 0;
  if not Result then Why := '';
end;

// Whether the last node of the path is what a call calls, and the call is computed
// whenever the function gets there. Method: also needs to know what is not virtual.
function Called(Path: TNodePath; out Method: Boolean; out Why: String): Boolean;
var I, K, L, C, EL, EC, PL, PC, PEL, PEC, Base: Integer; Node: TJSONObject;
begin
  Result := False;
  I := Path.Count - 1;
  Method := Kind(Path[I]) = 'Member';
  Why := 'never computed';
  if ContainsStr(Path[I].Get('arcana', ''), 'non_odr_use_unevaluated') then Exit;
  Base := 0;
  if Kind(Path[0]) = 'FunctionTemplate' then Base := 1;
  while (I > Base + 1) and ((Kind(Path[I - 1]) = 'Paren') or
     (Kind(Path[I - 1]) = 'ImplicitCast') and (Path[I - 1].Get('detail', '') = 'FunctionToPointerDecay') or
     (Kind(Path[I - 1]) = 'UnaryOperator') and MatchStr(Path[I - 1].Get('detail', ''), ['&', '*'])) do Dec(I);
  Dec(I);
  Why := 'no call around it';
  if I <= Base then Exit;
  if not MatchStr(Kind(Path[I]), Callables) or (Child(Path[I], 0) <> Path[I + 1]) then begin
    Why := 'a value, in ' + Kind(Path[I]);
    Exit;
  end;
  for K := I downto Base + 1 do begin
    Node := Path[K];
    Why := 'not surely computed, in ' + Kind(Node);
    if not MatchStr(Kind(Node), Plain) then Exit;
    if (Kind(Node) = 'Var') and ContainsStr(Node.Get('arcana', ''), ' constexpr') then Exit;
    // The compiler settles such a condition and may drop a branch.
    if Kind(Node) = 'If' then
      for L := 0 to 2 do
        if (Child(Node, L) <> nil) and (Kind(Child(Node, L)) = 'Constant') then Exit;
    if (Kind(Node) = 'If') and ContainsStr(Node.Get('arcana', ''), 'consteval') then Exit;
    // An included piece has the lines of its own file.
    Why := 'the place is in another file';
    if SpanOf(Node, L, C, EL, EC) and SpanOf(Path[K - 1], PL, PC, PEL, PEC) and
       ((L < PL) or (L = PL) and (C < PC) or (EL > PEL) or (EL = PEL) and (EC > PEC)) then Exit;
  end;
  Why := 'in the head of the function';
  if not MatchStr(Kind(Path[Base + 1]), ['Compound', 'MemberInitializer', 'CXXTry']) then Exit;
  Why := '';
  Result := True;
end;

function TCallTrees.IsCall(const F: TReplyItem; const Site: TPlace; const Name: String; out Found: TInTree; out Why: String): Boolean;
var Root, Named: TJSONObject; Path: TNodePath; Hits: Integer; Bad: String; Virtuals: Boolean;

  procedure Walk(Node: TJSONObject);
  var I, L, C, EL, EC: Integer; Method: Boolean; Reason: String;
  begin
    Path.Add(Node);
    if MatchStr(Kind(Node), ['DeclRef', 'Member']) and (Node.Get('detail', '') = Name) and Covers(Node, Site.Line, Site.Col) and
       SpanOf(Node, L, C, EL, EC) then begin
      Inc(Hits);
      if not Called(Path, Method, Reason) then Bad := Reason
      else if ContainsStr(Node.Get('arcana', ''), ' CXXMethod 0x') and StartsStr('operator', Name) then
        Bad := 'an operator of a class may be virtual'
      else if Method then begin
        // geo::Shape::run() takes that one, virtual or not.
        Named := Child(Node, 0);
        if (Named = nil) or (Named.Get('role', '') <> 'specifier') then Virtuals := True;
      end;
    end;
    I := 0;
    while Child(Node, I) <> nil do begin Walk(Child(Node, I)); Inc(I) end;
    Path.Delete(Path.Count - 1);
  end;

begin
  Result := False;
  Found := itNoTree;
  if not Tree(Site.Path, F, Root, Why) then Exit;
  Found := itAbsent;
  Path := TNodePath.Create;
  try
    Hits := 0;
    Bad := '';
    Virtuals := False;
    Walk(Root);
  finally Path.Free end;
  Why := 'the tree has no such name there';
  if Hits = 0 then Exit;
  Found := itNamed;
  // A macro can use its argument twice. Then both must be calls.
  Why := Bad;
  if Bad <> '' then Exit;
  Result := not Virtuals or not MayBeVirtual(Site, Why);
end;

procedure TCallTrees.Explain(const F, Around: TReplyItem; const Path: String; const Sites: TArray<TPlace>; D: TDiscovery);
var Root: TJSONObject; Why, Where: String; I, L, C, EL, EC: Integer; Lines: TStringList; Callees: TList<TJSONObject>;

  // Of t->run the place of run. Read from the text, but only to say where the gap is.
  procedure NameStart(var Line, Col: Integer; EndLine, EndCol: Integer);
  var S: UnicodeString; I: Integer;
  begin
    if EndLine >= Lines.Count then Exit;
    S := UTF8Decode(Lines[EndLine]);
    I := EndCol;
    while (I > 0) and (I <= Length(S)) and (Ord(S[I]) < 128) and (AnsiChar(Ord(S[I])) in ['A'..'Z', 'a'..'z', '0'..'9', '_']) do Dec(I);
    if I < EndCol then begin Line := EndLine; Col := I end;
  end;

  // The first bracket after the end, spaces and lines between them left out.
  procedure Bracket(var Line, Col: Integer; EndLine, EndCol: Integer);
  var S: String;
  begin
    while EndLine < Lines.Count do begin
      S := UTF8Encode(Copy(UTF8Decode(Lines[EndLine]), EndCol + 1, MaxInt));
      if Trim(S) <> '' then begin
        Line := EndLine;
        Col := EndCol + Length(S) - Length(TrimLeft(S));
        Exit;
      end;
      Inc(EndLine);
      EndCol := 0;
    end;
  end;

  procedure Say(Line, Col: Integer; const What: String);
  begin D.Gap(gpNotReported, Path, Format('%d:%d %s%s', [Line, Col, Where, What])) end;

  function IsFunction(Node: TJSONObject): Boolean;
  begin
    Result := MatchStr(Kind(Node), ['DeclRef', 'Member']) and (ContainsStr(Node.Get('arcana', ''), ' Function 0x') or
      ContainsStr(Node.Get('arcana', ''), ' CXXMethod 0x') or ContainsStr(Node.Get('arcana', ''), '<bound member function type>'));
  end;

  // The name itself was reported. A site in what is before it, as in f().g(), or in
  // its template arguments is another one.
  function Reported(Node: TJSONObject): Boolean;
  var Site: TPlace; I: Integer; Inner: Boolean;
  begin
    for Site in Sites do begin
      if not Covers(Node, Site.Line, Site.Col) then Continue;
      Inner := False;
      I := 0;
      while Child(Node, I) <> nil do begin Inner := Inner or Covers(Child(Node, I), Site.Line, Site.Col); Inc(I) end;
      if not Inner then Exit(True);
    end;
    Result := False;
  end;

  function ReportedAt(Line, Col: Integer): Boolean;
  var Site: TPlace;
  begin
    for Site in Sites do if (Site.Line = Line) and (Site.Col = Col) then Exit(True);
    Result := False;
  end;

  // geo::Point(1) is reported at geo. Whoever looks at Point has to learn that.
  procedure Qualified(Line, Col: Integer);
  var S: UnicodeString; I, Last: Integer;
  begin
    if Line >= Lines.Count then Exit;
    S := UTF8Decode(Lines[Line]);
    I := Col + 1;
    Last := I;
    while (I <= Length(S)) and (Ord(S[I]) < 128) and (AnsiChar(Ord(S[I])) in ['A'..'Z', 'a'..'z', '0'..'9', '_', ':']) do begin
      if S[I] = ':' then Last := I + 1;
      Inc(I);
    end;
    if Last > Col + 1 then Say(Line, Last - 1, Format('is reported at %d:%d, where the qualified name starts', [Line, Col]));
  end;

  procedure Walk(Node, Parent: TJSONObject; Nested: Boolean);
  var I, NL, NC, NEL, NEC: Integer; Callee: TJSONObject; What: String;
  begin
    // The lines of an included file say nothing about this one.
    if (Parent <> nil) and SpanOf(Node, NL, NC, NEL, NEC) and not Covers(Root, NL, NC) then begin
      D.Gap(gpNotReported, Path, Format('code of another file is part of %s', [F.Name]));
      Exit;
    end;
    if (Parent <> nil) and MatchStr(Kind(Node), ['CXXRecord', 'CXXMethod', 'Lambda']) then Nested := True;
    if MatchStr(Kind(Node), Callables) and SpanOf(Node, NL, NC, NEL, NEC) then begin
      Callee := Child(Node, 0);
      while (Callee <> nil) and MatchStr(Kind(Callee), ['Paren', 'ImplicitCast', 'UnaryOperator', 'CStyleCast']) and (Child(Callee, 0) <> nil) do
        Callee := Child(Callee, 0);
      // Of an object that is called, the object. The operator is only the bracket.
      if (Callee <> nil) and (Callee.Get('detail', '') = 'operator()') and (Child(Node, 1) <> nil) then begin
        Callees.Add(Callee);
        Callee := Child(Node, 1);
        while (Kind(Callee) = 'ImplicitCast') and (Child(Callee, 0) <> nil) do Callee := Child(Callee, 0);
      end;
      if Callee = nil then Callee := Node;
      Callees.Add(Callee);
      if SpanOf(Callee, NL, NC, NEL, NEC) then begin
        What := '';
        if MatchStr(Kind(Callee), ['UnresolvedLookup', 'CXXDependentScopeMember', 'UnresolvedMember']) then What := 'depends on a type'
        // An entry of a table, a returned pointer, a choice: a site inside of it is
        // not that of this call.
        else if not IsFunction(Callee) then What := 'through a value'
        else if Reported(Callee) then
        else if Nested then What := 'in a nested function'
        else What := 'a call that is not in the reply';
        // Of a choice or a table the start, not the last name in it. Of pick()(1) the
        // second bracket, because pick() is a call of its own.
        if MatchStr(Kind(Callee), ['DeclRef', 'Member', 'UnresolvedLookup', 'CXXDependentScopeMember', 'UnresolvedMember']) or
           MatchStr(Callee.Get('detail', ''), ['.*', '->*']) then NameStart(NL, NC, NEL, NEC)
        else if MatchStr(Kind(Callee), Callables) then Bracket(NL, NC, NEL, NEC);
        if What <> '' then Say(NL, NC, What);
      end;
    end
    else if IsFunction(Node) and (Callees.IndexOf(Node) < 0) and SpanOf(Node, NL, NC, NEL, NEC) and not Reported(Node) then begin
      NameStart(NL, NC, NEL, NEC);
      Say(NL, NC, 'names a function');
    end
    else if MatchStr(Kind(Node), ['CXXConstruct', 'CXXTemporaryObject', 'CXXUnresolvedConstruct']) and SpanOf(Node, NL, NC, NEL, NEC) then
      if ReportedAt(NL, NC) then Qualified(NL, NC) else Say(NL, NC, 'a constructor of ' + Node.Get('detail', '?'));
    I := 0;
    while Child(Node, I) <> nil do begin Walk(Child(Node, I), Node, Nested); Inc(I) end;
  end;

begin
  if not Tree(Path, F, Root, Why) then begin D.Gap(gpNotReported, Path, 'not checked, ' + Why); Exit end;
  Lines := TStringList.Create;
  Callees := TList<TJSONObject>.Create;
  try
    Lines.Text := FRunner.TextOf(Path);
    Where := '';
    if SpanOf(Root, L, C, EL, EC) then Walk(Root, nil, False);
    if Kind(Root) <> 'CXXConstructor' then Exit;
    if Around.Name = '' then begin
      D.Gap(gpNotReported, Path, 'default values of members not read, the class is not in this file');
      Exit;
    end;
    if not Tree(Path, Around, Root, Why) then begin
      D.Gap(gpNotReported, Path, 'default values of members not read, ' + Why);
      Exit;
    end;
    Where := 'in the default value of a member, unless the constructor sets it: ';
    if Kind(Root) = 'ClassTemplate' then
      for I := 0 to 99 do if (Child(Root, I) <> nil) and (Kind(Child(Root, I)) = 'CXXRecord') then begin Root := Child(Root, I); Break end;
    I := 0;
    while Child(Root, I) <> nil do begin
      if Kind(Child(Root, I)) = 'Field' then Walk(Child(Root, I), Root, False);
      Inc(I);
    end;
  finally Lines.Free; Callees.Free end;
end;

end.
