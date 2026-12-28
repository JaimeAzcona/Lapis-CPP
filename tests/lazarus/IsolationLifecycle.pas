// SPDX-License-Identifier: GPL-2.0-or-later
// Opt-in, isolated benchmark instrumentation. No production unit imports this unit.
unit IsolationLifecycle;
{$mode delphi}{$H+}
interface
uses SysUtils;
function LifeUriKey(const Uri: String): String;
procedure LifeOpen(Client: Pointer);
procedure LifeClose(Client: Pointer);
procedure LifeQueue(Client: Pointer; Id: Integer; const Method: String; Graph: Boolean);
procedure LifeContext(Client: Pointer; Id: Integer; Params: TObject);
procedure LifeWrite(Client: Pointer; Id: Integer; const Data: TBytes);
procedure LifeRead(Client: Pointer; Data: Pointer; Count: Integer; Stamp: Int64);
procedure LifeStage(Client: Pointer; Id: Integer; const Stage: String);
procedure LifeNotification(Client: Pointer; const Method: String; Params: TObject; const Stage: String);
procedure LifeAccepted(Client: Pointer; const Uri: String; Params: TObject);
procedure LifeVisible(Client: Pointer; const Method: String);
procedure LifeArmVisible(Client: Pointer; const Method: String);
procedure LifeDiagnosticVisible(Client: Pointer; const Uri: String; Version: Integer);
procedure LifeArmDiagnostic(Client: Pointer; const Uri, Marker: String);
procedure LifeDiagnosticPaint(Client: Pointer; const Uri, Message: String; Version, SL, SC, EL, EC: Integer);
procedure LifeFlush;
procedure LifeBindLane(Client, Lane: Pointer; Id: Integer);
procedure LifeLaneStage(Lane: Pointer; Id: Integer; const Stage: String);
procedure LifeUnsent(Client: Pointer; Id: Integer; const Reason: String);
function LifeAttemptBegin(Client: Pointer; const Scenario, Arm, Uri: String; Pair, BaseVersion: Integer; Warmup: Boolean): Int64;
procedure LifeAttemptVersion(Client: Pointer; Version: Integer);
procedure LifeAttemptInput(Client: Pointer; Stamp: Int64);
procedure LifeAttemptMeasure(Client: Pointer; Stamp: Int64; ThinkMs: Double);
procedure LifeAttemptEnd(Client: Pointer; Token: Int64; Completed: Boolean);
implementation
uses Windows, Classes, Generics.Collections, fpjson, jsonparser;

type
  TAccepted = class
    Version: Integer;
    Items: TDictionary<String, Boolean>;
    constructor Create;
    destructor Destroy; override;
  end;
  TRequest = record Token, Attempt: Int64; Kind, Method, Uri: String; Version: Integer;
    Lane: Pointer; Reused, Delivered, Visible: Boolean end;
  TConnection = class
    Number: Int64;
    Requests: TDictionary<Integer, TRequest>;
    Diagnostics: TDictionary<String, Integer>;
    Accepted: TObjectDictionary<String, TAccepted>;
    ArmMethod: String;
    ArmId, ArmCount: Integer;
    DiagnosticUri, DiagnosticMarker: String;
    Attempt, AttemptVersion: Int64;
    AttemptScenario, AttemptArm, AttemptUri: String;
    AttemptPair, AttemptBase: Integer;
    AttemptWarmup: Boolean;
    Header: RawByteString;
    Body: TBytes;
    Need, Have: Integer;
    First: Int64;
    Broken: Boolean;
    constructor Create;
    destructor Destroy; override;
  end;
var
  Connections: TDictionary<Pointer, TConnection>;
  Guard: TRTLCriticalSection;
  Lines: TStringList;
  Enabled: Boolean;
  NextConnection, NextRequest, NextAttempt, Frequency: Int64;
  RunIdentity: String;
  Dropped, Flushed: Boolean;

function NowStamp: Int64;
begin QueryPerformanceCounter(Result) end;

// Only local absolute Windows file URIs have a comparable key. Preserve path
// case and decode exactly once. Encoded separators cannot be path aliases.
function LifeUriKey(const Uri: String): String;
const HexDigits = '0123456789ABCDEF';
var S, Decoded: RawByteString; I, H, L, N, J, B, MinSecond, MaxSecond, Extra: Integer;
  function Hex(C: AnsiChar): Integer;
  begin
    case C of
      '0'..'9': Result := Ord(C)-Ord('0');
      'a'..'f': Result := Ord(C)-Ord('a')+10;
      'A'..'F': Result := Ord(C)-Ord('A')+10;
    else Result := -1 end;
  end;
