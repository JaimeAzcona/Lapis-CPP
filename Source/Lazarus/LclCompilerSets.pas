// SPDX-License-Identifier: GPL-2.0-or-later
// Tools > Compiler Options: Delphi's per-compiler-set settings (CompOptForm) for the
// detected toolchains. General: commands added to the compiler and the linker.
// Directories: binaries, libraries, C and C++ includes. Programs: the file names of
// gcc, g++, make, gdb, windres and gprof, searched in the binary folders.
// Stored as Delphi's [CompilerSets_N] keys, in one 'CompilerSet <toolchain>' section each.
unit LclCompilerSets;

{$mode delphi}{$H+}

interface

uses Classes, SysUtils, Forms, Controls, StdCtrls, ComCtrls, CompilerProfile;

type
  TSetValues = record
    CompOpt, LinkOpt: String;
    Bins, Libs, CIncludes, CppIncludes: String; // one folder per line
    Programs: array[0..5] of String;           // gcc, g++, make, gdb, windres, gprof
  end;

  TCompilerSetsDialog = class(TForm)
  private
    FSets: array of TdevCompilerSet;
    FValues: array of TSetValues;
    FShown: Integer;
    SetBox: TComboBox;
    Pages: TPageControl;
    CompAdd, LinkAdd: TCheckBox;
    CompOptEdit, LinkOptEdit: TEdit;
    DirMemos: array[0..3] of TMemo;
    ProgramEdits: array[0..5] of TEdit;
    procedure Show(Index: Integer);
    procedure Keep;
    procedure SetChanged(Sender: TObject);
    procedure DefaultsClick(Sender: TObject);
    procedure Accept(Sender: TObject);
  public
    constructor Create(AOwner: TComponent); override;
    // Edit Sets, starting with Current. On OK the sets are changed and saved to FileName.
    function Edit(const Sets: array of TdevCompilerSet; Current: Integer; const FileName: String): Boolean;
  end;

const
  ProgramKeys: array[0..5] of String = ('gcc', 'g++', 'make', 'gdb', 'windres', 'gprof');

function ValuesOf(S: TdevCompilerSet): TSetValues;
// Validate and apply to S; an error message when the compilers are not found ('' when applied).
function ApplyValues(S: TdevCompilerSet; const V: TSetValues): String;
// Read every set's section from devcpp.ini (missing sections keep the defaults). A set whose
// stored programs are missing falls back to its defaults; the messages say which.
procedure LoadCompilerSets(const FileName: String; const Sets: array of TdevCompilerSet; Messages: TStrings);
// Write every set's section; other sections and keys are kept. Atomic.
// ActiveIndex = -2 leaves the current selection unchanged. A removal is limited
// to one custom profile. Save its replacement selection in the same transaction.
procedure SaveCompilerSets(const FileName: String; const Sets: array of TdevCompilerSet;
  ActiveIndex: Integer = -2; const ActiveKey: String = ''; const RemoveKey: String = '');

implementation

uses Windows, IniFiles, Dialogs, LclPrompt, FpcFiles, ToolchainProbe;

function ExeDir: String;
begin
  Result := ExtractFilePath(ParamStr(0));
end;

function ListText(L: TStrings): String;
begin
  Result := TrimRight(L.Text);
end;

procedure SetList(L: TStrings; const Text: String);
var Parts: TStringList; S: String;
begin
  Parts := TStringList.Create;
  try
    Parts.Text := Text;
    L.Clear;
    for S in Parts do
      if Trim(S) <> '' then L.Add(ExcludeTrailingPathDelimiter(Trim(S)));
  finally Parts.Free end;
end;

function ValuesOf(S: TdevCompilerSet): TSetValues;
begin
  Result.CompOpt := S.CompOpt;
  Result.LinkOpt := S.LinkOpt;
  Result.Bins := ListText(S.BinDir);
  Result.Libs := ListText(S.LibDir);
  Result.CIncludes := ListText(S.CDir);
  Result.CppIncludes := ListText(S.CppDir);
  Result.Programs[0] := S.GccName;
  Result.Programs[1] := S.GppName;
  Result.Programs[2] := S.MakeName;
  Result.Programs[3] := S.GdbName;
  Result.Programs[4] := S.WindresName;
  Result.Programs[5] := S.GprofName;
