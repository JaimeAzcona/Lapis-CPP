// SPDX-License-Identifier: GPL-2.0-or-later
// What it costs the editor when other programs change files, with the real clangd
// and Pyright. Works on sessions, without the main form: typing is the time until
// the UI thread has taken a change of the text. Built twice by measure-files.ps1,
// against the unmodified M7 sources (-dCONTROL) and against this tree.
//   FileLoadBench --run <work folder> <cpp|py> <scenario> <condition> <round> <attempts> <seconds> <seed> <result.json>
//   FileLoadBench --report <folder> <rounds> <attempts>
//   FileLoadBench --selftest <folder>
// It starts itself with --write to change the files.
program FileLoadBench;

{$mode delphi}{$H+}{$codepage utf8}

uses Interfaces, Windows, JwaTlHelp32, SysUtils, StrUtils, Classes, Math, Generics.Collections, Forms, ExtCtrls, fpjson, jsonparser, FpcFiles,
  FileLoad, LspClient, LspDocuments, LspSession, LspManager, ClangdSupport, PyrightSupport{$IFNDEF CONTROL}, LspFileWatch, SpiderBroker{$ENDIF};

const
  Modules = 3500; // files of the project that switch rewrites, deletes and makes
  // From one operation to the next. The graph waits until the editor has been quiet for
  // 500 ms, so that less would leave it nothing to do.
  SlotMs = 900;

type
  // Between the writer and the measurement. The writer sets all but Stop.
  PShared = ^TShared;
  TShared = record
    Started, Ended: LongInt; // batches
    EndAt, PartAt: Int64; // the last write of the last batch, and of part
    PartLine, Wrong: LongInt; // where part has its function, and whether the open file has an error by it
    Stop, Done: LongInt;
    Files: LongInt;
  end;

  TSessionAccess = class(TLspSession);

var
  Frequency: Int64;
  Shared: PShared;

function Counter: Int64;
begin QueryPerformanceCounter(Result) end;

function Ms(Ticks: Int64): Double;
begin Result := Ticks * 1000.0 / Frequency end;

function OpenShared(const Name: String): PShared;
var Map: THandle;
begin
  Map := CreateFileMappingW(INVALID_HANDLE_VALUE, nil, PAGE_READWRITE, 0, SizeOf(TShared), PWideChar(UTF8Decode(Name)));
  if Map = 0 then RaiseLastOSError;
  Result := MapViewOfFile(Map, FILE_MAP_ALL_ACCESS, 0, 0, SizeOf(TShared));
  if Result = nil then RaiseLastOSError;
end;

{ The project }

