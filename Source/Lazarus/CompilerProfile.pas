// SPDX-License-Identifier: GPL-2.0-or-later
unit CompilerProfile;

{$mode delphi}{$H+}

interface

uses Classes, SysUtils, IniFiles;

type
  TCompilerOption = record
    NameID: Integer;
    Setting: String;
    IsC, IsCpp, IsLinker: Boolean;
    Choices: TStringList;
  end;
  TCompilerFlags = record
    C, Cpp, Link, Make: String;
    SyntaxOnly, Assembly: Boolean;
  end;

  // Fields consumed by the shared build metadata units. Keep VCL settings
  // and dialog validation out of compiler discovery.
  TdevCompilerSet = class
  private
    FOptions: array of TCompilerOption;
    FDetectedBin: String;
    procedure InitLists;
    procedure SetOptions;
    procedure AddOption(Name, Section: Integer; IsC, IsCpp, IsLinker: Boolean;
      Value: Integer; const Setting: String; Choices: TStringList);
  public
    Name, Version, DumpMachine, CC, CXX: String;
    // Compiler Options > Directories: binaries (searched in order for every program and put on
    // PATH), libraries (-L), C includes and C++ includes (-I). The first binary folder is
    // the compiler's own.
    BinDir, LibDir, CDir, CppDir: TStringList;
    // Compiler Options > Programs: file names searched in the binary folders.
    GccName, GppName, MakeName, GdbName, WindresName, GprofName: String;
    IsClang: Boolean;
    // A set the user added from a folder, not a bundled toolchain.
    Custom: Boolean;
    // The toolchain folder name ('winlibs-gcc'): names the set's settings section.
    Key: String;
    // Environment Options > Compiler: added to every set's commands.
    AddCompiler, AddLinker: String;
    // Tools > Compiler Options > General: this set's own 'Add the following commands when
    // calling the compiler/linker' (Delphi's CompOpt and LinkOpt).
    CompOpt, LinkOpt: String;
    // Everything added to a compile or link command: the extra commands of the IDE and of
    // this set, then the include (-I) or library (-L) folders.
    function CompileExtras(IsC: Boolean): String;
    function LinkExtras: String;
    function OptionCount: Integer;
    function OptionAt(Index: Integer): TCompilerOption;
    function Flags(const Values: TArray<Integer>; Debug: Boolean): TCompilerFlags;
    // Full path of Exe in the first binary folder that has it; '' when none does.
    function FindTool(const Exe: String): String;
    // FindTool, raising an error that names the folders searched.
    function Tool(const Exe: String): String;
    function Make: String;
    function Windres: String;
    // The binary folders as a PATH prefix.
    function SearchPath: String;
    // The default program names and directories for this toolchain.
    procedure DefaultSettings;
    // CC and CXX from the program names; raises when the compilers are missing.
    procedure UpdatePrograms;
    function Available: Boolean;
    property DetectedBin: String read FDetectedBin;
    // [CompilerSets_N] as in Delphi's devcpp.ini: program names, Bins/Lib/C/Cpp, CompOpt/LinkOpt.
    procedure ReadSettings(Ini: TCustomIniFile; const Section, ExeDir: String);
    procedure WriteSettings(Ini: TCustomIniFile; const Section, ExeDir: String);
    // 'CompilerSet <Key>' in the Lazarus IDE's devcpp.ini.
    function SettingsSection: String;
    // Edit an independent copy without probing the compiler a second time.
    constructor CreateCopy(Source: TdevCompilerSet);
    procedure AssignSettings(Source: TdevCompilerSet);
    constructor Create(const Bin: String; Clang: Boolean);
    // Use previously checked metadata for a manually added set. Never start
    // programs named in an INI file during discovery.
    constructor CreateCustom(const Bin, Id, Target, Release: String; Clang: Boolean);
    destructor Destroy; override;
  end;

// Shared by setup and the debugger. Only the default GDB may fall back to
// the bundled WinLibs installation, never a sibling of a custom folder.
function GdbPath(P: TdevCompilerSet): String;

