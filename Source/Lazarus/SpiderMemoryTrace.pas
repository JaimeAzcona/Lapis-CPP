// SPDX-License-Identifier: GPL-2.0-or-later
// Linked only in the native Spiderweb memory audit build.
unit SpiderMemoryTrace;

{$mode delphi}{$H+}

interface

uses Windows;

procedure TraceSpiderMemory(const Event: String; A: Int64 = 0; B: Int64 = 0;
  C: Int64 = 0; D: Int64 = 0);
procedure TraceSpiderBitmap(DC: HDC);
procedure TraceRetainedSpiderBitmap(const Event: String);
function SpiderAuditDirectRebuild: Boolean;

implementation

uses SysUtils;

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
  TraceSpiderMemory(Event, Bytes);
end;

function SpiderAuditDirectRebuild: Boolean;
begin
  Result := DirectRebuild;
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
