// SPDX-License-Identifier: GPL-2.0-or-later
// Does the parser ever find deeper brackets, or take more memory, than TJsonWatch
// said before it ran? Compares the watch with fpjson itself, then sends the texts
// that once deceived it through a real pipe.
unit FrameGuardTests;

{$mode delphi}{$H+}{$modeswitch nestedprocvars}

interface

procedure RunFrameGuards(Seed: Integer);

implementation

uses Windows, SysUtils, Classes, fpjson, jsonscanner, jsonparser, jsonreader, LspFrames, LspClient, LspLocations, TransportPeer, TransportKit;

type
  // The parser of the product without a tree, so any depth can be looked at.
  TDepthReader = class(TBaseJSONReader)
  private
    FDepth: Integer;
  protected
    procedure KeyValue(const AKey: TJSONStringType); override;
    procedure StringValue(const AValue: TJSONStringType); override;
    procedure NullValue; override;
    procedure FloatValue(const AValue: Double); override;
    procedure BooleanValue(const AValue: Boolean); override;
    procedure NumberValue(const AValue: TJSONStringType); override;
    procedure IntegerValue(const AValue: Integer); override;
    procedure Int64Value(const AValue: Int64); override;
    procedure QWordValue(const AValue: QWord); override;
    procedure StartArray; override;
    procedure StartObject; override;
    procedure EndArray; override;
    procedure EndObject; override;
  public
    Deepest, Items: Integer;
    procedure Execute;
  end;

procedure TDepthReader.KeyValue(const AKey: TJSONStringType); begin end;
procedure TDepthReader.StringValue(const AValue: TJSONStringType); begin Inc(Items) end;
procedure TDepthReader.NullValue; begin Inc(Items) end;
procedure TDepthReader.FloatValue(const AValue: Double); begin Inc(Items) end;
procedure TDepthReader.BooleanValue(const AValue: Boolean); begin Inc(Items) end;
procedure TDepthReader.NumberValue(const AValue: TJSONStringType); begin end;
procedure TDepthReader.IntegerValue(const AValue: Integer); begin Inc(Items) end;
procedure TDepthReader.Int64Value(const AValue: Int64); begin Inc(Items) end;
procedure TDepthReader.QWordValue(const AValue: QWord); begin Inc(Items) end;

procedure TDepthReader.StartArray;
begin
  Inc(Items);
  Inc(FDepth);
  if FDepth > Deepest then Deepest := FDepth;
end;

procedure TDepthReader.StartObject; begin StartArray end;
procedure TDepthReader.EndArray; begin Dec(FDepth) end;
procedure TDepthReader.EndObject; begin Dec(FDepth) end;
procedure TDepthReader.Execute; begin DoExecute end;

function Repeated(const S: String; Count: Integer; const Between: String = ''): String;
var B: TStringBuilder; I: Integer;
begin
  B := TStringBuilder.Create;
  try
    for I := 1 to Count do begin
      if I > 1 then B.Append(Between);
      B.Append(S);
    end;
    Result := B.ToString;
  finally B.Free end;
end;

// Pieces: 0 for the whole text at once, else the longest piece.
procedure Watch(out W: TJsonWatch; const S: String; Piece: Integer = 0);
var At, Size: Integer;
begin
  W.Reset;
  At := 1;
  while At <= Length(S) do begin
    Size := Length(S) - At + 1;
    if (Piece > 0) and (Size > Piece) then Size := Piece;
    W.Read(@S[At], Size);
    Inc(At, Size);
  end;
end;

procedure Parse(const S: String; out Depth, Items: Integer);
var R: TDepthReader;
begin
  R := TDepthReader.Create(S, [joUTF8]);
  try
    try R.Execute except on Exception do end;
    Depth := R.Deepest;
    Items := R.Items;
  finally R.Free end;
end;