// Is Dir a compiler folder? Clang when it has clang.exe, GCC when it has gcc.exe.
function DetectCompilerFolder(const Dir: String; out Clang: Boolean): Boolean;

implementation

uses ToolchainProbe, AppLayout;

function GdbPath(P: TdevCompilerSet): String;
begin
  Result := P.FindTool(P.GdbName);
  if (Result = '') and SameText(P.GdbName, 'gdb.exe') then begin
    Result := ToolchainDirectory + 'winlibs-gcc\bin\gdb.exe';
    if not FileExists(Result) then Result := '';
  end;
end;

{$I ../LangIDs.inc}
{$I ../CompilerOptions.inc}

procedure TdevCompilerSet.AddOption(Name, Section: Integer; IsC, IsCpp, IsLinker: Boolean;
  Value: Integer; const Setting: String; Choices: TStringList);
var Option: TCompilerOption;
begin
  Option.NameID := Name;
  Option.Setting := Setting;
  Option.IsC := IsC;
  Option.IsCpp := IsCpp;
  Option.IsLinker := IsLinker;
  Option.Choices := Choices;
  FOptions := FOptions + [Option];
end;

function TdevCompilerSet.OptionCount: Integer;
begin
  Result := Length(FOptions);
end;

function TdevCompilerSet.OptionAt(Index: Integer): TCompilerOption;
begin
  if (Index < 0) or (Index >= OptionCount) then raise ERangeError.Create('Invalid option index');
  Result := FOptions[Index];
end;

function TdevCompilerSet.Flags(const Values: TArray<Integer>; Debug: Boolean): TCompilerFlags;
var I, V: Integer; Option: TCompilerOption; Arg: String;
begin
  Result := Default(TCompilerFlags);
  for I := 0 to High(Values) do begin
    V := Values[I];
    if V = 0 then Continue;
    if I >= Length(FOptions) then raise Exception.CreateFmt('Unknown compiler option index %d.', [I]);
    Option := FOptions[I];
    Arg := Option.Setting;
    if Assigned(Option.Choices) then begin
      if (V < 0) or (V >= Option.Choices.Count) then
        raise Exception.CreateFmt('Invalid choice %d for %s.', [V, Arg]);
      Arg := Arg + Option.Choices.ValueFromIndex[V];
    end else if V <> 1 then raise Exception.CreateFmt('Invalid switch value %d for %s.', [V, Arg]);
    if Option.Setting = '-std=' then begin
      // One project index represents a C or a C++ dialect. Clang rejects the other language.
      Option.IsCpp := Pos('++', Arg) <> 0;
      Option.IsC := not Option.IsCpp;
    end;
    if Debug and ((Arg = '-s') or (Option.Setting = '-O')) then Continue;
    if Arg = '-S' then Result.Assembly := True;
    if Arg = '-fsyntax-only' then Result.SyntaxOnly := True;
    if Option.IsC then Result.C := Result.C + ' ' + Arg;
    if Option.IsCpp then Result.Cpp := Result.Cpp + ' ' + Arg;
    if Option.IsLinker then Result.Link := Result.Link + ' ' + Arg;
    if Option.Setting = '-j' then Result.Make := ' ' + Arg;
  end;
  Result.C := Result.C + CompileExtras(True);
  Result.Cpp := Result.Cpp + CompileExtras(False);
  Result.Link := Result.Link + LinkExtras;
end;

function Joined(const A, B: String): String;
begin
  Result := '';
  if Trim(A) <> '' then Result := ' ' + Trim(A);
  if Trim(B) <> '' then Result := Result + ' ' + Trim(B);
end;

function TdevCompilerSet.CompileExtras(IsC: Boolean): String;
var I: Integer; Dirs: TStringList;
begin
  Result := Joined(AddCompiler, CompOpt);
  // Directories > C or C++ includes (Compiler.pas fIncludesParams / fCppIncludesParams).
  if IsC then Dirs := CDir else Dirs := CppDir;
  for I := 0 to Dirs.Count - 1 do
    if Trim(Dirs[I]) <> '' then Result := Result + ' -I"' + Trim(Dirs[I]) + '"';
