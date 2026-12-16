// SPDX-License-Identifier: GPL-2.0-or-later
unit LclPythonDebug;
{$mode delphi}{$H+}
interface
uses Classes, SysUtils, Controls, Forms, ComCtrls, StdCtrls, ExtCtrls, Graphics,
  fpjson, DapProtocol, PythonDebugRunner, PythonDebugModel, PythonEnvironment;

type
  TPythonDebugger = class
  private
    FPanel: TTabSheet;
    FLog: TMemo;
    FThreads, FWatches: TComboBox;
    FStack: TListBox;
    FTree: TTreeView;
    FStatus: TLabel;
    FTimer: TTimer;
    FRunner: TPythonDebugRunner;
    FStores, FOwners: TStringList;
    FPoints: TPythonPoints;
    FFrames: array of TPythonDebugFrame;
    FFrame, FThread, FLine: Integer;
    FSource, FConfig, FOutput: String;
    FHandshake, FInitialize, FCanRaise, FRaised, FConfigured, FDirty: Boolean;
    FSupportsDone, FUncaught, FExited, FResumePending: Boolean;
    function Store(const Root: String): TPythonPoints;
    function Owner(const Path: String): TPythonPoints;
    procedure Log(const Text: String);
    procedure Tick(Sender: TObject);
    procedure Message(O: TJSONObject);
    procedure Reply(O: TJSONObject; const P: TDapPending);
    procedure Event(const Name: String; Body: TJSONObject);
    procedure Configure;
    procedure SendPoints(const Path: String);
    procedure SendFilters;
    procedure Attach;
    procedure ResetInspection;
    procedure SelectThread(Sender: TObject);
    procedure SelectFrame(Sender: TObject);
    procedure EvaluateWatch(Sender: TObject);
    procedure Expand(Sender: TObject; Node: TTreeNode; var Allow: Boolean);
    procedure AddVariables(ParentNode: TTreeNode; Items: TJSONArray);
    procedure UpdateEditors;
    function GetState: TDapState;
    function GetRoot: String;
  public
    constructor Create(Bottom: TPageControl; const Config: String);
    destructor Destroy; override;
    procedure Start(const Settings: TPythonSettings; const Script, Dir, Kit: String; Capture: Boolean);
    procedure Stop;
    procedure Action(Id: Integer);
    procedure Bind(const Path, Root: String);
    procedure Toggle(const Path: String; Line: Integer);
    function Point(const Path: String; Line: Integer): TPythonPoint;
    function Execution(const Path: String; Line: Integer): Boolean;
    procedure Edited(const Path: String; Line, Column, Delta: Integer);
    procedure Saved(const Path: String);
    function Active: Boolean;
    property State: TDapState read GetState;
    property Root: String read GetRoot;
    property Output: String read FOutput;
    property Stack: TListBox read FStack;
    property Variables: TTreeView read FTree;
    property CanRaise: Boolean read FCanRaise;
    property Raised: Boolean read FRaised;
  end;

implementation
uses StrUtils, Dialogs, LclEditor, LclMain, PythonPackages;

