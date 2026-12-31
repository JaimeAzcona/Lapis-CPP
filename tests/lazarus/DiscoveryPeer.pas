// SPDX-License-Identifier: GPL-2.0-or-later
// A language server for DiscoveryTests. Its language has functions that begin with
// "int name(" in the first column and end with "}" there, and calls "name(" in them. With
// "def name(" they end with the last line that is indented. So a test knows every true
// relationship. A control file says how it misbehaves:
// "method|word|number" in each line, "*" for every method. Words: delay, mute, error,
// huge, twice (every item two times), nowhere (calls without places), alias (a symbol
// of the call hierarchy is called a module), closed (the same, in a file that is not
// open), number (the server gives a symbol another number), shift (definitions are a line
// too low), both only for one name if it stands in place of the number, outside (one more call at a place that the text does not have), broken (one more
// item with a number that is none), dependent (the syntax tree has no function at the
// place), bound (one mark binds the name), unmarked (a mark is missing) and crash (once, then the line is ignored).
unit DiscoveryPeer;

{$mode delphi}{$H+}

interface

procedure RunDiscoveryPeer;

implementation

uses Windows, Classes, SysUtils, StrUtils, Generics.Collections, fpjson, jsonparser, LspClient;

type
  TFunction = record Uri: String; Name: UnicodeString; Line, Last, LastSize: Integer end;
  TPlace = record Uri: String; Line, First: Integer; Name: UnicodeString; Owner: Integer; Declared: Boolean end;

var
  Input, Output: THandle;
  Nowhere, Alias, Closed, Outside, Dependent, Bound, Unmarked: Boolean;
  Number, Shift: String; // a name, or * for all
  Texts: TDictionary<String, String>;
  Functions: TArray<TFunction>;
  Places: TArray<TPlace>;

procedure Send(Value: TJSONObject);
var S: String; Done: DWORD; P: Integer;
begin
  S := Value.AsJSON;
  Value.Free;
  S := 'Content-Length: ' + IntToStr(Length(S)) + #13#10#13#10 + S;
  P := 1;
  while P <= Length(S) do begin
    if not WriteFile(Output, S[P], Length(S) - P + 1, Done, nil) then Halt(1);
    Inc(P, Done);
  end;
end;

function Take(Size: Integer): String;
var Done: DWORD; P: Integer;
begin
  Result := '';
  SetLength(Result, Size);
  P := 1;
  while P <= Size do begin
    if not ReadFile(Input, Result[P], Size - P + 1, Done, nil) or (Done = 0) then Halt(0);
    Inc(P, Done);
  end;
end;

