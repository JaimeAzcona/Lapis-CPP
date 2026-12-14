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

{ clangd integration: keeps clangd informed about the C/C++ files open in the editor and collects
  the diagnostics it publishes. One clangd process serves the whole IDE; it is started when the
  first C/C++ file is opened. Every file gets the compile command the IDE itself would use (same
  compiler set, options and include folders), sent as a clangd "compilationDatabaseChanges"
  setting, so no file is written for it. The background index is off, so clangd writes nothing
  into project folders.

  All methods run on the UI thread. }

unit ClangdSupport;
{$IFDEF FPC}{$mode delphi}{$H+}{$ENDIF}

interface

uses
  SysUtils, Classes, ExtCtrls, LspClient,
  {$IFDEF FPC}fpjson, FpcJsonAccess, Generics.Collections, Generics.Defaults, CompilerProfile;
  {$ELSE}System.JSON, System.Generics.Collections;{$ENDIF}

type
  TClangdDiagnostic = record
    // SynEdit buffer coordinates (1-based line and character)
    StartLine, StartChar, EndLine, EndChar: integer;
    Severity: integer; // 1 error, 2 warning, 3 information, 4 hint (LSP DiagnosticSeverity)
    Message: String;
  end;
  TClangdDiagnostics = TArray<TClangdDiagnostic>;

  TClangdState = (csIdle, csNotFound, csStarting, csReady, csStopped);

  // A location from clangd (1-based line and character); FileName '' if clangd found none
  TClangdLocationProc = {$IFNDEF FPC}reference to {$ENDIF}procedure(const FileName: String; Line, Char: integer){$IFDEF FPC} of object{$ENDIF};

  // One completion proposal from clangd
  TClangdCompletionItem = record
    Name: String; // identifier to insert, e.g. "area"
    Signature: String; // what follows the name in clangd's label, e.g. "() const"; '' if none
    Detail: String; // type or return type, e.g. "int"
    Kind: integer; // LSP CompletionItemKind
    SortText: String;
  end;
  TClangdCompletionItems = TArray<TClangdCompletionItem>;
  // Incomplete: clangd sent only its best matches (it may send others once more text is typed)
  TClangdCompletionProc = {$IFNDEF FPC}reference to {$ENDIF}procedure(const Items: TClangdCompletionItems; Incomplete: boolean){$IFDEF FPC} of object{$ENDIF};

  // A range in a file (1-based lines and characters, like SynEdit's buffer coordinates)
  TClangdLocation = record
    FileName: String;
    Line, Char, EndLine, EndChar: integer;
  end;
  TClangdLocations = TArray<TClangdLocation>;
  TClangdLocationsProc = {$IFNDEF FPC}reference to {$ENDIF}procedure(const Locations: TClangdLocations; const Error: String){$IFDEF FPC} of object{$ENDIF};

  TClangdTextEdit = record
    StartLine, StartChar, EndLine, EndChar: integer; // 1-based
    NewText: String;
  end;
  TClangdFileEdits = record
    FileName: String;
    Edits: TArray<TClangdTextEdit>;
  end;
  TClangdWorkspaceEdit = TArray<TClangdFileEdits>;
  TClangdRenameProc = {$IFNDEF FPC}reference to {$ENDIF}procedure(const Changes: TClangdWorkspaceEdit; const Error: String){$IFDEF FPC} of object{$ENDIF};

  // The signatures of the function being called, e.g. "max(int a, int b) -> int" (overloads too)
  TClangdSignaturesProc = {$IFNDEF FPC}reference to {$ENDIF}procedure(const Labels: TArray<String>){$IFDEF FPC} of object{$ENDIF};

  {$IFDEF FPC}
  // The LCL document adapter supplies snapshots on the main thread.
  TBufferReader = function(const FileName: String; out Text: String): Boolean of object;
  {$ENDIF}

  TClangd = class
  private
    fClient: TLspClient;
    fState: TClangdState;
    fExe: String;
    fRestarts: integer;
    fPaths: TDictionary<String, String>; // key -> file name, for every open C/C++ document
    fVersions: TDictionary<String, integer>; // key -> version sent (documents opened in clangd)
    fDiags: TDictionary<String, TClangdDiagnostics>;
    fDirty: TList<String>;
    fTimer: TTimer;
    fOnChange: TNotifyEvent;
    class function Key(const FileName: String): String; static;
    class function IsCSource(const FileName: String): boolean; static;
    function FindClangd: String;
    function QueryDriverArg: String;
    procedure EnsureStarted;
    procedure Initialized;
    procedure SendOpen(const K: String);
    procedure SendChange(const K: String);
    procedure FlushChanges(Sender: TObject);
    procedure HandleNotification(const Method: String; Params: TJSONValue);
    procedure HandleExit(Sender: TObject);
    procedure Changed(const FileName: String);
    function PositionParams(const FileName: String; Line, Char: integer): TJSONObject;
  public
    {$IFDEF FPC}
    ReadBuffer: TBufferReader;
    Profile: TdevCompilerSet;
    ProjectDir: String;
    IgnoreCMake: Boolean;
    ServerPath, DriverPaths: String;
    procedure Cancel(RequestId: Integer);
    procedure InitializeReply(Value: TJSONValue; const Error: String);
    {$ENDIF}
    constructor Create;
    destructor Destroy; override;
    procedure DocumentOpened(const FileName: String);
    procedure DocumentChanged(const FileName: String);
    procedure DocumentSaved(const FileName: String);
    procedure DocumentClosed(const FileName: String);
    // Re-sends the compile command of every open document (compiler set or options changed)
    procedure SettingsChanged;
    procedure Shutdown;
    function Diagnostics(const FileName: String): TClangdDiagnostics;
    // Asks clangd where the symbol at Line/Char (1-based buffer coordinates) of an open file is
    // defined (or, with Declaration, declared). False if clangd cannot answer for this file now;
    // otherwise OnResult is called later, on the UI thread.
    function FindDefinition(const FileName: String; Line, Char: integer; Declaration: boolean;
      const OnResult: TClangdLocationProc): boolean;
    // Asks clangd for completions at Line/Char (1-based buffer coordinates, the caret) of an open
    // file. False if clangd cannot answer for this file now; otherwise OnResult is called later, on
    // the UI thread, with the items in clangd's order of relevance (possibly none).
    function Complete(const FileName: String; Line, Char: integer; const OnResult: TClangdCompletionProc
      {$IFDEF FPC}; RequestId: System.PInteger = nil{$ENDIF}): boolean;
    // Signature help at Line/Char (just after the opening parenthesis of a call). False if clangd
    // cannot answer for this file now; otherwise OnResult is called later (no labels: none known).
    function SignatureHelp(const FileName: String; Line, Char: integer; const OnResult: TClangdSignaturesProc
      {$IFDEF FPC}; RequestId: System.PInteger = nil{$ENDIF}): boolean;
    // Every use of the symbol at Line/Char, its declaration included. clangd knows the files that
    // are open and the headers they include (there is no background index).
    function References(const FileName: String; Line, Char: integer; const OnResult: TClangdLocationsProc): boolean;
    // The edits that rename the symbol at Line/Char to NewName; nothing is changed here
    function Rename(const FileName: String; Line, Char: integer; const NewName: String;
      const OnResult: TClangdRenameProc): boolean;
    // Short text for the status bar, e.g. "clangd: 1 error, 2 warnings"; '' when not applicable
    function StatusText(const FileName: String): String;
    property State: TClangdState read fState;
    property ExePath: String read fExe;
    // Fired when diagnostics or the state change (FileName '' for all files)
    property OnChange: TNotifyEvent read fOnChange write fOnChange;
  end;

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

