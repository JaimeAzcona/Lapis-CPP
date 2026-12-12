{
    This file is part of Dev-C++
    Copyright (c) 2004 Bloodshed Software

    Dev-C++ is free software; you can redistribute it and/or modify
    it under the terms of the GNU General Public License as published by
    the Free Software Foundation; either version 2 of the License, or
    (at your option) any later version.

    Dev-C++ is distributed in the hope that it will be useful,
    but WITHOUT ANY WARRANTY; without even the implied warranty of
    MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
    GNU General Public License for more details.

    You should have received a copy of the GNU General Public License
    along with Dev-C++; if not, write to the Free Software
    Foundation, Inc., 59 Temple Place, Suite 330, Boston, MA  02111-1307  USA
}

unit Debugger;

// Lapis++: GDB/MI. GDB runs with --interpreter=mi2. Commands keep their CLI form at the
// SendCommand interface; run control, evaluation and the backtrace go out as MI commands, the
// rest through "-interpreter-exec console". Replies come back as records (see DebugReader) that are
// handled here, on the main thread, by the token of the command that asked.

interface

uses
  Sysutils, Windows, Messages, Forms, Classes, Controls, Generics.Collections,
  debugreader, version, editor, ComCtrls, Dialogs, MultiLangSupport;

type

  TEvalReadyEvent = procedure(const evalvalue: String) of object;

  TGdbCommandKind = (gcConsole, gcEval, gcWatch, gcRegisters, gcDisassembly, gcBacktrace);

  TGdbPending = record
    Kind: TGdbCommandKind;
    Name: String; // watch expression
  end;

  TDebugger = class(TObject)
  private
    fOutputRead: THandle;
    fOutputWrite: THandle;
    fInputRead: THandle;
    fInputWrite: THandle;
    fProcessID: THandle;
    fExecuting: boolean;
    fCommandChanged: boolean;
    fDebugView: TTreeView;
    fLeftPageIndexBackup: integer;
    fBreakPointList: TList;
    fWatchVarList: TList;
    fOnEvalReady: TEvalReadyEvent;
    fSession: integer;
    fNextToken: integer;
    fPending: TDictionary<integer, TGdbPending>;
    fConsoleText: String; // console output since the last result record
    fBreakPointFile: String;
    fSourceWarning: boolean;
    fRegisters: TList;
    fDisassembly: TStringList;
    fBacktrace: TList;
    procedure SendMI(const Command: String; Kind: TGdbCommandKind; const Name: String = '');
    procedure AppendOutput(const Text: String);
    procedure OnRecord(Rec: TMIRecord; Session: integer);
    procedure HandleResult(Rec: TMIRecord);
    procedure HandleStopped(Rec: TMIRecord);
    procedure ShowWatch(const Name, Value: String; IsError: boolean);
    procedure ParseRegisters;
    procedure ParseDisassembly;
    procedure ParseBacktrace(Rec: TMIRecord);
    procedure ShowSignal(const Text: String);
  public
    constructor Create;
    destructor Destroy; override;

    // Play/pause
    procedure Start;
    procedure Stop;
    procedure SendCommand(const command, params: String; viewinui: boolean = false);

    // breakpoints
    procedure AddBreakPoint(i: integer); overload;
    procedure RemoveBreakPoint(i: integer); overload;
    procedure AddBreakPoint(Linein: integer; e: TEditor); overload;
    procedure RemoveBreakPoint(Linein: integer; e: TEditor); overload;
    procedure DeleteBreakPointsOf(editor: TEditor);

    // watch var
    procedure AddWatchVar(i: integer); overload;
    procedure RemoveWatchVar(i: integer); overload;
    procedure AddWatchVar(const namein: String); overload;
    procedure RemoveWatchVar(nodein: TTreeNode); overload;
    procedure RefreshWatchVars;
    procedure DeleteWatchVars(deleteparent: boolean);

    // Access
    property Executing: boolean read fExecuting write fExecuting;
    property LeftPageIndexBackup: integer read fLeftPageIndexBackup write fLeftPageIndexBackup;
    property WatchVarList: TList read fWatchVarList write fWatchVarList;
    property BreakPointList: TList read fBreakPointList write fBreakPointList;
    property CommandChanged: boolean read fCommandChanged write fCommandChanged;
    property DebugView: TTreeView read fDebugView write fDebugView;
    property OnEvalReady: TEvalReadyEvent read fOnEvalReady write fOnEvalReady;
    property BreakPointFile: String read fBreakPointFile;
    // lists the CPU window fills from (nil when it is closed)
    property Registers: TList read fRegisters write fRegisters;
    property Disassembly: TStringList read fDisassembly write fDisassembly;
    property Backtrace: TList read fBacktrace write fBacktrace;
  end;

