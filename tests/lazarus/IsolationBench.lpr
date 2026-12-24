// SPDX-License-Identifier: GPL-2.0-or-later
// M8.3a isolation measurements in the real main form, editor and client.
// Compiled twice by measure-isolation.ps1: against the unmodified M7 sources
// (-dCONTROL) and against this tree. See docs/milestones/M8_3A_HANDOFF.md for
// the frozen matrix and the pass rules.
//   IsolationBench --peer  -c <dir> <round> <attempts> <csv> [scenarios]
//   IsolationBench --live  -c <dir> <round> <attempts> <csv> <cpp|c|py> <index 0|1> [scenarios]
//   IsolationBench --trace -c <dir> <file> <graph 0|1>
program IsolationBench;

{$mode delphi}{$H+}{$codepage utf8}

uses Interfaces, Windows, SysUtils, Classes, StrUtils, Forms, Controls, ComCtrls, StdCtrls, ExtCtrls, Menus, LCLType, LMessages,
  fpjson, jsonparser, SynEditKeyCmds, FpcFiles, FpcJsonAccess, LclMain, LclEditor, LclEditPreview, LclLanguage, LspClient, LspSession, LspManager,
  LspCapabilities, LspLifecycle, IsolationPeer{$IFNDEF CONTROL}, SpiderBroker{$ENDIF};

type
  TSessionAccess = class(TLspSession);

  // Asks the UI thread for an answer every 5 ms and keeps the longest wait.
  TStall = class(TThread)
    Window: HWND;
    Worst, Since: Int64; // Since: when the longest wait began
    Busy: QWord; // processor cycles the UI thread used during it
    UI: THandle;
    procedure Execute; override;
  end;

  // How long pieces of work on the UI thread took by the clock.
  TSlices = record
    Count, Over2, Over8: Integer;
    Longest: Double;
    procedure Add(Took: Double);
    function Text: String;
  end;

  TBench = class
    Root, MainFile, OtherFile, SecondFile: String;
    Csv: TStringList;
    Round: Integer;
    Stall: TStall;
    Naive: Integer; // M7: unanswered graph requests
    Ticks, Witness: TSlices;
    Timer: TTimer;
    Items: TArray<String>;
    Got, Failures, Pressed, Popups: Integer;
    Preview: String;
    T0, Shown: Int64;
    NewName: String;
    {$IFNDEF CONTROL}
    Broker: TGraphBroker;
    procedure Tick;
    procedure Graph(Ticket: Int64; Outcome: TGraphOutcome; Reply: TGraphReply);
    {$ENDIF}
    procedure Beat(Sender: TObject);
    procedure Slices(const Scenario: String);
    procedure NaiveReply(Value: TJSONValue; const Error: String);
    procedure EnterName(Data: PtrInt);
    procedure ClosePreview(Data: PtrInt);
    procedure FormShown(Sender: TObject; Form: TCustomForm);
    function Main: TEditor;
    function Session(const Path: String): TLspSession;
    procedure Submit(const Path, Method, Params: String);
    // Graph work is still under way: with the server, on its way back or not delivered.
    function Owed: Boolean;
    procedure Idle;
    procedure Press(const Method, Params: String; Both: Boolean);
    function Completion(Expect: Integer; const First: String): Double;
    function Definition(Line, Col: Integer): Double;
    function Rename(const Expect: String): Double;
    procedure Row(const Scenario, Op: String; N: Integer; Ms: Double; Under: Boolean);
    procedure Caret(const Line, Before: String; Skip: Integer);
    procedure Ready;
    procedure Peer(const Names: String; Attempts: Integer);
    procedure Typing(const Scenario, Pressure: String; Both: Boolean; Attempts: Integer);
    procedure Live(const Kind: String; Index: Boolean; const Names: String; Attempts: Integer);
  end;

const Variant = {$IFDEF CONTROL}'m7'{$ELSE}'candidate'{$ENDIF};

var
  Frequency: Int64;
  PerMs: Double = 1; // processor cycles
  Bench: TBench;
  {$IFNDEF CONTROL}
  Watched: Integer;
  Stages: array[TLspStage] of Int64;
  {$ENDIF}

function QueryThreadCycleTime(Thread: THandle; out Cycles: QWord): LongBool; stdcall; external 'kernel32.dll';

function Counter: Int64;
begin QueryPerformanceCounter(Result) end;

function Ms(Ticks: Int64): Double;
begin Result := Ticks * 1000.0 / Frequency end;

// Cycles of a busy millisecond. The best of several, as any of them can be interrupted.
function CyclesPerMs: Double;
var I: Integer; T: Int64; A, B: QWord;
begin
  Result := 0;
  for I := 1 to 20 do begin
    T := Counter;
    QueryThreadCycleTime(GetCurrentThread, A);
    repeat until Ms(Counter - T) >= 1;
    QueryThreadCycleTime(GetCurrentThread, B);
    if (B - A) / Ms(Counter - T) > Result then Result := (B - A) / Ms(Counter - T);
  end;
end;

procedure Need(Ok: Boolean; const What: String);
begin
  if not Ok then raise Exception.Create('FAIL ' + What);
end;

procedure Spin;
var None: THandle;
begin
  Application.ProcessMessages;
  None := 0;
  MsgWaitForMultipleObjects(0, None, False, 1, QS_ALLINPUT);
end;

{$IFNDEF CONTROL}
procedure Probe(Stage: TLspStage; Id: Integer; Bytes: Int64);
begin
  if (Id <= 0) or (Id >= $40000000) then Exit;
  if Stage = lsQueued then begin
    Watched := Id;
    FillChar(Stages, SizeOf(Stages), 0);
  end;
  if Id = Watched then Stages[Stage] := Counter;
end;

function Allow(Session: TLspSession; const Method: String): Boolean;
begin Result := True end;

procedure TBench.Graph(Ticket: Int64; Outcome: TGraphOutcome; Reply: TGraphReply);
begin
  if Reply <> nil then begin
    Items := Copy(Reply.Items);
    Inc(Got);
  end;
end;
{$ENDIF}

