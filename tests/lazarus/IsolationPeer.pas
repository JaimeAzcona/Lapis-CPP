// SPDX-License-Identifier: GPL-2.0-or-later
// Stdio language server for the M8.3a isolation tests. It answers editor
// requests with fixed results and graph requests as their "pressure" member
// says, so each attempt is reproducible:
//   bytes     exact size of the reply body
//   shape     items, string, nested, utf8, null, empty, object, error,
//             invalid, truncated, huge (dropped by size), deep
//   delay     ms before the reply. serial: nothing else is served meanwhile
//   serial    True models a single-threaded server
//   fragment  write the reply in pieces of this many bytes
//   hold      keep the reply until the next editor request has been read, then
//             write it in front of that request's reply: the worst order
//   drip      ms between two pieces
//   gate      signal <name>-ready and wait for <name> halfway through a reply
//   before    use the same handshake before writing any bytes (even if mute)
//   twice     send the reply two times
//   mute      never answer
//   crash     exit half way through the reply
// Cancellation is ignored on purpose. Late replies are the client's problem.
// Notifications: lapis/burst {count, bytes, uri, version}, lapis/deaf {ms},
// lapis/raw {text}, lapis/references {bytes, shape}: answer the editor's next
// references with that many bytes of 'locations' or, with long paths, 'wide'. Requests: lapis/sync, lapis/huge {bytes}, lapis/deep {depth}.
// LAPIS_PEER_LOG names a folder for one log per process, LAPIS_PEER_SYNC
// chooses the change mode (0, 1 or 2). LAPIS_PEER_PAUSE models a server that puts
// its analysis off: diagnostics come once no request and no edit has been read for
// that many ms, or never if it is -1.
unit IsolationPeer;

{$mode delphi}{$H+}

interface

procedure RunIsolationPeer;
// The start of an answer with this many bytes, as the peer sends it.
function PeerAnswer(const Shape: String; Bytes: Integer): String;

implementation

uses Windows, SysUtils, Classes, SyncObjs, Generics.Collections, fpjson, jsonparser;

type
  TLate = class(TThread)
    Id, Delay: Integer;
    Pressure: TJSONObject;
    procedure Execute; override;
    destructor Destroy; override;
  end;

  // One version of one document whose diagnostics wait for a pause.
  TAnalysis = class(TThread)
    Lock: TCriticalSection;
    Due: TStringList; // uri=body
    Last: QWord;
    procedure Execute; override;
    procedure Request;
    procedure Add(const Uri, Body: String);
  end;

var
  Analysis: TAnalysis;
  Rest: Integer;
  Input, Output: THandle;
  OutLock: TCriticalSection;
  Log: TFileStream;
  Bodies: TDictionary<String, String>;

procedure WriteAll(P: PAnsiChar; Count: Integer; Piece: Integer = 0; Drip: Integer = 0);
var N: Integer; Done: DWORD;
begin
  while Count > 0 do begin
    N := Count;
    if (Piece > 0) and (N > Piece) then N := Piece;
    if not WriteFile(Output, P^, N, Done, nil) then Halt(0);
    Inc(P, Done);
    Dec(Count, Done);
    if (Drip > 0) and (Count > 0) then Sleep(Drip);
  end;
end;

procedure SendText(const Body: String; Piece: Integer = 0; Drip: Integer = 0);
var Head: String;
begin
  Head := 'Content-Length: ' + IntToStr(Length(Body)) + #13#10#13#10;
  OutLock.Enter;
  try
    if Length(Body) < 65536 then begin
      Head := Head + Body;
      WriteAll(PAnsiChar(Head), Length(Head), Piece);
    end else begin
      WriteAll(PAnsiChar(Head), Length(Head));
      WriteAll(PAnsiChar(Body), Length(Body), Piece, Drip);
    end;
  finally OutLock.Leave end;
end;

procedure Send(Value: TJSONObject);
var Body: String;
begin
  try Body := Value.AsJSON finally Value.Free end;
  SendText(Body);
end;