// Splits a GDB value such as {a = 1, b = {c = 2}, s = "x, y"} into tree nodes under Node
procedure FillValueNode(Tree: TTreeView; Node: TTreeNode; const Lbl, Value: String);

implementation

uses
  System.UItypes, StrUtils, main, devcfg, utils, cpufrm, StdCtrls;

// Lapis++: a gdb.exe for a compiler set that has none (llvm-mingw ships LLDB, not GDB): the gdb of
// another detected set for the same target architecture, else gdb.exe on PATH. '' if none.
function FallbackGdb(ASet: TdevCompilerSet; out Source: String): String;

  function ArchOf(S: TdevCompilerSet): String;
  begin
    if StartsText('i686', S.DumpMachine) or StartsText('i386', S.DumpMachine) or SameText('mingw32', S.DumpMachine) then
      Result := 'x86'
    else
      Result := 'x64';
  end;

var
  I: integer;
  S: TdevCompilerSet;
  Buf: array[0..MAX_PATH] of Char;
  FilePart: PChar;
begin
  Result := '';
  Source := '';
  for I := 0 to devCompilerSets.Count - 1 do begin
    S := devCompilerSets[I];
    if (S = ASet) or (S.gdbName = '') or (S.BinDir.Count = 0) or (ArchOf(S) <> ArchOf(ASet)) then
      Continue;
    if FileExists(S.BinDir[0] + pd + S.gdbName) then begin
      Source := 'compiler set "' + S.Name + '"';
      Exit(S.BinDir[0] + pd + S.gdbName);
    end;
  end;
  if SearchPath(nil, 'gdb.exe', nil, MAX_PATH, Buf, FilePart) > 0 then begin
    Source := 'PATH';
    Result := Buf;
  end;
end;

// Top-level parts of "{...}" split at commas outside quotes, character literals and nested brackets
function SplitTopLevel(const Inner: String): TArray<String>;
var
  I, Depth, Start: integer;
  Quote: Char;
begin
  Result := nil;
  Depth := 0;
  Quote := #0;
  Start := 1;
  I := 1;
  while I <= Length(Inner) do begin
    if Quote <> #0 then begin
      if Inner[I] = '\' then
        Inc(I)
      else if Inner[I] = Quote then
        Quote := #0;
    end else
      case Inner[I] of
        '"', #39: Quote := Inner[I];
        '{', '(', '[': Inc(Depth);
        '}', ')', ']': if Depth > 0 then Dec(Depth);
        ',': if Depth = 0 then begin
            Result := Result + [Trim(Copy(Inner, Start, I - Start))];
            Start := I + 1;
          end;
      end;
    Inc(I);
  end;
  if Trim(Copy(Inner, Start, MaxInt)) <> '' then
    Result := Result + [Trim(Copy(Inner, Start, MaxInt))];
end;

// Position of " = " at nesting depth 0, 0 if none
function TopLevelAssign(const S: String): integer;
var
  I, Depth: integer;
  Quote: Char;
begin
  Depth := 0;
  Quote := #0;
  I := 1;
  while I <= Length(S) - 2 do begin
    if Quote <> #0 then begin
      if S[I] = '\' then
        Inc(I)
      else if S[I] = Quote then
        Quote := #0;
    end else
      case S[I] of
        '"', #39: Quote := S[I];
        '{', '(', '[': Inc(Depth);
        '}', ')', ']': if Depth > 0 then Dec(Depth);
        ' ': if (Depth = 0) and (S[I + 1] = '=') and (S[I + 2] = ' ') then
            Exit(I);
      end;
    Inc(I);
  end;
  Result := 0;
end;

