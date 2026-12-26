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

// Lapis++ package manager (Project > Packages): the vcpkg packages of a .dev project.
// Left: every port of the vcpkg folder, searched by name and description. Right: the packages the
// project's vcpkg.json lists, with the version vcpkg would install, the installed version and a
// status. Add and Remove change vcpkg.json and run vcpkg's install for the project's compiler set;
// Install / Update runs it alone (it builds missing packages and rebuilds changed ones). vcpkg runs
// on a worker thread, its output shown below; Stop ends it and everything it started.
// The dialog is built in code (no form file).
unit PackagesFrm;
{$IFDEF FPC}{$mode delphi}{$H+}{$ENDIF}

interface

uses
  Windows, Messages, SysUtils, Classes, Controls, Forms, StdCtrls, ExtCtrls, ComCtrls, Dialogs,
  {$IFDEF FPC}Generics.Collections, CompilerProfile, DevProject,
  {$ELSE}System.Generics.Collections, devCFG, project,{$ENDIF} VcpkgSupport, ProcessRun;

type
  {$IFDEF FPC}TProject = TDevProject;{$ENDIF}
  // Own classes so that the windows are told apart by class name (tests read them)
  TPackageSearchEdit = class(TEdit);
  TAvailablePackageList = class(TListView);
  TProjectPackageList = class(TListView);
  TPackageLogMemo = class(TMemo);
  TPackageStatusLabel = class(TStaticText);

  TPackagesForm = class(TForm)
  private
    fProject: TProject;
    fSet: TdevCompilerSet;
    fRoot, fManifest, fInstallRoot, fTriplet: String;
    fPorts: TArray<TVcpkgPort>; // every port, sorted
    fPortIndex: TDictionary<String, integer>;
    fShown: TList<integer>; // indices into fPorts of the search result
    fRun: TProcessRun;
    fPackagesChanged: boolean; // something was installed or removed
    fSearch: TPackageSearchEdit;
    fAvailable: TAvailablePackageList;
    fDeps: TProjectPackageList;
    fLog: TPackageLogMemo;
    fStatus: TPackageStatusLabel;
    fInfo: TLabel;
    fAdd, fRemove, fInstall, fStop, fClose: TButton;
    {$IFDEF FPC}
    fStarted: QWord;
    fWhat: String;
    fCloseAfter: Boolean;
    fLoader: TThread;
    procedure LogLine(const Line: String);
    procedure Installed(ExitCode: DWORD; Cancelled: Boolean);
    {$ENDIF}
    function S(V: integer): integer;
    procedure BuildControls;
    procedure LoadPortsInBackground;
    procedure PortsLoaded(const Ports: TArray<TVcpkgPort>);
    procedure ApplySearch;
    procedure SearchChange(Sender: TObject);
    procedure AvailableData(Sender: TObject; Item: TListItem);
    procedure AvailableDblClick(Sender: TObject);
    procedure SelectionChange(Sender: TObject; Item: TListItem; Selected: Boolean);
    procedure RefreshDeps;
    procedure UpdateButtons;
    procedure AddClick(Sender: TObject);
    procedure RemoveClick(Sender: TObject);
    procedure InstallClick(Sender: TObject);
    procedure StopClick(Sender: TObject);
    procedure CloseClick(Sender: TObject);
    procedure FormCloseQuery(Sender: TObject; var CanClose: Boolean);
    procedure RunInstall(const What: String);
    procedure SetDeps(const Deps: TArray<String>);
    function Deps: TArray<String>;
  public
    constructor CreateFor(AOwner: TComponent; AProject: TProject; ASet: TdevCompilerSet; const VcpkgRoot: String);
    destructor Destroy; override;
    property PackagesChanged: boolean read fPackagesChanged;
  end;

// Opens the package manager for AProject (built with ASet). Messages when vcpkg is missing.
// True if packages were installed or removed.
function ShowPackageManager(AProject: TProject; ASet: TdevCompilerSet{$IFDEF FPC}; const VcpkgRoot: String{$ENDIF}): boolean;

implementation

uses
  StrUtils, Math, {$IFNDEF FPC}System.UITypes, {$ENDIF}CMakeSupport;

