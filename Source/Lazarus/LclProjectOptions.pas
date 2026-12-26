// SPDX-License-Identifier: GPL-2.0-or-later
// Project Options based on ProjectOptionsFrm.pas: General, Files, Compiler, Parameters,
// Directories, Output, Makefile and Version Info pages.
// Copyright (c) 2004 Bloodshed Software and Lapis++ contributors.
unit LclProjectOptions;

{$mode delphi}{$H+}

interface

uses AppLayout, Classes, SysUtils, Controls, StdCtrls, ExtCtrls, ComCtrls, Forms, Dialogs, ProjectTypes,
  DevProject, CompilerProfile, FpcFiles;

type
  TProjectDialog = class(TForm)
  private
    FPages: TPageControl;
    FOptions: TListBox;
    FChoice: TComboBox;
    FC, FCpp, FLink, FArgs: TEdit;
    FName, FIcon: TEdit;
    FType: TRadioGroup;
    FXPThemes, FDefCpp: TCheckBox;
    FUnitList: TListBox;
    FUnitCompile, FUnitCpp, FUnitLink, FUnitOverride: TCheckBox;
    FUnitPriority: TEdit;
    FPriorityText: array of String;
    FUnitCmd: TMemo;
    FLibs, FIncludes, FResIncludes, FMakeIncludes: TMemo;
    FExeOut, FObjOut, FOutName, FLogFile, FMakefile: TEdit;
    FOverride, FLogEnabled, FUseMakefile: TCheckBox;
    FVersion: TCheckBox;
    FMajor, FMinor, FRelease, FBuild, FLanguage: TEdit;
    FInfo: array[0..8] of TEdit;
    FAutoInc, FSync: TCheckBox;
    FProfile: TdevCompilerSet;
    FProject: TDevProject;
    FValues: TCompilerOptionsValues;
    FUnits: TArray<TUnitInfo>;
    FLabels: TStringList;
    FLoadingUnit: Boolean;
    procedure SelectOption(Sender: TObject);
    procedure Choose(Sender: TObject);
    procedure Accept(Sender: TObject);
    procedure UpdateLine(Index: Integer);
    procedure SelectUnit(Sender: TObject);
    procedure UnitChanged(Sender: TObject);
    procedure BrowseIcon(Sender: TObject);
    procedure RemoveIcon(Sender: TObject);
  public
    constructor CreateFor(P: TDevProject; Profile: TdevCompilerSet);
  end;

implementation

const
  InfoKeys: array[0..8] of String = ('Company name', 'File version', 'File description',
    'Internal name', 'Legal copyright', 'Legal trademarks', 'Original filename',
    'Product name', 'Product version');

function Page(Pages: TPageControl; const Title: String): TTabSheet;
begin
  Result := TTabSheet.Create(Pages);
  Result.PageControl := Pages;
  Result.Caption := Title;
end;

function Lbl(Parent: TWinControl; const S: String; X, Y, W: Integer): TLabel;
begin
  Result := TLabel.Create(Parent);
  Result.Parent := Parent;
  Result.SetBounds(X, Y + 4, W, 22);
  Result.Caption := S;
end;

function Edit(Parent: TWinControl; const Value: String; X, Y, W: Integer): TEdit;
begin
  Result := TEdit.Create(Parent);
  Result.Parent := Parent;
  Result.SetBounds(X, Y, W, 26);
  Result.Text := Value;
end;

function Field(Parent: TWinControl; const Title, Value: String; Y: Integer): TEdit;
begin
  Lbl(Parent, Title, 8, Y, 190);
  Result := Edit(Parent, Value, 204, Y, 412);
end;

function Check(Parent: TWinControl; const S: String; Value: Boolean; X, Y: Integer): TCheckBox;
begin
  Result := TCheckBox.Create(Parent);
  Result.Parent := Parent;
  Result.SetBounds(X, Y, 400, 24);
  Result.Caption := S;
  Result.Checked := Value;
end;

function Memo(Parent: TWinControl; const Title: String; Lines: TStrings; Y, H: Integer): TMemo;
begin
  Lbl(Parent, Title, 8, Y, 600);
  Result := TMemo.Create(Parent);
  Result.Parent := Parent;
  Result.SetBounds(8, Y + 26, 608, H);
  Result.ScrollBars := ssAutoBoth;
  Result.WordWrap := False;
  if Assigned(Lines) then Result.Lines.Assign(Lines);
end;