procedure FillValueNode(Tree: TTreeView; Node: TTreeNode; const Lbl, Value: String);
var
  Parts: TArray<String>;
  I, Eq: integer;
  Child: TTreeNode;
  V: String;
begin
  V := Trim(Value);
  Node.DeleteChildren;
  if (Length(V) >= 2) and (V[1] = '{') and (V[Length(V)] = '}') then begin
    Parts := SplitTopLevel(Copy(V, 2, Length(V) - 2));
    if Length(Parts) > 0 then begin
      Node.Text := Lbl + ' = {...}';
      for I := 0 to High(Parts) do begin
        Child := Tree.Items.AddChild(Node, '');
        Eq := TopLevelAssign(Parts[I]);
        if Eq > 0 then
          FillValueNode(Tree, Child, Copy(Parts[I], 1, Eq - 1), Copy(Parts[I], Eq + 3, MaxInt))
        else
          FillValueNode(Tree, Child, '[' + IntToStr(I) + ']', Parts[I]);
      end;
      Exit;
    end;
  end;
  Node.Text := Lbl + ' = ' + V;
end;

constructor TDebugger.Create;
begin
  inherited;
  BreakPointList := TList.Create;
  WatchVarList := TList.Create;
  fPending := TDictionary<integer, TGdbPending>.Create;
end;

destructor TDebugger.Destroy;
var
  I: integer;
begin
  Stop;
  CurrentDebugSession := -1;

  // Remove watch vars
  for i := 0 to WatchVarList.Count - 1 do
    Dispose(PWatchVar(WatchVarList.Items[i]));
  WatchVarList.Free;

  // Remove the breakpoints
  for i := 0 to BreakPointList.Count - 1 do
    Dispose(PBreakPoint(BreakPointList.Items[i]));
  BreakPointList.Free;

  fPending.Free;
  inherited;
end;

procedure TDebugger.Start;
var
  pi: TProcessInformation;
  si: TStartupInfo;
  sa: TSecurityAttributes;
  GDBFile, GDBCommand, GDBSource: String;
  CompilerSet: TdevCompilerSet;
begin
  Executing := true;
  fPending.Clear;
  fConsoleText := '';
  fBreakPointFile := '';
  fSourceWarning := false;

  // Set up the security attributes struct.
  sa.nLength := sizeof(TSecurityAttributes);
  sa.lpSecurityDescriptor := nil;
  sa.bInheritHandle := true;

  // Create the child output pipe.
  if not CreatePipe(fOutputread, fOutputwrite, @sa, 0) then
    Exit;
  if not SetHandleInformation(fOutputread, HANDLE_FLAG_INHERIT, 0) then
    Exit;

  // Create the child input pipe.
  if not CreatePipe(fInputread, fInputwrite, @sa, 0) then
    Exit;
  if not SetHandleInformation(fInputwrite, HANDLE_FLAG_INHERIT, 0) then
    Exit;

  // Set up the start up info struct.
  FillChar(si, sizeof(TStartupInfo), 0);
  si.cb := sizeof(TStartupInfo);
  si.dwFlags := STARTF_USESTDHANDLES or STARTF_USESHOWWINDOW;
  si.hStdInput := fInputread;
  si.hStdOutput := fOutputwrite;
  si.hStdError := fOutputwrite;
  si.wShowWindow := SW_HIDE;

  // Use the GDB provided in the project if needed
  CompilerSet := devCompilerSets.CompilationSet;

  // Assume it's present in the first bin dir
  if CompilerSet.BinDir.Count > 0 then begin
    // Lapis++: Clang compiler sets may have no debugger: borrow another set's gdb (GDB debugs
    // Clang's DWARF output); if there is none, report the expected gdb.exe path
    GDBSource := '';
    if (CompilerSet.gdbName <> '') and FileExists(CompilerSet.BinDir[0] + pd + CompilerSet.gdbName) then
      GDBFile := CompilerSet.BinDir[0] + pd + CompilerSet.gdbName
    else begin
      GDBFile := FallbackGdb(CompilerSet, GDBSource);
      if GDBFile = '' then begin
        if CompilerSet.gdbName <> '' then
          GDBFile := CompilerSet.BinDir[0] + pd + CompilerSet.gdbName
        else
          GDBFile := CompilerSet.BinDir[0] + pd + GDB_PROGRAM;
      end else
        AppendOutput(Format('Lapis++: compiler set "%s" has no gdb.exe; using %s (from %s)'#10,
          [CompilerSet.Name, GDBFile, GDBSource]));
    end;
    GDBCommand := '"' + GDBFile + '"' + ' --interpreter=mi2 --silent';
    if not CreateProcess(nil, PChar(GDBCommand), nil, nil, true, CREATE_NEW_CONSOLE, nil, nil, si, pi) then begin
      MessageDlg(Format(Lang[ID_ERR_ERRORLAUNCHINGGDB], [GDBFile, SysErrorMessage(GetLastError)]), mtError,
        [mbOK], 0);
      Executing := false;
      Exit;
    end;
  end else begin
    MessageDlg(Lang[ID_ERR_GDBNOUTFOUND], mtError, [mbOK], 0);
    Executing := false; // Lapis++: previously carried on and started a reader on an invalid process
    Exit;
  end;

  fProcessID := pi.hProcess;
  CloseHandle(pi.hThread);
  // GDB holds its own copies now; ours would keep the pipe open after GDB exits
  CloseHandle(fOutputWrite);
  fOutputWrite := 0;
  CloseHandle(fInputRead);
  fInputRead := 0;

  // Read GDB's output on a thread; records come back to OnRecord on the main thread
  Inc(fSession);
  CurrentDebugSession := fSession;
  TDebugReader.Create(fOutputRead, OnRecord, fSession);
  fOutputRead := 0; // the reader owns it

  MainForm.UpdateAppTitle;

  Application.HintHidePause := 5000;
