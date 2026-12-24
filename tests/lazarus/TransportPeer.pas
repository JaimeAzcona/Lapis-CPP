// SPDX-License-Identifier: GPL-2.0-or-later
// Scripted stdio language server for TransportTests. The test program starts
// itself again as this peer, and the peer starts it again as a grandchild that
// inherits the pipes.
//
// Notifications:
//   t/raw {text}          written exactly as given
//   t/burst {text,count}  the body count times; "#" becomes its number (6 digits)
//   t/big {total,id,lead,last,note}  one body of total bytes. "lead" bytes stand
//                         before the ID, "last" puts the ID behind the result,
//                         "note" makes it a notification
//   t/deaf {ms}           read nothing for so long
//   t/busy {ms,how}       read nothing for so long and work meanwhile: "burn" uses the
//                         processor, "files" reads a file now and then, "notes"
//                         writes notifications
//   t/heavy {bytes}       the next textDocument request gets a valid answer
//                         of about that size with its ID last
//   t/error               the next textDocument request gets an error
//   t/gate {name}         read nothing until this event is set
//   t/slow {piece,ms}     from now on read piece bytes, then pause ms
//   t/spawn {ms,chatty,output}  start a grandchild, which writes if chatty and
//                         gets only the output pipe with "output"
//   t/launch              start this server again on the same pipes and exit
//   t/closeinput {ms}     close the input, live on for ms, then exit
//   t/pad                 ignored without being parsed
// A definition at line 98 (zero-based) gets a malformed reply with its ID last.
// A definition or references at line 97 gets none.
// Requests: t/sync answers "synced", t/mute never answers, t/text {name} answers
// with the text of that document, or null, t/items {kind,bytes}
// answers with items of a real server's shape and their number.
// Any message with params.pressure is a graph request: {total, last, garble,
// delay, mute, items, crash}. garble breaks the body so that nobody can own it.
// crash ends the server after so many bytes of it.
// TRANSPORT_LOG names a folder for one log per process. TRANSPORT_DEAF=1: the
// server answers initialize and then never reads again. TRANSPORT_FIRST is
// written before the answer to initialize.
unit TransportPeer;

{$mode delphi}{$H+}

interface

const MiB = 1024 * 1024;

procedure RunTransportPeer;
procedure RunGrandchild(Chatty: Boolean; Ms: Integer);
// Items as clangd writes them, about Size bytes, joined by commas.
function RealItems(const Kind: String; Size: Integer; out Count: Integer): String;
function Framed(const Body: String): String;

implementation

uses Windows, SysUtils, Classes, fpjson, jsonparser;

var
  Input, Output: THandle;
  Log: TFileStream;
  Piece, Pause, Taken: Integer; // of t/slow
  Heavy: Integer;
  Refusing: Boolean;

function Framed(const Body: String): String;
begin
  Result := 'Content-Length: ' + IntToStr(Length(Body)) + #13#10#13#10 + Body;
end;

function RealItems(const Kind: String; Size: Integer; out Count: Integer): String;
var B: TStringBuilder; S: String; I: Integer;
begin
  B := TStringBuilder.Create(Size + 1024);
  try
    I := 0;
    repeat
      if Kind = 'location' then
        S := Format('{"uri":"file:///C:/Users/me/project/src/module%d.cpp","range":{"start":{"line":%d,"character":4},' +
          '"end":{"line":%d,"character":14}}}', [I mod 50, I, I])
      else if Kind = 'diagnostic' then
        S := Format('{"code":"undeclared_var_use","message":"Use of undeclared identifier ''value%d''","range":{"end":' +
          '{"character":9,"line":%d},"start":{"character":4,"line":%d}},"relatedInformation":[],"severity":1,"source":"clang"}', [I, I, I])
      else if Kind = 'completion' then
        S := Format('{"detail":"int","documentation":{"kind":"plaintext","value":"From <vector>"},"filterText":"name%d",' +
          '"insertText":"name%d","insertTextFormat":1,"kind":3,"label":" name%d(int a, int b)","score":0.8,"sortText":"40c0%d",' +
          '"textEdit":{"newText":"name%d","range":{"end":{"character":9,"line":7},"start":{"character":4,"line":7}}}}', [I, I, I, I, I])
      else if Kind = 'number' then S := '1'
      else if Kind = 'object' then S := '{}'
      else if Kind = 'member' then S := '{"":0}' // the most memory for its text
      else S := '"' + StringOfChar('x', 60000) + '"';
      if I > 0 then B.Append(',');
      B.Append(S);
      Inc(I);
    until B.Length >= Size;
    Count := I;
    Result := B.ToString;
  finally B.Free end;
