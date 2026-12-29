// SPDX-License-Identifier: GPL-2.0-or-later
// What semantic discovery costs the editor: the real main form, editor, engine and
// language servers. Both arms run in one process with the same files and servers. In
// graph-off Spiderweb is open in the same way, but discovery is switched off.
//   DiscoveryBench <c|cpp|py> -c <profile> <work folder> <csv> <natural pairs> <forced attempts> <seed> <window rounds>
// Natural: the user edits, looks at the graph, asks about a symbol, goes back after a
// random time and gives a command. Forced: discovery goes on behind the source, which the
// product never does, and the command is given right after a request of the named method was sent. See docs/milestones/M8_ACCEPTANCE.md, items 7 to 9.
program DiscoveryBench;

{$mode delphi}{$H+}{$codepage utf8}

{$IFNDEF LAPIS_SPIDER_SEMANTICS}{$FATAL This measures nothing without the engine.}{$ENDIF}
{$IFNDEF LAPIS_QUAL_TICKS}{$FATAL The broker does not add up its time.}{$ENDIF}

uses
  Interfaces, Windows, SysUtils, StrUtils, Classes, Math, Forms, Controls, StdCtrls, Menus, LCLType, SynEditKeyCmds,
  LclMain, LclEditor, LclLanguage, LspSession, LspLifecycle, SpiderBroker, SpiderDiscovery;

type
  TArm = (arOff, arOn);
  TActionKind = (akDefinition, akCompletion, akDiagnostics);

  // Asks the UI thread for an answer about once in a millisecond.
  TWatch = class(TThread)
  protected
    procedure Execute; override;
  public
    Window: HWND;
    Csv: TStringList; // only touched when the thread has ended
  end;

const
  ArmName: array[TArm] of String = ('off', 'on');
  ActionName: array[TActionKind] of String = ('definition', 'completion', 'diagnostics');
  Functions = 150;
  TimeoutMs = 10000;

var
  Frequency, Began: Int64;
  Kind, Root, MainFile, OtherFile: String;
  Phase: PAnsiChar; // replaced as a whole, because the other thread reads it
  Csv: TStringList;
  Watch: TWatch;
  Marker: Integer;
  Sent, Overlaps: Int64;
  Target: TPoint; // the symbol of the analysis
  Collided: Boolean;

// What the graph has used of the UI thread so far, without painting. Read by the other
// thread while it changes, which is exact enough: nothing here is a String.
function GraphWork: Int64;
begin Result := MainForm.Discovery.Work + Int64(MainForm.Discovery.Broker.Stats.TickWallTicks) end;

function Counter: Int64;
begin QueryPerformanceCounter(Result) end;

function Ms(Ticks: Int64): Double;
begin Result := Ticks * 1000.0 / Frequency end;

procedure Need(Ok: Boolean; const What: String);
begin
  if not Ok then raise Exception.Create(What);
end;

procedure SetPhase(Arm: TArm; const Name: String);
begin
  Phase := StrNew(PAnsiChar(AnsiString(ArmName[Arm] + ',' + Name))); // a few hundred short texts, not freed
end;

procedure TWatch.Execute;
var Start, Work: Int64; Took: Double; Answer: PtrUInt; Was: String;
begin
  while not Terminated do begin
    Was := StrPas(Phase);
    Work := GraphWork;
    Start := Counter;
    Answer := 0;
    SendMessageTimeout(Window, WM_NULL, 0, 0, SMTO_NORMAL, TimeoutMs, Answer);
    Took := Ms(Counter - Start);
    if Took >= 3 then Csv.Add(Format('wait,%s,%.1f,%.3f,%.3f', [Was, Ms(Start - Began), Took, Ms(GraphWork - Work)]));
    Sleep(1);
  end;
end;

procedure Spin;
var None: THandle;
begin
  Application.ProcessMessages;
  None := 0;
  MsgWaitForMultipleObjects(0, None, False, 1, QS_ALLINPUT);
end;

procedure Pause(Time: Integer);
var T: QWord;
begin
  T := GetTickCount64 + QWord(Time);
  while GetTickCount64 < T do Spin;
end;

{ Files }

procedure Save(const Path, Text: String);
var F: TFileStream;
begin
  F := TFileStream.Create(Path, fmCreate);
  try F.WriteBuffer(Text[1], Length(Text)) finally F.Free end;
