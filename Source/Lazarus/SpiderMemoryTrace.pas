// SPDX-License-Identifier: GPL-2.0-or-later
// Linked only in the native Spiderweb memory audit build.
unit SpiderMemoryTrace;

{$mode delphi}{$H+}

interface

uses Windows;

const SpiderResourceMessage = WM_APP + $532;

procedure TraceSpiderMemory(const Event: String; A: Int64 = 0; B: Int64 = 0;
  C: Int64 = 0; D: Int64 = 0);
procedure TraceSpiderBitmap(DC: HDC);
procedure TraceRetainedSpiderBitmap(const Event: String);
procedure TraceSpiderResources(Stage, Cycle: Integer);
function SpiderAuditDirectRebuild: Boolean;
// With LAPIS_SPIDER_MESSAGE_TRACE=1, log each message the UI thread retrieves.
procedure TraceUiMessages;

implementation

uses SysUtils, Graphics, LCLResCache, AVL_Tree, Controls;

type
  // The pinned LCL exports these caches. This read-only probe enumerates the
  // native entries and their reference counts while holding the cache lock.
  TResourceCacheProbe = class(TResourceCache)
    procedure TraceEntries(const Kind: String; Stage, Cycle: Integer);
  end;

var
  Trace: THandle;
  Lock: TRTLCriticalSection;
  BitmapPeak: Int64;
  LastBitmap: HGDIOBJ;
  DirectRebuild: Boolean;

