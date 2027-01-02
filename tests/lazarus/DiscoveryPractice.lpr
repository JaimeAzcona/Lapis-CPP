// SPDX-License-Identifier: GPL-2.0-or-later
// Semantic discovery in the way a user works: the real main form, editor and engine with
// the real clangd and Pyright, for items 6, 10 and 12 of docs/milestones/M8_ACCEPTANCE.md.
//   DiscoveryPractice progress -c <profile> <work folder> <c|cpp|py> <interruptions> <seed>
//   DiscoveryPractice memory   -c <profile> <work folder> all <rounds> <seed>
//   DiscoveryPractice endure   -c <profile> <work folder> all <minutes> <seed>
// The work folder is a copy of tests/lazarus/practice. There '@def x' marks the line that
// defines x, '@decl x' one that only declares it, and '@use x' the place that names it.
// A second word is the name that is written there. 'or y' is what a virtual call may reach
// too. That is the truth, written by hand.
// LAPIS_PRACTICE_BREAK spoils one thing, to show that its check can fail: truth, leak,
// handles, stale, validated, hang, raise, restart, resume, close.
program DiscoveryPractice;

{$mode delphi}{$H+}{$codepage utf8}

{$IFNDEF LAPIS_SPIDER_SEMANTICS}{$FATAL This tests nothing without the engine.}{$ENDIF}

uses
  Interfaces, Windows, SysUtils, StrUtils, Classes, Math, Forms, Controls, StdCtrls, ComCtrls, Menus, LCLType, CommCtrl, SynEditKeyCmds, JwaTlHelp32,
  LclMain, LclEditor, LclLanguage, LclSpiderReports, LspSession, LspLifecycle, SpiderGraph, SpiderBroker, SpiderDiscovery, SpiderWorker;

type
  TTest = function: Boolean;
  TMark = record Id, Name, Path, Other: String; Line, Column: Integer end; // both from 1
  TMarks = array of TMark;
  TStep = (stStart, stCheck, stRest, stShowGraph, stShowSource, stOpen, stClose, stType, stUndo, stSave, stOutside,
    stAnalyze, stCancel, stResume, stGoTo, stComplete, stJump, stKill, stExit);

  // Asks the UI thread for an answer about once in a millisecond.
  TWatch = class(TThread)
  protected
    procedure Execute; override;
  public
    Window: HWND;
    Longest: array[TStep] of QWord;
    Over50, Over200: Integer;
  end;

  THandler = class
    procedure Raised(Sender: TObject; E: Exception);
  end;

  TMemory = record // PROCESS_MEMORY_COUNTERS_EX
    Size, Faults: DWORD;
    PeakSet, SetSize, PeakPaged, Paged, PeakNonPaged, NonPaged, PageFile, PeakPageFile, PrivateUsage: SIZE_T;
  end;
  TResources = record Bytes, Heap: Int64; Handles, Gdi, User: DWORD end;

const
  StepName: array[TStep] of String = ('start', 'check', 'rest', 'show graph', 'show source', 'open file', 'close file', 'typing', 'undo',
    'save', 'outside change', 'analyze', 'cancel', 'resume', 'go to', 'completion', 'jump', 'kill server', 'exit');
  MiB = 1024 * 1024;
  MemoryLimit = 5 * MiB;     // item 6 of the contract
  AnalysisMs = 120000;
  AnswerMs = 1000;           // the UI thread must answer within this time
  KillEveryMs = 90000;       // a session forgets its restarts after 60 s of work

var
  Mode, Root, Kinds, Sabotage: String;
  Files: TStringList;        // of all kinds in use
  Defs, Decls, Uses_: TMarks;
  Failures, Prompts: Integer;
  Step: TStep;
  Beat, Began: QWord;        // Beat: the script still runs
  Watch: TWatch;
  Handler: THandler;
  Hint: String;

function K32GetProcessMemoryInfo(Process: THandle; out Memory: TMemory; Size: DWORD): BOOL; stdcall; external 'kernel32.dll';
function GetProcessHandleCount(Process: THandle; out Count: DWORD): BOOL; stdcall; external 'kernel32.dll';
function GetGuiResources(Process: THandle; Flags: DWORD): DWORD; stdcall; external 'user32.dll';

procedure Say(const S: String);
begin
  WriteLn(Format('%7.1f  %s', [(GetTickCount64 - Began) / 1000, S]));
  Flush(Output);
end;

procedure Fail(const S: String);
begin
  Inc(Failures);
  Say('FAIL ' + S);
end;

procedure Check(Ok: Boolean; const S: String);
begin
  if Ok then Say('PASS ' + S) else Fail(S);
end;

procedure Need(Ok: Boolean; const S: String);
begin
  if not Ok then raise Exception.Create(S);
end;

procedure THandler.Raised(Sender: TObject; E: Exception);
begin
  Fail('exception in ' + StepName[Step] + ': ' + E.ClassName + ' ' + E.Message);
  DumpExceptionBackTrace(Output);
end;

function DiskAnswer(const Path: String; Missing, Modified: Boolean): TModalResult;
begin
  Say('  asked about ' + ExtractFileName(Path) + ', it was changed outside. Reload');
  Inc(Prompts);
  Result := mrYes;
end;

function SaveAnswer(const Caption: String): TModalResult;
begin
  Fail('asked to save ' + Caption + ', which should not be needed');
  Result := mrNo;
end;

function TellWindow(H: HWND; L: LPARAM): BOOL; stdcall;
var S: array[0..255] of Char;
begin
  GetWindowTextA(H, S, 255);
  if IsWindowVisible(H) then WriteLn('  window: ', S);
  Result := True;
end;

procedure TWatch.Execute;
var Start, Took: QWord; Answer: PtrUInt; Was: TStep;
begin
  while not Terminated do begin
    Was := Step;
    Start := GetTickCount64;
    Answer := 0;
    SendMessageTimeout(Window, WM_NULL, 0, 0, SMTO_NORMAL, 10000, Answer);
    Took := GetTickCount64 - Start;
    if Took > Longest[Was] then Longest[Was] := Took;
    Inc(Over50, Ord(Took > 50));
    Inc(Over200, Ord(Took > 200));
    // A dialog that nobody answers, or a loop. Nothing else would end this.
    if GetTickCount64 > Beat + 120000 then begin
      WriteLn('FAIL the script stands still in ', StepName[Step]);
      EnumThreadWindows(MainThreadID, @TellWindow, 0);
      Flush(Output);
      TerminateProcess(GetCurrentProcess, 3);
    end;
    Sleep(1);
  end;
end;

procedure Spin;
var None: THandle;
begin
  Beat := GetTickCount64;
  Application.ProcessMessages;
  CheckSynchronize;
  None := 0;
  MsgWaitForMultipleObjects(0, None, False, 1, QS_ALLINPUT);
end;

procedure Pause(Time: Integer);
var T: QWord;
begin
  T := GetTickCount64 + QWord(Time);
  repeat Spin until GetTickCount64 >= T;
end;

