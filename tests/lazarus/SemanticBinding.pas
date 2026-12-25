// SPDX-License-Identifier: GPL-2.0-or-later
// Harness only. Whether a Python name can only stand for one function. Pyright
// follows the last definition with a type, so it does not say that a name was bound
// anew, or that an import sits in a try or behind a condition. This unit goes the
// way of the name from file to file. At each step the server's highlights must show
// a single binding, and its definition must lead to the next file. The text is read
// only to find a reason against it, or the place to ask next.
unit SemanticBinding;

{$mode delphi}{$H+}

interface

uses SysUtils, Classes, Types, Generics.Collections, IsolationMethods;

type
  // One file without its strings and comments.
  TPythonText = class
  private
    FCode, FRaw: TArray<UnicodeString>;
    FInside: TArray<Boolean>; // the line starts inside of brackets or of a string
    function LastWord(const S: UnicodeString): UnicodeString;
    function Start(Line: Integer): Integer; // of the statement
  public
    constructor Create(const Text: String);
    function NameAt(Line, Col: Integer): UnicodeString; // '' in strings and comments
    function Left(Line, Col: Integer): UnicodeString; // the line up to there, without spaces at the end
    function Right(Line, Col: Integer): UnicodeString;
    function Before(Line, Col: Integer): UnicodeString; // the statement up to there
    function Scope(Line: Integer): Integer; // the line of the def or class around it, or -1
    function Places(const Name: UnicodeString): TArray<TPoint>; // Y is the line
    function MayBind(Line, Col: Integer): Boolean;
    function Patched(const Name: UnicodeString): Boolean; // x.name = ..., setattr(x, 'name', ...)
    function HasStar: Boolean;
    function Decorated(Line: Integer): Boolean; // by more than staticmethod and classmethod
    // A def between the two lines that Items, the outline, does not have.
    function HiddenDef(First, Last: Integer; const Items: TReplyItems): Boolean;
    // A lambda and an annotation look like calls and need not run.
    function Postponed(Line, Col: Integer): String;
    function Lines: Integer;
  end;

  TBinding = class
  private
    FRunner: TMethodRunner;
    FVia: String;
    FTexts: TObjectDictionary<String, TPythonText>;
    FPatched: TDictionary<String, String>;
    function Highlights(const At: TPlace; out Items: TReplyItems; out Why: String): Boolean;
    function Unpatched(const Name: UnicodeString; out Why: String): Boolean;
    function OneDefinition(const Target: TPlace; const Items: TReplyItems; out Why: String): Boolean;
    function Follow(At: TPlace; const Target: TPlace; out Why: String): Boolean;
    function ModuleAt(const At: TPlace; out Path: String; out Why: String): Boolean;
  public
    Sources: TArray<String>;
    constructor Create(Runner: TMethodRunner; const Via: String);
    destructor Destroy; override;
    function TextOf(const Path: String): TPythonText;
    // The name at Site stands for Target and nothing else. Loose: only an object
    // at run time says which method it is.
    function Settled(const Site, Target: TPlace; out Loose: Boolean; out Why: String): Boolean;
    // For a settled place that the server reports as a call.
    function IsCall(const Site, Target: TPlace; Loose: Boolean; out Why: String): Boolean;
    // How many places with a name before a bracket are at none of the sites.
    procedure Explain(const F: TReplyItem; const Path: String; const Sites: TArray<TPlace>; D: TDiscovery);
  end;

implementation

uses StrUtils, SpiderBroker, CandidateScan;

