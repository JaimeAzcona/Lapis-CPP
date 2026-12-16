// SPDX-License-Identifier: GPL-2.0-or-later
unit PythonDebugEditorTests;
{$mode delphi}{$H+}{$codepage utf8}
interface
type TDebugCheck = procedure(Ok: Boolean; const Name: String);
procedure TestPythonDebugModel(const Base: String; Check: TDebugCheck);
procedure TestPythonDebugUI(const Base, InterpreterA, InterpreterB: String; Live: Boolean; Check: TDebugCheck);
implementation
uses Windows, Classes, SysUtils, FpcFiles, Forms, Dialogs, Controls, StdCtrls, Menus, fpjson, LclEditor, LclMain,
  LclDebugState, LclPythonDebug, PythonDebugModel, PythonEnvironment, DapProtocol, LclPrompt;

procedure TestPythonDebugModel(const Base: String; Check: TDebugCheck);
var A,B,Config,Path,Other: String; P,Q: TPythonPoints; V: TJSONArray;
  R: TJSONObject; Point: TPythonPoint;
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
    while (MainForm.PythonDebugger.State<>Wanted) and (GetTickCount64<Deadline) do begin
      Application.ProcessMessages; Sleep(10);
    end;
    Check(MainForm.PythonDebugger.State=Wanted,'debug state '+IntToStr(Ord(Wanted))+' '+MainForm.PythonDebugger.Output);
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
