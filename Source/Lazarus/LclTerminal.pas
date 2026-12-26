// SPDX-License-Identifier: GPL-2.0-or-later
// Native cell-grid terminal control and focus-local keyboard/clipboard handling.
unit LclTerminal;
{$mode delphi}{$H+}
interface
uses Classes, SysUtils, Controls, Graphics, ExtCtrls, LCLType, Clipbrd,
  ConPtySession, TerminalScreen, TerminalKeys;

type
  TTerminalInputEvent = procedure(const Data: RawByteString) of object;
  TTerminalStateEvent = procedure(State: TConPtyState; const Problem: String; Code: DWORD) of object;
  TTerminalInputRejectedEvent = procedure(const MessageText: String) of object;
  TTerminalResizeRejectedEvent = procedure(const MessageText: String) of object;
  TTerminalControl = class(TCustomControl)
  private
    FScreen: TTerminalScreen;
    FSession: TConPtySession;
    FTimer: TTimer;
    FCellWidth, FCellHeight, FScrollOffset: Integer;
    FSelect, FSelecting: Boolean;
    FFirstX, FFirstY, FLastX, FLastY: Integer;
    FBack, FFore: TColor;
    FOnInput: TTerminalInputEvent;
    FOnState: TTerminalStateEvent;
    FOnInputRejected: TTerminalInputRejectedEvent;
    FOnResizeRejected: TTerminalResizeRejectedEvent;
    FReportedState: TConPtyState;
    procedure Poll(Sender: TObject);
    procedure TerminalReply(const Data: RawByteString);
    procedure SetSession(Value: TConPtySession);
    function CoordX(X: Integer): Integer;
    function CoordY(Y: Integer): Integer;
    function Selected(X, Y: Integer): Boolean;
    procedure Send(const Data: RawByteString; UserInput: Boolean = True);
    procedure Paste;
    procedure CopySelection;
    function CellColor(Value: Integer; IsForeground: Boolean): TColor;
    function RowTop(Row: Integer): Integer;
    function ScreenTop: Integer;
  protected
    procedure Paint; override;
    procedure Resize; override;
    procedure KeyDown(var Key: Word; Shift: TShiftState); override;
    procedure UTF8KeyPress(var UTF8Key: TUTF8Char); override;
    procedure MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure MouseMove(Shift: TShiftState; X, Y: Integer); override;
    procedure MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    function DoMouseWheel(Shift: TShiftState; WheelDelta: Integer; MousePos: TPoint): Boolean; override;
    procedure DoEnter; override;
    procedure DoExit; override;
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
    procedure SetTheme(Background, Foreground: TColor);
    procedure ScrollLines(Count: Integer);
    procedure FocusTerminal;
    procedure ProcessKeyDown(var Key: Word; Shift: TShiftState);
    property Screen: TTerminalScreen read FScreen;
    property ScrollOffset: Integer read FScrollOffset;
    property Session: TConPtySession read FSession write SetSession;
    property OnInput: TTerminalInputEvent read FOnInput write FOnInput;
    property OnState: TTerminalStateEvent read FOnState write FOnState;
    property OnInputRejected: TTerminalInputRejectedEvent read FOnInputRejected write FOnInputRejected;
    property OnResizeRejected: TTerminalResizeRejectedEvent read FOnResizeRejected write FOnResizeRejected;
  end;

implementation
uses Math, Types, LCLIntf;

constructor TTerminalControl.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  ControlStyle := ControlStyle + [csOpaque, csCaptureMouse];
  TabStop := True;
  DoubleBuffered := True;
  Color := clBlack;
  Font.Name := 'Consolas';
  Font.Size := 10;
  // The control has no HWND during its owner form's OnCreate. Measure after
  // the parent handle exists, in Resize.
  FCellWidth := 8;
  FCellHeight := 16;
  FScreen := TTerminalScreen.Create(80, 25);
  FReportedState := psStarting;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 16;
  FTimer.OnTimer := Poll;
  FTimer.Enabled := True;
  FBack := RGBToColor(30, 30, 30);
  FFore := RGBToColor(220, 220, 220);
  SetTheme(FBack, FFore);
end;

