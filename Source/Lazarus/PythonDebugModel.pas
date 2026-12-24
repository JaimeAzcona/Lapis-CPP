// SPDX-License-Identifier: GPL-2.0-or-later
unit PythonDebugModel;
{$mode delphi}{$H+}
interface
uses Classes, SysUtils, fpjson, Contnrs;

type
  TPythonPoint = class
  private
    FId: PtrInt;
    FAccepted, FRejectedRemoval: Boolean;
  public
    Path: String;
    Line, DiskLine, SavedLine, VerifiedLine, AdapterId, AdapterLine: Integer;
    Verified: Boolean;
  end;
  TSourceEdit = record
    Path: String;
    Line, Column, Delta: Integer;
  end;
  TPythonPoints = class
  private
    FRoot, FStore: String;
    FList, FRemoved: TObjectList;
    FEdits, FSavedEdits, FDirtyEdits: array of TSourceEdit;
    FNextId: PtrInt;
    function Point(I: Integer): TPythonPoint;
    procedure ApplyVerification(B: TPythonPoint; Value: TJSONObject);
  public
    constructor Create(const Config, Root: String);
    destructor Destroy; override;
    function Find(const Path: String; Line: Integer): TPythonPoint;
    procedure Save;
    procedure SaveFile(const Path: String);
    procedure ReloadFile(const Path: String);
    procedure Toggle(const Path: String; Line: Integer);
    procedure Edit(const Path: String; Line, Column, Delta: Integer);
    function CurrentLine(const Path: String; Line: Integer): Integer;
    procedure Reset;
    procedure ClearVerification(const Path: String = '');
    function ChangeVerification(const Path: String; Value: TJSONObject): Boolean;
    procedure Paths(List: TStrings);
    function Request(const Path: String; Submitted: TList = nil): TJSONObject;
    function Verify(const Path: String; Values: TJSONArray; Submitted: TList = nil): Integer;
    function ResolveRequest(Requests: TStringList; const Tag: String; Response: TJSONObject;
      out Path: String; out Unverified: Integer): Boolean;
    property Root: String read FRoot;
  end;
  TPendingBreakpoints = class(TList)
  private
    DiskLines: array of Integer;
    Superseded, LaterRejected: Boolean;
  public
    Path: String;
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
  FRemoved := TObjectList.Create(True);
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
      Inc(FNextId); B.FId := FNextId;
      B.Path := Path; B.Line := Line; B.DiskLine := Line; B.SavedLine := Line; B.AdapterId := -1;
      FList.Add(B);
      if FList.Count>=4096 then Break;
    end;
  finally L.Free end;
end;

destructor TPythonPoints.Destroy;
begin
  FList.Free;
  FRemoved.Free;
  inherited;
end;

function TPythonPoints.Point(I: Integer): TPythonPoint;
begin Result := TPythonPoint(FList[I]) end;

function TPythonPoints.Find(const Path: String; Line: Integer): TPythonPoint;
var I: Integer; B: TPythonPoint;
begin
  // A failed removal must stay visible, but never enter the saved set.
  for I := 0 to FRemoved.Count-1 do begin
    B := TPythonPoint(FRemoved[I]);
    if B.FRejectedRemoval and SameFileName(B.Path,Path) and
      ((B.Verified and (B.VerifiedLine=Line)) or (not B.Verified and (B.Line=Line))) then Exit(B);
  end;
  for I := 0 to FList.Count-1 do
    if SameFileName(Point(I).Path,Path) and (((not Point(I).Verified) and (Point(I).Line=Line)) or (Point(I).Verified and (Point(I).VerifiedLine=Line))) then Exit(Point(I));
  Result := nil;
end;

