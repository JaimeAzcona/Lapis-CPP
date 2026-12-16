// SPDX-License-Identifier: GPL-2.0-or-later
// Framing is over bytes, never lines of decoded process output.
unit DapProtocol;
{$mode delphi}{$H+}
interface
uses SysUtils, Classes, fpjson;

const
  DebugpyVersion = '1.8.22';
  DebugpyContract = 'lapis-stdio-v1';
  DapHeaderLimit = 8192;
  DapBodyLimit = 8 * 1024 * 1024;
  DapStartupMS = 10000;
  DapRequestMS = 5000;
  DapCloseMS = 2000;
type
  EDapError = class(Exception);
  TDapState = (dsStarting, dsConfiguring, dsRunning, dsStopped, dsClosing, dsEnded);
  TDapFramer = class
  private
    FBytes: String;
    FLength: Integer;
  public
    procedure Feed(const Bytes: String);
    function Pop: TJSONObject;
    procedure EndOfStream;
  end;
  TDapRequestKind = (drRequired, drInspection, drPause);
  TDapPending = record
    Kind: TDapRequestKind;
    Id, Epoch: Integer;
    Command, Tag: String;
    Deadline: QWord;
  end;
  TDapTimeoutEvent = procedure(const Pending: TDapPending) of object;
  TDapSession = class
  private
    FNext, FEpoch: Integer;
    FDeadline: QWord;
    FPending: array of TDapPending;
    FState: TDapState;
    function Next: Integer;
    procedure RemovePending(Index: Integer);
  public
    constructor Create(NowMS: QWord);
    // Takes ownership of Args. Epochs invalidate frame and variable references.
    function Request(const Command: String; Args: TJSONObject; NowMS: QWord;
      const Tag: String = ''; Kind: TDapRequestKind = drRequired): String;
    function Reject(Message: TJSONObject): String;
    function Resolve(Message: TJSONObject; out Pending: TDapPending): Boolean;
    procedure Transition(State: TDapState; NowMS: QWord);
    procedure CheckDeadline(NowMS: QWord; OnTimeout: TDapTimeoutEvent = nil);
    procedure Discard(Kind: TDapRequestKind);
    procedure Invalidate;
    property State: TDapState read FState;
    property Epoch: Integer read FEpoch;
  end;
function DapFrame(const JSON: String): String;
function DapObject(Value: TJSONData): TJSONObject;
function DapArray(Value: TJSONData): TJSONArray;
function DapId(Obj: TJSONObject; const Name: String): Integer;
procedure CheckDebugpy(const Version, Contract, Build: String);

implementation
uses StrUtils, jsonparser, jsonscanner;

procedure CheckDebugpy(const Version, Contract, Build: String);
begin
  if (Version <> DebugpyVersion) or (Contract <> DebugpyContract) or
     ((Build <> 'native') and (Build <> 'universal')) then
    raise EDapError.Create('Incompatible Python debugger. Restore the verified debugpy ' +
      DebugpyVersion + ' kit. A version change requires new isolation tests.');
end;

function DapObject(Value: TJSONData): TJSONObject;
begin
  if not (Value is TJSONObject) then raise EDapError.Create('Expected DAP object.');
  Result := TJSONObject(Value);
end;

function DapArray(Value: TJSONData): TJSONArray;
begin
  if not (Value is TJSONArray) then raise EDapError.Create('Expected DAP array.');
  Result := TJSONArray(Value);
end;

function DapId(Obj: TJSONObject; const Name: String): Integer;
var V: TJSONData;
begin
  V := Obj.Find(Name);
  if (V = nil) or (V.JSONType <> jtNumber) or not TryStrToInt(V.AsJSON, Result) or
    (Result <= 0) then raise EDapError.Create('Invalid DAP ' + Name);
end;

function DapFrame(const JSON: String): String;
begin
  if (Length(JSON) = 0) or (Length(JSON) > DapBodyLimit) then
    raise EDapError.Create('Invalid DAP message size.');
  Result := 'Content-Length: ' + IntToStr(Length(JSON)) + #13#10#13#10 + JSON;
end;

procedure TDapFramer.Feed(const Bytes: String);
begin
  if Length(FBytes) + Length(Bytes) > DapBodyLimit + DapHeaderLimit + 65536 then
    raise EDapError.Create('DAP buffer limit exceeded.');
  FBytes := FBytes + Bytes;
end;

procedure TDapFramer.EndOfStream;
begin
  if (FBytes <> '') or (FLength <> 0) then raise EDapError.Create('Incomplete DAP frame at EOF.');
end;

function ParseBody(const S: String): TJSONObject;
var Parser: TJSONParser; Data: TJSONData; Kind: String; C: Char;
  Depth: Integer; Quoted, Escaped: Boolean;
