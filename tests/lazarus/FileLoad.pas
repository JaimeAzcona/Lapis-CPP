// SPDX-License-Identifier: GPL-2.0-or-later
// What FileLoadBench measures, what must come out, and the check of its results.
// Has no windows and no servers, so that the check can be tested by itself.
unit FileLoad;

{$mode delphi}{$H+}

interface

uses SysUtils, Classes, fpjson;

type
  TFileScenario = (fsQuiet, fsBuild, fsSave, fsBurst, fsSwitch, fsSteady);
  // Told: by the harness, with the smallest message that is right.
  TFileCondition = (fcM7, fcM7Told, fcOff, fcCandidate);
  TFileOp = (foCompletion, foHover, foDefinition, foDiagnostics, foTyping);

const
  ScenarioNames: array[TFileScenario] of String = ('quiet', 'build', 'save', 'burst', 'switch', 'steady');
  ConditionNames: array[TFileCondition] of String = ('m7', 'm7-told', 'off', 'candidate');
  OpNames: array[TFileOp] of String = ('completion', 'hover', 'definition', 'diagnostics', 'typing');
  KindNames: array[0..1] of String = ('cpp', 'py');
  // From the end of one batch of writes to the next one. 0: writes without a pause.
  BatchMs: array[TFileScenario] of Integer = (0, 0, 5000, 10000, 20000, 0);
  // Messages to the server for one batch.
  LeastTold: array[TFileScenario] of Integer = (0, 0, 1, 1, 1, 0);
  MostTold: array[TFileScenario] of Integer = (0, 0, 1, 2, 2, 0);

  // The limits of the gate, see M8_3A_HANDOFF.md.
  MostMs = 20; MostShare = 0.1; TypingMs = 2; TickMs = 8; StallMs = 50;
  Debounce = 400; // the editor's own wait before it sends a changed text
  LateMs = 1500; // for diagnostics, besides the work of the server
  LeastAttempts = 100;

function BatchScenario(Scenario: TFileScenario): Boolean;
function Percentile95(const Values: TArray<Double>): Double;
// Reads all results in Folder. Lines: a table and every reason to refuse them.
// True only if every kind, scenario, condition and round is there and within the limits.
// All rounds of a row count together: Rounds times Attempts must be at least 100.
function CheckResults(const Folder: String; Rounds, Attempts: Integer; Lines: TStrings): Boolean;

implementation

uses jsonparser, Math, Generics.Collections;

function BatchScenario(Scenario: TFileScenario): Boolean;
begin
  Result := BatchMs[Scenario] > 0;
end;

// Nearest rank, as in report_isolation.py.
function Percentile95(const Values: TArray<Double>): Double;
var Sorted: TArray<Double>;
begin
  if Values = nil then Exit(NaN);
  Sorted := Copy(Values);
  TArrayHelper<Double>.Sort(Sorted);
  Result := Sorted[Ceil(0.95 * Length(Sorted)) - 1];
end;

function Numbers(Data: TJSONData): TArray<Double>;
var I: Integer;
begin
  Result := nil;
  if (Data = nil) or (Data.JSONType <> jtArray) then raise Exception.Create('a list of samples is missing');
  SetLength(Result, Data.Count);
  for I := 0 to High(Result) do begin
    if Data.Items[I].JSONType <> jtNumber then raise Exception.Create('a sample is no number');
    Result[I] := Data.Items[I].AsFloat;
    if IsNan(Result[I]) or (Result[I] < 0) then raise Exception.Create('a sample is negative');
  end;
end;

function Load(const Path: String): TJSONObject;
var L: TStringList; Data: TJSONData;
begin
  L := TStringList.Create;
  try
    L.LoadFromFile(Path);
    Data := GetJSON(L.Text);
  finally L.Free end;
  if (Data = nil) or (Data.JSONType <> jtObject) then begin
    Data.Free;
    raise Exception.Create('no result');
  end;
  Result := TJSONObject(Data);
end;

