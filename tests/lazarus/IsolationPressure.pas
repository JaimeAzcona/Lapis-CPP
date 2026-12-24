// SPDX-License-Identifier: GPL-2.0-or-later
// Harness only. Take the timestamps at the pipe, before framing, decoding or
// UI dispatch. A discarded frame still has a server outcome. Decode the private
// copy after timing has stopped, including replies the broker never receives.
unit IsolationPressure;
{$mode delphi}{$H+}

interface
uses Windows, SysUtils, Classes;

type
  TPressureSample = record
    Scenario, Kind, Wire, Delivery: String;
    Indexed: Boolean;
    Ticket, Written, Foreground, First, Last: Int64;
    Bytes, Items, Files, Seen, ErrorCode: Integer;
    function Valid: Boolean;
    function Overlap(KeyStart: Int64): Boolean;
    function Fields(Primary: Boolean; KeyStart: Int64): String;
  end;

function WireClock: Int64;
procedure WireArm(Slot: Integer; Client: Pointer; const Op: String);
procedure WireQueued(Client: Pointer; Id: Integer; const Method: String; Side: Boolean);
procedure WireWritten(Client: Pointer; Id: Integer; Stamp: Int64);
procedure WireRead(Client: Pointer; Data: Pointer; Count: Integer; Stamp: Int64);
function WireSent(Slot: Integer): Boolean;
procedure WireFinish(Slot: Integer; var Sample: TPressureSample);

implementation
uses fpjson, jsonparser, StrUtils;

type
  TChunk = record Last: Integer; Stamp: Int64 end;
  TCapture = record
    Client: Pointer;
    Method: String;
    GraphId, EditorId: Integer;
    GraphAt, EditorAt: Int64;
    Data: RawByteString;
    Chunks: array of TChunk;
    Used, Parts: Integer;
    Failed: Boolean;
    function AtByte(Position: Integer): Int64;
    procedure Inspect(var Sample: TPressureSample);
  end;

var
  Capture: array[1..2] of TCapture;
  Guard: TRTLCriticalSection;

function WireClock: Int64;
begin QueryPerformanceCounter(Result) end;

procedure WireArm(Slot: Integer; Client: Pointer; const Op: String);
begin
  EnterCriticalSection(Guard);
  try
    with Capture[Slot] do begin
      // Reuse capacity between trials. No JSON, IO or heap growth in a hook.
      if Length(Data) = 0 then begin
        SetLength(Data, 24 * 1024 * 1024);
        SetLength(Chunks, 65536);
      end;
      Used := 0;
      Parts := 0;
      Failed := False;
      GraphId := 0;
      EditorId := 0;
      GraphAt := 0;
      EditorAt := 0;
      Method := 'textDocument/' + Op;
    end;
    Capture[Slot].Client := Client;
  finally LeaveCriticalSection(Guard) end;
end;

procedure WireQueued(Client: Pointer; Id: Integer; const Method: String; Side: Boolean);
var I: Integer;
begin
  EnterCriticalSection(Guard);
  try
    for I := 1 to 2 do if Capture[I].Client = Client then begin
      if Side then begin
        if Capture[I].GraphId <> 0 then Capture[I].Failed := True;
        Capture[I].GraphId := Id;
      end else if Capture[I].Method = Method then begin
        if Capture[I].EditorId <> 0 then Capture[I].Failed := True;
        Capture[I].EditorId := Id;
      end;
    end;
  finally LeaveCriticalSection(Guard) end;
end;

procedure WireWritten(Client: Pointer; Id: Integer; Stamp: Int64);
var I: Integer;
begin
  if Id <= 0 then Exit;
  EnterCriticalSection(Guard);
  try
    for I := 1 to 2 do if Capture[I].Client = Client then begin
      if Id = Capture[I].GraphId then Capture[I].GraphAt := Stamp;
      if Id = Capture[I].EditorId then Capture[I].EditorAt := Stamp;
    end;
  finally LeaveCriticalSection(Guard) end;
end;

