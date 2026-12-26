// SPDX-License-Identifier: GPL-2.0-or-later
unit IdePolishDocumentTests;
{$mode delphi}{$H+}

interface

uses Classes, SysUtils, Forms, ComCtrls, LclEditor, fpcunit, testregistry;

type
  TDocumentTests = class(TTestCase)
  private
    FDir, FFile, FCopy, FConfig: String;
    FHost: TForm;
    FTabs: TPageControl;
    E: TEditor;
    function NewEditor: TEditor;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure OverlappingDelimitersPreserveSelection;
    procedure UTF16WithoutNullBytesRejected;
    procedure LockedDestinationKeepsUnsavedEdit;
    procedure UnrepresentableEditKeeps1252File;
    procedure RecoverLeadingCharacterAndLF;
    procedure FailedReplacementKeepsPreviousSnapshot;
  end;

implementation

uses FpcFiles, Recovery;

type
  TRecoveryAccess = class(TRecovery);

function TDocumentTests.NewEditor: TEditor;
begin
  Result := TEditor.Create(FTabs);
  Result.PageControl := FTabs;
  FTabs.ActivePage := Result;
end;

procedure TDocumentTests.SetUp;
var ID: TGUID;
begin
  FConfig := RecoveryConfig;
  CreateGUID(ID);
  FDir := ExtractFilePath(ParamStr(0)) + 'document ' + GUIDToString(ID);
  AssertTrue(CreateDir(FDir));
  FFile := FDir + '\source.cpp';
  FCopy := FDir + '\snapshot.txt';
  RecoveryConfig := FDir;
  FHost := TForm.CreateNew(nil);
  FTabs := TPageControl.Create(FHost);
  FTabs.Parent := FHost;
  E := NewEditor;
end;

procedure TDocumentTests.TearDown;
begin
  FHost.Free;
  RecoveryConfig := FConfig;
  SysUtils.DeleteFile(FFile);
  SysUtils.DeleteFile(FCopy);
  RemoveDir(FDir + '\recovery');
  RemoveDir(FDir);
end;

procedure TDocumentTests.OverlappingDelimitersPreserveSelection;
begin
  E.Text.SelText := '/*/';
  E.Text.SelectAll;
  E.Comment(ccInline);
  AssertEquals('/*' + '/*/' + '*/', E.BufferText);
  E.Text.Undo;
  AssertEquals('/*/', E.BufferText);
  E.Text.Redo;
  E.Text.SelectAll;
  E.Comment(ccInline);
  AssertEquals('/*/', E.BufferText);
end;

procedure TDocumentTests.UTF16WithoutNullBytesRejected;
  procedure Reject(const Bytes: String);
  var Refused: Boolean;
  begin
    TFile.WriteAllText(FCopy, Bytes);
    Refused := False;
    try E.OpenFile(FCopy)
    except on Err: Exception do Refused := Pos('UTF-16', Err.Message) > 0 end;
    AssertTrue('UTF-16 BOM must be refused even without NUL', Refused);
    AssertEquals(FFile, E.FileName);
    AssertTrue(E.Text.Modified);
    AssertEquals('edit', E.BufferText);
  end;
