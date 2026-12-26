// SPDX-License-Identifier: GPL-2.0-or-later
// Win64 LCL binding of the MI2 session in Debugger.pas and DebugReader.pas.
unit LclDebug;

{$mode delphi}{$H+}

interface

uses Windows, Classes, SysUtils, Forms, ComCtrls, StdCtrls, Controls, Graphics,
  SynEdit, SynEditMiscClasses, SynEditMarks, LazSynEditText, Generics.Collections, CompilerProfile, LclEditor, DebugReader, LclCPU;

type
  TCommandEdit = class(TEdit)
  protected
    procedure KeyUpAfterInterface(var Key: Word; Shift: TShiftState); override;
    procedure KeyDown(var Key: Word; Shift: TShiftState); override;
  public
    OnSubmit: TNotifyEvent;
    OnRecall: procedure(Delta: Integer) of object; // Up and Down walk the command history
  end;

  TBreakpoint = class
    Id, Line: Integer;   // Line is the current one-based editor line
    Path, Number: String; // Number is GDB's, empty until inserted
    // The line's text (trimmed) when last seen: saved as BreakpointLineN, so a breakpoint
    // in a file changed elsewhere can be found again or reported, never put on another statement.
    Text: String;
  end;

  // Current editor line of every line GDB knows (the lines when debugging started).
  TLineMap = class
    Lines: TList<Integer>;
    constructor Create(Count: Integer);
    destructor Destroy; override;
  end;

  TDebugController = class
  private
    FNextId: Integer;
    FMaps: TStringList;   // path -> TLineMap, only for files edited during a session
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
    FPending, FWatches, FHistory: TStringList;
    FHistoryPos: Integer;
    FBreakpoints: TObjectList<TBreakpoint>;
    function Find(const Path: String; Line: Integer): TBreakpoint;
    procedure LinesEdited(Sender: TSynEditStrings; aLinePos, aBytePos, aCount, aLineBrkCnt: Integer; aText: String);
    function CurrentLine(const Path: String; GdbLine: Integer): Integer;
    function GdbLine(const Path: String; Line: Integer): Integer;
    function GdbLocation(const Path: String; Line: Integer): String;
    procedure Recall(Delta: Integer);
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
    function EditorLine(const Path: String; Line: Integer; out Text: String): Boolean;
    procedure Note(const S: String);
  public
    UseATTSyntax: Boolean;
    // Messages about breakpoints that were moved or dropped (the main form's status bar).
    OnNote: procedure(const S: String) of object;
    // Reload E from disk and put its breakpoints back on their lines, wherever those are now.
    procedure ReloadEditor(E: TEditor);
    constructor Create(Left, Bottom: TPageControl);
    destructor Destroy; override;
    procedure Bind(E: TEditor);
    // Breakpoint lines in a file, in ascending order (tests and persistence).
    function BreakpointLines(const Path: String): TArray<Integer>;
    procedure ToggleBreakpoint(const Path: String; Line: Integer);
    // The current editor line of the execution point, 0 when not stopped there.
    function ExecutionLine(const Path: String): Integer;
    procedure AddWatch(const Expr: String);
    // Commands typed in the GDB field, oldest first, at most HistoryLimit.
    procedure RememberCommand(const S: String);
    // Session state as Key=Value lines (LclDebugState): breakpoints of the files in Files,
    // relative to Root when inside it, plus watches and command history if WithSession.
    procedure ExportState(Values: TStrings; const Root: String; Files: TStrings; WithSession: Boolean);
    // Replace the breakpoints of Files (and the watches and history if WithSession) with
    // saved ones. Entries for other or missing files, bad lines and duplicates are skipped.
    procedure ImportState(Values: TStrings; const Root: String; Files: TStrings; WithSession: Boolean);
    property Watches: TStringList read FWatches;
    property History: TStringList read FHistory;
    procedure Start(Profile: TdevCompilerSet; const Target, Dir, Args: String);
    procedure Execute(Sender: TObject);
    property Running: Boolean read Active;
  end;

implementation

uses SynGutterBase, JwaWinNT, JwaWinBase, Dialogs, LCLType, StrUtils, ProcessRun, LclMain, FpcFiles, LazUTF8, LConvEncoding, DevProject;

type TSynEditAccess = class(TSynEdit);

// The editor's line view, whose edit events report line breaks inserted and removed.
function View(E: TEditor): TSynEditStringsLinked;
begin
  Result := TSynEditAccess(E.Text).TextView;
