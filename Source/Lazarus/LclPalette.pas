// SPDX-License-Identifier: GPL-2.0-or-later
// Original EditorOptFrm color table bound to Lazarus SynEdit.
unit LclPalette;

{$mode delphi}{$H+}
{$R ../../third_party/out/LapisPalette.res}

interface

uses Classes, Graphics, SysUtils, SynEdit, SynHighlighterCpp;

const
  SchemeNames: array[0..15] of String = ('Classic', 'Classic Plus', 'Twilight',
    'Ocean', 'Visual Studio', 'Borland', 'Matrix', 'Obsidian', 'GSS Hacker',
    'Obvilion', 'PlasticCodeWrap', 'Monokai', 'Monokai Fresh', 'Visual Studio Dark',
    'Lapis Light', 'Lapis Dark');

function PaletteEntry(Scheme, Index: Integer): String;
procedure ApplyPalette(Ed: TSynEdit; Cpp: TSynCppSyn; Scheme: Integer);

implementation

uses Windows, SynEditHighlighter;

function PaletteEntry(Scheme, Index: Integer): String;
var Buf: array[0..255] of WideChar; N: Integer;
begin
  N := LoadStringW(HInstance, Scheme * 1000 + Index, Buf, Length(Buf));
  if N = 0 then raise Exception.CreateFmt('Missing editor color %d/%d.', [Scheme, Index]);
  Result := UTF8Encode(UnicodeString(Buf));
end;

procedure ApplyPalette(Ed: TSynEdit; Cpp: TSynCppSyn; Scheme: Integer);
var Parts: TArray<String>; I: Integer;
  procedure ReadEntry(Index: Integer);
  begin
    Parts := PaletteEntry(Scheme, Index).Split([',']);
  end;
  function Color(N: Integer): TColor;
  begin
    Result := StringToColor(Trim(Parts[N]));
  end;
  procedure Attr(A: TSynHighlighterAttributes; Index: Integer);
  var Style: TFontStyles;
  begin
    ReadEntry(Index);
    A.Foreground := Color(0);
    A.Background := Color(1);
    Style := [];
    if Trim(Parts[2]) = '1' then Include(Style, fsBold);
    if Trim(Parts[3]) = '1' then Include(Style, fsItalic);
    if Trim(Parts[4]) = '1' then Include(Style, fsUnderline);
    A.Style := Style;
  end;
begin
  Ed.BeginUpdate;
  try
    Attr(Cpp.AsmAttri, 1);
    Attr(Cpp.CommentAttri, 3);
    Attr(Cpp.IdentifierAttri, 6);
    Attr(Cpp.InvalidAttri, 7);
    Attr(Cpp.NumberAttri, 8);
    Attr(Cpp.DirecAttri, 10);
    Attr(Cpp.KeyAttri, 11);
    Attr(Cpp.SpaceAttri, 12);
    Attr(Cpp.StringAttri, 13);
    Attr(Cpp.SymbolAttri, 14);
    Ed.Color := Cpp.SpaceAttri.Background;
    Ed.Font.Color := Cpp.IdentifierAttri.Foreground;
    ReadEntry(20);
    Ed.Gutter.Color := Color(1);
    // Every part (marks, line numbers, changes, separator, folding) takes the gutter colour.
    for I := 0 to Ed.Gutter.Parts.Count - 1 do begin
      Ed.Gutter.Parts[I].MarkupInfo.Background := Color(1);
      Ed.Gutter.Parts[I].MarkupInfo.Foreground := Color(0);
    end;
    Ed.Gutter.LineNumberPart.MarkupInfo.Background := Color(1);
    Ed.Gutter.LineNumberPart.MarkupInfo.Foreground := Color(0);
    Ed.Gutter.LineNumberPart.MarkupInfoCurrentLine.Foreground := Ed.Font.Color;
    Ed.LineHighlightColor.Background := Color(1);
    ReadEntry(21);
    Ed.SelectedColor.Foreground := Color(0);
    Ed.SelectedColor.Background := Color(1);
  finally Ed.EndUpdate end;
end;

end.
