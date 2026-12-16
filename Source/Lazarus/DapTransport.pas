// SPDX-License-Identifier: GPL-2.0-or-later
// One owner per session. No worker callback holds an LCL pointer.
unit DapTransport;
{$mode delphi}{$H+}
interface
uses Classes, SysUtils, Windows, DapProtocol;

type
  TDapTransport = class(TThread)
  private
    FLock: TRTLCriticalSection;
    FExe, FCommand, FCwd, FRead, FWrite, FErrors: String;
    FEnv: TArray<String>;
    FWake, FInput: THandle;
    FClosing, FDone: Boolean;
    FExit: DWORD;
    procedure Run;
    procedure Append(const S: String; Diagnostic: Boolean);
  protected
    procedure Execute; override;
    function Contain(Job, ProcessHandle: THandle): Boolean; virtual;
  public
    constructor Create(const Exe, Command, Cwd: String; const Env: TArray<String>);
    destructor Destroy; override;
    procedure Send(const Frame: String);
    procedure CloseInput;
    // True after all output is drained and the job has been closed.
    function Poll(out Bytes, Errors: String; out Code: DWORD): Boolean;
  end;

implementation
uses ProcessRun, JwaWinNT, JwaWinBase;

type
  TWriter = class(TThread)
    Owner: TDapTransport;
    procedure Execute; override;
  end;
  TStartupEx = record
    Info: TStartupInfoW;
    Attributes: Pointer;
  end;

function InitAttrs(List: Pointer; Count, Flags: DWORD; var Bytes: SizeUInt): BOOL; stdcall;
  external 'kernel32.dll' name 'InitializeProcThreadAttributeList';
function UpdateAttrs(List: Pointer; Flags: DWORD; Attribute: SizeUInt; Value: Pointer;
  Size: SizeUInt; Previous, ReturnSize: Pointer): BOOL; stdcall;
  external 'kernel32.dll' name 'UpdateProcThreadAttribute';
procedure DeleteAttrs(List: Pointer); stdcall;
  external 'kernel32.dll' name 'DeleteProcThreadAttributeList';
function CancelIOThread(Thread: THandle): BOOL; stdcall;
  external 'kernel32.dll' name 'CancelSynchronousIo';

procedure ReleaseHandle(var H: THandle);
begin
  if H <> 0 then CloseHandle(H);
  H := 0;
end;

constructor TDapTransport.Create(const Exe, Command, Cwd: String; const Env: TArray<String>);
begin
  inherited Create(True);
  InitCriticalSection(FLock);
  FWake := CreateEvent(nil, False, False, nil);
  if FWake = 0 then RaiseLastOSError;
  FExe := Exe;
  FCommand := Command;
  FCwd := Cwd;
  FEnv := System.Copy(Env);
  FExit := DWORD(-1);
end;

destructor TDapTransport.Destroy;
begin
  Terminate;
  SetEvent(FWake);
  inherited Destroy;
  ReleaseHandle(FWake);
  DoneCriticalSection(FLock);
end;

procedure TDapTransport.Send(const Frame: String);
begin
  System.EnterCriticalSection(FLock);
  try
    if FClosing or FDone then raise EDapError.Create('Debugger input is closed.');
    if Length(FWrite) + Length(Frame) > 2 * DapBodyLimit then
      raise EDapError.Create('Debugger input queue is full.');
    FWrite := FWrite + Frame;
  finally System.LeaveCriticalSection(FLock) end;
  SetEvent(FWake);
end;

procedure TDapTransport.CloseInput;
begin
  System.EnterCriticalSection(FLock);
  try FClosing := True finally System.LeaveCriticalSection(FLock) end;
  SetEvent(FWake);
end;

function TDapTransport.Poll(out Bytes, Errors: String; out Code: DWORD): Boolean;
begin
  System.EnterCriticalSection(FLock);
  try
    Bytes := FRead; FRead := '';
    Errors := FErrors; FErrors := '';
    Result := FDone;
    if Result then Code := FExit else Code := STILL_ACTIVE;
  finally System.LeaveCriticalSection(FLock) end;
end;

