// SPDX-License-Identifier: GPL-2.0-or-later
// Dark rendering for the parts of Win32 common controls that ignore LCL colours: menus
// (menu bar and popups), tab controls and their pages, and combo boxes. Only documented
// Win32 calls are used: owner-drawn menu items (LCL already draws every item through
// TMenuItem.DrawItem), SetMenuInfo backgrounds, and comctl32 window subclassing that
// replaces painting only, so input, keyboard navigation and accessibility stay native.
// Everything is undone when a light style is chosen.
unit LclDarkPaint;

{$mode delphi}{$H+}

interface

uses Classes, SysUtils, Graphics, Menus, LCLType;

type
  TDarkColors = record
    Surface, Paper, Ink, Dim, Hint, Line, Hover, Select, Accent: TColor;
  end;

var
  DarkColors: TDarkColors;

// False when comctl32 subclassing is unavailable (callers then keep native light parts).
function DarkPaintAvailable: Boolean;
// Explorer styling for scroll bars, buttons and edit controls.
procedure DarkScrollBars(Wnd: HWND; Dark: Boolean);
function DarkExplorerCount: Integer;
// Tab control (SysTabControl32): headers, frame and the background of its pages.
procedure DarkTabs(Wnd: HWND; Dark: Boolean);
// Combo box: the closed box and the drop-down list.
procedure DarkCombo(Wnd: HWND; Dark: Boolean);
// Check box or radio button: the theme's own glyph and a readable caption.
procedure DarkCheck(Wnd: HWND; Dark: Boolean);
// Group box (radio groups too): frame and caption.
procedure DarkGroup(Wnd: HWND; Dark: Boolean);
// Borders of edits, lists, trees and editors, the corner between their scroll bars, and
// for a form the line Windows draws under its menu bar.
procedure DarkFrame(Wnd: HWND; Dark: Boolean);
// Main menu or popup menu: owner-drawn items and backgrounds, submenus included.
procedure DarkMenu(Menu: TMenu; Dark: Boolean);
// Number of windows currently painted by this unit (for tests).
function DarkWindowCount: Integer;
// Tab state records still allocated: equals the dark tab controls.
function DarkTabStateCount: Integer;
// Recreates the menu and list brushes from DarkColors.
procedure UpdateDarkBrushes;

implementation

uses Windows, Types, Math, Controls, LCLProc;

const
  TCM_GETITEMCOUNT = $1304;
  TCM_GETITEMRECT = $130A;
  TCM_GETCURSEL = $130B;
  TCM_HITTEST = $130D;
  TCM_ADJUSTRECT = $1328;
  TCM_GETITEMW = $133C;
  TCIF_TEXT = 1;
  TCS_BOTTOM = 2;
  CB_GETDROPPEDSTATE = $0157;
  TabsId = 1;
  ComboId = 2;
  FrameId = 3;
  GroupId = 4;
  CheckId = 5;
  ArrowsId = 6;
  ExplorerId = 7;
  EM_GETCUEBANNER = $1502;
  BP_RADIOBUTTON = 2;
  BP_CHECKBOX = 3;
  BST_HOT = $200;
  BS_TYPEMASK = $F;
  OBJID_MENU = LONG($FFFFFFFD);

type
  TTCItemW = record
    Mask: UINT;
    State, StateMask: DWORD;
    Text: PWideChar;
    TextMax, Image: Integer;
    Param: LPARAM;
  end;
  TTCHitTest = record
    Pt: TPoint;
    Flags: UINT;
  end;
  TComboInfo = record
    Size: DWORD;
    Item, Button: TRect;
    ButtonState: DWORD;
    Combo, Edit, List: HWND;
  end;
  TSubclassProc = function(Wnd: HWND; Msg: UINT; WP: WPARAM; LP: LPARAM; Id: UINT_PTR;
    Data: DWORD_PTR): LRESULT; stdcall;
  TSetWindowSubclass = function(Wnd: HWND; Proc: TSubclassProc; Id: UINT_PTR; Data: DWORD_PTR): BOOL; stdcall;
  TRemoveWindowSubclass = function(Wnd: HWND; Proc: TSubclassProc; Id: UINT_PTR): BOOL; stdcall;
  TGetWindowSubclass = function(Wnd: HWND; Proc: TSubclassProc; Id: UINT_PTR; out Data: DWORD_PTR): BOOL; stdcall;
  TDefSubclassProc = function(Wnd: HWND; Msg: UINT; WP: WPARAM; LP: LPARAM): LRESULT; stdcall;
  TGetComboBoxInfo = function(Wnd: HWND; var Info: TComboInfo): BOOL; stdcall;
  TSetMenuInfo = function(Menu: HMENU; const Info: TMenuInfo): BOOL; stdcall;
  TMenuBarInfo = record
    Size: DWORD;
    Bar: TRect;
    Menu: HMENU;
    Focus: HWND;
    Flags: DWORD;
  end;
  TGetMenuBarInfo = function(Wnd: HWND; Obj, Item: LONG; var Info: TMenuBarInfo): BOOL; stdcall;
  TSetWindowTheme = function(Wnd: HWND; SubApp, SubIdList: PWideChar): HRESULT; stdcall;
  TOpenThemeData = function(Wnd: HWND; Classes: PWideChar): THandle; stdcall;
  TCloseThemeData = function(Theme: THandle): HRESULT; stdcall;
  TDrawThemeBackground = function(Theme: THandle; DC: HDC; Part, State: Integer; const R: TRect; Clip: PRect): HRESULT; stdcall;
  TGetThemePartSize = function(Theme: THandle; DC: HDC; Part, State: Integer; R: PRect; Kind: Integer; out Size: TSize): HRESULT; stdcall;

  // Per tab control: the tab under the mouse.
  PTabState = ^TTabState;
  TTabState = record
    Hot: Integer;
  end;

  TMenuPainter = class
    procedure DrawItem(Sender: TObject; ACanvas: TCanvas; ARect: Types.TRect; AState: LCLType.TOwnerDrawState);
  end;

var
  SetSubclass: TSetWindowSubclass;
  RemoveSubclass: TRemoveWindowSubclass;
  GetSubclass: TGetWindowSubclass;
  TabStates: Integer; // allocated tab state records (tests check none are left behind)
  DefSubclass: TDefSubclassProc;
  ComboInfo: TGetComboBoxInfo;
  SetMenuInfoW: TSetMenuInfo;
  MenuBarInfo: TGetMenuBarInfo;
  SetTheme: TSetWindowTheme;
  ExplorerCount: Integer;
  OpenTheme: TOpenThemeData;
  CloseTheme: TCloseThemeData;
  DrawThemeBack: TDrawThemeBackground;
  ThemePartSize: TGetThemePartSize;
  Windows_: TFPList; // windows with tab or combo painting
  Frames: TFPList;   // windows with frame painting
  Painter: TMenuPainter;
  MenuBrush, ListBrush: HBRUSH;
  BrushColor: COLORREF;

