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
    FFile, FRoot, FTarget, FOriginal: String;
    function Resolve(const Name: String): String;
    procedure Load;
    procedure WriteRaw(const Data: String);
    procedure RewriteUnits(const Remove: String; const Add: array of String);
  public
    constructor Create(const Path: String);
    destructor Destroy; override;
    function HasFile(const Path: String): Boolean;
    function Source: String;
    function UnitFiles: TArray<String>;
    procedure SaveSettings(const Values: TCompilerOptionsValues;
      const CFlags, CppFlags, LinkFlags, Arguments: String);
    // Like TProject.AddUnit and RemoveEditor followed by SaveUnits. Only the [UnitN]
    // sections and UnitCount change; other sections and keys keep their bytes.
    procedure AddUnits(const Paths: array of String);
    procedure RemoveUnit(const Path: String);
    procedure Plan(Profile: TdevCompilerSet; Commands, Log: TStrings; Debug: Boolean);
    property FileName: String read FFile;
    property Root: String read FRoot;
    property Directory: String read FRoot;
    property Target: String read FTarget;
    property Options: TProjOptions read FOptions;
  end;

implementation

uses Windows, IniFiles, StrUtils, FpcFiles, CMakeSupport, VcpkgSupport;

function Quote(const S: String): String;
begin
  Result := '"' + S + '"';
end;

function TDevProject.Resolve(const Name: String): String;
begin
  Result := ExpandFileName(TPath.Combine(FRoot, Name));
end;

function RawProject(const Path: String): String;
var Data: TBytes;
begin
  Data := TFile.ReadAllBytes(Path);
  SetLength(Result, Length(Data));
  if Length(Data) > 0 then Move(Data[0], Result[1], Length(Data));
end;

