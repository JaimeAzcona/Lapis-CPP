// SPDX-License-Identifier: GPL-2.0-or-later
unit PythonDebugRunner;
{$mode delphi}{$H+}
interface
uses Classes, SysUtils, Windows, fpjson, DapTransport, DapProtocol, PythonEnvironment;

type
  TDapMessageEvent = procedure(Message: TJSONObject) of object;
  TDapLogEvent = procedure(const Text: String) of object;
  TPythonDebugRunner = class
  private
    FWorker: TDapTransport;
    FProtocol: TDapFramer;
    FSession: TDapSession;
    FRoot, FExe, FScript: String;
    FMessage: TDapMessageEvent;
    FLog: TDapLogEvent;
    FFailed: Boolean;
    FOnTimeout: TDapTimeoutEvent;
    procedure Receive(const Bytes: String);
  public
    constructor Create(const Settings: TPythonSettings; const Script, Dir, Kit: String;
      Capture: Boolean; Message: TDapMessageEvent; Log: TDapLogEvent);
    destructor Destroy; override;
    procedure Send(const Command: String; Args: TJSONObject = nil; const Tag: String = '';
      Kind: TDapRequestKind = drRequired);
    procedure Stop;
    function Poll: Boolean;
    property Session: TDapSession read FSession;
    property OnTimeout: TDapTimeoutEvent read FOnTimeout write FOnTimeout;
    property Root: String read FRoot;
    property Exe: String read FExe;
    property Script: String read FScript;
  end;
function PythonDebugKit: String;
function DebugInterpreter(const Settings: TPythonSettings): String;

implementation
uses StrUtils, PythonPackages;

function PythonDebugKit: String;
begin
  Result := ExtractFilePath(ParamStr(0)) + 'Tools\PythonDebug\' + DebugpyVersion;
end;

function DebugInterpreter(const Settings: TPythonSettings): String;
begin
  if not SelectedPythonUsable(Settings) or not AbsolutePackagePath(Settings.Executable) then
    raise EDapError.Create('Select a valid Python interpreter in Tools > Python Interpreter.');
  Result := Settings.Executable;
end;

constructor TPythonDebugRunner.Create(const Settings: TPythonSettings; const Script, Dir, Kit: String;
  Capture: Boolean; Message: TDapMessageEvent; Log: TDapLogEvent);
var Adapter, Cmd, S, Name: String; Vars: TArray<String>;
begin
  inherited Create;
  FExe := DebugInterpreter(Settings);
  FRoot := Settings.Root;
  FScript := Script;
  FMessage := Message;
  FLog := Log;
  Adapter := IncludeTrailingPathDelimiter(Kit) + 'adapter.py';
  if not AbsolutePackagePath(Adapter) or not FileExists(Adapter) or
    not FileExists(IncludeTrailingPathDelimiter(Kit)+'debuggee.py') then
    raise EDapError.Create('Unpack the optional Lapis++ debugpy ' + DebugpyVersion + ' kit at ' + Kit);
  if not DirectoryExists(Dir) then raise EDapError.Create('Missing Python working directory. Check Execute > Parameters.');
  if not AbsolutePackagePath(Script) or not FileExists(Script) or
    not StartsText(IncludeTrailingPathDelimiter(FRoot), ExpandFileName(Script)) then
    raise EDapError.Create('Select a saved Python target under the owning project.');
  if (Pos(#0,Settings.Args)>0) or (Pos(#13,Settings.Args)>0) or (Pos(#10,Settings.Args)>0) then
    raise EDapError.Create('Invalid Python arguments. Check Execute > Parameters.');
  Vars := nil;
  if Capture then Vars := ['PYTHONIOENCODING=utf-8','PYTHONUNBUFFERED=1'];
  for S in Settings.Env do begin
    Name := Copy(S,1,Pos('=',S)-1);
    if (Trim(Name)='') or (Trim(Name)<>Name) or (Pos(#0,S)>0) then
      raise EDapError.Create('Invalid Python environment. Check Execute > Parameters.');
    Vars := Vars + [S];
  end;
  // The same Windows argument tail as TBuild.RunPython, after a fixed absolute
  // script. Only the adapter uses isolation flags. No shell or PATH lookup.
  Cmd := QuotePackageArgument(FExe) + ' -I -S -B ' + QuotePackageArgument(Adapter) +
    ' auto ' + QuotePackageArgument(FScript);
  if Settings.Args <> '' then Cmd := Cmd + ' ' + Settings.Args;
  FProtocol := TDapFramer.Create;
  FSession := TDapSession.Create(GetTickCount64);
  FWorker := TDapTransport.Create(FExe,Cmd,Dir,Vars);
  FWorker.Start;
end;

destructor TPythonDebugRunner.Destroy;
begin
  FWorker.Free;
  FSession.Free;
  FProtocol.Free;
  inherited;
end;

procedure TPythonDebugRunner.Send(const Command: String; Args: TJSONObject; const Tag: String;
  Kind: TDapRequestKind);
begin
  FWorker.Send(FSession.Request(Command,Args,GetTickCount64,Tag,Kind));
end;

procedure TPythonDebugRunner.Stop;
begin
  if FSession.State in [dsClosing,dsEnded] then Exit;
  FSession.Transition(dsClosing,GetTickCount64);
  try
    Send('disconnect',TJSONObject.Create(['terminateDebuggee',True]));
    FWorker.CloseInput;
  except FWorker.Terminate end;
end;

procedure TPythonDebugRunner.Receive(const Bytes: String);
var O: TJSONObject; Offset: Integer;
begin
  Offset := 1;
  while Offset <= Length(Bytes) do begin
    FProtocol.Feed(Copy(Bytes,Offset,32768));
    Inc(Offset,32768);
    repeat
      O := FProtocol.Pop;
      if O = nil then Break;
      try
        if FSession.State <> dsClosing then
          if O.Get('type','')='request' then FWorker.Send(FSession.Reject(O))
          else FMessage(O);
      finally O.Free end;
    until False;
  end;
end;

// The UI owns this poll. Only retire a worker after it has drained both
// output streams and verified job shutdown. A failed session is never reused.
function TPythonDebugRunner.Poll: Boolean;
var Bytes, Errors: String; Code: DWORD;
begin
  Result := FWorker.Poll(Bytes,Errors,Code);
  if Errors <> '' then FLog(RedactPackageOutput(Trim(Errors)));
  try
    if not FFailed then Receive(Bytes);
    if Result then begin
      if not FFailed and (FSession.State<>dsClosing) then FProtocol.EndOfStream;
      if FSession.State=dsClosing then FLog('Debug session stopped.')
      else if Code <> 0 then FLog('Debugger process exited with code '+UIntToStr(Code)+'.');
      FSession.Transition(dsEnded,GetTickCount64);
    end else FSession.CheckDeadline(GetTickCount64,FOnTimeout);
  except
    on E: Exception do begin
      if not FFailed then FLog('Debug session failed. '+E.Message);
      FFailed := True;
      FWorker.Terminate;
    end;
  end;
end;
end.
