// SPDX-License-Identifier: GPL-2.0-or-later
unit LclProjectOptions;

{$mode delphi}{$H+}

interface

uses Classes, SysUtils, Controls, StdCtrls, Forms, Dialogs, ProjectTypes,
  DevProject, CompilerProfile;

type
  TProjectDialog = class(TForm)
  private
    FOptions: TListBox;
    FChoice: TComboBox;
    FC, FCpp, FLink, FArgs: TEdit;
    FProfile: TdevCompilerSet;
    FProject: TDevProject;
    FValues: TCompilerOptionsValues;
    FLabels: TStringList;
    procedure SelectOption(Sender: TObject);
    procedure Choose(Sender: TObject);
    procedure Accept(Sender: TObject);
    procedure UpdateLine(Index: Integer);
  public
    constructor CreateFor(P: TDevProject; Profile: TdevCompilerSet);
  end;

implementation

constructor TProjectDialog.CreateFor(P: TDevProject; Profile: TdevCompilerSet);
var I: Integer; Lang: String;
  function Entry(const S, Value: String; Y: Integer): TEdit;
  begin
    with TLabel.Create(Self) do begin
      Parent := Self;
      SetBounds(12, Y + 5, 152, 24);
      Caption := S;
    end;
    Result := TEdit.Create(Self);
    Result.Parent := Self;
    Result.SetBounds(172, Y, 475, 26);
    Result.Text := Value;
  end;
begin
  inherited CreateNew(Application.MainForm);
  FProject := P;
  FProfile := Profile;
  FValues := Copy(P.Options.CompilerOptions);
  if Length(FValues) < Profile.OptionCount then SetLength(FValues, Profile.OptionCount);
  Caption := 'Project Options';
  BorderStyle := bsDialog;
  Position := poOwnerFormCenter;
  ClientWidth := 660;
  ClientHeight := 512;
  with TLabel.Create(Self) do begin
    Parent := Self;
    SetBounds(12, 12, 633, 23);
    Caption := ExtractFileName(P.FileName) + '   /   ' + Profile.Name;
  end;
  FOptions := TListBox.Create(Self);
  FOptions.Parent := Self;
  FOptions.SetBounds(12, 40, 635, 210);
  FOptions.OnClick := SelectOption;
  FChoice := TComboBox.Create(Self);
  FChoice.Parent := Self;
  FChoice.SetBounds(12, 262, 635, 27);
  FChoice.Style := csDropDownList;
  FChoice.OnChange := Choose;
  Lang := ExtractFilePath(ParamStr(0)) + 'Lang\English.lng';
  if not FileExists(Lang) then Lang := ExtractFilePath(ParamStr(0)) + '..\..\..\Lang\English.lng';
  FLabels := TStringList.Create;
  try
    if FileExists(Lang) then FLabels.LoadFromFile(Lang);
    for I := 0 to Profile.OptionCount - 1 do begin
      FOptions.Items.Add('');
      UpdateLine(I);
    end;
  finally FreeAndNil(FLabels) end;
  FC := Entry('C compiler', P.Options.CompilerCmd, 304);
  FCpp := Entry('C++ compiler', P.Options.CppCompilerCmd, 341);
  FLink := Entry('Linker', P.Options.LinkerCmd, 378);
  FArgs := Entry('Program arguments', P.Options.CmdLineArgs, 415);
  with TButton.Create(Self) do begin
    Parent := Self;
    SetBounds(448, 466, 94, 32);
    Default := True;
    OnClick := Accept;
    Caption := 'OK';
  end;
  with TButton.Create(Self) do begin
    Parent := Self;
    SetBounds(553, 466, 94, 32);
    Cancel := True;
    ModalResult := mrCancel;
    Caption := 'Cancel';
  end;
  FOptions.ItemIndex := 0;
  SelectOption(nil);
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

procedure TProjectDialog.Accept(Sender: TObject);
begin
  FProfile.Flags(FValues, False);
  FProject.SaveSettings(FValues, FC.Text, FCpp.Text, FLink.Text, FArgs.Text);
  ModalResult := mrOK;
end;

end.
