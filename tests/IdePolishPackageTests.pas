// SPDX-License-Identifier: GPL-2.0-or-later
unit IdePolishPackageTests;
{$mode delphi}{$H+}

interface

uses Classes, SysUtils, Forms, FPCUnit, TestRegistry;

type
  TPackageCloseTests = class(TTestCase)
  private
    FDir: String;
    FDialog: TForm;
    FDeadline: QWord;
    FAccept, FCompleted, FPrompt: Boolean;
    procedure Answer(Sender: TObject);
    procedure Ask(Accept: Boolean);
    procedure CopyPeer(const Name: String);
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure VcpkgFinishesDuringClose;
    procedure PythonFinishesDuringClose;
  end;

implementation

uses Windows, Messages, Controls, StdCtrls, ExtCtrls, FpcFiles, CompilerProfile, DevProject,
  PackagesFrm, LclPythonPackages, PythonEnvironment;

procedure TPackageCloseTests.SetUp;
var ID: TGUID;
begin
  CreateGUID(ID);
  FDir := ExtractFilePath(ParamStr(0)) + 'packages ' + GUIDToString(ID) + '\';
  AssertTrue(CreateDir(ExcludeTrailingPathDelimiter(FDir)));
end;

procedure TPackageCloseTests.TearDown;
var Name: String; Retry: Integer;
begin
  for Name in TArray<String>.Create('gcc.exe', 'g++.exe', 'vcpkg.exe', 'python.exe',
    'vcpkg.json', 'sample.dev') do
    for Retry := 1 to 40 do begin
      if not FileExists(FDir + Name) or SysUtils.DeleteFile(FDir + Name) then Break;
      Sleep(25);
    end;
  RemoveDir(FDir + 'python');
  AssertTrue('Remove disposable package fixtures', RemoveDir(ExcludeTrailingPathDelimiter(FDir)));
end;

procedure TPackageCloseTests.CopyPeer(const Name: String);
begin
  if not CopyFileW(PWideChar(UTF8Decode(ParamStr(0))), PWideChar(UTF8Decode(FDir + Name)), True) then
    RaiseLastOSError;
end;

// A Win32 task dialog can nest its buttons in a DirectUI container.
function MatchButton(W: HWND; Data: LPARAM): BOOL; stdcall;
var Kind, Caption: array[0..63] of WideChar; Wanted: UnicodeString; Test: TPackageCloseTests;
begin
  Result := True;
  if (GetClassNameW(W, Kind, Length(Kind)) = 0) or
     (UnicodeString(PWideChar(@Kind[0])) <> 'Button') then Exit;
  if GetWindowTextW(W, Caption, Length(Caption)) = 0 then Exit;
  Test := TPackageCloseTests(Pointer(Data));
  if Test.FCompleted and Test.FAccept then Wanted := '&Yes' else Wanted := '&No';
  if UnicodeString(PWideChar(@Caption[0])) <> Wanted then Exit;
  Test.FPrompt := Windows.PostMessage(W, BM_CLICK, 0, 0);
  Result := False;
end;

// The worker's completion is synchronized onto the UI thread. Drain it in
// MessageDlg's nested loop before answering either Yes or No.
procedure TPackageCloseTests.Answer(Sender: TObject);
var I: Integer; Prompt: TCustomForm; W: HWND; Kind: array[0..63] of WideChar;
begin
  CheckSynchronize;
  if FDialog is TPackagesForm then FCompleted := TPackagesForm(FDialog).PackagesChanged
  else
    for I := 0 to FDialog.ComponentCount - 1 do
      if (FDialog.Components[I] is TEdit) and
         (Pos('exit 37', TEdit(FDialog.Components[I]).Text) > 0) then FCompleted := True;
  if not FCompleted and (GetTickCount64 < FDeadline) then Exit;
  // Win32 MessageDlg normally uses a native task dialog on this thread.
  W := Windows.GetActiveWindow;
  if (W <> 0) and (Windows.GetClassNameW(W, Kind, Length(Kind)) > 0) and
     (UnicodeString(PWideChar(@Kind[0])) = '#32770') then begin
    EnumChildWindows(W, @MatchButton, LPARAM(Self));
    if FPrompt then TTimer(Sender).Enabled := False
    else if GetTickCount64 >= FDeadline then Windows.PostMessage(W, WM_CLOSE, 0, 0);
    Exit;
  end;
  for I := 0 to Screen.CustomFormCount - 1 do begin
    Prompt := Screen.CustomForms[I];
    if (Prompt = FDialog) or not (fsModal in Prompt.FormState) then Continue;
    FPrompt := True;
    TTimer(Sender).Enabled := False;
    if FCompleted and FAccept then Prompt.ModalResult := mrYes
    else Prompt.ModalResult := mrNo;
    Exit;
  end;