constructor TPythonDebugger.Create(Bottom: TPageControl; const Config: String);
var Bar: TPanel; Button: TButton; Previous: TTabSheet;
begin
  inherited Create;
  FConfig := Config;
  FStores := TStringList.Create;
  FStores.OwnsObjects := True;
  FOwners := TStringList.Create;
  Previous := Bottom.ActivePage;
  FPanel := TTabSheet.Create(Bottom);
  FPanel.Caption := 'Python Debug';
  FPanel.PageControl := Bottom;
  Bottom.ActivePage := Previous;
  Bar := TPanel.Create(FPanel);
  Bar.Parent := FPanel; Bar.Align := alTop; Bar.Height := 32; Bar.BevelOuter := bvNone;
  FThreads := TComboBox.Create(FPanel);
  FThreads.Parent := Bar; FThreads.SetBounds(4,3,175,26); FThreads.Style := csDropDownList;
  FThreads.OnChange := SelectThread;
  FWatches := TComboBox.Create(FPanel);
  FWatches.Parent := Bar; FWatches.SetBounds(186,3,190,26);
  FWatches.TextHint := 'Expression or watch';
  Button := TButton.Create(FPanel);
  Button.Parent := Bar; Button.SetBounds(380,2,94,28); Button.Caption := 'Evaluate';
  Button.OnClick := EvaluateWatch;
  Button.Hint := 'Runs Python code in the selected frame and may change program state.';
  Button.ShowHint := True;
  FStatus := TLabel.Create(FPanel);
  FStatus.Parent := Bar; FStatus.Left := 484; FStatus.Top := 7; FStatus.Caption := 'Idle';
  FStack := TListBox.Create(FPanel);
  FStack.Parent := FPanel; FStack.Align := alLeft; FStack.Width := 240;
  FStack.OnClick := SelectFrame;
  FTree := TTreeView.Create(FPanel);
  FTree.Parent := FPanel; FTree.Left := 245; FTree.Align := alLeft; FTree.Width := 285;
  FTree.ReadOnly := True; FTree.OnExpanding := Expand;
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
  if not InDebugRoot(Root,Path) then Exit;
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
begin
  Result := (State=dsStopped) and SameFileName(Path,FSource) and (FLine=Line);
end;

procedure TPythonDebugger.UpdateEditors;
var I: Integer;
begin
  for I := 0 to MainForm.EditorPageControlLeft.PageCount-1 do
    TEditor(MainForm.EditorPageControlLeft.Pages[I]).Text.Invalidate;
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
  if not Assigned(Points) then Exit;
  Points.Edit(Path,Line,Column,Delta);
  if Points<>FPoints then Points.Reset
  else if (FFrame>=0) and SameFileName(Path,FSource) and (FStack.ItemIndex>=0) then
    FLine := Points.CurrentLine(Path,FFrames[FStack.ItemIndex].Line);
end;

procedure TPythonDebugger.Saved(const Path: String);
var Points: TPythonPoints;
begin
  Points := Owner(Path);
  if Assigned(Points) then
    try Points.Save except on E: Exception do MainForm.Statusbar.SimpleText := E.Message end;
end;

procedure TPythonDebugger.ResetInspection;
begin
  FThread := 0; FFrame := -1; FLine := 0; FSource := '';
  FFrames := nil; FStack.Clear; FTree.Items.Clear; FThreads.Clear;
  UpdateEditors;
end;

procedure TPythonDebugger.Start(const Settings: TPythonSettings; const Script, Dir, Kit: String; Capture: Boolean);
begin
  if Active then Exit;
  FPoints := Store(Settings.Root);
  FPoints.Reset;
  FHandshake := False; FInitialize := False; FConfigured := False;
  FCanRaise := False; FRaised := False; FUncaught := False; FExited := False;
  FResumePending := False;
  ResetInspection;
  FWatches.Clear; FWatches.Text := '';
  FPanel.PageControl.ActivePage := FPanel;
  FOutput := ''; FLog.Clear;
  FRunner := TPythonDebugRunner.Create(Settings,Script,Dir,Kit,Capture,Message,Log);
  Log('Starting '+Script+' with '+FRunner.Exe);
  FStatus.Caption := 'Starting debugger...';
  FTimer.Enabled := True;
  FRunner.Send('initialize',TJSONObject.Create(['adapterID','debugpy','clientID','lapis',
    'pathFormat','path','linesStartAt1',True,'columnsStartAt1',True,
    'supportsRunInTerminalRequest',False,'supportsVariableType',True]));
  MainForm.UpdateLanguageCommands;
end;

procedure TPythonDebugger.Stop;
begin
  if not Active then Exit;
  FStatus.Caption := 'Stopping...';
  FRunner.Stop;
  ResetInspection;
  MainForm.UpdateLanguageCommands;
end;

procedure TPythonDebugger.Tick(Sender: TObject);
begin
  FTimer.Enabled := False;
  try
    if FRunner.Poll then begin
      if not FExited and (State<>dsClosing) then Log('Python debugger closed.');
      FreeAndNil(FRunner);
      FPoints.Reset; FPoints := nil;
      FStatus.Caption := 'Ended';
      ResetInspection;
      FCanRaise := False; FRaised := False;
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
begin
  FRunner.Send('setBreakpoints',FPoints.Request(Path),IntToStr(FPoints.Revision)+'|'+Path);
