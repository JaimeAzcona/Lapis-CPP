// SPDX-License-Identifier: GPL-2.0-or-later
program EditorTests;

{$mode delphi}{$H+}{$codepage utf8}{$modeswitch nestedprocvars}

uses Interfaces, AskTests, LazUTF8, Math, Variants, ComObj, ActiveX, PythonDebugEditorTests, PythonDebugRunner, PythonFolderWatch, LclPythonOptions, CMakeSupport, CompilerProfile, Windows, ShellApi, JwaTlHelp32, Process, ExtCtrls, LclPrompt, PyrightSupport, PythonEnvironment, PythonProject, LclPythonFold, SynEditTypes, SyncBenchmark, LspTestPeer, LspManager, LspSession, LspLifecycle, Forms, SysUtils, Classes, ComCtrls, StdCtrls, Controls, LCLType, SynEditKeyCmds, Graphics, LclPalette, LapisTheme, LclEditor, FpcFiles, ClangdSupport, FormatSupport, FolderSearch, LclMain, GitPanel, LclOptions, DevProject, ProjectTypes, LclSearch, Menus, LclDebugState, Recovery, SynEditHighlighterFoldBase, SynGutterCodeFolding, LclCppFold, SynEdit, LclDarkPaint, LclCPU, DebugReader, StrUtils, LclHistory, IniFiles, LclCodeIns, SynHighlighterCpp, LspEditPlan, LclEditPreview, LclLanguage, LclShortcuts, LclFilePicker, LclExternalTools, LclFileProperties, LclTodo, LMessages, fpjson, jsonparser, EditorPositions, LclSpiderweb, SpiderWorker, SpiderStructure, SyncObjs, LclTerminal, SpiderLifecycleTests, LanguageGuardTests, ResultListTests;

var
  Host: TForm;
  Tabs: TPageControl;
  E: TEditor;
  Path: String;
  Failures: Integer;

procedure Check(OK: Boolean; const Name: String);
begin
  if not OK then begin
    Inc(Failures);
    WriteLn('FAIL ', Name);
  end else WriteLn('PASS ', Name);
end;

procedure RoundTrip(const Name, Data: String);
var
  B, Output: TBytes;
begin
  TFile.WriteAllBytes(Path, BytesOf(Data));
  B := TFile.ReadAllBytes(Path);
  E := TEditor.Create(Tabs);
  try
    E.PageControl := Tabs;
    E.OpenFile(Path);
    Check(not E.ChangedOnDisk, Name + ' initial disk state');
    E.Save(Path);
    Output := TFile.ReadAllBytes(Path);
    Check((Length(B) = Length(Output)) and
      ((Length(B) = 0) or CompareMem(@B[0], @Output[0], Length(B))), Name);
    Check(not E.ChangedOnDisk, Name + ' saved disk state');
    TFile.WriteAllBytes(Path, BytesOf('external change'));
    Check(E.ChangedOnDisk, Name + ' external edit detected');
  finally E.Free end;
end;

// Menu item by caption path such as 'File|Close' ('&' and '...' ignored), so new
// menu entries do not shift the items the tests click.
function MenuPath(const Path: String): TMenuItem;
  function Plain(const S: String): String;
  begin
    Result := StringReplace(StringReplace(S, '&', '', [rfReplaceAll]), '...', '', [rfReplaceAll]);
    // A tab starts a shortcut shown in the caption only.
    if Pos(#9, Result) > 0 then Result := Copy(Result, 1, Pos(#9, Result) - 1);
  end;
var Parts: TStringArray; Part: String; I: Integer; Found: Boolean;
begin
  Result := MainForm.MainMenu.Items;
  Parts := Path.Split(['|']);
  for Part in Parts do begin
    Found := False;
    for I := 0 to Result.Count - 1 do
      if SameText(Plain(Result.Items[I].Caption), Part) then begin
        Result := Result.Items[I];
        Found := True;
        Break;
      end;
    if not Found then raise Exception.Create('No menu item ' + Path);
  end;
end;
procedure TestTokenStyles; forward;

procedure TestPalettes;
var I, J: Integer; Complete: Boolean;
begin
  E := TEditor.Create(Tabs);
  try
    E.PageControl := Tabs;
    for I := Low(SchemeNames) to High(SchemeNames) do begin
      Complete := True;
      for J := 1 to 22 do Complete := Complete and (PaletteEntry(I, J) <> '');
      E.SetScheme(I);
      Check(Complete, 'palette ' + SchemeNames[I]);
    end;
    Check(E.Text.Color = $002E1A0F, 'Lapis Dark background');
    E.SetTheme(False);
    Check((E.Text.Color = clWhite) and (PaletteEntry(14, 11) = '$00913D0B, clNone, 1, 0, 0'),
      'Lapis Light background and keyword');
  finally E.Free end;
  TestTokenStyles;
end;

// Editor Options > Colors: Delphi's "fg, bg, bold, italic, underline" per token, over the scheme.
procedure TestTokenStyles;
var T: TTokenStyle; Tokens: TTokenStyles; P: TPreferences; Ini: String; Lines: TStringList;
begin
  Check(ParseTokenStyle('$00913D0B, clNone, 1, 0, 0', T) and (T.Foreground = $00913D0B) and (T.Background = clNone) and
    (T.Style = [fsBold]), 'Delphi token style parsed');
  Check(FormatTokenStyle(T) = '$00913D0B, clNone, 1, 0, 0', 'and written back the same way ' + FormatTokenStyle(T));
  Check(ParseTokenStyle('clRed, clWhite, 0, 1, 1', T) and (T.Foreground = clRed) and (T.Style = [fsItalic, fsUnderline]),
    'named colors and other styles');
  Check(not ParseTokenStyle('nonsense, clNone, 0, 0, 0', T) and not ParseTokenStyle('clRed, clNone, 0', T) and
    not ParseTokenStyle('clRed, clNone, 2, 0, 0', T), 'damaged styles refused');
  Tokens := Default(TTokenStyles);
  Tokens[1] := '$000000FF, clNone, 0, 0, 1';  // Comment
  Tokens[7] := 'clNone, $00123456, 0, 0, 0';  // Space: the editor background
  Tokens[6] := 'broken';                      // Reserved word: back to the scheme
  E := TEditor.Create(Tabs);
  try
    E.PageControl := Tabs;
    E.SetScheme(14, Tokens);
    with (E.Text.Highlighter as TSynLapisCppSyn).Cpp do
      Check((CommentAttri.Foreground = $000000FF) and (CommentAttri.Style = [fsUnderline]) and
        (KeyAttri.Foreground = $00913D0B) and (KeyAttri.Style = [fsBold]), 'token changes over Lapis Light');
    Check(E.Text.Color = $00123456, 'a Space change sets the editor background');
    E.SetScheme(14);
    Check(((E.Text.Highlighter as TSynLapisCppSyn).Cpp.CommentAttri.Style <> [fsUnderline]) and (E.Text.Color = clWhite),
      'the scheme alone drops the changes');
  finally E.Free end;
  // Saved in [Editor.TokenStyles]; a cleared change removes its key; damaged values are ignored.
  Ini := GetTempDir + 'lapis-tokens.ini';
  DeleteFile(Ini);
  P.Defaults;
  P.Tokens := Tokens;
  P.Tokens[6] := '';
  P.Save(Ini);
  P.Read(Ini);
  Check((P.Tokens[1] = Tokens[1]) and (P.Tokens[7] = Tokens[7]) and (P.Tokens[6] = '') and (P.Tokens[0] = ''),
    'token styles round-trip through devcpp.ini');
  Lines := TStringList.Create;
  try
    Lines.LoadFromFile(Ini);
    Check((Lines.IndexOf('[Editor.TokenStyles]') >= 0) and (Lines.IndexOf('Comment=$000000FF, clNone, 0, 0, 1') >= 0),
      'Delphi''s key names and value form');
    Lines.Add('ReservedWord=clBogus, clNone, 1, 0, 0');
    Lines.SaveToFile(Ini);
    P.Read(Ini);
    Check(P.Tokens[6] = '', 'a damaged entry falls back to the scheme');
    P.Tokens[1] := '';
    P.Save(Ini);
    Lines.LoadFromFile(Ini);
    Check(Lines.IndexOf('Comment=$000000FF, clNone, 0, 0, 1') < 0, 'a cleared change leaves no key');
  finally Lines.Free end;
  DeleteFile(Ini);
end;

procedure Edit;
var
  Line, Offset: Integer;
  Prefix: UTF8String;
begin
  Prefix := 'é中😀';
  E := TEditor.Create(Tabs);
  try
    E.PageControl := Tabs;
    E.Text.Text := Prefix + 'name';
    E.Text.ClearUndo;
    Check(E.SetLspCaret(0, 4) and (E.Text.LogicalCaretXY.X = 10), 'UTF-16 to logical caret');
    Check(E.LspCaret(Line, Offset) and (Line = 0) and (Offset = 4), 'editor to UTF-16');
    Check(not E.SetLspCaret(0, 3), 'split surrogate refused');
    E.Text.SelText := 'new_';
    Check(E.Text.Lines[0] = Prefix + 'new_name', 'insert after emoji');
    E.Text.Undo;
    Check(E.Text.Lines[0] = Prefix + 'name', 'undo');
    E.Text.Redo;
    Check(E.Text.Lines[0] = Prefix + 'new_name', 'redo');
    E.SetTheme(True);
    Check(E.Text.Color = $002E1A0F, 'dark palette');
    E.SetTheme(False);
    Check(E.Text.Color = $00FFFFFF, 'light palette');
  finally E.Free end;
end;

procedure EditorSearch;
var
  S: TSearchSettings;
  Lines: array of Integer;
  N: Integer;
  Raised: Boolean;
  function Next: Integer;
  begin
    Result := 0;
    if RunSearch(E.Text, S, False, False) = 1 then Result := E.Text.BlockBegin.Y;
  end;
begin
  E := TEditor.Create(Tabs);
  try
    E.PageControl := Tabs;
    E.Text.Text := 'int foo;'#10'Foo bar;'#10'int food;'#10'foo();';
    S := Default(TSearchSettings);
    S.Find := 'foo';
    E.Text.LogicalCaretXY := Point(1, 1);
    Lines := nil;
    repeat
      N := Next;
      if N > 0 then Lines := Lines + [N];
    until (N = 0) or (Length(Lines) > 5);
    Check((Length(Lines) = 4) and (Lines[0] = 1) and (Lines[1] = 2) and (Lines[2] = 3) and (Lines[3] = 4),
      'find continues forward without wrapping');
    S.MatchCase := True;
    S.WholeWord := True;
    S.EntireScope := True;
    Check((Next = 1) and (E.Text.SelText = 'foo'), 'case and whole word, entire scope');
    S.EntireScope := False;
    Check(Next = 4, 'whole word skips Foo and food');
    S.Backward := True;
    E.Text.LogicalCaretXY := Point(1, 4);
    Check(Next = 1, 'backward search');
    S := Default(TSearchSettings);
    S.Find := 'Foo';
    S.Replace := 'Baz';
    S.MatchCase := True;
    E.Text.LogicalCaretXY := Point(1, 2);
    E.Text.BlockBegin := Point(1, 2);
    E.Text.BlockEnd := Point(4, 2);
    Check((RunSearch(E.Text, S, True, False) = 1) and (E.Text.Lines[1] = 'Baz bar;'), 'replace selected match');
    S.Find := 'int';
    S.Replace := 'long';
    S.SelectedOnly := True;
    E.Text.BlockBegin := Point(1, 1);
    E.Text.BlockEnd := Point(9, 2);
    Check((RunSearch(E.Text, S, True, True) = 1) and (E.Text.Lines[0] = 'long foo;') and
      (E.Text.Lines[2] = 'int food;'), 'replace all in selection only');
    S := Default(TSearchSettings);
    S.Find := 'foo';
    S.Replace := 'x';
    S.WholeWord := True;
    S.EntireScope := True;
    Check((RunSearch(E.Text, S, True, True) = 2) and (E.Text.Lines[0] = 'long x;') and
      (E.Text.Lines[3] = 'x();') and (E.Text.Lines[2] = 'int food;'), 'replace all whole words');
    Raised := False;
    S.Find := '';
    try RunSearch(E.Text, S, False, False) except Raised := True end;
    Check(Raised, 'blank search refused');
    S.Find := 'lapis_missing';
    E.Text.LogicalCaretXY := Point(2, 2);
    Check((RunSearch(E.Text, S, False, False) = 0) and (E.Text.LogicalCaretXY.X = 2) and
      (E.Text.LogicalCaretXY.Y = 2) and not E.Text.SelAvail, 'missing text keeps the caret');
    E.Text.Text := TFile.ReadAllText(ExtractFilePath(ParamStr(0)) + '..\..\..\Templates\ConsoleApp_cpp.txt');
    S := Default(TSearchSettings);
    S.Find := 'return 0';
    S.Replace := 'return 7';
    S.EntireScope := True;
    E.Text.LogicalCaretXY := Point(1, E.Text.Lines.Count);
    N := RunSearch(E.Text, S, True, True);
    Check((N = 1) and (Pos(#9'return 7;', E.Text.Text) > 0), 'replace all in the console template: ' + IntToStr(N));
    E.Text.Text := UTF8String('é foo 中 foo');
    S := Default(TSearchSettings);
    S.Find := 'foo';
    E.Text.LogicalCaretXY := Point(1, 1);
    Check((Next = 1) and (Next = 1) and (E.Text.BlockBegin.X = 12) and (E.Text.SelText = 'foo'),
      'UTF-8 byte positions');
  finally E.Free end;
end;

procedure Formatting;
var
  Style, Input, Err: String;
  Ed: TEditor;
begin
  Style := ExtractFilePath(Path) + '.clang-format';
  Input := UTF8String('// café 😀'#13#10'int main(){return 42;}'#13#10);
  TFile.WriteAllText(Path, Input);
  TFile.WriteAllText(Style, 'BasedOnStyle: LLVM'#10'IndentWidth: 8'#10'AllowShortFunctionsOnASingleLine: None'#10);
  Ed := TEditor.Create(Tabs);
  try
    Ed.PageControl := Tabs;
    Ed.OpenFile(Path);
    Ed.SetLspCaret(1, 11);
    Check(ClangFormatEditor(Ed, Err), 'format project style ' + Err);
    Check((Ed.Text.Lines.Count >= 4) and (Ed.Text.Lines[2] = '        return 42;') and
      (Ed.Text.Lines[0] = UTF8String('// café 😀')), 'indent and UTF-8');
    Check(Ed.Text.LogicalCaretXY.Y = 3, 'formatter cursor');
    Check(TFile.ReadAllText(Path) = Input, 'format on buffer only');
    Ed.Text.Undo;
    Check(Ed.Text.Lines[1] = 'int main(){return 42;}', 'one undo');
    TFile.WriteAllText(Style, 'InvalidOption: 999');
    Check(not ClangFormatEditor(Ed, Err) and (Err <> '') and
      (Ed.Text.Lines[1] = 'int main(){return 42;}'), 'invalid style preserves buffer');
  finally
    Ed.Free;
    SysUtils.DeleteFile(Style);
  end;
end;

type
  TClangdTests = class
    Name, Buffer: String;
    Answers: Integer;
    function Read(const FileName: String; out Text: String): Boolean;
    procedure Location(const FileName: String; Line, Col: Integer);
    procedure Completion(const Items: TClangdCompletionItems; Incomplete: Boolean);
    procedure Signature(const Labels: TArray<String>);
    procedure References(const Items: TClangdLocations; const Error: String);
    procedure Rename(const Changes: TClangdWorkspaceEdit; const Error: String);
    procedure Run;
  end;

function TClangdTests.Read(const FileName: String; out Text: String): Boolean;
begin
  Result := SameText(FileName, Name);
  Text := Buffer;
end;

procedure TClangdTests.Location(const FileName: String; Line, Col: Integer);
begin
  Check(SameText(FileName, Name) and (Line = 2) and (Col = 5), 'definition');
  Inc(Answers);
end;

procedure TClangdTests.Completion(const Items: TClangdCompletionItems; Incomplete: Boolean);
var Item: TClangdCompletionItem; Found: Boolean;
begin
  Found := False;
  for Item in Items do if Item.Name = 'height' then Found := True;
  Check(Found, 'member completion');
  Inc(Answers);
end;

procedure TClangdTests.Signature(const Labels: TArray<String>);
begin
  Check((Length(Labels) > 0) and (Pos('scale(int x)', Labels[0]) > 0), 'signature help');
  Inc(Answers);
end;

procedure TClangdTests.References(const Items: TClangdLocations; const Error: String);
begin
  Check((Error = '') and (Length(Items) = 2) and (Items[0].Line = 2) and
    (Items[1].Line = 3), 'references in source order');
  Inc(Answers);
end;

procedure TClangdTests.Rename(const Changes: TClangdWorkspaceEdit; const Error: String);
begin
  Check((Error = '') and (Length(Changes) = 1) and (Length(Changes[0].Edits) = 2)
    and (Changes[0].Edits[0].NewText = 'doubleValue'), 'workspace edit');
  Inc(Answers);
end;

procedure TClangdTests.Run;
var
  Server: TClangd;
  Deadline: QWord;
  Call: String;
begin
  Name := ExtractFilePath(ParamStr(0)) + 'language.cpp';
  Call := 'int main(){ Shape s; return scale(s.height); }';
  Buffer := 'struct Shape { int height; };'#10'int scale(int x){ return x*2; }'#10 + Call;
  Server := TClangd.Create;
  try
    Server.ServerPath := ExpandFileName('third_party\toolchains\llvm-mingw\bin\clangd.exe');
    Server.ReadBuffer := Read;
    Server.DocumentOpened(Name);
    Deadline := GetTickCount64 + 15000;
    while (Server.StatusText(Name) <> 'clangd: no problems') and (GetTickCount64 < Deadline) do begin
      Application.ProcessMessages;
      Sleep(10);
    end;
    Check(Server.StatusText(Name) = 'clangd: no problems', 'initial diagnostics');
    Check(Server.FindDefinition(Name, 3, Pos('scale', Call), False, Location), 'definition request');
    Check(Server.Complete(Name, 3, Pos('height', Call), Completion), 'completion request');
    Check(Server.SignatureHelp(Name, 3, Pos('s.height', Call), Signature), 'signature request');
    Check(Server.References(Name, 3, Pos('scale', Call), References), 'references request');
    Check(Server.Rename(Name, 3, Pos('scale', Call), 'doubleValue', Rename), 'rename request');
    Deadline := GetTickCount64 + 10000;
    while (Answers < 5) and (GetTickCount64 < Deadline) do begin
      Application.ProcessMessages;
      Sleep(10);
    end;
    Check(Answers = 5, 'all five callbacks exactly once');
    Server.DocumentClosed(Name);
  finally Server.Free end;
end;

type
  TSearchTests = class
    Matches, Count, LastColumn: Integer;
    procedure Batch(const Hits: TArray<TFolderSearchHit>; Final: Boolean; Total, Files: Integer; const Note: String);
    procedure Wait;
    procedure Run;
  end;

procedure TSearchTests.Batch(const Hits: TArray<TFolderSearchHit>; Final: Boolean; Total, Files: Integer; const Note: String);
begin
  Inc(Matches, Length(Hits));
  if Length(Hits) > 0 then LastColumn := Hits[0].Col;
  if Final then begin
    Inc(Count);
    Check((Note = '') and (Total = Matches) and (Files = 1), 'complete search batch');
  end;
end;

procedure TSearchTests.Wait;
var Deadline: QWord;
begin
  Deadline := GetTickCount64 + 5000;
  while FolderSearchRunning and (GetTickCount64 < Deadline) do begin
    Application.ProcessMessages;
    Sleep(5);
  end;
  Check(not FolderSearchRunning, 'search worker exit');
end;

procedure TSearchTests.Run;
var Opt: TFolderSearchOptions;
begin
  OnSearchBatch := Batch;
  try
    TFile.WriteAllBytes(Path, BytesOf(UTF8String('😀 Écho échos écho')));
    TFile.WriteAllBytes(Path + '.cpp', BytesOf('écho'#0'echo'));
    TFile.WriteAllBytes(Path + '.log', BytesOf('écho'));
    Opt := Default(TFolderSearchOptions);
    Opt.Text := UTF8String('écho');
    Opt.WholeWord := True;
    Opt.Folder := ExtractFileDir(Path);
    Opt.Masks := '*.cpp';
    StartFolderSearch(Opt);
    Wait;
    Check((Matches = 2) and (LastColumn = 4) and (Count = 1), 'folder masks, binary skip, whole words and UTF-16 offsets');
    Matches := 0;
    Opt.Files := [Path];
    Opt.HasText := [True];
    Opt.Texts := [UTF8String('Écho écho')];
    Opt.MatchCase := True;
    StartFolderSearch(Opt);
    StopFolderSearch;
    StartFolderSearch(Opt);
    Wait;
    Check((Matches = 1) and (LastColumn = 6) and (Count = 2), 'cancel, restart and case-sensitive unsaved buffer');
  finally OnSearchBatch := nil end;
end;

procedure SaveOptions(const D: String);
var P: TDevProject; A: TCompilerOptionsValues; ProjectPath, Data: String; Refused: Boolean;
begin
  ProjectPath := D + 'LegacyProject.dev';
  Data := TFile.ReadAllText(ProjectPath) + LineEnding + '[Other]' + LineEnding + 'Keep = 123' + LineEnding;
  TFile.WriteAllText(ProjectPath, Data);
  P := TDevProject.Create(ProjectPath);
  try
    A := Copy(P.Options.CompilerOptions);
    A[8] := 18;
    P.SaveSettings(A, '-DFLAG=42', '-Wall', '', 'one two');
  finally P.Free end;
  P := TDevProject.Create(ProjectPath);
  try
    Check((P.Options.CompilerOptions[8] = 18) and (P.Options.CompilerCmd = '-DFLAG=42') and
      (P.Options.CppCompilerCmd = '-Wall') and (P.Options.CmdLineArgs = 'one two') and
      (Pos('Keep = 123', TFile.ReadAllText(ProjectPath)) > 0), 'save and reopen project options');
    Data := TFile.ReadAllText(ProjectPath) + ';external change' + LineEnding;
    TFile.WriteAllText(ProjectPath, Data);
    Refused := False;
    try P.SaveSettings(A, '', '', '', '') except on E: Exception do Refused := True end;
    Check(Refused and (TFile.ReadAllText(ProjectPath) = Data), 'project changed externally');
  finally P.Free end;
end;

// M3.4: the edit planner and WorkspaceEdit reader, without a server.
type
  TPlanTests = class
    A, B: String;
    Version: Integer;
    Problem: String;
    function Source(const FileName: String): TEditSource;
    procedure Run;
  end;

function TPlanTests.Source(const FileName: String): TEditSource;
begin
  Result := Default(TEditSource);
  Result.Version := Version;
  if SameFileName(FileName, 'C:\fixture\b.py') then Result.Problem := Problem;
  if SameFileName(FileName, 'C:\fixture\a.py') then Result.Lines := SplitLines(A)
  else Result.Lines := SplitLines(B);
end;

function Edit1(Line, Char, EndLine, EndChar: Integer; const NewText: String): TLspTextEdit;
begin
  Result.StartLine := Line; Result.StartChar := Char; Result.EndLine := EndLine; Result.EndChar := EndChar;
  Result.NewText := NewText;
end;

function Files(const Name: String; Version: Integer; const Edits: array of TLspTextEdit): TLspFileEdits;
var I: Integer;
begin
  Result.FileName := Name;
  Result.Version := Version;
  SetLength(Result.Edits, Length(Edits));
  for I := 0 to High(Edits) do Result.Edits[I] := Edits[I];
end;

procedure TPlanTests.Run;
var Plan, Other: TEditPlan; M: String; W: TLspWorkspaceEdit; J: TJSONData;
  function Parse(const Text: String): String;
  begin
    J := GetJSON(Text);
    try Result := ParseWorkspaceEdit(J, W) finally J.Free end;
  end;
begin
  A := 'é = foo + foo'#10'foo()'#10;
  B := 'from a import foo'#10;
  Version := 3;
  // Server order is not document order; é is one UTF-16 unit and two UTF-8 bytes.
  M := PlanWorkspaceEdit([Files('C:\fixture\a.py', 3, [Edit1(1, 11, 1, 14, 'bar'), Edit1(2, 1, 2, 4, 'bar'), Edit1(1, 5, 1, 8, 'bar')]),
    Files('C:\fixture\b.py', -1, [Edit1(1, 15, 1, 18, 'bar')])], lpeUtf16, Source, 'foo', 'bar', Plan);
  Check((M = '') and (Length(Plan) = 2) and (PlanEditCount(Plan) = 4) and (Plan[0].Edits[0].StartX = 6) and
    (Plan[0].Edits[1].StartX = 12) and (Plan[0].Edits[2].Line = 2) and (Plan[0].Edits[0].OldText = 'foo') and
    (Plan[0].Edits[0].Context = 'é = foo + foo'), 'plan: multi-file rename sorted, UTF-16 columns converted ' + M);
  M := PlanWorkspaceEdit([Files('C:\fixture\a.py', -1, [Edit1(1, 5, 1, 8, 'bar')]),
    Files('C:\fixture\a.py', -1, [Edit1(1, 11, 1, 14, 'bar')])], lpeUtf16, Source, 'foo', 'bar', Other);
  Check((M = '') and (Length(Other) = 1) and (Length(Other[0].Edits) = 2), 'plan: entries for one file merge');
  Check(SamePlan(Plan, Plan) and not SamePlan(Plan, Other), 'plan comparison');
  M := PlanWorkspaceEdit([Files('C:\fixture\a.py', -1, [Edit1(1, 5, 1, 8, 'x'), Edit1(1, 7, 1, 10, 'y')])], lpeUtf16, Source, '', '', Plan);
  Check(ContainsText(M, 'overlapping') and (Plan = nil), 'plan: overlapping ranges rejected');
  M := PlanWorkspaceEdit([Files('C:\fixture\a.py', -1, [Edit1(1, 5, 1, 5, 'x'), Edit1(1, 5, 1, 5, 'y')])], lpeUtf16, Source, '', '', Plan);
  Check(ContainsText(M, 'overlapping'), 'plan: two insertions at one position rejected');
  M := PlanWorkspaceEdit([Files('C:\fixture\a.py', -1, [Edit1(1, 5, 1, 8, 'x'), Edit1(1, 8, 1, 8, 'y')])], lpeUtf16, Source, '', '', Plan);
  Check(M = '', 'plan: adjacent edits accepted ' + M);
  M := PlanWorkspaceEdit([Files('C:\fixture\a.py', -1, [Edit1(9, 1, 9, 2, 'x')])], lpeUtf16, Source, '', '', Plan);
  Check(ContainsText(M, 'range outside'), 'plan: line beyond the text rejected');
  M := PlanWorkspaceEdit([Files('C:\fixture\a.py', -1, [Edit1(2, 1, 2, 40, 'x')])], lpeUtf16, Source, '', '', Plan);
  Check(ContainsText(M, 'range outside'), 'plan: column beyond the line rejected');
  M := PlanWorkspaceEdit([Files('C:\fixture\a.py', -1, [Edit1(1, 8, 1, 5, 'x')])], lpeUtf16, Source, '', '', Plan);
  Check(ContainsText(M, 'range outside'), 'plan: reversed range rejected');
  A := '😀x'#10;
  M := PlanWorkspaceEdit([Files('C:\fixture\a.py', -1, [Edit1(1, 2, 1, 3, 'x')])], lpeUtf16, Source, '', '', Plan);
  Check(ContainsText(M, 'range outside'), 'plan: split surrogate pair rejected');
  M := PlanWorkspaceEdit([Files('C:\fixture\a.py', -1, [Edit1(1, 3, 1, 4, 'y')])], lpeUtf16, Source, '', '', Plan);
  Check((M = '') and (Plan[0].Edits[0].StartX = 5) and (Plan[0].Edits[0].OldText = 'x'), 'plan: column after a surrogate pair');
  A := 'one'#10'two'#10'three'#10;
  M := PlanWorkspaceEdit([Files('C:\fixture\a.py', -1, [Edit1(1, 2, 3, 3, '-')])], lpeUtf16, Source, '', '', Plan);
  Check((M = '') and (Plan[0].Edits[0].OldText = 'ne'#10'two'#10'th'), 'plan: multi-line range text');
  M := PlanWorkspaceEdit([Files('C:\fixture\a.py', 2, [Edit1(1, 1, 1, 2, 'x')])], lpeUtf16, Source, '', '', Plan);
  Check(ContainsText(M, 'changed after the server'), 'plan: stale document version rejected');
  M := PlanWorkspaceEdit([Files('C:\fixture\a.py', -1, [Edit1(1, 1, 1, 4, 'bar')])], lpeUtf16, Source, 'two', 'bar', Plan);
  Check(ContainsText(M, 'not a rename of two'), 'plan: rename edit over other text rejected');
  Problem := 'b.py has unsaved changes that the language server has not seen.';
  M := PlanWorkspaceEdit([Files('C:\fixture\a.py', -1, [Edit1(1, 1, 1, 2, 'x')]), Files('C:\fixture\b.py', -1, [Edit1(1, 1, 1, 2, 'x')])],
    lpeUtf16, Source, '', '', Plan);
  Check((M = Problem) and (Plan = nil), 'plan: an unavailable target refuses the whole edit');
  M := PlanWorkspaceEdit([Files('untitled:Untitled-1', -1, [Edit1(1, 1, 1, 2, 'x')])], lpeUtf16, Source, '', '', Plan);
  Check(ContainsText(M, 'not a local file'), 'plan: non-file resource rejected');
  Check((Parse('null') = '') and (W = nil), 'workspace edit: null means no changes');
  M := Parse('{"documentChanges":[{"kind":"rename","oldUri":"file:///C:/a.py","newUri":"file:///C:/b.py"}]}');
  Check(ContainsText(M, 'file operation (rename)') and (W = nil), 'workspace edit: file operations refused ' + M);
  M := Parse('{"changes":{"file:///C:/a.py":[{"range":{"start":{"line":0,"character":0}},"newText":"x"}]}}');
  Check(ContainsText(M, 'valid range') and (W = nil), 'workspace edit: incomplete range refused');
  M := Parse('{"changes":{"file:///C:/a.py":[{"range":{"start":{"line":0,"character":0},"end":{"line":0,"character":1}}}]}}');
  Check(ContainsText(M, 'valid range'), 'workspace edit: missing newText refused');
  M := Parse('{"changes":{"file:///C:/x.py":[]},"documentChanges":[{"textDocument":{"uri":"file:///C:/a%20b/%C3%A9.py","version":7},' +
    '"edits":[{"range":{"start":{"line":1,"character":2},"end":{"line":1,"character":4}},"newText":"n"}]},' +
    '{"textDocument":{"uri":"file:///C:/c.py","version":null},"edits":[]}]}');
  Check((M = '') and (Length(W) = 1) and SameFileName(W[0].FileName, 'C:\a b\é.py') and (W[0].Version = 7) and
    (W[0].Edits[0].StartLine = 2) and (W[0].Edits[0].StartChar = 3), 'workspace edit: documentChanges first, version, Unicode path ' + M);
end;

type
  // Answers the preview dialog when it appears: records its tree, then Apply or Cancel.
  TPreviewDriver = class
    Timer: TTimer;
    Answer: TModalResult;
    Seen: String;
    Shown: Integer;
    constructor Create(AAnswer: TModalResult);
    destructor Destroy; override;
    procedure Tick(Sender: TObject);
  end;

constructor TPreviewDriver.Create(AAnswer: TModalResult);
begin
  Answer := AAnswer;
  Timer := TTimer.Create(nil);
  Timer.Interval := 50;
  Timer.OnTimer := Tick;
end;

destructor TPreviewDriver.Destroy;
begin
  Timer.Free;
  inherited;
end;

procedure TPreviewDriver.Tick(Sender: TObject);
var I, K, N: Integer; F: TCustomForm;
begin
  for I := 0 to Screen.CustomFormCount - 1 do begin
    F := Screen.CustomForms[I];
    if F.Visible and (F.Caption = PreviewCaption) and (fsModal in F.FormState) and (F.ModalResult = mrNone) then begin
      Seen := '';
      for K := 0 to F.ComponentCount - 1 do
        if F.Components[K] is TTreeView then
          with TTreeView(F.Components[K]) do
            for N := 0 to Items.Count - 1 do Seen := Seen + Items[N].Text + '|';
      for K := 0 to F.ComponentCount - 1 do
        if F.Components[K] is TLabel then Seen := TLabel(F.Components[K]).Caption + '|' + Seen;
      Inc(Shown);
      F.ModalResult := Answer;
      Exit;
    end;
  end;
end;

type
  // Answers Workspace Symbols' query box with Query, then the picker: records it, types
  // Filter and opens the first match (or cancels when Filter is '!').
  TSymbolDriver = class
    Timer: TTimer;
    Query, Filter, Seen: String;
    Shown: Integer;
    constructor Create(const AQuery, AFilter: String);
    destructor Destroy; override;
    procedure Tick(Sender: TObject);
  end;

constructor TSymbolDriver.Create(const AQuery, AFilter: String);
begin
  Query := AQuery;
  Filter := AFilter;
  Timer := TTimer.Create(nil);
  Timer.Interval := 50;
  Timer.OnTimer := Tick;
end;

destructor TSymbolDriver.Destroy;
begin
  Timer.Free;
  inherited;
end;

procedure TSymbolDriver.Tick(Sender: TObject);
var F: TCustomForm; K: Integer; L: TListBox;
begin
  F := Screen.ActiveCustomForm;
  if not Assigned(F) or not (fsModal in F.FormState) or (F.ModalResult <> mrNone) then Exit;
  if F.Caption = 'Workspace Symbols' then begin
    for K := 0 to F.ComponentCount - 1 do
      if F.Components[K] is TEdit then TEdit(F.Components[K]).Text := Query;
    F.ModalResult := mrOK;
  end else if F.Caption = SymbolPickerCaption then begin
    L := nil;
    for K := 0 to F.ComponentCount - 1 do
      if F.Components[K] is TListBox then L := TListBox(F.Components[K]);
    Seen := L.Items.Text;
    for K := 0 to F.ComponentCount - 1 do
      if (F.Components[K] is TEdit) and (Filter <> '!') then TEdit(F.Components[K]).Text := Filter;
    Seen := Seen + '>>' + L.Items.Text;
    Inc(Shown);
    if Filter = '!' then F.ModalResult := mrCancel else F.ModalResult := mrOK;
  end;
end;

type
  TLanguageUI = class
    Asked: Boolean;
    procedure EnterName(Data: PtrInt);
    procedure Run(const D: String);
    procedure Indexing(const D: String);
    procedure LapisBuild(const D: String);
  end;

procedure TLanguageUI.EnterName(Data: PtrInt);
var Form: TCustomForm; I: Integer;
begin
  Form := Screen.ActiveCustomForm;
  if not Assigned(Form) or (Form = MainForm) then begin
    // On a busy machine this can come before the dialog, which then waited for ever.
    if Data = 0 then Data := GetTickCount64 + 10000;
    Sleep(1);
    if GetTickCount64 < QWord(Data) then Application.QueueAsyncCall(EnterName, Data);
    Exit;
  end;
  for I := 0 to Form.ComponentCount - 1 do
    if Form.Components[I] is TEdit then begin
      Asked := (Form.Caption = 'Rename Symbol') and (TEdit(Form.Components[I]).Text = 'area');
      TEdit(Form.Components[I]).Text := 'surface';
    end;
  Form.ModalResult := mrOK;
end;

procedure Pump;
begin
  Application.ProcessMessages;
  Sleep(10);
end;

// Run the same adapter as the IDE against the deterministic local stdio peer.
type
  TRecoveryPeer = class(TClangd)
    Clock: QWord;
    function RecoveryClock: QWord; override;
  end;

  TDocumentTests = class(TClangdTests)
    LastOutcome: TLspOutcome;
    Server: TClangd;
    LastLine, LastCol: Integer;
    procedure Finished(Sender: TObject; Id: Integer; Outcome: TLspOutcome);
    procedure SeePosition(const FileName: String; Line, Col: Integer);
    function Note: String;
    procedure Expect(const Expected: String);
    procedure RunDocuments;
  end;

function TRecoveryPeer.RecoveryClock: QWord;
begin
  Result := Clock;
end;

procedure TDocumentTests.Finished(Sender: TObject; Id: Integer; Outcome: TLspOutcome);
begin
  LastOutcome := Outcome;
end;

procedure TDocumentTests.SeePosition(const FileName: String; Line, Col: Integer);
begin
  LastLine := Line;
  LastCol := Col;
  Inc(Answers);
end;

function TDocumentTests.Note: String;
var Items: TClangdDiagnostics;
begin
  Items := Server.Diagnostics(Name);
  if Length(Items) = 1 then Result := Items[0].Message else Result := '';
end;

procedure TDocumentTests.Expect(const Expected: String);
var Deadline: QWord;
begin
  Deadline := GetTickCount64 + 4000;
  while (Note <> Expected) and (Server.State <> csStopped) and
        (GetTickCount64 < Deadline) do Pump;
  Check(Note = Expected, 'document snapshot ' + Expected + ' got ' + Note);
end;

procedure TDocumentTests.RunDocuments;
var Deadline: QWord; I, Stops: Integer;
  procedure WaitForState(State: TLspState; Timeout: Integer = 5000);
  var UntilTick: QWord;
  begin
    UntilTick := GetTickCount64 + Timeout;
    while (Server.State <> State) and (GetTickCount64 < UntilTick) do Pump;
  end;
  procedure StartPeer(const Mode: String);
  begin
    FreeAndNil(Server);
    Server := TRecoveryPeer.Create;
    Server.OnFinished := Finished;
    Server.ServerPath := ParamStr(0);
    Server.DriverPaths := Mode;
    Server.ReadBuffer := Read;
    Server.DocumentOpened(Name);
  end;
begin
  Name := ExtractFilePath(ParamStr(0)) + 'unsaved.cpp';
  Buffer := 'first';
  Server := TClangd.Create;
  try
    Server.ServerPath := ParamStr(0);
    Server.ReadBuffer := Read;
    Server.DocumentOpened(Name);
    Buffer := 'startup';
    Server.DocumentChanged(Name);
    Expect('open 1/0 v1 startup');
    Check(not Server.Complete(Name, 1, 1, Completion), 'peer advertises no completion');
    Check(not Server.Hover(Name,1,1,nil), 'peer advertises no hover');
    Buffer := 'second';
    Server.DocumentChanged(Name);
    Check(Note = '', 'edits invalidate published diagnostics immediately');
    Buffer := 'latest';
    Server.DocumentChanged(Name);
    Check(Server.FindDefinition(Name, 1, 1, False, SeePosition), 'request pending document');
    Deadline := GetTickCount64 + 4000;
    while (Answers = 0) and (GetTickCount64 < Deadline) do Pump;
    Check((Answers = 1) and (LastLine = 3) and (LastCol = 7), 'flush latest text before request');
    Check(Note = 'change v2 latest', 'reject out-of-order diagnostics, got ' + Note);
    Buffer := 'saved';
    Server.DocumentChanged(Name);
    Server.DocumentSaved(Name);
    Expect('save v3 saved');
    Buffer := 'idle';
    Server.DocumentChanged(Name);
    Expect('change v4 idle');
    Buffer := 'discard';
    Server.DocumentChanged(Name);
    Server.DocumentClosed(Name);
    Check(Note = '', 'close clears diagnostics');
    Buffer := 'reopened';
    Server.DocumentOpened(Name);
    Expect('open 2/1 v1 reopened');
    Server.DocumentOpened(Name);
    Deadline := GetTickCount64 + 550;
    while GetTickCount64 < Deadline do Pump;
    Check(Note = 'open 2/1 v1 reopened', 'no duplicate open or delayed change from previous generation');
    FreeAndNil(Server);
    Server := TClangd.Create;
    Server.ServerPath := ParamStr(0);
    Server.DriverPaths := 'lapis-incremental';
    Server.ReadBuffer := Read;
    Buffer := UTF8String('line'#13#10'é😀好!');
    Server.DocumentOpened(Name);
    Expect('open 1/0 v1 ' + Buffer);
    // The two emoji share three leading bytes. Never split the code point.
    Buffer := UTF8String('line'#13#10'é😁好!');
    Server.DocumentChanged(Name);
    Expect(UTF8String('range 1:2-1:6 😁'));
    Server.DocumentSaved(Name);
    Expect('save v2 ' + Buffer);
    Buffer := 'before crash';
    StartPeer('lapis-slow');
    Expect('open 1/0 v1 before crash');
    Answers := 0;
    LastOutcome := loSuccess;
    Check(Server.FindDefinition(Name, 1, 1, False, SeePosition), 'pending request at crash');
    Buffer := 'crash-on-change';
    Server.DocumentChanged(Name);
    Server.DocumentSaved(Name);
    WaitForState(csStopped);
    Check(Server.State = csStopped, 'peer crash detected');
    Buffer := 'unsaved during recovery';
    Server.DocumentChanged(Name);
    WaitForState(csReady);
    Check(Server.State = csReady, 'automatic restart without opening another editor');
    if Server.State = csReady then Expect('open 1/0 v1 unsaved during recovery');
    Check(LastOutcome = loDisconnected, 'transport failure releases UI request');
    Check(Answers = 0, 'crash drops unanswered request before new connection');
    Deadline := GetTickCount64;
    FreeAndNil(Server);
    Check(GetTickCount64 - Deadline < 750, 'slow shutdown stays off the UI thread');

    Buffer := 'shutdown';
    StartPeer('lapis-slow');
    Expect('open 1/0 v1 shutdown');
    Deadline := GetTickCount64;
    Server.Shutdown;
    Check(GetTickCount64 - Deadline < 750, 'explicit shutdown returns before slow peer exits');
    Server.ServerPath := Name + '.missing.exe';
    Server.DocumentOpened(Name);
    WaitForState(csNotFound);
    Check(Server.State = csNotFound, 'missing language server leaves the editor usable');
    StartPeer('lapis-error');
    WaitForState(csStopped);
    Check(Pos('initialization refused', Server.StatusText(Name)) > 0, 'expose initialization error');
    StartPeer('lapis-crash');
    Stops := 0;
    for I := 1 to 4 do begin
      WaitForState(csStopped);
      if Server.State <> csStopped then Break;
      Inc(Stops);
      if I < 4 then begin
        WaitForState(csStarting, 2000);
        if Server.State <> csStarting then Break;
      end;
    end;
    Deadline := GetTickCount64 + 1300;
    while (Server.State = csStopped) and (GetTickCount64 < Deadline) do Pump;
    Check((Stops = 4) and (Server.State = csStopped), 'stop after three bounded retries');
    Buffer := 'healthy';
    StartPeer('');
    for I := 1 to 7 do begin
      WaitForState(csReady);
      Check(Server.State = csReady, 'restart after initialization ' + IntToStr(I));
      if Server.State <> csReady then Break;
      // After three short-lived connections, one minute ready earns three more.
      if I = 4 then TRecoveryPeer(Server).Clock := 60000;
      Buffer := 'crash-on-change';
      Server.DocumentChanged(Name);
      Server.DocumentSaved(Name);
      WaitForState(csStopped);
      Buffer := 'healthy';
      Check((Pos('restarting', Server.StatusText(Name)) > 0) = (I < 7),
        'recovery allowance after ready crash ' + IntToStr(I));
    end;
    Check(Pos('exhausted', Server.StatusText(Name)) > 0, 'initialize/crash loop remains bounded');
    StartPeer('lapis-crash');
    WaitForState(csStopped);
    Server.DocumentClosed(Name);
    Deadline := GetTickCount64 + 450;
    while GetTickCount64 < Deadline do Pump;
    Check(Server.State = csIdle, 'last close cancels retry');
    StartPeer('lapis-crash');
    WaitForState(csStopped);
    Server.Shutdown;
    Server.DriverPaths := '';
    Server.DocumentOpened(Name);
    WaitForState(csReady);
    Deadline := GetTickCount64 + 450;
    while GetTickCount64 < Deadline do Pump;
    Check((Server.State = csReady) and (Note = 'open 1/0 v1 healthy'), 'reconfigure cancels old retry');
    StartPeer('lapis-hang');
    WaitForState(csStopped, 12000);
    Check((Server.State = csStopped) and (Pos('timed out', Server.StatusText(Name)) > 0),
      'hung initialization expires');
    for I := 1 to 4 do StartPeer('lapis-slow');
    FreeAndNil(Server);
    Deadline := GetTickCount64 + 4500;
    while (PendingLspShutdowns <> 0) and (GetTickCount64 < Deadline) do Pump;
    Check(PendingLspShutdowns = 0, 'reap retired, hung and abandoned launches');
  finally Server.Free end;
end;

// The second adapter is a test-only stdio peer, never a product dependency.
type
  TSecondPeer = class(TLspSession)
  protected
    function FindServer: String; override;
    function Arguments: String; override;
  public
    class function LanguageId(const FileName: String): String; override;
    class function ServerName: String; override;
  end;

  TRouteTests = class
    Late, Barriers, ChangesSeen, RenameErrors: Integer;
    Counts: array[TLspOutcome] of Integer;
    PendingId: Integer;
    PendingSession: TLspSession;
    procedure Finished(Sender: TObject; Id: Integer; Outcome: TLspOutcome);
    procedure Stale(const Path: String; Line, Col: Integer);
    procedure Barrier(const Path: String; Line, Col: Integer);
    procedure Edits(const Changes: TLspWorkspaceEdit; const Error: String);
    function Snapshot(const FileName: String; out Text: String): Boolean;
    procedure Setup(Session: TLspSession);
    procedure Run;
  end;

function TSecondPeer.FindServer: String;
begin
  Result := ParamStr(0);
end;

function TSecondPeer.Arguments: String;
begin
  Result := '--rpc-peer';
end;

class function TSecondPeer.LanguageId(const FileName: String): String;
begin
  if ExtractFileExt(FileName) = '.py' then Result := 'python' else Result := '';
end;

class function TSecondPeer.ServerName: String;
begin
  Result := 'Test peer';
end;

function TRouteTests.Snapshot(const FileName: String; out Text: String): Boolean;
begin
  Text := ExtractFileName(FileName);
  Result := True;
end;

procedure TRouteTests.Finished(Sender: TObject; Id: Integer; Outcome: TLspOutcome);
begin
  Inc(Counts[Outcome]);
  if (PendingSession = Sender) and (PendingId = Id) then PendingId := 0;
end;

procedure TRouteTests.Setup(Session: TLspSession);
begin
  Session.OnFinished := Finished;
  Session.ServerPath := ParamStr(0);
  Session.ReadBuffer := Snapshot;
end;

procedure TRouteTests.Stale(const Path: String; Line, Col: Integer);
begin
  Inc(Late);
end;

procedure TRouteTests.Barrier(const Path: String; Line, Col: Integer);
begin
  if Path <> '' then Inc(Barriers);
end;

procedure TRouteTests.Edits(const Changes: TLspWorkspaceEdit; const Error: String);
begin
  Inc(ChangesSeen, Length(Changes));
  if Error <> '' then Inc(RenameErrors);
end;

procedure TRouteTests.Run;
var
  Manager: TLspManager;
  Root, A, B, C, Header: String;
  Deadline: QWord;
  procedure QueueOldRequest(const Path: String);
  begin
    Late := 0;
    Check(Manager.Find(Path).FindDefinition(Path, 1, 1, False, Stale), 'queue definition before mutation');
  end;
  procedure CheckBarrier(const Scenario: String);
  begin
    Barriers := 0;
    Check(Manager.Find(A).FindDefinition(A, 1, 1, False, Barrier), 'queue current definition');
    Deadline := GetTickCount64 + 4000;
    while ((Barriers = 0) or (PendingLspShutdowns <> 0)) and (GetTickCount64 < Deadline) do Pump;
    Check((Barriers = 1) and (Late = 0) and (PendingLspShutdowns = 0), Scenario);
    Late := 0;
  end;
  function Received(const FileName: String): Boolean;
  var D: TLspDiagnostics;
  begin
    D := Manager.Find(FileName).Diagnostics(FileName);
    Result := (Length(D) = 1) and EndsStr('v1 ' + ExtractFileName(FileName), D[0].Message);
  end;
begin
  Root := ExtractFilePath(ParamStr(0));
  A := Root + 'first.cpp';
  Header := Root + 'first.h';
  B := Root + 'sub\other.c';
  C := Root + 'module.py';
  Manager := TLspManager.Create(Setup);
  try
    Check((Manager.Bind(Root + 'readme.txt', Root, TClangd) = nil) and
      (Manager.Count = 0), 'unsupported file launches no server');
    Manager.Bind(A, Root, TClangd);
    Manager.Bind(Header, Root + '.', TClangd);
    Check((Manager.Find(A) = Manager.Find(Header)) and (Manager.Count = 1),
      'one C-family session per normalized workspace');
    Manager.Bind(B, ExtractFileDir(B), TClangd);
    Manager.Bind(C, Root, TSecondPeer);
    Check((Manager.Count = 3) and (Manager.Find(A) <> Manager.Find(B)) and
      (Manager.Find(C) is TSecondPeer), 'same language across roots and two languages in one root');
    Deadline := GetTickCount64 + 6000;
    while not (Received(A) and Received(B) and Received(C) and Received(Header)) and
      (GetTickCount64 < Deadline) do Pump;
    Check(Received(A) and Received(B) and Received(C) and Received(Header),
      'three simultaneous servers return only their bound document snapshots');
    // Do not pump until after each mutation. A second, valid reply on the
    // same stream proves that the old response has already been dispatched.
    QueueOldRequest(A);
    Manager.Find(A).DocumentChanged(A);
    CheckBarrier('drop response after edit and flush');
    Check((Counts[loStale] = 1) and (Counts[loSuccess] = 1), 'terminal states for stale and valid replies');
    PendingSession := Manager.Find(A);
    Check(PendingSession.FindDefinition(A, 1, 1, False, Stale, @PendingId), 'queue cancelled request');
    PendingSession.Cancel(PendingId);
    Check((PendingId = 0) and (Counts[loCancelled] = 1), 'cancel synchronously releases slot');
    Check(PendingSession.FindDefinition(A, 1, 1, False, Stale, @PendingId), 'queue invalidated request');
    PendingSession.DocumentChanged(A);
    Deadline := GetTickCount64 + 4000;
    while (PendingId <> 0) and (GetTickCount64 < Deadline) do Pump;
    Check((PendingId = 0) and (Counts[loStale] = 2), 'stale reply releases slot without result');
    CheckBarrier('request succeeds after stale rejection');
    QueueOldRequest(A);
    PendingSession.DocumentChanged(A);
    Check(PendingSession.FindDefinition(A, 1, 1, False, Barrier, @PendingId), 'queue newer request');
    Barriers := 0;
    Deadline := GetTickCount64 + 4000;
    while (PendingId <> 0) and (GetTickCount64 < Deadline) do Pump;
    Check((PendingId = 0) and (Barriers = 1) and (Counts[loStale] = 3), 'older stale cleanup preserves newer request');
    Check(PendingSession.FindDefinition(A, 99, 1, False, Barrier, @PendingId), 'queue rejected request');
    Deadline := GetTickCount64 + 4000;
    while (PendingId <> 0) and (GetTickCount64 < Deadline) do Pump;
    Check((PendingId = 0) and (Counts[loError] = 1), 'server error releases slot');
    CheckBarrier('request succeeds after error');
    Manager.SettingsChanged(TSecondPeer, Root);
    Check(Received(B) and (Manager.Find(A).State = csReady), 'other adapter refresh leaves C sessions ready');
    QueueOldRequest(A);
    Manager.Close(A);
    Manager.Bind(A, Root, TClangd);
    CheckBarrier('drop response after close and reopen at the same path');
    QueueOldRequest(A);
    Manager.SettingsChanged(TClangd, Root + '.');
    Deadline := GetTickCount64 + 20000;
    while (GetTickCount64<Deadline) and not (Received(B) and Received(C)) do Pump;
    Check(Received(B) and Received(C), 'scoped reopen preserves different root and adapter');
    CheckBarrier('drop response after settings reopen');
    QueueOldRequest(A);
    Manager.Bind(A, ExtractFileDir(B), TClangd);
    Manager.Bind(A, Root, TClangd);
    CheckBarrier('drop response across rebind while original session stays alive');
    Check(Manager.Find(A).Rename(A, 1, 1, 'valid', Edits), 'queue valid rename');
    CheckBarrier('current response after rename');
    Check((ChangesSeen = 1) and (RenameErrors = 0), 'unchanged target permits workspace edits');
    Check(Manager.Find(A).Rename(A, 1, 1, 'stale', Edits), 'queue rename before target edit');
    Barriers := 0;
    Check(Manager.Find(A).FindDefinition(A, 1, 1, False, Barrier), 'definition before unrelated edit');
    Manager.Find(Header).DocumentChanged(Header);
    Deadline := GetTickCount64 + 4000;
    while (Barriers = 0) and (GetTickCount64 < Deadline) do Pump;
    Check(Barriers = 1, 'source response survives unrelated edit');
    Check((ChangesSeen = 1) and (RenameErrors = 1), 'reject rename after another target changes');
    QueueOldRequest(B);
    Manager.Bind(B, Root, TClangd);
    CheckBarrier('no delivery from retired session');
    Check(Counts[loRetired] = 1, 'retirement releases pending request');
    Check((Manager.Count = 2) and (Manager.Find(B) = Manager.Find(A)),
      'changing roots releases the old session and reuses the target');
    Manager.Close(A);
    Manager.Close(Header);
    Manager.Close(B);
    Check((Manager.Count = 1) and (Manager.Find(A) = nil) and Received(C),
      'closing C-family files leaves the other session alive');
    Manager.Retire(TSecondPeer, Root);
    Check(Manager.Count = 0, 'last close releases its server');
  finally Manager.Free end;
end;

procedure TypeText(Ed: TEditor; const S: String);
var Ch: Char;
begin
  for Ch in S do Ed.Text.CommandProcessor(ecChar, Ch, nil);
end;

// M3.2 opt-in clangd background index on a disposable root with build\compile_commands.json,
// where clangd finds a database by itself. far_away lives only in
// b.cpp, which is never opened, so only the background index can find it.
procedure TLanguageUI.Indexing(const D: String);
var Build, Cmds, Cxx, Where: String; A: TEditor; Deadline, Wait: QWord; Symbols: TSymbolDriver; Found: Boolean; SR: TSearchRec; IndexedB: Boolean;
  function Entry(const Name: String): String;
  begin
    Result := Format('{"directory":"%s","file":"%s","arguments":["%s","-c","%s"]}',
      [StringReplace(ExcludeTrailingPathDelimiter(D), '\', '/', [rfReplaceAll]),
       StringReplace(D + Name, '\', '/', [rfReplaceAll]), StringReplace(Cxx, '\', '/', [rfReplaceAll]),
       StringReplace(D + Name, '\', '/', [rfReplaceAll])]);
  end;
  function Query(const Name: String): Boolean;
  begin
    Symbols := TSymbolDriver.Create(Name, '!');
    try
      MainForm.Statusbar.SimpleText := '';
      MenuPath('Search|Go to Symbol in Workspace').Click;
      Wait := GetTickCount64 + 6000;
      while (Symbols.Shown = 0) and not ContainsText(MainForm.Statusbar.SimpleText, 'symbol') and (GetTickCount64 < Wait) do Pump;
      Pump;
      Result := (Symbols.Shown = 1) and ContainsText(Symbols.Seen, Name);
    finally Symbols.Free end;
  end;
begin
  ForceDirectories(D);
  Cxx := MainForm.Language.Profile.CXX;
  Build := D + 'build\';
  ForceDirectories(Build);
  TFile.WriteAllText(D + 'CMakeLists.txt', 'cmake_minimum_required(VERSION 3.20)'#10'project(indexed CXX)'#10'add_executable(indexed a.cpp b.cpp)'#10);
  TFile.WriteAllText(D + 'a.cpp', 'int main() { return 0; }'#10); // far_away must not be in an open file
  TFile.WriteAllText(D + 'b.cpp', 'int far_away() { return 4; }'#10);
  Cmds := '[' + Entry('a.cpp') + ',' + Entry('b.cpp') + ']';
  TFile.WriteAllText(Build + 'compile_commands.json', Cmds);
  with MainForm do begin
    OpenFile(D + 'a.cpp');
    A := Editor;
    Deadline := GetTickCount64 + 20000;
    while (LanguageStatus.Caption <> 'clangd: no problems') and (GetTickCount64 < Deadline) do Pump;
    Found := Query('far_away');
    Check(not Found and (Statusbar.SimpleText = 'No symbols found for far_away.'),
      'default: no background index, so the unopened file''s symbol is not found ' + BoolToStr(Found, True) + ' ' + Statusbar.SimpleText);
    Check(not DirectoryExists(D + '.cache') and not DirectoryExists(Build + '.cache'), 'default: no index cache written');
    Language.Configure(True, True, True, '');
    Deadline := GetTickCount64 + 90000;
    Found := False;
    while not Found and (GetTickCount64 < Deadline) do begin
      if Editor <> A then OpenFile(A.FileName);
      Found := Query('far_away');
      if not Found then Sleep(500); // indexing runs at low priority
    end;
    IndexedB := FindFirst(D + '.cache\clangd\index\b.cpp.*.idx', faAnyFile, SR) = 0;
    if IndexedB then FindClose(SR);
    Where := '';
    if DirectoryExists(Build + '.cache\clangd\index') then Where := Where + ' build\.cache\clangd\index';
    if DirectoryExists(D + '.cache\clangd\index') then Where := Where + ' <root>\.cache\clangd\index';
    Check(Found,
      'opt-in background index finds far_away in the unopened b.cpp (picker cancelled)');
    Check(FileExists(D + '.cache\clangd\index\.gitignore') and IndexedB,
      'the index of the unopened b.cpp is kept under <root>\.cache\clangd\index:' + Where);
    A.Text.Modified := False;
    if Editor = A then MenuPath('File|Close').Click;
    LapisBuild(ExcludeTrailingPathDelimiter(D) + '-lapis\');
    Language.Configure(True, True, False, '');
  end;
end;

// The index also covers a Lapis CMake build (<root>\build\lapis-<profile>), passed as
// --compile-commands-dir, and a profile change restarts clangd on that profile's database.
// Profile 0's database lists b.cpp (far_away), profile 1's lists c.cpp (only_second);
// neither file is opened.
procedure TLanguageUI.LapisBuild(const D: String);
var Cxx, Dir0, Dir1, Where: String; A: TEditor; Deadline, Wait: QWord; Symbols: TSymbolDriver;
  Found, Other, Indexed: Boolean; SR: TSearchRec; Profile0: Integer; Session: TLspSession;
  function Entry(const Name: String): String;
  begin
    Result := Format('{"directory":"%s","file":"%s","arguments":["%s","-c","%s"]}',
      [StringReplace(ExcludeTrailingPathDelimiter(D), '\', '/', [rfReplaceAll]),
       StringReplace(D + Name, '\', '/', [rfReplaceAll]), StringReplace(Cxx, '\', '/', [rfReplaceAll]),
       StringReplace(D + Name, '\', '/', [rfReplaceAll])]);
  end;
  function Query(const Name: String): Boolean;
  begin
    Symbols := TSymbolDriver.Create(Name, '!');
    try
      MainForm.Statusbar.SimpleText := '';
      MenuPath('Search|Go to Symbol in Workspace').Click;
      Wait := GetTickCount64 + 6000;
      while (Symbols.Shown = 0) and not ContainsText(MainForm.Statusbar.SimpleText, 'symbol') and (GetTickCount64 < Wait) do Pump;
      Pump;
      Result := (Symbols.Shown = 1) and ContainsText(Symbols.Seen, Name);
    finally Symbols.Free end;
  end;
  function Poll(const Name: String): Boolean;
  begin
    Deadline := GetTickCount64 + 90000;
    Result := False;
    while not Result and (GetTickCount64 < Deadline) do begin
      if MainForm.Editor <> A then MainForm.OpenFile(A.FileName);
      Result := Query(Name);
      if not Result then Sleep(500);
    end;
  end;
  function IndexDb: String;
  begin
    Session := MainForm.Language.SessionFor(A.FileName);
    if Session is TClangd then Result := TClangd(Session).IndexDatabase else Result := '?';
  end;
begin
  ForceDirectories(D);
  with MainForm do begin
    Language.Configure(True, True, True, '');
    Profile0 := cmbCompilers.ItemIndex;
    cmbCompilers.ItemIndex := 0;
    cmbCompilers.OnChange(cmbCompilers);
    Cxx := Language.Profile.CXX;
    Dir0 := CMakeBuildDir(D, TdevCompilerSet(cmbCompilers.Items.Objects[0]));
    Dir1 := CMakeBuildDir(D, TdevCompilerSet(cmbCompilers.Items.Objects[1]));
    Check(not SameFileName(Dir0, Dir1), 'two profiles have separate Lapis build folders ' + Dir0 + ' ' + Dir1);
    ForceDirectories(Dir0);
    ForceDirectories(Dir1);
    TFile.WriteAllText(D + 'CMakeLists.txt', 'cmake_minimum_required(VERSION 3.20)'#10'project(lapisbuild CXX)'#10'add_executable(lapisbuild a.cpp b.cpp)'#10);
    TFile.WriteAllText(D + 'a.cpp', 'int main() { return 0; }'#10);
    TFile.WriteAllText(D + 'b.cpp', 'int far_away() { return 4; }'#10);
    TFile.WriteAllText(D + 'c.cpp', 'int only_second() { return 5; }'#10);
    TFile.WriteAllText(Dir0 + '\compile_commands.json', '[' + Entry('a.cpp') + ',' + Entry('b.cpp') + ']');
    TFile.WriteAllText(Dir1 + '\compile_commands.json', '[' + Entry('a.cpp') + ',' + Entry('c.cpp') + ']');
    OpenFile(D + 'a.cpp');
    A := Editor;
    Check(SameFileName(IndexDb, Dir0), 'index on: clangd uses the Lapis build of profile 0 ' + IndexDb);
    Found := Poll('far_away');
    Indexed := FindFirst(Dir0 + '\.cache\clangd\index\b.cpp.*.idx', faAnyFile, SR) = 0;
    if Indexed then FindClose(SR);
    Where := '';
    if DirectoryExists(D + '.cache') then Where := Where + ' <root>\.cache';
    if DirectoryExists(Dir1 + '\.cache') then Where := Where + ' ' + Dir1 + '\.cache';
    Check(Found, 'Lapis CMake build: the index finds far_away in the unopened b.cpp');
    Check(Indexed and (Where = ''), 'its index is kept in build\lapis-<profile 0>\.cache\clangd only' + Where);
    cmbCompilers.ItemIndex := 1;
    cmbCompilers.OnChange(cmbCompilers);
    Check(SameFileName(IndexDb, Dir1), 'profile change rebinds clangd to the profile 1 database ' + IndexDb);
    Found := Poll('only_second');
    Other := Query('far_away');
    Check(Found and not Other, 'after the profile change only_second (c.cpp) is found and far_away (b.cpp) is not ' +
      BoolToStr(Found, True) + ' ' + BoolToStr(Other, True));
    Language.Configure(True, True, False, '');
    Check(IndexDb = '', 'index off: no database argument');
    cmbCompilers.ItemIndex := Profile0;
    cmbCompilers.OnChange(cmbCompilers);
    A.Text.Modified := False;
    if Editor = A then MenuPath('File|Close').Click;
  end;
end;

procedure TLanguageUI.Run(const D: String);
const
  Header = '#pragma once'#10'struct Shape {'#10'    int width, height;'#10 +
    '    int area() const { return width * height; }'#10'};'#10;
  Body = '#include "shapes.h"'#10'int scale(int value, int factor) { return value * factor; } int scale(double ratio) { return 0; }'#10 +
    'int main() {'#10'    Shape s{2, 3};'#10'    int total = s.area() + s.area();'#10 +
    '    total += 1;'#10'    return total;'#10'}'#10;
  Chain = '#include <vector>'#10'struct Shape { int width; int height; int area() const { return width * height; } };'#10 +
    'int main() {'#10'    std::vector<Shape> shapes(1);'#10'    int total = 0;'#10 +
    '    total += shapes.front()'#10'    return total;'#10'}'#10;
var Src, Hdr, Ed: TEditor; Deadline: QWord; I: Integer; Key: Word; Caret: TPoint; Seen: String; Preview: TPreviewDriver;
  Symbols: TSymbolDriver;
begin
  ForceDirectories(D);
  TFile.WriteAllText(D + 'shapes.h', Header);
  TFile.WriteAllText(D + 'main.cpp', Body);
  with MainForm do begin
    OpenFile(D + 'shapes.h');
    Hdr := Editor;
    OpenFile(D + 'main.cpp');
    Src := Editor;
    Deadline := GetTickCount64 + 20000;
    while (LanguageStatus.Caption <> 'clangd: no problems') and (GetTickCount64 < Deadline) do Pump;
    Check(LanguageStatus.Caption = 'clangd: no problems', 'clean editor diagnostics');
    Src.Text.LogicalCaretXY := Point(20, 5);
    MenuPath('Search|Goto Implementation').Click;
    Deadline := GetTickCount64 + 8000;
    while (Editor <> Hdr) and (GetTickCount64 < Deadline) do Pump;
    Check((Editor = Hdr) and (Hdr.Text.LogicalCaretXY.X = 9) and
      (Hdr.Text.LogicalCaretXY.Y = 4), 'implementation opens declaration at 4:9');
    OpenFile(Src.FileName);
    Src.Text.LogicalCaretXY := Point(20, 5);
    MenuPath('Search|Find References').Click;
    Deadline := GetTickCount64 + 10000;
    while (FindOutput.Count < 3) and (GetTickCount64 < Deadline) do Pump;
    Check((FindOutput.Count = 4) and (Pos('Only open files', FindOutput.Items[3]) = 1) and (Pos('main.cpp  5:19', FindOutput.Items[0]) > 0) and
      (Pos('main.cpp  5:30', FindOutput.Items[1]) > 0) and
      (Pos('shapes.h  4:9', FindOutput.Items[2]) > 0) and
      (Statusbar.SimpleText = '3 use(s) of area'), 'three ordered references and status');
    // M3.4: the preview lists every edit; Cancel changes nothing.
    Preview := TPreviewDriver.Create(mrCancel);
    try
      Application.QueueAsyncCall(EnterName, 0);
      MenuPath('Search|Rename Symbol').Click;
      Deadline := GetTickCount64 + 8000;
      while (Preview.Shown = 0) and (GetTickCount64 < Deadline) do Pump;
      Pump;
      Check(Asked, 'rename dialog asks for area');
      Check((Preview.Shown = 1) and ContainsText(Preview.Seen, 'Rename area to surface: 3 edit(s) in 2 file(s)') and
        ContainsText(Preview.Seen, 'shapes.h  (1 edit(s))') and ContainsText(Preview.Seen, 'main.cpp  (2 edit(s))') and
        ContainsText(Preview.Seen, '5:19   area  ->  surface') and ContainsText(Preview.Seen, 'int total = s.area() + s.area();'),
        'rename preview lists files and edits ' + Preview.Seen);
      Check((Src.BufferText = Body) and (Hdr.BufferText = Header) and not Src.Text.Modified and
        (Statusbar.SimpleText = 'Cancelled. No changes applied.'), 'cancelled preview changes nothing');
    finally Preview.Free end;
    // An unrelated unsaved change survives the rename; the rename is undone on its own.
    Src.Text.LogicalCaretXY := Point(1, Src.Text.Lines.Count);
    TypeText(Src, '// keep');
    Preview := TPreviewDriver.Create(mrOK);
    try
      Src.Text.LogicalCaretXY := Point(20, 5);
      Application.QueueAsyncCall(EnterName, 0);
      MenuPath('Search|Rename Symbol').Click;
      Deadline := GetTickCount64 + 8000;
      while (Pos('surface', Src.BufferText) = 0) and (GetTickCount64 < Deadline) do Pump;
      Check((Preview.Shown = 1) and (Editor = Src) and (Src.Text.Lines[4] = '    int total = s.surface() + s.surface();') and
        (Pos('int surface() const', Hdr.BufferText) > 0) and (Pos('// keep', Src.BufferText) > 0),
        'rename source and header in memory, unsaved change kept ' + Statusbar.SimpleText);
    finally Preview.Free end;
    Check((TFile.ReadAllText(Src.FileName) = Body) and (TFile.ReadAllText(Hdr.FileName) = Header),
      'rename leaves disk untouched');
    Src.Text.Undo;
    Hdr.Text.Undo;
    Check((Pos('// keep', Src.BufferText) > 0) and (Pos('surface', Src.BufferText) = 0) and (Hdr.BufferText = Header),
      'one undo per renamed buffer, unsaved change still there');
    while (Src.BufferText <> Body) and Src.Text.CanUndo do Src.Text.Undo;
    Check(Src.BufferText = Body, 'typed change undone');
    Src.Text.Modified := False;
    Hdr.Text.Modified := False;
    // A target that is not open: listed as such, opened on Apply, edited unsaved.
    OpenFile(Hdr.FileName);
    MenuPath('File|Close').Click;
    Check(FindEditor(D + 'shapes.h') = nil, 'header closed for the unopened-file rename');
    OpenFile(Src.FileName);
    Preview := TPreviewDriver.Create(mrOK);
    try
      Src.Text.LogicalCaretXY := Point(20, 5);
      Application.QueueAsyncCall(EnterName, 0);
      MenuPath('Search|Rename Symbol').Click;
      Deadline := GetTickCount64 + 8000;
      while (Pos('surface', Src.BufferText) = 0) and (Preview.Shown = 0) and (GetTickCount64 < Deadline) do Pump;
      Pump;
      Hdr := FindEditor(D + 'shapes.h');
      Check((Preview.Shown = 1) and Assigned(Hdr) and ContainsText(Preview.Seen, 'not open, will be opened') and
        (Pos('int surface() const', Hdr.BufferText) > 0) and Hdr.Text.Modified and (Editor = Src) and
        (TFile.ReadAllText(Hdr.FileName) = Header), 'unopened header opened and edited unsaved ' + Preview.Seen + Statusbar.SimpleText);
    finally Preview.Free end;
    if Assigned(Hdr) then begin Hdr.Text.Undo; Hdr.Text.Modified := False end;
    Src.Text.Undo;
    Src.Text.Modified := False;
    Check((Src.BufferText = Body) and Assigned(Hdr) and (Hdr.BufferText = Header), 'unopened-file rename undone');
    // An edit while the server works makes the result stale: no preview, nothing applied.
    Preview := TPreviewDriver.Create(mrOK);
    try
      Src.Text.LogicalCaretXY := Point(20, 5);
      Application.QueueAsyncCall(EnterName, 0);
      MenuPath('Search|Rename Symbol').Click;
      Src.Text.LogicalCaretXY := Point(1, Src.Text.Lines.Count);
      TypeText(Src, 'x');
      Deadline := GetTickCount64 + 3000;
      while GetTickCount64 < Deadline do Pump;
      Check((Preview.Shown = 0) and (Pos('surface', Src.BufferText) = 0) and ContainsText(Statusbar.SimpleText, 'Rename cancelled'),
        'edit during rename: stale result rejected ' + Statusbar.SimpleText);
    finally Preview.Free end;
    Src.Text.Undo;
    Src.Text.Modified := False;
    Check(Src.BufferText = Body, 'stale-rename fixture restored');
    // M8.2: neither may a rename that is still running when Spiderweb hides it.
    Preview := TPreviewDriver.Create(mrOK);
    try
      Show; // the canvas takes the focus
      Src.Text.LogicalCaretXY := Point(20, 5);
      Application.QueueAsyncCall(EnterName, 0);
      MenuPath('Search|Rename Symbol').Click;
      MenuPath('View|Spiderweb').Click;
      Deadline := GetTickCount64 + 3000;
      while GetTickCount64 < Deadline do Pump;
      Check((Preview.Shown = 0) and (Src.BufferText = Body) and not Src.Text.Modified and
        not EditorPageControlLeft.Visible and ContainsText(Statusbar.SimpleText, 'Cancelled'),
        'opening Spiderweb cancels a running rename ' + Statusbar.SimpleText);
      TButton(FindComponent('SpiderwebHost').FindComponent('SpiderwebClose')).Click;
      TSpiderWorker.WaitForShutdown;
      Hide;
    finally Preview.Free end;
    // M3.2: symbols in the file, filtered and opened through the history.
    Symbols := TSymbolDriver.Create('', 'main');
    try
      Src.Text.LogicalCaretXY := Point(20, 5);
      MenuPath('Search|Go to Symbol in File').Click;
      Deadline := GetTickCount64 + 8000;
      while (Symbols.Shown = 0) and (GetTickCount64 < Deadline) do Pump;
      Pump;
      Check((Symbols.Shown = 1) and ContainsText(Symbols.Seen, 'scale   function') and ContainsText(Symbols.Seen, 'main   function') and
        (Editor = Src) and (Src.Text.CaretY = 3), 'clangd document symbols listed and opened ' + Symbols.Seen);
    finally Symbols.Free end;
    MenuPath('Search|Navigate Back').Click;
    Check((Editor = Src) and (Src.Text.CaretY = 5), 'Back returns from a symbol jump');
    Symbols := TSymbolDriver.Create('Shape', '');
    try
      MenuPath('Search|Go to Symbol in Workspace').Click;
      Deadline := GetTickCount64 + 8000;
      while (Symbols.Shown = 0) and (GetTickCount64 < Deadline) do Pump;
      Pump;
      Check((Symbols.Shown = 1) and ContainsText(Symbols.Seen, 'Shape   class') and Assigned(Editor) and
        SameFileName(Editor.FileName, D + 'shapes.h') and (Editor.Text.CaretY = 2),
        'clangd workspace symbol opens the header ' + Symbols.Seen + Statusbar.SimpleText);
    finally Symbols.Free end;
    OpenFile(Src.FileName);
    Symbols := TSymbolDriver.Create('NoSuchSymbolAnywhere', '');
    try
      MenuPath('Search|Go to Symbol in Workspace').Click;
      Deadline := GetTickCount64 + 6000;
      while not ContainsText(Statusbar.SimpleText, 'No symbols') and (GetTickCount64 < Deadline) do Pump;
      Check((Symbols.Shown = 0) and (Statusbar.SimpleText = 'No symbols found for NoSuchSymbolAnywhere.'),
        'empty workspace symbol result explained ' + Statusbar.SimpleText);
    finally Symbols.Free end;
    // M3.6: a second command while one is pending is explained; Escape drops a pending
    // references request without moving or editing. No pumping, so the reply cannot land first.
    Src.Text.LogicalCaretXY := Point(20, 5);
    Caret := Src.Text.LogicalCaretXY;
    Seen := Src.BufferText;
    MenuPath('Search|Find References').Click;
    MenuPath('Search|Goto Implementation').Click;
    Check(Statusbar.SimpleText = 'clangd is still answering the previous command. Press Esc to cancel it.',
      'busy command explained ' + Statusbar.SimpleText);
    Key := VK_ESCAPE;
    Src.Text.OnKeyDown(Src.Text, Key, []);
    Deadline := GetTickCount64 + 3000;
    while GetTickCount64 < Deadline do Pump;
    Check((Key = 0) and (Statusbar.SimpleText = 'Cancelled. Nothing was changed.') and (Editor = Src) and
      (Src.Text.LogicalCaretXY = Caret) and (Src.BufferText = Seen),
      'Escape cancels a pending references request ' + Statusbar.SimpleText);
    MenuPath('Search|Find References').Click;
    Deadline := GetTickCount64 + 8000;
    while not ContainsText(Statusbar.SimpleText, 'use(s) of') and (GetTickCount64 < Deadline) do Pump;
    Check(ContainsText(Statusbar.SimpleText, 'use(s) of'), 'a new request works after Escape ' + Statusbar.SimpleText);
    // M3.5: clangd's missing-semicolon fix is an edit: previewed, applied unsaved, undoable.
    TFile.WriteAllText(D + 'fix.cpp', 'int main() {'#10'    int x = 1'#10'    return x;'#10'}'#10);
    OpenFile(D + 'fix.cpp');
    Ed := Editor;
    Deadline := GetTickCount64 + 15000;
    while not ContainsText(LanguageStatus.Caption, 'error') and (GetTickCount64 < Deadline) do Pump;
    MenuPath('Search|Diagnostics').Click;
    Seen := FindOutput.Items.Text;
    // clang reports the missing ';' at the next token (3:5), where the squiggle is; the fix edits line 2.
    Ed.Text.LogicalCaretXY := Point(5, 3);
    Preview := TPreviewDriver.Create(mrOK);
    try
      Show;
      Seen := Ed.BufferText;
      MenuPath('Search|Code Actions').Click;
      MenuPath('View|Spiderweb').Click;
      Deadline := GetTickCount64 + 3000;
      while GetTickCount64 < Deadline do Pump;
      Check((Preview.Shown = 0) and (Ed.BufferText = Seen), 'opening Spiderweb cancels a running code action');
      TButton(FindComponent('SpiderwebHost').FindComponent('SpiderwebClose')).Click;
      TSpiderWorker.WaitForShutdown;
      Hide;
      Seen := FindOutput.Items.Text;
      Ed.Text.LogicalCaretXY := Point(5, 3);
      MenuPath('Search|Code Actions').Click;
      Deadline := GetTickCount64 + 8000;
      while (Preview.Shown = 0) and (GetTickCount64 < Deadline) do Pump;
      Pump;
      Check((Preview.Shown = 1) and ContainsText(Preview.Seen, 'Code action:') and
        (Ed.Text.Lines[1] = '    int x = 1;') and Ed.Text.Modified and FileExists(D + 'fix.cpp') and
        (TFile.ReadAllText(D + 'fix.cpp') = 'int main() {'#10'    int x = 1'#10'    return x;'#10'}'#10),
        'clangd quick fix previewed and applied to the unsaved buffer ' + Seen + ' ' + Preview.Seen + ' ' + Statusbar.SimpleText + ' ' + Ed.Text.Lines[1]);
    finally Preview.Free end;
    Ed.Text.Undo;
    Check(Ed.Text.Lines[1] = '    int x = 1', 'the code action undoes in one step');
    // A position without a fix: refactorings that need server commands are refused, never run.
    Ed.Text.LogicalCaretXY := Point(1, 1);
    Preview := TPreviewDriver.Create(mrOK);
    try
      Statusbar.SimpleText := '';
      MenuPath('Search|Code Actions').Click;
      Deadline := GetTickCount64 + 8000;
      while not ContainsText(Statusbar.SimpleText, 'code action') and (GetTickCount64 < Deadline) do Pump;
      Check((Preview.Shown = 0) and (Ed.Text.Lines[1] = '    int x = 1') and
        ((Statusbar.SimpleText = 'No code actions here.') or ContainsText(Statusbar.SimpleText, 'which Lapis++ does not run')),
        'no applicable code action is explained, nothing changes ' + Statusbar.SimpleText);
    finally Preview.Free end;
    Ed.Text.Modified := False;
    MenuPath('File|Close').Click;
    OpenFile(Src.FileName);
    Src.Text.LogicalCaretXY := Point(Length(Src.Text.Lines[5]) + 1, 6);
    TypeText(Src, ' scale(');
    Deadline := GetTickCount64 + 10000;
    while not Language.SignatureTip.Visible and (GetTickCount64 < Deadline) do Pump;
    Check(Language.SignatureTip.Visible and (Pos('scale(', Language.SignatureTip.Caption) > 0) and
      (Pos('(1 of 2', Language.SignatureTip.Caption) > 0), 'automatic argument tip after open parenthesis ' +
      Language.SignatureTip.Caption);
    // Up and Down cycle through both overloads without moving the caret.
    Caret := Src.Text.LogicalCaretXY;
    Seen := Language.SignatureTip.Caption;
    Src.Text.CommandProcessor(ecDown, '', nil);
    Seen := Seen + '|' + Language.SignatureTip.Caption;
    Check((Pos('(2 of 2', Language.SignatureTip.Caption) > 0) and
      (Pos('scale(int value, int factor) -> int', Seen) > 0) and (Pos('scale(double ratio) -> int', Seen) > 0) and
      (Src.Text.LogicalCaretXY.X = Caret.X) and (Src.Text.LogicalCaretXY.Y = Caret.Y), 'Down shows the other overload ' + Seen);
    Src.Text.CommandProcessor(ecDown, '', nil);
    Check(Pos('(1 of 2', Language.SignatureTip.Caption) > 0, 'Down wraps to the first overload');
    Src.Text.CommandProcessor(ecUp, '', nil);
    Check((Pos('(2 of 2', Language.SignatureTip.Caption) > 0) and (Src.Text.LogicalCaretXY.Y = Caret.Y),
      'Up wraps to the last overload');
    for I := 0 to 1 do begin
      cmbCompilers.ItemIndex := I;
      cmbCompilers.OnChange(cmbCompilers);
      TFile.WriteAllText(D + 'chain' + IntToStr(I) + '.cpp', Chain);
      OpenFile(D + 'chain' + IntToStr(I) + '.cpp');
      Ed := Editor;
      Deadline := GetTickCount64 + 30000;
      while (Pos('error', LanguageStatus.Caption) = 0) and (GetTickCount64 < Deadline) do Pump;
      Check(Pos('error', LanguageStatus.Caption) > 0, 'missing semicolon diagnostic');
      Ed.Text.LogicalCaretXY := Point(Length(Ed.Text.Lines[5]) + 1, 6);
      TypeText(Ed, '.');
      Deadline := GetTickCount64 + 12000;
      while not Language.CompletionList.Visible and (GetTickCount64 < Deadline) do Pump;
      Check(Language.CompletionList.Visible and (Language.CompletionList.Count >= 3),
        'automatic vector member completion ' + cmbCompilers.Text);
      Ed.Text.CommandProcessor(ecDown, '', nil);
      Check(Language.CompletionList.Visible and (Language.CompletionList.ItemIndex = 1) and
        (Ed.Text.CaretY = 6), 'down arrow moves within list');
      TypeText(Ed, 'he');
      Check(Language.CompletionList.Visible and (Language.CompletionList.Count = 1) and
        (Language.CompletionList.Items[0] = 'height'), 'filter current member list');
      Ed.Text.CommandProcessor(ecLineBreak, '', nil);
      Check((Ed.Text.Lines[5] = '    total += shapes.front().height') and
        (Ed.Text.LogicalCaretXY.X = Length(Ed.Text.Lines[5]) + 1) and
        not Language.CompletionList.Visible, 'Enter accepts member without newline');
      Ed.Text.Lines[5] := '    total += shapes.front()';
      Ed.Text.LogicalCaretXY := Point(Length(Ed.Text.Lines[5]) + 1, 6);
      TypeText(Ed, '.');
      MenuPath('Search|Code Completion').Click;
      Ed.Text.LogicalCaretXY := Point(1, 1);
      Deadline := GetTickCount64 + 400;
      while GetTickCount64 < Deadline do Pump;
      Check(not Language.CompletionList.Visible, 'ignore completion after moving caret');
      Ed.Text.LogicalCaretXY := Point(Length(Ed.Text.Lines[5]) + 1, 6);
      MenuPath('Search|Code Completion').Click;
      Deadline := GetTickCount64 + 6000;
      while not Language.CompletionList.Visible and (GetTickCount64 < Deadline) do Pump;
      Check(Language.CompletionList.Visible, 'explicit completion on the same expression');
      Key := VK_ESCAPE;
      Ed.Text.OnKeyDown(Ed.Text, Key, []);
      Check((Key = 0) and not Language.CompletionList.Visible and
        (Ed.Text.Lines[5] = '    total += shapes.front().'), 'Escape cancels without editing');
      // Do not pump between these requests. Dismissing a pending popup
      // must immediately allow a new request, even at the same position.
      MenuPath('Search|Code Completion').Click;
      Language.Dismiss(nil);
      MenuPath('Search|Code Completion').Click;
      Deadline := GetTickCount64 + 6000;
      while not Language.CompletionList.Visible and (GetTickCount64 < Deadline) do Pump;
      Check(Language.CompletionList.Visible, 'request immediately after dismissing a pending completion');
      Language.Dismiss(nil);
    end;
  end;
end;

var
  PromptCount: Integer;
  PromptMissing, PromptModified: Boolean;
  PromptAnswer: TModalResult;

type TDone = function: Boolean is nested;

function TestDiskPrompt(const Path: String; Missing, Modified: Boolean): TModalResult;
begin
  Inc(PromptCount);
  PromptMissing := Missing;
  PromptModified := Modified;
  Result := PromptAnswer;
end;

// Pump messages (and so the IDE's file monitor) until Done or the timeout.
function WaitFor(Done: TDone; Seconds: Integer = 4): Boolean;
var Deadline: QWord;
begin
  Deadline := GetTickCount64 + QWord(Seconds) * 1000;
  repeat
    Application.ProcessMessages;
    Sleep(20);
    Result := Assigned(Done) and Done();
  until Result or (GetTickCount64 > Deadline);
end;

procedure ExternalChanges(const D: String);
var A, B: String; Ed: TEditor; OldPrompt: TDiskPrompt;
  function Line0(const S: String): Boolean;
  begin
    Result := Ed.Text.Lines[0] = S;
  end;
  function Reloaded: Boolean; begin Result := Line0('int changed_outside;') end;
  function Third: Boolean; begin Result := Line0('int third_outside_edit;') end;
  function Asked: Boolean; begin Result := PromptCount > 0 end;
  function AskedThree: Boolean; begin Result := PromptCount = 3 end;
  function SecondClosed: Boolean; begin Result := not Assigned(MainForm.FindEditor(B)) end;
begin
  OldPrompt := DiskPrompt;
  DiskPrompt := TestDiskPrompt;
  A := D + 'external.cpp';
  B := D + 'second.cpp';
  TFile.WriteAllText(A, 'int a;'#13#10);
  TFile.WriteAllText(B, 'int b;'#13#10);
  MainForm.OpenFile(B);
  MainForm.OpenFile(A);
  Ed := MainForm.Editor;
  PromptCount := 0;
  TFile.WriteAllText(A, 'int changed_outside;'#13#10);
  Check(WaitFor(Reloaded) and not Ed.Text.Modified and (PromptCount = 0),
    'clean buffer reloads after an external change');
  TFile.WriteAllText(A, 'int changed_outside;'#13#10);
  WaitFor(nil, 2);
  Check((PromptCount = 0) and not Ed.Text.Modified, 'rewriting identical bytes is not a change');
  Ed.Text.LogicalCaretXY := Point(1, 1);
  TypeText(Ed, '//');
  PromptAnswer := mrNo;
  TFile.WriteAllText(A, 'int second_outside_edit;'#13#10);
  Check(WaitFor(Asked) and PromptModified and not PromptMissing and
    (Ed.Text.Lines[0] = '//int changed_outside;') and Ed.Text.Modified, 'modified buffer asks and keeps mine');
  WaitFor(nil, 2);
  Check(PromptCount = 1, 'the same disk change is asked about once');
  Check(Ed.ChangedOnDisk, 'saving after keep mine still asks before overwriting');
  PromptAnswer := mrYes;
  TFile.WriteAllText(A, 'int third_outside_edit;'#13#10);
  Check(WaitFor(Third) and (PromptCount = 2) and not Ed.Text.Modified, 'reload answer replaces the modified buffer');
  PromptAnswer := mrNo;
  RenameFile(A, D + 'renamed.cpp');
  Check(WaitFor(AskedThree) and PromptMissing and Assigned(MainForm.FindEditor(A)) and Ed.Text.Modified,
    'renamed file kept open as unsaved');
  WaitFor(nil, 2);
  Check(PromptCount = 3, 'a removed file is reported once');
  PromptAnswer := mrYes;
  DeleteFile(B);
  Check(WaitFor(SecondClosed) and (PromptCount = 4), 'deleted clean file closed on request');
  Ed.Text.Modified := False;
  MainForm.EditorPageControlLeft.ActivePage := Ed;
  MenuPath('File|Close').Click;
  DiskPrompt := OldPrompt;
end;

function LinesText(const A: TArray<Integer>): String;
var I: Integer;
begin
  Result := '';
  for I in A do Result := Result + IntToStr(I) + ' ';
  Result := Trim(Result);
end;

// Breakpoints move with lines inserted, deleted and joined above or on them (TSynEditMarkList rules).
procedure BreakpointEdits(const D: String);
var Src: String; Ed: TEditor; I: Integer; Body: String;
  procedure Key(Line, Col: Integer; Cmd: TSynEditorCommand);
  begin
    Ed.Text.LogicalCaretXY := Point(Col, Line);
    Ed.Text.CommandProcessor(Cmd, #0, nil);
  end;
  function Lines: String;
  begin
    Result := LinesText(MainForm.Debugger.BreakpointLines(Src));
  end;
begin
  Src := D + 'breakpoints.cpp';
  Body := '';
  for I := 1 to 10 do Body := Body + 'int l' + IntToStr(I) + ';'#13#10;
  TFile.WriteAllText(Src, Body);
  MainForm.OpenFile(Src);
  Ed := MainForm.Editor;
  MainForm.Debugger.ToggleBreakpoint(Src, 5);
  MainForm.Debugger.ToggleBreakpoint(Src, 8);
  Check(Lines = '5 8', 'breakpoints set ' + Lines);
  Key(3, 8, ecLineBreak);
  Check(Lines = '6 9', 'Enter at the end of a line above moves both ' + Lines);
  Key(6, 1, ecLineBreak);
  Check(Lines = '7 10', 'Enter at the start of a breakpoint line moves it ' + Lines);
  Key(7, 3, ecLineBreak);
  Check(Lines = '7 11', 'Enter inside a breakpoint line keeps it ' + Lines);
  Key(2, 1, ecDeleteLine);
  Check(Lines = '6 10', 'deleting a line above moves both up ' + Lines);
  Key(6, 1, ecDeleteLastChar);
  Check(Lines = '5 9', 'Backspace joins a breakpoint line onto the line above ' + Lines);
  MainForm.Debugger.ToggleBreakpoint(Src, 6);
  Key(6, 1, ecDeleteLastChar);
  Check(Lines = '5 8', 'two breakpoints joined onto one line keep one ' + Lines);
  Ed.Text.Undo;
  Check(Lines = '5 9', 'undo of the join moves the breakpoint below back ' + Lines);
  Ed.Text.Modified := False;
  MenuPath('File|Close').Click;
  Check(Lines = '5 9', 'breakpoints of a closed file keep their lines');
end;

// Files changed outside the IDE: a breakpoint follows its statement when that text is on
// exactly one line, and is removed with a message otherwise (never put on another statement).
procedure ExternalBreakpoints(const D: String);
var Src, Body: String; Values, Files: TStringList;
  function Lines: String;
  begin
    Result := LinesText(MainForm.Debugger.BreakpointLines(Src));
  end;
  function Reloaded: Boolean;
  var Deadline: QWord;
  begin
    // The disk check compares size and write time; wait for a new time stamp.
    Deadline := GetTickCount64 + 3000;
    repeat
      MainForm.CheckDiskChanges;
      Result := Pos('Reloaded', MainForm.Statusbar.SimpleText) > 0;
      if not Result then Sleep(50);
    until Result or (GetTickCount64 > Deadline);
  end;
begin
  Src := D + 'external-bp.cpp';
  Body := 'int main() {'#13#10'  int a = 1;'#13#10'  int b = 2;'#13#10'  a += b;'#13#10'  return a + b;'#13#10'}'#13#10;
  TFile.WriteAllText(Src, Body);
  MainForm.OpenFile(Src);
  MainForm.Debugger.ToggleBreakpoint(Src, 3);
  MainForm.Debugger.ToggleBreakpoint(Src, 5);
  Check(Lines = '3 5', 'breakpoints before the external change ' + Lines);
  // Two lines added above: both statements moved down.
  MainForm.Statusbar.SimpleText := '';
  TFile.WriteAllText(Src, '// header'#13#10'#include <cstdio>'#13#10 + Body);
  Check(Reloaded and (Lines = '5 7'), 'breakpoints follow their statements after a reload ' + Lines);
  // 'int b = 2;' twice and the return statement gone: both removed, with a message.
  MainForm.Statusbar.SimpleText := '';
  TFile.WriteAllText(Src, 'int main() {'#13#10'  int b = 2;'#13#10'  int a = 1;'#13#10'  int b = 2;'#13#10 +
    '  return a;'#13#10'}'#13#10);
  Check(Reloaded and (Lines = '') and (Pos('is on more than one line', MainForm.Statusbar.SimpleText) > 0) and
    (Pos('is no longer there', MainForm.Statusbar.SimpleText) > 0),
    'ambiguous and removed statements lose their breakpoints, with a message ' + Lines);
  // Saved state of a closed file: the statement moved while the IDE was not looking.
  TFile.WriteAllText(Src, Body);
  Check(Reloaded, 'reloaded the original text');
  MainForm.Debugger.ToggleBreakpoint(Src, 4);
  Values := TStringList.Create;
  Files := TStringList.Create;
  try
    Files.Add(Src);
    MainForm.Debugger.ExportState(Values, '', Files, False);
    Check(Values.Values['BreakpointLine0'] = 'a += b;', 'line text saved with the breakpoint ' + Values.CommaText);
    MainForm.Editor.Text.Modified := False;
    MenuPath('File|Close').Click;
    TFile.WriteAllText(Src, 'int main() {'#13#10'  int a = 1;'#13#10'  int b = 2;'#13#10'  b++;'#13#10 +
      '  a += b;'#13#10'  return a + b;'#13#10'}'#13#10);
    MainForm.Debugger.ImportState(Values, '', Files, False);
    Check(Lines = '5', 'saved breakpoint follows its statement in a closed file ' + Lines);
    Check(Pos('moved from line 4 to line 5', MainForm.Statusbar.SimpleText) > 0, 'move reported ' +
      MainForm.Statusbar.SimpleText);
    // Older state without the line text: the saved line is used as before.
    Values.Clear;
    Values.Add('Breakpoint0=2,' + Src);
    MainForm.Debugger.ImportState(Values, '', Files, False);
    Check(Lines = '2', 'state without line text keeps its line');
    MainForm.Debugger.ToggleBreakpoint(Src, 2);
  finally
    Files.Free;
    Values.Free;
  end;
end;

procedure FileCommands(const D: String); forward;

// Edit menu: Delphi's comment commands, indent, line commands and bookmarks.
procedure EditCommands(const D: String);
var Ed: TSynEdit;
  procedure Run(const Path: String);
  begin
    MenuPath(Path).Click;
  end;
  function Body: String;
  begin
    Result := StringReplace(TrimRight(Ed.Lines.Text), LineEnding, '|', [rfReplaceAll]);
  end;
  procedure Select(X1, Y1, X2, Y2: Integer);
  begin
    Ed.BlockBegin := Point(X1, Y1);
    Ed.BlockEnd := Point(X2, Y2);
  end;
begin
  MainForm.OpenFile('');
  Ed := MainForm.Editor.Text;
  Ed.Lines.Text := 'int a;'#13#10'  int b;'#13#10'int c;'#13#10'int d;';
  Ed.LogicalCaretXY := Point(4, 1);
  Run('Edit|Comment');
  Check((Body = '//int a;|  int b;|int c;|int d;') and (Ed.LogicalCaretXY.X = 6), 'Comment: the caret line, caret kept ' + Body);
  Select(3, 2, 1, 4);
  Run('Edit|Comment');
  Check(Body = '//int a;|//  int b;|//int c;|int d;', 'Comment: a selection ending in column 1 leaves that line out ' + Body);
  Ed.Undo;
  Check(Body = '//int a;|  int b;|int c;|int d;', 'one undo restores every commented line ' + Body);
  Ed.Redo;
  Select(1, 1, 3, 3);
  Run('Edit|Toggle Comment');
  Check(Body = 'int a;|  int b;|int c;|int d;', 'Toggle Comment uncomments fully commented lines ' + Body);
  Select(1, 3, 3, 4);
  Run('Edit|Toggle Comment');
  Run('Edit|Toggle Comment');
  Check(Body = 'int a;|  int b;|int c;|int d;', 'Toggle Comment twice restores ' + Body);
  Ed.Lines[1] := '  // int b;';
  Ed.LogicalCaretXY := Point(1, 2);
  Ed.BlockBegin := Ed.LogicalCaretXY;
  Ed.BlockEnd := Ed.LogicalCaretXY;
  Run('Edit|Uncomment');
  Check(Ed.Lines[1] = '   int b;', 'Uncomment removes // after the indentation: "' + Ed.Lines[1] + '"');
  Ed.Lines[2] := 'int c = 1 + 2;';
  Select(9, 3, 14, 3);
  Run('Edit|Toggle Inline Comment');
  Check((Ed.Lines[2] = 'int c = /*1 + 2*/;') and (Ed.SelText = '/*1 + 2*/'), 'Toggle Inline Comment wraps the selection ' + Ed.Lines[2]);
  Run('Edit|Toggle Inline Comment');
  Check((Ed.Lines[2] = 'int c = 1 + 2;') and (Ed.SelText = '1 + 2'), 'and unwraps it ' + Ed.Lines[2]);
  Ed.Lines.Text := 'a'#13#10'b'#13#10'c';
  Select(1, 1, 2, 2);
  Run('Edit|Indent');
  Check(StartsStr(' ', Ed.Lines[0]) and StartsStr(' ', Ed.Lines[1]) and (Ed.Lines[2] = 'c'), 'Indent shifts the selected lines ' + Body);
  Run('Edit|Unindent');
  Check(Body = 'a|b|c', 'Unindent shifts them back ' + Body);
  Ed.LogicalCaretXY := Point(1, 1);
  Ed.BlockBegin := Ed.LogicalCaretXY;
  Ed.BlockEnd := Ed.LogicalCaretXY;
  Run('Edit|Duplicate Line');
  Check(Body = 'a|a|b|c', 'Duplicate Line ' + Body);
  Run('Edit|Delete Line');
  Check(Body = 'a|b|c', 'Delete Line ' + Body);
  Ed.LogicalCaretXY := Point(1, 3);
  Run('Edit|Move Selection Up');
  Check((Body = 'a|c|b') and (Ed.CaretY = 2), 'Move Selection Up ' + Body);
  Run('Edit|Move Selection Down');
  Check((Body = 'a|b|c') and (Ed.CaretY = 3), 'Move Selection Down ' + Body);
  Select(1, 1, 1, 3);
  Run('Edit|Move Selection Down');
  Check((Body = 'c|a|b') and (Ed.BlockBegin.Y = 2) and (Ed.SelText = 'a' + LineEnding + 'b'),
    'two selected lines move down, selection follows ' + Body + ' / ' + Ed.SelText);
  Ed.Undo;
  Check(Body = 'a|b|c', 'one undo puts them back ' + Body);
  Ed.LogicalCaretXY := Point(1, 3);
  Ed.BlockBegin := Ed.LogicalCaretXY;
  Ed.BlockEnd := Ed.LogicalCaretXY;
  Run('Edit|Move Selection Down');
  Check(Body = 'a|b|c', 'the last line does not move down');
  Ed.LogicalCaretXY := Point(1, 2);
  Run('Edit|Toggle Bookmark|Bookmark 3');
  Ed.LogicalCaretXY := Point(1, 3);
  Run('Edit|Goto Bookmark|Bookmark 3');
  Check(Ed.CaretY = 2, 'Goto Bookmark returns to the toggled line');
  Run('Edit|Toggle Bookmark|Bookmark 3');
  Ed.LogicalCaretXY := Point(1, 3);
  Run('Edit|Goto Bookmark|Bookmark 3');
  Check(Ed.CaretY = 3, 'toggling again removes the bookmark');
  Check((MenuPath('Edit|Comment').ShortCut = ShortCut(VK_OEM_PERIOD, [ssCtrl])) and
    (MenuPath('Edit|Toggle Comment').ShortCut = ShortCut(VK_OEM_2, [ssCtrl])) and
    (MenuPath('Edit|Duplicate Line').ShortCut = ShortCut(VK_E, [ssCtrl])) and
    (MenuPath('Edit|Indent').ShortCut = 0), 'Delphi shortcuts; Tab stays the editor''s');
  Ed.Modified := False;
  Run('File|Close');
end;

// Window > Next/Previous/Swap Header/Source, Search Again Backwards and Help > About.
procedure WindowCommands(const D: String);
var Src, Hdr, Other: String; Search: TSearchSettings;
begin
  Src := D + 'swap.cpp';
  Hdr := D + 'swap.hpp';
  Other := D + 'lonely.c';
  TFile.WriteAllText(Src, 'x x x'#13#10);
  TFile.WriteAllText(Hdr, '#pragma once'#13#10);
  TFile.WriteAllText(Other, 'int y;'#13#10);
  MainForm.OpenFile(Src);
  MenuPath('Window|Swap Header/Source').Click;
  Check(SameFileName(MainForm.Editor.FileName, Hdr), 'Swap Header/Source opens the header');
  MenuPath('Window|Swap Header/Source').Click;
  Check(SameFileName(MainForm.Editor.FileName, Src), 'and goes back to the source');
  MainForm.OpenFile(Other);
  MenuPath('Window|Swap Header/Source').Click;
  Check(SameFileName(MainForm.Editor.FileName, Other) and (Pos('No matching', MainForm.Statusbar.SimpleText) > 0),
    'no counterpart: stays, with a message');
  // Tabs: swap.cpp, swap.hpp, lonely.c.
  MainForm.OpenFile(Hdr);
  MenuPath('Window|Next').Click;
  Check(SameFileName(MainForm.Editor.FileName, Other), 'Next goes to the following tab');
  MenuPath('Window|Next').Click;
  Check(SameFileName(MainForm.Editor.FileName, Src), 'Next wraps to the first tab');
  MenuPath('Window|Previous').Click;
  Check(SameFileName(MainForm.Editor.FileName, Other), 'Previous wraps to the last tab');
  Check((MenuPath('Window|Next').ShortCut = ShortCut(VK_TAB, [ssCtrl])) and
    (MenuPath('Window|Swap Header/Source').ShortCut = ShortCut(VK_Q, [ssCtrl])), 'Delphi window shortcuts');
  // Search Again Backwards after a search: from the caret towards the start.
  MainForm.OpenFile(Src);
  with MainForm.Editor.Text do begin
    LogicalCaretXY := Point(6, 1);
    BlockBegin := LogicalCaretXY;
    BlockEnd := LogicalCaretXY;
  end;
  Search := MainForm.SearchSettings;
  Search.Find := 'x';
  Search.WholeWord := False;
  Search.MatchCase := False;
  MainForm.SearchSettings := Search;
  MenuPath('Search|Search Again Backwards').Click;
  Check(MainForm.Editor.Text.BlockBegin.X = 5, 'Search Again Backwards finds the previous match ' +
    IntToStr(MainForm.Editor.Text.BlockBegin.X));
  MenuPath('Search|Search Again Backwards').Click;
  Check(MainForm.Editor.Text.BlockBegin.X = 3, 'and the one before ' + IntToStr(MainForm.Editor.Text.BlockBegin.X));
  MenuPath('Search|Search Again').Click;
  Check(MainForm.Editor.Text.BlockBegin.X = 5, 'Search Again goes forwards again');
  Check(MenuPath('Search|Search Again Backwards').ShortCut = ShortCut(VK_F3, [ssShift]), 'Shift+F3');
  while Assigned(MainForm.Editor) do begin
    MainForm.Editor.Text.Modified := False;
    MenuPath('File|Close').Click;
  end;
  Check(Assigned(MenuPath('Help|About')), 'Help > About exists');
end;

// Edit > Insert: Delphi's default templates in codeinsertion.ini, the caret at '*|*',
// replacing a selection, one undo step, and templates read back from the file.
procedure InsertCommands(const D: String);
var Ini, Src: String; T: TCodeTemplates; S: String; L, C: Integer; Saved: TStringList;
begin
  Ini := ExtractFilePath(MainForm.SettingsFile) + 'codeinsertion.ini';
  Check(FileExists(Ini), 'first start writes the default code templates');
  T := TCodeTemplates.Create;
  Saved := TStringList.Create;
  try
    T.Load(Ini);
    Check((T.Count = 19) and (T[0].Caption = 'MessageBox') and (T[4].Caption = 'for()') and (T[4].Sep = 2) and
      (T[14].Caption = '#ifndef/else') and (T[15].Language = 'Python'), 'Delphi''s fifteen defaults and Python examples ' + IntToStr(T.Count));
    Saved.LoadFromFile(Ini);
    Check((Saved.IndexOf('[Main_Window_Proc]') >= 0) and (Saved.IndexOf('Line=for(*|*;;) {$_}') >= 0),
      'Delphi''s file format: spaces as _, lines joined with $_');
    S := 'ab'#13#10'c*|*d';
    Check(TemplateCaret(S, L, C) and (S = 'ab'#13#10'cd') and (L = 1) and (C = 2), 'caret mark position');
    Src := D + 'insert.cpp';
    TFile.WriteAllText(Src, 'int main() {'#13#10'    x;'#13#10'}'#13#10);
    MainForm.OpenFile(Src);
    with MainForm.Editor.Text do begin
      // Select "x" and insert for(): the selection is replaced and the caret lands in for(|;;).
      BlockBegin := Classes.Point(5, 2);
      BlockEnd := Classes.Point(6, 2);
    end;
    MenuPath('Edit|Insert|for()').Click;
    with MainForm.Editor.Text do begin
      Check((Lines[1] = '    for(;;) {') and (Lines[2] = '};') and (LogicalCaretXY.X = 9) and (LogicalCaretXY.Y = 2),
        'for() replaces the selection, caret at the mark: ' + Lines[1] + '|' + Lines[2] + ' ' +
        IntToStr(LogicalCaretXY.X) + ',' + IntToStr(LogicalCaretXY.Y));
      Undo;
      Check(Lines[1] = '    x;', 'one undo removes the template');
      LogicalCaretXY := Classes.Point(1, 1);
      BlockBegin := LogicalCaretXY;
      BlockEnd := LogicalCaretXY;
    end;
    MenuPath('Edit|Insert|Comment Header').Click;
    with MainForm.Editor.Text do begin
      Check((Lines[0] = '/*') and (TrimRight(Lines[1]) = #9'Name:') and (Pos(#9'Date: ', Lines[4]) = 1) and (Lines[6] = '*/') and
        (Lines[7] = 'int main() {') and (LogicalCaretXY.Y = 1) and (LogicalCaretXY.X = 1),
        'Comment Header above the code, caret where it started: ' + StringReplace(Copy(Text, 1, 80), #13#10, '|', [rfReplaceAll]) +
        ' ' + IntToStr(LogicalCaretXY.X) + ',' + IntToStr(LogicalCaretXY.Y));
      Undo;
    end;
    TFile.WriteAllText(D + 'legacy-snippets.ini', '[My_template]'#13#10'Desc=custom'#13#10'Line=custom *|*code'#13#10);
    T.Load(D + 'legacy-snippets.ini');
    Check((T[0].Caption = 'My template') and (T[0].Code = 'custom *|*code') and (T.Count = 5),
      'legacy custom templates retained with Python examples');
    // Templates come from the file: an edited file shows its templates after a restart.
    T.Clear;
    T.Add('Hello & Bye', 'greeting', 'puts("*|*");', 1);
    T.Add('Second', '', 'a'#13#10'b', 2, 'Python');
    T.Save(Ini);
    T.Load(Ini);
    Check((T.Count = 2) and (T[0].Caption = 'Hello & Bye') and (T[1].Code = 'a'#13#10'b') and (T[0].Code = 'puts("*|*");') and (T[1].Language = 'Python'),
      'templates round-trip through codeinsertion.ini');
    Check(Assigned(MenuPath('Edit|Insert|Code Templates')), 'Code Templates editor in the menu');
    with MainForm.Editor.Text do begin
      LogicalCaretXY := Classes.Point(1, 1);
      BlockBegin := LogicalCaretXY;
      BlockEnd := LogicalCaretXY;
    end;
    MenuPath('Edit|Insert|Python Snippets|Python function').Click;
    Check(Pos('def name():', MainForm.Editor.Text.Lines[0]) = 1, 'Python snippet inserts in buffer');
    MainForm.Editor.Text.Undo;
    Check(MainForm.Editor.Text.Lines[0] = 'int main() {', 'one undo removes Python snippet');
  finally
    T.Free;
    Saved.Free;
  end;
  MainForm.Editor.Text.Modified := False;
  MenuPath('File|Close').Click;
  // Leave Delphi's defaults for the next test run.
  DeleteFile(Ini);
end;

var Copied: String;
procedure CaptureCopy(const S: String);
begin
  Copied := S;
end;

var NewUnitAnswer: Boolean; NewUnitChoice: String;
function TestNewUnitPrompt: Boolean;
begin
  Result := NewUnitAnswer;
end;
function TestNewUnitFile(const Suggested: String): String;
begin
  if NewUnitChoice = '*' then Result := Suggested else Result := NewUnitChoice;
end;

// File > New Source File with a project open, and Project > New Unit.
procedure NewUnits(const D: String);
var Count: Integer; Dev: String; OldPrompt: TNewUnitPrompt; OldFile: TNewUnitFile;
begin
  OldPrompt := NewUnitPrompt;
  OldFile := NewUnitFile;
  NewUnitPrompt := TestNewUnitPrompt;
  NewUnitFile := TestNewUnitFile;
  Count := Length(MainForm.Project.UnitFiles);
  NewUnitAnswer := True;
  NewUnitChoice := '*';
  MenuPath('File|New Source File').Click;
  Check((Length(MainForm.Project.UnitFiles) = Count + 1) and FileExists(D + 'untitled1.cpp') and
    MainForm.Project.HasFile(D + 'untitled1.cpp') and SameFileName(MainForm.Editor.FileName, D + 'untitled1.cpp'),
    'New Source File, Yes: a new unit in the project folder, opened');
  Dev := TFile.ReadAllText(MainForm.Project.FileName);
  Check(Pos('FileName=untitled1.cpp', Dev) > 0, 'and saved in the .dev');
  MenuPath('Project|New Unit').Click;
  Check(MainForm.Project.HasFile(D + 'untitled2.cpp'), 'Project > New Unit suggests the next free name');
  NewUnitAnswer := False;
  MenuPath('File|New Source File').Click;
  Check((MainForm.Editor.FileName = '') and (Length(MainForm.Project.UnitFiles) = Count + 2),
    'No: an untitled file outside the project');
  MainForm.Editor.Text.Modified := False;
  MenuPath('File|Close').Click;
  NewUnitChoice := '';
  MenuPath('Project|New Unit').Click;
  Check(Length(MainForm.Project.UnitFiles) = Count + 2, 'cancelling the file name adds nothing');
  TFile.WriteAllText(D + 'existing extra.cpp', 'int kept = 1;'#13#10);
  NewUnitChoice := D + 'existing extra.cpp';
  MenuPath('Project|New Unit').Click;
  Check(MainForm.Project.HasFile(NewUnitChoice) and (TFile.ReadAllText(NewUnitChoice) = 'int kept = 1;'#13#10),
    'an existing file is added as it is, never emptied');
  NewUnitPrompt := OldPrompt;
  NewUnitFile := OldFile;
end;

// The editor's and the Messages list's context menus (Delphi's EditorPopup and MessagePopup).
procedure ContextMenus(const D: String);
var Src, Saved: String; Popup: TPopupMenu; I: Integer; Names: String; Rows: TListView;
  Previous: procedure(const S: String); Key: Word;
  function Find(const Caption: String): TMenuItem;
  var J: Integer;
  begin
    Result := nil;
    for J := 0 to Popup.Items.Count - 1 do
      if StartsStr(Caption, StringReplace(Popup.Items[J].Caption, '&', '', [rfReplaceAll])) then Exit(Popup.Items[J]);
  end;
begin
  Src := D + 'popup.cpp';
  TFile.WriteAllText(Src, 'int a;'#13#10'int b;'#13#10);
  MainForm.OpenFile(Src);
  Popup := MainForm.Editor.Text.PopupMenu;
  Check(Assigned(Popup), 'editors have a context menu');
  Popup.OnPopup(Popup);
  Names := '';
  for I := 0 to Popup.Items.Count - 1 do
    Names := Names + '|' + StringReplace(Popup.Items[I].Caption, '&', '', [rfReplaceAll]);
  Check((Pos('Undo'#9'Ctrl+Z', Names) > 0) and (Pos('Cut', Names) > 0) and (Pos('Toggle Comment'#9, Names) > 0) and
    (Pos('Goto Declaration', Names) > 0) and (Pos('Toggle Breakpoint'#9'F4', Names) > 0) and
    (Pos('Swap Header/Source', Names) > 0) and not StartsStr('|-', Names) and not EndsStr('|-', Names) and
    (Pos('|-|-', Names) = 0), 'editor menu: Delphi''s commands with their keys ' + Names);
  Check(Assigned(Find('Insert')) and (Find('Insert').Count = MenuPath('Edit|Insert').Count), 'with the Insert templates');
  for I := 0 to Popup.Items.Count - 1 do
    Check(Popup.Items[I].ShortCut = 0, 'keys only in the caption, so they run once: ' + Popup.Items[I].Caption);
  MainForm.Editor.Text.LogicalCaretXY := Classes.Point(1, 2);
  Find('Toggle Comment').Click;
  Check(MainForm.Editor.Text.Lines[1] = '//int b;', 'a context menu command acts on the editor: ' + MainForm.Editor.Text.Lines[1]);
  // Rebuilt each time: no items pile up.
  I := Popup.Items.Count;
  Popup.OnPopup(Popup);
  Check(Popup.Items.Count = I, 'the menu is rebuilt, not appended');
  MainForm.Editor.Text.Modified := False;
  MenuPath('File|Close').Click;
  // Messages: Copy (selected rows), Copy All, Save All, Clear.
  Rows := MainForm.Messages.Rows;
  MainForm.Messages.Clear;
  MainForm.Messages.Parse(D + 'a.cpp:3:5: error: first problem', D, False);
  MainForm.Messages.Parse(D + 'b.cpp:7:1: warning: second problem', D, False);
  Check(Rows.Items.Count = 2, 'two messages ' + IntToStr(Rows.Items.Count));
  Previous := CopyText;
  CopyText := CaptureCopy;
  try
    Popup := Rows.PopupMenu;
    Check(Assigned(Popup) and (Popup.Items.Count = 4), 'Messages has Delphi''s context menu');
    Rows.Items[1].Selected := True;
    Copied := '';
    Popup.OnPopup(Popup);
    Popup.Items[0].Click;
    Check((Pos('second problem', Copied) > 0) and (Pos('first problem', Copied) = 0) and
      (Copied = '7'#9'1'#9 + D + 'b.cpp'#9'[Warning] second problem' + LineEnding), 'Copy: the selected row ' + Copied);
    Popup.Items[1].Click;
    Check((Pos('first problem', Copied) > 0) and (Pos('second problem', Copied) > 0), 'Copy All: every row');
    Saved := D + 'messages.txt';
    MainForm.Messages.SaveTo(Saved);
    Check(TFile.ReadAllText(Saved) = Copied, 'Save All writes what Copy All copies');
    Copied := '';
    Key := VK_C;
    Rows.OnKeyDown(Rows, Key, [ssCtrl]);
    Check((Key = 0) and (Pos('second problem', Copied) > 0), 'Ctrl+C copies the selection');
    Popup.Items[3].Click;
    Popup.OnPopup(Popup);
    Check((Rows.Items.Count = 0) and not Popup.Items[0].Enabled and not Popup.Items[1].Enabled, 'Clear empties the list');
  finally CopyText := Previous end;
  // Files dropped on the window: every file, or only the first project when one is among them.
  TFile.WriteAllText(D + 'dropped one.cpp', 'int one;'#13#10);
  TFile.WriteAllText(D + 'dropped two.h', 'int two;'#13#10);
  I := MainForm.EditorPageControlLeft.PageCount;
  MainForm.DropFiles(MainForm, [D + 'dropped one.cpp', D, D + 'dropped two.h']);
  Check((MainForm.EditorPageControlLeft.PageCount = I + 2) and SameFileName(MainForm.Editor.FileName, D + 'dropped two.h') and
    (Pos('1 dropped folder', MainForm.Statusbar.SimpleText) > 0), 'dropped files open, a dropped folder is skipped');
  while Assigned(MainForm.Editor) do begin
    MainForm.Editor.Text.Modified := False;
    MenuPath('File|Close').Click;
  end;
  if Assigned(MainForm.Project) then MenuPath('File|Close Project').Click;
  TFile.WriteAllText(D + 'dropped.dev', '[Project]'#13#10'FileName=dropped.dev'#13#10'Name=Dropped'#13#10'UnitCount=1'#13#10 +
    'Type=1'#13#10'IsCpp=1'#13#10'[Unit1]'#13#10'FileName=dropped three.cpp'#13#10);
  TFile.WriteAllText(D + 'dropped three.cpp', 'int main() { return 0; }'#13#10);
  MainForm.DropFiles(MainForm, [D + 'dropped one.cpp', D + 'dropped.dev']);
  Check(Assigned(MainForm.Project) and SameFileName(MainForm.Project.FileName, D + 'dropped.dev') and
    ((MainForm.Editor = nil) or not SameFileName(MainForm.Editor.FileName, D + 'dropped one.cpp')),
    'a dropped project opens alone, as Delphi''s OpenFileList');
  NewUnits(D);
  MenuPath('File|Close Project').Click;
  while Assigned(MainForm.Editor) do begin
    MainForm.Editor.Text.Modified := False;
    MenuPath('File|Close').Click;
  end;
  // Both menus follow the style: the dark menu painter in Lapis++ Dark, native menus in Light.
  MainForm.OpenFile(Src);
  Popup := MainForm.Editor.Text.PopupMenu;
  MenuPath('View|Lapis++ Dark').Click;
  Popup.OnPopup(Popup);
  Check(Assigned(Rows.PopupMenu.OnDrawItem) and Assigned(Popup.OnDrawItem), 'both context menus drawn dark in Lapis++ Dark');
  MenuPath('View|Lapis++ Light').Click;
  Popup.OnPopup(Popup);
  Check(not Assigned(Rows.PopupMenu.OnDrawItem) and not Assigned(Popup.OnDrawItem), 'and native again in Lapis++ Light');
  MainForm.Editor.Text.Modified := False;
  MenuPath('File|Close').Click;
end;

// CPU window: current instruction selected, Delphi's copy shortcuts, row copy, and a
// backtrace frame followed with Enter as with a click.
procedure CpuWindow(const D: String);
var F: TCPUForm; Rec: TMIRecord; Key: Word; Src, Code: String; Saved: procedure(const S: String);
begin
  Src := D + 'cpu frame.cpp';
  TFile.WriteAllText(Src, 'int f() {'#13#10'  return 1;'#13#10'}'#13#10'int main() { return f(); }'#13#10);
  Code := 'Dump of assembler code for function f():'#13#10'   0x1 <+0>: push %rbp'#13#10 +
    '=> 0x2 <+1>: mov %rsp,%rbp'#13#10'End of assembler dump.';
  Saved := CopyText;
  CopyText := CaptureCopy;
  F := TCPUForm.CreateFor(nil, True);
  Rec := ParseMILine(TEncoding.UTF8.GetBytes('^done,stack=[frame={level="0",func="f",file="cpu frame.cpp",fullname="' +
    StringReplace(Src, '\', '\\', [rfReplaceAll]) + '",line="2"},frame={level="1",func="main",line="4"}]'));
  try
    F.Show;
    F.SetAssembly(Code);
    F.SetRegisters('rax 0x1 1'#10'rip 0x2 0x2 <f()+1>');
    F.SetStack(Rec.Results.Get('stack'));
    Check(StartsStr('=> 0x2', F.Assembly.SelText), 'current instruction selected: ' + F.Assembly.SelText);
    F.ActiveControl := F.Assembly;
    Key := VK_C;
    F.ShortcutKey(F, Key, [ssCtrl]);
    Check((Copied = F.Assembly.SelText) and (Key = 0), 'Ctrl+C copies the selected instruction');
    Key := VK_C;
    F.ShortcutKey(F, Key, [ssCtrl, ssShift]);
    Check(Copied = F.Assembly.Text, 'Ctrl+Shift+C copies all of the disassembly');
    Key := VK_A;
    F.ShortcutKey(F, Key, [ssCtrl]);
    Check(F.Assembly.SelLength = Length(F.Assembly.Text), 'Ctrl+A selects all of the disassembly');
    F.ActiveControl := F.RegisterTable;
    F.RegisterTable.Items[1].Selected := True;
    Key := VK_C;
    F.ShortcutKey(F, Key, [ssCtrl]);
    Check(Copied = 'RIP'#9'0x2'#9'0x2 <f()+1>' + LineEnding, 'Ctrl+C copies selected register rows: ' + Copied);
    F.ActiveControl := F.Backtrace;
    F.Backtrace.Items[0].Selected := True;
    Key := VK_RETURN;
    F.Backtrace.OnKeyDown(F.Backtrace, Key, []);
    Check(Assigned(MainForm.Editor) and SameFileName(MainForm.Editor.FileName, Src) and
      (MainForm.Editor.Text.CaretY = 2), 'Enter on a backtrace frame opens its file at the line');
    F.Backtrace.Items[0].Selected := False;
    F.Backtrace.Items[1].Selected := True;
    Key := VK_RETURN;
    F.Backtrace.OnKeyDown(F.Backtrace, Key, []);
    Check(SameFileName(MainForm.Editor.FileName, Src), 'a frame without a file changes nothing');
  finally
    F.Free;
    Rec.Free;
    CopyText := Saved;
  end;
  MainForm.Editor.Text.Modified := False;
  MenuPath('File|Close').Click;
end;

// Dark painting subclasses windows and keeps a state record per tab control: switching to
// the light style must release every one of them, however often the style changes.
procedure ThemeSwitching;
var I, Tabs, Windows: Integer; Light, Dark: TMenuItem;
begin
  if not DarkPaintAvailable then begin Check(True, 'dark painting unavailable: theme switching skipped'); Exit end;
  Light := MenuPath('View|Lapis++ Light');
  Dark := MenuPath('View|Lapis++ Dark');
  Dark.Click;
  Tabs := DarkTabStateCount;
  Windows := DarkWindowCount;
  Check((Tabs > 0) and (Windows >= Tabs), Format('dark style paints %d tab controls, %d windows', [Tabs, Windows]));
  for I := 1 to 20 do begin
    Light.Click;
    if (DarkTabStateCount <> 0) or (DarkWindowCount <> 0) then Break;
    Dark.Click;
    if (DarkTabStateCount <> Tabs) or (DarkWindowCount <> Windows) then Break;
  end;
  Check(I = 20, Format('20 style switches: %d tab states, %d windows after switch %d',
    [DarkTabStateCount, DarkWindowCount, I]));
  Light.Click;
  Check((DarkTabStateCount = 0) and (DarkWindowCount = 0), 'light style releases every tab state and subclass');
end;

function JoinList(L: TStrings): String;
var S: String;
begin
  Result := '';
  for S in L do Result := Result + S + '|';
end;

// Breakpoints, watches and GDB history survive a restart: single files in the config
// folder, projects in their .layout sidecar (other sections kept, the .dev untouched).
procedure DebugPersistence(const D: String);
var
  S, Store, Layout, Dev, DevBefore, Body: String;
  I: Integer;
  procedure Restart;
  begin
    MainForm.Free;
    MainForm := nil;
    Application.CreateForm(TMainForm, MainForm);
    while Assigned(MainForm.Editor) do begin
      MainForm.Editor.Text.Modified := False;
      MenuPath('File|Close').Click;
    end;
  end;
begin
  // Watches and history belong to the project when one is open; start without one.
  MenuPath('File|Close Project').Click;
  S := D + 'persist.cpp';
  Body := '';
  for I := 1 to 12 do Body := Body + 'int p' + IntToStr(I) + ';'#13#10;
  TFile.WriteAllText(S, Body);
  MainForm.OpenFile(S);
  MainForm.Debugger.ToggleBreakpoint(S, 3);
  MainForm.Debugger.ToggleBreakpoint(S, 7);
  MainForm.Debugger.AddWatch('x + 1');
  MainForm.Debugger.RememberCommand('info frame');
  MainForm.Debugger.RememberCommand('print y');
  MenuPath('File|Close').Click;
  Store := StandaloneStateFile(RecoveryConfig, S);
  Check(FileExists(Store) and (Pos(LowerCase(ExtractFilePath(ParamStr(0))), LowerCase(Store)) = 1),
    'single-file state saved in the config folder ' + Store);
  Restart;
  Check(Length(MainForm.Debugger.BreakpointLines(S)) = 0, 'nothing loaded before the file is opened');
  MainForm.OpenFile(S);
  Check(LinesText(MainForm.Debugger.BreakpointLines(S)) = '3 7', 'single-file breakpoints restored');
  Check((JoinList(MainForm.Debugger.Watches) = 'x + 1|') and
    (JoinList(MainForm.Debugger.History) = 'info frame|print y|'), 'single-file watches and GDB history restored ' +
    JoinList(MainForm.Debugger.Watches) + ' ' + JoinList(MainForm.Debugger.History));
  MainForm.Editor.Text.Modified := False;
  MenuPath('File|Close').Click;
  // Invalid entries are skipped; other sections of the file survive the next save.
  TFile.WriteAllText(Store, '[Other]'#13#10'keep=1'#13#10#13#10'[Debugger]'#13#10'Breakpoint0=abc'#13#10 +
    'Breakpoint1=999,' + S + #13#10'Breakpoint2=4,' + D + 'missing.cpp'#13#10'Breakpoint3=5,' + S + #13#10 +
    'Breakpoint4=-2,' + S + #13#10'Watch0=ok'#13#10'Garbage'#13#10);
  Restart;
  MainForm.OpenFile(S);
  Check(LinesText(MainForm.Debugger.BreakpointLines(S)) = '5', 'invalid saved breakpoints skipped ' +
    LinesText(MainForm.Debugger.BreakpointLines(S)));
  MainForm.Editor.Text.Modified := False;
  MenuPath('File|Close').Click;
  Check((Pos('[Other]'#13#10'keep=1', TFile.ReadAllText(Store)) > 0) and
    (Pos('Breakpoint0=5,', TFile.ReadAllText(Store)) > 0) and (Pos('abc', TFile.ReadAllText(Store)) = 0),
    'other sections kept, state rewritten');
  // Project: the .layout sidecar keeps its sections; the .dev is not touched.
  Dev := D + 'LegacyProject.dev';
  Layout := D + 'LegacyProject.layout';
  TFile.WriteAllText(Layout, '[Editors]'#13#10'Focused=0'#13#10#13#10'[Custom]'#13#10'Keep=1'#13#10);
  DevBefore := TFile.ReadAllText(Dev);
  MainForm.OpenFile(Dev);
  MainForm.Debugger.ToggleBreakpoint(D + 'main.cpp', 2);
  MainForm.Debugger.AddWatch('project_watch');
  MenuPath('File|Close Project').Click;
  // [Editors] is the IDE's own (open units and focus); sections it does not know are kept.
  Check((TFile.ReadAllText(Dev) = DevBefore) and (Pos('[Editors]'#13#10'Order=', TFile.ReadAllText(Layout)) = 1) and
    (Pos('[Custom]'#13#10'Keep=1', TFile.ReadAllText(Layout)) > 0) and
    (Pos('Breakpoint0=2,main.cpp', TFile.ReadAllText(Layout)) > 0) and
    (Pos('Watch0=project_watch', TFile.ReadAllText(Layout)) > 0), 'project state in .layout, .dev unchanged');
  Restart;
  MainForm.OpenFile(Dev);
  Check((LinesText(MainForm.Debugger.BreakpointLines(D + 'main.cpp')) = '2') and
    (JoinList(MainForm.Debugger.Watches) = 'project_watch|'), 'project breakpoints and watches restored ' +
    LinesText(MainForm.Debugger.BreakpointLines(D + 'main.cpp')) + ' ' + JoinList(MainForm.Debugger.Watches));
  MenuPath('File|Close Project').Click;
end;

var SaveAnswers: array of TModalResult; SaveAsked: Integer;

// Answers the save prompts in order; a prompt past the list is a test failure (Cancel).
function AnswerSave(const Caption: String): TModalResult;
begin
  if SaveAsked < Length(SaveAnswers) then Result := SaveAnswers[SaveAsked] else Result := mrAbort;
  Inc(SaveAsked);
end;

// File > Reopen (Delphi's [History]), Save All, Close All and Close All Except This.
procedure FileCommands(const D: String);
var A, B, C, Ini: String; R: TRecentFiles; I: Integer; Names: TStringList; Old: TSavePrompt;
  function Reopen: String;
  var J: Integer; M: TMenuItem;
  begin
    Result := '';
    M := MenuPath('File|Reopen');
    for J := 0 to M.Count - 1 do
      if M.Items[J].Hint <> '' then Result := Result + ExtractFileName(M.Items[J].Hint) + ' ';
    Result := Trim(Result);
  end;
  procedure CloseAll;
  begin
    while Assigned(MainForm.Editor) do begin
      MainForm.Editor.Text.Modified := False;
      MenuPath('File|Close').Click;
    end;
  end;
begin
  CloseAll;
  Ini := ExtractFilePath(ParamStr(0)) + 'config-lazarus\devcpp.ini';
  MenuPath('File|Reopen|Clear History').Click;
  Check((Reopen = '') and not MenuPath('File|Reopen|Clear History').Enabled, 'Clear History empties Reopen');
  A := D + 'recent a.cpp';
  B := D + 'recent b.cpp';
  C := D + 'recent c.cpp';
  TFile.WriteAllText(A, 'int a;'#13#10);
  TFile.WriteAllText(B, 'int b;'#13#10);
  TFile.WriteAllText(C, 'int c;'#13#10);
  MainForm.OpenFile(A);
  MainForm.OpenFile(B);
  MenuPath('File|Close').Click;
  MenuPath('File|Close').Click;
  Check(Reopen = 'recent a.cpp recent b.cpp', 'closed files listed, last closed first: ' + Reopen);
  with TMemIniFile.Create(Ini) do try
    Check(SameFileName(ReadString('History', '0', ''), A) and SameFileName(ReadString('History', '1', ''), B),
      'saved as Delphi''s [History] 0=, 1=');
  finally Free end;
  MenuPath('File|Reopen').Items[1].Click;
  Check(SameFileName(MainForm.Editor.FileName, B) and (Reopen = 'recent a.cpp'), 'Reopen opens a file and drops it from the list');
  MainForm.OpenFile(A);
  MainForm.OpenFile(C);
  // Save All: every modified buffer.
  for I := 0 to MainForm.EditorPageControlLeft.PageCount - 1 do
    with TEditor(MainForm.EditorPageControlLeft.Pages[I]).Text do begin
      Lines.Add('// saved');
      Modified := True;
    end;
  MenuPath('File|Save All').Click;
  Check((Pos('// saved', TFile.ReadAllText(A)) > 0) and (Pos('// saved', TFile.ReadAllText(B)) > 0) and
    (Pos('// saved', TFile.ReadAllText(C)) > 0) and not MainForm.Editor.Text.Modified, 'Save All saves every modified file');
  MainForm.OpenFile(B);
  MenuPath('File|Close All Except This').Click;
  Check((MainForm.EditorPageControlLeft.PageCount = 1) and SameFileName(MainForm.Editor.FileName, B),
    'Close All Except This keeps the active file');
  MainForm.OpenFile(A);
  MenuPath('File|Close All').Click;
  Check(MainForm.EditorPageControlLeft.PageCount = 0, 'Close All closes every file');
  // Tabs were b, a: Close All closes from the last tab, so b is the newest entry.
  Check(Reopen = 'recent b.cpp recent a.cpp recent c.cpp', 'closed files back on Reopen: ' + Reopen);
  // A modified file asks; Cancel stops Close All with that file still open.
  MainForm.OpenFile(A);
  MainForm.Editor.Text.Lines.Add('// unsaved');
  MainForm.Editor.Text.Modified := True;
  MainForm.OpenFile(B);
  Old := SavePrompt;
  SavePrompt := AnswerSave;
  SaveAnswers := [mrCancel];
  SaveAsked := 0;
  try
    MenuPath('File|Close All').Click;
  finally SavePrompt := Old end;
  Check((SaveAsked = 1) and Assigned(MainForm.Editor) and SameFileName(MainForm.Editor.FileName, A),
    'Cancel keeps the modified file open');
  CloseAll;
  // Order and limit as Delphi's AddtoHistory and RebuildMRU; missing files are dropped.
  R := TRecentFiles.Create;
  Names := TStringList.Create;
  try
    R.Add(A);
    R.Add(D + 'LegacyProject.dev');
    R.Add(B);
    R.Add(D + 'missing.cpp');
    Check((R.Items.Count = 3) and SameText(ExtractFileName(R.Items[0]), 'LegacyProject.dev') and
      SameFileName(R.Items[1], B), 'projects first, then the newest file: ' + R.Items.CommaText);
    R.Max := 2;
    Check(Length(R.Shown) = 2, 'at most MRUMax entries shown');
    SysUtils.DeleteFile(C);
    R.Add(C);
    Check(R.Items.IndexOf(C) < 0, 'a missing file is not added');
  finally
    Names.Free;
    R.Free;
  end;
end;

// Removing units closes their editors; a modified one asks first and Cancel keeps all.
procedure RemoveUnits(const D: String);
var Dev, A, B, C, DevText: String; E: TEditor; Old: TSavePrompt;
begin
  Dev := D + 'RemoveProject.dev';
  A := D + 'rm_a.cpp'; B := D + 'rm_b.cpp'; C := D + 'rm_c.cpp';
  TFile.WriteAllText(A, 'int a;'#13#10);
  TFile.WriteAllText(B, 'int b;'#13#10);
  TFile.WriteAllText(C, 'int c;'#13#10);
  TFile.WriteAllText(Dev, '[Project]'#13#10'Name=RemoveProject'#13#10'UnitCount=4'#13#10'Type=1'#13#10#13#10 +
    '[Unit1]'#13#10'FileName=rm_a.cpp'#13#10#13#10'[Unit2]'#13#10'FileName=rm_b.cpp'#13#10#13#10 +
    '[Unit3]'#13#10'FileName=rm_c.cpp'#13#10#13#10'[Unit4]'#13#10'FileName=rm_d.cpp'#13#10);
  TFile.WriteAllText(D + 'rm_d.cpp', 'int d;'#13#10);
  Old := SavePrompt;
  SavePrompt := AnswerSave;
  try
    MainForm.OpenFile(Dev);
    MainForm.OpenFile(A);
    MainForm.OpenFile(B);
    MainForm.OpenFile(C);
    for E in [MainForm.FindEditor(A), MainForm.FindEditor(B)] do begin
      E.Text.LogicalCaretXY := Point(1, 2);
      E.Text.SelText := StringReplace(ExtractFileName(E.FileName), 'rm_', 'int ', []).Replace('.cpp', '2;');
    end;
    // Cancel on the second modified editor: nothing is removed, closed or discarded.
    DevText := TFile.ReadAllText(Dev);
    SaveAnswers := [mrNo, mrCancel]; SaveAsked := 0;
    Check(not MainForm.RemoveProjectUnits([A, B, C]) and (SaveAsked = 2) and
      Assigned(MainForm.FindEditor(A)) and MainForm.FindEditor(A).Text.Modified and
      Assigned(MainForm.FindEditor(B)) and MainForm.FindEditor(B).Text.Modified and
      Assigned(MainForm.FindEditor(C)) and MainForm.Project.HasFile(A) and MainForm.Project.HasFile(B) and
      MainForm.Project.HasFile(C) and (TFile.ReadAllText(Dev) = DevText) and
      (TFile.ReadAllText(A) = 'int a;'#13#10), 'cancel keeps every editor, its changes and the project');
    // Yes saves before closing; the unmodified editor closes without a prompt.
    SaveAnswers := [mrYes]; SaveAsked := 0;
    Check(MainForm.RemoveProjectUnits([B, C]) and (SaveAsked = 1) and
      not Assigned(MainForm.FindEditor(B)) and not Assigned(MainForm.FindEditor(C)) and
      not MainForm.Project.HasFile(B) and not MainForm.Project.HasFile(C) and MainForm.Project.HasFile(A) and
      (Pos('int b2;', TFile.ReadAllText(B)) > 0) and (Pos('rm_b.cpp', TFile.ReadAllText(Dev)) = 0),
      'Yes saves, then the units are removed and their editors closed');
    // No closes and discards, as the user chose; the file on disk is unchanged.
    E := MainForm.FindEditor(A);
    SaveAnswers := [mrNo]; SaveAsked := 0;
    Check(Assigned(E) and E.Text.Modified and MainForm.RemoveProjectUnits([A]) and (SaveAsked = 1) and
      not Assigned(MainForm.FindEditor(A)) and not MainForm.Project.HasFile(A) and
      (TFile.ReadAllText(A) = 'int a;'#13#10), 'No closes the editor without saving');
    MenuPath('File|Close Project').Click;
  finally SavePrompt := Old end;
end;

procedure Folding(const D: String); forward;
procedure EditorLayout(const D: String); forward;

type
  TToolTest = class
    Done, Cancelled: Boolean;
    Code: DWORD;
    Output: String;
    procedure Lines(L: TStrings);
    procedure Finished(C: DWORD; WasCancelled: Boolean);
    procedure WaitForTool(R: TExternalRunner);
  end;

procedure TToolTest.Lines(L: TStrings);
begin
  Output := Output + L.Text;
end;

procedure TToolTest.Finished(C: DWORD; WasCancelled: Boolean);
begin
  Code := C;
  Cancelled := WasCancelled;
  Done := True;
end;

procedure TToolTest.WaitForTool(R: TExternalRunner);
var Deadline: QWord;
begin
  Deadline := GetTickCount64 + 15000;
  while R.Running and (GetTickCount64 < Deadline) do begin
    CheckSynchronize(10);
    Application.ProcessMessages;
    Sleep(10);
  end;
  if R.Running then begin
    R.Cancel;
    raise Exception.Create('External tool test timed out.');
  end;
end;

procedure TestExternalTools(const Dir: String);
var T, Loaded: TExternalTools; Context: TToolContext; Command, Work, Root: String;
  Test: TToolTest; Runner: TExternalRunner; Rejected: Boolean;
begin
  Root := Dir + 'tools ü 中';
  ForceDirectories(Root);
  SetLength(T, 1);
  T[0].Name := 'Fixture';
  T[0].Executable := ParamStr(0);
  T[0].Directory := '$(ProjectDir)';
  T[0].Arguments := '--external-child'#13#10'$(ProjectDir)\result.txt'#13#10'$(File)'#13#10'a & b'#13#10'a"b'#13#10'end\';
  Context := Default(TToolContext);
  Context.ProjectDir := Root;
  Context.FileName := Root + '\file ü.py';
  SaveExternalTools(Root + '\tools.json', T);
  LoadExternalTools(Root + '\tools.json', Loaded);
  Check((Length(Loaded) = 1) and (Loaded[0].Arguments = T[0].Arguments), 'external tools settings round trip');
  PrepareExternalTool(Loaded[0], Context, Command, Work);
  Check((Work = Root) and (Pos(QuoteWindowsArgument(ParamStr(0)), Command) = 1), 'external tool paths and substitutions');
  T[0].Directory := Root + '\missing';
  Rejected := False;
  try PrepareExternalTool(T[0], Context, Command, Work) except on E: Exception do Rejected := True end;
  Check(Rejected, 'invalid external tool directory rejected');
  T[0].Directory := '$(Unknown)';
  Rejected := False;
  try PrepareExternalTool(T[0], Context, Command, Work) except on E: Exception do Rejected := True end;
  Check(Rejected, 'unknown external tool substitution rejected');
  Test := TToolTest.Create;
  Runner := TExternalRunner.Create(Test.Lines, Test.Finished);
  try
    Runner.Start(Loaded[0], Context);
    Test.WaitForTool(Runner);
    Check(Test.Done and not Test.Cancelled and (Test.Code = 0), 'external tool completes');
    Check(TFile.ReadAllText(Root + '\result.txt') = Context.FileName + #13#10'a & b'#13#10'a"b'#13#10'end\',
      'external arguments preserve Unicode, quotes and shell characters');
    Loaded[0].Arguments := '--external-sleep';
    Test.Done := False;
    Runner.Start(Loaded[0], Context);
    Runner.Cancel;
    Test.WaitForTool(Runner);
    Check(Test.Done and Test.Cancelled and not Runner.Running, 'external tool cancellation releases worker');
  finally Runner.Free; Test.Free end;
end;

// A file that cannot be read is the user's work: saving keeps a copy of it or does nothing.
procedure TestUnreadableTools(const Dir: String);
var T, Loaded: TExternalTools; Root, Name, Kept, Error, Old: String; Lock: THandle; I: Integer;

  function Copies: Integer;
  var S: TSearchRec;
  begin
    Result := 0;
    if FindFirst(Root + '\*unreadable*', faAnyFile, S) = 0 then begin
      repeat Inc(Result) until FindNext(S) <> 0;
      SysUtils.FindClose(S);
    end;
  end;

  procedure Save(Unread: Boolean);
  begin
    Kept := '';
    Error := '';
    try Kept := SaveExternalTools(Name, T, Unread) except on E: Exception do Error := E.Message end;
  end;

  function Saved: Boolean;
  begin
    LoadExternalTools(Name, Loaded);
    Result := (Error = '') and (Length(Loaded) = 1) and (Loaded[0].Name = 'New');
  end;

  procedure Broken(const Text, What: String);
  var Before: Integer;
  begin
    Before := Copies;
    TFile.WriteAllText(Name, Text);
    Save(False);
    Check(Saved and (Kept <> '') and (Copies = Before + 1) and FileExists(Kept) and
      (TFile.ReadAllText(Kept) = Text), What + ' is kept beside the new external tools');
  end;

begin
  Root := Dir + 'unreadable ü 中';
  ForceDirectories(Root);
  Name := Root + '\external-tools.json';
  SetLength(T, 1);
  T[0].Name := 'New';
  Save(True);
  Check(Saved and (Kept = '') and (Copies = 0), 'no external tools file needs no copy');
  Save(False);
  Check(Saved and (Kept = '') and (Copies = 0), 'a readable external tools file is saved without a copy');

  Broken('[{"name":"Mine",}', 'a broken file');
  Check(Kept = Root + '\external-tools.unreadable-1.json', 'the copy is named after the file');
  Old := '';
  for I := 1 to 600 do Old := Old + '[';
  for I := 1 to 600 do Old := Old + ']';
  Broken(Old, 'a file that is too deep');
  Old := '[{}';
  for I := 1 to 100 do Old := Old + ',{}';
  Broken(Old + ']', 'a file with too many entries');
  Broken('[{"name":"Mine"},7]', 'a file with a wrong entry');
  Broken('', 'an empty file');
  Check(TFile.ReadAllText(Root + '\external-tools.unreadable-1.json') = '[{"name":"Mine",}',
    'later copies do not replace the first');

  // Locked when it was loaded, readable again only while the dialog was open.
  Old := '[{"name":"Mine"}]';
  TFile.WriteAllText(Name, Old);
  I := Copies;
  Save(True);
  Check(Saved and (Copies = I + 1) and FileExists(Kept) and (TFile.ReadAllText(Kept) = Old),
    'a file that was not loaded is kept although it can be read again');

  TFile.WriteAllText(Name, Old);
  I := Copies;
  Lock := CreateFileW(PWideChar(UnicodeString(Name)), GENERIC_READ, FILE_SHARE_DELETE, nil, OPEN_EXISTING, 0, 0);
  Check(Lock <> INVALID_HANDLE_VALUE, 'lock the external tools');
  try Save(False) finally CloseHandle(Lock) end;
  Check((Pos('could not be read or copied', Error) > 0) and (Kept = '') and (Copies = I) and
    (TFile.ReadAllText(Name) = Old), 'a file that cannot be copied either refuses the save and stays unchanged');
end;

type
  TProductivityDriver = class
    Timer: TTimer;
    Mode: Integer;
    Seen, Conflict, Missing: Boolean;
    Deadline: QWord;
    procedure Tick(Sender: TObject);
  end;

procedure TProductivityDriver.Tick(Sender: TObject);
var D: TCustomForm; I: Integer; V: TListView; L: TListBox; Edit: TEdit; C: TControl;
  AssignButton, OkButton, Defaults: TButton; Key: Word;
begin
  D := Screen.ActiveCustomForm;
  if not ((D is TShortcutDialog) or (D is TFilePicker)) then Exit;
  if GetTickCount64 > Deadline then begin Timer.Enabled := False; D.ModalResult := mrCancel; Exit end;
  V := nil; L := nil; Edit := nil; AssignButton := nil; OkButton := nil; Defaults := nil;
  for I := 0 to D.ComponentCount - 1 do begin
    if D.Components[I] is TListView then V := TListView(D.Components[I]);
    if D.Components[I] is TListBox then L := TListBox(D.Components[I]);
    if D.Components[I] is TEdit then Edit := TEdit(D.Components[I]);
    if D.Components[I] is TButton then begin
      if TButton(D.Components[I]).Caption = 'Assign' then AssignButton := TButton(D.Components[I]);
      if TButton(D.Components[I]).Caption = 'OK' then OkButton := TButton(D.Components[I]);
      if TButton(D.Components[I]).Caption = 'Defaults' then Defaults := TButton(D.Components[I]);
    end;
  end;
  if (D is TShortcutDialog) and Assigned(V) and Assigned(Edit) and Assigned(OkButton) then begin
    Timer.Enabled := False;
    if Mode = 1 then begin
      Defaults.Click;
      Seen := True;
      OkButton.Click;
      Exit;
    end;
    for I := 0 to V.Items.Count - 1 do
      if V.Items[I].Caption = 'File > New Source File' then begin V.ItemIndex := I; Break end;
    Key := VK_O;
    Edit.OnKeyDown(Edit, Key, [ssCtrl]);
    AssignButton.Click;
    for I := 0 to D.ComponentCount - 1 do
      if D.Components[I] is TLabel then
        if Pos('already assigned', TLabel(D.Components[I]).Caption) > 0 then Conflict := True;
    Key := VK_F23;
    Edit.OnKeyDown(Edit, Key, []);
    AssignButton.Click;
    Seen := True;
    OkButton.Click;
  end else if (D is TFilePicker) and Assigned(L) and Assigned(Edit) then begin
    Timer.Enabled := False;
    Edit.Text := 'missing-picker.cpp';
    Key := VK_RETURN;
    Edit.OnKeyDown(Edit, Key, []);
    for I := 0 to D.ComponentCount - 1 do
      if D.Components[I] is TLabel then
        if Pos('no longer exists', TLabel(D.Components[I]).Caption) > 0 then Missing := True;
    Edit.Text := 'present-picker.cpp';
    Key := VK_RETURN;
    Edit.OnKeyDown(Edit, Key, []);
    Seen := True;
  end;
end;

procedure TestProductivityDialogs(const Dir: String);
var Driver: TProductivityDriver; Msg: TLMKey; Count: Integer; Files, OpenFiles: TStringList;
  Picker: TFilePicker; Present: String;
begin
  Driver := TProductivityDriver.Create;
  Driver.Timer := TTimer.Create(nil);
  try
    Driver.Timer.Interval := 50;
    Driver.Timer.OnTimer := Driver.Tick;
    Driver.Deadline := GetTickCount64 + 10000;
    Driver.Timer.Enabled := True;
    MenuPath('Tools|Keyboard Shortcuts').Click;
    Check(Driver.Seen and Driver.Conflict and (MenuPath('File|New Source File').ShortCut = ShortCut(VK_F23, [])),
      'shortcut dialog rejects conflicts and updates the menu');
    Count := MainForm.EditorPageControlLeft.PageCount;
    FillChar(Msg, SizeOf(Msg), 0);
    Msg.Msg := WM_KEYDOWN;
    Msg.CharCode := VK_F23;
    Check(MainForm.IsShortcut(Msg) and (MainForm.EditorPageControlLeft.PageCount = Count + 1),
      'custom shortcut dispatches with menus closed');
    MenuPath('File|Close').Click;
    Driver.Mode := 1; Driver.Seen := False;
    Driver.Timer.Enabled := True;
    MenuPath('Tools|Keyboard Shortcuts').Click;
    Check(Driver.Seen and (MenuPath('File|New Source File').ShortCut = ShortCut(VK_N, [ssCtrl])),
      'shortcut dialog restores defaults');
    Files := TStringList.Create;
    OpenFiles := TStringList.Create;
    try
      Present := Dir + 'present-picker.cpp';
      TFile.WriteAllText(Present, 'int x;');
      Files.Add(Dir + 'missing-picker.cpp');
      Files.Add(Present);
      Picker := TFilePicker.CreateFor(Files, OpenFiles);
      try
        Driver.Seen := False;
        Driver.Timer.Enabled := True;
        Check((Picker.ShowModal = mrOk) and Driver.Seen and Driver.Missing and
          (Picker.SelectedFile = Present), 'picker keyboard opens a file after rejecting a missing one');
      finally Picker.Free end;
    finally OpenFiles.Free; Files.Free end;
  finally Driver.Timer.Free; Driver.Free end;
end;

type
  TTodoTestDriver = class
    Timer: TTimer;
    Cancel, Seen: Boolean;
    Deadline: QWord;
    procedure Tick(Sender: TObject);
  end;

procedure TTodoTestDriver.Tick(Sender: TObject);
var D: TCustomForm; I: Integer; List: TListBox; B: TButton;
begin
  D := Screen.ActiveCustomForm;
  if not (D is TTodoDialog) then Exit;
  if Cancel or (GetTickCount64 > Deadline) then begin
    Timer.Enabled := False;
    Seen := Cancel;
    D.ModalResult := mrCancel;
    Exit;
  end;
  List := nil; B := nil;
  for I := 0 to D.ComponentCount - 1 do begin
    if D.Components[I] is TListBox then List := TListBox(D.Components[I]);
    if (D.Components[I] is TButton) and (TButton(D.Components[I]).Caption = 'Go to') then
      B := TButton(D.Components[I]);
  end;
  if (List = nil) or (B = nil) or not B.Enabled then Exit;
  for I := 0 to List.Items.Count - 1 do
    if Pos('unsaved marker', List.Items[I]) > 0 then begin
      List.ItemIndex := I;
      Seen := True;
      Timer.Enabled := False;
      B.Click;
      Exit;
    end;
end;

procedure TestTodoDialog(const Dir: String);
var Driver: TTodoTestDriver; Name: String; Ed: TEditor;
begin
  Name := Dir + 'todo-ui.py';
  TFile.WriteAllText(Name, '# TODO disk'#10);
  MainForm.OpenFile(Name);
  Ed := MainForm.Editor;
  Ed.Text.Lines.Text := 'x = 1'#10'# FIXME unsaved marker'#10;
  Ed.Text.Modified := True;
  Driver := TTodoTestDriver.Create;
  Driver.Timer := TTimer.Create(nil);
  try
    Driver.Timer.Interval := 50;
    Driver.Timer.OnTimer := Driver.Tick;
    Driver.Deadline := GetTickCount64 + 10000;
    Driver.Timer.Enabled := True;
    MenuPath('Search|TODO and FIXME').Click;
    Check(Driver.Seen and (MainForm.Editor = Ed) and (Ed.Text.CaretY = 2), 'TODO navigation opens the unsaved line');
    Check(TFile.ReadAllText(Name) = '# TODO disk'#10, 'TODO navigation leaves disk unchanged');
    Driver.Cancel := True;
    Driver.Seen := False;
    Driver.Timer.Enabled := True;
    MenuPath('Search|TODO and FIXME').Click;
    Check(Driver.Seen and (MainForm.Editor = Ed), 'TODO dialog cancellation preserves the editor');
  finally
    Driver.Timer.Free;
    Driver.Free;
    Ed.Text.Modified := False;
    MenuPath('File|Close').Click;
  end;
end;

procedure TestTodoNavigation(const Dir: String);
var Hits: TTodoHits; Sources: TArray<TTodoSource>; Worker: TTodoWorker; Python: Boolean;
begin
  Check(TodoSourceType('sample.cpp', Python) and not Python, 'TODO recognizes C++');
  Check(TodoSourceType('sample.pyi', Python) and Python, 'TODO recognizes Python stubs');
  Check(not TodoSourceType('sample.txt', Python), 'TODO ignores unsupported files');
  Hits := ScanTodoText('const char* s = "// TODO fake";'#10 +
    '// TODO real'#10'/* FIXME block'#10'   TODO continuation */'#10'// TODOLIST ignored', False, 20);
  Check((Length(Hits) = 3) and (Hits[0].Line = 2) and (Hits[1].Line = 3) and
    (Hits[2].Line = 4), 'C++ TODO scanning follows comment tokens across lines');
  Hits := ScanTodoText('s = "# TODO fake"'#10'"""# FIXME in a string"""'#10 +
    '# FIXME real'#10'# TODO next', True, 20);
  Check((Length(Hits) = 2) and (Hits[0].Line = 3) and (Hits[1].Line = 4),
    'Python TODO scanning ignores strings');
  Hits := ScanTodoText('// TODO one'#10'// FIXME two', False, 1);
  Check(Length(Hits) = 1, 'TODO result limit');
  TFile.WriteAllText(Dir + 'todo.cpp', '// TODO disk'#10);
  SetLength(Sources, 3);
  Sources[0].Path := Dir + 'todo.cpp';
  Sources[1].Path := Dir + 'missing.py';
  Sources[1].Python := True;
  Sources[2].HasText := True;
  Sources[2].Python := True;
  Sources[2].Text := '# FIXME unsaved'#10;
  Worker := TTodoWorker.Create(Sources);
  try
    Worker.Start;
    Worker.WaitFor;
    Check((Length(Worker.Hits) = 2) and (Worker.Hits[0].SourceIndex = 0) and
      (Worker.Hits[1].SourceIndex = 2) and (Pos('skipped', Worker.Note) > 0),
      'TODO worker includes unsaved buffers and skips missing files');
  finally Worker.Free end;
  Check(Assigned(MenuPath('Search|TODO and FIXME')), 'TODO navigation menu');
end;

procedure TestFileProperties(const Dir: String);
var Ed: TEditor; Name, S: String; Attr: DWORD;
begin
  Ed := TEditor.Create(Tabs);
  try
    S := FilePropertyText(Ed);
    Check((Pos('Untitled', S) > 0) and (Pos('Not saved', S) > 0), 'untitled file properties');
    Name := Dir + 'properties ü.py';
    TFile.WriteAllText(Name, #$EF#$BB#$BF'print(1)'#10);
    Attr := GetFileAttributesW(PWideChar(UTF8Decode(Name)));
    SetFileAttributesW(PWideChar(UTF8Decode(Name)), Attr or FILE_ATTRIBUTE_READONLY);
    try
      Ed.OpenFile(Name);
      Ed.Text.Modified := True;
      S := FilePropertyText(Ed);
      Check((Pos(Name, S) > 0) and (Pos('Size: 12 bytes', S) > 0) and
        (Pos('Created: ', S) > 0) and (Pos('Modified on disk: ', S) > 0), 'file properties include disk metadata');
      Check((Pos('Read-only', S) > 0) and (Pos('UTF-8 with BOM', S) > 0) and
        (Pos('Line endings: LF', S) > 0) and (Pos('Unsaved changes', S) > 0),
        'file properties show read-only, encoding, line endings and buffer state');
    finally SetFileAttributesW(PWideChar(UTF8Decode(Name)), Attr) end;
    DeleteFile(Name);
    Check(Pos('Disk status: Unavailable', FilePropertyText(Ed)) > 0, 'missing file properties');
  finally Ed.Free end;
end;

procedure TestFilePicker;
var Files, OpenFiles, Hits: TStringList;
begin
  Files := TStringList.Create;
  OpenFiles := TStringList.Create;
  Hits := TStringList.Create;
  try
    MainForm.WorkspaceFiles(Files, OpenFiles);
    Check(Files.Count > 0, 'workspace supplies file snapshots');
    Hits.Add('stale');
    Check(FilterWorkspaceFiles(Files, '', Hits, 1) and (Hits.Count = 1), 'picker indicates truncation');
    Files.Clear;
    Files.Add('C:\one\same.cpp');
    Files.Add('C:\two\same.cpp');
    Files.Add('C:\two\other.py');
    Check(not FilterWorkspaceFiles(Files, 'SAME.CPP', Hits) and (Hits.Count = 2) and
      (Hits[0] <> Hits[1]), 'picker filters case-insensitively and keeps distinct paths');
    Check(not FilterWorkspaceFiles(Files, 'other.py', Hits) and (Hits.Count = 1), 'picker narrows incrementally');
    Check(MenuPath('File|Quick Open File').ShortCut = ShortCut(VK_P, [ssCtrl]), 'Quick Open shortcut');
  finally Hits.Free; OpenFiles.Free; Files.Free end;
end;

procedure TestShortcutSettings(const Dir: String);
var M, Restart: TShortcutManager; Keys, Original: TArray<TShortCut>; I, NewId, OpenId: Integer; FileName: String;
  NativeFound, TemplateFound, Unique: Boolean; J: Integer;
begin
  M := TShortcutManager.Create(MainForm.MainMenu);
  try
    NewId := -1;
    OpenId := -1;
    NativeFound := False; TemplateFound := False;
    for I := 0 to M.Count - 1 do begin
      if M[I].Menu = MenuPath('File|New Source File') then NewId := I;
      if M[I].Menu = MenuPath('File|Open') then OpenId := I;
      if M[I].Menu = MenuPath('Edit|Indent') then
        NativeFound := M[I].EditorKey = ShortCut(VK_TAB, []);
      if M[I].Menu = MenuPath('Edit|Insert|Code Templates') then
        TemplateFound := True;
    end;
    Check(NativeFound, 'native editor shortcut is displayed');
    Check(TemplateFound, 'template editor is included in shortcuts');
    Check((NewId >= 0) and (OpenId >= 0), 'shortcut manager uses existing menu commands');
    if (NewId < 0) or (OpenId < 0) then Exit;
    Original := M.Current;
    Unique := True;
    for I := 0 to High(Original) do
      if Original[I] <> 0 then
        for J := 0 to I - 1 do
          if Original[J] = Original[I] then begin
            WriteLn('Duplicate default: ', M[J].Path, ' / ', M[I].Path);
            Unique := False;
          end;
    Check(Unique, 'default menu shortcuts are unique');
    Check(MenuPath('Search|Code Actions').ShortCut = ShortCut(VK_OEM_PERIOD, [ssCtrl, ssShift]),
      'code actions has a distinct shortcut');
    Keys := Copy(Original);
    Keys[NewId] := Keys[OpenId];
    Check(M.Problem(Keys) <> '', 'duplicate shortcut is rejected');
    Keys[NewId] := ShortCut(VK_C, [ssCtrl]);
    Check(M.Problem(Keys) <> '', 'native copy is reserved');
    Keys[NewId] := ShortCut(VK_A, []);
    Check(M.Problem(Keys) <> '', 'ordinary typing is reserved');
    Keys[NewId] := ShortCut(VK_E, [ssCtrl, ssAlt]);
    Check(M.Problem(Keys) <> '', 'AltGr typing is reserved');
    Keys[NewId] := ShortCut(VK_F23, []);
    Check(M.Problem(Keys) = '', 'unused shortcut accepted');
    M.Apply(Keys);
    Check(MenuPath('File|New Source File').ShortCut = Keys[NewId], 'menu updates immediately');
    FileName := Dir + 'shortcuts.ini';
    M.Save(FileName);
    M.Apply(Original);
    Restart := TShortcutManager.Create(MainForm.MainMenu);
    try
      Restart.Load(FileName);
      Check(MenuPath('File|New Source File').ShortCut = Keys[NewId], 'shortcut restored on restart');
      Restart.Apply(Restart.Defaults);
      Check(MenuPath('File|New Source File').ShortCut = Original[NewId], 'defaults restore menu keys');
    finally Restart.Free end;
  finally M.Free end;
end;

procedure ProjectTree;
var D: String; I: Integer; Source: String; Node: TTreeNode;
begin
  D := ExtractFilePath(Path) + 'project\';
  ForceDirectories(D);
  for I := 0 to 4 do begin
    case I of
      0: Source := 'LegacyProject.dev';
      1: Source := 'main.cpp';
      2: Source := 'geometry.cpp';
      3: Source := 'geometry.h';
      4: Source := 'util.c';
    end;
    TFile.WriteAllBytes(D + Source, TFile.ReadAllBytes('tests\toolchain\devproject\' + Source));
  end;
  SaveOptions(D);
  Application.CreateForm(TMainForm, MainForm);
  try
    TestShortcutSettings(D);
    TestProductivityDialogs(D);
    TestExternalTools(D);
    TestUnreadableTools(D);
    TestFileProperties(D);
    TestTodoNavigation(D);
    TestTodoDialog(D);
    MenuPath('File|Close').Click;
    if ParamStr(1) = '--toolchains' then
      with TLanguageUI.Create do try Run(D + 'navigation ü 中\') finally Free end;
    if ParamStr(1) = '--toolchains' then
      with TLanguageUI.Create do try Indexing(D + 'indexed\') finally Free end;
    // Discard only the fixture buffers before the isolated project-tree check.
    while Assigned(MainForm.Editor) do begin
      MainForm.Editor.Text.Modified := False;
      MenuPath('File|Close').Click;
    end;
    MainForm.OpenFile(D + 'LegacyProject.dev');
    TestFilePicker;
    Check((MainForm.ProjectView.Items.Count = 4) and
      (MainForm.ProjectView.Items[2].Text = 'geometry.h'), 'all four project units including header');
    MainForm.ProjectView.Selected := MainForm.ProjectView.Items[3];
    MainForm.ProjectViewDblClick(nil);
    Check(SameFileName(MainForm.Editor.FileName, D + 'util.c') and (MainForm.ProjectView.Items.Count = 4),
      'tree opens C source without duplicating node');
    // Virtual folders: nested nodes, units under them, double-click opens a unit inside a folder.
    TFile.WriteAllText(D + 'FolderProject.dev', '[Project]'#13#10'Name=FolderProject'#13#10'UnitCount=2'#13#10 +
      'Type=1'#13#10'Folders=Headers,Sources,Sources/C'#13#10#13#10'[Unit1]'#13#10'FileName=util.c'#13#10 +
      'Folder=Sources/C'#13#10#13#10'[Unit2]'#13#10'FileName=geometry.h'#13#10'Folder=Headers'#13#10);
    MainForm.OpenFile(D + 'FolderProject.dev');
    Node := MainForm.ProjectView.Items.FindNodeWithText('util.c');
    Check(Assigned(Node) and Assigned(Node.Parent) and (Node.Parent.Text = 'C') and
      Assigned(Node.Parent.Parent) and (Node.Parent.Parent.Text = 'Sources') and
      Assigned(MainForm.ProjectView.Items.FindNodeWithText('geometry.h')) and
      (MainForm.ProjectView.Items.FindNodeWithText('geometry.h').Parent.Text = 'Headers'), 'units shown in nested folders');
    MainForm.ProjectView.Selected := MainForm.ProjectView.Items.FindNodeWithText('geometry.h');
    MainForm.ProjectViewDblClick(nil);
    Check(SameFileName(MainForm.Editor.FileName, D + 'geometry.h'), 'double-click opens a unit inside a folder');
    MainForm.ProjectView.Selected := MainForm.ProjectView.Items.FindNodeWithText('Sources');
    MainForm.ProjectViewDblClick(nil);
    Check(SameFileName(MainForm.Editor.FileName, D + 'geometry.h'), 'double-click on a folder opens nothing');
    ExternalChanges(D);
    BreakpointEdits(D);
    ExternalBreakpoints(D);
    DebugPersistence(D);
    RemoveUnits(D);
    Folding(D);
    EditorLayout(D);
    ThemeSwitching;
    CpuWindow(D);
    FileCommands(D);
    EditCommands(D);
    WindowCommands(D);
    InsertCommands(D);
    ContextMenus(D);
    MenuPath('File|New Python File').Click;
    Check(MainForm.Editor.IsPython and (MainForm.Editor.Caption = 'Untitled.py') and
      (eoTabsToSpaces in MainForm.Editor.Text.Options), 'new Python file in native editor');
    MenuPath('File|Close').Click;
  finally MainForm.Free; MainForm := nil end;
end;

// Used only by test-recovery.ps1. The harness terminates this process while
// the real recovery timer holds a live session lock.
procedure PrepareRecovery;
var Deadline: QWord;
begin
  if (ParamCount <> 4) or (ParamStr(2) <> '-c') or not FileExists(ParamStr(4)) then
    raise Exception.Create('Expected -c, config directory and fixture file.');
  Application.CreateForm(TMainForm, MainForm);
  MainForm.Editor.Text.LogicalCaretXY := Point(1, 1);
  MainForm.Editor.Text.SelText := UTF8String('// edited 中😀');
  MainForm.OpenFile('');
  MainForm.Editor.Text.SelText := 'int untitled_x;';
  Deadline := GetTickCount64 + 90000;
  while GetTickCount64 < Deadline do begin
    Application.ProcessMessages;
    Sleep(10);
  end;
  Halt(2);
end;

procedure GitParser;
var Status: TGitStatus;
begin
  Status := Default(TGitStatus);
  ParseGitStatus('# branch.head main'#0'# branch.upstream origin/main'#0'# branch.ab +2 -3'#0 +
    '2 R. N... a b c d e R100 new name'#0'old name'#0'u UU N... a b c d e f g conflict'#0 +
    '? new file'#0, Status);
  Check((Status.Head = 'main') and (Status.Upstream = 'origin/main') and
    (Status.Ahead = 2) and (Status.Behind = 3), 'Git upstream and ahead/behind');
  Check((Length(Status.Entries) = 3) and (Status.Entries[0].OrigPath = 'old name') and
    (Status.Entries[0].Path = 'new name') and Status.Entries[0].Staged and
    Status.Entries[1].Conflicted and Status.Entries[2].Untracked, 'Git rename, conflict and untracked');
end;

procedure MatchingBrackets;
var E: TEditor;
begin
  E := TEditor.Create(Host);
  try
    E.PageControl := Tabs;
    TypeText(E, 'f(');
    Check(E.Text.Lines[0] = 'f(', 'brackets not matched by default');
    E.Text.Text := #13#10;
    E.CloseBrackets := True;
    TypeText(E, 'f(x');
    Check((E.Text.Lines[0] = 'f(x)') and (E.Text.LogicalCaretXY.X = 4), 'matching bracket inserted after the caret');
    TypeText(E, ')');
    Check((E.Text.Lines[0] = 'f(x)') and (E.Text.LogicalCaretXY.X = 5), 'typed closer steps over the inserted one');
    TypeText(E, ' { s = "a');
    Check(E.Text.Lines[0] = 'f(x) { s = "a"}', 'brace and quote matched');
    TypeText(E, '"; c = don''t');
    Check(E.Text.Lines[0] = 'f(x) { s = "a"; c = don''t}', 'apostrophe after a letter not doubled');
    E.Text.Lines[0] := 'word';
    E.Text.LogicalCaretXY := Point(1, 1);
    TypeText(E, '(');
    Check(E.Text.Lines[0] = '(word', 'no closer inserted before a word');
  finally E.Free end;
end;

type TSynFoldAccess = class(TSynEdit); // TextBuffer and FindNextUnfoldedLine are protected

// The next line shown at or after Line (1-based) when folds hide lines.
function Shown(E: TEditor; Line: Integer): Integer;
begin
  Result := TSynFoldAccess(E.Text).FindNextUnfoldedLine(Line, True);
end;

// Every fold opened on each line as 'line:end' (0-based), from the highlighter's fold ranges.
function FoldList(E: TEditor): String;
var H: TSynCustomFoldHighlighter; I, J: Integer;
begin
  Result := '';
  H := E.Text.Highlighter as TSynCustomFoldHighlighter;
  H.CurrentLines := TSynFoldAccess(E.Text).TextBuffer;
  H.ScanRanges;
  for I := 0 to E.Text.Lines.Count - 1 do
    for J := 0 to H.FoldBlockOpeningCount(I) - 1 do
      Result := Result + Format(' %d:%d', [I, H.FoldEndLine(I, J)]);
  Result := Trim(Result);
end;

procedure PythonEditing;
var Ed: TEditor; FileName: String;
begin
  FileName := ChangeFileExt(Path, '.PY');
  Check(PythonFile(FileName) and PythonFile('types.pyi') and PythonFile('app.pyw') and
    not PythonFile('lib.cpp'), 'Python extensions');
  TFile.WriteAllText(FileName, 'def f(x): # block'#10'    if x:'#10'        return x'#10 +
    '    return 0'#10'print("text:")'#10'# ignored:'#10);
  Ed := TEditor.Create(Tabs);
  try
    Ed.PageControl := Tabs;
    Tabs.ActivePage := Ed;
    Ed.OpenFile(FileName);
    Check(Ed.IsPython and (Ed.Text.Highlighter is TSynLapisPython), 'Python highlighting on open');
    Ed.SetTheme(True);
    Check(FoldList(Ed) = '0:4 1:3', 'nested suites and comments ' + FoldList(Ed));
    Ed.Fold(fcCollapseAll);
    Check(Shown(Ed,1) = 5, 'dedent line remains visible');
    Ed.Fold(fcExpandAll);
    Ed.Text.LogicalCaretXY := Point(5, 2);
    Ed.Comment(ccToggle);
    Check(Ed.Text.Lines[1] = '#    if x:', 'toggle Python comment');
    Ed.Comment(ccToggle);
    Check(Ed.Text.Lines[1] = '    if x:', 'remove Python comment');
    Ed.Text.Text := 'if True: # ok'#13#10;
    Ed.Text.TabWidth := 4;
    Ed.Text.Options := Ed.Text.Options + [eoAutoIndent, eoTabsToSpaces];
    Ed.Text.LogicalCaretXY := Point(14, 1);
    Ed.Text.CommandProcessor(ecLineBreak, #0, nil);
    TypeText(Ed, 'return 1');
    Check(Ed.Text.Lines[1] = '    return 1', 'Python suite indentation ' + Ed.Text.Lines[1]);
    Ed.Text.CommandProcessor(ecLineBreak, #0, nil);
    Ed.CloseBrackets := True;
    TypeText(Ed, 'f(');
    Check(Ed.Text.Lines[2] = 'f()', 'Python dedent and pair ' + Ed.Text.Lines[2]);
    Check((NextPythonIndent('  if ok:',2,True) = '    ') and (NextPythonIndent('class A:',4,False) = #9)
      and (NextPythonIndent('print("a:") # :',4,True) = ''), 'Python width, tabs, strings and comments');
    Ed.Text.Text := 'if x:'#13#10'    print(x)'#13#10'    else'#13#10;
    Ed.Text.LogicalCaretXY := Point(9,3);
    TypeText(Ed, ':');
    Check(Ed.Text.Lines[2] = 'else:', 'Python branch dedents at colon');
    Ed.Save(ChangeFileExt(FileName, '.cc'));
    Check(not Ed.IsPython and (Ed.Text.Highlighter is TSynLapisCppSyn), 'Save As switches back to C++');
  finally Ed.Free end;
end;

procedure Folding(const D: String);
const
  Source = 'namespace n {'#10'class C {'#10'  void f() {'#10'    if (x) { y(); }'#10'  }'#10'};'#10'}'#10 +
    '/* a'#10'   b */'#10'// { not a fold'#10'const char *s = "{"; char c = ''{'';'#10'#if A'#10'int a;'#10 +
    '#else'#10'int b;'#10'#endif'#10'#pragma region Tools'#10'int t;'#10'#pragma endregion'#10'int z;'#10;
  Expected = '0:6 1:5 2:4 7:8 11:13 13:15 16:18';
var E, F: TEditor; State, FileName: String;
begin
  Check(DirectiveName('  #  ifdef X') = 'ifdef', 'directive name with spaces');
  Check(DirectiveName('#pragma   region x') = 'pragma region', 'pragma region directive');
  E := TEditor.Create(Host);
  F := TEditor.Create(Host);
  try
    E.PageControl := Tabs;
    F.PageControl := Tabs;
    Check(E.Text.Gutter.Parts.ByClass[TSynGutterCodeFolding, 0].Visible, 'fold controls in the gutter');
    E.Text.Text := Source;
    Check(FoldList(E) = Expected, 'C++ fold ranges: ' + FoldList(E));
    // Typing a block adds a fold; undo removes it again.
    E.Text.LogicalCaretXY := Point(1, 20);
    E.Text.SelText := 'void g() {'#13#10'  z++;'#13#10'}'#13#10;
    Check(FoldList(E) = Expected + ' 19:21', 'fold added by an edit: ' + FoldList(E));
    E.Text.Undo;
    Check(FoldList(E) = Expected, 'fold removed by undo: ' + FoldList(E));
    E.Text.Redo;
    Check(FoldList(E) = Expected + ' 19:21', 'fold restored by redo');
    E.Text.Undo;
    // Deleting a closing brace makes the block run to the end; nothing folds the wrong lines.
    E.Text.Text := Source;
    E.Fold(fcCollapseAll);
    State := E.FoldState;
    Check((State <> '') and (Shown(E, 1) = 8),
      'Collapse All hides the namespace body: ' + IntToStr(Length(State)) + ' ' + IntToStr(Shown(E, 1)));
    E.Fold(fcExpandAll);
    Check((E.FoldState = '') and (Shown(E, 1) = 2), 'Uncollapse All: ' + E.FoldState + ' ' + IntToStr(Shown(E, 1)));
    E.Text.LogicalCaretXY := Point(5, 4);
    E.Fold(fcCollapseCurrent);
    Check((Shown(E, 3) = 6) and (Shown(E, 1) = 2),
      'Collapse Current Block folds the function only: ' + IntToStr(Shown(E, 3)) + ' ' + IntToStr(Shown(E, 1)));
    E.Fold(fcExpandCurrent);
    Check(E.FoldState = '', 'Uncollapse Current Block');
    // Saved fold state applies to the same text, and is ignored where the blocks are gone.
    F.Text.Text := Source;
    F.FoldState := State;
    Check((State <> '') and (F.FoldState = State), 'fold state restored on the same text');
    F.Text.Text := StringReplace(Source, '{', '(', [rfReplaceAll]);
    F.FoldState := State;
    Check((Pos(' 0:', ' ' + FoldList(F)) = 0) and (Shown(F, 1) = 2) and (Shown(F, 2) = 3),
      'saved folds not applied to lines whose blocks are gone');
    F.FoldState := 'damaged';
    Check(F.Text.Lines.Count > 0, 'damaged fold state ignored');
    // Reload from disk keeps the folds when the blocks are unchanged.
    FileName := D + 'fold.cpp';
    TFile.WriteAllText(FileName, Source);
    F.OpenFile(FileName);
    F.Fold(fcCollapseAll);
    State := F.FoldState;
    TFile.WriteAllText(FileName, Source + '// more'#10);
    F.Reload;
    Check((State <> '') and (F.FoldState = State) and (F.Text.Lines[20] = '// more'), 'reload keeps the folds: ' + IntToStr(Length(State)));
    Check(MenuPath('Edit|Collapse All').ShortCut <> 0, 'Collapse All shortcut');
    Check(MenuPath('Edit|Collapse Current Block').ShortCut <> 0, 'Collapse Current Block shortcut');
    Check(MenuPath('Edit|Uncollapse Current Block').ShortCut <> 0, 'Uncollapse Current Block shortcut');
  finally
    F.Free;
    E.Free;
  end;
end;

// Delphi's .layout editor sections: open units, focus, caret and top line, plus folds.
procedure EditorLayout(const D: String);
const Body = 'int main() {'#13#10'  return 0;'#13#10'}'#13#10'void f() {'#13#10'  int x = 1;'#13#10'}'#13#10;
var Dir, Dev, DevText, Layout, Single, State: String; Ed: TEditor; Values: TStringList; I: Integer;
begin
  Dir := D + 'layout\';
  ForceDirectories(Dir);
  TFile.WriteAllText(Dir + 'a.cpp', Body);
  TFile.WriteAllText(Dir + 'b.cpp', Body + '// é b'#13#10);
  Dev := Dir + 'Layout.dev';
  DevText := '[Project]'#13#10'Name=Layout'#13#10'Type=1'#13#10'UnitCount=2'#13#10#13#10'[Unit1]'#13#10 +
    'FileName=a.cpp'#13#10#13#10'[Unit2]'#13#10'FileName=b.cpp'#13#10;
  TFile.WriteAllText(Dev, DevText);
  Layout := Dir + 'Layout.layout';
  // A Delphi layout: b.cpp then a.cpp open, b.cpp focused, its caret on line 7 after the é (UTF-16 column 5).
  TFile.WriteAllText(Layout, '[Editors]'#13#10'Order=1,0'#13#10'Focused=1'#13#10#13#10'[Editor_1]'#13#10 +
    'CursorCol=5'#13#10'CursorRow=7'#13#10'TopLine=1'#13#10'LeftChar=1'#13#10);
  while Assigned(MainForm.Editor) do begin
    MainForm.Editor.Text.Modified := False;
    MenuPath('File|Close').Click;
  end;
  MainForm.OpenFile(Dev);
  Ed := MainForm.Editor;
  Check(Assigned(MainForm.FindEditor(Dir + 'a.cpp')) and Assigned(Ed) and SameFileName(Ed.FileName, Dir + 'b.cpp') and
    (Ed.Text.CaretY = 7) and (Ed.Text.LogicalCaretXY.X = 6), 'Delphi layout reopens units, focus and UTF-16 caret');
  Ed.Fold(fcCollapseAll);
  State := Ed.FoldState;
  // After the é and the space: byte 7, UTF-16 column 6 (folding moves the caret, so set it after).
  Ed.Text.LogicalCaretXY := Point(7, 7);
  MenuPath('File|Close Project').Click;
  Check(not Assigned(MainForm.Project) and (TFile.ReadAllText(Dev) = DevText), 'project closed, .dev unchanged');
  Values := TStringList.Create;
  try
    ReadStateSection(Layout, 'Editors', Values);
    Check(Values.Values['Focused'] = '1', 'focused unit saved ' + Values.CommaText);
    Check((Values.Values['Order'] = '1,0') or (Values.Values['Order'] = '0,1'), 'open units saved');
    ReadStateSection(Layout, 'Editor_1', Values);
    Check((Values.Values['CursorRow'] = '7') and (Values.Values['CursorCol'] = '6') and
      (Values.Values['FoldState'] = State) and (State <> ''), 'caret and folds saved ' + Values.CommaText);
  finally Values.Free end;
  MainForm.OpenFile(Dev);
  Ed := MainForm.FindEditor(Dir + 'b.cpp');
  Check(Assigned(Ed) and (MainForm.Editor = Ed) and (Ed.FoldState = State), 'folds restored with the project');
  MenuPath('File|Close Project').Click;
  // A file without a project: its layout goes to the config folder, nothing next to the file.
  Single := Dir + 'single.cpp';
  TFile.WriteAllText(Single, Body);
  MainForm.OpenFile(Single);
  MainForm.Editor.Fold(fcCollapseAll);
  State := MainForm.Editor.FoldState;
  MenuPath('File|Close').Click;
  MainForm.OpenFile(Single);
  Check((MainForm.Editor.FoldState = State) and (State <> ''), 'single file folds restored');
  for I := 0 to High(TDirectory.GetFiles(Dir)) do
    Check((Pos('single', ExtractFileName(TDirectory.GetFiles(Dir)[I])) = 0) or
      SameFileName(TDirectory.GetFiles(Dir)[I], Single), 'no state file next to the single file');
  // A file that changed elsewhere: the caret stays inside the shorter text.
  MainForm.Editor.Text.CaretXY := Point(1, 6);
  MenuPath('File|Close').Click;
  TFile.WriteAllText(Single, 'int x;'#13#10);
  MainForm.OpenFile(Single);
  Check(MainForm.Editor.Text.CaretY <= MainForm.Editor.Text.Lines.Count, 'caret kept inside a shorter file');
  MenuPath('File|Close').Click;
end;

procedure TestPreferences;
var A, B: TPreferences; Ini: String;
begin
  Ini := ExtractFilePath(Path) + 'settings folder\devcpp.ini';
  A.Read(Ini);
  Check((A.PythonTab = 4) and A.PythonSpaces, 'Python defaults');
  Check(A.UseClangd and A.UseCMake and (A.Recovery = 15) and not A.FormatOnSave, 'default tools');
  Check(A.CloseBrackets and not A.FindCase and not A.FindWords and not A.FindPrompt and not A.FindBackward and
    not A.FindEntire, 'new settings: bracket matching on, Find options off');
  ForceDirectories(ExtractFileDir(Ini));
  TFile.WriteAllText(Ini, '[Other]' + LineEnding + 'keep=1' + LineEnding);
  A.Read(Ini);
  Check(not A.CloseBrackets, 'existing settings without the key keep bracket matching off');
  A.FindCase := True;
  A.FindWords := True;
  A.FindPrompt := True;
  A.FindEntire := True;
  A.ClangdPath := UTF8String('C:\路径 with spaces\clangd.exe');
  A.CMakePath := 'C:\tools\cmake.exe';
  A.UseCMake := False;
  A.UseClangd := False;
  A.Dark := True;
  A.Profile := 1;
  A.Recovery := 30;
  A.FormatOnSave := True;
  A.Style := 2;
  A.PythonTab := 2;
  A.PythonSpaces := False;
  A.Indent := 6;
  A.Limit := 115;
  A.CloseBrackets := True;
  A.LineNumbers := False;
  A.AddCompiler := '-Wall -std=c++20';
  A.AddLinker := '-static';
  A.Save(Ini);
  B.Read(Ini);
  Check((B.PythonTab = 2) and not B.PythonSpaces, 'Python indentation settings persist');
  Check((B.ClangdPath = A.ClangdPath) and (B.CMakePath = A.CMakePath) and B.Dark and
    not B.UseCMake and not B.UseClangd and B.FormatOnSave and (B.Profile = 1) and (B.Recovery = 30) and
    B.CloseBrackets and not B.LineNumbers and B.HighlightLine and B.FindCase and B.FindWords and B.FindPrompt and
    not B.FindBackward and B.FindEntire and (B.AddCompiler = '-Wall -std=c++20') and
    (B.AddLinker = '-static'),
    'settings round trip with Unicode and spaces');
  Check((Pos('keep=1', TFile.ReadAllText(Ini)) > 0) and (Pos('BasedOnStyle: Google', B.Command) > 0)
    and (Pos('IndentWidth: 6', B.Command) > 0) and (Pos('ColumnLimit: 115', B.Command) > 0),
    'preserve unrelated keys and generate formatter arguments');
end;

// A stand-in python.exe built with the bundled GCC. Every start appends to ran.txt next
// to it. --version answers like Python 3; anything else creates part of the venv target
// passed after "venv" and exits 3, so creation fails half-way.
function FakePython(const Dir: String): String;
const Source =
  '#include <windows.h>'#10'#include <stdio.h>'#10'#include <wchar.h>'#10 +
  'int wmain(int argc, wchar_t** argv) {'#10 +
  '  wchar_t p[MAX_PATH]; GetModuleFileNameW(0, p, MAX_PATH); wcscpy(wcsrchr(p, L''\\'') + 1, L"ran.txt");'#10 +
  '  FILE* f = _wfopen(p, L"a"); if (f) { fputs("ran\n", f); fclose(f); }'#10 +
  '  wcscpy(wcsrchr(p, L''\\'') + 1, L"hang.txt"); DWORD hang = GetFileAttributesW(p) != INVALID_FILE_ATTRIBUTES;'#10 +
  '  for (int i = 1; i < argc; i++) if (!wcscmp(argv[i], L"--version")) { if (hang) Sleep(8000); puts("Python 3.99.0"); return 0; }'#10 +
  '  for (int i = 1; i + 1 < argc; i++) if (!wcscmp(argv[i], L"venv")) {'#10 +
  '    wchar_t t[MAX_PATH]; CreateDirectoryW(argv[i + 1], 0); swprintf(t, MAX_PATH, L"%ls\\Lib", argv[i + 1]);'#10 +
  '    CreateDirectoryW(t, 0); wcscat(t, L"\\partial.txt"); FILE* g = _wfopen(t, L"w"); if (g) fclose(g); }'#10 +
  '  fputs("simulated failure\n", stderr); return 3;'#10 +
  '}'#10;
var Output, Gpp: String;
begin
  ForceDirectories(Dir);
  Result := IncludeTrailingPathDelimiter(Dir) + 'python.exe';
  TFile.WriteAllText(Dir + '\fake.cpp', Source);
  Gpp := ExpandFileName('third_party\toolchains\winlibs-gcc\bin\g++.exe');
  if not RunCommand(Gpp, ['-municode', '-O1', '-s', '-static', Dir + '\fake.cpp', '-o', Result], Output) or
     not FileExists(Result) then raise Exception.Create('Cannot build the fake interpreter. ' + Output);
  DeleteFile(Dir + '\fake.cpp');
end;

type TSessionAccess = class(TLspSession);

function ServerPid(Session: TLspSession): DWORD;
begin
  Result := 0;
  if Assigned(TSessionAccess(Session).Client) then Result := TSessionAccess(Session).Client.ProcessId;
end;

// Kill a server process the way a crash would, without telling the session.
procedure CrashServer(Session: TLspSession);
var H: THandle;
begin
  if ServerPid(Session) = 0 then raise Exception.Create('No server process');
  H := OpenProcess(PROCESS_TERMINATE or SYNCHRONIZE, False, ServerPid(Session));
  if H = 0 then RaiseLastOSError;
  try
    TerminateProcess(H, 9);
    WaitForSingleObject(H, 5000);
  finally CloseHandle(H) end;
end;

type
  TPythonLive = class
    Asked: Boolean;
    procedure EnterName(Data: PtrInt);
    procedure Run;
  end;

procedure TPythonLive.EnterName(Data: PtrInt);
var Form: TCustomForm; I: Integer;
begin
  Form := Screen.ActiveCustomForm;
  if not Assigned(Form) or (Form = MainForm) then begin
    // On a busy machine this can come before the dialog, which then waited for ever.
    if Data = 0 then Data := GetTickCount64 + 10000;
    Sleep(1);
    if GetTickCount64 < QWord(Data) then Application.QueueAsyncCall(EnterName, Data);
    Exit;
  end;
  for I := 0 to Form.ComponentCount - 1 do
    if Form.Components[I] is TEdit then begin
      Asked := (Form.Caption = 'Rename Symbol') and (TEdit(Form.Components[I]).Text = 'scale');
      TEdit(Form.Components[I]).Text := 'twice';
    end;
  Form.ModalResult := mrOK;
end;

procedure TPythonLive.Run;
const
  Source = 'import helper'#10'import only_in_env'#10'answer: str = helper.scale(2)'#10'print(helper.scale(3))'#10;
var Root, Entry, Lib, Cpp, Node, Script, ToolDir, Root2, Other, Root3, Third: String;
  Settings, Second: TPythonSettings; Py, Py2, Py3, Clang: TLspSession; Deadline: QWord; Ed, Lib2: TEditor;
  Pid, Pid2: DWORD; OldPath: String; Preview: TPreviewDriver; Symbols: TSymbolDriver;
  procedure WaitTip;
  begin
    Deadline := GetTickCount64 + 7000;
    while not MainForm.Language.SignatureTip.Visible and (GetTickCount64 < Deadline) do Pump;
  end;
  procedure WaitAnalysis;
  begin
    Deadline := GetTickCount64 + 20000;
    while (Length(Py.Diagnostics(Entry)) = 0) and (GetTickCount64 < Deadline) do Pump;
  end;
begin
  if (ParamStr(2) <> '-c') or (ParamStr(3) = '') then raise Exception.Create('Pass -c and an isolated test config folder');
  ToolDir := ExpandFileName('third_party\out\python-tools-1.1.414-24.24.0\');
  Node := ToolDir + 'node-v24.24.0-win-x64\node.exe';
  Script := ToolDir + 'package\langserver.index.js';
  if GetEnvironmentVariable('LAPIS_TEST_PYTHON_TOOLS') <> '' then begin
    ToolDir := IncludeTrailingPathDelimiter(GetEnvironmentVariable('LAPIS_TEST_PYTHON_TOOLS'));
    Node := ToolDir + 'node.exe';
    Script := ToolDir + 'package\langserver.index.js';
  end;
  if not FileExists(Script) or not FileExists(Node) then raise Exception.Create('Missing pinned test tools');
  Root := ExpandFileName(ParamStr(3)) + '\mixed folder';
  ForceDirectories(Root);
  Entry := Root + '\main.py';
  Lib := Root + '\helper.py';
  Cpp := Root + '\sample.cpp';
  TFile.WriteAllText(Entry,Source);
  TFile.WriteAllText(Lib,'def scale(value: int) -> int:'#10'    return value * 2'#10);
  TFile.WriteAllText(Cpp,'int main() {return 0;}'#10);
  Settings.Load(ParamStr(3),Root);
  Settings.Interpreter := CreateEnvironment(Settings.Executable, Root, True);
  TFile.WriteAllText(Root + '\.venv\Lib\site-packages\only_in_env.py','x = 42'#10);
  Settings.Save;
  Application.CreateForm(TMainForm,MainForm);
  try
    MainForm.Show;
    MainForm.Language.ConfigurePython(True,Node,Script);
    MainForm.OpenFile(Cpp);
    Clang := MainForm.Language.SessionFor(Cpp);
    MainForm.OpenFile(Lib);
    MainForm.OpenFile(Entry);
    Ed := MainForm.Editor;
    Py := MainForm.Language.SessionFor(Entry);
    Check((Py is TPyright) and (Clang is TClangd) and (MainForm.Language.SessionFor(Lib) = Py), 'real mixed workspace routing');
    WaitAnalysis;
    Check((Clang.State = csReady) and (Py.State = csReady), 'both servers ready ' + Py.StatusText(Entry));
    Check((Length(Py.Diagnostics(Entry)) = 1) and (Py.Diagnostics(Entry)[0].StartLine = 3)
      and (Py.Diagnostics(Entry)[0].Severity = 1), 'type error only, environment import resolved ' + Py.StatusText(Entry));
    Ed.Text.LogicalCaretXY := Point(23,3);
    MenuPath('Search|Hover Information').Click;
    WaitTip;
    Check(MainForm.Language.SignatureTip.Visible and ContainsText(MainForm.Language.SignatureTip.Caption,'scale'),
      'Pyright hover ' + MainForm.Language.SignatureTip.Caption);
    MainForm.Language.Dismiss(nil);
    Ed.Text.LogicalCaretXY := Point(28,3);
    MenuPath('Search|Signature Help').Click;
    WaitTip;
    Check(MainForm.Language.SignatureTip.Visible and ContainsText(MainForm.Language.SignatureTip.Caption,'value'),
      'Pyright signature ' + MainForm.Language.SignatureTip.Caption);
    MainForm.Language.Dismiss(nil);
    Ed.Text.LogicalCaretXY := Point(22,3);
    MenuPath('Search|Code Completion').Click;
    Deadline := GetTickCount64 + 7000;
    while not MainForm.Language.CompletionList.Visible and (GetTickCount64 < Deadline) do Pump;
    Check(MainForm.Language.CompletionList.Visible and ContainsText(MainForm.Language.CompletionList.Items.Text,'scale'),
      'Pyright member completion');
    MainForm.Language.Dismiss(nil);
    Ed.Text.LogicalCaretXY := Point(23,3);
    MenuPath('Search|Find References').Click;
    Deadline := GetTickCount64 + 7000;
    while (MainForm.FindOutput.Count = 0) and (GetTickCount64 < Deadline) do Pump;
    Check((MainForm.FindOutput.Count >= 3) and ContainsText(MainForm.FindOutput.Items.Text,'helper.py'), 'Pyright references across modules');
    // Rename through the menu and dialog, as a user would, then undo it per buffer.
    Ed.Text.LogicalCaretXY := Point(23,3);
    Preview := TPreviewDriver.Create(mrOK);
    try
      Application.QueueAsyncCall(EnterName, 0);
      MenuPath('Search|Rename Symbol').Click;
      Deadline := GetTickCount64 + 10000;
      while (Pos('twice', Ed.BufferText) = 0) and (GetTickCount64 < Deadline) do Pump;
      Check((Preview.Shown = 1) and ContainsText(Preview.Seen, 'Rename scale to twice: 3 edit(s) in 2 file(s)') and
        ContainsText(Preview.Seen, 'helper.py  (1 edit(s))'), 'Pyright rename preview ' + Preview.Seen);
    finally Preview.Free end;
    Lib2 := MainForm.FindEditor(Lib);
    Check(Asked and (MainForm.Editor = Ed) and (Ed.Text.Lines[2] = 'answer: str = helper.twice(2)') and
      (Ed.Text.Lines[3] = 'print(helper.twice(3))') and Assigned(Lib2) and
      (Lib2.Text.Lines[0] = 'def twice(value: int) -> int:'), 'Pyright rename applied in both buffers ' + MainForm.Statusbar.SimpleText);
    Check((TFile.ReadAllText(Entry) = Source) and (Pos('def scale', TFile.ReadAllText(Lib)) = 1) and
      ContainsText(MainForm.Statusbar.SimpleText, 'unsaved'), 'Pyright rename leaves disk untouched');
    Ed.Text.Undo;
    Lib2.Text.Undo;
    Check((Ed.BufferText = Source) and (Lib2.Text.Lines[0] = 'def scale(value: int) -> int:'), 'Pyright rename undone per buffer');
    Ed.Text.Modified := False;
    Lib2.Text.Modified := False;
    Deadline := GetTickCount64 + 7000;
    while (Length(Py.Diagnostics(Entry)) <> 1) and (GetTickCount64 < Deadline) do Pump;
    MenuPath('Search|Goto Implementation').Click;
    Deadline := GetTickCount64 + 7000;
    while (MainForm.Editor = Ed) and (GetTickCount64 < Deadline) do Pump;
    Check(SameFileName(MainForm.Editor.FileName,Lib) and (MainForm.Editor.Text.CaretY = 1), 'Pyright definition opens helper');
    // M3.1: several definition targets go to the results list; a double-click opens one.
    TFile.WriteAllText(Root + '\multi.py', 'import sys'#10'if len(sys.argv) > 1:'#10'    def pick() -> int:'#10 +
      '        return 1'#10'else:'#10'    def pick() -> int:'#10'        return 2'#10'print(pick())'#10);
    MainForm.OpenFile(Root + '\multi.py');
    MainForm.FindOutput.Clear;
    MainForm.Editor.Text.LogicalCaretXY := Point(8,8);
    MenuPath('Search|Goto Implementation').Click;
    Deadline := GetTickCount64 + 10000;
    while (MainForm.FindOutput.Count < 2) and (GetTickCount64 < Deadline) do Pump;
    Check((MainForm.FindOutput.Count = 2) and ContainsText(MainForm.FindOutput.Items[0], 'multi.py  3:9   def pick() -> int:') and
      ContainsText(MainForm.FindOutput.Items[1], 'multi.py  6:9') and (MainForm.Editor.Text.CaretY = 8) and
      (MainForm.Statusbar.SimpleText = '2 definitions of pick. Double-click one in the results list.'),
      'Pyright: two definition targets listed ' + MainForm.Statusbar.SimpleText + ' ' + MainForm.FindOutput.Items.Text);
    MainForm.FindOutput.ItemIndex := 1;
    MainForm.FindOutput.OnDblClick(MainForm.FindOutput);
    Check(SameFileName(MainForm.Editor.FileName, Root + '\multi.py') and (MainForm.Editor.Text.CaretY = 6) and
      (MainForm.Editor.Text.LogicalCaretXY.X = 9), 'results list opens the second definition at 6:9');
    MainForm.Editor.Text.LogicalCaretXY := Point(1,5);
    MenuPath('Search|Find References').Click;
    Deadline := GetTickCount64 + 7000;
    while not ContainsText(MainForm.Statusbar.SimpleText, 'No references') and (GetTickCount64 < Deadline) do Pump;
    Check(MainForm.Statusbar.SimpleText = 'No references found for else.', 'empty references explained ' + MainForm.Statusbar.SimpleText);
    // M3.3: jumps so far: main.py:3 -> helper.py:1, then multi.py:8 -> multi.py:6. Caret moves are not recorded.
    MenuPath('Search|Navigate Back').Click;
    Check(SameFileName(MainForm.Editor.FileName, Root + '\multi.py') and (MainForm.Editor.Text.CaretY = 8),
      'Back returns to the jump origin in the same file ' + IntToStr(MainForm.Editor.Text.CaretY));
    MenuPath('Search|Navigate Back').Click;
    Check(SameFileName(MainForm.Editor.FileName, Lib) and (MainForm.Editor.Text.CaretY = 1), 'Back crosses files to helper.py');
    MenuPath('Search|Navigate Back').Click;
    Check((MainForm.Editor = Ed) and (Ed.Text.CaretY = 3), 'Back reaches main.py');
    MenuPath('Search|Navigate Back').Click;
    Check((MainForm.Editor = Ed) and ContainsText(MainForm.Statusbar.SimpleText, 'No earlier location'), 'Back stops at the oldest entry');
    MenuPath('Search|Navigate Forward').Click;
    MenuPath('Search|Navigate Forward').Click;
    MenuPath('Search|Navigate Forward').Click;
    // The newest entry holds where the user was when pressing Back (moved to 5:1 for the references check).
    Check(SameFileName(MainForm.Editor.FileName, Root + '\multi.py') and (MainForm.Editor.Text.CaretY = 5) and
      (MainForm.Editor.Text.LogicalCaretXY.X = 1), 'Forward returns to where Back was pressed ' +
      Format('%d:%d', [MainForm.Editor.Text.CaretY, MainForm.Editor.Text.LogicalCaretXY.X]));
    MenuPath('Search|Navigate Forward').Click;
    Check(ContainsText(MainForm.Statusbar.SimpleText, 'No later location'), 'Forward stops at the newest entry');
    MenuPath('Search|Navigate Back').Click;
    MenuPath('Search|Navigate Back').Click;
    Check(SameFileName(MainForm.Editor.FileName, Lib), 'back at helper.py before deleting multi.py');
    // Entries in a closed and deleted file are skipped and dropped.
    MainForm.OpenFile(Root + '\multi.py');
    MenuPath('File|Close').Click;
    DeleteFile(Root + '\multi.py');
    MainForm.OpenFile(Lib);
    MenuPath('Search|Navigate Forward').Click;
    Check(SameFileName(MainForm.Editor.FileName, Lib) and ContainsText(MainForm.Statusbar.SimpleText, 'No later location'),
      'Forward skips locations in a deleted file ' + MainForm.Statusbar.SimpleText);
    MenuPath('Search|Navigate Back').Click;
    Check((MainForm.Editor = Ed) and (Ed.Text.CaretY = 3), 'history still reaches main.py after dropping entries');
    // M3.2 with Pyright: workspace symbols from the Python root, then file symbols.
    Symbols := TSymbolDriver.Create('scale', '');
    try
      MenuPath('Search|Go to Symbol in Workspace').Click;
      Deadline := GetTickCount64 + 10000;
      while (Symbols.Shown = 0) and not ContainsText(MainForm.Statusbar.SimpleText, 'No symbols') and (GetTickCount64 < Deadline) do Pump;
      Pump;
      Check((Symbols.Shown = 1) and ContainsText(Symbols.Seen, 'scale   function') and
        SameFileName(MainForm.Editor.FileName, Lib) and (MainForm.Editor.Text.CaretY = 1),
        'Pyright workspace symbol opens helper.scale ' + Symbols.Seen + MainForm.Statusbar.SimpleText);
    finally Symbols.Free end;
    Symbols := TSymbolDriver.Create('', '!');
    try
      MenuPath('Search|Go to Symbol in File').Click;
      Deadline := GetTickCount64 + 8000;
      while (Symbols.Shown = 0) and (GetTickCount64 < Deadline) do Pump;
      Pump;
      Check((Symbols.Shown = 1) and ContainsText(Symbols.Seen, 'scale   function') and
        (MainForm.Statusbar.SimpleText = 'Go to Symbol cancelled.') and SameFileName(MainForm.Editor.FileName, Lib),
        'Pyright document symbols, cancel keeps the position ' + Symbols.Seen);
    finally Symbols.Free end;
    MainForm.OpenFile(Entry);
    MainForm.OpenFile(Entry);
    Ed.Text.BlockBegin := Point(9,3);
    Ed.Text.BlockEnd := Point(12,3);
    TypeText(Ed,'int');
    Check(Ed.Text.Modified and (Ed.Text.Lines[2] = 'answer: int = helper.scale(2)'),
      'SynEdit user edit stays unsaved ' + Ed.Text.Lines[2]);
    Deadline := GetTickCount64 + 7000;
    while (Py.StatusText(Entry) <> 'Pyright: no problems') and (GetTickCount64 < Deadline) do Pump;
    Check((Py.StatusText(Entry) = 'Pyright: no problems') and (TFile.ReadAllText(Entry) = Source), 'Pyright unsaved diagnostics clear');
    MainForm.Language.Configure(False,True,False,'');
    Check((MainForm.Language.SessionFor(Entry) = Py) and (Py.State = csReady), 'disable clangd keeps Pyright');
    MainForm.Language.Configure(True,True,False,'');
    Clang := MainForm.Language.SessionFor(Cpp);
    Settings.Interpreter := '';
    Settings.Save;
    MainForm.Language.PythonChanged(Root);
    Py := MainForm.Language.SessionFor(Entry);
    WaitAnalysis;
    Check((Length(Py.Diagnostics(Entry)) > 0) and (Py.Diagnostics(Entry)[0].StartLine = 2),
      'switch to base interpreter invalidates environment-only import');
    Check((MainForm.Language.SessionFor(Cpp) = Clang) and (Clang.State = csReady), 'interpreter switch keeps clangd');
    // A second independent root that selects the first root's environment.
    Root2 := ExpandFileName(ParamStr(3)) + '\second root';
    Other := Root2 + '\other.py';
    ForceDirectories(Root2);
    TFile.WriteAllText(Root2 + '\pyproject.toml', '');
    TFile.WriteAllText(Other, 'import only_in_env'#10'value: int = only_in_env.x'#10'bad: str = 1'#10);
    Second.Load(ParamStr(3), Root2);
    Second.Interpreter := Root + '\.venv\Scripts\python.exe';
    Second.Save;
    MainForm.OpenFile(Other);
    Py2 := MainForm.Language.SessionFor(Other);
    Deadline := GetTickCount64 + 20000;
    while (Length(Py2.Diagnostics(Other)) = 0) and (GetTickCount64 < Deadline) do Pump;
    Check((Py2 is TPyright) and (Py2 <> Py) and (Py.State = csReady) and (Py2.State = csReady) and
      (Length(Py2.Diagnostics(Other)) = 1) and (Py2.Diagnostics(Other)[0].StartLine = 3) and
      (Length(Py.Diagnostics(Entry)) > 0) and (Py.Diagnostics(Entry)[0].StartLine = 2),
      'two Python roots with separate interpreters at once');
    // A real crash of one Pyright process recovers it and leaves the other root alone.
    Pid := ServerPid(Py);
    Pid2 := ServerPid(Py2);
    CrashServer(Py2);
    Deadline := GetTickCount64 + 25000;
    while not ((Py2.State = csReady) and (ServerPid(Py2) <> 0) and (ServerPid(Py2) <> Pid2) and
      (Length(Py2.Diagnostics(Other)) = 1)) and (GetTickCount64 < Deadline) do Pump;
    Check((Py2.State = csReady) and (ServerPid(Py2) <> Pid2) and (Length(Py2.Diagnostics(Other)) = 1) and
      (Py.State = csReady) and (ServerPid(Py) = Pid) and (MainForm.Language.SessionFor(Other) = Py2),
      'Pyright crash recovery keeps the other root ' + Py2.StatusText(Other));
    MainForm.OpenFile(Other);
    MenuPath('File|Close').Click;
    Check((MainForm.Language.SessionFor(Other) = nil) and (Py.State = csReady), 'closing one root keeps the other');
    // No usable interpreter: Pyright still starts, says imports are limited, and runs no
    // interpreter of its own choosing (one selection path for every Python feature).
    Root3 := ExpandFileName(ParamStr(3)) + '\untrusted root';
    Third := Root3 + '\third.py';
    FakePython(Root3);
    TFile.WriteAllText(Root3 + '\pyproject.toml', '');
    TFile.WriteAllText(Third, 'import os'#10'import only_in_env'#10'sep: str = os.sep'#10);
    Second.Load(ParamStr(3), Root3);
    Second.Interpreter := Root3 + '\removed env\Scripts\python.exe';
    Second.Save;
    // Put the stand-in first on PATH: a bare "python" from Pyright would run it.
    OldPath := GetEnvironmentVariable('PATH');
    Windows.SetEnvironmentVariable('PATH', PChar(Root3 + ';' + OldPath));
    MainForm.OpenFile(Third);
    Py3 := MainForm.Language.SessionFor(Third);
    Deadline := GetTickCount64 + 20000;
    while (Length(Py3.Diagnostics(Third)) = 0) and (GetTickCount64 < Deadline) do Pump;
    Pump;
    Check((Py3 is TPyright) and (Py3.State = csReady) and (Length(Py3.Diagnostics(Third)) = 1) and
      (Py3.Diagnostics(Third)[0].StartLine = 2), 'Pyright runs without an interpreter, standard library resolves');
    Check(ContainsText(MainForm.LanguageStatus.Caption, 'imports limited'), 'limited import status ' + MainForm.LanguageStatus.Caption);
    Windows.SetEnvironmentVariable('PATH', PChar(OldPath));
    Check(not FileExists(Root3 + '\ran.txt'), 'no interpreter outside the selection is executed');
    MenuPath('File|Close').Click;
    MainForm.OpenFile(Entry);
    MainForm.Language.ConfigurePython(True,Node,Root + '\removed.js');
    Py := MainForm.Language.SessionFor(Entry);
    Deadline := GetTickCount64 + 3000;
    while (Py.State = csStarting) and (GetTickCount64 < Deadline) do Pump;
    Check((Py.State = csNotFound) and (Ed.Text.Modified) and (Clang.State = csReady), 'missing Pyright retains unsaved editor and clangd');
    Ed.Text.Modified := False;
    MenuPath('File|Close').Click;
    MainForm.OpenFile(Lib);
    MenuPath('File|Close').Click;
    Check((MainForm.Language.SessionFor(Lib) = nil) and (Clang.State = csReady), 'last Python close leaves clangd running');
  finally MainForm.Free; MainForm := nil end;
end;

// Native file dialogs run their own loop: a thread timer answers the first one shown.
// With DialogFile set it types that name and presses the default button, else it closes it.
var DialogSeen: Boolean; DialogFile: String;

function FillEdit(Wnd: HWND; Param: LPARAM): BOOL; stdcall;
var Cls: array[0..63] of AnsiChar;
begin
  Result := True;
  if (GetClassNameA(Wnd, Cls, 64) > 0) and (StrPas(Cls) = 'Edit') and
     (GetClassNameA(GetParent(Wnd), Cls, 64) > 0) and (StrPas(Cls) = 'ComboBox') then begin
    SendMessageW(Wnd, WM_SETTEXT, 0, LPARAM(PWideChar(UnicodeString(DialogFile))));
    Result := False;
  end;
end;

function CloseDialog(Wnd: HWND; Param: LPARAM): BOOL; stdcall;
var Cls: array[0..63] of AnsiChar;
begin
  Result := True;
  if IsWindowVisible(Wnd) and (GetClassNameA(Wnd, Cls, 64) > 0) and (StrPas(Cls) = '#32770') then begin
    DialogSeen := True;
    if DialogFile <> '' then begin
      EnumChildWindows(Wnd, @FillEdit, 0);
      PostMessage(GetDlgItem(Wnd, IDOK), BM_CLICK, 0, 0);
      DialogFile := '';
    end else PostMessage(Wnd, WM_CLOSE, 0, 0);
    Result := False;
  end;
end;

procedure CancelDialogs(Wnd: HWND; Msg: UINT; Id: UINT_PTR; Time: DWORD); stdcall;
begin
  EnumThreadWindows(GetCurrentThreadId, @CloseDialog, 0);
end;

type
  TPythonRun = class
    Root, Probe: String;
    Settings: TPythonSettings;
    LongestPump: QWord;
    function Log: String;
    function Finished: Boolean;
    procedure Run(const Args: String; Timeout: Integer = 20000);
    function Line(const S: String): Boolean;
    function PidAlive: Boolean;
    procedure Execute;
  end;

function TPythonRun.Log: String;
begin Result := MainForm.LogOutput.Lines.Text end;

function TPythonRun.Finished: Boolean;
var L: TStrings;
begin
  L := MainForm.LogOutput.Lines;
  Result := (L.Count > 0) and (StartsStr('Exit code ', L[L.Count - 1]) or (L[L.Count - 1] = 'Stopped'));
end;

function TPythonRun.Line(const S: String): Boolean;
begin Result := MainForm.LogOutput.Lines.IndexOf(S) >= 0 end;

// Set the saved arguments, press Run and wait for the end (or Timeout, for runs stopped later).
procedure TPythonRun.Run(const Args: String; Timeout: Integer);
var Deadline, T: QWord;
begin
  Settings.Load(ParamStr(3), Root);
  Settings.Args := Args;
  Settings.Save;
  MainForm.OpenFile(Probe);
  MainForm.LogOutput.Clear;
  MenuPath('Execute|Run').Click;
  LongestPump := 0;
  Deadline := GetTickCount64 + QWord(Timeout);
  while not Finished and (GetTickCount64 < Deadline) do begin
    T := GetTickCount64;
    Application.ProcessMessages;
    if GetTickCount64 - T > LongestPump then LongestPump := GetTickCount64 - T;
    Sleep(5);
  end;
end;

function TPythonRun.PidAlive: Boolean;
var H: THandle; Pid: DWORD;
begin
  Pid := StrToIntDef(Trim(TFile.ReadAllText(Root + '\pid.txt')), 0);
  H := OpenProcess(SYNCHRONIZE, False, Pid);
  if H = 0 then Exit(False);
  try Result := WaitForSingleObject(H, 3000) <> WAIT_OBJECT_0 finally CloseHandle(H) end;
end;

procedure TPythonRun.Execute;
const
  Source = 'import os, sys, time'#10 +
    'm = sys.argv[1]'#10 +
    'if m == "ok":'#10 +
    '    print("out line")'#10 +
    '    print("err line", file=sys.stderr)'#10 +
    '    print("uni héllo 中文 \U0001F600")'#10 +
    'elif m == "args":'#10 +
    '    print("ARGS", sys.argv[2:])'#10 +
    'elif m == "cwd":'#10 +
    '    print("CWD", os.getcwd())'#10 +
    'elif m == "env":'#10 +
    '    print("ENV", os.environ.get("LAPIS_RUN_VAR"), os.environ.get("PYTHONIOENCODING"))'#10 +
    'elif m == "raise":'#10 +
    '    raise ValueError("boom")'#10 +
    'elif m == "exit":'#10 +
    '    sys.exit(7)'#10 +
    'elif m == "sleep":'#10 +
    '    open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "pid.txt"), "w").write(str(os.getpid()))'#10 +
    '    print("started", flush=True)'#10 +
    '    time.sleep(60)'#10 +
    'elif m == "flood":'#10 +
    '    for i in range(200000): print("flood", i)'#10 +
    '    print("flood done")'#10;
var Deadline: QWord; CanClose: Boolean; Ed: TEditor; Timer: UINT_PTR; Edit: String; Count: Integer;
begin
  if (ParamStr(2) <> '-c') or (ParamStr(3) = '') then raise Exception.Create('Pass -c and an isolated test config folder');
  Root := ExpandFileName(ParamStr(3)) + '\run root with spaces';
  Probe := Root + '\probe script.py';
  Edit := Root + '\edited.py';
  ForceDirectories(Root + '\sub dir');
  TFile.WriteAllText(Root + '\pyproject.toml', '');
  TFile.WriteAllText(Probe, Source);
  TFile.WriteAllText(Edit, 'print("before")'#10);
  TFile.WriteAllText(ExpandFileName(ParamStr(3)) + '\devcpp.ini', '[Options]'#13#10'CaptureOutput=1'#13#10);
  Application.CreateForm(TMainForm, MainForm);
  try
    MainForm.Show;
    Run('ok');
    Check(Line('Exit code 0') and Line('out line') and Line('err line') and (Pos('"' + Probe + '" ok', Log) > 0),
      'Python run captures stdout, stderr, exit code and quotes the script path');
    Check(Line(UTF8String('uni héllo 中文 😀')), 'Python run Unicode output');
    Run('args "two words" plain "café"');
    Check(Line(UTF8String('ARGS [''two words'', ''plain'', ''café'']')), 'Python arguments with spaces and Unicode ' + Log);
    Settings.WorkDir := 'sub dir';
    Settings.Save;
    Run('cwd');
    Check(Line('CWD ' + Root + '\sub dir'), 'Python working directory relative to root');
    Settings.WorkDir := Root + '\missing dir';
    Settings.Save;
    Run('cwd', 3000);
    Check(ContainsText(Log, 'working directory does not exist') and not Line('Exit code 0'), 'missing working directory reported');
    Settings.WorkDir := '';
    Settings.Env := [UTF8String('LAPIS_RUN_VAR=hello wörld')];
    Settings.Save;
    Run('env');
    Check(Line(UTF8String('ENV hello wörld utf-8')) and (GetEnvironmentVariable('LAPIS_RUN_VAR') = ''),
      'per-run environment reaches the child only');
    Settings.Env := nil;
    Settings.Save;
    Run('raise');
    Check(Line('Exit code 1') and ContainsText(Log, 'Traceback (most recent call last)') and Line('ValueError: boom'),
      'uncaught exception shows traceback and exit code 1');
    Run('exit');
    Check(Line('Exit code 7'), 'nonzero exit code');
    Run('sleep', 0);
    Deadline := GetTickCount64 + 15000;
    while not Line('started') and (GetTickCount64 < Deadline) do Pump;
    MenuPath('Execute|Run').Click;
    Check(ContainsText(MainForm.Statusbar.SimpleText, 'Abort'), 'second Run while running asks to stop first');
    MenuPath('Execute|Abort Compilation').Click;
    Deadline := GetTickCount64 + 10000;
    while not Finished and (GetTickCount64 < Deadline) do Pump;
    Check(Line('Stopped') and not PidAlive, 'stop ends the Python process');
    Count := 0;
    while Count < 3 do begin
      Run('ok');
      if Line('Exit code 0') then Inc(Count) else Break;
    end;
    Check(Count = 3, 'repeated runs after stop');
    Run('flood', 60000);
    Check(Line('flood done') and Line('Exit code 0') and Line('flood 199999'),
      Format('heavy output completes, longest UI pass %d ms', [LongestPump]));
    Check(LongestPump < 500, 'UI stays responsive under heavy output');
    Check(Line('[Earlier output removed to limit memory]') and not Line('flood 0') and
      (GetWindowTextLengthW(MainForm.LogOutput.Handle) <= 2000000), 'run log keeps only recent output');
    // Unsaved edits are saved before running.
    MainForm.OpenFile(Edit);
    Ed := MainForm.Editor;
    Ed.Text.BlockBegin := Point(8, 1);
    Ed.Text.BlockEnd := Point(14, 1);
    TypeText(Ed, 'after');
    MainForm.LogOutput.Clear;
    MenuPath('Execute|Run').Click;
    Deadline := GetTickCount64 + 20000;
    while not Finished and (GetTickCount64 < Deadline) do Pump;
    Check(Line('after') and not Ed.Text.Modified and (TFile.ReadAllText(Edit) = 'print("after")'#10),
      'Run saves the modified buffer first');
    // An untitled buffer asks for a name; Cancel runs nothing.
    MenuPath('File|New Python File').Click;
    Ed := MainForm.Editor;
    TypeText(Ed, 'print("untitled")');
    MainForm.LogOutput.Clear;
    DialogSeen := False;
    Timer := SetTimer(0, 0, 300, @CancelDialogs);
    try
      MenuPath('Execute|Run').Click;
    finally KillTimer(0, Timer) end;
    Deadline := GetTickCount64 + 1500;
    while GetTickCount64 < Deadline do Pump;
    Check(DialogSeen and (Ed.FileName = '') and (MainForm.LogOutput.Lines.Count = 0), 'cancelled save runs nothing');
    Ed.Text.Modified := False;
    MenuPath('File|Close').Click;
    // A missing interpreter explains itself and starts nothing.
    Settings.Load(ParamStr(3), Root);
    Settings.Interpreter := Root + '\gone\python.exe';
    Settings.Save;
    Run('ok', 3000);
    Check(ContainsText(Log, 'interpreter is missing') and ContainsText(MainForm.Statusbar.SimpleText, 'Tools > Python Interpreter')
      and not Line('out line'), 'missing interpreter reported');
    Settings.Interpreter := '';
    Settings.Save;
    // Closing the IDE during a run stops the program first, then closes.
    Run('sleep', 0);
    Deadline := GetTickCount64 + 15000;
    while not Line('started') and (GetTickCount64 < Deadline) do Pump;
    CanClose := True;
    MainForm.FormCloseQuery(MainForm, CanClose);
    Check(not CanClose and ContainsText(MainForm.Statusbar.SimpleText, 'Close again'), 'close during run stops it first');
    Deadline := GetTickCount64 + 10000;
    while not Finished and (GetTickCount64 < Deadline) do Pump;
    Check(Line('Stopped') and not PidAlive, 'no orphan after close request');
    CanClose := True;
    MainForm.FormCloseQuery(MainForm, CanClose);
    Check(CanClose, 'second close proceeds');
  finally MainForm.Free; MainForm := nil end;
end;

// Direct children of this process with the given executable name.
function ChildCount(const ExeName: String): Integer;
var Snap: THandle; Entry: TProcessEntry32;
begin
  Result := 0;
  Snap := CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
  if Snap = INVALID_HANDLE_VALUE then Exit;
  try
    Entry.dwSize := SizeOf(Entry);
    if Process32First(Snap, Entry) then
      repeat
        if (Entry.th32ParentProcessID = GetCurrentProcessId) and SameText(StrPas(Entry.szExeFile), ExeName) then Inc(Result);
      until not Process32Next(Snap, Entry);
  finally CloseHandle(Snap) end;
end;

function TreeText: String;
var I: Integer;
begin
  Result := '';
  for I := 0 to MainForm.ProjectView.Items.Count - 1 do Result := Result + MainForm.ProjectView.Items[I].Text + '|';
end;

type
  TManagementInterpreterDriver = class
    Timer: TTimer;
    Exe: String;
    Cancel, Seen: Boolean;
    procedure Tick(Sender: TObject);
  end;

procedure TManagementInterpreterDriver.Tick(Sender: TObject);
var F: TCustomForm; I: Integer;
begin
  F := Screen.ActiveCustomForm;
  if not Assigned(F) or (F.Caption <> 'Python Interpreter') then Exit;
  Timer.Enabled := False;
  Seen := True;
  if Cancel then begin F.ModalResult := mrCancel; Exit end;
  for I := 0 to F.ComponentCount - 1 do
    if F.Components[I] is TComboBox then TComboBox(F.Components[I]).Text := Exe;
  for I := 0 to F.ComponentCount - 1 do
    if (F.Components[I] is TButton) and (TButton(F.Components[I]).Caption = 'Use interpreter') then begin
      TButton(F.Components[I]).Click;
      Exit;
    end;
end;

function CancelFolderClose(const Caption: String): TModalResult;
begin Result := mrCancel end;

procedure PythonProjects;
var Base, App, Bad, Other, Node, Script, Cpp, ToolDir, Json: String; P: TPythonProject; S: TPythonSettings;
  Rejected: Boolean; Py, Py2, Clang: TLspSession; Deadline: QWord; TreeNode: TTreeNode; OldPrompt: TSavePrompt;
  Driver: TManagementInterpreterDriver; I: Integer; LockHandle: THandle; Watch: TPythonFolderWatch; WatchFiles, OpenFiles: TStringList; RootA, RootB, OldRoot, NewRoot, OldFile, Args, WorkDir, Problem, Trusted: String; ActiveNode: TTreeNode;
  function WaitTree(const Present, Absent: String): Boolean;
  begin
    Deadline := GetTickCount64 + 12000;
    repeat
      Pump;
      Result := ((Present = '') or ContainsText(TreeText, Present)) and
        ((Absent = '') or not ContainsText(TreeText, Absent));
    until Result or (Deadline < GetTickCount64);
  end;
  function DriveRun(const Exe: String; Cancel: Boolean): Boolean;
  begin
    Driver := TManagementInterpreterDriver.Create;
    Driver.Exe := Exe;
    Driver.Cancel := Cancel;
    Driver.Timer := TTimer.Create(nil);
    try
      Driver.Timer.Interval := 25;
      Driver.Timer.OnTimer := Driver.Tick;
      Driver.Timer.Enabled := True;
      MenuPath('Execute|Run').Click;
      Result := Driver.Seen;
    finally Driver.Timer.Free; Driver.Free end;
  end;
  function WaitWatches(Count: Integer): Boolean;
  begin
    Deadline := GetTickCount64 + 12000;
    while (ActivePythonWatches <> Count) and (Deadline > GetTickCount64) do Pump;
    Result := ActivePythonWatches = Count;
  end;
  procedure WaitRun;
  begin
    Deadline := GetTickCount64 + 20000;
    while (Deadline > GetTickCount64) and not ((MainForm.LogOutput.Lines.Count > 0) and
      (StartsStr('Exit code', MainForm.LogOutput.Lines[MainForm.LogOutput.Lines.Count - 1]) or
       (MainForm.LogOutput.Lines.Count > 0) and ContainsText(MainForm.Statusbar.SimpleText, 'missing'))) do Pump;
  end;
  procedure RunMenu(const Item: String);
  begin
    MainForm.LogOutput.Clear;
    MenuPath(Item).Click;
    WaitRun;
  end;
  function Logged(const Line: String): Boolean;
  begin Result := MainForm.LogOutput.Lines.IndexOf(Line) >= 0 end;
  procedure StartForm;
  begin
    Application.CreateForm(TMainForm, MainForm);
    MainForm.Show;
    MainForm.Language.ConfigurePython(True, Node, Script);
  end;
  // Servers retire asynchronously (shutdown, then forced after two seconds).
  function ServersGone: Boolean;
  begin
    Deadline := GetTickCount64 + 6000;
    while (Deadline > GetTickCount64) and (ChildCount('node.exe') + ChildCount('clangd.exe') > 0) do Pump;
    Result := ChildCount('node.exe') + ChildCount('clangd.exe') = 0;
  end;
  procedure WaitSession(const Path: String);
  begin
    Deadline := GetTickCount64 + 20000;
    while (Deadline > GetTickCount64) and not (Assigned(MainForm.Language.SessionFor(Path)) and
      (MainForm.Language.SessionFor(Path).State = csReady)) do Pump;
  end;
begin
  if (ParamStr(2) <> '-c') or (ParamStr(3) = '') then raise Exception.Create('Pass -c and an isolated test config folder');
  ToolDir := IncludeTrailingPathDelimiter(GetEnvironmentVariable('LAPIS_TEST_PYTHON_TOOLS'));
  Node := ToolDir + 'node.exe';
  Script := ToolDir + 'package\langserver.index.js';
  if not FileExists(Script) or not FileExists(Node) then raise Exception.Create('Set LAPIS_TEST_PYTHON_TOOLS to the staged kit');
  Base := ExpandFileName(ParamStr(3)) + '\projects with spaces';
  // Creation and the shareable file.
  App := ExtractFileDir(CreatePythonProject(Base + '\new app'));
  P.Load(App);
  Json := TFile.ReadAllText(App + '\' + PythonProjectFile);
  Check(FileExists(App + '\main.py') and SameFileName(P.Entry, App + '\main.py') and (P.Hint = '') and
    (P.Problem = '') and ContainsText(Json, '"entry" : "main.py"') and not ContainsText(Json, ':\\'),
    'create a basic Python project with a relative entry point ' + Json);
  Rejected := False;
  try CreatePythonProject(App) except on E: Exception do Rejected := True end;
  Check(Rejected and (TFile.ReadAllText(App + '\' + PythonProjectFile) = Json), 'never overwrite a project file');
  Bad := Base + '\bad project';
  ForceDirectories(Bad);
  TFile.WriteAllText(Bad + '\' + PythonProjectFile, '{ "python": { "entry": "main.py", ');
  P.Load(Bad);
  Check(ContainsText(P.Problem, 'not valid JSON') and (P.Entry = ''), 'malformed project file reported and ignored');
  TFile.WriteAllText(Bad + '\' + PythonProjectFile, '{ "python": { "entry": "..\\outside.py", "interpreter": "C:\\Python\\python.exe" } }');
  P.Load(Bad);
  Check((P.Entry = '') and (P.Hint = '') and (P.Problem <> ''), 'entry outside the folder and absolute interpreter rejected ' + P.Problem);
  Check(SameFileName(PythonRoot(App + '\main.py'), App), 'project file marks the Python root');
  // A mixed folder: Python sources, a C++ file, an environment and caches that the tree skips,
  // and an interpreter hint that points at a stand-in which must never run.
  App := Base + '\mixed app';
  ForceDirectories(App + '\sub');
  ForceDirectories(App + '\__pycache__');
  FakePython(App + '\.venv\Scripts');
  TFile.WriteAllText(App + '\' + PythonProjectFile,
    '{ "format": 1, "custom": "kept", "python": { "entry": "main.py", "interpreter": ".venv/Scripts/python.exe" } }');
  TFile.WriteAllText(App + '\main.py', 'import sys'#10'import helper'#10'print(helper.greet(), sys.argv[1:])'#10);
  TFile.WriteAllText(App + '\helper.py', 'def greet() -> str:'#10'    return "hi"'#10#10 +
    'if __name__ == "__main__":'#10'    print("helper direct")'#10);
  TFile.WriteAllText(App + '\sub\tool.py', 'import sys'#10'print("tool", sys.argv[1:])'#10);
  TFile.WriteAllText(App + '\__pycache__\cached.py', '');
  TFile.WriteAllText(App + '\native.cpp', 'int main() { return 0; }'#10);
  TFile.WriteAllText(ExpandFileName(ParamStr(3)) + '\devcpp.ini', '[Options]'#13#10'CaptureOutput=1'#13#10);
  StartForm;
  try
    MainForm.OpenFile(App + '\' + PythonProjectFile);
    Check(SameFileName(MainForm.PythonFolder.Root, App) and Assigned(MainForm.Editor) and
      SameFileName(MainForm.Editor.FileName, App + '\main.py'), 'open the folder through its project file opens the entry point');
    Check(ContainsText(TreeText, 'main.py  (entry point)|') and ContainsText(TreeText, '|helper.py|') and
      ContainsText(TreeText, 'sub\tool.py') and not ContainsText(TreeText, 'cached') and not ContainsText(TreeText, 'Scripts'),
      'folder tree lists sources and skips environments and caches ' + TreeText);
    WaitSession(App + '\main.py');
    Check((ChildCount('node.exe') = 1) and (ChildCount('clangd.exe') = 0), 'Python-only use starts Pyright and not clangd');
    S.Load(ParamStr(3), App);
    Check(not SameFileName(S.Executable, App + '\.venv\Scripts\python.exe') and SameFileName(MainForm.PythonFolder.Hint,
      App + '\.venv\Scripts\python.exe'), 'interpreter hint is read but not selected');
    // Explicitly select the trusted installed interpreter. The project hint is untrusted.
    S.Load(ParamStr(3), App);
    S.Interpreter := S.Executable;
    S.Save;
    MainForm.OpenFile(App + '\helper.py');
    RunMenu('Execute|Run');
    Check(Logged('hi []'), 'Run starts the entry point from another module ' + MainForm.LogOutput.Lines.Text);
    RunMenu('Execute|Run Current Python File');
    Check(Logged('helper direct'), 'Run Current Python File runs the active module');
    MainForm.OpenFile(App + '\sub\tool.py');
    MenuPath('Execute|Set Python Entry Point').Click;
    Json := TFile.ReadAllText(App + '\' + PythonProjectFile);
    Check(ContainsText(Json, '"sub/tool.py"') and ContainsText(Json, '"kept"') and ContainsText(Json, '.venv/Scripts/python.exe'),
      'choose the entry point, keeping other keys ' + Json);
    S.Load(ParamStr(3), App);
    S.Args := 'first "second arg"';
    S.Save;
    MainForm.OpenFile(App + '\main.py');
    RunMenu('Execute|Run');
    Check(Logged('tool [''first'', ''second arg'']'), 'new entry point runs with saved arguments ' + MainForm.LogOutput.Lines.Text);
    // A file added outside the IDE joins the tree when opened.
    TFile.WriteAllText(App + '\sub\added later.py', 'print("added")'#10);
    MainForm.OpenFile(App + '\sub\added later.py');
    Check(WaitTree('sub\added later.py', ''), 'added file appears in the folder tree');
    // M3.P: changes made by other programs appear when the IDE is activated again.
    Check(not MainForm.RefreshPythonFolder, 'unchanged folder keeps its tree');
    TFile.WriteAllText(App + '\outside new.py', 'x = 1'#10);
    Check(WaitTree('|outside new.py|', ''),
      'file created outside appears while the IDE stays focused ' + TreeText);
    RenameFile(App + '\outside new.py', App + '\sub\outside renamed.py');
    Check(WaitTree('sub\outside renamed.py', 'outside new.py'), 'file renamed outside follows on refresh ' + TreeText);
    DeleteFile(App + '\sub\outside renamed.py');
    Check(WaitTree('', 'outside renamed'), 'file deleted outside leaves the tree');
    // Mixed routing, started lazily.
    Cpp := App + '\native.cpp';
    MainForm.OpenFile(Cpp);
    Clang := MainForm.Language.SessionFor(Cpp);
    Py := MainForm.Language.SessionFor(App + '\main.py');
    Deadline := GetTickCount64 + 15000;
    while (Deadline > GetTickCount64) and (ChildCount('clangd.exe') = 0) do Pump;
    Check((Clang is TClangd) and (Py is TPyright) and (ChildCount('clangd.exe') = 1) and (ChildCount('node.exe') = 1),
      'mixed folder routes C++ to clangd and Python to Pyright, each started on first use');
    // A second, independent root with a broken interpreter choice does not affect the first.
    Other := Base + '\other root é';
    ForceDirectories(Other);
    TFile.WriteAllText(Other + '\pyproject.toml', '');
    TFile.WriteAllText(Other + '\solo.py', 'print("solo")'#10);
    S.Load(ParamStr(3), Other);
    S.Interpreter := Other + '\moved env\Scripts\python.exe';
    S.Save;
    MainForm.OpenFile(Other + '\solo.py');
    WaitSession(Other + '\solo.py');
    Py2 := MainForm.Language.SessionFor(Other + '\solo.py');
    Check((Py2 <> Py) and (Py2 is TPyright) and (ChildCount('node.exe') = 2), 'two roots, two Pyright sessions at once');
    RunMenu('Execute|Run');
    Check(ContainsText(MainForm.LogOutput.Lines.Text, 'interpreter is missing') and not Logged('solo'),
      'a file outside the open folder reports its missing interpreter');
    MainForm.OpenFile(App + '\main.py');
    RunMenu('Execute|Run');
    Check(Logged('tool [''first'', ''second arg'']'), 'the first root still runs with its own interpreter');
    Check(not FileExists(App + '\.venv\Scripts\ran.txt'), 'the project interpreter hint was never executed');
    // Open two projects and exercise selection, execution and closing.
    TFile.WriteAllText(Other + '\entry.py', 'import sys'#10'print("B", sys.argv[1:])'#10);
    TFile.WriteAllText(Other + '\' + PythonProjectFile,
      '{ "format": 1, "python": { "entry": "entry.py" } }');
    S.Load(ParamStr(3), App);
    Json := S.Executable;
    S.Load(ParamStr(3), Other);
    S.Interpreter := Json;
    S.Args := '"B arg"';
    S.Save;
    MainForm.OpenPythonFolder(Other);
    Check((MainForm.PythonFolders.Count = 2) and ContainsText(TreeText, 'Python: ' + ExtractFileName(App)) and
      ContainsText(TreeText, 'Python: ' + ExtractFileName(Other)), 'both Python folders appear');
    MainForm.OpenPythonFolder(Other + '\.');
    Check(MainForm.PythonFolders.Count = 2, 'duplicate folder is not added');
    Check(SameFileName(MainForm.PythonFolder.Entry, Other + '\entry.py'), 'B retains its entry');
    RunMenu('Execute|Run');
    Check(Logged('B [''B arg'']'), 'B uses its own arguments ' + MainForm.LogOutput.Lines.Text);
    MainForm.OpenFile(App + '\main.py');
    Check(SameFileName(MainForm.PythonFolder.Entry, App + '\sub\tool.py'), 'switch selects A');
    RunMenu('Execute|Run');
    Check(Logged('tool [''first'', ''second arg'']'), 'A uses its own entry and arguments');
    MainForm.OpenFile(App + '\helper.py');
    RunMenu('Execute|Run Current Python File');
    Check(Logged('helper direct'), 'current file runs A helper');
    MainForm.OpenFile(Other + '\solo.py');
    MenuPath('Execute|Set Python Entry Point').Click;
    Check(SameFileName(MainForm.PythonFolder.Entry, Other + '\solo.py') and
      ContainsText(TFile.ReadAllText(App + '\' + PythonProjectFile), 'sub/tool.py'), 'entry change affects B only');
    TFile.WriteAllText(Other + '\new file.py', 'pass'#10);
    Check(WaitTree('new file.py', ''), 'B refresh adds file');
    RenameFile(Other + '\new file.py', Other + '\renamed.py');
    Check(WaitTree('renamed.py', 'new file.py'), 'B refresh follows rename');
    DeleteFile(Other + '\renamed.py');
    Check(WaitTree('', 'renamed.py'), 'B refresh follows deletion');
    MainForm.OpenFile(App + '\main.py');
    MainForm.Editor.Text.Modified := True;
    OldPrompt := SavePrompt;
    SavePrompt := CancelFolderClose;
    try
      MenuPath('File|Close Folder').Click;
      Check((MainForm.PythonFolders.Count = 2) and MainForm.Editor.Text.Modified,
        'cancel closing preserves the project and unsaved buffer');
    finally
      SavePrompt := OldPrompt;
      MainForm.Editor.Text.Modified := False;
    end;
    MenuPath('File|Close Folder').Click;
    Check((MainForm.PythonFolders.Count = 1) and not ContainsText(TreeText, 'Python: ' + ExtractFileName(App)) and
      ContainsText(TreeText, 'Python: ' + ExtractFileName(Other)), 'closing A keeps B');
    MainForm.OpenFile(Other + '\entry.py');
    RunMenu('Execute|Run');
    Check(Logged('solo'), 'B remains executable after closing A');
    Check(MainForm.Language.SessionFor(Other + '\entry.py') = Py2, 'B retains its language session');
    MainForm.OpenPythonFolder(App);
    Check(SameFileName(MainForm.PythonFolder.Entry, App + '\sub\tool.py'), 'reopening A retains its entry');
    Cpp := Base + '\native project';
    ForceDirectories(Cpp);
    TFile.WriteAllText(Cpp + '\cpp.dev', '[Project]'#13#10'FileName=cpp.dev'#13#10'Name=Cpp'#13#10'UnitCount=1'#13#10 +
      'Type=1'#13#10'IsCpp=1'#13#10'[Unit1]'#13#10'FileName=main.cpp'#13#10);
    TFile.WriteAllText(Cpp + '\main.cpp', 'int main() { return 0; }'#10);
    MainForm.OpenFile(Cpp + '\cpp.dev');
    Check(Assigned(MainForm.Project) and (MainForm.PythonFolders.Count = 2), 'C++ project opens alongside both Python folders');
    WatchFiles := TStringList.Create;
    OpenFiles := TStringList.Create;
    try
      MainForm.WorkspaceFiles(WatchFiles, OpenFiles);
      Check((WatchFiles.IndexOf(Cpp + '\main.cpp') >= 0) and
        (WatchFiles.IndexOf(Other + '\entry.py') >= 0) and
        (WatchFiles.IndexOf(App + '\sub\tool.py') >= 0), 'picker includes C++ and both Python roots');
    finally OpenFiles.Free; WatchFiles.Free end;
    RunMenu('Execute|Compile  Run');
    Check(Logged('Exit code 0'), 'C++ project compiles and runs alongside Python folders ' + MainForm.LogOutput.Lines.Text);
    MenuPath('File|Close All').Click;
    MainForm.ProjectView.Selected := nil;
    MenuPath('File|Close Folder').Click;
    Check(MainForm.PythonFolders.Count = 2, 'ambiguous close leaves both folders open');
    TreeNode := MainForm.ProjectView.Items.GetFirstNode;
    while (TreeNode <> nil) and (TreeNode.Text <> 'Python: ' + ExtractFileName(Other)) do TreeNode := TreeNode.GetNext;
    Check(TreeNode <> nil, 'B root is available for selection');
    MainForm.ProjectView.Selected := TreeNode;
    RunMenu('Execute|Run');
    Check(Logged('solo'), 'selected B runs without an active editor');
    MenuPath('File|Close Folder').Click;
    Check(MainForm.PythonFolders.Count = 1, 'selected B closes without an active editor');


  finally MainForm.Free; MainForm := nil end;
  Check(ServersGone, 'closing the IDE leaves no language server');
  // Reopen with settings intact.
  StartForm;
  try
    MainForm.OpenFile(App + '\' + PythonProjectFile);
    Check(SameFileName(MainForm.PythonFolder.Entry, App + '\sub\tool.py') and SameFileName(MainForm.Editor.FileName, App + '\sub\tool.py'),
      'reopen keeps the entry point');
    S.Load(ParamStr(3), App);
    Check(S.Args = 'first "second arg"', 'reopen keeps personal run arguments');
    Check(ChildCount('clangd.exe') = 0, 'reopening a Python folder starts no clangd');
    MenuPath('File|Close Folder').Click;
    Check((MainForm.PythonFolder.Root = '') and not ContainsText(TreeText, 'Python:'), 'close the folder');
  finally MainForm.Free; MainForm := nil end;
  Check(ServersGone, 'second close leaves no language server');
  // Notifications work without activation and update only the affected nodes.
  RootA := Base + '\watch A é';
  RootB := Base + '\watch B é';
  ForceDirectories(RootA);
  ForceDirectories(RootB);
  TFile.WriteAllText(RootA + '\a.py', 'pass');
  StartForm;
  try
    MainForm.OpenPythonFolder(RootA);
    MainForm.OpenPythonFolder(RootB);
    TreeNode := MainForm.ProjectView.Items.GetFirstNode;
    while (TreeNode <> nil) and (TreeNode.Text <> 'Python: ' + ExtractFileName(RootA)) do TreeNode := TreeNode.GetNext;
    Check(TreeNode <> nil, 'watch root A is present');
    ActiveNode := TreeNode;
    ActiveNode.Expand(False);
    MainForm.ProjectView.Selected := ActiveNode;
    TFile.WriteAllText(RootB + '\created.py', 'pass');
    Check(WaitTree('created.py', ''), 'background watch adds a file while focused');
    Check((MainForm.ProjectView.Selected = ActiveNode) and ActiveNode.Expanded,
      'refresh preserves selection and expanded nodes');
    RenameFile(RootB + '\created.py', RootB + '\renamed.py');
    Check(WaitTree('renamed.py', 'created.py'), 'background watch detects rename');
    DeleteFile(RootB + '\renamed.py');
    Check(WaitTree('', 'renamed.py'), 'background watch detects deletion');
    for I := 1 to 40 do TFile.WriteAllText(RootB + '\burst' + IntToStr(I) + '.py', 'pass');
    Check(WaitTree('burst40.py', ''), 'rapid file creation is coalesced');
    ForceDirectories(RootB + '\.venv\Scripts');
    TFile.WriteAllText(RootB + '\.venv\Scripts\excluded.py', 'pass');
    TFile.WriteAllText(RootB + '\visible.py', 'pass');
    Check(WaitTree('visible.py', 'excluded.py'), 'watch respects environment exclusions');
    Check(RenameFile(RootA, RootA + '.moved'), 'rename watched root');
    Deadline := GetTickCount64 + 15000;
    while (TPythonFolder(MainForm.PythonFolders[0]).WatchProblem = '') and (Deadline > GetTickCount64) do Pump;
    Check(TPythonFolder(MainForm.PythonFolders[0]).WatchProblem <> '', 'missing root is reported');
    Check(RenameFile(RootA + '.moved', RootA), 'restore watched root');
    Deadline := GetTickCount64 + 15000;
    while (TPythonFolder(MainForm.PythonFolders[0]).WatchProblem <> '') and (Deadline > GetTickCount64) do Pump;
    Check(TPythonFolder(MainForm.PythonFolders[0]).WatchProblem = '', 'watch recovers after root returns');
    MainForm.ProjectView.Selected := ActiveNode;
    MenuPath('File|Close Folder').Click;
    Check(WaitWatches(1), 'closing one project releases its watcher');
  finally MainForm.Free; MainForm := nil end;
  Check(WaitWatches(0), 'IDE shutdown releases all watchers');
  RootA := Base + '\locked directory';
  ForceDirectories(RootA);
  TFile.WriteAllText(RootA + '\locked.py', 'pass');
  LockHandle := CreateFile(PChar(RootA), FILE_LIST_DIRECTORY, 0, nil, OPEN_EXISTING,
    FILE_FLAG_BACKUP_SEMANTICS, 0);
  Check(LockHandle <> INVALID_HANDLE_VALUE, 'hold a directory without sharing');
  WatchFiles := TStringList.Create;
  Watch := TPythonFolderWatch.Create(RootA);
  try
    Problem := '';
    Deadline := GetTickCount64 + 12000;
    while (Problem = '') and (Deadline > GetTickCount64) do begin
      Watch.Take(WatchFiles, Problem);
      Pump;
    end;
    Check(Problem <> '', 'inaccessible directory is reported');
    CloseHandle(LockHandle);
    LockHandle := 0;
    Deadline := GetTickCount64 + 15000;
    repeat
      if Watch.Take(WatchFiles, Problem) and (Problem = '') then Break;
      Pump;
    until Deadline < GetTickCount64;
    Check((Problem = '') and (WatchFiles.IndexOf('locked.py') >= 0), 'watch recovers when access returns');
  finally
    if LockHandle <> 0 then CloseHandle(LockHandle);
    Watch.Stop;
    WatchFiles.Free;
  end;
  Check(WaitWatches(0), 'inaccessible directory watcher releases');


  // A moved project never inherits another root's interpreter or settings by name.
  OldRoot := Base + '\old location\same name é';
  NewRoot := Base + '\new location\same name é';
  ForceDirectories(OldRoot + '\src');
  ForceDirectories(ExtractFileDir(NewRoot));
  TFile.WriteAllText(OldRoot + '\main.py', 'import sys'#10'print("relocated", sys.argv[1:])'#10);
  TFile.WriteAllText(OldRoot + '\' + PythonProjectFile,
    '{ "python": { "entry": "main.py", "interpreter": ".venv/Scripts/python.exe" } }');
  ForceDirectories(OldRoot + '\.venv\Scripts');
  TFile.WriteAllBytes(OldRoot + '\.venv\Scripts\python.exe',
    TFile.ReadAllBytes(App + '\.venv\Scripts\python.exe'));
  S.Load(ParamStr(3), App);
  Trusted := S.Executable;
  TFile.WriteAllText(OldRoot + '\.venv\pyvenv.cfg', 'home = ' + ExtractFileDir(Trusted));
  S.Load(ParamStr(3), OldRoot);
  S.Interpreter := Trusted;
  S.Args := 'moved argument';
  S.WorkDir := OldRoot + '\src';
  S.Save;
  OldFile := S.StateFile;
  Check(RenameFile(OldRoot, NewRoot), 'move project with relative environment');
  P.Load(NewRoot);
  Check(SameFileName(SuggestedPython(NewRoot, P.Hint), NewRoot + '\.venv\Scripts\python.exe'),
    'discover moved local environment without running it');
  Check(ReadPreviousPythonRunSettings(ParamStr(3), OldFile, NewRoot, RootA, Args, WorkDir, Problem) and
    SameFileName(RootA, OldRoot) and (Args = 'moved argument') and (WorkDir = 'src'),
    'explicit previous settings can rebase project-relative work directory');
  Check(not ReadPreviousPythonRunSettings(ParamStr(3), OldFile, OldRoot, RootA, Args, WorkDir, Problem),
    'reject importing settings into the same root');
  StartForm;
  try
    MainForm.OpenPythonFolder(NewRoot);
    MainForm.LogOutput.Clear;
    Check(DriveRun('', True) and not FileExists(NewRoot + '\.venv\Scripts\ran.txt'),
      'cancelling discovery does not execute the project interpreter');
    S.Load(ParamStr(3), NewRoot);
    Check(S.Interpreter = '', 'cancellation leaves new root unconfigured');
    Check(DriveRun(Trusted, False), 'explicitly select a trusted interpreter for moved project');
    WaitRun;
    Check(Logged('relocated []') and not FileExists(NewRoot + '\.venv\Scripts\ran.txt'),
      'run uses only the confirmed interpreter');
    S.Load(ParamStr(3), NewRoot);
    Check(SameFileName(S.Interpreter, Trusted), 'confirmed interpreter is stored for the new root');
    Check(ReadPreviousPythonRunSettings(ParamStr(3), OldFile, NewRoot, RootA, Args, WorkDir, Problem),
      'read explicitly chosen previous settings');
    S.Args := Args;
    S.WorkDir := WorkDir;
    S.Save;
    Check(SameFileName(PythonWorkDir(S), NewRoot + '\src'), 'imported working directory follows the move');
    S.Load(ParamStr(3), OldRoot);
    Check(S.WorkDir = OldRoot + '\src', 'old settings remain unchanged');
    DeleteFile(NewRoot + '\.venv\Scripts\python.exe');
    Check(SuggestedPython(NewRoot, P.Hint) = '', 'missing moved environment is not a usable suggestion');
    TFile.WriteAllText(NewRoot + '\' + PythonProjectFile,
      '{ "python": { "interpreter": "../outside.exe" } }');
    P.Load(NewRoot);
    Check((P.Hint = '') and (P.Problem <> ''), 'reject escaping interpreter hint');
    TFile.WriteAllText(NewRoot + '\' + PythonProjectFile,
      '{ "python": { "interpreter": { "path": "evil.exe" } } }');
    P.Load(NewRoot);
    Check((P.Hint = '') and (P.Problem <> ''), 'reject non-string interpreter hint');
    ForceDirectories(NewRoot + '\.venv\Scripts');
    TFile.WriteAllBytes(NewRoot + '\.venv\Scripts\python.exe',
      TFile.ReadAllBytes(App + '\.venv\Scripts\python.exe'));
    TFile.WriteAllText(NewRoot + '\.venv\pyvenv.cfg', 'home = ' + NewRoot + '\missing base');
    Check(SuggestedPython(NewRoot, '') = '', 'reject a moved environment with a missing base');

  finally MainForm.Free; MainForm := nil end;
  Check(WaitWatches(0) and ServersGone, 'relocation test leaves no watchers or servers');
  // An existing C/C++ project never needs Node or Pyright.
  App := Base + '\cpp only';
  ForceDirectories(App);
  TFile.WriteAllText(App + '\cpp.dev', '[Project]'#13#10'FileName=cpp.dev'#13#10'Name=Cpp'#13#10'UnitCount=1'#13#10 +
    'Type=1'#13#10'IsCpp=1'#13#10'[Unit1]'#13#10'FileName=main.cpp'#13#10);
  TFile.WriteAllText(App + '\main.cpp', 'int main() { return 0; }'#10);
  StartForm;
  try
    MainForm.OpenFile(App + '\cpp.dev');
    Deadline := GetTickCount64 + 15000;
    while (Deadline > GetTickCount64) and (ChildCount('clangd.exe') = 0) do Pump;
    Check(Assigned(MainForm.Project) and (ChildCount('clangd.exe') = 1) and (ChildCount('node.exe') = 0),
      'a C/C++ project starts clangd and never Node');
  finally MainForm.Free; MainForm := nil end;
end;

type
  // Drives Tools > Python Interpreter on a timer: choose the base interpreter, Create .venv,
  // confirm, wait for the background creation while counting timer ticks, Use interpreter.
  TInterpreterDriver = class
    Timer: TTimer;
    Step, BusyTicks: Integer;
    Base, Seen: String;
    procedure Tick(Sender: TObject);
  end;

function FindForm(const Caption: String): TCustomForm;
var I: Integer;
begin
  for I := 0 to Screen.CustomFormCount - 1 do
    if Screen.CustomForms[I].Visible and (Screen.CustomForms[I].Caption = Caption) then Exit(Screen.CustomForms[I]);
  Result := nil;
end;

function FindButton(F: TCustomForm; const Caption: String): TButton;
var I: Integer;
begin
  for I := 0 to F.ComponentCount - 1 do
    if (F.Components[I] is TButton) and (TButton(F.Components[I]).Caption = Caption) then Exit(TButton(F.Components[I]));
  raise Exception.Create('No button ' + Caption);
end;

function InfoText(F: TCustomForm): String;
var I: Integer;
begin
  Result := '';
  for I := 0 to F.ComponentCount - 1 do
    if (F.Components[I] is TLabel) and (TLabel(F.Components[I]).Top = 100) then Exit(TLabel(F.Components[I]).Caption);
end;

procedure TInterpreterDriver.Tick(Sender: TObject);
var F: TCustomForm; I: Integer;
begin
  F := FindForm('Python Interpreter');
  case Step of
    0: if Assigned(F) then begin
      for I := 0 to F.ComponentCount - 1 do
        if F.Components[I] is TComboBox then TComboBox(F.Components[I]).Text := Base;
      Step := 1;
      FindButton(F, 'Create .venv...').Click; // returns after creation
    end;
    // The confirmation uses LclPrompt's themed form (UseFormPrompts, as in the dark style).
    1: if Assigned(Screen.ActiveCustomForm) and (Screen.ActiveCustomForm <> F) and
          (Screen.ActiveCustomForm <> MainForm) then begin
      Step := 2;
      Screen.ActiveCustomForm.ModalResult := mrYes;
    end;
    2: if Assigned(F) then begin
      if InfoText(F) <> Seen then WriteLn('driver: ', InfoText(F));
      Seen := InfoText(F);
      if StartsStr('Creating .venv', Seen) or StartsStr('Checking ', Seen) then Inc(BusyTicks)
      else if StartsStr('Python 3.', Seen) then begin
        Step := 3;
        FindButton(F, 'Use interpreter').Click;
      end else if (Seen <> '') and not StartsStr('Select a trusted', Seen) then begin Step := 9; F.ModalResult := mrCancel end;
    end;
    // M3.P: Check version of a hung interpreter on a worker, then cancel the dialog.
    10: if Assigned(F) then begin
      for I := 0 to F.ComponentCount - 1 do
        if F.Components[I] is TComboBox then TComboBox(F.Components[I]).Text := Base;
      Step := 11;
      FindButton(F, 'Check version').Click; // returns after the worker
      Seen := InfoText(F);
      Step := 12;
      F.ModalResult := mrCancel;
    end;
    11: if Assigned(F) and StartsStr('Checking ', InfoText(F)) then Inc(BusyTicks);
  end;
end;

function FindTestPython: String;
var Items: TStringList; Candidate: String;
begin
  Result := '';
  Items := TStringList.Create;
  try
    PythonInterpreters('',Items);
    for Candidate in Items do
      if UsableInterpreter(Candidate) then
        try
          PythonVersion(Candidate);
          Exit(Candidate);
        except on E: Exception do Continue end;
  finally Items.Free end;
  raise Exception.Create('No working Python 3 interpreter discovered.');
end;

procedure PythonUsability;
var Root, Py, Cpp, Node, Script, ToolDir, Renamed: String; S: TPythonSettings; E: TEditor;
  Deadline: QWord; Timer: UINT_PTR; Session, Clang: TLspSession; Driver: TInterpreterDriver;
  function WaitState(const Path: String; State: TLspState; Ms: Integer): Boolean;
  begin
    Deadline := GetTickCount64 + QWord(Ms);
    while (Deadline > GetTickCount64) and not (Assigned(MainForm.Language.SessionFor(Path)) and
      (MainForm.Language.SessionFor(Path).State = State)) do Pump;
    Result := Assigned(MainForm.Language.SessionFor(Path)) and (MainForm.Language.SessionFor(Path).State = State);
  end;
  procedure SaveAs(Ed: TEditor; const Target: String);
  begin
    MainForm.OpenFile(Ed.FileName);
    DialogSeen := False;
    DialogFile := Target;
    Timer := SetTimer(0, 0, 300, @CancelDialogs);
    try MenuPath('File|Save As').Click finally KillTimer(0, Timer) end;
    DialogFile := '';
  end;
begin
  if (ParamStr(2) <> '-c') or (ParamStr(3) = '') then raise Exception.Create('Pass -c and an isolated test config folder');
  ToolDir := IncludeTrailingPathDelimiter(GetEnvironmentVariable('LAPIS_TEST_PYTHON_TOOLS'));
  Node := ToolDir + 'node.exe';
  Script := ToolDir + 'package\langserver.index.js';
  if not FileExists(Script) or not FileExists(Node) then raise Exception.Create('Set LAPIS_TEST_PYTHON_TOOLS to the staged kit');
  Root := ExpandFileName(ParamStr(3)) + '\usability root';
  ForceDirectories(Root);
  TFile.WriteAllText(Root + '\pyproject.toml', '');
  Py := Root + '\script one.py';
  Cpp := Root + '\native one.cpp';
  TFile.WriteAllText(Py, 'value: int = 1'#10'print(value)'#10);
  TFile.WriteAllText(Cpp, 'int main() { return 0; }'#10);
  // Dark style: prompts use LclPrompt's themed form, which the dialog driver can answer.
  TFile.WriteAllText(ExpandFileName(ParamStr(3)) + '\devcpp.ini', '[Options]'#13#10'CaptureOutput=1'#13#10'Style=10'#13#10);
  Application.CreateForm(TMainForm, MainForm);
  try
    MainForm.Show;
    MainForm.Language.ConfigurePython(True, Node, Script);
    // Commands follow the active language.
    MainForm.OpenFile(Py);
    Check(not MenuPath('Execute|Compile').Enabled and MenuPath('Execute|Run').Enabled and
      MenuPath('Debug|Start Debugging').Enabled and not MenuPath('Format|Format Current File').Enabled and
      MenuPath('Execute|Run Current Python File').Enabled, 'Python editor: native debug enabled, compiler and formatter disabled');
    MainForm.OpenFile(Cpp);
    Check(MenuPath('Execute|Compile').Enabled and MenuPath('Debug|Start Debugging').Enabled and
      not MenuPath('Execute|Run Current Python File').Enabled and not MenuPath('Execute|Set Python Entry Point').Enabled,
      'C++ editor: compiler commands enabled, Python commands disabled');
    Check(WaitState(Cpp, csReady, 15000), 'clangd ready for the C++ file');
    Clang := MainForm.Language.SessionFor(Cpp);
    Check(WaitState(Py, csReady, 20000), 'Pyright ready for the Python file');
    // Save As across languages rebinds the document and restyles the editor.
    E := MainForm.FindEditor(Py);
    Renamed := Root + '\script one.cpp';
    SaveAs(E, Renamed);
    Check(DialogSeen and SameFileName(E.FileName, Renamed) and not E.IsPython and
      (MainForm.Language.SessionFor(Renamed) is TClangd) and not MenuPath('Execute|Run Current Python File').Enabled,
      'Save As .cpp switches a Python buffer to C++ and clangd');
    Check(MainForm.Language.SessionFor(Py) = nil, 'the old Python document is closed');
    E.Text.Lines.Text := 'print("back to python")';
    Py := Root + '\script two.py';
    SaveAs(E, Py);
    Check(SameFileName(E.FileName, Py) and E.IsPython and (MainForm.Language.SessionFor(Py) is TPyright) and
      (E.Text.TabWidth = 4) and MenuPath('Execute|Run Current Python File').Enabled, 'Save As .py switches back to Python and Pyright');
    MainForm.LogOutput.Clear;
    MenuPath('Execute|Run').Click;
    Deadline := GetTickCount64 + 15000;
    while (Deadline > GetTickCount64) and ((MainForm.LogOutput.Lines.IndexOf('back to python') < 0) or
      (MainForm.LogOutput.Lines.IndexOf('Exit code 0') < 0)) do Pump;
    Check((MainForm.LogOutput.Lines.IndexOf('back to python') >= 0) and
      (MainForm.LogOutput.Lines.IndexOf('Exit code 0') >= 0), 'the renamed file runs as Python and exits');
    // A broken environment explains itself before anything starts.
    ForceDirectories(Root + '\broken env\Scripts');
    TFile.WriteAllBytes(Root + '\broken env\Scripts\python.exe', TFile.ReadAllBytes(FakePython(Root + '\stand-in')));
    S.Load(ParamStr(3), Root);
    S.Interpreter := Root + '\broken env\Scripts\python.exe';
    S.Save;
    MainForm.LogOutput.Clear;
    MenuPath('Execute|Run').Click;
    Pump;
    Check(ContainsText(MainForm.Statusbar.SimpleText, 'broken') and ContainsText(MainForm.Statusbar.SimpleText, 'Tools > Python Interpreter') and
      not FileExists(Root + '\broken env\Scripts\ran.txt'), 'broken environment reported, nothing started ' + MainForm.Statusbar.SimpleText);
    MainForm.Language.PythonChanged(Root);
    Check(WaitState(Py, csReady, 20000) and ContainsText(MainForm.LanguageStatus.Caption, 'invalid environment'),
      'Pyright status names the invalid environment ' + MainForm.LanguageStatus.Caption);
    S.Interpreter := '';
    S.Save;
    // A Pyright that dies at start: bounded retries, a clear status, C++ and editing unaffected.
    TFile.WriteAllText(Root + '\broken server.js', 'process.exit(3)'#10);
    MainForm.Language.ConfigurePython(True, Node, Root + '\broken server.js');
    MainForm.OpenFile(Py);
    Deadline := GetTickCount64 + 30000;
    while (Deadline > GetTickCount64) and not ContainsText(MainForm.LanguageStatus.Caption, 'retries exhausted') do Pump;
    Check(MainForm.Language.SessionFor(Py).State = csStopped, 'failing server stops after its retries');
    Check(ContainsText(MainForm.LanguageStatus.Caption, 'Pyright') and ContainsText(MainForm.LanguageStatus.Caption, 'reconfigure'),
      'failure status ' + MainForm.LanguageStatus.Caption);
    TypeText(MainForm.Editor, '# still editable');
    Check(MainForm.Editor.Text.Modified and (Clang.State = csReady) and (MainForm.Language.SessionFor(Cpp) = Clang),
      'editing and clangd unaffected by the Pyright failure');
    MainForm.Editor.Text.Undo;
    MainForm.Editor.Text.Modified := False;
    MainForm.Language.ConfigurePython(True, Node, Script);
    // The interpreter dialog end to end: create .venv in the background, then use it.
    S.Load(ParamStr(3), Root);
    Driver := TInterpreterDriver.Create;
    try
      Driver.Base := FindTestPython;
      Driver.Timer := TTimer.Create(nil);
      Driver.Timer.Interval := 50;
      Driver.Timer.OnTimer := Driver.Tick;
      MenuPath('Tools|Python Interpreter').Click;
      Driver.Timer.Free;
      S.Load(ParamStr(3), Root);
      Check((Driver.Step = 3) and SameFileName(S.Interpreter, Root + '\.venv\Scripts\python.exe') and
        FileExists(Root + '\.venv\Scripts\pip.exe'), 'dialog creates .venv with pip and selects it ' + Driver.Seen);
      Check(Driver.BusyTicks >= 5, Format('dialog stays responsive during creation (%d timer ticks)', [Driver.BusyTicks]));
    finally Driver.Free end;
    // A hung interpreter: the check runs on a worker, the dialog keeps painting, the
    // 3 s limit reports a timeout and the selection is unchanged after Cancel.
    Driver := TInterpreterDriver.Create;
    try
      Driver.Base := FakePython(Root + '\hung python');
      TFile.WriteAllText(Root + '\hung python\hang.txt', '');
      Driver.Step := 10;
      Driver.Timer := TTimer.Create(nil);
      Driver.Timer.Interval := 50;
      Driver.Timer.OnTimer := Driver.Tick;
      Deadline := GetTickCount64;
      MenuPath('Tools|Python Interpreter').Click;
      Driver.Timer.Free;
      S.Load(ParamStr(3), Root);
      Check((Driver.Step = 12) and ContainsText(Driver.Seen, 'timed out after 3 s') and
        SameFileName(S.Interpreter, Root + '\.venv\Scripts\python.exe'), 'hung interpreter check times out, selection kept ' + Driver.Seen);
      Check(Driver.BusyTicks >= 20, Format('dialog stays responsive during the version check (%d timer ticks in %d ms)',
        [Driver.BusyTicks, GetTickCount64 - Deadline]));
    finally Driver.Free end;
    Session := MainForm.Language.SessionFor(Py);
    Check((Session is TPyright) and SameFileName(TPyright(Session).Interpreter, Root + '\.venv\Scripts\python.exe'),
      'Pyright restarted with the new environment');
  finally MainForm.Free; MainForm := nil end;
end;

procedure TestPythonEnvironment(Live: Boolean);
var A, B: TPythonSettings; Root, Config, Base, Venv, Version, Output, Fake: String;
  Items: TStringList; Rejected: Boolean; Job: TEnvironmentJob;
begin
  Root := ExtractFilePath(ParamStr(0)) + 'Python workspace ' + IntToHex(GetTickCount64,16);
  Config := Root + '\config';
  ForceDirectories(Root + '\src');
  TFile.WriteAllText(Root + '\pyproject.toml', '');
  A.Load(Config, PythonRoot(Root + '\src\example.py'));
  Check(SameFileName(A.Root, Root), 'Python marker locates workspace from subfolder');
  Base := A.Executable;
  A.Interpreter := Root + '\missing python.exe';
  A.Save;
  B.Load(Config, Root + '\');
  Check(B.Executable = A.Interpreter, 'remember removed interpreter without silent fallback');
  Rejected := False;
  try PythonVersion(B.Executable) except on E: Exception do Rejected := Pos('missing', E.Message)>0 end;
  Check(Rejected, 'missing interpreter guidance');
  B.Load(Config, Root + '\src');
  Check(B.Interpreter = '', 'different root does not inherit selection');
  Check((CreateEnvironment(Base, Root, False) = '') and not DirectoryExists(Root + '\.venv'), 'decline venv creation');
  if not Live then Exit;
  Version := PythonVersion(Base);
  Check(StartsStr('Python 3.', Version), 'installed interpreter ' + Version);
  Venv := CreateEnvironment(Base, Root, True);
  Check((Version = PythonVersion(Venv)) and FileExists(Root + '\.venv\pyvenv.cfg'), 'real virtual environment in path with spaces');
  Check(RunCommand(Venv, ['-I', '-m', 'pip', '--version'], Output, [poNoConsole]) and StartsStr('pip ', Output),
    'new environment includes pip ' + Trim(Output));
  // A failed creation removes only the folder it made itself.
  Fake := FakePython(Root + '\fake base');
  Rejected := False;
  try CreateEnvironment(Fake, Root + '\src', True)
  except on E: Exception do Rejected := ContainsText(E.Message, 'partial folder was removed') and ContainsText(E.Message, 'exit 3') end;
  Check(Rejected and not DirectoryExists(Root + '\src\.venv') and FileExists(Root + '\fake base\ran.txt'),
    'failed creation cleans up its own folder and reports why');
  ForceDirectories(Root + '\src\.venv');
  TFile.WriteAllText(Root + '\src\.venv\keep.txt', 'mine');
  Rejected := False;
  try CreateEnvironment(Fake, Root + '\src', True) except on E: Exception do Rejected := True end;
  Check(Rejected and (TFile.ReadAllText(Root + '\src\.venv\keep.txt') = 'mine'), 'existing folder untouched on refusal');
  Job := TEnvironmentJob.Create(Fake, Root + '\fake base');
  try
    while not Job.Done do Pump;
    Job.WaitFor;
    Check((Job.Error <> '') and (Job.Created = '') and not DirectoryExists(Root + '\fake base\.venv'),
      'background creation reports failure ' + Job.Error);
  finally Job.Free end;
  Items := TStringList.Create;
  try
    PythonInterpreters(Root, Items);
    Check((Items.IndexOf(Base) >= 0) and (Items.IndexOf(Venv) >= 0), 'system and project interpreters discovered');
  finally Items.Free end;
  A.Interpreter := Venv;
  A.Save;
  B.Load(Config, Root);
  Check(B.Executable = Venv, 'project interpreter persisted');
  Rejected := False;
  try CreateEnvironment(Base, Root, True) except on E: Exception do Rejected := True end;
  Check(Rejected, 'never overwrite a virtual environment');
  if not RenameFile(Root + '\.venv\pyvenv.cfg', Root + '\.venv\broken.cfg') then RaiseLastOSError;
  Rejected := False;
  try PythonVersion(Venv) except on E: Exception do Rejected := Pos('Invalid environment',E.Message)>0 end;
  Check(Rejected, 'invalid virtual environment reported');
end;

type
  TSpiderCanvasAccess = class(TSpiderCanvas);

function AwaitSpiderView(Pane: TSpiderPane; const Scope, Search: String): Boolean;
var Deadline: QWord;
begin
  Deadline := GetTickCount64 + 8000;
  repeat
    Application.ProcessMessages;
    if (Pane.Scene <> nil) and not Pane.Scene.Preview and (Pane.Scene.View.Scope = Scope) and
       (Pane.Scene.View.Search = Search) then Exit(True);
    Sleep(1);
  until GetTickCount64 >= Deadline;
  Result := False;
end;

function SpiderNode(Pane: TSpiderPane; const Key: String): Integer;
begin
  if Pane.Scene <> nil then
    for Result := 0 to High(Pane.Scene.Nodes) do
      if Pane.Scene.Nodes[Result].Key = Key then Exit;
  Result := -1;
end;

function SpiderButton(Pane: TSpiderPane; Tag: Integer): TButton;
var I: Integer;
begin
  for I := 0 to Pane.ComponentCount-1 do
    if (Pane.Components[I] is TButton) and (Pane.Components[I].Tag = Tag) then
      Exit(TButton(Pane.Components[I]));
  raise Exception.CreateFmt('Spiderweb button %d not found', [Tag]);
end;

// Start with the second result selected by the native list. The fitted
// graph leaves a margin in which both ends of a click hit the background.
procedure TestSpiderBackground(Pane: TSpiderPane; Hits: TListView);
var C: TSpiderCanvasAccess; Key: Word; Box: TRect; Member: String;
    I: Integer; Inspector: TLabel;
begin
  C := TSpiderCanvasAccess(Pane.GraphCanvas);
  Member := Pane.Scene.Nodes[1].Key;
  Key := VK_HOME; C.KeyDown(Key, []);
  Check(C.Hit(3,3) = -1, 'fitted canvas has empty space for the click');
  C.MouseDown(mbLeft,[],3,3);
  Check(Pane.SelectionKey = Member, 'background press keeps the selection until release');
  C.MouseUp(mbLeft,[],3,3);
  Inspector := nil;
  for I := 0 to Pane.ComponentCount-1 do
    if (Pane.Components[I] is TLabel) and
       (TLabel(Pane.Components[I]).Caption = 'Select a file or group to inspect its membership.') then
      Inspector := TLabel(Pane.Components[I]);
  Check((Pane.SelectionKey = '') and (Hits.ItemIndex = -1) and (Inspector <> nil) and
    (Inspector.Hint = Inspector.Caption) and (Pos('Nothing selected', C.Caption) > 0) and
    not SpiderButton(Pane,2).Enabled and not SpiderButton(Pane,4).Enabled,
    'empty click clears the result, inspector, accessible selection and actions');

  Pane.SelectIndex(1,False);
  Key := VK_SPACE; C.KeyDown(Key, []);
  Box := C.NodeBox(0);
  C.MouseDown(mbLeft,[],3,3);
  C.MouseMove([ssLeft],15,11);
  Check((C.NodeBox(0).Left = Box.Left+12) and (C.NodeBox(0).Top = Box.Top+8),
    'background drag moves the camera by the full pointer offset');
  C.MouseMove([ssLeft],3,3);
  C.MouseUp(mbLeft,[],3,3);
  Check((C.SelectedEdge = 1) and (Pane.SelectionKey = Member),
    'panning back to the press point preserves the edge and member');
  C.MouseDown(mbLeft,[],3,3);
  C.MouseUp(mbLeft,[],15,11);
  Check(C.SelectedEdge = 1, 'distant release without an intermediate move is not a click');
  C.MouseDown(mbLeft,[],3,3);
  C.MouseMove([ssLeft],4,4);
  C.MouseUp(mbLeft,[],4,4);
  Check((C.SelectedEdge = -1) and (Pane.SelectionKey = '') and
    (C.NodeBox(0).Left = Box.Left) and (C.NodeBox(0).Top = Box.Top),
    'a click with slight jitter clears the edge without nudging the camera');
end;

// Arrow keys follow the tree, and a search result outside the current scope
// can be shown in its containing group and undone with Back.
procedure TestSpiderNavigation(Pane: TSpiderPane; const ActiveSource: String);
var Canvas: TSpiderCanvasAccess; Key: Word; I, J, Loose, Dev: Integer; OK: Boolean;
    Hits: TListView; Explore: TButton; LooseKey, HitKey, Container, DevKey: String;

  function AwaitLocated(const Scope: String): Boolean;
  var Deadline: QWord; Index: Integer;
  begin
    Deadline := GetTickCount64 + 8000;
    repeat
      Application.ProcessMessages;
      Index := SpiderNode(Pane, Pane.SelectionKey);
      if (Pane.Scene <> nil) and not Pane.Scene.Preview and (Pane.Scene.View.Scope = Scope) and
         (Index >= 0) and (Pane.Scene.Nodes[Index].Path = ActiveSource) then Exit(True);
      Sleep(1);
    until GetTickCount64 >= Deadline;
    Result := False;
  end;

  procedure Press(Value: Word);
  begin
    Key := Value;
    Canvas.KeyDown(Key, []);
  end;

begin
  Canvas := TSpiderCanvasAccess(Pane.GraphCanvas);
  Press(VK_ESCAPE);
  Press(VK_DOWN);
  OK := Pane.SelectionKey = Pane.Scene.Nodes[0].Key;
  Press(VK_RIGHT);
  I := SpiderNode(Pane, Pane.SelectionKey);
  OK := OK and (I > 0) and (Pane.Scene.Nodes[I].Parent = 0);
  Press(VK_DOWN);
  J := SpiderNode(Pane, Pane.SelectionKey);
  OK := OK and (J = I+1) and (Pane.Scene.Nodes[J].Parent = 0);
  Press(VK_UP);
  OK := OK and (SpiderNode(Pane, Pane.SelectionKey) = I);
  Press(VK_LEFT);
  OK := OK and (Pane.SelectionKey = Pane.Scene.Nodes[0].Key);
  Check(OK, 'canvas arrow keys move between a group, its first member and sibling members');

  Loose := -1;
  for I := 0 to High(Pane.Scene.Nodes) do
    if Pane.Scene.Nodes[I].Kind = 'Open documents' then Loose := I;
  if Loose < 0 then raise Exception.Create('Open documents root not projected');
  LooseKey := Pane.Scene.Nodes[Loose].Key;
  Hits := TListView(Pane.FindComponent('SpiderwebResults'));
  Hits.SetFocus;
  SendMessage(Hits.Handle, WM_KEYDOWN, VK_HOME, 1);
  SendMessage(Hits.Handle, WM_KEYDOWN, VK_DOWN, 1);
  Hits.Update;
  Check(Hits.Focused and (Hits.ItemIndex = 1) and (Pane.SelectionKey = Pane.Scene.Nodes[1].Key)
    and (Hits.AccessibleName <> '') and (Hits.Columns[0].Width > 0),
    'native result list Home and Down select the second visible named result');
  TestSpiderBackground(Pane, Hits);
  Explore := SpiderButton(Pane, 2);
  Hits.ItemIndex := Loose;
  Hits.OnSelectItem(Hits, Hits.Items[Hits.ItemIndex], True);
  Explore.Click;
  OK := AwaitSpiderView(Pane, LooseKey, '');
  TEdit(Pane.FindComponent('SpiderwebSearch')).Text := 'util.c';
  OK := OK and AwaitSpiderView(Pane, LooseKey, 'util.c') and (Length(Pane.Scene.Hits) = 1) and
    (SpiderNode(Pane, Pane.Scene.Hits[0].Key) < 0);
  HitKey := '';
  Container := '';
  if OK then begin
    HitKey := Pane.Scene.Hits[0].Key;
    Container := Pane.Scene.Hits[0].Container;
    Hits.ItemIndex := 0;
    Hits.OnSelectItem(Hits, Hits.Items[Hits.ItemIndex], True);
    OK := (Pane.SelectionKey = HitKey) and Explore.Enabled and (Explore.Caption = 'Show in group');
  end;
  if OK then begin
    Explore.Click;
    OK := AwaitSpiderView(Pane, Container, 'util.c') and (Pane.SelectionKey = HitKey) and
      (SpiderNode(Pane, HitKey) > 0) and (Pane.Scene.Nodes[SpiderNode(Pane, HitKey)].Container = Container);
  end;
  Check(OK, 'a search result outside the scope is shown and selected in its containing group');
  SpiderButton(Pane, 6).Click;
  Check(AwaitSpiderView(Pane, LooseKey, 'util.c'), 'Back returns from the containing group to the previous scope');
  TEdit(Pane.FindComponent('SpiderwebSearch')).Text := '';
  SpiderButton(Pane, 3).Click;
  Check(AwaitSpiderView(Pane, '', ''), 'Workspace and an empty search restore the full projection');

  // View > Show File in Spiderweb selects the active source, here an untitled
  // buffer, in place or in its containing group.
  Press(VK_ESCAPE);
  MenuPath('View|Show File in Spiderweb').Click;
  Check(AwaitLocated(''), 'Show File in Spiderweb selects the active buffer in the workspace projection');
  Dev := -1;
  for I := 0 to High(Pane.Scene.Nodes) do
    if Pane.Scene.Nodes[I].Kind = '.dev project' then Dev := I;
  if Dev < 0 then raise Exception.Create('Project root not projected');
  DevKey := Pane.Scene.Nodes[Dev].Key;
  Hits.ItemIndex := Dev;
  Hits.OnSelectItem(Hits, Hits.Items[Hits.ItemIndex], True);
  Explore.Click;
  OK := AwaitSpiderView(Pane, DevKey, '') and (SpiderNode(Pane, LooseKey) < 0);
  MenuPath('View|Show File in Spiderweb').Click;
  Check(OK and AwaitLocated(LooseKey),
    'Show File in Spiderweb moves from another root to the buffer''s containing group');
  SpiderButton(Pane, 6).Click;
  Check(AwaitSpiderView(Pane, DevKey, ''), 'Back returns from a located file to the previous scope');
  SpiderButton(Pane, 3).Click;
  Check(AwaitSpiderView(Pane, '', ''), 'Workspace restores the full projection after locating');
end;

// Blocks the pane worker at one checkpoint of the first build after Base, and
// counts what that blocked epoch later reaches. Worker thread calls Observe.
type
  TPaneGate = class
    Arrived, Resume: TEvent;
    Stage: TSpiderCheckpoint;
    Base, Fired, Ready, Cancelled: LongInt;
    constructor Create;
    destructor Destroy; override;
    procedure Arm(AStage: TSpiderCheckpoint; ABase: LongInt);
    procedure Observe(AtStage: TSpiderCheckpoint; AtEpoch: LongInt);
  end;

constructor TPaneGate.Create;
begin
  Arrived := TEvent.Create(nil, True, False, '');
  Resume := TEvent.Create(nil, True, True, '');
  Base := High(LongInt);
end;

destructor TPaneGate.Destroy;
begin
  Resume.Free;
  Arrived.Free;
  inherited Destroy;
end;

procedure TPaneGate.Arm(AStage: TSpiderCheckpoint; ABase: LongInt);
begin
  Stage := AStage;
  Arrived.ResetEvent;
  Resume.ResetEvent;
  InterlockedExchange(Fired, 0);
  InterlockedExchange(Ready, 0);
  InterlockedExchange(Cancelled, 0);
  InterlockedExchange(Base, ABase);
end;

procedure TPaneGate.Observe(AtStage: TSpiderCheckpoint; AtEpoch: LongInt);
var F: LongInt;
begin
  F := InterlockedCompareExchange(Fired, 0, 0);
  if (F <> 0) and (AtEpoch = F) then begin
    if AtStage = scReady then InterlockedIncrement(Ready);
    if AtStage = scCancelAcknowledged then InterlockedIncrement(Cancelled);
    Exit;
  end;
  if (F <> 0) or (AtStage <> Stage) or (AtEpoch <= InterlockedCompareExchange(Base, 0, 0)) then Exit;
  InterlockedExchange(Fired, AtEpoch);
  Arrived.SetEvent;
  if Resume.WaitFor(30000) <> wrSignaled then raise Exception.Create('Pane worker gate timed out');
end;

// Paths under the fixture become <F> and the untitled buffer's identity <U>,
// so the frozen lines do not depend on where the profile lives.
function NormalizedLines(Lines: TStrings; const Dir: String; Untitled: QWord): TStringList;
var I: Integer;
begin
  Result := TStringList.Create;
  for I := 0 to Lines.Count-1 do
    Result.Add(StringReplace(StringReplace(Lines[I], ExcludeTrailingPathDelimiter(Dir), '<F>',
      [rfReplaceAll, rfIgnoreCase]), 'untitled:' + IntToStr(Untitled), 'untitled:<U>', [rfReplaceAll]));
  Result.Sort;
end;

type
  TSpiderCounts = record
    Roots, Files, Unverified, Omitted: Integer;
  end;

// Runs the IDE's own capture adapter to completion and builds it the way the
// worker does, without the pane, so the frozen lines name what the IDE records.
function CaptureManifest(const Dir: String; Untitled: QWord; out Counts: TSpiderCounts): TStringList;
var Memory: TSpiderMemory; Input: TSpiderCapture; Cursor: TSpiderCursor; Model: TSpiderStructure;
    Lines: TStringList; View: TSpiderView; Scene: TSpiderScene; Steps: Integer;
begin
  Memory := TSpiderMemory.Create;
  Input := nil; Model := nil; Lines := nil; Scene := nil;
  try
    Input := TSpiderCapture.Create(Memory);
    Input.Epoch := 1;
    Cursor := Default(TSpiderCursor);
    Steps := 0;
    while not MainForm.CaptureSpiderStep(Input, Cursor) do begin
      Inc(Steps);
      if Steps > 100000 then raise Exception.Create('IDE capture did not finish');
    end;
    Model := TSpiderStructure.Create(Memory);
    if not Model.Build(Input, nil, nil) then raise Exception.Create('Cannot build the native capture');
    Lines := StructuralManifest(Model);
    Result := NormalizedLines(Lines, Dir, Untitled);
    View := Default(TSpiderView);
    View.Epoch := 1;
    Scene := Model.Project(View, nil);
    Counts.Roots := Scene.RootCount;
    Counts.Files := Scene.Files;
    Counts.Unverified := Scene.Unverified;
    Counts.Omitted := Scene.Omitted;
  finally
    Scene.Free; Lines.Free; Model.Free; Input.Free; Memory.Free;
  end;
end;

// The published scene's tree in the same line form: each placed node under
// its projected parent, by the grouping's origin or workspace membership.
function SceneManifest(Scene: TSpiderScene; const Origin, Dir: String; Untitled: QWord): TStringList;
  function Name(const V: TSpiderVisual): String;
  begin
    if V.Kind = 'File' then Result := V.Path
    else Result := V.Title + ' [' + V.Kind + ' @ ' + V.Path + ']';
    // Folders are per root, so equal titles under two roots stay distinct.
    if (V.Kind = 'Virtual folder') or (V.Kind = 'Physical folder') then
      Result := Result + ' in ' + Copy(V.Key, 1, Pos(#0, V.Key) - 1);
  end;
var I: Integer; Raw: TStringList; O: String;
begin
  Raw := TStringList.Create;
  try
    for I := 0 to High(Scene.Nodes) do
      if Scene.Nodes[I].Parent >= 0 then begin
        if Scene.Nodes[Scene.Nodes[I].Parent].Kind = 'Workspace' then O := 'Workspace membership'
        else O := Origin;
        Raw.Add(Name(Scene.Nodes[Scene.Nodes[I].Parent]) + ' -' + O + '-> ' + Name(Scene.Nodes[I]));
      end;
    Result := NormalizedLines(Raw, Dir, Untitled);
  finally Raw.Free end;
end;

function OriginLines(Lines: TStrings; const Origin: String): TStringList;
var I: Integer;
begin
  Result := TStringList.Create;
  for I := 0 to Lines.Count-1 do
    if (Pos(' -' + Origin + '-> ', Lines[I]) > 0) or (Pos(' -Workspace membership-> ', Lines[I]) > 0) then
      Result.Add(Lines[I]);
  Result.Sort;
end;

function SpiderGroupingBox(Pane: TSpiderPane): TComboBox;
var I: Integer;
begin
  for I := 0 to Pane.ComponentCount-1 do
    if Pane.Components[I] is TComboBox then Exit(TComboBox(Pane.Components[I]));
  raise Exception.Create('Spiderweb grouping box not found');
end;

function AwaitSettled(Pane: TSpiderPane; Grouping: TSpiderGrouping; const Search: String): Boolean;
var Deadline: QWord;
begin
  Deadline := GetTickCount64 + 15000;
  repeat
    Application.ProcessMessages;
    if (Pane.Scene <> nil) and not Pane.Scene.Preview and (Pane.Scene.View.Grouping = Grouping) and
       (Pane.Scene.View.Scope = '') and (Pane.Scene.View.Search = Search) then Exit(True);
    Sleep(1);
  until GetTickCount64 >= Deadline;
  Result := False;
end;

// Waits on a condition the IDE reaches by itself; the deadline only bounds a failure.
function AwaitPythonFiles(const Root: String; Count: Integer): Boolean;
var Deadline: QWord; I: Integer; P: TPythonFolder;
begin
  Deadline := GetTickCount64 + 15000;
  repeat
    for I := 0 to MainForm.PythonFolders.Count-1 do begin
      P := TPythonFolder(MainForm.PythonFolders[I]);
      if SameFileName(P.Project.Root, Root) and (P.Files.Count = Count) then Exit(True);
    end;
    Pump;
  until GetTickCount64 >= Deadline;
  Result := False;
end;

function SameLines(Got: TStrings; const Want: array of String): Boolean;
var I: Integer;
begin
  Result := Got.Count = Length(Want);
  if Result then
    for I := 0 to Got.Count-1 do Result := Result and (Got[I] = Want[I]);
end;

function SameList(A, B: TStrings): Boolean;
begin
  Result := A.Text = B.Text;
end;

procedure DumpLines(const Prefix: String; Lines: TStrings);
var I: Integer;
begin
  for I := 0 to Lines.Count-1 do WriteLn(Prefix, ' ', Lines[I]);
end;

// Source history, graph history, Ctrl+Tab and Git refreshes stay independent.
// Only real source page changes refresh Git; graph-only switches and graph
// history add no source location. Home is a named editor; Restore is the page
// to leave active.
procedure TestSpiderSourceHistory(Pane: TSpiderPane; const Dir: String; Home, Restore: TEditor);
var Host: TComponent; Tabs: TPageControl; Git: TTabSheet; I, Before, Opened, Control, Index: Integer;
    Util, Header: TEditor; Hits: TListView; Search: TEdit; Box: TComboBox; OK: Boolean;
    BackView, LastView: TSpiderView; Steps: String; GitDeadline: QWord;

  procedure Selector(const Name: String);
  begin
    TButton(Host.FindComponent(Name)).Click;
  end;

  function Status: String;
  begin
    Result := MainForm.Statusbar.SimpleText;
  end;

  function SameView(const A, B: TSpiderView): Boolean;
  begin
    Result := (A.Scope = B.Scope) and (A.Search = B.Search) and (A.Grouping = B.Grouping);
  end;

  function AwaitView(const V: TSpiderView): Boolean;
  var Deadline: QWord;
  begin
    Deadline := GetTickCount64 + 8000;
    repeat
      Application.ProcessMessages;
      if (Pane.Scene <> nil) and not Pane.Scene.Preview and SameView(Pane.Scene.View, V) then Exit(True);
      Sleep(1);
    until GetTickCount64 >= Deadline;
    Result := False;
    if Pane.Scene = nil then WriteLn('VIEW none')
    else WriteLn(Format('VIEW want %d "%s" "%s" got %d "%s" "%s"', [Ord(V.Grouping), V.Scope, V.Search,
      Ord(Pane.Scene.View.Grouping), Pane.Scene.View.Scope, Pane.Scene.View.Search]));
  end;

  procedure Group(G: TSpiderGrouping);
  begin
    Box.ItemIndex := Ord(G);
    Box.OnChange(Box);
  end;

begin
  Host := MainForm.FindComponent('SpiderwebHost');
  Tabs := MainForm.EditorPageControlLeft;
  Hits := TListView(Pane.FindComponent('SpiderwebResults'));
  Search := TEdit(Pane.FindComponent('SpiderwebSearch'));
  Box := SpiderGroupingBox(Pane);
  TFile.WriteAllText(Dir + 'util.c', 'int util;'#13#10'int more;'#13#10);
  TFile.WriteAllText(Dir + 'geometry.h', 'int geometry_h;'#13#10);
  Git := nil;
  for I := 0 to MainForm.LeftPageControl.PageCount-1 do
    if MainForm.LeftPageControl.Pages[I].Caption = 'Git' then Git := MainForm.LeftPageControl.Pages[I];
  if Git = nil then raise Exception.Create('Git sheet not found');
  MainForm.LeftPageControl.ActivePage := Git;

  // Start from line 1 of Home in Source, then open a closed project file from
  // a search result in the graph.
  MainForm.OpenFile(Home.FileName);
  Home.Text.LogicalCaretXY := Point(1, 1);
  MenuPath('View|Spiderweb').Click;
  Search.Text := 'util.c';
  OK := AwaitSpiderView(Pane, '', 'util.c') and (Length(Pane.Scene.Hits) = 1);
  if OK then begin
    Hits.ItemIndex := 0;
    Hits.OnSelectItem(Hits, Hits.Items[Hits.ItemIndex], True);
  end;
  Before := MainForm.Git.Refreshes;
  SpiderButton(Pane, 4).Click;
  Opened := MainForm.Git.Refreshes - Before;
  Util := MainForm.Editor;
  Check(OK and Tabs.Visible and (Util <> nil) and SameFileName(Util.FileName, Dir + 'util.c') and
    (Tabs.PageCount = 4), 'opening a closed file from a graph result reveals Source with a new editor');

  // Graph-only switches and graph history: no Git refresh, no source change.
  // A source request while Git is busy queues a second RefreshIfVisible in
  // TGitWorker.Done. Include that replay in the source phase.
  GitDeadline := GetTickCount64 + 8000;
  while MainForm.Git.Running and (GetTickCount64 < GitDeadline) do Pump;
  Check(not MainForm.Git.Running, Format('source jump Git work drained (%d deferred refreshes)',
    [MainForm.Git.Refreshes - Before - Opened]));
  Before := MainForm.Git.Refreshes;
  Util.Text.LogicalCaretXY := Point(3,2);
  Selector('SpiderwebGraph');
  Search.Text := '';
  Steps := '';
  if not AwaitSpiderView(Pane, '', '') then Steps := Steps + ' view';
  Group(sgPhysical);
  if not AwaitSettled(Pane, sgPhysical, '') then Steps := Steps + ' physical';
  Group(sgProject);
  if not AwaitSettled(Pane, sgProject, '') then Steps := Steps + ' project';
  SpiderButton(Pane, 6).Click;
  if not AwaitSettled(Pane, sgPhysical, '') then Steps := Steps + ' back';
  BackView := Pane.Scene.View;
  SpiderButton(Pane, 7).Click;
  if not AwaitSettled(Pane, sgProject, '') then Steps := Steps + ' forward';
  LastView := Pane.Scene.View;
  Selector('SpiderwebSource');
  MenuPath('View|Spiderweb').Click;
  Selector('SpiderwebSource');
  Check((Steps = '') and (MainForm.Git.Refreshes = Before) and (MainForm.Editor = Util) and (Tabs.PageCount = 4),
    'graph-only switches, grouping and graph Back/Forward refresh no Git status and change no source' +
    Format(' (timed out:%s; refreshes %d; same editor %s; pages %d)',
      [Steps, MainForm.Git.Refreshes - Before, BoolToStr(MainForm.Editor = Util, True), Tabs.PageCount]));

  // Source history holds exactly the graph jump.
  Check((Util.Text.CaretX = 3) and (Util.Text.CaretY = 2) and not Util.Text.Modified,
    'graph history preserves the source caret and clean buffer');
  MenuPath('Search|Navigate Back').Click;
  OK := (MainForm.Editor = Home) and (Home.Text.CaretY = 1);
  MenuPath('Search|Navigate Back').Click;
  OK := OK and (MainForm.Editor = Home) and ContainsText(Status, 'No earlier location');
  MenuPath('Search|Navigate Forward').Click;
  OK := OK and (MainForm.Editor = Util);
  MenuPath('Search|Navigate Forward').Click;
  Check(OK and (MainForm.Editor = Util) and ContainsText(Status, 'No later location'),
    'source Back/Forward hold exactly the graph jump and nothing from graph navigation');

  // Graph history is unchanged by source navigation.
  MenuPath('View|Spiderweb').Click;
  OK := AwaitView(LastView);
  SpiderButton(Pane, 6).Click;
  OK := OK and AwaitView(BackView);
  SpiderButton(Pane, 7).Click;
  Check(OK and AwaitView(LastView), 'graph Back/Forward are unaffected by source Back/Forward');

  // Branching: a new view after Back drops the later entry, as in a browser.
  SpiderButton(Pane, 6).Click;
  OK := AwaitView(BackView);
  Group(sgVirtual);
  OK := OK and AwaitSettled(Pane, sgVirtual, '');
  SpiderButton(Pane, 7).Click;
  OK := OK and AwaitSettled(Pane, sgVirtual, '');
  SpiderButton(Pane, 6).Click;
  OK := OK and AwaitView(BackView);
  SpiderButton(Pane, 7).Click;
  Check(OK and AwaitSettled(Pane, sgVirtual, ''),
    'a new graph view after Back branches history: Forward has no old entry and Back returns once');

  // Ctrl+Tab from the graph reveals Source and switches one page, with the
  // Git refreshes of the same command from Source.
  Selector('SpiderwebSource');
  Before := MainForm.Git.Refreshes;
  MenuPath('Window|Next').Click;
  Control := MainForm.Git.Refreshes - Before;
  MenuPath('Window|Previous').Click;
  MenuPath('View|Spiderweb').Click;
  Index := Tabs.ActivePageIndex;
  Before := MainForm.Git.Refreshes;
  MenuPath('Window|Next').Click;
  Check(Tabs.Visible and (Tabs.ActivePageIndex = (Index + 1) mod Tabs.PageCount) and
    (MainForm.Git.Refreshes - Before = Control) and (Control > 0),
    Format('Ctrl+Tab from the graph reveals Source and switches one page (%d refreshes)', [Control]));
  MenuPath('Search|Navigate Forward').Click;
  Check(ContainsText(Status, 'No later location'), 'Ctrl+Tab adds no source history entry');

  // Control: an ordinary source jump to another closed file costs the same
  // Git refreshes as the graph jump.
  Before := MainForm.Git.Refreshes;
  MainForm.Language.OpenLocation(Dir + 'geometry.h');
  Control := MainForm.Git.Refreshes - Before;
  Header := MainForm.Editor;
  Check(SameFileName(Header.FileName, Dir + 'geometry.h') and (Opened = Control) and (Opened > 0),
    Format('a graph jump refreshes Git exactly like an ordinary source jump (%d, %d)', [Opened, Control]));

  // The debuggers' stop path, OpenFile then caret, from the graph, for an
  // already-open and a closed file.
  MenuPath('View|Spiderweb').Click;
  MainForm.OpenFile(Util.FileName);
  MainForm.Editor.SetLspCaret(1, 0);
  OK := Tabs.Visible and (MainForm.Editor = Util) and (Util.Text.CaretY = 2);
  MainForm.Editor.Text.Modified := False;
  MenuPath('File|Close').Click;
  MenuPath('View|Spiderweb').Click;
  MainForm.OpenFile(Dir + 'util.c');
  MainForm.Editor.SetLspCaret(1, 0);
  Util := MainForm.Editor;
  Check(OK and Tabs.Visible and SameFileName(Util.FileName, Dir + 'util.c') and (Util.Text.CaretY = 2),
    'a stop location from the graph reveals Source at the line for open and closed files');

  Tabs.ActivePage := Util;
  MainForm.EditorPageChanged(nil);
  MenuPath('File|Close').Click;
  Tabs.ActivePage := Header;
  MainForm.EditorPageChanged(nil);
  MenuPath('File|Close').Click;
  Tabs.ActivePage := Restore;
  MainForm.EditorPageChanged(nil);
  MainForm.LeftPageControl.ActivePage := MainForm.LeftProjectSheet;
  Group(sgVirtual);
  MenuPath('View|Spiderweb').Click;
  Check(AwaitSettled(Pane, sgVirtual, '') and (Tabs.PageCount = 3), 'history fixture restores the three editors');
end;

procedure AwaitSpiderScene(Pane: TSpiderPane);
var Deadline: QWord;
begin
  Deadline := GetTickCount64 + 8000;
  repeat
    Application.ProcessMessages;
    Pane.GraphCanvas.Update;
    if (Pane.Scene <> nil) and not Pane.Scene.Preview then Exit;
    Sleep(1);
  until GetTickCount64 >= Deadline;
  raise Exception.Create('Native Spiderweb scene did not settle');
end;

procedure TestSpiderCycles;
var Cycle: Integer; Pane: TSpiderPane; GraphHost: TComponent; Started, Drained: QWord;
    Base, Sample: TSpiderResources; CanClose: Boolean;

  procedure OpenAndSettle;
  begin
    MenuPath('View|Spiderweb').Click;
    GraphHost := MainForm.FindComponent('SpiderwebHost');
    Pane := MainForm.FindComponent('StructuralSpiderweb') as TSpiderPane;
    AwaitSpiderScene(Pane);
  end;

begin
  // Warm the native widgets once with the same empty workspace as the cycles.
  OpenAndSettle;
  TButton(GraphHost.FindComponent('SpiderwebClose')).Click;
  TSpiderWorker.WaitForShutdown;
  Pump;
  Base := SpiderResources;
  ReportSpiderResources('cycles_base', Base);
  for Cycle := 1 to 20 do begin
    OpenAndSettle;
    ReportSpiderResources('open_cycle_' + IntToStr(Cycle), SpiderResources);
    Started := GetTickCount64;
    TButton(GraphHost.FindComponent('SpiderwebClose')).Click;
    while TSpiderWorker.Running and (GetTickCount64 - Started <= 250) do Pump;
    Check(not TSpiderWorker.Running and (MainForm.FindComponent('SpiderwebHost') = nil) and
      (MainForm.FindComponent('StructuralSpiderweb') = nil) and (GetTickCount64 - Started <= 250),
      Format('native open/close %d detaches the pane and retires its thread within 250 ms', [Cycle]));
    if TSpiderWorker.Running then raise Exception.Create('Native close failed to drain');
    WriteLn('TIMING cycle=', Cycle, ' stop_ms=', GetTickCount64 - Started);
    ReportSpiderResources('closed_cycle_' + IntToStr(Cycle), SpiderResources);
  end;
  Drained := GetTickCount64;
  while GetTickCount64 - Drained < 5000 do Pump;
  ReportSpiderResources('closed_5s', SpiderResources);
  while GetTickCount64 - Drained < 60000 do Pump;
  Sample := SpiderResources;
  ReportSpiderResources('closed_60s', Sample);
  Check(not TSpiderWorker.Running and (Sample.Handles <= Base.Handles) and
    (Sample.GDI <= Base.GDI) and (Sample.UserObjects <= Base.UserObjects) and
    (Int64(Sample.PrivateBytes) <= Int64(Base.PrivateBytes) + 5 * 1024 * 1024),
    'closed native host returns handles and stays within the 5 MiB retention threshold');

  OpenAndSettle;
  Started := GetTickCount64;
  MainForm.FormCloseQuery(MainForm, CanClose);
  Check(CanClose and (MainForm.FindComponent('SpiderwebHost') = nil), 'IDE close query detaches the live graph');
  TSpiderWorker.WaitForShutdown;
  Check(not TSpiderWorker.Running and (GetTickCount64 - Started <= 250),
    'IDE shutdown drain waits for the Windows worker to exit');
  WriteLn('TIMING native_shutdown_ms=', GetTickCount64 - Started);
end;

type
  TTerminalRecorder = class
    Data: RawByteString;
    procedure Input(const S: RawByteString);
  end;

procedure TTerminalRecorder.Input(const S: RawByteString);
begin
  Data := Data + S;
end;

// Keys posted to the focused terminal's window while Spiderweb is shown go
// through the form's key preview, as typed keys do, and reach the terminal.
procedure TestTerminalKeys(Terminal: TWinControl; Pane: TSpiderPane);
var Recorder: TTerminalRecorder; Keys, Saved: TKeyboardState; Search: TEdit;
begin
  Recorder := TTerminalRecorder.Create;
  TTerminalControl(Terminal).OnInput := Recorder.Input;
  Search := TEdit(Pane.FindComponent('SpiderwebSearch'));
  try
    // The key, not its character: the form sees the key first and can lose the character.
    PostMessage(Terminal.Handle, WM_KEYDOWN, Ord('A'), 0);
    PostMessage(Terminal.Handle, WM_KEYUP, Ord('A'), LPARAM($C0000000));
    // Its character is queued behind these two, as before the next real key.
    Application.ProcessMessages;
    Application.ProcessMessages;
    PostMessage(Terminal.Handle, WM_KEYDOWN, VK_RETURN, 0);
    PostMessage(Terminal.Handle, WM_KEYUP, VK_RETURN, LPARAM($C0000000));
    Application.ProcessMessages;
    Application.ProcessMessages;
    GetKeyboardState(Saved);
    Keys := Saved;
    Keys[VK_CONTROL] := $80;
    SetKeyboardState(Keys);
    try
      PostMessage(Terminal.Handle, WM_KEYDOWN, Ord('F'), 0);
      Application.ProcessMessages;
      Application.ProcessMessages;
    finally SetKeyboardState(Saved) end;
    PostMessage(Terminal.Handle, WM_KEYUP, Ord('F'), LPARAM($C0000000));
    Application.ProcessMessages;
    Check((Pos('a', Recorder.Data) = 1) and (Pos(#13, Recorder.Data) > 0) and (Pos(#6, Recorder.Data) > 0) and
      Terminal.Focused and not Search.Focused,
      'terminal keys, including Ctrl+F, reach the focused terminal while Spiderweb is shown ' +
      StringReplace(StringReplace(String(Recorder.Data), #13, '<CR>', [rfReplaceAll]), #6, '<^F>', [rfReplaceAll]));
    Recorder.Data := '';
    PostMessage(Terminal.Handle, WM_KEYDOWN, VK_LEFT, 0);
    PostMessage(Terminal.Handle, WM_KEYUP, VK_LEFT, LPARAM($C0000000));
    PostMessage(Terminal.Handle, WM_KEYDOWN, VK_DELETE, 0);
    PostMessage(Terminal.Handle, WM_KEYUP, VK_DELETE, LPARAM($C0000000));
    Application.ProcessMessages;
    Application.ProcessMessages;
    Check((Recorder.Data = #27'[D'#27'[3~') and Terminal.Focused,
      'posted Left and Delete reach the terminal exactly once in order');
  finally
    TTerminalControl(Terminal).OnInput := nil;
    Recorder.Free;
  end;
end;

// Nothing lies over the control. Two overlapping windows can both be visible, so
// Visible and IsWindowVisible do not tell.
function OnTop(Control: TWinControl): Boolean;
var X, Y: Integer; P: TPoint;
begin
  for X := 1 to 3 do
    for Y := 1 to 3 do begin
      P := Classes.Point(Control.Left + Control.Width * X div 4, Control.Top + Control.Height * Y div 4);
      if ChildWindowFromPointEx(Control.Parent.Handle, P, CWP_SKIPINVISIBLE) <> Control.Handle then Exit(False);
    end;
  Result := True;
end;

procedure TestSpiderHost(const Dir: String);
var A, B, Untitled, Active: TEditor; Tabs: TPageControl; OriginalParent: TWinControl;
    PageHandle, FileHandle: THandle; Saved, Main, Other, ProjectFile: String;
    CanClose, SaveFailed: Boolean; OldPrompt: TSavePrompt; Timer: UINT_PTR;
    Spider: TWinControl; Terminal: TWinControl; I: Integer;
    Pane: TSpiderPane; Deadline, Paints: QWord;

  procedure ShowGraph;
  begin
    MenuPath('View|Spiderweb').Click;
    Spider := MainForm.FindComponent('SpiderwebHost') as TWinControl;
    Check((Spider <> nil) and (Spider.Parent = OriginalParent) and not Tabs.Visible,
      'Spiderweb uses a sibling surface');
  end;

  procedure CheckTabs(const Description: String);
  begin
    Check((Tabs.Parent = OriginalParent) and Tabs.HandleAllocated and
      (Tabs.Handle = PageHandle) and (Tabs.PageCount = 3) and
      (Tabs.Pages[0] = A) and (Tabs.Pages[1] = B) and (Tabs.Pages[2] = Untitled) and
      (MainForm.Editor = Active) and (not Tabs.Visible or OnTop(Tabs)), Description);
  end;

  procedure SaveAll(const Name: String);
  begin
    DialogSeen := False;
    DialogFile := Name;
    Timer := SetTimer(0, 0, 150, @CancelDialogs);
    try MenuPath('File|Save All').Click
    finally
      KillTimer(0, Timer);
      DialogFile := '';
    end;
  end;

begin
  ForceDirectories(Dir);
  Main := Dir + 'main.cpp';
  Other := Dir + 'geometry.cpp';
  Saved := Dir + 'saved.cpp';
  ProjectFile := Dir + 'LegacyProject.dev';
  TFile.WriteAllBytes(ProjectFile, TFile.ReadAllBytes('tests\toolchain\devproject\LegacyProject.dev'));
  TFile.WriteAllText(Main, 'int main() { return 0; }'#13#10);
  TFile.WriteAllText(Other, 'int geometry;'#13#10);
  Application.CreateForm(TMainForm, MainForm);
  try
    MainForm.Show;
    Pump;
    MenuPath('File|Close All').Click;
    Tabs := MainForm.EditorPageControlLeft;
    OriginalParent := Tabs.Parent;
    PageHandle := Tabs.Handle;
    ShowGraph;
    TButton(Spider.FindComponent('SpiderwebClose')).Click;
    Check(Tabs.Visible and OnTop(Tabs) and (Tabs.PageCount = 0) and (Tabs.Handle = PageHandle),
      'closing Spiderweb restores an empty native source host');

    MainForm.OpenFile(ProjectFile);
    A := MainForm.Editor;
    MainForm.OpenFile(Other);
    B := MainForm.Editor;
    MainForm.OpenFile('');
    Untitled := MainForm.Editor;
    Active := Untitled;
    A.Text.Lines[0] := 'int main() { return 1; }';
    B.Text.Lines[0] := 'int geometry = 1;';
    Untitled.Text.Lines[0] := 'int saved;';
    A.Text.Modified := True;
    B.Text.Modified := True;
    Untitled.Text.Modified := True;
    ShowGraph;
    CheckTabs('graph open preserves original editor parent, HWND, order and active page');
    Check(A.Text.Modified and B.Text.Modified and Untitled.Text.Modified,
      'graph open preserves all unsaved buffers');
    Pane := MainForm.FindComponent('StructuralSpiderweb') as TSpiderPane;
    Deadline := GetTickCount64 + 8000;
    repeat
      Application.ProcessMessages;
      Pane.GraphCanvas.Update;
      // The result list used below is revealed separately from the scene.
      if (Pane.Scene <> nil) and not Pane.Scene.Preview and Pane.ControlsShown then Break;
      Sleep(1);
    until GetTickCount64 >= Deadline;
    Check(Pane.GraphCanvas.PreviewPaints > 0, 'the native canvas paints a preview before settled inventory');
    Check((Pane.Scene <> nil) and not Pane.Scene.Preview and (Pane.Scene.Files = 5) and
      (Pane.Scene.Unverified = 4) and (Pane.Scene.Omitted = 0),
      'settled project and open-document inventory preserves membership and labels named paths unverified');
    Check((MainForm.Language.SessionFor(Dir + 'geometry.h') = nil) and
      (MainForm.Language.SessionFor(Dir + 'util.c') = nil), 'inventory creates no bindings for closed project files');
    TestSpiderNavigation(Pane, 'untitled:' + IntToStr(Untitled.Identity));
    TestSpiderSourceHistory(Pane, Dir, A, Untitled);
    Check(not MenuPath('Edit').Enabled, 'graph view disables source edit commands');
    OldPrompt := SavePrompt;
    SavePrompt := CancelFolderClose;
    try
      MenuPath('File|Close Project').Click;
      Check(Assigned(MainForm.Project) and not Tabs.Visible and (MainForm.FindComponent('SpiderwebHost') = Spider),
        'cancelled project close preserves the graph and root');
      if not Assigned(MainForm.Project) then raise Exception.Create('Project fixture closed unexpectedly');
      MainForm.FormCloseQuery(MainForm, CanClose);
      Check(not CanClose and not Tabs.Visible and (MainForm.FindComponent('SpiderwebHost') = Spider),
        'cancelled IDE exit preserves the graph');
      CheckTabs('close vetoes preserve editor identities and ordering');
    finally SavePrompt := OldPrompt end;

    SaveAll('');
    Check(DialogSeen and (Untitled.FileName = '') and Untitled.Text.Modified and
      not A.Text.Modified and not B.Text.Modified and not Tabs.Visible,
      'Save All retains IDE save order and cancels the untitled filename prompt');
    Check((TFile.ReadAllText(Main) = 'int main() { return 1; }'#13#10) and
      (TFile.ReadAllText(Other) = 'int geometry = 1;'#13#10), 'Save All writes exact named buffer bytes');
    A.Text.Lines[0] := 'int main() { return 2; }';
    A.Text.Modified := True;
    FileHandle := CreateFileW(PWideChar(UTF8Decode(Main)), GENERIC_READ, FILE_SHARE_READ,
      nil, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, 0);
    if FileHandle = INVALID_HANDLE_VALUE then RaiseLastOSError;
    try
      SaveFailed := False;
      try
        MenuPath('File|Save All').Click;
      except
        on E: Exception do SaveFailed := True;
      end;
      Check(SaveFailed and A.Text.Modified and Untitled.Text.Modified and not Tabs.Visible and
        (TFile.ReadAllText(Main) = 'int main() { return 1; }'#13#10), 'failed Save All leaves the blocked and later buffers dirty');
    finally CloseHandle(FileHandle) end;
    SaveAll(Saved);
    Check(DialogSeen and SameFileName(Untitled.FileName, Saved) and not Untitled.Text.Modified and
      (TFile.ReadAllText(Saved) = 'int saved;') and not Tabs.Visible,
      'successful Save All saves an untitled buffer without selecting Source');
    CheckTabs('Save All leaves native pages in place');

    MainForm.OpenFile(Other);
    Active := B;
    Check(Tabs.Visible and OnTop(Tabs) and (MainForm.Editor = B) and B.Text.Focused,
      'opening an already-open destination reveals and focuses Source');
    TButton(Spider.FindComponent('SpiderwebGraph')).Click;
    CheckTabs('selector switch preserves the last source context');
    TButton(Spider.FindComponent('SpiderwebSource')).Click;
    Check(Tabs.Visible and OnTop(Tabs) and B.Text.Focused, 'Source selector shows the editor and restores its focus');
    Terminal := nil;
    for I := 0 to MainForm.MessageControl.PageCount - 1 do
      with MainForm.MessageControl.Pages[I] do
        if Caption = 'Terminal' then begin
          TabVisible := True;
          MainForm.MessageControl.ActivePage := MainForm.MessageControl.Pages[I];
          Terminal := TWinControl(Controls[0]);
          Break;
        end;
    if Terminal = nil then raise Exception.Create('Terminal control not found');
    Terminal.SetFocus;
    ShowGraph;
    Check(Terminal.Focused, 'graph-only switch preserves terminal focus');
    TestTerminalKeys(Terminal, MainForm.FindComponent('StructuralSpiderweb') as TSpiderPane);
    TButton(Spider.FindComponent('SpiderwebClose')).Click;
    Check(Terminal.Focused, 'graph close preserves terminal focus');
    CheckTabs('graph close restores the editor host with multiple named editors');
    Deadline := GetTickCount64 + 2000;
    while TSpiderWorker.Running and (GetTickCount64 < Deadline) do Pump;
    Check(not TSpiderWorker.Running, 'closing the native tab drains the worker and its snapshot leases');
    ShowGraph;
    Pane := MainForm.FindComponent('StructuralSpiderweb') as TSpiderPane;
    AwaitSpiderScene(Pane);
    Paints := Pane.GraphCanvas.Paints;
    MenuPath('File|Close Project').Click;
    Pane.GraphCanvas.Update;
    Check((MainForm.Project = nil) and (Pane.Scene = nil) and (Pane.GraphCanvas.Paints = Paints) and
      (TListView(Pane.FindComponent('SpiderwebResults')).Items.Count = 0),
      'closing the project immediately hides the obsolete graph and result rows');
    AwaitSpiderScene(Pane);
    Check(Pane.Scene.Files = 1, 'replacement scene contains only the remaining loose document');
    TButton(Spider.FindComponent('SpiderwebClose')).Click;
    TSpiderWorker.WaitForShutdown;
    MenuPath('File|Close All').Click;
    TestSpiderCycles;
  finally MainForm.Free; MainForm := nil end;
end;

// Every message the local peers received, as "<pid> <method>" in file order.
function PeerTraffic(const Folder: String): TStringList;
var Info: TSearchRec; Lines: TStringList; I: Integer; Stream: TFileStream;
begin
  Result := TStringList.Create;
  Lines := TStringList.Create;
  try
    if FindFirst(Folder + '*.log', faAnyFile, Info) = 0 then
      try
        repeat
          Stream := TFileStream.Create(Folder + Info.Name, fmOpenRead or fmShareDenyNone);
          try Lines.LoadFromStream(Stream) finally Stream.Free end;
          for I := 0 to Lines.Count-1 do Result.Add(ChangeFileExt(Info.Name, '') + ' ' + Lines[I]);
        until FindNext(Info) <> 0;
      finally FindClose(Info) end;
  finally Lines.Free end;
end;

function CountText(Lines: TStrings; const Text: String): Integer;
var I: Integer;
begin
  Result := 0;
  for I := 0 to Lines.Count-1 do
    if ContainsText(Lines[I], Text) then Inc(Result);
end;

type
  // Worker phase times for the paint measurement: the preview delivery, the
  // first build poll after it (the settled capture was submitted) and the last delivery.
  TPaintPhases = class
    Previewed, FullBuild, Delivered: Double;
    Deliveries: Integer;
    procedure Reset;
    procedure Observe(AtStage: TSpiderCheckpoint; AtEpoch: LongInt);
  end;

function PaintClock: Double;
var Count, Frequency: Int64;
begin
  QueryPerformanceCounter(Count);
  QueryPerformanceFrequency(Frequency);
  // Convert numerically before scaling. FPC treats a same-size Double cast
  // as a bit reinterpretation and a literal 1000.0 can lower precision.
  Result := Count;
  Result := Result * 1000 / Frequency;
end;

procedure TPaintPhases.Reset;
begin
  Previewed := -1; FullBuild := -1; Delivered := -1; Deliveries := 0;
end;

procedure TPaintPhases.Observe(AtStage: TSpiderCheckpoint; AtEpoch: LongInt);
begin
  case AtStage of
    scReady: begin
      Delivered := PaintClock;
      if Deliveries = 0 then Previewed := Delivered;
      Inc(Deliveries);
    end;
    scBuild: if (Deliveries > 0) and (FullBuild < 0) then FullBuild := PaintClock;
  end;
end;

function Percentile(var Values: array of Double; Rank: Double): Double;
var I, J: Integer; T: Double;
begin
  for I := 1 to High(Values) do
    for J := I downto 1 do
      if Values[J] < Values[J-1] then begin
        T := Values[J]; Values[J] := Values[J-1]; Values[J-1] := T;
      end;
  // Nearest rank.
  I := Trunc(Rank * Length(Values) + 0.999999) - 1;
  if I < 0 then I := 0;
  if I > High(Values) then I := High(Values);
  Result := Values[I];
end;

// With no project, Python folder or open document the graph settles to a
// usable empty state that says what to open, and stops its timer.
procedure TestSpiderEmptyWorkspace(const Dir: String);
var Pane: TSpiderPane; Deadline: QWord; Coverage: String; Search: TEdit; Box: TComboBox; Paints: QWord;
  function CoverageText: String;
  var I: Integer;
  begin
    Result := '';
    for I := 0 to Pane.ComponentCount-1 do
      if (Pane.Components[I] is TLabel) and (Pos('Snapshot', TLabel(Pane.Components[I]).Caption) = 1) then
        Result := TLabel(Pane.Components[I]).Caption;
  end;
begin
  Application.CreateForm(TMainForm, MainForm);
  try
    MainForm.Show;
    Pump;
    MenuPath('File|Close All').Click;
    Check(MainForm.EditorPageControlLeft.PageCount = 0, 'empty workspace has no open documents');
    MenuPath('View|Spiderweb').Click;
    Pane := MainForm.FindComponent('StructuralSpiderweb') as TSpiderPane;
    Deadline := GetTickCount64 + 8000;
    repeat
      Application.ProcessMessages;
      Pane.GraphCanvas.Update;
      Sleep(1);
    until ((Pane.Scene <> nil) and not Pane.Scene.Preview) or (GetTickCount64 >= Deadline);
    Coverage := CoverageText;
    WriteLn('EMPTY coverage=' + StringReplace(Coverage, LineEnding, ' | ', [rfReplaceAll]));
    if Pane.Scene <> nil then
      WriteLn(Format('EMPTY roots=%d files=%d nodes=%d preview=%s paints=%d',
        [Pane.Scene.RootCount, Pane.Scene.Files, Length(Pane.Scene.Nodes), BoolToStr(Pane.Scene.Preview, True),
         Pane.GraphCanvas.Paints]));
    Check((Pane.Scene <> nil) and not Pane.Scene.Preview and (Pane.Scene.RootCount = 0) and
      (Pane.Scene.Files = 0), 'an empty workspace settles to a scene with no roots or files');
    Search := TEdit(Pane.FindComponent('SpiderwebSearch'));
    Box := SpiderGroupingBox(Pane);
    Check(Search.Enabled and Box.Enabled, 'search and grouping stay usable in an empty workspace');
    Check(Pos('Open a project', Coverage) > 0,
      'the empty state says how to add structure: ' + Coverage);
    // Opening ends with one more paint, after the controls take their places.
    Deadline := GetTickCount64 + 2000;
    while not Pane.ControlsShown and (GetTickCount64 < Deadline) do begin
      Application.ProcessMessages;
      Sleep(1);
    end;
    Deadline := GetTickCount64 + 150;
    repeat Application.ProcessMessages; Pane.GraphCanvas.Update; Sleep(5) until GetTickCount64 >= Deadline;
    Paints := Pane.GraphCanvas.Paints;
    Deadline := GetTickCount64 + 400;
    repeat Application.ProcessMessages; Pane.GraphCanvas.Update; Sleep(5) until GetTickCount64 >= Deadline;
    Check(Pane.GraphCanvas.Paints = Paints, 'the settled empty graph does not keep repainting');
    // The first opened file replaces the empty state with its root.
    ForceDirectories(Dir);
    TFile.WriteAllText(Dir + 'first.c', 'int first;'#13#10);
    MainForm.OpenFile(Dir + 'first.c');
    TButton(MainForm.FindComponent('SpiderwebHost').FindComponent('SpiderwebGraph')).Click;
    Deadline := GetTickCount64 + 8000;
    repeat
      Application.ProcessMessages;
      Pane.GraphCanvas.Update;
      Sleep(1);
    until ((Pane.Scene <> nil) and not Pane.Scene.Preview and (Pane.Scene.RootCount = 1)) or
      (GetTickCount64 >= Deadline);
    Coverage := CoverageText;
    Check((Pane.Scene <> nil) and (Pane.Scene.RootCount = 1) and (Pane.Scene.Files = 1) and
      (Pos('Open a project', Coverage) = 0), 'opening a file replaces the empty state with its root');
    MenuPath('File|Close All').Click;
  finally MainForm.Free; MainForm := nil end;
end;

// Hit test, pan, zoom and node drag through the canvas update, 200 samples each.
procedure TestSpiderMotion(Pane: TSpiderPane; N: Integer);
const
  Labels: array[0..3] of String = ('hit','pan','zoom','drag');
var C: TSpiderCanvasAccess; R, Original: TRect; I,J,X,Y,K,H,Edge: Integer;
    Values: array[0..199] of Double; Start, Limit, P95, Median: Double;
    Before: QWord; Key: Word; OK: Boolean; Center: TPoint;
begin
  C := TSpiderCanvasAccess(Pane.GraphCanvas);
  C.SetFocus;
  Key := VK_ESCAPE; C.KeyDown(Key, []);
  Key := VK_DOWN; C.KeyDown(Key, []);
  Key := VK_END; C.KeyDown(Key, []);
  C.Update;
  Original := C.NodeBox(0);
  Center := Point(C.ClientWidth div 2,C.ClientHeight div 2);
  WriteLn(Format('MOTION files=%d screen=%dx%d window=%dx%d canvas=%dx%d dpi=%d',
    [N,Screen.Width,Screen.Height,MainForm.Width,MainForm.Height,C.ClientWidth,C.ClientHeight,Screen.PixelsPerInch]));
  Edge := -1;
  for Y := 0 to C.ClientHeight-1 do begin
    X := Original.Right + C.Scale96ToForm(12);
    H := C.Hit(X,Y);
    if H < -1 then begin
      Edge := -H-1;
      C.MouseMove([],X,Y);
      C.MouseDown(mbLeft,[],X,Y);
      C.MouseUp(mbLeft,[],X,Y);
      Break;
    end;
  end;
  Check((Edge>0) and (C.SelectedEdge=Edge) and (Pane.SelectionKey=Pane.Scene.Nodes[Edge].Key),
    'pointer selects a containment edge and its member');
  Key := VK_SPACE; C.KeyDown(Key, []);
  Check((Edge>0) and (C.SelectedEdge=Edge), 'Space selects the same membership');
  for K := 0 to 3 do begin
    OK := True;
    if K=1 then begin
      X := 3; Y := 3;
      OK := C.Hit(X,Y) = -1;
      C.MouseDown(mbLeft,[],X,Y);
    end;
    if K=3 then begin
      X := Center.X; Y := Center.Y;
      OK := C.Hit(X,Y) = 0;
      C.MouseDown(mbLeft,[],X,Y);
    end;
    for I := 0 to High(Values) do begin
      J := 1 - 2*(I mod 2);
      if K=0 then begin
        X := (I*137) mod C.ClientWidth;
        Y := (I*83) mod C.ClientHeight;
      end;
      Before := C.Paints;
      Start := PaintClock;
      case K of
        0: H := C.Hit(X,Y);
        1,3: C.MouseMove([ssLeft],X+J*7,Y+J*5);
        2: C.DoMouseWheel([],120*J,C.ClientToScreen(Center));
      end;
      if K<>0 then C.Update;
      Values[I] := PaintClock-Start;
      if K=0 then OK := OK and (H=C.Hit(X,Y,False))
      else OK := OK and (C.Paints>Before);
    end;
    if K in [1,3] then begin
      C.MouseUp(mbLeft,[],X-7,Y-5);
      C.Update;
    end;
    for I := 0 to High(Values) do
      WriteLn(Format('FRAME %d %s %d %.6f',[N,Labels[K],I,Values[I]]));
    Limit := 33;
    if N=50 then Limit := 16.7;
    if K=0 then Limit := 4;
    P95 := Percentile(Values,0.95);
    Median := Percentile(Values,0.5);
    WriteLn(Format('FRAME-SUMMARY files=%d action=%s median=%.4f p95=%.4f max=%.4f valid=%s',
      [N,Labels[K],Median,P95,Values[High(Values)],BoolToStr(OK,True)]));
    Check(OK and (P95<=Limit) and (Values[High(Values)]<=50),Labels[K]+' frame and hit controls');
  end;
  R := C.NodeBox(0);
  Check((R.Left=Original.Left-14) and (R.Top=Original.Top-10),'pan and drag offsets survive inverse wheel pairs');
end;

type
  TPaneAccess = class(TWinControl);

// The route and hit rules restated from node boxes alone, as an oracle for the
// indexed canvas: nodes first, front to back, then the nearest segment.
function SpiderOracle(C: TSpiderCanvasAccess; Scene: TSpiderScene; X, Y: Integer): Integer;
var I, J, T, DX, DY, Best, Mid: Integer; R, A, B: TRect; P: array[0..3] of TPoint;
begin
  T := C.Scale96ToForm(3);
  for I := High(Scene.Nodes) downto 0 do begin
    R := C.NodeBox(I);
    if (X >= R.Left-T) and (X < R.Right+T) and (Y >= R.Top-T) and (Y < R.Bottom+T) then Exit(I);
  end;
  Result := -1;
  Best := MaxInt;
  for I := High(Scene.Nodes) downto 1 do begin
    A := C.NodeBox(Scene.Nodes[I].Parent);
    B := C.NodeBox(I);
    Mid := (A.Right+B.Left) div 2;
    P[0] := Point(A.Right,(A.Top+A.Bottom) div 2);
    P[1] := Point(Mid,P[0].Y);
    P[3] := Point(B.Left,(B.Top+B.Bottom) div 2);
    P[2] := Point(Mid,P[3].Y);
    for J := 1 to 3 do begin
      DX := Max(0,Max(Min(P[J-1].X,P[J].X)-X,X-Max(P[J-1].X,P[J].X)));
      DY := Max(0,Max(Min(P[J-1].Y,P[J].Y)-Y,Y-Max(P[J-1].Y,P[J].Y)));
      if (DX > T) or (DY > T) or (DX*DX+DY*DY > T*T) or (DX*DX+DY*DY >= Best) then Continue;
      Best := DX*DX+DY*DY;
      Result := -I-1;
    end;
  end;
end;

// The canvas as Windows holds it, not a second paint into a bitmap.
procedure GrabSpider(C: TWinControl; Image: Graphics.TBitmap);
var DC: HDC;
begin
  Image.PixelFormat := pf32bit;
  Image.SetSize(C.ClientWidth,C.ClientHeight);
  DC := Windows.GetDC(C.Handle);
  try
    if not Windows.BitBlt(Image.Canvas.Handle,0,0,Image.Width,Image.Height,DC,0,0,SRCCOPY) then RaiseLastOSError;
  finally Windows.ReleaseDC(C.Handle,DC) end;
end;

function SamePixels(A, B: Graphics.TBitmap): Integer;
var X, Y: Integer;
begin
  Result := 0;
  for Y := 0 to A.Height-1 do
    for X := 0 to A.Width-1 do
      if A.Canvas.Pixels[X,Y] <> B.Canvas.Pixels[X,Y] then Inc(Result);
end;

function SpiderNamed(Pane: TSpiderPane; const Title: String): Integer;
begin
  if Pane.Scene <> nil then
    for Result := 0 to High(Pane.Scene.Nodes) do
      if Pane.Scene.Nodes[Result].Title = Title then Exit;
  Result := -1;
end;

function AwaitMember(Pane: TSpiderPane; const Title: String; Present: Boolean): Boolean;
var Deadline: QWord;
begin
  Deadline := GetTickCount64 + 10000;
  repeat
    Application.ProcessMessages;
    Pane.GraphCanvas.Update;
    if (Pane.Scene <> nil) and not Pane.Scene.Preview and ((SpiderNamed(Pane,Title) >= 0) = Present) then Exit(True);
    Sleep(1);
  until GetTickCount64 >= Deadline;
  Result := False;
end;

function MsaaName(Control: TWinControl): String;
const Accessible: TGUID = '{618736E0-3C3D-11CF-810C-00AA00389B71}';
type TFromWindow = function(Wnd: HWND; Id: DWORD; const IID: TGUID; out Obj: IDispatch): HRESULT; stdcall;
var From: TFromWindow; Obj: IDispatch; Value: OleVariant; Child: TVariantArg; Args: TDispParams;
begin
  Result := '';
  From := TFromWindow(GetProcAddress(LoadLibrary('oleacc.dll'),'AccessibleObjectFromWindow'));
  if not Assigned(From) or Failed(From(Control.Handle,DWORD(-4),Accessible,Obj)) or (Obj = nil) then Exit;
  // accName validates the child id as a plain VT_I4.
  FillChar(Child,SizeOf(Child),0);
  Child.vt := VT_I4;
  FillChar(Args,SizeOf(Args),0);
  Args.rgvarg := @Child;
  Args.cArgs := 1;
  VarClear(Value);
  if Succeeded(Obj.Invoke(-5003,GUID_NULL,0,DISPATCH_PROPERTYGET,Args,@Value,nil,nil)) and not VarIsNull(Value) and
     not VarIsEmpty(Value) then Result := UTF8Encode(UnicodeString(Value));
end;

// Crossing edges, clipping, layout and pin stability, keyboard and names.
// Sends one key with its modifiers through the native message queue.
procedure NativeKey(Wnd: HWND; Key: Word; Shift: TShiftState);
var Keys, Saved: TKeyboardState;
begin
  GetKeyboardState(Saved);
  Keys := Saved;
  if ssCtrl in Shift then Keys[VK_CONTROL] := $80;
  if ssShift in Shift then Keys[VK_SHIFT] := $80;
  SetKeyboardState(Keys);
  try
    PostMessage(Wnd, WM_KEYDOWN, Key, 1);
    Application.ProcessMessages;
    Application.ProcessMessages;
  finally SetKeyboardState(Saved) end;
  PostMessage(Wnd, WM_KEYUP, Key, LPARAM($C0000001));
  Application.ProcessMessages;
end;

type
  // Stands in for every menu handler, so a shortcut is seen without its effect.
  TMenuRecorder = class
    Last: TObject;
    procedure Click(Sender: TObject);
  end;

procedure TMenuRecorder.Click(Sender: TObject);
begin
  Last := Sender;
end;

procedure MenuLeaves(Item: TMenuItem; List: TList);
var I: Integer;
begin
  if Item.Count = 0 then List.Add(Item);
  for I := 0 to Item.Count-1 do MenuLeaves(Item.Items[I], List);
end;

function MenuStates: String;
var I: Integer; List: TList;
begin
  Result := '';
  List := TList.Create;
  try
    MenuLeaves(MainForm.MainMenu.Items, List);
    for I := 0 to List.Count-1 do
      if not TMenuItem(List[I]).Enabled or not TMenuItem(List[I]).Parent.Enabled then
        Result := Result + TMenuItem(List[I]).Caption + '|';
  finally List.Free end;
end;

// While the graph hides the source, commands that edit it or work at its caret
// are off. Everything else keeps working, by native shortcut, in both views.
procedure TestSpiderCommands(const Dir: String);
const
  // Shortcuts outside the Edit menu that need the visible source.
  SourceOnly = '|Find|Replace|Search Again|Search Again Backwards|Go to Line|Goto Implementation|' +
    'Goto Declaration|Code Completion|Signature Help|Find References|Rename Symbol|Hover Information|' +
    'Code Actions|Go to Symbol in File|Format Current File|Toggle Breakpoint|Run to Cursor|';
  Before = 'int main(){int foo=1;return foo;}';
var Pane: TSpiderPane; Host: TComponent; Items: TList; Handlers: array of TNotifyEvent; Recorder: TMenuRecorder;
    I, Gated, Kept: Integer; M, Top: TMenuItem; Key: Word; Shift: TShiftState; Name, Wrong, States: String;
    InSource, InGraph, Want: Boolean; Stamp: Int64; C, Py: TEditor; Terminal: TTabSheet; Error: String;

  procedure Graph;
  begin
    MenuPath('View|Spiderweb').Click;
    Pane := MainForm.FindComponent('StructuralSpiderweb') as TSpiderPane;
    Host := MainForm.FindComponent('SpiderwebHost');
    AwaitSpiderScene(Pane);
  end;

  procedure Source;
  begin
    TButton(Host.FindComponent('SpiderwebSource')).Click;
  end;

  // Ctrl+` from the terminal, and the menu item, both hide the terminal page.
  procedure HideTerminal(const Description: String; Native: Boolean);
  begin
    Terminal.TabVisible := True;
    MainForm.MessageControl.ActivePage := Terminal;
    Error := '';
    try
      if Native then begin
        TWinControl(Terminal.Controls[0]).SetFocus;
        NativeKey(TWinControl(Terminal.Controls[0]).Handle, VK_OEM_3, [ssCtrl]);
      end else MenuPath('View|Toggle Integrated Terminal').Click;
    except on E: Exception do Error := E.ClassName + ' ' + E.Message end;
    Check((Error = '') and not Terminal.TabVisible, Description + ' ' + Error);
  end;

begin
  ForceDirectories(Dir);
  TFile.WriteAllText(Dir + 'hidden.cpp', Before + #13#10);
  TFile.WriteAllText(Dir + 'hidden.py', 'x = 1'#10);
  Application.CreateForm(TMainForm, MainForm);
  Items := TList.Create;
  Recorder := TMenuRecorder.Create;
  try
    MainForm.Show;
    Pump;
    MenuPath('File|Close All').Click;
    Terminal := nil;
    for I := 0 to MainForm.MessageControl.PageCount-1 do
      if MainForm.MessageControl.Pages[I].Caption = 'Terminal' then Terminal := MainForm.MessageControl.Pages[I];
    Graph;
    for I := 0 to 1 do begin
      HideTerminal('hiding the terminal with Spiderweb shown and no editor', I = 1);
      Check(Pane.GraphCanvas.Focused, 'the canvas takes the focus the terminal gave up');
    end;
    States := MenuStates;
    TButton(Host.FindComponent('SpiderwebClose')).Click;
    HideTerminal('hiding the terminal without Spiderweb or an editor', False);

    MainForm.OpenFile(Dir + 'hidden.py');
    Py := MainForm.Editor;
    MainForm.OpenFile(Dir + 'hidden.cpp');
    C := MainForm.Editor;
    States := MenuStates;
    Graph;
    for I := 0 to 1 do begin
      HideTerminal('hiding the terminal with Spiderweb shown over an open editor', I = 1);
      Check(Pane.GraphCanvas.Focused and not MainForm.EditorPageControlLeft.Visible,
        'hiding the terminal keeps the graph shown and focused');
    end;
    Source;
    HideTerminal('hiding the terminal with Source shown', False);
    Check(C.Text.Focused, 'hiding the terminal with Source shown focuses the editor');
    Check(MenuStates = States, 'Source restores every C++ command state');

    // Effects first, with the real handlers.
    Graph;
    Pane.FocusCanvas;
    NativeKey(Pane.GraphCanvas.Handle, Ord('I'), [ssCtrl, ssShift]);
    NativeKey(Pane.GraphCanvas.Handle, Ord('D'), [ssCtrl]);
    Check((C.Text.Lines[0] = Before) and not C.Text.Modified, 'native Format and Delete Line leave the hidden source unchanged');
    // A state update while the graph is shown must not turn them back on.
    MainForm.cmbCompilers.OnChange(MainForm.cmbCompilers);
    MenuPath('File|Close').Click;
    AwaitSpiderScene(Pane);
    Check((MainForm.Editor = Py) and not MenuPath('Search|Replace').Enabled and
      not MenuPath('Format|Format Current File').Enabled and not MenuPath('Debug|Toggle Breakpoint').Enabled and
      not MenuPath('Edit').Enabled, 'closing a page behind the graph keeps source commands off');
    Source;
    States := MenuStates;
    Check(MenuPath('Search|Replace').Enabled and MenuPath('Debug|Toggle Breakpoint').Enabled and
      MenuPath('Edit').Enabled, 'Source turns the commands of a Python file on');
    Graph; Source;
    Check(MenuStates = States, 'Source restores every Python command state');
    MainForm.OpenFile(Dir + 'hidden.cpp');
    C := MainForm.Editor;

    // Now every shortcut, recorded instead of run. Alt keys belong to the
    // system menu loop and are left out.
    MenuLeaves(MainForm.MainMenu.Items, Items);
    SetLength(Handlers, Items.Count);
    for I := 0 to Items.Count-1 do begin
      Handlers[I] := TMenuItem(Items[I]).OnClick;
      TMenuItem(Items[I]).OnClick := Recorder.Click;
    end;
    try
      Gated := 0; Kept := 0; Wrong := '';
      for I := 0 to Items.Count-1 do begin
        M := TMenuItem(Items[I]);
        if M.ShortCut = 0 then Continue;
        ShortCutToKey(M.ShortCut, Key, Shift);
        if ssAlt in Shift then Continue;
        Top := M;
        while Top.Parent <> MainForm.MainMenu.Items do Top := Top.Parent;
        Name := StringReplace(StringReplace(M.Caption, '&', '', [rfReplaceAll]), '...', '', []);
        Want := (Pos('Edit', StringReplace(Top.Caption, '&', '', [])) = 1) or (Pos('|' + Name + '|', SourceOnly) > 0);
        TMenuItem(MenuPath('View|Spiderweb')).OnClick := nil;
        if not MainForm.EditorPageControlLeft.Visible then Source;
        C.Text.SetFocus;
        if not M.Enabled then Continue; // off in this state without the graph
        // SynEdit answers some keys itself, such as undo and the clipboard.
        InSource := C.Text.Keystrokes.FindShortcut(M.ShortCut) >= 0;
        if not InSource then begin
          Recorder.Last := nil;
          NativeKey(C.Text.Handle, Key, Shift);
          InSource := Recorder.Last = M;
        end;
        Stamp := C.Text.ChangeStamp;
        TButton(Host.FindComponent('SpiderwebGraph')).Click;
        Pane.FocusCanvas;
        Recorder.Last := nil;
        NativeKey(Pane.GraphCanvas.Handle, Key, Shift);
        InGraph := Recorder.Last = M;
        if C.Text.ChangeStamp <> Stamp then Wrong := Wrong + ' [' + Name + ' changed the hidden source]';
        if Want then Inc(Gated) else Inc(Kept);
        if not InSource or (InGraph = Want) then
          Wrong := Wrong + Format(' [%s source=%s graph=%s]', [Name, BoolToStr(InSource, True), BoolToStr(InGraph, True)]);
      end;
    finally
      for I := 0 to Items.Count-1 do TMenuItem(Items[I]).OnClick := Handlers[I];
    end;
    WriteLn(Format('COMMANDS gated=%d kept=%d', [Gated, Kept]));
    Check((Wrong = '') and (Gated >= 30) and (Kept >= 18),
      'each native shortcut works in Source, and only those that need the source are off in Spiderweb' + Wrong);
    Check((C.Text.Lines[0] = Before) and not C.Text.Modified, 'no shortcut changed the hidden source');
    TButton(Host.FindComponent('SpiderwebClose')).Click;
    TSpiderWorker.WaitForShutdown;
  finally Recorder.Free; Items.Free; MainForm.Free; MainForm := nil end;
end;

// The first painted structure is usable before any toolbar, search or result
// control exists. Raw dispatch never runs the LCL's queued calls, so none of
// the later parts can appear while this looks.
procedure TestSpiderFirstUse(const Dir: String);
var Pane: TSpiderPane; C: TSpiderCanvas; M: TMsg; Deadline: QWord; I, X, Y: Integer; R, After: TRect; P: TPoint;
    Bare, Inspected: Boolean; Title: String; Host: TComponent;
begin
  ForceDirectories(Dir);
  TFile.WriteAllText(Dir + 'first.c', 'int first;'#13#10);
  Application.CreateForm(TMainForm, MainForm);
  try
    MainForm.Show;
    Pump;
    MenuPath('File|Close All').Click;
    MainForm.OpenFile(Dir + 'first.c');
    Pump;
    MenuPath('View|Spiderweb').Click;
    Pane := MainForm.FindComponent('StructuralSpiderweb') as TSpiderPane;
    C := Pane.GraphCanvas;
    Deadline := GetTickCount64 + 5000;
    repeat
      if PeekMessageW(@M, 0, 0, 0, PM_REMOVE) then begin TranslateMessage(@M); DispatchMessageW(@M) end
      else Sleep(1);
    until (C.Paints > 0) or (GetTickCount64 >= Deadline);
    Bare := not Pane.ControlsShown;
    for I := 0 to Pane.ComponentCount-1 do
      if (Pane.Components[I] is TButton) or (Pane.Components[I] is TCustomEdit) or
         (Pane.Components[I] is TCustomListView) or (Pane.Components[I] is TCustomComboBox) then
        if TWinControl(Pane.Components[I]).HandleAllocated then Bare := False;
    Host := MainForm.FindComponent('SpiderwebHost');
    for I := 0 to Host.ComponentCount-1 do
      if (Host.Components[I] is TButton) and TButton(Host.Components[I]).HandleAllocated then Bare := False;
    Check((C.Paints > 0) and Bare and (Pane.Scene <> nil) and (Length(Pane.Scene.Nodes) > 2),
      'the structure is painted before any toolbar, grouping, search or result control exists');
    R := C.NodeBox(1);
    P := R.CenterPoint;
    Title := Pane.Scene.Nodes[1].Title;
    SendMessageW(C.Handle, WM_LBUTTONDOWN, MK_LBUTTON, MakeLParam(P.X, P.Y));
    SendMessageW(C.Handle, WM_LBUTTONUP, 0, MakeLParam(P.X, P.Y));
    Inspected := False;
    for I := 0 to Pane.ComponentCount-1 do
      if (Pane.Components[I] is TLabel) and TLabel(Pane.Components[I]).IsVisible and
         (Pos(Title, TLabel(Pane.Components[I]).Caption) > 0) then Inspected := True;
    Check((C.Hit(P.X, P.Y) = 1) and (Pane.SelectionKey = Pane.Scene.Nodes[1].Key) and Inspected,
      'a native click on the first structure selects a node and shows it in the inspector');
    R := C.NodeBox(1);
    P := C.ClientToScreen(R.CenterPoint);
    SendMessageW(C.Handle, WM_MOUSEWHEEL, WPARAM(120 shl 16), MakeLParam(Word(P.X), Word(P.Y)));
    After := C.NodeBox(1);
    Check(After.Width > R.Width, 'the native wheel zooms the first structure');
    X := -1; Y := 0;
    for I := 1 to C.ClientHeight div 8-1 do
      if (X < 0) and (C.Hit(C.ClientWidth div 2, I*8) < 0) then begin X := C.ClientWidth div 2; Y := I*8 end;
    R := C.NodeBox(1);
    SendMessageW(C.Handle, WM_LBUTTONDOWN, MK_LBUTTON, MakeLParam(X, Y));
    SendMessageW(C.Handle, WM_MOUSEMOVE, MK_LBUTTON, MakeLParam(X+40, Y+24));
    SendMessageW(C.Handle, WM_LBUTTONUP, 0, MakeLParam(X+40, Y+24));
    After := C.NodeBox(1);
    Check((X >= 0) and (After.Left-R.Left = 40) and (After.Top-R.Top = 24), 'a native drag pans the first structure');
    Check(not Pane.ControlsShown, 'all of it happened before the other controls');
    Deadline := GetTickCount64 + 5000;
    repeat Application.ProcessMessages; Sleep(1) until Pane.ControlsShown or (GetTickCount64 >= Deadline);
    Check(Pane.ControlsShown, 'the other controls then follow');
    TButton(MainForm.FindComponent('SpiderwebHost').FindComponent('SpiderwebClose')).Click;
    TSpiderWorker.WaitForShutdown;
    // Source returns before any part was shown, as a debugger stop can do.
    MenuPath('View|Spiderweb').Click;
    Host := MainForm.FindComponent('SpiderwebHost');
    Bare := not TButton(Host.FindComponent('SpiderwebSource')).Visible;
    TButton(Host.FindComponent('SpiderwebSource')).Click;
    Check(Bare and TButton(Host.FindComponent('SpiderwebSource')).CanFocus and
      Windows.IsWindowVisible(TButton(Host.FindComponent('SpiderwebGraph')).Handle) and
      Windows.IsWindowVisible(TButton(Host.FindComponent('SpiderwebClose')).Handle),
      'returning to Source at once still shows the Source, Spiderweb and Close buttons');
    TButton(Host.FindComponent('SpiderwebGraph')).Click;
    Pane := MainForm.FindComponent('StructuralSpiderweb') as TSpiderPane;
    Deadline := GetTickCount64 + 5000;
    repeat Application.ProcessMessages; Sleep(1) until Pane.ControlsShown or (GetTickCount64 >= Deadline);
    Check(Pane.ControlsShown, 'reopening that graph shows its remaining controls');
    TButton(Host.FindComponent('SpiderwebClose')).Click;
    TSpiderWorker.WaitForShutdown;
  finally MainForm.Free; MainForm := nil end;
end;

// Refresh, leave while the worker still holds the preview, and return. The
// dropped captures must start again without another Refresh.
procedure TestSpiderInterruptedRefresh(const Dir: String);
var Gate: TPaneGate; Pane: TSpiderPane; Host: TComponent; Round, Old: Integer; Deadline: QWord; Hits: TListView;

  function Settles: Boolean;
  begin
    Deadline := GetTickCount64 + 5000;
    repeat
      Application.ProcessMessages;
      if (Pane.Scene <> nil) and not Pane.Scene.Preview then Exit(True);
      Sleep(1);
    until GetTickCount64 >= Deadline;
    Result := False;
  end;

  procedure PumpFor(Ms: Integer);
  begin
    Deadline := GetTickCount64 + QWord(Ms);
    repeat Application.ProcessMessages; Sleep(1) until GetTickCount64 >= Deadline;
  end;

begin
  ForceDirectories(Dir);
  TFile.WriteAllText(Dir + 'refresh.c', 'int refresh;'#13#10);
  Gate := TPaneGate.Create;
  SpiderPaneObserver := Gate.Observe;
  Application.CreateForm(TMainForm, MainForm);
  try
    MainForm.Show;
    Pump;
    MenuPath('File|Close All').Click;
    MainForm.OpenFile(Dir + 'refresh.c');
    MenuPath('View|Spiderweb').Click;
    Pane := MainForm.FindComponent('StructuralSpiderweb') as TSpiderPane;
    Host := MainForm.FindComponent('SpiderwebHost');
    Check(Settles, 'the graph settles before an interrupted refresh');
    Old := Pane.Epoch;
    TButton(Host.FindComponent('SpiderwebSource')).Click;
    PumpFor(50);
    TButton(Host.FindComponent('SpiderwebGraph')).Click;
    Check((Pane.Epoch = Old) and (Pane.Scene <> nil) and not Pane.Scene.Preview,
      'returning to a settled graph keeps its scene and starts no refresh');
    for Round := 1 to 3 do begin
      Gate.Arm(scBuild, Pane.Epoch);
      SpiderButton(Pane, 5).Click;
      Deadline := GetTickCount64 + 5000;
      while (Gate.Arrived.WaitFor(0) <> wrSignaled) and (GetTickCount64 < Deadline) do begin
        Application.ProcessMessages; Sleep(1);
      end;
      PumpFor(300); // the settled capture waits behind the held preview
      TButton(Host.FindComponent('SpiderwebSource')).Click;
      Gate.Resume.SetEvent;
      PumpFor(100);
      TButton(Host.FindComponent('SpiderwebGraph')).Click;
      Check((Gate.Fired <> 0) and Settles and (Gate.Ready = 0),
        Format('round %d: a refresh interrupted by Source starts again on return', [Round]));
    end;
    // A recreated native window gets its accessible name back.
    Hits := TListView(Pane.FindComponent('SpiderwebResults'));
    PumpFor(100);
    Check(MsaaName(Hits) = 'Spiderweb results', 'the result list has its accessible name');
    RecreateWnd(Hits);
    Hits.HandleNeeded;
    Pane.GraphCanvas.Invalidate;
    PumpFor(100);
    Check(MsaaName(Hits) = 'Spiderweb results', 'a recreated result list gets its accessible name back');
    TButton(Host.FindComponent('SpiderwebClose')).Click;
    TSpiderWorker.WaitForShutdown;
  finally
    Gate.Resume.SetEvent;
    SpiderPaneObserver := nil;
    MainForm.Free; MainForm := nil;
    TSpiderWorker.WaitForShutdown;
    Gate.Free;
  end;
end;

procedure TestSpiderInteraction(Pane: TSpiderPane; const Py: String);
const
  Long = 'a_module_name_far_longer_than_any_projected_node_box_can_show_0001.py';
  Second = 'aa_second.py';
var C: TSpiderCanvasAccess; Scene: TSpiderScene; Full, Partial: Graphics.TBitmap;
    I, J, X, Y, T, Mid, Group, Low1, High1, Crossings, Both, Bad, Shift, Count: Integer;
    A, B, D, E, Before, PinBox: TRect; Key: Word; OK, Drawn: Boolean; Keys: TStringList; Tops: array of TRect;
    PinKey, Name, Missing: String; Control: TWinControl; R: TRect; Search: TEdit; Hits: TListView;

  procedure Press(Value: Word; State: TShiftState = []);
  begin
    Key := Value;
    C.KeyDown(Key,State);
  end;

  procedure NativeKey(Value: Word);
  begin
    PostMessage(C.Handle,WM_KEYDOWN,Value,1);
    PostMessage(C.Handle,WM_KEYUP,Value,LPARAM($C0000001));
    Application.ProcessMessages;
  end;

  procedure Snapshot;
  var K: Integer;
  begin
    Keys.Clear;
    SetLength(Tops,Length(Pane.Scene.Nodes));
    for K := 0 to High(Tops) do begin
      Keys.Add(Pane.Scene.Nodes[K].Key);
      Tops[K] := Pane.Scene.Nodes[K].Bounds;
    end;
  end;

  // Every node kept from the snapshot stays in its column and moves by at
  // most Rows rows.
  function Stable(Rows: Integer): Boolean;
  var K, N, Kept: Integer; W: TRect;
  begin
    Result := True;
    Kept := 0;
    for K := 0 to High(Pane.Scene.Nodes) do begin
      N := Keys.IndexOf(Pane.Scene.Nodes[K].Key);
      if N < 0 then Continue;
      Inc(Kept);
      W := Pane.Scene.Nodes[K].Bounds;
      Result := Result and (W.Left = Tops[N].Left) and (Abs(W.Top-Tops[N].Top) <= 45*Rows);
    end;
    Result := Result and (Kept = Keys.Count);
  end;

begin
  C := TSpiderCanvasAccess(Pane.GraphCanvas);
  Search := TEdit(Pane.FindComponent('SpiderwebSearch'));
  Hits := TListView(Pane.FindComponent('SpiderwebResults'));
  Full := Graphics.TBitmap.Create;
  Partial := Graphics.TBitmap.Create;
  Keys := TStringList.Create;
  Keys.CaseSensitive := True;
  try
    C.SetFocus;
    SpiderButton(Pane,8).Click;
    Press(VK_ESCAPE);
    C.Update;
    T := C.Scale96ToForm(3);

    // Drag one group across the others so unrelated edges must cross.
    Group := SpiderNamed(Pane,'G0');
    Check(Group > 0,'crossing fixture has a group to move');
    // Half a column gap to the right puts its trunk across their last runs.
    A := C.NodeBox(Group);
    B := C.NodeBox(Pane.Scene.Nodes[Group].Parent);
    X := (A.Left+A.Right) div 2;
    Y := (A.Top+A.Bottom) div 2;
    Low1 := A.Bottom;
    for I := 1 to High(Pane.Scene.Nodes) do Low1 := Max(Low1,C.NodeBox(I).Bottom);
    C.MouseDown(mbLeft,[],X,Y);
    C.MouseMove([ssLeft],X+(A.Left-B.Right) div 2,Low1);
    C.MouseUp(mbLeft,[],X+(A.Left-B.Right) div 2,Low1);
    Press(VK_ESCAPE);
    A := C.NodeBox(Group);
    C.ZoomAt((B.Right+A.Left) div 2,A.Top-A.Height*3,3);
    C.Update;
    GrabSpider(C,Full);
    Scene := Pane.Scene;
    Crossings := 0; OK := True; Drawn := True; Low1 := -1; High1 := -1; R := Rect(0,0,0,0);
    for I := 1 to High(Scene.Nodes) do
      for J := 1 to High(Scene.Nodes) do begin
        if Scene.Nodes[I].Parent = Scene.Nodes[J].Parent then Continue;
        // Vertical run of I against the final horizontal run of J.
        A := C.NodeBox(Scene.Nodes[I].Parent); B := C.NodeBox(I);
        D := C.NodeBox(Scene.Nodes[J].Parent); E := C.NodeBox(J);
        X := (A.Right+B.Left) div 2;
        Y := (E.Top+E.Bottom) div 2;
        Mid := (D.Right+E.Left) div 2;
        if (X <= Min(Mid,E.Left)+2*T) or (X >= Max(Mid,E.Left)-2*T) or
           (Y <= Min((A.Top+A.Bottom) div 2,(B.Top+B.Bottom) div 2)+2*T) or
           (Y >= Max((A.Top+A.Bottom) div 2,(B.Top+B.Bottom) div 2)-2*T) or
           (X < 0) or (Y < 0) or (X >= C.ClientWidth) or (Y >= C.ClientHeight) or
           (SpiderOracle(C,Scene,X,Y) >= 0) then Continue;
        Inc(Crossings);
        OK := OK and (C.Hit(X,Y) = SpiderOracle(C,Scene,X,Y)) and (C.Hit(X,Y,False) = C.Hit(X,Y)) and
          (C.Hit(X,Y) <= -Max(I,J)-1);
        Drawn := Drawn and (ColorToRGB(Full.Canvas.Pixels[X,Y]) <> ColorToRGB(Pane.Color));
        if (Low1 < 0) and (SpiderOracle(C,Scene,X,Y-T-2) < -1) and (SpiderOracle(C,Scene,X-T-2,Y) < -1) and
           (SpiderOracle(C,Scene,X,Y-T-2) <> SpiderOracle(C,Scene,X-T-2,Y)) then begin
          Low1 := I; High1 := J;
          R := Rect(X,Y,X,Y);
        end;
      end;
    WriteLn(Format('CROSSING points=%d arms=%d,%d',[Crossings,Low1,High1]));
    Check((Crossings > 0) and OK,'every edge crossing hits the front edge, as the brute-force oracle does');
    Check((Crossings > 0) and Drawn,'every edge crossing is painted');
    Bad := 0;
    for X := 0 to (C.ClientWidth-1) div 7 do
      for Y := 0 to (C.ClientHeight-1) div 7 do
        if C.Hit(X*7,Y*7) <> SpiderOracle(C,Scene,X*7,Y*7) then Inc(Bad);
    Check(Bad = 0,Format('indexed hits equal the oracle across the crossed canvas (%d differ)',[Bad]));
    if Low1 > 0 then begin
      I := -SpiderOracle(C,Scene,R.Left,R.Top-T-2)-1;
      J := -SpiderOracle(C,Scene,R.Left-T-2,R.Top)-1;
      C.MouseMove([],R.Left,R.Top-T-2);
      C.MouseDown(mbLeft,[],R.Left,R.Top-T-2);
      C.MouseUp(mbLeft,[],R.Left,R.Top-T-2);
      OK := (C.SelectedEdge = I) and (Pane.SelectionKey = Scene.Nodes[I].Key);
      C.MouseDown(mbLeft,[],R.Left-T-2,R.Top);
      C.MouseUp(mbLeft,[],R.Left-T-2,R.Top);
      OK := OK and (C.SelectedEdge = J) and (Pane.SelectionKey = Scene.Nodes[J].Key) and (I <> J);
    end else OK := False;
    Check(OK,'each arm beside a crossing selects its own edge and member');

    // An edge that spans the view with both of its nodes outside it.
    A := C.NodeBox(Pane.Scene.Nodes[Group].Parent);
    B := C.NodeBox(Group);
    C.Pan(C.ClientWidth div 2-(A.Right+B.Left) div 2,C.ClientHeight div 2-(A.Top+B.Bottom) div 2);
    Press(VK_ESCAPE);
    C.Update;
    GrabSpider(C,Full);
    Both := 0; OK := True;
    for I := 1 to High(Scene.Nodes) do begin
      A := C.NodeBox(Scene.Nodes[I].Parent);
      B := C.NodeBox(I);
      if IntersectRect(R,A,C.ClientRect) or IntersectRect(R,B,C.ClientRect) then Continue;
      X := (A.Right+B.Left) div 2;
      if (X < 0) or (X >= C.ClientWidth) then Continue;
      Low1 := Min((A.Top+A.Bottom) div 2,(B.Top+B.Bottom) div 2);
      High1 := Max((A.Top+A.Bottom) div 2,(B.Top+B.Bottom) div 2);
      if (Low1 >= 0) or (High1 < C.ClientHeight) then Continue;
      Inc(Both);
      Y := C.ClientHeight div 2;
      OK := OK and (ColorToRGB(Full.Canvas.Pixels[X,Y]) <> ColorToRGB(Pane.Color)) and
        (C.Hit(X,Y) = SpiderOracle(C,Scene,X,Y)) and (C.Hit(X,Y) < -1);
    end;
    WriteLn('CLIPPING spanning_edges=',Both);
    Check((Both > 0) and OK,'edges crossing the view stay painted and selectable with both nodes outside it');

    // Windows clips a partial repaint. It must match the full one.
    SpiderButton(Pane,8).Click;
    C.Repaint;
    GrabSpider(C,Full);
    A := C.NodeBox(SpiderNamed(Pane,'G4'));
    R := Rect(A.Left+A.Width div 3,A.Top-A.Height,A.Right+C.Scale96ToForm(30),A.Top+A.Height div 2);
    Windows.InvalidateRect(C.Handle,@R,False);
    C.Update;
    GrabSpider(C,Partial);
    Bad := SamePixels(Full,Partial);
    Check(Bad = 0,Format('a partial repaint through a node and its edges matches the full paint (%d pixels differ)',[Bad]));

    // A pinned node keeps its place while an inventory change moves rows.
    Group := SpiderNamed(Pane,'G9');
    Check(Group > 0,'stability fixture has a group to pin');
    PinKey := Pane.Scene.Nodes[Group].Key;
    Pane.SelectIndex(Group); // may pan to show it
    A := C.NodeBox(Group);
    Press(VK_DOWN,[ssShift]);
    Press(VK_RIGHT,[ssShift]);
    B := C.NodeBox(Group);
    Check((B.Left > A.Left) and (B.Top > A.Top) and (Pos('pinned',TWinControl(C).Caption) > 0),
      'Shift+arrows move and pin the selected node and its accessible text says so');
    Press(VK_ESCAPE);
    PinBox := C.NodeBox(Group);
    Snapshot;
    TFile.WriteAllText(Py+'\m0\'+Long,'x = 1'#10);
    OK := AwaitMember(Pane,Long,True);
    Check(OK and Stable(1),'adding a file moves no other node by more than one row or out of its column');
    I := SpiderNode(Pane,PinKey);
    if I >= 0 then R := C.NodeBox(I) else R := Rect(0,0,0,0);
    Check((I >= 0) and EqualRect(R,PinBox),'a pinned node keeps its exact place through the inventory change');

    // Label text ends inside its box.
    I := SpiderNamed(Pane,Long);
    Pane.SelectIndex(I);
    Press(VK_END);
    C.Repaint;
    GrabSpider(C,Full);
    B := C.NodeBox(I);
    Count := 0;
    for X := B.Left+4 to B.Right-4 do
      if ColorToRGB(Full.Canvas.Pixels[X,(B.Top+B.Bottom) div 2]) <> ColorToRGB(Full.Canvas.Pixels[B.Left+3,B.Top+4]) then Inc(Count);
    Bad := 0;
    for X := B.Right+2 to Min(C.ClientWidth-4,B.Right+C.Scale96ToForm(60)) do
      for Y := B.Top+3 to B.Bottom-3 do
        if ColorToRGB(Full.Canvas.Pixels[X,Y]) <> ColorToRGB(Pane.Color) then Inc(Bad);
    Check((I > 0) and (Count > 5) and (Bad = 0),
      Format('a long label is cut inside its node (%d ink inside, %d outside)',[Count,Bad]));

    // The camera follows the selected node when rows above it change.
    I := SpiderNamed(Pane,'G5');
    Pane.SelectIndex(I);
    PinKey := Pane.SelectionKey;
    Before := C.NodeBox(I);
    Snapshot;
    TFile.WriteAllText(Py+'\m0\'+Second,'x = 1'#10);
    OK := AwaitMember(Pane,Second,True) and Stable(1);
    I := SpiderNode(Pane,PinKey);
    R := C.NodeBox(I);
    Shift := Abs(R.Top-Before.Top)+Abs(R.Left-Before.Left);
    Check(OK and (Pane.SelectionKey = PinKey) and (Shift <= 1),
      Format('the selected node stays under the camera through a refresh (%d px)',[Shift]));
    Sysutils.DeleteFile(Py+'\m0\'+Second);
    Check(AwaitMember(Pane,Second,False) and Stable(0),'removing the file restores the exact previous layout');
    Snapshot;
    SpiderButton(Pane,5).Click;
    Check(AwaitMember(Pane,Second,False) and Stable(0),'Refresh reproduces every node position');

    // Pins belong to one projection and survive a visit to another.
    I := SpiderNamed(Pane,'G9');
    PinKey := Pane.Scene.Nodes[I].Key;
    PinBox := C.NodeBox(I);
    Pane.SelectIndex(I);
    SpiderButton(Pane,2).Click;
    OK := AwaitSpiderView(Pane,PinKey,'');
    A := C.NodeBox(0);
    OK := OK and (Pane.Scene.Nodes[0].Key = PinKey) and (Pos('pinned',TWinControl(C).Caption) = 0);
    SpiderButton(Pane,6).Click;
    OK := OK and AwaitSpiderView(Pane,'','');
    I := SpiderNode(Pane,PinKey);
    Check(OK and (I > 0) and (C.NodeBox(I).Width = PinBox.Width) and (Pos('pinned',TWinControl(C).Caption) > 0),
      'a pin applies in its own scope and survives Explore and Back');
    Press(VK_HOME);
    C.ZoomAt(C.ClientWidth div 2,C.ClientHeight div 2,1.2);
    PinBox := C.NodeBox(I); // a moved node may round to one pixel more or less
    SpiderButton(Pane,8).Click;
    C.Update;
    I := SpiderNode(Pane,PinKey);
    OK := (I > 0) and (Pos('pinned',TWinControl(C).Caption) = 0);
    J := SpiderNamed(Pane,'G8');
    Check(OK and (C.NodeBox(I).Left = C.NodeBox(J).Left) and (Abs(C.NodeBox(I).Width-PinBox.Width) <= 1),
      Format('Reset layout releases every pin and keeps the zoom (width %d, then %d)',[PinBox.Width,C.NodeBox(I).Width]));
    C.Pan(-20*C.ClientWidth,0);
    SpiderButton(Pane,8).Click;
    Check(IntersectRect(R,C.NodeBox(0),C.ClientRect),'Reset layout brings the graph back when none of it is in view');

    // Native key messages reach the canvas through the LCL dispatch.
    C.SetFocus;
    NativeKey(VK_ESCAPE);
    NativeKey(VK_DOWN);
    OK := Pane.SelectionKey = Pane.Scene.Nodes[0].Key;
    NativeKey(VK_RIGHT);
    OK := OK and (Pane.Scene.Nodes[SpiderNode(Pane,Pane.SelectionKey)].Parent = 0);
    NativeKey(VK_SPACE);
    OK := OK and (C.SelectedEdge = SpiderNode(Pane,Pane.SelectionKey)) and C.Focused;
    Check(OK,'native arrow and Space messages select a member and its edge');
    A := C.NodeBox(0);
    Press(VK_RIGHT,[ssCtrl]);
    B := C.NodeBox(0);
    Check((B.Left = A.Left-C.ClientWidth div 8) and (B.Top = A.Top),'Ctrl+arrow pans the view');
    Press(VK_HOME);

    // Tab reaches every enabled control of the pane.
    Missing := '';
    Keys.Clear;
    Control := C;
    for I := 1 to 200 do begin
      Control := TPaneAccess(MainForm).FindNextControl(Control,True,True,False);
      if (Control = nil) or (Control = C) then Break;
      if Pane.IsParentOf(Control) then Keys.Add(IntToStr(PtrInt(Control)));
    end;
    for I := 0 to Pane.ComponentCount-1 do
      if (Pane.Components[I] is TWinControl) and TWinControl(Pane.Components[I]).TabStop and
         TWinControl(Pane.Components[I]).CanFocus and (Pane.Components[I] <> C) and
         (Keys.IndexOf(IntToStr(PtrInt(Pane.Components[I]))) < 0) then
        Missing := Missing + ' ' + Pane.Components[I].ClassName;
    Check((Keys.Count >= 10) and (Missing = ''),Format('Tab reaches the %d other pane controls%s',[Keys.Count,Missing]));

    // Names that Windows reports to assistive tools.
    Name := MsaaName(C);
    WriteLn('ACCESSIBLE canvas=',Name);
    WriteLn('ACCESSIBLE search=',MsaaName(Search),' results=',MsaaName(Hits),' grouping=',MsaaName(SpiderGroupingBox(Pane)));
    Check((Pos(Pane.Scene.Nodes[SpiderNode(Pane,Pane.SelectionKey)].Title,Name) > 0) and (Pos(':\',Name) = 0),
      'the canvas reports its selection through MSAA without a full path');
    Check((MsaaName(Search) <> '') and (MsaaName(Hits) <> '') and (MsaaName(SpiderGroupingBox(Pane)) <> ''),
      'search, results and grouping report names through MSAA');
    Check((Search.Text = '') and (Search.TextHint <> ''),'the search field starts empty behind its prompt');
  finally
    Keys.Free;
    Partial.Free;
    Full.Free;
  end;
end;

// Toolbar captions, search and result rows fit the pane at its current size.
procedure CheckSpiderFit(Pane: TSpiderPane; const State: String);
var I, Buttons: Integer; OK: Boolean; B: TButton; Hits: TListView; Measure: TBitmap; Need: Integer;
begin
  Measure := Graphics.TBitmap.Create;
  try
    OK := True;
    Buttons := 0;
    for I := 0 to Pane.ComponentCount-1 do begin
      if not (Pane.Components[I] is TButton) then Continue;
      B := TButton(Pane.Components[I]);
      Inc(Buttons);
      Measure.Canvas.Font.Assign(B.Font);
      Measure.Canvas.Font.PixelsPerInch := B.Font.PixelsPerInch;
      Need := Measure.Canvas.TextWidth(B.Caption);
      if (B.ClientWidth < Need+4) or (B.Left < 0) or (B.Left+B.Width > B.Parent.ClientWidth) or
         (B.Top+B.Height > B.Parent.ClientHeight) then begin
        OK := False;
        WriteLn(Format('FIT button "%s" width=%d text=%d right=%d of %d bottom=%d of %d',[B.Caption,B.ClientWidth,Need,
          B.Left+B.Width,B.Parent.ClientWidth,B.Top+B.Height,B.Parent.ClientHeight]));
      end;
    end;
    Check(OK and (Buttons = 10),State+' toolbar captions fit their buttons and the pane');
    Hits := TListView(Pane.FindComponent('SpiderwebResults'));
    WriteLn(Format('FIT %s list=%dx%d rows=%d pane=%dx%d',[State,Hits.Width,Hits.Height,Hits.VisibleRowCount,Pane.Width,Pane.Height]));
    Check((Hits.VisibleRowCount >= 3) and (TEdit(Pane.FindComponent('SpiderwebSearch')).Text = ''),
      State+' keeps at least three result rows and an empty search field');
  finally Measure.Free end;
end;
// The composed window, including controls whose theme paints them itself.
procedure CaptureSpiderWindow(Image: Graphics.TBitmap; const Path: String);
type TPrint = function(Wnd: HWND; DC: HDC; Flags: UINT): BOOL; stdcall;
var Print: TPrint; Colors: TStringList; X, Y: Integer;
begin
  Print := TPrint(GetProcAddress(GetModuleHandle(user32),'PrintWindow'));
  Pump;
  Image.PixelFormat := pf32bit;
  Image.SetSize(MainForm.Width,MainForm.Height);
  Image.Canvas.FillRect(0,0,Image.Width,Image.Height);
  if not Print(MainForm.Handle,Image.Canvas.Handle,2) then RaiseLastOSError;
  Image.Canvas.Changed;
  Image.SaveToFile(Path);
  Colors := TStringList.Create;
  try
    Colors.Sorted := True;
    Colors.Duplicates := dupIgnore;
    for X := 0 to (Image.Width-1) div 16 do
      for Y := 0 to (Image.Height-1) div 16 do Colors.Add(IntToStr(Image.Canvas.Pixels[X*16,Y*16]));
    Check(Colors.Count >= 8,Format('window capture holds an image (%d sampled colors)',[Colors.Count]));
  finally Colors.Free end;
end;
procedure TestSpiderStyles(Pane: TSpiderPane; const Dir: String);
const PPI: array[0..2] of Integer = (96,144,192);
var I,J,X,Y,Old,BeforeWidth: Integer; Light: TColor;
    C: TSpiderCanvasAccess; Image: Graphics.TBitmap; Key: Word; OK: Boolean;
begin
  C := TSpiderCanvasAccess(Pane.GraphCanvas);
  Old := MainForm.PixelsPerInch;
  Light := clNone;
  Image := Graphics.TBitmap.Create;
  try
    for J := 0 to 1 do begin
      if J=0 then MenuPath('View|Lapis++ Light').Click
      else MenuPath('View|Lapis++ Dark').Click;
      Pump;
      if J=0 then Light := Pane.Color;
      BeforeWidth := 0;
      for I := 0 to 2 do begin
        MainForm.AutoAdjustLayout(lapAutoAdjustForDPI,MainForm.PixelsPerInch,PPI[I],
          MainForm.Width,MainForm.Width);
        MainForm.SetBounds(0,0,1920,1080);
        Pump;
        Key := VK_ESCAPE; C.KeyDown(Key,[]);
        Key := VK_DOWN; C.KeyDown(Key,[]);
        Key := VK_END; C.KeyDown(Key,[]);
        C.Update;
        OK := (MainForm.PixelsPerInch=PPI[I]) and ((J=0) or (Pane.Color<>Light)) and
          (C.NodeBox(0).Right-C.NodeBox(0).Left>BeforeWidth);
        BeforeWidth := C.NodeBox(0).Right-C.NodeBox(0).Left;
        for X := 0 to 63 do
          for Y := 0 to 31 do
            OK := OK and (C.Hit(X*C.ClientWidth div 64,Y*C.ClientHeight div 32) =
              C.Hit(X*C.ClientWidth div 64,Y*C.ClientHeight div 32,False));
        Check(OK,Format('palette %d target DPI %d actual %d root width %d and indexed hits',
          [J,PPI[I],MainForm.PixelsPerInch,BeforeWidth]));
        CheckSpiderFit(Pane,Format('palette %d DPI %d',[J,PPI[I]]));
        CaptureSpiderWindow(Image,Dir+Format('style-%d-%d.bmp',[J,PPI[I]]));
      end;
    end;
  finally
    Image.Free;
    MainForm.AutoAdjustLayout(lapAutoAdjustForDPI,MainForm.PixelsPerInch,Old,MainForm.Width,MainForm.Width);
    MenuPath('View|Lapis++ Light').Click;
  end;
end;

// Diagnostic attribution only. Time between removed messages includes all
// nested calls. The acceptance check measures the full pump independently.
var PaintHook: HHOOK; LastDispatch: Double; PriorMessage: TMsg; Tracking: Boolean;

function UsefulScene(S: TSpiderScene): Boolean;
var R, K, Count, WithChild: Integer;
begin
  Count := 0; WithChild := 0;
  for R := 0 to High(S.Nodes) do
    if S.Nodes[R].Parent = 0 then begin
      Inc(Count);
      for K := 0 to High(S.Nodes) do
        if S.Nodes[K].Parent = R then begin Inc(WithChild); Break end;
    end;
  Result := (S.RootCount = 3) and (Count = 3) and (WithChild = 3);
end;

// The first useful scene is noted at the first message fetch after the canvas
// painted it, so the time is never earlier than the paint itself.
// The full interface is ready once every control exists and none of them has
// anything left to paint.
var WatchedPane: TSpiderPane; WatchedPaints: QWord; UsefulAt, ReadyAt: Double;

procedure NoteReady;
var I: Integer; C: TWinControl; Host: TComponent;
begin
  if (WatchedPane = nil) or (ReadyAt >= 0) or not WatchedPane.ControlsShown then Exit;
  for I := 0 to WatchedPane.ComponentCount-1 do
    if WatchedPane.Components[I] is TWinControl then begin
      C := TWinControl(WatchedPane.Components[I]);
      if C.HandleAllocated and Windows.IsWindowVisible(C.Handle) and
         Windows.GetUpdateRect(C.Handle, nil, False) then Exit;
    end;
  Host := MainForm.FindComponent('SpiderwebHost');
  for I := 0 to Host.ComponentCount-1 do
    if Host.Components[I] is TWinControl then begin
      C := TWinControl(Host.Components[I]);
      if C.HandleAllocated and Windows.IsWindowVisible(C.Handle) and
         Windows.GetUpdateRect(C.Handle, nil, False) then Exit;
    end;
  ReadyAt := PaintClock;
end;

function TrackPaintMessage(Code: Integer; W: WPARAM; L: LPARAM): LRESULT; stdcall;
var Control: TWinControl; T: Double;
begin
  if (WatchedPane <> nil) and (UsefulAt < 0) and (WatchedPane.GraphCanvas.Paints <> WatchedPaints) then begin
    T := PaintClock;
    WatchedPaints := WatchedPane.GraphCanvas.Paints;
    if (WatchedPane.Scene <> nil) and UsefulScene(WatchedPane.Scene) then UsefulAt := T;
  end;
  NoteReady;
  if Tracking and (Code = HC_ACTION) and (W = PM_REMOVE) then begin
    T := PaintClock;
    if (LastDispatch>0) and (T-LastDispatch>30) then begin
      Control := FindControl(PriorMessage.hwnd);
      if Control<>nil then WriteLn('SLOW dispatch ',PriorMessage.message,' ',Control.ClassName,' ',Control.Name,' ms=',T-LastDispatch:0:3)
      else WriteLn('SLOW other ',PriorMessage.message,' ms=',T-LastDispatch:0:3);
    end;
    LastDispatch := T;
    PriorMessage := PMsg(L)^;
  end;
  Result := CallNextHookEx(PaintHook,Code,W,L);
end;

type
  // The longest time a window leaves another thread's message unanswered. That
  // is a stall as input sees it, wherever the UI thread spends the time.
  TStallProbe = class(TThread)
  private
    FWnd: HWND;
    FWorst: Int64;
  protected
    procedure Execute; override;
  public
    constructor Create(Wnd: HWND);
    function TakeWorst: Double;
  end;

constructor TStallProbe.Create(Wnd: HWND);
begin
  FWnd := Wnd;
  inherited Create(False);
  Priority := tpTimeCritical;
end;

procedure TStallProbe.Execute;
var A, B: Int64; Reply: PtrUInt;
begin
  while not Terminated do begin
    QueryPerformanceCounter(A);
    SendMessageTimeoutW(FWnd,WM_NULL,0,0,SMTO_NORMAL,5000,Reply);
    QueryPerformanceCounter(B);
    if B-A > FWorst then FWorst := B-A;
    Sleep(1);
  end;
end;

function TStallProbe.TakeWorst: Double;
var F: Int64;
begin
  QueryPerformanceFrequency(F);
  Result := InterlockedExchange64(FWorst,0)*1000.0/F;
end;

// First useful structural paint and first settled projection, timed from the
// View > Spiderweb command to a painted scene, 20 openings per fixture size.
// A useful scene represents all three roots, each with at least one placed
// member, and carries its in-progress flag while it is a preview.
procedure TestSpiderFirstPaint(const Dir: String);
const
  Sizes: array[0..2] of Integer = (50, 1000, 10000);
  FirstBudget: array[0..2] of Double = (150, 300, 600);
  SettledBudget: array[0..2] of Double = (300, 750, 1500);
  Openings = 20;
var Size, Opening, I, N, PyFiles, Units: Integer; Base, Py, Dev, Template, Text: String;
    Pane: TSpiderPane; Started, T, FirstAt, SettledAt: Double; First, Settled, Ready: array of Double; Native, LongestNative: Double;
    Scene: TSpiderScene; Useful, Selected, Flagged: Boolean; Deadline: QWord; Key: Word;
    Canvas: TSpiderCanvasAccess; Coverage: TLabel; Body: TStringBuilder; Phases: TPaintPhases; Hits: TListView; Listed: Boolean;
    LongestTick, PumpStart, MaxPump, RunPump, CommandMs, CheckedAt, ClosedAt, ReapedAt: Double;
    Dummy: THandle; NowTick: QWord; Waiting: TMsg; DarkImage: Graphics.TBitmap; Probe: TStallProbe; Stall, LongestStall: Double;

  function CoverageLabel: TLabel;
  var K: Integer;
  begin
    for K := 0 to Pane.ComponentCount-1 do
      if (Pane.Components[K] is TLabel) and (Pos('Snapshot', TLabel(Pane.Components[K]).Caption) = 1) then
        Exit(TLabel(Pane.Components[K]));
    Result := nil;
  end;

begin
  Phases := TPaintPhases.Create;
  PaintHook := SetWindowsHookExW(WH_GETMESSAGE,@TrackPaintMessage,0,GetCurrentThreadId);
  SpiderPaneObserver := Phases.Observe;
  try
  for Size := 0 to High(Sizes) do begin
    N := Sizes[Size];
    // A fourth argument with a file count runs only that fixture size.
    if (ParamStr(4) <> '') and (ParamStr(4) <> 'all') and (ParamStr(4) <> IntToStr(N)) then Continue;
    PyFiles := N div 10;
    Units := N - PyFiles;
    Base := Dir + 'paint' + IntToStr(N) + '\';
    Py := Base + 'py';
    ForceDirectories(Py);
    for I := 0 to 9 do ForceDirectories(Py + '\m' + IntToStr(I));
    for I := 1 to PyFiles do
      TFile.WriteAllText(Py + Format('\m%d\mod%d.py', [I mod 10, I]), 'x = 1'#10);
    Template := TFile.ReadAllText('tests\toolchain\devproject\LegacyProject.dev');
    Template := Copy(Template, 1, Pos('[Unit1]', Template) - 1);
    Text := 'Folders=';
    for I := 0 to 9 do begin
      if I > 0 then Text := Text + ',';
      Text := Text + 'G' + IntToStr(I);
    end;
    Template := StringReplace(Template, #10'Folders=', #10 + Text, []);
    Template := StringReplace(Template, 'UnitCount=4', 'UnitCount=' + IntToStr(Units), []);
    Body := TStringBuilder.Create;
    try
      Body.Append(Template);
      for I := 1 to Units do begin
        Text := Base + Format('src\g%d\f%d.cpp', [I mod 10, I]);
        ForceDirectories(ExtractFileDir(Text));
        TFile.WriteAllText(Text, 'int f;'#13#10);
        Body.Append(Format('[Unit%d]'#13#10'FileName=src\g%d\f%d.cpp'#13#10'Folder=G%d'#13#10'Compile=1'#13#10#13#10,
          [I, I mod 10, I, I mod 10]));
      end;
      Dev := Base + 'paint.dev';
      TFile.WriteAllText(Dev, Body.ToString);
    finally Body.Free end;

    SetLength(First, Openings);
    SetLength(Settled, Openings);
    SetLength(Ready, Openings);
    LongestNative := 0;
    Application.CreateForm(TMainForm, MainForm);
    try
      MainForm.Show;
      Pump;
      MenuPath('File|Close All').Click;
      MainForm.OpenFile(Dev);
      MainForm.OpenPythonFolder(Py);
      Check(AwaitPythonFiles(Py, PyFiles), Format('paint fixture %d lists its Python files', [N]));
      MainForm.OpenFile('');
      Useful := True; Selected := True; Flagged := True; Listed := True; LongestTick := 0;
      RunPump := 0;
      LongestStall := 0;
      Probe := TStallProbe.Create(MainForm.Handle);
      try
      for Opening := 0 to Openings-1 do begin
        // The last style opening starts in the dark theme.
        if (Opening = Openings-1) and (ParamStr(5) = 'styles') then MenuPath('View|Lapis++ Dark').Click;
        Pump;
        // Answer a send that began during the previous teardown before timing.
        Windows.PeekMessageW(@Waiting,0,0,0,PM_NOREMOVE);
        Sleep(3);
        Windows.PeekMessageW(@Waiting,0,0,0,PM_NOREMOVE);
        Probe.TakeWorst;
        Phases.Reset;
        Started := PaintClock;
        MenuPath('View|Spiderweb').Click;
        CommandMs := PaintClock-Started;
        WriteLn(Format('OPEN files=%d opening=%d command_ms=%.3f',[N,Opening+1,CommandMs]));
        Pane := MainForm.FindComponent('StructuralSpiderweb') as TSpiderPane;
        Canvas := TSpiderCanvasAccess(Pane.GraphCanvas);
        UsefulAt := -1; ReadyAt := -1; WatchedPaints := 0; WatchedPane := Pane;
        Pane.LongestTick := 0; Pane.LongestStep := 0; Pane.LongestTake := 0; Pane.LongestFill := 0;
        FirstAt := -1; SettledAt := -1;
        MaxPump := 0;
        Deadline := GetTickCount64 + 20000;
        repeat
          LastDispatch := 0;
          Tracking := True;
          PumpStart := PaintClock;
          Application.ProcessMessages;
          // The IDE's loop fetches messages between its last dispatch and a paint.
          Windows.PeekMessageW(@Waiting,0,0,0,PM_NOREMOVE);
          Pane.GraphCanvas.Update;
          Windows.PeekMessageW(@Waiting,0,0,0,PM_NOREMOVE);
          TListView(Pane.FindComponent('SpiderwebResults')).Update;
          T := PaintClock - PumpStart;
          Tracking := False;
          LastDispatch := 0;
          if T > MaxPump then MaxPump := T;
          Scene := Pane.Scene;
          if (Scene <> nil) and (Pane.GraphCanvas.Paints > 0) then begin
            T := PaintClock;
            if (FirstAt < 0) and UsefulScene(Scene) then begin
              FirstAt := T - Started;
              WriteLn(Format('FIRST files=%d opening=%d at_pump_end_ms=%.3f',[N,Opening+1,FirstAt]));
              if UsefulAt > 0 then FirstAt := UsefulAt - Started;
              Coverage := CoverageLabel;
              if Scene.Preview and ((Coverage = nil) or (Pos('inventory in progress', Coverage.Caption) = 0)) then
                Flagged := False;
              if (Opening = 1) and (ParamStr(6) = 'sample') then begin
                WriteLn('SAMPLE thread=', GetCurrentThreadId, ' focus=', Windows.GetFocus,
                  ' list=', TListView(Pane.FindComponent('SpiderwebResults')).Handle,
                  ' pending=', GetQueueStatus(QS_ALLINPUT) shr 16);
                Flush(Output);
              end;
              if (Opening = 0) and (ParamStr(5) <> 'noselect') then begin
                // A scripted selection resolves on the first useful scene.
                Key := VK_DOWN; Canvas.KeyDown(Key, []);
                Key := VK_RIGHT; Canvas.KeyDown(Key, []);
                I := SpiderNode(Pane, Pane.SelectionKey);
                Selected := (I > 0) and (Pane.Scene.Nodes[I].Parent = 0);
              end;
            end;
            if not Scene.Preview and (FirstAt >= 0) then SettledAt := T - Started;
          end;
          if (SettledAt < 0) and (ParamStr(5) = 'event') then begin
            NowTick := GetTickCount64;
            if NowTick < Deadline then
              MsgWaitForMultipleObjectsEx(0,Dummy,Deadline-NowTick,QS_ALLINPUT,4);
          end;
        until ((SettledAt >= 0) and (ReadyAt >= 0)) or (GetTickCount64 >= Deadline);
        WatchedPane := nil;
        if (FirstAt < 0) or (SettledAt < 0) or (ReadyAt < 0) then Useful := False;
        Ready[Opening] := ReadyAt-Started;
        Native := CommandMs;
        for I := 0 to SpiderLastPart do Native := Math.Max(Native, Pane.PartMs(I));
        LongestNative := Math.Max(LongestNative, Native);
        Write(Format('NATIVE files=%d opening=%d command_ms=%.3f', [N, Opening+1, CommandMs]));
        for I := 0 to SpiderLastPart do Write(Format(' part%d_ms=%.3f', [I+1, Pane.PartMs(I)]));
        WriteLn(Format(' ready_ms=%.3f', [Ready[Opening]]));
        Sleep(3); // the probe finishes a send it has begun
        Application.ProcessMessages;
        Stall := Probe.TakeWorst;
        if Stall > LongestStall then LongestStall := Stall;
        WriteLn(Format('STALL files=%d opening=%d open_ms=%.3f',[N,Opening+1,Stall]));
        PumpStart := PaintClock;
        Hits := TListView(Pane.FindComponent('SpiderwebResults'));
        if (Pane.Scene = nil) or (Hits.Items.Count <> Length(Pane.Scene.Nodes)) then Listed := False
        else for I := 0 to High(Pane.Scene.Nodes) do
          if Hits.Items[I].Caption <> Pane.Scene.Nodes[I].Title then Listed := False;
        if Pane.LongestTick > LongestTick then LongestTick := Pane.LongestTick;
        WriteLn(Format('PUMP files=%d opening=%d max_ms=%.3f',[N,Opening+1,MaxPump]));
        First[Opening] := FirstAt;
        Settled[Opening] := SettledAt;
        if Pane.Scene <> nil then
          WriteLn(Format('PAINT files=%d opening=%d first_ms=%.3f settled_ms=%.3f roots=%d scene_files=%d ' +
            'preview_ready_ms=%.3f settled_build_ms=%.3f last_ready_ms=%.3f deliveries=%d',
            [N, Opening + 1, FirstAt, SettledAt, Pane.Scene.RootCount, Pane.Scene.Files,
             Phases.Previewed - Started, Phases.FullBuild - Started, Phases.Delivered - Started, Phases.Deliveries]))
        else WriteLn(Format('PAINT files=%d opening=%d first_ms=%.3f settled_ms=%.3f no scene',
            [N, Opening + 1, FirstAt, SettledAt]));
        WriteLn(Format('PAINT-TICK files=%d opening=%d tick_ms=%.3f step_ms=%.3f step_stage=%d take_ms=%.3f fill_ms=%.3f rows=%d',
          [N, Opening + 1, Pane.LongestTick, Pane.LongestStep, Pane.LongestStage, Pane.LongestTake, Pane.LongestFill,
           Hits.Items.Count]));
        if (Opening = Openings-1) and (ParamStr(5) = 'motion') then begin
          MainForm.SetBounds(0,0,1920,1080);
          Pump;
          TestSpiderMotion(Pane,N);
        end;
        if (Opening = Openings-1) and (ParamStr(5) = 'styles') then begin
          DarkImage := Graphics.TBitmap.Create;
          try CaptureSpiderWindow(DarkImage,Dir+'opened-dark.bmp') finally DarkImage.Free end;
          TestSpiderStyles(Pane,Dir);
        end;
        if (Opening = Openings-1) and (ParamStr(5) = 'interaction') then begin
          MainForm.SetBounds(0,0,1920,1080);
          Pump;
          CheckSpiderFit(Pane,Format('actual DPI %d',[Screen.PixelsPerInch]));
          TestSpiderInteraction(Pane,Py);
        end;
        CheckedAt := PaintClock;
        TButton(MainForm.FindComponent('SpiderwebHost').FindComponent('SpiderwebClose')).Click;
        ClosedAt := PaintClock;
        TSpiderWorker.WaitForShutdown;
        ReapedAt := PaintClock;
        Application.ProcessMessages;
        T := PaintClock-ReapedAt;
        if T > RunPump then RunPump := T;
        if ClosedAt-CheckedAt > RunPump then RunPump := ClosedAt-CheckedAt;
        WriteLn(Format('DETACH opening=%d check=%.3f close=%.3f reap=%.3f pump=%.3f',
          [Opening+1,CheckedAt-PumpStart,ClosedAt-CheckedAt,ReapedAt-ClosedAt,T]));
        // Diagnostic: a fifth argument 'pause' idles 3 s after each release.
        if ParamStr(5) = 'pause' then begin
          Deadline := GetTickCount64 + 3000;
          repeat Application.ProcessMessages; Sleep(5) until GetTickCount64 >= Deadline;
        end;
      end;
      finally
        Probe.Terminate;
        while not Probe.Finished do begin Application.ProcessMessages; Sleep(1) end;
        Probe.Free;
      end;
      Check(Useful, Format('every opening of the %d-file fixture paints a useful and a settled scene', [N]));
      Check(LongestStall <= 50, Format('longest unanswered interval while opening %.3f ms for %d files',[LongestStall,N]));
      Check(LongestNative <= 40, Format('longest opening command or native control dispatch %.3f ms for %d files, limit 40 ms',
        [LongestNative,N]));
      Check(RunPump <= 50, Format('longest close or source repaint %.3f ms for %d files',[RunPump,N]));
      Check(Listed, Format('result rows of every settled %d-file scene match its nodes in order', [N]));
      Check(Flagged, Format('preview scenes of the %d-file fixture are flagged in progress', [N]));
      if ParamStr(5) = 'noselect' then WriteLn('SKIP diagnostic without selection')
      else Check(Selected, Format('a scripted selection resolves on the first useful %d-file scene', [N]));
      WriteLn(Format('PAINT-SUMMARY files=%d longest_ui_tick_ms=%.3f', [N, LongestTick]));
      Check(LongestTick <= 8, Format('every graph UI tick of the %d-file fixture is within 8 ms (%.2f ms)',
        [N, LongestTick]));
      T := Percentile(First, 0.95);
      WriteLn(Format('PAINT-SUMMARY files=%d first_median_ms=%.3f first_p95_ms=%.3f first_max_ms=%.3f',
        [N, Percentile(First, 0.5), T, First[High(First)]]));
      Check(T <= FirstBudget[Size], Format('first useful structural paint p95 %.1f ms within %.0f ms for %d files',
        [T, FirstBudget[Size], N]));
      T := Percentile(Settled, 0.95);
      WriteLn(Format('PAINT-SUMMARY files=%d settled_median_ms=%.3f settled_p95_ms=%.3f settled_max_ms=%.3f',
        [N, Percentile(Settled, 0.5), T, Settled[High(Settled)]]));
      Check(T <= SettledBudget[Size], Format('first settled projection p95 %.1f ms within %.0f ms for %d files',
        [T, SettledBudget[Size], N]));
      T := Percentile(Ready, 0.95);
      WriteLn(Format('PAINT-SUMMARY files=%d ready_median_ms=%.3f ready_p95_ms=%.3f ready_max_ms=%.3f',
        [N, Percentile(Ready, 0.5), T, Ready[High(Ready)]]));
      Check(T <= 300, Format('full-interface readiness p95 %.1f ms within 300 ms for %d files', [T, N]));
      MainForm.Editor.Text.Modified := False;
      MenuPath('File|Close All').Click;
    finally MainForm.Free; MainForm := nil end;
  end;
  finally
    SpiderPaneObserver := nil;
    UnhookWindowsHookEx(PaintHook);
    Phases.Free;
  end;
end;

function QueryThreadCycleTime(Thread: THandle; out Cycles: QWord): BOOL; stdcall; external 'kernel32.dll';
function timeBeginPeriod(Period: UINT): UINT; stdcall; external 'winmm.dll';

const
  WM_LATENCY = WM_APP + 1234;

type
  // One posted message at a time. Unlike a sent message, it is answered only
  // when the main loop takes it from its queue, as a key press is.
  TLatencyPoster = class(TThread)
  private
    FWnd: HWND;
  protected
    procedure Execute; override;
  end;

var
  LatencyPending: LongInt;
  LatencyHook: HHOOK;
  LatencyOpening, LatencyFiles, LatencyLimit: Integer;
  LatencyLast: Int64;
  LatencyCycles: QWord;
  LatencyRate, LatencyWorst: Double; // thread cycles per ms, longest interval
  LatencyOpenedAt: Double;

procedure TLatencyPoster.Execute;
begin
  while not Terminated do begin
    if InterlockedCompareExchange(LatencyPending, 1, 0) = 0 then
      if not PostMessageW(FWnd, WM_LATENCY, 0, 0) then InterlockedExchange(LatencyPending, 0);
    Sleep(1);
  end;
end;

// Closes one interval in which the UI thread took no posted message, and logs
// the longer ones with the CPU time the UI thread itself used in them.
procedure LatencyServed;
var Now, F: Int64; Cycles: QWord; Wall: Double;
begin
  QueryPerformanceCounter(Now);
  QueryThreadCycleTime(GetCurrentThread, Cycles);
  if LatencyLast > 0 then begin
    QueryPerformanceFrequency(F);
    Wall := (Now-LatencyLast)*1000.0/F;
    LatencyWorst := Math.Max(LatencyWorst, Wall);
    if (LatencyOpening > 0) and (Wall > LatencyLimit) then
      WriteLn(Format('BLOCKED files=%d opening=%d at_ms=%.1f wall_ms=%.3f cpu_ms=%.3f from=%d to=%d',
        [LatencyFiles, LatencyOpening, PaintClock-Wall-LatencyOpenedAt, Wall,
         (Cycles-LatencyCycles)/LatencyRate, LatencyLast, Now]));
  end;
  // Exclude the log line itself.
  QueryPerformanceCounter(LatencyLast);
  QueryThreadCycleTime(GetCurrentThread, LatencyCycles);
end;

function LatencyMessage(Code: Integer; W: WPARAM; L: LPARAM): LRESULT; stdcall;
begin
  NoteReady;
  if (Code = HC_ACTION) and (W = PM_REMOVE) and (PMsg(L)^.message = WM_LATENCY) then begin
    LatencyServed;
    InterlockedExchange(LatencyPending, 0);
  end;
  Result := CallNextHookEx(LatencyHook, Code, W, L);
end;

// Openings driven by the real loop body on an existing paint fixture:
//   --spider-latency -c <profile> <fixture folder> <openings>
// Every wait for input over 40 ms is logged on the QPC clock, so a witness
// process recorded beside it can be matched. Limits are checked afterwards.
procedure MeasureSpiderLatency(const Fixture: String; Openings: Integer);
var Poster: TLatencyPoster; I, K: Integer; Pane: TSpiderPane; Deadline: QWord; Start: Double;
    A, B: Int64; C0, C1: QWord; F: Int64; Worst, Command, CommandCpu, First, Ready, Settled: Double;
begin
  Application.CreateForm(TMainForm, MainForm);
  try
    MainForm.Show;
    Pump;
    MenuPath('File|Close All').Click;
    MainForm.OpenFile(Fixture + '\paint.dev');
    LatencyFiles := MainForm.Project.UnitCount;
    MainForm.OpenPythonFolder(Fixture + '\py');
    Start := PaintClock;
    repeat Application.ProcessMessages; Sleep(1) until PaintClock-Start > 3000;
    for I := 0 to MainForm.PythonFolders.Count-1 do
      Inc(LatencyFiles, TPythonFolder(MainForm.PythonFolders[I]).Files.Count);
    MainForm.OpenFile('');
    timeBeginPeriod(1);
    QueryPerformanceFrequency(F);
    // Thread cycles advance at a fixed rate while the thread runs. The highest
    // of several busy samples is that rate without preemption.
    LatencyRate := 0;
    for I := 1 to 50 do begin
      QueryThreadCycleTime(GetCurrentThread, C0);
      QueryPerformanceCounter(A);
      repeat QueryPerformanceCounter(B) until B-A >= F div 500;
      QueryThreadCycleTime(GetCurrentThread, C1);
      LatencyRate := Math.Max(LatencyRate, (C1-C0)*1.0*F/((B-A)*1000.0));
    end;
    LatencyLimit := 40;
    LatencyHook := SetWindowsHookExW(WH_GETMESSAGE, @LatencyMessage, 0, GetCurrentThreadId);
    Poster := TLatencyPoster.Create(True);
    Poster.FWnd := MainForm.Handle;
    Poster.Priority := tpTimeCritical;
    Poster.Start;
    try
      for I := -Openings to Openings do begin
        if I = 0 then Continue;
        // Negative rounds run the same loop without opening anything.
        Start := PaintClock;
        while PaintClock-Start < 80 do Application.HandleMessage;
        LatencyOpening := 0;
        LatencyServed;
        LatencyWorst := 0;
        LatencyOpening := Math.Max(I, 0);
        LatencyOpenedAt := PaintClock;
        if I < 0 then begin
          while PaintClock-LatencyOpenedAt < 150 do Application.HandleMessage;
          WriteLn(Format('IDLE files=%d round=%d worst_ms=%.3f', [LatencyFiles, -I, LatencyWorst]));
          Continue;
        end;
        ReadyAt := -1;
        QueryThreadCycleTime(GetCurrentThread, C0);
        MenuPath('View|Spiderweb').Click;
        Command := PaintClock-LatencyOpenedAt;
        QueryThreadCycleTime(GetCurrentThread, C1);
        CommandCpu := (C1-C0)/LatencyRate;
        Pane := MainForm.FindComponent('StructuralSpiderweb') as TSpiderPane;
        WatchedPane := Pane; WatchedPaints := 0; UsefulAt := 0;
        First := -1; Settled := -1;
        Deadline := GetTickCount64 + 20000;
        repeat
          Application.HandleMessage;
          if (First < 0) and (Pane.GraphCanvas.Paints > 0) then First := PaintClock-LatencyOpenedAt;
          if (Settled < 0) and (Pane.Scene <> nil) and not Pane.Scene.Preview then Settled := PaintClock-LatencyOpenedAt;
          NoteReady;
        until ((Settled >= 0) and (ReadyAt >= 0)) or (GetTickCount64 >= Deadline);
        LatencyServed;
        Worst := LatencyWorst;
        Ready := ReadyAt-LatencyOpenedAt;
        WatchedPane := nil;
        LatencyOpening := 0;
        Write(Format('OPENED files=%d opening=%d worst_ms=%.3f command_ms=%.3f command_cpu_ms=%.3f first_iteration_ms=%.3f ready_ms=%.3f settled_ms=%.3f tick_ms=%.3f',
          [LatencyFiles, I, Worst, Command, CommandCpu, First, Ready, Settled, Pane.LongestTick]));
        for K := 0 to SpiderLastPart do Write(Format(' part%d_ms=%.3f', [K+1, Pane.PartMs(K)]));
        WriteLn;
        if (Settled < 0) or (ReadyAt < 0) then raise Exception.Create('An opening did not finish');
        TButton(MainForm.FindComponent('SpiderwebHost').FindComponent('SpiderwebClose')).Click;
        TSpiderWorker.WaitForShutdown;
      end;
    finally
      Poster.Terminate;
      Poster.WaitFor;
      Poster.Free;
      UnhookWindowsHookEx(LatencyHook);
    end;
    WriteLn('LATENCY-DONE');
  finally MainForm.Free; MainForm := nil end;
end;

// A real IDE session with a .dev project (virtual folders, an outside member,
// a blocked and a reserved unit), nested Python folders with environment and
// cache exclusions, a CMake context, a loose document and an untitled buffer.
procedure TestSpiderNativeManifest(const Profile, Dir: String);
const
  // Every containment fact the IDE captures, apart from the physical chains
  // from the drive to the fixture folder, which ChainLines adds. Folders name
  // their owning root after "in": the root kind's ordinal and its path.
  Expected: array[0..44] of String = (
    'App [.dev project @ <F>\app\app.dev] -Physical grouping-> <F>\app\main.cpp',
    'App [.dev project @ <F>\app\app.dev] -Physical grouping-> Outside project [Physical folder @ Outside project] in 0:<F>\app\app.dev',
    'App [.dev project @ <F>\app\app.dev] -Physical grouping-> src [Physical folder @ src] in 0:<F>\app\app.dev',
    'App [.dev project @ <F>\app\app.dev] -Project membership-> <F>\app\main.cpp',
    'App [.dev project @ <F>\app\app.dev] -Project membership-> <F>\app\src\core.cpp',
    'App [.dev project @ <F>\app\app.dev] -Project membership-> <F>\app\src\inner\deep.h',
    'App [.dev project @ <F>\app\app.dev] -Project membership-> <F>\other\ext.cpp',
    'App [.dev project @ <F>\app\app.dev] -Virtual grouping-> <F>\app\main.cpp',
    'App [.dev project @ <F>\app\app.dev] -Virtual grouping-> <F>\other\ext.cpp',
    'App [.dev project @ <F>\app\app.dev] -Virtual grouping-> Core [Virtual folder @ Core] in 0:<F>\app\app.dev',
    'App [.dev project @ <F>\app\app.dev] -Virtual grouping-> Empty [Virtual folder @ Empty] in 0:<F>\app\app.dev',
    'CMake: cm [CMake context @ <F>\cm] -Physical grouping-> src [Physical folder @ src] in 2:<F>\cm',
    'CMake: cm [CMake context @ <F>\cm] -Project membership-> <F>\cm\src\tool.cpp',
    'CMake: cm [CMake context @ <F>\cm] -Virtual grouping-> <F>\cm\src\tool.cpp',
    'Core [Virtual folder @ Core] in 0:<F>\app\app.dev -Virtual grouping-> <F>\app\src\core.cpp',
    'Core [Virtual folder @ Core] in 0:<F>\app\app.dev -Virtual grouping-> Inner [Virtual folder @ Core/Inner] in 0:<F>\app\app.dev',
    'inner [Physical folder @ src\inner] in 0:<F>\app\app.dev -Physical grouping-> <F>\app\src\inner\deep.h',
    'Inner [Virtual folder @ Core/Inner] in 0:<F>\app\app.dev -Virtual grouping-> <F>\app\src\inner\deep.h',
    'loose [Physical folder @ <F>\loose] in 3:open-documents -Physical grouping-> <F>\loose\note.txt',
    'm [Physical folder @ <F>] in 3:open-documents -Physical grouping-> loose [Physical folder @ <F>\loose] in 3:open-documents',
    'm [Physical folder @ Outside project\<F>] in 0:<F>\app\app.dev -Physical grouping-> other [Physical folder @ Outside project\<F>\other] in 0:<F>\app\app.dev',
    'Open documents [Open documents @ open-documents] -Physical grouping-> untitled:<U>',
    'Open documents [Open documents @ open-documents] -Project membership-> <F>\loose\note.txt',
    'Open documents [Open documents @ open-documents] -Project membership-> untitled:<U>',
    'Open documents [Open documents @ open-documents] -Virtual grouping-> <F>\loose\note.txt',
    'Open documents [Open documents @ open-documents] -Virtual grouping-> untitled:<U>',
    'other [Physical folder @ Outside project\<F>\other] in 0:<F>\app\app.dev -Physical grouping-> <F>\other\ext.cpp',
    'Python: pkg [Python folder @ <F>\py\pkg] -Physical grouping-> <F>\py\pkg\b.py',
    'Python: pkg [Python folder @ <F>\py\pkg] -Physical grouping-> sub [Physical folder @ sub] in 1:<F>\py\pkg',
    'Python: pkg [Python folder @ <F>\py\pkg] -Project membership-> <F>\py\pkg\b.py',
    'Python: pkg [Python folder @ <F>\py\pkg] -Project membership-> <F>\py\pkg\sub\c.py',
    'Python: pkg [Python folder @ <F>\py\pkg] -Virtual grouping-> <F>\py\pkg\b.py',
    'Python: pkg [Python folder @ <F>\py\pkg] -Virtual grouping-> <F>\py\pkg\sub\c.py',
    'Python: py [Python folder @ <F>\py] -Physical grouping-> <F>\py\a.py',
    'Python: py [Python folder @ <F>\py] -Project membership-> <F>\py\a.py',
    'Python: py [Python folder @ <F>\py] -Virtual grouping-> <F>\py\a.py',
    'src [Physical folder @ src] in 0:<F>\app\app.dev -Physical grouping-> <F>\app\src\core.cpp',
    'src [Physical folder @ src] in 0:<F>\app\app.dev -Physical grouping-> inner [Physical folder @ src\inner] in 0:<F>\app\app.dev',
    'src [Physical folder @ src] in 2:<F>\cm -Physical grouping-> <F>\cm\src\tool.cpp',
    'sub [Physical folder @ sub] in 1:<F>\py\pkg -Physical grouping-> <F>\py\pkg\sub\c.py',
    'Workspace [Workspace @ workspace] -Workspace membership-> App [.dev project @ <F>\app\app.dev]',
    'Workspace [Workspace @ workspace] -Workspace membership-> CMake: cm [CMake context @ <F>\cm]',
    'Workspace [Workspace @ workspace] -Workspace membership-> Open documents [Open documents @ open-documents]',
    'Workspace [Workspace @ workspace] -Workspace membership-> Python: pkg [Python folder @ <F>\py\pkg]',
    'Workspace [Workspace @ workspace] -Workspace membership-> Python: py [Python folder @ <F>\py]');
var App, Py, Pkg, Cm, Dev, Units, Template: String; Untitled, Tool: TEditor;
    Got, Chain, Rest, Want, Seen: TStringList; Counts: TSpiderCounts; Pane: TSpiderPane;
    Gate: TPaneGate; G: TSpiderGrouping; I, Missing: Integer; OK: Boolean; Epoch: LongInt;
    Host: TComponent; Box: TComboBox;
const
  Origins: array[TSpiderGrouping] of String = ('Virtual grouping', 'Physical grouping', 'Project membership');

  procedure Put(const Path, Text: String);
  begin
    ForceDirectories(ExtractFileDir(Path));
    TFile.WriteAllText(Path, Text);
  end;

  procedure AddUnit(var Index: Integer; const Name, Folder: String);
  begin
    Inc(Index);
    Units := Units + Format('[Unit%d]'#13#10'FileName=%s'#13#10'CompileCpp=1'#13#10'Folder=%s'#13#10 +
      'Compile=1'#13#10'Link=1'#13#10'Priority=1000'#13#10'OverrideBuildCmd=0'#13#10'BuildCmd='#13#10#13#10,
      [Index, Name, Folder]);
  end;

  // The absolute physical chain from the drive down to the fixture folder,
  // under Head, for members outside every root directory.
  procedure ChainLines(const Head, Prefix, Root: String);
  var Parts: TStringArray; I: Integer; Path, Last, Next: String;
    function Node(const Title, P: String): String;
    begin
      Result := Title + ' [Physical folder @ ' + Prefix + P + '] in ' + Root;
    end;
  begin
    Path := ExcludeTrailingPathDelimiter(Dir);
    Parts := Path.Split(['\']);
    Path := Parts[0];
    Last := Node(Parts[0], Path);
    Chain.Add(Head + ' -Physical grouping-> ' + Last);
    for I := 1 to High(Parts) do begin
      Path := Path + '\' + Parts[I];
      if I = High(Parts) then Next := Node(Parts[I], '<F>') else Next := Node(Parts[I], Path);
      Chain.Add(Last + ' -Physical grouping-> ' + Next);
      Last := Next;
    end;
  end;

  // Got without the chains, after checking every chain line is present.
  function WithoutChains(Lines: TStrings): TStringList;
  var I, J: Integer;
  begin
    Result := TStringList.Create;
    Result.Assign(Lines);
    Missing := 0;
    for I := 0 to Chain.Count-1 do begin
      J := Result.IndexOf(Chain[I]);
      if J < 0 then begin Inc(Missing); WriteLn('MISSING-CHAIN ', Chain[I]) end
      else Result.Delete(J);
    end;
  end;

  procedure CheckScenes(const Description: String; Lines: TStrings);
  var G: TSpiderGrouping; Box: TComboBox; Scene, Want: TStringList; OK: Boolean;
  begin
    Box := SpiderGroupingBox(Pane);
    OK := True;
    for G := Low(TSpiderGrouping) to High(TSpiderGrouping) do begin
      Box.ItemIndex := Ord(G);
      Box.OnChange(Box);
      if not AwaitSettled(Pane, G, '') then begin
        WriteLn('SCENE ', Origins[G], ' did not settle');
        OK := False;
        Continue;
      end;
      Scene := SceneManifest(Pane.Scene, Origins[G], Dir, Untitled.Identity);
      Want := OriginLines(Lines, Origins[G]);
      try
        if not SameList(Scene, Want) then begin
          OK := False;
          DumpLines('SCENE-' + IntToStr(Ord(G)), Scene);
          DumpLines('WANT-' + IntToStr(Ord(G)), Want);
        end;
      finally Scene.Free; Want.Free end;
    end;
    Box.ItemIndex := Ord(sgVirtual);
    Box.OnChange(Box);
    OK := AwaitSettled(Pane, sgVirtual, '') and OK;
    Check(OK, Description);
  end;

  function Has(Lines: TStrings; const Line: String): Boolean;
  begin
    Result := Lines.IndexOf(Line) >= 0;
    if not Result then WriteLn('ABSENT ', Line);
  end;

  // A project unit through Project > New Unit, as the IDE adds one.
  procedure NewProjectUnit(const Path: String);
  begin
    MainForm.ProjectView.Selected := nil;
    NewUnitChoice := Path;
    MenuPath('Project|New Unit').Click;
    if not MainForm.Project.HasFile(Path) then raise Exception.Create('New Unit did not add ' + Path);
    // New Unit opens the file in Source, which suspends the hidden graph.
    TButton(MainForm.FindComponent('SpiderwebHost').FindComponent('SpiderwebGraph')).Click;
  end;

  function AwaitGate: Boolean;
  var Deadline: QWord;
  begin
    Deadline := GetTickCount64 + 15000;
    while Gate.Arrived.WaitFor(0) <> wrSignaled do begin
      if GetTickCount64 >= Deadline then Exit(False);
      Pump;
    end;
    Result := True;
  end;

  function AwaitEpochAfter(Epoch: LongInt): Boolean;
  var Deadline: QWord;
  begin
    Deadline := GetTickCount64 + 15000;
    while Pane.Epoch <= Epoch do begin
      if GetTickCount64 >= Deadline then Exit(False);
      Pump;
    end;
    Result := True;
  end;

var Index: Integer; OldFile: TNewUnitFile; Blocked: LongInt; Search: TEdit; Ini: TIniFile;
    Settings: TBytes; SettingsPath, PeerDir: String; Traffic, Before: TStringList;

  function AwaitTraffic(const Text: String; Count: Integer): Boolean;
  var Deadline: QWord; Lines: TStringList;
  begin
    Deadline := GetTickCount64 + 15000;
    repeat
      Lines := PeerTraffic(PeerDir);
      try Result := CountText(Lines, Text) >= Count finally Lines.Free end;
      if Result then Exit;
      Pump;
    until GetTickCount64 >= Deadline;
  end;

begin
  App := Dir + 'app\';
  Py := Dir + 'py';
  Pkg := Py + '\pkg';
  Cm := Dir + 'cm';
  Put(App + 'main.cpp', 'int main() { return 0; }'#13#10);
  Put(App + 'src\core.cpp', 'int core;'#13#10);
  Put(App + 'src\inner\deep.h', 'int deep;'#13#10);
  Put(Dir + 'other\ext.cpp', 'int ext;'#13#10);
  Put(App + 'run.bat', '@echo off'#13#10);
  Put(Py + '\a.py', 'a = 1'#10);
  Put(Pkg + '\b.py', 'b = 1'#10);
  Put(Pkg + '\sub\c.py', 'c = 1'#10);
  Put(Py + '\.venv\Scripts\hidden.py', 'hidden = 1'#10);
  Put(Py + '\.venv\pyvenv.cfg', 'home = C:\Python'#10);
  Put(Pkg + '\__pycache__\cached.py', 'cached = 1'#10);
  Put(Cm + '\CMakeLists.txt', 'cmake_minimum_required(VERSION 3.20)'#10'project(cm CXX)'#10'add_executable(cm src/tool.cpp)'#10);
  Put(Cm + '\src\tool.cpp', 'int tool;'#13#10);
  Put(Dir + 'loose\note.txt', 'note'#13#10);
  Template := TFile.ReadAllText('tests\toolchain\devproject\LegacyProject.dev');
  Template := Copy(Template, 1, Pos('[Unit1]', Template) - 1);
  Template := StringReplace(Template, 'FileName=LegacyProject.dev', 'FileName=app.dev', []);
  Template := StringReplace(Template, #10'Name=LegacyProject', #10'Name=App', []);
  Template := StringReplace(Template, 'Folders=' + #13#10, 'Folders=Core,Core/Inner,Empty' + #13#10, []);
  Template := StringReplace(Template, 'UnitCount=4', 'UnitCount=6', []);
  Units := '';
  Index := 0;
  AddUnit(Index, 'main.cpp', '');
  AddUnit(Index, 'src\core.cpp', 'Core');
  AddUnit(Index, 'src\inner\deep.h', 'Core/Inner');
  AddUnit(Index, '..\other\ext.cpp', '');
  AddUnit(Index, 'run.bat', '');
  AddUnit(Index, 'aux.c', 'Core');
  Dev := App + 'app.dev';
  TFile.WriteAllText(Dev, Template + Units);

  // The ordinary editor binding selects a CMake context only with clangd and
  // CMake enabled. The server is this executable's local stdio test peer, so
  // no real language server runs; Spiderweb itself issues no requests.
  SettingsPath := Profile + 'devcpp.ini';
  Settings := TFile.ReadAllBytes(SettingsPath);
  Ini := TIniFile.Create(SettingsPath);
  try
    Ini.WriteInteger('Options', 'UseClangd', 1);
    Ini.WriteInteger('Options', 'UseCMake', 1);
    Ini.WriteString('Options', 'ClangdPath', '"' + ParamStr(0) + '"');
  finally Ini.Free end;
  PeerDir := Dir + 'peer\';
  ForceDirectories(PeerDir);
  SetEnvironmentVariable('LAPIS_PEER_LOG', PChar(PeerDir));
  Traffic := nil; Before := nil;
  Gate := TPaneGate.Create;
  SpiderPaneObserver := Gate.Observe;
  OldFile := NewUnitFile;
  NewUnitFile := TestNewUnitFile;
  Chain := TStringList.Create;
  Got := nil; Rest := nil; Want := nil; Seen := nil;
  Application.CreateForm(TMainForm, MainForm);
  try
    MainForm.Show;
    Pump;
    MenuPath('File|Close All').Click;
    MainForm.OpenFile(Dev);
    Check(Assigned(MainForm.Project) and (MainForm.Project.UnitCount = 6), 'native fixture opens the .dev project');
    MainForm.OpenPythonFolder(Py);
    MainForm.OpenPythonFolder(Pkg);
    Check(AwaitPythonFiles(Py, 3) and AwaitPythonFiles(Pkg, 2),
      'nested Python folders enumerate their sources, skipping .venv and __pycache__');
    MainForm.OpenFile(App + 'main.cpp');
    MainForm.OpenFile(Dir + 'loose\note.txt');
    MainForm.OpenFile(Cm + '\src\tool.cpp');
    Tool := MainForm.Editor;
    MainForm.OpenFile('');
    Untitled := MainForm.Editor;
    Check(SameFileName(Tool.CMakeContext, Cm), 'the ordinary binding path selects the CMake context ' + Tool.CMakeContext);
    // Both C++ editors reach their peers before the graph is opened.
    Check(AwaitTraffic('textDocument/didOpen', 2), 'the project and CMake editors are bound to local peers');
    Before := PeerTraffic(PeerDir);

    ChainLines('Outside project [Physical folder @ Outside project] in 0:<F>\app\app.dev', 'Outside project\',
      '0:<F>\app\app.dev');
    ChainLines('Open documents [Open documents @ open-documents]', '', '3:open-documents');
    Chain.Sort;
    Got := CaptureManifest(Dir, Untitled.Identity, Counts);
    Rest := WithoutChains(Got);
    OK := (Missing = 0) and SameLines(Rest, Expected);
    if not OK then DumpLines('NATIVE', Rest);
    Check(OK, 'native capture matches the predeclared manifest, ownership and exclusions');
    Check((Counts.Roots = 5) and (Counts.Files = 10) and (Counts.Omitted = 2),
      Format('native capture counts roots, files and omitted members (%d %d %d %d)',
        [Counts.Roots, Counts.Files, Counts.Unverified, Counts.Omitted]));

    MenuPath('View|Spiderweb').Click;
    Pane := MainForm.FindComponent('StructuralSpiderweb') as TSpiderPane;
    Check(AwaitSettled(Pane, sgVirtual, ''), 'native pane settles the fixture');
    CheckScenes('every grouping publishes exactly the captured containment tree', Got);
    Check((MainForm.Language.SessionFor(App + 'src\core.cpp') = nil) and
      (MainForm.Language.SessionFor(Pkg + '\b.py') = nil),
      'the native inventory binds no closed project or Python file');
    Search := TEdit(Pane.FindComponent('SpiderwebSearch'));
    Search.Text := 'core';
    OK := AwaitSettled(Pane, sgVirtual, 'core');
    Search.Text := '';
    OK := OK and AwaitSettled(Pane, sgVirtual, '');
    MainForm.OpenFile(App + 'main.cpp');
    MenuPath('View|Show File in Spiderweb').Click;
    OK := OK and AwaitSettled(Pane, sgVirtual, '');
    // Protocol control: a didSave on each bound editor is a FIFO barrier, so
    // anything the graph had sent to either peer would precede it.
    MainForm.Language.SessionFor(App + 'main.cpp').DocumentSaved(App + 'main.cpp');
    MainForm.Language.SessionFor(Cm + '\src\tool.cpp').DocumentSaved(Cm + '\src\tool.cpp');
    OK := OK and AwaitTraffic('textDocument/didSave', 2);
    Traffic := PeerTraffic(PeerDir);
    for I := Before.Count-1 downto 0 do Traffic.Delete(Traffic.IndexOf(Before[I]));
    for I := Traffic.Count-1 downto 0 do
      if ContainsText(Traffic[I], 'textDocument/didSave') then Traffic.Delete(I);
    if Traffic.Count > 0 then DumpLines('PEER', Traffic);
    Check(OK and (Traffic.Count = 0) and (CountText(Before, 'initialize') >= 2),
      Format('graph open, groupings, search and Show File send no message to either peer (%d before)', [Before.Count]));

    // Project change first: the build of the new epoch is held at its first
    // poll, then a Python file arrives and the view changes while it waits.
    Epoch := Pane.Epoch;
    Gate.Arm(scBuild, Epoch);
    NewProjectUnit(App + 'src\added.cpp');
    Check(AwaitGate, 'a project change starts a build that the gate holds');
    Blocked := Gate.Fired;
    Check(Pane.Scene = nil, 'the old scene is hidden while the replacement builds');
    Search := TEdit(Pane.FindComponent('SpiderwebSearch'));
    Search.Text := 'fresh';
    SpiderButton(Pane, 3).Click;
    Put(Pkg + '\fresh.py', 'fresh = 1'#10);
    Check(AwaitPythonFiles(Pkg, 3) and AwaitPythonFiles(Py, 4) and AwaitEpochAfter(Blocked),
      'a Python change during the held build advances the inventory');
    Gate.Resume.SetEvent;
    OK := AwaitSettled(Pane, sgVirtual, 'fresh') and (Length(Pane.Scene.Hits) = 1) and
      SameFileName(Pane.Scene.Hits[0].Path, Pkg + '\fresh.py');
    Check(OK, 'in-flight search applies to the replacement and finds the new Python file');
    Check((InterlockedCompareExchange(Gate.Ready, 0, 0) = 0) and (InterlockedCompareExchange(Gate.Cancelled, 0, 0) > 0),
      'the held epoch is cancelled and never publishes');
    Search.Text := '';
    Check(AwaitSettled(Pane, sgVirtual, ''), 'clearing the search settles the replacement');
    Got.Free;
    Got := CaptureManifest(Dir, Untitled.Identity, Counts);
    Check(Has(Got, 'App [.dev project @ <F>\app\app.dev] -Project membership-> <F>\app\src\added.cpp') and
      Has(Got, 'Python: pkg [Python folder @ <F>\py\pkg] -Project membership-> <F>\py\pkg\fresh.py') and
      (Got.IndexOf('Python: py [Python folder @ <F>\py] -Project membership-> <F>\py\pkg\fresh.py') < 0),
      'the replacement inventory has both changes, with the new file owned by the nested root');
    CheckScenes('the replacement publishes exactly the changed containment tree', Got);

    // Python change first, held during freeze, then a project change.
    Epoch := Pane.Epoch;
    Gate.Arm(scFreeze, Epoch);
    Put(Py + '\late.py', 'late = 1'#10);
    Check(AwaitGate, 'a Python change starts a build that the gate holds at freeze');
    Blocked := Gate.Fired;
    Check(Pane.Scene = nil, 'the old scene stays hidden during the held freeze');
    NewProjectUnit(App + 'late.cpp');
    Check(AwaitEpochAfter(Blocked), 'a project change during the held freeze advances the inventory');
    Gate.Resume.SetEvent;
    Check(AwaitPythonFiles(Py, 5) and AwaitSettled(Pane, sgVirtual, ''), 'the second replacement settles');
    Check((InterlockedCompareExchange(Gate.Ready, 0, 0) = 0) and (InterlockedCompareExchange(Gate.Cancelled, 0, 0) > 0),
      'the epoch held at freeze is cancelled and never publishes');
    Got.Free;
    Got := CaptureManifest(Dir, Untitled.Identity, Counts);
    Check(Has(Got, 'App [.dev project @ <F>\app\app.dev] -Project membership-> <F>\app\late.cpp') and
      Has(Got, 'Python: py [Python folder @ <F>\py] -Project membership-> <F>\py\late.py'),
      'the second replacement inventory has both changes');
    CheckScenes('the second replacement publishes exactly the changed containment tree', Got);

    Host := MainForm.FindComponent('SpiderwebHost');
    TButton(Host.FindComponent('SpiderwebClose')).Click;
    TSpiderWorker.WaitForShutdown;
    MenuPath('File|Close All').Click;
  finally
    Gate.Resume.SetEvent;
    MainForm.Free;
    MainForm := nil;
    TSpiderWorker.WaitForShutdown;
    SpiderPaneObserver := nil;
    NewUnitFile := OldFile;
    TFile.WriteAllBytes(SettingsPath, Settings);
    SetEnvironmentVariable('LAPIS_PEER_LOG', nil);
    Traffic.Free; Before.Free;
    Got.Free; Rest.Free; Want.Free; Seen.Free; Chain.Free;
    Gate.Free;
  end;
end;

procedure TestSpiderPythonPeer(const Dir: String);
var Root, Source, Closed, Script, Control, Candidate: String;

  function Run(WithGraph: Boolean): String;
  var Folder, Methods, Caps: String; Pane: TSpiderPane; Session: TLspSession;
      Deadline: QWord; Info: TSearchRec; Lines: TStringList; I: Integer; Box: TComboBox;
  begin
    Folder := Dir + BoolToStr(WithGraph, True) + '\';
    ForceDirectories(Folder);
    SetEnvironmentVariable('LAPIS_PEER_LOG', PChar(Folder));
    Application.CreateForm(TMainForm, MainForm);
    try
      MainForm.Show;
      Pump;
      MenuPath('File|Close All').Click;
      MainForm.Language.ConfigurePython(False, '', '');
      MainForm.OpenPythonFolder(Root);
      Check(AwaitPythonFiles(Root, 2), 'peer fixture enumerates exactly two Python files');
      MainForm.OpenFile(Source);
      Pane := nil;
      if WithGraph then begin
        MenuPath('View|Spiderweb').Click;
        Pane := MainForm.FindComponent('StructuralSpiderweb') as TSpiderPane;
        Check(AwaitSettled(Pane, sgVirtual, ''), 'structural Python inventory settles with Pyright disabled');
      end;
      MainForm.Language.ConfigurePython(True, ParamStr(0), Script);
      Deadline := GetTickCount64 + 15000;
      repeat
        Pump;
        Session := MainForm.Language.SessionFor(Source);
      until ((Session is TPyright) and (Session.State = csReady)) or (GetTickCount64 >= Deadline);
      if not (Session is TPyright) or (Session.State <> csReady) then
        raise Exception.Create('Python peer did not initialize');
      if WithGraph then begin
        Box := SpiderGroupingBox(Pane);
        Box.ItemIndex := Ord(sgPhysical);
        Box.OnChange(Box);
        TEdit(Pane.FindComponent('SpiderwebSearch')).Text := 'closed';
        Check(AwaitSettled(Pane, sgPhysical, 'closed') and (Length(Pane.Scene.Hits) = 1)
          and SameFileName(Pane.Scene.Hits[0].Path, Closed), 'Python graph finds the closed file without opening it');
        TButton(MainForm.FindComponent('SpiderwebHost').FindComponent('SpiderwebClose')).Click;
        TSpiderWorker.WaitForShutdown;
      end;
      Check((MainForm.Language.SessionFor(Source) = Session) and
        (MainForm.Language.SessionFor(Closed) = nil), 'only the foreground Python file owns a binding');
      Session.DocumentSaved(Source);
      Deadline := GetTickCount64 + 10000;
      repeat
        Pump;
        Lines := PeerTraffic(Folder);
        try
          Methods := '';
          for I := 0 to Lines.Count-1 do
            Methods := Methods + Copy(Lines[I], Pos(' ', Lines[I])+1, MaxInt) + ' ';
        finally Lines.Free end;
      until ContainsText(Methods, 'didSave') or (GetTickCount64 >= Deadline);
      Check(Methods = 'initialize initialized textDocument/didOpen textDocument/didSave ',
        'Python FIFO barrier and exact foreground trace ' + Methods);
      if FindFirst(Folder + '*.caps', faAnyFile, Info) <> 0 then
        raise Exception.Create('Missing Pyright client capabilities');
      try
        Caps := TFile.ReadAllText(Folder + Info.Name);
        Check((Caps <> '') and (FindNext(Info) <> 0), 'one Python peer initialized');
      finally FindClose(Info) end;
      MenuPath('File|Close All').Click;
      MainForm.Language.ConfigurePython(False, '', '');
      Deadline := GetTickCount64 + 10000;
      repeat
        Pump;
        Lines := PeerTraffic(Folder);
        try
          Result := '';
          for I := 0 to Lines.Count-1 do
            Result := Result + Copy(Lines[I], Pos(' ', Lines[I])+1, MaxInt) + ' ';
        finally Lines.Free end;
      until ContainsText(Result, 'exit') or (GetTickCount64 >= Deadline);
      Check(Result = Methods + 'textDocument/didClose shutdown exit ', 'Python peer retirement ' + Result);
      Result := Result + Caps;
    finally
      MainForm.Free;
      MainForm := nil;
      TSpiderWorker.WaitForShutdown;
      SetEnvironmentVariable('LAPIS_PEER_LOG', nil);
    end;
  end;

begin
  Root := Dir + 'workspace';
  ForceDirectories(Root);
  Source := Root + '\opened.py';
  Closed := Root + '\closed.py';
  Script := Dir + 'spider-peer.js';
  TFile.WriteAllText(Source, 'import closed'#10);
  TFile.WriteAllText(Closed, 'x = 1'#10);
  TFile.WriteAllText(Script, '');
  Control := Run(False);
  Candidate := Run(True);
  Check(Control = Candidate, 'Pyright capabilities and ordered methods match the no-tab control');
end;

procedure TestIsolatedPaint;
var Form: TForm; List: TListBox; Probe: TPanel; Mode, I, J: Integer;
    Start, Thaw, Blit, Longest: Double; Dummy: THandle;
begin
  Form := TForm.Create(nil);
  try
    Form.SetBounds(100,100,900,550);
    Probe := TPanel.Create(Form);
    Probe.Parent := Form;
    Probe.Align := alClient;
    Probe.DoubleBuffered := True;
    Form.Show;
    Application.ProcessMessages;
    // Controls for native painting without a graph, an IDE or any workers.
    // Sweep a short and a long quiescent interval before the measured calls.
    for Mode := 0 to 3 do begin
      Longest := 0;
      for I := 1 to 20 do begin
        List := TListBox.Create(Form);
        try
          List.Parent := Form;
          List.Align := alRight;
          List.Width := 240;
          Application.ProcessMessages;
          Start := PaintClock;
          repeat
            if MsgWaitForMultipleObjectsEx(0,Dummy,10,QS_ALLINPUT,4) = WAIT_OBJECT_0 then
              Application.ProcessMessages;
          until PaintClock-Start >= 50+450*(Mode div 2);
          Start := PaintClock;
          if Odd(Mode) then begin
            SendMessage(List.Handle,WM_SETREDRAW,0,0);
            for J := 1 to 300 do List.Items.Add('Row '+IntToStr(J));
            SendMessage(List.Handle,WM_SETREDRAW,1,0);
            List.Invalidate;
          end;
          Thaw := PaintClock-Start;
          Start := PaintClock;
          List.Update;
          Probe.Repaint;
          Blit := PaintClock-Start;
          if Thaw>Longest then Longest := Thaw;
          if Blit>Longest then Longest := Blit;
          WriteLn(Format('ISOLATED mode=%d opening=%d fill_thaw_ms=%.3f paint_ms=%.3f',[Mode,I,Thaw,Blit]));
        finally List.Free end;
      end;
      WriteLn(Format('ISOLATED-SUMMARY mode=%d max_ms=%.3f',[Mode,Longest]));
    end;
  finally Form.Free end;
end;

procedure RunSuite;
var ArgCount: Integer; Argv: PPWideChar; Live: Boolean; InterpreterA, InterpreterB: String;
begin
  if ParamStr(1) = '--external-child' then begin
    Argv := CommandLineToArgvW(GetCommandLineW, @ArgCount);
    if (Argv = nil) or (ArgCount <> 7) then Halt(2);
    try
      TFile.WriteAllText(UTF8Encode(UnicodeString(Argv[2])),
        UTF8Encode(UnicodeString(Argv[3])) + #13#10 + UTF8Encode(UnicodeString(Argv[4])) + #13#10 +
        UTF8Encode(UnicodeString(Argv[5])) + #13#10 + UTF8Encode(UnicodeString(Argv[6])));
    finally LocalFree(HLOCAL(Argv)) end;
    Exit;
  end;
  if ParamStr(1) = '--external-sleep' then begin Sleep(30000); Exit end;
  if RanGuardPeer then Exit;
  if (ParamStr(1) = '--background-index=false') or (ParamStr(1) = '--rpc-peer') or
     ((ExtractFileName(ParamStr(1)) = 'spider-peer.js') and (ParamStr(2) = '--stdio')) then begin RpcPeer; Exit end;
  if ParamStr(1) = '--spider-slow-io' then begin
    TestSpiderRecordedPaths(Check);
    Exit;
  end;
  Application.Initialize;
  if ParamStr(1) = '--language-guards' then begin
    TestAskText(@Check);
    TestLanguageGuards(ExtractFilePath(ParamStr(0)) + 'guards\', @Check);
    Exit;
  end;
  if ParamStr(1) = '--result-lists' then begin
    TestResultLists(ExtractFilePath(ParamStr(0)) + 'results\', @Check);
    Exit;
  end;
  if ParamStr(1) = '--spider-isolated-paint' then begin
    TestIsolatedPaint;
    Exit;
  end;
  if ParamStr(1) = '--spider-python' then begin
    if (ParamStr(2) <> '-c') or (ParamStr(3) = '') then
      raise Exception.Create('Pass -c and an isolated test directory');
    TestSpiderPythonPeer(IncludeTrailingPathDelimiter(ExpandFileName(ParamStr(3))) + 'py-peer\');
    Exit;
  end;
  if ParamStr(1) = '--spider-latency' then begin
    if (ParamStr(2) <> '-c') or (ParamCount <> 5) then
      raise Exception.Create('Pass -c, a profile, a paint fixture folder and the number of openings');
    MeasureSpiderLatency(ExpandFileName(ParamStr(4)), StrToInt(ParamStr(5)));
    Exit;
  end;
  if ParamStr(1) = '--spider-host' then begin
    if (ParamStr(2) <> '-c') or (ParamStr(3) = '') then
      raise Exception.Create('Pass -c and an isolated test directory');
    TestSpiderHost(IncludeTrailingPathDelimiter(ExpandFileName(ParamStr(3))) + 'host\');
    TestSpiderCommands(IncludeTrailingPathDelimiter(ExpandFileName(ParamStr(3))) + 'commands\');
    TestSpiderFirstUse(IncludeTrailingPathDelimiter(ExpandFileName(ParamStr(3))) + 'first\');
    TestSpiderInterruptedRefresh(IncludeTrailingPathDelimiter(ExpandFileName(ParamStr(3))) + 'refresh\');
    TestSpiderNativeManifest(IncludeTrailingPathDelimiter(ExpandFileName(ParamStr(3))),
      IncludeTrailingPathDelimiter(ExpandFileName(ParamStr(3))) + 'native\m\');
    TestSpiderWorker(Check);
    TestSpiderPythonPeer(IncludeTrailingPathDelimiter(ExpandFileName(ParamStr(3))) + 'py-peer\');
    Exit;
  end;
  if ParamStr(1) = '--spider-paint' then begin
    if (ParamStr(2) <> '-c') or (ParamStr(3) = '') then
      raise Exception.Create('Pass -c and an isolated test directory');
    TestSpiderEmptyWorkspace(IncludeTrailingPathDelimiter(ExpandFileName(ParamStr(3))) + 'empty\');
    // A fourth argument 'empty' runs only the empty-workspace check.
    if ParamStr(4) <> 'empty' then
      TestSpiderFirstPaint(IncludeTrailingPathDelimiter(ExpandFileName(ParamStr(3))));
    Exit;
  end;
  if ParamStr(1) = '--python-debug' then begin
    if (ParamStr(2)<>'-c') or (ParamStr(3)='') then
      raise Exception.Create('Pass -c and an isolated test directory');
    Live := GetEnvironmentVariable('LAPIS_M73_LIVE')='1';
    InterpreterA := GetEnvironmentVariableUTF8('LAPIS_M73_PYTHON_A');
    InterpreterB := GetEnvironmentVariableUTF8('LAPIS_M73_PYTHON_B');
    // Offline widgets only persist these paths. Keep machine auto-discovery
    // out of the per-root settings checks, even on hosts with Python installed.
    if not Live then begin
      if InterpreterA='' then InterpreterA := ExpandFileName(ParamStr(3))+'\A\python.exe';
      if InterpreterB='' then InterpreterB := ExpandFileName(ParamStr(3))+'\B\python.exe';
    end;
    if ParamStr(4)='--require-live' then begin
      if not Live then raise Exception.Create('Live Python debugger tests are required (set LAPIS_M73_LIVE=1)');
      if not UsableInterpreter(InterpreterA) or not UsableInterpreter(InterpreterB) or
        SameFileName(ExpandFileName(InterpreterA),ExpandFileName(InterpreterB)) then
        raise Exception.Create('Supply two distinct usable Python interpreters for the live debugger tests');
      if not FileExists(PythonDebugKit+'\adapter.py') or not FileExists(PythonDebugKit+'\debuggee.py') then
        raise Exception.Create('Stage the approved offline debugger kit beside EditorTests');
    end;
    TestPythonDebugModel(ExpandFileName(ParamStr(3))+'\model',@Check);
    TestPythonDebugUI(ExpandFileName(ParamStr(3)),InterpreterA,InterpreterB,Live,@Check);
    Exit;
  end;
  if ParamStr(1) = '--pyright' then begin
    with TPythonLive.Create do try Run finally Free end;
    Exit;
  end;
  if ParamStr(1) = '--python-environment' then begin TestPythonEnvironment(True); Exit end;
  if ParamStr(1) = '--python-projects' then begin PythonProjects; Exit end;
  if ParamStr(1) = '--python-usability' then begin PythonUsability; Exit end;
  if ParamStr(1) = '--python-run' then begin
    with TPythonRun.Create do try Execute finally Free end;
    Exit;
  end;
  if ParamStr(1) = '--python-editor' then begin
    Path := ExtractFilePath(ParamStr(0)) + 'local-editor-' + IntToHex(GetTickCount64,16) + '.cpp';
    Host := TForm.CreateNew(nil);
    try
      Tabs := TPageControl.Create(Host);
      Tabs.Parent := Host;
      PythonEditing;
    finally Host.Free end;
    Exit;
  end;
  if ParamStr(1) = '--measure-sync' then begin MeasureSync; Exit end;
  if ParamStr(1) = '--prepare-recovery' then PrepareRecovery;
  with TDocumentTests.Create do try RunDocuments finally Free end;
  with TRouteTests.Create do try Run finally Free end;
  if ParamStr(1) = '--documents' then Exit;
  if ParamStr(1) = '--toolchains' then
    with TClangdTests.Create do
      try Run finally Free end;
  Path := ExtractFilePath(ParamStr(0)) + 'fixture-' + IntToHex(GetTickCount64, 16) + PathDelim;
  ForceDirectories(Path);
  Path := Path + 'roundtrip.cpp';
  Host := TForm.CreateNew(nil);
  try
    Tabs := TPageControl.Create(Host);
    Tabs.Parent := Host;
    RoundTrip('UTF-8 LF', UTF8String('é中😀'#10'// ok'#10));
    RoundTrip('empty', '');
    RoundTrip('CRLF no final newline', 'abc'#13#10'xyz');
    RoundTrip('CRLF final newline', 'abc'#13#10'xyz'#13#10);
    RoundTrip('BOM', #$EF#$BB#$BF'abc'#10);
    RoundTrip('Windows-1252', 'caf'#$E9#13#10);
    TestPalettes;
    Edit;
    EditorSearch;
    with TSearchTests.Create do try Run finally Free end;
    ProjectTree;
    GitParser;
    TestPreferences;
    with TPlanTests.Create do try Run finally Free end;
    TestPythonEnvironment(False);
    MatchingBrackets;
    PythonEditing;
    TestAskText(@Check);
    TestLanguageGuards(ExtractFilePath(ParamStr(0)) + 'guards\', @Check);
    TestResultLists(ExtractFilePath(ParamStr(0)) + 'results\', @Check);
    if ParamStr(1) = '--toolchains' then Formatting;
  finally Host.Free end;
end;

// A run that was ended leaves copies of unsaved files. The next one would ask whether
// to restore them, and nobody answers. Only without -c, in the folder of the tests.
procedure ForgetEndedRuns;
var Folder, Name: String;
begin
  if ParamStr(2) = '-c' then Exit;
  Folder := ExtractFilePath(ParamStr(0)) + 'config-lazarus\recovery';
  if not DirectoryExists(Folder) then Exit;
  for Folder in TDirectory.GetDirectories(Folder) do begin
    if not StartsText('session-', ExtractFileName(Folder)) then Continue;
    for Name in TDirectory.GetFiles(Folder, '*') do SysUtils.DeleteFile(Name);
    RemoveDir(Folder);
  end;
end;

begin
  ForgetEndedRuns;
  try
    RunSuite;
  except
    on E: Exception do begin
      WriteLn('FAIL ', E.ClassName, ' ', E.Message);
      Halt(1);
    end;
  end;
  if Failures > 0 then Halt(1);
end.
