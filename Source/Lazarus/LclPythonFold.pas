// SPDX-License-Identifier: GPL-2.0-or-later
unit LclPythonFold;
{$mode delphi}{$H+}
interface
uses Classes, SysUtils, SynEditHighlighter, SynEditHighlighterFoldBase, SynHighlighterPython,
  SynHighlighterCpp;

type
  // SynEdit supplies the lexer. The fold stack stores suite indentation + 1.
  TSynLapisPython = class(TSynCustomFoldHighlighter)
  private
    Lex: TSynPythonSyn;
    Indent: Integer;
    Colon, HasCode: Boolean;
    procedure Token;
    procedure Restyle(Sender: TObject);
  public
    constructor Create(AOwner: TComponent); override;
    class function GetLanguageName: String; override;
    function GetDefaultAttribute(Index: Integer): TSynHighlighterAttributes; override;
    function GetEol: Boolean; override;
    function GetRange: Pointer; override;
    procedure SetRange(Value: Pointer); override;
    procedure ResetRange; override;
    procedure SetLine(const NewValue: String; LineNumber: Integer); override;
    function GetToken: String; override;
    procedure GetTokenEx(out TokenStart: PChar; out TokenLength: Integer); override;
    function GetTokenAttribute: TSynHighlighterAttributes; override;
    function GetTokenKind: Integer; override;
    function GetTokenPos: Integer; override;
    procedure Next; override;
    function FoldLineLength(ALineIndex, FoldIndex: Integer): Integer; override;
    procedure Palette(Colors: TSynCppSyn);
  end;

function PythonFile(const Path: String): Boolean;
function PythonClause(Lines: TStrings; Row: Integer; const Line: String; out Keep: Integer): Boolean;
function NextPythonIndent(const Line: String; Width: Integer; Spaces: Boolean): String;

implementation

function PythonClause(Lines: TStrings; Row: Integer; const Line: String; out Keep: Integer): Boolean;
var S, Head: String; N: Integer;
begin
  Result := False;
  S := TrimLeft(Line);
  N := Length(Line) - Length(S);
  if (N = 0) or not ((S = 'else') or (S = 'finally') or (S = 'except') or
    (Copy(S,1,5) = 'elif ') or (Copy(S,1,7) = 'except ')) then Exit;
  // If already aligned with a suite, do not move past its body.
  while Row > 0 do begin
    Dec(Row);
    Head := TrimLeft(Lines[Row]);
    if (Head = '') or (Head[1] = '#') then Continue;
    Keep := Length(Lines[Row])-Length(Head);
    if Keep > N then Exit;
    if Keep = N then begin
      if Pos(':', Head) > 0 then Exit;
      Continue;
    end;
    if (S = 'finally') or (Copy(S,1,6) = 'except') then
      Result := (Copy(Head,1,4) = 'try:') or (Copy(Head,1,6) = 'except') or
        ((S = 'finally') and (Copy(Head,1,5) = 'else:'))
    else
      Result := (Copy(Head,1,3) = 'if ') or (Copy(Head,1,5) = 'elif ') or
        ((S = 'else') and ((Copy(Head,1,4) = 'for ') or (Copy(Head,1,6) = 'while ') or
        (Copy(Head,1,6) = 'except')));
    Exit;
  end;
end;

function PythonFile(const Path: String): Boolean;
var Ext: String;
begin
  Ext := LowerCase(ExtractFileExt(Path));
  Result := (Ext = '.py') or (Ext = '.pyw') or (Ext = '.pyi');
end;

