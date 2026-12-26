{
    This file is part of Lapis++, a modernization of Embarcadero Dev-C++.

    Lapis++ is free software; you can redistribute it and/or modify
    it under the terms of the GNU General Public License as published by
    the Free Software Foundation; either version 2 of the License, or
    (at your option) any later version.

    This program is distributed in the hope that it will be useful,
    but WITHOUT ANY WARRANTY; without even the implied warranty of
    MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
    GNU General Public License for more details.
}

// Lapis++: runs a program on a worker thread and reports its output line by line on the main
// thread (vcpkg installs, git fetch/pull/push). Stop ends it and everything it started.
unit ProcessRun;
{$IFDEF FPC}{$mode delphi}{$H+}{$ENDIF}

interface

uses
  Windows, SysUtils, Classes;

type
  {$IFDEF FPC}
  TRunLineEvent = procedure(const Line: String) of object;
  // Every line that arrived since the last delivery, in order.
  TRunLinesEvent = procedure(Lines: TStrings) of object;
  TRunDoneEvent = procedure(ExitCode: DWORD; Cancelled: Boolean) of object;
  {$ELSE}
  TRunLineEvent = reference to procedure(const Line: String);
  TRunDoneEvent = reference to procedure(ExitCode: DWORD; Cancelled: Boolean);
  {$ENDIF}

  // Runs one command on a worker thread. Output lines and the end are reported on the main
  // thread. Cancel ends the process and everything it started (a job object holds the tree).
  TProcessRun = class(TThread)
  private
    fCommand, fDir, fPathPrefix: String;
    fEnv: TArray<String>;
    fOnLine: TRunLineEvent;
    fOnDone: TRunDoneEvent;
    fCancel, fNewConsole, fRequireJob: Boolean;
    {$IFDEF FPC}
    fExitCode: DWORD;
    // Lines wait here until the main thread takes them all at once, so a program that
    // prints fast costs one queued call per batch instead of one per line.
    fLock: TRTLCriticalSection;
    fPending: TStringList;
    fQueued: Boolean;
    fOnLines: TRunLinesEvent;
    {$ENDIF}
    fJob: THandle;
    {$IFDEF FPC}
    function PendingCount: Integer;
    procedure DeliverLines;
    procedure DeliverDone;
    {$ENDIF}
    procedure Emit(const Line: String);
  protected
    procedure Execute; override;
  public
    // PathPrefix: folders put in front of PATH ('' for none). Env: NAME=value pairs set for the process.
    constructor Create(const Command, Dir, PathPrefix: String; const Env: array of String; OnLine: TRunLineEvent;
      OnDone: TRunDoneEvent);
    destructor Destroy; override;
    procedure Cancel;
    // Set before Start. Console applications need their own input and output handles.
    property NewConsole: Boolean read fNewConsole write fNewConsole;
    // When true, refuse to start unless a Windows job can contain the process tree.
    property RequireJob: Boolean read fRequireJob write fRequireJob;
    {$IFDEF FPC}
    // Optional, set before Start: receives batches instead of OnLine's single lines.
    property OnLines: TRunLinesEvent read fOnLines write fOnLines;
    {$ENDIF}
  end;


{$IFDEF FPC}
function BuildEnvironment(const PathPrefix: String; const Extra: TArray<String>): String;
{$ENDIF}

implementation

uses
  {$IFDEF FPC}JwaWinNT, JwaWinBase,{$ENDIF} StrUtils;

{$IFDEF FPC}
function TProcessRun.PendingCount: Integer;
begin
  System.EnterCriticalSection(fLock);
  try
    Result := fPending.Count;
  finally
    System.LeaveCriticalSection(fLock);
  end;
end;

procedure TProcessRun.DeliverLines;
var
  Batch: TStringList;
  S: String;
begin
  System.EnterCriticalSection(fLock);
  try
    Batch := fPending;
    fPending := TStringList.Create;
    fQueued := False;
  finally
    System.LeaveCriticalSection(fLock);
  end;
  try
    if Batch.Count = 0 then Exit;
    if Assigned(fOnLines) then fOnLines(Batch)
    else if Assigned(fOnLine) then
      for S in Batch do fOnLine(S);
  finally
    Batch.Free;
  end;
end;

procedure TProcessRun.DeliverDone;
begin
  DeliverLines; // anything that arrived after the last queued delivery
  if Assigned(fOnDone) then fOnDone(fExitCode, fCancel);
end;
{$ENDIF}

{ TProcessRun }

constructor TProcessRun.Create(const Command, Dir, PathPrefix: String; const Env: array of String; OnLine: TRunLineEvent;
  OnDone: TRunDoneEvent);
var
  I: integer;
begin
  inherited Create(True);
  SetLength(fEnv, Length(Env));
  for I := 0 to High(Env) do
    fEnv[I] := Env[I];
  fCommand := Command;
  fDir := Dir;
  fPathPrefix := PathPrefix;
  fOnLine := OnLine;
  fOnDone := OnDone;
  {$IFDEF FPC}
  System.InitCriticalSection(fLock);
  fPending := TStringList.Create;
  {$ENDIF}
  FreeOnTerminate := True;