function PartText(const Kind: String; Line: Integer; Wrong: Boolean): String;
begin
  Result := StringOfChar(#10, Line);
  if Kind = 'py' then begin
    Result := Result + 'def place() -> int:'#10'    return 1'#10;
    if Wrong then Result := Result + 'def size() -> int:'#10'    return 1'#10 else Result := Result + 'def size() -> str:'#10'    return "1"'#10;
  end else if Wrong then Result := Result + 'int place();'#10'int length();'#10
  else Result := Result + 'int place();'#10'int size();'#10;
end;

function ModuleText(const Kind: String; I, Value: Integer): String;
begin
  if Kind = 'py' then Result := Format('value_%d = %d'#10, [I, Value]) else Result := Format('#pragma once'#10'const int value_%d = %d;'#10, [I, Value]);
end;

function Ending(const Kind: String): String;
begin
  if Kind = 'py' then Result := '.py' else Result := '.h';
end;

function ModulePath(const Folder, Kind: String; I: Integer): String;
begin
  Result := Format('%s\mod\f%.4d%s', [Folder, I, Ending(Kind)]);
end;

{ The writer }

procedure WriteFiles;
var
  Folder, Kind: String;
  Scenario: TFileScenario;
  Log: TextFile;
  Part, Turn, I, Made: Integer;
  Next: Int64;

  procedure Put(const Path, Text: String);
  var T: QWord;
  begin
    T := GetTickCount64 + 5000;
    repeat
      try
        TFile.WriteAllText(Path, Text);
        Break;
      except
        on EStreamError do // a server is reading it
          if GetTickCount64 > T then raise else Sleep(2);
      end;
    until False;
    Inc(Shared^.Files);
  end;

  // In one step, so that no server reads half of it.
  procedure PutPart;
  var Path: String; I: Integer;
  begin
    Inc(Part);
    Path := Folder + '\part' + Ending(Kind);
    Put(Path + '.new', PartText(Kind, 1 + Random(40), Odd(Part)));
    // The place is what the text begins with. Read back, so that both agree.
    Shared^.PartAt := High(Int64);
    I := 0;
    while not MoveFileExW(PWideChar(UTF8Decode(Path + '.new')), PWideChar(UTF8Decode(Path)), MOVEFILE_REPLACE_EXISTING) do begin
      Inc(I);
      if I > 1000 then RaiseLastOSError;
      Sleep(2); // a server is reading it
    end;
    Shared^.PartLine := Length(TFile.ReadAllText(Path)) - Length(TrimLeft(TFile.ReadAllText(Path)));
    Shared^.Wrong := Ord(Odd(Part));
    Shared^.PartAt := Counter;
  end;

  procedure Pause(Until_: Int64);
  begin
    while (Counter < Until_) and (Shared^.Stop = 0) do Sleep(Min(20, Max(1, Trunc(Ms(Until_ - Counter)))));
  end;

  procedure Batch;
  var I, At: Integer; Began: Int64;
  begin
    Inc(Shared^.Started);
    WriteLn(Log, Counter, ' begin ', Shared^.Started);
    Began := Counter;
    case Scenario of
      fsSave: PutPart;
      fsBurst: begin
        At := Random(49);
        for I := 0 to 48 do begin
          if I = At then PutPart;
          Put(ModulePath(Folder, Kind, 1 + Random(Modules - 500)), ModuleText(Kind, I, Random(MaxInt)));
          while Ms(Counter - Began) < 200 * (I + 1) / 49 do Sleep(1);
        end;
      end;
      fsSwitch: begin
        // The last 500 files of one branch are not in the other one.
        Inc(Turn);
        for I := 1 to 3000 do begin
          Put(ModulePath(Folder, Kind, I), ModuleText(Kind, I, Turn));
          if I = 1500 then PutPart;
        end;
        for I := 1 to 500 do begin
          SysUtils.DeleteFile(ModulePath(Folder, Kind, 3000 + I + 500 * Ord(not Odd(Turn))));
          Put(ModulePath(Folder, Kind, 3000 + I + 500 * Ord(Odd(Turn))), ModuleText(Kind, I, Turn));
        end;
      end;
    end;
    Shared^.EndAt := Counter;
    InterlockedIncrement(Shared^.Ended);
    WriteLn(Log, Shared^.EndAt, ' end ', Shared^.Ended, ' files ', Shared^.Files, ' line ', Shared^.PartLine, ' wrong ', Shared^.Wrong);
    Flush(Log);
  end;

begin
  Shared := OpenShared(ParamStr(2));
  Folder := ParamStr(3);
  Kind := ParamStr(4);
  Scenario := TFileScenario(IndexStr(ParamStr(5), ScenarioNames));
  RandSeed := StrToInt(ParamStr(6));
  AssignFile(Log, ParamStr(7));
  Rewrite(Log);
  Part := 0;
  Turn := 0;
  Made := 0;
  ForceDirectories(Folder + '\build');
  Next := Counter + Frequency;
  WriteLn(Log, Counter, ' start ', ParamStr(5), ' seed ', ParamStr(6));
  Pause(Next);
  while Shared^.Stop = 0 do begin
    if BatchScenario(Scenario) then begin
      Batch;
      Next := Shared^.EndAt + BatchMs[Scenario] * Frequency div 1000;
    end else begin
      case Scenario of
        fsBuild: begin // 200 files in a second
          I := Made mod 600;
          Put(Folder + '\build\unit' + IntToStr(I div 3) + Trim(Copy('.o  .d      ', 4 * (I mod 3) + 1, 4)), StringOfChar('x', 200 + Random(4000)));
          if I mod 30 = 29 then SysUtils.DeleteFile(Folder + '\build\unit' + IntToStr(I div 3));
          Next := Next + Frequency div 200;
        end;
        fsSteady: begin
          Put(Folder + '\gen' + Ending(Kind), ModuleText(Kind, 0, Made));
          Next := Next + Frequency div 10;
        end;
      else Next := Counter + Frequency div 10;
      end;
      if Scenario <> fsQuiet then begin
        Inc(Made);
        Shared^.Started := 1;
        Shared^.Ended := 1;
        Shared^.EndAt := Counter;
      end;
    end;
    Pause(Next);
  end;
  WriteLn(Log, Counter, ' stop files ', Shared^.Files);
  CloseFile(Log);
  Shared^.Done := 1;
end;

{ The measurement }

type
  TBench = class
    Folder, Kind, MainFile, Text: String;
    Scenario: TFileScenario;
    Condition: TFileCondition;
    Attempts, Keys, Failures: Integer;
    Manager: TLspManager;
    Session: TLspSession;
    Timer, DiskTimer: TTimer;
    Samples: array[TFileOp] of TList<Double>;
    Told, Right, Served, Ticks, Stalls: TList<Double>;
    Seen, Answered: Boolean; // the last batch is shown; the last request has its answer
    Batch: Integer; // the last one looked at
    ToldAt, LastTold: Int64;
    {$IFNDEF CONTROL}Broker: TGraphBroker; Asking: Boolean;{$ENDIF}
    GraphOld, GraphRight: Integer;
    constructor Create;
    procedure Setup(S: TLspSession);
    function Read(const FileName: String; out Value: String): Boolean;
    procedure DiskTick(Sender: TObject);
    procedure WasTold;
    procedure Tell;
    procedure Look;
    procedure Pump;
    procedure Wait(Until_: Int64);
    function Shows(const Part: String): Boolean;
    function PartShown: Boolean;
    procedure Edit(const Tail: String);
    procedure Completed(const Items: TLspCompletionItems; Incomplete: Boolean);
    procedure Hovered(const Value: String);
    procedure Located(const FileName: String; Line, Char: Integer);
    procedure Operate(Op: TFileOp; Keep: Boolean);
    {$IFNDEF CONTROL}
    procedure GraphTick(Sender: TObject);
    procedure Got(Ticket: Int64; Outcome: TGraphOutcome; Reply: TGraphReply);
    {$ENDIF}
    procedure Run(Seconds: Integer; Seed: Integer; const Output: String; Round: Integer);
  end;

  TToldPyright = class(TPyright)
  {$IFNDEF CONTROL}
  protected
    procedure TellChanges(const Changes: TLspFileChanges; var News: TLspNews; const Facts: IInterface); override;
  {$ENDIF}
  end;

  TToldClangd = class(TClangd)
  {$IFNDEF CONTROL}
  protected
    procedure TellChanges(const Changes: TLspFileChanges; var News: TLspNews; const Facts: IInterface); override;
  {$ENDIF}
  end;

var Bench: TBench;

{$IFNDEF CONTROL}
procedure TToldPyright.TellChanges(const Changes: TLspFileChanges; var News: TLspNews; const Facts: IInterface);
begin
  Bench.WasTold;
  inherited;
end;

procedure TToldClangd.TellChanges(const Changes: TLspFileChanges; var News: TLspNews; const Facts: IInterface);
begin
  Bench.WasTold;
  inherited;
end;

function AllowAll(Session: TLspSession; const Method: String): Boolean;
begin Result := True end;
{$ENDIF}

constructor TBench.Create;
var Op: TFileOp;
begin
  for Op := Low(Op) to High(Op) do Samples[Op] := TList<Double>.Create;
  Told := TList<Double>.Create;
  Right := TList<Double>.Create;
  Served := TList<Double>.Create;
  Ticks := TList<Double>.Create;
  Stalls := TList<Double>.Create;
end;

procedure TBench.Setup(S: TLspSession);
begin
  S.ReadBuffer := Read;
  if S is TPyright then begin
    S.ServerPath := GetEnvironmentVariable('LAPIS_ISO_NODE');
    TPyright(S).ScriptPath := GetEnvironmentVariable('LAPIS_ISO_PYRIGHT');
  end else S.ServerPath := GetEnvironmentVariable('LAPIS_ISO_CLANGD');
end;

function TBench.Read(const FileName: String; out Value: String): Boolean;
begin
  Result := SameText(FileName, MainFile);
  Value := Text;
end;

// One message to the server. With batches, for the one that began last.
procedure TBench.WasTold;
begin
  LastTold := Counter;
  if BatchScenario(Scenario) then begin
    while Told.Count < Shared^.Started do Told.Add(0);
    if Told.Count = 0 then Told.Add(0);
  end else if Told.Count = 0 then Told.Add(0);
  Told[Told.Count - 1] := Told[Told.Count - 1] + 1;
end;

// As TMainForm does once in a second.
procedure TBench.DiskTick(Sender: TObject);
begin
  {$IFNDEF CONTROL}
  if Manager.TakeFileChanges then LspFilesChanged;
  {$ENDIF}
end;

// M7 told by the harness: the smallest message that is right.
procedure TBench.Tell;
var List: TJSONArray; I: Integer;
  procedure Add(const Path: String; What: Integer);
  begin
    List.Add(TJSONObject.Create(['uri', PathToUri(Path), 'type', What]));
  end;
begin
  if Kind = 'cpp' then Session.DocumentSaved(MainFile)
  else begin
    List := TJSONArray.Create;
    case Scenario of
      fsSave: Add(Folder + '\part.py', 2);
      fsBurst: begin
        Add(Folder + '\part.py', 2);
        for I := 1 to 49 do Add(ModulePath(Folder, Kind, I), 2);
      end;
      fsSwitch: begin
        Add(Folder, 1);
        Add(MainFile, 1);
      end;
    else Add(Folder + '\gen.py', 2);
    end;
    TSessionAccess(Session).Client.Notify('workspace/didChangeWatchedFiles', TJSONObject.Create(['changes', List]));
  end;
  WasTold;
end;

function TBench.Shows(const Part: String): Boolean;
var D: TLspDiagnostic;
begin
  for D in Session.Diagnostics(MainFile) do if Pos(Part, D.Message) > 0 then Exit(True);
  Result := False;
end;

function TBench.PartShown: Boolean;
begin
  if Kind = 'py' then Result := Shows('is not assignable to') else Result := Shows('''size''');
end;

// What has become of the last batch.
procedure TBench.Look;
var Now: Int64;
begin
  Now := Counter;
  if not BatchScenario(Scenario) then begin
    if (Condition = fcM7Told) and (Scenario = fsSteady) and (Shared^.EndAt > LastTold) and (Ms(Now - LastTold) >= 3000) then Tell;
    Exit;
  end;
  if Shared^.Ended > Batch then begin
    Batch := Shared^.Ended;
    Seen := False;
    ToldAt := 0;
  end;
  if Batch = 0 then Exit;
  if (Condition = fcM7Told) and (ToldAt = 0) and (Ms(Now - Shared^.EndAt) >= 500) then begin
    Tell;
    ToldAt := LastTold;
  end;
  if not Seen and (Shared^.Started = Batch) and (PartShown = (Shared^.Wrong <> 0)) then begin
    Seen := True;
    Right.Add(Ms(Now - Shared^.EndAt));
    if ToldAt <> 0 then Served.Add(Ms(Now - ToldAt)) else Served.Add(0);
  end;
end;

procedure TBench.Pump;
var T: Int64; Took: Double;
begin
  T := Counter;
  Application.ProcessMessages;
  CheckSynchronize(0);
  Took := Ms(Counter - T);
  if Took > 5 then Stalls.Add(Took);
  Look;
end;

procedure TBench.Wait(Until_: Int64);
begin
  repeat
    Pump;
    if Ms(Until_ - Counter) > 3 then MsgWaitForMultipleObjects(0, THandle(nil^), False, 1, QS_ALLINPUT);
  until Counter >= Until_;
end;

procedure TBench.Edit(const Tail: String);
begin
  Inc(Keys);
  Text := Copy(Text, 1, Pos(' key ', Text) + 4) + IntToStr(Keys) + #10 + Tail;
  Session.DocumentChanged(MainFile);
end;

procedure TBench.Completed(const Items: TLspCompletionItems; Incomplete: Boolean);
begin Answered := Length(Items) > 0 end;

procedure TBench.Hovered(const Value: String);
begin Answered := Value <> '' end;

procedure TBench.Located(const FileName: String; Line, Char: Integer);
begin Answered := FileName <> '' end;

procedure TBench.Operate(Op: TFileOp; Keep: Boolean);
var Due, T, Last: Int64; Line, Column: Integer; Took: Double;

  function Send: Boolean;
  begin
    case Op of
      foCompletion: Result := Session.Complete(MainFile, Line, Column, Completed);
      foHover: Result := Session.Hover(MainFile, Line, Column + 1, Hovered);
    else Result := Session.FindDefinition(MainFile, Line, Column + 1, False, Located);
    end;
  end;

  function Sees(Wanted: Boolean): Boolean;
  begin
    Last := Counter + 15 * Frequency;
    repeat
      Pump;
      if Shows('wrong_name') = Wanted then Exit(True);
      MsgWaitForMultipleObjects(0, THandle(nil^), False, 1, QS_ALLINPUT);
    until Counter > Last;
    Result := False;
  end;

begin
  Due := Counter;
  case Op of
    foTyping: begin
      Due := Due + 5 * Frequency div 1000;
      Wait(Due);
      Edit('');
      Took := Ms(Counter - Due);
    end;
    foDiagnostics: begin
      if Kind = 'py' then Edit('bad = wrong_name'#10) else Edit('int bad = wrong_name;'#10);
      if not Sees(True) then Took := NaN else Took := Ms(Counter - Due);
      Edit('');
      if not Sees(False) then Took := NaN;
    end;
  else
    Column := Pos('value.alpha_one', Text) + Length('value.');
    Line := 1 + Length(Copy(Text, 1, Column - 1)) - Length(StringReplace(Copy(Text, 1, Column - 1), #10, '', [rfReplaceAll]));
    Column := Column - LastDelimiter(#10, Copy(Text, 1, Column - 1));
    Answered := False;
    Last := Due + 15 * Frequency;
    // A request that the session cannot send now is what the user would repeat.
    while not Send and (Counter < Last) do Wait(Counter + Frequency div 1000);
    T := Counter;
    while not Answered and (Counter < Last) do begin
      Pump;
      if Answered then Break;
      MsgWaitForMultipleObjects(0, THandle(nil^), False, 1, QS_ALLINPUT);
      // Dropped, because the text or the server changed.
      if Ms(Counter - T) > 3000 then begin
        Send;
        T := Counter;
      end;
    end;
    if Answered then Took := Ms(Counter - Due) else Took := NaN;
  end;
  if not Keep then Exit;
  if IsNan(Took) then Inc(Failures) else Samples[Op].Add(Took);
end;

{$IFNDEF CONTROL}
procedure TBench.GraphTick(Sender: TObject);
var T: Int64; I: TGraphIntent; At: Integer; Before: String;
begin
  if not Asking and (Session.State = csReady) then begin
    At := Pos('+ place()', Text) + 2;
    Before := Copy(Text, 1, At - 1);
    I := Default(TGraphIntent);
    I.Method := 'textDocument/definition';
    I.Path := MainFile;
    I.Params := Format('{"textDocument":{"uri":"%s"},"position":{"line":%d,"character":%d}}', [PathToUri(MainFile),
      Length(Before) - Length(StringReplace(Before, #10, '', [rfReplaceAll])), Length(Before) - LastDelimiter(#10, Before) + 1]);
    I.Receiver := Got;
    Asking := True;
    Broker.BeginBatch(1);
    Broker.Submit(I);
  end;
  T := Counter;
  Broker.Tick;
  Ticks.Add(Ms(Counter - T));
end;

procedure TBench.Got(Ticket: Int64; Outcome: TGraphOutcome; Reply: TGraphReply);
var S: String; At, Stop, Line: Integer;
begin
  Asking := False;
  if (Outcome <> goAnswered) or (Reply = nil) then Exit;
  for S in Reply.Items do begin
    At := Pos('"line":', S);
    if (Pos('part', S) = 0) or (At = 0) then Continue;
    // Servers order the members differently, but the name stands in one line.
    Stop := At + 7;
    while (Stop <= Length(S)) and (S[Stop] in ['0'..'9']) do Inc(Stop);
    Line := StrToInt(Copy(S, At + 7, Stop - At - 7));
    if Line = Shared^.PartLine then Inc(GraphRight)
    // Windows may take a moment to report the write.
    else if (Shared^.PartAt < Counter) and (Ms(Counter - Shared^.PartAt) > 100) then Inc(GraphOld);
    Break;
  end;
end;
{$ENDIF}

function ThreadCount: Integer;
var Snap: THandle; E: TThreadEntry32;
begin
  Result := 0;
  Snap := CreateToolhelp32Snapshot(TH32CS_SNAPTHREAD, 0);
  E.dwSize := SizeOf(E);
  if Thread32First(Snap, E) then
    repeat
      if E.th32OwnerProcessID = GetCurrentProcessId then Inc(Result);
    until not Thread32Next(Snap, E);
  CloseHandle(Snap);
end;

function GetProcessHandleCount(Process: THandle; out Count: DWORD): BOOL; stdcall; external 'kernel32.dll';

function HandleCount: Integer;
var N: DWORD;
begin
  GetProcessHandleCount(GetCurrentProcess, N);
  Result := N;
end;

function List(Values: TList<Double>): TJSONArray;
var V: Double;
begin
  Result := TJSONArray.Create;
  for V in Values do Result.Add(RoundTo(V, -3));
end;

procedure TBench.Run(Seconds, Seed: Integer; const Output: String; Round: Integer);
var
  R: TJSONObject;
  Writer: TProcessInformation;
  Start: TStartupInfoW;
  Command: UnicodeString;
  Name, Error: String;
  I, Slot: Integer;
  Op: TFileOp;
  Began, Base, Limit: Int64;
  Enough, After: Boolean;
  During: Integer;
  Writing: Double;
  L: TStringList;
begin
  R := TJSONObject.Create(['kind', Kind, 'scenario', ScenarioNames[Scenario], 'condition', ConditionNames[Condition], 'round', Round,
    'attempts', Attempts, 'seed', Seed]);
  Error := '';
  After := False;
  During := 0;
  Writing := 0;
  FillChar(Writer, SizeOf(Writer), 0);
  L := TStringList.Create;
  try
    try
      {$IFNDEF CONTROL}LspWatchOff := Condition = fcOff;{$ENDIF}
      if ({$IFDEF CONTROL}Condition in [fcOff, fcCandidate]{$ELSE}Condition in [fcM7, fcM7Told]{$ENDIF}) then
        raise Exception.Create('this condition needs the other program');
      ForceDirectories(Folder + '\mod');
      for I := 1 to Modules do TFile.WriteAllText(ModulePath(Folder, Kind, I), ModuleText(Kind, I, 0));
      TFile.WriteAllText(Folder + '\part' + Ending(Kind), PartText(Kind, 1, False));
      TFile.WriteAllText(Folder + '\gen' + Ending(Kind), ModuleText(Kind, 0, 0));
      if Kind = 'py' then begin
        MainFile := Folder + '\main.py';
        Text := 'from part import size, place'#10'import gen'#10#10'class Local:'#10'    alpha_one = 1'#10'    alpha_two = 2'#10#10 +
          'def user(value: Local):'#10'    return value.alpha_one'#10#10'text: str = size()'#10'both = gen.value_0 + place()'#10'# key 0'#10;
      end else begin
        MainFile := Folder + '\main.cpp';
        Text := '#include "part.h"'#10'#include "gen.h"'#10'struct Local { int alpha_one; int alpha_two; };'#10 +
          'int user(Local value) { return value.alpha_one; }'#10'int two() { return size() + value_0 + place(); }'#10'// key 0'#10;
      end;
      TFile.WriteAllText(MainFile, Text);
      Name := 'LapisFileLoad' + IntToStr(GetCurrentProcessId);
      Shared := OpenShared(Name);
      Shared^.PartLine := 1;
      Manager := TLspManager.Create(Setup);
      if Kind = 'py' then Session := Manager.Bind(MainFile, Folder, TToldPyright) else Session := Manager.Bind(MainFile, Folder, TToldClangd);
      DiskTimer := TTimer.Create(nil);
      DiskTimer.Interval := 1000;
      DiskTimer.OnTimer := DiskTick;
      {$IFNDEF CONTROL}
      Broker := TGraphBroker.Create(Manager, AllowAll, False);
      Timer := TTimer.Create(nil);
      Timer.Interval := 15;
      Timer.OnTimer := GraphTick;
      {$ENDIF}
      Limit := Counter + 30 * Frequency;
      while (Session.State <> csReady) and (Counter < Limit) do Wait(Counter + Frequency div 100);
      if Session.State <> csReady then raise Exception.Create('the server did not start');
      Wait(Counter + 3 * Frequency);
      for Op := Low(Op) to High(Op) do Operate(Op, False);
      Wait(Counter + 2 * Frequency);
      Told.Clear;
      Ticks.Clear;
      Stalls.Clear;
      GraphRight := 0;
      GraphOld := 0;
      R.Add('threadsBefore', ThreadCount);
      R.Add('handlesBefore', HandleCount);

      FillChar(Start, SizeOf(Start), 0);
      Start.cb := SizeOf(Start);
      Command := UTF8Decode(Format('"%s" --write %s "%s" %s %s %d "%s"', [ParamStr(0), Name, Folder, Kind, ScenarioNames[Scenario], Seed,
        ChangeFileExt(Output, '.writer.log')]));
      if not CreateProcessW(nil, PWideChar(Command), nil, nil, False, CREATE_NO_WINDOW, nil, nil, @Start, @Writer) then RaiseLastOSError;
      Began := Counter;
      Limit := Began + Int64(Seconds) * Frequency;
      Base := Began;
      Slot := 0;
      I := 0;
      repeat
        // At fixed times after a batch, or after the beginning.
        if BatchScenario(Scenario) and (Shared^.Ended > 0) and (Shared^.EndAt <> Base) then begin
          Base := Shared^.EndAt;
          Slot := 0;
        end;
        while Base + (100 + Int64(Slot) * SlotMs) * Frequency div 1000 < Counter do Inc(Slot);
        Wait(Base + (100 + Int64(Slot) * SlotMs) * Frequency div 1000);
        // Every operation gets every place after a batch in turn.
        Operate(TFileOp((I + Batch) mod (Ord(High(TFileOp)) + 1)), True);
        Inc(I);
        Enough := True;
        for Op := Low(Op) to High(Op) do Enough := Enough and (Samples[Op].Count >= Attempts);
        if not BatchScenario(Scenario) then Enough := Enough and (Counter - Began > Int64(Min(62, Seconds div 2)) * Frequency);
      until Enough or (Counter > Limit);
      if not Enough then Error := 'out of time';
      Writing := Ms(Counter - Began) / 1000 - 1;
      During := GraphRight;
      Shared^.Stop := 1;
      Limit := Counter + 60 * Frequency;
      while (Shared^.Done = 0) and (Counter < Limit) do Wait(Counter + Frequency div 100);
      if Shared^.Done = 0 then Error := 'the writer did not end';
      Limit := Counter + 6 * Frequency;
      while Counter < Limit do Wait(Counter + Frequency div 100);
      R.Add('threadsAfter', ThreadCount);
      R.Add('handlesAfter', HandleCount);
      {$IFNDEF CONTROL}
      I := GraphRight;
      Limit := Counter + 10 * Frequency;
      while (GraphRight = I) and (Counter < Limit) do Wait(Counter + Frequency div 100);
      After := GraphRight > I;
      Timer.Free;
      Broker.Free;
      {$ENDIF}
      DiskTimer.Free;
      Manager.Free;
      Limit := Counter + 5 * Frequency;
      {$IFNDEF CONTROL}
      while (ActiveLspWatches > 0) and (Counter < Limit) do Sleep(5);
      R.Add('watchesLeft', ActiveLspWatches);
      R.Add('notices', LspWatchCounts.Notices);
      R.Add('reports', LspWatchCounts.Reports);
      R.Add('floods', LspWatchCounts.Floods);
      {$ENDIF}
    except
      on E: Exception do Error := E.ClassName + ': ' + E.Message;
    end;
    if Writer.hProcess <> 0 then begin
      if Shared <> nil then Shared^.Stop := 1;
      if WaitForSingleObject(Writer.hProcess, 30000) <> WAIT_OBJECT_0 then TerminateProcess(Writer.hProcess, 1);
      CloseHandle(Writer.hProcess);
      CloseHandle(Writer.hThread);
    end;
    if Shared <> nil then begin
      if BatchScenario(Scenario) then while Told.Count < Shared^.Ended do Told.Add(0);
      R.Add('batches', Shared^.Ended);
      R.Add('files', Shared^.Files);
    end;
    if not BatchScenario(Scenario) and (Told.Count = 0) then Told.Add(0);
    for Op := Low(Op) to High(Op) do R.Add(OpNames[Op], List(Samples[Op]));
    R.Add('told', List(Told));
    R.Add('right', List(Right));
    R.Add('served', List(Served));
    R.Add('ticks', List(Ticks));
    R.Add('stalls', List(Stalls));
    R.Add('writing', RoundTo(Writing, -1));
    R.Add('failures', Failures);
    R.Add('graphRight', During); // answers beside the operations
    R.Add('graphOld', GraphOld);
    R.Add('graphAfter', After);
    R.Add('error', Error);
    if Error = '' then R.Add('status', 'complete') else R.Add('status', 'failed');
    L.Text := R.AsJSON;
    L.SaveToFile(Output);
  finally
    L.Free;
    R.Free;
  end;
  WriteLn(Format('%s %s %s: batches %d, failures %d, graph %d right %d old %s', [Kind, ScenarioNames[Scenario], ConditionNames[Condition], Batch,
    Failures, GraphRight, GraphOld, Error]));
  if Error <> '' then Halt(1);
end;

{ The check of the check }

function SelfTest(const Folder: String): Boolean;
var Failed: Integer;

  function Path(const Kind: String; S: TFileScenario; C: TFileCondition): String;
  begin
    Result := Format('%s\%s-%s-%s-r1.json', [Folder, Kind, ScenarioNames[S], ConditionNames[C]]);
  end;

  function Fill(Count: Integer; Value: Double): TJSONArray;
  var I: Integer;
  begin
    Result := TJSONArray.Create;
    for I := 1 to Count do Result.Add(Value);
  end;

  procedure Save(const Path: String; R: TJSONObject);
  begin
    TFile.WriteAllText(Path, R.AsJSON);
    R.Free;
  end;

  // A good result of every run.
  procedure Good;
  var Kind: String; S: TFileScenario; C: TFileCondition; Op: TFileOp; R: TJSONObject;
  begin
    for Kind in KindNames do for S := Low(S) to High(S) do for C := Low(C) to High(C) do begin
      R := TJSONObject.Create(['kind', Kind, 'scenario', ScenarioNames[S], 'condition', ConditionNames[C], 'round', 1, 'status', 'complete',
        'error', '', 'failures', 0, 'batches', 20, 'writing', 70.0, 'graphRight', 9, 'graphOld', 0, 'graphAfter', True, 'threadsBefore', 9,
        'threadsAfter', 9, 'handlesBefore', 200, 'handlesAfter', 201, 'watchesLeft', 0]);
      for Op := Low(Op) to High(Op) do R.Add(OpNames[Op], Fill(100, 30));
      if BatchScenario(S) then R.Add('told', Fill(20, 1)) else R.Add('told', Fill(1, 20 * Ord(S = fsSteady)));
      R.Add('right', Fill(20 * Ord(BatchScenario(S)), 1400));
      R.Add('served', Fill(20 * Ord(BatchScenario(S)), 200));
      R.Add('ticks', Fill(50, 0.1));
      R.Add('stalls', Fill(2, 9));
      Save(Path(Kind, S, C), R);
    end;
  end;

  // Why: '' if it must be accepted, or a part of the reason.
  procedure Expect(const What, Why: String; Attempts: Integer = 100; Rounds: Integer = 1);
  var L: TStringList; Ok: Boolean;
  begin
    L := TStringList.Create;
    try
      Ok := CheckResults(Folder, Rounds, Attempts, L);
      if Why <> '' then Ok := not Ok and (Pos(Why, L.Text) > 0);
      if Ok then WriteLn('  pass ', What) else begin
        WriteLn('  FAIL ', What);
        WriteLn(L.Text);
        Inc(Failed);
      end;
    finally L.Free end;
  end;

  // One value of one run is another one.
  procedure Change(const What, Why, Key: String; Value: TJSONData; S: TFileScenario = fsSave; C: TFileCondition = fcCandidate; const Kind: String = 'cpp');
  var R: TJSONObject;
  begin
    Good;
    R := GetJSON(TFile.ReadAllText(Path(Kind, S, C))) as TJSONObject;
    R.Delete(Key);
    if Value <> nil then R.Add(Key, Value);
    Save(Path(Kind, S, C), R);
    Expect(What, Why);
  end;

  function With_(A: TJSONArray; At: Integer; Value: Double): TJSONArray;
  begin
    A.Floats[At] := Value;
    Result := A;
  end;

var S: TFileScenario; C: TFileCondition; Kind: String;
begin
  Failed := 0;
  ForceDirectories(Folder);
  Good;
  Expect('good results are accepted', '');
  Expect('a round that was not made', 'REFUSED cpp-quiet-r2', 100, 2);
  Expect('fewer attempts than the gate wants', 'too few', 50);
  for Kind in KindNames do for S := Low(S) to High(S) do for C := Low(C) to High(C) do begin
    Good;
    SysUtils.DeleteFile(Path(Kind, S, C));
    Expect('without ' + Kind + ' ' + ScenarioNames[S] + ' ' + ConditionNames[C], Format('REFUSED %s-%s-r1: %s', [Kind, ScenarioNames[S], ConditionNames[C]]));
  end;
  Good;
  TFile.WriteAllText(Path('py', fsBurst, fcCandidate), '{"kind": "py", ');
  Expect('half a file', 'REFUSED py-burst-r1');
  Change('too few attempts', '99 attempts of hover', 'hover', Fill(99, 30));
  Change('also in the control', '99 attempts of hover', 'hover', Fill(99, 30), fsSave, fcM7);
  Change('no samples', 'missing', 'typing', nil);
  Change('a text among the samples', 'no number', 'typing', TJSONArray.Create(['x']));
  Change('a request without an answer', '1 requests had no answer', 'failures', TJSONIntegerNumber.Create(1));
  Change('a run that was cut off', 'not complete', 'status', TJSONString.Create('failed'));
  Change('another run in its place', 'another run', 'scenario', TJSONString.Create('burst'));
  Change('a lost message', 'message was lost after batch 8', 'told', With_(Fill(20, 1), 7, 0));
  Change('a message too many', '2 messages for batch 8', 'told', With_(Fill(20, 1), 7, 2));
  Change('two for a burst', '', 'told', With_(Fill(20, 1), 7, 2), fsBurst);
  Change('three for a burst', '3 messages for batch 8', 'told', With_(Fill(20, 1), 7, 3), fsBurst);
  Change('a batch without a count', 'do not match', 'told', Fill(19, 1));
  Change('a message in quiet', 'for nothing', 'told', Fill(1, 1), fsQuiet);
  Change('a message for a build', 'for nothing', 'told', Fill(1, 1), fsBuild);
  Change('none in steady writing', '0 messages in', 'told', Fill(1, 0), fsSteady);
  Change('too many in steady writing', '26 messages in', 'told', Fill(1, 26), fsSteady);
  Change('a build that was too short', '30 s of writing', 'writing', TJSONFloatNumber.Create(30), fsBuild);
  Change('a late diagnostic', '1701 ms after batch 8', 'right', With_(Fill(20, 1400), 7, 1701));
  Change('one that never came', 'after 19 of 20 batches', 'right', Fill(19, 1400));
  Change('slower by 20 ms', '', 'hover', Fill(100, 50));
  Change('slower by more', 'hover is 20.1 ms slower', 'hover', Fill(100, 50.1));
  Change('five slow ones of 100', '', 'hover', With_(With_(With_(With_(With_(Fill(100, 30), 1, 900), 2, 900), 3, 900), 4, 900), 5, 900));
  Change('slower typing', 'typing is 2.1 ms slower', 'typing', Fill(100, 32.1));
  Change('a long tick', 'graph tick took 8.1', 'ticks', With_(Fill(50, 0.1), 3, 8.1));
  Change('no ticks', 'no graph ticks', 'ticks', Fill(0, 0));
  Change('a long wait', 'held for 50.1', 'stalls', Fill(1, 50.1));
  Change('an old position', '1 graph answers', 'graphOld', TJSONIntegerNumber.Create(1));
  Change('a graph that had nothing to do', 'the graph had no answer', 'graphRight', TJSONIntegerNumber.Create(0));
  Change('but not while somebody writes all the time', '', 'graphRight', TJSONIntegerNumber.Create(0), fsSteady);
  Change('a graph that stays silent', 'after the end of the writing', 'graphAfter', TJSONBoolean.Create(False));
  Change('a thread too many', 'threads 9 -> 12', 'threadsAfter', TJSONIntegerNumber.Create(12));
  Change('handles that stay', 'handles 200 -> 217', 'handlesAfter', TJSONIntegerNumber.Create(217));
  Change('a watch that stays', 'did not end', 'watchesLeft', TJSONIntegerNumber.Create(1));
  for Kind in KindNames do for S := Low(S) to High(S) do for C := Low(C) to High(C) do SysUtils.DeleteFile(Path(Kind, S, C));
  WriteLn(Failed, ' failed');
  Result := Failed = 0;
end;

function timeBeginPeriod(Period: DWORD): DWORD; stdcall; external 'winmm.dll';

var L: TStringList; Ok: Boolean;
begin
  QueryPerformanceFrequency(Frequency);
  try
    if ParamStr(1) = '--write' then WriteFiles
    else if ParamStr(1) = '--selftest' then begin
      if not SelfTest(ExpandFileName(ParamStr(2))) then Halt(1);
    end else if ParamStr(1) = '--report' then begin
      L := TStringList.Create;
      Ok := CheckResults(ExpandFileName(ParamStr(2)), StrToInt(ParamStr(3)), StrToInt(ParamStr(4)), L);
      Write(L.Text);
      L.Free;
      if not Ok then Halt(1);
    end else if (ParamStr(1) = '--run') and (ParamCount = 10) then begin
      timeBeginPeriod(1);
      Application.Initialize;
      Bench := TBench.Create;
      Bench.Folder := ExpandFileName(ParamStr(2));
      Bench.Kind := ParamStr(3);
      if not AnsiMatchStr(ParamStr(3), KindNames) or not AnsiMatchStr(ParamStr(4), ScenarioNames) or not AnsiMatchStr(ParamStr(5), ConditionNames) then Halt(2);
      Bench.Scenario := TFileScenario(AnsiIndexStr(ParamStr(4), ScenarioNames));
      Bench.Condition := TFileCondition(AnsiIndexStr(ParamStr(5), ConditionNames));
      Bench.Attempts := StrToInt(ParamStr(7));
      Bench.Run(StrToInt(ParamStr(8)), StrToInt(ParamStr(9)), ExpandFileName(ParamStr(10)), StrToInt(ParamStr(6)));
    end else Halt(2);
  except
    on E: Exception do begin
      WriteLn('FAIL ', E.ClassName, ' ', E.Message);
      Halt(1);
    end;
  end;
end.
