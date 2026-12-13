// SPDX-License-Identifier: GPL-2.0-or-later
// Win64 LCL binding of the MI2 session in Debugger.pas and DebugReader.pas.
unit LclDebug;

{$mode delphi}{$H+}

interface

uses Windows, Classes, SysUtils, Forms, ComCtrls, StdCtrls, Controls, Graphics,
  SynEdit, SynEditMiscClasses, SynEditMarks, CompilerProfile, LclEditor, DebugReader, LclCPU;

type
  TCommandEdit = class(TEdit)
  protected
    procedure KeyUpAfterInterface(var Key: Word; Shift: TShiftState); override;
  public
    OnSubmit: TNotifyEvent;
  end;

  TDebugController = class
  private
    FCPU: TCPUForm;
    FConsoleText: String;
    FProcess, FInput, FJob: THandle;
    FSession, FToken, FLine: Integer;
    FSource, FRoot: String;
    FStopped, FStopping: Boolean;
    FPane, FWatchPane: TTabSheet;
    FOutput: TMemo;
    FField: TCommandEdit;
    FWatchList: TListBox;
    FPending, FBreakpoints, FWatches: TStringList;
    procedure RefreshCPU(Sender: TObject);
    function Active: Boolean;
    procedure Receive(R: TMIRecord; Session: Integer);
    procedure HandleStop(R: TMIRecord);
    procedure Send(const Command: String; const Tag: String = '');
    procedure Stop;
    procedure WriteLine(const S: String);
    procedure Command(Sender: TObject);
    procedure RefreshWatches;
    procedure MarkLine(Sender: TObject; Line: Integer; var Special: Boolean; Markup: TSynSelectedColor);
    procedure Gutter(Sender: TObject; X, Y, Line: Integer; Mark: TSynEditMark);
    procedure Toggle(E: TEditor; Line: Integer);
    procedure UpdateEditors;
    procedure Launch(const Gdb, Dir, Bin: String);
  public
    UseATTSyntax: Boolean;
    constructor Create(Left, Bottom: TPageControl);
    destructor Destroy; override;
    procedure Bind(E: TEditor);
    procedure Start(Profile: TdevCompilerSet; const Target, Dir, Args: String);
    procedure Execute(Sender: TObject);
    property Running: Boolean read Active;
  end;

implementation

uses JwaWinNT, JwaWinBase, Dialogs, LCLType, StrUtils, ProcessRun, LclMain;

procedure CloseObject(var H: THandle);
begin
  if H <> 0 then CloseHandle(H);
  H := 0;
end;