begin
  Result := '';
  if not SameText(Copy(Uri, 1, 8), 'file:///') then Exit;
  S := RawByteString(Copy(Uri, 9, MaxInt)); SetLength(Decoded, Length(S)); N := 0; I := 1;
  while I <= Length(S) do begin
    B := Ord(S[I]);
    if B = Ord('%') then begin
      if I+2 > Length(S) then Exit;
      H := Hex(S[I+1]); L := Hex(S[I+2]);
      if (H < 0) or (L < 0) then Exit;
      B := H*16+L; Inc(I, 2);
      if B in [47, 92] then Exit;
    end;
    if (B < 32) or (B = 127) or (B in [35, 63, 92]) then Exit;
    Inc(N); Decoded[N] := AnsiChar(B); Inc(I);
  end;
  SetLength(Decoded, N);
  if (Length(Decoded) < 3) or not (Decoded[1] in ['a'..'z', 'A'..'Z']) or
     (Decoded[2] <> ':') or (Decoded[3] <> '/') then Exit;
  // Strict UTF-8, including the overlong, surrogate and upper-bound cases.
  I := 1;
  while I <= Length(Decoded) do begin
    B := Ord(Decoded[I]); Inc(I);
    if B < 128 then Continue;
    MinSecond := $80; MaxSecond := $BF;
    case B of
      $C2..$DF: Extra := 1;
      $E0..$EF: begin Extra := 2; if B = $E0 then MinSecond := $A0; if B = $ED then MaxSecond := $9F end;
      $F0..$F4: begin Extra := 3; if B = $F0 then MinSecond := $90; if B = $F4 then MaxSecond := $8F end;
    else Exit end;
    if I+Extra-1 > Length(Decoded) then Exit;
    if (Ord(Decoded[I]) < MinSecond) or (Ord(Decoded[I]) > MaxSecond) then Exit;
    for J := 1 to Extra-1 do if (Ord(Decoded[I+J]) < $80) or (Ord(Decoded[I+J]) > $BF) then Exit;
    Inc(I, Extra);
  end;
  I := 4;
  while I <= Length(Decoded) do begin
    N := I; while (I <= Length(Decoded)) and (Decoded[I] <> '/') do Inc(I);
    if (I = N) or ((I-N = 1) and (Decoded[N] = '.')) or
       ((I-N = 2) and (Copy(Decoded, N, 2) = '..')) or (Pos(':', Copy(Decoded, N, I-N)) > 0) then Exit;
    Inc(I);
  end;
  Decoded[1] := UpCase(Decoded[1]);
  // Keep keys ASCII to avoid implicit system-codepage conversions in FPC.
  // The validated UTF-8 bytes are encoded with uppercase hexadecimal digits.
  Result := 'file:///';
  for I := 1 to Length(Decoded) do begin
    B := Ord(Decoded[I]);
    if Decoded[I] in ['a'..'z', 'A'..'Z', '0'..'9', '-', '.', '_', '~', '/', ':'] then
      Result := Result + AnsiChar(B)
    else Result := Result + '%' + HexDigits[(B shr 4)+1] + HexDigits[(B and 15)+1];
  end;
end;

constructor TConnection.Create;
begin inherited Create; Requests := TDictionary<Integer, TRequest>.Create;
  Diagnostics := TDictionary<String, Integer>.Create;
  Accepted := TObjectDictionary<String, TAccepted>.Create([doOwnsValues]) end;
destructor TConnection.Destroy;
begin Accepted.Free; Diagnostics.Free; Requests.Free; inherited Destroy end;

constructor TAccepted.Create;
begin inherited Create; Items := TDictionary<String, Boolean>.Create end;
destructor TAccepted.Destroy;
begin Items.Free; inherited Destroy end;

procedure Emit(C: TConnection; const Event: String; Stamp: Int64; Id: Integer;
  const R: TRequest; const Uri: String = ''; Version: Integer = -1; const Reason: String = '');
var J: TJSONObject; Key: String;
begin
  if Lines.Count >= 500000 then begin Dropped := True; Exit end;
  J := TJSONObject.Create;
  try
    J.Add('event', Event); J.Add('run', RunIdentity); J.Add('connection', C.Number); J.Add('stamp', Stamp);
    if Id > 0 then J.Add('id', Id);
    if R.Token > 0 then begin
      J.Add('request', R.Token); J.Add('kind', R.Kind); J.Add('method', R.Method);
      if R.Attempt > 0 then begin J.Add('attempt', R.Attempt); J.Add('request_uri', R.Uri);
        J.Add('request_version', R.Version) end;
    end;
    if Uri <> '' then begin
      J.Add('uri', Uri); Key := LifeUriKey(Uri); if Key <> '' then J.Add('uri_key', Key);
    end;
    if Version >= 0 then J.Add('version', Version);
    if Reason <> '' then J.Add('reason', Reason);
    if Event = 'trace_start' then begin J.Add('complete', True); J.Add('frequency', Frequency) end;
    Lines.Add(J.AsJSON);
  finally J.Free end;
