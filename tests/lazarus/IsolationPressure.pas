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
    Limit: Integer; // clangd's --limit-references
    // For diagnostics the request only has to be sent before they appear, and the
    // text changes again while it may still be under way.
    Loose: Boolean;
    Edited: Boolean; // the command itself changes the text, so the broker may drop the reply
    Ticket, Written, Foreground, First, Last: Int64;
    Changed: Int64; // when the change was sent whose diagnostic is awaited
    Taken: Int64; // when the broker delivered the outcome
    Bytes, Items, Files, Seen, ErrorCode: Integer;
    function Valid: Boolean;
    function Overlap(KeyStart: Int64): Boolean;
    function Fields(Primary: Boolean; KeyStart: Int64): String;
  end;

function WireClock: Int64;
// Every server process that this program started, and the program it ran.
procedure WireStarted(const Exe: String);
function WireStarts(out Exe: String): Integer;
procedure WireArm(Slot: Integer; Client: Pointer; const Op: String);
procedure WireTag(Slot: Integer; const Label_: String; Pair, Key: Integer);
// For a stream of graph requests: from now on, when was the first one written, and when
// did the first bytes with this text arrive? 0: not yet. The second call ends the watch.
procedure WireMark(Client: Pointer; const Text: String);
procedure WireMarked(out Sent, Arrived: Int64);
procedure WireQueued(Client: Pointer; Id: Integer; const Method: String; Side: Boolean);
procedure WireWritten(Client: Pointer; Id: Integer; Stamp: Int64);
procedure WireNotificationWritten(Client: Pointer; Id: Integer; const Data: TBytes);
procedure WireRead(Client: Pointer; Data: Pointer; Count: Integer; Stamp: Int64);
function WireSent(Slot: Integer): Boolean;
procedure WireFinish(Slot: Integer; var Sample: TPressureSample);
// The graph's decoder calls the first before each reply. The second makes it wait
// there, so that the text of finished replies stays stored.
procedure WireDecode;
procedure WireHoldDecoder(Hold: Boolean);
// The client calls this on the UI thread when it is about to send an editor request.
procedure WireBefore(const Method: String);
procedure WireVisible(Client: Pointer; const Method: String);
procedure WireArmVisible(Client: Pointer; const Method: String);
procedure WireDiagnosticVisible(Client: Pointer; const Uri: String; Version: Integer);
procedure WireArmDiagnostic(Client: Pointer; const Uri, Marker: String);
procedure WireFlush;
function WireAttemptBegin(Client: Pointer; const Scenario, Arm, Uri: String; Pair, BaseVersion: Integer; Warmup: Boolean): Int64;
procedure WireAttemptVersion(Client: Pointer; Version: Integer);
procedure WireAttemptInput(Client: Pointer; Stamp: Int64);
procedure WireAttemptMeasure(Client: Pointer; Stamp: Int64; ThinkMs: Double);
procedure WireAttemptEnd(Client: Pointer; Token: Int64; Completed: Boolean);
var OnBefore: procedure(const Method: String) of object = nil;
// The broker calls this only after accepting a request for transport.
procedure WireGraphStarted(Ticket: Int64);
var OnGraphStarted: procedure(Ticket: Int64) of object = nil;

implementation
uses fpjson, jsonparser, StrUtils, IsolationScenarios, IsolationLifecycle;

type
  TChunk = record Last: Integer; Stamp: Int64 end;
  TCapture = record
    Client: Pointer;
    Method: String;
    GraphId, EditorId: Integer;
    GraphQueued, EditorQueued, GraphAt, EditorAt, EditorFirst, EditorLast, EditAt, DiagnosticAt: Int64;
    Identity: PtrUInt;
    Armed: Boolean;
    Label_: String;
    Sequence, Pair, Key: Integer;
    Data: RawByteString;
    Chunks: array of TChunk;
    Used, Parts: Integer;
    Failed, TraceFailed: Boolean;
    function AtByte(Position: Integer): Int64;
    procedure Inspect(var Sample: TPressureSample);
  end;

var
  Capture: array[1..2] of TCapture;
  Guard: TRTLCriticalSection;
  DecoderMayGo: THandle;
  // The last good reply. Servers repeat them to the byte, and parsing 16 MiB
  // again for each attempt would take most of the run.
  Mark: record
    Client: Pointer;
    Text: array[0..63] of AnsiChar;
    Size, Matched, Id: Integer;
    Sent, Arrived: Int64;
  end;
  Starts: Integer;
  Servers: String;
  AttributionFile: THandle;
  CaptureSequence: Integer;
  TraceEnabled: Boolean;
  Known: record Body, Scenario, Kind: String; Lead, Items, Files: Integer end;