function NextPythonIndent(const Line: String; Width: Integer; Spaces: Boolean): String;
var L: TSynPythonSyn; First, Last: String; Count: Integer;
begin
  Result := Copy(Line, 1, Length(Line) - Length(TrimLeft(Line)));
  First := '';
  Last := '';
  L := TSynPythonSyn.Create(nil);
  try
    L.ResetRange;
    L.SetLine(Line, 0);
    while not L.GetEol do begin
      if not (SynHighlighterPython.TtkTokenKind(L.GetTokenKind) in [SynHighlighterPython.tkComment, SynHighlighterPython.tkSpace]) then begin
        Last := L.GetToken;
        if First = '' then First := Last;
      end;
      L.Next;
    end;
  finally L.Free end;
  if (Last = ':') or (Last = '(') or (Last = '[') or (Last = '{') then begin
    if Spaces then Result := Result + StringOfChar(' ', Width) else Result := Result + #9;
  end else if (First = 'return') or (First = 'pass') or (First = 'raise') or
    (First = 'continue') or (First = 'break') then begin
    Count := 0;
    if (Result <> '') and (Result[Length(Result)] = #9) then Count := 1
    else while (Count < Width) and (Count < Length(Result)) and
      (Result[Length(Result)-Count] = ' ') do Inc(Count);
    SetLength(Result, Length(Result) - Count);
  end;
end;

constructor TSynLapisPython.Create(AOwner: TComponent);
begin
  inherited;
  Lex := TSynPythonSyn.Create(Self);
  Lex.HookAttrChangeEvent(Restyle);
end;

procedure TSynLapisPython.Restyle(Sender: TObject);
begin DefHighlightChange(Self) end;

procedure TSynLapisPython.Palette(Colors: TSynCppSyn);
  procedure Paint(A, B: TSynHighlighterAttributes);
  begin
    A.Foreground := B.Foreground;
    A.Background := B.Background;
    A.Style := B.Style;
  end;
begin
  Paint(Lex.CommentAttri, Colors.CommentAttri);
  Paint(Lex.IdentifierAttri, Colors.IdentifierAttri);
  Paint(Lex.KeyAttri, Colors.KeyAttri);
  Paint(Lex.NonKeyAttri, Colors.DirecAttri);
  Paint(Lex.SystemAttri, Colors.KeyAttri);
  Paint(Lex.NumberAttri, Colors.NumberAttri);
  Paint(Lex.HexAttri, Colors.NumberAttri);
  Paint(Lex.OctalAttri, Colors.NumberAttri);
  Paint(Lex.FloatAttri, Colors.NumberAttri);
  Paint(Lex.SpaceAttri, Colors.SpaceAttri);
  Paint(Lex.StringAttri, Colors.StringAttri);
  Paint(Lex.DocStringAttri, Colors.StringAttri);
  Paint(Lex.SymbolAttri, Colors.SymbolAttri);
  Paint(Lex.ErrorAttri, Colors.InvalidAttri);
end;

class function TSynLapisPython.GetLanguageName: String;
begin Result := TSynPythonSyn.GetLanguageName end;

function TSynLapisPython.GetDefaultAttribute(Index: Integer): TSynHighlighterAttributes;
begin Result := Lex.GetDefaultAttribute(Index) end;

function TSynLapisPython.GetEol: Boolean;
begin Result := Lex.GetEol end;

function TSynLapisPython.GetRange: Pointer;
begin
  CodeFoldRange.RangeType := Lex.GetRange;
  Result := inherited GetRange;
end;

procedure TSynLapisPython.SetRange(Value: Pointer);
begin
  inherited;
  Lex.SetRange(CodeFoldRange.RangeType);
end;

procedure TSynLapisPython.ResetRange;
begin
  inherited;
  Lex.ResetRange;
end;

procedure TSynLapisPython.SetLine(const NewValue: String; LineNumber: Integer);
var I: Integer;
begin
  inherited;
  Indent := 0;
  for I := 1 to Length(NewValue) do
    case NewValue[I] of
      ' ': Inc(Indent);
      #9: Indent := (Indent div 8 + 1) * 8;
    else Break end;
  Colon := False;
  HasCode := PtrUInt(Lex.GetRange) in [Ord(rsMultilineString), Ord(rsMultilineString2), Ord(rsMultilineString3)];
  Lex.SetLine(NewValue, LineNumber);
  Token;
end;

procedure TSynLapisPython.Token;
begin
  if Lex.GetEol then begin
    if Colon then StartCodeFoldBlock(Pointer(PtrUInt(Indent + 1)));
    Exit;
  end;
  if SynHighlighterPython.TtkTokenKind(Lex.GetTokenKind) in [SynHighlighterPython.tkSpace, SynHighlighterPython.tkComment] then Exit;
  if not HasCode then begin
    while PtrUInt(TopCodeFoldBlockType) > PtrUInt(Indent) do EndCodeFoldBlock;
    HasCode := True;
  end;
  Colon := (SynHighlighterPython.TtkTokenKind(Lex.GetTokenKind) = SynHighlighterPython.tkSymbol) and (Lex.GetToken = ':');
end;

function TSynLapisPython.FoldLineLength(ALineIndex, FoldIndex: Integer): Integer;
var Last: Integer;
begin
  Last := FoldEndLine(ALineIndex, FoldIndex);
  // A dedent belongs to the following statement. At EOF include the last body line.
  if FoldBlockMinLevel(Last) < FoldBlockEndLevel(ALineIndex) then Dec(Last);
  Result := Last - ALineIndex;
  if Result < 0 then Result := 0;
end;

procedure TSynLapisPython.Next;
begin Lex.Next; Token end;

function TSynLapisPython.GetToken: String;
begin Result := Lex.GetToken end;

procedure TSynLapisPython.GetTokenEx(out TokenStart: PChar; out TokenLength: Integer);
begin Lex.GetTokenEx(TokenStart, TokenLength) end;

function TSynLapisPython.GetTokenAttribute: TSynHighlighterAttributes;
begin Result := Lex.GetTokenAttribute end;

function TSynLapisPython.GetTokenKind: Integer;
begin Result := Lex.GetTokenKind end;

function TSynLapisPython.GetTokenPos: Integer;
begin Result := Lex.GetTokenPos end;
end.
