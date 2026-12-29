{
    This file is part of Lapis++ (a fork of Embarcadero Dev-C++).

    Lapis++ is free software; you can redistribute it and/or modify
    it under the terms of the GNU General Public License as published by
    the Free Software Foundation; either version 2 of the License, or
    (at your option) any later version.

    Lapis++ is distributed in the hope that it will be useful,
    but WITHOUT ANY WARRANTY; without even the implied warranty of
    MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
    GNU General Public License for more details.
}

// C-family file types, executable discovery, command line and compile database.
unit ClangdSupport;
{$IFDEF FPC}{$mode delphi}{$H+}{$ENDIF}

interface

uses SysUtils, Classes, LspClient, LspSession,
  {$IFDEF FPC}fpjson, FpcJsonAccess, Generics.Collections, CompilerProfile, LspFileWatch;
  {$ELSE}System.JSON;{$ENDIF}

type
  // Existing editor and Delphi call sites retain their source-level names.
  TClangdDiagnostic = TLspDiagnostic;
  TClangdDiagnostics = TLspDiagnostics;
  TClangdState = TLspState;
  TClangdLocationProc = TLspLocationProc;
  TClangdCompletionItem = TLspCompletionItem;
  TClangdCompletionItems = TLspCompletionItems;
  TClangdCompletionProc = TLspCompletionProc;
  TClangdLocation = TLspLocation;
  TClangdLocations = TLspLocations;
  TClangdLocationsProc = TLspLocationsProc;
  TClangdTextEdit = TLspTextEdit;
  TClangdFileEdits = TLspFileEdits;
  TClangdWorkspaceEdit = TLspWorkspaceEdit;
  TClangdRenameProc = TLspRenameProc;
  TClangdSignaturesProc = TLspSignaturesProc;
  {$IFDEF FPC}TBufferReader = LspSession.TBufferReader;{$ENDIF}

  {$IFDEF FPC}
  // What clangd says about its background index. ixUnknown: nothing yet.
  TIndexState = (ixOff, ixUnknown, ixBuilding, ixReady);
  {$ENDIF}

  TClangd = class(TLspSession)
  private
    {$IFDEF FPC}FLaunched: Boolean; FLaunchedIndex: String;
    FLimited: Boolean; // the running clangd has the reference limit
    FMajor: Integer; // its version, 0 if unknown
    FIndex: TIndexState;
    FIndexed: String; // files so far, such as 3/13
    FNoReferenceLimit, FTriedWithout: Boolean; // the option is unknown to an old clangd
    function OwnDatabase: Boolean;
    function LimitText(Count, Here: Integer; Changed: Boolean): String;{$ENDIF}
    function QueryDriverArg: String;
  protected
    function FindServer: String; override;
    function Arguments: String; override;
    procedure PrepareOpen(const FileName: String); override;
    {$IFDEF FPC}
    function OtherArguments: Boolean; override;
    function RestartHint: String; override;
    function WantsProgress: Boolean; override;
    class function WatchedFiles: TLspFileFilter; override;
    function PlacesOld(const FileName: String): Boolean; override;
    procedure TellChanges(const Changes: TLspFileChanges; var News: TLspNews; const Facts: IInterface); override;
    procedure Progress(const Token: String; Value: TJSONValue); override;
    procedure ServerVersion(const Version: String); override;
    {$ENDIF}
  public
    {$IFDEF FPC}
    Profile: TdevCompilerSet;
    ProjectDir, DriverPaths: String;
    IgnoreCMake: Boolean;
    // Opt-in (Options > Tools): clangd indexes compile_commands.json in the background
    // and persists it under .cache/clangd. Off by default to keep sessions light.
    BackgroundIndex: Boolean;
    // With the index on: the Lapis CMake build of this root for Profile
    // (<root>\build\lapis-<profile>) when it has compile_commands.json and the root has no
    // database of its own; '' otherwise.
    function IndexDatabase: String;
    // True once launched with another index database than IndexDatabase gives now
    // (profile changed, build configured or removed): the session must restart.
    function IndexMoved: Boolean;
    // Of the running clangd. OnChange follows when it starts or ends to index.
    property IndexState: TIndexState read FIndex;
    property IndexProgress: String read FIndexed;
    function ReferencesNote(Count: Integer): String; override;
    function LimitNote(const FileName: String; Count, Here: Integer): String; override;
    function ReferencesScope: String; override;
    function AnswerScope(const Method: String): String; override;
    {$ENDIF}
    class function ServerName: String; override;
    class function LanguageId(const FileName: String): String; override;
  end;

