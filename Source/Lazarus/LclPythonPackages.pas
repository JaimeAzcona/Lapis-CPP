// SPDX-License-Identifier: GPL-2.0-or-later
// Native Lazarus package manager dialog.
unit LclPythonPackages;
{$mode delphi}{$H+}
interface
uses Classes, SysUtils, Forms, Controls, StdCtrls, ComCtrls, ExtCtrls,
  Dialogs, Windows, PythonEnvironment, PythonPackages, PythonPackageRunner;

type
  TPythonPackagesChanged = procedure(const Root: String) of object;
  TPythonPackageDialog = class(TForm)
  private
    FConfig, FRoot, FExe, FVersion, FEnvironment, FPhase, FSelectedPackage, FPostRefreshMessage: String;
    FAllPackages: TPythonPackages;
    FShowLatest: Boolean;
    FRoots: TStringList;
    FOnChanged: TPythonPackagesChanged;
    FRunner: TPythonPackageRunner;
    FTimer: TTimer;
    FTarget, FInterpreter, FStatus, FFilter, FSpec: TEdit;
    FTargetChoice: TComboBox;
    FPackages: TListView;
    FDetails, FOutput: TMemo;
    FProgress: TProgressBar;
    FRefresh, FInstall, FInstallFile, FUpgrade, FUninstall, FCheckUpdates, FHealth, FCancel: TButton;
    FUpdating, FHasPip, FCloseAfterOperation, FCloseMutation, FLastRefreshSucceeded: Boolean;
    procedure TargetChanged(Sender: TObject);
    procedure FilterChanged(Sender: TObject);
    procedure PackageSelected(Sender: TObject; Item: TListItem; Selected: Boolean);
    procedure RefreshClick(Sender: TObject);
    procedure InstallClick(Sender: TObject);
    procedure InstallFileClick(Sender: TObject);
    procedure UpgradeClick(Sender: TObject);
    procedure UninstallClick(Sender: TObject);
    procedure UpdatesClick(Sender: TObject);
    procedure HealthClick(Sender: TObject);
    procedure CancelClick(Sender: TObject);
    procedure TimerTick(Sender: TObject);
    procedure CloseCheck(Sender: TObject; var CanClose: Boolean);
    procedure Output(const Text: String);
    procedure Finished(State: TPackageOperationState; ExitCode: DWORD; const ErrorText: String);
    procedure Start(const Phase: String; const Args: array of String);
    procedure ResolveTarget;
    procedure DisplayPackages(const JSON: String; Outdated: Boolean = False);
    procedure ShowDetails(const Name: String);
    procedure UpdateControls;
    procedure Mutate(const Kind: String; const Args: array of String; const Description: String);
    function ConfirmShared(const Action: String): Boolean;
  public
    constructor CreateFor(const Config: String; Roots: TStrings; const InitialRoot: String;
      Changed: TPythonPackagesChanged);
    destructor Destroy; override;
  end;

implementation
uses StrUtils, LclTheme;

constructor TPythonPackageDialog.CreateFor(const Config: String; Roots: TStrings;
  const InitialRoot: String; Changed: TPythonPackagesChanged);
var L: TLabel; B: TButton; I: Integer;
  procedure LabelAt(const S: String; X,Y,W: Integer);
  begin L := TLabel.Create(Self); L.Parent := Self; L.Caption := S; L.SetBounds(X,Y,W,22); end;
  function ButtonAt(const S: String; X,Y,W: Integer; Handler: TNotifyEvent): TButton;
  begin Result := TButton.Create(Self); Result.Parent := Self; Result.Caption := S; Result.SetBounds(X,Y,W,30); Result.OnClick := Handler; end;
