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
  LspFrameLimit = 256 * 1024 * 1024;
  // The JSON parser and the tree's destructor recurse once for each level.
  LspDepthLimit = 512;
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

  // The text of one graph reply, taken straight from the system. The FPC heap
  // returns a block to the thread that allocated it, and the reader could keep
  // megabytes that way until the server's next message.
  ILspText = interface
    function Data: PAnsiChar;
    function Size: Integer;
  end;

  // Feed takes pipe data in any fragmentation. At most one body and one header
  // are held at a time.
  TLspFramer = class
  private
    FHead: String;
    FHeadLen: Integer;
    FBody: String;
    FText: ILspText; // in place of FBody for a graph reply
    FHave, FNeed, FPeekAt: Integer;
    FRoute: TFrameRoute;
    FInBody, FResync: Boolean;
    procedure BeginBody;
    procedure EndBody;
    procedure Reserve(Count: Integer);
  protected
    // Whose body this is, from its first Have bytes. frUnknown asks for more;
    // it is not allowed once Have = Need. frSkip drops the body.
    function Route(P: PAnsiChar; Have, Need: Integer): TFrameRoute; virtual; abstract;
    // Asked before more of a frSide body is stored. False drops the rest.
    function Wanted: Boolean; virtual;
    procedure Frame(var Body: String); virtual; abstract;
    procedure SideFrame(const Text: ILspText); virtual; abstract;
    // A frSkip body has been read to its end.
    procedure Skipped(Size: Integer); virtual;
    procedure Malformed; virtual;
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
// Nil if there is no memory.
function NewLspText(Size: Integer): ILspText;

implementation

type
  TLspText = class(TInterfacedObject, ILspText)
  private
    FData: Pointer;
    FSize: Integer;
  public
    destructor Destroy; override;
    function Data: PAnsiChar;
    function Size: Integer;
  end;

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

function NewLspText(Size: Integer): ILspText;
var Text: TLspText;
begin
  Text := TLspText.Create;
  Result := Text;
  Text.FSize := Size;
  Text.FData := VirtualAlloc(nil, Size, MEM_RESERVE or MEM_COMMIT, PAGE_READWRITE);
  if Text.FData = nil then Result := nil;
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
var Name: ShortString; Start: PAnsiChar; Text: ShortString; Value: Int64; Code: Integer;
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
      SetString(Text, Start, P - Start);
      Val(Text, Value, Code);
      E.HasId := (Code = 0) and (Value >= 0) and (Value <= High(Integer));
      if E.HasId then E.Id := Value;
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
var Depth: Integer;
begin
  Result := 0;
  Depth := 0;
  while P < Stop do begin
    case P^ of
      '"': begin
        SkipString(P, Stop);
        Continue;
      end;
      '{', '[': begin
        Inc(Depth);
        if Depth > Result then Result := Depth;
      end;
      '}', ']': Dec(Depth);
    end;
    Inc(P);
  end;
end;

{ TLspFramer }

const
  // Servers put the ID first, or after "jsonrpc". The first look settles nearly
  // every message; the second allows for a server that writes more before it.
  FirstPeek = 256;
  SecondPeek = 16 * 1024;

constructor TLspFramer.Create;
begin
  inherited Create;
  SetLength(FHead, 1024);
end;

function TLspFramer.Wanted: Boolean;
begin
  Result := True;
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
  if FText <> nil then Inc(Result, FText.Size);
end;

// Reads the length from the finished header in FHead[1..FHeadLen].
procedure TLspFramer.BeginBody;
const Name = 'Content-Length:';
var I, First: Integer; Size: Int64; Value: String;
begin
  Size := -1;
  First := 1;
  for I := 1 to FHeadLen - 1 do
    if (FHead[I] = #13) and (FHead[I + 1] = #10) then begin
      if SameText(Copy(FHead, First, Length(Name)), Name) then begin
        Value := Trim(Copy(FHead, First + Length(Name), I - First - Length(Name)));
        if not TryStrToInt64(Value, Size) then Size := -1;
      end;
      First := I + 2;
    end;
  if (Size < 0) and FResync then begin
    // After a bad header the unread body runs into the next header, on the same
    // line. Servers escape line breaks inside JSON, so the last name counts.
    Value := LowerCase(Copy(FHead, 1, FHeadLen - 4));
    First := 0;
    repeat
      I := Pos(LowerCase(Name), Value, First + 1);
      if I > 0 then First := I;
    until I = 0;
    if (First > 0) and not TryStrToInt64(Trim(Copy(Value, First + Length(Name), MaxInt)), Size) then Size := -1;
  end;
  FHeadLen := 0;
  FResync := (Size < 0) or (Size > High(Integer));
  if FResync then begin
    Malformed;
    Exit;
  end;
  FNeed := Size;
  FHave := 0;
  FRoute := frUnknown;
  FPeekAt := FirstPeek;
  FInBody := True;
  if FNeed = 0 then EndBody;
end;

// A header can announce any length, so storage follows what has arrived.
procedure TLspFramer.Reserve(Count: Integer);
var Size: Int64;
begin
  if Length(FBody) >= Count then Exit;
  Size := Int64(Length(FBody)) * 2;
  if Size < 64 * 1024 then Size := 64 * 1024;
  if Size < Count then Size := Count;
  if Size > FNeed then Size := FNeed;
  SetLength(FBody, Size);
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
  case Done of
    frSkip: Skipped(FNeed);
    frSide: SideFrame(Text);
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
      if (FHeadLen >= 4) and (FHead[FHeadLen] = #10) and (FHead[FHeadLen - 1] = #13) and
         (FHead[FHeadLen - 2] = #10) and (FHead[FHeadLen - 3] = #13) then BeginBody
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
    if (FRoute = frSide) and not Wanted then FRoute := frSkip;
    if FRoute = frSkip then begin
      FBody := '';
      FText := nil;
    end else if FRoute = frSide then Move(P^, FText.Data[FHave], N)
    else begin
      if (FRoute = frUnknown) and (N > FPeekAt - FHave) then N := FPeekAt - FHave;
      Reserve(FHave + N);
      Move(P^, FBody[FHave + 1], N);
    end;
    Inc(FHave, N);
    Inc(P, N);
    Dec(Count, N);
    if (FRoute = frUnknown) and ((FHave = FNeed) or (FHave = FPeekAt)) then begin
      FRoute := Route(PAnsiChar(FBody), FHave, FNeed);
      if FRoute = frUnknown then
        if FPeekAt = FirstPeek then FPeekAt := SecondPeek else FPeekAt := FNeed;
      if FRoute = frSide then begin
        // Its size was accepted, so it gets the whole block at once.
        FText := NewLspText(FNeed);
        if FText = nil then FRoute := frSkip else Move(FBody[1], FText.Data^, FHave);
        FBody := '';
      end;
    end;
    if FHave = FNeed then EndBody;
  end;
end;

end.
