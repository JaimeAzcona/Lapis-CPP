// SPDX-License-Identifier: GPL-2.0-or-later
// LCL settings for devCFG's Options and clang-format preferences.
unit LclOptions;

{$mode delphi}{$H+}

interface

uses Classes, SysUtils, Forms, Controls, StdCtrls, ComCtrls;

const
  BaseStyles: array[1..7] of String = ('LLVM', 'Google', 'Chromium', 'Mozilla', 'WebKit', 'Microsoft', 'GNU');
  Brackets: array[0..3] of String = ('Default', 'Align', 'DontAlign', 'AlwaysBreak');

type
  TPreferences = record
    UseATTSyntax, CaptureOutput, ConsolePause, UseClangd, UseCMake, FormatOnSave, Dark, BracedLists: Boolean;
    Recovery, Style, Bracket, Indent, Tab, Limit, Profile: Integer;
    ClangdPath, CMakePath, VcpkgPath: String;
    procedure Defaults;
    procedure Read(const FileName: String);
    procedure Save(const FileName: String);
    function Command: String;
  end;

  TOptionsDialog = class(TForm)
  private
    Pages: TPageControl;
    Tools, FormatPage: TTabSheet;
    Capture, Pause, Clangd, CMake, OnSave, Braced: TCheckBox;
    ClangdExe, CMakeExe, VcpkgDir, RecoveryTime, Indent, TabWidth, Limit: TEdit;
    Style, Bracket: TComboBox;
    FOptions: TPreferences;
    procedure SetValues(const Value: TPreferences);
    procedure DefaultsClick(Sender: TObject);
    procedure Accept(Sender: TObject);
  public
    constructor Create(AOwner: TComponent); override;
    function Edit(var Value: TPreferences; Formatting: Boolean): Boolean;
  end;

implementation

uses IniFiles, Dialogs, Math, Windows, CMakeSupport;

procedure TPreferences.Defaults;
begin
  Self := Default(TPreferences);
  UseATTSyntax := True;
  ConsolePause := True;
  UseClangd := True;
  UseCMake := True;
  Recovery := 15;
  Style := 1;
end;

procedure TPreferences.Read(const FileName: String);
begin
  Defaults;
  if not FileExists(FileName) then Exit;
  with TMemIniFile.Create(FileName) do try
    UseATTSyntax := ReadBool('Options', 'UseATTSyntax', True);
    ConsolePause := ReadBool('Options', 'ConsolePause', True);
    CaptureOutput := ReadBool('Options', 'CaptureOutput', False);
    UseClangd := ReadBool('Options', 'UseClangd', True);
    UseCMake := ReadBool('Options', 'UseCMake', True);
    Dark := ReadBool('Options', 'Dark', False);
    Profile := ReadInteger('Options', 'CompilerSet', 0);
    Recovery := EnsureRange(ReadInteger('Options', 'RecoveryInterval', 15), 0, 86400);
    ClangdPath := AnsiDequotedStr(ReadString('Options', 'ClangdPath', ''), '"');
    CMakePath := AnsiDequotedStr(ReadString('Options', 'CMakePath', ''), '"');
    VcpkgPath := AnsiDequotedStr(ReadString('Options', 'VcpkgPath', ''), '"');
    FormatOnSave := ReadBool('FormatterClang', 'FormatOnSave', False);
    Self.Style := EnsureRange(ReadInteger('FormatterClang', 'BasedOnStyle', 1), 1, 7);
    Bracket := EnsureRange(ReadInteger('FormatterClang', 'BracketAlignmentStyle', 0), 0, 3);
    BracedLists := ReadBool('FormatterClang', 'BracedListStyle', False);
    if ReadBool('FormatterClang', 'ModifyIndentWidth', False) then
      Self.Indent := EnsureRange(ReadInteger('FormatterClang', 'IndentWidth', 4), 1, 32);
    if ReadBool('FormatterClang', 'ModifyTabWidth', False) then
      Tab := EnsureRange(ReadInteger('FormatterClang', 'TabWidth', 4), 1, 32);
    if ReadBool('FormatterClang', 'ModifyColumnLimit', False) then
      Limit := EnsureRange(ReadInteger('FormatterClang', 'ColumnLimit', 80), 1, 1000);
  finally Free end;