end;

// Edit events come from whichever view in the editor's chain made the change (the
// trailing-space trimmer sends line breaks itself), so walk the chain to the buffer.
function IsEditorText(E: TEditor; Sender: TObject): Boolean;
var S: TSynEditStrings;
begin
  S := View(E);
  while Assigned(S) do begin
    if S = Sender then Exit(True);
    if S is TSynEditStringsLinked then S := TSynEditStringsLinked(S).NextLines else S := nil;
  end;
  Result := Sender = TSynEditAccess(E.Text).TextBuffer;
end;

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

procedure TCommandEdit.KeyDown(var Key: Word; Shift: TShiftState);
begin
  if (Key in [VK_UP, VK_DOWN]) and (Shift = []) and Assigned(OnRecall) then begin
    if Key = VK_UP then OnRecall(-1) else OnRecall(1);
    Key := 0;
    Exit;
  end;
  inherited;
end;

const HistoryLimit = 50;

constructor TDebugController.Create(Left, Bottom: TPageControl);
begin
  inherited Create;
  FPending := TStringList.Create;
  FBreakpoints := TObjectList<TBreakpoint>.Create(True);
  FMaps := TStringList.Create;
  FMaps.OwnsObjects := True;
  FMaps.CaseSensitive := False;
  FWatches := TStringList.Create;
  FWatches.CaseSensitive := True;
  FHistory := TStringList.Create;
  FHistory.CaseSensitive := True;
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
  FField.OnRecall := Recall;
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
  FMaps.Free;
  FWatches.Free;
  FHistory.Free;
  inherited;
end;

procedure TDebugController.UpdateEditors;
var I: Integer;
begin
  if not Assigned(MainForm) then Exit;
  for I := 0 to MainForm.EditorPageControlLeft.PageCount - 1 do
    TEditor(MainForm.EditorPageControlLeft.Pages[I]).Text.Invalidate;
end;

constructor TLineMap.Create(Count: Integer);
var I: Integer;
begin
  inherited Create;
  Lines := TList<Integer>.Create;
  for I := 0 to Count do Lines.Add(I); // index 0 unused: lines are one-based
end;

destructor TLineMap.Destroy;
begin
  Lines.Free;
  inherited;
end;

procedure TDebugController.Bind(E: TEditor);
begin
  E.Text.OnGutterClick := Gutter;
  E.Text.OnSpecialLineMarkup := MarkLine;
  View(E).AddEditHandler(LinesEdited);
end;

function TDebugController.Find(const Path: String; Line: Integer): TBreakpoint;
var B: TBreakpoint;
begin
  for B in FBreakpoints do
    if (B.Line = Line) and SameFileName(B.Path, Path) then Exit(B);
  Result := nil;
end;

function TDebugController.BreakpointLines(const Path: String): TArray<Integer>;
var B: TBreakpoint; I, J, T: Integer;
begin
  Result := nil;
  for B in FBreakpoints do
    if SameFileName(B.Path, Path) then Result := Result + [B.Line];
  for I := 1 to High(Result) do
    for J := I downto 1 do
      if Result[J - 1] > Result[J] then begin
        T := Result[J]; Result[J] := Result[J - 1]; Result[J - 1] := T;
      end;
end;

function TDebugController.ExecutionLine(const Path: String): Integer;
begin
  Result := 0;
  if FStopped and (FLine > 0) and SameFileName(FSource, Path) then Result := CurrentLine(Path, FLine);
end;

// Same rules as TSynEditMarkList.DoLinesEdited for a mark at column 1: a line break moves
// the lines after it, and the line itself when the break is at its start; joined lines
// move onto the line they join.
function MoveLine(Line, LinePos, BytePos, Breaks: Integer): Integer;
begin
  Result := Line;
  if Breaks > 0 then begin
    if (Line > LinePos) or ((Line = LinePos) and (BytePos <= 1)) then Inc(Result, Breaks);
  end else if Breaks < 0 then begin
    if Line > LinePos - Breaks then Inc(Result, Breaks)
    else if Line > LinePos then Result := LinePos;
  end;
end;

procedure TDebugController.LinesEdited(Sender: TSynEditStrings; aLinePos, aBytePos, aCount,
  aLineBrkCnt: Integer; aText: String);
var
  I, J: Integer; E: TEditor; Path: String; B, Other: TBreakpoint; Map: TLineMap;
