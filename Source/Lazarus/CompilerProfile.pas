// SPDX-License-Identifier: GPL-2.0-or-later
unit CompilerProfile;

{$mode delphi}{$H+}

interface

uses Classes, SysUtils;

type
  // Fields consumed by the shared build metadata units. Keep VCL settings
  // and dialog validation out of compiler discovery.
  TdevCompilerSet = class
    Name, Version, DumpMachine, CC, CXX: String;
    BinDir: TStringList;
    IsClang: Boolean;
    constructor Create(const Bin: String; Clang: Boolean);
    destructor Destroy; override;
  end;

implementation

uses Process;

constructor TdevCompilerSet.Create(const Bin: String; Clang: Boolean);
var
  Output: String;
begin
  inherited Create;
  BinDir := TStringList.Create;
  BinDir.Add(ExpandFileName(Bin));
  IsClang := Clang;
  if Clang then begin
    Name := 'Clang';
    CC := 'clang.exe';
    CXX := 'clang++.exe';
  end else begin
    Name := 'MinGW GCC';
    CC := 'gcc.exe';
    CXX := 'g++.exe';
  end;
  CC := IncludeTrailingPathDelimiter(BinDir[0]) + CC;
  CXX := IncludeTrailingPathDelimiter(BinDir[0]) + CXX;
  if not FileExists(CXX) or not RunCommand(CC, ['-dumpmachine'], Output, [poNoConsole]) then
    raise Exception.Create('Cannot identify compiler in ' + Bin);
  DumpMachine := Trim(Output);
  if not RunCommand(CC, ['-dumpversion'], Output, [poNoConsole]) then
    raise Exception.Create('Cannot determine compiler version for ' + CC);
  Version := Trim(Output);
  Name := Name + ' ' + Version;
end;

destructor TdevCompilerSet.Destroy;
begin
  BinDir.Free;
  inherited;
end;
end.