end;

procedure TPreferences.Save(const FileName: String);
var Tmp: String; ID: TGUID;
begin
  ForceDirectories(ExtractFileDir(FileName));
  CreateGUID(ID);
  Tmp := FileName + GUIDToString(ID) + '.tmp';
  try
    if FileExists(FileName) and not CopyFileW(PWideChar(UTF8Decode(FileName)),
      PWideChar(UTF8Decode(Tmp)), True) then RaiseLastOSError;
    with TMemIniFile.Create(Tmp) do try
      WriteInteger('Options', 'UseATTSyntax', Ord(UseATTSyntax));
      WriteInteger('Options', 'ConsolePause', Ord(ConsolePause));
      WriteInteger('Options', 'CaptureOutput', Ord(CaptureOutput));
      WriteInteger('Options', 'UseClangd', Ord(UseClangd));
      WriteInteger('Options', 'UseCMake', Ord(UseCMake));
      WriteInteger('Options', 'Dark', Ord(Dark));
      WriteInteger('Options', 'CompilerSet', Profile);
      WriteInteger('Options', 'RecoveryInterval', Recovery);
      WriteString('Options', 'ClangdPath', '"' + ClangdPath + '"');
      WriteString('Options', 'CMakePath', '"' + CMakePath + '"');
      WriteString('Options', 'VcpkgPath', '"' + VcpkgPath + '"');
      WriteInteger('FormatterClang', 'FormatOnSave', Ord(FormatOnSave));
      WriteInteger('FormatterClang', 'BasedOnStyle', Style);
      WriteInteger('FormatterClang', 'BracketAlignmentStyle', Bracket);
      WriteInteger('FormatterClang', 'BracedListStyle', Ord(BracedLists));
      WriteInteger('FormatterClang', 'ModifyIndentWidth', Ord(Indent > 0));
      WriteInteger('FormatterClang', 'IndentWidth', Indent);
      WriteInteger('FormatterClang', 'ModifyTabWidth', Ord(Tab > 0));
      WriteInteger('FormatterClang', 'TabWidth', Tab);
      WriteInteger('FormatterClang', 'ModifyColumnLimit', Ord(Limit > 0));
      WriteInteger('FormatterClang', 'ColumnLimit', Limit);
      UpdateFile;
    finally Free end;
    if not MoveFileExW(PWideChar(UTF8Decode(Tmp)), PWideChar(UTF8Decode(FileName)),
      MOVEFILE_REPLACE_EXISTING or $8) then RaiseLastOSError;
  finally
    if FileExists(Tmp) then SysUtils.DeleteFile(Tmp);
  end;
end;

function TPreferences.Command: String;
begin
  Result := '--style="{BasedOnStyle: ' + BaseStyles[Style];
  if Bracket <> 0 then Result := Result + ', AlignAfterOpenBracket: ' + Brackets[Bracket];
  if BracedLists then Result := Result + ', Cpp11BracedListStyle: true';
  if Indent <> 0 then Result := Result + ', IndentWidth: ' + IntToStr(Indent);
  if Tab <> 0 then Result := Result + ', TabWidth: ' + IntToStr(Tab);
  if Limit <> 0 then Result := Result + ', ColumnLimit: ' + IntToStr(Limit);
  Result := Result + ', Language: Cpp}"';
end;

