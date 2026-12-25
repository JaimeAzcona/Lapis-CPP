// SPDX-License-Identifier: GPL-2.0-or-later
// M8.3a review, findings on framing and memory: I2, I3, I4 and I10.
unit TransportFrames;

{$mode delphi}{$H+}{$modeswitch nestedprocvars}

interface

procedure TestI2;
procedure TestI3;
procedure TestI4;
procedure TestI10;

implementation

uses Windows, SysUtils, Classes, Generics.Collections, fpjson, FpcJsonAccess, LspFrames, LspClient, LspSession, SpiderBroker, TransportPeer, TransportKit;

{ I2: replies that nobody can be matched with }

type
  // What a receiver may do while the client ends everything that is pending.
  TReentry = class
    Wire: TWire;
    Others: TArray<TCall>;
    Stopped, New: TCall;
    procedure Act(Call: TCall);
  end;

procedure TReentry.Act(Call: TCall);
var C: TCall;
begin
  if New <> nil then Exit;
  New := Wire.Ask('t/sync');
  for C in Others do
    if (C <> Call) and (C.Seen = 0) then begin
      Stopped := C;
      Wire.Client.Cancel(C.Id);
      Break;
    end;
end;

procedure TestI2;
const Late = '{"jsonrpc":"2.0","id":$,"result":"late"}';
var W: TWire; Deep: String;

  function Fill(const Text: String; Id: Integer): String;
  begin
    Result := StringReplace(Text, '$', IntToStr(Id), [rfReplaceAll]);
  end;

  // Frames a body after its ID is known. Other text is written as it is.
  procedure Send(const Text: String; Id: Integer);
  var S: String;
  begin
    S := Fill(Text, Id);
    if S[1] in ['{', '['] then S := Framed(S);
    W.Write(S);
  end;

  function Ends(Call: TCall; Ms: Integer = 2500): Boolean;
    function Done: Boolean; begin Result := Call.Freed > 0 end;
  begin
    Result := Await(Done, Ms);
  end;

  // Open: this layout is silent on the base. Loose: a client that understands
  // the reply may deliver it instead.
  procedure Lost(const Name: String; Open: Boolean; const Text: String; const Big: String = ''; Loose: Boolean = False);
  var Call: TCall; Ok: Boolean; Exits: Integer;
  begin
    Exits := W.Exits;
    Call := W.Ask('t/mute');
    if Big <> '' then W.Tell('t/big', Fill(Big, Call.Id)) else Send(Text, Call.Id);
    Ends(Call);
    Ok := Call.Once and (Loose or (Call.Error <> ''));
    if Open then Must(Ok, Name + ': the caller gets exactly one answer, an error')
    else Keep(Ok, Name + ': the caller gets exactly one answer, an error');
    if Call.Freed = 0 then W.Client.Cancel(Call.Id);
    // Then the real reply after all, and an ordinary request.
    Send(Late, Call.Id);
    Keep(W.Works and (Call.Seen <= 1) and (Call.Freed = 1) and (W.Exits = Exits),
      Name + ': a late reply is ignored and the next request works');
  end;

  // Something unusable that is not a reply to this request.
  procedure Bystander(const Name, Text: String; const Big: String = '');
  var Call: TCall;
  begin
    Call := W.Ask('t/mute');
    if Big <> '' then W.Tell('t/big', Big) else Send(Text, Call.Id);
    PumpFor(150);
    Send('{"jsonrpc":"2.0","id":$,"result":"mine"}', Call.Id);
    Ends(Call, 10000);
    Keep(Call.Answered('mine'), Name + ' fails nobody');
  end;

