// SPDX-License-Identifier: GPL-2.0-or-later
// One typed character makes an error in the open file. The clock stops when the
// editor has drawn it. Then the text is restored and the error must go away.

const DiagnosticLimit = 10000; // ms. Later counts as a failure, with this time

{$IFNDEF CONTROL}
// Verify the fixture declaration identity. This proves a definition target,
// not a call edge or general semantic coverage.
function FixtureDefinition(const Raw, Uri, Name: String; Line: Integer; Column: Integer = 4): Boolean;
var V, U, R, A, B: TJSONData; O: TJSONObject; Key: String;
begin
  Result := False;
  V := nil;
  try
    try
      V := GetJSON(Raw, True);
      if not (V is TJSONObject) then Exit;
      O := TJSONObject(V);
      U := O.Find('uri');
      if U = nil then U := O.Find('targetUri');
      if (U = nil) or (U.JSONType <> jtString) then Exit;
      Key := LifeUriKey(Uri);
      if (Key = '') or (LifeUriKey(U.AsString) <> Key) then Exit;
      R := O.Find('selectionRange');
      if R = nil then R := O.Find('targetSelectionRange');
      if R = nil then R := O.Find('range');
      if not (R is TJSONObject) then Exit;
      A := TJSONObject(R).FindPath('start.line');
      B := TJSONObject(R).FindPath('start.character');
      if (A = nil) or (B = nil) or (A.JSONType <> jtNumber) or (B.JSONType <> jtNumber) or
         (A.AsInteger <> Line) or (B.AsInteger <> Column) then Exit;
      A := TJSONObject(R).FindPath('end.line');
      B := TJSONObject(R).FindPath('end.character');
      Result := (A <> nil) and (B <> nil) and (A.JSONType = jtNumber) and (B.JSONType = jtNumber) and
        (A.AsInteger = Line) and (B.AsInteger = Column + Length(Name));
    except
      Result := False;
    end;
  finally V.Free end;
end;

function FixtureDeclaration(const Source, Name: String): Boolean;
begin
  // Both generated Python and C/C++ put the identifier at column four.
  // Only the first line is needed, including for multiline Python bodies.
  Result := ((Copy(Source, 1, 4) = 'def ') or (Copy(Source, 1, 4) = 'int ')) and
    (Copy(Source, 5, Length(Name) + 1) = Name + '(');
end;

procedure CheckFixtureParser;
const Good = '{"uri":"file:///C:/fixture","range":{"start":{"line":7,"character":4},"end":{"line":7,"character":9}}}';
begin
  Need(FixtureDeclaration('def use_0(): return place()', 'use_0'), 'Python declaration');
  Need(FixtureDeclaration('def use_0(', 'use_0'), 'multiline Python declaration');
  Need(FixtureDeclaration('int use_0(Shape s) {', 'use_0'), 'C++ declaration');
  Need(not FixtureDeclaration('int use_01(', 'use_0'), 'wrong identifier rejected');
  Need(not FixtureDeclaration('# def use_0(', 'use_0'), 'comment rejected');
  Need(FixtureDefinition(Good, 'file:///C:/fixture', 'use_0', 7), 'correct definition');
  Need(FixtureDefinition(Good, 'file:///C%3A/fixture', 'use_0', 7), 'encoded drive URI');
  Need(not FixtureDefinition(Good, 'file:///C:/fix%2Fture', 'use_0', 7), 'encoded separator rejected');
  Need(not FixtureDefinition(Good, 'file:///C:/fix%XXture', 'use_0', 7), 'invalid URI escape rejected');
  Need(not FixtureDefinition(Good, 'file:///C:/other', 'use_0', 7), 'wrong URI rejected');
  Need(not FixtureDefinition(Good, 'file:///C:/fixture', 'use_0', 8), 'wrong line rejected');
  Need(not FixtureDefinition(Good, 'file:///C:/fixture', 'use_00', 7), 'wrong range rejected');
  Need(not FixtureDefinition('{', 'file:///C:/fixture', 'use_0', 7), 'invalid JSON rejected');
end;

