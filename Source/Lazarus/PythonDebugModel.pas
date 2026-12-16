// SPDX-License-Identifier: GPL-2.0-or-later
unit PythonDebugModel;
{$mode delphi}{$H+}
interface
uses Classes, SysUtils, fpjson, Contnrs;

type
  TPythonPoint = class
    Path: String;
    Line, DiskLine: Integer;
    Verified: Boolean;
  end;
  TSourceEdit = record
    Path: String;
    Line, Column, Delta: Integer;
  end;
  TPythonPoints = class
  private
    FRoot, FStore: String;
    FList: TObjectList;
    FEdits: array of TSourceEdit;
    FRevision: Integer;
    function Point(I: Integer): TPythonPoint;
  public
    constructor Create(const Config, Root: String);
    destructor Destroy; override;
    function Find(const Path: String; Line: Integer): TPythonPoint;
    procedure Save;
    procedure Toggle(const Path: String; Line: Integer);
    procedure Edit(const Path: String; Line, Column, Delta: Integer);
    function CurrentLine(const Path: String; Line: Integer): Integer;
    procedure Reset;
    procedure Paths(List: TStrings);
    function Request(const Path: String): TJSONObject;
    function Verify(const Path: String; Values: TJSONArray): Integer;
    property Root: String read FRoot;
    property Revision: Integer read FRevision;
  end;
  TPythonDebugFrame = record
    Id, Line: Integer;
    Path: String;
  end;
function InDebugRoot(const Root, Path: String): Boolean;
function DisplayValue(const Value: String; Limit: Integer = 16384): String;

implementation
uses StrUtils, md5, LclDebugState, LclPythonFold, DapProtocol;

function InDebugRoot(const Root, Path: String): Boolean;
begin
  Result := (Root<>'') and (Path<>'') and (ExtractFileDrive(Path)<>'') and
    StartsText(IncludeTrailingPathDelimiter(Root),ExpandFileName(Path)) and PythonFile(Path);
end;

function DisplayValue(const Value: String; Limit: Integer): String;
begin
  if Length(Value)<=Limit then Exit(Value);
  while (Limit>0) and ((Ord(Value[Limit+1]) and $C0)=$80) do Dec(Limit);
  Result := Copy(Value,1,Limit)+'...';
end;

constructor TPythonPoints.Create(const Config, Root: String);
var L: TStringList; S, Path: String; I, Line: Integer; B: TPythonPoint;
begin
  inherited Create;
  FRoot := Root;
  FStore := IncludeTrailingPathDelimiter(Config)+'python-debug\'+MD5Print(MD5String(LowerCase(Root)))+'.ini';
  FList := TObjectList.Create(True);
  L := TStringList.Create;
  try
    ReadStateSection(FStore,'PythonDebug',L);
    for S in L do begin
      if not StartsText('Point',S) then Continue;
      I := Pos(',',S);
      Line := StrToIntDef(Copy(S,Pos('=',S)+1,I-Pos('=',S)-1),0);
      if (I=0) or (Line<1) or (Line>10000000) then Continue;
      Path := ExpandFileName(IncludeTrailingPathDelimiter(Root)+Copy(S,I+1,MaxInt));
      if not InDebugRoot(Root,Path) or not FileExists(Path) or Assigned(Find(Path,Line)) then Continue;
      B := TPythonPoint.Create;
      B.Path := Path; B.Line := Line; B.DiskLine := Line;
      FList.Add(B);
      if FList.Count>=4096 then Break;
    end;
  finally L.Free end;
end;

destructor TPythonPoints.Destroy;
begin
  FList.Free;
  inherited;
end;

function TPythonPoints.Point(I: Integer): TPythonPoint;
begin Result := TPythonPoint(FList[I]) end;

function TPythonPoints.Find(const Path: String; Line: Integer): TPythonPoint;
var I: Integer;
begin
  for I := 0 to FList.Count-1 do
    if (Point(I).Line=Line) and SameFileName(Point(I).Path,Path) then Exit(Point(I));
  Result := nil;
end;