procedure TStall.Execute;
var T, Began: Int64; A, B: QWord;
begin
  while not Terminated do begin
    QueryThreadCycleTime(UI, A);
    Began := Counter;
    SendMessage(Window, WM_NULL, 0, 0);
    T := Counter - Began;
    QueryThreadCycleTime(UI, B);
    if T > Worst then begin
      Busy := B - A;
      Since := Began;
      Worst := T;
    end;
    Sleep(5);
  end;
end;

procedure TSlices.Add(Took: Double);
begin
  Inc(Count);
  if Took > 2 then Inc(Over2);
  if Took > 8 then Inc(Over8);
  if Took > Longest then Longest := Took;
end;

function TSlices.Text: String;
begin Result := Format('%d over2=%d over8=%d longest=%.2f', [Count, Over2, Over8, Longest]) end;

// The witness is a tenth of a millisecond of arithmetic that has nothing to do with
// the graph and also runs in M7. What delays it would delay any work of the UI thread.
procedure TBench.Beat(Sender: TObject);
var T: Int64; A, B: QWord;
begin
  T := Counter;
  QueryThreadCycleTime(GetCurrentThread, A);
  repeat QueryThreadCycleTime(GetCurrentThread, B) until (B - A) / PerMs >= 0.1;
  Witness.Add(Ms(Counter - T));
  {$IFNDEF CONTROL}if Broker <> nil then Tick;{$ENDIF}
end;

{$IFNDEF CONTROL}
procedure TBench.Tick;
var T: Int64;
begin
  T := Counter;
  Broker.Tick;
  Ticks.Add(Ms(Counter - T));
end;
{$ENDIF}

procedure TBench.Slices(const Scenario: String);
begin
  WriteLn('slices ', Scenario, ' witness ', Witness.Text, ' ticks ', Ticks.Text);
  FillChar(Ticks, SizeOf(Ticks), 0);
  FillChar(Witness, SizeOf(Witness), 0);
end;

function MenuPath(const Path: String): TMenuItem;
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
    Need(Next <> nil, 'menu ' + Path);
    Result := Next;
  end;
end;

{ Graph pressure. The candidate uses the broker, M7 the client directly. }

procedure TBench.NaiveReply(Value: TJSONValue; const Error: String);
var I: Integer;
begin
  Dec(Naive);
  if Value is TJSONArray then begin
    Items := nil;
    if Value.Count < 5 then
      for I := 0 to Value.Count - 1 do Items := Items + [TJSONArray(Value)[I].AsJSON];
    Inc(Got);
  end;
end;

function TBench.Session(const Path: String): TLspSession;
begin
  Result := MainForm.Language.SessionFor(Path);
end;

procedure TBench.Submit(const Path, Method, Params: String);
{$IFDEF CONTROL}
begin
  Inc(Naive);
  Need(TSessionAccess(Session(Path)).Client.Request(Method, GetJSON(Params, True), NaiveReply) <> 0, 'naive request');
end;
{$ELSE}
var I: TGraphIntent;
begin
  I := Default(TGraphIntent);
  I.Method := Method;
  I.Path := Path;
  I.Params := Params;
  I.Receiver := Graph;
  Need(Broker.Submit(I) <> 0, 'graph intent');
end;
{$ENDIF}

function TBench.Owed: Boolean;
{$IFDEF CONTROL}
begin Result := Naive > 0 end;
{$ELSE}
var S: TLspSession;
begin
  Result := Assigned(Broker) and (Broker.InFlight > 0);
  for S in MainForm.Language.Servers.All do Result := Result or (S.SideOwed > 0);
end;
{$ENDIF}

procedure TBench.Idle;
var T: QWord; Busy: Boolean; {$IFNDEF CONTROL}S: TLspSession;{$ENDIF}
begin
  T := GetTickCount64 + 30000;
  repeat
    Spin;
    Busy := Owed;
    {$IFNDEF CONTROL}
    if Broker <> nil then Busy := Busy or (Broker.Stored.Stored > 0) or (Broker.InFlight + Broker.Waiting > 0);
    for S in MainForm.Language.Servers.All do Busy := Busy or not S.Quiet;
    {$ENDIF}
  until not Busy or (GetTickCount64 > T);
  Need(not Busy, 'the previous graph work ends');
end;

// Returns once the request has been written, so that no scheduling can avoid it.
procedure TBench.Press(const Method, Params: String; Both: Boolean);
var Began: Int64; {$IFNDEF CONTROL}Want: Integer; Written: Boolean;{$ENDIF}
begin
  Submit(MainFile, Method, Params);
  // No editor request goes there that could release a held reply.
  if Both then Submit(SecondFile, Method, StringReplace(Params, '"hold":true,', '', []));
  // No messages here at first: a fast server would answer before the command.
  Began := Counter;
  {$IFDEF CONTROL}
  repeat ThreadSwitch until Ms(Counter - Began) > 0.3;
  {$ELSE}
  Want := 1 + Ord(Both);
  repeat
    if Ms(Counter - Began) > 2 then Spin else ThreadSwitch;
    Written := (Broker.InFlight = Want) and Session(MainFile).Quiet;
    if Written then Break;
    Tick;
  until Written or (Broker.InFlight + Broker.Waiting < Want) or (Ms(Counter - Began) > 5000);
  {$ENDIF}
end;

{ Foreground commands, from the menu to the visible, verified result }

function TBench.Main: TEditor;
begin
  Result := MainForm.FindEditor(MainFile);
end;

procedure TBench.Caret(const Line, Before: String; Skip: Integer);
var I, X: Integer;
begin
  if MainForm.Editor <> Main then MainForm.OpenFile(MainFile);
  for I := 0 to Main.Text.Lines.Count - 1 do
    if Pos(Line, Main.Text.Lines[I]) > 0 then begin
      X := Pos(Before, Main.Text.Lines[I]);
      Need(X > 0, 'fixture column');
      Main.Text.LogicalCaretXY := Point(X + Skip, I + 1);
      Exit;
    end;
  Need(False, 'fixture line ' + Line);
end;