destructor TTerminalControl.Destroy;
begin
  FTimer.Enabled := False;
  FreeAndNil(FScreen);
  inherited Destroy;
end;

procedure TTerminalControl.SetTheme(Background, Foreground: TColor);
begin
  FBack := Background; FFore := Foreground;
  Color := Background; Font.Color := Foreground; Invalidate;
end;

procedure TTerminalControl.SetSession(Value: TConPtySession);
begin
  if FSession = Value then Exit;
  FSession := Value;
  FReportedState := psStarting;
  FScreen.OnReply := TerminalReply;
  FScrollOffset := 0;
  FSelect := False;
  Invalidate;
end;

procedure TTerminalControl.Poll(Sender: TObject);
var Data: RawByteString; State: TConPtyState; Problem: String; Code: DWORD; Changed: Boolean;
begin
  if FSession = nil then Exit;
  Changed := False;
  repeat
    Data := FSession.ReadOutput(65536);
    if Data = '' then Break;
    FScreen.Feed(Data);
    Changed := True;
  until False;
  FSession.Status(State, Problem, Code);
  if (State in [psExited, psFailed]) and (State <> FReportedState) and Assigned(FOnState) then begin
    FReportedState := State;
    FOnState(State, Problem, Code);
  end;
  if (FSession.Cols <> FScreen.Cols) or (FSession.Rows <> FScreen.Rows) then
    if not FSession.Resize(FScreen.Cols, FScreen.Rows) then begin
      FScreen.Resize(FSession.Cols, FSession.Rows);
      if Assigned(FOnResizeRejected) then
        FOnResizeRejected('Terminal size could not be applied. The display returned to the shell size.');
      Changed := True;
    end;
  if Changed then begin
    if FScrollOffset = 0 then Invalidate;
  end;
end;

procedure TTerminalControl.TerminalReply(const Data: RawByteString);
begin
  Send(Data, False);
end;

procedure TTerminalControl.Resize;
begin
  inherited Resize;
  FCellWidth := Max(1, Canvas.TextWidth('M'));
  FCellHeight := Max(1, Canvas.TextHeight('M'));
  FScreen.Resize(EnsureRange(ClientWidth div FCellWidth, 2, MaxTerminalCols),
    EnsureRange(ClientHeight div FCellHeight, 1, MaxTerminalRows));
  if (FSession <> nil) and not FSession.Resize(FScreen.Cols, FScreen.Rows) then begin
    FScreen.Resize(FSession.Cols, FSession.Rows);
    if Assigned(FOnResizeRejected) then
      FOnResizeRejected('Terminal size could not be applied. The display returned to the shell size.');
  end;
  Invalidate;
end;

function TTerminalControl.ScreenTop: Integer;
begin Result := Max(0, FScreen.HistoryCount - FScrollOffset) end;

function TTerminalControl.RowTop(Row: Integer): Integer;
begin Result := (Row - ScreenTop) * FCellHeight end;

function TTerminalControl.CellColor(Value: Integer; IsForeground: Boolean): TColor;
const
  Palette: array[0..15] of LongWord = ($000000, $AA0000, $00AA00, $AA5500,
    $0000AA, $AA00AA, $00AAAA, $AAAAAA, $555555, $FF5555, $55FF55, $FFFF55,
    $5555FF, $FF55FF, $55FFFF, $FFFFFF);
var R, G, B, N, V: Integer;
begin
  if Value = DefaultTerminalColor then Exit(IfThen(IsForeground, FFore, FBack));
  if (Value and TrueColorFlag) <> 0 then begin
    V := Value and $FFFFFF;
    R := (V shr 16) and 255; G := (V shr 8) and 255; B := V and 255;
    Exit(RGBToColor(R, G, B));
  end;
  if Value < 16 then begin
    V := Palette[EnsureRange(Value, 0, 15)];
    R := (V shr 16) and 255; G := (V shr 8) and 255; B := V and 255;
  end else if Value < 232 then begin
    N := Value - 16;
    R := N div 36; G := (N div 6) mod 6; B := N mod 6;
    if R > 0 then R := R * 40 + 55;
    if G > 0 then G := G * 40 + 55;
    if B > 0 then B := B * 40 + 55;
  end else begin
    R := 8 + (Value - 232) * 10; G := R; B := R;
  end;
  Result := RGBToColor(R, G, B);
