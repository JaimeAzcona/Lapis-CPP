// SPDX-License-Identifier: GPL-2.0-or-later
// Streaming VT screen. All coordinates are zero based.
unit TerminalScreen;
{$mode delphi}{$H+}
interface
uses SysUtils, Math;

const
  DefaultTerminalColor = -1;
  TrueColorFlag = $1000000;
  AttrBold = 1;
  AttrUnderline = 2;
  AttrInverse = 4;
  AttrFaint = 8;
  AttrItalic = 16;
  MaxHistoryLines = 5000;
  MaxHistoryCells = 500000;
  MaxTerminalCols = 400;
  MaxTerminalRows = 200;

type
  TTerminalCell = record
    Text: UTF8String;
    Fore, Back, Attr: Integer;
    Width: Byte; // 0 is the continuation of a two-cell character
  end;
  TTerminalLine = array of TTerminalCell;
  TTerminalLines = array of TTerminalLine;
  TTerminalBuffer = record
    Lines: TTerminalLines;
    X, Y, SavedX, SavedY, Top, Bottom: Integer;
    SavedFore, SavedBack, SavedAttr: Integer;
    WrapPending: Boolean;
  end;
  PTerminalBuffer = ^TTerminalBuffer;
  TVTState = (vtGround, vtEscape, vtCSI, vtString, vtStringEscape, vtIgnoreEscape);
  TTerminalReply = procedure(const Data: RawByteString) of object;

  TTerminalScreen = class
  private
    FPrimary, FAlternate: TTerminalBuffer;
    FHistory: TTerminalLines;
    FHistoryStart, FHistoryCount, FHistoryLimit: Integer;
    FCols, FRows, FFore, FBack, FAttr: Integer;
    FAlt, FVisible, FAppCursor, FBracketPaste, FAutoWrap: Boolean;
    FState: TVTState;
    FSequence: RawByteString;
    FStringIsOSC, FPrivate, FOverflow: Boolean;
    FUtfValue, FUtfNeed, FUtfMin: Integer;
    FReply: TTerminalReply;
    function Buffer: PTerminalBuffer;
    function Blank: TTerminalCell;
    function NewLine: TTerminalLine;
    procedure InitBuffer(var B: TTerminalBuffer);
    procedure ClearHistory;
    procedure Remember(const Line: TTerminalLine);
    procedure Scroll(Top, Bottom, Amount: Integer);
    procedure Index(Reverse: Boolean);
    procedure ClearCell(var Line: TTerminalLine; X: Integer);
    procedure Put(Code: Integer);
    procedure SaveCursor;
    procedure RestoreCursor;
    procedure CSI(Final: AnsiChar);
    procedure ByteIn(C: Byte);
    procedure Ground(C: Byte);
    procedure SGR(const P: array of Integer; Count: Integer);
    function LineAt(Y: Integer): TTerminalLine;
  public
    constructor Create(Cols, Rows: Integer);
    procedure Resize(Cols, Rows: Integer);
    procedure Reset;
    procedure Feed(const Data: RawByteString);
    function Cell(X, Y: Integer): TTerminalCell;
    // History rows precede the active screen. Alternate screen has no history.
    function DisplayCell(X, Y: Integer): TTerminalCell;
    function DisplayText(FirstX, FirstY, LastX, LastY: Integer): UTF8String;
    property Cols: Integer read FCols;
    property Rows: Integer read FRows;
    function CursorX: Integer;
    function CursorY: Integer;
    function HistoryCount: Integer;
    property CursorVisible: Boolean read FVisible;
    property ApplicationCursor: Boolean read FAppCursor;
    property BracketedPaste: Boolean read FBracketPaste;
    property Alternate: Boolean read FAlt;
    property OnReply: TTerminalReply read FReply write FReply;
  end;

function TerminalWidth(Code: Integer): Integer;

implementation

function CodeUTF8(Code: Integer): UTF8String;
begin
  if Code < $80 then Result := AnsiChar(Code)
  else if Code < $800 then Result := AnsiChar($C0 or (Code shr 6)) + AnsiChar($80 or (Code and 63))
  else if Code < $10000 then Result := AnsiChar($E0 or (Code shr 12)) +
    AnsiChar($80 or ((Code shr 6) and 63)) + AnsiChar($80 or (Code and 63))
  else Result := AnsiChar($F0 or (Code shr 18)) + AnsiChar($80 or ((Code shr 12) and 63)) +
    AnsiChar($80 or ((Code shr 6) and 63)) + AnsiChar($80 or (Code and 63));
