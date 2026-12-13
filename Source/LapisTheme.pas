{
    This file is part of Lapis++, a modernization of Embarcadero Dev-C++.

    Lapis++ is free software; you can redistribute it and/or modify
    it under the terms of the GNU General Public License as published by
    the Free Software Foundation; either version 2 of the License, or
    (at your option) any later version.

    This program is distributed in the hope that it will be useful,
    but WITHOUT ANY WARRANTY; without even the implied warranty of
    MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
    GNU General Public License for more details.
}

// Lapis++: the Lapis++ Light and Lapis++ Dark interface styles. Each is made at run time, the first
// time it is needed, from a VCL style that ships with Delphi (Windows10 and Windows10 Dark, embedded
// through devcpp.dproj as VCLSTYLE resources). The base style is read with Delphi's own style classes
// (Vcl.StyleAPI); every bitmap pixel, style colour, font colour and system colour keeps its lightness
// and gets the Lapis hue (sapphire) with at least a minimum saturation. The result is registered
// with TStyleManager under the Lapis name, so the rest of the IDE selects it like any other style.
unit LapisTheme;
{$IFDEF FPC}{$mode delphi}{$H+}{$ENDIF}

interface

uses
  {$IFDEF FPC}Windows, SysUtils, Classes, Math, Graphics;
  {$ELSE}
  Winapi.Windows, System.SysUtils, System.Classes, System.Math,
  Vcl.Graphics, Vcl.Themes;
  {$ENDIF}

const
  LAPIS_LIGHT_STYLE = 'Lapis++ Light';
  LAPIS_DARK_STYLE = 'Lapis++ Dark';

{$IFNDEF FPC}
// Registers the named style if it is a Lapis style that is not registered yet; True if the style
// is available afterwards (Lapis or not).
function EnsureIdeStyle(const Name: string): boolean;
// EnsureIdeStyle, then TStyleManager.TrySetStyle
function TrySetIdeStyle(const Name: string): boolean;
{$ENDIF}
// The Lapis tint of one colour (system colours, clNone and clDefault are returned unchanged)
function LapisTint(Color: TColor; Hue, MinSat, Lift: Double): TColor;

implementation

{$IFNDEF FPC}
uses
  Vcl.StyleAPI, Vcl.StyleBitmap, Vcl.Styles, version;
{$ENDIF}

procedure ToHSL(R, G, B: integer; out H, S, L: Double);
var
  rf, gf, bf, mx, mn, d: Double;
begin
  rf := R / 255; gf := G / 255; bf := B / 255;
  mx := Max(rf, Max(gf, bf));
  mn := Min(rf, Min(gf, bf));
  L := (mx + mn) / 2;
  d := mx - mn;
  if d = 0 then begin
    H := 0;
    S := 0;
    Exit;
  end;
  if L > 0.5 then
    S := d / (2 - mx - mn)
  else
    S := d / (mx + mn);
  if mx = rf then
    H := (gf - bf) / d + IfThen(gf < bf, 6, 0)
  else if mx = gf then
    H := (bf - rf) / d + 2
  else
    H := (rf - gf) / d + 4;
  H := H / 6;
end;

procedure FromHSL(H, S, L: Double; out R, G, B: integer);
  function Channel(P, Q, T: Double): integer;
  begin
    if T < 0 then T := T + 1;
    if T > 1 then T := T - 1;
    if T < 1 / 6 then
      Result := Round(255 * (P + (Q - P) * 6 * T))
    else if T < 1 / 2 then
      Result := Round(255 * Q)
    else if T < 2 / 3 then
      Result := Round(255 * (P + (Q - P) * (2 / 3 - T) * 6))
    else
      Result := Round(255 * P);
    Result := EnsureRange(Result, 0, 255);
  end;
var
  P, Q: Double;
begin
  if S = 0 then begin
    R := EnsureRange(Round(255 * L), 0, 255);
    G := R;
    B := R;
    Exit;
  end;
  if L < 0.5 then
    Q := L * (1 + S)
  else
    Q := L + S - L * S;
  P := 2 * L - Q;
  R := Channel(P, Q, H + 1 / 3);
  G := Channel(P, Q, H);
  B := Channel(P, Q, H - 1 / 3);
end;

// Lift raises the darkest lightness (0 keeps black black; 0.1 turns it into a dark navy)
procedure TintRGB(var R, G, B: integer; Hue, MinSat, Lift: Double);
var
  H, S, L: Double;
begin
  ToHSL(R, G, B, H, S, L);
  FromHSL(Hue, Max(S, MinSat), Lift + L * (1 - Lift), R, G, B);
end;

function LapisTint(Color: TColor; Hue, MinSat, Lift: Double): TColor;
var
  R, G, B: integer;
begin
  if (Color and $FF000000) <> 0 then
    Exit(Color); // system colour, clNone, clDefault
  R := GetRValue(Color);
  G := GetGValue(Color);
  B := GetBValue(Color);
  TintRGB(R, G, B, Hue, MinSat, Lift);
  Result := TColor(RGB(R, G, B));
end;

{$IFNDEF FPC}
procedure TintBitmap(Bmp: TBitmap; Hue, MinSat, Lift: Double);
var
  X, Y, R, G, B: integer;
  Px: PRGBQuad;
