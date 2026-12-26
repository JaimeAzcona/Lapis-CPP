// SPDX-License-Identifier: GPL-2.0-or-later
// The results list. The native list box gets empty strings: it copies all its texts again
// and again while it grows, so long lists took minutes. It asks here for the real ones.
// Rows are either added one by one (Items) or made by their owner when they are needed.
unit LclResultList;

{$mode delphi}{$H+}

interface

uses Classes, SysUtils, Controls, StdCtrls, Graphics, LCLType, LMessages;

type
  // rdStart: only how the text begins; rdKnown: all of it that needs no file; rdAll.
  TRowDetail = (rdStart, rdKnown, rdAll);
  // The text of one row. The result is False if a file must be read to complete it.
  TRowText = function(Index: Integer; Detail: TRowDetail; out Text: String): Boolean of object;
  TOpenLines = function(const FileName: String): TStrings of object;

  // Lines of the files a list points at, each file taken once: from its editor if it is
  // open, else from the disk. The texts from the disk are limited, so the oldest are dropped
  // and read again when their rows come back.
  TSourceLines = class
  private type
    TSource = record
      Name: String;
      Lines: TStringList;
      Bytes: Int64;
      Kept: Boolean;
    end;
  private
    FSources: array of TSource; // the last used one last
    FOpenLines: TOpenLines;
    FBytes: Int64;
    FReads: Integer;
    function Find(const FileName: String): Integer;
    procedure Add(const FileName: String; Lines: TStringList; Kept: Boolean);
    procedure Drop(I: Integer);
  public
    Limit: Int64;
    constructor Create(const OpenLines: TOpenLines);
    destructor Destroy; override;
    procedure Clear;
    // Keeps what an editor shows now.
    procedure Keep(const FileName: String; Lines: TStrings);
    // '' if there is no such line. False: the file is not here yet and Read is False.
    function Line(const FileName: String; Number: Integer; Read: Boolean; out Text: String): Boolean;
    property Reads: Integer read FReads; // files read from the disk (for tests)
    property Bytes: Int64 read FBytes;
  end;

  TResultList = class(TListBox)
  private
    FRows: TStrings;
    FIndex, FTop: Integer; // while there is no window
    FFresh: Boolean;       // other rows: no selection, top row first
    FSpent, FDrawn: QWord; // time taken by the rows drawn in this round, ms
    FWaiting: Boolean;     // rows without their source line are on screen
    FOnRelease: TNotifyEvent;
    procedure Sync;
    procedure FitRows;
    procedure MoreRows;
    function FindRow(const Start: String; After: Integer): Integer;
    procedure LMDrawListItem(var Message: TLMDrawListItem); message LM_DRAWLISTITEM;
  protected
    procedure CreateWnd; override;
    procedure FinalizeWnd; override;
    function GetItemIndex: Integer; override;
    procedure SetItemIndex(Value: Integer); override;
    procedure SetItems(Value: TStrings); override;
    function RowCount: Integer;
  public
    constructor Create(Owner: TComponent); override;
    destructor Destroy; override;
    procedure Clear; override;
    // Count rows whose texts Source makes. OnRelease is called when they go.
    procedure ShowRows(Count: Integer; const Source: TRowText; const Release: TNotifyEvent = nil);
    procedure UTF8KeyPress(var Key: TUTF8Char); override;
    property Items: TStrings read FRows write SetItems;
    property Count: Integer read RowCount;
  end;

implementation

uses Windows, LazUTF8, Win32Proc;

const
  ReadTime = 30; // ms of file reading before the user's input gets its turn
  MoreRowsMessage = WM_APP + $1A5;

