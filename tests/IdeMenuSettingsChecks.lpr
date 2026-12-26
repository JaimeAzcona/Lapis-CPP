// SPDX-License-Identifier: GPL-2.0-or-later
program IdeMenuSettingsChecks;

{$mode delphi}{$H+}

uses Interfaces, Forms, Controls, ConsoleTestRunner, FPCUnit, TestRegistry, SysUtils, Windows,
  Menus, LclMain, LclPrompt, FpcFiles;

type
  TMainFormAccess = class(TMainForm);

  TMenuSettingsChecks = class(TTestCase)
  private
    FModalSeen: Boolean;
    procedure AcceptModal(Data: PtrInt);
    procedure ActivateMenu(const Caption: String);
  published
    procedure FailedLoadsKeepSettings;
  end;

function FindMenu(Item: TMenuItem; const Caption: String): TMenuItem;
var I: Integer;
begin
  if StringReplace(Item.Caption, '&', '', [rfReplaceAll]) = Caption then Exit(Item);
  for I := 0 to Item.Count - 1 do begin
    Result := FindMenu(Item.Items[I], Caption);
    if Assigned(Result) then Exit;
  end;
  Result := nil;
end;

function LockReading(const Path: String): THandle;
begin
  Result := CreateFileW(PWideChar(UTF8Decode(Path)), GENERIC_READ, 0,
    nil, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, 0);
  if Result = INVALID_HANDLE_VALUE then RaiseLastOSError;
end;

procedure TMenuSettingsChecks.AcceptModal(Data: PtrInt);
var D: TCustomForm;
begin
  D := Screen.ActiveCustomForm;
  FModalSeen := Assigned(D) and (D <> MainForm);
  if FModalSeen then D.ModalResult := mrOK;
end;

procedure TMenuSettingsChecks.ActivateMenu(const Caption: String);
var Item: TMenuItem; OldFormPrompts: Boolean;
begin
  Item := FindMenu(MainForm.MainMenu.Items, Caption);
  AssertTrue('Missing menu item ' + Caption, Assigned(Item) and Assigned(Item.OnClick));
  FModalSeen := False;
  OldFormPrompts := UseFormPrompts;
  UseFormPrompts := True;
  try
    Application.QueueAsyncCall(AcceptModal, 0);
    Item.Click;
  finally
    UseFormPrompts := OldFormPrompts;
  end;
  AssertTrue('Expected a settings protection dialog for ' + Caption, FModalSeen);
end;

procedure TMenuSettingsChecks.FailedLoadsKeepSettings;
const
  ShortcutData = '[Shortcuts]'#13#10'File > Open...=0'#13#10;
  TemplateData = '[My_own_template]'#13#10'Line=content'#13#10;
var
  Root, Config, Shortcuts, Templates, Settings, History, KeepFile, OpenFile, Name: String;
  ShortcutLock, TemplateLock, HistoryLock: THandle;
  CanClose: Boolean;
begin
  Root := ExtractFilePath(ParamStr(0));
  Config := Root + 'config-lazarus';
  AssertTrue('Run this fixture beside an empty scratch configuration', CreateDir(Config));
  Shortcuts := Config + '\shortcuts.ini';
  Templates := Config + '\codeinsertion.ini';
  Settings := Config + '\devcpp.ini';
  KeepFile := Config + '\keep.cpp';
  OpenFile := Config + '\open.cpp';
  History := '[History]'#13#10'0=' + KeepFile + #13#10;
  ShortcutLock := INVALID_HANDLE_VALUE;
  TemplateLock := INVALID_HANDLE_VALUE;
  HistoryLock := INVALID_HANDLE_VALUE;
  try
    TFile.WriteAllText(KeepFile, 'int kept;');
    TFile.WriteAllText(OpenFile, 'int opened;');
    TFile.WriteAllText(Shortcuts, ShortcutData);
    TFile.WriteAllText(Templates, TemplateData);
    TFile.WriteAllText(Settings, History);
    ShortcutLock := LockReading(Shortcuts);
    TemplateLock := LockReading(Templates);
    Application.CreateForm(TMainForm, MainForm);
    AssertTrue(Pos('Could not load keyboard shortcuts', MainForm.LogOutput.Text) > 0);
    AssertTrue(Pos('Could not load code templates', MainForm.LogOutput.Text) > 0);
    CloseHandle(ShortcutLock);
    ShortcutLock := INVALID_HANDLE_VALUE;
    CloseHandle(TemplateLock);
    TemplateLock := INVALID_HANDLE_VALUE;

    // Access is restored before the user opens either settings dialog.
    ActivateMenu('Keyboard Shortcuts...');
    ActivateMenu('Code Templates...');
    AssertEquals(ShortcutData, TFile.ReadAllText(Shortcuts));
    AssertEquals(TemplateData, TFile.ReadAllText(Templates));

    // Reopen shares devcpp.ini with preferences, which the form loads earlier.
    HistoryLock := LockReading(Settings);
    TMainFormAccess(MainForm).LoadReopen;
    AssertTrue(Pos('Could not load the Reopen list', MainForm.LogOutput.Text) > 0);
    CloseHandle(HistoryLock);
    HistoryLock := INVALID_HANDLE_VALUE;
    MainForm.OpenFile(OpenFile);
    AssertEquals(History, TFile.ReadAllText(Settings));
    MainForm.FormCloseQuery(MainForm, CanClose);
    AssertTrue(CanClose);
    AssertTrue('Shutdown preserves the stored Reopen list', Pos('0=' + KeepFile, TFile.ReadAllText(Settings)) > 0);
    AssertEquals('Shutdown keeps transient entries out of storage', 0, Pos(OpenFile, TFile.ReadAllText(Settings)));
  finally
    if ShortcutLock <> INVALID_HANDLE_VALUE then CloseHandle(ShortcutLock);
    if TemplateLock <> INVALID_HANDLE_VALUE then CloseHandle(TemplateLock);
    if HistoryLock <> INVALID_HANDLE_VALUE then CloseHandle(HistoryLock);
    MainForm.Free;
    MainForm := nil;
    for Name in TArray<String>.Create(Shortcuts, Templates, Settings, KeepFile, OpenFile) do
      SysUtils.DeleteFile(Name);
    RemoveDir(Config);
  end;
end;

var Runner: TTestRunner;
begin
  Forms.Application.Scaled := True;
  Forms.Application.Initialize;
  RegisterTest(TMenuSettingsChecks);
  Runner := TTestRunner.Create(nil);
  try
    Runner.Initialize;
    Runner.Run;
  finally Runner.Free end;
end.