end;

function TTerminalControl.Selected(X, Y: Integer): Boolean;
var AX, AY, BX, BY, T: Integer;
begin
  Result := False;
  if not FSelect then Exit;
  AX := FFirstX; AY := FFirstY; BX := FLastX; BY := FLastY;
  if (AY > BY) or ((AY = BY) and (AX > BX)) then begin
    T := AX; AX := BX; BX := T; T := AY; AY := BY; BY := T;
  end;
  Result := ((Y > AY) or ((Y = AY) and (X >= AX))) and
    ((Y < BY) or ((Y = BY) and (X <= BX)));
end;

procedure TTerminalControl.Paint;
var
  Y, X, ScreenY, Top, Left, Right: Integer;
  C: TTerminalCell;
  R: TRect;
  Text: UTF8String;
  IsSelected, Cursor: Boolean;
  Fore, Back: TColor;
begin
  Canvas.Brush.Color := FBack;
  Canvas.FillRect(ClientRect);
  Canvas.Font.Assign(Font);
  Top := ScreenTop;
  for Y := 0 to FScreen.Rows - 1 do begin
    ScreenY := Top + Y;
    for X := 0 to FScreen.Cols - 1 do begin
      C := FScreen.DisplayCell(X, ScreenY);
      IsSelected := Selected(X, ScreenY);
      Fore := CellColor(C.Fore, True); Back := CellColor(C.Back, False);
      if (C.Attr and AttrInverse) <> 0 then begin
        Left := Integer(Fore); Fore := Back; Back := TColor(Left);
      end;
      if IsSelected then begin
        Fore := clWhite; Back := RGBToColor(38, 79, 120);
      end;
      R := Rect(X * FCellWidth, Y * FCellHeight,
        (X + 1) * FCellWidth, (Y + 1) * FCellHeight);
      if Back <> FBack then begin
        Canvas.Brush.Color := Back;
        Canvas.FillRect(R);
      end;
    end;
  end;
  for Y := 0 to FScreen.Rows - 1 do begin
    ScreenY := Top + Y;
    for X := 0 to FScreen.Cols - 1 do begin
      C := FScreen.DisplayCell(X, ScreenY);
      IsSelected := Selected(X, ScreenY);
      Fore := CellColor(C.Fore, True); Back := CellColor(C.Back, False);
      if (C.Attr and AttrInverse) <> 0 then begin
        Left := Integer(Fore); Fore := Back; Back := TColor(Left);
      end;
      if IsSelected then Fore := clWhite;
      if C.Width = 0 then Continue;
      Text := C.Text;
      if Text <> '' then begin
        Canvas.Font.Color := Fore;
        Canvas.Font.Style := [];
        if (C.Attr and AttrBold) <> 0 then Canvas.Font.Style := Canvas.Font.Style + [fsBold];
        if (C.Attr and AttrItalic) <> 0 then Canvas.Font.Style := Canvas.Font.Style + [fsItalic];
        Canvas.TextOut(X * FCellWidth, Y * FCellHeight, String(Text));
        if (C.Attr and AttrUnderline) <> 0 then begin
          Canvas.Pen.Color := Fore;
          Canvas.MoveTo(X * FCellWidth, (Y + 1) * FCellHeight - 2);
          Canvas.LineTo((X + Max(1, C.Width)) * FCellWidth - 1, (Y + 1) * FCellHeight - 2);
        end;
      end;
    end;
  end;
  Cursor := Focused and FScreen.CursorVisible and (FScrollOffset = 0);
  if Cursor then begin
    X := FScreen.CursorX; Y := FScreen.CursorY;
    R := Rect(X * FCellWidth, Y * FCellHeight, (X + 1) * FCellWidth, (Y + 1) * FCellHeight);
    Canvas.Pen.Color := FFore;
    Canvas.Brush.Style := bsClear;
    Canvas.Rectangle(R);
    Canvas.Brush.Style := bsSolid;
  end;
end;

function TTerminalControl.CoordX(X: Integer): Integer;
begin Result := EnsureRange(X div FCellWidth, 0, FScreen.Cols - 1) end;

