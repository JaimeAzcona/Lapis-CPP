// SPDX-License-Identifier: GPL-2.0-or-later
unit AppLayout;

{$mode delphi}{$H+}

interface

type
  TDistribution = (development, portable, installed);

function Distribution: TDistribution;
function DistributionName: String;
function ToolchainDirectory: String;
function SettingsDirectory: String;
function ProjectDirectory: String;

implementation

uses SysUtils, LazUTF8;

function AppDir: String;
begin
  Result := ExtractFilePath(ParamStr(0));
end;

function Distribution: TDistribution;
begin
  if FileExists(AppDir + 'lapis-installed.txt') then Exit(installed);
  if FileExists(AppDir + 'lapis-portable.txt') then Exit(portable);
  Result := development;
end;

function DistributionName: String;
const Names: array[TDistribution] of String = ('Development', 'Portable', 'Installed for this user');
begin
  Result := Names[Distribution];
end;

function ToolchainDirectory: String;
begin
  Result := AppDir + 'Toolchains\';
  if (Distribution = development) and not DirectoryExists(Result) then
    Result := ExpandFileName(AppDir + '..\..\toolchains\');
end;

function SettingsDirectory: String;
var I: Integer;
begin
  Result := '';
  I := 1;
  while I <= ParamCount do begin
    if ParamStr(I) = '-c' then begin
      Inc(I);
      if (I > ParamCount) or (Trim(ParamStr(I)) = '') then
        raise Exception.Create('Specify a writable settings folder after -c.');
      Result := ExpandFileName(ParamStr(I));
    end;
    Inc(I);
  end;
  if Result <> '' then Exit;
  if Distribution <> installed then Exit(AppDir + 'config-lazarus');
  Result := GetEnvironmentVariableUTF8('LOCALAPPDATA');
  if (Result = '') or (ExtractFileDrive(Result) = '') then
    raise Exception.Create('Local AppData is unavailable. Use -c with a writable settings folder.');
  Result := IncludeTrailingPathDelimiter(Result) + 'Lapis++\config-lazarus';
end;

// Only create a default destination on demand. Let the native picker handle
// redirected Documents and remembered locations for installed builds.
function ProjectDirectory: String;
begin
  Result := '';
  if Distribution = portable then begin
    Result := AppDir + 'Projects';
    if not DirectoryExists(Result) and not CreateDir(Result) then Result := '';
  end;
end;

end.