function DarkPaintAvailable: Boolean;
begin
  Result := Assigned(SetSubclass) and Assigned(RemoveSubclass) and Assigned(DefSubclass);
end;

function DarkWindowCount: Integer;
begin
  Result := Windows_.Count + Frames.Count;
end;

function DarkTabStateCount: Integer;
begin
  Result := TabStates;
end;

function DarkExplorerCount: Integer;
begin
  Result := ExplorerCount;
end;

// Let the native window own the marker. A closed dialog must never leave a
// stale numeric handle that suppresses theming on a later control.
function ExplorerProc(Wnd: HWND; Msg: UINT; WP: WPARAM; LP: LPARAM; Id: UINT_PTR; Data: DWORD_PTR): LRESULT; stdcall;
begin
  if (Msg = WM_NCDESTROY) and RemoveSubclass(Wnd, ExplorerProc, Id) then Dec(ExplorerCount);
  Result := DefSubclass(Wnd, Msg, WP, LP);
end;

procedure DarkScrollBars(Wnd: HWND; Dark: Boolean);
var Data: DWORD_PTR;
begin
  if not Assigned(SetTheme) or (Wnd = 0) then Exit;
  if not DarkPaintAvailable or not Assigned(GetSubclass) then begin
    if Dark then SetTheme(Wnd, 'DarkMode_Explorer', nil) else SetTheme(Wnd, nil, nil);
    Exit;
  end;
  if GetSubclass(Wnd, ExplorerProc, ExplorerId, Data) = Dark then Exit;
  if Dark then begin
    if not SetSubclass(Wnd, ExplorerProc, ExplorerId, 0) then Exit;
    Inc(ExplorerCount);
    if Failed(SetTheme(Wnd, 'DarkMode_Explorer', nil)) and
      RemoveSubclass(Wnd, ExplorerProc, ExplorerId) then Dec(ExplorerCount);
  end else if RemoveSubclass(Wnd, ExplorerProc, ExplorerId) then begin
    Dec(ExplorerCount);
    SetTheme(Wnd, nil, nil);
  end;
end;

function RGBOf(C: TColor): COLORREF;
begin
  Result := ColorToRGB(C);
end;

procedure Fill(DC: HDC; const R: TRect; C: TColor);
var B: HBRUSH;
begin
  B := CreateSolidBrush(RGBOf(C));
  FillRect(DC, R, B);
  DeleteObject(B);
end;

procedure Frame(DC: HDC; const R: TRect; C: TColor);
var B: HBRUSH;
begin
  B := CreateSolidBrush(RGBOf(C));
  FrameRect(DC, R, B);
  DeleteObject(B);
end;

procedure Chevron(DC: HDC; const R: TRect; C: TColor; Down: Boolean);
var P: HPEN; Old: HGDIOBJ; X, Y, S: Integer;
begin
  P := CreatePen(PS_SOLID, 1, RGBOf(C));
  Old := SelectObject(DC, P);
  X := (R.Left + R.Right) div 2;
  Y := (R.Top + R.Bottom) div 2;
  S := 3;
  if Down then begin
    MoveToEx(DC, X - S, Y - 1, nil); LineTo(DC, X, Y + 2); LineTo(DC, X + S + 1, Y - 2);
    MoveToEx(DC, X - S, Y - 2, nil); LineTo(DC, X, Y + 1); LineTo(DC, X + S + 1, Y - 3);
  end else begin
    MoveToEx(DC, X - 1, Y - S, nil); LineTo(DC, X + 2, Y); LineTo(DC, X - 2, Y + S + 1);
    MoveToEx(DC, X - 2, Y - S, nil); LineTo(DC, X + 1, Y); LineTo(DC, X - 3, Y + S + 1);
  end;
  SelectObject(DC, Old);
  DeleteObject(P);
end;

type
  TClientPainter = procedure(Wnd: HWND; DC: HDC);

// WM_PRINTCLIENT borrows a DC. Other controls may use its colours, background
// mode and drawing position immediately after the message returns.
procedure PrintDarkClient(Wnd: HWND; DC: HDC; Paint: TClientPainter);
var Saved: Integer;
begin
  Saved := SaveDC(DC);
  if Saved = 0 then Exit;
  try Paint(Wnd, DC) finally RestoreDC(DC, Saved) end;
end;

{ Tab controls }

// The two arrows shown when the tabs do not fit.
procedure PaintArrows(Wnd: HWND; DC: HDC);
var R, B: TRect; I, X, Y: Integer; P: HPEN; Old: HGDIOBJ;
begin
  GetClientRect(Wnd, R);
  P := CreatePen(PS_SOLID, 2, RGBOf(DarkColors.Ink));
  Old := SelectObject(DC, P);
  for I := 0 to 1 do begin
    B := R;
    if I = 0 then B.Right := R.Right div 2 else B.Left := R.Right div 2;
    Fill(DC, B, DarkColors.Paper);
    Frame(DC, B, DarkColors.Line);
    X := (B.Left + B.Right) div 2;
    Y := (B.Top + B.Bottom) div 2;
    // Points at the outer edge: left for the first arrow, right for the second.
    MoveToEx(DC, X + 2 - 4 * I, Y - 4, nil);
    LineTo(DC, X - 2 + 4 * I, Y);
    LineTo(DC, X + 2 - 4 * I, Y + 4);
  end;
  SelectObject(DC, Old);
  DeleteObject(P);
end;

function ArrowsProc(Wnd: HWND; Msg: UINT; WP: WPARAM; LP: LPARAM; Id: UINT_PTR; Data: DWORD_PTR): LRESULT; stdcall;
var PS: TPaintStruct; DC: HDC;
begin
  case Msg of
    WM_PAINT: begin
      DC := BeginPaint(Wnd, PS);
      try PaintArrows(Wnd, DC) finally EndPaint(Wnd, PS) end;
      Exit(0);
    end;
    WM_PRINTCLIENT: begin
      PrintDarkClient(Wnd, HDC(WP), PaintArrows);
      Exit(0);
    end;
    WM_ERASEBKGND: Exit(1);
    WM_NCDESTROY: RemoveSubclass(Wnd, ArrowsProc, Id);
  end;
  Result := DefSubclass(Wnd, Msg, WP, LP);
end;

