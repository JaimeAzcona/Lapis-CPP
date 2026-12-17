// SPDX-License-Identifier: GPL-2.0-or-later
unit LclPythonDebug;
{$mode delphi}{$H+}
interface
uses Classes, SysUtils, Controls, ComCtrls, StdCtrls, ExtCtrls, Contnrs, fpjson,
  DapProtocol, PythonDebugRunner, PythonDebugModel, PythonEnvironment, PythonDebugInspection;

type
  TPythonVariableNode = class
    Reference, Offset: Integer;
    Loaded, More: Boolean;
    Cached: TJSONArray;
    CacheOwner: TPythonVariableNode;
    destructor Destroy; override;
  end;
  TPythonDebugger = class
  private
    FPanel, FInspectPanel: TTabSheet;
    FThreads: TComboBox;
    FStack, FWatches: TListBox;
    FVariables: TTreeView;
    FInspect: TPythonInspection;
    FCapabilities: TPythonCapabilities;
    FFrames: array of TPythonDebugFrame;
    FNodeData: TObjectList;
    FWatchExpressions: TStringList;
    FInspectStatus: TLabel;
    FSelecting, FExceptionPending, FRaised: Boolean;
    FStoppedReason, FClosingLog: String;
    FWatchRevision: Integer;
    FRunner: TPythonDebugRunner;
    FStores, FOwners, FRequests: TStringList;
    FPoints: TPythonPoints;
    FConfig, FOutput: String;
    FHandshake, FInitialize, FConfigured, FSupportsDone, FUncaught,
      FExited, FResumePending, FDirty: Boolean;
    FThread, FNextPointRequest: Integer;
    FPauseDeadline: QWord;
    procedure PauseFailed(const Text: String);
    procedure ClearInspection;
    procedure InvalidateInspection;
    procedure RequestTimeout(const P: TDapPending);
    procedure InspectionFailed(const P: TDapPending; const Diagnostic, EvaluationStatus: String);
    function PendingVariable(Reference, Offset: Integer): TTreeNode;
    procedure RequestInspection;
    procedure InspectReply(O: TJSONObject; const P: TDapPending);
    procedure InspectSend(const Command: String; Args: TJSONObject; const Kind: String; Ref: Integer = 0; Offset: Integer = 0);
    procedure ThreadSelected(Sender: TObject);
    procedure FrameSelected(Sender: TObject);
    procedure WatchSelected(Sender: TObject);
    procedure VariableExpanding(Sender: TObject; Node: TTreeNode; var AllowExpansion: Boolean);
    procedure SelectFrame(Index: Integer);
    procedure Navigate(const Frame: TPythonDebugFrame);
    procedure AddVariableNode(Parent: TTreeNode; const Caption: String; Ref, Offset: Integer; More: Boolean);
    procedure ShowVariables(Node: TTreeNode; Values: TJSONArray; Offset: Integer; Cache: TPythonVariableNode);
    procedure RefreshWatch(Index: Integer; const Value: String);
    procedure Diagnostic(const Text: String);
  private
    FLog: TMemo;
    FStatus: TLabel;
    FTimer: TTimer;
    function Store(const Root: String): TPythonPoints;
    function Owner(const Path: String): TPythonPoints;
    function BoundOwner(const Path: String): TPythonPoints;
    procedure Log(const Text: String);
    procedure Tick(Sender: TObject);
    procedure Message(O: TJSONObject);
    procedure Reply(O: TJSONObject; const P: TDapPending);
    procedure Event(const Name: String; Body: TJSONObject);
    procedure Configure;
    procedure SendPoints(const Path: String);
    procedure PointsReply(const Tag: String; Response: TJSONObject);
    procedure Attach;
    procedure UpdateEditors;
    function GetState: TDapState;
    function GetRoot: String;
    function GetBreakpointRoot: String;
  public
    constructor Create(Bottom: TPageControl; const Config: String);
    destructor Destroy; override;
    procedure Start(const Settings: TPythonSettings; const Script, Dir, Kit: String; Capture: Boolean;
      const BreakpointRoot: String);
    procedure Stop;
    procedure ReportError(const Text: String);
    procedure Action(Id: Integer);
    function CanAction(Id: Integer): Boolean;
    function InspectionReady: Boolean;
    procedure SelectInspectionFrame(Index: Integer);
    procedure Evaluate(const Expression: String; Watch: Boolean);
    procedure Bind(const Path, Root: String);
    procedure Toggle(const Path: String; Line: Integer);
    function Point(const Path: String; Line: Integer): TPythonPoint;
    function Execution(const Path: String; Line: Integer): Boolean;
    procedure Edited(const Path: String; Line, Column, Delta: Integer);
    procedure Saved(const Path: String);
    procedure Reloaded(const Path: String);
    function Active: Boolean;
    property Variables: TTreeView read FVariables;
    property Stack: TListBox read FStack;
    property Watches: TListBox read FWatches;
    property Raised: Boolean read FRaised;
    property State: TDapState read GetState;
    property Root: String read GetRoot;
    property BreakpointRoot: String read GetBreakpointRoot;
    property Output: String read FOutput;
  end;

