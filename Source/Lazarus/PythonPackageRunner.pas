// SPDX-License-Identifier: GPL-2.0-or-later
// Captured-interpreter asynchronous operations. UI receives output on its thread.
unit PythonPackageRunner;
{$mode delphi}{$H+}
interface
uses Classes, SysUtils, Windows, ProcessRun, PythonPackages;

type
  TPackageOutputEvent = procedure(const Text: String) of object;
  TPackageFinishedEvent = procedure(State: TPackageOperationState; ExitCode: DWORD; const ErrorText: String) of object;
  TPythonPackageRunner = class
  private
    FWorker: TProcessRun;
    FOutput: TPackageOutputEvent;
    FFinished: TPackageFinishedEvent;
    FState: TPackageOperationState;
    FText, FDisplayText: String;
    FStarted: QWord;
    FOperation: String;
    FTimedOut: Boolean;
    procedure Lines(Lines: TStrings);
    procedure Done(Code: DWORD; Cancelled: Boolean);
  public
    constructor Create(Output: TPackageOutputEvent; Finished: TPackageFinishedEvent);
    destructor Destroy; override;
    procedure Start(const Exe, Operation: String; const Args: array of String);
    procedure Cancel;
    procedure Timeout;
    function Running: Boolean;
    property State: TPackageOperationState read FState;
    property OutputText: String read FText;
    property StartedAt: QWord read FStarted;
    property Operation: String read FOperation;
  end;

implementation
uses StrUtils;

constructor TPythonPackageRunner.Create(Output: TPackageOutputEvent; Finished: TPackageFinishedEvent);
begin
  inherited Create;
  FOutput := Output;
  FFinished := Finished;
  FState := posIdle;
end;

destructor TPythonPackageRunner.Destroy;
begin
  FOutput := nil;
  FFinished := nil;
  if Assigned(FWorker) then begin
    FWorker.Cancel;
    while Assigned(FWorker) do begin
      CheckSynchronize(10);
      Sleep(10);
    end;
  end;
  inherited;
end;

function TPythonPackageRunner.Running: Boolean;
begin Result := Assigned(FWorker) end;

procedure TPythonPackageRunner.Start(const Exe, Operation: String; const Args: array of String);
var Command, A, WorkDir: String;
begin
  if Running then raise Exception.Create('A Python package operation is already running.');
  if (Exe = '') or not AbsolutePackagePath(Exe) or not FileExists(Exe) or
    not SameText(ExtractFileExt(Exe), '.exe') or (Pos('"', Exe) > 0) or
    (Pos(#0, Exe) > 0) or ContainsText(Exe, '\WindowsApps\') then
    raise Exception.Create('The selected Python interpreter is missing or invalid. Re-select it in Tools > Python Interpreter.');
  Command := QuotePackageArgument(Exe);
  for A in Args do begin
    if (Pos(#0, A) > 0) or (Pos(#13, A) > 0) or (Pos(#10, A) > 0) then
      raise Exception.Create('Invalid package operation argument.');
    Command := Command + ' ' + QuotePackageArgument(A);
  end;
  FText := '';
  FDisplayText := '';
  FTimedOut := False;
  FOperation := Operation;
  FState := posRunning;
  FStarted := GetTickCount64;
  // Only the guarded requirements invocation needs a project cwd for -e .
  // and relative paths. Ordinary -m pip must stay outside the project.
  WorkDir := ExtractFileDir(Exe);
  if SameText(Operation, 'install') and (Length(Args) >= 4) and
    (Args[1] = '-c') and (Args[High(Args) - 1] = '-r') then
    WorkDir := ExtractFileDir(Args[High(Args)]);
  FWorker := TProcessRun.Create(Command, WorkDir, '', [], nil, Done);
  FWorker.RequireJob := True;
  FWorker.OnLines := Lines;
  FWorker.Start;
end;

procedure TPythonPackageRunner.Lines(Lines: TStrings);
var I: Integer; S: String;
begin
  for I := 0 to Lines.Count - 1 do begin
    S := Lines[I];
    if StartsText('Could not start: ', S) then
      S := 'Could not start the selected Python interpreter. Check its path in Tools > Python Interpreter.';
    S := RedactPackageOutput(S);
    FText := AppendBoundedOutput(FText, S + LineEnding, 16777216);
    FDisplayText := AppendBoundedOutput(FDisplayText, S + LineEnding, 262144);
  end;
  if Assigned(FOutput) then FOutput(FDisplayText);
end;

procedure TPythonPackageRunner.Done(Code: DWORD; Cancelled: Boolean);
var State: TPackageOperationState; MessageText: String;
begin
  FWorker := nil;
  State := PackageResultState(Code,Cancelled,FTimedOut);
  if FTimedOut then MessageText := 'Python package operation timed out and was stopped.'
  else if Cancelled then MessageText := 'Operation cancelled. A pip mutation may have made partial changes.'
  else if Code = 0 then MessageText := ''
  else MessageText := 'Python package operation failed (exit ' + IntToStr(Code) + ').';
  FState := State;
  if Assigned(FFinished) then FFinished(State, Code, MessageText);
end;

procedure TPythonPackageRunner.Cancel;
begin if Assigned(FWorker) then FWorker.Cancel end;

procedure TPythonPackageRunner.Timeout;
begin
  if Assigned(FWorker) then begin
    FTimedOut := True;
    FWorker.Cancel;
  end;
end;

end.
