// SPDX-License-Identifier: GPL-2.0-or-later
unit IdePolishFormatTests;

{$mode delphi}{$H+}

interface

uses fpcunit, testregistry;

type
  TFormatProcessTests = class(TTestCase)
  published
    procedure TimeoutStopsDescendantAndReleasesFiles;
    procedure CompletionPreservesOutputAndStatus;
    procedure SuccessfulHelperMayKeepHandles;
    procedure RejectDamagedFormatterOutput;
  end;

implementation

uses Windows, SysUtils, Forms, ComCtrls, LclEditor, FormatSupport, FpcFiles;

function Peer(const Mode: String): String;
begin
  Result := '"' + ParamStr(0) + '" --format-peer-' + Mode;
end;

procedure StartChild(LeaveRunning: Boolean);
var SI: TStartupInfoW; PI: TProcessInformation; Command: UnicodeString;
begin
  SI := Default(TStartupInfoW);
  SI.cb := SizeOf(SI);
  SI.dwFlags := STARTF_USESTDHANDLES;
  SI.hStdInput := GetStdHandle(STD_INPUT_HANDLE);
  SI.hStdOutput := GetStdHandle(STD_OUTPUT_HANDLE);
  SI.hStdError := GetStdHandle(STD_ERROR_HANDLE);
  if LeaveRunning then Command := UTF8Decode(Peer('helper'))
  else Command := UTF8Decode(Peer('child'));
  if not CreateProcessW(nil, PWideChar(Command), nil, nil, True, CREATE_NO_WINDOW,
    nil, nil, SI, PI) then Halt(3);
  CloseHandle(PI.hThread);
  CloseHandle(PI.hProcess);
  if LeaveRunning then begin
    TFile.WriteAllText('child.pid', IntToStr(PI.dwProcessId));
    WriteLn('ready');
    Halt(0);
  end;
  Sleep(8000);
  Halt(4);
end;

function ScratchCount: Integer;
begin
  Result := Length(TDirectory.GetFiles(GetTempDir(False), 'lapis-fmt-*'));
end;

procedure TFormatProcessTests.TimeoutStopsDescendantAndReleasesFiles;
var
  Dir, Marker: String;
  ID: TGUID;
  OutB, ErrB: TBytes;
  Code: DWORD;
  Child: THandle;
  Before: Integer;
  Stopped: Boolean;
begin
  CreateGUID(ID);
  Dir := ExtractFilePath(ParamStr(0)) + 'format test ' + GUIDToString(ID);
  AssertTrue(CreateDir(Dir));
  Marker := Dir + '\child.pid';
  try
    Before := ScratchCount;
    AssertFalse(RunWithInput(Peer('parent'), Dir, BytesOf('input'), OutB, ErrB, Code, 2000));
    AssertTrue('The child must have started before the timeout', FileExists(Marker));
    Child := OpenProcess(SYNCHRONIZE, False, StrToInt(TFile.ReadAllText(Marker)));
    if Child <> 0 then
      try
        Stopped := WaitForSingleObject(Child, 500) = WAIT_OBJECT_0;
        // Even a failing test waits for its own self-limiting peer to exit.
        if not Stopped then WaitForSingleObject(Child, 6000);
        AssertTrue('Timed-out command left a live descendant', Stopped);
      finally CloseHandle(Child) end;
    AssertEquals('Timeout left redirected files behind', Before, ScratchCount);
  finally
    SysUtils.DeleteFile(Marker);
    RemoveDir(Dir);
  end;
end;

procedure TFormatProcessTests.CompletionPreservesOutputAndStatus;
var OutB, ErrB: TBytes; Code: DWORD; Before: Integer;
begin
  Before := ScratchCount;
  AssertTrue(RunWithInput(Peer('output'), ExtractFileDir(ParamStr(0)), nil, OutB, ErrB, Code, 5000));
  AssertEquals(17, Integer(Code));
  AssertEquals('stdout', Trim(StringOf(OutB)));
  AssertEquals('stderr', Trim(StringOf(ErrB)));
  AssertEquals('Completed command left redirected files behind', Before, ScratchCount);
end;

procedure TFormatProcessTests.SuccessfulHelperMayKeepHandles;
var Dir, Marker: String; ID: TGUID; Child: THandle;
    OutB, ErrB: TBytes; Code: DWORD; Before: Integer;
