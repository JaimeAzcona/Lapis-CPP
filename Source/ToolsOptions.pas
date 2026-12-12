{
    This file is part of Lapis++, a modernization of Embarcadero Dev-C++.

    Lapis++ is free software; you can redistribute it and/or modify
    it under the terms of the GNU General Public License as published by
    the Free Software Foundation; either version 2 of the License, or
    (at your option) any later version.

    This program is distributed in the hope that it will be useful,
    but WITHOUT ANY WARRANTY; without even the implied warranty of
    MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
    GNU General Public License for more details.
}

// Lapis++: the "Tools" page of Environment Options: clangd, CMake, vcpkg, format on save and crash
// recovery, which were devcpp.ini-only settings. The page is built at run time on the dialog's page
// control. Validate checks the entries before anything is stored; Apply stores them and puts them
// into effect (clangd is restarted when its settings change, crash recovery is started, retimed or
// stopped). Empty paths mean "find it": the page shows what would be found.
unit ToolsOptions;

interface

uses
  Windows, SysUtils, Classes, Controls, StdCtrls, ExtCtrls, ComCtrls, Forms, Spin, Dialogs;

type
  // Own classes so that the windows are told apart by class name (tests read them)
  TClangdPathEdit = class(TEdit);
  TCMakePathEdit = class(TEdit);
  TVcpkgRootEdit = class(TEdit);
  TRecoveryIntervalEdit = class(TSpinEdit);
  TToolFoundLabel = class(TStaticText)
  protected
    procedure CreateParams(var Params: TCreateParams); override;
  end;

  TToolsOptionsPage = class(TComponent)
  private
    fPages: TPageControl;
    fSheet: TTabSheet;
    fBox: TScrollBox;
    fUseClangd: TCheckBox;
    fClangdPath: TClangdPathEdit;
    fClangdFound: TToolFoundLabel;
    fUseCMake: TCheckBox;
    fCMakePath: TCMakePathEdit;
    fCMakeFound: TToolFoundLabel;
    fVcpkgRoot: TVcpkgRootEdit;
    fVcpkgFound: TToolFoundLabel;
    fFormatOnSave: TCheckBox;
    fRecovery: TRecoveryIntervalEdit;
    function S(V: integer): integer;
    function AddGroup(const Caption: String; Height: integer): TGroupBox;
    function AddCheck(Parent: TWinControl; const Caption: String; Top: integer): TCheckBox;
    procedure AddPathRow(Parent: TWinControl; const Caption: String; Top: integer; Edit: TEdit;
      out Found: TToolFoundLabel; Browse: TNotifyEvent);
    procedure BrowseClangd(Sender: TObject);
    procedure BrowseCMake(Sender: TObject);
    procedure BrowseVcpkg(Sender: TObject);
    procedure PathChanged(Sender: TObject);
    procedure DefaultsClick(Sender: TObject);
    procedure ShowFound;
    function BrowseExe(Edit: TEdit; const ExeName: String): boolean;
  public
    constructor Create(AOwner: TComponent; Pages: TPageControl); reintroduce;
    procedure Load;
    // '' when the entries are acceptable; otherwise the problem (the offending control has focus)
    function Validate: String;
    procedure Apply;
    property Sheet: TTabSheet read fSheet;
  end;

// The first line printed by "Exe --version" when it contains Expect (case-insensitive); '' otherwise
function ToolVersion(const Exe, Expect: String): String;

const
  RECOVERY_MIN_SECONDS = 5;
  RECOVERY_MAX_SECONDS = 3600;
  RECOVERY_DEFAULT_SECONDS = 15;

implementation

uses
  StrUtils, Math, devCFG, FormatSupport, ClangdSupport, CMakeSupport, Recovery, main;

function ToolVersion(const Exe, Expect: String): String;
var
  OutB, ErrB: TBytes;
  Code: DWORD;
  Text: String;
  Lines: TArray<String>;
  L: String;
