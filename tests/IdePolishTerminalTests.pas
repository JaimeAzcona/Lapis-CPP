// SPDX-License-Identifier: GPL-2.0-or-later
unit IdePolishTerminalTests;
{$mode delphi}{$H+}

interface

uses Windows, fpcunit, testregistry, TerminalScreen, TerminalKeys;

type
  TIdePolishTerminalTests = class(TTestCase)
  private
    FInput: RawByteString;
    procedure Capture(const Data: RawByteString);
  published
    procedure HistoryAndTypingRevealPrompt;
    procedure ShrinkKeepsPromptAndScrollback;
    procedure ShrinkBelowCursorKeepsVisibleRows;
    procedure AlternateResizePreservesOnlyShellHistory;
    procedure ResizeAtRightMargin;
    procedure RestartClearsScrollbackAndInputModes;
    procedure ReverseTabAndHistoryKeys;
  end;

implementation

uses Forms, Controls, LCLType, LclTerminal;

type
  TTestTerminal = class(TTerminalControl);

procedure TIdePolishTerminalTests.Capture(const Data: RawByteString);
begin
  FInput := FInput + Data;
end;

procedure TIdePolishTerminalTests.HistoryAndTypingRevealPrompt;
var Host: TForm; Terminal: TTestTerminal; Key: Word; Ch: TUTF8Char;
begin
  Host := TForm.CreateNew(nil);
  try
    Terminal := TTestTerminal.Create(Host);
    Terminal.Parent := Host;
    Terminal.OnInput := Capture;
    Terminal.Screen.Resize(20, 2);
    Terminal.Screen.Feed('old'#13#10'output'#13#10'>');
    Terminal.ScrollLines(1);
    AssertEquals(1, Terminal.ScrollOffset);
    Key := VK_UP;
    Terminal.ProcessKeyDown(Key, []);
    AssertEquals(0, Key);
    AssertEquals(#27'[A', String(FInput));
    AssertEquals('History must reveal the shell prompt', 0, Terminal.ScrollOffset);
    Terminal.ScrollLines(1);
    Ch := 'x';
    Terminal.UTF8KeyPress(Ch);
    AssertEquals(#27'[Ax', String(FInput));
    AssertEquals('Typing must reveal the shell prompt', 0, Terminal.ScrollOffset);
  finally Host.Free end;
end;

procedure TIdePolishTerminalTests.ShrinkKeepsPromptAndScrollback;
var S: TTerminalScreen;
begin
  S := TTerminalScreen.Create(8, 4);
  try
    S.Feed('one'#13#10'two'#13#10'three'#13#10'four'#13#10'>');
    S.Resize(6, 2);
    AssertEquals(3, S.HistoryCount);
    AssertEquals(1, S.CursorY);
    S.Feed('ls');
    AssertTrue(S.DisplayText(0, 0, 5, 4) = 'one'#13#10'two'#13#10'three'#13#10'four'#13#10'>ls');
    S.Resize(6, 1);
    AssertEquals(4, S.HistoryCount);
    AssertTrue(S.DisplayText(0, 4, 5, 4) = '>ls');
  finally S.Free end;
end;

procedure TIdePolishTerminalTests.ShrinkBelowCursorKeepsVisibleRows;
var S: TTerminalScreen;
begin
  S := TTerminalScreen.Create(8, 5);
  try
    S.Feed('one'#13#10'>');
    S.Resize(8, 3);
    AssertEquals(0, S.HistoryCount);
    AssertEquals(1, S.CursorY);
    AssertTrue(S.DisplayText(0, 0, 7, 1) = 'one'#13#10'>');
  finally S.Free end;
end;

procedure TIdePolishTerminalTests.AlternateResizePreservesOnlyShellHistory;
var S: TTerminalScreen;
begin
  S := TTerminalScreen.Create(8, 4);
  try
    S.Feed('one'#13#10'two'#13#10'three'#13#10'>');
    S.Feed(#27'[?1049ha'#13#10'b'#13#10'c'#13#10'd'#13#10'e');
    S.Resize(8, 2);
    AssertEquals(0, S.HistoryCount);
    AssertTrue(S.DisplayText(0, 0, 7, 1) = 'd'#13#10'e');
    S.Feed(#27'[?1049lls');
    AssertEquals(2, S.HistoryCount);
    AssertTrue(S.DisplayText(0, 0, 7, 3) = 'one'#13#10'two'#13#10'three'#13#10'>ls');
  finally S.Free end;
end;

procedure TIdePolishTerminalTests.ResizeAtRightMargin;
var S: TTerminalScreen;
begin
  S := TTerminalScreen.Create(4, 2);
  try
    S.Feed('abcd');
    S.Resize(6, 2);
    S.Feed('ef');
    AssertTrue(S.DisplayText(0, 0, 5, 0) = 'abcdef');
    S.Resize(6, 3);
    S.Feed('g');
    AssertTrue(S.DisplayText(0, 0, 5, 1) = 'abcdef'#13#10'g');
  finally S.Free end;
end;

procedure TIdePolishTerminalTests.RestartClearsScrollbackAndInputModes;
var S: TTerminalScreen;
begin
  S := TTerminalScreen.Create(8, 1);
  try
    S.Feed('old'#13#10'prompt'#27'[?1h'#27'[?2004h');
    AssertEquals(1, S.HistoryCount);
    S.Reset;
    AssertEquals(0, S.HistoryCount);
    AssertFalse(S.ApplicationCursor);
    AssertFalse(S.BracketedPaste);
    S.Feed('new'#13#10'>');
    AssertTrue(S.DisplayText(0, 0, 7, 1) = 'new'#13#10'>');
  finally S.Free end;
end;

procedure TIdePolishTerminalTests.ReverseTabAndHistoryKeys;
var Key: TTerminalKeyResult;
begin
  Key := RouteTerminalKey(VK_TAB, False, True, False, False, False);
  AssertTrue((Key.Route = trInput) and (Key.Data = #27'[Z'));
  Key := RouteTerminalKey(VK_TAB, False, False, False, False, False);
  AssertTrue(Key.Data = #9);
  Key := RouteTerminalKey(VK_UP, False, False, False, False, False);
  AssertTrue(Key.Data = #27'[A');
  Key := RouteTerminalKey(VK_DOWN, False, False, False, False, True);
  AssertTrue(Key.Data = #27'OB');
end;

initialization
  RegisterTest(TIdePolishTerminalTests);
end.
