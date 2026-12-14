// SPDX-License-Identifier: GPL-2.0-or-later
// C/C++ highlighter with code folding. SynEdit's C++ highlighter (TSynCppSyn) has no fold
// support, so this fold highlighter keeps one as its tokenizer and adds fold ranges from
// its tokens: braces (functions, classes, namespaces, nested scopes), multi-line /* */
// comments, and preprocessor blocks (#if/#ifdef/#ifndef ... #elif/#else ... #endif,
// #pragma region ... #pragma endregion). Tokens and colours are exactly TSynCppSyn's.
unit LclCppFold;

{$mode delphi}{$H+}

interface

uses Classes, SysUtils, SynEditTypes, SynEditHighlighter, SynEditHighlighterFoldBase, SynHighlighterCpp;

type
  TCppFoldKind = (cfNone, cfBrace, cfComment, cfDirective, cfRegion);

  TSynLapisCppSyn = class(TSynCustomFoldHighlighter)
  private
    FCpp: TSynCppSyn;
    FBefore: TRangeState; // the tokenizer's range before the current token
    procedure CppChanged(Sender: TObject);
    function InComment(R: TRangeState): Boolean;
    procedure FoldToken;
    function Top: TCppFoldKind;
  protected
    function GetIdentChars: TSynIdentChars; override;
  public
    constructor Create(AOwner: TComponent); override;
    class function GetLanguageName: string; override;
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
    // The tokenizer: its attributes are the editor's token colours and styles.
    property Cpp: TSynCppSyn read FCpp;
  end;

// The directive's name: 'if', 'ifdef', 'endif', 'pragma region'... ('' for none).
function DirectiveName(const Token: String): String;

implementation

function DirectiveName(const Token: String): String;
var I, J: Integer; S: String;
begin
  Result := '';
  S := TrimLeft(Token);
  if (S = '') or (S[1] <> '#') then Exit;
  I := 2;
  while (I <= Length(S)) and (S[I] in [' ', #9]) do Inc(I);
  J := I;
  while (J <= Length(S)) and (S[J] in ['a'..'z', 'A'..'Z', '_']) do Inc(J);
  Result := Copy(S, I, J - I);
  if Result = 'pragma' then begin
    while (J <= Length(S)) and (S[J] in [' ', #9]) do Inc(J);
    I := J;
    while (J <= Length(S)) and (S[J] in ['a'..'z', 'A'..'Z', '_']) do Inc(J);
    Result := 'pragma ' + Copy(S, I, J - I);
  end;
end;

constructor TSynLapisCppSyn.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  FCpp := TSynCppSyn.Create(Self);
  FCpp.HookAttrChangeEvent(CppChanged);
end;

class function TSynLapisCppSyn.GetLanguageName: string;
begin
  Result := TSynCppSyn.GetLanguageName;
end;

procedure TSynLapisCppSyn.CppChanged(Sender: TObject);
begin
  DefHighlightChange(Self);
end;

function TSynLapisCppSyn.GetIdentChars: TSynIdentChars;
begin
  Result := FCpp.IdentChars;
end;

function TSynLapisCppSyn.GetDefaultAttribute(Index: Integer): TSynHighlighterAttributes;
begin
  Result := FCpp.GetDefaultAttribute(Index);
end;

function TSynLapisCppSyn.GetEol: Boolean;
begin
  Result := FCpp.GetEol;
end;

function TSynLapisCppSyn.GetRange: Pointer;
begin
  CodeFoldRange.RangeType := FCpp.GetRange;
  Result := inherited GetRange;
end;

procedure TSynLapisCppSyn.SetRange(Value: Pointer);
begin
  inherited SetRange(Value);
  FCpp.SetRange(CodeFoldRange.RangeType);
end;

procedure TSynLapisCppSyn.ResetRange;
begin
  inherited ResetRange;
  FCpp.ResetRange;
end;

procedure TSynLapisCppSyn.SetLine(const NewValue: String; LineNumber: Integer);
begin
  inherited SetLine(NewValue, LineNumber);
  FBefore := TRangeState(PtrUInt(FCpp.GetRange));
  FCpp.SetLine(NewValue, LineNumber); // reads the first token
  FoldToken;
end;

procedure TSynLapisCppSyn.Next;
begin
  FBefore := TRangeState(PtrUInt(FCpp.GetRange));
  FCpp.Next;
  FoldToken;
end;

function TSynLapisCppSyn.GetToken: String;
begin
  Result := FCpp.GetToken;
end;

procedure TSynLapisCppSyn.GetTokenEx(out TokenStart: PChar; out TokenLength: Integer);
begin
  FCpp.GetTokenEx(TokenStart, TokenLength);
end;

function TSynLapisCppSyn.GetTokenAttribute: TSynHighlighterAttributes;
begin
  Result := FCpp.GetTokenAttribute;
end;

function TSynLapisCppSyn.GetTokenKind: Integer;
begin
  Result := FCpp.GetTokenKind;
end;

function TSynLapisCppSyn.GetTokenPos: Integer;
begin
  Result := FCpp.GetTokenPos;
end;

function TSynLapisCppSyn.InComment(R: TRangeState): Boolean;
begin
  Result := R in [rsAnsiC, rsAnsiCAsm, rsAnsiCAsmBlock, rsDirectiveComment];
end;

function TSynLapisCppSyn.Top: TCppFoldKind;
begin
  Result := TCppFoldKind(PtrUInt(TopCodeFoldBlockType));
end;

procedure TSynLapisCppSyn.FoldToken;
var After: TRangeState; Name: String;
begin
  if FCpp.GetEol then Exit;
  After := TRangeState(PtrUInt(FCpp.GetRange));
  case FCpp.GetTokenID of
    tkComment:
      // A /* comment that goes on past this line opens a fold; the line where it ends closes it.
      if not InComment(FBefore) and InComment(After) then
        StartCodeFoldBlock(Pointer(PtrUInt(Ord(cfComment))))
      else if InComment(FBefore) and not InComment(After) and (Top = cfComment) then
        EndCodeFoldBlock;
    tkSymbol:
      case FCpp.ExtTokenID of
        xtkBraceOpen: StartCodeFoldBlock(Pointer(PtrUInt(Ord(cfBrace))));
        xtkBraceClose: begin
          // A preprocessor branch that opened braces it did not close ends with them.
          while Top in [cfDirective, cfRegion] do EndCodeFoldBlock;
          if Top = cfBrace then EndCodeFoldBlock;
        end;
      end;
    tkDirective: begin
      Name := DirectiveName(FCpp.GetToken);
      if (Name = 'if') or (Name = 'ifdef') or (Name = 'ifndef') then
        StartCodeFoldBlock(Pointer(PtrUInt(Ord(cfDirective))))
      else if (Name = 'else') or (Name = 'elif') or (Name = 'elifdef') or (Name = 'elifndef') then begin
        // Each branch folds on its own.
        if Top = cfDirective then begin
          EndCodeFoldBlock;
          StartCodeFoldBlock(Pointer(PtrUInt(Ord(cfDirective))));
        end;
      end else if Name = 'endif' then begin
        if Top = cfDirective then EndCodeFoldBlock;
      end else if Name = 'pragma region' then
        StartCodeFoldBlock(Pointer(PtrUInt(Ord(cfRegion))))
      else if Name = 'pragma endregion' then
        if Top = cfRegion then EndCodeFoldBlock;
    end;
  end;
end;

end.