function TBench.Completion(Expect: Integer; const First: String): Double;
var T: QWord; L: TListBox;
begin
  L := MainForm.Language.CompletionList;
  Need(not L.Visible, 'no popup before');
  T0 := Counter;
  MenuPath('Search|Code Completion').Click;
  T := GetTickCount64 + 10000;
  while not L.Visible and (GetTickCount64 < T) do Spin;
  L.Update;
  Result := Ms(Counter - T0);
  Need(L.Visible, 'completion popup, status ' + MainForm.Statusbar.SimpleText);
  if Expect > 0 then Need((L.Count = Expect) and (Pos(First, L.Items[0]) = 1), 'exact completion')
  else Need(Pos(First, L.Items.Text) > 0, 'completion has ' + First + ': ' + L.Items.Text);
  MainForm.Language.Dismiss(nil);
end;

function TBench.Definition(Line, Col: Integer): Double;
var T: QWord; Other: TEditor;
begin
  Other := MainForm.FindEditor(OtherFile);
  Other.Text.LogicalCaretXY := Point(1, 1);
  T0 := Counter;
  MenuPath('Search|Goto Implementation').Click;
  T := GetTickCount64 + 10000;
  while (MainForm.Editor <> Other) and (GetTickCount64 < T) do Spin;
  Other.Text.Update;
  Result := Ms(Counter - T0);
  Need((MainForm.Editor = Other) and (Other.Text.LogicalCaretXY.Y = Line) and (Other.Text.LogicalCaretXY.X = Col),
    'definition destination ' + MainForm.Statusbar.SimpleText);
end;

procedure TBench.EnterName(Data: PtrInt);
var Form: TCustomForm; I: Integer;
begin
  Form := Screen.ActiveCustomForm;
  if (Form = nil) or (Form.Caption <> 'Rename Symbol') then begin
    Inc(Popups);
    if Popups < 1000 then Application.QueueAsyncCall(EnterName, 0);
    Exit;
  end;
  for I := 0 to Form.ComponentCount - 1 do
    if Form.Components[I] is TEdit then TEdit(Form.Components[I]).Text := NewName;
  Form.ModalResult := mrOK;
  T0 := Counter; // the request goes out next
  Stall.Worst := 0;
end;

procedure TBench.FormShown(Sender: TObject; Form: TCustomForm);
begin
  if (Form <> nil) and (Form.Caption = PreviewCaption) and Form.Visible and (Shown = 0) then begin
    Form.Update;
    Shown := Counter;
    Application.QueueAsyncCall(ClosePreview, 0);
  end;
end;

procedure TBench.ClosePreview(Data: PtrInt);
var I, K, N: Integer; Form: TCustomForm;
begin
  for I := 0 to Screen.CustomFormCount - 1 do begin
    Form := Screen.CustomForms[I];
    if Form.Caption <> PreviewCaption then Continue;
    Preview := '';
    for K := 0 to Form.ComponentCount - 1 do
      if Form.Components[K] is TTreeView then
        for N := 0 to TTreeView(Form.Components[K]).Items.Count - 1 do
          Preview := Preview + Trim(TTreeView(Form.Components[K]).Items[N].Text) + '|';
    Form.ModalResult := mrCancel;
  end;
end;

function TBench.Rename(const Expect: String): Double;
var T: QWord; Before: String;
begin
  Shown := 0;
  Popups := 0;
  Preview := '';
  Before := Main.BufferText;
  Application.QueueAsyncCall(EnterName, 0);
  MenuPath('Search|Rename Symbol').Click;
  T := GetTickCount64 + 10000;
  while (Preview = '') and (GetTickCount64 < T) do Spin;
  Result := Ms(Shown - T0);
  Application.ProcessMessages;
  Need((Shown > 0) and (Preview = Expect), 'exact preview, got ' + Preview + ' ' + MainForm.Statusbar.SimpleText);
  Need((Main.BufferText = Before) and not Main.Text.Modified, 'a cancelled preview changes nothing');
end;

procedure TBench.Row(const Scenario, Op: String; N: Integer; Ms: Double; Under: Boolean);
var S: String; {$IFNDEF CONTROL}Stage: TLspStage;{$ENDIF}
begin
  S := Format('%s,%d,%s,%s,%d,%.3f,%.3f,%d', [Variant, Round, Scenario, Op, N, Ms, Stall.Worst * 1000.0 / Frequency, Ord(Under)]);
  {$IFNDEF CONTROL}
  if Pos('type', Op) = 0 then
    for Stage := Low(Stage) to High(Stage) do
      if Stages[Stage] = 0 then S := S + ',' else S := S + Format(',%.3f', [(Stages[Stage] - T0) * 1000.0 / Frequency]);
  {$ENDIF}
  // Last: when the longest wait began, in ms from the start of the command, and
  // the processor time that the UI thread used during it.
  if Pos('type', Op) = 0 then S := S + Format(',%.3f,%.3f', [(Stall.Since - T0) * 1000.0 / Frequency, Stall.Busy / PerMs]);
  Csv.Add(S);
end;

procedure TBench.Ready;
var T: QWord; Path: String;
begin
  T := GetTickCount64 + 60000;
  for Path in TArray<String>.Create(MainFile, OtherFile, SecondFile) do
    if Path <> '' then
      while ((Session(Path) = nil) or (Session(Path).State <> csReady)) and (GetTickCount64 < T) do Spin;
  Need((Session(MainFile) <> nil) and (Session(MainFile).State = csReady), 'the server is ready: ' + MainForm.LanguageStatus.Caption);
  Pressed := 0;
  Timer := TTimer.Create(nil);
  Timer.Interval := 15; // that of the broker, which gets its ticks from here
  Timer.OnTimer := Beat;
  {$IFNDEF CONTROL}
  Broker := TGraphBroker.Create(MainForm.Language.Servers, Allow, False);
  // Harsher than the product: no quiet time and no rate limit.
  Broker.Limits.QuietMs := 0;
  Broker.Limits.StartsPerSecond := 1000000;
  Broker.Limits.RequestMs := 30000;
  Broker.Limits.BatchMs := 3600000;
  Broker.BeginBatch(MaxInt);
  {$ENDIF}
end;

