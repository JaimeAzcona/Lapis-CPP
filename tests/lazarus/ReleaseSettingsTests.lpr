// SPDX-License-Identifier: GPL-2.0-or-later
program ReleaseSettingsTests;
{$mode delphi}{$H+}
uses Interfaces, Forms, SysUtils, Classes, StdCtrls, ComCtrls, Controls, Menus, LCLType,
  FpcFiles, LclOptions, LclExternalTools, LclShortcuts, LclPythonOptions, PythonEnvironment, LclPrompt;

type
  TDriver = class
    Failure: String;
    SawError: Boolean;
    procedure EditOptions(Data: PtrInt);
    procedure EditPython(Data: PtrInt);
    procedure DismissError(Data: PtrInt);
    procedure NoAction(Sender: TObject);
  end;

procedure Check(Ok: Boolean; const Msg: String);
begin
  if not Ok then raise Exception.Create(Msg);
  WriteLn('PASS ', Msg);
end;

function Control(F: TCustomForm; const Title: String): TControl;
var I: Integer;
begin
  for I := 0 to F.ComponentCount - 1 do
    if F.Components[I] is TControl then begin
      Result := TControl(F.Components[I]);
      if (Result.AccessibleName = Title) or
         ((Result is TButton) and (TButton(Result).Caption = Title)) or
         ((Result is TCheckBox) and (TCheckBox(Result).Caption = Title)) then Exit;
    end;
  raise Exception.Create('Missing control ' + Title);
end;

procedure TDriver.DismissError(Data: PtrInt);
var F: TCustomForm;
begin
  F := Screen.ActiveCustomForm;
  SawError := (F <> nil) and (PtrInt(F) <> Data);
  if SawError then F.ModalResult := mrOK;
end;

procedure TDriver.EditOptions(Data: PtrInt);
var D: TOptionsDialog; Pages: TPageControl; Field: TEdit; DefaultCpp: TCheckBox; Key: Word; Button: TControl;
begin
  D := TOptionsDialog(Data);
  try
    Pages := Control(D, 'Settings categories') as TPageControl;
    Check(Pages.ActivePageIndex = 2, 'Editor Options opens on the editor tab');
    Key := VK_6;
    D.OnKeyDown(D, Key, [ssCtrl]);
    Check((Pages.ActivePage.Caption = 'Python') and (Key = 0), 'Ctrl+6 selects Python');
    Key := VK_4;
    D.OnKeyDown(D, Key, [ssCtrl]);
    DefaultCpp := Control(D, 'Use C++ by default for new C/C++ projects') as TCheckBox;
    Field := Control(D, 'clangd executable') as TEdit;
    Check((Pages.ActivePage.Caption = 'Compiler') and not DefaultCpp.Checked, 'project default read');
    (Control(D, 'Defaults') as TButton).Click;
    Check(DefaultCpp.Checked and (Field.Text = ''), 'factory defaults are staged');
    (Control(D, 'Revert') as TButton).Click;
    Check(not DefaultCpp.Checked and (Field.Text = 'missing.exe'), 'Revert restores all tabs');
    (Control(D, 'Use clangd') as TCheckBox).Checked := True;
    SawError := False;
    Application.QueueAsyncCall(DismissError, PtrInt(D));
    try
      (Control(D, 'OK') as TButton).Click;
    except on E: EAbort do ; end;
    Check(SawError and (D.ModalResult = mrNone) and (D.ActiveControl = Field),
      'an enabled missing executable opens the correct tab and focuses its field');
    (Control(D, 'Revert') as TButton).Click;
    Button := Control(D, 'Browse for clangd executable');
    D.AutoAdjustLayout(lapAutoAdjustForDPI, D.PixelsPerInch, 192, D.Width * 192 div D.PixelsPerInch,
      D.Height * 192 div D.PixelsPerInch);
    Application.ProcessMessages;
    WriteLn('DPI ', D.PixelsPerInch, ' form ', D.ClientWidth, ' pages ', Field.Parent.Parent.ClientWidth,
      ' tab ', Field.Parent.ClientWidth, ' edit ', Field.Left, ' + ', Field.Width,
      ' browse ', Button.Left, ' + ', Button.Width);
    Check((Field.Left + Field.Width < Button.Left) and (Button.Left + Button.Width <= Field.Parent.ClientWidth),
      'clangd path and Browse fit after synthetic 192 DPI layout');
    DefaultCpp.Checked := True;
    (Control(D, 'CMake executable') as TEdit).Text := '"' + ParamStr(0) + '"';
    (Control(D, 'OK') as TButton).Click;
  except
    on E: Exception do begin Failure := E.Message; D.ModalResult := mrCancel end;
  end;
