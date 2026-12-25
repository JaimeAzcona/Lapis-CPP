// SPDX-License-Identifier: GPL-2.0-or-later
// Files that other programs change below the root of a language server. Windows
// reports them to a thread of their own, which waits without using the processor.
// It filters by name, collects for a short time and keeps one bounded list. The UI
// thread only takes that list. Nothing here walks through the project.
unit LspFileWatch;

{$mode delphi}{$H+}

interface

uses Windows, Classes, SysUtils, Generics.Collections;

type
  // The numbers of the protocol. Of a folder: its files came or went with it.
  TLspFileEvent = (feCreated = 1, feChanged = 2, feDeleted = 3);
  TLspFileChange = record
    Path: String;
    Event: TLspFileEvent;
    Folder: Boolean; // or a name that is gone and may have been one
    Brief: Boolean; // came and went since the last report. A server may have read it
  end;
  TLspFileChanges = TArray<TLspFileChange>;

  // Whether a file of this name matters. Called on the thread.
  TLspFileFilter = function(const Name: String): Boolean;

  TLspFileWatch = class(TThread)
  private type
    TSeen = record
      Name, Last: String; // at first and now. Only the case can differ
      Existed, Folder: Boolean;
    end;
    TKind = (nkUnknown, nkFile, nkFolder);
  private
    FRoot: String;
    FFilter: TLspFileFilter;
    FStop, FSignal: THandle;
    FLock: TRTLCriticalSection; // guards the next four
    FReady: TDictionary<String, TLspFileChange>;
    FMany, FFull: Boolean;
    FNews: Boolean; // something was noticed that is not in FReady yet
    FUnsettled: LongInt; // FNews or FFull, to be read without the lock
    // On the thread only.
    FSeen: TDictionary<String, TSeen>; // by relative name
    FFlood: Boolean;
    FPlain, FHeard: Boolean; // the notices have no attributes; at least one has come
    procedure Settle;
    procedure Noticed;
    function Listen(Folder: THandle; Buffer: PByte; var Overlap: TOverlapped): Boolean;
    function LongName(const Name: String): String;
    function Note(Name: String; Action: DWORD; Kind: TKind): Boolean;
    function Read(Buffer: PByte; Size: DWORD): Boolean;
    procedure Flood;
    procedure Publish;
    function Skipped(const Name: String): Boolean;
    function SameRoot(Folder: THandle): Boolean;
    function HasFiles(const Folder: String; Depth: Integer; var Budget: Integer): Boolean;
    procedure Wait(Folder: THandle; Lost: Boolean);
  protected
    procedure Execute; override;
  public
    constructor Create(const Root: String; Filter: TLspFileFilter);
    destructor Destroy; override;
    // Returns at once. The thread ends and frees itself soon after.
    procedure Stop;
    // Many: more than can be named, or some may be missing. Then the list is empty.
    function Take(out Changes: TLspFileChanges; out Many: Boolean): Boolean;
    // Windows reported something that Take has not returned yet. Any thread, no lock.
    function Unsettled: Boolean;
  end;

  TLspWatchCounts = record Notices, Reports, Floods: Int64 end;

const
  LspWatchFiles = 200; // more changes at once are reported as Many

var
  // A change is reported when nothing more came for this long, but not later than
  // LspWatchLongest after the first one. Variables only so that tests need not wait.
  LspWatchQuiet: Cardinal = 500;
  LspWatchLongest: Cardinal = 3000;
  LspWatchRetry: Cardinal = 5000; // for a folder that is not there, or is another one now
  LspWatchOff: Boolean; // for measurements: sessions get no watch
  LspWatchCounts: TLspWatchCounts; // of all watches, for measurements
  LspWatchPlain: Boolean; // for tests: as on a Windows that does not say what a name is

// Of the write time and the size, 0 without a file.
function LspFileStamp(const Path: String): Int64;
// A drive, or a folder around the user's or the system's files. Only the files
// directly in it are watched.
function LspWideRoot(const Root: String): Boolean;
function ActiveLspWatches: Integer;

implementation

uses StrUtils, Math, LspDocuments;

const
  BufferSize = 64 * 1024; // more is not allowed for a folder on another computer
  ActionAdded = 1; ActionRemoved = 2; ActionModified = 3; ActionOldName = 4; ActionNewName = 5;

