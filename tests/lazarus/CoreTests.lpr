// SPDX-License-Identifier: GPL-2.0-or-later
program CoreTests;

{$mode delphi}{$H+}{$codepage utf8}

uses SysUtils, Classes, Windows, DebugReader, EditorPositions;

var
  Checks: Integer;

procedure Check(Ok: Boolean; const Msg: String);
begin
  if not Ok then raise Exception.Create(Msg);
  Inc(Checks);
end;

procedure Positions;
const
  Line: UTF8String = #9'é中😀é';
  Columns: array[0..7] of Integer = (1, 2, 4, 7, -1, 11, 12, 14);
var
  I, Col, Offset: Integer;
begin
  for I := 0 to High(Columns) do begin
    Check(TryEditorColumn(Line, I, Col) = (Columns[I] > 0), 'UTF-16 boundary');
    Check(Col = Columns[I], 'UTF-8 byte position');
    if Col > 0 then
      Check(TryLspOffset(Line, Col, Offset) and (Offset = I), 'round trip');
  end;
  Check(not TryLspOffset(Line, 8, Offset), 'split UTF-8');
  Check(not TryEditorColumn(Line, 8, Col), 'past end');
  Check(not TryEditorColumn(#$C0#$80, 1, Col), 'overlong');
  Check(not TryEditorColumn(#$F0#$90, 2, Col), 'truncated');
  Check(not TryEditorColumn(#$ED#$A0#$80, 1, Col), 'encoded surrogate');
  Check(TryEditorColumn('', 0, Col) and (Col = 1), 'empty line');
end;

type
  TReceiver = class
    Received: Integer;
    Done: Boolean;
    procedure Got(R: TMIRecord; Session: Integer);
  end;

procedure TReceiver.Got(R: TMIRecord; Session: Integer);
begin
  Check(GetCurrentThreadId = MainThreadID, 'dispatch thread');
  Check(Session = 7, 'obsolete session');
  if R.Kind = mrGdbExited then Done := True
  else begin
    Inc(Received);
    Check(R.Token = Received, 'MI ordering');
  end;
end;

procedure Reader;
var
  Input, Output: THandle;
  Written: DWORD;
  Sink: TReceiver;
  S: String;
  Deadline: QWord;
begin
  Sink := TReceiver.Create;
  CurrentDebugSession := 7;
  try
    Check(CreatePipe(Input, Output, nil, 0), 'test pipe');
    TDebugReader.Create(Input, Sink.Got, 7);
    S := '1^done'#13#10'2^do';
    Check(WriteFile(Output, S[1], Length(S), Written, nil), 'first fragment');
    S := 'ne'#10'3^done'#10;
    Check(WriteFile(Output, S[1], Length(S), Written, nil), 'second fragment');
    CloseHandle(Output);
    Deadline := GetTickCount64 + 5000;
    while not Sink.Done and (GetTickCount64 < Deadline) do CheckSynchronize(20);
    Check(Sink.Done and (Sink.Received = 3), 'MI EOF');
  finally
    CurrentDebugSession := -1;
    Sink.Free;
  end;
end;

procedure MI;
var
  R: TMIRecord;
begin
  Check(ParseMILine(BytesOf('(gdb) '#13#10)) = nil, 'prompt');
  R := ParseMILine(BytesOf('78^done,stack=[frame={level="0",func="main"},frame={level="1",func="caller"}]'#13#10));
  try
    Check((R.Kind = mrResult) and (R.Token = 78) and (R.Cls = 'done'), 'result');
    Check(R.Results.Get('stack').Items[1].S('func') = 'caller', 'nested frame');
  finally R.Free end;
  R := ParseMILine(BytesOf('~"a\042b\n"'));
  try
    Check((R.Kind = mrConsole) and (R.Text = 'a"b'#10), 'stream');
  finally R.Free end;
  Check(MIQuote('a\"b') = '"a\\\"b"', 'quote');
end;

begin
  SetMultiByteConversionCodePage(CP_UTF8);
  Check(SizeOf(Pointer) = 8, 'expected 64-bit');
  Positions;
  MI;
  Reader;
  WriteLn(Checks, ' checks passed');
end.
