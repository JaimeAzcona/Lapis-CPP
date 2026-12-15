// SPDX-License-Identifier: GPL-2.0-or-later
unit PythonEnvironment;
{$mode delphi}{$H+}
interface
uses Classes, SysUtils;

type
  // Personal per-root choices in <config>\python\<md5 of root>.ini: the interpreter and
  // how Run starts the program (arguments, working directory, child-only variables).
  TPythonSettings = record
    Root, StateFile, Interpreter, Args, WorkDir: String;
    Env: TArray<String>; // NAME=value, applied to the child only
    procedure Load(const Config, Folder: String);
    procedure Save;
    function Executable: String;
  end;

function PythonRoot(const Path: String): String;
procedure RegisterPythonRoot(const Root: String);
procedure UnregisterPythonRoot(const Root: String);
procedure PythonInterpreters(const Root: String; Items: TStrings);
function PythonVersion(const Exe: String): String;
// Creates Root\.venv with pip from the interpreter's bundled wheel (ensurepip, no network).
// A folder this call created is removed again when creation fails; an existing one is never touched.
function CreateEnvironment(const Base, Root: String; Confirmed: Boolean): String;
// A present executable outside a broken environment. Never runs it.
function UsableInterpreter(const Exe: String): Boolean;
// Discovery only checks paths. It never launches a project executable.
function SelectedPythonUsable(const Settings: TPythonSettings): Boolean;
function SuggestedPython(const Root, Hint: String): String;
// Read a user-selected personal settings file. Only arguments and a working
// directory inside the old root can be imported. No interpreter is imported.
function ReadPreviousPythonRunSettings(const Config, StateFile, NewRoot: String;
  out OldRoot, Args, WorkDir, Problem: String): Boolean;

type
  // Runs CreateEnvironment, or with an empty root only PythonVersion (its own 3 s
  // limit), on a worker so the dialog stays responsive. Created holds the new
  // interpreter or the version text.
  TEnvironmentJob = class(TThread)
  protected
    procedure Execute; override;
  public
    Base, Root, Created, Error: String;
    Done: Boolean;
    constructor Create(const ABase, ARoot: String);
  end;

const
  CreateLimit = 180000;

implementation

uses Windows, Registry, MD5, Process, UTF8Process, StrUtils, FileUtil, LclDebugState;

var OpenPythonRoots: TStringList;

procedure RegisterPythonRoot(const Root: String);
begin
  if OpenPythonRoots.IndexOf(Root) < 0 then OpenPythonRoots.Add(Root);
end;

procedure UnregisterPythonRoot(const Root: String);
var I: Integer;
begin
  I := OpenPythonRoots.IndexOf(Root);
  if I >= 0 then OpenPythonRoots.Delete(I);
end;

function PythonRoot(const Path: String): String;
var Folder, Parent: String;
begin
  Result := ExtractFileDir(ExpandFileName(Path));
  Folder := Result;
  repeat
    if OpenPythonRoots.IndexOf(Folder) >= 0 then Exit(Folder);
    if FileExists(IncludeTrailingPathDelimiter(Folder) + 'lapis-project.json') or
       FileExists(IncludeTrailingPathDelimiter(Folder) + 'pyproject.toml') or
       FileExists(IncludeTrailingPathDelimiter(Folder) + 'pyrightconfig.json') or
       FileExists(IncludeTrailingPathDelimiter(Folder) + 'setup.cfg') or
       DirectoryExists(IncludeTrailingPathDelimiter(Folder) + '.venv') or
       FileExists(IncludeTrailingPathDelimiter(Folder) + 'venv\pyvenv.cfg') then Exit(Folder);
    Parent := ExtractFileDir(Folder);
    if (Parent = '') or SameFileName(Parent, Folder) then Break;
    Folder := Parent;
  until False;
end;

procedure TPythonSettings.Load(const Config, Folder: String);
var Data: TStringList; I: Integer;
begin
  Root := ExpandFileName(Folder);
  if Length(Root) > 3 then Root := ExcludeTrailingPathDelimiter(Root);
  StateFile := IncludeTrailingPathDelimiter(Config) + 'python\' + MD5Print(MD5String(LowerCase(Root))) + '.ini';
  Data := TStringList.Create;
  try
    ReadStateSection(StateFile, 'Python', Data);
    Interpreter := Data.Values['Interpreter'];
    Args := Data.Values['Args'];
    WorkDir := Data.Values['WorkDir'];
    Env := nil;
    I := 1;
    while Data.IndexOfName('Env' + IntToStr(I)) >= 0 do begin
      Env := Env + [Data.Values['Env' + IntToStr(I)]];
      Inc(I);
    end;
  finally Data.Free end;
