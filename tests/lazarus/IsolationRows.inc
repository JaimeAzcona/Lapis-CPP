// The first 3 pairs per command are warmups. Preserve them and all retries.
// Flush after each attempt so a timeout cannot erase completed observations.
procedure TBench.Row(const Scenario, Op: String; Took: Double; KeyStart: Int64);
var S: String; {$IFNDEF CONTROL}Stage: TLspStage;{$ENDIF}
begin
  if (Op <> 'rename') and (Op <> 'diagnostics') then ThinkMs := 0;
  Inc(RowCount);
  S := Format('%s,%s,%d,%d,%s,%s,%s,%d,%d,%d,%.6f,%.6f,%d,%.6f,%d',
    [RunId, Variant, Round, RowCount, Target, Scenario, Op, PairNo, KeyNo, Phase,
     Took, Stall.Worst * 1000.0 / Frequency, Stall.Samples, Stall.DialogMs,
     Ord(PressureOverlap(KeyStart))]);
  S := S + PressureFields(KeyStart);
  // lsFrame marks a complete message. No stage data for M7 or local keys.
  {$IFNDEF CONTROL}
  if KeyNo = 0 then begin
    for Stage := Low(Stage) to High(Stage) do
      if Stages[Stage] = 0 then S := S + ','
      else S := S + Format(',%.6f', [(Stages[Stage] - T0) * 1000.0 / Frequency]);
  end else
  {$ENDIF}
    S := S + ',,,,,,,';
  S := S + Format(',%.6f,%.6f,%.6f', [(Stall.Since - T0) * 1000.0 / Frequency, Stall.Busy / PerMs, ThinkMs]);
  WriteLn(Csv, S);
  Flush(Csv);
  Need(PressureValid, 'unexpected graph outcome, see row ' + IntToStr(RowCount));
end;
