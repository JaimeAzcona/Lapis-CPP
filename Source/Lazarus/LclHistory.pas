// SPDX-License-Identifier: GPL-2.0-or-later
// File > Reopen: Delphi's most recently used list (TdmMain.AddtoHistory and friends).
// Stored as Delphi does, in devcpp.ini: [History] 0=path, 1=path, ..., projects first.
unit LclHistory;

{$mode delphi}{$H+}

interface

uses Classes, SysUtils;

type
  TRecentFiles = class
  private
    FItems: TStringList;
    FMax: Integer;
    procedure Filter;
  public
    constructor Create;
    destructor Destroy; override;
    // Reads [History] (missing files and duplicates dropped) and [Options] MRUMax.
    procedure Load(const FileName: String);
    // Rewrites only [History], atomically; every other line of the file is kept.
    procedure Save(const FileName: String);
    // Like AddtoHistory: existing files only, no duplicates; a project goes first,
    // another file after the last project.
    procedure Add(const Path: String);
    procedure Remove(const Path: String);
    procedure Clear;
    // What the menu shows: at most Max entries, projects first.
    function Shown: TArray<String>;
    property Items: TStringList read FItems;
    property Max: Integer read FMax write FMax;
  end;

implementation

uses IniFiles, Windows;

function IsProject(const Path: String): Boolean;
begin
  Result := SameText(ExtractFileExt(Path), '.dev');
end;

constructor TRecentFiles.Create;
begin
  inherited Create;
  FItems := TStringList.Create;
  FMax := 15;
end;

destructor TRecentFiles.Destroy;
begin
  FItems.Free;
  inherited;
end;

procedure TRecentFiles.Filter;
var I: Integer;
begin
  for I := FItems.Count - 1 downto 0 do
    if not FileExists(FItems[I]) then FItems.Delete(I);
end;

procedure TRecentFiles.Load(const FileName: String);
var Values: TStringList; I: Integer; Path: String;
begin
  FItems.Clear;
  if not FileExists(FileName) then Exit;
  Values := TStringList.Create;
  try
    with TMemIniFile.Create(FileName) do try
      ReadSectionValues('History', Values);
      FMax := ReadInteger('Options', 'MRUMax', 15);
      if FMax < 1 then FMax := 15;
    finally Free end;
    for I := 0 to Values.Count - 1 do begin
      Path := Values.ValueFromIndex[I];
      // Delphi's order is kept; Add would move files behind projects again.
      if (Path <> '') and FileExists(Path) and (FItems.IndexOf(Path) < 0) then FItems.Add(Path);
    end;
  finally Values.Free end;
end;

procedure TRecentFiles.Save(const FileName: String);
var Tmp: String; ID: TGUID; I: Integer;
begin
  ForceDirectories(ExtractFileDir(FileName));
  CreateGUID(ID);
  Tmp := FileName + GUIDToString(ID) + '.tmp';
  try
    if FileExists(FileName) and not CopyFileW(PWideChar(UTF8Decode(FileName)),
      PWideChar(UTF8Decode(Tmp)), True) then RaiseLastOSError;
    with TMemIniFile.Create(Tmp) do try
      EraseSection('History');
      for I := 0 to FItems.Count - 1 do WriteString('History', IntToStr(I), FItems[I]);
      UpdateFile;
    finally Free end;
    if not MoveFileExW(PWideChar(UTF8Decode(Tmp)), PWideChar(UTF8Decode(FileName)),
      MOVEFILE_REPLACE_EXISTING or $8 {MOVEFILE_WRITE_THROUGH}) then RaiseLastOSError;
  finally
    if FileExists(Tmp) then SysUtils.DeleteFile(Tmp);
  end;
end;

procedure TRecentFiles.Add(const Path: String);
var I: Integer;
begin
  if (Path = '') or not FileExists(Path) then Exit;
  for I := 0 to FItems.Count - 1 do
    if SameText(FItems[I], Path) then Exit;
  if IsProject(Path) then FItems.Insert(0, Path)
  else begin
    I := 0;
    while (I < FItems.Count) and IsProject(FItems[I]) do Inc(I);
    FItems.Insert(I, Path);
  end;
end;

procedure TRecentFiles.Remove(const Path: String);
var I: Integer;
begin
  for I := FItems.Count - 1 downto 0 do
    if SameText(FItems[I], Path) then FItems.Delete(I);
end;

procedure TRecentFiles.Clear;
begin
  FItems.Clear;
end;

function TRecentFiles.Shown: TArray<String>;
var I: Integer;
begin
  Filter;
  Result := nil;
  // Projects first, then other files, as RebuildMRU.
  for I := 0 to FItems.Count - 1 do
    if (Length(Result) < FMax) and IsProject(FItems[I]) then Result := Result + [FItems[I]];
  for I := 0 to FItems.Count - 1 do
    if (Length(Result) < FMax) and not IsProject(FItems[I]) then Result := Result + [FItems[I]];
end;

end.