end;

procedure TTerminalScreen.ClearCell(var Line: TTerminalLine; X: Integer);
begin
  if (X < 0) or (X >= Length(Line)) then Exit;
  if (Line[X].Width = 0) and (X > 0) then Line[X - 1] := Blank;
  if (Line[X].Width = 2) and (X + 1 < Length(Line)) then Line[X + 1] := Blank;
  Line[X] := Blank;
end;

procedure TTerminalScreen.Index(Reverse: Boolean);
var B: PTerminalBuffer;
begin
  B := Buffer;
  B^.WrapPending := False;
  if Reverse then begin
    if B^.Y = B^.Top then Scroll(B^.Top, B^.Bottom, -1)
    else B^.Y := Max(0, B^.Y - 1);
  end else begin
    if B^.Y = B^.Bottom then Scroll(B^.Top, B^.Bottom, 1)
    else B^.Y := Min(FRows - 1, B^.Y + 1);
  end;
end;

procedure TTerminalScreen.Put(Code: Integer);
var B: PTerminalBuffer; W, X: Integer; C: TTerminalCell;
begin
  B := Buffer;
  W := TerminalWidth(Code);
  if W = 0 then begin
    X := B^.X - 1;
    if B^.WrapPending then X := B^.X;
    if X < 0 then Exit;
    if B^.Lines[B^.Y][X].Width = 0 then Dec(X);
    if (X >= 0) and (Length(B^.Lines[B^.Y][X].Text) < 32) then
      B^.Lines[B^.Y][X].Text := B^.Lines[B^.Y][X].Text + CodeUTF8(Code);
    Exit;
  end;
  if B^.WrapPending and FAutoWrap then begin B^.X := 0; Index(False) end;
  B^.WrapPending := False;
  if (W = 2) and (B^.X = FCols - 1) then begin
    if FAutoWrap then begin B^.X := 0; Index(False) end
    else W := 1;
  end;
  ClearCell(B^.Lines[B^.Y], B^.X);
  if W = 2 then ClearCell(B^.Lines[B^.Y], B^.X + 1);
  C := Blank;
  C.Text := CodeUTF8(Code); C.Width := W;
  B^.Lines[B^.Y][B^.X] := C;
  if W = 2 then begin
    C.Text := ''; C.Width := 0;
    B^.Lines[B^.Y][B^.X + 1] := C;
  end;
  if B^.X + W >= FCols then begin B^.X := FCols - 1; B^.WrapPending := True end
  else Inc(B^.X, W);
end;

procedure TTerminalScreen.SaveCursor;
var B: PTerminalBuffer;
begin
  B := Buffer;
  B^.SavedX := B^.X; B^.SavedY := B^.Y;
  B^.SavedFore := FFore; B^.SavedBack := FBack; B^.SavedAttr := FAttr;
end;

procedure TTerminalScreen.RestoreCursor;
var B: PTerminalBuffer;
begin
  B := Buffer;
  B^.X := EnsureRange(B^.SavedX, 0, FCols - 1);
  B^.Y := EnsureRange(B^.SavedY, 0, FRows - 1);
  FFore := B^.SavedFore; FBack := B^.SavedBack; FAttr := B^.SavedAttr;
  B^.WrapPending := False;
end;

