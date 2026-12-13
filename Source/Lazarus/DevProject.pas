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
    Priority, Section: Integer;
    BuildCmd: String;
  end;

  TDevProject = class
  private
    FOptions: TProjOptions;
    FUnits: array of TUnitInfo;
    FFile, FRoot, FTarget, FOriginal, FName: String;
    function Resolve(const Name: String): String;
    procedure Load;
    procedure WriteRaw(const Data: String);
    procedure RewriteUnits(const Remove: String; const Add: array of String);
    function ResourceUnits: TArray<String>;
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
    // Execute > Parameters for a project (actExecParamsExecute): CommandLine and HostApplication.
    procedure SaveRunSettings(const Arguments, Host: String);
    // Project Options (TProject.SaveOptions/SaveUnits): writes only the keys whose value
    // differs from the loaded project, so unknown keys and formatting survive.
    procedure SaveOptions(const NewName: String; New: TProjOptions; const NewUnits: array of TUnitInfo);
    function Units: TArray<TUnitInfo>;
    procedure Plan(Profile: TdevCompilerSet; Commands, Log: TStrings; Debug: Boolean);
    // TProject.BuildPrivateResource: writes <project>_private.rc/.h (and the XP manifest)
    // and returns the .rc path, or '' when the project needs no private resource.
    function WritePrivateResource: String;
    // Program and arguments for Execute > Run (the host application for a DLL).
    procedure RunCommand(out Exe, Args, Dir: String);
    property Name: String read FName;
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
procedure SetIniKey(var Data: String; const Section, Key, Value: String);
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
      if SameText(Trim(S), '[' + Section + ']') then begin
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
  if not Found and not SameText(Section, 'Project') then begin
    // A section the file lacks, such as [VersionInfo] in a hand-written project, goes at the end.
    if Pos(#13#10, Data) = 0 then Eol := #10;
    if (Data <> '') and not (Data[Length(Data)] in [#10, #13]) then Data := Data + Eol;
    Data := Data + Eol + '[' + Section + ']' + Eol + Key + '=' + Value + Eol;
    Exit;
  end;
  if not Found or (Eol = '') then raise Exception.Create('Missing project section.');
  Insert(Eol + Key + '=' + Value, Data, AfterSection);
end;

procedure SetProjectKey(var Data: String; const Key, Value: String);
begin
  SetIniKey(Data, 'Project', Key, Value);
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

function ListText(L: TStrings): String;
var T: TStringList;
begin
  T := TStringList.Create;
  try
    T.Delimiter := ';';
    T.QuoteChar := '"';
    T.StrictDelimiter := False;
    T.Assign(L);
    Result := T.DelimitedText;
  finally T.Free end;
end;

function TDevProject.Units: TArray<TUnitInfo>;
begin
  Result := Copy(FUnits);
end;

procedure TDevProject.SaveOptions(const NewName: String; New: TProjOptions; const NewUnits: array of TUnitInfo);
var
  Data: String;
  U, Old: TUnitInfo;
  procedure Key(const Section, Name, OldValue, NewValue: String);
  begin
    if OldValue <> NewValue then SetIniKey(Data, Section, Name, NewValue);
  end;
  procedure Flag(const Section, Name: String; OldValue, NewValue: Boolean);
  begin
    Key(Section, Name, IntToStr(Ord(OldValue)), IntToStr(Ord(NewValue)));
  end;
  procedure Number(const Name: String; OldValue, NewValue: Integer);
  begin
    Key('VersionInfo', Name, IntToStr(OldValue), IntToStr(NewValue));
  end;
  function Relative(const Path: String): String;
  begin
    Result := Path;
    if (Path <> '') and (ExtractFileDrive(Path) <> '') then
      Result := ExtractRelativePath(IncludeTrailingPathDelimiter(FRoot), Path);
  end;
begin
  if not (New.typ in [dptGUI, dptCon, dptStat, dptDyn]) then raise Exception.Create('Unknown project type.');
  if Trim(NewName) = '' then raise Exception.Create('The project needs a name.');
  Data := FOriginal;
  Key('Project', 'Name', FName, NewName);
  Key('Project', 'Type', IntToStr(FOptions.typ), IntToStr(New.typ));
  Flag('Project', 'IsCpp', FOptions.useGPP, New.useGPP);
  Key('Project', 'Icon', FOptions.Icon, Relative(New.Icon));
  Flag('Project', 'SupportXPThemes', FOptions.SupportXPThemes, New.SupportXPThemes);
  Key('Project', 'Includes', ListText(FOptions.Includes), ListText(New.Includes));
  Key('Project', 'Libs', ListText(FOptions.Libs), ListText(New.Libs));
  Key('Project', 'ResourceIncludes', ListText(FOptions.ResourceIncludes), ListText(New.ResourceIncludes));
  Key('Project', 'MakeIncludes', ListText(FOptions.MakeIncludes), ListText(New.MakeIncludes));
  Key('Project', 'Compiler', FOptions.CompilerCmd, New.CompilerCmd);
  Key('Project', 'CppCompiler', FOptions.CppCompilerCmd, New.CppCompilerCmd);
  Key('Project', 'Linker', FOptions.LinkerCmd, New.LinkerCmd);
  Key('Project', 'CommandLine', FOptions.CmdLineArgs, New.CmdLineArgs);
  Key('Project', 'HostApplication', FOptions.HostApplication, New.HostApplication);
  Key('Project', 'CompilerSettings', FOptions.CompilerOptions.ToString, New.CompilerOptions.ToString);
  Key('Project', 'ExeOutput', FOptions.ExeOutput, New.ExeOutput);
  Key('Project', 'ObjectOutput', FOptions.ObjectOutput, New.ObjectOutput);
  Key('Project', 'LogOutput', FOptions.LogOutput, New.LogOutput);
  Flag('Project', 'LogOutputEnabled', FOptions.LogOutputEnabled, New.LogOutputEnabled);
  Flag('Project', 'OverrideOutput', FOptions.OverrideOutput, New.OverrideOutput);
  Key('Project', 'OverrideOutputName', FOptions.OverridenOutput, New.OverridenOutput);
  Flag('Project', 'UseCustomMakefile', FOptions.UseCustomMakefile, New.UseCustomMakefile);
  Key('Project', 'CustomMakefile', FOptions.CustomMakefile, New.CustomMakefile);
  Flag('Project', 'IncludeVersionInfo', FOptions.IncludeVersionInfo, New.IncludeVersionInfo);
  with FOptions.VersionInfo do begin
    Number('Major', Major, New.VersionInfo.Major);
    Number('Minor', Minor, New.VersionInfo.Minor);
    Number('Release', Release, New.VersionInfo.Release);
    Number('Build', Build, New.VersionInfo.Build);
    Number('LanguageID', LanguageID, New.VersionInfo.LanguageID);
    Number('CharsetID', CharsetID, New.VersionInfo.CharsetID);
    Key('VersionInfo', 'CompanyName', CompanyName, New.VersionInfo.CompanyName);
    Key('VersionInfo', 'FileVersion', FileVersion, New.VersionInfo.FileVersion);
    Key('VersionInfo', 'FileDescription', FileDescription, New.VersionInfo.FileDescription);
    Key('VersionInfo', 'InternalName', InternalName, New.VersionInfo.InternalName);
    Key('VersionInfo', 'LegalCopyright', LegalCopyright, New.VersionInfo.LegalCopyright);
    Key('VersionInfo', 'LegalTrademarks', LegalTrademarks, New.VersionInfo.LegalTrademarks);
    Key('VersionInfo', 'OriginalFilename', OriginalFilename, New.VersionInfo.OriginalFilename);
    Key('VersionInfo', 'ProductName', ProductName, New.VersionInfo.ProductName);
    Key('VersionInfo', 'ProductVersion', ProductVersion, New.VersionInfo.ProductVersion);
    Flag('VersionInfo', 'AutoIncBuildNr', AutoIncBuildNr, New.VersionInfo.AutoIncBuildNr);
    Flag('VersionInfo', 'SyncProduct', SyncProduct, New.VersionInfo.SyncProduct);
  end;
  for U in NewUnits do begin
    Old := Default(TUnitInfo);
    for Old in FUnits do if Old.Section = U.Section then Break;
    if Old.Section <> U.Section then raise Exception.Create('Unknown project unit.');
    Flag('Unit' + IntToStr(U.Section), 'Compile', Old.Compile, U.Compile);
    Flag('Unit' + IntToStr(U.Section), 'CompileCpp', Old.Cpp, U.Cpp);
    Flag('Unit' + IntToStr(U.Section), 'Link', Old.Link, U.Link);
    Key('Unit' + IntToStr(U.Section), 'Priority', IntToStr(Old.Priority), IntToStr(U.Priority));
    Flag('Unit' + IntToStr(U.Section), 'OverrideBuildCmd', Old.OverrideBuild, U.OverrideBuild);
    Key('Unit' + IntToStr(U.Section), 'BuildCmd', Old.BuildCmd, U.BuildCmd);
  end;
  if Data = FOriginal then Exit;
  WriteRaw(Data);
  Load;
end;
procedure TDevProject.SaveRunSettings(const Arguments, Host: String);
var Data: String;
begin
  Data := FOriginal;
  if Arguments <> FOptions.CmdLineArgs then SetProjectKey(Data, 'CommandLine', Arguments);
  if Host <> FOptions.HostApplication then SetProjectKey(Data, 'HostApplication', Host);
  if Data <> FOriginal then WriteRaw(Data);
  FOptions.CmdLineArgs := Arguments;
  FOptions.HostApplication := Host;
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
    // Keep quotes: ';'-separated lists quote each path with spaces, so a value can start and end with '"'.
    Ini.Options := Ini.Options - [ifoStripQuotes];
    Count := Ini.ReadInteger('Project', 'UnitCount', 0);
    if (Count < 1) or (Count > 100000) then raise Exception.Create('Invalid project unit count.');
    FOptions.Ver := Ini.ReadInteger('Project', 'Ver', 2);
    FOptions.typ := Ini.ReadInteger('Project', 'Type', dptCon);
    FOptions.CompilerCmd := Option('Compiler');
    FOptions.CppCompilerCmd := Option('CppCompiler');
    FOptions.LinkerCmd := Option('Linker');
    FOptions.CmdLineArgs := Option('CommandLine');
    FOptions.useGPP := Ini.ReadBool('Project', 'IsCpp', True);
    FOptions.Includes.StrictDelimiter := False; // TStrings.DelimitedText as Project.pas reads it: quoted, ';'-separated
    FOptions.Includes.DelimitedText := Option('Includes');
    FOptions.Libs.StrictDelimiter := False; // TStrings.DelimitedText as Project.pas reads it: quoted, ';'-separated
    FOptions.Libs.DelimitedText := Option('Libs');
    FOptions.Objfiles.StrictDelimiter := False; // TStrings.DelimitedText as Project.pas reads it: quoted, ';'-separated
    FOptions.Objfiles.DelimitedText := Option('ObjFiles');
    FOptions.ExeOutput := Option('ExeOutput');
    FOptions.ObjectOutput := Option('ObjectOutput');
    FOptions.UseCustomMakefile := Ini.ReadBool('Project', 'UseCustomMakefile', False);
    FOptions.CustomMakefile := Option('CustomMakefile');
    FOptions.CompilerOptions := TCompilerOptionsValues.FromString(Option('CompilerSettings'));
    FName := Ini.ReadString('Project', 'Name', ChangeFileExt(ExtractFileName(FFile), ''));
    FOptions.Icon := Ini.ReadString('Project', 'Icon', '');
    FOptions.PrivateResource := Ini.ReadString('Project', 'PrivateResource', '');
    FOptions.ResourceIncludes.StrictDelimiter := False; // TStrings.DelimitedText as Project.pas reads it: quoted, ';'-separated
    FOptions.ResourceIncludes.DelimitedText := Ini.ReadString('Project', 'ResourceIncludes', '');
    FOptions.HostApplication := Ini.ReadString('Project', 'HostApplication', '');
    FOptions.MakeIncludes.StrictDelimiter := False;
    FOptions.MakeIncludes.DelimitedText := Ini.ReadString('Project', 'MakeIncludes', '');
    FOptions.LogOutput := Ini.ReadString('Project', 'LogOutput', '');
    FOptions.LogOutputEnabled := Ini.ReadBool('Project', 'LogOutputEnabled', False);
    FOptions.IncludeVersionInfo := Ini.ReadBool('Project', 'IncludeVersionInfo', False);
    FOptions.SupportXPThemes := Ini.ReadBool('Project', 'SupportXPThemes', False);
    FOptions.OverrideOutput := Ini.ReadBool('Project', 'OverrideOutput', False);
    FOptions.OverridenOutput := Ini.ReadString('Project', 'OverrideOutputName', '');
    // TProject.GetExecutableName
    case FOptions.typ of
      dptStat: OutputName := ChangeFileExt(ExtractFileName(FFile), '.a');
      dptDyn: OutputName := ChangeFileExt(ExtractFileName(FFile), '.dll');
    else OutputName := ChangeFileExt(ExtractFileName(FFile), '.exe');
    end;
    if FOptions.OverrideOutput and (FOptions.OverridenOutput <> '') then OutputName := FOptions.OverridenOutput;
    FTarget := Resolve(TPath.Combine(FOptions.ExeOutput, OutputName));
    with FOptions.VersionInfo do begin
      Major := Ini.ReadInteger('VersionInfo', 'Major', 0);
      Minor := Ini.ReadInteger('VersionInfo', 'Minor', 1);
      Release := Ini.ReadInteger('VersionInfo', 'Release', 1);
      Build := Ini.ReadInteger('VersionInfo', 'Build', 1);
      LanguageID := Ini.ReadInteger('VersionInfo', 'LanguageID', $0409);
      CharsetID := Ini.ReadInteger('VersionInfo', 'CharsetID', $04E4);
      CompanyName := Ini.ReadString('VersionInfo', 'CompanyName', '');
      FileVersion := Ini.ReadString('VersionInfo', 'FileVersion', '0.1');
      FileDescription := Ini.ReadString('VersionInfo', 'FileDescription', 'Developed using the Embarcadero Dev-C++ IDE');
      InternalName := Ini.ReadString('VersionInfo', 'InternalName', '');
      LegalCopyright := Ini.ReadString('VersionInfo', 'LegalCopyright', '');
      LegalTrademarks := Ini.ReadString('VersionInfo', 'LegalTrademarks', '');
      OriginalFilename := Ini.ReadString('VersionInfo', 'OriginalFilename', ExtractFileName(FTarget));
      ProductName := Ini.ReadString('VersionInfo', 'ProductName', FName);
      ProductVersion := Ini.ReadString('VersionInfo', 'ProductVersion', '0.1.1.1');
      AutoIncBuildNr := Ini.ReadBool('VersionInfo', 'AutoIncBuildNr', False);
      SyncProduct := Ini.ReadBool('VersionInfo', 'SyncProduct', False);
    end;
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
      U.Section := I + 1;
      U.BuildCmd := Ini.ReadString(Section, 'BuildCmd', '');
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

function TDevProject.ResourceUnits: TArray<String>;
var U: TUnitInfo;
begin
  Result := nil;
  for U in FUnits do
    if U.Compile and SameText(ExtractFileExt(U.Path), '.rc') then Result := Result + [U.Path];
end;

// Write Text only when it differs, like BuildPrivateResource, so unchanged builds keep timestamps.
procedure WriteIfChanged(const Path: String; Lines: TStringList);
begin
  if FileExists(Path) and (TFile.ReadAllText(Path) = Lines.Text) then Exit;
  Lines.SaveToFile(Path);
end;

function TDevProject.WritePrivateResource: String;
var
  R: TStringList;
  Res, Icon, Def, Manifest: String;
  S: String;
  Units: TArray<String>;
begin
  Result := '';
  Units := ResourceUnits;
  Manifest := FTarget + '.Manifest';
  if (Length(Units) = 0) and not FOptions.SupportXPThemes and not FOptions.IncludeVersionInfo and
     (FOptions.Icon = '') then Exit;
  if FOptions.PrivateResource <> '' then begin
    Res := Resolve(FOptions.PrivateResource);
    if SameFileName(ChangeFileExt(Res, '.dev'), FFile) then Res := ChangeFileExt(FFile, '_private.rc');
  end else
    Res := ChangeFileExt(FFile, '_private.rc');
  Res := Resolve(StringReplace(ExtractRelativePath(IncludeTrailingPathDelimiter(FRoot), Res), ' ', '_', [rfReplaceAll]));
  R := TStringList.Create;
  try
    R.Add('/* THIS FILE WILL BE OVERWRITTEN BY DEV-C++ */');
    R.Add('/* DO NOT EDIT! */');
    R.Add('');
    if FOptions.IncludeVersionInfo then begin
      R.Add('#include <windows.h> // include for version info constants');
      R.Add('');
    end;
    for S in Units do
      R.Add('#include "' + StringReplace(ExtractRelativePath(IncludeTrailingPathDelimiter(FRoot), S), '\', '/', [rfReplaceAll]) + '"');
    if FOptions.Icon <> '' then begin
      Icon := Resolve(FOptions.Icon);
      if FileExists(Icon) then begin
        R.Add('');
        R.Add('A ICON "' + StringReplace(ExtractRelativePath(IncludeTrailingPathDelimiter(FRoot), Icon), '\', '/', [rfReplaceAll]) + '"');
      end;
    end;
    if FOptions.SupportXPThemes then begin
      R.Add('');
      R.Add('//');
      R.Add('// SUPPORT FOR WINDOWS XP THEMES:');
      R.Add('// THIS WILL MAKE THE PROGRAM USE THE COMMON CONTROLS');
      R.Add('// LIBRARY VERSION 6.0 (IF IT IS AVAILABLE)');
      R.Add('//');
      R.Add('1 24 "' + StringReplace(ExtractRelativePath(IncludeTrailingPathDelimiter(FRoot), Manifest), '\', '/', [rfReplaceAll]) + '"');
    end;
    if FOptions.IncludeVersionInfo then with FOptions.VersionInfo do begin
      R.Add('');
      R.Add('//');
      R.Add('// TO CHANGE VERSION INFORMATION, EDIT PROJECT OPTIONS...');
      R.Add('//');
      R.Add('1 VERSIONINFO');
      R.Add('FILEVERSION ' + Format('%d,%d,%d,%d', [Major, Minor, Release, Build]));
      R.Add('PRODUCTVERSION ' + Format('%d,%d,%d,%d', [Major, Minor, Release, Build]));
      case FOptions.typ of
        dptStat: R.Add('FILETYPE VFT_STATIC_LIB');
        dptDyn: R.Add('FILETYPE VFT_DLL');
      else R.Add('FILETYPE VFT_APP');
      end;
      R.Add('{');
      R.Add('  BLOCK "StringFileInfo"');
      R.Add('  {');
      R.Add('    BLOCK "' + Format('%4.4x%4.4x', [LanguageID, CharsetID]) + '"');
      R.Add('    {');
      R.Add('      VALUE "CompanyName", "' + CompanyName + '"');
      R.Add('      VALUE "FileVersion", "' + FileVersion + '"');
      R.Add('      VALUE "FileDescription", "' + FileDescription + '"');
      R.Add('      VALUE "InternalName", "' + InternalName + '"');
      R.Add('      VALUE "LegalCopyright", "' + LegalCopyright + '"');
      R.Add('      VALUE "LegalTrademarks", "' + LegalTrademarks + '"');
      R.Add('      VALUE "OriginalFilename", "' + OriginalFilename + '"');
      R.Add('      VALUE "ProductName", "' + ProductName + '"');
      R.Add('      VALUE "ProductVersion", "' + ProductVersion + '"');
      R.Add('    }');
      R.Add('  }');
      R.Add('  BLOCK "VarFileInfo"');
      R.Add('  {');
      R.Add('    VALUE "Translation", ' + Format('0x%4.4x, %4.4d', [LanguageID, CharsetID]));
      R.Add('  }');
      R.Add('}');
    end;
    if R.Count <= 3 then Exit;
    WriteIfChanged(Res, R);
    Result := Res;
    if FOptions.SupportXPThemes then begin
      R.Clear;
      R.Add('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>');
      R.Add('<assembly');
      R.Add('  xmlns="urn:schemas-microsoft-com:asm.v1"');
      R.Add('  manifestVersion="1.0">');
      R.Add('<assemblyIdentity');
      R.Add('    name="DevCpp.Apps.' + StringReplace(FName, ' ', '_', [rfReplaceAll]) + '"');
      R.Add('    processorArchitecture="*"');
      R.Add('    version="1.0.0.0"');
      R.Add('    type="win32"/>');
      R.Add('<description>' + FName + '</description>');
      R.Add('<dependency>');
      R.Add('    <dependentAssembly>');
      R.Add('        <assemblyIdentity');
      R.Add('            type="win32"');
      R.Add('            name="Microsoft.Windows.Common-Controls"');
      R.Add('            version="6.0.0.0"');
      R.Add('            processorArchitecture="*"');
      R.Add('            publicKeyToken="6595b64144ccf1df"');
      R.Add('            language="*"');
      R.Add('        />');
      R.Add('    </dependentAssembly>');
      R.Add('</dependency>');
      R.Add('</assembly>');
      ForceDirectories(ExtractFileDir(Manifest));
      WriteIfChanged(Manifest, R);
    end else if FileExists(Manifest) then
      SysUtils.DeleteFile(Manifest);
    Res := ChangeFileExt(Res, '.h');
    Def := StringReplace(ExtractFileName(UpperCase(Res)), '.', '_', [rfReplaceAll]);
    R.Clear;
    R.Add('/* THIS FILE WILL BE OVERWRITTEN BY DEV-C++ */');
    R.Add('/* DO NOT EDIT ! */');
    R.Add('');
    R.Add('#ifndef ' + Def);
    R.Add('#define ' + Def);
    R.Add('');
    R.Add('/* VERSION DEFINITIONS */');
    with FOptions.VersionInfo do begin
      R.Add('#define VER_STRING'#9 + Format('"%d.%d.%d.%d"', [Major, Minor, Release, Build]));
      R.Add('#define VER_MAJOR'#9 + IntToStr(Major));
      R.Add('#define VER_MINOR'#9 + IntToStr(Minor));
      R.Add('#define VER_RELEASE'#9 + IntToStr(Release));
      R.Add('#define VER_BUILD'#9 + IntToStr(Build));
      R.Add('#define COMPANY_NAME'#9'"' + CompanyName + '"');
      R.Add('#define FILE_VERSION'#9'"' + FileVersion + '"');
      R.Add('#define FILE_DESCRIPTION'#9'"' + FileDescription + '"');
      R.Add('#define INTERNAL_NAME'#9'"' + InternalName + '"');
      R.Add('#define LEGAL_COPYRIGHT'#9'"' + LegalCopyright + '"');
      R.Add('#define LEGAL_TRADEMARKS'#9'"' + LegalTrademarks + '"');
      R.Add('#define ORIGINAL_FILENAME'#9'"' + OriginalFilename + '"');
      R.Add('#define PRODUCT_NAME'#9'"' + ProductName + '"');
      R.Add('#define PRODUCT_VERSION'#9'"' + ProductVersion + '"');
    end;
    R.Add('');
    R.Add('#endif /*' + Def + '*/');
    WriteIfChanged(Res, R);
  finally R.Free end;
end;

procedure TDevProject.RunCommand(out Exe, Args, Dir: String);
begin
  Args := FOptions.CmdLineArgs;
  Dir := FRoot;
  case FOptions.typ of
    dptStat: raise Exception.Create('Project is not executable');
    dptDyn: begin
      if FOptions.HostApplication = '' then
        raise Exception.Create('No host application was provided. You can set it in Execute > Parameters.');
      Exe := Resolve(FOptions.HostApplication);
      if not FileExists(Exe) then
        raise Exception.Create('Host application not found! You can change it in Execute > Parameters.');
      Dir := ExtractFileDir(Exe);
    end;
  else Exe := FTarget;
  end;
end;

procedure TDevProject.Plan(Profile: TdevCompilerSet; Commands, Log: TStrings; Debug: Boolean);
var
  Manifest, CFlags, LibFlags, ObjDir, Link, S, Driver, Flags, DB, Err, Rc, Res, Tool, Objects, LibBase: String;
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
  if FOptions.typ = dptDyn then Link := Link + ' -shared';
  Objects := '';
  ForceDirectories(ExtractFileDir(FTarget));
  ObjDir := FOptions.ObjectOutput;
  if ObjDir = '' then ObjDir := 'build\lapis-' + VcpkgCompilerKey(Profile);
  ObjDir := Resolve(ObjDir);
  ForceDirectories(ObjDir);
  Entries := nil;
  for U in FUnits do begin
    if not U.Compile then Continue;
    if U.OverrideBuild then raise Exception.Create('Custom unit build commands are not yet supported.');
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
    if U.Link then Objects := Objects + ' ' + Quote(Cmd.Output);
  end;
  if Length(Entries) = 0 then raise Exception.Create('No compilable source in project.');
  // Private resource (Compiler.WriteMakeObjFilesRules): windres -i <project>_private.rc -O coff.
  Rc := WritePrivateResource;
  if (Rc <> '') and not Settings.Assembly then begin
    Tool := IncludeTrailingPathDelimiter(Profile.BinDir[0]) + 'windres.exe';
    if not FileExists(Tool) then raise Exception.Create('windres.exe is missing from ' + Profile.BinDir[0]);
    if Settings.SyntaxOnly then Res := 'nul'
    else Res := IncludeTrailingPathDelimiter(ObjDir) + ChangeFileExt(ExtractFileName(Rc), '.res');
    S := Quote(Tool) + ' -i ' + Quote(Rc);
    if StartsText('i686', Profile.DumpMachine) or StartsText('i386', Profile.DumpMachine) then S := S + ' -F pe-i386';
    S := S + ' --input-format=rc -o ' + Quote(Res) + ' -O coff';
    for Flags in FOptions.ResourceIncludes do
      if Trim(Flags) <> '' then S := S + ' --include-dir ' + Quote(Resolve(Trim(Flags)));
    Commands.Add(S);
    if not Settings.SyntaxOnly and (FOptions.typ <> dptStat) then Objects := Objects + ' ' + Quote(Res);
  end;
  for S in FOptions.Objfiles do Objects := Objects + ' ' + Quote(Resolve(S));
  if not Settings.SyntaxOnly and not Settings.Assembly then
    if FOptions.typ = dptStat then begin
      // CreateStaticMakeFile: ar r $(BIN) $(LINKOBJ). Start from an empty archive so removed units do not linger.
      Tool := IncludeTrailingPathDelimiter(Profile.BinDir[0]) + 'ar.exe';
      if not FileExists(Tool) then raise Exception.Create('ar.exe is missing from ' + Profile.BinDir[0]);
      if FileExists(FTarget) and not SysUtils.DeleteFile(FTarget) then RaiseLastOSError;
      Commands.Add(Quote(Tool) + ' r ' + Quote(FTarget) + Objects);
    end else begin
      for S in FOptions.Libs do Link := Link + ' -L' + Quote(Resolve(S));
      Link := Link + Objects + ' -o ' + Quote(FTarget) + ' ' + FOptions.LinkerCmd + Settings.Link + ' ' + LibFlags;
      if FOptions.typ = dptDyn then begin
        // CreateDynamicMakeFile: lib<name>.def and lib<name>.a next to the DLL.
        LibBase := ExtractFilePath(FTarget) + 'lib' + ExtractFileName(FTarget);
        Link := Link + ' -Wl,--output-def,' + Quote(ChangeFileExt(LibBase, '.def')) + ',--out-implib,' +
          Quote(ChangeFileExt(LibBase, '.a'));
        // lld (llvm-mingw) has no --add-stdcall-alias; it only matters for 32-bit stdcall exports.
        if not Profile.IsClang then Link := Link + ',--add-stdcall-alias';
      end;
      Commands.Add(Link);
    end;
  case WriteCompileCommands(FRoot, Entries, DB, Err) of
    ccrWritten, ccrUnchanged: Log.Add('Compilation database: ' + DB);
    ccrForeignFileKept: Log.Add('Kept foreign compilation database: ' + DB);
    ccrError: Log.Add('Compilation database error: ' + Err);
  end;
end;

end.