end;

function SameValues(const A, B: TSetValues): Boolean;
var I: Integer;
begin
  Result := (A.CompOpt = B.CompOpt) and (A.LinkOpt = B.LinkOpt) and (Trim(A.Bins) = Trim(B.Bins)) and
    (Trim(A.Libs) = Trim(B.Libs)) and (Trim(A.CIncludes) = Trim(B.CIncludes)) and
    (Trim(A.CppIncludes) = Trim(B.CppIncludes));
  for I := 0 to 5 do Result := Result and SameText(Trim(A.Programs[I]), Trim(B.Programs[I]));
end;

// The binary folders V will give S: the toolchain's own folder stays first for a bundled set,
// since it holds the compiler that was detected.
procedure BinFolders(S: TdevCompilerSet; const V: TSetValues; L: TStrings);
var Own: String; I: Integer;
begin
  Own := S.BinDir[0];
  SetList(L, V.Bins);
  if S.Custom then Exit;
  for I := L.Count - 1 downto 0 do
    if SameFileName(L[I], Own) then L.Delete(I);
  L.Insert(0, Own);
end;

function CheckValues(S: TdevCompilerSet; const V: TSetValues): String;
var I, J: Integer; L: TStringList; Found: Boolean;
begin
  Result := '';
  for I := 0 to 5 do
    if Trim(V.Programs[I]) = '' then Exit(Format('%s: enter a file name for %s.', [S.Name, ProgramKeys[I]]));
  L := TStringList.Create;
  try
    BinFolders(S, V, L);
    for J := 0 to L.Count - 1 do
      if not ToolPathAbsolute(L[J]) then Exit('Choose a full binary folder on a drive without semicolons.');
    if SameText(Trim(V.Programs[0]), Trim(V.Programs[1])) then
      Exit('Choose separate C and C++ compiler drivers.');
    for I := 0 to 1 do begin
      if not SameText(ExtractFileExt(Trim(V.Programs[I])), '.exe') then
        Exit('Choose a compiler executable (.exe).');
      Found := False;
      for J := 0 to L.Count - 1 do
        Found := Found or FileExists(IncludeTrailingPathDelimiter(L[J]) + Trim(V.Programs[I]));
      if not Found then
        Exit(Format('%s: %s was not found in the binary folders.', [S.Name, Trim(V.Programs[I])]));
    end;
  finally L.Free end;
end;

function ApplyValues(S: TdevCompilerSet; const V: TSetValues): String;
begin
  Result := CheckValues(S, V);
  if Result <> '' then Exit;
  S.CompOpt := Trim(V.CompOpt);
  S.LinkOpt := Trim(V.LinkOpt);
  BinFolders(S, V, S.BinDir);
  SetList(S.LibDir, V.Libs);
  SetList(S.CDir, V.CIncludes);
  SetList(S.CppDir, V.CppIncludes);
  S.GccName := Trim(V.Programs[0]);
  S.GppName := Trim(V.Programs[1]);
  S.MakeName := Trim(V.Programs[2]);
  S.GdbName := Trim(V.Programs[3]);
  S.WindresName := Trim(V.Programs[4]);
  S.GprofName := Trim(V.Programs[5]);
  S.UpdatePrograms;
end;

procedure LoadCompilerSets(const FileName: String; const Sets: array of TdevCompilerSet; Messages: TStrings);
var Ini: TMemIniFile; S: TdevCompilerSet;
begin
  if not FileExists(FileName) then Exit;
  Ini := TMemIniFile.Create(FileName);
  try
    for S in Sets do begin
      if not Ini.SectionExists(S.SettingsSection) then Continue;
      S.DefaultSettings;
      S.ReadSettings(Ini, S.SettingsSection, ExeDir);
      try
        S.UpdatePrograms;
      except
        on E: Exception do begin
          S.DefaultSettings;
          try
            S.UpdatePrograms;
            if Assigned(Messages) then Messages.Add(E.Message + ' Using the default programs of ' + S.Name + '.');
          except
            // The installation itself disappeared while the IDE was running.
            // Let the user recover it without blocking unrelated settings.
            on Missing: Exception do
              if Assigned(Messages) then Messages.Add(Missing.Message + ' Open Tools > Toolchain Setup.');
          end;
        end;
      end;
    end;
  finally Ini.Free end;