var
  // the open dialog; queued results for a closed one are dropped
  ActivePackagesForm: TPackagesForm = nil;

function ShowPackageManager(AProject: TProject; ASet: TdevCompilerSet{$IFDEF FPC}; const VcpkgRoot: String{$ENDIF}): boolean;
var
  Root: String;
  F: TPackagesForm;
begin
  Result := False;
  if not Assigned(AProject) or not Assigned(ASet) then
    Exit;
  {$IFDEF FPC}
  Root := VcpkgRoot;
  {$ELSE}
  Root := FindVcpkgRoot(devData.VcpkgPath);
  {$ENDIF}
  if Root = '' then begin
    MessageDlg('vcpkg was not found. Choose the vcpkg folder in Tools > Environment Options > Tools ' +
      '(or set VCPKG_ROOT), then open the package manager again.', mtInformation, [mbOK], 0);
    Exit;
  end;
  if ASet.BinDir.Count = 0 then begin
    MessageDlg('The project''s compiler set "' + ASet.Name + '" has no bin folder: vcpkg could not build packages with it.',
      mtError, [mbOK], 0);
    Exit;
  end;
  F := TPackagesForm.CreateFor(Application.MainForm, AProject, ASet, Root);
  try
    F.ShowModal;
    Result := F.PackagesChanged;
  finally
    F.Free;
  end;
end;

{ TPackagesForm }

constructor TPackagesForm.CreateFor(AOwner: TComponent; AProject: TProject; ASet: TdevCompilerSet; const VcpkgRoot: String);
begin
  inherited CreateNew(AOwner);
  fProject := AProject;
  fSet := ASet;
  fRoot := IncludeTrailingPathDelimiter(VcpkgRoot);
  fManifest := IncludeTrailingPathDelimiter(AProject.Directory) + VCPKG_MANIFEST;
  fTriplet := VcpkgTriplet(ASet);
  fInstallRoot := VcpkgInstallRoot(AProject.Directory, ASet);
  fPortIndex := TDictionary<String, integer>.Create;
  fShown := TList<integer>.Create;
  ActivePackagesForm := Self;
  BuildControls;
  RefreshDeps;
  LoadPortsInBackground;
end;

destructor TPackagesForm.Destroy;
begin
  if ActivePackagesForm = Self then
    ActivePackagesForm := nil;
  {$IFDEF FPC}
  if Assigned(fLoader) then begin
    fLoader.Terminate;
    fLoader.WaitFor;
    FreeAndNil(fLoader);
  end;
  if Assigned(fRun) then begin
    fRun.Cancel;
    while Assigned(fRun) do CheckSynchronize(20);
  end;
  {$ELSE}
  if Assigned(fRun) then
    fRun.Cancel; // its results are dropped (the form is no longer active)
  {$ENDIF}
  fShown.Free;
  fPortIndex.Free;
  inherited;
end;

function TPackagesForm.S(V: integer): integer;
begin
  Result := MulDiv(V, Screen.PixelsPerInch, 96);
  if Assigned(Application.MainForm) then
    Result := MulDiv(V, Application.MainForm.{$IFDEF FPC}PixelsPerInch{$ELSE}CurrentPPI{$ENDIF}, 96);
end;

procedure TPackagesForm.BuildControls;
var
  Top, Bottom, Split: TPanel;
  G: TGroupBox;
  Col: TListColumn;
  Btns: TPanel;
  Lbl: TLabel;

  function MakeButton(Parent: TWinControl; const Caption: String; X, W: integer; Click: TNotifyEvent): TButton;
  begin
    Result := TButton.Create(Self);
    Result.Parent := Parent;
    Result.Caption := Caption;
    Result.SetBounds(X, S(6), W, S(27));
    Result.OnClick := Click;
  end;

