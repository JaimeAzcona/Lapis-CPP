// SPDX-License-Identifier: GPL-2.0-or-later
unit FpcJsonAccess;

{$mode delphi}{$H+}

interface

uses SysUtils, fpjson, jsonscanner, jsonparser;

type
  TJSONValue = TJSONData;

  TDataAccess = class helper for TJSONData
    function TryGetValue<T>(const Path: String; out Value: T): Boolean;
    function GetValue<T>(const Path: String; const Fallback: T): T;
    function ToJSON: String;
    function Format(Indent: Integer): String;
  end;

  TObjectAccess = class helper(TDataAccess) for TJSONObject
    class function ParseJSONValue(const Text: String): TJSONData; static;
    function GetValue(const Name: String): TJSONData; overload;
    function AddPair(const Name, Text: String): TJSONObject; overload;
    function AddPair(const Name: String; Child: TJSONData): TJSONObject; overload;
    function RemovePair(const Name: String): TJSONData;
  end;

  TArrayAccess = class helper(TDataAccess) for TJSONArray
    procedure AddElement(Child: TJSONData);
  end;

const
  JsonIntegerLimit = 1000000000;
  // The parser and the tree's destructor recurse once for each level, and nothing can
  // catch the end of a stack. Messages of a language server have the same limit.
  JsonDepthLimit = 512;

// Raises for a text that is no JSON or is nested deeper than JsonDepthLimit. GetJSON of
// any text does the same as soon as this unit is part of the program.
function ParseJson(const Text: String; Options: TJSONOptions): TJSONData;

// Whether AsInteger can be used. Others would raise, there or where a reader adds one
// or subtracts two of them, and the command that waits for the reply gets no answer.
function FitsInteger(V: TJSONData): Boolean;

implementation

type
  // Counts what the parser itself takes for a level, just before it goes down, so
  // strings, comments and broken text cannot mislead it.
  TShallowParser = class(TJSONParser)
  private
    FDepth: Integer;
    procedure Enter;
  protected
    procedure StartArray; override;
    procedure StartObject; override;
    procedure EndArray; override;
    procedure EndObject; override;
  end;

procedure TShallowParser.Enter;
begin
  if FDepth = JsonDepthLimit then raise EJSONParser.CreateFmt('Nested deeper than %d levels', [JsonDepthLimit]);
  Inc(FDepth);
end;

procedure TShallowParser.StartArray;
begin
  Enter;
  inherited;
end;

procedure TShallowParser.StartObject;
begin
  Enter;
  inherited;
end;

procedure TShallowParser.EndArray;
begin
  inherited;
  Dec(FDepth);
end;

procedure TShallowParser.EndObject;
begin
  inherited;
  Dec(FDepth);
end;

function ParseJson(const Text: String; Options: TJSONOptions): TJSONData;
var Parser: TShallowParser;
begin
  Parser := TShallowParser.Create(Text, Options);
  try Result := Parser.Parse finally Parser.Free end;
end;

procedure ParseAny(const Text: TJSONStringType; const UseUTF8: Boolean; out Data: TJSONData);
begin
  Data := nil;
  if UseUTF8 then Data := ParseJson(Text, [joUTF8]) else Data := ParseJson(Text, []);
end;

function FitsInteger(V: TJSONData): Boolean;
begin
  if V is TJSONFloatNumber then Result := Abs(V.AsFloat) <= JsonIntegerLimit
  else if V is TJSONQWordNumber then Result := V.AsQWord <= JsonIntegerLimit
  else Result := (V is TJSONNumber) and (V.AsInt64 >= -JsonIntegerLimit) and (V.AsInt64 <= JsonIntegerLimit);
end;

function TDataAccess.TryGetValue<T>(const Path: String; out Value: T): Boolean;
var
  V: TJSONData;
begin
  V := FindPath(Path);
  Result := Assigned(V);
  if not Result then Exit;
  if (TypeInfo(T) = TypeInfo(String)) and (V is TJSONString) then
    PString(@Value)^ := V.AsString
  else if (TypeInfo(T) = TypeInfo(Integer)) and FitsInteger(V) then
    PInteger(@Value)^ := V.AsInteger
  else if (TypeInfo(T) = TypeInfo(Boolean)) and (V is TJSONBoolean) then
    PBoolean(@Value)^ := V.AsBoolean
  else if (TypeInfo(T) = TypeInfo(TJSONData)) then
    PPointer(@Value)^ := V
  else if ((TypeInfo(T) = TypeInfo(TJSONArray)) and (V is TJSONArray)) or
          ((TypeInfo(T) = TypeInfo(TJSONObject)) and (V is TJSONObject)) then
    PPointer(@Value)^ := V
  else Result := False;
end;

function TDataAccess.GetValue<T>(const Path: String; const Fallback: T): T;
begin
  if not (Self.TryGetValue<T>(Path, Result)) then Result := Fallback;
end;

function TDataAccess.ToJSON: String;
begin
  Result := AsJSON;
end;

function TDataAccess.Format(Indent: Integer): String;
begin
  Result := FormatJSON(DefaultFormat, Indent);
end;

class function TObjectAccess.ParseJSONValue(const Text: String): TJSONData;
begin
  Result := ParseJson(Text, [joUTF8]);
end;

function TObjectAccess.GetValue(const Name: String): TJSONData;
begin
  Result := Find(Name);
end;

function TObjectAccess.AddPair(const Name, Text: String): TJSONObject;
begin
  Add(Name, Text);
  Result := Self;
end;

function TObjectAccess.AddPair(const Name: String; Child: TJSONData): TJSONObject;
begin
  Add(Name, Child);
  Result := Self;
end;

function TObjectAccess.RemovePair(const Name: String): TJSONData;
begin
  Result := Extract(Name);
end;

procedure TArrayAccess.AddElement(Child: TJSONData);
begin
  Add(Child);
end;

initialization
  SetJSONStringParserHandler(ParseAny);
end.