begin
  if UTF8Encode(UTF8Decode(S)) <> S then raise EDapError.Create('Invalid UTF-8 in DAP body.');
  // Limit recursion before the recursive JSON parser sees the input.
  Depth := 0; Quoted := False; Escaped := False;
  for C in S do begin
    if Escaped then Escaped := False
    else if Quoted and (C = '\') then Escaped := True
    else if C = '"' then Quoted := not Quoted
    else if not Quoted then begin
      if C in ['[','{'] then Inc(Depth);
      if C in [']','}'] then Dec(Depth);
      if Depth > 96 then raise EDapError.Create('DAP JSON nesting limit exceeded.');
    end;
  end;
  Parser := TJSONParser.Create(S, [joUTF8, joStrict]);
  try
    try Data := Parser.Parse except raise EDapError.Create('Malformed DAP JSON.') end;
  finally Parser.Free end;
  try
    Result := DapObject(Data);
    DapId(Result, 'seq');
    Kind := Result.Get('type', '');
    if Kind = 'event' then begin
      if Result.Get('event','') = '' then raise EDapError.Create('Missing DAP event.');
    end else if (Kind = 'request') or (Kind = 'response') then begin
      if Result.Get('command','') = '' then raise EDapError.Create('Missing DAP command.');
      if Kind = 'response' then begin
        DapId(Result, 'request_seq');
        if not (Result.Find('success') is TJSONBoolean) then raise EDapError.Create('Missing DAP result.');
      end;
    end else raise EDapError.Create('Unsupported DAP message.');
  except Data.Free; raise end;
end;

function TDapFramer.Pop: TJSONObject;
var I: Integer; S: String; C: Char;
begin
  Result := nil;
  if FLength = 0 then begin
    I := Pos(#13#10#13#10, FBytes);
    if (I > DapHeaderLimit) or ((I = 0) and (Length(FBytes) > DapHeaderLimit)) then
      raise EDapError.Create('DAP header too large.');
    if I = 0 then Exit;
    S := Copy(FBytes, 1, I - 1);
    if not StartsText('Content-Length:', S) then raise EDapError.Create('Missing DAP Content-Length.');
    Delete(S, 1, 15);
    while (S <> '') and (S[1] = ' ') do Delete(S,1,1);
    for C in S do if not (C in ['0'..'9']) then raise EDapError.Create('Malformed DAP header.');
    if not TryStrToInt(S, FLength) or (FLength <= 0) or (FLength > DapBodyLimit) then
      raise EDapError.Create('Invalid DAP Content-Length.');
    Delete(FBytes, 1, I + 3);
  end;
  if Length(FBytes) < FLength then Exit;
  S := Copy(FBytes, 1, FLength);
  Delete(FBytes, 1, FLength);
  FLength := 0;
  Result := ParseBody(S);
end;

constructor TDapSession.Create(NowMS: QWord);
begin
  inherited Create;
  FDeadline := NowMS + DapStartupMS;
  FState := dsStarting;
end;

function TDapSession.Next: Integer;
begin
  if FNext = High(Integer) then raise EDapError.Create('DAP sequence exhausted.');
  Inc(FNext);
  Result := FNext;
end;

function TDapSession.Request(const Command: String; Args: TJSONObject; NowMS: QWord;
  const Tag: String; Kind: TDapRequestKind): String;
var O: TJSONObject; P: TDapPending;
begin
  O := TJSONObject.Create;
  try
    if Assigned(Args) then O.Add('arguments', Args);
    if (FState = dsEnded) or ((FState = dsClosing) and (Command <> 'disconnect')) or
       (Length(FPending) >= 256) then raise EDapError.Create('DAP request unavailable.');
    P.Kind := Kind;
    P.Id := Next; P.Command := Command; P.Tag := Tag; P.Epoch := FEpoch;
    P.Deadline := NowMS + DapRequestMS;
    if (Command = 'attach') or (Command = 'initialize') then P.Deadline := FDeadline;
    O.Add('seq', P.Id); O.Add('type','request'); O.Add('command', Command);
    Result := DapFrame(O.AsJSON);
    SetLength(FPending, Length(FPending)+1);
    FPending[High(FPending)] := P;
  finally O.Free end;
end;

function TDapSession.Reject(Message: TJSONObject): String;
var O: TJSONObject;
begin
  O := TJSONObject.Create(['seq', Next, 'type','response', 'success',False,
    'request_seq', DapId(Message,'seq'), 'command', Message.Get('command',''),
    'message','Reverse requests are disabled.']);
  try Result := DapFrame(O.AsJSON) finally O.Free end;
end;

function TDapSession.Resolve(Message: TJSONObject; out Pending: TDapPending): Boolean;
var I, Id: Integer;
begin
  Id := DapId(Message,'request_seq');
  for I := 0 to High(FPending) do
    if FPending[I].Id = Id then begin
      Pending := FPending[I];
      if Message.Get('command','') <> Pending.Command then raise EDapError.Create('Mismatched DAP response.');
      RemovePending(I);
      Exit(True);
    end;
  Result := False;
end;

procedure TDapSession.RemovePending(Index: Integer);
begin
  FPending[Index] := FPending[High(FPending)];
  SetLength(FPending,Length(FPending)-1);
end;

procedure TDapSession.Discard(Kind: TDapRequestKind);
var I: Integer;
begin
  for I := High(FPending) downto 0 do
    if FPending[I].Kind=Kind then RemovePending(I);
end;

procedure TDapSession.Invalidate;
begin Inc(FEpoch) end;

procedure TDapSession.Transition(State: TDapState; NowMS: QWord);
begin
  if (FState = dsEnded) or ((FState = dsClosing) and (State <> dsEnded)) then Exit;
  if State in [dsRunning,dsStopped,dsClosing,dsEnded] then Invalidate;
  if State in [dsClosing,dsEnded] then FPending := nil;
  FState := State;
  if State = dsClosing then FDeadline := NowMS + DapCloseMS;
end;

procedure TDapSession.CheckDeadline(NowMS: QWord; OnTimeout: TDapTimeoutEvent);
var P: TDapPending; I: Integer;
begin
  if (FState in [dsStarting,dsConfiguring,dsClosing]) and (NowMS >= FDeadline) then
    raise EDapError.Create('Python debugger timed out.');
  I := 0;
  while I<Length(FPending) do begin
    P := FPending[I];
    if NowMS<P.Deadline then begin Inc(I); Continue end;
    if P.Kind=drRequired then raise EDapError.Create('DAP timeout: '+P.Command);
    RemovePending(I);
    if Assigned(OnTimeout) then OnTimeout(P);
  end;
end;
end.