implementation
uses Windows, LclMain, PythonPackages, Dialogs, StrUtils;

type
  TPendingBreakpoints = class(TList)
    Path: String;
    Superseded: Boolean;
  end;

destructor TPythonVariableNode.Destroy;
begin
  Cached.Free;
  inherited;
end;

constructor TPythonDebugger.Create(Bottom: TPageControl; const Config: String);
var Previous: TTabSheet;
begin
  inherited Create;
  FConfig := Config;
  FInspect := TPythonInspection.Create;
  FNodeData := TObjectList.Create(True);
  FWatchExpressions := TStringList.Create;
  FStores := TStringList.Create;
  FStores.CaseSensitive := False;
  FStores.OwnsObjects := True;
  FOwners := TStringList.Create;
  FOwners.CaseSensitive := False;
  FRequests := TStringList.Create;
  FRequests.CaseSensitive := False;
  FRequests.OwnsObjects := True;
  Previous := Bottom.ActivePage;
  FPanel := TTabSheet.Create(Bottom);
  FPanel.Caption := 'Python Debug';
  FPanel.PageControl := Bottom;
  Bottom.ActivePage := Previous;
  FStatus := TLabel.Create(FPanel);
  FStatus.Parent := FPanel; FStatus.Align := alTop; FStatus.Caption := 'Idle';
  FLog := TMemo.Create(FPanel);
  FLog.Parent := FPanel; FLog.Align := alClient; FLog.ScrollBars := ssAutoBoth;
  FLog.WordWrap := False; FLog.ReadOnly := True;
  FInspectPanel := TTabSheet.Create(Bottom);
  FInspectPanel.Caption := 'Python Inspection';
  FInspectPanel.PageControl := Bottom;
  FInspectStatus := TLabel.Create(FInspectPanel);
  FInspectStatus.Parent := FInspectPanel; FInspectStatus.Align := alTop;
  FInspectStatus.Caption := 'No paused frame';
  FThreads := TComboBox.Create(FInspectPanel);
  FThreads.Parent := FInspectPanel; FThreads.Align := alTop;
  FThreads.Style := csDropDownList; FThreads.OnChange := ThreadSelected;
  FStack := TListBox.Create(FInspectPanel);
  FStack.Parent := FInspectPanel; FStack.Align := alLeft; FStack.Width := 230;
  FStack.OnClick := FrameSelected;
  FWatches := TListBox.Create(FInspectPanel);
  FWatches.Parent := FInspectPanel; FWatches.Align := alBottom; FWatches.Height := 65;
  FWatches.OnClick := WatchSelected;
  FVariables := TTreeView.Create(FInspectPanel);
  FVariables.Parent := FInspectPanel; FVariables.Align := alClient;
  FVariables.OnExpanding := VariableExpanding;
  Bottom.ActivePage := Previous;
  FTimer := TTimer.Create(nil);
  FTimer.Enabled := False; FTimer.Interval := 25; FTimer.OnTimer := Tick;
end;

destructor TPythonDebugger.Destroy;
begin
  FTimer.Free;
  FRunner.Free;
  FNodeData.Free;
  FWatchExpressions.Free;
  FInspect.Free;
  FInspectPanel.Free;
  FRequests.Free;
  FOwners.Free;
  FStores.Free;
  FPanel.Free;
  inherited;
end;

function TPythonDebugger.Active: Boolean;
begin Result := Assigned(FRunner) end;

function TPythonDebugger.GetState: TDapState;
begin
  if Active then Result := FRunner.Session.State else Result := dsEnded;
end;

function TPythonDebugger.GetRoot: String;
begin
  if Active then Result := FRunner.Root else Result := '';
end;

function TPythonDebugger.GetBreakpointRoot: String;
begin
  if Active then Result := FPoints.Root else Result := '';
end;

procedure TPythonDebugger.Log(const Text: String);
begin
  FOutput := AppendBoundedOutput(FOutput,DisplayValue(RedactPackageOutput(Text))+LineEnding);
  FDirty := True;
end;

function TPythonDebugger.Store(const Root: String): TPythonPoints;
var I: Integer;
begin
  I := FStores.IndexOf(Root);
  if I<0 then I := FStores.AddObject(Root,TPythonPoints.Create(FConfig,Root));
  Result := TPythonPoints(FStores.Objects[I]);
end;

procedure TPythonDebugger.Bind(const Path, Root: String);
var I: Integer;
begin
  if (Path='') or not InDebugRoot(Root,Path) then Exit;
  I := FOwners.IndexOf(Path);
  if I<0 then I := FOwners.Add(Path);
  FOwners.Objects[I] := Store(Root);
end;

function TPythonDebugger.Owner(const Path: String): TPythonPoints;
begin
  if InDebugRoot(Root,Path) then Exit(FPoints);
  Result := BoundOwner(Path);
end;

function TPythonDebugger.BoundOwner(const Path: String): TPythonPoints;
var I: Integer;
begin
  Result := nil;
  I := FOwners.IndexOf(Path);
  if I>=0 then Result := TPythonPoints(FOwners.Objects[I]);
end;

