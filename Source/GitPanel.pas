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

// Lapis++: the Git tab of the left panel. Runs git.exe (found on PATH) on a worker thread and shows
// the branch and the changed files of the repository that holds the active file (or the project):
// stage, unstage, diff, commit, and discard working-tree changes after a confirmation; the history
// (git log) of the branch or of a file; list, switch to, create and delete (merged only) local
// branches. Nothing here talks to a remote: no fetch, pull or push.
unit GitPanel;
{$IFDEF FPC}{$mode delphi}{$H+}{$ENDIF}

interface

uses
  Windows, SysUtils, Classes, Controls, StdCtrls, ExtCtrls, ComCtrls, Forms, Graphics;

type
  // Own classes so that their windows are told apart by class name (tests read them).
  TGitFileList = class(TListView);
  TGitSummary = class(TStaticText);
  TGitOutput = class(TMemo);
  TGitMessage = class(TMemo);
  TGitBranchList = class(TListBox);
  TGitBranchForm = class(TForm)
  public
    procedure ListDblClick(Sender: TObject);
  end;

  TGitEntry = record
    XY: String; // porcelain v2 status letters: X = staged, Y = working tree, '.' = unchanged; '??' untracked
    Path: String; // relative to the repository root, '/' separated
    OrigPath: String; // renames and copies: the old path
    function Staged: boolean;
    function Unstaged: boolean;
    function Untracked: boolean;
    function Conflicted: boolean; // unmerged (a merge, pull or stash apply stopped on it)
  end;

  TGitStatus = record
    Ok: boolean;
    Error: String;
    Root: String;
    Head: String;
    Upstream: String;
    Ahead, Behind: integer;
    Initial: boolean; // no commit yet
    Merging: boolean; // a merge stopped (MERGE_HEAD exists)
    MergeMsg: String; // its prepared commit message
    Entries: TArray<TGitEntry>;
  end;

  TGitRun = record
    Ok: boolean; // started and finished within the time limit
    ExitCode: DWORD;
    Output: String;
    Error: String;
  end;

  {$IFNDEF FPC}
  TGitJob = class(TThread)
  private
    fWork: TProc;
    fDone: TProc;
  protected
    procedure Execute; override;
  public
    constructor Create(Work, Done: TProc);
  end;

  TGitPanel = class(TComponent)
  private
    fPages: TPageControl;
    fSheet: TTabSheet;
    fSummary: TGitSummary;
    fButtons: TGridPanel;
    fList: TGitFileList;
    fSplitter: TSplitter;
    fOutput: TGitOutput;
    fCommitPanel: TPanel;
    fMessage: TGitMessage;
    fCommitBtn: TButton;
    fStatus: TGitStatus;
    fJob: TGitJob;
    fBusy: boolean;
    fPendingRefresh: boolean;
    fDeferred: TNotifyEvent; // a button pressed while a job ran: done when it ends
    fDirFunc: TFunc<String>;
    function S(V: integer): integer;
    function MakeButton(const Caption, Hint: String; Handler: TNotifyEvent): TButton;
    procedure StartJob(Work, Done: TProc);
    function Defer(Handler: TNotifyEvent): boolean;
    procedure ShowStatus;
    procedure SetOutput(const Text: String);
    function Selected: TArray<TGitEntry>;
    procedure RunOnPaths(const Args, What: String; const Entries: TArray<TGitEntry>);
    procedure RefreshClick(Sender: TObject);
    procedure StageClick(Sender: TObject);
    procedure UnstageClick(Sender: TObject);
    procedure DiscardClick(Sender: TObject);
    procedure DiffClick(Sender: TObject);
    procedure CommitClick(Sender: TObject);
    procedure ListDblClick(Sender: TObject);
    procedure HistoryClick(Sender: TObject);
    procedure BranchesClick(Sender: TObject);
    procedure NewBranchClick(Sender: TObject);
    procedure RunBranchCommand(const Args, What: String);
    procedure RemoteClick(Sender: TObject);
    procedure StashClick(Sender: TObject);
    procedure MergeClick(Sender: TObject);
  public
    constructor Create(AOwner: TComponent; Pages: TPageControl; DirFunc: TFunc<String>); reintroduce;
    destructor Destroy; override;
    procedure Refresh;
    procedure RefreshIfVisible;
    property Sheet: TTabSheet read fSheet;
  end;

  {$ELSE}
function PickName(const Title, Prompt: String; const Names: TArray<String>): String;
function ChooseBranch(const Branches: TArray<String>; const Current: String;
  out Name: String): TModalResult;
  {$ENDIF}
function GitExe: String;
function RunGit(const Dir, Args: String; TimeoutMs: DWORD = 30000): TGitRun;
function ParseGitStatus(const Output: String; var Status: TGitStatus): boolean;

{$IFNDEF FPC}
var
  GitView: TGitPanel = nil;
{$ENDIF}

implementation

uses
  {$IFDEF FPC}StrUtils, FormatSupport;
  {$ELSE}System.IOUtils, System.UITypes, StrUtils, Math, Dialogs, FormatSupport, main, GitDialogs;{$ENDIF}

function TGitEntry.Untracked: boolean;
begin
  Result := XY = '??';
end;

function TGitEntry.Conflicted: boolean;
begin
  Result := (Pos('U', XY) > 0) or (XY = 'AA') or (XY = 'DD');
end;

function TGitEntry.Staged: boolean;
begin
  Result := not Untracked and (Length(XY) = 2) and (XY[1] <> '.');
end;

function TGitEntry.Unstaged: boolean;
begin
  Result := Untracked or ((Length(XY) = 2) and (XY[2] <> '.'));
end;

function GitExe: String;
{$IFDEF FPC}
var Dir: String;
begin
  // Do not search the current project directory for executables.
  for Dir in GetEnvironmentVariable('PATH').Split([';']) do
    if (ExtractFileDrive(Dir) <> '') and FileExists(IncludeTrailingPathDelimiter(Dir) + 'git.exe') then
      Exit(IncludeTrailingPathDelimiter(Dir) + 'git.exe');
  Result := '';
end;
{$ELSE}
var
  Buf: array[0..MAX_PATH] of Char;
  FilePart: PChar;
