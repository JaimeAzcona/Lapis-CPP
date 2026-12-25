// SPDX-License-Identifier: GPL-2.0-or-later
// Template reader and new-project writer based on Templates.pas,
// TProject.AssignTemplate and TProject.SaveOptions.
// Copyright (c) 2004 Bloodshed Software and Lapis++ contributors.
unit ProjectTemplates;

{$mode delphi}{$H+}

interface

uses Classes, SysUtils;

type
  TProjectTemplate = record
    FileName, Name, Description, Category: String;
    ProjectType, UnitCount: Integer;
  end;

// Templates folder next to the executable, or the repository's for development builds.
function TemplateDirectory: String;
// All *.template files with at least one unit, ordered by file name like the Delphi dialog.
function ListTemplates(const Dir: String): TArray<TProjectTemplate>;
// Writes the template's units next to DevFile and then DevFile itself. Existing unit files are
// never replaced: if any exists, nothing is written and an exception lists them. An existing
// DevFile is replaced atomically; the caller's save dialog must have asked first. Created
// receives the written files, the project file last.
procedure CreateProjectFromTemplate(const Template, DevFile, ProjectName: String; UseCpp: Boolean;
  const CompilerSettings: String; Created: TStrings);

implementation

uses Windows, IniFiles, StrUtils, FpcFiles;

const
  VersionText: array[0..8] of String = ('CompanyName', 'FileVersion', 'FileDescription',
    'InternalName', 'LegalCopyright', 'LegalTrademarks', 'OriginalFilename', 'ProductName',
    'ProductVersion');

function TemplateDirectory: String;
begin
  Result := ExtractFilePath(ParamStr(0)) + 'Templates';
  if not DirectoryExists(Result) then
    Result := ExpandFileName(ExtractFilePath(ParamStr(0)) + '..\..\..\Templates');
  Result := IncludeTrailingPathDelimiter(Result);
end;

function ReadTemplate(const Path: String; out T: TProjectTemplate): Boolean;
var Ini: TMemIniFile;
begin
  Ini := TMemIniFile.Create(Path);
  try
    T.FileName := Path;
    T.Name := Ini.ReadString('Template', 'Name', ChangeFileExt(ExtractFileName(Path), ''));
    T.Description := Ini.ReadString('Template', 'Description', '');
    T.Category := Ini.ReadString('Template', 'Category', '');
    if T.Category = '' then T.Category := Ini.ReadString('Template', 'Catagory', '');
    T.ProjectType := Ini.ReadInteger('Project', 'Type', 0);
    T.UnitCount := Ini.ReadInteger('Project', 'UnitCount', 0);
    // Old-format (Ver <= 0) templates carry no unit list; none ship with Lapis++.
    Result := (Ini.ReadInteger('Template', 'Ver', 2) > 0) and (T.UnitCount > 0);
  finally Ini.Free end;
end;

function ListTemplates(const Dir: String): TArray<TProjectTemplate>;
var Files: TStringList; S: String; T: TProjectTemplate;
begin
  Result := nil;
  Files := TStringList.Create;
  try
    for S in TDirectory.GetFiles(Dir, '*.template') do Files.Add(S);
    Files.Sort;
    for S in Files do
      if ReadTemplate(S, T) then Result := Result + [T];
  finally Files.Free end;
end;

