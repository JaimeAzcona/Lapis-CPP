// SPDX-License-Identifier: GPL-2.0-or-later
program EditorTests;

{$mode delphi}{$H+}{$codepage utf8}

uses Interfaces, Forms, SysUtils, Classes, ComCtrls, LclEditor, FpcFiles;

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

begin
  Application.Initialize;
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