procedure TTerminalScreen.SGR(const P: array of Integer; Count: Integer);
var I, V, Color: Integer;
begin
  I := 0;
  while I < Count do begin
    V := P[I];
    case V of
      0: begin FFore := -1; FBack := -1; FAttr := 0 end;
      1: FAttr := FAttr or AttrBold;
      2: FAttr := FAttr or AttrFaint;
      3: FAttr := FAttr or AttrItalic;
      4: FAttr := FAttr or AttrUnderline;
      7: FAttr := FAttr or AttrInverse;
      22: FAttr := FAttr and not (AttrBold or AttrFaint);
      23: FAttr := FAttr and not AttrItalic;
      24: FAttr := FAttr and not AttrUnderline;
      27: FAttr := FAttr and not AttrInverse;
      30..37: FFore := V - 30;
      40..47: FBack := V - 40;
      90..97: FFore := V - 90 + 8;
      100..107: FBack := V - 100 + 8;
      39: FFore := -1;
      49: FBack := -1;
      38, 48: begin
        Color := -1;
        if (I + 2 < Count) and (P[I + 1] = 5) then begin
          if (P[I + 2] >= 0) and (P[I + 2] <= 255) then Color := P[I + 2];
          Inc(I, 2);
        end else if (I + 4 < Count) and (P[I + 1] = 2) then begin
          if (P[I + 2] <= 255) and (P[I + 3] <= 255) and (P[I + 4] <= 255) then
            Color := TrueColorFlag or (P[I + 2] shl 16) or (P[I + 3] shl 8) or P[I + 4];
          Inc(I, 4);
        end;
        if Color >= 0 then begin
          if V = 38 then FFore := Color else FBack := Color;
        end;
      end;
    end;
    Inc(I);
  end;
end;

function TerminalWidth(Code: Integer): Integer;
begin
  if (Code >= $300) and (Code <= $36F) or (Code >= $1AB0) and (Code <= $1AFF) or
    (Code >= $1DC0) and (Code <= $1DFF) or (Code >= $20D0) and (Code <= $20FF) or
    (Code >= $FE00) and (Code <= $FE0F) or (Code >= $FE20) and (Code <= $FE2F) or
    (Code >= $E0100) and (Code <= $E01EF) then Exit(0);
  if (Code >= $1100) and ((Code <= $115F) or (Code = $2329) or (Code = $232A) or
    (Code >= $2E80) and (Code <= $A4CF) and (Code <> $303F) or
    (Code >= $AC00) and (Code <= $D7A3) or (Code >= $F900) and (Code <= $FAFF) or
    (Code >= $FE10) and (Code <= $FE19) or (Code >= $FE30) and (Code <= $FE6F) or
    (Code >= $FF00) and (Code <= $FF60) or (Code >= $FFE0) and (Code <= $FFE6) or
    (Code >= $1F300) and (Code <= $1FAFF) or (Code >= $20000) and (Code <= $3FFFD)) then Exit(2);
  Result := 1;
end;

constructor TTerminalScreen.Create(Cols, Rows: Integer);
begin
  inherited Create;
  FCols := EnsureRange(Cols, 2, MaxTerminalCols);
  FRows := EnsureRange(Rows, 1, MaxTerminalRows);
  FFore := -1; FBack := -1;
  FVisible := True; FAutoWrap := True;
  InitBuffer(FPrimary); InitBuffer(FAlternate);
  FHistoryLimit := Min(MaxHistoryLines, MaxHistoryCells div FCols);
  SetLength(FHistory, FHistoryLimit);
end;

procedure TTerminalScreen.Reset;
begin
  FAlt := False; FVisible := True; FAppCursor := False; FBracketPaste := False;
  FAutoWrap := True; FState := vtGround; FSequence := ''; FOverflow := False;
  FUtfNeed := 0; FFore := -1; FBack := -1; FAttr := 0;
  ClearHistory;
  InitBuffer(FPrimary); InitBuffer(FAlternate);
end;

function TTerminalScreen.Buffer: PTerminalBuffer;
begin
  if FAlt then Result := @FAlternate else Result := @FPrimary;
end;

function TTerminalScreen.Blank: TTerminalCell;
begin
  Result.Text := ' '; Result.Fore := FFore; Result.Back := FBack;
  Result.Attr := FAttr; Result.Width := 1;
end;

function TTerminalScreen.NewLine: TTerminalLine;
var I: Integer; C: TTerminalCell;
begin
  SetLength(Result, FCols);
  C := Blank;
  for I := 0 to FCols - 1 do Result[I] := C;
end;

procedure TTerminalScreen.InitBuffer(var B: TTerminalBuffer);
var I: Integer;
begin
  B := Default(TTerminalBuffer);
  B.Bottom := FRows - 1; B.SavedFore := -1; B.SavedBack := -1;
  SetLength(B.Lines, FRows);
  for I := 0 to FRows - 1 do B.Lines[I] := NewLine;