end;

procedure TDebugger.Stop;
begin
  if Executing then begin
    Executing := false;
    CurrentDebugSession := -1; // drop records still on their way

    if WatchVarList.Count = 0 then // nothing worth showing, restore view
      MainForm.LeftPageControl.ActivePageIndex := LeftPageIndexBackup;

    // Close CPU window
    if Assigned(CPUForm) then
      CPUForm.Close;

    // Stop gdb; the program being debugged ends with it. The reader ends when the pipe closes.
    if fProcessID <> 0 then begin
      TerminateProcess(fProcessID, 0);
      CloseHandle(fProcessID);
      fProcessID := 0;
    end;
    if fInputWrite <> 0 then begin
      CloseHandle(fInputWrite);
      fInputWrite := 0;
    end;
    fPending.Clear;

    MainForm.RemoveActiveBreakpoints;

    MainForm.UpdateAppTitle;

    Application.HintHidePause := 2500;
  end;
end;

procedure TDebugger.AppendOutput(const Text: String);
var
  Memo: TMemo;
begin
  if Text = '' then
    Exit;
  Memo := MainForm.DebugOutput;
  Memo.SelStart := Length(Memo.Text);
  Memo.SelLength := 0;
  Memo.SelText := AdjustLineBreaks(Text, tlbsCRLF);
end;

procedure TDebugger.SendMI(const Command: String; Kind: TGdbCommandKind; const Name: String);
var
  nBytesWrote: DWORD;
  Buff: TBytes;
  P: TGdbPending;
  Token: integer;
begin
  if not Executing or (fInputWrite = 0) then
    Exit;
  Inc(fNextToken);
  Token := fNextToken;
  P.Kind := Kind;
  P.Name := Name;
  fPending.AddOrSetValue(Token, P);
  Buff := TEncoding.ANSI.GetBytes(IntToStr(Token) + Command) + [10];
  if not WriteFile(fInputwrite, (@Buff[Low(Buff)])^, Length(Buff), nBytesWrote, nil) then
    MessageDlg(Lang[ID_ERR_WRITEGDB], mtError, [mbOK], 0);
end;

procedure TDebugger.SendCommand(const Command, Params: String; ViewInUI: boolean);
var
  Cli, Cmd: String;
