{
    This file is part of Lapis++ (a fork of Embarcadero Dev-C++).

    Lapis++ is free software; you can redistribute it and/or modify
    it under the terms of the GNU General Public License as published by
    the Free Software Foundation; either version 2 of the License, or
    (at your option) any later version.

    Lapis++ is distributed in the hope that it will be useful,
    but WITHOUT ANY WARRANTY; without even the implied warranty of
    MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
    GNU General Public License for more details.
}

{ A Language Server Protocol client over a child process's stdin/stdout (JSON-RPC 2.0 with
  Content-Length framing). Nothing here touches the network.

  Threads: a reader thread parses incoming messages; a writer thread sends queued messages, so the
  UI never blocks on a pipe. Incoming messages are handed to the UI thread with TThread.Queue and
  dispatched there; public methods run on the UI thread except isolated Launch.

  Set the environment variable LAPIS_LSP_LOG to a file name to log every message (for tests). }

unit LspClient;
{$IFDEF FPC}{$mode delphi}{$H+}{$ENDIF}

interface

uses
  Windows, SysUtils, Classes,
  {$IFDEF FPC}fpjson, FpcJsonAccess, SyncObjs, Generics.Collections, LspOutbox;
  {$ELSE}System.JSON, System.SyncObjs, System.Generics.Collections;{$ENDIF}

type
  // Params belongs to the client and is freed after the call
  TLspNotificationEvent = procedure(const Method: String; Params: TJSONValue) of object;
  // Result is nil on error; it is freed after the call
  {$IFDEF FPC}
  // Return a newly allocated result, or nil with a JSON-RPC error code.
  TLspRequestHandler = function(const Method: String; Params: TJSONValue;
    out ErrorCode: Integer): TJSONValue of object;
  TLspResponseProc = procedure(Result: TJSONValue; const Error: String) of object;
  {$ELSE}
  TLspResponseProc = reference to procedure(Result: TJSONValue; const Error: String);
  TLspOutbox = TThreadedQueue<TBytes>;
  {$ENDIF}

  TLspClient = class
  private
    fProcess: TProcessInformation;
    fStdinWrite: THandle;
    fStdoutRead: THandle;
    fReader: TThread;
    fWriter: TThread;
    fOutQueue: TLspOutbox;
    fNextId: integer;
    fPending: TDictionary<integer, TLspResponseProc>;
    {$IFDEF FPC}fReplyOwners: TObjectDictionary<Integer, TObject>;{$ENDIF}
    fRunning: boolean;
    {$IFDEF FPC}
    fClosing: Boolean;
    {$ENDIF}
    {$IFDEF FPC}fOnRequest: TLspRequestHandler;{$ENDIF}
    fOnNotification: TLspNotificationEvent;
    fOnExit: TNotifyEvent;
    {$IFDEF FPC}
    procedure ShutdownReply(Value: TJSONValue; const Error: String);
    {$ENDIF}
    procedure Send(Msg: TJSONObject); // takes ownership
    procedure DispatchMessage(Msg: TJSONValue); // UI thread
    procedure ReaderDone; // UI thread
    procedure CloseHandles;
  public
    constructor Create;
    destructor Destroy; override;
    // Starts Exe with CommandLineArgs (already quoted as needed). Returns false with Error on failure.
    function Start(const Exe, CommandLineArgs, WorkDir: String; out Error: String): boolean;
    {$IFDEF FPC}
    // A launch worker owns a new client exclusively until BeginIO on the UI thread.
    function Launch(const Exe, CommandLineArgs, WorkDir: String; out Error: String): Boolean;
    procedure BeginIO;
    procedure BeginClose;
    function ReadyToFree(Force: Boolean): Boolean;
    {$ENDIF}
    // Polite shutdown (shutdown request + exit notification), then terminates the process if it is
    // still running after TimeoutMs. Safe to call more than once.
    procedure Stop(TimeoutMs: Cardinal = 2000);
    procedure Notify(const Method: String; Params: TJSONValue); // takes ownership of Params
    // Takes Params and (FPC) Owner, even when offline. Zero means not sent.
    function Request(const Method: String; Params: TJSONValue; const OnResponse: TLspResponseProc
      {$IFDEF FPC}; Owner: TObject = nil{$ENDIF}): Integer;
    // Removes the callback immediately, even if the server ignores cancellation.
    procedure Cancel(RequestId: Integer);
    property Running: boolean read fRunning;
    // Zero before launch and after teardown. Diagnostics and tests only.
    property ProcessId: DWORD read fProcess.dwProcessId;
    {$IFDEF FPC}property OnRequest: TLspRequestHandler read fOnRequest write fOnRequest;{$ENDIF}
    property OnNotification: TLspNotificationEvent read fOnNotification write fOnNotification;
    property OnExit: TNotifyEvent read fOnExit write fOnExit;
  end;