end;

procedure TTerminalScreen.ClearHistory;
var I: Integer;
begin
  for I := 0 to High(FHistory) do FHistory[I] := nil;
  FHistoryStart := 0; FHistoryCount := 0;
end;

procedure TTerminalScreen.Remember(const Line: TTerminalLine);
var At: Integer;
begin
  if FHistoryLimit = 0 then Exit;
  if FHistoryCount = FHistoryLimit then begin
    At := FHistoryStart;
    FHistoryStart := (FHistoryStart + 1) mod FHistoryLimit;
  end else begin
    At := (FHistoryStart + FHistoryCount) mod FHistoryLimit;
    Inc(FHistoryCount);
  end;
  FHistory[At] := Line;
end;

procedure TTerminalScreen.Scroll(Top, Bottom, Amount: Integer);
var B: PTerminalBuffer; I, K, N: Integer;
begin
  B := Buffer;
  if (Top < 0) or (Bottom >= FRows) or (Top > Bottom) then Exit;
  N := Min(Abs(Amount), Bottom - Top + 1);
  if Amount > 0 then begin
    for K := 1 to N do begin
      if not FAlt and (Top = 0) and (Bottom = FRows - 1) then Remember(B^.Lines[Top]);
      for I := Top to Bottom - 1 do B^.Lines[I] := B^.Lines[I + 1];
      B^.Lines[Bottom] := NewLine;
    end;
  end else if Amount < 0 then
    while N > 0 do begin
      for I := Bottom downto Top + 1 do B^.Lines[I] := B^.Lines[I - 1];
      B^.Lines[Top] := NewLine;
      Dec(N);
    end;
end;

procedure TTerminalScreen.Resize(Cols, Rows: Integer);
var OldCols, I, J, X, Keep, Limit: Integer; Old: TTerminalLines;
  procedure ResizeBuffer(var B: TTerminalBuffer; Primary: Boolean);
  var L: TTerminalLines; Y, X, Offset: Integer;
  begin
    L := B.Lines;
    // Discard rows below the cursor first. Keep the prompt visible and save
    // displaced primary lines even while an alternate-screen app is active.
    Offset := Max(0, B.Y + 1 - FRows);
    if Primary then
      for Y := 0 to Offset - 1 do Remember(L[Y]);
    Dec(B.Y, Offset);
    B.SavedY := EnsureRange(B.SavedY - Offset, 0, FRows - 1);
    SetLength(B.Lines, 0);
    SetLength(B.Lines, FRows);
    for Y := 0 to FRows - 1 do begin
      B.Lines[Y] := NewLine;
      if Y + Offset < Length(L) then begin
        for X := 0 to Min(FCols, OldCols) - 1 do B.Lines[Y][X] := L[Y + Offset][X];
        if B.Lines[Y][FCols - 1].Width = 2 then B.Lines[Y][FCols - 1] := Blank;
      end;
    end;
    // At a pending wrap the next character logically follows the last cell.
    if B.WrapPending and FAutoWrap and (FCols > OldCols) then Inc(B.X);
    if FCols <> OldCols then B.WrapPending := False;
    B.X := EnsureRange(B.X, 0, FCols - 1);
    B.SavedX := EnsureRange(B.SavedX, 0, FCols - 1);
    B.Top := 0; B.Bottom := FRows - 1;
  end;
begin
  Cols := EnsureRange(Cols, 2, MaxTerminalCols);
  Rows := EnsureRange(Rows, 1, MaxTerminalRows);
  if (Cols = FCols) and (Rows = FRows) then Exit;
  OldCols := FCols;
  FCols := Cols; FRows := Rows;
  ResizeBuffer(FPrimary, True); ResizeBuffer(FAlternate, False);
  if OldCols <> FCols then begin
    Old := FHistory;
    SetLength(FHistory, 0);
    Limit := Min(MaxHistoryLines, MaxHistoryCells div FCols);
    SetLength(FHistory, Limit);
    Keep := Min(FHistoryCount, Limit);
    for I := 0 to Keep - 1 do begin
      J := (FHistoryStart + FHistoryCount - Keep + I) mod FHistoryLimit;
      FHistory[I] := NewLine;
      for X := 0 to Min(FCols, Length(Old[J])) - 1 do FHistory[I][X] := Old[J][X];
      if FHistory[I][FCols - 1].Width = 2 then FHistory[I][FCols - 1] := Blank;
    end;
    FHistoryLimit := Limit; FHistoryStart := 0; FHistoryCount := Keep;
  end;