function TPythonDebugger.Point(const Path: String; Line: Integer): TPythonPoint;
var Points: TPythonPoints;
begin
  Points := Owner(Path);
  if Assigned(Points) then Result := Points.Find(Path,Line) else Result := nil;
end;

function TPythonDebugger.Execution(const Path: String; Line: Integer): Boolean;
var F: TPythonDebugFrame; L: Integer;
begin
  Result := False;
  if (State<>dsStopped) or (FInspect.Frame=0) then Exit;
  for F in FFrames do if (F.Id=FInspect.Frame) and SameFileName(F.Path,Path) then begin
    L := F.Line;
    if Assigned(FPoints) then L := FPoints.CurrentLine(Path,L);
    Exit(L=Line);
  end;
end;

procedure TPythonDebugger.UpdateEditors;
var I: Integer;
begin
  for I := 0 to MainForm.EditorPageControlLeft.PageCount-1 do
    MainForm.EditorPageControlLeft.Pages[I].Invalidate;
end;

procedure TPythonDebugger.Toggle(const Path: String; Line: Integer);
var Points: TPythonPoints;
begin
  Points := Owner(Path);
  if not Assigned(Points) then Exit;
  try
    Points.Toggle(Path,Line);
    if FConfigured and (FPoints=Points) and (State in [dsConfiguring,dsRunning,dsStopped]) then SendPoints(Path);
    UpdateEditors;
  except on E: Exception do MainForm.Statusbar.SimpleText := E.Message end;
end;

procedure TPythonDebugger.Edited(const Path: String; Line, Column, Delta: Integer);
var Points, Bound: TPythonPoints;
begin
  Points := Owner(Path); Bound := BoundOwner(Path);
  if Assigned(Points) then Points.Edit(Path,Line,Column,Delta);
  if Assigned(Bound) and (Bound<>Points) then Bound.Edit(Path,Line,Column,Delta);
end;

procedure TPythonDebugger.Saved(const Path: String);
var Points, Bound: TPythonPoints;
begin
  Points := Owner(Path); Bound := BoundOwner(Path);
  try
    if Assigned(Points) then Points.SaveFile(Path);
    if Assigned(Bound) and (Bound<>Points) then Bound.SaveFile(Path);
  except on E: Exception do MainForm.Statusbar.SimpleText := E.Message end;
end;

procedure TPythonDebugger.Reloaded(const Path: String);
var Points, Bound: TPythonPoints;
begin
  Points := Owner(Path); Bound := BoundOwner(Path);
  if Assigned(Points) then Points.ReloadFile(Path);
  if Assigned(Bound) and (Bound<>Points) then Bound.ReloadFile(Path);
  if Assigned(Points) then UpdateEditors;
end;

procedure TPythonDebugger.Start(const Settings: TPythonSettings; const Script, Dir, Kit: String; Capture: Boolean;
      const BreakpointRoot: String);
begin
  if Active then Exit;
  FPoints := Store(BreakpointRoot);
  FPoints.Reset;
  FHandshake := False; FInitialize := False; FConfigured := False;
  FSupportsDone := False; FUncaught := False; FExited := False;
  FResumePending := False; FPauseDeadline := 0; FThread := 0; FRequests.Clear;
  FNextPointRequest := 0;
  FExceptionPending := False; FRaised := False; FClosingLog := ''; FWatchRevision := 0;
  FCapabilities := Default(TPythonCapabilities); FWatchExpressions.Clear;
  ClearInspection;
  FPanel.PageControl.ActivePage := FPanel;
  FOutput := ''; FLog.Clear;
  FRunner := TPythonDebugRunner.Create(Settings,Script,Dir,Kit,Capture,Message,Diagnostic);
  FRunner.OnTimeout := RequestTimeout;
  Log('Starting '+Script+' with '+FRunner.Exe);
  FStatus.Caption := 'Starting debugger...';
  FTimer.Enabled := True;
  FRunner.Send('initialize',TJSONObject.Create(['adapterID','debugpy','clientID','lapis',
    'pathFormat','path','linesStartAt1',True,'columnsStartAt1',True,
    'supportsRunInTerminalRequest',False,'supportsVariablePaging',True]));
  MainForm.UpdateLanguageCommands;
end;

procedure TPythonDebugger.ReportError(const Text: String);
begin
  Log(Text);
  FLog.Text := FOutput;
  FDirty := False;
  FStatus.Caption := 'Debug launch failed';
  FPanel.PageControl.ActivePage := FPanel;
end;

procedure TPythonDebugger.Stop;
begin
  if not Active then Exit;
  ClearInspection;
  FStatus.Caption := 'Stopping...';
  FRunner.Stop;
  MainForm.UpdateLanguageCommands;
end;

procedure TPythonDebugger.Tick(Sender: TObject);
var Closing: Boolean;
begin
  FTimer.Enabled := False;
  try
    Closing := State=dsClosing;
    if FRunner.Poll then begin
      if FClosingLog<>'' then begin
        if FilterDisconnectDiagnostics(FClosingLog)<>'' then Log(FilterDisconnectDiagnostics(FClosingLog));
        FClosingLog := '';
      end;
      ClearInspection;
      if not FExited and not Closing then Log('Python debugger closed.');
      FreeAndNil(FRunner);
      FPoints.ClearVerification; FPoints := nil;
      FRequests.Clear;
      UpdateEditors;
      FStatus.Caption := 'Ended';
      MainForm.UpdateLanguageCommands;
    end;
    if (State=dsRunning) and (FPauseDeadline<>0) and (GetTickCount64>=FPauseDeadline) then
      PauseFailed('Pause timed out waiting for the program to stop.');
    if FDirty then begin
      FLog.Text := FOutput; FLog.SelStart := Length(FLog.Text); FDirty := False;
    end;
  finally FTimer.Enabled := Active end;
