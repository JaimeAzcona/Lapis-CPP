// Files that change while the engine works. SwapUse calls t, and a macro of an included file
// can make that other. A validated "t" is then false.
const
  Swap = 'int @{t}t() { return 1; }'#10'int @{o}other() { return 2; }'#10'#include "NAME"'#10'int @{c}c() { return @{>t<c}t(); }'#10;
  Plain = 'int t() { return 1; }'#10'int other() { return 2; }'#10'#include "NAME"'#10'int c() { return t(); }'#10;
  Harmless = '// nothing'#10;
  Harmful = '#define t other'#10;

type
  THack = class(TLspSession); // Client is protected

  THovers = class
    Count: Integer;
    procedure Got(const Text: String);
  end;

procedure THovers.Got(const Text: String); begin Inc(Count) end;

var Hovers: THovers;

procedure Expect(Ok: Boolean; const What: String);
begin
  if Ok then WriteLn('  ok ', What) else begin Inc(Bad); WriteLn('  WRONG ', What) end;
end;

function Begun(const Name, Header: String; const Source: String = Swap; const HeaderText: String = Harmless; OpenHeader: Boolean = False): TCase;
begin
  if (Only <> '') and (Pos(Only, 'live-' + Name) = 0) then Exit(nil);
  Inc(Cases);
  WriteLn('live-', Name);
  Result := TCase.Create('live-' + Name);
  Result.Add('a.cpp', StringReplace(Source, 'NAME', Header, []));
  Result.Add(Header, HeaderText, OpenHeader);
  Result.Start;
end;

procedure Ended(C: TCase);
begin
  C.Free;
  Flush(Output);
end;

procedure WriteFile(C: TCase; const FileName, Source: String);
begin
  TFile.WriteAllBytes(C.Root + FileName, BytesOf(Source));
end;

// Now t names other.
procedure NoFalse(C: TCase; const What: String);
begin
  Expect(C.D.Validated = 0, What + ': ' + C.Validated);
  if C.D.Validated > 0 then Inc(FalseUses);
end;

// The server and the editor agree about the text: a question about the last line.
procedure SameText_(C: TCase; Line, Column: Integer; const What: String);
var Before: Integer; T: QWord;
begin
  Before := Hovers.Count;
  C.Session.Hover(C.Paths[0], Line, Column, Hovers.Got);
  T := GetTickCount64 + 15000;
  while (Hovers.Count = Before) and (GetTickCount64 < T) do C.Tick;
  Expect(Hovers.Count = Before + 1, What + ', hover answers');
end;

procedure Changed(const Name, Header: String; Told: Boolean);
var C: TCase;
begin
  C := Begun(Name, Header);
  if C = nil then Exit;
  C.Analyze('c');
  Expect(C.D.Validated = 1, 'at first ' + C.Validated);
  WriteFile(C, Header, Harmful);
  if Told then LspFilesChanged(C.Root + Header);
  C.Rest(3000);
  NoFalse(C, 'after the change, without a new analysis');
  C.Analyze('c');
  NoFalse(C, 'analyzed again');
  C.Rest(4000);
  C.Analyze('c');
  NoFalse(C, 'and once more');
  WriteFile(C, Header, Harmless);
  if Told then LspFilesChanged(C.Root + Header);
  C.Rest(2000);
  C.Analyze('c');
  Expect(C.D.Validated = 1, 'harmless again ' + C.Validated);
  Ended(C);
end;

// Steps while the analysis that has to renew runs.
type TDisturbance = (dtEdit, dtSaveOther, dtKill, dtClose, dtHover, dtUnsavedOwn, dtHide, dtCancel, dtSaveOwn, dtSettings);

