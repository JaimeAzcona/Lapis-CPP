// SPDX-License-Identifier: GPL-2.0-or-later
unit IdePolishDebugTests;
{$mode delphi}{$H+}

interface

uses Classes, SysUtils, Forms, ComCtrls, LclDebug, FPCUnit, TestRegistry;

type
  TDebugStateTests = class(TTestCase)
  private
    Host: TForm;
    Debugger: TDebugController;
    State: TStringList;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure PreserveWatchSpelling;
    procedure PreserveCommandSpelling;
  end;

  TDebugOwnerTests = class(TTestCase)
  published
    procedure DirectProjectSwitch;
    procedure ReopenWithReadOnlyLayout;
  end;

implementation

uses Windows, LclMain, LclDebugState, Recovery, FpcFiles;

procedure TDebugStateTests.SetUp;
var Left, Bottom: TPageControl;
begin
  Host := TForm.CreateNew(nil);
  Left := TPageControl.Create(Host);
  Left.Parent := Host;
  Bottom := TPageControl.Create(Host);
  Bottom.Parent := Host;
  Debugger := TDebugController.Create(Left, Bottom);
  State := TStringList.Create;
end;

procedure TDebugStateTests.TearDown;
begin
  State.Free;
  Debugger.Free;
  Host.Free;
end;

procedure TDebugStateTests.PreserveWatchSpelling;
begin
  Debugger.AddWatch('x');
  Debugger.AddWatch('X');
  Debugger.AddWatch('x');
  Debugger.ExportState(State, '', nil, True);
  AssertEquals('Only exact duplicate expressions are redundant', 2, State.Count);
  AssertEquals('x', State.Values['Watch0']);
  AssertEquals('X', State.Values['Watch1']);
  State.Add('Watch2=x');
  Debugger.ImportState(State, '', nil, True);
  AssertEquals(2, Debugger.Watches.Count);
  AssertEquals('x', Debugger.Watches[0]);
  AssertEquals('X', Debugger.Watches[1]);
end;

procedure TDebugStateTests.PreserveCommandSpelling;
begin
  Debugger.RememberCommand('print x');
  Debugger.RememberCommand('print X');
  Debugger.RememberCommand('print x');
  Debugger.ExportState(State, '', nil, True);
  AssertEquals('Only the repeated command moves to the end', 2, State.Count);
  AssertEquals('print X', State.Values['Command0']);
  AssertEquals('print x', State.Values['Command1']);
  State.Add('Command2=print X');
  Debugger.ImportState(State, '', nil, True);
  AssertEquals(2, Debugger.History.Count);
  AssertEquals('print x', Debugger.History[0]);
  AssertEquals('print X', Debugger.History[1]);
end;

