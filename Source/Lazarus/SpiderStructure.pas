// SPDX-License-Identifier: GPL-2.0-or-later
unit SpiderStructure;

{$mode delphi}{$H+}{$codepage utf8}

interface

uses Classes, SysUtils, Types, SpiderGraph;

const
  SpiderRootLimit = 64;
  SpiderItemLimit = 20000;
  SpiderTextLimit = 1024;
  SpiderCaptureLimit = 4 * 1024 * 1024;
  SpiderStoreLimit = 38 * 1024 * 1024;
  SpiderSceneLimit = 300;
  SpiderLinkLimit = 300;
  SpiderHitLimit = 100;
  SpiderSceneByteLimit = 1280 * 1024;
  SpiderCaptureSlots = 3;
  SpiderAuxiliaryLimit = 8 * 1024 * 1024;
  // Two immutable model slots plus bounded capture, projection, and scratch.
  // A worker owns the entire reservation until its last capture and reader drain.
  SpiderReservation = 2 * SpiderStoreLimit +
    SpiderCaptureSlots * SpiderCaptureLimit + SpiderAuxiliaryLimit;

type
  TSpiderMemory = class
  private
    FBytes, FPeak, FCaptureBytes, FCapturePeak, FCaptures: LongInt;
    procedure Change(var Bytes, Peak: LongInt; Delta: Integer);
    procedure AcquireCapture;
    procedure ReleaseCapture;
  public
    procedure Charge(Delta: Integer; Capture: Boolean);
    function Peak: Integer;
    function CapturePeak: Integer;
  end;

  TSpiderRootKind = (srDev, srPython, srCMake, srOpen);
  TSpiderItemKind = (siFolder, siMember, siDocument);
  TSpiderGrouping = (sgVirtual, sgPhysical, sgProject);
  TSpiderPathState = (spNone, spUnverified, spLocal, spMissing, spBlocked, spUntitled);
  TSpiderPathCheck = (spCheckRecorded, spCheckOpen);
  TSpiderFileAttributes = function(const Path: UnicodeString): LongWord of object;

  TSpiderRoot = record
    Kind: TSpiderRootKind;
    Path, Directory, Title, Problem: String;
    Offered: Integer;
    Capped: Boolean;
  end;
  TSpiderRoots = array[0..SpiderRootLimit-1] of TSpiderRoot;

  TSpiderItem = record
    Kind: TSpiderItemKind;
    Root: Integer;
    Path, Folder, Caption: String;
    Document: QWord;
  end;

  TSpiderCapture = class
  private
    FMemory: TSpiderMemory;
    FItems: array of TSpiderItem;
    FRoots: TSpiderRoots;
    FCount, FRootCount, FBytes, FCharged: Integer;
    procedure Account(Bytes: Integer);
    function Charge(Extra, NewSlots: Integer): Boolean;
  public
    Epoch: LongInt;
    Preview, CMakeEnabled: Boolean;
    Omitted, RootsOmitted: Integer;
    constructor Create(Memory: TSpiderMemory);
    destructor Destroy; override;
    function AddRoot(const Root: TSpiderRoot): Integer;
    procedure Add(const Item: TSpiderItem);
    property RootCount: Integer read FRootCount;
    property Count: Integer read FCount;
  end;

  TSpiderView = record
    Epoch, Layout: LongInt;
    Grouping: TSpiderGrouping;
    // Target names a file node's source, a path or untitled:<identity>, for
    // the projection to locate whether or not it is placed.
    Search, Scope, Selection, Target: String;
  end;

  TSpiderVisual = record
    // Container is the parent group key under the projected grouping. Hidden
    // counts direct members that the bounded projection could not place.
    Key, Title, Path, Kind, Container: String;
    State: TSpiderPathState;
    Bounds: TRect;
    Parent, Children, Hidden: Integer;
    Document: QWord;
  end;

  // How well a relationship is known. Each one is drawn in its own way.
  TSpiderLinkStyle = (slValidated, slReported, slApart, slOutdated);
  // What a relationship says. No walk goes from one family to another, and two nodes can
  // be linked in each of them.
  TLinkFamily = (lkUses, lkIncludes, lkImports, lkInherits);
  // A relationship between two nodes, apart from membership. The arrow goes from the one
  // that uses to the one that is used. The structure alone has none.
  TSpiderLink = record
    Source, Target: Integer;
    Style: TSpiderLinkStyle;
    Kinds: TRelations;
    Title: String; // in words
  end;

  TSpiderScene = class
  public
    View: TSpiderView;
    Preview: Boolean;
    // Symbols and their relationships instead of membership. No node has a parent.
    Semantic, FileWalk: Boolean;
    Links: array of TSpiderLink;
    Details: array of String; // more about each node, or nothing
    Summary: String;
    Nodes, Hits: array of TSpiderVisual;
    Located: TSpiderVisual;
    HasLocated: Boolean;
    RootCount, Files, Unverified, Omitted, NodesHidden, Matches: Integer;
    Accounted, PeakAccounted, PeakCapture: Integer;
    Problem, Gaps: String;
  end;

  TSpiderStructure = class
  private
    FGraph: TWebGraph;
    FMemory: TSpiderMemory;
    FFileAttributes: TSpiderFileAttributes;
    FCharged: Integer;
    FRootIds: array[0..SpiderRootLimit-1] of Integer;
    FRoots: TSpiderRoots;
    FState: array of TSpiderPathState;
    FDocuments: array of QWord;
    FRootCount, FFiles, FUnverified, FOmitted: Integer;
    FEpoch: LongInt;
    FPreview: Boolean;
    FGaps: String;
    function Group(const Root, Kind, Path, Title: String): Integer;
    function Folder(Root: Integer; const Path: String; Virtual: Boolean): Integer;
    function Link(FromNode, ToNode: Integer; const Origin: String): Boolean;
    function PythonOwner(const Path: String): Integer;
    procedure AddFile(const Item: TSpiderItem; Root: Integer);
    function Visual(Id: Integer): TSpiderVisual;
    procedure Account(Bytes: Integer);
  public
    constructor Create(Memory: TSpiderMemory; FileAttributes: TSpiderFileAttributes = nil);
    destructor Destroy; override;
    function Build(Input: TSpiderCapture; Cancel, CancelFreeze: TWebCancel): Boolean;
    function Project(const View: TSpiderView; Cancel: TWebCancel): TSpiderScene;
    property Graph: TWebGraph read FGraph;
    property Epoch: LongInt read FEpoch;
  end;

