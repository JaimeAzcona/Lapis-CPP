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
  // The numbers of the protocol.
  TLspFileEvent = (feCreated = 1, feChanged = 2, feDeleted = 3);
  TLspFileChange = record
    Path: String;
    Event: TLspFileEvent;
    Brief: Boolean; // came and went since the last report. A server may have read it
  end;
  TLspFileChanges = TArray<TLspFileChange>;

  // What happened besides. Many: more files than can be named, or some may be missing;
  // then none is named. Folders: files came or went with their folder. Setup: what the
  // survey reads has changed.
  TLspNews = set of (lnMany, lnFolders, lnSetup);

  // Whether a file of this name matters. Called on the thread.
  TLspFileFilter = function(const Name: String): Boolean;
  // Reads what the server's view of the files depends on, such as its configuration, also
  // outside the root. Called on the thread, at the beginning and for every report. Before
  // is the last result, which does not change any more. Each stamp is from before the file
  // was read, 0 for one that is only looked for.
  TLspFileStamp = record Path: String; Stamp: Int64 end;
  TLspFileStamps = TArray<TLspFileStamp>;
  TLspSurvey = function(const Root: String; const Before: IInterface; out Files: TLspFileStamps): IInterface;

  TLspFileWatch = class(TThread)
  private type
    TSeen = record
      Name, Last: String; // at first and now. Only the case can differ
      Existed: Boolean;
    end;
    TKind = (nkUnknown, nkFile, nkFolder);
  private
    FRoot: String;
    FFilter: TLspFileFilter;
    FSurvey: TLspSurvey;
    FStop, FSignal: THandle;
    FLock: TRTLCriticalSection; // guards the next five
    FReady: TDictionary<String, TLspFileChange>;
    FNews: TLspNews;
    FFacts: IInterface;
    FComing: Boolean; // something was noticed that is not in FReady or FNews yet
    FDeaf: Boolean; // nothing is watched
    FState: LongInt; // 1: a report is there or coming, 2: FDeaf. To be read without the lock
    // On the thread only.
    FSeen: TDictionary<String, TSeen>; // files, by relative name
    FDue: TLspNews; // for the next report
    FFiles: TLspFileStamps; // of the last survey
    FBare: TDictionary<String, Boolean>; // folders that came without files that matter
    FEmptied: String; // the folder of what went last
    FFolder: THandle;
    FTries: Integer; // how often this file system refused since it last answered
    FPlain, FHeard: Boolean; // the notices have no attributes; Windows does answer
    procedure Settle;
    procedure Noticed;
    procedure Deaf(Value: Boolean);
    function Listen(Buffer: PByte; Size: DWORD; var Overlap: TOverlapped): Boolean;
    function LongName(const Name: String): String;
    function FolderMatters(const Key, Path: String; Gone, Emptied: Boolean; Id: Int64): Boolean;
    function Note(Name: String; Action: DWORD; Kind: TKind; Id: Int64): Boolean;
    function Read(Buffer: PByte; Size: DWORD): Boolean;
    procedure Flood;
    function Survey: Boolean;
    procedure Publish;
    function Skipped(const Name: String): Boolean;
    function SameRoot: Boolean;
    function Wait(Lost: Boolean): Boolean;
  protected
    procedure Execute; override;
  public
    constructor Create(const Root: String; Filter: TLspFileFilter; Survey: TLspSurvey = nil);
    destructor Destroy; override;
    // Returns at once. The thread ends and frees itself soon after.
    procedure Stop;
    // Facts: the result of the last survey, also without a report.
    function Take(out Changes: TLspFileChanges; out News: TLspNews; out Facts: IInterface): Boolean;
    // A change may have happened that Take has not returned yet. Any thread, no lock.
    function Unsettled: Boolean;
    // Nothing is watched yet, or no longer. Whatever is reported now is not all.
    function Opening: Boolean;
  end;

  TLspWatchCounts = record Notices, Reports, Floods: Int64 end;

const
  LspWatchFiles = 200; // more changes at once are reported as Many
  LspWatchTries = 3; // refused so often, a watch is still tried, but nobody waits for it
  LspLookNames = 5000; // how many names are read to find a file that matters