end;

procedure SaveCompilerSets(const FileName: String; const Sets: array of TdevCompilerSet;
  ActiveIndex: Integer; const ActiveKey, RemoveKey: String);
var Tmp: String; Ini: TMemIniFile; S: TdevCompilerSet;
begin
  Tmp := TFile.SettingsTempName(FileName);
  try
    if FileExists(FileName) and not CopyFileW(PWideChar(UTF8Decode(FileName)),
      PWideChar(UTF8Decode(Tmp)), True) then RaiseLastOSError;
    Ini := TMemIniFile.Create(Tmp);
    try
      if RemoveKey <> '' then begin
        if Copy(RemoveKey, 1, 5) <> 'user-' then raise Exception.Create('Only custom profiles can be removed.');
        Ini.EraseSection('CompilerSet ' + RemoveKey);
      end;
      if ActiveIndex >= -1 then begin
        Ini.WriteInteger('Options', 'CompilerSet', ActiveIndex);
        Ini.WriteString('Options', 'CompilerSetKey', ActiveKey);
      end;
      for S in Sets do S.WriteSettings(Ini, S.SettingsSection, ExeDir);
      Ini.UpdateFile;
    finally Ini.Free end;
    if not MoveFileExW(PWideChar(UTF8Decode(Tmp)), PWideChar(UTF8Decode(FileName)),
      MOVEFILE_REPLACE_EXISTING or $8) then RaiseLastOSError;
  finally
    if FileExists(Tmp) then SysUtils.DeleteFile(Tmp);
  end;
end;

constructor TCompilerSetsDialog.Create(AOwner: TComponent);
const
  DirNames: array[0..3] of String = ('Binaries', 'Libraries', 'C includes', 'C++ includes');
  ProgramNames: array[0..5] of String = ('C compiler (gcc)', 'C++ compiler (g++)', 'Make', 'Debugger (gdb)',
    'Resource compiler (windres)', 'Profiler (gprof)');
var General, Dirs, Progs: TTabSheet; I: Integer;
  function Page(const S: String): TTabSheet;
  begin
    Result := TTabSheet.Create(Self);
    Result.PageControl := Pages;
    Result.Caption := S;
  end;
  procedure LabelAt(P: TWinControl; const S: String; X, Y, W: Integer);
  begin
    with TLabel.Create(Self) do begin
      Parent := P;
      SetBounds(X, Y, W, 22);
      Caption := S;
    end;
  end;