procedure TDapTransport.Append(const S: String; Diagnostic: Boolean);
begin
  System.EnterCriticalSection(FLock);
  try
    if Diagnostic then begin
      FErrors := FErrors + S;
      if Length(FErrors) > 65536 then System.Delete(FErrors,1,Length(FErrors)-65536);
    end else begin
      if Length(FRead) + Length(S) > 2 * DapBodyLimit then
        raise EDapError.Create('Debugger output queue is full.');
      FRead := FRead + S;
    end;
  finally System.LeaveCriticalSection(FLock) end;
end;

procedure TWriter.Execute;
var S: String; Closing: Boolean; Offset: Integer; Written: DWORD;
begin
  try
    while not Terminated do begin
      WaitForSingleObject(Owner.FWake, 100);
      System.EnterCriticalSection(Owner.FLock);
      try
        Closing := Owner.FClosing;
        S := Owner.FWrite;
        Owner.FWrite := '';
      finally System.LeaveCriticalSection(Owner.FLock) end;
      Offset := 1;
      while (Offset <= Length(S)) and not Terminated do begin
        if not Windows.WriteFile(Owner.FInput,S[Offset],Length(S)-Offset+1,Written,nil) or
          (Written = 0) then begin
          if not Closing then begin
            Owner.Append('Debugger pipe write failed.', True);
            Owner.Terminate;
          end;
          Exit;
        end;
        Inc(Offset, Written);
      end;
      if Closing then Exit;
    end;
  finally ReleaseHandle(Owner.FInput) end;
end;

function TDapTransport.Contain(Job, ProcessHandle: THandle): Boolean;
begin
  Result := AssignProcessToJobObject(Job, ProcessHandle);
end;

procedure TDapTransport.Run;
var
  Job, ReadOut, ReadErr: THandle;
  Child: array[0..2] of THandle;
  SI: TStartupEx; PI: TProcessInformation;
  Limits: JOBOBJECT_EXTENDED_LIMIT_INFORMATION;
  Info: JOBOBJECT_BASIC_ACCOUNTING_INFORMATION;
  N: SizeUInt; I: Integer;
  Cmd, Env, Dir, App: UnicodeString;
  Writer: TWriter;
  AssignedJob, Ready, MoreOut, MoreErr: Boolean;
  Deadline: QWord;

  procedure Pipe(var R,W: THandle; ChildReads: Boolean);
  var H: THandle;
  begin
    if not CreatePipe(R,W,nil,0) then RaiseLastOSError;
    if ChildReads then H := R else H := W;
    if not SetHandleInformation(H,HANDLE_FLAG_INHERIT,HANDLE_FLAG_INHERIT) then RaiseLastOSError;
  end;

  function ReadChunk(H: THandle; Diagnostic: Boolean): Boolean;
  var Avail, Got: DWORD; Buf: String;
  begin
    Result := False;
    if not PeekNamedPipe(H,nil,0,nil,@Avail,nil) then begin
      if GetLastError <> ERROR_BROKEN_PIPE then RaiseLastOSError;
      Exit;
    end;
    if Avail = 0 then Exit;
    if Avail > 32768 then Avail := 32768;
    SetLength(Buf,Avail);
    if not Windows.ReadFile(H,Buf[1],Avail,Got,nil) then RaiseLastOSError;
    SetLength(Buf,Got);
    Append(Buf,Diagnostic);
    Result := Got > 0;
  end;