const
  csIdle = LspSession.csIdle;
  csStarting = LspSession.csStarting;
  csNotFound = LspSession.csNotFound;
  csReady = LspSession.csReady;
  csStopped = LspSession.csStopped;

{$IFDEF FPC}
  // Uses clangd looks for in its index per search; its own default is 1000.
  ClangdReferenceLimit = 2000;
  // As --limit-results in Arguments. Before 13.0.1 it applies to references too.
  ClangdResultLimit = 300;
  ClangdOwnLimit = 1000; // of clangd 14 and later without --limit-references
{$ENDIF}

// The IDE-wide instance (nil when clangd support is switched off)
function Clangd: TClangd;
procedure CreateClangd;
procedure DestroyClangd;
// The clangd.exe to use: Configured if it exists, else the current compiler set's, any compiler
// set's, then PATH; '' if none
function LocateClangd(const Configured: String): String;

implementation

uses
  Windows, StrUtils, CMakeSupport
  {$IFNDEF FPC}, System.Generics.Defaults, devCFG, Compiler, main, Editor, project, utils{$ENDIF};

var
  Instance: TClangd = nil;

function Clangd: TClangd;
begin
  Result := Instance;
end;

procedure CreateClangd;
begin
  if not Assigned(Instance) {$IFNDEF FPC}and devData.UseClangd{$ENDIF} then
    Instance := TClangd.Create;
end;

procedure DestroyClangd;
begin
  if Assigned(Instance) then
    Instance.Shutdown;
  FreeAndNil(Instance);
end;

class function TClangd.ServerName: String;
begin
  Result := 'clangd';
end;

class function TClangd.LanguageId(const FileName: String): String;
begin
  Result := '';
  {$IFDEF FPC}
  if not MatchText(ExtractFileExt(FileName), ['.c','.cpp','.h','.hpp','.cxx','.cc','.hxx']) then Exit;
  {$ELSE}
  if (FileName = '') or not (GetFileTyp(FileName) in [utcSrc, utcppSrc, utcHead, utcppHead]) then Exit;
  {$ENDIF}
  if SameText(ExtractFileExt(FileName), '.c') then Result := 'c' else Result := 'cpp';
end;

function TClangd.Arguments: String;
begin
  Result := '--background-index=false';
  {$IFDEF FPC}
  // The index covers a database clangd finds itself (compile_commands.json in the root or its
  // build\ child) and is kept in .cache\clangd beside it. A Lapis CMake build
  // (<root>\build\lapis-<profile>) is passed as --compile-commands-dir: verified on clangd 23.1.7,
  // that in-root build folder is indexed, unopened files included, with the cache in
  // build\lapis-<profile>\.cache\clangd. (A --compile-commands-dir outside the root indexed only
  // the open files.)
  if BackgroundIndex then Result := '--background-index --background-index-priority=low';
  FLaunched := True;
  FLaunchedIndex := IndexDatabase;
  if FLaunchedIndex <> '' then
    Result := Result + ' "--compile-commands-dir=' + FLaunchedIndex + '"';
  FLimited := not FNoReferenceLimit;
  FMajor := 0;
  FIndexed := '';
  if BackgroundIndex then FIndex := ixUnknown else FIndex := ixOff;
  if FLimited then Result := Result + ' --limit-references=' + IntToStr(ClangdReferenceLimit);
  {$ENDIF}
  Result := Result + ' --header-insertion=never --pch-storage=memory --log=error --limit-results=300 ' +
    QueryDriverArg;
end;

{$IFDEF FPC}
// An unknown option ends clangd at once, so try without it. If that fails too, the
// usual restarts follow and take turns, because either start can fail by accident.
function TClangd.OtherArguments: Boolean;
begin
  Result := not FTriedWithout;
  FTriedWithout := True;
  FNoReferenceLimit := not FNoReferenceLimit;
end;

