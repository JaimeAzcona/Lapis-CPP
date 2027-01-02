// SPDX-License-Identifier: GPL-2.0-or-later
// What semantic discovery costs the editor: the real main form, editor, engine and
// language servers. Both arms run in one process with the same files and servers. In
// graph-off Spiderweb is open in the same way, but discovery is switched off.
//   DiscoveryBench <c|cpp|py> -c <profile> <work folder> <csv> <natural pairs> <forced attempts> <seed> <window rounds> [tick|paint|view]
// The last one puts a fault of 60 ms into each round with discovery, to prove that it is
// found: into the engine, or into painting the list of reports. "view" measures the largest
// views of symbols instead, in the real window: see LargeViews.
// Natural: the user edits, looks at the graph, asks about a symbol, goes back after a
// random time and gives a command. Forced: discovery goes on behind the source, which the
// product never does, and the command is given right after a request of the named method was sent. See docs/milestones/M8_ACCEPTANCE.md, items 7 to 9.
program DiscoveryBench;

{$mode delphi}{$H+}{$codepage utf8}

{$IFNDEF LAPIS_SPIDER_SEMANTICS}{$FATAL This measures nothing without the engine.}{$ENDIF}
{$IFNDEF LAPIS_QUAL_TICKS}{$FATAL The broker does not add up its time.}{$ENDIF}

uses
  Interfaces, Windows, SysUtils, StrUtils, Classes, Math, Forms, Controls, StdCtrls, ExtCtrls, ComCtrls, Menus, LCLType, SynEditKeyCmds,
  LclMain, LclEditor, LclLanguage, LspSession, LspLifecycle, SpiderBroker, SpiderDiscovery, SpiderExplore, LclSpiderweb, LclSpiderReports,
  LclSpiderExplore;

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
    Asked: Integer;
  end;

const
  ArmName: array[TArm] of String = ('off', 'on');
  ActionName: array[TActionKind] of String = ('definition', 'completion', 'diagnostics');
  Functions = 150;
  Kinds = 12; // classes with bases in each file of C++
  Dense = 320; // functions of the largest view
  TimeoutMs = 10000;
  FaultMs = 60;
  LookMs = 3000;

var
  Frequency, Began: Int64;
  Kind, Root, MainFile, OtherFile, DenseFile: String;
  Phase: PAnsiChar; // arm, step and round. Replaced as a whole, because the other thread reads it
  Round: Integer; // of the window steps, from 1. 0: none of them
  Csv: TStringList;
  Watch: TWatch;
  Marker: Integer;
  Sent, Overlaps: Int64;
  Target: TPoint; // the symbol of the analysis
  Collided: Boolean;
  UiThread: THandle;
  Rate: Double; // cycles of the UI thread in one ms of computing
  // Work of discovery outside of the ticks of engine and broker, which count themselves.
  // Version is odd while these change, because the other thread reads them.
  Version, Depth: Integer;
  Spent, OuterBegan, OuterTicks: Int64;
  Pane: TSpiderReports;
  Fault: String;
  FaultDue: Boolean;
  Refresh, Change, Explore: TNotifyEvent; // of the product

function QueryThreadCycleTime(Thread: THandle; out Cycles: QWord): LongBool; stdcall; external 'kernel32.dll';

function CreateWaitableTimerExW(Security: Pointer; Name: PWideChar; Flags, Access: DWORD): THandle; stdcall; external 'kernel32.dll';

function Counter: Int64;
begin QueryPerformanceCounter(Result) end;

function Ms(Ticks: Int64): Double;
begin Result := Ticks * 1000.0 / Frequency end;

function Cycles: QWord;
begin QueryThreadCycleTime(UiThread, Result) end;

function EngineTicks: Int64;
begin Result := MainForm.Discovery.Work + Int64(MainForm.Discovery.Broker.Stats.TickWallTicks) end;