end;

procedure TPythonSettings.Save;
var Data: TStringList; I: Integer;
begin
  Data := TStringList.Create;
  try
    Data.Values['Folder'] := Root;
    Data.Values['Interpreter'] := Interpreter;
    if Args <> '' then Data.Add('Args=' + Args);
    if WorkDir <> '' then Data.Add('WorkDir=' + WorkDir);
    for I := 0 to High(Env) do Data.Add('Env' + IntToStr(I + 1) + '=' + Env[I]);
    WriteStateSection(StateFile, 'Python', ['Folder=', 'Interpreter=', 'Args=', 'WorkDir=', 'Env'], Data);
  finally Data.Free end;
end;

procedure PythonInterpreters(const Root: String; Items: TStrings);
var Paths: TStringList; P, Local: String;
  procedure Add(const Exe: String);
  var Full: String;
  begin
    if (Exe = '') or (ExtractFileDrive(Exe) = '') then Exit;
    Full := ExpandFileName(Exe);
    if FileExists(Full) and (Items.IndexOf(Full) < 0) then Items.Add(Full);
  end;
  procedure Folders(const Base, Mask, Suffix: String);
  var Search: TSearchRec;
  begin
    if not DirectoryExists(Base) then Exit;
    if FindFirst(IncludeTrailingPathDelimiter(Base) + Mask, faDirectory, Search) <> 0 then Exit;
    try
      repeat
        if ((Search.Attr and faDirectory) <> 0) and (Search.Name <> '.') and (Search.Name <> '..') then
          Add(IncludeTrailingPathDelimiter(Base) + Search.Name + Suffix);
      until FindNext(Search) <> 0;
    finally SysUtils.FindClose(Search) end;
  end;
  procedure Registered(Hive: HKEY);
  var Reg: TRegistry; Tags: TStringList; Tag: String;
  begin
    Reg := TRegistry.Create(KEY_READ);
    Tags := TStringList.Create;
    try
      Reg.RootKey := Hive;
      if not Reg.OpenKeyReadOnly('\Software\Python\PythonCore') then Exit;
      Reg.GetKeyNames(Tags);
      Reg.CloseKey;
      for Tag in Tags do
        if Reg.OpenKeyReadOnly('\Software\Python\PythonCore\' + Tag + '\InstallPath') then begin
          try
            if Reg.ValueExists('ExecutablePath') then Add(Reg.ReadString('ExecutablePath'))
            else Add(IncludeTrailingPathDelimiter(Reg.ReadString('')) + 'python.exe');
          except on E: ERegistryException do begin Reg.CloseKey; Continue end end;
          Reg.CloseKey;
        end;
    finally Tags.Free; Reg.Free end;
  end;
begin
  Items.Clear;
  // Never auto-execute an interpreter supplied by a project.
  if Root <> '' then begin
    Add(IncludeTrailingPathDelimiter(Root) + '.venv\Scripts\python.exe');
    Add(IncludeTrailingPathDelimiter(Root) + 'venv\Scripts\python.exe');
    Folders(Root, '*', '\Scripts\python.exe');
  end;
  Registered(HKEY_CURRENT_USER);
  Registered(HKEY_LOCAL_MACHINE);
  Local := SysUtils.GetEnvironmentVariable('LOCALAPPDATA');
  Folders(Local + '\Python', 'pythoncore-*', '\python.exe');
  Folders(Local + '\Programs\Python', 'Python*', '\python.exe');
  Folders(SysUtils.GetEnvironmentVariable('ProgramFiles'), 'Python*', '\python.exe');
  Paths := TStringList.Create;
  try
    Paths.StrictDelimiter := True;
    Paths.Delimiter := ';';
    Paths.DelimitedText := SysUtils.GetEnvironmentVariable('PATH');
    for P in Paths do begin
      if (ExtractFileDrive(P) = '') or ContainsText(P, '\WindowsApps') or
        SameFileName(ExcludeTrailingPathDelimiter(P), Local + '\Python\bin') then Continue;
      Add(IncludeTrailingPathDelimiter(P) + 'python.exe');
      Add(IncludeTrailingPathDelimiter(P) + 'python3.exe');
    end;
  finally Paths.Free end;
end;

function TPythonSettings.Executable: String;
var Items: TStringList;
begin
  if Interpreter <> '' then begin
    if ExtractFileDrive(Interpreter) <> '' then Exit(Interpreter);
    Exit(ExpandFileName(IncludeTrailingPathDelimiter(Root) + Interpreter));
  end;
  Items := TStringList.Create;
  try
    PythonInterpreters('', Items);
    if Items.Count = 0 then Exit('');
    Result := Items[0];
  finally Items.Free end;
end;

function InvokePython(const Exe: String; const Args: array of String; Limit: Integer): String;
var Child: TProcessUTF8; Arg, Output, Part: String; StopAt: QWord; Buf: array[0..4095] of AnsiChar; N: Integer;
  procedure Drain;
  begin
    // Read while the child runs: a full pipe would otherwise stall it until the time limit.
    while Child.Output.NumBytesAvailable > 0 do begin
      N := Child.Output.Read(Buf, SizeOf(Buf));
      if N <= 0 then Break;
      SetString(Part, PAnsiChar(@Buf[0]), N);
      Output := Output + Part;
      if Length(Output) > 65536 then Delete(Output, 1, Length(Output) - 65536);
    end;
  end;
begin
  if (Exe = '') or not FileExists(Exe) then
    raise Exception.Create('Python interpreter missing. Select one in Tools > Python Interpreter. ' + Exe);
  if (ExtractFileDrive(Exe) = '') or not SameText(ExtractFileExt(Exe), '.exe') or
    ContainsText(Exe, '\Microsoft\WindowsApps\') then
    raise Exception.Create('Choose the installed Python executable, not a launcher alias.');
  Output := '';
  Child := TProcessUTF8.Create(nil);
  try
    Child.Executable := Exe;
    Child.CurrentDirectory := ExtractFileDir(Exe);
    Child.Options := [poUsePipes, poStderrToOutput, poNoConsole];
    for Arg in Args do Child.Parameters.Add(Arg);
    Child.Execute;
    StopAt := GetTickCount64 + QWord(Limit);
    while Child.Running do begin
      Drain;
      if GetTickCount64 >= StopAt then begin
        Child.Terminate(1);
        raise Exception.Create('Python timed out after ' + IntToStr(Limit div 1000) + ' s. Check the selected interpreter.');
      end;
      Sleep(10);
    end;
    Drain;
    Result := Trim(Output);
    if Child.ExitStatus <> 0 then
      raise Exception.Create('Python failed (exit ' + IntToStr(Child.ExitStatus) + '). ' + Result);
  finally Child.Free end;
end;

function SelectedPythonUsable(const Settings: TPythonSettings): Boolean;
begin
  Result := (Settings.Interpreter <> '') and UsableInterpreter(Settings.Executable) and
    SameText(ExtractFileExt(Settings.Executable), '.exe') and
    not ContainsText(Settings.Executable, '\WindowsApps\');
end;

function SuggestedPython(const Root, Hint: String): String;
var Candidate: String;
begin
  Result := '';
  Candidate := IncludeTrailingPathDelimiter(Root) + '.venv\Scripts\python.exe';
  if FileExists(IncludeTrailingPathDelimiter(Root) + '.venv\pyvenv.cfg') and UsableInterpreter(Candidate) then
    Exit(Candidate);
  if (Hint <> '') and UsableInterpreter(Hint) and SameText(ExtractFileExt(Hint), '.exe') and
     StartsText(IncludeTrailingPathDelimiter(Root), ExpandFileName(Hint)) and
     not ContainsText(Hint, '\WindowsApps\') then Result := Hint;
end;

function ReadPreviousPythonRunSettings(const Config, StateFile, NewRoot: String;
  out OldRoot, Args, WorkDir, Problem: String): Boolean;
var Data: TStringList; Previous: TPythonSettings; Full: String;
begin
  Result := False;
  OldRoot := ''; Args := ''; WorkDir := ''; Problem := '';
  if not SameFileName(ExtractFileDir(ExpandFileName(StateFile)),
    ExpandFileName(IncludeTrailingPathDelimiter(Config) + 'python')) or not FileExists(StateFile) then begin
    Problem := 'Choose a personal Python settings file from the current configuration folder.';
    Exit;
  end;
  Data := TStringList.Create;
  try
    ReadStateSection(StateFile, 'Python', Data);
    OldRoot := Data.Values['Folder'];
    if (OldRoot = '') or (ExtractFileDrive(OldRoot) = '') then begin
      Problem := 'The settings file has no absolute project root.';
      Exit;
    end;
    OldRoot := ExpandFileName(OldRoot);
    if Length(OldRoot) > 3 then OldRoot := ExcludeTrailingPathDelimiter(OldRoot);
    Previous.Load(Config, OldRoot);
    if not SameFileName(Previous.StateFile, ExpandFileName(StateFile)) or SameFileName(OldRoot, NewRoot) then begin
      Problem := 'The settings file does not match a different saved project root.';
      Exit;
    end;
    Args := Previous.Args;
    if Previous.WorkDir <> '' then begin
      if ExtractFileDrive(Previous.WorkDir) <> '' then Full := ExpandFileName(Previous.WorkDir)
      else Full := ExpandFileName(IncludeTrailingPathDelimiter(OldRoot) + Previous.WorkDir);
      if SameFileName(Full, OldRoot) then WorkDir := ''
      else if StartsText(IncludeTrailingPathDelimiter(OldRoot), Full) then
        WorkDir := ExtractRelativePath(IncludeTrailingPathDelimiter(OldRoot), Full)
      else Problem := 'The previous working directory was outside the old project and will be omitted.';
    end;
    Result := True;
  finally Data.Free end;
end;

function PythonVersion(const Exe: String): String;
begin
  if SameText(ExtractFileName(ExtractFileDir(Exe)), 'Scripts') and
     not FileExists(ExtractFileDir(ExtractFileDir(Exe)) + '\pyvenv.cfg') then
    raise Exception.Create('Invalid environment. Select a working interpreter or recreate the environment.');
  Result := InvokePython(Exe, ['-I','-S','--version'], 3000);
  if not StartsStr('Python 3.', Result) then raise Exception.Create('Select a Python 3 interpreter.');
end;

function UsableInterpreter(const Exe: String): Boolean;
var Config, Line, Home: String; Lines: TStringList; Stream: TFileStream;
begin
  Result := (Exe <> '') and (ExtractFileDrive(Exe) <> '') and FileExists(Exe);
  if not Result or not SameText(ExtractFileName(ExtractFileDir(Exe)), 'Scripts') then Exit;
  Config := ExtractFileDir(ExtractFileDir(Exe)) + '\pyvenv.cfg';
  if not FileExists(Config) then Exit(False);
  // A moved virtual environment can retain its launcher while losing its base.
  // Inspect its configuration without running any project executable.
  Lines := TStringList.Create;
  try
    try
      Stream := TFileStream.Create(Config, fmOpenRead or fmShareDenyNone);
      try
        if Stream.Size > 65536 then Exit(False);
        Lines.LoadFromStream(Stream);
      finally Stream.Free end;
      Home := '';
      for Line in Lines do
        if (Pos('=', Line) > 0) and SameText(Trim(Copy(Line, 1, Pos('=', Line) - 1)), 'home') then begin
          Home := Trim(Copy(Line, Pos('=', Line) + 1, MaxInt));
          Break;
        end;
      Result := (Home <> '') and (ExtractFileDrive(Home) <> '') and DirectoryExists(Home);
    except
      Result := False;
    end;
  finally Lines.Free end;
end;

function CreateEnvironment(const Base, Root: String; Confirmed: Boolean): String;
var Target: String;
begin
  Result := '';
  if not Confirmed then Exit;
  Target := IncludeTrailingPathDelimiter(Root) + '.venv';
  if not DirectoryExists(Root) or DirectoryExists(Target) or FileExists(Target) then
    raise Exception.Create('Choose an existing folder without a .venv. Existing environments are never replaced.');
  PythonVersion(Base);
  // CreateDir fails if the folder appeared meanwhile, so cleanup only ever removes our own folder.
  if not CreateDir(Target) then raise Exception.Create('Cannot create ' + Target);
  try
    // ensurepip installs the wheel bundled with this interpreter: no network access.
    InvokePython(Base, ['-I','-m','venv',Target], CreateLimit);
    Result := Target + '\Scripts\python.exe';
    PythonVersion(Result);
  except
    on E: Exception do begin
      if DirectoryExists(Target) and not DeleteDirectory(Target, False) then
        raise Exception.Create('Creating .venv failed and the partial folder could not be removed: ' +
          Target + '. ' + E.Message);
      raise Exception.Create('Creating .venv failed. The partial folder was removed. ' + E.Message);
    end;
  end;
end;

constructor TEnvironmentJob.Create(const ABase, ARoot: String);
begin
  Base := ABase;
  Root := ARoot;
  inherited Create(False);
end;

procedure TEnvironmentJob.Execute;
begin
  try
    if Root = '' then Created := PythonVersion(Base)
    else Created := CreateEnvironment(Base, Root, True);
  except on E: Exception do Error := E.Message end;
  Done := True;
end;
initialization
  OpenPythonRoots := TStringList.Create;
  OpenPythonRoots.CaseSensitive := False;
finalization
  OpenPythonRoots.Free;
end.
