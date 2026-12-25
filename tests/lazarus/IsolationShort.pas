// SPDX-License-Identifier: GPL-2.0-or-later
// Harness only. Live scenarios of short graph requests. Apart from IsolationMethods,
// because the build of M7 has no graph broker but needs the same fixtures.
unit IsolationShort;

{$mode delphi}{$H+}

interface

uses IsolationScenarios;

// The rest of the editor's commands, see TBench.Live, beside a symbol search. That is
// no short request, and Pyright's answer is longer than the limit. So only the bench has it.
procedure AddCommands;

implementation

uses SysUtils, Classes, StrUtils, fpjson, FpcFiles, LspClient;

function Document(const Path: String): String;
begin Result := '"textDocument":{"uri":"' + PathToUri(Path) + '"}' end;

const
  ClosedFiles = 2000;     // more than a run has attempts
  ClosedFunctions = 200;  // about 10 KB
  TinyCallers = 150;      // in unit0..9

function OneItem(const R: TReplyFacts): Boolean;
begin Result := (R.Items = 1) and (R.Files = 1) and (R.Bytes < 4096) end;

function AtCall(const F: TLiveFixture; Attempt: Integer): String;
begin Result := '{' + F.Uri + ',' + F.At + '}' end;

function ItemOnly(const F: TLiveFixture; Attempt: Integer): String;
begin Result := '{"item":' + F.Item + '}' end;

function NamedArea(Item: TJSONObject): Boolean;
begin Result := AnsiEndsStr('area', Item.Get('name', '')) end;

function IntoShapes(Item: TJSONObject): Boolean;
var Uri: String;
begin
  Uri := Item.Get('uri', Item.Get('targetUri', ''));
  Result := Pos('/shapes.', Uri) > 0;
end;

function CallsAreaTwice(Item: TJSONObject): Boolean;
begin
  Result := (Item.Find('fromRanges') is TJSONArray) and (Item.Arrays['fromRanges'].Count = 2) and
    (Item.Find('to') is TJSONObject) and NamedArea(Item.Objects['to']);
end;

// The function around the call at F.At. Every one has its name at column 4.
function FirstCaller(const F: TLiveFixture): String;
begin
  Result := '{' + F.Uri + ',' + Copy(F.At, 1, Pos(',', F.At)) + '"character":4}}';
end;

function ClosedName(const F: TLiveFixture; N: Integer): String;
begin Result := F.Root + 'closed\part' + IntToStr(N) + F.Ext end;

procedure WriteClosed(const F: TLiveFixture);
var I, K: Integer; Text: String;
begin
  ForceDirectories(F.Root + 'closed');
  Text := '';
  for K := 0 to ClosedFunctions - 1 do Text := Text + Format('def closed_part_%d(n: int): return n + %d'#10, [K, K]);
  for I := 1 to ClosedFiles do TFile.WriteAllText(ClosedName(F, I), Text);
end;

function ClosedOutline(const F: TLiveFixture; Attempt: Integer): String;
begin
  // A file read twice would be measured as a file already read.
  if Attempt > ClosedFiles then raise Exception.Create('FAIL more attempts than closed files');
  Result := '{' + Document(ClosedName(F, Attempt)) + '}';
end;

function ClosedOk(const R: TReplyFacts): Boolean;
begin Result := R.Items = 2 * ClosedFunctions end; // each with its parameter

function TinyLines(Part: Integer; const Args: String): String;
var I: Integer;
begin
  Result := '';
  for I := 0 to TinyCallers div 10 - 1 do
    Result := Result + Format('int tiny_call_%d%s { return tiny_hub(); }'#10, [100 * Part + I, Args]);
end;

procedure WriteTiny(const F: TLiveFixture);
var I: Integer; Lines: TStringList; Text, Args: String;
begin
  if F.Kind = 'c' then Args := '(void)' else Args := '()';
  Lines := TStringList.Create;
  try
    // The last line of the header takes the edits, so it stays the last.
    Lines.LineBreak := #10;
    Lines.TrailingLineBreak := False;
    Lines.LoadFromFile(F.OtherFile);
    Lines.Insert(1, 'int tiny_hub' + Args + ';');
    Lines.SaveToFile(F.OtherFile);
  finally Lines.Free end;
  for I := 0 to 9 do begin
    Text := TFile.ReadAllText(F.Root + 'unit' + IntToStr(I) + F.Ext);
    if I = 0 then Text := Text + 'int tiny_hub' + Args + ' { return 1; }'#10;
    Text := Text + TinyLines(I, Args);
    TFile.WriteAllText(F.Root + 'unit' + IntToStr(I) + F.Ext, Text);
  end;
end;

function TinyHub(const F: TLiveFixture): String;
begin Result := '{' + Document(F.OtherFile) + ',"position":{"line":1,"character":4}}' end;

// Without the index clangd knows none of these callers, so run it with the index.
// 100000 bytes is the bound of the size check in IsolationMethods.
function TinyOk(const R: TReplyFacts): Boolean;
begin
  Result := R.Indexed and (R.Items = TinyCallers) and (R.Files = 10) and (R.Bytes <= 100000);
end;

function UseQuery(const F: TLiveFixture; Attempt: Integer): String;
begin Result := '{"query":"use"}' end;

function SymbolsOk(const R: TReplyFacts): Boolean;
begin Result := FindScenario('symbols')^.Check(R) end;

procedure AddCommands;
var S: TLiveScenario;
begin
  S := Default(TLiveScenario);
  S.OnlyNamed := True;
  S.Kinds := 'cpp,c,py';
  S.Name := 'commands'; S.Method := 'workspace/symbol';
  S.Params := UseQuery; S.Place := 'location.uri'; S.Check := SymbolsOk;
  AddScenario(S);
end;

procedure AddLive;
var S: TLiveScenario;
begin
  S := Default(TLiveScenario);
  S.OnlyNamed := True;
  S.Kinds := 'cpp,c,py';
  S.Name := 'definition'; S.Method := 'textDocument/definition';
  S.Params := AtCall; S.Place := 'uri|targetUri'; S.ItemOk := IntoShapes; S.Check := OneItem;
  AddScenario(S);
  S.Name := 'prepare'; S.Method := 'textDocument/prepareCallHierarchy';
  S.Place := 'uri'; S.ItemOk := NamedArea;
  AddScenario(S);
  S.Name := 'outgoing'; S.Method := 'callHierarchy/outgoingCalls';
  S.Params := ItemOnly; S.ItemAt := FirstCaller; S.Place := 'to.uri'; S.ItemOk := CallsAreaTwice;
  AddScenario(S);
  S := Default(TLiveScenario);
  S.OnlyNamed := True;
  S.Kinds := 'py';
  S.Name := 'closed-outline'; S.Method := 'textDocument/documentSymbol';
  S.Params := ClosedOutline; S.Check := ClosedOk; S.Prepare := WriteClosed;
  AddScenario(S);
  S := Default(TLiveScenario);
  S.OnlyNamed := True;
  S.Kinds := 'cpp,c';
  S.Name := 'sized-incoming'; S.Method := 'callHierarchy/incomingCalls';
  S.Params := ItemOnly; S.ItemAt := TinyHub; S.Place := 'from.uri'; S.Check := TinyOk; S.Prepare := WriteTiny;
  AddScenario(S);
end;

initialization
  AddLive;
end.
