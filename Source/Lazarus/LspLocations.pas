// SPDX-License-Identifier: GPL-2.0-or-later
// Lists of locations, read from the text of a reply without a JSON tree. A tree
// takes 6 to 24 times the text, and a list names the same few files again and again.
unit LspLocations;

{$mode delphi}{$H+}

interface

uses SysUtils, fpjson;

type
  // A range in a file (1-based lines and characters, like SynEdit's buffer coordinates)
  TLspLocation = record
    FileName: String;
    Line, Char, EndLine, EndChar: Integer;
  end;
  TLspLocations = TArray<TLspLocation>;

  // Stands in a reply where the array of locations was.
  TLspLocationList = class(TJSONNull)
  public
    Items: TLspLocations; // sorted, equal file names share one string
    // Every spelling of a file, and how many elements of the array name it, with
    // or without a usable range.
    Files: TArray<String>;
    Counts: TArray<Integer>;
    function Cost: Int64; // bytes of heap
  end;

  // The latest requests whose replies are such lists. The UI thread adds an ID
  // before it sends the request, the reader takes it out when the reply is there.
  // An older one is forgotten, and its reply then becomes a tree.
  TLspLocationIds = record
  private
    FIds: array[0..63] of LongInt;
    FNext: Integer;
  public
    procedure Add(Id: Integer);
    function Has(Id: Integer): Boolean;
    function Any: Boolean;
    function Take(Id: Integer): Boolean;
  end;

// In file order, then by position.
procedure SortLocations(var List: TLspLocations);

// Text is a whole message. If it is the reply to request Id and has an array as its
// result, returns the message with a TLspLocationList. Returns nil if anything in it
// is unusual: the JSON parser then decides what it means or what is wrong with it.
function ReadLocationReply(Text: PAnsiChar; Size, Id: Integer): TJSONObject;

// True: every reply becomes a tree. Only for tests, which compare both ways.
var LspLocationTrees: Boolean = False;

implementation

uses jsonparser, Generics.Collections, Generics.Defaults, FpcJsonAccess, LspClient;

const
  MostNames = 32; // members of one object. They are compared with each other
  MostDepth = 32; // of values that are only skipped

type
  EUnusual = class(Exception);

  TSpelling = record
    Start, Size: Integer; // in the text, without the quotes
    Hash: Cardinal;
    Next: Integer; // in the same bucket, -1 at the end
  end;

  TPlaceReader = class
  private
    FText, P, Stop: PAnsiChar;
    FName: PAnsiChar; // the member name just read, without quotes
    FNameSize: Integer;
    // Names of all objects around P, to find duplicates.
    FNames: array of record Start: PAnsiChar; Size: Integer end;
    FNameCount: Integer;
    FSpellings: array of TSpelling;
    FBuckets: array of Integer;
    FRounded: Boolean; // the number just read was a fraction
    FLast: Integer; // the spelling of the element before, -1 if none
    List: TLspLocationList;
    Count, Files: Integer;
    procedure Odd;
    procedure Blank;
    procedure Expect(C: AnsiChar);
    // At a quote. Returns the text between the quotes. Moves P behind them.
    procedure Quoted(out Start: PAnsiChar; out Size: Integer; out Escaped: Boolean);
    // Moves P past any value. True for a number, as the parser's tree would return it.
    function Number(out Value: Integer; Needed: Boolean = True): Boolean;
    procedure Skip(Depth: Integer);
    // Begins an object, or goes to its next member. False at its end. First is the
    // number of names when it began.
    function Member(var First: Integer): Boolean;
    function Named(const Name: ShortString): Boolean;
    function Spelling(Start: PAnsiChar; Size: Integer; Escaped: Boolean): Integer;
    procedure Grow;
    function Position(out Line, Char: Integer): Boolean;
    function Range(var Loc: TLspLocation): Boolean;
    procedure Element;
    procedure Elements;
    function Message: Integer; // returns the ID
  end;

{ TLspLocationList }

function TLspLocationList.Cost: Int64;
var S: String;
begin
  Result := Int64(Length(Items)) * SizeOf(TLspLocation) + Int64(Length(Files)) * 64;
  for S in Files do Inc(Result, Length(S));
end;

{ TLspLocationIds }

procedure TLspLocationIds.Add(Id: Integer);
begin
  InterlockedExchange(FIds[FNext], Id);
  FNext := (FNext + 1) mod Length(FIds);
end;