function WaitFor(Test: TTest; Time: Integer): Boolean;
var T: QWord;
begin
  T := GetTickCount64 + QWord(Time);
  repeat
    Result := Test();
    if not Result then Spin;
  until Result or (GetTickCount64 > T);
end;

{ Files and the truth in them }

function D: TSpiderDiscovery; begin Result := MainForm.Discovery end;

function FindEditor(const Path: String): TEditor;
var I: Integer;
begin
  for I := 0 to MainForm.EditorPageControlLeft.PageCount - 1 do begin
    Result := TEditor(MainForm.EditorPageControlLeft.Pages[I]);
    if SameFileName(Result.FileName, Path) then Exit;
  end;
  Result := nil;
end;

function ReadFile_(const Path: String): String;
var S: TStringStream; F: TFileStream;
begin
  S := TStringStream.Create('');
  F := TFileStream.Create(Path, fmOpenRead or fmShareDenyNone);
  try S.CopyFrom(F, F.Size); Result := S.DataString finally F.Free; S.Free end;
end;

procedure WriteFile_(const Path, Text: String);
var F: TFileStream;
begin
  F := TFileStream.Create(Path, fmCreate);
  try F.WriteBuffer(Text[1], Length(Text)) finally F.Free end;
end;

function LinesOf(const Path: String): TStringList;
var E: TEditor;
begin
  Result := TStringList.Create;
  E := FindEditor(Path);
  if E <> nil then Result.Assign(E.Text.Lines) else Result.Text := ReadFile_(Path);
end;

function WordAt(const S: String; Column: Integer): String;
var I: Integer;
begin
  I := Column;
  while (I >= 1) and (I <= Length(S)) and (S[I] in ['A'..'Z', 'a'..'z', '0'..'9', '_']) do Inc(I);
  Result := Copy(S, Column, I - Column);
end;

function PlaceOf(const Name, S: String): Integer; // as a whole word, from 1
begin
  Result := Pos(Name, S);
  while (Result > 0) and ((WordAt(S, Result) <> Name) or ((Result > 1) and (S[Result - 1] in ['A'..'Z', 'a'..'z', '0'..'9', '_']))) do
    Result := Pos(Name, S, Result + 1);
end;

// From the texts as they are now, the unsaved ones included.
procedure ReadMarks;
var Path, S: String; L: TStringList; I, At: Integer; M: TMark; Words: TStringArray;
begin
  Defs := nil;
  Decls := nil;
  Uses_ := nil;
  for Path in Files do begin
    L := LinesOf(Path);
    try
      for I := 0 to L.Count - 1 do begin
        S := L[I];
        At := Max(Max(Pos('@def ', S), Pos('@use ', S)), Pos('@decl ', S));
        if At = 0 then Continue;
        Words := Trim(Copy(S, Pos(' ', S, At), 99)).Split([' ']);
        M.Id := ExtractFileName(ExtractFileDir(Path)) + ' ' + Words[0];
        M.Path := Path;
        M.Line := I + 1;
        M.Name := Words[0].Split(['.'])[0];
        M.Other := '';
        if (High(Words) = 2) and (Words[1] = 'or') then M.Other := ExtractFileName(ExtractFileDir(Path)) + ' ' + Words[2]
        else if High(Words) > 0 then M.Name := Words[1];
        M.Column := PlaceOf(M.Name, Copy(S, 1, At - 1));
        Need(M.Column > 0, 'no ' + M.Name + ' in ' + S);
        if Copy(S, At, 5) = '@def ' then begin
          if Sabotage = 'truth' then Inc(M.Line);
          Defs := Defs + [M];
        end else if Copy(S, At, 5) = '@use ' then Uses_ := Uses_ + [M]
        else Decls := Decls + [M];
      end;
    finally L.Free end;
  end;
end;

function DefOf(const U: TMark): TMark;
begin
  for Result in Defs do if Result.Id = U.Id then Exit;
  raise Exception.Create('no definition of ' + U.Id);
end;

function UseAgain(const U: TMark): TMark; // where it is now
begin
  ReadMarks;
  for Result in Uses_ do if (Result.Id = U.Id) and SameFileName(Result.Path, U.Path) then Exit;
  raise Exception.Create('no use of ' + U.Id);
end;

function LastName(const S: String): String; // 'geo::Box::weight(int)' -> 'weight'
var I: Integer;
begin
  Result := S;
  I := Pos('(', Result);
  if I > 1 then SetLength(Result, I - 1);
  I := Length(Result);
  while (I > 0) and (Result[I] in ['A'..'Z', 'a'..'z', '0'..'9', '_', '~']) do Dec(I);
  Delete(Result, 1, I);
end;

function Where(const Path: String; Line: Integer): String;
begin Result := Format('%s:%d', [ExtractFileName(Path), Line]) end;