// Short requests one after the other, as fast as the broker's limits let them go.
// Each asks for another place, because the broker joins equal ones.
procedure TBench.Feed;
var I: TGraphIntent; Ticket: Int64; Line: Integer;
  Attempt: TQualAttempt; Event: TJSONObject; Disposition: String; Pending: TQualAttempt; J: Integer; Busy, Found: Boolean;
begin
  if StreamDeferred then Exit;
  while Broker.Waiting < 2 do begin
    Inc(Asked);
    I := Default(TGraphIntent);
    I.Method := 'textDocument/definition';
    I.Path := MainFile;
    Line := StreamLine + Asked mod 300;
    // A separate semantic-only probe uses the frozen first 20 call sites.
    if (GetEnvironmentVariable('LAPIS_QUAL_RELATIONSHIPS') = '1') and
       (GetEnvironmentVariable('LAPIS_QUAL_FIXED_20') = '1') then
      Line := StreamLine + Asked mod 20;
    if (GetEnvironmentVariable('LAPIS_QUAL_RELATIONSHIPS') = '1') and
       (GetEnvironmentVariable('LAPIS_QUAL_FAIR_20') = '1') then begin
      // Always the first site that is neither confirmed nor pending. A place that
      // moved with each request made steps of five when an edit took back the four
      // that waited, and five steps through twenty sites reach only four of them.
      Found := False;
      for J := 0 to 19 do begin
        Line := StreamLine + J;
        Busy := QualUnique.ContainsKey(Line);
        if not Busy then for Pending in QualLines.Values do
          if Pending.Line = Line then begin Busy := True; Break end;
        if not Busy then begin Found := True; Break end;
      end;
      if not Found then Exit;
    end;
    Attempt.Line := Line;
    Attempt.Column := StreamChar;
    Attempt.Version := Session(MainFile).DocumentVersion(MainFile);
    // Experimental relationship probe. The normal stream retains its original
    // declaration query until the changed workload has been reviewed.
    if GetEnvironmentVariable('LAPIS_QUAL_RELATIONSHIPS') = '1' then begin
      if GetEnvironmentVariable('LAPIS_QUAL_FAIR_20') = '1' then begin
        Need((Line >= 0) and (Line < Main.Text.Lines.Count), 'fair source line outside fixture');
        Need(Main.Text.Lines[Line] = Format('def use_%d(s: Shape): return s.area() + s.area()',
          [Line - StreamLine]), 'fair source identity differs');
      end;
      Attempt.Column := Pos('area(', Main.Text.Lines[Line]) - 1;
      Need(Attempt.Column >= 0, 'relationship call site exists');
      Attempt.Lease := Session(MainFile).Lease;
      Attempt.Stamp := LspMutations;
      Attempt.TargetVersion := Session(OtherFile).DocumentVersion(OtherFile);
      I.Origin.Lease := Attempt.Lease;
      I.Origin.Stamp := Attempt.Stamp;
    end;
    I.Params := Format('{%s,"position":{"line":%d,"character":%d}}', [StreamUri, Line, Attempt.Column]);
    I.Receiver := Streamed;
    // The batch of the product ends after a time. The user would begin the next.
    Ticket := Broker.Submit(I);
    if Ticket = 0 then Disposition := 'rejected'
    else if Assigned(QualLines) and QualLines.ContainsKey(Ticket) then Disposition := 'coalesced'
    else Disposition := 'accepted';
    if (Disposition = 'accepted') and Assigned(QualLines) then QualLines.Add(Ticket, Attempt);
    if GetEnvironmentVariable('LAPIS_QUAL_RELATIONSHIPS') = '1' then begin
        Event := TJSONObject.Create;
        try
          Event.Add('run', RunId);
          Event.Add('ticket', Ticket);
          Event.Add('submission', Asked);
          Event.Add('disposition', Disposition);
          Event.Add('line', Attempt.Line);
          Event.Add('column', Attempt.Column);
          Event.Add('revision', Attempt.Version);
          Event.Add('target_revision', Attempt.TargetVersion);
          Event.Add('target_text', MainForm.FindEditor(OtherFile).BufferText);
          Event.Add('lease', Attempt.Lease);
          Event.Add('stamp', Attempt.Stamp);
          Event.Add('uri', PathToUri(MainFile));
          Event.Add('target_uri', PathToUri(OtherFile));
          Event.Add('method', I.Method);
          Event.Add('params', I.Params);
          WriteLn('qual_relationship_submit ', Event.AsJSON);
        finally Event.Free end;
    end;
    if Ticket = 0 then Broker.BeginBatch(MaxInt)
    else if Assigned(FormTickets) and not FormTickets.ContainsKey(Ticket) then begin
      FormTickets.Add(Ticket, False);
      Inc(FormSubmitted);
    end;
  end;