constructor TOptionsDialog.Create(AOwner: TComponent);
var I: Integer;
  function Toggle(P: TWinControl; const S: String; Y: Integer): TCheckBox;
  begin
    Result := TCheckBox.Create(Self);
    Result.Parent := P;
    Result.SetBounds(16, Y, 470, 24);
    Result.Caption := S;
  end;
  procedure LabelAt(P: TWinControl; const S: String; Y: Integer);
  begin
    with TLabel.Create(Self) do begin
      Parent := P;
      SetBounds(16, Y + 5, 200, 26);
      Caption := S;
    end;
  end;
  function Field(P: TWinControl; const S: String; Y: Integer): TEdit;
  begin
    LabelAt(P, S, Y);
    Result := TEdit.Create(Self);
    Result.Parent := P;
    Result.SetBounds(202, Y, 303, 26);
  end;
  function Choice(const S: String; Y: Integer): TComboBox;
  begin
    LabelAt(FormatPage, S, Y);
    Result := TComboBox.Create(Self);
    Result.Parent := FormatPage;
    Result.SetBounds(202, Y, 303, 25);
    Result.Style := csDropDownList;
  end;
begin
  inherited CreateNew(AOwner);
  Caption := 'Environment Options';
  Position := poOwnerFormCenter;
  BorderStyle := bsDialog;
  ClientWidth := 538;
  ClientHeight := 422;
  Pages := TPageControl.Create(Self);
  Pages.Parent := Self;
  Pages.SetBounds(6, 6, 526, 362);
  Tools := TTabSheet.Create(Self);
  Tools.PageControl := Pages;
  Tools.Caption := 'Tools';
  FormatPage := TTabSheet.Create(Self);
  FormatPage.PageControl := Pages;
  FormatPage.Caption := 'Formatting';
  Clangd := Toggle(Tools, 'Use clangd', 12);
  ClangdExe := Field(Tools, 'clangd executable', 42);
  CMake := Toggle(Tools, 'Build the files of a CMake project with CMake', 83);
  CMakeExe := Field(Tools, 'CMake executable', 114);
  VcpkgDir := Field(Tools, 'vcpkg folder', 148);
  LabelAt(Tools, 'Leave paths blank for automatic detection.', 173);
  RecoveryTime := Field(Tools, 'Recovery interval (s)', 206);
  LabelAt(Tools, 'Use 0 to turn recovery off, or 5 to 86400 seconds.', 235);
  Pause := Toggle(Tools, 'Pause console programs after exit', 268);
  Capture := Toggle(Tools, 'Send output to Compile Log instead of opening a console (no input)', 295);
  Style := Choice('Base style', 12);
  for I := Low(BaseStyles) to High(BaseStyles) do Style.Items.Add(BaseStyles[I]);
  Bracket := Choice('Open bracket alignment', 47);
  for I := Low(Brackets) to High(Brackets) do Bracket.Items.Add(Brackets[I]);
  Indent := Field(FormatPage, 'Indent width', 82);
  TabWidth := Field(FormatPage, 'Tab width', 117);
  Limit := Field(FormatPage, 'Column limit', 152);
  Braced := Toggle(FormatPage, 'Use C++11 braced lists', 187);
  OnSave := Toggle(FormatPage, 'Format on Save', 213);
  LabelAt(FormatPage, 'Blank widths keep the style defaults. Project style files take priority.', 235);
  with TButton.Create(Self) do begin
    Parent := Self;
    Caption := 'Defaults';
    SetBounds(12, 378, 94, 32);
    OnClick := DefaultsClick;
  end;
  with TButton.Create(Self) do begin
    Parent := Self;
    Caption := 'OK';
    SetBounds(326, 378, 94, 32);
    Default := True;
    OnClick := Accept;
  end;
  with TButton.Create(Self) do begin
    Parent := Self;
    Caption := 'Cancel';
    SetBounds(432, 378, 94, 32);
    Cancel := True;
    ModalResult := mrCancel;
  end;
end;

procedure TOptionsDialog.SetValues(const Value: TPreferences);
  function Optional(N: Integer): String;
  begin
    if N = 0 then Result := '' else Result := IntToStr(N);
  end;
