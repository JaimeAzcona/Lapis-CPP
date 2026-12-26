// SPDX-License-Identifier: GPL-2.0-or-later
// LCL settings for devCFG's Options and clang-format preferences.
unit LclOptions;

{$mode delphi}{$H+}

interface

uses Classes, SysUtils, Forms, Controls, StdCtrls, ComCtrls, ExtCtrls, ColorBox, Graphics, SynEdit, SynHighlighterCpp, LclPalette;

const
  BaseStyles: array[1..7] of String = ('LLVM', 'Google', 'Chromium', 'Mozilla', 'WebKit', 'Microsoft', 'GNU');
  Brackets: array[0..3] of String = ('Default', 'Align', 'DontAlign', 'AlwaysBreak');

type
  TPreferences = record
    UseATTSyntax, CaptureOutput, ConsolePause, UseClangd, UseCMake, ClangdIndex, FormatOnSave, Dark, BracedLists: Boolean;
    EditorFont, NodePath, PyrightPath, ProfileKey: String;
    UsePyright: Boolean;
    EditorSize, EditorTab, PythonTab, Scheme, Ruler: Integer;
    Spaces, PythonSpaces, AutoIndent, SystemStyle, DefCpp: Boolean;
    LineNumbers, HighlightLine, CloseBrackets: Boolean;
    // Find and Replace option defaults ([Find] in devcpp.ini); the scope is not kept.
    FindCase, FindWords, FindPrompt, FindBackward, FindEntire: Boolean;
    AddCompiler, AddLinker: String;
    Recovery, Style, Bracket, Indent, Tab, Limit, Profile: Integer;
    ClangdPath, CMakePath, VcpkgPath: String;
    // Editor Options > Colors: changes to single tokens of the scheme ([Editor.TokenStyles]).
    Tokens: TTokenStyles;
    function InterfaceStyle: Integer;
    procedure Defaults;
    procedure Read(const FileName: String);
    procedure Save(const FileName: String);
    function Command: String;
  end;

  TOptionsDialog = class(TForm)
  private
    Pages: TPageControl;
    Tools, FormatPage, EditorPage: TTabSheet;
    Appearance, Scheme, Face: TComboBox;
    SizeEdit, TabEdit, EdgeEdit: TEdit;
    IndentAuto, UseSpaces, Numbers, CurrentLine, AutoClose, DefaultCpp: TCheckBox;
    CompilerPage, ColorsPage, PythonPage: TTabSheet;
    PythonWidth: TEdit;
    PySpaces, PyEnabled: TCheckBox;
    NodeEdit, ScriptEdit: TEdit;
    TokenList: TListBox;
    Fore, Back: TColorBox;
    BoldBox, ItalicBox, UnderlineBox: TCheckBox;
    Preview: TSynEdit;
    PreviewCpp: TSynCppSyn;
    FTokens: TTokenStyles;
    FShowing: Boolean;
    CompilerAdd, LinkerAdd: TEdit;
    Capture, Pause, Clangd, ClangdIndexBox, CMake, OnSave, Braced: TCheckBox;
    ClangdExe, CMakeExe, VcpkgDir, RecoveryTime, Indent, TabWidth, Limit: TEdit;
    Style, Bracket: TComboBox;
    FOriginal, FOptions: TPreferences;
    procedure BrowsePath(Sender: TObject);
    procedure CategoryKey(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure RevertClick(Sender: TObject);
    procedure SetValues(const Value: TPreferences);
    procedure ChangeStyle(Sender: TObject);
    procedure DefaultsClick(Sender: TObject);
    procedure Accept(Sender: TObject);
    procedure SchemeChange(Sender: TObject);
    procedure ShowToken(Sender: TObject);
    procedure TokenChange(Sender: TObject);
    procedure ResetToken(Sender: TObject);
    procedure UpdatePreview;
  public
    constructor Create(AOwner: TComponent); override;
    function Edit(var Value: TPreferences; Page: Integer): Boolean;
  end;

implementation

uses LapisTheme, IniFiles, Dialogs, Math, Windows, LCLType, CMakeSupport, LclPrompt, FpcFiles;

const
  TokenCaptions: array[0..9] of String = ('Assembler', 'Comment', 'Identifier', 'Illegal character',
    'Number', 'Preprocessor', 'Reserved word', 'Space (background)', 'String', 'Symbol');
  PreviewText = '#include <stdio.h>'#13#10'/* Comment */'#13#10'int main(void) {'#13#10 +
    '    char *s = "text";'#13#10'    asm { nop }'#13#10'    return 0x1F + 2 @ 3;'#13#10'}';

function TPreferences.InterfaceStyle: Integer;
begin
  if SystemStyle then Result := 1 else Result := 9 + Ord(Dark);
end;

procedure TPreferences.Defaults;
begin
  Self := Default(TPreferences);
  EditorFont := 'Consolas';
  EditorSize := 11;
  EditorTab := 4;
  PythonTab := 4;
  PythonSpaces := True;
  UsePyright := True;
  Ruler := 80;
  AutoIndent := True;
  LineNumbers := True;
  HighlightLine := True;
  // On for new settings only: Read keeps False when an existing file lacks the key.
  CloseBrackets := True;
  Scheme := 14;
  UseATTSyntax := True;
  ConsolePause := True;
  UseClangd := True;
  UseCMake := True;
  Recovery := 15;
  Style := 1;
  DefCpp := True;
end;

procedure TPreferences.Read(const FileName: String);
var Appearance, I: Integer; Token: TTokenStyle;
begin
  Defaults;
  if not FileExists(FileName) then Exit;
  with TMemIniFile.Create(FileName) do try
    UseATTSyntax := ReadBool('Options', 'UseATTSyntax', True);
    ConsolePause := ReadBool('Options', 'ConsolePause', True);
    CaptureOutput := ReadBool('Options', 'CaptureOutput', False);
    UseClangd := ReadBool('Options', 'UseClangd', True);
    UseCMake := ReadBool('Options', 'UseCMake', True);
    ClangdIndex := ReadBool('Options', 'ClangdBackgroundIndex', False);
    DefCpp := ReadBool('Options', 'DefCpp', True);
    Appearance := ReadInteger('Options', 'Style', 9 + Ord(ReadBool('Options', 'Dark', False)));
    Dark := Appearance = 10;
    SystemStyle := not (Appearance in [9, 10]);
    Scheme := EnsureRange(ReadInteger('Editor', 'ColorScheme', 14 + Ord(Dark)), 0, 15);
    EditorFont := Trim(ReadString('Editor', 'Font', EditorFont));
    if EditorFont = '' then EditorFont := 'Consolas';
    EditorSize := EnsureRange(ReadInteger('Editor', 'FontSize', EditorSize), 6, 72);
    EditorTab := EnsureRange(ReadInteger('Editor', 'TabSize', EditorTab), 1, 32);
    Ruler := EnsureRange(ReadInteger('Editor', 'RightEdge', Ruler), 0, 1000);
    UsePyright := ReadBool('Python','UsePyright',True);
    NodePath := ReadString('Python','NodePath','');
    PyrightPath := ReadString('Python','PyrightPath','');
    PythonTab := EnsureRange(ReadInteger('Python', 'TabSize', 4), 1, 32);
    PythonSpaces := ReadBool('Python', 'TabsToSpaces', True);
    Spaces := ReadBool('Editor', 'TabsToSpaces', False);
    AutoIndent := ReadBool('Editor', 'AutoIndent', True);
    LineNumbers := ReadBool('Editor', 'ShowLineNumbers', True);
    HighlightLine := ReadBool('Editor', 'HighCurrLine', True);
    CloseBrackets := ReadBool('Editor', 'InsertMatchingBracket', False);
    FindCase := ReadBool('Find', 'MatchCase', False);
    FindWords := ReadBool('Find', 'WholeWord', False);
    FindPrompt := ReadBool('Find', 'PromptOnReplace', False);
    FindBackward := ReadBool('Find', 'Backward', False);
    FindEntire := ReadBool('Find', 'EntireScope', False);
    AddCompiler := ReadString('Compiler', 'AddToCompiler', '');
    AddLinker := ReadString('Compiler', 'AddToLinker', '');
    Profile := ReadInteger('Options', 'CompilerSet', 0);
    ProfileKey := ReadString('Options', 'CompilerSetKey', '');
    Recovery := EnsureRange(ReadInteger('Options', 'RecoveryInterval', 15), 0, 86400);
    ClangdPath := AnsiDequotedStr(ReadString('Options', 'ClangdPath', ''), '"');
    CMakePath := AnsiDequotedStr(ReadString('Options', 'CMakePath', ''), '"');
    VcpkgPath := AnsiDequotedStr(ReadString('Options', 'VcpkgPath', ''), '"');
    FormatOnSave := ReadBool('FormatterClang', 'FormatOnSave', False);
    Self.Style := EnsureRange(ReadInteger('FormatterClang', 'BasedOnStyle', 1), 1, 7);
    Bracket := EnsureRange(ReadInteger('FormatterClang', 'BracketAlignmentStyle', 0), 0, 3);
    BracedLists := ReadBool('FormatterClang', 'BracedListStyle', False);
    if ReadBool('FormatterClang', 'ModifyIndentWidth', False) then
      Self.Indent := EnsureRange(ReadInteger('FormatterClang', 'IndentWidth', 4), 1, 32);
    if ReadBool('FormatterClang', 'ModifyTabWidth', False) then
      Tab := EnsureRange(ReadInteger('FormatterClang', 'TabWidth', 4), 1, 32);
    if ReadBool('FormatterClang', 'ModifyColumnLimit', False) then
      Limit := EnsureRange(ReadInteger('FormatterClang', 'ColumnLimit', 80), 1, 1000);
    // Only styles that parse: a damaged entry falls back to the scheme instead of failing.
    for I := Low(Tokens) to High(Tokens) do begin
      Tokens[I] := Trim(ReadString('Editor.TokenStyles', TokenNames[I], ''));
      if not ParseTokenStyle(Tokens[I], Token) then Tokens[I] := '';
    end;
  finally Free end;
end;

procedure TPreferences.Save(const FileName: String);
var Tmp: String; I: Integer;
begin
  Tmp := TFile.SettingsTempName(FileName);
  try
    if FileExists(FileName) and not CopyFileW(PWideChar(UTF8Decode(FileName)),
      PWideChar(UTF8Decode(Tmp)), True) then RaiseLastOSError;
    with TMemIniFile.Create(Tmp) do try
      WriteInteger('Options', 'UseATTSyntax', Ord(UseATTSyntax));
      WriteInteger('Options', 'ConsolePause', Ord(ConsolePause));
      WriteInteger('Options', 'CaptureOutput', Ord(CaptureOutput));
      WriteInteger('Options', 'UseClangd', Ord(UseClangd));
      WriteInteger('Options', 'UseCMake', Ord(UseCMake));
      WriteInteger('Options', 'ClangdBackgroundIndex', Ord(ClangdIndex));
      WriteInteger('Options', 'DefCpp', Ord(DefCpp));
      WriteInteger('Options', 'Dark', Ord(Dark));
      WriteInteger('Options', 'Style', InterfaceStyle);
      WriteInteger('Editor', 'ColorScheme', Scheme);
      WriteString('Editor', 'Font', EditorFont);
      WriteInteger('Editor', 'FontSize', EditorSize);
      WriteInteger('Editor', 'TabSize', EditorTab);
      WriteInteger('Editor', 'RightEdge', Ruler);
      WriteInteger('Python','UsePyright',Ord(UsePyright));
      WriteString('Python','NodePath',NodePath);
      WriteString('Python','PyrightPath',PyrightPath);
      WriteInteger('Python', 'TabSize', PythonTab);
      WriteInteger('Python', 'TabsToSpaces', Ord(PythonSpaces));
      WriteInteger('Editor', 'TabsToSpaces', Ord(Spaces));
      WriteInteger('Editor', 'AutoIndent', Ord(AutoIndent));
      WriteInteger('Editor', 'ShowLineNumbers', Ord(LineNumbers));
      WriteInteger('Editor', 'HighCurrLine', Ord(HighlightLine));
      WriteInteger('Editor', 'InsertMatchingBracket', Ord(CloseBrackets));
      WriteInteger('Find', 'MatchCase', Ord(FindCase));
      WriteInteger('Find', 'WholeWord', Ord(FindWords));
      WriteInteger('Find', 'PromptOnReplace', Ord(FindPrompt));
      WriteInteger('Find', 'Backward', Ord(FindBackward));
      WriteInteger('Find', 'EntireScope', Ord(FindEntire));
      WriteString('Compiler', 'AddToCompiler', AddCompiler);
      WriteString('Compiler', 'AddToLinker', AddLinker);
      WriteString('Editor', 'ReservedWord', LclPalette.PaletteEntry(Scheme, 11));
      WriteInteger('Options', 'CompilerSet', Profile);
      WriteString('Options', 'CompilerSetKey', ProfileKey);
      WriteInteger('Options', 'RecoveryInterval', Recovery);
      WriteString('Options', 'ClangdPath', '"' + ClangdPath + '"');
      WriteString('Options', 'CMakePath', '"' + CMakePath + '"');
      WriteString('Options', 'VcpkgPath', '"' + VcpkgPath + '"');
      WriteInteger('FormatterClang', 'FormatOnSave', Ord(FormatOnSave));
      WriteInteger('FormatterClang', 'BasedOnStyle', Style);
      WriteInteger('FormatterClang', 'BracketAlignmentStyle', Bracket);
      WriteInteger('FormatterClang', 'BracedListStyle', Ord(BracedLists));
      WriteInteger('FormatterClang', 'ModifyIndentWidth', Ord(Indent > 0));
      WriteInteger('FormatterClang', 'IndentWidth', Indent);
      WriteInteger('FormatterClang', 'ModifyTabWidth', Ord(Tab > 0));
      WriteInteger('FormatterClang', 'TabWidth', Tab);
      WriteInteger('FormatterClang', 'ModifyColumnLimit', Ord(Limit > 0));
      WriteInteger('FormatterClang', 'ColumnLimit', Limit);
      for I := Low(Tokens) to High(Tokens) do
        if Tokens[I] <> '' then WriteString('Editor.TokenStyles', TokenNames[I], Tokens[I])
        else DeleteKey('Editor.TokenStyles', TokenNames[I]);
      UpdateFile;
    finally Free end;
    if not MoveFileExW(PWideChar(UTF8Decode(Tmp)), PWideChar(UTF8Decode(FileName)),
      MOVEFILE_REPLACE_EXISTING or $8) then RaiseLastOSError;
  finally
    if FileExists(Tmp) then SysUtils.DeleteFile(Tmp);
  end;
end;

function TPreferences.Command: String;
begin
  Result := '--style="{BasedOnStyle: ' + BaseStyles[Style];
  if Bracket <> 0 then Result := Result + ', AlignAfterOpenBracket: ' + Brackets[Bracket];
  if BracedLists then Result := Result + ', Cpp11BracedListStyle: true';
  if Indent <> 0 then Result := Result + ', IndentWidth: ' + IntToStr(Indent);
  if Tab <> 0 then Result := Result + ', TabWidth: ' + IntToStr(Tab);
  if Limit <> 0 then Result := Result + ', ColumnLimit: ' + IntToStr(Limit);
  Result := Result + ', Language: Cpp}"';
end;

constructor TOptionsDialog.Create(AOwner: TComponent);
var I: Integer;
  function Toggle(P: TWinControl; const S: String; Y: Integer): TCheckBox;
  begin
    Result := TCheckBox.Create(Self);
    Result.Parent := P;
    Result.SetBounds(16, Y, 470, 24);
    Result.Caption := S;
  end;
  procedure LabelAt(P: TWinControl; const S: String; Y: Integer; Target: TWinControl = nil);
  begin
    with TLabel.Create(Self) do begin
      Parent := P;
      SetBounds(16, Y + 5, 200, 26);
      Caption := S;
      FocusControl := Target;
      if Assigned(Target) then Target.AccessibleName := S;
    end;
  end;
  function Field(P: TWinControl; const S: String; Y: Integer): TEdit;
  begin
    Result := TEdit.Create(Self);
    Result.Parent := P;
    Result.SetBounds(202, Y, 303, 26);
    LabelAt(P, S, Y, Result);
  end;
  function PathField(P: TWinControl; const S: String; Y: Integer): TEdit;
  var B: TButton;
  begin
    Result := Field(P, S, Y);
    Result.Width := 213;
    B := TButton.Create(Self);
    B.Parent := P;
    B.SetBounds(421, Y - 1, 84, 28);
    B.Caption := 'Browse...';
    B.AccessibleName := 'Browse for ' + S;
    B.Tag := PtrInt(Result);
    B.OnClick := BrowsePath;
  end;
  function Choice(const S: String; Y: Integer): TComboBox;
  begin
    Result := TComboBox.Create(Self);
    Result.Parent := FormatPage;
    Result.SetBounds(202, Y, 303, 25);
    Result.Style := csDropDownList;
    LabelAt(FormatPage, S, Y, Result);
  end;
begin
  inherited CreateNew(AOwner);
  Caption := 'Environment Options';
  KeyPreview := True;
  OnKeyDown := CategoryKey;
  Position := poOwnerFormCenter;
  BorderStyle := bsDialog;
  ClientWidth := 538;
  ClientHeight := 462;
  Pages := TPageControl.Create(Self);
  Pages.Parent := Self;
  Pages.AccessibleName := 'Settings categories';
  Pages.SetBounds(6, 6, 526, 402);
  Tools := TTabSheet.Create(Self);
  Tools.PageControl := Pages;
  Tools.Caption := 'Tools';
  FormatPage := TTabSheet.Create(Self);
  FormatPage.PageControl := Pages;
  FormatPage.Caption := 'Formatting';
  Clangd := Toggle(Tools, 'Use clangd', 12);
  Clangd.Width := 110;
  ClangdIndexBox := Toggle(Tools, 'Index the whole project in the background', 12);
  ClangdIndexBox.SetBounds(140, 12, 360, 24);
  ClangdIndexBox.ShowHint := True;
  ClangdIndexBox.Hint := 'Off by default. clangd then indexes every file in compile_commands.json' + LineEnding +
    '(the root''s own, else the Lapis CMake build of the current profile) and keeps the index in' + LineEnding +
    '.cache\clangd beside it, inside the project folder. Uses more CPU, memory and disk.';
  ClangdExe := PathField(Tools, 'clangd executable', 42);
  CMake := Toggle(Tools, 'Build the files of a CMake project with CMake', 83);
  CMakeExe := PathField(Tools, 'CMake executable', 114);
  VcpkgDir := PathField(Tools, 'vcpkg folder', 148);
  LabelAt(Tools, 'Leave paths blank for automatic detection.', 173);
  RecoveryTime := Field(Tools, 'Recovery interval (s)', 206);
  LabelAt(Tools, 'Use 0 to turn recovery off, or 5 to 86400 seconds.', 235);
  Pause := Toggle(Tools, 'Pause console programs after exit', 268);
  Capture := Toggle(Tools, 'Send output to Compile Log instead of opening a console (no input)', 295);
  Appearance := TComboBox.Create(Self);
  LabelAt(Tools, 'Interface style', 327, Appearance);
  Appearance.Parent := Tools;
  Appearance.SetBounds(202, 327, 303, 26);
  Appearance.Style := csDropDownList;
  Appearance.Items.Add('Windows');
  Appearance.Items.Add(LAPIS_LIGHT_STYLE);
  Appearance.Items.Add(LAPIS_DARK_STYLE);
  Appearance.OnChange := ChangeStyle;
  EditorPage := TTabSheet.Create(Self);
  EditorPage.PageControl := Pages;
  EditorPage.Caption := 'Editor';
  Scheme := TComboBox.Create(Self);
  LabelAt(EditorPage, 'Color scheme', 12, Scheme);
  Scheme.Parent := EditorPage;
  Scheme.SetBounds(202, 12, 303, 26);
  Scheme.Style := csDropDownList;
  for I := Low(SchemeNames) to High(SchemeNames) do Scheme.Items.Add(SchemeNames[I]);
  Scheme.OnChange := SchemeChange;
  Face := TComboBox.Create(Self);
  LabelAt(EditorPage, 'Font', 52, Face);
  Face.Parent := EditorPage;
  Face.SetBounds(202, 52, 303, 26);
  Face.Items.Assign(Screen.Fonts);
  SizeEdit := Field(EditorPage, 'Font size (pt)', 92);
  TabEdit := Field(EditorPage, 'Tab size', 132);
  EdgeEdit := Field(EditorPage, 'Right margin (0 hides)', 172);
  IndentAuto := Toggle(EditorPage, 'Auto indent', 214);
  UseSpaces := Toggle(EditorPage, 'Use spaces for tabs', 244);
  Numbers := Toggle(EditorPage, 'Show line numbers', 274);
  CurrentLine := Toggle(EditorPage, 'Highlight current line', 304);
  AutoClose := Toggle(EditorPage, 'Insert matching brackets and quotes', 334);
  CompilerPage := TTabSheet.Create(Self);
  CompilerPage.PageControl := Pages;
  CompilerPage.Caption := 'Compiler';
  CompilerAdd := Field(CompilerPage, 'Add to compiler command', 12);
  LinkerAdd := Field(CompilerPage, 'Add to linker command', 52);
  LabelAt(CompilerPage, 'These flags apply to single files and .dev projects in every profile.', 92);
  LabelAt(CompilerPage, 'CMake projects use CMakeLists.txt.', 116);
  LabelAt(CompilerPage, 'To change compilers, open Tools > Compiler Options.', 152);
  DefaultCpp := Toggle(CompilerPage, 'Use C++ by default for new C/C++ projects', 204);
  Style := Choice('Base style', 12);
  for I := Low(BaseStyles) to High(BaseStyles) do Style.Items.Add(BaseStyles[I]);
  Bracket := Choice('Open bracket alignment', 47);
  for I := Low(Brackets) to High(Brackets) do Bracket.Items.Add(Brackets[I]);
  Indent := Field(FormatPage, 'Indent width', 82);
  TabWidth := Field(FormatPage, 'Tab width', 117);
  Limit := Field(FormatPage, 'Column limit', 152);
  Braced := Toggle(FormatPage, 'Use C++11 braced lists', 187);
  OnSave := Toggle(FormatPage, 'Format on Save', 213);
  LabelAt(FormatPage, 'Blank widths keep the style defaults. Project style files take priority.', 235);
  // Colors: Delphi's per-token list on top of the scheme chosen on the Editor page.
  ColorsPage := TTabSheet.Create(Self);
  ColorsPage.PageControl := Pages;
  ColorsPage.Caption := 'Colors';
  PythonPage := TTabSheet.Create(Self);
  PythonPage.PageControl := Pages;
  PythonPage.Caption := 'Python';
  PythonWidth := Field(PythonPage, 'Indent width', 12);
  PySpaces := Toggle(PythonPage, 'Use spaces for tabs in Python', 52);
  PyEnabled := Toggle(PythonPage, 'Use Pyright for Python files', 104);
  NodeEdit := PathField(PythonPage, 'Node executable', 146);
  ScriptEdit := PathField(PythonPage, 'langserver.index.js', 188);
  LabelAt(PythonPage, 'Leave paths blank for automatic detection.', 234);
  LabelAt(PythonPage, 'To run scripts, choose Tools > Python Interpreter.', 272);
  LabelAt(PythonPage, 'Node and Pyright are optional and provide editor support.', 296);
  TokenList := TListBox.Create(Self);
  TokenList.AccessibleName := 'Syntax elements';
  TokenList.Parent := ColorsPage;
  TokenList.SetBounds(16, 12, 170, 196);
  for I := Low(TokenCaptions) to High(TokenCaptions) do TokenList.Items.Add(TokenCaptions[I]);
  TokenList.OnClick := ShowToken;
  with TLabel.Create(Self) do begin
    Parent := ColorsPage;
    SetBounds(202, 17, 90, 22);
    Caption := 'Foreground';
  end;
  Fore := TColorBox.Create(Self);
  Fore.AccessibleName := 'Foreground';
  Fore.Parent := ColorsPage;
  Fore.Style := [cbStandardColors, cbExtendedColors, cbIncludeNone, cbCustomColor, cbPrettyNames];
  Fore.SetBounds(300, 12, 205, 26);
  Fore.NoneColorColor := clWhite; // a white swatch with a cross: "None" is the scheme's background
  Fore.OnChange := TokenChange;
  with TLabel.Create(Self) do begin
    Parent := ColorsPage;
    SetBounds(202, 53, 90, 22);
    Caption := 'Background';
  end;
  Back := TColorBox.Create(Self);
  Back.AccessibleName := 'Background';
  Back.Parent := ColorsPage;
  Back.Style := Fore.Style;
  Back.NoneColorColor := clWhite;
  Back.SetBounds(300, 48, 205, 26);
  Back.OnChange := TokenChange;
  BoldBox := TCheckBox.Create(Self);
  BoldBox.Parent := ColorsPage;
  BoldBox.SetBounds(202, 88, 290, 24);
  BoldBox.Caption := 'Bold';
  BoldBox.OnClick := TokenChange;
  ItalicBox := TCheckBox.Create(Self);
  ItalicBox.Parent := ColorsPage;
  ItalicBox.SetBounds(202, 114, 290, 24);
  ItalicBox.Caption := 'Italic';
  ItalicBox.OnClick := TokenChange;
  UnderlineBox := TCheckBox.Create(Self);
  UnderlineBox.Parent := ColorsPage;
  UnderlineBox.SetBounds(202, 140, 290, 24);
  UnderlineBox.Caption := 'Underline';
  UnderlineBox.OnClick := TokenChange;
  with TButton.Create(Self) do begin
    Parent := ColorsPage;
    Caption := 'Use the scheme''s style';
    SetBounds(202, 176, 190, 30);
    OnClick := ResetToken;
  end;
  PreviewCpp := TSynCppSyn.Create(Self);
  Preview := TSynEdit.Create(Self);
  Preview.AccessibleName := 'Editor color preview';
  Preview.Parent := ColorsPage;
  Preview.SetBounds(16, 218, 489, 146);
  Preview.Highlighter := PreviewCpp;
  Preview.ReadOnly := True;
  Preview.Gutter.Visible := False;
  Preview.RightEdge := -1;
  Preview.ScrollBars := ssNone;
  Preview.Font.Name := 'Consolas';
  Preview.Font.Size := 10;
  Preview.Lines.Text := PreviewText;
  TokenList.ItemIndex := 0;
  with TLabel.Create(Self) do begin
    Parent := Self;
    SetBounds(210, 426, 110, 22);
    Caption := 'Tabs  Ctrl+1-6';
    Hint := 'Jump to a settings tab by number.';
    ShowHint := True;
  end;
  with TButton.Create(Self) do begin
    Parent := Self;
    Caption := 'Defaults';
    SetBounds(12, 418, 94, 32);
    OnClick := DefaultsClick;
    Hint := 'Reset all tabs to defaults. Cancel discards the changes.';
    ShowHint := True;
  end;
  with TButton.Create(Self) do begin
    Parent := Self;
    Caption := 'Revert';
    SetBounds(114, 418, 84, 32);
    Hint := 'Undo changes on all tabs since opening this dialog.';
    ShowHint := True;
    OnClick := RevertClick;
  end;
  with TButton.Create(Self) do begin
    Parent := Self;
    Caption := 'OK';
    SetBounds(326, 418, 94, 32);
    Default := True;
    OnClick := Accept;
  end;
  with TButton.Create(Self) do begin
    Parent := Self;
    Caption := 'Cancel';
    SetBounds(432, 418, 94, 32);
    Cancel := True;
    ModalResult := mrCancel;
  end;
end;

procedure TOptionsDialog.SetValues(const Value: TPreferences);
  function Optional(N: Integer): String;
  begin
    if N = 0 then Result := '' else Result := IntToStr(N);
  end;
begin
  if Value.SystemStyle then Appearance.ItemIndex := 0
  else Appearance.ItemIndex := 1 + Ord(Value.Dark);
  Scheme.ItemIndex := Value.Scheme;
  Face.Text := Value.EditorFont;
  SizeEdit.Text := IntToStr(Value.EditorSize);
  TabEdit.Text := IntToStr(Value.EditorTab);
  PythonWidth.Text := IntToStr(Value.PythonTab);
  PySpaces.Checked := Value.PythonSpaces;
  PyEnabled.Checked := Value.UsePyright;
  NodeEdit.Text := Value.NodePath;
  ScriptEdit.Text := Value.PyrightPath;
  EdgeEdit.Text := IntToStr(Value.Ruler);
  IndentAuto.Checked := Value.AutoIndent;
  UseSpaces.Checked := Value.Spaces;
  Numbers.Checked := Value.LineNumbers;
  CurrentLine.Checked := Value.HighlightLine;
  AutoClose.Checked := Value.CloseBrackets;
  CompilerAdd.Text := Value.AddCompiler;
  DefaultCpp.Checked := Value.DefCpp;
  LinkerAdd.Text := Value.AddLinker;
  Pause.Checked := Value.ConsolePause;
  Capture.Checked := Value.CaptureOutput;
  Clangd.Checked := Value.UseClangd;
  CMake.Checked := Value.UseCMake;
  ClangdIndexBox.Checked := Value.ClangdIndex;
  ClangdExe.Text := Value.ClangdPath;
  CMakeExe.Text := Value.CMakePath;
  VcpkgDir.Text := Value.VcpkgPath;
  RecoveryTime.Text := IntToStr(Value.Recovery);
  Style.ItemIndex := Value.Style - 1;
  Bracket.ItemIndex := Value.Bracket;
  Indent.Text := Optional(Value.Indent);
  TabWidth.Text := Optional(Value.Tab);
  Limit.Text := Optional(Value.Limit);
  Braced.Checked := Value.BracedLists;
  OnSave.Checked := Value.FormatOnSave;
  FTokens := Value.Tokens;
  Preview.Font.Name := Value.EditorFont;
  ShowToken(nil);
end;

procedure TOptionsDialog.ChangeStyle(Sender: TObject);
begin
  if Appearance.ItemIndex > 0 then begin
    Scheme.ItemIndex := 13 + Appearance.ItemIndex;
    SchemeChange(Scheme);
  end;
end;

// Choosing a scheme sets every token, as in Delphi: the token changes start over.
procedure TOptionsDialog.SchemeChange(Sender: TObject);
begin
  FTokens := Default(TTokenStyles);
  ShowToken(nil);
end;

procedure TOptionsDialog.UpdatePreview;
begin
  if Scheme.ItemIndex >= 0 then ApplyPalette(Preview, PreviewCpp, Scheme.ItemIndex, FTokens);
end;

procedure TOptionsDialog.ShowToken(Sender: TObject);
var T: TTokenStyle;
begin
  UpdatePreview;
  if (TokenList.ItemIndex < 0) or (Scheme.ItemIndex < 0) then Exit;
  T := TokenStyle(Scheme.ItemIndex, TokenList.ItemIndex, FTokens);
  FShowing := True;
  try
    Fore.Selected := T.Foreground;
    Back.Selected := T.Background;
    BoldBox.Checked := fsBold in T.Style;
    ItalicBox.Checked := fsItalic in T.Style;
    UnderlineBox.Checked := fsUnderline in T.Style;
  finally FShowing := False end;
end;

procedure TOptionsDialog.TokenChange(Sender: TObject);
var T: TTokenStyle; None: TTokenStyles; I: Integer;
begin
  I := TokenList.ItemIndex;
  if FShowing or (I < 0) or (Scheme.ItemIndex < 0) then Exit;
  T.Foreground := Fore.Selected;
  T.Background := Back.Selected;
  T.Style := [];
  if BoldBox.Checked then Include(T.Style, fsBold);
  if ItalicBox.Checked then Include(T.Style, fsItalic);
  if UnderlineBox.Checked then Include(T.Style, fsUnderline);
  // The scheme's own style is no change.
  None := Default(TTokenStyles);
  if FormatTokenStyle(T) = FormatTokenStyle(TokenStyle(Scheme.ItemIndex, I, None)) then FTokens[I] := ''
  else FTokens[I] := FormatTokenStyle(T);
  UpdatePreview;
end;

procedure TOptionsDialog.ResetToken(Sender: TObject);
begin
  if TokenList.ItemIndex < 0 then Exit;
  FTokens[TokenList.ItemIndex] := '';
  ShowToken(nil);
end;

procedure TOptionsDialog.DefaultsClick(Sender: TObject);
var Value: TPreferences;
begin
  Value.Defaults;
  SetValues(Value);
end;

procedure TOptionsDialog.RevertClick(Sender: TObject);
begin
  SetValues(FOriginal);
end;

procedure TOptionsDialog.CategoryKey(Sender: TObject; var Key: Word; Shift: TShiftState);
begin
  if (Shift <> [ssCtrl]) or (Key < VK_1) or (Key >= VK_1 + Pages.PageCount) then Exit;
  Pages.SetFocus;
  Pages.ActivePageIndex := Key - VK_1;
  Key := 0;
end;

function PathText(Field: TEdit): String;
begin
  Result := Trim(Field.Text);
  if (Length(Result) >= 2) and (Result[1] = '"') and (Result[Length(Result)] = '"') then
    Result := Copy(Result, 2, Length(Result) - 2);
end;

procedure TOptionsDialog.BrowsePath(Sender: TObject);
var Field: TEdit; Path: String;
begin
  Field := TEdit(TButton(Sender).Tag);
  if Field = VcpkgDir then begin
    if SelectDirectory('Select the vcpkg folder', PathText(Field), Path) then Field.Text := Path;
  end else
    with TOpenDialog.Create(Self) do try
      Title := 'Select ' + Field.AccessibleName;
      if Field = ScriptEdit then Filter := 'Pyright (langserver.index.js)|langserver.index.js'
      else Filter := 'Executable (*.exe)|*.exe';
      Options := Options + [ofFileMustExist, ofPathMustExist, ofNoChangeDir];
      if FileExists(PathText(Field)) then FileName := PathText(Field);
      if Execute then Field.Text := FileName;
    finally Free end;
  Field.SetFocus;
end;

procedure TOptionsDialog.Accept(Sender: TObject);
  procedure Invalid(Field: TEdit; const S: String);
  begin
    Pages.ActivePage := TTabSheet(Field.Parent);
    MessageDlg(Field.AccessibleName + LineEnding + S, mtError, [mbOK], 0);
    Field.SetFocus;
    Field.SelectAll;
    Abort;
  end;
  function Tool(Field: TEdit): String;
  begin
    Result := PathText(Field);
    if (Result <> '') and (not FileExists(Result) or not SameText(ExtractFileExt(Result), '.exe')) then
      Invalid(Field, 'Choose an existing executable or leave this path empty.');
    if Result <> '' then Result := ExpandFileName(Result);
  end;
  function Number(Field: TEdit; Max: Integer; Min: Integer = 0): Integer;
  begin
    if (Min = 0) and (Trim(Field.Text) = '') then Exit(0);
    Result := StrToIntDef(Field.Text, -1);
    if (Result < Math.Max(Min, 1)) or (Result > Max) then begin
      if Min = 0 then Invalid(Field, Format('Enter 1 to %d or leave this setting blank.', [Max]))
      else Invalid(Field, Format('Enter a number from %d to %d.', [Min, Max]));
    end;
  end;
begin
  FOptions.SystemStyle := Appearance.ItemIndex = 0;
  FOptions.Dark := Appearance.ItemIndex = 2;
  FOptions.Scheme := Scheme.ItemIndex;
  FOptions.EditorFont := Trim(Face.Text);
  if FOptions.EditorFont = '' then FOptions.EditorFont := 'Consolas';
  FOptions.EditorSize := Number(SizeEdit, 72, 6);
  FOptions.EditorTab := Number(TabEdit, 32, 1);
  FOptions.PythonTab := Number(PythonWidth, 32, 1);
  FOptions.PythonSpaces := PySpaces.Checked;
  FOptions.UsePyright := PyEnabled.Checked;
  FOptions.NodePath := PathText(NodeEdit);
  FOptions.PyrightPath := PathText(ScriptEdit);
  if FOptions.UsePyright then begin
    FOptions.NodePath := Tool(NodeEdit);
    if (FOptions.PyrightPath <> '') and (not FileExists(FOptions.PyrightPath) or
      not SameText(ExtractFileName(FOptions.PyrightPath), 'langserver.index.js')) then
      Invalid(ScriptEdit, 'Choose the installed Pyright langserver.index.js or leave this blank.');
    if FOptions.PyrightPath <> '' then FOptions.PyrightPath := ExpandFileName(FOptions.PyrightPath);
  end;
  if Trim(EdgeEdit.Text) = '0' then FOptions.Ruler := 0 else FOptions.Ruler := Number(EdgeEdit, 1000);
  FOptions.AutoIndent := IndentAuto.Checked;
  FOptions.Spaces := UseSpaces.Checked;
  FOptions.LineNumbers := Numbers.Checked;
  FOptions.HighlightLine := CurrentLine.Checked;
  FOptions.CloseBrackets := AutoClose.Checked;
  FOptions.AddCompiler := Trim(CompilerAdd.Text);
  FOptions.DefCpp := DefaultCpp.Checked;
  FOptions.AddLinker := Trim(LinkerAdd.Text);
  FOptions.ConsolePause := Pause.Checked;
  FOptions.CaptureOutput := Capture.Checked;
  FOptions.UseClangd := Clangd.Checked;
  FOptions.UseCMake := CMake.Checked;
  FOptions.ClangdIndex := ClangdIndexBox.Checked;
  // A stale, disabled tool on a removable drive must not block editing unrelated settings.
  FOptions.ClangdPath := PathText(ClangdExe);
  if FOptions.UseClangd or (FOptions.ClangdPath <> FOriginal.ClangdPath) then
    FOptions.ClangdPath := Tool(ClangdExe);
  FOptions.CMakePath := PathText(CMakeExe);
  if FOptions.UseCMake or (FOptions.CMakePath <> FOriginal.CMakePath) then
    FOptions.CMakePath := Tool(CMakeExe);
  FOptions.VcpkgPath := PathText(VcpkgDir);
  if FOptions.VcpkgPath <> '' then begin
    if not IsVcpkgRoot(FOptions.VcpkgPath) then
      Invalid(VcpkgDir, 'Choose a folder containing vcpkg.exe and the vcpkg CMake toolchain.');
    FOptions.VcpkgPath := ExpandFileName(FOptions.VcpkgPath);
  end;
  FOptions.Recovery := StrToIntDef(RecoveryTime.Text, -1);
  if (FOptions.Recovery <> 0) and ((FOptions.Recovery < 5) or (FOptions.Recovery > 86400)) then
    Invalid(RecoveryTime, 'Use 0 or an interval of 5 to 86400 seconds.');
  FOptions.Style := Style.ItemIndex + 1;
  FOptions.Bracket := Bracket.ItemIndex;
  FOptions.Indent := Number(Indent, 32);
  FOptions.Tab := Number(TabWidth, 32);
  FOptions.Limit := Number(Limit, 1000);
  FOptions.BracedLists := Braced.Checked;
  FOptions.FormatOnSave := OnSave.Checked;
  FOptions.Tokens := FTokens;
  ModalResult := mrOK;
end;

function TOptionsDialog.Edit(var Value: TPreferences; Page: Integer): Boolean;
var I: Integer;
begin
  FOriginal := Value;
  FOptions := Value;
  SetValues(Value);
  // Give every page's controls a window now, so automation and keyboard users can reach them.
  for I := 0 to Pages.PageCount - 1 do Pages.Pages[I].HandleNeeded;
  Pages.ActivePageIndex := Page;
  if Page = 2 then Caption := 'Editor Options';
  Result := ShowModal = mrOK;
  if Result then Value := FOptions;
end;

end.
