// SPDX-License-Identifier: GPL-2.0-or-later
unit IdePolishNativeTests;
{$mode delphi}{$H+}

interface

uses FPCUnit, TestRegistry;

type
  TNativeResourceTests = class(TTestCase)
  private
    procedure CheckPrint(Kind: Integer);
  published
    procedure ReadOnlySettingsLeaveNoCopies;
    procedure PrintCheckBox;
    procedure PrintGroupBox;
    procedure PrintTabControl;
  end;

implementation

uses SysUtils, Windows, Graphics, FpcFiles, LclOptions, LclCompilerSets,
  LclHistory, LclWindowState, LclDarkPaint;

procedure TNativeResourceTests.ReadOnlySettingsLeaveNoCopies;
const Original = '[History]'#13#10'0=keep.cpp'#13#10;
var Dir, Path, Tmp: String; ID: TGUID; State: LclWindowState.TWindowState;
  Prefs: TPreferences; History: TRecentFiles; I, Refusals: Integer;
begin
  CreateGUID(ID);
  Dir := ExtractFilePath(ParamStr(0)) + 'settings ' + GUIDToString(ID);
  AssertTrue(CreateDir(Dir));
  Path := Dir + '\devcpp.ini';
  History := TRecentFiles.Create;
  try
    TFile.WriteAllText(Path, Original);
    AssertEquals(0, FileSetAttr(Path, faReadOnly));
    Prefs.Defaults;
    State := Default(LclWindowState.TWindowState);
    Refusals := 0;
    for I := 0 to 3 do
      try
        case I of
          0: SaveCompilerSets(Path, []);
          1: History.Save(Path);
          2: State.Save(Path);
          3: Prefs.Save(Path);
        end;
      except on E: Exception do Inc(Refusals) end;
    AssertEquals('All writers reject a read-only target', 4, Refusals);
    AssertEquals(Original, TFile.ReadAllText(Path));
    AssertTrue((FileGetAttr(Path) and faReadOnly) <> 0);
    AssertEquals('No read-only staging copies left behind', 0,
      Length(TDirectory.GetFiles(Dir, 'devcpp.ini*.tmp')));
    AssertEquals(0, FileSetAttr(Path, 0));
    State.Save(Path);
    AssertTrue('Writable save preserves history', Pos('0=keep.cpp', TFile.ReadAllText(Path)) > 0);
  finally
    History.Free;
    for Tmp in TDirectory.GetFiles(Dir, 'devcpp.ini*.tmp') do begin
      FileSetAttr(Tmp, 0);
      SysUtils.DeleteFile(Tmp);
    end;
    FileSetAttr(Path, 0);
    SysUtils.DeleteFile(Path);
    RemoveDir(Dir);
  end;
end;

procedure TNativeResourceTests.CheckPrint(Kind: Integer);
var Host, Wnd: HWND; Image: Graphics.TBitmap; DC: HDC; Before: Integer;
begin
  AssertTrue('Win32 subclass support required', DarkPaintAvailable);
  Before := DarkWindowCount;
  Host := CreateWindowExW(0, 'STATIC', nil, WS_POPUP, 0, 0, 240, 120, 0, 0, HInstance, nil);
  AssertTrue(Host <> 0);
  try
    case Kind of
      0: Wnd := CreateWindowExW(0, 'BUTTON', 'Check', WS_CHILD or BS_AUTOCHECKBOX,
        0, 0, 200, 60, Host, 1, HInstance, nil);
      1: Wnd := CreateWindowExW(0, 'BUTTON', 'Group', WS_CHILD or BS_GROUPBOX,
        0, 0, 200, 60, Host, 1, HInstance, nil);
    else
      Wnd := CreateWindowExW(0, 'SysTabControl32', nil, WS_CHILD,
        0, 0, 200, 60, Host, 1, HInstance, nil);
    end;
    AssertTrue(Wnd <> 0);
    case Kind of
      0: DarkCheck(Wnd, True);
      1: DarkGroup(Wnd, True);
    else DarkTabs(Wnd, True) end;
    AssertEquals(Before + 1, DarkWindowCount);
    Image := Graphics.TBitmap.Create;
    try
      Image.SetSize(200, 60);
      DC := Image.Canvas.Handle;
      SetTextColor(DC, $00040506);
      SetBkMode(DC, OPAQUE);
      SendMessage(Wnd, WM_PRINTCLIENT, WPARAM(DC), PRF_CLIENT);
      AssertTrue('Preserve caller text colour', GetTextColor(DC) = $00040506);
      AssertTrue('Preserve caller background mode', GetBkMode(DC) = OPAQUE);
    finally Image.Free end;
  finally DestroyWindow(Host) end;
  AssertEquals('No stale subclass', Before, DarkWindowCount);
end;

procedure TNativeResourceTests.PrintCheckBox;
begin CheckPrint(0) end;

procedure TNativeResourceTests.PrintGroupBox;
begin CheckPrint(1) end;

procedure TNativeResourceTests.PrintTabControl;
begin CheckPrint(2) end;

initialization
  RegisterTest(TNativeResourceTests);
end.
