// SPDX-License-Identifier: GPL-2.0-or-later
unit PythonDebugEditorTests;
{$mode delphi}{$H+}{$codepage utf8}
interface
type TDebugCheck = procedure(Ok: Boolean; const Name: String);
procedure TestPythonDebugModel(const Base: String; Check: TDebugCheck);
procedure TestPythonDebugUI(const Base, InterpreterA, InterpreterB: String; Live: Boolean; Check: TDebugCheck);
implementation
uses Windows, Classes, SysUtils, FpcFiles, Forms, Dialogs, Controls, StdCtrls, ComCtrls, Menus, fpjson, LclEditor, LclMain,
  LclDebugState, LclPythonDebug, PythonDebugModel, PythonEnvironment, DapProtocol, LclPrompt;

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
    Check(MainForm.PythonDebugger.State=Wanted,'debug state '+IntToStr(Ord(Wanted))+' '+MainForm.PythonDebugger.Output);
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
  var Path, Folder: String;
  begin
    Folder := A+'\nested';
    ForceDirectories(Folder);
    TFile.WriteAllText(Folder+'\pyproject.toml','[project]'#10'name = "nested"'#10);
    Path := Folder+'\current.py';
    TFile.WriteAllText(Path,'value = 1'#10'print(value)'#10'print("done")'#10);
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
    MainForm.Editor.Text.CaretY := 3;
    MenuItem('Debug|Toggle Breakpoint').Click;
    MenuItem('Debug|Continue').Click;
    WaitState(dsEnded);
    MenuItem('File|Close').Click;
    MainForm.OpenFile(Path);
    Check(Assigned(MainForm.PythonDebugger.Point(Path,2)) and
      not Assigned(MainForm.PythonDebugger.Point(Path,3)),'nested breakpoint changes survive reopening');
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
        if Assigned(Node) then begin
          Node.Expand(False); Deadline := GetTickCount64+10000;
          while (Assigned(Node.GetFirstChild) and (Node.GetFirstChild.Text='...')) and (GetTickCount64<Deadline) do begin
            Application.ProcessMessages; Sleep(10);
          end;
          Node := Node.GetFirstChild; Count := 0;
          while Assigned(Node) and (Node.Text<>'More...') do begin Inc(Count); Node := Node.GetNextSibling end;
          Check((Count=100) and Assigned(Node),'large list displays a bounded first page');
          if Assigned(Node) then begin
            Node.Expand(False);
            Check(Assigned(Node.GetFirstChild),'next variable page loaded');
          end;
        end;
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