// The option was not the reason if a clangd that knows it runs without it: another
// failure came first. The next start may use it again.
procedure TClangd.ServerVersion(const Version: String);
const Mark = 'clangd version ';
var At, Stop: Integer;
begin
  At := Pos(Mark, Version);
  if At = 0 then Exit;
  Inc(At, Length(Mark));
  Stop := At;
  while (Stop <= Length(Version)) and (Version[Stop] in ['0'..'9']) do Inc(Stop);
  FMajor := StrToIntDef(Copy(Version, At, Stop - At), 0);
  if FMajor >= 14 then FNoReferenceLimit := False;
end;

function HeaderName(const Name: String): Boolean;
begin
  Result := MatchText(ExtractFileExt(Name), ['.h','.hh','.hpp','.hxx','.h++','.inc','.inl','.ipp','.tpp','.tcc','.txx','.def']);
end;

function CppFile(const Name: String): Boolean;
begin
  Result := HeaderName(Name) or MatchText(ExtractFileExt(Name), ['.c','.cc','.cpp','.cxx','.c++']);
end;

// A source can include a file of any name. Left out is what builds and editors write.
function MayInclude(const Name: String): Boolean;
begin
  Result := CppFile(Name) or not MatchText(ExtractFileExt(Name), ['.o', '.obj', '.a', '.lib', '.dll', '.exe', '.so', '.pdb',
    '.ilk', '.exp', '.res', '.rc', '.d', '.dep', '.depend', '.log', '.tmp', '.bak', '.pch', '.gch', '.pcm', '.idx', '.dev',
    '.layout', '.win', '.py', '.pyc', '.md', '.png', '.jpg', '.ico', '.zip']);
end;

class function TClangd.WatchedFiles: TLspFileFilter;
begin
  Result := MayInclude;
end;

// Of a closed source file clangd keeps what it had when the file was open. Headers are read
// again with the files that include them.
function TClangd.PlacesOld(const FileName: String): Boolean;
begin
  Result := CppFile(FileName) and not HeaderName(FileName) and ClosedChanged(FileName);
end;

// clangd ignores workspace/didChangeWatchedFiles. It looks at the headers of all open
// files again when one document was saved, and does nothing if they are the same.
// A closed source file changes no open one, so it is not worth that.
procedure TClangd.TellChanges(const Changes: TLspFileChanges; var News: TLspNews; const Facts: IInterface);
var C: TLspFileChange; Needed: Boolean;
begin
  Needed := News <> [];
  News := [];
  for C in Changes do Needed := Needed or HeaderName(C.Path) or not CppFile(C.Path);
  if Needed then RefreshDocuments;
end;

function TClangd.WantsProgress: Boolean;
begin
  Result := BackgroundIndex;
end;

procedure TClangd.Progress(const Token: String; Value: TJSONValue);
var Kind: String; Was: TIndexState;
begin
  if Token <> 'backgroundIndexProgress' then Exit;
  Was := FIndex;
  Kind := Value.GetValue<String>('kind', '');
  if Kind = 'end' then begin
    FIndex := ixReady;
    FIndexed := '';
    Learned;
  end else if (Kind = 'begin') or (Kind = 'report') then begin
    FIndex := ixBuilding;
    FIndexed := Value.GetValue<String>('message', '');
  end;
  if (FIndex <> Was) and Assigned(OnChange) then OnChange(Self);
end;

// clangd does not say when it stops at the limit. It also counts the uses that its
// index has for the asked file, and then replaces them by what it finds in the text
// itself. So a list is cut if its length plus the uses in that file reach the limit.
// The index keeps the uses that the file had when clangd started, so once it was
// changed any number of them can be gone from the text. Half the limit is allowed
// for them: more uses of one name are hardly deleted from one file.
function TClangd.ReferencesNote(Count: Integer): String;
begin
  Result := LimitText(Count, ReferencesHere, AskedFileChanged);
end;

function TClangd.LimitNote(const FileName: String; Count, Here: Integer): String;
begin
  Result := LimitText(Count, Here, Touched(FileName));
end;

