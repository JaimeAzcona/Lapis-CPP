// SPDX-License-Identifier: GPL-2.0-or-later
// LCL port of NewProjectFrm: template, project name and language choice.
// Based on Dev-C++ (c) 2004 Bloodshed Software and Lapis++.
unit LclNewProject;

{$mode delphi}{$H+}

interface

uses Classes, SysUtils, Controls, StdCtrls, Forms, Dialogs, ProjectTemplates;

type
  TNewProjectDialog = class(TForm)
  private
    FList: TListBox;
    FDescription, FPreview: TLabel;
    FName: TEdit;
    FC, FCpp: TRadioButton;
    FDefault, FSource: TCheckBox;
    FRestoreC: Boolean;
    FOK: TButton;
    FTemplates: TArray<TProjectTemplate>;
    procedure SelectTemplate(Sender: TObject; User: Boolean = False);
    procedure Changed(Sender: TObject);
    procedure Accept(Sender: TObject);
  public
    constructor CreateFor(const Dir: String; DefCpp: Boolean; Number: Integer; const CompilerName: String = '');
    function Template: TProjectTemplate;
    function ProjectName: String;
    function UseCpp: Boolean;
    function MakeDefault: Boolean;
    function SourceOnly: Boolean;
    procedure ConfigureDestination(S: TSaveDialog);
  end;

implementation

uses LclPrompt;

constructor TNewProjectDialog.CreateFor(const Dir: String; DefCpp: Boolean; Number: Integer; const CompilerName: String);
var T: TProjectTemplate; Preferred: Integer; Compiler: TLabel;
  function Prompt(const S: String; Y: Integer): TLabel;
  begin
    Result := TLabel.Create(Self);
    Result.Parent := Self;
    Result.SetBounds(12, Y, 120, 24);
    Result.Caption := S;
  end;
begin
  inherited CreateNew(Application.MainForm);
  Caption := 'New Project';
  BorderStyle := bsDialog;
  Position := poOwnerFormCenter;
  ClientWidth := 560;
  ClientHeight := 520;
  DesignTimePPI := 96;
  FTemplates := ListTemplates(Dir);
  FList := TListBox.Create(Self);
  FList.Parent := Self;
  FList.SetBounds(12, 36, 536, 182);
  FList.AccessibleName := 'Project template';
  Prompt('&Template', 10).FocusControl := FList;
  Preferred := 0;
  for T in FTemplates do begin
    if SameText(ExtractFileName(T.FileName), '2-ConsoleApp.template') then Preferred := FList.Count;
    if T.Category <> '' then FList.Items.Add(T.Name + '   (' + T.Category + ')')
    else FList.Items.Add(T.Name);
  end;
  FList.OnDblClick := Accept;
  Prompt('Description', 230);
  FDescription := TLabel.Create(Self);
  FDescription.Parent := Self;
  FDescription.SetBounds(132, 230, 416, 44);
  FDescription.WordWrap := True;
  FDescription.AutoSize := False;
  FDescription.ShowAccelChar := False;
  FName := TEdit.Create(Self);
  FName.Parent := Self;
  FName.SetBounds(132, 278, 416, 27);
  FName.AccessibleName := 'Project or source file name';
  Prompt('&Name', 282).FocusControl := FName;
  FName.Text := 'Project' + IntToStr(Number);
  FC := TRadioButton.Create(Self);
  FC.Parent := Self;
  FC.SetBounds(132, 312, 140, 24);
  FC.Caption := '&C Project';
  FCpp := TRadioButton.Create(Self);
  FCpp.Parent := Self;
  FCpp.SetBounds(280, 312, 140, 24);
  FCpp.Caption := 'C&++ Project';
  FCpp.Checked := DefCpp;
  FC.Checked := not DefCpp;
  FDefault := TCheckBox.Create(Self);
  FDefault.Parent := Self;
  FDefault.SetBounds(132, 340, 300, 24);
  FDefault.Caption := '&Make default language';
  FSource := TCheckBox.Create(Self);
  FSource.Parent := Self;
  FSource.SetBounds(132, 368, 416, 24);
  FSource.Caption := 'Create a single &source file without a .dev project';
  Compiler := Prompt('', 400);
  Compiler.AutoSize := False;
  Compiler.SetBounds(12, 400, 536, 26);
  Compiler.ShowAccelChar := False;
  if CompilerName = '' then Compiler.Caption := 'No compiler is selected. Choose one in the toolbar before building.'
  else Compiler.Caption := 'Active compiler: ' + CompilerName;
  Compiler.Hint := Compiler.Caption;
  Compiler.ShowHint := True;
  FPreview := TLabel.Create(Self);
  FPreview.Parent := Self;
  FPreview.AutoSize := False;
  FPreview.ShowAccelChar := False;
  FPreview.WordWrap := True;
  FPreview.SetBounds(12, 430, 536, 44);
  FOK := TButton.Create(Self);
  FOK.Parent := Self;
  FOK.SetBounds(350, 480, 94, 32);
  FOK.Default := True;
  FOK.Caption := 'OK';
  FOK.OnClick := Accept;
  with TButton.Create(Self) do begin
    Parent := Self;
    SetBounds(454, 480, 94, 32);
    Cancel := True;
    ModalResult := mrCancel;
    Caption := 'Cancel';
  end;
  FList.OnSelectionChange := SelectTemplate;
  FName.OnChange := Changed;
  FSource.OnChange := Changed;
  FCpp.OnChange := Changed;
  FC.OnChange := Changed;
  if FList.Items.Count > 0 then FList.ItemIndex := Preferred;
  SelectTemplate(nil);
  ActiveControl := FList;
