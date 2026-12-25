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

// Lapis++ Git windows of the Git tab: the diff view (coloured, with old and new line numbers),
// Remote (fetch, pull, push; add and remove remotes) and Stash (save, apply, pop, drop).
// Nothing here forces anything: pull only fast-forwards, push never forces, and every command
// that drops something asks first. git's own refusals (a change that would be overwritten) are
// shown as git words them. Network commands run in the background and can be stopped.
unit GitDialogs;
{$IFDEF FPC}{$mode delphi}{$H+}{$ENDIF}

interface

uses
  Windows, Messages, SysUtils, Classes, Controls, StdCtrls, ExtCtrls, ComCtrls, Forms, Graphics, Dialogs,
  ProcessRun;

type
  // Own classes so that the windows are told apart by class name (tests read them)
  TGitDiffList = class(TListBox);
  TGitRemoteList = class(TListView);
  TGitStashList = class(TListView);
  TGitDialogLog = class(TMemo);
  TGitDialogStatus = class(TStaticText);

  TDiffLine = record
    Text: String;
    Kind: char; // '+' added, '-' removed, '@' hunk, 'h' file header, 's' section, ' ' context
    OldNo, NewNo: integer; // 0: none
  end;

  TGitDiffForm = class(TForm)
  private
    fList: TGitDiffList;
    fLines: TArray<TDiffLine>;
    fGutter: integer;
    procedure DrawItem(Control: TWinControl; Index: Integer; Rect: TRect; State: TOwnerDrawState);
    procedure ListKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
  public
    constructor CreateDiff(AOwner: TComponent);
    procedure ShowText(const Title, Text: String);
  end;

  // A proposed upstream is local to the running push -u until Git confirms it.
  TGitTracking = record
    Upstream, Pending: String;
    procedure Finish(ExitCode: DWORD; Cancelled: Boolean);
  end;

  TGitRemoteForm = class(TForm)
  private
    fRoot, fBranch: String;
    fTracking: TGitTracking;
    fTrackingLabel: TLabel;
    fRemotes: TGitRemoteList;
    fLog: TGitDialogLog;
    fStatus: TGitDialogStatus;
    fFetch, fPull, fPush, fAdd, fRemove, fStop, fClose: TButton;
    fRun: TProcessRun;
    fChanged: boolean;
    {$IFDEF FPC}
    fWhat: String;
    fCloseAfter: Boolean;
    procedure NetworkLine(const Line: String);
    procedure NetworkDone(ExitCode: DWORD; Cancelled: Boolean);
    {$ENDIF}
    function S(V: integer): integer;
    procedure LoadRemotes;
    procedure UpdateButtons;
    procedure RunNetwork(const Args, What: String; const PublishAs: String = '');
    procedure FetchClick(Sender: TObject);
    procedure PullClick(Sender: TObject);
    procedure PushClick(Sender: TObject);
    procedure AddClick(Sender: TObject);
    procedure RemoveClick(Sender: TObject);
    procedure StopClick(Sender: TObject);
    procedure CloseQuery_(Sender: TObject; var CanClose: Boolean);
    procedure Log(const Text: String);
  public
    constructor CreateFor(AOwner: TComponent; const Root, Branch, Upstream: String);
    destructor Destroy; override;
    property RepoChanged: boolean read fChanged;
  end;

  TGitStashForm = class(TForm)
  private
    fRoot: String;
    fList: TGitStashList;
    fLog: TGitDialogLog;
    fUntracked: TCheckBox;
    fApply, fPop, fDrop: TButton;
    fChanged: boolean;
    function S(V: integer): integer;
    procedure LoadStashes;
    function SelectedRef: String;
    procedure RunLocal(const Args, What: String);
    procedure SaveClick(Sender: TObject);
    procedure ApplyClick(Sender: TObject);
    procedure PopClick(Sender: TObject);
    procedure DropClick(Sender: TObject);
    procedure SelectionChange(Sender: TObject; Item: TListItem; Selected: Boolean);
  public
    constructor CreateFor(AOwner: TComponent; const Root: String);
    property RepoChanged: boolean read fChanged;
  end;

// Shows Text (git diff output, with "=== ... ===" section lines) in the diff window (one, reused)
procedure ShowGitDiff(const Title, Text: String);
// Parses unified diff text into lines with kinds and line numbers
function ParseDiffLines(const Text: String): TArray<TDiffLine>;
// True if Text has a line that starts with a conflict marker (<<<<<<< , ======= alone, >>>>>>> )
function HasConflictMarkers(const Text: String): boolean;

implementation

