// SPDX-License-Identifier: GPL-2.0-or-later
// M8.3a: deterministic tests of the shared language-server transport and the
// graph request broker, against a peer process (IsolationPeer.pas). Timing is
// measured by IsolationBench.lpr, not here.
program IsolationTests;

{$mode delphi}{$H+}{$codepage utf8}

uses Interfaces, Windows, SysUtils, Classes, SyncObjs, Generics.Collections, Forms, fpjson, jsonparser, FpcJsonAccess,
  LspFrames, LspOutbox, LspClient, LspDocuments, LspSession, LspCapabilities, LspLifecycle, LspManager, SpiderBroker, IsolationPeer, TransportTestBroker;

const MiB = 1024 * 1024;

var
  Checks: Integer;
  LogDir: String;

procedure Check(Ok: Boolean; const Msg: String);
begin
  if not Ok then raise Exception.Create('FAIL ' + Msg);
  Inc(Checks);
end;

function PrivateBytes: Int64;
type TCounters = record cb, Faults: DWORD; A: array[0..7] of PtrUInt; PrivateUse: PtrUInt end;
var C: TCounters; Get: function(P: THandle; out C: TCounters; cb: DWORD): BOOL; stdcall;
begin
  Pointer(@Get) := GetProcAddress(GetModuleHandle('kernel32.dll'), 'K32GetProcessMemoryInfo');
  C := Default(TCounters);
  C.cb := SizeOf(C);
  Get(GetCurrentProcess, C, SizeOf(C));
  Result := C.PrivateUse;
end;

function Handles: DWORD;
var F: function(P: THandle; out N: DWORD): BOOL; stdcall;
begin
  Pointer(@F) := GetProcAddress(GetModuleHandle('kernel32.dll'), 'GetProcessHandleCount');
  F(GetCurrentProcess, Result);
end;

{ Frames and scanning }

type
  TFrameNote = class(TLspFramer)
    Text: String;
    Bad: Integer;
    SkipOver: Integer;
    function Route(P: PAnsiChar; Have, Need: Integer): TFrameRoute; override;
    procedure Frame(var Body: String); override;
    procedure SideFrame(const Data: ILspText); override;
    procedure Note(const Kind: String; const Body: String);
    procedure Skipped(Size: Integer); override;
    procedure Malformed; override;
  end;

function TFrameNote.Route(P: PAnsiChar; Have, Need: Integer): TFrameRoute;
var E: TLspEnvelope;
begin
  if (SkipOver > 0) and (Need > SkipOver) then Exit(frSkip);
  if (ReadEnvelope(P, P + Have, E) = jsOk) and (E.HasMethod or E.HasAnswer and E.HasId) then begin
    if E.HasAnswer and (E.Id >= LspSideIds) then Exit(frSide);
    Exit(frMain);
  end;
  if Have = Need then Result := frMain else Result := frUnknown;
end;

procedure TFrameNote.Frame(var Body: String);
begin
  Note('main:', Body);
end;

procedure TFrameNote.SideFrame(const Data: ILspText);
var S: String;
begin
  SetString(S, Data.Data, Data.Size);
  Note('side:', S);
end;

procedure TFrameNote.Note(const Kind, Body: String);
begin
  Text := Text + Kind;
  if Length(Body) > 200 then Text := Text + IntToStr(Length(Body)) + '|' else Text := Text + Body + '|';
end;

procedure TFrameNote.Skipped(Size: Integer);
begin
  Text := Text + 'skip:' + IntToStr(Size) + '|';
end;

procedure TFrameNote.Malformed;
begin
  Inc(Bad);
end;

function Framed(const Body: String): String;
begin
  Result := 'Content-Length: ' + IntToStr(Length(Body)) + #13#10#13#10 + Body;
end;

function FeedAll(const Data: String; Piece: Integer; out Bad: Integer; SkipOver: Integer = 0): String;
var F: TFrameNote; At, N: Integer;
begin
  F := TFrameNote.Create;
  try
    F.SkipOver := SkipOver;
    At := 1;
    while At <= Length(Data) do begin
      N := Piece;
      if N > Length(Data) - At + 1 then N := Length(Data) - At + 1;
      F.Feed(@Data[At], N);
      Inc(At, N);
    end;
    Result := F.Text;
    Bad := F.Bad;
    Check(F.Held <= LspHeaderLimit + 1024, 'the framer holds nothing after complete frames');
  finally F.Free end;
end;

procedure TestFrames;
const
  Side = '{"jsonrpc":"2.0","id":1073741824,"result":["é中😀"]}';
  Main = '{"jsonrpc":"2.0","id":7,"result":{"a":"\u00e9\ud83d\ude00\\\""}}';
  Note = '{"jsonrpc":"2.0","method":"x","params":{"id":1073741824}}';
  Last = '{"result":{"id":1073741825},"id":8}';
