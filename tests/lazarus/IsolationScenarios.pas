// SPDX-License-Identifier: GPL-2.0-or-later
// Harness only. The graph requests of the live runs, one record for each. The
// schedule knows none of them by name, so a new one is added from another unit:
// call AddScenario in its initialization, name the unit in IsolationBench.lpr,
// and give the report the same check (LIVE in report_isolation.py).
unit IsolationScenarios;
{$mode delphi}{$H+}

interface
uses SysUtils, Classes, fpjson;

type
  // The project that Live has written and opened.
  TLiveFixture = record
    Kind: String; // cpp, c or py
    Indexed: Boolean;
    Root: String; // folder with a backslash at the end
    Ext, MainFile, OtherFile: String; // OtherFile defines area() and is edited by edit-*
    // JSON pieces. Item comes from the server and is empty in Prepare.
    Uri: String;  // "textDocument":{...} of the main file
    At: String;   // "position":{...} of a call of area() in the main file
    Item: String; // the call hierarchy item of area(), as the server wrote it
  end;

  // What arrived on the wire, also if the broker threw it away.
  TReplyFacts = record
    Kind: String;
    Indexed: Boolean;
    Limit: Integer; // clangd's --limit-references, 0: none
    Bytes, Items, Files: Integer; // Files: different URIs
  end;

  TLiveScenario = record
    // Lower case, digits and '-'. A name that begins with 'edit-' is asked right
    // after an edit of OtherFile, which every other open file includes.
    Name, Method: String;
    Kinds: String; // 'cpp,c,py'
    // Attempt counts from 1 and never repeats within a process.
    Params: function(const F: TLiveFixture; Attempt: Integer): String;
    // JSON path of the URI in one item, '' if items have none. 'uri|targetUri' takes
    // the first that exists. A reply that is one object counts as one item.
    Place: String;
    ItemOk: function(Item: TJSONObject): Boolean; // may be nil
    // A wrong reply fails the run. It is asked for every complete reply.
    Check: function(const R: TReplyFacts): Boolean;
    // Writes more files before the server starts. May be nil. Root, Ext, MainFile and
    // OtherFile are known. Sources with that extension in Root enter clangd's database.
    Prepare: procedure(const F: TLiveFixture);
    OnlyNamed: Boolean; // not part of a run without a scenario list
    // Params of one prepareCallHierarchy, sent once when the server is ready. Its first
    // item is then F.Item for this scenario. Nil: F.Item is that of area().
    ItemAt: function(const F: TLiveFixture): String;
  end;
  PLiveScenario = ^TLiveScenario;

var
  LiveScenarios: array of TLiveScenario;

procedure AddScenario(const S: TLiveScenario);
function FindScenario(const Name: String): PLiveScenario;
function ScenarioFits(const S: TLiveScenario; const Kind: String): Boolean;

implementation
uses StrUtils;

procedure AddScenario(const S: TLiveScenario);
begin
  if FindScenario(S.Name) <> nil then raise Exception.Create('FAIL second scenario ' + S.Name);
  if not Assigned(S.Params) or not Assigned(S.Check) then raise Exception.Create('FAIL unfinished scenario ' + S.Name);
  SetLength(LiveScenarios, Length(LiveScenarios) + 1);
  LiveScenarios[High(LiveScenarios)] := S;
end;

function FindScenario(const Name: String): PLiveScenario;
var I: Integer;
begin
  for I := 0 to High(LiveScenarios) do
    if LiveScenarios[I].Name = Name then Exit(@LiveScenarios[I]);
  Result := nil;
end;

function ScenarioFits(const S: TLiveScenario; const Kind: String): Boolean;
begin
  Result := Pos(',' + Kind + ',', ',' + S.Kinds + ',') > 0;
end;

{ The first six }

// The fixture has 300 local callers and 40 x 25 others, with two uses each.
function Full(const R: TReplyFacts): Boolean;
begin Result := R.Indexed or (R.Kind = 'py') end;

function Bounded(const R: TReplyFacts): Boolean;
begin Result := (R.Bytes >= R.Items * 32) and (R.Bytes <= 8 * 1024 * 1024) end;