function ReadDirectoryChanges(Directory: THandle; Buffer: Pointer; Size: DWORD; Subtree: BOOL; Filter: DWORD;
  Bytes: PDWORD; Overlapped: POverlapped; Completion: Pointer): BOOL; stdcall; external 'kernel32' name 'ReadDirectoryChangesW';
function CancelIoOf(Handle: THandle; Overlapped: POverlapped): BOOL; stdcall; external 'kernel32' name 'CancelIoEx';
function GetLongPathNameW(Short, Long: PWideChar; Size: DWORD): DWORD; stdcall; external 'kernel32';

type
  TNotice = packed record NextOffset, Action, NameBytes: DWORD end;
  PNotice = ^TNotice;
  // Since Windows 10 1709. A name that is gone comes with its attributes too.
  TWideNotice = packed record
    NextOffset, Action: DWORD;
    Times: array[0..3] of Int64;
    Allocated, Size: Int64;
    Attributes, Tag: DWORD;
    Id, ParentId: Int64;
    NameBytes: DWORD;
  end;
  PWideNotice = ^TWideNotice;
  TReadWide = function(Directory: THandle; Buffer: Pointer; Size: DWORD; Subtree: BOOL; Filter: DWORD;
    Bytes: PDWORD; Overlapped: POverlapped; Completion: Pointer; Kind: DWORD): BOOL; stdcall;

const ExtendedNotices = 2;

var Watches: LongInt;

function ActiveLspWatches: Integer;
begin
  Result := InterlockedExchangeAdd(Watches, 0);
end;