end;

procedure TPythonDebugger.SendFilters;
var A: TJSONArray;
begin
  A := TJSONArray.Create;
  if FUncaught then A.Add('uncaught');
  if FRaised and FCanRaise then A.Add('raised');
  FRunner.Send('setExceptionBreakpoints',TJSONObject.Create(['filters',A]));
end;

procedure TPythonDebugger.Configure;
var L: TStringList; Path: String;
begin
  if (State<>dsConfiguring) or FConfigured then raise EDapError.Create('Unexpected DAP initialization.');
  FConfigured := True;
  L := TStringList.Create;
  try
    FPoints.Paths(L);
    for Path in L do SendPoints(Path);
  finally L.Free end;
  if not FUncaught then Log('Adapter does not support uncaught exception stops.');
  if FUncaught or FCanRaise then SendFilters;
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
    FHandshake := True;
    Attach;
  end else if Name='output' then begin
    if Assigned(Body) and (Body.Get('category','')<>'telemetry') then Log(Body.Get('output',''));
  end else if Name='stopped' then begin
    ResetInspection;
    FResumePending := False;
    FRunner.Session.Transition(dsStopped,GetTickCount64);
    FThread := DapObject(Body).Get('threadId',0);
    FStatus.Caption := 'Paused ('+Body.Get('reason','stop')+')';
    Log(FStatus.Caption+' '+Body.Get('description',''));
    FRunner.Send('threads');
    MainForm.UpdateLanguageCommands;
  end else if Name='continued' then begin
    FResumePending := False;
    FRunner.Session.Transition(dsRunning,GetTickCount64);
    ResetInspection;
    FStatus.Caption := 'Running';
    MainForm.UpdateLanguageCommands;
  end else if Name='exited' then begin
    FExited := True;
    Log('Program exited with code '+IntToStr(DapObject(Body).Get('exitCode',-1))+'.');
  end else if Name='terminated' then begin
    ResetInspection;
    FStatus.Caption := 'Finishing...';
  end;
end;
procedure TPythonDebugger.Reply(O: TJSONObject; const P: TDapPending);
var Cmd, Path, S: String; B,V: TJSONObject; A: TJSONArray; I,J,Id,N: Integer;
  Node: TTreeNode;
