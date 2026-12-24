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
  CommandsByOp: array[0..2] of String = ('completion', 'definition', 'rename');
  Sides = {$IFDEF CONTROL}1{$ELSE}2{$ENDIF};

function Selected(const Names, Name: String): Boolean;
begin Result := (Names = '') or (Pos(',' + Name + ',', ',' + Names + ',') > 0) end;

// Randomize within each pair. M7 supplies only the matched graph-free control.
function PressureSide(Side, First: Integer): Boolean;
begin Result := (Sides = 2) and (Side = First) end;

procedure TBench.Peer(const Names: String; Attempts: Integer);
const Edits = '  (2 edit(s))|1:5   area  ->  surface      int area(int, int);|2:21   area  ->  surface      int main() { return area(1, 2); }|';
var Counts: array[0..2] of Integer; S: TScenario; N, Op, Side, First, Offset, J: Integer; T: Double;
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
  if Names = 'rename-dialog' then begin
    WriteLn('EXPERIMENT rename-dialog');
    Target := Names;
    for N := 1 to Attempts + 3 do begin
      PairNo := N;
      Idle;
      Caret('int main', 'area', 1);
      Application.ProcessMessages;
      StartPressure('off', 'rename', 'peer', False, False);
      T := Rename(Want);
      Row('off', 'rename', T);
    end;
    Slices(Target);
    Exit;
  end;
  for S in Scenarios do begin
    if (S.Pressure = '') or not Selected(Names, S.Name) then Continue;
    Target := S.Name;
    FillChar(Counts, SizeOf(Counts), 0);
    N := 0;
    repeat
      Inc(N);
      Offset := Random(3);
      for J := 0 to 2 do begin
        Op := (J + Offset) mod 3;
        if Counts[Op] >= Attempts then Continue;
        First := Random(2);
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
          end;
          FinishPressure;
          Row(Scenario, CommandsByOp[Op], T);
          if (N > 3) and ((Sides = 1) or (Under and PressureOverlap(0))) then Inc(Counts[Op]);
        end;
      end;
    until ((Counts[0] >= Attempts) and (Counts[1] >= Attempts) and (Counts[2] >= Attempts))
      or (N >= 32 * Attempts + 3);
    for Op := 0 to 2 do Need(Counts[Op] >= Attempts, 'insufficient overlap ' + Target + ' ' + CommandsByOp[Op]);
    Idle;
    Slices(Target);
    WriteLn(Target, ' ', GetTickCount64 - Began, ' ms');
    Began := GetTickCount64;
  end;
  if Selected(Names, 'type') then begin
    Typing('2m-drip', '"bytes":2097152,"fragment":65536,"drip":1', False, Attempts);
    Typing('8m-two-roots', '"bytes":8388608', True, Attempts);
    Slices('type');
  end;
end;

// Keep all five keys, including keys after the response. Defer serialization
// and graph settlement until after the sequence, outside the measured work.
procedure TBench.Typing(const Scenario, Pressure: String; Both: Boolean; Attempts: Integer);
var N, K, Side, First, Initial, Later: Integer; T: QWord; Under: Boolean; Name: String;
  Keys: array[1..5] of record
    Start, Worst, Since: Int64;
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
    First := Random(2);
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
  Need((Initial >= Attempts) and (Later >= Attempts), 'insufficient overlap ' + Target + ' typing');
  Idle;
end;

procedure TBench.Live(const Kind: String; Index: Boolean; const Names: String; Attempts: Integer);
const Methods: array[0..7] of String = ('off', 'outline', 'symbols', 'references', 'incoming', 'edit-off', 'edit-references', 'edit-incoming');
  Phases: array[0..3] of Integer = (0, 2, 5, 15); // ms
var I, M, N, Op, Line, Col, Side, FirstSide, J, Offset: Integer;
  Counts: array[0..2] of Integer; Scenario: String; Ext, Header, Body, Unit_, Commands, Cxx, Params, Method, Item, At, Want, Uri, First: String;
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
  // The hub item for incoming calls, as the server wrote it.
  At := '';
  for I := 0 to Main.Text.Lines.Count - 1 do
    if (At = '') and (Pos('use_0(', Main.Text.Lines[I]) > 0) then
      At := Format('"position":{"line":%d,"character":%d}', [I, Pos('area(', Main.Text.Lines[I])]);
  if Index then RequireIndex('{' + Uri + ',' + At + ',"context":{"includeDeclaration":true}}');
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
    if (M in [0, 5]) or not Selected(Names, Methods[M]) then Continue;
    Target := Methods[M];
    case M of
      1: begin Method := 'textDocument/documentSymbol'; Params := '{' + Uri + '}' end;
      2: begin Method := 'workspace/symbol'; Params := '{"query":"use"}' end;
      3, 6: begin Method := 'textDocument/references'; Params := '{' + Uri + ',' + At + ',"context":{"includeDeclaration":true}}' end;
      4, 7: begin Method := 'callHierarchy/incomingCalls'; Params := '{"item":' + Item + '}' end;
    end;
    FillChar(Counts, SizeOf(Counts), 0);
    N := 0;
    repeat
      Inc(N);
      Offset := Random(3);
      for J := 0 to 2 do begin
        Op := (J + Offset) mod 3;
        if Counts[Op] >= Attempts then Continue;
        PairNo := N;
        FirstSide := Random(2);
        Phase := Phases[(N - 1) mod 4];
        for Side := 0 to Sides - 1 do begin
          if M >= 5 then begin
            Other.Text.CommandProcessor(ecEditorBottom, #0, nil);
            Other.Text.CommandProcessor(ecChar, 'x', nil);
            Deadline := GetTickCount64 + 430;
            while GetTickCount64 < Deadline do Spin;
          end;
          Idle;
          if Op = 0 then Caret('total = ', 's.', 2) else Caret('total = ', 'mix(', 1);
          Application.ProcessMessages;
          Under := PressureSide(Side, FirstSide);
          if Under then Scenario := Target
          else if M >= 5 then Scenario := 'edit-off' else Scenario := 'off';
          StartPressure(Scenario, CommandsByOp[Op], Kind, Index, False);
          if Under then begin
            Press(Method, Params, False);
            Start := Counter;
            while Ms(Counter - Start) < Phase do begin
              Application.ProcessMessages;
              ThreadSwitch;
            end;
          end;
          case Op of
            0: T := Completion(0, First);
            1: T := Definition(Line, Col);
            2: T := Rename(Want);
          end;
          FinishPressure;
          Row(Scenario, CommandsByOp[Op], T);
          if (N > 3) and ((Sides = 1) or (Under and PressureOverlap(0))) then Inc(Counts[Op]);
        end;
      end;
    until ((Counts[0] >= Attempts) and (Counts[1] >= Attempts) and (Counts[2] >= Attempts))
      or (N >= 32 * Attempts + 3);
    Idle;
    Slices(Target);
    for Op := 0 to 2 do Need(Counts[Op] >= Attempts, 'insufficient overlap ' + Target + ' ' + CommandsByOp[Op]);
  end;
end;