begin
  Result := '';
  if (Exe = '') or not FileExists(Exe) then
    Exit;
  if not RunWithInput('"' + Exe + '" --version', ExtractFilePath(Exe), nil, OutB, ErrB, Code, 10000) then
    Exit;
  Text := TEncoding.UTF8.GetString(OutB) + #10 + TEncoding.UTF8.GetString(ErrB);
  if not ContainsText(Text, Expect) then
    Exit;
  Lines := AdjustLineBreaks(Text, tlbsLF).Split([#10]);
  for L in Lines do
    if ContainsText(L, Expect) then
      Exit(Trim(L));
end;

{ TToolFoundLabel }

procedure TToolFoundLabel.CreateParams(var Params: TCreateParams);
begin
  inherited;
  // one line; a long path loses its middle ("C:\...\bin\clangd.exe") instead of wrapping
  Params.Style := Params.Style or SS_PATHELLIPSIS;
end;

{ TToolsOptionsPage }

constructor TToolsOptionsPage.Create(AOwner: TComponent; Pages: TPageControl);
var
  G: TGroupBox;
  Lbl: TLabel;
  Btn: TButton;
begin
  inherited Create(AOwner);
  fPages := Pages;
  fSheet := TTabSheet.Create(Self);
  fSheet.PageControl := Pages;
  fSheet.Caption := 'Tools';

  fBox := TScrollBox.Create(Self);
  fBox.Parent := fSheet;
  fBox.Align := alClient;
  fBox.BorderStyle := bsNone;
  fBox.VertScrollBar.Tracking := True;

  // the groups are stacked from the bottom up (alTop places later controls below earlier ones only
  // when their Top is larger)
  G := AddGroup('Code intelligence (clangd)', S(114));
  fUseClangd := AddCheck(G, 'Use clangd for diagnostics, completion and navigation', S(20));
  fClangdPath := TClangdPathEdit.Create(Self);
  AddPathRow(G, 'clangd.exe (empty: find it)', S(44), fClangdPath, fClangdFound, BrowseClangd);

  G := AddGroup('CMake', S(114));
  fUseCMake := AddCheck(G, 'Build the files of a CMake project with CMake', S(20));
  fCMakePath := TCMakePathEdit.Create(Self);
  AddPathRow(G, 'cmake.exe (empty: find it)', S(44), fCMakePath, fCMakeFound, BrowseCMake);

  G := AddGroup('vcpkg packages', S(90));
  fVcpkgRoot := TVcpkgRootEdit.Create(Self);
  AddPathRow(G, 'vcpkg folder (empty: VCPKG_ROOT, then vcpkg next to Lapis++)', S(20), fVcpkgRoot, fVcpkgFound,
    BrowseVcpkg);

  G := AddGroup('Formatting', S(52));
  fFormatOnSave := AddCheck(G, 'Format C/C++ files with clang-format when they are saved', S(22));

  G := AddGroup('Crash recovery', S(76));
  Lbl := TLabel.Create(Self);
  Lbl.Parent := G;
  Lbl.SetBounds(S(10), S(26), S(220), S(17));
  Lbl.Caption := 'Keep copies of unsaved files every';
  fRecovery := TRecoveryIntervalEdit.Create(Self);
  fRecovery.Parent := G;
  fRecovery.SetBounds(S(232), S(22), S(64), S(24));
  fRecovery.MinValue := 0;
  fRecovery.MaxValue := RECOVERY_MAX_SECONDS;
  Lbl := TLabel.Create(Self);
  Lbl.Parent := G;
  Lbl.SetBounds(S(302), S(26), S(220), S(17));
  Lbl.Caption := 'seconds (0: off)';
  Lbl := TLabel.Create(Self);
  Lbl.Parent := G;
  Lbl.SetBounds(S(10), S(50), S(500), S(17));
  Lbl.Caption := 'After a crash, Lapis++ offers the copies when it starts again.';

  Btn := TButton.Create(Self);
  Btn.Parent := fBox;
  Btn.Caption := 'Defaults';
  Btn.Hint := 'Put the defaults on this page (they are stored with OK)';
  Btn.ShowHint := True;
  Btn.SetBounds(S(8), G.Top + G.Height + S(8), S(100), S(25));
  Btn.OnClick := DefaultsClick;
end;

function TToolsOptionsPage.S(V: integer): integer;
begin
  Result := MulDiv(V, fPages.CurrentPPI, 96);
end;

function TToolsOptionsPage.AddGroup(const Caption: String; Height: integer): TGroupBox;
var
  Bottom, I: integer;
begin
  Bottom := 0;
  for I := 0 to fBox.ControlCount - 1 do
    if fBox.Controls[I] is TGroupBox then
      Bottom := Max(Bottom, fBox.Controls[I].Top + fBox.Controls[I].Height);
  Result := TGroupBox.Create(Self);
  Result.Parent := fBox;
  Result.Caption := Caption;
  Result.SetBounds(S(6), Bottom + S(6), fBox.ClientWidth - S(12), Height);
  Result.Anchors := [akLeft, akTop, akRight];
end;

function TToolsOptionsPage.AddCheck(Parent: TWinControl; const Caption: String; Top: integer): TCheckBox;
begin
  Result := TCheckBox.Create(Self);
  Result.Parent := Parent;
  Result.Caption := Caption;
  Result.SetBounds(S(10), Top, Parent.ClientWidth - S(20), S(19));
  Result.Anchors := [akLeft, akTop, akRight];
end;

procedure TToolsOptionsPage.AddPathRow(Parent: TWinControl; const Caption: String; Top: integer; Edit: TEdit;
  out Found: TToolFoundLabel; Browse: TNotifyEvent);
var
  Lbl: TLabel;
  Btn: TButton;
begin
  Lbl := TLabel.Create(Self);
  Lbl.Parent := Parent;
  Lbl.SetBounds(S(10), Top + S(2), Parent.ClientWidth - S(20), S(17));
  Lbl.Caption := Caption;
  Edit.Parent := Parent;
  Edit.SetBounds(S(10), Top + S(19), Parent.ClientWidth - S(52), S(23));
  Edit.Anchors := [akLeft, akTop, akRight];
  Edit.OnChange := PathChanged;
  Btn := TButton.Create(Self);
  Btn.Parent := Parent;
  Btn.Caption := '...';
  Btn.SetBounds(Parent.ClientWidth - S(38), Top + S(18), S(28), S(25));
  Btn.Anchors := [akTop, akRight];
  Btn.OnClick := Browse;
  Found := TToolFoundLabel.Create(Self);
  Found.Parent := Parent;
  Found.SetBounds(S(10), Top + S(44), Parent.ClientWidth - S(20), S(17));
  Found.Anchors := [akLeft, akTop, akRight];
  Found.ShowAccelChar := False;
  Found.AutoSize := False;
  Found.ShowHint := True;
end;

procedure TToolsOptionsPage.Load;
begin
  fUseClangd.Checked := devData.UseClangd;
  fClangdPath.Text := devData.ClangdPath;
  fUseCMake.Checked := devData.UseCMake;
  fCMakePath.Text := devData.CMakePath;
  fVcpkgRoot.Text := devData.VcpkgPath;
  fFormatOnSave.Checked := devFormatterClang.FormatOnSave;
  fRecovery.Value := devData.RecoveryInterval;
  ShowFound;
end;

procedure TToolsOptionsPage.ShowFound;

  function Describe(const Path, What: String): String;
  begin
    if Path = '' then
      Result := What + ' not found'
    else
      Result := 'Uses: ' + Path;
  end;

var
  P: String;
begin
  P := Trim(fClangdPath.Text);
  if (P <> '') and not FileExists(P) then
    fClangdFound.Caption := 'This file does not exist.'
  else
    fClangdFound.Caption := Describe(LocateClangd(P), 'clangd.exe');
  P := Trim(fCMakePath.Text);
  if (P <> '') and not FileExists(P) then
    fCMakeFound.Caption := 'This file does not exist.'
  else
    fCMakeFound.Caption := Describe(FindCMakeTool('cmake.exe', P, devCompilerSets.CompilationSet), 'cmake.exe');
  P := Trim(fVcpkgRoot.Text);
  if (P <> '') and not IsVcpkgRoot(P) then
    fVcpkgFound.Caption := 'Not a vcpkg folder (it needs vcpkg.exe and scripts\buildsystems\vcpkg.cmake).'
  else
    fVcpkgFound.Caption := Describe(FindVcpkgRoot(P), 'vcpkg');
  fClangdFound.Hint := fClangdFound.Caption;
  fCMakeFound.Hint := fCMakeFound.Caption;
  fVcpkgFound.Hint := fVcpkgFound.Caption;
end;

procedure TToolsOptionsPage.PathChanged(Sender: TObject);
begin
  ShowFound;
end;

function TToolsOptionsPage.BrowseExe(Edit: TEdit; const ExeName: String): boolean;
var
  Dlg: TOpenDialog;
begin
  Dlg := TOpenDialog.Create(nil);
  try
    Dlg.Filter := ExeName + '|' + ExeName + '|Programs (*.exe)|*.exe';
    Dlg.Options := Dlg.Options + [ofFileMustExist];
    if Edit.Text <> '' then
      Dlg.InitialDir := ExtractFileDir(Edit.Text);
    Result := Dlg.Execute;
    if Result then
      Edit.Text := Dlg.FileName;
  finally
    Dlg.Free;
  end;
end;

procedure TToolsOptionsPage.BrowseClangd(Sender: TObject);
begin
  BrowseExe(fClangdPath, 'clangd.exe');
end;

procedure TToolsOptionsPage.BrowseCMake(Sender: TObject);
begin
  BrowseExe(fCMakePath, 'cmake.exe');
end;

procedure TToolsOptionsPage.BrowseVcpkg(Sender: TObject);
var
  Dlg: TFileOpenDialog;
begin
  Dlg := TFileOpenDialog.Create(nil);
  try
    Dlg.Options := Dlg.Options + [fdoPickFolders, fdoPathMustExist];
    if fVcpkgRoot.Text <> '' then
      Dlg.DefaultFolder := fVcpkgRoot.Text;
    if Dlg.Execute then
      fVcpkgRoot.Text := Dlg.FileName;
  finally
    Dlg.Free;
  end;
end;

procedure TToolsOptionsPage.DefaultsClick(Sender: TObject);
begin
  fUseClangd.Checked := True;
  fClangdPath.Text := '';
  fUseCMake.Checked := True;
  fCMakePath.Text := '';
  fVcpkgRoot.Text := '';
  fFormatOnSave.Checked := False;
  fRecovery.Value := RECOVERY_DEFAULT_SECONDS;
  ShowFound;
end;

function TToolsOptionsPage.Validate: String;

  function Fail(Control: TWinControl; const Msg: String): String;
  begin
    fPages.ActivePage := fSheet;
    if Control.CanFocus then
      Control.SetFocus;
    Result := Msg;
  end;

var
  P: String;
begin
  Result := '';
  P := Trim(fClangdPath.Text);
  // a changed path is run once with --version; an unchanged one was accepted before
  if (P <> '') and not SameText(P, devData.ClangdPath) and (ToolVersion(P, 'clangd') = '') then
    Exit(Fail(fClangdPath, 'clangd.exe: "' + P + '" is not a clangd program (it must exist and answer ' +
      '"--version" with a clangd version).'));
  P := Trim(fCMakePath.Text);
  if (P <> '') and not SameText(P, devData.CMakePath) and (ToolVersion(P, 'cmake version') = '') then
    Exit(Fail(fCMakePath, 'cmake.exe: "' + P + '" is not a CMake program (it must exist and answer ' +
      '"--version" with a CMake version).'));
  P := Trim(fVcpkgRoot.Text);
  if (P <> '') and not IsVcpkgRoot(P) then
    Exit(Fail(fVcpkgRoot, 'vcpkg folder: "' + P + '" is not a vcpkg folder (it needs vcpkg.exe and ' +
      'scripts\buildsystems\vcpkg.cmake).'));
  if (fRecovery.Value <> 0) and ((fRecovery.Value < RECOVERY_MIN_SECONDS) or (fRecovery.Value > RECOVERY_MAX_SECONDS)) then
    Exit(Fail(fRecovery, Format('Crash recovery: use 0 (off) or %d to %d seconds.',
      [RECOVERY_MIN_SECONDS, RECOVERY_MAX_SECONDS])));
end;

procedure TToolsOptionsPage.Apply;
var
  ClangdChanged: boolean;
  I: integer;
begin
  ClangdChanged := (devData.UseClangd <> fUseClangd.Checked) or
    not SameText(devData.ClangdPath, Trim(fClangdPath.Text));
  devData.UseClangd := fUseClangd.Checked;
  devData.ClangdPath := Trim(fClangdPath.Text);
  devData.UseCMake := fUseCMake.Checked;
  devData.CMakePath := Trim(fCMakePath.Text);
  devData.VcpkgPath := Trim(fVcpkgRoot.Text);
  devFormatterClang.FormatOnSave := fFormatOnSave.Checked;

  if devData.RecoveryInterval <> fRecovery.Value then begin
    devData.RecoveryInterval := fRecovery.Value;
    if Assigned(EditorRecovery) then begin
      EditorRecovery.Finish; // this session's copies go; new ones are written on the new timer
      FreeAndNil(EditorRecovery);
    end;
    if devData.RecoveryInterval > 0 then
      EditorRecovery := TRecovery.Create(devData.RecoveryInterval);
  end;

  if ClangdChanged then begin
    DestroyClangd;
    CreateClangd;
    if Clangd <> nil then begin
      Clangd.OnChange := MainForm.ClangdChanged;
      for I := 0 to MainForm.EditorList.PageCount - 1 do
        if MainForm.EditorList[I] <> nil then
          Clangd.DocumentOpened(MainForm.EditorList[I].FileName);
    end;
    MainForm.ClangdChanged(nil);
  end;
end;

end.