const
  Letters = ['A'..'Z', 'a'..'z', '0'..'9', '_'];
  InString = WideChar(#1);

function IsLetter(C: WideChar): Boolean;
begin Result := (Ord(C) > 127) or (AnsiChar(C) in Letters) end;

function Among(const Word: UnicodeString; const Words: array of String): Boolean;
begin Result := MatchStr(UTF8Encode(Word), Words) end;

{ The text }

constructor TPythonText.Create(const Text: String);
var Whole, Code: UnicodeString; I, K, N, Depth: Integer; Quote: WideChar; C: AnsiChar; Long: Boolean; Starts: TList<Boolean>;

  procedure Split(const S: UnicodeString; out Into: TArray<UnicodeString>);
  var A, B, Count: Integer;
  begin
    Count := 0;
    A := 1;
    for B := 1 to Length(S) + 1 do
      if (B > Length(S)) or (S[B] = #10) then begin
        SetLength(Into, Count + 1);
        Into[Count] := TrimRight(Copy(S, A, B - A));
        Inc(Count);
        A := B + 1;
      end;
  end;

begin
  inherited Create;
  Whole := UTF8Decode(Text);
  Code := Whole;
  Starts := TList<Boolean>.Create;
  try
    Starts.Add(False);
    N := Length(Whole);
    Depth := 0;
    I := 1;
    while I <= N do begin
      C := 'a';
      if Ord(Whole[I]) < 128 then C := AnsiChar(Ord(Whole[I]));
      case C of
        '#': while (I <= N) and (Whole[I] <> #10) do begin Code[I] := ' '; Inc(I) end;
        '(', '[', '{': begin Inc(Depth); Inc(I) end;
        ')', ']', '}': begin Dec(Depth); Inc(I) end;
        #10: begin Long := (Depth > 0) or (I > 1) and (Whole[I - 1] = '\'); Starts.Add(Long); Inc(I) end;
        '"', '''': begin
          Quote := Whole[I];
          Long := (I + 2 <= N) and (Whole[I + 1] = Quote) and (Whole[I + 2] = Quote);
          K := 1 + 2 * Ord(Long);
          while K > 0 do begin Code[I] := InString; Inc(I); Dec(K) end;
          while I <= N do begin
            if Whole[I] = #10 then begin
              if not Long and (Whole[I - 1] <> '\') then Break;
              Starts.Add(True);
              Inc(I);
              Continue;
            end;
            Code[I] := InString;
            if (Whole[I] = '\') and (I < N) and (Whole[I + 1] <> #10) then begin Code[I + 1] := InString; Inc(I, 2); Continue end;
            if (Whole[I] = Quote) and (not Long or (I + 2 <= N) and (Whole[I + 1] = Quote) and (Whole[I + 2] = Quote)) then begin
              if Long then begin Code[I + 1] := InString; Code[I + 2] := InString; Inc(I, 2) end;
              Inc(I);
              Break;
            end;
            Inc(I);
          end;
        end;
      else Inc(I) end;
    end;
    Split(Whole, FRaw);
    Split(Code, FCode);
    SetLength(FInside, Length(FCode));
    for I := 0 to High(FInside) do FInside[I] := (I < Starts.Count) and Starts[I];
  finally Starts.Free end;
end;

function TPythonText.Lines: Integer;
begin Result := Length(FCode) end;

function TPythonText.NameAt(Line, Col: Integer): UnicodeString;
var I: Integer; S: UnicodeString;
begin
  Result := '';
  if (Line < 0) or (Line >= Length(FCode)) then Exit;
  S := FCode[Line];
  I := Col + 1;
  if (I < 1) or (I > 1) and (I <= Length(S)) and IsLetter(S[I - 1]) then Exit;
  while (I <= Length(S)) and IsLetter(S[I]) do Inc(I);
  Result := Copy(S, Col + 1, I - Col - 1);
end;

function TPythonText.Left(Line, Col: Integer): UnicodeString;
begin Result := TrimRight(Copy(FCode[Line], 1, Col)) end;

function TPythonText.Right(Line, Col: Integer): UnicodeString;
begin Result := TrimLeft(Copy(FCode[Line], Col + 1 + Length(NameAt(Line, Col)), MaxInt)) end;

function TPythonText.LastWord(const S: UnicodeString): UnicodeString;
var I: Integer;
begin
  I := Length(S);
  while (I > 0) and IsLetter(S[I]) do Dec(I);
  Result := Copy(S, I + 1, MaxInt);
end;

function TPythonText.Start(Line: Integer): Integer;
begin
  Result := Line;
  while (Result > 0) and FInside[Result] do Dec(Result);
end;

function TPythonText.Before(Line, Col: Integer): UnicodeString;
var I: Integer;
begin
  Result := '';
  for I := Start(Line) to Line - 1 do Result := Result + FCode[I] + ' ';
  Result := Trim(Result + Copy(FCode[Line], 1, Col));
end;

function Indent(const S: UnicodeString): Integer;
begin Result := Length(S) - Length(TrimLeft(S)) end;

function HeadOf(const S: UnicodeString): Boolean;
var T: UnicodeString;
begin
  T := TrimLeft(S);
  Result := (Pos('def ', T) = 1) or (Pos('class ', T) = 1) or (Pos('async ', T) = 1) and (Pos('def ', TrimLeft(Copy(T, 7, MaxInt))) = 1);
end;

function TPythonText.Scope(Line: Integer): Integer;
var Least: Integer;
begin
  Result := Start(Line);
  Least := Indent(FCode[Result]);
  Dec(Result);
  while (Result >= 0) and (Least > 0) do begin
    if not FInside[Result] and (FCode[Result] <> '') and (Indent(FCode[Result]) < Least) then begin
      Least := Indent(FCode[Result]);
      if HeadOf(FCode[Result]) then Exit;
    end;
    Dec(Result);
  end;
  Result := -1;
end;

function TPythonText.Places(const Name: UnicodeString): TArray<TPoint>;
var L, C, N: Integer;
begin
  Result := nil;
  N := 0;
  if Name = '' then Exit;
  for L := 0 to High(FCode) do begin
    C := Pos(Name, FCode[L]);
    while C > 0 do begin
      if NameAt(L, C - 1) = Name then begin
        SetLength(Result, N + 1);
        Result[N] := Point(C - 1, L);
        Inc(N);
      end;
      C := PosEx(Name, FCode[L], C + 1);
    end;
  end;
end;

function Assigns(const After: UnicodeString): Boolean;
begin Result := (Copy(After, 1, 1) = '=') and (Copy(After, 1, 2) <> '==') or (Copy(After, 1, 2) = ':=') end;

// An assignment further on in the line, where the place can be one of several targets.
function InTargets(const Whole, After: UnicodeString): Boolean;
var I: Integer;
begin
  Result := False;
  if (Pos('=', Whole) > 0) or not (Copy(After, 1, 1) = ',') and not (Copy(After, 1, 1) = ')') and not (Copy(After, 1, 1) = ']') then Exit;
  for I := 1 to Length(After) do
    if (After[I] = '=') and ((I = Length(After)) or (After[I + 1] <> '=')) and ((I = 1) or not (AnsiChar(After[I - 1]) in ['=', '!', '<', '>'])) then Exit(True);
end;

function TPythonText.MayBind(Line, Col: Integer): Boolean;
var Whole, Front, After, First: UnicodeString;
begin
  Whole := Before(Line, Col);
  Front := Left(Line, Col);
  After := Right(Line, Col);
  First := LastWord(Copy(Whole + ' ', 1, Pos(' ', Whole + ' ') - 1));
  // Neither the module nor the old name in: from module import old as new
  if (First = 'from') and (Pos(' import', Whole) = 0) or Among(First, ['from', 'import']) and (Pos('as ', After) = 1) then Exit(False);
  Result := Assigns(After) or InTargets(Whole, After) or
    Among(LastWord(Front), ['def', 'class', 'as', 'global', 'nonlocal', 'del', 'import', 'for', 'case']) or
    Among(First, ['import', 'from', 'global', 'nonlocal', 'del', 'case']) or
    (Pos('for ', Whole) > 0) and (Pos(' in ', Whole) = 0) or (Whole = '') and (Copy(After, 1, 1) = ':');
end;

function TPythonText.Patched(const Name: UnicodeString): Boolean;
var P: TPoint; L, C, I: Integer; S: UnicodeString;
begin
  Result := True;
  for P in Places(Name) do begin
    S := Left(P.Y, P.X);
    if (S <> '') and (S[Length(S)] = '.') and MayBind(P.Y, P.X) and (Pos('import', Before(P.Y, P.X)) = 0) then Exit;
  end;
  for L := 0 to High(FRaw) do begin
    C := Pos(Name, FRaw[L]);
    if (C = 0) or (C > Length(FCode[L])) or (FCode[L][C] <> InString) then Continue;
    S := '';
    for I := Start(L) to L do S := S + FCode[I];
    if (Pos('setattr', S) > 0) or (Pos('patch', S) > 0) or (Pos('__dict__', S) > 0) or (Pos('globals', S) > 0) or (Pos('vars', S) > 0) then Exit;
  end;
  Result := False;
end;

function TPythonText.HasStar: Boolean;
var S: UnicodeString;
begin
  Result := True;
  for S in FCode do if (Pos('import *', S) > 0) or (Pos('import(*', S) > 0) then Exit;
  Result := False;
end;

function TPythonText.Decorated(Line: Integer): Boolean;
var S: UnicodeString;
begin
  Result := True;
  repeat
    Dec(Line);
    while (Line > 0) and FInside[Line] do Dec(Line);
    if Line < 0 then Break;
    S := Trim(FCode[Line]);
    if S = '' then Continue;
    if S[1] <> '@' then Break;
    if (S <> '@staticmethod') and (S <> '@classmethod') then Exit;
  until False;
  Result := False;
end;

function TPythonText.HiddenDef(First, Last: Integer; const Items: TReplyItems): Boolean;
var L, K, C: Integer; Name: UnicodeString; Item: TReplyItem; Known: Boolean;
begin
  Result := False;
  for L := First + 1 to Last do begin
    if FInside[L] or not HeadOf(FCode[L]) then Continue;
    C := Pos('def ', FCode[L]);
    if C = 0 then Continue; // a class has methods, which are looked at here too
    Inc(C, 3);
    while (C < Length(FCode[L])) and (FCode[L][C + 1] = ' ') do Inc(C);
    Name := NameAt(L, C);
    Known := False;
    for Item in Items do begin
      if (UTF8Decode(Item.Name) <> Name) or (Item.Line > L) or (Item.EndLine < L) then Continue;
      // Between the start of the item and this line are only its decorators.
      Known := True;
      for K := Item.Line to L - 1 do if HeadOf(FCode[K]) then Known := False;
      if Known then Break;
    end;
    if not Known then Exit(True);
  end;
end;

function TPythonText.Postponed(Line, Col: Integer): String;
var S, Part: UnicodeString; I, A, Depth: Integer; Word: Boolean;
begin
  S := Before(Line, Col);
  Result := 'in a lambda, which runs when it is called';
  for I := 1 to Length(S) do
    if (Copy(S, I, 6) = 'lambda') and ((I = 1) or not IsLetter(S[I - 1])) and ((I + 6 > Length(S)) or not IsLetter(S[I + 6])) then Exit;
  Result := 'in an annotation, which need not be computed';
  Depth := 0;
  A := 1;
  for I := 1 to Length(S) do
    case S[I] of
      '(', '[', '{': Inc(Depth);
      ')', ']', '}': Dec(Depth);
      ';': if Depth = 0 then A := I + 1;
      ':': if Depth = 0 then begin
        Part := Trim(Copy(S, A, I - A));
        Word := (Part <> '') and (Pos(' ', Part) = 0) and not Among(Part, ['else', 'try', 'finally', 'except']);
        if Word and (Pos('=', Copy(S, I + 1, MaxInt)) = 0) then Exit;
        A := I + 1;
      end;
    end;
  Result := '';
end;

{ The way of a name }

constructor TBinding.Create(Runner: TMethodRunner; const Via: String);
begin
  inherited Create;
  FRunner := Runner;
  FVia := Via;
  FTexts := TObjectDictionary<String, TPythonText>.Create([doOwnsValues]);
  FPatched := TDictionary<String, String>.Create;
end;

destructor TBinding.Destroy;
begin
  FTexts.Free;
  FPatched.Free;
end;

function TBinding.TextOf(const Path: String): TPythonText;
begin
  if FTexts.TryGetValue(LowerCase(ExpandFileName(Path)), Result) then Exit;
  Result := TPythonText.Create(FRunner.TextOf(Path));
  FTexts.Add(LowerCase(ExpandFileName(Path)), Result);
end;

function TBinding.Highlights(const At: TPlace; out Items: TReplyItems; out Why: String): Boolean;
var A: TAnswer; Item: TReplyItem;
begin
  A := FRunner.Ask(HighlightMethod, PositionParams(At), FVia);
  Why := 'highlights: ' + Trim(OutcomeText[A.Outcome] + ' ' + A.Error);
  Result := A.Outcome = goAnswered;
  if not Result then Exit;
  Items := ReadItems(A);
  // They must be about the name that was asked for.
  for Item in Items do if (Item.At.Line = At.Line) and (Item.At.Col = At.Col) then Exit;
  Why := 'highlights of something else';
  Result := False;
end;

// Text of the whole project. It can only say that the name may be bound elsewhere.
function TBinding.Unpatched(const Name: UnicodeString; out Why: String): Boolean;
var F: TScanItem;
begin
  if not FPatched.TryGetValue(UTF8Encode(Name), Why) then begin
    Why := '';
    for F in ScanAll(Sources, UTF8Encode(Name), FRunner.Unsaved, TScanLimits.Standard, FRunner) do begin
      if F.State = ssNoMatch then Continue;
      if F.State <> ssAsk then Why := ExtractFileName(F.Path) + ' was not searched: ' + ScanStateName[F.State]
      else if TextOf(F.Path).Patched(Name) then Why := 'an attribute of this name is set in ' + ExtractFileName(F.Path);
      if Why <> '' then Break;
    end;
    FPatched.Add(UTF8Encode(Name), Why);
  end;
  Result := Why = '';
end;

function Unexplained(Text: TPythonText; const Name: UnicodeString; const Items: TReplyItems; Scope: Integer): Boolean;
var P: TPoint; Item: TReplyItem; Known: Boolean; S: UnicodeString;
begin
  Result := True;
  for P in Text.Places(Name) do begin
    S := Text.Left(P.Y, P.X);
    if (S <> '') and (S[Length(S)] = '.') then Continue; // see Patched
    Known := False;
    for Item in Items do Known := Known or (Item.At.Line = P.Y) and (Item.At.Col = P.X);
    if not Known and Text.MayBind(P.Y, P.X) and (Text.Scope(P.Y) = Scope) then Exit;
  end;
  Result := False;
end;

function TBinding.OneDefinition(const Target: TPlace; const Items: TReplyItems; out Why: String): Boolean;
var Text: TPythonText; Item: TReplyItem; Defs: Integer;
begin
  Result := False;
  Text := TextOf(Target.Path);
  Defs := 0;
  for Item in Items do begin
    Why := 'bound anew at ' + PlaceOf(Target.Path, Item.At.Line, Item.At.Col).Text;
    if Item.Kind = 3 then Exit;
    if Text.MayBind(Item.At.Line, Item.At.Col) and Among(Text.LastWord(Text.Left(Item.At.Line, Item.At.Col)), ['def', 'class']) then Inc(Defs);
  end;
  Why := Format('%d definitions of this name in %s', [Defs, ExtractFileName(Target.Path)]);
  if Defs <> 1 then Exit;
  Why := 'the server does not know a binding of this name in ' + ExtractFileName(Target.Path);
  if Unexplained(Text, Text.NameAt(Target.Line, Target.Col), Items, Text.Scope(Target.Line)) then Exit;
  Why := 'a star import in ' + ExtractFileName(Target.Path);
  if (Text.Scope(Target.Line) < 0) and Text.HasStar then Exit;
  Why := '';
  Result := True;
end;

// Pyright gives the start of the file for a module.
function TBinding.ModuleAt(const At: TPlace; out Path: String; out Why: String): Boolean;
var A: TAnswer; Got: TReplyItems; First: UnicodeString;
begin
  A := FRunner.Ask(DefinitionMethod, PositionParams(At), FVia);
  Why := 'definition of the module: ' + Trim(OutcomeText[A.Outcome] + ' ' + A.Error);
  Result := False;
  if A.Outcome <> goAnswered then Exit;
  Got := ReadItems(A);
  Why := 'no single module at ' + At.Text;
  if (Length(Got) <> 1) or (Got[0].At.Line <> 0) or (Got[0].At.Col <> 0) then Exit;
  Path := Got[0].At.Path;
  if SameFileName(ExpandFileName(Path), ExpandFileName(At.Path)) then Exit;
  // A variable can also stand at the start of a file.
  First := TextOf(Path).NameAt(0, 0);
  if (First <> '') and TextOf(Path).MayBind(0, 0) and not Among(First, ['import', 'from', 'def', 'class']) then Exit;
  Result := True;
end;

function TBinding.Follow(At: TPlace; const Target: TPlace; out Why: String): Boolean;
var Items: TReplyItems; Item, Bound: TReplyItem; Text: TPythonText; Name, S: UnicodeString; Step, Writes, I: Integer; Found: Boolean; P: TPoint; Path: String;
begin
  Result := False;
  for Step := 1 to 8 do begin
    Text := TextOf(At.Path);
    Name := Text.NameAt(At.Line, At.Col);
    Why := 'no name at ' + At.Text;
    if Name = '' then Exit;
    if not Unpatched(Name, Why) or not Highlights(At, Items, Why) then Exit;
    if SameFileName(ExpandFileName(At.Path), ExpandFileName(Target.Path)) then
      for Item in Items do
        if (Item.At.Line = Target.Line) and (Item.At.Col = Target.Col) then Exit(OneDefinition(Target, Items, Why));
    // Not defined here, so one import must bring it.
    Writes := 0;
    Bound := Default(TReplyItem);
    for Item in Items do if Item.Kind = 3 then begin Inc(Writes); Bound := Item end;
    Why := Format('%d bindings of %s in %s', [Writes, Name, ExtractFileName(At.Path)]);
    if Writes <> 1 then Exit;
    Why := Format('a binding of %s in %s that the server leaves out', [Name, ExtractFileName(At.Path)]);
    if Unexplained(Text, Name, Items, Text.Scope(Bound.At.Line)) then Exit;
    Why := 'a star import in ' + ExtractFileName(At.Path);
    if Text.HasStar then Exit;
    S := Text.Before(Bound.At.Line, Bound.At.Col);
    Why := UTF8Encode(Name) + ' is a variable';
    I := Pos(' import', S);
    if (Pos('from ', S) <> 1) or (I = 0) then Exit;
    // from pack.a import first as public: go on with first in the file of a.
    if Text.LastWord(TrimRight(S)) = 'as' then begin
      S := TrimRight(S);
      SetLength(S, Length(S) - 2);
      Name := Text.LastWord(TrimRight(S));
    end;
    Dec(I);
    while (I > 0) and IsLetter(S[I]) do Dec(I);
    Why := 'an import from the package itself';
    if I + 1 >= Pos(' import', S) then Exit;
    // The statement starts in its line after the indentation.
    if not ModuleAt(PlaceOf(At.Path, Text.Start(Bound.At.Line), I + Indent(Text.FCode[Text.Start(Bound.At.Line)])), Path, Why) then Exit;
    Found := False;
    if SameFileName(ExpandFileName(Path), ExpandFileName(Target.Path)) and (TextOf(Path).NameAt(Target.Line, Target.Col) = Name) then begin
      At := Target;
      Found := True;
    end else
      for P in TextOf(Path).Places(Name) do
        if not Found and TextOf(Path).MayBind(P.Y, P.X) and (TextOf(Path).Scope(P.Y) < 0) then begin
          At := PlaceOf(Path, P.Y, P.X);
          Found := True;
        end;
    Why := Format('%s does not bind %s by name', [ExtractFileName(Path), Name]);
    if not Found then Exit;
  end;
  Why := 'too many imports in a row';
end;

function TBinding.Settled(const Site, Target: TPlace; out Loose: Boolean; out Why: String): Boolean;
var Text: TPythonText; S, Name: UnicodeString; Q, At: TPlace; Path: String; A: TAnswer; Got, Items: TReplyItems; P: TPoint; Item: TReplyItem; Found: Boolean;
begin
  Result := False;
  Loose := False;
  Text := TextOf(Site.Path);
  Name := Text.NameAt(Site.Line, Site.Col);
  Why := 'no name at the place';
  if Name = '' then Exit;
  S := Text.Left(Site.Line, Site.Col);
  if (S = '') or (S[Length(S)] <> '.') then Exit(Follow(Site, Target, Why));

  // An attribute. Of a module or a class it can be followed.
  if not Unpatched(Name, Why) then Exit;
  SetLength(S, Length(S) - 1);
  Q := PlaceOf(Site.Path, Site.Line, Length(S) - Length(Text.LastWord(S)));
  if Text.NameAt(Q.Line, Q.Col) <> '' then begin
    S := Text.Left(Q.Line, Q.Col);
    if (S <> '') and (S[Length(S)] = '.') then begin Why := 'an attribute of an attribute'; Exit end;
    if ModuleAt(Q, Path, Why) then begin
      if not Highlights(Q, Items, Why) then Exit;
      Found := False;
      for Item in Items do begin
        Why := Text.NameAt(Q.Line, Q.Col) + ' is no import only';
        if (Item.Kind = 3) and (Pos('import', Text.Before(Item.At.Line, Item.At.Col)) = 0) then Exit;
        if (Pos('import', Text.Before(Item.At.Line, Item.At.Col)) > 0) and Found and (Item.Kind = 3) then Exit;
        Found := Found or (Item.Kind = 3);
      end;
      if Unexplained(Text, Text.NameAt(Q.Line, Q.Col), Items, -1) then Exit;
      At := Target;
      if not SameFileName(ExpandFileName(Path), ExpandFileName(Target.Path)) or (TextOf(Path).NameAt(Target.Line, Target.Col) <> Name) then begin
        Found := False;
        for P in TextOf(Path).Places(Name) do
          if not Found and TextOf(Path).MayBind(P.Y, P.X) and (TextOf(Path).Scope(P.Y) < 0) then begin At := PlaceOf(Path, P.Y, P.X); Found := True end;
        Why := Format('%s does not bind %s by name', [ExtractFileName(Path), Name]);
        if not Found then Exit;
      end;
      Exit(Follow(At, Target, Why));
    end;
    // A class by its own name gives just its method, or one that it inherits.
    A := FRunner.Ask(DefinitionMethod, PositionParams(Q), FVia);
    Why := 'definition: ' + Trim(OutcomeText[A.Outcome] + ' ' + A.Error);
    if not A.Ok then Exit;
    Got := ReadItems(A);
    Loose := not ((Length(Got) = 1) and (TextOf(Got[0].At.Path).LastWord(TextOf(Got[0].At.Path).Left(Got[0].At.Line, Got[0].At.Col)) = 'class') and
      Follow(Q, Got[0].At, Why));
  end else Loose := True;
  if not Highlights(Target, Items, Why) then Exit;
  Result := OneDefinition(Target, Items, Why);
end;

function TBinding.IsCall(const Site, Target: TPlace; Loose: Boolean; out Why: String): Boolean;
var Text: TPythonText; After: UnicodeString;
begin
  Result := False;
  Why := 'a method, so the object decides';
  if Loose then Exit;
  Why := 'the target is decorated';
  if TextOf(Target.Path).Decorated(Target.Line) then Exit;
  Text := TextOf(Site.Path);
  After := Text.Right(Site.Line, Site.Col);
  while Copy(After, 1, 1) = ')' do After := TrimLeft(Copy(After, 2, MaxInt));
  Why := 'no bracket after the name';
  if Copy(After, 1, 1) <> '(' then Exit;
  Why := Text.Postponed(Site.Line, Site.Col);
  Result := Why = '';
end;

procedure TBinding.Explain(const F: TReplyItem; const Path: String; const Sites: TArray<TPlace>; D: TDiscovery);
var Text: TPythonText; L, C: Integer; Name: UnicodeString; Site: TPlace; Known: Boolean;
begin
  Text := TextOf(Path);
  for L := F.Line to F.EndLine do begin
    if L >= Text.Lines then Break;
    C := 0;
    while C < Length(Text.FCode[L]) do begin
      Name := Text.NameAt(L, C);
      if Name = '' then begin Inc(C); Continue end;
      if ((Copy(Text.Right(L, C), 1, 1) = '(') or (Text.Right(L, C) = '') and (Copy(Trim(Text.FCode[L]), 1, 1) = '@')) and not Among(Name, ['def', 'class', 'if', 'elif', 'while', 'for', 'in', 'and', 'or', 'not', 'is',
         'return', 'yield', 'await', 'lambda', 'print', 'assert', 'with', 'match', 'case', 'except', 'import', 'from', 'del', 'raise', 'else', 'as']) and
         not Among(Text.LastWord(Text.Left(L, C)), ['def', 'class']) then begin
        Known := False;
        for Site in Sites do Known := Known or (Site.Line = L) and (Site.Col = C);
        if not Known then D.Gap(gpNotReported, Path, Format('%d:%d looks like a call', [L, C]));
      end;
      Inc(C, Length(Name));
    end;
  end;
end;

end.