function SpiderPathState(const Path: String; Check: TSpiderPathCheck;
  FileAttributes: TSpiderFileAttributes = nil): TSpiderPathState;
function SpiderFitsReservation(Active, Candidate: Int64): Boolean;

function FamilyOf(Kinds: TRelations): TLinkFamily;

implementation

uses Windows, Math, StrUtils, Generics.Collections, LazUTF8;

const
  ProjectKind: array[TSpiderRootKind] of String = ('.dev project', 'Python folder',
    'CMake context', 'Open documents');
  ProjectLink = 'Project membership';
  VirtualLink = 'Virtual grouping';
  PhysicalLink = 'Physical grouping';
  RootLink = 'Workspace membership';

function FamilyOf(Kinds: TRelations): TLinkFamily;
begin
  if wrIncludes in Kinds then Result := lkIncludes
  else if wrImports in Kinds then Result := lkImports
  else if wrInherits in Kinds then Result := lkInherits
  else Result := lkUses;
end;

function SpiderFitsReservation(Active, Candidate: Int64): Boolean;
begin
  Result := (Active >= 0) and (Candidate >= 0) and
    (Candidate <= MaxWebBytes - SpiderCaptureSlots * SpiderCaptureLimit -
      SpiderAuxiliaryLimit - Active);
end;

procedure TSpiderMemory.AcquireCapture;
begin
  if InterlockedIncrement(FCaptures) <= SpiderCaptureSlots then Exit;
  InterlockedDecrement(FCaptures);
  raise EInvalidOp.Create('All Spiderweb capture slots are in use');
end;

procedure TSpiderMemory.ReleaseCapture;
begin
  InterlockedDecrement(FCaptures);
end;