{$IFDEF FPC}
type
  TJSONBool = TJSONBoolean;
  TJSONNumber = TJSONIntegerNumber;
  TClangdReply = class
    Location: TClangdLocationProc;
    Completion: TClangdCompletionProc;
    Signatures: TClangdSignaturesProc;
    Locations: TClangdLocationsProc;
    Rename: TClangdRenameProc;
    procedure DefinitionResult(Res: TJSONValue; const Error: String);
    procedure CompletionResult(Res: TJSONValue; const Error: String);
    procedure SignatureResult(Res: TJSONValue; const Error: String);
    procedure ReferencesResult(Res: TJSONValue; const Error: String);
    procedure RenameResult(Res: TJSONValue; const Error: String);
  end;
{$ENDIF}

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

{ TClangd }

constructor TClangd.Create;
begin
  inherited Create;
  fPaths := TDictionary<String, String>.Create;
  fVersions := TDictionary<String, integer>.Create;
  fDiags := TDictionary<String, TClangdDiagnostics>.Create;
  fDirty := TList<String>.Create;
  fTimer := TTimer.Create(nil);
  fTimer.Enabled := False;
  fTimer.Interval := 400; // debounce typing
  fTimer.OnTimer := FlushChanges;
  fState := csIdle;
end;

destructor TClangd.Destroy;
begin
  Shutdown;
  FreeAndNil(fTimer);
  FreeAndNil(fDirty);
  FreeAndNil(fDiags);
  FreeAndNil(fVersions);
  FreeAndNil(fPaths);
  inherited;
end;

class function TClangd.Key(const FileName: String): String;
begin
  Result := AnsiLowerCase(ExpandFileName(FileName));
end;

class function TClangd.IsCSource(const FileName: String): boolean;
begin
  {$IFDEF FPC}
  Result := MatchText(ExtractFileExt(FileName), ['.c','.cpp','.h','.hpp','.cxx','.cc','.hxx']);
  {$ELSE}
  Result := (FileName <> '') and (GetFileTyp(FileName) in [utcSrc, utcppSrc, utcHead, utcppHead]);
  {$ENDIF}
end;

{$IFDEF FPC}
function LocateClangd(const Configured: String): String;
begin
  if FileExists(Configured) then Result := Configured else Result := '';
end;