begin
  inherited CreateNew(Application.MainForm);
  FConfig := Config;
  FRoot := InitialRoot;
  FRoots := TStringList.Create;
  FRoots.Assign(Roots);
  FOnChanged := Changed;
  Caption := 'Python Package Manager';
  Position := poOwnerFormCenter;
  BorderStyle := bsSizeable;
  OnCloseQuery := CloseCheck;
  ClientWidth := 940; ClientHeight := 690;
  Constraints.MinWidth := 760; Constraints.MinHeight := 560;
  LabelAt('Target Python project or workspace', 12, 10, 360);
  FTarget := TEdit.Create(Self); FTarget.Parent := Self; FTarget.SetBounds(12,32,916,26);
  FTarget.ReadOnly := True;
  FTarget.OnChange := TargetChanged;
  // An explicit selector appears when more than one configured Python folder is open.
  FTarget.Visible := FRoots.Count <= 1;
  if FRoots.Count > 1 then begin
    FTarget.Visible := False;
    FTarget := nil;
      FTargetChoice := TComboBox.Create(Self);
      with FTargetChoice do begin
        Parent := Self; Name := 'TargetSelector'; SetBounds(12,32,916,26); Style := csDropDownList;
        for I := 0 to FRoots.Count - 1 do Items.Add(FRoots[I]);
        ItemIndex := FRoots.IndexOf(InitialRoot); if ItemIndex < 0 then ItemIndex := 0;
        OnChange := TargetChanged;
      end;
  end;
  LabelAt('Selected interpreter', 12, 64, 180);
  FInterpreter := TEdit.Create(Self); FInterpreter.Parent := Self; FInterpreter.SetBounds(12,86,916,26); FInterpreter.ReadOnly := True;
  FStatus := TEdit.Create(Self); FStatus.Parent := Self; FStatus.SetBounds(12,118,916,26); FStatus.ReadOnly := True;
  FFilter := TEdit.Create(Self); FFilter.Parent := Self; FFilter.SetBounds(12,152,280,26); FFilter.TextHint := 'Filter installed packages'; FFilter.OnChange := FilterChanged;
  FRefresh := ButtonAt('Refresh', 300,150,84,RefreshClick);
  FCheckUpdates := ButtonAt('Check for Updates', 390,150,130,UpdatesClick);
  FHealth := ButtonAt('Check Dependencies', 526,150,142,HealthClick);
  FPackages := TListView.Create(Self); FPackages.Parent := Self; FPackages.SetBounds(12,184,470,270);
  FPackages.ViewStyle := vsReport; FPackages.ReadOnly := True; FPackages.RowSelect := True; FPackages.SortType := stText;
  FPackages.Columns.Add.Caption := 'Package'; FPackages.Columns[0].Width := 275;
  FPackages.Columns.Add.Caption := 'Installed version'; FPackages.Columns[1].Width := 150;
  FPackages.OnSelectItem := PackageSelected;
  FDetails := TMemo.Create(Self); FDetails.Parent := Self; FDetails.SetBounds(492,184,436,270); FDetails.ReadOnly := True; FDetails.ScrollBars := ssAutoBoth;
  LabelAt('Package specification (name or name with version constraint)', 12,460,570);
  FSpec := TEdit.Create(Self); FSpec.Parent := Self; FSpec.SetBounds(12,482,360,26);
  FInstallFile := ButtonAt('Install local file…', 378,480,104,InstallFileClick);
  FInstall := ButtonAt('Install', 492,480,76,InstallClick);
  FUpgrade := ButtonAt('Upgrade selected', 574,480,124,UpgradeClick);
  FUninstall := ButtonAt('Uninstall selected', 704,480,132,UninstallClick);
  FCancel := ButtonAt('Cancel operation', 844,480,84,CancelClick); FCancel.Enabled := False;
  LabelAt('Operation output',12,516,300);
  FOutput := TMemo.Create(Self); FOutput.Parent := Self; FOutput.SetBounds(12,538,916,108); FOutput.ReadOnly := True; FOutput.ScrollBars := ssBoth; FOutput.WordWrap := False;
  FProgress := TProgressBar.Create(Self); FProgress.Parent := Self; FProgress.SetBounds(12,654,916,18); FProgress.Style := pbstMarquee; FProgress.Visible := False;
  FTimer := TTimer.Create(Self); FTimer.Interval := 250; FTimer.Enabled := True; FTimer.OnTimer := TimerTick;
  FRunner := TPythonPackageRunner.Create(Output, Finished);
  if FRoots.Count = 0 then begin FStatus.Text := 'Open a Python folder or save a Python file first.'; UpdateControls end
  else begin
    if FRoots.Count <= 1 then FTarget.Text := FRoots[0];
    ResolveTarget;
  end;
end;

destructor TPythonPackageDialog.Destroy;
begin
  FOnChanged := nil;
  if Assigned(FTimer) then FTimer.Enabled := False;
  FreeAndNil(FRunner);
  FreeAndNil(FRoots);
  inherited Destroy;
end;