procedure TraceSpiderMemory(const Event: String; A, B, C, D: Int64);
var Stamp: Int64; Line: String; Written: DWORD;
begin
  if Trace = INVALID_HANDLE_VALUE then Exit;
  QueryPerformanceCounter(Stamp);
  Line := Format('%d,%s,%d,%d,%d,%d'#10, [Stamp, Event, A, B, C, D]);
  EnterCriticalSection(Lock);
  try
    if not WriteFile(Trace, Line[1], Length(Line), Written, nil) then RaiseLastOSError;
  finally
    LeaveCriticalSection(Lock);
  end;
end;

procedure TraceSpiderBitmap(DC: HDC);
var Bitmap: Windows.TBitmap; Selected: HGDIOBJ; Bytes: Int64;
begin
  if Trace = INVALID_HANDLE_VALUE then Exit;
  Selected := GetCurrentObject(DC, OBJ_BITMAP);
  if (Selected = 0) or (GetObjectW(Selected, SizeOf(Bitmap), @Bitmap) <> SizeOf(Bitmap)) then Exit;
  LastBitmap := Selected;
  Bytes := Int64(Bitmap.bmWidthBytes) * Abs(Bitmap.bmHeight) * Bitmap.bmPlanes;
  if Bytes <= BitmapPeak then Exit;
  BitmapPeak := Bytes;
  TraceSpiderMemory('canvas_bitmap_peak', Bytes, Bitmap.bmWidth, Bitmap.bmHeight, Bitmap.bmBitsPixel);
end;

procedure TraceRetainedSpiderBitmap(const Event: String);
var Bitmap: Windows.TBitmap; Bytes: Int64;
begin
  if LastBitmap = 0 then Exit;
  Bytes := 0;
  if GetObjectW(LastBitmap, SizeOf(Bitmap), @Bitmap) = SizeOf(Bitmap) then
    Bytes := Int64(Bitmap.bmWidthBytes) * Abs(Bitmap.bmHeight) * Bitmap.bmPlanes;
  TraceSpiderMemory(Event, Bytes, LastBitmap);
end;

procedure TResourceCacheProbe.TraceEntries(const Kind: String; Stage, Cycle: Integer);
var Node: TAVLTreeNode; Item: TResourceCacheItem; LiveCount, UnusedCount: Integer;
begin
  LiveCount := 0;
  UnusedCount := 0;
  Self.Lock;
  try
    Node := FItems.FindLowest;
    while Node <> nil do begin
      Item := TResourceCacheItem(Node.Data);
      if GetObjectType(Item.Handle) <> 0 then begin
        Inc(LiveCount);
        if Item.ReferenceCount = 0 then Inc(UnusedCount);
        if Stage <> 1 then
          TraceSpiderMemory(Kind + '_handle', Stage, Cycle, Item.Handle, Item.ReferenceCount);
      end;
      Node := FItems.FindSuccessor(Node);
    end;
  finally
    Self.Unlock;
  end;
  TraceSpiderMemory(Kind, Stage, Cycle, LiveCount, UnusedCount);
end;

procedure TraceSpiderResources(Stage, Cycle: Integer);
var Bitmap: Windows.TBitmap; Bytes: Int64;
begin
  if Trace = INVALID_HANDLE_VALUE then Exit;
  TraceSpiderMemory('cleanup_resources', Stage, Cycle,
    GetGuiResources(GetCurrentProcess, 0), GetGuiResources(GetCurrentProcess, 1));
  TResourceCacheProbe(FontResourceCache).TraceEntries('cleanup_fonts', Stage, Cycle);
  TResourceCacheProbe(PenResourceCache).TraceEntries('cleanup_pens', Stage, Cycle);
  TResourceCacheProbe(BrushResourceCache).TraceEntries('cleanup_brushes', Stage, Cycle);
  Bytes := 0;
  if (LastBitmap <> 0) and (GetObjectW(LastBitmap, SizeOf(Bitmap), @Bitmap) = SizeOf(Bitmap)) then
    Bytes := Int64(Bitmap.bmWidthBytes) * Abs(Bitmap.bmHeight) * Bitmap.bmPlanes;
  TraceSpiderMemory('cleanup_bitmap', Stage, Cycle, Bytes, LastBitmap);
end;

function SpiderAuditDirectRebuild: Boolean;
begin
  Result := DirectRebuild;
end;

var MessageHook: HHOOK;

function MessageTraced(Code: Integer; W: WPARAM; L: LPARAM): LRESULT; stdcall;
var Msg: PMsg; Control: TWinControl; Name: String;
begin
  if (Code = HC_ACTION) and (W = PM_REMOVE) then begin
    Msg := PMsg(L);
    Control := FindControl(Msg^.hwnd);
    Name := 'msg';
    if Control <> nil then Name := 'msg ' + Control.ClassName + ' ' + Control.Name;
    TraceSpiderMemory(Name, Msg^.message, Msg^.hwnd, Msg^.wParam);
  end;
  Result := CallNextHookEx(MessageHook, Code, W, L);
end;

procedure TraceUiMessages;
begin
  if (Trace = INVALID_HANDLE_VALUE) or (GetEnvironmentVariable('LAPIS_SPIDER_MESSAGE_TRACE') <> '1') then Exit;
  MessageHook := SetWindowsHookExW(WH_GETMESSAGE, @MessageTraced, 0, GetCurrentThreadId);
end;

procedure OpenTrace;
var Name: UnicodeString;
begin
  Trace := INVALID_HANDLE_VALUE;
  Name := UTF8Decode(GetEnvironmentVariable('LAPIS_SPIDER_MEMORY_TRACE'));
  if Name = '' then Exit;
  DirectRebuild := GetEnvironmentVariable('LAPIS_SPIDER_DIRECT_REBUILD') = '1';
  Trace := CreateFileW(PWideChar(Name), GENERIC_WRITE, FILE_SHARE_READ or FILE_SHARE_WRITE,
    nil, CREATE_NEW, FILE_ATTRIBUTE_NORMAL, 0);
  if Trace = INVALID_HANDLE_VALUE then RaiseLastOSError;
end;

initialization
  InitCriticalSection(Lock);
  OpenTrace;
finalization
  if Trace <> INVALID_HANDLE_VALUE then CloseHandle(Trace);
  DoneCriticalSection(Lock);
end.
