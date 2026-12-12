// SPDX-License-Identifier: GPL-2.0-or-later
program EditorTests;

{$mode delphi}{$H+}{$codepage utf8}

uses Interfaces, Forms, SysUtils, Classes, ComCtrls, LclEditor, FpcFiles, ClangdSupport;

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

begin
  Application.Initialize;
  if ParamStr(1) = '--toolchains' then
    with TClangdTests.Create do
      try Run finally Free end;
  Path := ExtractFilePath(ParamStr(0)) + 'roundtrip.cpp';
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
  finally Host.Free end;
  if Failures > 0 then Halt(1);
end.