begin
  if (aLineBrkCnt = 0) or not Assigned(MainForm) then Exit;
  E := nil;
  for I := 0 to MainForm.EditorPageControlLeft.PageCount - 1 do
    if IsEditorText(TEditor(MainForm.EditorPageControlLeft.Pages[I]), Sender) then
      E := TEditor(MainForm.EditorPageControlLeft.Pages[I]);
  if (E = nil) or (E.FileName = '') then Exit;
  Path := E.FileName;
  if E.IsPython then begin
    MainForm.PythonDebugger.Edited(Path,aLinePos,aBytePos,aLineBrkCnt);
    Exit;
  end;
  for B in FBreakpoints do
    if SameFileName(B.Path, Path) then B.Line := MoveLine(B.Line, aLinePos, aBytePos, aLineBrkCnt);
  // Two breakpoints joined onto one line: keep one.
  for I := FBreakpoints.Count - 1 downto 1 do begin
    B := FBreakpoints[I];
    if not SameFileName(B.Path, Path) then Continue;
    for J := 0 to I - 1 do begin
      Other := FBreakpoints[J];
      if (Other.Line = B.Line) and SameFileName(Other.Path, Path) then begin
        if Active and (B.Number <> '') then Send('-break-delete ' + B.Number);
        FBreakpoints.Delete(I);
        Break;
      end;
    end;
  end;
  if Active then begin
    I := FMaps.IndexOf(Path);
    if I < 0 then I := FMaps.AddObject(Path, TLineMap.Create(Sender.Count - aLineBrkCnt));
    Map := TLineMap(FMaps.Objects[I]);
    for J := 1 to Map.Lines.Count - 1 do
      Map.Lines[J] := MoveLine(Map.Lines[J], aLinePos, aBytePos, aLineBrkCnt);
  end;
end;

function TDebugController.CurrentLine(const Path: String; GdbLine: Integer): Integer;
var I: Integer; Map: TLineMap;
begin
  Result := GdbLine;
  I := FMaps.IndexOf(Path);
  if I < 0 then Exit;
  Map := TLineMap(FMaps.Objects[I]);
  if (GdbLine >= 1) and (GdbLine < Map.Lines.Count) then Result := Map.Lines[GdbLine];
end;

// The line GDB knows for an editor line: the first original line now at or below it.
function TDebugController.GdbLine(const Path: String; Line: Integer): Integer;
var I, J: Integer; Map: TLineMap;
begin
  Result := Line;
  I := FMaps.IndexOf(Path);
  if I < 0 then Exit;
  Map := TLineMap(FMaps.Objects[I]);
  for J := 1 to Map.Lines.Count - 1 do
    if Map.Lines[J] >= Line then Exit(J);
  Result := Map.Lines.Count - 1;
end;

function TDebugController.GdbLocation(const Path: String; Line: Integer): String;
begin
  Result := UnixPath(Path) + ':' + IntToStr(GdbLine(Path, Line));
end;

procedure TDebugController.MarkLine(Sender: TObject; Line: Integer; var Special: Boolean; Markup: TSynSelectedColor);
var E: TEditor;
begin
  E := TEditor(TSynEdit(Sender).Parent);
  if E.IsPython then begin
    if MainForm.PythonDebugger.Execution(E.FileName,Line) then begin
      Special := True; Markup.Background := $0088E8FF; Markup.Foreground := clBlack;
    end else if MainForm.PythonDebugger.Point(E.FileName,Line)<>nil then begin
      Special := True; Markup.Foreground := clWhite;
      if MainForm.PythonDebugger.Point(E.FileName,Line).Verified and
         (MainForm.PythonDebugger.Point(E.FileName,Line).VerifiedLine<>MainForm.PythonDebugger.Point(E.FileName,Line).Line) then
        Markup.Background := $006C4480
      else if MainForm.PythonDebugger.Point(E.FileName,Line).Verified then Markup.Background := $003C329C
      else Markup.Background := $00446390;
    end;
    Exit;
  end;
  if (E.FileName <> '') and (ExecutionLine(E.FileName) = Line) then begin
    Special := True;
    Markup.Background := $0088E8FF;
    Markup.Foreground := clBlack;
  end else if (E.FileName <> '') and Assigned(Find(E.FileName, Line)) then begin
    Special := True;
    Markup.Background := $003C329C;
    Markup.Foreground := clWhite;
  end;
end;