begin
  Caption := 'Packages (vcpkg) - ' + {$IFDEF FPC}ExtractFileName(fProject.FileName){$ELSE}fProject.Name{$ENDIF};
  BorderStyle := bsSizeable;
  BorderIcons := [biSystemMenu, biMaximize];
  Position := poOwnerFormCenter;
  Width := S(940);
  Height := S(640);
  Constraints.MinWidth := S(700);
  Constraints.MinHeight := S(480);
  Font.Assign(Application.MainForm.Font);
  OnCloseQuery := FormCloseQuery;
  KeyPreview := True;

  Top := TPanel.Create(Self);
  Top.Parent := Self;
  Top.Align := alTop;
  Top.Height := S(64);
  Top.BevelOuter := bvNone;
  fInfo := TLabel.Create(Self);
  fInfo.Parent := Top;
  {$IFDEF FPC}
  fInfo.BorderSpacing.Around := S(5);
  {$ELSE}
  fInfo.AlignWithMargins := True;
  fInfo.Margins.SetBounds(S(10), S(6), S(10), S(2));
  {$ENDIF}
  fInfo.Align := alClient;
  fInfo.AutoSize := False;
  fInfo.WordWrap := True;
  fInfo.ShowAccelChar := False;
  fInfo.Caption := 'Packages: ' + fManifest + #13#10 + 'Built with ' + fSet.Name + ' (triplet ' + fTriplet +
    ') into ' + fInstallRoot + #13#10 + 'vcpkg: ' + ExcludeTrailingPathDelimiter(fRoot);

  Bottom := TPanel.Create(Self);
  Bottom.Parent := Self;
  Bottom.Align := alBottom;
  Bottom.Height := S(190);
  Bottom.BevelOuter := bvNone;

  Btns := TPanel.Create(Self);
  Btns.Parent := Bottom;
  Btns.Align := alBottom;
  Btns.Height := S(40);
  Btns.BevelOuter := bvNone;
  fStatus := TPackageStatusLabel.Create(Self);
  fStatus.Parent := Btns;
  fStatus.AutoSize := False;
  fStatus.ShowAccelChar := False;
  fStatus.SetBounds(S(10), S(12), S(560), S(20));
  fStatus.Anchors := [akLeft, akTop, akRight];
  fStop := MakeButton(Btns, 'Stop', S(580), S(100), StopClick);
  fStop.Anchors := [akTop, akRight];
  fClose := MakeButton(Btns, 'Close', S(830), S(100), CloseClick);
  fClose.Anchors := [akTop, akRight];
  fClose.Cancel := True;
  fStop.Left := Btns.ClientWidth - S(220);
  fClose.Left := Btns.ClientWidth - S(110);

  fLog := TPackageLogMemo.Create(Self);
  fLog.Parent := Bottom;
  fLog.Align := alClient;
  fLog.ReadOnly := True;
  fLog.ScrollBars := ssBoth;
  fLog.WordWrap := False;
  {$IFDEF FPC}
  fLog.BorderSpacing.Around := S(5);
  {$ELSE}
  fLog.AlignWithMargins := True;
  fLog.Margins.SetBounds(S(8), S(2), S(8), S(0));
  {$ENDIF}
  fLog.Font.Name := 'Consolas';
  fLog.Font.Size := 9;

  Split := TPanel.Create(Self);
  Split.Parent := Self;
  Split.Align := alClient;
  Split.BevelOuter := bvNone;

  // project packages (right)
  G := TGroupBox.Create(Self);
  G.Parent := Split;
  G.Align := alRight;
  G.Width := S(420);
  G.Caption := 'This project''s packages';
  {$IFDEF FPC}
  G.BorderSpacing.Around := S(5);
  {$ELSE}
  G.AlignWithMargins := True;
  G.Margins.SetBounds(S(4), S(0), S(8), S(4));
  {$ENDIF}
  Btns := TPanel.Create(Self);
  Btns.Parent := G;
  Btns.Align := alBottom;
  Btns.Height := S(38);
  Btns.BevelOuter := bvNone;
  fRemove := MakeButton(Btns, 'Remove...', S(6), S(110), RemoveClick);
  fInstall := MakeButton(Btns, 'Install / Update', S(122), S(140), InstallClick);
  fInstall.Hint := 'Builds the packages that are missing and rebuilds those whose port changed';
  fInstall.ShowHint := True;
  fDeps := TProjectPackageList.Create(Self);
  fDeps.Parent := G;
  fDeps.Align := alClient;
  fDeps.ViewStyle := vsReport;
  fDeps.ReadOnly := True;
  fDeps.RowSelect := True;
  fDeps.MultiSelect := True;
  fDeps.HideSelection := False;
  fDeps.OnSelectItem := SelectionChange;
  Col := fDeps.Columns.Add; Col.Caption := 'Package'; Col.Width := S(130);
  Col := fDeps.Columns.Add; Col.Caption := 'Available'; Col.Width := S(80);
  Col := fDeps.Columns.Add; Col.Caption := 'Installed'; Col.Width := S(80);
  Col := fDeps.Columns.Add; Col.Caption := 'Status'; Col.Width := S(110);

  // available packages (left)
  G := TGroupBox.Create(Self);
  G.Parent := Split;
  G.Align := alClient;
  G.Caption := 'Available packages';
  {$IFDEF FPC}
  G.BorderSpacing.Around := S(5);
  {$ELSE}
  G.AlignWithMargins := True;
  G.Margins.SetBounds(S(8), S(0), S(4), S(4));
  {$ENDIF}
  Btns := TPanel.Create(Self);
  Btns.Parent := G;
  Btns.Align := alTop;
  Btns.Height := S(34);
  Btns.BevelOuter := bvNone;
  Lbl := TLabel.Create(Self);
  Lbl.Parent := Btns;
  Lbl.Caption := '&Search:';
  Lbl.SetBounds(S(6), S(9), S(52), S(17));
  fSearch := TPackageSearchEdit.Create(Self);
  fSearch.Parent := Btns;
  fSearch.SetBounds(S(60), S(5), Btns.ClientWidth - S(180), S(23));
  fSearch.Anchors := [akLeft, akTop, akRight];
  fSearch.OnChange := SearchChange;
  fSearch.TextHint := 'name or description';
  Lbl.FocusControl := fSearch;
  fAdd := MakeButton(Btns, 'Add', Btns.ClientWidth - S(112), S(106), AddClick);
  fAdd.Top := S(3);
  fAdd.Anchors := [akTop, akRight];
  fAdd.Hint := 'Adds the selected packages to vcpkg.json and installs them';
  fAdd.ShowHint := True;
  fAvailable := TAvailablePackageList.Create(Self);
  fAvailable.Parent := G;
  fAvailable.Align := alClient;
  fAvailable.ViewStyle := vsReport;
  fAvailable.OwnerData := True;
  fAvailable.ReadOnly := True;
  fAvailable.RowSelect := True;
  fAvailable.MultiSelect := True;
  fAvailable.HideSelection := False;
  fAvailable.OnData := AvailableData;
  fAvailable.OnDblClick := AvailableDblClick;
  fAvailable.OnSelectItem := SelectionChange;
  Col := fAvailable.Columns.Add; Col.Caption := 'Package'; Col.Width := S(150);
  Col := fAvailable.Columns.Add; Col.Caption := 'Version'; Col.Width := S(90);
  Col := fAvailable.Columns.Add; Col.Caption := 'Description'; Col.Width := S(600);

  ActiveControl := fSearch;
  fStatus.Caption := 'Reading the package list...';
  UpdateButtons;
