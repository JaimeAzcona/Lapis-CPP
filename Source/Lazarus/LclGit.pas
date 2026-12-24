// SPDX-License-Identifier: GPL-2.0-or-later
// LCL binding of GitPanel's porcelain v2 records and RunGit.
unit LclGit;

{$mode delphi}{$H+}

interface

uses Classes, SysUtils, StdCtrls, ExtCtrls, ComCtrls, Controls, GitPanel;

type
  TGitTab = class;

  TGitWorker = class(TThread)
  private
    FTab: TGitTab;
    FDir, FArgs, FText, FMessage: String;
    FStatus: TGitStatus;
    FSuccess, FWorktree: Boolean;
    procedure Query;
    procedure Done;
  protected
    procedure Execute; override;
  end;

  TGitTab = class
  private
    FSheet, FLog: TTabSheet;
    FSummary: TGitSummary;
    FFiles: TGitFileList;
    FMessage: TGitMessage;
    FOutput: TGitOutput;
    FStatus: TGitStatus;
    FWorker: TGitWorker;
    FPending: Boolean;
    FAfterRefresh: TObject;
    FRefreshes: Integer;
    procedure Open(Sender: TObject);
    procedure TabChanged(Sender: TObject);
    procedure ShowStatus;
    function CanChangeFiles: Boolean;
    procedure ReloadChanged(const Root: String);
    procedure Merge(const Data: String);
    procedure Branches(const Data: String);
    procedure Start(const Dir, Args: String; const MessageText: String = '');
    function Directory: String;
    function Busy: Boolean;
    procedure InitRepository;
  public
    constructor Create(Left, Bottom: TPageControl);
    procedure RefreshIfVisible;
    procedure Execute(Sender: TObject);
    property Running: Boolean read Busy;
    // Status refreshes requested while the Git tab was visible.
    property Refreshes: Integer read FRefreshes;
  end;

const
  // Personal session files: caret, folds, open tabs and debugger state (.layout, as Delphi).
  PersonalIgnores: array[0..0] of String = ('*.layout');

// Adds the personal-file patterns that Root\.gitignore lacks; keeps everything else.
procedure AddPersonalIgnores(const Root: String);

implementation

uses Dialogs, Forms, Graphics, FpcFiles, LclMain, LclEditor, StrUtils, GitDialogs, LclPrompt, LspDocuments;

const
  MergeQuery = 'for-each-ref "--format=%(refname)%09%(symref)" refs/heads refs/remotes';
  BranchQuery = 'for-each-ref --format=%(refname:short) refs/heads';