end;

procedure TPythonDebugger.Attach;
begin
  if not (FHandshake and FInitialize) then Exit;
  if State<>dsStarting then raise EDapError.Create('Duplicate adapter handshake.');
  FRunner.Session.Transition(dsConfiguring,GetTickCount64);
  FRunner.Send('attach',TJSONObject.Create(['connect',TJSONObject.Create,
    'subProcess',False,'justMyCode',True,'redirectOutput',False]));
end;

procedure TPythonDebugger.SendPoints(const Path: String);
var I: Integer; Pending: TPendingBreakpoints; Tag: String;
begin
  if not InDebugRoot(Root,Path) then Exit;
  Inc(FNextPointRequest);
  Tag := IntToStr(FNextPointRequest);
  Pending := TPendingBreakpoints.Create;
  Pending.Path := Path;
  I := FRequests.AddObject(Tag,Pending);
  try
    FRunner.Send('setBreakpoints',FPoints.Request(Path,Pending),Tag);
  except
    FRequests.Delete(I);
    raise;
  end;
end;

procedure TPythonDebugger.PointsReply(const Tag: String; Response: TJSONObject);
var I, J, Unverified: Integer; Pending, Older: TPendingBreakpoints; Path, ErrorText: String;
begin
  I := FRequests.IndexOf(Tag);
  if I<0 then Exit;
  Pending := TPendingBreakpoints(FRequests.Objects[I]);
  Path := Pending.Path;
  try
    if Pending.Superseded then Exit;
    if not Response.Get('success',False) then begin
      ErrorText := 'Breakpoint update failed for '+Path+'. Saved changes may differ from active breakpoints.';
      Log(ErrorText+' '+Response.Get('message','Adapter rejected the request.'));
      MainForm.Statusbar.SimpleText := ErrorText;
      Exit;
    end;
    // Only acceptance supersedes earlier replies and replaces confirmed adapter IDs.
    for J := 0 to I-1 do begin
      Older := TPendingBreakpoints(FRequests.Objects[J]);
      if SameFileName(Older.Path,Path) then Older.Superseded := True;
    end;
    Unverified := FPoints.Verify(Path,DapArray(DapObject(Response.Find('body')).Find('breakpoints')),Pending);
    if Unverified>0 then Log(IntToStr(Unverified)+' unverified breakpoint(s) in '+Path);
    UpdateEditors;
  finally FRequests.Delete(I) end;
end;

procedure TPythonDebugger.Configure;
var L: TStringList; Path: String; A: TJSONArray;
begin
  if (State<>dsConfiguring) or FConfigured then raise EDapError.Create('Unexpected DAP initialization.');
  FConfigured := True;
  L := TStringList.Create;
  try
    FPoints.Paths(L);
    for Path in L do SendPoints(Path);
  finally L.Free end;
  if FUncaught then begin
    A := TJSONArray.Create; A.Add('uncaught');
    FRunner.Send('setExceptionBreakpoints',TJSONObject.Create(['filters',A]));
  end;
  if FSupportsDone then FRunner.Send('configurationDone');
end;

procedure TPythonDebugger.Message(O: TJSONObject);
var P: TDapPending; Body: TJSONData;
begin
  if O.Get('type','')='event' then begin
    Body := O.Find('body');
    if Body is TJSONObject then Event(O.Get('event',''),TJSONObject(Body))
    else Event(O.Get('event',''),nil);
  end else if FRunner.Session.Resolve(O,P) then Reply(O,P);
end;

procedure TPythonDebugger.Event(const Name: String; Body: TJSONObject);
var S: String; Point: TJSONObject;
begin
  if Name='initialized' then Configure
  else if Name='lapisAdapter' then begin
    S := DapObject(Body).Get('build','');
    CheckDebugpy(Body.Get('version',''),Body.Get('contract',''),S);
    Log('debugpy '+DebugpyVersion+' / '+S+' build');
    FHandshake := True; Attach;
  end else if Name='output' then begin
    if Assigned(Body) and (Body.Get('category','')<>'telemetry') then Log(Body.Get('output',''));
  end else if Name='breakpoint' then begin
    if Assigned(Body) and (Body.Get('reason','')='changed') and
      (Body.Find('breakpoint') is TJSONObject) then begin
      Point := Body.Objects['breakpoint'];
      if Point.Find('source') is TJSONObject then begin
        S := Point.Objects['source'].Get('path','');
        if InDebugRoot(Root,S) and FPoints.ChangeVerification(S,Point) then UpdateEditors;
      end;
    end;
  end else if Name='stopped' then begin
    FResumePending := False;
    FPauseDeadline := 0;
    FRunner.Session.Discard(drPause);
    ClearInspection;
    FStoppedReason := DapObject(Body).Get('reason','stop');
    FRunner.Session.Transition(dsStopped,GetTickCount64);
    FThread := DapObject(Body).Get('threadId',0);
    FStatus.Caption := 'Paused ('+Body.Get('reason','stop')+')';
    Log(FStatus.Caption);
    FInspectPanel.PageControl.ActivePage := FInspectPanel;
    RequestInspection;
    MainForm.UpdateLanguageCommands;
  end else if Name='continued' then begin
    FResumePending := False;
    FPauseDeadline := 0;
    FRunner.Session.Discard(drPause);
    ClearInspection;
    if State<>dsRunning then FRunner.Session.Transition(dsRunning,GetTickCount64);
    FStatus.Caption := 'Running';
    MainForm.UpdateLanguageCommands;
  end else if Name='exited' then begin
    FExited := True;
    Log('Program exited with code '+IntToStr(DapObject(Body).Get('exitCode',-1))+'.');
  end else if Name='terminated' then FStatus.Caption := 'Finishing...';