procedure TPythonPackageDialog.TargetChanged(Sender: TObject);
begin
  if FUpdating then Exit;
  if Sender is TComboBox then FRoot := TComboBox(Sender).Text
  else if Assigned(FTarget) then FRoot := FTarget.Text;
  ResolveTarget;
end;

procedure TPythonPackageDialog.ResolveTarget;
var Settings: TPythonSettings;
begin
  FHasPip := False;
  if (FRoot = '') and (FRoots.Count > 0) then FRoot := FRoots[0];
  if FRoot <> '' then FRoot := ExpandFileName(FRoot);
  Settings.Load(FConfig, FRoot);
  if Settings.Interpreter <> '' then FExe := Settings.Executable else FExe := '';
  FInterpreter.Text := FExe;
  FVersion := ''; FEnvironment := PackageEnvironmentType(FExe);
  FPackages.Items.Clear; FDetails.Clear;
  if not DirectoryExists(FRoot) then begin
    FStatus.Text := 'Python project folder is missing or relocated. Reopen the folder and check Tools > Python Interpreter.';
    UpdateControls; Exit;
  end;
  if (FExe = '') or not SelectedPythonUsable(Settings) then begin
    FHasPip := False;
    FStatus.Text := 'No valid selected Python interpreter. Configure it in Tools > Python Interpreter.';
    UpdateControls; Exit;
  end;
  FStatus.Text := FRoot + '  |  ' + FEnvironment + '  |  Checking Python and pip…';
  Start('version', ['-E','--version']);
end;

procedure TPythonPackageDialog.Start(const Phase: String; const Args: array of String);
begin
  if FRunner.Running then Exit;
  FPhase := Phase;
  FOutput.Clear;
  FProgress.Visible := True;
  FStatus.Text := 'Running ' + Phase + ' for ' + FRoot;
  UpdateControls;
  try FRunner.Start(FExe, Phase, Args)
  except on E: Exception do begin FProgress.Visible := False; FStatus.Text := E.Message; UpdateControls end end;
end;

procedure TPythonPackageDialog.Output(const Text: String);
begin FOutput.Text := Text; FOutput.SelStart := Length(FOutput.Text) end;