// Windows creates the arrows when the tabs first overflow. Setting the same
// subclass again changes nothing.
procedure DarkArrows(Tabs: HWND; Dark: Boolean);
var Wnd: HWND;
begin
  Wnd := FindWindowEx(Tabs, 0, 'msctls_updown32', nil);
  if Wnd = 0 then Exit;
  if Dark then SetSubclass(Wnd, ArrowsProc, ArrowsId, 0)
  else RemoveSubclass(Wnd, ArrowsProc, ArrowsId);
end;

procedure PaintTabs(Wnd: HWND; DC: HDC; State: PTabState);
var
  R, D, IR: TRect;
  I, Count, Cur: Integer;
  Item: TTCItemW;
  Buf: array[0..255] of WideChar;
  OldFont: HGDIOBJ;
  Bottom, Focused: Boolean;
  Back: TColor;
begin
  DarkArrows(Wnd, True);
  GetClientRect(Wnd, R);
  Fill(DC, R, DarkColors.Surface);
  D := R;
  SendMessage(Wnd, TCM_ADJUSTRECT, 0, LPARAM(@D));
  InflateRect(D, 2, 2);
  Frame(DC, D, DarkColors.Line);
  Bottom := GetWindowLong(Wnd, GWL_STYLE) and TCS_BOTTOM <> 0;
  Focused := GetFocus = Wnd;
  OldFont := SelectObject(DC, SendMessage(Wnd, WM_GETFONT, 0, 0));
  SetBkMode(DC, TRANSPARENT);
  Count := SendMessage(Wnd, TCM_GETITEMCOUNT, 0, 0);
  Cur := SendMessage(Wnd, TCM_GETCURSEL, 0, 0);
  for I := 0 to Count - 1 do begin
    if SendMessage(Wnd, TCM_GETITEMRECT, I, LPARAM(@IR)) = 0 then Continue;
    // The selected tab has the page's colour and joins it; the others are darker.
    if I = Cur then begin
      Back := DarkColors.Surface;
      if Bottom then Inc(IR.Bottom, 2) else Dec(IR.Top, 2);
    end else if I = State^.Hot then Back := DarkColors.Hover
    else Back := DarkColors.Paper;
    Fill(DC, IR, Back);
    Frame(DC, IR, DarkColors.Line);
    if I = Cur then begin
      // An accent line on the outer edge and no line toward the page.
      if Bottom then begin
        Fill(DC, Types.Rect(IR.Left + 1, IR.Top, IR.Right - 1, IR.Top + 1), Back);
        Fill(DC, Types.Rect(IR.Left + 1, IR.Bottom - 2, IR.Right - 1, IR.Bottom), DarkColors.Accent);
      end else begin
        Fill(DC, Types.Rect(IR.Left + 1, IR.Bottom - 1, IR.Right - 1, IR.Bottom), Back);
        Fill(DC, Types.Rect(IR.Left + 1, IR.Top, IR.Right - 1, IR.Top + 2), DarkColors.Accent);
      end;
    end;
    FillChar(Item, SizeOf(Item), 0);
    Item.Mask := TCIF_TEXT;
    Item.Text := @Buf[0];
    Item.TextMax := Length(Buf);
    Buf[0] := #0;
    SendMessage(Wnd, TCM_GETITEMW, I, LPARAM(@Item));
    if IsWindowEnabled(Wnd) then SetTextColor(DC, RGBOf(DarkColors.Ink))
    else SetTextColor(DC, RGBOf(DarkColors.Dim));
    DrawTextW(DC, Item.Text, -1, IR, DT_CENTER or DT_VCENTER or DT_SINGLELINE);
    if Focused and (I = Cur) then begin
      InflateRect(IR, -3, -3);
      SetTextColor(DC, RGBOf(DarkColors.Ink));
      DrawFocusRect(DC, IR);
    end;
  end;
  SelectObject(DC, OldFont);
end;

function TabProc(Wnd: HWND; Msg: UINT; WP: WPARAM; LP: LPARAM; Id: UINT_PTR; Data: DWORD_PTR): LRESULT; stdcall;
var
  PS: TPaintStruct;
  DC, Mem: HDC;
  Bmp, Old: HGDIOBJ;
  R: TRect;
  Hit: TTCHitTest;
  Hot: Integer;
  Track: TTrackMouseEvent;
  State: PTabState;
  Saved: Integer;
begin
  State := PTabState(Data);
  case Msg of
    WM_ERASEBKGND: begin
      // Also asked for by the pages (DrawThemeParentBackground): their background. LCL
      // must still see the message: it pops its stack of erase commands here, and other
      // windows would then lose their background erases.
      DefSubclass(Wnd, Msg, WP, LP);
      GetClipBox(HDC(WP), R);
      Fill(HDC(WP), R, DarkColors.Surface);
      Exit(1);
    end;
    WM_PRINTCLIENT: begin
      DC := HDC(WP);
      Saved := SaveDC(DC);
      if Saved = 0 then Exit(0);
      try
        DefSubclass(Wnd, Msg, WP, LP);
        GetClipBox(DC, R);
        Fill(DC, R, DarkColors.Surface);
        if LP and PRF_CLIENT <> 0 then PaintTabs(Wnd, DC, State);
      finally RestoreDC(DC, Saved) end;
      Exit(0);
    end;
    WM_PAINT: begin
      DC := BeginPaint(Wnd, PS);
      try
        GetClientRect(Wnd, R);
        Mem := CreateCompatibleDC(DC);
        Bmp := CreateCompatibleBitmap(DC, R.Right, R.Bottom);
        Old := SelectObject(Mem, Bmp);
        PaintTabs(Wnd, Mem, State);
        BitBlt(DC, 0, 0, R.Right, R.Bottom, Mem, 0, 0, SRCCOPY);
        SelectObject(Mem, Old);
        DeleteObject(Bmp);
        DeleteDC(Mem);
      finally EndPaint(Wnd, PS) end;
      Exit(0);
    end;
    WM_MOUSEMOVE: begin
      Hit.Pt := Point(SmallInt(LoWord(LP)), SmallInt(HiWord(LP)));
      Hit.Flags := 0;
      Hot := SendMessage(Wnd, TCM_HITTEST, 0, LPARAM(@Hit));
      if Hot <> State^.Hot then begin
        State^.Hot := Hot;
        InvalidateRect(Wnd, nil, False);
        Track.cbSize := SizeOf(Track);
        Track.dwFlags := TME_LEAVE;
        Track.hwndTrack := Wnd;
        Track.dwHoverTime := 0;
        TrackMouseEvent(Track);
      end;
    end;
    WM_MOUSELEAVE: if State^.Hot >= 0 then begin
      State^.Hot := -1;
      InvalidateRect(Wnd, nil, False);
    end;
    WM_SETFOCUS, WM_KILLFOCUS: InvalidateRect(Wnd, nil, False);
    WM_NCDESTROY: begin
      RemoveSubclass(Wnd, TabProc, Id);
      Windows_.Remove(Pointer(Wnd));
      Dispose(State);
      Dec(TabStates);
    end;
  end;
  Result := DefSubclass(Wnd, Msg, WP, LP);
