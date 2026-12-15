// SPDX-License-Identifier: GPL-2.0-or-later
// A Python project is a folder. lapis-project.json in it holds only settings that are
// safe to share: the entry point and an optional relative interpreter hint. Personal
// choices (the confirmed interpreter, run arguments, layout) stay in the per-user config.
//
//   { "format": 1, "python": { "entry": "src/main.py", "interpreter": ".venv/Scripts/python.exe" } }
//
// Paths are relative to the folder, with / or \. Anything absolute or leaving the folder
// is rejected. Unknown keys are kept when the IDE rewrites the file.
unit PythonProject;
{$mode delphi}{$H+}
interface
uses Classes, SysUtils;

const
  PythonProjectFile = 'lapis-project.json';

type
  TPythonProject = record
    Root, Entry, Hint: String; // Entry and Hint absolute, '' when unset
    Problem: String;           // why the file was (partly) ignored, '' when fine
    procedure Load(const Folder: String);
    // Store Entry (absolute, inside Root) keeping other keys. Raises on failure.
    procedure SaveEntry(const Path: String);
  end;

// True for a folder with lapis-project.json, pyproject.toml, pyrightconfig.json,
// setup.cfg, .venv or venv\pyvenv.cfg.
function IsPythonFolder(const Folder: String): Boolean;
// Creates Folder (if needed), main.py (if missing) and lapis-project.json naming it.
// Refuses a folder that already has a project file.
function CreatePythonProject(const Folder: String): String;
// Python sources under Root, relative paths sorted, skipping environments and caches.
procedure PythonFolderFiles(const Root: String; Files: TStrings; Limit: Integer = 5000);

implementation
uses fpjson, jsonparser, StrUtils, LclPythonFold, FpcFiles;

