// SPDX-License-Identifier: GPL-2.0-or-later
// Harness only. A bounded text search that chooses which files are worth a
// question to the language server. Its result is a list of files, never a
// place in one: text cannot say what a name means, so nothing here can become
// a caller, a target or an edge. Every file that was not searched is reported
// with a reason, and nothing is kept on disk.
unit CandidateScan;

{$mode delphi}{$H+}

interface

uses Windows, Classes, SysUtils, SyncObjs, Generics.Collections;

type
  TScanState = (
    ssNoMatch,    // searched to its end without a match
    ssAsk,        // contains the name
    ssMissing,    // gone since the list was made
    ssUnreadable,
    ssNotLocal,   // a network or device path, or content that only the cloud has
    ssTooLarge,
    ssBinary,     // has a NUL character, which UTF-16 text has too
    ssFileLimit, ssHitLimit, ssByteLimit, ssCancelled);

  TScanItem = record
    Path: String;
    State: TScanState;
    Hits: Integer; // how often the name occurs in the text; no positions, on purpose
  end;

  // Unsaved text of an open file. It replaces the file on disk.
  TScanBuffer = record Path, Text: String end;

  TScanLimits = record
    FileBytes, TotalBytes: Int64;
    Files, Hits: Integer; // files read, occurrences of the name
    class function Standard: TScanLimits; static;
  end;

  // Create, call Take from a timer until it returns False, then Free.
  TCandidateScan = class
  private type
    TWorker = class(TThread)
      Owner: TCandidateScan;
      procedure Execute; override;
    end;
  private
    FLock: TCriticalSection;
    FWorker: TWorker;
    FFiles: TArray<String>;
    FOpen: TArray<TScanBuffer>;
    FBuffers: TDictionary<String, String>;
    FName: String;
    FLimits: TScanLimits;
    FStop, FDone: Boolean;
    FOut: TArray<TScanItem>;
    FReady, FTaken: Integer;
    FHits, FRead: Integer;
    FBytes: Int64;
    FData: TBytes;
    procedure Run;
    function Search(const Path: String; out Hits: Integer): TScanState;
    function Load(const Path: String; out Size: Integer): TScanState;
    function Count(P: PAnsiChar; Size: Integer): Integer;
  public
    constructor Create(const Files: TArray<String>; const Name: String; const Open: TArray<TScanBuffer>;
      const Limits: TScanLimits);
    destructor Destroy; override; // cancels and waits for the thread
    // Returns at once. Files not yet searched are then reported as cancelled.
    procedure Cancel;
    // The next items, at most Limit. False once all have been taken.
    function Take(Limit: Integer; out Items: TArray<TScanItem>): Boolean;
    function Finished: Boolean; // the thread has ended its work
  end;

const
  ScanStateName: array[TScanState] of String = ('no match', 'ask', 'missing', 'unreadable', 'not local',
    'too large', 'binary', 'file limit', 'hit limit', 'byte limit', 'cancelled');

implementation

const Piece = 64 * 1024; // read between two looks at the stop flag

function CancelSynchronousIo(Thread: THandle): BOOL; stdcall; external 'kernel32.dll';

class function TScanLimits.Standard: TScanLimits;
begin
  Result.FileBytes := 2 * 1024 * 1024;
  Result.TotalBytes := 256 * 1024 * 1024;
  Result.Files := 20000;
  Result.Hits := 5000;
end;

procedure TCandidateScan.TWorker.Execute;
begin
  Owner.Run;
end;

constructor TCandidateScan.Create(const Files: TArray<String>; const Name: String; const Open: TArray<TScanBuffer>;
  const Limits: TScanLimits);
begin
  inherited Create;
  FLock := TCriticalSection.Create;
  FBuffers := TDictionary<String, String>.Create;
  FFiles := Copy(Files);
  FOpen := Copy(Open);
  FName := Name;
  UniqueString(FName);
  FLimits := Limits;
  SetLength(FOut, Length(FFiles));
  FWorker := TWorker.Create(True);
  FWorker.Owner := Self;
  FWorker.Priority := tpLower;
  FWorker.Start;
end;

destructor TCandidateScan.Destroy;
begin
  if FWorker <> nil then begin
    Cancel;
    // The first call may come between two reads and find nothing to end.
    while WaitForSingleObject(FWorker.Handle, 20) = WAIT_TIMEOUT do CancelSynchronousIo(FWorker.Handle);
    FWorker.Free;
  end;
  FBuffers.Free;
  FLock.Free;
  inherited;
end;

procedure TCandidateScan.Cancel;
begin
  FStop := True;
  CancelSynchronousIo(FWorker.Handle);
end;

function TCandidateScan.Finished: Boolean;
begin
  FLock.Enter;
  try Result := FDone finally FLock.Leave end;
end;

function TCandidateScan.Take(Limit: Integer; out Items: TArray<TScanItem>): Boolean;
var N, I: Integer;
begin
  FLock.Enter;
  try
    N := FReady - FTaken;
    Result := not FDone or (N > 0);
  finally FLock.Leave end;
  if N > Limit then N := Limit;
  SetLength(Items, N);
  // The thread no longer touches items below FReady.
  for I := 0 to N - 1 do begin
    Items[I] := FOut[FTaken + I];
    FOut[FTaken + I] := Default(TScanItem);
  end;
  Inc(FTaken, N);
end;