procedure TPythonPoints.Save;
var L, Seen: TStringList; I: Integer; Entry: String;
begin
  L := TStringList.Create;
  Seen := TStringList.Create;
  try
    Seen.Sorted := True;
    for I := 0 to FList.Count-1 do begin
      Entry := IntToStr(Point(I).SavedLine)+','+
        ExtractRelativePath(IncludeTrailingPathDelimiter(FRoot),Point(I).Path);
      if Seen.IndexOf(Entry)>=0 then Continue;
      Seen.Add(Entry);
      L.Add('Point'+IntToStr(L.Count)+'='+Entry);
    end;
    WriteStateSection(FStore,'PythonDebug',['Point'],L);
  finally Seen.Free; L.Free end;
end;

procedure TPythonPoints.Toggle(const Path: String; Line: Integer);
var B: TPythonPoint; I: Integer; E: TSourceEdit; Removed: Boolean;
begin
  if (Line<=0) or not InDebugRoot(FRoot,Path) then Exit;
  Removed := False;
  for I := FList.Count-1 downto 0 do begin
    B := Point(I);
    if SameFileName(B.Path,Path) and ((B.Line=Line) or (B.Verified and (B.VerifiedLine=Line))) then begin
      if B.FAccepted then FRemoved.Add(FList.Extract(B))
      else FList.Delete(I);
      Removed := True;
    end;
  end;
  if not Removed then begin
    B := Find(Path,Line);
    if Assigned(B) and B.FRejectedRemoval then Exit; // caller resends the desired set
    if FList.Count>=4096 then raise EDapError.Create('Python breakpoint limit reached.');
    B := TPythonPoint.Create;
    Inc(FNextId); B.FId := FNextId;
    B.Path := Path;
    B.AdapterId := -1;
    B.Line := Line;
    B.DiskLine := Line;
    B.SavedLine := Line;
    for I := High(FEdits) downto 0 do begin
      E := FEdits[I];
      if SameFileName(E.Path,Path) and (B.DiskLine>=E.Line) then
        if (E.Delta>0) and (B.DiskLine<E.Line+E.Delta) then B.DiskLine := E.Line
        else if (B.DiskLine>E.Line) or (E.Column<=1) then Dec(B.DiskLine,E.Delta);
    end;
    for I := High(FDirtyEdits) downto 0 do begin
      E := FDirtyEdits[I];
      if SameFileName(E.Path,Path) and (B.SavedLine>=E.Line) then
        if (E.Delta>0) and (B.SavedLine<E.Line+E.Delta) then B.SavedLine := E.Line
        else if (B.SavedLine>E.Line) or (E.Column<=1) then Dec(B.SavedLine,E.Delta);
    end;
    FList.Add(B);
  end;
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
var E: TSourceEdit; I: Integer; B: TPythonPoint;
begin
  E.Path := Path; E.Line := Line; E.Column := Column; E.Delta := Delta;
  SetLength(FDirtyEdits,Length(FDirtyEdits)+1);
  FDirtyEdits[High(FDirtyEdits)] := E;
  SetLength(FEdits,Length(FEdits)+1);
  FEdits[High(FEdits)] := E;
  for I := 0 to FRemoved.Count-1 do begin
    B := TPythonPoint(FRemoved[I]);
    if SameFileName(B.Path,Path) then begin
      B.Line := MoveLine(B.Line,E);
      if B.Verified then B.VerifiedLine := MoveLine(B.VerifiedLine,E);
    end;
  end;
  for I := 0 to FList.Count-1 do
    if SameFileName(Point(I).Path,Path) then begin
      Point(I).Line := MoveLine(Point(I).Line,E);
      if Point(I).Verified then Point(I).VerifiedLine := MoveLine(Point(I).VerifiedLine,E);
    end;
end;

function TPythonPoints.CurrentLine(const Path: String; Line: Integer): Integer;
var E: TSourceEdit;
begin
  Result := Line;
  for E in FEdits do if SameFileName(Path,E.Path) then Result := MoveLine(Result,E);
end;

procedure TPythonPoints.Reset;
var I: Integer; Seen: TStringList; Key: String;
begin
  FEdits := Copy(FDirtyEdits); FSavedEdits := nil;
  ClearVerification;
  Seen := TStringList.Create;
  try
    Seen.Sorted := True;
    for I := FList.Count-1 downto 0 do begin
      Point(I).DiskLine := Point(I).SavedLine;
      Key := IntToStr(Point(I).DiskLine)+','+IntToStr(Point(I).Line)+','+Point(I).Path;
      if Seen.IndexOf(Key)>=0 then FList.Delete(I)
      else Seen.Add(Key);
    end;
  finally Seen.Free end;