begin
  Pause.Checked := Value.ConsolePause;
  Capture.Checked := Value.CaptureOutput;
  Clangd.Checked := Value.UseClangd;
  CMake.Checked := Value.UseCMake;
  ClangdExe.Text := Value.ClangdPath;
  CMakeExe.Text := Value.CMakePath;
  VcpkgDir.Text := Value.VcpkgPath;
  RecoveryTime.Text := IntToStr(Value.Recovery);
  Style.ItemIndex := Value.Style - 1;
  Bracket.ItemIndex := Value.Bracket;
  Indent.Text := Optional(Value.Indent);
  TabWidth.Text := Optional(Value.Tab);
  Limit.Text := Optional(Value.Limit);
  Braced.Checked := Value.BracedLists;
  OnSave.Checked := Value.FormatOnSave;
end;

procedure TOptionsDialog.DefaultsClick(Sender: TObject);
var Value: TPreferences;
begin
  Value.Defaults;
  SetValues(Value);
end;

procedure TOptionsDialog.Accept(Sender: TObject);
  procedure Invalid(Field: TEdit; const S: String);
  begin
    Pages.ActivePage := TTabSheet(Field.Parent);
    MessageDlg(S, mtError, [mbOK], 0);
    Field.SetFocus;
    Abort;
  end;
  function Tool(Field: TEdit): String;
  begin
    Result := Trim(Field.Text);
    if (Result <> '') and (not FileExists(Result) or not SameText(ExtractFileExt(Result), '.exe')) then
      Invalid(Field, 'Choose an existing executable or leave this path empty.');
    if Result <> '' then Result := ExpandFileName(Result);
  end;
  function Number(Field: TEdit; Max: Integer): Integer;
  begin
    if Trim(Field.Text) = '' then Exit(0);
    Result := StrToIntDef(Field.Text, -1);
    if (Result < 1) or (Result > Max) then
      Invalid(Field, Format('Enter 1 to %d or leave this setting blank.', [Max]));
  end;
begin
  FOptions.ConsolePause := Pause.Checked;
  FOptions.CaptureOutput := Capture.Checked;
  FOptions.UseClangd := Clangd.Checked;
  FOptions.UseCMake := CMake.Checked;
  FOptions.ClangdPath := Tool(ClangdExe);
  FOptions.CMakePath := Tool(CMakeExe);
  FOptions.VcpkgPath := Trim(VcpkgDir.Text);
  if FOptions.VcpkgPath <> '' then begin
    if not IsVcpkgRoot(FOptions.VcpkgPath) then
      Invalid(VcpkgDir, 'Choose a folder containing vcpkg.exe and the vcpkg CMake toolchain.');
    FOptions.VcpkgPath := ExpandFileName(FOptions.VcpkgPath);
  end;
  FOptions.Recovery := StrToIntDef(RecoveryTime.Text, -1);
  if (FOptions.Recovery <> 0) and ((FOptions.Recovery < 5) or (FOptions.Recovery > 86400)) then
    Invalid(RecoveryTime, 'Use 0 or an interval of 5 to 86400 seconds.');
  FOptions.Style := Style.ItemIndex + 1;
  FOptions.Bracket := Bracket.ItemIndex;
  FOptions.Indent := Number(Indent, 32);
  FOptions.Tab := Number(TabWidth, 32);
  FOptions.Limit := Number(Limit, 1000);
  FOptions.BracedLists := Braced.Checked;
  FOptions.FormatOnSave := OnSave.Checked;
  ModalResult := mrOK;
end;

function TOptionsDialog.Edit(var Value: TPreferences; Formatting: Boolean): Boolean;
begin
  FOptions := Value;
  SetValues(Value);
  if Formatting then Pages.ActivePage := FormatPage else Pages.ActivePage := Tools;
  Result := ShowModal = mrOK;
  if Result then Value := FOptions;
end;

end.
