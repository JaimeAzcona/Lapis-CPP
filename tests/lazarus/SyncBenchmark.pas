// SPDX-License-Identifier: GPL-2.0-or-later
unit SyncBenchmark;
{$mode delphi}{$H+}
interface
procedure MeasureSync;
implementation
uses Windows, Classes, SysUtils, Forms, ComCtrls, LclEditor, LspSync, LspSession,
  LspManager, ClangdSupport, EditorPositions, SynEditKeyCmds, FpcFiles;

type
  TImportPeer = class(TLspSession)
    function FindServer: String; override;
    function Arguments: String; override;
    class function LanguageId(const Path: String): String; override;
    class function ServerName: String; override;
  end;
  TSample = class
    Docs: array[0..3] of TEditor;
    Captures: Integer;
    CaptureTicks: Int64;
    function Read(const Path: String; out Value: String): Boolean;
    procedure Setup(Session: TLspSession);
    procedure Run;
  end;

function TImportPeer.FindServer: String;
begin Result := ParamStr(0) end;

function TImportPeer.Arguments: String;
begin Result := '--rpc-peer --query-driver=lapis-incremental' end;

class function TImportPeer.LanguageId(const Path: String): String;
begin Result := 'python' end;

class function TImportPeer.ServerName: String;
begin Result := 'import peer' end;

var Frequency: Int64;

function Counter: Int64;
begin QueryPerformanceCounter(Result) end;

function Ms(Ticks: Int64): Double;
begin Result := Ticks * 1000.0 / Frequency end;

function TSample.Read(const Path: String; out Value: String): Boolean;
var Ed: TEditor; Start: Int64;
begin
  for Ed in Docs do
    if Assigned(Ed) and SameFileName(Path, Ed.FileName) then begin
      Start := Counter;
      Value := Ed.BufferText;
      Inc(CaptureTicks, Counter - Start);
      Inc(Captures);
      Exit(True);
    end;
  Result := False;
end;

procedure TSample.Setup(Session: TLspSession);
begin
  Session.ServerPath := ParamStr(0);
  Session.ReadBuffer := Read;
  if Session is TClangd then TClangd(Session).DriverPaths := 'lapis-incremental';
end;

procedure TSample.Run;
const Names: array[0..3] of String = ('model.cpp','model.py','common.h','common.py');
var Host: TForm; Tabs: TPageControl; Manager: TLspManager; Root, Before, After: String;
  I, J: Integer; Lines: TStringList; Start, Worst, Elapsed, Deadline: Int64;
  Ed: TEditor; Session: TLspSession; D: TLspDiagnostics;
  procedure WaitForChanges;
  var Ready: Boolean; K: Integer;
  begin
    Worst := 0;
    Deadline := Counter + 30 * Frequency;
    repeat
      Start := Counter;
      Application.ProcessMessages;
      Elapsed := Counter - Start;
      if Elapsed > Worst then Worst := Elapsed;
      Ready := True;
      for K := 0 to 3 do begin
        D := Manager.Find(Docs[K].FileName).Diagnostics(Docs[K].FileName);
        Ready := Ready and (Length(D) = 1);
      end;
      if Counter >= Deadline then raise Exception.Create('peer acknowledgement timeout');
      Sleep(1);
    until Ready;
    WriteLn('pump_ms ', Ms(Worst):0:3, ' capture_pair_ms ', Ms(CaptureTicks):0:3);
  end;
begin
  Root := ExtractFilePath(ParamStr(0)) + 'sync-' + IntToHex(GetTickCount64,16) + PathDelim;
  ForceDirectories(Root);
  Host := TForm.CreateNew(nil);
  Manager := TLspManager.Create(Setup);
  Lines := TStringList.Create;
  try
    Tabs := TPageControl.Create(Host);
    Tabs.Parent := Host;
    Host.Show;
    for I := 3 downto 0 do begin
      Lines.Clear;
      case I of
        3: Lines.Add('def scale(x: int) -> int: return x * 2');
        2: Lines.Add('inline int scale(int x) { return x * 2; }');
        1: begin
          Lines.Add('from common import scale');
          for J := 1 to 10000 do begin
            Lines.Add('def transform_' + IntToStr(J) + '(value: int) -> int:');
            Lines.Add('    return scale(value) + ' + IntToStr(J));
          end;
        end;
        0: begin
          Lines.Add('#include "common.h"');
          for J := 1 to 10000 do
            Lines.Add('int transform_' + IntToStr(J) + '(int value) { return scale(value) + ' + IntToStr(J) + '; }');
        end;
      end;
      TFile.WriteAllText(Root + Names[I], Lines.Text);
      Ed := TEditor.Create(Tabs);
      Docs[I] := Ed;
      Ed.PageControl := Tabs;
      Ed.OpenFile(Root + Names[I]);
      WriteLn(Names[I], ' bytes ', Length(Ed.BufferText));
      if Odd(I) then Manager.Bind(Ed.FileName, Root, TImportPeer)
      else Manager.Bind(Ed.FileName, Root, TClangd);
    end;
    WaitForChanges;
    for J := 0 to 12 do begin
      Captures := 0;
      CaptureTicks := 0;
      for I := 0 to 1 do begin
        Ed := Docs[I];
        Tabs.ActivePage := Ed;
        Ed.Text.LogicalCaretXY := Point(Pos('scale', Ed.Text.Lines[8000]),8001);
        Session := Manager.Find(Ed.FileName);
        Before := Ed.BufferText;
        Start := Counter;
        Ed.Text.CommandProcessor(ecChar, ' ', nil);
        Session.DocumentChanged(Ed.FileName);
        Write(Names[I], ' edit_ms ', Ms(Counter - Start):0:3);
        Start := Counter;
        After := Ed.BufferText;
        Write(' snapshot_ms ', Ms(Counter - Start):0:3);
        if Length(After) <> Length(Before)+1 then raise Exception.Create('missing edit');
        Start := Counter;
        IncrementalChange(Before, After, lpeUtf16).Free;
        WriteLn(' delta_ms ', Ms(Counter - Start):0:3);
      end;
      WaitForChanges;
      if Captures <> 2 then raise Exception.Create('missing debounced snapshot');
    end;
  finally
    Manager.Free;
    Lines.Free;
    Host.Free;
  end;
end;

procedure MeasureSync;
begin
  QueryPerformanceFrequency(Frequency);
  with TSample.Create do try Run finally Free end;
end;
end.
