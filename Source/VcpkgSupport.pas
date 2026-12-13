{
    This file is part of Lapis++, a modernization of Embarcadero Dev-C++.

    Lapis++ is free software; you can redistribute it and/or modify
    it under the terms of the GNU General Public License as published by
    the Free Software Foundation; either version 2 of the License, or
    (at your option) any later version.

    This program is distributed in the hope that it will be useful,
    but WITHOUT ANY WARRANTY; without even the implied warranty of
    MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
    GNU General Public License for more details.
}

// Lapis++ vcpkg for .dev projects and for the package manager (manifest mode).
// A project lists its packages in vcpkg.json next to the .dev file. vcpkg builds them with the
// project's compiler set into <project folder>\vcpkg_installed\<compiler key>: one folder per
// compiler (kind, version and installation), because static C++ libraries built by one compiler
// (GCC/libstdc++ or Clang/libc++, UCRT or MSVCRT runtime, a newer GCC) do not link with another.
// The triplet is x64-mingw-static (x86-mingw-static for 32-bit sets). Compile and link flags come
// from the installed packages' pkg-config (.pc) files; release libraries only.
unit VcpkgSupport;
{$IFDEF FPC}{$mode delphi}{$H+}{$ENDIF}

interface

uses
  Windows, SysUtils, Classes,
  {$IFDEF FPC}Generics.Collections, CompilerProfile;
  {$ELSE}System.Generics.Collections, devCFG;{$ENDIF}

type
  TVcpkgPort = record
    Name, Version, Description: String;
  end;

const
  VCPKG_MANIFEST = 'vcpkg.json';

// Every port in Root\ports (name, version with "#port-version", description), sorted by name.
// Reads thousands of small files: call it on a worker thread.
function LoadVcpkgPorts(const Root: String): TArray<TVcpkgPort>;
// The packages installed in InstallRoot for Triplet: name -> version ("3.12.0#2" with a port version)
function ReadVcpkgInstalled(const InstallRoot, Triplet: String): TDictionary<String, String>;
// The dependency names a manifest lists, in order; nil if there is no manifest
function ReadManifestDeps(const Manifest: String): TArray<String>;
// Stores the dependency list in the manifest (created when missing). Entries that stay keep their
// form (e.g. {"name": ..., "features": [...]}); other members of the manifest are kept.
procedure WriteManifestDeps(const Manifest: String; const Deps: TArray<String>);
// True when Name is a valid vcpkg port name (lowercase letters, digits and '-')
function IsVcpkgPortName(const Name: String): Boolean;

// Identifies the compiler for the install folder: "gcc-15.2.0-1a2b3c4d" (hash of bin folder and triplet)
function VcpkgCompilerKey(ASet: TdevCompilerSet): String;
// <ProjectDir>\vcpkg_installed\<compiler key> (no trailing backslash)
function VcpkgInstallRoot(const ProjectDir: String; ASet: TdevCompilerSet): String;
// The command that installs the manifest's packages into InstallRoot
function VcpkgInstallCommand(const Root, ManifestDir, InstallRoot, Triplet: String): String;
// True when InstallRoot was not brought up to date with this manifest and vcpkg folder by a
// successful install (that VcpkgMarkInstalled recorded)
function VcpkgNeedsInstall(const Manifest, InstallRoot, Root: String): Boolean;
procedure VcpkgMarkInstalled(const Manifest, InstallRoot, Root: String);
// Compile flags (-I and the packages' other Cflags) and link flags (-L, then -l in link order with
// the libraries' own system libraries) for the manifest's packages. Packages without a .pc file
// link the static libraries they installed. Problems gets a line per package that is not installed.
procedure VcpkgBuildFlags(const Manifest, InstallRoot, Triplet: String; out CFlags, Libs: String; Problems: TStrings);
// For clangd: the include folder of a project's installed packages, '' if none
function VcpkgProjectIncludeDir(const ProjectDir: String; ASet: TdevCompilerSet): String;

implementation

uses
  StrUtils, CMakeSupport,
  {$IFDEF FPC}fpjson, FpcFiles, FpcJsonAccess, MD5, Generics.Defaults;
  {$ELSE}System.IOUtils, System.JSON, System.Hash, System.Generics.Defaults;{$ENDIF}

{ ports }

{$IFDEF FPC}
function ComparePorts(constref A, B: TVcpkgPort): Integer;
begin
  Result := CompareText(A.Name, B.Name);
