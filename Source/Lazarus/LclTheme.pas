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

uses LapisTheme, SynEdit;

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
  procedure Visit(C: TControl);
  var I: Integer; W: TWinControl;
  begin
    if C is TSynEdit then Exit;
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
    end else if (C is TCustomForm) or (C is TPanel) or (C is TSplitter) or
                (C is TTabSheet) or (C is TStaticText) or (C is TLabel) then begin
      if C is TPanel then TPanel(C).ParentBackground := False;
      C.Color := Surface;
      if not (C is TCustomForm) then C.Font.Color := Ink;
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

initialization
  RegisterClass(TLapisStatusBar);
end.