function CheckResults(const Folder: String; Rounds, Attempts: Integer; Lines: TStrings): Boolean;
var
  Kind, Name: String;
  Round: Integer;
  S: TFileScenario;
  C: TFileCondition;
  All: array of array[TFileCondition] of TJSONObject; // by round
  Ok, Complete: Boolean;

  procedure Refuse(const Why: String);
  begin
    Lines.Add('REFUSED ' + Name + ': ' + Why);
    Ok := False;
  end;

  // Of this round.
  function Samples(C: TFileCondition; const Key: String): TArray<Double>;
  begin
    Result := Numbers(All[Round - 1][C].Find(Key));
  end;

  function Pooled(C: TFileCondition; const Key: String): TArray<Double>;
  var I: Integer;
  begin
    Result := nil;
    for I := 0 to High(All) do Result := Result + Numbers(All[I][C].Find(Key));
  end;

  function Highest(const Values: TArray<Double>): Double;
  var V: Double;
  begin
    Result := 0;
    for V in Values do if V > Result then Result := V;
  end;

  // Whether this run measured what it should, whatever came out.
  procedure CheckRun(C: TFileCondition);
  var R: TJSONObject; Op: TFileOp; Told: TArray<Double>; I, Batches: Integer; Seconds: Double;
  begin
    R := All[Round - 1][C];
    if (R.Get('kind', '') <> Kind) or (R.Get('scenario', '') <> ScenarioNames[S]) or (R.Get('condition', '') <> ConditionNames[C]) or
      (R.Get('round', 0) <> Round) then Refuse('the result belongs to another run');
    if R.Get('status', '') <> 'complete' then Refuse('not complete: ' + R.Get('error', ''));
    if R.Get('failures', -1) <> 0 then Refuse(Format('%d requests had no answer', [R.Get('failures', -1)]));
    for Op := Low(Op) to High(Op) do
      if Length(Samples(C, OpNames[Op])) < Attempts then
        Refuse(Format('%d attempts of %s instead of %d', [Length(Samples(C, OpNames[Op])), OpNames[Op], Attempts]));
    Batches := R.Get('batches', -1);
    Seconds := R.Get('writing', -1.0);
    if (Batches < 1) and (S <> fsQuiet) then Refuse('nothing was written');
    if not BatchScenario(S) and (Seconds < 60) then Refuse(Format('%.0f s of writing instead of 60', [Seconds]));
    if C in [fcOff, fcCandidate] then begin
      if not (R.Find('graph') is TJSONObject) then raise Exception.Create('the graph requests were not counted');
      if R.Objects['graph'].Get('timeout', 0) > 0 then
        Lines.Add(Format('GRAPH TIMEOUTS %s %s: %s', [Name, ConditionNames[C], R.Objects['graph'].AsJSON]));
    end;
    if C in [fcM7, fcOff] then Exit; // these servers are not told
    Told := Samples(C, 'told'); // messages for each batch, or in all
    if BatchScenario(S) then begin
      if Length(Told) <> Batches then Refuse('batches and messages do not match');
      for I := 0 to High(Told) do begin
        if Told[I] < LeastTold[S] then Refuse(Format('a message was lost after batch %d', [I + 1]));
        if Told[I] > MostTold[S] then Refuse(Format('%.0f messages for batch %d, at most %d', [Told[I], I + 1, MostTold[S]]));
      end;
      if Length(Samples(C, 'right')) <> Batches then
        Refuse(Format('diagnostics were right after %d of %d batches', [Length(Samples(C, 'right')), Batches]));
    end else begin
      if Length(Told) <> 1 then raise Exception.Create('the number of messages is missing');
      if (S = fsSteady) and ((Told[0] < 1) or (Told[0] > Seconds / 3 + 2)) then
        Refuse(Format('%.0f messages in %.0f s of steady writing', [Told[0], Seconds]));
      if (S <> fsSteady) and (Told[0] <> 0) then Refuse(Format('%.0f messages for nothing', [Told[0]]));
    end;
  end;

  procedure Compare;
  var Op: TFileOp; A, B, Limit, Base: Double; Text: String;
  begin
    for Op := Low(Op) to High(Op) do begin
      A := Percentile95(Pooled(fcM7Told, OpNames[Op]));
      B := Percentile95(Pooled(fcCandidate, OpNames[Op]));
      Base := A;
      if Op = foDiagnostics then Base := Max(0, A - Debounce);
      if Op = foTyping then Limit := TypingMs else Limit := Max(MostMs, MostShare * Base);
      Text := Format('| %s | %s | %.1f | %.1f | %.1f | %.1f | %+.1f of %.1f |', [Name, OpNames[Op], Percentile95(Pooled(fcM7, OpNames[Op])), A,
        Percentile95(Pooled(fcOff, OpNames[Op])), B, B - A, Limit]);
      Lines.Add(Text);
      if B - A > Limit then Refuse(Format('%s is %.1f ms slower at p95, at most %.1f', [OpNames[Op], B - A, Limit]));
    end;
  end;

  // What a single moment of a single run decides.
  procedure CheckCandidate;
  var Base: Double; Ticks, Right: TArray<Double>; I: Integer; R: TJSONObject;
  begin
    Ticks := Samples(fcCandidate, 'ticks');
    if Ticks = nil then Refuse('no graph ticks');
    if Highest(Ticks) > TickMs then Refuse(Format('a graph tick took %.1f ms', [Highest(Ticks)]));
    if Highest(Samples(fcCandidate, 'stalls')) > StallMs then Refuse(Format('the UI thread was held for %.1f ms', [Highest(Samples(fcCandidate, 'stalls'))]));
    if BatchScenario(S) then begin
      // The server's own work is that of the told M7, from the message on.
      Base := Highest(Samples(fcM7Told, 'served'));
      Right := Samples(fcCandidate, 'right');
      for I := 0 to High(Right) do
        if Right[I] > LateMs + Base then Refuse(Format('diagnostics were right %.0f ms after batch %d, at most %.0f', [Right[I], I + 1, LateMs + Base]));
    end;
    R := All[Round - 1][fcCandidate];
    if R.Get('graphOld', -1) <> 0 then Refuse(Format('%d graph answers with an old position', [R.Get('graphOld', -1)]));
    // While somebody writes all the time, there is no moment at which an answer would hold.
    if (S <> fsSteady) and (R.Get('graphRight', 0) < 1) then Refuse('the graph had no answer');
    if not R.Get('graphAfter', False) then Refuse('the graph does not answer after the end of the writing');
    // The author's own check for leaks. The gate has no such limits.
    if (R.Get('threadsAfter', 999999) > R.Get('threadsBefore', 0) + 2) or (R.Get('handlesAfter', 999999) > R.Get('handlesBefore', 0) + 16) then
      Refuse(Format('leak check: threads %d -> %d, handles %d -> %d', [R.Get('threadsBefore', -1), R.Get('threadsAfter', -1), R.Get('handlesBefore', -1), R.Get('handlesAfter', -1)]));
    if R.Get('watchesLeft', -1) <> 0 then Refuse('a watch did not end');
  end;