// Modify only the named ASCII settings. Unknown keys, original encoding and
// whitespace in other sections must survive editing through either IDE.
procedure SetProjectKey(var Data: String; const Key, Value: String);
var P, Start, AfterSection, Equal: Integer; S, Eol: String; Found: Boolean;
begin
  if (Pos(#13, Value) > 0) or (Pos(#10, Value) > 0) or (Pos(#0, Value) > 0) then
    raise Exception.Create('Project settings must be on one line.');
  P := 1;
  if Copy(Data, 1, 3) = #$EF#$BB#$BF then Inc(P, 3);
  AfterSection := 0;
  Found := False;
  Eol := #13#10;
  while P <= Length(Data) do begin
    Start := P;
    while (P <= Length(Data)) and not (Data[P] in [#10,#13]) do Inc(P);
    S := Copy(Data, Start, P - Start);
    if StartsStr('[', Trim(S)) then begin
      if Found then Break;
      if SameText(Trim(S), '[Project]') then begin
        Found := True;
        AfterSection := P;
        if Copy(Data, P, 2) <> #13#10 then Eol := Copy(Data, P, 1);
      end;
    end else if Found then begin
      Equal := Pos('=', S);
      if (Equal > 0) and SameText(Trim(Copy(S, 1, Equal - 1)), Key) then begin
        Delete(Data, Start + Equal, Length(S) - Equal);
        Insert(Value, Data, Start + Equal);
        Exit;
      end;
    end;
    if (P <= Length(Data)) and (Data[P] = #13) then Inc(P);
    if (P <= Length(Data)) and (Data[P] = #10) then Inc(P);
  end;
  if not Found or (Eol = '') then raise Exception.Create('Missing project section.');
  Insert(Eol + Key + '=' + Value, Data, AfterSection);
end;

procedure TDevProject.SaveSettings(const Values: TCompilerOptionsValues;
  const CFlags, CppFlags, LinkFlags, Arguments: String);
var Data: String;
  procedure Changed(const Key, OldValue, NewValue: String);
  begin
    if OldValue <> NewValue then SetProjectKey(Data, Key, NewValue);
  end;
begin
  Data := FOriginal;
  Changed('CompilerSettings', FOptions.CompilerOptions.ToString, Values.ToString);
  Changed('Compiler', FOptions.CompilerCmd, CFlags);
  Changed('CppCompiler', FOptions.CppCompilerCmd, CppFlags);
  Changed('Linker', FOptions.LinkerCmd, LinkFlags);
  Changed('CommandLine', FOptions.CmdLineArgs, Arguments);
  if Data = FOriginal then Exit;
  WriteRaw(Data);
  FOptions.CompilerOptions := Copy(Values);
  FOptions.CompilerCmd := CFlags;
  FOptions.CppCompilerCmd := CppFlags;
  FOptions.LinkerCmd := LinkFlags;
  FOptions.CmdLineArgs := Arguments;
end;

function IsSource(const Name: String): Boolean;
begin
  Result := MatchText(ExtractFileExt(Name), ['.c', '.cpp', '.cc', '.cxx']);
end;

// Compile and link flags of TProject.AddUnit: sources and headers build and link,
// resources only build, anything else is just listed.
function AddedUnitFlags(const Name: String): Integer;
begin
  if IsSource(Name) or MatchText(ExtractFileExt(Name), ['.h', '.hpp', '.hh', '.hxx', '.rh']) then Result := 2
  else if SameText(ExtractFileExt(Name), '.rc') then Result := 1
  else Result := 0;
end;

// Replace the project file atomically, refusing if it changed since it was read.
procedure TDevProject.WriteRaw(const Data: String);
var Tmp: String; Id: TGUID;
begin
  CreateGUID(Id);
  Tmp := FFile + GUIDToString(Id) + '.tmp';
  try
    TFile.WriteAllText(Tmp, Data);
    if RawProject(FFile) <> FOriginal then
      raise Exception.Create('The project was changed externally. Reopen it before saving settings.');
    if not MoveFileExW(PWideChar(UTF8Decode(Tmp)), PWideChar(UTF8Decode(FFile)),
      MOVEFILE_REPLACE_EXISTING or $8) then RaiseLastOSError;
  finally
    if FileExists(Tmp) then SysUtils.DeleteFile(Tmp);
  end;
  FOriginal := Data;
end;

procedure TDevProject.RewriteUnits(const Remove: String; const Add: array of String);
var
  Lines, Keep, Body: TStringList;
  Units: TList;
  Numbers: array of Integer;
  I, J, N, Count: Integer;
  S, Name, Eol, Data, Bom: String;
  Ended, Removed: Boolean;
  procedure Trailing(L: TStringList);
  begin
    while (L.Count > 0) and (Trim(L[L.Count - 1]) = '') do L.Delete(L.Count - 1);
  end;
  procedure Emit(L: TStringList; const Header: String);
  var K: Integer;
  begin
    Trailing(L);
    if Data <> '' then Data := Data + Eol + Eol;
    if Header <> '' then begin
      Data := Data + Header;
      if L.Count > 0 then Data := Data + Eol;
    end;
    for K := 0 to L.Count - 1 do begin
      if K > 0 then Data := Data + Eol;
      Data := Data + L[K];
    end;
  end;
begin
  Data := FOriginal;
  Bom := '';
  if Copy(Data, 1, 3) = #$EF#$BB#$BF then begin
    Bom := Copy(Data, 1, 3);
    Delete(Data, 1, 3);
  end;
  if Pos(#13#10, Data) > 0 then Eol := #13#10 else Eol := #10;
  Ended := (Data <> '') and (Data[Length(Data)] in [#10, #13]);
  Lines := TStringList.Create;
  Keep := TStringList.Create;
  Units := TList.Create;
  try
    Lines.Text := Data;
    Body := nil;
    Numbers := nil;
    for S in Lines do begin
      if StartsStr('[', Trim(S)) and EndsStr(']', Trim(S)) then begin
        Name := Copy(Trim(S), 2, Length(Trim(S)) - 2);
        if StartsText('Unit', Name) and TryStrToInt(Copy(Name, 5, MaxInt), N) and (N > 0) then begin
          Body := TStringList.Create;
          Units.Add(Body);
          Numbers := Numbers + [N];
          Continue;
        end;
        Body := nil;
      end;
      if Assigned(Body) then Body.Add(S) else Keep.Add(S);
    end;
    // Units in the order of their section numbers, like the reader's UnitN lookup.
    for I := 1 to Units.Count - 1 do
      for J := I downto 1 do
        if Numbers[J] < Numbers[J - 1] then begin
          N := Numbers[J]; Numbers[J] := Numbers[J - 1]; Numbers[J - 1] := N;
          Units.Exchange(J, J - 1);
        end;
    Removed := Remove = '';
    for I := Units.Count - 1 downto 0 do begin
      Body := TStringList(Units[I]);
      Name := '';
      for S in Body do
        if StartsText('FileName=', TrimLeft(S)) then Name := Copy(TrimLeft(S), 10, MaxInt);
      if (Remove <> '') and (Name <> '') and SameFilePath(Resolve(Name), Remove) then begin
        Body.Free;
        Units.Delete(I);
        Removed := True;
      end;
    end;
    if not Removed then raise Exception.Create('The file is not part of the project: ' + Remove);
    for S in Add do begin
      Name := ExtractRelativePath(IncludeTrailingPathDelimiter(FRoot), ExpandFileName(S));
      Body := TStringList.Create;
      Units.Add(Body);
      N := AddedUnitFlags(S);
      Body.Add('FileName=' + Name);
      Body.Add('CompileCpp=' + IntToStr(Ord(FOptions.useGPP and (N > 0))));
      Body.Add('Folder=');
      Body.Add('Compile=' + IntToStr(Ord(N > 0)));
      Body.Add('Link=' + IntToStr(Ord(N = 2)));
      Body.Add('Priority=1000');
      Body.Add('OverrideBuildCmd=0');
      Body.Add('BuildCmd=');
    end;
    Count := Units.Count;
    if Count < 1 then raise Exception.Create('A project needs at least one unit.');
    Data := '';
    Emit(Keep, '');
    for I := 0 to Count - 1 do Emit(TStringList(Units[I]), '[Unit' + IntToStr(I + 1) + ']');
    if Ended then Data := Data + Eol;
    Data := Bom + Data;
    SetProjectKey(Data, 'UnitCount', IntToStr(Count));
  finally
    for I := 0 to Units.Count - 1 do TObject(Units[I]).Free;
    Units.Free;
    Keep.Free;
    Lines.Free;
  end;
  WriteRaw(Data);
  Load;
end;

procedure TDevProject.AddUnits(const Paths: array of String);
var S: String; I: Integer;
begin
  for I := 0 to High(Paths) do begin
    S := Paths[I];
    if HasFile(S) then raise Exception.Create('The file is already part of the project: ' + S);
    if SameText(ExtractFileExt(S), '.rc') then
      raise Exception.Create('Resource files are not supported by the Lazarus build yet: ' + S);
  end;
  if Length(Paths) > 0 then RewriteUnits('', Paths);
end;

procedure TDevProject.RemoveUnit(const Path: String);
begin
  RewriteUnits(ExpandFileName(Path), []);
end;

constructor TDevProject.Create(const Path: String);
begin
  inherited Create;
  FOptions := TProjOptions.Create;
  FFile := ExpandFileName(Path);
  FRoot := ExtractFileDir(FFile);
  FOriginal := RawProject(FFile);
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
