// SPDX-License-Identifier: GPL-2.0-or-later
program IsolationPressureTests;
{$mode delphi}{$H+}

uses SysUtils, IsolationPressure;

var Tests: Integer; Client, Other: Integer;

procedure Check(Yes: Boolean; const Test: String);
begin
  Inc(Tests);
  if not Yes then raise Exception.Create(Test);
end;

function Frame(const Body: String): String;
begin
  Result := 'Content-Length: ' + IntToStr(Length(Body)) + #13#10#13#10 + Body;
end;

function References(Files, Count: Integer): String;
var I: Integer; Body: String;
begin
  Body := '{"jsonrpc":"2.0","id":100,"result":[';
  for I := 0 to Count - 1 do begin
    if I > 0 then Body := Body + ',';
    Body := Body + '{"uri":"file:///src/unit' + IntToStr(I mod Files) + '.cpp","range":{}}';
  end;
  Result := Frame(Body + ']}');
end;

function Replay(const Payload: String; At: Int64): TPressureSample;
var Head, Tail: String;
begin
  Result := Default(TPressureSample);
  Result.Scenario := 'references';
  Result.Kind := 'cpp';
  Result.Indexed := True;
  Result.Delivery := 'preempted';
  WireArm(1, @Client, 'rename');
  WireQueued(@Client, 100, 'textDocument/references', True);
  WireWritten(@Client, 100, 10);
  Check(WireSent(1), 'graph write witnessed');
  // A different connection with the same ID is no evidence.
  WireQueued(@Other, 100, 'textDocument/references', True);
  WireRead(@Other, @Payload[1], Length(Payload), 11);
  Head := Frame('{"jsonrpc":"2.0","method":"notification"}') + Copy(Payload,1,Length(Payload) div 2);
  Tail := Copy(Payload,Length(Payload) div 2 + 1, MaxInt);
  WireRead(@Client, @Head[1], 5, 12);
  WireRead(@Client, @Head[6], Length(Head) - 5, 15);
  WireQueued(@Client, 4, 'textDocument/hover', False);
  WireWritten(@Client, 4, 18);
  WireQueued(@Client, 5, 'textDocument/rename', False);
  if At <> 0 then WireWritten(@Client, 5, At);
  WireRead(@Client, @Tail[1], Length(Tail), 30);
  WireFinish(1, Result);
end;