// The program does not declare that it knows long paths. Then Windows wants this form.
function Whole(const Path: String; Always: Boolean = False): UnicodeString;
begin
  Result := UTF8Decode(Path);
  if StartsStr('\\?\', Path) or not Always and (Length(Result) < 240) then Exit;
  Result := UTF8Decode(ExpandFileName(Path));
  if StartsStr('\\', Path) then Result := '\\?\UNC' + Copy(Result, 2, MaxInt) else Result := '\\?\' + Result;
end;

function Attributes(const Path: String; out Data: TWin32FileAttributeData): Boolean;
begin
  Result := GetFileAttributesExW(PWideChar(Whole(Path)), GetFileExInfoStandard, @Data);
end;

function LspFileStamp(const Path: String): Int64;
var Data: TWin32FileAttributeData;
begin
  if not Attributes(Path, Data) then Exit(0);
  Result := (Int64(Data.ftLastWriteTime.dwHighDateTime) shl 32 or Data.ftLastWriteTime.dwLowDateTime) xor
    (Int64(Data.nFileSizeLow) shl 24);
end;

function LspWideRoot(const Root: String): Boolean;
var Full, Name, Around: String;
begin
  Full := IncludeTrailingPathDelimiter(ExpandFileName(Root));
  if ExtractFileDir(ExcludeTrailingPathDelimiter(Full)) = ExcludeTrailingPathDelimiter(Full) then Exit(True);
  if Length(Full) <= 3 then Exit(True);
  for Name in TArray<String>.Create('USERPROFILE', 'SystemRoot', 'ProgramFiles', 'ProgramFiles(x86)') do begin
    Around := GetEnvironmentVariable(Name);
    if (Around <> '') and StartsText(Full, IncludeTrailingPathDelimiter(Around)) then Exit(True);
  end;
  Result := False;
end;

constructor TLspFileWatch.Create(const Root: String; Filter: TLspFileFilter);
begin
  inherited Create(True);
  FRoot := IncludeTrailingPathDelimiter(Root);
  FFilter := Filter;
  FReady := TDictionary<String, TLspFileChange>.Create;
  FSeen := TDictionary<String, TSeen>.Create;
  InitializeCriticalSection(FLock);
  InterlockedIncrement(Watches);
  FStop := CreateEvent(nil, True, False, nil);
  FSignal := CreateEvent(nil, True, False, nil);
  if (FStop = 0) or (FSignal = 0) then raise EOSError.Create('Cannot create an event for the file watch');
  Start;
end;

destructor TLspFileWatch.Destroy;
begin
  if FStop <> 0 then SetEvent(FStop);
  inherited; // waits for the thread, unless it is freeing itself
  FReady.Free;
  FSeen.Free;
  DeleteCriticalSection(FLock);
  if FStop <> 0 then CloseHandle(FStop);
  if FSignal <> 0 then CloseHandle(FSignal);
  InterlockedDecrement(Watches);
end;

// Needs no second thread that could fail to start. Execute does not end before FStop is
// set, so it cannot have missed FreeOnTerminate, and its creator has long returned from
// Start, which still writes to the object after the thread runs.
procedure TLspFileWatch.Stop;
begin
  FreeOnTerminate := True;
  SetEvent(FStop); // from here on it may be gone
end;

function TLspFileWatch.Unsettled: Boolean;
begin
  Result := InterlockedExchangeAdd(FUnsettled, 0) <> 0;
end;

// With the lock held.
procedure TLspFileWatch.Settle;
begin
  InterlockedExchange(FUnsettled, Ord(FNews or FFull));
end;

// Something that matters. First the mark, then the count: whoever sees the new count
// also sees that the servers do not know of it yet.
procedure TLspFileWatch.Noticed;
begin
  if not FNews then begin // only this thread changes it
    EnterCriticalSection(FLock);
    FNews := True;
    Settle;
    LeaveCriticalSection(FLock);
  end;
  LspDiskTouched;
end;

function TLspFileWatch.Take(out Changes: TLspFileChanges; out Many: Boolean): Boolean;
begin
  Changes := nil;
  EnterCriticalSection(FLock);
  try
    Result := FFull;
    Many := FMany;
    if Result and not Many then Changes := FReady.Values.ToArray;
    FReady.Clear;
    FFull := False;
    FMany := False;
    Settle; // not if something came after this report
  finally LeaveCriticalSection(FLock) end;
end;

procedure TLspFileWatch.Flood;
begin
  if not FFlood then Inc(LspWatchCounts.Floods);
  Noticed;
  FFlood := True;
  FSeen.Clear;
end;

// Files of tools and packages, which nobody edits and which come by the thousand.
function TLspFileWatch.Skipped(const Name: String): Boolean;
var Part, Folder: String; Data: TWin32FileAttributeData;
begin
  Folder := FRoot;
  for Part in Name.Split(['\']) do begin
    if Part = '' then Continue;
    if (Part[1] = '.') or MatchText(Part, ['__pycache__', 'node_modules', 'CMakeFiles']) then Exit(True);
    Folder := Folder + Part + '\';
    if MatchText(Part, ['venv', 'env']) and Attributes(Folder + 'pyvenv.cfg', Data) then Exit(True);
  end;
  Result := False;
end;

// Some programs use the short form of a name, such as PYPROJ~1.TOM. The same name if it
// has no other form, or if the file is gone.
function TLspFileWatch.LongName(const Name: String): String;
  function Full(const Path: String): String;
  var Wide: UnicodeString; Size: DWORD;
  begin
    Result := '';
    Size := GetLongPathNameW(PWideChar(Whole(Path, True)), nil, 0);
    if Size = 0 then Exit;
    SetLength(Wide, Size);
    Size := GetLongPathNameW(PWideChar(Whole(Path, True)), PWideChar(Wide), Size);
    if (Size > 0) and (Size < DWORD(Length(Wide))) then Result := UTF8Encode(Copy(Wide, 1, Size));
  end;
var Root, Path: String;
begin
  Root := Full(FRoot);
  Path := Full(FRoot + Name);
  if (Root <> '') and (Length(Path) > Length(Root)) and StartsText(Root, Path) then Result := Copy(Path, Length(Root) + 1, MaxInt)
  else if (Path = '') and (ExtractFileDir(Name) <> '') and (Pos('~', ExtractFileDir(Name)) > 0) then
    Result := LongName(ExtractFileDir(Name)) + '\' + ExtractFileName(Name)
  else Result := Name;
end;

// True if the change matters.
function TLspFileWatch.Note(Name: String; Action: DWORD; Kind: TKind): Boolean;
var Seen: TSeen; Known: Boolean; Key: String; Data: TWin32FileAttributeData; I: Integer;
begin
  Result := False;
  I := Pos('~', Name);
  if (I > 0) and (I < Length(Name)) and (Name[I + 1] in ['0'..'9']) then Name := LongName(Name);
  Known := (Kind <> nkFolder) and FFilter(ExtractFileName(Name));
  if FFlood then begin
    if Known then Noticed;
    Exit(Known);
  end;
  if not Known then begin
    // A folder can be moved with all its files in one notice.
    if (Action = ActionModified) or (Kind = nkFile) then Exit;
    if Kind = nkUnknown then begin
      // Only names that look like one are looked at, because a build writes many others.
      if ExtractFileExt(Name) <> '' then Exit;
      if (Action in [ActionAdded, ActionNewName]) and
        (not Attributes(FRoot + Name, Data) or (Data.dwFileAttributes and FILE_ATTRIBUTE_DIRECTORY = 0)) then Exit;
    end;
  end;
  if Skipped(Name) then Exit;
  Result := True;
  if (I > 0) and Known and (Action in [ActionRemoved, ActionOldName]) and (Length(ExtractFileName(Name)) <= 12) and
    (Pos('~', ExtractFileName(Name)) in [2..7]) then begin
    Flood; // deleted by its short name, and nobody can say any more what the long one was
    Exit;
  end;
  Key := AnsiLowerCase(Name);
  if not FSeen.TryGetValue(Key, Seen) then begin
    if FSeen.Count = LspWatchFiles then begin
      Flood;
      Exit;
    end;
    Seen.Name := Name;
    Seen.Last := Name;
    Seen.Existed := not (Action in [ActionAdded, ActionNewName]);
    Seen.Folder := not Known;
    FSeen.Add(Key, Seen);
  end else if (Seen.Last <> Name) and (Action in [ActionAdded, ActionNewName]) then begin
    Seen.Last := Name;
    FSeen[Key] := Seen;
  end;
  Noticed; // for each one, because a request may have been made since the last
end;

// Whether a file that matters is in a new folder. After Budget names it may be.
function TLspFileWatch.HasFiles(const Folder: String; Depth: Integer; var Budget: Integer): Boolean;
var Find: TSearchRec;
begin
  Result := False;
  if SysUtils.FindFirst(UTF8Encode(Whole(Folder + '\*')), faAnyFile, Find) <> 0 then Exit;
  try
    repeat
      if (Find.Name = '.') or (Find.Name = '..') then Continue;
      Dec(Budget);
      if (Budget < 0) or FFilter(Find.Name) then Exit(True);
      if (Find.Attr and faDirectory <> 0) and (Find.Attr and FILE_ATTRIBUTE_REPARSE_POINT = 0) and (Find.Name[1] <> '.') then
        if (Depth = 0) or HasFiles(Folder + '\' + Find.Name, Depth - 1, Budget) then Exit(True);
    until SysUtils.FindNext(Find) <> 0;
  finally SysUtils.FindClose(Find) end;
end;

type
  TNamedChange = TPair<String, TLspFileChange>;
  TNamedChanges = TList<TNamedChange>;

// What is there now decides, whatever happened in between. A file that was replaced
// has changed. One that came and went is told as well: a server that looked in
// between still believes in it. A folder is not, as nobody knows what was in it.
procedure TLspFileWatch.Publish;
var
  Item: TPair<String, TSeen>;
  New, Old: TLspFileChange;
  Data: TWin32FileAttributeData;
  Budget: Integer;
  Found: TNamedChanges;
  P: TNamedChange;

  // The key of a spelling that is gone although the file is there.
  function Former(const Path: String): String;
  begin
    Result := '*' + Path;
  end;

begin
  Found := TNamedChanges.Create;
  try
    for Item in FSeen do begin
      New.Path := FRoot + Item.Value.Last;
      New.Folder := Item.Value.Folder;
      New.Brief := False;
      if not Attributes(New.Path, Data) then begin
        New.Event := feDeleted;
        New.Brief := not Item.Value.Existed;
        if New.Brief and New.Folder then Continue;
      end else if New.Folder then begin
        Budget := 200;
        if (Data.dwFileAttributes and FILE_ATTRIBUTE_DIRECTORY = 0) or not HasFiles(New.Path, 4, Budget) then Continue;
        New.Event := feCreated;
      end else if Item.Value.Existed then New.Event := feChanged
      else New.Event := feCreated;
      if Item.Value.Existed and (Item.Value.Last <> Item.Value.Name) and (New.Event <> feDeleted) then begin
        // Renamed, but only the case. To an import that is another module.
        P.Value := New;
        P.Value.Path := FRoot + Item.Value.Name;
        P.Value.Event := feDeleted;
        P.Key := Former(P.Value.Path);
        Found.Add(P);
        New.Event := feCreated;
      end;
      P.Key := Item.Key;
      P.Value := New;
      Found.Add(P);
    end;
    EnterCriticalSection(FLock);
    try
      if FFlood then FMany := True;
      for P in Found do begin
        if FMany then Break;
        New := P.Value;
        // The UI thread has not taken the last ones yet.
        if FReady.TryGetValue(P.Key, Old) then
          if New.Event = feDeleted then begin
            New.Brief := Old.Brief or (Old.Event = feCreated);
            if New.Brief and New.Folder then begin
              FReady.Remove(P.Key);
              Continue;
            end;
          end else if (Old.Event = feCreated) or Old.Brief then New.Event := feCreated
          else if (Old.Event = feDeleted) and (New.Event = feCreated) and not New.Folder then
            if Old.Path = New.Path then New.Event := feChanged else FReady.AddOrSetValue(Former(Old.Path), Old);
        if New.Event <> feDeleted then FReady.Remove(Former(New.Path)); // spelled so again
        FReady.AddOrSetValue(P.Key, New);
        if FReady.Count > LspWatchFiles then FMany := True;
      end;
      if FMany then FReady.Clear;
      FFull := FMany or (FReady.Count > 0);
      FNews := False;
      Settle;
    finally LeaveCriticalSection(FLock) end;
  finally Found.Free end;
  Inc(LspWatchCounts.Reports);
  FSeen.Clear;
  FFlood := False;
end;

// The notices of one answer. True if one of them matters.
function TLspFileWatch.Read(Buffer: PByte; Size: DWORD): Boolean;
var At, Head, Bytes: DWORD; Notice: PNotice; Name: UnicodeString; Kind: TKind;
begin
  Result := False;
  At := 0;
  if FPlain then Head := SizeOf(TNotice) else Head := SizeOf(TWideNotice);
  repeat
    Notice := PNotice(Buffer + At); // both kinds begin alike
    Bytes := 0;
    Kind := nkUnknown;
    if At + Head <= Size then
      if FPlain then Bytes := Notice^.NameBytes
      else begin
        Bytes := PWideNotice(Notice)^.NameBytes;
        if PWideNotice(Notice)^.Attributes and FILE_ATTRIBUTE_DIRECTORY <> 0 then Kind := nkFolder
        else if PWideNotice(Notice)^.Attributes <> 0 then Kind := nkFile;
      end;
    if (At + Head > Size) or (Bytes > Size - At - Head) then begin
      Flood;
      Exit(True);
    end;
    Inc(LspWatchCounts.Notices);
    SetString(Name, PWideChar(PByte(Notice) + Head), Bytes div 2);
    if Note(UTF8Encode(Name), Notice^.Action, Kind) then Result := True;
    if (Notice^.NextOffset = 0) or (Notice^.NextOffset > Size - At) then Exit;
    Inc(At, Notice^.NextOffset);
  until False;
end;

// Asks for the next notices. If they cannot be had with attributes, then without.
function TLspFileWatch.Listen(Folder: THandle; Buffer: PByte; var Overlap: TOverlapped): Boolean;
const What = FILE_NOTIFY_CHANGE_FILE_NAME or FILE_NOTIFY_CHANGE_DIR_NAME or FILE_NOTIFY_CHANGE_LAST_WRITE;
var Wide: TReadWide; Deep: Boolean;
begin
  Deep := not LspWideRoot(FRoot);
  if not FPlain then begin
    @Wide := GetProcAddress(GetModuleHandle('kernel32.dll'), 'ReadDirectoryChangesExW');
    if Assigned(Wide) and Wide(Folder, Buffer, BufferSize, Deep, What, nil, @Overlap, nil, ExtendedNotices) then Exit(True);
    FPlain := True;
  end;
  Result := ReadDirectoryChanges(Folder, Buffer, BufferSize, Deep, What, nil, @Overlap, nil);
end;

// The handle stays with a folder that was renamed, even if there is a new one of its name.
function TLspFileWatch.SameRoot(Folder: THandle): Boolean;
var Now: THandle; A, B: TByHandleFileInformation;
begin
  Now := CreateFileW(PWideChar(Whole(FRoot)), 0, FILE_SHARE_READ or FILE_SHARE_WRITE or FILE_SHARE_DELETE,
    nil, OPEN_EXISTING, FILE_FLAG_BACKUP_SEMANTICS, 0);
  if Now = INVALID_HANDLE_VALUE then Exit(not (GetLastError in [ERROR_FILE_NOT_FOUND, ERROR_PATH_NOT_FOUND]));
  try
    Result := not GetFileInformationByHandle(Folder, @A) or not GetFileInformationByHandle(Now, @B) or
      (A.dwVolumeSerialNumber = B.dwVolumeSerialNumber) and (A.nFileIndexLow = B.nFileIndexLow) and (A.nFileIndexHigh = B.nFileIndexHigh);
  finally CloseHandle(Now) end;
end;

// Until the end, or until the folder can no longer be watched.
procedure TLspFileWatch.Wait(Folder: THandle; Lost: Boolean);
var
  Buffer: PByte;
  Overlap: TOverlapped;
  Handles: array[0..1] of THandle;
  Bytes, Got, Time: DWORD;
  First, Last, Clock, Due, Most, Check: QWord;
  Pending, Busy: Boolean;
begin
  Handles[0] := FStop;
  Handles[1] := FSignal;
  First := GetTickCount64;
  Last := First;
  Check := First + LspWatchRetry;
  Pending := False;
  Busy := False;
  GetMem(Buffer, BufferSize);
  try
    repeat
      FillChar(Overlap, SizeOf(Overlap), 0);
      Overlap.hEvent := FSignal;
      ResetEvent(FSignal);
      Busy := Listen(Folder, Buffer, Overlap);
      if not Busy then Exit;
      if Lost then Flood; // nobody knows what happened meanwhile
      Lost := False;
      repeat
        if Pending = (FFlood or (FSeen.Count > 0)) then
        else begin
          Pending := not Pending;
          First := GetTickCount64;
          Last := First;
        end;
        Due := High(Due);
        if Pending then begin
          // A flood makes the server read everything again, so it may take longer.
          Most := LspWatchLongest;
          if FFlood then Most := 4 * Most;
          Due := Last + LspWatchQuiet;
          if Due > First + Most then Due := First + Most;
        end;
        Clock := GetTickCount64;
        if Clock >= Min(Due, Check) then Time := 0 else Time := Min(Due, Check) - Clock;
        Got := WaitForMultipleObjects(2, @Handles[0], False, Time);
        if Got <> WAIT_TIMEOUT then Break;
        Clock := GetTickCount64;
        if Clock >= Due then Publish;
        if Clock >= Check then begin
          if not SameRoot(Folder) then begin
            Flood;
            Exit;
          end;
          Check := GetTickCount64 + LspWatchRetry;
        end;
      until False;
      if Got <> WAIT_OBJECT_0 + 1 then Exit;
      Busy := False;
      if not GetOverlappedResult(Folder, Overlap, Bytes, False) then begin
        // Some file systems take the question and then refuse it.
        if not FHeard then FPlain := True;
        Exit;
      end;
      FHeard := True;
      // No bytes: more came than fits.
      if Bytes = 0 then begin
        Flood;
        Last := GetTickCount64;
      end else if Read(Buffer, Bytes) then Last := GetTickCount64;
    until False;
  finally
    if Busy then begin
      CancelIoOf(Folder, @Overlap);
      GetOverlappedResult(Folder, Overlap, Bytes, True); // the buffer is in use until then
    end;
    FreeMem(Buffer);
  end;
end;

procedure TLspFileWatch.Execute;
var Folder: THandle; Lost: Boolean;
begin
  Lost := False;
  FPlain := LspWatchPlain;
  repeat
    try
      Folder := CreateFileW(PWideChar(Whole(FRoot)), FILE_LIST_DIRECTORY, FILE_SHARE_READ or FILE_SHARE_WRITE or FILE_SHARE_DELETE,
        nil, OPEN_EXISTING, FILE_FLAG_BACKUP_SEMANTICS or FILE_FLAG_OVERLAPPED, 0);
      if Folder <> INVALID_HANDLE_VALUE then
        try
          Wait(Folder, Lost);
        finally CloseHandle(Folder) end;
      if (FFlood or (FSeen.Count > 0)) and (WaitForSingleObject(FStop, 0) = WAIT_TIMEOUT) then Publish; // the last there is
    except
      // Probably no memory. Go on later, and report Many for what is lost.
      on E: Exception do begin
        FSeen.Clear;
        FFlood := True;
      end;
    end;
    Lost := True;
  until WaitForSingleObject(FStop, LspWatchRetry) <> WAIT_TIMEOUT;
end;

end.
