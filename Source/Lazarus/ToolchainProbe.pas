// SPDX-License-Identifier: GPL-2.0-or-later
unit ToolchainProbe;

{$mode delphi}{$H+}

interface

function CompilerTarget(const Exe: String): String;
function CompilerVersion(const Exe: String): String;
function DebuggerVersion(const Exe: String): String;
procedure CheckCompilerPair(const C, Cpp: String; out Target, Version: String);

implementation

uses Classes, SysUtils, Process, UTF8Process, StrUtils;

// Probe a known program directly, in its own directory. A broken executable
// must not block startup forever or fill memory with diagnostic output.
function Probe(const Exe: String; const Args: array of String): String;
var P: TProcessUTF8; Arg, Part: String; Buf: array[0..4095] of AnsiChar;
    Deadline: QWord; Count: Integer;
begin
  if (ExtractFileDrive(Exe) = '') or not SameText(ExtractFileExt(Exe), '.exe') or
     not FileExists(Exe) then
    raise Exception.Create('Choose an existing executable using a full path. ' + Exe);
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
var Other: String; Ch: Char;
begin
  Target := CompilerTarget(C);
  if not ((ContainsText(Target, 'mingw') or ContainsText(Target, 'windows-gnu')) and
      (StartsText('x86_64-', Target) or StartsText('i686-', Target) or
       StartsText('i386-', Target) or SameText(Target, 'mingw32'))) then
    raise Exception.Create('Select MinGW GCC or LLVM-MinGW for Windows x86 or x64. Found ' + Copy(Target, 1, 128));
  for Ch in Target do
    if not (Ch in ['A'..'Z', 'a'..'z', '0'..'9', '-', '_', '.']) then
      raise Exception.Create('Unexpected compiler target. Check ' + C);
  Other := CompilerTarget(Cpp);
  if not SameText(Target, Other) then
    raise Exception.Create('C and C++ target different platforms. Select a matching pair.');
  Version := CompilerVersion(C);
  if not (Version[1] in ['0'..'9']) or (Length(Version) > 64) then
    raise Exception.Create('Unexpected compiler version. Check ' + C);
  for Ch in Version do
    if not (Ch in ['A'..'Z', 'a'..'z', '0'..'9', '-', '_', '.', '+']) then
      raise Exception.Create('Unexpected compiler version. Check ' + C);
  if CompilerVersion(Cpp) <> Version then
    raise Exception.Create('C and C++ versions differ. Select a matching pair.');
end;

end.