// file:///C:/a%20b/c.cpp <-> C:\a b\c.cpp
function PathToUri(const Path: String): String;
function UriToPath(const Uri: String): String;

implementation

var
  LogLock: TCriticalSection;
  LogFile: String;

procedure LogMessage(const Direction, Text: String);
var
  {$IFDEF FPC}S: TFileStream;
  Row: String;{$ELSE}S: TStreamWriter;{$ENDIF}
begin
  if LogFile = '' then
    Exit;
  LogLock.Enter;
  try
    try
      {$IFDEF FPC}
      if FileExists(LogFile) then S := TFileStream.Create(LogFile, fmOpenWrite or fmShareDenyNone)
      else S := TFileStream.Create(LogFile, fmCreate);
      try
        S.Seek(0, soEnd);
        Row := FormatDateTime('hh:nn:ss.zzz', Now) + ' ' + Direction + ' ' + Text + LineEnding;
        S.WriteBuffer(Row[1], Length(Row));
      {$ELSE}
      S := TStreamWriter.Create(LogFile, True, TEncoding.UTF8);
      try
        S.WriteLine(FormatDateTime('hh:nn:ss.zzz', Now) + ' ' + Direction + ' ' + Text);
      {$ENDIF}
      finally
        S.Free;
      end;
    except
      // logging must never break the client
    end;
  finally
    LogLock.Leave;
  end;
end;

function PathToUri(const Path: String): String;
const
  Unreserved = ['A'..'Z', 'a'..'z', '0'..'9', '-', '.', '_', '~', '/', ':'];
var
  Bytes: TBytes;
  B: Byte;
  P: String;