procedure WireRead(Client: Pointer; Data: Pointer; Count: Integer; Stamp: Int64);
var I: Integer;
begin
  EnterCriticalSection(Guard);
  try
    for I := 1 to 2 do if Capture[I].Client = Client then begin
      if (Count > Length(Capture[I].Data) - Capture[I].Used) or
         (Capture[I].Parts >= Length(Capture[I].Chunks)) then begin
        Capture[I].Failed := True;
        Exit;
      end;
      Move(Data^, Capture[I].Data[Capture[I].Used + 1], Count);
      Inc(Capture[I].Used, Count);
      Capture[I].Chunks[Capture[I].Parts].Last := Capture[I].Used;
      Capture[I].Chunks[Capture[I].Parts].Stamp := Stamp;
      Inc(Capture[I].Parts);
    end;
  finally LeaveCriticalSection(Guard) end;
end;

function WireSent(Slot: Integer): Boolean;
begin
  EnterCriticalSection(Guard);
  try Result := Capture[Slot].GraphAt <> 0 finally LeaveCriticalSection(Guard) end;
end;

function TCapture.AtByte(Position: Integer): Int64;
var I: Integer;
begin
  for I := 0 to Parts - 1 do if Position <= Chunks[I].Last then Exit(Chunks[I].Stamp);
  Result := 0;
end;

procedure DecodeReply(Msg: TJSONObject; var S: TPressureSample);
var A, V, U: TJSONData; I: Integer; Paths: TStringList;
begin
  S.Wire := 'invalid';
  if Msg.Get('jsonrpc','') <> '2.0' then Exit;
  A := Msg.Find('result');
  if Msg.Find('error') <> nil then begin
    if A <> nil then Exit;
    S.ErrorCode := Msg.GetPath('error.code').AsInteger;
    if S.ErrorCode = -32800 then S.Wire := 'cancelled' else S.Wire := 'error';
    Exit;
  end;
  if not (A is TJSONArray) then Exit;
  S.Items := A.Count;
  Paths := TStringList.Create;
  try
    Paths.Sorted := True;
    Paths.Duplicates := dupIgnore;
    for I := 0 to A.Count - 1 do begin
      V := A.Items[I];
      if not (V is TJSONObject) then Exit;
      if EndsStr('incoming', S.Scenario) then begin
        U := V.FindPath('from.uri');
        if not (V.FindPath('fromRanges') is TJSONArray) or (V.FindPath('fromRanges').Count <> 2) then Exit;
      end else if S.Scenario = 'symbols' then U := V.FindPath('location.uri')
      else if S.Scenario = 'outline' then begin
        if V.FindPath('name') = nil then Exit;
        Paths.Add('main');
        Continue;
      end else begin
        U := V.FindPath('uri');
        if (S.Kind = 'peer') and (U = nil) and (V.FindPath('name') <> nil) then Continue;
      end;
      if (U = nil) or (U.JSONType <> jtString) or (U.AsString = '') then Exit;
      Paths.Add(U.AsString);
    end;
    S.Files := Paths.Count;
    S.Wire := 'ok';
  finally Paths.Free end;
end;