end;

procedure RequestEvent(C: TConnection; Id: Integer; const Stage: String; Stamp: Int64);
var R: TRequest;
begin
  R := Default(TRequest);
  if C.Requests.TryGetValue(Id, R) and R.Reused then R := Default(TRequest);
  Emit(C, Stage, Stamp, Id, R);
end;

procedure LifeUnsent(Client: Pointer; Id: Integer; const Reason: String);
var C: TConnection; R: TRequest;
begin
  if not Enabled or (Id <= 0) then Exit;
  EnterCriticalSection(Guard);
  try
    try
      if not Connections.TryGetValue(Client, C) then Exit;
      R := Default(TRequest);
      if C.Requests.TryGetValue(Id, R) and R.Reused then R := Default(TRequest);
      Emit(C, 'unsent', NowStamp, Id, R, '', -1, Reason);
    except Dropped := True end;
  finally LeaveCriticalSection(Guard) end;
end;

procedure DoLifeOpen(Client: Pointer);
var C, Old: TConnection;
begin
  if not Enabled then Exit;
  EnterCriticalSection(Guard);
  try
    if Connections.TryGetValue(Client, Old) then begin Connections.Remove(Client); Old.Free end;
    C := TConnection.Create; Inc(NextConnection); C.Number := NextConnection;
    Connections.Add(Client, C); Emit(C, 'trace_start', NowStamp, 0, Default(TRequest));
  finally LeaveCriticalSection(Guard) end;
end;

procedure DoLifeClose(Client: Pointer);
var C: TConnection;
begin
  if not Enabled then Exit;
  EnterCriticalSection(Guard);
  try
    if Connections.TryGetValue(Client, C) then begin
      Emit(C, 'trace_end', NowStamp, 0, Default(TRequest));
      Connections.Remove(Client); C.Free;
    end;
  finally LeaveCriticalSection(Guard) end;
end;

procedure DoLifeQueue(Client: Pointer; Id: Integer; const Method: String; Graph: Boolean);
var C: TConnection; R: TRequest;
begin
  if not Enabled or (Id <= 0) then Exit;
  EnterCriticalSection(Guard);
  try
    if not Connections.TryGetValue(Client, C) then Exit;
    R := Default(TRequest); Inc(NextRequest); R.Token := NextRequest; R.Method := Method;
    if Graph then R.Kind := 'graph' else R.Kind := 'foreground';
    R.Reused := C.Requests.ContainsKey(Id);
    C.Requests.AddOrSetValue(Id, R);
    if not Graph and (C.ArmMethod = Method) then begin Inc(C.ArmCount); C.ArmId := Id end;
    // Reused IDs cannot safely identify late frames or callbacks.
    Emit(C, 'queued', NowStamp, Id, R);
  finally LeaveCriticalSection(Guard) end;
end;

procedure LifeContext(Client: Pointer; Id: Integer; Params: TObject);
var C: TConnection; R: TRequest; U: TJSONData;
begin
  if not Enabled or (Id <= 0) then Exit;
  EnterCriticalSection(Guard);
  try
    try
      if not Connections.TryGetValue(Client, C) or (C.Attempt = 0) or
         not C.Requests.TryGetValue(Id, R) or R.Reused or (R.Kind <> 'foreground') then Exit;
      R.Attempt := C.Attempt;
      R.Version := C.AttemptVersion;
      R.Uri := '';
      if Params is TJSONData then begin
        U := TJSONData(Params).FindPath('textDocument.uri');
        if (U <> nil) and (U.JSONType = jtString) then R.Uri := U.AsString;
      end;
      C.Requests.AddOrSetValue(Id, R);
      Emit(C, 'request_context', NowStamp, Id, R);
    except Dropped := True end;
  finally LeaveCriticalSection(Guard) end;
end;

procedure DoLifeStage(Client: Pointer; Id: Integer; const Stage: String);
var C: TConnection; R: TRequest;
begin
  if not Enabled or (Id <= 0) then Exit;
  EnterCriticalSection(Guard);
  try if Connections.TryGetValue(Client, C) then begin
    RequestEvent(C, Id, Stage, NowStamp);
    if (Stage = 'delivered') and C.Requests.TryGetValue(Id, R) then begin
      R.Delivered := True; C.Requests.AddOrSetValue(Id, R);
    end;
  end
  finally LeaveCriticalSection(Guard) end;