end;

function TdevCompilerSet.LinkExtras: String;
var I: Integer;
begin
  Result := Joined(AddLinker, LinkOpt);
  for I := 0 to LibDir.Count - 1 do
    if Trim(LibDir[I]) <> '' then Result := Result + ' -L"' + Trim(LibDir[I]) + '"';
end;

function TdevCompilerSet.SettingsSection: String;
begin
  Result := 'CompilerSet ' + Key;
end;

function DetectCompilerFolder(const Dir: String; out Clang: Boolean): Boolean;
var D: String;
begin
  D := IncludeTrailingPathDelimiter(Dir);
  Clang := FileExists(D + 'clang.exe') and FileExists(D + 'clang++.exe');
  Result := Clang or (FileExists(D + 'gcc.exe') and FileExists(D + 'g++.exe'));
end;

function TdevCompilerSet.FindTool(const Exe: String): String;
var I: Integer;
begin
  Result := '';
  if Trim(Exe) = '' then Exit;
  if ExtractFilePath(Exe) <> '' then begin
    if ToolPathAbsolute(Exe) and FileExists(Exe) then Exit(ExpandFileName(Exe));
    Exit;
  end;
  for I := 0 to BinDir.Count - 1 do
    if ToolPathAbsolute(Trim(BinDir[I])) and FileExists(IncludeTrailingPathDelimiter(Trim(BinDir[I])) + Exe) then
      Exit(IncludeTrailingPathDelimiter(Trim(BinDir[I])) + Exe);
end;

function TdevCompilerSet.Tool(const Exe: String): String;
begin
  Result := FindTool(Exe);
  if Result = '' then
    raise Exception.CreateFmt('%s was not found in the binary folders of %s: %s',
      [Exe, Name, StringReplace(Trim(BinDir.Text), LineEnding, '; ', [rfReplaceAll])]);
end;

function TdevCompilerSet.Make: String;
begin
  Result := Tool(MakeName);
end;

function TdevCompilerSet.Windres: String;
begin
  Result := Tool(WindresName);
end;

function TdevCompilerSet.SearchPath: String;
var I: Integer;
begin
  Result := '';
  for I := 0 to BinDir.Count - 1 do
    if Trim(BinDir[I]) <> '' then begin
      if Result <> '' then Result := Result + ';';
      Result := Result + Trim(BinDir[I]);
    end;
end;

procedure TdevCompilerSet.DefaultSettings;
begin
  BinDir.Clear;
  BinDir.Add(FDetectedBin);
  LibDir.Clear;
  CDir.Clear;
  CppDir.Clear;
  if IsClang then begin
    GccName := 'clang.exe';
    GppName := 'clang++.exe';
  end else begin
    GccName := 'gcc.exe';
    GppName := 'g++.exe';
  end;
  MakeName := 'mingw32-make.exe';
  GdbName := 'gdb.exe';
  WindresName := 'windres.exe';
  GprofName := 'gprof.exe';
end;

function TdevCompilerSet.Available: Boolean;
begin
  Result := WindowsProgram(CC) and WindowsProgram(CXX);
end;

procedure TdevCompilerSet.UpdatePrograms;
var C, Cpp: String; Dir: String;
begin
  for Dir in BinDir do
    if not ToolPathAbsolute(Dir) then
      raise Exception.Create('Use a full binary directory on a drive without semicolons. ' + Dir);
  C := Tool(GccName);
  Cpp := Tool(GppName);
  if not SameText(ExtractFileExt(C), '.exe') or not SameText(ExtractFileExt(Cpp), '.exe') or
    SameFileName(C, Cpp) then raise Exception.Create('Choose separate C and C++ compiler executables.');
  CC := C;
  CXX := Cpp;
end;

