// SPDX-License-Identifier: GPL-2.0-or-later
unit IdePolishOptionsTests;
{$mode delphi}{$H+}

interface

uses Classes, SysUtils, fpcunit, testregistry, CompilerProfile, LclCompilerSets;

type
  TOptionsTests = class(TTestCase)
  private
    FDir, FIni: String;
    FDialog: TCompilerSetsDialog;
    procedure SubmitChange(Data: PtrInt);
    function Fixture: TdevCompilerSet;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure FinalHeaderWithoutNewline;
    procedure InvalidPrioritySurvivesSelectionChange;
    procedure CompilerFoldersRoundTrip;
    procedure CompilerSavePreservesUnknownKeys;
    procedure MissingCustomFolderFallsBack;
    procedure FailedSaveKeepsLiveSettings;
    procedure InvalidCompilerKeepsLiveSettings;
  end;

implementation

uses Windows, Forms, Controls, StdCtrls, ComCtrls, IniFiles, LclProjectOptions, DevProject, ProjectTypes, FpcFiles;

procedure TOptionsTests.SetUp;
var ID: TGUID;
begin
  CreateGUID(ID);
  FDir := ExtractFilePath(ParamStr(0)) + GUIDToString(ID);
  CreateDir(FDir);
  FIni := FDir + '\fixture.ini';
end;

procedure TOptionsTests.TearDown;
begin
  SysUtils.DeleteFile(FIni);
  SysUtils.DeleteFile(FDir + '\gcc.exe');
  SysUtils.DeleteFile(FDir + '\g++.exe');
  RemoveDir(FDir);
end;

function TOptionsTests.Fixture: TdevCompilerSet;
begin
  // Fake only the discovery probes. No installed C++ compiler or user INI needed.
  if not CopyFileW(PWideChar(UTF8Decode(ParamStr(0))), PWideChar(UTF8Decode(FDir + '\gcc.exe')), True) then
    RaiseLastOSError;
  TFile.WriteAllText(FDir + '\g++.exe', '');
  Result := TdevCompilerSet.Create(FDir, False);
  Result.Key := 'fixture';
end;