end;

procedure DoLifeArmVisible(Client: Pointer; const Method: String);
var C: TConnection;
begin
  if not Enabled then Exit;
  EnterCriticalSection(Guard);
  try if Connections.TryGetValue(Client, C) then begin C.ArmMethod := Method; C.ArmId := 0; C.ArmCount := 0 end
  finally LeaveCriticalSection(Guard) end;
end;

procedure DoLifeVisible(Client: Pointer; const Method: String);
var C: TConnection; R: TRequest; Id: Integer;
begin
  if not Enabled then Exit;
  EnterCriticalSection(Guard);
  try
    if not Connections.TryGetValue(Client, C) then Exit;
    Id := C.ArmId;
    if (C.ArmMethod = Method) and (C.ArmCount = 1) and C.Requests.TryGetValue(Id, R) and
       R.Delivered and not R.Reused and not R.Visible then begin
      Emit(C, 'visible', NowStamp, Id, R); R.Visible := True; C.Requests.AddOrSetValue(Id, R);
    end else Emit(C, 'visible_unknown', NowStamp, 0, Default(TRequest));
    C.ArmMethod := ''; C.ArmCount := 0; C.ArmId := 0;
  finally LeaveCriticalSection(Guard) end;
end;

procedure DoLifeDiagnosticVisible(Client: Pointer; const Uri: String; Version: Integer);
var C: TConnection; Received: Integer; Key: String;
begin
  if not Enabled then Exit;
  EnterCriticalSection(Guard);
  try if Connections.TryGetValue(Client, C) then begin
    Key := LifeUriKey(Uri);
    if (Key <> '') and C.Diagnostics.TryGetValue(Key, Received) and (Received >= 0) and (Received = Version) then begin
      Emit(C, 'diagnostic_visible', NowStamp, 0, Default(TRequest), Uri, Received);
      C.Diagnostics.Remove(Key);
    end else Emit(C, 'diagnostic_visible_unknown', NowStamp, 0, Default(TRequest), Uri);
  end
  finally LeaveCriticalSection(Guard) end;
end;

procedure Notification(C: TConnection; const Method: String; Params: TJSONData;
  const Stage: String; Stamp: Int64);
var U, V: TJSONData; Uri, Key: String; Version: Integer;
begin
  if not (Params is TJSONObject) then Exit;
  U := TJSONObject(Params).Find('uri'); V := TJSONObject(Params).Find('version');
  Uri := ''; Version := -1;
  if (U <> nil) and (U.JSONType = jtString) then Uri := U.AsString;
  if (V <> nil) and (V.JSONType = jtNumber) then Version := V.AsInteger;
  if Method = 'textDocument/didChange' then begin
    U := TJSONObject(Params).Find('textDocument');
    if U is TJSONObject then begin
      V := TJSONObject(U).Find('version'); U := TJSONObject(U).Find('uri');
      if (U <> nil) and (U.JSONType = jtString) then Uri := U.AsString;
      if (V <> nil) and (V.JSONType = jtNumber) then Version := V.AsInteger;
    end;
  end;
  Key := LifeUriKey(Uri);
  if (Stage = 'diagnostic_dispatched') and (Key <> '') then C.Diagnostics.AddOrSetValue(Key, Version);
  Emit(C, Stage, Stamp, 0, Default(TRequest), Uri, Version);
end;