end;

procedure RedrawAll(Wnd: HWND);
begin
  RedrawWindow(Wnd, nil, 0, RDW_INVALIDATE or RDW_ERASE or RDW_ALLCHILDREN or RDW_FRAME);
end;

procedure DarkTabs(Wnd: HWND; Dark: Boolean);
var State: PTabState; Data: DWORD_PTR;
begin
  if not DarkPaintAvailable or (Wnd = 0) then Exit;
  if Dark and (Windows_.IndexOf(Pointer(Wnd)) < 0) then begin
    New(State);
    State^.Hot := -1;
    if SetSubclass(Wnd, TabProc, TabsId, DWORD_PTR(State)) then begin
      Windows_.Add(Pointer(Wnd));
      Inc(TabStates);
    end else Dispose(State);
    RedrawAll(Wnd);
  end else if not Dark and (Windows_.IndexOf(Pointer(Wnd)) >= 0) then begin
    DarkArrows(Wnd, False);
    // The subclass holds the state record: take it back before removing the subclass.
    Data := 0;
    if not Assigned(GetSubclass) or not GetSubclass(Wnd, TabProc, TabsId, Data) then Data := 0;
    if RemoveSubclass(Wnd, TabProc, TabsId) and (Data <> 0) then begin
      Dispose(PTabState(Data));
      Dec(TabStates);
    end;
    Windows_.Remove(Pointer(Wnd));
    RedrawAll(Wnd);
  end;
end;

{ Combo boxes }

function HasEdit(Wnd: HWND): Boolean;
begin
  Result := GetWindowLong(Wnd, GWL_STYLE) and 3 = CBS_DROPDOWN;
end;

procedure PaintCombo(Wnd: HWND; DC: HDC);
var
  R, T, B: TRect;
  Buf: array[0..511] of WideChar;
  Len: Integer;
  OldFont: HGDIOBJ;
  Focused, Dropped: Boolean;
  Index: LRESULT;
  Item: TDrawItemStruct;
  Info: TComboInfo;
  FocusWnd: HWND;
begin
  GetClientRect(Wnd, R);
  // An editable combo passes keyboard focus to its child edit.
  FocusWnd := GetFocus;
  Focused := (FocusWnd = Wnd) or IsChild(Wnd, FocusWnd);
  Dropped := SendMessage(Wnd, CB_GETDROPPEDSTATE, 0, 0) <> 0;
  Fill(DC, R, DarkColors.Paper);
  if Focused or Dropped then Frame(DC, R, DarkColors.Accent) else Frame(DC, R, DarkColors.Line);
  // Match the actual drop button, including the control's current DPI.
  Info.Size := SizeOf(Info);
  if Assigned(ComboInfo) and ComboInfo(Wnd, Info) and not IsRectEmpty(Info.Button) then
    B := Info.Button
  else begin
    B := R;
    B.Left := B.Right - GetSystemMetrics(SM_CXVSCROLL);
  end;
  if IsWindowEnabled(Wnd) then Chevron(DC, B, DarkColors.Ink, True) else Chevron(DC, B, DarkColors.Dim, True);
  if HasEdit(Wnd) then Exit; // the edit child paints the text
  T := R;
  T.Right := B.Left;
  InflateRect(T, -3, -3);
  if Focused and not Dropped then begin
    Fill(DC, T, DarkColors.Select);
  end;
  // An owner-drawn combo box (a color box) draws its own item, as Windows asks it to for the
  // closed box: WM_DRAWITEM to the parent with ODS_COMBOBOXEDIT.
  if GetWindowLong(Wnd, GWL_STYLE) and (CBS_OWNERDRAWFIXED or CBS_OWNERDRAWVARIABLE) <> 0 then begin
    Index := SendMessage(Wnd, CB_GETCURSEL, 0, 0);
    if Index < 0 then Exit;
    FillChar(Item, SizeOf(Item), 0);
    Item.CtlType := ODT_COMBOBOX;
    Item.CtlID := GetDlgCtrlID(Wnd);
    Item.itemID := Index;
    Item.itemAction := ODA_DRAWENTIRE;
    Item.itemState := ODS_COMBOBOXEDIT;
    Item.hwndItem := Wnd;
    Item.hDC := DC;
    Item.rcItem := T;
    Item.itemData := SendMessage(Wnd, CB_GETITEMDATA, Index, 0);
    SendMessage(GetParent(Wnd), WM_DRAWITEM, Item.CtlID, LPARAM(@Item));
    Exit;
  end;
  Len := GetWindowTextW(Wnd, @Buf[0], Length(Buf));
  OldFont := SelectObject(DC, SendMessage(Wnd, WM_GETFONT, 0, 0));
  SetBkMode(DC, TRANSPARENT);
  if IsWindowEnabled(Wnd) then SetTextColor(DC, RGBOf(DarkColors.Ink)) else SetTextColor(DC, RGBOf(DarkColors.Dim));
  Inc(T.Left, 2);
  DrawTextW(DC, @Buf[0], Len, T, DT_LEFT or DT_VCENTER or DT_SINGLELINE or DT_NOPREFIX or DT_END_ELLIPSIS);
  SelectObject(DC, OldFont);
end;

function ComboProc(Wnd: HWND; Msg: UINT; WP: WPARAM; LP: LPARAM; Id: UINT_PTR; Data: DWORD_PTR): LRESULT; stdcall;
var PS: TPaintStruct; DC: HDC;
begin
  case Msg of
    WM_PRINTCLIENT: begin
      PrintDarkClient(Wnd, HDC(WP), PaintCombo);
      Exit(0);
    end;
    WM_PAINT: begin
      DC := BeginPaint(Wnd, PS);
      try PaintCombo(Wnd, DC) finally EndPaint(Wnd, PS) end;
      Exit(0);
    end;
    WM_ERASEBKGND: begin
      DefSubclass(Wnd, Msg, WP, LP); // LCL's erase bookkeeping (see TabProc)
      Exit(1);
    end;
    WM_CTLCOLORLISTBOX: begin
      SetTextColor(HDC(WP), RGBOf(DarkColors.Ink));
      SetBkColor(HDC(WP), RGBOf(DarkColors.Paper));
      Exit(LRESULT(ListBrush));
    end;
    WM_SETFOCUS, WM_KILLFOCUS, WM_ENABLE, CB_SETCURSEL: begin
      Result := DefSubclass(Wnd, Msg, WP, LP);
      InvalidateRect(Wnd, nil, False);
      Exit;
    end;
    WM_NCDESTROY: begin
      RemoveSubclass(Wnd, ComboProc, Id);
      Windows_.Remove(Pointer(Wnd));
    end;
  end;
  Result := DefSubclass(Wnd, Msg, WP, LP);