end;

procedure TBench.Streamed(Ticket: Int64; Outcome: TGraphOutcome; Reply: TGraphReply);
var Sent: Boolean; Line: Integer; Name, Source: String; Attempt: TQualAttempt; Event: TJSONObject;
begin
  if Assigned(QualLines) and QualLines.TryGetValue(Ticket, Attempt) then begin
    QualLines.Remove(Ticket);
    Line := Attempt.Line;
    if GetEnvironmentVariable('LAPIS_QUAL_RELATIONSHIPS') = '1' then begin
      // Record all outcomes, including stale, empty and truncated responses.
      // A downstream verifier must independently check the source and target.
      Event := TJSONObject.Create;
      try
        Event.Add('run', RunId);
        Event.Add('ticket', Ticket);
        Event.Add('line', Line);
        Event.Add('column', Attempt.Column);
        Event.Add('revision', Attempt.Version);
        Event.Add('current_revision', Session(MainFile).DocumentVersion(MainFile));
        Event.Add('target_revision', Attempt.TargetVersion);
        Event.Add('current_target_revision', Session(OtherFile).DocumentVersion(OtherFile));
        Event.Add('target_text', MainForm.FindEditor(OtherFile).BufferText);
        Event.Add('uri', PathToUri(MainFile));
        Event.Add('target_uri', PathToUri(OtherFile));
        Event.Add('outcome', Ord(Outcome));
        if (Line >= 0) and (Line < Main.Text.Lines.Count) then Event.Add('source', Main.Text.Lines[Line]);
        if Reply <> nil then begin
          Event.Add('seen', Reply.Seen);
          Event.Add('skipped', Reply.Skipped);
          Event.Add('lease', Reply.Origin.Lease);
          Event.Add('stamp', Reply.Origin.Stamp);
          if Length(Reply.Items) = 1 then Event.Add('reply', Reply.Items[0]);
        end;
        WriteLn('qual_relationship ', Event.AsJSON);
      finally Event.Free end;
    end;
    if (GetEnvironmentVariable('LAPIS_QUAL_RELATIONSHIPS') = '1') and
       (GetEnvironmentVariable('LAPIS_QUAL_FAIR_20') = '1') and
       (Outcome = goAnswered) and (Reply <> nil) and (Length(Reply.Items) = 1) and
       (Reply.Skipped = 0) and (Attempt.Version = Session(MainFile).DocumentVersion(MainFile)) and
       (Attempt.TargetVersion = Session(OtherFile).DocumentVersion(OtherFile)) and
       (Attempt.Stamp = LspMutations) and (Reply.Origin.Lease = Attempt.Lease) and
       (Reply.Origin.Stamp = Attempt.Stamp) and
       FixtureDefinition(Reply.Items[0], PathToUri(OtherFile), 'area', 4, 8) then
      QualUnique.AddOrSetValue(Line, True);
    if (GetEnvironmentVariable('LAPIS_QUAL_RELATIONSHIPS') <> '1') and
       (Outcome = goAnswered) and (Reply <> nil) and (Length(Reply.Items) = 1) and (Reply.Skipped = 0) and
       (Line >= 0) and (Line < Main.Text.Lines.Count) then begin
      Name := 'use_' + IntToStr(Line - StreamLine);
      Source := Main.Text.Lines[Line];
      if FixtureDeclaration(Source, Name) and
         FixtureDefinition(Reply.Items[0], PathToUri(MainFile), Name, Line) then
        QualUnique.AddOrSetValue(Line, True)
      else Inc(QualRejected);
    end;
  end;
  if Assigned(FormTickets) then begin
    Need(FormTickets.TryGetValue(Ticket, Sent), 'a typing graph ticket ended without a matching submission');
    FormTickets.Remove(Ticket);
    if Sent then Inc(FormCompleted) else begin
      Inc(FormUnsent);
      if Outcome = goTimedOut then begin
        Inc(FormHeld);
        Exit;
      end;
    end;
  end;
  Inc(Outcomes[Ord(Outcome)]);
  if Outcome = goDeferred then begin
    StreamDeferred := True;
    WriteLn('passive discovery deferred');
    Exit;
  end;
  if Outcome = goAnswered then begin
    Inc(StreamDone);
    if (StreamChanged <> 0) and (TurnMs = 0) then TurnMs := Ms(Counter - StreamChanged);
  end
  else if not (Outcome in [goPreempted, goStale, goCancelled]) then begin
    Inc(StreamBad);
    if Reply <> nil then WriteLn('stream outcome ', Ord(Outcome), ' ', Reply.Error)
    else WriteLn('stream outcome ', Ord(Outcome));
  end;
