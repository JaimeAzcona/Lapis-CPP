// SPDX-License-Identifier: GPL-2.0-or-later
unit PyrightSupport;
{$mode delphi}{$H+}
interface
uses SysUtils, Classes, fpjson, LspFileWatch, LspSession;

type
  // Which part of a project Pyright watches. It drops messages about other files.
  TPyrightScope = record
    Config: String; // the configuration file it uses, '' without one
    Roots: TArray<String>; // with a trailing backslash. None: not known
    function Has(const Path: String): Boolean;
  end;

  TPyright = class(TLspSession)
  private
    FScript, FProblem, FWarning: String;
    FScope: TPyrightScope;
    FStamps: array[0..2] of Int64; // of the configuration files, when FScope was read
    function ConfigChanged: Boolean;
    function Setting(const Section, ScopeUri: String): TJSONData;
    function PythonPath: String;
  protected
    function FindServer: String; override;
    function Arguments: String; override;
    function RestartHint: String; override;
    class function WatchedFiles: TLspFileFilter; override;
    procedure TellChanges(const Changes: TLspFileChanges; Many: Boolean); override;
  public
    ScriptPath, Interpreter: String;
    constructor Create; override;
    class function LanguageId(const FileName: String): String; override;
    class function ServerName: String; override;
    function CancelSafe(const Method: String): Boolean; override;
    function NeedsPauses: Boolean; override;
    // Problem: a missing tool, so no server starts. Warning: the server runs, but
    // without a usable interpreter only the bundled standard library stubs resolve.
    property Problem: String read FProblem;
    property Warning: String read FWarning;
  end;

// Of the project in Root. Reads small files only.
function PyrightScope(const Root: String): TPyrightScope;

implementation
uses LclPythonFold, StrUtils, jsonscanner, jsonparser, PythonEnvironment, LspClient, LspDocuments;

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
  FStamps[0] := -1; // not read yet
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
var S: TFileStream;
begin
  Result := False;
  try
    S := TFileStream.Create(Path, fmOpenRead or fmShareDenyNone);
    try
      if S.Size > 1024 * 1024 then Exit;
      SetLength(Text, S.Size);
      if Text <> '' then S.ReadBuffer(Text[1], Length(Text));
      Result := True;
    finally S.Free end;
  except
    on EStreamError do Result := False; // another program is writing it
  end;
end;