end;

procedure TPythonDebugger.Reply(O: TJSONObject; const P: TDapPending);
var B: TJSONObject; A: TJSONArray; I: Integer;
begin
  if P.Tag='pause-thread' then begin
    if O.Get('success',False) then begin
      A := DapArray(DapObject(O.Find('body')).Find('threads'));
      if A.Count>0 then FRunner.Send('pause',TJSONObject.Create(['threadId',DapObject(A[0]).Get('id',0)]),
        'pause-result',drPause)
      else PauseFailed('No Python thread to pause.');
    end else PauseFailed('Pause failed. '+O.Get('message','Adapter rejected the request.'));
    Exit;
  end;
  if P.Tag='pause-result' then begin
    if O.Get('success',False) then FPauseDeadline := GetTickCount64+DapRequestMS
    else PauseFailed('Pause failed. '+O.Get('message','Adapter rejected the request.'));
    Exit;
  end;
  if P.Tag='raised-toggle' then begin
    FExceptionPending := False;
    if O.Get('success',False) then begin
      FRaised := not FRaised; MainForm.UpdateLanguageCommands;
    end else Log('Exception filter failed. '+O.Get('message','Adapter rejected the request.'));
    MainForm.UpdateLanguageCommands; Exit;
  end;
  if StartsStr('inspect:',P.Tag) then begin
    if O.Get('success',False) then InspectReply(O,P)
    else InspectionFailed(P,P.Command+' failed. '+O.Get('message','Adapter rejected the request.'),
      '<evaluation failed>');
    Exit;
  end;
  if P.Command='setBreakpoints' then begin
    PointsReply(P.Tag,O);
    Exit;
  end;
  if not O.Get('success',False) then begin
    Log(P.Command+' failed. '+O.Get('message','Adapter rejected the request.'));
    FResumePending := False;
    if (State=dsStopped) and ((P.Command='continue') or (P.Command='next') or
      (P.Command='stepIn') or (P.Command='stepOut')) then RequestInspection;
    if (P.Command='initialize') or (P.Command='attach') or
      (P.Command='configurationDone') then Stop;
    MainForm.UpdateLanguageCommands;
    Exit;
  end;
  if P.Command='initialize' then begin
    B := DapObject(O.Find('body'));
    FSupportsDone := B.Get('supportsConfigurationDoneRequest',False);
    FCapabilities.ReadFrom(B);
    if B.Find('exceptionBreakpointFilters') is TJSONArray then begin
      A := B.Arrays['exceptionBreakpointFilters'];
      for I := 0 to A.Count-1 do
        if DapObject(A[I]).Get('filter','')='uncaught' then FUncaught := True;
    end;
    FInitialize := True; Attach;
  end else if P.Command='attach' then begin
    if State=dsConfiguring then begin
      FRunner.Session.Transition(dsRunning,GetTickCount64);
      FStatus.Caption := 'Running'; MainForm.UpdateLanguageCommands;
    end;
  end else if ((P.Command='continue') or (P.Command='next') or
    (P.Command='stepIn') or (P.Command='stepOut')) and (State=dsStopped) and
    (P.Epoch=FRunner.Session.Epoch) then Event('continued',nil);
end;

procedure TPythonDebugger.Diagnostic(const Text: String);
begin
  if (State=dsClosing) and (Text<>'Debug session stopped.') and
    not StartsStr('Debug session failed.',Text) then
    FClosingLog := AppendBoundedOutput(FClosingLog,Text+LineEnding)
  else Log(Text);
end;

procedure TPythonDebugger.InvalidateInspection;
begin
  FInspect.Invalidate;
  if Active then FRunner.Session.Discard(drInspection);
end;

procedure TPythonDebugger.ClearInspection;
begin
  InvalidateInspection;
  FSelecting := True;
  try
    FThreads.Clear; FStack.Clear; FVariables.Items.Clear; FNodeData.Clear;
    SetLength(FFrames,0);
    FInspectStatus.Caption := 'No paused frame';
    FWatches.Items.BeginUpdate;
    try
      FWatches.Clear;
      while FWatches.Items.Count<FWatchExpressions.Count do
        FWatches.Items.Add(FWatchExpressions[FWatches.Items.Count]+' = <not evaluated>');
    finally FWatches.Items.EndUpdate end;
  finally FSelecting := False end;
  UpdateEditors;
