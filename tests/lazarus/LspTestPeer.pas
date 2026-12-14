// SPDX-License-Identifier: GPL-2.0-or-later
unit LspTestPeer;

{$mode delphi}{$H+}

interface

procedure RpcPeer;

implementation

uses Windows, SysUtils, Classes, StrUtils, fpjson, jsonparser;

// Local stdio peer for transport lifecycle tests. It deliberately replies to
// cancelled requests so that ignoring the late response is the client's job.
procedure RpcPeer;
var
  PipeIn, PipeOut: THandleStream;
  Header, Body, Method: String;
  Ch: AnsiChar;
  Msg: TJSONObject;
  Held, Cancelled, Version, Opens, Closes: Integer;
  Uri, Text: String;
  Incremental: Boolean;

  procedure Send(Message: TJSONObject);
  var Frame: String;
  begin
    try Frame := Message.AsJSON finally Message.Free end;
    Frame := 'Content-Length: ' + IntToStr(Length(Frame)) + #13#10#13#10 + Frame;
    PipeOut.WriteBuffer(Frame[1], Length(Frame));
  end;

  procedure Reply(Id: Integer; const Value: String);
  begin
    Send(TJSONObject.Create(['jsonrpc','2.0','id',Id,'result',Value]));
  end;

  procedure Publish(V: Integer; const Note: String);
  begin
    Send(TJSONObject.Create(['jsonrpc','2.0','method','textDocument/publishDiagnostics',
      'params',TJSONObject.Create(['uri',Uri,'version',V,'diagnostics',
      TJSONArray.Create([TJSONObject.Create(['message',Note])])])]));
  end;

  procedure Initialize;
  var Caps, Sync: TJSONObject;
  begin
    Sync := TJSONObject.Create(['openClose',True]);
    Caps := TJSONObject.Create(['definitionProvider',True,'textDocumentSync',Sync]);
    if Incremental then begin
      Caps.Add('positionEncoding','utf-8');
      Sync.Add('change',2);
      Sync.Add('save',TJSONObject.Create(['includeText',True]));
    end else begin
      Sync.Add('change',1);
      Sync.Add('save',True);
    end;
    Send(TJSONObject.Create(['jsonrpc','2.0','id',Msg.Get('id', 0),'result',
      TJSONObject.Create(['capabilities',Caps])]));
  end;

  procedure DocumentMessage;
  var Doc, Change: TJSONObject;
  begin
    Doc := Msg.GetPath('params.textDocument') as TJSONObject;
    Uri := Doc.Get('uri', '');
    if Method = 'textDocument/didOpen' then begin
      Inc(Opens);
      Version := Doc.Get('version', 0);
      Text := Doc.Get('text', '');
      Publish(Version, Format('open %d/%d v%d %s', [Opens, Closes, Version, Text]));
    end else if Method = 'textDocument/didClose' then begin
      Inc(Closes);
      Publish(Version, 'closed');
    end else if Method = 'textDocument/didChange' then begin
      Version := Doc.Get('version', 0);
      Change := Msg.GetPath('params.contentChanges[0]') as TJSONObject;
      Text := Change.Get('text', '');
      if Incremental and Assigned(Change.Find('range')) then
        Publish(Version, Format('range %d:%d-%d:%d %s', [Change.GetPath('range.start.line').AsInteger,
          Change.GetPath('range.start.character').AsInteger, Change.GetPath('range.end.line').AsInteger,
          Change.GetPath('range.end.character').AsInteger, Text]))
      else Publish(Version, Format('change v%d %s', [Version, Text]));
    end else if Method = 'textDocument/didSave' then begin
      if Incremental then Text := TJSONObject(Msg.GetPath('params')).Get('text', 'missing');
      Publish(Version, Format('save v%d %s', [Version, Text]));
    end else if Method = 'textDocument/definition' then begin
      Publish(Version - 1, 'obsolete');
      Publish(Version + 1, 'future');
      // Responses and notifications share the same FIFO. This reply is a barrier.
      Send(TJSONObject.Create(['jsonrpc','2.0','id',Msg.Get('id', 0),'result',
        TJSONObject.Create(['uri',Uri,'range',TJSONObject.Create(['start',
          TJSONObject.Create(['line',Version,'character',Length(Text)])])])]));
    end;
  end;

begin
  PipeIn := THandleStream.Create(GetStdHandle(STD_INPUT_HANDLE));
  PipeOut := THandleStream.Create(GetStdHandle(STD_OUTPUT_HANDLE));
  Incremental := ParamStr(ParamCount) = '--query-driver=lapis-incremental';
  Held := 0;
  Cancelled := 0;
  Opens := 0;
  Closes := 0;
  Version := 0;
  try
    repeat
      Header := '';
      repeat
        if PipeIn.Read(Ch, 1) <> 1 then Exit;
        Header := Header + Ch;
      until EndsStr(#13#10#13#10, Header);
      SetLength(Body, StrToInt(Trim(Copy(Header, Length('Content-Length: ') + 1, MaxInt))));
      PipeIn.ReadBuffer(Body[1], Length(Body));
      Msg := GetJSON(Body) as TJSONObject;
      try
        Method := Msg.Get('method', '');
        if Method = 'exit' then Exit
        else if Method = 'crash' then Halt(17)
        else if Method = 'initialize' then Initialize
        else if StartsStr('textDocument/', Method) then DocumentMessage
        else if Method = 'hold' then Held := Msg.Get('id', 0)
        else if Method = '$/cancelRequest' then begin
          if (Held = 0) or (Msg.GetPath('params.id').AsInteger <> Held) then Halt(18);
          Inc(Cancelled);
          Reply(Held, 'late');
        end else if Assigned(Msg.Find('id')) then
          Reply(Msg.Get('id', 0), 'cancellations=' + IntToStr(Cancelled));
      finally Msg.Free end;
    until False;
  finally
    PipeOut.Free;
    PipeIn.Free;
  end;
end;

end.
