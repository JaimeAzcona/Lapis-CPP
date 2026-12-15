// SPDX-License-Identifier: GPL-2.0-or-later
// Windows directory notifications are consumed off the UI thread. No LCL objects
// are touched by the worker; the form takes completed snapshots on its timer.
unit PythonFolderWatch;
{$mode delphi}{$H+}
interface
uses Classes, SysUtils, Windows;

type
  TPythonFolderWatch = class(TThread)
  private
    FRoot: String;
    FStop: THandle;
    FLock: TRTLCriticalSection;
    FFiles: TStringList;
    FProblem: String;
    FPending: Boolean;
    procedure Scan;
    procedure ReportProblem(const Problem: String);
    function Relevant(const Name: String): Boolean;
  protected
    procedure Execute; override;
  public
    constructor Create(const Root: String);
    destructor Destroy; override;
    // Signal only. A cleanup thread releases the worker after its I/O completes.
    procedure Stop;
    function Take(Files: TStrings; out Problem: String): Boolean;
  end;

function ActivePythonWatches: Integer;

implementation
uses PythonProject, LclPythonFold, StrUtils;

function WatchReadDirectoryChanges(Directory: THandle; Buffer: Pointer; Size: DWORD;
  Subtree: BOOL; Filter: DWORD; Bytes: PDWORD; Overlapped: POverlapped;
  Completion: Pointer): BOOL; stdcall; external 'kernel32' name 'ReadDirectoryChangesW';
function WatchCancelIo(Handle: THandle; Overlapped: POverlapped): BOOL; stdcall;
  external 'kernel32' name 'CancelIoEx';

type
  TNotifyHeader = packed record
    NextOffset, Action, NameBytes: DWORD;
  end;
  PNotifyHeader = ^TNotifyHeader;

type
  TWatchReaper = class(TThread)
    Watch: TPythonFolderWatch;
    constructor Create(AWatch: TPythonFolderWatch);
    procedure Execute; override;
  end;

constructor TWatchReaper.Create(AWatch: TPythonFolderWatch);
begin
  inherited Create(True);
  Watch := AWatch;
  FreeOnTerminate := True;
end;

procedure TWatchReaper.Execute;
begin
  Watch.WaitFor;
  Watch.Free;
end;

var WatchCount: LongInt;

function ActivePythonWatches: Integer;
begin
  Result := InterlockedCompareExchange(WatchCount, 0, 0);
end;

constructor TPythonFolderWatch.Create(const Root: String);
begin
  inherited Create(True);
  FRoot := Root;
  InitializeCriticalSection(FLock);
  InterlockedIncrement(WatchCount);
  FFiles := TStringList.Create;
  FStop := CreateEvent(nil, True, False, nil);
  if FStop = 0 then raise EOSError.Create('Cannot create folder watch stop event');
  Start;
end;

destructor TPythonFolderWatch.Destroy;
begin
  FFiles.Free;
  DeleteCriticalSection(FLock);
  if FStop <> 0 then CloseHandle(FStop);
  InterlockedDecrement(WatchCount);
  inherited Destroy;
end;

procedure TPythonFolderWatch.Stop;
var Reaper: TWatchReaper;
begin
  Reaper := TWatchReaper.Create(Self);
  SetEvent(FStop);
  Reaper.Start;
end;

function TPythonFolderWatch.Take(Files: TStrings; out Problem: String): Boolean;
begin
  EnterCriticalSection(FLock);
  try
    Result := FPending;
    if Result then begin
      Files.Assign(FFiles);
      Problem := FProblem;
      FPending := False;
    end;
  finally LeaveCriticalSection(FLock) end;
end;

procedure TPythonFolderWatch.ReportProblem(const Problem: String);
begin
  EnterCriticalSection(FLock);
  try
    if FProblem <> Problem then FPending := True;
    FProblem := Problem;
  finally LeaveCriticalSection(FLock) end;
end;

procedure TPythonFolderWatch.Scan;
var Files: TStringList; Problem: String; Good: Boolean;
begin
  Files := TStringList.Create;
  try
    try
      Good := TryPythonFolderFiles(FRoot, Files, Problem);
    except
      on E: Exception do begin Good := False; Problem := E.Message end;
    end;
    EnterCriticalSection(FLock);
    try
      if Good then FFiles.Assign(Files);
      if Good or (Problem <> FProblem) then FPending := True;
      FProblem := Problem;
    finally LeaveCriticalSection(FLock) end;
  finally Files.Free end;
end;