end;

destructor TProcessRun.Destroy;
begin
  if fJob <> 0 then
    CloseHandle(fJob);
  inherited;
  {$IFDEF FPC}
  fPending.Free;
  System.DoneCriticalSection(fLock);
  {$ENDIF}
end;

procedure TProcessRun.Cancel;
begin
  fCancel := True;
end;

procedure TProcessRun.Emit(const Line: String);
var
  {$IFDEF FPC}
  First: Boolean;
begin
  if not Assigned(fOnLine) and not Assigned(fOnLines) then Exit;
  System.EnterCriticalSection(fLock);
  try
    fPending.Add(Line);
    First := not fQueued;
    fQueued := True;
  finally
    System.LeaveCriticalSection(fLock);
  end;
  // Queued calls run in order and before the final Synchronize(DeliverDone).
  if First then Queue(DeliverLines);
  {$ELSE}
  Handler: TRunLineEvent;
begin
  Handler := fOnLine;
  if Assigned(Handler) then
    TThread.Queue(nil,
      procedure
      begin
        Handler(Line);
      end);
  {$ENDIF}
end;

function BuildEnvironment(const PathPrefix: String; const Extra: TArray<String>): String;
var
  P, Block: PWideChar;
  Entry, E, Key: String;
  I, J: Integer;
  HavePath, Replaced: Boolean;
begin
  // the IDE's environment with PathPrefix in front of PATH and the Extra NAME=value pairs
  Result := '';
  HavePath := False;
  Block := GetEnvironmentStringsW;
  try
    P := Block;
    while P^ <> #0 do begin
      {$IFDEF FPC}Entry := UTF8Encode(UnicodeString(P));{$ELSE}Entry := P;{$ENDIF}
      Inc(P, StrLen(P) + 1);
      if StartsText('PATH=', Entry) then begin
        HavePath := True;
        if PathPrefix <> '' then
          Entry := 'PATH=' + PathPrefix + ';' + Copy(Entry, 6, MaxInt);
      end;
      Replaced := False;
      for E in Extra do
        if (Pos('=', E) > 1) and StartsText(Copy(E, 1, Pos('=', E)), Entry) then
          Replaced := True;
      if not Replaced then
        Result := Result + Entry + #0;
    end;
  finally
    FreeEnvironmentStringsW(Block);
  end;
  // Capture defaults precede the user's overrides. Windows environment
  // names are case insensitive and a duplicate first entry can win.
  for I := 0 to High(Extra) do begin
    Key := Copy(Extra[I], 1, Pos('=', Extra[I]));
    if Length(Key) <= 1 then Continue;
    if SameText(Key, 'PATH=') then HavePath := True;
    Replaced := False;
    for J := I + 1 to High(Extra) do
      if StartsText(Key, Extra[J]) then begin Replaced := True; Break end;
    if not Replaced then Result := Result + Extra[I] + #0;
  end;
  if not HavePath then
    Result := Result + 'PATH=' + PathPrefix + #0;
  Result := Result + #0;
end;