begin
  CreateGUID(ID);
  Dir := ExtractFilePath(ParamStr(0)) + 'helper ' + GUIDToString(ID);
  AssertTrue(CreateDir(Dir));
  Marker := Dir + '\child.pid';
  Before := ScratchCount;
  try
    try
      AssertTrue(RunWithInput(Peer('launch'), Dir, nil, OutB, ErrB, Code, 5000));
      AssertEquals(0, Integer(Code));
      AssertEquals('ready', Trim(StringOf(OutB)));
      AssertTrue(FileExists(Marker));
    finally
      if FileExists(Marker) then begin
        Child := OpenProcess(SYNCHRONIZE, False, StrToInt(TFile.ReadAllText(Marker)));
        AssertTrue('Successful helper must survive its launcher', Child <> 0);
        try
          AssertTrue(WaitForSingleObject(Child, 0) = WAIT_TIMEOUT);
          AssertTrue(WaitForSingleObject(Child, 5000) = WAIT_OBJECT_0);
        finally CloseHandle(Child) end;
      end;
    end;
    AssertEquals(Before, ScratchCount);
  finally
    SysUtils.DeleteFile(Marker);
    RemoveDir(Dir);
  end;
end;

procedure TFormatProcessTests.RejectDamagedFormatterOutput;
const Original = 'int   answer = 42;';
var
  Dir, Exe, Previous, Why: String;
  Host: TForm; Tabs: TPageControl; E: TEditor;
  procedure Reject(const Mode: String);
  begin
    DefaultFormatStyle := '--format-peer-' + Mode;
    AssertFalse(Mode, ClangFormatEditor(E, Why));
    AssertTrue(Why <> '');
    AssertEquals(Original, E.BufferText);
    AssertTrue(E.Text.Modified);
  end;
begin
  // First lookup location relative to this disposable test executable.
  Dir := ExtractFilePath(ParamStr(0)) + 'Toolchains\llvm-mingw\bin';
  Exe := Dir + '\clang-format.exe';
  ForceDirectories(Dir);
  if not CopyFileW(PWideChar(UTF8Decode(ParamStr(0))), PWideChar(UTF8Decode(Exe)), True) then
    RaiseLastOSError;
  Previous := DefaultFormatStyle;
  Host := TForm.CreateNew(nil);
  try
    Tabs := TPageControl.Create(Host);
    Tabs.Parent := Host;
    E := TEditor.Create(Tabs);
    E.PageControl := Tabs;
    E.Text.SelText := Original;
    Reject('header');
    Reject('missing');
    Reject('malformed');
    Reject('invalid');
    Reject('bad-utf8');
    Reject('past-end');
    Reject('split');
    Reject('fraction');
    DefaultFormatStyle := '--format-peer-ok';
    AssertTrue(ClangFormatEditor(E, Why));
    AssertEquals('int answer = 42;', E.BufferText);
    E.Text.Undo;
    AssertEquals(Original, E.BufferText);
    E.Text.Undo;
    AssertEquals('', E.BufferText);
  finally
    Host.Free;
    DefaultFormatStyle := Previous;
    SysUtils.DeleteFile(Exe);
  end;
end;

initialization
  if ParamStr(1) = '--format-peer-header' then begin WriteLn('{"Cursor":0}'); Halt(0) end;
  if ParamStr(1) = '--format-peer-missing' then begin WriteLn('{}'); Write('bad'); Halt(0) end;
  if ParamStr(1) = '--format-peer-malformed' then begin WriteLn('{x'); Write('bad'); Halt(0) end;
  if ParamStr(1) = '--format-peer-invalid' then begin WriteLn('{"Cursor":0}'); Write('x'#0'y'); Halt(0) end;
  if ParamStr(1) = '--format-peer-ok' then begin WriteLn('{"Cursor":4}'); Write('int answer = 42;'); Halt(0) end;
  if ParamStr(1) = '--format-peer-bad-utf8' then begin WriteLn('{"Cursor":0}'); Write(#$C3'x'); Halt(0) end;
  if ParamStr(1) = '--format-peer-past-end' then begin WriteLn('{"Cursor":2}'); Write('x'); Halt(0) end;
  if ParamStr(1) = '--format-peer-split' then begin WriteLn('{"Cursor":1}'); Write(#$C3#$A9); Halt(0) end;
  if ParamStr(1) = '--format-peer-fraction' then begin WriteLn('{"Cursor":0.5}'); Write('x'); Halt(0) end;
  if ParamStr(1) = '--format-peer-parent' then StartChild(False);
  if ParamStr(1) = '--format-peer-launch' then StartChild(True);
  if ParamStr(1) = '--format-peer-helper' then begin Sleep(1300); Halt(0) end;
  if ParamStr(1) = '--format-peer-child' then begin
    TFile.WriteAllText('child.pid', IntToStr(GetCurrentProcessId));
    Sleep(5000);
    Halt(0);
  end;
  if ParamStr(1) = '--format-peer-output' then begin
    WriteLn('stdout');
    WriteLn(StdErr, 'stderr');
    Halt(17);
  end;
  RegisterTest(TFormatProcessTests);
end.