function WireClock: Int64;
begin QueryPerformanceCounter(Result) end;

procedure WireGraphStarted(Ticket: Int64);
begin
  if Assigned(OnGraphStarted) then OnGraphStarted(Ticket);
end;

procedure WireStarted(const Exe: String);
begin
  EnterCriticalSection(Guard);
  try
    Inc(Starts);
    if Servers = '' then Servers := ExpandFileName(Exe)
    else if not SameText(Servers, ExpandFileName(Exe)) then Servers := Servers + '|' + ExpandFileName(Exe);
  finally LeaveCriticalSection(Guard) end;
end;

function WireStarts(out Exe: String): Integer;
begin
  EnterCriticalSection(Guard);
  try
    Result := Starts;
    Exe := Servers;
  finally LeaveCriticalSection(Guard) end;
end;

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
      TraceFailed := False;
      GraphId := 0;
      EditorId := 0;
      GraphAt := 0;
      EditorAt := 0;
      GraphQueued := 0;
      EditorQueued := 0;
      EditorFirst := 0;
      EditorLast := 0;
      EditAt := 0;
      DiagnosticAt := 0;
      Armed := True;
      Label_ := '';
      Pair := 0;
      Key := 0;
      Inc(CaptureSequence);
      Sequence := CaptureSequence;
      Method := 'textDocument/' + Op;
    end;
    Capture[Slot].Identity := PtrUInt(Client);
    Capture[Slot].Client := Client;
  finally LeaveCriticalSection(Guard) end;
end;

procedure WireTag(Slot: Integer; const Label_: String; Pair, Key: Integer);
begin
  Capture[Slot].Label_ := Label_;
  Capture[Slot].Pair := Pair;
  Capture[Slot].Key := Key;
end;

procedure WireMark(Client: Pointer; const Text: String);
begin
  EnterCriticalSection(Guard);
  try
    FillChar(Mark, SizeOf(Mark), 0);
    Mark.Client := Client;
    Mark.Size := Length(Text);
    if (Mark.Size = 0) or (Mark.Size > Length(Mark.Text)) then raise Exception.Create('FAIL text to wait for');
    Move(Text[1], Mark.Text[0], Mark.Size);
  finally LeaveCriticalSection(Guard) end;
end;

procedure WireMarked(out Sent, Arrived: Int64);
begin
  EnterCriticalSection(Guard);
  try
    Sent := Mark.Sent;
    Arrived := Mark.Arrived;
    Mark.Client := nil;
  finally LeaveCriticalSection(Guard) end;
end;

// The text can be cut by the end of a piece. After a mismatch, the longest beginning of
// it that the last letters still match is kept.
procedure LookForMark(Data: PAnsiChar; Count: Integer; Stamp: Int64);
var I, K: Integer;
begin
  for I := 0 to Count - 1 do begin
    while (Mark.Matched > 0) and (Data[I] <> Mark.Text[Mark.Matched]) do begin
      K := Mark.Matched - 1;
      while (K > 0) and not CompareMem(@Mark.Text[0], @Mark.Text[Mark.Matched - K], K) do Dec(K);
      Mark.Matched := K;
    end;
    if Data[I] = Mark.Text[Mark.Matched] then Inc(Mark.Matched);
    if Mark.Matched = Mark.Size then begin
      Mark.Arrived := Stamp;
      Exit;
    end;
  end;
end;

procedure WireQueued(Client: Pointer; Id: Integer; const Method: String; Side: Boolean);
var I: Integer;
begin
  EnterCriticalSection(Guard);
  try
    if Side and (Mark.Client = Client) and (Mark.Id = 0) then Mark.Id := Id;
    for I := 1 to 2 do if Capture[I].Client = Client then begin
      if Side then begin
        if Capture[I].GraphId <> 0 then Capture[I].Failed := True;
        Capture[I].GraphId := Id;
        Capture[I].GraphQueued := WireClock;
      end else if Capture[I].Method = Method then begin
        if Capture[I].EditorId <> 0 then Capture[I].Failed := True;
        Capture[I].EditorId := Id;
        Capture[I].EditorQueued := WireClock;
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
    if (Mark.Client = Client) and (Mark.Id = Id) then Mark.Sent := Stamp;
    for I := 1 to 2 do if Capture[I].Client = Client then begin
      if Id = Capture[I].GraphId then Capture[I].GraphAt := Stamp;
      if Id = Capture[I].EditorId then Capture[I].EditorAt := Stamp;
    end;
  finally LeaveCriticalSection(Guard) end;