end;
{$ENDIF}

function JsonScalar(V: TJSONValue): String;
begin
  {$IFDEF FPC}Result := V.AsString;{$ELSE}Result := V.Value;{$ENDIF}
end;

function JsonStr(Obj: TJSONObject; const Name: String): String;
var
  V: TJSONValue;
  A: TJSONArray;
  I: integer;
begin
  Result := '';
  V := Obj.GetValue(Name);
  if V is TJSONString then
    Result := JsonScalar(V)
  else if V is TJSONArray then begin
    A := TJSONArray(V);
    for I := 0 to A.Count - 1 do
      if A.Items[I] is TJSONString then
        Result := Trim(Result + ' ' + JsonScalar(A.Items[I]));
  end else if V is TJSONNumber then
    Result := JsonScalar(V);
end;

function PortVersionText(Obj: TJSONObject): String;
const
  // FPC 3.2.2 truncates the longer literals in an inline array to Length('version').
  VersionKeys: array[0..3] of String = ('version', 'version-semver', 'version-date', 'version-string');
var
  K, PV: String;
begin
  Result := '';
  for K in VersionKeys do begin
    Result := JsonStr(Obj, K);
    if Result <> '' then
      Break;
  end;
  PV := JsonStr(Obj, 'port-version');
  if (PV <> '') and (PV <> '0') then
    Result := Result + '#' + PV;
end;

function LoadVcpkgPorts(const Root: String): TArray<TVcpkgPort>;
var
  List: TList<TVcpkgPort>;
  Dir, F: String;
  P: TVcpkgPort;
  V: TJSONValue;
begin
  List := TList<TVcpkgPort>.Create;
  try
    if DirectoryExists(IncludeTrailingPathDelimiter(Root) + 'ports') then
      for Dir in TDirectory.GetDirectories(IncludeTrailingPathDelimiter(Root) + 'ports') do begin
        F := IncludeTrailingPathDelimiter(Dir) + 'vcpkg.json';
        if not FileExists(F) then
          Continue;
        try
          V := TJSONObject.ParseJSONValue(TFile.ReadAllText(F, TEncoding.UTF8));
        except
          V := nil;
        end;
        try
          if V is TJSONObject then begin
            P.Name := JsonStr(TJSONObject(V), 'name');
            if P.Name = '' then
              P.Name := ExtractFileName(Dir);
            P.Version := PortVersionText(TJSONObject(V));
            P.Description := JsonStr(TJSONObject(V), 'description');
            List.Add(P);
          end;
        finally
          V.Free;
        end;
      end;
    {$IFDEF FPC}
    List.Sort(TComparer<TVcpkgPort>.Construct(ComparePorts));
    {$ELSE}
    List.Sort(TComparer<TVcpkgPort>.Construct(
      function(const A, B: TVcpkgPort): integer
      begin
        Result := CompareText(A.Name, B.Name);
      end));
    {$ENDIF}
    Result := List.ToArray;
  finally
    List.Free;
  end;
end;

{ installed packages }

// The status database: InstallRoot\vcpkg\status, then the updates in InstallRoot\vcpkg\updates in order
procedure ReadStatusParagraphs(const InstallRoot: String; Paragraphs: TList<TStringList>);
var
  Files: TStringList;
  F, L: String;
  Cur: TStringList;
  Lines: TArray<String>;
