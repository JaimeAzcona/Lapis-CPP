// SPDX-License-Identifier: GPL-2.0-or-later
unit PyrightSupport;
{$mode delphi}{$H+}
interface
uses SysUtils, Classes, fpjson, LspFileWatch, LspSession;

type
  // Which part of a project Pyright watches. It drops messages about other files.
  TPyrightScope = class(TInterfacedObject)
    Roots: TArray<String>; // with a trailing backslash. None: not known
    Whole: Boolean; // all files in Roots are included
    All: String; // one of Roots that has files, if Whole. '' if there is none for sure
    // The configuration and what it extends, also those looked for and those of before:
    // Pyright listens to the files it has read.
    Files: TLspFileStamps;
    function Has(const Path: String): Boolean;
  end;

  TPyright = class(TLspSession)
  private
    FScript, FProblem, FWarning: String;
    FTold: QWord; // when that was, for want of something cheaper
    function Setting(const Section, ScopeUri: String): TJSONData;
    function PythonPath: String;
  protected
    function FindServer: String; override;
    function Arguments: String; override;
    function RestartHint: String; override;
    class function WatchedFiles: TLspFileFilter; override;
    class function Survey: TLspSurvey; override;
    procedure TellChanges(const Changes: TLspFileChanges; var News: TLspNews; const Facts: IInterface); override;
  public
    ScriptPath, Interpreter: String;
    constructor Create; override;
    class function LanguageId(const FileName: String): String; override;
    class function ServerName: String; override;
    function CancelSafe(const Method: String): Boolean; override;
    function NeedsPauses: Boolean; override;
    function AnswerScope(const Method: String): String; override;
    // Problem: a missing tool, so no server starts. Warning: the server runs, but
    // without a usable interpreter only the bundled standard library stubs resolve.
    property Problem: String read FProblem;
    property Warning: String read FWarning;
  end;

var
  // Pyright starts Python three times to read its configuration again. If that is the only
  // way to tell it of a change, it happens at most once in this time.
  PyrightConfigRest: Cardinal = 10000;

// A TPyrightScope of the project in Root. Reads small files only.
function PyrightScope(const Root: String; const Before: IInterface; out Files: TLspFileStamps): IInterface;

implementation
uses LclPythonFold, StrUtils, Windows, jsonscanner, FpcJsonAccess, PythonEnvironment, LspClient, LspDocuments;

// Without pythonPath Pyright runs a bare "python" with the workspace as its current
// directory, which on Windows can execute a project-local python.exe. When nothing
// usable is selected, name a path that is never a file so nothing is executed.
function TPyright.PythonPath: String;
begin
  if UsableInterpreter(Interpreter) then Result := Interpreter
  else Result := ExtractFilePath(ParamStr(0)) + 'no python interpreter selected\python.exe';
end;

constructor TPyright.Create;
begin
  inherited;
  OnSetting := Setting;
end;

class function TPyright.LanguageId(const FileName: String): String;
begin
  if PythonFile(FileName) then Result := 'python' else Result := '';
end;

class function TPyright.ServerName: String;
begin Result := 'Pyright' end;

// Pyright keeps the cancellation source of the last search. A cancel that is read
// before the search starts leaves a source without a cancel method there, and every
// later search fails with "this._token.cancel is not a function" until a restart.
// Long commands use the same pattern. The versions checked, 1.1.200 to 1.1.414, all do this.
function TPyright.CancelSafe(const Method: String): Boolean;
begin
  Result := (Method <> 'textDocument/references') and (Method <> 'workspace/executeCommand');
end;

// Its analysis starts when no definition, declaration, symbol list, code action or
// edit has come for 250 ms, and each of them puts it off again. It works in slices,
// and every slice waits like that. Seen in scheduleReanalysis of 1.1.414.
function TPyright.NeedsPauses: Boolean;
begin
  Result := True;
end;

// Pyright looks for the written name of the function and keeps what resolves to it.
function TPyright.AnswerScope(const Method: String): String;
begin
  Result := '';
  if Method = 'callHierarchy/incomingCalls' then
    Result := 'Pyright does not report calls by another name, as after "import ... as", or by a decorator.'
  else if Method = 'callHierarchy/outgoingCalls' then
    Result := 'Pyright does not report calls through a variable.';