procedure TDebugController.Gutter(Sender: TObject; X, Y, Line: Integer; Mark: TSynEditMark);
begin
  if (Sender is TSynGutterBase) and (TSynGutterBase(Sender).SynEdit is TSynEdit) and
    (TSynEdit(TSynGutterBase(Sender).SynEdit).Parent is TEditor) then
    Toggle(TEditor(TSynEdit(TSynGutterBase(Sender).SynEdit).Parent), Line);
end;

procedure TDebugController.Toggle(E: TEditor; Line: Integer);
begin
  if (E.FileName = '') or (Line < 1) or (Line > E.Text.Lines.Count) then Exit;
  if E.IsPython then MainForm.PythonDebugger.Toggle(E.FileName,Line)
  else ToggleBreakpoint(E.FileName, Line);
end;

procedure TDebugController.ToggleBreakpoint(const Path: String; Line: Integer);
var B: TBreakpoint;
begin
  B := Find(Path, Line);
  if B = nil then begin
    B := TBreakpoint.Create;
    Inc(FNextId);
    B.Id := FNextId;
    B.Path := ExpandFileName(Path);
    B.Line := Line;
    EditorLine(B.Path, Line, B.Text);
    FBreakpoints.Add(B);
    if Active then Send('-break-insert ' + MIQuote(GdbLocation(B.Path, Line)), 'B' + IntToStr(B.Id));
  end else begin
    if Active and (B.Number <> '') then Send('-break-delete ' + B.Number);
    FBreakpoints.Remove(B);
  end;
  UpdateEditors;
end;

procedure TDebugController.Launch(const Gdb, Dir, Bin: String);
var
  SA: TSecurityAttributes;
  InputRead, OutputRead, OutputWrite: THandle;
  SI: TStartupInfoW;
  PI: TProcessInformation;
  Info: JOBOBJECT_EXTENDED_LIMIT_INFORMATION;
  Cmd, Env, Work: UnicodeString;
  ProgramPath, DataDir: String;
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
    // WinLibs 18.1 embeds a vendor staging path for its Python module.
    // Resolve the adjacent data tree, never one relative to the debuggee.
    ProgramPath := BuildProgram(Gdb);
    Cmd := UTF8Decode('"' + ProgramPath + '" --nx --interpreter=mi2 --silent');
    DataDir := ExtractFileDir(ExtractFileDir(ProgramPath)) + '\share\gdb';
    if FileExists(DataDir + '\python\gdb\__init__.py') then
      Cmd := Cmd + UTF8Decode(' --data-directory="' + DataDir + '"');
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
var Gdb, Bin: String; B: TBreakpoint;
begin
  if Active then Exit;
  // The program was just built from the saved files: GDB's lines are the editor's lines.
  FMaps.Clear;
  FPane.PageControl.ActivePage := FPane;
  FOutput.Clear;
  Bin := Profile.SearchPath;
  // Compiler Options > Programs > gdb, searched in the set's binary folders.
  Gdb := GdbPath(Profile);
  if Gdb = '' then raise Exception.Create('Debugger missing. Check Tools > Toolchain Setup and Compiler Options.');
  if Profile.FindTool(Profile.GdbName) = '' then
    WriteLine(Profile.Name + ' has no ' + Profile.GdbName + '; using ' + Gdb);
  if not FileExists(Target) then raise Exception.Create('The executable was not found.');
  FRoot := IncludeTrailingPathDelimiter(Dir);
  try
    Launch(Gdb, Dir, Bin);
    Send('-gdb-set pagination off');
    Send('-gdb-set confirm off');
    Send('-file-exec-and-symbols ' + MIQuote(UnixPath(Target)));
    if Args <> '' then Send('-exec-arguments ' + Args);
    Send('-break-insert -t main');
    for B in FBreakpoints do begin
      B.Number := '';
      Send('-break-insert ' + MIQuote(UnixPath(B.Path) + ':' + IntToStr(B.Line)), 'B' + IntToStr(B.Id));
    end;
    Send('-exec-run');
  except
    Stop;
    raise;
  end;
end;

procedure TDebugController.Stop;
var WasRunning: Boolean;
begin
  WasRunning := Active;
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
  FMaps.Clear;
  UpdateEditors;
  if WasRunning and Assigned(MainForm) and (MainForm.Debugger=Self) then
    MainForm.UpdateLanguageCommands;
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
      MainForm.Editor.SetLspCaret(CurrentLine(FSource, FLine) - 1, 0);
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
var Tag, Key, Value, Console: String; I: Integer; BP, Frame: TMIValue; B, Found: TBreakpoint;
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
            Found := nil;
            for B in FBreakpoints do if IntToStr(B.Id) = Key then Found := B;
            if Found = nil then Send('-break-delete ' + BP.S('number'))
            else Found.Number := BP.S('number');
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