end;

procedure TDriver.EditPython(Data: PtrInt);
var F: TCustomForm;
begin
  F := Screen.ActiveCustomForm;
  try
    (Control(F, 'Working directory') as TEdit).Text := 'sub folder';
    (Control(F, 'Program arguments') as TEdit).Text := '--test';
    (Control(F, 'Environment variables') as TMemo).Text := 'USER_SETTING=test';
    (Control(F, 'OK') as TButton).Click;
  except
    on E: Exception do begin Failure := E.Message; F.ModalResult := mrCancel end;
  end;
end;

procedure TDriver.NoAction(Sender: TObject);
begin
end;

procedure TestOptions(const Dir: String; Driver: TDriver);
var A, B: TPreferences; D: TOptionsDialog; Ini: String;
begin
  Ini := Dir + 'devcpp.ini';
  TFile.WriteAllText(Ini, '[Options]'#13#10'UseClangd=0'#13#10'ClangdPath="missing.exe"'#13#10'DefCpp=0'#13#10 +
    '[Other]'#13#10'keep=1'#13#10'[Editor]'#13#10'Font=  '#13#10'TabSize=99'#13#10);
  A.Read(Ini);
  Check((A.EditorFont = 'Consolas') and (A.EditorTab = 32), 'invalid editor settings recover');
  D := TOptionsDialog.Create(nil);
  try
    Application.QueueAsyncCall(Driver.EditOptions, PtrInt(D));
    if not D.Edit(A, 2) then raise Exception.Create('Options failed ' + Driver.Failure);
  finally D.Free end;
  A.Save(Ini);
  B.Read(Ini);
  Check(B.DefCpp and (B.ClangdPath = 'missing.exe') and not B.UseClangd and
    (B.CMakePath = ParamStr(0)) and (Pos('keep=1', TFile.ReadAllText(Ini)) > 0),
    'project default, quoted path, disabled tool and unrelated settings survive a restart');
end;

procedure TestShortcuts(const Dir: String; Driver: TDriver);
var M: TMainMenu; Item: TMenuItem; Manager: TShortcutManager; D: TShortcutDialog;
  Filter, Capture: TEdit; List: TListView; Key: Word; Ini, Original: String; Failed: Boolean;
begin
  Ini := Dir + 'shortcuts.ini';
  TFile.WriteAllText(Ini, '[Shortcuts]'#13#10'Future command=132'#13#10'[Other]'#13#10'keep=1'#13#10);
  M := TMainMenu.Create(nil);
  try
    Item := TMenuItem.Create(M);
    Item.Caption := 'First'; Item.ShortCut := ShortCut(VK_F3, []); Item.OnClick := Driver.NoAction;
    M.Items.Add(Item);
    Item := TMenuItem.Create(M);
    Item.Caption := 'Build Project'; Item.OnClick := Driver.NoAction;
    M.Items.Add(Item);
    Manager := TShortcutManager.Create(M);
    try
      Manager.Load(Ini);
      D := TShortcutDialog.CreateFor(Manager);
      try
        D.Show;
        Filter := Control(D, 'Filter commands') as TEdit;
        Capture := Control(D, 'New shortcut') as TEdit;
        List := Control(D, 'Commands and shortcuts') as TListView;
        Filter.Text := 'missing';
        Check(List.Items.Count = 0, 'empty filter result');
        Filter.Text := 'project';
        Check((List.Items.Count = 1) and (List.ItemIndex = 0), 'command search ignores case');
        Key := VK_F3;
        Capture.OnKeyDown(Capture, Key, []);
        (Control(D, 'Assign') as TButton).Click;
        Check((List.Items[0].SubItems[0] = '') and
          (Pos('already assigned to First', (Control(D, 'Shortcut status') as TLabel).Caption) > 0),
          'hidden command conflicts are detected');
        Key := VK_F23;
        Capture.OnKeyDown(Capture, Key, []);
        (Control(D, 'Assign') as TButton).Click;
        Filter.Clear;
        Check((List.Items.Count = 2) and (List.Items[1].SubItems[0] = 'F23'), 'filtered assignment survives clearing search');
        (Control(D, 'OK') as TButton).Click;
      finally D.Free end;
      Manager.Save(Ini);
      Original := TFile.ReadAllText(Ini);
      Manager.Apply(Manager.Defaults);
      Manager.Load(Ini);
      Check((M.Items[0].ShortCut = ShortCut(VK_F3, [])) and (M.Items[1].ShortCut = ShortCut(VK_F23, [])) and
        (Pos('Future command=132', Original) > 0) and (Pos('keep=1', Original) > 0),
        'assigned command saved atomically alongside unknown keys');
      Failed := False;
      FileSetAttr(Ini, faReadOnly);
      try
        Manager.Apply(Manager.Defaults);
        try Manager.Save(Ini) except on E: EOSError do Failed := True end;
      finally FileSetAttr(Ini, 0) end;
      Check(Failed and (TFile.ReadAllText(Ini) = Original), 'failed save keeps the original shortcuts');
    finally Manager.Free end;
  finally M.Free end;
end;

procedure TestPython(const Dir: String; Driver: TDriver);
var A, B: TPythonSettings; Failed: Boolean;
begin
  ForceDirectories(Dir + 'sub folder');
  A.Load(Dir, Dir);
  Application.QueueAsyncCall(Driver.EditPython, 0);
  if not EditPythonRun(A) then raise Exception.Create('Python settings failed ' + Driver.Failure);
  B.Load(Dir, Dir);
  Check((B.WorkDir = 'sub folder') and (B.Args = '--test') and (Length(B.Env) = 1) and
    (B.Env[0] = 'USER_SETTING=test'), 'Python parameters saved per root without launching an interpreter');
  A.Args := '--original';
  A.StateFile := Dir + 'sub folder';
  Application.QueueAsyncCall(Driver.EditPython, 0);
  Failed := False;
  try EditPythonRun(A) except on E: EOSError do Failed := True end;
  Check(Failed and (A.Args = '--original'), 'failed Python save retains live settings');
end;

procedure TestExternal(Driver: TDriver);
var D: TExternalToolsDialog; Tools: TExternalTools;
begin
  SetLength(Tools, 1);
  Tools[0].Name := 'External';
  Tools[0].Executable := ParamStr(0);
  Tools[0].Directory := '$(ProjectDir)';
  Tools[0].Arguments := '$(File)';
  D := TExternalToolsDialog.CreateFor(Tools);
  try
    D.Show;
    (Control(D, 'Arguments, one per line') as TMemo).Text := '$(Typo)';
    Driver.SawError := False;
    Application.QueueAsyncCall(Driver.DismissError, PtrInt(D));
    (Control(D, 'OK') as TButton).Click;
    Check(Driver.SawError and (D.ModalResult = mrNone) and
      (D.ActiveControl = Control(D, 'Arguments, one per line')), 'invalid substitution returns focus to arguments');
    (Control(D, 'Arguments, one per line') as TMemo).Text := '$(File)';
    (Control(D, 'OK') as TButton).Click;
    Check(D.ModalResult = mrOK, 'external tool accepts substitutions without an open project');
  finally D.Free end;
end;

var Driver: TDriver; Dir: String; ID: TGUID;
begin
  try
    Application.Scaled := True;
    Application.Initialize;
    UseFormPrompts := True;
    CreateGUID(ID);
    Dir := ExtractFilePath(ParamStr(0)) + UTF8String('settings 路径 ') + GUIDToString(ID) + '\';
    if not CreateDir(Dir) then raise Exception.Create('Cannot create test directory');
    Driver := TDriver.Create;
    try
      TestOptions(Dir, Driver);
      TestShortcuts(Dir, Driver);
      TestPython(Dir, Driver);
      TestExternal(Driver);
    finally Driver.Free end;
    WriteLn('All release settings tests passed.');
  except
    on E: Exception do begin WriteLn(E.ClassName, ' ', E.Message); Halt(1) end;
  end;
end.
