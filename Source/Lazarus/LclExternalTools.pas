// SPDX-License-Identifier: GPL-2.0-or-later
unit LclExternalTools;

{$mode delphi}{$H+}

interface

uses Windows, Classes, SysUtils, Forms, Controls, StdCtrls, ProcessRun;

type
  TExternalTool = record
    Name, Executable, Arguments, Directory: String;
    // One argument per line. Each line remains a single Windows argument.
  end;
  TExternalTools = TArray<TExternalTool>;
  TToolContext = record
    FileName, ProjectDir, WorkspaceDir: String;
  end;
  TExternalOutput = procedure(Lines: TStrings) of object;

  TExternalRunner = class
  private
    FWorker: TProcessRun;
    FOutput: TExternalOutput;
    FDone: TRunDoneEvent;
    procedure Lines(Lines: TStrings);
    procedure Done(Code: DWORD; Cancelled: Boolean);
    function Busy: Boolean;
  public
    constructor Create(Output: TExternalOutput; Finished: TRunDoneEvent);
    destructor Destroy; override;
    procedure Start(const Tool: TExternalTool; const Context: TToolContext);
    procedure Cancel;
    property Running: Boolean read Busy;
  end;

  TExternalToolsDialog = class(TForm)
  private
    FTools: TExternalTools;
    FList: TListBox;
    FName, FExe, FDir: TEdit;
    FArgs: TMemo;
    FUpdating: Boolean;
    procedure SelectTool(Sender: TObject);
    procedure ChangeTool(Sender: TObject);
    procedure AddTool(Sender: TObject);
    procedure RemoveTool(Sender: TObject);
    procedure MoveTool(Sender: TObject);
    procedure Browse(Sender: TObject);
    procedure Accept(Sender: TObject);
    procedure FillList(Index: Integer);
  public
    constructor CreateFor(const Tools: TExternalTools);
    function Edit(out Tools: TExternalTools): Boolean;
  end;

procedure LoadExternalTools(const FileName: String; out Tools: TExternalTools);
// Never loses a file that cannot be read: a copy is kept beside it first, or nothing is
// saved. Unread says that Tools did not come from the file. Returns the copy's name.
function SaveExternalTools(const FileName: String; const Tools: TExternalTools; Unread: Boolean = False): String;
// Validates and expands only the documented substitutions. Never invokes a shell.
procedure PrepareExternalTool(const Tool: TExternalTool; const Context: TToolContext;
  out Command, Directory: String);
function QuoteWindowsArgument(const Value: String): String;

implementation

uses fpjson, jsonparser, FpcFiles, StrUtils, Dialogs, LclPrompt;

