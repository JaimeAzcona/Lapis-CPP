// SPDX-License-Identifier: GPL-2.0-or-later
// The main window's placement and panel sizes, in Delphi's keys of devcpp.ini:
// [Options.WindowState] Left, Top, Right, Bottom (the normal, not maximized, rectangle in
// workspace coordinates, as GetWindowPlacement gives it), ShowCmd and Flags; [Options]
// ProjectWidth (the left panel) and OutputHeight (the messages panel).
unit LclWindowState;

{$mode delphi}{$H+}

interface

uses Classes, SysUtils, Types;

type
  TWindowState = record
    Normal: TRect;
    Maximized: Boolean;
    ProjectWidth, OutputHeight: Integer;
    // False when the file has no usable placement (missing, empty as Delphi's unused
    // windows, too small, or off every monitor): the window keeps its default place.
    function Load(const FileName: String): Boolean;
    procedure Save(const FileName: String);
  end;

// Workspace coordinates (GetWindowPlacement) to screen coordinates and back, for the
// monitor the rectangle is on. They differ when the taskbar is at the top or left.
function WorkspaceToScreen(const R: TRect): TRect;
function ScreenToWorkspace(const R: TRect): TRect;

implementation

uses IniFiles, Windows, MultiMon;

function Offset(const R: TRect): TPoint;
var M: HMONITOR; Info: TMonitorInfo;
begin
  Result := Types.Point(0, 0);
  M := MonitorFromRect(@R, MONITOR_DEFAULTTOPRIMARY);
  Info.cbSize := SizeOf(Info);
  if GetMonitorInfo(M, @Info) then
    Result := Types.Point(Info.rcWork.Left - Info.rcMonitor.Left, Info.rcWork.Top - Info.rcMonitor.Top);
end;

function WorkspaceToScreen(const R: TRect): TRect;
var P: TPoint;
begin
  P := Offset(R);
  Result := R;
  OffsetRect(Result, P.X, P.Y);
end;

function ScreenToWorkspace(const R: TRect): TRect;
var P: TPoint;
begin
  P := Offset(R);
  Result := R;
  OffsetRect(Result, -P.X, -P.Y);
end;

function TWindowState.Load(const FileName: String): Boolean;
var Ini: TMemIniFile; Screen: TRect;
begin
  Self := Default(TWindowState);
  Result := False;
  if not FileExists(FileName) then Exit;
  Ini := TMemIniFile.Create(FileName);
  try
    Normal := Types.Rect(Ini.ReadInteger('Options.WindowState', 'Left', 0), Ini.ReadInteger('Options.WindowState', 'Top', 0),
      Ini.ReadInteger('Options.WindowState', 'Right', 0), Ini.ReadInteger('Options.WindowState', 'Bottom', 0));
    Maximized := Ini.ReadInteger('Options.WindowState', 'ShowCmd', 0) = SW_SHOWMAXIMIZED;
    ProjectWidth := Ini.ReadInteger('Options', 'ProjectWidth', 0);
    OutputHeight := Ini.ReadInteger('Options', 'OutputHeight', 0);
  finally Ini.Free end;
  Screen := WorkspaceToScreen(Normal);
  Result := (Normal.Right - Normal.Left >= 320) and (Normal.Bottom - Normal.Top >= 240) and
    (MonitorFromRect(@Screen, MONITOR_DEFAULTTONULL) <> 0);
end;

procedure TWindowState.Save(const FileName: String);
var Ini: TMemIniFile; Tmp: String; ID: TGUID;
begin
  ForceDirectories(ExtractFileDir(FileName));
  CreateGUID(ID);
  Tmp := FileName + GUIDToString(ID) + '.tmp';
  try
    if FileExists(FileName) and not CopyFileW(PWideChar(UnicodeString(FileName)), PWideChar(UnicodeString(Tmp)), True) then
      RaiseLastOSError;
    Ini := TMemIniFile.Create(Tmp);
    try
      Ini.WriteInteger('Options.WindowState', 'Left', Normal.Left);
      Ini.WriteInteger('Options.WindowState', 'Top', Normal.Top);
      Ini.WriteInteger('Options.WindowState', 'Right', Normal.Right);
      Ini.WriteInteger('Options.WindowState', 'Bottom', Normal.Bottom);
      if Maximized then Ini.WriteInteger('Options.WindowState', 'ShowCmd', SW_SHOWMAXIMIZED)
      else Ini.WriteInteger('Options.WindowState', 'ShowCmd', SW_SHOWNORMAL);
      // WPF_RESTORETOMAXIMIZED when maximized, as Delphi's GetWindowPlacement wrote.
      Ini.WriteInteger('Options.WindowState', 'Flags', Ord(Maximized) * WPF_RESTORETOMAXIMIZED);
      if ProjectWidth > 0 then Ini.WriteInteger('Options', 'ProjectWidth', ProjectWidth);
      if OutputHeight > 0 then Ini.WriteInteger('Options', 'OutputHeight', OutputHeight);
      Ini.UpdateFile;
    finally Ini.Free end;
    if not MoveFileExW(PWideChar(UnicodeString(Tmp)), PWideChar(UnicodeString(FileName)), MOVEFILE_REPLACE_EXISTING or $8) then
      RaiseLastOSError;
  finally
    if FileExists(Tmp) then SysUtils.DeleteFile(Tmp);
  end;
end;

end.
