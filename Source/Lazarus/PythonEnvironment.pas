// SPDX-License-Identifier: GPL-2.0-or-later
unit PythonEnvironment;
{$mode delphi}{$H+}
interface
uses Classes, SysUtils;

type
  TPythonSettings = record
    Root, StateFile, Interpreter: String;
    procedure Load(const Config, Folder: String);
    procedure Save;
    function Executable: String;
  end;

function PythonRoot(const Path: String): String;
procedure PythonInterpreters(const Root: String; Items: TStrings);
function PythonVersion(const Exe: String): String;
function CreateEnvironment(const Base, Root: String; Confirmed: Boolean): String;

implementation

uses Windows, Registry, MD5, Process, UTF8Process, StrUtils, LclDebugState;

function PythonRoot(const Path: String): String;
var Folder, Parent: String;
begin
  Result := ExtractFileDir(ExpandFileName(Path));
  Folder := Result;
  repeat
    if FileExists(IncludeTrailingPathDelimiter(Folder) + 'pyproject.toml') or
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
var Data: TStringList;
begin
  Root := ExpandFileName(Folder);
  if Length(Root) > 3 then Root := ExcludeTrailingPathDelimiter(Root);
  StateFile := IncludeTrailingPathDelimiter(Config) + 'python\' + MD5Print(MD5String(LowerCase(Root))) + '.ini';
  Data := TStringList.Create;
  try
    ReadStateSection(StateFile, 'Python', Data);
    Interpreter := Data.Values['Interpreter'];
  finally Data.Free end;
end;

procedure TPythonSettings.Save;
var Data: TStringList;
begin
  Data := TStringList.Create;
  try
    Data.Values['Folder'] := Root;
    Data.Values['Interpreter'] := Interpreter;
    WriteStateSection(StateFile, 'Python', ['Folder=', 'Interpreter='], Data);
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
var Child: TProcessUTF8; Arg: String; StopAt: QWord; Buf: array[0..4095] of AnsiChar; N: Integer;
begin
  if (Exe = '') or not FileExists(Exe) then
    raise Exception.Create('Python interpreter missing. Select one in Tools > Python Interpreter. ' + Exe);
  if (ExtractFileDrive(Exe) = '') or not SameText(ExtractFileExt(Exe), '.exe') or
    ContainsText(Exe, '\Microsoft\WindowsApps\') then
    raise Exception.Create('Choose the installed Python executable, not a launcher alias.');
  Child := TProcessUTF8.Create(nil);
  try
    Child.Executable := Exe;
    Child.CurrentDirectory := ExtractFileDir(Exe);
    Child.Options := [poUsePipes, poStderrToOutput, poNoConsole];
    for Arg in Args do Child.Parameters.Add(Arg);
    Child.Execute;
    StopAt := GetTickCount64 + QWord(Limit);
    while Child.Running do begin
      if GetTickCount64 >= StopAt then begin
        Child.Terminate(1);
        raise Exception.Create('Python timed out. Check the selected interpreter.');
      end;
      Sleep(10);
    end;
    N := Child.Output.NumBytesAvailable;
    if N > SizeOf(Buf) then N := SizeOf(Buf);
    if N > 0 then N := Child.Output.Read(Buf, N);
    SetString(Result, PAnsiChar(@Buf[0]), N);
    Result := Trim(Result);
    if Child.ExitStatus <> 0 then raise Exception.Create('Python failed. ' + Result);
  finally Child.Free end;
end;

function PythonVersion(const Exe: String): String;
begin
  if SameText(ExtractFileName(ExtractFileDir(Exe)), 'Scripts') and
     not FileExists(ExtractFileDir(ExtractFileDir(Exe)) + '\pyvenv.cfg') then
    raise Exception.Create('Invalid environment. Select a working interpreter or recreate the environment.');
  Result := InvokePython(Exe, ['-I','-S','--version'], 3000);
  if not StartsStr('Python 3.', Result) then raise Exception.Create('Select a Python 3 interpreter.');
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
  if not CreateDir(Target) then raise Exception.Create('Cannot create ' + Target);
  InvokePython(Base, ['-I','-m','venv','--without-pip',Target], 30000);
  Result := Target + '\Scripts\python.exe';
  PythonVersion(Result);
end;
end.
