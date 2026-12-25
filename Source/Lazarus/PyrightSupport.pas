// SPDX-License-Identifier: GPL-2.0-or-later
unit PyrightSupport;
{$mode delphi}{$H+}
interface
uses SysUtils, Classes, fpjson, LspSession;

type
  TPyright = class(TLspSession)
  private
    FScript, FProblem, FWarning: String;
    function Setting(const Section, ScopeUri: String): TJSONData;
    function PythonPath: String;
  protected
    function FindServer: String; override;
    function Arguments: String; override;
    function RestartHint: String; override;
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

implementation
uses LclPythonFold, StrUtils, PythonEnvironment;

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