end;

procedure WriteFiles;
var I: Integer; A, B, Head: String;
begin
  A := ''; B := ''; Head := '';
  if Kind = 'py' then begin
    MainFile := Root + 'main.py'; OtherFile := Root + 'shapes.py';
    A := 'from shapes import *'#10#10'# note'#10#10;
    for I := 0 to Functions - 1 do begin
      B := B + Format('def shape_%d(a, b=1):'#10'    if a > b:'#10'        return a + b'#10'    return a * %d'#10#10#10, [I, I]);
      A := A + Format('def use_%d(value):'#10'    total = shape_%d(value) + shape_%d(value, 2)'#10'    return total + common(value)'#10#10#10, [I, I, (I * 7) mod Functions]);
    end;
    B := 'def common(value):'#10'    return value'#10#10#10 + B;
  end else begin
    MainFile := Root + 'main.' + Kind; OtherFile := Root + 'shapes.' + Kind;
    A := '#include "shapes.h"'#10#10'/* note */'#10#10;
    Head := '#pragma once'#10'int common(int value);'#10;
    B := '#include "shapes.h"'#10#10'int common(int value) { return value; }'#10#10;
    for I := 0 to Functions - 1 do begin
      Head := Head + Format('int shape_%d(int a, int b);'#10, [I]);
      B := B + Format('int shape_%d(int a, int b) {'#10'    if (a > b)'#10'        return a + b;'#10'    return a * %d;'#10'}'#10#10, [I, I]);
      A := A + Format('int use_%d(int value) {'#10'    int total = shape_%d(value, 1) + shape_%d(value, 2);'#10'    return total + common(value);'#10'}'#10#10, [I, I, (I * 7) mod Functions]);
    end;
    Save(Root + 'shapes.h', Head);
  end;
  Save(MainFile, A);
  Save(OtherFile, B);
end;

{ The window }

function MenuItem(const Path: String): TMenuItem;
var Part, S: String; I: Integer; Next: TMenuItem;
begin
  Result := MainForm.MainMenu.Items;
  for Part in Path.Split(['|']) do begin
    Next := nil;
    for I := 0 to Result.Count - 1 do begin
      S := StringReplace(StringReplace(Result.Items[I].Caption, '&', '', [rfReplaceAll]), '...', '', [rfReplaceAll]);
      if Pos(#9, S) > 0 then S := Copy(S, 1, Pos(#9, S) - 1);
      if SameText(S, Part) then Next := Result.Items[I];
    end;
    Need(Next <> nil, 'no menu ' + Path);
    Result := Next;
  end;
end;

function FindButton(Parent: TWinControl; const Title: String): TButton;
var I: Integer;
begin
  Result := nil;
  for I := 0 to Parent.ControlCount - 1 do begin
    if (Parent.Controls[I] is TButton) and SameText(StringReplace(TButton(Parent.Controls[I]).Caption, '&', '', []), Title) then
      Exit(TButton(Parent.Controls[I]));
    if Parent.Controls[I] is TWinControl then Result := FindButton(TWinControl(Parent.Controls[I]), Title);
    if Result <> nil then Exit;
  end;
end;

procedure ShowGraph;
begin MenuItem('View|Spiderweb').Click end;

procedure ShowSource;
var B: TButton;
begin
  B := FindButton(MainForm, 'Source');
  Need(B <> nil, 'no button Source');
  B.Click;
end;

function Session: TLspSession;
begin Result := MainForm.Language.SessionFor(MainFile) end;

function Editor: TEditor;
begin
  if (MainForm.Editor = nil) or not SameFileName(MainForm.Editor.FileName, MainFile) then MainForm.OpenFile(MainFile);
  Result := MainForm.Editor;
end;

function LineWith(const S: String): Integer;
begin
  for Result := 0 to Editor.Text.Lines.Count - 1 do if Pos(S, Editor.Text.Lines[Result]) > 0 then Exit;
  Need(False, 'no line with ' + S);
end;

// Nothing is owed or under way, so that no attempt pays for the one before.
procedure Idle;
var T: QWord; Busy: Boolean;
begin
  T := GetTickCount64 + 60000;
  repeat
    Spin;
    Busy := (Session = nil) or (Session.State <> csReady) or not Session.Quiet or (Session.SideOwed > 0);
    if MainForm.Discovery <> nil then Busy := Busy or (MainForm.Discovery.Broker.InFlight > 0);
  until not Busy or (GetTickCount64 > T);
  Need(not Busy, 'the servers do not come to rest: ' + MainForm.LanguageStatus.Caption);
end;

function Problems(const Part: String): Boolean;
var I: Integer; List: TLspDiagnostics;
begin
  Result := False;
  List := Session.Diagnostics(MainFile);
  for I := 0 to High(List) do Result := Result or (Pos(Part, List[I].Message) > 0);
end;

{ Attempts }

// Switching discovery off does not end what the user asked for.
procedure Choose(Arm: TArm);
begin
  MainForm.Discovery.Cancel;
  MainForm.Discovery.Enabled := Arm = arOn;
  Idle;
end;

// From the command to its result in the editor. A missing one counts as the timeout.
function Perform(Action: TActionKind; const Method: String): Double;
var Start: Int64; Line: Integer; Name: String; Done: Boolean;

  // Waits until a request of this method is sent. '': nothing to wait for.
  procedure Collide;
  var T, First: Int64;
  begin
    if Method = '' then Exit;
    First := MainForm.Discovery.Broker.Stats.Started;
    MainForm.Discovery.Visible := True;
    MainForm.Discovery.Analyze(MainFile, Target.Y, Target.X);
    T := Counter;
    repeat
      Spin;
      Collided := (Session.SideOwed > 0) and (MainForm.Discovery.Broker.Stats.Started > First) and
        (MainForm.Discovery.Broker.LastMethod = Method);
    until Collided or (Ms(Counter - T) > 8000);
  end;

begin
  Result := TimeoutMs;
  Done := False;
  case Action of
    akDefinition: begin
      Line := LineWith('use_' + IntToStr(Random(Functions)) + '(') + 1;
      Editor.Text.LogicalCaretXY := Point(Pos('shape_', Editor.Text.Lines[Line]) + 2, Line + 1);
      Name := Copy(Editor.Text.Lines[Line], Pos('shape_', Editor.Text.Lines[Line]), 20);
      Name := Copy(Name, 1, Pos('(', Name));
      Collide;
      Start := Counter;
      MenuItem('Search|Goto Implementation').Click;
      repeat
        Spin;
        Done := (MainForm.Editor <> nil) and not SameFileName(MainForm.Editor.FileName, MainFile) and
          (Pos(Name, MainForm.Editor.Text.LineText) > 0);
      until Done or (Ms(Counter - Start) > TimeoutMs);
    end;
    akCompletion: begin
      Line := LineWith('return total + common(');
      Editor.Text.LogicalCaretXY := Point(Pos('common(', Editor.Text.Lines[Line]) + 3, Line + 1);
      Collide;
      Start := Counter;
      MenuItem('Search|Code Completion').Click;
      repeat
        Spin;
        Done := MainForm.Language.CompletionList.Visible and (Pos('common', MainForm.Language.CompletionList.Items.Text) > 0);
      until Done or (Ms(Counter - Start) > TimeoutMs);
    end;
    akDiagnostics: begin
      Inc(Marker);
      Name := 'missing_' + IntToStr(Marker);
      Line := LineWith('return total + common(');
      Editor.Text.LogicalCaretXY := Point(Pos('total', Editor.Text.Lines[Line]), Line + 1);
      Collide;
      Start := Counter;
      Editor.Text.InsertTextAtCaret(Name + ' + ');
      repeat Spin; Done := Problems(Name) until Done or (Ms(Counter - Start) > TimeoutMs);
    end;
  end;
  if Done then Result := Ms(Counter - Start);
  // Back to where it was. This is not measured.
  case Action of
    akCompletion: MainForm.Language.CompletionList.Hide;
    akDiagnostics: begin
      Editor.Text.Undo;
      Start := Counter;
      while Problems(Name) and (Ms(Counter - Start) < TimeoutMs) do Spin;
    end;
  end;
  Editor;
end;

procedure Attempt(Arm: TArm; const Method: String; Pair, First: Integer; Action: TActionKind; Wait, Symbol: Integer);
var Before: Int64; Took: Double; Line: Integer; Why: String; Forced: Boolean;
begin
  Forced := Method <> '';
  SetPhase(Arm, 'between');
  Choose(Arm);
  // An edit, so that what was known before is outdated.
  Line := LineWith('note');
  Editor.Text.LogicalCaretXY := Point(Pos('note', Editor.Text.Lines[Line]), Line + 1);
  Editor.Text.InsertTextAtCaret('x');
  Pause(700);
  Editor.Text.Undo;
  Line := LineWith('use_' + IntToStr(Symbol) + '(') + 1;
  Editor.Text.LogicalCaretXY := Point(Pos('shape_', Editor.Text.Lines[Line]) + 2, Line + 1);
  SetPhase(Arm, 'show graph');
  ShowGraph;
  Before := MainForm.Discovery.Broker.Stats.Started;
  Spin;
  SetPhase(Arm, 'graph');
  Target := Point(Editor.Text.LogicalCaretXY.X, Line + 1);
  if (Arm = arOn) and not Forced then begin
    Why := MainForm.Discovery.Analyze(MainFile, Target.Y, Target.X);
    Need(Why = '', 'the analysis does not begin: ' + Why);
  end;
  Pause(Wait);
  SetPhase(Arm, 'to source');
  ShowSource;
  SetPhase(Arm, ActionName[Action]);
  Collided := Session.SideOwed > 0;
  Took := Perform(Action, IfThen(Arm = arOn, Method));
  MainForm.Discovery.Visible := False;
  SetPhase(Arm, 'between');
  Inc(Sent, MainForm.Discovery.Broker.Stats.Started - Before);
  if Arm = arOff then Need(MainForm.Discovery.Broker.Stats.Started = Before, 'graph-off sent a request');
  if Collided then Inc(Overlaps);
  Csv.Add(Format('%s,%s,%s,%d,%d,%d,%d,%.3f,%s', [IfThen(Forced, 'forced', 'natural'), ArmName[Arm], ActionName[Action],
    Pair, First, Wait, Ord(Collided), Took, Method]));
end;

procedure Pair(const Method: String; Action: TActionKind; Number: Integer);
var Wait, Symbol: Integer; First: TArm;
begin
  Wait := 50 + Random(1500);
  Symbol := Random(Functions);
  First := TArm(Number and 1);
  Attempt(First, Method, Number, 1, Action, Wait, Symbol);
  Attempt(TArm(1 - Ord(First)), Method, Number, 2, Action, Wait, Symbol);
end;

procedure Natural(Count: Integer);
var I: Integer; Action: TActionKind;
begin
  for Action := Low(Action) to High(Action) do
    for I := 1 to Count do Pair('', Action, I);
end;

// This many attempts that did meet a request of the method, for each method.
procedure Forced(Count: Integer);
var I, Met: Integer; Before: Int64; Method: String;
begin
  for Method in TArray<String>.Create(DefinitionMethod, ReferencesMethod, PrepareMethod, IncomingMethod, OutgoingMethod) do begin
    if not SemanticPermit(Session, Method) or not Session.SideAllowed(Method) then begin WriteLn('not asked: ', Method); Continue end;
    I := 0;
    Met := 0;
    while (Met < Count) and (I < 2 * Count) do begin
      Inc(I);
      Before := Overlaps;
      Pair(Method, TActionKind(I mod 3), I);
      Inc(Met, Ord(Overlaps > Before));
    end;
    Need(Met >= Count, Format('only %d of %d attempts met %s', [Met, I, Method]));
  end;
end;

// What the user does with the window while discovery works.
procedure Window(Arm: TArm);
var I, K: Integer; Graph: TWinControl; Line: Integer;
begin
  SetPhase(Arm, 'between');
  Choose(Arm);
  Line := LineWith('note');
  Editor.Text.LogicalCaretXY := Point(Pos('note', Editor.Text.Lines[Line]), Line + 1);
  Editor.Text.InsertTextAtCaret('x');
  Editor.Text.Undo;
  SetPhase(Arm, 'show graph');
  ShowGraph;
  Spin;
  if Arm = arOn then MainForm.Discovery.Analyze(MainFile, LineWith('return total + common(') + 1, 22);
  SetPhase(Arm, 'pan and zoom');
  Graph := Screen.ActiveControl;
  for I := 1 to 60 do begin
    if Graph <> nil then
      for K in TArray<Integer>.Create(VK_LEFT, VK_DOWN, VK_ADD, VK_SUBTRACT, VK_RIGHT, VK_UP) do begin
        PostMessage(Graph.Handle, WM_KEYDOWN, K, 1);
        PostMessage(Graph.Handle, WM_KEYUP, K, LPARAM($C0000001));
        Pause(8);
      end;
  end;
  SetPhase(Arm, 'resize');
  for I := 1 to 10 do begin
    MainForm.SetBounds(0, 0, 1200 - 20 * (I and 1), 800 - 20 * (I and 1));
    Pause(60);
  end;
  SetPhase(Arm, 'switch views');
  for I := 1 to 10 do begin ShowSource; Pause(80); ShowGraph; Pause(80) end;
  SetPhase(Arm, 'open file');
  for I := 1 to 5 do begin MainForm.OpenFile(OtherFile); Pause(80); Editor; ShowGraph; Pause(80) end;
  SetPhase(Arm, 'to source');
  ShowSource;
  SetPhase(Arm, 'typing');
  Line := LineWith('note');
  Editor.Text.LogicalCaretXY := Point(Pos('note', Editor.Text.Lines[Line]), Line + 1);
  for I := 1 to 60 do begin Editor.Text.CommandProcessor(ecChar, 'x', nil); Pause(30) end;
  for I := 1 to 60 do Editor.Text.Undo;
  SetPhase(Arm, 'between');
end;

var I: Integer; T: QWord; S: TStringList;
begin
  Kind := ParamStr(1);
  QueryPerformanceFrequency(Frequency);
  DefaultFormatSettings.DecimalSeparator := '.';
  Csv := TStringList.Create;
  Root := IncludeTrailingPathDelimiter(ExpandFileName(ParamStr(4)));
  ForceDirectories(Root);
  RandSeed := StrToInt(ParamStr(8));
  WriteFiles;
  Application.Initialize;
  try
    Application.CreateForm(TMainForm, MainForm);
    MainForm.SetBounds(0, 0, 1200, 800);
    MainForm.Show;
    MainForm.OpenFile(OtherFile);
    MainForm.OpenFile(MainFile);
    T := GetTickCount64 + 60000;
    while ((Session = nil) or (Session.State <> csReady)) and (GetTickCount64 < T) do Spin;
    ShowGraph;
    Need(MainForm.Discovery <> nil, 'this program has no discovery');
    T := GetTickCount64 + 60000;
    while (MainForm.Discovery.Outlined < 2) and (GetTickCount64 < T) do Spin;
    Need(MainForm.Discovery.Outlined >= 2, 'discovery does not work: ' + MainForm.Discovery.Status);
    ShowSource;
    Began := Counter;
    SetPhase(arOff, 'between');
    Watch := TWatch.Create(True);
    Watch.Window := MainForm.Handle;
    Watch.Csv := TStringList.Create;
    Watch.Priority := tpHighest;
    Watch.Start;
    // on, off, off, on: neither arm has the cold start, or always follows the other.
    for I := 0 to 2 * StrToInt(ParamStr(9)) - 1 do Window(TArm(Ord((I and 3) in [0, 3])));
    Natural(StrToInt(ParamStr(6)));
    Forced(StrToInt(ParamStr(7)));
    Watch.Terminate;
    while not Watch.Finished do Spin; // it may wait for an answer of this thread
    Watch.WaitFor;
    Csv.AddStrings(Watch.Csv);
    Need(Sent > 0, 'graph-on sent no request');
    Need(GraphWork > 0, 'the time of the graph is not counted');
    Csv.Add(Format('total,requests,%d,overlaps,%d,longest engine step ms,%.1f,%s,all graph work ms,%.0f', [Sent, Overlaps, MainForm.Discovery.LongestUs / 1000, MainForm.Discovery.LongestKind, Ms(GraphWork)]));
    Csv.SaveToFile(ParamStr(5));
    WriteLn('DONE ', Kind, ', ', Sent, ' graph requests, ', Overlaps, ' commands while one was owed');
    Flush(Output);
    Editor.Text.Modified := False;
    TerminateProcess(GetCurrentProcess, 0); // the exit is tested elsewhere
  except
    on E: Exception do begin
      WriteLn('FAIL ', E.Message);
      DumpExceptionBackTrace(Output);
      Csv.SaveToFile(ParamStr(5));
      Flush(Output);
      TerminateProcess(GetCurrentProcess, 1);
    end;
  end;
end.
