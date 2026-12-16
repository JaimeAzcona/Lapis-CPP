// SPDX-License-Identifier: GPL-2.0-or-later
unit LclPythonDebug;
{$mode delphi}{$H+}
interface
uses Classes, SysUtils, Controls, ComCtrls, StdCtrls, ExtCtrls, fpjson,
  DapProtocol, PythonDebugRunner, PythonDebugModel, PythonEnvironment;

type
  TPythonDebugger = class
  private
    FPanel: TTabSheet;
    FLog: TMemo;
    FStatus: TLabel;
    FTimer: TTimer;
    FRunner: TPythonDebugRunner;
    FStores, FOwners, FRequests: TStringList;
    FPoints: TPythonPoints;
    FConfig, FOutput: String;
    FHandshake, FInitialize, FConfigured, FSupportsDone, FUncaught,
      FExited, FResumePending, FDirty: Boolean;
    FThread: Integer;
    function Store(const Root: String): TPythonPoints;
    function Owner(const Path: String): TPythonPoints;
    procedure Log(const Text: String);
    procedure Tick(Sender: TObject);
    procedure Message(O: TJSONObject);
    procedure Reply(O: TJSONObject; const P: TDapPending);
    procedure Event(const Name: String; Body: TJSONObject);
    procedure Configure;
    procedure SendPoints(const Path: String);
    procedure Attach;
    procedure UpdateEditors;
    function GetState: TDapState;
    function GetRoot: String;
  public
    constructor Create(Bottom: TPageControl; const Config: String);
    destructor Destroy; override;
    procedure Start(const Settings: TPythonSettings; const Script, Dir, Kit: String; Capture: Boolean);
    procedure Stop;
    procedure ReportError(const Text: String);
    procedure Action(Id: Integer);
    procedure Bind(const Path, Root: String);
    procedure Toggle(const Path: String; Line: Integer);
    function Point(const Path: String; Line: Integer): TPythonPoint;
    function Execution(const Path: String; Line: Integer): Boolean;
    procedure Edited(const Path: String; Line, Column, Delta: Integer);
    procedure Saved(const Path: String);
    procedure Reloaded(const Path: String);
    function Active: Boolean;
    property State: TDapState read GetState;
    property Root: String read GetRoot;
    property Output: String read FOutput;
  end;

implementation
uses Windows, LclMain, PythonPackages;

constructor TPythonDebugger.Create(Bottom: TPageControl; const Config: String);
var Previous: TTabSheet;
begin
  inherited Create;
  FConfig := Config;
  FStores := TStringList.Create;
  FStores.CaseSensitive := False;
  FStores.OwnsObjects := True;
  FOwners := TStringList.Create;
  FOwners.CaseSensitive := False;
  FRequests := TStringList.Create;
  FRequests.CaseSensitive := False;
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
  FTimer := TTimer.Create(nil);
  FTimer.Enabled := False; FTimer.Interval := 25; FTimer.OnTimer := Tick;
end;

destructor TPythonDebugger.Destroy;
begin
  FTimer.Free;
  FRunner.Free;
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
begin Result := False end;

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
var Points: TPythonPoints;
begin
  Points := Owner(Path);
  if Assigned(Points) then Points.Edit(Path,Line,Column,Delta);
end;

procedure TPythonDebugger.Saved(const Path: String);
var Points: TPythonPoints;
begin
  Points := Owner(Path);
  if Assigned(Points) then
    try Points.SaveFile(Path) except on E: Exception do MainForm.Statusbar.SimpleText := E.Message end;
end;

procedure TPythonDebugger.Reloaded(const Path: String);
var Points: TPythonPoints;
begin
  Points := Owner(Path);
  if Assigned(Points) then begin Points.ReloadFile(Path); UpdateEditors end;
end;