end;

procedure TPythonPoints.ClearVerification(const Path: String);
var I: Integer;
begin
  for I := FRemoved.Count-1 downto 0 do
    if (Path='') or SameFileName(TPythonPoint(FRemoved[I]).Path,Path) then FRemoved.Delete(I);
  for I := 0 to FList.Count-1 do
    if (Path='') or SameFileName(Point(I).Path,Path) then begin
      Point(I).Verified := False;
      Point(I).FAccepted := False;
      Point(I).AdapterId := -1;
    end;
end;

procedure FilterEdits(var Edits: TArray<TSourceEdit>; const Path: String);
var I, N: Integer;
begin
  N := 0;
  for I := 0 to High(Edits) do
    if not SameFileName(Edits[I].Path,Path) then begin
      Edits[N] := Edits[I]; Inc(N);
    end;
  SetLength(Edits,N);
end;

procedure TPythonPoints.SaveFile(const Path: String);
var I: Integer;
begin
  for I := 0 to FList.Count-1 do
    if SameFileName(Point(I).Path,Path) then Point(I).SavedLine := Point(I).Line;
  FilterEdits(FSavedEdits,Path);
  for I := 0 to High(FEdits) do if SameFileName(FEdits[I].Path,Path) then begin
    SetLength(FSavedEdits,Length(FSavedEdits)+1);
    FSavedEdits[High(FSavedEdits)] := FEdits[I];
  end;
  FilterEdits(FDirtyEdits,Path);
  Save;
end;

procedure TPythonPoints.ReloadFile(const Path: String);
var I: Integer; B: TPythonPoint;
begin
  FilterEdits(FEdits,Path);
  for I := 0 to High(FSavedEdits) do if SameFileName(FSavedEdits[I].Path,Path) then begin
    SetLength(FEdits,Length(FEdits)+1);
    FEdits[High(FEdits)] := FSavedEdits[I];
  end;
  FilterEdits(FDirtyEdits,Path);
  for I := 0 to FRemoved.Count-1 do begin
    B := TPythonPoint(FRemoved[I]);
    if SameFileName(B.Path,Path) then begin
      B.Line := CurrentLine(Path,B.DiskLine);
      if B.Verified then B.VerifiedLine := CurrentLine(Path,B.AdapterLine);
    end;
  end;
  for I := 0 to FList.Count-1 do if SameFileName(Point(I).Path,Path) then begin
    Point(I).Line := Point(I).SavedLine;
    if Point(I).Verified then Point(I).VerifiedLine := CurrentLine(Path,Point(I).AdapterLine);
  end;
end;

procedure TPythonPoints.Paths(List: TStrings);
var I: Integer;
begin
  for I := 0 to FList.Count-1 do
    if List.IndexOf(Point(I).Path)<0 then List.Add(Point(I).Path);
end;

function TPythonPoints.Request(const Path: String; Submitted: TList): TJSONObject;
var A: TJSONArray; I: Integer;
begin
  A := TJSONArray.Create;
  Result := TJSONObject.Create(['source',TJSONObject.Create(['path',Path]),'breakpoints',A]);
  for I := 0 to FList.Count-1 do if SameFileName(Point(I).Path,Path) then begin
    A.Add(TJSONObject.Create(['line',Point(I).DiskLine]));
    if Assigned(Submitted) then Submitted.Add(Pointer(Point(I).FId));
  end;
  if Submitted is TPendingBreakpoints then begin
    TPendingBreakpoints(Submitted).Path := Path;
    SetLength(TPendingBreakpoints(Submitted).DiskLines,A.Count);
    for I := 0 to A.Count-1 do TPendingBreakpoints(Submitted).DiskLines[I] := A.Objects[I].Integers['line'];
  end;