end;

procedure TBench.StartStream(const Limits: TGraphLimits);
var T: QWord;
begin
  if (GetEnvironmentVariable('LAPIS_QUAL_TICKS') = '1') and not Assigned(QualLines) then begin
    Need(GraphTickTracking, 'qualification tick tracking requires -dLAPIS_QUAL_TICKS');
    CheckFixtureParser;
    QualLines := TDictionary<Int64, TQualAttempt>.Create;
    // What is confirmed stays so from one attempt to the next. Each ends with an
    // undo, so the sites have the same text again.
    if QualUnique = nil then begin
      QualUnique := TDictionary<Integer, Boolean>.Create;
      QualRejected := 0;
    end;
  end;
  if GetEnvironmentVariable('LAPIS_QUAL_FAIR_20') = '1' then begin
    Need((GetEnvironmentVariable('LAPIS_QUAL_RELATIONSHIPS') = '1') and
      (GetEnvironmentVariable('LAPIS_QUAL_TICKS') = '1') and Assigned(QualLines) and
      Assigned(QualUnique), 'fair probe requires relationship and tick tracking');
    Need(LowerCase(ExtractFileExt(MainFile)) = '.py', 'fair probe requires Python fixture');
  end;
  StreamFrom := Broker.Stats.Started;
  StreamDeferred := False;
  StreamDone := 0;
  StreamBad := 0;
  StreamChanged := 0;
  TurnMs := 0;
  Broker.Limits := Limits;
  Stall.Work := Counter;
  Broker.BeginBatch(MaxInt);
  Streaming := True;
  T := GetTickCount64 + 10000;
  while (Broker.Stats.Started = StreamFrom) and not StreamDeferred and (GetTickCount64 < T) do Spin;
  Need((Broker.Stats.Started > StreamFrom) or StreamDeferred, 'the stream begins or reports deferral');
  Pause(Random(250));
end;

procedure TBench.StopStream;
begin
  Streaming := False;
  Broker.CancelAll;
  FreeAndNil(QualLines);
  Broker.Limits := Harsh;
  Broker.BeginBatch(MaxInt);
end;
{$ENDIF}

function TBench.Diagnostics(const Bad: String): Double;
var T: QWord; Version: Integer; Changed, Now: Int64; Before: String; Asking: Boolean;
  {$IFNDEF CONTROL}TickStart: TGraphStats; UniqueStart, RejectStart, ProofLine: Integer;{$ENDIF}

  function Seen: Boolean;
  var D: TLspDiagnostic;
  begin
    for D in Session(MainFile).Diagnostics(MainFile) do
      if Pos(Bad, D.Message) > 0 then Exit(True);
    Result := False;
  end;