var
  // A change is reported when nothing more came for this long, but not later than
  // LspWatchLongest after the first one. Variables only so that tests need not wait.
  LspWatchQuiet: Cardinal = 500;
  LspWatchLongest: Cardinal = 3000;
  // For a folder that is not there or is another one now, and for the files of the survey.
  LspWatchRetry: Cardinal = 5000;
  LspWatchOff: Boolean; // for measurements: sessions get no watch
  LspWatchCounts: TLspWatchCounts; // of all watches, for measurements
  LspWatchPlain: Boolean; // for tests: as on a Windows that does not say what a name is
  // For tests, on the thread: with 0 before the folder is opened, with its handle once
  // Windows has taken a question.
  LspWatchProbe: procedure(Folder: THandle) = nil;

// Of the write time and the size, 0 without a file.
function LspFileStamp(const Path: String): Int64;
// Whether a file that matters is in Folder or below. Budget is the number of names that
// may be read. Below 0 afterwards: it cannot be told.
function LspHasFiles(const Folder: String; Filter: TLspFileFilter; var Budget: Integer): Boolean;
// A drive, or a folder around the user's or the system's files. Only the files
// directly in it are watched.
function LspWideRoot(const Root: String): Boolean;
function ActiveLspWatches: Integer;

implementation

uses StrUtils, Math, LspDocuments;

const
  // Files of tools fill it too. More than 64 KB is not allowed for a folder on another computer.
  NearBuffer = 1024 * 1024;
  FarBuffer = 64 * 1024;
  ActionAdded = 1; ActionRemoved = 2; ActionModified = 3; ActionOldName = 4; ActionNewName = 5;

function ReadDirectoryChanges(Directory: THandle; Buffer: Pointer; Size: DWORD; Subtree: BOOL; Filter: DWORD;
  Bytes: PDWORD; Overlapped: POverlapped; Completion: Pointer): BOOL; stdcall; external 'kernel32' name 'ReadDirectoryChangesW';
function CancelIoOf(Handle: THandle; Overlapped: POverlapped): BOOL; stdcall; external 'kernel32' name 'CancelIoEx';
function OpenFileById(Volume: THandle; Id: Pointer; Access, Share: DWORD; Security: Pointer; Flags: DWORD): THandle; stdcall; external 'kernel32';
function GetFinalPathNameByHandleW(Handle: THandle; Path: PWideChar; Size, Flags: DWORD): DWORD; stdcall; external 'kernel32';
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

// Files of tools and packages, which nobody edits and which come by the thousand.
function ToolFolder(const Path, Name: String): Boolean;
var Data: TWin32FileAttributeData;
begin
  Result := (Name[1] = '.') or MatchText(Name, ['__pycache__', 'node_modules', 'CMakeFiles']) or
    MatchText(Name, ['venv', 'env']) and Attributes(Path + '\pyvenv.cfg', Data);
end;