// The text after the ID, padded so that prefix and tail have exactly Size bytes.
function Tail(const Shape: String; Size: Integer): String;
var Item, Pad: String; I, Used: Integer; Parts: TStringBuilder;
const Close = '],"pad":"';
begin
  if Bodies.TryGetValue(Shape + IntToStr(Size), Result) then Exit;
  Parts := TStringBuilder.Create(Size + 1024);
  try
    if Shape = 'string' then begin
      Parts.Append(',"result":[{"name":"long","text":"');
      Parts.Append(StringOfChar('s', Size - Parts.Length - 16));
      Parts.Append('"}');
    end else begin
      Parts.Append(',"result":[');
      I := 0;
      repeat
        if Shape = 'nested' then
          Item := '{"name":"n' + IntToStr(I) + '","data":' + StringOfChar('[', 60) + '{"k":null}' + StringOfChar(']', 60) + '}'
        else if Shape = 'utf8' then
          Item := '{"name":"é中😀\u00e9\ud83d\ude00\"' + IntToStr(I) + '","kind":12,"data":[true,1.5,null,"\\"]}'
        else if Shape = 'locations' then
          Item := '{"uri":"file:///c%3A/graph/file' + IntToStr(I mod 97) + '.cpp","range":{"start":{"line":' +
            IntToStr(I) + ',"character":4},"end":{"line":' + IntToStr(I) + ',"character":9}}}'
        else if Shape = 'wide' then
          Item := '{"uri":"file:///c%3A/graph/' + StringOfChar('w', 420) + '/file' + IntToStr(I mod 97) + '.cpp","range":{"start":{"line":' +
            IntToStr(I) + ',"character":4},"end":{"line":' + IntToStr(I) + ',"character":9}}}'
        else
          Item := '{"uri":"file:///c%3A/graph/file' + IntToStr(I mod 97) + '.cpp","range":{"start":{"line":' +
            IntToStr(I) + ',"character":4},"end":{"line":' + IntToStr(I) + ',"character":9}},"unknown":{"keep":' + IntToStr(I) + '}}';
        if Parts.Length + Length(Item) + 64 > Size then Break;
        if I > 0 then Parts.Append(',');
        Parts.Append(Item);
        Inc(I);
      until False;
    end;
    Used := Parts.Length + Length(Close) + 2;
    Pad := '';
    if Size > Used then Pad := StringOfChar('p', Size - Used);
    Parts.Append(Close);
    Parts.Append(Pad);
    Parts.Append('"}');
    Result := Parts.ToString;
  finally Parts.Free end;
  Bodies.Add(Shape + IntToStr(Size), Result);
end;

function PeerAnswer(const Shape: String; Bytes: Integer): String;
const Head = '{"jsonrpc":"2.0","id":10';
begin
  if Bodies = nil then Bodies := TDictionary<String, String>.Create;
  Result := Head + Tail(Shape, Bytes - Length(Head));
  Bodies.Clear;
end;

procedure PauseReply(const Name: String);
var Gate, Ready: THandle;
begin
  Gate := OpenEvent(SYNCHRONIZE, False, PChar(Name));
  Ready := OpenEvent(EVENT_MODIFY_STATE, False, PChar(Name + '-ready'));
  if (Gate = 0) or (Ready = 0) then Halt(2);
  SetEvent(Ready);
  CloseHandle(Ready);
  if WaitForSingleObject(Gate, 20000) <> WAIT_OBJECT_0 then Halt(3);
  CloseHandle(Gate);
end;

procedure Answer(Id: Integer; P: TJSONObject);
var Head, Body, Shape: String; Size, Half, Piece, I: Integer;
begin
  if P.Get('before', '') <> '' then PauseReply(P.Get('before', ''));
  Shape := P.Get('shape', 'items');
  Size := P.Get('bytes', 1024);
  Piece := P.Get('fragment', 0);
  Head := '{"jsonrpc":"2.0","id":' + IntToStr(Id);
  if P.Get('mute', False) then Exit;
  if Shape = 'null' then Body := Head + ',"result":null}'
  else if Shape = 'empty' then Body := Head + ',"result":[]}'
  else if Shape = 'object' then Body := Head + ',"result":{"one":1}}'
  else if Shape = 'error' then Body := Head + ',"error":{"code":-32602,"message":"refused by the peer"}}'
  else if Shape = 'invalid' then Body := Head + ',"result":[{"a":1},{"a":]}'
  else if Shape = 'truncated' then Body := Head + ',"result":[{"a":1},{"a":'
  else if Shape = 'deep' then Body := Head + ',"result":[' + StringOfChar('[', 4000) + StringOfChar(']', 4000) + ']}'
  else Body := Head + Tail(Shape, Size - Length(Head));
  if (P.Get('gate', '') <> '') or P.Get('crash', False) then begin
    Head := 'Content-Length: ' + IntToStr(Length(Body)) + #13#10#13#10;
    Half := Length(Body) div 2;
    OutLock.Enter;
    try
      WriteAll(PAnsiChar(Head), Length(Head));
      WriteAll(PAnsiChar(Body), Half);
      if P.Get('crash', False) then TerminateProcess(GetCurrentProcess, 17);
      PauseReply(P.Get('gate', ''));
      WriteAll(PAnsiChar(Body) + Half, Length(Body) - Half);
    finally OutLock.Leave end;
    Exit;
  end;
  for I := 0 to Ord(P.Get('twice', False)) do SendText(Body, Piece, P.Get('drip', 0));