function TLspLocationIds.Has(Id: Integer): Boolean;
var Known: LongInt;
begin
  Result := False;
  if Id > 0 then for Known in FIds do if Known = Id then Exit(True);
end;

function TLspLocationIds.Any: Boolean;
var Known: LongInt;
begin
  Result := False;
  for Known in FIds do if Known > 0 then Exit(True);
end;

function TLspLocationIds.Take(Id: Integer): Boolean;
var I: Integer;
begin
  Result := False;
  if Id > 0 then
    for I := 0 to High(FIds) do
      if InterlockedCompareExchange(FIds[I], 0, Id) = Id then Exit(True);
end;

function CompareLocations(constref A, B: TLspLocation): Integer;
begin
  // Most names are shared, and equal strings need no comparison.
  if Pointer(A.FileName) = Pointer(B.FileName) then Result := 0
  else Result := CompareText(A.FileName, B.FileName);
  if Result = 0 then Result := A.Line - B.Line;
  if Result = 0 then Result := A.Char - B.Char;
end;

procedure SortLocations(var List: TLspLocations);
begin
  TArrayHelper<TLspLocation>.Sort(List, TComparer<TLspLocation>.Construct(CompareLocations));
end;

{ TPlaceReader }

procedure TPlaceReader.Odd;
begin
  raise EUnusual.Create('');
end;