procedure TSpiderMemory.Change(var Bytes, Peak: LongInt; Delta: Integer);
var Current, Previous: LongInt;
begin
  Current := InterlockedExchangeAdd(Bytes, Delta) + Delta;
  repeat
    Previous := InterlockedCompareExchange(Peak, 0, 0);
    if Current <= Previous then Exit;
  until InterlockedCompareExchange(Peak, Current, Previous) = Previous;
end;

procedure TSpiderMemory.Charge(Delta: Integer; Capture: Boolean);
begin
  Change(FBytes, FPeak, Delta);
  if Capture then Change(FCaptureBytes, FCapturePeak, Delta);
end;

function TSpiderMemory.Peak: Integer;
begin
  Result := InterlockedCompareExchange(FPeak, 0, 0) + SpiderAuxiliaryLimit;
end;

function TSpiderMemory.CapturePeak: Integer;
begin
  Result := InterlockedCompareExchange(FCapturePeak, 0, 0);
end;

function TextBytes(const S: String): Integer;
begin
  Result := Length(S);
  if Result > 0 then Inc(Result, 40);
end;

function SafeText(const S: String): String;
var I: Integer;
begin
  Result := S;
  for I := 1 to Length(Result) do
    if Result[I] < ' ' then Result[I] := ' ';
end;

constructor TSpiderCapture.Create(Memory: TSpiderMemory);
begin
  inherited Create;
  Memory.AcquireCapture;
  FMemory := Memory;
  Charge(0, 0);
end;

destructor TSpiderCapture.Destroy;
begin
  FItems := nil;
  FRoots := Default(TSpiderRoots);
  if FMemory <> nil then begin
    Account(0);
    FMemory.ReleaseCapture;
  end;
  inherited Destroy;
end;

procedure TSpiderCapture.Account(Bytes: Integer);
begin
  FMemory.Charge(Bytes - FCharged, True);
  FCharged := Bytes;
end;

function TSpiderCapture.Charge(Extra, NewSlots: Integer): Boolean;
var Base, Growth: Integer;
begin
  // Charge the old buffer too when the allocator must move it.
  Base := InstanceSize + 4096 + FBytes;
  Growth := NewSlots * SizeOf(TSpiderItem);
  Result := Base + Extra + Length(FItems) * SizeOf(TSpiderItem) + Growth <= SpiderCaptureLimit;
  if Result then begin
    if Growth <> 0 then begin
      Account(Base + Extra + Length(FItems) * SizeOf(TSpiderItem) + Growth);
      try
        SetLength(FItems, NewSlots);
      finally
        Account(Base + Length(FItems) * SizeOf(TSpiderItem));
      end;
    end;
    Account(Base + Extra + Length(FItems) * SizeOf(TSpiderItem));
    Inc(FBytes, Extra);
  end;
end;

function TSpiderCapture.AddRoot(const Root: TSpiderRoot): Integer;
var I: Integer;
begin
  for I := 0 to FRootCount-1 do
    if (FRoots[I].Kind = Root.Kind) and (FRoots[I].Path = Root.Path) then Exit(I);
  if (FRootCount = SpiderRootLimit) or (Length(Root.Path) > SpiderTextLimit) or
     (Length(Root.Directory) > SpiderTextLimit) or (Length(Root.Title) > SpiderTextLimit) or
     (Length(Root.Problem) > SpiderTextLimit) or
     not Charge(TextBytes(Root.Path) + TextBytes(Root.Directory) +
       TextBytes(Root.Title) + TextBytes(Root.Problem), 0) then begin
    Inc(RootsOmitted);
    Exit(-1);
  end;
  Result := FRootCount;
  FRoots[Result] := Root;
  Inc(FRootCount);
end;

procedure TSpiderCapture.Add(const Item: TSpiderItem);
var Grow: Integer;
begin
  Grow := 0;
  if FCount = Length(FItems) then Grow := Min(SpiderItemLimit, Max(32, FCount + FCount div 4));
  if (FCount = SpiderItemLimit) or (Length(Item.Path) > SpiderTextLimit) or
     (Length(Item.Folder) > SpiderTextLimit) or (Length(Item.Caption) > SpiderTextLimit) or
     not Charge(TextBytes(Item.Path) + TextBytes(Item.Folder) + TextBytes(Item.Caption), Grow) then begin
    Inc(Omitted);
    Exit;
  end;
  FItems[FCount] := Item;
  Inc(FCount);