procedure TDebugController.AddWatch(const Expr: String);
begin
  if (Trim(Expr) = '') or (FWatches.IndexOf(Expr) >= 0) then Exit;
  FWatches.Add(Expr);
  FWatchList.Items.Add(Expr);
end;

procedure TDebugController.RememberCommand(const S: String);
var I: Integer;
begin
  if Trim(S) = '' then Exit;
  I := FHistory.IndexOf(S);
  if I >= 0 then FHistory.Delete(I);
  FHistory.Add(S);
  while FHistory.Count > HistoryLimit do FHistory.Delete(0);
  FHistoryPos := FHistory.Count;
end;

procedure TDebugController.Recall(Delta: Integer);
begin
  if FHistory.Count = 0 then Exit;
  FHistoryPos := FHistoryPos + Delta;
  if FHistoryPos < 0 then FHistoryPos := 0;
  if FHistoryPos >= FHistory.Count then begin
    FHistoryPos := FHistory.Count;
    FField.Text := '';
  end else FField.Text := FHistory[FHistoryPos];
  FField.SelStart := Length(FField.Text);
end;

function InFiles(Files: TStrings; const Path: String): Boolean;
var F: String;
begin
  Result := False;
  if Files = nil then Exit;
  for F in Files do
    if SameFileName(ExpandFileName(F), Path) then Exit(True);
end;

procedure TDebugController.ExportState(Values: TStrings; const Root: String; Files: TStrings; WithSession: Boolean);
var B: TBreakpoint; N, I: Integer; Path, Text: String;
begin
  N := 0;
  for B in FBreakpoints do
    if InFiles(Files, B.Path) then begin
      Path := B.Path;
      if (Root <> '') and StartsText(IncludeTrailingPathDelimiter(Root), Path) then
        Path := ExtractRelativePath(IncludeTrailingPathDelimiter(Root), Path);
      Values.Add('Breakpoint' + IntToStr(N) + '=' + IntToStr(B.Line) + ',' + Path);
      if EditorLine(B.Path, B.Line, Text) then B.Text := Text;
      if B.Text <> '' then Values.Add('BreakpointLine' + IntToStr(N) + '=' + B.Text);
      Inc(N);
    end;
  if not WithSession then Exit;
  for I := 0 to FWatches.Count - 1 do Values.Add('Watch' + IntToStr(I) + '=' + FWatches[I]);
  for I := 0 to FHistory.Count - 1 do Values.Add('Command' + IntToStr(I) + '=' + FHistory[I]);
end;

// The file's lines as the editor shows them: the open buffer, else the file on disk decoded
// as the editor would (UTF-8, or Windows-1252 when it is not valid UTF-8).
procedure FileLines(const Path: String; Lines: TStrings);
var E: TEditor; S: String;
begin
  Lines.Clear;
  if Assigned(MainForm) then begin
    E := MainForm.FindEditor(Path);
    if Assigned(E) then begin
      Lines.Assign(E.Text.Lines);
      Exit;
    end;
  end;
  try
    S := TFile.ReadAllText(Path);
  except
    Exit;
  end;
  if Copy(S, 1, 3) = #$EF#$BB#$BF then System.Delete(S, 1, 3)
  else if FindInvalidUTF8Codepoint(PChar(S), Length(S)) >= 0 then S := CP1252ToUTF8(S);
  Lines.Text := S;
end;

function TDebugController.EditorLine(const Path: String; Line: Integer; out Text: String): Boolean;
var E: TEditor;
begin
  Result := False;
  Text := '';
  if not Assigned(MainForm) then Exit;
  E := MainForm.FindEditor(Path);
  if not Assigned(E) or (Line < 1) or (Line > E.Text.Lines.Count) then Exit;
  Text := Trim(E.Text.Lines[Line - 1]);
  Result := True;
end;

procedure TDebugController.Note(const S: String);
begin
  WriteLine(S);
  if Assigned(OnNote) then OnNote(S);
end;

procedure TDebugController.ReloadEditor(E: TEditor);
var Values, Files: TStringList;
begin
  Values := TStringList.Create;
  Files := TStringList.Create;
  try
    Files.Add(E.FileName);
    ExportState(Values, '', Files, False);
    E.Reload;
    if Values.Count > 0 then ImportState(Values, '', Files, False);
  finally
    Files.Free;
    Values.Free;
  end;