function TemplateText(const Dir, Value: String): RawByteString;
var Path: String; Data: TBytes;
begin
  Result := '';
  if Value = '' then Exit;
  Path := Dir + Value;
  if FileExists(Path) then begin
    Data := TFile.ReadAllBytes(Path);
    SetLength(Result, Length(Data));
    if Length(Data) > 0 then Move(Data[0], Result[1], Length(Data));
  end else
    // Like AssignTemplate: a value that names no file is the unit text itself.
    Result := StringReplace(Value, '#13#10', #13#10, [rfReplaceAll]);
end;

procedure WriteNew(const Path: String; const Data: RawByteString);
var H: THandle; Written: DWORD;
begin
  H := CreateFileW(PWideChar(UTF8Decode(Path)), GENERIC_WRITE, 0, nil, CREATE_NEW,
    FILE_ATTRIBUTE_NORMAL, 0);
  if H = INVALID_HANDLE_VALUE then RaiseLastOSError;
  try
    try
      if Length(Data) > 0 then begin
        if not WriteFile(H, Data[1], Length(Data), Written, nil) then RaiseLastOSError;
        if Written <> DWORD(Length(Data)) then raise EWriteError.Create('Incomplete write to ' + Path);
      end;
    finally CloseHandle(H) end;
  except
    // CREATE_NEW succeeded, but this unit is not in the caller's rollback list yet.
    SysUtils.DeleteFile(Path);
    raise;
  end;
end;

procedure CreateProjectFromTemplate(const Template, DevFile, ProjectName: String; UseCpp: Boolean;
  const CompilerSettings: String; Created: TStrings);
var
  Ini: TMemIniFile;
  Dir, TemplateDir, Section, Name, Text, Tmp, Conflicts: String;
  Names, Dev, Written: TStringList;
  Texts: array of RawByteString;
  I, J, Count: Integer;
  Id: TGUID;
  procedure Add(const Key, Value: String);
  begin
    Dev.Add(Key + '=' + Value);
  end;
  function Flag(B: Boolean): String;
  begin
    Result := IntToStr(Ord(B));
  end;
begin
  if not SameText(ExtractFileExt(DevFile), '.dev') then raise Exception.Create('A project file must end in .dev.');
  if (Pos(#13, ProjectName) > 0) or (Pos(#10, ProjectName) > 0) then
    raise Exception.Create('The project name must be on one line.');
  Dir := IncludeTrailingPathDelimiter(ExtractFileDir(ExpandFileName(DevFile)));
  TemplateDir := IncludeTrailingPathDelimiter(ExtractFileDir(ExpandFileName(Template)));
  Names := TStringList.Create;
  Dev := TStringList.Create;
  Written := TStringList.Create;
  Texts := nil;
  try
  Ini := TMemIniFile.Create(Template);
  try
    if Ini.ReadInteger('Template', 'Ver', 2) <= 0 then raise Exception.Create('Old-format templates are not supported.');
    Count := Ini.ReadInteger('Project', 'UnitCount', 0);
    if (Count < 1) or (Count > 1000) then raise Exception.Create('The template has no units.');
    for I := 0 to Count - 1 do begin
      Section := 'Unit' + IntToStr(I);
      Name := Ini.ReadString(Section, 'CName', '');
      if UseCpp then begin
        Name := Ini.ReadString(Section, 'CppName', Name);
        if Name = '' then Name := Ini.ReadString(Section, 'CName', '');
        Text := Ini.ReadString(Section, 'Cpp', '');
        if Text = '' then Text := Ini.ReadString(Section, 'C', '');
      end else
        Text := Ini.ReadString(Section, 'C', '');
      // Delphi names a blank unit "UntitledN" and asks for a name when saving. Files are written
      // now, so a blank unit becomes main.c or main.cpp (main2.c ... when taken).
      if Name = '' then begin
        Name := 'main';
        J := 1;
        while Names.IndexOf(Name + IfThen(UseCpp, '.cpp', '.c')) >= 0 do begin
          Inc(J);
          Name := 'main' + IntToStr(J);
        end;
        Name := Name + IfThen(UseCpp, '.cpp', '.c');
      end;
      if (ExtractFileName(Name) <> Name) or (Pos(':', Name) > 0) then
        raise Exception.Create('Template unit names must be plain file names: ' + Name);
      if SameFileName(Name, ExtractFileName(DevFile)) then
        raise Exception.Create('A template unit has the same name as the project file: ' + Name);
      if Names.IndexOf(Name) >= 0 then raise Exception.Create('Duplicate template unit ' + Name);
      Names.Add(Name);
      Texts := Texts + [TemplateText(TemplateDir, Text)];
    end;
    Conflicts := '';
    for Name in Names do
      if FileExists(Dir + Name) or DirectoryExists(Dir + Name) then
        Conflicts := Conflicts + LineEnding + Dir + Name;
    if Conflicts <> '' then
      raise Exception.Create('These files already exist. Choose an empty folder or another name:' + Conflicts);

    Dev.Add('[Project]');
    Add('FileName', ExtractFileName(DevFile));
    Add('Name', ProjectName);
    Add('Type', IntToStr(Ini.ReadInteger('Project', 'Type', 0)));
    Add('Ver', '2');
    Add('ObjFiles', Ini.ReadString('Project', 'ObjFiles', ''));
    Add('Includes', Ini.ReadString('Project', 'Includes', ''));
    Add('Libs', Ini.ReadString('Project', 'Libs', ''));
    Add('PrivateResource', '');
    Add('ResourceIncludes', Ini.ReadString('Project', 'ResourceIncludes', ''));
    Add('MakeIncludes', '');
    Add('Compiler', Ini.ReadString('Project', 'Compiler', ''));
    Add('CppCompiler', Ini.ReadString('Project', 'CppCompiler', ''));
    Add('Linker', Ini.ReadString('Project', 'Linker', ''));
    Add('IsCpp', Flag(UseCpp));
    Add('Icon', '');
    Add('ExeOutput', Ini.ReadString('Project', 'ExeOutput', ''));
    Add('ObjectOutput', Ini.ReadString('Project', 'ObjectOutput', ''));
    Add('LogOutput', Ini.ReadString('Project', 'LogOutput', ''));
    Add('LogOutputEnabled', '0');
    Add('OverrideOutput', '0');
    Add('OverrideOutputName', ChangeFileExt(ExtractFileName(DevFile), '.exe'));
    Add('HostApplication', '');
    Add('UseCustomMakefile', '0');
    Add('CustomMakefile', '');
    Add('CommandLine', '');
    Add('Folders', '');
    Add('IncludeVersionInfo', Flag(Ini.ReadBool('Project', 'IncludeVersionInfo', False)));
    Add('SupportXPThemes', Flag(Ini.ReadBool('Project', 'SupportXPThemes', False)));
    Add('CompilerSet', '0');
    Add('CompilerSettings', CompilerSettings);
    Add('UnitCount', IntToStr(Names.Count));
    Dev.Add('');
    Dev.Add('[VersionInfo]');
    Add('Major', '1');
    Add('Minor', '0');
    Add('Release', '0');
    Add('Build', '0');
    Add('LanguageID', '1033');
    Add('CharsetID', '1252');
    for Name in VersionText do Add(Name, '');
    Add('AutoIncBuildNr', '0');
    Add('SyncProduct', '1');
    for I := 0 to Names.Count - 1 do begin
      Dev.Add('');
      Dev.Add('[Unit' + IntToStr(I + 1) + ']');
      Add('FileName', Names[I]);
      Add('CompileCpp', Flag(UseCpp));
      Add('Folder', '');
      Add('Compile', '1');
      Add('Link', '1');
      Add('Priority', '1000');
      Add('OverrideBuildCmd', '0');
      Add('BuildCmd', '');
    end;
  finally Ini.Free end;

  try
    for I := 0 to Names.Count - 1 do begin
      WriteNew(Dir + Names[I], Texts[I]);
      Written.Add(Dir + Names[I]);
    end;
    CreateGUID(Id);
    Tmp := DevFile + GUIDToString(Id) + '.tmp';
    try
      Dev.LineBreak := #13#10;
      WriteNew(Tmp, Dev.Text);
      if not MoveFileExW(PWideChar(UTF8Decode(Tmp)), PWideChar(UTF8Decode(DevFile)),
        MOVEFILE_REPLACE_EXISTING or $8 {write through}) then RaiseLastOSError;
    finally
      if FileExists(Tmp) then SysUtils.DeleteFile(Tmp);
    end;
  except
    // Remove only the units this call wrote. The checks above ensure none existed before.
    for Name in Written do SysUtils.DeleteFile(Name);
    raise;
  end;
  Written.Add(ExpandFileName(DevFile));
  Created.AddStrings(Written);
  finally
    Names.Free;
    Dev.Free;
    Written.Free;
  end;
end;

end.
