// SPDX-License-Identifier: GPL-2.0-or-later
// Files that other programs change: what the watch reports, and what the real
// servers make of it. Shows no window. Usually run by test-file-watch.ps1.
//   FileWatchTests <work folder> [parts, such as watch,clangd]
// LAPIS_ISO_NODE, LAPIS_ISO_PYRIGHT and LAPIS_ISO_CLANGD name the servers, and
// LAPIS_LSP_LOG must name a log file: the messages sent are counted there.
program FileWatchTests;

{$mode delphi}{$H+}{$codepage utf8}

uses Interfaces, Windows, JwaTlHelp32, SysUtils, StrUtils, Classes, Generics.Collections, Forms, FpcFiles, LspClient, LspDocuments, LspSession, LspLifecycle,
  LspManager, LspFileWatch, ClangdSupport, PyrightSupport, SpiderBroker, fpjson;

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
begin
  ForceDirectories(ExtractFileDir(Path));
  TFile.WriteAllText(Path, Value);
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

procedure Empty(const Folder: String);
var Find: TSearchRec;
begin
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

// What the watch reports within Limit ms, such as "a.py+ b.py~ c.py-! sub/-", or MANY.
function Reported(Limit: Integer = 5000): String;
const Sign: array[TLspFileEvent] of Char = ('+', '~', '-');
var Changes: TLspFileChanges; C: TLspFileChange; Many: Boolean; T: QWord; L: TStringList;
begin
  Result := '';
  T := GetTickCount64 + Limit;
  while not Watch.Take(Changes, Many) do begin
    if GetTickCount64 > T then Exit;
    Sleep(5);
  end;
  if Many then Exit('MANY ' + IntToStr(Length(Changes)));
  L := TStringList.Create;
  try
    for C in Changes do L.Add(StringReplace(Copy(C.Path, Length(Work) + 2, 999), '\', '/', [rfReplaceAll]) + Copy('/', 1, Ord(C.Folder)) + Sign[C.Event] + Copy('!', 1, Ord(C.Brief)));
    L.Sort;
    Result := StringReplace(Trim(L.Text), LineEnding, ' ', [rfReplaceAll]);
  finally L.Free end;
end;

procedure Expect(const Wanted, What: String);
var Got: String;
begin
  if Wanted = '' then Got := Reported(4 * LspWatchQuiet) else Got := Reported;
  Check(Got = Wanted, What + ' [' + Got + ']');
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
  Expect('pack/+', 'a folder moved in');
  Move(Work + '\pack', Outside + '\pack');
  Expect('pack/-', 'and out');
  if not Plain then begin
    Move(Outside + '\lib-1.2', Work + '\lib-1.2');
    Expect('lib-1.2/+', 'a folder with a dot in its name moved in');
    Move(Work + '\lib-1.2', Work + '\lib-1.3');
    Expect('lib-1.2/- lib-1.3/+', 'renamed');
    Move(Work + '\lib-1.3', Outside + '\lib-1.2');
    Expect('lib-1.3/-', 'and out');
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
  Expect('sub/+ sub/a.py+', 'a new folder with a file');
  SysUtils.DeleteFile(Work + '\sub\a.py');
  RemoveDir(Work + '\sub');
  Expect('sub/- sub/a.py-', 'and both deleted');
  Watch.Stop;
  LspWatchPlain := False;
end;

procedure TestWatch;
var I, Reports: Integer; T, Start, Longest: QWord; Changes: TLspFileChanges; Many: Boolean; First: Int64; Late: String;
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
  Expect('', 'a folder that came and went is not');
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
  Expect('pack/+', 'a folder moved in with files');
  Move(Work + '\pack', Outside + '\pack');
  Expect('pack/-', 'a folder moved out');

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
    if Watch.Take(Changes, Many) then begin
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
      Watch.Take(Changes, Many);
      if GetTickCount64 - T > Longest then Longest := GetTickCount64 - T;
      if Many then Break;
    end;
  end;
  if not Many then Late := Reported(8000) else Late := 'MANY 0';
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
  SysUtils.DeleteFile(Work + '\a.py');
  RemoveDir(Work);
  Expect('a.py-', 'if it goes, so do its files');
  Check(not Watch.Unsettled, 'and nothing stays on its way');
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
    Pump(H, 4000);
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

function Chosen(const Part: String): Boolean;
begin
  Result := (ParamStr(2) = '') or AnsiMatchText(Part, ParamStr(2).Split([',']));
end;

var T: QWord;
begin
  Application.Initialize;
  Work := ExpandFileName(ParamStr(1)) + '\project';
  Outside := ExpandFileName(ParamStr(1)) + '\outside';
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
    if Chosen('clangd') then TestClangd;
    SysUtils.DeleteFile(LogName);
    Foreign := 0;
    if Chosen('pyright') then TestPyright;
    if Chosen('graph') then TestGraph;
    T := GetTickCount64 + 3000;
    while (ActiveLspWatches > 0) and (GetTickCount64 < T) do Sleep(5);
    Check(ActiveLspWatches = 0, 'closing the servers ends every watch');
  except
    on E: Exception do Check(False, E.ClassName + ' ' + E.Message);
  end;
  WriteLn(Passed, ' passed, ', Failed, ' failed');
  if Failed > 0 then Halt(1);
end.