type
  TSubclassProc = function(Wnd: HWND; Msg: UINT; WP: WPARAM; LP: LPARAM; Id: UINT_PTR; Data: DWORD_PTR): LRESULT; stdcall;

  // The made rows, then the added ones.
  TResultRows = class(TStrings)
  private
    FList: TResultList;
    FMade: Integer;
    FSource: TRowText;
    FAdded: TStringList;
    procedure Changed;
    procedure CheckAdded(Index: Integer);
  protected
    function Get(Index: Integer): String; override;
    function GetCount: Integer; override;
    procedure Put(Index: Integer; const S: String); override;
    procedure SetUpdateState(Updating: Boolean); override;
  public
    constructor Create(List: TResultList);
    destructor Destroy; override;
    procedure Clear; override;
    procedure Delete(Index: Integer); override;
    procedure Insert(Index: Integer; const S: String); override;
    function Row(Index: Integer; Detail: TRowDetail; out Text: String): Boolean;
  end;

function SetWindowSubclass(Wnd: HWND; Proc: TSubclassProc; Id: UINT_PTR; Data: DWORD_PTR): BOOL; stdcall; external 'comctl32.dll' index 410;
function RemoveWindowSubclass(Wnd: HWND; Proc: TSubclassProc; Id: UINT_PTR): BOOL; stdcall; external 'comctl32.dll' index 412;
function DefSubclassProc(Wnd: HWND; Msg: UINT; WP: WPARAM; LP: LPARAM): LRESULT; stdcall; external 'comctl32.dll' index 413;

{ TSourceLines }

constructor TSourceLines.Create(const OpenLines: TOpenLines);
begin
  FOpenLines := OpenLines;
  Limit := 16 * 1024 * 1024;
end;

destructor TSourceLines.Destroy;
begin
  Clear;
  inherited;
end;

procedure TSourceLines.Clear;
var I: Integer;
begin
  for I := 0 to High(FSources) do FSources[I].Lines.Free;
  FSources := nil;
  FBytes := 0;
end;

procedure TSourceLines.Drop(I: Integer);
begin
  Dec(FBytes, FSources[I].Bytes);
  FSources[I].Lines.Free;
  Delete(FSources, I, 1);
end;

function TSourceLines.Find(const FileName: String): Integer;
var Source: TSource;
begin
  Result := High(FSources);
  while (Result >= 0) and (FSources[Result].Name <> FileName) do Dec(Result);
  if (Result < 0) or (Result = High(FSources)) then Exit;
  Source := FSources[Result];
  Delete(FSources, Result, 1);
  Insert(Source, FSources, Length(FSources));
  Result := High(FSources);
end;

procedure TSourceLines.Add(const FileName: String; Lines: TStringList; Kept: Boolean);
const MostFiles = 512;
var Source: TSource; I: Integer;
begin
  Source.Name := FileName;
  Source.Lines := Lines;
  Source.Kept := Kept;
  Source.Bytes := 0;
  if not Kept then
    for I := 0 to Lines.Count - 1 do Inc(Source.Bytes, Length(Lines[I]) + 48); // and what each string costs
  Inc(FBytes, Source.Bytes);
  Insert(Source, FSources, Length(FSources));
  I := 0;
  while (I < High(FSources)) and ((FBytes > Limit) or (Length(FSources) > MostFiles)) do
    if FSources[I].Kept then Inc(I) else Drop(I);
end;

procedure TSourceLines.Keep(const FileName: String; Lines: TStrings);
var Copied: TStringList;
begin
  if Find(FileName) >= 0 then Exit;
  Copied := TStringList.Create;
  Copied.AddStrings(Lines);
  Add(FileName, Copied, True);
end;

function TSourceLines.Line(const FileName: String; Number: Integer; Read: Boolean; out Text: String): Boolean;
var I: Integer; Open: TStrings; Lines: TStringList;
begin
  Text := '';
  I := Find(FileName);
  if I < 0 then begin
    if not Read then Exit(False);
    Open := nil;
    if Assigned(FOpenLines) then Open := FOpenLines(FileName);
    if Assigned(Open) then Keep(FileName, Open)
    else begin
      Inc(FReads);
      Lines := TStringList.Create;
      try if FileExists(FileName) then Lines.LoadFromFile(FileName) except Lines.Clear end;
      Add(FileName, Lines, False);
    end;
    I := High(FSources);
  end;
  Result := True;
  with FSources[I] do
    if (Number >= 1) and (Number <= Lines.Count) then Text := Trim(Lines[Number - 1]);
