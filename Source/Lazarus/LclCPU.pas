// SPDX-License-Identifier: GPL-2.0-or-later
// LCL port of CPUFrm's register, assembly and backtrace views.
// Based on Dev-C++ (c) 2004 Bloodshed Software and Lapis++.
unit LclCPU;

{$mode delphi}{$H+}

interface

uses Classes, SysUtils, Forms, Controls, ComCtrls, StdCtrls, ExtCtrls, Menus, DebugReader;

type
  TCPUForm = class(TForm)
  private
    Registers, Frames: TListView;
    Code: TMemo;
    Func: TComboBox;
    ATT, Intel: TRadioButton;
    FRefresh: TNotifyEvent;
    procedure SyntaxClick(Sender: TObject);
    procedure FunctionKey(Sender: TObject; var Key: Char);
    procedure Follow(Sender: TObject);
    procedure CopyAction(Sender: TObject);
    procedure FrameKey(Sender: TObject; var Key: Word; Shift: TShiftState);
  public
    // Delphi's shortcuts: Ctrl+C copies the selection (table rows: tab separated),
    // Ctrl+Shift+C all of the disassembly, Ctrl+A selects it.
    procedure ShortcutKey(Sender: TObject; var Key: Word; Shift: TShiftState);
    property Assembly: TMemo read Code;
    property Backtrace: TListView read Frames;
    property RegisterTable: TListView read Registers;
    constructor CreateFor(RefreshView: TNotifyEvent; UseATT: Boolean);
    procedure SetRegisters(const Data: String);
    procedure SetAssembly(const Data: String);
    procedure SetStack(Stack: TMIValue);
    function UseATT: Boolean;
    function Expression: String;
  end;

var
  // Where the CPU window's copies go; tests replace it to leave the clipboard alone.
  CopyText: procedure(const S: String);

implementation

uses StrUtils, LclMain, Clipbrd, LCLType;

constructor TCPUForm.CreateFor(RefreshView: TNotifyEvent; UseATT: Boolean);
var LeftPane, TopBar: TPanel; Popup: TPopupMenu;
  function Table(P: TWinControl; const A, B, C: String; W1, W2, W3: Integer): TListView;
  begin
    Result := TListView.Create(Self);
    Result.Parent := P;
    Result.ReadOnly := True;
    Result.RowSelect := True;
    Result.ViewStyle := vsReport;
    Result.HideSelection := False;
    with Result.Columns.Add do begin Caption := A; Width := W1 end;
    with Result.Columns.Add do begin Caption := B; Width := W2 end;
    with Result.Columns.Add do begin Caption := C; Width := W3 end;
  end;
  procedure MenuItem(const Title, Key: String; Id: Integer);
  var M: TMenuItem;
  begin
    M := TMenuItem.Create(Popup);
    // Shown only: ShortcutKey handles the keys, so they work without the menu.
    M.Caption := Title + #9 + Key;
    M.Tag := Id;
    M.OnClick := CopyAction;
    Popup.Items.Add(M);
  end;