function Button(Parent: TWinControl; const S: String; X, Y: Integer; Click: TNotifyEvent): TButton;
begin
  Result := TButton.Create(Parent);
  Result.Parent := Parent;
  Result.SetBounds(X, Y, 94, 28);
  Result.Caption := S;
  Result.OnClick := Click;
end;

constructor TProjectDialog.CreateFor(P: TDevProject; Profile: TdevCompilerSet);
var
  I: Integer;
  Lang, S: String;
  Sheet: TTabSheet;
  O: TProjOptions;
begin
  inherited CreateNew(Application.MainForm);
  FProject := P;
  FProfile := Profile;
  O := P.Options;
  FValues := Copy(O.CompilerOptions);
  if Length(FValues) < Profile.OptionCount then SetLength(FValues, Profile.OptionCount);
  FUnits := P.Units;
  Caption := 'Project Options';
  BorderStyle := bsDialog;
  Position := poOwnerFormCenter;
  ClientWidth := 660;
  ClientHeight := 560;
  FPages := TPageControl.Create(Self);
  FPages.Parent := Self;
  FPages.SetBounds(8, 8, 644, 500);

  // General
  Sheet := Page(FPages, 'General');
  FName := Field(Sheet, 'Name:', P.Name, 8);
  Lbl(Sheet, 'Filename:', 8, 40, 190);
  Lbl(Sheet, P.FileName, 204, 40, 412);
  Lbl(Sheet, 'Output:', 8, 68, 190);
  Lbl(Sheet, P.Target, 204, 68, 412);
  Lbl(Sheet, 'Units:', 8, 96, 190);
  Lbl(Sheet, IntToStr(Length(FUnits)), 204, 96, 100);
  FType := TRadioGroup.Create(Sheet);
  FType.Parent := Sheet;
  FType.Caption := 'Type:';
  FType.SetBounds(8, 132, 300, 136);
  FType.Items.Add('Win32 GUI');
  FType.Items.Add('Win32 Console');
  FType.Items.Add('Win32 Static Lib');
  FType.Items.Add('Win32 DLL');
  FType.ItemIndex := O.typ;
  Lbl(Sheet, 'Icon:', 320, 132, 290);
  FIcon := Edit(Sheet, O.Icon, 320, 158, 296);
  Button(Sheet, '&Browse...', 320, 192, BrowseIcon);
  Button(Sheet, 'Remove', 420, 192, RemoveIcon);
  FXPThemes := Check(Sheet, 'Support Windows XP Themes', O.SupportXPThemes, 8, 284);
  FDefCpp := Check(Sheet, 'Default to C++ when creating new files', O.useGPP, 8, 312);

  // Files
  Sheet := Page(FPages, 'Files');
  FUnitList := TListBox.Create(Sheet);
  FUnitList.Parent := Sheet;
  FUnitList.SetBounds(8, 8, 300, 450);
  SetLength(FPriorityText, Length(FUnits));
  for I := 0 to High(FUnits) do begin
    FUnitList.Items.Add(ExtractRelativePath(IncludeTrailingPathDelimiter(P.Root), FUnits[I].Path));
    FPriorityText[I] := IntToStr(FUnits[I].Priority);
  end;
  FUnitList.OnClick := SelectUnit;
  Lbl(Sheet, 'Build priority:', 320, 8, 120);
  FUnitPriority := Edit(Sheet, '', 450, 8, 100);
  FUnitPriority.OnChange := UnitChanged;
  FUnitCompile := Check(Sheet, 'Include in compilation process', False, 320, 44);
  FUnitLink := Check(Sheet, 'Include in linking process', False, 320, 72);
  FUnitCpp := Check(Sheet, 'Compile unit as C++', False, 320, 100);
  FUnitOverride := Check(Sheet, 'Override build command', False, 320, 128);
  FUnitCompile.OnClick := UnitChanged;
  FUnitLink.OnClick := UnitChanged;
  FUnitCpp.OnClick := UnitChanged;
  FUnitOverride.OnClick := UnitChanged;
  FUnitCmd := TMemo.Create(Sheet);
  FUnitCmd.Parent := Sheet;
  FUnitCmd.SetBounds(320, 158, 296, 300);
  FUnitCmd.OnChange := UnitChanged;

  // Compiler
  Sheet := Page(FPages, 'Compiler');
  Lbl(Sheet, ExtractFileName(P.FileName) + '   /   ' + Profile.Name, 8, 4, 600);
  FOptions := TListBox.Create(Sheet);
  FOptions.Parent := Sheet;
  FOptions.SetBounds(8, 34, 608, 370);
  FOptions.OnClick := SelectOption;
  FChoice := TComboBox.Create(Sheet);
  FChoice.Parent := Sheet;
  FChoice.SetBounds(8, 416, 608, 27);
  FChoice.Style := csDropDownList;
  FChoice.OnChange := Choose;
  Lang := ExtractFilePath(ParamStr(0)) + 'Lang\English.lng';
  if (Distribution = development) and not FileExists(Lang) then Lang := ExtractFilePath(ParamStr(0)) + '..\..\..\Lang\English.lng';
  FLabels := TStringList.Create;
  try
    if FileExists(Lang) then FLabels.LoadFromFile(Lang);
    for I := 0 to Profile.OptionCount - 1 do begin
      FOptions.Items.Add('');
      UpdateLine(I);
    end;
  finally FreeAndNil(FLabels) end;

  // Parameters (the additional command line options of the Delphi "Parameters" page)
  Sheet := Page(FPages, 'Parameters');
  FC := Field(Sheet, 'C compiler', O.CompilerCmd, 8);
  FCpp := Field(Sheet, 'C++ compiler', O.CppCompilerCmd, 44);
  FLink := Field(Sheet, 'Linker', O.LinkerCmd, 80);
  FArgs := Field(Sheet, 'Program arguments', O.CmdLineArgs, 116);

  // Directories, one per line
  Sheet := Page(FPages, 'Directories');
  FLibs := Memo(Sheet, 'Library directories:', O.Libs, 4, 110);
  FIncludes := Memo(Sheet, 'Include directories:', O.Includes, 150, 110);
  FResIncludes := Memo(Sheet, 'Resource directories:', O.ResourceIncludes, 296, 110);

  // Output
  Sheet := Page(FPages, 'Output');
  FExeOut := Field(Sheet, 'Executable output directory:', O.ExeOutput, 8);
  FObjOut := Field(Sheet, 'Object file output directory:', O.ObjectOutput, 44);
  FOverride := Check(Sheet, 'Override output filename:', O.OverrideOutput, 8, 88);
  FOutName := Edit(Sheet, O.OverridenOutput, 204, 116, 412);
  FLogEnabled := Check(Sheet, 'Compiler log autosave:', O.LogOutputEnabled, 8, 156);
  FLogFile := Edit(Sheet, O.LogOutput, 204, 184, 412);

  // Makefile
  Sheet := Page(FPages, 'Makefile');
  FUseMakefile := Check(Sheet, 'Use custom Makefile, do not generate my own', O.UseCustomMakefile, 8, 8);
  FMakefile := Edit(Sheet, O.CustomMakefile, 8, 36, 608);
  FMakeIncludes := Memo(Sheet, 'Include the following files into the Makefile:', O.MakeIncludes, 76, 200);

  // Version Info
  Sheet := Page(FPages, 'Version Info');
  with O.VersionInfo do begin
    FVersion := Check(Sheet, 'Include version info in project', O.IncludeVersionInfo, 8, 4);
    Lbl(Sheet, 'Major', 8, 36, 50);
    FMajor := Edit(Sheet, IntToStr(Major), 60, 36, 60);
    Lbl(Sheet, 'Minor', 130, 36, 50);
    FMinor := Edit(Sheet, IntToStr(Minor), 182, 36, 60);
    Lbl(Sheet, 'Release', 252, 36, 60);
    FRelease := Edit(Sheet, IntToStr(Release), 314, 36, 60);
    Lbl(Sheet, 'Build', 384, 36, 50);
    FBuild := Edit(Sheet, IntToStr(Build), 436, 36, 60);
    FLanguage := Field(Sheet, 'Language ID (hex):', IntToHex(LanguageID, 4), 70);
    for I := 0 to High(FInfo) do begin
      case I of
        0: S := CompanyName;
        1: S := FileVersion;
        2: S := FileDescription;
        3: S := InternalName;
        4: S := LegalCopyright;
        5: S := LegalTrademarks;
        6: S := OriginalFilename;
        7: S := ProductName;
      else S := ProductVersion;
      end;
      FInfo[I] := Field(Sheet, InfoKeys[I] + ':', S, 104 + I * 32);
    end;
    FAutoInc := Check(Sheet, 'Auto-increment build number on compile', AutoIncBuildNr, 8, 396);
    FSync := Check(Sheet, 'Sync product with file version', SyncProduct, 8, 424);
  end;

  Button(Self, 'OK', 448, 520, Accept).Default := True;
  with Button(Self, 'Cancel', 553, 520, nil) do begin
    Cancel := True;
    ModalResult := mrCancel;
  end;
  // Give every page's controls a window now, so automation and keyboard users can reach them.
  for I := 0 to FPages.PageCount - 1 do FPages.Pages[I].HandleNeeded;
  FPages.ActivePageIndex := 0;
  FOptions.ItemIndex := 0;
  SelectOption(nil);
  if FUnitList.Count > 0 then begin
    FUnitList.ItemIndex := 0;
    SelectUnit(nil);
  end;
