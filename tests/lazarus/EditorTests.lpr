// SPDX-License-Identifier: GPL-2.0-or-later
program EditorTests;

{$mode delphi}{$H+}{$codepage utf8}

uses Interfaces, Forms, SysUtils, Classes, ComCtrls, LclEditor, FpcFiles, ClangdSupport, FormatSupport, FolderSearch, LclMain, GitPanel, LclOptions, DevProject, ProjectTypes;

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
    E.Save(Path);
    Output := TFile.ReadAllBytes(Path);
    Check((Length(B) = Length(Output)) and
      ((Length(B) = 0) or CompareMem(@B[0], @Output[0], Length(B))), Name);
  finally E.Free end;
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

procedure ProjectTree;
var D: String; I: Integer; Source: String;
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
    MainForm.MainMenu.Items[0].Items[4].Click;
    MainForm.OpenFile(D + 'LegacyProject.dev');
    Check((MainForm.ProjectView.Items.Count = 4) and
      (MainForm.ProjectView.Items[2].Text = 'geometry.h'), 'all four project units including header');
    MainForm.ProjectView.Selected := MainForm.ProjectView.Items[3];
    MainForm.ProjectViewDblClick(nil);
    Check(SameFileName(MainForm.Editor.FileName, D + 'util.c') and (MainForm.ProjectView.Items.Count = 4),
      'tree opens C source without duplicating node');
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

procedure TestPreferences;
var A, B: TPreferences; Ini: String;
begin
  Ini := ExtractFilePath(Path) + 'settings folder\devcpp.ini';
  A.Read(Ini);
  Check(A.UseClangd and A.UseCMake and (A.Recovery = 15) and not A.FormatOnSave, 'default tools');
  ForceDirectories(ExtractFileDir(Ini));
  TFile.WriteAllText(Ini, '[Other]' + LineEnding + 'keep=1' + LineEnding);
  A.ClangdPath := UTF8String('C:\路径 with spaces\clangd.exe');
  A.CMakePath := 'C:\tools\cmake.exe';
  A.UseCMake := False;
  A.UseClangd := False;
  A.Dark := True;
  A.Profile := 1;
  A.Recovery := 30;
  A.FormatOnSave := True;
  A.Style := 2;
  A.Indent := 6;
  A.Limit := 115;
  A.Save(Ini);
  B.Read(Ini);
  Check((B.ClangdPath = A.ClangdPath) and (B.CMakePath = A.CMakePath) and B.Dark and
    not B.UseCMake and not B.UseClangd and B.FormatOnSave and (B.Profile = 1) and (B.Recovery = 30),
    'settings round trip with Unicode and spaces');
  Check((Pos('keep=1', TFile.ReadAllText(Ini)) > 0) and (Pos('BasedOnStyle: Google', B.Command) > 0)
    and (Pos('IndentWidth: 6', B.Command) > 0) and (Pos('ColumnLimit: 115', B.Command) > 0),
    'preserve unrelated keys and generate formatter arguments');
end;

procedure RunSuite;
begin
  Application.Initialize;
  if ParamStr(1) = '--prepare-recovery' then PrepareRecovery;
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
    Edit;
    with TSearchTests.Create do try Run finally Free end;
    ProjectTree;
    GitParser;
    TestPreferences;
    if ParamStr(1) = '--toolchains' then Formatting;
  finally Host.Free end;
end;

begin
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
