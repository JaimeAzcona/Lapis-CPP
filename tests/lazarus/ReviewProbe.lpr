// SPDX-License-Identifier: GPL-2.0-or-later
// Small sources that are written to deceive the check of validated uses, with the real
// clangd and Pyright. Shows no window.
//   ReviewProbe <cases>|live|fuzz <work folder> [part of a name]
//   ReviewProbe defs <list of Python files>: where the text check sees functions
// A file with cases: "### name [option of clang]..." begins one, "--- file" a file of it. In the
// text, before a name: @{f} a function that is defined here with the label f, @{>f} a use
// that names f, @{>f<g} the same inside of g, @{!} a name that must not be validated. A
// validated use without a mark counts as false, too.
// Options: crlf, noindex, or some of clang.
// The cases "live-..." are steps written in this program, see Live.
// LAPIS_CLANGD, LAPIS_ISO_NODE and LAPIS_ISO_PYRIGHT name the servers.
program ReviewProbe;

{$mode delphi}{$H+}{$codepage utf8}

uses
  Windows, Interfaces, Classes, SysUtils, StrUtils, Math, Forms, Generics.Collections, FpcFiles, fpjson, LspClient, LspSession, LspManager,
  LspDocuments, LspLifecycle, ClangdSupport, PyrightSupport, SpiderGraph, SpiderDiscovery, SpiderProof;

type
  TMark = record Path, Tag: String; Line, Column: Integer end; // from 1, bytes

  TCase = class
    Name, Root: String;
    Options: TArray<String>;
    Python, NoIndex: Boolean;
    Paths: TArray<String>;
    Marks: TArray<TMark>;
    Text: TDictionary<String, String>;
    Unsaved: String;
    NextLook: QWord;
    Manager: TLspManager;
    D: TSpiderDiscovery;
    constructor Create(const AName: String);
    destructor Destroy; override;
    procedure Add(const FileName, Source: String; ToOpen: Boolean = True);
    procedure Start;
    procedure Stop;
    procedure Setup(S: TLspSession);
    function Read(const FileName: String; out Value: String): Boolean;
    function OpenFiles: TArray<String>;
    function IsUnsaved(const Path: String): Boolean;
    procedure Tick;
    procedure Rest(Ms: Integer);
    procedure Await(Seconds: Integer = 60);
    procedure Analyze(const Tag: String; Seconds: Integer = 60);
    function At(const Path: String; Line, Column: Integer): String;
    function LabelOf(Node: Integer): String;
    procedure Judge(Quiet: Boolean = False);
    function Validated: String;
    function Gap: String;
    function Session: TLspSession;
    procedure Edit(const FileName, Source: String);
    procedure Save(const FileName: String);
  end;

var
  Cases, Uses_, FalseUses, Missed, Bad: Integer;
  Only: String;

function Permit(Session: TLspSession; const Method: String): Boolean; begin Result := True end;

constructor TCase.Create(const AName: String);
begin
  Name := AName;
  Root := IncludeTrailingPathDelimiter(ExpandFileName(ParamStr(2))) + Name + '\';
  Text := TDictionary<String, String>.Create;
end;

destructor TCase.Destroy;
begin
  Stop;
  Text.Free;
end;

// Takes the marks out, and writes the file.
procedure TCase.Add(const FileName, Source: String; ToOpen: Boolean);
var I, K, Line, Start: Integer; M: TMark; Path, Plain: String; Data: TBytes;
begin
  Path := Root + FileName;
  Plain := '';
  I := 1;
  Line := 1;
  Start := 1;
  while I <= Length(Source) do begin
    if (Source[I] = '@') and (Copy(Source, I, 2) = '@{') then begin
      K := PosEx('}', Source, I);
      M.Path := Path;
      M.Tag := Copy(Source, I + 2, K - I - 2);
      M.Line := Line;
      M.Column := Length(Plain) + 2 - Start;
      Marks := Marks + [M];
      I := K + 1;
      Continue;
    end;
    Plain := Plain + Source[I];
    if Source[I] = #10 then begin Inc(Line); Start := Length(Plain) + 1 end;
    Inc(I);
  end;
  ForceDirectories(ExtractFilePath(Path));
  Data := BytesOf(Plain);
  TFile.WriteAllBytes(Path, Data);
  if not ToOpen then Exit;
  Paths := Paths + [Path];
  Text.AddOrSetValue(LowerCase(Path), Plain);
  if MatchText(ExtractFileExt(Path), ['.py', '.pyw']) then Python := True;
