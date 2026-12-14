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

  // The token kinds of Delphi's Editor Options color list, named as its [Editor.Syntax] keys.
  TokenNames: array[0..9] of String = ('Assembler', 'Comment', 'Identifier', 'IllegalChar',
    'Number', 'Preprocessor', 'ReservedWord', 'Space', 'String', 'Symbol');
  TokenEntries: array[0..9] of Integer = (1, 3, 6, 7, 8, 10, 11, 12, 13, 14);

type
  // Per-token changes to the color scheme, in Delphi's "foreground, background, bold, italic,
  // underline" form ('$00BBGGRR, clNone, 1, 0, 0'); '' keeps the scheme's style.
  TTokenStyles = array[0..9] of String;

  TTokenStyle = record
    Foreground, Background: TColor;
    Style: TFontStyles;
  end;

function PaletteEntry(Scheme, Index: Integer): String;
// False for text that is not a style of that form (an unknown color, missing parts).
function ParseTokenStyle(const S: String; out Value: TTokenStyle): Boolean;
function FormatTokenStyle(const Value: TTokenStyle): String;
// The style a token has: its change if valid, else the scheme's.
function TokenStyle(Scheme, Token: Integer; const Tokens: TTokenStyles): TTokenStyle;
procedure ApplyPalette(Ed: TSynEdit; Cpp: TSynCppSyn; Scheme: Integer); overload;
procedure ApplyPalette(Ed: TSynEdit; Cpp: TSynCppSyn; Scheme: Integer; const Tokens: TTokenStyles); overload;

implementation

uses Windows, SynEditHighlighter;

function PaletteEntry(Scheme, Index: Integer): String;
var Buf: array[0..255] of WideChar; N: Integer;
begin
  N := LoadStringW(HInstance, Scheme * 1000 + Index, Buf, Length(Buf));
  if N = 0 then raise Exception.CreateFmt('Missing editor color %d/%d.', [Scheme, Index]);
  Result := UTF8Encode(UnicodeString(Buf));
end;

function ParseTokenStyle(const S: String; out Value: TTokenStyle): Boolean;
var Parts: TArray<String>;
  function Flag(const T: String): Boolean;
  begin
    Result := Trim(T) = '1';
    if not Result and (Trim(T) <> '0') then raise EConvertError.Create('flag');
  end;
begin
  Value := Default(TTokenStyle);
  Parts := S.Split([',']);
  Result := Length(Parts) = 5;
  if not Result then Exit;
  try
    Value.Foreground := StringToColor(Trim(Parts[0]));
    Value.Background := StringToColor(Trim(Parts[1]));
    if Flag(Parts[2]) then Include(Value.Style, fsBold);
    if Flag(Parts[3]) then Include(Value.Style, fsItalic);
    if Flag(Parts[4]) then Include(Value.Style, fsUnderline);
  except
    on EConvertError do Result := False;
  end;
end;

function FormatTokenStyle(const Value: TTokenStyle): String;
  function Name(C: TColor): String;
  begin
    if C = clNone then Result := 'clNone' else Result := Format('$%.8X', [Integer(C)]);
  end;
begin
  Result := Format('%s, %s, %d, %d, %d', [Name(Value.Foreground), Name(Value.Background),
    Ord(fsBold in Value.Style), Ord(fsItalic in Value.Style), Ord(fsUnderline in Value.Style)]);
end;

function TokenStyle(Scheme, Token: Integer; const Tokens: TTokenStyles): TTokenStyle;
begin
  if (Tokens[Token] = '') or not ParseTokenStyle(Tokens[Token], Result) then
    if not ParseTokenStyle(PaletteEntry(Scheme, TokenEntries[Token]), Result) then
      raise Exception.CreateFmt('Invalid editor color %d/%d.', [Scheme, TokenEntries[Token]]);
end;

procedure ApplyPalette(Ed: TSynEdit; Cpp: TSynCppSyn; Scheme: Integer);
var None: TTokenStyles;
begin
  None := Default(TTokenStyles);
  ApplyPalette(Ed, Cpp, Scheme, None);
end;

procedure ApplyPalette(Ed: TSynEdit; Cpp: TSynCppSyn; Scheme: Integer; const Tokens: TTokenStyles);
var Parts: TArray<String>; I: Integer;
  procedure ReadEntry(Index: Integer);
  begin
    Parts := PaletteEntry(Scheme, Index).Split([',']);
  end;
  function Color(N: Integer): TColor;
  begin
    Result := StringToColor(Trim(Parts[N]));
  end;
  procedure Attr(A: TSynHighlighterAttributes; Token: Integer);
  var T: TTokenStyle;
  begin
    T := TokenStyle(Scheme, Token, Tokens);
    A.Foreground := T.Foreground;
    A.Background := T.Background;
    A.Style := T.Style;
  end;
begin
  Ed.BeginUpdate;
  try
    Attr(Cpp.AsmAttri, 0);
    Attr(Cpp.CommentAttri, 1);
    Attr(Cpp.IdentifierAttri, 2);
    Attr(Cpp.InvalidAttri, 3);
    Attr(Cpp.NumberAttri, 4);
    Attr(Cpp.DirecAttri, 5);
    Attr(Cpp.KeyAttri, 6);
    Attr(Cpp.SpaceAttri, 7);
    Attr(Cpp.StringAttri, 8);
    Attr(Cpp.SymbolAttri, 9);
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