// clangd reads an included file from the disk, so its places in one that is not saved are
// those of the saved text. The caller counts it.
var Unsaved: Integer;
function OnDisk(const R: TSpiderReport; const Id: String): Boolean;
var L: TStringList; E: TEditor; S: String;
begin
  E := FindEditor(R.TargetPath);
  Result := (E <> nil) and E.Text.Modified and not E.IsPython;
  if not Result then Exit;
  L := TStringList.Create;
  try
    L.Text := ReadFile_(R.TargetPath);
    Result := (R.TargetLine >= 1) and (R.TargetLine <= L.Count);
    if Result then S := L[R.TargetLine - 1] + #10;
  finally L.Free end;
  Result := Result and ((Pos('@def ' + Copy(Id, Pos(' ', Id) + 1, 99) + #10, S) > 0) or (Pos('@decl ' + Copy(Id, Pos(' ', Id) + 1, 99) + #10, S) > 0));
end;

// Whether the current reports lead from this use to its definition, and nowhere else than
// there or to a declaration of the same function. The project index is off, so clangd knows a
// definition only from a file that is open. If it is closed, the declaration must be there.
var Declared: Integer; // how often that was so
function Judge(const U: TMark; out Said: String): Boolean;
var R: TSpiderReport; Target, M: TMark; Same, Found, Header: Boolean;
begin
  Found := False;
  Header := False;
  Said := '';
  Target := DefOf(U);
  for R in D.Reports(False, MaxInt) do begin
    if R.Outdated or not SameFileName(R.Path, U.Path) or (R.Line <> U.Line) or (R.Column <> U.Column) then Continue;
    Same := SameFileName(R.TargetPath, Target.Path) and (R.TargetLine = Target.Line);
    Found := Found or Same;
    for M in Decls + Defs do Same := Same or (((M.Id = U.Id) or (M.Id = U.Other)) and SameFileName(R.TargetPath, M.Path) and (R.TargetLine = M.Line));
    for M in Decls do Header := Header or ((M.Id = U.Id) and SameFileName(R.TargetPath, M.Path) and (R.TargetLine = M.Line));
    if not Same and OnDisk(R, U.Id) then begin
      Inc(Unsaved);
      Say(Format('DIFFERS %s: %s is the place in the saved text, but the file is not saved', [U.Id, Where(R.TargetPath, R.TargetLine)]));
      Same := True;
    end;
    if not Same then Said := Said + Format(' [%s %s at %s]', [IfThen(R.Relation = wrCalls, 'may call', 'uses'), R.Target, Where(R.TargetPath, R.TargetLine)]);
  end;
  if not Found and Header and (Said = '') and (Pos('py ', U.Id) = 0) and (FindEditor(Target.Path) = nil) then begin
    Inc(Declared);
    Found := True;
    Say(Format('DECLARATION of %s is all that is reported, the file of its definition is closed', [U.Id]));
  end;
  Result := Found and (Said = '');
  if Said <> '' then Said := 'wrong:' + Said;
  if not Found then Said := 'definition not reported ' + Said;
end;

procedure ExplainGaps;
var S: String;
begin for S in D.Gaps do Say('     ' + S) end;

// What there is about a use that was judged wrong.
procedure Explain(const U: TMark);
var R: TSpiderReport;
begin
  for R in D.Reports(False, MaxInt) do
    if (R.Target = U.Name) or (LastName(R.Target) = U.Name) then
      Say(Format('     %s:%d %s in %s%s, outdated %s', [Where(R.Path, R.Line), R.Column, R.Target, Where(R.TargetPath, R.TargetLine), IfThen(FindEditor(R.TargetPath) = nil, ' (closed)'), BoolToStr(R.Outdated, True)]));
  ExplainGaps;
end;

{ The window }

function MenuItem(const Path: String): TMenuItem;
var Part, S: String; I: Integer; Next: TMenuItem;
begin
  Result := MainForm.MainMenu.Items;
  for Part in Path.Split(['|']) do begin
    Next := nil;
    for I := 0 to Result.Count - 1 do begin
      S := StringReplace(Result.Items[I].Caption, '&', '', [rfReplaceAll]);
      if Pos(#9, S) > 0 then S := Copy(S, 1, Pos(#9, S) - 1);
      if SameText(S, Part) then Next := Result.Items[I];
    end;
    Need(Next <> nil, 'no menu ' + Path);
    Result := Next;
  end;
end;

procedure Command(const Path: String);
begin
  Need(MenuItem(Path).Enabled, 'the menu is off: ' + Path);
  MenuItem(Path).Click;
end;

function FindButton(Parent: TWinControl; const Title: String): TButton;
var I: Integer;
begin
  Result := nil;
  for I := 0 to Parent.ControlCount - 1 do begin
    if (Parent.Controls[I] is TButton) and SameText(StringReplace(TButton(Parent.Controls[I]).Caption, '&', '', []), Title) then
      Exit(TButton(Parent.Controls[I]));
    if Parent.Controls[I] is TWinControl then Result := FindButton(TWinControl(Parent.Controls[I]), Title);
    if Result <> nil then Exit;
  end;
end;

function Press(const Title: String): Boolean;
var B: TButton;
begin
  B := FindButton(MainForm, Title);
  Result := (B <> nil) and B.Enabled;
  if Result then B.Click;
end;

function Pane: TSpiderReports; begin Result := TSpiderReports(MainForm.FindComponent('SpiderwebReports')) end;

procedure ShowGraph;
begin
  Step := stShowGraph;
  if not MainForm.ShowingGraph then Command('View|Spiderweb');
  Spin;
end;

procedure ShowSource;
begin
  Step := stShowSource;
  if MainForm.ShowingGraph then Need(Press('Source'), 'no button Source');
  Spin;
end;

function Activate(const Path: String): TEditor;
begin
  Step := stOpen;
  MainForm.OpenFile(Path);
  Spin;
  Result := MainForm.Editor;
  Need((Result <> nil) and SameFileName(Result.FileName, Path), 'not opened: ' + Path);
end;

{ Servers }

function MyServers: TArray<TProcessEntry32>;
var H: THandle; P: TProcessEntry32;
begin
  Result := nil;
  H := CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
  P.dwSize := SizeOf(P);
  if Process32First(H, P) then
    repeat
      if (P.th32ParentProcessID = GetCurrentProcessId) and (SameText(P.szExeFile, 'clangd.exe') or SameText(P.szExeFile, 'node.exe')) then
        Result := Result + [P];
    until not Process32Next(H, P);
  CloseHandle(H);
end;

var ToldPids: String;
procedure TellServers;
var P: TProcessEntry32; S: String;
begin
  for P in MyServers do begin
    S := Format('server %s pid %d', [String(P.szExeFile), P.th32ProcessID]);
    if Pos(S + ';', ToldPids) = 0 then begin
      ToldPids := ToldPids + S + ';';
      Say(S);
    end;
  end;
end;

function ServersReady: Boolean;
var I: Integer;
begin
  Result := MainForm.Language.Servers.Count > 0;
  for I := 0 to MainForm.Language.Servers.Count - 1 do
    with MainForm.Language.Servers.Items[I] do Result := Result and (State = csReady) and Synchronized;
end;

function Owed: Integer;
var I: Integer;
begin
  Result := 0;
  for I := 0 to MainForm.Language.Servers.Count - 1 do Inc(Result, MainForm.Language.Servers.Items[I].SideOwed);
end;

function AnalysisDone: Boolean; begin Result := D.State <> asRunning end;

// Nothing is asked or answered for three seconds.
var RestStarted: Integer; RestSince: QWord;
function Resting: Boolean;
var I: Integer;
begin
  Result := ServersReady and (D.State <> asRunning) and (D.Broker.InFlight + D.Broker.Waiting = 0) and (Owed = 0) and
    (D.Broker.Stats.Started = RestStarted);
  for I := 0 to MainForm.Language.Servers.Count - 1 do Result := Result and MainForm.Language.Servers.Items[I].Quiet;
  if not Result then begin
    RestStarted := D.Broker.Stats.Started;
    RestSince := GetTickCount64;
  end;
  Result := Result and (GetTickCount64 >= RestSince + 3000);
end;

function Rest: Boolean;
begin
  ShowGraph;
  Step := stRest;
  RestSince := GetTickCount64;
  Result := WaitFor(Resting, AnalysisMs + 60000);
  Step := stCheck;
end;

{ What must always hold }

// Every current report names, at its place in the text of now, what it is about. An old
// report that counts as current does not once the lines have moved.
// What has to be written at the place of a report: the name of its target, and the file
// for an include or the module for an import. A base can be written by another name.
function Written(const R: TSpiderReport; const Line: String; out Name: String): String;
begin
  Name := WordAt(Line, R.Column);
  Result := LastName(R.Target);
  case R.Relation of
    wrIncludes: begin
      Name := Copy(Line, R.Column, Length(R.Target) + 2);
      Result := '"' + R.Target + '"';
    end;
    wrImports: begin
      Result := ChangeFileExt(R.Target, '');
      if Result = '__init__' then Result := ExtractFileName(ExcludeTrailingPathDelimiter(ExtractFilePath(R.TargetPath)));
    end;
    wrInherits: if EndsStr(' through ' + Name, Copy(R.Reason + ' (', 1, Pos(' (', R.Reason + ' (') - 1)) then Result := Name;
  end;
end;

procedure CheckReports(const After: String);
var Wanted: String; R: TSpiderReport; L: TStringList; Path, S, Name: String; Count, Known, Bad: Integer; M, T: TMark; Validated: Boolean;
begin
  Step := stCheck;
  ReadMarks;
  Count := 0; Known := 0; Bad := 0;
  L := nil;
  Path := '';
  try
    for R in D.Reports(False, MaxInt) do begin
      if R.Outdated then Continue;
      Inc(Count);
      Validated := R.Validated or ((Sabotage = 'validated') and (Count = 1));
      Inc(Known, Ord(Validated));
      if (L = nil) or not SameText(Path, R.Path) then begin
        FreeAndNil(L);
        Path := R.Path;
        L := LinesOf(Path);
      end;
      S := '';
      if (R.Line >= 1) and (R.Line <= L.Count) then S := L[R.Line - 1];
      Wanted := Written(R, S, Name);
      if Sabotage = 'validated' then Name := Name + 'x';
      if Validated then begin
        Need(R.Provider <> '', 'a validated use without a server');
        if Name <> Wanted then Fail(Format('%s: validated, but %s has "%s" and not %s', [After, Where(Path, R.Line), Name, R.Target]));
        for M in Uses_ do
          if SameFileName(M.Path, R.Path) and (M.Line = R.Line) and (M.Column = R.Column) then begin
            T := DefOf(M);
            if not SameFileName(T.Path, R.TargetPath) or (T.Line <> R.TargetLine) then
              Fail(Format('%s: validated the wrong target of %s: %s', [After, M.Id, Where(R.TargetPath, R.TargetLine)]));
          end;
      end else if (Name <> Wanted) and (Name <> 'surface') then begin
        Inc(Bad);
        if Bad <= 3 then Fail(Format('%s: %s has "%s", but the current report says %s', [After, Where(Path, R.Line) + IfThen(FindEditor(Path) = nil, ' (closed)'), Name, R.Target]));
      end;
    end;
  finally L.Free end;
  if Bad > 3 then Say(Format('     and %d more', [Bad - 3]));
  Hint := Format('%d current reports, %d validated', [Count, Known]);
end;

// Straight after a change no report from before may be current.
procedure CheckOutdated(const After: String);
var R: TSpiderReport; Old: Integer;
begin
  Step := stCheck;
  if Sabotage <> 'stale' then D.Tick;
  Old := 0;
  for R in D.Reports(False, MaxInt) do Inc(Old, Ord(not R.Outdated));
  if Old > 0 then Fail(Format('%d reports are still current after %s', [Old, After]));
end;

function Resources: TResources;
var M: TMemory;
begin
  M.Size := SizeOf(M);
  K32GetProcessMemoryInfo(GetCurrentProcess, M, SizeOf(M));
  Result.Bytes := M.PrivateUsage;
  Result.Heap := GetFPCHeapStatus.CurrHeapUsed;
  GetProcessHandleCount(GetCurrentProcess, Result.Handles);
  Result.Gdi := GetGuiResources(GetCurrentProcess, 0);
  Result.User := GetGuiResources(GetCurrentProcess, 1);
end;

function Describe(const R: TResources): String;
begin
  Result := Format('private %.2f MiB, Pascal heap %.2f MiB, handles %d, GDI %d, USER %d, graph store %.2f MiB with %d facts',
    [R.Bytes / MiB, R.Heap / MiB, R.Handles, R.Gdi, R.User, D.Graph.AccountedBytes / MiB, D.Graph.FactCount]);
end;

procedure CheckEmpty(const After: String);
begin
  if D.Broker.InFlight + D.Broker.Waiting > 0 then Fail(After + ': the queue of the broker is not empty');
  if Owed > 0 then Fail(Format('%s: %d answers are owed', [After, Owed]));
  if D.Broker.Stored.Stored > 0 then Fail(Format('%s: %d bytes of replies are kept', [After, D.Broker.Stored.Stored]));
  if D.Graph.AccountedBytes > DiscoveryStore then Fail(Format('%s: the graph uses %d bytes', [After, D.Graph.AccountedBytes]));
end;

{ What the user does }

procedure PutCaret(const M: TMark);
begin
  Activate(M.Path).Text.LogicalCaretXY := Point(M.Column + 1, M.Line);
end;

procedure Analyze(const U: TMark);
begin
  PutCaret(U);
  Step := stAnalyze;
  Command('View|Analyze Symbol in Spiderweb');
  Need((D.State = asRunning) and (D.Subject = U.Name), 'the analysis of ' + U.Name + ' does not begin: ' + Pane.Status.Caption);
end;

function Finish: Boolean;
begin
  ShowGraph;
  Step := stAnalyze;
  Result := WaitFor(AnalysisDone, AnalysisMs);
  Step := stCheck;
end;

procedure TypeText(E: TEditor; const S: String);
var C: Char;
begin
  Step := stType;
  for C in S do begin
    if C = #10 then E.Text.CommandProcessor(ecLineBreak, #0, nil) else E.Text.CommandProcessor(ecChar, C, nil);
    Pause(5 + Random(30));
  end;
end;

// Behind the word, so that the text is not the end of what was typed there before. The
// editor would undo both at once.
procedure ToNote(E: TEditor);
var I: Integer;
begin
  for I := 0 to E.Text.Lines.Count - 1 do
    if Pos('note', E.Text.Lines[I]) > 0 then begin
      E.Text.LogicalCaretXY := Point(Pos('note', E.Text.Lines[I]) + 4, I + 1);
      Exit;
    end;
  Need(False, 'there is no note in ' + E.FileName);
end;

procedure UndoTo(E: TEditor; const Text: String);
var I: Integer;
begin
  Step := stUndo;
  for I := 1 to 500 do begin
    if E.BufferText = Text then Break;
    Command('Edit|Undo');
    Pause(3);
  end;
  if E.BufferText <> Text then Fail('undo does not bring back ' + E.FileName);
end;

procedure Complete(const U: TMark);
begin
  PutCaret(U);
  Step := stComplete;
  Command('Search|Code Completion');
  Pause(300 + Random(500));
  MainForm.Language.Dismiss(nil);
end;

var JumpPath: String; JumpLine: Integer;
function Jumped: Boolean;
begin
  Result := (MainForm.Editor <> nil) and SameFileName(MainForm.Editor.FileName, JumpPath) and
    (MainForm.Editor.Text.LogicalCaretXY.Y = JumpLine);
end;

function Jump(const U: TMark): Boolean;
begin
  PutCaret(U);
  JumpPath := DefOf(U).Path;
  JumpLine := DefOf(U).Line;
  Step := stJump;
  Command('Search|Goto Implementation');
  Result := WaitFor(Jumped, 10000);
end;

procedure OpenAll;
var Path: String;
begin
  for Path in Files do Activate(Path);
  if FindEditor('') <> nil then begin // the untitled one, or Save All asks for its name
    MainForm.EditorPageControlLeft.ActivePage := FindEditor('');
    Command('File|Close');
  end;
  Activate(Files[Files.Count - 1]);
  Need(WaitFor(ServersReady, 60000), 'the servers do not start');
  ShowGraph;
  Need(D <> nil, 'this program has no discovery');
  TellServers;
end;

{ Item 10 }

procedure Progress(Times: Integer);
var U: TMark; Said: String; Passive, Asked, Missed, I, N, Turn: Integer; Ok, Done: Boolean;
const Ways: array[0..3] of String = ('hiding the graph', 'typing elsewhere', 'completion', 'go to implementation');

  function Interrupt(Way: Integer; U: TMark): Boolean; // False if it was done too soon
  var T: QWord; Before: Integer; E: TEditor;
  begin
    Before := D.Broker.Stats.Started;
    Analyze(U);
    T := GetTickCount64 + 5000;
    while (D.Broker.Stats.Started = Before) and (D.State = asRunning) and (GetTickCount64 < T) do Spin;
    Pause(Random(100));
    if D.State <> asRunning then Exit(False);
    ShowSource;
    if D.State <> asRunning then Exit(False);
    case Way of
      1: begin
        E := Activate(U.Path);
        ToNote(E);
        TypeText(E, 'seen'#10); // everything below moves
      end;
      2: Complete(U);
      3: if not Jump(U) then Fail('go to implementation does not find ' + U.Id);
    end;
    Pause(1500);
    if Sabotage = 'resume' then D.Cancel;
    // It must still be there, and nothing is asked while the graph is hidden.
    if not (D.State in [asRunning, asComplete, asIncomplete]) then Fail(Ways[Way] + ' ended the analysis: ' + D.Status);
    Say('     hidden: ' + D.Status);
    Result := D.State = asRunning;
  end;

begin
  Ok := Rest;
  Check(Ok, 'the servers come to rest: ' + D.Status);
  Check(D.Outlined = Files.Count, Format('%d of %d open files are outlined by themselves', [D.Outlined, Files.Count]));
  ReadMarks;
  Check(Length(Uses_) = 20, Format('the project has %d targets', [Length(Uses_)]));
  Passive := 0; Asked := 0; Missed := 0;
  for U in Uses_ do begin
    if Judge(U, Said) then begin Inc(Passive); Continue end;
    if Pos('wrong', Said) > 0 then Say('     by itself ' + U.Id + ': ' + Said);
    Analyze(U);
    if not Finish then Fail('the analysis of ' + U.Id + ' does not end: ' + D.Status);
    if Judge(U, Said) then begin Inc(Asked); Continue end;
    Inc(Missed);
    Say(Format('MISS %s, used at %s, is at %s: %s. %s', [U.Id, Where(U.Path, U.Line), Where(DefOf(U).Path, DefOf(U).Line), Said, D.Status]));
  end;
  Check(Missed = 0, Format('of %d targets %d were found by discovery itself, %d by analyses, %d missed', [Length(Uses_), Passive, Asked, Missed]));
  // The answers of an analysis must not lead elsewhere either.
  Asked := 0;
  for U in Uses_ do begin
    Analyze(U);
    if not Finish then Fail('the analysis of ' + U.Id + ' does not end: ' + D.Status);
    if Judge(U, Said) then Inc(Asked) else Say(Format('MISS analysis of %s, used at %s: %s', [U.Id, Where(U.Path, U.Line), Said]));
  end;
  Check(Asked = Length(Uses_), Format('%d analyses of the %d targets lead to them and nowhere else', [Asked, Length(Uses_)]));
  CheckReports('progress');
  Say('     ' + Hint);
  for Turn := 0 to 3 do begin
    N := 0;
    for I := 1 to Times * 10 do begin
      if N = Times then Break;
      ReadMarks;
      U := Uses_[Random(Length(Uses_))];
      if not Interrupt(Turn, U) then Continue;
      Inc(N);
      Done := Finish; // it only shows the graph and waits
      U := UseAgain(U);
      Done := Done and (D.State in [asComplete, asIncomplete]) and not D.Reports(True, 1)[0].Outdated;
      if not Done then Fail(Ways[Turn] + ': it does not finish: ' + D.Status)
      else if not Judge(U, Said) then Fail(Format('%s: %s is not found: %s', [Ways[Turn], U.Id, Said]));
      Say('     finished: ' + D.Status);
    end;
    Check(N = Times, Format('%s: %d analyses were interrupted and went on by themselves', [Ways[Turn], N]));
  end;
  Command('File|Save All');
end;

{ Item 6 }

procedure Load;
var I: Integer; Path, Before: String; E: TEditor;
begin
  ReadMarks;
  for I := 0 to 5 do begin
    Analyze(Uses_[(I * 10 + 3) mod Length(Uses_)]); // two of each language
    if not Finish then Fail('an analysis does not end: ' + D.Status);
    ShowSource;
    Pause(200);
  end;
  for Path in Files do begin
    E := Activate(Path);
    Before := E.BufferText;
    ToNote(E);
    TypeText(E, 'abc'#10'def');
    Pause(100);
    UndoTo(E, Before);
  end;
  for I := 0 to 2 do Complete(Uses_[I * 20]);
  for Path in Files do
    if Pos('main', Path) = 0 then begin
      Activate(Path);
      Step := stClose;
      Command('File|Close');
      Pause(50);
    end;
  Pause(1000);
  for Path in Files do Activate(Path);
  for I := 1 to 3 do begin ShowGraph; Pause(150); ShowSource; Pause(150) end;
  if Sabotage = 'leak' then FillChar(GetMem(MiB div 2)^, MiB div 2, 1);
end;

function Signed(Bytes: Int64): String; begin Result := FormatFloat('+0.00;-0.00', Bytes / MiB) end;

procedure Memory(Rounds: Integer);
var I, Above: Integer; First, Now: TResources; Most: Int64;
begin
  Above := 0;
  Most := 0;
  First := Default(TResources);
  Check(Rest, 'the servers come to rest');
  Say('before: ' + Describe(Resources));
  for I := 1 to Rounds do begin
    Load;
    if not Rest then Fail(Format('round %d does not come to rest: %s', [I, D.Status]));
    CheckEmpty(Format('round %d', [I]));
    if D.Outlined <> Files.Count then Fail('not every file is outlined: ' + D.Status);
    Now := Resources;
    if I = 1 then First := Now;
    Most := Max(Most, Now.Bytes - First.Bytes);
    Inc(Above, Ord(Now.Bytes - First.Bytes > MemoryLimit));
    Say(Format('round %d: %s MiB, %s', [I, Signed(Now.Bytes - First.Bytes), Describe(Now)]));
  end;
  Check(Now.Bytes - First.Bytes <= MemoryLimit, Format('after %d rounds private memory is %s MiB from the level after the first, 5 allowed', [Rounds, Signed(Now.Bytes - First.Bytes)]));
  Check(Above = 0, Format('in between it was at most %s MiB from it, and %d rounds were over 5', [Signed(Most), Above]));
end;

{ Item 12 }

var Originals: TStringList;

function RandomFile(Open_: Boolean): String;
var I: Integer;
begin
  for I := 1 to 50 do begin
    Result := Files[Random(Files.Count)];
    if (FindEditor(Result) <> nil) = Open_ then Exit;
  end;
  Result := '';
end;

function RandomUse: TMark;
begin
  ReadMarks;
  repeat Result := Uses_[Random(Length(Uses_))] until FindEditor(Result.Path) <> nil;
end;

procedure WorkType;
var E: TEditor; Before, What: String; Way: Integer;
begin
  E := Activate(RandomFile(True));
  Before := E.BufferText;
  Way := Random(4);
  What := '';
  case Way of
    0: begin ToNote(E); TypeText(E, ' word'); What := 'a comment' end;
    1: begin E.Text.LogicalCaretXY := Point(1, 1); TypeText(E, #10); What := 'a line on top' end;
    2: begin
      E.Text.LogicalCaretXY := Point(1, E.Text.Lines.Count + 1);
      if E.IsPython then TypeText(E, 'extra = 1'#10) else TypeText(E, 'extern int extra;'#10);
      What := 'a declaration';
    end;
    3: begin
      E.Text.LogicalCaretXY := Point(1, 3 + Random(Max(1, E.Text.Lines.Count - 4)));
      TypeText(E, 'if (');
      What := 'something unfinished';
    end;
  end;
  if E.BufferText = Before then Fail('typing has no effect in ' + E.FileName);
  CheckOutdated('typing');
  Pause(Random(1500));
  if (Way = 3) or (Random(2) = 0) then begin
    UndoTo(E, Before);
    CheckOutdated('undo');
    What := What + ', undone';
  end else if Random(2) = 0 then begin
    Step := stSave;
    Command('File|Save');
    if E.Text.Modified then Fail('not saved: ' + E.FileName);
    What := What + ', saved';
  end;
  Say('type ' + What + ' in ' + ExtractFileName(E.FileName));
end;

function TextOnTop(const Path: String): String;
var I: Integer; Mark: String;
begin
  if ExtractFileExt(Path) = '.py' then Mark := '#' else Mark := '//';
  Result := Originals.Values[Path];
  for I := 1 to Random(5) do Result := Mark + ' from outside'#10 + Result;
end;

procedure WorkOutside;
var Path, S: String; E: TEditor; T: QWord;
begin
  repeat Path := Files[Random(Files.Count)] until (Pos('main', Path) = 0) or (Random(3) = 0);
  S := TextOnTop(Path);
  if S = ReadFile_(Path) then Exit;
  ShowSource; // while the graph is hidden nothing new is asked
  Step := stOutside;
  WriteFile_(Path, S);
  E := FindEditor(Path);
  T := GetTickCount64 + 8000;
  if E <> nil then begin
    while (E.BufferText <> S) and (GetTickCount64 < T) do Spin;
    if E.BufferText <> S then Fail('not reloaded: ' + Path);
  end else Pause(4000);
  CheckOutdated('a change of ' + ExtractFileName(Path) + ' outside');
  Say(Format('outside: %s, %s', [ExtractFileName(Path), IfThen(E = nil, 'which is closed', 'which is open')]));
end;

procedure WorkAnalyze;
var U: TMark; Said: String; Before: QWord;
begin
  U := RandomUse;
  Analyze(U);
  if Random(3) = 0 then begin
    Pause(Random(400));
    Say('analyze ' + U.Id + ', not waited for: ' + D.Status);
    Exit;
  end;
  Before := GetTickCount64;
  if not Finish then Fail('the analysis does not end: ' + D.Status);
  U := UseAgain(U);
  if Judge(U, Said) then Said := 'right'
  else begin
    Fail(U.Id + ' at ' + Where(U.Path, U.Line) + ', which is ' + Where(DefOf(U).Path, DefOf(U).Line) + ': ' + Said);
    Explain(U);
  end;
  Say(Format('analyze %s: %s after %d ms, %s', [U.Id, Said, GetTickCount64 - Before, D.Status]));
end;

var Sure, Reopened: Integer; // validated uses seen, how often main.c was opened again for them
// The function around a use in C, whose uses of the same file can be validated.
procedure WorkValidate;
var Id: String;

  procedure Ask;
  var U: TMark; S, Why: String; L: TStringList; K: Integer;
  begin
    ReadMarks;
    for U in Uses_ do if U.Id = Id then Break;
    L := LinesOf(U.Path);
    try
      K := U.Line - 1;
      while Pos(' use_', L[K]) = 0 do Dec(K);
      U.Line := K + 1;
      U.Column := Pos(' use_', L[K]) + 1;
      U.Name := WordAt(L[K], U.Column);
    finally L.Free end;
    Analyze(U);
    if not Finish then Fail('the analysis does not end: ' + D.Status);
    CheckReports('analysis of ' + U.Name);
    Inc(Sure, D.Validated);
    Why := '';
    if D.Validated = 0 then
      for S in D.Gaps do if Pos('check of a use', S) = 1 then Why := ', ' + S;
    Say(Format('analyze %s: %d validated%s', [U.Name, D.Validated, Why]));
  end;

const Here: array[0..3] of String = ('c plus_one', 'c pick', 'c factorial', 'c make_pair');
var Path: String;
begin
  Path := Root + 'c\main.c';
  Id := Here[Random(4)];
  Activate(Path);
  Ask;
  if D.Validated > 0 then Exit;
  // As the product says: save all and open the file again.
  ShowSource;
  Step := stSave;
  Command('File|Save All');
  Activate(Path);
  Step := stClose;
  Command('File|Close');
  Activate(Path);
  WaitFor(ServersReady, 30000);
  Ask;
  Inc(Reopened);
  if D.Validated = 0 then begin Fail('nothing is validated although all is saved and main.c was opened again'); ExplainGaps end;
end;

procedure WorkCancel;
begin
  Analyze(RandomUse);
  Pause(Random(150));
  Step := stCancel;
  if not Press('Cancel') then begin Say('cancel: it was done already'); Exit end;
  if D.State <> asCancelled then Fail('Cancel leaves ' + D.Status);
  Pause(Random(1500));
  if D.State <> asCancelled then Fail('a cancelled analysis goes on: ' + D.Status);
  if Random(3) = 0 then begin Say('cancel: ' + D.Status); Exit end;
  Step := stResume;
  if not Press('Resume') then Fail('Resume is off: ' + D.Status);
  if not Finish then Fail('it does not end after Resume: ' + D.Status);
  if D.State = asCancelled then Fail('Resume does nothing: ' + D.Status);
  Say('cancel and resume: ' + D.Status);
end;

function CellOf(List: TListView; Row, Column: Integer): String; // as Windows shows it
var Item: TLVItemA; S: array[0..511] of Char;
begin
  Item := Default(TLVItemA);
  S[0] := #0;
  Item.iSubItem := Column;
  Item.pszText := S;
  Item.cchTextMax := SizeOf(S);
  SendMessageA(List.Handle, LVM_GETITEMTEXTA, Row, LPARAM(@Item));
  Result := S;
end;

procedure WorkGoTo;
var List: TListView; Row: Integer; Wanted, From, Way: String;
begin
  ShowGraph;
  Pause(300); // the list is filled five times in a second
  Step := stGoTo;
  List := Pane.List;
  if List.Items.Count = 0 then Exit;
  Row := Random(List.Items.Count);
  List.ItemIndex := Row;
  Spin;
  if (List.ItemIndex <> Row) or (Row >= List.Items.Count) then Exit; // the list was filled again
  if CellOf(List, Row, 0) = 'Not fully known' then Exit;
  Wanted := LastName(CellOf(List, Row, 2));
  From := CellOf(List, Row, 3);
  if Pos('before the last change', CellOf(List, Row, 4)) > 0 then Exit;
  Way := IfThen(Random(2) = 0, 'Go to target', 'Go to place');
  if not Press(Way) then Exit;
  Pause(200);
  if MainForm.ShowingGraph or (MainForm.Editor = nil) then begin Fail(Way + ' shows no source for ' + Wanted); Exit end;
  with MainForm.Editor do begin
    if (Way = 'Go to place') and not SameText(Where(FileName, Text.LogicalCaretXY.Y), From) then
      Fail(Format('Go to place shows %s and not %s', [Where(FileName, Text.LogicalCaretXY.Y), From]));
    if (PlaceOf(Wanted, Text.LineText) = 0) and (PlaceOf('surface', Text.LineText) = 0) then
      Fail(Format('%s shows "%s" in %s, which has no %s', [Way, Text.LineText, Where(FileName, Text.LogicalCaretXY.Y), Wanted]));
    Say(Format('%s %s: %s', [LowerCase(Way), Wanted, Where(FileName, Text.LogicalCaretXY.Y)]));
    // Such as builtins.pyi. It has a server of its own for as long as it is open.
    if Files.IndexOf(FileName) < 0 then begin
      Pause(Random(3000));
      Step := stClose;
      Command('File|Close');
    end;
  end;
end;

procedure WorkViews;
var I: Integer;
begin
  for I := 1 to 1 + Random(6) do begin
    if MainForm.ShowingGraph then ShowSource else ShowGraph;
    Pause(Random(400));
  end;
  Say('views');
end;

procedure WorkFiles;
var Path: String; E: TEditor;
begin
  Path := RandomFile(Random(2) = 0);
  if Path = '' then Exit;
  if FindEditor(Path) = nil then begin Activate(Path); Say('open ' + ExtractFileName(Path)); Exit end;
  E := Activate(Path);
  if E.Text.Modified then begin Step := stSave; Command('File|Save') end;
  Step := stClose;
  Command('File|Close');
  if FindEditor(Path) <> nil then Fail('not closed: ' + Path);
  Say('close ' + ExtractFileName(Path));
  if Pos('main', Path) > 0 then Activate(Path); // so that each server has a file
end;

var Late: Integer;
procedure WorkCommand;
var U: TMark; Shown: String;
begin
  U := RandomUse;
  if Random(2) = 0 then begin Complete(U); Say('completion at ' + U.Id); Exit end;
  if not WaitFor(ServersReady, 30000) then Fail('the servers are not ready');
  if Jump(U) then begin Say('jump to ' + U.Id); Exit end;
  Shown := Where(MainForm.Editor.FileName, MainForm.Editor.Text.LogicalCaretXY.Y);
  // The project index is off, so clangd knows a definition only from an open file. Otherwise
  // the declaration is all there is to show.
  if (FindEditor(DefOf(U).Path) = nil) and (Pos('@decl ' + Copy(U.Id, Pos(' ', U.Id) + 1, 99) + ' ', MainForm.Editor.Text.LineText + ' ') > 0) then begin
    Inc(Declared);
    Say(Format('DECLARATION of %s at %s, the file of its definition is closed', [U.Id, Shown]));
    Exit;
  end;
  // Right after a restart or an edit clangd may not have read all files. A user asks again.
  Pause(3000);
  if Jump(U) then begin
    Inc(Late);
    Say(Format('LATE jump to %s: the first showed %s', [U.Id, Shown]));
  end
  else Fail(Format('go to implementation of %s shows %s and not %s', [U.Id, Where(MainForm.Editor.FileName, MainForm.Editor.Text.LogicalCaretXY.Y), Where(JumpPath, JumpLine)]));
end;

var LastKill: QWord; Kills: Integer;
procedure WorkKill;
var All: TArray<TProcessEntry32>; P: TProcessEntry32; H: THandle; T: QWord; Name: String; Count, Fresh: Integer; Old: DWORD;

  function Alive: Boolean;
  var Q, Was: TProcessEntry32;
  begin
    Count := 0;
    Fresh := 0;
    for Q in MyServers do
      if SameText(Q.szExeFile, Name) then begin
        Inc(Count);
        Inc(Fresh);
        for Was in All do if Was.th32ProcessID = Q.th32ProcessID then Dec(Fresh);
      end;
    Result := (Fresh > 0) and ServersReady;
  end;

begin
  if GetTickCount64 < LastKill + KillEveryMs then Exit;
  All := MyServers;
  if Length(All) = 0 then begin Fail('no server runs'); Exit end;
  P := All[Random(Length(All))];
  Name := P.szExeFile;
  Old := P.th32ProcessID;
  if Random(2) = 0 then Analyze(RandomUse);
  Step := stKill;
  H := OpenProcess(PROCESS_TERMINATE, False, Old);
  TerminateProcess(H, 1);
  CloseHandle(H);
  LastKill := GetTickCount64;
  Inc(Kills);
  if Sabotage = 'restart' then MainForm.Language.Configure(False, False, False, '');
  T := GetTickCount64 + 30000;
  while not Alive and (GetTickCount64 < T) do Spin;
  if not Alive then Fail(Name + ' does not start again: ' + MainForm.LanguageStatus.Caption)
  else Say(Format('killed %s, a new one is ready after %d ms', [Name, GetTickCount64 - LastKill]));
  if Count > 1 then Fail(Format('%d processes of %s', [Count, Name]));
  TellServers;
end;

procedure Settle(const Title: String; out Now: TResources);
var U: TMark; Said, S: String; P: TProcessEntry32; Clangd, Node: Integer;
begin
  if not Rest then Fail('no rest: ' + D.Status);
  CheckEmpty(Title);
  if D.Outlined < MainForm.EditorPageControlLeft.PageCount then begin
    Fail(Format('%d of %d files are outlined', [D.Outlined, MainForm.EditorPageControlLeft.PageCount]));
    for S in D.Gaps do Say('     ' + S);
  end;
  CheckReports(Title);
  Say('     ' + Hint);
  U := RandomUse;
  Analyze(U);
  if not Finish then Fail('the analysis does not end: ' + D.Status);
  if not Judge(U, Said) then begin
    Fail(U.Id + ' at ' + Where(U.Path, U.Line) + ', which is ' + Where(DefOf(U).Path, DefOf(U).Line) + ': ' + Said);
    Explain(U);
  end;
  CheckReports(Title);
  Clangd := 0; Node := 0;
  for P in MyServers do if SameText(P.szExeFile, 'node.exe') then Inc(Node) else Inc(Clangd);
  if (Clangd <> 1) or (Node <> 1) then Fail(Format('%d clangd and %d node', [Clangd, Node]));
  Now := Resources;
  Say(Title + ': ' + Describe(Now));
end;

procedure Endure(Minutes: Integer);
type TWork = procedure;
const
  Works: array[0..10] of TWork = (WorkType, WorkOutside, WorkAnalyze, WorkCancel, WorkGoTo, WorkViews, WorkFiles, WorkCommand, WorkKill, WorkType, WorkValidate);
  Weights: array[0..10] of Integer = (3, 2, 4, 2, 4, 1, 2, 3, 1, 1, 2);
var I, N, Count: Integer; T, Next: QWord; First, Now: TResources; Path: String;
begin
  Originals := TStringList.Create;
  for Path in Files do Originals.Values[Path] := ReadFile_(Path);
  LastKill := GetTickCount64;
  First := Default(TResources);
  T := GetTickCount64 + QWord(Minutes) * 60000;
  Next := GetTickCount64 + 60000;
  Count := 0;
  repeat
    I := Random(25);
    N := 0;
    while I >= Weights[N] do begin Dec(I, Weights[N]); Inc(N) end;
    try
      if (Sabotage = 'raise') and (Count = 5) then raise Exception.Create('on purpose');
      Works[N]();
    except on E: Exception do begin Fail('exception in ' + StepName[Step] + ': ' + E.Message); DumpExceptionBackTrace(Output) end end;
    if (Sabotage = 'hang') and (Count = 5) then begin Step := stType; Sleep(1500) end;
    if Sabotage = 'handles' then for I := 1 to 20 do CreateSolidBrush(I);
    Inc(Count);
    Step := stRest;
    Pause(Random(600));
    if GetTickCount64 >= Next then begin
      Settle(Format('minute %d', [(GetTickCount64 - Began) div 60000]), Now);
      if First.Bytes = 0 then First := Now;
      Next := GetTickCount64 + 90000;
    end;
  until GetTickCount64 >= T;
  Settle('end', Now);
  Check(D.State in [asComplete, asIncomplete], 'the last analysis has ended: ' + D.Status);
  Check((Now.Gdi < First.Gdi + 100) and (Now.User < First.User + 100) and (Now.Handles < First.Handles + 200),
    Format('from the first rest to the last: handles %d to %d, GDI %d to %d, USER %d to %d, private %.2f to %.2f MiB',
    [First.Handles, Now.Handles, First.Gdi, Now.Gdi, First.User, Now.User, First.Bytes / MiB, Now.Bytes / MiB]));
  Check(Sure > 0, Format('%d validated uses were looked at, main.c was opened again for them %d times', [Sure, Reopened]));
  Say(Format('%d things done, %d servers killed, %d questions about changed files, %d places in unsaved files differed, %d jumps right only the second time, %d times only a declaration', [Count, Kills, Prompts, Unsaved, Late, Declared]));
  if Sabotage <> 'close' then Command('File|Save All');
end;

procedure FindFiles_;
var Kind, Path: String; R: TSearchRec;
begin
  Files := TStringList.Create;
  for Kind in Kinds.Split([',']) do begin
    if FindFirst(Root + Kind + '\*.*', faAnyFile, R) = 0 then
      repeat
        if (R.Attr and faDirectory = 0) and (IndexText(ExtractFileExt(R.Name), ['.c', '.cpp', '.h', '.py']) >= 0) then
          if StartsText('main', R.Name) then Files.Add(Root + Kind + '\' + R.Name) else Files.Insert(0, Root + Kind + '\' + R.Name);
      until FindNext(R) <> 0;
    SysUtils.FindClose(R);
  end;
  Need(Files.Count > 0, 'no files in ' + Root);
  for Path in Files do WriteFile_(Path, StringReplace(ReadFile_(Path), #13#10, #10, [rfReplaceAll])); // as Git left them
end;

var S: TStep; Longest: QWord; Slowest: String; Now: TFileTime;
begin
  Began := GetTickCount64;
  Beat := Began;
  DefaultFormatSettings.DecimalSeparator := '.';
  Mode := ParamStr(1);
  Root := IncludeTrailingPathDelimiter(ExpandFileName(ParamStr(4)));
  Kinds := ParamStr(5);
  if Kinds = 'all' then Kinds := 'c,cpp,py';
  RandSeed := StrToInt(ParamStr(7));
  Sabotage := SysUtils.GetEnvironmentVariable('LAPIS_PRACTICE_BREAK');
  Say(Format('%s %s %s, seed %s%s', [Mode, Kinds, ParamStr(6), ParamStr(7), IfThen(Sabotage <> '', ', BROKEN ON PURPOSE: ' + Sabotage)]));
  Application.Initialize;
  Handler := THandler.Create;
  Application.OnException := Handler.Raised;
  Application.CreateForm(TMainForm, MainForm);
  DiskPrompt := DiskAnswer;
  SavePrompt := SaveAnswer;
  MainForm.SetBounds(0, 0, 1200, 800);
  MainForm.Show;
  Watch := TWatch.Create(True);
  Watch.Window := MainForm.Handle;
  Watch.Priority := tpHighest;
  Watch.Start;
  try
    FindFiles_;
    if FileExists(Root + 'Practice.dev') and (Mode <> 'progress') then MainForm.OpenFile(Root + 'Practice.dev');
    OpenAll;
    case IndexText(Mode, ['progress', 'memory', 'endure']) of
      0: Progress(StrToInt(ParamStr(6)));
      1: Memory(StrToInt(ParamStr(6)));
      2: Endure(StrToInt(ParamStr(6)));
    else Fail('no such mode') end;
  except
    on E: Exception do begin
      Fail('stopped in ' + StepName[Step] + ': ' + E.Message);
      DumpExceptionBackTrace(Output);
    end;
  end;
  TellServers;
  Watch.Terminate;
  while not Watch.Finished do Spin;
  Longest := 0;
  Slowest := '';
  for S := Low(S) to High(S) do begin
    if (Watch.Longest[S] > Longest) then Longest := Watch.Longest[S];
    Slowest := Slowest + Format('%s %d, ', [StepName[S], Watch.Longest[S]]);
  end;
  Say('longest wait for the UI thread, ms: ' + Slowest + Format('%d over 50, %d over 200', [Watch.Over50, Watch.Over200]));
  Check(Longest < AnswerMs, Format('the UI thread always answers within %d ms, at most %d', [AnswerMs, Longest]));
  Say(Format('%d failed', [Failures]));
  Step := stExit;
  GetSystemTimeAsFileTime(Now);
  WriteLn('closing ', Int64(Now));
  Flush(Output);
  // As Lapis.lpr ends. What is after this is judged by test-practice.ps1.
  MainForm.Close;
  Application.ProcessMessages;
  if not Application.Terminated then begin WriteLn('FAIL the window does not close'); Inc(Failures) end;
  TSpiderWorker.WaitForShutdown;
  ExitCode := Ord(Failures > 0);
end.