function TClangd.FindClangd: String;
begin
  Result := LocateClangd(ServerPath);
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

function TClangd.FindClangd: String;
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

procedure TClangd.EnsureStarted;
var
  Err: String;
  Params, Caps, TextDoc: TJSONObject;
begin
  if fState in [csStarting, csReady] then
    Exit;
  if (fState = csStopped) and (fRestarts >= 3) then
    Exit; // it keeps failing: do not loop
  if fState = csStopped then
    Inc(fRestarts);

  fExe := FindClangd;
  if fExe = '' then begin
    fState := csNotFound;
    Changed('');
    Exit;
  end;

  if not Assigned(fClient) then begin
    fClient := TLspClient.Create;
    fClient.OnNotification := HandleNotification;
    fClient.OnExit := HandleExit;
  end;
  if not fClient.Start(fExe, '--background-index=false --header-insertion=never --pch-storage=memory --log=error --limit-results=300 ' +
    QueryDriverArg, ExtractFilePath(fExe), Err) then begin
    fState := csStopped;
    Changed('');
    Exit;
  end;
  fState := csStarting;
  fVersions.Clear;

  TextDoc := TJSONObject.Create;
  TextDoc.AddPair('synchronization', TJSONObject.Create.AddPair('didSave', TJSONBool.Create(True)));
  TextDoc.AddPair('publishDiagnostics', TJSONObject.Create);
  // Plain text only: the IDE inserts the name and adds "()" itself
  TextDoc.AddPair('completion', TJSONObject.Create.AddPair('completionItem',
    TJSONObject.Create.AddPair('snippetSupport', TJSONBool.Create(False))));
  TextDoc.AddPair('signatureHelp', TJSONObject.Create);
  TextDoc.AddPair('references', TJSONObject.Create);
  TextDoc.AddPair('rename', TJSONObject.Create);
  Caps := TJSONObject.Create;
  Caps.AddPair('textDocument', TextDoc);
  Params := TJSONObject.Create;
  Params.AddPair('processId', TJSONNumber.Create(GetCurrentProcessId));
  Params.AddPair('clientInfo', TJSONObject.Create.AddPair('name', 'Lapis++'));
  Params.AddPair('rootUri', TJSONNull.Create);
  Params.AddPair('capabilities', Caps);
  {$IFDEF FPC}
  fClient.Request('initialize', Params, InitializeReply);
  Changed('');
end;

procedure TClangd.Cancel(RequestId: Integer);
begin
  if Assigned(fClient) then fClient.Cancel(RequestId);
end;

procedure TClangd.InitializeReply(Value: TJSONValue; const Error: String);
  {$ELSE}
  fClient.Request('initialize', Params,
    procedure(Result: TJSONValue; const Error: String)
  {$ENDIF}
    begin
      if Error <> '' then begin
        fState := csStopped;
        Changed('');
      end else
        Initialized;
    {$IFNDEF FPC}end);{$ENDIF}
  Changed('');
end;

procedure TClangd.Initialized;
var
  K: String;
begin
  fClient.Notify('initialized', TJSONObject.Create);
  fState := csReady;
  // Open everything that was opened while clangd was starting
  for K in fPaths.Keys do
    SendOpen(K);
  Changed('');
end;

procedure TClangd.SendOpen(const K: String);
var
  FileName, LangId, Dir: String;
  {$IFDEF FPC}Buffer: String;{$ELSE}E: TEditor;{$ENDIF}
  Args: TArray<String>;
  Cmd: TJSONArray;
  A: String;
  Entry, Changes, Settings, Doc: TJSONObject;
  {$IFNDEF FPC}Proj: TProject;{$ENDIF}
  Root: String;
begin
  if (fState <> csReady) or not fPaths.TryGetValue(K, FileName) then
    Exit;
  {$IFDEF FPC}
  if not ReadBuffer(FileName, Buffer) then Exit;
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
    fClient.Notify('workspace/didChangeConfiguration', TJSONObject.Create.AddPair('settings', Settings));
  end;

  if MatchText(ExtractFileExt(FileName), ['.c']) then
    LangId := 'c'
  else
    LangId := 'cpp';
  Doc := TJSONObject.Create;
  Doc.AddPair('uri', PathToUri(FileName));
  Doc.AddPair('languageId', LangId);
  Doc.AddPair('version', TJSONNumber.Create(1));
  Doc.AddPair('text', {$IFDEF FPC}Buffer{$ELSE}E.Text.Lines.Text{$ENDIF});
  fClient.Notify('textDocument/didOpen', TJSONObject.Create.AddPair('textDocument', Doc));
  fVersions.AddOrSetValue(K, 1);
end;

procedure TClangd.SendChange(const K: String);
var
  FileName: String;
  {$IFDEF FPC}Buffer: String;{$ELSE}E: TEditor;{$ENDIF}
  V: integer;
  Doc: TJSONObject;
  Params: TJSONObject;