begin
  Ok := True;
  if Rounds < 1 then Rounds := 1;
  if Rounds * Attempts < LeastAttempts then begin
    Name := 'the check';
    Refuse(Format('%d attempts are too few, at least %d', [Rounds * Attempts, LeastAttempts]));
  end;
  Lines.Add('| Run | Operation | M7, p95 ms | M7 told | Watch off | Candidate | Candidate - M7 told |');
  Lines.Add('|---|---|---|---|---|---|---|');
  for Kind in KindNames do
    for S := Low(S) to High(S) do begin
      All := nil;
      SetLength(All, Rounds);
      try
        Complete := True;
        for Round := 1 to Rounds do begin
          Name := Format('%s-%s-r%d', [Kind, ScenarioNames[S], Round]);
          for C := Low(C) to High(C) do
            try
              All[Round - 1][C] := Load(Folder + '\' + Format('%s-%s-%s-r%d.json', [Kind, ScenarioNames[S], ConditionNames[C], Round]));
              CheckRun(C);
            except
              on E: Exception do begin
                Refuse(ConditionNames[C] + ': ' + E.Message);
                Complete := False;
              end;
            end;
        end;
        if Complete then
          try
            for Round := 1 to Rounds do begin
              Name := Format('%s-%s-r%d', [Kind, ScenarioNames[S], Round]);
              CheckCandidate;
            end;
            Name := Format('%s-%s', [Kind, ScenarioNames[S]]);
            Compare;
          except
            on E: Exception do Refuse(E.Message);
          end;
      finally
        for Round := 1 to Rounds do for C := Low(C) to High(C) do All[Round - 1][C].Free;
      end;
    end;
  if Ok then Lines.Add('ACCEPTED') else Lines.Add('REFUSED');
  Result := Ok;
end;

end.