end;

procedure TAnalysis.Request;
begin
  Lock.Enter;
  Last := GetTickCount64;
  Lock.Leave;
end;

procedure TAnalysis.Add(const Uri, Body: String);
begin
  Lock.Enter;
  Due.Values[Uri] := Body;
  Last := GetTickCount64;
  Lock.Leave;
end;

procedure TAnalysis.Execute;
var Body: String;
begin
  repeat
    Sleep(5);
    Body := '';
    Lock.Enter;
    try
      if (Due.Count > 0) and (Rest >= 0) and (GetTickCount64 >= Last + QWord(Rest)) then begin
        Body := Due.ValueFromIndex[0];
        Due.Delete(0);
      end;
    finally Lock.Leave end;
    if Body <> '' then SendText(Body);
  until False;
end;

destructor TLate.Destroy;
begin
  Pressure.Free;
  inherited;
end;

// Sleep alone is late by up to one timer interrupt, 15.6 ms.
procedure Work(Ms: Integer);
var Rate, Start, Now: Int64;
begin
  QueryPerformanceFrequency(Rate);
  QueryPerformanceCounter(Start);
  repeat
    ThreadSwitch;
    QueryPerformanceCounter(Now);
  until (Now - Start) * 1000 >= Int64(Ms) * Rate;
end;

procedure TLate.Execute;
begin
  Sleep(Delay);
  Answer(Id, Pressure);
end;

procedure Note(const S: String);
var Row: String;
begin
  if Log = nil then Exit;
  Row := S + #13#10;
  Log.WriteBuffer(Row[1], Length(Row));
end;