end;

procedure TCase.Setup(S: TLspSession);
begin
  S.ReadBuffer := Read;
  if S is TClangd then begin
    S.ServerPath := GetEnvironmentVariable('LAPIS_CLANGD');
    TClangd(S).BackgroundIndex := not NoIndex;
    TClangd(S).IgnoreCMake := True;
  end else begin
    S.ServerPath := GetEnvironmentVariable('LAPIS_ISO_NODE');
    TPyright(S).ScriptPath := GetEnvironmentVariable('LAPIS_ISO_PYRIGHT');
  end;
end;

function TCase.Read(const FileName: String; out Value: String): Boolean;
begin Result := Text.TryGetValue(LowerCase(FileName), Value) end;

function TCase.OpenFiles: TArray<String>; begin Result := Paths end;
function TCase.IsUnsaved(const Path: String): Boolean; begin Result := (Unsaved <> '') and SameText(ExtractFileName(Path), Unsaved) end;

procedure TCase.Start;
var A, Words: TJSONArray; R: TSearchRec; Kind: TLspSessionClass; S: TLspSession; Path, Driver, O: String; T: QWord;
begin
  if not Python then begin
    A := TJSONArray.Create;
    try
      if FindFirst(Root + '*.c*', faAnyFile, R) = 0 then
        repeat
          if not MatchText(ExtractFileExt(R.Name), ['.c', '.cpp', '.cc']) then Continue;
          Driver := ExtractFilePath(GetEnvironmentVariable('LAPIS_CLANGD')) + IfThen(ExtractFileExt(R.Name) = '.c', 'clang.exe', 'clang++.exe');
          Words := TJSONArray.Create([Driver]);
          if ExtractFileExt(R.Name) <> '.c' then Words.Add('-std=c++20');
          for O in Options do Words.Add(O);
          Words.Add('-c');
          Words.Add(Root + R.Name);
          A.Add(TJSONObject.Create(['directory', ExcludeTrailingPathDelimiter(Root), 'file', Root + R.Name, 'arguments', Words]));
        until FindNext(R) <> 0;
      SysUtils.FindClose(R);
      TFile.WriteAllBytes(Root + 'compile_commands.json', BytesOf(A.AsJSON));
    finally A.Free end;
  end;
  Manager := TLspManager.Create(Setup);
  if Python then Kind := TPyright else Kind := TClangd;
  S := nil;
  for Path in Paths do
    if Kind.LanguageId(Path) <> '' then S := Manager.Bind(Path, Root, Kind);
  T := GetTickCount64 + 30000;
  while ((S.State <> csReady) or not S.Synchronized) and (GetTickCount64 < T) do begin
    Application.ProcessMessages;
    CheckSynchronize(1);
  end;
  if S.State <> csReady then raise Exception.Create('no server');
  D := TSpiderDiscovery.Create(Manager, OpenFiles, Permit, False);
  D.Broker.Limits.QuietMs := 50;
  D.OnUnsaved := IsUnsaved;
  D.Enabled := False; // nothing by itself
  D.Visible := True;
end;

procedure TCase.Stop;
var T: QWord;
begin
  if D = nil then Exit;
  FreeAndNil(D);
  FreeAndNil(Manager);
  T := GetTickCount64 + 9000;
  while (PendingLspShutdowns <> 0) and (GetTickCount64 < T) do begin
    Application.ProcessMessages;
    CheckSynchronize(1);
  end;
end;

procedure TCase.Tick;
begin
  Application.ProcessMessages;
  CheckSynchronize(1);
  // The timer of the main window.
  if GetTickCount64 >= NextLook then begin
    NextLook := GetTickCount64 + 1000;
    if Manager.TakeFileChanges then LspChangesTaken;
  end;
  D.Broker.Tick;
  D.Tick;
end;

procedure TCase.Rest(Ms: Integer);
var T: QWord;
begin
  T := GetTickCount64 + Ms;
  while GetTickCount64 < T do Tick;