procedure TPlaceReader.Blank;
begin
  while (P < Stop) and (P^ in [' ', #9, #10, #13]) do Inc(P);
  if P >= Stop then Odd;
end;

procedure TPlaceReader.Expect(C: AnsiChar);
begin
  Blank;
  if P^ <> C then Odd;
  Inc(P);
end;

procedure TPlaceReader.Quoted(out Start: PAnsiChar; out Size: Integer; out Escaped: Boolean);
var I: Integer;
begin
  Inc(P);
  Start := P;
  Escaped := False;
  repeat
    while (P < Stop) and not (P^ in ['"', '\', #0..#31]) do Inc(P);
    if (P >= Stop) or (P^ < ' ') then Odd;
    if P^ = '"' then Break;
    Escaped := True;
    Inc(P);
    if P >= Stop then Odd;
    if P^ = 'u' then begin
      if Stop - P < 5 then Odd;
      for I := 1 to 4 do if not (P[I] in ['0'..'9', 'a'..'f', 'A'..'F']) then Odd;
      Inc(P, 5);
    end else if P^ in ['"', '\', '/', 'b', 'f', 'n', 'r', 't'] then Inc(P)
    else Odd;
  until False;
  Size := P - Start;
  Inc(P);
end;

function TPlaceReader.Number(out Value: Integer; Needed: Boolean): Boolean;
var Start: PAnsiChar; Text: String; Data: TJSONData; Minus: Boolean;
begin
  Value := 0;
  FRounded := False;
  Result := P^ in ['-', '0'..'9'];
  if not Result then begin
    Skip(1);
    Exit;
  end;
  Start := P;
  Minus := P^ = '-';
  if Minus then Inc(P);
  while (P < Stop) and (P^ in ['0'..'9']) do begin
    if P - Start - Ord(Minus) < 9 then Value := Value * 10 + Ord(P^) - Ord('0');
    Inc(P);
  end;
  if P >= Stop then Odd;
  if (P - Start - Ord(Minus) in [1..9]) and not (P^ in ['.', 'e', 'E']) then begin
    if (Start[Ord(Minus)] = '0') and (P - Start - Ord(Minus) > 1) then Odd;
    if Minus then Value := -Value;
    Exit;
  end;
  // Fractions, exponents and long numbers are rare. The parser reads them.
  while (P < Stop) and (P^ in ['0'..'9', '.', 'e', 'E', '+', '-']) do Inc(P);
  if P - Start > 64 then Odd;
  SetString(Text, Start, P - Start);
  Data := GetJSON(Text, True);
  try
    if not (Data is TJSONNumber) then Odd;
    if not Needed then Exit;
    if not FitsInteger(Data) then Odd;
    Value := Data.AsInteger;
    FRounded := Data.AsFloat <> Value;
  finally Data.Free end;
end;

procedure TPlaceReader.Skip(Depth: Integer);
var Start: PAnsiChar; Size, First, Value: Integer; Escaped: Boolean;

  procedure Word(const Name: ShortString);
  begin
    if (Stop - P < Length(Name)) or (CompareByte(P^, Name[1], Length(Name)) <> 0) then Odd;
    Inc(P, Length(Name));
  end;

begin
  if Depth > MostDepth then Odd;
  Blank;
  case P^ of
    '"': Quoted(Start, Size, Escaped);
    '-', '0'..'9': Number(Value, False);
    't': Word('true');
    'f': Word('false');
    'n': Word('null');
    '{': begin
      First := -1;
      while Member(First) do Skip(Depth + 1);
    end;
    '[': begin
      Inc(P);
      Blank;
      if P^ = ']' then Inc(P)
      else repeat
        Skip(Depth + 1);
        Blank;
        Inc(P);
        if P[-1] = ']' then Break;
        if P[-1] <> ',' then Odd;
      until False;
    end;
  else Odd;
  end;
end;

function TPlaceReader.Member(var First: Integer): Boolean;
var I: Integer; Escaped: Boolean;
begin
  Blank;
  if First < 0 then begin
    First := FNameCount;
    Inc(P); // opening brace
    Blank;
    if P^ = '}' then begin
      Inc(P);
      Exit(False);
    end;
  end else begin
    Inc(P);
    if P[-1] = '}' then begin
      FNameCount := First;
      Exit(False);
    end;
    if P[-1] <> ',' then Odd;
    Blank;
  end;
  if P^ <> '"' then Odd;
  Quoted(FName, FNameSize, Escaped);
  // The parser refuses an object that names a member twice, and its list of names
  // knows 255 characters.
  if Escaped or (FNameSize = 0) or (FNameSize > 255) or (FNameCount - First >= MostNames) then Odd;
  for I := First to FNameCount - 1 do
    if (FNames[I].Size = FNameSize) and (CompareByte(FNames[I].Start^, FName^, FNameSize) = 0) then Odd;
  if FNameCount = Length(FNames) then SetLength(FNames, 2 * FNameCount + MostNames);
  FNames[FNameCount].Start := FName;
  FNames[FNameCount].Size := FNameSize;
  Inc(FNameCount);
  Expect(':');
  Blank;
  Result := True;
end;

function TPlaceReader.Named(const Name: ShortString): Boolean;
begin
  Result := (FNameSize = Length(Name)) and (CompareByte(FName^, Name[1], FNameSize) = 0);
end;

procedure TPlaceReader.Grow;
var I, Bucket: Integer;
begin
  SetLength(FSpellings, 2 * Files + 256);
  SetLength(List.Files, Length(FSpellings));
  SetLength(List.Counts, Length(FSpellings));
  SetLength(FBuckets, Length(FSpellings));
  for I := 0 to High(FBuckets) do FBuckets[I] := -1;
  for I := 0 to Files - 1 do begin
    Bucket := FSpellings[I].Hash mod Cardinal(Length(FBuckets));
    FSpellings[I].Next := FBuckets[Bucket];
    FBuckets[Bucket] := I;
  end;
end;

// The file that a URI names. Each spelling is converted once.
function TPlaceReader.Spelling(Start: PAnsiChar; Size: Integer; Escaped: Boolean): Integer;
var Hash: Cardinal; I, Bucket: Integer; Uri: String; Data: TJSONData;

  function Same(const S: TSpelling): Boolean;
  begin
    Result := (S.Size = Size) and (CompareByte(FText[S.Start], Start^, Size) = 0);
  end;

begin
  if (FLast >= 0) and Same(FSpellings[FLast]) then Exit(FLast);
  Hash := 2166136261;
  {$PUSH}{$Q-}{$R-}
  for I := 0 to Size - 1 do Hash := (Hash xor Ord(Start[I])) * 16777619;
  {$POP}
  if Files > 0 then begin
    Result := FBuckets[Hash mod Cardinal(Length(FBuckets))];
    while Result >= 0 do begin
      if (FSpellings[Result].Hash = Hash) and Same(FSpellings[Result]) then Exit;
      Result := FSpellings[Result].Next;
    end;
  end;
  if Files = Length(FSpellings) then Grow;
  Result := Files;
  if Escaped then begin
    SetString(Uri, Start - 1, Size + 2);
    Data := GetJSON(Uri, True);
    try Uri := Data.AsString finally Data.Free end;
  end else SetString(Uri, Start, Size);
  List.Files[Result] := UriToPath(Uri);
  FSpellings[Result].Start := Start - FText;
  FSpellings[Result].Size := Size;
  FSpellings[Result].Hash := Hash;
  Bucket := Hash mod Cardinal(Length(FBuckets));
  FSpellings[Result].Next := FBuckets[Bucket];
  FBuckets[Bucket] := Result;
  Inc(Files);
end;

function TPlaceReader.Position(out Line, Char: Integer): Boolean;
var First: Integer; HasLine, HasChar: Boolean;
begin
  HasLine := False;
  HasChar := False;
  if P^ <> '{' then Skip(1)
  else begin
    First := -1;
    while Member(First) do
      if Named('line') then HasLine := Number(Line)
      else if Named('character') then HasChar := Number(Char)
      else Skip(1);
  end;
  Result := HasLine and HasChar;
end;

function TPlaceReader.Range(var Loc: TLspLocation): Boolean;
var First: Integer; HasStart, HasEnd: Boolean;
begin
  HasStart := False;
  HasEnd := False;
  if P^ <> '{' then Skip(1)
  else begin
    First := -1;
    while Member(First) do
      if Named('start') then HasStart := Position(Loc.Line, Loc.Char)
      else if Named('end') then HasEnd := Position(Loc.EndLine, Loc.EndChar)
      else Skip(1);
  end;
  Result := HasStart and HasEnd;
end;

procedure TPlaceReader.Element;
var First, Size, Name: Integer; Start: PAnsiChar; Escaped, HasRange: Boolean; Loc: TLspLocation;
begin
  if P^ <> '{' then begin
    Skip(1);
    Exit;
  end;
  Loc := Default(TLspLocation);
  Name := -1;
  HasRange := False;
  First := -1;
  while Member(First) do
    if Named('uri') and (P^ = '"') then begin
      Quoted(Start, Size, Escaped);
      Name := Spelling(Start, Size, Escaped);
    end else if Named('range') then HasRange := Range(Loc)
    else Skip(1);
  if Name < 0 then Exit;
  FLast := Name;
  Inc(List.Counts[Name]);
  if not HasRange then Exit;
  Loc.FileName := List.Files[Name];
  Inc(Loc.Line);
  Inc(Loc.Char);
  Inc(Loc.EndLine);
  Inc(Loc.EndChar);
  if Count = Length(List.Items) then SetLength(List.Items, Count + Count div 2 + 64);
  List.Items[Count] := Loc;
  Inc(Count);
end;

procedure TPlaceReader.Elements;
begin
  if P^ <> '[' then Odd;
  Inc(P);
  Blank;
  if P^ = ']' then begin
    Inc(P);
    Exit;
  end;
  repeat
    Blank;
    Element;
    Blank;
    Inc(P);
    if P[-1] = ']' then Exit;
    if P[-1] <> ',' then Odd;
  until False;
end;

function TPlaceReader.Message: Integer;
var First: Integer; HasList: Boolean;
begin
  Result := 0;
  HasList := False;
  Blank;
  if P^ <> '{' then Odd;
  First := -1;
  while Member(First) do
    if Named('result') then begin
      Elements;
      HasList := True;
    end else if Named('id') then begin
      // 7.0 is 7, but 7.5 is nobody's ID.
      if not Number(Result) or FRounded then Odd;
    end else if Named('method') or Named('error') then Odd
    else Skip(1);
  while P < Stop do begin
    if not (P^ in [' ', #9, #10, #13]) then Odd;
    Inc(P);
  end;
  if not HasList then Odd;
end;

function ReadLocationReply(Text: PAnsiChar; Size, Id: Integer): TJSONObject;
var Reader: TPlaceReader; List: TLspLocationList;
begin
  Result := nil;
  // The parser converts strings if the program does not use UTF-8.
  if LspLocationTrees or (DefaultSystemCodePage <> CP_UTF8) then Exit;
  List := TLspLocationList.Create;
  Reader := TPlaceReader.Create;
  try
    try
      Reader.List := List;
      Reader.FLast := -1;
      Reader.FText := Text;
      Reader.P := Text;
      Reader.Stop := Text + Size;
      if Reader.Message <> Id then Exit;
      SetLength(List.Items, Reader.Count);
      SetLength(List.Files, Reader.Files);
      SetLength(List.Counts, Reader.Files);
      FreeAndNil(Reader);
      SortLocations(List.Items);
      Result := TJSONObject.Create(['id', Id, 'result', List]);
      List := nil;
    except
      // Whatever is wrong, the parser will say it in its own words.
      on Exception do ;
    end;
  finally
    Reader.Free;
    List.Free;
  end;
end;

end.