procedure TCapture.Inspect(var Sample: TPressureSample);
var P, H, N: Integer; Header, Line: String; Msg: TJSONData;
begin
  Sample.Written := GraphAt;
  Sample.Foreground := EditorAt;
  Sample.Wire := 'missing';
  if Failed then begin Sample.Wire := 'invalid'; Exit end;
  P := 1;
  while P <= Used do begin
    H := PosEx(#13#10#13#10, Data, P);
    if (H = 0) or (H + 3 > Used) then Break;
    Header := Copy(Data, P, H - P);
    N := -1;
    for Line in Header.Split([#13,#10]) do
      if StartsText('Content-Length:', Line) then N := StrToIntDef(Trim(Copy(Line,16,MaxInt)), -1);
    P := H + 4;
    if N <= 0 then begin Sample.Wire := 'invalid'; Exit end;
    if N > Used - P + 1 then Break;
    Msg := GetJSON(Copy(Data, P, N), True);
    try
      if (Msg is TJSONObject) and (TJSONObject(Msg).Find('method') = nil) and
        (TJSONObject(Msg).Get('id', -1) = GraphId) then begin
        if Sample.Bytes <> 0 then begin Sample.Wire := 'invalid'; Exit end;
        Sample.Bytes := N;
        Sample.First := AtByte(P);
        Sample.Last := AtByte(P + N - 1);
        DecodeReply(TJSONObject(Msg), Sample);
      end;
    finally Msg.Free end;
    Inc(P, N);
  end;
end;

procedure WireFinish(Slot: Integer; var Sample: TPressureSample);
begin
  EnterCriticalSection(Guard);
  try Capture[Slot].Client := nil finally LeaveCriticalSection(Guard) end;
  try Capture[Slot].Inspect(Sample)
  except on E: Exception do begin
    Sample.Wire := 'invalid';
    WriteLn('invalid graph frame: ', E.Message);
  end end;
end;

function PeerSize(const Scenario: String): Integer;
begin
  if StartsStr('8m', Scenario) then Exit(8388608);
  if Scenario = '16m-over-cap' then Exit(16777216);
  if StartsStr('2m', Scenario) or (Scenario = 'burst-2m') then Exit(2097152);
  if (Scenario = '256k') or (Scenario = 'delay40') then Exit(262144);
  Result := 0;
end;

function TPressureSample.Valid: Boolean;
var Full: Boolean;
begin
  if Wire = 'off' then Exit(Delivery = 'off');
  Result := False;
  if (Written <= 0) or (First <= 0) or (Last < First) or (Bytes <= 0) then Exit;
  if Wire = 'cancelled' then Exit((Delivery = 'preempted') and (Kind <> 'peer'));
  if (Wire <> 'ok') or (Items = 0) then Exit;
  if (Delivery = 'answered') or (Delivery = 'capped') then begin
    if Seen <> Items then Exit;
  end else if (Delivery <> 'preempted') and
      not ((Delivery = 'oversized') and (Scenario = '16m-over-cap')) and
      not ((Delivery = 'stale') and (Kind = 'peer')) then Exit;
  if Kind = 'peer' then begin
    if Bytes <> PeerSize(Scenario) then Exit;
    if Scenario = '8m-string' then Exit((Items = 1) and (Files = 0));
    if (Scenario = '2m-nested-two-roots') or (Scenario = '2m-utf8') then Exit((Items > 1000) and (Files = 0));
    Exit((Items > 1000) and (Files = 97));
  end;
  // The fixture has 300 local callers and 40 x 25 others, two sites each.
  // clangd's workspace symbol search is deliberately limited to 300.
  if (Bytes < Items * 32) or (Bytes > 8 * 1024 * 1024) then Exit;
  Full := Indexed or (Kind = 'py');
  if EndsStr('references', Scenario) then begin
    if Full then Exit((Items = 2601) and (Files = 42));
    Exit((Items = 601) and (Files = 2));
  end;
  if EndsStr('incoming', Scenario) then begin
    if Full then Exit((Items = 1300) and (Files = 41));
    Exit((Items = 300) and (Files = 1));
  end;
  if Scenario = 'outline' then Exit((Items >= 300) and (Files = 1));
  if Scenario = 'symbols' then begin
    if Kind = 'py' then Exit((Items = 1300) and (Files = 41));
    Exit((Items = 300) and (Files >= 1) and (Files <= 41));
  end;
end;

function TPressureSample.Overlap(KeyStart: Int64): Boolean;
begin
  if KeyStart = 0 then KeyStart := Foreground;
  Result := (Wire = 'ok') and Valid and (Written < KeyStart) and (KeyStart < Last);
end;

function TPressureSample.Fields(Primary: Boolean; KeyStart: Int64): String;
begin
  Result := Format(',%s,%s,%d,%d,%d,%d',[Wire, Delivery, Bytes, Items, Files, Written]);
  if Primary then begin
    if KeyStart = 0 then KeyStart := Foreground;
    Result := Result + ',' + IntToStr(KeyStart);
  end;
  Result := Result + Format(',%d,%d',[First, Last]);
end;

initialization
  InitCriticalSection(Guard);
finalization
  DoneCriticalSection(Guard);
end.