end;

// Called by the instrumented writer after the entire notification is written.
procedure WireNotificationWritten(Client: Pointer; Id: Integer; const Data: TBytes);
var I, N: Integer; Head: String; Stamp: Int64;
begin
  if not TraceEnabled or (Id <> 0) then Exit;
  EnterCriticalSection(Guard);
  try
    if (Capture[1].Client <> Client) and (Capture[2].Client <> Client) then Exit;
    N := Length(Data);
    if N > 256 then N := 256;
    if N = 0 then Exit;
    SetString(Head, PAnsiChar(@Data[0]), N);
    if Pos('"textDocument/didChange"', Head) = 0 then Exit;
    Stamp := WireClock;
    for I := 1 to 2 do if Capture[I].Client = Client then begin
      if Capture[I].EditAt <> 0 then Capture[I].TraceFailed := True;
      Capture[I].EditAt := Stamp;
    end;
  finally LeaveCriticalSection(Guard) end;
end;

procedure WireRead(Client: Pointer; Data: Pointer; Count: Integer; Stamp: Int64);
var I: Integer;
begin
  EnterCriticalSection(Guard);
  try
    if (Mark.Client = Client) and (Mark.Arrived = 0) then begin
      LookForMark(Data, Count, Stamp);
      if Mark.Arrived <> 0 then
        for I := 1 to 2 do if Capture[I].Client = Client then Capture[I].DiagnosticAt := Stamp;
    end;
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

procedure WireBefore(const Method: String);
begin if Assigned(OnBefore) then OnBefore(Method) end;

procedure WireVisible(Client: Pointer; const Method: String);
begin LifeVisible(Client, Method) end;

procedure WireArmVisible(Client: Pointer; const Method: String);
begin LifeArmVisible(Client, Method) end;

procedure WireDiagnosticVisible(Client: Pointer; const Uri: String; Version: Integer);
begin LifeDiagnosticVisible(Client, Uri, Version) end;

procedure WireArmDiagnostic(Client: Pointer; const Uri, Marker: String);
begin LifeArmDiagnostic(Client, Uri, Marker) end;

procedure WireFlush;
begin LifeFlush end;

function WireAttemptBegin(Client: Pointer; const Scenario, Arm, Uri: String; Pair, BaseVersion: Integer; Warmup: Boolean): Int64;
begin Result := LifeAttemptBegin(Client, Scenario, Arm, Uri, Pair, BaseVersion, Warmup) end;
procedure WireAttemptVersion(Client: Pointer; Version: Integer);
begin LifeAttemptVersion(Client, Version) end;
procedure WireAttemptInput(Client: Pointer; Stamp: Int64);
begin LifeAttemptInput(Client, Stamp) end;
procedure WireAttemptMeasure(Client: Pointer; Stamp: Int64; ThinkMs: Double);
begin LifeAttemptMeasure(Client, Stamp, ThinkMs) end;
procedure WireAttemptEnd(Client: Pointer; Token: Int64; Completed: Boolean);
begin LifeAttemptEnd(Client, Token, Completed) end;

procedure WireDecode;
begin WaitForSingleObject(DecoderMayGo, INFINITE) end;

procedure WireHoldDecoder(Hold: Boolean);
begin if Hold then ResetEvent(DecoderMayGo) else SetEvent(DecoderMayGo) end;

function UriOf(Item: TJSONData; const Places: String): TJSONData;
var Place: String;
begin
  Result := nil;
  for Place in Places.Split(['|']) do
    if Result = nil then Result := Item.FindPath(Place);
end;