procedure TProcessRun.Execute;
var
  SA: TSecurityAttributes;
  ReadPipe, WritePipe: THandle;
  SI: TStartupInfoW;
  PI: TProcessInformation;
  Env, Cmd, WorkDir: UnicodeString;
  Text: String;
  Buf: array[0..4095] of Byte;
  Raw: TBytes;
  Avail, Got, Code, CreationFlags: DWORD;
  Info: JOBOBJECT_EXTENDED_LIMIT_INFORMATION;
  Started, Done, Killed, Contained, OutputClosed: Boolean;
  I, Cut: integer;
  Lines: TArray<String>;
  {$IFNDEF FPC}
  OnDone: TRunDoneEvent;
  WasCancelled: Boolean;
  {$ENDIF}

  procedure EmitText(const T: String);
  var
    S: String;
  begin
    Lines := AdjustLineBreaks(T, tlbsLF).Split([#10]);
    for S in Lines do
      Emit(TrimRight(S));
  end;

begin
  Code := DWORD(-1);
  Killed := False;
  SA.nLength := SizeOf(SA);
  SA.bInheritHandle := True;
  SA.lpSecurityDescriptor := nil;
  ReadPipe := 0;
  WritePipe := 0;
  if not NewConsole and not CreatePipe(ReadPipe, WritePipe, @SA, 0) then
    Emit('Could not create a pipe: ' + SysErrorMessage(GetLastError))
  else try
    if not NewConsole then SetHandleInformation(ReadPipe, HANDLE_FLAG_INHERIT, 0);
    fJob := CreateJobObject(nil, nil);
    if fJob <> 0 then begin
      FillChar(Info, SizeOf(Info), 0);
      Info.BasicLimitInformation.LimitFlags := JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
      if not SetInformationJobObject(fJob, JobObjectExtendedLimitInformation, @Info, SizeOf(Info)) then begin
        CloseHandle(fJob);
        fJob := 0;
      end;
    end;
    FillChar(SI, SizeOf(SI), 0);
    SI.cb := SizeOf(SI);
    if NewConsole then CreationFlags := CREATE_NEW_CONSOLE
    else begin
      CreationFlags := CREATE_NO_WINDOW;
      SI.dwFlags := STARTF_USESTDHANDLES or STARTF_USESHOWWINDOW;
      SI.wShowWindow := SW_HIDE;
      SI.hStdOutput := WritePipe;
      SI.hStdError := WritePipe;
      SI.hStdInput := 0;
    end;
    {$IFDEF FPC}
    Env := UTF8Decode(BuildEnvironment(fPathPrefix, fEnv));
    Cmd := UTF8Decode(fCommand);
    WorkDir := UTF8Decode(fDir);
    {$ELSE}
    Env := BuildEnvironment(fPathPrefix, fEnv);
    Cmd := fCommand;
    WorkDir := fDir;
    {$ENDIF}
    UniqueString(Cmd);
    Started := False;
    if not fCancel and (not fRequireJob or (fJob <> 0)) then
      Started := CreateProcessW(nil, PWideChar(Cmd), nil, nil, not NewConsole,
        CreationFlags or CREATE_UNICODE_ENVIRONMENT or CREATE_SUSPENDED, PWideChar(Env), PWideChar(WorkDir), SI, PI);
    if not Started and not fCancel then
      Emit('Could not start: ' + fCommand + ' (' + SysErrorMessage(GetLastError) + ')');
    if WritePipe <> 0 then CloseHandle(WritePipe);
    WritePipe := 0;
    if Started then begin
      Contained := False;
      if fJob <> 0 then Contained := AssignProcessToJobObject(fJob, PI.hProcess);
      if not Contained and fRequireJob then begin
        Emit('Could not contain process tree: ' + SysErrorMessage(GetLastError));
        TerminateProcess(PI.hProcess, 1);
        WaitForSingleObject(PI.hProcess, 5000);
        CloseHandle(PI.hThread);
        CloseHandle(PI.hProcess);
        Started := False;
      end else begin
        if not Contained and (fJob <> 0) then begin
          Emit('Could not assign process to job: ' + SysErrorMessage(GetLastError));
          CloseHandle(fJob);
          fJob := 0;
        end;
      end;
      if Started then begin
        ResumeThread(PI.hThread);
        CloseHandle(PI.hThread);
        Done := False;
        OutputClosed := NewConsole;
        repeat
          if fCancel and not Killed then begin
            Killed := True;
            if fJob <> 0 then
              TerminateJobObject(fJob, 1)
            else
              TerminateProcess(PI.hProcess, 1);
          end;
          if OutputClosed then begin
            Done := WaitForSingleObject(PI.hProcess, 50) = WAIT_OBJECT_0;
            Continue;
          end;
          {$IFDEF FPC}
          // Back-pressure: stop reading while the UI is far behind. The child then
          // blocks on its full pipe instead of the IDE buffering without limit.
          if not fCancel and (PendingCount > 50000) then begin
            Sleep(5);
            Continue;
          end;
          {$ENDIF}
          Avail := 0;
          // A compiler can close both output streams and keep working. Only
          // the process handle signals completion. Keep checking Cancel.
          if not PeekNamedPipe(ReadPipe, nil, 0, nil, @Avail, nil) then
            OutputClosed := True
          else if Avail > 0 then begin
            if Windows.ReadFile(ReadPipe, Buf, SizeOf(Buf), Got, nil) and (Got > 0) then begin
              I := Length(Raw);
              SetLength(Raw, I + integer(Got));
              Move(Buf, Raw[I], Got);
              Cut := -1;
              for I := High(Raw) downto 0 do
                if Raw[I] = 10 then begin Cut := I; Break end;
              if Cut >= 0 then begin
                Text := TEncoding.UTF8.GetString(Raw, 0, Cut);
                Raw := Copy(Raw, Cut + 1, MaxInt);
                EmitText(Text);
              end;
            end;
          end else if WaitForSingleObject(PI.hProcess, 50) = WAIT_OBJECT_0 then begin
            if Killed or not PeekNamedPipe(ReadPipe, nil, 0, nil, @Avail, nil) or (Avail = 0) then Done := True;
          end;
        until Done;
        if Length(Raw) > 0 then EmitText(TEncoding.UTF8.GetString(Raw));
        if not GetExitCodeProcess(PI.hProcess, Code) then Code := DWORD(-1);
        CloseHandle(PI.hProcess);
      end;
    end;
  finally
    if ReadPipe <> 0 then CloseHandle(ReadPipe);
    if WritePipe <> 0 then
      CloseHandle(WritePipe);
  end;
  {$IFDEF FPC}
  // Keep the thread alive until preceding line events have drained.
  fExitCode := Code;
  Synchronize(DeliverDone);
  {$ELSE}
  OnDone := fOnDone;
  WasCancelled := fCancel;
  if Assigned(OnDone) then
    TThread.Queue(nil,
      procedure
      begin
        OnDone(Code, WasCancelled);
      end);
  {$ENDIF}
end;

end.