function TTerminalControl.CoordY(Y: Integer): Integer;
begin Result := ScreenTop + EnsureRange(Y div FCellHeight, 0, FScreen.Rows - 1) end;

procedure TTerminalControl.Send(const Data: RawByteString; UserInput: Boolean);
begin
  if Data = '' then Exit;
  // Keystrokes and paste return to the prompt. VT status replies are automatic.
  if UserInput and (FScrollOffset <> 0) then begin
    FScrollOffset := 0;
    Invalidate;
  end;
  if Assigned(FOnInput) then FOnInput(Data)
  else if (FSession = nil) or not FSession.Send(Data) then
    if Assigned(FOnInputRejected) then
      FOnInputRejected('Terminal input queue is full or the shell has stopped. The input was not sent.');
end;

procedure TTerminalControl.Paste;
begin
  if Clipboard.HasFormat(CF_TEXT) then Send(TerminalPaste(UTF8String(Clipboard.AsText), FScreen.BracketedPaste));
end;

procedure TTerminalControl.CopySelection;
begin
  if not FSelect then Exit;
  Clipboard.AsText := String(FScreen.DisplayText(FFirstX, FFirstY, FLastX, FLastY));
end;

procedure TTerminalControl.KeyDown(var Key: Word; Shift: TShiftState);
var M: TTerminalKeyResult;
begin
  // Clearing the key would also discard the character it types.
  if IsAltGrCombination(Key, ssCtrl in Shift, ssAlt in Shift) then Exit;
  M := RouteTerminalKey(Key, ssCtrl in Shift, ssShift in Shift, ssAlt in Shift,
    FSelect, FScreen.ApplicationCursor);
  case M.Route of
    trInput, trInterrupt: begin Send(M.Data); FSelect := False; Invalidate; Key := 0 end;
    trCopy: begin CopySelection; Key := 0 end;
    trPaste: begin Paste; Key := 0 end;
  end;
  if Key <> 0 then inherited KeyDown(Key, Shift);
end;

procedure TTerminalControl.UTF8KeyPress(var UTF8Key: TUTF8Char);
var M: TTerminalKeyResult;
begin
  if UTF8Key = '' then Exit;
  M := TerminalCharacter(RawByteString(UTF8Key), False);
  Send(M.Data);
  FSelect := False;
  UTF8Key := '';
end;

procedure TTerminalControl.MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  inherited MouseDown(Button, Shift, X, Y);
  if Button = mbLeft then begin
    SetFocus;
    FFirstX := CoordX(X); FFirstY := CoordY(Y);
    FLastX := FFirstX; FLastY := FFirstY;
    FSelecting := True; FSelect := False;
  end;
end;

procedure TTerminalControl.MouseMove(Shift: TShiftState; X, Y: Integer);
begin
  inherited MouseMove(Shift, X, Y);
  if FSelecting then begin
    FLastX := CoordX(X); FLastY := CoordY(Y);
    FSelect := (FFirstX <> FLastX) or (FFirstY <> FLastY);
    Invalidate;
  end;
end;

procedure TTerminalControl.MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  inherited MouseUp(Button, Shift, X, Y);
  if Button = mbLeft then begin FSelecting := False; FLastX := CoordX(X); FLastY := CoordY(Y); Invalidate end;
end;

function TTerminalControl.DoMouseWheel(Shift: TShiftState; WheelDelta: Integer; MousePos: TPoint): Boolean;
begin
  if WheelDelta > 0 then ScrollLines(3) else ScrollLines(-3);
  Result := True;
end;

procedure TTerminalControl.ScrollLines(Count: Integer);
begin
  FScrollOffset := EnsureRange(FScrollOffset + Count, 0, FScreen.HistoryCount);
  Invalidate;
end;

procedure TTerminalControl.FocusTerminal;
begin SetFocus end;

procedure TTerminalControl.ProcessKeyDown(var Key: Word; Shift: TShiftState);
begin KeyDown(Key, Shift) end;

procedure TTerminalControl.DoEnter;
begin inherited DoEnter; Invalidate end;

procedure TTerminalControl.DoExit;
begin inherited DoExit; Invalidate end;

end.
