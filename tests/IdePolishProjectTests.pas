// SPDX-License-Identifier: GPL-2.0-or-later
unit IdePolishProjectTests;
{$mode delphi}{$H+}

interface

uses Classes, SysUtils, FPCUnit, TestRegistry;

type
  TProjectFileTests = class(TTestCase)
  private
    FDir, FDev: String;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure RejectTemplateProjectCollision;
    procedure RejectDuplicateBatchBeforeWriting;
    procedure ResolveAddRemoveFromProjectRoot;
    procedure PreserveUndeclaredSections;
    procedure RefuseInputAsBuildOutput;
    procedure MissingSourceNamesFile;
  end;

implementation

uses DevProject, ProjectTemplates, FpcFiles;

const
  ProjectText = '[Project]'#13#10'UnitCount=1'#13#10'Custom=keep'#13#10 +
    '[Unit1]'#13#10'FileName=main.cpp'#13#10;

procedure TProjectFileTests.SetUp;
var ID: TGUID;
begin
  CreateGUID(ID);
  FDir := ExtractFilePath(ParamStr(0)) + 'project ' + GUIDToString(ID) + '\';
  if not CreateDir(ExcludeTrailingPathDelimiter(FDir)) then RaiseLastOSError;
  FDev := FDir + 'sample.dev';
end;

procedure TProjectFileTests.TearDown;
begin
  SysUtils.DeleteFile(FDev);
  SysUtils.DeleteFile(FDir + 'main.cpp');
  SysUtils.DeleteFile(FDir + 'new file.cpp');
  SysUtils.DeleteFile(FDir + 'fixture.template');
  RemoveDir(ExcludeTrailingPathDelimiter(FDir));
end;

procedure TProjectFileTests.RejectTemplateProjectCollision;
var Created: TStringList; Refused: Boolean;
begin
  TFile.WriteAllText(FDir + 'fixture.template', '[Project]'#13#10'UnitCount=2'#13#10 +
    '[Unit0]'#13#10'CName=main.cpp'#13#10'[Unit1]'#13#10'CName=SAMPLE.dev'#13#10'C=source text');
  Created := TStringList.Create;
  try
    Refused := False;
    try
      CreateProjectFromTemplate(FDir + 'fixture.template', FDev, 'sample', False, '', Created);
    except on E: Exception do Refused := Pos('sample.dev', LowerCase(E.Message)) > 0 end;
    AssertTrue('A source must not be replaced by its project', Refused);
    AssertEquals(0, Created.Count);
    AssertFalse(FileExists(FDir + 'main.cpp') or FileExists(FDev));
  finally Created.Free end;
end;

procedure TProjectFileTests.RejectDuplicateBatchBeforeWriting;
var P: TDevProject; Refused: Boolean;
begin
  TFile.WriteAllText(FDev, ProjectText);
  TFile.WriteAllText(FDir + 'new file.cpp', '');
  P := TDevProject.Create(FDev);
  try
    Refused := False;
    try P.AddUnits([FDir + 'new file.cpp', FDir + '.\NEW FILE.cpp'])
    except on E: Exception do Refused := Pos('already', E.Message) > 0 end;
    AssertTrue('Duplicate path in one selection', Refused);
    AssertEquals(1, P.UnitCount);
    AssertEquals(ProjectText, TFile.ReadAllText(FDev));
  finally P.Free end;
end;

procedure TProjectFileTests.ResolveAddRemoveFromProjectRoot;
var P: TDevProject;
begin
  TFile.WriteAllText(FDev, ProjectText);
  TFile.WriteAllText(FDir + 'new file.cpp', 'content');
  P := TDevProject.Create(FDev);
  try
    P.AddUnits(['.\new file.cpp']);
    AssertEquals(FDir + 'new file.cpp', P.UnitAt(1).Path);
    AssertTrue(P.HasFile('new file.cpp'));
    AssertEquals(FDir + 'new file.cpp', P.Source); // skip the missing first unit
    P.RemoveUnit('main.cpp');
    AssertEquals(1, P.UnitCount);
    AssertEquals('content', TFile.ReadAllText(FDir + 'new file.cpp'));
    AssertTrue(Pos('Custom=keep', TFile.ReadAllText(FDev)) > 0);
  finally P.Free end;
end;

procedure TProjectFileTests.PreserveUndeclaredSections;
const Original = ProjectText + '[Unit2]'#13#10'Other=keep'#13#10;
var P: TDevProject; Refused: Boolean;
begin
  TFile.WriteAllText(FDev, Original);
  TFile.WriteAllText(FDir + 'new file.cpp', '');
  P := TDevProject.Create(FDev);
  try
    Refused := False;
    try P.AddUnits([FDir + 'new file.cpp']) except on E: Exception do Refused := True end;
    AssertTrue('Do not silently activate stale unit sections', Refused);
    AssertEquals(Original, TFile.ReadAllText(FDev));
    AssertEquals(1, P.UnitCount);
  finally P.Free end;
end;

procedure TProjectFileTests.RefuseInputAsBuildOutput;
  procedure CheckCollision(const Target: String);
  var P: TDevProject; Refused: Boolean;
  begin
    TFile.WriteAllText(FDev, '[Project]'#13#10'UnitCount=1'#13#10'OverrideOutput=1'#13#10 +
      'OverrideOutputName=' + Target + #13#10'[Unit1]'#13#10'FileName=main.cpp');
    P := TDevProject.Create(FDev);
    try
      Refused := False;
      try P.BuildOutputs(nil) except on E: Exception do Refused := Pos('output', E.Message) > 0 end;
      AssertTrue('Clean must not delete ' + Target, Refused);
    finally P.Free end;
  end;
begin
  TFile.WriteAllText(FDir + 'main.cpp', 'content');
  CheckCollision('.\MAIN.cpp');
  CheckCollision('sample.dev');
end;

procedure TProjectFileTests.MissingSourceNamesFile;
var P: TDevProject; Msg: String;
begin
  TFile.WriteAllText(FDev, ProjectText);
  P := TDevProject.Create(FDev);
  try
    Msg := '';
    try P.Source except on E: Exception do Msg := E.Message end;
    AssertTrue('Identify the missing source', Pos(FDir + 'main.cpp', Msg) > 0);
  finally P.Free end;
end;

initialization
  RegisterTest(TProjectFileTests);
end.
