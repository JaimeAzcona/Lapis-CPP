// SPDX-License-Identifier: GPL-2.0-or-later
// Bounded reading of Content-Length frames, and a JSON scanner that allocates
// nothing. The scanner tells who owns a reply before it is parsed, so a large
// graph reply never becomes a JSON tree on the path the editor's replies take.
unit LspFrames;

{$mode delphi}{$H+}

interface

uses Windows, SysUtils;

const
  LspHeaderLimit = 64 * 1024;
  // Larger bodies are read and dropped with an explicit error for the caller.
  // Real servers stay far below: 20,000 locations are about 4 MiB, and Pyright's
  // outline of 20,000 functions is about 16 MiB.
  LspFrameLimit = 64 * 1024 * 1024;
  // The JSON parser and the tree's destructor recurse once for each level.
  LspDepthLimit = 512;
  // The framer looks for the owner of a body here and at its end.
  LspLastPeek = 16 * 1024;
  // Request IDs from here on belong to the graph. The editor counts from 1, so
  // its IDs stay the same whether or not a graph is open.
  LspSideIds = $40000000;

type
  TJsonScan = (jsOk, jsShort, jsBad, jsDeep);
  TFrameRoute = (frUnknown, frMain, frSide, frSkip);

  // Top-level members of a JSON-RPC message, as far as they were read.
  TLspEnvelope = record
    Id: Integer;
    HasId, HasMethod, HasAnswer: Boolean;
  end;

  // Reads a message as a stream and stores nothing of it: how deep it goes, what
  // it will take once parsed, and whose it is, wherever the ID stands.
  TJsonWatch = record
  private type
    TStep = (wsStart, wsFirst, wsName, wsColon, wsValue, wsNext, wsEnd, wsOdd);
  private
    FObjects: array[0..LspDepthLimit - 1] of Boolean;
    FStep: TStep; // among the top-level members
    FDepth, FRun: Integer;
    FLast: Int64; // what the string just read was charged, 0 after anything else
    FQuoted, FEscaped, FScalar, FTaking, FIsId: Boolean;
    FFirst: AnsiChar; // the bracket just opened, if nothing followed yet
    FText: ShortString;
    procedure Take(P: PAnsiChar; Count: Integer);
    procedure TakeId;
    procedure EndString;
    procedure Item;
  public
    Deepest: Integer;
    Cost: Int64; // bytes of heap for the parsed tree, never less than it takes
    HasMethod, HasAnswer: Boolean;
    // The parser also takes 'text' for a string and names without quotes, which
    // are no JSON and were misread here.
    Foreign: Boolean;
    // A string with a line break as it is. If the text ends too early, or has a
    // zero byte between two values, the parser goes back to the line after the
    // break, reads what was a string here as arrays, and can do so once a line.
    // It never gets there in a message that is Whole.
    Broken: Boolean;
    IdText: ShortString; // as written, quotes included
    procedure Reset;
    procedure Read(P: PAnsiChar; Count: Integer);
    // One object with matching brackets, read to its end. Errors deeper inside
    // are not seen.
    function Whole: Boolean;
    // The parser may find more in the text, or deeper brackets, than this did.
    function Unsure: Boolean;
    function IdNumber(out Id: Int64): Boolean;
  end;

  // The text of one reply, taken straight from the system. The FPC heap returns a
  // block to the thread that allocated it, and the reader could keep megabytes
  // that way until the server's next message.
  ILspText = interface
    function Data: PAnsiChar;
    function Size: Integer;
  end;

  TLspText = class(TInterfacedObject, ILspText)
  private
    FData: PAnsiChar;
    FSize, FReady: Integer; // FReady: how much of it has memory
  public
    destructor Destroy; override;
    function Data: PAnsiChar;
    function Size: Integer;
    // Gives memory to the first Count bytes. False if there is none.
    function Reach(Count: Integer): Boolean;
  end;

  // Feed takes pipe data in any fragmentation. At most one body and one header
  // are held at a time.
  TLspFramer = class
  private
    FHead: String;
    FHeadLen: Integer;
    FBody: String;
    FText: ILspText; // in place of FBody for a graph reply or an apart body
    FApart: TLspText; // the same object, if its memory grows with the body
    FHave, FNeed, FPeekAt: Integer;
    FRoute: TFrameRoute;
    FInBody, FResync: Boolean;
    procedure EndHeader(Strict: Boolean);
    procedure EndBody;
    function Reserve(Count: Integer): Boolean;
  protected
    // Has read the current body so far, unless Watching was switched off.
    Watch: TJsonWatch;
    Watching: Boolean;
    Starved: Boolean; // the body was dropped because there was no memory
    // A header has announced a body.
    procedure Started; virtual;
    // Whose body this is, from its first Have bytes. frUnknown asks for more;
    // it is not allowed once Have = Need. frSkip drops the body.
    function Route(P: PAnsiChar; Have, Need: Integer): TFrameRoute; virtual; abstract;
    // Asked before more of a frSide body is stored. False drops the rest.
    function Wanted: Boolean; virtual;
    // The same for any other body.
    function Keep: Boolean; virtual;
    // Asked for a body of more than ApartSize bytes that is frMain, or still
    // frUnknown after the second look. True: ApartFrame gets it, not Frame. Its text
    // takes no more memory than its length and goes back to the system at once.
    function Apart: Boolean; virtual;
    procedure Frame(var Body: String); virtual; abstract;
    procedure ApartFrame(var Text: ILspText); virtual;
    procedure SideFrame(const Text: ILspText); virtual; abstract;
    // A frSkip body has been read to its end.
    procedure Skipped(Size: Integer); virtual;
    procedure Malformed; virtual;
    // A length beyond 2 GiB. The body is passed over like text between messages.
    procedure TooLong; virtual;
  public
    constructor Create;
    procedure Feed(P: PAnsiChar; Count: Integer);
    // Bytes held now for an incomplete message.
    function Held: Integer;
    // In the middle of a body that the editor does not wait for.
    function InSideBody: Boolean;
    // Of the body being read. frSide is kept, frSkip is only read.
    property BodyRoute: TFrameRoute read FRoute;
    property BodySize: Integer read FNeed;
  end;