begin
  Cmd := P.Command;
  if not O.Get('success',False) then begin
    Log(Cmd+' failed. '+O.Get('message','Adapter rejected the request.'));
    FResumePending := False;
    if (Cmd='initialize') or (Cmd='attach') or (Cmd='configurationDone') then Stop;
    if Cmd='setExceptionBreakpoints' then FRaised := False;
    MainForm.UpdateLanguageCommands;
    Exit;
  end;
  if Cmd='attach' then begin
    if State=dsConfiguring then Event('continued',nil);
    Exit;
  end;
  if Cmd='initialize' then begin
    B := DapObject(O.Find('body'));
    FSupportsDone := B.Get('supportsConfigurationDoneRequest',False);
    if B.Find('exceptionBreakpointFilters') is TJSONArray then begin
      A := B.Arrays['exceptionBreakpointFilters'];
      for I := 0 to A.Count-1 do begin
        S := DapObject(A[I]).Get('filter','');
        if S='uncaught' then FUncaught := True;
        if S='raised' then FCanRaise := True;
      end;
    end;
    FInitialize := True;
    Attach;
    Exit;
  end;
  if Cmd='setBreakpoints' then begin
    I := Pos('|',P.Tag);
    Path := Copy(P.Tag,I+1,MaxInt);
    if StrToIntDef(Copy(P.Tag,1,I-1),-1)=FPoints.Revision then begin
      N := FPoints.Verify(Path,DapArray(DapObject(O.Find('body')).Find('breakpoints')));
      if N>0 then Log(IntToStr(N)+' unverified breakpoint(s) in '+Path);
      UpdateEditors;
    end;
    Exit;
  end;
  if P.Epoch<>FRunner.Session.Epoch then Exit;
  if (Cmd='continue') or (Cmd='next') or (Cmd='stepIn') or (Cmd='stepOut') then begin
    if State=dsStopped then Event('continued',nil);
    Exit;
  end;
  if (Cmd='threads') and (P.Tag='pause') then begin
    A := DapArray(DapObject(O.Find('body')).Find('threads'));
    if A.Count=0 then Log('No thread is available to pause.')
    else FRunner.Send('pause',TJSONObject.Create(['threadId',DapId(DapObject(A[0]),'id')]));
    Exit;
  end;
  if State<>dsStopped then Exit;
  if Cmd='threads' then begin
    A := DapArray(DapObject(O.Find('body')).Find('threads'));
    J := 0;
    for I := 0 to A.Count-1 do begin
      V := DapObject(A[I]); Id := DapId(V,'id');
      if FThread=Id then J := I;
      FThreads.Items.AddObject(V.Get('name','Thread '+IntToStr(Id)),TObject(PtrInt(Id)));
      if I>=511 then Break;
    end;
    if FThreads.Items.Count=0 then Log('No threads available.')
    else begin FThreads.ItemIndex := J; SelectThread(nil) end;
  end else if Cmd='stackTrace' then begin
    A := DapArray(DapObject(O.Find('body')).Find('stackFrames'));
    N := A.Count;
    if N>256 then N := 256;
    SetLength(FFrames,N);
    J := -1;
    for I := 0 to N-1 do begin
      V := DapObject(A[I]);
      FFrames[I].Id := V.Get('id',-1);
      FFrames[I].Line := V.Get('line',0);
      Path := '';
      if V.Find('source') is TJSONObject then Path := V.Objects['source'].Get('path','');
      FFrames[I].Path := Path;
      if (J<0) and InDebugRoot(Root,Path) then J := I;
      FStack.Items.Add(DisplayValue(V.Get('name','?'),180)+'  '+ExtractFileName(Path)+':'+IntToStr(FFrames[I].Line));
    end;
    if N=0 then Log('No frames available.')
    else begin
      if J<0 then J := 0;
      FStack.ItemIndex := J;
      SelectFrame(nil);
    end;
  end else if Cmd='scopes' then begin
    if not (DapObject(O.Find('body')).Find('scopes') is TJSONArray) then begin Log('Scopes unavailable.'); Exit end;
    AddVariables(nil,O.Objects['body'].Arrays['scopes']);
    Node := FTree.Items.GetFirstNode;
    if Assigned(Node) then Node.Expand(False) else Log('No scopes available.');
  end else if Cmd='variables' then begin
    Node := FTree.Items.GetFirstNode;
    while Assigned(Node) and (PtrInt(Node.Data)<>StrToIntDef(P.Tag,-1)) do Node := Node.GetNext;
    if Assigned(Node) then begin
      if DapObject(O.Find('body')).Find('variables') is TJSONArray then
        AddVariables(Node,O.Objects['body'].Arrays['variables'])
      else Log('Variables unavailable.');
      Node.Expand(False);
    end;
  end else if Cmd='evaluate' then
    Log('Result: '+DapObject(O.Find('body')).Get('result','<unavailable>'));
end;

procedure TPythonDebugger.SelectThread(Sender: TObject);
begin
  if (State<>dsStopped) or (FThreads.ItemIndex<0) then Exit;
  FRunner.Session.Invalidate;
  FThread := PtrInt(FThreads.Items.Objects[FThreads.ItemIndex]);
  FStack.Clear; FFrames := nil; FTree.Items.Clear; FFrame := -1;
  FRunner.Send('stackTrace',TJSONObject.Create(['threadId',FThread,'startFrame',0,'levels',256]));
end;