end;

procedure DarkCombo(Wnd: HWND; Dark: Boolean);
begin
  if not DarkPaintAvailable or (Wnd = 0) then Exit;
  if Dark and (Windows_.IndexOf(Pointer(Wnd)) < 0) then begin
    if SetSubclass(Wnd, ComboProc, ComboId, 0) then Windows_.Add(Pointer(Wnd));
    RedrawAll(Wnd);
  end else if not Dark and (Windows_.IndexOf(Pointer(Wnd)) >= 0) then begin
    RemoveSubclass(Wnd, ComboProc, ComboId);
    Windows_.Remove(Pointer(Wnd));
    RedrawAll(Wnd);
  end;
end;

{ Check boxes and radio buttons }

function ThemeAvailable: Boolean;
begin
  Result := Assigned(OpenTheme) and Assigned(CloseTheme) and Assigned(DrawThemeBack) and Assigned(ThemePartSize);
end;

procedure PaintCheck(Wnd: HWND; DC: HDC);
var
  R, G, T: TRect;
  Theme: THandle;
  Style: LONG_PTR;
  Part, StateIdx, Base, Check: Integer;
  BState: LRESULT;
  Size: TSize;
  Buf: array[0..511] of WideChar;
  Len: Integer;
  OldFont: HGDIOBJ;
  Flags: UINT;
  Enabled: Boolean;
begin
  GetClientRect(Wnd, R);
  Fill(DC, R, DarkColors.Surface);
  Style := GetWindowLongPtr(Wnd, GWL_STYLE);
  case Style and BS_TYPEMASK of
    BS_RADIOBUTTON, BS_AUTORADIOBUTTON: Part := BP_RADIOBUTTON;
  else Part := BP_CHECKBOX;
  end;
  Enabled := IsWindowEnabled(Wnd);
  BState := SendMessage(Wnd, BM_GETSTATE, 0, 0);
  Check := BState and 3;
  // State index: normal, hot, pressed, disabled; then +4 checked, +8 mixed (check boxes).
  if not Enabled then StateIdx := 4
  else if BState and BST_PUSHED <> 0 then StateIdx := 3
  else if BState and BST_HOT <> 0 then StateIdx := 2
  else StateIdx := 1;
  if Check = BST_CHECKED then Base := 4 else if (Check = BST_INDETERMINATE) and (Part = BP_CHECKBOX) then Base := 8 else Base := 0;
  Size.cx := 13;
  Size.cy := 13;
  Theme := OpenTheme(Wnd, 'Button');
  if Theme <> 0 then ThemePartSize(Theme, DC, Part, Base + StateIdx, nil, 1, Size);
  G := Types.Rect(0, (R.Bottom - Size.cy) div 2, Size.cx, (R.Bottom - Size.cy) div 2 + Size.cy);
  T := R;
  if Style and BS_LEFTTEXT <> 0 then begin
    OffsetRect(G, R.Right - Size.cx, 0);
    T.Right := G.Left - 4;
  end else
    T.Left := G.Right + 4;
  if Theme <> 0 then begin
    DrawThemeBack(Theme, DC, Part, Base + StateIdx, G, nil);
    CloseTheme(Theme);
  end else if Part = BP_RADIOBUTTON then
    DrawFrameControl(DC, G, DFC_BUTTON, DFCS_BUTTONRADIO or (DFCS_CHECKED * Ord(Check = BST_CHECKED)))
  else
    DrawFrameControl(DC, G, DFC_BUTTON, DFCS_BUTTONCHECK or (DFCS_CHECKED * Ord(Check = BST_CHECKED)));
  Len := GetWindowTextW(Wnd, @Buf[0], Length(Buf));
  OldFont := SelectObject(DC, SendMessage(Wnd, WM_GETFONT, 0, 0));
  SetBkMode(DC, TRANSPARENT);
  if Enabled then SetTextColor(DC, RGBOf(DarkColors.Ink)) else SetTextColor(DC, RGBOf(DarkColors.Dim));
  Flags := DT_SINGLELINE or DT_VCENTER;
  if Style and BS_LEFTTEXT <> 0 then Flags := Flags or DT_RIGHT;
  if SendMessage(Wnd, WM_QUERYUISTATE, 0, 0) and UISF_HIDEACCEL <> 0 then Flags := Flags or DT_HIDEPREFIX;
  DrawTextW(DC, @Buf[0], Len, T, Flags);
  if (GetFocus = Wnd) and (SendMessage(Wnd, WM_QUERYUISTATE, 0, 0) and UISF_HIDEFOCUS = 0) then begin
    DrawTextW(DC, @Buf[0], Len, T, Flags or DT_CALCRECT);
    if Style and BS_LEFTTEXT = 0 then begin
      // DT_CALCRECT keeps the left edge; centre the rectangle vertically again.
      OffsetRect(T, 0, (R.Bottom - (T.Bottom - T.Top)) div 2 - T.Top);
    end;
    InflateRect(T, 1, 0);
    SetTextColor(DC, RGBOf(DarkColors.Ink));
    DrawFocusRect(DC, T);
  end;
  SelectObject(DC, OldFont);
end;

