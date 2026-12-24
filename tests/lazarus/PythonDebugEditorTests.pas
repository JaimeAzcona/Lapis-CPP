// SPDX-License-Identifier: GPL-2.0-or-later
unit PythonDebugEditorTests;
{$mode delphi}{$H+}{$codepage utf8}
interface
type TDebugCheck = procedure(Ok: Boolean; const Name: String);
procedure TestPythonDebugModel(const Base: String; Check: TDebugCheck);
procedure TestPythonDebugUI(const Base, InterpreterA, InterpreterB: String; Live: Boolean; Check: TDebugCheck);
implementation
uses Windows, Classes, SysUtils, FpcFiles, Forms, Dialogs, Controls, StdCtrls, ComCtrls, Menus, fpjson, LclEditor, LclMain,
  LclDebugState, LclPythonDebug, PythonDebugModel, PythonEnvironment, DapProtocol, LclPrompt,
  CompilerProfile, LMessages, SynGutterMarks, Process;

procedure TestPythonDebugModel(const Base: String; Check: TDebugCheck);
var A,B,Config,Path,Other: String; P,Q: TPythonPoints; V: TJSONArray;
  R, Changed: TJSONObject; Point: TPythonPoint;
begin
  A := Base+'\root A'; B := Base+'\root B'; Config := Base+'\config';
  ForceDirectories(A); ForceDirectories(B);
  Path := A+'\script é.py'; Other := B+'\script é.py';
  TFile.WriteAllText(Path,'a=1'#10'b=2'#10'c=3'#10);
  TFile.WriteAllText(Other,'pass'#10);
  P := TPythonPoints.Create(Config,A);
  Q := TPythonPoints.Create(Config,B);
  try
    P.Toggle(Path,2);
    Check(Assigned(P.Find(Path,2)) and not Assigned(Q.Find(Other,2)), 'breakpoints isolated by root');
    R := P.Request(Path);
    try Check(R.Arrays['breakpoints'].Count=1,'source request contains breakpoint')
    finally R.Free end;
    V := TJSONArray.Create;
    try
      V.Add(TJSONObject.Create(['verified',True,'line',3]));
      Check(P.Verify(Path,V)=0,'adapter verifies moved breakpoint');
      Point := P.Find(Path,3);
      Check(Assigned(Point) and Point.Verified and (Point.Line=2),'moved location is separate from requested line');
      V.Clear;
      V.Add(TJSONObject.Create(['verified',False,'line',2]));
      Check(P.Verify(Path,V)=1,'unverified breakpoint remains visible');
    finally V.Free end;
    P.Edit(Path,1,1,2);
    Check(Assigned(P.Find(Path,4)),'breakpoint follows inserted lines');
    P.ReloadFile(Path);
    Check(Assigned(P.Find(Path,2)),'reload discards unsaved line changes');
    P.Edit(Path,1,1,1); P.SaveFile(Path);
    Check(Assigned(P.Find(Path,3)),'saved edit moves breakpoint');
    P.Reset;
    R := P.Request(Path);
    try Check(R.Arrays['breakpoints'].Objects[0].Get('line',0)=3,'new session uses saved lines')
    finally R.Free end;
    P.Toggle(Path,3);
    R := P.Request(Path);
    try Check(R.Arrays['breakpoints'].Count=0,'clear sends an empty breakpoint set')
    finally R.Free end;
    P.Toggle(Path,3);
    Q.Toggle(Other,1);
  finally P.Free; Q.Free end;
  P := TPythonPoints.Create(Config,A); Q := TPythonPoints.Create(Config,B);
  try
    Check(Assigned(P.Find(Path,3)) and Assigned(Q.Find(Other,1)),'breakpoints survive restart independently');
    Check(not InDebugRoot(A,Other) and not InDebugRoot(A,A+'\native.cpp'),'reject other roots and C++');
    P.Toggle(Path,3);
    P.Toggle(Path,1);
    V := TJSONArray.Create;
    Changed := TJSONObject.Create(['id',0,'verified',True,'line',3]);
    try
      V.Add(TJSONObject.Create(['id',0,'verified',False,'line',1]));
      Check(P.Verify(Path,V)=1,'adapter id retained for pending breakpoint');
      Check(not P.ChangeVerification(Other,Changed),'breakpoint event cannot update a different source');
      Check(P.ChangeVerification(Path,Changed) and Assigned(P.Find(Path,3)),
        'delayed breakpoint event verifies and relocates request');
      P.Edit(Path,1,1,1);
      P.ReloadFile(Path);
      Check(Assigned(P.Find(Path,3)),'reopening restores live verification without discarded line edits');
      P.Toggle(Path,1);
      R := P.Request(Path);
      try Check(R.Arrays['breakpoints'].Count=0,'toggle requested line removes moved breakpoint') finally R.Free end;
      Check(not P.ChangeVerification(Path,Changed),'event for removed breakpoint ignored');
      P.Toggle(Path,1);
      P.Toggle(Path,2);
      V.Clear;
      V.Add(TJSONObject.Create(['id',1,'verified',True,'line',3]));
      V.Add(TJSONObject.Create(['id',2,'verified',True,'line',3]));
      P.Verify(Path,V);
      P.Toggle(Path,3);
      R := P.Request(Path);
      try Check(R.Arrays['breakpoints'].Count=0,'toggle resolved line clears colliding requests') finally R.Free end;
      P.Toggle(Path,1);
      P.Toggle(Path,2);
      P.Edit(Path,1,2,-1);
      P.SaveFile(Path);
      P.Reset;
      R := P.Request(Path);
      try Check(R.Arrays['breakpoints'].Count=1,'new session coalesces breakpoints on joined lines') finally R.Free end;
    finally Changed.Free; V.Free end;
    FreeAndNil(P);
    P := TPythonPoints.Create(Config,A);
    R := P.Request(Path);
    try Check((R.Arrays['breakpoints'].Count=1) and (R.Arrays['breakpoints'].Objects[0].Get('line',0)=1),
      'joined breakpoint persists once after reopening') finally R.Free end;
  finally P.Free; Q.Free end;
end;

procedure AcceptTrust(Wnd: HWND; Msg: UINT; Id: UINT_PTR; Time: DWORD); stdcall;
var F: TCustomForm; I: Integer; Trust: Boolean;
begin
  F := Screen.ActiveCustomForm;
  if not Assigned(F) or not (fsModal in F.FormState) then Exit;
  Trust := (F is TCustomCopyToClipboardDialog) and
    (Pos('Debugging executes this program',TCustomCopyToClipboardDialog(F).GetMessageText)>0);
  if Trust then F.ModalResult := mrYes;
end;

function CancelSave(const Caption: String): TModalResult;
begin
  Result := mrCancel;
end;

procedure TestPythonDebugUI(const Base, InterpreterA, InterpreterB: String; Live: Boolean; Check: TDebugCheck);
var A,B,C,Solo,PyA,PyB,Cpp: String; S: TPythonSettings; E: TEditor;
  Timer: UINT_PTR; Deadline: QWord; OldPrompts: Boolean; Files, Before, After: TStringList;
  function MenuItem(const Path: String): TMenuItem;
  var Parts: TStringArray; Part: String; I: Integer; Found: Boolean;
  begin
    Result := MainForm.MainMenu.Items; Parts := Path.Split(['|']);
    for Part in Parts do begin
      Found := False;
      for I := 0 to Result.Count-1 do
        if SameText(StringReplace(Result.Items[I].Caption,'&','',[rfReplaceAll]),Part) then begin
          Result := Result.Items[I]; Found := True; Break;
        end;
      if not Found then raise Exception.Create('Menu missing '+Path);
    end;
  end;
  procedure StartDebug(const Item: String);
  begin
    Timer := SetTimer(0,0,100,@AcceptTrust);
    try MenuItem(Item).Click finally KillTimer(0,Timer) end;
  end;
  procedure WaitState(Wanted: TDapState);
  begin
    Deadline := GetTickCount64+20000;
    while ((MainForm.PythonDebugger.State<>Wanted) or
      ((Wanted=dsStopped) and not MainForm.PythonDebugger.InspectionReady)) and (GetTickCount64<Deadline) do begin
      Application.ProcessMessages; Sleep(10);
    end;
    Check((MainForm.PythonDebugger.State=Wanted) and
      ((Wanted<>dsStopped) or MainForm.PythonDebugger.InspectionReady),
      'debug state '+IntToStr(Ord(Wanted))+' '+MainForm.PythonDebugger.Output);
  end;
  procedure WaitReady(const Name: String);
  begin
    Deadline := GetTickCount64+20000;
    while not MainForm.PythonDebugger.InspectionReady and (GetTickCount64<Deadline) do begin
      Application.ProcessMessages; Sleep(10);
    end;
    Check(MainForm.PythonDebugger.InspectionReady,Name+' '+MainForm.PythonDebugger.Output);
  end;
  procedure WaitText(const Text: String);
  begin
    Deadline := GetTickCount64+10000;
    while (Pos(Text,MainForm.PythonDebugger.Output)=0) and (GetTickCount64<Deadline) do begin
      Application.ProcessMessages; Sleep(10);
    end;
    Check(Pos(Text,MainForm.PythonDebugger.Output)>0,'debug output '+Text+' '+MainForm.PythonDebugger.Output);
  end;
  procedure WaitLine(const Path: String; Line: Integer);
  begin
    Deadline := GetTickCount64+20000;
    while (GetTickCount64<Deadline) do begin
      Application.ProcessMessages; Sleep(10);
      if MainForm.PythonDebugger.InspectionReady and Assigned(MainForm.Editor) and
        SameFileName(MainForm.Editor.FileName,Path) and (MainForm.Editor.Text.CaretY=Line) then Break;
    end;
    Check(MainForm.PythonDebugger.InspectionReady and Assigned(MainForm.Editor) and
      SameFileName(MainForm.Editor.FileName,Path) and (MainForm.Editor.Text.CaretY=Line),
      'navigate to '+IntToStr(Line)+' '+MainForm.PythonDebugger.Output);
  end;
  procedure NestedCurrentFile;
  var Path, Folder: String; Persisted: TPythonPoints;
  begin
    Folder := A+'\nested';
    ForceDirectories(Folder);
    TFile.WriteAllText(Folder+'\pyproject.toml','[project]'#10'name = "nested"'#10);
    Path := Folder+'\current.py';
    TFile.WriteAllText(Path,'value = 1'#10'print(value)'#10'print("third")'#10'print("fourth")'#10);
    S.Load(Base,Folder); S.Interpreter := InterpreterB; S.Save;
    MainForm.OpenFile(Path);
    MainForm.Editor.Text.CaretY := 2;
    MenuItem('Debug|Toggle Breakpoint').Click;
    MainForm.Editor.Text.CaretY := 3;
    MenuItem('Debug|Toggle Breakpoint').Click;
    StartDebug('Debug|Debug Current Python File');
    WaitLine(Path,2);
    Check((MainForm.PythonDebugger.Root=Folder) and
      (Pos(InterpreterB,MainForm.PythonDebugger.Output)>0),'nested current file uses its Run settings');
    MainForm.OpenPythonFolder(Folder);
    MainForm.OpenFile(Path);
    MainForm.Editor.Text.CaretY := 3;
    MenuItem('Debug|Toggle Breakpoint').Click;
    MainForm.Editor.Text.CaretY := 4;
    MenuItem('Debug|Toggle Breakpoint').Click;
    MenuItem('Debug|Continue').Click;
    WaitLine(Path,4);
    MenuItem('Debug|Continue').Click;
    WaitState(dsEnded);
    MenuItem('File|Close').Click;
    MainForm.OpenFile(Path);
    Check(not Assigned(MainForm.PythonDebugger.Point(Path,2)) and
      not Assigned(MainForm.PythonDebugger.Point(Path,4)),'nested folder retains an independent store after debug ends');
    MenuItem('File|Close Folder').Click;
    MainForm.OpenFile(Path);
    Check(Assigned(MainForm.PythonDebugger.Point(Path,2)) and Assigned(MainForm.PythonDebugger.Point(Path,4)) and
      not Assigned(MainForm.PythonDebugger.Point(Path,3)),'nested breakpoint changes survive reopening under the parent');
    Persisted := TPythonPoints.Create(Base,A);
    try
      Check(Assigned(Persisted.Find(Path,2)) and Assigned(Persisted.Find(Path,4)) and
        not Assigned(Persisted.Find(Path,3)),
        'nested breakpoint changes persisted in the parent breakpoint store');
    finally Persisted.Free end;
  end;

  function TestAsset(const Name: String): String;
  begin
    Result := ExpandFileName(ExtractFilePath(ParamStr(0))+'..\..\..\tests\lazarus\'+Name);
  end;
  function OpenChildren(Parent: TTreeNode): TTreeNode;
  begin
    Parent.Expand(False);
    Deadline := GetTickCount64+10000;
    while Assigned(Parent.GetFirstChild) and (Parent.GetFirstChild.Text='...') and
      (GetTickCount64<Deadline) do begin Application.ProcessMessages; Sleep(10) end;
    Result := Parent.GetFirstChild;
  end;
  function MatchItems(var Node: TTreeNode; Start, Count: Integer; const NameFormat: String): Boolean;
  var I: Integer;
  begin
    for I := Start to Start+Count-1 do begin
      if not Assigned(Node) or (Node.Text<>Format(NameFormat+' = %d',[I,I])) then Exit(False);
      Node := Node.GetNextSibling;
    end;
    Result := True;
  end;
  function ScopePage(Parent: TTreeNode; Start: Integer; ExpectMore: Boolean): TTreeNode;
  var Node: TTreeNode; Exact: Boolean;
  begin
    Result := nil;
    Node := OpenChildren(Parent);
    Exact := MatchItems(Node,Start,100,'item%.4d');
    if ExpectMore then begin
      Exact := Exact and Assigned(Node) and (Node.Text='More...') and (Node.GetNextSibling=nil);
      if Exact then Result := Node;
    end else Exact := Exact and (Node=nil);
    Check(Exact,Format('large scope page contains exactly items %d–%d (more expected %s)',
      [Start,Start+99,BoolToStr(ExpectMore,True)]));
  end;
  procedure CheckDebugpyList(Parent: TTreeNode);
  var Node, Range: TTreeNode; Exact: Boolean;
  begin
    Node := OpenChildren(Parent);
    Exact := Assigned(Node) and (Node.Text='special variables = ');
    if Assigned(Node) then Node := Node.GetNextSibling;
    Exact := Exact and Assigned(Node) and (Node.Text='function variables = ');
    if Assigned(Node) then Node := Node.GetNextSibling;
    Exact := MatchItems(Node,0,98,'%.3d') and Exact;
    Exact := Exact and Assigned(Node) and (Node.Text='More...') and (Node.GetNextSibling=nil);
    Check(Exact,'debugpy list page one contains its two groups and indices 0–97');
    if not Exact then Exit;
    Node := OpenChildren(Node);
    Exact := MatchItems(Node,98,2,'%.3d');
    Range := Node;
    Exact := Exact and Assigned(Range) and (Range.Text='more = [100:120]');
    if Assigned(Node) then Node := Node.GetNextSibling;
    Exact := Exact and Assigned(Node) and (Node.Text='len() = 120') and (Node.GetNextSibling=nil);
    Check(Exact,'debugpy list page two contains indices 98–99, its remaining range and length, with no third IDE page');
    if not Exact then Exit;
    Node := OpenChildren(Range);
    Check(MatchItems(Node,100,20,'%.3d') and (Node=nil),
      'debugpy remaining range contains exactly indices 100–119 and no further page');
  end;
  procedure DelayedPeer;
  var Folder, Kit, Script, Imported: String; Node, Next: TTreeNode; Bp: TPythonPoint; PageIndex: Integer;
  begin
    Folder := Base+'\delayed'; Kit := Folder+'\kit'; ForceDirectories(Kit);
    Script := Folder+'\run.py'; Imported := Folder+'\imported.py';
    TFile.WriteAllText(Script,'a = 1'#10'b = 2'#10);
    TFile.WriteAllText(Imported,'# preceding line'#10'value = 42'#10'other = 3'#10'last = 4'#10);
    TFile.WriteAllText(Kit+'\adapter.py',TFile.ReadAllText(TestAsset('python-debug-peer.py')));
    TFile.WriteAllText(Kit+'\debuggee.py','# unused by the test peer');
    S.Load(Base,Folder); S.Interpreter := InterpreterA;
    MainForm.OpenFile(Imported);
    MainForm.Editor.Text.CaretY := 1;
    MenuItem('Debug|Toggle Breakpoint').Click;
    MainForm.PythonDebugger.Start(S,Script,Folder,Kit,False,Folder);
    WaitState(dsRunning);
    Bp := MainForm.PythonDebugger.Point(Imported,1);
    Check(Assigned(Bp) and not Bp.Verified,'imported breakpoint starts unverified');
    MenuItem('Debug|Pause Python').Click;
    Check(not MenuItem('Debug|Pause Python').Enabled,'Pause disabled while waiting for threads');
    WaitText('threads timed out while requesting Pause.');
    Check((MainForm.PythonDebugger.State=dsRunning) and MenuItem('Debug|Pause Python').Enabled,
      'missing threads reply permits Pause retry');
    MenuItem('Debug|Pause Python').Click;
    Check(not MenuItem('Debug|Pause Python').Enabled,'Pause disabled while waiting for its reply');
    WaitText('pause timed out while requesting Pause.');
    Check((MainForm.PythonDebugger.State=dsRunning) and MenuItem('Debug|Pause Python').Enabled,
      'missing Pause reply permits retry');
    MenuItem('Debug|Pause Python').Click;
    Check(not MenuItem('Debug|Pause Python').Enabled,'Pause disabled while waiting for stopped');
    WaitText('Pause timed out waiting for the program to stop.');
    Check((MainForm.PythonDebugger.State=dsRunning) and MenuItem('Debug|Pause Python').Enabled,
      'acknowledged Pause without stopped permits retry');
    MenuItem('Debug|Pause Python').Click;
    WaitLine(Script,1);
    WaitText('first scope held');
    Bp := MainForm.PythonDebugger.Point(Imported,2);
    Check(Assigned(Bp) and Bp.Verified,'breakpoint event updates imported source in the debugger');
    MainForm.OpenFile(Imported);
    MenuItem('File|Close').Click;
    MainForm.OpenFile(Imported);
    Bp := MainForm.PythonDebugger.Point(Imported,2);
    Check(Assigned(Bp) and Bp.Verified,'relocated marker remains verified after closing and reopening its live tab');
    MainForm.Editor.Text.CaretY := 3;
    MenuItem('Debug|Toggle Breakpoint').Click;
    Bp := MainForm.PythonDebugger.Point(Imported,2);
    Check(Assigned(Bp) and Bp.Verified,'pending replacement keeps the confirmed marker');
    WaitText('fixture rejected breakpoint replacement');
    WaitText('old breakpoint event sent');
    Bp := MainForm.PythonDebugger.Point(Imported,4);
    Check(Assigned(Bp) and Bp.Verified and (Bp.AdapterId=0),'rejected replacement retains the old adapter ID');
    Bp := MainForm.PythonDebugger.Point(Imported,3);
    Check(Assigned(Bp) and not Bp.Verified,'rejected replacement leaves the new breakpoint unverified');
    MainForm.Editor.Text.CaretY := 3;
    MenuItem('Debug|Toggle Breakpoint').Click;
    WaitText('breakpoint retry accepted');
    Bp := MainForm.PythonDebugger.Point(Imported,2);
    Check(Assigned(Bp) and Bp.Verified and (Bp.AdapterId=1) and
      not Assigned(MainForm.PythonDebugger.Point(Imported,3)),'accepted retry replaces the confirmed breakpoint set');
    MainForm.PythonDebugger.SelectInspectionFrame(1);
    WaitLine(Script,2);
    WaitText('obsolete scope reply sent');
    Node := MainForm.PythonDebugger.Variables.Items.GetFirstNode;
    Check((MainForm.PythonDebugger.State=dsStopped) and Assigned(Node) and (Node.Text='Locals') and
      (Node.GetNextSibling=nil) and (Pos('scopes timed out',MainForm.PythonDebugger.Output)=0),
      'late scope after frame switch and deadline leaves active frame intact');
    if Assigned(Node) then begin
      Node.Expand(False);
      WaitText('fixture rejected variables');
      Check(not Node.Expanded and Assigned(Node.GetFirstChild) and (Node.GetFirstChild.Text='...'),
        'failed variable expansion can be reopened');
      for PageIndex := 0 to 29 do begin
        Next := ScopePage(Node,PageIndex*100,PageIndex<29);
        if Next=nil then Break;
        Node := Next;
      end;
    end;
    MainForm.PythonDebugger.Evaluate('slow',True);
    WaitText('evaluate timed out.');
    Check((MainForm.PythonDebugger.State=dsStopped) and
      (MainForm.PythonDebugger.Watches.Items.Count=1) and
      (MainForm.PythonDebugger.Watches.Items[0]='slow = <evaluation timed out>'),
      'slow watch reports timeout and leaves the session paused');
    // Ask the peer to release the old reply only after observing the timeout.
    MainForm.PythonDebugger.Evaluate('retry',False);
    WaitText('late evaluation reply sent');
    Check((MainForm.PythonDebugger.Watches.Items.Count=1) and
      (MainForm.PythonDebugger.Watches.Items[0]='slow = <evaluation timed out>'),
      'late evaluation cannot overwrite its timeout');
    WaitText('Evaluate: 42');
    MenuItem('Debug|Stop Debugging').Click;
    WaitState(dsEnded);
  end;
  procedure ImportedLive;
  var Folder, Script, Imported: String; Bp: TPythonPoint;
  begin
    Folder := Base+'\import'; ForceDirectories(Folder);
    Script := Folder+'\run.py'; Imported := Folder+'\imported.py';
    TFile.WriteAllText(Script,'import imported'#10'imported.run()'#10);
    TFile.WriteAllText(Imported,'def run():'#10'    # breakpoint requested here'#10+
      '    value = 42'#10'    return value'#10);
    S.Load(Base,Folder); S.Interpreter := InterpreterA; S.Save;
    MainForm.OpenFile(Imported); MainForm.Editor.Text.CaretY := 2;
    MenuItem('Debug|Toggle Breakpoint').Click;
    MainForm.OpenFile(Script);
    StartDebug('Debug|Debug Current Python File');
    WaitLine(Imported,1);
    Bp := MainForm.PythonDebugger.Point(Imported,1);
    Check(Assigned(Bp) and Bp.Verified and (Bp.Line=2),'debugpy relocates a breakpoint in an imported module');
    if Assigned(MainForm.Editor) and SameFileName(MainForm.Editor.FileName,Imported) then
      MenuItem('File|Close').Click;
    MainForm.OpenFile(Imported);
    Bp := MainForm.PythonDebugger.Point(Imported,1);
    Check(Assigned(Bp) and Bp.Verified,'live debugpy relocation survives closing and reopening the module');
    MenuItem('Debug|Continue').Click;
    WaitState(dsEnded);
  end;
  // Live stops with Spiderweb shown reveal Source at the stop line: a step
  // into a module that is not open, then a step out to the open script.
  procedure SpiderLive;
  var Folder, Script, Module: String; Tabs: TControl;
    procedure ShowGraph;
    begin
      MenuItem('View|Spiderweb').Click;
      Application.ProcessMessages;
      Check(not Tabs.Visible,'Spiderweb hides Source before the live Python step');
    end;
  begin
    Folder := Base+'\spider'; ForceDirectories(Folder);
    Script := Folder+'\run.py'; Module := Folder+'\helper.py';
    TFile.WriteAllText(Script,'import helper'#10'x = helper.twice(3)'#10'print(x)'#10);
    TFile.WriteAllText(Module,'def twice(v):'#10'    r = v * 2'#10'    return r'#10);
    S.Load(Base,Folder); S.Interpreter := InterpreterA; S.Save;
    MainForm.OpenFile(Script); MainForm.Editor.Text.CaretY := 2;
    MenuItem('Debug|Toggle Breakpoint').Click;
    StartDebug('Debug|Debug Current Python File');
    WaitLine(Script,2);
    Check(MainForm.FindEditor(Module)=nil,'the stepped-into module is not open before the step');
    Tabs := MainForm.EditorPageControlLeft;
    ShowGraph;
    MenuItem('Debug|Step Into').Click; WaitLine(Module,2);
    Check(Tabs.Visible and SameFileName(MainForm.Editor.FileName,Module),
      'a live Python stop in a closed file with Spiderweb shown reveals Source at the stop line');
    ShowGraph;
    MenuItem('Debug|Step Out').Click; WaitLine(Script,2);
    Check(Tabs.Visible and SameFileName(MainForm.Editor.FileName,Script),
      'a live Python stop in an open file with Spiderweb shown reveals Source at the stop line');
    MenuItem('Debug|Continue').Click;
    WaitState(dsEnded);
  end;
  procedure OwnerClose;
  var Path, PidFile: String; SavedPrompt: TSavePrompt; Child: THandle;
  begin
    Path := A+'\owner.py'; PidFile := A+'\debuggee.pid';
    TFile.WriteAllText(Path,'import os'#10'from pathlib import Path'#10+
      'Path("debuggee.pid").write_text(str(os.getpid()))'#10'stop_here = True'#10);
    MainForm.OpenFile(Path); MainForm.Editor.Text.CaretY := 4;
    MenuItem('Debug|Toggle Breakpoint').Click;
    StartDebug('Debug|Debug Current Python File');
    WaitLine(Path,4);
    Child := OpenProcess(SYNCHRONIZE,False,StrToIntDef(Trim(TFile.ReadAllText(PidFile)),0));
    Check(Child<>0,'opened handle of live owner debuggee');
    try
      MainForm.OpenFile(PyB);
      MenuItem('File|Close Folder').Click;
      Check(MainForm.PythonDebugger.State=dsStopped,'closing unrelated folder keeps owning session paused');
      MainForm.OpenFile(Path);
      MainForm.Editor.Text.Modified := True;
      SavedPrompt := SavePrompt; SavePrompt := CancelSave;
      try MenuItem('File|Close Folder').Click finally SavePrompt := SavedPrompt end;
      Check((MainForm.PythonDebugger.State=dsStopped) and Assigned(MainForm.Editor) and
        SameFileName(MainForm.Editor.FileName,Path),'cancel save keeps owner and debugger open');
      MainForm.Editor.Text.Modified := False;
      MenuItem('File|Close Folder').Click;
      WaitState(dsEnded);
      Check((Child<>0) and (WaitForSingleObject(Child,2000)=WAIT_OBJECT_0),
        'closing owner ends the owned debuggee and its console');
    finally if Child<>0 then CloseHandle(Child) end;
  end;
  procedure IDECloseLive;
  var Folder, Path, PidFile: String; Child: THandle;
  begin
    Folder := Base+'\ide-close'; ForceDirectories(Folder);
    Path := Folder+'\close.py'; PidFile := Folder+'\debuggee.pid';
    TFile.WriteAllText(Path,'import os'#10'from pathlib import Path'#10+
      'Path("debuggee.pid").write_text(str(os.getpid()))'#10'stop_here = True'#10);
    S.Load(Base,Folder); S.Interpreter := InterpreterA; S.Save;
    MainForm.OpenFile(Path); MainForm.Editor.Text.CaretY := 4;
    MenuItem('Debug|Toggle Breakpoint').Click;
    StartDebug('Debug|Debug Current Python File');
    WaitLine(Path,4);
    Child := OpenProcess(SYNCHRONIZE,False,StrToIntDef(Trim(TFile.ReadAllText(PidFile)),0));
    Check(Child<>0,'opened handle of the debuggee before IDE exit');
    try
      MenuItem('File|Exit').Click;
      Check(MainForm.PythonDebugger.State=dsClosing,'IDE exit initiates debugger shutdown');
      WaitState(dsEnded);
      Check((Child<>0) and (WaitForSingleObject(Child,2000)=WAIT_OBJECT_0),
        'IDE exit shuts down the owned debuggee');
      Check(MainForm.CloseQuery,'IDE can close after debugger shutdown');
    finally if Child<>0 then CloseHandle(Child) end;
  end;
  procedure ConsoleLive;
  var Folder, Path, PidFile: String; Writer: TProcess;
  begin
    Folder := Base+'\console'; ForceDirectories(Folder);
    Path := Folder+'\ask.py'; PidFile := Folder+'\debuggee.pid';
    TFile.WriteAllText(Path,'import os'#10'from pathlib import Path'#10+
      'Path("debuggee.pid").write_text(str(os.getpid()))'#10+
      'answer = input("Answer? ")'#10'print(answer)'#10);
    S.Load(Base,Folder); S.Interpreter := InterpreterA; S.Save;
    MainForm.OpenFile(Path);
    MainForm.Editor.Text.CaretY := 4; MenuItem('Debug|Toggle Breakpoint').Click;
    MainForm.Editor.Text.CaretY := 5; MenuItem('Debug|Toggle Breakpoint').Click;
    StartDebug('Debug|Debug Current Python File');
    WaitLine(Path,4);
    MenuItem('Debug|Continue').Click;
    Writer := TProcess.Create(nil);
    try
      Writer.Executable := InterpreterA;
      Writer.Parameters.Add(TestAsset('python-debug-console-input.py'));
      Writer.Parameters.Add(Trim(TFile.ReadAllText(PidFile)));
      Writer.Options := [poWaitOnExit,poNoConsole];
      Writer.Execute;
      Check(Writer.ExitStatus=0,'keystrokes delivered to the IDE-owned dedicated console');
    finally Writer.Free end;
    WaitLine(Path,5);
    MainForm.PythonDebugger.Evaluate('answer',False);
    WaitText('Evaluate: ''M7 answer''');
    MenuItem('Debug|Continue').Click;
    WaitState(dsEnded);
  end;

  function FocusEditor: Boolean;
  begin
    Windows.SetForegroundWindow(MainForm.Handle);
    MainForm.Editor.Text.SetFocus;
    Result := (Windows.GetForegroundWindow=MainForm.Handle) and
      (Windows.GetFocus=MainForm.Editor.Text.Handle);
  end;
  procedure Shortcut(Key: Word);
  var Msg: TLMKey;
  begin
    Timer := SetTimer(0,0,100,@AcceptTrust);
    try
      if FocusEditor then begin
        Keybd_Event(Key,0,0,0);
        Keybd_Event(Key,0,KEYEVENTF_KEYUP,0);
        Application.ProcessMessages;
        WriteLn('INPUT physical shortcut ',Key,' sent');
      end else begin
        WriteLn('SKIP physical shortcut ',Key,' because the IDE editor could not take foreground focus');
        Msg := Default(TLMKey);
        Msg.Msg := LM_KEYDOWN; Msg.CharCode := Key;
        WriteLn('FALLBACK LCL shortcut ',Key);
        Check(MainForm.IsShortcut(Msg),'LCL shortcut '+IntToStr(Key)+' dispatched');
      end;
    finally KillTimer(0,Timer) end;
  end;
  procedure GutterClick(Line: Integer; MessagesOnly: Boolean = False);
  var Edit: TEditor; Mark: TSynGutterMarks; Pt, ScreenPt, Original: TPoint; XY: LPARAM;
  begin
    Edit := MainForm.Editor;
    Edit.Text.TopLine := 1;
    Mark := TSynGutterMarks(Edit.Text.Gutter.Parts.ByClass[TSynGutterMarks,0]);
    Pt := Edit.Text.RowColumnToPixels(Classes.Point(1,Line));
    Pt.X := Mark.Left+Mark.Width div 2;
    Pt.Y := Pt.Y+Edit.Text.LineHeight div 2;
    ScreenPt := Edit.Text.ClientToScreen(Pt);
    if not MessagesOnly and FocusEditor and (WindowFromPoint(ScreenPt)=Edit.Text.Handle) then begin
      GetCursorPos(Original);
      try
        SetCursorPos(ScreenPt.X,ScreenPt.Y);
        Mouse_Event(MOUSEEVENTF_LEFTDOWN,0,0,0,0);
        Mouse_Event(MOUSEEVENTF_LEFTUP,0,0,0,0);
        Application.ProcessMessages;
        WriteLn('INPUT physical gutter click sent for ',Edit.FileName);
      finally SetCursorPos(Original.X,Original.Y) end;
    end else begin
      if MessagesOnly then WriteLn('INPUT Win32 gutter messages for ',Edit.FileName)
      else begin
        WriteLn('SKIP physical gutter click because the IDE gutter was not foreground and unobscured: ',Edit.FileName);
        WriteLn('FALLBACK Win32 gutter messages for ',Edit.FileName);
      end;
      XY := MakeLParam(Pt.X,Pt.Y);
      SendMessageW(Edit.Text.Handle,WM_LBUTTONDOWN,MK_LBUTTON,XY);
      SendMessageW(Edit.Text.Handle,WM_LBUTTONUP,0,XY);
    end;
  end;
  procedure OfflineBreakpointRouting;
  var Msg: TLMKey;
  begin
    // Exercise the real marks gutter and form dispatch without foreground input.
    MainForm.Editor.Text.CaretY := 1;
    GutterClick(1,True);
    Check(Assigned(MainForm.PythonDebugger.Point(PyB,1)) and
      not Assigned(MainForm.PythonDebugger.Point(PyA,1)),
      'Win32 gutter messages set only the active root breakpoint');
    Msg := Default(TLMKey);
    Msg.Msg := LM_KEYDOWN;
    Msg.CharCode := VK_F4;
    Check(MainForm.IsShortcut(Msg) and not Assigned(MainForm.PythonDebugger.Point(PyB,1)) and
      Assigned(MainForm.PythonDebugger.Point(PyA,2)),
      'LCL F4 clears only the second root breakpoint');
    MenuItem('File|Close').Click;
    MainForm.OpenFile(PyB);
    Check(not Assigned(MainForm.PythonDebugger.Point(PyB,1)) and
      Assigned(MainForm.PythonDebugger.Point(PyA,2)),
      'reopening same-named source preserves per-root breakpoint state');
  end;
  procedure MixedNative;
  var Native, Gcc: String; Profile: TdevCompilerSet; Points: TArray<Integer>;
    procedure WaitNativeLine(Line: Integer);
    begin
      Deadline := GetTickCount64+30000;
      while (MainForm.Debugger.ExecutionLine(Native)<>Line) and
        (GetTickCount64<Deadline) do begin Application.ProcessMessages; Sleep(10) end;
      Check(MainForm.Debugger.Running and (MainForm.Debugger.ExecutionLine(Native)=Line),
        'GDB stopped at native line '+IntToStr(Line));
    end;
  begin
    Gcc := ExpandFileName(ExtractFilePath(ParamStr(0))+'..\..\toolchains\winlibs-gcc\bin');
    Profile := TdevCompilerSet.Create(Gcc,False);
    MainForm.cmbCompilers.ItemIndex := MainForm.cmbCompilers.Items.AddObject(Profile.Name,Profile);
    MainForm.cmbCompilers.OnChange(MainForm.cmbCompilers);
    Native := Base+'\mixed.cpp';
    TFile.WriteAllText(Native,'int main() {'#10'    int a = 1;'#10'    a += 2;'#10'    return a;'#10'}'#10);
    MainForm.OpenFile(Native);
    GutterClick(4);
    Points := MainForm.Debugger.BreakpointLines(Native);
    Check((Length(Points)=1) and (Points[0]=4),'native gutter sets the correct breakpoint');
    MainForm.Editor.Text.CaretY := 4;
    Shortcut(VK_F4);
    Check(Length(MainForm.Debugger.BreakpointLines(Native))=0,'native F4 clears the breakpoint');
    Shortcut(VK_F4);
    MenuItem('Execute|Compile').Click;
    MainForm.OpenFile(PyA);
    Check(not MenuItem('Debug|Start Debugging').Enabled,'switch to Python while native build is active');
    Deadline := GetTickCount64+30000;
    while not MenuItem('Debug|Start Debugging').Enabled and (GetTickCount64<Deadline) do begin
      Application.ProcessMessages; Sleep(10);
    end;
    Check(MenuItem('Debug|Start Debugging').Enabled and MenuItem('Debug|Debug Current Python File').Enabled,
      'build completion restores Python Start with no tab switch');
    GutterClick(1);
    Check(Assigned(MainForm.PythonDebugger.Point(PyA,1)),'Python gutter sets the correct breakpoint');
    MainForm.Editor.Text.CaretY := 1;
    Shortcut(VK_F4);
    Check(not Assigned(MainForm.PythonDebugger.Point(PyA,1)),'Python F4 clears the breakpoint');
    MainForm.OpenFile(Native);
    Shortcut(VK_F5);
    WaitNativeLine(2);
    MainForm.OpenFile(PyA);
    Check(not MenuItem('Debug|Start Debugging').Enabled and MenuItem('Debug|Continue').Enabled,
      'GDB remains live and owns run control on a Python tab');
    Shortcut(VK_F6);
    WaitNativeLine(4);
    MainForm.OpenFile(PyA);
    MenuItem('Debug|Stop Debugging').Click;
    Check(not MainForm.Debugger.Running and MenuItem('Debug|Start Debugging').Enabled and
      MenuItem('Debug|Debug Current Python File').Enabled,'GDB Stop restores Start on the same Python tab');
    Shortcut(VK_F5);
    WaitLine(PyA,2);
    MainForm.OpenFile(Native);
    Check(MenuItem('Debug|Continue').Enabled and not MenuItem('Debug|Start Debugging').Enabled,
      'Python remains live and owns run control on a C++ tab');
    Shortcut(VK_F6);
    WaitState(dsEnded);
    Check(Pos('Program exited with code 0',MainForm.PythonDebugger.Output)>0,
      'Continue from the C++ tab finishes the Python debuggee');
  end;

  procedure InspectionLive;
  var Path: String; Node: TTreeNode; Count: Integer;
  begin
    Path := Base+'\inspection\inspect.py'; ForceDirectories(ExtractFileDir(Path));
    TFile.WriteAllText(Path,'def inner():'#10+
      '    value = [list(range(120)), {"nested": [1, 2]}]'#10+
      '    value.append(3)'#10+'    return len(value)'#10+
      'def outer():'#10+'    return inner()'#10+
      'counter = 0'#10+'result = outer()'#10+'print(result)'#10);
    S.Load(Base,ExtractFileDir(Path)); S.Interpreter := InterpreterA; S.Save;
    MainForm.OpenFile(Path); MainForm.Editor.Text.CaretY := 8;
    MenuItem('Debug|Toggle Breakpoint').Click;
    StartDebug('Debug|Debug Current Python File');
    WaitLine(Path,8);
    Check(MenuItem('Debug|Step Into').Enabled and MenuItem('Debug|Next Line').Enabled and
      MenuItem('Debug|Step Out').Enabled and not MenuItem('Debug|Pause Python').Enabled,'paused run controls');
    MenuItem('Debug|Step Into').Click; WaitLine(Path,6);
    MenuItem('Debug|Step Into').Click; WaitLine(Path,2);
    MenuItem('Debug|Next Line').Click; WaitLine(Path,3);
    Check(MainForm.PythonDebugger.Stack.Items.Count>=3,'nested call stack');
    MainForm.PythonDebugger.SelectInspectionFrame(1); WaitLine(Path,6);
    MainForm.PythonDebugger.SelectInspectionFrame(0); WaitLine(Path,3);
    Deadline := GetTickCount64+10000;
    while (MainForm.PythonDebugger.Variables.Items.Count=0) and (GetTickCount64<Deadline) do begin
      Application.ProcessMessages; Sleep(10);
    end;
    Node := MainForm.PythonDebugger.Variables.Items.GetFirstNode;
    Check(Assigned(Node),'scopes loaded');
    if Assigned(Node) then begin
      Node.Expand(False);
      Deadline := GetTickCount64+10000;
      while (Assigned(Node.GetFirstChild) and (Node.GetFirstChild.Text='...')) and (GetTickCount64<Deadline) do begin
        Application.ProcessMessages; Sleep(10);
      end;
      Check(Assigned(Node.GetFirstChild) and (Node.GetFirstChild.Text<>'...'),'variables loaded lazily');
      Node := Node.GetFirstChild;
      while Assigned(Node) and (Pos('value =',Node.Text)=0) do Node := Node.GetNextSibling;
      Check(Assigned(Node),'local nested value visible');
      if Assigned(Node) then begin
        Node.Expand(False); Deadline := GetTickCount64+10000;
        while (Assigned(Node.GetFirstChild) and (Node.GetFirstChild.Text='...')) and (GetTickCount64<Deadline) do begin
          Application.ProcessMessages; Sleep(10);
        end;
        Count := 0; Node := Node.GetFirstChild;
        while Assigned(Node) do begin Inc(Count); Node := Node.GetNextSibling end;
        Check(Count>=2,'nested variables expanded');
        Node := MainForm.PythonDebugger.Variables.Items.GetFirstNode;
        Node := Node.GetFirstChild;
        while Assigned(Node) and (Pos('value =',Node.Text)=0) do Node := Node.GetNextSibling;
        if Assigned(Node) then Node := Node.GetFirstChild;
        while Assigned(Node) and (Pos('0 =',Node.Text)=0) do Node := Node.GetNextSibling;
        Check(Assigned(Node),'nested list available');
        if Assigned(Node) then CheckDebugpyList(Node);
      end;
    end;
    MainForm.PythonDebugger.Evaluate('(globals().__setitem__("lapis_effect", 42), 42)[1]',False);
    WaitText('Evaluate: 42');
    MainForm.PythonDebugger.Evaluate('(globals().__setitem__("lapis_effect", globals().get("lapis_effect", 0)+1), globals().get("lapis_effect"))[1]',True);
    Deadline := GetTickCount64+10000;
    while ((MainForm.PythonDebugger.Watches.Items.Count=0) or
      (Pos('= 43',MainForm.PythonDebugger.Watches.Items[0])=0)) and (GetTickCount64<Deadline) do begin
      Application.ProcessMessages; Sleep(10);
    end;
    Check((MainForm.PythonDebugger.Watches.Items.Count=1) and
      (Pos('= 43',MainForm.PythonDebugger.Watches.Items[0])>0),'explicit side-effecting watch');
    MainForm.PythonDebugger.Evaluate('"x"*20000',False);
    WaitText('...');
    MenuItem('Debug|Step Out').Click; WaitReady('step out');
    MainForm.PythonDebugger.Evaluate('lapis_effect',False);
    WaitText('Evaluate: 43');
    Check(Pos('<not evaluated>',MainForm.PythonDebugger.Watches.Items[0])>0,'watch not refreshed automatically');
    MenuItem('Debug|Continue').Click; WaitState(dsEnded);
    Path := Base+'\inspection\pause.py';
    TFile.WriteAllText(Path,'import time'#10+'for i in range(1000):'#10+'    time.sleep(0.02)'#10);
    MainForm.OpenFile(Path); StartDebug('Debug|Debug Current Python File'); WaitState(dsRunning);
    Deadline := GetTickCount64+1000;
    while GetTickCount64<Deadline do begin Application.ProcessMessages; Sleep(10) end;
    Check(MenuItem('Debug|Pause Python').Enabled,'pause enabled while running');
    MenuItem('Debug|Pause Python').Click; WaitReady('pause');
    MenuItem('Debug|Stop Debugging').Click; WaitState(dsEnded);
    Check(Pos('NoMoreMessages',MainForm.PythonDebugger.Output)=0,'stop hides expected disconnect diagnostic');
    Path := Base+'\inspection\exception.py';
    TFile.WriteAllText(Path,'try:'#10+'    raise ValueError("handled")'#10+
      'except ValueError:'#10+'    pass'#10+'raise RuntimeError("uncaught")'#10);
    MainForm.OpenFile(Path); StartDebug('Debug|Debug Current Python File');
    WaitLine(Path,5);
    Check(MenuItem('Debug|Break on Raised Exceptions').Enabled and
      not MenuItem('Debug|Break on Raised Exceptions').Checked,'raised filter advertised and off');
    MenuItem('Debug|Break on Raised Exceptions').Click;
    Deadline := GetTickCount64+10000;
    while not MenuItem('Debug|Break on Raised Exceptions').Checked and (GetTickCount64<Deadline) do begin
      Application.ProcessMessages; Sleep(10);
    end;
    Check(MenuItem('Debug|Break on Raised Exceptions').Checked,'raised filter enabled explicitly');
    MenuItem('Debug|Break on Raised Exceptions').Click;
    Deadline := GetTickCount64+10000;
    while MenuItem('Debug|Break on Raised Exceptions').Checked and (GetTickCount64<Deadline) do begin
      Application.ProcessMessages; Sleep(10);
    end;
    Check(not MenuItem('Debug|Break on Raised Exceptions').Checked,'raised filter disabled explicitly');
    MenuItem('Debug|Continue').Click; WaitState(dsEnded);
    Check(Pos('Program exited with code',MainForm.PythonDebugger.Output)>0,'exception exit reported');
    Path := Base+'\inspection\raised.py';
    TFile.WriteAllText(Path,'try:'#10+'    raise ValueError("handled")'#10+
      'except ValueError:'#10+'    pass'#10+'print("finished")'#10);
    MainForm.OpenFile(Path); MainForm.Editor.Text.CaretY := 1;
    MenuItem('Debug|Toggle Breakpoint').Click;
    StartDebug('Debug|Debug Current Python File'); WaitLine(Path,1);
    MenuItem('Debug|Break on Raised Exceptions').Click;
    Deadline := GetTickCount64+10000;
    while not MenuItem('Debug|Break on Raised Exceptions').Checked and (GetTickCount64<Deadline) do begin
      Application.ProcessMessages; Sleep(10);
    end;
    Check(MenuItem('Debug|Break on Raised Exceptions').Checked,'raised filter enabled for handled exception');
    MenuItem('Debug|Continue').Click; WaitLine(Path,2);
    Check(True,'handled exception stops with raised filter');
    MenuItem('Debug|Break on Raised Exceptions').Click;
    Deadline := GetTickCount64+10000;
    while MenuItem('Debug|Break on Raised Exceptions').Checked and (GetTickCount64<Deadline) do begin
      Application.ProcessMessages; Sleep(10);
    end;
    MenuItem('Debug|Continue').Click; WaitState(dsEnded);
  end;
begin
  A := Base+'\project A'; B := Base+'\project B'; ForceDirectories(A); ForceDirectories(B);
  PyA := A+'\main.py'; PyB := B+'\main.py'; Cpp := Base+'\native.cpp';
  TFile.WriteAllText(A+'\lapis-project.json','{"format":1,"python":{"entry":"main.py"}}');
  TFile.WriteAllText(B+'\lapis-project.json','{"format":1,"python":{"entry":"main.py"}}');
  TFile.WriteAllText(PyA,'x=1'#10'print("root A")'#10);
  TFile.WriteAllText(PyB,'print("root B")'#10);
  TFile.WriteAllText(Cpp,'int main() { return 0; }'#10);
  if InterpreterA<>'' then begin S.Load(Base,A); S.Interpreter := InterpreterA; S.Save end;
  if InterpreterB<>'' then begin S.Load(Base,B); S.Interpreter := InterpreterB; S.Save end;
  ForceDirectories(Base);
  TFile.WriteAllText(Base+'\devcpp.ini','[Options]'#13#10'Style=10'#13#10);
  Application.CreateForm(TMainForm,MainForm);
  OldPrompts := UseFormPrompts; UseFormPrompts := True;
  Files := TStringList.Create; Before := TStringList.Create; After := TStringList.Create;
  try
    MainForm.Show;
    while Assigned(MainForm.Editor) do begin
      MainForm.Editor.Text.Modified := False; MenuItem('File|Close').Click;
    end;
    Check(MainForm.Editor=nil,'no editor has no Python target');
    MainForm.OpenFile(Cpp);
    MainForm.Debugger.ToggleBreakpoint(Cpp,1);
    MainForm.Debugger.AddWatch('keep_watch');
    MainForm.Debugger.RememberCommand('info frame');
    Files.Add(Cpp);
    MainForm.Debugger.ExportState(Before,'',Files,True);
    MainForm.OpenPythonFolder(A); MainForm.OpenPythonFolder(B);
    MainForm.OpenFile(PyA);
    Check(MenuItem('Debug|Start Debugging').Enabled and MenuItem('Debug|Debug Current Python File').Enabled,
      'Python start actions enabled');
    E := MainForm.Editor; E.Text.CaretY := 2;
    MenuItem('Debug|Toggle Breakpoint').Click;
    Check(Assigned(MainForm.PythonDebugger.Point(PyA,2)),'Python menu toggles breakpoint');
    E.Text.TextBetweenPoints[Classes.Point(1,1),Classes.Point(1,1)] := '# inserted'+LineEnding;
    Check(Assigned(MainForm.PythonDebugger.Point(PyA,3)),'editor insertion moves breakpoint');
    E.Text.Modified := False;
    TFile.WriteAllText(PyA,'x=1'#10'print("root A")'#10'# external change'#10);
    MainForm.CheckDiskChanges;
    Check(Assigned(MainForm.PythonDebugger.Point(PyA,2)),'external reload restores saved breakpoint');
    MainForm.OpenFile(Cpp);
    E.Text.OnGutterClick(E.Text.Gutter,0,0,1,nil);
    Check(Assigned(MainForm.PythonDebugger.Point(PyA,1)),'gutter routes to its owning Python editor');
    E.Text.OnGutterClick(E.Text.Gutter,0,0,1,nil);
    Check(not MenuItem('Debug|Debug Current Python File').Enabled,'C++ has no Python debug target');
    MainForm.OpenFile(PyB);
    Check(not Assigned(MainForm.PythonDebugger.Point(PyB,2)),'second root has independent breakpoints');
    if not Live then OfflineBreakpointRouting;
    S.Load(Base,A);
    Check(S.Executable=InterpreterA,'first interpreter retained');
    S.Load(Base,B);
    Check(S.Executable=InterpreterB,'second interpreter retained');
    if Live then begin
      MainForm.OpenFile(PyA);
      StartDebug('Debug|Start Debugging');
      WaitState(dsStopped);
      Check(MainForm.PythonDebugger.Root=A,'session captured first root');
      MainForm.OpenFile(PyB);
      Check(MenuItem('Debug|Stop Debugging').Enabled and MenuItem('Debug|Continue').Enabled and
        not MenuItem('Debug|Start Debugging').Enabled,'controls follow live session across roots');
      Check(MainForm.PythonDebugger.Root=A,'switching root does not redirect session');
      MenuItem('Debug|Continue').Click;
      WaitState(dsEnded);
      Check(Pos('Program exited with code 0',MainForm.PythonDebugger.Output)>0,'exit code displayed');
      S.Load(Base,B);
      S.Interpreter := B+'\missing\Scripts\python.exe'; S.Save;
      MenuItem('Debug|Start Debugging').Click;
      Check(not MainForm.PythonDebugger.Active and
        (Pos('Tools > Python Interpreter',MainForm.PythonDebugger.Output)>0),'moved interpreter rejected');
      S.Interpreter := InterpreterB; S.Save;
      MainForm.Editor.Text.CaretY := 1;
      MenuItem('Debug|Toggle Breakpoint').Click;
      StartDebug('Debug|Start Debugging');
      WaitState(dsStopped);
      Check((MainForm.PythonDebugger.Root=B) and
        (Pos(InterpreterB,MainForm.PythonDebugger.Output)>0),'second root uses its own interpreter');
      MenuItem('Debug|Toggle Breakpoint').Click;
      MenuItem('Debug|Stop Debugging').Click;
      WaitState(dsEnded);
      Solo := Base+'\standalone\solo.py'; ForceDirectories(ExtractFileDir(Solo));
      TFile.WriteAllText(Solo,'print("standalone")'#10);
      S.Load(Base,ExtractFileDir(Solo)); S.Interpreter := InterpreterA; S.Save;
      MainForm.OpenFile(Solo);
      StartDebug('Debug|Debug Current Python File');
      WaitState(dsEnded);
      Check(Pos('Program exited with code 0',MainForm.PythonDebugger.Output)>0,'standalone file exits normally');
      NestedCurrentFile;
      InspectionLive;
      DelayedPeer;
      ImportedLive;
      SpiderLive;
      ConsoleLive;
      OwnerClose;
    end;
    C := Base+'\missing entry'; ForceDirectories(C);
    TFile.WriteAllText(C+'\lapis-project.json','{"format":1,"python":{"entry":"missing.py"}}');
    TFile.WriteAllText(C+'\other.py','pass'#10);
    MainForm.OpenPythonFolder(C); MainForm.OpenFile(C+'\other.py');
    MenuItem('Debug|Start Debugging').Click;
    Check(not MainForm.PythonDebugger.Active and (Pos('entry point is missing',MainForm.PythonDebugger.Output)>0),
      'missing project entry rejected');
    MainForm.Debugger.ExportState(After,'',Files,True);
    Check(Before.Text=After.Text,'Python operations leave GDB breakpoints, watches and history untouched');
    if Live then begin
      MainForm.OpenPythonFolder(A);
      MixedNative;
      IDECloseLive;
      WriteLn('LIVE PYTHON DEBUG SUITE COMPLETED');
    end;
  finally
    if MainForm.PythonDebugger.Active then begin
      MainForm.PythonDebugger.Stop;
      Deadline := GetTickCount64+5000;
      while MainForm.PythonDebugger.Active and (GetTickCount64<Deadline) do begin
        Application.ProcessMessages; Sleep(10);
      end;
    end;
    Files.Free; Before.Free; After.Free; UseFormPrompts := OldPrompts;
    MainForm.Free; MainForm := nil;
  end;
end;
end.