procedure RunIsolationPeer;
var
  Buffer: array of Byte;
  Have, Used: Integer;
  Msg, P, Doc: TJSONObject;
  Method, Uri, Other, Text, Body, Row: String;
  Id, I, Version, Sync: Integer;
  Late: TLate;
  ListBytes: Integer;
  ListShape: String;
  Held: TList<TJSONObject>;

  function NextByte: Byte;
  var Got: DWORD;
  begin
    if Used = Have then begin
      if not ReadFile(Input, Buffer[0], Length(Buffer), Got, nil) or (Got = 0) then Halt(0);
      Have := Got;
      Used := 0;
    end;
    Result := Buffer[Used];
    Inc(Used);
  end;

  function NextBody: String;
  var Header: String; Need, At, N: Integer; Got: DWORD;
  begin
    Header := '';
    repeat Header := Header + Chr(NextByte) until (Length(Header) > 3) and (Copy(Header, Length(Header) - 3, 4) = #13#10#13#10);
    Need := StrToInt(Trim(Copy(Header, 16, MaxInt)));
    SetLength(Result, Need);
    At := 0;
    while At < Need do begin
      if Used < Have then begin
        N := Have - Used;
        if N > Need - At then N := Need - At;
        Move(Buffer[Used], Result[At + 1], N);
        Inc(Used, N);
        Inc(At, N);
      end else begin
        if not ReadFile(Input, Result[At + 1], Need - At, Got, nil) or (Got = 0) then Halt(0);
        Inc(At, Got);
      end;
    end;
  end;

  function Range(Line, First, Last: Integer): TJSONObject;
  begin
    Result := TJSONObject.Create(['start', TJSONObject.Create(['line', Line, 'character', First]),
      'end', TJSONObject.Create(['line', Line, 'character', Last])]);
  end;

  procedure Reply(Value: TJSONData);
  begin
    Send(TJSONObject.Create(['jsonrpc', '2.0', 'id', Id, 'result', Value]));
  end;

  procedure Publish(const Target, Message: String; V: Integer);
  var News: TJSONObject;
  begin
    News := TJSONObject.Create(['jsonrpc', '2.0', 'method', 'textDocument/publishDiagnostics', 'params',
      TJSONObject.Create(['uri', Target, 'version', V, 'diagnostics',
        TJSONArray.Create([TJSONObject.Create(['range', Range(0, 0, 1), 'severity', 2, 'message', Message])])])]);
    if Analysis = nil then Send(News)
    else begin
      Analysis.Add(Target, News.AsJSON);
      News.Free;
    end;
  end;

  function RenameEdit(Line, First, Last: Integer): TJSONObject;
  begin
    Result := TJSONObject.Create(['range', Range(Line, First, Last), 'newText', Msg.GetPath('params.newName').AsString]);
  end;

  procedure Serve;
  var Items: TJSONArray; J: Integer;
  begin
    while Held.Count > 0 do begin
      if Held[0].Get('delay', 0) > 0 then Work(Held[0].Get('delay', 0));
      Answer(Held[0].Get('id', 0), Held[0]);
      Held[0].Free;
      Held.Delete(0);
    end;
    if Method = 'initialize' then
      Reply(TJSONObject.Create(['capabilities', TJSONObject.Create(['completionProvider', TJSONObject.Create,
        'definitionProvider', True, 'renameProvider', True, 'hoverProvider', True, 'codeActionProvider', True,
        'referencesProvider', True, 'documentSymbolProvider', True, 'signatureHelpProvider', TJSONObject.Create,
        'textDocumentSync', TJSONObject.Create(['openClose', True, 'change', Sync, 'save', True])])]))
    else if Method = 'textDocument/completion' then begin
      Items := TJSONArray.Create;
      for J := 0 to 39 do
        Items.Add(TJSONObject.Create(['label', Format('area_%.2d', [J]), 'kind', 3, 'detail', 'int', 'sortText', Format('%.2d', [J])]));
      Reply(TJSONObject.Create(['isIncomplete', False, 'items', Items]));
    end else if Method = 'textDocument/definition' then begin
      if Msg.GetPath('params.position.line').AsInteger = 98 then
        Send(TJSONObject.Create(['jsonrpc', '2.0', 'id', Id, 'error', TJSONObject.Create(['code', -32602, 'message', 'invalid position'])]))
      else Reply(TJSONObject.Create(['uri', Other, 'range', Range(0, 4, 8)]));
    end else if Method = 'textDocument/rename' then
      Reply(TJSONObject.Create(['changes', TJSONObject.Create([
        Uri, TJSONArray.Create([RenameEdit(0, 4, 8), RenameEdit(1, 20, 24)]),
        Other, TJSONArray.Create([RenameEdit(0, 4, 8)])])]))
    else if Method = 'textDocument/hover' then
      Reply(TJSONObject.Create(['contents', TJSONObject.Create(['kind', 'plaintext', 'value', 'int area(int, int)'])]))
    else if Method = 'textDocument/codeAction' then
      Reply(TJSONArray.Create([TJSONObject.Create(['title', 'Fix it', 'kind', 'quickfix', 'edit',
        TJSONObject.Create(['changes', TJSONObject.Create([Uri, TJSONArray.Create([
          TJSONObject.Create(['range', Range(0, 4, 8), 'newText', 'size'])])])])])]))
    else if (Method = 'textDocument/references') and (ListBytes > 0) then begin
      Body := '{"jsonrpc":"2.0","id":' + IntToStr(Id);
      SendText(Body + Tail(ListShape, ListBytes - Length(Body)));
    end else if Method = 'textDocument/references' then
      Reply(TJSONArray.Create([TJSONObject.Create(['uri', Other, 'range', Range(0, 4, 8)])]))
    else if Method = 'lapis/sync' then Reply(TJSONString.Create('synced'))
    else if Method = 'lapis/huge' then begin
      I := P.Get('bytes', 0);
      Body := 'Content-Length: ' + IntToStr(I) + #13#10#13#10'{"jsonrpc":"2.0","id":' + IntToStr(Id) + ',"result":["';
      WriteAll(PAnsiChar(Body), Length(Body));
      Dec(I, Length(Body) - Pos('{', Body) + 1 + 3);
      Text := StringOfChar('h', 1024 * 1024);
      while I > 0 do begin
        if I < Length(Text) then SetLength(Text, I);
        WriteAll(PAnsiChar(Text), Length(Text));
        Dec(I, Length(Text));
      end;
      WriteAll('"]}', 3);
    end else if Method = 'lapis/deep' then
      SendText('{"jsonrpc":"2.0","id":' + IntToStr(Id) + ',"result":' + StringOfChar('[', P.Get('depth', 1)) +
        StringOfChar(']', P.Get('depth', 1)) + '}')
    else if Method = 'lapis/invalid' then SendText('{"jsonrpc":"2.0","id":' + IntToStr(Id) + ',"result":[1,,]]}')
    else if Method = 'shutdown' then Reply(TJSONNull.Create)
    else if Method = 'crash' then TerminateProcess(GetCurrentProcess, 17)
    else Send(TJSONObject.Create(['jsonrpc', '2.0', 'id', Id, 'error', TJSONObject.Create(['code', -32601, 'message', 'unknown'])]));
  end;

begin
  Input := GetStdHandle(STD_INPUT_HANDLE);
  Output := GetStdHandle(STD_OUTPUT_HANDLE);
  OutLock := TCriticalSection.Create;
  Bodies := TDictionary<String, String>.Create;
  SetLength(Buffer, 65536);
  Have := 0;
  ListBytes := 0;
  Used := 0;
  Sync := StrToIntDef(SysUtils.GetEnvironmentVariable('LAPIS_PEER_SYNC'), 1);
  Rest := StrToIntDef(SysUtils.GetEnvironmentVariable('LAPIS_PEER_PAUSE'), 0);
  if Rest <> 0 then begin
    Analysis := TAnalysis.Create(True);
    Analysis.Lock := TCriticalSection.Create;
    Analysis.Due := TStringList.Create;
    Analysis.Start;
  end;
  Log := nil;
  Row := SysUtils.GetEnvironmentVariable('LAPIS_PEER_LOG');
  if Row <> '' then
    Log := TFileStream.Create(IncludeTrailingPathDelimiter(Row) + Format('%.12d-%d.log', [GetTickCount64, GetCurrentProcessId]),
      fmCreate or fmShareDenyNone);
  Held := TList<TJSONObject>.Create;
  repeat
    Msg := GetJSON(NextBody, True) as TJSONObject;
    try
      Method := Msg.Get('method', '');
      Id := Msg.Get('id', 0);
      P := nil;
      if Msg.Find('params') is TJSONObject then P := TJSONObject(Msg.Find('params'));
      Uri := '';
      Version := 0;
      if (P <> nil) and (P.Find('textDocument') is TJSONObject) then begin
        Doc := TJSONObject(P.Find('textDocument'));
        Uri := Doc.Get('uri', '');
        Version := Doc.Get('version', 0);
      end;
      I := LastDelimiter('/', Uri);
      Other := Copy(Uri, 1, I) + 'other.cpp';
      if (Id <> 0) and (Analysis <> nil) then Analysis.Request;
      if (P <> nil) and (P.Find('pressure') is TJSONObject) then begin
        Note('G ' + Method + ' #' + IntToStr(Id));
        Doc := TJSONObject(P.Find('pressure'));
        if Doc.Get('hold', False) then begin
          Held.Add(Doc.Clone as TJSONObject);
          Held.Last.Integers['id'] := Id;
        end else if Doc.Get('serial', True) then begin
          if Doc.Get('delay', 0) > 0 then Sleep(Doc.Get('delay', 0));
          Answer(Id, Doc);
        end else begin
          Late := TLate.Create(True);
          Late.FreeOnTerminate := True;
          Late.Id := Id;
          Late.Delay := Doc.Get('delay', 0);
          Late.Pressure := Doc.Clone as TJSONObject;
          Late.Start;
        end;
        Continue;
      end;
      Row := Method;
      if Method = '$/cancelRequest' then begin
        if P.Get('id', 0) >= $40000000 then Row := 'G cancel #' + IntToStr(P.Get('id', 0))
        else Row := 'cancel ' + IntToStr(P.Get('id', 0));
      end else begin
        if Id <> 0 then Row := Row + ' #' + IntToStr(Id);
        if Uri <> '' then Row := Row + ' ' + Copy(Uri, LastDelimiter('/', Uri) + 1, MaxInt);
        if Version <> 0 then Row := Row + ' v' + IntToStr(Version);
      end;
      Text := '';
      if Method = 'textDocument/didOpen' then Text := Doc.Get('text', '')
      else if Method = 'textDocument/didChange' then Text := P.GetPath('contentChanges[0].text').AsString;
      if Text <> '' then Row := Row + ' len=' + IntToStr(Length(Text));
      Note(Row);
      if Method = 'exit' then Halt(0)
      else if (Method = 'textDocument/didOpen') or (Method = 'textDocument/didChange') then
        Publish(Uri, Format('v%d len=%d', [Version, Length(Text)]), Version)
      else if Method = 'lapis/burst' then
        for I := 1 to P.Get('count', 1) do
          Publish(P.Get('uri', ''), Format('%.6d', [I]) + StringOfChar('d', P.Get('bytes', 0)), P.Get('version', 1))
      else if Method = 'lapis/references' then begin
        ListBytes := P.Get('bytes', 0);
        ListShape := P.Get('shape', 'locations');
      end else if Method = 'lapis/deaf' then Sleep(P.Get('ms', 0))
      else if Method = 'lapis/raw' then begin
        Text := P.Get('text', '');
        OutLock.Enter;
        try WriteAll(PAnsiChar(Text), Length(Text)) finally OutLock.Leave end;
      end else if Id <> 0 then Serve;
    finally Msg.Free end;
  until False;
end;

end.
