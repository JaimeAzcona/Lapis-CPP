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

const
  CommandsByOp: array[0..8] of String = ('completion', 'definition', 'rename', 'hover', 'diagnostics',
    'edit-now', 'code-action', 'back', 'other-root');
var
  Sides: Integer = {$IFDEF CONTROL}1{$ELSE}2{$ENDIF};
  SeparateArm: String;

function Selected(const Names, Name: String): Boolean;
begin Result := (Names = '') or (Pos(',' + Name + ',', ',' + Names + ',') > 0) end;

// Randomize within each pair. M7 supplies only the matched graph-free control.
function PressureSide(Side, First: Integer): Boolean;
begin
  if SeparateArm <> '' then Result := SeparateArm = 'graph-on'
  else Result := (Sides = 2) and (Side = First);
end;

procedure TBench.Pause(Wait: Double; Messages: Boolean);
var Began: Int64;
begin
  Began := Counter;
  while Ms(Counter - Began) < Wait do begin
    if Messages then Application.ProcessMessages;
    ThreadSwitch;
  end;
end;

// Sends the editor's request in one quarter of the time that the graph's answer
// takes. What the command itself needs until its request is written is subtracted.
// A rename opens and closes its dialog first, which can take longer than the answer.
// Then the graph asks while the dialog is open or just before the rename request. All sides of a pair wait alike.
procedure TBench.Plan(Op, Quarter: Integer; Answer: Double);
var Wait: Double;
begin
  Wait := (Quarter + Random) / 4 * Answer;
  BeforeWait := -1;
  DialogWait := -1;
  LastWait := -1;
  // The edit can take longer than the answer. Only then the wait falls into the command.
  if (Op = 5) and (Wait < Lags[5]) then LastWait := Wait
  else if Op = 4 then LastWait := (Quarter + Random) / 4 * Lags[4] // over the usual time
  else if Op <> 2 then BeforeWait := Max(0, Wait - Lags[Op])
  else if Wait >= DialogLag + Lags[2] then BeforeWait := Wait - DialogLag - Lags[2]
  else if Wait >= Lags[2] then DialogWait := Wait - Lags[2]
  else LastWait := Wait;
  Phase := System.Round(1000 * (BeforeWait + DialogWait + LastWait + 2)); // the unused ones are -1
end;

procedure TBench.Learn(Op: Integer);
  procedure Blend(var Value: Double; Latest: Double);
  begin
    if Latest < 0 then Latest := 0;
    if Value = 0 then Value := Latest else Value := 0.75 * Value + 0.25 * Latest;
  end;
var Late: Double;
begin
  if Op = 2 then Blend(DialogLag, Stall.DialogMs);
  if Op = 4 then begin
    // From the change to the diagnostic, without a graph.
    if (Roots = 0) and (Appeared - T0 < DiagnosticLimit * (Frequency div 1000)) then
      Blend(Lags[4], Ms(Appeared - T0) - ThinkMs);
    Exit;
  end;
  if Samples[1].Foreground = 0 then Exit;
  if Op = 5 then Blend(Lags[5], Ms(Samples[1].Foreground - T0) - ThinkMs)
  else if Op <> 2 then Blend(Lags[Op], Ms(Samples[1].Foreground - T0))
  else begin
    if LastWait >= 0 then Late := ThinkMs else Late := 0;
    Blend(Lags[2], Ms(Samples[1].Foreground - Accepted) - Late);
  end;
end;

// An attempt counts if its command met the graph's request. Commands to a real
// server must also be spread over its work: at least a tenth in each quarter of it,
// or in each half if Calibrate found less than a millisecond. The report has the
// same rule, and refuses attempts after it was met.
procedure TSpread.Add(const S: TPressureSample; Live: Boolean);
begin
  Inc(Count);
  if not Live or S.Loose then Exit;
  Inc(Quarters[4 * (S.Foreground - S.Written) div (S.First - S.Written)]);
end;

// Which side of a pair comes first is drawn, but after four pairs the next four turn it
// round. So both sides are first equally often, also for each quarter (see Plan).
function TBench.FirstOf(Op, N: Integer): Integer;
var Q: Integer;
begin
  Q := (N - 1) mod 4;
  if (N - 1) mod 8 < 4 then Firsts[Op, Q] := Random(2)
  else Firsts[Op, Q] := 1 - Firsts[Op, Q];
  Result := Firsts[Op, Q];
end;