begin
  if SearchPath(nil, 'git.exe', nil, MAX_PATH, Buf, FilePart) > 0 then
    Result := Buf
  else
    Result := '';
end;

{$ENDIF}

function RunGit(const Dir, Args: String; TimeoutMs: DWORD): TGitRun;
var
  OutB, ErrB: TBytes;
  Exe: String;
begin
  Result.Ok := False;
  Result.ExitCode := $FFFFFFFF;
  Result.Output := '';
  Result.Error := '';
  Exe := GitExe;
  if Exe = '' then begin
    Result.Error := 'git.exe was not found on PATH.';
    Exit;
  end;
  // quotepath off: paths come back as UTF-8, not octal escapes; no colours, no pager (output is a file)
  if not RunWithInput('"' + Exe + '" -c core.quotepath=false -c color.ui=false ' + Args, Dir, nil, OutB, ErrB,
    Result.ExitCode, TimeoutMs) then begin
    Result.Error := 'git did not start or did not finish within ' + IntToStr(TimeoutMs div 1000) + ' s: git ' + Args;
    Exit;
  end;
  Result.Ok := True;
  {$IFDEF FPC}
  SetLength(Result.Output, Length(OutB));
  if Length(OutB) > 0 then Move(OutB[0], Result.Output[1], Length(OutB));
  SetLength(Result.Error, Length(ErrB));
  if Length(ErrB) > 0 then Move(ErrB[0], Result.Error[1], Length(ErrB));
  {$ELSE}
  Result.Output := TEncoding.UTF8.GetString(OutB);
  Result.Error := TEncoding.UTF8.GetString(ErrB);
  {$ENDIF}
end;

// Splits the first Count space-separated fields off S; the rest (a path, which may hold spaces) is Rest.
function SplitFields(const S: String; Count: integer; out Fields: TArray<String>; out Rest: String): boolean;
var
  I, P, Q: integer;
begin
  SetLength(Fields, Count);
  P := 1;
  for I := 0 to Count - 1 do begin
    Q := PosEx(' ', S, P);
    if Q = 0 then
      Exit(False);
    Fields[I] := Copy(S, P, Q - P);
    P := Q + 1;
  end;
  Rest := Copy(S, P, MaxInt);
  Result := True;
end;

function ParseGitStatus(const Output: String; var Status: TGitStatus): boolean;
var
  Parts: TArray<String>;
  Fields: TArray<String>;
  I, Count: integer;
  Line, Rest: String;
  List: TArray<TGitEntry>;

  procedure Add(const XY, Path, Orig: String);
  begin
    List[Count].XY := XY;
    List[Count].Path := Path;
    List[Count].OrigPath := Orig;
    Inc(Count);
  end;

