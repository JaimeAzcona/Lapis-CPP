// SPDX-License-Identifier: GPL-2.0-or-later
// References replies read directly (LspLocations) against the same replies read
// through a JSON tree. Both go through a real session and its reader thread, and
// everything the editor sees is compared. Shows no window. Run test-locations.ps1.
//   LocationTests [replies] [seed]
//   LocationTests --guard [seed]    only the guard before the parser
//   LocationTests --heap    heap and process memory of large replies, both ways
program LocationTests;

{$mode delphi}{$H+}{$modeswitch nestedprocvars}

uses Interfaces, Windows, SysUtils, Classes, Forms, fpjson, jsonparser, LspClient, LspFrames, LspSession, LspLocations,
  LspLifecycle, TransportPeer, TransportKit, FrameGuardTests;

const Me = 'a.cpp'; // the document that asks

type
  TAccess = class(TPeerSession) end;

  // What became of one request.
  TOutcome = class
    Calls: Integer;
    Row: String;
    procedure Got(const List: TLspLocations; const Error: String);
  end;

procedure TOutcome.Got(const List: TLspLocations; const Error: String);
var L: TLspLocation; B: TStringBuilder;
begin
  Inc(Calls);
  B := TStringBuilder.Create;
  try
    B.Append('error=' + Error + ' count=' + IntToStr(Length(List)));
    for L in List do B.Append(#10 + L.FileName + Format('|%d:%d-%d:%d', [L.Line, L.Char, L.EndLine, L.EndChar]));
    Row := B.ToString;
  finally B.Free end;
end;

{ Generated replies. '@' stands for the ID of the request. }

var Usual: Boolean; // nothing in the reply under construction needs the parser

function Pick(const List: array of String): String;
begin
  Result := List[Random(Length(List))];
end;

function Rare(OneIn: Integer): Boolean;
begin
  Result := Random(OneIn) = 0;
end;

function Gap(Style: Integer): String;
begin
  case Style of
    0: Result := '';
    1: Result := ' ';
  else Result := Pick(['', ' ', #10, #13#10, #9, '  '#10#9, #13, #13#10#13#10' ']);
  end;
end;

function Text(const S: String): String;
begin
  Result := '"' + S + '"';
end;

function Any(Depth: Integer): String;
var I: Integer;
begin
  case Random(11 - 4 * Ord(Depth > 3)) of
    0: Result := 'null';
    1: Result := Pick(['true', 'false']);
    2: Result := IntToStr(Random(100000) - 500);
    3: Result := Pick(['1.0', '1e1', '-0', '0', '0.5e-3', '9999999999', '-9223372036854775808', '18446744073709551615', '123456789012345678901', '1E300', '-1.25']);
    4: Result := Text(Pick(['', 'x', 'uri', 'a\"b', '\\', '\/', '\u00e9', '\ud83d\ude00', '\ud83d', '\t\r\n\b\f', 'é中😀', '[{,}]', '''']));
    5: Result := '[]';
    6: Result := '{}';
    7, 8: begin
      Result := '[';
      for I := 0 to Random(4) do Result := Result + StringOfChar(',', Ord(I > 0)) + Any(Depth + 1);
      Result := Result + ']';
    end;
  else
    Result := '{';
    for I := 0 to Random(4) do Result := Result + StringOfChar(',', Ord(I > 0)) + Text('m' + IntToStr(I)) + ':' + Any(Depth + 1);
    Result := Result + '}';
  end;
end;

// Joins members in some order, sometimes with an unknown or a repeated one.
function Members(const Parts: array of String; Style: Integer; Shuffle: Boolean): String;
var L: TStringList; I: Integer;
begin
  L := TStringList.Create;
  try
    for I := 0 to High(Parts) do if Parts[I] <> '' then L.Add(Parts[I]);
    if Rare(9) then L.Insert(Random(L.Count + 1), Text(Pick(['containerName', 'score', 'x y', 'é', 'uri2', 'Range'])) + ':' + Any(0));
    if Rare(400) then begin
      Usual := False;
      L.Add(Pick(['"\u0075ri":1', '"":1', '"q\"":[]', Text(StringOfChar('n', 255)) + ':1', Text(StringOfChar('n', 300)) + ':1']));
    end;
    if (L.Count > 0) and Rare(500) then begin
      Usual := False;
      L.Add(L[Random(L.Count)]);
    end;
    if Shuffle then for I := L.Count - 1 downto 1 do L.Exchange(I, Random(I + 1));
    Result := '{' + Gap(Style);
    for I := 0 to L.Count - 1 do begin
      if I > 0 then Result := Result + ',' + Gap(Style);
      Result := Result + L[I] + Gap(Style);
    end;
    Result := Result + '}';
  finally L.Free end;
end;

function Number(Most: Integer): String;
begin
  Result := IntToStr(Random(Most));
  if Rare(60) then Result := Pick(['1.0', '1e1', '20E-1', '-0', '-5', '1.5', '2.5', '0.1e1', '100000000',
    '-3.0', '0.0', '1e-5']);
  if Rare(500) then begin
    // They make the element unusable. The large ones once raised in the callback.
    Usual := False;
    Result := Pick(['null', '"3"', 'true', '[1]', '{}', '-2147483648', '4294967296', '9999999999', '1e300', '1e400', '2147483646', '2147483647', '99999999999999999999', '-99999999999999999999']);
  end;
end;

function Uri: String;
const Bases: array[0..13] of String = ('file:///C:/p/src/m', 'file:///c%3A/p/src/m', 'file:///c%3a/p/SRC/m', 'file://C:/p/src/m', 'file:///C:/p/sp%20ace/m',
  'file:///C:/p/%C3%A9%e4%b8%ad/m', 'file:///C:/p/é中😀/m', 'file:///C:/p/\u00e9\ud83d\ude00/m', 'file:\/\/\/C:\/p\/m', 'untitled:m', 'FILE:///C:/p/src/m',
  'file:///C:/p/\ud83d/m', '', 'file:///C:/p\\src\\m');
begin
  Result := Bases[Random(Length(Bases))] + IntToStr(Random(6)) + '.cpp';
  if Rare(8) then Result := StringReplace(PathToUri(Files + Me), ':/', Pick([':/', '%3A/', '%3a/']), []);
  if Rare(100) then Result := '';
  if Rare(100) then Result := Result + Pick(['%', '%4', '%41', '%00', '%2F', '%5c', '+', '?q#f']);
  if Rare(900) then begin
    Usual := False; // no number, so it stands for itself
    Result := Result + Pick(['%zz', '% 1x', '%-1']);
  end;
  Result := Text(Result);
end;

function Position(Style, Most: Integer): String;
var Line, Char: String;
begin
  Line := '"line"' + Gap(Style) + ':' + Gap(Style) + Number(Most);
  Char := '"character":' + Number(8);
  if Rare(300) then Line := '';
  if Rare(300) then Char := '';
  Result := Members([Line, Char], Style, Rare(3));
  if Rare(400) then Result := Any(2);
end;

function Range(Style, Most: Integer): String;
var First, Last: String;
begin
  First := '"start":' + Position(Style, Most);
  Last := '"end":' + Position(Style, Most);
  if Rare(300) then First := '';
  if Rare(300) then Last := '';
  Result := Members([First, Last], Style, Rare(3));
  if Rare(400) then Result := Any(2);
end;

function Element(Style, Most: Integer): String;
begin
  if Rare(150) then Exit(Any(0));
  if Rare(25) then // a LocationLink
    Exit(Members(['"targetUri":' + Uri, '"targetRange":' + Range(Style, Most), '"targetSelectionRange":' + Range(Style, Most),
      Pick(['', '"originSelectionRange":' + Range(Style, Most)]), Pick(['', '', '"uri":' + Uri]), Pick(['', '"range":' + Range(Style, Most)])], Style, Rare(2)));
  if Rare(120) then Exit(Members(['"uri":' + Uri], Style, False));
  if Rare(120) then Exit(Members(['"range":' + Range(Style, Most)], Style, False));
  if Rare(200) then Exit(Members(['"uri":' + Any(1), '"range":' + Range(Style, Most)], Style, True));
  Result := Members(['"uri":' + Uri, '"range":' + Range(Style, Most)], Style, Rare(4));
end;

function Reply(Most: Integer): String;
var Style, I, Count: Integer; List: TStringBuilder; Id, Value: String;
begin
  Usual := True;
  Style := Random(3);
  Count := Random(12);
  if Rare(8) then Count := Random(Most);
  List := TStringBuilder.Create;
  try
    List.Append('[' + Gap(Style));
    for I := 1 to Count do begin
      if I > 1 then List.Append(',' + Gap(Style));
      // Few lines, so that many locations are equal and their order shows.
      List.Append(Element(Style, 1 + Random(30)) + Gap(Style));
    end;
    List.Append(']');
    Value := '"result":' + List.ToString;
  finally List.Free end;
  if Rare(25) then begin
    Usual := False;
    Value := Pick(['"result":null', '"result":{}', '"result":7', '"result":"x"', '"error":{"code":-32603,"message":"no \u00e9"}', '"error":{"code":1}', '"error":null',
      '"error":"text"', Value + ',"error":null', Value + ',"error":{"message":"both"}', '"result":' + Element(0, 9), '"method":"x",' + Value,
      '"results":[]', '"result":null,"error":{"message":""}']);
  end;
  Id := '"id":@';
  if Rare(80) then begin
    Usual := False;
    Id := Pick(['"id":@.0', '"id":@e0', '"id":"@"', '"id":null', '"id":@0', '"id":-@', '"id":@,"id":@', '"id":@.5', '']);
  end;
  Result := Members(['"jsonrpc":"2.0"', Id, Value], Style, Rare(3));
  if Rare(12) then Result := Gap(2) + Result + Gap(2);
  if Rare(150) then begin
    Usual := False;
    Result := Result + Pick(['x', '}', '{}', ',', '//c', '"']);
  end;
end;

function Damaged(const S: String): String;
const Bits: array[0..19] of String = ('{', '}', '[', ']', ',', ':', '"', '''', '\', '0', '-', '.', 'e', 't', 'null', ' ', #10, '/*', #1, #200);
var N, At, Size: Integer;
begin
  Result := S;
  for N := 0 to Random(3) do begin
    if Result = '' then Exit;
    // Half of it near the start or the end, where the members of the message are.
    At := 1 + Random(Length(Result));
    if Rare(4) then At := 1 + Random(40) mod Length(Result) else if Rare(4) then At := Length(Result) - Random(40) mod Length(Result);
    Size := 1 + Random(3);
    case Random(6) of
      0: Delete(Result, At, 1);
      1: Delete(Result, At, Size * 8);
      2: Insert(Pick(Bits), Result, At);
      3: Result[At] := Pick(Bits)[1];
      4: Insert(Copy(Result, At, Size * 12), Result, 1 + Random(Length(Result)));
      5: SetLength(Result, At);
    end;
  end;
end;

{ One reply through a session }

var Host: THost; Session: TPeerSession;

function Play(const Body: String): String;
var Outcome: TOutcome; Id, Calls: Integer; Problems, Sync, Sent: String; Rejected: Integer; T: QWord;
begin
  Outcome := TOutcome.Create;
  try
    if Session = nil then begin
      Host := THost.Create;
      Session := Host.Open(Me);
    end;
    Rejected := Session.Load.Rejected;
    Problems := '';
    Id := 0;
    if not Session.References(Files + Me, 98, 1, Outcome.Got, @Id) then raise Exception.Create('no request');
    Sent := StringReplace(Body, '@', IntToStr(Id), [rfReplaceAll]);
    Session.Tell('t/raw', TJSONObject.Create(['text', Framed(Sent)]).AsJSON);
    // The answer to a later request shows that this reply has been dealt with. The
    // request can end with an error itself, if the reply named nobody.
    T := GetTickCount64 + 20000;
    Sync := '?';
    repeat
      try
        if Sync = '?' then Sync := '';
        Pump;
        if Sync = '' then Sync := Session.Text(Me);
      except
        on E: Exception do begin
          Problems := Problems + ' raised ' + E.ClassName + ': ' + E.Message;
          Sync := '';
        end;
      end;
    until (Sync <> '') or (GetTickCount64 > T);
    if Session.Pending > 1 then Problems := Problems + ' several pending';
    Calls := Outcome.Calls;
    Result := Format('calls=%d ended=%d', [Calls, Ord(Host.Ended.ContainsKey(Id))]);
    if Host.Ended.ContainsKey(Id) then Result := Result + ' outcome=' + IntToStr(Ord(Host.Ended[Id]));
    Session.Cancel(Id);
    Result := Result + Format(' twice=%d rejected=%d here=%d', [Host.Twice, Session.Load.Rejected - Rejected, TAccess(Session).ReferencesHere]) +
      Problems + #10 + Outcome.Row;
    if Outcome.Calls <> Calls then Result := Result + ' called after the end';
  finally Outcome.Free end;
end;

procedure Close;
begin
  FreeAndNil(Host);
  Session := nil;
end;

procedure Compare(Count, Seed: Integer);
const Sets: array[0..1] of String = ('generated', 'damaged');
var Bodies: array of String; Plain: array of Boolean; Old: array of String; I, Kind, Direct, Wrong, Missed, Errors, Raised, Silent, Places: Integer; S, Copy_: String;
    Tree: TJSONObject;
begin
  RandSeed := Seed;
  for Kind := 0 to 1 do begin
    SetLength(Bodies, Count);
    SetLength(Plain, Count);
    SetLength(Old, Count);
    Direct := 0;
    Missed := 0;
    for I := 0 to Count - 1 do begin
      Bodies[I] := Reply(400);
      Plain[I] := Usual and (Kind = 0);
      if Kind = 1 then Bodies[I] := Damaged(Bodies[I]);
      Copy_ := StringReplace(Bodies[I], '@', '7', [rfReplaceAll]);
      Tree := ReadLocationReply(PChar(Copy_), Length(Copy_), 7);
      if Tree <> nil then Inc(Direct)
      else if Plain[I] then begin
        Inc(Missed);
        if Missed = 1 then Say('needs the parser: ' + Copy(Bodies[I], 1, 1500));
      end;
      Tree.Free;
    end;
    // The same requests in the same order get the same IDs.
    LspLocationTrees := True;
    Errors := 0;
    Raised := 0;
    Silent := 0;
    Places := 0;
    for I := 0 to Count - 1 do begin
      Old[I] := Play(Bodies[I]);
      if Pos('error= count', Old[I]) = 0 then Inc(Errors)
      else if Pos('|', Old[I]) > 0 then Inc(Places);
      if Pos(' raised ', Old[I]) > 0 then begin
        Inc(Raised);
        if Raised <= 3 then Say(Copy(Bodies[I], 1, 1500) + #10 + Copy(Old[I], 1, 300));
      end;
      if Pos('calls=0', Old[I]) > 0 then Inc(Silent);
    end;
    Close;
    LspLocationTrees := False;
    Wrong := 0;
    for I := 0 to Count - 1 do begin
      S := Play(Bodies[I]);
      if S = Old[I] then Continue;
      Inc(Wrong);
      if Wrong <= 3 then Say(Format('reply %d of seed %d: %s'#10'--- tree: %s'#10'--- direct: %s', [I, Seed, Copy(Bodies[I], 1, 1500), Copy(Old[I], 1, 600), Copy(S, 1, 600)]));
    end;
    Close;
    Must(Wrong = 0, Format('%d %s replies: both ways give the same (%d read directly, %d gave locations, %d no list, %d of these no call, %d raised)',
      [Count, Sets[Kind], Direct, Places, Errors, Silent, Raised]));
    Must(Raised = 0, 'no reply raises an exception');
    if Kind = 0 then Must((Missed = 0) and (Direct > Count div 2), Format('%d ordinary replies needed the parser', [Missed]));
  end;
end;

{ Fixed cases }

procedure Known;
var Last: String;
const Loc = '{"uri":"file:///C:/x.cpp","range":{"start":{"line":1,"character":2},"end":{"line":3,"character":4}}}';
  procedure Same(const What, Body: String; Direct: Boolean);
  var Old, New_, S: String; Tree: TJSONObject;
  begin
    S := StringReplace(Body, '@', '7', [rfReplaceAll]);
    Tree := ReadLocationReply(PChar(S), Length(S), 7);
    Must((Tree <> nil) = Direct, What + ': read by the side that should');
    Tree.Free;
    LspLocationTrees := True;
    Close;
    Old := Play(Body);
    LspLocationTrees := False;
    Close;
    New_ := Play(Body);
    Last := New_;
    if not Must(Old = New_, What + ': the same both ways') then Say(Old + #10 + New_);
  end;
var I: Integer; S: String; Ids: TLspLocationIds;
begin
  Same('one location', '{"jsonrpc":"2.0","id":@,"result":[' + Loc + ']}', True);
  Same('the ID last', '{"jsonrpc":"2.0","result":[' + Loc + '],"id":@}', True);
  Same('no location', '{"jsonrpc":"2.0","id":@,"result":[]}', True);
  Same('null', '{"jsonrpc":"2.0","id":@,"result":null}', False);
  Same('an error', '{"jsonrpc":"2.0","id":@,"error":{"code":-1,"message":"refused"}}', False);
  Same('a member twice', '{"jsonrpc":"2.0","id":@,"result":[' + Loc + ',{"uri":"a","uri":"b"}]}', False);
  Same('a line of 1.0 and one of 1e1', '{"id":@,"result":[' + StringReplace(StringReplace(Loc, ':1,', ':1.0,', []), ':3,', ':1e1,', []) + ']}', True);
  Same('nested 300 deep', '{"id":@,"x":' + StringOfChar('[', 300) + StringOfChar(']', 300) + ',"result":[' + Loc + ']}', False);
  Same('nested 600 deep', '{"id":@,"x":' + StringOfChar('[', 600) + StringOfChar(']', 600) + ',"result":[' + Loc + ']}', False);
  Same('cut off', '{"id":@,"result":[' + Loc, False);
  Same('a bad percent sign', '{"id":@,"result":[' + StringReplace(Loc, 'x.cpp', '%zz', []) + ']}', True);
  Must((Pos('calls=1', Last) = 1) and (Pos('%zz', Last) > 0), 'and the command still gets its list ' + Last);
  Same('a line that is no integer', '{"id":@,"result":[' + Loc + ',' + StringReplace(Loc, ':1,', ':1e300,', []) + ',' + StringReplace(Loc, ':1,', ':4294967297,', []) + ']}', False);
  Must(Pos('calls=1', Last) = 1, 'and the command still gets its list ' + Last);
  S := '';
  for I := 1 to 40 do S := S + ',"m' + IntToStr(I) + '":0';
  Same('an element with 41 members', '{"id":@,"result":[{"uri":"file:///C:/x"' + S + '},' + Loc + ']}', False);
  S := '';
  for I := 1 to 3000 do S := S + StringReplace(StringReplace(Loc, 'x.cpp', IntToStr(I * 7919 mod 3001) + '.cpp', []), ':1,', ':' + IntToStr(I mod 7) + ',', []) + ',';
  Same('3,000 files', '{"id":@,"result":[' + S + Loc + ']}', True);
  // Text of more than 64 KiB is stored apart, whoever it turns out to belong to.
  S := '"result":[' + S + Loc + ']';
  Same('a large one, damaged', '{"id":@,' + S + ',}', False);
  Same('a large one, damaged, the ID last', '{' + S + ',"id":@,}', False);
  Same('a large one, the ID last', '{' + S + ',"id":@}', True);
  Same('a large one with an unusual ID', '{' + S + ',"id":@.0}', True);
  Same('a large one without an ID', '{' + S + '}', False);
  Same('a large error, the ID last', '{"error":{"message":"' + StringOfChar('e', 200000) + '"},"id":@}', False);
  Close;
  Ids := Default(TLspLocationIds);
  for I := 1 to 70 do Ids.Add(I);
  Must(not Ids.Take(6) and Ids.Take(7) and not Ids.Take(7) and Ids.Take(70) and not Ids.Take(0) and not Ids.Take(-1), 'the last 64 requests are known, each once');
end;

// The receiver is gone, or the reply comes twice.
procedure Late;
var Outcome: TOutcome; Id: Integer;
  function Body: String;
  begin
    Result := Framed('{"id":' + IntToStr(Id) + ',"result":[{"uri":"file:///C:/x.cpp","range":{"start":{"line":1,"character":2},"end":{"line":3,"character":4}}}]}');
  end;
begin
  Outcome := TOutcome.Create;
  Host := THost.Create;
  try
    Session := Host.Open(Me);
    Session.References(Files + Me, 98, 1, Outcome.Got, @Id);
    Session.Cancel(Id);
    Session.Tell('t/raw', TJSONObject.Create(['text', Body]).AsJSON);
    Must((Session.Text(Me) = 'int a;') and (Outcome.Calls = 0) and (Host.Twice = 0) and (Host.Ended[Id] = loCancelled), 'a cancelled request ignores its late reply');
    Session.References(Files + Me, 98, 1, Outcome.Got, @Id);
    Session.Tell('t/raw', TJSONObject.Create(['text', Body + Body]).AsJSON);
    Must((Session.Text(Me) = 'int a;') and (Outcome.Calls = 1) and (Host.Twice = 0) and (Host.Ended[Id] = loSuccess), 'a reply that comes twice counts once');
    Session.References(Files + Me, 98, 1, Outcome.Got, @Id);
    Host.Edit(Me, 'int b;');
    Session.Tell('t/raw', TJSONObject.Create(['text', Body]).AsJSON);
    Must((Session.Text(Me) <> '') and (Outcome.Calls = 1) and (Host.Twice = 0) and (Host.Ended[Id] = loStale), 'a stale reply is not shown');
  finally
    Close;
    Outcome.Free;
  end;
end;

// Large replies whose ID comes last, while a graph request and a search are open.
procedure Crossed;
const Size = 300000;
var W: TWire; Lane: TPlainLane; Hold: ILspSideLane; Side, Id: Integer; Call: TCall;
  function Settled: Boolean; begin Result := W.Client.SideOwed = 0 end;
begin
  W := TWire.Create;
  Lane := TPlainLane.Create;
  Hold := Lane;
  try
    W.Client.SideLane := Hold;
    Call := TCall.Create;
    W.Calls.Add(Call);
    Id := W.Client.Request('t/mute', nil, Call.Done, nil, False, True);
    Side := W.Client.SideRequest('g', '{"pressure":{"mute":true}}');
    W.Tell('t/big', Format('{"last":true,"id":%d,"total":%d}', [Side, Size]));
    Await(Settled, 10000);
    Must(Settled and (Lane.Received = 1) and (Lane.Bytes = Size) and (Call.Seen = 0), 'a graph reply is not taken for the search');
    // An array of one string is a list without locations.
    W.Tell('t/big', Format('{"last":true,"id":%d,"total":%d}', [Id, Size]));
    Must(W.Works and (Call.Seen = 1) and (Call.Error = '') and (Lane.Received = 1), 'the reply to the search finds it');
  finally W.Free end;
end;

{ Memory }

type
  TKeep = class
    List: TLspLocations;
    Ended: Boolean;
    procedure Got(const Found: TLspLocations; const Error: String);
  end;

procedure TKeep.Got(const Found: TLspLocations; const Error: String);
begin
  List := Found;
  Ended := True;
  if Error <> '' then WriteLn('  error: ', Error);
end;

procedure Weigh;
const Sizes: array[0..1] of Integer = (8, 20);
var Keep: TKeep; Size, Way, N: Integer; Heap, Bytes: Int64; Row: String;
  function Over: Boolean; begin Result := Keep.Ended end;
begin
  CountHeap;
  for Size in Sizes do
    for Way := 0 to 1 do begin
      LspLocationTrees := Way = 0;
      Host := THost.Create;
      Session := Host.Open(Me);
      Keep := TKeep.Create;
      PumpFor(200);
      Session.Tell('t/heavy', '{"bytes":' + IntToStr(Size * 1024 * 1024 - 200) + '}');
      Heap := HeapUsed;
      Bytes := PrivateBytes;
      ResetPeak;
      if not Session.References(Files + Me, 1, 1, Keep.Got) or not Await(Over, 60000) then raise Exception.Create('no reply');
      N := Length(Keep.List);
      Row := Format('%2d MiB %s %d locations: heap peak %.1f', [Size, Pick([Copy('tree  direct', 1 + 6 * Way, 6)]), N, (HeapPeak - Heap) / MiB]);
      PumpFor(500);
      Row := Row + Format(', list kept %.1f (process %.1f)', [(HeapUsed - Heap) / MiB, (PrivateBytes - Bytes) / MiB]);
      Keep.List := nil;
      PumpFor(500);
      Row := Row + Format(', list freed %.1f (process %.1f)', [(HeapUsed - Heap) / MiB, (PrivateBytes - Bytes) / MiB]);
      Session.Text(Me);
      PumpFor(500);
      Row := Row + Format(', next message %.1f (process %.1f) MiB', [(HeapUsed - Heap) / MiB, (PrivateBytes - Bytes) / MiB]);
      WriteLn(Row);
      Flush(Output);
      Keep.Free;
      Close;
    end;
end;

function Closed: Boolean;
begin
  Result := PendingLspShutdowns = 0;
end;

begin
  if ParamStr(1) = '--transport-peer' then begin RunTransportPeer; Halt(0) end;
  Files := ExtractFilePath(ParamStr(0)) + 'locations\';
  ForceDirectories(Files);
  Application.Initialize;
  try
    if ParamStr(1) = '--heap' then Weigh
    else if ParamStr(1) = '--guard' then RunFrameGuards(StrToIntDef(ParamStr(2), 1))
    else begin
      // First: blocks that a reader thread frees late would spoil its measurements.
      RunFrameGuards(StrToIntDef(ParamStr(2), 1));
      Known;
      Late;
      Crossed;
      Compare(StrToIntDef(ParamStr(1), 2000), StrToIntDef(ParamStr(2), 1));
    end;
    Await(Closed, 6000);
  except
    on E: Exception do begin
      WriteLn('  FAIL ', E.ClassName, ': ', E.Message);
      DumpExceptionBackTrace(Output);
      Inc(MustFailed);
    end;
  end;
  WriteLn(MustPassed, ' passed, ', MustFailed, ' failed');
  Flush(Output);
  Halt(Ord(MustFailed > 0));
end.