function CheckProc(Wnd: HWND; Msg: UINT; WP: WPARAM; LP: LPARAM; Id: UINT_PTR; Data: DWORD_PTR): LRESULT; stdcall;
var PS: TPaintStruct; DC, Mem: HDC; R: TRect; Bmp, Old: HGDIOBJ;
begin
  case Msg of
    WM_PAINT: begin
      DC := BeginPaint(Wnd, PS);
      try
        GetClientRect(Wnd, R);
        Mem := CreateCompatibleDC(DC);
        Bmp := CreateCompatibleBitmap(DC, Max(1, R.Right), Max(1, R.Bottom));
        Old := SelectObject(Mem, Bmp);
        PaintCheck(Wnd, Mem);
        BitBlt(DC, 0, 0, R.Right, R.Bottom, Mem, 0, 0, SRCCOPY);
        SelectObject(Mem, Old);
        DeleteObject(Bmp);
        DeleteDC(Mem);
      finally EndPaint(Wnd, PS) end;
      Exit(0);
    end;
    WM_PRINTCLIENT: begin
      PrintDarkClient(Wnd, HDC(WP), PaintCheck);
      Exit(0);
    end;
    WM_ERASEBKGND: begin
      DefSubclass(Wnd, Msg, WP, LP); // LCL's erase bookkeeping (see TabProc)
      Exit(1);
    end;
    // The native control repaints parts of itself here without WM_PAINT; repaint it all.
    BM_SETCHECK, BM_SETSTATE, WM_SETFOCUS, WM_KILLFOCUS, WM_ENABLE, WM_SETTEXT, WM_UPDATEUISTATE,
    WM_LBUTTONDOWN, WM_LBUTTONUP, WM_MOUSEMOVE, WM_MOUSELEAVE, WM_KEYDOWN, WM_KEYUP, WM_CAPTURECHANGED: begin
      Result := DefSubclass(Wnd, Msg, WP, LP);
      InvalidateRect(Wnd, nil, False);
      Exit;
    end;
    WM_NCDESTROY: begin
      RemoveSubclass(Wnd, CheckProc, Id);
      Windows_.Remove(Pointer(Wnd));
    end;
  end;
  Result := DefSubclass(Wnd, Msg, WP, LP);
end;

procedure DarkCheck(Wnd: HWND; Dark: Boolean);
begin
  if not DarkPaintAvailable or (Wnd = 0) then Exit;
  if Dark and (Windows_.IndexOf(Pointer(Wnd)) < 0) then begin
    if SetSubclass(Wnd, CheckProc, CheckId, 0) then Windows_.Add(Pointer(Wnd));
    InvalidateRect(Wnd, nil, True);
  end else if not Dark and (Windows_.IndexOf(Pointer(Wnd)) >= 0) then begin
    RemoveSubclass(Wnd, CheckProc, CheckId);
    Windows_.Remove(Pointer(Wnd));
    InvalidateRect(Wnd, nil, True);
  end;
end;

{ Group boxes }

procedure PaintGroup(Wnd: HWND; DC: HDC);
var
  R, T: TRect;
  Buf: array[0..255] of WideChar;
  Len: Integer;
  OldFont: HGDIOBJ;
  Size: TSize;
begin
  GetClientRect(Wnd, R);
  Fill(DC, R, DarkColors.Surface);
  OldFont := SelectObject(DC, SendMessage(Wnd, WM_GETFONT, 0, 0));
  Len := GetWindowTextW(Wnd, @Buf[0], Length(Buf));
  Size.cx := 0;
  Size.cy := 0;
  GetTextExtentPoint32W(DC, 'Wg', 2, Size);
  R.Top := Size.cy div 2;
  Frame(DC, R, DarkColors.Line);
  if Len > 0 then begin
    T := Types.Rect(8, 0, R.Right - 8, Size.cy);
    DrawTextW(DC, @Buf[0], Len, T, DT_SINGLELINE or DT_CALCRECT);
    InflateRect(T, 2, 0);
    Fill(DC, T, DarkColors.Surface);
    InflateRect(T, -2, 0);
    SetBkMode(DC, TRANSPARENT);
    if IsWindowEnabled(Wnd) then SetTextColor(DC, RGBOf(DarkColors.Ink)) else SetTextColor(DC, RGBOf(DarkColors.Dim));
    DrawTextW(DC, @Buf[0], Len, T, DT_SINGLELINE);
  end;
  SelectObject(DC, OldFont);
end;

function GroupProc(Wnd: HWND; Msg: UINT; WP: WPARAM; LP: LPARAM; Id: UINT_PTR; Data: DWORD_PTR): LRESULT; stdcall;
var PS: TPaintStruct; DC: HDC;
begin
  case Msg of
    WM_PAINT: begin
      DC := BeginPaint(Wnd, PS);
      try PaintGroup(Wnd, DC) finally EndPaint(Wnd, PS) end;
      Exit(0);
    end;
    WM_PRINTCLIENT: begin
      PrintDarkClient(Wnd, HDC(WP), PaintGroup);
      Exit(0);
    end;
    WM_ERASEBKGND: begin
      DefSubclass(Wnd, Msg, WP, LP); // LCL's erase bookkeeping (see TabProc)
      Exit(1);
    end;
    WM_SETTEXT, WM_ENABLE: begin
      Result := DefSubclass(Wnd, Msg, WP, LP);
      InvalidateRect(Wnd, nil, True);
      Exit;
    end;
    WM_NCDESTROY: begin
      RemoveSubclass(Wnd, GroupProc, Id);
      Windows_.Remove(Pointer(Wnd));
    end;
  end;
  Result := DefSubclass(Wnd, Msg, WP, LP);
end;

procedure DarkGroup(Wnd: HWND; Dark: Boolean);
begin
  if not DarkPaintAvailable or (Wnd = 0) then Exit;
  if Dark and (Windows_.IndexOf(Pointer(Wnd)) < 0) then begin
    if SetSubclass(Wnd, GroupProc, GroupId, 0) then Windows_.Add(Pointer(Wnd));
    RedrawAll(Wnd);
  end else if not Dark and (Windows_.IndexOf(Pointer(Wnd)) >= 0) then begin
    RemoveSubclass(Wnd, GroupProc, GroupId);
    Windows_.Remove(Pointer(Wnd));
    RedrawAll(Wnd);
  end;
end;

{ Frames }

procedure PaintFrame(Wnd: HWND);
var
  DC: HDC;
  W, C: TRect;
  O: TPoint;
  Style, Ex: LONG_PTR;
  Bar: TMenuBarInfo;
  Edge: TColor;