function DocumentOnly(const F: TLiveFixture; Attempt: Integer): String;
begin Result := '{' + F.Uri + '}' end;

function UseQuery(const F: TLiveFixture; Attempt: Integer): String;
begin Result := '{"query":"use"}' end;

function UsesAt(const F: TLiveFixture; Attempt: Integer): String;
begin Result := '{' + F.Uri + ',' + F.At + ',"context":{"includeDeclaration":true}}' end;

function OfItem(const F: TLiveFixture; Attempt: Integer): String;
begin Result := '{"item":' + F.Item + '}' end;

function OutlineOk(const R: TReplyFacts): Boolean;
begin Result := Bounded(R) and (R.Items >= 300) and (R.Files = 1) end;

// clangd's symbol search stops at 300 on purpose.
function SymbolsOk(const R: TReplyFacts): Boolean;
begin
  if R.Kind = 'py' then Result := (R.Items = 1300) and (R.Files = 41)
  else Result := (R.Items = 300) and (R.Files >= 1) and (R.Files <= 41);
  Result := Result and Bounded(R);
end;

function ReferencesOk(const R: TReplyFacts): Boolean;
begin
  // To clangd a header is C++, so without the index it finds no declaration for C.
  if not Full(R) then Result := (R.Items = 601 - Ord(R.Kind = 'c')) and (R.Files = 2 - Ord(R.Kind = 'c'))
  // The product's limit of 2000 counts the 600 uses of the open file twice.
  else if R.Limit <> 0 then Result := (R.Limit = 2000) and (R.Items = 1400) and (R.Files = 18)
  else Result := (R.Items = 2601) and (R.Files = 42);
  Result := Result and Bounded(R);
end;

function CallersOk(const R: TReplyFacts): Boolean;
begin
  if Full(R) then Result := (R.Items = 1300) and (R.Files = 41)
  else Result := (R.Items = 300) and (R.Files = 1);
  Result := Result and Bounded(R);
end;

function Named(Item: TJSONObject): Boolean;
begin Result := Item.Find('name') <> nil end;

// Pyright lists each place twice, so different places count.
function TwoSites(Item: TJSONObject): Boolean;
var Places: TJSONData; Seen: String; I, Count: Integer; At: String;
begin
  Places := Item.Find('fromRanges');
  if not (Places is TJSONArray) then Exit(False);
  Seen := '';
  Count := 0;
  for I := 0 to Places.Count - 1 do begin
    At := '|' + Places.Items[I].GetPath('start').AsJSON + '|';
    if Pos(At, Seen) = 0 then Inc(Count);
    Seen := Seen + At;
  end;
  Result := Count = 2;
end;

procedure AddFirst;
var S: TLiveScenario; Edit: String;
begin
  S := Default(TLiveScenario);
  S.Kinds := 'cpp,c,py';
  S.Name := 'outline'; S.Method := 'textDocument/documentSymbol';
  S.Params := DocumentOnly; S.ItemOk := Named; S.Check := OutlineOk;
  AddScenario(S);
  S.Name := 'symbols'; S.Method := 'workspace/symbol';
  S.Params := UseQuery; S.Place := 'location.uri'; S.ItemOk := nil; S.Check := SymbolsOk;
  AddScenario(S);
  for Edit in TStringArray.Create('', 'edit-') do begin
    S.Kinds := 'cpp,c'; // the product never sends references to Pyright for the graph
    S.Name := Edit + 'references'; S.Method := 'textDocument/references';
    S.Params := UsesAt; S.Place := 'uri'; S.ItemOk := nil; S.Check := ReferencesOk;
    AddScenario(S);
    S.Kinds := 'cpp,c,py';
    S.Name := Edit + 'incoming'; S.Method := 'callHierarchy/incomingCalls';
    S.Params := OfItem; S.Place := 'from.uri'; S.ItemOk := TwoSites; S.Check := CallersOk;
    AddScenario(S);
  end;
end;

initialization
  AddFirst;
end.