function LspHasFiles(const Folder: String; Filter: TLspFileFilter; var Budget: Integer): Boolean;
var Find: TSearchRec; Error: LongInt;
begin
  Result := False;
  Error := SysUtils.FindFirst(UTF8Encode(Whole(Folder + '\*')), faAnyFile, Find);
  try
    while Error = 0 do begin
      Dec(Budget);
      if Budget < 0 then Exit;
      if Find.Attr and faDirectory = 0 then Result := Filter(Find.Name)
      else if (Find.Name <> '.') and (Find.Name <> '..') and (Find.Attr and FILE_ATTRIBUTE_REPARSE_POINT = 0) and
        not ToolFolder(Folder + '\' + Find.Name, Find.Name) then Result := LspHasFiles(Folder + '\' + Find.Name, Filter, Budget);
      if Result or (Budget < 0) then Exit;
      Error := SysUtils.FindNext(Find);
    end;
    // It has gone, or it is a file. Anything else hides what is there.
    if not (Error in [ERROR_FILE_NOT_FOUND, ERROR_PATH_NOT_FOUND, ERROR_NO_MORE_FILES]) and (Error <> 267) then Budget := -1;
  finally SysUtils.FindClose(Find) end;
end;

// What Destroy undoes unasked comes first: it also runs if Windows gives no thread.
constructor TLspFileWatch.Create(const Root: String; Filter: TLspFileFilter; Survey: TLspSurvey);
begin
  InitializeCriticalSection(FLock);
  InterlockedIncrement(Watches);
  inherited Create(True);
  FRoot := IncludeTrailingPathDelimiter(Root);
  FFilter := Filter;
  FSurvey := Survey;
  FReady := TDictionary<String, TLspFileChange>.Create;
  FDeaf := True;
  Settle;
  FSeen := TDictionary<String, TSeen>.Create;
  FBare := TDictionary<String, Boolean>.Create;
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
  FBare.Free;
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
  Result := InterlockedExchangeAdd(FState, 0) <> 0;
end;

function TLspFileWatch.Opening: Boolean;
begin
  Result := InterlockedExchangeAdd(FState, 0) and 2 <> 0;
end;

// With the lock held.
procedure TLspFileWatch.Settle;
begin
  InterlockedExchange(FState, Ord(FComing or (FNews <> []) or (FReady.Count > 0)) + 2 * Ord(FDeaf));
end;

procedure TLspFileWatch.Deaf(Value: Boolean);
begin
  EnterCriticalSection(FLock);
  FDeaf := Value;
  Settle;
  LeaveCriticalSection(FLock);
end;

// Something that matters. First the mark, then the count: whoever sees the new count
// also sees that the servers do not know of it yet.
procedure TLspFileWatch.Noticed;
begin
  if not FComing then begin // only this thread changes it
    EnterCriticalSection(FLock);
    FComing := True;
    Settle;
    LeaveCriticalSection(FLock);
  end;
  LspDiskTouched;
end;

function TLspFileWatch.Take(out Changes: TLspFileChanges; out News: TLspNews; out Facts: IInterface): Boolean;
begin
  EnterCriticalSection(FLock);
  try
    Changes := FReady.Values.ToArray;
    News := FNews;
    Facts := FFacts;
    Result := (Changes <> nil) or (News <> []);
    FReady.Clear;
    FNews := [];
    Settle; // not if something came after this report
  finally LeaveCriticalSection(FLock) end;
end;

procedure TLspFileWatch.Flood;
begin
  if not (lnMany in FDue) then Inc(LspWatchCounts.Floods);
  Noticed;
  Include(FDue, lnMany);
  FSeen.Clear;
end;

function TLspFileWatch.Skipped(const Name: String): Boolean;
var Part, Folder: String;
begin
  Folder := ExcludeTrailingPathDelimiter(FRoot);
  for Part in Name.Split(['\']) do begin
    if Part = '' then Continue;
    Folder := Folder + '\' + Part;
    if ToolFolder(Folder, Part) then Exit(True);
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

// Files that go one by one are told by themselves, so only a folder that went with what
// was in it counts. If it still exists elsewhere, one can look. If not, Emptied says that
// something in it went right before.
function TLspFileWatch.FolderMatters(const Key, Path: String; Gone, Emptied: Boolean; Id: Int64): Boolean;
var Budget: Integer; Handle: THandle; Now: UnicodeString; Size: DWORD; Folder: String;
  Ask: packed record Size, Kind: DWORD; Id, Rest: Int64 end;
begin
  Folder := Path;
  if Gone then begin
    Size := 0;
    if Id <> 0 then begin
      FillChar(Ask, SizeOf(Ask), 0);
      Ask.Size := SizeOf(Ask);
      Ask.Id := Id;
      Handle := OpenFileById(FFolder, @Ask, 0, FILE_SHARE_READ or FILE_SHARE_WRITE or FILE_SHARE_DELETE, nil, FILE_FLAG_BACKUP_SEMANTICS);
      if Handle <> INVALID_HANDLE_VALUE then begin
        SetLength(Now, 32768);
        Size := GetFinalPathNameByHandleW(Handle, PWideChar(Now), Length(Now), 0);
        CloseHandle(Handle);
      end;
    end;
    if (Size = 0) or (Size >= 32768) then begin
      // Nobody can say any more. An empty one is told of rather than a full one missed.
      Result := not Emptied and not FBare.ContainsKey(Key);
      FBare.Remove(Key);
      Exit;
    end;
    Folder := UTF8Encode(Copy(Now, 1, Size));
    FBare.Remove(Key);
  end;
  Budget := LspLookNames;
  Result := LspHasFiles(Folder, FFilter, Budget) or (Budget < 0);
  if Result or Gone then Exit;
  if FBare.Count >= LspLookNames then FBare.Clear;
  FBare.AddOrSetValue(Key, True);
end;

// True if the change matters.
function TLspFileWatch.Note(Name: String; Action: DWORD; Kind: TKind; Id: Int64): Boolean;
var Seen: TSeen; Known, Gone, Emptied: Boolean; Key, Around: String; I: Integer;
begin
  Result := False;
  I := Pos('~', Name);
  if (I > 0) and (I < Length(Name)) and (Name[I + 1] in ['0'..'9']) then Name := LongName(Name);
  Key := AnsiLowerCase(Name);
  Gone := Action in [ActionRemoved, ActionOldName];
  Emptied := Gone and (Key = FEmptied);
  if Gone then FEmptied := ExtractFileDir(Key);
  Known := (Kind <> nkFolder) and FFilter(ExtractFileName(Name));
  // A folder can be moved with all its files in one notice. If Windows does not say what
  // is one, only names that look like one count, because a build writes many others.
  if not Known and ((Action = ActionModified) or (Kind = nkFile) or (Kind = nkUnknown) and (ExtractFileExt(Name) <> '')) then Exit;
  if Skipped(Name) then Exit;
  if not Known then begin
    if (lnMany in FDue) or not FolderMatters(Key, FRoot + Name, Gone, Emptied, Id) then Exit;
    Include(FDue, lnFolders);
  end;
  Result := True;
  Around := ExtractFileDir(Key);
  while (Around <> '') and (FBare.Count > 0) do begin
    FBare.Remove(Around);
    Around := ExtractFileDir(Around);
  end;
  if Known and not (lnMany in FDue) then
    if (I > 0) and Gone and (Length(ExtractFileName(Name)) <= 12) and (Pos('~', ExtractFileName(Name)) in [2..7]) then
      Flood // deleted by its short name, and nobody can say any more what the long one was
    else if FSeen.TryGetValue(Key, Seen) then begin
      if not Gone and (Action <> ActionModified) then Seen.Last := Name;
      FSeen[Key] := Seen;
    end else if FSeen.Count = LspWatchFiles then Flood
    else begin
      Seen.Name := Name;
      Seen.Last := Name;
      Seen.Existed := Gone or (Action = ActionModified);
      FSeen.Add(Key, Seen);
    end;
  Noticed; // for each one, because a request may have been made since the last
end;

// True if the survey reads something else than the last time.
function TLspFileWatch.Survey: Boolean;
var Files: TLspFileStamps; Facts: IInterface; I: Integer;
begin
  if not Assigned(FSurvey) then Exit(False);
  Facts := FSurvey(FRoot, FFacts, Files); // only this thread changes FFacts
  Result := Length(Files) <> Length(FFiles);
  if not Result then
    for I := 0 to High(Files) do Result := Result or (Files[I].Path <> FFiles[I].Path) or (Files[I].Stamp <> FFiles[I].Stamp);
  EnterCriticalSection(FLock);
  FFacts := Facts;
  LeaveCriticalSection(FLock);
  FFiles := Files;
end;

type
  TNamedChange = TPair<String, TLspFileChange>;
  TNamedChanges = TList<TNamedChange>;

// What is there now decides, whatever happened in between. A file that was replaced
// has changed. One that came and went is told as well: a server that looked in
// between still believes in it.
procedure TLspFileWatch.Publish;
var
  Item: TPair<String, TSeen>;
  New, Old: TLspFileChange;
  Data: TWin32FileAttributeData;
  Found: TNamedChanges;
  P: TNamedChange;

  // The key of a spelling that is gone although the file is there.
  function Former(const Path: String): String;
  begin
    Result := '*' + Path;
  end;

begin
  if Survey then Include(FDue, lnSetup);
  Found := TNamedChanges.Create;
  try
    for Item in FSeen do begin
      New.Path := FRoot + Item.Value.Last;
      New.Brief := False;
      if not Attributes(New.Path, Data) or (Data.dwFileAttributes and FILE_ATTRIBUTE_DIRECTORY <> 0) then begin
        New.Event := feDeleted;
        New.Brief := not Item.Value.Existed;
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
      FNews := FNews + FDue;
      for P in Found do begin
        if lnMany in FNews then Break;
        New := P.Value;
        // The UI thread has not taken the last ones yet.
        if FReady.TryGetValue(P.Key, Old) then
          if New.Event = feDeleted then New.Brief := Old.Brief or (Old.Event = feCreated)
          else if (Old.Event = feCreated) or Old.Brief then New.Event := feCreated
          else if (Old.Event = feDeleted) and (New.Event = feCreated) then
            if Old.Path = New.Path then New.Event := feChanged else FReady.AddOrSetValue(Former(Old.Path), Old);
        if New.Event <> feDeleted then FReady.Remove(Former(New.Path)); // spelled so again
        FReady.AddOrSetValue(P.Key, New);
        if FReady.Count > LspWatchFiles then Include(FNews, lnMany);
      end;
      if lnMany in FNews then FReady.Clear;
      FComing := False;
      Settle;
    finally LeaveCriticalSection(FLock) end;
  finally Found.Free end;
  Inc(LspWatchCounts.Reports);
  FSeen.Clear;
  FDue := [];
end;

// The notices of one answer. True if one of them matters.
function TLspFileWatch.Read(Buffer: PByte; Size: DWORD): Boolean;
var At, Head, Bytes: DWORD; Notice: PNotice; Name: UnicodeString; Kind: TKind; Id: Int64;
begin
  Result := False;
  At := 0;
  if FPlain then Head := SizeOf(TNotice) else Head := SizeOf(TWideNotice);
  repeat
    Notice := PNotice(Buffer + At); // both kinds begin alike
    Bytes := 0;
    Kind := nkUnknown;
    Id := 0;
    if At + Head <= Size then
      if FPlain then Bytes := Notice^.NameBytes
      else begin
        Bytes := PWideNotice(Notice)^.NameBytes;
        Id := PWideNotice(Notice)^.Id;
        if PWideNotice(Notice)^.Attributes and FILE_ATTRIBUTE_DIRECTORY <> 0 then Kind := nkFolder
        else if PWideNotice(Notice)^.Attributes <> 0 then Kind := nkFile;
      end;
    if (At + Head > Size) or (Bytes > Size - At - Head) then begin
      Flood;
      Exit(True);
    end;
    Inc(LspWatchCounts.Notices);
    SetString(Name, PWideChar(PByte(Notice) + Head), Bytes div 2);
    if Note(UTF8Encode(Name), Notice^.Action, Kind, Id) then Result := True;
    if (Notice^.NextOffset = 0) or (Notice^.NextOffset > Size - At) then Exit;
    Inc(At, Notice^.NextOffset);
  until False;
end;

// Asks for the next notices. If they cannot be had with attributes, then without.
function TLspFileWatch.Listen(Buffer: PByte; Size: DWORD; var Overlap: TOverlapped): Boolean;
const What = FILE_NOTIFY_CHANGE_FILE_NAME or FILE_NOTIFY_CHANGE_DIR_NAME or FILE_NOTIFY_CHANGE_LAST_WRITE;
var Wide: TReadWide; Deep: Boolean;
begin
  Deep := not LspWideRoot(FRoot);
  if not FPlain then begin
    @Wide := GetProcAddress(GetModuleHandle('kernel32.dll'), 'ReadDirectoryChangesExW');
    if Assigned(Wide) and Wide(FFolder, Buffer, Size, Deep, What, nil, @Overlap, nil, ExtendedNotices) then Exit(True);
    FPlain := True;
  end;
  Result := ReadDirectoryChanges(FFolder, Buffer, Size, Deep, What, nil, @Overlap, nil);
end;

// The handle stays with a folder that was renamed, even if there is a new one of its name.
function TLspFileWatch.SameRoot: Boolean;
var Now: THandle; A, B: TByHandleFileInformation;
begin
  Now := CreateFileW(PWideChar(Whole(FRoot)), 0, FILE_SHARE_READ or FILE_SHARE_WRITE or FILE_SHARE_DELETE,
    nil, OPEN_EXISTING, FILE_FLAG_BACKUP_SEMANTICS, 0);
  if Now = INVALID_HANDLE_VALUE then Exit(not (GetLastError in [ERROR_FILE_NOT_FOUND, ERROR_PATH_NOT_FOUND]));
  try
    Result := not GetFileInformationByHandle(FFolder, @A) or not GetFileInformationByHandle(Now, @B) or
      (A.dwVolumeSerialNumber = B.dwVolumeSerialNumber) and (A.nFileIndexLow = B.nFileIndexLow) and (A.nFileIndexHigh = B.nFileIndexHigh);
  finally CloseHandle(Now) end;
end;

// Until the end, or until the folder can no longer be watched. True if another one may
// be there already. Lost: nobody knows what happened before. That is told as soon as
// Windows can be trusted: some file systems take each question and then refuse it.
function TLspFileWatch.Wait(Lost: Boolean): Boolean;
var
  Buffer: PByte;
  Overlap: TOverlapped;
  Handles: array[0..1] of THandle;
  Size, Bytes, Got, Time: DWORD;
  First, Last, Clock, Due, Most, Check: QWord;
  Pending, Busy: Boolean;
  Was: TLspFileStamp;

  procedure Heard;
  begin
    FHeard := True;
    FTries := 0;
    if Lost then Flood;
    Lost := False;
    if FDeaf then Deaf(False);
  end;

begin
  Result := False;
  Handles[0] := FStop;
  Handles[1] := FSignal;
  First := GetTickCount64;
  Last := First;
  Check := First + LspWatchRetry;
  Pending := False;
  Busy := False;
  if GetDriveTypeW(PWideChar(UTF8Decode(IncludeTrailingPathDelimiter(ExtractFileDrive(FRoot))))) = DRIVE_FIXED then Size := NearBuffer
  else Size := FarBuffer;
  GetMem(Buffer, Size);
  try
    repeat
      FillChar(Overlap, SizeOf(Overlap), 0);
      Overlap.hEvent := FSignal;
      ResetEvent(FSignal);
      Busy := Listen(Buffer, Size, Overlap);
      if not Busy then begin
        Inc(FTries);
        Exit;
      end;
      if FHeard then Heard else if not Lost and FDeaf then Deaf(False);
      if Assigned(LspWatchProbe) then LspWatchProbe(FFolder);
      repeat
        if Pending <> ((FDue <> []) or (FSeen.Count > 0)) then begin
          Pending := not Pending;
          First := GetTickCount64;
          Last := First;
        end;
        Due := High(Due);
        if Pending then begin
          // A flood makes the server read everything again, so it may take longer.
          Most := LspWatchLongest;
          if lnMany in FDue then Most := 4 * Most;
          Due := Last + LspWatchQuiet;
          if Due > First + Most then Due := First + Most;
        end;
        // What is due does not wait for a moment without notices, which may never come.
        Clock := GetTickCount64;
        if Clock >= Due then begin
          Publish;
          Continue;
        end;
        if (Clock < Check) or not FHeard then begin
          if Clock >= Check then Time := 0 else Time := Min(Due, Check) - Clock;
          Got := WaitForMultipleObjects(2, @Handles[0], False, Time);
          if Got <> WAIT_TIMEOUT then Break;
          if GetTickCount64 < Check then Continue;
        end;
        Heard;
        if not SameRoot then Exit(True);
        if not (lnSetup in FDue) then
          for Was in FFiles do
            if LspFileStamp(Was.Path) <> Was.Stamp then begin
              Include(FDue, lnSetup);
              Noticed;
              Break;
            end;
        Check := GetTickCount64 + LspWatchRetry;
      until False;
      if Got <> WAIT_OBJECT_0 + 1 then Exit;
      Busy := False;
      if not GetOverlappedResult(FFolder, Overlap, Bytes, False) then begin
        if not FHeard then FPlain := True;
        FHeard := False;
        Inc(FTries);
        Exit;
      end;
      Heard;
      // No bytes: more came than fits.
      if Bytes = 0 then begin
        Flood;
        Last := GetTickCount64;
      end else if Read(Buffer, Bytes) then Last := GetTickCount64;
    until False;
  finally
    if Busy then begin
      CancelIoOf(FFolder, @Overlap);
      GetOverlappedResult(FFolder, Overlap, Bytes, True); // the buffer is in use until then
    end;
    FreeMem(Buffer);
  end;
end;

procedure TLspFileWatch.Execute;
var Lost, Again: Boolean; Time: DWORD;
begin
  Lost := False;
  FPlain := LspWatchPlain;
  repeat
    Again := False;
    try
      try
        if FFiles = nil then Survey;
        if Assigned(LspWatchProbe) then LspWatchProbe(0);
        FFolder := CreateFileW(PWideChar(Whole(FRoot)), FILE_LIST_DIRECTORY, FILE_SHARE_READ or FILE_SHARE_WRITE or FILE_SHARE_DELETE,
          nil, OPEN_EXISTING, FILE_FLAG_BACKUP_SEMANTICS or FILE_FLAG_OVERLAPPED, 0);
        if FFolder <> INVALID_HANDLE_VALUE then
          try
            Again := Wait(Lost);
          finally CloseHandle(FFolder) end
        else if not (GetLastError in [ERROR_FILE_NOT_FOUND, ERROR_PATH_NOT_FOUND]) then Inc(FTries);
      finally
        Deaf(FTries < LspWatchTries);
      end;
      if ((FDue <> []) or (FSeen.Count > 0)) and (WaitForSingleObject(FStop, 0) = WAIT_TIMEOUT) then Publish; // the last there is
    except
      // Probably no memory. Go on later, and report Many for what is lost.
      on E: Exception do begin
        FSeen.Clear;
        Include(FDue, lnMany);
      end;
    end;
    Lost := True;
    Time := LspWatchRetry;
    if Again then Time := 0;
  until WaitForSingleObject(FStop, Time) <> WAIT_TIMEOUT;
end;

end.