end;

procedure WriteAll(const S: String);
var At: Integer; Done: DWORD;
begin
  At := 1;
  while At <= Length(S) do begin
    if not WriteFile(Output, S[At], Length(S) - At + 1, Done, nil) then Halt(0);
    Inc(At, Done);
  end;
end;

procedure Fill(Count: Int64);
var Block: String;
begin
  Block := StringOfChar('p', MiB);
  while Count > 0 do begin
    if Count < Length(Block) then SetLength(Block, Count);
    WriteAll(Block);
    Dec(Count, Length(Block));
  end;
end;

procedure Big(Total: Int64; const First, Last: String);
begin
  WriteAll('Content-Length: ' + IntToStr(Total) + #13#10#13#10 + First);
  Fill(Total - Length(First) - Length(Last));
  WriteAll(Last);
end;

procedure RunGrandchild(Chatty: Boolean; Ms: Integer);
var Stop: QWord; N: Integer;
begin
  if not Chatty then begin Sleep(Ms); Exit end;
  Output := GetStdHandle(STD_OUTPUT_HANDLE);
  Stop := GetTickCount64 + QWord(Ms);
  N := 0;
  while GetTickCount64 < Stop do begin
    Inc(N);
    WriteAll(Framed('{"jsonrpc":"2.0","method":"chatter","params":{"n":' + IntToStr(N) + '}}'));
  end;
end;

procedure Spawn(const Arguments: String; OnlyOutput: Boolean = False);
var SI: TStartupInfoA; PI: TProcessInformation; Command: String;
begin
  SI := Default(TStartupInfoA);
  SI.cb := SizeOf(SI);
  SI.dwFlags := STARTF_USESTDHANDLES;
  if OnlyOutput then SetHandleInformation(Input, HANDLE_FLAG_INHERIT, 0) else SI.hStdInput := Input;
  SI.hStdOutput := Output;
  SI.hStdError := GetStdHandle(STD_ERROR_HANDLE);
  Command := '"' + ParamStr(0) + '" ' + Arguments;
  UniqueString(Command);
  if CreateProcessA(nil, PChar(Command), nil, nil, True, CREATE_NO_WINDOW, nil, nil, SI, PI) then begin
    CloseHandle(PI.hProcess);
    CloseHandle(PI.hThread);
  end;
end;

procedure Occupy(Ms: Integer; const How: String);
var Stop: QWord; Source: TFileStream; Block: array of Byte;
begin
  Stop := GetTickCount64 + QWord(Ms);
  SetLength(Block, 65536);
  while GetTickCount64 < Stop do
    if How = 'notes' then begin
      WriteAll(Framed('{"jsonrpc":"2.0","method":"busy","params":{}}'));
      Sleep(50);
    end else if How = 'files' then begin
      Source := TFileStream.Create(ParamStr(0), fmOpenRead or fmShareDenyNone);
      try Source.Read(Block[0], Length(Block)) finally Source.Free end;
      Sleep(50);
    end;
end;

procedure Note(const S: String);
var Row: String;
begin
  if Log = nil then Exit;
  Row := S + #10;
  Log.WriteBuffer(Row[1], Length(Row));
end;

procedure RunTransportPeer;
var
  Buffer: array of Byte;
  Have, Used, Id, I, Count: Integer;
  Msg, P, Doc: TJSONObject;
  Body, Method, Uri, Text, Row: String;
  Gate: THandle;
  Texts: TStringList; // name=text

  function Take(var Into; Most: Integer): Integer;
  var Got: DWORD;
  begin
    if (Piece > 0) and (Taken >= Piece) then begin
      Sleep(Pause);
      Taken := 0;
    end;
    if (Piece > 0) and (Most > Piece) then Most := Piece;
    if not ReadFile(Input, Into, Most, Got, nil) or (Got = 0) then Halt(0);
    Inc(Taken, Got);
    Result := Got;
  end;

  function NextByte: Char;
  begin
    if Used = Have then begin
      Have := Take(Buffer[0], Length(Buffer));
      Used := 0;
    end;
    Result := Chr(Buffer[Used]);
    Inc(Used);
  end;

  function NextBody: String;
  var Header: String; Need, At, N: Integer;
  begin
    Header := '';
    repeat Header := Header + NextByte until (Length(Header) > 3) and (Copy(Header, Length(Header) - 3, 4) = #13#10#13#10);
    Need := StrToInt(Trim(Copy(Header, 16, MaxInt)));
    SetLength(Result, Need);
    At := 0;
    while At < Need do begin
      N := Have - Used;
      if N > 0 then begin
        if N > Need - At then N := Need - At;
        Move(Buffer[Used], Result[At + 1], N);
        Inc(Used, N);
      end else N := Take(Result[At + 1], Need - At);
      Inc(At, N);
    end;
  end;

  function Get(const Name: String; Fallback: Integer): Integer;
  begin
    if P = nil then Result := Fallback else Result := P.Get(Name, Fallback);
  end;

  procedure Answer(const Value: String);
  begin
    WriteAll(Framed('{"jsonrpc":"2.0","id":' + IntToStr(Id) + ',"result":' + Value + '}'));
  end;

  procedure Publish(Version, Size: Integer);
  begin
    WriteAll(Framed(Format('{"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":%s,"version":%d,' +
      '"diagnostics":[{"range":{"start":{"line":0,"character":0},"end":{"line":0,"character":1}},"severity":2,"message":"v%d len=%d"}]}}',
      [AnsiQuotedStr(Uri, '"'), Version, Version, Size])));
  end;

  procedure Pressure(G: TJSONObject);
  var Garble: String; N: Integer;
  begin
    if G.Get('delay', 0) > 0 then Sleep(G.Get('delay', 0));
    if G.Get('mute', False) then Exit;
    if G.Find('crash') <> nil then begin
      WriteAll('Content-Length: ' + IntToStr(G.Get('total', 200)) + #13#10#13#10'{"jsonrpc":"2.0","id":' + IntToStr(Id) + ',"result":["');
      Fill(G.Get('crash', 0));
      TerminateProcess(GetCurrentProcess, 3);
    end;
    Garble := G.Get('garble', '');
    if Garble = 'malformed' then WriteAll(Framed('{"jsonrpc":"2.0","result":[1,,],"id":' + IntToStr(Id) + '}'))
    else if Garble = 'deep' then
      WriteAll(Framed('{"jsonrpc":"2.0","result":' + StringOfChar('[', 700) + StringOfChar(']', 700) + ',"id":' + IntToStr(Id) + '}'))
    else if Garble = 'truncated' then WriteAll(Framed('{"jsonrpc":"2.0","result":[1,2'))
    else if G.Get('items', 0) > 0 then Answer('[' + RealItems('location', G.Get('items', 0), N) + ']')
    else if G.Get('last', False) then
      Big(G.Get('total', 200), '{"jsonrpc":"2.0","result":["', '"],"id":' + IntToStr(Id) + '}')
    else Big(G.Get('total', 200), '{"jsonrpc":"2.0","id":' + IntToStr(Id) + ',"result":["', '"]}');
  end;

  procedure Weighty;
  var Value, S: String; J: Integer; B: TStringBuilder;
  begin
    if Method = 'textDocument/hover' then Value := '{"contents":{"kind":"plaintext","value":"' + StringOfChar('h', Heavy) + '"}}'
    else if Method = 'textDocument/completion' then Value := '{"isIncomplete":false,"items":[' + RealItems('completion', Heavy, J) + ']}'
    else if Method = 'textDocument/rename' then begin
      B := TStringBuilder.Create(Heavy + 1000);
      try
        J := 0;
        while B.Length < Heavy do begin
          S := Format('{"range":{"start":{"line":%d,"character":0},"end":{"line":%d,"character":1}},"newText":"z"}', [J, J]);
          if J > 0 then B.Append(',');
          B.Append(S);
          Inc(J);
        end;
        Value := '{"changes":{' + AnsiQuotedStr(Uri, '"') + ':[' + B.ToString + ']}}';
      finally B.Free end;
    end else Value := '[' + RealItems('location', Heavy, J) + ']';
    Heavy := 0;
    WriteAll(Framed('{"jsonrpc":"2.0","result":' + Value + ',"id":' + IntToStr(Id) + '}'));
  end;

  procedure Serve;
  var Sync: String; J: Integer;
  begin
    if Refusing and (Pos('textDocument/', Method) = 1) then begin
      Refusing := False;
      WriteAll(Framed('{"jsonrpc":"2.0","id":' + IntToStr(Id) + ',"error":{"code":-32603,"message":"the peer refuses"}}'));
      Exit;
    end;
    if (Heavy > 0) and (Pos('textDocument/', Method) = 1) then begin
      Weighty;
      Exit;
    end;
    if Method = 'initialize' then begin
      Sync := SysUtils.GetEnvironmentVariable('TRANSPORT_SYNC');
      if Sync = '' then Sync := '1';
      WriteAll(SysUtils.GetEnvironmentVariable('TRANSPORT_FIRST'));
      Answer('{"capabilities":{"definitionProvider":true,"completionProvider":{},"referencesProvider":true,"renameProvider":true,"codeActionProvider":true,' +
        '"workspaceSymbolProvider":true,"documentSymbolProvider":true,"hoverProvider":true,' +
        '"textDocumentSync":{"openClose":true,"change":' + Sync + ',"save":true}}}');
      if SysUtils.GetEnvironmentVariable('TRANSPORT_DEAF') = '1' then Sleep(INFINITE);
    end else if Method = 't/sync' then Answer('"synced"')
    else if Method = 't/text' then begin
      if Texts.IndexOfName(P.Get('name', '')) < 0 then Answer('null')
      else Answer('"' + StringToJSONString(Texts.Values[P.Get('name', '')]) + '"');
    end else if Method = 't/mute' then
    else if Method = 't/items' then begin
      Text := RealItems(P.Get('kind', 'location'), Get('bytes', 1000), J);
      Answer('{"count":' + IntToStr(J) + ',"items":[' + Text + ']}');
    end else if ((Method = 'textDocument/definition') or (Method = 'textDocument/references')) and
       (P.GetPath('position.line').AsInteger = 97) then
    else if (Method = 'textDocument/definition') and (P.GetPath('position.line').AsInteger = 98) then
      WriteAll(Framed('{"jsonrpc":"2.0","result":[1,,],"id":' + IntToStr(Id) + '}'))
    else if (Method = 'textDocument/definition') or (Method = 'textDocument/references') then begin
      Row := '{"uri":' + AnsiQuotedStr(Uri, '"') + ',"range":{"start":{"line":6,"character":2},"end":{"line":6,"character":4}}}';
      Answer('[' + Row + ']');
    end else if Method = 'textDocument/rename' then
      Answer('{"changes":{' + AnsiQuotedStr(Uri, '"') + ':[{"range":{"start":{"line":0,"character":0},' +
        '"end":{"line":0,"character":1}},"newText":"z"}]}}')
    else if (Method = 'textDocument/codeAction') or (Method = 'workspace/symbol') or (Method = 'textDocument/documentSymbol') then Answer('[]')
    else Answer('null');
  end;

begin
  Input := GetStdHandle(STD_INPUT_HANDLE);
  Output := GetStdHandle(STD_OUTPUT_HANDLE);
  SetLength(Buffer, 65536);
  Have := 0;
  Used := 0;
  Log := nil;
  Texts := TStringList.Create;
  Row := SysUtils.GetEnvironmentVariable('TRANSPORT_LOG');
  if Row <> '' then
    Log := TFileStream.Create(IncludeTrailingPathDelimiter(Row) + Format('%.12d-%d.log', [GetTickCount64, GetCurrentProcessId]),
      fmCreate or fmShareDenyNone);
  repeat
    Body := NextBody;
    if Pos('"t/pad"', Copy(Body, 1, 80)) > 0 then Continue;
    Msg := GetJSON(Body, True) as TJSONObject;
    try
      Body := '';
      Method := Msg.Get('method', '');
      Id := Msg.Get('id', 0);
      P := nil;
      if Msg.Find('params') is TJSONObject then P := TJSONObject(Msg.Find('params'));
      Uri := '';
      Doc := nil;
      if (P <> nil) and (P.Find('textDocument') is TJSONObject) then begin
        Doc := TJSONObject(P.Find('textDocument'));
        Uri := Doc.Get('uri', '');
      end;
      if (P <> nil) and (P.Find('pressure') is TJSONObject) then begin
        Note('G ' + Method + ' #' + IntToStr(Id));
        Pressure(TJSONObject(P.Find('pressure')));
        Continue;
      end;
      Row := Method;
      if Id <> 0 then Row := Row + ' #' + IntToStr(Id);
      if Method = '$/cancelRequest' then Row := 'cancel #' + IntToStr(Get('id', 0));
      if Uri <> '' then Row := Row + ' ' + Copy(Uri, LastDelimiter('/', Uri) + 1, MaxInt);
      if (Method = 'textDocument/didOpen') or (Method = 'textDocument/didChange') then begin
        if Method = 'textDocument/didOpen' then Text := Doc.Get('text', '')
        else Text := P.GetPath('contentChanges[0].text').AsString;
        Method := Copy(Uri, LastDelimiter('/', Uri) + 1, MaxInt);
        if Texts.IndexOfName(Method) >= 0 then Texts.Delete(Texts.IndexOfName(Method));
        Texts.Add(Method + '=' + Text);
        Method := Msg.Get('method', '');
        // Its end tells the versions of one text apart.
        Row := Row + Format(' v%d len=%d end=%s', [Doc.Get('version', 0), Length(Text), Copy(Text, Length(Text) - 19, 20)]);
      end;
      Note(Row);
      if Method = '' then // the answer to a request of this server
        Note('answer #' + IntToStr(Id) + ' ' + Msg.FormatJSON([foSingleLineArray, foSingleLineObject]))
      else if Method = 'exit' then Halt(0)
      else if (Method = 'textDocument/didOpen') or (Method = 'textDocument/didChange') then Publish(Doc.Get('version', 0), Length(Text))
      else if Method = 't/raw' then WriteAll(P.Get('text', ''))
      else if Method = 't/burst' then begin
        Text := P.Get('text', '');
        Count := Get('count', 1);
        for I := 1 to Count do WriteAll(Framed(StringReplace(Text, '#', Format('%.6d', [I]), [])));
      end else if Method = 't/big' then begin
        if P.Get('note', False) then Big(P.Get('total', Int64(0)), '{"jsonrpc":"2.0","method":"big","params":["', '"]}')
        else if P.Get('last', False) then
          Big(P.Get('total', Int64(0)), '{"jsonrpc":"2.0","result":["', '"],"id":' + IntToStr(Get('id', 0)) + '}')
        else Big(P.Get('total', Int64(0)), '{"jsonrpc":"2.0","x":"' + StringOfChar('x', Get('lead', 0)) + '","id":' +
          IntToStr(Get('id', 0)) + ',"result":["', '"]}');
      end else if Method = 't/deaf' then Sleep(Get('ms', 0))
      else if Method = 't/busy' then Occupy(Get('ms', 0), P.Get('how', 'burn'))
      else if Method = 't/error' then Refusing := True
      else if Method = 't/heavy' then Heavy := Get('bytes', 0)
      else if Method = 't/gate' then begin
        Gate := CreateEvent(nil, True, False, PChar(P.Get('name', '')));
        WaitForSingleObject(Gate, 20000);
        CloseHandle(Gate);
      end else if Method = 't/slow' then begin
        Piece := Get('piece', 0);
        Pause := Get('ms', 0);
        Taken := 0;
      end else if Method = 't/spawn' then Spawn('--transport-grandchild ' +
        IntToStr(Ord(P.Get('chatty', False))) + ' ' + IntToStr(Get('ms', 0)), P.Get('output', False))
      else if Method = 't/launch' then begin
        Spawn('--transport-peer');
        Halt(0);
      end
      else if Method = 't/closeinput' then begin
        CloseHandle(Input);
        Sleep(Get('ms', 0));
        Halt(0);
      end else if Id <> 0 then Serve;
    finally Msg.Free end;
  until False;
end;

end.
