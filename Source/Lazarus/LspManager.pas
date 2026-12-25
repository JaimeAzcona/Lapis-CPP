// SPDX-License-Identifier: GPL-2.0-or-later
unit LspManager;

{$mode delphi}{$H+}

interface

uses Classes, SysUtils, Generics.Collections, LspSession, LspDocuments;

type
  TLspSessionClass = class of TLspSession;
  TLspSetup = procedure(Session: TLspSession) of object;

  // Bind at open or when workspace membership changes. Subsequent edits and
  // requests use the binding, without scanning parent folders per keystroke.
  TLspManager = class
  private
    FSessions: TObjectList<TLspSession>;
    FBindings: TDictionary<String, TLspSession>;
    FSetup: TLspSetup;
    function GetCount: Integer;
    function GetItem(Index: Integer): TLspSession;
  public
    constructor Create(Setup: TLspSetup);
    destructor Destroy; override;
    function Bind(const Path, Root: String; Kind: TLspSessionClass): TLspSession;
    function Find(const Path: String): TLspSession;
    procedure Close(const Path: String);
    procedure Clear;
    procedure SettingsChanged(Kind: TLspSessionClass; const Root: String = '');
    // Changes on disk since the last call, for every server. True if there were any
    // that the editor did not make. Call it now and then.
    function TakeFileChanges: Boolean;
    procedure Retire(Kind: TLspSessionClass; const Root: String = '');
    function Sessions(Kind: TLspSessionClass; const Root: String = ''): TArray<TLspSession>;
    function All: TArray<TLspSession>;
    class function Matches(Session: TLspSession; Kind: TLspSessionClass; const Root: String): Boolean; static;
    property Count: Integer read GetCount;
    // The same sessions as All, without a copy.
    property Items[Index: Integer]: TLspSession read GetItem;
  end;

implementation

constructor TLspManager.Create(Setup: TLspSetup);
begin
  inherited Create;
  FSetup := Setup;
  FSessions := TObjectList<TLspSession>.Create(True);
  FBindings := TDictionary<String, TLspSession>.Create;
end;

destructor TLspManager.Destroy;
begin
  FBindings.Free;
  FSessions.Free;
  inherited;
end;

function TLspManager.GetCount: Integer;
begin
  Result := FSessions.Count;
end;

function TLspManager.GetItem(Index: Integer): TLspSession;
begin
  Result := FSessions[Index];
end;

function TLspManager.Find(const Path: String): TLspSession;
begin
  if (Path = '') or not FBindings.TryGetValue(TLspDocuments.Key(Path), Result) then Result := nil;
end;

procedure TLspManager.Close(const Path: String);
var Session: TLspSession;
begin
  Session := Find(Path);
  if Session = nil then Exit;
  FBindings.Remove(TLspDocuments.Key(Path));
  Session.DocumentClosed(Path);
  if not FBindings.ContainsValue(Session) then begin
    Session.OnChange := nil;
    FSessions.Remove(Session);
  end;
end;

function TLspManager.Bind(const Path, Root: String; Kind: TLspSessionClass): TLspSession;
var Workspace: String; Session: TLspSession;
begin
  Result := nil;
  if Path = '' then Exit;
  if (Kind = nil) or (Kind.LanguageId(Path) = '') then begin
    Close(Path);
    Exit;
  end;
  if Root = '' then Workspace := ExtractFileDir(ExpandFileName(Path))
  else Workspace := ExpandFileName(Root);
  if Length(Workspace) > 3 then Workspace := ExcludeTrailingPathDelimiter(Workspace);
  for Session in FSessions do
    if (Session.ClassType = Kind) and SameFileName(Session.WorkspaceRoot, Workspace) then begin
      Result := Session;
      Break;
    end;
  if Assigned(Result) and (Find(Path) = Result) then Exit;
  Close(Path);
  if Result = nil then begin
    Result := Kind.Create;
    try
      Result.WorkspaceRoot := Workspace;
      FSetup(Result);
      FSessions.Add(Result);
      Result.WatchFiles;
    except
      Result.Free;
      raise;
    end;
  end;
  FBindings.Add(TLspDocuments.Key(Path), Result);
  Result.DocumentOpened(Path);
end;

class function TLspManager.Matches(Session: TLspSession; Kind: TLspSessionClass; const Root: String): Boolean;
begin
  Result := Assigned(Session) and (Session.ClassType = Kind) and
    ((Root = '') or SameFileName(IncludeTrailingPathDelimiter(ExpandFileName(Root)),
      IncludeTrailingPathDelimiter(Session.WorkspaceRoot)));
end;

function TLspManager.Sessions(Kind: TLspSessionClass; const Root: String): TArray<TLspSession>;
var Session: TLspSession;
begin
  Result := nil;
  for Session in FSessions do
    if Matches(Session, Kind, Root) then Result := Result + [Session];
end;

function TLspManager.All: TArray<TLspSession>;
begin
  Result := FSessions.ToArray;
end;

procedure TLspManager.Retire(Kind: TLspSessionClass; const Root: String);
var Path: String;
begin
  for Path in FBindings.Keys.ToArray do
    if Matches(FBindings[Path], Kind, Root) then Close(Path);
end;

procedure TLspManager.SettingsChanged(Kind: TLspSessionClass; const Root: String);
var Session: TLspSession;
begin
  for Session in FSessions do if Matches(Session, Kind, Root) then begin
    FSetup(Session);
    Session.SettingsChanged;
  end;
end;

function TLspManager.TakeFileChanges: Boolean;
var Session: TLspSession;
begin
  Result := False;
  for Session in FSessions do if Session.TakeFileChanges then Result := True;
end;

procedure TLspManager.Clear;
var Session: TLspSession;
begin
  for Session in FSessions do Session.OnChange := nil;
  FBindings.Clear;
  FSessions.Clear;
end;

end.