procedure TPythonDebugger.SelectFrame(Sender: TObject);
var F: TPythonDebugFrame;
begin
  if (State<>dsStopped) or (FStack.ItemIndex<0) or (FStack.ItemIndex>=Length(FFrames)) then Exit;
  FRunner.Session.Invalidate;
  F := FFrames[FStack.ItemIndex];
  FFrame := F.Id;
  FTree.Items.Clear;
  FSource := ''; FLine := 0;
  if InDebugRoot(Root,F.Path) and FileExists(F.Path) then begin
    FSource := ExpandFileName(F.Path);
    FLine := FPoints.CurrentLine(FSource,F.Line);
    MainForm.OpenFile(FSource);
    if Assigned(MainForm.Editor) and SameFileName(MainForm.Editor.FileName,FSource) then
      MainForm.Editor.SetLspCaret(FLine-1,0);
  end else Log('Source is unavailable or outside the active Python root.');
  UpdateEditors;
  if FFrame>=0 then FRunner.Send('scopes',TJSONObject.Create(['frameId',FFrame]))
  else Log('Frame unavailable.');
end;

procedure TPythonDebugger.AddVariables(ParentNode: TTreeNode; Items: TJSONArray);
var I, Ref: Integer; V: TJSONObject; Node: TTreeNode; S: String;
begin
  FTree.Items.BeginUpdate;
  try
    for I := 0 to Items.Count-1 do begin
      if (I>=200) or (FTree.Items.Count>=2000) then begin
        FTree.Items.AddChild(ParentNode,'Additional entries omitted');
        Break;
      end;
      V := DapObject(Items[I]);
      S := DisplayValue(V.Get('name','?'),256);
      if Assigned(ParentNode) then S := S+' = '+DisplayValue(V.Get('value','<unavailable>'),1024);
      Node := FTree.Items.AddChild(ParentNode,S);
      Ref := V.Get('variablesReference',0);
      if Ref>0 then begin Node.Data := Pointer(PtrInt(Ref)); Node.HasChildren := True end;
    end;
    if Assigned(ParentNode) then ParentNode.HasChildren := Items.Count<>0;
  finally FTree.Items.EndUpdate end;
end;

procedure TPythonDebugger.Expand(Sender: TObject; Node: TTreeNode; var Allow: Boolean);
var Ref: Integer;
begin
  Ref := PtrInt(Node.Data);
  if (State<>dsStopped) or (Node.Count>0) or (Ref<=0) then Exit;
  Allow := False;
  FRunner.Send('variables',TJSONObject.Create(['variablesReference',Ref,'start',0,'count',200]),IntToStr(Ref));
end;

procedure TPythonDebugger.EvaluateWatch(Sender: TObject);
var Expr: String;
begin
  Expr := Trim(FWatches.Text);
  if (State<>dsStopped) or (FFrame<0) or (Expr='') then begin
    Log('Pause and select a frame, then enter an expression.'); Exit;
  end;
  if Length(Expr)>4096 then begin Log('Expression exceeds 4096 bytes.'); Exit end;
  FRunner.Send('evaluate',TJSONObject.Create(['frameId',FFrame,'expression',Expr,'context','repl']));
end;

procedure TPythonDebugger.Action(Id: Integer);
const Commands: array[3..6] of String = ('continue','next','stepIn','stepOut');
var Expr: String;
begin
  if Id=2 then begin Stop; Exit end;
  FPanel.PageControl.ActivePage := FPanel;
  if (Id=15) and (State=dsRunning) then begin FRunner.Send('threads',nil,'pause'); Exit end;
  if (Id=16) and FCanRaise and (State in [dsRunning,dsStopped]) then begin
    FRaised := not FRaised;
    SendFilters;
    MainForm.UpdateLanguageCommands;
    Exit;
  end;
  if (State<>dsStopped) or FResumePending then Exit;
  case Id of
    3..6: if FThread>0 then begin
      FRunner.Send(Commands[Id],TJSONObject.Create(['threadId',FThread]));
      FResumePending := True;
    end;
    8,9: begin
      Expr := FWatches.Text;
      if not InputQuery('Python expression','Evaluation runs code and may change program state.',Expr)
        or (Trim(Expr)='') or (State<>dsStopped) then Exit;
      FWatches.Text := Expr;
      if Id=8 then EvaluateWatch(nil)
      else if FWatches.Items.IndexOf(Expr)<0 then FWatches.Items.Add(Expr);
    end;
    10: if FWatches.ItemIndex>=0 then FWatches.Items.Delete(FWatches.ItemIndex);
  end;
end;
end.