function TClangd.LimitText(Count, Here: Integer; Changed: Boolean): String;
var Limit, Margin: Integer; Known: Boolean;
begin
  Result := '';
  Known := True;
  if FLimited then Limit := ClangdReferenceLimit
  else if FMajor >= 14 then Limit := ClangdOwnLimit
  else begin
    // The lower of the two that it may have.
    Limit := ClangdResultLimit;
    Known := False;
  end;
  if Changed then Margin := Limit div 2 else Margin := Limit div 20;
  if Count + Here + Margin < Limit then Exit;
  if not Known then
    Result := Format('This list may be incomplete: %d uses shown. This clangd stops at a limit that it does not tell, so other uses may be missing.', [Count])
  else
    Result := Format('This list may be incomplete: %d uses shown. clangd stops at its limit of %d, so other uses may be missing.',
      [Count, Limit]);
end;

// Without an index clangd knows only the open files and the headers they include.
function TClangd.ReferencesScope: String;
begin
  Result := AnswerScope('textDocument/references');
  if (Result = '') and LearnedSince then
    Result := 'The project index was still being built when this search began. Search again to see all uses.';
end;

function TClangd.AnswerScope(const Method: String): String;
begin
  Result := '';
  // Older ones offer it, but always answer with an empty list.
  if (Method = 'callHierarchy/outgoingCalls') and (FMajor < 20) then Result := 'This clangd may not report what a function calls.';
  if (Method <> 'textDocument/references') and (Method <> 'callHierarchy/incomingCalls') then Exit;
  if not BackgroundIndex then Result := 'Only open files and their headers were searched: the project index is off.'
  else if not OwnDatabase and (FLaunchedIndex = '') then
    Result := 'Only open files and their headers were searched: there is no compilation database to index.'
  else if FIndex = ixBuilding then begin
    Result := 'The project index is still being built';
    if FIndexed <> '' then Result := Result + ' (' + FIndexed + ' files)';
    Result := Result + ', so uses in other files may be missing.';
  end else if FIndex = ixUnknown then
    Result := 'clangd has not said whether its project index is complete, so uses in other files may be missing.';
end;

function TClangd.RestartHint: String;
begin
  Result := 'To restart it, turn "Use clangd" off and on again in Tools > Editor Options.';
end;

function TClangd.OwnDatabase: Boolean;
var Root: String;
begin
  Root := IncludeTrailingPathDelimiter(WorkspaceRoot);
  Result := (WorkspaceRoot <> '') and (FileExists(Root + 'compile_commands.json') or
    FileExists(Root + 'build\compile_commands.json'));
end;

function TClangd.IndexDatabase: String;
begin
  Result := '';
  if not BackgroundIndex or IgnoreCMake or (WorkspaceRoot = '') or OwnDatabase or
     not FileExists(IncludeTrailingPathDelimiter(WorkspaceRoot) + 'CMakeLists.txt') then Exit;
  Result := CMakeBuildDir(WorkspaceRoot, Profile);
  if not FileExists(IncludeTrailingPathDelimiter(Result) + 'compile_commands.json') then Result := '';
end;

function TClangd.IndexMoved: Boolean;
begin
  Result := FLaunched and not SameFileName(FLaunchedIndex, IndexDatabase);
end;

function LocateClangd(const Configured: String): String;
begin
  if FileExists(Configured) then Result := Configured else Result := '';
end;

function TClangd.FindServer: String;
begin
  {$IFDEF FPC}Result := ServerPath;{$ELSE}Result := LocateClangd(ServerPath);{$ENDIF}
end;

function TClangd.QueryDriverArg: String;
begin
  Result := '';
  if DriverPaths <> '' then Result := '"--query-driver=' + DriverPaths + '"';
end;
{$ELSE}
function LocateClangd(const Configured: String): String;
var
  I: integer;
  S: TdevCompilerSet;
  Buf: array[0..MAX_PATH] of Char;
  FilePart: PChar;

  function InSet(ASet: TdevCompilerSet): String;
  var
    J: integer;
  begin
    Result := '';
    if not Assigned(ASet) then
      Exit;
    for J := 0 to ASet.BinDir.Count - 1 do
      if FileExists(IncludeTrailingPathDelimiter(ASet.BinDir[J]) + 'clangd.exe') then
        Exit(IncludeTrailingPathDelimiter(ASet.BinDir[J]) + 'clangd.exe');
  end;

