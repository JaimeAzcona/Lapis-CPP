// SPDX-License-Identifier: GPL-2.0-or-later
// What the text of a C, C++ or Python file has to look like before Spiderweb shows a use
// of a function as validated. The answers of the language server are compared in SpiderDiscovery. Here
// the text only ever refuses: that names look alike proves nothing.
//
// Whoever is not sure refuses. A use that is refused stays a report of the server.
unit SpiderProof;

{$mode delphi}{$H+}

interface

uses SysUtils, StrUtils, Generics.Collections;

const
  IncludeLimit = 128;
  ImportLimit = 8;
  ClassLimit = 2048;     // heads of classes and other names of types, in one file
  BaseClauseLimit = 16;  // classes of one file that are asked about by themselves
  WrittenBaseLimit = 8;  // bases of one class

type
  TImportSite = record
    First: Integer;
    Name, Statement: String;
  end;
  TIncludeSite = record
    First, Limit: Integer; // 1-based bytes, including both delimiters
    Literal: String;
    Unconditional: Boolean;
  end;
  // A class with a body, or another name for a type: what a name in a base clause can
  // stand for. Doubt: why nothing about it is validated, or ''.
  TClassHead = record
    At: Integer; // of its name
    Name, Doubt: String;
    Alias, Conditional: Boolean;
    Means: String; // of another name: the last name of what it stands for, '' if that is no plain name
    Under: String; // and the names before that one, each with a space behind it
  end;
  TWrittenBase = record
    At: Integer; // of the last name in it, 0 for none
    Name, Words: String; // Words: such as 'public virtual'
    Under: String; // the names before it, each with a space behind it
    Plain: Boolean; // only names and ::
  end;
  TBaseClause = record
    Head: TClassHead;
    Bases: TArray<TWrittenBase>;
    Skipped: Integer; // bases beyond the limit
  end;

  // Reads the text once. All places are bytes from 1.
  TCText = class
  private type
    TStretch = record First, Depth: Integer end;
    TRange = record First, Last: Integer end;
  private
    FText: String;
    FStretches: TArray<TStretch>; // where the number of open #if changes
    FAside: TArray<TRange>; // comments, texts and directives
    FAsides: Integer;
    FNames: TDictionary<String, Boolean>; // of macros that this text sets or removes
    FUnclear, FCpp, FCollectIncludes: Boolean;
    FIncludes: TArray<TIncludeSite>;
    FDirectives: Integer;
    procedure Read;
    function Conditional(At: Integer): Boolean;
    function Aside(At: Integer): Boolean;
    function AsideEnd(At: Integer): Integer; // of one that begins there, or 0
  public
    constructor Create(const Text: String; Cpp: Boolean = False; CollectIncludes: Boolean = False);
    property Includes: TArray<TIncludeSite> read FIncludes;
    property Directives: Integer read FDirectives;
    property Unclear: Boolean read FUnclear;
    destructor Destroy; override;
    function NameAt(At: Integer): String;
    // What is written about classes. It says nothing about what a name means. Skipped:
    // clauses beyond the limit or without a name. Only: no other clause than that of the
    // class whose name is there.
    function BaseClauses(out Heads: TArray<TClassHead>; out Skipped: Integer; Only: Integer = 0): TArray<TBaseClause>;
    // Whether the place comes after the head of the function whose name is at NameAt.
    function InBody(const Name: String; At, Site: Integer): Boolean;
    // Why the use of Target at Site in Caller is not shown as validated, or ''.
    function Refusal(const Caller, Target: String; CallerAt, TargetAt, Site: Integer): String;
  end;

  // The same for Python. What a name stands for there can change while the program runs.
  // So the server must have marked every place of the name in this file, and none of them
  // may bind it again. What other files do to this one at run time is not looked at.
  TPyText = class
  private type
    TWord = record
      First, Size: Integer;
      Before, After: Char; // the next characters of code, #0 for none
      Line: Integer;       // the statement, by its number
      Depth: Integer;      // of brackets
    end;
    TStatement = record
      First, Colon: Integer; // Colon: the first one outside of brackets
      Word: Integer;         // the first word, if it begins with one
      Indent: Integer;       // spaces, -1: not at the beginning of a line, -2: tabs
    end;
  private
    FText: String;
    FWords: TArray<TWord>;
    FCount: Integer;
    FStatements: TArray<TStatement>;
    FUnclear: Boolean;
    FDynamic: String; // what can bind any name without writing it
    procedure Read;
    function WordAt(At: Integer): Integer;
    function Spelled(Index: Integer): String;
    function Defined(Index: Integer): Boolean; // after "def"
    function InBody(Index, Site: Integer): Boolean;
    function Decorated(Index: Integer): Boolean;
    function ClassOf(Index: Integer): Integer; // the statement, or -1 if it is no plain method
    function OwnMethod(Caller, Target, Site: Integer): Boolean;
    function SameObject(Caller: Integer): Boolean;
    function BoundBy(Index: Integer): Boolean;
    function Mangled(Target, Site: Integer): Boolean;
  public
    constructor Create(const Text: String);
    // Where the names of the functions stand that are defined between two places.
    function Imports(out Skipped: Integer): TArray<TImportSite>;
    function Functions(First, Last: Integer): TArray<Integer>;
    // Marks: where the server says that the same symbol is, in ascending order.
    function Refusal(const Caller, Target: String; CallerAt, TargetAt, Site: Integer; const Marks: TArray<Integer>): String;
  end;

implementation

