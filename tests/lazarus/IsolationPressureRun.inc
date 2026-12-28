// SPDX-License-Identifier: GPL-2.0-or-later
// The request that a command sends.
function WireOp(const Op: String): String;
begin
  if (Op = 'edit-now') or (Op = 'other-root') then Result := 'definition'
  else if Op = 'code-action' then Result := 'codeAction'
  else Result := Op;
end;

procedure TBench.StartPressure(const Scenario, Op, Kind: String; Index, Both: Boolean);
var I: Integer; Path: String;
begin
  Roots := 0;
  Stall.Work := 0;
  Clean := not Owed;
  {$IFNDEF CONTROL}Clean := Clean and (Broker.InFlight + Broker.Waiting = 0) and (Broker.Stored.Stored = 0);{$ENDIF}
  KeyPress := StartsStr('type-', Op);
  if not EndsStr('off', Scenario) then Roots := 1 + Ord(Both);
  for I := 1 to 2 do begin
    Samples[I] := Default(TPressureSample);
    Samples[I].Scenario := Scenario;
    Samples[I].Kind := Kind;
    Samples[I].Loose := Op = 'diagnostics';
    Samples[I].Edited := Op = 'edit-now';
    Samples[I].Indexed := Index;
    Samples[I].Limit := Limit;
    if I > Roots then begin
      Samples[I].Wire := 'off';
      Samples[I].Delivery := 'off';
      Continue;
    end;
    Samples[I].Delivery := 'missing';
    if I = 1 then Path := MainFile else Path := SecondFile;
    WireArm(I, TSessionAccess(Session(Path)).Client, WireOp(Op));
    WireTag(I, Target + '/' + Scenario + '/' + Op, PairNo, KeyNo);
  end;
  // The command goes to the other server. Its slot only takes the time.
  if (Roots = 1) and (Op = 'other-root') then begin
    WireArm(2, TSessionAccess(Session(SecondFile)).Client, WireOp(Op));
    WireTag(2, Target + '/' + Scenario + '/' + Op + '/other-root', PairNo, KeyNo);
  end;
  Current := Op;
end;

procedure TBench.FinishPressure;
var I: Integer; Other: TPressureSample;
begin
  {$IFNDEF CONTROL}
  if StreamAll > 0 then begin
    if GetEnvironmentVariable('LAPIS_ATTRIBUTION_TRACE') <> '' then begin
      Other := Default(TPressureSample);
      Other.Scenario := 'stream';
      Other.Kind := Samples[1].Kind;
      WireFinish(1, Other);
    end;
    Samples[1].Wire := 'stream';
    Samples[1].Delivery := 'stream';
    Samples[1].Bytes := StreamSent; // after the change and before the diagnostic
    Samples[1].Items := StreamDone;
    Samples[1].Files := StreamBad;
    Samples[1].Written := StreamAll;
    Samples[1].First := StreamWritten; // the first request after the change
    Samples[1].Last := StreamArrived; // the diagnostic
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
    {$IFNDEF CONTROL}
    Inc(Finished);
    if (Samples[I].Written > 0) and (Samples[I].Taken > 0) and (Ms(Samples[I].Taken - Samples[I].Written) > Default_.RequestMs) then begin
      Inc(Late);
      WriteLn(Format('graph answer after %.0f ms: %s %s, pair %d', [Ms(Samples[I].Taken - Samples[I].Written), Target, Current, PairNo]));
    end;
    {$ENDIF}
    if Current = 'other-root' then begin
      Other := Default(TPressureSample);
      WireFinish(2, Other);
      Samples[I].Foreground := Other.Foreground;
    end else if Current = 'back' then Samples[I].Foreground := T0; // asks no server
    if Samples[I].Loose then begin
      Samples[I].Foreground := Appeared;
      Samples[I].Changed := SentAt;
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
  function ValidAttempt(const Sample: TPressureSample): Boolean;
  var Copy_: TPressureSample;
  begin
    Result := Sample.Valid;
    if not Result and (GetEnvironmentVariable('LAPIS_POLICY_FIXED_PRESSURE') = '1') and
       (Sample.Kind <> 'peer') and (Sample.Wire = 'cancelled') and (Sample.ErrorCode = -32800) and
       (Sample.Written > 0) and (Sample.First > 0) and (Sample.Last >= Sample.First) then Exit(True);
    // Explicit pressure may be interrupted by foreground input. Preserve the
    // actual delivery label in the CSV and validate the wire result separately.
    if not Result and (GetEnvironmentVariable('LAPIS_POLICY_FIXED_PRESSURE') = '1') and
       (Sample.Delivery = 'cancelled') and (Sample.Wire = 'ok') then begin
      Copy_ := Sample;
      Copy_.Delivery := 'preempted';
      Result := Copy_.Valid;
    end;
  end;
begin
  Result := ValidAttempt(Samples[1]) and ValidAttempt(Samples[2]) and
    ((Roots = 0) or KeyPress or (Samples[1].Foreground > 0)) and
    (KeyPress or Samples[1].Loose or Samples[1].Edited or ((Samples[1].Delivery <> 'stale') and (Samples[2].Delivery <> 'stale')));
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