end;

procedure TDebugController.ImportState(Values: TStrings; const Root: String; Files: TStrings; WithSession: Boolean);
var
  I, J, K, Line, Comma, Count, Found: Integer;
  Key, Value, Path, Text: String;
  B: TBreakpoint;
  Texts, Lines: TStringList;
  HasText: Boolean;
begin
  for I := FBreakpoints.Count - 1 downto 0 do
    if InFiles(Files, FBreakpoints[I].Path) then begin
      if Active and (FBreakpoints[I].Number <> '') then Send('-break-delete ' + FBreakpoints[I].Number);
      FBreakpoints.Delete(I);
    end;
  if WithSession then begin
    FWatches.Clear;
    FWatchList.Items.Clear;
    FHistory.Clear;
  end;
  Texts := TStringList.Create; // BreakpointLineN by N
  Lines := TStringList.Create;
  try
    for I := 0 to Values.Count - 1 do
      if StartsText('BreakpointLine', Values.Names[I]) then
        Texts.Values[Copy(Values.Names[I], 15, MaxInt)] := Trim(Values.ValueFromIndex[I]);
    for I := 0 to Values.Count - 1 do begin
      Key := Values.Names[I];
      Value := Values.ValueFromIndex[I];
      if StartsText('BreakpointLine', Key) then Continue;
      if StartsText('Breakpoint', Key) then begin
        Comma := Pos(',', Value);
        Line := StrToIntDef(Copy(Value, 1, Comma - 1), 0);
        Path := Trim(Copy(Value, Comma + 1, MaxInt));
        if (Comma < 2) or (Line < 1) or (Path = '') then Continue;
        if (Root <> '') and not ((Length(Path) > 1) and ((Path[2] = ':') or StartsStr('\\', Path))) then
          Path := IncludeTrailingPathDelimiter(Root) + Path;
        Path := ExpandFileName(Path);
        if not InFiles(Files, Path) or not FileExists(Path) then Continue;
        FileLines(Path, Lines);
        Count := Lines.Count;
        HasText := Texts.IndexOfName(Copy(Key, 11, MaxInt)) >= 0;
        Text := Texts.Values[Copy(Key, 11, MaxInt)];
        if HasText and ((Line > Count) or (Trim(Lines[Line - 1]) <> Text)) then begin
          // The file changed since the breakpoint was saved. Follow the line only when its
          // text is on exactly one line now; otherwise say so and leave the breakpoint out.
          Found := 0;
          if Text <> '' then
            for K := 0 to Count - 1 do
              if Trim(Lines[K]) = Text then begin
                if Found = 0 then Found := K + 1 else Found := -1;
              end;
          if Found > 0 then begin
            Note(Format('Breakpoint moved from line %d to line %d of %s: the file changed outside the IDE.',
              [Line, Found, ExtractFileName(Path)]));
            Line := Found;
          end else begin
            Note(Format('Breakpoint at line %d of %s was removed: the file changed outside the IDE and ' +
              'the line "%s" is %s.', [Line, ExtractFileName(Path), Text,
              IfThen(Found < 0, 'on more than one line', 'no longer there')]));
            Continue;
          end;
        end;
        // Without saved text (older state files): a line past the end is stale.
        if (Line > Count) or Assigned(Find(Path, Line)) then Continue;
        B := TBreakpoint.Create;
        Inc(FNextId);
        B.Id := FNextId;
        B.Path := Path;
        B.Line := Line;
        B.Text := Trim(Lines[Line - 1]);
        FBreakpoints.Add(B);
        if Active then Send('-break-insert ' + MIQuote(GdbLocation(Path, Line)), 'B' + IntToStr(B.Id));
      end else if WithSession and StartsText('Watch', Key) then AddWatch(Value)
      else if WithSession and StartsText('Command', Key) then RememberCommand(Value);
    end;
  finally
    Lines.Free;
    Texts.Free;
  end;
  J := FHistory.Count;
  FHistoryPos := J;
  UpdateEditors;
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
  RememberCommand(S);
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
    AddWatch(Expr);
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
    7: if Assigned(MainForm.Editor) and (MainForm.Editor.FileName <> '') then Send('-exec-until ' +
      MIQuote(GdbLocation(MainForm.Editor.FileName, MainForm.Editor.Text.CaretY)));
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