type TScenario = record Name, Pressure: String; Both, Burst: Boolean end;
const
  Scenarios: array[0..12] of TScenario = (
    (Name: 'off'; Pressure: ''; Both: False; Burst: False),
    (Name: '256k'; Pressure: '"bytes":262144'; Both: False; Burst: False),
    (Name: '2m-4k-pieces'; Pressure: '"bytes":2097152,"fragment":4093'; Both: False; Burst: False),
    (Name: '8m'; Pressure: '"bytes":8388608'; Both: False; Burst: False),
    (Name: '8m-two-roots'; Pressure: '"bytes":8388608'; Both: True; Burst: False),
    (Name: '8m-string'; Pressure: '"bytes":8388608,"shape":"string"'; Both: False; Burst: False),
    (Name: '2m-nested-two-roots'; Pressure: '"bytes":2097152,"shape":"nested"'; Both: True; Burst: False),
    (Name: '2m-utf8'; Pressure: '"bytes":2097152,"shape":"utf8"'; Both: False; Burst: False),
    (Name: '2m-delay10'; Pressure: '"bytes":2097152,"delay":10'; Both: False; Burst: False),
    (Name: '16m-over-cap'; Pressure: '"bytes":16777216'; Both: False; Burst: False),
    (Name: 'burst-off'; Pressure: ''; Both: False; Burst: True),
    (Name: 'burst-2m'; Pressure: '"bytes":2097152'; Both: False; Burst: True),
    (Name: 'delay40'; Pressure: '"bytes":262144,"delay":40'; Both: False; Burst: False));

