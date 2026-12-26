// SPDX-License-Identifier: GPL-2.0-or-later
program IdeResultListChecks;
{$mode delphi}{$H+}

uses Interfaces, Forms, ConsoleTestRunner, fpcunit, testregistry, SysUtils,
  Windows, Messages, LclResultList;

type
  TResultListChecks = class(TTestCase)
  published
    procedure FontMessagePreservesHandleBits;
    procedure RealFontControlsRowHeight;
  end;

  TTestList = class(TResultList)
  public
    Queries: Integer;
  protected
    procedure InitializeWnd; override;
  end;
  TSubclassProc = function(W: HWND; Msg: UINT; WP: WPARAM; LP: LPARAM;
    Id: UINT_PTR; Data: DWORD_PTR): LRESULT; stdcall;

function SetWindowSubclass(W: HWND; Proc: TSubclassProc; Id: UINT_PTR;
  Data: DWORD_PTR): BOOL; stdcall; external 'comctl32.dll' index 410;
function DefSubclassProc(W: HWND; Msg: UINT; WP: WPARAM; LP: LPARAM): LRESULT;
  stdcall; external 'comctl32.dll' index 413;

// Inject a signed, high-bit result for this fixture window only. No assumption
// about which handle values the current desktop will allocate.
function HighBitFont(W: HWND; Msg: UINT; WP: WPARAM; LP: LPARAM;
  Id: UINT_PTR; Data: DWORD_PTR): LRESULT; stdcall;
begin
  if Msg = WM_GETFONT then begin
    Inc(TTestList(Pointer(Data)).Queries);
    Exit(-2147483647);
  end;
  Result := DefSubclassProc(W, Msg, WP, LP);
end;

procedure TTestList.InitializeWnd;
begin
  inherited;
  if not SetWindowSubclass(Handle, @HighBitFont, 9, DWORD_PTR(Self)) then
    raise Exception.Create('Cannot install the local font fixture');
end;

procedure TResultListChecks.FontMessagePreservesHandleBits;
var Host: TForm; List: TTestList;
begin
  Host := TForm.CreateNew(nil);
  try
    List := TTestList.Create(Host);
    List.Parent := Host;
    List.HandleNeeded;
    AssertTrue('WM_GETFONT must reach fixture', List.Queries > 0);
  finally Host.Free end;
end;

procedure TResultListChecks.RealFontControlsRowHeight;
var Host: TForm; List: TResultList; DC: HDC; Previous: HGDIOBJ;
    Metrics: TTextMetricW; Font, Old: HFONT;
begin
  Host := TForm.CreateNew(nil);
  try
    List := TResultList.Create(Host);
    List.Parent := Host;
    List.HandleNeeded;
    Old := HFONT(SendMessageW(List.Handle, WM_GETFONT, 0, 0));
    Font := CreateFontW(-31, 0, 0, 0, FW_NORMAL, 0, 0, 0, DEFAULT_CHARSET,
      OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS, DEFAULT_QUALITY, DEFAULT_PITCH, 'Arial');
    AssertTrue(Font <> 0);
    try
      DC := GetDC(List.Handle);
      AssertTrue(DC <> 0);
      try
        Previous := SelectObject(DC, Font);
        AssertTrue(Previous <> 0);
        try AssertTrue(GetTextMetricsW(DC, @Metrics))
        finally SelectObject(DC, Previous) end;
      finally ReleaseDC(List.Handle, DC) end;
      SendMessageW(List.Handle, WM_SETFONT, WPARAM(Font), 0);
      AssertEquals(Metrics.tmHeight, Integer(SendMessageW(List.Handle, LB_GETITEMHEIGHT, 0, 0)));
    finally
      SendMessageW(List.Handle, WM_SETFONT, WPARAM(Old), 0);
      DeleteObject(Font);
    end;
  finally Host.Free end;
end;

var Runner: TTestRunner;
begin
  Forms.Application.Scaled := True;
  Forms.Application.Initialize;
  RegisterTest(TResultListChecks);
  Runner := TTestRunner.Create(nil);
  try
    Runner.Initialize;
    Runner.Run;
  finally Runner.Free end;
end.