begin
  Job := 0; ReadOut := 0; ReadErr := 0; Writer := nil;
  AssignedJob := False; Ready := False;
  FillChar(Child,SizeOf(Child),0);
  FillChar(SI,SizeOf(SI),0);
  FillChar(PI,SizeOf(PI),0);
  try
    if Terminated then Exit;
    App := UTF8Decode(FExe);
    Cmd := UTF8Decode(FCommand);
    Dir := UTF8Decode(FCwd);
    Env := UTF8Decode(BuildEnvironment(ExtractFileDir(FExe),FEnv));
    UniqueString(Cmd);
    Job := CreateJobObject(nil,nil);
    if Job = 0 then RaiseLastOSError;
    FillChar(Limits,SizeOf(Limits),0);
    Limits.BasicLimitInformation.LimitFlags := JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
    if not SetInformationJobObject(Job,JobObjectExtendedLimitInformation,@Limits,SizeOf(Limits)) then RaiseLastOSError;
    Pipe(Child[0],FInput,True);
    Pipe(ReadOut,Child[1],False);
    Pipe(ReadErr,Child[2],False);
    N := 0;
    InitAttrs(nil,1,0,N);
    if N = 0 then RaiseLastOSError;
    GetMem(SI.Attributes,N);
    if not InitAttrs(SI.Attributes,1,0,N) then RaiseLastOSError;
    Ready := True;
    if not UpdateAttrs(SI.Attributes,0,$20002,@Child[0],SizeOf(Child),nil,nil) then RaiseLastOSError;
    SI.Info.cb := SizeOf(SI);
    SI.Info.dwFlags := STARTF_USESTDHANDLES;
    SI.Info.hStdInput := Child[0];
    SI.Info.hStdOutput := Child[1];
    SI.Info.hStdError := Child[2];
    if Terminated then Exit;
    if not CreateProcessW(PWideChar(App),PWideChar(Cmd),nil,nil,True,
      $80000 or CREATE_NO_WINDOW or CREATE_UNICODE_ENVIRONMENT or CREATE_SUSPENDED,
      PWideChar(Env),PWideChar(Dir),SI.Info,PI) then RaiseLastOSError;
    for I := 0 to High(Child) do ReleaseHandle(Child[I]);
    if not Contain(Job,PI.hProcess) then raise EDapError.Create('Cannot contain Python debugger in a job.');
    AssignedJob := True;
    if Terminated then Exit;
    if ResumeThread(PI.hThread) = DWORD(-1) then RaiseLastOSError;
    Writer := TWriter.Create(True);
    Writer.Owner := Self;
    Writer.Start;
    while not Terminated do begin
      MoreOut := ReadChunk(ReadOut,False);
      MoreErr := ReadChunk(ReadErr,True);
      if not (MoreOut or MoreErr) and (WaitForSingleObject(PI.hProcess,5) = WAIT_OBJECT_0) then begin
        while ReadChunk(ReadOut,False) do ;
        while ReadChunk(ReadErr,True) do ;
        if not GetExitCodeProcess(PI.hProcess,FExit) then RaiseLastOSError;
        Break;
      end;
    end;
  finally
    if PI.hProcess <> 0 then begin
      if AssignedJob then TerminateJobObject(Job,1) else TerminateProcess(PI.hProcess,1);
      if WaitForSingleObject(PI.hProcess,1500) <> WAIT_OBJECT_0 then
        Append('Could not confirm exit of debugger PID ' + IntToStr(PI.dwProcessId),True);
      if AssignedJob then begin
        Deadline := GetTickCount64 + 1500;
        repeat
          if not QueryInformationJobObject(Job,JobObjectBasicAccountingInformation,@Info,SizeOf(Info),nil) then begin
            Append('Could not verify debugger job shutdown.',True);
            Break;
          end;
          if Info.ActiveProcesses = 0 then Break;
          if GetTickCount64 >= Deadline then begin Append('Debugger job still has active processes.',True); Break end;
          Sleep(10);
        until False;
      end;
    end;
    ReleaseHandle(Job);
    for I := 0 to High(Child) do ReleaseHandle(Child[I]);
    if Assigned(Writer) then begin
      Writer.Terminate;
      SetEvent(FWake);
      CancelIOThread(Writer.Handle);
      Writer.Free;
    end;
    ReleaseHandle(PI.hThread);
    ReleaseHandle(PI.hProcess);
    ReleaseHandle(FInput);
    ReleaseHandle(ReadOut);
    ReleaseHandle(ReadErr);
    if Ready then DeleteAttrs(SI.Attributes);
    FreeMem(SI.Attributes);
  end;
end;

procedure TDapTransport.Execute;
begin
  try
    try Run except on E: Exception do Append('Debugger process error: ' + E.Message,True) end;
  finally
    System.EnterCriticalSection(FLock);
    try FDone := True finally System.LeaveCriticalSection(FLock) end;
  end;
end;
end.