begin
  inherited CreateNew(nil);
  Caption := 'CPU Window';
  Position := poMainFormCenter;
  ClientWidth := 1024;
  ClientHeight := 520;
  Constraints.MinWidth := 800;
  Constraints.MinHeight := 360;
  Registers := Table(Self, 'Register', 'Hex', 'Dec', 75, 152, 145);
  Registers.Width := 394;
  Registers.Align := alRight;
  with TSplitter.Create(Self) do begin
    Parent := Self;
    Left := Registers.Left - Width;
    Align := alRight;
    MinSize := 150;
  end;
  LeftPane := TPanel.Create(Self);
  LeftPane.Parent := Self;
  LeftPane.BevelOuter := bvNone;
  LeftPane.Align := alClient;
  Frames := Table(LeftPane, 'Function', 'File', 'Line', 180, 320, 66);
  Frames.Height := 140;
  Frames.Align := alBottom;
  Frames.OnClick := Follow;
  with TSplitter.Create(Self) do begin
    Parent := LeftPane;
    Top := Frames.Top - Height;
    Align := alBottom;
    MinSize := 60;
  end;
  TopBar := TPanel.Create(Self);
  TopBar.Parent := LeftPane;
  TopBar.BevelOuter := bvNone;
  TopBar.Height := 40;
  TopBar.Align := alTop;
  with TLabel.Create(Self) do begin
    Parent := TopBar;
    SetBounds(8, 11, 95, 24);
    Caption := 'Disassemble';
  end;
  Func := TComboBox.Create(Self);
  Func.Parent := TopBar;
  Func.SetBounds(100, 7, TopBar.Width - 250, 26);
  Func.Anchors := [akLeft, akRight, akTop];
  Func.OnKeyPress := FunctionKey;
  ATT := TRadioButton.Create(Self);
  ATT.Parent := TopBar;
  ATT.SetBounds(TopBar.Width - 140, 8, 63, 25);
  ATT.Anchors := [akRight, akTop];
  ATT.Caption := 'AT&&T';
  Intel := TRadioButton.Create(Self);
  Intel.Parent := TopBar;
  Intel.SetBounds(TopBar.Width - 68, 8, 58, 25);
  Intel.Anchors := [akRight, akTop];
  Intel.Caption := 'Intel';
  ATT.Checked := UseATT;
  Intel.Checked := not UseATT;
  ATT.OnClick := SyntaxClick;
  Intel.OnClick := SyntaxClick;
  Code := TMemo.Create(Self);
  Code.Parent := LeftPane;
  Code.Align := alClient;
  Code.Font.Name := 'Consolas';
  Code.Font.Size := 10;
  Code.ReadOnly := True;
  Code.WordWrap := False;
  Code.ScrollBars := ssBoth;
  Code.HideSelection := False;
  Popup := TPopupMenu.Create(Self);
  MenuItem('Copy', 'Ctrl+C', 0);
  MenuItem('Copy All', 'Ctrl+Shift+C', 1);
  MenuItem('Select All', 'Ctrl+A', 2);
  Code.PopupMenu := Popup;
  FRefresh := RefreshView;
  KeyPreview := True;
  OnKeyDown := ShortcutKey;
  Frames.OnKeyDown := FrameKey;
end;

procedure TCPUForm.CopyAction(Sender: TObject);
begin
  case TMenuItem(Sender).Tag of
    0: if Code.SelLength > 0 then CopyText(Code.SelText);
    1: CopyText(Code.Text);
    2: Code.SelectAll;
  end;
end;

procedure ClipboardCopy(const S: String);
begin
  Clipboard.AsText := S;
end;

function RowsText(View: TListView): String;
var Row: TListItem; I: Integer; Line: String;
begin
  Result := '';
  for Row in View.Items do
    if Row.Selected then begin
      Line := Row.Caption;
      for I := 0 to Row.SubItems.Count - 1 do Line := Line + #9 + Row.SubItems[I];
      Result := Result + Line + LineEnding;
    end;
end;

procedure TCPUForm.ShortcutKey(Sender: TObject; var Key: Word; Shift: TShiftState);
var Text: String;
begin
  if (Key = VK_C) and (Shift = [ssCtrl, ssShift]) then begin
    CopyText(Code.Text);
    Key := 0;
  end else if (Key = VK_C) and (Shift = [ssCtrl]) and (ActiveControl = Code) then begin
    if Code.SelLength > 0 then CopyText(Code.SelText);
    Key := 0;
  end else if (Key = VK_A) and (Shift = [ssCtrl]) and (ActiveControl = Code) then begin
    Code.SelectAll;
    Key := 0;
  end else if (Key = VK_C) and (Shift = [ssCtrl]) and (ActiveControl is TListView) then begin
    Text := RowsText(TListView(ActiveControl));
    if Text <> '' then CopyText(Text);
    Key := 0;
  end;