procedure TPythonDebugger.Start(const Settings: TPythonSettings; const Script, Dir, Kit: String; Capture: Boolean);
begin
  if Active then Exit;
  FPoints := Store(Settings.Root);
  FPoints.Reset;
  FHandshake := False; FInitialize := False; FConfigured := False;
  FSupportsDone := False; FUncaught := False; FExited := False;
  FResumePending := False; FThread := 0; FRequests.Clear;
  FPanel.PageControl.ActivePage := FPanel;
  FOutput := ''; FLog.Clear;
  FRunner := TPythonDebugRunner.Create(Settings,Script,Dir,Kit,Capture,Message,Log);
  Log('Starting '+Script+' with '+FRunner.Exe);
  FStatus.Caption := 'Starting debugger...';
  FTimer.Enabled := True;
  FRunner.Send('initialize',TJSONObject.Create(['adapterID','debugpy','clientID','lapis',
    'pathFormat','path','linesStartAt1',True,'columnsStartAt1',True,
    'supportsRunInTerminalRequest',False]));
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
      if not FExited and not Closing then Log('Python debugger closed.');
      FreeAndNil(FRunner);
      FPoints.ClearVerification; FPoints := nil;
      UpdateEditors;
      FStatus.Caption := 'Ended';
      MainForm.UpdateLanguageCommands;
    end;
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
var I: Integer;
begin
  I := FRequests.IndexOf(Path);
  if I<0 then I := FRequests.Add(Path);
  FRequests.Objects[I] := TObject(PtrInt(FPoints.Revision+1));
  FRunner.Send('setBreakpoints',FPoints.Request(Path),IntToStr(FPoints.Revision)+'|'+Path);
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
var S: String;
begin
  if Name='initialized' then Configure
  else if Name='lapisAdapter' then begin
    S := DapObject(Body).Get('build','');
    CheckDebugpy(Body.Get('version',''),Body.Get('contract',''),S);
    Log('debugpy '+DebugpyVersion+' / '+S+' build');
    FHandshake := True; Attach;
  end else if Name='output' then begin
    if Assigned(Body) and (Body.Get('category','')<>'telemetry') then Log(Body.Get('output',''));
  end else if Name='stopped' then begin
    FResumePending := False;
    FRunner.Session.Transition(dsStopped,GetTickCount64);
    FThread := DapObject(Body).Get('threadId',0);
    FStatus.Caption := 'Paused ('+Body.Get('reason','stop')+')';
    Log(FStatus.Caption);
    MainForm.UpdateLanguageCommands;
  end else if Name='continued' then begin
    FResumePending := False;
    FRunner.Session.Transition(dsRunning,GetTickCount64);
    FStatus.Caption := 'Running';
    MainForm.UpdateLanguageCommands;
  end else if Name='exited' then begin
    FExited := True;
    Log('Program exited with code '+IntToStr(DapObject(Body).Get('exitCode',-1))+'.');
  end else if Name='terminated' then FStatus.Caption := 'Finishing...';
end;

procedure TPythonDebugger.Reply(O: TJSONObject; const P: TDapPending);
var B: TJSONObject; A: TJSONArray; I,N,Index: Integer; Path,S: String;
begin
  if not O.Get('success',False) then begin
    Log(P.Command+' failed. '+O.Get('message','Adapter rejected the request.'));
    FResumePending := False;
    if (P.Command='initialize') or (P.Command='attach') or
      (P.Command='configurationDone') then Stop;
    MainForm.UpdateLanguageCommands;
    Exit;
  end;
  if P.Command='initialize' then begin
    B := DapObject(O.Find('body'));
    FSupportsDone := B.Get('supportsConfigurationDoneRequest',False);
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
  end else if P.Command='setBreakpoints' then begin
    I := Pos('|',P.Tag); Path := Copy(P.Tag,I+1,MaxInt);
    Index := FRequests.IndexOf(Path);
    if (I>0) and (Index>=0) and
      (PtrInt(FRequests.Objects[Index])-1=StrToIntDef(Copy(P.Tag,1,I-1),-1)) then begin
      N := FPoints.Verify(Path,DapArray(DapObject(O.Find('body')).Find('breakpoints')));
      if N>0 then Log(IntToStr(N)+' unverified breakpoint(s) in '+Path);
      UpdateEditors;
    end;
  end else if (P.Command='continue') and (State=dsStopped) then
    Event('continued',nil);
end;

procedure TPythonDebugger.Action(Id: Integer);
begin
  if Id=2 then begin Stop; Exit end;
  if (Id=3) and (State=dsStopped) and not FResumePending and (FThread>0) then begin
    FRunner.Send('continue',TJSONObject.Create(['threadId',FThread]));
    FResumePending := True;
  end;
end;
end.