var S: TPressureSample; Good, Exe: String; Sent, Arrived: Int64;
begin
  Good := References(42, 2601);
  S := Replay(Good, 20);
  Check(S.Valid, 'preempted but complete success on wire');
  Check((S.First = 15) and (S.Last = 30) and (S.Foreground = 20), 'matching frame and request only');
  Check(not S.Overlap(0), 'a server whose answer has begun is free');
  Check(S.Overlap(14) and not S.Overlap(15) and not S.Overlap(10), 'the bounds of a real server are strict');
  S.Loose := True;
  Check(S.Overlap(25), 'a diagnostic may come later');
  S.Changed := 29;
  Check(S.Overlap(35), 'the end of the answer came after the change');
  S.Changed := 30;
  Check(not S.Overlap(35), 'the whole answer was there before the change');
  S.Changed := 0;
  S.Wire := 'cancelled';
  Check(not S.Overlap(25), 'a withdrawn request loads nothing');
  S := Replay(Good, 20);
  S.Delivery := 'capped';
  Check(not S.Valid, 'wrong delivered item count');
  S.Seen := 2601;
  Check(S.Valid, 'capped delivery retained true item count');
  S := Replay(Good, 35);
  Check(S.Valid and not S.Overlap(0), 'rename issued after dialog and after last byte');
  S := Replay(Good, 0);
  Check(not S.Overlap(0), 'foreground never written');
  S := Replay(References(1, 2601), 20);
  Check(not S.Valid, 'wrong file count');
  S := Replay(References(42, 1000), 20);
  Check(not S.Valid, 'truncated references');
  S := Replay(Frame('{"jsonrpc":"2.0","id":100,"error":{"code":-32800}}'), 20);
  Check(S.Valid and not S.Overlap(0) and (S.Wire = 'cancelled'), 'server cancellation discarded');
  S := Default(TPressureSample);
  S.Kind := 'peer';
  S.Scenario := '256k';
  S.Wire := 'ok';
  S.Delivery := 'preempted';
  S.Bytes := 262144;
  S.Items := 1200;
  S.Files := 97;
  S.Written := 10;
  S.First := 15;
  S.Last := 30;
  Check(S.Overlap(25) and not S.Overlap(30) and not S.Overlap(10), 'the bounds of the peer are strict');
  S.Kind := 'cpp';
  S.Scenario := 'references';
  S.Indexed := True;
  S.Bytes := 200000;
  S.Items := 2601;
  S.Files := 42;
  S.Delivery := 'stale';
  Check(not S.Valid, 'a stale reply without an edit');
  S.Edited := True;
  Check(S.Valid, 'the command changed the text');
  S := Default(TPressureSample);
  S.Kind := 'py';
  S.Wire := 'stream';
  S.Written := 5;
  S.Last := 15;
  Check(not S.Overlap(20), 'no request between the change and the diagnostic');
  S.Bytes := 1;
  Check(not S.Overlap(20), 'started, but not written');
  S.First := 14;
  Check(S.Overlap(20), 'one request between them');
  S.Kind := 'cpp';
  Check(S.Overlap(20), 'the same with clangd');
  S.Bytes := 0;
  Check(not S.Overlap(20), 'clangd without a request');
  S.Bytes := 1;
  S.First := 15;
  Check(not S.Overlap(20), 'written when the diagnostic was there');
  // The stamps of a stream.
  WireMark(@Client, 'totalq');
  WireQueued(@Other, 7, 'textDocument/definition', True);
  WireQueued(@Client, 8, 'textDocument/definition', False);
  WireQueued(@Client, 9, 'textDocument/definition', True);
  WireQueued(@Client, 10, 'textDocument/definition', True);
  WireWritten(@Other, 9, 3);
  WireWritten(@Client, 9, 4);
  WireWritten(@Client, 10, 5);
  Exe := 'total tototal';
  WireRead(@Client, @Exe[1], Length(Exe), 6);
  Exe := 'q'' and totalq';
  WireRead(@Other, @Exe[1], Length(Exe), 7);
  WireRead(@Client, @Exe[1], 1, 8);
  WireRead(@Client, @Exe[1], Length(Exe), 9);
  WireMarked(Sent, Arrived);
  Check((Sent = 4) and (Arrived = 8), 'first request and a text in two pieces');
  WireMark(@Client, 'totalq');
  WireWritten(@Client, 10, 5);
  WireMarked(Sent, Arrived);
  Check((Sent = 0) and (Arrived = 0), 'an earlier request is not one after the change');
  WireStarted('one.exe');
  WireStarted('ONE.exe');
  Check((WireStarts(Exe) = 2) and SameText(ExtractFileName(Exe), 'one.exe'), 'server starts are counted');
  S := Replay(Frame('{"jsonrpc":"2.0","id":100,"error":{"code":-32603}}'), 20);
  Check(not S.Valid and (S.Wire = 'error') and (S.ErrorCode = -32603), 'server error fails');
  S := Replay(Frame('{"jsonrpc":"2.0","id":101,"result":[]}'), 20);
  Check(not S.Valid and (S.Wire = 'missing'), 'missing reply');
  S := Replay(Good + Good, 20);
  Check(not S.Valid, 'duplicate reply');
  S := Replay(Copy(Good,1,Length(Good)-1), 20);
  Check(not S.Valid, 'incomplete frame');
  S := Replay(Frame('{"jsonrpc":"2.0","id":100,"result":[}'), 20);
  Check(not S.Valid, 'invalid JSON');
  WriteLn(Tests, ' pressure checks passed');
end.
