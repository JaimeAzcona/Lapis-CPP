// SPDX-License-Identifier: GPL-2.0-or-later
// Editor of the Edit > Insert templates, as the Snippets page of Delphi's Editor Options:
// the list (menu text, section, description) and the code of the selected template.
unit LclCodeInsDlg;

{$mode delphi}{$H+}

interface

uses Classes, SysUtils, Forms, Controls, StdCtrls, ComCtrls, LclCodeIns;

type
  TCodeTemplatesDialog = class(TForm)
  private
    List: TListView;
    NameEdit, DescEdit, SepEdit: TEdit;
    LanguageEdit: TComboBox;
    Code: TMemo;
    FTemplates: TCodeTemplates;
    FUpdating: Boolean;
    procedure Fill;
    procedure Select(Sender: TObject; Item: TListItem; Selected: Boolean);
    procedure Changed(Sender: TObject);
    procedure AddClick(Sender: TObject);
    procedure RemoveClick(Sender: TObject);
    procedure DefaultsClick(Sender: TObject);
    procedure Accept(Sender: TObject);
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
    // Edits a copy; True and Templates changed only on OK.
    function Edit(Templates: TCodeTemplates): Boolean;
  end;

implementation

uses Dialogs;

constructor TCodeTemplatesDialog.Create(AOwner: TComponent);
  function Field(const S: String; X, Y, W: Integer): TEdit;
  begin
    with TLabel.Create(Self) do begin
      Parent := Self;
      SetBounds(X, Y + 4, 90, 22);
      Caption := S;
    end;
    Result := TEdit.Create(Self);
    Result.Parent := Self;
    Result.SetBounds(X + 92, Y, W, 26);
    Result.OnChange := Changed;
  end;
  function Btn(const S: String; X, Y: Integer; Handler: TNotifyEvent): TButton;
  begin
    Result := TButton.Create(Self);
    Result.Parent := Self;
    Result.Caption := S;
    Result.SetBounds(X, Y, 94, 30);
    Result.OnClick := Handler;
  end;
begin
  inherited CreateNew(AOwner);
  Caption := 'Code Templates';
  Position := poOwnerFormCenter;
  BorderStyle := bsDialog;
  ClientWidth := 640;
  ClientHeight := 520;
  FTemplates := TCodeTemplates.Create;
  List := TListView.Create(Self);
  List.Parent := Self;
  List.SetBounds(8, 8, 520, 180);
  List.ViewStyle := vsReport;
  List.ReadOnly := True;
  List.RowSelect := True;
  List.HideSelection := False;
  with List.Columns.Add do begin Caption := 'Menu text'; Width := 190 end;
  with List.Columns.Add do begin Caption := 'Section'; Width := 70 end;
  with List.Columns.Add do begin Caption := 'Language'; Width := 90 end;
  with List.Columns.Add do begin Caption := 'Description'; Width := 150 end;
  List.OnSelectItem := Select;
  Btn('&Add', 538, 8, AddClick);
  Btn('&Remove', 538, 44, RemoveClick);
  NameEdit := Field('Menu text', 8, 198, 250);
  SepEdit := Field('Section', 360, 198, 60);
  DescEdit := Field('Description', 8, 232, 240);
  with TLabel.Create(Self) do begin
    Parent := Self;
    SetBounds(350, 236, 90, 22);
    Caption := 'Language';
  end;
  LanguageEdit := TComboBox.Create(Self);
  LanguageEdit.Parent := Self;
  LanguageEdit.SetBounds(442, 232, 180, 26);
  LanguageEdit.Items.Add('C++');
  LanguageEdit.Items.Add('Python');
  LanguageEdit.OnChange := Changed;
  with TLabel.Create(Self) do begin
    Parent := Self;
    SetBounds(8, 266, 600, 22);
    Caption := 'Code (*|* marks where the caret goes):';
  end;
  Code := TMemo.Create(Self);
  Code.Parent := Self;
  Code.SetBounds(8, 290, 624, 180);
  Code.ScrollBars := ssBoth;
  Code.WordWrap := False;
  Code.WantTabs := True;
  Code.Font.Name := 'Consolas';
  Code.OnChange := Changed;
  Btn('Defaults', 8, 480, DefaultsClick);
  with Btn('OK', 430, 480, Accept) do Default := True;
  with Btn('Cancel', 538, 480, nil) do begin
    Cancel := True;
    ModalResult := mrCancel;
  end;
end;

destructor TCodeTemplatesDialog.Destroy;
begin
  FTemplates.Free;
  inherited;
end;

procedure TCodeTemplatesDialog.Fill;
var I, Keep: Integer;
begin
  Keep := List.ItemIndex;
  FUpdating := True;
  try
    List.Items.BeginUpdate;
    try
      List.Items.Clear;
      for I := 0 to FTemplates.Count - 1 do
        with List.Items.Add do begin
          Caption := FTemplates[I].Caption;
          SubItems.Add(IntToStr(FTemplates[I].Sep));
          SubItems.Add(FTemplates[I].Language);
          SubItems.Add(FTemplates[I].Desc);
        end;
    finally List.Items.EndUpdate end;
  finally FUpdating := False end;
  if Keep >= List.Items.Count then Keep := List.Items.Count - 1;
  if (Keep < 0) and (List.Items.Count > 0) then Keep := 0;
  List.ItemIndex := Keep;
  Select(nil, nil, True);