begin
  // 1. configured path, 2. current compiler set, 3. any compiler set, 4. PATH
  if (Configured <> '') and FileExists(Configured) then
    Exit(Configured);
  Result := InSet(devCompilerSets.CompilationSet);
  if Result <> '' then
    Exit;
  for I := 0 to devCompilerSets.Count - 1 do begin
    S := devCompilerSets[I];
    Result := InSet(S);
    if Result <> '' then
      Exit;
  end;
  if SearchPath(nil, 'clangd.exe', nil, MAX_PATH, Buf, FilePart) > 0 then
    Exit(Buf);
  Result := '';
end;

function TClangd.FindServer: String;
begin
  Result := LocateClangd(devData.ClangdPath);
end;

function TClangd.QueryDriverArg: String;
var
  I, J: integer;
  Globs: TStringList;
begin
  // clangd may run these compilers to learn their system include folders
  Globs := TStringList.Create;
  try
    Globs.Duplicates := dupIgnore;
    Globs.Sorted := True;
    for I := 0 to devCompilerSets.Count - 1 do
      for J := 0 to devCompilerSets[I].BinDir.Count - 1 do
        Globs.Add(StringReplace(IncludeTrailingPathDelimiter(devCompilerSets[I].BinDir[J]), '\', '/', [rfReplaceAll]) + '*');
    Globs.Delimiter := ',';
    Globs.StrictDelimiter := True;
    if Globs.Count > 0 then
      Result := '"--query-driver=' + Globs.DelimitedText + '"'
    else
      Result := '';
  finally
    Globs.Free;
  end;
end;

{$ENDIF}

procedure TClangd.PrepareOpen(const FileName: String);
var
  Dir, Root, A: String;
  Args: TArray<String>;
  Cmd: TJSONArray;
  Entry, Changes, Settings: TJSONObject;
  {$IFNDEF FPC}Proj: TProject; E: TEditor;{$ENDIF}
begin
  {$IFDEF FPC}
  // With the background index on, the database clangd indexes must stay in charge:
  // a pushed command answers for the file, so clangd would never load (and index) it.
  if BackgroundIndex and (OwnDatabase or (FLaunchedIndex <> '')) then Exit;
  if IgnoreCMake then Root := '' else Root := FindCMakeRoot(FileName);
  Args := nil;
  if ProjectDir <> '' then CMakeCompileCommandFor(ProjectDir, FileName, Dir, Args);
  if (Length(Args) = 0) and (Root <> '') then
    CMakeCompileCommandFor(CMakeBuildDir(Root, Profile), FileName, Dir, Args);
  if (Length(Args) = 0) and Assigned(Profile) then begin
    Dir := ExtractFileDir(FileName);
    if ExtractFileExt(FileName) = '.c' then Args := [Profile.CC, '-c', FileName]
    else Args := [Profile.CXX, '-c', FileName];
  end;
  {$ELSE}
  E := MainForm.EditorList.FileIsOpen(FileName);
  if not Assigned(E) then
    Exit;

  // The compile command the IDE would use for this file
  Proj := nil;
  if E.InProject then
    Proj := MainForm.Project;
  Args := nil;
  Dir := '';
  // A CMake project (once configured): the command CMake itself uses for this file
  if not Assigned(Proj) and devData.UseCMake then begin
    Root := FindCMakeRoot(FileName);
    if Root <> '' then
      CMakeCompileCommandFor(CMakeBuildDir(Root, devCompilerSets.CompilationSet), FileName, Dir, Args);
  end;
  if Length(Args) = 0 then begin
    Args := TCompiler.CompileArgumentsFor(FileName, devCompilerSets.CompilationSet, Proj);
    Dir := ExtractFileDir(FileName);
    if Assigned(Proj) then
      Dir := ExcludeTrailingPathDelimiter(Proj.Directory);
  end;
  {$ENDIF}
  if Length(Args) > 0 then begin
    Cmd := TJSONArray.Create;
    for A in Args do
      Cmd.Add(A);
    Entry := TJSONObject.Create;
    Entry.AddPair('workingDirectory', Dir);
    Entry.AddPair('compilationCommand', Cmd);
    Changes := TJSONObject.Create;
    Changes.AddPair(FileName, Entry);
    Settings := TJSONObject.Create;
    Settings.AddPair('compilationDatabaseChanges', Changes);
    Client.Notify('workspace/didChangeConfiguration', TJSONObject.Create.AddPair('settings', Settings));
  end;
end;

end.
