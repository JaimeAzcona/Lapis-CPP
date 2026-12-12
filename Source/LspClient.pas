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
  dispatched there; all public methods must be called from the UI thread.

  Set the environment variable LAPIS_LSP_LOG to a file name to log every message (for tests). }

unit LspClient;

interface

uses
  Windows, SysUtils, Classes, System.JSON, System.SyncObjs, System.Generics.Collections;

type
  // Params belongs to the client and is freed after the call
  TLspNotificationEvent = procedure(const Method: String; Params: TJSONValue) of object;
  // Result is nil on error; it is freed after the call
  TLspResponseProc = reference to procedure(Result: TJSONValue; const Error: String);

  TLspClient = class
  private
    fProcess: TProcessInformation;
    fStdinWrite: THandle;
    fStdoutRead: THandle;
    fReader: TThread;
    fWriter: TThread;
    fOutQueue: TThreadedQueue<TBytes>;
    fNextId: integer;
    fPending: TDictionary<integer, TLspResponseProc>;
    fRunning: boolean;
    fOnNotification: TLspNotificationEvent;
    fOnExit: TNotifyEvent;
    procedure Send(Msg: TJSONObject); // takes ownership
    procedure DispatchMessage(Msg: TJSONValue); // UI thread
    procedure ReaderDone; // UI thread
    procedure CloseHandles;
  public
    constructor Create;
    destructor Destroy; override;
    // Starts Exe with CommandLineArgs (already quoted as needed). Returns false with Error on failure.
    function Start(const Exe, CommandLineArgs, WorkDir: String; out Error: String): boolean;
    // Polite shutdown (shutdown request + exit notification), then terminates the process if it is
    // still running after TimeoutMs. Safe to call more than once.
    procedure Stop(TimeoutMs: Cardinal = 2000);
    procedure Notify(const Method: String; Params: TJSONValue); // takes ownership of Params
    procedure Request(const Method: String; Params: TJSONValue; const OnResponse: TLspResponseProc);
    property Running: boolean read fRunning;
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
  S: TStreamWriter;