end;

{ TResultRows }

constructor TResultRows.Create(List: TResultList);
begin
  inherited Create;
  FList := List;
  FAdded := TStringList.Create;
end;

destructor TResultRows.Destroy;
begin
  FAdded.Free;
  inherited;
end;

function TResultRows.GetCount: Integer;
begin Result := FMade + FAdded.Count end;

function TResultRows.Row(Index: Integer; Detail: TRowDetail; out Text: String): Boolean;
begin
  if Index < FMade then Exit(FSource(Index, Detail, Text));
  Text := FAdded[Index - FMade];
  Result := True;
end;

function TResultRows.Get(Index: Integer): String;
begin
  if (Index < 0) or (Index >= Count) then Error('No row %d', Index);
  Row(Index, rdAll, Result);
end;

procedure TResultRows.CheckAdded(Index: Integer);
begin
  if Index < FMade then Error('Row %d belongs to its owner', Index);
end;

procedure TResultRows.Changed;
begin
  if UpdateCount = 0 then FList.Sync;
end;

procedure TResultRows.Put(Index: Integer; const S: String);
begin
  CheckAdded(Index);
  FAdded[Index - FMade] := S;
  Changed;
end;

procedure TResultRows.Insert(Index: Integer; const S: String);
begin
  CheckAdded(Index);
  FAdded.Insert(Index - FMade, S);
  Changed;
end;

procedure TResultRows.Delete(Index: Integer);
begin
  CheckAdded(Index);
  FAdded.Delete(Index - FMade);
  Changed;
end;

procedure TResultRows.Clear;
var Release: TNotifyEvent;
begin
  FMade := 0;
  FSource := nil;
  FAdded.Clear;
  FList.FFresh := True;
  FList.FIndex := -1;
  FList.FTop := 0;
  Release := FList.FOnRelease;
  FList.FOnRelease := nil;
  Changed;
  if Assigned(Release) then Release(FList);
end;

procedure TResultRows.SetUpdateState(Updating: Boolean);
begin
  if not Updating then FList.Sync;
end;

{ TResultList }

// Assistive tools and other programs ask the list itself for its texts.
function ListProc(Wnd: HWND; Msg: UINT; WP: WPARAM; LP: LPARAM; Id: UINT_PTR; Data: DWORD_PTR): LRESULT; stdcall;
var List: TResultList; Text: UnicodeString;
begin
  List := TResultList(Data);
  case Msg of
    LB_GETTEXT, LB_GETTEXTLEN: begin
      if WP >= WPARAM(List.Count) then Exit(LB_ERR);
      Text := UTF8ToUTF16(List.Items[WP]);
      if Msg = LB_GETTEXT then Move(PWideChar(Text)^, Pointer(LP)^, (Length(Text) + 1) * SizeOf(WideChar));
      Exit(Length(Text));
    end;
    LB_FINDSTRING, LB_SELECTSTRING: begin
      Result := List.FindRow(UTF16ToUTF8(PWideChar(LP)), Integer(WP));
      if (Msg = LB_SELECTSTRING) and (Result >= 0) then SendMessageW(Wnd, LB_SETCURSEL, Result, 0);
      Exit;
    end;
    WM_SETFONT: begin
      Result := DefSubclassProc(Wnd, Msg, WP, LP);
      List.FitRows;
      Exit;
    end;
    MoreRowsMessage: begin
      List.MoreRows;
      Exit(0);
    end;
    WM_NCDESTROY: RemoveWindowSubclass(Wnd, ListProc, Id);
  end;
  Result := DefSubclassProc(Wnd, Msg, WP, LP);
end;