var Data, Want, Long, Got: String; Piece, Bad, N: Integer; E: TLspEnvelope; P: PAnsiChar; Name: ShortString;
begin
  Data := Framed(Side) + 'content-length:' + IntToStr(Length(Main)) + #13#10'Content-Type: x'#13#10#13#10 + Main +
    Framed('') + Framed(Note) + Framed(Last);
  Want := 'side:' + Side + '|main:' + Main + '|main:|main:' + Note + '|main:' + Last + '|';
  for Piece in TArray<Integer>.Create(1, 2, 3, 5, 7, 31, 64, 4096) do
    Check((FeedAll(Data, Piece, Bad) = Want) and (Bad = 0), 'frames in pieces of ' + IntToStr(Piece));

  // An ID far behind other members, and one a server puts last after a large result.
  Long := '{"result":["' + StringOfChar('x', 40000) + '"],"id":1073741830}';
  Check(FeedAll(Framed(Long), 1000, Bad) = 'side:' + IntToStr(Length(Long)) + '|', 'owner found at the end of a body');
  Check(FeedAll(Framed(Long) + Framed(Main), 999, Bad, 30000) = 'skip:' + IntToStr(Length(Long)) + '|main:' + Main + '|',
    'a skipped body does not disturb the next');

  Check((FeedAll('Content-Length: abc'#13#10#13#10 + Framed(Main), 5, Bad) = 'main:' + Main + '|') and (Bad = 1),
    'an unreadable length is dropped alone');
  Check((FeedAll('Content-Length: -4'#13#10#13#10 + Framed(Main), 64, Bad) = 'main:' + Main + '|') and (Bad = 1), 'negative length');
  Check((FeedAll('Content-Length: 99999999999999999999'#13#10#13#10 + Framed(Main), 64, Bad) = 'main:' + Main + '|') and (Bad = 1),
    'length beyond 64 bits');
  Check((FeedAll('Content-Length: 4294967297'#13#10#13#10 + Framed(Main), 64, Bad) = 'main:' + Main + '|') and (Bad = 1),
    'length beyond 32 bits');
  Check((FeedAll('Content-Size: 5'#13#10#13#10'{"a":1}' + Framed(Main), 3, Bad) = 'main:' + Main + '|') and (Bad = 1),
    'unread body before the next header');
  Got := FeedAll(StringOfChar('z', 200000) + Framed(Main), 4096, Bad);
  Check((Got = 'main:' + Main + '|') and (Bad = 1), 'an endless header is dropped once');

  for N := 0 to Length(Main) - 2 do begin
    P := PAnsiChar(Main);
    Check(SkipJson(P, PAnsiChar(Main) + N) = jsShort, 'a cut value asks for more');
  end;
  P := PAnsiChar(Main);
  Check((SkipJson(P, PAnsiChar(Main) + Length(Main)) = jsOk) and (P = PAnsiChar(Main) + Length(Main)), 'whole value');
  for Data in TArray<String>.Create('[1,]', '{"a"}', '{,}', '[}', '{"a":1]', 'nul ', '[tru]', '{1:2}', '[1 2]', '?') do begin
    P := PAnsiChar(Data);
    Check(SkipJson(P, PAnsiChar(Data) + Length(Data)) = jsBad, 'refuse ' + Data);
  end;
  Data := StringOfChar('[', 512) + StringOfChar(']', 512);
  P := PAnsiChar(Data);
  Check(SkipJson(P, P + Length(Data)) = jsOk, 'depth 512');
  Check(JsonDepth(PAnsiChar(Data), PAnsiChar(Data) + Length(Data)) = 512, 'measured depth');
  Data := '[' + Data + ']';
  P := PAnsiChar(Data);
  Check(SkipJson(P, P + Length(Data)) = jsDeep, 'depth 513');
  Data := '{"id":"1073741824","result":1}';
  Check((ReadEnvelope(PAnsiChar(Data), PAnsiChar(Data) + Length(Data), E) = jsOk) and not E.HasId, 'a string ID is not ours');
  Data := '{"id":1073741824.0,"result":1}';
  Check((ReadEnvelope(PAnsiChar(Data), PAnsiChar(Data) + Length(Data), E) = jsOk) and not E.HasId, 'nor a fraction');
  Data := '{"id":0,"error":{}}';
  Check((ReadEnvelope(PAnsiChar(Data), PAnsiChar(Data) + Length(Data), E) = jsOk) and E.HasId and (E.Id = 0) and E.HasAnswer, 'ID zero');
  Data := '"a\"b" : 1';
  P := PAnsiChar(Data);
  Check((ReadName(P, P + Length(Data), Name) = jsOk) and (P^ = ' '), 'quoted name');
end;

procedure TestSlices;
var R: TGraphReply; I: Integer; Body: String;
  function Slice(const Text: String): Boolean;
  begin
    R.Free;
    R := TGraphReply.Create;
    Result := SliceReply(PAnsiChar(Text), Length(Text), R);
  end;
begin
  R := nil;
  try
    Check(Slice('{"jsonrpc":"2.0","id":1,"result":[ {"a" : [1,2.5e3,null,true]} , "é\u00e9😀" ,[] ]} ') and (Length(R.Items) = 3) and
      (R.Items[0] = '{"a" : [1,2.5e3,null,true]}') and (R.Items[1] = '"é\u00e9😀"') and (R.Items[2] = '[]') and (R.Skipped = 0),
      'items keep their exact text');
    Check(Slice('{"id":1,"result":null}') and (R.Seen = 0), 'null');
    Check(Slice('{"id":1,"result":[]}') and (R.Seen = 0), 'empty');
    Check(Slice('{"result":{"x":1},"id":1}') and (R.Seen = 1) and (R.Items[0] = '{"x":1}'), 'single object');
    Check(Slice('{"id":1,"error":{"code":1,"message":"no \u00e9"}}') and (R.Error = 'no é'), 'error text');
    Check(Slice('{"id":1,"error":{}}') and (R.Error <> ''), 'error without text');
    Check(Slice('{"id":1,"error":null,"result":[1]}') and (R.Error = '') and (R.Seen = 1), 'null error');
    Check(not Slice('{"id":1,"result":[1,2'), 'cut');
    Check(not Slice('{"id":1,"result":[1,]}'), 'invalid');
    Check(not Slice('{"id":1,"result":[1]} x'), 'text after the end');
    Check(not Slice('{"id":1}'), 'no result');
    Check(not Slice(''), 'nothing');
    Check(Slice('{"id":1,"result":[' + StringOfChar('[', 128) + StringOfChar(']', 128) + ']}'), 'depth 128');
    Check(not Slice('{"id":1,"result":[' + StringOfChar('[', 129) + StringOfChar(']', 129) + ']}'), 'depth 129');
    Body := '0';
    for I := 1 to 1200 do Body := Body + ',' + IntToStr(I);
    Check(Slice('{"id":1,"result":[' + Body + ']}') and (Length(R.Items) = 1000) and (R.Seen = 1201) and (R.Skipped = 201), 'item cap');
    Check(Slice('{"id":1,"result":["' + StringOfChar('a', 2 * MiB) + '",5]}') and (Length(R.Items) = 1) and (R.Items[0] = '5') and
      (R.Skipped = 1), 'a value over the byte cap is counted, never cut');
  finally R.Free end;
end;

type
  // Writes nothing, only keeps the order in which frames arrive.
  TTaker = class(TThread)
    Box: TLspOutbox;
    Ids: array[0..4999] of Integer;
    Count: Integer;
    procedure Execute; override;
  end;

procedure TTaker.Execute;
var D: TBytes; Id: Integer;
begin
  while (Box.PopItem(D, Id) = wrSignaled) and (Length(D) > 0) do begin
    Ids[Count] := Id;
    InterlockedIncrement(Count);
  end;
end;

procedure TestOutbox;
var O: TLspOutbox; D: TBytes; Id: Integer; I, Last, LastSide, Sent: Integer; T: TTaker; Ordered: Boolean;
  function Bytes(N: Integer): TBytes; begin Result := nil; SetLength(Result, N) end;
  function Arrived(N: Integer): Boolean;
  var Until_: QWord;
  begin
    Until_ := GetTickCount64 + 2000;
    while (T.Count < N) and (GetTickCount64 < Until_) do Sleep(1);
    Result := T.Count = N;
  end;
begin
  O := TLspOutbox.Create;
  try
    Check(O.PushSide(100, Bytes(10)), 'graph frame queued first');
    O.PushItem(Bytes(20), 1);
    O.PushItem(Bytes(30), 2);
    Check(O.Backlog = 50, 'editor backlog excludes graph frames');
    O.PopItem(D, Id); Check(Id = 1, 'editor frame first');
    O.PushItem(Bytes(5), 3);
    O.PopItem(D, Id); Check(Id = 2, 'editor order');
    O.PopItem(D, Id); Check(Id = 3, 'a new editor frame passes the graph frame');
    O.PopItem(D, Id); Check(Id = 100, 'graph frame last');
    Check(not O.Idle, 'still being written');
    Check(not O.PushSide(1, Bytes(LspSideFrame + 1)), 'graph frame limit');
    for I := 1 to 4 do Check(O.PushSide(I, Bytes(LspSideFrame)), 'graph queue');
    Check(not O.PushSide(5, Bytes(1)), 'graph queue limit');
    Check(O.Withdraw(2) and not O.Withdraw(2), 'withdraw once');
    Check(O.PushSide(5, Bytes(1)), 'withdrawing makes room');
    Check(O.SidePeak <= LspSideBacklog, 'graph peak');
    O.PushItem(nil);
    O.PopItem(D, Id);
    Check(Length(D) = 0, 'the stop marker passes graph frames');
  finally O.Free end;
  // With a writer that is waiting: nothing else wakes it.
  O := TLspOutbox.Create;
  T := TTaker.Create(True);
  try
    T.Box := O;
    T.Start;
    Sleep(20);
    Check(O.PushSide(1, Bytes(10)) and Arrived(1) and (T.Ids[0] = 1), 'a graph frame alone reaches a waiting writer');
    O.PushItem(Bytes(10), 2);
    Check(Arrived(2) and (T.Ids[1] = 2), 'an editor frame reaches a waiting writer');
    Check(O.PushSide(3, Bytes(10)), 'queued');
    // The writer may have taken it in the meantime; then there is nothing to withdraw.
    Sent := 2;
    if not O.Withdraw(3) then Inc(Sent);
    Sleep(40);
    Check(Arrived(Sent), 'a withdrawn graph frame is never written');
    Check(O.PushSide(4, Bytes(10)) and Arrived(Sent + 1) and (T.Ids[Sent] = 4), 'nor does it keep back the next one');
    Inc(Sent);
    // Lost wake-ups would leave frames behind.
    for I := 1 to 3000 do begin
      if I mod 3 = 0 then begin
        while not O.PushSide(100000 + I, Bytes(10)) do Sleep(1);
      end else O.PushItem(Bytes(10), 1000 + I);
      if I mod 50 = 0 then Sleep(Random(3));
      if I mod 500 = 0 then Check(Arrived(Sent + I), 'every frame arrives, also after a pause');
    end;
    Last := 0; LastSide := 0; Ordered := True;
    for I := Sent to T.Count - 1 do
      if T.Ids[I] >= 100000 then begin Ordered := Ordered and (T.Ids[I] > LastSide); LastSide := T.Ids[I] end
      else begin Ordered := Ordered and (T.Ids[I] > Last); Last := T.Ids[I] end;
    Check(Ordered, 'each queue keeps its order');
    O.PushItem(nil);
    T.WaitFor;
    Check(O.Backlog = 0, 'nothing is left');
  finally
    T.Free;
    O.Free;
  end;
end;

{ The client alone }

type
  TReplies = class
    Seen, Errors, Notes, Exits, Order: Integer;
    LastError, Trace: String;
    Bytes: Int64;
    procedure Reply(Value: TJSONValue; const Error: String);
    procedure Note(const Method: String; Params: TJSONValue);
    procedure Gone(Sender: TObject);
  end;

procedure TReplies.Reply(Value: TJSONValue; const Error: String);
begin
  Inc(Seen);
  if Error <> '' then begin Inc(Errors); LastError := Error end
  else if Value is TJSONString then Trace := Trace + Value.AsString + ';';
end;

procedure TReplies.Note(const Method: String; Params: TJSONValue);
var S: String;
begin
  Inc(Notes);
  S := TJSONObject(Params).GetPath('diagnostics[0].message').AsString;
  Inc(Bytes, Length(S));
  if StrToIntDef(Copy(S, 1, 6), -1) = Notes then Inc(Order);
end;

procedure TReplies.Gone(Sender: TObject);
begin
  Inc(Exits);
end;

procedure Pump(Ms: Integer = 1);
begin
  Application.ProcessMessages;
  CheckSynchronize(Ms);
end;

// Lets the inbox fill while this thread dispatches nothing.
procedure Hold(C: TLspClient; Bytes, Count: Integer);
var T: QWord;
begin
  T := GetTickCount64 + 20000;
  repeat Sleep(5) until (GetTickCount64 > T) or ((C.Load.InboxBytes >= Bytes) and (C.Load.InboxCount >= Count) and (C.Load.Waits > 0));
  Sleep(50);
end;

procedure TestClient;
var C: TLspClient; R: TReplies; Err: String; L: TLspLoad; T: QWord; I, Was: Integer; Big: String;
  procedure Open;
  begin
    C := TLspClient.Create;
    R := TReplies.Create;
    C.OnNotification := R.Note;
    C.OnExit := R.Gone;
    Check(C.Start(ParamStr(0), '--iso-peer', ExtractFilePath(ParamStr(0)), Err), 'start the peer ' + Err);
  end;
  procedure Close;
  begin
    C.Free;
    R.Free;
  end;
  procedure Await(Count: Integer; const What: String; Ms: Integer = 20000);
  var Until_: QWord;
  begin
    Until_ := GetTickCount64 + QWord(Ms);
    while (R.Seen < Count) and (GetTickCount64 < Until_) do Pump;
    Check(R.Seen = Count, What);
  end;
  function Obj(const S: String): TJSONObject; begin Result := GetJSON(S, True) as TJSONObject end;
begin
  Open;
  try
    // An editor reply over every limit ends in an error, and the next one works.
    C.Request('lapis/huge', Obj('{"bytes":' + IntToStr(LspFrameLimit + 1) + '}'), R.Reply);
    C.Request('lapis/sync', nil, R.Reply);
    Await(2, 'both requests end');
    L := C.Load;
    Check((R.Errors = 1) and (R.Trace = 'synced;') and (Pos('too large', R.LastError) > 0), 'oversized editor reply');
    Check((L.FramePeak <= MiB) and (L.Skipped = LspFrameLimit + 1), 'an oversized body is never stored');
    C.Request('lapis/deep', Obj('{"depth":511}'), R.Reply);
    Await(3, 'depth 512 passes');
    Check(R.Errors = 1, 'depth 512 is no error');
    C.Request('lapis/deep', Obj('{"depth":512}'), R.Reply);
    C.Request('lapis/deep', Obj('{"depth":3000000}'), R.Reply);
    Await(5, 'deep replies end');
    Check(R.Errors = 3, 'deep replies are errors');
    C.Request('lapis/invalid', nil, R.Reply);
    Await(6, 'an invalid reply ends');
    Check((R.Errors = 4) and (C.PendingCount = 0), 'an invalid reply is an error, and nothing stays pending');
    C.Notify('lapis/raw', Obj('{"text":"Content-Length: x\r\n\r\nrubbish"}'));
    C.Request('lapis/sync', nil, R.Reply);
    Await(7, 'resynchronize after a bad header');
    Check(R.Errors = 4, 'the message after a bad header survives');
    Was := R.Notes;
    Check(Was = 0, 'no notification yet');

    // 32 MiB of notifications while the UI thread does nothing.
    C.Notify('lapis/burst', Obj('{"count":512,"bytes":65536,"uri":"file:///c%3A/a.cpp"}'));
    Hold(C, LspInboxBytes - 65600, 0);
    L := C.Load;
    Check((L.InboxBytes > 6 * MiB) and (L.InboxPeak <= LspInboxBytes) and (L.Waits > 0), 'the inbox stops at its byte limit');
    C.Request('lapis/sync', nil, R.Reply);
    Await(8, 'the blocked server goes on');
    Check((R.Notes = 512) and (R.Order = 512) and (R.Bytes = 512 * (65536 + 6)), 'nothing lost or reordered under backpressure');
    R.Notes := 0; R.Order := 0;
    C.Notify('lapis/burst', Obj('{"count":3000,"bytes":1,"uri":"file:///c%3A/a.cpp"}'));
    Hold(C, 0, LspInboxCount);
    L := C.Load;
    Check(L.InboxMost = LspInboxCount, 'the inbox stops at its message limit');
    C.Request('lapis/sync', nil, R.Reply);
    Await(9, 'after the small burst');
    Check((R.Notes = 3000) and (R.Order = 3000), 'small burst in order');
    L := C.Load;
    Check((L.InboxBytes = 0) and (L.InboxCount = 0) and (L.OutBytes = 0), 'all queues drain');
    WriteLn(Format('inbox peak %d bytes, %d messages, %d waits, frame peak %d', [L.InboxPeak, L.InboxMost, L.Waits, L.FramePeak]));
    // Close while the reader waits for a UI thread that dispatches nothing.
    C.Notify('lapis/burst', Obj('{"count":512,"bytes":65536,"uri":"file:///c%3A/a.cpp"}'));
    Hold(C, LspInboxBytes - 65600, 0);
    Check(C.Load.InboxBytes > 4 * MiB, 'full inbox before closing');
    T := GetTickCount64;
    C.Stop(0);
    Check(GetTickCount64 - T < 1000, 'close with a full inbox');
  finally Close end;

  // A server that stops reading.
  Open;
  try
    Big := StringOfChar('b', 8 * MiB);
    C.Notify('lapis/deaf', Obj('{"ms":60000}'));
    for I := 1 to 2 do C.Notify('x', TJSONObject.Create(['text', Big]));
    Check(not C.Congested or (C.Load.OutBytes > LspBacklogSoft), 'soft limit');
    C.Notify('x', TJSONObject.Create(['text', Big]));
    Check(C.Congested, 'congested above the soft limit');
    T := GetTickCount64;
    C.Stop(0);
    Check(GetTickCount64 - T < 1000, 'close under a blocked writer');
  finally Close end;
  Open;
  try
    C.Notify('lapis/deaf', Obj('{"ms":60000}'));
    for I := 1 to 40 do C.Notify('x', TJSONObject.Create(['text', Big]));
    T := GetTickCount64 + 5000;
    while (R.Exits = 0) and (GetTickCount64 < T) do Pump;
    L := C.Load;
    Check((R.Exits = 1) and (L.OutPeak <= Int64(LspBacklogHard) + 9 * MiB), 'the hard limit ends the connection');
    WriteLn(Format('deaf server: outgoing peak %d bytes', [L.OutPeak]));
  finally Close end;
end;

{ Sessions and broker }

type
  TIsoSession = class(TLspSession)
  protected
    function FindServer: String; override;
    function Arguments: String; override;
  public
    class var Pauses: Boolean;
    function NeedsPauses: Boolean; override;
    class function LanguageId(const FileName: String): String; override;
    class function ServerName: String; override;
  end;

  // The test peer uses the real clangd admission policy without launching clangd.
  TPolicySession = class(TIsoSession)
    class function ServerName: String; override;
  end;

  // Stops the reader where it asks for room for a reply, and the decoder where it
  // gives that room back, so that a tick meets them inside whatever they hold then.
  TGateMeter = class(TInterfacedObject, IGraphMeter)
    Inner: IGraphMeter;
    Arrived, Resume: THandle;
    Stop: LongBool; // one worker, then it clears itself
    constructor Create(const Meter: IGraphMeter);
    destructor Destroy; override;
    procedure Halt;
    function Reserve(Size: Integer): Boolean;
    procedure Release(Size: Integer);
    function Stored: Int64;
    function Peak: Int64;
  end;

  TPolicyClockBroker = class(TGraphBroker)
    Skew: QWord;
    function Clock: QWord; override;
  end;

  TTestBroker = class(TSyntheticTransportBroker)
    Skew: QWord;
    Gate: TGateMeter;
    function Clock: QWord; override;
    function NewMeter: IGraphMeter; override;
  end;

  TBench = class
    Manager: TLspManager;
    Broker: TTestBroker;
    Text: TDictionary<String, String>;
    Blind: Boolean; // the buffer cannot be read
    Unsent: Boolean; // the server takes no changes
    Trace, LastError, Sink: String;
    Items: TArray<String>;
    Seen, Kept: Integer;
    Last: TGraphOutcome;
    Origin: TGraphOrigin;
    Tickets: TDictionary<Int64, Integer>;
    Locations, Lost: Integer;
    OnGraph: procedure of object;
    constructor Create;
    destructor Destroy; override;
    procedure Setup(S: TLspSession);
    function Read(const FileName: String; out Value: String): Boolean;
    procedure Graph(Ticket: Int64; Outcome: TGraphOutcome; Reply: TGraphReply);
    procedure Located(const FileName: String; Line, Char: Integer);
    procedure Finished(Sender: TObject; Id: Integer; Outcome: TLspOutcome);
    function Open(const Path: String; Root: String = ''): TLspSession;
    procedure Edit(const Path, Value: String);
    procedure Tick(Skip: Integer = 0);
    function Ask(const Pressure: String; const Path: String = ''; Focus: Boolean = False; const Method: String = 'textDocument/references'): Int64;
    procedure WaitFor(Count: Integer; const What: String; Ms: Integer = 15000);
    procedure Settle(const What: String);
    // Graph requests leave the queue a few milliseconds later.
    procedure Written(S: TLspSession);
    function Run(const Pressure: String): TGraphOutcome;
    procedure KillBroker;
    procedure SubmitMore;
    procedure CancelRest;
  end;

const
  OutcomeName: array[TGraphOutcome] of String = ('answered', 'empty', 'capped', 'error', 'invalid', 'oversized', 'overloaded',
    'cancelled', 'preempted', 'stale', 'timedout', 'unsupported', 'unavailable', 'disconnected', 'deferred');

var Files: String;

function TIsoSession.FindServer: String; begin Result := ParamStr(0) end;
function TIsoSession.NeedsPauses: Boolean; begin Result := Pauses end;
function TIsoSession.Arguments: String; begin Result := '--iso-peer' end;
class function TIsoSession.ServerName: String; begin Result := 'Isolation peer' end;
class function TIsoSession.LanguageId(const FileName: String): String;
begin
  if ExtractFileExt(FileName) = '.cpp' then Result := 'cpp' else Result := '';
end;

class function TPolicySession.ServerName: String; begin Result := 'clangd' end;

function TPolicyClockBroker.Clock: QWord; begin Result := inherited Clock + Skew end;

function TTestBroker.Clock: QWord; begin Result := inherited Clock + Skew end;

function TTestBroker.NewMeter: IGraphMeter;
begin
  Gate := TGateMeter.Create(inherited NewMeter);
  Result := Gate;
end;

constructor TGateMeter.Create(const Meter: IGraphMeter);
begin
  Inner := Meter;
  Arrived := CreateEvent(nil, False, False, nil);
  Resume := CreateEvent(nil, False, False, nil);
end;

destructor TGateMeter.Destroy;
begin
  CloseHandle(Arrived);
  CloseHandle(Resume);
  inherited;
end;

procedure TGateMeter.Halt;
begin
  if not Stop or (GetCurrentThreadId = MainThreadID) then Exit;
  Stop := False;
  SetEvent(Arrived);
  WaitForSingleObject(Resume, 20000);
end;

function TGateMeter.Reserve(Size: Integer): Boolean; begin Halt; Result := Inner.Reserve(Size) end;
procedure TGateMeter.Release(Size: Integer); begin Halt; Inner.Release(Size) end;
function TGateMeter.Stored: Int64; begin Result := Inner.Stored end;
function TGateMeter.Peak: Int64; begin Result := Inner.Peak end;

function Permit(Session: TLspSession; const Method: String): Boolean;
begin
  Result := Method <> 'workspace/executeCommand';
end;

constructor TBench.Create;
begin
  Text := TDictionary<String, String>.Create;
  Tickets := TDictionary<Int64, Integer>.Create;
  Manager := TLspManager.Create(Setup);
  Broker := TTestBroker.Create(Manager, Permit, False);
end;

destructor TBench.Destroy;
begin
  Broker.Free;
  Manager.Free;
  Tickets.Free;
  Text.Free;
end;

procedure TBench.Setup(S: TLspSession);
begin
  S.ReadBuffer := Read;
  S.OnFinished := Finished;
end;

function TBench.Read(const FileName: String; out Value: String): Boolean;
begin
  Result := not Blind and Text.TryGetValue(LowerCase(FileName), Value);
end;

procedure TBench.Graph(Ticket: Int64; Outcome: TGraphOutcome; Reply: TGraphReply);
var N: Integer;
begin
  if not Tickets.TryGetValue(Ticket, N) then N := 0;
  Tickets.AddOrSetValue(Ticket, N + 1);
  Check(N = 0, 'one outcome for each ticket');
  Inc(Seen);
  Last := Outcome;
  Trace := Trace + OutcomeName[Outcome] + ';';
  Items := nil;
  if Reply <> nil then begin
    Items := Copy(Reply.Items);
    LastError := Reply.Error;
    Kept := Reply.Seen;
    Origin := Reply.Origin;
  end;
  if Assigned(OnGraph) then OnGraph;
end;

procedure TBench.Located(const FileName: String; Line, Char: Integer);
begin
  if (Line = 1) and (Char = 5) and (ExtractFileName(FileName) = 'other.cpp') then Inc(Locations);
end;

procedure TBench.Finished(Sender: TObject; Id: Integer; Outcome: TLspOutcome);
begin
  if Outcome <> loSuccess then Inc(Lost);
end;

function TBench.Open(const Path: String; Root: String): TLspSession;
var T: QWord;
begin
  if not Text.ContainsKey(LowerCase(Path)) then Text.AddOrSetValue(LowerCase(Path), 'int area;');
  Result := Manager.Bind(Path, Root, TIsoSession);
  T := GetTickCount64 + 10000;
  while (Result.State <> csReady) and (GetTickCount64 < T) do Pump;
  Check(Result.State = csReady, 'peer ready');
end;

procedure TBench.Edit(const Path, Value: String);
begin
  Text.AddOrSetValue(LowerCase(Path), Value);
  Manager.Find(Path).DocumentChanged(Path);
end;

procedure TBench.Tick(Skip: Integer);
begin
  if Broker <> nil then Inc(Broker.Skew, Skip);
  Pump;
  if Broker <> nil then Broker.Tick;
end;

function TBench.Ask(const Pressure, Path: String; Focus: Boolean; const Method: String): Int64;
var I: TGraphIntent;
begin
  I := Default(TGraphIntent);
  I.Method := Method;
  I.Path := Path;
  if Path = '' then I.Path := Files + 'one\main.cpp';
  I.Params := '{"pressure":' + Pressure + '}';
  I.Focus := Focus;
  I.Receiver := Graph;
  Result := Broker.Submit(I);
end;

procedure TBench.WaitFor(Count: Integer; const What: String; Ms: Integer);
var T: QWord;
begin
  T := GetTickCount64 + QWord(Ms);
  while (Seen < Count) and (GetTickCount64 < T) do Tick;
  Check(Seen = Count, What + ', trace ' + Trace);
end;

procedure TBench.Written(S: TLspSession);
var T: QWord;
begin
  T := GetTickCount64 + 5000;
  while not S.Quiet and (GetTickCount64 < T) do Pump;
  Check(S.Quiet, 'the request is written');
end;

// The quiet time and the start rate pass at once, and the server owes nothing.
procedure TBench.Settle(const What: String);
var T: QWord; S: TLspSession; Busy: Boolean;
begin
  T := GetTickCount64 + 15000;
  repeat
    Pump;
    Busy := Broker.Stored.Stored <> 0;
    for S in Manager.All do Busy := Busy or not S.Quiet or not (S.Synchronized or Unsent) or (S.SideOwed <> 0);
  until not Busy or (GetTickCount64 > T);
  Check(not Busy, 'all graph storage and debts are gone, ' + What);
  Inc(Broker.Skew, 2000);
end;

function TBench.Run(const Pressure: String): TGraphOutcome;
begin
  Settle('before ' + Pressure);
  Broker.BeginBatch(8);
  Check(Ask(Pressure) <> 0, 'submitted');
  WaitFor(Seen + 1, Pressure);
  Result := Last;
end;

procedure TBench.KillBroker; begin FreeAndNil(Broker) end;
procedure TBench.SubmitMore; begin OnGraph := nil; Ask('{"shape":"empty"}') end;
procedure TBench.CancelRest; begin OnGraph := nil; Broker.CancelAll end;

function PeerLog(Name: String = ''): String;
var F: TSearchRec; S: TFileStream; Best: String; Part: String;
begin
  Best := '';
  if FindFirst(LogDir + '*.log', faAnyFile, F) = 0 then
    repeat if F.Name > Best then Best := F.Name until FindNext(F) <> 0;
  SysUtils.FindClose(F);
  if Name = '' then Name := Best;
  S := TFileStream.Create(LogDir + Name, fmOpenRead or fmShareDenyNone);
  try
    SetLength(Part, S.Size);
    if Part <> '' then S.ReadBuffer(Part[1], Length(Part));
  finally S.Free end;
  Result := Part;
end;

procedure ClearLogs;
var F: TSearchRec;
begin
  if FindFirst(LogDir + '*.log', faAnyFile, F) = 0 then
    repeat SysUtils.DeleteFile(LogDir + F.Name) until FindNext(F) <> 0;
  SysUtils.FindClose(F);
end;

// Two auto-reset events. The peer acknowledges the request from inside
// Answer and cannot continue before the test releases that particular reply.
type TPeerGate = class
  Name: String;
  Ready, Resume: THandle;
  constructor Create;
  destructor Destroy; override;
  procedure Arrived(S: TLspSession);
  procedure Release;
end;

constructor TPeerGate.Create;
begin
  Name := Format('LapisIso-%d-%d', [GetCurrentProcessId, GetTickCount64]);
  Ready := CreateEvent(nil, False, False, PChar(Name + '-ready'));
  Resume := CreateEvent(nil, False, False, PChar(Name));
  Check((Ready <> 0) and (Resume <> 0), 'reply events created');
end;

destructor TPeerGate.Destroy;
begin
  SetEvent(Resume);
  CloseHandle(Resume);
  CloseHandle(Ready);
  inherited;
end;

procedure TPeerGate.Arrived(S: TLspSession);
begin
  Check(WaitForSingleObject(Ready, 5000) = WAIT_OBJECT_0, 'peer acknowledged graph request');
  Check(S.SideOwed = 1, 'reply outstanding at peer barrier');
end;

procedure TPeerGate.Release;
begin
  Check(SetEvent(Resume), 'release graph reply');
end;

procedure CheckPeerCancel;
const Prefix = 'G textDocument/references #';
var Rows: TStringList; Last, Id: String; UntilTime: QWord;
begin
  // Only one request at a time. Settle can precede the peer reading
  // the cancel because it sends the held reply before reading again.
  Rows := TStringList.Create;
  try
    UntilTime := GetTickCount64 + 5000;
    repeat
      Rows.Text := PeerLog;
      Last := Rows[Rows.Count - 1];
      if Pos('G cancel #', Last) = 1 then Break;
      Pump;
    until GetTickCount64 >= UntilTime;
    Id := Copy(Rows[Rows.Count - 2], Length(Prefix) + 1, MaxInt);
    Check((Id <> '') and (Rows[Rows.Count - 2] = Prefix + Id) and
      (Last = 'G cancel #' + Id), 'peer read cancellation for the same request ' + Last);
  finally Rows.Free end;
end;

procedure TestOutcomes;
var B: TBench; Main: String; S: TLspSession; I: Integer; T1: Int64; L: TLspLoad; Want: String;
    Gate: TPeerGate; Before: Integer;
begin
  Main := Files + 'one\main.cpp';
  B := TBench.Create;
  try
    B.Broker.BeginBatch(8);
    B.Ask('{}');
    B.Tick;
    Check(B.Last = goUnavailable, 'no session');
    S := B.Open(Main);
    B.Seen := 0;
    B.Trace := '';
    Check(B.Run('{"bytes":4096}') = goAnswered, 'answered');
    Check((Length(B.Items) > 10) and (Pos('"unknown":{"keep":0}', B.Items[0]) > 0), 'items with unknown fields');
    Check((B.Origin.Lease = S.Lease) and (B.Origin.Stamp = LspMutations), 'origin of a reply');
    Check(B.Run('{"bytes":9000,"shape":"utf8","fragment":1}') = goAnswered, 'one byte at a time');
    Want := '{"name":"é中😀\u00e9\ud83d\ude00\"0","kind":12,"data":[true,1.5,null,"\\"]}';
    Check(B.Items[0] = Want, 'UTF-8 text survives any fragmentation, got ' + B.Items[0]);
    Check(B.Run('{"bytes":100000,"shape":"nested","fragment":4093}') = goAnswered, 'nested items');
    Check(B.Run('{"shape":"null"}') = goEmpty, 'null');
    Check(B.Run('{"shape":"empty"}') = goEmpty, 'empty');
    Check((B.Run('{"shape":"object"}') = goAnswered) and (B.Items[0] = '{"one":1}'), 'object');
    Check((B.Run('{"shape":"error"}') = goError) and (B.LastError = 'refused by the peer'), 'error');
    Check(B.Run('{"shape":"invalid"}') = goInvalid, 'invalid');
    Check(B.Run('{"shape":"truncated"}') = goInvalid, 'truncated');
    Check(B.Run('{"shape":"deep"}') = goInvalid, 'deep');
    Check((B.Run('{"bytes":8388608}') = goCapped) and (Length(B.Items) = GraphItemLimit) and (B.Kept > 40000), 'largest supported reply');
    Check((B.Run('{"bytes":8388608,"shape":"string"}') = goCapped) and (Length(B.Items) = 0) and (B.Kept = 1), 'one very long string');
    Check(B.Run('{"bytes":8388609}') = goOversized, 'one byte more');
    Check(B.Run('{"bytes":50000000}') = goOversized, 'far beyond');
    B.Settle('before a full store');
    Check(B.Broker.Stored.Reserve(9 * MiB), 'occupy the store');
    B.Broker.BeginBatch(1);
    B.Ask('{"bytes":8388608}');
    B.WaitFor(B.Seen + 1, 'a full store');
    Check(B.Last = goOverloaded, 'overloaded');
    B.Broker.Stored.Release(9 * MiB);
    Check(B.Run('{"twice":true,"bytes":70000}') = goAnswered, 'duplicate reply');
    B.Settle('duplicate');
    Check(B.Run('{"bytes":1000}') = goAnswered, 'after a duplicate reply');
    B.Broker.BeginBatch(1);
    B.Ask('{}', '', False, 'workspace/executeCommand');
    B.Tick;
    Check(B.Last = goUnsupported, 'method outside the permit');
    L := S.Load;
    Check((L.InboxPeak < 65536) and (L.FramePeak <= GraphReplyLimit + 65536) and (B.Broker.Stats.StoredPeak <= GraphReservation),
      'graph replies never enter the editor''s queue');
    WriteLn(Format('graph frame peak %d, stored peak %d, longest tick %d us', [L.FramePeak, B.Broker.Stats.StoredPeak, B.Broker.Stats.LongestTickUs]));

    // Cancelled while waiting: nothing is ever written.
    B.Settle('cancel');
    ClearLogs;
    B.Broker.BeginBatch(8);
    B.Broker.Visible := False;
    T1 := B.Ask('{"bytes":77}');
    B.Tick;
    Check(B.Broker.Hold = ghHidden, 'a hidden graph starts nothing');
    B.Broker.Cancel(T1);
    Check((B.Last = goCancelled) and (S.SideOwed = 0) and (B.Broker.Waiting = 0), 'cancelled before dispatch');
    B.Broker.Cancel(T1);
    B.Broker.Visible := True;
    // 20 cancelled requests whose replies come anyway.
    Gate := TPeerGate.Create;
    try
      for I := 1 to 20 do begin
        B.Settle('late reply');
        B.Broker.BeginBatch(1);
        Before := B.Seen;
        L := S.Load;
        T1 := B.Ask('{"bytes":2097152,"before":"' + Gate.Name + '"}');
        B.Tick;
        Check(B.Broker.InFlight = 1, 'started');
        Gate.Arrived(S);
        B.Broker.Cancel(T1);
        Check((B.Seen = Before + 1) and (B.Last = goCancelled), 'cancel ends the ticket at once');
        B.Written(S);
        Gate.Release;
        B.Settle('late reply ' + IntToStr(I));
        Check(S.Load.Skipped - L.Skipped = 2 * MiB, 'entire late reply discarded');
        CheckPeerCancel;
      end;
    finally Gate.Free end;
    B.Settle('20 late replies');
    Check((B.Broker.Stored.Stored = 0) and (S.Load.InboxCount = 0) and (S.State = csReady), 'late replies leave nothing behind');

    // Time limits.
    B.Broker.BeginBatch(4);
    B.Ask('{"bytes":81}');
    B.Broker.NoteInput;
    B.Tick(10001);
    Check(B.Last = goTimedOut, 'batch timeout before dispatch');
    B.Broker.CancelAll;
    B.Broker.BeginBatch(1);
    B.Ask('{"mute":true}');
    B.Tick;
    B.Tick(5001);
    Check(B.Last = goTimedOut, 'request timeout');
    B.Broker.CancelAll;
  finally B.Free end;
end;

procedure TestFences;
var B: TBench; Main, Head, Row: String; S: TLspSession; Old: TGraphOrigin; I: TGraphIntent; Lease: Int64; T: QWord; N, A, C: Integer;
  procedure Ready; begin B.Settle('fence'); B.Broker.BeginBatch(4) end;
begin
  Main := Files + 'one\main.cpp';
  Head := Files + 'one\head.cpp';
  B := TBench.Create;
  try
    S := B.Open(Main);
    B.Open(Head);
    // An editor request cancels the graph request, which was sent first.
    Ready;
    ClearLogs;
    B.Ask('{"bytes":4000,"delay":60}');
    B.Tick;
    Check(B.Broker.InFlight = 1, 'graph request in flight');
    B.Written(S);
    Check(S.FindDefinition(Main, 1, 1, False, B.Located), 'editor request during a graph request');
    B.Ask('{"bytes":4001}');
    B.Tick(1500);
    Check((B.Last = goPreempted) and (B.Seen = 1), 'the editor''s request preempts');
    Check(B.Broker.Hold in [ghEditor, ghTyping, ghOwed], 'and holds back others');
    T := GetTickCount64 + 5000;
    while (B.Locations = 0) and (GetTickCount64 < T) do Pump;
    Check((B.Locations = 1) and (B.Lost = 0), 'the editor''s answer arrives');
    B.Broker.CancelAll;
    // A request still queued behind a large editor frame is taken back.
    Ready;
    B.Ask('{"bytes":4002,"delay":60}');
    B.Tick;
    B.Edit(Main, 'int edited;');
    B.Tick;
    Check((B.Last = goStale) and (S.SideOwed <= 1), 'an edit ends the request, trace ' + B.Trace);
    B.Ask('{"bytes":4003}');
    B.Tick(1500);
    Check((B.Broker.InFlight = 0) and (B.Broker.Hold in [ghTyping, ghUnsynchronized, ghOwed, ghResting]), 'no start on unsent text');
    B.Settle('flush');
    B.Broker.CancelAll;
    // The reply is here, but the text changes before it is delivered.
    Ready;
    B.Ask('{"bytes":4004}');
    B.Tick;
    T := GetTickCount64 + 5000;
    while (S.SideOwed > 0) and (GetTickCount64 < T) do Pump;
    Sleep(50);
    B.Edit(Head, 'int other;'); // another document
    B.Tick;
    Check((B.Last = goStale) and (B.Items = nil), 'a workspace change makes an arrived reply stale');
    // A continuation from old text.
    Check(B.Run('{"bytes":4005}') = goAnswered, 'fresh');
    Old := B.Origin;
    I := Default(TGraphIntent);
    I.Method := 'callHierarchy/incomingCalls';
    I.Path := Main;
    I.Params := '{"item":' + B.Items[0] + ',"pressure":{"bytes":4006}}';
    I.Origin := Old;
    I.Receiver := B.Graph;
    Ready;
    B.Broker.Submit(I);
    B.WaitFor(B.Seen + 1, 'continuation');
    Check(B.Last = goAnswered, 'an item goes back as it came');
    B.Edit(Head, 'int third;');
    Ready;
    B.Broker.Submit(I);
    B.Tick;
    Check(B.Last = goStale, 'an old item is never sent');
    // A buffer that cannot be read stays unsent, and the broker waits.
    Ready;
    B.Edit(Main, 'int unreadable;');
    B.Blind := True;
    B.Ask('{"bytes":4007}');
    T := GetTickCount64 + 900;
    while GetTickCount64 < T do B.Tick;
    B.Tick(1500);
    Check((B.Broker.InFlight = 0) and (B.Broker.Hold = ghUnsynchronized), 'failed snapshot');
    B.Blind := False;
    B.Broker.CancelAll;
    B.Edit(Main, 'int readable;');
    // Close the tab during the request, and with a delivery queued.
    Ready;
    B.Ask('{"bytes":4008,"delay":40}', Head);
    B.Tick;
    Check(B.Broker.InFlight = 1, 'request for the closing tab');
    B.Manager.Close(Head);
    B.Tick;
    Check((B.Last = goStale) or (B.Last = goPreempted) or (B.Last = goDisconnected), 'closed tab');
    B.Settle('closed tab');
    // A graph request on a document of the session survives nothing of a restart.
    Ready;
    B.Ask('{"bytes":4000000,"crash":true}');
    B.Tick;
    Lease := S.Lease;
    B.WaitFor(B.Seen + 1, 'crash during a reply');
    Check(B.Last = goDisconnected, 'disconnected, trace ' + B.Trace);
    Check(B.Broker.Stored.Stored = 0, 'a reply cut by a crash is released');
    T := GetTickCount64 + 10000;
    while (S.State <> csReady) and (GetTickCount64 < T) do Pump;
    Check((S.State = csReady) and (S.Lease <> Lease), 'a restart has a new lease');
    I.Origin := Old;
    I.Origin.Stamp := LspMutations;
    Ready;
    B.Broker.Submit(I);
    B.Tick;
    Check(B.Last = goStale, 'an item of the old connection is refused');
    Check(B.Run('{"bytes":4009}') = goAnswered, 'reused IDs on the new connection');
    // Retire the session with a request in flight, then use its path again.
    Ready;
    B.Ask('{"bytes":3000000,"delay":80}');
    B.Tick;
    B.Manager.Close(Main);
    B.Tick;
    Check(B.Last = goDisconnected, 'retired session');
    S := B.Open(Main);
    Check(B.Run('{"bytes":4010}') = goAnswered, 'new session for the same path');

    // Order on the wire: the cancellation goes before the editor's request.
    Ready;
    ClearLogs;
    B.Manager.Close(Main);
    S := B.Open(Main);
    Ready;
    B.Ask('{"bytes":4011,"delay":30}');
    B.Tick;
    T := GetTickCount64 + 5000;
    while (Pos('G textDocument/references', PeerLog) = 0) and (GetTickCount64 < T) do Sleep(1);
    S.FindDefinition(Main, 1, 1, False, B.Located);
    N := B.Locations;
    T := GetTickCount64 + 5000;
    while (B.Locations = N) and (GetTickCount64 < T) do Pump;
    Row := PeerLog;
    A := Pos('G cancel', Row);
    C := Pos('textDocument/definition', Row);
    Check((A > 0) and (C > A), 'cancellation before the request: ' + Row);
    B.Tick;

    // lcNone: the server only knows the disk, so an edited buffer holds the graph.
    B.Broker.CancelAll;
    B.Settle('before lcNone');
    B.Manager.Close(Main);
    Windows.SetEnvironmentVariable('LAPIS_PEER_SYNC', '0');
    S := B.Open(Main);
    Check(B.Run('{"bytes":4012}') = goAnswered, 'no-sync server, clean buffer');
    B.Edit(Main, 'int never sent;');
    B.Broker.BeginBatch(4);
    B.Ask('{"bytes":4013}');
    B.Tick(2000);
    Check((B.Broker.InFlight = 0) and (B.Broker.Hold = ghUnsynchronized), 'no-sync server, edited buffer');
    S.DocumentSaved(Main);
    B.Broker.CancelAll;
    Check(B.Run('{"bytes":4014}') = goAnswered, 'no-sync server after a save');
    Windows.SetEnvironmentVariable('LAPIS_PEER_SYNC', nil);
  finally B.Free end;
end;

procedure TestScheduling;
var B: TBench; One, Two: String; S1, S2: TLspSession; I: Integer; T1, T2: Int64; T: QWord; Row: String;
begin
  One := Files + 'one\main.cpp';
  Two := Files + 'two\main.cpp';
  B := TBench.Create;
  try
    S1 := B.Open(One, Files + 'one');
    S2 := B.Open(Two, Files + 'two');
    Check(S1 <> S2, 'two roots');
    B.Settle('start');
    Check((B.Ask('{"bytes":90}') = 0) and (B.Seen = 0), 'nothing is accepted outside a batch');
    B.Broker.BeginBatch(0);
    B.Ask('{"bytes":90}');
    B.Tick;
    Check((B.Broker.Hold = ghBatch) and (B.Broker.InFlight = 0), 'no start beyond the batch');
    B.Broker.BeginBatch(3);
    Check(B.Last = goCancelled, 'a new batch cancels older work');
    B.Seen := 0;
    B.Trace := '';
    T1 := B.Ask('{"bytes":1,"gate":"none","mute":true}', One);
    Check(B.Ask('{"bytes":1,"gate":"none","mute":true}', One, True) = T1, 'equal waiting work is joined');
    B.Ask('{"bytes":2,"mute":true}', One);
    B.Ask('{"bytes":3,"mute":true}', Two);
    B.Tick;
    B.Tick;
    B.Tick;
    Check((B.Broker.InFlight = 2) and (S1.SideOwed = 1) and (S2.SideOwed = 1), 'one request for each server');
    Check((B.Broker.Hold = ghInFlight) and (B.Broker.Waiting = 1), 'two requests in all');
    B.Written(S1);
    B.Written(S2);
    B.Broker.CancelAll;
    Check((B.Seen = 3) and (S1.SideOwed = 1) and (S2.SideOwed = 1), 'an unanswered cancelled request is still owed');
    // The cancelled request remains on the wire. Its server gets nothing more.
    B.Broker.BeginBatch(100);
    B.Ask('{"bytes":200}', Two);
    B.Tick(1000);
    Check((B.Broker.InFlight = 0) and (B.Broker.Hold = ghOwed), 'unanswered debt fences the server');
    B.Broker.CancelAll;
    // The queue is bounded, and a refusal calls nobody.
    B.Broker.BeginBatch(100);
    B.Broker.Visible := False;
    B.Seen := 0;
    for I := 1 to 32 do Check(B.Ask('{"bytes":' + IntToStr(1000 + I) + '}', Two) <> 0, 'queued');
    Check((B.Ask('{"bytes":2000}', Two) = 0) and (B.Seen = 0), 'the 33rd is refused');
    B.Broker.CancelAll;
    Check(B.Seen = 32, 'all cancelled');
    B.Broker.Visible := True;
  finally B.Free end;

  // Focus first, then the server served least recently.
  ClearLogs;
  B := TBench.Create;
  try
    B.Open(One, Files + 'one');
    B.Settle('focus');
    B.Broker.BeginBatch(8);
    B.Ask('{"shape":"empty","bytes":1}', One, False, 'breadth/first');
    B.Ask('{"shape":"empty","bytes":2}', One, True, 'focus/second');
    B.WaitFor(2, 'both answered');
    Row := PeerLog;
    Check((Pos('G focus/second', Row) > 0) and (Pos('G focus/second', Row) < Pos('G breadth/first', Row)), 'focus before breadth');
    // What a receiver may do.
    B.Settle('reentrancy');
    B.Broker.BeginBatch(8);
    B.OnGraph := B.SubmitMore;
    B.Ask('{"shape":"empty","bytes":3}');
    B.Tick;
    B.Settle('more');
    B.WaitFor(4, 'a receiver submits');
    B.Settle('cancel in receiver');
    B.Broker.BeginBatch(8);
    B.OnGraph := B.CancelRest;
    B.Ask('{"shape":"empty","bytes":4}');
    B.Ask('{"shape":"empty","bytes":5}');
    B.WaitFor(6, 'a receiver cancels the rest');
    Check((B.Broker.Waiting = 0) and (B.Broker.InFlight = 0), 'nothing left');
    B.Settle('free in receiver');
    B.Broker.BeginBatch(8);
    B.OnGraph := B.KillBroker;
    B.Ask('{"bytes":3000}');
    B.Ask('{"bytes":3001}');
    T := GetTickCount64 + 5000;
    while (B.Broker <> nil) and (GetTickCount64 < T) do B.Tick;
    Check((B.Broker = nil) and (B.Seen = 8), 'a receiver frees the broker');
    B.OnGraph := nil;
    Check(B.Manager.Find(One).State = csReady, 'the editor''s session is untouched');
    Check(B.Manager.Find(One).FindDefinition(One, 1, 1, False, B.Located), 'and still works');
    T := GetTickCount64 + 5000;
    while (B.Locations = 0) and (GetTickCount64 < T) do Pump;
    Check(B.Locations = 1, 'editor answer after the broker is gone');
  finally B.Free end;
end;

// Closes and frees everything at bad moments.
procedure TestTeardown;
var B: TBench; Main: String; S: TLspSession; I: Integer; T: QWord; Gate: TPeerGate; Took, Worst: QWord;
begin
  Main := Files + 'one\main.cpp';
  Worst := 0;
  for I := 0 to 5 do begin
    B := TBench.Create;
    Gate := TPeerGate.Create;
    try
      S := B.Open(Main);
      B.Settle('teardown');
      B.Broker.BeginBatch(4);
      case I of
        0, 3: B.Ask('{"bytes":100,"before":"' + Gate.Name + '"}');
        1: B.Ask('{"bytes":4000000,"gate":"' + Gate.Name + '"}');
        2: B.Ask('{"bytes":8388608}'); // while decoding
        4: B.Ask('{"before":"' + Gate.Name + '","mute":true}');
        5: B.Broker.CancelAll;
      end;
      B.Tick;
      if I < 5 then Check(B.Broker.InFlight = 1, 'started before teardown');
      if I in [0, 1, 3, 4] then Gate.Arrived(S);
      if I = 2 then begin
        // Settle on the reader follows handing the complete body to the decoder.
        T := GetTickCount64 + 5000;
        while (S.SideOwed > 0) and (GetTickCount64 < T) do Pump;
        Check((S.SideOwed = 0) and (B.Broker.Stored.Stored >= 8 * MiB),
          'decoder still holds the body at teardown');
      end;
      if I = 3 then begin
        // The peer is stopped in Answer and cannot read this large edit.
        B.Text.AddOrSetValue(LowerCase(Main), StringOfChar('x', 9 * MiB));
        S.DocumentChanged(Main);
        S.DocumentSaved(Main);
        Check((S.Load.OutBytes >= 9 * MiB) and not S.Quiet, 'writer backed up at teardown');
      end;
      T := GetTickCount64;
      if Odd(I) then B.KillBroker else B.Manager.Close(Main);
      Took := GetTickCount64 - T;
      if Took > Worst then Worst := Took;
      Check(Took < 250, 'local work stops at once, case ' + IntToStr(I));
      if B.Broker <> nil then B.Tick;
      if I in [0, 1, 3, 4] then Gate.Release;
      if I < 5 then Check(B.Seen = 1, 'one outcome at teardown, case ' + IntToStr(I));
      if I = 1 then begin
        Check(S.FindDefinition(Main, 1, 1, False, B.Located), 'editor request behind the rest of a graph reply');
        T := GetTickCount64 + 5000;
        while (B.Locations = 0) and (GetTickCount64 < T) do Pump;
        Check(B.Locations = 1, 'the rest of the body is skipped');
      end;
    finally Gate.Free; B.Free end;
  end;
  T := GetTickCount64 + 9000;
  while (PendingLspShutdowns <> 0) and (GetTickCount64 < T) do Pump;
  Check(PendingLspShutdowns = 0, 'all connections end');
  T := GetTickCount64 + 3000;
  while (TGraphBroker.Decoders <> 0) and (GetTickCount64 < T) do begin Pump; TGraphBroker.ReapRetired end;
  Check(TGraphBroker.Decoders = 0, 'all decoder threads end');
  WriteLn(Format('slowest local stop %d ms', [Worst]));
end;

// The editor's messages are the same with and without a busy graph.
procedure TestWire;
var B: TBench; Main, Head, Other: String; Turn, Sync, K: Integer; Logs: array[0..1] of String; S: TLspSession; Rows: TStringList;
    Gone, Unsynced: Integer; N: Integer; T: QWord; Refused: String;
    Gate: TPeerGate; Held: Boolean;

  procedure Release;
  begin
    if Held then Gate.Release;
    Held := False;
  end;

  function Editor(const Text: String): String;
  var J: Integer; Row: String;
  begin
    Rows.Text := Text;
    Result := '';
    for J := 0 to Rows.Count - 1 do begin
      Row := Rows[J];
      if Copy(Row, 1, 2) <> 'G ' then Result := Result + Row + #10;
    end;
  end;

  procedure Step;
  begin
    if Turn = 1 then begin
      Release;
      B.Settle('before wire step');
      B.Broker.Skew := B.Broker.Skew + 3000;
      B.Broker.BeginBatch(2);
      Inc(N);
      B.Ask('{"bytes":' + IntToStr(200000 + N) + ',"before":"' + Gate.Name + '"}', Main);
      B.Tick;
      if B.Broker.InFlight > 0 then begin
        Gate.Arrived(S);
        Held := True;
        Inc(Gone);
      end else begin
        if B.Broker.Hold = ghUnsynchronized then Inc(Unsynced);
        Check(B.Broker.Hold in [ghUnsynchronized, ghDiagnostics, ghResting],
          'graph held for synchronization or diagnostic rest');
      end;
    end;
  end;

  procedure Ask;
  var Was: Integer;
  begin
    Was := B.Locations;
    if not S.FindDefinition(Main, 1, 1, False, B.Located) then begin
      Release;
      Refused := Refused + IntToStr(K) + ' ';
      Exit;
    end;
    Release;
    T := GetTickCount64 + 5000;
    while (B.Locations = Was) and (GetTickCount64 < T) do B.Tick;
    Check(B.Locations = Was + 1, 'definition answered');
  end;

begin
  Main := Files + 'one\main.cpp';
  Head := Files + 'one\head.cpp';
  Other := Files + 'two\main.cpp';
  Rows := TStringList.Create;
  try
    for Sync := 0 to 2 do begin
      Windows.SetEnvironmentVariable('LAPIS_PEER_SYNC', PChar(IntToStr(Sync)));
      for Turn := 0 to 1 do begin
        ClearLogs;
        Gone := 0;
        Unsynced := 0;
        Held := False;
        Gate := TPeerGate.Create;
        N := 0;
        Refused := 'refused ';
        B := TBench.Create;
        try
          // This transport test isolates synchronization, not diagnostic pacing.
          B.Broker.Limits.DiagnosticsMs := 0;
          B.Unsent := Sync = 0;
          B.Text.AddOrSetValue(LowerCase(Main), 'int area(int);');
          S := B.Open(Main, Files + 'one');
          B.Open(Head, Files + 'one');
          B.Settle('wire');
          for K := 1 to 3 do begin
            Step;
            B.Edit(Main, 'int area(int);' + StringOfChar('m', K));
            Ask;
            B.Settle('wire');
            Step;
            B.Edit(Head, 'head' + StringOfChar('h', K));
            B.Edit(Main, 'int area(int);' + StringOfChar('n', 10 * K));
            S.DocumentSaved(Main);
            Step;
            S.DocumentSaved(Head);
            Step;
            Ask;
          end;
          B.Settle('wire');
          Step;
          B.Manager.Close(Head);
          Step;
          B.Open(Head, Files + 'one'); // version 1 again
          Ask;
          B.Settle('wire end');
          Logs[Turn] := Editor(PeerLog) + Refused;
          if Turn = 1 then begin
            WriteLn('wire sync=', Sync, ' acknowledged=', Gone, ' starts=', B.Broker.Stats.Started, ' hold=', Ord(B.Broker.Hold));
            Check((Gone >= 7) and (Gone = B.Broker.Stats.Started), 'every start reached the peer, sync ' + IntToStr(Sync));
            Check((Sync = 0) = (Unsynced > 0), 'only unsynchronized documents block admission');
            WriteLn('sync ', Sync, ': ', Gone, ' acknowledged graph requests, ', Unsynced, ' unsynchronized holds');
          end;
        finally Gate.Free; B.Free end;
      end;
      Check(Logs[0] = Logs[1], 'identical editor messages, sync ' + IntToStr(Sync) + #10 + Logs[0] + '---'#10 + Logs[1]);
      Check((Pos('textDocument/didOpen', Logs[0]) > 0) and ((Pos('refused '#10, Logs[0] + #10) > 0) = (Sync > 0)), 'the trace has the documents ' + Logs[0]);
    end;
    WriteLn('editor messages in one run: ', Rows.Count);
  finally
    Windows.SetEnvironmentVariable('LAPIS_PEER_SYNC', nil);
    Rows.Free;
  end;
end;

procedure TestCycles;
var B: TBench; Main: String; S: TLspSession; I, K: Integer; Mem: array[1..20] of Int64; First: DWORD; T: QWord; L: TLspLoad; Heap: Int64;
begin
  Main := Files + 'one\main.cpp';
  B := TBench.Create;
  try
    S := B.Open(Main);
    First := 0;
    for I := 1 to 20 do begin
      for K := 1 to 3 do begin
        B.Settle('cycle');
        B.Broker.BeginBatch(1);
        B.Ask('{"bytes":8388608,"n":' + IntToStr(K) + '}');
        if K = 3 then begin B.Tick; Sleep(8); B.Broker.CancelAll end
        else B.WaitFor(B.Seen + 1, 'cycle reply');
      end;
      Check(S.FindDefinition(Main, 1, 1, False, B.Located), 'editor request in the cycle');
      T := GetTickCount64 + 5000;
      while (B.Locations < I) and (GetTickCount64 < T) do Pump;
      Check(B.Locations = I, 'answered');
      B.Settle('drained');
      L := S.Load;
      Check((L.InboxBytes = 0) and (L.OutBytes = 0) and (B.Broker.Stored.Stored = 0), 'drained');
      Mem[I] := PrivateBytes;
      if I = 2 then First := Handles;
    end;
    Heap := Mem[20] - Mem[3];
    WriteLn(Format('20 cycles: private MiB after 1/3/10/20: %.1f %.1f %.1f %.1f, handles %d to %d, frame peak %d, stored peak %d',
      [Mem[1] / MiB, Mem[3] / MiB, Mem[10] / MiB, Mem[20] / MiB, First, Handles, L.FramePeak, B.Broker.Stats.StoredPeak]));
    Check(Heap < 5 * MiB, 'memory does not grow over 20 cycles');
    Check(Handles <= First + 3, 'nor do handles');
  finally B.Free end;
end;

type
  TPeakThread = class(TThread)
    Peak: Int64;
    procedure Execute; override;
  end;

procedure TPeakThread.Execute;
var N: Int64;
begin
  while not Terminated do begin
    N := PrivateBytes;
    if N > Peak then Peak := N;
    Sleep(1);
  end;
end;

// Two servers send the largest supported reply at once, many times.
procedure TestMemory;
var B: TBench; One, Two: String; I, N: Integer; Sampler: TPeakThread; Before, After: Int64;
begin
  One := Files + 'one\main.cpp';
  Two := Files + 'two\main.cpp';
  B := TBench.Create;
  Sampler := nil;
  try
    B.Open(One, Files + 'one');
    B.Open(Two, Files + 'two');
    B.Settle('memory');
    Before := PrivateBytes;
    Sampler := TPeakThread.Create(False);
    Sampler.Priority := tpHighest;
    for I := 1 to 12 do begin
      B.Broker.BeginBatch(2);
      N := B.Seen;
      B.Ask('{"bytes":8388608,"n":' + IntToStr(I) + '}', One);
      B.Ask('{"bytes":8388608,"n":' + IntToStr(I) + '}', Two);
      B.WaitFor(N + 2, 'two large replies');
      Check(B.Last = goCapped, 'both arrive');
      B.Settle('memory');
    end;
    Sampler.Terminate;
    Sampler.WaitFor;
    After := PrivateBytes;
    WriteLn(Format('two replies of 8 MiB at once, 12 times: private bytes +%.1f MiB at the peak, +%.1f MiB afterwards, stored peak %d',
      [(Sampler.Peak - Before) / MiB, (After - Before) / MiB, B.Broker.Stats.StoredPeak]));
    Check(Sampler.Peak - Before <= 24 * MiB, 'within the active budget of the smallest workspace');
    Check(After - Before <= 5 * MiB, 'and released');
  finally
    Sampler.Free;
    B.Free;
  end;
end;

// A large reply comes in portions, but not once the editor waits behind it.
procedure TestPacing;
var B: TBench; S: TLspSession; Main: String; I: Integer; T: QWord; Start, Rate: Int64; Paced, Hurried: Double;
  function Took: Double;
  var Now: Int64;
  begin
    QueryPerformanceCounter(Now);
    Result := (Now - Start) * 1000 / Rate;
  end;
begin
  Main := Files + 'one\main.cpp';
  B := TBench.Create;
  try
    S := B.Open(Main, Files + 'one');
    QueryPerformanceFrequency(Rate);
    Paced := 1e9;
    Hurried := 1e9;
    for I := 1 to 5 do begin
      B.Settle('pacing');
      B.Broker.BeginBatch(2);
      QueryPerformanceCounter(Start);
      B.Ask('{"bytes":8388608,"n":1}');
      B.WaitFor(B.Seen + 1, 'a paced reply');
      if Took < Paced then Paced := Took;
      Check((B.Last = goCapped) and (Took < 3000), 'well before its time limit');
      B.Settle('hurry');
      B.Broker.BeginBatch(2);
      B.Ask('{"bytes":8388608,"n":2}');
      // The server still rests in proportion to the reply before.
      T := GetTickCount64;
      repeat B.Tick until (B.Broker.InFlight = 1) or (GetTickCount64 - T > 5000);
      Check(B.Broker.InFlight = 1, 'the second large request starts');
      T := GetTickCount64;
      while (B.Broker.Stored.Stored = 0) and (GetTickCount64 - T < 5000) do Sleep(0);
      Check(B.Broker.Stored.Stored > 0, 'the reply is arriving');
      QueryPerformanceCounter(Start);
      Check(S.FindDefinition(Main, 1, 1, False, B.Located), 'editor request in the middle');
      while (S.Pending > 0) and (Took < 5000) do Pump;
      if Took < Hurried then Hurried := Took;
      Check(S.Pending = 0, 'answered');
    end;
    WriteLn(Format('8 MiB: %.1f ms alone, %.1f ms until the editor request behind it is answered', [Paced, Hurried]));
    Check((Paced >= 64) and (Hurried * 2 < Paced), 'an editor request ends the pauses');
  finally B.Free end;
end;

type
  // Lets a stopped worker go on after some time, so that a UI thread that waits for
  // it is found out instead of hanging.
  TRelief = class(TThread)
    Event: THandle;
    Late: LongBool;
    procedure Execute; override;
  end;

procedure TRelief.Execute;
var I: Integer;
begin
  for I := 1 to 100 do begin
    Sleep(10);
    if Terminated then Exit;
  end;
  Late := True;
  SetEvent(Event);
end;

// A worker stands still for a second while it holds what it needs for its step.
// Nothing the UI thread does with the graph meanwhile may wait for it.
procedure TestNoWait;
var B: TBench; S: TLspSession; Main, Failed: String; I, Was: Integer; Relief: TRelief;

  procedure Step(const What: String; Skip: Integer = 0);
  begin
    if Relief.Late then Exit;
    Inc(B.Broker.Skew, Skip);
    B.Broker.Tick;
    if Relief.Late then Failed := Failed + What + '; ';
  end;

begin
  Main := Files + 'one\main.cpp';
  // A timed-out wire request suspends its lease. Use a fresh fixture per case.
  for I := 0 to 7 do begin
    B := TBench.Create;
    try
      S := B.Open(Main);
      Failed := '';
      B.Settle('no wait');
      B.Broker.BeginBatch(2);
      Was := B.Seen;
      B.Ask('{"bytes":300000,"n":' + IntToStr(I) + '}');
      if I < 4 then B.Broker.Gate.Stop := True; // the reader, before it stores the reply
      B.Tick;
      Check(B.Broker.InFlight = 1, 'started');
      if I >= 4 then begin // the decoder, with the reply in its hands
        while B.Broker.Stored.Stored = 0 do Sleep(0);
        B.Broker.Gate.Stop := True;
      end;
      Check(WaitForSingleObject(B.Broker.Gate.Arrived, 5000) = WAIT_OBJECT_0, 'a worker stands still');
      Relief := TRelief.Create(True);
      try
        Relief.Event := B.Broker.Gate.Resume;
        Relief.Start;
        Step('a tick');
        Step('the next tick');
        Check((B.Seen = Was) or Relief.Late, 'the ticket stays open');
        case I mod 4 of
          1: Step('a timeout', 5001);
          2: begin B.Broker.CancelAll; if Relief.Late then Failed := Failed + 'a cancel; ' end;
          3: begin B.Edit(Main, 'int typed' + IntToStr(I) + ';'); if Relief.Late then Failed := Failed + 'typing; ' end;
        end;
        Relief.Terminate;
        SetEvent(Relief.Event);
        Relief.WaitFor;
      finally Relief.Free end;
      ResetEvent(B.Broker.Gate.Resume);
      Check(Failed = '', 'the UI thread never waits for a worker, case ' + IntToStr(I) + ': ' + Failed);
      B.WaitFor(Was + 1, 'the outcome of a halted reply');
      case I mod 4 of
        0: Check(B.Last = goCapped, 'the reply arrives a tick later');
        1: Check(B.Last = goTimedOut, 'timed out');
        2: Check(B.Last = goCancelled, 'cancelled');
        3: Check(B.Last = goStale, 'stale');
      end;
      B.Settle('no wait at the end');
      if I mod 4 <> 1 then
        Check(B.Run('{"bytes":4000}') = goAnswered, 'and the next request works');
      Check((S.SideOwed = 0) and (B.Broker.Stored.Stored = 0), 'nothing is left');
    finally B.Free end;
  end;
end;

// Counts what the UI thread asks of the heap, whose locks all threads share.
var
  Plain: TMemoryManager;
  HeapCalls: Integer;

function CountGet(Size: PtrUInt): Pointer;
begin
  if GetCurrentThreadId = MainThreadID then Inc(HeapCalls);
  Result := Plain.GetMem(Size);
end;

function CountFree(P: Pointer): PtrUInt;
begin
  if GetCurrentThreadId = MainThreadID then Inc(HeapCalls);
  Result := Plain.FreeMem(P);
end;

function CountAll(Size: PtrUInt): Pointer;
begin
  if GetCurrentThreadId = MainThreadID then Inc(HeapCalls);
  Result := Plain.AllocMem(Size);
end;

function CountResize(var P: Pointer; Size: PtrUInt): Pointer;
begin
  if GetCurrentThreadId = MainThreadID then Inc(HeapCalls);
  Result := Plain.ReAllocMem(P, Size);
end;

procedure TestHeap;
var B: TBench; S: TLspSession; Counting: TMemoryManager;

  function Calls: Integer;
  var I: Integer;
  begin
    GetMemoryManager(Plain);
    Counting := Plain;
    Counting.GetMem := CountGet;
    Counting.FreeMem := CountFree;
    Counting.AllocMem := CountAll;
    Counting.ReAllocMem := CountResize;
    B.Broker.Tick;
    SetMemoryManager(Counting);
    HeapCalls := 0;
    try
      for I := 1 to 50 do B.Broker.Tick;
    finally SetMemoryManager(Plain) end;
    Result := HeapCalls;
  end;

begin
  B := TBench.Create;
  try
    S := B.Open(Files + 'one\main.cpp', Files + 'one');
    B.Open(Files + 'two\main.cpp', Files + 'two');
    B.Settle('heap');
    Check(Calls = 0, 'an idle tick does not touch the heap');
    B.Broker.BeginBatch(8);
    B.Ask('{"mute":true}');
    B.Ask('{"mute":true}', Files + 'two\main.cpp');
    B.Ask('{"mute":true,"bytes":2}');
    B.Tick;
    B.Tick;
    B.Written(S);
    Check((B.Broker.InFlight = 2) and (B.Broker.Hold = ghInFlight) and (Calls = 0), 'nor one that waits for a reply');
    B.Broker.CancelAll;
    B.Ask('{"bytes":3}');
    B.Broker.NoteInput;
    Check((B.Broker.Hold = ghTyping) and (Calls = 0), 'nor one that waits for the typing to end');
    B.Broker.CancelAll;
  finally B.Free end;
end;

type
  // The two threads that a lane meets: this one receives, the decoder decodes.
  TReceiver = class(TThread)
    Lane: TGraphLane;
    Text: ILspText;
    Current, Rounds: LongInt;
    procedure Execute; override;
  end;

procedure TReceiver.Execute;
var Id, Last: Integer;
begin
  Last := 0;
  while not Terminated do begin
    Id := Current;
    if Id = Last then Continue;
    Last := Id;
    if Lane.Accept(Id, Text.Size) then
      if Lane.Wanted(Id) and (Id mod 7 <> 0) then Lane.Receive(Id, Text) else Lane.Dropped(Id);
    InterlockedIncrement(Rounds);
  end;
end;

// Every request of a lane ends once, whatever the UI thread does to it while the
// reader and the decoder change it.
procedure TestLane;
const Count = 60000; Reply = '{"id":1,"result":[1,[2],"three"]}';
var Bench: TBench; Store: IGraphMeter; Tray: IGraphTray; Decoder: TGraphDecoder; Lane: TGraphLane; Hold: ILspSideLane; R: TReceiver;
  Id, K, Bad: Integer; State: TLaneState; Got: TGraphReply; Ends: array[TLaneState] of Integer; T: QWord; Ended: Boolean; Text: ILspText;
begin
  Bench := TBench.Create;
  Store := Bench.Broker.Stored;
  Decoder := TGraphDecoder.Create(Store);
  Tray := Decoder.Tray;
  Lane := TGraphLane.Create(Store, Tray);
  Hold := Lane;
  R := TReceiver.Create(True);
  R.Lane := Lane;
  R.Text := NewLspText(Length(Reply));
  Move(Reply[1], R.Text.Data^, Length(Reply));
  FillChar(Ends, SizeOf(Ends), 0);
  Bad := 0;
  try
    R.Start;
    for Id := 1 to Count do begin
      Lane.Expect(Id);
      R.Current := Id;
      T := GetTickCount64;
      K := Random(600);
      while (K > 0) and (Id mod 5 < 3) do Dec(K);
      case Id mod 5 of
        0: Lane.Abandon(Id);
        1: begin Lane.Preempt; Lane.Poll(Id, State, Got) end;
        2: begin Lane.Unsent(Id); Lane.Abandon(Id) end;
      else
        if Id mod 7 = 0 then while (R.Rounds < Id) do ThreadSwitch; // dropped, never answered
        if Id mod 7 = 0 then Lane.Lost(Id);
        repeat
          Ended := Lane.Poll(Id, State, Got);
          if not Ended then ThreadSwitch;
        until Ended or (GetTickCount64 - T > 5000);
        if not Ended then Inc(Bad);
        Inc(Ends[State]);
        if State = lnDone then begin
          if (Length(Got.Items) <> 3) or (Got.Items[2] <> '"three"') then Inc(Bad);
          Decoder.Tray.Discard(Got);
        end else if Got <> nil then Inc(Bad);
      end;
      if Id mod 5 = 1 then begin
        if (State = lnDone) then Decoder.Tray.Discard(Got) else if not (State in [lnPreempted, lnDecoding]) then Inc(Bad);
        Lane.Abandon(Id);
      end;
      if not Lane.Poll(Id, State, Got) or (State <> lnDown) then Inc(Bad); // it has ended once
      while R.Rounds < Id do ThreadSwitch;
    end;
    Check(Bad = 0, 'every request ends once');
    Check((Ends[lnDone] > Count div 4) and (Ends[lnInvalid] > 0) and (Ends[lnDone] + Ends[lnInvalid] = 2 * (Count div 5)), 'by its own reply');
    T := GetTickCount64 + 5000;
    while (Store.Stored <> 0) and (GetTickCount64 < T) do Sleep(1);
    Check(Store.Stored = 0, 'and all room is given back');
    Lane.Expect(Count + 1);
    Lane.Down;
    Check(Lane.Poll(Count + 1, State, Got) and (State = lnDown) and not Lane.Accept(Count + 1, 5), 'a lane that is down takes nothing');
  finally
    R.Terminate;
    R.WaitFor;
    R.Free;
    Decoder.Retire;
  end;
  // Text that arrives when the thread has ended is cleared away by who leaves it.
  TGraphBroker.WaitForShutdown;
  Lane := TGraphLane.Create(Store, Tray);
  Hold := Lane;
  Lane.Expect(1);
  Text := NewLspText(9);
  Check(Lane.Accept(1, 9) and (Store.Stored = 9), 'stored');
  Lane.Receive(1, Text);
  Check(Store.Stored = 0, 'given back after the end of the decoder');
  Bench.Free;
end;

// A slow hierarchy must not hold back cheap work after new input. The clock
// advances only for broker decisions; the peer supplies a real measured duration.
// After each request the server rests in proportion to the time that one took.
procedure TestCostAdmission;
var B: TBench; S: TLspSession; Cost: Integer;

  procedure Asked(const Pressure: String; Explicit: Boolean);
  var I: TGraphIntent;
  begin
    I := Default(TGraphIntent);
    I.Method := 'callHierarchy/incomingCalls';
    I.Path := Files + 'one\main.cpp';
    I.Params := '{"pressure":' + Pressure + '}';
    I.Explicit := Explicit;
    I.Receiver := B.Graph;
    Check(B.Broker.Submit(I) <> 0, 'taken');
  end;

begin
  B := TBench.Create;
  try
    B.Broker.Limits.QuietMs := 0;
    S := B.Open(Files + 'one\main.cpp');
    B.Broker.BeginBatch(MaxInt);
    Asked('{"bytes":900,"delay":1100}', False);
    B.WaitFor(1, 'a slow answer');
    Check(B.Last = goAnswered, 'answered');
    Asked('{"bytes":901}', False);
    B.Tick(3500);
    Check((B.Broker.InFlight = 0) and (B.Broker.Hold = ghResting), 'a passive request waits four times as long');
    B.Tick(1500);
    B.WaitFor(2, 'and then goes');
    B.Tick(1000);
    Asked('{"bytes":902,"delay":1100}', True);
    B.WaitFor(3, 'explicit and slow');
    Asked('{"bytes":903}', True);
    B.Tick(500);
    Check((B.Broker.InFlight = 0) and (B.Broker.Hold = ghResting), 'what the user asked for waits as well');
    B.Tick(900);
    Check(B.Broker.InFlight = 1, 'but only as long as the answer took');
    B.WaitFor(4, 'answered');
    B.Tick(1000);
    // A cancelled request keeps the server busy until its answer. That counts.
    Asked('{"bytes":904,"delay":1500}', True);
    B.Tick;
    B.Written(S);
    B.Broker.CancelAll;
    Asked('{"bytes":905}', True);
    Cost := 0;
    while (S.SideOwed > 0) and (Cost < 5000) do begin B.Tick; Sleep(10); Inc(Cost, 10) end;
    B.Tick(500);
    Check((S.SideOwed = 0) and (B.Broker.InFlight = 0) and (B.Broker.Hold = ghResting), 'the rest follows the real end of the work');
    B.Tick(1500);
    B.WaitFor(6, 'and ends');
    Check(B.Last = goAnswered, 'answered at last');
  finally
    B.Free;
  end;
end;

// A server that computes diagnostics only in a pause between requests, and a graph
// that always has more to ask. Both must get on.
procedure TestPauses;
// A 235 ms request is followed by the broker's own rest of 940 ms. The peer must
// require a longer gap to distinguish the diagnostic pause policy from that.
const Rest = 1200;
var B: TBench; S: TLspSession; Main, Other: String; I, Was, Began: Integer; T, Edited, Worst: QWord; Id: Int64;

  procedure Feed;
  begin
    while B.Broker.Waiting < 2 do begin
      Inc(Began);
      if B.Ask('{"bytes":900,"delay":235,"n":' + IntToStr(Began) + '}') = 0 then B.Broker.BeginBatch(MaxInt);
    end;
  end;

  // With a graph that never stops asking. False: no diagnostics within Limit.
  function EditAndWait(Limit: Integer): Boolean;
  begin
    B.Edit(Main, 'int number' + IntToStr(Began) + ';');
    Edited := GetTickCount64;
    repeat
      Feed;
      B.Tick;
    until (S.Undiagnosed = 0) or (GetTickCount64 - Edited > QWord(Limit));
    Result := S.Undiagnosed = 0;
  end;

begin
  Main := Files + 'one\main.cpp';
  Other := Files + 'one\other.cpp';
  Windows.SetEnvironmentVariable('LAPIS_PEER_PAUSE', PChar(IntToStr(Rest)));
  TIsoSession.Pauses := True;
  Began := 0;
  B := TBench.Create;
  try
    B.Broker.Limits.QuietMs := 450; // after the edit has been sent
    B.Broker.Limits.RestMs := Rest + 150;
    S := B.Open(Main);
    B.Open(Other);
    Check(S.Undiagnosed = 2, 'two documents without diagnostics');
    B.Broker.BeginBatch(MaxInt);
    // The change comes first, then the graph.
    Id := B.Ask('{"bytes":901}');
    B.Tick(600);
    Check((B.Broker.InFlight = 0) and (B.Broker.Hold = ghDiagnostics), 'the graph waits for the diagnostics of a change');
    T := GetTickCount64 + 5000;
    while (S.Undiagnosed > 0) and (GetTickCount64 < T) do B.Tick;
    Check((S.Undiagnosed = 0) and (B.Broker.InFlight + B.Seen = 1), 'and starts as soon as they are here');
    B.WaitFor(1, 'the first answer');
    Check((Id <> 0) and (B.Last = goAnswered), 'answered');
    B.Ask('{"bytes":902}');
    B.Tick;
    Check((B.Broker.InFlight = 0) and (B.Broker.Hold = ghResting), 'the server gets a rest after each answer');
    B.Tick(B.Broker.Limits.RestMs);
    Check(B.Broker.InFlight = 1, 'and no more than that');
    B.Broker.CancelAll;
    B.Settle('a rest');

    // The graph asks without end while the user edits.
    B.Broker.Free; // the clocks agree again
    B.Tickets.Clear; // its numbers begin again
    B.Broker := TTestBroker.Create(B.Manager, Permit, False);
    B.Broker.Limits.QuietMs := 450;
    B.Broker.Limits.RestMs := Rest + 150;
    B.Broker.BeginBatch(MaxInt);
    Worst := 0;
    for I := 1 to 6 do begin
      Check(EditAndWait(5000), 'diagnostics arrive in spite of the graph, edit ' + IntToStr(I));
      if GetTickCount64 - Edited > Worst then Worst := GetTickCount64 - Edited;
      Was := B.Broker.Stats.Outcomes[goAnswered];
      T := GetTickCount64 + 5000;
      while (B.Broker.Stats.Outcomes[goAnswered] < Was + 2) and (GetTickCount64 < T) do begin Feed; B.Tick end;
      Check(B.Broker.Stats.Outcomes[goAnswered] >= Was + 2, 'and the graph gets on');
    end;
    // By the rests alone, as after a change that reaches files besides its own.
    B.Broker.Limits.DiagnosticsMs := 0;
    for I := 1 to 2 do Check(EditAndWait(5000), 'the rests alone are enough');
    // The same load without them. This deliberately modeled server requires
    // a quiet interval; it is a sensitivity control, not a Pyright timing model.
    TIsoSession.Pauses := False;
    B.Broker.Limits.PassiveRest := 0;
    B.Broker.Limits.StartsPerSecond := 1000000;
    for I := 1 to 2 do begin
      Was := B.Broker.Stats.Started;
      Check(not EditAndWait(2500), 'without them this load keeps the diagnostics away');
      Check(B.Broker.Stats.Started >= Was + 2, 'the unpaused control actually sends repeated requests');
      Check(S.Undiagnosed > 0, 'the edited revision is still awaiting diagnostics');
      B.Broker.CancelAll;
      T := GetTickCount64 + 5000;
      while (S.Undiagnosed > 0) and (GetTickCount64 < T) do B.Tick;
      Check(S.Undiagnosed = 0, 'diagnostics recover when graph traffic stops');
      Check(Length(S.Diagnostics(Main)) = 1, 'the recovered revision has diagnostics');
      Check(Pos('len=' + IntToStr(Length(B.Text[LowerCase(Main)])), S.Diagnostics(Main)[0].Message) > 0,
        'recovered diagnostics describe the edited text');
      B.Broker.BeginBatch(MaxInt);
    end;
    WriteLn(Format('diagnostics at most %d ms after an edit, %d graph answers', [Worst, B.Broker.Stats.Outcomes[goAnswered]]));
    B.Broker.CancelAll;
    B.Settle('pauses');
  finally B.Free end;

  // Diagnostics that never come.
  TIsoSession.Pauses := True;
  Windows.SetEnvironmentVariable('LAPIS_PEER_PAUSE', '-1');
  B := TBench.Create;
  try
    S := B.Open(Main);
    B.Broker.BeginBatch(8);
    B.Ask('{"bytes":904}');
    B.Tick(B.Broker.Limits.DiagnosticsMs - 1000);
    Check((B.Broker.InFlight = 0) and (B.Broker.Hold = ghDiagnostics) and (S.Undiagnosed = 1), 'waits for a time');
    B.Tick(1000);
    Check(B.Broker.InFlight = 1, 'then the graph starts without them');
    B.WaitFor(1, 'answered without diagnostics');
    Check(B.Last = goAnswered, 'answered');
    S.DocumentSaved(Main);
    B.Broker.BeginBatch(8);
    B.Ask('{"bytes":905}');
    B.WaitFor(2, 'and again after a save', 8000);
    // Cancelled, but the server still has to take its turn. This one never does.
    B.Settle('a turn');
    B.Broker.Limits.BatchMs := 60000;
    B.Broker.BeginBatch(8);
    B.Ask('{"mute":true}');
    B.Tick(B.Broker.Limits.DiagnosticsMs);
    B.Written(S);
    Was := B.Broker.Stats.Started;
    B.Broker.CancelAll;
    B.Ask('{"bytes":903}');
    B.Tick(1000);
    B.Tick(1000);
    Check((B.Broker.InFlight = 0) and (S.SideOwed = 1) and (B.Broker.Hold = ghOwed),
      'a cancelled request still counts');
    B.Tick(B.Broker.Limits.RequestMs);
    B.Tick(B.Broker.Limits.RestMs);
    Check((B.Broker.Stats.Started = Was) and (B.Broker.InFlight = 0) and
      (S.SideOwed = 1) and (B.Last = goUnavailable), 'the stalled lease is suspended without new wire work');
    B.Ask('{"bytes":906}');
    B.Tick;
    Check((B.Broker.Stats.Started = Was) and (B.Last = goUnavailable),
      'nor for later requests, while the answer is owed');
  finally
    B.Free;
    TIsoSession.Pauses := False;
    Windows.SetEnvironmentVariable('LAPIS_PEER_PAUSE', nil);
  end;
end;

procedure Drain;
var T: QWord;
begin
  T := GetTickCount64 + 9000;
  while (PendingLspShutdowns <> 0) and (GetTickCount64 < T) do Pump;
end;

procedure TestDiscoveryPolicy;
var B: TBench; Broker: TGraphBroker; I: TGraphIntent; Ticket: Int64; T: QWord; Main: String; Before: Integer;
begin
  Main := Files + 'one\main.cpp';
  B := TBench.Create;
  Broker := nil;
  try
    B.Open(Main);
    B.Settle('policy');
    Broker := TGraphBroker.Create(B.Manager, Permit, False);
    Broker.Limits.QuietMs := 0;
    Broker.Limits.RestMs := 0;
    I := Default(TGraphIntent);
    I.Method := 'textDocument/references';
    I.Path := Main;
    I.Params := '{"pressure":{"shape":"empty"}}';
    I.Receiver := B.Graph;
    Broker.BeginBatch(1);
    Ticket := Broker.Submit(I);
    Check(Ticket <> 0, 'passive ticket');
    Broker.Tick;
    Check((B.Last = goDeferred) and (Broker.Stats.Started = 0), 'expensive passive work deferred');
    // The same request as part of an analysis that the user started. No batch is open.
    Broker.Limits.BatchMs := 0;
    Broker.BeginBatch(0);
    I.Explicit := True;
    I.Params := StringOfChar('x', 65537);
    Check(Broker.Submit(I) = 0, 'oversized input rejected');
    I.Params := '{"pressure":{"bytes":900}}';
    Check(Broker.Submit(I) <> 0, 'explicit work needs no batch');
    // The user goes on working. That puts the request off and does not end it (H4).
    Broker.Limits.QuietMs := 300;
    Broker.NoteInput;
    Broker.Tick;
    Check((Broker.Waiting = 1) and (Broker.Hold = ghTyping), 'H4: input puts it off');
    NoteLspActivity;
    Broker.BeginBatch(4);
    Broker.Tick;
    Check((Broker.Waiting = 1) and (Broker.Stats.Started = 0), 'H4: so do the editor and new passive work');
    Broker.Visible := False;
    Broker.Tick;
    Check((Broker.Waiting = 1) and (Broker.Hold = ghHidden), 'H4: and hiding the graph');
    Broker.Visible := True;
    Before := B.Seen;
    T := GetTickCount64 + 10000;
    while (B.Seen = Before) and (GetTickCount64 < T) do begin Pump; Broker.Tick end;
    Check((B.Last = goAnswered) and (Broker.Stats.Started = 1), 'H4: then it is answered');
  finally
    Broker.Free;
    B.Free;
  end;
end;
procedure TestSnapshotBoundary;
var B: TBench; S: TLspSession; Broker: TGraphBroker; I: TGraphIntent; Main, Small: String; T: QWord; Ticket: Int64; Before: Integer;
begin
  Main := Files + 'one\main.cpp';
  B := TBench.Create;
  Broker := nil;
  try
    B.Text.AddOrSetValue(LowerCase(Main), StringOfChar('x', 262145));
    S := B.Manager.Bind(Main, Files + 'one', TPolicySession);
    T := GetTickCount64 + 10000;
    while (S.State <> csReady) and (GetTickCount64 < T) do Pump;
    Check(S.State = csReady, 'policy peer ready');
    B.Settle('snapshot');
    Check(S.DocumentSnapshotBytes(Main) = 262145, 'large snapshot cached');
    Check(S.DocumentSnapshotBytes(Main + '.missing') = 0, 'unknown path has no size');
    Broker := TGraphBroker.Create(B.Manager, Permit, False);
    I := Default(TGraphIntent);
    I.Method := 'textDocument/documentSymbol';
    I.Path := Main;
    I.Params := '{"pressure":{"shape":"empty"}}';
    I.Receiver := B.Graph;
    Broker.BeginBatch(1);
    Ticket := Broker.Submit(I);
    Check(Ticket <> 0, 'oversized request gets outcome');
    Broker.Tick;
    Check((B.Last = goDeferred) and (Broker.Stats.Started = 0), 'a large text is not asked about');
    Small := 'a' + #$C3#$A9;
    B.Edit(Main, Small);
    Check(S.DocumentSnapshotBytes(Main) = 0, 'dirty snapshot size unknown');
    Broker.BeginBatch(1);
    Broker.Submit(I);
    Before := B.Seen;
    Broker.Tick;
    Check((B.Seen = Before) and (Broker.Stats.Started = 0) and (Broker.Hold in [ghTyping, ghUnsynchronized]), 'unsent text is waited for');
    S.DocumentSaved(Main);
    Check(S.DocumentSnapshotBytes(Main) = 3, 'refreshed snapshot counts UTF-8 bytes');
    Broker.BeginBatch(1);
    Ticket := Broker.Submit(I);
    Check(Ticket <> 0, 'small request accepted');
    Before := B.Seen;
    Broker.Tick;
    Check(B.Seen = Before, 'small snapshot is eligible');
    Broker.Cancel(Ticket);
    Check(B.Last = goCancelled, 'and not deferred');
  finally
    Broker.Free;
    B.Free;
  end;
end;

// Defects found by the independent audit of M8.3a (H3, H4, M3). Each part states
// what a user needs, not how the broker does it.
procedure TestRecovery;
var B: TBench; One, Two: String; S1, S2: TLspSession; Gate: TPeerGate; T: QWord; Was: Integer; Ticket: Int64;
begin
  One := Files + 'one\main.cpp';
  Two := Files + 'two\main.cpp';
  Gate := TPeerGate.Create;
  B := TBench.Create;
  try
    S1 := B.Open(One, Files + 'one');
    S2 := B.Open(Two, Files + 'two');
    B.Settle('recovery');
    B.Broker.Limits.BatchMs := 600000;
    B.Broker.BeginBatch(100);
    // One server takes a request and does not answer in time.
    B.Ask('{"bytes":900,"gate":"' + Gate.Name + '"}', One);
    B.Tick;
    B.Written(S1);
    Gate.Arrived(S1);
    B.Tick(B.Broker.Limits.RequestMs);
    B.WaitFor(1, 'the request times out');
    Check((B.Last = goTimedOut) and (S1.SideOwed = 1), 'timed out with its answer outstanding');
    // The other server is not affected.
    B.Ask('{"bytes":901}', Two);
    B.Tick(1000);
    B.WaitFor(2, 'H3: another server goes on while one is stuck');
    Check((B.Last = goAnswered) and (S1.SideOwed = 1), 'H3: answered by the other server, not ' + OutcomeName[B.Last]);
    // Nothing more goes to the stuck server, and whoever asks learns why.
    Was := B.Broker.Stats.Started;
    B.Ask('{"bytes":902}', One);
    B.Tick(1000);
    B.WaitFor(3, 'work for a stuck server ends');
    Check((B.Last = goUnavailable) and (B.Broker.Stats.Started = Was), 'a stuck server gets no more work');
    // The late answer is not published, and the server is usable again.
    Gate.Release;
    T := GetTickCount64 + 5000;
    while (S1.SideOwed <> 0) and (GetTickCount64 < T) do B.Tick;
    Check((S1.SideOwed = 0) and (B.Seen = 3), 'the late answer settles the debt and reaches nobody');
    B.Tick(10000); // the longest rest
    Ticket := B.Ask('{"bytes":903}', One);
    B.Tick(1000);
    B.WaitFor(4, 'H3: the server is used again after its late answer');
    Check((Ticket <> 0) and (B.Last = goAnswered) and (B.Broker.Stats.Started = Was + 1), 'H3: and answers');
    Check(S1.State = csReady, 'without a restart');
  finally
    B.Free;
    Gate.Free;
  end;
end;

// M3: work that arrives before the edited text was sent waits for it.
procedure TestUnsentText;
var B: TBench; S: TLspSession; Broker: TPolicyClockBroker; I: TGraphIntent; Main: String; T: QWord;
begin
  Main := Files + 'one\main.cpp';
  B := TBench.Create;
  Broker := nil;
  try
    B.Text.AddOrSetValue(LowerCase(Main), 'int area;');
    S := B.Manager.Bind(Main, Files + 'one', TPolicySession);
    T := GetTickCount64 + 10000;
    while (S.State <> csReady) and (GetTickCount64 < T) do Pump;
    B.Settle('unsent');
    Broker := TPolicyClockBroker.Create(B.Manager, Permit, False);
    I := Default(TGraphIntent);
    I.Method := 'textDocument/documentSymbol';
    I.Path := Main;
    I.Params := '{"pressure":{"bytes":900}}';
    I.Receiver := B.Graph;
    B.Edit(Main, 'int areas;');
    Broker.BeginBatch(4);
    Check(Broker.Submit(I) <> 0, 'accepted while the text is unsent');
    Broker.Tick;
    Check((B.Seen = 0) and (Broker.Stats.Started = 0) and not S.Synchronized, 'M3: waits, and is not sent');
    T := GetTickCount64 + 5000;
    while (B.Seen = 0) and (GetTickCount64 < T) do begin Pump; Broker.Tick end;
    Check((B.Seen = 1) and (B.Last = goAnswered), 'M3: answered once the text was sent');
    // Too large after the edit: still a gap, never a request.
    B.Edit(Main, StringOfChar('x', 262145));
    Broker.BeginBatch(4);
    Broker.Submit(I);
    T := GetTickCount64 + 5000;
    while (B.Seen = 1) and (GetTickCount64 < T) do begin Pump; Broker.Tick end;
    Check((B.Last = goDeferred) and (Broker.Stats.Started = 1), 'the size counts after the wait');
  finally
    Broker.Free;
    B.Free;
  end;
end;

type TPart = record Name: String; Run: procedure end;
const Parts: array[0..20] of TPart = (
  (Name: 'frames'; Run: TestFrames), (Name: 'slices'; Run: TestSlices), (Name: 'outbox'; Run: TestOutbox),
  (Name: 'client'; Run: TestClient), (Name: 'outcomes'; Run: TestOutcomes), (Name: 'fences'; Run: TestFences),
  (Name: 'scheduling'; Run: TestScheduling), (Name: 'teardown'; Run: TestTeardown), (Name: 'wire'; Run: TestWire),
  (Name: 'nowait'; Run: TestNoWait), (Name: 'heap'; Run: TestHeap), (Name: 'lane'; Run: TestLane),
  (Name: 'cost'; Run: TestCostAdmission),
  (Name: 'pauses'; Run: TestPauses), (Name: 'pacing'; Run: TestPacing), (Name: 'memory'; Run: TestMemory), (Name: 'cycles'; Run: TestCycles), (Name: 'discovery'; Run: TestDiscoveryPolicy), (Name: 'snapshot'; Run: TestSnapshotBoundary),
  (Name: 'recovery'; Run: TestRecovery), (Name: 'unsent'; Run: TestUnsentText));

var I, Before: Integer; Only: String; T: QWord; Failed: Boolean;
begin
  if ParamStr(1) = '--iso-peer' then begin RunIsolationPeer; Halt(0) end;
  Only := ParamStr(1);
  Files := ExtractFilePath(ParamStr(0)) + 'isolation-' + Only + '\';
  LogDir := Files + 'log\';
  ForceDirectories(LogDir);
  ForceDirectories(Files + 'one');
  ForceDirectories(Files + 'two');
  ClearLogs;
  Windows.SetEnvironmentVariable('LAPIS_PEER_LOG', PChar(LogDir));
  Application.Initialize;
  Failed := False;
  for I := 0 to High(Parts) do begin
    if (Only <> '') and (Pos('-' + Parts[I].Name + '-', '-' + Only + '-') = 0) then Continue;
    Before := Checks;
    T := GetTickCount64;
    try
      Parts[I].Run();
      Drain;
      Write('PASS ', Parts[I].Name);
      WriteLn(Format(' %d checks, %d ms', [Checks - Before, GetTickCount64 - T]));
    except
      on E: Exception do begin
        Failed := True;
        WriteLn(E.Message);
        DumpExceptionBackTrace(Output);
      end;
    end;
  end;
  if Failed then Halt(1);
  WriteLn(Checks, ' isolation checks passed');
end.