procedure TCandidateScan.Run;
var I: Integer; Item: TScanItem; Rest: TScanState; Buffer: TScanBuffer;
begin
  Rest := ssNoMatch;
  try
    for Buffer in FOpen do FBuffers.AddOrSetValue(LowerCase(Buffer.Path), Buffer.Text);
  except
    // Without the open text the disk would answer for it, which is wrong.
    Rest := ssUnreadable;
  end;
  for I := 0 to High(FFiles) do begin
    Item.Path := FFiles[I];
    Item.Hits := 0;
    if FStop then Rest := ssCancelled
    else if Rest <> ssNoMatch then
    else if FRead >= FLimits.Files then Rest := ssFileLimit
    else if FHits >= FLimits.Hits then Rest := ssHitLimit
    else if FBytes >= FLimits.TotalBytes then Rest := ssByteLimit;
    Item.State := Rest;
    if Rest = ssNoMatch then
      try
        Item.State := Search(Item.Path, Item.Hits);
      except
        on Exception do Item.State := ssUnreadable;
      end;
    if FStop and (Item.State <> ssAsk) then Item.State := ssCancelled;
    FLock.Enter;
    try
      FOut[I] := Item;
      FReady := I + 1;
    finally FLock.Leave end;
  end;
  FLock.Enter;
  try FDone := True finally FLock.Leave end;
end;

function TCandidateScan.Search(const Path: String; out Hits: Integer): TScanState;
var Text: String; Data: PAnsiChar; Size: Integer;
begin
  Hits := 0;
  Inc(FRead);
  if FBuffers.TryGetValue(LowerCase(Path), Text) then begin
    if Length(Text) > FLimits.FileBytes then Exit(ssTooLarge);
    Data := PAnsiChar(Text);
    Size := Length(Text);
  end else begin
    Result := Load(Path, Size);
    if Result <> ssNoMatch then Exit;
    Data := PAnsiChar(FData);
  end;
  Inc(FBytes, Size);
  if (Size > 0) and (IndexByte(Data^, Size, 0) >= 0) then Exit(ssBinary);
  Hits := Count(Data, Size);
  Inc(FHits, Hits);
  if Hits > 0 then Result := ssAsk else Result := ssNoMatch;
end;

// ssNoMatch: the whole file is in FData.
function TCandidateScan.Load(const Path: String; out Size: Integer): TScanState;
const Remote = FILE_ATTRIBUTE_OFFLINE or $00040000 or $00400000; // recall on open, on data access
var Name: UnicodeString; F: THandle; Got, Attributes: DWORD;
begin
  Size := 0;
  Name := UTF8Decode(Path);
  if (Copy(Name, 1, 2) = '\\') or (Copy(Name, 1, 2) = '//') then Exit(ssNotLocal);
  if Length(Name) >= 248 then Name := '\\?\' + Name;
  Attributes := GetFileAttributesW(PWideChar(Name));
  if Attributes = INVALID_FILE_ATTRIBUTES then begin
    if GetLastError in [ERROR_FILE_NOT_FOUND, ERROR_PATH_NOT_FOUND] then Exit(ssMissing);
    Exit(ssUnreadable);
  end;
  if Attributes and Remote <> 0 then Exit(ssNotLocal);
  if Attributes and FILE_ATTRIBUTE_DIRECTORY <> 0 then Exit(ssUnreadable);
  // Never in the way of a compiler, an editor or a user who deletes the file.
  F := CreateFileW(PWideChar(Name), GENERIC_READ, FILE_SHARE_READ or FILE_SHARE_WRITE or FILE_SHARE_DELETE, nil,
    OPEN_EXISTING, FILE_FLAG_SEQUENTIAL_SCAN, 0);
  if F = INVALID_HANDLE_VALUE then begin
    if GetLastError in [ERROR_FILE_NOT_FOUND, ERROR_PATH_NOT_FOUND] then Exit(ssMissing);
    Exit(ssUnreadable);
  end;
  try
    if GetFileType(F) <> FILE_TYPE_DISK then Exit(ssNotLocal);
    // What is read counts, not the size of a moment ago.
    repeat
      if FStop then Exit(ssCancelled);
      if Length(FData) < Size + Piece then SetLength(FData, 2 * Size + Piece);
      if not ReadFile(F, FData[Size], Piece, Got, nil) then begin
        if FStop then Exit(ssCancelled);
        Exit(ssUnreadable);
      end;
      Inc(Size, Got);
      if Size > FLimits.FileBytes then Exit(ssTooLarge);
    until Got = 0;
  finally CloseHandle(F) end;
  Result := ssNoMatch;
end;

// A neighbour outside ASCII ends a name here. That can only add a file, and one
// question too many is better than a caller left out without a word.
function TCandidateScan.Count(P: PAnsiChar; Size: Integer): Integer;
const Letters = ['A'..'Z', 'a'..'z', '0'..'9', '_', '$'];
var N, At, Next: Integer;
begin
  Result := 0;
  N := Length(FName);
  if N = 0 then Exit;
  At := 0;
  while At + N <= Size do begin
    Next := IndexByte(P[At], Size - At - N + 1, Byte(FName[1]));
    if (Next < 0) or FStop then Exit;
    Inc(At, Next);
    if CompareByte(P[At], FName[1], N) = 0 then begin
      if ((At = 0) or not (P[At - 1] in Letters)) and ((At + N = Size) or not (P[At + N] in Letters)) then begin
        Inc(Result);
        if FHits + Result >= FLimits.Hits then Exit;
      end;
      Inc(At, N);
    end else Inc(At);
  end;
end;

end.