begin
  if LogFile = '' then
    Exit;
  LogLock.Enter;
  try
    try
      S := TStreamWriter.Create(LogFile, True, TEncoding.UTF8);
      try
        S.WriteLine(FormatDateTime('hh:nn:ss.zzz', Now) + ' ' + Direction + ' ' + Text);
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
  Bytes := TEncoding.UTF8.GetBytes(P);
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
      var Chunk := TEncoding.UTF8.GetBytes(String(S[I]));
      Move(Chunk[0], Bytes[N], Length(Chunk));
      Inc(N, Length(Chunk));
      Inc(I);
    end;
  end;
  Result := TEncoding.UTF8.GetString(Bytes, 0, N);
  Result := StringReplace(Result, '/', '\', [rfReplaceAll]);
end;

type
  TReaderThread = class(TThread)
  private
    fClient: TLspClient;
    fHandle: THandle;
  protected
    procedure Execute; override;
  end;

  TWriterThread = class(TThread)
  private
    fQueue: TThreadedQueue<TBytes>;
    fHandle: THandle;
  protected
    procedure Execute; override;
  end;

{ TReaderThread }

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

procedure TReaderThread.Execute;
var
  Buf: TBytes;
  Chunk: array[0..8191] of Byte;
  Got: DWORD;
  HeaderEnd, ContentLength, I: integer;
  Header, Body: String;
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
      Header := TEncoding.ASCII.GetString(Buf, 0, HeaderEnd);
      ContentLength := -1;
      for var Line in Header.Split([#13#10]) do
        if SameText(Copy(Line, 1, 15), 'Content-Length:') then
          ContentLength := StrToIntDef(Trim(Copy(Line, 16, MaxInt)), -1);
      if ContentLength < 0 then begin
        // Malformed header: drop it and resynchronise
        Buf := Copy(Buf, HeaderEnd + 4, MaxInt);
        Continue;
      end;
      if Length(Buf) < HeaderEnd + 4 + ContentLength then
        Break; // body not complete yet
      Body := TEncoding.UTF8.GetString(Buf, HeaderEnd + 4, ContentLength);
      Buf := Copy(Buf, HeaderEnd + 4 + ContentLength, MaxInt);
      LogMessage('<-', Body);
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
  fOutQueue := TThreadedQueue<TBytes>.Create(1024, INFINITE, INFINITE);
  fNextId := 1;
  fStdinWrite := 0;
  fStdoutRead := 0;
end;

destructor TLspClient.Destroy;
begin
  Stop(0);
  FreeAndNil(fOutQueue);
  FreeAndNil(fPending);
  inherited;
end;

function TLspClient.Start(const Exe, CommandLineArgs, WorkDir: String; out Error: String): boolean;
var
  SA: TSecurityAttributes;
  StdinRead, StdoutWrite, NulHandle: THandle;
  SI: TStartupInfo;
  Cmd: String;
begin
  Result := False;
  Error := '';
  if fRunning then
    Exit(True);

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

  Cmd := '"' + Exe + '" ' + CommandLineArgs;
  UniqueString(Cmd);
  LogMessage('start', Cmd);
  if not CreateProcess(nil, PChar(Cmd), nil, nil, True, CREATE_NO_WINDOW, nil,
    PChar(WorkDir), SI, fProcess) then begin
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

  fReader := TReaderThread.Create(True);
  TReaderThread(fReader).fClient := Self;
  TReaderThread(fReader).fHandle := fStdoutRead;
  fWriter := TWriterThread.Create(True);
  TWriterThread(fWriter).fQueue := fOutQueue;
  TWriterThread(fWriter).fHandle := fStdinWrite;
  fReader.Start;
  fWriter.Start;
  fRunning := True;
  Result := True;
end;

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
      Shutdown.AddPair('id', TJSONNumber.Create(fNextId));
      Inc(fNextId);
      Shutdown.AddPair('method', 'shutdown');
      Send(Shutdown);
      Notify('exit', nil);
    end;
    fOutQueue.PushItem(nil); // stop marker for the writer
    if WaitForSingleObject(fProcess.hProcess, TimeoutMs) <> WAIT_OBJECT_0 then
      TerminateProcess(fProcess.hProcess, 1);
    WaitForSingleObject(fProcess.hProcess, 5000);
    fWriter.WaitFor;
    FreeAndNil(fWriter);
  end;
  // The pipe is closed once the process is gone, so the reader finishes
  if Assigned(fReader) then begin
    fReader.WaitFor;
    TThread.RemoveQueuedEvents(fReader); // nothing may run after the client is gone
    FreeAndNil(fReader);
  end;
  if fProcess.hProcess <> 0 then begin
    CloseHandle(fProcess.hProcess);
    CloseHandle(fProcess.hThread);
    FillChar(fProcess, SizeOf(fProcess), 0);
  end;
  CloseHandles;
  fPending.Clear;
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
  if not fRunning and not Assigned(fWriter) then
    Exit;
  LogMessage('->', Body);
  BodyBytes := TEncoding.UTF8.GetBytes(Body);
  Header := TEncoding.ASCII.GetBytes('Content-Length: ' + IntToStr(Length(BodyBytes)) + #13#10#13#10);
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

procedure TLspClient.Request(const Method: String; Params: TJSONValue; const OnResponse: TLspResponseProc);
var
  Msg: TJSONObject;
begin
  Msg := TJSONObject.Create;
  Msg.AddPair('jsonrpc', '2.0');
  Msg.AddPair('id', TJSONNumber.Create(fNextId));
  Msg.AddPair('method', Method);
  if Assigned(Params) then
    Msg.AddPair('params', Params);
  if Assigned(OnResponse) then
    fPending.Add(fNextId, OnResponse);
  Inc(fNextId);
  Send(Msg);
end;

procedure TLspClient.DispatchMessage(Msg: TJSONValue);
var
  Obj: TJSONObject;
  IdValue, Params, Res, Err: TJSONValue;
  Method, ErrText: String;
  Id: integer;
  Handler: TLspResponseProc;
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
      // A request from the server (e.g. window/workDoneProgress/create): answer with an empty result
      Reply := TJSONObject.Create;
      Reply.AddPair('jsonrpc', '2.0');
      Reply.AddPair('id', IdValue.Clone as TJSONValue);
      Reply.AddPair('result', TJSONNull.Create);
      Send(Reply);
    end else if Assigned(fOnNotification) then begin
      Params := Obj.GetValue('params');
      fOnNotification(Method, Params);
    end;
    Exit;
  end;

  // A response to one of our requests
  if Assigned(IdValue) and (IdValue is TJSONNumber) then begin
    Id := TJSONNumber(IdValue).AsInt;
    if fPending.TryGetValue(Id, Handler) then begin
      fPending.Remove(Id);
      Res := Obj.GetValue('result');
      Err := Obj.GetValue('error');
      ErrText := '';
      if Assigned(Err) then begin
        if not Err.TryGetValue<String>('message', ErrText) then
          ErrText := Err.ToJSON;
        Handler(nil, ErrText);
      end else
        Handler(Res, '');
    end;
  end;
end;

procedure TLspClient.ReaderDone;
begin
  fRunning := False;
  if Assigned(fOnExit) then
    fOnExit(Self);
end;

initialization
  LogLock := TCriticalSection.Create;
  LogFile := GetEnvironmentVariable('LAPIS_LSP_LOG');

finalization
  FreeAndNil(LogLock);

end.