end;

function TNewProjectDialog.Template: TProjectTemplate;
begin
  Result := FTemplates[FList.ItemIndex];
end;

function TNewProjectDialog.ProjectName: String;
begin
  Result := FName.Text;
end;

function TNewProjectDialog.UseCpp: Boolean;
begin
  Result := FCpp.Checked;
end;

function TNewProjectDialog.MakeDefault: Boolean;
begin
  Result := FDefault.Enabled and FDefault.Checked;
end;

function TNewProjectDialog.SourceOnly: Boolean;
begin
  Result := FSource.Checked and Template.CanStandAlone;
end;

procedure TNewProjectDialog.ConfigureDestination(S: TSaveDialog);
begin
  if SourceOnly then begin
    S.Title := 'Save New Source File';
    if UseCpp then begin
      S.Filter := 'C++ source (*.cpp)|*.cpp';
      S.DefaultExt := 'cpp';
    end else begin
      S.Filter := 'C source (*.c)|*.c';
      S.DefaultExt := 'c';
    end;
  end else begin
    S.Title := 'Save New Project';
    S.Filter := 'Dev-C++ project (*.dev)|*.dev';
    S.DefaultExt := 'dev';
  end;
  S.FileName := ProjectName + '.' + S.DefaultExt;
  S.Options := (S.Options - [ofOverwritePrompt]) + [ofPathMustExist, ofNoReadOnlyReturn, ofNoChangeDir];
end;

procedure TNewProjectDialog.SelectTemplate(Sender: TObject; User: Boolean);
begin
  if FList.ItemIndex >= 0 then begin
    FDescription.Caption := Template.Description;
    if Template.CppOnly then begin
      if FC.Enabled then FRestoreC := FC.Checked;
      FC.Enabled := False;
      FCpp.Checked := True;
    end else if not FC.Enabled then begin
      FC.Enabled := True;
      if FRestoreC then FC.Checked := True;
    end;
    FDefault.Enabled := FC.Enabled;
    FSource.Enabled := Template.CanStandAlone;
    if not FSource.Enabled then FSource.Checked := False;
  end else begin
    FDescription.Caption := 'No templates found. Restore the Templates folder next to Lapis++.';
    FSource.Enabled := False;
  end;
  Changed(Sender);
end;

procedure TNewProjectDialog.Changed(Sender: TObject);
var Problem: String;
begin
  Problem := ProjectNameProblem(ProjectName);
  FOK.Enabled := (FList.ItemIndex >= 0) and (Problem = '');
  if not FOK.Enabled then FPreview.Caption := Problem
  else if SourceOnly then begin
    if UseCpp then FPreview.Caption := 'Single source file: ' + ProjectName + '.cpp'
    else FPreview.Caption := 'Single source file: ' + ProjectName + '.c';
  end else FPreview.Caption := Format('Choose an empty folder for %s.dev and %d additional file(s).', [ProjectName, Template.UnitCount]);
end;

procedure TNewProjectDialog.Accept(Sender: TObject);
begin
  // The selection can change without OnClick (keyboard or another process); check it again.
  if FList.ItemIndex < 0 then Exit;
  SelectTemplate(Sender);
  if not FOK.Enabled then begin
    MessageDlg(FPreview.Caption, mtError, [mbOK], 0);
    FName.SetFocus;
    Exit;
  end;
  ModalResult := mrOK;
end;

end.