end;

{$IFDEF FPC}
type
  TPortLoader = class(TThread)
  private
    Owner: TPackagesForm;
    Ports: TArray<TVcpkgPort>;
    Root: String;
    procedure Deliver;
  protected
    procedure Execute; override;
  end;

procedure TPortLoader.Deliver;
begin
  if not Terminated and (ActivePackagesForm = Owner) then Owner.PortsLoaded(Ports);
end;

procedure TPortLoader.Execute;
begin
  try Ports := LoadVcpkgPorts(Root) except Ports := nil end;
  if not Terminated then Synchronize(Deliver);
end;

procedure TPackagesForm.LoadPortsInBackground;
var Loader: TPortLoader;
begin
  Loader := TPortLoader.Create(True);
  Loader.Owner := Self;
  Loader.Root := fRoot;
  fLoader := Loader;
  Loader.Start;
end;
{$ELSE}
procedure TPackagesForm.LoadPortsInBackground;
var
  Root: String;
  Me: TPackagesForm;
begin
  Root := fRoot;
  Me := Self;
  TThread.CreateAnonymousThread(
    procedure
    var
      Ports: TArray<TVcpkgPort>;
    begin
      try
        Ports := LoadVcpkgPorts(Root);
      except
        Ports := nil;
      end;
      TThread.Queue(nil,
        procedure
        begin
          if ActivePackagesForm = Me then
            Me.PortsLoaded(Ports);
        end);
    end).Start;