end;

procedure TPythonPoints.ApplyVerification(B: TPythonPoint; Value: TJSONObject);
begin
  B.AdapterLine := Value.Get('line',B.DiskLine);
  B.Verified := Value.Get('verified',False) and (B.AdapterLine>0) and (B.AdapterLine<10000000);
  if B.Verified then B.VerifiedLine := CurrentLine(B.Path,B.AdapterLine);
end;

function TPythonPoints.ChangeVerification(const Path: String; Value: TJSONObject): Boolean;
var I, Id: Integer; B: TPythonPoint;
begin
  Id := Value.Get('id',-1);
  if Id>=0 then
    for I := 0 to FList.Count+FRemoved.Count-1 do begin
      if I<FList.Count then B := Point(I) else B := TPythonPoint(FRemoved[I-FList.Count]);
      if (B.AdapterId=Id) and SameFileName(B.Path,Path) then begin
        ApplyVerification(B,Value);
        Exit(True);
      end;
    end;
  Result := False;
end;

function TPythonPoints.Verify(const Path: String; Values: TJSONArray; Submitted: TList): Integer;
var B: TPythonPoint; I,J,Index: Integer; V: TJSONObject; Pending: TPendingBreakpoints;
  Matched: array of Boolean;
begin
  Pending := nil;
  if Submitted is TPendingBreakpoints then begin
    Pending := TPendingBreakpoints(Submitted);
    SetLength(Matched,Pending.Count);
  end;
  ClearVerification(Path);
  Result := 0; J := 0;
  for I := 0 to FList.Count-1 do begin
    B := Point(I);
    if not SameFileName(B.Path,Path) then Continue;
    if Assigned(Submitted) then Index := Submitted.IndexOf(Pointer(B.FId))
    else Index := J;
    if Index<0 then Continue;
    if Index<Values.Count then begin
      if Assigned(Pending) then begin
        Matched[Index] := True;
        B.FAccepted := True;
      end;
      V := DapObject(Values[Index]);
      B.AdapterId := V.Get('id',-1);
      ApplyVerification(B,V);
    end;
    if not B.Verified then Inc(Result);
    Inc(J);
  end;
  // A later local removal may already have discarded a point by the time
  // its original addition is acknowledged.
  if Assigned(Pending) then
    for I := 0 to Pending.Count-1 do if not Matched[I] and (I<Values.Count) then begin
      V := DapObject(Values[I]);
      B := TPythonPoint.Create;
      FRemoved.Add(B);
      B.Path := Path;
      B.DiskLine := Pending.DiskLines[I];
      B.Line := CurrentLine(Path,B.DiskLine);
      B.AdapterId := V.Get('id',-1);
      B.FRejectedRemoval := Pending.LaterRejected;
      ApplyVerification(B,V);
    end;
end;

function TPythonPoints.ResolveRequest(Requests: TStringList; const Tag: String;
  Response: TJSONObject; out Path: String; out Unverified: Integer): Boolean;
var I,J: Integer; Pending, Older: TPendingBreakpoints; Accepted: Boolean;
begin
  Result := False;
  I := Requests.IndexOf(Tag);
  if I<0 then Exit;
  try
    Pending := TPendingBreakpoints(Requests.Objects[I]);
    if Pending.Superseded then Exit;
    Path := Pending.Path;
    Accepted := Response.Get('success',False);
    for J := 0 to I-1 do begin
      Older := TPendingBreakpoints(Requests.Objects[J]);
      if not SameFileName(Older.Path,Path) then Continue;
      if Accepted then Older.Superseded := True else Older.LaterRejected := True;
    end;
    if Accepted then
      Unverified := Verify(Path,DapArray(DapObject(Response.Find('body')).Find('breakpoints')),Pending)
    else
      for J := 0 to FRemoved.Count-1 do
        if SameFileName(TPythonPoint(FRemoved[J]).Path,Path) then
          TPythonPoint(FRemoved[J]).FRejectedRemoval := True;
    Result := True;
  finally Requests.Delete(I) end;
end;
end.