end;

procedure TCPUForm.FrameKey(Sender: TObject; var Key: Word; Shift: TShiftState);
begin
  if (Key = VK_RETURN) and (Shift = []) then begin
    Follow(Sender);
    Key := 0;
  end;
end;

procedure TCPUForm.SyntaxClick(Sender: TObject);
begin
  if TRadioButton(Sender).Checked then FRefresh(Self);
end;

function TCPUForm.UseATT: Boolean;
begin
  Result := ATT.Checked;
end;

function TCPUForm.Expression: String;
begin
  Result := Trim(Func.Text);
  if EndsStr('()', Result) then Result := Copy(Result, 1, Length(Result) - 2) + '(void)';
end;

procedure TCPUForm.FunctionKey(Sender: TObject; var Key: Char);
begin
  if Key <> #13 then Exit;
  Key := #0;
  if (Func.Text <> '') and (Func.Items.IndexOf(Func.Text) < 0) then Func.Items.Add(Func.Text);
  FRefresh(Self);
end;

procedure TCPUForm.SetAssembly(const Data: String);
var I, Start: Integer;
begin
  Code.Lines.Text := Data;
  Start := 0;
  for I := 0 to Code.Lines.Count - 1 do begin
    if StartsStr('=>', TrimLeft(Code.Lines[I])) then begin
      Code.SelStart := Start;
      Code.SelLength := Length(Code.Lines[I]);
      Exit;
    end;
    Inc(Start, Length(Code.Lines[I]) + Length(LineEnding));
  end;
end;

// Same GDB layout as TDebugger.ParseRegisters. Keep the natural value intact.
procedure TCPUForm.SetRegisters(const Data: String);
var Lines: TStringList; S, Line: String; Row: TListItem;
  function TakeWord(var Remainder: String): String;
  var N: Integer;
  begin
    N := 1;
    while (N <= Length(Remainder)) and (Remainder[N] > ' ') do Inc(N);
    Result := Copy(Remainder, 1, N-1);
    Remainder := TrimLeft(Copy(Remainder, N, MaxInt));
  end;
begin
  Lines := TStringList.Create;
  Registers.Items.BeginUpdate;
  try
    Registers.Items.Clear;
    Lines.Text := Data;
    for Line in Lines do begin
      S := Trim(Line);
      if S = '' then Continue;
      Row := Registers.Items.Add;
      Row.Caption := UpperCase(TakeWord(S));
      Row.SubItems.Add(TakeWord(S));
      Row.SubItems.Add(S);
    end;
  finally
    Registers.Items.EndUpdate;
    Lines.Free;
  end;
end;

procedure TCPUForm.SetStack(Stack: TMIValue);
var Frame: TMIValue; Path: String; Row: TListItem;
begin
  Frames.Items.BeginUpdate;
  try
    Frames.Items.Clear;
    if Assigned(Stack) then
      for Frame in Stack.Items do begin
        Row := Frames.Items.Add;
        Row.Caption := Frame.S('func');
        Path := Frame.S('fullname');
        if Path = '' then Path := Frame.S('file');
        Row.SubItems.Add(StringReplace(Path, '/', '\', [rfReplaceAll]));
        Row.SubItems.Add(Frame.S('line'));
      end;
  finally Frames.Items.EndUpdate end;
end;

procedure TCPUForm.Follow(Sender: TObject);
var Row: TListItem;
begin
  Row := Frames.Selected;
  if not Assigned(Row) or not FileExists(Row.SubItems[0]) then Exit;
  MainForm.OpenFile(Row.SubItems[0]);
  MainForm.Editor.SetLspCaret(StrToIntDef(Row.SubItems[1], 1) - 1, 0);
  MainForm.BringToFront;
end;

initialization
  CopyText := ClipboardCopy;

end.