begin
  TFile.WriteAllText(FFile, '');
  E.OpenFile(FFile);
  E.Text.SelText := 'edit';
  Reject(#$FF#$FE#$2D#$4E);
  Reject(#$FE#$FF#$4E#$2D);
  E.Text.Undo;
  AssertEquals('', E.BufferText);
end;

procedure TDocumentTests.LockedDestinationKeepsUnsavedEdit;
var Lock: TFileStream; Refused: Boolean;
begin
  TFile.WriteAllText(FFile, 'disk');
  E.OpenFile(FFile);
  E.Text.SelText := 'edit ';
  Lock := TFileStream.Create(FFile, fmOpenRead or fmShareExclusive);
  try
    Refused := False;
    try E.Save(FFile)
    except on Err: EInOutError do Refused := Pos(FFile, Err.Message) > 0 end;
    AssertTrue('Locked file replacement must fail with its path', Refused);
  finally Lock.Free end;
  AssertTrue(E.Text.Modified);
  AssertEquals('edit disk', E.BufferText);
  AssertEquals('disk', TFile.ReadAllText(FFile));
  AssertEquals(0, Length(TDirectory.GetFiles(FDir, '*.tmp')));
  E.Save(FFile);
  AssertFalse(E.Text.Modified);
  AssertEquals('edit disk', TFile.ReadAllText(FFile));
end;

procedure TDocumentTests.UnrepresentableEditKeeps1252File;
const Original = 'caf'#$E9;
var Refused: Boolean;
begin
  TFile.WriteAllText(FFile, Original);
  E.OpenFile(FFile);
  E.Text.SelText := #$E4#$B8#$AD;
  Refused := False;
  try E.Save(FFile)
  except on Err: Exception do Refused := Pos('Windows-1252', Err.Message) > 0 end;
  AssertTrue(Refused);
  AssertTrue(E.Text.Modified);
  AssertEquals(Original, TFile.ReadAllText(FFile));
  E.Text.Undo;
  AssertEquals('caf'#$C3#$A9, E.BufferText);
end;

procedure TDocumentTests.RecoverLeadingCharacterAndLF;
const Content = #$EF#$BB#$BF'one'#10'two'#10;
var R: TRecoveryAccess; Dirs, Files: TArray<String>;
begin
  R := TRecoveryAccess.Create(60);
  try
    TFile.WriteAllText(FCopy, Content);
    AssertTrue(R.RestoreCopy(E, FCopy));
    AssertEquals(Content, E.BufferText);
    AssertTrue(E.Text.Modified);
    Dirs := TDirectory.GetDirectories(RecoveryRoot);
    AssertEquals(1, Length(Dirs));
    Files := TDirectory.GetFiles(Dirs[0], '*.txt');
    AssertEquals(1, Length(Files));
    AssertEquals(Content, StringOf(TFile.ReadAllBytes(Files[0])));
    TFile.WriteAllText(FCopy, 'another snapshot');
    AssertFalse('Never overwrite a modified tab', R.RestoreCopy(E, FCopy));
    AssertEquals(Content, E.BufferText);
    E.Text.Undo;
    AssertEquals('', E.BufferText);
  finally R.Finish; R.Free end;
end;

procedure TDocumentTests.FailedReplacementKeepsPreviousSnapshot;
var R: TRecoveryAccess; Dirs, Files: TArray<String>; Lock: TFileStream;
begin
  R := TRecoveryAccess.Create(60);
  try
    TFile.WriteAllText(FCopy, 'first');
    AssertTrue(R.RestoreCopy(E, FCopy));
    Dirs := TDirectory.GetDirectories(RecoveryRoot);
    AssertEquals(1, Length(Dirs));
    Files := TDirectory.GetFiles(Dirs[0], '*.txt');
    AssertEquals(1, Length(Files));
    AssertTrue(R.RestoreCopy(NewEditor, FCopy)); // unrelated successful snapshot
    E.Text.Modified := False;
    TFile.WriteAllText(FCopy, 'second');
    Lock := TFileStream.Create(Files[0], fmOpenRead or fmShareExclusive);
    try
      AssertFalse('An unrelated success cannot retire this backup', R.RestoreCopy(E, FCopy));
    finally Lock.Free end;
    AssertEquals('first', TFile.ReadAllText(Files[0]));
    AssertEquals('second', E.BufferText);
    AssertTrue(E.Text.Modified);
    AssertEquals(0, Length(TDirectory.GetFiles(Dirs[0], '*.tmp')));
  finally R.Finish; R.Free end;
end;

initialization
  RegisterTest(TDocumentTests);
end.