end;

{$ENDIF}

procedure TPackagesForm.PortsLoaded(const Ports: TArray<TVcpkgPort>);
var
  I: integer;
begin
  fPorts := Ports;
  fPortIndex.Clear;
  for I := 0 to High(fPorts) do
    fPortIndex.AddOrSetValue(fPorts[I].Name, I);
  if not Assigned(fRun) then
    fStatus.Caption := Format('%d packages available.', [Length(fPorts)]);
  ApplySearch;
  RefreshDeps;
end;

procedure TPackagesForm.ApplySearch;
var
  I: integer;
  Words: TArray<String>;
  W: String;
  Exact: integer;
  Match: boolean;
begin
  fShown.Clear;
  Words := Trim(LowerCase(fSearch.Text)).Split([' '], TStringSplitOptions.ExcludeEmpty);
  Exact := -1;
  for I := 0 to High(fPorts) do begin
    Match := True;
    for W in Words do
      if not ContainsText(fPorts[I].Name, W) and not ContainsText(fPorts[I].Description, W) then begin
        Match := False;
        Break;
      end;
    if Match then begin
      if (Length(Words) = 1) and SameText(fPorts[I].Name, Words[0]) then
        Exact := fShown.Count;
      fShown.Add(I);
    end;
  end;
  // the package named exactly as typed comes first
  if Exact > 0 then
    {$IFDEF FPC}
    begin
      I := fShown[Exact];
      fShown.Delete(Exact);
      fShown.Insert(0, I);
    end;
    {$ELSE}
    fShown.Move(Exact, 0);
    {$ENDIF}
  fAvailable.Items.Count := fShown.Count;
  fAvailable.ClearSelection;
  fAvailable.Invalidate;
  if fShown.Count > 0 then begin
    fAvailable.ItemIndex := 0;
    fAvailable.Items[0].Selected := True;
  end;
  UpdateButtons;
end;

procedure TPackagesForm.SearchChange(Sender: TObject);
begin
  ApplySearch;
end;

procedure TPackagesForm.AvailableData(Sender: TObject; Item: TListItem);
var
  P: TVcpkgPort;
begin
  if (Item.Index < 0) or (Item.Index >= fShown.Count) then
    Exit;
  P := fPorts[fShown[Item.Index]];
  Item.Caption := P.Name;
  Item.SubItems.Add(P.Version);
  Item.SubItems.Add(P.Description);
end;

procedure TPackagesForm.AvailableDblClick(Sender: TObject);
begin
  if fAdd.Enabled then
    AddClick(nil);
end;

procedure TPackagesForm.SelectionChange(Sender: TObject; Item: TListItem; Selected: Boolean);
begin
  UpdateButtons;
end;

function TPackagesForm.Deps: TArray<String>;
begin
  try
    Result := ReadManifestDeps(fManifest);
  except
    on E: Exception do begin
      Result := nil;
      fStatus.Caption := E.Message;
    end;
  end;
end;

procedure TPackagesForm.RefreshDeps;
var
  Installed: TDictionary<String, String>;
  D, Avail, Inst, Status: String;
  Item: TListItem;
  Sel: TStringList;
  I: integer;