// Texts whose brackets the parser counts differently have to be refused.
procedure Tricks;
const
  Open = '[[[[[[[[[[';
  Hidden = Open + '",'; // in a string that ends before the text does
  Breaks: array[0..2] of String = (#10, #13, #13#10);
var Break: String; Refused, Deceived: Integer;

  procedure Look(const What, S: String; Refuse: Boolean);
  var W, V: TJsonWatch; Depth, Items, Piece: Integer; Same: Boolean;
  begin
    Watch(W, S);
    Same := True;
    for Piece := 1 to 3 do begin
      Watch(V, S, Piece);
      if (V.Unsure <> W.Unsure) or (V.Whole <> W.Whole) or (V.Cost <> W.Cost) or (V.Deepest <> W.Deepest) then Same := False;
    end;
    Parse(S, Depth, Items);
    if Depth > W.Deepest then Inc(Deceived);
    if W.Unsure then Inc(Refused);
    if not Same or (W.Unsure <> Refuse) or ((Depth > W.Deepest) and not W.Unsure) then
      Must(False, Format('%s: refused %d, the watch saw depth %d and the parser %d, pieces agree %d', [What, Ord(W.Unsure), W.Deepest, Depth, Ord(Same)]));
  end;

  // The parser itself stops before it finds more.
  procedure Parser(const What, S: String);
  var W: TJsonWatch; Depth, Items: Integer;
  begin
    Watch(W, S);
    Parse(S, Depth, Items);
    if Depth > W.Deepest then Must(False, Format('%s: the watch saw depth %d and the parser %d', [What, W.Deepest, Depth]));
  end;

begin
  Refused := 0;
  Deceived := 0;
  for Break in Breaks do begin
    Look('a break in a string', '{"result":["' + Break + '",",' + Hidden, True);
    Look('after an escaped quote', '{"result":["\"' + Break + '",",' + Hidden, True);
    Look('after an escaped backslash', '{"result":["\\' + Break + '",",' + Hidden, True);
    Look('after a surrogate', '{"result":["\ud800' + Break + '",",' + Hidden, True);
    Look('in a name', '{"' + Break + '":1,"a":["b","[' + Hidden, True);
    Look('in a top-level string', '"' + Break + '",' + Hidden, True);
    Look('in the ID', '{"id":"' + Break + '","result":[' + Hidden, True);
    Look('on many lines', '{"result":[' + Repeated('"' + Break + '"', 40, ',') + ',"' + Hidden, True);
    Look('a zero byte behind it', '{"result":["' + Break + '",",' + Hidden + #0']}', True);
    Look('a zero byte in a string', '{"result":["' + Break + '","'#0'"]}', False);
    Parser('a backslash and a break', '{"result":["\' + Break + '",",' + Hidden);
    Look('text behind the message', '{"result":["' + Break + '"]}x', True);
    // Complete messages are accepted, as they always were.
    Look('complete', '{"result":["' + Break + '",",' + Open + '"]}', False);
    Look('complete, blanks behind it', '{"result":["' + Break + '",",' + Open + '"]} ' + Break, False);
    Look('breaks between values only', '{' + Break + '"result":[' + Break + Open, False);
  end;
  Look('single quotes', '{"result":[''"'',' + Open + '"', True);
  Look('a name without quotes', '{a:[' + Open, True);
  Parser('a line comment', '{"result":[//"'#10 + Open);
  Look('a block comment', '{"result":[/*"*/' + Open, False);
  Look('a byte order mark', #$EF#$BB#$BF'{"result":[' + Open + '"', False);
  Look('a zero byte between values', '{"result":[1,'#0 + Open, False);
  Look('a zero byte and a line behind it', '{"result":[1,'#0#10 + Open, False);
  Look('a tab in a string', '{"result":["'#9'",",' + Open, False);
  Must(Deceived >= 15, Format('%d texts have brackets that the watch takes for text', [Deceived]));
  Must(Refused >= Deceived, Format('%d texts are refused before the parser sees them', [Refused]));
end;

// The same with random texts, whole ones too.
procedure Fuzz(Count: Integer);
const Tokens: array[0..35] of String = ('[', '[', '[', '{', '{', ']', ']', '}', '}', ',', ',', ',', ':', '"', '"', '"a":', '"b":', '""', '"x"',
  '\"', '\\', '\', #10, #13, #13#10, '''', '0', '1.5', 'null', 'true', 'x', #0, '//', #9, '"'#10'",', '"'#13'"');
var I, K, N, Times, Depth, Items, Passed, Whole, Deceived, Bad, Finished: Integer; S, T, Closing: String; W: TJsonWatch;

  // A valid value with raw breaks in its strings and names.
  function Value(Level: Integer): String;
  var J: Integer;
  begin
    case Random(5 - 2 * Ord(Level > 5)) of
      0: Result := '"' + Tokens[Random(12)] + #10 + Tokens[Random(13)] + '"';
      1: Result := '"\"' + Tokens[Random(12)] + #13'\\"';
      2: Result := '17';
      3: begin
        Result := '[' + Value(Level + 1);
        for J := 1 to Random(4) do Result := Result + ',' + #10 + Value(Level + 1);
        Result := Result + ']';
      end;
    else
      Result := '{"'#10 + Tokens[Random(9)] + '":' + Value(Level + 1);
      for J := 1 to Random(4) do Result := Result + ',"' + IntToStr(J) + #13'":' + Value(Level + 1);
      Result := Result + '}';
    end;
  end;

begin
  Passed := 0; Whole := 0; Deceived := 0; Bad := 0; Finished := 0;
  for I := 1 to Count do begin
    if Random(4) = 0 then begin
      S := '{"id":1,"result":' + Value(1) + '}';
      Closing := S;
      if Random(2) = 0 then S[1 + Random(Length(S))] := Tokens[Random(36)][1]
      else if Random(3) = 0 then SetLength(S, Random(Length(S)));
      if S = Closing then Inc(Finished);
    end else begin
      case Random(4) of
        0: S := '{"id":1,"result":';
        1: S := '[';
        2: S := '{"a":["';
      else S := '';
      end;
      for K := 1 to 1 + Random(14) do begin
        T := '';
        for N := 1 to 1 + Random(5) do T := T + Tokens[Random(Length(Tokens))];
        Times := 1;
        if Random(4) = 0 then Times := 1 + Random(20);
        for N := 1 to Times do S := S + T;
      end;
    end;
    Watch(W, S);
    Parse(S, Depth, Items);
    if W.Unsure then begin
      if Depth > W.Deepest then Inc(Deceived);
      Continue;
    end;
    Inc(Passed);
    if W.Whole then Inc(Whole);
    // Every value costs something, so no more of them than the estimate allows.
    if (Depth > W.Deepest) or (Int64(Items) * 40 > W.Cost) then begin
      Inc(Bad);
      if Bad <= 3 then Must(False, Format('depth %d and %d, %d values for %d bytes, whole %d: %s', [W.Deepest, Depth, Items, W.Cost, Ord(W.Whole),
        StringToJSONString(Copy(S, 1, 300))]));
    end;
  end;
  Must(Bad = 0, Format('%d random texts passed, %d of them whole, and none holds more than the watch saw', [Passed, Whole]));
  Must((Deceived > 0) and (Whole > Finished div 2), Format('%d others would have deceived it', [Deceived]));
end;

// The estimate against the heap that the parsed tree takes.
procedure Estimates;
var Lowest, Highest: Double; LowText, HighText: String;

  procedure Weigh(const What, Body: String);
  var W: TJsonWatch; Tree: TJSONData; Before, Used: Int64; Ratio: Double;
  begin
    Watch(W, Body);
    Before := GetFPCHeapStatus.CurrHeapUsed;
    Tree := GetJSON(Body, True);
    Used := GetFPCHeapStatus.CurrHeapUsed - Before;
    Tree.Free;
    Ratio := W.Cost / Used;
    if Ratio < Lowest then begin Lowest := Ratio; LowText := What end;
    if Ratio > Highest then begin Highest := Ratio; HighText := What end;
  end;

  procedure Report(const Kind: String);
  begin
    Must(Lowest >= 1, Format('%s: the estimate is %.3f (%s) to %.3f (%s) of the heap', [Kind, Lowest, LowText, Highest, HighText]));
    Lowest := 1000;
    Highest := 0;
  end;

  // A list grows in steps, so its length decides how much of it is unused.
  procedure Lists(const Kind, Item: String);
  var N: Integer;
  begin
    for N := 1 to 200 do Weigh(IntToStr(N) + ' in a list', '[' + Repeated('[' + Repeated(Item, N, ',') + ']', 60, ',') + ']');
    Report(Kind);
  end;

  function Any(Level: Integer): String;
  var J: Integer;
  begin
    case Random(8 - 3 * Ord(Level > 5)) of
      0: Result := IntToStr(Random(1000));
      1: Result := '"' + StringOfChar('s', Random(60)) + '"';
      2: Result := 'null';
      3: Result := '[]';
      4: Result := '{}';
      5, 6: begin
        Result := '[' + Any(Level + 1);
        for J := 1 to Random(7) do Result := Result + ',' + Any(Level + 1);
        Result := Result + ']';
      end;
    else
      Result := '{"":' + Any(Level + 1);
      for J := 1 to Random(6) do Result := Result + ',"' + StringOfChar('n', Random(20)) + IntToStr(J) + '":' + Any(Level + 1);
      Result := Result + '}';
    end;
  end;

var N, Size, I: Integer; S: String;
begin
  Lowest := 1000;
  Highest := 0;
  Lists('numbers', '0');
  Lists('large numbers', '12345678901');
  Lists('fractions', '1.5');
  Lists('words', 'null');
  Lists('empty strings', '""');
  Lists('empty lists', '[]');
  Lists('empty objects', '{}');
  Lists('lists of one', '[0]');
  Lists('objects of one', '{"a":0}');
  for Size := 1 to 600 do begin
    S := '"' + StringOfChar('x', Size) + '"';
    for N := 0 to 2 do Weigh(Format('%d of %d characters', [13 + 16 * N, Size]), '[' + Repeated('[' + Repeated(S, 13 + 16 * N, ',') + ']', 8, ',') + ']');
  end;
  Report('strings');
  for N := 200 to 2000 do Weigh(IntToStr(N) + ' in one list', '[' + Repeated('null', N, ',') + ']');
  for N := 1 to 60 do Weigh(IntToStr(N * 5003) + ' in one list', '[' + Repeated('null', N * 5003, ',') + ']');
  Report('long lists');
  for Size := 1 to 400 do Weigh(IntToStr(Size * 101) + ' characters', '[' + Repeated('"' + StringOfChar('x', Size * 101) + '"', 29, ',') + ']');
  Report('long strings');
  for Size := 1 to 200 do Weigh(IntToStr(Size) + ' of \u20ac', '[' + Repeated('"' + Repeated('\u20ac', Size) + '"', 29, ',') + ']');
  Report('escaped strings');
  for N := 1 to 1500 do Weigh('number ' + IntToStr(N), '[' + Any(1) + ',' + Any(1) + ',' + Any(1) + ',' + Any(1) + ']');
  Report('random values');
  for N := 1 to 150 do
    for Size := 0 to 6 do begin
      S := '';
      for I := 1 to N do S := S + ',"' + IntToStr(I) + StringOfChar('n', Size * 9) + '":0';
      Weigh(Format('%d members, names of about %d', [N, Size * 9 + 2]), '[' + Repeated('{' + Copy(S, 2, MaxInt) + '}', 20, ',') + ']');
    end;
  Report('members');
  S := '{"uri":"file:///c%3A/src/a.cpp","range":{"start":{"line":1,"character":2},"end":{"line":3,"character":4}}}';
  for N := 1 to 200 do Weigh(IntToStr(N), '[' + Repeated(S, N * 20, ',') + ']');
  Report('locations');
end;

// Only a whole number names a request, however it is written.
procedure Ids;

  function Direct(const Id: String): Boolean;
  var S: String; Tree: TJSONObject;
  begin
    S := '{"jsonrpc":"2.0","id":' + Id + ',"result":[]}';
    Tree := ReadLocationReply(PAnsiChar(S), Length(S), 7);
    Result := Tree <> nil;
    Tree.Free;
  end;

begin
  Must(Direct('7') and not Direct('8') and not Direct('-7') and not Direct('"7"'), 'the direct reader takes the ID it was given');
  Must(not Direct('7.4') and not Direct('6.5') and not Direct('7.5') and not Direct('69999999999e-10'), 'a fraction is not the ID beside it');
  Must(Direct('7.0') and Direct('7e0') and Direct('70e-1'), 'a whole number in another spelling is');
end;

// Through a real client.
procedure Pipe;
var W: TWire;

  procedure Send(const What: String; const Hidden: String; Most: Integer);
  var Call: TCall; Peak: Int64;
    function Ended: Boolean; begin Result := Call.Freed > 0 end;
  begin
    Call := W.Ask('t/mute');
    ResetPeak;
    Peak := HeapUsed;
    W.Write(Framed('{"jsonrpc":"2.0","id":' + IntToStr(Call.Id) + ',"result":["'#10'",",' + Hidden + '",'));
    Await(Ended, 20000);
    Peak := HeapPeak - Peak;
    Must(Call.Once and Call.Failed, What + ': one error, "' + Call.Error + '"');
    Must(Peak < Int64(Most) * 1024 * 1024, Format('%s: at most %d MiB of heap, it took %.1f', [What, Most, Peak / 1024 / 1024]));
    Must(W.Works, What + ': the client still works');
  end;

begin
  CountHeap;
  W := TWire.Create;
  try
    Must(W.Works, 'the client works');
    Send('a million lists that look like text', Repeated('[],', 1000000), 40);
    Send('100,000 levels that look like text', StringOfChar('[', 100000), 10);
  finally W.Free end;
end;

procedure RunFrameGuards(Seed: Integer);
begin
  RandSeed := Seed;
  Ids;
  Tricks;
  Fuzz(40000);
  Estimates;
  Pipe;
end;

end.