begin
  inherited CreateNew(AOwner);
  Caption := 'Compiler Options';
  Position := poOwnerFormCenter;
  BorderStyle := bsDialog;
  ClientWidth := 560;
  ClientHeight := 520;
  LabelAt(Self, 'Compiler set', 12, 15, 110);
  SetBox := TComboBox.Create(Self);
  SetBox.Parent := Self;
  SetBox.AccessibleName := 'Compiler set to edit';
  SetBox.Style := csDropDownList;
  SetBox.SetBounds(124, 10, 424, 26);
  SetBox.OnChange := SetChanged;
  Pages := TPageControl.Create(Self);
  Pages.Parent := Self;
  Pages.SetBounds(6, 46, 548, 420);
  General := Page('General');
  CompAdd := TCheckBox.Create(Self);
  CompAdd.Parent := General;
  CompAdd.SetBounds(12, 12, 500, 24);
  CompAdd.Caption := 'Add the following commands when calling the compiler:';
  CompOptEdit := TEdit.Create(Self);
  CompOptEdit.Parent := General;
  CompOptEdit.SetBounds(12, 40, 516, 26);
  LinkAdd := TCheckBox.Create(Self);
  LinkAdd.Parent := General;
  LinkAdd.SetBounds(12, 84, 500, 24);
  LinkAdd.Caption := 'Add the following commands when calling the linker:';
  LinkOptEdit := TEdit.Create(Self);
  LinkOptEdit.Parent := General;
  LinkOptEdit.SetBounds(12, 112, 516, 26);
  LabelAt(General, 'These apply to this compiler set only, after the commands in', 12, 156, 516);
  LabelAt(General, 'Environment Options > Compiler, which apply to every set.', 12, 178, 516);
  LabelAt(General, 'To switch active compilers, use the toolbar or Toolchain Setup.', 12, 212, 516);
  Dirs := Page('Directories');
  for I := 0 to 3 do begin
    LabelAt(Dirs, DirNames[I] + ' (one folder per line)', 12, 6 + I * 94, 400);
    DirMemos[I] := TMemo.Create(Self);
    DirMemos[I].Parent := Dirs;
    DirMemos[I].AccessibleName := DirNames[I];
    DirMemos[I].SetBounds(12, 28 + I * 94, 516, 64);
    DirMemos[I].ScrollBars := ssAutoBoth;
    DirMemos[I].WordWrap := False;
  end;
  Progs := Page('Programs');
  for I := 0 to 5 do begin
    LabelAt(Progs, ProgramNames[I], 12, 16 + I * 40, 220);
    ProgramEdits[I] := TEdit.Create(Self);
    ProgramEdits[I].Parent := Progs;
    ProgramEdits[I].AccessibleName := ProgramNames[I];
    ProgramEdits[I].SetBounds(236, 12 + I * 40, 292, 26);
  end;
  LabelAt(Progs, 'File names are searched in the binary folders, in order.', 12, 262, 516);
  with TButton.Create(Self) do begin
    Parent := Self;
    Caption := 'Defaults';
    SetBounds(12, 478, 94, 32);
    OnClick := DefaultsClick;
  end;
  with TButton.Create(Self) do begin
    Parent := Self;
    Caption := 'OK';
    SetBounds(348, 478, 94, 32);
    Default := True;
    OnClick := Accept;
  end;
  with TButton.Create(Self) do begin
    Parent := Self;
    Caption := 'Cancel';
    SetBounds(454, 478, 94, 32);
    Cancel := True;
    ModalResult := mrCancel;
  end;
end;

procedure TCompilerSetsDialog.Show(Index: Integer);
var V: TSetValues; I: Integer;
begin
  FShown := Index;
  V := FValues[Index];
  CompAdd.Checked := V.CompOpt <> '';
  CompOptEdit.Text := V.CompOpt;
  LinkAdd.Checked := V.LinkOpt <> '';
  LinkOptEdit.Text := V.LinkOpt;
  DirMemos[0].Text := V.Bins;
  DirMemos[1].Text := V.Libs;
  DirMemos[2].Text := V.CIncludes;
  DirMemos[3].Text := V.CppIncludes;
  for I := 0 to 5 do ProgramEdits[I].Text := V.Programs[I];
end;

// The shown set's controls back into its values.
procedure TCompilerSetsDialog.Keep;
var V: TSetValues; I: Integer;
begin
  if (FShown < 0) or (FShown > High(FValues)) then Exit;
  V := FValues[FShown];
  if CompAdd.Checked then V.CompOpt := Trim(CompOptEdit.Text) else V.CompOpt := '';
  if LinkAdd.Checked then V.LinkOpt := Trim(LinkOptEdit.Text) else V.LinkOpt := '';
  V.Bins := DirMemos[0].Text;
  V.Libs := DirMemos[1].Text;
  V.CIncludes := DirMemos[2].Text;
  V.CppIncludes := DirMemos[3].Text;
  for I := 0 to 5 do V.Programs[I] := Trim(ProgramEdits[I].Text);
  FValues[FShown] := V;
end;

procedure TCompilerSetsDialog.SetChanged(Sender: TObject);
begin
  Keep;
  if SetBox.ItemIndex >= 0 then Show(SetBox.ItemIndex);
end;