begin
  DC := GetWindowDC(Wnd);
  if DC = 0 then Exit;
  try
    GetWindowRect(Wnd, W);
    O := W.TopLeft;
    OffsetRect(W, -O.X, -O.Y);
    Style := GetWindowLongPtr(Wnd, GWL_STYLE);
    Ex := GetWindowLongPtr(Wnd, GWL_EXSTYLE);
    if Style and WS_CHILD = 0 then begin
      // A form: cover the light line under the menu bar.
      if Assigned(MenuBarInfo) and (GetMenu(Wnd) <> 0) then begin
        FillChar(Bar, SizeOf(Bar), 0);
        Bar.Size := SizeOf(Bar);
        if MenuBarInfo(Wnd, OBJID_MENU, 0, Bar) then
          Fill(DC, Types.Rect(Bar.Bar.Left - O.X, Bar.Bar.Bottom - O.Y, Bar.Bar.Right - O.X,
            Bar.Bar.Bottom - O.Y + 1), DarkColors.Surface);
      end;
      Exit;
    end;
    GetClientRect(Wnd, C);
    MapWindowPoints(Wnd, 0, C, 2);
    OffsetRect(C, -O.X, -O.Y);
    if (Ex and WS_EX_CLIENTEDGE <> 0) or (Style and WS_BORDER <> 0) then begin
      if GetFocus = Wnd then Edge := DarkColors.Accent else Edge := DarkColors.Line;
      Frame(DC, W, Edge);
      if Ex and WS_EX_CLIENTEDGE <> 0 then begin
        InflateRect(W, -1, -1);
        Frame(DC, W, DarkColors.Paper);
      end;
    end;
    if (Style and WS_VSCROLL <> 0) and (Style and WS_HSCROLL <> 0) then
      Fill(DC, Types.Rect(C.Right, C.Bottom, C.Right + GetSystemMetrics(SM_CXVSCROLL),
        C.Bottom + GetSystemMetrics(SM_CYHSCROLL)), DarkColors.Paper);
  finally
    ReleaseDC(Wnd, DC);
  end;
end;

// Windows draws the hint of an empty edit in a grey meant for white paper.
procedure PaintHint(Wnd: HWND; DC: HDC);
var R: TRect; Buf: array[0..255] of WideChar; OldFont: HGDIOBJ;
begin
  Buf[0] := #0;
  SendMessageW(Wnd, EM_GETCUEBANNER, WPARAM(@Buf[0]), Length(Buf));
  if Buf[0] = #0 then Exit;
  SendMessageW(Wnd, EM_GETRECT, 0, LPARAM(@R));
  Fill(DC, R, DarkColors.Paper);
  OldFont := SelectObject(DC, SendMessageW(Wnd, WM_GETFONT, 0, 0));
  SetBkMode(DC, TRANSPARENT);
  SetTextColor(DC, RGBOf(DarkColors.Hint));
  DrawTextW(DC, @Buf[0], -1, R, DT_LEFT or DT_SINGLELINE or DT_NOPREFIX or DT_END_ELLIPSIS);
  SelectObject(DC, OldFont);
end;

function FrameProc(Wnd: HWND; Msg: UINT; WP: WPARAM; LP: LPARAM; Id: UINT_PTR; Data: DWORD_PTR): LRESULT; stdcall;
var DC: HDC; Saved: Integer;
begin
  case Msg of
    WM_PAINT: if (Data <> 0) and (GetWindowTextLengthW(Wnd) = 0) then begin
      Result := DefSubclass(Wnd, Msg, WP, LP);
      HideCaret(Wnd);
      DC := GetDC(Wnd);
      try PaintHint(Wnd, DC) finally ReleaseDC(Wnd, DC) end;
      ShowCaret(Wnd);
      Exit;
    end;
    WM_PRINTCLIENT: if (Data <> 0) and (GetWindowTextLengthW(Wnd) = 0) then begin
      DC := HDC(WP);
      Saved := SaveDC(DC);
      if Saved = 0 then Exit(0);
      try
        Result := DefSubclass(Wnd, Msg, WP, LP);
        PaintHint(Wnd, DC);
      finally RestoreDC(DC, Saved) end;
      Exit;
    end;
    WM_NCPAINT, WM_NCACTIVATE: begin
      Result := DefSubclass(Wnd, Msg, WP, LP);
      PaintFrame(Wnd);
      Exit;
    end;
    WM_SETFOCUS, WM_KILLFOCUS: begin
      Result := DefSubclass(Wnd, Msg, WP, LP);
      RedrawWindow(Wnd, nil, 0, RDW_FRAME or RDW_INVALIDATE);
      Exit;
    end;
    WM_NCDESTROY: begin
      RemoveSubclass(Wnd, FrameProc, Id);
      Frames.Remove(Pointer(Wnd));
    end;
  end;
  Result := DefSubclass(Wnd, Msg, WP, LP);
end;

procedure DarkFrame(Wnd: HWND; Dark: Boolean);
var Name: array[0..15] of WideChar;
begin
  if not DarkPaintAvailable or (Wnd = 0) then Exit;
  if Dark and (Frames.IndexOf(Pointer(Wnd)) < 0) then begin
    Name[0] := #0;
    GetClassNameW(Wnd, @Name[0], Length(Name));
    // Only edits have a hint.
    if SetSubclass(Wnd, FrameProc, FrameId, Ord(lstrcmpiW(@Name[0], 'Edit') = 0)) then Frames.Add(Pointer(Wnd));
    RedrawWindow(Wnd, nil, 0, RDW_FRAME or RDW_INVALIDATE);
  end else if not Dark and (Frames.IndexOf(Pointer(Wnd)) >= 0) then begin
    RemoveSubclass(Wnd, FrameProc, FrameId);
    Frames.Remove(Pointer(Wnd));
    RedrawWindow(Wnd, nil, 0, RDW_FRAME or RDW_INVALIDATE);
  end;
end;

{ Menus }

procedure TMenuPainter.DrawItem(Sender: TObject; ACanvas: TCanvas; ARect: Types.TRect; AState: LCLType.TOwnerDrawState);
var
  Item: TMenuItem;
  DC: HDC;
  R, Check: TRect;
  Hot, Bar, Enabled: Boolean;
  Flags: UINT;
  Back: TColor;
  S, Keys: WideString;
  Tab: Integer;
  P: HPEN;
  OldPen: HGDIOBJ;
  Gap, Y: Integer;