end;

function SpiderPathState(const Path: String; Check: TSpiderPathCheck;
  FileAttributes: TSpiderFileAttributes): TSpiderPathState;
var I, Start, Stop: Integer; Base, Piece, Stem: String; Attr: DWORD;

  function Attributes(const Name: UnicodeString): DWORD;
  begin
    if Assigned(FileAttributes) then Result := FileAttributes(Name)
    else Result := GetFileAttributesW(PWideChar(Name));
  end;

begin
  Result := spBlocked;
  if (Length(Path) < 4) or (Length(Path) > SpiderTextLimit) or
     not CharInSet(Path[1], ['A'..'Z','a'..'z']) or (Copy(Path, 2, 2) <> ':\') then Exit;
  for I := 4 to Length(Path) do
    if (Path[I] < ' ') or CharInSet(Path[I], ['/',':','*','?','"','<','>','|']) then Exit;
  Start := 4;
  repeat
    Stop := PosEx('\', Path, Start);
    if Stop = 0 then Stop := Length(Path)+1;
    Piece := Copy(Path, Start, Stop-Start);
    if (Piece = '') or CharInSet(Piece[Length(Piece)], ['.',' ']) then Exit;
    I := Pos('.', Piece);
    if I = 0 then Stem := UpperCase(Piece) else Stem := UpperCase(Copy(Piece, 1, I-1));
    if (Stem = 'CON') or (Stem = 'PRN') or (Stem = 'AUX') or (Stem = 'NUL') or
       (Stem = 'CONIN$') or (Stem = 'CONOUT$') or
       ((Length(Stem) >= 4) and ((Copy(Stem,1,3) = 'COM') or (Copy(Stem,1,3) = 'LPT')) and
         ((Length(Stem) = 4) and CharInSet(Stem[4], ['0'..'9']) or
          (Copy(Stem,4,MaxInt) = '¹') or (Copy(Stem,4,MaxInt) = '²') or
          (Copy(Stem,4,MaxInt) = '³'))) then Exit;
    Start := Stop + 1;
  until Stop > Length(Path);
  Base := LowerCase(ExtractFileExt(Path));
  if MatchText(Base, ['.dev','.exe','.dll','.com','.scr','.msi','.lnk','.url','.bat','.cmd']) or
     SameText(ExtractFileName(Path), 'lapis-project.json') then Exit;
  // Inventory records membership from the capture. All Windows filesystem
  // validation belongs to the explicit open path, including drive lookup.
  if Check = spCheckRecorded then Exit(spUnverified);
  Base := Copy(Path, 1, 3);
  if not (GetDriveTypeW(PWideChar(UTF8Decode(Base))) in [DRIVE_FIXED, DRIVE_REMOVABLE, DRIVE_RAMDISK]) then Exit;
  I := PosEx('\', Path, 4);
  while I > 0 do begin
    Base := Copy(Path, 1, I-1);
    Attr := Attributes(UTF8Decode(Base));
    if Attr = INVALID_FILE_ATTRIBUTES then Exit(spMissing);
    if (Attr and FILE_ATTRIBUTE_REPARSE_POINT) <> 0 then Exit;
    I := PosEx('\', Path, I+1);
  end;
  Attr := Attributes(UTF8Decode(Path));
  if Attr = INVALID_FILE_ATTRIBUTES then Exit(spMissing);
  if (Attr and (FILE_ATTRIBUTE_DIRECTORY or FILE_ATTRIBUTE_REPARSE_POINT)) <> 0 then Exit;
  Result := spLocal;
end;

constructor TSpiderStructure.Create(Memory: TSpiderMemory; FileAttributes: TSpiderFileAttributes);
begin
  inherited Create;
  FMemory := Memory;
  FFileAttributes := FileAttributes;
  FGraph := TWebGraph.Create(SpiderStoreLimit);
  FGraph.OnAccount := Account;
  SetLength(FState, MaxWebNodes);
  SetLength(FDocuments, MaxWebNodes);
end;

destructor TSpiderStructure.Destroy;
begin
  FGraph.Free;
  Account(0);
  inherited Destroy;
end;

procedure TSpiderStructure.Account(Bytes: Integer);
begin
  FMemory.Charge(Bytes - FCharged, False);
  FCharged := Bytes;
end;

function TSpiderStructure.Group(const Root, Kind, Path, Title: String): Integer;
var N: TWebNode;
begin
  N := Default(TWebNode);
  N.Kind := nkGroup;
  N.Root := Root;
  N.Config := Kind;
  N.Source := Path;
  N.Qualified := SafeText(Title);
  Result := FGraph.Intern(N);
end;

function TSpiderStructure.Link(FromNode, ToNode: Integer; const Origin: String): Boolean;
var Fact: TWebFact;
begin
  Fact := Default(TWebFact);
  Fact.Src := FromNode;
  Fact.Dst := ToNode;
  Fact.Seed := -1;
  Fact.Kind := wrContains;
  Fact.Origin := Origin;
  Fact.Support := wsStructure;
  Result := (FromNode >= 0) and (ToNode >= 0) and FGraph.Add(Fact, FGraph.Fence);
end;

function TSpiderStructure.Folder(Root: Integer; const Path: String; Virtual: Boolean): Integer;
var Parent, Slash, Before: Integer; Kind, Origin, Name: String; Owner: TWebNode;
begin
  if Path = '' then Exit(FRootIds[Root]);
  if FRootIds[Root] < 0 then Exit(-1);
  Slash := LastDelimiter('/\', Path);
  if Virtual then begin
    Kind := 'Virtual folder';
    Origin := VirtualLink;
  end else begin
    Kind := 'Physical folder';
    Origin := PhysicalLink;
  end;
  Name := Copy(Path, Slash+1, MaxInt);
  Owner := FGraph.Nodes[FRootIds[Root]];
  Before := FGraph.NodeCount;
  Result := Group(Owner.Root, Kind, Path, Name);
  if Result <> Before then Exit;
  if Slash < 2 then Parent := FRootIds[Root]
  else Parent := Folder(Root, Copy(Path, 1, Slash-1), Virtual);
  if not Link(Parent, Result, Origin) then Result := -1;
end;

function TSpiderStructure.PythonOwner(const Path: String): Integer;
var I, Longest: Integer;
begin
  Result := -1;
  Longest := 0;
  for I := 0 to FRootCount-1 do
    if (FRoots[I].Kind = srPython) and (Length(FRoots[I].Directory) > Longest) and
       StartsText(IncludeTrailingPathDelimiter(FRoots[I].Directory), Path) then begin
      Result := I;
      Longest := Length(FRoots[I].Directory);
    end;
end;

procedure TSpiderStructure.AddFile(const Item: TSpiderItem; Root: Integer);
var N, Owner: TWebNode; Id, Parent: Integer; GroupPath: String; State: TSpiderPathState;
begin
  if (Root < 0) or (FRootIds[Root] < 0) then begin Inc(FOmitted); Exit end;
  N := Default(TWebNode);
  Owner := FGraph.Nodes[FRootIds[Root]];
  N.Root := Owner.Root;
  N.Kind := nkFile;
  N.Source := Item.Path;
  if Item.Path = '' then begin
    N.Source := 'untitled:' + IntToStr(Item.Document);
    N.Qualified := SafeText(Item.Caption);
    State := spUntitled;
  end else begin
    N.Qualified := SafeText(ExtractFileName(Item.Path));
    State := SpiderPathState(Item.Path, spCheckRecorded, FFileAttributes);
  end;
  if State = spBlocked then begin Inc(FOmitted); Exit end;
  Id := FGraph.Intern(N);
  if (Id < 0) or not Link(FRootIds[Root], Id, ProjectLink) then begin Inc(FOmitted); Exit end;
  if FState[Id] = spNone then begin
    FState[Id] := State;
    Inc(FFiles);
    if State = spUnverified then Inc(FUnverified);
  end;
  if Item.Document <> 0 then FDocuments[Id] := Item.Document;

  Parent := Folder(Root, Item.Folder, True);
  if not Link(Parent, Id, VirtualLink) then Inc(FOmitted);
  GroupPath := ExtractFileDir(Item.Path);
  if (FRoots[Root].Directory <> '') and SameText(GroupPath, FRoots[Root].Directory) then
    GroupPath := ''
  else if (FRoots[Root].Directory <> '') and
      StartsText(IncludeTrailingPathDelimiter(FRoots[Root].Directory), GroupPath) then
    Delete(GroupPath, 1, Length(IncludeTrailingPathDelimiter(FRoots[Root].Directory)))
  else if (GroupPath <> '') and (FRoots[Root].Directory <> '') then
    GroupPath := 'Outside project\' + GroupPath;
  Parent := Folder(Root, GroupPath, False);
  if not Link(Parent, Id, PhysicalLink) then Inc(FOmitted);
end;

function TSpiderStructure.Build(Input: TSpiderCapture; Cancel, CancelFreeze: TWebCancel): Boolean;
var I, Root, Workspace, Loose: Integer; Item: TSpiderItem; Known: TDictionary<String,Integer>;
    Coverage: TCoverage; Line: String;
begin
  Result := False;
  if Assigned(Cancel) and Cancel() then Exit;
  FEpoch := Input.Epoch;
  FPreview := Input.Preview;
  FOmitted := Input.Omitted;
  FRootCount := Input.RootCount;
  FRoots := Input.FRoots;
  Workspace := Group('workspace', 'Workspace', 'workspace', 'Workspace');
  Loose := -1;
  for I := 0 to FRootCount-1 do begin
    with FRoots[I] do begin
      FRootIds[I] := Group(IntToStr(Ord(Kind)) + ':' + Path, ProjectKind[Kind], Path, Title);
      Link(Workspace, FRootIds[I], RootLink);
      if Kind = srOpen then Loose := I;
      Line := SafeText(Title) + ' · ' + IntToStr(Offered) + ' inventory entries';
      if Capped then Line := Line + ' · inventory limit reached';
      if Problem <> '' then Line := Line + ' · ' + SafeText(Problem);
      if Length(FGaps) < 8192 then FGaps := FGaps + LineEnding + Line;
    end;
  end;
  if Input.RootsOmitted > 0 then
    FGaps := FGaps + LineEnding + IntToStr(Input.RootsOmitted) + ' roots omitted by capture limits.';
  if Input.CMakeEnabled then
    FGaps := FGaps + LineEnding + 'CMake shows existing contexts and open members. Unlisted files and database hints are unavailable.'
  else
    FGaps := FGaps + LineEnding + 'CMake integration is disabled.';
  Known := TDictionary<String,Integer>.Create;
  try
    // Admit known project membership first. Open overlays then strengthen the
    // captured identity without adding membership to an unrelated project.
    for I := 0 to Input.Count-1 do begin
      if (I and 127 = 0) and Assigned(Cancel) and Cancel() then Exit;
      Item := Input.FItems[I];
      if Item.Kind = siDocument then Continue;
      Root := Item.Root;
      if (Root < 0) or (Root >= FRootCount) then begin Inc(FOmitted); Continue end;
      if Item.Kind = siFolder then begin
        if Folder(Root, Item.Path, True) < 0 then Inc(FOmitted);
        Continue;
      end;
      if (FRoots[Root].Kind = srPython) and (PythonOwner(Item.Path) <> Root) then Continue;
      AddFile(Item, Root);
      if not Known.ContainsKey(Item.Path) then Known.Add(Item.Path, Root);
    end;
    for I := 0 to Input.Count-1 do begin
      if (I and 127 = 0) and Assigned(Cancel) and Cancel() then Exit;
      Item := Input.FItems[I];
      if Item.Kind <> siDocument then Continue;
      if Known.ContainsKey(Item.Path) then Continue;
      Root := Item.Root;
      if Root < 0 then Root := Loose;
      AddFile(Item, Root);
    end;
  finally Known.Free end;
  Coverage := Default(TCoverage);
  Coverage.Scope := 'structural inventory';
  Coverage.Seed := Workspace;
  Coverage.Kind := wrContains;
  Coverage.Inventory := True;
  Coverage.Sequence := 1;
  Coverage.Answer := anAnswered;
  Coverage.Partial := FPreview or (FOmitted > 0) or (Input.RootsOmitted > 0);
  Coverage.Capped := Coverage.Partial and not FPreview;
  if FPreview then Coverage.Answer := anRunning;
  FGraph.Submit(Coverage, [], FGraph.Fence);
  Result := FGraph.TryFreeze(FGraph.Fence, CancelFreeze);
end;

function TSpiderStructure.Visual(Id: Integer): TSpiderVisual;
var N: TWebNode;
begin
  Result := Default(TSpiderVisual);
  N := FGraph.Nodes[Id];
  Result.Key := N.Key;
  Result.Title := N.Qualified;
  Result.Path := N.Source;
  Result.Kind := N.Config;
  Result.State := FState[Id];
  Result.Document := FDocuments[Id];
  Result.Parent := -1;
  if N.IsFile then Result.Kind := 'File';
end;

function TSpiderStructure.Project(const View: TSpiderView; Cancel: TWebCancel): TSpiderScene;
var Scene: TSpiderScene; Ids: array[0..SpiderSceneLimit-1] of Integer;
    Depth: array[0..SpiderSceneLimit-1] of Integer;
    FirstKid, KidCount: array[0..SpiderSceneLimit-1] of Integer;
    I, J, Id, Start, N, H, Leaves, EdgeId, Bytes: Integer; Edge: TWebEdge; Item: TWebNode;
    FindText, Origin: String;

  function Allowed(Index: Integer): Boolean;
  var K: Integer; Grade: TGrade; F: TWebFact; E: TWebEdge;
  begin
    E := FGraph.Edges[Index];
    if E.Kind <> wrContains then Exit(False);
    for K := 0 to E.Count-1 do begin
      F := FGraph.Evidence(Index, K, Grade);
      if (F.Origin = Origin) or (F.Origin = RootLink) then Exit(True);
    end;
    Result := False;
  end;

  // The first containing group in stable reverse adjacency order.
  function ContainerOf(Child: Integer): String;
  var K: Integer;
  begin
    for K := FGraph.First(Child, True) to FGraph.AfterLast(Child, True)-1 do
      if Allowed(FGraph.Adjacent(K, True)) then
        Exit(FGraph.Nodes[FGraph.Edges[FGraph.Adjacent(K, True)].Src].Key);
    Result := '';
  end;

  // Leaves take consecutive rows in depth-first order and each group is
  // centred on its first and last placed member, so subtrees never interleave.
  procedure Place(Index: Integer);
  var K, Y: Integer;
  begin
    if KidCount[Index] = 0 then begin
      Y := Leaves * 45;
      Inc(Leaves);
    end else begin
      for K := FirstKid[Index] to FirstKid[Index] + KidCount[Index] - 1 do Place(K);
      Y := (Scene.Nodes[FirstKid[Index]].Bounds.Top +
        Scene.Nodes[FirstKid[Index] + KidCount[Index] - 1].Bounds.Top) div 2;
    end;
    Scene.Nodes[Index].Bounds := Types.Rect(Depth[Index] * 220, Y, Depth[Index] * 220 + 186, Y + 32);
  end;

  function ChargeVisual(const V: TSpiderVisual): Boolean;
  var Extra: Integer;
  begin
    Extra := TextBytes(V.Key) + TextBytes(V.Title) + TextBytes(V.Path) + TextBytes(V.Kind) +
      TextBytes(V.Container);
    Result := Bytes + Extra <= SpiderSceneByteLimit;
    if Result then Inc(Bytes, Extra);
  end;

  procedure AddNode(Child, ParentIndex, Layer: Integer);
  var V: TSpiderVisual;
  begin
    V := Visual(Child);
    if not ChargeVisual(V) then begin
      Inc(Scene.NodesHidden);
      Exit;
    end;
    Ids[N] := Child;
    Depth[N] := Layer;
    Scene.Nodes[N] := V;
    Scene.Nodes[N].Parent := ParentIndex;
    Inc(N);
  end;

begin
  Result := nil;
  if not FGraph.Frozen or (View.Epoch <> FEpoch) then Exit;
  Scene := TSpiderScene.Create;
  try
    Scene.View := View;
    Scene.Preview := FPreview;
    Scene.RootCount := FRootCount;
    Scene.Files := FFiles;
    Scene.Unverified := FUnverified;
    Scene.Omitted := FOmitted;
    Scene.Gaps := FGaps;
    Scene.Accounted := FGraph.AccountedBytes;
    if FGraph.Capped then Scene.Gaps := Scene.Gaps + LineEnding + 'Graph storage limit reached.';
    // Include both arrays during a resize. Admit visible nodes before search hits.
    Bytes := Scene.InstanceSize + 2 * (SpiderSceneLimit + SpiderHitLimit) * SizeOf(TSpiderVisual) +
      TextBytes(Scene.Gaps) + TextBytes(View.Search) + TextBytes(View.Scope) + TextBytes(View.Selection) +
      TextBytes(View.Target);
    if Bytes > SpiderSceneByteLimit then Exit;
    FindText := UTF8LowerCase(View.Search);
    Start := 0;
    H := 0;
    if View.Scope <> '' then
      for I := 0 to FGraph.NodeCount-1 do begin
        if (I and 127 = 0) and Assigned(Cancel) and Cancel() then Exit;
        Item := FGraph.Nodes[I];
        if (Item.Kind = nkGroup) and (Item.Key = View.Scope) then begin
          Start := I;
          Break;
        end;
      end;
    case View.Grouping of
      sgVirtual: Origin := VirtualLink;
      sgPhysical: Origin := PhysicalLink;
      sgProject: Origin := ProjectLink;
    end;
    N := 0;
    SetLength(Scene.Nodes, SpiderSceneLimit);
    AddNode(Start, -1, 0);
    I := 0;
    while I < N do begin
      if Assigned(Cancel) and Cancel() then Exit;
      Id := Ids[I];
      FirstKid[I] := N;
      for J := FGraph.First(Id, False) to FGraph.AfterLast(Id, False)-1 do begin
        if (J and 127 = 0) and Assigned(Cancel) and Cancel() then Exit;
        EdgeId := FGraph.Adjacent(J, False);
        if not Allowed(EdgeId) then Continue;
        Edge := FGraph.Edges[EdgeId];
        Inc(Scene.Nodes[I].Children);
        if N < SpiderSceneLimit then AddNode(Edge.Dst, I, Depth[I]+1)
        else Inc(Scene.NodesHidden);
      end;
      // Members of one group are admitted contiguously in breadth-first order.
      KidCount[I] := N - FirstKid[I];
      Scene.Nodes[I].Hidden := Scene.Nodes[I].Children - KidCount[I];
      Inc(I);
    end;
    SetLength(Scene.Nodes, N);
    Leaves := 0;
    if N > 0 then Place(0);
    for I := 1 to N-1 do Scene.Nodes[I].Container := Scene.Nodes[Scene.Nodes[I].Parent].Key;
    SetLength(Scene.Hits, SpiderHitLimit);
    if FindText <> '' then
      for I := 0 to FGraph.NodeCount-1 do begin
        if (I and 127 = 0) and Assigned(Cancel) and Cancel() then Exit;
        Item := FGraph.Nodes[I];
        if not Item.IsFile or (Pos(FindText, UTF8LowerCase(Item.Source + ' ' + Item.Qualified)) = 0) then Continue;
        Inc(Scene.Matches);
        if H = SpiderHitLimit then Continue;
        Scene.Hits[H] := Visual(I);
        Scene.Hits[H].Container := ContainerOf(I);
        if ChargeVisual(Scene.Hits[H]) then Inc(H)
        else Scene.Hits[H] := Default(TSpiderVisual);
      end;
    SetLength(Scene.Hits, H);
    if View.Target <> '' then
      for I := 0 to FGraph.NodeCount-1 do begin
        if (I and 127 = 0) and Assigned(Cancel) and Cancel() then Exit;
        Item := FGraph.Nodes[I];
        if not Item.IsFile or not SameFileName(Item.Source, View.Target) then Continue;
        Scene.Located := Visual(I);
        Scene.Located.Container := ContainerOf(I);
        Scene.HasLocated := ChargeVisual(Scene.Located);
        if not Scene.HasLocated then Scene.Located := Default(TSpiderVisual);
        Break;
      end;
    Result := Scene;
    Scene := nil;
  finally Scene.Free end;
end;

end.