function NextMessage: TJSONObject;
var Head: String;
begin
  Head := '';
  while Copy(Head, Length(Head) - 3, 4) <> #13#10#13#10 do Head := Head + Take(1);
  Delete(Head, 1, Pos(':', Head));
  Result := GetJSON(Take(StrToInt(Trim(Copy(Head, 1, Pos(#13, Head) - 1)))), True) as TJSONObject;
end;

procedure Scan;
var Uri: String; Lines: TStringList; L, C, Start, Current: Integer; S: UnicodeString; F: TFunction; P: TPlace;
begin
  Functions := nil;
  Places := nil;
  Lines := TStringList.Create;
  try
    for Uri in Texts.Keys do begin
      Lines.Text := Texts[Uri];
      Current := -1;
      for L := 0 to Lines.Count - 1 do begin
        S := UTF8Decode(Lines[L]);
        if (Current >= 0) and (Copy(UTF8Decode(Lines[Functions[Current].Line]), 1, 4) = 'def ') and (S <> '') then
          if S[1] <> ' ' then Current := -1
          else begin Functions[Current].Last := L; Functions[Current].LastSize := Length(S) end;
        if (Copy(S, 1, 4) = 'int ') or (Copy(S, 1, 4) = 'def ') then begin
          F := Default(TFunction);
          F.Uri := Uri;
          F.Name := Copy(S, 5, Pos('(', S) - 5);
          F.Line := L;
          F.Last := L;
          F.LastSize := Length(S);
          Functions := Functions + [F];
          Current := High(Functions);
        end;
        C := 1;
        while C <= Length(S) do begin
          Start := C;
          while (C <= Length(S)) and (Ord(S[C]) < 128) and (AnsiChar(S[C]) in ['a'..'z', 'A'..'Z', '0'..'9', '_']) do Inc(C);
          if (C > Start) and (C <= Length(S)) and (S[C] = '(') then begin
            P.Uri := Uri;
            P.Line := L;
            P.First := Start - 1;
            P.Name := Copy(S, Start, C - Start);
            P.Owner := Current;
            P.Declared := (Start = 5) and ((Copy(S, 1, 4) = 'int ') or (Copy(S, 1, 4) = 'def '));
            Places := Places + [P];
          end;
          if C = Start then Inc(C);
        end;
        if (S = '}') and (Current >= 0) then begin
          Functions[Current].Last := L;
          Functions[Current].LastSize := 1;
          Current := -1;
        end;
      end;
    end;
  finally Lines.Free end;
end;

function Span(L1, C1, L2, C2: Integer): TJSONObject;
begin
  Result := TJSONObject.Create(['start', TJSONObject.Create(['line', L1, 'character', C1]),
    'end', TJSONObject.Create(['line', L2, 'character', C2])]);
end;

function NameSpan(const P: TPlace): TJSONObject;
begin
  Result := Span(P.Line, P.First, P.Line, P.First + Length(P.Name));
end;

function Item(const F: TFunction): TJSONObject;
begin
  Result := TJSONObject.Create(['name', UTF8Encode(F.Name), 'kind', 12, 'uri', F.Uri, 'range', Span(F.Line, 0, F.Last, F.LastSize),
    'selectionRange', Span(F.Line, 4, F.Line, 4 + Length(F.Name)), 'data', 'opaque-' + IntToStr(F.Line)]);
end;

function Means(const Word: String; const Name: UnicodeString): Boolean;
begin Result := (Word = '*') or ((Word <> '') and (Word = UTF8Encode(Name))) end;

function Answer(const Method: String; Params: TJSONObject): TJSONData;
var List, Ranges: TJSONArray; F: TFunction; P: TPlace; Name: UnicodeString; Uri: String; I, Line, Column: Integer;
begin
  Scan;
  List := TJSONArray.Create;
  Result := List;
  Name := '';
  if Params.Find('item') is TJSONObject then begin
    // It must come back exactly as it was sent.
    if Copy(Params.GetPath('item.data').AsString, 1, 7) <> 'opaque-' then Halt(9);
    Name := UTF8Decode(Params.GetPath('item.name').AsString);
  end else begin
    Uri := Params.GetPath('textDocument.uri').AsString;
    if Method = 'textDocument/documentLink' then begin
      if Pos('unit.cpp', Uri) > 0 then begin
        List.Add(TJSONObject.Create(['target', 'file:///Z:/sdk/api.h',
          'range', Span(8, 9, 8, 17)]));
        List.Add(TJSONObject.Create(['target', StringReplace(Uri, 'unit.cpp', 'API.h', []),
          'range', Span(9, 9, 9, 16)]));
        for I := 0 to 5 do
          if I <> 3 then
            List.Add(TJSONObject.Create(['target', StringReplace(Uri, 'unit.cpp', 'api.h', []),
              'range', Span(I, 9, I, 16 - 2 * Ord(I = 5))]));
        List.Add(TJSONObject.Create(['target', StringReplace(Uri, 'unit.cpp', 'alt/api.h', []),
          'range', Span(1, 9, 1, 16)]));
      end else if Pos('api.h', Uri) > 0 then
        List.Add(TJSONObject.Create(['target', StringReplace(Uri, 'api.h', 'base.h', []),
          'range', Span(0, 9, 0, 17)]));
      Exit;
    end;
    if Method = 'textDocument/documentSymbol' then begin
      for F in Functions do
        if F.Uri = Uri then
          List.Add(TJSONObject.Create(['name', UTF8Encode(F.Name), 'kind', 12,
            'location', TJSONObject.Create(['uri', F.Uri, 'range', Span(F.Line, 0, F.Last, F.LastSize)])]));
      Exit;
    end;
    if Method = 'textDocument/ast' then begin
      // One node, for exactly the name that is asked for.
      List.Free;
      for P in Places do
        if (P.Uri = Uri) and (Params.GetPath('range').AsJSON = NameSpan(P).AsJSON) then
          Exit(TJSONObject.Create(['role', 'expression', 'kind', IfThen(Dependent, 'UnresolvedLookup', 'DeclRef'),
            'detail', UTF8Encode(P.Name), 'arcana', 'DeclRefExpr', 'range', NameSpan(P)]));
      Exit(TJSONNull.Create);
    end;
    Line := Params.GetPath('position.line').AsInteger;
    Column := Params.GetPath('position.character').AsInteger;
    if (Method = 'textDocument/definition') and (Pos('client.py', Uri) > 0) then begin
      if Line = 7 then List.Add(TJSONObject.Create(['uri', StringReplace(Uri, 'client.py', 'lib.py', []),
        'location', TJSONObject.Create(['uri', Uri, 'range', Span(0, 0, 0, 0)])]));
      if Line in [0, 1, 2, 3] then
        List.Add(TJSONObject.Create(['uri', StringReplace(Uri, 'client.py', 'lib.py', []),
          'range', Span(0, 0, 0, Ord(Line = 2))]));
      if Line = 3 then List.Add(TJSONObject.Create(['uri', StringReplace(Uri, 'client.py', 'other/lib.py', []),
        'range', Span(0, 0, 0, 0)]));
      if Line = 4 then List.Add(TJSONObject.Create(['uri', StringReplace(Uri, 'client.py', 'pkg/__init__.py', []),
        'range', Span(0, 0, 0, 0)]));
      Exit;
    end;
    for P in Places do
      if (P.Uri = Uri) and (P.Line = Line) and (Column >= P.First) and (Column <= P.First + Length(P.Name)) then Name := P.Name;
  end;
  if Name = '' then Exit;
  if Method = 'textDocument/definition' then begin
    for P in Places do
      if P.Declared and (P.Name = Name) then
        List.Add(TJSONObject.Create(['uri', P.Uri, 'range', Span(P.Line + Ord(Means(Shift, Name)), P.First, P.Line + Ord(Means(Shift, Name)), P.First + Length(P.Name))]));
  end else if Method = 'textDocument/documentHighlight' then begin
    for P in Places do
      if (P.Uri = Uri) and (P.Name = Name) then
        List.Add(TJSONObject.Create(['range', NameSpan(P), 'kind', 2 + Ord(Bound and (List.Count = 1))]));
    if Unmarked and (List.Count > 0) then List.Delete(List.Count - 1);
  end else if Method = 'textDocument/references' then begin
    for P in Places do
      if not P.Declared and (P.Name = Name) then List.Add(TJSONObject.Create(['uri', P.Uri, 'range', NameSpan(P)]));
  end else if Method = 'textDocument/prepareCallHierarchy' then begin
    for F in Functions do
      if F.Name = Name then begin
        List.Add(Item(F));
        if Closed then TJSONObject(List.Items[List.Count - 1]).Strings['uri'] := StringReplace(F.Uri, 'main.cpp', 'closed.cpp', []);
        if Means(Number, Name) then TJSONObject(List.Items[List.Count - 1]).Strings['data'] := 'opaque-another';
        if Alias or Closed then TJSONObject(List.Items[List.Count - 1]).Integers['kind'] := 2;
      end;
  end else
    for I := 0 to High(Functions) do begin
      if (Method = 'callHierarchy/incomingCalls') or (Functions[I].Name = Name) then
        for F in Functions do begin
          // Incoming: F is the function asked about. Outgoing: the one that is called.
          if (Method = 'callHierarchy/incomingCalls') and (F.Name <> Name) then Continue;
          Ranges := TJSONArray.Create;
          for P in Places do
            if not P.Declared and (P.Owner = I) and (P.Name = F.Name) then Ranges.Add(NameSpan(P));
          if Ranges.Count = 0 then begin Ranges.Free; Continue end;
          if Nowhere then Ranges.Clear;
          if Outside then Ranges.Add(Span(99999, 0, 99999, 4));
          if Method = 'callHierarchy/incomingCalls' then
            List.Add(TJSONObject.Create(['from', Item(Functions[I]), 'fromRanges', Ranges]))
          else List.Add(TJSONObject.Create(['to', Item(F), 'fromRanges', Ranges]));
        end;
    end;
end;

procedure RunDiscoveryPeer;
var Log: String;

  procedure Note(const Method: String);
  var Stream: TFileStream; Line: String;
  begin
    Stream := nil;
    try
      try
        if FileExists(Log) then Stream := TFileStream.Create(Log, fmOpenReadWrite or fmShareDenyNone)
        else Stream := TFileStream.Create(Log, fmCreate or fmShareDenyNone);
        Stream.Seek(0, soEnd);
        Line := Method + #10;
        Stream.Write(Line[1], Length(Line));
      except
        on Exception do ;
      end;
    finally Stream.Free end;
  end;

var Msg, P: TJSONObject; Method, Control, Mark, Word: String; Lines, Parts: TStringList; Id, I, K, Count: Integer; Handled, Broken: Boolean;
  Value: TJSONData;

  function Read(const Name: String): Boolean;
  begin
    Lines.Clear;
    try
      if FileExists(Name) then Lines.LoadFromFile(Name);
    except
      on Exception do ; // it is being written
    end;
    Result := Lines.Count > 0;
  end;

begin
  Input := GetStdHandle(STD_INPUT_HANDLE);
  Output := GetStdHandle(STD_OUTPUT_HANDLE);
  Texts := TDictionary<String, String>.Create;
  Lines := TStringList.Create;
  Parts := TStringList.Create;
  Parts.StrictDelimiter := True;
  Parts.Delimiter := '|';
  Control := SysUtils.GetEnvironmentVariable('LAPIS_DISCOVERY_CONTROL');
  Mark := Control + '.crashed';
  Log := Control + '.log';
  repeat
    Msg := NextMessage;
    Method := Msg.Get('method', '');
    Id := Msg.Get('id', 0);
    P := nil;
    if Msg.Find('params') is TJSONObject then P := TJSONObject(Msg.Find('params'));
    if Method = 'exit' then Halt(0);
    if Method = 'textDocument/didOpen' then
      Texts.AddOrSetValue(P.GetPath('textDocument.uri').AsString, P.GetPath('textDocument.text').AsString)
    else if Method = 'textDocument/didChange' then
      Texts.AddOrSetValue(P.GetPath('textDocument.uri').AsString, P.GetPath('contentChanges[0].text').AsString)
    else if Method = 'textDocument/didClose' then begin
      Texts.Remove(P.GetPath('textDocument.uri').AsString);
      Note(Method);
    end
    else if Method = 'initialize' then
      Send(TJSONObject.Create(['jsonrpc', '2.0', 'id', Id, 'result', TJSONObject.Create(['capabilities', TJSONObject.Create([
        'definitionProvider', True, 'referencesProvider', True, 'documentSymbolProvider', True, 'callHierarchyProvider', True,
        'documentLinkProvider', True, 'astProvider', True, 'documentHighlightProvider', True,
        'textDocumentSync', TJSONObject.Create(['openClose', True, 'change', 1, 'save', True])])])]))
    else if (Id <> 0) and (P <> nil) and ((P.Find('textDocument') <> nil) or (P.Find('item') <> nil)) then begin
      Note(Method);
      Handled := False;
      Count := 1;
      Nowhere := False;
      Alias := False;
      Closed := False;
      Outside := False;
      Dependent := False;
      Bound := False;
      Unmarked := False;
      Number := '';
      Shift := '';
      Broken := False;
      Read(Control);
      for I := 0 to Lines.Count - 1 do begin
        Parts.DelimitedText := Lines[I];
        if (Parts.Count < 2) or ((Parts[0] <> '*') and (Parts[0] <> Method)) then Continue;
        Word := Parts[1];
        if Word = 'delay' then Sleep(StrToInt(Parts[2]))
        else if Word = 'twice' then Count := 2
        else if Word = 'nowhere' then Nowhere := True
        else if Word = 'alias' then Alias := True
        else if Word = 'closed' then Closed := True
        else if Word = 'outside' then Outside := True
        else if Word = 'dependent' then Dependent := True
        else if Word = 'bound' then Bound := True
        else if Word = 'unmarked' then Unmarked := True
        else if Word = 'number' then Number := IfThen(Parts.Count > 2, Parts[Parts.Count - 1], '*')
        else if Word = 'shift' then Shift := IfThen(Parts.Count > 2, Parts[Parts.Count - 1], '*')
        else if Word = 'broken' then Broken := True
        else if Word = 'mute' then Handled := True
        else if (Word = 'crash') and not FileExists(Mark) then begin
          TFileStream.Create(Mark, fmCreate).Free;
          TerminateProcess(GetCurrentProcess, 17);
        end else if Word = 'error' then begin
          Send(TJSONObject.Create(['jsonrpc', '2.0', 'id', Id, 'error', TJSONObject.Create(['code', -32603, 'message', 'made to fail'])]));
          Handled := True;
        end else if Word = 'huge' then begin
          Send(TJSONObject.Create(['jsonrpc', '2.0', 'id', Id, 'result', StringOfChar('h', 40 * 1024 * 1024)]));
          Handled := True;
        end;
      end;
      if not Handled then begin
        Value := Answer(Method, P);
        if Broken and (Value is TJSONArray) and (Value.Count > 0) then begin
          TJSONArray(Value).Add(Value.Items[0].Clone);
          if Value.Items[Value.Count - 1].FindPath('location.range.start') <> nil then
            TJSONObject(Value.Items[Value.Count - 1].FindPath('location.range.start')).Floats['line'] := 1e300
          else TJSONObject(Value.Items[Value.Count - 1].FindPath('range.start')).Floats['line'] := 1e300;
        end;
        if (Count = 2) and (Value is TJSONArray) then
          for K := 0 to Value.Count - 1 do TJSONArray(Value).Add(Value.Items[K].Clone);
        Send(TJSONObject.Create(['jsonrpc', '2.0', 'id', Id, 'result', Value]));
      end;
    end else if Method = 'shutdown' then Send(TJSONObject.Create(['jsonrpc', '2.0', 'id', Id, 'result', TJSONNull.Create]))
    else if Id <> 0 then
      Send(TJSONObject.Create(['jsonrpc', '2.0', 'id', Id, 'error', TJSONObject.Create(['code', -32601, 'message', 'unknown'])]));
    Msg.Free;
  until False;
end;

end.
