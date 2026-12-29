// SPDX-License-Identifier: GPL-2.0-or-later
// The real Pyright under a graph that never stops asking: diagnostics must arrive
// after every edit, and the graph must still get its answers. Shows no window.
//   PyrightPauseTests <work folder> [edits]
// LAPIS_ISO_NODE and LAPIS_ISO_PYRIGHT name the server. Its answers decide, times
// are only printed.
program PyrightPauseTests;

{$mode delphi}{$H+}{$codepage utf8}

uses Interfaces, Windows, SysUtils, Classes, Generics.Collections, Forms, fpjson, jsonparser, FpcJsonAccess,
  LspClient, LspDocuments, LspSession, LspLifecycle, LspManager, PyrightSupport, SpiderBroker;

type
  TPaced = class(TPyright)
  public
    class var Off: Boolean; // the control: the broker does not know
    function NeedsPauses: Boolean; override;
  end;

  // The deliberately unpaced negative control bypasses passive admission only
  // in this test. The measured candidate still uses the production policy.
  TProbeBroker = class(TGraphBroker)
  protected
    function DecidePassive(Session: TLspSession; const Intent: TGraphIntent): TPassiveDecision; override;
  end;
  TRun = class
    Manager: TLspManager;
    Broker: TGraphBroker;
    Text: TDictionary<String, String>;
    Session: TLspSession;
    Asked, Answered, Failed, Defined: Integer;
    constructor Create;
    destructor Destroy; override;
    procedure Setup(S: TLspSession);
    function Read(const FileName: String; out Value: String): Boolean;
    procedure Graph(Ticket: Int64; Outcome: TGraphOutcome; Reply: TGraphReply);
    procedure Located(const FileName: String; Line, Char: Integer);
    procedure Feed;
    procedure Tick;
    procedure Edit(const Path, Value: String);
    // ms until the diagnostics of Path are those of its text, -1 if they stay away.
    function Diagnosed(const Path: String; Count, Limit: Integer; Asking: Boolean): Integer;
  end;

var
  Checks: Integer;
  Main, Helper, MainText, HelperText: String;

procedure Check(Ok: Boolean; const Msg: String);
begin
  if not Ok then raise Exception.Create('FAIL ' + Msg);
  Inc(Checks);
end;

function TPaced.NeedsPauses: Boolean;
begin
  Result := not Off and inherited NeedsPauses;
end;

function Permit(Session: TLspSession; const Method: String): Boolean;
begin
  Result := True;
end;

function TProbeBroker.DecidePassive(Session: TLspSession; const Intent: TGraphIntent): TPassiveDecision;
begin
  if TPaced.Off then Result := pdEligible
  else Result := inherited DecidePassive(Session, Intent);
end;
constructor TRun.Create;
begin
  Text := TDictionary<String, String>.Create;
  Manager := TLspManager.Create(Setup);
  Broker := TProbeBroker.Create(Manager, Permit, False);
end;

destructor TRun.Destroy;
begin
  Broker.Free;
  Manager.Free;
  Text.Free;
end;

procedure TRun.Setup(S: TLspSession);
begin
  S.ReadBuffer := Read;
  S.ServerPath := SysUtils.GetEnvironmentVariable('LAPIS_ISO_NODE');
  TPyright(S).ScriptPath := SysUtils.GetEnvironmentVariable('LAPIS_ISO_PYRIGHT');
end;

function TRun.Read(const FileName: String; out Value: String): Boolean;
begin
  Result := Text.TryGetValue(LowerCase(FileName), Value);
end;

procedure TRun.Graph(Ticket: Int64; Outcome: TGraphOutcome; Reply: TGraphReply);
begin
  if Outcome in [goAnswered, goEmpty, goCapped] then Inc(Answered)
  else if not (Outcome in [goPreempted, goStale, goCancelled, goTimedOut, goDeferred]) then Inc(Failed);
end;

procedure TRun.Located(const FileName: String; Line, Char: Integer);
begin
  Inc(Defined);
end;