var A, B, C: TCall; R: TReentry; Over, Note, Row: String;
begin
  KeepLogs;
  W := TWire.Create;
  try
    Deep := StringOfChar('[', 700) + StringOfChar(']', 700);
    Over := IntToStr(Int64(LspFrameLimit) + 1);
    Keep(W.Works, 'the connection works');
    Lost('malformed before the ID', True, '{"jsonrpc":"2.0","result":[1,,],"id":7}');
    Lost('cut off before the ID', True, '{"jsonrpc":"2.0","result":[1,2');
    Lost('more than 512 levels before the ID', True, '{"jsonrpc":"2.0","result":' + Deep + ',"id":$}');
    Lost('ID as a string', True, '{"jsonrpc":"2.0","id":"$","result":"x"}', '', True);
    Lost('reply in a batch', True, '[{"jsonrpc":"2.0","id":$,"result":"x"}]', '', True);
    Lost('over the size limit, ID after 20 KB', True, '', '{"id":$,"lead":20000,"total":' + Over + '}');
    Lost('over the size limit, ID last', True, '', '{"id":$,"last":true,"total":' + Over + '}');
    Lost('length beyond 2 GiB', True, 'Content-Length: 4294967297'#13#10#13#10);
    Lost('malformed after the ID', False, '{"jsonrpc":"2.0","id":$,"result":[1,,]}');
    Lost('more than 512 levels after the ID', False, '{"jsonrpc":"2.0","id":$,"result":' + Deep + '}');
    Lost('over the size limit, ID first', False, '', '{"id":$,"total":' + Over + '}');

    Bystander('a malformed notification', '{"jsonrpc":"2.0","method":"x","params":[1,,]}');
    Bystander('a notification with more than 512 levels', '{"jsonrpc":"2.0","method":"x","params":' + Deep + '}');
    Bystander('a notification over the size limit', '', '{"note":true,"total":' + Over + '}');
    // The server numbers its own requests, so the same number means nothing.
    Bystander('a malformed request of the server with the same ID', '{"jsonrpc":"2.0","id":$,"method":"x","params":[1,,]}');
    Note := '';
    for Row in ServerLogs do Note := Note + Row;
    Observe(Pos('answer #', Note) > 0, 'that request got an answer: ' + Copy(Note, Pos('answer #', Note), 160));
    // ID 1 was answered at the start. Its name is known, so nobody else is meant.
    Bystander('a second reply to a request that has ended, with more than 512 levels', '{"jsonrpc":"2.0","result":' + Deep + ',"id":1}');
    Bystander('a malformed reply to an unknown request', '{"jsonrpc":"2.0","id":900000,"result":[1,,]}');
    Bystander('server output with a blank line', 'a warning'#13#10#13#10);

    // Several pending requests, and one sent after the lost reply arrived but
    // before this thread could know of it.
    A := W.Ask('t/mute');
    B := W.Ask('t/mute');
    W.Write(Framed('{"jsonrpc":"2.0","result":[1,,],"id":1}'));
    Sleep(300);
    C := W.Ask('t/sync');
    Ends(A);
    Ends(B, 100);
    Ends(C, 5000);
    Must(A.Failed and B.Failed, 'all requests that may have lost their reply end once');
    Keep(C.Answered('synced'), 'a request sent after the lost reply arrived keeps its own answer');
    if A.Freed = 0 then begin W.Client.Cancel(A.Id); W.Client.Cancel(B.Id) end;

    // A receiver asks again and cancels another one while they end.
    R := TReentry.Create;
    try
      R.Wire := W;
      A := W.Ask('t/mute');
      B := W.Ask('t/mute');
      C := W.Ask('t/mute');
      R.Others := [A, B, C];
      A.OnDone := R.Act;
      B.OnDone := R.Act;
      C.OnDone := R.Act;
      W.Write(Framed('{"jsonrpc":"2.0","result":[1,,],"id":1}'));
      Ends(A);
      if R.New <> nil then Ends(R.New, 5000);
      Must((R.New <> nil) and R.New.Answered('synced'), 'a request made by a receiver of the error works');
      Must((R.Stopped <> nil) and (R.Stopped.Seen = 0) and (A.Seen + B.Seen + C.Seen = 2) and
        (A.Freed = 1) and (B.Freed = 1) and (C.Freed = 1), 'a request cancelled by such a receiver is not called');
      for A in R.Others do if A.Freed = 0 then W.Client.Cancel(A.Id);
    finally R.Free end;
    Keep(W.Works and (W.Client.PendingCount = 0) and (W.Exits = 0), 'nothing stays pending, and the connection is the same');
  finally W.Free end;
end;

{ I3: line ends }

type
  TFrames = class(TLspFramer)
    Got: String;
    function Route(P: PAnsiChar; Have, Need: Integer): TFrameRoute; override;
    procedure Frame(var Body: String); override;
    procedure SideFrame(const Text: ILspText); override;
  end;

function TFrames.Route(P: PAnsiChar; Have, Need: Integer): TFrameRoute;
begin
  if Have = Need then Result := frMain else Result := frUnknown;
end;

procedure TFrames.Frame(var Body: String);
begin
  Got := Got + Body + '|';
end;

procedure TFrames.SideFrame(const Text: ILspText);
begin
  Got := Got + 'side|';
end;

// Cut into two pieces before byte At + 1. Zero: byte by byte.
function Feed(const Data: String; At: Integer): String;
var F: TFrames; I: Integer;
begin
  F := TFrames.Create;
  try
    if At = 0 then for I := 1 to Length(Data) do F.Feed(@Data[I], 1)
    else begin
      F.Feed(@Data[1], At);
      if At < Length(Data) then F.Feed(@Data[At + 1], Length(Data) - At);
    end;
    Result := F.Got;
  finally F.Free end;
end;

procedure TestI3;
const
  Eol: array[0..1] of String = (#13#10, #10);
  Name: array[0..1] of String = ('CRLF', 'LF');
  First = '{"id":1,"result":"a"}';
  // Line breaks inside a body, and text that looks like a header.
  Second = '{'#10#10'"id":2,'#13#10#13#10'"result":"Content-Length: 3"'#10#10'}';

  function EveryCut(const Data, Want: String): Boolean;
  var At: Integer;
  begin
    for At := 0 to Length(Data) do
      if Feed(Data, At) <> Want then Exit(False);
    Result := True;
  end;

  function Head(const Body: String; A, B: Integer): String;
  begin
    Result := 'Content-Length: ' + IntToStr(Length(Body)) + Eol[A] + Eol[B] + Body;
  end;

var A, B, C, D: Integer; Data: String; W: TWire; Call: TCall; Ok: Boolean;
  function Ended: Boolean; begin Result := Call.Freed > 0 end;
begin
  for A := 0 to 1 do for B := 0 to 1 do begin
    Ok := EveryCut(Head(First, A, B) + Head(Second, A, B) + Head(First, B, A), First + '|' + Second + '|' + First + '|');
    Data := 'length ' + Name[A] + ', empty line ' + Name[B] + ', at every cut';
    if A + B = 0 then Keep(Ok, Data) else Must(Ok, Data);
  end;
  for A := 0 to 1 do for B := 0 to 1 do for C := 0 to 1 do begin
    Data := 'Content-Length: ' + IntToStr(Length(First)) + Eol[A] + 'Content-Type: x' + Eol[B] + Eol[C] + First +
      'Content-Type: x' + Eol[C] + 'content-length:' + IntToStr(Length(Second)) + Eol[B] + Eol[A] + Second;
    Ok := EveryCut(Data, First + '|' + Second + '|');
    Data := 'two header lines ' + Name[A] + ', ' + Name[B] + ', empty line ' + Name[C] + ', at every cut';
    if A + B + C = 0 then Keep(Ok, Data) else Must(Ok, Data);
  end;
  for D := 0 to 1 do for A := 0 to 1 do begin
    Ok := EveryCut(Head(First, 0, 0) + 'warning' + Eol[D] + Head(Second, A, A) + Head(First, 0, 0), First + '|' + Second + '|' + First + '|');
    Data := 'a printed line ending in ' + Name[D] + ' before a header with ' + Name[A] + ', at every cut';
    if D + A = 0 then Keep(Ok, Data) else Must(Ok, Data);
    Ok := EveryCut('warning' + Eol[D] + Eol[D] + 'more' + Eol[D] + Head(Second, A, A) + Head(First, 0, 0), Second + '|' + First + '|');
    Data := 'printed lines with an empty one, ' + Name[D] + ', before a header with ' + Name[A] + ', at every cut';
    if D + A = 0 then Keep(Ok, Data) else Must(Ok, Data);
  end;
  Keep(EveryCut('Content-Length: x'#13#10#13#10 + First + Head(Second, 0, 0), Second + '|'), 'a header without a usable length costs one message only');

  W := TWire.Create;
  try
    Call := W.Ask('t/mute');
    Data := Format('{"jsonrpc":"2.0","id":%d,"result":"mine"}', [Call.Id]);
    W.Write('warning: from the server'#10 + Framed(Data));
    Await(Ended, 2500);
    Must(Call.Answered('mine'), 'a server that prints a line ending in LF still answers');
    if Call.Freed = 0 then W.Client.Cancel(Call.Id);
    Keep(W.Works, 'and goes on working');
    Call := W.Ask('t/mute');
    W.Write('Content-Length: x'#13#10#13#10 + Format('{"jsonrpc":"2.0","id":%d,"result":"mine"}', [Call.Id]));
    Await(Ended, 5000);
    Observe(Call.Failed, 'a reply whose length cannot be read ends its request');
    if Call.Freed = 0 then W.Client.Cancel(Call.Id);
    Keep(W.Works, 'and the next one arrives');
  finally W.Free end;
end;

{ I4: memory of parsed messages that wait for the UI thread }

type
  TOrder = class
    Count: Integer;
    Ordered: Boolean;
    procedure Note(const Method: String);
  end;

procedure TOrder.Note(const Method: String);
begin
  Inc(Count);
  Ordered := Ordered and (Method = Format('n%.6d', [Count]));
end;

procedure TestI4;
const
  Most = 96 * MiB; // 12 times the 8 MiB of text. The base holds 120 to 280 MiB
  Messages = 400;
  Kinds: array[0..5] of String = ('location', 'diagnostic', 'completion', 'number', 'object', 'member');
var W: TWire; O: TOrder; Kind, Items: String; N: Integer; Before, Held: Int64; L: TLspLoad; Call: TCall; Factor: Double;

  // The reader stops because of this thread, which dispatches nothing.
  procedure Fill;
  var T: QWord; Last, Same: Integer;
  begin
    T := GetTickCount64 + 30000;
    Last := -1;
    Same := 0;
    repeat
      Sleep(20);
      L := W.Client.Load;
      if (L.InboxCount = Last) and (Last > 0) then Inc(Same) else Same := 0;
      Last := L.InboxCount;
    until (Same >= 15) or (GetTickCount64 > T);
  end;

  function Arrived: Boolean; begin Result := O.Count >= Messages end;
  function Ended: Boolean; begin Result := Call.Freed > 0 end;
  function Drained: Boolean; begin Result := W.Client.Load.InboxCount = 0 end;

begin
  CountHeap;
  W := TWire.Create;
  O := TOrder.Create;
  try
    W.OnNote := O.Note;
    for Kind in Kinds do begin
      Items := RealItems(Kind, 64 * 1024, N);
      Keep(W.Works, Kind + ': the connection works');
      O.Count := 0;
      O.Ordered := True;
      Before := HeapUsed;
      W.Client.Notify('t/burst', TJSONObject.Create(['count', Messages,
        'text', '{"jsonrpc":"2.0","method":"n#","params":[' + Items + ']}']));
      Fill;
      Held := HeapUsed - Before;
      if L.InboxBytes > 0 then Factor := Held / L.InboxBytes else Factor := 0;
      Say(Format('%s: %d messages with %.1f MiB of text wait and take %.1f MiB of heap, factor %.1f. The client estimates %.1f MiB',
        [Kind, L.InboxCount, L.InboxBytes / MiB, Held / MiB, Factor, L.InboxCost / MiB]));
      Must(Held <= Most, Format('%s: waiting messages take at most %d MiB', [Kind, Most div MiB]));
      Must((L.InboxCost > 0) and (L.InboxCost >= Held * 2 div 3), Kind + ': the estimate is not far below what is really used');
      Must((L.InboxCost > 0) and (L.InboxCostPeak >= L.InboxCost), Kind + ': the peak of the estimate is kept');
      Await(Arrived, 60000);
      Await(Drained, 5000);
      L := W.Client.Load;
      Keep((O.Count = Messages) and O.Ordered and (L.InboxBytes = 0) and (L.InboxCost = 0), Kind + ': nothing lost or reordered, and the counters return to zero');
      Keep(HeapUsed - Before < 2 * MiB, Kind + ': the memory is released');
    end;

    // Large single replies stay valid work.
    Call := W.Ask('t/items', '{"kind":"location","bytes":' + IntToStr(10 * MiB) + '}');
    Await(Ended, 60000);
    RealItems('location', 10 * MiB, N);
    Keep(Call.Answered(Format('%d of %d', [N, N])), 'one reply with 10 MiB of locations arrives whole');
    Call := W.Ask('t/items', '{"kind":"number","bytes":' + IntToStr(8 * MiB) + '}');
    Await(Ended, 60000);
    RealItems('number', 8 * MiB, N);
    Say('8 MiB of numbers in one reply: ' + Call.Text + ' ' + Call.Error);
    Keep(Call.Once and ((Call.Error <> '') or (Call.Text = Format('%d of %d', [N, N]))),
      'the densest reply of 8 MiB ends once, whole or refused');
    Keep(W.Works, 'the reader lives');
    Call := W.Ask('t/mute');
    ResetPeak;
    Before := HeapUsed;
    W.Tell('t/big', Format('{"id":%d,"total":%d}', [Call.Id, Int64(LspFrameLimit) + 1]));
    Await(Ended, 60000);
    Keep(Call.Failed, 'one body over the limit is an error, not silence');
    Keep(HeapPeak - Before < 4 * MiB, 'and is never stored');
    Keep(W.Works and (W.Exits = 0), 'the reader lives after it');
  finally
    W.Free;
    O.Free;
  end;
  Keep(Children = 0, 'the server has ended');
end;

{ I10: a graph reply with its result before its ID }

procedure TestI10;
const Huge = 40 * MiB; Cap = 24 * MiB;
var W: TWire; Lane: TPlainLane; Hold: ILspSideLane; Id: Integer; Before: Int64; Call, Other: TCall; H: THost; S: TPeerSession; L: TLspLoad;
  function Settled: Boolean; begin Result := W.Client.SideOwed = 0 end;
  function Ended: Boolean; begin Result := Call.Freed > 0 end;
  function Both: Boolean; begin Result := (Call.Freed > 0) and (Other.Freed > 0) end;
  function Free: Boolean; begin Result := S.SideOwed = 0 end;
begin
  CountHeap;
  W := TWire.Create;
  Lane := TPlainLane.Create;
  Hold := Lane;
  try
    W.Client.SideLane := Hold;
    Keep(W.Works, 'the connection works');
    ResetPeak;
    Before := HeapUsed;
    Id := W.Client.SideRequest('g', '{"pressure":{"last":true,"total":' + IntToStr(Huge) + '}}');
    Keep(Id <> 0, 'a graph request is sent');
    Await(Settled, 20000);
    Keep(W.Works, 'the connection works after it');
    L := W.Client.Load;
    Say(Format('graph reply of 40 MiB, result first: frame peak %.1f MiB, heap peak +%.1f MiB, skipped %.1f MiB',
      [L.FramePeak / MiB, (HeapPeak - Before) / MiB, L.Skipped / MiB]));
    Must(L.FramePeak <= Cap, 'a graph reply of 40 MiB is never held in full');
    Must(HeapPeak - Before <= Cap, 'nor anywhere else on the heap');
    // This lane takes any size, so it may get an empty text: the reply cannot be used.
    Must(Settled and (Lane.Bytes = 0) and (Lane.Received <= 1), 'the graph request is settled and got no byte of the reply');

    // The editor's own reply of that shape is valid work while no graph reply is owed.
    Call := W.Ask('t/mute');
    W.Tell('t/big', Format('{"last":true,"id":%d,"total":%d}', [Call.Id, Huge]));
    Await(Ended, 30000);
    Keep(Call.Once and (Call.Error = '') and (StrToIntDef(Call.Text, 0) > Huge - 200), 'the same reply for the editor arrives whole');

    // While one is owed, small replies of either kind still find their owner.
    W.Client.SideRequest('g', '{"pressure":{"mute":true}}');
    Call := W.Ask('t/mute');
    W.Tell('t/big', Format('{"last":true,"id":%d,"total":%d}', [Call.Id, 2 * MiB]));
    Await(Ended, 20000);
    Keep(Call.Once and (Call.Error = '') and (StrToIntDef(Call.Text, 0) > 2 * MiB - 200),
      'an editor reply of 2 MiB, result first, arrives while a graph reply is owed');
    Call := W.Ask('t/mute');
    Other := W.Ask('t/mute');
    W.Tell('t/big', Format('{"last":true,"id":%d,"total":%d}', [Call.Id, Huge]));
    W.Write(Framed(Format('{"jsonrpc":"2.0","id":%d,"result":"other"}', [Other.Id])));
    Await(Both, 30000);
    Keep(Call.Once and Other.Once, 'an editor reply of 40 MiB meanwhile is delivered or refused, never silent');
    Keep(W.Works, 'the connection works at the end');
  finally W.Free end;
  Keep((Lane.Downs = 1) and (Lane.Taken = Lane.Received + Lane.DroppedCount), 'every reply offered to the graph ended once');
  Hold := nil;

  H := THost.Create;
  try
    S := H.Open('a.cpp');
    Keep(H.Run('{"last":true,"total":200000}') and (H.Last = goAnswered), 'a small graph reply with its result first is answered');
    Keep(H.Run('{"last":true,"total":' + IntToStr(Huge) + '}', 4000) and (H.Last <> goAnswered) and (H.Last <> goTimedOut),
      'the large one ends its ticket with an outcome of its own, ' + OutcomeName[H.Last]);
    Await(Free, 10000);
    Must(S.Load.FramePeak <= Cap, Format('the graph''s own lane refuses it before it is held, frame peak %.1f MiB', [S.Load.FramePeak / MiB]));
    Keep(H.Broker.Stored.Peak <= 200000, 'and it never counts as stored');
    Keep(H.Broker.Stored.Stored = 0, 'no graph storage is left');
    Keep(H.Run('{"total":3000}') and (H.Last = goAnswered), 'the graph goes on');
    Keep(H.EveryTicketOnce(3) and (S.State = csReady), 'each ticket ended once');
  finally H.Free end;
end;

end.