begin
  if not Executing then
    Exit;

  Cli := Trim(Command + ' ' + Params);
  Cmd := LowerCase(Trim(Command));

  if (Cmd = 'print') and (Trim(Params) <> '') then
    SendMI('-data-evaluate-expression ' + MIQuote(Trim(Params)), gcEval)
  else if Cmd = 'next' then
    SendMI('-exec-next', gcConsole)
  else if Cmd = 'step' then
    SendMI('-exec-step', gcConsole)
  else if Cmd = 'continue' then
    SendMI('-exec-continue', gcConsole)
  else if Cmd = 'finish' then
    SendMI('-exec-finish', gcConsole)
  else if Cmd = 'nexti' then
    SendMI('-exec-next-instruction', gcConsole)
  else if Cmd = 'stepi' then
    SendMI('-exec-step-instruction', gcConsole)
  else if (Cmd = 'backtrace') and (Trim(Params) = '') then
    SendMI('-stack-list-frames', gcBacktrace)
  else if SameText(Cli, 'info registers') then
    SendMI('-interpreter-exec console "info registers"', gcRegisters)
  else if Cmd = 'disas' then
    SendMI('-interpreter-exec console ' + MIQuote(Cli), gcDisassembly)
  else if StartsStr('-', Cli) then
    SendMI(Cli, gcConsole) // already an MI command
  else begin
    AppendOutput('(gdb) ' + Cli + #10);
    SendMI('-interpreter-exec console ' + MIQuote(Cli), gcConsole);
  end;

  if ViewInUI then
    if (not CommandChanged) or (MainForm.edGdbCommand.Text = '') then begin
      MainForm.edGdbCommand.Text := Cli;
      CommandChanged := false;
    end;
end;

procedure TDebugger.OnRecord(Rec: TMIRecord; Session: integer);
var
  P: TGdbPending;
  ToCpu: boolean;
begin
  if (Session <> fSession) or not Executing then
    Exit;
  case Rec.Kind of
    mrConsole, mrTarget, mrLog, mrRaw: begin
        if Pos('Source file is more recent than executable', Rec.Text) > 0 then
          fSourceWarning := true;
        // GDB answers in order: console text belongs to the oldest command still pending
        ToCpu := false;
        if Rec.Kind = mrConsole then begin
          fConsoleText := fConsoleText + Rec.Text;
          for P in fPending.Values do
            ToCpu := ToCpu or (P.Kind in [gcRegisters, gcDisassembly]);
        end;
        if Rec.Kind = mrRaw then
          AppendOutput(Rec.Text + #10)
        else if not ToCpu then
          AppendOutput(Rec.Text); // registers and disassembly go to the CPU window only
      end;
    mrResult:
      HandleResult(Rec);
    mrExec:
      if Rec.Cls = 'stopped' then
        HandleStopped(Rec);
    mrGdbExited: begin
        AppendOutput('GDB has exited.'#10);
        Stop;
      end;
  end;
end;

procedure TDebugger.HandleResult(Rec: TMIRecord);
var
  P: TGdbPending;
  Known: boolean;
  Msg: String;
  Handler: TEvalReadyEvent;
begin
  Known := (Rec.Token >= 0) and fPending.TryGetValue(Rec.Token, P);
  if Known then
    fPending.Remove(Rec.Token)
  else
    P.Kind := gcConsole;
  try
    if Rec.Cls = 'error' then begin
      Msg := Rec.Results.S('msg');
      case P.Kind of
        gcWatch:
          ShowWatch(P.Name, Msg, true);
        gcEval: begin
            Handler := fOnEvalReady;
            if Assigned(Handler) then
              Handler(Msg);
          end;
      else
        AppendOutput(Msg + #10);
      end;
      Exit;
    end;
    if Rec.Cls = 'exit' then
      Exit;
    case P.Kind of
      gcEval: begin
          Handler := fOnEvalReady;
          if Assigned(Handler) then
            Handler(Rec.Results.S('value'));
        end;
      gcWatch:
        ShowWatch(P.Name, Rec.Results.S('value'), false);
      gcRegisters:
        ParseRegisters;
      gcDisassembly:
        ParseDisassembly;
      gcBacktrace:
        ParseBacktrace(Rec);
    end;
  finally
    fConsoleText := '';
  end;
end;

procedure TDebugger.ShowSignal(const Text: String);
var
  SignalDialog: TForm;
  SignalCheck: TCheckBox;
begin
  SignalDialog := CreateMessageDialog(Text, mtError, [mbOk]);
  try
    SignalCheck := TCheckBox.Create(SignalDialog);
    SignalDialog.FormStyle := fsStayOnTop;
    SignalDialog.Height := 150;
    with SignalCheck do begin
      Parent := SignalDialog;
      Caption := 'Show CPU window';
      Top := Parent.ClientHeight - 22;
      Left := 8;
      Width := Parent.ClientWidth - 16;
      Checked := devData.ShowCPUSignal;
    end;
    MessageBeep(MB_ICONERROR);
    if SignalDialog.ShowModal = ID_OK then begin
      devData.ShowCPUSignal := SignalCheck.Checked;
      if SignalCheck.Checked and not Assigned(CPUForm) then
        MainForm.ViewCPUItemClick(nil); // the CPU window loads its own contents
    end;
  finally
    SignalDialog.Free;
  end;
end;

procedure TDebugger.HandleStopped(Rec: TMIRecord);
var
  Reason, FileName, Signal: String;
  Frame: TMIValue;
  Line: integer;
begin
  Reason := Rec.Results.S('reason');

  // The program ended: stop debugging
  if StartsStr('exited', Reason) then begin
    if Reason = 'exited' then
      AppendOutput('Program exited with code ' + Rec.Results.S('exit-code') + '.'#10)
    else if Reason = 'exited-signalled' then
      AppendOutput('Program terminated with signal ' + Rec.Results.S('signal-name') + '.'#10)
    else
      AppendOutput('Program exited normally.'#10);
    Stop;
    Exit;
  end;

  // GDB found the source newer than the executable: offer to rebuild
  if fSourceWarning then begin
    fSourceWarning := false;
    if MessageDlg(Lang[ID_MSG_SOURCEMORERECENT], mtConfirmation, [mbYes, mbNo], 0) = mrYes then begin
      Stop;
      MainForm.actCompileExecute(nil);
      Exit;
    end;
  end;

  FileName := '';
  Line := 0;
  Frame := Rec.Results.Get('frame');
  if Assigned(Frame) then begin
    FileName := Frame.S('fullname');
    if FileName = '' then
      FileName := Frame.S('file');
    Line := StrToIntDef(Frame.S('line'), 0);
  end;

  if (FileName <> '') and (Line > 0) then begin
    fBreakPointFile := StringReplace(FileName, '/', '\', [rfReplaceAll]);
    MainForm.GotoBreakpoint(fBreakPointFile, Line); // set active line
    RefreshWatchVars; // update variable information
  end;

  if Reason = 'signal-received' then begin
    Signal := 'Program received signal ' + Rec.Results.S('signal-name') + ', ' + Rec.Results.S('signal-meaning') + '.';
    AppendOutput(Signal + #10);
    if not Assigned(CPUForm) then begin
      ShowSignal(Signal);
      Exit; // a CPU window opened from the dialog loads itself
    end;
  end;

  if Assigned(CPUForm) then begin
    SendCommand('disas', '');
    SendCommand('info registers', '');
    SendCommand('backtrace', '');
  end;
end;

procedure TDebugger.ShowWatch(const Name, Value: String; IsError: boolean);
var
  I: integer;
  W: PWatchVar;
  WasExpanded: boolean;
begin
  for I := 0 to WatchVarList.Count - 1 do begin
    W := PWatchVar(WatchVarList.Items[I]);
    if SameStr(W^.Name, Name) then begin
      DebugView.Items.BeginUpdate;
      try
        if IsError then begin
          W^.Node.DeleteChildren;
          W^.Node.Text := W^.Name + ' = ' + Value;
          W^.gdbindex := -1;
        end else begin
          WasExpanded := W^.Node.Expanded or not W^.Node.HasChildren;
          FillValueNode(DebugView, W^.Node, W^.Name, Value);
          W^.gdbindex := 0;
          if WasExpanded then
            W^.Node.Expand(false);
        end;
      finally
        DebugView.Items.EndUpdate;
      end;
      Exit;
    end;
  end;
end;

procedure TDebugger.ParseRegisters;
var
  Lines: TStringList;
  S: String;
  I, X: integer;
  Reg: PRegister;
begin
  if not Assigned(fRegisters) then
    Exit;
  // name(spaces)hex(spaces)natural
  Lines := TStringList.Create;
  try
    Lines.Text := fConsoleText;
    for I := 0 to Lines.Count - 1 do begin
      S := Trim(Lines[I]);
      X := Pos(' ', S);
      if X = 0 then
        Continue;
      Reg := New(PRegister);
      Reg^.name := Copy(S, 1, X - 1);
      S := TrimLeft(Copy(S, X, MaxInt));
      X := Pos(' ', S);
      if X = 0 then begin
        Reg^.valuehex := S;
        Reg^.valuedec := '';
      end else begin
        Reg^.valuehex := Copy(S, 1, X - 1);
        Reg^.valuedec := TrimLeft(Copy(S, X, MaxInt));
      end;
      fRegisters.Add(Reg);
    end;
  finally
    Lines.Free;
  end;
  if Assigned(CPUForm) then
    CPUForm.OnRegistersReady;
end;

procedure TDebugger.ParseDisassembly;
var
  Lines: TStringList;
  I: integer;
  S: String;
begin
  if not Assigned(fDisassembly) then
    Exit;
  Lines := TStringList.Create;
  try
    Lines.Text := fConsoleText;
    if Lines.Count = 0 then
      Exit;
    // "Dump of assembler code for function main():" -> the function name at index 0
    S := Lines[0];
    if StartsStr('Dump of assembler code for function ', S) then
      S := Copy(S, Length('Dump of assembler code for function ') + 1, MaxInt);
    if EndsStr(':', S) then
      Delete(S, Length(S), 1);
    fDisassembly.Add(S);
    for I := 1 to Lines.Count - 1 do begin
      if SameStr(Lines[I], 'End of assembler dump.') then
        Break;
      fDisassembly.Add(Lines[I]);
    end;
  finally
    Lines.Free;
  end;
  if Assigned(CPUForm) and (fDisassembly.Count > 0) then
    CPUForm.OnAssemblerReady;
end;

procedure TDebugger.ParseBacktrace(Rec: TMIRecord);
var
  Stack, Frame: TMIValue;
  I: integer;
  Trace: PTrace;
begin
  if not Assigned(fBacktrace) then
    Exit;
  Stack := Rec.Results.Get('stack');
  if Assigned(Stack) then
    for I := 0 to High(Stack.Items) do begin
      Frame := Stack.Items[I];
      Trace := New(PTrace);
      Trace^.funcname := Frame.S('func');
      Trace^.filename := Frame.S('fullname');
      if Trace^.filename = '' then
        Trace^.filename := Frame.S('file');
      Trace^.filename := StringReplace(Trace^.filename, '/', '\', [rfReplaceAll]);
      Trace^.line := Frame.S('line');
      fBacktrace.Add(Trace);
    end;
  if Assigned(CPUForm) then
    CPUForm.OnBacktraceReady;
end;

procedure TDebugger.AddBreakPoint(i: integer);
var
  filename: String;
begin
  // "filename":linenum
  filename := StringReplace(PBreakPoint(BreakPointList.Items[i])^.editor.FileName, '\', '/', [rfReplaceAll]);
  SendCommand('break', '"' + filename + '":' + inttostr(PBreakPoint(BreakPointList.Items[i])^.line), true);
end;

procedure TDebugger.RemoveBreakPoint(i: integer);
var
  filename: String;
begin
  // "filename":linenum
  filename := StringReplace(PBreakPoint(BreakPointList.Items[i])^.editor.FileName, '\', '/', [rfReplaceAll]);
  SendCommand('clear', '"' + filename + '":' + inttostr(PBreakPoint(BreakPointList.Items[i])^.line), true);
end;

procedure TDebugger.AddBreakPoint(linein: integer; e: TEditor);
var
  APBreakPoint: PBreakPoint;
begin
  APBreakPoint := new(PBreakPoint);
  with APBreakPoint^ do begin
    line := Linein;
    editor := e;
  end;
  BreakPointList.Add(APBreakPoint);

  // Debugger already running? Add it to GDB
  if Executing then
    AddBreakPoint(BreakPointList.Count - 1);
end;

procedure TDebugger.RemoveBreakPoint(Linein: integer; e: TEditor);
var
  i: integer;
begin
  for i := 0 to BreakPointList.Count - 1 do begin
    if (PBreakPoint(BreakPointList.Items[i])^.line = Linein) and (PBreakPoint(BreakPointList.Items[i])^.editor = e) then
      begin

      // Debugger already running? Remove it from GDB
      if Executing then
        RemoveBreakPoint(i);

      // Remove from list
      Dispose(PBreakPoint(BreakPointList.Items[i]));
      BreakPointList.Delete(i);
      break;
    end;
  end;
end;

procedure TDebugger.DeleteBreakPointsOf(editor: TEditor);
var
  I: integer;
begin
  // Breakpoints in closed files need to be deleted
  for i := BreakPointList.Count - 1 downto 0 do

    if PBreakPoint(BreakPointList.Items[i])^.editor = editor then begin

      // Remove from list
      Dispose(PBreakPoint(BreakPointList.Items[i]));
      BreakPointList.Delete(i);
    end;
end;

procedure TDebugger.AddWatchVar(i: integer);
begin
  // evaluated now and again at every stop (RefreshWatchVars)
  SendMI('-data-evaluate-expression ' + MIQuote(PWatchVar(WatchVarList.Items[i])^.name), gcWatch,
    PWatchVar(WatchVarList.Items[i])^.name);
end;

procedure TDebugger.RemoveWatchVar(i: integer);
begin
  // nothing is registered in GDB for a watch
end;

procedure TDebugger.AddWatchVar(const namein: String);
var
  parentnode: TTreeNode;
  I: integer;
  wparent: PWatchVar;
begin

  // Don't allow duplicates...
  for I := 0 to WatchVarList.Count - 1 do
    if SameStr(PWatchVar(WatchVarList.Items[i])^.name, namein) then
      Exit;

  // Add parent to list
  wparent := New(PWatchVar);
  wparent^.name := namein;
  wparent^.gdbindex := -1; // filled by GDB
  WatchVarList.Add(wparent);

  // Add parent to GUI
  parentnode := DebugView.Items.AddObject(nil, wparent^.name + ' = Execute to evaluate', wparent);
  parentnode.ImageIndex := 21;
  parentnode.SelectedIndex := 21;

  // Refer to list from GUI
  wparent^.node := parentnode;

  // Debugger already running? Add it to GDB
  if Executing then
    AddWatchVar(WatchVarList.Count - 1);
end;

procedure TDebugger.RemoveWatchVar(nodein: TTreeNode);
var
  I: integer;
  wparent: PWatchVar;
begin
  for i := 0 to WatchVarList.Count - 1 do begin
    wparent := PWatchVar(WatchVarList.Items[I]);

    if SameStr(wparent^.name, PWatchVar(nodein.Data)^.name) then begin

      // Remove from UI
      nodein.DeleteChildren;
      nodein.Delete;

      // Remove from list
      Dispose(PWatchVar(WatchVarList.Items[i]));
      WatchVarList.Delete(i);

      break;
    end;
  end;
end;

procedure TDebugger.RefreshWatchVars;
var
  I: integer;
begin
  // MI has no "display": evaluate every watch again
  for i := 0 to WatchVarList.Count - 1 do
    AddWatchVar(i);
end;

procedure TDebugger.DeleteWatchVars(deleteparent: boolean);
var
  I: integer;
  wparent: PWatchVar;
begin
  DebugView.Items.BeginUpdate;
  try
    for I := WatchVarList.Count - 1 downto 0 do begin
      wparent := PWatchVar(WatchVarList.Items[I]);

      if deleteparent then begin

        // Remove from UI
        if wparent^.node.HasChildren then
          wparent^.node.DeleteChildren;
        wparent^.node.Delete;

        // Remove from list
        Dispose(PWatchVar(WatchVarList.Items[i]));
        WatchVarList.Delete(i);
      end else begin

        // Remove from UI
        if wparent^.node.HasChildren then
          wparent^.node.DeleteChildren;

        // Leave parent node intact...
        wparent^.gdbindex := -1;
        wparent^.node.Text := wparent^.name + ' = Execute to evaluate';
      end;
    end;
  finally
    DebugView.Items.EndUpdate;
  end;
end;

end.