// Symbol lists and definitions put Pyright's analysis off, the others do not.
procedure TRun.Feed;
const Methods: array[0..3] of String = ('documentSymbol', 'definition', 'prepareCallHierarchy', 'typeDefinition');
var I: TGraphIntent;
begin
  while Broker.Waiting < 2 do begin
    Inc(Asked);
    I := Default(TGraphIntent);
    I.Method := 'textDocument/' + Methods[Asked mod 4];
    if Odd(Asked div 4) then I.Path := Main else I.Path := Helper;
    I.Params := Format('{"textDocument":{"uri":"%s"},"position":{"line":%d,"character":4}}', [PathToUri(I.Path), 1 + Asked mod 30]);
    I.Receiver := Graph;
    if Broker.Submit(I) = 0 then Broker.BeginBatch(MaxInt);
  end;
end;

procedure TRun.Tick;
begin
  Application.ProcessMessages;
  CheckSynchronize(1);
  Broker.Tick;
end;

procedure TRun.Edit(const Path, Value: String);
begin
  Text.AddOrSetValue(LowerCase(Path), Value);
  Session.DocumentChanged(Path);
end;

function TRun.Diagnosed(const Path: String; Count, Limit: Integer; Asking: Boolean): Integer;
var T: QWord;
begin
  T := GetTickCount64;
  repeat
    if Asking then Feed;
    Tick;
    if (Session.Undiagnosed = 0) and (Length(Session.Diagnostics(Path)) = Count) then Exit(GetTickCount64 - T);
  until GetTickCount64 - T > QWord(Limit);
  Result := -1;
end;

procedure Put(const Name, Value: String);
var S: TStringList;
begin
  S := TStringList.Create;
  try
    S.Text := Value;
    S.SaveToFile(Name);
  finally S.Free end;
end;