begin
  if (fState <> csReady) or not fPaths.TryGetValue(K, FileName) or not fVersions.TryGetValue(K, V) then
    Exit;
  {$IFDEF FPC}
  if not ReadBuffer(FileName, Buffer) then Exit;
  {$ELSE}
  E := MainForm.EditorList.FileIsOpen(FileName);
  if not Assigned(E) then Exit;
  {$ENDIF}
  Inc(V);
  fVersions[K] := V;
  Doc := TJSONObject.Create;
  Doc.AddPair('uri', PathToUri(FileName));
  Doc.AddPair('version', TJSONNumber.Create(V));
  Params := TJSONObject.Create;
  Params.AddPair('textDocument', Doc);
  {$IFDEF FPC}
  Params.AddPair('contentChanges', TJSONArray.Create([TJSONObject.Create(['text', Buffer])]));
  {$ELSE}
  Params.AddPair('contentChanges', TJSONArray.Create.Add(TJSONObject.Create.AddPair('text', E.Text.Lines.Text)));
  {$ENDIF}
  fClient.Notify('textDocument/didChange', Params);
end;

procedure TClangd.FlushChanges(Sender: TObject);
var
  K: String;
begin
  fTimer.Enabled := False;
  for K in fDirty do
    SendChange(K);
  fDirty.Clear;
end;

procedure TClangd.DocumentOpened(const FileName: String);
var
  K: String;
begin
  if not IsCSource(FileName) then
    Exit;
  K := Key(FileName);
  fPaths.AddOrSetValue(K, FileName);
  EnsureStarted;
  if fState = csReady then
    SendOpen(K);
end;

procedure TClangd.DocumentChanged(const FileName: String);
var
  K: String;
begin
  K := Key(FileName);
  if not fPaths.ContainsKey(K) then
    Exit;
  if not fDirty.Contains(K) then
    fDirty.Add(K);
  fTimer.Enabled := False;
  fTimer.Enabled := True;
end;

procedure TClangd.DocumentSaved(const FileName: String);
var
  K: String;
begin
  K := Key(FileName);
  if not fPaths.ContainsKey(K) then begin
    DocumentOpened(FileName); // e.g. a new file saved for the first time
    Exit;
  end;
  if fDirty.Contains(K) then begin
    fDirty.Remove(K);
    SendChange(K);
  end;
  if (fState = csReady) and fVersions.ContainsKey(K) then
    fClient.Notify('textDocument/didSave',
      TJSONObject.Create.AddPair('textDocument', TJSONObject.Create.AddPair('uri', PathToUri(FileName))));
end;

procedure TClangd.DocumentClosed(const FileName: String);
var
  K: String;
begin
  K := Key(FileName);
  if not fPaths.ContainsKey(K) then
    Exit;
  fDirty.Remove(K);
  if (fState = csReady) and fVersions.ContainsKey(K) then
    fClient.Notify('textDocument/didClose',
      TJSONObject.Create.AddPair('textDocument', TJSONObject.Create.AddPair('uri', PathToUri(FileName))));
  fPaths.Remove(K);
  fVersions.Remove(K);
  fDiags.Remove(K);
end;

procedure TClangd.SettingsChanged;
var
  K: String;
  Keys: TArray<String>;
begin
  if fState <> csReady then
    Exit;
  // Close and reopen, so every file gets its new compile command
  Keys := fPaths.Keys.ToArray;
  for K in Keys do
    if fVersions.ContainsKey(K) then begin
      fClient.Notify('textDocument/didClose',
        TJSONObject.Create.AddPair('textDocument', TJSONObject.Create.AddPair('uri', PathToUri(fPaths[K]))));
      fVersions.Remove(K);
      SendOpen(K);
    end;
end;

procedure TClangd.HandleNotification(const Method: String; Params: TJSONValue);
var
  Uri, K, FileName: String;
  Arr: TJSONArray;
  Item: TJSONValue;
  D: TClangdDiagnostic;
  List: TList<TClangdDiagnostic>;
  L, C, I: integer;
begin
  if Method <> 'textDocument/publishDiagnostics' then
    Exit;
  if not (Params.TryGetValue<String>('uri', Uri)) then
    Exit;
  FileName := UriToPath(Uri);
  K := Key(FileName);
  if not fPaths.ContainsKey(K) then
    Exit; // closed in the meantime
  List := TList<TClangdDiagnostic>.Create;
  try
    if (Params.TryGetValue<TJSONArray>('diagnostics', Arr)) then
      for I := 0 to Arr.Count - 1 do begin
        Item := Arr.Items[I];
        D := Default(TClangdDiagnostic);
        if (Item.TryGetValue<integer>('range.start.line', L)) and (Item.TryGetValue<integer>('range.start.character', C)) then begin
          D.StartLine := L + 1;
          D.StartChar := C + 1;
        end;
        if (Item.TryGetValue<integer>('range.end.line', L)) and (Item.TryGetValue<integer>('range.end.character', C)) then begin
          D.EndLine := L + 1;
          D.EndChar := C + 1;
        end;
        if not (Item.TryGetValue<integer>('severity', D.Severity)) then
          D.Severity := 1;
        Item.TryGetValue<String>('message', D.Message);
        List.Add(D);
      end;
    fDiags.AddOrSetValue(K, List.ToArray);
  finally
    List.Free;
  end;
  Changed(fPaths[K]);
