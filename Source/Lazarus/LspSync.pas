// SPDX-License-Identifier: GPL-2.0-or-later
unit LspSync;

{$mode delphi}{$H+}

interface

uses fpjson, EditorPositions;

type
  TLspChangeKind = (lcNone, lcFull, lcIncremental);
  TLspSync = record
    Encoding: TLspEncoding;
    Change: TLspChangeKind;
    OpenClose, Save, IncludeText: Boolean;
  end;

function ReadSync(Reply: TJSONData; out Sync: TLspSync): Boolean;
// Single replacement relative to the last sent text. Caller owns the result.
function IncrementalChange(const Before, After: UTF8String; Encoding: TLspEncoding): TJSONObject;

implementation

uses SysUtils, FpcJsonAccess;

function ReadSync(Reply: TJSONData; out Sync: TLspSync): Boolean;
var V, Save: TJSONData; Kind: Integer; Name: String;
begin
  Sync := Default(TLspSync);
  Result := False;
  if not (Reply is TJSONObject) or not (Reply.FindPath('capabilities') is TJSONObject) then Exit;
  Name := Reply.GetValue<String>('capabilities.positionEncoding', 'utf-16');
  if Name = 'utf-8' then Sync.Encoding := lpeUtf8
  else if Name = 'utf-32' then Sync.Encoding := lpeUtf32
  else if Name <> 'utf-16' then Exit;

  V := Reply.FindPath('capabilities.textDocumentSync');
  if V is TJSONObject then begin
    Sync.OpenClose := V.GetValue<Boolean>('openClose', False);
    Kind := V.GetValue<Integer>('change', 0);
    Save := V.FindPath('save');
    Sync.Save := (Save is TJSONObject) or ((Save is TJSONBoolean) and Save.AsBoolean);
    if Save is TJSONObject then Sync.IncludeText := Save.GetValue<Boolean>('includeText', False);
  end else if V is TJSONNumber then begin
    Kind := V.AsInteger;
    Sync.OpenClose := Kind <> 0;
  end else Kind := 0;
  if Kind in [0..2] then Sync.Change := TLspChangeKind(Kind);
  Result := True;
end;

// Offset counts bytes before the position. Keep CRLF and UTF-8 scalars intact.
function Boundary(const S: UTF8String; Offset: Integer): Boolean;
begin
  Result := (Offset = 0) or (Offset = Length(S)) or
    (((Ord(S[Offset + 1]) and $C0) <> $80) and
     not ((S[Offset] = #13) and (S[Offset + 1] = #10)));
end;

function Position(const S: UTF8String; Offset: Integer; Encoding: TLspEncoding): TJSONObject;
var I, Row, First, Units: Integer; Tail: UTF8String;
begin
  Row := 0;
  First := 1;
  for I := 1 to Offset do
    if S[I] in [#10, #13] then begin
      if (S[I] <> #10) or (I = 1) or (S[I-1] <> #13) then Inc(Row);
      First := I + 1;
    end;
  Tail := Copy(S, First, Offset - First + 1);
  if not TryLspOffset(Tail, Length(Tail) + 1, Units, Encoding) then
    raise EEncodingError.Create('Invalid UTF-8 document position');
  Result := TJSONObject.Create(['line',Row,'character',Units]);
end;

function IncrementalChange(const Before, After: UTF8String; Encoding: TLspEncoding): TJSONObject;
var Start, OldEnd, NewEnd: Integer; Span: TJSONObject;
begin
  Start := 0;
  OldEnd := Length(Before);
  NewEnd := Length(After);
  while (Start < OldEnd) and (Start < NewEnd) and (Before[Start+1] = After[Start+1]) do Inc(Start);
  while not Boundary(Before, Start) or not Boundary(After, Start) do Dec(Start);
  while (OldEnd > Start) and (NewEnd > Start) and (Before[OldEnd] = After[NewEnd]) do begin
    Dec(OldEnd);
    Dec(NewEnd);
  end;
  while not Boundary(Before, OldEnd) or not Boundary(After, NewEnd) do begin
    Inc(OldEnd);
    Inc(NewEnd);
  end;
  Span := TJSONObject.Create;
  try
    Span.Add('start', Position(Before, Start, Encoding));
    Span.Add('end', Position(Before, OldEnd, Encoding));
    Result := TJSONObject.Create(['text',Copy(After, Start+1, NewEnd-Start)]);
    Result.Add('range', Span);
  except
    Span.Free;
    raise;
  end;
end;

end.