procedure ReadList(Ini: TCustomIniFile; const Section, Key, ExeDir: String; List: TStrings);
var Parts: TStringList; I: Integer; S: String;
begin
  List.Clear;
  Parts := TStringList.Create;
  try
    Parts.Delimiter := ';';
    Parts.StrictDelimiter := True;
    Parts.DelimitedText := Ini.ReadString(Section, Key, '');
    for I := 0 to Parts.Count - 1 do begin
      S := Trim(Parts[I]);
      // Delphi writes folders inside the IDE's own folder as %path%\.
      if SameText(Copy(S, 1, 7), '%path%\') then S := ExeDir + Copy(S, 8, MaxInt);
      if S <> '' then List.Add(S);
    end;
  finally Parts.Free end;
end;

procedure WriteList(Ini: TCustomIniFile; const Section, Key, ExeDir: String; List: TStrings);
var Parts: TStringList; I: Integer; S: String;
begin
  Parts := TStringList.Create;
  try
    Parts.Delimiter := ';';
    Parts.StrictDelimiter := True;
    for I := 0 to List.Count - 1 do begin
      S := Trim(List[I]);
      if S = '' then Continue;
      if (ExeDir <> '') and SameText(Copy(S, 1, Length(ExeDir)), ExeDir) then
        S := '%path%\' + Copy(S, Length(ExeDir) + 1, MaxInt);
      Parts.Add(S);
    end;
    Ini.WriteString(Section, Key, Parts.DelimitedText);
  finally Parts.Free end;
end;

procedure TdevCompilerSet.ReadSettings(Ini: TCustomIniFile; const Section, ExeDir: String);
var Own: String;
begin
  Own := BinDir[0];
  GccName := Ini.ReadString(Section, 'gcc', GccName);
  GppName := Ini.ReadString(Section, 'gpp', GppName);
  MakeName := Ini.ReadString(Section, 'make', MakeName);
  GdbName := Ini.ReadString(Section, 'gdb', GdbName);
  WindresName := Ini.ReadString(Section, 'windres', WindresName);
  GprofName := Ini.ReadString(Section, 'gprof', GprofName);
  if Ini.ValueExists(Section, 'Bins') then ReadList(Ini, Section, 'Bins', ExeDir, BinDir);
  // A bundled toolchain keeps its own folder first, wherever the IDE now lives.
  if not Custom then begin
    if BinDir.IndexOf(Own) >= 0 then BinDir.Delete(BinDir.IndexOf(Own));
    BinDir.Insert(0, Own);
  end else if BinDir.Count = 0 then BinDir.Add(Own);
  ReadList(Ini, Section, 'Lib', ExeDir, LibDir);
  ReadList(Ini, Section, 'C', ExeDir, CDir);
  ReadList(Ini, Section, 'Cpp', ExeDir, CppDir);
  // Delphi keeps the text when the box is unticked (CompAdd=0): it is then not used.
  CompOpt := Ini.ReadString(Section, 'CompOpt', '');
  if not Ini.ReadBool(Section, 'CompAdd', CompOpt <> '') then CompOpt := '';
  LinkOpt := Ini.ReadString(Section, 'LinkOpt', '');
  if not Ini.ReadBool(Section, 'LinkAdd', LinkOpt <> '') then LinkOpt := '';
end;

procedure TdevCompilerSet.WriteSettings(Ini: TCustomIniFile; const Section, ExeDir: String);
var D: String;
begin
  if Custom then begin
    D := IncludeTrailingPathDelimiter(FDetectedBin);
    if (ExeDir <> '') and SameText(Copy(D, 1, Length(ExeDir)), ExeDir) then
      D := '%path%\' + Copy(D, Length(ExeDir) + 1, MaxInt);
    Ini.WriteString(Section, 'DetectedBin', D);
    Ini.WriteBool(Section, 'DetectedClang', IsClang);
    Ini.WriteString(Section, 'DetectedTarget', DumpMachine);
    Ini.WriteString(Section, 'DetectedVersion', Version);
  end;
  Ini.WriteString(Section, 'gcc', GccName);
  Ini.WriteString(Section, 'gpp', GppName);
  Ini.WriteString(Section, 'make', MakeName);
  Ini.WriteString(Section, 'gdb', GdbName);
  Ini.WriteString(Section, 'windres', WindresName);
  Ini.WriteString(Section, 'gprof', GprofName);
  WriteList(Ini, Section, 'Bins', ExeDir, BinDir);
  WriteList(Ini, Section, 'Lib', ExeDir, LibDir);
  WriteList(Ini, Section, 'C', ExeDir, CDir);
  WriteList(Ini, Section, 'Cpp', ExeDir, CppDir);
  Ini.WriteString(Section, 'CompOpt', CompOpt);
  Ini.WriteString(Section, 'LinkOpt', LinkOpt);
  Ini.WriteBool(Section, 'CompAdd', CompOpt <> '');
  Ini.WriteBool(Section, 'LinkAdd', LinkOpt <> '');
end;

procedure TdevCompilerSet.InitLists;
begin
  SetOptions;
  BinDir := TStringList.Create;
  LibDir := TStringList.Create;
  CDir := TStringList.Create;
  CppDir := TStringList.Create;
end;

procedure TdevCompilerSet.AssignSettings(Source: TdevCompilerSet);
begin
  BinDir.Assign(Source.BinDir);
  LibDir.Assign(Source.LibDir);
  CDir.Assign(Source.CDir);
  CppDir.Assign(Source.CppDir);
  GccName := Source.GccName;
  GppName := Source.GppName;
  MakeName := Source.MakeName;
  GdbName := Source.GdbName;
  WindresName := Source.WindresName;
  GprofName := Source.GprofName;
  CompOpt := Source.CompOpt;
  LinkOpt := Source.LinkOpt;
  CC := Source.CC;
  CXX := Source.CXX;
end;

constructor TdevCompilerSet.CreateCopy(Source: TdevCompilerSet);
begin
  inherited Create;
  InitLists;
  FDetectedBin := Source.FDetectedBin;
  Name := Source.Name;
  Key := Source.Key;
  Version := Source.Version;
  DumpMachine := Source.DumpMachine;
  IsClang := Source.IsClang;
  Custom := Source.Custom;
  AddCompiler := Source.AddCompiler;
  AddLinker := Source.AddLinker;
  AssignSettings(Source);
end;

constructor TdevCompilerSet.Create(const Bin: String; Clang: Boolean);
begin
  inherited Create;
  InitLists;
  FDetectedBin := ExcludeTrailingPathDelimiter(ExpandFileName(Bin));
  IsClang := Clang;
  if Clang then Name := 'Clang' else Name := 'MinGW GCC';
  Key := ExtractFileName(ExtractFileDir(FDetectedBin)); // <toolchain>\bin
  DefaultSettings;
  CC := IncludeTrailingPathDelimiter(BinDir[0]) + GccName;
  CXX := IncludeTrailingPathDelimiter(BinDir[0]) + GppName;
  if not FileExists(CXX) then raise Exception.Create('Missing C++ compiler. ' + CXX);
  DumpMachine := CompilerTarget(CC);
  Version := CompilerVersion(CC);
  Name := Name + ' ' + Version;
end;

constructor TdevCompilerSet.CreateCustom(const Bin, Id, Target, Release: String; Clang: Boolean);
begin
  inherited Create;
  InitLists;
  Custom := True;
  FDetectedBin := ExcludeTrailingPathDelimiter(ExpandFileName(Bin));
  IsClang := Clang;
  Key := Id;
  Version := Release;
  DumpMachine := Target;
  if Clang then Name := 'Clang' else Name := 'MinGW GCC';
  Name := Name + ' ' + Version + ' (' + Copy(Id, 1, 13) + ')';
  DefaultSettings;
end;

destructor TdevCompilerSet.Destroy;
var Option: TCompilerOption;
begin
  for Option in FOptions do Option.Choices.Free;
  BinDir.Free;
  LibDir.Free;
  CDir.Free;
  CppDir.Free;
  inherited;
end;
end.
