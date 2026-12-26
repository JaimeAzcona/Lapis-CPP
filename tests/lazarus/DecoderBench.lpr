// SPDX-License-Identifier: GPL-2.0-or-later
// Does typing suffer from the thread that decodes graph replies? Each key edits a
// document of 20 KB while replies of 8.3 MB are decoded one after another.
//
//   DecoderBench <decode|none> <round> <one|all> <file for the delays> [keys 200]
//   DecoderBench busy <processor> <seconds>
//
// "one" puts this process and its server on one processor. For "all", start the second
// form once for each processor first. For the comparison build it twice, with the other
// Source/Lazarus/SpiderBroker.pas first in the unit path. The times between the keys
// depend on the round only, so all variants of a round get the same ones.
//
// A delay is the time from posting a key to the end of its edit. Agreed before the first
// measurement, for 15 rounds of 200 keys for each of old priority, normal priority and
// nothing decoded, in rotating order, "one" and "all" judged apart:
//   Harm: p95 of the normal priority is more than 2 ms above that of the old one, over
//     all keys or as the median of the differences by round. Or at least 30 of the 3000
//     keys more are above 16 ms, and a permutation of the rounds gives less than 5 %.
//   No harm: neither, and the 95 % interval of the difference of p95 (rounds drawn
//     again) ends below 2 ms.
//   Everything else is undecided. p99 and the maximum are only reported.
program DecoderBench;

{$mode delphi}{$H+}

uses Interfaces, Windows, SysUtils, Classes, Forms, LspFrames, LspClient, SpiderBroker, TransportPeer, TransportKit;

const Key = $8000 + 7;

type
  TFeeder = class(TThread)
    Lane: TGraphLane;
    Text: ILspText;
    Go: THandle;
    Id: LongInt;
    procedure Execute; override;
  end;

  TKeys = class(TThread)
    Round, Count: Integer;
    procedure Execute; override;
  end;

function CreateWaitableTimerExW(Security: Pointer; Name: PWideChar; Flags, Access: DWORD): THandle; stdcall; external 'kernel32.dll';
function SetWaitableTimer(Timer: THandle; Due: PInt64; Period: LongInt; Routine, Arg: Pointer; Resume: BOOL): BOOL; stdcall; external 'kernel32.dll';

procedure TFeeder.Execute;
begin
  while WaitForSingleObject(Go, INFINITE) = WAIT_OBJECT_0 do begin
    if Terminated then Exit;
    if Lane.Accept(Id, Text.Size) then Lane.Receive(Id, Text);
  end;
end;

procedure TKeys.Execute;
var Timer: THandle; Due, Now: Int64; I: Integer; Seed: Cardinal;
begin
  Timer := CreateWaitableTimerExW(nil, nil, 2, $1F0003); // a precise one
  Seed := 1000 + Round;
  for I := 1 to Count do begin
    Seed := Cardinal(QWord(Seed) * 1664525 + 1013904223);
    Due := -10000 * Int64(10 + (Seed shr 16) mod 20);
    SetWaitableTimer(Timer, @Due, 0, nil, nil, False);
    WaitForSingleObject(Timer, INFINITE);
    QueryPerformanceCounter(Now);
    PostThreadMessage(MainThreadID, Key, 0, Now);
  end;
  CloseHandle(Timer);
end;

procedure Spin(Processor, Seconds: Integer);
var T: QWord;
begin
  SetProcessAffinityMask(GetCurrentProcess, PtrUInt(1) shl Processor);
  T := GetTickCount64 + QWord(Seconds) * 1000;
  repeat until GetTickCount64 >= T;
end;

procedure Run(Decode: Boolean; Round, Count: Integer; const FileName: String);
var
  H: THost; D: TGraphDecoder; Lane: TGraphLane; Hold: ILspSideLane; F: TFeeder; Keys: TKeys; Got: TGraphReply; State: TLaneState;
  M: TMsg; Now, Rate: Int64; Start: QWord; N, Replies: Integer; Reply, Text, Line: String; Delays: TStringList;
begin
  QueryPerformanceFrequency(Rate);
  Reply := '{"id":1,"result":[';
  Line := '{"name":"function_name","kind":12,"range":{"start":{"line":10,"character":4},"end":{"line":20,"character":0}}},';
  while Length(Reply) < 8300000 do Reply := Reply + Line;
  Reply := Reply + '1]}';
  Text := StringOfChar('x', 20000);
  Delays := TStringList.Create;
  H := THost.Create;
  H.Open('a.cpp', Text);
  H.Settle;
  D := TGraphDecoder.Create(H.Broker.Stored);
  Lane := TGraphLane.Create(H.Broker.Stored, D.Tray);
  Hold := Lane;
  F := TFeeder.Create(True);
  F.Lane := Lane;
  F.Text := NewLspText(Length(Reply));
  Move(Reply[1], F.Text.Data^, Length(Reply));
  F.Go := CreateEvent(nil, False, False, nil);
  F.Start;
  Keys := TKeys.Create(True);
  Keys.Round := Round;
  Keys.Count := Count;
  Keys.Priority := tpTimeCritical;
  F.Id := 1;
  Lane.Expect(1);
  if Decode then SetEvent(F.Go);
  Replies := 0;
  N := 0;
  Start := GetTickCount64;
  while (N < Count) and (GetTickCount64 - Start < 60000) do begin
    if Keys.Suspended and (GetTickCount64 - Start >= 300) then Keys.Start;
    MsgWaitForMultipleObjects(0, nil, False, 5, QS_ALLINPUT);
    while PeekMessage(M, 0, 0, 0, PM_REMOVE) do
      if M.message <> Key then DispatchMessage(M)
      else begin
        Text := Text + 'y';
        H.Edit('a.cpp', Text);
        QueryPerformanceCounter(Now);
        Delays.Add(IntToStr((Now - M.lParam) * 1000000 div Rate));
        Inc(N);
      end;
    CheckSynchronize;
    if Decode and Lane.Poll(F.Id, State, Got) then begin
      Inc(Replies);
      if Got <> nil then D.Tray.Discard(Got);
      Inc(F.Id);
      Lane.Expect(F.Id);
      SetEvent(F.Go);
    end;
  end;
  Delays.SaveToFile(FileName); // us
  WriteLn(Format('%d keys, %d replies decoded in %d ms', [N, Replies, GetTickCount64 - Start]));
  Flush(Output);
  ExitProcess(Ord(N < Count)); // whatever is still decoded does not matter
end;

begin
  if ParamStr(1) = '--transport-peer' then begin RunTransportPeer; Halt(0) end;
  if ParamStr(1) = 'busy' then begin Spin(StrToInt(ParamStr(2)), StrToInt(ParamStr(3))); Halt(0) end;
  if ParamCount < 4 then begin WriteLn('see the head of the source'); Halt(2) end;
  if ParamStr(3) = 'one' then SetProcessAffinityMask(GetCurrentProcess, 4);
  Files := ExtractFilePath(ParamStr(0)) + 'decoder\';
  ForceDirectories(Files);
  Application.Initialize;
  Run(ParamStr(1) = 'decode', StrToInt(ParamStr(2)), StrToIntDef(ParamStr(5), 200), ParamStr(4));
end.