function TSpread.Even(Attempts: Integer): Boolean;
begin
  if Halves then
    Result := Min(Quarters[0] + Quarters[1], Quarters[2] + Quarters[3]) >= Attempts div 10
  else Result := MinIntValue(Quarters) >= Attempts div 10;
end;

function TSpread.Enough(Attempts: Integer; Live: Boolean): Boolean;
begin Result := (Count >= Attempts) and (not Live or Even(Attempts)) end;

// Not enough overlap: said here, fails the run at its end, and spoils no other scenario.
procedure TBench.CheckSpread(const S: TSpread; const Op: String; Tried, Attempts: Integer; Live: Boolean);
begin
  if S.Count < Attempts then begin
    WriteLn('FAIL insufficient overlap ', Target, ' ', Op, ': ', S.Count, ' of ', Attempts, ' in ', Tried, ' tries');
    Inc(Failures);
  end else if Live and not S.Even(Attempts) then
    WriteLn('uneven ', Target, ' ', Op, ': ', S.Quarters[0], '/', S.Quarters[1], '/', S.Quarters[2], '/', S.Quarters[3]);
  if Tried > 16 * Attempts then
    WriteLn('note ', Target, ' ', Op, ' needed ', Tried, ' tries for ', S.Count, ' attempts, the limit is ', 32 * Attempts);
  Flush(Output);
end;

// M8: does the dialog open more slowly than in M7? No graph takes part.
procedure TBench.Dialogs(const Want, Kind: String; Attempts: Integer);
var N: Integer; T: Double;
begin
  WriteLn('EXPERIMENT rename-dialog');
  Target := 'rename-dialog';
  for N := 1 to Attempts + 3 do begin
    PairNo := N;
    Idle;
    if Kind = 'peer' then Caret('int main', 'area', 1) else Caret('total = ', 'mix(', 1);
    Application.ProcessMessages;
    StartPressure('off', 'rename', Kind, False, False);
    T := Rename(Want);
    Row('off', 'rename', T);
  end;
  Slices(Target);
end;

procedure TBench.Broken(Sender: TObject; E: Exception);
begin
  WriteLn('FAIL ', E.Message);
  DumpExceptionBackTrace(Output);
  Flush(Output);
  WireFlush; TerminateProcess(GetCurrentProcess, 1);
end;

procedure TBench.Peer(const Names: String; Attempts: Integer);
const Edits = '  (2 edit(s))|1:5   area  ->  surface      int area(int, int);|2:21   area  ->  surface      int main() { return area(1, 2); }|';
var Counts: array[0..3] of Integer; Spread: TSpread; S: TScenario; N, Op, Side, First, Offset, J: Integer; T: Double;
  Text, Want, Scenario: String; Began: QWord; Under: Boolean;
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
  BeforeWait := -1;
  DialogWait := -1;
  LastWait := -1;
  if Names = 'rename-dialog' then begin
    Dialogs(Want, 'peer', Attempts);
    Exit;
  end;
  for S in Scenarios do begin
    if (S.Pressure = '') or not Selected(Names, S.Name) then Continue;
    Target := S.Name;
    FillChar(Counts, SizeOf(Counts), 0);
    N := 0;
    repeat
      Inc(N);
      Offset := Random(4);
      for J := 0 to 3 do begin
        Op := (J + Offset) mod 4;
        if Counts[Op] >= Attempts then Continue;
        First := FirstOf(Op, N);
        PairNo := N;
        for Side := 0 to Sides - 1 do begin
          Idle;
          if Op = 0 then Caret('// ar', 'ar', 2) else Caret('int main', 'area', 1);
          Application.ProcessMessages;
          Under := PressureSide(Side, First);
          if Under then Scenario := Target
          else if S.Burst then Scenario := 'burst-off' else Scenario := 'off';
          StartPressure(Scenario, CommandsByOp[Op], 'peer', False, Under and S.Both);
          if Under then Press('textDocument/references', '{"pressure":{"hold":true,' + S.Pressure + '}}', S.Both);
          if S.Burst then TSessionAccess(Session(MainFile)).Client.Notify('lapis/burst', TJSONObject.Create(
            ['count', 64, 'bytes', 65536, 'uri', PathToUri(MainFile), 'version', 1]));
          case Op of
            0: T := Completion(40, 'area_00');
            1: T := Definition(1, 5);
            2: T := Rename(Want);
            3: T := Hover('area');
          end;
          FinishPressure;
          Row(Scenario, CommandsByOp[Op], T);
          if (N > 3) and ((Sides = 1) or (Under and PressureOverlap(0))) then Inc(Counts[Op]);
        end;
      end;
    until (MinIntValue(Counts) >= Attempts) or (N >= 32 * Attempts + 3);
    for Op := 0 to 3 do begin
      Spread := Default(TSpread);
      Spread.Count := Counts[Op];
      CheckSpread(Spread, CommandsByOp[Op], N - 3, Attempts, False);
    end;
    Idle;
    Slices(Target);
    WriteLn('time ', Target, ' ms=', GetTickCount64 - Began, ' pairs=', N);
    Began := GetTickCount64;
  end;
  if Selected(Names, 'type') then begin
    Typing('2m-drip', '"bytes":2097152,"fragment":65536,"drip":1', False, Attempts);
    Typing('8m-two-roots', '"bytes":8388608', True, Attempts);
    Slices('type');
    WriteLn('time type ms=', GetTickCount64 - Began, ' pairs=0');
  end;