function Inside(const Root, Value: String; out Full: String): Boolean;
var Rel, Part: String;
begin
  Full := '';
  Rel := StringReplace(Trim(Value), '/', '\', [rfReplaceAll]);
  if (Rel = '') or (ExtractFileDrive(Rel) <> '') or StartsStr('\', Rel) then Exit(False);
  for Part in Rel.Split(['\']) do
    if Part = '..' then Exit(False);
  Full := ExpandFileName(IncludeTrailingPathDelimiter(Root) + Rel);
  Result := StartsText(IncludeTrailingPathDelimiter(Root), Full);
end;

function ReadObject(const FileName: String; out Problem: String): TJSONObject;
var Data: TJSONData;
begin
  Result := nil;
  Problem := '';
  if not FileExists(FileName) then Exit;
  try
    Data := GetJSON(TFile.ReadAllText(FileName));
  except
    on E: Exception do begin
      Problem := PythonProjectFile + ' is not valid JSON and was ignored (' + E.Message + ').';
      Exit;
    end;
  end;
  if Data is TJSONObject then Exit(TJSONObject(Data));
  Data.Free;
  Problem := PythonProjectFile + ' must contain a JSON object. It was ignored.';
end;

procedure TPythonProject.Load(const Folder: String);
var Obj: TJSONObject; Py: TJSONData; S, Full: String;
begin
  Root := ExpandFileName(Folder);
  if Length(Root) > 3 then Root := ExcludeTrailingPathDelimiter(Root);
  Entry := '';
  Hint := '';
  Obj := ReadObject(IncludeTrailingPathDelimiter(Root) + PythonProjectFile, Problem);
  if Obj = nil then Exit;
  try
    Py := Obj.Find('python');
    if Py = nil then Exit;
    if not (Py is TJSONObject) then begin Problem := '"python" in ' + PythonProjectFile + ' must be an object.'; Exit end;
    S := TJSONObject(Py).Get('entry', '');
    if S <> '' then begin
      if Inside(Root, S, Full) and PythonFile(Full) then Entry := Full
      else Problem := 'Entry point "' + S + '" must be a .py file inside the project folder. It was ignored.';
    end;
    S := TJSONObject(Py).Get('interpreter', '');
    if S <> '' then begin
      if Inside(Root, S, Full) and SameText(ExtractFileExt(Full), '.exe') then Hint := Full
      else Problem := 'Interpreter hint "' + S + '" must be a relative .exe path inside the project folder. It was ignored.';
    end;
  finally Obj.Free end;
end;

procedure TPythonProject.SaveEntry(const Path: String);
var Obj: TJSONObject; Py: TJSONData; Full, Rel, Ignored: String;
begin
  Rel := ExtractRelativePath(IncludeTrailingPathDelimiter(Root), ExpandFileName(Path));
  if not Inside(Root, Rel, Full) or not PythonFile(Full) then
    raise Exception.Create('The entry point must be a Python file inside ' + Root);
  Obj := ReadObject(IncludeTrailingPathDelimiter(Root) + PythonProjectFile, Ignored);
  if Ignored <> '' then raise Exception.Create(Ignored + ' Fix or delete it first.');
  if Obj = nil then Obj := TJSONObject.Create(['format', 1]);
  try
    Py := Obj.Find('python');
    if not (Py is TJSONObject) then begin
      if Assigned(Py) then Obj.Delete('python');
      Py := TJSONObject.Create;
      Obj.Add('python', Py);
    end;
    TJSONObject(Py).Strings['entry'] := StringReplace(Rel, '\', '/', [rfReplaceAll]);
    TFile.WriteAllText(IncludeTrailingPathDelimiter(Root) + PythonProjectFile, Obj.FormatJSON + LineEnding);
    Entry := Full;
  finally Obj.Free end;
end;

function IsPythonFolder(const Folder: String): Boolean;
var D: String;
begin
  D := IncludeTrailingPathDelimiter(Folder);
  Result := FileExists(D + PythonProjectFile) or FileExists(D + 'pyproject.toml') or
    FileExists(D + 'pyrightconfig.json') or FileExists(D + 'setup.cfg') or
    DirectoryExists(D + '.venv') or FileExists(D + 'venv\pyvenv.cfg');
end;

function CreatePythonProject(const Folder: String): String;
var D: String; P: TPythonProject;
begin
  D := IncludeTrailingPathDelimiter(ExpandFileName(Folder));
  if FileExists(D + PythonProjectFile) then
    raise Exception.Create('This folder already has ' + PythonProjectFile + '. Open it instead.');
  if not ForceDirectories(D) then raise Exception.Create('Cannot create ' + D);
  Result := D + 'main.py';
  if not FileExists(Result) then
    TFile.WriteAllText(Result, 'def main() -> None:'#10'    print("Hello from Lapis++")'#10#10#10 +
      'if __name__ == "__main__":'#10'    main()'#10);
  P.Load(D);
  P.SaveEntry(Result);
end;

procedure PythonFolderFiles(const Root: String; Files: TStrings; Limit: Integer);
var List: TStringList;
  procedure Walk(const Dir, Rel: String);
  var R: TSearchRec; Name: String;
  begin
    if FindFirst(IncludeTrailingPathDelimiter(Dir) + '*', faAnyFile, R) <> 0 then Exit;
    try
      repeat
        Name := R.Name;
        if (Name = '.') or (Name = '..') or (List.Count >= Limit) then Continue;
        if (R.Attr and faDirectory) <> 0 then begin
          // Environments, caches and tool folders hold no project sources.
          if (Name[1] = '.') or SameText(Name, '__pycache__') or SameText(Name, 'node_modules') or
             SameText(Name, 'venv') or SameText(Name, 'env') or
             FileExists(IncludeTrailingPathDelimiter(Dir) + Name + '\pyvenv.cfg') or
             ((R.Attr and faSymLink) <> 0) then Continue;
          Walk(IncludeTrailingPathDelimiter(Dir) + Name, Rel + Name + '\');
        end else if PythonFile(Name) then List.Add(Rel + Name);
      until FindNext(R) <> 0;
    finally SysUtils.FindClose(R) end;
  end;
begin
  List := TStringList.Create;
  try
    Walk(Root, '');
    List.Sort;
    Files.Assign(List);
  finally List.Free end;
end;
end.