end;

procedure TPythonDebugger.InspectSend(const Command: String; Args: TJSONObject; const Kind: String; Ref, Offset: Integer);
begin
  FRunner.Send(Command,Args,'inspect:'+IntToStr(FInspect.Generation)+':'+Kind+':'+IntToStr(Ref)+':'+IntToStr(Offset),drInspection);
end;

procedure TPythonDebugger.RequestInspection;
begin
  if State<>dsStopped then Exit;
  FInspectStatus.Caption := 'Loading threads...';
  InspectSend('threads',nil,'threads');
end;

procedure TPythonDebugger.ThreadSelected(Sender: TObject);
begin
  if FSelecting or (State<>dsStopped) or (FThreads.ItemIndex<0) then Exit;
  FThread := PtrInt(FThreads.Items.Objects[FThreads.ItemIndex]);
  InvalidateInspection;
  FVariables.Items.Clear; FNodeData.Clear; FStack.Clear; SetLength(FFrames,0);
  InspectSend('stackTrace',TJSONObject.Create(['threadId',FThread]),'stack');
end;

procedure TPythonDebugger.Navigate(const Frame: TPythonDebugFrame);
var L: Integer;
begin
  if not Active or not InDebugRoot(Root,Frame.Path) or not FileExists(Frame.Path) then Exit;
  L := Frame.Line;
  if Assigned(FPoints) then L := FPoints.CurrentLine(Frame.Path,L);
  MainForm.OpenFile(Frame.Path);
  if Assigned(MainForm.Editor) then MainForm.Editor.SetLspCaret(L-1,0);
end;

procedure TPythonDebugger.SelectFrame(Index: Integer);
begin
  if (State<>dsStopped) or (Index<0) or (Index>=Length(FFrames)) then Exit;
  FRunner.Session.Discard(drInspection);
  FInspect.SelectFrame(FFrames[Index].Id,FThread);
  FVariables.Items.Clear; FNodeData.Clear;
  FWatches.Items.BeginUpdate;
  try
    for Index := 0 to FWatchExpressions.Count-1 do RefreshWatch(Index,'<not evaluated>');
  finally FWatches.Items.EndUpdate end;
end;

function TPythonDebugger.InspectionReady: Boolean;
begin Result := (State=dsStopped) and (FInspect.Frame>0) end;

procedure TPythonDebugger.SelectInspectionFrame(Index: Integer);
begin
  if (Index<0) or (Index>=FStack.Items.Count) then Exit;
  FStack.ItemIndex := Index;
  FrameSelected(nil);
end;

procedure TPythonDebugger.WatchSelected(Sender: TObject);
begin
  MainForm.UpdateLanguageCommands;
end;

procedure TPythonDebugger.FrameSelected(Sender: TObject);
var I: Integer;
begin
  if FSelecting then Exit;
  I := FStack.ItemIndex;
  if (I<0) or (I>=Length(FFrames)) or (State<>dsStopped) then Exit;
  // SelectFrame invalidates all outstanding scope and variable requests.
  SelectFrame(I);
  Navigate(FFrames[I]);
  UpdateEditors;
  InspectSend('scopes',TJSONObject.Create(['frameId',FInspect.Frame]),'scopes');
  MainForm.UpdateLanguageCommands;
end;

procedure TPythonDebugger.AddVariableNode(Parent: TTreeNode; const Caption: String; Ref, Offset: Integer; More: Boolean);
var N: TTreeNode; D: TPythonVariableNode;
begin
  N := FVariables.Items.AddChild(Parent,Caption);
  if Ref<=0 then Exit;
  D := TPythonVariableNode.Create;
  D.Reference := Ref; D.Offset := Offset; D.More := More;
  FNodeData.Add(D); N.Data := D;
  FVariables.Items.AddChild(N,'...');
end;

procedure TPythonDebugger.VariableExpanding(Sender: TObject; Node: TTreeNode; var AllowExpansion: Boolean);
var D: TPythonVariableNode;
begin
  if (State<>dsStopped) or not Assigned(Node.Data) then Exit;
  D := TPythonVariableNode(Node.Data);
  if D.Loaded then Exit;
  D.Loaded := True;
  if Assigned(D.CacheOwner) then begin
    ShowVariables(Node,D.CacheOwner.Cached,D.Offset,D.CacheOwner);
    Exit;
  end;
  if FCapabilities.VariablePaging then
    InspectSend('variables',TJSONObject.Create(['variablesReference',D.Reference,
      'start',D.Offset,'count',PythonVariablePage]),'variables',D.Reference,D.Offset)
  else
    InspectSend('variables',TJSONObject.Create(['variablesReference',D.Reference]),'variables',D.Reference,0);
end;