procedure TBench.Peer(const Names: String; Attempts: Integer);
const Edits = '  (2 edit(s))|1:5   area  ->  surface      int area(int, int);|2:21   area  ->  surface      int main() { return area(1, 2); }|';
var S: TScenario; N, Op: Integer; T: Double; Under: Boolean; Text, Want: String; Began: QWord;
begin
  Began := GetTickCount64;
  MainFile := Root + 'one\main.cpp';
  OtherFile := Root + 'one\other.cpp';
  SecondFile := Root + 'two\main.cpp';
  ForceDirectories(Root + 'one');
  ForceDirectories(Root + 'two');
  Text := 'int area(int, int);'#10'int main() { return area(1, 2); }'#10'// ar'#10'// typing'#10;
  TFile.WriteAllText(MainFile, Text);
  TFile.WriteAllText(SecondFile, Text);
  TFile.WriteAllText(OtherFile, 'int area(int w, int h) { return w * h; }'#10);
  MainForm.Language.Configure(True, False, False, ParamStr(0));
  MainForm.OpenFile(SecondFile);
  MainForm.OpenFile(OtherFile);
  MainForm.OpenFile(MainFile);
  NewName := 'surface';
  Want := MainFile + Edits + OtherFile + '  (1 edit(s))|1:5   area  ->  surface      int area(int w, int h) { return w * h; }|';
  Ready;
  FillChar(Ticks, SizeOf(Ticks), 0);
  FillChar(Witness, SizeOf(Witness), 0);
  for S in Scenarios do begin
    if (Names <> '') and (Pos(',' + S.Name + ',', ',' + Names + ',') = 0) then Continue;
    for N := -2 to Attempts do // three to warm up
      for Op := 0 to 2 do begin
        Idle;
        case Op of
          0: Caret('// ar', 'ar', 2);
          1, 2: Caret('int main', 'area', 1);
        end;
        Application.ProcessMessages;
        if S.Pressure <> '' then Press('textDocument/references', '{"pressure":{"hold":true,' + S.Pressure + '}}', S.Both);
        Under := Owed;
        if S.Burst then TSessionAccess(Session(MainFile)).Client.Notify('lapis/burst', TJSONObject.Create(
          ['count', 64, 'bytes', 65536, 'uri', PathToUri(MainFile), 'version', 1]));
        Stall.Worst := 0;
        case Op of
          0: T := Completion(40, 'area_00');
          1: T := Definition(1, 5);
          2: T := Rename(Want);
        end;
        if N > 0 then Row(S.Name, String(Copy('completiondefinitionrename    ', 1 + 10 * Op, 10)).Trim, N, T, Under);
      end;
    Idle;
    Slices(S.Name);
    WriteLn(S.Name, ' ', GetTickCount64 - Began, ' ms');
    Began := GetTickCount64;
  end;
  if (Names = '') or (Pos('type', Names) > 0) then begin
    Typing('off', '', False, Attempts);
    Typing('2m-drip', '"bytes":2097152,"fragment":65536,"drip":1', False, Attempts);
    Typing('8m-two-roots', '"bytes":8388608', True, Attempts);
    Slices('type');
  end;
end;

// The first character after a pause costs more than the next ones, and under pressure
// fewer characters fit in before the reply has arrived. So they are never pooled.
procedure TBench.Typing(const Scenario, Pressure: String; Both: Boolean; Attempts: Integer);
var N, K, Later: Integer; T: QWord; Under: Boolean; Start: Int64; Took: Double;
begin
  Later := 0;
  for N := -2 to Attempts do begin
    T := GetTickCount64 + 450; // the editor sends its edits after 400 ms
    while GetTickCount64 < T do Spin;
    Idle;
    Caret('// typing', '// typing', 9);
    Application.ProcessMessages;
    if Pressure <> '' then Press('textDocument/references', '{"pressure":{' + Pressure + '}}', Both);
    for K := 1 to 5 do begin
      Under := Owed;
      if (Pressure <> '') and not Under then Break;
      Stall.Worst := 0;
      Start := Counter;
      Main.Text.CommandProcessor(ecChar, 'x', nil);
      Main.Text.Update;
      Took := Ms(Counter - Start);
      if N > 0 then
        if K = 1 then Row(Scenario, 'type-first', N, Took, Under)
        else begin
          Inc(Later);
          Row(Scenario, 'type-next', Later, Took, Under);
        end;
      Application.ProcessMessages;
    end;
    for K := 1 to 5 do if Main.Text.CanUndo then Main.Text.Undo;
    Main.Text.Modified := False;
  end;
end;

procedure TBench.Live(const Kind: String; Index: Boolean; const Names: String; Attempts: Integer);
const Methods: array[0..7] of String = ('off', 'outline', 'symbols', 'references', 'incoming', 'edit-off', 'edit-references', 'edit-incoming');
  Phases: array[0..3] of Integer = (0, 2, 5, 15); // ms
var I, M, N, Op, Tries, Line, Col: Integer; Ext, Header, Body, Unit_, Commands, Cxx, Params, Method, Item, At, Want, Uri, First: String;
  Under: Boolean; T: Double; Deadline: QWord; Other: TEditor; Start: Int64;

  procedure Add(const Name: String);
  begin
    if Commands <> '' then Commands := Commands + ',';
    Commands := Commands + Format('{"directory":"%s","file":"%s","arguments":["%s","-c","%s"]}', [StringReplace(ExcludeTrailingPathDelimiter(Root), '\', '/', [rfReplaceAll]),
      StringReplace(Name, '\', '/', [rfReplaceAll]), StringReplace(Cxx, '\', '/', [rfReplaceAll]), StringReplace(Name, '\', '/', [rfReplaceAll])]);
  end;
begin
  Commands := '';
  Line := 4;
  SecondFile := '';
  if Kind = 'cpp' then begin
    Ext := '.cpp';
    OtherFile := Root + 'shapes.h';
    Header := '#pragma once'#10'struct Shape {'#10'    int width, height;'#10'    int mix(int n) const { return n; }'#10 +
      '    int area() const { return width * height; }'#10'};'#10'// ';
    Body := '#include "shapes.h"'#10'int main() {'#10'    Shape s{2, 3};'#10'    int total = s.mix(1) + s.mix(2);'#10'    return total;'#10'}'#10;
    Unit_ := 'int use_%d(Shape s) { return s.area() + s.area(); }'#10;
    Col := 9;
    Cxx := MainForm.Language.Profile.CXX;
    First := 'mix';
  end else if Kind = 'c' then begin
    Ext := '.c';
    OtherFile := Root + 'shapes.h';
    Header := '#pragma once'#10'struct Shape { int width, height; };'#10#10'int mix(int n);'#10'int area(struct Shape s);'#10'// ';
    Body := '#include "shapes.h"'#10'int main(void) {'#10'    struct Shape s = {2, 3};'#10'    int total = mix(1) + mix(2) + s.width;'#10'    return total;'#10'}'#10;
    Unit_ := 'int use_%d(struct Shape s) { return area(s) + area(s); }'#10;
    Col := 5;
    Cxx := MainForm.Language.Profile.CC;
    First := 'width';
  end else begin
    Ext := '.py';
    OtherFile := Root + 'shapes.py';
    Header := 'class Shape:'#10'    width = 2'#10'    height = 3'#10'    def mix(self, n): return n'#10'    def area(self): return self.width * self.height'#10'# ';
    Body := 'from shapes import Shape'#10's = Shape()'#10'total = s.mix(1) + s.mix(2)'#10;
    Unit_ := 'def use_%d(s: Shape): return s.area() + s.area()'#10;
    Col := 9;
    First := 'mix';
  end;
  MainFile := Root + 'main' + Ext;
  ForceDirectories(Root);
  TFile.WriteAllText(OtherFile, Header);
  // A hub with repeated sites: 300 callers here and 25 in each of 40 other files.
  for I := 0 to 299 do Body := Body + Format(Unit_, [I]);
  TFile.WriteAllText(MainFile, Body);
  if Kind <> 'py' then Add(MainFile);
  for I := 0 to 39 do begin
    if Kind = 'py' then Item := 'from shapes import Shape'#10 else Item := '#include "shapes.h"'#10;
    for N := 0 to 24 do Item := Item + Format(Unit_, [1000 + 100 * I + N]);
    TFile.WriteAllText(Root + 'unit' + IntToStr(I) + Ext, Item);
    if Kind <> 'py' then Add(Root + 'unit' + IntToStr(I) + Ext);
  end;
  if Kind = 'py' then MainForm.Language.ConfigurePython(True, GetEnvironmentVariable('LAPIS_ISO_NODE'), GetEnvironmentVariable('LAPIS_ISO_PYRIGHT'))
  else begin
    TFile.WriteAllText(Root + 'compile_commands.json', '[' + Commands + ']');
    MainForm.Language.Configure(True, False, Index, '');
  end;
  MainForm.OpenFile(OtherFile);
  MainForm.OpenFile(MainFile);
  NewName := 'blend';
  Ready;
  Uri := '"textDocument":{"uri":"' + PathToUri(MainFile) + '"}';
  // Wait until the project is loaded: the exact rename preview must be possible.
  if Kind = 'py' then Want := '(2 edit(s))' else Want := '';
  Deadline := GetTickCount64 + 60000;
  repeat
    Caret('total = ', 'mix(', 1);
    T := 0;
    try T := Definition(Line, Col) except on E: Exception do if GetTickCount64 > Deadline then raise end;
  until T > 0;
  Caret('total = ', 'mix(', 1);
  try Rename('?') except on Exception do end;
  Want := Preview;
  // A C header is C++ to clangd, so there the rename stays in the source file. M7 does the same.
  Need((Pos('main' + Ext + '  (2 edit(s))|', Want) > 0) and ((Kind = 'c') or (Pos(ExtractFileName(OtherFile) + '  (1 edit(s))|', Want) > 0)), 'live preview ' + Want);
  if Index then begin // every unit is indexed once the hub's callers in other files are known
    repeat
      Got := 0;
      Items := nil;
      Idle;
      Submit(MainFile, 'workspace/symbol', '{"query":"use_4924"}');
      Deadline := GetTickCount64 + 3000;
      while (Got = 0) and (GetTickCount64 < Deadline) do Spin;
    until Length(Items) = 1;
  end;
  // The hub item for incoming calls, as the server wrote it.
  At := '';
  for I := 0 to Main.Text.Lines.Count - 1 do
    if (At = '') and (Pos('use_0(', Main.Text.Lines[I]) > 0) then
      At := Format('"position":{"line":%d,"character":%d}', [I, Pos('area(', Main.Text.Lines[I])]);
  Item := '';
  Got := 0;
  Idle;
  Submit(MainFile, 'textDocument/prepareCallHierarchy', '{' + Uri + ',' + At + '}');
  Deadline := GetTickCount64 + 20000;
  while (Got = 0) and (GetTickCount64 < Deadline) do Spin;
  Need(Length(Items) = 1, 'call hierarchy item');
  FillChar(Ticks, SizeOf(Ticks), 0);
  FillChar(Witness, SizeOf(Witness), 0);
  Item := Items[0];
  Other := MainForm.FindEditor(OtherFile);
  for M := 0 to High(Methods) do begin
    if (Names <> '') and (Pos(',' + Methods[M] + ',', ',' + Names + ',') = 0) then Continue;
    case M of
      1: begin Method := 'textDocument/documentSymbol'; Params := '{' + Uri + '}' end;
      2: begin Method := 'workspace/symbol'; Params := '{"query":"use"}' end;
      3, 6: begin Method := 'textDocument/references'; Params := '{' + Uri + ',' + At + ',"context":{"includeDeclaration":true}}' end;
      4, 7: begin Method := 'callHierarchy/incomingCalls'; Params := '{"item":' + Item + '}' end;
    end;
    for Op := 0 to 2 do begin
      N := -3;
      Tries := 0;
      while (N < Attempts) and (Tries < 6 * Attempts + 3) do begin
        Inc(Tries);
        if M >= 5 then begin
          // A shared file changes. The server gets it 400 ms later, and then has to look again.
          Other.Text.LogicalCaretXY := Point(1, Other.Text.Lines.Count);
          Other.Text.CommandProcessor(ecEditorBottom, #0, nil);
          Other.Text.CommandProcessor(ecChar, 'x', nil);
          Deadline := GetTickCount64 + 430;
          while GetTickCount64 < Deadline do Spin;
        end;
        Idle;
        if Op = 0 then Caret('total = ', 's.', 2)
        else Caret('total = ', 'mix(', 1);
        Application.ProcessMessages;
        if not (M in [0, 5]) then begin
          Press(Method, Params, False);
          // The command comes at different points of the server's work.
          Start := Counter;
          while Ms(Counter - Start) < Phases[Tries mod 4] do Spin;
        end;
        Under := Owed;
        Stall.Worst := 0;
        case Op of
          0: T := Completion(0, First);
          1: T := Definition(Line, Col);
          2: T := Rename(Want);
        end;
        if not (M in [0, 5]) and not Under then Continue; // the server was faster
        Inc(N);
        if N > 0 then Row(Methods[M], String(Copy('completiondefinitionrename    ', 1 + 10 * Op, 10)).Trim, N, T, Under);
      end;
      WriteLn(Methods[M], ' op ', Op, ' counted ', N, ' of ', Tries);
    end;
    Slices(Methods[M]);
  end;
end;

{ Session traces: the same script on both trees, and with graph pressure }

type
  TPeerSession = class(TLspSession)
  protected
    function FindServer: String; override;
    function Arguments: String; override;
  public
    class function LanguageId(const FileName: String): String; override;
    class function ServerName: String; override;
  end;

  TTrace = class
    Rows, Texts: TStringList;
    Manager: TLspManager;
    A, B, C: String;
    S: TLspSession;
    Chain, Kill: Boolean;
    Results: Integer;
    {$IFNDEF CONTROL}Broker: TGraphBroker; Sent: Integer;
    procedure Graph(Ticket: Int64; Outcome: TGraphOutcome; Reply: TGraphReply);{$ENDIF}
    procedure Setup(Session: TLspSession);
    function Read(const FileName: String; out Text: String): Boolean;
    procedure Finished(Sender: TObject; Id: Integer; Outcome: TLspOutcome);
    procedure Located(const FileName: String; Line, Char: Integer);
    procedure Places(const Locations: TLspLocations; const Error: String);
    procedure Hovered(const Text: String);
    procedure Renamed(const Changes: TLspWorkspaceEdit; const Error: String);
    procedure Acted(const Actions: TLspCodeActions; Refused: Integer; const Error: String);
    procedure Edit(const Path, Text: String);
    procedure Settle;
    procedure Step(const Name: String);
    procedure Run(const FileName: String; Pressure: Boolean);
  end;

function TPeerSession.FindServer: String; begin Result := ParamStr(0) end;
function TPeerSession.Arguments: String; begin Result := '--background-index=false' end;
class function TPeerSession.ServerName: String; begin Result := 'peer' end;
class function TPeerSession.LanguageId(const FileName: String): String; begin Result := 'cpp' end;

{$IFNDEF CONTROL}
procedure TTrace.Graph(Ticket: Int64; Outcome: TGraphOutcome; Reply: TGraphReply);
begin end;
{$ENDIF}

procedure TTrace.Setup(Session: TLspSession);
begin
  Session.ReadBuffer := Read;
  Session.OnFinished := Finished;
end;

function TTrace.Read(const FileName: String; out Text: String): Boolean;
begin
  Text := Texts.Values[ExtractFileName(FileName)];
  Result := True;
end;

procedure TTrace.Finished(Sender: TObject; Id: Integer; Outcome: TLspOutcome);
const Names: array[TLspOutcome] of String = ('disconnected', 'retired', 'cancelled', 'stale', 'error', 'success');
begin
  Rows.Add(Format('  finished #%d %s', [Id, Names[Outcome]]));
  Inc(Results);
end;

procedure TTrace.Located(const FileName: String; Line, Char: Integer);
var Id: Integer; T: QWord;
begin
  Rows.Add(Format('  definition %s %d:%d', [ExtractFileName(FileName), Line, Char]));
  if Chain then begin
    Chain := False;
    Rows.Add('  asked from a callback ' + BoolToStr(S.Hover(A, 1, 5, Hovered, @Id), 'yes', 'no') + ' #' + IntToStr(Id));
  end;
  if Kill then begin
    Kill := False;
    TSessionAccess(S).Client.Notify('exit', nil);
    T := GetTickCount64 + 5000;
    while (S.State = csReady) and (GetTickCount64 < T) do Spin;
    Rows.Add('  connection ended inside the callback ' + BoolToStr(S.State <> csReady, 'yes', 'no'));
  end;
end;

procedure TTrace.Places(const Locations: TLspLocations; const Error: String);
begin
  Rows.Add(Format('  definitions %d "%s"', [Length(Locations), Error]));
end;

procedure TTrace.Hovered(const Text: String);
begin
  Rows.Add('  hover "' + Text + '"');
end;

procedure TTrace.Renamed(const Changes: TLspWorkspaceEdit; const Error: String);
begin
  Rows.Add(Format('  rename %d files "%s"', [Length(Changes), Error]));
end;

procedure TTrace.Acted(const Actions: TLspCodeActions; Refused: Integer; const Error: String);
begin
  Rows.Add(Format('  actions %d refused %d "%s"', [Length(Actions), Refused, Error]));
end;

procedure TTrace.Edit(const Path, Text: String);
begin
  Texts.Values[ExtractFileName(Path)] := Text;
  Manager.Find(Path).DocumentChanged(Path);
end;

// 500 ms: longer than the edit timer, and than any late reply here.
procedure TTrace.Settle;
var T: QWord; D: TLspDiagnostic;
begin
  T := GetTickCount64 + 500;
  while GetTickCount64 < T do Spin;
  for D in S.Diagnostics(A) do Rows.Add('  diagnostic ' + D.Message);
end;

procedure TTrace.Step(const Name: String);
{$IFNDEF CONTROL}var I: TGraphIntent; T: QWord;{$ENDIF}
begin
  Rows.Add(Name);
  {$IFNDEF CONTROL}
  if (Broker = nil) or (S.State <> csReady) then Exit;
  Broker.BeginBatch(8);
  I := Default(TGraphIntent);
  I.Method := 'textDocument/references';
  I.Path := A;
  I.Params := '{"pressure":{"hold":true,"bytes":2097152,"n":' + IntToStr(Rows.Count) + '}}';
  I.Receiver := Graph;
  Broker.Submit(I);
  I.Path := C;
  Broker.Submit(I);
  T := GetTickCount64 + 1000;
  repeat Spin; Broker.Tick until (Broker.InFlight = 2) or (Broker.Hold = ghUnsynchronized) or (GetTickCount64 > T);
  Inc(Sent, Broker.InFlight);
  {$ENDIF}
end;

procedure TTrace.Run(const FileName: String; Pressure: Boolean);
var Id: Integer; T: QWord; Dir: String; F: TSearchRec; Names, Log: TStringList; I, K: Integer; Ok: Boolean;
begin
  Rows := TStringList.Create;
  Texts := TStringList.Create;
  // The same for every build: open files are sent again in the order of their path's hash.
  Dir := ExtractFilePath(FileName) + 'trace-log\';
  ForceDirectories(Dir);
  if FindFirst(Dir + '*.log', faAnyFile, F) = 0 then repeat SysUtils.DeleteFile(Dir + F.Name) until FindNext(F) <> 0;
  SysUtils.FindClose(F);
  Windows.SetEnvironmentVariable('LAPIS_PEER_LOG', PChar(Dir));
  A := Dir + 'one\main.cpp';
  B := Dir + 'one\head.cpp';
  C := Dir + 'two\main.cpp';
  Texts.Values['main.cpp'] := 'int area;';
  Texts.Values['head.cpp'] := 'int area;';
  Manager := TLspManager.Create(Setup);
  Rows.Add('open');
  S := Manager.Bind(A, '', TPeerSession);
  Manager.Bind(B, '', TPeerSession);
  Manager.Bind(C, '', TPeerSession);
  T := GetTickCount64 + 5000;
  while ((S.State <> csReady) or (Manager.Find(C).State <> csReady)) and (GetTickCount64 < T) do Spin;
  Settle;
  {$IFNDEF CONTROL}
  if Pressure then begin
    Broker := TGraphBroker.Create(Manager, Allow);
    Broker.Limits.QuietMs := 0;
    Broker.Limits.StartsPerSecond := 1000000;
  end;
  {$ENDIF}
  Step('definition');
  S.FindDefinition(A, 1, 5, False, Located); Settle;
  Step('protocol error');
  S.FindDefinitions(A, 99, 1, False, Places); Settle;
  Step('hover');
  S.Hover(A, 1, 5, Hovered); Settle;
  Step('rename');
  S.Rename(A, 1, 5, 'surface', Renamed); Settle;
  Step('code actions');
  S.CodeActions(A, 1, 5, Acted); Settle;
  Step('request, then edit its document');
  S.FindDefinition(A, 1, 5, False, Located); Edit(A, 'int area1;'); Settle;
  Step('hover, then edit another document');
  S.Hover(A, 1, 5, Hovered); Edit(B, 'int area2;'); Settle;
  Step('rename, then edit another document');
  S.Rename(A, 1, 5, 'surface', Renamed); Edit(B, 'int area3;'); Settle;
  Step('code actions, then edit another document');
  S.CodeActions(A, 1, 5, Acted); Edit(B, 'int area4;'); Settle;
  Step('edit both, then ask');
  Edit(A, 'int area5;'); Edit(B, 'int area6;'); S.FindDefinition(A, 1, 5, False, Located); Settle;
  Step('cancel');
  S.FindDefinition(A, 1, 5, False, Located, @Id);
  Rows.Add('  id ' + IntToStr(Id));
  S.Cancel(Id);
  Rows.Add('  after cancel');
  S.Cancel(Id); Settle;
  Step('cancel, then ask again');
  S.FindDefinition(A, 1, 5, False, Located, @Id);
  S.Cancel(Id);
  S.Hover(A, 1, 5, Hovered, @Id); Settle;
  Step('refused');
  Ok := S.FindDefinition(Dir + 'closed.cpp', 1, 1, False, Located, @Id);
  Rows.Add(Format('  accepted %d id %d', [Ord(Ok), Id])); Settle;
  Step('ask from a callback');
  Chain := True;
  S.FindDefinition(A, 1, 5, False, Located); Settle;
  Step('save');
  Edit(A, 'int area7;'); S.DocumentSaved(A); S.DocumentSaved(B); Settle;
  Step('second root');
  Manager.Find(C).FindDefinition(C, 1, 5, False, Located); S.FindDefinition(A, 1, 5, False, Located);
  // Two servers may answer in either order.
  K := Rows.Count;
  Settle;
  Names := TStringList.Create;
  while Rows.Count > K do begin Names.Add(Rows[K]); Rows.Delete(K) end;
  Names.Sort;
  Rows.AddStrings(Names);
  Names.Clear;
  Step('close and reopen');
  Manager.Close(B); Manager.Bind(B, '', TPeerSession); Edit(B, 'int area8;'); Settle;
  Step('connection ends inside a callback');
  Kill := True;
  S.FindDefinition(A, 1, 5, False, Located);
  S.Hover(A, 1, 5, Hovered);
  T := GetTickCount64 + 10000;
  repeat Spin until ((S.State = csReady) and not Kill) or (GetTickCount64 > T);
  Settle;
  Step('after the restart');
  S.FindDefinition(A, 1, 5, False, Located, @Id);
  Rows.Add('  id ' + IntToStr(Id)); Settle;
  Step('retire');
  S.FindDefinition(A, 1, 5, False, Located);
  Manager.Close(A);
  Manager.Close(B);
  Rows.Add('  retired');
  T := GetTickCount64 + 500;
  while GetTickCount64 < T do Spin;
  {$IFNDEF CONTROL}
  if Broker <> nil then begin
    WriteLn('graph requests in flight during the script: ', Sent);
    Need(Sent >= 16, 'graph pressure during the script');
  end;
  Broker.Free;
  {$ENDIF}
  Manager.Free;
  T := GetTickCount64 + 9000;
  while (PendingLspShutdowns <> 0) and (GetTickCount64 < T) do Spin;
  // What each server saw from the editor.
  if FindFirst(Dir + '*.log', faAnyFile, F) = 0 then repeat Names.Add(F.Name) until FindNext(F) <> 0;
  SysUtils.FindClose(F);
  Names.Sort;
  Log := TStringList.Create;
  for I := 0 to Names.Count - 1 do begin
    Log.LoadFromFile(Dir + Names[I]);
    // The two first servers start at the same time. Tell them by their documents.
    if Pos('head.cpp', Log.Text) = 0 then Names[I] := '9' + Names[I] else Names[I] := '0' + Names[I];
  end;
  Names.Sort;
  for I := 0 to Names.Count - 1 do begin
    Log.LoadFromFile(Dir + Copy(Names[I], 2, MaxInt));
    Rows.Add('server ' + IntToStr(I + 1));
    for K := 0 to Log.Count - 1 do
      if (Copy(Log[K], 1, 2) <> 'G ') and (Log[K] <> 'exit') and (Pos('shutdown', Log[K]) <> 1) then Rows.Add('  ' + Log[K]);
  end;
  Rows.SaveToFile(FileName);
end;

var I: Integer; T: QWord;
begin
  if Pos('--background-index', ParamStr(1)) = 1 then begin RunIsolationPeer; Halt(0) end;
  QueryPerformanceFrequency(Frequency);
  Application.Initialize;
  try
    if ParamStr(1) = '--trace' then begin
      with TTrace.Create do Run(ExpandFileName(ParamStr(4)), ParamStr(5) = '1');
      WriteLn('DONE');
      Halt(0);
    end;
    Need((ParamStr(2) = '-c') and (ParamCount >= 6), 'arguments');
    Application.CreateForm(TMainForm, MainForm);
    MainForm.SetBounds(0, 0, 1200, 800);
    MainForm.Show;
    Bench := TBench.Create;
    Bench.Csv := TStringList.Create;
    Bench.Round := StrToInt(ParamStr(4));
    Bench.Root := IncludeTrailingPathDelimiter(ExpandFileName(ParamStr(3))) + 'work\';
    Bench.Stall := TStall.Create(True);
    Bench.Stall.Window := MainForm.Handle;
    PerMs := CyclesPerMs;
    DuplicateHandle(GetCurrentProcess, GetCurrentThread, GetCurrentProcess, @Bench.Stall.UI, 0, False, DUPLICATE_SAME_ACCESS);
    Bench.Stall.Priority := tpHighest;
    Bench.Stall.Start;
    Screen.AddHandlerFormVisibleChanged(Bench.FormShown);
    {$IFNDEF CONTROL}LspProbe := Probe;{$ENDIF}
    if ParamStr(1) = '--peer' then Bench.Peer(ParamStr(7), StrToInt(ParamStr(5)))
    else Bench.Live(ParamStr(7), ParamStr(8) = '1', ParamStr(9), StrToInt(ParamStr(5)));
    Bench.Csv.SaveToFile(ExpandFileName(ParamStr(6)));
    Bench.Stall.Terminate;
    {$IFNDEF CONTROL}
    with Bench.Broker.Stats do WriteLn(Format('graph started=%d longest_tick_ms=%.3f busiest_tick_ms=%.3f stored_peak=%d decoders=%d',
      [Started, LongestTickUs / 1000, BusiestTick / PerMs, StoredPeak, TGraphBroker.Decoders]));
    with Bench.Session(Bench.MainFile).Load do WriteLn(Format('load inbox_peak=%d inbox_most=%d frame_peak=%d out_peak=%d side_out_peak=%d waits=%d skipped=%d',
      [InboxPeak, InboxMost, FramePeak, OutPeak, SideOutPeak, Waits, Skipped]));
    Bench.Broker.Free;
    {$ENDIF}
    WriteLn('rows ', Bench.Csv.Count);
    WriteLn('DONE');
    for I := 0 to MainForm.EditorPageControlLeft.PageCount - 1 do
      TEditor(MainForm.EditorPageControlLeft.Pages[I]).Text.Modified := False;
    // The peer ends with this process; nothing here needs a clean exit.
    Flush(Output);
    T := GetTickCount64 + 100;
    while GetTickCount64 < T do Spin;
    TerminateProcess(GetCurrentProcess, 0);
  except
    on E: Exception do begin
      WriteLn(E.Message);
      DumpExceptionBackTrace(Output);
      Flush(Output);
      TerminateProcess(GetCurrentProcess, 1);
    end;
  end;
end.