procedure TPythonPoints.Save;
var L: TStringList; I: Integer;
begin
  L := TStringList.Create;
  try
    for I := 0 to FList.Count-1 do
      L.Add('Point'+IntToStr(I)+'='+IntToStr(Point(I).Line)+','+
        ExtractRelativePath(IncludeTrailingPathDelimiter(FRoot),Point(I).Path));
    WriteStateSection(FStore,'PythonDebug',['Point'],L);
  finally L.Free end;
end;

procedure TPythonPoints.Toggle(const Path: String; Line: Integer);
var B: TPythonPoint; I: Integer; E: TSourceEdit;
begin
  if (Line<=0) or not InDebugRoot(FRoot,Path) then Exit;
  B := Find(Path,Line);
  if Assigned(B) then FList.Remove(B)
  else begin
    if FList.Count>=4096 then raise EDapError.Create('Python breakpoint limit reached.');
    B := TPythonPoint.Create;
    B.Path := Path;
    B.Line := Line;
    B.DiskLine := Line;
    for I := High(FEdits) downto 0 do begin
      E := FEdits[I];
      if SameFileName(E.Path,Path) and (B.DiskLine>=E.Line) then
        if (E.Delta>0) and (B.DiskLine<E.Line+E.Delta) then B.DiskLine := E.Line
        else if (B.DiskLine>E.Line) or (E.Column<=1) then Dec(B.DiskLine,E.Delta);
    end;
    FList.Add(B);
  end;
  Inc(FRevision);
  Save;
end;

function MoveLine(N: Integer; const E: TSourceEdit): Integer;
begin
  Result := N;
  if E.Delta>0 then begin
    if (N>E.Line) or ((N=E.Line) and (E.Column<=1)) then Inc(Result,E.Delta);
  end else if N>E.Line-E.Delta then Inc(Result,E.Delta)
  else if N>E.Line then Result := E.Line;
end;

procedure TPythonPoints.Edit(const Path: String; Line, Column, Delta: Integer);
var E: TSourceEdit; I: Integer;
begin
  E.Path := Path; E.Line := Line; E.Column := Column; E.Delta := Delta;
  SetLength(FEdits,Length(FEdits)+1);
  FEdits[High(FEdits)] := E;
  for I := 0 to FList.Count-1 do
    if SameFileName(Point(I).Path,Path) then Point(I).Line := MoveLine(Point(I).Line,E);
end;

function TPythonPoints.CurrentLine(const Path: String; Line: Integer): Integer;
var E: TSourceEdit;
begin
  Result := Line;
  for E in FEdits do if SameFileName(Path,E.Path) then Result := MoveLine(Result,E);
end;

procedure TPythonPoints.Reset;
var I: Integer;
begin
  FEdits := nil;
  for I := 0 to FList.Count-1 do begin
    Point(I).DiskLine := Point(I).Line;
    Point(I).Verified := False;
  end;
end;

procedure TPythonPoints.Paths(List: TStrings);
var I: Integer;
begin
  for I := 0 to FList.Count-1 do
    if List.IndexOf(Point(I).Path)<0 then List.Add(Point(I).Path);
end;

function TPythonPoints.Request(const Path: String): TJSONObject;
var A: TJSONArray; I: Integer;
begin
  A := TJSONArray.Create;
  Result := TJSONObject.Create(['source',TJSONObject.Create(['path',Path]),'breakpoints',A]);
  for I := 0 to FList.Count-1 do if SameFileName(Point(I).Path,Path) then
    A.Add(TJSONObject.Create(['line',Point(I).DiskLine]));
end;

function TPythonPoints.Verify(const Path: String; Values: TJSONArray): Integer;
var B: TPythonPoint; I,J,N: Integer; V: TJSONObject;
begin
  Result := 0; J := 0;
  for I := 0 to FList.Count-1 do begin
    B := Point(I);
    if not SameFileName(B.Path,Path) then Continue;
    B.Verified := False;
    if J<Values.Count then begin
      V := DapObject(Values[J]);
      B.Verified := V.Get('verified',False);
      N := V.Get('line',B.DiskLine);
      if B.Verified and (N>0) and (N<10000000) then begin
        B.DiskLine := N;
        B.Line := CurrentLine(Path,N);
      end;
    end;
    if not B.Verified then Inc(Result);
    Inc(J);
  end;
end;
end.