// The folder before the first wildcard. False if it cannot be told.
function AddRoot(var Roots: TArray<String>; const Folder, Entry: String): Boolean;
var Part, Path: String;
begin
  if (Entry = '') or (Entry[1] in ['/', '\', '~']) or (Pos(':', Entry) > 0) or (Pos('$', Entry) > 0) then Exit(False);
  Path := Folder;
  for Part in Entry.Split(['/', '\']) do begin
    if (Pos('*', Part) > 0) or (Pos('?', Part) > 0) then Break;
    if Part <> '' then Path := Path + '\' + Part;
  end;
  Roots := Roots + [IncludeTrailingPathDelimiter(ExpandFileName(Path))];
  Result := True;
end;

// Each function returns False if the roots cannot be told, and none for the default.
function JsonRoots(const Folder, Text: String; out Roots: TArray<String>): Boolean;
var Parser: TJSONParser; Data, Value: TJSONData; I: Integer;
begin
  Roots := nil;
  Result := False;
  Data := nil;
  try
    try
      Parser := TJSONParser.Create(Text, [joUTF8, joComments, joIgnoreTrailingComma]);
      try Data := Parser.Parse finally Parser.Free end;
      if (Data = nil) or (Data.JSONType <> jtObject) or (TJSONObject(Data).IndexOfName('extends') >= 0) then Exit;
      Value := TJSONObject(Data).Find('include');
      if Value = nil then Exit(True);
      if Value.JSONType <> jtArray then Exit;
      for I := 0 to Value.Count - 1 do
        if (Value.Items[I].JSONType <> jtString) or not AddRoot(Roots, Folder, Value.Items[I].AsString) then Exit;
      Result := True;
    finally Data.Free end;
  except
    on E: Exception do Result := False; // no JSON, or not yet
  end;
end;

// The strings of an array that begins at At. False for anything unusual.
function TomlStrings(const Folder, Text: String; At: Integer; var Roots: TArray<String>): Boolean;
var Quote: Char; From: Integer;
begin
  Result := False;
  while (At <= Length(Text)) and (Text[At] in [' ', #9]) do Inc(At);
  if (At > Length(Text)) or (Text[At] <> '[') then Exit;
  Inc(At);
  while At <= Length(Text) do begin
    case Text[At] of
      ' ', #9, #10, #13, ',': ;
      '#': while (At < Length(Text)) and (Text[At] <> #10) do Inc(At);
      ']': Exit(True);
      '"', '''': begin
        Quote := Text[At];
        From := At + 1;
        repeat
          Inc(At);
          if (At > Length(Text)) or (Text[At] in [#10, #13]) or (Quote = '"') and (Text[At] = '\') then Exit;
        until Text[At] = Quote;
        if not AddRoot(Roots, Folder, Copy(Text, From, At - From)) then Exit;
      end;
    else Exit;
    end;
    Inc(At);
  end;
end;

// Looks only for the table of Pyright. Mine: whether there is one.
function TomlRoots(const Folder, Text: String; out Roots: TArray<String>; out Mine: Boolean): Boolean;
var At, Stop, Equal: Integer; Line, Table, Name: String;
  function Plain(const Name: String): String;
  begin
    Result := StringReplace(StringReplace(StringReplace(StringReplace(Name, ' ', '', [rfReplaceAll]), #9, '', [rfReplaceAll]),
      '"', '', [rfReplaceAll]), '''', '', [rfReplaceAll]);
  end;
begin
  Roots := nil;
  Mine := False;
  Table := '';
  At := 1;
  while At <= Length(Text) do begin
    Stop := PosEx(#10, Text, At);
    if Stop = 0 then Stop := Length(Text) + 1;
    Line := Trim(Copy(Text, At, Stop - At));
    if (Line <> '') and (Line[1] = '[') then begin
      if Pos('#', Line) > 0 then Line := Trim(Copy(Line, 1, Pos('#', Line) - 1));
      if Line[Length(Line)] = ']' then Table := Plain(StringReplace(StringReplace(Line, '[', '', [rfReplaceAll]), ']', '', [rfReplaceAll])) + '.';
      if StartsStr('tool.pyright.', Table) then Mine := True;
    end else begin
      Equal := Pos('=', Line);
      if (Equal > 1) and (Line[1] <> '#') then begin
        Name := Table + Plain(Copy(Line, 1, Equal - 1));
        if StartsStr('tool.pyright.', Name) then Mine := True;
        if Name = 'tool.pyright.include' then begin
          if not TomlStrings(Folder, Text, PosEx('=', Text, At) + 1, Roots) then Exit(False);
        end else if (Name = 'tool.pyright.extends') or (Name = 'tool.pyright') or (Name = 'tool') then begin
          Mine := True;
          Exit(False);
        end;
      end;
    end;
    At := Stop + 1;
  end;
  Result := True;
end;

function Above(const Folder, Name: String): String;
var Up, Last: String;
begin
  Up := Folder;
  repeat
    Last := Up;
    if FileExists(IncludeTrailingPathDelimiter(Up) + Name) then Exit(IncludeTrailingPathDelimiter(Up) + Name);
    Up := ExtractFileDir(Up);
  until (Up = '') or (Up = Last);
  Result := '';
end;

// As Pyright chooses: pyrightconfig.json in Root, else pyproject.toml there. If that one
// does not mention Pyright, the next file in the folders above.
function PyrightScope(const Root: String): TPyrightScope;
var Text, Folder, Base, Next: String; Mine, Known: Boolean;
begin
  Base := ExcludeTrailingPathDelimiter(ExpandFileName(Root));
  Result.Roots := nil;
  Result.Config := Base + '\' + ConfigFiles[0];
  if not FileExists(Result.Config) then Result.Config := Base + '\' + ConfigFiles[1];
  if not FileExists(Result.Config) then Result.Config := '';
  Known := True;
  while Result.Config <> '' do begin
    Folder := ExcludeTrailingPathDelimiter(ExtractFileDir(Result.Config));
    if not TextOf(Result.Config, Text) then Known := False
    else if EndsText('.json', Result.Config) then Known := JsonRoots(Folder, Text, Result.Roots)
    else begin
      Known := TomlRoots(Folder, Text, Result.Roots, Mine);
      if not Mine then begin
        Next := '';
        if ExtractFileDir(Folder) <> Folder then begin
          Next := Above(ExtractFileDir(Folder), ConfigFiles[0]);
          if Next = '' then Next := Above(ExtractFileDir(Folder), ConfigFiles[1]);
        end;
        if Next <> '' then begin
          Result.Config := Next;
          Continue;
        end;
      end;
    end;
    Break;
  end;
  if not Known then Result.Roots := nil
  else if Result.Roots = nil then Result.Roots := [Base + '\'];
end;

// True if a configuration file is another one than at the last call.
function TPyright.ConfigChanged: Boolean;
var I: Integer; Name: String; Now: Int64;
begin
  Result := False;
  if WorkspaceRoot = '' then Exit;
  for I := 0 to High(FStamps) do begin
    if I < Length(ConfigFiles) then Name := IncludeTrailingPathDelimiter(WorkspaceRoot) + ConfigFiles[I] else Name := FScope.Config;
    if Name = '' then Now := 0 else Now := LspFileStamp(Name);
    Result := Result or (Now <> FStamps[I]);
    FStamps[I] := Now;
  end;
  if not Result then Exit;
  FScope := PyrightScope(WorkspaceRoot);
  if FScope.Config = '' then FStamps[2] := 0 else FStamps[2] := LspFileStamp(FScope.Config);
end;

// Pyright compares the text of a changed file itself and reads only that one again.
// It ignores many folders, but never an open file that is new, so that one stands for
// "anything may have changed". That needs a file in the part of the project that the
// configuration includes. Without one Pyright has to read the configuration again,
// which also starts Python three times. None of these messages needs a capability or
// a registration.
procedure TPyright.TellChanges(const Changes: TLspFileChanges; Many: Boolean);
var List: TJSONArray; C: TLspFileChange; Any, Config: Boolean; Old, Name, Told: String;
  procedure Add(const Path: String; Event: TLspFileEvent);
  begin
    List.Add(TJSONObject.Create(['uri', PathToUri(Path), 'type', Ord(Event)]));
  end;
begin
  Old := FScope.Config;
  Config := ConfigChanged;
  Any := Many;
  List := TJSONArray.Create;
  for C in Changes do begin
    if not C.Folder then Add(C.Path, C.Event);
    // It has read a file that came and went, or it does not care.
    if C.Folder or (C.Event <> feChanged) and not C.Brief or not FScope.Has(C.Path) then Any := True;
  end;
  if Any and not Config then begin
    Name := AnyOpen;
    if FScope.Has(WorkspaceRoot) then Add(WorkspaceRoot, feCreated);
    if (Name <> '') and FScope.Has(Name) and FileExists(Name) then Add(Name, feCreated)
    else Config := (Name <> '') or not FScope.Has(WorkspaceRoot);
  end;
  if Config then begin
    Told := '|';
    for Name in TArray<String>.Create(IncludeTrailingPathDelimiter(WorkspaceRoot) + ConfigFiles[0],
      IncludeTrailingPathDelimiter(WorkspaceRoot) + ConfigFiles[1], FScope.Config, Old) do begin
      if (Name = '') or ContainsText(Told, '|' + Name + '|') then Continue;
      Told := Told + Name + '|';
      if FileExists(Name) then Add(Name, feChanged) else if Name = Old then Add(Name, feDeleted);
    end;
  end;
  Client.Notify('workspace/didChangeWatchedFiles', TJSONObject.Create(['changes', List]));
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
  ConfigChanged; // a server that starts reads it now
  FProblem := '';
  FWarning := '';
  Result := ServerPath;
  FScript := ScriptPath;
  Base := ExtractFilePath(ParamStr(0)) + 'Tools\Python\';
  Candidate(Result, Base + 'node.exe');
  Candidate(FScript, Base + 'package\langserver.index.js');
  Candidate(Result, GetEnvironmentVariable('ProgramFiles') + '\nodejs\node.exe');
  Candidate(FScript, GetEnvironmentVariable('APPDATA') + '\npm\node_modules\pyright\langserver.index.js');
  Paths := TStringList.Create;
  try
    Paths.StrictDelimiter := True;
    Paths.Delimiter := ';';
    Paths.DelimitedText := GetEnvironmentVariable('PATH');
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