procedure TPythonPackageDialog.Finished(State: TPackageOperationState; ExitCode: DWORD; const ErrorText: String);
var Text, CompletedPhase: String; A: TArray<String>; Details: TPythonPackageDetails; RefreshSucceeded: Boolean;
begin
  CompletedPhase := FPhase;
  RefreshSucceeded := False;
  FProgress.Visible := False;
  Text := Trim(FRunner.OutputText);
  if FPhase = 'version' then begin
    if State <> posSucceeded then FStatus.Text := ErrorText + ' Check the interpreter in Tools > Python Interpreter.'
    else if not StartsText('Python 3.',Text) then FStatus.Text := 'The selected interpreter is not Python 3. Check Tools > Python Interpreter.'
    else begin FVersion := Text; Start('pip availability', ['-E','-m','pip','--version']) end;
  end else if FPhase = 'pip availability' then begin
    if State <> posSucceeded then begin FHasPip := False; FStatus.Text := FRoot + '  |  ' + FVersion + '  |  ' + FEnvironment + '  |  pip unavailable for ' + FExe + '. Operations are disabled; pip is not installed automatically.' end
    else begin FHasPip := True; FStatus.Text := FRoot + '  |  ' + FVersion + '  |  ' + FEnvironment + '  |  pip available'; A := PackagePipArguments('list',[]); Start('list',A) end;
  end else if (FPhase = 'list') or (FPhase = 'refresh after mutation') then begin
    if State = posSucceeded then begin
      try DisplayPackages(Text); RefreshSucceeded := True; FStatus.Text := FRoot + '  |  ' + FVersion + '  |  ' + FEnvironment + '  |  pip available'
      except on E: Exception do
        if PackageIndexUnavailable(Text) then FStatus.Text := 'Could not reach the package index. The installed package list could not be refreshed.'
        else FStatus.Text := 'pip returned malformed package JSON: ' + E.Message
      end;
    end
    else if PackageIndexUnavailable(Text) then FStatus.Text := 'Could not reach the package index. The installed package list could not be refreshed.'
    else FStatus.Text := ErrorText + ' Refresh the selected interpreter in Tools > Python Interpreter.';
  end else if FPhase = 'details' then begin
    if State = posSucceeded then begin
      try
        Details := ParsePackageDetails(Text);
        FDetails.Lines.Clear;
        if Details.Name = '' then FDetails.Lines.Text := 'No additional local metadata is available for ' + FSelectedPackage + '.'
        else begin
          FDetails.Lines.Add('Name: ' + Details.Name); FDetails.Lines.Add('Version: ' + Details.Version);
          FDetails.Lines.Add('Summary: ' + Details.Summary); FDetails.Lines.Add('Location: ' + Details.Location);
          FDetails.Lines.Add('Project URL: ' + Details.HomePage); FDetails.Lines.Add('Editable install: ' + BoolToStr(Details.Editable, True));
          FDetails.Lines.Add('Dependencies:');
          if Details.Requirements <> '' then FDetails.Lines.Add('  ' + StringReplace(Details.Requirements,LineEnding,LineEnding + '  ',[rfReplaceAll]));
        end;
      except on E: Exception do FDetails.Lines.Text := 'Package metadata is unavailable: ' + E.Message end;
    end else FDetails.Lines.Text := 'Package metadata is unavailable.';
  end else if FPhase = 'outdated' then begin
    if State = posSucceeded then begin
      try
        DisplayPackages(Text, True);
        if PackageIndexUnavailable(Text) then FStatus.Text := 'Could not reach the package index. Update results may be incomplete.'
        else if FPackages.Items.Count = 0 then FStatus.Text := 'No package updates are available. Configured indexes may have been contacted.'
        else FStatus.Text := 'Update check complete. Configured package indexes may have been contacted.'
      except on E: Exception do
        if PackageIndexUnavailable(Text) then FStatus.Text := 'Could not reach the package index. No update result is available.'
        else FStatus.Text := 'pip returned malformed update JSON: ' + E.Message
      end;
    end
    else if PackageIndexUnavailable(Text) then FStatus.Text := 'Could not reach the package index. Update check failed.'
    else FStatus.Text := ErrorText + ' Update checks use the configured package index.';
  end else if FPhase = 'check' then begin
    if State = posSucceeded then FStatus.Text := 'No dependency conflicts reported.'
    else FStatus.Text := ErrorText + ' pip check reports dependency conflicts or missing requirements.';
  end else begin
    if State = posSucceeded then begin FPostRefreshMessage := FPhase + ' completed.'; FStatus.Text := FPhase + ' completed. Refreshing package list…'; if Assigned(FOnChanged) then FOnChanged(FRoot); A := PackagePipArguments('list',[]); Start('refresh after mutation',A) end
    else begin
      if Assigned(FOnChanged) then FOnChanged(FRoot);
      FPostRefreshMessage := ErrorText + ' Partial environment changes may have occurred.';
      FStatus.Text := FPostRefreshMessage + ' Refreshing package state.';
      A := PackagePipArguments('list',[]); Start('refresh after mutation',A);
    end;
  end;
  if CompletedPhase = 'refresh after mutation' then begin
    FLastRefreshSucceeded := RefreshSucceeded;
    if FPostRefreshMessage <> '' then begin
      if RefreshSucceeded then FStatus.Text := FPostRefreshMessage + ' Installed package list refreshed.'
      else FStatus.Text := FPostRefreshMessage + ' Package state refresh failed; use Refresh to retry.';
      FPostRefreshMessage := '';
    end;
  end;
  if FCloseAfterOperation and not FRunner.Running then begin
    if FCloseMutation and (CompletedPhase = 'refresh after mutation') and FLastRefreshSucceeded then
      MessageDlg('The package operation ended. The installed package state was refreshed. If it was cancelled or failed, partial changes may have occurred.',
        mtInformation,[mbOK],0)
    else if FCloseMutation then
      MessageDlg('The package operation was cancelled while closing. Partial changes may have occurred; the next opening will refresh the package list.',
        mtWarning,[mbOK],0);
    FCloseAfterOperation := False;
    FCloseMutation := False;
    Close;
  end;
  UpdateControls;
end;

procedure TPythonPackageDialog.DisplayPackages(const JSON: String; Outdated: Boolean);
begin
  FAllPackages := ParsePackageList(JSON);
  FShowLatest := Outdated;
  FilterChanged(Self);
end;

