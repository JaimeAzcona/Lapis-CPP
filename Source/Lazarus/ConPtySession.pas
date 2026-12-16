// SPDX-License-Identifier: GPL-2.0-or-later
// A single ConPTY connection. The coordinator owns all native resources.
unit ConPtySession;
{$mode delphi}{$H+}
interface
uses Windows, Classes, SysUtils, TerminalScreen;

const
  TerminalOutputCapacity = 1024 * 1024;
  TerminalInputCapacity = 256 * 1024;

type
  TConPtyFault = (pfNone, pfMissingCreate, pfMissingResize, pfMissingClose,
    pfAfterPipes, pfAfterConsole, pfAfterAttributes, pfAfterProcess, pfEventCreation,
    pfResizeOnceFailure);
  TConPtyState = (psStarting, psRunning, psExited, psFailed);
  TConPtySession = class;

  TConPtySession = class(TThread)
  private
    FLock: TRTLCriticalSection;
    FLockReady, FThreadStarted: Boolean;
    FStopEvent, FInputEvent, FSpaceEvent: THandle;
    FInput, FOutput: TBytes;
    FInputHead, FInputCount, FOutputHead, FOutputCount: Integer;
    FStopRequested, FWriterStop: Boolean;
    FState: TConPtyState;
    FProblem: String;
    FExitCode: DWORD;
    FExe, FDir: String;
    FArgs, FEnv: TArray<String>;
    FPrefix: String;
    FRequestedCols, FRequestedRows, FActualCols, FActualRows: SmallInt;
    FResizeCallCount: Integer;
    FResizeFailureUsed: Boolean;
    FFault: TConPtyFault;
    FConsole: Pointer;
    FResize: Pointer;
    procedure OutputBytes(const Buf; Count: Integer);
    function TakeInput(out Buf; MaxCount: Integer): Integer;
    function Stopping: Boolean;
    function WriterStopped: Boolean;
    procedure Publish(State: TConPtyState; const Problem: String; Code: DWORD);
    function GetCols: SmallInt;
    function GetRows: SmallInt;
    function GetResizeCallCount: Integer;
  protected
    procedure Execute; override;
  public
    // Args are individual arguments. Env contains NAME=value overrides.
    constructor Create(const Exe, Dir, PathPrefix: String; const Args, Env: TArray<String>;
      Cols, Rows: SmallInt; Fault: TConPtyFault = pfNone);
    destructor Destroy; override;
    procedure Stop;
    function Send(const Data: RawByteString): Boolean;
    function ReadOutput(MaxCount: Integer): RawByteString;
    function Resize(Cols, Rows: SmallInt): Boolean;
    procedure Status(out State: TConPtyState; out Problem: String; out Code: DWORD);
    function QueuedOutput: Integer;
    property Cols: SmallInt read GetCols;
    property Rows: SmallInt read GetRows;
    property ResizeCallCount: Integer read GetResizeCallCount;
  end;

function QuoteTerminalArgument(const S: String): String;
function ConPtyAvailable(Fault: TConPtyFault = pfNone): Boolean;

implementation
uses ProcessRun, JwaWinNT, JwaWinBase, Math;

type
  TResizeConsole = function(Console: Pointer; Size: TCoord): HRESULT; stdcall;
  TCreateConsole = function(Size: TCoord; Input, Output: THandle; Flags: DWORD;
    out Console: Pointer): HRESULT; stdcall;
  TCloseConsole = procedure(Console: Pointer); stdcall;
  TInitAttributes = function(List: Pointer; Count, Flags: DWORD; var Bytes: SizeUInt): BOOL; stdcall;
  TUpdateAttributes = function(List: Pointer; Flags: DWORD; Attribute: SizeUInt;
    Value: Pointer; Size: SizeUInt; Previous, ReturnSize: Pointer): BOOL; stdcall;
  TDeleteAttributes = procedure(List: Pointer); stdcall;
  TStartupInfoExW = record
    StartupInfo: TStartupInfoW;
    Attributes: Pointer;
  end;
  TPipeWorker = class(TThread)
    Owner: TConPtySession;
    Pipe: THandle;
    Writing: Boolean;
    constructor Create(AOwner: TConPtySession; APipe: THandle; AWriting: Boolean);
    procedure Execute; override;
  end;