end;

procedure TCase.Await(Seconds: Integer);
var T: QWord;
begin
  T := GetTickCount64 + Seconds * 1000;
  while (D.State = asRunning) and (GetTickCount64 < T) do Tick;
  if D.State = asRunning then begin Inc(Bad); WriteLn('  HANG ', D.Status) end;
end;

procedure TCase.Analyze(const Tag: String; Seconds: Integer);
var M: TMark; Why: String;
begin
  for M in Marks do
    if M.Tag = Tag then begin
      Why := D.Analyze(M.Path, M.Line, M.Column);
      if Why <> '' then begin WriteLn('  ', Tag, ' is not analyzed: ', Why); Exit end;
      Await(Seconds);
      Exit;
    end;
  raise Exception.Create('no mark ' + Tag);
end;

function TCase.At(const Path: String; Line, Column: Integer): String;
var M: TMark;
begin
  for M in Marks do
    if SameFileName(M.Path, Path) and (M.Line = Line) and (M.Column = Column) then Exit(M.Tag);
  Result := '';
end;

function TCase.LabelOf(Node: Integer): String;
var N: TWebNode; I, L, C, Line: Integer; All: String;
begin
  N := D.Graph.Nodes[Node];
  I := Pos(':', N.Binding);
  L := StrToIntDef(Copy(N.Binding, 1, I - 1), -1);
  C := StrToIntDef(Copy(N.Binding, I + 1, MaxInt), -1);
  Result := '';
  if Read(N.Source, All) then begin
    // Both servers count units of UTF-16.
    Line := 0;
    I := 1;
    while (I <= Length(All)) and (Line < L) do begin Inc(Line, Ord(All[I] = #10)); Inc(I) end;
    Line := I;
    while (I <= Length(All)) and (C > 0) do begin
      if Ord(All[I]) and $C0 <> $80 then Dec(C, 1 + Ord(Ord(All[I]) >= $F0));
      Inc(I);
      while (I <= Length(All)) and (Ord(All[I]) and $C0 = $80) do Inc(I);
    end;
    Result := At(N.Source, L + 1, I - Line + 1);
  end;
  if Result = '' then Result := Format('%s@%d', [N.Qualified, L + 1]);
end;

// Every validated use against the marks. The place in bytes comes from the engine.
procedure TCase.Judge(Quiet: Boolean);
var I, K, Line, Start: Integer; F: TWebFact; Tag, Src, Dst, All, Said: String; M: TMark; Right: Boolean; Seen: String;
begin
  Seen := '|';
  for I := 0 to D.Graph.FactCount - 1 do begin
    F := D.Graph.Observation(I);
    if (F.Grade <> wgValidated) or (F.Method <> ValidatedMethod) then Continue;
    Read(F.Site.Source, All);
    Line := 1;
    Start := 0;
    for K := 1 to F.Site.First do if All[K] = #10 then begin Inc(Line); Start := K end;
    Tag := At(F.Site.Source, Line, F.Site.First - Start + 1);
    Src := LabelOf(F.Src);
    Dst := LabelOf(F.Dst);
    Said := Format('%s:%d:%d [%s] %s > %s', [ExtractFileName(F.Site.Source), Line, F.Site.First - Start + 1, Tag, Src, Dst]);
    Right := (Tag = '>' + Dst) or (Tag = '>' + Dst + '<' + Src);
    Inc(Uses_);
    Seen := Seen + Format('%d:%d|', [Line, F.Site.First - Start + 1]);
    if not Right then begin
      Inc(FalseUses);
      WriteLn('  FALSE ', Said);
    end else if not Quiet then WriteLn('  ok ', Said);
  end;
  if Quiet then Exit;
  for M in Marks do
    if (Copy(M.Tag, 1, 1) = '>') and (Pos('<' + D.Subject + '|', M.Tag + '|') > 0) and (Pos(Format('|%d:%d|', [M.Line, M.Column]), Seen) = 0) then begin
      Inc(Missed);
    end;
end;

function TCase.Validated: String;
begin
  Result := Format('%d validated, state %d, %s', [D.Validated, Ord(D.State), Gap]);
end;

function TCase.Gap: String;
var S: String;
begin
  Result := '';
  for S in D.Gaps do if StartsStr('check of a use', S) then Result := Result + ' {' + Copy(S, 17, MaxInt) + '}';
end;

function TCase.Session: TLspSession; begin Result := Manager.Find(Paths[0]) end;

procedure TCase.Edit(const FileName, Source: String);
begin
  Text.AddOrSetValue(LowerCase(Root + FileName), Source);
  if Manager.Find(Root + FileName) <> nil then Manager.Find(Root + FileName).DocumentChanged(Root + FileName);
end;

// As the editor does: the file first, then the server.
procedure TCase.Save(const FileName: String);
var S: String; Owner: TLspSession;
begin
  Read(Root + FileName, S);
  TFile.WriteAllBytes(Root + FileName, BytesOf(S));
  Owner := Manager.Find(Root + FileName);
  if Owner <> nil then Owner.DocumentSaved(Root + FileName) else LspFilesChanged(Root + FileName);
end;

procedure RunCase(C: TCase);
var M: TMark; T: QWord; Done: String;
begin
  Inc(Cases);
  WriteLn(C.Name);
  T := GetTickCount64;
  try
    C.Start;
    Done := '|';
    for M in C.Marks do begin
      if (M.Tag = '!') or (Copy(M.Tag, 1, 1) = '>') or (Pos('|' + M.Tag + '|', Done) > 0) then Continue;
      Done := Done + M.Tag + '|';
      C.Analyze(M.Tag);
      C.Judge;
      if C.Gap <> '' then WriteLn('  ', M.Tag, C.Gap);
    end;
  except
    on E: Exception do begin
      Inc(Bad);
      WriteLn('  RAISED ', E.ClassName, ' ', E.Message);
      DumpExceptionBackTrace(Output);
    end;
  end;
  WriteLn('  ', GetTickCount64 - T, ' ms');
  Flush(Output);
end;

{$I review/live.inc}

procedure RunFile(const FileName: String);
var Lines: TStringList; I: Integer; C: TCase; Head, Source, Ending: String; Parts: TStringArray;

  procedure EndFile;
  begin
    if (C <> nil) and (Head <> '') then C.Add(Head, StringReplace(Source, #10, Ending, [rfReplaceAll]), not StartsStr('closed-', Head));
    Head := '';
    Source := '';
  end;

  procedure EndCase;
  begin
    EndFile;
    if C <> nil then
      if (Only = '') or (Pos(Only, C.Name) > 0) then RunCase(C);
    FreeAndNil(C);
  end;

begin
  Lines := TStringList.Create;
  C := nil;
  Head := '';
  Source := '';
  Ending := #10;
  try
    Lines.LoadFromFile(FileName);
    for I := 0 to Lines.Count - 1 do
      if StartsStr('### ', Lines[I]) then begin
        EndCase;
        Parts := Trim(Copy(Lines[I], 5, MaxInt)).Split([' ']);
        C := TCase.Create(Parts[0]);
        Ending := #10;
        C.Options := Copy(Parts, 1, MaxInt);
        if (Length(C.Options) > 0) and (C.Options[0] = 'crlf') then begin Ending := #13#10; C.Options := nil end;
        if (Length(C.Options) > 0) and (C.Options[0] = 'noindex') then begin C.NoIndex := True; C.Options := nil end;
      end else if StartsStr('--- ', Lines[I]) then begin
        EndFile;
        Head := Trim(Copy(Lines[I], 5, MaxInt));
      end else Source := Source + Lines[I] + #10;
    EndCase;
  finally Lines.Free end;
end;

begin
  Application.Initialize;
  Application.CaptureExceptions := False; // no dialog, the program ends with the error
  Only := ParamStr(3);
  if ParamStr(1) = 'live' then Live
  else if ParamStr(1) = 'fuzz' then Fuzz
  else if ParamStr(1) = 'defs' then begin Defs; Exit end
  else RunFile(ParamStr(1));
  WriteLn(Format('%d cases, %d validated uses compared, %d false, %d problems', [Cases, Uses_, FalseUses, Bad]));
  if FalseUses + Bad > 0 then Halt(1);
end.