procedure Test(const Root: String; Edits: Integer);
var R: TRun; I, Took, Alone, Worst, Was, Before: Integer; T: QWord; Path, Text, Wrong: String;
begin
  Main := Root + 'main.py';
  Helper := Root + 'helper.py';
  HelperText := '';
  for I := 0 to 199 do
    HelperText := HelperText + Format('def f%d(a: int, b: str) -> int:'#10'    x = [a + j for j in range(len(b))]'#10'    return sum(x) + f%d(a, b)'#10#10, [I, (I + 1) mod 200]);
  MainText := 'import helper'#10#10#10'class Shape:'#10'    def area(self, n: int) -> int:'#10'        return helper.f1(n, "x")'#10#10#10 +
    'def use() -> int:'#10'    return Shape().area(3)'#10;
  Put(Main, MainText);
  Put(Helper, HelperText);
  R := TRun.Create;
  try
    R.Text.Add(LowerCase(Main), MainText);
    R.Text.Add(LowerCase(Helper), HelperText);
    R.Session := R.Manager.Bind(Main, Root, TPaced);
    R.Manager.Bind(Helper, Root, TPaced);
    T := GetTickCount64 + 30000;
    while (R.Session.State <> csReady) and (GetTickCount64 < T) do R.Tick;
    Check(R.Session.State = csReady, 'Pyright runs');
    Check(R.Diagnosed(Main, 0, 60000, False) >= 0, 'diagnostics of both files without a graph');
    R.Edit(Main, MainText + 'wrong: int = "a"'#10);
    Alone := R.Diagnosed(Main, 1, 20000, False);
    Check(Alone >= 0, 'an edit without a graph');
    R.Edit(Main, MainText);
    Check(R.Diagnosed(Main, 0, 20000, False) >= 0, 'and back');

    R.Broker.BeginBatch(MaxInt);
    Worst := 0;
    for I := 1 to Edits do begin
      if I mod 3 = 0 then begin Path := Helper; Text := HelperText end else begin Path := Main; Text := MainText end;
      Wrong := Text + Format('wrong%d: int = "a"'#10, [I]);
      if Odd(I div 2) then Wrong := Wrong + 'more: str = 5'#10;
      // At any point of the graph's work.
      T := GetTickCount64 + QWord(Random(700));
      while GetTickCount64 < T do begin R.Feed; R.Tick end;
      R.Edit(Path, Wrong);
      if I mod 4 = 0 then R.Session.FindDefinition(Main, 10, 14, False, R.Located); // the editor asks as well
      Was := R.Answered;
      Took := R.Diagnosed(Path, 1 + Ord(Odd(I div 2)), 10000, True);
      Check(Took >= 0, 'diagnostics after edit ' + IntToStr(I) + ', hold ' + IntToStr(Ord(R.Broker.Hold)));
      if Took > Worst then Worst := Took;
      // The graph goes on until it has three more answers.
      T := GetTickCount64;
      while (R.Answered < Was + 3) and (GetTickCount64 - T < 10000) do begin R.Feed; R.Tick end;
      Check(R.Answered >= Was + 3, 'the graph gets on after edit ' + IntToStr(I));
      R.Edit(Path, Text);
      Took := R.Diagnosed(Path, 0, 10000, True);
      Check(Took >= 0, 'the error goes away, edit ' + IntToStr(I));
      if Took > Worst then Worst := Took;
    end;
    Check(R.Failed = 0, 'no unexpected graph outcome');
    Check(R.Defined = Edits div 4, 'the editor''s own requests are answered');
    WriteLn(Format('%d edits and as many undone, diagnostics after %d ms at most, %d ms without a graph; %d graph answers',
      [Edits, Worst, Alone, R.Answered]));

    // The same text again: Pyright has nothing to report.
    R.Edit(Main, MainText);
    Before := R.Answered;
    T := GetTickCount64;
    while (R.Answered = Before) and (GetTickCount64 - T < 10000) do begin R.Feed; R.Tick end;
    Check(R.Answered > Before, 'the graph gets on when no diagnostics come');
    WriteLn(Format('an edit that changes nothing: diagnostics %s, the graph waited %d ms',
      [BoolToStr(R.Session.Undiagnosed = 0, 'came', 'did not come'), GetTickCount64 - T]));

    // Without the pauses, but with the broker's own rest after each request. With
    // neither, Pyright gave no diagnostics within 10 s (seen on 2026-12-28).
    // Record real-server behavior without assuming starvation. The original
    // starvation assertion remains available as a historical probe below.
    TPaced.Off := True;
    R.Broker.Limits.StartsPerSecond := 1000000;
    R.Broker.Limits.QuietMs := 0;
    if ParamStr(3) <> '--legacy-starvation' then begin
      for I := 1 to 2 do begin
        R.Edit(Main, MainText + Format('wrong%d: int = "a"'#10, [I]));
        Was := R.Answered;
        Took := R.Diagnosed(Main, 1, 10000, True);
        Check(Took >= 0, 'unpaced real server delivers diagnostics');
        T := GetTickCount64;
        while (R.Answered = Was) and (GetTickCount64 - T < 10000) do begin R.Feed; R.Tick end;
        Check(R.Answered > Was, 'unpaced real server answers graph requests');
        WriteLn(Format('unpaced real server: diagnostics %d ms, %d graph answers', [Took, R.Answered - Was]));
      end;
      R.Broker.CancelAll;
      Exit;
    end;
    // Historical assertion. Pyright 1.1.414 can publish during this load.
    // Run explicitly to reproduce the original adverse observation.
    for I := 1 to 2 do begin
      R.Edit(Main, MainText + Format('wrong%d: int = "a"'#10, [I]));
      Check(R.Diagnosed(Main, 1, 4000, True) < 0, 'control: no diagnostics without pauses');
      R.Broker.CancelAll;
      Check(R.Diagnosed(Main, 1, 20000, False) >= 0, 'control: they come when the graph stops');
      R.Broker.BeginBatch(MaxInt);
    end;
    WriteLn('control: without pauses no diagnostics within 4 s, twice');
  finally R.Free end;
end;

var Root: String; T: QWord; Edits: Integer;
begin
  Application.Initialize;
  Edits := StrToIntDef(ParamStr(2), 24);
  Root := IncludeTrailingPathDelimiter(ExpandFileName(ParamStr(1)));
  ForceDirectories(Root);
  ExitCode := 0;
  try
    Test(Root, Edits);
    WriteLn(Checks, ' Pyright pause checks passed');
  except
    on E: Exception do begin
      WriteLn(E.Message);
      DumpExceptionBackTrace(Output);
      ExitCode := 1;
    end;
  end;
  T := GetTickCount64 + 9000;
  while (PendingLspShutdowns <> 0) and (GetTickCount64 < T) do begin Application.ProcessMessages; CheckSynchronize(5) end;
end.