procedure TOptionsTests.FinalHeaderWithoutNewline;
const Original = '[Project]'#10'UnitCount=1'#10'Unknown=keep'#10'[Unit1]'#10'FileName=a.cpp'#10'[VersionInfo]';
var P: TDevProject; O: TProjOptions;
begin
  TFile.WriteAllText(FIni, Original);
  P := TDevProject.Create(FIni);
  O := TProjOptions.Create;
  try
    O.Assign(P.Options);
    O.VersionInfo.Build := 42;
    P.SaveOptions(P.Name, O, P.Units);
    AssertEquals(42, P.Options.VersionInfo.Build);
    AssertEquals(Original + #10'Build=42', TFile.ReadAllText(FIni));
  finally O.Free; P.Free end;
end;

procedure TOptionsTests.InvalidPrioritySurvivesSelectionChange;
const Original = '[Project]'#10'UnitCount=2'#10'[Unit1]'#10'FileName=a.cpp'#10'[Unit2]'#10'FileName=b.cpp';
var
  P: TDevProject; S: TdevCompilerSet; D: TProjectDialog;
  Pages: TPageControl; Files: TTabSheet; Units: TListBox; Priority: TEdit;
  OK: TButton; I: Integer; Error: String;
begin
  TFile.WriteAllText(FIni, Original);
  S := Fixture;
  P := TDevProject.Create(FIni);
  try
    D := TProjectDialog.CreateFor(P, S);
    try
      Pages := nil; OK := nil; Units := nil; Priority := nil;
      for I := 0 to D.ControlCount - 1 do begin
        if D.Controls[I] is TPageControl then Pages := TPageControl(D.Controls[I]);
        if (D.Controls[I] is TButton) and TButton(D.Controls[I]).Default then OK := TButton(D.Controls[I]);
      end;
      AssertTrue(Assigned(Pages) and Assigned(OK));
      Files := Pages.Pages[1];
      for I := 0 to Files.ControlCount - 1 do begin
        if Files.Controls[I] is TListBox then Units := TListBox(Files.Controls[I]);
        if Files.Controls[I] is TEdit then Priority := TEdit(Files.Controls[I]);
      end;
      AssertTrue(Assigned(Units) and Assigned(Priority));
      Pages.ActivePage := Files;
      Priority.Text := '12';
      Priority.Text := '12x';
      Units.ItemIndex := 1;
      Units.OnClick(Units);
      Pages.ActivePageIndex := 0;
      Error := '';
      try OK.Click except on E: Exception do Error := E.Message end;
      AssertTrue('Report the invalid priority', Pos('priority', Error) > 0);
      AssertEquals(Original, TFile.ReadAllText(FIni));
      AssertTrue(Pages.ActivePage = Files);
      AssertEquals(0, Units.ItemIndex);
      AssertEquals('12x', Priority.Text);
      Priority.Text := '1234';
      OK.Click;
      AssertEquals(1234, P.UnitAt(0).Priority);
    finally D.Free end;
  finally P.Free; S.Free end;
end;

procedure TOptionsTests.CompilerFoldersRoundTrip;
var S: TdevCompilerSet; Folder: String;
begin
  S := Fixture;
  try
    Folder := FDir + '\headers;v2 with spaces';
    S.CDir.Add(Folder);
    S.LibDir.Add(Folder);
    S.LibDir.Add(FDir + '\lib');
    SaveCompilerSets(FIni, [S]);
    LoadCompilerSets(FIni, [S], nil);
    AssertEquals(1, S.CDir.Count);
    AssertEquals(Folder, S.CDir[0]);
    AssertEquals(2, S.LibDir.Count);
    AssertEquals(Folder, S.LibDir[0]);
    AssertEquals(FDir + '\lib', S.LibDir[1]);
  finally S.Free end;
end;

procedure TOptionsTests.CompilerSavePreservesUnknownKeys;
var S: TdevCompilerSet; Ini: TMemIniFile;
begin
  S := Fixture;
  try
    TFile.WriteAllText(FIni, '[CompilerSet fixture]'#13#10'OtherTool=keep'#13#10'gcc=old.exe');
    SaveCompilerSets(FIni, [S]);
    Ini := TMemIniFile.Create(FIni);
    try
      AssertEquals('gcc.exe', Ini.ReadString(S.SettingsSection, 'gcc', ''));
      AssertEquals('keep', Ini.ReadString(S.SettingsSection, 'OtherTool', ''));
    finally Ini.Free end;
  finally S.Free end;
end;

procedure TOptionsTests.MissingCustomFolderFallsBack;
var S: TdevCompilerSet; Messages: TStringList;
begin
  S := Fixture;
  Messages := TStringList.Create;
  try
    S.Custom := True;
    TFile.WriteAllText(FIni, '[CompilerSet fixture]'#13#10'Bins=' + FDir + '\missing');
    LoadCompilerSets(FIni, [S], Messages);
    AssertEquals(1, Messages.Count);
    AssertTrue(Pos('missing', Messages[0]) > 0);
    AssertEquals(FDir, S.BinDir[0]);
    AssertEquals(FDir + '\gcc.exe', S.CC);
  finally Messages.Free; S.Free end;
end;

procedure TOptionsTests.SubmitChange(Data: PtrInt);
var I: Integer; C: TComponent;
begin
  for I := 0 to FDialog.ComponentCount - 1 do begin
    C := FDialog.Components[I];
    if (C is TEdit) and (TEdit(C).Text = '-DOLD') then TEdit(C).Text := '-DNEW';
    if (C is TButton) and TButton(C).Default then begin
      TButton(C).Click;
      Exit;
    end;
  end;
  FDialog.ModalResult := mrCancel;
end;

procedure TOptionsTests.FailedSaveKeepsLiveSettings;
var S: TdevCompilerSet; Refused: Boolean;
begin
  S := Fixture;
  FDialog := TCompilerSetsDialog.Create(nil);
  try
    S.CompOpt := '-DOLD';
    S.MakeName := S.GccName;
    S.GdbName := S.GccName;
    S.WindresName := S.GccName;
    S.GprofName := S.GccName;
    Application.QueueAsyncCall(SubmitChange, 0);
    Refused := False;
    try
      FDialog.Edit([S], 0, FDir); // A directory cannot be replaced by an INI file.
    except
      on E: EOSError do Refused := True;
    end;
    AssertTrue('Expected a file replacement error', Refused);
    AssertEquals('-DOLD', S.CompOpt);
    Application.QueueAsyncCall(SubmitChange, 0);
    AssertTrue(FDialog.Edit([S], 0, FIni));
    AssertEquals('-DNEW', S.CompOpt);
  finally FDialog.Free; S.Free end;
end;

procedure TOptionsTests.InvalidCompilerKeepsLiveSettings;
var S: TdevCompilerSet; V: TSetValues;
begin
  S := Fixture;
  try
    V := ValuesOf(S);
    V.CompOpt := '-DNEW';
    V.Programs[1] := 'missing.exe';
    AssertTrue(Pos('missing.exe', ApplyValues(S, V)) > 0);
    AssertEquals('', S.CompOpt);
    AssertEquals(FDir + '\g++.exe', S.CXX);
  finally S.Free end;
end;

initialization
  RegisterTest(TOptionsTests);
end.
