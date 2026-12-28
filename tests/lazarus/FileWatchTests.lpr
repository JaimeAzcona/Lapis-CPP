// SPDX-License-Identifier: GPL-2.0-or-later
// Files that other programs change: what the watch reports, and what the real
// servers make of it. Shows no window. Usually run by test-file-watch.ps1.
//   FileWatchTests <work folder> [parts, such as watch,clangd]
// LAPIS_ISO_NODE, LAPIS_ISO_PYRIGHT and LAPIS_ISO_CLANGD name the servers, and
// LAPIS_LSP_LOG must name a log file: the messages sent are counted there.
program FileWatchTests;

{$mode delphi}{$H+}{$codepage utf8}

uses Interfaces, Windows, JwaTlHelp32, SysUtils, StrUtils, Classes, Generics.Collections, Forms, FpcFiles, LspClient, LspDocuments, LspSession, LspLifecycle,
  LspManager, LspFileWatch, ClangdSupport, PyrightSupport, SpiderBroker, jsonscanner, CMakeSupport, CompileCommands, VcpkgSupport, PythonProject, LclExternalTools, FpcJsonAccess, Process, fpjson;

type
  TSessionAccess = class(TLspSession);

  THost = class
    Manager: TLspManager;
    Text: TDictionary<String, String>;
    constructor Create;
    destructor Destroy; override;
    procedure Setup(S: TLspSession);
    function Read(const FileName: String; out Value: String): Boolean;
    function Open(const Path, Root: String; Kind: TLspSessionClass): TLspSession;
  end;

var
  Work, Outside, LogName: String;
  Passed, Failed: Integer;
  Watch: TLspFileWatch;
  Foreign: Integer; // how often the manager told of changes that are not the editor's

procedure Check(Ok: Boolean; const What: String);
begin
  if Ok then Inc(Passed) else Inc(Failed);
  if Ok then WriteLn('  pass ', What) else WriteLn('  FAIL ', What);
  Flush(Output);
end;

procedure Store(const Path, Value: String);
var T: QWord;
begin
  ForceDirectories(ExtractFileDir(Path));
  T := GetTickCount64 + 5000;
  repeat
    try
      TFile.WriteAllText(Path, Value);
      Break;
    except
      on EStreamError do // a server is reading it
        if GetTickCount64 > T then raise else Sleep(2);
    end;
  until False;
end;

// As the editor saves: a temporary file takes the place of the old one.
procedure Replace(const Path, Value: String);
begin
  TFile.WriteAllText(Path + '{1}.tmp', Value);
  if not MoveFileExW(PWideChar(UTF8Decode(Path + '{1}.tmp')), PWideChar(UTF8Decode(Path)), MOVEFILE_REPLACE_EXISTING or 8) then RaiseLastOSError;
end;

procedure Move(const Old, New: String);
begin
  if not SysUtils.RenameFile(Old, New) then RaiseLastOSError;
end;

