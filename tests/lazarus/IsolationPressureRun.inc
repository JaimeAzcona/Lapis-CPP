// SPDX-License-Identifier: GPL-2.0-or-later
procedure TBench.StartPressure(const Scenario, Op, Kind: String; Index, Both: Boolean);
var I: Integer; Path: String;
begin
  Roots := 0;
  KeyPress := StartsStr('type-', Op);
  if not EndsStr('off', Scenario) then Roots := 1 + Ord(Both);
  for I := 1 to 2 do begin
    Samples[I] := Default(TPressureSample);
    Samples[I].Scenario := Scenario;
    Samples[I].Kind := Kind;
    Samples[I].Loose := Op = 'diagnostics';
    Samples[I].Indexed := Index;
    Samples[I].Limit := Limit;
    if I > Roots then begin
      Samples[I].Wire := 'off';
      Samples[I].Delivery := 'off';
      Continue;
    end;
    Samples[I].Delivery := 'missing';
    if I = 1 then Path := MainFile else Path := SecondFile;
    WireArm(I, TSessionAccess(Session(Path)).Client, Op);
  end;
end;

procedure TBench.FinishPressure;
var I: Integer;
begin
  {$IFNDEF CONTROL}
  if StreamAll > 0 then begin
    Samples[1].Wire := 'stream';
    Samples[1].Delivery := 'stream';
    Samples[1].Bytes := StreamSent; // after the change and before the diagnostic
    Samples[1].Items := StreamDone;
    Samples[1].Files := StreamBad;
    Samples[1].Written := StreamAll;
    Samples[1].Foreground := Appeared;
    Roots := 1; // the row counts
    StreamAll := 0;
    Idle;
    Exit;
  end;
  {$ENDIF}
  if Roots = 0 then Exit;
  // After visible completion. Account for preemption and delayed server replies
  // separately. Never use the broker's idea of 'pending' to infer overlap.
  Idle;
  for I := 1 to Roots do begin
    WireFinish(I, Samples[I]);
    if Samples[I].Loose then begin
      Samples[I].Foreground := Appeared;
      // The diagnostic was faster than the request. No pressure, so once more.
      if (Samples[I].Written = 0) and (Samples[I].Wire = 'missing') then begin
        Samples[I].Wire := 'unsent';
        Samples[I].Delivery := 'unsent';
      end;
    end;
    if Samples[I].ErrorCode <> 0 then
      WriteLn('graph ', Samples[I].Scenario, ' root=', I, ' ticket=', Samples[I].Ticket,
        ' server_error=', Samples[I].ErrorCode);
  end;
end;

function TBench.PressureValid: Boolean;
begin
  Result := Samples[1].Valid and Samples[2].Valid and
    ((Roots = 0) or KeyPress or (Samples[1].Foreground > 0)) and
    (KeyPress or Samples[1].Loose or ((Samples[1].Delivery <> 'stale') and (Samples[2].Delivery <> 'stale')));
end;

function TBench.PressureOverlap(KeyStart: Int64): Boolean;
begin
  if KeyStart = 0 then KeyStart := Samples[1].Foreground;
  Result := PressureValid and Samples[1].Overlap(KeyStart) and
    ((Roots = 1) or Samples[2].Overlap(KeyStart));
end;

function TBench.PressureFields(KeyStart: Int64): String;
begin
  Result := Samples[1].Fields(True, KeyStart) + Samples[2].Fields(False, 0) + ',' + IntToStr(Ord(PressureValid));
end;

// A symbol in one translation unit is not proof the complete index is ready.
// Wait for the actual result, including the declaration and all other units.
procedure TBench.RequireIndex(const Params: String);
var Deadline: QWord; Began: Int64; Text, Before: String; {$IFDEF CONTROL}Facts: TReplyFacts;{$ENDIF}
begin
  Before := '';
  Deadline := GetTickCount64 + 90000;
  repeat
    Idle;
    {$IFDEF CONTROL}
    Roots := 1;
    Samples[1] := Default(TPressureSample);
    Submit(MainFile, 'textDocument/references', Params);
    Idle;
    Roots := 0;
    Facts.Kind := 'cpp';
    Facts.Indexed := True;
    Facts.Limit := Limit;
    Facts.Items := Samples[1].Items;
    Facts.Files := Samples[1].Files;
    Facts.Bytes := 32 * Facts.Items; // not known here
    Text := Format(' items=%d files=%d', [Facts.Items, Facts.Files]);
    if Text <> Before then WriteLn('index check', Text);
    Before := Text;
    if FindScenario('references')^.Check(Facts) then Exit;
    {$ELSE}
    StartPressure('references', 'setup', 'clangd', True, False);
    Press('textDocument/references', Params, False);
    FinishPressure;
    Text := Format(' items=%d files=%d', [Samples[1].Items, Samples[1].Files]);
    if Text <> Before then WriteLn('index check', Text);
    Before := Text;
    Roots := 0;
    if Samples[1].Valid and (Samples[1].Delivery = 'capped') then Exit;
    Need((Samples[1].Wire = 'ok') and ((Samples[1].Delivery = 'answered') or (Samples[1].Delivery = 'capped')), 'index probe answered');
    {$ENDIF}
    Began := Counter;
    repeat Spin until Ms(Counter - Began) >= 250;
  until GetTickCount64 > Deadline;
  Need(False, 'the index is complete');
end;
