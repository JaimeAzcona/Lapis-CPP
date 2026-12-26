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

function IsPythonSource(const Path: String): Boolean;

// True for a folder with lapis-project.json, pyproject.toml, pyrightconfig.json,
// setup.cfg, .venv or venv\pyvenv.cfg.
function IsPythonFolder(const Folder: String): Boolean;
// Create main.py and lapis-project.json in a new or empty folder.
function CreatePythonProject(const Folder: String): String;
// Python sources under Root, relative paths sorted, skipping environments and caches.
procedure PythonFolderFiles(const Root: String; Files: TStrings; Limit: Integer = 5000);
function TryPythonFolderFiles(const Root: String; Files: TStrings; out Problem: String; Limit: Integer = 5000): Boolean;

implementation
uses fpjson, jsonparser, StrUtils, FpcFiles;

function IsPythonSource(const Path: String): Boolean;
var Ext: String;
begin
  Ext := LowerCase(ExtractFileExt(Path));
  Result := (Ext = '.py') or (Ext = '.pyw') or (Ext = '.pyi');
end;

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
var Obj: TJSONObject; Py, Value: TJSONData; S, Full: String;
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
    Value := TJSONObject(Py).Find('entry');
    S := '';
    if Assigned(Value) then
      if Value.JSONType = jtString then S := Value.AsString
      else Problem := 'The Python entry must be a string. It was ignored.';
    if S <> '' then begin
      if Inside(Root, S, Full) and IsPythonSource(Full) then Entry := Full
      else Problem := 'Entry point "' + S + '" must be a .py file inside the project folder. It was ignored.';
    end;
    Value := TJSONObject(Py).Find('interpreter');
    S := '';
    if Assigned(Value) then
      if Value.JSONType = jtString then S := Value.AsString
      else Problem := 'The Python interpreter hint must be a string. It was ignored.';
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
  if not Inside(Root, Rel, Full) or not IsPythonSource(Full) then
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
var D: String; Info: TSearchRec; Code: Integer;
begin
  if Trim(Folder) = '' then raise Exception.Create('Choose a folder for the new project.');
  D := IncludeTrailingPathDelimiter(ExpandFileName(Folder));
  if not ForceDirectories(D) then raise Exception.Create('Cannot create ' + D);
  Code := FindFirst(D + '*', faAnyFile, Info);
  if Code = 0 then
    try
      while Code = 0 do begin
        if (Info.Name <> '.') and (Info.Name <> '..') then
          raise Exception.Create('Choose an empty folder. To work with existing files use File > Open Folder.');
        Code := FindNext(Info);
      end;
    finally FindClose(Info) end;
  if not (Code in [2, 18]) then raise Exception.Create('Cannot inspect project folder ' + D);
  Result := D + 'main.py';
  TFile.WriteNew(Result, 'def main() -> None:'#10'    print("Hello from Lapis++")'#10#10#10 +
    'if __name__ == "__main__":'#10'    main()'#10);
  try
    TFile.WriteNew(D + PythonProjectFile, '{ "format" : 1, "python" : { "entry" : "main.py" } }' + LineEnding);
  except
    SysUtils.DeleteFile(Result);
    raise;
  end;
end;

function TryPythonFolderFiles(const Root: String; Files: TStrings; out Problem: String; Limit: Integer): Boolean;
var List: TStringList;
  procedure Walk(const Dir, Rel: String);
  var R: TSearchRec; Name: String; Code: Integer;
  begin
    if Problem <> '' then Exit;
    Code := FindFirst(IncludeTrailingPathDelimiter(Dir) + '*', faAnyFile, R);
    if Code <> 0 then begin
      if not ((Code = 2) and DirectoryExists(Dir)) then Problem := 'Cannot scan Python folder: ' + Dir;
      Exit;
    end;
    try
      while True do begin
        Name := R.Name;
        if (Name <> '.') and (Name <> '..') and (List.Count < Limit) then begin
          if (R.Attr and faDirectory) <> 0 then begin
            if (Name[1] <> '.') and not SameText(Name, '__pycache__') and not SameText(Name, 'node_modules') and
               not SameText(Name, 'venv') and not SameText(Name, 'env') and
               not FileExists(IncludeTrailingPathDelimiter(Dir) + Name + '\pyvenv.cfg') and
               ((R.Attr and faSymLink) = 0) then
              Walk(IncludeTrailingPathDelimiter(Dir) + Name, Rel + Name + '\');
          end else if IsPythonSource(Name) then List.Add(Rel + Name);
        end;
        Code := FindNext(R);
        if Code <> 0 then Break;
      end;
      if (Code <> 18) and (Code <> 2) then Problem := 'Cannot finish scanning Python folder: ' + Dir;
    finally SysUtils.FindClose(R) end;
  end;
begin
  Problem := '';
  List := TStringList.Create;
  try
    Walk(Root, '');
    Result := Problem = '';
    if Result then begin
      List.Sort;
      Files.Assign(List);
    end;
  finally List.Free end;
end;

procedure PythonFolderFiles(const Root: String; Files: TStrings; Limit: Integer);
var Problem: String;
begin
  TryPythonFolderFiles(Root, Files, Problem, Limit);
end;
end.
