// SPDX-License-Identifier: GPL-2.0-or-later
program SpiderAnalysisPolicyTests;
{$mode delphi}{$H+}
uses SysUtils, SpiderAnalysisPolicy;
var P: TDeepAnalysisPolicy; A, B: Int64; N: Integer;
procedure Check(OK: Boolean; const Name: String);
begin
  Inc(N);
  if not OK then begin WriteLn('FAIL ',Name); Halt(1) end;
end;
begin
  P := TDeepAnalysisPolicy.Create;
  try
    Check(P.Progress.State = asIdle, 'initial idle');
    Check(not P.Allows(0), 'zero denied');
    Check(P.BeginExplicit(0) = 0, 'empty denied');
    Check(P.BeginExplicit(DeepAnalysisLimit+1) = 0, 'over limit denied');
    A := P.BeginExplicit(2);
    Check(A <> 0, 'explicit start');
    Check(P.BeginExplicit(1) = 0, 'running denied');
    Check(P.Allows(A), 'first allowed');
    Check(not P.CanStart(A), 'no submitted work');
    P.Submitted(A, 11);
    Check(not P.Allows(A), 'one outstanding');
    Check(P.CanStart(A), 'queued ticket may start');
    P.Finished(A, 12, True, False);
    Check(P.Progress.Finished = 0, 'wrong ticket ignored');
    P.Finished(A, 11, False, False);
    Check(P.Progress.Unresolved = 1, 'unverified stays unresolved');
    Check(P.Allows(A), 'next allowed');
    P.Submitted(A, 12);
    P.Finished(A, 11, True, False);
    Check(P.Progress.Finished = 1, 'duplicate ignored');
    P.Finished(A, 12, True, False);
    Check(P.Progress.State = asIncomplete, 'unverified batch incomplete');
    P.ConfirmVerified(A, 11);
    Check(P.Progress.State = asIncomplete, 'old proof ignored');
    Check(not P.CanStart(A), 'finished denied');
    B := P.BeginExplicit(2);
    Check(B > A, 'new generation');
    P.Submitted(B, 20);
    P.Interrupt;
    Check(P.Progress.State = asInterrupted, 'interrupted');
    Check(P.Progress.ContentionPossible, 'possible residual work');
    Check(not P.Allows(B) and not P.CanStart(B), 'interruption fences');
    A := P.BeginExplicit(1);
    Check(P.Progress.ContentionPossible, 'previous debt retained');
    P.DebtSettled;
    Check(not P.Progress.ContentionPossible, 'settled debt cleared');
    P.Submitted(A, 30);
    P.Finished(B, 20, True, False);
    Check(P.Progress.Finished = 0, 'old generation ignored');
    P.Finished(A, 30, True, False);
    Check(P.Progress.State = asComplete, 'verified completion');
    A := P.BeginExplicit(1);
    P.Submitted(A, 40);
    P.Finished(A, 40, False, True);
    P.ConfirmVerified(A, 40);
    Check(P.Progress.State = asComplete, 'explicit proof accepted');
    Check(P.Progress.ContentionPossible, 'uncertain transport debt');
    A := P.BeginExplicit(1);
    P.Incomplete;
    Check(P.Progress.State = asIncomplete, 'submission failure incomplete');
    WriteLn('PASS ', N, ' checks');
  finally
    P.Free;
  end;
end.