end;

const ConfigFiles: array[0..1] of String = ('pyrightconfig.json', 'pyproject.toml');

function PythonName(const Name: String): Boolean;
begin
  Result := PythonFile(Name) or MatchText(Name, ConfigFiles);
end;

class function TPyright.WatchedFiles: TLspFileFilter;
begin
  Result := PythonName;
end;

{ The configuration }

// Pyright compares the beginning of a path only.
function TPyrightScope.Has(const Path: String): Boolean;
var Root: String;
begin
  for Root in Roots do
    if StartsText(Root, Path + '\') then Exit(True);
  Result := False;
end;

function TextOf(const Path: String; out Text: String): Boolean;
var S: THandleStream; Handle: THandle;
begin
  Result := False;
  // Other programs can also replace it meanwhile.
  Handle := CreateFileW(PWideChar(UTF8Decode(Path)), GENERIC_READ, FILE_SHARE_READ or FILE_SHARE_WRITE or FILE_SHARE_DELETE,
    nil, OPEN_EXISTING, 0, 0);
  if Handle = INVALID_HANDLE_VALUE then Exit;
  try
    try
      S := THandleStream.Create(Handle);
      try
        if S.Size > 1024 * 1024 then Exit;
        SetLength(Text, S.Size);
        if Text <> '' then S.ReadBuffer(Text[1], Length(Text));
        Result := True;
      finally S.Free end;
    except
      on EStreamError do Result := False; // another program is writing it
    end;
  finally CloseHandle(Handle) end;
end;

type
  // What matters here of one configuration file.
  TSetup = record
    Known: Boolean; // False for anything unusual
    Mine: Boolean; // of a pyproject.toml: it mentions Pyright
    Includes, Excludes: Boolean; // it has such an entry
    Include: TArray<String>;
    Extends: String;
  end;

// The folder before the first wildcard. False if it cannot be told.
function AddRoot(var Roots: TArray<String>; const Folder, Entry: String; var Whole: Boolean): Boolean;
var Part, Path: String;
begin
  if (Entry = '') or (Entry[1] in ['/', '\', '~']) or (Pos(':', Entry) > 0) or (Pos('$', Entry) > 0) then Exit(False);
  Path := Folder;
  for Part in Entry.Split(['/', '\']) do begin
    if (Pos('*', Part) > 0) or (Pos('?', Part) > 0) then begin
      Whole := False;
      Break;
    end;
    if Part <> '' then Path := Path + '\' + Part;
  end;
  Roots := Roots + [IncludeTrailingPathDelimiter(ExpandFileName(Path))];
  Result := True;
end;

procedure ReadJson(const Text: String; var S: TSetup);
var Data, Value: TJSONData; I: Integer;
begin
  Data := nil;
  try
    try
      Data := ParseJson(Text, [joUTF8, joComments, joIgnoreTrailingComma]);
      if (Data = nil) or (Data.JSONType <> jtObject) then Exit;
      S.Excludes := TJSONObject(Data).IndexOfName('exclude') >= 0;
      Value := TJSONObject(Data).Find('extends');
      if Value <> nil then
        if Value.JSONType = jtString then S.Extends := Value.AsString else Exit;
      Value := TJSONObject(Data).Find('include');
      if Value <> nil then begin
        if Value.JSONType <> jtArray then Exit;
        S.Includes := True;
        for I := 0 to Value.Count - 1 do
          if Value.Items[I].JSONType = jtString then S.Include := S.Include + [Value.Items[I].AsString] else Exit;
      end;
      S.Known := True;
    finally Data.Free end;
  except
    on E: Exception do ; // no JSON, or not yet, or too deep
  end;
end;

// The string at At, or the strings of an array there. False for anything unusual.
function TomlStrings(const Text: String; At: Integer; List: Boolean; out Strings: TArray<String>): Boolean;
var Quote: Char; From: Integer; Open: Boolean;
begin
  Result := False;
  Strings := nil;
  Open := False;
  while At <= Length(Text) do begin
    case Text[At] of
      ' ', #9: ;
      '[': if List and not Open then Open := True else Exit;
      ',', #10, #13: if not Open then Exit;
      '#': if Open then while (At < Length(Text)) and (Text[At] <> #10) do Inc(At) else Exit;
      ']': Exit(Open);
      '"', '''': begin
        if List <> Open then Exit;
        Quote := Text[At];
        From := At + 1;
        repeat
          Inc(At);
          if (At > Length(Text)) or (Text[At] in [#10, #13]) or (Quote = '"') and (Text[At] = '\') then Exit;
        until Text[At] = Quote;
        Strings := Strings + [Copy(Text, From, At - From)];
        if not List then Exit(Copy(Text, At + 1, 1) <> Quote);
      end;
    else Exit;
    end;
    Inc(At);
  end;
end;

// Looks only for the table of Pyright.
procedure ReadToml(const Text: String; var S: TSetup);
var At, Stop, Equal: Integer; Line, Table, Name: String; Strings: TArray<String>;
  function Plain(const Name: String): String;
  begin
    Result := StringReplace(StringReplace(StringReplace(StringReplace(Name, ' ', '', [rfReplaceAll]), #9, '', [rfReplaceAll]),
      '"', '', [rfReplaceAll]), '''', '', [rfReplaceAll]);
  end;
begin
  Table := '';
  At := 1;
  while At <= Length(Text) do begin
    Stop := PosEx(#10, Text, At);
    if Stop = 0 then Stop := Length(Text) + 1;
    Line := Trim(Copy(Text, At, Stop - At));
    if (Line <> '') and (Line[1] = '[') then begin
      if Pos('#', Line) > 0 then Line := Trim(Copy(Line, 1, Pos('#', Line) - 1));
      if Line[Length(Line)] = ']' then Table := Plain(StringReplace(StringReplace(Line, '[', '', [rfReplaceAll]), ']', '', [rfReplaceAll])) + '.';
      if StartsStr('tool.pyright.', Table) then S.Mine := True;
    end else begin
      Equal := Pos('=', Line);
      if (Equal > 1) and (Line[1] <> '#') then begin
        Name := Table + Plain(Copy(Line, 1, Equal - 1));
        if StartsStr('tool.pyright.', Name) or (Name = 'tool.pyright') or (Name = 'tool') then S.Mine := True;
        if (Name = 'tool.pyright') or (Name = 'tool') then Exit;
        if Name = 'tool.pyright.exclude' then S.Excludes := True;
        if (Name = 'tool.pyright.include') or (Name = 'tool.pyright.extends') then begin
          if not TomlStrings(Text, PosEx('=', Text, At) + 1, EndsStr('.include', Name), Strings) then Exit;
          if EndsStr('.extends', Name) then S.Extends := Strings[0]
          else begin
            S.Includes := True;
            S.Include := Strings;
          end;
        end;
      end;
    end;
    At := Stop + 1;
  end;
  S.Known := True;
end;

function IsSource(const Name: String): Boolean;
begin
  Result := MatchText(ExtractFileExt(Name), ['.py', '.pyi']);
end;

// As Pyright chooses: pyrightconfig.json in Root, else pyproject.toml there. If that one
// does not mention Pyright, the next file in the folders above. Of a chain of extends the
// nearest include counts.
function PyrightScope(const Root: String; const Before: IInterface; out Files: TLspFileStamps): IInterface;
var Scope: TPyrightScope; Text, Base, Folder, Name, Part: String; S: TSetup; Known, Included, First, More, Any: Boolean; Budget, Left: Integer; Old: TLspFileStamp;

  // Remembers it, also if it is not there. Its stamp is from before it is read.
  function Found(const Path: String): Boolean;
  var File_: TLspFileStamp;
  begin
    File_.Path := Path;
    File_.Stamp := LspFileStamp(Path);
    Scope.Files := Scope.Files + [File_];
    Result := File_.Stamp <> 0;
  end;

  function Above(Folder, Name: String; out Path: String): Boolean;
  var Up: String;
  begin
    repeat
      Up := ExtractFileDir(Folder);
      if (Up = '') or (Up = Folder) then Exit(False);
      Folder := Up;
      Path := IncludeTrailingPathDelimiter(Folder) + Name;
    until Found(Path);
    Result := True;
  end;

  function Listed(const Path: String): Boolean;
  var File_: TLspFileStamp;
  begin
    Result := False;
    for File_ in Scope.Files do Result := Result or SameFileName(File_.Path, Path);
  end;

begin
  Base := ExcludeTrailingPathDelimiter(ExpandFileName(Root));
  Scope := TPyrightScope.Create;
  Result := Scope;
  Name := Base + '\' + ConfigFiles[0];
  More := Found(Name);
  if not More then begin
    Name := Base + '\' + ConfigFiles[1];
    More := Found(Name);
  end;
  Known := True;
  Scope.Whole := True;
  Included := False;
  First := True;
  Left := 20;
  while More do begin
    Dec(Left);
    S := Default(TSetup);
    if (Left > 0) and TextOf(Name, Text) then
      if EndsText('.toml', Name) then ReadToml(Text, S) else ReadJson(Text, S);
    Folder := ExcludeTrailingPathDelimiter(ExtractFileDir(Name));
    More := False;
    if First and EndsText('.toml', Name) and S.Known and not S.Mine then
      More := Above(Folder, ConfigFiles[0], Name) or Above(Folder, ConfigFiles[1], Name)
    else begin
      First := False;
      Known := S.Known;
      if S.Excludes then Scope.Whole := False;
      if Known and S.Includes and not Included then begin
        Included := True;
        for Part in S.Include do Known := Known and AddRoot(Scope.Roots, Folder, Part, Scope.Whole);
      end;
      if Known and (S.Extends <> '') then
        if (Pos('$', S.Extends) > 0) or (S.Extends[1] in ['/', '\', '~']) or (Pos(':', S.Extends) > 0) and (ExtractFileDrive(S.Extends) = '') then Known := False
        else begin
          Name := StringReplace(S.Extends, '/', '\', [rfReplaceAll]);
          if ExtractFileDrive(Name) = '' then Name := Folder + '\' + Name;
          Name := ExpandFileName(Name);
          More := not Listed(Name) and Found(Name); // Pyright ends a circle as well
        end;
    end;
  end;
  if not Known then Scope.Roots := nil
  else if Scope.Roots = nil then Scope.Roots := [Base + '\'];
  Any := False;
  for Old in Scope.Files do Any := Any or (Old.Stamp <> 0);
  if not Any then Scope.All := Base
  else if Scope.Whole then
    for Part in Scope.Roots do begin
      Budget := LspLookNames;
      if (Scope.All = '') and LspHasFiles(ExcludeTrailingPathDelimiter(Part), IsSource, Budget) then
        Scope.All := ExcludeTrailingPathDelimiter(Part);
    end;
  if Before <> nil then
    for Old in (Before as TPyrightScope).Files do if not Listed(Old.Path) then Found(Old.Path);
  Files := Scope.Files;
end;

class function TPyright.Survey: TLspSurvey;
begin
  Result := PyrightScope;
end;

// Pyright compares the text of a changed file itself and reads only that one again. If one
// that it includes came or went, it looks at everything. For any other change something new stands for "anything may have changed": an included folder in
// which it knows files, or an open file, which it never ignores. Without either it has
// to read the configuration again. None of these messages needs a capability or a
// registration.
procedure TPyright.TellChanges(const Changes: TLspFileChanges; var News: TLspNews; const Facts: IInterface);
var List: TJSONArray; C: TLspFileChange; Any, Config: Boolean; Name: String; Scope: TPyrightScope; F: TLspFileStamp;
  procedure Add(const Path: String; Event: TLspFileEvent);
  begin
    List.Add(TJSONObject.Create(['uri', PathToUri(Path), 'type', Ord(Event)]));
  end;
begin
  if Facts = nil then begin
    News := [lnMany]; // not read yet
    Exit;
  end;
  Scope := Facts as TPyrightScope;
  Config := lnSetup in News;
  Any := News <> [];
  News := [];
  List := TJSONArray.Create;
  for C in Changes do begin
    Add(C.Path, C.Event);
    // It has read a file that came and went, or it does not care.
    if not Scope.Has(C.Path) or not Scope.Whole and (C.Event <> feChanged) and not C.Brief then Any := True;
  end;
  if Any and not Config then begin
    Name := AnyOpen;
    if Scope.All <> '' then Add(Scope.All, feCreated)
    else if (Name <> '') and Scope.Has(Name) and FileExists(Name) then Add(Name, feCreated)
    else if (FTold <> 0) and (GetTickCount64 - FTold < PyrightConfigRest) then News := [lnMany] // later
    else begin
      Config := True;
      FTold := GetTickCount64;
    end;
  end;
  if Config then
    for F in Scope.Files do if F.Stamp <> 0 then Add(F.Path, feChanged) else Add(F.Path, feDeleted);
  if List.Count > 0 then Client.Notify('workspace/didChangeWatchedFiles', TJSONObject.Create(['changes', List])) else List.Free;
end;

function TPyright.RestartHint: String;
begin
  Result := 'To restart it, turn "Use Pyright for Python files" off and on again in Tools > Editor Options > Python.';
end;

function TPyright.Setting(const Section, ScopeUri: String): TJSONData;
  function Analysis: TJSONObject;
  begin
    Result := TJSONObject.Create(['typeCheckingMode','basic','diagnosticMode','openFilesOnly',
      'autoSearchPaths',True,'useLibraryCodeForTypes',True]);
  end;
begin
  // Pyright asks separately for python, python.analysis and pyright.
  if Section = 'python' then Exit(TJSONObject.Create(['pythonPath', PythonPath, 'analysis', Analysis]));
  if Section = 'python.analysis' then Exit(Analysis);
  if Section = 'pyright' then Exit(TJSONObject.Create(['openFilesOnly',True]));
  Result := nil;
end;

function TPyright.FindServer: String;
var Base, Dir: String; Paths: TStringList;
  procedure Candidate(var Target: String; const FileName: String);
  begin
    if (Target = '') and FileExists(FileName) then Target := ExpandFileName(FileName);
  end;
begin
  FProblem := '';
  FWarning := '';
  Result := ServerPath;
  FScript := ScriptPath;
  Base := ExtractFilePath(ParamStr(0)) + 'Tools\Python\';
  Candidate(Result, Base + 'node.exe');
  Candidate(FScript, Base + 'package\langserver.index.js');
  Candidate(Result, SysUtils.GetEnvironmentVariable('ProgramFiles') + '\nodejs\node.exe');
  Candidate(FScript, SysUtils.GetEnvironmentVariable('APPDATA') + '\npm\node_modules\pyright\langserver.index.js');
  Paths := TStringList.Create;
  try
    Paths.StrictDelimiter := True;
    Paths.Delimiter := ';';
    Paths.DelimitedText := SysUtils.GetEnvironmentVariable('PATH');
    for Dir in Paths do begin
      if (ExtractFileDrive(Dir) = '') or ContainsText(Dir, '\WindowsApps\') then Continue;
      Candidate(Result, IncludeTrailingPathDelimiter(Dir) + 'node.exe');
      Candidate(FScript, IncludeTrailingPathDelimiter(Dir) + 'node_modules\pyright\langserver.index.js');
    end;
  finally Paths.Free end;
  if not FileExists(FScript) then FProblem := 'Select langserver.index.js in Editor Options > Python.'
  else if not FileExists(Result) then FProblem := 'Select node.exe in Editor Options > Python.';
  if FProblem <> '' then Exit('');
  if Interpreter = '' then
    FWarning := 'no Python selected, imports limited to the standard library (Tools > Python Interpreter)'
  else if not FileExists(Interpreter) then
    FWarning := 'interpreter missing, imports limited to the standard library (Tools > Python Interpreter)'
  else if not UsableInterpreter(Interpreter) then
    FWarning := 'invalid environment, imports limited to the standard library (Tools > Python Interpreter)';
end;

function TPyright.Arguments: String;
begin Result := '"' + FScript + '" --stdio' end;
end.