end;

procedure TClangd.HandleExit(Sender: TObject);
begin
  // clangd ended (crash, or killed): forget its state; the next opened file restarts it
  fState := csStopped;
  fVersions.Clear;
  fDiags.Clear;
  Changed('');
end;

procedure TClangd.Changed(const FileName: String);
{$IFDEF FPC}
begin
{$ELSE}
var
  E: TEditor;
  I: integer;
begin
  // Repaint the affected editors
  for I := 0 to MainForm.EditorList.PageCount - 1 do begin
    E := MainForm.EditorList.Editors[I];
    if Assigned(E) and ((FileName = '') or SameText(Key(E.FileName), Key(FileName))) then
      E.Text.Invalidate;
  end;
  {$ENDIF}
  if Assigned(fOnChange) then
    fOnChange(Self);
end;

procedure TClangd.Shutdown;
begin
  if Assigned(fTimer) then
    fTimer.Enabled := False;
  if Assigned(fClient) then begin
    fClient.OnExit := nil;
    fClient.OnNotification := nil;
    fClient.Stop(2000);
    FreeAndNil(fClient);
  end;
  fState := csIdle;
end;

function TClangd.Diagnostics(const FileName: String): TClangdDiagnostics;
begin
  if not fDiags.TryGetValue(Key(FileName), Result) then
    Result := nil;
end;

procedure ReadDefinitionReply(Res: TJSONValue; const Error: String; const OnResult: TClangdLocationProc);
var
  Loc, Start: TJSONValue;
  Uri: String;
begin
  // Location, Location[] or LocationLink[] (or null)
  Loc := nil;
  if (Error = '') and Assigned(Res) then begin
    if Res is TJSONArray then begin
      if TJSONArray(Res).Count > 0 then
        Loc := TJSONArray(Res).Items[0];
    end else if Res is TJSONObject then
      Loc := Res;
  end;
  Start := nil;
  Uri := '';
  if Assigned(Loc) then begin
    if not (Loc.TryGetValue<String>('targetUri', Uri)) then
      Loc.TryGetValue<String>('uri', Uri);
    if not (Loc.TryGetValue<TJSONValue>('targetSelectionRange.start', Start)) then
      Loc.TryGetValue<TJSONValue>('range.start', Start);
  end;
  if (Uri <> '') and Assigned(Start) then
    OnResult(UriToPath(Uri), (Start.GetValue<integer>('line', 0)) + 1, (Start.GetValue<integer>('character', 0)) + 1)
  else
    OnResult('', 0, 0);
end;

{$IFDEF FPC}
procedure TClangdReply.DefinitionResult(Res: TJSONValue; const Error: String);
begin
  ReadDefinitionReply(Res, Error, Location);
end;
{$ENDIF}

function TClangd.FindDefinition(const FileName: String; Line, Char: integer; Declaration: boolean;
  const OnResult: TClangdLocationProc): boolean;
var
  {$IFDEF FPC}Reply: TClangdReply;{$ENDIF}
  K, Method: String;
  Params, Doc, P: TJSONObject;
begin
  Result := False;
  K := Key(FileName);
  if (fState <> csReady) or not fVersions.ContainsKey(K) then
    Exit;
  // Edits not sent yet go first, so the position refers to the text clangd has
  if fDirty.Contains(K) then begin
    fDirty.Remove(K);
    SendChange(K);
  end;

  Doc := TJSONObject.Create;
  Doc.AddPair('uri', PathToUri(FileName));
  P := TJSONObject.Create;
  P.AddPair('line', TJSONNumber.Create(Line - 1));
  P.AddPair('character', TJSONNumber.Create(Char - 1)); // caller supplies UTF-16 units
  Params := TJSONObject.Create;
  Params.AddPair('textDocument', Doc);
  Params.AddPair('position', P);
  if Declaration then
    Method := 'textDocument/declaration'
  else
    Method := 'textDocument/definition';

  {$IFDEF FPC}
  Reply := TClangdReply.Create;
  Reply.Location := OnResult;
  fClient.Request(Method, Params, Reply.DefinitionResult, Reply);
  {$ELSE}
  fClient.Request(Method, Params,
    procedure(Res: TJSONValue; const Error: String)
    begin
      ReadDefinitionReply(Res, Error, OnResult);
    end);
  {$ENDIF}
  Result := True;
end;

{$IFDEF FPC}
function CompareItems(constref A, B: TClangdCompletionItem): Integer;
begin
  Result := CompareStr(A.SortText, B.SortText);
end;

function CompareLocs(constref A, B: TClangdLocation): Integer;
begin
  Result := CompareText(A.FileName, B.FileName);
  if Result = 0 then Result := A.Line - B.Line;
  if Result = 0 then Result := A.Char - B.Char;
end;
{$ENDIF}

