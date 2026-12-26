// SPDX-License-Identifier: GPL-2.0-or-later
// Typing in the real main form while another program changes files of the project.
// The clock of a key begins when it is due and ends when the character is drawn. So
// what the form does with a report of changed files counts if it is in the way.
const
  KeysInARow = 5;
  KeyMs = 90;    // from one key to the next
  RestMs = 900;  // after the last one. The graph asks when the editor was quiet for 500 ms
  FormWarmups = 3;

function timeBeginPeriod(Period: DWORD): DWORD; stdcall; external 'winmm.dll';

// Condition: m7, off (no watch and no graph) or candidate (both, at the pace of the product).
procedure TBench.FormTyping(const Kind, Scenario, Condition: String; Groups: Integer);
var
  Folder, Text: String;
  I, G, K, First: Integer;
  Due, Began, Limit: Int64;
  Took: Double;
  Writer: TProcessInformation;

  procedure Until_(T: Int64);
  begin
    repeat
      Application.ProcessMessages;
      if Ms(T - Counter) > 3 then WaitForInput;
    until Counter >= T;
  end;

begin
  Need(MatchStr(Kind, ['cpp', 'py']) and MatchStr(Scenario, ScenarioNames), 'kind and scenario');
  Need({$IFDEF CONTROL}Condition = 'm7'{$ELSE}MatchStr(Condition, ['off', 'candidate']){$ENDIF}, 'the condition fits the program');
  {$IFNDEF CONTROL}LspWatchOff := Condition = 'off';{$ENDIF}
  timeBeginPeriod(1);
  Folder := ExcludeTrailingPathDelimiter(Root);
  MakeProject(Folder, Kind);
  if Kind = 'py' then begin
    MainFile := Root + 'main.py';
    Text := 'from part import size, place'#10'import gen'#10'text: str = size()'#10'both = gen.value_0 + place()'#10'# typing'#10;
    for I := 0 to 299 do Text := Text + Format('def use_%d(): return place()'#10, [I]);
  end else begin
    MainFile := Root + 'main.cpp';
    Text := '#include "part.h"'#10'#include "gen.h"'#10'int two() { return size() + value_0 + place(); }'#10'// typing'#10;
    for I := 0 to 299 do Text := Text + Format('int use_%d() { return place(); }'#10, [I]);
    TFile.WriteAllText(Root + 'compile_commands.json', TJSONArray.Create([TJSONObject.Create(
      ['directory', Folder, 'file', MainFile, 'arguments', TJSONArray.Create([MainForm.Language.Profile.CXX, '-c', MainFile])])]).AsJSON);
  end;
  TFile.WriteAllText(MainFile, Text);
  if Kind = 'py' then MainForm.Language.ConfigurePython(True, GetEnvironmentVariable('LAPIS_ISO_NODE'), GetEnvironmentVariable('LAPIS_ISO_PYRIGHT'))
  else MainForm.Language.Configure(True, False, False, '');
  MainForm.OpenFile(MainFile);
  Ready;
  Until_(Counter + 3 * Frequency);
  {$IFNDEF CONTROL}
  if Condition = 'candidate' then begin
    StreamUri := '"textDocument":{"uri":"' + PathToUri(MainFile) + '"}';
    StreamLine := 0;
    while Pos('use_0(', Main.Text.Lines[StreamLine]) = 0 do Inc(StreamLine);
    StreamChar := 4;
    Broker.Limits := Default_;
    Broker.BeginBatch(MaxInt);
    Streaming := True;
  end;
  {$ENDIF}
  Writer := Default(TProcessInformation);
  Began := 0;
  for G := 1 to Groups + FormWarmups do begin
    if G = FormWarmups + 1 then begin
      {$IFNDEF CONTROL}FillChar(Outcomes, SizeOf(Outcomes), 0);{$ENDIF}
      Writer := StartWriter(Folder, Kind, Scenario, StrToInt(GetEnvironmentVariable('LAPIS_ISO_SEED')) and $FFFFFF, ChangeFileExt(CsvName, '.writer.log'));
      Began := Counter;
    end;
    Stall.Arm;
    Until_(Counter + RestMs * Frequency div 1000);
    if Pos('typing', Main.Text.LineText) = 0 then
      if Kind = 'py' then Caret('# typing', '# typing', 8) else Caret('// typing', '// typing', 9);
    Due := Counter + 20 * Frequency div 1000;
    for K := 1 to KeysInARow do begin
      Until_(Due);
      Main.Text.CommandProcessor(ecChar, 'x', nil);
      Main.Text.Update;
      Took := Ms(Counter - Due);
      Stall.Finish; // from the last key on, so also what happens between the keys
      {$IFNDEF CONTROL}if Condition = 'candidate' then Broker.NoteInput;{$ENDIF}
      Inc(RowCount);
      First := 0;
      if Shared <> nil then First := Shared^.Ended;
      WriteLn(Csv, Format('%s,%s,%s,%s,%d,%d,%d,%.6f,%.6f,%d,%d', [RunId, Kind, Scenario, Condition, Self.Round, G, K, Took,
        Stall.Worst * 1000.0 / Frequency, Stall.Samples, First]));
      Stall.Arm;
      Due := Due + KeyMs * Frequency div 1000;
    end;
    Flush(Csv);
    for K := 1 to KeysInARow do if Main.Text.CanUndo then Main.Text.Undo;
    Main.Text.Modified := False;
    Stall.Finish;
  end;
  Shared^.Stop := 1;
  Limit := Counter + 60 * Frequency;
  while (Shared^.Done = 0) and (Counter < Limit) do Until_(Counter + Frequency div 100);
  Need(Shared^.Done = 1, 'the writer ended');
  CloseHandle(Writer.hProcess);
  CloseHandle(Writer.hThread);
  Write('form seconds=', Ms(Counter - Began) / 1000:0:1, ' batches=', Shared^.Ended, ' files=', Shared^.Files);
  {$IFNDEF CONTROL}
  Streaming := False;
  Write(' reports=', LspWatchCounts.Reports);
  WriteLn;
  Write('graph outcomes');
  for I := Low(Outcomes) to High(Outcomes) do Write(' ', OutcomeNames[TGraphOutcome(I)], '=', Outcomes[I]);
  {$ENDIF}
  WriteLn;
  {$IFNDEF CONTROL}Broker.Limits := Harsh;{$ENDIF}
end;
