// SPDX-License-Identifier: GPL-2.0-or-later
// One typed character makes an error in the open file. The clock stops when the
// editor has drawn it. Then the text is restored and the error must go away.

const DiagnosticLimit = 10000; // ms. Later counts as a failure, with this time

{$IFNDEF CONTROL}
// Short requests one after the other, as fast as the broker's limits let them go.
// Each asks for another place, because the broker joins equal ones.
procedure TBench.Feed;
var I: TGraphIntent; Ticket: Int64;
begin
  if StreamDeferred then Exit;
  while Broker.Waiting < 2 do begin
    Inc(Asked);
    I := Default(TGraphIntent);
    I.Method := 'textDocument/definition';
    I.Path := MainFile;
    I.DocumentBytes := FixtureByteBound(MainFile);
    I.Params := Format('{%s,"position":{"line":%d,"character":%d}}', [StreamUri, StreamLine + Asked mod 300, StreamChar]);
    I.Receiver := Streamed;
    // The batch of the product ends after a time. The user would begin the next.
    Ticket := Broker.Submit(I);
    if Ticket = 0 then Broker.BeginBatch(MaxInt)
    else if Assigned(FormTickets) and not FormTickets.ContainsKey(Ticket) then begin
      FormTickets.Add(Ticket, False);
      Inc(FormSubmitted);
    end;
  end;
end;

procedure TBench.Streamed(Ticket: Int64; Outcome: TGraphOutcome; Reply: TGraphReply);
var Sent: Boolean;
begin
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
  Broker.Limits := Harsh;
  Broker.BeginBatch(MaxInt);
end;
{$ENDIF}

function TBench.Diagnostics(const Bad: String): Double;
var T: QWord; Version: Integer; Changed, Now: Int64; Before: String; Asking: Boolean;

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
  Stall.Arm;
  T0 := Counter;
  Main.Text.CommandProcessor(ecChar, 'q', nil);
  Main.Text.Update;
  Stall.DialogMs := Ms(Counter - T0); // of the character itself
  {$IFNDEF CONTROL}Broker.NoteInput;{$ENDIF}
  repeat
    Application.ProcessMessages;
    Now := Counter;
    if (Changed = 0) and (Session(MainFile).DocumentVersion(MainFile) > Version) then begin
      Changed := Now;
      {$IFNDEF CONTROL}
      WireAttemptVersion(TSessionAccess(Session(MainFile)).Client, Session(MainFile).DocumentVersion(MainFile));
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
  Need(Changed <> 0, 'the change was sent');
  if Seen then begin
    Result := Ms(Now - T0);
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