end;

// Keep all five keys, including keys after the response. Defer serialization
// and graph settlement until after the sequence, outside the measured work.
procedure TBench.Typing(const Scenario, Pressure: String; Both: Boolean; Attempts: Integer);
var N, K, Side, First, Initial, Later: Integer; T: QWord; Under: Boolean; Name: String;
  Keys: array[1..5] of record
    Start, Worst, Since, Late: Int64;
    Busy: QWord;
    Samples: Integer;
    Took: Double;
  end;
begin
  Target := Scenario;
  Initial := 0;
  Later := 0;
  N := 0;
  repeat
    Inc(N);
    PairNo := N;
    First := FirstOf(0, N);
    for Side := 0 to Sides - 1 do begin
      T := GetTickCount64 + 450;
      while GetTickCount64 < T do Spin;
      Idle;
      Caret('// typing', '// typing', 9);
      Application.ProcessMessages;
      Under := PressureSide(Side, First);
      if Under then Name := Target else Name := 'off';
      StartPressure(Name, 'type-first', 'peer', False, Under and Both);
      if Under then Press('textDocument/references', '{"pressure":{' + Pressure + '}}', Both);
      for K := 1 to 5 do begin
        Stall.Arm;
        Keys[K].Start := Counter;
        Main.Text.CommandProcessor(ecChar, 'x', nil);
        Main.Text.Update;
        Keys[K].Took := Ms(Counter - Keys[K].Start);
        Stall.Finish;
        Keys[K].Worst := Stall.Worst;
        Keys[K].Since := Stall.Since;
        Keys[K].Late := Stall.Late;
        Keys[K].Busy := Stall.Busy;
        Keys[K].Samples := Stall.Samples;
        Application.ProcessMessages;
      end;
      FinishPressure;
      for K := 1 to 5 do begin
        KeyNo := K;
        T0 := Keys[K].Start;
        Stall.Worst := Keys[K].Worst;
        Stall.Since := Keys[K].Since;
        Stall.Late := Keys[K].Late;
        Stall.Busy := Keys[K].Busy;
        Stall.Samples := Keys[K].Samples;
        if (N > 3) and ((Sides = 1) or (Under and PressureOverlap(T0))) then
          if K = 1 then Inc(Initial) else Inc(Later);
        if K = 1 then Row(Name, 'type-first', Keys[K].Took, T0)
        else Row(Name, 'type-next', Keys[K].Took, T0);
      end;
      KeyNo := 0;
      for K := 1 to 5 do if Main.Text.CanUndo then Main.Text.Undo;
      Main.Text.Modified := False;
    end;
  until ((Initial >= Attempts) and (Later >= Attempts)) or (N >= 32 * Attempts + 3);
  Keys[1].Samples := Min(Initial, Later);
  if Keys[1].Samples < Attempts then begin
    WriteLn('FAIL insufficient overlap ', Target, ' typing: ', Keys[1].Samples, ' of ', Attempts);
    Inc(Failures);
  end;
  Idle;
end;

