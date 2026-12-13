// SPDX-License-Identifier: GPL-2.0-or-later
// Shared LapisTheme tinting for LCL forms and the status area.
unit LclTheme;

{$mode delphi}{$H+}

interface

uses Classes, SysUtils, Forms, Controls, Graphics, StdCtrls, ExtCtrls, ComCtrls;

type
  TLapisStatusBar = class(TStaticText)
  private
    function GetMessage: TCaption;
    procedure SetMessage(const S: TCaption);
  public
    property SimpleText: TCaption read GetMessage write SetMessage;
  end;

procedure ThemeControls(Root: TWinControl; Style: Integer);

implementation

uses Windows, LapisTheme, SynEdit;

type
  TDwmSetWindowAttribute = function(Wnd: HWND; Attribute: DWORD; Value: Pointer; Size: DWORD): HRESULT; stdcall;
  TSetWindowTheme = function(Wnd: HWND; SubApp, SubIdList: PWideChar): HRESULT; stdcall;

var
  DwmSet: TDwmSetWindowAttribute;
  SetTheme: TSetWindowTheme;
  Darkened: TFPList; // window handles given the dark Explorer theme, to undo in light styles

// Native dark parts on Windows 10 1809 and later; both calls do nothing where unsupported.
// DWMWA_USE_IMMERSIVE_DARK_MODE is 20 (19 on builds before 20H1).
procedure DarkTitle(Wnd: HWND; Dark: Boolean);
var Value: BOOL;
begin
  if not Assigned(DwmSet) then Exit;
  Value := Dark;
  if Failed(DwmSet(Wnd, 20, @Value, SizeOf(Value))) then DwmSet(Wnd, 19, @Value, SizeOf(Value));
end;

// Scroll bars of lists, trees and edits follow the Explorer dark theme.
procedure DarkScrollBars(Wnd: HWND; Dark: Boolean);
var I: Integer;
begin
  if not Assigned(SetTheme) then Exit;
  I := Darkened.IndexOf(Pointer(Wnd));
  if Dark and (I < 0) then begin
    if Succeeded(SetTheme(Wnd, 'DarkMode_Explorer', nil)) then Darkened.Add(Pointer(Wnd));
  end else if not Dark and (I >= 0) then begin
    SetTheme(Wnd, nil, nil);
    Darkened.Delete(I);
  end;
end;

function TLapisStatusBar.GetMessage: TCaption;
begin
  Result := Copy(Caption, 3, MaxInt);
end;

procedure TLapisStatusBar.SetMessage(const S: TCaption);
begin
  Caption := '  ' + S;
end;

procedure ThemeControls(Root: TWinControl; Style: Integer);
var Surface, Paper, Ink, Bar: TColor;
  // Native tab pages paint their own light background whatever their Color, so caption
  // controls on them keep the system colours to stay readable in the dark style.
  function OnPage(C: TControl): Boolean;
  begin
    Result := False;
    while Assigned(C.Parent) do begin
      if C.Parent is TTabSheet then Exit(True);
      if C.Parent is TPanel then Exit; // panels paint the style's colour
      C := C.Parent;
    end;
  end;
  procedure Visit(C: TControl);
  var I: Integer; W: TWinControl;
  begin
    if (Style = 10) and ((C is TLabel) or (C is TStaticText) or (C is TCustomCheckBox) or (C is TButton)) and
       not (C is TLapisStatusBar) and OnPage(C) then begin
      C.Font.Color := clWindowText;
      C.Color := clDefault;
      if (C is TWinControl) and TWinControl(C).HandleAllocated then DarkScrollBars(TWinControl(C).Handle, False);
      Exit;
    end;
    if C is TSynEdit then begin
      if TWinControl(C).HandleAllocated then DarkScrollBars(TWinControl(C).Handle, Style = 10);
      Exit;
    end;
    // Push buttons and check boxes use the dark Explorer theme too.
    if ((C is TButton) or (C is TCustomCheckBox)) and TWinControl(C).HandleAllocated then
      DarkScrollBars(TWinControl(C).Handle, Style = 10);
    if C is TLapisStatusBar then begin
      C.Color := Bar;
      C.Font.Color := Ink;
      Exit;
    end;
    if (C is TCustomEdit) or (C is TCustomListBox) or (C is TCustomTreeView) or
       (C is TCustomListView) or (C is TCustomComboBox) then begin
      if C is TTreeView then
        TTreeView(C).Options := TTreeView(C).Options - [tvoThemedDraw];
      C.Color := Paper;
      C.Font.Color := Ink;
      if not (C is TCustomComboBox) and TWinControl(C).HandleAllocated then
        DarkScrollBars(TWinControl(C).Handle, Style = 10);
    end else if (C is TCustomForm) or (C is TPanel) or (C is TSplitter) or
                (C is TTabSheet) or (C is TStaticText) or (C is TLabel) then begin
      if C is TPanel then TPanel(C).ParentBackground := False;
      C.Color := Surface;
      if not (C is TCustomForm) then C.Font.Color := Ink;
      if (C is TCustomForm) and TWinControl(C).HandleAllocated then DarkTitle(TWinControl(C).Handle, Style = 10);
    end;
    if C is TWinControl then begin
      W := TWinControl(C);
      for I := 0 to W.ControlCount - 1 do Visit(W.Controls[I]);
    end;
  end;
begin
  case Style of
    10: begin
      Surface := LapisTint($181818, 218 / 360, 0.45, 0.11);
      Paper := $002E1A0F;
      Ink := $00EBDED6;
      Bar := LapisTint($222222, 218 / 360, 0.45, 0.11);
    end;
    9: begin
      Surface := LapisTint($F2F2F2, 215 / 360, 0.30, 0);
      Paper := clWhite;
      Ink := $0033241B;
      Bar := LapisTint($E2E2E2, 215 / 360, 0.30, 0);
    end;
    else begin
      Surface := clBtnFace;
      Paper := clWindow;
      Ink := clWindowText;
      Bar := clBtnFace;
    end;
  end;
  Visit(Root);
end;

var Lib: HMODULE;

initialization
  Classes.RegisterClass(TLapisStatusBar);
  Darkened := TFPList.Create;
  Lib := LoadLibrary('dwmapi.dll');
  if Lib <> 0 then DwmSet := TDwmSetWindowAttribute(GetProcAddress(Lib, 'DwmSetWindowAttribute'));
  Lib := LoadLibrary('uxtheme.dll');
  if Lib <> 0 then SetTheme := TSetWindowTheme(GetProcAddress(Lib, 'SetWindowTheme'));
finalization
  Darkened.Free;
end.
