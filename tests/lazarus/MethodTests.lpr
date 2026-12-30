// SPDX-License-Identifier: GPL-2.0-or-later
// M8.3a: functional checks of the candidate scan, the short graph requests, the
// size check before clangd's incoming calls and the rules for Pyright, against the
// real servers and the generated matrix. Shows no window. Times are printed only
// as a hint, IsolationBench measures.
//   MethodTests <matrix folder> [part,part]
// LAPIS_CLANGD, LAPIS_ISO_NODE and LAPIS_ISO_PYRIGHT name the servers.
program MethodTests;

{$mode delphi}{$H+}{$codepage utf8}

uses Interfaces, Windows, SysUtils, Classes, Generics.Collections, StrUtils, FpcFiles, Forms, fpjson, jsonparser,
  LspClient, LspSession, LspLifecycle, SpiderBroker, CandidateScan, IsolationMethods, SemanticTests
  {$IFNDEF NO_LIVE_SCENARIOS}, IsolationScenarios{$ENDIF};

var
  Checks: Integer;
  Matrix, Work: String;
  Data: TJSONObject;

procedure Check(Ok: Boolean; const Msg: String);
begin
  if not Ok then raise Exception.Create('FAIL ' + Msg);
  Inc(Checks);
end;

procedure Put(const Path, Text: String);
begin
  ForceDirectories(ExtractFileDir(Path));
  TFile.WriteAllBytes(Path, BytesOf(Text)); // as given, also if it is no text
end;

function NewRunner(const Root: String; Index: Boolean = True): TMethodRunner;
begin
  Result := TMethodRunner.Create(Root);
  Result.ClangdPath := GetEnvironmentVariable('LAPIS_CLANGD');
  Result.NodePath := GetEnvironmentVariable('LAPIS_ISO_NODE');
  Result.PyrightPath := GetEnvironmentVariable('LAPIS_ISO_PYRIGHT');
  Result.Index := Index;
  Result.Closed.IdleMs := 100;
end;

// One server of a language at a time.
procedure Finish(Runner: TMethodRunner);
var T: QWord;
begin
  Runner.Free;
  T := GetTickCount64 + 9000;
  while (PendingLspShutdowns <> 0) and (GetTickCount64 < T) do begin
    Application.ProcessMessages;
    CheckSynchronize(1);
  end;
  Check(PendingLspShutdowns = 0, 'the server has ended');
end;

function Project(const Name: String): TJSONObject;
begin
  Result := Data.Objects['projects'].Find(Name) as TJSONObject;
end;