procedure TPythonDebugger.ShowVariables(Node: TTreeNode; Values: TJSONArray; Offset: Integer; Cache: TPythonVariableNode);
var I, Last: Integer; V: TJSONObject; MoreNode: TTreeNode; D: TPythonVariableNode;
begin
  Node.DeleteChildren;
  Last := Offset+PythonVariablePage;
  if Last>Values.Count then Last := Values.Count;
  for I := Offset to Last-1 do begin
    V := DapObject(Values[I]);
    AddVariableNode(Node,V.Get('name','?')+' = '+PythonDisplayValue(V.Get('value','')),
      V.Get('variablesReference',0),0,False);
  end;
  if (Last<Values.Count) or (Assigned(Cache)=False) then begin
    if Assigned(Cache) then begin
      if Last>=Values.Count then Exit;
      AddVariableNode(Node,'More...',Cache.Reference,Last,True);
    end else if FCapabilities.VariablePaging and (Values.Count=PythonVariablePage) then
      AddVariableNode(Node,'More...',TPythonVariableNode(Node.Data).Reference,TPythonVariableNode(Node.Data).Offset+Values.Count,True)
    else Exit;
    MoreNode := Node.GetLastChild;
    if Assigned(Cache) then begin
      D := TPythonVariableNode(MoreNode.Data);
      D.CacheOwner := Cache;
    end;
  end;
end;

procedure TPythonDebugger.RefreshWatch(Index: Integer; const Value: String);
begin
  if (Index<0) or (Index>=FWatchExpressions.Count) then Exit;
  while FWatches.Items.Count<=Index do FWatches.Items.Add('');
  FWatches.Items[Index] := FWatchExpressions[Index]+' = '+PythonDisplayValue(Value);
end;

function TPythonDebugger.PendingVariable(Reference, Offset: Integer): TTreeNode;
var T: TTreeNode; D: TPythonVariableNode;
begin
  T := FVariables.Items.GetFirstNode;
  while Assigned(T) do begin
    if Assigned(T.Data) then begin
      D := TPythonVariableNode(T.Data);
      if D.Loaded and (D.Reference=Reference) and (D.Offset=Offset) and
        Assigned(T.GetFirstChild) and (T.GetFirstChild.Text='...') then Exit(T);
    end;
    T := T.GetNext;
  end;
  Result := nil;
end;

procedure TPythonDebugger.PauseFailed(const Text: String);
begin
  FPauseDeadline := 0;
  FResumePending := False;
  Log(Text);
  MainForm.UpdateLanguageCommands;
end;

procedure TPythonDebugger.RequestTimeout(const P: TDapPending);
begin
  if P.Kind=drPause then PauseFailed(P.Command+' timed out while requesting Pause.')
  else InspectionFailed(P,P.Command+' timed out.','<evaluation timed out>');
end;

procedure TPythonDebugger.InspectionFailed(const P: TDapPending; const Diagnostic, EvaluationStatus: String);
var Ref, Offset: Integer; Node: TTreeNode;
begin
  if (State<>dsStopped) or not StartsStr('inspect:'+IntToStr(FInspect.Generation)+':',P.Tag) then Exit;
  Log(Diagnostic);
  Ref := StrToIntDef(ExtractWord(4,P.Tag,[':']),0);
  Offset := StrToIntDef(ExtractWord(5,P.Tag,[':']),0);
  if P.Command='evaluate' then begin
    if (Ref>0) and (Offset=FWatchRevision) then RefreshWatch(Ref-1,EvaluationStatus);
  end else if P.Command='variables' then begin
    Node := PendingVariable(Ref,Offset);
    if Assigned(Node) then begin
      TPythonVariableNode(Node.Data).Loaded := False;
      Node.Collapse(False);
    end;
  end else FInspectStatus.Caption := Diagnostic;
end;

procedure TPythonDebugger.InspectReply(O: TJSONObject; const P: TDapPending);
var Parts: TStringList; B,V: TJSONObject; A: TJSONArray; I,N,Ref,Offset,Best: Integer;
  Kind, Caption: String; Node: TTreeNode;