end;

procedure TProjectDialog.UpdateLine(Index: Integer);
var O: TCompilerOption; S, Title: String;
begin
  O := FProfile.OptionAt(Index);
  if Assigned(FLabels) then Title := FLabels.Values[IntToStr(O.NameID)]
  else Title := Copy(FOptions.Items[Index], 1, Pos('  |  ', FOptions.Items[Index]) - 1);
  if Title = '' then Title := O.Setting;
  S := 'Default';
  if FValues[Index] <> 0 then begin
    S := O.Setting;
    if Assigned(O.Choices) then begin
      if (FValues[Index] < 0) or (FValues[Index] >= O.Choices.Count) then S := 'Invalid choice'
      else S := S + O.Choices.ValueFromIndex[FValues[Index]];
    end;
  end;
  FOptions.Items[Index] := Title + '  |  ' + S;
end;

procedure TProjectDialog.SelectOption(Sender: TObject);
var Index, I: Integer; O: TCompilerOption;
begin
  Index := FOptions.ItemIndex;
  if Index < 0 then Exit;
  O := FProfile.OptionAt(Index);
  FChoice.Clear;
  FChoice.Items.Add('Default');
  if Assigned(O.Choices) then begin
    for I := 1 to O.Choices.Count - 1 do FChoice.Items.Add(O.Choices.Names[I]);
  end else FChoice.Items.Add('Enable ' + O.Setting);
  if (FValues[Index] >= 0) and (FValues[Index] < FChoice.Items.Count) then FChoice.ItemIndex := FValues[Index];
