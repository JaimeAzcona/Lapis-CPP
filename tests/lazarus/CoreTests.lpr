// SPDX-License-Identifier: GPL-2.0-or-later
program CoreTests;

{$mode delphi}{$H+}{$codepage utf8}

uses SysUtils, Classes, Windows, DebugReader, EditorPositions, CompileCommands, FpcFiles,
  CompilerProfile, ProjectTypes, CMakeSupport, VcpkgSupport, Process, fpjson, jsonparser, ProcessRun, LspClient, FpcJsonAccess;

var
  Checks: Integer;

procedure Check(Ok: Boolean; const Msg: String);
begin
  if not Ok then raise Exception.Create(Msg);
  Inc(Checks);
end;

procedure Positions;
const
  Line: UTF8String = #9'é中😀é';
  Columns: array[0..7] of Integer = (1, 2, 4, 7, -1, 11, 12, 14);
var
  I, Col, Offset: Integer;
begin
  for I := 0 to High(Columns) do begin
    Check(TryEditorColumn(Line, I, Col) = (Columns[I] > 0), 'UTF-16 boundary');
    Check(Col = Columns[I], 'UTF-8 byte position');
    if Col > 0 then
      Check(TryLspOffset(Line, Col, Offset) and (Offset = I), 'round trip');
  end;
  Check(not TryLspOffset(Line, 8, Offset), 'split UTF-8');
  Check(not TryEditorColumn(Line, 8, Col), 'past end');
  Check(not TryEditorColumn(#$C0#$80, 1, Col), 'overlong');
  Check(not TryEditorColumn(#$F0#$90, 2, Col), 'truncated');
  Check(not TryEditorColumn(#$ED#$A0#$80, 1, Col), 'encoded surrogate');
  Check(TryEditorColumn('', 0, Col) and (Col = 1), 'empty line');
end;

type
  TReceiver = class
    Received: Integer;
    Done: Boolean;
    procedure Got(R: TMIRecord; Session: Integer);
  end;

procedure TReceiver.Got(R: TMIRecord; Session: Integer);
begin
  Check(GetCurrentThreadId = MainThreadID, 'dispatch thread');
  Check(Session = 7, 'obsolete session');
  if R.Kind = mrGdbExited then Done := True
  else begin
    Inc(Received);
    Check(R.Token = Received, 'MI ordering');
  end;
end;

procedure Reader;
var
  Input, Output: THandle;
  Written: DWORD;
  Sink: TReceiver;
  S: String;
  Deadline: QWord;
begin
  Sink := TReceiver.Create;
  CurrentDebugSession := 7;
  try
    Check(CreatePipe(Input, Output, nil, 0), 'test pipe');
    TDebugReader.Create(Input, Sink.Got, 7);
    S := '1^done'#13#10'2^do';
    Check(WriteFile(Output, S[1], Length(S), Written, nil), 'first fragment');
    S := 'ne'#10'3^done'#10;
    Check(WriteFile(Output, S[1], Length(S), Written, nil), 'second fragment');
    CloseHandle(Output);
    Deadline := GetTickCount64 + 5000;
    while not Sink.Done and (GetTickCount64 < Deadline) do CheckSynchronize(20);
    Check(Sink.Done and (Sink.Received = 3), 'MI EOF');
  finally
    CurrentDebugSession := -1;
    Sink.Free;
  end;
end;

type
  TRunner = class
    Worker: TProcessRun;
    Output: String;
    Code: DWORD;
    Done, Aborted, StopAtLine: Boolean;
    procedure Line(const S: String);
    procedure Finish(ExitCode: DWORD; Cancelled: Boolean);
    procedure Run(const Args: String; Stop: Boolean);
  end;

procedure TRunner.Line(const S: String);
begin
  Check(GetCurrentThreadId = MainThreadID, 'worker dispatch thread');
  Output := Output + S + '|';
  if StopAtLine then Worker.Cancel;
end;

procedure TRunner.Finish(ExitCode: DWORD; Cancelled: Boolean);
begin
  Code := ExitCode;
  Aborted := Cancelled;
  Done := True;
end;

procedure TRunner.Run(const Args: String; Stop: Boolean);
var Deadline: QWord;
begin
  Done := False;
  Output := '';
  StopAtLine := Stop;
  Worker := TProcessRun.Create('"' + ParamStr(0) + '" ' + Args, ExtractFileDir(ParamStr(0)),
    '', ['LAPIS_TEST_VALUE=ok'], Line, Finish);
  Worker.Start;
  Deadline := GetTickCount64 + 5000;
  while not Done and (GetTickCount64 < Deadline) do CheckSynchronize(20);
  Check(Done and (Aborted = Stop), 'completion or timeout ' + Output);
end;

procedure Workers;
var Sink: TRunner;
begin
  Sink := TRunner.Create;
  try
    Sink.Run('--output', False);
    Check((Sink.Code = 17) and (Sink.Output = UTF8String('ok|café😀|last|')), 'UTF-8 output ' + Sink.Output);
    Sink.Run('--wait', True);
    Check((Sink.Code <> 0) and (Sink.Output = 'ready|'), 'cancel worker');
  finally Sink.Free end;
end;

procedure Child;
var
  Raw: UTF8String;
  Written: DWORD;
begin
  if ParamStr(1) = '--wait' then begin
    Raw := 'ready'#10;
    WriteFile(GetStdHandle(STD_OUTPUT_HANDLE), Raw[1], Length(Raw), Written, nil);
    Sleep(15000);
  end else begin
    Raw := SysUtils.GetEnvironmentVariable('LAPIS_TEST_VALUE') + UTF8String(#13#10'café😀'#10'last');
    WriteFile(GetStdHandle(STD_OUTPUT_HANDLE), Raw[1], Length(Raw), Written, nil);
  end;
  Halt(17);
end;

procedure Database;
var
  Root, DB, Err: String;
  Commands: TArray<TCompileCommand>;
begin
  Root := ExtractFilePath(ParamStr(0)) + 'database';
  ForceDirectories(Root);
  DB := Root + '\compile_commands.json';
  if FileExists(DB) then SysUtils.DeleteFile(DB);
  SetLength(Commands, 1);
  Commands[0].Directory := Root;
  Commands[0].FileName := Root + UTF8String('\café😀.cpp');
  Commands[0].Arguments := SplitCommandLine('g++ "-Ia b" "" -c "café😀.cpp"');
  Check((Length(Commands[0].Arguments) = 5) and (Commands[0].Arguments[1] = '-Ia b')
    and (Commands[0].Arguments[2] = ''), 'quoted arguments');
  Check(WriteCompileCommands(Root, Commands, DB, Err) = ccrWritten, 'write ' + Err);
  Check(Pos('café😀', TFile.ReadAllText(DB)) > 0, 'UTF-8 source name');
  Check(WriteCompileCommands(Root, Commands, DB, Err) = ccrUnchanged, 'timestamp');
  Commands[0].Output := 'main.o';
  Check(WriteCompileCommands(Root, Commands, DB, Err) = ccrWritten, 'replace own');
  Commands[0].FileName := Root + '\other.cpp';
  Check(WriteCompileCommands(Root, Commands, DB, Err) = ccrForeignFileKept, 'foreign');
  TFile.WriteAllText(DB, '{bad');
  Check(WriteCompileCommands(Root, Commands, DB, Err) = ccrForeignFileKept, 'invalid');
  Check(TFile.ReadAllText(DB) = '{bad', 'foreign bytes');
end;

procedure Packages;
var
  Root, Manifest, Flags, Libs: String;
  Names: TArray<String>;
  Ports: TArray<TVcpkgPort>;
  Obj: TJSONData;
  Issues: TStringList;
begin
  Root := ExtractFilePath(ParamStr(0)) + 'packages';
  ForceDirectories(Root + '\ports\fmt');
  Manifest := Root + '\vcpkg.json';
  TFile.WriteAllText(Manifest, '{"name":"test","dependencies":[{"name":"fmt","features":["a"]},"drop"]}');
  WriteManifestDeps(Manifest, ['fmt', 'zlib']);
  Names := ReadManifestDeps(Manifest);
  Check((Length(Names) = 2) and (Names[0] = 'fmt') and (Names[1] = 'zlib'), 'dependencies');
  Obj := GetJSON(TFile.ReadAllText(Manifest));
  try
    Check(Obj.GetPath('dependencies[0].features[0]').AsString = 'a', 'retain features');
    Check(Obj.GetPath('name').AsString = 'test', 'retain manifest name');
  finally Obj.Free end;
  TFile.WriteAllText(Root + '\ports\fmt\vcpkg.json',
    '{"name":"fmt","version":"12.2","port-version":3,"description":["one","two"]}');
  Ports := LoadVcpkgPorts(Root);
  Check((Length(Ports) = 1) and (Ports[0].Version = '12.2#3') and
    (Ports[0].Description = 'one two'), 'port metadata');
  TFile.WriteAllText(Root + '\ports\fmt\vcpkg.json',
    '{"name":"fmt","version-semver":"3.12.0","port-version":2}');
  Ports := LoadVcpkgPorts(Root);
  Check((Length(Ports) = 1) and (Ports[0].Version = '3.12.0#2'), 'semver with port revision');
  VcpkgMarkInstalled(Manifest, Root, Root);
  Check(not VcpkgNeedsInstall(Manifest, Root, Root), 'install marker');
  WriteManifestDeps(Manifest, ['fmt']);
  Check(VcpkgNeedsInstall(Manifest, Root, Root), 'changed dependencies');
  Issues := TStringList.Create;
  try
    VcpkgBuildFlags(Manifest, Root, 'x64-mingw-static', Flags, Libs, Issues);
    Check((Issues.Count = 1) and (Pos('fmt', Issues[0]) > 0), 'missing dependency');
  finally Issues.Free end;
end;

type
  TLanguageProbe = class
    Ready, Changed: Boolean;
    Diagnostics, Offset: Integer;
    procedure Initialized(Value: TJSONValue; const Error: String);
    procedure Notify(const Method: String; Params: TJSONValue);
  end;

procedure TLanguageProbe.Initialized(Value: TJSONValue; const Error: String);
begin
  Check((Error = '') and Assigned(Value.FindPath('capabilities')), 'clangd initialize ' + Error);
  Ready := True;
end;

procedure TLanguageProbe.Notify(const Method: String; Params: TJSONValue);
var Items: TJSONArray;
begin
  if Method <> 'textDocument/publishDiagnostics' then Exit;
  Items := Params.FindPath('diagnostics') as TJSONArray;
  Diagnostics := Items.Count;
  if Diagnostics > 0 then Offset := Items.Items[0].GetPath('range.start.character').AsInteger;
  Changed := True;
end;

procedure Await(var Flag: Boolean; const Name: String);
var Deadline: QWord;
begin
  Deadline := GetTickCount64 + 15000;
  while not Flag and (GetTickCount64 < Deadline) do CheckSynchronize(20);
  Check(Flag, Name);
end;

procedure LanguageServer;
var
  Client: TLspClient;
  Probe: TLanguageProbe;
  Exe, Path, Uri, Err, Prefix: String;
  Expected: Integer;
begin
  Exe := ExpandFileName('third_party\toolchains\llvm-mingw\bin\clangd.exe');
  Path := ExtractFilePath(ParamStr(0)) + UTF8String('probe café😀.cpp');
  Uri := PathToUri(Path);
  Check((UriToPath(Uri) = Path) and (Pos('%F0%9F%98%80', Uri) > 0), 'UTF-8 file URI ' + Uri);
  Prefix := UTF8String('int main(){ /* é中😀 */ return ');
  Check(TryLspOffset(Prefix, Length(Prefix) + 1, Expected), 'expected LSP position');
  Client := TLspClient.Create;
  Probe := TLanguageProbe.Create;
  try
    Client.OnNotification := Probe.Notify;
    Check(Client.Start(Exe, '--background-index=false --pch-storage=memory --log=error',
      ExtractFileDir(Exe), Err), 'clangd startup ' + Err);
    Client.Request('initialize', TJSONObject.Create(['capabilities', TJSONObject.Create]), Probe.Initialized);
    Await(Probe.Ready, 'initialize response');
    Client.Notify('initialized', TJSONObject.Create);
    Client.Notify('textDocument/didOpen', TJSONObject.Create(['textDocument',
      TJSONObject.Create(['uri', Uri, 'languageId', 'cpp', 'version', 1, 'text', Prefix + 'missing; }'])]));
    Await(Probe.Changed, 'diagnostics');
    Check((Probe.Diagnostics = 1) and (Probe.Offset = Expected), 'clangd UTF-16 range');
    Probe.Changed := False;
    Client.Notify('textDocument/didChange', TJSONObject.Create(['textDocument',
      TJSONObject.Create(['uri', Uri, 'version', 2]), 'contentChanges',
      TJSONArray.Create([TJSONObject.Create(['text', Prefix + '42; }'])])]));
    Await(Probe.Changed, 'updated diagnostics');
    Check(Probe.Diagnostics = 0, 'fixed buffer');
    Client.Notify('textDocument/didClose', TJSONObject.Create(['textDocument', TJSONObject.Create(['uri', Uri])]));
    Client.Stop;
    Check(not Client.Running and not FileExists(Path), 'clangd shutdown');
  finally
    Client.Free;
    Probe.Free;
  end;
end;

procedure ProfileOptions(Profile: TdevCompilerSet); forward;

procedure BuildFixture(Clang: Boolean);
var
  Compiler: TdevCompilerSet;
  Root, Bin, Build, Source, Output, Target, Working: String;
  Args: TArray<String>;
begin
  Root := ExpandFileName('third_party\toolchains\');
  if Clang then Bin := 'llvm-mingw' else Bin := 'winlibs-gcc';
  Compiler := TdevCompilerSet.Create(Root + Bin + '\bin', Clang);
  try
    ProfileOptions(Compiler);
    Check(VcpkgTriplet(Compiler) = 'x64-mingw-static', 'target architecture');
    Check(Pos(Compiler.Version, VcpkgCompilerKey(Compiler)) > 0, 'compiler key');
    Source := ExpandFileName('tests\cmake\project\src\main.cpp');
    Check(FindCMakeRoot(Source) = ExpandFileName('tests\cmake\project'), 'CMake root');
    Build := CMakeBuildDir(ExtractFilePath(ParamStr(0)), Compiler);
    CMakeEnsureFileApiQuery(Build);
    Check(RunCommand(Root + 'cmake\bin\cmake.exe',
      ['-S', FindCMakeRoot(Source), '-B', Build, '-G', 'Ninja',
       '-DCMAKE_MAKE_PROGRAM=' + Root + 'ninja\ninja.exe',
       '-DCMAKE_C_COMPILER=' + Compiler.CC, '-DCMAKE_CXX_COMPILER=' + Compiler.CXX,
       '-DCMAKE_EXPORT_COMPILE_COMMANDS=ON'], Output, [poNoConsole,poStderrToOutput]),
      'configure failed ' + Output);
    Target := CMakeExecutableFor(Build, Source);
    Check(ExtractFileName(Target) = 'shapes.exe', 'File API executable ' + Target);
    Check(CMakeCompileCommandFor(Build, Source, Working, Args) and
      (Length(Args) > 1) and SameFilePath(Working, Build), 'CMake command');
    Check(RunCommand(Root + 'cmake\bin\cmake.exe', ['--build', Build], Output,
      [poNoConsole,poStderrToOutput]), 'build failed ' + Output);
    Check(RunCommand(Target, [], Output, [poNoConsole]) and
      (Trim(Output) = '3x4 area=12 checksum=102740997'), 'fixture output ' + Output);
  finally Compiler.Free end;
end;

procedure ProfileOptions(Profile: TdevCompilerSet);
var Flags: TCompilerFlags; Values: TCompilerOptionsValues; Bad: Boolean;
begin
  Values := TCompilerOptionsValues.FromString('0000002200100000000000000');
  Flags := Profile.Flags(Values, False);
  Check((Flags.C = ' -O2 -m64 -Wall') and (Flags.Cpp = Flags.C) and
    (Flags.Link = ' -m64'), 'legacy options');
  Values := TCompilerOptionsValues.FromString('0;0;0;0;0;0;3;2;18;0;1;1;0;0;0;0;0;0;1;0;0;1;1;0;0;1');
  Flags := Profile.Flags(Values, False);
  Check((Pos('-std=c++17', Flags.Cpp) <> 0) and (Pos('-std=', Flags.C) = 0)
    and (Pos('-Wextra', Flags.C) <> 0) and (Pos('-pipe', Flags.Cpp) <> 0), 'C++ dialect and common flags');
  Check((Flags.Make = ' -j1') and (Flags.Link = ' -m64 -g3 -s'), 'make and link flags');
  Values[8] := 13;
  Flags := Profile.Flags(Values, True);
  Check((Pos('-std=c17', Flags.C) <> 0) and (Pos('-std=', Flags.Cpp) = 0)
    and (Pos('-O3', Flags.Cpp) = 0) and (Pos(' -s', Flags.Link) = 0), 'C dialect, debug preserves symbols');
  Bad := False;
  Values[8] := 999;
  try Profile.Flags(Values, False) except on E: Exception do Bad := True end;
  Check(Bad, 'bad compiler option rejected');
end;

procedure MI;
var
  R: TMIRecord;
begin
  Check(ParseMILine(BytesOf('(gdb) '#13#10)) = nil, 'prompt');
  R := ParseMILine(BytesOf('78^done,stack=[frame={level="0",func="main"},frame={level="1",func="caller"}]'#13#10));
  try
    Check((R.Kind = mrResult) and (R.Token = 78) and (R.Cls = 'done'), 'result');
    Check(R.Results.Get('stack').Items[1].S('func') = 'caller', 'nested frame');
  finally R.Free end;
  R := ParseMILine(BytesOf('~"a\042b\n"'));
  try
    Check((R.Kind = mrConsole) and (R.Text = 'a"b'#10), 'stream');
  finally R.Free end;
  Check(MIQuote('a\"b') = '"a\\\"b"', 'quote');
end;

begin
  SetMultiByteConversionCodePage(CP_UTF8);
  SetMultiByteFileSystemCodePage(CP_UTF8);
  SetMultiByteRTLFileSystemCodePage(CP_UTF8);
  if (ParamStr(1) = '--output') or (ParamStr(1) = '--wait') then Child;
  Workers;
  Check(SizeOf(Pointer) = 8, 'expected 64-bit');
  Positions;
  MI;
  Reader;
  Database;
  Packages;
  if (ParamStr(1) = '--lsp') or (ParamStr(1) = '--toolchains') then LanguageServer;
  if ParamStr(1) = '--toolchains' then begin
    BuildFixture(False);
    BuildFixture(True);
  end;
  WriteLn(Checks, ' checks passed');
end.
