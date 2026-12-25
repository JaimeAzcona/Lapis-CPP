// SPDX-License-Identifier: GPL-2.0-or-later
// M8.3a review, findings on Find References with the pinned real servers: I1
// with Pyright and I8 with clangd. Skipped where a server is not installed.
unit ReferenceTests;

{$mode delphi}{$H+}{$modeswitch nestedprocvars}

interface

procedure TestPyright;
procedure TestClangd;
// What the editor says about a list of uses that is not complete.
procedure TestNotes;

implementation

uses Windows, SysUtils, Classes, LspSession, LspManager, PyrightSupport, ClangdSupport, TransportKit;

var Node, Script, ClangdExe: String;

// The program lies in third_party\out\<name> of its worktree.
function Root: String;
begin
  Result := ExpandFileName(ExtractFilePath(ParamStr(0)) + '..\..\..\');
end;

function FirstFolder(const Pattern: String): String;
var F: TSearchRec;
begin
  Result := '';
  if FindFirst(Pattern, faDirectory, F) = 0 then Result := ExtractFilePath(Pattern) + F.Name;
  SysUtils.FindClose(F);
end;

type
  TRealPyright = class(TPyright)
    constructor Create; override;
  end;
  TRealClangd = class(TClangd)
    constructor Create; override;
  end;

constructor TRealPyright.Create;
begin
  inherited;
  ServerPath := Node;
  ScriptPath := Script;
end;

constructor TRealClangd.Create;
begin
  inherited;
  ServerPath := ClangdExe;
  BackgroundIndex := True;
end;

type
  // One References command and what became of it.
  TSearch = class
    Session: TLspSession;
    Host: THost;
    Id, Calls, Count: Integer;
    Files: TStringList;
    Error: String;
    constructor Create(AHost: THost; ASession: TLspSession);
    destructor Destroy; override;
    procedure Got(const List: TLspLocations; const Problem: String);
    function Ask(const FileName: String; Line, Char: Integer): Boolean;
    function Ended: Boolean;
  end;

constructor TSearch.Create(AHost: THost; ASession: TLspSession);
begin
  Host := AHost;
  Session := ASession;
  Files := TStringList.Create;
  Files.Sorted := True;
  Files.Duplicates := dupIgnore;
end;

destructor TSearch.Destroy;
begin
  Files.Free;
  inherited;
end;

procedure TSearch.Got(const List: TLspLocations; const Problem: String);
var L: TLspLocation;
begin
  Inc(Calls);
  Count := Length(List);
  Error := Problem;
  for L in List do Files.Add(ExtractFileName(L.FileName));
end;

function TSearch.Ask(const FileName: String; Line, Char: Integer): Boolean;
begin
  Files.Clear;
  Calls := 0;
  Id := 0;
  Result := Session.References(FileName, Line, Char, Got, @Id);
end;

function TSearch.Ended: Boolean;
begin
  Result := (Id <> 0) and Host.Ended.ContainsKey(Id);
end;

function Bound(H: THost; const Name, Text: String; Kind: TLspSessionClass): TLspSession;
begin
  H.Texts.AddOrSetValue(LowerCase(Name), Text);
  Result := H.Manager.Bind(Files + Name, ExcludeTrailingPathDelimiter(Files), Kind);
end;

procedure Store(const Name, Text: String);
var S: TFileStream;
begin
  S := TFileStream.Create(Files + Name, fmCreate);
  try S.WriteBuffer(Text[1], Length(Text)) finally S.Free end;
end;

// Asks until the session accepts the command and it has ended.
function Search(S: TSearch; const FileName: String; Line, Char: Integer; Ms: Integer): Boolean;
var T: QWord;
  function Over: Boolean; begin Result := S.Ended end;
begin
  T := GetTickCount64 + QWord(Ms);
  while not S.Ask(FileName, Line, Char) do begin
    if GetTickCount64 >= T then Exit(False);
    PumpFor(50);
  end;
  Result := Await(Over, Integer(T - GetTickCount64));
end;

{ I1 }

procedure TestPyright;
const Uses1 = 400; Rounds = 8;
var H: THost; S: TLspSession; Last: TSearch; All: array[1..Rounds] of TSearch; I, J, Wrong: Integer; Text, Main: String; B: TStringBuilder;
    Id: Integer; T: QWord;
  function Ready: Boolean; begin Result := S.State = csReady end;
  function Free: Boolean; begin Result := S.Pending = 0 end;
  function Defined: Boolean; begin Result := H.Ended.ContainsKey(Id) end;
begin
  Node := FirstFolder(Root + 'third_party\out\python-tools-1.1.414-24.24.0\stage-*') + '\Tools\Python\';
  Script := Node + 'package\langserver.index.js';
  Node := Node + 'node.exe';
  if not FileExists(Node) or not FileExists(Script) then begin
    Skip('the pinned Pyright 1.1.414 is not in third_party\out');
    Exit;
  end;
  B := TStringBuilder.Create;
  try
    B.Append('def target(value: int) -> int:'#10'    return value'#10#10);
    // Something to check for some seconds.
    for I := 1 to 3000 do
      B.Append(Format('def f%d(a: int, b: str) -> dict[str, list[int]]:'#10'    r = {b: [a, %d, len(b)]}'#10 +
        '    for k, v in r.items():'#10'        v.append(sum(v) + len(k))'#10'    return r'#10#10, [I, I]));
    for I := 1 to Uses1 do B.Append(Format('x%d = target(%d)'#10, [I, I]));
    Text := B.ToString;
  finally B.Free end;
  Store('main.py', Text);
  Main := Files + 'main.py';
  FillChar(All, SizeOf(All), 0);
  Last := nil;
  H := THost.Create;
  try
    S := Bound(H, 'main.py', Text, TRealPyright);
    Must(not S.SideAllowed('textDocument/references'), 'the graph may not send references to this Pyright');
    Keep(S.SideAllowed('textDocument/documentSymbol'), 'it may send other methods');
    Keep(Await(Ready, 30000), 'Pyright is ready');

    Last := TSearch.Create(H, S);
    Keep(Search(Last, Main, 1, 5, 120000) and (Last.Error = '') and (Last.Count = Uses1 + 1),
      Format('a search that nobody cancels finds all, %d of %d uses', [Last.Count, Uses1 + 1]));
    Text := Text + 'y0 = target(0)'#10;
    H.Edit('main.py', Text);

    // Find References, Esc, Find References, Esc, while the server is busy with the file.
    for I := 1 to Rounds do begin
      All[I] := TSearch.Create(H, S);
      All[I].Ask(Main, 1, 5);
      if I mod 2 = 0 then PumpFor(60);
      if All[I].Id <> 0 then S.Cancel(All[I].Id);
      if I mod 2 = 1 then PumpFor(60);
    end;
    T := GetTickCount64;
    Keep(Search(Last, Main, 1, 5, 120000), 'the next Find References ends');
    Say(Format('it took %d ms, %d uses, error "%s"', [GetTickCount64 - T, Last.Count, Last.Error]));
    Must((Last.Calls = 1) and (Last.Error = '') and (Last.Count = Uses1 + 2), 'cancelled searches do not break Find References, with every use');
    Wrong := 0;
    J := 0;
    for I := 1 to Rounds do begin
      if All[I].Id = 0 then Continue;
      Inc(J);
      if (All[I].Calls <> 0) or not All[I].Ended or (H.Ended[All[I].Id] <> loCancelled) then Inc(Wrong);
    end;
    Keep((J > 0) and (Wrong = 0) and (H.Twice = 0), Format('%d cancelled searches ended at once as cancelled and never delivered', [J]));

    // Once more with a server that has just got new text.
    H.Edit('main.py', Text + 'y = target(0)'#10);
    All[1].Ask(Main, 1, 5);
    S.Cancel(All[1].Id);
    All[1].Ask(Main, 1, 5);
    S.Cancel(All[1].Id);
    Keep(Search(Last, Main, 1, 5, 120000), 'so does one after an edit');
    Say(Format('%d uses, error "%s"', [Last.Count, Last.Error]));
    Must((Last.Calls = 1) and (Last.Error = '') and (Last.Count = Uses1 + 3), 'and it finds the new use');

    Id := 0;
    H.Answers := 0;
    Keep(S.FindDefinition(Main, 18005, 8, False, H.Located, @Id) and Await(Defined, 60000) and (H.Answers = 1), 'other commands work');
    Keep(Await(Free, 60000) and (H.Twice = 0) and (S.State = csReady), 'nothing stays pending, and the server is the same');

    // Closing the file with an abandoned search under way.
    All[2].Ask(Main, 1, 5);
    S.Cancel(All[2].Id);
    I := H.Ended.Count;
    H.Manager.Close(Main);
    PumpFor(500);
    Keep((All[2].Calls = 0) and (H.Twice = 0) and (H.Ended.Count = I), 'closing the file afterwards calls nobody');
  finally
    H.Free;
    Last.Free;
    for I := 1 to Rounds do All[I].Free;
  end;
end;

{ I8 }

procedure TestClangd;
const
  Sources = 12;
  Names: array[0..3] of String = ('rare', 'some', 'common', 'many');
  Each: array[0..3] of Integer = (1, 40, 150, 2500); // uses in each file
var H: THost; S: TLspSession; Q: TSearch; I, J, K, Whole, Seen: Integer; B: TStringBuilder; Base: String; T: QWord; Note: String;
  function Ready: Boolean; begin Result := S.State = csReady end;
begin
  ClangdExe := Root + 'third_party\toolchains\llvm-mingw\bin\clangd.exe';
  if not FileExists(ClangdExe) then begin
    Skip('clangd is not in third_party\toolchains');
    Exit;
  end;
  // The search counts the declaration in the header as well.
  Store('shared.h', '#pragma once'#10'extern int rare;'#10'extern int some;'#10'extern int common;'#10'extern int many;'#10);
  B := TStringBuilder.Create;
  try
    B.Append('[');
    Base := StringReplace(Files, '\', '/', [rfReplaceAll]);
    for I := 0 to Sources - 1 do begin
      if I > 0 then B.Append(',');
      B.Append(Format('{"directory":"%s","command":"clang++ -std=c++17 -c f%d.cpp","file":"%sf%d.cpp"}'#10, [Base, I, Base, I]));
    end;
    B.Append(']');
    Store('compile_commands.json', B.ToString);
    for I := 0 to Sources - 1 do begin
      B.Clear;
      B.Append('#include "shared.h"'#10);
      for J := 0 to High(Names) do begin
        B.Append(Format('int %s%d() {'#10'  int s = 0;'#10, [Names[J], I]));
        for K := 1 to Each[J] do B.Append('  s += ' + Names[J] + ';'#10);
        B.Append('  return s;'#10'}'#10);
      end;
      Store(Format('f%d.cpp', [I]), B.ToString);
      if I = 0 then Note := B.ToString;
    end;
  finally B.Free end;

  Q := nil;
  H := THost.Create;
  try
    S := Bound(H, 'f0.cpp', Note, TRealClangd);
    Keep(Await(Ready, 20000), 'clangd is ready');
    Q := TSearch.Create(H, S);
    // The index is complete once it knows one use in each file, and clangd says so
    // a moment later. Until then the user is told that uses may be missing.
    T := GetTickCount64 + 120000;
    repeat
      if not Search(Q, Files + 'f0.cpp', 4, 8, 30000) then Break;
      if (Q.Count = Sources + 1) and (S.ReferencesScope = '') then Break;
      PumpFor(300);
    until GetTickCount64 > T;
    Keep((Q.Count = Sources + 1) and (Q.Files.Count = Sources + 1), Format('the index covers all files, %d uses in %d files', [Q.Count, Q.Files.Count]));
    Keep((S.ReferencesNote(Q.Count) = '') and (S.ReferencesScope = ''), 'a small complete result has no note');

    Seen := 2; // the first line of each function
    for J := 0 to High(Names) do begin
      // The first use of this name.
      Search(Q, Files + 'f0.cpp', Seen + 2, 8, 60000);
      Inc(Seen, Each[J] + 4);
      Whole := Sources * Each[J] + 1;
      Note := S.ReferencesNote(Q.Count);
      Say(Format('"%s": %d of %d uses, from %d of %d files, error "%s", note "%s"', [Names[J], Q.Count, Whole, Q.Files.Count, Sources + 1, Q.Error, Note]));
      case J of
        0: Keep((Q.Count = Whole) and (Note = ''), 'a few uses are complete, without a note');
        1: Keep(Q.Count = Whole, 'some hundred uses are complete');
      else
        // An error is no silent omission either.
        Must((Q.Count = Whole) or (Note <> '') or (Q.Error <> ''), Format('%d uses are complete, or the user is told', [Whole]));
      end;
    end;
    Keep((H.Twice = 0) and (S.State = csReady), 'every search ended once');
  finally
    H.Free;
    Q.Free;
  end;
end;

type
  TOpenSession = class(TLspSession);

// Ends the server as a crash does.
procedure End1(S: TLspSession);
var P: THandle;
begin
  P := OpenProcess(PROCESS_TERMINATE, False, TOpenSession(S).Client.ProcessId);
  TerminateProcess(P, 3);
  CloseHandle(P);
end;

type
  // Its first start fails for a reason that has nothing to do with the options.
  TFlakyClangd = class(TRealClangd)
    Starts: Integer;
    LastArguments: String;
  protected
    function Arguments: String; override;
  end;

function TFlakyClangd.Arguments: String;
begin
  Result := inherited;
  LastArguments := Result;
  Inc(Starts);
  if Starts = 1 then Result := Result + ' --an-option-that-nobody-knows';
end;

procedure TestNotes;
const
  Sources = 12;
  Names: array[0..1] of String = ('some', 'many');
var H: THost; S: TLspSession; Q: TSearch; I, J, K: Integer; B: TStringBuilder; Base, Mark, First, Note: String; T: QWord; Told: Boolean; Flaky: TFlakyClangd; Lease: Int64;
  function Ready: Boolean; begin Result := S.State = csReady end;
  function Indexed: Boolean; begin Result := (S as TClangd).IndexState = ixReady end;
  function Recovered: Boolean; begin Result := (S.State = csReady) and (S.Lease <> Lease) end;
  function Uses1(Name, Source: Integer): Integer;
  begin
    if Name = 0 then Result := 40 else if Source = 0 then Result := 300 else Result := 173;
  end;
  function Source(Index, Many: Integer): String;
  var J, K, N: Integer;
  begin
    B.Clear;
    B.Append('#include "shared.h"'#10);
    for J := 0 to 1 do begin
      B.Append(Format('int %s%d() {'#10'  int s = 0;'#10, [Names[J], Index]));
      if J = 0 then N := Uses1(0, Index) else N := Many;
      for K := 1 to N do B.Append('  s += ' + Names[J] + ';'#10);
      B.Append('  return s;'#10'}'#10);
    end;
    B.Append('// ' + Mark + #10); // no old index fits
    Result := B.ToString;
  end;
  // The index is there once it knows a use in each file.
  procedure Complete;
  begin
    T := GetTickCount64 + 120000;
    repeat
      if not Search(Q, Files + 'f0.cpp', 4, 8, 30000) then Break;
      if Q.Count = Sources * 40 + 1 then Break;
      if S.ReferencesScope = '' then Told := False;
      PumpFor(100);
    until GetTickCount64 > T;
    Keep(Q.Count = Sources * 40 + 1, Format('the index covers all files, %d uses', [Q.Count]));
  end;
begin
  ClangdExe := Root + 'third_party\toolchains\llvm-mingw\bin\clangd.exe';
  if not FileExists(ClangdExe) then begin
    Skip('clangd is not in third_party\toolchains');
    Exit;
  end;
  Mark := IntToStr(GetTickCount64);
  Store('shared.h', '#pragma once'#10'#include <map>'#10'extern int some;'#10'extern int many;'#10);
  B := TStringBuilder.Create;
  Q := nil;
  H := nil;
  try
    B.Append('[');
    Base := StringReplace(Files, '\', '/', [rfReplaceAll]);
    for I := 0 to Sources - 1 do begin
      if I > 0 then B.Append(',');
      B.Append(Format('{"directory":"%s","command":"clang++ -std=c++17 -c f%d.cpp","file":"%sf%d.cpp"}'#10, [Base, I, Base, I]));
    end;
    B.Append(']');
    Store('compile_commands.json', B.ToString);
    for I := 0 to Sources - 1 do begin
      First := Source(I, Uses1(1, I));
      Store(Format('f%d.cpp', [I]), First);
    end;
    J := 4 + 40 + 4; // the first use of the second name

    H := THost.Create;
    S := Bound(H, 'f0.cpp', Source(0, 300), TRealClangd);
    Keep(Await(Ready, 20000), 'clangd is ready');
    Q := TSearch.Create(H, S);
    Told := True;
    Complete;
    Must(Told, 'every list from before the index was complete says so');
    // The shards of an earlier run can hold all uses before clangd has read the files.
    Await(Indexed, 60000);
    Search(Q, Files + 'f0.cpp', 4, 8, 30000);
    Keep(S.ReferencesScope = '', 'then nothing is said: "' + S.ReferencesScope + '"');
    Search(Q, Files + 'f0.cpp', J, 8, 30000);
    Note := S.ReferencesNote(Q.Count);
    Keep(Pos('2000', Note) > 0, Format('%d of 2204 uses: "%s"', [Q.Count, Note]));
    for K := 1 to 2 do begin
      // Deleted, but clangd's index still has them and counts them.
      if K = 1 then I := 100 else I := 5;
      H.Edit('f0.cpp', Source(0, I));
      Search(Q, Files + 'f0.cpp', J, 8, 30000);
      Note := S.ReferencesNote(Q.Count);
      Must((Q.Count = 1904 + I) or (Note <> ''), Format('%d uses deleted here, %d of %d: "%s"', [300 - I, Q.Count, 1904 + I, Note]));
    end;
    FreeAndNil(Q);
    FreeAndNil(H);

    // A clangd that failed once by accident has no --limit-references then.
    H := THost.Create;
    S := Bound(H, 'f0.cpp', Source(0, 300), TFlakyClangd);
    Flaky := S as TFlakyClangd;
    Keep(Await(Ready, 20000) and (Flaky.Starts = 2) and (Pos('--limit-references', Flaky.LastArguments) = 0), 'a clangd whose first start failed is ready');
    Q := TSearch.Create(H, S);
    Complete;
    Note := S.ReferencesNote(Q.Count);
    Must(Note = '', Format('all %d uses, and nothing is missing: "%s"', [Q.Count, Note]));
    Search(Q, Files + 'f0.cpp', J, 8, 30000);
    Note := S.ReferencesNote(Q.Count);
    Must((Q.Count < 2204) and (Pos('1000', Note) > 0), Format('%d of 2204 uses, with the right limit: "%s"', [Q.Count, Note]));
    Lease := S.Lease;
    End1(S);
    Must(Await(Recovered, 20000) and (Pos('--limit-references', Flaky.LastArguments) > 0), 'the next start has the option again');
  finally
    H.Free;
    Q.Free;
    B.Free;
  end;
end;

end.