uses
  StrUtils, Math, Clipbrd, {$IFDEF FPC}LCLType,{$ELSE}System.UITypes, Vcl.Themes,{$ENDIF} GitPanel;

var
  DiffForm: TGitDiffForm = nil;
  ActiveRemoteForm: TGitRemoteForm = nil;

function Scale(V: integer): integer;
begin
  if Assigned(Application.MainForm) then
    Result := MulDiv(V, Application.MainForm.{$IFDEF FPC}PixelsPerInch{$ELSE}CurrentPPI{$ENDIF}, 96)
  else
    Result := MulDiv(V, Screen.PixelsPerInch, 96);
end;

function GitColor(Value: TColor): TColor;
begin
  {$IFDEF FPC}Result := ColorToRGB(Value);
  {$ELSE}Result := StyleServices.GetSystemColor(Value);{$ENDIF}
end;

function IsDark: boolean;
var
  C: TColor;
begin
  C := ColorToRGB(GitColor(clWindow));
  Result := (GetRValue(C) * 299 + GetGValue(C) * 587 + GetBValue(C) * 114) div 1000 < 128;
end;

function HasConflictMarkers(const Text: String): boolean;
var
  L: String;
begin
  for L in AdjustLineBreaks(Text, tlbsLF).Split([#10]) do
    if StartsStr('<<<<<<< ', L) or StartsStr('>>>>>>> ', L) or (TrimRight(L) = '=======') then
      Exit(True);
  Result := False;
end;

function ParseDiffLines(const Text: String): TArray<TDiffLine>;
var
  L: String;
  D: TDiffLine;
  OldNo, NewNo: integer;
  InHunk: boolean;
  Cols: integer; // marker columns: 1, or one per parent in a combined diff (diff --cc)
  P, Count: integer;
  Parts, Lines: TArray<String>;
  Prefix: String;

  function StartOf(const Range: String): integer;
  var
    C: integer;
  begin
    // "-12,5" / "+12" -> 12
    C := Pos(',', Range);
    if C = 0 then
      C := Length(Range) + 1;
    Result := StrToIntDef(Copy(Range, 2, C - 2), 0);
  end;

begin
  Result := nil;
  Lines := AdjustLineBreaks(Text, tlbsLF).Split([#10]);
  SetLength(Result, Length(Lines));
  Count := 0;
  OldNo := 0;
  NewNo := 0;
  InHunk := False;
  Cols := 1;
  for L in Lines do begin
    D.Text := L;
    D.OldNo := 0;
    D.NewNo := 0;
    if StartsStr('=== ', L) then begin
      D.Kind := 's';
      InHunk := False;
    end else if StartsStr('@@', L) then begin
      // @@ -a,b +c,d @@, or @@@ -a,b -c,d +e,f @@@ (combined: one marker column per parent)
      D.Kind := '@';
      InHunk := True;
      P := 1;
      while (P <= Length(L)) and (L[P] = '@') do
        Inc(P);
      Cols := Max(1, P - 2);
      Parts := Trim(Copy(L, P, MaxInt)).Split([' ']);
      OldNo := 0;
      NewNo := 0;
      for Prefix in Parts do
        // The function heading after the closing @@ may itself contain + or - numbers.
        if StartsStr('@@', Prefix) then Break
        else if StartsStr('-', Prefix) and (OldNo = 0) then
          OldNo := StartOf(Prefix)
        else if StartsStr('+', Prefix) then
          NewNo := StartOf(Prefix);
      if Cols > 1 then
        OldNo := 0; // several old sides: only the new numbers are shown
    end else if not InHunk or StartsStr('diff --', L) then begin
      D.Kind := 'h';
      InHunk := False;
    end else if StartsStr('\', L) then
      D.Kind := 'h' // "\ No newline at end of file"
    else begin
      Prefix := Copy(L, 1, Cols);
      if Pos('-', Prefix) > 0 then begin
        D.Kind := '-'; // not in the result
        if OldNo > 0 then begin
          D.OldNo := OldNo;
          Inc(OldNo);
        end;
      end else if Pos('+', Prefix) > 0 then begin
        D.Kind := '+';
        D.NewNo := NewNo;
        Inc(NewNo);
      end else begin
        D.Kind := ' ';
        if OldNo > 0 then begin
          D.OldNo := OldNo;
          Inc(OldNo);
        end;
        D.NewNo := NewNo;
        Inc(NewNo);
      end;
    end;
    Result[Count] := D;
    Inc(Count);
  end;
  // no trailing empty line
  if (Length(Result) > 0) and (Result[High(Result)].Text = '') then
    SetLength(Result, Length(Result) - 1);
end;

procedure ShowGitDiff(const Title, Text: String);
begin
  if not Assigned(DiffForm) then
    DiffForm := TGitDiffForm.CreateDiff(Application);
  DiffForm.ShowText(Title, Text);
end;

{ TGitDiffForm }

constructor TGitDiffForm.CreateDiff(AOwner: TComponent);
begin
  inherited CreateNew(AOwner);
  Caption := 'Diff';
  BorderStyle := bsSizeable;
  Position := poMainFormCenter;
  Width := Scale(900);
  Height := Scale(620);
  fList := TGitDiffList.Create(Self);
  fList.Parent := Self;
  fList.Align := alClient;
  fList.Style := lbOwnerDrawFixed;
  fList.Font.Name := 'Consolas';
  fList.Font.Size := 10;
  fList.MultiSelect := True;
  fList.OnDrawItem := DrawItem;
  fList.OnKeyDown := ListKeyDown;
  fList.ShowHint := True;
  fList.Hint := 'Ctrl+C copies the selected lines';
end;

procedure TGitDiffForm.ShowText(const Title, Text: String);
var
  I, W: integer;
  Longest: String;
begin
  Caption := 'Diff - ' + Title;
  fLines := ParseDiffLines(Text);
  fList.Canvas.Font := fList.Font;
  fList.ItemHeight := fList.Canvas.TextHeight('Xy') + Scale(2);
  fGutter := fList.Canvas.TextWidth('00000 00000 ');
  Longest := '';
  fList.Items.BeginUpdate;
  try
    fList.Items.Clear;
    for I := 0 to High(fLines) do begin
      fList.Items.Add(fLines[I].Text);
      if Length(fLines[I].Text) > Length(Longest) then
        Longest := fLines[I].Text;
    end;
  finally
    fList.Items.EndUpdate;
  end;
  W := fGutter + fList.Canvas.TextWidth(StringReplace(Longest, #9, '    ', [rfReplaceAll])) + Scale(16);
  {$IFDEF FPC}fList.Perform(LB_SETHORIZONTALEXTENT, W, 0);
  {$ELSE}fList.ScrollWidth := W;{$ENDIF}
  if not Visible then
    Show;
  BringToFront;
end;

procedure TGitDiffForm.DrawItem(Control: TWinControl; Index: Integer; Rect: TRect; State: TOwnerDrawState);
var
  C: TCanvas;
  D: TDiffLine;
  Bg, Fg: TColor;
  Dark: boolean;
  Nums: String;
begin
  C := fList.Canvas;
  if (Index < 0) or (Index > High(fLines)) then
    Exit;
  D := fLines[Index];
  Dark := IsDark;
  Bg := GitColor(clWindow);
  Fg := GitColor(clWindowText);
  C.Font.Style := [];
  case D.Kind of
    '+': if Dark then Bg := $00244A24 else Bg := $00DDFFDD;
    '-': if Dark then Bg := $0024245A else Bg := $00DDDDFF;
    '@': if Dark then Fg := $00F0C080 else Fg := $00A05000;
    'h': begin
        Fg := GitColor(clGrayText);
        C.Font.Style := [fsBold];
      end;
    's': C.Font.Style := [fsBold];
  end;
  if {$IFDEF FPC}LCLType.{$ENDIF}odSelected in State then begin
    Bg := GitColor(clHighlight);
    Fg := GitColor(clHighlightText);
  end;
  C.Brush.Color := Bg;
  C.FillRect(Rect);
  // gutter: old and new line numbers
  Nums := '';
  if CharInSet(D.Kind, ['+', '-', ' ']) then begin
    if D.OldNo > 0 then
      Nums := Format('%5d ', [D.OldNo])
    else
      Nums := '      ';
    if D.NewNo > 0 then
      Nums := Nums + Format('%5d', [D.NewNo])
    else
      Nums := Nums + '     ';
  end;
  C.Font.Color := GitColor(clGrayText);
  if {$IFDEF FPC}LCLType.{$ENDIF}odSelected in State then
    C.Font.Color := Fg;
  C.TextOut(Rect.Left + Scale(2), Rect.Top + Scale(1), Nums);
  C.Font.Color := Fg;
  C.TextOut(Rect.Left + fGutter, Rect.Top + Scale(1), StringReplace(D.Text, #9, '    ', [rfReplaceAll]));
end;

procedure TGitDiffForm.ListKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
var
  I: integer;
  T: TStringList;
begin
  if (Key = Ord('C')) and (ssCtrl in Shift) then begin
    T := TStringList.Create;
    try
      for I := 0 to fList.Items.Count - 1 do
        if fList.Selected[I] then
          T.Add(fList.Items[I]);
      Clipboard.AsText := T.Text;
    finally
      T.Free;
    end;
    Key := 0;
  end;
end;

{ common }

function MakeButton(Form: TForm; Parent: TWinControl; const Caption, Hint: String; X, Y, W: integer;
  Click: TNotifyEvent): TButton;
begin
  Result := TButton.Create(Form);
  Result.Parent := Parent;
  Result.Caption := Caption;
  Result.Hint := Hint;
  Result.ShowHint := Hint <> '';
  Result.SetBounds(X, Y, W, Scale(26));
  Result.OnClick := Click;
end;

function MakeLog(Form: TForm; Parent: TWinControl): TGitDialogLog;
begin
  Result := TGitDialogLog.Create(Form);
  Result.Parent := Parent;
  Result.Align := alClient;
  Result.ReadOnly := True;
  Result.ScrollBars := ssBoth;
  Result.WordWrap := False;
  Result.Font.Name := 'Consolas';
  Result.Font.Size := 9;
  {$IFDEF FPC}Result.BorderSpacing.Around := Scale(4);
  {$ELSE}Result.AlignWithMargins := True;{$ENDIF}
end;

function GitResultText(const R: TGitRun; const What: String): String;
begin
  if not R.Ok then
    Result := What + ' failed: ' + R.Error
  else if R.ExitCode <> 0 then
    Result := What + ' failed (git exit code ' + IntToStr(R.ExitCode) + '):'#10 + R.Error + R.Output
  else
    Result := What + ': done.'#10 + R.Output + R.Error;
end;

procedure TGitTracking.Finish(ExitCode: DWORD; Cancelled: Boolean);
begin
  if (Pending <> '') and (ExitCode = 0) and not Cancelled then
    Upstream := Pending;
  Pending := '';
end;

{ TGitRemoteForm }

constructor TGitRemoteForm.CreateFor(AOwner: TComponent; const Root, Branch, Upstream: String);
var
  Top, Bar: TPanel;
  Col: TListColumn;
  X: integer;
begin
  inherited CreateNew(AOwner);
  fRoot := Root;
  fBranch := Branch;
  fTracking.Upstream := Upstream;
  ActiveRemoteForm := Self;
  Caption := 'Remote - ' + Root;
  BorderStyle := bsSizeable;
  BorderIcons := [biSystemMenu, biMaximize];
  Position := poMainFormCenter;
  Width := S(760);
  Height := S(560);
  Constraints.MinWidth := S(600);
  Constraints.MinHeight := S(420);
  Font.Assign(Application.MainForm.Font);
  OnCloseQuery := CloseQuery_;

  Top := TPanel.Create(Self);
  Top.Parent := Self;
  Top.Align := alTop;
  Top.Height := S(210);
  Top.BevelOuter := bvNone;

  fTrackingLabel := TLabel.Create(Self);
  fTrackingLabel.Parent := Top;
  fTrackingLabel.SetBounds(S(10), S(8), S(700), S(36));
  fTrackingLabel.AutoSize := False;
  fTrackingLabel.WordWrap := True;
  fTrackingLabel.Anchors := [akLeft, akTop, akRight];
  fTrackingLabel.ShowAccelChar := False;

  fRemotes := TGitRemoteList.Create(Self);
  fRemotes.Parent := Top;
  fRemotes.SetBounds(S(10), S(46), S(600), S(118));
  fRemotes.Anchors := [akLeft, akTop, akRight];
  fRemotes.ViewStyle := vsReport;
  fRemotes.ReadOnly := True;
  fRemotes.RowSelect := True;
  fRemotes.HideSelection := False;
  Col := fRemotes.Columns.Add; Col.Caption := 'Remote'; Col.Width := S(110);
  Col := fRemotes.Columns.Add; Col.Caption := 'URL'; Col.Width := S(460);
  X := S(620);
  fAdd := MakeButton(Self, Top, 'Add...', 'git remote add: a name and a URL', X, S(46), S(120), AddClick);
  fRemove := MakeButton(Self, Top, 'Remove...', 'git remote remove: forgets the remote (asks first)', X, S(78), S(120),
    RemoveClick);
  fAdd.Anchors := [akTop, akRight];
  fRemove.Anchors := [akTop, akRight];

  fFetch := MakeButton(Self, Top, 'Fetch', 'git fetch: download new commits and branches from all remotes; ' +
    'changes nothing of yours', S(10), S(174), S(110), FetchClick);
  fPull := MakeButton(Self, Top, 'Pull', 'git pull --ff-only: bring this branch up to its remote branch ' +
    'when that needs no merge', S(126), S(174), S(110), PullClick);
  fPush := MakeButton(Self, Top, 'Push', 'git push: publish this branch''s commits (never forced)', S(242),
    S(174), S(110), PushClick);
  fStop := MakeButton(Self, Top, 'Stop', 'Stop the running command', S(358), S(174), S(110), StopClick);

  Bar := TPanel.Create(Self);
  Bar.Parent := Self;
  Bar.Align := alBottom;
  Bar.Height := S(42);
  Bar.BevelOuter := bvNone;
  fStatus := TGitDialogStatus.Create(Self);
  fStatus.Parent := Bar;
  fStatus.AutoSize := False;
  fStatus.ShowAccelChar := False;
  fStatus.SetBounds(S(10), S(12), S(560), S(20));
  fStatus.Anchors := [akLeft, akTop, akRight];
  fClose := MakeButton(Self, Bar, 'Close', '', Bar.ClientWidth - S(110), S(8), S(100), nil);
  fClose.Anchors := [akTop, akRight];
  fClose.ModalResult := mrOk;
  fClose.Cancel := True;

  fLog := MakeLog(Self, Self);
  LoadRemotes;
  UpdateButtons;
end;

destructor TGitRemoteForm.Destroy;
begin
  if ActiveRemoteForm = Self then
    ActiveRemoteForm := nil;
  if Assigned(fRun) then begin
    fRun.Cancel;
    {$IFDEF FPC}while Assigned(fRun) do CheckSynchronize(20);{$ENDIF}
  end;
  inherited;
end;

function TGitRemoteForm.S(V: integer): integer;
begin
  Result := Scale(V);
end;

procedure TGitRemoteForm.Log(const Text: String);
begin
  fLog.Lines.Add(AdjustLineBreaks(TrimRight(Text), tlbsCRLF));
end;

procedure TGitRemoteForm.LoadRemotes;
var
  R: TGitRun;
  L: String;
  F: TArray<String>;
  Seen: TStringList;
  Item: TListItem;
begin
  fRemotes.Items.BeginUpdate;
  Seen := TStringList.Create;
  try
    fRemotes.Items.Clear;
    R := RunGit(fRoot, 'remote -v');
    if R.Ok and (R.ExitCode = 0) then
      for L in AdjustLineBreaks(R.Output, tlbsLF).Split([#10]) do begin
        // "origin<TAB>https://... (fetch)"
        F := L.Split([#9]);
        if (Length(F) < 2) or (Seen.IndexOf(F[0]) >= 0) then
          Continue;
        Seen.Add(F[0]);
        Item := fRemotes.Items.Add;
        Item.Caption := F[0];
        Item.SubItems.Add(Trim(StringReplace(StringReplace(F[1], ' (fetch)', '', []), ' (push)', '', [])));
      end
    else
      Log(GitResultText(R, 'git remote'));
  finally
    Seen.Free;
    fRemotes.Items.EndUpdate;
  end;
  if (fRemotes.Items.Count > 0) and (fRemotes.ItemIndex < 0) then
    fRemotes.ItemIndex := 0;
end;

procedure TGitRemoteForm.UpdateButtons;
var
  Busy, Any: boolean;
begin
  Busy := Assigned(fRun);
  Any := fRemotes.Items.Count > 0;
  fFetch.Enabled := not Busy and Any;
  if fTracking.Upstream <> '' then
    fTrackingLabel.Caption := 'Branch ' + fBranch + ' tracks ' + fTracking.Upstream +
      '. Pull only fast-forwards. Push never forces.'
  else if (fBranch = '') or (fBranch = '(detached)') then
    fTrackingLabel.Caption := 'Switch to a branch to pull or push.'
  else
    fTrackingLabel.Caption := 'Branch ' + fBranch + ' has no upstream. Push offers to publish it.';
  fPull.Enabled := not Busy and (fTracking.Upstream <> '');
  fPush.Enabled := not Busy and Any and (fBranch <> '') and (fBranch <> '(detached)');
  fAdd.Enabled := not Busy;
  fRemove.Enabled := not Busy and Any;
  fStop.Enabled := Busy;
end;

procedure TGitRemoteForm.RunNetwork(const Args, What: String; const PublishAs: String);
var
  {$IFNDEF FPC}Me: TGitRemoteForm;{$ENDIF}
  Exe: String;
begin
  if Assigned(fRun) then
    Exit;
  Exe := GitExe;
  if Exe = '' then begin
    Log('git.exe was not found on PATH.');
    Exit;
  end;
  fTracking.Pending := PublishAs;
  {$IFDEF FPC}fWhat := What;{$ELSE}Me := Self;{$ENDIF}
  Log('> git ' + Args);
  fStatus.Caption := What + '...';
  // GIT_TERMINAL_PROMPT=0: there is no console to answer a prompt; git fails instead of waiting.
  // HTTPS sign-in still works through Git Credential Manager's own window.
  fRun := TProcessRun.Create('"' + Exe + '" -c core.quotepath=false -c color.ui=false ' + Args, fRoot, '',
    ['GIT_TERMINAL_PROMPT=0'],
    {$IFDEF FPC}NetworkLine, NetworkDone);
    {$ELSE}
    procedure(const Line: String)
    begin
      if ActiveRemoteForm = Me then
        Me.fLog.Lines.Add(Line);
    end,
    procedure(ExitCode: DWORD; Cancelled: Boolean)
    begin
      if ActiveRemoteForm <> Me then
        Exit;
      Me.fRun := nil;
      Me.fTracking.Finish(ExitCode, Cancelled);
      Me.fChanged := True;
      if Cancelled then
        Me.fStatus.Caption := What + ': stopped.'
      else if ExitCode = 0 then
        Me.fStatus.Caption := What + ': done.'
      else
        Me.fStatus.Caption := Format('%s failed (git exit code %d): see the output.', [What, integer(ExitCode)]);
      Me.Log(Me.fStatus.Caption);
      Me.Log('');
      Me.UpdateButtons;
    end);
    {$ENDIF}
  UpdateButtons;
  fRun.Start;
end;

{$IFDEF FPC}
procedure TGitRemoteForm.NetworkLine(const Line: String);
begin
  if ActiveRemoteForm = Self then fLog.Lines.Add(Line);
end;

procedure TGitRemoteForm.NetworkDone(ExitCode: DWORD; Cancelled: Boolean);
begin
  fRun := nil;
  if ActiveRemoteForm <> Self then Exit;
  fTracking.Finish(ExitCode, Cancelled);
  fChanged := True;
  if Cancelled then fStatus.Caption := fWhat + ': stopped.'
  else if ExitCode = 0 then fStatus.Caption := fWhat + ': done.'
  else fStatus.Caption := Format('%s failed (git exit code %d). See the output.', [fWhat, ExitCode]);
  Log(fStatus.Caption);
  Log('');
  UpdateButtons;
  if fCloseAfter then ModalResult := mrOK;
end;
{$ENDIF}

procedure TGitRemoteForm.FetchClick(Sender: TObject);
begin
  RunNetwork('fetch --all', 'Fetch');
end;

procedure TGitRemoteForm.PullClick(Sender: TObject);
begin
  // only a fast-forward: git refuses when the branches diverged (merge them with Merge...) or when a
  // change of yours would be overwritten
  RunNetwork('pull --ff-only', 'Pull');
end;

procedure TGitRemoteForm.PushClick(Sender: TObject);
var
  Remote: String;
begin
  if fTracking.Upstream <> '' then
    RunNetwork('push', 'Push')
  else begin
    if fRemotes.ItemIndex < 0 then
      fRemotes.ItemIndex := 0;
    Remote := fRemotes.Items[fRemotes.ItemIndex].Caption;
    if MessageDlg(Format('Branch %s is not on a remote yet. Publish it to %s (%s) as %s, and track it?',
      [fBranch, Remote, fRemotes.Items[fRemotes.ItemIndex].SubItems[0], fBranch]), mtConfirmation, [mbYes, mbNo],
      0, mbYes) <> mrYes then
      Exit;
    RunNetwork('push -u "' + Remote + '" "' + fBranch + '"', 'Push', Remote + '/' + fBranch);
  end;
end;

procedure TGitRemoteForm.AddClick(Sender: TObject);
var
  Values: array[0..1] of String;
  R: TGitRun;
begin
  Values[0] := IfThen(fRemotes.Items.Count = 0, 'origin', '');
  Values[1] := '';
  {$IFDEF FPC}
  if not InputQuery('Add remote', 'Name', Values[0]) or
     not InputQuery('Remote URL', 'URL or folder', Values[1]) then
  {$ELSE}
  if not InputQuery('Add remote', ['Name', 'URL (https://..., git@host:path, or a folder)'], Values) then
  {$ENDIF}
    Exit;
  Values[0] := Trim(Values[0]);
  Values[1] := Trim(Values[1]);
  if (Values[0] = '') or (Values[1] = '') or (Pos('"', Values[0] + Values[1]) > 0) or (Pos(' ', Values[0]) > 0) then begin
    Log('Add remote: give a name without spaces and a URL.');
    Exit;
  end;
  R := RunGit(fRoot, 'check-ref-format "refs/remotes/' + Values[0] + '/x"');
  if not R.Ok or (R.ExitCode <> 0) then begin
    Log('Add remote: "' + Values[0] + '" is not a valid remote name.');
    Exit;
  end;
  R := RunGit(fRoot, 'remote add "' + Values[0] + '" "' + Values[1] + '"');
  Log(GitResultText(R, 'Add remote ' + Values[0]));
  fChanged := True;
  LoadRemotes;
  UpdateButtons;
end;

procedure TGitRemoteForm.RemoveClick(Sender: TObject);
var
  Name: String;
  R: TGitRun;
begin
  if fRemotes.ItemIndex < 0 then
    Exit;
  Name := fRemotes.Items[fRemotes.ItemIndex].Caption;
  if MessageDlg(Format('Remove the remote %s?'#13#10#13#10'Lapis++ forgets its URL and its remote-tracking ' +
    'branches (%s/...). Nothing on the remote and none of your branches or commits are deleted.', [Name, Name]),
    mtConfirmation, [mbYes, mbNo], 0, mbNo) <> mrYes then
    Exit;
  R := RunGit(fRoot, 'remote remove "' + Name + '"');
  Log(GitResultText(R, 'Remove remote ' + Name));
  if StartsStr(Name + '/', fTracking.Upstream) and R.Ok and (R.ExitCode = 0) then
    fTracking.Upstream := '';
  fChanged := True;
  LoadRemotes;
  UpdateButtons;
end;

procedure TGitRemoteForm.StopClick(Sender: TObject);
begin
  if Assigned(fRun) then begin
    fRun.Cancel;
    fStatus.Caption := 'Stopping...';
  end;
end;

procedure TGitRemoteForm.CloseQuery_(Sender: TObject; var CanClose: Boolean);
begin
  CanClose := not Assigned(fRun);
  if not CanClose and (MessageDlg('git is still running. Stop it and close?', mtConfirmation, [mbYes, mbNo], 0,
    mbNo) = mrYes) then begin
    // The modal confirmation pumps messages, including the completion callback.
    CanClose := not Assigned(fRun);
    if CanClose then Exit;
    fRun.Cancel;
    {$IFDEF FPC}
    fCloseAfter := True;
    {$ELSE}
    fRun := nil;
    CanClose := True;
    {$ENDIF}
  end;
end;

{ TGitStashForm }

constructor TGitStashForm.CreateFor(AOwner: TComponent; const Root: String);
var
  Top, Bar: TPanel;
  Col: TListColumn;
  Btn: TButton;
begin
  inherited CreateNew(AOwner);
  fRoot := Root;
  Caption := 'Stash - ' + Root;
  BorderStyle := bsSizeable;
  BorderIcons := [biSystemMenu, biMaximize];
  Position := poMainFormCenter;
  Width := S(720);
  Height := S(500);
  Constraints.MinWidth := S(560);
  Constraints.MinHeight := S(380);
  Font.Assign(Application.MainForm.Font);

  Top := TPanel.Create(Self);
  Top.Parent := Self;
  Top.Align := alTop;
  Top.Height := S(230);
  Top.BevelOuter := bvNone;

  fList := TGitStashList.Create(Self);
  fList.Parent := Top;
  fList.SetBounds(S(10), S(10), S(560), S(180));
  fList.Anchors := [akLeft, akTop, akRight];
  fList.ViewStyle := vsReport;
  fList.ReadOnly := True;
  fList.RowSelect := True;
  fList.HideSelection := False;
  fList.OnSelectItem := SelectionChange;
  Col := fList.Columns.Add; Col.Caption := 'Stash'; Col.Width := S(80);
  Col := fList.Columns.Add; Col.Caption := 'When'; Col.Width := S(110);
  Col := fList.Columns.Add; Col.Caption := 'Message'; Col.Width := S(350);

  Btn := MakeButton(Self, Top, 'Save...', 'git stash push: put your uncommitted changes aside, with a message',
    S(580), S(10), S(120), SaveClick);
  Btn.Anchors := [akTop, akRight];
  fApply := MakeButton(Self, Top, 'Apply', 'git stash apply: bring the selected changes back, keep the stash',
    S(580), S(42), S(120), ApplyClick);
  fApply.Anchors := [akTop, akRight];
  fPop := MakeButton(Self, Top, 'Pop', 'git stash pop: bring the selected changes back, then drop the stash ' +
    '(kept if they conflict)', S(580), S(74), S(120), PopClick);
  fPop.Anchors := [akTop, akRight];
  fDrop := MakeButton(Self, Top, 'Drop...', 'git stash drop: delete the selected stash (asks first)', S(580),
    S(106), S(120), DropClick);
  fDrop.Anchors := [akTop, akRight];
  fUntracked := TCheckBox.Create(Self);
  fUntracked.Parent := Top;
  fUntracked.SetBounds(S(10), S(198), S(500), S(20));
  fUntracked.Caption := 'Save: include untracked files';

  Bar := TPanel.Create(Self);
  Bar.Parent := Self;
  Bar.Align := alBottom;
  Bar.Height := S(42);
  Bar.BevelOuter := bvNone;
  Btn := MakeButton(Self, Bar, 'Close', '', Bar.ClientWidth - S(110), S(8), S(100), nil);
  Btn.Anchors := [akTop, akRight];
  Btn.ModalResult := mrOk;
  Btn.Cancel := True;

  fLog := MakeLog(Self, Self);
  LoadStashes;
end;

function TGitStashForm.S(V: integer): integer;
begin
  Result := Scale(V);
end;

procedure TGitStashForm.LoadStashes;
var
  R: TGitRun;
  L: String;
  F: TArray<String>;
  Item: TListItem;
begin
  fList.Items.BeginUpdate;
  try
    fList.Items.Clear;
    R := RunGit(fRoot, 'stash list --format=%gd%x09%cr%x09%gs');
    if R.Ok and (R.ExitCode = 0) then begin
      for L in AdjustLineBreaks(R.Output, tlbsLF).Split([#10]) do begin
        F := L.Split([#9]);
        if Length(F) < 3 then
          Continue;
        Item := fList.Items.Add;
        Item.Caption := F[0];
        Item.SubItems.Add(F[1]);
        Item.SubItems.Add(F[2]);
      end;
    end else
      fLog.Lines.Add(GitResultText(R, 'git stash list'));
  finally
    fList.Items.EndUpdate;
  end;
  if fList.Items.Count > 0 then
    fList.ItemIndex := 0;
  SelectionChange(nil, nil, False);
end;

function TGitStashForm.SelectedRef: String;
begin
  if fList.ItemIndex >= 0 then
    Result := fList.Items[fList.ItemIndex].Caption
  else
    Result := '';
end;

procedure TGitStashForm.SelectionChange(Sender: TObject; Item: TListItem; Selected: Boolean);
begin
  fApply.Enabled := SelectedRef <> '';
  fPop.Enabled := SelectedRef <> '';
  fDrop.Enabled := SelectedRef <> '';
end;

procedure TGitStashForm.RunLocal(const Args, What: String);
var
  R: TGitRun;
begin
  Screen.Cursor := crHourGlass;
  try
    R := RunGit(fRoot, Args, 120000);
  finally
    Screen.Cursor := crDefault;
  end;
  fLog.Lines.Add(AdjustLineBreaks(TrimRight(GitResultText(R, What)), tlbsCRLF));
  fLog.Lines.Add('');
  fChanged := True;
  LoadStashes;
end;

procedure TGitStashForm.SaveClick(Sender: TObject);
var
  Msg: String;
begin
  Msg := '';
  if not InputQuery('Stash', 'A message, to recognise these changes later:', Msg) then
    Exit;
  Msg := StringReplace(Trim(Msg), '"', '''', [rfReplaceAll]);
  if Msg = '' then
    Msg := 'Lapis++ stash';
  RunLocal('stash push' + IfThen(fUntracked.Checked, ' --include-untracked', '') + ' -m "' + Msg + '"', 'Stash save');
end;

procedure TGitStashForm.ApplyClick(Sender: TObject);
begin
  if SelectedRef <> '' then
    RunLocal('stash apply "' + SelectedRef + '"', 'Stash apply ' + SelectedRef);
end;

procedure TGitStashForm.PopClick(Sender: TObject);
begin
  if SelectedRef <> '' then
    RunLocal('stash pop "' + SelectedRef + '"', 'Stash pop ' + SelectedRef);
end;

procedure TGitStashForm.DropClick(Sender: TObject);
begin
  if SelectedRef = '' then
    Exit;
  if MessageDlg(Format('Delete %s (%s)?'#13#10#13#10'Its changes are lost unless they were applied.',
    [SelectedRef, fList.Items[fList.ItemIndex].SubItems[1]]), mtWarning, [mbYes, mbNo], 0, mbNo) <> mrYes then
    Exit;
  RunLocal('stash drop "' + SelectedRef + '"', 'Stash drop ' + SelectedRef);
end;

end.
