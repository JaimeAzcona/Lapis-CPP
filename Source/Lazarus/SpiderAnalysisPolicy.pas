// SPDX-License-Identifier: GPL-2.0-or-later
unit SpiderAnalysisPolicy;
{$mode delphi}{$H+}
interface

const
  DeepAnalysisLimit = 128;

type
  TAnalysisState = (asIdle, asRunning, asComplete, asIncomplete, asInterrupted);
  TAnalysisProgress = record
    State: TAnalysisState;
    Total, Submitted, Finished, Unresolved: Integer;
    ContentionPossible: Boolean;
  end;

  // UI-thread state. A new token requires an explicit user action. Tokens are
  // scoped to this policy instance and never survive interruption.
  TDeepAnalysisPolicy = class
  private
    FGeneration, FActive, FTicket, FLastFinished: Int64;
    FLastUnverified: Boolean;
    FProgress: TAnalysisProgress;
  public
    function BeginExplicit(Total: Integer): Int64;
    function Allows(Token: Int64): Boolean;
    function CanStart(Token: Int64): Boolean;
    // Call only after a broker ticket has been accepted.
    procedure Submitted(Token, Ticket: Int64);
    // Complete once per accepted ticket, including cancellation and stale results.
    procedure Finished(Token, Ticket: Int64; Verified, MayStillRun: Boolean);
    // A semantic consumer may confirm the most recently finished ticket after
    // checking its evidence. Transport success alone must never confirm it.
    procedure ConfirmVerified(Token, Ticket: Int64);
    // Stop all new submissions immediately. Outstanding work remains fenced by
    // the broker's normal debt and recovery rules.
    procedure Interrupt;
    procedure Incomplete;
    // Only the broker may clear this after observing all relevant debt settled.
    procedure DebtSettled;
    property Progress: TAnalysisProgress read FProgress;
  end;

implementation

function TDeepAnalysisPolicy.BeginExplicit(Total: Integer): Int64;
var Possible: Boolean;
begin
  Result := 0;
  if (FProgress.State = asRunning) or (Total < 1) or (Total > DeepAnalysisLimit) or
     (FGeneration = High(Int64)) then Exit;
  Inc(FGeneration);
  FActive := FGeneration;
  FLastFinished := 0; FLastUnverified := False;
  FTicket := 0;
  Possible := FProgress.ContentionPossible;
  FillChar(FProgress, SizeOf(FProgress), 0);
  FProgress.ContentionPossible := Possible;
  FProgress.State := asRunning;
  FProgress.Total := Total;
  Result := FActive;
end;

function TDeepAnalysisPolicy.CanStart(Token: Int64): Boolean;
begin
  Result := (Token <> 0) and (Token = FActive) and
    (FProgress.State = asRunning) and (FTicket <> 0);
end;

function TDeepAnalysisPolicy.Allows(Token: Int64): Boolean;
begin
  Result := (Token <> 0) and (Token = FActive) and
    (FProgress.State = asRunning) and (FProgress.Submitted < FProgress.Total) and
    (FProgress.Submitted = FProgress.Finished);
end;

procedure TDeepAnalysisPolicy.Submitted(Token, Ticket: Int64);
begin
  if (Ticket <> 0) and Allows(Token) then begin
    FLastFinished := 0; FLastUnverified := False;
    FTicket := Ticket;
    Inc(FProgress.Submitted);
  end;
end;

procedure TDeepAnalysisPolicy.Finished(Token, Ticket: Int64; Verified, MayStillRun: Boolean);
begin
  if (Token = 0) or (Token <> FGeneration) or
     (Ticket = 0) or (Ticket <> FTicket) or (FProgress.Finished >= FProgress.Submitted) then Exit;
  FLastFinished := 0; FLastUnverified := False;
  FTicket := 0;
  FLastFinished := Ticket;
  FLastUnverified := not Verified;
  Inc(FProgress.Finished);
  if not Verified then Inc(FProgress.Unresolved);
  if MayStillRun then FProgress.ContentionPossible := True;
  if (FProgress.State = asRunning) and (FProgress.Finished = FProgress.Total) then begin
    if FProgress.Unresolved = 0 then FProgress.State := asComplete
    else FProgress.State := asIncomplete;
    FActive := 0;
  end;
end;

procedure TDeepAnalysisPolicy.ConfirmVerified(Token, Ticket: Int64);
begin
  if (Token = 0) or (Token <> FGeneration) or (Ticket = 0) or
     (Ticket <> FLastFinished) or not FLastUnverified then Exit;
  FLastUnverified := False;
  Dec(FProgress.Unresolved);
  if (FProgress.State = asIncomplete) and
     (FProgress.Finished = FProgress.Total) and (FProgress.Unresolved = 0) then
    FProgress.State := asComplete;
end;

procedure TDeepAnalysisPolicy.DebtSettled;
begin
  // A currently outstanding ticket cannot be certified settled here.
  if FTicket = 0 then FProgress.ContentionPossible := False;
end;

procedure TDeepAnalysisPolicy.Incomplete;
begin
  if FProgress.State <> asRunning then Exit;
  Interrupt;
  FProgress.State := asIncomplete;
end;

procedure TDeepAnalysisPolicy.Interrupt;
begin
  if FProgress.State <> asRunning then Exit;
  FActive := 0;
  FProgress.State := asInterrupted;
  if FProgress.Submitted > FProgress.Finished then FProgress.ContentionPossible := True;
end;

end.