function UnixPath(const S: String): String;
begin
  Result := StringReplace(S, '\', '/', [rfReplaceAll]);
end;

procedure TCommandEdit.KeyUpAfterInterface(var Key: Word; Shift: TShiftState);
begin
  if (Key = VK_RETURN) and Assigned(OnSubmit) then OnSubmit(Self);
  inherited;
end;

constructor TDebugController.Create(Left, Bottom: TPageControl);
begin
  inherited Create;
  FPending := TStringList.Create;
  FBreakpoints := TStringList.Create;
  FBreakpoints.NameValueSeparator := #9;
  FWatches := TStringList.Create;
  FWatchPane := TTabSheet.Create(Left);
  FWatchPane.Caption := 'Debug';
  FWatchPane.PageControl := Left;
  FWatchList := TListBox.Create(FWatchPane);
  FWatchList.Parent := FWatchPane;
  FWatchList.Align := alClient;
  FPane := TTabSheet.Create(Bottom);
  FPane.PageControl := Bottom;
  FPane.Caption := 'Debug';
  FField := TCommandEdit.Create(FPane);
  FField.Parent := FPane;
  FField.Align := alBottom;
  FField.Text := '';
  FField.TextHint := 'GDB command';
  FField.OnSubmit := Command;
  FOutput := TMemo.Create(FPane);
  FOutput.Parent := FPane;
  FOutput.ReadOnly := True;
  FOutput.Align := alClient;
  FOutput.ScrollBars := ssAutoBoth;
  FOutput.WordWrap := False;
  FOutput.Font.Name := 'Consolas';
end;

destructor TDebugController.Destroy;
begin
  Stop;
  FCPU.Free;
  FPending.Free;
  FBreakpoints.Free;
  FWatches.Free;
  inherited;
end;

procedure TDebugController.UpdateEditors;
var I: Integer;
begin
  if not Assigned(MainForm) then Exit;
  for I := 0 to MainForm.EditorPageControlLeft.PageCount - 1 do
    TEditor(MainForm.EditorPageControlLeft.Pages[I]).Text.Invalidate;
end;

procedure TDebugController.Bind(E: TEditor);
begin
  E.Text.OnGutterClick := Gutter;
  E.Text.OnSpecialLineMarkup := MarkLine;
end;

function Location(E: TEditor; Line: Integer): String;
begin
  Result := UnixPath(E.FileName) + ':' + IntToStr(Line);
end;

procedure TDebugController.MarkLine(Sender: TObject; Line: Integer; var Special: Boolean; Markup: TSynSelectedColor);
var E: TEditor;
begin
  E := TEditor(TSynEdit(Sender).Parent);
  if FStopped and (FLine = Line) and SameFileName(FSource, E.FileName) then begin
    Special := True;
    Markup.Background := $0088E8FF;
    Markup.Foreground := clBlack;
  end else if FBreakpoints.IndexOfName(Location(E, Line)) >= 0 then begin
    Special := True;
    Markup.Background := $003C329C;
    Markup.Foreground := clWhite;
  end;
end;

procedure TDebugController.Gutter(Sender: TObject; X, Y, Line: Integer; Mark: TSynEditMark);
begin
  if Assigned(MainForm.Editor) then Toggle(MainForm.Editor, Line);
end;

procedure TDebugController.Toggle(E: TEditor; Line: Integer);
var I: Integer; Key, Number: String;
begin
  if (E.FileName = '') or (Line < 1) or (Line > E.Text.Lines.Count) then Exit;
  Key := Location(E, Line);
  I := FBreakpoints.IndexOfName(Key);
  if I < 0 then begin
    FBreakpoints.Add(Key + #9);
    if Active then Send('-break-insert ' + MIQuote(Key), 'B' + Key);
  end else begin
    Number := FBreakpoints.ValueFromIndex[I];
    if Active and (Number <> '') then Send('-break-delete ' + Number);
    FBreakpoints.Delete(I);
  end;
  E.Text.Invalidate;
end;

procedure TDebugController.Launch(const Gdb, Dir, Bin: String);
var
  SA: TSecurityAttributes;
  InputRead, OutputRead, OutputWrite: THandle;
  SI: TStartupInfoW;
  PI: TProcessInformation;
  Info: JOBOBJECT_EXTENDED_LIMIT_INFORMATION;
  Cmd, Env, Work: UnicodeString;
begin
  SA := Default(TSecurityAttributes);
  SA.nLength := SizeOf(SA);
  SA.bInheritHandle := True;
  InputRead := 0;
  OutputRead := 0;
  OutputWrite := 0;
  try
    if not CreatePipe(OutputRead, OutputWrite, @SA, 0) or
       not SetHandleInformation(OutputRead, HANDLE_FLAG_INHERIT, 0) or
       not CreatePipe(InputRead, FInput, @SA, 0) or
       not SetHandleInformation(FInput, HANDLE_FLAG_INHERIT, 0) then RaiseLastOSError;
    FJob := CreateJobObject(nil, nil);
    if FJob = 0 then RaiseLastOSError;
    Info := Default(JOBOBJECT_EXTENDED_LIMIT_INFORMATION);
    Info.BasicLimitInformation.LimitFlags := JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
    if not SetInformationJobObject(FJob, JobObjectExtendedLimitInformation, @Info, SizeOf(Info)) then
      RaiseLastOSError;
    SI := Default(TStartupInfoW);
    SI.cb := SizeOf(SI);
    SI.dwFlags := STARTF_USESTDHANDLES or STARTF_USESHOWWINDOW;
    SI.wShowWindow := SW_HIDE;
    SI.hStdInput := InputRead;
    SI.hStdOutput := OutputWrite;
    SI.hStdError := OutputWrite;
    Cmd := UTF8Decode('"' + Gdb + '" --nx --interpreter=mi2 --silent');
    Env := UTF8Decode(BuildEnvironment(Bin, nil));
    Work := UTF8Decode(Dir);
    if not CreateProcessW(nil, PWideChar(Cmd), nil, nil, True, CREATE_SUSPENDED or
      CREATE_NEW_CONSOLE or CREATE_UNICODE_ENVIRONMENT, PWideChar(Env), PWideChar(Work), SI, PI) then
      RaiseLastOSError;
    FProcess := PI.hProcess;
    try
      if not AssignProcessToJobObject(FJob, FProcess) then RaiseLastOSError;
      if ResumeThread(PI.hThread) = DWORD(-1) then RaiseLastOSError;
    finally CloseHandle(PI.hThread) end;
    Inc(FSession);
    CurrentDebugSession := FSession;
    TDebugReader.Create(OutputRead, Receive, FSession);
    OutputRead := 0;
  finally
    CloseObject(InputRead);
    CloseObject(OutputRead);
    CloseObject(OutputWrite);
  end;
end;

function TDebugController.Active: Boolean;
begin
  Result := FProcess <> 0;
end;

procedure TDebugController.WriteLine(const S: String);
begin
  FOutput.Lines.Add(TrimRight(S));
end;

procedure TDebugController.Send(const Command: String; const Tag: String);
var S: String; Sent: DWORD;
begin
  if not Active or FStopping then Exit;
  Inc(FToken);
  S := IntToStr(FToken) + Command + #10;
  if Tag <> '' then FPending.Values[IntToStr(FToken)] := Tag;
  if not Windows.WriteFile(FInput, S[1], Length(S), Sent, nil) or (Sent <> DWORD(Length(S))) then
    WriteLine('Cannot write to GDB.');
end;

procedure TDebugController.Start(Profile: TdevCompilerSet; const Target, Dir, Args: String);
var Gdb, Key, Bin: String; I: Integer;
begin
  if Active then Exit;
  FPane.PageControl.ActivePage := FPane;
  FOutput.Clear;
  Bin := Profile.BinDir[0];
  Gdb := Bin + '\gdb.exe';
  if not FileExists(Gdb) then begin
    Gdb := ExpandFileName(Bin + '\..\..\winlibs-gcc\bin\gdb.exe');
    if not FileExists(Gdb) then raise Exception.Create('The WinLibs debugger is missing.');
    WriteLine(Profile.Name + ' has no gdb.exe; using ' + Gdb);
  end;
  if not FileExists(Target) then raise Exception.Create('The executable was not found.');
  FRoot := IncludeTrailingPathDelimiter(Dir);
  try
    Launch(Gdb, Dir, Bin);
    Send('-gdb-set pagination off');
    Send('-gdb-set confirm off');
    Send('-file-exec-and-symbols ' + MIQuote(UnixPath(Target)));
    if Args <> '' then Send('-exec-arguments ' + Args);
    Send('-break-insert -t main');
    for I := 0 to FBreakpoints.Count - 1 do begin
      Key := FBreakpoints.Names[I];
      FBreakpoints[I] := Key + #9;
      Send('-break-insert ' + MIQuote(Key), 'B' + Key);
    end;
    Send('-exec-run');
  except
    Stop;
    raise;
  end;
end;

procedure TDebugController.Stop;
begin
  if Assigned(FCPU) then FCPU.Hide;
  FConsoleText := '';
  CurrentDebugSession := -1;
  FStopping := True;
  CloseObject(FInput);
  if FJob <> 0 then TerminateJobObject(FJob, 0);
  CloseObject(FJob);
  if Active then begin
    if WaitForSingleObject(FProcess, 250) <> WAIT_OBJECT_0 then TerminateProcess(FProcess, 0);
    CloseObject(FProcess);
    WriteLine('Debugger stopped.');
  end;
  FStopped := False;
  FStopping := False;
  FPending.Clear;
  UpdateEditors;
end;

procedure TDebugController.HandleStop(R: TMIRecord);
var Frame: TMIValue; Reason: String;
begin
  Reason := R.Results.S('reason');
  if StartsStr('exited', Reason) then begin
    WriteLine(Reason + ' ' + R.Results.S('exit-code'));
    Stop;
    Exit;
  end;
  FStopped := True;
  FLine := 0;
  Frame := R.Results.Get('frame');
  if Assigned(Frame) then begin
    FSource := Frame.S('fullname');
    if FSource = '' then FSource := FRoot + Frame.S('file');
    FSource := StringReplace(FSource, '/', '\', [rfReplaceAll]);
    FLine := StrToIntDef(Frame.S('line'), 0);
    WriteLine(Format('%s in %s at %s:%d', [Reason, Frame.S('func'), FSource, FLine]));
    if (FLine > 0) and FileExists(FSource) then begin
      MainForm.OpenFile(FSource);
      MainForm.Editor.SetLspCaret(FLine - 1, 0);
    end;
  end;
  if Reason = 'signal-received' then
    WriteLine(R.Results.S('signal-name') + ' ' + R.Results.S('signal-meaning'));
  UpdateEditors;
  RefreshWatches;
  if Assigned(FCPU) and FCPU.Visible then RefreshCPU(nil);
end;

procedure TDebugController.RefreshCPU(Sender: TObject);
var Cmd: String;
begin
  if not FStopped or not Assigned(FCPU) then Exit;
  UseATTSyntax := FCPU.UseATT;
  if Assigned(Sender) then MainForm.SaveAssemblySyntax(UseATTSyntax);
  if UseATTSyntax then Send('-gdb-set disassembly-flavor att')
  else Send('-gdb-set disassembly-flavor intel');
  Cmd := 'disassemble';
  if (Sender <> nil) and (FCPU.Expression <> '') then Cmd := Cmd + ' ' + FCPU.Expression;
  Send('-interpreter-exec console "info registers"', 'R');
  Send('-interpreter-exec console ' + MIQuote(Cmd), 'D');
  Send('-stack-list-frames', 'T');
end;

procedure TDebugController.Receive(R: TMIRecord; Session: Integer);
var Tag, Key, Value, Console: String; I: Integer; BP, Frame: TMIValue;
begin
  if not Active or (Session <> FSession) then Exit;
  case R.Kind of
    mrGdbExited: Stop;
    mrConsole, mrTarget, mrRaw: begin
      if (R.Kind = mrConsole) and Assigned(FCPU) and FCPU.Visible then
        FConsoleText := FConsoleText + R.Text;
      if Trim(R.Text) <> '' then WriteLine(R.Text);
    end;
    mrExec: begin
      if R.Cls = 'stopped' then HandleStop(R)
      else if R.Cls = 'running' then begin
        FStopped := False;
        UpdateEditors;
      end;
    end;
    mrResult: begin
      // GDB emits console records before the corresponding MI result.
      Console := FConsoleText;
      FConsoleText := '';
      Tag := FPending.Values[IntToStr(R.Token)];
      FPending.Values[IntToStr(R.Token)] := '';
      if R.Cls = 'error' then begin
        Value := R.Results.S('msg');
        WriteLine('GDB error: ' + Value);
      end else Value := R.Results.S('value');
      if Tag = '' then Exit;
      Key := Copy(Tag, 2, MaxInt);
      case Tag[1] of
        'R': FCPU.SetRegisters(Console);
        'D': if R.Cls = 'error' then FCPU.SetAssembly(Value) else FCPU.SetAssembly(Console);
        'T': begin
          BP := R.Results.Get('stack');
          FCPU.SetStack(BP);
          if Assigned(BP) then
            for Frame in BP.Items do
              WriteLine('#' + Frame.S('level') + ' ' + Frame.S('func') + ' at ' +
                Frame.S('fullname') + ':' + Frame.S('line'));
        end;
        'B': begin
          BP := R.Results.Get('bkpt');
          if Assigned(BP) then begin
            if FBreakpoints.IndexOfName(Key) < 0 then Send('-break-delete ' + BP.S('number'))
            else FBreakpoints.Values[Key] := BP.S('number');
          end;
        end;
        'W': begin
          I := FWatches.IndexOf(Key);
          if I >= 0 then FWatchList.Items[I] := Key + ' = ' + Value;
          WriteLine('Watch ' + Key + ' = ' + Value);
        end;
        'E': WriteLine(Key + ' = ' + Value);
      end;
    end;
  end;
end;

procedure TDebugController.RefreshWatches;
var Expr: String;
begin
  if not FStopped then Exit;
  for Expr in FWatches do Send('-data-evaluate-expression ' + MIQuote(Expr), 'W' + Expr);
end;

procedure TDebugController.Command(Sender: TObject);
var S: String;
begin
  S := Trim(FField.Text);
  if (S = '') or not Active then Exit;
  WriteLine('(gdb) ' + S);
  if S[1] = '-' then Send(S)
  else Send('-interpreter-exec console ' + MIQuote(S));
  FField.SelectAll;
end;

procedure TDebugController.Execute(Sender: TObject);
var Id, I: Integer; Expr: String;
begin
  Id := TComponent(Sender).Tag;
  if Id = 1 then begin
    if Assigned(MainForm.Editor) then Toggle(MainForm.Editor, MainForm.Editor.Text.CaretY);
    Exit;
  end;
  if Id = 2 then begin Stop; Exit end;
  FPane.PageControl.ActivePage := FPane;
  if Id = 14 then begin FField.SetFocus; Exit end;
  if Id = 9 then begin
    Expr := '';
    if Assigned(MainForm.Editor) then Expr := MainForm.Editor.Text.SelText;
    if not InputQuery('Add Watch', 'Expression', Expr) or (Trim(Expr) = '') then Exit;
    if FWatches.IndexOf(Expr) < 0 then begin
      FWatches.Add(Expr);
      FWatchList.Items.Add(Expr);
    end;
    FWatchPane.PageControl.ActivePage := FWatchPane;
    RefreshWatches;
    Exit;
  end;
  if Id = 10 then begin
    I := FWatchList.ItemIndex;
    if I >= 0 then begin FWatches.Delete(I); FWatchList.Items.Delete(I) end;
    Exit;
  end;
  if not FStopped then begin WriteLine('Start debugging and wait for a stop first.'); Exit end;
  case Id of
    3: Send('-exec-continue');
    4: Send('-exec-next');
    5: Send('-exec-step');
    6: Send('-exec-finish');
    7: if Assigned(MainForm.Editor) then Send('-exec-until ' +
      MIQuote(Location(MainForm.Editor, MainForm.Editor.Text.CaretY)));
    8: begin
      Expr := '';
      if Assigned(MainForm.Editor) then Expr := MainForm.Editor.Text.SelText;
      if InputQuery('Evaluate', 'Expression', Expr) and (Trim(Expr) <> '') then
        Send('-data-evaluate-expression ' + MIQuote(Expr), 'E' + Expr);
    end;
    11: begin
      if not Assigned(FCPU) then FCPU := TCPUForm.CreateFor(RefreshCPU, UseATTSyntax);
      FCPU.Show;
      FCPU.BringToFront;
      RefreshCPU(nil);
    end;
    12: Send('-exec-next-instruction');
    13: Send('-exec-step-instruction');
  end;
end;

end.