procedure ReadCompletionReply(Res: TJSONValue; const Error: String; const OnResult: TClangdCompletionProc);
var
  Arr: TJSONArray;
  V: TJSONValue;
  Items: TClangdCompletionItems;
  Item: TClangdCompletionItem;
  L: String;
  I: integer;
  Incomplete: boolean;
begin
  Items := nil;
  Arr := nil;
  Incomplete := False;
  if (Error = '') and Assigned(Res) then begin
    if Res is TJSONArray then
      Arr := TJSONArray(Res)
    else if Res is TJSONObject then begin
      Res.TryGetValue<TJSONArray>('items', Arr); // CompletionList
      Res.TryGetValue<boolean>('isIncomplete', Incomplete);
    end;
  end;
  if Assigned(Arr) then
    for I := 0 to Arr.Count - 1 do begin
      V := Arr.Items[I];
      Item := Default(TClangdCompletionItem);
      L := Trim((V.GetValue<String>('label', '')));
      {$IFDEF FPC}
      if StartsStr(#$E2#$80#$A2, L) then L := Trim(Copy(L, 4, MaxInt));
      {$ELSE}
      if StartsStr(#$2022, L) then // clangd marks items that would need an #include with a bullet
        L := Trim(Copy(L, 2, MaxInt));
      {$ENDIF}
      if not (V.TryGetValue<String>('filterText', Item.Name)) then
        if not (V.TryGetValue<String>('insertText', Item.Name)) then
          Item.Name := L;
      Item.Name := Trim(Item.Name);
      if Item.Name = '' then
        Continue;
      if StartsStr(Item.Name, L) then
        Item.Signature := Copy(L, Length(Item.Name) + 1, MaxInt);
      Item.Detail := (V.GetValue<String>('detail', ''));
      Item.Kind := (V.GetValue<integer>('kind', 1));
      Item.SortText := (V.GetValue<String>('sortText', ''));
      Items := Items + [Item];
    end;
  {$IFDEF FPC}
  TArrayHelper<TClangdCompletionItem>.Sort(Items, TComparer<TClangdCompletionItem>.Construct(CompareItems));
  {$ELSE}
  TArray.Sort<TClangdCompletionItem>(Items, TComparer<TClangdCompletionItem>.Construct(
    function(const A, B: TClangdCompletionItem): integer
    begin
      Result := CompareStr(A.SortText, B.SortText);
    end));
  {$ENDIF}
  OnResult(Items, Incomplete);
end;

{$IFDEF FPC}
procedure TClangdReply.CompletionResult(Res: TJSONValue; const Error: String);
begin
  ReadCompletionReply(Res, Error, Completion);
end;
{$ENDIF}

function TClangd.Complete(const FileName: String; Line, Char: integer; const OnResult: TClangdCompletionProc
      {$IFDEF FPC}; RequestId: System.PInteger = nil{$ENDIF}): boolean;
var
  {$IFDEF FPC}Reply: TClangdReply; Id: Integer;{$ENDIF}
  K: String;
  Params, Doc, P: TJSONObject;
begin
  Result := False;
  K := Key(FileName);
  if (fState <> csReady) or not fVersions.ContainsKey(K) then
    Exit;
  if fDirty.Contains(K) then begin
    fDirty.Remove(K);
    SendChange(K);
  end;

  Doc := TJSONObject.Create;
  Doc.AddPair('uri', PathToUri(FileName));
  P := TJSONObject.Create;
  P.AddPair('line', TJSONNumber.Create(Line - 1));
  P.AddPair('character', TJSONNumber.Create(Char - 1));
  Params := TJSONObject.Create;
  Params.AddPair('textDocument', Doc);
  Params.AddPair('position', P);

  {$IFDEF FPC}
  Reply := TClangdReply.Create;
  Reply.Completion := OnResult;
  Id := fClient.Request('textDocument/completion', Params, Reply.CompletionResult, Reply);
  if Assigned(RequestId) then RequestId^ := Id;
  {$ELSE}
  fClient.Request('textDocument/completion', Params,
    procedure(Res: TJSONValue; const Error: String)
    begin
      ReadCompletionReply(Res, Error, OnResult);
    end);
  {$ENDIF}
  Result := True;
end;

function TClangd.PositionParams(const FileName: String; Line, Char: integer): TJSONObject;
var
  K: String;
  P: TJSONObject;
begin
  Result := nil;
  K := Key(FileName);
  if (fState <> csReady) or not fVersions.ContainsKey(K) then
    Exit;
  // Edits not sent yet go first, so the position refers to the text clangd has
  if fDirty.Contains(K) then begin
    fDirty.Remove(K);
    SendChange(K);
  end;
  P := TJSONObject.Create;
  P.AddPair('line', TJSONNumber.Create(Line - 1));
  P.AddPair('character', TJSONNumber.Create(Char - 1)); // caller supplies UTF-16 units
  Result := TJSONObject.Create;
  Result.AddPair('textDocument', TJSONObject.Create.AddPair('uri', PathToUri(FileName)));
  Result.AddPair('position', P);
end;

// LSP range (0-based) -> 1-based coordinates; False if V has none
function ReadRange(V: TJSONValue; out StartLine, StartChar, EndLine, EndChar: integer): boolean;
begin
  Result := Assigned(V) and (V.TryGetValue<integer>('range.start.line', StartLine)) and
    (V.TryGetValue<integer>('range.start.character', StartChar)) and
    (V.TryGetValue<integer>('range.end.line', EndLine)) and (V.TryGetValue<integer>('range.end.character', EndChar));
  if Result then begin
    Inc(StartLine);
    Inc(StartChar);
    Inc(EndLine);
    Inc(EndChar);
  end;
end;

procedure ReadSignatureReply(Res: TJSONValue; const Error: String; const OnResult: TClangdSignaturesProc);
var
  Arr: TJSONArray;
  V: TJSONValue;
  Labels: TArray<String>;
  I, Active: Integer;
  L: String;
begin
  Labels := nil;
  if (Error = '') and Assigned(Res) and (Res.TryGetValue<TJSONArray>('signatures', Arr)) then begin
    // clangd's best match (activeSignature) first, then the other overloads in order.
    Active := Res.GetValue<Integer>('activeSignature', 0);
    if (Active < 0) or (Active >= Arr.Count) then Active := 0;
    for I := 0 to Arr.Count - 1 do begin
      V := Arr.Items[(Active + I) mod Arr.Count];
      L := Trim((V.GetValue<String>('label', '')));
      if L <> '' then
        Labels := Labels + [L];
    end;
  end;
  OnResult(Labels);
end;

{$IFDEF FPC}
procedure TClangdReply.SignatureResult(Res: TJSONValue; const Error: String);
begin
  ReadSignatureReply(Res, Error, Signatures);
end;
{$ENDIF}

function TClangd.SignatureHelp(const FileName: String; Line, Char: integer; const OnResult: TClangdSignaturesProc
      {$IFDEF FPC}; RequestId: System.PInteger = nil{$ENDIF}): boolean;
var
  {$IFDEF FPC}Reply: TClangdReply; Id: Integer;{$ENDIF}
  Params: TJSONObject;
begin
  Params := PositionParams(FileName, Line, Char);
  Result := Assigned(Params);
  if not Result then
    Exit;
  {$IFDEF FPC}
  Reply := TClangdReply.Create;
  Reply.Signatures := OnResult;
  Id := fClient.Request('textDocument/signatureHelp', Params, Reply.SignatureResult, Reply);
  if Assigned(RequestId) then RequestId^ := Id;
  {$ELSE}
  fClient.Request('textDocument/signatureHelp', Params,
    procedure(Res: TJSONValue; const Error: String)
    begin
      ReadSignatureReply(Res, Error, OnResult);
    end);
  {$ENDIF}
end;

procedure ReadReferencesReply(Res: TJSONValue; const Error: String; const OnResult: TClangdLocationsProc);
var
  V: TJSONValue;
  I: Integer;
  Locs: TClangdLocations;
  Loc: TClangdLocation;
  Uri: String;
begin
  Locs := nil;
  if (Error = '') and (Res is TJSONArray) then
    for I := 0 to TJSONArray(Res).Count - 1 do begin
      V := TJSONArray(Res).Items[I];
      Loc := Default(TClangdLocation);
      if (V.TryGetValue<String>('uri', Uri)) and ReadRange(V, Loc.Line, Loc.Char, Loc.EndLine, Loc.EndChar) then begin
        Loc.FileName := UriToPath(Uri);
        Locs := Locs + [Loc];
      end;
    end;
  // In file order, then by position
  {$IFDEF FPC}
  TArrayHelper<TClangdLocation>.Sort(Locs, TComparer<TClangdLocation>.Construct(CompareLocs));
  {$ELSE}
  TArray.Sort<TClangdLocation>(Locs, TComparer<TClangdLocation>.Construct(
    function(const A, B: TClangdLocation): integer
    begin
      Result := CompareText(A.FileName, B.FileName);
      if Result = 0 then
        Result := A.Line - B.Line;
      if Result = 0 then
        Result := A.Char - B.Char;
    end));
  {$ENDIF}
  OnResult(Locs, Error);
end;

{$IFDEF FPC}
procedure TClangdReply.ReferencesResult(Res: TJSONValue; const Error: String);
begin
  ReadReferencesReply(Res, Error, Locations);
end;
{$ENDIF}

function TClangd.References(const FileName: String; Line, Char: integer; const OnResult: TClangdLocationsProc): boolean;
var
  {$IFDEF FPC}Reply: TClangdReply;{$ENDIF}
  Params: TJSONObject;
begin
  Params := PositionParams(FileName, Line, Char);
  Result := Assigned(Params);
  if not Result then
    Exit;
  Params.AddPair('context', TJSONObject.Create.AddPair('includeDeclaration', TJSONBool.Create(True)));
  {$IFDEF FPC}
  Reply := TClangdReply.Create;
  Reply.Locations := OnResult;
  fClient.Request('textDocument/references', Params, Reply.ReferencesResult, Reply);
  {$ELSE}
  fClient.Request('textDocument/references', Params,
    procedure(Res: TJSONValue; const Error: String)
    begin
      ReadReferencesReply(Res, Error, OnResult);
    end);
  {$ENDIF}
end;

// Adds the TextEdits of one file of a WorkspaceEdit to Changes
procedure AddFileEdits(var Changes: TClangdWorkspaceEdit; const Uri: String; Edits: TJSONArray);
var
  I: Integer;
  F: TClangdFileEdits;
  E: TClangdTextEdit;
  V: TJSONValue;
begin
  F := Default(TClangdFileEdits);
  F.FileName := UriToPath(Uri);
  for I := 0 to Edits.Count - 1 do begin
    V := Edits.Items[I];
    E := Default(TClangdTextEdit);
    if ReadRange(V, E.StartLine, E.StartChar, E.EndLine, E.EndChar) then begin
      E.NewText := (V.GetValue<String>('newText', ''));
      F.Edits := F.Edits + [E];
    end;
  end;
  if Length(F.Edits) > 0 then
    Changes := Changes + [F];
end;

procedure ReadRenameReply(Res: TJSONValue; const Error: String; const OnResult: TClangdRenameProc);
var
  Changes: TClangdWorkspaceEdit;
  Obj: TJSONObject;
  I: Integer;
  {$IFNDEF FPC}Pair: TJSONPair;{$ENDIF}
  Arr, Edits: TJSONArray;
  V: TJSONValue;
  Uri: String;
begin
  Changes := nil;
  if (Error = '') and (Res is TJSONObject) then begin
    // WorkspaceEdit: "changes" {uri: TextEdit[]} or "documentChanges" [{textDocument, edits}]
    if (Res.TryGetValue<TJSONObject>('changes', Obj)) then begin
      {$IFDEF FPC}
      for I := 0 to Obj.Count - 1 do
        if Obj.Items[I] is TJSONArray then
          AddFileEdits(Changes, Obj.Names[I], TJSONArray(Obj.Items[I]));
      {$ELSE}
      for Pair in Obj do
        if Pair.JsonValue is TJSONArray then
          AddFileEdits(Changes, Pair.JsonString.Value, TJSONArray(Pair.JsonValue));
      {$ENDIF}
    end else if (Res.TryGetValue<TJSONArray>('documentChanges', Arr)) then
      for I := 0 to Arr.Count - 1 do begin
        V := Arr.Items[I];
        if (V.TryGetValue<String>('textDocument.uri', Uri)) and (V.TryGetValue<TJSONArray>('edits', Edits)) then
          AddFileEdits(Changes, Uri, Edits);
      end;
  end;
  OnResult(Changes, Error);
end;

{$IFDEF FPC}
procedure TClangdReply.RenameResult(Res: TJSONValue; const Error: String);
begin
  ReadRenameReply(Res, Error, Rename);
end;
{$ENDIF}

function TClangd.Rename(const FileName: String; Line, Char: integer; const NewName: String;
  const OnResult: TClangdRenameProc): boolean;
var
  {$IFDEF FPC}Reply: TClangdReply;{$ENDIF}
  Params: TJSONObject;
begin
  Params := PositionParams(FileName, Line, Char);
  Result := Assigned(Params);
  if not Result then
    Exit;
  Params.AddPair('newName', NewName);
  {$IFDEF FPC}
  Reply := TClangdReply.Create;
  Reply.Rename := OnResult;
  fClient.Request('textDocument/rename', Params, Reply.RenameResult, Reply);
  {$ELSE}
  fClient.Request('textDocument/rename', Params,
    procedure(Res: TJSONValue; const Error: String)
    begin
      ReadRenameReply(Res, Error, OnResult);
    end);
  {$ENDIF}
end;

function TClangd.StatusText(const FileName: String): String;
var
  D: TClangdDiagnostic;
  Errors, Warnings: integer;

  function Plural(N: integer; const Word: String): String;
  begin
    Result := IntToStr(N) + ' ' + Word;
    if N <> 1 then
      Result := Result + 's';
  end;

begin
  Result := '';
  if not IsCSource(FileName) then
    Exit;
  case fState of
    csNotFound: Exit('clangd: not found');
    csStarting: Exit('clangd: starting');
    csStopped: Exit('clangd: stopped');
    csIdle: Exit('');
  end;
  if not fDiags.ContainsKey(Key(FileName)) then
    Exit('clangd: checking');
  Errors := 0;
  Warnings := 0;
  for D in Diagnostics(FileName) do
    if D.Severity = 1 then
      Inc(Errors)
    else if D.Severity = 2 then
      Inc(Warnings);
  if (Errors = 0) and (Warnings = 0) then
    Result := 'clangd: no problems'
  else
    Result := 'clangd: ' + Plural(Errors, 'error') + ', ' + Plural(Warnings, 'warning');
end;

end.