function GitArgument(const S: String): String;
begin
  if (Pos('"', S) <> 0) or (Pos(#13, S) <> 0) or (Pos(#10, S) <> 0) or
     ((S <> '') and (S[Length(S)] = '\')) then raise Exception.Create('Invalid Git argument.');
  Result := AnsiQuotedStr(S, '"');
end;

procedure AddPersonalIgnores(const Root: String);
var Lines: TStringList; Name, Missing, S, Text: String; Found: Boolean;
begin
  Name := IncludeTrailingPathDelimiter(Root) + '.gitignore';
  Text := '';
  if FileExists(Name) then Text := TFile.ReadAllText(Name);
  Lines := TStringList.Create;
  try
    Lines.Text := Text;
    Missing := '';
    for S in PersonalIgnores do begin
      Found := Lines.IndexOf(S) >= 0;
      if not Found then Missing := Missing + S + LineEnding;
    end;
  finally Lines.Free end;
  if Missing = '' then Exit;
  if (Text <> '') and not (Text[Length(Text)] in [#10, #13]) then Text := Text + LineEnding;
  if Text <> '' then Text := Text + LineEnding;
  TFile.WriteAllText(Name, Text + '# Lapis++ personal session files' + LineEnding + Missing);
end;

procedure TGitWorker.Query;
var R: TGitRun; Arg, Tmp: String; Id: TGUID;
begin
  R := RunGit(FDir, 'rev-parse --show-toplevel');
  if not R.Ok or (R.ExitCode <> 0) then begin FStatus.Error := R.Error; Exit end;
  FStatus.Root := Trim(R.Output);
  Arg := FArgs;
  if Arg <> '' then begin
    Tmp := '';
    try
      if FMessage <> '' then begin
        CreateGUID(Id);
        Tmp := IncludeTrailingPathDelimiter(GetTempDir(False)) + 'lapis-commit-' + GUIDToString(Id);
        TFile.WriteAllText(Tmp, FMessage);
        Arg := Arg + ' -F ' + GitArgument(Tmp);
      end;
      R := RunGit(FStatus.Root, '--literal-pathspecs ' + Arg, 120000);
      FSuccess := R.Ok and (R.ExitCode = 0);
      FText := R.Output + R.Error;
      if not FSuccess then FText := 'Git failed (' + IntToStr(R.ExitCode) + ')' + LineEnding + FText;
      if FText = '' then
        if FSuccess then FText := 'Completed.' else FText := 'Git exited with ' + IntToStr(R.ExitCode);
    finally
      if Tmp <> '' then SysUtils.DeleteFile(Tmp);
    end;
  end;
  R := RunGit(FStatus.Root, '--no-optional-locks status --porcelain=v2 --branch -z --untracked-files=all');
  if not R.Ok or (R.ExitCode <> 0) then begin FStatus.Error := R.Error; Exit end;
  FStatus.Ok := ParseGitStatus(R.Output, FStatus);
  R := RunGit(FStatus.Root, 'rev-parse --verify --quiet MERGE_HEAD');
  FStatus.Merging := R.Ok and (R.ExitCode = 0);
  if FStatus.Merging then begin
    R := RunGit(FStatus.Root, 'rev-parse --path-format=absolute --git-path MERGE_MSG');
    if R.Ok and (R.ExitCode = 0) and FileExists(Trim(R.Output)) then
      FStatus.MergeMsg := TFile.ReadAllText(Trim(R.Output));
    // A merge (or pull) that stopped on conflicts is not a plain failure: say what to do next.
    if not FSuccess and (Arg <> '') then
      FText := 'Merge stopped on conflicts. Edit the files marked UU (look for <<<<<<<), Stage them, ' +
        'then Commit. Git > Merge aborts the merge.' + LineEnding + LineEnding + FText;
  end;
end;

procedure TGitWorker.Execute;
begin
  try Query except on E: Exception do FStatus.Error := E.Message end;
  Synchronize(Done);
end;

procedure TGitWorker.Done;
begin
  FTab.FWorker := nil;
  if FSuccess and (FMessage <> '') and (FTab.FMessage.Text = FMessage) then FTab.FMessage.Clear;
  // Also files that are not open, and after a command that failed halfway.
  if FWorktree or StartsStr('restore --worktree ', FArgs) then LspFilesChanged;
  if FWorktree then FTab.ReloadChanged(FDir);
  if (FArgs <> '') and not (((FArgs = BranchQuery) or (FArgs = MergeQuery)) and FSuccess) then begin
    FTab.FOutput.Text := FText;
    FTab.FLog.PageControl.ActivePage := FTab.FLog;
    if FSuccess and StartsStr('diff ', FArgs) then ShowGitDiff(FDir, FText);
  end;
  FTab.FStatus := FStatus;
  FTab.ShowStatus;
  if FTab.FPending then begin
    FTab.FPending := False;
    FTab.FAfterRefresh := nil;
    FTab.RefreshIfVisible;
  end else if (FArgs = BranchQuery) and FSuccess and FStatus.Ok then
    FTab.Branches(FText)
  else if (FArgs = MergeQuery) and FSuccess and FStatus.Ok then
    FTab.Merge(FText)
  else if Assigned(FTab.FAfterRefresh) then begin
    if FStatus.Ok then FTab.Execute(FTab.FAfterRefresh);
    FTab.FAfterRefresh := nil;
  end;
end;

constructor TGitTab.Create(Left, Bottom: TPageControl);
var Bar: TPanel;
  procedure Button(const S: String; N, X, Y: Integer);
  var B: TButton;
  begin
    B := TButton.Create(FSheet);
    B.Parent := Bar;
    B.SetBounds(X, Y, 94, 26);
    B.Caption := S;
    B.Tag := N;
    B.OnClick := Execute;
  end;
begin
  inherited Create;
  FSheet := TTabSheet.Create(Left);
  FSheet.PageControl := Left;
  FSheet.Caption := 'Git';
  FSummary := TGitSummary.Create(FSheet);
  FSummary.Parent := FSheet;
  FSummary.AutoSize := False;
  FSummary.Height := 64;
  FSummary.Align := alTop;
  Bar := TPanel.Create(FSheet);
  Bar.Parent := FSheet;
  Bar.Top := 200;
  Bar.Align := alBottom;
  Bar.Height := 86;
  Bar.BevelOuter := bvNone;
  Button('Refresh', 0, 3, 1);
  Button('Diff', 3, 100, 1);
  Button('Stage', 1, 3, 29);
  Button('Unstage', 2, 100, 29);
  Button('Discard...', 4, 3, 57);
  Button('Commit', 5, 100, 57);
  FMessage := TGitMessage.Create(FSheet);
  FMessage.Parent := FSheet;
  FMessage.Top := 100;
  FMessage.Align := alBottom;
  FMessage.Height := 70;
  FMessage.TextHint := 'Commit message';
  FMessage.Text := '';
  FFiles := TGitFileList.Create(FSheet);
  FFiles.Parent := FSheet;
  FFiles.Align := alClient;
  FFiles.ViewStyle := vsReport;
  FFiles.RowSelect := True;
  FFiles.ReadOnly := True;
  FFiles.MultiSelect := True;
  FFiles.OnDblClick := Open;
  with FFiles.Columns.Add do begin Caption := 'XY'; Width := 36 end;
  with FFiles.Columns.Add do begin Caption := 'File'; Width := 155 end;
  FLog := TTabSheet.Create(Bottom);
  FLog.PageControl := Bottom;
  FLog.Caption := 'Git';
  FOutput := TGitOutput.Create(FLog);
  FOutput.Parent := FLog;
  FOutput.Align := alClient;
  FOutput.Font.Name := 'Consolas';
  FOutput.ReadOnly := True;
  FOutput.WordWrap := False;
  FOutput.ScrollBars := ssAutoBoth;
  Left.OnChange := TabChanged;
end;

function TGitTab.Busy: Boolean;
begin
  Result := Assigned(FWorker);
end;

function TGitTab.Directory: String;
begin
  Result := '';
  if Assigned(MainForm.Editor) then Result := ExtractFileDir(MainForm.Editor.FileName);
  if (Result = '') and Assigned(MainForm.Project) then Result := MainForm.Project.Root;
end;

procedure TGitTab.Start(const Dir, Args: String; const MessageText: String);
begin
  if Busy then Exit;
  FStatus.Ok := False;
  if Dir = '' then begin
    FStatus.Error := 'Open a file or project first.';
    ShowStatus;
    Exit;
  end;
  FSummary.Caption := 'Running Git...';
  FWorker := TGitWorker.Create(True);
  FWorker.FTab := Self;
  FWorker.FDir := Dir;
  FWorker.FArgs := Args;
  FWorker.FMessage := MessageText;
  FWorker.FWorktree := StartsStr('switch ', Args) or StartsStr('merge ', Args) or
    StartsStr('stash push ', Args) or StartsStr('stash apply ', Args) or
    StartsStr('pull ', Args);
  FWorker.FreeOnTerminate := True;
  FWorker.Start;
end;

// Git > Initialize Repository: the project folder, else the current file's folder.
procedure TGitTab.InitRepository;
var Dir: String; R: TGitRun;
begin
  if Assigned(MainForm.Project) then Dir := MainForm.Project.Root else Dir := Directory;
  if Dir = '' then begin
    MessageDlg('Open a file or project first.', mtInformation, [mbOK], 0);
    Exit;
  end;
  R := RunGit(Dir, 'rev-parse --show-toplevel');
  if R.Ok and (R.ExitCode = 0) then begin
    MessageDlg(Dir + ' is already in the Git repository ' + Trim(R.Output) + '.', mtInformation, [mbOK], 0);
    Exit;
  end;
  if MessageDlg('Create a Git repository in ' + Dir + '?' + LineEnding + LineEnding +
    '.gitignore will exclude personal session files (' + String.Join(', ', PersonalIgnores) + ').',
    mtConfirmation, [mbYes, mbNo], 0, mbNo) <> mrYes then Exit;
  R := RunGit(Dir, 'init');
  if not R.Ok or (R.ExitCode <> 0) then begin
    FOutput.Text := 'Git failed (' + IntToStr(R.ExitCode) + ')' + LineEnding + R.Output + R.Error;
    FLog.PageControl.ActivePage := FLog;
    Exit;
  end;
  try
    AddPersonalIgnores(Dir);
    FOutput.Text := R.Output + 'Added personal session files to .gitignore.';
  except
    on E: Exception do FOutput.Text := R.Output + 'Could not update .gitignore: ' + E.Message;
  end;
  FLog.PageControl.ActivePage := FLog;
  FSheet.PageControl.ActivePage := FSheet;
  RefreshIfVisible;
end;

procedure TGitTab.RefreshIfVisible;
begin
  if FSheet.PageControl.ActivePage <> FSheet then Exit;
  Inc(FRefreshes);
  if Busy then FPending := True else Start(Directory, '');
end;

procedure TGitTab.TabChanged(Sender: TObject);
begin
  RefreshIfVisible;
end;

procedure TGitTab.Open(Sender: TObject);
var Name: String;
begin
  if not FStatus.Ok or (FFiles.Selected = nil) then Exit;
  Name := TPath.Combine(FStatus.Root, FStatus.Entries[FFiles.Selected.Index].Path);
  if FileExists(Name) then MainForm.OpenFile(Name);
end;

procedure TGitTab.ShowStatus;
var Staged, Changed, NewFiles: Integer; E: TGitEntry; S, Line: String;
begin
  FFiles.Items.BeginUpdate;
  try
    FFiles.Clear;
    if not FStatus.Ok then begin FSummary.Caption := FStatus.Error; Exit end;
    Staged := 0;
    Changed := 0;
    NewFiles := 0;
    for E in FStatus.Entries do begin
      if E.Staged then Inc(Staged);
      if E.Untracked then Inc(NewFiles) else if E.Unstaged then Inc(Changed);
      with FFiles.Items.Add do begin
        Caption := StringReplace(E.XY, '.', '-', [rfReplaceAll]);
        SubItems.Add(E.Path);
      end;
    end;
    S := 'Branch: ' + FStatus.Head;
    if FStatus.Merging then begin
      S := S + ' (merging)';
      if Trim(FMessage.Text) = '' then
        for Line in AdjustLineBreaks(FStatus.MergeMsg, tlbsLF).Split([#10]) do
          if not StartsStr('#', Line) then FMessage.Lines.Add(Line);
    end;
    if FStatus.Upstream <> '' then S := S + Format('  +%d -%d', [FStatus.Ahead, FStatus.Behind]);
    FSummary.Caption := S + LineEnding +
      Format('%d staged, %d changed, %d untracked', [Staged, Changed, NewFiles]);
  finally FFiles.Items.EndUpdate end;
end;

function TGitTab.CanChangeFiles: Boolean;
var I: Integer;
begin
  for I := 0 to MainForm.EditorPageControlLeft.PageCount - 1 do
    if TEditor(MainForm.EditorPageControlLeft.Pages[I]).Text.Modified then begin
      FSummary.Caption := 'Save your edits before changing the working tree.';
      Exit(False);
    end;
  Result := True;
end;

procedure TGitTab.ReloadChanged(const Root: String);
var I: Integer; Ed: TEditor; P: TPoint; Top: Integer; Prefix, Path: String;
begin
  Prefix := IncludeTrailingPathDelimiter(ExpandFileName(Root));
  for I := 0 to MainForm.EditorPageControlLeft.PageCount - 1 do begin
    Ed := TEditor(MainForm.EditorPageControlLeft.Pages[I]);
    Path := Ed.FileName;
    if not StartsText(Prefix, Path) then Continue;
    try
      if not Ed.ChangedOnDisk then Continue;
      if Ed.Text.Modified or not FileExists(Path) then begin
        MainForm.Statusbar.SimpleText := 'Kept the editor buffer for ' + Path + ' after Git changed the file.';
        Continue;
      end;
      P := Ed.Text.LogicalCaretXY;
      Top := Ed.Text.TopLine;
      Ed.OpenFile(Path);
      Ed.Text.LogicalCaretXY := P;
      Ed.Text.TopLine := Top;
      MainForm.Language.DocumentSaved(Path);
    except
      on Err: Exception do MainForm.Statusbar.SimpleText := 'Could not reload ' + Path + '. ' + Err.Message;
    end;
  end;
end;

procedure TGitTab.Merge(const Data: String);
var Names: TArray<String>; Line, Name: String; E: TGitEntry;
begin
  if FStatus.Merging then begin
    if CanChangeFiles and (MessageDlg('Abort the current merge? Edits made while resolving conflicts will be lost.',
      mtWarning, [mbYes, mbNo], 0, mbNo) = mrYes) then Start(FStatus.Root, 'merge --abort')
    else FOutput.Text := 'Merge: the merge goes on. Resolve the conflicts, Stage the files, then Commit.';
    Exit;
  end;
  if FStatus.Initial then begin FOutput.Text := 'Merge: make the first commit first.'; Exit end;
  for E in FStatus.Entries do
    if not E.Untracked then begin
      FOutput.Text := 'Merge: commit or stash uncommitted changes first.';
      Exit;
    end;
  Names := nil;
  for Line in AdjustLineBreaks(Data, tlbsLF).Split([#10]) do begin
    // A symbolic target after the tab identifies an alias such as origin/HEAD.
    if (Length(Line) < 2) or (Line[Length(Line)] <> #9) then Continue;
    Name := Copy(Line, 1, Length(Line) - 1);
    if StartsStr('refs/heads/', Name) then Name := Copy(Name, 12, MaxInt)
    else if StartsStr('refs/remotes/', Name) then Name := Copy(Name, 14, MaxInt)
    else Continue;
    if (Name <> '') and (Name <> FStatus.Head) then Names := Names + [Name];
  end;
  if Length(Names) = 0 then begin FOutput.Text := 'No other branch to merge.'; Exit end;
  Name := PickName('Merge', 'Merge which branch into ' + FStatus.Head + '?', Names);
  if (Name <> '') and CanChangeFiles and (MessageDlg('Merge ' + Name + ' into ' +
    FStatus.Head + '?', mtConfirmation, [mbYes, mbNo], 0, mbNo) = mrYes) then
    Start(FStatus.Root, 'merge --no-edit -- ' + GitArgument(Name));
end;

procedure TGitTab.Branches(const Data: String);
var Names: TArray<String>; S, Name, Args: String; Choice: TModalResult;
begin
  Names := nil;
  for S in AdjustLineBreaks(Data, tlbsLF).Split([#10]) do
    if (Trim(S) <> '') and (S <> 'Completed.') then Names := Names + [Trim(S)];
  if Length(Names) = 0 then begin
    FSummary.Caption := 'Make the first commit to create a branch.';
    Exit;
  end;
  Choice := ChooseBranch(Names, FStatus.Head, Name);
  case Choice of
    mrRetry: begin
      Name := '';
      if not InputQuery('Git', 'Create and switch to branch', Name) then Exit;
      Name := Trim(Name);
      if (Name = '') or (Name[1] = '-') then Exit;
      Args := 'switch -c ' + GitArgument(Name);
    end;
    mrOK, mrAbort: begin
      if Name = FStatus.Head then begin
        FOutput.Text := Name + ' is the current branch.';
        FLog.PageControl.ActivePage := FLog;
        Exit;
      end;
      if Choice = mrOK then Args := 'switch ' + GitArgument(Name)
      else begin
        if MessageDlg('Delete the merged branch ' + Name + '?', mtConfirmation,
          [mbYes, mbNo], 0, mbNo) <> mrYes then Exit;
        Args := 'branch -d -- ' + GitArgument(Name);
      end;
    end;
    else Exit;
  end;
  if (Choice <> mrAbort) and not CanChangeFiles then Exit;
  Start(FStatus.Root, Args);
end;

procedure TGitTab.Execute(Sender: TObject);
var
  Id, I: Integer;
  E: TGitEntry;
  Args, Files, MessageText, Name, FileName: String;
  Conflicted: Boolean;
  Remotes: TGitRemoteForm;
  Stash: TGitStashForm;
  function Confirm(const Question: String): Boolean;
  begin
    Result := MessageDlg(Question, mtWarning, [mbYes, mbNo], 0, mbNo) = mrYes;
  end;
  function Ask(const Prompt: String): Boolean;
  begin
    Name := '';
    Result := InputQuery('Git', Prompt, Name) and (Trim(Name) <> '');
    Name := Trim(Name);
    if Result and (Name[1] = '-') then raise Exception.Create('Invalid name.');
  end;
begin
  if Busy then Exit;
  Id := TComponent(Sender).Tag;
  if Id = 21 then begin InitRepository; Exit end;
  if (Id = 0) or (FSheet.PageControl.ActivePage <> FSheet) then begin
    if Id <> 0 then FAfterRefresh := Sender;
    FSheet.PageControl.ActivePage := FSheet;
    if not Busy then RefreshIfVisible;
    Exit;
  end;
  if not FStatus.Ok then begin RefreshIfVisible; Exit end;
  Files := '';
  MessageText := '';
  Conflicted := False;
  for I := 0 to FFiles.Items.Count - 1 do
    if FFiles.Items[I].Selected then begin
      E := FStatus.Entries[I];
      if (Id = 1) and not E.Unstaged then Continue;
      if (Id = 2) and not E.Staged then Continue;
      if (Id = 4) and (E.Untracked or E.Conflicted or not E.Unstaged) then Continue;
      if (Id = 4) and Assigned(MainForm.FindEditor(TPath.Combine(FStatus.Root, E.Path))) then
        raise Exception.Create('Close the selected editor before discarding changes.');
      if (Id = 1) and E.Conflicted then begin
        FileName := TPath.Combine(FStatus.Root, E.Path);
        if FileExists(FileName) and HasConflictMarkers(TFile.ReadAllText(FileName)) then
          Conflicted := True;
      end;
      Files := Files + ' ' + GitArgument(E.Path);
      if (Id = 2) and (E.OrigPath <> '') then Files := Files + ' ' + GitArgument(E.OrigPath);
    end;
  if (Id in [1..4]) and (Files = '') then begin
    FSummary.Caption := 'Select an applicable changed file.';
    Exit;
  end;
  case Id of
    1: begin
      if Conflicted and not Confirm('Conflict markers remain. Stage these files and mark them resolved?') then begin
    FOutput.Text := 'Stage: cancelled. Edit the conflicts first.';
    Exit;
  end;
      Args := 'add --' + Files;
    end;
    2: if FStatus.Initial then Args := 'rm --cached --' + Files else Args := 'restore --staged --' + Files;
    3: begin
      E := FStatus.Entries[FFiles.Selected.Index];
      if E.Untracked then begin
        FileName := TPath.Combine(FStatus.Root, E.Path);
        FOutput.Text := TFile.ReadAllText(FileName);
        FLog.PageControl.ActivePage := FLog;
        ShowGitDiff(E.Path, FOutput.Text);
        Exit;
      end;
      Args := 'diff --no-ext-diff';
      if E.Staged and not E.Unstaged then Args := Args + ' --cached';
      Args := Args + ' --' + Files;
    end;
    4: begin
      if not Confirm('Discard unstaged edits to these tracked files?' + LineEnding + Files) then Exit;
      Args := 'restore --worktree --' + Files;
    end;
    5: begin
      MessageText := FMessage.Text;
      if Trim(MessageText) = '' then begin FSummary.Caption := 'Enter a commit message.'; Exit end;
      Args := 'commit --cleanup=strip';
    end;
    6: begin
      if FStatus.Initial then begin FSummary.Caption := 'History: no commits yet.'; Exit end;
      Args := 'log --max-count=200 --date=short --decorate --format="%h%d %s%n    %ad %an"';
      if (FFiles.SelCount = 1) and Assigned(FFiles.Selected) then begin
        E := FStatus.Entries[FFiles.Selected.Index];
        if not E.Untracked then Args := Args + ' --follow -- ' + GitArgument(E.Path);
      end;
    end;
    7: Args := BranchQuery;
    8: begin if not Ask('Create and switch to branch') then Exit; Args := 'switch -c ' + GitArgument(Name) end;
    9: begin if not Ask('Switch to branch') then Exit; Args := 'switch ' + GitArgument(Name) end;
    10: begin
      if not Ask('Delete a merged local branch') then Exit;
      if Name = FStatus.Head then begin FSummary.Caption := 'Cannot delete the current branch.'; Exit end;
      if not Confirm('Delete branch ' + Name + '?') then Exit;
      Args := 'branch -d -- ' + GitArgument(Name);
    end;
    11: begin
      FLog.PageControl.ActivePage := FLog;
      Args := MergeQuery;
    end;
    12: begin
      if not CanChangeFiles then Exit;
      Remotes := TGitRemoteForm.CreateFor(MainForm, FStatus.Root, FStatus.Head, FStatus.Upstream);
      try
        Remotes.ShowModal;
        if Remotes.RepoChanged then begin
          ReloadChanged(FStatus.Root);
          RefreshIfVisible;
        end;
      finally Remotes.Free end;
      Exit;
    end;
    13: begin
      if not CanChangeFiles then Exit;
      Stash := TGitStashForm.CreateFor(MainForm, FStatus.Root);
      try
        Stash.ShowModal;
        if Stash.RepoChanged then begin
          ReloadChanged(FStatus.Root);
          RefreshIfVisible;
        end;
      finally Stash.Free end;
      Exit;
    end;
    14: begin
      if not Confirm('Stash working changes, including untracked files?') then Exit;
      Args := 'stash push --include-untracked';
    end;
    15..17: begin
      if not Ask('Stash number') or (StrToIntDef(Name, -1) < 0) then Exit;
      case Id of
        15: Args := 'stash show -p ';
        16: Args := 'stash apply ';
        17: begin if not Confirm('Drop stash ' + Name + '?') then Exit; Args := 'stash drop ' end;
      end;
      Args := Args + 'stash@{' + IntToStr(StrToInt(Name)) + '}';
    end;
    18: Args := 'fetch';
    19: Args := 'pull --ff-only';
    20: Args := 'push';
    else Exit;
  end;
  if (Id in [18..20]) and not Confirm('Run git ' + Args + ' in ' + FStatus.Root + '?') then Exit;
  if (Id in [8,9,11,14,16,19]) and not CanChangeFiles then Exit;
  Start(FStatus.Root, Args, MessageText);
end;

end.