begin
  if (Bmp.PixelFormat <> pf32bit) or (Bmp.Width = 0) or (Bmp.Height = 0) then
    Exit;
  for Y := 0 to Bmp.Height - 1 do begin
    Px := Bmp.ScanLine[Y];
    for X := 0 to Bmp.Width - 1 do begin
      R := Px^.rgbRed;
      G := Px^.rgbGreen;
      B := Px^.rgbBlue;
      // keep the transparent key colours (seTransparent and magenta)
      if not (((R = $7F) and (G = 0) and (B = $7F)) or ((R = $FF) and (G = 0) and (B = $FF))) then begin
        TintRGB(R, G, B, Hue, MinSat, Lift);
        Px^.rgbRed := R;
        Px^.rgbGreen := G;
        Px^.rgbBlue := B;
      end;
      Inc(Px);
    end;
  end;
end;

function StyleRegistered(const Name: string): boolean;
var
  S: string;
begin
  for S in TStyleManager.StyleNames do
    if SameText(S, Name) then
      Exit(True);
  Result := False;
end;

type
  TStyleSearch = record
    Name: string;
    Found: TMemoryStream;
  end;
  PStyleSearch = ^TStyleSearch;

function FindStyleResource(Module: HMODULE; ResType, ResName: PChar; Param: LONG_PTR): BOOL; stdcall;
var
  Search: PStyleSearch;
  Res: TResourceStream;
  Probe: TSeStyleSource;
  Same: boolean;
begin
  Result := True;
  Search := PStyleSearch(Param);
  try
    Res := TResourceStream.Create(Module, ResName, ResType);
    try
      Probe := TSeStyleSource.Create(nil);
      try
        Probe.LoadFromStream(Res);
        Same := SameText(Probe.Name, Search^.Name);
      finally
        Probe.Free;
      end;
      if Same then begin
        Search^.Found := TMemoryStream.Create;
        Res.Position := 0;
        Search^.Found.CopyFrom(Res, Res.Size);
        Search^.Found.Position := 0;
        Result := False; // stop
      end;
    finally
      Res.Free;
    end;
  except
    // not a style we can read: keep looking
  end;
end;

// The embedded style resource whose style name is Name, or nil
function StyleResource(const Name: string): TMemoryStream;
var
  Search: TStyleSearch;
begin
  Search.Name := Name;
  Search.Found := nil;
  EnumResourceNames(HInstance, 'VCLSTYLE', @FindStyleResource, LONG_PTR(@Search));
  Result := Search.Found;
end;

function BuildStyle(const BaseName, NewName: string; Hue, MinSat, Lift: Double): boolean;
var
  Base: TMemoryStream;
  Source: TSeStyleSource;
  Output: TMemoryStream;
  I: integer;
  C: TSeStyleColor;
  F: TSeStyleFont;
  Style: TCustomStyleServices;
begin
  Result := False;
  Base := StyleResource(BaseName);
  if not Assigned(Base) then
    Exit;
  try
  try
    Source := TSeStyleSource.Create(nil);
    try
      Source.LoadFromStream(Base);
      for I := 0 to Source.Bitmaps.Count - 1 do
        TintBitmap(Source.Bitmaps[I], Hue, MinSat, Lift);
      for C := Low(TSeStyleColor) to High(TSeStyleColor) do
        Source.Colors[C] := LapisTint(Source.Colors[C], Hue, MinSat, Lift);
      for F := Low(TSeStyleFont) to High(TSeStyleFont) do
        if Assigned(Source.Fonts[F]) then
          Source.Fonts[F].Color := LapisTint(Source.Fonts[F].Color, Hue, MinSat, Lift);
      for I := 0 to MaxSysColor - 1 do
        Source.SysColors[SysColors[I].Value] := LapisTint(Source.SysColors[SysColors[I].Value], Hue, MinSat, Lift);
      Source.Name := NewName;
      Source.Author := LAPIS;
      Source.AuthorEMail := '';
      Source.AuthorURL := LAPIS_URL;
      Source.Version := LAPIS_VERSION;
      Output := TMemoryStream.Create;
      try
        Source.SaveToStream(Output);
        Output.Position := 0;
        Style := TCustomStyle.LoadFromStream(Output); // reads it into its own objects
        if not Assigned(Style) then
          Exit;
        Vcl.Themes.TStyleManager.RegisterStyle(Style); // the style manager owns it from here
      finally
        Output.Free;
      end;
      Result := True;
    finally
      Source.Free;
    end;
  except
    Result := False; // the base style could not be read: the IDE keeps its current style
  end;
  finally
    Base.Free;
  end;
end;

function EnsureIdeStyle(const Name: string): boolean;
begin
  if StyleRegistered(Name) then
    Exit(True);
  if SameText(Name, LAPIS_LIGHT_STYLE) then
    Result := BuildStyle('Windows10', LAPIS_LIGHT_STYLE, 215 / 360, 0.30, 0)
  else if SameText(Name, LAPIS_DARK_STYLE) then
    Result := BuildStyle('Windows10 Dark', LAPIS_DARK_STYLE, 218 / 360, 0.45, 0.11)
  else
    Result := False;
end;

function TrySetIdeStyle(const Name: string): boolean;
begin
  EnsureIdeStyle(Name);
  Result := TStyleManager.TrySetStyle(Name);
end;
{$ENDIF}

end.