procedure DecodeReply(Msg: TJSONObject; var S: TPressureSample);
var A, V, U: TJSONData; I: Integer; Paths: TStringList; Live: PLiveScenario;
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
  Live := nil;
  if S.Kind <> 'peer' then begin
    Live := FindScenario(S.Scenario);
    if Live = nil then Exit;
  end;
  // A single object counts as a list of one. Null is no answer.
  if A is TJSONArray then S.Items := A.Count
  else if (A is TJSONObject) and (Live <> nil) then S.Items := 1
  else Exit;
  Paths := TStringList.Create;
  try
    Paths.Sorted := True;
    Paths.Duplicates := dupIgnore;
    for I := 0 to S.Items - 1 do begin
      if A is TJSONArray then V := A.Items[I] else V := A;
      if not (V is TJSONObject) then Exit;
      if Live <> nil then begin
        if Assigned(Live^.ItemOk) and not Live^.ItemOk(TJSONObject(V)) then begin
          WriteLn('graph item refused: ', Copy(V.AsJSON, 1, 1000));
          Exit;
        end;
        if Live^.Place = '' then begin
          Paths.Add('main');
          Continue;
        end;
        U := UriOf(V, Live^.Place);
      end else begin
        U := V.FindPath('uri');
        if (U = nil) and (V.FindPath('name') <> nil) then Continue;
      end;
      if (U = nil) or (U.JSONType <> jtString) or (U.AsString = '') then Exit;
      Paths.Add(U.AsString);
    end;
    S.Files := Paths.Count;
    S.Wire := 'ok';
  finally Paths.Free end;
end;

procedure TCapture.Inspect(var Sample: TPressureSample);
var P, H, N, Lead: Integer; Header, Line, Start: String; Msg: TJSONData;
begin
  Sample.Written := GraphAt;
  Sample.Foreground := EditorAt;
  Sample.Wire := 'missing';
  if Failed then begin Sample.Wire := 'invalid'; Exit end;
  Start := '{"jsonrpc":"2.0","id":' + IntToStr(GraphId) + ',';
  Lead := Length(Start);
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
    if (N = Length(Known.Body)) and (Lead = Known.Lead) and (Known.Scenario = Sample.Scenario) and
       (Known.Kind = Sample.Kind) and CompareMem(@Data[P], @Start[1], Lead) and
       CompareMem(@Data[P + Lead], @Known.Body[Lead + 1], N - Lead) then begin
      if Sample.Bytes <> 0 then begin Sample.Wire := 'invalid'; Exit end;
      Sample.Bytes := N;
      Sample.First := AtByte(P);
      Sample.Last := AtByte(P + N - 1);
      Sample.Items := Known.Items;
      Sample.Files := Known.Files;
      Sample.Wire := 'ok';
      Inc(P, N);
      Continue;
    end;
    Msg := GetJSON(Copy(Data, P, N), True);
    try
      if (Msg is TJSONObject) and (TJSONObject(Msg).Find('method') = nil) and
        (TJSONObject(Msg).Get('id', -1) = GraphId) then begin
        if Sample.Bytes <> 0 then begin Sample.Wire := 'invalid'; Exit end;
        Sample.Bytes := N;
        Sample.First := AtByte(P);
        Sample.Last := AtByte(P + N - 1);
        DecodeReply(TJSONObject(Msg), Sample);
        if (Sample.Wire = 'ok') and (N > Lead) and CompareMem(@Data[P], @Start[1], Lead) then begin
          Known.Body := Copy(Data, P, N);
          Known.Scenario := Sample.Scenario;
          Known.Kind := Sample.Kind;
          Known.Lead := Lead;
          Known.Items := Sample.Items;
          Known.Files := Sample.Files;
        end;
      end else if (Msg is TJSONObject) and (EditorId > 0) and
        (TJSONObject(Msg).Find('method') = nil) and (TJSONObject(Msg).Get('id', -1) = EditorId) then begin
        if EditorFirst <> 0 then TraceFailed := True;
        EditorFirst := AtByte(P);
        EditorLast := AtByte(P + N - 1);
      end;
    finally Msg.Free end;
    Inc(P, N);
  end;
end;