function FilesOf(const Name: String): TArray<String>;
var A: TJSONArray; I: Integer;
begin
  A := Project(Name).Arrays['files'];
  SetLength(Result, A.Count);
  for I := 0 to A.Count - 1 do Result[I] := Matrix + StringReplace(Name + '/' + A.Strings[I], '/', '\', [rfReplaceAll]);
end;

function Find(const Text, Part: String; Line: Integer = 0): TPlace;
var L: TStringList;
begin
  Result := PlaceOf('', -1, -1);
  L := TStringList.Create;
  try
    L.Text := Text;
    while (Line < L.Count) and (Pos(Part, L[Line]) = 0) do Inc(Line);
    if Line < L.Count then Result := PlaceOf('', Line, Pos(Part, L[Line]) - 1);
  finally L.Free end;
  Check(Result.Line >= 0, 'fixture has ' + Part);
end;

function PlaceIn(const Path, Text, Part: String): TPlace;
begin
  Result := Find(Text, Part);
  Result.Path := Path;
end;

{ Candidate scan }

type
  TScanned = class
    States: TDictionary<String, TScanItem>;
    Counts: array[TScanState] of Integer;
    SliceUs: Int64;
    constructor Create(const Files: TArray<String>; const Name: String; const Open: TArray<TScanBuffer>; const Limits: TScanLimits);
    destructor Destroy; override;
    function State(const Path: String): TScanState;
  end;

constructor TScanned.Create(const Files: TArray<String>; const Name: String; const Open: TArray<TScanBuffer>; const Limits: TScanLimits);
var Scan: TCandidateScan; Items: TArray<TScanItem>; Item: TScanItem; A, B, Rate: Int64; More: Boolean; N: Integer;
begin
  States := TDictionary<String, TScanItem>.Create;
  QueryPerformanceFrequency(Rate);
  QueryPerformanceCounter(A);
  Scan := TCandidateScan.Create(Files, Name, Open, Limits);
  QueryPerformanceCounter(B);
  SliceUs := (B - A) * 1000000 div Rate;
  N := 0;
  try
    repeat
      QueryPerformanceCounter(A);
      More := Scan.Take(256, Items);
      QueryPerformanceCounter(B);
      if (B - A) * 1000000 div Rate > SliceUs then SliceUs := (B - A) * 1000000 div Rate;
      for Item in Items do begin
        States.AddOrSetValue(Item.Path, Item);
        Inc(Counts[Item.State]);
        Inc(N);
      end;
      if More and (Items = nil) then Sleep(1);
    until not More;
  finally Scan.Free end;
  Check(N = Length(Files), 'every file is reported once');
end;

destructor TScanned.Destroy;
begin
  States.Free;
end;

function TScanned.State(const Path: String): TScanState;
begin
  Result := States[Path].State;
end;

function CandidateFiles(Index: Integer): TArray<String>;
var Root: String; I, N: Integer;
begin
  N := Data.Arrays['candidates'].Objects[Index].Get('size', 0);
  Root := Matrix + 'candidates\' + IntToStr(N) + '\';
  SetLength(Result, N);
  Result[0] := Root + 'provider.py';
  Result[1] := Root + 'facade.py';
  for I := 0 to N - 3 do Result[I + 2] := Root + Format('candidate_%.5d.py', [I]);
end;

procedure TestScan;
var Files: TArray<String>; S: TScanned; C, Calls, Negatives: TJSONObject; I, K, Late: Integer; Root, Name, Kind, Dir: String;
  Missed: TStringList; Open: TArray<TScanBuffer>; L: TScanLimits; Scan: TCandidateScan; Items: TArray<TScanItem>;
  Item: TScanItem; T, Worst: QWord; Lock: THandle; Cancelled, Total: Integer;
begin
  for K := 0 to 1 do begin
    Files := CandidateFiles(K);
    Root := ExtractFilePath(Files[0]);
    C := Data.Arrays['candidates'].Objects[K];
    Calls := C.Objects['calls'];
    Negatives := C.Objects['negatives'];
    T := GetTickCount64;
    S := TScanned.Create(Files, 'hub', nil, TScanLimits.Standard);
    T := GetTickCount64 - T;
    Missed := TStringList.Create;
    try
      for I := 0 to Calls.Count - 1 do begin
        Kind := Calls.Items[I].AsString;
        if S.State(Root + Calls.Names[I]) <> ssAsk then Missed.Values[Kind] := IntToStr(StrToIntDef(Missed.Values[Kind], 0) + 1);
      end;
      Missed.Sort;
      WriteLn(Format('scan %d files: %d to ask, missed calls %s, longest slice %.2f ms, %d ms in all',
        [Length(Files), S.Counts[ssAsk], StringReplace(Trim(Missed.Text), LineEnding, ' ', [rfReplaceAll]), S.SliceUs / 1000, T]));
      Check(StringReplace(Trim(Missed.Text), LineEnding, ' ', [rfReplaceAll]) = 'reexport_alias=5 reexport=5',
        'only calls through an export under another name are missed: ' + Missed.Text);
      for I := 0 to Negatives.Count - 1 do
        Check(S.State(Root + Negatives.Names[I]) = ssAsk, 'text cannot see that ' + Negatives.Names[I] + ' has no call');
      // Definition, export and 15 files without a call.
      Check(S.Counts[ssAsk] = Calls.Count - 10 + Negatives.Count + 2, 'no other false positive');
      Check(S.Counts[ssAsk] + S.Counts[ssNoMatch] = Length(Files), 'all searched');
    finally
      Missed.Free;
      S.Free;
    end;
  end;

  Dir := Work + 'scan\';
  Put(Dir + 'dynamic_found.py', 'import provider'#10'getattr(provider, "hub")()'#10);
  Put(Dir + 'dynamic_missed.py', 'import provider'#10'getattr(provider, "h" "ub")()'#10);
  Put(Dir + 'parts.py', 'hubs = my_hub = hub2 = _hub = Hub = hub_ = 1'#10);
  Put(Dir + 'edges.py', 'hub');
  Put(Dir + 'invalid.py', '# '#$E9'hub '#$FF#$FE' hub'#$C3#10'hub()'#10);
  Put(Dir + 'utf16.py', #$FF#$FE'h'#0'u'#0'b'#0);
  Put(Dir + 'large.py', StringOfChar('#', 5000) + #10'hub()'#10);
  Put(Dir + 'locked.py', 'hub()'#10);
  Put(Dir + 'é中.py', 'hub()'#10);
  Put(Dir + 'empty.py', '');
  Files := TArray<String>.Create(Dir + 'dynamic_found.py', Dir + 'dynamic_missed.py', Dir + 'parts.py', Dir + 'edges.py',
    Dir + 'invalid.py', Dir + 'utf16.py', Dir + 'large.py', Dir + 'locked.py', Dir + 'é中.py', Dir + 'empty.py',
    Dir + 'gone.py', ExcludeTrailingPathDelimiter(Dir), '\\localhost\share\x.py', Dir + 'new.py');
  Lock := CreateFileW(PWideChar(UTF8Decode(Dir + 'locked.py')), GENERIC_READ, 0, nil, OPEN_EXISTING, 0, 0);
  SetLength(Open, 2);
  Open[0].Path := UpperCase(Dir + 'EMPTY.py');
  Open[0].Text := 'hub() # not saved';
  Open[1].Path := Dir + 'new.py';
  Open[1].Text := 'hub() # never saved';
  L := TScanLimits.Standard;
  L.FileBytes := 4096;
  S := TScanned.Create(Files, 'hub', Open, L);
  try
    Check(S.State(Files[0]) = ssAsk, 'name in a string');
    Check(S.State(Files[1]) = ssNoMatch, 'a name built at run time is missed');
    Check(S.State(Files[2]) = ssNoMatch, 'whole identifiers only');
    Check(S.State(Files[3]) = ssAsk, 'name at both ends of the text');
    Check((S.State(Files[4]) = ssAsk) and (S.States[Files[4]].Hits = 3), 'invalid UTF-8');
    Check(S.State(Files[5]) = ssBinary, 'UTF-16 is reported');
    Check(S.State(Files[6]) = ssTooLarge, 'large file is reported');
    Check(S.State(Files[7]) = ssUnreadable, 'locked file is reported');
    Check(S.State(Files[8]) = ssAsk, 'path outside ASCII');
    Check(S.State(Files[9]) = ssAsk, 'the open text replaces the disk');
    Check(S.State(Files[10]) = ssMissing, 'missing file is reported');
    Check(S.State(Files[11]) = ssUnreadable, 'a folder is no file');
    Check(S.State(Files[12]) = ssNotLocal, 'no network path is opened');
    Check(S.State(Files[13]) = ssAsk, 'open file that is not on disk');
  finally
    S.Free;
    CloseHandle(Lock);
  end;
  Open[0].Path := Files[0];
  Open[0].Text := 'pass';
  S := TScanned.Create(TArray<String>.Create(Files[0]), 'hub', Open, L);
  try Check(S.State(Files[0]) = ssNoMatch, 'a match on disk that the open text no longer has') finally S.Free end;

  // Limits
  Files := CandidateFiles(0);
  L := TScanLimits.Standard;
  L.Files := 10;
  S := TScanned.Create(Files, 'hub', nil, L);
  try Check(S.Counts[ssFileLimit] = Length(Files) - 10, 'file limit') finally S.Free end;
  L := TScanLimits.Standard;
  L.Hits := 5;
  S := TScanned.Create(Files, 'hub', nil, L);
  try Check((S.Counts[ssHitLimit] > 900) and (S.Counts[ssAsk] <= 5), 'hit limit') finally S.Free end;
  L := TScanLimits.Standard;
  L.TotalBytes := 1000;
  S := TScanned.Create(Files, 'hub', nil, L);
  try Check(S.Counts[ssByteLimit] > 900, 'byte limit') finally S.Free end;

  // A file deleted while others are read, and cancelling at several moments.
  Files := CandidateFiles(1);
  Name := Dir + 'victim.py';
  Put(Name, 'hub()');
  SetLength(Files, Length(Files) + 1);
  Files[High(Files)] := Name;
  Worst := 0;
  for K := 0 to 4 do begin
    Scan := TCandidateScan.Create(Files, 'hub', nil, TScanLimits.Standard);
    try
      if K = 0 then Check(SysUtils.DeleteFile(Name), 'the scan does not keep a file from being deleted');
      Total := 0;
      Cancelled := 0;
      Late := 0;
      while (K > 0) and (Total < (K - 1) * 300) and Scan.Take(64, Items) do Inc(Total, Length(Items));
      T := GetTickCount64;
      if K > 0 then begin
        Scan.Cancel;
        while not Scan.Finished do Sleep(0);
        if GetTickCount64 - T > Worst then Worst := GetTickCount64 - T;
      end;
      while Scan.Take(1000, Items) do begin
        Inc(Total, Length(Items));
        for Item in Items do begin
          if Item.State = ssCancelled then Inc(Cancelled) else if Cancelled > 0 then Inc(Late);
          if (K = 0) and (Item.Path = Name) then Check(Item.State = ssMissing, 'deleted during the scan');
        end;
        if Items = nil then Sleep(1);
      end;
      Check(Total = Length(Files), 'every file is reported after a cancel');
      if K > 0 then Check((Cancelled > 0) and (Late = 0), 'the rest is reported as cancelled');
    finally Scan.Free end;
  end;
  WriteLn('scan cancelled within ', Worst, ' ms');
  Check(Worst <= 250, 'cancel within 250 ms');
end;

{ Checkers }

procedure TestCheckers;
var U: TMethodUnit; Got: TReplyItems; Why, Name: String; I: Integer; Kind: TVerdict; Extra: TReplyItem;
begin
  // The expected reply passes, and each way of spoiling it is found.
  for Name in TArray<String>.Create('40/c', '40/python') do begin
    for U in MatrixUnits(Matrix, Name) do begin
      if (Pos('hub_10', U.Name) = 0) and (U.Method <> OutlineMethod) or (Pos('hub_1300', U.Name) > 0) then Continue;
      Got := Copy(U.Want);
      for I := 0 to High(Got) do begin
        Got[I].Line := Got[I].At.Line;
        Got[I].Kind := 12;
      end;
      Check(U.Check(@U, Got, Why) = vdRight, U.Name + ' expected reply');
      Check(U.Check(@U, nil, Why) = vdIncomplete, U.Name + ' empty reply');
      Got[0].At.Line := Got[0].At.Line + 1;
      Got[0].Line := Got[0].At.Line;
      Kind := U.Check(@U, Got, Why);
      if U.Method = OutgoingMethod then Check(Kind <> vdRight, U.Name + ' misplaced target')
      else Check(Kind = vdWrong, U.Name + ' misplaced');
      if U.Method <> SymbolsMethod then begin
        Got := Copy(U.Want);
        Extra := U.Want[0];
        Extra.Name := 'invented';
        Extra.Kind := 12;
        for I := 0 to High(Got) do begin Got[I].Line := Got[I].At.Line; Got[I].Kind := 12 end;
        SetLength(Got, Length(Got) + 1);
        Got[High(Got)] := Extra;
        Check(U.Check(@U, Got, Why) = vdWrong, U.Name + ' with an invented item');
      end;
      if U.Weaker <> nil then begin
        Got := Copy(U.Want);
        Got[0].At := U.Weaker[0];
        Check(U.Check(@U, Got, Why) = vdIncomplete, U.Name + ' only the declaration');
      end;
    end;
  end;
end;

{ Units against the servers }

function ReferenceCount(R: TMethodRunner; const At: TPlace): Integer;
begin
  Result := R.Ask(ReferencesMethod, PositionParams(At, ',"context":{"includeDeclaration":true}'), At.Path).Seen;
end;

function TargetPlace(const Name, Symbol, What: String): TPlace;
var A: TJSONArray;
begin
  if What = 'call' then A := Project(Name).Objects['targets'].Objects[Symbol].Arrays['callers'].Arrays[0]
  else A := Project(Name).Objects['targets'].Objects[Symbol].Arrays[What];
  Result := PlaceOf(Matrix + StringReplace(Name + '/' + A.Strings[0], '/', '\', [rfReplaceAll]), A.Integers[1], A.Integers[2]);
end;

function EntryOf(const Name: String): String;
begin
  Result := Matrix + StringReplace(Name + '/' + Project(Name).Get('entry', ''), '/', '\', [rfReplaceAll]);
end;

function MatrixRoot(const Name: String): String;
begin
  Result := Matrix + StringReplace(Name, '/', '\', [rfReplaceAll]);
end;

// The product's client does not ask for progress, so only the count tells. The
// expected number comes from the matrix, which only a test may do.
procedure WaitIndex(R: TMethodRunner; const Name: String);
var T: QWord; N: Integer;
begin
  T := GetTickCount64 + 180000;
  repeat N := ReferenceCount(R, TargetPlace(Name, 'hub_1300', 'call')) until (N = 1302) or (GetTickCount64 > T);
  Check(N = 1302, 'index complete, references ' + IntToStr(N));
end;

procedure Pause(R: TMethodRunner; Ms: Integer);
var T: QWord;
begin
  T := GetTickCount64 + QWord(Ms);
  while GetTickCount64 < T do R.Pump;
end;

// Pyright looks for the files of a project only after a pause in the requests, see TestPace.
procedure WaitKnown(R: TMethodRunner; const Path, Via: String);
var T: QWord; A: TAnswer;
begin
  T := GetTickCount64 + 60000;
  repeat
    A := R.Ask(OutlineMethod, DocumentParams(Path), Via);
    if A.Outcome <> goAnswered then Pause(R, 500);
  until (A.Outcome = goAnswered) or (GetTickCount64 > T);
  Check(A.Outcome = goAnswered, 'Pyright knows the project: ' + OutcomeText[A.Outcome]);
end;

procedure TestUnits(const Name: String);
var R: TMethodRunner; U: TMethodUnit; Got: TVerdict; Why, Path: String; Counts: array[TVerdict] of Integer; Native, Closed: Boolean; Bad: String;
begin
  Native := Pos('python', Name) = 0;
  R := NewRunner(MatrixRoot(Name));
  try
    R.Open(EntryOf(Name));
    if Native then WaitIndex(R, Name);
    FillChar(Counts, SizeOf(Counts), 0);
    Bad := '';
    for U in MatrixUnits(Matrix, Name) do begin
      if not Native then begin
        Path := U.About.Path;
        if not R.IsOpen(Path) then WaitKnown(R, Path, U.Via);
      end;
      Got := R.Run(U, Why);
      Closed := Native and (U.Method = OutlineMethod) and not R.IsOpen(U.About.Path);
      if Closed then Check((Got = vdNoAnswer) and (Pos('non-added', Why) > 0), U.Name + ' clangd refuses closed files: ' + Why)
      else begin
        Inc(Counts[Got]);
        if Got <> vdRight then Bad := Bad + ' ' + U.Name + ' ' + VerdictName[Got] + ' (' + Why + ')';
      end;
    end;
    WriteLn(Format('units %s: %d right, %d incomplete, %d wrong, %d no answer', [Name, Counts[vdRight], Counts[vdIncomplete], Counts[vdWrong], Counts[vdNoAnswer]]));
    Check((Bad = '') and (Counts[vdRight] > 15), Name + Bad);
    Check(R.Broker.Stats.Outcomes[goCancelled] = 0, 'no unit was cancelled');
  finally Finish(R) end;
end;

// The answer to an edit that is not saved, for definition, prepare and outgoing calls.
procedure CheckEdit(const Name: String);
var R: TMethodRunner; Entry, Overlay, Text, Use, Provider, Want, Call: String; At, Fn, Target: TPlace; A: TAnswer; Items: TReplyItems; Native: Boolean; Pass: Integer;
begin
  Native := Pos('python', Name) = 0;
  Entry := EntryOf(Name);
  Provider := ExtractFilePath(Entry) + 'provider' + ExtractFileExt(Entry);
  Overlay := TFile.ReadAllText(Matrix + StringReplace('overlays/' + Name + '/' + ExtractFileName(Entry) + '.txt', '/', '\', [rfReplaceAll]));
  R := NewRunner(MatrixRoot(Name));
  try
    R.Open(Entry);
    if Native then WaitIndex(R, Name);
    for Pass := 0 to 2 do begin
      Text := TFile.ReadAllText(Entry);
      Want := 'original';
      if Pass = 1 then begin Text := Overlay; Want := 'alternate' end;
      if Pass > 0 then R.Edit(Entry, Text);
      Use := Want;
      if Native then Use := IfThen(Pass = 1, 'alternate()', 'SELECTED()');
      At := PlaceIn(Entry, Text, Use);
      Fn := PlaceIn(Entry, Text, 'select_target');
      Target := PlaceIn(Provider, TFile.ReadAllText(Provider), Want);
      A := R.Ask(PrepareMethod, PositionParams(Fn), Entry);
      Items := ReadItems(A);
      Check((Length(Items) = 1) and Items[0].At.Same(Fn) and (Items[0].Name = 'select_target'), Name + ' prepare after an edit');
      A := R.Ask(OutgoingMethod, ItemParams(A.Items[0]), Entry, A.Origin);
      Items := ReadItems(A);
      Check((Length(Items) = 1) and (Items[0].Name = Want) and Items[0].At.Same(Target) and (Length(Items[0].Sites) = 1) and
        (Items[0].Sites[0].Line = At.Line) and (Items[0].Sites[0].Col = At.Col), Name + ' outgoing calls after an edit');
      A := R.Ask(DefinitionMethod, PositionParams(At), Entry);
      Items := ReadItems(A);
      Call := '';
      if Length(Items) > 0 then Call := Items[0].At.Text;
      // At a macro, definition names the macro. That is right, but confirms no callee.
      if Native and (Pass <> 1) then Check((Length(Items) = 1) and (Pos('hub.h', Call) = 1), Name + ' definition of the macro ' + Call)
      else Check((Length(Items) = 1) and Items[0].At.Same(Target), Name + ' definition after an edit ' + Call);
    end;
  finally Finish(R) end;
end;

procedure TestPythonUnits;
begin
  TestUnits('40/python');
  TestUnits('150/python');
  CheckEdit('40/python');
end;

procedure TestNativeUnits;
begin
  TestUnits('40/c');
  TestUnits('40/cpp');
  TestUnits('150/c');
  CheckEdit('40/c');
  CheckEdit('40/cpp');
end;

{ Size check }

procedure Compile(const Root, Ext: String; const Names: array of String);
var A: TJSONArray; Name, Driver: String;
begin
  A := TJSONArray.Create;
  if Ext = '.c' then Driver := 'clang' else Driver := 'clang++';
  for Name in Names do
    A.Add(TJSONObject.Create(['directory', ExcludeTrailingPathDelimiter(Root), 'file', Name + Ext,
      'arguments', TJSONArray.Create([Driver, '-c', Name + Ext])]));
  try Put(Root + 'compile_commands.json', A.AsJSON) finally A.Free end;
end;

procedure TestSize;
const Symbols: array[0..8] of String = ('hub_10', 'probe_50', 'probe_100', 'hub_200', 'probe_160', 'probe_320', 'hub_660', 'hub_1300', 'hub_5000');
var R: TMethodRunner; Symbol, Name, Root, Text: String; Callers: Integer; At: TPlace; A: TAnswer; C, Plain: TSizeCheck; Bound, Wide: TSizeBound;
  Files, More: TArray<String>; I, K: Integer; Before: Integer; T: QWord;
begin
  Bound := TSizeBound.Standard;
  Wide := Bound;
  Wide.Callers := 1000;
  Wide.Bytes := 400000;
  for Name in TArray<String>.Create('150/c', '40/cpp') do begin
    Files := FilesOf(Name);
    R := NewRunner(MatrixRoot(Name));
    try
      R.Open(EntryOf(Name));
      WaitIndex(R, Name);
      R.Measure := True;
      WriteLn('size ', Name, ': symbol, callers | text hits, verdict, requests | references, bytes of that reply, verdict, predicted | actual callers, bytes');
      for Symbol in Symbols do begin
        Callers := Project(Name).Objects['targets'].Objects[Symbol].Get('count', 0);
        At := TargetPlace(Name, Symbol, 'call');
        Before := R.Asked;
        C := CheckSize(R, At, Symbol, Files, Bound);
        K := R.Asked - Before;
        Plain := CheckSize(R, At, Symbol, Files, Wide, False);
        // Calibration only: the size without any check.
        R.Uncapped := True;
        A := R.Ask(PrepareMethod, PositionParams(At), At.Path);
        A := R.Ask(IncomingMethod, ItemParams(A.Items[0]), At.Path, A.Origin);
        R.Uncapped := False;
        WriteLn(Format('  %s %d | %d %s %d | %d %d %s %d | %d %d', [Symbol, Callers, C.TextHits, BoolToStr(C.Verdict = svSmall, 'small', 'too-many'), K,
          Plain.References, Plain.CheckBytes, BoolToStr(Plain.Verdict = svSmall, 'small', 'too-many'), Plain.Predicted, A.Seen, A.Bytes]));
        Check(A.Seen = Callers, Symbol + ' all callers');
        Check(C.Verdict <> svUnknown, Symbol + ' verdict ' + C.Why);
        Check((C.Verdict = svSmall) = (Callers < 190), Symbol + ' verdict for ' + IntToStr(Callers));
        if C.Verdict = svSmall then Check((A.Bytes <= Bound.Bytes) and (C.Predicted >= A.Bytes) and (K = 1), Symbol + ' stays below the prediction')
        else Check(K = 0, Symbol + ' is refused without any request');
        if Callers < 700 then Check((Plain.References = Callers + 2) and (Plain.Predicted >= A.Bytes), Symbol + ' predicted from references');
        if Callers > 2000 then Check((Plain.Verdict = svTooMany) and (Pos('at the limit', Plain.Why) > 0), Symbol + ' references at the limit are never complete');
        Check(SizedIncoming(R, At, C, A) = (C.Verdict = svSmall), Symbol + ' is asked only after the check');
        if C.Verdict = svSmall then Check(A.Seen = Callers, Symbol + ' callers after the check');
      end;
      At := TargetPlace(Name, 'hub_10', 'call');
      A := R.Ask(PrepareMethod, PositionParams(At), At.Path);
      Check(R.Ask(IncomingMethod, ItemParams(A.Items[0]), At.Path, A.Origin).Outcome = goUnsupported, 'no incoming calls without a check');
      Before := R.Asked;
      More := Copy(Files);
      SetLength(More, Length(More) + 1);
      More[High(More)] := MatrixRoot(Name) + '\gone.c';
      C := CheckSize(R, At, 'hub_10', More, Bound);
      Check((C.Verdict = svUnknown) and (R.Asked = Before), 'a file that was not searched leaves the size unknown');
    finally Finish(R) end;
  end;

  // An index that knows only the open files, as during its first build.
  R := NewRunner(MatrixRoot('40/c'), False);
  try
    R.Open(EntryOf('40/c'));
    At := TargetPlace('40/c', 'probe_50', 'call');
    C := CheckSize(R, At, 'probe_50', FilesOf('40/c'), Bound);
    WriteLn(Format('size without index: text %d, references %d, predicted %d (%s)', [C.TextHits, C.References, C.Predicted, C.Why]));
    Check((C.References < 10) and (C.TextHits = 102) and (C.Predicted > 40000) and (C.Why <> ''), 'the text outweighs an incomplete index');
  finally Finish(R) end;

  // Calls that a macro hides from the text.
  Root := Work + 'macro\';
  Put(Root + 'tiny.h', '#pragma once'#10'int tiny(void);'#10'#define CALL tiny()'#10);
  for K := 1 to 3 do begin
    Text := '#include "tiny.h"'#10;
    if K = 1 then Text := Text + 'int tiny(void) { return 1; }'#10;
    for I := 1 to 100 do Text := Text + Format('int via_%d(void) { return CALL; }'#10, [100 * K + I]);
    Put(Root + 'part' + IntToStr(K) + '.c', Text);
  end;
  Compile(Root, '.c', ['part1', 'part2', 'part3']);
  R := NewRunner(Root);
  try
    R.Measure := True;
    R.Open(Root + 'part1.c');
    At := PlaceOf(Root + 'part1.c', 1, 4);
    T := GetTickCount64 + 60000;
    while (ReferenceCount(R, At) < 302) and (GetTickCount64 < T) do;
    C := CheckSize(R, At, 'tiny', TArray<String>.Create(Root + 'tiny.h', Root + 'part1.c', Root + 'part2.c', Root + 'part3.c'), Bound);
    WriteLn(Format('size behind a macro: text %d, references %d in %d bytes, %s', [C.TextHits, C.References, C.CheckBytes, C.Why]));
    Check((C.TextHits < 10) and (C.References >= 300) and (C.Verdict = svTooMany), 'references find what the text does not show');
  finally Finish(R) end;
end;

{ Discovery }

procedure ShowGaps(D: TDiscovery);
var K: TGapKind; G: TGap; N: Integer; First: String;
begin
  for K := Low(TGapKind) to High(TGapKind) do begin
    N := 0;
    for G in D.Gaps do if G.Kind = K then begin
      if N = 0 then First := Trim(ExtractFileName(G.Path) + ' ' + G.Detail);
      Inc(N);
    end;
    if N > 0 then WriteLn(Format('  gap: %s, %d, first: %s', [GapName[K], N, First]));
  end;
end;

type
  TStopper = class
    Runner: TMethodRunner;
    Left: Integer;
    procedure Answered(const Method: String);
  end;

procedure TStopper.Answered(const Method: String);
begin
  Dec(Left);
  if Left = 0 then Runner.Stop := True;
end;

procedure TestDiscovery;
var R: TMethodRunner; D: TDiscovery; Files: TArray<String>; Calls: TJSONObject; Root, Kind, Text, Key: String; C: TFoundCall;
  Found, Missed: TStringList; I, Agreed, Before: Integer; Since: QWord; Stopper: TStopper; F: String; G: TGap; Method: String; L: TScanLimits; Items: TReplyItems;
begin
  // Callers through candidate files.
  Files := CandidateFiles(0);
  Root := ExtractFilePath(Files[0]);
  Calls := Data.Arrays['candidates'].Objects[0].Objects['calls'];
  Found := TStringList.Create;
  Missed := TStringList.Create;
  R := NewRunner(Root);
  try
    R.Open(Files[0]);
    WaitKnown(R, Files[2], Files[0]);
    D := TDiscovery.Create(R, PlaceOf(Files[0], 0, 4));
    try
      D.Outward;
      Check((D.FocusName = 'hub') and (D.Calls.Count = 0), 'focus');
      D.SearchCallers(Files, TScanLimits.Standard);
      D.Finish;
      Agreed := 0;
      for C in D.Callers do begin
        Found.Add(ExtractFileName(C.Site.Path));
        if C.Agreed then Inc(Agreed);
        Kind := Calls.Get(ExtractFileName(C.Site.Path), 'none');
        Check((Kind <> 'none') and C.Agreed or (Kind = 'none') and not C.Agreed, 'only real callers agree: ' + C.Site.Text);
      end;
      for I := 0 to Calls.Count - 1 do
        if Found.IndexOf(Calls.Names[I]) < 0 then begin
          Kind := Calls.Items[I].AsString;
          Missed.Values[Kind] := IntToStr(StrToIntDef(Missed.Values[Kind], 0) + 1);
        end;
      Missed.Sort;
      WriteLn(Format('discovery in 1000 files: %d files asked, %d requests, %d callers reported, %d agreed, missed %s',
        [Length(D.Files), R.Asked, D.Callers.Count, Agreed, StringReplace(Trim(Missed.Text), LineEnding, ' ', [rfReplaceAll])]));
      ShowGaps(D);
      Check((Agreed = 15) and (StringReplace(Trim(Missed.Text), LineEnding, ' ', [rfReplaceAll]) = 'reexport_alias=5 reexport=5'), 'callers by kind');
      Check(D.HasGap(gpOtherNames) and D.HasGap(gpModuleLevel) and D.HasGap(gpFileUnexplained), 'what was not found is said');
    finally D.Free end;

    // Stopping lets the request that was sent finish.
    D := TDiscovery.Create(R, PlaceOf(Files[0], 0, 4));
    Stopper := TStopper.Create;
    try
      Stopper.Runner := R;
      Stopper.Left := 6;
      R.OnAnswer := Stopper.Answered;
      Before := R.Asked;
      D.Outward;
      D.SearchCallers(Files, TScanLimits.Standard);
      D.Finish;
      Check((R.Asked = Before + 6) and D.HasGap(gpStopped), 'nothing is sent after a stop');
      Check(R.Broker.Stats.Outcomes[goCancelled] = 0, 'and nothing is cancelled');
    finally
      R.OnAnswer := nil;
      R.Stop := False;
      Stopper.Free;
      D.Free;
    end;
    D := TDiscovery.Create(R, PlaceOf(Files[0], 0, 4));
    try
      D.MaxRequests := 10;
      Before := R.Asked;
      D.Outward;
      D.SearchCallers(Files, TScanLimits.Standard);
      Check((R.Asked - Before <= 10) and D.HasGap(gpRequestLimit), 'request limit');
    finally D.Free end;
    D := TDiscovery.Create(R, PlaceOf(Files[0], 0, 4));
    try
      D.Outward;
      D.Finish;
      Check(D.HasGap(gpCallersNotSearched) and D.HasGap(gpIndirect) and (D.Gaps.Count = 2), 'callers that nobody asked for are never silent');
      L := TScanLimits.Standard;
      L.Files := 1;
      D.SearchCallers(Files, L);
      Found.Clear;
      for G in D.Gaps do if G.Kind = gpFileNotRead then Found.Add(G.Path);
      Check(Found.Count = Length(Files) - 1, 'each file not read is named');
    finally D.Free end;
  finally Finish(R) end;

  // Nested functions, class bodies, module level.
  Root := Work + 'nested\';
  Put(Root + 'provider.py', 'def hub(): return 1'#10);
  Text := 'import provider'#10'from provider import hub as local'#10'provider.hub()'#10'class C:'#10'    x = provider.hub()'#10 +
    '    def f(self): return provider.hub()'#10'def outer():'#10'    def inner():'#10'        return provider.hub()'#10 +
    '    a = lambda: local()'#10'    return inner()'#10;
  Put(Root + 'main.py', Text);
  R := NewRunner(Root);
  try
    R.Open(Root + 'main.py');
    D := TDiscovery.Create(R, PlaceIn(Root + 'main.py', Text, 'outer'));
    try
      D.Outward;
      D.Finish;
      Found.Clear;
      for C in D.Calls do Found.Add(Format('%s>%s@%d', [C.Owner, C.TargetName, C.Site.Line]));
      Found.Sort;
      Key := StringReplace(Trim(Found.Text), LineEnding, ' ', [rfReplaceAll]);
      WriteLn('nested: ', Key);
      Check(Key = 'inner>hub@8 outer>hub@9 outer>inner@10', 'a call belongs to the innermost function: ' + Key);
      for C in D.Calls do Check(C.Agreed, 'definition agrees at ' + C.Site.Text);
      Check(D.HasGap(gpCallersNotSearched), 'callers not searched');
    finally D.Free end;
    R.Open(Root + 'provider.py');
    D := TDiscovery.Create(R, PlaceOf(Root + 'provider.py', 0, 4));
    try
      D.Outward;
      D.SearchCallers(TArray<String>.Create(Root + 'main.py', Root + 'provider.py'), TScanLimits.Standard);
      D.Finish;
      Found.Clear;
      for C in D.Callers do Found.Add(Format('%s@%d', [C.Owner, C.Site.Line]));
      Found.Sort;
      Key := StringReplace(Trim(Found.Text), LineEnding, ' ', [rfReplaceAll]);
      WriteLn('callers in one file: ', Key, ', lines 2 and 4 are outside functions and missed');
      Check((Key = 'f@5 inner@8 outer@9') and D.HasGap(gpModuleLevel), 'callers with their innermost owner, module level missed: ' + Key);
    finally D.Free end;

    // What the graph must not send to Pyright.
    for Method in TArray<String>.Create(ReferencesMethod, IncomingMethod) do begin
      R.Uncapped := True;
      Before := R.Asked;
      Check((R.Ask(Method, PositionParams(PlaceOf(Root + 'provider.py', 0, 4), ',"context":{"includeDeclaration":true}'), Root + 'provider.py').Outcome = goUnsupported) and
        (R.Asked = Before), Method + ' is refused');
      R.Uncapped := False;
    end;
    // Closed files only below the size limit and only while idle.
    R.Close(Root + 'main.py');
    R.Closed.Bytes := Length(Text) - 1;
    Before := R.Asked;
    Check(not R.Outline(Root + 'main.py', Root + 'provider.py', F, Items) and (R.Asked = Before) and (Pos('over the limit', F) > 0), 'size limit: ' + F);
    R.Closed.Bytes := Length(Text);
    Check(R.Outline(Root + 'main.py', Root + 'provider.py', F, Items) and (R.Asked = Before + 1), 'below the limit: ' + F);
    // An explicit request does not end while the user is active, it waits.
    R.Closed.IdleMs := 3000;
    NoteLspActivity;
    Since := GetTickCount64;
    Check(R.Outline(Root + 'main.py', Root + 'provider.py', F, Items) and (R.Asked = Before + 2), 'answered once the user is idle: ' + F);
    Since := GetTickCount64 - Since;
    Check((Since >= 2900) and (Since < 20000), Format('not while the user is active: %d ms', [Since]));
  finally
    Finish(R);
    Found.Free;
    Missed.Free;
  end;
end;

procedure TestNativeDiscovery;
var R: TMethodRunner; D: TDiscovery; Name, Provider: String; Callers: TJSONArray; I, Before: Integer; Want, Got: TStringList; C: TFoundCall;
begin
  Name := '40/c';
  Provider := MatrixRoot(Name) + '\provider.c';
  Want := TStringList.Create;
  Got := TStringList.Create;
  R := NewRunner(MatrixRoot(Name));
  try
    R.Open(EntryOf(Name));
    WaitIndex(R, Name);
    D := TDiscovery.Create(R, TargetPlace(Name, 'hub_10', 'call'));
    try
      D.Outward;
      Check((D.Calls.Count = 1) and D.Calls[0].Agreed and (D.Calls[0].Owner = 'call_hub_10_0') and
        D.Calls[0].Target.Same(TargetPlace(Name, 'hub_10', 'definition')), 'outgoing call in C');
      D.SearchCallers(TArray<String>.Create(FilesOf(Name)[0]), TScanLimits.Standard);
      D.Finish;
      Check(D.Callers.Count = 0, 'no callers of a caller');
    finally D.Free end;
    R.Open(Provider);
    D := TDiscovery.Create(R, TargetPlace(Name, 'hub_10', 'definition'));
    try
      D.Outward;
      Before := R.Asked;
      D.SizedCallers(FilesOf(Name), TSizeBound.Standard);
      D.Finish;
      Callers := Project(Name).Objects['targets'].Objects['hub_10'].Arrays['callers'];
      for I := 0 to Callers.Count - 1 do Want.Add(Format('%s@%s:%d:%d', [Callers.Arrays[I].Strings[3], Callers.Arrays[I].Strings[0], Callers.Arrays[I].Integers[1], Callers.Arrays[I].Integers[2]]));
      for C in D.Callers do begin
        Got.Add(C.Owner + '@' + C.Site.Text);
        Check(not C.Agreed, 'one answer agrees with nothing');
      end;
      Want.Sort;
      Got.Sort;
      WriteLn(Format('callers in C: %d of %d with %d requests', [Got.Count, Want.Count, R.Asked - Before]));
      ShowGaps(D);
      Check(Got.Text = Want.Text, 'callers of hub_10');
      Check(not D.HasGap(gpCallersNotSearched), 'the callers were asked for');
      // clangd cannot say more about a chosen file that is not open.
      D.Callers.Clear;
      D.SearchCallers(TArray<String>.Create(MatrixRoot(Name) + '\client_0000.c'), TScanLimits.Standard);
      Check((D.Callers.Count = 0) and D.HasGap(gpFileNotRead), 'closed C file is reported as not read');
    finally D.Free end;
    D := TDiscovery.Create(R, TargetPlace(Name, 'hub_1300', 'definition'));
    try
      D.Outward;
      Before := R.Asked;
      D.SizedCallers(FilesOf(Name), TSizeBound.Standard);
      D.Finish;
      ShowGaps(D);
      Check((D.Callers.Count = 0) and D.HasGap(gpTooManyCallers) and (R.Asked = Before), 'a hub is refused, and said so');
    finally D.Free end;
  finally
    Finish(R);
    Want.Free;
    Got.Free;
  end;
end;

{ Pyright puts off its analysis while requests keep coming }

procedure TestPace;
var R: TMethodRunner; Entry: String; S: TLspSession; T: QWord; Asked: Integer; At: TPlace; A: TAnswer;
begin
  Entry := EntryOf('40/python');
  At := TargetPlace('40/python', 'hub_10', 'call');
  R := NewRunner(MatrixRoot('40/python'));
  try
    S := R.Open(Entry);
    WaitKnown(R, MatrixRoot('40/python') + '\client_0000.py', Entry);
    Pause(R, 1000);
    Check(S.Diagnostics(Entry) = nil, 'no diagnostics at first');
    R.Edit(Entry, TFile.ReadAllText(Entry) + 'wrong: int = "text"'#10);
    Asked := R.Asked;
    T := GetTickCount64 + 4000;
    while GetTickCount64 < T do begin
      A := R.Ask(DefinitionMethod, PositionParams(At), Entry);
      Check(A.Outcome = goAnswered, 'definition ' + OutcomeText[A.Outcome]);
    end;
    Asked := R.Asked - Asked;
    Check(S.Diagnostics(Entry) = nil, 'definitions without a pause hold back all diagnostics');
    T := GetTickCount64;
    while (S.Diagnostics(Entry) = nil) and (GetTickCount64 - T < 20000) do R.Pump;
    Check(Length(S.Diagnostics(Entry)) = 1, 'diagnostics come once the requests pause');
    WriteLn(Format('pace: no diagnostics during 4 s of %d definition requests, then after %d ms', [Asked, GetTickCount64 - T]));
  finally Finish(R) end;
end;

{ An unsaved header }

procedure TestHeader;
const
  Header = '#pragma once'#10'int pick(long);'#10;
  Edited = '#pragma once'#10'int pick(long);'#10'int pick(int);'#10;
  Source = '#include "pick.h"'#10'int run() { return pick(1); }'#10;
var R: TMethodRunner; Root, Main, Other: String; D: TDiscovery; C: TFoundCall; Old, New: TPlace; T: QWord; I: Integer; Wrong: Boolean;

  procedure Discover;
  begin
    D := TDiscovery.Create(R, PlaceOf(Main, 1, 4));
    D.Outward;
    D.Finish;
    Check(D.Calls.Count = 1, 'one call');
    C := D.Calls[0];
  end;

  function Raw(const Path: String): TPlace;
  var A: TAnswer;
  begin
    A := R.Ask(DefinitionMethod, PositionParams(PlaceIn(Path, R.TextOf(Path), 'pick(')), Path);
    Result := ReadItems(A)[0].At;
  end;

begin
  Root := Work + 'header\';
  Main := Root + 'main.cpp';
  Other := Root + 'other.cpp';
  Put(Root + 'pick.h', Header);
  Put(Main, Source);
  Put(Other, '#include "pick.h"'#10'int other() { return pick(1); }'#10);
  Compile(Root, '.cpp', ['main', 'other']);
  Old := PlaceOf(Root + 'pick.h', 1, 4);
  New := PlaceOf(Root + 'pick.h', 2, 4);
  R := NewRunner(Root);
  try
    R.Open(Main);
    R.Open(Other);
    R.Open(Root + 'pick.h');
    Discover;
    Check(C.Agreed and C.Target.Same(Old), 'saved header');
    D.Free;
    R.Edit(Root + 'pick.h', Edited);
    // Also after the source changes, so this is not a matter of waiting.
    for I := 1 to 3 do begin
      R.Edit(Main, Source + StringOfChar('/', 2 * I) + #10);
      T := GetTickCount64 + 700;
      while GetTickCount64 < T do R.Pump;
      Discover;
      Wrong := C.Target.Same(Old) and Raw(Main).Same(Old);
      Check(Wrong, 'both answers name the old function');
      Check(not C.Agreed and D.HasGap(gpUnsavedHeader), 'so an unsaved header blocks agreement');
      D.Free;
    end;
    WriteLn('unsaved header: outgoing calls and definition agree on ', Old.Text, ', right would be ', New.Text);
    Put(Root + 'pick.h', Edited);
    R.Manager.Find(Root + 'pick.h').DocumentSaved(Root + 'pick.h');
    T := GetTickCount64 + 20000;
    I := 0;
    repeat
      Inc(I);
      R.Edit(Main, Source + StringOfChar('/', 2 + I mod 5) + #10);
      Discover;
      if C.Target.Same(New) or (GetTickCount64 > T) then Break;
      D.Free;
    until False;
    Check(C.Agreed and C.Target.Same(New) and not D.HasGap(gpUnsavedHeader), 'after saving, both name the new function');
    D.Free;
    Check(Raw(Other).Same(New), 'the other open translation unit sees the saved header');
  finally Finish(R) end;
end;

{$IFNDEF NO_LIVE_SCENARIOS}
{ The records for the live runs, each asked twice in a project like the bench's }

procedure TestLive;
var Kind, Header, Body, Use, Args, Uri: String; F: TLiveFixture; R: TMethodRunner; S: TLiveScenario; I, N, Attempt: Integer;
  Names: TArray<String>; A: TAnswer; O: TJSONObject; Facts: TReplyFacts; Uris: TStringList; At: TPlace; T: QWord; Origin: TGraphOrigin; Path: String;
begin
  Uris := TStringList.Create;
  Uris.Sorted := True;
  Uris.Duplicates := dupIgnore;
  for Kind in TArray<String>.Create('c', 'cpp', 'py') do begin
    F := Default(TLiveFixture);
    F.Kind := Kind;
    F.Indexed := Kind <> 'py';
    F.Root := Work + 'live-' + Kind + '\';
    F.Ext := '.' + Kind;
    F.MainFile := F.Root + 'main' + F.Ext;
    F.OtherFile := F.Root + IfThen(Kind = 'py', 'shapes.py', 'shapes.h');
    if Kind = 'py' then begin
      Header := 'class Shape:'#10'    width = 2'#10'    height = 3'#10'    def mix(self, n): return n'#10'    def area(self): return self.width * self.height'#10'# ';
      Body := 'from shapes import Shape'#10;
      Use := 'def use_%d(s: Shape): return s.area() + s.area()'#10;
    end else begin
      Body := '#include "shapes.h"'#10;
      if Kind = 'c' then begin
        Header := '#pragma once'#10'struct Shape { int width, height; };'#10#10'int area(struct Shape s);'#10'// ';
        Use := 'int use_%d(struct Shape s) { return area(s) + area(s); }'#10;
      end else begin
        Header := '#pragma once'#10'struct Shape {'#10'    int width, height;'#10'    int area() const { return width * height; }'#10'};'#10'// ';
        Use := 'int use_%d(Shape s) { return s.area() + s.area(); }'#10;
      end;
    end;
    Put(F.OtherFile, Header);
    Names := TArray<String>.Create('main');
    for I := -1 to 39 do begin
      Args := Body;
      for N := 0 to 24 do Args := Args + Format(Use, [100 * (I + 1) + N]);
      if I < 0 then Put(F.MainFile, Args)
      else begin
        SetLength(Names, Length(Names) + 1);
        Names[High(Names)] := 'unit' + IntToStr(I);
        Put(F.Root + Names[High(Names)] + F.Ext, Args);
      end;
    end;
    F.Uri := '"textDocument":{"uri":"' + PathToUri(F.MainFile) + '"}';
    for S in LiveScenarios do
      if S.OnlyNamed and ScenarioFits(S, Kind) and Assigned(S.Prepare) then S.Prepare(F);
    if Kind <> 'py' then Compile(F.Root, F.Ext, Names);
    At := PlaceIn(F.MainFile, TFile.ReadAllText(F.MainFile), 'area(');
    F.At := Format('"position":{"line":%d,"character":%d}', [At.Line, At.Col]);
    R := NewRunner(F.Root);
    try
      R.Measure := True;
      R.Uncapped := True;
      R.Open(F.OtherFile);
      R.Open(F.MainFile);
      if Kind = 'py' then WaitKnown(R, F.Root + 'unit0.py', F.MainFile)
      else begin
        T := GetTickCount64 + 60000;
        while (ReferenceCount(R, PlaceOf(F.OtherFile, 1, 4)) < 152) and (GetTickCount64 < T) do;
      end;
      for S in LiveScenarios do begin
        if not S.OnlyNamed or not ScenarioFits(S, Kind) then Continue;
        for Attempt := 1 to 2 do begin
          if Assigned(S.ItemAt) then Args := S.ItemAt(F) else Args := '{' + F.Uri + ',' + F.At + '}';
          A := R.Ask(PrepareMethod, Args, F.MainFile);
          Check(Length(A.Items) = 1, S.Name + ' item');
          F.Item := A.Items[0];
          Origin := A.Origin;
          A := R.Ask(S.Method, S.Params(F, Attempt), F.MainFile, Origin);
          Check(A.Outcome = goAnswered, S.Name + ' ' + Kind + ' ' + OutcomeText[A.Outcome] + ' ' + A.Error);
          Facts := Default(TReplyFacts);
          Facts.Kind := Kind;
          Facts.Indexed := F.Indexed;
          Facts.Items := A.Seen;
          Facts.Bytes := A.Bytes;
          Uris.Clear;
          for Uri in A.Items do begin
            O := GetJSON(Uri) as TJSONObject;
            try
              for Path in SplitString(S.Place, '|') do
                if (Path <> '') and (O.FindPath(Path) <> nil) then Uris.Add(O.FindPath(Path).AsString);
              if Assigned(S.ItemOk) then Check(S.ItemOk(O), S.Name + ' ' + Kind + ' item ' + Uri);
            finally O.Free end;
          end;
          Facts.Files := Uris.Count;
          Check(S.Check(Facts), Format('%s %s: %d items, %d files, %d bytes', [S.Name, Kind, Facts.Items, Facts.Files, Facts.Bytes]));
          if Attempt = 1 then WriteLn(Format('live %s %s: %d items, %d files, %d bytes', [Kind, S.Name, Facts.Items, Facts.Files, Facts.Bytes]));
        end;
      end;
    finally Finish(R) end;
  end;
  Uris.Free;
end;
{$ENDIF}

type TPart = record Name: String; Run: procedure end;
const Parts: array[0..{$IFDEF NO_LIVE_SCENARIOS}20{$ELSE}21{$ENDIF}] of TPart = (
  (Name: 'scan'; Run: TestScan), (Name: 'checkers'; Run: TestCheckers), (Name: 'size'; Run: TestSize),
  (Name: 'python'; Run: TestPythonUnits), (Name: 'native'; Run: TestNativeUnits), (Name: 'discovery'; Run: TestDiscovery),
  (Name: 'callers'; Run: TestNativeDiscovery), (Name: 'header'; Run: TestHeader), (Name: 'pace'; Run: TestPace),
  (Name: 'disk'; Run: TestDisk), (Name: 'semantics-c'; Run: TestC), (Name: 'semantics-cpp'; Run: TestCpp), (Name: 'semantics-py'; Run: TestPython),
  (Name: 'attack-c'; Run: TestAttackC), (Name: 'attack-cpp'; Run: TestAttackCpp), (Name: 'attack-py'; Run: TestAttackPython),
  (Name: 'blind-c'; Run: TestBlindC), (Name: 'blind-cpp'; Run: TestBlindCpp), (Name: 'blind-py'; Run: TestBlindPython), (Name: 'blind-variant'; Run: TestBlindVariant),
  (Name: 'spoiled'; Run: TestSpoiled)
  {$IFNDEF NO_LIVE_SCENARIOS}, (Name: 'live'; Run: TestLive){$ENDIF});

var I, Before, Ran: Integer; Only: String; T: QWord; Failed: Boolean;
begin
  Matrix := IncludeTrailingPathDelimiter(ExpandFileName(ParamStr(1)));
  Only := ParamStr(2);
  Work := ExtractFilePath(ParamStr(0)) + 'fixtures\';
  ForceDirectories(Work);
  SemanticTests.Check := Check;
  FixtureFolder := ExpandFileName('tests\lazarus\semantics\');
  WorkFolder := Work;
  DefaultFormatSettings.DecimalSeparator := '.';
  Application.Initialize;
  Data := GetJSON(TFile.ReadAllText(Matrix + 'matrix.json')) as TJSONObject;
  Failed := False;
  Ran := 0;
  for I := 0 to High(Parts) do begin
    if (Only <> '') and (Pos(',' + Parts[I].Name + ',', ',' + Only + ',') = 0) then Continue;
    Inc(Ran);
    Before := Checks;
    T := GetTickCount64;
    try
      Parts[I].Run();
      WriteLn(Format('PASS %s %d checks, %d ms', [Parts[I].Name, Checks - Before, GetTickCount64 - T]));
    except
      on E: Exception do begin
        Failed := True;
        WriteLn(Parts[I].Name, ': ', E.Message);
        DumpExceptionBackTrace(Output);
      end;
    end;
    Flush(Output);
  end;
  Data.Free;
  if Failed or (Ran = 0) then Halt(1);
  WriteLn(Checks, ' method checks passed');
end.