end;

procedure TTerminalScreen.CSI(Final: AnsiChar);
var
  P: array[0..31] of Integer;
  B: PTerminalBuffer;
  I, N, V, X, Y, K, Count, Start, Finish: Integer;
  S: RawByteString;
  PrivateMode: Boolean;
  function Param(Index, DefaultValue: Integer): Integer;
  begin
    if (Index >= N) or (P[Index] = 0) then Result := DefaultValue else Result := P[Index];
  end;
  procedure EraseLine(Row, FromX, ToX: Integer);
  var J: Integer;
  begin
    if (Row < 0) or (Row >= FRows) then Exit;
    for J := Max(0, FromX) to Min(FCols - 1, ToX) do ClearCell(B^.Lines[Row], J);
  end;
  procedure Normalize(Row: Integer);
  var J: Integer;
  begin
    for J := 0 to FCols - 1 do
      if B^.Lines[Row][J].Width = 0 then begin
        if (J = 0) or (B^.Lines[Row][J - 1].Width <> 2) then B^.Lines[Row][J] := Blank;
      end else if B^.Lines[Row][J].Width = 2 then
        if (J = FCols - 1) or (B^.Lines[Row][J + 1].Width <> 0) then B^.Lines[Row][J] := Blank;
  end;
begin
  if FOverflow then Exit;
  S := FSequence;
  PrivateMode := (Length(S) > 0) and (S[1] = '?');
  if (Length(S) > 0) and (S[1] in ['?', '>', '=']) then Delete(S, 1, 1);
  FillChar(P, SizeOf(P), 0);
  N := 1;
  for I := 1 to Length(S) do
    case S[I] of
      '0'..'9': P[N - 1] := Min(100000, P[N - 1] * 10 + Ord(S[I]) - Ord('0'));
      ';', ':': begin if N = Length(P) then Exit; Inc(N) end;
    else Exit;
    end;
  B := Buffer;
  V := Param(0, 1);
  case Final of
    'A': B^.Y := Max(0, B^.Y - V);
    'B', 'e': B^.Y := Min(FRows - 1, B^.Y + V);
    'C', 'a': B^.X := Min(FCols - 1, B^.X + V);
    'D': B^.X := Max(0, B^.X - V);
    'E': begin B^.Y := Min(FRows - 1, B^.Y + V); B^.X := 0 end;
    'F': begin B^.Y := Max(0, B^.Y - V); B^.X := 0 end;
    'G', #96: B^.X := EnsureRange(V - 1, 0, FCols - 1);
    'd': B^.Y := EnsureRange(V - 1, 0, FRows - 1);
    'H', 'f': begin
      B^.Y := EnsureRange(V - 1, 0, FRows - 1);
      B^.X := EnsureRange(Param(1, 1) - 1, 0, FCols - 1);
    end;
    'J': case P[0] of
      0: begin EraseLine(B^.Y, B^.X, FCols - 1);
        for Y := B^.Y + 1 to FRows - 1 do EraseLine(Y, 0, FCols - 1) end;
      1: begin for Y := 0 to B^.Y - 1 do EraseLine(Y, 0, FCols - 1);
        EraseLine(B^.Y, 0, B^.X) end;
      2: for Y := 0 to FRows - 1 do EraseLine(Y, 0, FCols - 1);
      3: if not FAlt then ClearHistory;
    end;
    'K': case P[0] of
      0: EraseLine(B^.Y, B^.X, FCols - 1);
      1: EraseLine(B^.Y, 0, B^.X);
      2: EraseLine(B^.Y, 0, FCols - 1);
    end;
    '@', 'P', 'X': begin
      Count := Min(V, FCols - B^.X);
      X := B^.X; Y := B^.Y;
      if Final = '@' then begin
        for K := FCols - 1 downto X + Count do B^.Lines[Y][K] := B^.Lines[Y][K - Count];
        EraseLine(Y, X, X + Count - 1);
      end else if Final = 'P' then begin
        for K := X to FCols - Count - 1 do B^.Lines[Y][K] := B^.Lines[Y][K + Count];
        EraseLine(Y, FCols - Count, FCols - 1);
      end else EraseLine(Y, X, X + Count - 1);
      Normalize(Y);
    end;
    'L', 'M': if (B^.Y >= B^.Top) and (B^.Y <= B^.Bottom) then
      if Final = 'L' then Scroll(B^.Y, B^.Bottom, -V) else Scroll(B^.Y, B^.Bottom, V);
    'S': Scroll(B^.Top, B^.Bottom, V);
    'T': Scroll(B^.Top, B^.Bottom, -V);
    'r': if not PrivateMode then begin
      Start := Param(0, 1) - 1; Finish := Param(1, FRows) - 1;
      if (Start >= 0) and (Finish < FRows) and (Start < Finish) then begin
        B^.Top := Start; B^.Bottom := Finish; B^.X := 0; B^.Y := 0;
      end;
    end;
    'm': SGR(P, N);
    's': SaveCursor;
    'u': RestoreCursor;
    'h', 'l': if PrivateMode then
      for I := 0 to N - 1 do
        case P[I] of
          1: FAppCursor := Final = 'h';
          7: FAutoWrap := Final = 'h';
          25: FVisible := Final = 'h';
          47, 1047, 1049: begin
            if (Final = 'h') and not FAlt then begin
              if P[I] = 1049 then SaveCursor;
              FAlt := True;
              InitBuffer(FAlternate);
            end else if (Final = 'l') and FAlt then begin
              FAlt := False;
              if P[I] = 1049 then RestoreCursor;
            end;
          end;
          2004: FBracketPaste := Final = 'h';
        end;
    'n': if Assigned(FReply) then begin
      if P[0] = 5 then FReply(#27'[0n')
      else if P[0] = 6 then FReply(#27'[' + IntToStr(B^.Y + 1) + ';' + IntToStr(B^.X + 1) + 'R');
    end;
    'c': if Assigned(FReply) then FReply(#27'[?1;2c');
    't': if (P[0] = 18) and Assigned(FReply) then
      FReply(#27'[8;' + IntToStr(FRows) + ';' + IntToStr(FCols) + 't');
  else Exit;
  end;
  if Final in ['A'..'H', 'd', 'e', 'f', 'a', #96] then B^.WrapPending := False;
end;

procedure TTerminalScreen.Ground(C: Byte);
var B: PTerminalBuffer; Need: Integer;
begin
  if FUtfNeed > 0 then begin
    if (C and $C0) = $80 then begin
      FUtfValue := (FUtfValue shl 6) or (C and 63);
      Dec(FUtfNeed);
      if FUtfNeed = 0 then begin
        if (FUtfValue < FUtfMin) or (FUtfValue > $10FFFF) or
          ((FUtfValue >= $D800) and (FUtfValue <= $DFFF)) then Put($FFFD)
        else Put(FUtfValue);
      end;
      Exit;
    end;
    FUtfNeed := 0;
    Put($FFFD);
  end;
  B := Buffer;
  case C of
    0, 7, 127: ;
    8: begin B^.X := Max(0, B^.X - 1); B^.WrapPending := False end;
    9: begin B^.X := Min(FCols - 1, ((B^.X div 8) + 1) * 8); B^.WrapPending := False end;
    10, 11, 12: Index(False);
    13: begin B^.X := 0; B^.WrapPending := False end;
    27: FState := vtEscape;
    32..126: Put(C);
    $C2..$DF, $E0..$EF, $F0..$F4: begin
      if C < $E0 then begin Need := 1; FUtfValue := C and 31; FUtfMin := $80 end
      else if C < $F0 then begin Need := 2; FUtfValue := C and 15; FUtfMin := $800 end
      else begin Need := 3; FUtfValue := C and 7; FUtfMin := $10000 end;
      FUtfNeed := Need;
    end;
  else if C >= 128 then Put($FFFD);
  end;
end;

procedure TTerminalScreen.ByteIn(C: Byte);
var B: PTerminalBuffer;
begin
  case FState of
    vtGround: Ground(C);
    vtEscape: begin
      FState := vtGround;
      case AnsiChar(C) of
        '[': begin FState := vtCSI; FSequence := ''; FOverflow := False end;
        ']', 'P', '^', '_', 'X': begin FState := vtString; FStringIsOSC := C = Ord(']') end;
        '7': SaveCursor;
        '8': RestoreCursor;
        'D': Index(False);
        'M': Index(True);
        'E': begin B := Buffer; B^.X := 0; Index(False) end;
        '(', ')', '*', '+', '-', '.', '/', '#', '%': FState := vtIgnoreEscape;
        #27: FState := vtEscape;
      end;
    end;
    vtIgnoreEscape: FState := vtGround;
    vtCSI: begin
      if (C >= $40) and (C <= $7E) then begin
        CSI(AnsiChar(C)); FState := vtGround; FSequence := '';
      end else if C = 27 then begin FState := vtEscape; FSequence := '' end
      else if C in [24, 26] then begin FState := vtGround; FSequence := '' end
      else if (C >= $20) and (C <= $3F) then begin
        if Length(FSequence) < 128 then FSequence := FSequence + AnsiChar(C)
        else FOverflow := True;
      end;
    end;
    vtString: begin
      if (C = 7) and FStringIsOSC then FState := vtGround
      else if C = 27 then FState := vtStringEscape
      else if C in [24, 26] then FState := vtGround;
    end;
    vtStringEscape: begin
      if C = Ord('\') then FState := vtGround
      else if C <> 27 then FState := vtString;
    end;
  end;
end;

procedure TTerminalScreen.Feed(const Data: RawByteString);
var I: Integer;
begin
  for I := 1 to Length(Data) do ByteIn(Byte(Data[I]));
end;

function TTerminalScreen.Cell(X, Y: Integer): TTerminalCell;
begin
  if (X < 0) or (X >= FCols) or (Y < 0) or (Y >= FRows) then Exit(Blank);
  Result := Buffer^.Lines[Y][X];
end;

function TTerminalScreen.HistoryCount: Integer;
begin
  if FAlt then Result := 0 else Result := FHistoryCount;
end;

function TTerminalScreen.LineAt(Y: Integer): TTerminalLine;
begin
  if (Y >= 0) and (Y < HistoryCount) then
    Result := FHistory[(FHistoryStart + Y) mod FHistoryLimit]
  else if (Y >= HistoryCount) and (Y < HistoryCount + FRows) then
    Result := Buffer^.Lines[Y - HistoryCount]
  else Result := nil;
end;

function TTerminalScreen.DisplayCell(X, Y: Integer): TTerminalCell;
var L: TTerminalLine;
begin
  L := LineAt(Y);
  if (X < 0) or (X >= Length(L)) then Exit(Blank);
  Result := L[X];
end;

function TTerminalScreen.DisplayText(FirstX, FirstY, LastX, LastY: Integer): UTF8String;
var X, Y, A, Z, T: Integer; C: TTerminalCell; Line: UTF8String;
begin
  if (FirstY > LastY) or ((FirstY = LastY) and (FirstX > LastX)) then begin
    T := FirstX; FirstX := LastX; LastX := T;
    T := FirstY; FirstY := LastY; LastY := T;
  end;
  Result := '';
  for Y := Max(0, FirstY) to Min(HistoryCount + FRows - 1, LastY) do begin
    A := 0; Z := FCols - 1;
    if Y = FirstY then A := Max(0, FirstX);
    if Y = LastY then Z := Min(FCols - 1, LastX);
    Line := '';
    for X := A to Z do begin
      C := DisplayCell(X, Y);
      if C.Width <> 0 then Line := Line + C.Text;
    end;
    Line := TrimRight(Line);
    if Y > Max(0, FirstY) then Result := Result + #13#10;
    Result := Result + Line;
  end;
end;

function TTerminalScreen.CursorX: Integer;
begin Result := Buffer^.X end;
function TTerminalScreen.CursorY: Integer;
begin Result := Buffer^.Y end;

end.
