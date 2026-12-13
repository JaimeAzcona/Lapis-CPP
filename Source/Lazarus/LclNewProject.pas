// SPDX-License-Identifier: GPL-2.0-or-later
// LCL port of NewProjectFrm: template, project name and language choice.
// Based on Dev-C++ (c) 2004 Bloodshed Software and Lapis++.
unit LclNewProject;

{$mode delphi}{$H+}

interface

uses Classes, SysUtils, Controls, StdCtrls, Forms, ProjectTemplates;

type
  TNewProjectDialog = class(TForm)
  private
    FList: TListBox;
    FDescription: TLabel;
    FName: TEdit;
    FC, FCpp: TRadioButton;
    FDefault: TCheckBox;
    FOK: TButton;
    FTemplates: TArray<TProjectTemplate>;
    procedure SelectTemplate(Sender: TObject);
    procedure Changed(Sender: TObject);
    procedure Accept(Sender: TObject);
  public
    constructor CreateFor(const Dir: String; DefCpp: Boolean; Number: Integer);
    function Template: TProjectTemplate;
    function ProjectName: String;
    function UseCpp: Boolean;
    function MakeDefault: Boolean;
  end;

implementation

uses Dialogs, LclPrompt;

constructor TNewProjectDialog.CreateFor(const Dir: String; DefCpp: Boolean; Number: Integer);
var T: TProjectTemplate;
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
  ClientHeight := 430;
  FTemplates := ListTemplates(Dir);
  FList := TListBox.Create(Self);
  FList.Parent := Self;
  FList.SetBounds(12, 12, 536, 220);
  for T in FTemplates do
    if T.Category <> '' then FList.Items.Add(T.Name + '   (' + T.Category + ')')
    else FList.Items.Add(T.Name);
  FList.OnClick := SelectTemplate;
  FList.OnDblClick := Accept;
  Prompt('Description:', 244);
  FDescription := TLabel.Create(Self);
  FDescription.Parent := Self;
  FDescription.SetBounds(132, 244, 416, 44);
  FDescription.WordWrap := True;
  FDescription.AutoSize := False;
  Prompt('Name:', 298);
  FName := TEdit.Create(Self);
  FName.Parent := Self;
  FName.SetBounds(132, 294, 416, 27);
  FName.Text := 'Project' + IntToStr(Number);
  FName.OnChange := Changed;
  FC := TRadioButton.Create(Self);
  FC.Parent := Self;
  FC.SetBounds(132, 332, 140, 24);
  FC.Caption := '&C Project';
  FCpp := TRadioButton.Create(Self);
  FCpp.Parent := Self;
  FCpp.SetBounds(280, 332, 140, 24);
  FCpp.Caption := 'C&++ Project';
  FCpp.Checked := DefCpp;
  FC.Checked := not DefCpp;
  FDefault := TCheckBox.Create(Self);
  FDefault.Parent := Self;
  FDefault.SetBounds(132, 360, 300, 24);
  FDefault.Caption := '&Make default language';
  FOK := TButton.Create(Self);
  FOK.Parent := Self;
  FOK.SetBounds(350, 390, 94, 32);
  FOK.Default := True;
  FOK.Caption := 'OK';
  FOK.OnClick := Accept;
  with TButton.Create(Self) do begin
    Parent := Self;
    SetBounds(454, 390, 94, 32);
    Cancel := True;
    ModalResult := mrCancel;
    Caption := 'Cancel';
  end;
  if FList.Items.Count > 0 then FList.ItemIndex := 0;
  SelectTemplate(nil);
end;

function TNewProjectDialog.Template: TProjectTemplate;
begin
  Result := FTemplates[FList.ItemIndex];
end;

function TNewProjectDialog.ProjectName: String;
begin
  Result := Trim(FName.Text);
end;

function TNewProjectDialog.UseCpp: Boolean;
begin
  Result := FCpp.Checked;
end;

function TNewProjectDialog.MakeDefault: Boolean;
begin
  Result := FDefault.Checked;
end;

procedure TNewProjectDialog.SelectTemplate(Sender: TObject);
begin
  if FList.ItemIndex >= 0 then FDescription.Caption := Template.Description
  else FDescription.Caption := '';
  Changed(Sender);
end;

procedure TNewProjectDialog.Changed(Sender: TObject);
begin
  FOK.Enabled := (FList.ItemIndex >= 0) and (ProjectName <> '');
end;

procedure TNewProjectDialog.Accept(Sender: TObject);
const Invalid = ['\', '/', ':', '*', '?', '"', '<', '>', '|'];
var Ch: Char;
begin
  // The selection can change without OnClick (keyboard or another process); check it again.
  if FList.ItemIndex < 0 then Exit;
  if ProjectName = '' then Exit;
  for Ch in ProjectName do
    if (Ch in Invalid) or (Ch < ' ') then begin
      MessageDlg('A project name cannot contain \ / : * ? " < > | or control characters.',
        mtError, [mbOK], 0);
      Exit;
    end;
  ModalResult := mrOK;
end;

end.