// Moves P past one JSON value. jsShort: the value continues beyond Stop.
function SkipJson(var P: PAnsiChar; Stop: PAnsiChar; DepthLimit: Integer = LspDepthLimit): TJsonScan;
procedure SkipBlank(var P: PAnsiChar; Stop: PAnsiChar);
// Reads members until the owner is known: a method, or an ID with an answer.
function ReadEnvelope(P, Stop: PAnsiChar; out E: TLspEnvelope): TJsonScan;
// One quoted name at P, without escapes. Moves P past the colon.
function ReadName(var P: PAnsiChar; Stop: PAnsiChar; out Name: ShortString): TJsonScan;
// Greatest nesting, whether or not the text is valid JSON.
function JsonDepth(P, Stop: PAnsiChar): Integer;
// Nil if there is no memory. Zero bytes take none.
function NewLspText(Size: Integer): ILspText;
// Frees what other threads released of this thread's memory. The FPC heap leaves it
// until this thread runs out of blocks, which can be never after a large tree.
procedure CollectHeap;

implementation

const
  // Heap taken by fpjson of FPC 3.2.2 on Win64, measured. The estimate is 1.01 to
  // 1.94 times the real figure, and up to 2.9 times for texts full of \u escapes.
  // It is lowest for lists of 29, which have just grown to 44 places (FrameGuardTests).
  // {"":0} is the worst text, 102 times its length.
  CostScalar = 56;       // 41 to 55: the object and its place in a list, which grows in steps
  CostText = 120;        // and the text itself, with 1/8 for rounding
  CostArray = 120;
  CostFirstItem = 96;
  CostObject = 184;
  CostFirstMember = 480; // the hash list starts with 16 places
  CostName = 40;         // and the name twice, since its store grows in steps
  MostName = 255;        // that the hash list stores of a name

destructor TLspText.Destroy;
begin
  if FData <> nil then VirtualFree(FData, 0, MEM_RELEASE);
  inherited;
end;

function TLspText.Data: PAnsiChar;
begin
  Result := FData;
end;

function TLspText.Size: Integer;
begin
  Result := FSize;
end;

function TLspText.Reach(Count: Integer): Boolean;
const Step = 1024 * 1024;
var More: Integer;
begin
  if Count <= FReady then Exit(True);
  More := Count - FReady;
  if More < Step then More := Step;
  if More > FSize - FReady then More := FSize - FReady;
  // Windows takes whole pages, and does not mind one it already gave.
  Result := VirtualAlloc(FData + FReady, More, MEM_COMMIT, PAGE_READWRITE) <> nil;
  if Result then Inc(FReady, More);
