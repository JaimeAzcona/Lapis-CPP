{
    This file is part of Lapis++ (a modernised Dev-C++).

    Lapis++ is free software; you can redistribute it and/or modify
    it under the terms of the GNU General Public License as published by
    the Free Software Foundation; either version 2 of the License, or
    (at your option) any later version.

    Lapis++ is distributed in the hope that it will be useful,
    but WITHOUT ANY WARRANTY; without even the implied warranty of
    MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
    GNU General Public License for more details.
}

// CMake projects: a file that is not part of a .dev project, but lies in a folder tree with a
// CMakeLists.txt, is built with CMake instead of being compiled on its own. This unit has no UI and
// no state: finding the project, the tools and the build folder, and reading what CMake wrote
// (the File API reply and compile_commands.json).
unit CMakeSupport;
{$IFDEF FPC}{$mode delphi}{$H+}{$ENDIF}

interface

uses
  {$IFDEF FPC}SysUtils, CompilerProfile;{$ELSE}System.SysUtils, devCFG;{$ENDIF}

type
  TCMakeExecutable = record
    Name: String;
    Path: String; // full path of the .exe
    Sources: TArray<String>; // full paths
  end;

// The top-level CMake source folder for FileName, or '' if there is none. Starting at the file's
// folder and going up, the nearest CMakeLists.txt that declares project() is taken; while the folder
// above also has a CMakeLists.txt with project(), that one is taken instead (sub-projects).
function FindCMakeRoot(const FileName: String): String;

// Full path of a tool (cmake.exe, ninja.exe): Configured if it exists, else the compiler set's bin
// folders, else PATH. '' if not found.
function FindCMakeTool(const ExeName, Configured: String; ASet: TdevCompilerSet): String;

// Lapis++ vcpkg (manifest mode): the vcpkg root folder (has vcpkg.exe and
// scripts\buildsystems\vcpkg.cmake), with a trailing backslash. Looked for in Configured, then
// %VCPKG_ROOT%, then <IDE folder>\vcpkg and <IDE folder>\third_party\vcpkg. '' if none.
function FindVcpkgRoot(const Configured: String): String;
// True if Dir is a vcpkg root (vcpkg.exe and scripts\buildsystems\vcpkg.cmake)
function IsVcpkgRoot(const Dir: String): Boolean;

// The vcpkg triplet matching a compiler set: x64-mingw-static, or x86-mingw-static for 32-bit sets.
function VcpkgTriplet(ASet: TdevCompilerSet): String;

// The executable CMake built from SourceFile: the target that lists it, else the first executable
// target; '' if there is no File API reply or no executable target.
function CMakeExecutableFor(const BuildDir, SourceFile: String): String;

// A value from BuildDir\CMakeCache.txt, e.g. CMAKE_TOOLCHAIN_FILE; '' if absent.
function CMakeCacheValue(const BuildDir, Name: String): String;

// <Root>\build\lapis-<set name>: one build folder per compiler set, so switching sets never mixes
// object files or confuses CMake's cache.
function CMakeBuildDir(const Root: String; ASet: TdevCompilerSet): String;

// Asks CMake (File API) to describe its targets in BuildDir at the next configure.
// Returns False if the query file was missing (a configure is needed to get the reply).
function CMakeEnsureFileApiQuery(const BuildDir: String): Boolean;

// Executable targets from the newest File API reply in BuildDir; False if there is no reply.
function CMakeReadExecutables(const BuildDir: String; out Exes: TArray<TCMakeExecutable>): Boolean;

// The compile command CMake uses for FileName (BuildDir\compile_commands.json). For a file with no
// entry (a header), the command of a source file in the same folder, else of the first entry, with
// the file name replaced. False if there is no database.
function CMakeCompileCommandFor(const BuildDir, FileName: String; out Directory: String;
  out Arguments: TArray<String>): Boolean;

function SameFilePath(const A, B: String): Boolean;

implementation

uses
  {$IFDEF FPC}
  Windows, Classes, StrUtils, RegExpr, fpjson, FpcFiles, FpcJsonAccess, CompileCommands;
  {$ELSE}
  Winapi.Windows, System.Classes, System.IOUtils, System.JSON, System.RegularExpressions,
  System.Generics.Collections, System.StrUtils, CompileCommands;
  {$ENDIF}

const
  QueryClient = 'client-lapis';

