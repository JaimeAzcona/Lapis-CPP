// SPDX-License-Identifier: GPL-2.0-or-later
// LCL project reader and compile plan based on Project.pas and Compiler.pas.
// Copyright (c) 2004 Bloodshed Software and Lapis++ contributors.
unit DevProject;

{$mode delphi}{$H+}

interface

uses Classes, SysUtils, ProjectTypes, CompilerProfile, CompileCommands;

type
  TUnitInfo = record
    Path: String;
    Compile, Link, Cpp, OverrideBuild: Boolean;
    Priority: Integer;
  end;

  TDevProject = class
  private
    FOptions: TProjOptions;
    FUnits: array of TUnitInfo;
    FFile, FRoot, FTarget: String;
    function Resolve(const Name: String): String;
    procedure Load;
  public
    constructor Create(const Path: String);
    destructor Destroy; override;
    function HasFile(const Path: String): Boolean;
    function Source: String;
    function UnitFiles: TArray<String>;
    procedure Plan(Profile: TdevCompilerSet; Commands, Log: TStrings; Debug: Boolean);
    property FileName: String read FFile;
    property Root: String read FRoot;
    property Target: String read FTarget;
    property Options: TProjOptions read FOptions;
  end;

implementation

uses IniFiles, StrUtils, FpcFiles, CMakeSupport, VcpkgSupport;

function Quote(const S: String): String;
begin
  Result := '"' + S + '"';
end;

function TDevProject.Resolve(const Name: String): String;
begin
  Result := ExpandFileName(TPath.Combine(FRoot, Name));
end;

constructor TDevProject.Create(const Path: String);
begin
  inherited Create;
  FOptions := TProjOptions.Create;
  FFile := ExpandFileName(Path);
  FRoot := ExtractFileDir(FFile);
  Load;
end;

destructor TDevProject.Destroy;
begin
  FOptions.Free;
  inherited;
end;

procedure TDevProject.Load;
var
  Ini: TMemIniFile;
  I, J, Count: Integer;
  Section, Name, OutputName: String;
  U: TUnitInfo;
  function Option(const Key: String): String;
  begin
    Result := StringReplace(Ini.ReadString('Project', Key, ''), '_@@_', ' ', [rfReplaceAll]);
  end;
begin
  Ini := TMemIniFile.Create(FFile);
  try
    Count := Ini.ReadInteger('Project', 'UnitCount', 0);
    if (Count < 1) or (Count > 100000) then raise Exception.Create('Invalid project unit count.');
    FOptions.Ver := Ini.ReadInteger('Project', 'Ver', 2);
    FOptions.typ := Ini.ReadInteger('Project', 'Type', dptCon);
    FOptions.CompilerCmd := Option('Compiler');
    FOptions.CppCompilerCmd := Option('CppCompiler');
    FOptions.LinkerCmd := Option('Linker');
    FOptions.CmdLineArgs := Option('CommandLine');
    FOptions.useGPP := Ini.ReadBool('Project', 'IsCpp', True);
    FOptions.Includes.StrictDelimiter := True;
    FOptions.Includes.DelimitedText := Option('Includes');
    FOptions.Libs.StrictDelimiter := True;
    FOptions.Libs.DelimitedText := Option('Libs');
    FOptions.Objfiles.StrictDelimiter := True;
    FOptions.Objfiles.DelimitedText := Option('ObjFiles');
    FOptions.ExeOutput := Option('ExeOutput');
    FOptions.ObjectOutput := Option('ObjectOutput');
    FOptions.UseCustomMakefile := Ini.ReadBool('Project', 'UseCustomMakefile', False);
    FOptions.CustomMakefile := Option('CustomMakefile');
    FOptions.CompilerOptions := TCompilerOptionsValues.FromString(Option('CompilerSettings'));
    OutputName := ChangeFileExt(ExtractFileName(FFile), '.exe');
    if Ini.ReadBool('Project', 'OverrideOutput', False) then OutputName := Option('OverrideOutputName');
    FTarget := Resolve(TPath.Combine(FOptions.ExeOutput, OutputName));
    if not SameText(ExtractFileExt(FTarget), '.exe') then
      raise Exception.Create('Only executable project targets are supported in this build.');
    SetLength(FUnits, Count);
    for I := 0 to Count - 1 do begin
      Section := 'Unit' + IntToStr(I + 1);
      Name := Ini.ReadString(Section, 'FileName', '');
      if Name = '' then raise Exception.Create('Missing file name in ' + Section);
      U.Path := Resolve(Name);
      U.Compile := Ini.ReadBool(Section, 'Compile', True);
      U.Link := Ini.ReadBool(Section, 'Link', True);
      U.Cpp := Ini.ReadBool(Section, 'CompileCpp', not SameText(ExtractFileExt(Name), '.c'));
      U.OverrideBuild := Ini.ReadBool(Section, 'OverrideBuildCmd', False);
      U.Priority := Ini.ReadInteger(Section, 'Priority', 1000);
      J := I;
      while (J > 0) and (FUnits[J-1].Priority < U.Priority) do begin
        FUnits[J] := FUnits[J-1];
        Dec(J);
      end;
      FUnits[J] := U;
    end;
  finally Ini.Free end;
end;

function TDevProject.HasFile(const Path: String): Boolean;
var U: TUnitInfo;
begin
  for U in FUnits do if SameFilePath(Path, U.Path) then Exit(True);
  Result := False;
