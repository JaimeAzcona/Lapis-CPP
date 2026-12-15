// SPDX-License-Identifier: GPL-2.0-or-later
unit PyrightSupport;
{$mode delphi}{$H+}
interface
uses SysUtils, Classes, fpjson, LspSession;

type
  TPyright = class(TLspSession)
  private
    FScript, FProblem: String;
    function Setting(const Section, ScopeUri: String): TJSONData;
  protected
    function FindServer: String; override;
    function Arguments: String; override;
  public
    ScriptPath, Interpreter: String;
    constructor Create; override;
    class function LanguageId(const FileName: String): String; override;
    class function ServerName: String; override;
    property Problem: String read FProblem;
  end;

implementation
uses LclPythonFold, StrUtils;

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

function TPyright.Setting(const Section, ScopeUri: String): TJSONData;
  function Analysis: TJSONObject;
  begin
    Result := TJSONObject.Create(['typeCheckingMode','basic','diagnosticMode','openFilesOnly',
      'autoSearchPaths',True,'useLibraryCodeForTypes',True]);
  end;
begin
  // Pyright asks separately for python, python.analysis and pyright.
  if Section = 'python' then Exit(TJSONObject.Create(['pythonPath', Interpreter, 'analysis', Analysis]));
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
  else if not FileExists(Result) then FProblem := 'Select node.exe in Editor Options > Python.'
  else if SameText(ExtractFileName(ExtractFileDir(Interpreter)), 'Scripts') and
    not FileExists(ExtractFileDir(ExtractFileDir(Interpreter)) + '\pyvenv.cfg') then
    FProblem := 'Invalid environment. Use Tools > Python Interpreter.'
  else if not FileExists(Interpreter) then FProblem := 'Select Python in Tools > Python Interpreter.';
  if FProblem <> '' then Result := '';
end;

function TPyright.Arguments: String;
begin Result := '"' + FScript + '" --stdio' end;
end.