begin
  P := StringReplace(ExpandFileName(Path), '\', '/', [rfReplaceAll]);
  {$IFDEF FPC}Bytes := BytesOf(P);{$ELSE}Bytes := TEncoding.UTF8.GetBytes(P);{$ENDIF}
  Result := 'file:///';
  for B in Bytes do
    if (B < 128) and CharInSet(Char(B), Unreserved) then
      Result := Result + Char(B)
    else
      Result := Result + '%' + IntToHex(B, 2);
end;

function UriToPath(const Uri: String): String;
var
  S: String;
  Bytes: TBytes;
  I, N: integer;
begin
  S := Uri;
  if SameText(Copy(S, 1, 8), 'file:///') then
    Delete(S, 1, 8)
  else if SameText(Copy(S, 1, 7), 'file://') then
    Delete(S, 1, 7);
  // percent-decode as UTF-8
  SetLength(Bytes, Length(S) * 3);
  N := 0;
  I := 1;
  while I <= Length(S) do begin
    if (S[I] = '%') and (I + 2 <= Length(S)) then begin
      Bytes[N] := StrToInt('$' + Copy(S, I + 1, 2));
      Inc(N);
      Inc(I, 3);
    end else begin
      // ASCII expected in URIs; encode anything else as UTF-8 to be safe
      {$IFDEF FPC}
      Bytes[N] := Ord(S[I]);
      Inc(N);
      {$ELSE}
      var Chunk := TEncoding.UTF8.GetBytes(String(S[I]));
      Move(Chunk[0], Bytes[N], Length(Chunk));
      Inc(N, Length(Chunk));
      {$ENDIF}
      Inc(I);
    end;
  end;
  {$IFDEF FPC}
  SetLength(Result, N);
  if N > 0 then Move(Bytes[0], Result[1], N);
  {$ELSE}
  Result := TEncoding.UTF8.GetString(Bytes, 0, N);
  {$ENDIF}
  Result := StringReplace(Result, '/', '\', [rfReplaceAll]);
end;

type
  TReaderThread = class(TThread)
  private
    fClient: TLspClient;
    fHandle: THandle;
    {$IFDEF FPC}
    fInbox: TThreadList;
    procedure Deliver;
  public
    destructor Destroy; override;
    {$ENDIF}
  protected
    procedure Execute; override;
  end;

  TWriterThread = class(TThread)
  private
    fQueue: TLspOutbox;
    fHandle: THandle;
  protected
    procedure Execute; override;
  end;

{ TReaderThread }

{$IFDEF FPC}
// The reader owns all parsed values until delivery or shutdown. Removing
// callbacks alone would leak their payloads when closing a busy server.
destructor TReaderThread.Destroy;
var I: Integer;
begin
  inherited;
  with fInbox.LockList do
  try
    for I := 0 to Count - 1 do TObject(Items[I]).Free;
  finally fInbox.UnlockList end;
  fInbox.Free;
end;

procedure TReaderThread.Deliver;
var Value: TJSONValue;
begin
  with fInbox.LockList do
  try
    Value := TJSONValue(Items[0]);
    Delete(0);
  finally fInbox.UnlockList end;
  try
    if fClient.Running then fClient.DispatchMessage(Value);
  finally Value.Free end;
end;
{$ELSE}
// The procedure that hands one message to the UI thread. It must be made here, not inline in the
// reader's loop: an anonymous method captures variables, not values, so procedures queued from the
// loop would all share its last message (one dispatched twice and freed twice, another leaked) as
// soon as two messages arrive before the UI thread runs the first.
function MakeDispatch(Client: TLspClient; Value: TJSONValue): TThreadProcedure;
begin
  Result :=
    procedure
    begin
      try
        Client.DispatchMessage(Value);
      finally
        Value.Free;
      end;
    end;
end;

{$ENDIF}

procedure TReaderThread.Execute;
var
  Buf: TBytes;
  Chunk: array[0..8191] of Byte;
  Got: DWORD;
  HeaderEnd, ContentLength, I: integer;
  Header, Body, Line: String;
  Value: TJSONValue;
  Client: TLspClient;

  function FindHeaderEnd: integer;
  var
    J: integer;
  begin
    for J := 0 to Length(Buf) - 4 do
      if (Buf[J] = 13) and (Buf[J + 1] = 10) and (Buf[J + 2] = 13) and (Buf[J + 3] = 10) then
        Exit(J);
    Result := -1;
  end;

begin
  Client := fClient;
  Buf := nil;
  while not Terminated do begin
    if not ReadFile(fHandle, Chunk, SizeOf(Chunk), Got, nil) or (Got = 0) then
      Break; // pipe closed: the server exited
    I := Length(Buf);
    SetLength(Buf, I + integer(Got));
    Move(Chunk, Buf[I], Got);

    // Extract every complete message in the buffer
    while True do begin
      HeaderEnd := FindHeaderEnd;
      if HeaderEnd < 0 then
        Break;
      {$IFDEF FPC}
      SetLength(Header, HeaderEnd);
      if HeaderEnd > 0 then Move(Buf[0], Header[1], HeaderEnd);
      {$ELSE}
      Header := TEncoding.ASCII.GetString(Buf, 0, HeaderEnd);
      {$ENDIF}
      ContentLength := -1;
      for Line in Header.Split([#13, #10]) do
        if SameText(Copy(Line, 1, 15), 'Content-Length:') then
          ContentLength := StrToIntDef(Trim(Copy(Line, 16, MaxInt)), -1);
      if ContentLength < 0 then begin
        // Malformed header: drop it and resynchronise
        Buf := Copy(Buf, HeaderEnd + 4, MaxInt);
        Continue;
      end;
      if Length(Buf) < HeaderEnd + 4 + ContentLength then
        Break; // body not complete yet
      {$IFDEF FPC}
      SetLength(Body, ContentLength);
      if ContentLength > 0 then Move(Buf[HeaderEnd + 4], Body[1], ContentLength);
      {$ELSE}
      Body := TEncoding.UTF8.GetString(Buf, HeaderEnd + 4, ContentLength);
      {$ENDIF}
      Buf := Copy(Buf, HeaderEnd + 4 + ContentLength, MaxInt);
      LogMessage('<-', Body);
      {$IFDEF FPC}
      try
        Value := TJSONObject.ParseJSONValue(Body);
      except
        on E: Exception do begin
          LogMessage('invalid', E.Message);
          Continue;
        end;
      end;
      if Assigned(Value) then begin
        fInbox.Add(Value);
        Queue(Deliver);
      end;
    end;
  end;
  Queue(Client.ReaderDone);
  {$ELSE}
      Value := TJSONObject.ParseJSONValue(Body);
      if Assigned(Value) then
        TThread.Queue(Self, MakeDispatch(Client, Value));
    end;
  end;
  TThread.Queue(Self,
    procedure
    begin
      Client.ReaderDone;
    end);
  {$ENDIF}
end;

{ TWriterThread }

procedure TWriterThread.Execute;
var
  Data: TBytes;
  Written, Offset: DWORD;
begin
  while fQueue.PopItem(Data) = wrSignaled do begin
    if Length(Data) = 0 then
      Break; // stop marker
    Offset := 0;
    while Offset < DWORD(Length(Data)) do begin
      if not WriteFile(fHandle, Data[Offset], DWORD(Length(Data)) - Offset, Written, nil) then
        Exit; // pipe closed
      Inc(Offset, Written);
    end;
  end;
end;

{ TLspClient }

constructor TLspClient.Create;
begin
  inherited Create;
  fPending := TDictionary<integer, TLspResponseProc>.Create;
  {$IFDEF FPC}fOutQueue := TLspOutbox.Create;
  {$ELSE}fOutQueue := TLspOutbox.Create(1024, INFINITE, INFINITE);{$ENDIF}
  {$IFDEF FPC}fReplyOwners := TObjectDictionary<Integer, TObject>.Create([doOwnsValues]);{$ENDIF}
  fNextId := 1;
  fStdinWrite := 0;
  fStdoutRead := 0;
end;

destructor TLspClient.Destroy;
begin
  Stop(0);
  FreeAndNil(fOutQueue);
  FreeAndNil(fPending);
  {$IFDEF FPC}FreeAndNil(fReplyOwners);{$ENDIF}
  inherited;
end;

function TLspClient.Start(const Exe, CommandLineArgs, WorkDir: String; out Error: String): boolean;
{$IFDEF FPC}
begin
  if fRunning then Exit(True);
  if Assigned(fReader) then Stop(0);
  Result := Launch(Exe, CommandLineArgs, WorkDir, Error);
  if Result then BeginIO;
end;

function TLspClient.Launch(const Exe, CommandLineArgs, WorkDir: String; out Error: String): Boolean;
{$ENDIF}
var
  SA: TSecurityAttributes;
  StdinRead, StdoutWrite, NulHandle: THandle;
  SI: TStartupInfoW;
  Cmd, Dir: UnicodeString;
begin
  Result := False;
  Error := '';
  if fRunning then
    Exit(True);

  {$IFNDEF FPC}if Assigned(fReader) then Stop(0);{$ENDIF}
  SA.nLength := SizeOf(SA);
  SA.bInheritHandle := True;
  SA.lpSecurityDescriptor := nil;
  if not CreatePipe(StdinRead, fStdinWrite, @SA, 0) then begin
    Error := SysErrorMessage(GetLastError);
    Exit;
  end;
  if not CreatePipe(fStdoutRead, StdoutWrite, @SA, 0) then begin
    Error := SysErrorMessage(GetLastError);
    CloseHandle(StdinRead);
    CloseHandle(fStdinWrite);
    fStdinWrite := 0;
    Exit;
  end;
  // Our ends must not be inherited
  SetHandleInformation(fStdinWrite, HANDLE_FLAG_INHERIT, 0);
  SetHandleInformation(fStdoutRead, HANDLE_FLAG_INHERIT, 0);
  // The server's log (stderr) is discarded
  NulHandle := CreateFile('NUL', GENERIC_WRITE, FILE_SHARE_WRITE, @SA, OPEN_EXISTING, 0, 0);

  FillChar(SI, SizeOf(SI), 0);
  SI.cb := SizeOf(SI);
  SI.dwFlags := STARTF_USESTDHANDLES;
  SI.hStdInput := StdinRead;
  SI.hStdOutput := StdoutWrite;
  SI.hStdError := NulHandle;

  {$IFDEF FPC}
  Cmd := UTF8Decode('"' + Exe + '" ' + CommandLineArgs);
  Dir := UTF8Decode(WorkDir);
  {$ELSE}
  Cmd := '"' + Exe + '" ' + CommandLineArgs;
  Dir := WorkDir;
  {$ENDIF}
  UniqueString(Cmd);
  LogMessage('start', {$IFDEF FPC}UTF8Encode(Cmd){$ELSE}Cmd{$ENDIF});
  if not CreateProcessW(nil, PWideChar(Cmd), nil, nil, True, CREATE_NO_WINDOW, nil,
    PWideChar(Dir), SI, fProcess) then begin
    Error := SysErrorMessage(GetLastError);
    CloseHandle(StdinRead);
    CloseHandle(StdoutWrite);
    CloseHandle(NulHandle);
    CloseHandles;
    Exit;
  end;
  // The child has its copies now
  CloseHandle(StdinRead);
  CloseHandle(StdoutWrite);
  CloseHandle(NulHandle);

  {$IFDEF FPC}
  Result := True;
end;

procedure TLspClient.BeginIO;
begin
  fClosing := False;
  {$ENDIF}
  fReader := TReaderThread.Create(True);
  {$IFDEF FPC}TReaderThread(fReader).fInbox := TThreadList.Create;{$ENDIF}
  TReaderThread(fReader).fClient := Self;
  TReaderThread(fReader).fHandle := fStdoutRead;
  fWriter := TWriterThread.Create(True);
  TWriterThread(fWriter).fQueue := fOutQueue;
  TWriterThread(fWriter).fHandle := fStdinWrite;
  fReader.Start;
  fWriter.Start;
  fRunning := True;
  {$IFNDEF FPC}Result := True;{$ENDIF}
end;

{$IFDEF FPC}
procedure TLspClient.BeginClose;
begin
  fOnRequest := nil;
  fOnNotification := nil;
  fOnExit := nil;
  fPending.Clear;
  fReplyOwners.Clear;
  if fRunning then Request('shutdown', nil, ShutdownReply);
end;

procedure TLspClient.ShutdownReply(Value: TJSONValue; const Error: String);
begin
  Notify('exit', nil);
  fRunning := False;
end;

function CancelPipeIO(Thread: THandle): BOOL; stdcall; external 'kernel32.dll' name 'CancelSynchronousIo';

function TLspClient.ReadyToFree(Force: Boolean): Boolean;
begin
  if fProcess.hProcess = 0 then Exit(True);
  if WaitForSingleObject(fProcess.hProcess, 0) <> WAIT_OBJECT_0 then begin
    // A launch abandoned before BeginIO has no protocol connection.
    if Force or not Assigned(fReader) then TerminateProcess(fProcess.hProcess, 1);
    Exit(False);
  end;
  if Assigned(fWriter) and not fClosing then begin
    fClosing := True;
    fOutQueue.PushItem(nil);
  end;
  // Another process may still hold an inherited pipe handle.
  if Force then begin
    if Assigned(fReader) and not fReader.Finished then CancelPipeIO(fReader.Handle);
    if Assigned(fWriter) and not fWriter.Finished then CancelPipeIO(fWriter.Handle);
  end;
  Result := (not Assigned(fReader) or fReader.Finished) and
            (not Assigned(fWriter) or fWriter.Finished);
end;
{$ENDIF}

procedure TLspClient.CloseHandles;
begin
  if fStdinWrite <> 0 then
    CloseHandle(fStdinWrite);
  if fStdoutRead <> 0 then
    CloseHandle(fStdoutRead);
  fStdinWrite := 0;
  fStdoutRead := 0;
end;

procedure TLspClient.Stop(TimeoutMs: Cardinal);
var
  Shutdown: TJSONObject;
begin
  if Assigned(fWriter) then begin
    if fRunning and (TimeoutMs > 0) then begin
      // shutdown request (its answer is not awaited) and exit notification
      Shutdown := TJSONObject.Create;
      Shutdown.AddPair('jsonrpc', '2.0');
      Shutdown.AddPair('id', {$IFDEF FPC}TJSONIntegerNumber{$ELSE}TJSONNumber{$ENDIF}.Create(fNextId));
      Inc(fNextId);
      Shutdown.AddPair('method', 'shutdown');
      Send(Shutdown);
      Notify('exit', nil);
    end;
    fRunning := False;
    fOutQueue.PushItem(nil); // stop marker for the writer
    if WaitForSingleObject(fProcess.hProcess, TimeoutMs) <> WAIT_OBJECT_0 then
      TerminateProcess(fProcess.hProcess, 1);
    WaitForSingleObject(fProcess.hProcess, 5000);
    {$IFDEF FPC}
    if not fWriter.Finished then CancelPipeIO(fWriter.Handle);
    if Assigned(fReader) and not fReader.Finished then CancelPipeIO(fReader.Handle);
    {$ENDIF}
    fWriter.WaitFor;
    FreeAndNil(fWriter);
    {$IFDEF FPC}fOutQueue.Clear;{$ENDIF}
  end;
  // The pipe is closed once the process is gone, so the reader finishes
  if Assigned(fReader) then begin
    fReader.WaitFor;
    TThread.RemoveQueuedEvents(fReader); // nothing may run after the client is gone
    FreeAndNil(fReader);
  end;
  if fProcess.hProcess <> 0 then begin
    {$IFDEF FPC}
    if WaitForSingleObject(fProcess.hProcess, 0) = WAIT_TIMEOUT then
      TerminateProcess(fProcess.hProcess, 1);
    {$ENDIF}
    CloseHandle(fProcess.hProcess);
    CloseHandle(fProcess.hThread);
    FillChar(fProcess, SizeOf(fProcess), 0);
  end;
  CloseHandles;
  fPending.Clear;
  {$IFDEF FPC}fReplyOwners.Clear;{$ENDIF}
  fRunning := False;
end;

procedure TLspClient.Send(Msg: TJSONObject);
var
  Body: String;
  BodyBytes, Header, Data: TBytes;
begin
  try
    Body := Msg.ToJSON;
  finally
    Msg.Free;
  end;
  if not fRunning then
    Exit;
  LogMessage('->', Body);
  {$IFDEF FPC}
  BodyBytes := BytesOf(Body);
  Header := BytesOf('Content-Length: ' + IntToStr(Length(BodyBytes)) + #13#10#13#10);
  {$ELSE}
  BodyBytes := TEncoding.UTF8.GetBytes(Body);
  Header := TEncoding.ASCII.GetBytes('Content-Length: ' + IntToStr(Length(BodyBytes)) + #13#10#13#10);
  {$ENDIF}
  Data := Header + BodyBytes;
  fOutQueue.PushItem(Data);
end;

procedure TLspClient.Notify(const Method: String; Params: TJSONValue);
var
  Msg: TJSONObject;
begin
  Msg := TJSONObject.Create;
  Msg.AddPair('jsonrpc', '2.0');
  Msg.AddPair('method', Method);
  if Assigned(Params) then
    Msg.AddPair('params', Params);
  Send(Msg);
end;

function TLspClient.Request(const Method: String; Params: TJSONValue; const OnResponse: TLspResponseProc
      {$IFDEF FPC}; Owner: TObject = nil{$ENDIF}): Integer;
var
  Msg: TJSONObject;
begin
  if not fRunning then begin
    Params.Free;
    {$IFDEF FPC}Owner.Free;{$ENDIF}
    Exit(0);
  end;
  Result := fNextId;
  Msg := TJSONObject.Create;
  Msg.AddPair('jsonrpc', '2.0');
  Msg.AddPair('id', {$IFDEF FPC}TJSONIntegerNumber{$ELSE}TJSONNumber{$ENDIF}.Create(fNextId));
  Msg.AddPair('method', Method);
  if Assigned(Params) then
    Msg.AddPair('params', Params);
  Inc(fNextId);
  if Assigned(OnResponse) then begin
    fPending.Add(Result, OnResponse);
    {$IFDEF FPC}if Assigned(Owner) then fReplyOwners.Add(Result, Owner);{$ENDIF}
  end else begin
    {$IFDEF FPC}Owner.Free;{$ENDIF}
  end;
  Send(Msg);
end;

procedure TLspClient.Cancel(RequestId: Integer);
begin
  if not fPending.ContainsKey(RequestId) then Exit;
  fPending.Remove(RequestId);
  {$IFDEF FPC}fReplyOwners.Remove(RequestId);{$ENDIF}
  if fRunning then
    Notify('$/cancelRequest', TJSONObject.Create.AddPair('id',
      {$IFDEF FPC}TJSONIntegerNumber{$ELSE}TJSONNumber{$ENDIF}.Create(RequestId)));
end;

procedure TLspClient.DispatchMessage(Msg: TJSONValue);
var
  Obj: TJSONObject;
  IdValue, Params, Res, Err: TJSONValue;
  Method, ErrText: String;
  Id: integer;
  Handler: TLspResponseProc;
  {$IFDEF FPC}Owner: TObject; Code: Integer;{$ENDIF}
  Reply: TJSONObject;
begin
  if not (Msg is TJSONObject) then
    Exit;
  Obj := TJSONObject(Msg);
  IdValue := Obj.GetValue('id');
  Method := '';
  Obj.TryGetValue<String>('method', Method);

  if Method <> '' then begin
    if Assigned(IdValue) then begin
      // Preserve the server's ID type. Server IDs are separate from fPending.
      Reply := TJSONObject.Create;
      Reply.AddPair('jsonrpc', '2.0');
      Reply.AddPair('id', IdValue.Clone as TJSONValue);
      {$IFDEF FPC}
      Code := -32601;
      Res := nil;
      if Assigned(fOnRequest) then begin
        try
          Res := fOnRequest(Method, Obj.GetValue('params'), Code);
        except
          on E: Exception do Code := -32603;
        end;
      end;
      if Assigned(Res) then Reply.Add('result', Res)
      else begin
        case Code of
          -32601: ErrText := 'Method not found';
          -32602: ErrText := 'Invalid params';
          else begin Code := -32603; ErrText := 'Internal error' end;
        end;
        Reply.Add('error', TJSONObject.Create(['code',Code,'message',ErrText]));
      end;
      {$ELSE}
      Reply.AddPair('result', TJSONNull.Create);
      {$ENDIF}
      Send(Reply);
    end else if Assigned(fOnNotification) then begin
      Params := Obj.GetValue('params');
      fOnNotification(Method, Params);
    end;
    Exit;
  end;

  // A response to one of our requests
  if Assigned(IdValue) and (IdValue is TJSONNumber) then begin
    {$IFDEF FPC}Id := IdValue.AsInteger;{$ELSE}Id := TJSONNumber(IdValue).AsInt;{$ENDIF}
    if fPending.TryGetValue(Id, Handler) then begin
      fPending.Remove(Id);
      {$IFDEF FPC}
      // A callback can pump messages. EOF must not free its receiver mid-call.
      Owner := fReplyOwners.ExtractPair(Id).Value;
      try
      {$ENDIF}
      Res := Obj.GetValue('result');
      Err := Obj.GetValue('error');
      ErrText := '';
      if Assigned(Err) then begin
        if not (Err.TryGetValue<String>('message', ErrText)) then
          ErrText := Err.ToJSON;
        Handler(nil, ErrText);
      end else
        Handler(Res, '');
      {$IFDEF FPC}finally Owner.Free end;{$ENDIF}
    end;
  end;
end;

procedure TLspClient.ReaderDone;
begin
  if not fRunning then Exit;
  fRunning := False;
  fPending.Clear;
  {$IFDEF FPC}fReplyOwners.Clear;{$ENDIF}
  if Assigned(fOnExit) then
    fOnExit(Self);
end;

initialization
  LogLock := TCriticalSection.Create;
  LogFile := GetEnvironmentVariable('LAPIS_LSP_LOG');

finalization
  FreeAndNil(LogLock);

end.