constructor TResultList.Create(Owner: TComponent);
begin
  FRows := TResultRows.Create(Self);
  FIndex := -1;
  inherited;
  Style := lbOwnerDrawFixed;
end;

destructor TResultList.Destroy;
begin
  inherited;
  FRows.Free;
end;

procedure TResultList.CreateWnd;
begin
  inherited;
  SetWindowSubclass(Handle, ListProc, 1, DWORD_PTR(Self));
  FWaiting := False;
  FitRows;
  Sync;
end;

procedure TResultList.FinalizeWnd;
begin
  FIndex := ItemIndex;
  FTop := TopIndex;
  FFresh := True;
  SendMessageW(Handle, LB_RESETCONTENT, 0, 0); // else every row is copied
  inherited;
end;

// As high as the rows of a list with strings.
procedure TResultList.FitRows;
var Wnd: HWND; DC: HDC; FontHandle, Old: HGDIOBJ; M: TTextMetricW;
begin
  Wnd := Handle;
  DC := GetDC(Wnd);
  if DC = 0 then Exit;
  Old := 0;
  try
    // WM_GETFONT returns the handle bits in a signed, pointer-sized LRESULT.
    FontHandle := HGDIOBJ(SendMessageW(Wnd, WM_GETFONT, 0, 0));
    if FontHandle <> 0 then Old := SelectObject(DC, FontHandle);
    if GetTextMetricsW(DC, @M) then SendMessageW(Wnd, LB_SETITEMHEIGHT, 0, M.tmHeight);
  finally
    if Old <> 0 then SelectObject(DC, Old);
    ReleaseDC(Wnd, DC);
  end;
end;

// The box tells its parent about every row that goes. Nobody needs that.
function NoDeleteProc(Wnd: HWND; Msg: UINT; WP: WPARAM; LP: LPARAM; Id: UINT_PTR; Data: DWORD_PTR): LRESULT; stdcall;
begin
  if Msg = WM_DELETEITEM then Result := 1 else Result := DefSubclassProc(Wnd, Msg, WP, LP);
end;

// Gives the window as many rows. Rows added below keep the selection and the place.
procedure TResultList.Sync;
var I, Old: Integer; Empty: WideChar; Direct: Windows.WNDPROC; Above: HWND;
begin
  if not HandleAllocated then Exit;
  SendMessageW(Handle, WM_SETREDRAW, 0, 0);
  // Straight to the native box: a hundred thousand messages take too long through LCL.
  Direct := GetWin32WindowInfo(Handle)^.DefWndProc;
  Above := GetParent(Handle);
  Old := SendMessageW(Handle, LB_GETCOUNT, 0, 0);
  if RowCount < Old then begin
    SetWindowSubclass(Above, NoDeleteProc, 1, 0);
    if FFresh then begin
      CallWindowProcW(Direct, Handle, LB_RESETCONTENT, 0, 0);
      Old := 0;
    end else
      for I := Old - 1 downto RowCount do CallWindowProcW(Direct, Handle, LB_DELETESTRING, I, 0);
    RemoveWindowSubclass(Above, NoDeleteProc, 1);
  end;
  Empty := #0;
  if RowCount > Old then SendMessageW(Handle, LB_INITSTORAGE, RowCount - Old, (RowCount - Old) * SizeOf(Empty));
  for I := Old to RowCount - 1 do CallWindowProcW(Direct, Handle, LB_ADDSTRING, 0, LPARAM(@Empty));
  if FFresh then SendMessageW(Handle, LB_SETCURSEL, WPARAM(FIndex), 0);
  if FFresh then SendMessageW(Handle, LB_SETTOPINDEX, FTop, 0);
  FFresh := False;
  FIndex := -1;
  FTop := 0;
  SendMessageW(Handle, WM_SETREDRAW, 1, 0);
  RedrawWindow(Handle, nil, 0, RDW_INVALIDATE or RDW_ERASE or RDW_FRAME);