begin
  Item := TMenuItem(Sender);
  DC := ACanvas.Handle;
  Bar := Item.IsInMenuBar;
  Enabled := Item.Enabled and not (LCLType.odDisabled in AState) and not (LCLType.odGrayed in AState);
  Hot := (LCLType.odSelected in AState) or (LCLType.odHotLight in AState);
  if Bar then Back := DarkColors.Surface else Back := DarkColors.Paper;
  if Hot and Enabled then Back := DarkColors.Hover;
  Fill(DC, ARect, Back);
  if Item.IsLine then begin
    Y := (ARect.Top + ARect.Bottom) div 2;
    Fill(DC, Types.Rect(ARect.Left + 4, Y, ARect.Right - 4, Y + 1), DarkColors.Line);
    Exit;
  end;
  SetBkMode(DC, TRANSPARENT);
  if Enabled then SetTextColor(DC, RGBOf(DarkColors.Ink)) else SetTextColor(DC, RGBOf(DarkColors.Dim));
  Flags := DT_SINGLELINE or DT_VCENTER;
  if LCLType.odNoAccel in AState then Flags := Flags or DT_HIDEPREFIX;
  R := ARect;
  S := UTF8Decode(Item.Caption);
  if Bar then begin
    DrawTextW(DC, PWideChar(S), Length(S), R, Flags or DT_CENTER);
    Exit;
  end;
  // Popup item: check area, caption, shortcut, submenu arrow.
  Gap := ARect.Bottom - ARect.Top;
  if Item.Checked then begin
    Check := Types.Rect(ARect.Left, ARect.Top, ARect.Left + Gap, ARect.Bottom);
    P := CreatePen(PS_SOLID, 2, GetTextColor(DC));
    OldPen := SelectObject(DC, P);
    Y := (Check.Top + Check.Bottom) div 2;
    if Item.RadioItem then begin
      Ellipse(DC, Check.Left + Gap div 2 - 3, Y - 3, Check.Left + Gap div 2 + 3, Y + 3);
    end else begin
      MoveToEx(DC, Check.Left + Gap div 2 - 4, Y, nil);
      LineTo(DC, Check.Left + Gap div 2 - 1, Y + 3);
      LineTo(DC, Check.Left + Gap div 2 + 4, Y - 3);
    end;
    SelectObject(DC, OldPen);
    DeleteObject(P);
  end;
  R.Left := ARect.Left + Gap + 4;
  R.Right := ARect.Right - Gap;
  // A tab in the caption starts a shortcut shown only (as Windows menus do).
  Keys := '';
  Tab := Pos(#9, S);
  if Tab > 0 then begin
    Keys := Copy(S, Tab + 1, MaxInt);
    S := Copy(S, 1, Tab - 1);
  end;
  DrawTextW(DC, PWideChar(S), Length(S), R, Flags or DT_LEFT);
  if Item.ShortCut <> 0 then Keys := UTF8Decode(ShortCutToText(Item.ShortCut));
  if Keys <> '' then
    DrawTextW(DC, PWideChar(Keys), Length(Keys), R, DT_SINGLELINE or DT_VCENTER or DT_RIGHT or DT_NOPREFIX);
  if Item.Count > 0 then begin
    Check := Types.Rect(ARect.Right - Gap, ARect.Top, ARect.Right, ARect.Bottom);
    if Enabled then Chevron(DC, Check, DarkColors.Ink, False) else Chevron(DC, Check, DarkColors.Dim, False);
    // Windows draws its own (dark) submenu arrow after this; keep it out of the item.
    ExcludeClipRect(DC, Check.Left, Check.Top, Check.Right, Check.Bottom);
  end;
end;

procedure MenuBackground(Handle: HMENU; Dark: Boolean);
var Info: TMenuInfo;
begin
  if not Assigned(SetMenuInfoW) or (Handle = 0) then Exit;
  FillChar(Info, SizeOf(Info), 0);
  Info.cbSize := SizeOf(Info);
  Info.fMask := MIM_BACKGROUND or MIM_APPLYTOSUBMENUS;
  if Dark then Info.hbrBack := MenuBrush else Info.hbrBack := 0;
  SetMenuInfoW(Handle, Info);
end;

procedure DarkMenu(Menu: TMenu; Dark: Boolean);
  procedure Backgrounds(Item: TMenuItem);
  var I: Integer;
  begin
    if Item.Count = 0 then Exit;
    if Item.HandleAllocated then MenuBackground(Item.Handle, Dark);
    for I := 0 to Item.Count - 1 do Backgrounds(Item.Items[I]);
  end;
begin
  if Menu = nil then Exit;
  if Dark then Menu.OnDrawItem := Painter.DrawItem
  else if TMethod(Menu.OnDrawItem).Data = Pointer(Painter) then
    Menu.OnDrawItem := nil;
  if Menu.HandleAllocated then MenuBackground(Menu.Handle, Dark);
  Backgrounds(Menu.Items);
  // The menu bar redraws with the new colours.
  if (Menu is TMainMenu) and (Menu.Parent is TWinControl) and TWinControl(Menu.Parent).HandleAllocated then
    DrawMenuBar(TWinControl(Menu.Parent).Handle);
end;

procedure UpdateDarkBrushes;
begin
  // Every themed menu holds this brush, so it lasts as long as its colour.
  // Deleting it on each call left the menu bar white at its next redraw.
  if (MenuBrush <> 0) and (BrushColor = RGBOf(DarkColors.Paper)) then Exit;
  BrushColor := RGBOf(DarkColors.Paper);
  if MenuBrush <> 0 then DeleteObject(MenuBrush);
  if ListBrush <> 0 then DeleteObject(ListBrush);
  MenuBrush := CreateSolidBrush(RGBOf(DarkColors.Paper));
  ListBrush := CreateSolidBrush(RGBOf(DarkColors.Paper));
end;

var Lib: HMODULE;

initialization
  Windows_ := TFPList.Create;
  Frames := TFPList.Create;
  Painter := TMenuPainter.Create;
  Lib := LoadLibrary('comctl32.dll');
  if Lib <> 0 then begin
    SetSubclass := TSetWindowSubclass(GetProcAddress(Lib, 'SetWindowSubclass'));
    RemoveSubclass := TRemoveWindowSubclass(GetProcAddress(Lib, 'RemoveWindowSubclass'));
    GetSubclass := TGetWindowSubclass(GetProcAddress(Lib, 'GetWindowSubclass'));
    DefSubclass := TDefSubclassProc(GetProcAddress(Lib, 'DefSubclassProc'));
  end;
  Lib := GetModuleHandle('user32.dll');
  ComboInfo := TGetComboBoxInfo(GetProcAddress(Lib, 'GetComboBoxInfo'));
  SetMenuInfoW := TSetMenuInfo(GetProcAddress(Lib, 'SetMenuInfo'));
  MenuBarInfo := TGetMenuBarInfo(GetProcAddress(Lib, 'GetMenuBarInfo'));
  Lib := LoadLibrary('uxtheme.dll');
  if Lib <> 0 then begin
    SetTheme := TSetWindowTheme(GetProcAddress(Lib, 'SetWindowTheme'));
    OpenTheme := TOpenThemeData(GetProcAddress(Lib, 'OpenThemeData'));
    CloseTheme := TCloseThemeData(GetProcAddress(Lib, 'CloseThemeData'));
    DrawThemeBack := TDrawThemeBackground(GetProcAddress(Lib, 'DrawThemeBackground'));
    ThemePartSize := TGetThemePartSize(GetProcAddress(Lib, 'GetThemePartSize'));
  end;
finalization
  Painter.Free;
  Windows_.Free;
  Frames.Free;
  if MenuBrush <> 0 then DeleteObject(MenuBrush);
  if ListBrush <> 0 then DeleteObject(ListBrush);
end.