procedure DoLifeWrite(Client: Pointer; Id: Integer; const Data: TBytes);
var C: TConnection; P: Integer; S: RawByteString; J, M, Params: TJSONData;
begin
  if not Enabled then Exit;
  EnterCriticalSection(Guard);
  try
    if not Connections.TryGetValue(Client, C) then Exit;
    if Id > 0 then begin RequestEvent(C, Id, 'written', NowStamp); Exit end;
    // Only inspect small notifications. Never infer an edit from a substring.
    if Length(Data) = 0 then Exit;
    if Length(Data) > 1024 * 1024 then begin Emit(C, 'trace_gap', NowStamp, 0, Default(TRequest)); Exit end;
    SetString(S, PAnsiChar(@Data[0]), Length(Data)); P := Pos(#13#10#13#10, S);
    if P = 0 then Exit;
    J := nil;
    try
      try J := GetJSON(Copy(S, P + 4, MaxInt), True) except
        Emit(C, 'trace_gap', NowStamp, 0, Default(TRequest)); Exit
      end;
      if not (J is TJSONObject) then Exit;
      M := TJSONObject(J).Find('method'); Params := TJSONObject(J).Find('params');
      if (M <> nil) and (M.AsString = 'textDocument/didChange') then
        Notification(C, M.AsString, Params, 'edit_written', NowStamp);
    finally J.Free end;
  finally LeaveCriticalSection(Guard) end;
end;

procedure DoLifeNotification(Client: Pointer; const Method: String; Params: TObject; const Stage: String);
var C: TConnection;
begin
  if not Enabled or (Method <> 'textDocument/publishDiagnostics') then Exit;
  EnterCriticalSection(Guard);
  try
    if Connections.TryGetValue(Client, C) and (Params is TJSONData) then
      Notification(C, Method, TJSONData(Params), Stage, NowStamp);
  finally LeaveCriticalSection(Guard) end;
end;

// Most replies put id before result. Read only the envelope in this common
// case, avoiding a second JSON tree for potentially large semantic replies.
function FastReplyId(const Body: TBytes; out Id: Integer): Boolean;
var P, A, N, E: Integer; Key: RawByteString;
  procedure Space;
  begin while (P < Length(Body)) and (Body[P] <= 32) do Inc(P) end;
begin
  Result := False; Id := 0; P := 0; Space;
  if (P >= Length(Body)) or (Body[P] <> Ord('{')) then Exit;
  Inc(P);
  while P < Length(Body) do begin
    Space; if (P >= Length(Body)) or (Body[P] <> Ord('"')) then Exit;
    Inc(P); A := P;
    while (P < Length(Body)) and (Body[P] <> Ord('"')) do begin
      if Body[P] = 92 then Exit;
      Inc(P);
    end;
    if P >= Length(Body) then Exit;
    SetString(Key, PAnsiChar(@Body[A]), P-A); Inc(P); Space;
    if (P >= Length(Body)) or (Body[P] <> Ord(':')) then Exit;
    Inc(P); Space;
    if (Key = 'result') or (Key = 'error') then Exit(Id > 0);
    if Key = 'method' then Exit;
    if Key = 'id' then begin
      A := P;
      while (P < Length(Body)) and (Body[P] >= Ord('0')) and (Body[P] <= Ord('9')) do Inc(P);
      if P = A then Exit;
      SetString(Key, PAnsiChar(@Body[A]), P-A); Id := StrToIntDef(String(Key), 0);
    end else begin
      // Only skip scalar strings here. Unusual envelopes use the bounded parser.
      if (P >= Length(Body)) or (Body[P] <> Ord('"')) then Exit;
      Inc(P);
      while (P < Length(Body)) and (Body[P] <> Ord('"')) do begin
        if Body[P] = 92 then Inc(P);
        Inc(P);
      end;
      if P >= Length(Body) then Exit;
      Inc(P);
    end;
    Space; if (P >= Length(Body)) or (Body[P] <> Ord(',')) then Exit;
    Inc(P);
  end;
end;

procedure CompleteFrame(C: TConnection; Stamp: Int64);
var J, Id, M, Params: TJSONData; S: RawByteString; ReplyId: Integer;
begin
  if Length(C.Body) = 0 then Exit;
  if FastReplyId(C.Body, ReplyId) then begin
    RequestEvent(C, ReplyId, 'first', C.First); RequestEvent(C, ReplyId, 'last', Stamp); Exit;
  end;
  if Length(C.Body) > 65536 then begin Emit(C, 'trace_gap', Stamp, 0, Default(TRequest)); Exit end;
  J := nil;
  try
    SetString(S, PAnsiChar(@C.Body[0]), Length(C.Body));
    try J := GetJSON(S, True) except Emit(C, 'trace_gap', Stamp, 0, Default(TRequest)); Exit end;
    if not (J is TJSONObject) then Exit;
    Id := TJSONObject(J).Find('id'); M := TJSONObject(J).Find('method');
    if (Id <> nil) and (Id.JSONType = jtNumber) and (M = nil) then begin
      RequestEvent(C, Id.AsInteger, 'first', C.First);
      RequestEvent(C, Id.AsInteger, 'last', Stamp);
    end else if (M <> nil) and (M.AsString = 'textDocument/publishDiagnostics') then begin
      Params := TJSONObject(J).Find('params');
      Notification(C, M.AsString, Params, 'diagnostic_arrived', Stamp);
    end;
  finally J.Free end;
end;

procedure DoLifeRead(Client: Pointer; Data: Pointer; Count: Integer; Stamp: Int64);
var C: TConnection; P, N, H: Integer; B: PByte; Line: String;
begin
  if not Enabled or (Count <= 0) then Exit;
  EnterCriticalSection(Guard);
  try
    if not Connections.TryGetValue(Client, C) or C.Broken then Exit;
    B := Data; P := 0;
    while P < Count do begin
      if C.Need = 0 then begin
        C.Header := C.Header + AnsiChar(B[P]); Inc(P);
        if Length(C.Header) > 8192 then begin C.Broken := True; Emit(C, 'trace_gap', Stamp, 0, Default(TRequest)); Exit end;
        if Copy(C.Header, Length(C.Header)-3, 4) <> #13#10#13#10 then Continue;
        H := Pos('Content-Length:', C.Header);
        if H = 0 then begin C.Broken := True; Emit(C, 'trace_gap', Stamp, 0, Default(TRequest)); Exit end;
        Line := Copy(C.Header, H + 15, MaxInt); H := Pos(#13#10, Line);
        if H > 0 then SetLength(Line, H-1);
        C.Need := StrToIntDef(Trim(Line), -1);
        if (C.Need <= 0) or (C.Need > 16 * 1024 * 1024) then begin
          C.Broken := True; Emit(C, 'trace_gap', Stamp, 0, Default(TRequest)); Exit;
        end;
        C.Header := ''; C.Have := 0; C.First := 0; SetLength(C.Body, C.Need);
      end else begin
        if C.First = 0 then C.First := Stamp;
        N := C.Need - C.Have; if N > Count-P then N := Count-P;
        Move(B[P], C.Body[C.Have], N); Inc(P, N); Inc(C.Have, N);
        if C.Have = C.Need then begin
          CompleteFrame(C, Stamp); C.Need := 0; SetLength(C.Body, 0);
        end;
      end;
    end;
  finally LeaveCriticalSection(Guard) end;
end;

// Probe failures must never escape into the client or its transport threads.
// A gap invalidates completeness for the entire trace.
procedure LifeOpen(Client: Pointer);
begin try DoLifeOpen(Client) except Dropped := True end end;

procedure EmitAttempt(C: TConnection; const Event: String; Completed: Boolean; Stamp: Int64 = 0; ThinkMs: Double = 0);
var J: TJSONObject; Key: String;
begin
  if Lines.Count >= 500000 then begin Dropped := True; Exit end;
  J := TJSONObject.Create;
  try
    if Stamp = 0 then Stamp := NowStamp;
    J.Add('event', Event); J.Add('run', RunIdentity); J.Add('connection', C.Number); J.Add('stamp', Stamp);
    J.Add('attempt', C.Attempt); J.Add('scenario', C.AttemptScenario); J.Add('arm', C.AttemptArm);
    J.Add('pair', C.AttemptPair); J.Add('warmup', C.AttemptWarmup); J.Add('base_version', C.AttemptBase);
    J.Add('uri', C.AttemptUri); Key := LifeUriKey(C.AttemptUri); if Key <> '' then J.Add('uri_key', Key);
    if C.AttemptVersion >= 0 then J.Add('version', C.AttemptVersion);
    if Event = 'attempt_end' then J.Add('completed', Completed);
    if Event = 'attempt_measure' then J.Add('think_ms', ThinkMs);
    Lines.Add(J.AsJSON);
  finally J.Free end;
end;

function LifeAttemptBegin(Client: Pointer; const Scenario, Arm, Uri: String; Pair, BaseVersion: Integer; Warmup: Boolean): Int64;
var C: TConnection;
begin
  Result := 0; if not Enabled then Exit;
  EnterCriticalSection(Guard);
  try
    try
      if not Connections.TryGetValue(Client, C) then Exit;
      if C.Attempt <> 0 then begin Dropped := True; Exit end;
      Inc(NextAttempt); C.Attempt := NextAttempt; C.AttemptVersion := -1;
      C.AttemptScenario := Scenario; C.AttemptArm := Arm; C.AttemptUri := Uri;
      C.AttemptPair := Pair; C.AttemptBase := BaseVersion; C.AttemptWarmup := Warmup;
      EmitAttempt(C, 'attempt_begin', False); Result := C.Attempt;
    except Dropped := True end;
  finally LeaveCriticalSection(Guard) end;
end;

procedure LifeAttemptVersion(Client: Pointer; Version: Integer);
var C: TConnection;
begin
  if not Enabled then Exit;
  EnterCriticalSection(Guard);
  try
    try
      if not Connections.TryGetValue(Client, C) or (C.Attempt = 0) then Exit;
      if C.AttemptVersion >= 0 then begin Dropped := True; Exit end;
      C.AttemptVersion := Version; EmitAttempt(C, 'attempt_version', False);
    except Dropped := True end;
  finally LeaveCriticalSection(Guard) end;
end;

procedure LifeAttemptInput(Client: Pointer; Stamp: Int64);
var C: TConnection;
begin
  if not Enabled then Exit;
  EnterCriticalSection(Guard);
  try
    try
      if Connections.TryGetValue(Client, C) and (C.Attempt <> 0) then
        EmitAttempt(C, 'attempt_input', False, Stamp);
    except Dropped := True end;
  finally LeaveCriticalSection(Guard) end;
end;

procedure LifeAttemptMeasure(Client: Pointer; Stamp: Int64; ThinkMs: Double);
var C: TConnection;
begin
  if not Enabled then Exit;
  EnterCriticalSection(Guard);
  try
    try
      if Connections.TryGetValue(Client, C) and (C.Attempt <> 0) then
        EmitAttempt(C, 'attempt_measure', False, Stamp, ThinkMs);
    except Dropped := True end;
  finally LeaveCriticalSection(Guard) end;
end;

procedure LifeAttemptEnd(Client: Pointer; Token: Int64; Completed: Boolean);
var C: TConnection;
begin
  if not Enabled or (Token = 0) then Exit;
  EnterCriticalSection(Guard);
  try
    try
      if not Connections.TryGetValue(Client, C) then Exit;
      if C.Attempt <> Token then begin Dropped := True; Exit end;
      EmitAttempt(C, 'attempt_end', Completed); C.Attempt := 0;
    except Dropped := True end;
  finally LeaveCriticalSection(Guard) end;
end;
procedure LifeBindLane(Client, Lane: Pointer; Id: Integer);
var C: TConnection; R: TRequest;
begin
  if not Enabled or (Id <= 0) then Exit;
  EnterCriticalSection(Guard);
  try
    try
      if Connections.TryGetValue(Client, C) and C.Requests.TryGetValue(Id, R) and not R.Reused then begin
        R.Lane := Lane; C.Requests.AddOrSetValue(Id, R);
      end;
    except Dropped := True end;
  finally LeaveCriticalSection(Guard) end;
end;
procedure LifeLaneStage(Lane: Pointer; Id: Integer; const Stage: String);
var C: TConnection; R: TRequest;
begin
  if not Enabled or (Lane = nil) then Exit;
  EnterCriticalSection(Guard);
  try
    try
      for C in Connections.Values do
        if C.Requests.TryGetValue(Id, R) and (R.Lane = Lane) and not R.Reused then begin
          Emit(C, Stage, NowStamp, Id, R); Exit;
        end;
    except Dropped := True end;
  finally LeaveCriticalSection(Guard) end;
end;
procedure LifeClose(Client: Pointer);
begin try DoLifeClose(Client) except Dropped := True end end;
procedure LifeQueue(Client: Pointer; Id: Integer; const Method: String; Graph: Boolean);
begin try DoLifeQueue(Client, Id, Method, Graph) except Dropped := True end end;
procedure LifeWrite(Client: Pointer; Id: Integer; const Data: TBytes);
begin try DoLifeWrite(Client, Id, Data) except Dropped := True end end;
procedure LifeRead(Client: Pointer; Data: Pointer; Count: Integer; Stamp: Int64);
begin try DoLifeRead(Client, Data, Count, Stamp) except Dropped := True end end;
procedure LifeStage(Client: Pointer; Id: Integer; const Stage: String);
begin try DoLifeStage(Client, Id, Stage) except Dropped := True end end;
procedure LifeNotification(Client: Pointer; const Method: String; Params: TObject; const Stage: String);
begin try DoLifeNotification(Client, Method, Params, Stage) except Dropped := True end end;
procedure LifeArmVisible(Client: Pointer; const Method: String);
begin try DoLifeArmVisible(Client, Method) except Dropped := True end end;
procedure LifeVisible(Client: Pointer; const Method: String);
begin try DoLifeVisible(Client, Method) except Dropped := True end end;
procedure LifeDiagnosticVisible(Client: Pointer; const Uri: String; Version: Integer);
begin try DoLifeDiagnosticVisible(Client, Uri, Version) except Dropped := True end end;
procedure LifeArmDiagnostic(Client: Pointer; const Uri, Marker: String);
var C: TConnection;
begin
  if not Enabled then Exit;
  EnterCriticalSection(Guard);
  try
    try if Connections.TryGetValue(Client, C) then begin C.DiagnosticUri := LifeUriKey(Uri); C.DiagnosticMarker := Marker end
    except Dropped := True end;
  finally LeaveCriticalSection(Guard) end;
end;
function DiagnosticKey(SL, SC, EL, EC: Integer; const Message: String): String;
begin
  Result := IntToStr(SL) + ',' + IntToStr(SC) + ',' + IntToStr(EL) + ',' +
    IntToStr(EC) + ':' + Message;
end;

procedure LifeAccepted(Client: Pointer; const Uri: String; Params: TObject);
var C: TConnection; A: TAccepted; J, V, Item: TJSONData; Key, Sig: String;
  I: Integer;
  function Number(const Path: String): Integer;
  var N: TJSONData;
  begin
    N := Item.FindPath(Path);
    if (N = nil) or (N.JSONType <> jtNumber) then Exit(0);
    Result := N.AsInteger + 1;
  end;
begin
  if not Enabled or not (Params is TJSONObject) then Exit;
  EnterCriticalSection(Guard);
  try
    try
      if not Connections.TryGetValue(Client, C) then Exit;
      Key := LifeUriKey(Uri); if Key = '' then Exit;
      C.Accepted.Remove(Key);
      V := TJSONObject(Params).Find('version');
      if (V = nil) or (V.JSONType <> jtNumber) then Exit;
      A := TAccepted.Create; A.Version := V.AsInteger;
      C.Accepted.Add(Key, A);
      J := TJSONObject(Params).Find('diagnostics');
      if J is TJSONArray then
        for I := 0 to TJSONArray(J).Count - 1 do begin
          Item := TJSONArray(J).Items[I];
          V := Item.FindPath('message');
          if (V = nil) or (V.JSONType <> jtString) then Continue;
          Sig := DiagnosticKey(Number('range.start.line'), Number('range.start.character'),
            Number('range.end.line'), Number('range.end.character'), V.AsString);
          A.Items.AddOrSetValue(Sig, True);
        end;
      Emit(C, 'diagnostic_accepted', NowStamp, 0, Default(TRequest), Uri, A.Version);
    except Dropped := True end;
  finally LeaveCriticalSection(Guard) end;
end;

procedure LifeDiagnosticPaint(Client: Pointer; const Uri, Message: String; Version, SL, SC, EL, EC: Integer);
var C: TConnection; A: TAccepted; Key, Sig: String;
begin
  if not Enabled then Exit;
  EnterCriticalSection(Guard);
  try
    try if Connections.TryGetValue(Client, C) then begin
      Key := LifeUriKey(Uri);
      Sig := DiagnosticKey(SL, SC, EL, EC, Message);
      if (Key <> '') and C.Accepted.TryGetValue(Key, A) and (A.Version = Version) and
         (C.DiagnosticUri = Key) and (C.DiagnosticMarker <> '') and
         (Pos(C.DiagnosticMarker, Message) > 0) and A.Items.ContainsKey(Sig) then begin
        A.Items.Remove(Sig);
        Emit(C, 'diagnostic_visible', NowStamp, 0, Default(TRequest), Uri, A.Version);
      end;
    end
    except Dropped := True end;
  finally LeaveCriticalSection(Guard) end;
end;

var Path: String; C: TConnection;
procedure LifeFlush;
var H: THandle; Stream: THandleStream; C: TConnection;
begin
  if not Enabled then Exit;
  EnterCriticalSection(Guard);
  try
    if Flushed then Exit;
    H := CreateFileW(PWideChar(UTF8Decode(Path)), GENERIC_WRITE, FILE_SHARE_READ, nil, CREATE_NEW,
      FILE_ATTRIBUTE_NORMAL, 0);
    if H = INVALID_HANDLE_VALUE then begin Dropped := True; Exit end;
    try
      // The capture ends here even if the editor still owns its connections.
      for C in Connections.Values do Emit(C, 'trace_end', NowStamp, 0, Default(TRequest));
      if Dropped then Lines.Add('{"event":"trace_gap"}');
      Stream := THandleStream.Create(H);
      try Lines.SaveToStream(Stream) finally Stream.Free end;
      Flushed := True;
    finally CloseHandle(H) end;
  finally LeaveCriticalSection(Guard) end;
end;

initialization
  Path := SysUtils.GetEnvironmentVariable('LAPIS_LIFECYCLE_TRACE'); Enabled := Path <> '';
  RunIdentity := SysUtils.GetEnvironmentVariable('LAPIS_ISO_RUN');
  if Enabled then begin
    InitializeCriticalSection(Guard); Connections := TDictionary<Pointer, TConnection>.Create;
    Lines := TStringList.Create; QueryPerformanceFrequency(Frequency);
  end;
finalization
  if Enabled then begin
    LifeFlush;
    Lines.Free;
    for C in Connections.Values do C.Free;
    Connections.Free; DeleteCriticalSection(Guard);
  end;
end.