procedure TBench.Live(const Kind: String; Index: Boolean; const Names: String; Attempts: Integer);
var F: TLiveFixture; S: PLiveScenario;
  I, N, Op, Line, Col, Side, FirstSide, J, Offset: Integer;
  Counts: array[0..8] of TSpread; Ops, FirstOp: Integer; More: Boolean; Second, Bad, Spot, Place, Scenario, Ext, Header, Body, Item, Unit_, Commands, Cxx, Text, Params, At, Want, First, AreaItem: String;
  Under, Edited, Loaded, Rebuild, AttemptCompleted: Boolean; T, Answer: Double; Deadline, Began: QWord; Other: TEditor; Found: TSearchRec;
  AttemptToken: Int64; AttemptClient: Pointer; AttemptArm: String;
  {$IFNDEF CONTROL}NativeStats: TGraphStats;{$ENDIF}
  Alone: array[0..4] of Double;
  Tried: array[0..8] of Integer;
  Quota, Most: Integer;

  function Taken(const S: TLiveScenario): Boolean;
  begin
    Result := ScenarioFits(S, Kind) and Selected(Names, S.Name) and not ((Names = '') and S.OnlyNamed);
  end;

  procedure Add(const Name: String);
  begin
    if Commands <> '' then Commands := Commands + ',';
    Commands := Commands + Format('{"directory":"%s","file":"%s","arguments":["%s","-c","%s"]}', [StringReplace(ExcludeTrailingPathDelimiter(Root), '\', '/', [rfReplaceAll]),
      StringReplace(Name, '\', '/', [rfReplaceAll]), StringReplace(Cxx, '\', '/', [rfReplaceAll]), StringReplace(Name, '\', '/', [rfReplaceAll])]);
  end;

  // A changed header makes the server read every file that includes it again.
  procedure Change;
  begin
    if not Edited then Exit;
    Other.Text.CommandProcessor(ecEditorBottom, #0, nil);
    Other.Text.CommandProcessor(ecChar, 'x', nil);
    Deadline := GetTickCount64 + 430;
    while GetTickCount64 < Deadline do Spin;
  end;

  function NextParams: String;
  begin
    Inc(Asked);
    Result := S^.Params(F, Asked);
  end;

  function Prepared(const Position: String): String;
  begin
    Got := 0;
    Idle;
    Roots := 0; // not part of the last row
    Submit(MainFile, 'textDocument/prepareCallHierarchy', Position);
    Deadline := GetTickCount64 + 20000;
    while (Got = 0) and (GetTickCount64 < Deadline) do Spin;
    Need(Length(Items) >= 1, 'call hierarchy item');
    Result := Items[0];
  end;

  // The commands of this scenario that need more attempts.
  function Open_: Integer;
  var K: Integer;
  begin
    Result := 0;
    for K := FirstOp to FirstOp + Ops - 1 do Inc(Result, Ord(not Counts[K].Enough(Quota, (Sides = 2) and (K <> 4))));
  end;

  // The time until the same answer begins, without any command. The first may be cold.
  function Calibrate: Double;
  var K, L: Integer; Swap: Double; {$IFDEF CONTROL}Sent: Int64;{$ENDIF}
  begin
    for K := -1 to High(Alone) do begin
      Change;
      Idle;
      {$IFDEF CONTROL}
      Sent := Counter;
      Submit(MainFile, S^.Method, NextParams);
      Idle;
      Swap := Ms(NaiveAt - Sent);
      {$ELSE}
      StartPressure(Target, 'setup', Kind, Index, False);
      Press(S^.Method, NextParams, False);
      FinishPressure;
      Need(Samples[1].Valid and (Samples[1].Wire = 'ok'), 'wrong answer to ' + Target + Samples[1].Fields(True, 0));
      Swap := Ms(Samples[1].First - Samples[1].Written);
      Roots := 0;
      {$ENDIF}
      if K >= 0 then Alone[K] := Swap;
    end;
    for K := 0 to High(Alone) do for L := K + 1 to High(Alone) do
      if Alone[L] < Alone[K] then begin Swap := Alone[K]; Alone[K] := Alone[L]; Alone[L] := Swap end;
    Result := Alone[2];
    WriteLn(Format('answer %s ms=%.3f least=%.3f most=%.3f', [Target, Result, Alone[0], Alone[4]]));
  end;

begin
  Commands := '';
  SecondFile := '';
  if Kind = 'cpp' then begin
    Ext := '.cpp';
    OtherFile := Root + 'shapes.h';
    Header := '#pragma once'#10'struct Shape {'#10'    int width, height;'#10'    int mix(int n) const { return n; }'#10 +
      '    int area() const { return width * height; }'#10'};'#10'// ';
    Body := '#include "shapes.h"'#10'int main() {'#10'    Shape s{2, 3};'#10'    int total = s.mix(1) + s.mix(2);'#10'    return total;'#10'}'#10;
    Unit_ := 'int use_%d(Shape s) { return s.area() + s.area(); }'#10;
    Col := 9;
    if MainForm.Language.Profile <> nil then Cxx := MainForm.Language.Profile.CXX
    else Cxx := GetEnvironmentVariable('LAPIS_ISO_CXX');
    Need(FileExists(Cxx), 'a C++ compiler for the fixture');
    First := 'mix';
  end else if Kind = 'c' then begin
    Ext := '.c';
    OtherFile := Root + 'shapes.h';
    Header := '#pragma once'#10'struct Shape { int width, height; };'#10#10'int mix(int n);'#10'int area(struct Shape s);'#10'// ';
    Body := '#include "shapes.h"'#10'int main(void) {'#10'    struct Shape s = {2, 3};'#10'    int total = mix(1) + mix(2) + s.width;'#10'    return total;'#10'}'#10;
    Unit_ := 'int use_%d(struct Shape s) { return area(s) + area(s); }'#10;
    Col := 5;
    if MainForm.Language.Profile <> nil then Cxx := MainForm.Language.Profile.CC
    else Cxx := GetEnvironmentVariable('LAPIS_ISO_CC');
    Need(FileExists(Cxx), 'a C compiler for the fixture');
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
  F := Default(TLiveFixture);
  F.Kind := Kind;
  F.Indexed := Index;
  F.Root := Root;
  F.Ext := Ext;
  F.MainFile := MainFile;
  F.OtherFile := OtherFile;
  F.Uri := '"textDocument":{"uri":"' + PathToUri(MainFile) + '"}';
  ForceDirectories(Root);
  TFile.WriteAllText(OtherFile, Header);
  // A hub with repeated sites: 300 callers here and 25 in each of 40 other files.
  for I := 0 to 299 do Body := Body + Format(Unit_, [I]);
  TFile.WriteAllText(MainFile, Body);
  for I := 0 to 39 do begin
    if Kind = 'py' then Item := 'from shapes import Shape'#10 else Item := '#include "shapes.h"'#10;
    for N := 0 to 24 do Item := Item + Format(Unit_, [1000 + 100 * I + N]);
    TFile.WriteAllText(Root + 'unit' + IntToStr(I) + Ext, Item);
  end;
  for I := 0 to High(LiveScenarios) do
    if Taken(LiveScenarios[I]) and Assigned(LiveScenarios[I].Prepare) then LiveScenarios[I].Prepare(F);
  Text := TFile.ReadAllText(OtherFile);
  Line := 1;
  for I := 1 to Pos(' mix(', Text) do if Text[I] = #10 then Inc(Line);
  for Scenario in Names.Split([',']) do
    if not MatchStr(Scenario, ['', 'rename-dialog', 'stream', 'stream-free']) then begin
      S := FindScenario(Scenario);
      Need((S <> nil) and ScenarioFits(S^, Kind), 'no scenario ' + Scenario + ' for ' + Kind);
    end;
  if Kind = 'py' then MainForm.Language.ConfigurePython(True, GetEnvironmentVariable('LAPIS_ISO_NODE'), GetEnvironmentVariable('LAPIS_ISO_PYRIGHT'))
  else begin
    if FindFirst(Root + '*' + Ext, faAnyFile, Found) = 0 then
      repeat if SameText(ExtractFileExt(Found.Name), Ext) then Add(Root + Found.Name) until FindNext(Found) <> 0;
    SysUtils.FindClose(Found);
    TFile.WriteAllText(Root + 'compile_commands.json', '[' + Commands + ']');
    MainForm.Language.Configure(True, False, Index, GetEnvironmentVariable('LAPIS_ISO_CLANGD'));
  end;
  More := Pos(',commands,', ',' + Names + ',') > 0;
  if More then begin
    // Beside this project, not in it.
    Second := ExtractFilePath(ExcludeTrailingPathDelimiter(Root)) + 'second\';
    ForceDirectories(Second);
    SecondFile := Second + 'main' + Ext;
    if Kind = 'py' then Text := 'def far(n): return n'#10'one = 1'#10'two = far(2)'#10
    else Text := 'int far_(int n) { return n; }'#10'int one = 1;'#10'int two(void) { return far_(2); }'#10;
    TFile.WriteAllText(SecondFile, Text);
    MainForm.OpenFile(SecondFile);
  end;
  MainForm.OpenFile(OtherFile);
  MainForm.OpenFile(MainFile);
  NewName := 'blend';
  Ready;
  Need(not More or (Session(SecondFile) <> Session(MainFile)), 'the second project has its own server');
  BeforeWait := -1;
  DialogWait := -1;
  LastWait := -1;
  // Wait until the project is loaded: the exact rename preview must be possible.
  if Kind = 'py' then Want := '(2 edit(s))' else Want := '';
  Deadline := GetTickCount64 + 60000;
  repeat
    Caret('total = ', 'mix(', 1);
    T := 0;
    try T := Definition(Line, Col) except on E: Exception do if GetTickCount64 > Deadline then raise end;
  until T > 0;
  // A C header is C++ to clangd, so there the rename stays in the source file. M7 does the same.
  // The server can know the header a little later than the definition.
  repeat
    Caret('total = ', 'mix(', 1);
    try Rename('?') except on Exception do end;
    Want := Preview;
    Loaded := (Pos('main' + Ext + '  (2 edit(s))|', Want) > 0) and ((Kind = 'c') or (Pos(ExtractFileName(OtherFile) + '  (1 edit(s))|', Want) > 0));
  until Loaded or (GetTickCount64 > Deadline);
  Need(Loaded, 'live preview ' + Want);
  if Names = 'rename-dialog' then begin
    FillChar(Ticks, SizeOf(Ticks), 0);
    FillChar(Witness, SizeOf(Witness), 0);
    Dialogs(Want, Kind, Attempts);
    Exit;
  end;
  // The hub item for incoming calls, as the server wrote it.
  At := '';
  for I := 0 to Main.Text.Lines.Count - 1 do
    if (At = '') and (Pos('use_0(', Main.Text.Lines[I]) > 0) then
      At := Format('"position":{"line":%d,"character":%d}', [I, Pos('area(', Main.Text.Lines[I])]);
  F.At := At;
  if Index then RequireIndex('{' + F.Uri + ',' + At + ',"context":{"includeDeclaration":true}}');
  AreaItem := Prepared('{' + F.Uri + ',' + At + '}');
  FillChar(Ticks, SizeOf(Ticks), 0);
  FillChar(Witness, SizeOf(Witness), 0);
  Other := MainForm.FindEditor(OtherFile);
  if Kind = 'py' then begin Spot := 's = Shape'; Place := 'Shape'; Bad := 'Shapeq' end
  else begin Spot := 'return total'; Place := 'total'; Bad := 'totalq' end;
  {$IFNDEF CONTROL}
  StreamUri := F.Uri;
  StreamLine := Main.Text.Lines.Count;
  repeat Dec(StreamLine) until Pos('use_0(', Main.Text.Lines[StreamLine]) > 0;
  StreamChar := 4;
  {$ENDIF}
  for I := 0 to High(LiveScenarios) do begin
    S := @LiveScenarios[I];
    if not Taken(S^) then Continue;
    Began := GetTickCount64;
    Target := S^.Name;
    F.Item := AreaItem;
    if Assigned(S^.ItemAt) then F.Item := Prepared(S^.ItemAt(F));
    Edited := StartsStr('edit-', Target);
    LateMethod := S^.Method;
    Answer := Calibrate;
    FillChar(Counts, SizeOf(Counts), 0);
    for Op := 0 to High(Counts) do Counts[Op].Halves := Answer < 1;
    // A change just before would delay the diagnostics by itself.
    if Edited then Ops := 4 else Ops := 5;
    // Opt-in edited incoming diagnostics uses the normal diagnostic edit and
    // schedules incoming-call discovery from the edited fixture as pressure.
    if (Target = 'edit-incoming') and
       (GetEnvironmentVariable('LAPIS_ISO_EDIT_DIAGNOSTICS') = '1') then Ops := 5;
    FirstOp := 0;
    if (Target = 'edit-incoming') and
       (GetEnvironmentVariable('LAPIS_ISO_EDIT_DIAGNOSTICS') = '1') then begin
      FirstOp := 4;
      Ops := 1;
    end;
    if Target = 'commands' then begin FirstOp := 5; Ops := 4 end;
    Quota := Attempts;
    Rebuild := False;
    N := 0;
    repeat
      Inc(N);
      Offset := Random(Ops);
      for J := 0 to Ops - 1 do begin
        Op := FirstOp + (J + Offset) mod Ops;
        if (GetEnvironmentVariable('LAPIS_POLICY_FIXED_PRESSURE') <> '1') and Counts[Op].Enough(Attempts, (Sides = 2) and (Op <> 4)) then Continue;
        PairNo := N;
        Tried[Op] := N - 3;
        FirstSide := FirstOf(Op, N);
        Plan(Op, (N - 1) mod 4, Answer);
        for Side := 0 to Sides - 1 do begin
          Change;
          Idle;
          if Rebuild then begin
            // The last attempt changed the text and took it back. What a server still
            // does for that must not fall into this one. An answer shows its end.
            Rebuild := False;
            Caret('total = ', 'mix(', 1);
            Hover('mix');
            Idle;
          end;
          if Op = 0 then Caret('total = ', 's.', 2)
          else if Op = 4 then Caret(Spot, Place, Length(Place))
          else if Op = 6 then Caret('total = ', 'total', 0)
          else if Op = 8 then begin
            MainForm.OpenFile(SecondFile);
            MainForm.Editor.Text.LogicalCaretXY := Point(Pos('far', MainForm.Editor.Text.Lines[2]) + 1, 3);
          end else Caret('total = ', 'mix(', 1);
          if Op = 7 then begin
            Definition(Line, Col);
            Idle;
          end;
          Application.ProcessMessages;
          Under := PressureSide(Side, FirstSide);
          if Under then Scenario := Target
          else if Edited then Scenario := 'edit-off' else Scenario := 'off';
          StartPressure(Scenario, CommandsByOp[Op], Kind, Index, False);
          if Under then Params := NextParams;
          AskLate := Under and (BeforeWait < 0);
          LateParams := Params;
          if Under and not AskLate then Press(S^.Method, Params, False);
          Pause(BeforeWait);
          AttemptToken := 0;
          if (GetEnvironmentVariable('LAPIS_NATIVE_INPUTS') = '1') and (Op in [0, 1, 2, 4]) then begin
            {$IFDEF CONTROL}
            AttemptArm := 'm7';
            {$ELSE}
            if Under then AttemptArm := 'graph-on' else AttemptArm := 'graph-off';
            {$ENDIF}
            AttemptClient := TSessionAccess(Session(MainFile)).Client;
            AttemptToken := WireAttemptBegin(AttemptClient, Target + '/' + CommandsByOp[Op],
              AttemptArm, PathToUri(MainFile), PairNo, Session(MainFile).DocumentVersion(MainFile), N <= 3);
            {$IFNDEF CONTROL}NativeStats := Broker.Stats;{$ENDIF}
            if Op <> 4 then WireAttemptVersion(AttemptClient, Session(MainFile).DocumentVersion(MainFile));
          end;
          AttemptCompleted := False;
          try
          case Op of
            0: T := Completion(0, First);
            1: T := Definition(Line, Col);
            2: T := Rename(Want);
            3: T := Hover('mix');
            4: T := Diagnostics(Bad);
            5: begin T := EditNow(Line, Col); Rebuild := True end;
            6: T := CodeAction;
            7: T := GoBack;
            8: T := OtherRoot;
          end;
          AttemptCompleted := True;
          finally
            if AttemptToken <> 0 then WireAttemptEnd(AttemptClient, AttemptToken, AttemptCompleted);
            {$IFNDEF CONTROL}
            if AttemptToken <> 0 then
              WriteLn('qual_client_work run=', RunId, ' attempt=', AttemptToken, ' frequency=', Frequency,
                ' tick_wall=', Broker.Stats.TickWallTicks - NativeStats.TickWallTicks,
                ' submit_wall=', Broker.Stats.SubmitWallTicks - NativeStats.SubmitWallTicks);
            {$ENDIF}
          end;
          FinishPressure;
          Learn(Op);
          Row(Scenario, CommandsByOp[Op], T);
          if (N > 3) and (GetEnvironmentVariable('LAPIS_POLICY_FIXED_PRESSURE') <> '1') and
             ((Sides = 1) or (Under and PressureOverlap(0))) then Counts[Op].Add(Samples[1], Sides = 2);
        end;
      end;
    until ((GetEnvironmentVariable('LAPIS_POLICY_FIXED_PRESSURE') = '1') and (N >= Attempts + 3)) or
      ((GetEnvironmentVariable('LAPIS_POLICY_FIXED_PRESSURE') <> '1') and ((Open_ = 0) or (N >= 32 * Attempts + 3)));
    Idle;
    Slices(Target);
    WriteLn('time ', Target, ' ms=', GetTickCount64 - Began, ' pairs=', N);
    for Op := FirstOp to FirstOp + Ops - 1 do
      if GetEnvironmentVariable('LAPIS_POLICY_FIXED_PRESSURE') <> '1' then
        CheckSpread(Counts[Op], CommandsByOp[Op], Tried[Op], Attempts, (Sides = 2) and (Op <> 4));
  end;
  // Diagnostics while short requests keep coming, at the pace of the product and
  // without its limits.
  for Scenario in TStringArray.Create('stream', 'stream-free') do begin
    if not Selected(Names, Scenario) then Continue;
    Target := Scenario;
    Began := GetTickCount64;
    AskLate := False;
    // The second only shows why the pauses are needed.
    Quota := Attempts;
    if Target = 'stream-free' then Quota := Min(5, Attempts);
    // clangd often has the diagnostic ready before the product's pause after the input
    // ends, and before the one of Pyright the product sends nothing at all, for up to
    // 3 s. With clangd one try in 6 to 30 overlaps, so 100 of them would take most of a
    // day. Those attempts count for nothing. If too many are like that, the report asks
    // the operator for a ruling, so it is no failure of this run.
    Most := 32;
    if Target = 'stream' then Most := 3;
    Counts[4] := Default(TSpread);
    N := 0;
    repeat
      Inc(N);
      PairNo := N;
      Phase := 0;
      FirstSide := FirstOf(4, N);
      for Side := 0 to Sides - 1 do begin
        Idle;
        Caret(Spot, Place, Length(Place));
        Application.ProcessMessages;
        Under := PressureSide(Side, FirstSide);
        {$IFDEF CONTROL}
        AttemptArm := 'm7';
        {$ELSE}
        if Under then AttemptArm := 'graph-on' else AttemptArm := 'graph-off';
        {$ENDIF}
        AttemptClient := TSessionAccess(Session(MainFile)).Client;
        AttemptToken := WireAttemptBegin(AttemptClient, Target, AttemptArm, PathToUri(MainFile),
          PairNo, Session(MainFile).DocumentVersion(MainFile), N <= 3);
        {$IFNDEF CONTROL}
        {$ENDIF}
        AttemptCompleted := False;
        StartPressure('off', 'diagnostics', Kind, Index, False);
        {$IFNDEF CONTROL}
        if Under then begin
          if GetEnvironmentVariable('LAPIS_ATTRIBUTION_TRACE') <> '' then begin
            WireArm(1, TSessionAccess(Session(MainFile)).Client, 'diagnostics');
            WireTag(1, Target + '/stream/diagnostics', PairNo, KeyNo);
          end;
          if Target = 'stream' then StartStream(Default_) else StartStream(Harsh);
        end;
        {$ENDIF}
        {$IFNDEF CONTROL}NativeStats := Broker.Stats;{$ENDIF}
        try
          T := Diagnostics(Bad);
          AttemptCompleted := True;
        finally
          WireAttemptEnd(AttemptClient, AttemptToken, AttemptCompleted);
          {$IFNDEF CONTROL}
          if AttemptToken <> 0 then
            WriteLn('qual_client_work run=', RunId, ' attempt=', AttemptToken, ' frequency=', Frequency,
              ' tick_wall=', Broker.Stats.TickWallTicks - NativeStats.TickWallTicks,
              ' submit_wall=', Broker.Stats.SubmitWallTicks - NativeStats.SubmitWallTicks);
          {$ENDIF}
        end;
        FinishPressure;
        if Under then Row(Target, 'diagnostics', T) else Row('off', 'diagnostics', T);
        if (N > 3) and ((Sides = 1) or (Under and PressureOverlap(0))) then Counts[4].Add(Samples[1], False);
      end;
    until ((Target = 'stream') and (GetEnvironmentVariable('LAPIS_POLICY_NATURAL') = '1') and (N >= Quota + 3)) or
      (Counts[4].Count >= Quota) or (N >= Most * Quota + 3);
    WriteLn('overlap ', Target, ' ', Counts[4].Count, ' of ', Quota, ' in ', N - 3, ' tries');
    Idle;
    Slices(Target);
    WriteLn('time ', Target, ' ms=', GetTickCount64 - Began, ' pairs=', N);
  end;
end;