end;

function IsSource(const Name: String): Boolean;
begin
  Result := MatchText(ExtractFileExt(Name), ['.c', '.cpp', '.cc', '.cxx']);
end;

function TDevProject.UnitFiles: TArray<String>;
var I: Integer;
begin
  Result := nil;
  SetLength(Result, Length(FUnits));
  for I := 0 to High(FUnits) do Result[I] := FUnits[I].Path;
end;

function TDevProject.Source: String;
var U: TUnitInfo;
begin
  for U in FUnits do if IsSource(U.Path) and FileExists(U.Path) then Exit(U.Path);
  raise Exception.Create('No readable source file in project.');
end;

procedure TDevProject.Plan(Profile: TdevCompilerSet; Commands, Log: TStrings; Debug: Boolean);
var
  Manifest, CFlags, LibFlags, ObjDir, Link, S, Driver, Flags, DB, Err: String;
  U: TUnitInfo;
  Cmd: TCompileCommand;
  Entries: TArray<TCompileCommand>;
  Problems: TStringList;
  Settings: TCompilerFlags;
begin
  Settings := Profile.Flags(FOptions.CompilerOptions, Debug);
  if FOptions.UseCustomMakefile then begin
    if not FileExists(Resolve(FOptions.CustomMakefile)) then raise Exception.Create('Missing custom makefile.');
    Commands.Add(Quote(Profile.BinDir[0] + '\mingw32-make.exe') + Settings.Make + ' -f ' + Quote(Resolve(FOptions.CustomMakefile)));
    Exit;
  end;
  if not (FOptions.typ in [dptGUI, dptCon]) then
    raise Exception.Create('Library projects require the Delphi build at this checkpoint.');
  CFlags := '';
  LibFlags := '';
  Manifest := Resolve(VCPKG_MANIFEST);
  if FileExists(Manifest) then begin
    Problems := TStringList.Create;
    try
      VcpkgBuildFlags(Manifest, VcpkgInstallRoot(FRoot, Profile), VcpkgTriplet(Profile),
        CFlags, LibFlags, Problems);
      if Problems.Count > 0 then raise Exception.Create(Problems.Text);
    finally Problems.Free end;
  end;
  for S in FOptions.Includes do CFlags := CFlags + ' -I' + Quote(Resolve(S));
  if FOptions.useGPP then Link := Quote(Profile.CXX) else Link := Quote(Profile.CC);
  if FOptions.typ = dptGUI then Link := Link + ' -mwindows';
  ForceDirectories(ExtractFileDir(FTarget));
  ObjDir := FOptions.ObjectOutput;
  if ObjDir = '' then ObjDir := 'build\lapis-' + VcpkgCompilerKey(Profile);
  ObjDir := Resolve(ObjDir);
  ForceDirectories(ObjDir);
  Entries := nil;
  for U in FUnits do begin
    if not U.Compile then Continue;
    if U.OverrideBuild or SameText(ExtractFileExt(U.Path), '.rc') then
      raise Exception.Create('Custom unit recipes and resource builds are not yet supported.');
    if not IsSource(U.Path) then Continue;
    if U.Cpp then begin
      Driver := Profile.CXX;
      Flags := Settings.Cpp + ' ' + FOptions.CppCompilerCmd;
    end else begin
      Driver := Profile.CC;
      Flags := Settings.C + ' ' + FOptions.CompilerCmd;
    end;
    Flags := Trim(CFlags + ' ' + Flags);
    if Debug then Flags := Flags + ' -g3 -O0 -D__DEBUG__';
    Cmd.Directory := FRoot;
    Cmd.FileName := U.Path;
    Cmd.Output := IncludeTrailingPathDelimiter(ObjDir) + IntToStr(Length(Entries)) + '-' +
      ChangeFileExt(ExtractFileName(U.Path), '.o');
    if Settings.Assembly then Cmd.Output := ChangeFileExt(Cmd.Output, '.s');
    Cmd.Arguments := [Driver, '-c', Cmd.FileName, '-o', Cmd.Output];
    Cmd.Arguments := Cmd.Arguments + SplitCommandLine(Flags);
    Entries := Entries + [Cmd];
    Commands.Add(Quote(Driver) + ' -c ' + Quote(Cmd.FileName) + ' -o ' + Quote(Cmd.Output) + ' ' + Flags);
    if U.Link then Link := Link + ' ' + Quote(Cmd.Output);
  end;
  if Length(Entries) = 0 then raise Exception.Create('No compilable source in project.');
  for S in FOptions.Objfiles do Link := Link + ' ' + Quote(Resolve(S));
  for S in FOptions.Libs do Link := Link + ' -L' + Quote(Resolve(S));
  if not Settings.SyntaxOnly and not Settings.Assembly then
    Commands.Add(Link + ' -o ' + Quote(FTarget) + ' ' + FOptions.LinkerCmd + Settings.Link + ' ' + LibFlags);
  case WriteCompileCommands(FRoot, Entries, DB, Err) of
    ccrWritten, ccrUnchanged: Log.Add('Compilation database: ' + DB);
    ccrForeignFileKept: Log.Add('Kept foreign compilation database: ' + DB);
    ccrError: Log.Add('Compilation database error: ' + Err);
  end;
end;

end.