procedure TPythonPackageDialog.FilterChanged(Sender: TObject);
var I: Integer; Q: String; P: TPythonPackage; Row: TListItem;
begin
  Q := LowerCase(Trim(FFilter.Text));
  FPackages.Items.BeginUpdate;
  try
    FPackages.Items.Clear;
    for I := 0 to High(FAllPackages) do begin
      P := FAllPackages[I];
      if (Q <> '') and not ContainsText(P.Name, Q) then Continue;
      Row := FPackages.Items.Add; Row.Caption := P.Name;
      if FShowLatest and (P.LatestVersion <> '') then Row.SubItems.Add(P.Version + '  →  ' + P.LatestVersion)
      else if P.Editable then Row.SubItems.Add(P.Version + ' (editable)') else Row.SubItems.Add(P.Version) end;
  finally FPackages.Items.EndUpdate end;
end;

procedure TPythonPackageDialog.ShowDetails(const Name: String);
begin
  if (Name = '') or FRunner.Running then Exit;
  FSelectedPackage := Name;
  FDetails.Lines.Text := 'Reading installed metadata…';
  Start('details', ['-E','-c',PackageDetailsScript(Name),Name]);
end;

procedure TPythonPackageDialog.PackageSelected(Sender: TObject; Item: TListItem; Selected: Boolean);
begin if Selected and Assigned(Item) then ShowDetails(Item.Caption) end;

procedure TPythonPackageDialog.RefreshClick(Sender: TObject);
var A: TArray<String>;
begin A := PackagePipArguments('list',[]); Start('list',A) end;

function TPythonPackageDialog.ConfirmShared(const Action: String): Boolean;
begin
  Result := True;
  if FEnvironment <> 'virtual environment' then
    Result := MessageDlg(Action + ' will affect the shared Python installation:' + LineEnding + FExe + LineEnding +
      'Project: ' + FRoot + LineEnding + 'Continue?', mtWarning, [mbYes,mbNo],0,mbNo) = mrYes;
end;

procedure TPythonPackageDialog.Mutate(const Kind: String; const Args: array of String; const Description: String);
var A: TArray<String>; I: Integer;
begin
  if not ConfirmShared(Description) then Exit;
  if (Kind = 'install') or (Kind = 'upgrade') then
    if MessageDlg(Description + ' may execute package build code. Install only packages and files you trust.' + LineEnding +
      'Target: ' + FRoot + LineEnding + 'Interpreter: ' + FExe, mtWarning, [mbYes,mbNo],0,mbNo) <> mrYes then Exit;
  A := PackagePipArguments(Kind,Args);
  Start(Kind,A);
end;

procedure TPythonPackageDialog.InstallClick(Sender: TObject);
var S: String;
begin
  S := Trim(FSpec.Text);
  if S = '' then begin MessageDlg('Enter a package specification or choose Install local file…',mtInformation,[mbOK],0); Exit end;
  if not ValidPackageSpec(S) then begin MessageDlg('Enter a package name with an optional version constraint, such as example>=1.2.',mtWarning,[mbOK],0); Exit end;
  Mutate('install',[S],'Install ' + S);
end;

procedure TPythonPackageDialog.InstallFileClick(Sender: TObject);
var D: TOpenDialog; Path, ConfirmText: String; A: TArray<String>;
begin
  D := TOpenDialog.Create(Self);
  try
    D.Filter := 'Wheel or requirements|*.whl;requirements*.txt|Wheel files|*.whl|Requirements files|*.txt|All files|*.*';
    if not D.Execute then Exit;
    Path := D.FileName;
  finally D.Free end;
  if SameText(ExtractFileExt(Path),'.whl') then Mutate('install',[Path],'Install local wheel ' + Path)
  else begin
    ConfirmText := 'Install selected requirements file?' + LineEnding + Path + LineEnding + 'Project: ' + FRoot + LineEnding +
      'Target interpreter: ' + FExe + LineEnding +
      'Requirements files may contain URLs, local paths, index options and other pip directives. Install only a trusted file; build code may run.';
    if FEnvironment <> 'virtual environment' then
      ConfirmText := ConfirmText + LineEnding + LineEnding + 'This will affect the shared Python installation.';
    if MessageDlg(ConfirmText, mtWarning,[mbYes,mbNo],0,mbNo) <> mrYes then Exit;
    A := PackagePipArguments('install',['-r',Path]);
    Start('install',A);
  end;
end;