begin
  Status.Head := '';
  Status.Upstream := '';
  Status.Ahead := 0;
  Status.Behind := 0;
  Status.Initial := False;
  Parts := Output.Split([#0]);
  // Each entry consumes at least one part, including paths with spaces.
  SetLength(List, Length(Parts));
  Count := 0;
  I := 0;
  while I < Length(Parts) do begin
    Line := Parts[I];
    Inc(I);
    if Line = '' then
      Continue;
    if StartsStr('# branch.oid ', Line) then
      Status.Initial := Copy(Line, 14, MaxInt) = '(initial)'
    else if StartsStr('# branch.head ', Line) then
      Status.Head := Copy(Line, 15, MaxInt)
    else if StartsStr('# branch.upstream ', Line) then
      Status.Upstream := Copy(Line, 19, MaxInt)
    else if StartsStr('# branch.ab ', Line) then begin
      Fields := Copy(Line, 13, MaxInt).Split([' ']);
      if Length(Fields) = 2 then begin
        Status.Ahead := Abs(StrToIntDef(Fields[0], 0));
        Status.Behind := Abs(StrToIntDef(Fields[1], 0));
      end;
    end else if StartsStr('1 ', Line) then begin
      if SplitFields(Line, 8, Fields, Rest) then
        Add(Fields[1], Rest, '');
    end else if StartsStr('2 ', Line) then begin
      // the old path follows as its own NUL-terminated entry
      if SplitFields(Line, 9, Fields, Rest) and (I < Length(Parts)) then begin
        Add(Fields[1], Rest, Parts[I]);
        Inc(I);
      end;
    end else if StartsStr('u ', Line) then begin
      if SplitFields(Line, 10, Fields, Rest) then
        Add(Fields[1], Rest, '');
    end else if StartsStr('? ', Line) then
      Add('??', Copy(Line, 3, MaxInt), '');
  end;
  SetLength(List, Count);
  Status.Entries := List;
  Result := True;
end;

{$IFNDEF FPC}
{ TGitJob }

constructor TGitJob.Create(Work, Done: TProc);
begin
  fWork := Work;
  fDone := Done;
  FreeOnTerminate := False;
  inherited Create(False);
end;

procedure TGitJob.Execute;
var
  Done: TProc;
begin
  try
    fWork();
  except
    // the work procedures record their own errors; never let one end the thread unreported
  end;
  Done := fDone;
  Queue(
    procedure
    begin
      Done();
    end);
end;

{ TGitPanel }

constructor TGitPanel.Create(AOwner: TComponent; Pages: TPageControl; DirFunc: TFunc<String>);
var
  Lbl: TLabel;
begin
  inherited Create(AOwner);
  fPages := Pages;
  fDirFunc := DirFunc;

  // with a fourth tab the captions no longer fit a narrow panel: wrap them instead of hiding some
  Pages.MultiLine := True;
  fSheet := TTabSheet.Create(Self);
  fSheet.PageControl := Pages;
  fSheet.Caption := 'Git';
  fSheet.ImageIndex := -1;

  fSummary := TGitSummary.Create(Self);
  fSummary.Parent := fSheet;
  fSummary.Align := alTop;
  fSummary.AutoSize := False;
  fSummary.Height := S(62); // three lines: the counts wrap in a narrow panel
  fSummary.ShowHint := True;
  fSummary.Caption := 'Open the Git tab with a file of a repository open.';

  // rows of two buttons that share the panel's width
  fButtons := TGridPanel.Create(Self);
  fButtons.Parent := fSheet;
  fButtons.Align := alTop;
  fButtons.BevelOuter := bvNone;
  fButtons.Height := S(135);
  fButtons.ColumnCollection.Clear;
  fButtons.RowCollection.Clear;
  for var C := 1 to 2 do
    fButtons.ColumnCollection.Add.Value := 50;
  for var R := 1 to 5 do
    fButtons.RowCollection.Add.Value := 20;
  MakeButton('Stage', 'git add: the selected files', StageClick);
  MakeButton('Unstage', 'git restore --staged: the selected files', UnstageClick);
  MakeButton('Diff', 'Show the staged and unstaged changes of the selected file', DiffClick);
  MakeButton('Refresh', 'Read the status again', RefreshClick);
  MakeButton('Discard...', 'git restore: throw away working-tree changes of the selected files (asks first)', DiscardClick);
  MakeButton('History', 'git log: the commits of the branch, or of the selected file', HistoryClick);
  MakeButton('Branches', 'The local branches: switch to one, make a new one, or delete a merged one', BranchesClick);
  MakeButton('Remote...', 'Fetch, pull and push; add or remove remotes', RemoteClick);
  MakeButton('Stash...', 'Put uncommitted changes aside and bring them back', StashClick);
  MakeButton('Merge...', 'Merge another branch into the current one; or abort a merge that stopped on conflicts',
    MergeClick);

  // bottom: commit message and button, then the output/diff view above it
  fCommitPanel := TPanel.Create(Self);
  fCommitPanel.Parent := fSheet;
  fCommitPanel.Align := alBottom;
  fCommitPanel.BevelOuter := bvNone;
  fCommitPanel.Height := S(96);
  fCommitPanel.Top := 30000; // bottom-most: alBottom controls are stacked by their Top

  Lbl := TLabel.Create(Self);
  Lbl.Parent := fCommitPanel;
  Lbl.Align := alTop;
  Lbl.Caption := 'Commit message:';

  fCommitBtn := TButton.Create(Self);
  fCommitBtn.Parent := fCommitPanel;
  fCommitBtn.Align := alBottom;
  fCommitBtn.Height := S(25);
  fCommitBtn.Caption := 'Commit';
  fCommitBtn.Hint := 'git commit: the staged changes, with this message';
  fCommitBtn.ShowHint := True;
  fCommitBtn.OnClick := CommitClick;

  fMessage := TGitMessage.Create(Self);
  fMessage.Parent := fCommitPanel;
  fMessage.Align := alClient;
  fMessage.ScrollBars := ssVertical;
  fMessage.WantReturns := True;

  fOutput := TGitOutput.Create(Self);
  fOutput.Parent := fSheet;
  fOutput.Align := alBottom;
  fOutput.Height := S(150);
  fOutput.Top := 20000; // above the commit area
  fOutput.ReadOnly := True;
  fOutput.ScrollBars := ssBoth;
  fOutput.WordWrap := False;
  fOutput.Font.Name := 'Consolas';
  fOutput.Font.Size := 9;

  fSplitter := TSplitter.Create(Self);
  fSplitter.Parent := fSheet;
  fSplitter.Align := alBottom;
  fSplitter.Top := 10000; // above the output

  fList := TGitFileList.Create(Self);
  fList.Parent := fSheet;
  fList.Align := alClient;
  fList.ViewStyle := vsReport;
  fList.MultiSelect := True;
  fList.ReadOnly := True;
  fList.RowSelect := True;
  fList.HideSelection := False;
  with fList.Columns.Add do begin
    Caption := 'St';
    Width := S(32);
  end;
  with fList.Columns.Add do begin
    Caption := 'File';
    Width := S(400);
  end;
  fList.ShowHint := True;
  fList.Hint := 'St: staged and working-tree status (M modified, A added, D deleted, R renamed, ' +
    'U conflict, - unchanged, ?? untracked). Double-click opens the file.';
  fList.OnDblClick := ListDblClick;
end;

destructor TGitPanel.Destroy;
begin
  if Assigned(fJob) then begin
    fJob.WaitFor;
    TThread.RemoveQueuedEvents(fJob);
    FreeAndNil(fJob);
  end;
  inherited;
end;

function TGitPanel.S(V: integer): integer;
begin
  Result := MulDiv(V, fPages.CurrentPPI, 96);
end;

function TGitPanel.MakeButton(const Caption, Hint: String; Handler: TNotifyEvent): TButton;
begin
  Result := TButton.Create(Self);
  Result.Parent := fButtons;
  Result.Caption := Caption;
  Result.Hint := Hint;
  Result.ShowHint := True;
  Result.Align := alClient;
  Result.AlignWithMargins := True;
  Result.Margins.SetBounds(1, 1, 1, 1);
  Result.OnClick := Handler;
end;

procedure TGitPanel.StartJob(Work, Done: TProc);
begin
  fBusy := True;
  Screen.Cursor := crAppStart;
  if Assigned(fJob) then begin
    fJob.WaitFor; // finished: its result has been handled
    FreeAndNil(fJob);
  end;
  fJob := TGitJob.Create(Work,
    procedure
    begin
      fBusy := False;
      Screen.Cursor := crDefault;
      Done();
      if fPendingRefresh then begin
        fPendingRefresh := False;
        Refresh;
      end else if Assigned(fDeferred) then begin
        var Handler := fDeferred;
        fDeferred := nil;
        Handler(nil);
      end;
    end);
end;

// While a job runs (e.g. the status refresh) a button's command waits for it instead of being lost
function TGitPanel.Defer(Handler: TNotifyEvent): boolean;
begin
  Result := fBusy;
  if Result then
    fDeferred := Handler;
end;

procedure TGitPanel.SetOutput(const Text: String);
begin
  fOutput.Lines.Text := AdjustLineBreaks(Text, tlbsCRLF);
end;

procedure TGitPanel.Refresh;
var
  Dir: String;
  St: TGitStatus;
begin
  if fBusy then begin
    fPendingRefresh := True;
    Exit;
  end;
  Dir := '';
  if Assigned(fDirFunc) then
    Dir := fDirFunc();
  if Dir = '' then begin
    fStatus := Default(TGitStatus);
    fStatus.Error := 'No folder: save the file, or open a project, inside a Git repository.';
    ShowStatus;
    Exit;
  end;
  St := Default(TGitStatus);
  StartJob(
    procedure
    var
      R: TGitRun;
    begin
      R := RunGit(Dir, 'rev-parse --show-toplevel');
      if not R.Ok then begin
        St.Error := R.Error;
        Exit;
      end;
      if R.ExitCode <> 0 then begin
        St.Error := 'Not in a Git repository: ' + Dir;
        Exit;
      end;
      St.Root := StringReplace(Trim(R.Output), '/', '\', [rfReplaceAll]);
      // no optional locks: a status in the background must not get in the way of the user's own git
      R := RunGit(St.Root, '--no-optional-locks status --porcelain=v2 --branch -z --untracked-files=all');
      if not R.Ok or (R.ExitCode <> 0) then begin
        St.Error := 'git status failed: ' + Trim(R.Error);
        Exit;
      end;
      ParseGitStatus(R.Output, St);
      // a merge that stopped on conflicts
      R := RunGit(St.Root, 'rev-parse --git-path MERGE_HEAD');
      if R.Ok and (R.ExitCode = 0) then begin
        var MergeHead := TPath.Combine(St.Root, StringReplace(Trim(R.Output), '/', '\', [rfReplaceAll]));
        St.Merging := FileExists(MergeHead);
        if St.Merging and FileExists(ChangeFilePath('MERGE_MSG', ExtractFilePath(MergeHead))) then
          try
            St.MergeMsg := TFile.ReadAllText(ChangeFilePath('MERGE_MSG', ExtractFilePath(MergeHead)), TEncoding.UTF8);
          except
            St.MergeMsg := '';
          end;
      end;
      St.Ok := True;
    end,
    procedure
    begin
      fStatus := St;
      ShowStatus;
    end);
end;

procedure TGitPanel.RefreshIfVisible;
begin
  if fPages.Visible and (fPages.ActivePage = fSheet) then
    Refresh;
end;

procedure TGitPanel.ShowStatus;
var
  I, NStaged, NChanged, NUntracked, NConflicts: integer;
  Item: TListItem;
  Branch: String;
begin
  fList.Items.BeginUpdate;
  try
    fList.Items.Clear;
    NStaged := 0;
    NChanged := 0;
    NUntracked := 0;
    for I := 0 to High(fStatus.Entries) do begin
      with fStatus.Entries[I] do begin
        if Untracked then
          Inc(NUntracked)
        else begin
          if Staged then
            Inc(NStaged);
          if Unstaged then
            Inc(NChanged);
        end;
        Item := fList.Items.Add;
        Item.Caption := StringReplace(XY, '.', '-', [rfReplaceAll]);
        if OrigPath <> '' then
          Item.SubItems.Add(Path + ' <- ' + OrigPath)
        else
          Item.SubItems.Add(Path);
        Item.Data := Pointer(I);
      end;
    end;
  finally
    fList.Items.EndUpdate;
  end;
  if not fStatus.Ok then begin
    fSummary.Caption := fStatus.Error;
    fSummary.Hint := '';
  end else begin
    Branch := fStatus.Head;
    if fStatus.Initial then
      Branch := Branch + ' (no commits yet)';
    if fStatus.Upstream <> '' then
      Branch := Branch + Format(' (ahead %d, behind %d of %s)', [fStatus.Ahead, fStatus.Behind, fStatus.Upstream]);
    fSummary.Caption := 'Branch: ' + Branch + #13#10 +
      Format('%d staged, %d changed, %d untracked', [NStaged, NChanged, NUntracked]);
    if fStatus.Merging then begin
      NConflicts := 0;
      for I := 0 to High(fStatus.Entries) do
        if fStatus.Entries[I].Conflicted then
          Inc(NConflicts);
      if NConflicts > 0 then
        fSummary.Caption := fSummary.Caption + #13#10 + Format('Merging: %d conflicted (U). Edit, Stage, then ' +
          'Commit; or Merge... to abort.', [NConflicts])
      else
        fSummary.Caption := fSummary.Caption + #13#10 + 'Merging: conflicts resolved. Commit to finish.';
      // the message git prepared, without its comment lines
      if (Trim(fMessage.Text) = '') and (fStatus.MergeMsg <> '') then begin
        var Lines := TStringList.Create;
        try
          for var L in AdjustLineBreaks(fStatus.MergeMsg, tlbsLF).Split([#10]) do
            if not StartsStr('#', L) then
              Lines.Add(L);
          fMessage.Text := TrimRight(Lines.Text);
        finally
          Lines.Free;
        end;
      end;
    end;
    fSummary.Hint := 'Repository: ' + fStatus.Root;
  end;
end;

function TGitPanel.Selected: TArray<TGitEntry>;
var
  I: integer;
begin
  Result := nil;
  for I := 0 to fList.Items.Count - 1 do
    if fList.Items[I].Selected and (NativeInt(fList.Items[I].Data) <= High(fStatus.Entries)) then
      Result := Result + [fStatus.Entries[NativeInt(fList.Items[I].Data)]];
end;

// Runs "git <Args> --pathspec-from-file" for the entries (a file list, so any number of paths fits)
procedure TGitPanel.RunOnPaths(const Args, What: String; const Entries: TArray<TGitEntry>);
var
  Root, ListFile, Msg: String;
  Data: TBytes;
  I, Count: integer;
begin
  if Length(Entries) = 0 then begin
    SetOutput(What + ': select one or more files it applies to first.');
    Exit;
  end;
  if fBusy then
    Exit;
  Root := fStatus.Root;
  Count := Length(Entries);
  Data := nil;
  for I := 0 to High(Entries) do
    Data := Data + TEncoding.UTF8.GetBytes(Entries[I].Path) + [0];
  ListFile := TPath.Combine(TPath.GetTempPath, 'lapis-git-' + IntToStr(GetCurrentProcessId) + '-' +
    IntToStr(GetTickCount) + '.lst');
  TFile.WriteAllBytes(ListFile, Data);
  Msg := '';
  StartJob(
    procedure
    var
      R: TGitRun;
    begin
      try
        R := RunGit(Root, Args + ' --pathspec-from-file="' + ListFile + '" --pathspec-file-nul');
        if not R.Ok then
          Msg := What + ' failed: ' + R.Error
        else if R.ExitCode <> 0 then
          Msg := What + ' failed (git exit code ' + IntToStr(R.ExitCode) + '):'#10 + R.Error + R.Output
        else
          Msg := What + ': ' + IntToStr(Count) + ' file(s).'#10 + R.Output + R.Error;
      finally
        SysUtils.DeleteFile(ListFile);
      end;
    end,
    procedure
    begin
      SetOutput(Msg);
      Refresh;
    end);
end;

procedure TGitPanel.RefreshClick(Sender: TObject);
begin
  Refresh;
end;

procedure TGitPanel.StageClick(Sender: TObject);
var
  Sel, Use: TArray<TGitEntry>;
  E: TGitEntry;
  Marked: String;
begin
  if Defer(StageClick) then
    Exit;
  Sel := Selected;
  Use := nil;
  Marked := '';
  for E in Sel do
    if E.Unstaged then begin
      Use := Use + [E];
      // staging a conflicted file marks it resolved: not while it still has conflict markers
      if E.Conflicted then
        try
          if HasConflictMarkers(TFile.ReadAllText(TPath.Combine(fStatus.Root, StringReplace(E.Path, '/', '\',
            [rfReplaceAll])))) then
            Marked := Marked + #13#10 + E.Path;
        except
          // deleted on one side: nothing to read
        end;
    end;
  if (Marked <> '') and (MessageDlg('These files still have conflict markers (<<<<<<<, =======, >>>>>>>):' + Marked +
    #13#10#13#10'Stage them anyway (as resolved)?', mtWarning, [mbYes, mbNo], 0, mbNo) <> mrYes) then begin
    SetOutput('Stage: cancelled. Edit the conflicts first.');
    Exit;
  end;
  RunOnPaths('add', 'Stage', Use);
end;

procedure TGitPanel.UnstageClick(Sender: TObject);
var
  Sel, Use: TArray<TGitEntry>;
  E: TGitEntry;
begin
  if Defer(UnstageClick) then
    Exit;
  Sel := Selected;
  Use := nil;
  for E in Sel do
    if E.Staged then
      Use := Use + [E];
  // before the first commit there is no HEAD to restore from: take the files out of the index
  if fStatus.Initial then
    RunOnPaths('rm --cached -q', 'Unstage', Use)
  else
    RunOnPaths('restore --staged', 'Unstage', Use);
end;

procedure TGitPanel.DiscardClick(Sender: TObject);
var
  Sel, Use: TArray<TGitEntry>;
  E: TGitEntry;
  Names, Extra: String;
  I: integer;
begin
  if Defer(DiscardClick) then
    Exit;
  Sel := Selected;
  Use := nil;
  Extra := '';
  for E in Sel do
    if E.Untracked then
      Extra := #13#10#13#10'Untracked files are not deleted.'
    else if E.Unstaged then
      Use := Use + [E];
  if Length(Use) = 0 then begin
    SetOutput('Discard: select files with working-tree changes first (untracked files are never deleted).');
    Exit;
  end;
  Names := '';
  for I := 0 to Min(High(Use), 9) do
    Names := Names + #13#10 + Use[I].Path;
  if Length(Use) > 10 then
    Names := Names + #13#10 + Format('... and %d more', [Length(Use) - 10]);
  if MessageDlg(Format('Discard the working-tree changes to %d file(s)?%s'#13#10#13#10 +
    'This cannot be undone. Staged changes are kept.%s', [Length(Use), Names, Extra]), mtWarning, [mbYes, mbNo],
    0, mbNo) <> mrYes then begin
    SetOutput('Discard: cancelled, nothing changed.');
    Exit;
  end;
  RunOnPaths('restore', 'Discard', Use);
end;

procedure TGitPanel.DiffClick(Sender: TObject);
var
  Sel: TArray<TGitEntry>;
  E: TGitEntry;
  Root, Text: String;
begin
  Sel := Selected;
  if Length(Sel) = 0 then begin
    SetOutput('Diff: select a file first.');
    Exit;
  end;
  if Defer(DiffClick) then
    Exit;
  E := Sel[0];
  Root := fStatus.Root;
  if E.Untracked then begin
    SetOutput('Untracked file: ' + E.Path + #10'Stage it to include it in the next commit.');
    Exit;
  end;
  Text := '';
  StartJob(
    procedure
    var
      R: TGitRun;
    begin
      if E.Staged then begin
        R := RunGit(Root, 'diff --cached --no-ext-diff -- "' + E.Path + '"');
        Text := Text + '=== Staged ===' + #10 + R.Output + R.Error;
      end;
      if E.Unstaged then begin
        R := RunGit(Root, 'diff --no-ext-diff -- "' + E.Path + '"');
        Text := Text + '=== Not staged ===' + #10 + R.Output + R.Error;
      end;
    end,
    procedure
    begin
      if Trim(StringReplace(StringReplace(Text, '=== Staged ===', '', []), '=== Not staged ===', '', [])) = '' then
        SetOutput('Diff: no changes in ' + E.Path + '.')
      else begin
        SetOutput('Diff of ' + E.Path + ': shown in the Diff window.');
        ShowGitDiff(E.Path, Text);
      end;
    end);
end;

procedure TGitPanel.CommitClick(Sender: TObject);
var
  Msg, Root, MsgFile, Text: String;
  E: TGitEntry;
  AnyStaged: boolean;
  Ok: boolean;
begin
  if Defer(CommitClick) or not fStatus.Ok then
    Exit;
  Msg := Trim(fMessage.Text);
  if Msg = '' then begin
    SetOutput('Commit: write a commit message first.');
    Exit;
  end;
  AnyStaged := False;
  for E in fStatus.Entries do
    AnyStaged := AnyStaged or E.Staged;
  if not AnyStaged then begin
    SetOutput('Commit: nothing is staged. Stage the files to commit first.');
    Exit;
  end;
  Root := fStatus.Root;
  MsgFile := TPath.Combine(TPath.GetTempPath, 'lapis-git-msg-' + IntToStr(GetCurrentProcessId) + '-' +
    IntToStr(GetTickCount) + '.txt');
  TFile.WriteAllText(MsgFile, AdjustLineBreaks(Msg, tlbsLF) + #10, TUTF8Encoding.Create(False));
  Text := '';
  Ok := False;
  StartJob(
    procedure
    var
      R: TGitRun;
    begin
      try
        // hooks may run here; give them time, but never wait forever
        R := RunGit(Root, 'commit --cleanup=strip -F "' + MsgFile + '"', 120000);
        Ok := R.Ok and (R.ExitCode = 0);
        if Ok then
          Text := R.Output + R.Error
        else if R.Ok then
          Text := 'Commit failed (git exit code ' + IntToStr(R.ExitCode) + '):'#10 + R.Error + R.Output
        else
          Text := 'Commit failed: ' + R.Error;
      finally
        SysUtils.DeleteFile(MsgFile);
      end;
    end,
    procedure
    begin
      SetOutput(Text);
      if Ok then
        fMessage.Clear;
      Refresh;
    end);
end;

{$ENDIF}
{ TGitBranchForm }

procedure TGitBranchForm.ListDblClick(Sender: TObject);
begin
  if TListBox(Sender).ItemIndex >= 0 then
    ModalResult := mrOk;
end;

// The local branches in a list; Switch (mrOk) or Delete (mrAbort) the selected one, or New (mrRetry).
// Name is the selected branch.
function ChooseBranch({$IFNDEF FPC}Owner: TGitPanel;{$ENDIF} const Branches: TArray<String>; const Current: String;
  out Name: String): TModalResult;
var
  Form: TGitBranchForm;
  List: TGitBranchList;
  Lbl: TLabel;
  Bar: TPanel;
  I: integer;

  function Scale(V: integer): integer;
  begin
    {$IFDEF FPC}Result := MulDiv(V, Screen.PixelsPerInch, 96);
    {$ELSE}Result := Owner.S(V);{$ENDIF}
  end;

  function AddButton(const Caption: String; MR: TModalResult; Left: integer): TButton;
  begin
    Result := TButton.Create(Form);
    Result.Parent := Bar;
    Result.Caption := Caption;
    Result.ModalResult := MR;
    Result.SetBounds(Left, Scale(8), Scale(72), Scale(25));
  end;

begin
  Name := '';
  Form := TGitBranchForm.CreateNew(nil);
  try
    Form.Caption := 'Branches';
    Form.BorderStyle := bsDialog;
    Form.Position := poMainFormCenter;
    Form.ClientWidth := Scale(320);
    Form.ClientHeight := Scale(300);
    Form.Font.Assign(Application.MainForm.Font);
    Form.ShowHint := True;

    Lbl := TLabel.Create(Form);
    Lbl.Parent := Form;
    Lbl.Align := alTop;
    {$IFDEF FPC}
    Lbl.AutoSize := False;
    Lbl.Height := Scale(50);
    Lbl.BorderSpacing.Around := Scale(6);
    {$ELSE}Lbl.AlignWithMargins := True;{$ENDIF}
    Lbl.Caption := 'Local branches (* = current). Switching keeps your changes; git refuses ' +
      'if a change would be overwritten.';
    Lbl.WordWrap := True;

    Bar := TPanel.Create(Form);
    Bar.Parent := Form;
    Bar.Align := alBottom;
    Bar.Height := Scale(41);
    Bar.BevelOuter := bvNone;
    AddButton('Switch', mrOk, Scale(8)).Default := True;
    AddButton('New...', mrRetry, Scale(84)).Hint := 'git switch -c: a new branch at the current commit';
    AddButton('Delete...', mrAbort, Scale(160));
    AddButton('Cancel', mrCancel, Scale(236)).Cancel := True;

    List := TGitBranchList.Create(Form);
    List.Parent := Form;
    List.Align := alClient;
    {$IFDEF FPC}List.BorderSpacing.Around := Scale(6);
    {$ELSE}List.AlignWithMargins := True;{$ENDIF}
    for I := 0 to High(Branches) do
      if Branches[I] = Current then
        List.Items.Add('* ' + Branches[I])
      else
        List.Items.Add('  ' + Branches[I]);
    for I := 0 to High(Branches) do
      if Branches[I] = Current then
        List.ItemIndex := I;
    List.OnDblClick := Form.ListDblClick;

    Result := Form.ShowModal;
    if List.ItemIndex >= 0 then
      Name := Branches[List.ItemIndex]
    else if Result <> mrRetry then
      Result := mrCancel;
  finally
    Form.Free;
  end;
end;
{$IFNDEF FPC}

// Runs one git command that changes the branch or the repository, shows its output, refreshes
procedure TGitPanel.RunBranchCommand(const Args, What: String);
var
  Root, Msg: String;
begin
  Root := fStatus.Root;
  Msg := '';
  StartJob(
    procedure
    var
      R: TGitRun;
    begin
      R := RunGit(Root, Args, 60000);
      if not R.Ok then
        Msg := What + ' failed: ' + R.Error
      else if R.ExitCode <> 0 then
        Msg := What + ' failed (git exit code ' + IntToStr(R.ExitCode) + '):'#10 + R.Error + R.Output
      else
        Msg := What + ': done.'#10 + R.Output + R.Error;
    end,
    procedure
    begin
      SetOutput(Msg);
      Refresh;
    end);
end;

procedure TGitPanel.HistoryClick(Sender: TObject);
var
  Sel: TArray<TGitEntry>;
  Root, Args, Title, Text: String;
begin
  if Defer(HistoryClick) then
    Exit;
  if not fStatus.Ok then begin
    SetOutput('History: ' + fStatus.Error);
    Exit;
  end;
  if fStatus.Initial then begin
    SetOutput('History: no commits yet.');
    Exit;
  end;
  Root := fStatus.Root;
  Args := 'log --max-count=200 --date=short --format="%h %ad %an: %s"';
  Title := 'History of ' + fStatus.Head + ' (newest first, at most 200 commits)';
  Sel := Selected;
  if (Length(Sel) = 1) and not Sel[0].Untracked then begin
    Args := Args + ' --follow -- "' + Sel[0].Path + '"';
    Title := 'History of ' + Sel[0].Path + ' (newest first, at most 200 commits)';
  end;
  Text := '';
  StartJob(
    procedure
    var
      R: TGitRun;
    begin
      R := RunGit(Root, Args);
      if R.Ok and (R.ExitCode = 0) then
        Text := Title + #10 + R.Output
      else
        Text := 'History failed: ' + R.Error + R.Output;
    end,
    procedure
    begin
      SetOutput(Text);
    end);
end;

procedure TGitPanel.BranchesClick(Sender: TObject);
var
  Root, Current, Text: String;
  Branches: TArray<String>;
begin
  if Defer(BranchesClick) then
    Exit;
  if not fStatus.Ok then begin
    SetOutput('Branches: ' + fStatus.Error);
    Exit;
  end;
  Root := fStatus.Root;
  Current := fStatus.Head;
  Branches := nil;
  Text := '';
  StartJob(
    procedure
    var
      R: TGitRun;
      L: String;
    begin
      R := RunGit(Root, 'for-each-ref --format=%(refname:short) refs/heads');
      if not R.Ok or (R.ExitCode <> 0) then begin
        Text := 'Branches failed: ' + R.Error + R.Output;
        Exit;
      end;
      for L in AdjustLineBreaks(R.Output, tlbsLF).Split([#10]) do
        if Trim(L) <> '' then
          Branches := Branches + [Trim(L)];
    end,
    procedure
    var
      Name: String;
      Choice: TModalResult;
    begin
      if Text <> '' then begin
        SetOutput(Text);
        Exit;
      end;
      if Length(Branches) = 0 then begin
        SetOutput('Branches: none yet (make the first commit).');
        Exit;
      end;
      Choice := ChooseBranch(Self, Branches, Current, Name);
      if Choice = mrRetry then
        NewBranchClick(nil)
      else if Choice = mrOk then begin
        if Name = Current then
          SetOutput('Switch: ' + Name + ' is already the current branch.')
        else
          RunBranchCommand('switch "' + Name + '"', 'Switch to ' + Name);
      end else if Choice = mrAbort then begin
        if Name = Current then
          SetOutput('Delete: ' + Name + ' is the current branch; switch to another branch first.')
        else if MessageDlg(Format('Delete the branch %s?'#13#10#13#10 +
          'Only a branch whose commits are all merged into the current branch is deleted ' +
          '(git branch -d); git refuses otherwise and nothing is lost.', [Name]), mtConfirmation,
          [mbYes, mbNo], 0, mbNo) = mrYes then
          RunBranchCommand('branch -d "' + Name + '"', 'Delete branch ' + Name)
        else
          SetOutput('Delete: cancelled, nothing changed.');
      end;
    end);
end;

procedure TGitPanel.NewBranchClick(Sender: TObject);
var
  Name, Root, Msg: String;
begin
  if Defer(NewBranchClick) then
    Exit;
  if not fStatus.Ok then begin
    SetOutput('New branch: ' + fStatus.Error);
    Exit;
  end;
  Name := '';
  if not InputQuery('New branch', 'Name of the new branch. It starts at the current commit and ' +
    'becomes the current branch; your changes stay as they are.', Name) then
    Exit;
  Name := Trim(Name);
  if (Name = '') or (Pos('"', Name) > 0) or (Pos(' ', Name) > 0) then begin
    SetOutput('New branch: "' + Name + '" is not a valid branch name.');
    Exit;
  end;
  Root := fStatus.Root;
  Msg := '';
  StartJob(
    procedure
    var
      R: TGitRun;
    begin
      R := RunGit(Root, 'check-ref-format --branch "' + Name + '"');
      if not R.Ok or (R.ExitCode <> 0) then begin
        Msg := 'New branch: "' + Name + '" is not a valid branch name.'#10 + R.Error;
        Exit;
      end;
      R := RunGit(Root, 'switch -c "' + Name + '"', 60000);
      if not R.Ok then
        Msg := 'New branch failed: ' + R.Error
      else if R.ExitCode <> 0 then
        Msg := 'New branch failed (git exit code ' + IntToStr(R.ExitCode) + '):'#10 + R.Error + R.Output
      else
        Msg := 'New branch ' + Name + ': created and current.'#10 + R.Output + R.Error;
    end,
    procedure
    begin
      SetOutput(Msg);
      Refresh;
    end);
end;

procedure TGitPanel.RemoteClick(Sender: TObject);
var
  F: TGitRemoteForm;
begin
  if Defer(RemoteClick) then
    Exit;
  if not fStatus.Ok then begin
    SetOutput('Remote: ' + fStatus.Error);
    Exit;
  end;
  F := TGitRemoteForm.CreateFor(nil, fStatus.Root, fStatus.Head, fStatus.Upstream);
  try
    F.ShowModal;
  finally
    F.Free;
  end;
  Refresh;
end;

procedure TGitPanel.StashClick(Sender: TObject);
var
  F: TGitStashForm;
begin
  if Defer(StashClick) then
    Exit;
  if not fStatus.Ok then begin
    SetOutput('Stash: ' + fStatus.Error);
    Exit;
  end;
  if fStatus.Initial then begin
    SetOutput('Stash: make the first commit first.');
    Exit;
  end;
  F := TGitStashForm.CreateFor(nil, fStatus.Root);
  try
    F.ShowModal;
  finally
    F.Free;
  end;
  Refresh;
end;

// A list of names with OK and Cancel; '' when cancelled
{$ENDIF}
function PickName({$IFNDEF FPC}Owner: TGitPanel;{$ENDIF} const Title, Prompt: String; const Names: TArray<String>): String;
var
  Form: TGitBranchForm;
  List: TGitBranchList;
  Lbl: TLabel;
  Bar: TPanel;
  Btn: TButton;
  N: String;
  function Scale(V: integer): integer;
  begin
    {$IFDEF FPC}Result := MulDiv(V, Screen.PixelsPerInch, 96);
    {$ELSE}Result := Owner.S(V);{$ENDIF}
  end;
begin
  Result := '';
  Form := TGitBranchForm.CreateNew(nil);
  try
    Form.Caption := Title;
    Form.BorderStyle := bsDialog;
    Form.Position := poMainFormCenter;
    Form.ClientWidth := Scale(360);
    Form.ClientHeight := Scale(320);
    Form.Font.Assign(Application.MainForm.Font);
    Lbl := TLabel.Create(Form);
    Lbl.Parent := Form;
    Lbl.Align := alTop;
    {$IFDEF FPC}
    Lbl.AutoSize := False;
    Lbl.Height := Scale(50);
    Lbl.BorderSpacing.Around := Scale(6);
    {$ELSE}Lbl.AlignWithMargins := True;{$ENDIF}
    Lbl.WordWrap := True;
    Lbl.Caption := Prompt;
    Bar := TPanel.Create(Form);
    Bar.Parent := Form;
    Bar.Align := alBottom;
    Bar.Height := Scale(41);
    Bar.BevelOuter := bvNone;
    Btn := TButton.Create(Form);
    Btn.Parent := Bar;
    Btn.Caption := 'OK';
    Btn.ModalResult := mrOk;
    Btn.Default := True;
    Btn.SetBounds(Scale(196), Scale(8), Scale(76), Scale(25));
    Btn := TButton.Create(Form);
    Btn.Parent := Bar;
    Btn.Caption := 'Cancel';
    Btn.ModalResult := mrCancel;
    Btn.Cancel := True;
    Btn.SetBounds(Scale(278), Scale(8), Scale(76), Scale(25));
    List := TGitBranchList.Create(Form);
    List.Parent := Form;
    List.Align := alClient;
    {$IFDEF FPC}List.BorderSpacing.Around := Scale(6);
    {$ELSE}List.AlignWithMargins := True;{$ENDIF}
    for N in Names do
      List.Items.Add(N);
    if List.Items.Count > 0 then
      List.ItemIndex := 0;
    List.OnDblClick := Form.ListDblClick;
    if (Form.ShowModal = mrOk) and (List.ItemIndex >= 0) then
      Result := Names[List.ItemIndex];
  finally
    Form.Free;
  end;
end;
{$IFNDEF FPC}

procedure TGitPanel.MergeClick(Sender: TObject);
var
  Root, Current, Text: String;
  Branches: TArray<String>;
  E: TGitEntry;
  Dirty: integer;
begin
  if Defer(MergeClick) then
    Exit;
  if not fStatus.Ok then begin
    SetOutput('Merge: ' + fStatus.Error);
    Exit;
  end;
  Root := fStatus.Root;
  if fStatus.Merging then begin
    if MessageDlg('A merge is in progress. Abort it?'#13#10#13#10'git merge --abort puts the branch back as it ' +
      'was before the merge. Changes made while resolving the conflicts are lost.', mtWarning, [mbYes, mbNo], 0,
      mbNo) = mrYes then
      RunBranchCommand('merge --abort', 'Abort merge')
    else
      SetOutput('Merge: the merge goes on. Resolve the conflicts, Stage the files, then Commit.');
    Exit;
  end;
  if fStatus.Initial then begin
    SetOutput('Merge: make the first commit first.');
    Exit;
  end;
  // a merge on top of uncommitted changes could mix them with the merge: not here
  Dirty := 0;
  for E in fStatus.Entries do
    if not E.Untracked then
      Inc(Dirty);
  if Dirty > 0 then begin
    SetOutput(Format('Merge: %d file(s) have uncommitted changes. Commit them, or put them aside with ' +
      'Stash..., then merge.', [Dirty]));
    Exit;
  end;
  Current := fStatus.Head;
  Branches := nil;
  Text := '';
  StartJob(
    procedure
    var
      R: TGitRun;
      L: String;
    begin
      // full names and symbolic targets: origin/HEAD (a symbolic ref) is left out
      R := RunGit(Root, 'for-each-ref "--format=%(refname)%09%(symref)" refs/heads refs/remotes');
      if not R.Ok or (R.ExitCode <> 0) then begin
        Text := 'Merge failed: ' + R.Error + R.Output;
        Exit;
      end;
      for L in AdjustLineBreaks(R.Output, tlbsLF).Split([#10]) do begin
        var F := L.Split([#9]);
        if (Length(F) < 2) or (F[1] <> '') then
          Continue;
        var N := F[0];
        if StartsStr('refs/heads/', N) then
          N := Copy(N, 12, MaxInt)
        else if StartsStr('refs/remotes/', N) then
          N := Copy(N, 14, MaxInt);
        if (N <> '') and (N <> Current) then
          Branches := Branches + [N];
      end;
    end,
    procedure
    var
      Name, Msg: String;
    begin
      if Text <> '' then begin
        SetOutput(Text);
        Exit;
      end;
      if Length(Branches) = 0 then begin
        SetOutput('Merge: there is no other branch to merge.');
        Exit;
      end;
      Name := PickName(Self, 'Merge', 'Merge which branch into ' + Current + '? (local branches, then remote ' +
        'ones: Fetch first to see their newest commits)', Branches);
      if Name = '' then
        Exit;
      Msg := '';
      StartJob(
        procedure
        var
          R: TGitRun;
        begin
          R := RunGit(Root, 'merge --no-edit "' + Name + '"', 120000);
          if not R.Ok then
            Msg := 'Merge failed: ' + R.Error
          else if R.ExitCode = 0 then
            Msg := 'Merge ' + Name + ' into ' + Current + ': done.'#10 + R.Output + R.Error
          else if ContainsText(R.Output, 'CONFLICT') then
            Msg := 'Merge ' + Name + ': stopped on conflicts. Edit the files marked U (look for <<<<<<<), Stage ' +
              'them, then Commit. Merge... aborts the merge.'#10#10 + R.Output + R.Error
          else
            Msg := 'Merge failed (git exit code ' + IntToStr(R.ExitCode) + '); nothing was changed:'#10 + R.Error +
              R.Output;
        end,
        procedure
        begin
          SetOutput(Msg);
          Refresh;
        end);
    end);
end;

procedure TGitPanel.ListDblClick(Sender: TObject);
var
  Sel: TArray<TGitEntry>;
  FileName: String;
begin
  Sel := Selected;
  if (Length(Sel) = 0) or not fStatus.Ok then
    Exit;
  FileName := TPath.Combine(fStatus.Root, StringReplace(Sel[0].Path, '/', '\', [rfReplaceAll]));
  if FileExists(FileName) then
    MainForm.OpenFile(FileName);
end;
{$ENDIF}

end.