end;

procedure TProjectDialog.Choose(Sender: TObject);
var I: Integer;
begin
  I := FOptions.ItemIndex;
  if (I < 0) or (FChoice.ItemIndex < 0) then Exit;
  FValues[I] := FChoice.ItemIndex;
  UpdateLine(I);
  FOptions.ItemIndex := I;
end;

procedure TProjectDialog.SelectUnit(Sender: TObject);
var I: Integer;
begin
  I := FUnitList.ItemIndex;
  if I < 0 then Exit;
  FLoadingUnit := True;
  try
    FUnitCompile.Checked := FUnits[I].Compile;
    FUnitLink.Checked := FUnits[I].Link;
    FUnitCpp.Checked := FUnits[I].Cpp;
    FUnitOverride.Checked := FUnits[I].OverrideBuild;
    FUnitPriority.Text := FPriorityText[I];
    FUnitCmd.Text := StringReplace(FUnits[I].BuildCmd, '<CRTAB>', LineEnding + #9, [rfReplaceAll]);
  finally FLoadingUnit := False end;
end;

procedure TProjectDialog.UnitChanged(Sender: TObject);
var I: Integer;
begin
  I := FUnitList.ItemIndex;
  if FLoadingUnit or (I < 0) then Exit;
  FUnits[I].Compile := FUnitCompile.Checked;
  FUnits[I].Link := FUnitLink.Checked;
  FUnits[I].Cpp := FUnitCpp.Checked;
  FUnits[I].OverrideBuild := FUnitOverride.Checked;
  // Keep incomplete input when switching files. Validate every draft on OK.
  FPriorityText[I] := FUnitPriority.Text;
  // ProjectOptionsFrm stores multi-line commands on one line with <CRTAB> markers.
  FUnits[I].BuildCmd := StringReplace(StringReplace(TrimRight(FUnitCmd.Text), #13#10, #10, [rfReplaceAll]),
    #10#9, '<CRTAB>', [rfReplaceAll]);
  FUnits[I].BuildCmd := StringReplace(FUnits[I].BuildCmd, #10, '<CRTAB>', [rfReplaceAll]);
end;

procedure TProjectDialog.BrowseIcon(Sender: TObject);
begin
  with TOpenDialog.Create(Self) do try
    Filter := 'Icon files (*.ico)|*.ico';
    InitialDir := FProject.Root;
    if Execute then FIcon.Text := FileName;
  finally Free end;
end;

procedure TProjectDialog.RemoveIcon(Sender: TObject);
begin
  FIcon.Text := '';
end;

procedure TProjectDialog.Accept(Sender: TObject);
var
  New: TProjOptions;
  I: Integer;
  procedure Invalid(E: TEdit; const Msg: String);
  begin
    FPages.ActivePage := TTabSheet(E.Parent);
    ActiveControl := E;
    E.SelectAll;
    raise Exception.Create(Msg);
  end;
  function Number(E: TEdit; const Title: String): Integer;
  begin
    if not TryStrToInt(Trim(E.Text), Result) or (Result < 0) or (Result > 65535) then
      Invalid(E, Title + ' must be a number from 0 to 65535.');
  end;
  procedure Lines(M: TMemo; L: TStrings);
  var S: String;
  begin
    L.Clear;
    for S in M.Lines do if Trim(S) <> '' then L.Add(Trim(S));
  end;
begin
  if Trim(FName.Text) = '' then Invalid(FName, 'The project needs a name.');
  for I := 0 to High(FUnits) do
    if not TryStrToInt(Trim(FPriorityText[I]), FUnits[I].Priority) then begin
      FUnitList.ItemIndex := I;
      SelectUnit(nil);
      Invalid(FUnitPriority, 'Build priority must be an integer.');
    end;
  FProfile.Flags(FValues, False);
  New := TProjOptions.Create;
  try
    New.Assign(FProject.Options);
    New.typ := FType.ItemIndex;
    New.useGPP := FDefCpp.Checked;
    New.Icon := Trim(FIcon.Text);
    New.SupportXPThemes := FXPThemes.Checked;
    New.CompilerOptions := Copy(FValues);
    New.CompilerCmd := FC.Text;
    New.CppCompilerCmd := FCpp.Text;
    New.LinkerCmd := FLink.Text;
    New.CmdLineArgs := FArgs.Text;
    Lines(FLibs, New.Libs);
    Lines(FIncludes, New.Includes);
    Lines(FResIncludes, New.ResourceIncludes);
    Lines(FMakeIncludes, New.MakeIncludes);
    New.ExeOutput := Trim(FExeOut.Text);
    New.ObjectOutput := Trim(FObjOut.Text);
    New.OverrideOutput := FOverride.Checked;
    New.OverridenOutput := Trim(FOutName.Text);
    New.LogOutputEnabled := FLogEnabled.Checked;
    New.LogOutput := Trim(FLogFile.Text);
    New.UseCustomMakefile := FUseMakefile.Checked;
    New.CustomMakefile := Trim(FMakefile.Text);
    New.IncludeVersionInfo := FVersion.Checked;
    with New.VersionInfo do begin
      Major := Number(FMajor, 'Major');
      Minor := Number(FMinor, 'Minor');
      Release := Number(FRelease, 'Release');
      Build := Number(FBuild, 'Build');
      if not TryStrToInt('$' + Trim(FLanguage.Text), I) or (I < 0) or (I > $FFFF) then
        Invalid(FLanguage, 'Language ID must be a hexadecimal number such as 0409.');
      LanguageID := I;
      CompanyName := FInfo[0].Text;
      FileVersion := FInfo[1].Text;
      FileDescription := FInfo[2].Text;
      InternalName := FInfo[3].Text;
      LegalCopyright := FInfo[4].Text;
      LegalTrademarks := FInfo[5].Text;
      OriginalFilename := FInfo[6].Text;
      ProductName := FInfo[7].Text;
      ProductVersion := FInfo[8].Text;
      AutoIncBuildNr := FAutoInc.Checked;
      SyncProduct := FSync.Checked;
    end;
    if New.OverrideOutput and (New.OverridenOutput = '') then
      Invalid(FOutName, 'Enter the output filename or clear "Override output filename".');
    if New.UseCustomMakefile and not FileExists(TPath.Combine(FProject.Root, New.CustomMakefile)) then
      Invalid(FMakefile, 'The custom Makefile does not exist.');
    FProject.SaveOptions(Trim(FName.Text), New, FUnits);
  finally New.Free end;
  ModalResult := mrOK;
end;

end.