begin
  Need(not Seen, 'no error before');
  WireArmDiagnostic(TSessionAccess(Session(MainFile)).Client, PathToUri(MainFile), Bad);
  Before := Main.BufferText;
  Version := Session(MainFile).DocumentVersion(MainFile);
  Changed := 0;
  Asking := AskLate;
  {$IFNDEF CONTROL}
  TickStart := Broker.Stats;
  UniqueStart := 0;
  RejectStart := QualRejected;
  if Assigned(QualUnique) then UniqueStart := QualUnique.Count;
  {$ENDIF}
  Stall.Arm;
  T0 := Counter;
  WireAttemptInput(TSessionAccess(Session(MainFile)).Client, T0);
  Main.Text.CommandProcessor(ecChar, 'q', nil);
  Main.Text.Update;
  Stall.DialogMs := Ms(Counter - T0); // of the character itself
  {$IFNDEF CONTROL}Broker.NoteInput;{$ENDIF}
  repeat
    Application.ProcessMessages;
    Now := Counter;
    if (Changed = 0) and (Session(MainFile).DocumentVersion(MainFile) > Version) then begin
      Changed := Now;
      WireAttemptVersion(TSessionAccess(Session(MainFile)).Client, Session(MainFile).DocumentVersion(MainFile));
      {$IFNDEF CONTROL}
      StreamAt := Broker.Stats.Started;
      StreamChanged := Now;
      TurnMs := 0;
      if Streaming then WireMark(TSessionAccess(Session(MainFile)).Client, Bad);
      {$ENDIF}
    end;
    if Seen then Break;
    {$IFNDEF CONTROL}
    if Asking and (Changed <> 0) and (Ms(Now - Changed) >= LastWait) and Session(MainFile).Quiet then begin
      Asking := False;
      Submit(MainFile, LateMethod, LateParams);
      Tick;
    end;
    {$ENDIF}
    WaitForInput;
  until Ms(Now - T0) > DiagnosticLimit;
  Main.Text.Update;
  Now := Counter;
  Stall.Finish;
  {$IFNDEF CONTROL}
  if Streaming and Assigned(QualUnique) and (GetEnvironmentVariable('LAPIS_QUAL_TICKS') = '1') then begin
    WriteLn('qual_tick row=', RowCount + 1,
      ' wall_ticks=', Broker.Stats.TickWallTicks - TickStart.TickWallTicks,
      ' thread_cycles=', Broker.Stats.TickThreadCycles - TickStart.TickThreadCycles,
      ' frequency=', Frequency, ' answered=', StreamDone,
      ' unique_confirmed=', QualUnique.Count - UniqueStart, ' rejected=', QualRejected - RejectStart,
      ' version=', Session(MainFile).DocumentVersion(MainFile), ' diagnostic_correlation=unknown');
    Write('qual_fixture_lines row=', RowCount + 1);
    for ProofLine in QualUnique.Keys do Write(' ', ProofLine);
    WriteLn;
  end;
  {$ENDIF}
  Need(Changed <> 0, 'the change was sent');
  if Seen then begin
    Result := Ms(Now - T0);
    WireAttemptMeasure(TSessionAccess(Session(MainFile)).Client, Now, 0);
    Need(Result < DiagnosticLimit, 'late diagnostics');
  end else Result := DiagnosticLimit;
  Appeared := T0 + System.Round(Result * Frequency / 1000);
  ThinkMs := Ms(Changed - T0);
  SentAt := Changed;
  {$IFNDEF CONTROL}
  StreamAll := 0;
  if Streaming then begin
    StreamSent := Broker.Stats.Started - StreamAt;
    WireMarked(StreamWritten, StreamArrived);
    if Result >= DiagnosticLimit then StreamArrived := Appeared; // never came
    Need(StreamArrived > 0, 'the diagnostic was seen on its way');
    StreamAll := Broker.Stats.Started - StreamFrom;
    // How long the graph waits after a change. Not part of the time.
    if GetEnvironmentVariable('LAPIS_POLICY_NATURAL') <> '1' then
      while (TurnMs = 0) and (Ms(Counter - Changed) < DiagnosticLimit) do Spin;
    if (TurnMs = 0) and (GetEnvironmentVariable('LAPIS_POLICY_NATURAL') <> '1') then TurnMs := DiagnosticLimit;
    StopStream;
  end;
  {$ENDIF}
  Main.Text.Undo;
  Need(Main.BufferText = Before, 'the text is restored');
  T := GetTickCount64 + 60000;
  Version := Session(MainFile).DocumentVersion(MainFile);
  while (Seen or (Session(MainFile).DocumentVersion(MainFile) = Version)) and (GetTickCount64 < T) do Spin;
  Need(not Seen, 'the error goes away');
  Main.Text.Modified := False;
end;