const
  PseudoConsoleAttribute = $00020016;
  ExtendedStartup = $00080000;

function ResolveConsole(Fault: TConPtyFault; out CreateFn: TCreateConsole;
  out ResizeFn: TResizeConsole; out CloseFn: TCloseConsole): Boolean;
var K: HMODULE;
begin
  K := GetModuleHandle('kernel32.dll');
  CreateFn := nil;
  ResizeFn := nil;
  CloseFn := nil;
  if K <> 0 then begin
    if Fault <> pfMissingCreate then CreateFn := TCreateConsole(GetProcAddress(K, 'CreatePseudoConsole'));
    if Fault <> pfMissingResize then ResizeFn := TResizeConsole(GetProcAddress(K, 'ResizePseudoConsole'));
    if Fault <> pfMissingClose then CloseFn := TCloseConsole(GetProcAddress(K, 'ClosePseudoConsole'));
  end;
  Result := Assigned(CreateFn) and Assigned(ResizeFn) and Assigned(CloseFn);
end;

function ConPtyAvailable(Fault: TConPtyFault): Boolean;
var C: TCreateConsole; R: TResizeConsole; D: TCloseConsole;
begin
  Result := ResolveConsole(Fault, C, R, D);
end;

function QuoteTerminalArgument(const S: String): String;
var I, Slashes: Integer;
begin
  Result := '"';
  Slashes := 0;
  for I := 1 to Length(S) do begin
    if S[I] = '\' then Inc(Slashes)
    else begin
      if S[I] = '"' then Result := Result + StringOfChar('\', Slashes * 2 + 1) + '"'
      else Result := Result + StringOfChar('\', Slashes) + S[I];
      Slashes := 0;
    end;
  end;
  Result := Result + StringOfChar('\', Slashes * 2) + '"';
end;

constructor TPipeWorker.Create(AOwner: TConPtySession; APipe: THandle; AWriting: Boolean);
begin
  inherited Create(True);
  Owner := AOwner;
  Pipe := APipe;
  Writing := AWriting;
  Start;
end;

procedure TPipeWorker.Execute;
var Buf: array[0..8191] of Byte; N, Written, Offset: DWORD; Count: Integer;
begin
  if Writing then begin
    while not Owner.WriterStopped do begin
      Count := Owner.TakeInput(Buf, SizeOf(Buf));
      if Count = 0 then begin
        WaitForSingleObject(Owner.FInputEvent, INFINITE);
        Continue;
      end;
      Offset := 0;
      while (Offset < DWORD(Count)) and not Owner.WriterStopped do begin
        if not Windows.WriteFile(Pipe, Buf[Offset], Count - Offset, Written, nil) or (Written = 0) then Exit;
        Inc(Offset, Written);
      end;
    end;
  end else
    while Windows.ReadFile(Pipe, Buf, SizeOf(Buf), N, nil) and (N > 0) do Owner.OutputBytes(Buf, N);
end;

constructor TConPtySession.Create(const Exe, Dir, PathPrefix: String;
  const Args, Env: TArray<String>; Cols, Rows: SmallInt; Fault: TConPtyFault);
begin
  inherited Create(True);
  System.InitCriticalSection(FLock);
  FLockReady := True;
  FFault := Fault;
  FStopEvent := CreateEvent(nil, True, False, nil);
  if FFault = pfEventCreation then begin
    SetLastError(ERROR_NOT_ENOUGH_MEMORY);
    RaiseLastOSError;
  end;
  FInputEvent := CreateEvent(nil, False, False, nil);
  FSpaceEvent := CreateEvent(nil, False, False, nil);
  if (FStopEvent = 0) or (FInputEvent = 0) or (FSpaceEvent = 0) then begin
    Stop;
    RaiseLastOSError;
  end;
  SetLength(FInput, TerminalInputCapacity);
  SetLength(FOutput, TerminalOutputCapacity);
  FExe := Exe; FDir := Dir; FPrefix := PathPrefix;
  FArgs := Copy(Args); FEnv := Copy(Env);
  FRequestedCols := EnsureRange(Cols, 2, MaxTerminalCols);
  FRequestedRows := EnsureRange(Rows, 1, MaxTerminalRows);
  FActualCols := FRequestedCols; FActualRows := FRequestedRows;
  FState := psStarting;
  Start;
  FThreadStarted := True;
end;

destructor TConPtySession.Destroy;
begin
  if FLockReady then Stop;
  if FThreadStarted then WaitFor;
  if FStopEvent <> 0 then CloseHandle(FStopEvent);
  if FInputEvent <> 0 then CloseHandle(FInputEvent);
  if FSpaceEvent <> 0 then CloseHandle(FSpaceEvent);
  if FLockReady then System.DoneCriticalSection(FLock);
  inherited;
end;

procedure TConPtySession.Stop;
begin
  System.EnterCriticalSection(FLock);
  try
    FStopRequested := True;
    FWriterStop := True;
    if FStopEvent <> 0 then SetEvent(FStopEvent);
    if FInputEvent <> 0 then SetEvent(FInputEvent);
    if FSpaceEvent <> 0 then SetEvent(FSpaceEvent);
  finally System.LeaveCriticalSection(FLock) end;
end;

function TConPtySession.Stopping: Boolean;
begin
  System.EnterCriticalSection(FLock);
  try Result := FStopRequested finally System.LeaveCriticalSection(FLock) end;
end;

function TConPtySession.WriterStopped: Boolean;
begin
  System.EnterCriticalSection(FLock);
  try Result := FWriterStop finally System.LeaveCriticalSection(FLock) end;
end;

procedure TConPtySession.OutputBytes(const Buf; Count: Integer);
var P: PByte; N, Tail: Integer;
begin
  P := @Buf;
  while Count > 0 do begin
    N := 0;
    System.EnterCriticalSection(FLock);
    try
      if FStopRequested then Exit; // explicit shutdown drains and discards
      Tail := (FOutputHead + FOutputCount) mod Length(FOutput);
      N := Min(Count, Min(Length(FOutput) - FOutputCount, Length(FOutput) - Tail));
      if N > 0 then begin
        Move(P^, FOutput[Tail], N);
        Inc(FOutputCount, N);
      end;
    finally System.LeaveCriticalSection(FLock) end;
    if N = 0 then WaitForSingleObject(FSpaceEvent, INFINITE)
    else begin Inc(P, N); Dec(Count, N) end;
  end;
end;

function TConPtySession.TakeInput(out Buf; MaxCount: Integer): Integer;
begin
  System.EnterCriticalSection(FLock);
  try
    Result := Min(MaxCount, Min(FInputCount, Length(FInput) - FInputHead));
    if Result > 0 then begin
      Move(FInput[FInputHead], Buf, Result);
      FInputHead := (FInputHead + Result) mod Length(FInput);
      Dec(FInputCount, Result);
    end;
  finally System.LeaveCriticalSection(FLock) end;
end;

function TConPtySession.Send(const Data: RawByteString): Boolean;
var Tail, N: Integer;
begin
  System.EnterCriticalSection(FLock);
  try
    Result := not FWriterStop and (Length(Data) <= Length(FInput) - FInputCount);
    if not Result or (Length(Data) = 0) then Exit;
    Tail := (FInputHead + FInputCount) mod Length(FInput);
    N := Min(Length(Data), Length(FInput) - Tail);
    Move(Data[1], FInput[Tail], N);
    if N < Length(Data) then Move(Data[N + 1], FInput[0], Length(Data) - N);
    Inc(FInputCount, Length(Data));
    SetEvent(FInputEvent);
  finally System.LeaveCriticalSection(FLock) end;
end;

function TConPtySession.ReadOutput(MaxCount: Integer): RawByteString;
var N: Integer;
begin
  Result := '';
  if MaxCount <= 0 then Exit;
  System.EnterCriticalSection(FLock);
  try
    N := Min(MaxCount, FOutputCount);
    SetLength(Result, N);
    if N > 0 then begin
      MaxCount := Min(N, Length(FOutput) - FOutputHead);
      Move(FOutput[FOutputHead], Result[1], MaxCount);
      if MaxCount < N then Move(FOutput[0], Result[MaxCount + 1], N - MaxCount);
      FOutputHead := (FOutputHead + N) mod Length(FOutput);
      Dec(FOutputCount, N);
      SetEvent(FSpaceEvent);
    end;
  finally System.LeaveCriticalSection(FLock) end;
end;

function TConPtySession.QueuedOutput: Integer;
begin
  System.EnterCriticalSection(FLock);
  try Result := FOutputCount finally System.LeaveCriticalSection(FLock) end;
end;

procedure TConPtySession.Publish(State: TConPtyState; const Problem: String; Code: DWORD);
begin
  System.EnterCriticalSection(FLock);
  try FState := State; FProblem := Problem; FExitCode := Code
  finally System.LeaveCriticalSection(FLock) end;
end;

procedure TConPtySession.Status(out State: TConPtyState; out Problem: String; out Code: DWORD);
begin
  System.EnterCriticalSection(FLock);
  try State := FState; Problem := FProblem; Code := FExitCode
  finally System.LeaveCriticalSection(FLock) end;
end;

function TConPtySession.GetCols: SmallInt;
begin
  System.EnterCriticalSection(FLock);
  try Result := FActualCols finally System.LeaveCriticalSection(FLock) end;
end;

function TConPtySession.GetRows: SmallInt;
begin
  System.EnterCriticalSection(FLock);
  try Result := FActualRows finally System.LeaveCriticalSection(FLock) end;
end;

function TConPtySession.GetResizeCallCount: Integer;
begin
  System.EnterCriticalSection(FLock);
  try Result := FResizeCallCount finally System.LeaveCriticalSection(FLock) end;
end;

function TConPtySession.Resize(Cols, Rows: SmallInt): Boolean;
var Size: TCoord; R: TResizeConsole; HR: HRESULT;
begin
  Cols := EnsureRange(Cols, 2, MaxTerminalCols);
  Rows := EnsureRange(Rows, 1, MaxTerminalRows);
  System.EnterCriticalSection(FLock);
  try
    Result := False;
    if FStopRequested or (FState in [psExited, psFailed]) then Exit;
    FRequestedCols := Cols; FRequestedRows := Rows;
    if FConsole = nil then Exit(True);
    if (Cols = FActualCols) and (Rows = FActualRows) then Exit(True);
    if FResize = nil then Exit;
    Inc(FResizeCallCount);
    if (FFault = pfResizeOnceFailure) and not FResizeFailureUsed then begin
      FResizeFailureUsed := True;
      Exit;
    end;
    Size.X := Cols; Size.Y := Rows;
    R := TResizeConsole(FResize);
    HR := R(FConsole, Size);
    if HR < 0 then Exit;
    FActualCols := Cols; FActualRows := Rows;
    Result := True;
  finally System.LeaveCriticalSection(FLock) end;
end;

procedure TConPtySession.Execute;
var
  CreateFn: TCreateConsole;
  ResizeFn: TResizeConsole;
  CloseFn: TCloseConsole;
  InitFn: TInitAttributes;
  UpdateFn: TUpdateAttributes;
  DeleteFn: TDeleteAttributes;
  InputRead, InputWrite, OutputRead, OutputWrite, Job: THandle;
  Console, Attr: Pointer;
  AttrSize: SizeUInt;
  AttrReady, AssignedJob, StartedProcess: Boolean;
  Reader, Writer: TPipeWorker;
  SI: TStartupInfoExW;
  PI: TProcessInformation;
  Limits: JOBOBJECT_EXTENDED_LIMIT_INFORMATION;
  Size: TCoord;
  Cmd, Dir, EnvBlock: UnicodeString;
  Arg, Problem: String;
  Code: DWORD;
  K: HMODULE;
  procedure Fail(const Where: String);
  begin
    raise Exception.Create(Where + ': ' + SysErrorMessage(GetLastError));
  end;
  procedure Inject(F: TConPtyFault);
  begin
    if FFault = F then raise Exception.Create('Simulated initialization failure');
  end;
  procedure CloseOwned(var H: THandle);
  begin
    if H <> 0 then begin CloseHandle(H); H := 0 end;
  end;
begin
  InputRead := 0; InputWrite := 0; OutputRead := 0; OutputWrite := 0;
  Job := 0; Console := nil; Attr := nil;
  Reader := nil; Writer := nil;
  AttrReady := False; AssignedJob := False; StartedProcess := False;
  FillChar(PI, SizeOf(PI), 0);
  Problem := ''; Code := DWORD(-1);
  try
    try
      if not ResolveConsole(FFault, CreateFn, ResizeFn, CloseFn) then
        raise Exception.Create('Terminal requires Windows 10 version 1809 or later.');
      K := GetModuleHandle('kernel32.dll');
      InitFn := TInitAttributes(GetProcAddress(K, 'InitializeProcThreadAttributeList'));
      UpdateFn := TUpdateAttributes(GetProcAddress(K, 'UpdateProcThreadAttribute'));
      DeleteFn := TDeleteAttributes(GetProcAddress(K, 'DeleteProcThreadAttributeList'));
      if not Assigned(InitFn) or not Assigned(UpdateFn) or not Assigned(DeleteFn) then
        raise Exception.Create('Terminal requires Windows 10 version 1809 or later.');
      if Stopping then Exit;
      if not FileExists(FExe) or (ExtractFileDrive(FExe) = '') then
        raise Exception.Create('Terminal executable must be an existing absolute path.');
      if not DirectoryExists(FDir) then raise Exception.Create('Terminal directory does not exist.');
      if not CreatePipe(InputRead, InputWrite, nil, 0) then Fail('Create input pipe');
      if not CreatePipe(OutputRead, OutputWrite, nil, 0) then Fail('Create output pipe');
      Inject(pfAfterPipes);
      // Start the reader before creating the console, including on failure paths.
      Reader := TPipeWorker.Create(Self, OutputRead, False);
      System.EnterCriticalSection(FLock);
      try
        Size.X := FRequestedCols; Size.Y := FRequestedRows;
      finally System.LeaveCriticalSection(FLock) end;
      if CreateFn(Size, InputRead, OutputWrite, 0, Console) < 0 then
        raise Exception.Create('CreatePseudoConsole failed.');
      System.EnterCriticalSection(FLock);
      try
        FActualCols := Size.X; FActualRows := Size.Y;
      finally System.LeaveCriticalSection(FLock) end;
      CloseOwned(InputRead);
      CloseOwned(OutputWrite);
      Inject(pfAfterConsole);
      Writer := TPipeWorker.Create(Self, InputWrite, True);
      AttrSize := 0;
      InitFn(nil, 1, 0, AttrSize);
      if AttrSize = 0 then Fail('Size process attributes');
      GetMem(Attr, AttrSize);
      if not InitFn(Attr, 1, 0, AttrSize) then Fail('Initialize process attributes');
      AttrReady := True;
      if not UpdateFn(Attr, 0, PseudoConsoleAttribute, Console, SizeOf(Console), nil, nil) then
        Fail('Set pseudoconsole attribute');
      Inject(pfAfterAttributes);
      Job := CreateJobObject(nil, nil);
      if Job = 0 then Fail('Create terminal job');
      FillChar(Limits, SizeOf(Limits), 0);
      Limits.BasicLimitInformation.LimitFlags := JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
      if not SetInformationJobObject(Job, JobObjectExtendedLimitInformation, @Limits, SizeOf(Limits)) then
        Fail('Configure terminal job');
      Cmd := UTF8Decode(QuoteTerminalArgument(FExe));
      for Arg in FArgs do Cmd := Cmd + ' ' + UTF8Decode(QuoteTerminalArgument(Arg));
      Dir := UTF8Decode(FDir);
      EnvBlock := UTF8Decode(BuildEnvironment(FPrefix, FEnv));
      UniqueString(Cmd);
      FillChar(SI, SizeOf(SI), 0);
      SI.StartupInfo.cb := SizeOf(SI);
      // Suppress duplication of the host's standard handles. ConPTY supplies
      // the child's console handles when these fields are null.
      SI.StartupInfo.dwFlags := STARTF_USESTDHANDLES;
      SI.Attributes := Attr;
      if Stopping then Exit;
      if not CreateProcessW(PWideChar(UTF8Decode(FExe)), PWideChar(Cmd), nil, nil, False,
        ExtendedStartup or CREATE_UNICODE_ENVIRONMENT or CREATE_SUSPENDED,
        PWideChar(EnvBlock), PWideChar(Dir), SI.StartupInfo, PI) then Fail('Start terminal shell');
      StartedProcess := True;
      if not AssignProcessToJobObject(Job, PI.hProcess) then Fail('Assign terminal job');
      AssignedJob := True;
      Inject(pfAfterProcess);
      if ResumeThread(PI.hThread) = DWORD(-1) then Fail('Resume terminal shell');
      CloseOwned(PI.hThread);
      System.EnterCriticalSection(FLock);
      try
        FConsole := Console;
        Move(ResizeFn, FResize, SizeOf(FResize));
        if (FRequestedCols <> FActualCols) or (FRequestedRows <> FActualRows) then begin
          Size.X := FRequestedCols; Size.Y := FRequestedRows;
          Inc(FResizeCallCount);
          if ResizeFn(Console, Size) >= 0 then begin
            FActualCols := Size.X; FActualRows := Size.Y;
          end;
        end;
      finally System.LeaveCriticalSection(FLock) end;
      Publish(psRunning, '', 0);
      while not Stopping do begin
        if WaitForSingleObject(PI.hProcess, 50) = WAIT_OBJECT_0 then begin
          if not GetExitCodeProcess(PI.hProcess, Code) then Code := DWORD(-1);
          Break;
        end;
      end;
    except
      on E: Exception do begin Problem := E.Message; Stop end;
    end;
  finally
    // Stop input before closing the console. Keep the reader alive until the
    // console has closed, including when ClosePseudoConsole waits for output.
    System.EnterCriticalSection(FLock);
    try
      FConsole := nil; FResize := nil; FWriterStop := True;
      SetEvent(FInputEvent);
    finally System.LeaveCriticalSection(FLock) end;
    if StartedProcess and not AssignedJob then begin
      TerminateProcess(PI.hProcess, 1);
      WaitForSingleObject(PI.hProcess, INFINITE);
    end;
    CloseOwned(Job); // kills only processes assigned to this job
    if OutputWrite <> 0 then CloseOwned(OutputWrite);
    if InputRead <> 0 then CloseOwned(InputRead);
    if Console <> nil then CloseFn(Console);
    if Writer <> nil then begin Writer.WaitFor; Writer.Free end;
    if Reader <> nil then begin Reader.WaitFor; Reader.Free end;
    CloseOwned(InputWrite); CloseOwned(OutputRead);
    CloseOwned(PI.hThread); CloseOwned(PI.hProcess);
    if AttrReady then DeleteFn(Attr);
    if Attr <> nil then FreeMem(Attr);
    if Problem <> '' then Publish(psFailed, Problem, Code)
    else Publish(psExited, '', Code);
  end;
end;

end.