end;

procedure TPackageCloseTests.Ask(Accept: Boolean);
var Timer: TTimer; Allowed: Boolean;
begin
  FCompleted := False;
  FPrompt := False;
  FAccept := Accept;
  FDeadline := GetTickCount64 + 5000;
  Timer := TTimer.Create(nil);
  try
    Timer.Interval := 20;
    Timer.OnTimer := Answer;
    Timer.Enabled := True;
    Allowed := False;
    FDialog.OnCloseQuery(FDialog, Allowed);
    AssertTrue('Stop prompt was shown', FPrompt);
    AssertTrue('Worker finished inside the prompt', FCompleted);
    AssertEquals('Honor the close decision after completion', Accept, Allowed);
    if not Accept then AssertTrue('Can close later', FDialog.CloseQuery);
  finally Timer.Free end;
end;

procedure TPackageCloseTests.VcpkgFinishesDuringClose;
var Host: TForm; Profile: TdevCompilerSet; P: TDevProject; I: Integer; Accept: Boolean;
begin
  CopyPeer('gcc.exe');
  CopyPeer('vcpkg.exe');
  TFile.WriteAllText(FDir + 'g++.exe', '');
  TFile.WriteAllText(FDir + 'vcpkg.json', '{"dependencies":["fixture"]}');
  TFile.WriteAllText(FDir + 'sample.dev', '[Project]'#13#10'UnitCount=1'#13#10 +
    '[Unit1]'#13#10'FileName=sample.cpp'#13#10);
  Host := nil;
  Profile := nil;
  P := nil;
  try
    // The package manager inherits its font from the application's main form.
    if Application.MainForm = nil then Application.CreateForm(TForm, Host);
    Profile := TdevCompilerSet.Create(ExcludeTrailingPathDelimiter(FDir), False);
    P := TDevProject.Create(FDir + 'sample.dev');
    for Accept := False to True do begin
      FDialog := TPackagesForm.CreateFor(nil, P, Profile, FDir);
      try
        for I := 0 to FDialog.ComponentCount - 1 do
          if (FDialog.Components[I] is TButton) and
             (TButton(FDialog.Components[I]).Caption = 'Install / Update') then
            TButton(FDialog.Components[I]).Click;
        Ask(Accept);
      finally FDialog.Free end;
    end;
  finally P.Free; Profile.Free; Host.Free end;
end;

procedure TPackageCloseTests.PythonFinishesDuringClose;
var Settings: TPythonSettings; Roots: TStringList; Accept: Boolean;
begin
  CopyPeer('python.exe');
  Settings.Load(FDir, FDir);
  Settings.Interpreter := FDir + 'python.exe';
  Settings.Save;
  Roots := TStringList.Create;
  try
    Roots.Add(ExcludeTrailingPathDelimiter(FDir));
    for Accept := False to True do begin
      FDialog := TPythonPackageDialog.CreateFor(FDir, Roots, Roots[0], nil);
      try Ask(Accept) finally FDialog.Free end;
    end;
  finally Roots.Free; SysUtils.DeleteFile(Settings.StateFile) end;
end;

initialization
  // These disposable peers fail fast without invoking a real package manager.
  if ((ParamStr(1) = 'install') and SameText(ExtractFileName(ParamStr(0)), 'vcpkg.exe')) or
     ((ParamStr(1) = '-E') and SameText(ExtractFileName(ParamStr(0)), 'python.exe')) then Halt(37);
  RegisterTest(TPackageCloseTests);
end.