begin
  Sel := TStringList.Create;
  Installed := ReadVcpkgInstalled(fInstallRoot, fTriplet);
  fDeps.Items.BeginUpdate;
  try
    for I := 0 to fDeps.Items.Count - 1 do
      if fDeps.Items[I].Selected then
        Sel.Add(fDeps.Items[I].Caption);
    fDeps.Items.Clear;
    for D in Deps do begin
      if fPortIndex.ContainsKey(D) then
        Avail := fPorts[fPortIndex[D]].Version
      else
        Avail := '';
      if not Installed.TryGetValue(D, Inst) then
        Inst := '';
      if (Length(fPorts) > 0) and (Avail = '') then
        Status := 'unknown package'
      else if Inst = '' then
        Status := 'not installed'
      else if (Avail <> '') and (Avail <> Inst) then
        Status := 'update available'
      else
        Status := 'installed';
      Item := fDeps.Items.Add;
      Item.Caption := D;
      Item.SubItems.Add(Avail);
      Item.SubItems.Add(Inst);
      Item.SubItems.Add(Status);
      Item.Selected := Sel.IndexOf(D) >= 0;
    end;
  finally
    fDeps.Items.EndUpdate;
    Installed.Free;
    Sel.Free;
  end;
  UpdateButtons;
end;

procedure TPackagesForm.UpdateButtons;
var
  Busy: boolean;
begin
  Busy := Assigned(fRun);
  fAdd.Enabled := not Busy and (fAvailable.SelCount > 0);
  fRemove.Enabled := not Busy and (fDeps.SelCount > 0);
  fInstall.Enabled := not Busy and (fDeps.Items.Count > 0);
  fStop.Enabled := Busy;
  fSearch.Enabled := True;
end;

procedure TPackagesForm.SetDeps(const Deps: TArray<String>);
begin
  WriteManifestDeps(fManifest, Deps);
  RefreshDeps;
end;

procedure TPackagesForm.AddClick(Sender: TObject);
var
  Current: TArray<String>;
  Added: TStringList;
  I: integer;
  Name: String;
begin
  Current := Deps;
  Added := TStringList.Create;
  try
    for I := 0 to fAvailable.Items.Count - 1 do
      if fAvailable.Items[I].Selected and (I < fShown.Count) then begin
        Name := fPorts[fShown[I]].Name;
        if not IsVcpkgPortName(Name) or (IndexText(Name, Current) >= 0) or (Added.IndexOf(Name) >= 0) then
          Continue;
        Added.Add(Name);
      end;
    if Added.Count = 0 then begin
      fStatus.Caption := 'The selected packages are already in vcpkg.json.';
      Exit;
    end;
    for Name in Added do
      Current := Current + [Name];
    try
      SetDeps(Current);
    except
      on E: Exception do begin
        MessageDlg(E.Message, mtError, [mbOK], 0);
        Exit;
      end;
    end;
    RunInstall('Adding ' + String.Join(', ', Added.ToStringArray));
  finally
    Added.Free;
  end;
end;

procedure TPackagesForm.RemoveClick(Sender: TObject);
var
  Current, Kept: TArray<String>;
  Removed: TStringList;
  D: String;
  I: integer;
begin
  Removed := TStringList.Create;
  try
    for I := 0 to fDeps.Items.Count - 1 do
      if fDeps.Items[I].Selected then
        Removed.Add(fDeps.Items[I].Caption);
    if Removed.Count = 0 then
      Exit;
    if MessageDlg('Remove ' + String.Join(', ', Removed.ToStringArray) + ' from vcpkg.json and uninstall ' +
      IfThen(Removed.Count = 1, 'it', 'them') + ' from ' + fInstallRoot + '?' + sLineBreak + sLineBreak +
      'Your source files are not changed: code that includes these packages will no longer build.',
      mtConfirmation, [mbYes, mbNo], 0, mbNo) <> mrYes then
      Exit;
    Current := Deps;
    Kept := nil;
    for D in Current do
      if Removed.IndexOf(D) < 0 then
        Kept := Kept + [D];
    try
      SetDeps(Kept);
    except
      on E: Exception do begin
        MessageDlg(E.Message, mtError, [mbOK], 0);
        Exit;
      end;
    end;
    RunInstall('Removing ' + String.Join(', ', Removed.ToStringArray));
  finally
    Removed.Free;
  end;
end;

procedure TPackagesForm.InstallClick(Sender: TObject);
begin
  RunInstall('Installing and updating');
end;

procedure TPackagesForm.RunInstall(const What: String);
var
  Cmd: String;
  {$IFNDEF FPC}
  Me: TPackagesForm;
  Started: Cardinal;
  {$ENDIF}