procedure TPythonPackageDialog.UpgradeClick(Sender: TObject);
var A: TArray<String>; S: String;
begin
  if FPackages.Selected = nil then Exit;
  S := FPackages.Selected.Caption;
  if not ValidPackageSpec(S) then begin MessageDlg('The selected package name is not safe to pass to pip.',mtWarning,[mbOK],0); Exit end;
  if MessageDlg('Upgrade ' + S + ' (' + FPackages.Selected.SubItems[0] + ')?' + LineEnding + 'Interpreter: ' + FExe + LineEnding + 'Project: ' + FRoot,
    mtConfirmation,[mbYes,mbNo],0,mbNo) <> mrYes then Exit;
  Mutate('upgrade',[S],'Upgrade ' + S);
end;

procedure TPythonPackageDialog.UninstallClick(Sender: TObject);
var S, V: String;
begin
  if FPackages.Selected = nil then Exit;
  S := FPackages.Selected.Caption; V := FPackages.Selected.SubItems[0];
  if not ValidPackageSpec(S) then begin MessageDlg('The selected package name is not safe to pass to pip.',mtWarning,[mbOK],0); Exit end;
  if SameText(NormalizePackageName(S),'pip') then begin MessageDlg('pip cannot be uninstalled here.',mtWarning,[mbOK],0); Exit end;
  if MessageDlg('Uninstall ' + S + ' ' + V + '?' + LineEnding + 'Interpreter: ' + FExe + LineEnding + 'Project: ' + FRoot +
    LineEnding + 'Removing it may affect dependent packages. pip will not automatically remove dependencies, and not every file is guaranteed to be removed.',
    mtWarning,[mbYes,mbNo],0,mbNo) <> mrYes then Exit;
  Mutate('uninstall',[S],'Uninstall ' + S);
end;

procedure TPythonPackageDialog.UpdatesClick(Sender: TObject);
var A: TArray<String>;
begin A := PackagePipArguments('outdated',[]); Start('outdated',A) end;

procedure TPythonPackageDialog.HealthClick(Sender: TObject);
var A: TArray<String>;
begin A := PackagePipArguments('check',[]); Start('check',A) end;

procedure TPythonPackageDialog.CancelClick(Sender: TObject);
begin FRunner.Cancel; FStatus.Text := 'Cancelling… partial changes may have occurred.' end;

procedure TPythonPackageDialog.CloseCheck(Sender: TObject; var CanClose: Boolean);
begin
  CanClose := not FRunner.Running;
  if CanClose then Exit;
  if MessageDlg('A Python package operation is still running. Cancel it and close after it has stopped?',
    mtConfirmation,[mbYes,mbNo],0,mbNo) <> mrYes then Exit;
  // Completion may have run while the confirmation dialog was open.
  CanClose := not FRunner.Running;
  if CanClose then Exit;
  FCloseAfterOperation := True;
  FCloseMutation := (FPhase = 'install') or (FPhase = 'upgrade') or (FPhase = 'uninstall') or
    (FPhase = 'refresh after mutation');
  // Let a post-mutation refresh finish; otherwise stop the child process tree first.
  if FPhase <> 'refresh after mutation' then FRunner.Cancel;
  FStatus.Text := 'Waiting for the operation to stop before closing…';
end;

procedure TPythonPackageDialog.TimerTick(Sender: TObject);
begin
  if FRunner.Running and (PackageOperationTimeoutMS(FRunner.Operation) > 0) and
    (GetTickCount64 - FRunner.StartedAt > PackageOperationTimeoutMS(FRunner.Operation)) then begin
    FStatus.Text := 'Read-only package operation timed out; cancelling.';
    FRunner.Timeout;
  end;
end;

procedure TPythonPackageDialog.UpdateControls;
var Ready, Busy, HasSelection: Boolean;
begin
  Busy := Assigned(FRunner) and FRunner.Running;
  Ready := (FExe <> '') and FHasPip;
  HasSelection := Assigned(FPackages.Selected);
  FRefresh.Enabled := Ready and not Busy; FCheckUpdates.Enabled := Ready and not Busy; FHealth.Enabled := Ready and not Busy;
  FInstall.Enabled := Ready and not Busy; FInstallFile.Enabled := Ready and not Busy; FUpgrade.Enabled := Ready and not Busy and HasSelection;
  FUninstall.Enabled := Ready and not Busy and HasSelection; FCancel.Enabled := Busy;
  if Assigned(FTargetChoice) then FTargetChoice.Enabled := not Busy;
end;

end.