end;

// Address space for Size bytes, without memory yet.
function NewSpace(Size: Integer): TLspText;
begin
  Result := TLspText.Create;
  Result.FSize := Size;
  if Size = 0 then Exit;
  Result.FData := VirtualAlloc(nil, Size, MEM_RESERVE, PAGE_READWRITE);
  if Result.FData = nil then FreeAndNil(Result);
end;

function NewLspText(Size: Integer): ILspText;
var Text: TLspText;
begin
  Text := NewSpace(Size);
  Result := Text;
  if (Text <> nil) and not Text.Reach(Size) then Result := nil;
end;

procedure CollectHeap;
const Size = 500; Count = 1024; // more than one chunk of the heap has of this size
var Blocks: array[0..Count - 1] of Pointer; I: Integer;
begin
  // The heap looks for released small blocks when it has no free one of a size,
  // and for released large ones whenever it is asked for one.
  for I := 0 to High(Blocks) do GetMem(Blocks[I], Size);
  for I := 0 to High(Blocks) do FreeMem(Blocks[I]);
  GetMem(Blocks[0], 4096);
  FreeMem(Blocks[0]);
end;

procedure SkipBlank(var P: PAnsiChar; Stop: PAnsiChar);
begin
  while (P < Stop) and (P^ in [' ', #9, #10, #13]) do Inc(P);
end;

function SkipString(var P: PAnsiChar; Stop: PAnsiChar): TJsonScan;
begin
  Inc(P); // opening quote
  while P < Stop do
    case P^ of
      '"': begin Inc(P); Exit(jsOk) end;
      '\': Inc(P, 2);
    else Inc(P);
    end;
  Result := jsShort;
end;

function SkipJson(var P: PAnsiChar; Stop: PAnsiChar; DepthLimit: Integer): TJsonScan;
type TWant = (wValue, wFirstValue, wName, wFirstName, wNext);
var
  Objects: array[0..LspDepthLimit - 1] of Boolean;
  Depth: Integer;
  Want: TWant;
  Start: PAnsiChar;
begin
  if DepthLimit > LspDepthLimit then DepthLimit := LspDepthLimit;
  Depth := 0;
  Want := wValue;
  repeat
    SkipBlank(P, Stop);
    if P >= Stop then Exit(jsShort);
    if Want in [wName, wFirstName] then begin
      if (Want = wFirstName) and (P^ = '}') then begin
        Inc(P);
        Dec(Depth);
        Want := wNext;
      end else begin
        if P^ <> '"' then Exit(jsBad);
        Result := SkipString(P, Stop);
        if Result <> jsOk then Exit;
        SkipBlank(P, Stop);
        if P >= Stop then Exit(jsShort);
        if P^ <> ':' then Exit(jsBad);
        Inc(P);
        Want := wValue;
        Continue;
      end;
    end else if Want = wNext then begin
      case P^ of
        ',': if Objects[Depth - 1] then Want := wName else Want := wValue;
        '}', ']': begin
          if Objects[Depth - 1] <> (P^ = '}') then Exit(jsBad);
          Dec(Depth);
        end;
      else Exit(jsBad);
      end;
      Inc(P);
    end else begin
      if (Want = wFirstValue) and (P^ = ']') then begin
        Inc(P);
        Dec(Depth);
      end else
        case P^ of
          '"': begin
            Result := SkipString(P, Stop);
            if Result <> jsOk then Exit;
          end;
          '{', '[': begin
            if Depth >= DepthLimit then Exit(jsDeep);
            Objects[Depth] := P^ = '{';
            Inc(Depth);
            if P^ = '{' then Want := wFirstName else Want := wFirstValue;
            Inc(P);
            Continue;
          end;
          '-', '0'..'9', 't', 'f', 'n': begin
            Start := P;
            while (P < Stop) and (P^ in ['-', '+', '.', '0'..'9', 'a'..'z', 'A'..'Z']) do Inc(P);
            // A number or name that reaches the end may go on in the next chunk.
            if P >= Stop then Exit(jsShort);
            if (Start^ in ['t', 'f', 'n']) and
               not (((P - Start = 4) and ((CompareByte(Start^, 'true', 4) = 0) or (CompareByte(Start^, 'null', 4) = 0))) or
                    ((P - Start = 5) and (CompareByte(Start^, 'false', 5) = 0))) then Exit(jsBad);
          end;
        else Exit(jsBad);
        end;
      Want := wNext;
    end;
  until (Depth = 0) and (Want = wNext);
  Result := jsOk;
end;

function ReadName(var P: PAnsiChar; Stop: PAnsiChar; out Name: ShortString): TJsonScan;
var Start: PAnsiChar; N: Integer;
begin
  Name := '';
  SkipBlank(P, Stop);
  if P >= Stop then Exit(jsShort);
  if P^ <> '"' then Exit(jsBad);
  Start := P + 1;
  Result := SkipString(P, Stop);
  if Result <> jsOk then Exit;
  N := P - Start - 1;
  if N <= 255 then SetString(Name, Start, N);
  SkipBlank(P, Stop);
  if P >= Stop then Exit(jsShort);
  if P^ <> ':' then Exit(jsBad);
  Inc(P);
end;

function ReadEnvelope(P, Stop: PAnsiChar; out E: TLspEnvelope): TJsonScan;
var Name: ShortString; Start: PAnsiChar; Text: ShortString; Value: Int64; Code: Integer; Was: TLspEnvelope;
begin
  E := Default(TLspEnvelope);
  SkipBlank(P, Stop);
  if P >= Stop then Exit(jsShort);
  if P^ <> '{' then Exit(jsBad);
  Inc(P);
  SkipBlank(P, Stop);
  if (P < Stop) and (P^ = '}') then Exit(jsOk);
  repeat
    Result := ReadName(P, Stop, Name);
    if Result <> jsOk then Exit;
    if Name = 'method' then E.HasMethod := True
    else if (Name = 'result') or (Name = 'error') then E.HasAnswer := True;
    if E.HasMethod or (E.HasAnswer and E.HasId) then Exit(jsOk);
    SkipBlank(P, Stop);
    Start := P;
    Result := SkipJson(P, Stop);
    if Result <> jsOk then Exit;
    if (Name = 'id') and (P - Start < 20) then begin
      Was := E;
      SetString(Text, Start, P - Start);
      Val(Text, Value, Code);
      E.HasId := (Code = 0) and (Value >= 0) and (Value <= High(Integer));
      if E.HasId then E.Id := Value;
      // Two different IDs: neither can be trusted.
      if Was.HasId and (not E.HasId or (E.Id <> Was.Id)) then Exit(jsBad);
      if E.HasId and E.HasAnswer then Exit(jsOk);
    end;
    SkipBlank(P, Stop);
    if P >= Stop then Exit(jsShort);
    if P^ = '}' then Exit(jsOk);
    if P^ <> ',' then Exit(jsBad);
    Inc(P);
  until False;
end;

function JsonDepth(P, Stop: PAnsiChar): Integer;
var W: TJsonWatch;
begin
  W.Reset;
  W.Read(P, Stop - P);
  Result := W.Deepest;
end;

{ TJsonWatch }

procedure TJsonWatch.Reset;
begin
  Self := Default(TJsonWatch);
end;

procedure TJsonWatch.Take(P: PAnsiChar; Count: Integer);
var Have: Integer;
begin
  Have := Length(FText);
  if Count > 255 - Have then Count := 255 - Have;
  if Count <= 0 then Exit;
  SetLength(FText, Have + Count);
  Move(P^, FText[Have + 1], Count);
end;

procedure TJsonWatch.TakeId;
begin
  FTaking := False;
  // Two different IDs, or one that does not fit: nobody can be named.
  if (Length(FText) = 255) or ((IdText <> '') and (IdText <> FText)) then FStep := wsOdd
  else IdText := FText;
end;

// A value begins here.
procedure TJsonWatch.Item;
begin
  FLast := 0;
  if FFirst = '[' then begin
    Inc(Cost, CostFirstItem);
    FFirst := #0;
  end;
end;

procedure TJsonWatch.EndString;
begin
  FQuoted := False;
  if FRun = 0 then FLast := CostScalar else FLast := CostText + Int64(FRun) + FRun shr 3;
  Inc(Cost, FLast);
  if FDepth <> 1 then Exit;
  if FStep in [wsFirst, wsName] then begin
    FTaking := False;
    FStep := wsColon;
  end else if FStep = wsValue then begin
    FStep := wsNext;
    if FTaking then TakeId;
  end;
end;

procedure TJsonWatch.Read(P: PAnsiChar; Count: Integer);
var Stop, Start: PAnsiChar;
begin
  Stop := P + Count;
  while P < Stop do begin
    if FQuoted then begin
      Start := P;
      if FEscaped then begin
        FEscaped := False;
        Inc(P);
      end;
      while (P < Stop) and (P^ <> '"') and (P^ <> '\') do begin
        if P^ in [#10, #13] then Broken := True;
        Inc(P);
      end;
      Inc(FRun, P - Start);
      if FTaking then Take(Start, P - Start);
      if P = Stop then Exit;
      if FTaking then Take(P, 1);
      if P^ = '"' then EndString
      else begin
        FEscaped := True;
        Inc(FRun);
      end;
      Inc(P);
      Continue;
    end;
    if FScalar then begin
      Start := P;
      while (P < Stop) and (P^ in ['0'..'9', 'a'..'z', 'A'..'Z', '-', '+', '.', '_']) do Inc(P);
      if FTaking then Take(Start, P - Start);
      if P = Stop then Exit;
      FScalar := False;
      if FTaking then TakeId;
    end;
    case P^ of
      ' ', #9, #10, #13: ;
      '"': begin
        Item;
        FQuoted := True;
        FRun := 0;
        if FDepth = 0 then FStep := wsOdd
        else if FDepth = 1 then begin
          FTaking := (FStep in [wsFirst, wsName]) or ((FStep = wsValue) and FIsId);
          if not (FStep in [wsFirst, wsName, wsValue]) then FStep := wsOdd;
          FText := '"';
        end;
      end;
      ':': begin
        if FLast > 0 then begin
          // The string before it was a name, which takes less.
          if FRun > MostName then FRun := MostName;
          Inc(Cost, CostName + 2 * FRun - FLast);
          FLast := 0;
          if FFirst = '{' then Inc(Cost, CostFirstMember);
          FFirst := #0;
        end else if FStep <> wsEnd then Foreign := True;
        if FDepth <= 1 then
          if FStep = wsColon then begin
            FStep := wsValue;
            FIsId := FText = '"id"';
            if FText = '"method"' then HasMethod := True
            else if (FText = '"result"') or (FText = '"error"') then HasAnswer := True;
          end else FStep := wsOdd;
      end;
      ',':
        if FDepth <= 1 then
          if FStep = wsNext then FStep := wsName else FStep := wsOdd;
      '{', '[': begin
        Item;
        FFirst := P^;
        if P^ = '{' then Inc(Cost, CostObject) else Inc(Cost, CostArray);
        if FDepth < LspDepthLimit then FObjects[FDepth] := P^ = '{';
        if FDepth = 0 then begin
          if (FStep = wsStart) and (P^ = '{') then FStep := wsFirst else FStep := wsOdd;
        end else if FDepth = 1 then
          if FStep = wsValue then FStep := wsNext else FStep := wsOdd;
        Inc(FDepth);
        if FDepth > Deepest then Deepest := FDepth;
      end;
      '}', ']': begin
        FFirst := #0;
        if FDepth = 0 then FStep := wsOdd
        else begin
          Dec(FDepth);
          if (FDepth < LspDepthLimit) and (FObjects[FDepth] <> (P^ = '}')) then FStep := wsOdd;
          if FDepth = 0 then
            if FStep in [wsFirst, wsNext] then FStep := wsEnd else FStep := wsOdd;
        end;
      end;
      '0'..'9', 'a'..'z', 'A'..'Z', '-', '+', '.', '_': begin
        Item;
        FScalar := True;
        Inc(Cost, CostScalar);
        if FDepth <= 1 then begin
          FTaking := (FStep = wsValue) and FIsId;
          FText := '';
          if FStep = wsValue then FStep := wsNext else FStep := wsOdd;
        end;
        Continue;
      end;
    else
      if (P^ = '''') and (FStep <> wsEnd) then Foreign := True;
      FStep := wsOdd;
    end;
    Inc(P);
  end;
end;

function TJsonWatch.Whole: Boolean;
begin
  Result := (FStep = wsEnd) and not FQuoted;
end;

function TJsonWatch.Unsure: Boolean;
begin
  Result := Foreign or (Broken and not Whole);
end;

function TJsonWatch.IdNumber(out Id: Int64): Boolean;
var C: AnsiChar; Code: Integer;
begin
  Id := 0;
  if IdText = '' then Exit(False);
  for C in IdText do if not (C in ['0'..'9', '-']) then Exit(False);
  Val(IdText, Id, Code);
  Result := Code = 0;
end;

{ TLspFramer }

const
  // Servers put the ID first, or after "jsonrpc". The first look settles nearly
  // every message; the second allows for a server that writes more before it.
  FirstPeek = 256;
  SecondPeek = LspLastPeek;
  ApartSize = 64 * 1024;

constructor TLspFramer.Create;
begin
  inherited Create;
  SetLength(FHead, 1024);
end;

function TLspFramer.Wanted: Boolean;
begin
  Result := True;
end;

function TLspFramer.Keep: Boolean;
begin
  Result := True;
end;

function TLspFramer.Apart: Boolean;
begin
  Result := False;
end;

procedure TLspFramer.ApartFrame(var Text: ILspText);
begin
end;

procedure TLspFramer.Started;
begin
end;

procedure TLspFramer.TooLong;
begin
  Malformed;
end;

procedure TLspFramer.Skipped(Size: Integer);
begin
end;

procedure TLspFramer.Malformed;
begin
end;

function TLspFramer.InSideBody: Boolean;
begin
  Result := FInBody and (FRoute in [frSide, frSkip]);
end;

function TLspFramer.Held: Integer;
begin
  Result := FHeadLen + Length(FBody);
  if FApart <> nil then Inc(Result, FApart.FReady)
  else if FText <> nil then Inc(Result, FText.Size);
end;

// A blank line stands at the end of FHead[1..FHeadLen]. Lines may end in CR LF, LF
// or a lone CR, since a program can print a line of its own in front of a message.
// CR LF CR LF always ends a header. A blank line with a lone LF in it does so only
// behind a Content-Length line, else it belongs to such printed text. A body is
// never searched for headers, unless the length of its own could not be read.
procedure TLspFramer.EndHeader(Strict: Boolean);
const Name = 'content-length:';
var I, First: Integer; Size: Int64; Head: String; Seen: Boolean;

  // The number from First up to the end of its line.
  function Number: Int64;
  var Last: Integer; Value: String;
  begin
    Last := First;
    while (Last <= Length(Head)) and not (Head[Last] in [#13, #10]) do Inc(Last);
    Value := Trim(Copy(Head, First, Last - First));
    if TryStrToInt64(Value, Result) then Exit;
    // More digits than an integer has is still a length.
    Result := High(Int64);
    if Value = '' then Result := -1;
    for Last := 1 to Length(Value) do if not (Value[Last] in ['0'..'9']) then Result := -1;
  end;

begin
  Head := LowerCase(Copy(FHead, 1, FHeadLen));
  FHeadLen := 0;
  Size := -1;
  Seen := False;
  I := 0;
  repeat
    I := Pos(Name, Head, I + 1);
    if I = 0 then Break;
    if (I > 1) and not (Head[I - 1] in [#13, #10]) then Continue;
    Seen := True;
    First := I + Length(Name);
    Size := Number;
  until False;
  if (Size < 0) and FResync then begin
    // After a bad header the unread body runs into the next header, on the same
    // line. Servers escape line breaks inside JSON, so the last name counts.
    First := 0;
    repeat
      I := Pos(Name, Head, I + 1);
      if I > 0 then First := I + Length(Name);
    until I = 0;
    if First > 0 then Size := Number;
  end;
  FResync := (Size < 0) or (Size > High(Integer));
  // A length that cannot be read may belong to a reply, so somebody must be told.
  if (Size > High(Integer)) or ((Size < 0) and Seen) then TooLong
  else if (Size < 0) and Strict then Malformed;
  if FResync then Exit;
  FNeed := Size;
  FHave := 0;
  FRoute := frUnknown;
  FPeekAt := FirstPeek;
  FInBody := True;
  Watch.Reset;
  Watching := True;
  Starved := False;
  Started;
  if FNeed = 0 then EndBody;
end;

// A header can announce any length, so storage follows what has arrived.
// False if there is no memory.
function TLspFramer.Reserve(Count: Integer): Boolean;
var Size: Int64;
begin
  Result := True;
  if Length(FBody) >= Count then Exit;
  Size := Int64(Length(FBody)) * 2;
  if Size < 64 * 1024 then Size := 64 * 1024;
  if Size < Count then Size := Count;
  if Size > FNeed then Size := FNeed;
  try SetLength(FBody, Size) except on EOutOfMemory do Result := False end;
end;

procedure TLspFramer.EndBody;
var Body: String; Text: ILspText; Done: TFrameRoute;
begin
  FInBody := False;
  Done := FRoute;
  Body := FBody;
  FBody := '';
  Text := FText;
  FText := nil;
  FApart := nil;
  case Done of
    frSkip: Skipped(FNeed);
    frSide: SideFrame(Text);
  else
    if Text <> nil then ApartFrame(Text)
    else Frame(Body); // or an empty body, which has no owner
  end;
end;

procedure TLspFramer.Feed(P: PAnsiChar; Count: Integer);
var N: Integer;
begin
  while Count > 0 do begin
    if not FInBody then begin
      if FHeadLen = Length(FHead) then SetLength(FHead, 2 * Length(FHead));
      Inc(FHeadLen);
      FHead[FHeadLen] := P^;
      Inc(P);
      Dec(Count);
      if (FHead[FHeadLen] = #10) and (((FHeadLen >= 2) and (FHead[FHeadLen - 1] = #10)) or
         ((FHeadLen >= 3) and (FHead[FHeadLen - 1] = #13) and (FHead[FHeadLen - 2] = #10))) then
        EndHeader((FHeadLen >= 4) and (FHead[FHeadLen - 1] = #13) and (FHead[FHeadLen - 3] = #13))
      else if FHeadLen >= LspHeaderLimit then begin
        // No header is this long. Keep the end, where the next one may begin.
        Move(FHead[FHeadLen - 255], FHead[1], 256);
        FHeadLen := 256;
        if not FResync then Malformed;
        FResync := True;
      end;
      Continue;
    end;
    N := FNeed - FHave;
    if N > Count then N := Count;
    if (FRoute = frSide) and not Wanted then FRoute := frSkip
    else if (FRoute in [frUnknown, frMain]) and not Keep then FRoute := frSkip;
    if FRoute = frSkip then begin
      FBody := '';
      FApart := nil;
      FText := nil;
    end else if FRoute = frSide then Move(P^, FText.Data[FHave], N)
    else if FApart <> nil then begin
      if FApart.Reach(FHave + N) then Move(P^, FText.Data[FHave], N)
      else begin
        Starved := True;
        FRoute := frSkip;
        FApart := nil;
        FText := nil;
      end;
    end
    else begin
      if (FRoute = frUnknown) and (N > FPeekAt - FHave) then N := FPeekAt - FHave;
      if Reserve(FHave + N) then Move(P^, FBody[FHave + 1], N)
      else begin
        Starved := True;
        FRoute := frSkip;
        FBody := '';
      end;
    end;
    if Watching then Watch.Read(P, N);
    Inc(FHave, N);
    Inc(P, N);
    Dec(Count, N);
    if (FRoute = frUnknown) and ((FHave = FNeed) or (FHave = FPeekAt)) then begin
      if FApart <> nil then FRoute := Route(FText.Data, FHave, FNeed)
      else FRoute := Route(PAnsiChar(FBody), FHave, FNeed);
      if FRoute = frUnknown then
        if FPeekAt = FirstPeek then FPeekAt := SecondPeek else FPeekAt := FNeed;
      if FRoute = frSide then begin
        // Its size was accepted, so it gets the whole block at once.
        if FApart <> nil then FApart := nil // it is complete
        else begin
          FText := NewLspText(FNeed);
          if FText <> nil then Move(FBody[1], FText.Data^, FHave)
          else begin
            Starved := True;
            FRoute := frSkip;
          end;
        end;
        Watching := False;
        FBody := '';
      end else if (FNeed > ApartSize) and (FHave < FNeed) and
         ((FRoute = frMain) or ((FRoute = frUnknown) and (FPeekAt = FNeed))) and Apart then begin
        FApart := NewSpace(FNeed);
        FText := FApart;
        if (FApart <> nil) and FApart.Reach(FHave) then begin
          Move(FBody[1], FText.Data^, FHave);
          FBody := '';
        end else begin
          FApart := nil;
          FText := nil; // then it is stored like any other
        end;
      end;
    end;
    if FHave = FNeed then EndBody;
  end;
end;

end.