function NormalPath(const Path: String): String;
begin
  Result := ExpandFileName(StringReplace(Path, '/', '\', [rfReplaceAll]));
end;

function SameFilePath(const A, B: String): Boolean;
begin
  Result := SameText(NormalPath(A), NormalPath(B));
end;

function DeclaresProject(const ListsFile: String): Boolean;
var
  Text: String;
begin
  Result := False;
  if not FileExists(ListsFile) then
    Exit;
  try
    Text := TFile.ReadAllText(ListsFile);
  except
    Exit;
  end;
  // project( at the start of a line, ignoring case and spaces; comments are not parsed
  {$IFDEF FPC}
  Result := ExecRegExpr('(?im)^\s*project\s*\(', Text);
  {$ELSE}
  Result := TRegEx.IsMatch(Text, '^\s*project\s*\(', [roIgnoreCase, roMultiLine]);
  {$ENDIF}
end;

function FindCMakeRoot(const FileName: String): String;
var
  Dir, Parent: String;
begin
  Result := '';
  if FileName = '' then
    Exit;
  Dir := ExcludeTrailingPathDelimiter(ExtractFileDir(NormalPath(FileName)));
  // nearest folder that declares a project
  while Dir <> '' do begin
    if DeclaresProject(IncludeTrailingPathDelimiter(Dir) + 'CMakeLists.txt') then
      Break;
    Parent := ExcludeTrailingPathDelimiter(ExtractFileDir(Dir));
    if SameText(Parent, Dir) then
      Exit;
    Dir := Parent;
  end;
  if Dir = '' then
    Exit;
  Result := Dir;
  // climb while the parent is a CMake project too (Dir is then one of its sub-projects)
  while True do begin
    Parent := ExcludeTrailingPathDelimiter(ExtractFileDir(Dir));
    if SameText(Parent, Dir) or not FileExists(IncludeTrailingPathDelimiter(Parent) + 'CMakeLists.txt') then
      Break;
    Dir := Parent;
    if DeclaresProject(IncludeTrailingPathDelimiter(Dir) + 'CMakeLists.txt') then
      Result := Dir;
  end;
end;

function FindCMakeTool(const ExeName, Configured: String; ASet: TdevCompilerSet): String;
var
  I: integer;
  Dir: String;
  PortableDirs: array[0..1] of String;
  Name, Buf: UnicodeString;
  Size, Count: DWORD;
begin
  if (Configured <> '') and FileExists(Configured) then
    Exit(Configured);
  if Assigned(ASet) then
    for I := 0 to ASet.BinDir.Count - 1 do
      if FileExists(IncludeTrailingPathDelimiter(ASet.BinDir[I]) + ExeName) then
        Exit(IncludeTrailingPathDelimiter(ASet.BinDir[I]) + ExeName);
  // the portable package: <IDE folder>\Tools\cmake\bin and <IDE folder>\Tools\ninja
  PortableDirs[0] := 'Tools\cmake\bin\';
  PortableDirs[1] := 'Tools\ninja\';
  for Dir in PortableDirs do
    if FileExists(ExtractFilePath(ParamStr(0)) + Dir + ExeName) then
      Exit(ExtractFilePath(ParamStr(0)) + Dir + ExeName);
  {$IFDEF FPC}Name := UTF8Decode(ExeName);{$ELSE}Name := ExeName;{$ENDIF}
  Size := SearchPathW(nil, PWideChar(Name), nil, 0, nil, nil);
  if Size <> 0 then begin
    SetLength(Buf, Size);
    Count := SearchPathW(nil, PWideChar(Name), nil, Size, PWideChar(Buf), nil);
    if (Count > 0) and (Count < Size) then begin
      SetLength(Buf, Count);
      Exit({$IFDEF FPC}UTF8Encode(Buf){$ELSE}Buf{$ENDIF});
    end;
  end;
  Result := '';
end;

function IsVcpkgRoot(const Dir: String): Boolean;
begin
  Result := (Dir <> '') and FileExists(IncludeTrailingPathDelimiter(Dir) + 'vcpkg.exe') and
    FileExists(IncludeTrailingPathDelimiter(Dir) + 'scripts\buildsystems\vcpkg.cmake');
end;

function FindVcpkgRoot(const Configured: String): String;
var
  Candidates: array[0..3] of String;
  C: String;
begin
  Candidates[0] := Configured;
  // FPC: Windows.GetEnvironmentVariable would otherwise hide the SysUtils function.
  Candidates[1] := {$IFDEF FPC}SysUtils.{$ENDIF}GetEnvironmentVariable('VCPKG_ROOT');
  Candidates[2] := ExtractFilePath(ParamStr(0)) + 'vcpkg';
  Candidates[3] := ExtractFilePath(ParamStr(0)) + 'third_party\vcpkg';
  for C in Candidates do
    if IsVcpkgRoot(C) then
      Exit(IncludeTrailingPathDelimiter(ExpandFileName(C)));
  Result := '';
end;

function VcpkgTriplet(ASet: TdevCompilerSet): String;
begin
  if StartsText('i686', ASet.DumpMachine) or StartsText('i386', ASet.DumpMachine) or SameText('mingw32', ASet.DumpMachine) then
    Result := 'x86-mingw-static'
  else
    Result := 'x64-mingw-static';
end;

function CMakeExecutableFor(const BuildDir, SourceFile: String): String;
var
  Exes: TArray<TCMakeExecutable>;
  I: integer;
  S: String;
begin
  Result := '';
  if not CMakeReadExecutables(BuildDir, Exes) or (Length(Exes) = 0) then
    Exit;
  Result := Exes[0].Path;
  for I := 0 to High(Exes) do
    for S in Exes[I].Sources do
      if SameText(ExpandFileName(S), ExpandFileName(SourceFile)) then
        Exit(Exes[I].Path);
end;

function CMakeCacheValue(const BuildDir, Name: String): String;
var
  Lines: TStringList;
  L: String;
  P: integer;
begin
  Result := '';
  if not FileExists(IncludeTrailingPathDelimiter(BuildDir) + 'CMakeCache.txt') then
    Exit;
  Lines := TStringList.Create;
  try
    try
      Lines.LoadFromFile(IncludeTrailingPathDelimiter(BuildDir) + 'CMakeCache.txt');
    except
      Exit;
    end;
    for L in Lines do
      if StartsText(Name + ':', L) then begin
        P := Pos('=', L);
        if P > 0 then
          Exit(Copy(L, P + 1, MaxInt));
      end;
  finally
    Lines.Free;
  end;
end;

function CMakeBuildDir(const Root: String; ASet: TdevCompilerSet): String;
var
  Name: String;
  I: integer;
begin
  if Assigned(ASet) then
    Name := ASet.Name
  else
    Name := 'default';
  for I := 1 to Length(Name) do
    if not CharInSet(Name[I], ['A'..'Z', 'a'..'z', '0'..'9', '.', '_', '-']) then
      Name[I] := '-';
  Result := IncludeTrailingPathDelimiter(Root) + 'build\lapis-' + Name;
end;

function QueryFile(const BuildDir: String): String;
begin
  Result := IncludeTrailingPathDelimiter(BuildDir) + '.cmake\api\v1\query\' + QueryClient + '\codemodel-v2';
end;

function CMakeEnsureFileApiQuery(const BuildDir: String): Boolean;
var
  F: String;
begin
  F := QueryFile(BuildDir);
  Result := FileExists(F);
  if not Result then begin
    ForceDirectories(ExtractFileDir(F));
    TFile.WriteAllText(F, '');
  end;
end;

function ReadJson(const FileName: String): TJSONValue;
begin
  Result := nil;
  if FileExists(FileName) then
    try
      Result := TJSONObject.ParseJSONValue(TFile.ReadAllText(FileName, TEncoding.UTF8));
    except
      Result := nil;
    end;
end;

function CMakeReadExecutables(const BuildDir: String; out Exes: TArray<TCMakeExecutable>): Boolean;
var
  ReplyDir, CodeModelFile, SourceDir, P: String;
  Indexes: TArray<String>;
  Index, CodeModel, Target: TJSONValue;
  Configs, Targets, Artifacts, Sources: TJSONArray;
  T, A, S, V: TJSONValue;
  Exe: TCMakeExecutable;
  I, J: Integer;
begin
  Result := False;
  Exes := nil;
  ReplyDir := IncludeTrailingPathDelimiter(BuildDir) + '.cmake\api\v1\reply\';
  if not DirectoryExists(ReplyDir) then
    Exit;
  Indexes := TDirectory.GetFiles(ReplyDir, 'index-*.json');
  if Length(Indexes) = 0 then
    Exit;
  {$IFNDEF FPC}TArray.Sort<String>(Indexes);{$ENDIF} // names hold a timestamp: the last one is the newest
  Index := ReadJson(Indexes[High(Indexes)]);
  if not (Index is TJSONObject) then begin
    Index.Free;
    Exit;
  end;
  try
    // reply -> client-lapis -> codemodel-v2 -> jsonFile (names with '-', so no JSON path)
    V := (Index as TJSONObject).GetValue('reply');
    if V is TJSONObject then V := TJSONObject(V).GetValue(QueryClient) else V := nil;
    if V is TJSONObject then V := TJSONObject(V).GetValue('codemodel-v2') else V := nil;
    if not (V is TJSONObject) or not (V.TryGetValue<String>('jsonFile', CodeModelFile)) then
      Exit;
  finally
    Index.Free;
  end;

  CodeModel := ReadJson(ReplyDir + CodeModelFile);
  if not Assigned(CodeModel) then
    Exit;
  try
    if not (CodeModel.TryGetValue<String>('paths.source', SourceDir)) then
      Exit;
    if not (CodeModel.TryGetValue<TJSONArray>('configurations', Configs)) or (Configs.Count = 0) then
      Exit;
    if not (Configs.Items[0].TryGetValue<TJSONArray>('targets', Targets)) then
      Exit;
    Result := True;
    for I := 0 to Targets.Count - 1 do begin
      T := Targets.Items[I];
      Target := ReadJson(ReplyDir + (T.GetValue<String>('jsonFile', '')));
      if not Assigned(Target) then
        Continue;
      try
        if Target.GetValue<String>('type', '') <> 'EXECUTABLE' then
          Continue;
        Exe.Name := Target.GetValue<String>('name', '');
        Exe.Path := '';
        Exe.Sources := nil;
        if Target.TryGetValue<TJSONArray>('artifacts', Artifacts) then
          for J := 0 to Artifacts.Count - 1 do begin
            A := Artifacts.Items[J];
            P := A.GetValue<String>('path', '');
            if SameText(ExtractFileExt(P), '.exe') then begin
              if not TPath.IsPathRooted(P) then
                P := TPath.Combine(BuildDir, P);
              Exe.Path := NormalPath(P);
              Break;
            end;
          end;
        if Target.TryGetValue<TJSONArray>('sources', Sources) then
          for J := 0 to Sources.Count - 1 do begin
            S := Sources.Items[J];
            P := S.GetValue<String>('path', '');
            if not TPath.IsPathRooted(P) then
              P := TPath.Combine(SourceDir, P);
            Exe.Sources := Exe.Sources + [NormalPath(P)];
          end;
        if Exe.Path <> '' then
          Exes := Exes + [Exe];
      finally
        Target.Free;
      end;
    end;
  finally
    CodeModel.Free;
  end;
end;

function EntryArguments(Entry: TJSONValue): TArray<String>;
var
  Args: TJSONArray;
  I: Integer;
  Command: String;
begin
  Result := nil;
  if Entry.TryGetValue<TJSONArray>('arguments', Args) then begin
    for I := 0 to Args.Count - 1 do
      Result := Result + [{$IFDEF FPC}String(Args.Items[I].AsString){$ELSE}Args.Items[I].Value{$ENDIF}];
  end else if Entry.TryGetValue<String>('command', Command) then
    Result := SplitCommandLine(Command);
end;

function CMakeCompileCommandFor(const BuildDir, FileName: String; out Directory: String;
  out Arguments: TArray<String>): Boolean;
var
  Db: TJSONValue;
  Entries: TJSONArray;
  E, Best: TJSONValue;
  EntryFile, EntryDir: String;
  I: integer;
begin
  Result := False;
  Directory := '';
  Arguments := nil;
  Db := ReadJson(IncludeTrailingPathDelimiter(BuildDir) + 'compile_commands.json');
  if not Assigned(Db) then
    Exit;
  try
    if not (Db is TJSONArray) then
      Exit;
    Entries := TJSONArray(Db);
    if Entries.Count = 0 then
      Exit;
    Best := nil;
    for I := 0 to Entries.Count - 1 do begin
      E := Entries.Items[I];
      EntryDir := E.GetValue<String>('directory', '');
      EntryFile := E.GetValue<String>('file', '');
      if not TPath.IsPathRooted(EntryFile) then
        EntryFile := TPath.Combine(EntryDir, EntryFile);
      if SameFilePath(EntryFile, FileName) then begin
        Directory := NormalPath(EntryDir);
        Arguments := EntryArguments(E);
        Exit(Length(Arguments) > 0);
      end;
      if not Assigned(Best) and SameText(ExtractFileDir(NormalPath(EntryFile)), ExtractFileDir(NormalPath(FileName))) then
        Best := E;
    end;

    // No entry of its own (a header): borrow a neighbour's flags, as clangd itself would
    if not Assigned(Best) then
      Best := Entries.Items[0];
    EntryDir := Best.GetValue<String>('directory', '');
    EntryFile := Best.GetValue<String>('file', '');
    Directory := NormalPath(EntryDir);
    Arguments := EntryArguments(Best);
    for I := 1 to High(Arguments) do // [0] is the compiler
      if (Arguments[I] <> '') and (Arguments[I][1] <> '-') and
        SameText(ExtractFileName(StringReplace(Arguments[I], '/', '\', [rfReplaceAll])),
          ExtractFileName(StringReplace(EntryFile, '/', '\', [rfReplaceAll]))) then
        Arguments[I] := FileName;
    Result := Length(Arguments) > 0;
  finally
    Db.Free;
  end;
end;

end.
