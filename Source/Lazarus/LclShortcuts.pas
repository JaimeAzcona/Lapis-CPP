// SPDX-License-Identifier: GPL-2.0-or-later
// Personal overrides for the IDE's existing menu commands.
unit LclShortcuts;

{$mode delphi}{$H+}

interface

uses Classes, SysUtils, Menus, Forms, Controls, StdCtrls, ComCtrls, LCLType;

type
  TShortcutEntry = record
    Path: String;
    Menu: TMenuItem;
    DefaultKey, EditorKey: TShortCut;
  end;

  TShortcutManager = class
  private
    FEntries: TArray<TShortcutEntry>;
    function GetCount: Integer;
    function GetEntry(I: Integer): TShortcutEntry;
    procedure Collect(Menu: TMenuItem; const Parent: String);
  public
    constructor Create(Menu: TMainMenu);
    function Problem(const Keys: TArray<TShortCut>): String;
    function Current: TArray<TShortCut>;
    function Defaults: TArray<TShortCut>;
    function DefaultFor(Menu: TMenuItem): TShortCut;
    function IsDefault(Menu: TMenuItem): Boolean;
    procedure Apply(const Keys: TArray<TShortCut>);
    procedure Load(const FileName: String);
    procedure Save(const FileName: String);
    property Count: Integer read GetCount;
    property Entries[I: Integer]: TShortcutEntry read GetEntry; default;
  end;

  TShortcutDialog = class(TForm)
  private
    FManager: TShortcutManager;
    FKeys: TArray<TShortCut>;
    FList: TListView;
    FFilter, FKey: TEdit;
    FRows: TArray<Integer>;
    FInfo: TLabel;
    function SelectedCommand: Integer;
    procedure FilterChange(Sender: TObject);
    procedure SelectItem(Sender: TObject; Item: TListItem; Selected: Boolean);
    procedure Capture(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure AssignKey(Sender: TObject);
    procedure ClearKey(Sender: TObject);
    procedure DefaultKeys(Sender: TObject);
    procedure Accept(Sender: TObject);
    procedure RefreshKeys;
  public
    constructor CreateFor(Manager: TShortcutManager);
  end;

implementation

uses Dialogs, IniFiles, LCLProc, TerminalKeys, Windows, FpcFiles, StrUtils;

function PlainCaption(const S: String): String;
begin
  Result := StringReplace(S, '&', '', [rfReplaceAll]);
  if Pos(#9, Result) > 0 then SetLength(Result, Pos(#9, Result) - 1);
end;

procedure TShortcutManager.Collect(Menu: TMenuItem; const Parent: String);
var I, N: Integer; Path: String; M: TMenuItem;
begin
  for I := 0 to Menu.Count - 1 do begin
    M := Menu.Items[I];
    if M.IsLine then Continue;
    Path := PlainCaption(M.Caption);
    if Parent <> '' then Path := Parent + ' > ' + Path;
    if Assigned(M.OnClick) then begin
      N := Length(FEntries);
      SetLength(FEntries, N + 1);
      FEntries[N].Path := Path;
      FEntries[N].Menu := M;
      FEntries[N].DefaultKey := M.ShortCut;
      if Pos(#9, M.Caption) > 0 then
        FEntries[N].EditorKey := TextToShortCutRaw(Copy(M.Caption, Pos(#9, M.Caption) + 1, MaxInt));
    end;
    if M.Count > 0 then Collect(M, Path);
  end;
end;

constructor TShortcutManager.Create(Menu: TMainMenu);
begin
  inherited Create;
  Collect(Menu.Items, '');
end;

function TShortcutManager.GetCount: Integer;
begin Result := Length(FEntries) end;
function TShortcutManager.GetEntry(I: Integer): TShortcutEntry;
begin Result := FEntries[I] end;

function TShortcutManager.DefaultFor(Menu: TMenuItem): TShortCut;
var I: Integer;
begin
  for I := 0 to Count - 1 do
    if FEntries[I].Menu = Menu then Exit(FEntries[I].DefaultKey);
  Result := 0;
end;

function TShortcutManager.IsDefault(Menu: TMenuItem): Boolean;
begin
  Result := (Menu <> nil) and (Menu.ShortCut = DefaultFor(Menu));
end;

function TShortcutManager.Defaults: TArray<TShortCut>;
var I: Integer;
begin
  SetLength(Result, Count);
  for I := 0 to Count - 1 do Result[I] := FEntries[I].DefaultKey;
end;

function TShortcutManager.Current: TArray<TShortCut>;
var I: Integer;
begin
  SetLength(Result, Count);
  for I := 0 to Count - 1 do Result[I] := FEntries[I].Menu.ShortCut;
end;

// Native editing and navigation keys must remain available to SynEdit.
function NativeKey(Key: TShortCut): Boolean;
var Code: Word; Shift: TShiftState;
begin
  ShortCutToKey(Key, Code, Shift);
  // Printable keys without Ctrl, and Ctrl+Alt (AltGr on many layouts), must
  // remain available for typing. SynEdit also owns the bookmark digits.
  if (((Code >= $20) and (Code <= $5A)) or ((Code >= $60) and (Code <= $6F)) or
      ((Code >= $BA) and (Code <= $E2))) and
     ((not (ssCtrl in Shift)) or (ssAlt in Shift)) then Exit(True);
  if (Code >= VK_0) and (Code <= VK_9) and (ssCtrl in Shift) then Exit(True);
  if (Code in [VK_LEFT, VK_RIGHT, VK_UP, VK_DOWN, VK_HOME, VK_END, VK_PRIOR, VK_NEXT,
      VK_BACK, VK_DELETE]) then Exit(True);
  Result := (Key = ShortCut(VK_TAB, [])) or (Key = ShortCut(VK_TAB, [ssShift])) or
    (Key = ShortCut(VK_RETURN, [])) or (Key = ShortCut(VK_BACK, [])) or
    (Key = ShortCut(VK_DELETE, [])) or (Key = ShortCut(VK_INSERT, [ssShift])) or
    (Key = ShortCut(VK_INSERT, [ssCtrl])) or
    (Key = ShortCut(VK_Z, [ssCtrl])) or (Key = ShortCut(VK_Y, [ssCtrl])) or
    (Key = ShortCut(VK_X, [ssCtrl])) or (Key = ShortCut(VK_C, [ssCtrl])) or
    (Key = ShortCut(VK_V, [ssCtrl])) or (Key = ShortCut(VK_A, [ssCtrl])) or
    (Key = ShortCut(VK_LEFT, [])) or (Key = ShortCut(VK_RIGHT, [])) or
    (Key = ShortCut(VK_UP, [])) or (Key = ShortCut(VK_DOWN, [])) or
    (Key = ShortCut(VK_HOME, [])) or (Key = ShortCut(VK_END, [])) or
    (Key = ShortCut(VK_PRIOR, [])) or (Key = ShortCut(VK_NEXT, [])) or
    (Key = ShortCut(VK_ESCAPE, []));
end;

function TShortcutManager.Problem(const Keys: TArray<TShortCut>): String;
var I, J: Integer; VK: Word; Shift: TShiftState;
begin
  Result := '';
  if Length(Keys) <> Count then Exit('The shortcut list has changed.');
  for I := 0 to Count - 1 do begin
    if (FEntries[I].EditorKey <> 0) and (Keys[I] <> 0) then
      Exit('This shortcut belongs to the editor: ' + FEntries[I].Path + '.');
    if Keys[I] = 0 then Continue;
    if FEntries[I].Path = 'View > Toggle Integrated Terminal' then begin
      ShortCutToKey(Keys[I], VK, Shift);
      if not SafeTerminalToggleBinding(VK, ssCtrl in Shift, ssShift in Shift, ssAlt in Shift) then
        Exit('Choose a Ctrl shortcut that leaves terminal input available.');
    end;
    if NativeKey(Keys[I]) and (Keys[I] <> FEntries[I].DefaultKey) then
      Exit('This key is reserved for text editing or navigation: ' + ShortCutToText(Keys[I]));
    for J := 0 to I - 1 do
      if (Keys[J] = Keys[I]) and
         not ((FEntries[J].DefaultKey = Keys[J]) and (FEntries[I].DefaultKey = Keys[I])) then
        Exit(ShortCutToText(Keys[I]) + ' is already assigned to ' + FEntries[J].Path + '.');
  end;
end;

procedure TShortcutManager.Apply(const Keys: TArray<TShortCut>);
var I: Integer; Error: String;
begin
  Error := Problem(Keys);
  if Error <> '' then raise Exception.Create(Error);
  for I := 0 to Count - 1 do FEntries[I].Menu.ShortCut := Keys[I];
end;

procedure TShortcutManager.Load(const FileName: String);
var Ini: TMemIniFile; Keys: TArray<TShortCut>; I, N: Integer;
begin
  if not FileExists(FileName) then Exit;
  Keys := Defaults;
  Ini := TMemIniFile.Create(FileName);
  try
    for I := 0 to Count - 1 do begin
      N := Ini.ReadInteger('Shortcuts', FEntries[I].Path, Keys[I]);
      if (N < 0) or (N > High(TShortCut)) then
        raise Exception.Create('Invalid shortcut for ' + FEntries[I].Path);
      Keys[I] := N;
    end;
  finally Ini.Free end;
  Apply(Keys);
end;

procedure TShortcutManager.Save(const FileName: String);
var Ini: TMemIniFile; I: Integer; Tmp: String;
begin
  Tmp := TFile.SettingsTempName(FileName);
  try
    if FileExists(FileName) and not CopyFileW(PWideChar(UTF8Decode(FileName)),
      PWideChar(UTF8Decode(Tmp)), True) then RaiseLastOSError;
    Ini := TMemIniFile.Create(Tmp);
    try
      // Keep commands from other versions and unrelated sections.
      for I := 0 to Count - 1 do
        if FEntries[I].Menu.ShortCut <> FEntries[I].DefaultKey then
          Ini.WriteInteger('Shortcuts', FEntries[I].Path, FEntries[I].Menu.ShortCut)
        else Ini.DeleteKey('Shortcuts', FEntries[I].Path);
      Ini.UpdateFile;
    finally Ini.Free end;
    if not MoveFileExW(PWideChar(UTF8Decode(Tmp)), PWideChar(UTF8Decode(FileName)),
      MOVEFILE_REPLACE_EXISTING or $8) then RaiseLastOSError;
  finally
    if FileExists(Tmp) then SysUtils.DeleteFile(Tmp);
  end;
end;

constructor TShortcutDialog.CreateFor(Manager: TShortcutManager);
var B: TButton;
  procedure ButtonAt(const S: String; X: Integer; Handler: TNotifyEvent);
  begin
    B := TButton.Create(Self);
    B.Parent := Self;
    B.SetBounds(X, 390, 100, 30);
    B.Caption := S;
    B.OnClick := Handler;
  end;
begin
  inherited CreateNew(Application.MainForm);
  FManager := Manager;
  FKeys := Manager.Current;
  Caption := 'Keyboard Shortcuts';
  Position := poOwnerFormCenter;
  ClientWidth := 650;
  ClientHeight := 432;
  BorderStyle := bsDialog;
  FFilter := TEdit.Create(Self);
  FFilter.Parent := Self;
  FFilter.SetBounds(150, 10, 490, 26);
  FFilter.AccessibleName := 'Filter commands';
  with TLabel.Create(Self) do begin
    Parent := Self;
    SetBounds(10, 14, 136, 22);
    Caption := '&Filter commands';
    FocusControl := FFilter;
  end;
  FList := TListView.Create(Self);
  FList.Parent := Self;
  FList.AccessibleName := 'Commands and shortcuts';
  FList.SetBounds(10, 44, 630, 266);
  FList.HideSelection := False;
  FList.ViewStyle := vsReport;
  FList.RowSelect := True;
  FList.ReadOnly := True;
  FList.Columns.Add.Caption := 'Command';
  FList.Columns[0].Width := 440;
  FList.Columns.Add.Caption := 'Shortcut';
  FList.Columns[1].Width := 160;
  FList.OnSelectItem := SelectItem;
  FKey := TEdit.Create(Self);
  FKey.Parent := Self;
  FKey.AccessibleName := 'New shortcut';
  FKey.SetBounds(10, 318, 190, 26);
  FKey.ReadOnly := True;
  FKey.Text := 'Press a shortcut';
  FKey.OnKeyDown := Capture;
  B := TButton.Create(Self);
  B.Parent := Self;
  B.SetBounds(210, 316, 100, 30);
  B.Caption := 'Assign';
  B.OnClick := AssignKey;
  B := TButton.Create(Self);
  B.Parent := Self;
  B.SetBounds(318, 316, 100, 30);
  B.Caption := 'Clear';
  B.OnClick := ClearKey;
  FInfo := TLabel.Create(Self);
  FInfo.AccessibleName := 'Shortcut status';
  FInfo.Parent := Self;
  FInfo.SetBounds(10, 350, 625, 36);
  FInfo.WordWrap := True;
  FInfo.Caption := 'Select a command, then focus the shortcut field and press a key combination.';
  ButtonAt('Defaults', 10, DefaultKeys);
  ButtonAt('OK', 430, Accept);
  ButtonAt('Cancel', 540, nil);
  B.Cancel := True;
  B.ModalResult := mrCancel;
  FFilter.OnChange := FilterChange;
  FilterChange(nil);
end;

function TShortcutDialog.SelectedCommand: Integer;
var Row: Integer;
begin
  Row := FList.ItemIndex;
  if Row < 0 then Exit(-1);
  Result := FRows[Row];
end;

procedure TShortcutDialog.FilterChange(Sender: TObject);
var I: Integer; Query: String;
begin
  Query := Trim(FFilter.Text);
  FList.Items.BeginUpdate;
  try
    FList.Items.Clear;
    SetLength(FRows, FManager.Count);
    for I := 0 to FManager.Count - 1 do
      if (Query = '') or ContainsText(FManager[I].Path, Query) then begin
        FRows[FList.Items.Count] := I;
        with FList.Items.Add do begin
          Caption := FManager[I].Path;
          SubItems.Add('');
        end;
      end;
    RefreshKeys;
  finally FList.Items.EndUpdate end;
  FKey.Tag := 0;
  FKey.Text := 'Press a shortcut';
  if FList.Items.Count > 0 then begin
    FList.ItemIndex := 0;
    FInfo.Caption := 'Select a command, then focus the shortcut field and press a key combination.';
  end else FInfo.Caption := 'No matching commands. Clear the filter to see all commands.';
end;

procedure TShortcutDialog.SelectItem(Sender: TObject; Item: TListItem; Selected: Boolean);
begin
  if Selected then begin
    FKey.Text := 'Press a shortcut';
    FKey.Tag := 0;
  end;
end;

procedure TShortcutDialog.Capture(Sender: TObject; var Key: Word; Shift: TShiftState);
begin
  if (Key = VK_ESCAPE) or ((Key = VK_TAB) and (Shift <= [ssShift])) then Exit;
  if (Key = VK_CONTROL) or (Key = VK_SHIFT) or (Key = VK_MENU) then begin
    Key := 0;
    Exit;
  end;
  FKey.Tag := ShortCut(Key, Shift);
  FKey.Text := ShortCutToText(FKey.Tag);
  Key := 0;
end;

procedure TShortcutDialog.RefreshKeys;
var Row, I: Integer;
begin
  for Row := 0 to FList.Items.Count - 1 do begin
    I := FRows[Row];
    if FManager[I].EditorKey <> 0 then FList.Items[Row].SubItems[0] := ShortCutToText(FManager[I].EditorKey) + ' (editor)'
    else if FKeys[I] = 0 then FList.Items[Row].SubItems[0] := ''
    else FList.Items[Row].SubItems[0] := ShortCutToText(FKeys[I]);
  end;
end;

procedure TShortcutDialog.AssignKey(Sender: TObject);
var I: Integer; Old: TShortCut; Error: String;
begin
  I := SelectedCommand;
  if (I < 0) or (FKey.Tag = 0) then Exit;
  if FManager[I].EditorKey <> 0 then begin FInfo.Caption := 'This shortcut is managed by the editor.'; Exit end;
  Old := FKeys[I];
  FKeys[I] := FKey.Tag;
  Error := FManager.Problem(FKeys);
  if Error <> '' then begin FKeys[I] := Old; FInfo.Caption := Error; Exit end;
  RefreshKeys;
  FInfo.Caption := 'Shortcut assigned.';
end;

procedure TShortcutDialog.ClearKey(Sender: TObject);
var I: Integer;
begin
  I := SelectedCommand;
  if I < 0 then Exit;
  if FManager[I].EditorKey <> 0 then begin FInfo.Caption := 'This shortcut is managed by the editor.'; Exit end;
  FKeys[I] := 0;
  RefreshKeys;
  FInfo.Caption := 'Shortcut cleared.';
end;

procedure TShortcutDialog.DefaultKeys(Sender: TObject);
begin
  FKeys := FManager.Defaults;
  RefreshKeys;
  FInfo.Caption := 'Default shortcuts restored.';
end;

procedure TShortcutDialog.Accept(Sender: TObject);
begin
  FManager.Apply(FKeys);
  ModalResult := mrOk;
end;

end.