procedure TCompilerSetsDialog.DefaultsClick(Sender: TObject);
var S: TdevCompilerSet; V: TSetValues; I: Integer;
begin
  if FShown < 0 then Exit;
  // Defaults of the shown set, without changing the set itself until OK.
  S := FSets[FShown];
  V := FValues[FShown];
  V.CompOpt := '';
  V.LinkOpt := '';
  V.Bins := S.DetectedBin;
  V.Libs := '';
  V.CIncludes := '';
  V.CppIncludes := '';
  if S.IsClang then begin
    V.Programs[0] := 'clang.exe';
    V.Programs[1] := 'clang++.exe';
  end else begin
    V.Programs[0] := 'gcc.exe';
    V.Programs[1] := 'g++.exe';
  end;
  V.Programs[2] := 'mingw32-make.exe';
  V.Programs[3] := 'gdb.exe';
  V.Programs[4] := 'windres.exe';
  V.Programs[5] := 'gprof.exe';
  for I := 0 to High(FValues) do
    if I = FShown then FValues[I] := V;
  Show(FShown);
end;

procedure TCompilerSetsDialog.Accept(Sender: TObject);
var I, J: Integer; Err: String; Missing: TStringList; Names: array[0..5] of String; Changed: Boolean;
begin
  Keep;
  // Resolve the edited programs on private copies. A failed save must not
  // change the programs or flags used by the next build.
  for I := 0 to High(FSets) do begin
    if SameValues(ValuesOf(FSets[I]), FValues[I]) then Continue;
    Err := CheckValues(FSets[I], FValues[I]);
    if Err <> '' then begin
      SetBox.ItemIndex := I;
      Show(I);
      Pages.ActivePageIndex := 2;
      MessageDlg(Err, mtError, [mbOK], 0);
      Exit;
    end;
  end;
  Missing := TStringList.Create;
  try
    // Programs other than the compilers may be missing (Delphi warned too): say which, for the
    // sets changed here only (Clang has no gdb of its own; debugging then uses WinLibs' gdb).
    for I := 0 to High(FSets) do begin
      Changed := not SameValues(ValuesOf(FSets[I]), FValues[I]);
      if not Changed then Continue;
      Err := ApplyValues(FSets[I], FValues[I]);
      if Err <> '' then raise Exception.Create(Err);
      Names[0] := FSets[I].MakeName;
      Names[1] := FSets[I].GdbName;
      Names[2] := FSets[I].WindresName;
      Names[3] := FSets[I].GprofName;
      for J := 0 to 3 do
        if FSets[I].FindTool(Names[J]) = '' then Missing.Add(FSets[I].Name + ': ' + Names[J]);
    end;
    if Missing.Count > 0 then
      MessageDlg('Not found in the binary folders:' + LineEnding + Missing.Text, mtWarning, [mbOK], 0);
  finally Missing.Free end;
  ModalResult := mrOK;
end;

function TCompilerSetsDialog.Edit(const Sets: array of TdevCompilerSet; Current: Integer; const FileName: String): Boolean;
var I: Integer;
begin
  if Length(Sets) = 0 then raise Exception.Create('No compiler sets were found.');
  if (Current < 0) or (Current > High(Sets)) then Current := 0;
  FShown := -1;
  SetBox.Items.Clear;
  SetLength(FValues, Length(Sets));
  SetLength(FSets, Length(Sets));
  try
    for I := 0 to High(Sets) do begin
      FSets[I] := TdevCompilerSet.CreateCopy(Sets[I]);
      FValues[I] := ValuesOf(Sets[I]);
      SetBox.Items.Add(Sets[I].Name + ' (' + Sets[I].Key + ')');
    end;
    SetBox.ItemIndex := Current;
    Show(Current);
    for I := 0 to Pages.PageCount - 1 do Pages.Pages[I].HandleNeeded;
    Result := ShowModal = mrOK;
    if Result then begin
      SaveCompilerSets(FileName, FSets);
      for I := 0 to High(Sets) do Sets[I].AssignSettings(FSets[I]);
    end;
  finally
    for I := 0 to High(FSets) do FSets[I].Free;
    FSets := nil;
  end;
end;

end.
