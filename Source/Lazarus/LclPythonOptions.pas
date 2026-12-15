// SPDX-License-Identifier: GPL-2.0-or-later
unit LclPythonOptions;
{$mode delphi}{$H+}
interface
uses Classes, SysUtils, Forms, Controls, StdCtrls, Dialogs, PythonEnvironment;

function ChooseInterpreter(var Settings: TPythonSettings; out Version: String): Boolean;

implementation
uses LclPrompt;

type
  TInterpreterDialog = class(TForm)
  public
    Choice: TComboBox;
    Info: TLabel;
    Folder, Version: String;
    procedure ActionClick(Sender: TObject);
    procedure Build(const Settings: TPythonSettings);
  end;

procedure TInterpreterDialog.Build(const Settings: TPythonSettings);
  procedure Button(const Title: String; X, Y, W, Id: Integer);
  var B: TButton;
  begin
    B := TButton.Create(Self);
    B.Parent := Self;
    B.Caption := Title;
    B.SetBounds(X,Y,W,32);
    B.Tag := Id;
    if Id = 0 then begin B.Cancel := True; B.ModalResult := mrCancel end
    else B.OnClick := ActionClick;
    B.Default := Id = 1;
  end;
begin
  Folder := Settings.Root;
  Caption := 'Python Interpreter';
  Position := poOwnerFormCenter;
  BorderStyle := bsDialog;
  ClientWidth := 620;
  ClientHeight := 246;
  with TLabel.Create(Self) do begin
    Parent := Self;
    AutoSize := False;
    SetBounds(16,12,588,44);
    ShowAccelChar := False;
    WordWrap := True;
    Caption := 'Interpreter for ' + Folder;
  end;
  Choice := TComboBox.Create(Self);
  Choice.Parent := Self;
  Choice.SetBounds(16,60,482,28);
  PythonInterpreters(Folder, Choice.Items);
  Choice.Text := Settings.Executable;
  Button('Browse...',505,57,99,2);
  Info := TLabel.Create(Self);
  Info.Parent := Self;
  Info.AutoSize := False;
  Info.SetBounds(16,100,588,82);
  Info.WordWrap := True;
  Info.ShowAccelChar := False;
  Info.Caption := 'Select a trusted Python 3 executable. Check version runs it. Creating a virtual environment uses the selected interpreter and requires confirmation.';
  Button('Check version',16,196,125,3);
  Button('Create .venv...',150,196,140,4);
  Button('Use interpreter',365,196,132,1);
  Button('Cancel',506,196,98,0);
end;

procedure TInterpreterDialog.ActionClick(Sender: TObject);
var Exe: String;
begin
  try
    if TButton(Sender).Tag = 2 then begin
      with TOpenDialog.Create(Self) do try
        Filter := 'Python interpreter (*.exe)|*.exe';
        Options := Options + [ofFileMustExist];
        if Execute then Choice.Text := FileName;
      finally Free end;
      Exit;
    end;
    Exe := Trim(Choice.Text);
    if TButton(Sender).Tag = 4 then begin
      if MessageDlg('Create .venv in ' + Folder + ' using ' + Exe + '?', mtConfirmation,
        [mbYes,mbNo],0,mbNo) <> mrYes then Exit;
      Exe := CreateEnvironment(Exe, Folder, True);
      Choice.Text := Exe;
    end;
    Version := PythonVersion(Exe);
    Info.Caption := Version + '  ' + Exe;
    if TButton(Sender).Tag = 1 then ModalResult := mrOK;
  except on E: Exception do Info.Caption := E.Message end;
end;

function ChooseInterpreter(var Settings: TPythonSettings; out Version: String): Boolean;
var D: TInterpreterDialog;
begin
  D := TInterpreterDialog.CreateNew(Application.MainForm);
  try
    D.Build(Settings);
    Result := D.ShowModal = mrOK;
    if Result then begin
      Settings.Interpreter := Trim(D.Choice.Text);
      Settings.Save;
      Version := D.Version;
    end;
  finally D.Free end;
end;
end.