procedure TDebugOwnerTests.DirectProjectSwitch;
var
  ID: TGUID;
  Dir, Config, Store, Name: String;
  Values: TStringList;
  Lines: TArray<Integer>;
  procedure MakeProject(const Base: String);
  begin
    TFile.WriteAllText(Dir + Base + '.cpp', 'int x;'#13#10'int main() { return x; }'#13#10);
    TFile.WriteAllText(Dir + Base + '.dev',
      '[Project]'#13#10'UnitCount=1'#13#10'[Unit1]'#13#10'FileName=' + Base + '.cpp'#13#10);
  end;
begin
  AssertTrue(MainForm = nil);
  Config := RecoveryConfig;
  CreateGUID(ID);
  Dir := ExtractFilePath(ParamStr(0)) + 'debug ' + GUIDToString(ID) + '\';
  AssertTrue(CreateDir(ExcludeTrailingPathDelimiter(Dir)));
  Values := TStringList.Create;
  Store := '';
  try
    MakeProject('a');
    MakeProject('b');
    Application.CreateForm(TMainForm, MainForm);
    Store := StandaloneStateFile(RecoveryConfig, Dir + 'a.cpp');
    Values.Add('Breakpoint0=1,' + Dir + 'a.cpp');
    WriteDebugSection(Store, ['Breakpoint'], Values);
    MainForm.OpenFile(Dir + 'a.dev');
    MainForm.Debugger.AddWatch('from_a');
    MainForm.Debugger.RememberCommand('print from_a');
    MainForm.Debugger.ToggleBreakpoint(Dir + 'a.cpp', 2);
    // Opening B directly bypasses CloseProject. A's source tab remains open.
    MainForm.OpenFile(Dir + 'b.dev');
    AssertEquals(0, MainForm.Debugger.Watches.Count);
    AssertEquals(0, MainForm.Debugger.History.Count);
    MainForm.Debugger.AddWatch('from_b');
    MainForm.SaveDebugState;
    ReadDebugSection(Dir + 'a.layout', Values);
    AssertEquals('Outgoing project watch', 'from_a', Values.Values['Watch0']);
    AssertEquals('print from_a', Values.Values['Command0']);
    AssertEquals('2,a.cpp', Values.Values['Breakpoint0']);
    ReadDebugSection(Store, Values);
    AssertEquals('Standalone breakpoint must remain independent',
      '1,' + Dir + 'a.cpp', Values.Values['Breakpoint0']);
    AssertEquals('', Values.Values['Breakpoint1']);
    MainForm.OpenFile(Dir + 'a.dev');
    AssertEquals(1, MainForm.Debugger.Watches.Count);
    AssertEquals('from_a', MainForm.Debugger.Watches[0]);
    AssertEquals(1, MainForm.Debugger.History.Count);
    AssertEquals('print from_a', MainForm.Debugger.History[0]);
    Lines := MainForm.Debugger.BreakpointLines(Dir + 'a.cpp');
    AssertEquals(1, Length(Lines));
    AssertEquals(2, Lines[0]);
    ReadDebugSection(Dir + 'b.layout', Values);
    AssertEquals('from_b', Values.Values['Watch0']);

    // Reopen A after its descriptor switches units. The old tab is now standalone.
    TFile.WriteAllText(Dir + 'a.dev',
      '[Project]'#13#10'UnitCount=1'#13#10'[Unit1]'#13#10'FileName=b.cpp'#13#10);
    MainForm.OpenFile(Dir + 'a.dev');
    AssertTrue(MainForm.Project.HasFile(Dir + 'b.cpp'));
    AssertFalse(MainForm.Project.HasFile(Dir + 'a.cpp'));
    AssertTrue(Assigned(MainForm.FindEditor(Dir + 'a.cpp')));
    MainForm.SaveDebugState;
    ReadDebugSection(Store, Values);
    AssertEquals('Reopen must preserve the standalone breakpoint',
      '1,' + Dir + 'a.cpp', Values.Values['Breakpoint0']);
    Lines := MainForm.Debugger.BreakpointLines(Dir + 'a.cpp');
    AssertEquals(1, Length(Lines));
    AssertEquals(1, Lines[0]);
    AssertEquals(0, Length(MainForm.Debugger.BreakpointLines(Dir + 'b.cpp')));
    AssertEquals('from_a', MainForm.Debugger.Watches[0]);
    AssertEquals('print from_a', MainForm.Debugger.History[0]);
  finally
    MainForm.Free;
    MainForm := nil;
    if Store <> '' then begin
      SysUtils.DeleteFile(Store);
      SysUtils.DeleteFile(StandaloneStateFile(RecoveryConfig, Dir + 'b.cpp'));
    end;
    RecoveryConfig := Config;
    Values.Free;
    for Name in TArray<String>.Create('a.dev', 'b.dev', 'a.cpp', 'b.cpp', 'a.layout', 'b.layout') do
      SysUtils.DeleteFile(Dir + Name);
    RemoveDir(ExcludeTrailingPathDelimiter(Dir));
  end;
end;

procedure TDebugOwnerTests.ReopenWithReadOnlyLayout;
const
  ProjectUnits = '[Project]'#13#10'UnitCount=2'#13#10'[Unit1]'#13#10'FileName=keep.cpp'#13#10 +
    '[Unit2]'#13#10'FileName=';
  SavedLayout = '[Debugger]'#13#10'Breakpoint0=1,keep.cpp'#13#10'Watch0=old_watch'#13#10'Command0=print old_watch'#13#10;
var
  ID: TGUID;
  Dir, Config, Desc, Layout, Name: String;
  LayoutLock: THandle;
  Lines: TArray<Integer>;

  procedure CheckLiveState;
  begin
    AssertEquals(2, MainForm.Debugger.Watches.Count);
    AssertEquals('new_watch', MainForm.Debugger.Watches[1]);
    AssertEquals(2, MainForm.Debugger.History.Count);
    AssertEquals('print new_watch', MainForm.Debugger.History[1]);
    Lines := MainForm.Debugger.BreakpointLines(Dir + 'keep.cpp');
    AssertEquals(1, Length(Lines));
    AssertEquals(2, Lines[0]);
    AssertEquals(SavedLayout, TFile.ReadAllText(Layout));
  end;

begin
  AssertTrue(MainForm = nil);
  Config := RecoveryConfig;
  CreateGUID(ID);
  Dir := ExtractFilePath(ParamStr(0)) + 'debug ' + GUIDToString(ID) + '\';
  AssertTrue(CreateDir(ExcludeTrailingPathDelimiter(Dir)));
  Desc := Dir + 'project.dev';
  Layout := Dir + 'project.layout';
  LayoutLock := INVALID_HANDLE_VALUE;
  try
    for Name in TArray<String>.Create('keep.cpp', 'removed.cpp', 'added.cpp') do
      TFile.WriteAllText(Dir + Name, 'int x;'#13#10'int main() { return x; }'#13#10);
    TFile.WriteAllText(Desc, ProjectUnits + 'removed.cpp'#13#10);
    TFile.WriteAllText(Layout, SavedLayout);
    // Allow readers while denying the IDE's atomic layout replacement.
    LayoutLock := CreateFileW(PWideChar(UTF8Decode(Layout)), GENERIC_READ, FILE_SHARE_READ,
      nil, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, 0);
    if LayoutLock = INVALID_HANDLE_VALUE then RaiseLastOSError;
    Application.CreateForm(TMainForm, MainForm);
    MainForm.OpenFile(Desc);
    MainForm.OpenFile(Dir + 'removed.cpp');
    MainForm.Debugger.ToggleBreakpoint(Dir + 'keep.cpp', 1);
    MainForm.Debugger.ToggleBreakpoint(Dir + 'keep.cpp', 2);
    MainForm.Debugger.ToggleBreakpoint(Dir + 'removed.cpp', 1);
    MainForm.Debugger.AddWatch('new_watch');
    MainForm.Debugger.RememberCommand('print new_watch');

    MainForm.OpenFile(Desc);
    CheckLiveState;
    AssertEquals(1, Length(MainForm.Debugger.BreakpointLines(Dir + 'removed.cpp')));
    TFile.WriteAllText(Desc, ProjectUnits + 'added.cpp'#13#10);
    MainForm.OpenFile(Desc);
    CheckLiveState;
    AssertTrue(MainForm.Project.HasFile(Dir + 'added.cpp'));
    AssertEquals(0, Length(MainForm.Debugger.BreakpointLines(Dir + 'removed.cpp')));
  finally
    if LayoutLock <> INVALID_HANDLE_VALUE then CloseHandle(LayoutLock);
    MainForm.Free;
    MainForm := nil;
    for Name in TArray<String>.Create('keep.cpp', 'removed.cpp', 'added.cpp') do
      SysUtils.DeleteFile(StandaloneStateFile(RecoveryConfig, Dir + Name));
    RecoveryConfig := Config;
    for Name in TArray<String>.Create('project.dev', 'project.layout', 'keep.cpp', 'removed.cpp', 'added.cpp') do
      SysUtils.DeleteFile(Dir + Name);
    RemoveDir(ExcludeTrailingPathDelimiter(Dir));
  end;
end;

initialization
  RegisterTest(TDebugStateTests);
  RegisterTest(TDebugOwnerTests);
end.