procedure Disturbed(What: TDisturbance; const Name: String; Delay: Integer);
var C: TCase; T: QWord; H: THandle; Now: String; I, Before, Version: Integer; Revision: Int64;
begin
  C := Begun(Name + IfThen(Delay < 0, '-after', '-') + IntToStr(Abs(Delay)), 'm.tbl');
  if C = nil then Exit;
  C.Analyze('c');
  Expect(C.D.Validated = 1, 'at first ' + C.Validated);
  Now := StringReplace(Plain, 'NAME', 'm.tbl', []);
  LspFilesChanged(C.Root + 'm.tbl');
  if What = dtUnsavedOwn then begin
    Now := Now + 'int more() { return c(); }'#10;
    C.Edit('a.cpp', Now);
  end;
  Revision := C.Session.DocumentRevision(C.Paths[0]);
  C.D.Analyze(C.Paths[0], 4, 5);
  Before := Hovers.Count;
  if What = dtHover then for I := 1 to 3 do C.Session.Hover(C.Paths[0], 4, 5, Hovers.Got);
  if Delay < 0 then begin // so long after the renewal itself
    T := GetTickCount64 + 20000;
    while (C.Session.DocumentRevision(C.Paths[0]) = Revision) and (GetTickCount64 < T) do C.Tick;
    Expect(C.Session.DocumentRevision(C.Paths[0]) <> Revision, 'given to the server again');
  end;
  C.Rest(Abs(Delay));
  case What of
    dtEdit: begin Now := '// one more line'#10 + Now; C.Edit('a.cpp', Now) end;
    dtSaveOther: begin WriteFile(C, 'm.tbl', Harmful); LspFilesChanged(C.Root + 'm.tbl') end;
    dtSaveOwn: C.Save('a.cpp');
    dtSettings: C.Session.SettingsChanged;
    dtKill: begin
      H := OpenProcess(PROCESS_TERMINATE, False, THack(C.Session).Client.ProcessId); // our own child
      TerminateProcess(H, 1);
      CloseHandle(H);
    end;
    dtClose: begin C.Session.DocumentClosed(C.Paths[0]); C.Paths := nil end;
    dtHide: begin C.D.Visible := False; C.Rest(1500); C.D.Visible := True end;
    dtCancel: begin C.D.Cancel; C.Rest(500); C.D.Resume end;
  end;
  C.Await(60);
  WriteLn('  ends with ', C.Validated, ', ', C.D.Status);
  if What = dtSaveOther then NoFalse(C, 'saved during it');
  if What = dtClose then begin
    Expect(C.D.Validated = 0, 'nothing of a closed file');
    Ended(C);
    Exit;
  end;
  if What = dtHover then Expect(Hovers.Count = Before + 3, 'the editor has its answers');
  T := GetTickCount64 + 20000;
  while (GetTickCount64 < T) and ((C.Session.State <> csReady) or not C.Session.Synchronized) do C.Tick;
  Expect(C.Session.Synchronized, 'the server has the text');
  // The text of the server is that of the editor: edits go on from it.
  Version := C.Session.DocumentVersion(C.Paths[0]);
  Now := Now + 'int last() { return c(); } int bad = "x";'#10;
  C.Edit('a.cpp', Now);
  T := GetTickCount64 + 20000;
  while (GetTickCount64 < T) and (Length(C.Session.Diagnostics(C.Paths[0])) = 0) do C.Tick;
  I := 0;
  if Length(C.Session.Diagnostics(C.Paths[0])) = 1 then I := C.Session.Diagnostics(C.Paths[0])[0].StartLine;
  Expect(I = Length(Now.Split([#10])) - 1, Format('one error, in line %d, version %d then %d', [I, Version, C.Session.DocumentVersion(C.Paths[0])]));
  SameText_(C, 1, 1, 'afterwards');
  Ended(C);
end;

// Diagnostics come back after a renewal.
procedure Diagnosed;
var C: TCase; T: QWord; Seen: Integer; Empty: Int64;
begin
  C := Begun('diagnostics', 'm.tbl', Swap + 'int bad = "x";'#10);
  if C = nil then Exit;
  C.Rest(3000);
  Expect(Length(C.Session.Diagnostics(C.Paths[0])) = 1, 'one error at first');
  LspFilesChanged(C.Root + 'm.tbl');
  C.D.Analyze(C.Paths[0], 4, 5);
  T := GetTickCount64;
  Empty := 0;
  Seen := 1;
  while GetTickCount64 - T < 12000 do begin
    C.Tick;
    if (Length(C.Session.Diagnostics(C.Paths[0])) = 0) and (Seen = 1) then begin Seen := 0; Empty := GetTickCount64 end;
    if (Length(C.Session.Diagnostics(C.Paths[0])) = 1) and (Seen = 0) then begin
      Seen := 1;
      WriteLn('  without the error for ', GetTickCount64 - Empty, ' ms');
    end;
  end;
  Expect(Length(C.Session.Diagnostics(C.Paths[0])) = 1, 'one error at the end');
  Expect(C.D.State in [asComplete, asIncomplete], 'the analysis ended ' + C.Validated);
  Ended(C);
end;

procedure Unsaved(const Name, Header: String; IsOpen: Boolean);
var C: TCase;
begin
  C := Begun('unsaved-' + Name, Header, Swap, Harmless, IsOpen);
  if C = nil then Exit;
  C.Analyze('c');
  Expect(C.D.Validated = 1, 'at first ' + C.Validated);
  C.Unsaved := Header;
  if not IsOpen then C.Paths := C.Paths + [C.Root + Header]; // open in the editor, without a server
  C.Edit(Header, Harmful);
  C.Rest(1500);
  NoFalse(C, 'unsaved, without a new analysis');
  C.Analyze('c');
  NoFalse(C, 'unsaved, analyzed again');
  C.Save(Header);
  C.Unsaved := '';
  C.Rest(50);
  C.Analyze('c');
  NoFalse(C, 'saved');
  C.Edit(Header, Harmless);
  C.Save(Header);
  C.Analyze('c');
  Expect(C.D.Validated = 1, 'harmless again ' + C.Validated);
  Ended(C);
end;

// Each save is followed by an analysis at once.
procedure Saves;
var C: TCase; I, Wrong, Lost: Integer; Bad_: Boolean;
begin
  C := Begun('saves', 'm.h', Swap, Harmless, True);
  if C = nil then Exit;
  Wrong := 0;
  Lost := 0;
  for I := 1 to 12 do begin
    Bad_ := Odd(I);
    if Bad_ then C.Edit('m.h', Harmful + '//' + IntToStr(I)) else C.Edit('m.h', Harmless + '//' + IntToStr(I));
    C.Save('m.h');
    C.Rest((I mod 4) * 30);
    C.Analyze('c');
    if Bad_ then Inc(Wrong, C.D.Validated) else Inc(Lost, Ord(C.D.Validated = 0));
  end;
  Expect(Wrong = 0, Format('%d false', [Wrong]));
  Inc(FalseUses, Wrong);
  WriteLn('  not validated though true: ', Lost, ' of 6');
  Ended(C);
end;

// The last character of a file, and large files.
procedure Edges;
const Ends: array[0..6] of String = ('// x\', '#define A \', '/', '"', '#', '/* x *', '''');
  Large: array[0..1] of String = ('a.py', 'a.cpp');
var C: TCase; I, K: Integer; S, Ext: String; T: QWord;
begin
  for I := 0 to High(Ends) do begin
    if (Only <> '') and (Pos(Only, 'live-end') = 0) then Break;
    Inc(Cases);
    C := TCase.Create('live-end-' + IntToStr(I));
    WriteLn(C.Name, ' ', Ends[I]);
    C.Add('a.cpp', 'int @{t}t() { return 1; }'#10'int @{c}c() { return @{>t<c}t(); }'#10 + Ends[I]);
    try
      C.Start;
      C.Analyze('c');
      C.Judge;
      WriteLn('  ', C.Validated);
    except
      on E: Exception do begin Inc(Bad); WriteLn('  RAISED ', E.ClassName, ' ', E.Message); DumpExceptionBackTrace(Output) end;
    end;
    Ended(C);
  end;
  for Ext in Large do begin
    if (Only <> '') and (Pos(Only, 'live-large') = 0) then Break;
    Inc(Cases);
    C := TCase.Create('live-large-' + Copy(Ext, 3, 9));
    WriteLn(C.Name);
    if Ext = 'a.py' then begin
      S := 'def @{t}t(): return 1'#10'def @{c}c():'#10;
      for I := 1 to 80 do S := S + '    @{>t<c}t()'#10;
      for K := 1 to 5500 do S := S + Format('def f%d(a): return f"{a.name}" + "x"'#10, [K]);
    end else begin
      S := 'int @{t}t() { return 1; }'#10'int @{c}c() {'#10;
      for I := 1 to 80 do S := S + '    @{>t<c}t();'#10;
      S := S + 'return 1; }'#10;
      for K := 1 to 4000 do S := S + Format('int f%d(int a) { return a; } /* x "'' */'#10'#if 1'#10'#endif'#10, [K]);
    end;
    C.Add(Ext, S);
    C.Start;
    T := GetTickCount64;
    C.Analyze('c');
    C.Judge(True);
    WriteLn(Format('  %d bytes, %s, %d ms, longest step %.1f ms (%s)', [Length(S), C.Validated, GetTickCount64 - T, C.D.LongestUs / 1000, C.D.LongestKind]));
    Ended(C);
  end;
end;

// The two readers of the text alone: changed at random, they must end and not raise.
procedure Fuzz;
const Bits: array[0..29] of String = ('"', '''', '\', '/*', '*/', '//', #10, #13#10, 'R"(', ')"', 'f"{', '}"', '{', '}', '(', ')', '"""', '#', '#if 1', '#endif',
  ':', '\'#10, 'def ', 'class ', ' ', #9, 'é', '0''1', '@', #0);
  Both: array[0..1] of String = ('cpp', 'py');
var Lines: TStringList; All, S, Name: String; I, K, At, A, B, D, First, Last: Integer; C: TCText; P: TPyText; T, Longest: QWord; Marks: TArray<Integer>;
begin
  Lines := TStringList.Create;
  RandSeed := 1;
  Longest := 0;
  for Name in Both do begin
    Lines.LoadFromFile('tests\lazarus\review\' + Name + '.txt');
    All := Lines.Text;
    for I := 1 to 60000 do begin
      S := Copy(All, 1 + Random(Length(All)), Random(400));
      S := StringReplace(S, '@{', '', [rfReplaceAll]);
      for K := 0 to Random(6) do Insert(Bits[Random(Length(Bits))], S, 1 + Random(Length(S) + 1));
      if S = '' then Continue;
      A := 1 + Random(Length(S)); B := 1 + Random(Length(S)); D := 1 + Random(Length(S));
      First := Pos('t(', S);
      Last := RPos('t(', S);
      T := GetTickCount64;
      try
        if Name = 'cpp' then begin
          C := TCText.Create(S, Odd(I));
          try C.Refusal(C.NameAt(A), C.NameAt(B), A, B, D); C.Refusal('c', 't', Pos('c(', S), First, Last) finally C.Free end;
        end else begin
          P := TPyText.Create(S);
          try
            Marks := [First, Last];
            P.Functions(0, MaxInt);
            for At := 1 to Length(S) do
              if S[At] = 't' then begin
                P.Refusal('c', 't', Pos('c(', S), First, At, Marks);
                P.Refusal('c', 't', At, First, Last, Marks);
                P.Refusal('t', 't', At, First, Last, Marks);
              end;
          finally P.Free end;
        end;
      except
        on E: Exception do begin
          Inc(Bad);
          if Bad < 12 then begin
            WriteLn(Name, ' RAISED ', E.ClassName, ' ', E.Message, ' for ', StringReplace(StringReplace(S, #10, '\n', [rfReplaceAll]), #0, '\0', [rfReplaceAll]));
            DumpExceptionBackTrace(Output);
          end;
        end;
      end;
      Longest := Max(Longest, GetTickCount64 - T);
    end;
  end;
  WriteLn('120000 texts, longest ', Longest, ' ms');
  Lines.Free;
end;

procedure Defs;
var Paths: TStringList; Path, Text: String; P: TPyText; At: Integer;
begin
  Paths := TStringList.Create;
  Paths.LoadFromFile(ParamStr(2));
  for Path in Paths do begin
    Text := StringOf(TFile.ReadAllBytes(Path));
    SetCodePage(RawByteString(Text), 65001, False);
    P := TPyText.Create(Text);
    Write(Path, '|', P.Refusal('', '', 0, 0, 0, nil), '|');
    for At in P.Functions(0, MaxInt) do Write(At, ' ');
    WriteLn;
    P.Free;
  end;
end;

procedure Live;
const Delays: array[0..5] of Integer = (0, 250, 900, -1, -100, -400);
var D: Integer;
begin
  Hovers := THovers.Create;
  Changed('told-tbl', 'm.tbl', True);
  Changed('told-h', 'm.h', True);
  Changed('watched-h', 'm.h', False);
  Changed('watched-inc', 'm.inc', False);
  Changed('not-told-tbl', 'm.tbl', False);
  Changed('not-told-noext', 'macros', False);
  Unsaved('h', 'm.h', True);
  Unsaved('tbl', 'm.tbl', False);
  Saves;
  Diagnosed;
  Edges;
  for D in Delays do begin
    Disturbed(dtEdit, 'edit', D);
    Disturbed(dtSaveOther, 'save-other', D);
    Disturbed(dtKill, 'kill', D);
    Disturbed(dtClose, 'close', D);
    Disturbed(dtSaveOwn, 'save-own', D);
  end;
  Disturbed(dtHover, 'hover', 0);
  Disturbed(dtUnsavedOwn, 'own-unsaved', 0);
  Disturbed(dtUnsavedOwn, 'own-unsaved', 100);
  Disturbed(dtHide, 'hide', 60);
  Disturbed(dtCancel, 'cancel', 60);
  Disturbed(dtSettings, 'settings', 60);
end;