function AbsolutePath(const S: String): Boolean;
begin
  Result := ((Length(S) >= 3) and (S[2] = ':') and (S[3] in ['\', '/'])) or
    ((Length(S) >= 3) and (S[1] = '\') and (S[2] = '\'));
end;

function QuoteWindowsArgument(const Value: String): String;
var I, Slashes: Integer;
begin
  Result := '"';
  Slashes := 0;
  for I := 1 to Length(Value) do
    if Value[I] = '\' then Inc(Slashes)
    else begin
      if Value[I] = '"' then begin
        Result := Result + StringOfChar('\', Slashes * 2 + 1) + '"';
      end else Result := Result + StringOfChar('\', Slashes) + Value[I];
      Slashes := 0;
    end;
  Result := Result + StringOfChar('\', Slashes * 2) + '"';
end;

function ExpandValue(const Value: String; const Context: TToolContext): String;
var I, Start: Integer; Token, Replacement: String;
begin
  Result := '';
  I := 1;
  while I <= Length(Value) do begin
    if Copy(Value, I, 2) <> '$(' then begin
      Result := Result + Value[I];
      Inc(I);
      Continue;
    end;
    Start := I + 2;
    I := Start;
    while (I <= Length(Value)) and (Value[I] <> ')') do Inc(I);
    if I > Length(Value) then raise Exception.Create('Unclosed tool substitution.');
    Token := Copy(Value, Start, I - Start);
    if SameText(Token, 'File') then Replacement := Context.FileName
    else if SameText(Token, 'FileDir') then Replacement := ExtractFileDir(Context.FileName)
    else if SameText(Token, 'FileName') then Replacement := ExtractFileName(Context.FileName)
    else if SameText(Token, 'ProjectDir') then Replacement := Context.ProjectDir
    else if SameText(Token, 'WorkspaceDir') then Replacement := Context.WorkspaceDir
    else raise Exception.Create('Unknown tool substitution: $(' + Token + ').');
    if Replacement = '' then raise Exception.Create('No active path is available for $(' + Token + ').');
    Result := Result + Replacement;
    Inc(I);
  end;
  if (Pos(#0, Result) > 0) or (Pos(#13, Result) > 0) or (Pos(#10, Result) > 0) then
    raise Exception.Create('Tool paths and arguments must be on one line.');
end;

procedure PrepareExternalTool(const Tool: TExternalTool; const Context: TToolContext;
  out Command, Directory: String);
var Args: TStringList; S: String;
begin
  Command := '';
  Directory := '';
  if Trim(Tool.Name) = '' then raise Exception.Create('Give the tool a name.');
  if not AbsolutePath(Tool.Executable) or not FileExists(Tool.Executable) or
     not (SameText(ExtractFileExt(Tool.Executable), '.exe') or SameText(ExtractFileExt(Tool.Executable), '.com')) then
    raise Exception.Create('Choose an existing executable with an absolute path.');
  if (Pos('"', Tool.Executable) > 0) or (Pos(#0, Tool.Executable) > 0) then
    raise Exception.Create('Invalid executable path.');
  Directory := ExpandValue(Trim(Tool.Directory), Context);
  if Directory = '' then Directory := ExtractFileDir(Tool.Executable);
  if not AbsolutePath(Directory) or not DirectoryExists(Directory) then
    raise Exception.Create('The tool working directory does not exist or is not absolute.');
  Command := QuoteWindowsArgument(Tool.Executable);
  Args := TStringList.Create;
  try
    Args.Text := Tool.Arguments;
    for S in Args do Command := Command + ' ' + QuoteWindowsArgument(ExpandValue(S, Context));
  finally Args.Free end;
end;

procedure LoadExternalTools(const FileName: String; out Tools: TExternalTools);
var Data, Item: TJSONData; A: TJSONArray; O: TJSONObject; I: Integer; Found: TExternalTools;
begin
  Tools := nil;
  Found := nil;
  if not FileExists(FileName) then Exit;
  Data := GetJSON(TFile.ReadAllText(FileName));
  try
    if not (Data is TJSONArray) then raise Exception.Create('Invalid external tools configuration.');
    A := TJSONArray(Data);
    if A.Count > 100 then raise Exception.Create('Too many external tools.');
    SetLength(Found, A.Count);
    for I := 0 to A.Count - 1 do begin
      Item := A.Items[I];
      if not (Item is TJSONObject) then raise Exception.Create('Invalid external tool entry.');
      O := TJSONObject(Item);
      Found[I].Name := O.Get('name', '');
      Found[I].Executable := O.Get('executable', '');
      Found[I].Arguments := O.Get('arguments', '');
      Found[I].Directory := O.Get('directory', '');
    end;
    Tools := Found;
  finally Data.Free end;
end;

// Copies the file to the first free name and never replaces an earlier copy.
function KeepUnreadable(const FileName: String): String;
var I: Integer; Code: DWORD; Name: String;
begin
  Result := '';
  Code := ERROR_FILE_EXISTS;
  for I := 1 to 1000 do begin
    Name := ChangeFileExt(FileName, '.unreadable-' + IntToStr(I) + ExtractFileExt(FileName));
    if CopyFileW(PWideChar(UnicodeString(FileName)), PWideChar(UnicodeString(Name)), True) then Exit(Name);
    Code := GetLastError;
    if (Code <> ERROR_FILE_EXISTS) and not DirectoryExists(Name) then Break;
  end;
  raise Exception.Create('The existing file could not be read or copied, so it was left unchanged. ' +
    SysErrorMessage(Code));
end;

function SaveExternalTools(const FileName: String; const Tools: TExternalTools; Unread: Boolean): String;
var A: TJSONArray; O: TJSONObject; T: TExternalTool; Tmp: String; ID: TGUID; Old: TExternalTools;
begin
  Result := '';
  ForceDirectories(ExtractFileDir(FileName));
  if not Unread then
    try LoadExternalTools(FileName, Old) except on E: Exception do Unread := True end;
  if Unread and FileExists(FileName) then Result := KeepUnreadable(FileName);
  CreateGUID(ID);
  Tmp := FileName + GUIDToString(ID) + '.tmp';
  A := TJSONArray.Create;
  try
    for T in Tools do begin
      O := TJSONObject.Create;
      A.Add(O);
      O.Add('name', T.Name);
      O.Add('executable', T.Executable);
      O.Add('arguments', T.Arguments);
      O.Add('directory', T.Directory);
    end;
    TFile.WriteAllText(Tmp, A.AsJSON);
    if not MoveFileExW(PWideChar(UnicodeString(Tmp)), PWideChar(UnicodeString(FileName)),
      MOVEFILE_REPLACE_EXISTING or $8) then RaiseLastOSError;
  finally
    A.Free;
    if FileExists(Tmp) then DeleteFile(Tmp);
  end;
end;

constructor TExternalRunner.Create(Output: TExternalOutput; Finished: TRunDoneEvent);
begin
  inherited Create;
  FOutput := Output;
  FDone := Finished;
end;

destructor TExternalRunner.Destroy;
begin
  FOutput := nil;
  FDone := nil;
  if Assigned(FWorker) then begin
    FWorker.Cancel;
    // The worker delivers completion through Synchronize on the main thread.
    while Assigned(FWorker) do begin
      CheckSynchronize(10);
      Sleep(10);
    end;
  end;
  inherited;
end;

function TExternalRunner.Busy: Boolean;
begin Result := Assigned(FWorker) end;

procedure TExternalRunner.Start(const Tool: TExternalTool; const Context: TToolContext);
var Command, Dir: String;
begin
  if Busy then raise Exception.Create('An external tool is already running.');
  PrepareExternalTool(Tool, Context, Command, Dir);
  FWorker := TProcessRun.Create(Command, Dir, '', [], nil, Done);
  FWorker.OnLines := Lines;
  FWorker.Start;
end;

procedure TExternalRunner.Lines(Lines: TStrings);
var I: Integer;
begin
  // ProcessRun includes the command line on a launch error. Keep arguments private.
  for I := 0 to Lines.Count - 1 do
    if StartsStr('Could not start: ', Lines[I]) then
      Lines[I] := 'Could not start the external tool. Check its executable and working directory.';
  if Assigned(FOutput) then FOutput(Lines);
end;

procedure TExternalRunner.Done(Code: DWORD; Cancelled: Boolean);
begin
  FWorker := nil;
  if Assigned(FDone) then FDone(Code, Cancelled);
end;

procedure TExternalRunner.Cancel;
begin
  if Assigned(FWorker) then FWorker.Cancel;
end;

constructor TExternalToolsDialog.CreateFor(const Tools: TExternalTools);
var B: TButton; L: TLabel;
  procedure LabelAt(const S: String; X, Y: Integer);
  begin
    L := TLabel.Create(Self);
    L.Parent := Self;
    L.SetBounds(X, Y, 410, 22);
    L.Caption := S;
  end;
  function EditAt(Y: Integer): TEdit;
  begin
    Result := TEdit.Create(Self);
    Result.Parent := Self;
    Result.SetBounds(250, Y, 440, 26);
    Result.AccessibleName := L.Caption;
    L.FocusControl := Result;
    Result.OnChange := ChangeTool;
  end;
  procedure ButtonAt(const S: String; X, Y, W: Integer; Handler: TNotifyEvent; Id: Integer = 0);
  begin
    B := TButton.Create(Self);
    B.Parent := Self;
    B.SetBounds(X, Y, W, 30);
    B.Caption := S;
    B.Tag := Id;
    B.OnClick := Handler;
  end;
begin
  inherited CreateNew(Application.MainForm);
  FTools := Copy(Tools);
  Caption := 'Configure External Tools';
  Position := poOwnerFormCenter;
  BorderStyle := bsDialog;
  ClientWidth := 704;
  ClientHeight := 440;
  FList := TListBox.Create(Self);
  FList.AccessibleName := 'External tools';
  FList.Parent := Self;
  FList.SetBounds(10, 12, 226, 270);
  FList.OnClick := SelectTool;
  ButtonAt('Add', 10, 290, 70, AddTool);
  ButtonAt('Remove', 84, 290, 74, RemoveTool);
  ButtonAt('Up', 10, 326, 70, MoveTool, -1);
  ButtonAt('Down', 84, 326, 74, MoveTool, 1);
  LabelAt('Name', 250, 12);
  FName := EditAt(34);
  LabelAt('Executable', 250, 66);
  FExe := EditAt(88);
  FExe.Width := 350;
  ButtonAt('Browse', 606, 86, 84, Browse);
  LabelAt('Working directory', 250, 122);
  FDir := EditAt(144);
  LabelAt('Arguments, one per line', 250, 178);
  FArgs := TMemo.Create(Self);
  FArgs.AccessibleName := 'Arguments, one per line';
  L.FocusControl := FArgs;
  FArgs.Parent := Self;
  FArgs.SetBounds(250, 200, 440, 130);
  FArgs.ScrollBars := ssVertical;
  FArgs.OnChange := ChangeTool;
  LabelAt('$(File), $(FileDir), $(FileName), $(ProjectDir), $(WorkspaceDir)', 250, 338);
  ButtonAt('OK', 490, 396, 96, Accept);
  B.Default := True;
  ButtonAt('Cancel', 594, 396, 96, nil);
  B.Cancel := True;
  B.ModalResult := mrCancel;
  FillList(0);
end;

procedure TExternalToolsDialog.FillList(Index: Integer);
var T: TExternalTool;
begin
  FUpdating := True;
  try
    FList.Clear;
    for T in FTools do FList.Items.Add(T.Name);
    if Index >= Length(FTools) then Index := High(FTools);
    FList.ItemIndex := Index;
  finally FUpdating := False end;
  SelectTool(Self);
end;

procedure TExternalToolsDialog.SelectTool(Sender: TObject);
var I: Integer; EnabledEdit: Boolean;
begin
  if FUpdating then Exit;
  I := FList.ItemIndex;
  FUpdating := True;
  try
    EnabledEdit := I >= 0;
    FName.Enabled := EnabledEdit;
    FExe.Enabled := EnabledEdit;
    FDir.Enabled := EnabledEdit;
    FArgs.Enabled := EnabledEdit;
    if EnabledEdit then begin
      FName.Text := FTools[I].Name;
      FExe.Text := FTools[I].Executable;
      FDir.Text := FTools[I].Directory;
      FArgs.Text := FTools[I].Arguments;
    end else begin
      FName.Clear; FExe.Clear; FDir.Clear; FArgs.Clear;
    end;
  finally FUpdating := False end;
end;

procedure TExternalToolsDialog.ChangeTool(Sender: TObject);
var I: Integer;
begin
  I := FList.ItemIndex;
  if FUpdating or (I < 0) then Exit;
  FTools[I].Name := FName.Text;
  FTools[I].Executable := FExe.Text;
  FTools[I].Directory := FDir.Text;
  FTools[I].Arguments := FArgs.Text;
  FList.Items[I] := FName.Text;
end;

procedure TExternalToolsDialog.AddTool(Sender: TObject);
var T: TExternalTool;
begin
  if Length(FTools) >= 100 then Exit;
  T := Default(TExternalTool);
  T.Name := 'New tool';
  T.Directory := '$(FileDir)';
  FTools := FTools + [T];
  FillList(High(FTools));
  FName.SetFocus;
  FName.SelectAll;
end;

procedure TExternalToolsDialog.RemoveTool(Sender: TObject);
var I: Integer;
begin
  I := FList.ItemIndex;
  if I < 0 then Exit;
  System.Delete(FTools, I, 1);
  FillList(I);
end;

procedure TExternalToolsDialog.MoveTool(Sender: TObject);
var I, J: Integer; T: TExternalTool;
begin
  I := FList.ItemIndex;
  if I < 0 then Exit;
  J := I + TComponent(Sender).Tag;
  if (J < 0) or (J >= Length(FTools)) then Exit;
  T := FTools[I]; FTools[I] := FTools[J]; FTools[J] := T;
  FillList(J);
end;

procedure TExternalToolsDialog.Browse(Sender: TObject);
var D: TOpenDialog;
begin
  D := TOpenDialog.Create(Self);
  try
    D.Filter := 'Executables|*.exe;*.com|All files|*.*';
    D.Options := D.Options + [ofFileMustExist, ofPathMustExist, ofNoChangeDir];
    D.FileName := FExe.Text;
    if D.Execute then FExe.Text := D.FileName;
  finally D.Free end;
end;

procedure TExternalToolsDialog.Accept(Sender: TObject);
var I, J: Integer; Ext, Dir, S: String; Context: TToolContext; Args: TStringList;
  procedure Invalid(Field: TWinControl; const Problem: String);
  begin
    FillList(I);
    MessageDlg(Problem, mtError, [mbOK], 0);
    Field.SetFocus;
  end;
begin
  // Check substitution syntax without requiring an open file or project.
  Context.FileName := ParamStr(0);
  Context.ProjectDir := ExtractFileDir(Context.FileName);
  Context.WorkspaceDir := Context.ProjectDir;
  for I := 0 to High(FTools) do begin
    if Trim(FTools[I].Name) = '' then begin
      Invalid(FName, 'Give each tool a name.'); Exit;
    end;
    for J := 0 to I - 1 do if SameText(Trim(FTools[I].Name), Trim(FTools[J].Name)) then begin
      Invalid(FName, 'Tool names must be unique.'); Exit;
    end;
    Ext := ExtractFileExt(FTools[I].Executable);
    if not AbsolutePath(FTools[I].Executable) or not FileExists(FTools[I].Executable) or
      not (SameText(Ext, '.exe') or SameText(Ext, '.com')) then begin
      Invalid(FExe, 'Choose an existing executable with an absolute path.'); Exit;
    end;
    Dir := Trim(FTools[I].Directory);
    try
      if Pos('$(', Dir) <> 0 then ExpandValue(Dir, Context)
      else if (Dir <> '') and (not AbsolutePath(Dir) or not DirectoryExists(Dir)) then begin
        Invalid(FDir, 'Choose an existing absolute folder, use a substitution or leave the directory blank.');
        Exit;
      end;
    except on E: Exception do begin Invalid(FDir, E.Message); Exit end end;
    Args := TStringList.Create;
    try
      Args.Text := FTools[I].Arguments;
      try
        for S in Args do ExpandValue(S, Context);
      except on E: Exception do begin Invalid(FArgs, E.Message); Exit end end;
    finally Args.Free end;
  end;
  ModalResult := mrOk;
end;

function TExternalToolsDialog.Edit(out Tools: TExternalTools): Boolean;
begin
  Result := ShowModal = mrOk;
  if Result then Tools := Copy(FTools);
end;

end.
