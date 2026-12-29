// SPDX-License-Identifier: GPL-2.0-or-later
// What the text of a C file has to look like before Spiderweb shows a use of a function
// as validated. The answers of the language server are compared in SpiderDiscovery. Here
// the text only ever refuses: that names look alike proves nothing.
//
// Whoever is not sure refuses. A use that is refused stays a report of the server.
unit SpiderProof;

{$mode delphi}{$H+}

interface

uses SysUtils, StrUtils, Generics.Collections;

type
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
    FUnclear: Boolean;
    procedure Read;
    function Conditional(At: Integer): Boolean;
    function Aside(At: Integer): Boolean;
  public
    constructor Create(const Text: String);
    destructor Destroy; override;
    function NameAt(At: Integer): String;
    // Whether the place comes after the head of the function whose name is at NameAt.
    function InBody(const Name: String; At, Site: Integer): Boolean;
    // Why the use of Target at Site in Caller is not shown as validated, or ''.
    function Refusal(const Caller, Target: String; CallerAt, TargetAt, Site: Integer): String;
  end;

implementation

const Letters = ['A'..'Z', 'a'..'z', '0'..'9', '_', '$', #128..#255];

constructor TCText.Create(const Text: String);
begin
  inherited Create;
  FText := Text;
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
        if (FText[I] = '\') and (FText[I + 1] <= ' ') then FUnclear := True; // it goes on in the next line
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
      end else if FText[I] in ['"', ''''] then Quote := FText[I]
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

  procedure Directive;
  var What, Name: String;
  begin
    What := Word;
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
  var Quote: Char;
  begin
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
  FUnclear := (Pos('%:', FText) > 0) or (Pos('??', FText) > 0) or (Pos(#0, FText) > 0);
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
var S: TStretch;
begin
  Result := False;
  for S in FStretches do
    if S.First <= At then Result := S.Depth <> 0 else Break;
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

function TCText.InBody(const Name: String; At, Site: Integer): Boolean;
var I, Depth: Integer; Closed: Boolean;
begin
  Result := False;
  if (At < 1) or (Name = '') or (NameAt(At) <> Name) then Exit;
  Depth := 0;
  Closed := False; // the parameters
  for I := At + Length(Name) to Length(FText) do begin
    if I >= Site then Exit;
    case FText[I] of
      '(', '[': Inc(Depth);
      ')', ']': begin
        Dec(Depth);
        if Depth < 0 then Exit; // the name itself is in brackets
        if Depth = 0 then Closed := True;
      end;
      '{': if Depth = 0 then Exit(Closed);
      '}', ';': if Depth = 0 then Exit;
      '"', '''', '#', '/': Exit; // not read here
    end;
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

end.