end;

function TResultList.RowCount: Integer;
begin Result := FRows.Count end;

procedure TResultList.Clear;
begin FRows.Clear end;

procedure TResultList.SetItems(Value: TStrings);
begin FRows.Assign(Value) end;

procedure TResultList.ShowRows(Count: Integer; const Source: TRowText; const Release: TNotifyEvent);
begin
  FRows.BeginUpdate;
  try
    FRows.Clear;
    TResultRows(FRows).FSource := Source;
    TResultRows(FRows).FMade := Count;
    FOnRelease := Release;
  finally FRows.EndUpdate end;
end;

function TResultList.GetItemIndex: Integer;
begin
  if HandleAllocated then Result := inherited GetItemIndex else Result := FIndex;
end;

procedure TResultList.SetItemIndex(Value: Integer);
begin
  if HandleAllocated then inherited SetItemIndex(Value)
  else if Value < RowCount then FIndex := Value
  else raise EListError.CreateFmt('No row %d', [Value]);
end;

procedure TResultList.MoreRows;
begin
  FWaiting := False;
  FSpent := 0;
  RedrawWindow(Handle, nil, 0, RDW_INVALIDATE);
end;

procedure TResultList.LMDrawListItem(var Message: TLMDrawListItem);
var Text: String; Wide: UnicodeString; T: QWord; Ink, Paper: TColor; Full: Boolean; Detail: TRowDetail;
begin
  with Message.DrawListItemStruct^ do begin
    Text := '';
    if ItemID < UINT(RowCount) then begin
      T := GetTickCount64;
      if T - FDrawn > 100 then FSpent := 0;
      if FSpent < ReadTime then Detail := rdAll else Detail := rdKnown;
      Full := TResultRows(FRows).Row(ItemID, Detail, Text);
      FDrawn := GetTickCount64;
      Inc(FSpent, FDrawn - T);
      // Posted, not queued with the application: it also comes while a scroll bar is dragged.
      if not Full and not FWaiting then FWaiting := PostMessageW(Self.Handle, MoreRowsMessage, 0, 0);
    end;
    Paper := Self.Color;
    if Paper = clDefault then Paper := clWindow;
    Ink := Self.Font.Color;
    if Ink = clDefault then Ink := clWindowText;
    if not Self.Enabled then Ink := clGrayText;
    if (LCLType.odSelected in ItemState) and (ItemID <> UINT(-1)) then begin
      Paper := clHighlight;
      Ink := clHighlightText;
    end;
    SetBkColor(DC, ColorToRGB(Paper));
    SetTextColor(DC, ColorToRGB(Ink));
    Wide := UTF8ToUTF16(Text);
    ExtTextOutW(DC, Area.Left + 2, Area.Top, ETO_OPAQUE or ETO_CLIPPED, @Area, PWideChar(Wide), Length(Wide), nil);
    if (LCLType.odFocused in ItemState) and not (LCLType.odNoFocusRect in ItemState) then
      Windows.DrawFocusRect(DC, Area);
  end;
end;

// The next row that starts so, from the top again after the last one.
function TResultList.FindRow(const Start: String; After: Integer): Integer;
var I: Integer; Text: String;
begin
  for I := 1 to RowCount do begin
    Result := (After + I) mod RowCount;
    TResultRows(FRows).Row(Result, rdStart, Text);
    if AnsiStrLIComp(PChar(Text), PChar(Start), Length(Start)) = 0 then Exit;
  end;
  Result := -1;
end;

// A typed letter goes to the next row that starts with it, as in a list with strings.
procedure TResultList.UTF8KeyPress(var Key: TUTF8Char);
var I: Integer;
begin
  inherited;
  if (Key = '') or (Key[1] <= ' ') then Exit;
  I := FindRow(Key, ItemIndex);
  if I >= 0 then ItemIndex := I;
  Key := '';
end;

initialization
  Classes.RegisterClass(TResultList);
end.
