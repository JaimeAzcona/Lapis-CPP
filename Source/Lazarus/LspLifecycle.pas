// SPDX-License-Identifier: GPL-2.0-or-later
unit LspLifecycle;
{$mode delphi}{$H+}

interface

uses Classes, SysUtils, LspClient;

type
  // Owns exactly one transport. No reference to the session or its editors
  // escapes to the launch worker or to the shutdown queue.
  TLspLaunch = class(TThread)
  private
    FClient: TLspClient;
    FExe, FArgs, FError: String;
    FStarted, FMissing: Boolean;
    FDeadline: QWord;
  protected
    procedure Execute; override;
  public
    constructor Create(const Exe, Args: String);
    destructor Destroy; override;
    function Attach: TLspClient;
    procedure Retire;
    property Error: String read FError;
    property Missing: Boolean read FMissing;
  end;

function PendingLspShutdowns: Integer;

implementation

uses Windows, ExtCtrls, SyncObjs, Generics.Collections;

type
  TClosingServers = class
    Items: TObjectList<TLspLaunch>;
    Timer: TTimer;
    constructor Create;
    destructor Destroy; override;
    procedure Poll(Sender: TObject);
    // Frees what has ended. AtExit gives no grace. True once nothing is left.
    function Reap(AtExit: Boolean): Boolean;
  end;

var
  Closing: TClosingServers;
  LaunchLock: TCriticalSection;

function CancelThreadIO(Thread: THandle): BOOL; stdcall; external 'kernel32.dll' name 'CancelSynchronousIo';

constructor TLspLaunch.Create(const Exe, Args: String);
begin
  inherited Create(True);
  FExe := Exe;
  FArgs := Args;
  FClient := TLspClient.Create;
  Start;
end;

destructor TLspLaunch.Destroy;
begin
  inherited Destroy;
  FClient.Free;
end;

procedure TLspLaunch.Execute;
begin
  try
    FMissing := (FExe = '') or not FileExists(FExe);
    if FMissing then Exit;
    // Do not let simultaneous launches inherit each other's child pipe ends.
    LaunchLock.Enter;
    try
      FStarted := FClient.Launch(FExe, FArgs, ExtractFilePath(FExe), FError);
    finally
      LaunchLock.Leave;
    end;
  except
    on E: Exception do FError := E.Message;
  end;
end;

function TLspLaunch.Attach: TLspClient;
begin
  if not Finished or not FStarted then Exit(nil);
  FClient.BeginIO;
  Result := FClient;
end;

procedure TLspLaunch.Retire;
begin
  if Finished then FClient.BeginClose;
  FDeadline := GetTickCount64 + 2000;
  if Closing = nil then Closing := TClosingServers.Create;
  Closing.Items.Add(Self);
  Closing.Timer.Enabled := True;
end;

constructor TClosingServers.Create;
begin
  inherited Create;
  Items := TObjectList<TLspLaunch>.Create(True);
  Timer := TTimer.Create(nil);
  Timer.Enabled := False;
  Timer.Interval := 25;
  Timer.OnTimer := Poll;
end;

// The IDE exits. All servers end side by side, so the wait is one LspStopLimit
// however many there are. What has not ended by then may still be in use by a
// thread: it is left to the operating system, which ends the process next.
destructor TClosingServers.Destroy;
var Limit: QWord;
begin
  Timer.Free;
  Limit := GetTickCount64 + LspStopLimit;
  while not Reap(True) and (GetTickCount64 < Limit) do Sleep(5);
  if Items.Count <> 0 then begin
    Items.OwnsObjects := False;
    LaunchLock := nil; // an unfinished launch may hold it
  end;
  Items.Free;
  inherited;
end;

function TClosingServers.Reap(AtExit: Boolean): Boolean;
var I: Integer; Job: TLspLaunch;
begin
  for I := Items.Count - 1 downto 0 do begin
    Job := Items[I];
    if not Job.Finished then begin
      // Such as a server path on a network drive that does not answer.
      if AtExit then CancelThreadIO(Job.Handle);
    end else if Job.FClient.ReadyToFree(AtExit or (GetTickCount64 >= Job.FDeadline)) then
      Items.Delete(I);
  end;
  Result := Items.Count = 0;
end;

procedure TClosingServers.Poll(Sender: TObject);
begin
  Timer.Enabled := False;
  Timer.Enabled := not Reap(False);
end;

function PendingLspShutdowns: Integer;
begin
  if Closing = nil then Exit(0);
  Result := Closing.Items.Count;
end;

initialization
  LaunchLock := TCriticalSection.Create;
finalization
  Closing.Free;
  LaunchLock.Free;
end.