// All that discovery has used of the UI thread so far, also of what goes on right now:
// a message inside of it can answer the other thread.
function GraphWork: Int64;
var V: Integer;
begin
  repeat
    V := Version;
    if Depth > 0 then Result := Spent + OuterTicks + Counter - OuterBegan else Result := Spent + EngineTicks;
  until not Odd(V) and (V = Version);
end;

type
  TPart = record Began: Int64; Cycles: QWord end;

procedure Enter(out Part: TPart);
begin
  Part.Cycles := Cycles;
  Part.Began := Counter;
  if Depth = 0 then begin
    Inc(Version);
    OuterBegan := Part.Began;
    OuterTicks := EngineTicks;
    Depth := 1;
    Inc(Version);
  end else Inc(Depth);
end;

// Kind and Code only describe the longer parts in the results.
procedure Leave(const Part: TPart; Kind: PAnsiChar; Code: UINT = 0);
var Took: Int64; Used: QWord;
begin
  Took := Counter - Part.Began;
  if Depth = 1 then begin
    Inc(Version);
    // Ticks inside of this part count themselves.
    Inc(Spent, Counter - OuterBegan - (EngineTicks - OuterTicks));
    Depth := 0;
    Inc(Version);
  end else Dec(Depth);
  Used := Cycles - Part.Cycles;
  if Ms(Took) >= 3 then
    Csv.Add(Format('part,%s,%.1f,%.3f,%.3f,%d,%s %x', [StrPas(Phase), Ms(Part.Began - Began), Ms(Took), Used / Rate, Depth, StrPas(Kind), Code]));
end;

{ Counting the work of the report pane }

type
  // Layout that LCL does outside of any message. These replace the class of the pane, of
  // its row of buttons and of its list, so they must not have fields.
  TCountedPane = class(TSpiderReports)
  protected
    procedure AlignControls(Control: TControl; var Space: TRect); override;
    procedure DoAutoSize; override;
    procedure DoSendBoundsToInterface; override;
    procedure UpdateShowing; override;
  end;
  TCountedTools = class(TFlowPanel)
  protected
    procedure AlignControls(Control: TControl; var Space: TRect); override;
    procedure DoAutoSize; override;
    procedure DoSendBoundsToInterface; override;
    procedure UpdateShowing; override;
  end;
  TCountedList = class(TListView)
  protected
    procedure DoSendBoundsToInterface; override;
    procedure UpdateShowing; override;
  end;
  THandlers = class
    class procedure Refreshed(Sender: TObject);
    class procedure Changed(Sender: TObject);
    class procedure Explored(Sender: TObject);
  end;

procedure TCountedPane.AlignControls(Control: TControl; var Space: TRect);
var P: TPart;
begin Enter(P); try inherited finally Leave(P, 'pane align') end end;

procedure TCountedPane.DoAutoSize;
var P: TPart;
begin Enter(P); try inherited finally Leave(P, 'pane autosize') end end;

procedure TCountedPane.DoSendBoundsToInterface;
var P: TPart;
begin Enter(P); try inherited finally Leave(P, 'pane bounds') end end;

procedure TCountedPane.UpdateShowing;
var P: TPart;
begin Enter(P); try inherited finally Leave(P, 'pane showing') end end;

procedure TCountedTools.AlignControls(Control: TControl; var Space: TRect);
var P: TPart;
begin Enter(P); try inherited finally Leave(P, 'buttons align') end end;

procedure TCountedTools.DoAutoSize;
var P: TPart;
begin Enter(P); try inherited finally Leave(P, 'buttons autosize') end end;

procedure TCountedTools.DoSendBoundsToInterface;
var P: TPart;
begin Enter(P); try inherited finally Leave(P, 'buttons bounds') end end;

procedure TCountedTools.UpdateShowing;
var P: TPart;
begin Enter(P); try inherited finally Leave(P, 'buttons showing') end end;

procedure TCountedList.DoSendBoundsToInterface;
var P: TPart;
begin Enter(P); try inherited finally Leave(P, 'list bounds') end end;

