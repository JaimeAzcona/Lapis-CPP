// Probe-only UI-thread scope accounting. Nested scopes are measured once.
unit IsolationClientWork;
{$mode delphi}{$H+}
interface
procedure ClientWorkEnter(Kind: Integer; MayCallForeign: Boolean = False);
procedure ClientWorkLeave;
procedure ClientWorkFlush;
implementation
uses Windows, SysUtils, Classes, fpjson;
type
  TInterval = record
    First, Last: Int64;
    Kinds: QWord;
    Foreign: Boolean;
  end;
var
  Enabled, Dropped, Flushed: Boolean;
  MainThread: DWORD;
  Depth, Count, Overflow: Integer;
  ForeignStack: array[0..127] of Boolean;
  KindStack: array[0..127] of Integer;
  Began, Frequency: Int64;
  Kinds: QWord;
  Foreign: Boolean;
  Intervals: array of TInterval;
  Path, Run: String;

procedure EndSegment(var Ended: Int64);
begin
  QueryPerformanceCounter(Ended);
  if Count >= 500000 then begin Dropped := True; Exit end;
  if Count = Length(Intervals) then SetLength(Intervals, Count + 4096);
  Intervals[Count].First := Began;
  Intervals[Count].Last := Ended;
  Intervals[Count].Kinds := Kinds;
  Intervals[Count].Foreign := Foreign;
  Inc(Count);
end;

procedure ClientWorkEnter(Kind: Integer; MayCallForeign: Boolean);
var Ended: Int64;
begin
  if not Enabled or (GetCurrentThreadId <> MainThread) then Exit;
  if (Overflow > 0) or (Depth >= Length(KindStack)) or (Kind < 0) or (Kind > 62) then begin
    Dropped := True; Inc(Overflow); Exit;
  end;
  if Depth = 0 then begin
    QueryPerformanceCounter(Began); Kinds := 0; Foreign := False;
  end else if MayCallForeign and not Foreign then begin
    EndSegment(Ended); Began := Ended; Kinds := 0;
  end;
  ForeignStack[Depth] := MayCallForeign; KindStack[Depth] := Kind;
  Inc(Depth);
  Kinds := Kinds or (QWord(1) shl Kind);
  Foreign := Foreign or MayCallForeign;
end;

procedure ClientWorkLeave;
var Ended: Int64; I: Integer; ParentForeign: Boolean;
begin
  if not Enabled or (GetCurrentThreadId <> MainThread) then Exit;
  if Overflow > 0 then begin Dec(Overflow); Exit end;
  if Depth <= 0 then begin Dropped := True; Exit end;
  Dec(Depth);
  ParentForeign := False;
  for I := 0 to Depth - 1 do ParentForeign := ParentForeign or ForeignStack[I];
  if (Depth = 0) or (ParentForeign <> Foreign) then begin
    EndSegment(Ended);
    if Depth > 0 then begin
      Began := Ended; Kinds := 0;
      for I := 0 to Depth - 1 do Kinds := Kinds or (QWord(1) shl KindStack[I]);
    end;
  end;
  Foreign := ParentForeign;
end;

procedure ClientWorkFlush;
var H: THandle; Stream: THandleStream; J: TJSONObject; I: Integer;
  procedure Put;
  var S: RawByteString;
  begin
    S := RawByteString(J.AsJSON + #10);
    if Length(S) > 0 then Stream.WriteBuffer(S[1], Length(S));
    J.Clear;
  end;
begin
  if not Enabled or Flushed then Exit;
  Flushed := True;
  H := CreateFileW(PWideChar(UTF8Decode(Path)), GENERIC_WRITE, FILE_SHARE_READ, nil, CREATE_NEW,
    FILE_ATTRIBUTE_NORMAL, 0);
  if H = INVALID_HANDLE_VALUE then Exit;
  try
    Stream := THandleStream.Create(H);
    J := TJSONObject.Create;
    try
      J.Add('event', 'work_start'); J.Add('run', Run); J.Add('frequency', Frequency);
      J.Add('thread', Int64(MainThread)); J.Add('complete_client_coverage', False); Put;
      for I := 0 to Count - 1 do begin
        J.Add('event', 'work_interval'); J.Add('run', Run); J.Add('thread', Int64(MainThread));
        J.Add('first', Intervals[I].First); J.Add('last', Intervals[I].Last);
        J.Add('kinds', Int64(Intervals[I].Kinds)); J.Add('foreign', Intervals[I].Foreign); Put;
      end;
      J.Add('event', 'work_end'); J.Add('run', Run);
      J.Add('dropped', Dropped or (Depth <> 0) or (Overflow <> 0)); J.Add('count', Count); Put;
    finally J.Free; Stream.Free end;
  finally CloseHandle(H) end;
end;

initialization
  Path := GetEnvironmentVariable('LAPIS_LIFECYCLE_TRACE');
  Enabled := Path <> '';
  if Enabled then begin
    Path := Path + '.work.jsonl';
    Run := GetEnvironmentVariable('LAPIS_ISO_RUN');
    MainThread := GetCurrentThreadId;
    QueryPerformanceFrequency(Frequency);
  end;
finalization
  ClientWorkFlush;
end.