begin
  if Assigned(fRun) then
    Exit;
  Cmd := VcpkgInstallCommand(fRoot, fProject.Directory, fInstallRoot, fTriplet);
  fLog.Lines.Add('> ' + Cmd);
  fStatus.Caption := What + '... (the first build of a package can take minutes)';
  {$IFDEF FPC}
  fWhat := What;
  fStarted := GetTickCount64;
  fRun := TProcessRun.Create(Cmd, fProject.Directory, ExcludeTrailingPathDelimiter(fSet.BinDir[0]),
    ['VCPKG_DISABLE_METRICS=1'], LogLine, Installed);
  {$ELSE}
  Me := Self;
  Started := GetTickCount;
  fRun := TProcessRun.Create(Cmd, fProject.Directory, ExcludeTrailingPathDelimiter(fSet.BinDir[0]),
    ['VCPKG_DISABLE_METRICS=1'],
    procedure(const Line: String)
    begin
      if ActivePackagesForm = Me then
        Me.fLog.Lines.Add(Line);
    end,
    procedure(ExitCode: DWORD; Cancelled: Boolean)
    var
      Secs: integer;
    begin
      if ActivePackagesForm <> Me then
        Exit;
      Me.fRun := nil;
      Me.fPackagesChanged := True;
      Secs := (GetTickCount - Started) div 1000;
      if Cancelled then
        Me.fStatus.Caption := What + ': stopped. Install / Update finishes the job later.'
      else if ExitCode = 0 then begin
        VcpkgMarkInstalled(Me.fManifest, Me.fInstallRoot, Me.fRoot);
        Me.fStatus.Caption := Format('%s: done in %d s.', [What, Secs]);
      end else
        Me.fStatus.Caption := Format('%s: vcpkg failed (exit code %d); see its output above.', [What, integer(ExitCode)]);
      Me.fLog.Lines.Add(Me.fStatus.Caption);
      Me.fLog.Lines.Add('');
      Me.RefreshDeps;
      Me.UpdateButtons;
    end);
  {$ENDIF}
  UpdateButtons;
  fRun.Start;
end;

{$IFDEF FPC}
procedure TPackagesForm.LogLine(const Line: String);
begin
  if ActivePackagesForm = Self then fLog.Lines.Add(Line);
end;

procedure TPackagesForm.Installed(ExitCode: DWORD; Cancelled: Boolean);
begin
  fRun := nil;
  if ActivePackagesForm <> Self then Exit;
  fPackagesChanged := True;
  if Cancelled then fStatus.Caption := fWhat + ': stopped. Install / Update finishes the job later.'
  else if ExitCode = 0 then begin
    VcpkgMarkInstalled(fManifest, fInstallRoot, fRoot);
    fStatus.Caption := Format('%s: done in %d s.', [fWhat, (GetTickCount64 - fStarted) div 1000]);
  end else fStatus.Caption := Format('%s: vcpkg failed (exit code %d). See the output above.', [fWhat, ExitCode]);
  LogLine(fStatus.Caption);
  RefreshDeps;
  UpdateButtons;
  if fCloseAfter then ModalResult := mrOK;
end;
{$ENDIF}

procedure TPackagesForm.StopClick(Sender: TObject);
begin
  if Assigned(fRun) then begin
    fRun.Cancel;
    fStatus.Caption := 'Stopping vcpkg...';
  end;
end;

procedure TPackagesForm.CloseClick(Sender: TObject);
begin
  Close;
end;

procedure TPackagesForm.FormCloseQuery(Sender: TObject; var CanClose: Boolean);
begin
  CanClose := not Assigned(fRun);
  if not CanClose then
    if MessageDlg('vcpkg is still running. Stop it and close?', mtConfirmation, [mbYes, mbNo], 0, mbNo) = mrYes then begin
      // The completion callback can clear fRun in the modal message loop.
      CanClose := not Assigned(fRun);
      if not CanClose then begin
        fRun.Cancel;
        {$IFDEF FPC}
        fCloseAfter := True;
        {$ELSE}
        fRun := nil; // the thread ends by itself; its results are dropped
        CanClose := True;
        {$ENDIF}
      end;
    end;
  if CanClose then
    ModalResult := mrOk;
end;

end.