const Letters = ['A'..'Z', 'a'..'z', '0'..'9', '_', '$', #128..#255];

constructor TCText.Create(const Text: String; Cpp: Boolean; CollectIncludes: Boolean);
begin
  inherited Create;
  FText := Text;
  FCpp := Cpp;
  FCollectIncludes := CollectIncludes;
  FNames := TDictionary<String, Boolean>.Create;
  Read;
end;

destructor TCText.Destroy;
begin
  FNames.Free;
  inherited;
end;

// Finds the directives, comments and texts. A backslash that joins lines anywhere but in
// a text or in the rest of a directive could hide one of them, so that is not understood.
procedure TCText.Read;
var I, Size, Depth, Start: Integer; Fresh: Boolean;

  procedure Skipped(First: Integer);
  begin
    if FAsides = Length(FAside) then SetLength(FAside, FAsides * 2 + 64);
    FAside[FAsides].First := First;
    FAside[FAsides].Last := I - 1;
    Inc(FAsides);
  end;

  // Behind a comment that begins here.
  procedure Comment;
  begin
    if FText[I + 1] = '/' then
      while (I <= Size) and (FText[I] <> #10) do begin
        if (FText[I] = '\') and (I < Size) and (FText[I + 1] <= ' ') then FUnclear := True; // it goes on in the next line
        Inc(I);
      end
    else begin
      Inc(I, 2);
      while (I < Size) and not ((FText[I] = '*') and (FText[I + 1] = '/')) do begin
        if (FText[I] = '*') and (FText[I + 1] = '\') then FUnclear := True;
        Inc(I);
      end;
      if I >= Size then FUnclear := True;
      Inc(I, 2);
    end;
  end;

  // Whether the quote at At begins a raw string of C++.
  function RawAt(At: Integer): Boolean;
  var First: Integer;
  begin
    First := At;
    while (First > 1) and (FText[First - 1] in Letters) do Dec(First);
    Result := (FText[At] = '"') and MatchStr(Copy(FText, First, At - First), ['R', 'LR', 'uR', 'UR', 'u8R']);
  end;

  // To the end of a directive, with joined lines and comments, which can have several.
  procedure Line;
  var Quote: Char;
  begin
    Quote := #0;
    while (I <= Size) and (FText[I] <> #10) do begin
      if (FText[I] = '\') and (I < Size) and (FText[I + 1] <= ' ') then begin
        Inc(I);
        if (FText[I] = #13) and (I < Size) and (FText[I + 1] = #10) then Inc(I);
        if FText[I] <> #10 then FUnclear := True;
      end else if Quote <> #0 then begin
        if FText[I] = '\' then Inc(I)
        else if FText[I] = Quote then Quote := #0
        // A single apostrophe, as in #error, or a text? Only the end tells.
        else if (FText[I] = '/') and (I < Size) and (FText[I + 1] in ['*', '/']) and (Quote = '''') then FUnclear := True;
      end else if FText[I] in ['"', ''''] then begin
        Quote := FText[I];
        if RawAt(I) then FUnclear := True;
      end
      else if (FText[I] = '/') and (I < Size) and (FText[I + 1] in ['*', '/']) then begin
        Comment;
        Continue;
      end else if (FText[I] = '/') and (I < Size) and (FText[I + 1] = '\') then FUnclear := True;
      Inc(I);
    end;
    if Quote = '"' then FUnclear := True;
  end;

  function Word: String;
  var First: Integer;
  begin
    while (I <= Size) and (FText[I] in [' ', #9]) do Inc(I);
    First := I;
    while (I <= Size) and (FText[I] in Letters) do Inc(I);
    Result := Copy(FText, First, I - First);
    if (I <= Size) and (FText[I] = '\') then FUnclear := True; // it goes on in the next line
  end;

  procedure Deeper(By: Integer);
  begin
    Inc(Depth, By);
    if Depth < 0 then FUnclear := True;
    SetLength(FStretches, Length(FStretches) + 1);
    FStretches[High(FStretches)].First := I;
    FStretches[High(FStretches)].Depth := Depth;
  end;

  // Record only ordinary, single-line header names. Count the others as gaps.
  procedure Header;
  var J, First, N: Integer; Stop: Char;
  begin
    Inc(FDirectives);
    if FDirectives > IncludeLimit then Exit;
    J := I;
    while (J <= Size) and (FText[J] in [' ', #9]) do Inc(J);
    if (J > Size) or not (FText[J] in ['"', '<']) then Exit;
    First := J;
    if FText[J] = '<' then Stop := '>' else Stop := '"';
    Inc(J);
    while (J <= Size) and (FText[J] <> Stop) do begin
      if (FText[J] < ' ') or (J - First > 512) then Exit;
      Inc(J);
    end;
    if (J > Size) or (J = First + 1) then Exit;
    N := Length(FIncludes);
    SetLength(FIncludes, N + 1);
    FIncludes[N].First := First;
    FIncludes[N].Limit := J + 1;
    FIncludes[N].Literal := Copy(FText, First, J - First + 1);
    Inc(J);
    while (J <= Size) and (FText[J] in [' ', #9]) do Inc(J);
    FIncludes[N].Unconditional := (Depth = 0) and ((J > Size) or (FText[J] in [#10, #13]));
  end;

  procedure Directive;
  var What, Name: String;
  begin
    What := Word;
    if FCollectIncludes and (What = 'include') then Header;
    if (What = 'if') or (What = 'ifdef') or (What = 'ifndef') then Deeper(1)
    else if What = 'endif' then Deeper(-1)
    else if (What = 'define') or (What = 'undef') then begin
      Name := Word;
      // Such as a comment before the name.
      if Name = '' then FUnclear := True else FNames.AddOrSetValue(Name, True);
    end else if What = '' then
      // "#" alone does nothing, anything else is not understood here.
      FUnclear := FUnclear or ((I <= Size) and not (FText[I] in [#10, #13]))
    else if not MatchStr(What, ['include', 'include_next', 'elif', 'else', 'elifdef', 'elifndef', 'error', 'warning', 'line', 'pragma']) then
      FUnclear := True;
    Line;
  end;

  procedure Quoted;
  var Quote: Char; Mark: String; K: Integer;
  begin
    if RawAt(I) then begin
      // Nothing is special up to its own end. C has none of these.
      K := I + 1;
      while (K <= Size) and (K - I <= 17) and not (FText[K] in ['(', ')', '\', ' ', #9, #10, #13]) do Inc(K);
      if not FCpp or (K > Size) or (FText[K] <> '(') then begin FUnclear := True; I := Size + 1; Exit end;
      Mark := ')' + Copy(FText, I + 1, K - I - 1) + '"';
      K := PosEx(Mark, FText, K);
      if K = 0 then begin FUnclear := True; I := Size + 1 end else I := K + Length(Mark);
      Exit;
    end;
    Quote := FText[I];
    Inc(I);
    while (I <= Size) and not (FText[I] in [Quote, #10]) do begin
      if FText[I] = '\' then begin
        if (I + 1 < Size) and (FText[I + 1] = #13) and (FText[I + 2] = #10) then Inc(I);
        Inc(I);
      end;
      Inc(I);
    end;
    // In code that is left out a single apostrophe is allowed.
    if (I > Size) or (FText[I] = #10) then FUnclear := True else Inc(I);
  end;

begin
  // Other spellings of #.
  FUnclear := (Pos('%:', FText) > 0) or (Pos(#0, FText) > 0);
  I := Pos('??', FText);
  while (I > 0) and not FUnclear do begin
    FUnclear := (I + 2 <= Length(FText)) and (FText[I + 2] in ['=', '/', '''', '(', ')', '!', '<', '>', '-']);
    I := PosEx('??', FText, I + 1);
  end;
  Size := Length(FText);
  Depth := 0;
  Fresh := True;
  I := 1;
  while I <= Size do begin
    Start := I;
    case FText[I] of
      #10: begin Fresh := True; Inc(I) end;
      ' ', #9, #11, #12, #13: Inc(I);
      '#': begin
        Inc(I);
        if Fresh then begin Directive; Skipped(Start) end;
      end;
      '/':
        // A directive may follow a comment.
        if (I < Size) and (FText[I + 1] in ['/', '*']) then begin Comment; Skipped(Start) end
        else begin Fresh := False; Inc(I) end;
      '"', '''': begin
        Fresh := False;
        Quoted;
        Skipped(Start);
      end;
      '\': begin FUnclear := True; Inc(I) end;
      '0'..'9': begin
        Fresh := False;
        // 1'000 is one number and begins no text.
        if (I = 1) or not (FText[I - 1] in Letters) then
          while (I < Size) and ((FText[I] in Letters + ['.']) or ((FText[I] = '''') and (FText[I + 1] in Letters))) do Inc(I)
        else Inc(I);
        if (I = Size) and (FText[I] in Letters) then Inc(I);
      end;
    else begin Fresh := False; Inc(I) end end;
  end;
  if Depth <> 0 then FUnclear := True;
end;

function TCText.Aside(At: Integer): Boolean;
var Low, High, Middle: Integer;
begin
  Low := 0;
  High := FAsides - 1;
  while Low <= High do begin
    Middle := (Low + High) div 2;
    if FAside[Middle].Last < At then Low := Middle + 1
    else if FAside[Middle].First > At then High := Middle - 1
    else Exit(True);
  end;
  Result := False;
end;

function TCText.Conditional(At: Integer): Boolean;
var Low, High, Middle: Integer;
begin
  Low := 0;
  High := Length(FStretches);
  // The last one that begins before the place.
  while Low < High do begin
    Middle := (Low + High) div 2;
    if FStretches[Middle].First <= At then Low := Middle + 1 else High := Middle;
  end;
  Result := (Low > 0) and (FStretches[Low - 1].Depth <> 0);
end;

function TCText.NameAt(At: Integer): String;
var Last: Integer;
begin
  Result := '';
  if (At < 1) or (At > Length(FText)) or ((At > 1) and (FText[At - 1] in Letters)) then Exit;
  Last := At;
  while (Last <= Length(FText)) and (FText[Last] in Letters) do Inc(Last);
  Result := Copy(FText, At, Last - At);
end;

function TCText.AsideEnd(At: Integer): Integer;
var K: Integer;
begin
  Result := 0;
  for K := 0 to FAsides - 1 do
    if FAside[K].First = At then Exit(FAside[K].Last) else if FAside[K].First > At then Exit;
end;

function TCText.BaseClauses(out Heads: TArray<TClassHead>; out Skipped: Integer; Only: Integer): TArray<TBaseClause>;
var
  Next, At, NextAside, Count, Clauses, Depth, TypedefDepth, LastAt, First: Integer;
  Named, Under: String;
  Kind: Char;         // #0: the end, n: a name, 0: a number, q: ::, else the character
  Tok, Last, Prior: String; // Last: the name directly before, or '', and Prior the one before that
  Fluid: Boolean;     // what a name means depends on a condition anywhere in the file
  Lost: Boolean;      // there are more classes than the limit
  I, K: Integer;
  Odd: Boolean;       // a directive or a text was passed
  Template: Boolean;  // what follows belongs to one
  Inside: TArray<Boolean>; // of each open brace, whether it is in a template
  List: TArray<TBaseClause>;
  Known: TDictionary<String, Boolean>; // the namespaces and classes of this text

  // Another name could be a macro of a header, and mean another namespace each time.
  function AllKnown(const Names: String): Boolean;
  var S: String;
  begin
    Result := True;
    for S in Names.Split([' ']) do if (S <> '') and not Known.ContainsKey(S) then Exit(False);
  end;

  procedure Step;
  var First: Integer;
  begin
    Prior := Last;
    Last := '';
    if Kind = 'n' then begin Last := Tok; LastAt := At end;
    Tok := '';
    Kind := #0;
    while Next <= Length(FText) do begin
      while (NextAside < FAsides) and (FAside[NextAside].Last < Next) do Inc(NextAside);
      if (NextAside < FAsides) and (FAside[NextAside].First <= Next) then begin
        Odd := Odd or (FText[FAside[NextAside].First] <> '/');
        Next := FAside[NextAside].Last + 1;
      end else if FText[Next] <= ' ' then Inc(Next)
      else Break;
    end;
    At := Next;
    if Next > Length(FText) then Exit;
    Kind := FText[Next];
    First := Next;
    Inc(Next);
    if Kind in ['0'..'9'] then begin
      while (Next <= Length(FText)) and ((FText[Next] in Letters + ['.']) or
        ((FText[Next] = '''') and (Next < Length(FText)) and (FText[Next + 1] in Letters))) do Inc(Next);
      Kind := '0';
    end else if Kind in Letters then begin
      while (Next <= Length(FText)) and (FText[Next] in Letters) do Inc(Next);
      Kind := 'n';
      Tok := Copy(FText, First, Next - First);
    end else if (Kind = ':') and (Next <= Length(FText)) and (FText[Next] = ':') then begin
      Inc(Next);
      Kind := 'q';
    end;
  end;

  procedure SkipRound; // behind the bracket that closes this one
  var Open: Integer;
  begin
    Open := 0;
    repeat
      if Kind in ['(', '[', '{'] then Inc(Open) else if Kind in [')', ']', '}'] then Dec(Open);
      Step;
    until (Open <= 0) or (Kind = #0);
  end;

  procedure SkipAngles; // stays at what cannot be in there
  var Open: Integer;
  begin
    Open := 0;
    repeat
      case Kind of
        '(', '[', '{': begin SkipRound; Continue end;
        '<': Inc(Open);
        '>': Dec(Open);
        ';', ')', '}': Exit;
      end;
      Step;
    until (Open <= 0) or (Kind = #0);
  end;

  function Head(const AName: String; APlace: Integer; AAlias, Special: Boolean): TClassHead;
  begin
    Result.Name := AName;
    Result.At := APlace;
    Result.Alias := AAlias;
    Result.Means := '';
    Result.Under := '';
    Result.Doubt := 'the file has too many classes';
    Result.Conditional := False;
    if Count >= ClassLimit then begin Lost := True; Exit end;
    Result.Doubt := '';
    Result.Conditional := Conditional(APlace);
    if FUnclear then Result.Doubt := 'the text is not understood well enough'
    else if Result.Conditional then Result.Doubt := 'it depends on a condition of the preprocessor'
    else if FNames.ContainsKey(AName) then Result.Doubt := 'the name is also a macro'
    else if Special or Template or ((Depth > 0) and Inside[Depth - 1]) then Result.Doubt := 'it belongs to a template'
    else if Odd then Result.Doubt := 'a directive or a text is in its head';
    if Count = Length(Heads) then SetLength(Heads, Count * 2 + 32);
    Heads[Count] := Result;
    Inc(Count);
    Known.AddOrSetValue(AName, True);
  end;

  // Behind the colon. False if this is no base clause, as with a field of some bits.
  function Written(var C: TBaseClause): Boolean;
  var B: TWrittenBase; Number: Integer;
  begin
    Number := 0;
    Result := False;
    repeat
      Step;
      B := Default(TWrittenBase);
      B.Plain := True;
      while not (Kind in [',', '{']) do
        case Kind of
          'n': begin
            if MatchStr(Tok, ['public', 'protected', 'private', 'virtual']) then begin
              if Length(B.Words) < 40 then B.Words := Trim(B.Words + ' ' + Tok);
            end
            else if MatchStr(Tok, ['class', 'struct', 'typename', 'template']) then B.Plain := False
            else begin
              if Last <> '' then B.Plain := B.Plain and MatchStr(Last, ['public', 'protected', 'private', 'virtual']);
              B.Name := Tok;
              B.At := At;
              B.Plain := B.Plain and not FNames.ContainsKey(Tok) and not Conditional(At);
            end;
            Step;
          end;
          'q': begin
            Named := '';
            if B.At > 0 then Named := B.Name;
            if Length(B.Under) > 200 then B.Plain := False else if Named <> '' then B.Under := B.Under + Named + ' ';
            Step;
          end;
          '<': begin B.Plain := False; SkipAngles end;
          '(', '[': begin B.Plain := False; SkipRound end;
          '.': begin B.Plain := False; Step end; // all bases of a pack
        else Exit end;
      if Number < WrittenBaseLimit then C.Bases := C.Bases + [B] else Inc(C.Skipped);
      Inc(Number);
    until Kind = '{';
    Result := True;
  end;

  procedure ClassHead;
  var Name: String; Place: Integer; Special, Good: Boolean; C: TBaseClause;
  begin
    Name := '';
    Place := 0;
    Special := False;
    Odd := False;
    Step;
    repeat
      case Kind of
        'n':
          if MatchStr(Tok, ['alignas', '__declspec', '__attribute__', '__attribute']) then begin
            Step;
            if Kind = '(' then SkipRound;
          end else begin
            if (Tok <> 'final') or (Name = '') then begin Name := Tok; Place := At end;
            Step;
          end;
        'q': Step;
        '[': SkipRound;
        '<': begin
          if Name = '' then Exit;
          SkipAngles;
          Special := True;
        end;
        ':', '{': begin
          C := Default(TBaseClause);
          Good := Kind = '{';
          if not Good then begin
            if not Written(C) then Exit;
            if (Only = 0) and ((Name = '') or (Clauses >= BaseClauseLimit)) then Inc(Skipped)
            else Good := (Name <> '') and ((Only = 0) or (Place = Only));
          end;
          if Name <> '' then begin
            C.Head := Head(Name, Place, False, Special);
            if Good and (C.Bases <> nil) then begin List := List + [C]; Inc(Clauses) end;
          end;
          Template := Template or Special; // for what is in its body
          Exit;
        end;
      else Exit end;
    until False;
  end;

begin
  Heads := nil;
  List := nil;
  Inside := nil;
  Skipped := 0;
  Count := 0;
  Clauses := 0;
  Depth := 0;
  TypedefDepth := -1;
  Prior := '';
  Fluid := False;
  Lost := False;
  NextAside := 0;
  Next := 1;
  At := 0;
  LastAt := 0;
  Kind := #0;
  Last := '';
  Tok := '';
  Odd := False;
  Template := False;
  Known := TDictionary<String, Boolean>.Create;
  try
  Step;
  while Kind <> #0 do
    case Kind of
      '{': begin
        if Depth = Length(Inside) then SetLength(Inside, Depth * 2 + 32);
        Inside[Depth] := Template or ((Depth > 0) and Inside[Depth - 1]);
        Inc(Depth);
        Template := False;
        Step;
      end;
      '}': begin
        if Depth > 0 then Dec(Depth);
        Step;
      end;
      ';': begin
        if (TypedefDepth = Depth) and (Last <> '') then begin
          Head(Last, LastAt, True, False);
          if not Lost then begin Heads[Count - 1].Means := Prior; Heads[Count - 1].Under := Under end;
        end;
        if TypedefDepth >= Depth then TypedefDepth := -1;
        Template := False;
        Step;
      end;
      'n':
        if Tok = 'template' then begin
          Template := True;
          Step;
          if Kind = '<' then SkipAngles;
        end else if Tok = 'enum' then begin
          Step;
          if (Tok = 'class') or (Tok = 'struct') then Step;
        end else if (Tok = 'class') or (Tok = 'struct') or (Tok = 'union') then ClassHead
        else if Tok = 'typedef' then begin
          TypedefDepth := Depth;
          Odd := False;
          Under := '';
          Step;
          // The names before :: of what it stands for, if it is only that.
          while (Kind = 'n') and not MatchStr(Tok, ['class', 'struct', 'union', 'enum', 'typename']) or (Kind = 'q') do begin
            if (Kind = 'q') and (Last <> '') and (Length(Under) <= 200) then Under := Under + Last + ' ';
            Step;
          end;
        end else if Tok = 'using' then begin
          Odd := False;
          First := At;
          Step;
          if Tok = 'namespace' then begin
            Fluid := Fluid or Conditional(First);
            while Kind in ['n', 'q'] do begin Fluid := Fluid or ((Kind = 'n') and FNames.ContainsKey(Tok)); Step end;
            Fluid := Fluid or Odd;
            Continue;
          end;
          Under := '';
          while (Kind = 'q') or ((Kind = 'n') and (Tok <> 'class') and (Tok <> 'struct')) do begin
            if (Kind = 'q') and (Last <> '') and (Length(Under) <= 200) then Under := Under + Last + ' ';
            Step;
          end;
          if not (Kind in ['=', ';', ',']) or (Last = '') then Continue;
          Head(Last, LastAt, True, False);
          Named := Last;
          if Kind = '=' then begin
            Named := '';
            Under := '';
            Step;
            // Two names side by side are more than a name.
            while (Kind = 'q') or ((Kind = 'n') and (Last = '') and not MatchStr(Tok, ['class', 'struct', 'union', 'enum', 'typename', 'decltype'])) do begin
              if Kind = 'n' then Named := Tok
              else if Length(Under) > 200 then begin Named := ''; Break end
              else if Named <> '' then Under := Under + Named + ' ';
              Step;
            end;
            if Kind <> ';' then Named := '';
          end;
          if Lost then Continue;
          Heads[Count - 1].Means := Named;
          Heads[Count - 1].Under := Under;
          if Odd and (Heads[Count - 1].Doubt = '') then Heads[Count - 1].Doubt := 'a directive or a text is in what it stands for';
        end else if Tok = 'namespace' then begin
          // Another name for one. "namespace a {" has nothing to do with it.
          Odd := False;
          First := At;
          Step;
          if Kind <> 'n' then Continue;
          Named := Tok;
          Known.AddOrSetValue(Named, True);
          Step;
          while Kind = 'q' do begin
            Step;
            if Kind = 'n' then begin Known.AddOrSetValue(Tok, True); Step end;
          end;
          if Kind <> '=' then Continue;
          Fluid := Fluid or Conditional(First) or FNames.ContainsKey(Named);
          while not (Kind in [';', '{', '}', #0]) do begin Fluid := Fluid or ((Kind = 'n') and FNames.ContainsKey(Tok)); Step end;
          Fluid := Fluid or Odd;
        end else Step;
    else Step end;
  SetLength(Heads, Count);
  for I := 0 to High(Heads) do if not AllKnown(Heads[I].Under) then Heads[I].Means := '';
  for I := 0 to High(List) do
    for K := 0 to High(List[I].Bases) do
      if not AllKnown(List[I].Bases[K].Under) then List[I].Bases[K].Plain := False;
  finally Known.Free end;
  if Fluid or Lost then begin
    for I := 0 to High(Heads) do if Heads[I].Doubt = '' then Heads[I].Doubt := IfThen(Lost, 'the file has too many classes', 'which namespace is meant depends on a condition or a macro');
    for I := 0 to High(List) do if List[I].Head.Doubt = '' then List[I].Head.Doubt := IfThen(Lost, 'the file has too many classes', 'which namespace is meant depends on a condition or a macro');
  end;
  Result := List;
end;

// Braces are also in default arguments, in values of members, and in types.
function TCText.InBody(const Name: String; At, Site: Integer): Boolean;
var I, K, Depth, Angles: Integer; Closed, Members: Boolean; Last: Char;
begin
  Result := False;
  if (At < 1) or (Name = '') or (NameAt(At) <> Name) then Exit;
  Depth := 0;
  Angles := 0; // behind the parameters, as in the type of the result
  Closed := False; // the parameters
  Members := False; // the values that a constructor gives them
  Last := #0;
  I := At + Length(Name);
  while I <= Length(FText) do begin
    if I >= Site then Exit;
    case FText[I] of
      ' ', #9..#13: begin Inc(I); Continue end;
      '(', '[': Inc(Depth);
      ')', ']': begin
        Dec(Depth);
        if Depth < 0 then Exit; // the name itself is in brackets
        if Depth = 0 then Closed := True;
      end;
      '{':
        if Depth > 0 then Inc(Depth)
        else if not Closed or (Angles > 0) then Exit
        else if not Members or (Last in [')', '}']) then Exit(True)
        else if (Last in Letters) or (Last = '>') then Inc(Depth)
        else Exit;
      '}': if Depth = 0 then Exit else Dec(Depth);
      ';': if Depth = 0 then Exit;
      '<': if Closed and (Depth = 0) then Inc(Angles);
      '>': if Closed and (Depth = 0) and (Last <> '-') then Dec(Angles);
      ':':
        if (I < Length(FText)) and (FText[I + 1] = ':') then Inc(I)
        else if Closed and (Depth = 0) then Members := True;
      '#': Exit; // not read here
      '"', '''', '/': begin
        K := AsideEnd(I);
        if K > 0 then begin
          if FText[I] <> '/' then Last := FText[I];
          I := K + 1;
          Continue;
        end;
        if FText[I] <> '/' then Exit;
      end;
      // A condition of C++ can have braces of its own.
      'r': if NameAt(I) = 'requires' then Exit;
    end;
    Last := FText[I];
    Inc(I);
  end;
end;

function TCText.Refusal(const Caller, Target: String; CallerAt, TargetAt, Site: Integer): String;
begin
  if FUnclear then Exit('the text is not understood well enough');
  if (Target = '') or (NameAt(Site) <> Target) then Exit('another name stands there, as with a macro');
  if NameAt(TargetAt) <> Target then Exit('another name stands at the target');
  if Aside(Site) or Aside(TargetAt) or Aside(CallerAt) then Exit('it is in a comment, a text or a directive');
  if FNames.ContainsKey(Target) or FNames.ContainsKey(Caller) then Exit('the name is also a macro');
  if Conditional(Site) or Conditional(TargetAt) or Conditional(CallerAt) then
    Exit('it depends on a condition of the preprocessor');
  if not InBody(Caller, CallerAt, Site) then Exit('it may be in the head of the function');
  Result := '';
end;

{ Python }

constructor TPyText.Create(const Text: String);
begin
  inherited Create;
  FText := Text;
  Read;
end;

// Finds the names in the code and where statements begin. Names in texts do not count,
// but those that an f-string computes do.
procedure TPyText.Read;
var I, Size, Line, Pending, Nesting: Integer; Last: Char; Fresh: Boolean;

  // A character of code.
  procedure Seen(C: Char; At: Integer);
  var K: Integer;
  begin
    if Fresh then begin
      Inc(Line);
      if Line = Length(FStatements) then SetLength(FStatements, Line * 2 + 64);
      K := At - 1;
      while (K >= 1) and (FText[K] = ' ') do Dec(K);
      FStatements[Line].First := At;
      FStatements[Line].Word := FCount;
      if (K < 1) or (FText[K] = #10) or ((K = 3) and (FText[1] = #$EF)) then FStatements[Line].Indent := At - 1 - K
      else if FText[K] in [#9, #12] then FStatements[Line].Indent := -2
      else FStatements[Line].Indent := -1;
      Fresh := False;
      Pending := FCount;
    end;
    if (Pending < FCount) and (FCount > 0) then begin
      FWords[FCount - 1].After := C;
      Pending := FCount;
    end;
    Last := C;
  end;

  procedure Code(Computed: Boolean); forward;

  procedure Quoted;
  var Quote: Char; Long, Raw, Computed: Boolean; First: Integer; Prefix: String;
  begin
    First := I;
    while (First > 1) and (FText[First - 1] in Letters) do Dec(First);
    Prefix := LowerCase(Copy(FText, First, I - First));
    Raw := Pos('r', Prefix) > 0;
    // t: the templates of Python 3.14 compute as well.
    // Not the end of a word, as in: if""
    Computed := MatchStr(Prefix, ['f', 'fr', 'rf', 't', 'tr', 'rt']);
    Quote := FText[I];
    Long := (I + 2 <= Size) and (FText[I + 1] = Quote) and (FText[I + 2] = Quote);
    if Long then Inc(I, 3) else Inc(I);
    while I <= Size do begin
      if FText[I] = '\' then begin
        // Also in a raw text a quote after it does not end it.
        if (I + 2 <= Size) and (FText[I + 1] = #13) and (FText[I + 2] = #10) then Inc(I);
        // \N{...} is a character, and braces there compute nothing.
        if Computed and not Raw and (I < Size) and (FText[I + 1] = 'N') then FUnclear := True;
        if Computed and (I < Size) and (FText[I + 1] in ['{', '}']) then Inc(I) else Inc(I, 2);
        Continue;
      end;
      if FText[I] = Quote then begin
        if not Long then begin Inc(I); Exit end;
        if (I + 2 <= Size) and (FText[I + 1] = Quote) and (FText[I + 2] = Quote) then begin Inc(I, 3); Exit end;
      end;
      if (FText[I] = #10) and not Long then Break;
      if Computed and (FText[I] = '{') then begin
        if (I < Size) and (FText[I + 1] = '{') then begin Inc(I, 2); Continue end;
        Inc(I);
        Code(True);
        Continue;
      end;
      Inc(I);
    end;
    FUnclear := True; // it has no end
  end;

  // Up to the end, or behind the brace that ends a part of an f-string.
  procedure Code(Computed: Boolean);
  var Depth, First, K: Integer; W: TWord;
  begin
    if Nesting >= 64 then begin FUnclear := True; I := Size + 1; Exit end;
    Inc(Nesting);
    Depth := 0;
    while I <= Size do
      case FText[I] of
        #10: begin
          if (Depth = 0) and not Computed then Fresh := True;
          Inc(I);
        end;
        ' ', #9, #12: Inc(I);
        #13: begin
          if (I = Size) or (FText[I + 1] <> #10) then FUnclear := True; // the server may count another line
          Inc(I);
        end;
        '#': while (I <= Size) and (FText[I] <> #10) do Inc(I);
        ':': begin
          Seen(':', I);
          if (Depth = 0) and not Computed and (FStatements[Line].Colon = 0) then FStatements[Line].Colon := I;
          Inc(I);
          // How a value is written is no code, but can have braces with some.
          if (Depth = 0) and Computed then
            while (I <= Size) and (FText[I] <> '}') do
              if FText[I] = '{' then begin Inc(I); Code(True) end
              else begin FUnclear := FUnclear or (FText[I] = #10); Inc(I) end;
        end;
        '\': begin
          Inc(I);
          if (I <= Size) and (FText[I] = #13) then Inc(I);
          if (I > Size) or (FText[I] <> #10) then FUnclear := True;
          Inc(I);
        end;
        '"', '''': begin
          // The letters before it belong to the text.
          Seen('"', I);
          Quoted;
        end;
        '(', '[', '{': begin Seen(FText[I], I); Inc(Depth); Inc(I) end;
        ')', ']', '}': begin
          Dec(Depth);
          if Depth < 0 then begin
            Inc(I);
            if Computed and (FText[I - 1] = '}') then begin Dec(Nesting); Exit end;
            FUnclear := True;
            Depth := 0;
            Continue;
          end;
          Seen(FText[I], I);
          Inc(I);
        end;
        ';': begin
          Seen(';', I);
          if Depth = 0 then Fresh := True;
          Inc(I);
        end;
      else
        if not (FText[I] in Letters) then begin Seen(FText[I], I); Inc(I); Continue end;
        First := I;
        while (I <= Size) and (FText[I] in Letters) do Inc(I);
        if (I <= Size) and (FText[I] in ['"', '''']) and (I - First <= 2) and
          MatchText(Copy(FText, First, I - First), ['r', 'b', 'u', 'f', 't', 'br', 'rb', 'fr', 'rf', 'tr', 'rt']) then Continue;
        for K := First to I - 1 do FUnclear := FUnclear or (FText[K] >= #128); // Python takes several spellings for one name
        W := Default(TWord);
        W.First := First;
        W.Size := I - First;
        W.Before := Last;
        W.Depth := Depth + Ord(Computed);
        if Fresh then W.Before := #0;
        Seen(FText[First], First);
        W.Line := Line;
        if FCount = Length(FWords) then SetLength(FWords, FCount * 2 + 256);
        FWords[FCount] := W;
        Inc(FCount);
      end;
    Dec(Nesting);
    if Computed or (Depth <> 0) then FUnclear := True;
  end;

  procedure LookFor;
  const Names: array[0..16] of String = ('globals', 'locals', 'vars', 'exec', 'eval', 'setattr', 'delattr', '__dict__',
    '__globals__', '__builtins__', '__setattr__', '__delattr__', '__code__', '__import__', 'f_globals', 'f_locals', '__getattribute__');
  var K: Integer;
  begin
    for K := 0 to FCount - 1 do begin
      if (FWords[K].Size = 6) and (FWords[K].After = '*') and (Spelled(K) = 'import') then FDynamic := 'import *'
      else if (FWords[K].Size in [4..16]) and MatchStr(Spelled(K), Names) then FDynamic := Spelled(K);
      if FDynamic <> '' then Exit;
    end;
  end;

begin
  Size := Length(FText);
  FUnclear := Pos(#0, FText) > 0;
  Line := -1;
  Nesting := 0;
  Pending := 0;
  Last := #0;
  Fresh := True;
  I := 1;
  if Copy(FText, 1, 3) = #$EF#$BB#$BF then I := 4;
  Code(False);
  LookFor;
end;

function TPyText.WordAt(At: Integer): Integer;
var Low, High, Middle: Integer;
begin
  Low := 0;
  High := FCount - 1;
  while Low <= High do begin
    Middle := (Low + High) div 2;
    if FWords[Middle].First < At then Low := Middle + 1
    else if FWords[Middle].First > At then High := Middle - 1
    else Exit(Middle);
  end;
  Result := -1;
end;

function TPyText.Spelled(Index: Integer): String;
begin
  Result := Copy(FText, FWords[Index].First, FWords[Index].Size);
end;

function TPyText.Defined(Index: Integer): Boolean;
begin
  Result := (Index > 0) and (FWords[Index - 1].Line = FWords[Index].Line) and (Spelled(Index - 1) = 'def') and
    (Trim(Copy(FText, FWords[Index - 1].First + 3, FWords[Index].First - FWords[Index - 1].First - 3)) = '');
end;

// Take the last component of the explicit module, never a local alias or
// the imported member. Only simple, single-line statements are admitted.
function TPyText.Imports(out Skipped: Integer): TArray<TImportSite>;
var I, J, K, N, Start, Last, Module, Line: Integer; From, Relative: Boolean; Lead, Gap: String;

  function SameStatement(Index: Integer): Boolean;
  begin
    Result := (Index < FCount) and (FWords[Index].Line = Line);
  end;

  function Between(A, B: Integer): String;
  var At: Integer;
  begin
    At := FWords[A].First + FWords[A].Size;
    Result := Trim(Copy(FText, At, FWords[B].First - At));
  end;

begin
  Result := nil;
  Skipped := 0;
  if FUnclear then begin Inc(Skipped); Exit end;
  for I := 0 to FCount - 1 do begin
    Lead := Spelled(I);
    if MatchStr(Lead, ['__import__', 'import_module']) then Inc(Skipped);
    if not MatchStr(Lead, ['import', 'from']) then Continue;
    Line := FWords[I].Line;
    if (FStatements[Line].First <> FWords[I].First) or (FWords[I].Depth <> 0) then Continue;
    Inc(Skipped);
    if (Length(Result) = ImportLimit) or not SameStatement(I + 1) then Continue;
    Start := FWords[I].First;
    Last := Start;
    while (Last <= Length(FText)) and not (FText[Last] in [#10, #13, '#']) and (Last - Start <= 512) do Inc(Last);
    if Last - Start > 512 then Continue;
    From := Lead = 'from';
    J := I + 1;
    Gap := Between(I, J);
    Relative := From and (Gap <> '') and (StringReplace(Gap, '.', '', [rfReplaceAll]) = '');
    if (Gap <> '') and not Relative then Continue;
    if Relative and (Spelled(J) = 'import') then begin
      // from . import x is a module hint only if Pyright resolves x to x.py or x/__init__.py.
      if not SameStatement(J + 1) or (Between(J, J + 1) <> '') then Continue;
      Inc(J);
      Module := J;
    end else begin
      while SameStatement(J + 1) and (Between(J, J + 1) = '.') do Inc(J);
      Module := J;
      if From then begin
        if not SameStatement(J + 2) or (Spelled(J + 1) <> 'import') or
           (Between(J, J + 1) <> '') or (Between(J + 1, J + 2) <> '') then Continue;
        Inc(J, 2);
      end;
    end;
    if SameStatement(J + 1) then begin
      if not SameStatement(J + 2) or (Spelled(J + 1) <> 'as') or
         (Between(J, J + 1) <> '') or (Between(J + 1, J + 2) <> '') then Continue;
      Inc(J, 2);
    end;
    K := FWords[J].First + FWords[J].Size;
    if (K > Last) or (Trim(Copy(FText, K, Last - K)) <> '') then Continue;
    N := Length(Result);
    SetLength(Result, N + 1);
    Result[N].First := FWords[Module].First;
    Result[N].Name := Spelled(Module);
    Result[N].Statement := Trim(Copy(FText, Start, Last - Start));
    Dec(Skipped);
  end;
end;

function TPyText.Functions(First, Last: Integer): TArray<Integer>;
var I: Integer;
begin
  Result := nil;
  for I := 1 to FCount - 1 do begin
    if FWords[I].First >= Last then Break;
    if (FWords[I].First > First) and (Spelled(I - 1) = 'def') then Result := Result + [FWords[I].First];
  end;
end;

// After the colon that ends the head. Default values are computed by whoever defines it.
function TPyText.InBody(Index, Site: Integer): Boolean;
var Line, Colon: Integer;
begin
  Line := FWords[Index].Line;
  Colon := FStatements[Line].Colon;
  Result := (Colon > 0) and (Site > Colon);
  // The first colon may be that of a lambda.
  while Result and (Index < FCount) and (FWords[Index].First < Colon) do begin
    Result := (FWords[Index].Depth > 0) or (Spelled(Index) <> 'lambda');
    Inc(Index);
  end;
end;

function TPyText.Decorated(Index: Integer): Boolean;
var Line: Integer;
begin
  Line := FWords[Index].Line;
  Result := (Line > 0) and (FText[FStatements[Line - 1].First] = '@');
end;

function TPyText.ClassOf(Index: Integer): Integer;
var Indent, Word: Integer;
begin
  Result := FWords[Index].Line;
  Indent := FStatements[Result].Indent;
  if Indent <= 0 then Exit(-1);
  repeat
    Dec(Result);
    if (Result < 0) or (FStatements[Result].Indent = -2) then Exit(-1);
  until (FStatements[Result].Indent >= 0) and (FStatements[Result].Indent < Indent);
  Word := FStatements[Result].Word;
  if (FWords[Word].First <> FStatements[Result].First) or (Spelled(Word) <> 'class') then Result := -1;
end;

// self.target() in a method of the class that defines target. A class derived from it can
// have another one, as with the virtual methods of C++: the code names this one.
function TPyText.OwnMethod(Caller, Target, Site: Integer): Boolean;
var K: Integer;
begin
  Result := (Site > 1) and (ClassOf(Caller) >= 0) and (ClassOf(Caller) = ClassOf(Target)) and not Decorated(Caller);
  if not Result then Exit;
  // The first parameter, and nothing else before the point.
  Result := (FWords[Caller + 1].Before = '(') and (FWords[Caller + 1].Depth = 1) and (FWords[Caller + 1].Line = FWords[Caller].Line) and
    (Spelled(Site - 1) = Spelled(Caller + 1)) and (FWords[Site - 1].Before <> '.') and (FWords[Site - 1].After = '.') and
    (FWords[Site - 1].Line = FWords[Site].Line);
  for K := FWords[Site - 1].First + FWords[Site - 1].Size to FWords[Site].First - 1 do
    Result := Result and (FText[K] in ['.', ' ']);
end;

// Whether the first parameter stays what it was. Only what surely does not bind it counts:
// self.x, return self, and self as the first argument.
function TPyText.SameObject(Caller: Integer): Boolean;
var I: Integer; Own, Name: String;
begin
  Result := False;
  Name := Spelled(Caller);
  for I := 0 to FCount - 1 do // as in c = staticmethod(c)
    if (FWords[I].After = '=') and (FWords[I].Depth = 0) and (Spelled(I) = Name) then Exit;
  Own := Spelled(Caller + 1);
  for I := Caller + 2 to FCount - 1 do
    with FStatements[FWords[I].Line] do begin
      if (FWords[I].Line > FWords[Caller].Line) and (Indent >= 0) and (Indent <= FStatements[FWords[Caller].Line].Indent) then Break;
      if (Spelled(I) <> Own) or (FWords[I].Before = '.') or (FWords[I].After = '.') then Continue;
      if (FWords[I].After = #0) and (Spelled(I - 1) = 'return') then Continue;
      if (FWords[I].Before = '(') and (FWords[I].After in [',', ')']) and (FWords[I - 1].After = '(') and
        (FWords[I - 1].Line = FWords[I].Line) and (Spelled(Word) <> 'case') and
        not MatchStr(Spelled(I - 1), ['for', 'as', 'in', 'with', 'if', 'and', 'or', 'not', 'is', 'return', 'yield', 'lambda']) then Continue;
      Exit;
    end;
  Result := True;
end;

// Statements that bind a name, although the server does not mark all of them so.
function TPyText.BoundBy(Index: Integer): Boolean;
var Lead: String;
begin
  with FStatements[FWords[Index].Line] do begin
    if Word >= Index then Exit(False);
    Lead := Spelled(Word);
    Result := MatchStr(Lead, ['import', 'from', 'del', 'global', 'nonlocal']) or
      ((Lead = 'case') and (FWords[Index].First < Colon)) or
      ((Lead = 'type') and (Index = Word + 1) and (FWords[Index].Before in Letters));
  end;
end;

// __name in a class K means _K__name, also where it is no attribute.
function TPyText.Mangled(Target, Site: Integer): Boolean;
var I: Integer; Name: String;
begin
  Name := Spelled(Target);
  if Copy(Name, 1, 1) <> '_' then Exit(False);
  if Copy(Name, 1, 2) <> '__' then Exit(Pos('__', Name) > 0);
  if EndsStr('__', Name) then Exit(False);
  Result := True;
  for I := 0 to FCount - 1 do begin
    if (FWords[I].Size > Length(Name)) and (FText[FWords[I].First] = '_') and EndsStr(Name, Spelled(I)) then Exit;
    if (FWords[Site].Before <> '.') and (Spelled(I) = 'class') then Exit;
  end;
  Result := False;
end;

function TPyText.Refusal(const Caller, Target: String; CallerAt, TargetAt, Site: Integer; const Marks: TArray<Integer>): String;
var C, T, S, I, M: Integer; Good: Boolean;
begin
  if FUnclear then Exit('the text is not understood well enough');
  if FDynamic <> '' then Exit('the file has "' + FDynamic + '", which can bind any name');
  C := WordAt(CallerAt);
  T := WordAt(TargetAt);
  S := WordAt(Site);
  if (S < 0) or (T < 0) or (C < 0) then Exit('it is in a comment or a text');
  if (Spelled(S) <> Target) or (Spelled(T) <> Target) or (Spelled(C) <> Caller) then Exit('another name stands there');
  if (FWords[S].Before = '.') and not OwnMethod(C, T, S) then Exit('only an object at run time says whose method it is');
  if (FWords[S].Before = '.') and not SameObject(C) then Exit('the object may be another one there');
  if Mangled(T, S) then Exit('Python changes such a name inside of a class');
  if not Defined(T) or not Defined(C) then Exit('it is no plain function');
  if Decorated(T) then Exit('a decorator can put something else in its place');
  if not InBody(C, Site) then Exit('it may be in the head of the function');
  // Code that the server takes for unreachable has no marks, and may bind the name.
  M := 0;
  for I := 0 to FCount - 1 do begin
    if (FWords[I].Size <> Length(Target)) or (Spelled(I) <> Target) then Continue;
    while (M < Length(Marks)) and (Marks[M] < FWords[I].First) do Inc(M);
    Good := (M < Length(Marks)) and (Marks[M] = FWords[I].First);
    if (I <> S) and (I <> T) and BoundBy(I) then Exit('the name also stands for something else in this file');
    // The method of an object that is called there. Nothing is bound by that.
    if not Good and ((I = S) or (I = T) or (FWords[I].Before <> '.') or (FWords[I].After <> '(')) then
      Exit('the name also stands for something else in this file');
  end;
  Result := '';
end;

end.
