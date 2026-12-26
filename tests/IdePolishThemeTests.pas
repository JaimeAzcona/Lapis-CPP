// SPDX-License-Identifier: GPL-2.0-or-later
unit IdePolishThemeTests;

{$mode delphi}{$H+}

interface

uses FPCUnit, TestRegistry, Graphics, Windows, LclDarkPaint;

type
  TDarkComboTests = class(TTestCase)
  private
    FHost, FCombo, FPreviousFocus: HWND;
    FImage: Graphics.TBitmap;
    FColors: TDarkColors;
    procedure CreateCombo(Style: DWORD);
    procedure PrintClient;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure DropDownListPrintsDarkClient;
    procedure EditChildFocusHighlightsCombo;
    procedure DestroyedDialogsReleaseExplorerTheme;
  end;

implementation

uses Forms, StdCtrls, LclTheme, LclPrompt;

procedure TDarkComboTests.DestroyedDialogsReleaseExplorerTheme;
var D: TForm; E: TEdit; Before, I: Integer; Prompts: Boolean;
begin
  if not DarkPaintAvailable then Exit;
  Before := DarkExplorerCount;
  Prompts := UseFormPrompts;
  try
    for I := 1 to 3 do begin
      D := TForm.CreateNew(nil);
      try
        E := TEdit.Create(D);
        E.Parent := D;
        E.HandleNeeded;
        ThemeControls(D, 10);
        ThemeControls(D, 10);
        AssertEquals('One Explorer theme per edit', Before + 1, DarkExplorerCount);
        ThemeControls(D, 9);
        AssertEquals('Light mode removes the theme', Before, DarkExplorerCount);
        ThemeControls(D, 10);
      finally D.Free end;
      AssertEquals('Destroying a dark dialog releases the theme', Before, DarkExplorerCount);
    end;
  finally UseFormPrompts := Prompts end;
end;

procedure TDarkComboTests.SetUp;
begin
  FColors := DarkColors;
  FPreviousFocus := GetFocus;
  FImage := Graphics.TBitmap.Create;
  DarkColors.Paper := $002E1A0F;
  DarkColors.Line := $005A4A40;
  DarkColors.Accent := $00E0A050;
end;

procedure TDarkComboTests.TearDown;
begin
  if FHost <> 0 then DestroyWindow(FHost);
  if IsWindow(FPreviousFocus) then Windows.SetFocus(FPreviousFocus);
  FImage.Free;
  DarkColors := FColors;
end;

procedure TDarkComboTests.CreateCombo(Style: DWORD);
var R: TRect;
begin
  // Hidden native controls exercise the same subclass as Find and Options.
  FHost := CreateWindowExW(0, 'STATIC', nil, WS_POPUP, 0, 0, 240, 120,
    0, 0, HInstance, nil);
  AssertTrue('Create host', FHost <> 0);
  FCombo := CreateWindowExW(0, 'COMBOBOX', nil, WS_CHILD or WS_VISIBLE or Style,
    0, 0, 200, 100, FHost, 1, HInstance, nil);
  AssertTrue('Create combo', FCombo <> 0);
  GetClientRect(FCombo, R);
  FImage.SetSize(R.Right, R.Bottom);
  DarkCombo(FCombo, True);
end;

procedure TDarkComboTests.PrintClient;
var DC: HDC;
begin
  DC := FImage.Canvas.Handle;
  SetTextColor(DC, $00040506);
  SetBkMode(DC, OPAQUE);
  SendMessage(FCombo, WM_PRINTCLIENT, WPARAM(DC), PRF_CLIENT);
  AssertTrue('Preserve caller text colour', GetTextColor(DC) = $00040506);
  AssertTrue('Preserve caller background mode', GetBkMode(DC) = OPAQUE);
end;

procedure TDarkComboTests.DropDownListPrintsDarkClient;
var Before: Integer;
begin
  if not DarkPaintAvailable then Exit;
  Before := DarkWindowCount;
  CreateCombo(CBS_DROPDOWNLIST);
  PrintClient;
  AssertTrue('Dark fill', GetPixel(FImage.Canvas.Handle, 10, 4) = COLORREF(DarkColors.Paper));
  AssertTrue('Idle frame', GetPixel(FImage.Canvas.Handle, 0, 0) = COLORREF(DarkColors.Line));
  DarkCombo(FCombo, False);
  AssertEquals('Light style removes subclass', Before, DarkWindowCount);
end;

procedure TDarkComboTests.EditChildFocusHighlightsCombo;
var Edit: HWND;
begin
  if not DarkPaintAvailable then Exit;
  CreateCombo(CBS_DROPDOWN);
  Edit := FindWindowExW(FCombo, 0, 'EDIT', nil);
  AssertTrue('Editable combo has an edit child', Edit <> 0);
  Windows.SetFocus(FCombo);
  AssertTrue('Combo forwards keyboard focus', GetFocus = Edit);
  PrintClient;
  AssertTrue('Keyboard focus frame', GetPixel(FImage.Canvas.Handle, 0, 0) = COLORREF(DarkColors.Accent));
  Windows.SetFocus(0);
  PrintClient;
  AssertTrue('Focus left combo', GetPixel(FImage.Canvas.Handle, 0, 0) = COLORREF(DarkColors.Line));
end;

initialization
  RegisterTest(TDarkComboTests);
end.