function TPythonFolderWatch.Relevant(const Name: String): Boolean;
var Parts: TStringArray; I: Integer; Part, Dir, Prefix: String; Wide: UnicodeString; Attr: DWORD;
begin
  Result := False;
  Parts := Name.Split(['\', '/']);
  if Length(Parts) = 0 then Exit;
  Dir := FRoot;
  for I := 0 to High(Parts) do begin
    Part := Parts[I];
    if Part = '' then Exit;
    if I = High(Parts) then begin
      if PythonFile(Part) or SameText(Part, 'pyvenv.cfg') then Exit(True);
    end;
    if (Part[1] = '.') or SameText(Part, '__pycache__') or SameText(Part, 'node_modules') or
       SameText(Part, 'venv') or SameText(Part, 'env') then Exit;
    Dir := IncludeTrailingPathDelimiter(Dir) + Part;
    if (I < High(Parts)) and FileExists(Dir + '\pyvenv.cfg') and
       not SameText(Parts[High(Parts)], 'pyvenv.cfg') then Exit;
  end;
  // Directory moves can carry sources without individual file notifications.
  // Ignore unrelated files and removed directories that contained no sources.
  Wide := UTF8Decode(IncludeTrailingPathDelimiter(FRoot) + Name);
  Attr := GetFileAttributesW(PWideChar(Wide));
  if (Attr <> INVALID_FILE_ATTRIBUTES) and ((Attr and FILE_ATTRIBUTE_DIRECTORY) <> 0) then Exit(True);
  Prefix := IncludeTrailingPathDelimiter(Name);
  for I := 0 to FFiles.Count - 1 do
    if StartsText(Prefix, FFiles[I]) then Exit(True);
end;

procedure TPythonFolderWatch.Execute;
var DirectoryHandle, EventHandle: THandle; Handles: array[0..1] of THandle;
  Overlap: TOverlapped; Buffer: array[0..65535] of Byte; Bytes, Wait: DWORD;
  Header: PNotifyHeader; Offset: DWORD; Name: UnicodeString; WideRoot: UnicodeString;
  Dirty, Outstanding, Initial: Boolean; FirstChange: QWord; Attr: DWORD;
begin
  FirstChange := 0;
  WideRoot := UTF8Decode(FRoot);
  while WaitForSingleObject(FStop, 0) = WAIT_TIMEOUT do begin
    DirectoryHandle := CreateFileW(PWideChar(WideRoot), FILE_LIST_DIRECTORY,
      FILE_SHARE_READ or FILE_SHARE_WRITE or FILE_SHARE_DELETE, nil, OPEN_EXISTING,
      FILE_FLAG_BACKUP_SEMANTICS or FILE_FLAG_OVERLAPPED, 0);
    if DirectoryHandle = INVALID_HANDLE_VALUE then begin
      ReportProblem('Cannot watch Python folder: ' + FRoot);
      if WaitForSingleObject(FStop, 5000) <> WAIT_TIMEOUT then Break;
      Continue;
    end;
    EventHandle := CreateEvent(nil, True, False, nil);
    if EventHandle = 0 then begin
      CloseHandle(DirectoryHandle);
      ReportProblem('Cannot create directory notification event for ' + FRoot);
      if WaitForSingleObject(FStop, 5000) <> WAIT_TIMEOUT then Break;
      Continue;
    end;
    Outstanding := False;
    try
      Handles[0] := FStop;
      Handles[1] := EventHandle;
      Dirty := False;
      Initial := True;
      while WaitForSingleObject(FStop, 0) = WAIT_TIMEOUT do begin
        FillChar(Overlap, SizeOf(Overlap), 0);
        Overlap.hEvent := EventHandle;
        ResetEvent(EventHandle);
        if not WatchReadDirectoryChanges(DirectoryHandle, @Buffer[0], SizeOf(Buffer), True,
          FILE_NOTIFY_CHANGE_FILE_NAME or FILE_NOTIFY_CHANGE_DIR_NAME, nil, @Overlap, nil) then begin
          ReportProblem('Directory notifications unavailable for ' + FRoot);
          Break;
        end;
        Outstanding := True;
        if Initial then begin
          Scan; // Initial snapshot after the notification request is armed.
          Initial := False;
        end;
        repeat
          if Dirty then Wait := WaitForMultipleObjects(2, @Handles[0], False, 400)
          else Wait := WaitForMultipleObjects(2, @Handles[0], False, 5000);
          if Wait = WAIT_OBJECT_0 then Exit;
          if Wait = WAIT_OBJECT_0 + 1 then Break;
          if Wait <> WAIT_TIMEOUT then Break;
          if Dirty then begin
            Scan;
            Dirty := False;
            FirstChange := 0;
          end else begin
            Attr := GetFileAttributesW(PWideChar(WideRoot));
            if (Attr = INVALID_FILE_ATTRIBUTES) or ((Attr and FILE_ATTRIBUTE_DIRECTORY) = 0) then begin
              Scan;
              Break;
            end;
            if FProblem <> '' then Scan;
          end;
        until False;
        if Wait <> WAIT_OBJECT_0 + 1 then Break;
        if not GetOverlappedResult(DirectoryHandle, Overlap, Bytes, False) then Break;
        Outstanding := False;
        if Bytes = 0 then Dirty := True
        else begin
          Offset := 0;
          repeat
            if Offset + SizeOf(TNotifyHeader) > Bytes then begin Dirty := True; Break end;
            Header := PNotifyHeader(@Buffer[Offset]);
            if (Header^.NameBytes mod 2 <> 0) or
              (Offset + SizeOf(TNotifyHeader) + Header^.NameBytes > Bytes) then begin Dirty := True; Break end;
            SetString(Name, PWideChar(PtrUInt(Header) + SizeOf(TNotifyHeader)), Header^.NameBytes div 2);
            if Relevant(UTF8Encode(Name)) then Dirty := True;
            if Header^.NextOffset = 0 then Break;
            if Header^.NextOffset > Bytes - Offset then begin Dirty := True; Break end;
            Inc(Offset, Header^.NextOffset);
          until False;
        end;
        // Coalesce bursts while bounding the delay for continuous changes.
        if Dirty then begin
          if FirstChange = 0 then FirstChange := GetTickCount64;
          if GetTickCount64 - FirstChange >= 2000 then begin
            Scan;
            Dirty := False;
            FirstChange := 0;
          end;
        end else FirstChange := 0;
      end;
    finally
      if Outstanding then begin
        WatchCancelIo(DirectoryHandle, @Overlap);
        GetOverlappedResult(DirectoryHandle, Overlap, Bytes, True);
      end;
      CloseHandle(EventHandle);
      CloseHandle(DirectoryHandle);
    end;
    FirstChange := 0;
    if WaitForSingleObject(FStop, 5000) <> WAIT_TIMEOUT then Break;
  end;
end;

end.