end;

procedure TCodeTemplatesDialog.Select(Sender: TObject; Item: TListItem; Selected: Boolean);
var I: Integer;
begin
  if FUpdating or not Selected then Exit;
  I := List.ItemIndex;
  FUpdating := True;
  try
    NameEdit.Enabled := I >= 0;
    DescEdit.Enabled := I >= 0;
    SepEdit.Enabled := I >= 0;
    Code.Enabled := I >= 0;
    LanguageEdit.Enabled := I >= 0;
    if I < 0 then begin
      NameEdit.Text := '';
      DescEdit.Text := '';
      SepEdit.Text := '';
      LanguageEdit.Text := '';
      Code.Text := '';
      Exit;
    end;
    NameEdit.Text := FTemplates[I].Caption;
    DescEdit.Text := FTemplates[I].Desc;
    SepEdit.Text := IntToStr(FTemplates[I].Sep);
    Code.Text := FTemplates[I].Code;
    LanguageEdit.Text := FTemplates[I].Language;
  finally FUpdating := False end;
end;

procedure TCodeTemplatesDialog.Changed(Sender: TObject);
var I: Integer; T: TCodeTemplate;
begin
  I := List.ItemIndex;
  if FUpdating or (I < 0) then Exit;
  T.Caption := NameEdit.Text;
  T.Desc := DescEdit.Text;
  T.Sep := StrToIntDef(Trim(SepEdit.Text), 0);
  T.Code := AdjustLineBreaks(Code.Text, tlbsCRLF);
  T.Language := Trim(LanguageEdit.Text);
  FTemplates.Change(I, T);
  FUpdating := True;
  try
    List.Items[I].Caption := T.Caption;
    List.Items[I].SubItems[0] := IntToStr(T.Sep);
    List.Items[I].SubItems[1] := T.Language;
    List.Items[I].SubItems[2] := T.Desc;
  finally FUpdating := False end;
end;

procedure TCodeTemplatesDialog.AddClick(Sender: TObject);
var Sep: Integer;
begin
  if FTemplates.Count > 0 then Sep := FTemplates[FTemplates.Count - 1].Sep else Sep := 1;
  FTemplates.Add('New template', '', '*|*', Sep);
  Fill;
  List.ItemIndex := FTemplates.Count - 1;
  Select(nil, nil, True);
  if NameEdit.CanFocus then begin
    NameEdit.SetFocus;
    NameEdit.SelectAll;
  end;
end;

procedure TCodeTemplatesDialog.RemoveClick(Sender: TObject);
begin
  if List.ItemIndex < 0 then Exit;
  FTemplates.Delete(List.ItemIndex);
  Fill;
end;

procedure TCodeTemplatesDialog.DefaultsClick(Sender: TObject);
begin
  if MessageDlg('Replace every template with the default list?', mtConfirmation, [mbYes, mbNo], 0) <> mrYes then Exit;
  FTemplates.Defaults;
  Fill;
end;

procedure TCodeTemplatesDialog.Accept(Sender: TObject);
var I, J: Integer; Name: String;
begin
  // codeinsertion.ini keys each template by its menu text: it must be there, and unique.
  for I := 0 to FTemplates.Count - 1 do begin
    Name := Trim(FTemplates[I].Caption);
    if (Name = '') or (Pos('[', Name) > 0) or (Pos(']', Name) > 0) or (Pos('_', Name) > 0) then begin
      List.ItemIndex := I;
      Select(nil, nil, True);
      MessageDlg('Give each template a menu text without "_", "[" or "]".', mtError, [mbOK], 0);
      Exit;
    end;
    if SameText(Name, 'LapisSnippets') then begin
      MessageDlg('This menu text is reserved for snippet settings.', mtError, [mbOK], 0);
      Exit;
    end;
    for J := 0 to I - 1 do
      if SameText(Trim(FTemplates[J].Caption), Name) then begin
        List.ItemIndex := I;
        Select(nil, nil, True);
        MessageDlg('Two templates are called "' + Name + '". Give each a different menu text.', mtError, [mbOK], 0);
        Exit;
      end;
  end;
  ModalResult := mrOK;
end;

function TCodeTemplatesDialog.Edit(Templates: TCodeTemplates): Boolean;
var I: Integer;
begin
  FTemplates.Clear;
  for I := 0 to Templates.Count - 1 do
    with Templates[I] do FTemplates.Add(Caption, Desc, Code, Sep, Language);
  Fill;
  Result := ShowModal = mrOK;
  if Result then begin
    Templates.Clear;
    for I := 0 to FTemplates.Count - 1 do
      with FTemplates[I] do Templates.Add(Trim(Caption), Desc, Code, Sep, Language);
  end;
end;

end.