procedure WireFinish(Slot: Integer; var Sample: TPressureSample);
var Path, Line: String; Stream: THandleStream;
begin
  EnterCriticalSection(Guard);
  try Capture[Slot].Client := nil finally LeaveCriticalSection(Guard) end;
  try Capture[Slot].Inspect(Sample)
  except on E: Exception do begin
    Sample.Wire := 'invalid';
    WriteLn('invalid graph frame: ', E.Message);
  end end;
  // Optional evidence outside the timed interval. IDs are scoped to the
  // connection captured by WireArm. Missing events remain zero.
  with Capture[Slot] do begin
    if not Armed then Exit;
    Armed := False;
    Path := GetEnvironmentVariable('LAPIS_ATTRIBUTION_TRACE');
    if Path = '' then Exit;
    if AttributionFile = 0 then begin
      AttributionFile := CreateFileW(PWideChar(UTF8Decode(Path)), GENERIC_WRITE, FILE_SHARE_READ,
        nil, CREATE_NEW, FILE_ATTRIBUTE_NORMAL, 0);
      if AttributionFile = INVALID_HANDLE_VALUE then RaiseLastOSError;
    end;
    Line := Format('{"sequence":%d,"label":"%s","pair":%d,"key":%d,"method":"%s",' +
      '"connection":%d,"graph_id":%d,"editor_id":%d,"ambiguous":%d,' +
      '"graph_queued":%d,"graph_written":%d,"graph_first":%d,"graph_last":%d,"graph_delivered":%d,' +
      '"editor_queued":%d,"editor_written":%d,"editor_first":%d,"editor_last":%d,' +
      '"edit_written":%d,"diagnostic_marker":%d}' + LineEnding,
      [Sequence, Label_, Pair, Key, Method, Identity, GraphId, EditorId, Ord(Failed or TraceFailed), GraphQueued, GraphAt, Sample.First, Sample.Last, Sample.Taken,
       EditorQueued, EditorAt, EditorFirst, EditorLast, EditAt, DiagnosticAt]);
    Stream := THandleStream.Create(AttributionFile);
    try if Length(Line) > 0 then Stream.WriteBuffer(Line[1], Length(Line)) finally Stream.Free end;
  end;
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
var Facts: TReplyFacts; Live: PLiveScenario;
begin
  if Wire = 'off' then Exit(Delivery = 'off');
  if Wire = 'stream' then Exit((Files = 0) and (Written > 0));
  if Wire = 'unsent' then Exit(Loose and (Written = 0) and (Bytes = 0));
  Result := False;
  if (Written <= 0) or (First <= 0) or (Last < First) or (Bytes <= 0) then Exit;
  if Wire = 'cancelled' then Exit(((Delivery = 'preempted') or (Loose or Edited) and (Delivery = 'stale')) and (Kind <> 'peer'));
  if (Wire <> 'ok') or (Items = 0) then Exit;
  if (Delivery = 'answered') or (Delivery = 'capped') then begin
    if Seen <> Items then Exit;
  end else if (Delivery <> 'preempted') and
      not ((Delivery = 'oversized') and (Scenario = '16m-over-cap')) and
      not ((Delivery = 'stale') and (Loose or Edited or (Kind = 'peer'))) then Exit;
  if Kind = 'peer' then begin
    if Bytes <> PeerSize(Scenario) then Exit;
    if Scenario = '8m-string' then Exit((Items = 1) and (Files = 0));
    if (Scenario = '2m-nested-two-roots') or (Scenario = '2m-utf8') then Exit((Items > 1000) and (Files = 0));
    Exit((Items > 1000) and (Files = 97));
  end;
  Live := FindScenario(Scenario);
  if Live = nil then Exit;
  Facts.Kind := Kind;
  Facts.Indexed := Indexed;
  Facts.Limit := Limit;
  Facts.Bytes := Bytes;
  Facts.Items := Items;
  Facts.Files := Files;
  Result := Live^.Check(Facts);
end;

function TPressureSample.Overlap(KeyStart: Int64): Boolean;
begin
  if KeyStart = 0 then KeyStart := Foreground;
  // A request must have been written after the change and before the diagnostic arrived.
  if Wire = 'stream' then Exit(Valid and (Bytes > 0) and (First > 0) and (First < Last));
  Result := (Wire = 'ok') and Valid and (Written < KeyStart);
  // An answer that was complete before the change delays no diagnostic.
  if Loose then Exit(Result and (Last > Changed));
  // The load of the peer is the arrival of its reply. A real server is free again
  // when its answer begins to arrive.
  if Kind = 'peer' then Result := Result and (KeyStart < Last)
  else Result := Result and (KeyStart < First);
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
  TraceEnabled := GetEnvironmentVariable('LAPIS_ATTRIBUTION_TRACE') <> '';
  InitCriticalSection(Guard);
  DecoderMayGo := CreateEvent(nil, True, True, nil);
finalization
  if AttributionFile <> 0 then CloseHandle(AttributionFile);
  DoneCriticalSection(Guard);
end.