procedure TCountedList.UpdateShowing;
var P: TPart;
begin Enter(P); try inherited finally Leave(P, 'list showing') end end;

class procedure THandlers.Refreshed(Sender: TObject);
var P: TPart;
begin Enter(P); try Refresh(Sender) finally Leave(P, 'refresh') end end;

class procedure THandlers.Explored(Sender: TObject);
var P: TPart;
begin Enter(P); try Explore(Sender) finally Leave(P, 'explorer') end end;

class procedure THandlers.Changed(Sender: TObject);
begin
  if FaultDue and (Fault = 'tick') then begin FaultDue := False; Sleep(FaultMs) end;
  Change(Sender);
end;

const HookName = 'DiscoveryBench';

function Counted(W: HWND; M: UINT; WP: WPARAM; LP: LPARAM): LRESULT; stdcall;
var P: TPart; Name: PAnsiChar;
begin
  Name := 'message';
  if (Pane <> nil) and Pane.List.HandleAllocated and (W = Pane.List.Handle) then Name := 'message of the list';
  Enter(P);
  try
    if FaultDue and (Fault = 'paint') and (M = WM_PAINT) and (W = Pane.List.Handle) then begin FaultDue := False; Sleep(FaultMs) end;
    Result := CallWindowProcW(WNDPROC(GetPropW(W, HookName)), W, M, WP, LP);
  finally Leave(P, Name, M) end;
end;

function Hook(W: HWND; Unused: LPARAM): LongBool; stdcall;
begin
  Result := True;
  if GetPropW(W, HookName) <> 0 then Exit;
  SetPropW(W, HookName, THandle(GetWindowLongPtrW(W, GWLP_WNDPROC)));
  SetWindowLongPtrW(W, GWLP_WNDPROC, LONG_PTR(@Counted));
end;

function IsHooked(W: HWND; Missing: LPARAM): LongBool; stdcall;
begin
  Result := True;
  if GetPropW(W, HookName) = 0 then Inc(PInteger(Missing)^);
end;

procedure Need(Ok: Boolean; const What: String);
begin
  if not Ok then raise Exception.Create(What);
end;

procedure SetPhase(Arm: TArm; const Name: String);
begin
  Phase := StrNew(PAnsiChar(AnsiString(Format('%s,%s,%d', [ArmName[Arm], Name, Round])))); // some thousand short texts, not freed
end;