begin
  Files := TStringList.Create;
  try
    if DirectoryExists(IncludeTrailingPathDelimiter(InstallRoot) + 'vcpkg\updates') then begin
      for F in TDirectory.GetFiles(IncludeTrailingPathDelimiter(InstallRoot) + 'vcpkg\updates') do
        Files.Add(F);
      Files.Sort; // named by sequence number
    end;
    F := IncludeTrailingPathDelimiter(InstallRoot) + 'vcpkg\status';
    if FileExists(F) then
      Files.Insert(0, F);
    for F in Files do begin
      try
        Lines := TFile.ReadAllLines(F, TEncoding.UTF8);
      except
        Continue;
      end;
      Cur := nil;
      for L in Lines do begin
        if Trim(L) = '' then begin
          Cur := nil;
          Continue;
        end;
        if CharInSet(L[1], [' ', #9]) then
          Continue; // continuation of a long value
        if not Assigned(Cur) then begin
          Cur := TStringList.Create;
          Cur.NameValueSeparator := ':';
          Paragraphs.Add(Cur);
        end;
        Cur.Add(L);
      end;
    end;
  finally
    Files.Free;
  end;
end;

function ParaValue(P: TStringList; const Name: String): String;
var
  I: integer;
begin
  I := P.IndexOfName(Name);
  if I < 0 then
    Result := ''
  else
    Result := Trim(P.ValueFromIndex[I]);
end;

function ReadVcpkgInstalled(const InstallRoot, Triplet: String): TDictionary<String, String>;
var
  Paras: TObjectList<TStringList>;
  P: TStringList;
  Name, Ver, PV, Status: String;
begin
  Result := TDictionary<String, String>.Create;
  Paras := TObjectList<TStringList>.Create(True);
  try
    ReadStatusParagraphs(InstallRoot, Paras);
    for P in Paras do begin
      if (ParaValue(P, 'Feature') <> '') or not SameText(ParaValue(P, 'Architecture'), Triplet) then
        Continue;
      Name := ParaValue(P, 'Package');
      if Name = '' then
        Continue;
      Status := ParaValue(P, 'Status');
      if EndsText(' installed', Status) and not ContainsText(Status, 'not-installed') then begin
        Ver := ParaValue(P, 'Version');
        PV := ParaValue(P, 'Port-Version');
        if (PV <> '') and (PV <> '0') then
          Ver := Ver + '#' + PV;
        Result.AddOrSetValue(Name, Ver);
      end else
        Result.Remove(Name); // a later paragraph says it was removed
    end;
  finally
    Paras.Free;
  end;
end;

{ manifest }

function IsVcpkgPortName(const Name: String): Boolean;
var
  C: Char;
begin
  Result := (Name <> '') and (Name[1] <> '-') and (Name[Length(Name)] <> '-');
  if Result then
    for C in Name do
      if not CharInSet(C, ['a'..'z', '0'..'9', '-']) then
        Exit(False);
end;

function DepName(V: TJSONValue): String;
begin
  Result := '';
  if V is TJSONString then
    Result := JsonScalar(V)
  else if V is TJSONObject then
    Result := JsonStr(TJSONObject(V), 'name');
end;

function ReadManifestDeps(const Manifest: String): TArray<String>;
var
  V, D: TJSONValue;
  A: TJSONArray;
  I: integer;
  N: String;
begin
  Result := nil;
  if not FileExists(Manifest) then
    Exit;
  V := TJSONObject.ParseJSONValue(TFile.ReadAllText(Manifest, TEncoding.UTF8));
  try
    if not (V is TJSONObject) then
      raise Exception.Create(Manifest + ' is not a valid JSON object.');
    D := TJSONObject(V).GetValue('dependencies');
    if D is TJSONArray then begin
      A := TJSONArray(D);
      for I := 0 to A.Count - 1 do begin
        N := DepName(A.Items[I]);
        if N <> '' then
          Result := Result + [N];
      end;
    end;
  finally
    V.Free;
  end;
end;

procedure WriteManifestDeps(const Manifest: String; const Deps: TArray<String>);
var
  V, Old: TJSONValue;
  Obj: TJSONObject;
  OldArr, NewArr: TJSONArray;
  I: integer;
  N: String;
  Found: Boolean;
begin
  if FileExists(Manifest) then begin
    V := TJSONObject.ParseJSONValue(TFile.ReadAllText(Manifest, TEncoding.UTF8));
    if not (V is TJSONObject) then begin
      V.Free;
      raise Exception.Create(Manifest + ' is not a valid JSON object: it was not changed.');
    end;
  end else
    V := TJSONObject.Create;
  try
    Obj := TJSONObject(V);
    Old := Obj.GetValue('dependencies');
    if Old is TJSONArray then
      OldArr := TJSONArray(Old)
    else
      OldArr := nil;
    NewArr := TJSONArray.Create;
    for N in Deps do begin
      Found := False;
      if Assigned(OldArr) then
        for I := 0 to OldArr.Count - 1 do
          if SameText(DepName(OldArr.Items[I]), N) then begin
            NewArr.AddElement(OldArr.Items[I].Clone as TJSONValue);
            Found := True;
            Break;
          end;
      if not Found then
        NewArr.Add(N);
    end;
    Obj.RemovePair('dependencies').Free;
    Obj.AddPair('dependencies', NewArr);
    TFile.WriteAllText(Manifest, Obj.Format(2) + sLineBreak, TEncoding.UTF8);
  finally
    V.Free;
  end;
end;

{ install folders }

function VcpkgCompilerKey(ASet: TdevCompilerSet): String;
var
  Bin, Ver: String;
begin
  if not Assigned(ASet) then
    Exit('default');
  if ASet.BinDir.Count > 0 then
    Bin := LowerCase(ExcludeTrailingPathDelimiter(ExpandFileName(ASet.BinDir[0])))
  else
    Bin := '';
  Ver := ASet.Version;
  if Ver = '' then
    Ver := 'unknown';
  if ASet.IsClang then
    Result := 'clang-' + Ver
  else
    Result := 'gcc-' + Ver;
  {$IFDEF FPC}
  Result := Result + '-' + Copy(MD5Print(MD5String(Bin + '|' + VcpkgTriplet(ASet))), 1, 8);
  {$ELSE}
  Result := Result + '-' + LowerCase(Copy(THashMD5.GetHashString(Bin + '|' + VcpkgTriplet(ASet)), 1, 8));
  {$ENDIF}
end;

function VcpkgInstallRoot(const ProjectDir: String; ASet: TdevCompilerSet): String;
begin
  Result := IncludeTrailingPathDelimiter(ProjectDir) + 'vcpkg_installed\' + VcpkgCompilerKey(ASet);
end;

function VcpkgInstallCommand(const Root, ManifestDir, InstallRoot, Triplet: String): String;
begin
  Result := Format('"%svcpkg.exe" install --triplet=%s --host-triplet=%s "--x-install-root=%s" ' +
    '"--x-manifest-root=%s" "--vcpkg-root=%s" --no-print-usage',
    [IncludeTrailingPathDelimiter(Root), Triplet, Triplet, ExcludeTrailingPathDelimiter(InstallRoot),
     ExcludeTrailingPathDelimiter(ManifestDir), ExcludeTrailingPathDelimiter(Root)]);
end;

function MarkerText(const Manifest, Root: String): String;
begin
  Result := 'vcpkg=' + LowerCase(ExcludeTrailingPathDelimiter(Root)) + sLineBreak;
  if FileExists(Manifest) then
    Result := Result + TFile.ReadAllText(Manifest, TEncoding.UTF8);
end;

function MarkerFile(const InstallRoot: String): String;
begin
  Result := IncludeTrailingPathDelimiter(InstallRoot) + 'lapis-installed.txt';
end;

function VcpkgNeedsInstall(const Manifest, InstallRoot, Root: String): Boolean;
begin
  try
    Result := not FileExists(MarkerFile(InstallRoot)) or
      (TFile.ReadAllText(MarkerFile(InstallRoot), TEncoding.UTF8) <> MarkerText(Manifest, Root));
  except
    Result := True;
  end;
end;

procedure VcpkgMarkInstalled(const Manifest, InstallRoot, Root: String);
begin
  ForceDirectories(InstallRoot);
  TFile.WriteAllText(MarkerFile(InstallRoot), MarkerText(Manifest, Root), TEncoding.UTF8);
end;

function VcpkgProjectIncludeDir(const ProjectDir: String; ASet: TdevCompilerSet): String;
begin
  Result := '';
  if not Assigned(ASet) or not FileExists(IncludeTrailingPathDelimiter(ProjectDir) + VCPKG_MANIFEST) then
    Exit;
  Result := IncludeTrailingPathDelimiter(VcpkgInstallRoot(ProjectDir, ASet)) + VcpkgTriplet(ASet) + '\include';
  if not DirectoryExists(Result) then
    Result := '';
end;

{ pkg-config }

// Splits a pkg-config value into arguments (quotes and backslash escapes as pkg-config reads them)
function SplitArgs(const S: String): TArray<String>;
var
  I: integer;
  Cur: String;
  InQuote: Char;
  Have: Boolean;
begin
  Result := nil;
  Cur := '';
  Have := False;
  InQuote := #0;
  I := 1;
  while I <= Length(S) do begin
    if InQuote <> #0 then begin
      if S[I] = InQuote then
        InQuote := #0
      else
        Cur := Cur + S[I];
    end else if CharInSet(S[I], ['"', '''']) then begin
      InQuote := S[I];
      Have := True;
    end else if (S[I] = '\') and (I < Length(S)) and CharInSet(S[I + 1], [' ', '"', '''', '\']) then begin
      Inc(I);
      Cur := Cur + S[I];
      Have := True;
    end else if CharInSet(S[I], [' ', #9]) then begin
      if Have then
        Result := Result + [Cur];
      Cur := '';
      Have := False;
    end else begin
      Cur := Cur + S[I];
      Have := True;
    end;
    Inc(I);
  end;
  if Have then
    Result := Result + [Cur];
end;

type
  TPcFile = class
    Requires, Libs, CFlags: TArray<String>; // Requires: names only (version tests dropped)
  end;

function LoadPc(const FileName, Prefix: String): TPcFile;
var
  Vars: TDictionary<String, String>;
  Lines: TArray<String>;
  L, K, V: String;
  P, Q: integer;
  Parts: TArray<String>;
  ReqText, LibText, CText: String;

  function Expand(const S: String): String;
  var
    A, B: integer;
    N, Value: String;
  begin
    Result := S;
    A := Pos('${', Result);
    while A > 0 do begin
      B := PosEx('}', Result, A);
      if B = 0 then
        Break;
      N := Copy(Result, A + 2, B - A - 2);
      if not Vars.TryGetValue(N, Value) then
        Value := '';
      Result := Copy(Result, 1, A - 1) + Value + Copy(Result, B + 1, MaxInt);
      A := PosEx('${', Result, A + Length(Value));
    end;
  end;

begin
  Result := TPcFile.Create;
  Vars := TDictionary<String, String>.Create;
  try
    Vars.AddOrSetValue('pcfiledir', StringReplace(ExcludeTrailingPathDelimiter(ExtractFilePath(FileName)), '\', '/',
      [rfReplaceAll]));
    Lines := TFile.ReadAllLines(FileName, TEncoding.UTF8);
    ReqText := '';
    LibText := '';
    CText := '';
    for L in Lines do begin
      if (Trim(L) = '') or (Trim(L)[1] = '#') then
        Continue;
      P := Pos('=', L);
      Q := Pos(':', L);
      if (P > 0) and ((Q = 0) or (P < Q)) then begin
        K := Trim(Copy(L, 1, P - 1));
        // the installed tree is not where vcpkg built it: prefix is the triplet folder itself
        if SameText(K, 'prefix') then
          Vars.AddOrSetValue(K, Prefix)
        else
          Vars.AddOrSetValue(K, Expand(Trim(Copy(L, P + 1, MaxInt))));
      end else if Q > 0 then begin
        K := LowerCase(Trim(Copy(L, 1, Q - 1)));
        V := Expand(Trim(Copy(L, Q + 1, MaxInt)));
        if (K = 'requires') or (K = 'requires.private') then
          ReqText := ReqText + ' ' + StringReplace(V, ',', ' ', [rfReplaceAll])
        else if (K = 'libs') or (K = 'libs.private') then
          LibText := LibText + ' ' + V
        else if K = 'cflags' then
          CText := CText + ' ' + V;
      end;
    end;
    // "a >= 1.0 b" -> a, b
    Parts := SplitArgs(ReqText);
    P := 0;
    while P <= High(Parts) do begin
      if CharInSet(Parts[P][1], ['<', '>', '=', '!']) then
        Inc(P, 2) // an operator and its version
      else begin
        Result.Requires := Result.Requires + [Parts[P]];
        Inc(P);
      end;
    end;
    Result.Libs := SplitArgs(LibText);
    Result.CFlags := SplitArgs(CText);
  finally
    Vars.Free;
  end;
end;

function Quote(const S: String): String;
begin
  if (Pos(' ', S) > 0) or (Pos('"', S) > 0) then
    Result := '"' + S + '"'
  else
    Result := S;
end;

procedure VcpkgBuildFlags(const Manifest, InstallRoot, Triplet: String; out CFlags, Libs: String; Problems: TStrings);
var
  TripDir, PrefixFwd, InfoDir, F, Rel, L, ListFile, Arg, Dep, IncDir: String;
  PcDirs: array[0..1] of String;
  Order, CList, Stack: TList<String>;
  Seen: TDictionary<String, Boolean>;
  Installed: TDictionary<String, String>;
  PortPcs: TArray<String>;
  I: integer;

  function FindPc(const Name: String): String;
  var
    D: String;
  begin
    for D in PcDirs do
      if FileExists(D + Name + '.pc') then
        Exit(D + Name + '.pc');
    Result := '';
  end;

  // pkg-config --static: a package's libraries, then those of the packages it requires
  procedure AddPc(const Name: String);
  var
    Pc: TPcFile;
    FileName, A, R: String;
  begin
    FileName := FindPc(Name);
    if (FileName = '') or Stack.Contains(Name) or (Stack.Count > 32) then
      Exit; // not from vcpkg, or a cycle
    Pc := LoadPc(FileName, PrefixFwd);
    Stack.Add(Name);
    try
      for A in Pc.CFlags do
        if not CList.Contains(A) then
          CList.Add(A);
      for A in Pc.Libs do
        Order.Add(A);
      for R in Pc.Requires do
        AddPc(R);
    finally
      Stack.Remove(Name);
      Pc.Free;
    end;
  end;

  // The files a port installed: InstallRoot\vcpkg\info\<port>_<version>_<triplet>.list
  function PortListFile(const Port: String): String;
  var
    Name: String;
  begin
    Result := '';
    if DirectoryExists(InfoDir) then
      for Name in TDirectory.GetFiles(InfoDir, Port + '_*_' + Triplet + '.list') do
        Exit(Name);
  end;

begin
  CFlags := '';
  Libs := '';
  TripDir := IncludeTrailingPathDelimiter(InstallRoot) + Triplet;
  IncDir := TripDir + '\include';
  PrefixFwd := StringReplace(TripDir, '\', '/', [rfReplaceAll]);
  InfoDir := IncludeTrailingPathDelimiter(InstallRoot) + 'vcpkg\info';
  PcDirs[0] := TripDir + '\lib\pkgconfig\';
  PcDirs[1] := TripDir + '\share\pkgconfig\';
  Order := TList<String>.Create;
  CList := TList<String>.Create;
  Stack := TList<String>.Create;
  Seen := TDictionary<String, Boolean>.Create;
  Installed := ReadVcpkgInstalled(InstallRoot, Triplet);
  try
    for Dep in ReadManifestDeps(Manifest) do begin
      if not Installed.ContainsKey(Dep) then begin
        if Assigned(Problems) then
          Problems.Add(Dep + ' is not installed for ' + Triplet + ' in ' + InstallRoot + '.');
        Continue;
      end;
      ListFile := PortListFile(Dep);
      if ListFile = '' then
        Continue;
      // the release .pc files this port installed
      PortPcs := nil;
      for L in TFile.ReadAllLines(ListFile, TEncoding.UTF8) do begin
        Rel := StringReplace(Trim(L), '/', '\', [rfReplaceAll]);
        if SameText(ExtractFileExt(Rel), '.pc') and not ContainsText(Rel, '\debug\') then
          PortPcs := PortPcs + [ChangeFileExt(ExtractFileName(Rel), '')];
      end;
      if Length(PortPcs) > 0 then begin
        for F in PortPcs do
          AddPc(F);
      end else begin
        // no pkg-config file: its static libraries (header-only ports have none)
        for L in TFile.ReadAllLines(ListFile, TEncoding.UTF8) do begin
          Rel := StringReplace(Trim(L), '/', '\', [rfReplaceAll]);
          if StartsText(Triplet + '\lib\', Rel) and SameText(ExtractFileExt(Rel), '.a') and
            (Pos('\', Copy(Rel, Length(Triplet) + 6, MaxInt)) = 0) then begin
            F := ChangeFileExt(ExtractFileName(Rel), '');
            if StartsText('lib', F) then
              Order.Add('-l' + Copy(F, 4, MaxInt));
          end;
        end;
      end;
    end;

    // the include folder, then the packages' other compile flags
    CFlags := '-I' + Quote(IncDir);
    for Arg in CList do
      if not (StartsStr('-I', Arg) and SameText(ExcludeTrailingPathDelimiter(
        StringReplace(Copy(Arg, 3, MaxInt), '/', '\', [rfReplaceAll])), IncDir)) then
        CFlags := CFlags + ' ' + Quote(Arg);

    // link: the lib folder, then the libraries; one listed twice keeps its last place
    Libs := '-L' + Quote(TripDir + '\lib');
    for I := Order.Count - 1 downto 0 do begin
      Arg := Order[I];
      if StartsStr('-L', Arg) or Seen.ContainsKey(Arg) then // case matters: -l is a library
        Order.Delete(I)
      else
        Seen.Add(Arg, True);
    end;
    for Arg in Order do
      Libs := Libs + ' ' + Quote(Arg);
  finally
    Installed.Free;
    Seen.Free;
    Stack.Free;
    CList.Free;
    Order.Free;
  end;
end;

end.