procedure Empty(Folder: String);
var Find: TSearchRec;
begin
  if Copy(Folder, 1, 2) <> '\\' then Folder := '\\?\' + Folder; // also long paths
  if SysUtils.FindFirst(Folder + '\*', faAnyFile, Find) = 0 then begin
    repeat
      if (Find.Name = '.') or (Find.Name = '..') then Continue;
      if Find.Attr and faDirectory <> 0 then Empty(Folder + '\' + Find.Name)
      else SysUtils.DeleteFile(Folder + '\' + Find.Name);
    until SysUtils.FindNext(Find) <> 0;
    SysUtils.FindClose(Find);
  end;
  RemoveDir(Folder);
end;

function IsPy(const Name: String): Boolean;
begin Result := SameText(ExtractFileExt(Name), '.py') end;

function IsPyOrConfig(const Name: String): Boolean;
begin Result := IsPy(Name) or SameText(ExtractFileExt(Name), '.json') end;

// What the watch reports within Limit ms, such as "a.py+ b.py~ c.py-!". Also DIR if
// folders came or went with files in them, SETUP, or MANY.
function Reported(Limit: Integer = 5000): String;
const Sign: array[TLspFileEvent] of Char = ('+', '~', '-');
var Changes: TLspFileChanges; C: TLspFileChange; News: TLspNews; Facts: IInterface; T: QWord; L: TStringList;
begin
  Result := '';
  T := GetTickCount64 + Limit;
  while not Watch.Take(Changes, News, Facts) do begin
    if GetTickCount64 > T then Exit;
    Sleep(5);
  end;
  if lnMany in News then Exit('MANY ' + IntToStr(Length(Changes)));
  L := TStringList.Create;
  try
    for C in Changes do L.Add(StringReplace(Copy(C.Path, Length(Work) + 2, 999), '\', '/', [rfReplaceAll]) + Sign[C.Event] + Copy('!', 1, Ord(C.Brief)));
    L.Sort;
    if lnFolders in News then L.Add('DIR');
    if lnSetup in News then L.Add('SETUP');
    Result := StringReplace(Trim(L.Text), LineEnding, ' ', [rfReplaceAll]);
  finally L.Free end;
end;

procedure Expect(const Wanted, What: String);
var Got: String;
begin
  if Wanted = '' then Got := Reported(4 * LspWatchQuiet) else Got := Reported;
  Check(Got = Wanted, What + ' [' + Got + ']');
end;

// A new folder with a new file: whether the file was there when the folder was looked at
// depends on the moment.
procedure ExpectIn(const Wanted, What: String);
var Got: String;
begin
  Got := Reported;
  Check((Got = Wanted) or (Got = Wanted + ' DIR'), What + ' [' + Got + ']');
end;

// What is a folder, and what is not. Plain: Windows does not say.
procedure TestFolders(Plain: Boolean);
begin
  WriteLn('== folders', StringOfChar(' ', Ord(Plain)), Copy('without attributes', 1, 99 * Ord(Plain)));
  LspWatchPlain := Plain;
  LspWatchQuiet := 200;
  Empty(Work);
  Empty(Outside);
  Store(Outside + '\lib-1.2\part\x.py', '1');
  Store(Outside + '\pack\x.py', '1');
  ForceDirectories(Work);
  Watch := TLspFileWatch.Create(Work, IsPy);
  Sleep(300);
  Move(Outside + '\pack', Work + '\pack');
  Expect('DIR', 'a folder moved in');
  Move(Work + '\pack', Outside + '\pack');
  Expect('DIR', 'and out');
  if not Plain then begin
    Move(Outside + '\lib-1.2', Work + '\lib-1.2');
    Expect('DIR', 'a folder with a dot in its name moved in');
    Move(Work + '\lib-1.2', Work + '\lib-1.3');
    Expect('DIR', 'renamed');
    Move(Work + '\lib-1.3', Outside + '\lib-1.2');
    Expect('DIR', 'and out');
    Store(Work + '\4913', 'x');
    SysUtils.DeleteFile(Work + '\4913');
    Expect('', 'a file without an extension that came and went is no folder');
    Store(Work + '\program', 'x');
    Sleep(500);
    SysUtils.DeleteFile(Work + '\program');
    Expect('', 'nor is one that is deleted later');
    ForceDirectories(Work + '\odd.py');
    Expect('', 'nor is a folder named like a Python file one');
  end;
  Store(Work + '\sub\a.py', '1');
  ExpectIn('sub/a.py+', 'a new folder with a file');
  SysUtils.DeleteFile(Work + '\sub\a.py');
  RemoveDir(Work + '\sub');
  Expect('sub/a.py-', 'and both deleted');
  Watch.Stop;
  LspWatchPlain := False;
end;

function ShortForm(const Path: String): String;
var S: UnicodeString;
begin
  SetLength(S, 1024);
  SetLength(S, GetShortPathNameW(PWideChar(UTF8Decode(Path)), PWideChar(S), 1024));
  Result := UTF8Encode(S);
end;

procedure Stopped;
var T: QWord;
begin
  Watch.Stop;
  Watch := nil;
  T := GetTickCount64 + 3000;
  while (ActiveLspWatches > 0) and (GetTickCount64 < T) do Sleep(5);
end;

// Folders without files that matter cause nothing.
procedure TestBare;
var I: Integer; First: Int64;
begin
  WriteLn('== bare');
  LspWatchQuiet := 200;
  Empty(Work);
  Empty(Outside);
  for I := 1 to 5 do Store(Work + '\obj' + IntToStr(I) + '\x.o', 'x');
  Store(Work + '\text\readme.txt', 'x');
  Store(Work + '\pack\part\a.py', 'x');
  Store(Work + '\pack\b.o', 'x');
  ForceDirectories(Outside);
  Watch := TLspFileWatch.Create(Work, IsPy);
  Sleep(300);
  First := LspMutations;
  ForceDirectories(Work + '\new\inner');
  Sleep(60);
  Check(not Watch.Unsettled, 'an empty folder holds nothing up');
  RemoveDir(Work + '\new\inner');
  RemoveDir(Work + '\new');
  for I := 1 to 300 do Store(Work + '\build\d' + IntToStr(I) + '\x.o', 'x');
  Expect('', '300 folders with an object file each');
  for I := 1 to 5 do begin
    Empty(Work + '\obj' + IntToStr(I));
    Expect('', 'a folder deleted with its object file');
  end;
  Move(Work + '\text', Outside + '\text');
  Expect('', 'a folder without such files moved away');
  Empty(Work + '\build');
  Expect('', 'all deleted at once');
  Check(LspMutations = First, 'and graph results stay');
  SysUtils.DeleteFile(Work + '\pack\b.o');
  Move(Work + '\pack', Outside + '\pack');
  Expect('DIR', 'a folder that lost a file and was moved away with others');
  Move(Outside + '\pack', Work + '\pack');
  Expect('DIR', 'and back');
  Empty(Work + '\pack');
  Expect('pack/part/a.py-', 'deleted, its files are named');
  for I := 1 to 300 do begin
    Store(Outside + '\m' + IntToStr(I) + '\a.py', 'x');
    Move(Outside + '\m' + IntToStr(I), Work + '\m' + IntToStr(I));
  end;
  Expect('DIR', '300 folders with files are one report, and not more than can be named');
  Store(Outside + '\cm\CMakeFiles\id.py', 'x');
  Move(Outside + '\cm', Work + '\cm');
  Expect('', 'files of tools in a new folder do not count either');
  // The name of a folder goes to a file.
  Store(Outside + '\swap.py\x.txt', 'x');
  Move(Outside + '\swap.py', Work + '\swap.py');
  Expect('', 'a folder named as a file');
  Empty(Work + '\swap.py');
  Store(Work + '\swap.py', 'x');
  Expect('swap.py+', 'that becomes one');
  SysUtils.DeleteFile(Work + '\swap.py');
  Store(Work + '\swap.py\x.txt', 'x');
  Expect('swap.py-', 'and the other way round');
  Stopped;
  // Windows collects what the thread does not take.
  Empty(Work);
  ForceDirectories(Work);
  Watch := TLspFileWatch.Create(Work, IsPy);
  Sleep(300);
  SuspendThread(Watch.Handle);
  for I := 1 to 1000 do Store(Work + '\.git\objects\f' + IntToStr(I), 'x');
  ResumeThread(Watch.Handle);
  Expect('', '1,000 files of Git while the watch was late');
  Stopped;
end;

var Refused, Opened: Integer; Blocked: Boolean;

procedure Refuse(Folder: THandle);
begin
  if Folder = 0 then Exit;
  Inc(Refused);
  if Blocked then CancelIoEx(Folder, nil);
end;

procedure Block(Folder: THandle);
begin
  if Folder <> 0 then begin
    Inc(Opened);
    Exit;
  end;
  while Blocked do Sleep(5);
end;

function NoThread(Security: Pointer; Stack: SizeUInt; Run: TThreadFunc; P: Pointer; Flags: DWORD; var Id: TThreadID): TThreadID;
begin Result := 0 end;

var Flooding: Boolean;

function Flooder(P: Pointer): PtrInt;
var I: Integer;
begin
  I := 0;
  while Flooding do begin
    Inc(I);
    Store(Work + '\w' + IntToStr(PtrInt(P)) + '_' + IntToStr(I mod 50) + '.py', StringOfChar('x', 1 + I mod 4));
  end;
  Result := 0;
end;

procedure Slow(Folder: THandle);
begin
  if Folder <> 0 then Sleep(30);
end;

// There is always another notice when the thread comes back.
procedure TestStorm;
var N, I: Integer; Changes: TLspFileChanges; News: TLspNews; Facts: IInterface; T: QWord; Threads: array[1..3] of TThreadID;
begin
  WriteLn('== storm');
  LspWatchQuiet := 200;
  LspWatchLongest := 500;
  Empty(Work);
  ForceDirectories(Work);
  LspWatchProbe := Slow;
  Watch := TLspFileWatch.Create(Work, IsPy);
  Sleep(300);
  Flooding := True;
  for I := 1 to 3 do Threads[I] := BeginThread(Flooder, Pointer(PtrInt(I)));
  N := 0;
  T := GetTickCount64 + 8000;
  while GetTickCount64 < T do begin
    if Watch.Take(Changes, News, Facts) then Inc(N);
    Sleep(5);
  end;
  Flooding := False;
  for I := 1 to 3 do begin
    WaitForThreadTerminate(Threads[I], 5000);
    CloseThread(Threads[I]);
  end;
  Check(N >= 2, Format('%d reports in 8 s while others write without a pause', [N]));
  LspWatchProbe := nil;
  LspWatchLongest := 3000;
  Stopped;
end;

// Other programs delete the configuration while it is read, and put a new one there.
// Windows refuses to put one over it in one step while anybody has it open.
procedure TestReplace;
var I, Bad: Integer; Text: String; Changes: TLspFileChanges; News: TLspNews; Facts: IInterface;
begin
  WriteLn('== replace');
  LspWatchQuiet := 1;
  Empty(Work);
  Text := '{"include": ["src"], "extends": "base.json"' + StringOfChar(' ', 200000) + '}';
  Store(Work + '\pyrightconfig.json', Text);
  Store(Work + '\base.json', '{}');
  Watch := TLspFileWatch.Create(Work, IsPyOrConfig, PyrightScope);
  Sleep(300);
  Bad := 0;
  for I := 1 to 3000 do begin
    TFile.WriteAllText(Work + '\new.tmp', Text);
    if not SysUtils.DeleteFile(Work + '\pyrightconfig.json') or not RenameFile(Work + '\new.tmp', Work + '\pyrightconfig.json') then begin
      Inc(Bad);
      Store(Work + '\pyrightconfig.json', Text);
    end;
    Watch.Take(Changes, News, Facts);
  end;
  Check(Bad = 0, Format('%d of 3,000 were refused', [Bad]));
  LspWatchQuiet := 200;
  Stopped;
end;

{ Files nested so deeply that the parser would end the program }

procedure DeepCase(const What: String; Depth: Integer);
var Bad, Path, Before: String; Files: TLspFileStamps; Tools: TExternalTools; Exes: TArray<TCMakeExecutable>; T: QWord;
  Changes: TLspFileChanges; News: TLspNews; Facts: IInterface; Good: Boolean; Project: TPythonProject;
begin
  Empty(Work);
  Bad := StringOfChar('[', Depth);
  Good := False;
  Path := Work + '\x.json';
  Before := Bad;
  try
    if (What = 'pyright') or (What = 'extends') then begin
      Path := Work + '\pyrightconfig.json';
      if What = 'extends' then begin
        Store(Path, '{"extends": "x.json"}');
        Path := Work + '\x.json';
      end;
      Store(Path, '{"a": ' + Bad);
      Before := '{"a": ' + Bad;
      Store(Work + '\a.py', '1');
      Watch := TLspFileWatch.Create(Work, IsPy, PyrightScope);
      T := GetTickCount64 + 10000;
      while Watch.Opening and (GetTickCount64 < T) do Sleep(5);
      Watch.Take(Changes, News, Facts);
      Good := (Facts <> nil) and (TPyrightScope(Facts as TPyrightScope).Roots = nil);
      Store(Work + '\a.py', '22');
      Good := Good and (Pos('a.py~', Reported) = 1);
      Stopped;
    end else if What = 'cmake' then begin
      Path := Work + '\.cmake\api\v1\reply\index-1.json';
      Store(Path, Bad);
      Good := not CMakeReadExecutables(Work, Exes);
    end else if What = 'commands' then begin
      Store(Path, Bad);
      Good := not CompileCommandsReplaceable(Path, Work + '\sample.dev');
    end else if What = 'ports' then begin
      Path := Work + '\ports\x\vcpkg.json';
      Store(Path, Bad);
      Good := LoadVcpkgPorts(Work) = nil;
    end else begin
      if What = 'python' then Path := Work + '\' + PythonProjectFile;
      Store(Path, Bad);
      if What = 'python' then begin
        Project := Default(TPythonProject);
        Project.Load(Work);
        Good := Project.Problem <> '';
      end else
        try
          if What = 'manifest' then ReadManifestDeps(Path)
          else if What = 'write' then WriteManifestDeps(Path, ['fmt'])
          else LoadExternalTools(Path, Tools);
        except
          on E: Exception do Good := True;
        end;
    end;
    Good := Good and (TFile.ReadAllText(Path) = Before);
  except
    on E: Exception do Good := False;
  end;
  if Good then Halt(0) else Halt(3);
end;

function GetProcessHandleCount(Process: THandle; out Count: DWORD): BOOL; stdcall; external 'kernel32.dll';

procedure TestDeep;
var What: String; Depth, I: Integer; P: TProcess; Text, Long: String; Files: TLspFileStamps; Before, After: DWORD;

  function Takes(const Text: String): Boolean;
  begin
    Result := False;
    try
      ParseJson(Text, [joUTF8, joComments]).Free;
      Result := True;
    except
      on E: Exception do ;
    end;
  end;

begin
  WriteLn('== deep');
  for What in TArray<String>.Create('pyright', 'extends', 'cmake', 'commands', 'ports', 'manifest', 'write', 'python', 'tools') do
    for Depth in TArray<Integer>.Create(14000, 1000000) do begin
      P := TProcess.Create(nil);
      try
        P.Executable := ParamStr(0);
        P.Parameters.Add(ExtractFileDir(Work) + '\deep');
        P.Parameters.Add('--deep');
        P.Parameters.Add(What);
        P.Parameters.Add(IntToStr(Depth));
        P.Options := [poWaitOnExit, poNoConsole];
        P.Execute;
        Check(P.ExitCode = 0, Format('%s, %d levels, exit code %x', [What, Depth, P.ExitCode]));
      finally P.Free end;
    end;
  Long := StringOfChar('[', 600);
  Check(Takes(StringOfChar('[', 512) + StringOfChar(']', 512)), '512 levels are taken');
  Check(not Takes(StringOfChar('[', 513) + StringOfChar(']', 513)), 'not one more');
  Check(Takes('["' + Long + '", /* ' + Long + ' */ "\"' + Long + '"'#10' // ' + Long + #10']'), 'strings and comments are no levels');
  Text := '';
  for I := 1 to 2000 do Text := Text + '[{"a":[]}],';
  Check(Takes('[' + Text + '1]'), 'nor are neighbours');
  Text := '{"a": ["x\"[", /* [ */ {"b": ' + Long + '}]}';
  Depth := 0;
  for I := 1 to Length(Text) do if Takes(Copy(Text, 1, I)) then Inc(Depth);
  for I := 1 to Length(Text) do if Takes(Copy(Text, I, MaxInt)) then Inc(Depth);
  Check(Depth < 20, 'cut off anywhere it is refused or read, and nothing else happens');
  // A configuration that is too large is not read. Its file must be closed all the same.
  Empty(Work);
  Store(Work + '\pyrightconfig.json', StringOfChar(' ', 1024 * 1024 + 1));
  PyrightScope(Work, nil, Files);
  GetProcessHandleCount(GetCurrentProcess, Before);
  for I := 1 to 50 do PyrightScope(Work, nil, Files);
  GetProcessHandleCount(GetCurrentProcess, After);
  Check(After < Before + 10, Format('no file stays open, %d handles before and %d after', [Before, After]));
end;

procedure TestRefusal;
var N, I: Integer; Changes: TLspFileChanges; News: TLspNews; Facts: IInterface; T: QWord; Old, Bad: TThreadManager; W: TLspFileWatch;
begin
  WriteLn('== refusal');
  LspWatchQuiet := 100;
  LspWatchRetry := 200;
  Empty(Work);
  ForceDirectories(Work);
  Blocked := True;
  Refused := 0;
  LspWatchProbe := Refuse;
  Watch := TLspFileWatch.Create(Work, IsPy);
  N := 0;
  T := GetTickCount64 + 3000;
  while GetTickCount64 < T do begin
    if Watch.Take(Changes, News, Facts) then Inc(N);
    Sleep(5);
  end;
  Check((N = 0) and (Refused >= 5), Format('%d refused questions, %d reports', [Refused, N]));
  Check(not Watch.Unsettled, 'nobody waits for such a folder for ever');
  Blocked := False;
  Expect('MANY 0', 'if it can be watched after all, anything may have changed');
  Expect('', 'which is told once');
  Store(Work + '\a.py', 'x');
  Expect('a.py+', 'and it is watched');
  Blocked := True;
  Store(Work + '\a.py', 'xx');
  for I := 1 to 3 do Reported(500);
  Check(Refused < 40, 'refused again');
  N := 0;
  for I := 1 to 200 do begin
    if Watch.Take(Changes, News, Facts) then Inc(N);
    Sleep(5);
  end;
  Check(N = 0, 'which is not told either');
  LspWatchProbe := nil;
  Blocked := False;
  Stopped;

  // Another folder takes the place of the watched one.
  LspWatchRetry := 1500;
  Store(Work + '\a.py', '1');
  Watch := TLspFileWatch.Create(Work, IsPy);
  Sleep(300);
  Move(Work, Outside + '\former');
  Store(Work + '\a.py', '2');
  Expect('MANY 0', 'another folder of the name');
  Store(Work + '\a.py', '333');
  Sleep(60);
  Check(Watch.Unsettled, 'and it is watched at once');
  Expect('a.py~', 'the change is told');
  Move(Work, Outside + '\former2');
  Sleep(2000);
  while Reported(500) <> '' do;
  Check(Watch.Unsettled, 'without a folder nothing is certain');
  ForceDirectories(Work);
  Stopped;
  LspWatchRetry := 5000;

  // Without a thread there is no watch, and nothing is left.
  N := ActiveLspWatches;
  GetThreadManager(Old);
  Bad := Old;
  Bad.BeginThread := NoThread;
  SetThreadManager(Bad);
  W := nil;
  try
    try
      W := TLspFileWatch.Create(Work, IsPy);
    except
      on E: Exception do Check(Pos('hread', E.ClassName + E.Message) > 0, 'Windows gives no thread [' + E.ClassName + ' ' + E.Message + ']');
    end;
  finally SetThreadManager(Old) end;
  Check((W = nil) and (ActiveLspWatches = N), Format('no watch is counted, %d', [ActiveLspWatches - N]));
end;

var Explosive: Boolean;

function Fragile(const Name: String): Boolean;
begin
  if Explosive and (Name = 'boom.py') then begin
    Explosive := False;
    raise Exception.Create('test');
  end;
  Result := IsPy(Name);
end;

// The filter fails while a report is made. Then Windows still owns the buffer.
procedure TestFailure;
begin
  WriteLn('== failure');
  LspWatchQuiet := 200;
  LspWatchRetry := 500;
  Empty(Work);
  Empty(Outside);
  ForceDirectories(Work);
  Store(Outside + '\pack\boom.py', '1');
  Explosive := True;
  Watch := TLspFileWatch.Create(Work, Fragile);
  Sleep(1000);
  Move(Outside + '\pack', Work + '\pack');
  Expect('MANY 0', 'after a failure anything may have changed');
  while Reported(1000) <> '' do;
  Check(not Explosive, 'it has failed');
  Store(Work + '\a.py', '1');
  Expect('a.py+', 'and the watch goes on');
  Watch.Stop;
  LspWatchRetry := 5000;
end;

procedure TestNames;
var Deep, Short: String; I: Integer;

  procedure Put(const Path, Text: String);
  var F: THandle; Done: DWORD;
  begin
    F := CreateFileW(PWideChar(UTF8Decode('\\?\' + Path)), GENERIC_WRITE, 0, nil, CREATE_ALWAYS, 0, 0);
    if F = INVALID_HANDLE_VALUE then RaiseLastOSError;
    WriteFile(F, Text[1], Length(Text), Done, nil);
    CloseHandle(F);
  end;

begin
  WriteLn('== names');
  LspWatchQuiet := 200;
  Empty(Work);
  Deep := Work;
  ForceDirectories(Work);
  for I := 1 to 3 do begin
    Deep := Deep + '\' + StringOfChar(Chr(Ord('a') + I), 100);
    if not CreateDirectoryW(PWideChar(UTF8Decode('\\?\' + Deep)), nil) then RaiseLastOSError;
  end;
  Store(Work + '\a long folder name\a long file name.py', '1');
  Watch := TLspFileWatch.Create(Work, IsPy);
  Sleep(300);
  Short := StringReplace(Copy(Deep, Length(Work) + 2, 999), '\', '/', [rfReplaceAll]);
  Put(Deep + '\x.py', '1');
  Expect(Short + '/x.py+', 'a new file with a path of more than 300 characters');
  Put(Deep + '\x.py', '2');
  Expect(Short + '/x.py~', 'and a changed one');
  CreateDirectoryW(PWideChar(UTF8Decode('\\?\' + Deep + '\sub')), nil);
  Put(Deep + '\sub\y.py', '1');
  ExpectIn(Short + '/sub/y.py+', 'and a folder there');
  DeleteFileW(PWideChar(UTF8Decode('\\?\' + Deep + '\x.py')));
  Expect(Short + '/x.py-', 'and a deleted one');
  Short := ShortForm(Work + '\a long folder name\a long file name.py');
  if Pos('~', ExtractFileName(Short)) = 0 then WriteLn('  skip: this drive has no short names')
  else begin
    TFile.WriteAllText(Short, '2');
    Expect('a long folder name/a long file name.py~', 'a file written by its short name');
    SysUtils.DeleteFile(Short);
    Expect('MANY 0', 'deleted by it, nobody knows which one it was');
  end;
  Watch.Stop;
  Watch := nil;
  Empty(Work);
end;

procedure TestWatch;
var I, Reports: Integer; T, Start, Longest: QWord; Changes: TLspFileChanges; News: TLspNews; Facts: IInterface; First: Int64; Late: String;
begin
  WriteLn('== watch');
  LspWatchQuiet := 200;
  LspWatchLongest := 1000;
  LspWatchRetry := 500;
  Store(Work + '\old.py', '1');
  Store(Work + '\sub\deep\in.py', '1');
  Store(Outside + '\pack\part\x.py', '1');
  Store(Outside + '\plain\readme.txt', '1');
  Store(Work + '\venv\pyvenv.cfg', '');
  Store(Work + '\env\own.py', '1'); // a folder that only has the name
  Watch := TLspFileWatch.Create(Work, IsPy);
  Sleep(300);
  Expect('', 'files that were there are not reported');

  First := LspMutations;
  Store(Work + '\new.py', '1');
  Expect('new.py+', 'a new file');
  Check(LspMutations > First, 'graph results from before no longer count');
  Check(not Watch.Unsettled, 'and nothing is on its way any more');
  First := LspMutations;
  Store(Work + '\old.py', '2');
  Expect('old.py~', 'a changed file');
  Replace(Work + '\old.py', '3');
  Expect('old.py~', 'a file replaced as the editor saves it');
  Store(Work + '\sub\deep\in.py', '22');
  Expect('sub/deep/in.py~', 'a file in a folder below');
  Store(Work + '\env\own.py', '22');
  Expect('env/own.py~', 'a folder named env that is no environment');
  Move(Work + '\new.py', Work + '\moved.py');
  Expect('moved.py+ new.py-', 'a renamed file');
  SysUtils.DeleteFile(Work + '\moved.py');
  Expect('moved.py-', 'a deleted file');
  Store(Work + '\é中😀.py', '1');
  Expect('é中😀.py+', 'a name outside ASCII');

  First := LspMutations;
  Store(Work + '\brief.py', '1');
  SysUtils.DeleteFile(Work + '\brief.py');
  Expect('brief.py-!', 'a file that came and went is reported as gone');
  Store(Outside + '\pack2\x.py', '1');
  Move(Outside + '\pack2', Work + '\pack2');
  Move(Work + '\pack2', Outside + '\pack2');
  Expect('DIR', 'and so is a folder');
  First := LspMutations;
  Store(Work + '\main.o', '1');
  Store(Work + '\program', '1');
  Store(Work + '\a.py.tmp', '1');
  Store(Work + '\__pycache__\a.py', '1');
  Store(Work + '\.git\a.py', '1');
  Store(Work + '\node_modules\m\a.py', '1');
  Store(Work + '\venv\lib\a.py', '1');
  Expect('', 'other files, tools and environments are not reported');
  Check((LspMutations = First) and not Watch.Unsettled, 'and do not touch graph results');

  ForceDirectories(Work + '\blank\inner');
  Expect('', 'an empty new folder is not reported');
  Move(Outside + '\plain', Work + '\plain');
  Expect('', 'nor is one without such files');
  Move(Outside + '\pack', Work + '\pack');
  Expect('DIR', 'a folder moved in with files');
  Move(Work + '\pack', Outside + '\pack');
  Expect('DIR', 'a folder moved out');

  // Another case is another name to an import.
  Store(Work + '\case.py', '1');
  Expect('case.py+', 'a file');
  Move(Work + '\case.py', Work + '\Case.py');
  Expect('case.py- Case.py+', 'spelled another way');
  Store(Work + '\CASE.PY', '2');
  Expect('Case.py~', 'and changed through a third spelling');
  Move(Work + '\Case.py', Work + '\case.py');
  Sleep(600);
  Move(Work + '\case.py', Work + '\Case.py');
  Sleep(600);
  Expect('case.py- Case.py+', 'back and forth without anybody taking it');
  Move(Work + '\Case.py', Work + '\cAse.py');
  Move(Work + '\cAse.py', Work + '\Case.py');
  Expect('Case.py~', 'back and forth at once');
  SysUtils.DeleteFile(Work + '\Case.py');
  Sleep(600);
  Store(Work + '\case.py', '1');
  Sleep(600);
  Expect('Case.py- case.py+', 'deleted and made again in another spelling');
  SysUtils.DeleteFile(Work + '\case.py');
  Expect('case.py-', 'and deleted');

  for I := 1 to 60 do Store(Work + '\old.py', IntToStr(I));
  Expect('old.py~', '60 writes of one file are one change');
  Expect('', 'and nothing follows');

  // Somebody writes all the time. The report may not wait for the end.
  Reports := 0;
  Start := GetTickCount64;
  T := 0;
  repeat
    Store(Work + '\old.py', IntToStr(GetTickCount64));
    Sleep(20);
    if Watch.Take(Changes, News, Facts) then begin
      Inc(Reports);
      if T = 0 then T := GetTickCount64 - Start;
    end;
  until GetTickCount64 - Start > 4500;
  Check((Reports >= 2) and (Reports <= 5) and (T < 2500), Format('steady writing: %d reports in 4.5 s, the first after %d ms', [Reports, T]));
  Reported(1500);

  // Two reports that nobody has taken are put together.
  Store(Work + '\two.py', '1');
  Sleep(600);
  Store(Work + '\two.py', '22');
  SysUtils.DeleteFile(Work + '\é中😀.py');
  Sleep(600);
  Expect('é中😀.py- two.py+', 'a report not taken yet is completed');
  Store(Work + '\three.py', '1');
  Sleep(600);
  SysUtils.DeleteFile(Work + '\three.py');
  Sleep(600);
  Expect('three.py-!', 'or corrected');
  Store(Work + '\three.py', '1');
  SysUtils.DeleteFile(Work + '\three.py');
  Sleep(600);
  Store(Work + '\three.py', '1');
  Sleep(600);
  Expect('three.py+', 'also if the file is there after all');
  SysUtils.DeleteFile(Work + '\three.py');
  Sleep(600);
  Store(Work + '\three.py', '2');
  Sleep(600);
  Expect('three.py~', 'and one that was deleted and written again has changed');
  SysUtils.DeleteFile(Work + '\three.py');
  Expect('three.py-', 'a deleted one that was known is not a short visit');

  // Whoever asks a server between two changes must learn of the second one too.
  Store(Work + '\old.py', 'a');
  Sleep(100);
  First := LspMutations;
  Check(Watch.Unsettled, 'a change that is not reported yet is on its way');
  Store(Work + '\two.py', 'a');
  Sleep(100);
  Check(LspMutations > First, 'the second change of a report counts as well');
  First := LspMutations;
  Store(Work + '\old.py', 'b');
  Sleep(100);
  Check(LspMutations > First, 'and the same file once more');
  Expect('old.py~ two.py~', 'they are one report');
  Check(not Watch.Unsettled, 'then all is told');
  // A change between a report and its taking.
  Store(Work + '\old.py', 'c');
  Sleep(700);
  Store(Work + '\two.py', 'b');
  Sleep(100);
  Expect('old.py~', 'a report from before the last change');
  Check(Watch.Unsettled, 'does not hide that one more is on its way');
  Expect('two.py~', 'which comes next');
  Check(not Watch.Unsettled, 'and is the last');

  Longest := 0;
  for I := 1 to 3000 do begin
    Store(Work + '\flood\f' + IntToStr(I) + '.py', '1');
    if I mod 10 = 0 then begin
      T := GetTickCount64;
      Watch.Take(Changes, News, Facts);
      if GetTickCount64 - T > Longest then Longest := GetTickCount64 - T;
      if lnMany in News then Break;
    end;
  end;
  if not (lnMany in News) then Late := Reported(8000) else Late := 'MANY 0';
  Check(Late = 'MANY 0', '3,000 new files are one report without a list [' + Late + ']');
  Check(Longest <= 50, Format('taking a report does not wait, at most %d ms', [Longest]));
  Reported(3000);
  Store(Work + '\old.py', 'after');
  Expect('old.py~', 'afterwards single files are reported again');

  Watch.Stop;
  T := GetTickCount64 + 3000;
  while (ActiveLspWatches > 0) and (GetTickCount64 < T) do Sleep(5);
  Check(ActiveLspWatches = 0, 'the thread ends');

  // A folder that comes later. Nobody knows what was missed.
  Work := Work + '\later';
  Watch := TLspFileWatch.Create(Work, IsPy);
  Sleep(300);
  Store(Work + '\a.py', '1');
  Expect('MANY 0', 'a folder that was not there is watched once it is');
  Store(Work + '\a.py', '2');
  Expect('a.py~', 'as any other');
  // Renamed, and a new one in its place. The handle stays with the old one.
  Move(Work, Work + '2');
  Store(Work + '\b.py', '1');
  Expect('MANY 0', 'another folder of the same name is noticed');
  while Reported(4 * LspWatchRetry) <> '' do;
  Store(Work + '\b.py', '2');
  Expect('b.py~', 'and watched');
  Store(Work + '2\a.py', '3');
  Expect('', 'unlike the old one');
  SysUtils.DeleteFile(Work + '\b.py');
  RemoveDir(Work);
  Late := Reported;
  Check((Late = 'b.py-') or (Late = 'MANY 0'), 'if it goes, so do its files [' + Late + ']');
  while Reported(4 * LspWatchRetry) <> '' do;
  Check(Watch.Unsettled, 'and as nothing is watched, nobody can rely on it');
  Watch.Stop;
  Work := ExtractFileDir(Work);

  Check(LspWideRoot('C:\') and LspWideRoot(GetEnvironmentVariable('USERPROFILE')) and LspWideRoot('C:\Users') and
    LspWideRoot(GetEnvironmentVariable('SystemRoot')) and not LspWideRoot(Work) and
    not LspWideRoot(GetEnvironmentVariable('USERPROFILE') + '\project'), 'drives and the folder of the user are not watched as a whole');
end;

{ The servers }

constructor THost.Create;
begin
  Manager := TLspManager.Create(Setup);
  Text := TDictionary<String, String>.Create;
end;

destructor THost.Destroy;
begin
  Manager.Free;
  Text.Free;
end;

procedure THost.Setup(S: TLspSession);
begin
  S.ReadBuffer := Read;
  if S is TPyright then begin
    S.ServerPath := GetEnvironmentVariable('LAPIS_ISO_NODE');
    TPyright(S).ScriptPath := GetEnvironmentVariable('LAPIS_ISO_PYRIGHT');
    if FileExists(Outside + '\python\python.exe') then TPyright(S).Interpreter := Outside + '\python\python.exe';
  end else S.ServerPath := GetEnvironmentVariable('LAPIS_ISO_CLANGD');
end;

function THost.Read(const FileName: String; out Value: String): Boolean;
begin
  Result := Text.TryGetValue(LowerCase(FileName), Value);
end;

function THost.Open(const Path, Root: String; Kind: TLspSessionClass): TLspSession;
begin
  Text.AddOrSetValue(LowerCase(Path), TFile.ReadAllText(Path));
  Result := Manager.Bind(Path, Root, Kind);
end;

procedure Pump(H: THost; Ms: Integer);
var T: QWord;
begin
  T := GetTickCount64 + Ms;
  repeat
    Application.ProcessMessages;
    CheckSynchronize(5);
    if H.Manager.TakeFileChanges then begin
      Inc(Foreign);
      LspFilesChanged;
    end;
  until GetTickCount64 >= T;
end;

function Messages(S: TLspSession; const Path: String): String;
var D: TLspDiagnostic;
begin
  Result := '';
  for D in S.Diagnostics(Path) do Result := Result + D.Message + '; ';
end;

// Until a diagnostic of Path holds Part, or, for '', until there is none.
function Await(H: THost; S: TLspSession; const Path, Part: String; Limit: Integer): Boolean;
var T: QWord; Got: String;
begin
  T := GetTickCount64 + Limit;
  repeat
    Pump(H, 20);
    Got := Messages(S, Path);
    if Part = '' then Result := Got = '' else Result := Pos(Part, Got) > 0;
  until Result or (GetTickCount64 > T);
end;

function Sent(const Method: String): Integer;
var S: TFileStream; Data, What: String; At: Integer;
begin
  Result := 0;
  S := TFileStream.Create(LogName, fmOpenRead or fmShareDenyNone);
  try
    SetLength(Data, S.Size);
    S.ReadBuffer(Data[1], Length(Data));
  finally S.Free end;
  What := '"' + StringReplace(Method, '/', '\/', []) + '"';
  Data := StringReplace(Data, '"' + Method + '"', What, [rfReplaceAll]);
  At := Pos(What, Data);
  while At > 0 do begin
    Inc(Result);
    At := Pos(What, Data, At + 1);
  end;
end;

procedure TestPyright;
const Told = 'workspace/didChangeWatchedFiles';
var H: THost; S: TLspSession; Main: String; N, I: Integer;
  procedure Change(const What, Wanted: String);
  begin
    Check(Await(H, S, Main, Wanted, 30000), What + ' [' + Messages(S, Main) + ']');
  end;
begin
  WriteLn('== Pyright');
  Empty(Work);
  Main := Work + '\main.py';
  Store(Work + '\helper.py', 'def size() -> int:'#10'    return 1'#10);
  Store(Work + '\other.py', 'value = 1'#10);
  Store(Main, 'from helper import size'#10'text: str = size()'#10);
  H := THost.Create;
  try
    S := H.Open(Main, Work, TPyright);
    Change('a wrong type is reported', '"int" is not assignable to "str"');
    Pump(H, 2000);
    N := Sent(Told);
    Check(N = 0, 'opening a project tells of no changes');

    Store(Work + '\helper.py', 'def size() -> str:'#10'    return "1"'#10);
    Change('a closed file changed by another program is read again', '');
    Pump(H, 1500);
    Check(Sent(Told) = N + 1, Format('with one message, %d', [Sent(Told) - N]));
    Check(Foreign = 1, 'and graph results from before are dropped');

    // The editor saves the open file. Pyright knows its text already.
    N := Sent(Told);
    Foreign := 0;
    Replace(Main, H.Text[LowerCase(Main)]);
    S.DocumentSaved(Main);
    Pump(H, 2500);
    Check((Sent(Told) = N) and (Foreign = 0), Format('a save in the editor is not told twice, %d', [Sent(Told) - N]));
    Store(Work + '\notes.txt', 'x');
    Store(Work + '\__pycache__\helper.py', 'x');
    Pump(H, 2000);
    Check(Sent(Told) = N, 'other files are not told at all');

    // The editor wrote a file. Another program changes it and puts it back with its old time.
    H.Text.AddOrSetValue(LowerCase(Work + '\helper.py'), TFile.ReadAllText(Work + '\helper.py'));
    S.DocumentOpened(Work + '\helper.py');
    Replace(Work + '\helper.py', H.Text[LowerCase(Work + '\helper.py')]);
    S.DocumentSaved(Work + '\helper.py');
    Pump(H, 1500);
    S.DocumentClosed(Work + '\helper.py');
    CopyFileW(PWideChar(UTF8Decode(Work + '\helper.py')), PWideChar(UTF8Decode(Outside + '\helper.bak')), False);
    Store(Work + '\helper.py', 'def size() -> int:'#10'    return 1'#10);
    Change('a saved file changed by another program', '"int" is not assignable to "str"');
    CopyFileW(PWideChar(UTF8Decode(Outside + '\helper.bak')), PWideChar(UTF8Decode(Work + '\helper.py')), False);
    Change('and put back with its old time', '');

    // The same within one report, and Pyright has read the file in between.
    LspWatchQuiet := 8000;
    LspWatchLongest := 16000;
    S.DocumentOpened(Work + '\helper.py');
    Replace(Work + '\helper.py', H.Text[LowerCase(Work + '\helper.py')]);
    S.DocumentSaved(Work + '\helper.py');
    Pump(H, 500);
    S.DocumentClosed(Work + '\helper.py');
    CopyFileW(PWideChar(UTF8Decode(Work + '\helper.py')), PWideChar(UTF8Decode(Outside + '\helper.bak')), False);
    Store(Work + '\helper.py', 'def size() -> int:'#10'    return 1'#10);
    TSessionAccess(S).Client.Notify(Told, TJSONObject.Create(['changes', TJSONArray.Create([
      TJSONObject.Create(['uri', PathToUri(Work + '\helper.py'), 'type', 2])])]));
    Check(Await(H, S, Main, '"int" is not assignable to "str"', 6000), 'a change that Pyright sees by itself');
    CopyFileW(PWideChar(UTF8Decode(Outside + '\helper.bak')), PWideChar(UTF8Decode(Work + '\helper.py')), False);
    Change('and that is undone before the report', '');
    LspWatchQuiet := 500;
    LspWatchLongest := 3000;

    SysUtils.DeleteFile(Work + '\helper.py');
    Change('a deleted module', 'could not be resolved');
    Store(Work + '\helper.py', 'def size() -> str:'#10'    return "1"'#10);
    Change('a new module is found', '');

    // Pyright looks for a module while it is there for a moment.
    SysUtils.DeleteFile(Work + '\helper.py');
    Change('deleted again', 'could not be resolved');
    Pump(H, 1500);
    LspWatchQuiet := 6000;
    LspWatchLongest := 12000;
    Store(Work + '\helper.py', 'def size() -> str:'#10'    return "1"'#10);
    TSessionAccess(S).Client.Notify(Told, TJSONObject.Create(['changes', TJSONArray.Create([
      TJSONObject.Create(['uri', PathToUri(Work + '\helper.py'), 'type', 1])])]));
    Check(Await(H, S, Main, '', 5000), 'and seen before the watch reports it');
    N := Sent(Told);
    SysUtils.DeleteFile(Work + '\helper.py');
    Change('a module that came and went is not believed in', 'could not be resolved');
    Check(Sent(Told) = N + 1, 'after one message');
    LspWatchQuiet := 500;
    LspWatchLongest := 3000;
    Store(Work + '\helper.py', 'def size() -> str:'#10'    return "1"'#10);
    Change('and the module can come back', '');
    Move(Work + '\helper.py', Work + '\away.txt');
    Store(Outside + '\helper\__init__.py', 'def size() -> int:'#10'    return 1'#10);
    Change('a renamed module', 'could not be resolved');
    Move(Outside + '\helper', Work + '\helper');
    Change('a package moved in as a folder', '"int" is not assignable to "str"');

    Move(Work + '\helper', Work + '\Helper');
    Change('a package that is spelled another way', 'could not be resolved');
    Move(Work + '\Helper', Work + '\helper');
    Change('and back', '"int" is not assignable to "str"');
    Store(Work + '\third.py', 'def size() -> int:'#10'    return 1'#10);
    H.Text[LowerCase(Main)] := 'from third import size'#10'text: str = size()'#10;
    S.DocumentChanged(Main);
    Change('a third module', '"int" is not assignable to "str"');
    Move(Work + '\third.py', Work + '\Third.py');
    Change('that is spelled another way', 'could not be resolved');
    Move(Work + '\Third.py', Work + '\third.py');
    Change('and back', '"int" is not assignable to "str"');
    H.Text[LowerCase(Main)] := 'from helper import size'#10'text: str = size()'#10;
    S.DocumentChanged(Main);

    // More than can be named: one message, and everything is read again.
    N := Sent(Told);
    Store(Work + '\helper\__init__.py', 'def size() -> str:'#10'    return "1"'#10);
    for I := 1 to 1500 do Store(Work + '\many\f' + IntToStr(I) + '.py', 'x = 1'#10);
    Change('a change among 1,500 others is not lost', '');
    Pump(H, 4000);
    Check((Sent(Told) - N >= 1) and (Sent(Told) - N <= 5), Format('with few messages, %d', [Sent(Told) - N]));
    Store(Work + '\pyrightconfig.json', '{"reportUndefinedVariable": "none", "typeCheckingMode": "off"}');
    Store(Work + '\helper\__init__.py', 'def size() -> int:'#10'    return 1'#10);
    Pump(H, 6000);
    Check(Messages(S, Main) = '', 'a new configuration file is used [' + Messages(S, Main) + ']');

    // The root itself is not part of this configuration.
    Store(Work + '\pyrightconfig.json', '{"include": ["src"]}');
    Change('a changed configuration file', '"int" is not assignable to "str"');
    N := Sent(Told);
    Store(Work + '\helper\__init__.py', 'def size() -> str:'#10'    return "1"'#10);
    for I := 1 to 1500 do Store(Work + '\more\f' + IntToStr(I) + '.py', 'x = 1'#10);
    Change('many changes with a configuration that leaves the root out', '');
    Check(Sent(Told) - N <= 5, Format('with few messages, %d', [Sent(Told) - N]));
    Move(Work + '\helper', Outside + '\helper');
    Change('a package moved away', 'could not be resolved');
    Move(Outside + '\helper', Work + '\helper');
    Change('and back', '');
    SysUtils.DeleteFile(Work + '\helper\__init__.py');
    RemoveDir(Work + '\helper');
    Change('a module deleted by itself', 'could not be resolved');
    Store(Work + '\helper.py', 'def size() -> str:'#10'    return "1"'#10);
    Change('and a new one', '');
  finally H.Free end;
end;

// On a busy machine a server takes longer to start.
procedure PumpUntilReady(H: THost; S: TLspSession; Ms: Integer);
var T: QWord;
begin
  T := GetTickCount64 + 30000;
  while (S.State <> csReady) and (GetTickCount64 < T) do Pump(H, 20);
  Pump(H, Ms);
end;

type
  // One graph request at a time, as the product would make it.
  TAsk = class
    Broker: TGraphBroker;
    Text: String;
    Done: Boolean;
    procedure Got(Ticket: Int64; Outcome: TGraphOutcome; Reply: TGraphReply);
    procedure Submit(const Path: String; Line, Character: Integer);
    // Whether an answer came within Limit ms.
    function Wait(Limit: Integer): Boolean;
  end;

function AllowAll(Session: TLspSession; const Method: String): Boolean;
begin Result := True end;

procedure TAsk.Got(Ticket: Int64; Outcome: TGraphOutcome; Reply: TGraphReply);
var S: String;
begin
  Done := True;
  WriteStr(Text, Outcome);
  if Reply <> nil then for S in Reply.Items do Text := Text + ' ' + S;
end;

procedure TAsk.Submit(const Path: String; Line, Character: Integer);
var I: TGraphIntent;
begin
  I := Default(TGraphIntent);
  I.Method := 'textDocument/definition';
  I.Path := Path;
  I.DocumentBytes := 4096; // bounded test fixture
  I.Params := Format('{"textDocument":{"uri":"%s"},"position":{"line":%d,"character":%d}}', [PathToUri(Path), Line, Character]);
  I.Receiver := Got;
  Done := False;
  Text := '';
  Broker.BeginBatch(1);
  Broker.Submit(I);
end;

function TAsk.Wait(Limit: Integer): Boolean;
var T: QWord;
begin
  T := GetTickCount64 + Limit;
  while not Done and (GetTickCount64 < T) do begin
    Broker.Tick;
    Application.ProcessMessages;
    CheckSynchronize(2);
  end;
  Result := Done;
end;

function NtSuspendProcess(Process: THandle): LongInt; stdcall; external 'ntdll.dll';
function NtResumeProcess(Process: THandle): LongInt; stdcall; external 'ntdll.dll';

// The server that this program started last.
function Child(const Name: String): THandle;
var Snap: THandle; E: TProcessEntry32; Id: DWORD;
begin
  Id := 0;
  Snap := CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
  E.dwSize := SizeOf(E);
  if Process32First(Snap, E) then
    repeat
      if (E.th32ParentProcessID = GetCurrentProcessId) and SameText(E.szExeFile, Name) then Id := E.th32ProcessID;
    until not Process32Next(Snap, E);
  CloseHandle(Snap);
  Result := OpenProcess(PROCESS_ALL_ACCESS, False, Id);
end;

// A graph request may only be answered by a server that knows the files.
procedure TestGraph;
const Told = 'workspace/didChangeWatchedFiles';
var H: THost; S: TLspSession; Main, Text: String; A: TAsk; N, I: Integer; Server: THandle; T: QWord;
begin
  WriteLn('== graph');
  Empty(Work);
  Main := Work + '\main.py';
  Text := 'def size() -> str:'#10'    return "1"'#10;
  Store(Work + '\helper.py', Text);
  Store(Work + '\other.py', 'value = 1'#10);
  Store(Main, 'from helper import size'#10'text: str = size()'#10);
  H := THost.Create;
  A := TAsk.Create;
  try
    A.Broker := TGraphBroker.Create(H.Manager, AllowAll, False);
    S := H.Open(Main, Work, TPyright);
    PumpUntilReady(H, S, 4000);
    A.Submit(Main, 1, 12);
    Check(A.Wait(10000) and (Pos('goAnswered', A.Text) = 1) and (Pos('"line":0', A.Text) > 0), 'the function is in the first line [' + Copy(A.Text, 1, 60) + ']');

    Store(Work + '\other.py', 'value = 2'#10);
    Sleep(60);
    Store(Work + '\helper.py', StringOfChar(#10, 5) + Text);
    Sleep(60);
    N := Sent(Told);
    A.Submit(Main, 1, 12);
    Check(not A.Wait(1500), 'nobody is asked before the server was told [' + Copy(A.Text, 1, 60) + ']');
    Check(A.Broker.Hold = ghUnsynchronized, 'because it does not know the files');
    Pump(H, 1000);
    Check(Sent(Told) = N + 1, 'then it is told');
    A.Wait(5000);
    Check(Pos('goStale', A.Text) = 1, 'a request from before is out of date [' + Copy(A.Text, 1, 60) + ']');
    A.Submit(Main, 1, 12);
    Check(A.Wait(10000) and (Pos('goAnswered', A.Text) = 1) and (Pos('"line":5', A.Text) > 0), 'a new one gets the new line [' + Copy(A.Text, 1, 60) + ']');

    // Too much is waiting for the server to be told now.
    Server := Child('node.exe');
    NtSuspendProcess(Server);
    try
      I := 0;
      while not TSessionAccess(S).Client.Congested and (I < 200) do begin
        TSessionAccess(S).Client.Notify('$/filler', TJSONObject.Create(['text', StringOfChar('x', 1024 * 1024)]));
        Inc(I);
      end;
      Check(TSessionAccess(S).Client.Congested, 'the server is far behind');
      N := Sent(Told);
      Store(Work + '\helper.py', StringOfChar(#10, 7) + Text);
      T := GetTickCount64 + 6000;
      while not H.Manager.TakeFileChanges and (GetTickCount64 < T) do Sleep(5);
      Check((Sent(Told) = N) and not S.Synchronized, 'it is not told, and that is known');
    finally
      NtResumeProcess(Server);
      CloseHandle(Server);
    end;
    T := GetTickCount64 + 20000;
    while (TSessionAccess(S).Client.Congested or not TSessionAccess(S).Client.OutboxIdle) and (GetTickCount64 < T) do begin
      Application.ProcessMessages;
      CheckSynchronize(5);
    end;
    Check(not S.Synchronized, 'nor may it be asked when it has caught up');
    Pump(H, 100);
    Check((Sent(Told) = N + 1) and S.Synchronized, 'but once it was told');
  finally
    A.Broker.Free;
    A.Free;
    H.Free;
  end;
end;

procedure TestClangd;
const Saved = 'textDocument/didSave';
var H: THost; S: TLspSession; Main, Second: String; N: Integer;
begin
  WriteLn('== clangd');
  Empty(Work);
  Main := Work + '\main.cpp';
  Second := Work + '\second.cpp';
  Store(Work + '\part.h', '#pragma once'#10'int size();'#10);
  Store(Work + '\closed.cpp', 'int size() { return 1; }'#10);
  Store(Main, '#include "part.h"'#10'int main() { return size(); }'#10);
  Store(Second, '#include "part.h"'#10'int twice() { return 2 * size(); }'#10);
  H := THost.Create;
  try
    S := H.Open(Main, Work, TClangd);
    H.Open(Second, Work, TClangd);
    Pump(H, 6000);
    Check((S.State = csReady) and (Messages(S, Main) + Messages(S, Second) = ''), 'both files are clean [' + Messages(S, Main) + ']');
    N := Sent(Saved);

    Store(Work + '\closed.cpp', 'int size() { return 2; }'#10);
    Pump(H, 2000);
    Check(Sent(Saved) = N, 'a closed source file causes no work');
    Foreign := 0;
    Store(Work + '\part.h', '#pragma once'#10'int length();'#10);
    Check(Await(H, S, Main, 'size', 20000), 'a header changed by another program is read again [' + Messages(S, Main) + ']');
    Check(Await(H, S, Second, 'size', 10000), 'for every open file');
    Pump(H, 1500);
    Check((Sent(Saved) = N + 1) and (Foreign = 1), Format('with one message, %d', [Sent(Saved) - N]));

    Replace(Main, H.Text[LowerCase(Main)]);
    S.DocumentSaved(Main);
    Pump(H, 2500);
    Check((Sent(Saved) = N + 2) and (Foreign = 1), Format('a save in the editor sends its own message only, %d', [Sent(Saved) - N]));
    Store(Work + '\part.h', '#pragma once'#10'int size();'#10);
    Check(Await(H, S, Main, '', 20000), 'and back again');

    Store(Work + '\part.tcc', 'int size();'#10);
    H.Text[LowerCase(Main)] := '#include "part.tcc"'#10'int main() { return size(); }'#10;
    S.DocumentChanged(Main);
    Check(Await(H, S, Main, '', 20000), 'a header for templates');
    Pump(H, 2000);
    Store(Work + '\part.tcc', 'int length();'#10);
    Check(Await(H, S, Main, 'size', 20000), 'is read again as well');

    // As the Recycle Bin takes it, in one step.
    Store(Outside + '\part-1.2\deep.h', '#pragma once'#10'int depth();'#10);
    Move(Outside + '\part-1.2', Work + '\part-1.2');
    Pump(H, 2000);
    H.Text[LowerCase(Main)] := '#include "part.h"'#10'#include "part-1.2/deep.h"'#10'int main() { return size() + depth(); }'#10;
    S.DocumentChanged(Main);
    Check(Await(H, S, Main, '', 20000), 'a header in a folder with a dot');
    Pump(H, 2000);
    Move(Work + '\part-1.2', Outside + '\part-1.2');
    Check(Await(H, S, Main, 'not found', 20000), 'is missed when the folder goes [' + Messages(S, Main) + ']');
    Move(Outside + '\part-1.2', Work + '\part-1.2');
    Check(Await(H, S, Main, '', 20000), 'and found again');
    Check(Sent('workspace/didChangeWatchedFiles') = 0, 'clangd gets no message that it ignores');
  finally H.Free end;
end;

// The folder is opened late. Between, a file changes that the server has read.
procedure TestLate;
const Saved = 'textDocument/didSave';
var H: THost; S: TLspSession; Main: String; N: Integer;
begin
  WriteLn('== late');
  Empty(Work);
  Main := Work + '\main.cpp';
  Store(Work + '\part.h', 'int none;'#10);
  Store(Main, '#include "part.h"'#10'int main() { return none; }'#10);
  Blocked := True;
  Opened := 0;
  LspWatchProbe := Block;
  H := THost.Create;
  try
    S := H.Open(Main, Work, TClangd);
    PumpUntilReady(H, S, 3000);
    N := Sent(Saved);
    Check((S.State = csReady) and not S.Synchronized, 'the server is there first, and nobody relies on it');
    Store(Work + '\part.h', 'int other;'#10);
    Pump(H, 1000);
    Check(Sent(Saved) = N, 'nothing is told while nobody watches');
    Blocked := False;
    Check(Await(H, S, Main, 'undeclared', 10000), 'what changed until then is told');
    Pump(H, 2000);
    Check((Sent(Saved) = N + 1) and S.Synchronized, Format('once, %d', [Sent(Saved) - N]));
  finally
    Blocked := False;
    H.Free;
    LspWatchProbe := nil;
  end;
end;

// Which folders Pyright watches with this configuration, relative to Work.
procedure TestScope;
const Section = '[tool.pyright]'#10;

  procedure Expect(const Name, Text, Wanted: String);
  var Scope: TPyrightScope; Facts: IInterface; Files: TLspFileStamps; Root, Got: String;
  begin
    if Name <> '' then Store(Work + '\' + Name, Text);
    Facts := PyrightScope(Work + '\app', nil, Files);
    Scope := Facts as TPyrightScope;
    Got := '';
    for Root in Scope.Roots do Got := Trim(Got + ' ' + StringReplace(Copy(Root, Length(Work) + 2, 999), '\', '/', [rfReplaceAll]));
    if Scope.Roots = nil then Got := 'unknown';
    Check(Got = Wanted, 'scope of ' + StringReplace(StringReplace(Name + ' ' + Text, #10, ' | ', [rfReplaceAll]), #13, '', [rfReplaceAll]) + ' [' + Got + ']');
  end;

begin
  WriteLn('== scope');
  Empty(Work);
  ForceDirectories(Work + '\app');
  Expect('', '', 'app/');
  Expect('app\pyproject.toml', '[project]'#10'name = "x"'#10'dependencies = ["pyright>=1.1"]'#10'[tool.setuptools.packages.find]'#10'include = ["src"]'#10, 'app/');
  // Pyright goes on above if this file does not mention it.
  Expect('pyproject.toml', Section + 'include = ["app/src"]'#10, 'app/src/');
  Expect('pyrightconfig.json', '{"include": ["app/lib"]}', 'app/lib/');
  Expect('app\pyproject.toml', Section + 'typeCheckingMode = "off"'#10, 'app/');
  Expect('app\pyproject.toml', Section + 'include = ["src", ''t/**/x'', "a/b*"] # all'#10, 'app/src/ app/t/ app/a/');
  Expect('app\pyproject.toml', '  [ tool . "pyright" ] # x'#13#10'strict = ["y"]'#13#10' include = ['#13#10'  "src", # "no"'#13#10'  "../other",'#13#10' ]'#13#10, 'app/src/ other/');
  Expect('app\pyproject.toml', '[tool]'#10'pyright.include = ["src"]'#10, 'app/src/');
  Expect('app\pyproject.toml', '[tool]'#10'pyright = { include = ["src"] }'#10, 'unknown');
  Expect('app\pyproject.toml', '[[tool.pyright.executionEnvironments]]'#10'root = "src"'#10, 'app/');
  Expect('app\pyproject.toml', Section + 'include = ["s\u0072c"]'#10, 'unknown');
  Expect('app\pyproject.toml', Section + 'include = """src"""'#10, 'unknown');
  Expect('app\pyproject.toml', Section + 'include = ["src"', 'unknown');
  Expect('app\pyproject.toml', Section + 'extends = "base.toml"'#10, 'app/');
  Store(Work + '\base\one.toml', Section + 'include = ["lib"]'#10'extends = ''two.json'''#10);
  Store(Work + '\base\two.json', '{"include": ["far"], "extends": "../app/pyproject.toml"}');
  Expect('app\pyproject.toml', Section + 'extends = "../base/one.toml" # x'#10, 'base/lib/');
  Expect('app\pyproject.toml', Section + 'extends = "../base/two.json"'#10, 'base/far/');
  Expect('app\pyproject.toml', Section + 'extends = "../base/two.json"'#10'include = ["src"]'#10, 'app/src/');
  Expect('app\pyproject.toml', Section + 'extends = ["../base/two.json"]'#10, 'unknown');
  Store(Work + '\app\pyproject.toml', '');
  Expect('app\pyrightconfig.json', '{}', 'app/');
  Expect('app\pyrightconfig.json', '{ // all'#10' "exclude": ["old"], /* "include": ["x"] */'#10' "strict": ["."],'#10'}', 'app/');
  Expect('app\pyrightconfig.json', '{"incl\u0075de": ["src/**", "./tests", "."]}', 'app/src/ app/tests/ app/');
  Expect('app\pyrightconfig.json', '{"include": []}', 'app/');
  Expect('app\pyrightconfig.json', '{"include": "src"}', 'unknown');
  Expect('app\pyrightconfig.json', '{"include": ["src", 1]}', 'unknown');
  Expect('app\pyrightconfig.json', '{"include": ["C:/src"]}', 'unknown');
  Expect('app\pyrightconfig.json', '{"extends": "none.json"}', 'app/');
  Expect('app\pyrightconfig.json', '{"extends": "pyrightconfig.json", "include": ["src"]}', 'app/src/');
  Expect('app\pyrightconfig.json', '{"extends": "../base/two.json"}', 'base/far/');
  Expect('app\pyrightconfig.json', '{"extends": 1}', 'unknown');
  Expect('app\pyrightconfig.json', '{"include": ["src"', 'unknown');
  Expect('app\pyrightconfig.json', '', 'unknown');
end;

{ What each change costs }

// This program under the name python.exe, in the place of an interpreter.
function PythonRuns: String;
begin
  Result := Outside + '\python\runs.txt';
end;

procedure ActAsPython;
var F: TextFile; I: Integer; All: String;
begin
  AssignFile(F, ExtractFilePath(ParamStr(0)) + 'runs.txt');
  if FileExists(ExtractFilePath(ParamStr(0)) + 'runs.txt') then Append(F) else Rewrite(F);
  WriteLn(F, 'run');
  CloseFile(F);
  All := '';
  for I := 1 to ParamCount do All := All + ' ' + ParamStr(I);
  if Pos('version_info', All) > 0 then WriteLn('[3, 12, 0, "final", 0]') else WriteLn('{"path": [], "prefix": "C:/nowhere"}');
end;

function Runs: Integer;
var L: TStringList;
begin
  L := TStringList.Create;
  try
    if FileExists(PythonRuns) then L.LoadFromFile(PythonRuns);
    Result := L.Count;
  finally L.Free end;
end;

type TCostly = (coNothing, coNotChanged); // what makes Python start: all but a changed file in src

// Opened is the file in the editor. It uses part from the folder src and helper from
// the project itself.
procedure TestCosts(const Title, Name, Config, Opened: String; Costly: TCostly);
const
  Wrong = '"int" is not assignable to "str"';
  Missing = 'could not be resolved';
  ConfigAbove = 'pyrightconfig.json';
  Good = 'def size() -> str:'#10'    return "1"'#10;
  Bad = 'def size() -> int:'#10'    return 1'#10;
var H: THost; S: TLspSession; Main, Home: String; I: Integer;

  procedure Step(const What, Wanted: String; Plain: Boolean = False);
  var Before, Now: Integer; Right: Boolean;
  begin
    Before := Runs;
    Right := Await(H, S, Main, Wanted, 15000);
    Pump(H, 1200); // for a Python that starts late
    Now := Runs - Before;
    if Wanted = '' then Right := Right and (Messages(S, Main) = '') else Right := Right and (Pos(Wanted, Messages(S, Main)) > 0);
    Check(Right, What + ' [' + Messages(S, Main) + ']');
    Check((Now = 0) or (Costly = coNotChanged) and not Plain and (Now <= 6), Format('  Python was started %d times', [Now]));
  end;

begin
  WriteLn('== ', Title);
  Empty(Work);
  Empty(Outside);
  Home := Work + '\app';
  ForceDirectories(Outside + '\python');
  if not CopyFileW(PWideChar(UTF8Decode(ParamStr(0))), PWideChar(UTF8Decode(Outside + '\python\python.exe')), False) then RaiseLastOSError;
  if Name <> '' then Store(Work + '\' + Name, Config);
  if Name = ConfigAbove then Store(Home + '\pyproject.toml', '[project]'#10'name = "x"'#10);
  Store(Home + '\base.json', '{"include": ["src"]}');
  Store(Home + '\src\part.py', Good);
  Store(Home + '\helper.py', Good);
  Main := Home + '\' + Opened;
  Store(Main, 'from src.part import size as one'#10'from helper import size as two'#10'a: str = one()'#10'b: str = two()'#10);
  H := THost.Create;
  try
    S := H.Open(Main, Home, TPyright);
    PumpUntilReady(H, S, 3000);
    for I := 1 to 100 do if Runs < 3 then Pump(H, 100);
    Check((S.State = csReady) and (Messages(S, Main) = '') and (Runs > 0), Format('ready after %d starts of Python [%s]', [Runs, Messages(S, Main)]));
    // Included in every configuration here.
    Store(Home + '\src\part.py', Bad);
    Step('a changed file', Wrong, True);
    SysUtils.DeleteFile(Home + '\src\part.py');
    Step('a deleted one', Missing);
    Store(Home + '\src\part.py', Good);
    Step('a new one', '');
    // Left out by some.
    Store(Home + '\helper.py', Bad);
    Step('a changed file next to them', Wrong);
    SysUtils.DeleteFile(Home + '\helper.py');
    Step('a deleted one', Missing);
    Store(Outside + '\helper\__init__.py', Bad);
    Move(Outside + '\helper', Home + '\helper');
    Step('a package moved in', Wrong);
    Move(Home + '\helper', Outside + '\helper');
    Step('and out', Missing);
    Store(Home + '\helper.py', Good);
    for I := 1 to 400 do Store(Home + '\many\f' + IntToStr(I) + '.py', 'x = 1'#10);
    Step('a new file among 400', '');
  finally H.Free end;
end;

// Configuration files that are not in the project, and what a change costs if only they
// can tell Pyright.
procedure TestSetup;
const
  Wrong = '"int" is not assignable to "str"';
  Text = 'def size() -> %s:'#10'    return %s'#10;
var H: THost; S: TLspSession; Home, Main: String; I, Before: Integer; T: QWord;

  procedure Open_;
  var I: Integer;
  begin
    H := THost.Create;
    S := H.Open(Main, Home, TPyright);
    PumpUntilReady(H, S, 3000);
    for I := 1 to 100 do if Runs < 3 then Pump(H, 100);
  end;

  procedure Step(const What, Wanted: String);
  begin
    Before := Runs;
    Check(Await(H, S, Main, Wanted, 9000), What + ' [' + Messages(S, Main) + ']');
    Pump(H, 3000);
    Check(Runs - Before <= 3, Format('  Python was started %d times', [Runs - Before]));
  end;

begin
  WriteLn('== setup');
  Empty(Work);
  Empty(Outside);
  LspWatchRetry := 1000;
  Home := Work + '\app';
  Main := Home + '\main.py';
  ForceDirectories(Outside + '\python');
  if not CopyFileW(PWideChar(UTF8Decode(ParamStr(0))), PWideChar(UTF8Decode(Outside + '\python\python.exe')), False) then RaiseLastOSError;
  Store(Home + '\pyproject.toml', '[project]'#10'name = "x"'#10);
  Store(Main, 'text: str = 1'#10);
  Open_;
  try
    Check(Await(H, S, Main, 'is not assignable', 10000), 'without a configuration');
    Store(Work + '\pyrightconfig.json', '{"typeCheckingMode": "off"}');
    Step('a new one above the project', '');
    Store(Work + '\pyrightconfig.json', '{"typeCheckingMode": "basic"}');
    Step('is changed', 'is not assignable');
    Store(Work + '\base\two.json', '{"typeCheckingMode": "off"}');
    Store(Work + '\base\one.json', '{"extends": "two.json"}');
    Store(Home + '\pyrightconfig.json', '{"extends": "../base/one.json"}');
    Step('one in the project, which extends others', '');
    Store(Work + '\base\two.json', '{"typeCheckingMode": "basic"}');
    Step('the last of them is changed', 'is not assignable');
    Store(Work + '\base\two.json', '{"typeCheckingMode": "off"}');
    Step('and changed back', '');
    SysUtils.DeleteFile(Home + '\pyrightconfig.json');
    Step('the one in the project is deleted', 'is not assignable');
    Before := Runs;
    Pump(H, 3000);
    Check(Runs = Before, 'and then Python rests');
  finally H.Free end;

  // Nothing is left that Pyright would listen to: the only file it includes may be excluded.
  SysUtils.DeleteFile(Work + '\pyrightconfig.json');
  Store(Home + '\pyrightconfig.json', '{"include": ["src"], "exclude": ["src/old"]}');
  Store(Home + '\src\part.py', 'x = 1'#10);
  Store(Home + '\helper.py', Format(Text, ['str', '"1"']));
  Store(Main, 'from helper import size'#10'text: str = size()'#10);
  PyrightConfigRest := 6000;
  Open_;
  try
    Check(Messages(S, Main) = '', 'all is right [' + Messages(S, Main) + ']');
    Before := Runs;
    T := GetTickCount64;
    for I := 1 to 5 do begin
      Store(Home + '\helper.py', Format(Text, ['str', '"' + IntToStr(I) + '"']));
      Pump(H, 1000);
    end;
    Store(Home + '\helper.py', Format(Text, ['int', '1']));
    Check(Await(H, S, Main, Wrong, 15000), Format('the last of six changes is not lost, after %d ms', [GetTickCount64 - T]));
    Pump(H, 1500);
    Check(Runs - Before <= 6, Format('for %d starts of Python', [Runs - Before]));
    Check(S.Synchronized, 'and all is told');
  finally
    H.Free;
    PyrightConfigRest := 10000;
    LspWatchRetry := 5000;
  end;
end;

type
  // Windows gives no thread for the watch at first.
  TUnwatched = class(TClangd)
  protected
    class function WatchedFiles: TLspFileFilter; override;
  end;

class function TUnwatched.WatchedFiles: TLspFileFilter;
begin
  if Explosive then raise EOSError.Create('test');
  Result := inherited WatchedFiles;
end;

procedure TestUnwatched;
var H: THost; S: TLspSession;
begin
  Empty(Work);
  Store(Work + '\part.h', 'int none;'#10);
  Store(Work + '\main.cpp', '#include "part.h"'#10'int main() { return none; }'#10);
  Explosive := True;
  LspWatchRetry := 500;
  H := THost.Create;
  try
    S := nil;
    try
      S := H.Open(Work + '\main.cpp', Work, TUnwatched);
    except
      on E: EOSError do Check(False, 'a server needs no watch');
    end;
    if S <> nil then begin
      Pump(H, 4000);
      Check((S.State = csReady) and (ActiveLspWatches = 0), 'a server works without a watch');
      Store(Work + '\part.h', 'int other;'#10);
      Pump(H, 2000);
      Check(Messages(S, Work + '\main.cpp') = '', 'and does not hear of a change');
      Explosive := False;
      Check(Await(H, S, Work + '\main.cpp', 'undeclared', 20000), 'but as soon as there can be a watch');
    end;
  finally
    H.Free;
    LspWatchRetry := 5000;
  end;
end;

function Chosen(const Part: String): Boolean;
begin
  Result := (ParamStr(2) = '') or AnsiMatchText(Part, ParamStr(2).Split([',']));
end;

var T: QWord;
begin
  if SameText(ExtractFileName(ParamStr(0)), 'python.exe') then begin
    ActAsPython;
    Exit;
  end;
  Application.Initialize;
  Work := ExpandFileName(ParamStr(1)) + '\project';
  Outside := ExpandFileName(ParamStr(1)) + '\outside';
  if ParamStr(2) = '--deep' then DeepCase(ParamStr(3), StrToInt(ParamStr(4)));
  LogName := GetEnvironmentVariable('LAPIS_LSP_LOG');
  if (ParamStr(1) = '') or (LogName = '') then Halt(2);
  Empty(Work);
  Empty(Outside);
  ForceDirectories(Work);
  try
    if Chosen('watch') then TestWatch;
    LspWatchQuiet := 500;
    LspWatchLongest := 3000;
    LspWatchRetry := 5000;
    Empty(Outside);
    ForceDirectories(Outside);
    if Chosen('folders') then begin
      TestFolders(False);
      TestFolders(True);
      LspWatchQuiet := 500;
    end;
    if Chosen('bare') then TestBare;
    if Chosen('refusal') then TestRefusal;
    if Chosen('storm') then TestStorm;
    if Chosen('replace') then TestReplace;
    if Chosen('deep') then TestDeep;
    LspWatchQuiet := 500;
    if Chosen('failure') then begin
      TestFailure;
      TestUnwatched;
      LspWatchQuiet := 500;
    end;
    if Chosen('names') then begin
      TestNames;
      LspWatchQuiet := 500;
    end;
    if Chosen('clangd') then TestClangd;
    if Chosen('late') then TestLate;
    SysUtils.DeleteFile(LogName);
    Foreign := 0;
    if Chosen('pyright') then TestPyright;
    if Chosen('graph') then TestGraph;
    if Chosen('scope') then TestScope;
    if Chosen('setup') then TestSetup;
    if Chosen('costs') then begin
      TestCosts('no configuration', '', '', 'main.py', coNothing);
      TestCosts('a configuration that excludes', 'app\pyrightconfig.json', '{"exclude": ["old"]}', 'main.py', coNothing);
      TestCosts('one that includes src, with an open file in it', 'app\pyrightconfig.json', '{"include": ["src"]}', 'src\main.py', coNothing);
      TestCosts('the same in pyproject.toml', 'app\pyproject.toml', '[tool.pyright]'#10'include = ["src"]'#10, 'src\main.py', coNothing);
      TestCosts('one that includes src, with an open file outside', 'app\pyrightconfig.json', '{"include": ["src"]}', 'main.py', coNothing);
      TestCosts('the same from the folder above', 'pyrightconfig.json', '{"include": ["app/src"]}', 'main.py', coNothing);
      TestCosts('one that also excludes', 'app\pyrightconfig.json', '{"include": ["src"], "exclude": ["src/old"]}', 'main.py', coNotChanged);
      TestCosts('one that extends another', 'app\pyrightconfig.json', '{"extends": "base.json"}', 'main.py', coNothing);
      Empty(Outside);
    end;
    T := GetTickCount64 + 3000;
    while (ActiveLspWatches > 0) and (GetTickCount64 < T) do Sleep(5);
    Check(ActiveLspWatches = 0, 'closing the servers ends every watch');
  except
    on E: Exception do Check(False, E.ClassName + ' ' + E.Message);
  end;
  WriteLn(Passed, ' passed, ', Failed, ' failed');
  if Failed > 0 then Halt(1);
end.
