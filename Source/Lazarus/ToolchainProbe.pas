// SPDX-License-Identifier: GPL-2.0-or-later
unit ToolchainProbe;

{$mode delphi}{$H+}

interface

function ToolPathAbsolute(const Path: String): Boolean;
function WindowsProgram(const Path: String): Boolean;
function TargetArchitecture(const Target: String): String;
function ValidVersion(const Release: String): Boolean;
function CompilerTarget(const Exe: String): String;
function CompilerVersion(const Exe: String): String;
function DebuggerVersion(const Exe: String): String;
procedure CheckCompilerPair(const C, Cpp: String; out Target, Version: String);

implementation

uses Classes, SysUtils, Process, UTF8Process, StrUtils, Windows;

function WindowsProgram(const Path: String): Boolean;
var Kind: DWORD;
begin
  // Windows inspects the executable type without loading it or resolving DLLs.
  Result := ToolPathAbsolute(Path) and GetBinaryTypeW(PWideChar(UTF8Decode(Path)), Kind) and
    (Kind in [SCS_32BIT_BINARY, 6 {SCS_64BIT_BINARY}]);
end;

function ToolPathAbsolute(const Path: String): Boolean;
begin
  // A drive-relative path (C:tool.exe) can resolve against a project directory.
  Result := (Length(Path) >= 3) and (Path[1] in ['A'..'Z','a'..'z']) and
    (Path[2] = ':') and (Path[3] in ['\', '/']) and (Pos(';', Path) = 0);
end;

function TargetArchitecture(const Target: String): String;
var Ch: Char;
begin
  Result := '';
  if (Length(Target) > 128) or
     not (SameText('mingw32', Target) or EndsText('-mingw32', Target) or EndsText('-windows-gnu', Target)) then Exit;
  for Ch in Target do
    if not (Ch in ['A'..'Z', 'a'..'z', '0'..'9', '-', '_', '.']) then Exit;
  if StartsText('x86_64-', Target) then Result := 'Windows x64'
  else if StartsText('i686-', Target) or StartsText('i386-', Target) or
    SameText(Target, 'mingw32') then Result := 'Windows x86';
end;

function ValidVersion(const Release: String): Boolean;
var Ch: Char;
begin
  Result := False;
  if (Release = '') or (Length(Release) > 64) or not (Release[1] in ['0'..'9']) then Exit;
  for Ch in Release do
    if not (Ch in ['A'..'Z', 'a'..'z', '0'..'9', '-', '_', '.', '+']) then Exit;
  Result := True;
end;

// Probe a known program directly, in its own directory. A broken executable
// must not block startup forever or fill memory with diagnostic output.
function Probe(const Exe: String; const Args: array of String): String;
var P: TProcessUTF8; Arg, Part: String; Buf: array[0..4095] of AnsiChar;
    Deadline: QWord; Count: Integer;
begin
  if not ToolPathAbsolute(Exe) or not SameText(ExtractFileExt(Exe), '.exe') or
     not FileExists(Exe) then
    raise Exception.Create('Choose an existing executable on a local drive using a full path without semicolons. ' + Exe);
  P := TProcessUTF8.Create(nil);
  try
    P.Executable := Exe;
    P.CurrentDirectory := ExtractFileDir(Exe);
    P.Options := [poUsePipes, poStderrToOutPut, poNoConsole];
    for Arg in Args do P.Parameters.Add(Arg);
    P.Execute;
    try
      Deadline := GetTickCount64 + 3000;
      Result := '';
      repeat
        if GetTickCount64 >= Deadline then raise Exception.Create('Tool timed out. ' + Exe);
        if P.Output.NumBytesAvailable > 0 then begin
          Count := P.Output.Read(Buf, SizeOf(Buf));
          if Count <= 0 then Break;
          SetString(Part, PAnsiChar(@Buf[0]), Count);
          Result := Result + Part;
          if Length(Result) > 65536 then raise Exception.Create('Too much output from ' + Exe);
        end else if P.Running then Sleep(3)
        else if P.Output.NumBytesAvailable = 0 then Break;
      until False;
      if P.ExitStatus <> 0 then
        raise Exception.CreateFmt('Tool failed (exit %d). %s', [P.ExitStatus, Exe]);
    finally
      if P.Running then P.Terminate(1);
    end;
  finally P.Free end;
  Result := Trim(Result);
  if Result = '' then raise Exception.Create('No version or target returned by ' + Exe);
end;

function CompilerTarget(const Exe: String): String;
begin
  Result := Probe(Exe, ['-dumpmachine']);
end;

function CompilerVersion(const Exe: String): String;
begin
  Result := Probe(Exe, ['-dumpversion']);
end;

function DebuggerVersion(const Exe: String): String;
begin
  Result := Probe(Exe, ['--nx', '--version']);
  if Pos(#10, Result) > 0 then Result := Trim(Copy(Result, 1, Pos(#10, Result) - 1));
  if not StartsText('GNU gdb', Result) then
    raise Exception.Create('Expected GNU GDB. Check Tools > Compiler Options > Programs.');
end;

procedure CheckCompilerPair(const C, Cpp: String; out Target, Version: String);
var Other: String;
  function IsClang(const Exe: String): Boolean;
  var Banner: String;
  begin
    Banner := Probe(Exe, ['--version']);
    Result := ContainsText(Banner, 'clang version');
    if not Result and not ContainsText(Banner, 'Free Software Foundation') then
      raise Exception.Create('Expected GCC or Clang. Check ' + Exe);
  end;
begin
  if SameFileName(C, Cpp) then raise Exception.Create('Choose separate C and C++ compiler drivers.');
  Target := CompilerTarget(C);
  if TargetArchitecture(Target) = '' then
    raise Exception.Create('Select MinGW GCC or LLVM-MinGW for Windows x86 or x64. Found ' + Copy(Target, 1, 128));
  Other := CompilerTarget(Cpp);
  if not SameText(Target, Other) then
    raise Exception.Create('C and C++ target different platforms. Select a matching pair.');
  Version := CompilerVersion(C);
  if not ValidVersion(Version) then
    raise Exception.Create('Unexpected compiler version. Check ' + C);
  if CompilerVersion(Cpp) <> Version then
    raise Exception.Create('C and C++ versions differ. Select a matching pair.');
  // LLVM-MinGW also ships a gcc.exe alias. Its target and version can
  // match the other driver even when the selected profile family is wrong.
  if IsClang(C) then begin
    if not IsClang(Cpp) then raise Exception.Create('Compiler families differ. Select a matching pair.');
    if SameText(ExtractFileName(C), 'gcc.exe') then
      raise Exception.Create('This GCC name runs Clang. Select clang.exe from this folder.');
  end else begin
    if IsClang(Cpp) then raise Exception.Create('Compiler families differ. Select a matching pair.');
    if SameText(ExtractFileName(C), 'clang.exe') then
      raise Exception.Create('This Clang name runs GCC. Select gcc.exe from this folder.');
  end;
end;

end.
