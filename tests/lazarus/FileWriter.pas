// SPDX-License-Identifier: GPL-2.0-or-later
// The other program: it changes the files of a small C++ or Python project while the
// editor works. FileLoadBench and IsolationBench start themselves with --write for it:
//   --write <name of the shared memory> <folder> <cpp|py> <scenario> <seed> <log>
unit FileWriter;

{$mode delphi}{$H+}{$codepage utf8}

interface

uses Windows, SysUtils;

const
  Modules = 3500; // files of the project that switch rewrites, deletes and makes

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

var
  Frequency: Int64;
  Shared: PShared;

function Counter: Int64;
function Ms(Ticks: Int64): Double;
function OpenShared(const Name: String): PShared;
function PartText(const Kind: String; Line: Integer; Wrong: Boolean): String;
function ModuleText(const Kind: String; I, Value: Integer): String;
function Ending(const Kind: String): String;
function ModulePath(const Folder, Kind: String; I: Integer): String;
// All that the writer changes, before it begins. Also opens the shared memory.
procedure MakeProject(const Folder, Kind: String);
function StartWriter(const Folder, Kind, Scenario: String; Seed: Integer; const Log: String): TProcessInformation;
procedure WriteFiles;

implementation

uses Classes, Math, StrUtils, FpcFiles, FileLoad;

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

procedure MakeProject(const Folder, Kind: String);
var I: Integer;
begin
  ForceDirectories(Folder + '\mod');
  for I := 1 to Modules do TFile.WriteAllText(ModulePath(Folder, Kind, I), ModuleText(Kind, I, 0));
  TFile.WriteAllText(Folder + '\part' + Ending(Kind), PartText(Kind, 1, False));
  TFile.WriteAllText(Folder + '\gen' + Ending(Kind), ModuleText(Kind, 0, 0));
  Shared := OpenShared('LapisFileLoad' + IntToStr(GetCurrentProcessId));
  Shared^.PartLine := 1;
end;

function StartWriter(const Folder, Kind, Scenario: String; Seed: Integer; const Log: String): TProcessInformation;
var Start: TStartupInfoW; Command: UnicodeString;
begin
  FillChar(Start, SizeOf(Start), 0);
  Start.cb := SizeOf(Start);
  Command := UTF8Decode(Format('"%s" --write LapisFileLoad%d "%s" %s %s %d "%s"', [ParamStr(0), GetCurrentProcessId, Folder, Kind, Scenario, Seed, Log]));
  if not CreateProcessW(nil, PWideChar(Command), nil, nil, False, CREATE_NO_WINDOW, nil, nil, @Start, @Result) then RaiseLastOSError;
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

initialization
  QueryPerformanceFrequency(Frequency);
end.