begin
  Parts := TStringList.Create;
  try
    Parts.StrictDelimiter := True; Parts.Delimiter := ':'; Parts.DelimitedText := P.Tag;
    if (Parts.Count<>5) or (StrToIntDef(Parts[1],-1)<>FInspect.Generation) or (State<>dsStopped) then Exit;
    Kind := Parts[2]; Ref := StrToIntDef(Parts[3],0); Offset := StrToIntDef(Parts[4],0);
    B := DapObject(O.Find('body'));
    if Kind='threads' then begin
      A := DapArray(B.Find('threads')); FSelecting := True;
      try
        FThreads.Clear;
        for I := 0 to A.Count-1 do begin
          V := DapObject(A[I]); N := V.Get('id',0);
          FThreads.Items.AddObject(V.Get('name','Thread '+IntToStr(N)),TObject(PtrInt(N)));
          if N=FThread then FThreads.ItemIndex := I;
        end;
        if (FThreads.ItemIndex<0) and (FThreads.Items.Count>0) then FThreads.ItemIndex := 0;
      finally FSelecting := False end;
      ThreadSelected(nil);
    end else if Kind='stack' then begin
      A := DapArray(B.Find('stackFrames')); SetLength(FFrames,A.Count);
      FSelecting := True; Best := -1;
      try
        FStack.Clear;
        for I := 0 to A.Count-1 do begin
          V := DapObject(A[I]); FFrames[I].Id := V.Get('id',0); FFrames[I].Line := V.Get('line',1);
          FFrames[I].Path := '';
          if V.Find('source') is TJSONObject then FFrames[I].Path := V.Objects['source'].Get('path','');
          Caption := V.Get('name','<frame>')+'  '+ExtractFileName(FFrames[I].Path)+':'+IntToStr(FFrames[I].Line);
          FStack.Items.Add(Caption);
          if (Best<0) and InDebugRoot(Root,FFrames[I].Path) then Best := I;
        end;
        if (Best<0) and (A.Count>0) then Best := 0;
        FStack.ItemIndex := Best;
      finally FSelecting := False end;
      FInspectStatus.Caption := 'Paused ('+FStoppedReason+')';
      if Best>=0 then FrameSelected(nil);
    end else if Kind='scopes' then begin
      A := DapArray(B.Find('scopes'));
      for I := 0 to A.Count-1 do begin
        V := DapObject(A[I]);
        AddVariableNode(nil,V.Get('name','Scope'),V.Get('variablesReference',0),0,False);
      end;
    end else if Kind='variables' then begin
      Node := PendingVariable(Ref,Offset);
      if not Assigned(Node) then Exit;
      A := DapArray(B.Find('variables'));
      if A.Count>PythonVariablePage then begin
        // Keep the unpaged reply without duplicating the adapter's entire payload.
        TPythonVariableNode(Node.Data).Cached := TJSONArray(B.Extract('variables'));
        ShowVariables(Node,A,0,TPythonVariableNode(Node.Data));
      end else ShowVariables(Node,A,0,nil);
    end else if Kind='evaluate' then begin
      if (Ref>0) and (Offset<>FWatchRevision) then Exit;
      Caption := PythonDisplayValue(B.Get('result',''));
      if Ref>0 then RefreshWatch(Ref-1,Caption)
      else Log('Evaluate: '+Caption);
    end;
  finally Parts.Free end;
end;

procedure TPythonDebugger.Evaluate(const Expression: String; Watch: Boolean);
var I: Integer;
begin
  if not CanAction(8) or (Trim(Expression)='') then Exit;
  I := 0;
  if Watch then begin
    I := FWatchExpressions.IndexOf(Expression);
    if I<0 then I := FWatchExpressions.Add(Expression);
    RefreshWatch(I,'<evaluating>'); FWatches.ItemIndex := I; Inc(I);
  end;
  InspectSend('evaluate',TJSONObject.Create(['expression',Expression,'frameId',FInspect.Frame,
    'context','repl']),'evaluate',I,FWatchRevision);
end;

function TPythonDebugger.CanAction(Id: Integer): Boolean;
begin
  if not Active then Exit(False);
  if Id=2 then Exit(not (State in [dsClosing,dsEnded]));
  if Id=10 then Exit((State=dsStopped) and (FWatches.ItemIndex>=0));
  Result := FCapabilities.Allows(Id,State,FResumePending or FExceptionPending,
    (FInspect.Frame>0) or ((Id in [3,4,5,6]) and (FThread>0)));
end;

procedure TPythonDebugger.Action(Id: Integer);
var Command, Expr: String; A: TJSONArray; I: Integer;
begin
  if not CanAction(Id) then Exit;
  case Id of
    2: begin Stop; Exit end;
    3,4,5,6: begin
      case Id of
        3: Command := 'continue';
        4: Command := 'next';
        5: Command := 'stepIn';
        6: Command := 'stepOut';
      end;
      FResumePending := True;
      FRunner.Session.Invalidate;
      FRunner.Send(Command,TJSONObject.Create(['threadId',FThread]));
      ClearInspection;
      FStatus.Caption := 'Resuming...';
    end;
    8,9: begin
      Expr := '';
      if (FWatches.ItemIndex>=0) and (FWatches.ItemIndex<FWatchExpressions.Count) then
        Expr := FWatchExpressions[FWatches.ItemIndex];
      if InputQuery('Python Evaluate','Evaluation runs code and may change program state. Expression',Expr) then
        Evaluate(Expr,Id=9);
    end;
    10: if (FWatches.ItemIndex>=0) and (FWatches.ItemIndex<FWatchExpressions.Count) then begin
      Inc(FWatchRevision);
      FWatchExpressions.Delete(FWatches.ItemIndex); FWatches.Items.Delete(FWatches.ItemIndex);
      for I := 0 to FWatches.Items.Count-1 do
        if Pos(' = <evaluating>',FWatches.Items[I])>0 then RefreshWatch(I,'<not evaluated>');
    end;
    15: begin
      FResumePending := True;
      FRunner.Send('threads',nil,'pause-thread',drPause);
    end;
    16: begin
      A := TJSONArray.Create;
      if FUncaught then A.Add('uncaught');
      if not FRaised then A.Add('raised');
      FExceptionPending := True;
      FRunner.Send('setExceptionBreakpoints',TJSONObject.Create(['filters',A]),'raised-toggle');
    end;
  end;
  MainForm.UpdateLanguageCommands;
end;
end.