procedure TWatch.Execute;
var Start, Work: Int64; Used: QWord; Took: Double; Answer: PtrUInt; Was: String; Timer: THandle; Due: Int64;
begin
  Timer := CreateWaitableTimerExW(nil, nil, 2, $1F0003); // Sleep(1) can take 16 ms
  while not Terminated do begin
    Was := StrPas(Phase);
    Work := GraphWork;
    Used := Cycles;
    Start := Counter;
    Answer := 0;
    SendMessageTimeout(Window, WM_NULL, 0, 0, SMTO_NORMAL, TimeoutMs, Answer);
    Took := Ms(Counter - Start);
    Used := Cycles - Used;
    // A tick that had already begun counts from its beginning.
    if Took >= 3 then Csv.Add(Format('wait,%s,%.1f,%.3f,%.3f,%.3f', [Was, Ms(Start - Began), Took, Min(Took, Ms(GraphWork - Work)), Min(Took, Used / Rate)]));
    Inc(Asked);
    Due := -10000; // 1 ms
    SetWaitableTimer(Timer, Due, 0, nil, nil, False);
    WaitForSingleObject(Timer, 100);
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
    // Each class is asked about without the user.
    if Kind = 'cpp' then
      for I := 0 to Kinds - 1 do begin
        A := A + Format('struct Left_%d { int l; };'#10'struct Right_%d { int r; };'#10'struct Kid_%d : Left_%d, virtual Right_%d { int k; };'#10, [I, I, I, I, I]);
        B := B + Format('struct Root_%d { int l; };'#10'struct Leaf_%d : public Root_%d { int k; };'#10, [I, I, I]);
      end;
    Save(Root + 'shapes.h', Head);
    DenseFile := Root + 'dense.' + Kind;
    Head := 'int hub(int value) { return value; }'#10;
    for I := 0 to Dense - 1 do
      if I = 0 then Head := Head + 'int node_0(int value) { return hub(value); }'#10
      else Head := Head + Format('int node_%d(int value) { return hub(value) + node_%d(value); }'#10, [I, I div 2]);
    Save(DenseFile, Head);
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

// The busiest of some short times, so that being interrupted does not count.
procedure Calibrate;
var I: Integer; Start: Int64; Used: QWord;
begin
  UiThread := OpenThread($0800, False, GetCurrentThreadId); // limited information
  Need(UiThread <> 0, 'no handle of the UI thread');
  for I := 1 to 20 do begin
    Used := Cycles;
    Start := Counter;
    repeat until Ms(Counter - Start) >= 5;
    Rate := Max(Rate, (Cycles - Used) / Ms(Counter - Start));
  end;
end;

function Explorer: TSpiderExplorer;
var I: Integer;
begin
  Result := nil;
  for I := 0 to MainForm.ComponentCount - 1 do if MainForm.Components[I] is TSpiderExplorer then Result := TSpiderExplorer(MainForm.Components[I]);
  Need(Result <> nil, 'there is no explorer');
end;

procedure CountPane;
var I: Integer; T: QWord; Timer: TTimer;
begin
  Pane := MainForm.FindComponent('SpiderwebReports') as TSpiderReports;
  T := GetTickCount64 + 20000;
  while not (Pane.HandleAllocated and Pane.List.HandleAllocated) and (GetTickCount64 < T) do Spin;
  Need(Pane.HandleAllocated and Pane.List.HandleAllocated, 'the reports do not appear');
  Need((TCountedPane.InstanceSize = TSpiderReports.InstanceSize) and (TCountedList.InstanceSize = TListView.InstanceSize), 'a counted class has fields');
  PPointer(Pane)^ := Pointer(TCountedPane);
  PPointer(Pane.List)^ := Pointer(TCountedList);
  Timer := nil;
  for I := 0 to Pane.ComponentCount - 1 do begin
    if Pane.Components[I] is TTimer then Timer := TTimer(Pane.Components[I]);
    if Pane.Components[I].ClassType = TFlowPanel then PPointer(Pane.Components[I])^ := Pointer(TCountedTools);
  end;
  Need(Timer <> nil, 'the reports have no timer');
  Refresh := Timer.OnTimer;
  Timer.OnTimer := THandlers.Refreshed;
  Change := MainForm.Discovery.OnChange;
  MainForm.Discovery.OnChange := THandlers.Changed;
  Hook(Pane.Handle, 0);
  EnumChildWindows(Pane.Handle, @Hook, 0);
  // What the explorer does in its timer: looking, giving out work and showing its result.
  Timer := nil;
  with Explorer do
    for I := 0 to ComponentCount - 1 do if Components[I] is TTimer then Timer := TTimer(Components[I]);
  Need(Timer <> nil, 'the explorer has no timer');
  Explore := Timer.OnTimer;
  Timer.OnTimer := THandlers.Explored;
end;

procedure NeedCounted;
var Missing: Integer; S: String;
begin
  Missing := 0;
  IsHooked(Pane.Handle, LPARAM(@Missing));
  EnumChildWindows(Pane.Handle, @IsHooked, LPARAM(@Missing));
  Need(Missing = 0, 'a window of the reports was made again and is not counted');
  Need(Depth = 0, 'a part of the work has no end');
end;

function Analyze(Line, Column: Integer): String;
var P: TPart;
begin
  Enter(P);
  try Result := MainForm.Discovery.Analyze(MainFile, Line, Column) finally Leave(P, 'analyze') end;
end;

{ Attempts }

// Switching discovery off does not end what the user asked for.
procedure Choose(Arm: TArm);
var P: TPart;
begin
  Enter(P);
  MainForm.Discovery.Cancel;
  MainForm.Discovery.Enabled := Arm = arOn;
  Leave(P, 'choose');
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
    Analyze(Target.Y, Target.X);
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
  if MatchStr(Method, [ClassMethod, BasesMethod]) then Target := Point(9, LineWith('struct Kid_' + IntToStr(Symbol mod Kinds) + ' ') + 1);
  if (Arm = arOn) and not Forced then begin
    Why := Analyze(Target.Y, Target.X);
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
  for Method in TArray<String>.Create(DefinitionMethod, ReferencesMethod, PrepareMethod, IncomingMethod, OutgoingMethod, ClassMethod, BasesMethod) do begin
    if MatchStr(Method, [ClassMethod, BasesMethod]) and (Kind <> 'cpp') then Continue;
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
var I, K: Integer; Graph: TWinControl; Line: Integer; Before: Int64; Busy: Double; T: QWord;

  procedure Ask;
  var Why: String;
  begin
    if Arm = arOff then Exit;
    Why := Analyze(LineWith('return total + common(') + 1, 22);
    Need(Why = '', 'the analysis does not begin: ' + Why);
  end;

begin
  SetPhase(Arm, 'between');
  Choose(Arm);
  Before := MainForm.Discovery.Broker.Stats.Started;
  Line := LineWith('note');
  Editor.Text.LogicalCaretXY := Point(Pos('note', Editor.Text.Lines[Line]), Line + 1);
  Editor.Text.InsertTextAtCaret('x');
  Editor.Text.Undo;
  SetPhase(Arm, 'show graph');
  ShowGraph;
  Spin;
  Graph := Screen.ActiveControl;
  SetPhase(Arm, 'graph'); // nobody touches the window
  Ask;
  FaultDue := (Arm = arOn) and (Fault <> '');
  if FaultDue then begin
    // Nothing is sent yet, so the next tick of the engine is the first to report a change.
    MainForm.Discovery.Enabled := False;
    MainForm.Discovery.Enabled := True;
  end;
  Busy := 0;
  T := GetTickCount64;
  while GetTickCount64 < T + LookMs do begin
    Spin;
    if MainForm.Discovery.State = asRunning then Busy := GetTickCount64 - T;
  end;
  Need(not FaultDue, 'the fault did not happen');
  SetPhase(Arm, 'pan and zoom');
  Ask;
  for I := 1 to 60 do begin
    if Graph <> nil then
      for K in TArray<Integer>.Create(VK_LEFT, VK_DOWN, VK_ADD, VK_SUBTRACT, VK_RIGHT, VK_UP) do begin
        PostMessage(Graph.Handle, WM_KEYDOWN, K, 1);
        PostMessage(Graph.Handle, WM_KEYUP, K, LPARAM($C0000001));
        Pause(8);
      end;
  end;
  SetPhase(Arm, 'resize');
  Ask;
  for I := 1 to 10 do begin
    MainForm.SetBounds(0, 0, 1200 - 20 * (I and 1), 800 - 20 * (I and 1));
    Pause(60);
  end;
  SetPhase(Arm, 'switch views');
  Ask;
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
  NeedCounted;
  Before := MainForm.Discovery.Broker.Stats.Started - Before;
  Inc(Sent, Before);
  Need((Before > 0) = (Arm = arOn), Format('%d requests with discovery %s', [Before, ArmName[Arm]]));
  Csv.Add(Format('round,%s,%d,%d,%.0f', [ArmName[Arm], Round, Before, Busy]));
end;

// The largest views of symbols: a function that hundreds use, and the file with all of them.
// Each is painted, panned, zoomed and resized while the other thread asks for answers.
procedure LargeViews;
var Canvas: TSpiderCanvas; I, K, Turn: Integer; T: QWord; Start: Int64; Times: array of Double; Name: String; B: TButton;

  function FindCanvas(Parent: TWinControl): TSpiderCanvas;
  var I: Integer;
  begin
    Result := nil;
    for I := 0 to Parent.ControlCount - 1 do begin
      if Parent.Controls[I] is TSpiderCanvas then Exit(TSpiderCanvas(Parent.Controls[I]));
      if Parent.Controls[I] is TWinControl then Result := FindCanvas(TWinControl(Parent.Controls[I]));
      if Result <> nil then Exit;
    end;
  end;

  // Until the view has not changed for a while.
  procedure Rest;
  var T, Same: QWord; Print: QWord;
  begin
    T := GetTickCount64 + 60000;
    Same := GetTickCount64;
    Print := 0;
    repeat
      Spin;
      if (Explorer.View = nil) or (Explorer.View.Print <> Print) or (MainForm.Discovery.State = asRunning) then Same := GetTickCount64;
      if Explorer.View <> nil then Print := Explorer.View.Print;
    until (GetTickCount64 - Same > 1500) or (GetTickCount64 > T);
    Need(GetTickCount64 <= T, 'the view does not come to rest: ' + MainForm.Discovery.Status);
  end;

  procedure Press(const Title: String);
  begin
    B := FindButton(MainForm, Title);
    Need(B <> nil, 'no button ' + Title);
    Need(B.Enabled, 'the button is off: ' + Title);
    B.Click;
  end;

begin
  Choose(arOn);
  MainForm.OpenFile(DenseFile);
  MainForm.Editor.Text.LogicalCaretXY := Point(6, 1);
  // The map of the files for comparison, which has three.
  ShowGraph;
  Pause(1500);
  SetPhase(arOn, 'large none resize');
  for I := 1 to 10 do begin MainForm.SetBounds(0, 0, 1200 - 20 * (I and 1), 800 - 20 * (I and 1)); Pause(60) end;
  ShowSource;
  for Turn := 0 to 1 do begin
    Name := IfThen(Turn = 0, 'large hub', 'large file');
    SetPhase(arOn, Name + ' making');
    if Turn = 0 then MenuItem('View|Analyze Symbol in Spiderweb').Click
    else begin
      MenuItem('View|Show File in Spiderweb').Click;
      T := GetTickCount64 + 20000;
      while (Explorer.View <> nil) and (GetTickCount64 < T) do Spin;
      Pause(1500);
      Press('Explore from here');
    end;
    Rest;
    B := FindButton(MainForm, 'Show more');
    if (B <> nil) and B.Enabled then begin B.Click; Rest end;
    Canvas := FindCanvas(MainForm);
    Need((Canvas <> nil) and (Explorer.View <> nil), 'no view');
    SetPhase(arOn, Name + ' painting');
    Times := nil;
    SetLength(Times, 200);
    for I := 0 to High(Times) do begin
      Start := Counter;
      Canvas.Repaint;
      Times[I] := Ms(Counter - Start);
      Spin;
    end;
    for I := 0 to High(Times) do
      for K := I + 1 to High(Times) do
        if Times[K] < Times[I] then begin Start := PInt64(@Times[I])^; Times[I] := Times[K]; PInt64(@Times[K])^ := Start end;
    WriteLn(Format('%s: %d symbols, %d relationships, %d more not shown, one picture takes %.1f ms, 95%% within %.1f, at most %.1f',
      [Name, Length(Explorer.View.Nodes), Length(Explorer.View.Links), Explorer.View.Omitted, Times[100], Times[189], Times[199]]));
    SetPhase(arOn, Name + ' pan and zoom');
    for I := 1 to 60 do
      for K in TArray<Integer>.Create(VK_LEFT, VK_DOWN, VK_ADD, VK_SUBTRACT, VK_RIGHT, VK_UP) do begin
        PostMessage(Canvas.Handle, WM_KEYDOWN, K, 1);
        PostMessage(Canvas.Handle, WM_KEYUP, K, LPARAM($C0000001));
        Pause(8);
      end;
    SetPhase(arOn, Name + ' resize');
    for I := 1 to 10 do begin MainForm.SetBounds(0, 0, 1200 - 20 * (I and 1), 800 - 20 * (I and 1)); Pause(60) end;
    SetPhase(arOn, Name + ' switch');
    for I := 1 to 10 do begin ShowSource; Pause(80); ShowGraph; Pause(80) end;
    SetPhase(arOn, 'between');
  end;
  Sent := MainForm.Discovery.Broker.Stats.Started;
end;

// Of each step: how often the UI thread was asked nothing for more than 3, 16 and 50 ms.
procedure Waits;
var Steps: TStringList; Line: String; Parts: TStringArray; I: Integer; Took, Most: Double; Over16, Over50: Integer;
begin
  Steps := TStringList.Create;
  try
    for Line in Csv do begin
      Parts := Line.Split([',']);
      if (Parts[0] = 'wait') and StartsStr('large', Parts[2]) and (Steps.IndexOf(Parts[2]) < 0) then Steps.Add(Parts[2]);
    end;
    for I := 0 to Steps.Count - 1 do begin
      Most := 0;
      Over16 := 0;
      Over50 := 0;
      for Line in Csv do begin
        Parts := Line.Split([',']);
        if (Parts[0] <> 'wait') or (Parts[2] <> Steps[I]) then Continue;
        Took := StrToFloat(Parts[5]);
        Most := Max(Most, Took);
        Inc(Over16, Ord(Took > 16));
        Inc(Over50, Ord(Took > 50));
      end;
      WriteLn(Format('  %s: longest wait %.1f ms, over 16 ms %d, over 50 ms %d', [Steps[I], Most, Over16, Over50]));
    end;
  finally Steps.Free end;
end;

var I: Integer; T: QWord; View: Boolean;
begin
  Kind := ParamStr(1);
  QueryPerformanceFrequency(Frequency);
  DefaultFormatSettings.DecimalSeparator := '.';
  Csv := TStringList.Create;
  Root := IncludeTrailingPathDelimiter(ExpandFileName(ParamStr(4)));
  ForceDirectories(Root);
  RandSeed := StrToInt(ParamStr(8));
  Fault := ParamStr(10);
  View := Fault = 'view';
  if View then Fault := '';
  WriteFiles;
  Calibrate;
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
    CountPane;
    ShowSource;
    Began := Counter;
    SetPhase(arOff, 'between');
    Watch := TWatch.Create(True);
    Watch.Window := MainForm.Handle;
    Watch.Csv := TStringList.Create;
    Watch.Priority := tpHighest;
    Watch.Start;
    // on, off, off, on: neither arm has the cold start, or always follows the other.
    for I := 0 to 2 * StrToInt(ParamStr(9)) - 1 do begin
      Round := I div 2 + 1; // of both arms, one after the other
      Window(TArm(Ord((I and 3) in [0, 3])));
    end;
    Round := 0;
    if View then LargeViews;
    Natural(StrToInt(ParamStr(6)));
    Forced(StrToInt(ParamStr(7)));
    Watch.Terminate;
    while not Watch.Finished do Spin; // it may wait for an answer of this thread
    Watch.WaitFor;
    Csv.AddStrings(Watch.Csv);
    if View then Waits;
    NeedCounted;
    Need(Sent > 0, 'graph-on sent no request');
    Need(GraphWork > 0, 'the time of the graph is not counted');
    Csv.Add(Format('total,requests,%d,overlaps,%d,longest engine step ms,%.1f,%s,all graph work ms,%.0f,GHz,%.2f,ms from one question to the next,%.2f', [Sent, Overlaps, MainForm.Discovery.LongestUs / 1000, MainForm.Discovery.LongestKind, Ms(GraphWork), Rate / 1e6, Ms(Counter - Began) / Watch.Asked]));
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
