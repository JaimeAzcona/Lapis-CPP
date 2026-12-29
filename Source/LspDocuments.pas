// SPDX-License-Identifier: GPL-2.0-or-later
unit LspDocuments;
{$IFDEF FPC}{$mode delphi}{$H+}{$ENDIF}

interface

uses SysUtils, Classes, ExtCtrls, LspClient,
  {$IFDEF FPC}fpjson, FpcJsonAccess, Generics.Collections, LspSync;
  {$ELSE}System.JSON, System.Generics.Collections;{$ENDIF}

type
  TLspBufferReader = function(const FileName: String; out Text: String): Boolean of object;
  TLspPrepareOpen = procedure(const FileName: String) of object;

  // One set per server. UI-thread only. Keep editor identities across restarts,
  // but never replay saved snapshots over a more recent unsaved buffer.
  TLspDocuments = class
  private type
    TDocument = class
      Path, Language: String;
      {$IFDEF FPC}SentText: UTF8String; // retained only for incremental sync
      {$ENDIF}
      Version: Integer; // zero while disconnected
      Revision: Int64; // local, never reused when a path is reopened
      {$IFDEF FPC}Opened: Int64;{$ENDIF} // the count of changes on disk at that time
      Dirty: Boolean;
      SnapshotBytes: Integer; // zero when the current text is unknown
    end;
  private
    FItems: TObjectDictionary<String, TDocument>;
    {$IFDEF FPC}FClosed: TDictionary<String, Int64>;{$ENDIF} // the count of changes when it was closed
    FTimer: TTimer;
    FRevision: Int64;
    FClient: TLspClient; // borrowed only between Connect and Disconnect
    {$IFDEF FPC}FSync: TLspSync;{$ENDIF}
    FRead: TLspBufferReader;
    FPrepare: TLspPrepareOpen;
    procedure Touch(D: TDocument);
    procedure SendOpen(D: TDocument);
    procedure SendClose(D: TDocument);
    function Flush(D: TDocument{$IFDEF FPC}; Force: Boolean = False{$ENDIF}): Boolean;
    procedure OnTimer(Sender: TObject);
  public
    constructor Create(Read: TLspBufferReader; Prepare: TLspPrepareOpen);
    destructor Destroy; override;
    class function Key(const Path: String): String; static;
    procedure Connect(Client: TLspClient{$IFDEF FPC}; const Sync: TLspSync{$ENDIF});
    procedure Disconnect;
    function HasDocuments: Boolean;
    function RevisionOf(const Path: String): Int64;
    // UTF-8 bytes of the current local snapshot, or zero if unknown.
    function SnapshotBytesOf(const Path: String): Integer;
    {$IFDEF FPC}
    // An open document whose current text the server does not have yet.
    function Unsent(const Path: String): Boolean;
    {$ENDIF}
    // The version last sent for an open document; -1 if this set does not track it.
    function VersionOf(const Path: String): Integer;
    property Revision: Int64 read FRevision;
    procedure Reopen;
    procedure Open(const Path, Language: String);
    procedure Edit(const Path: String);
    function Save(const Path: String): Boolean;
    procedure Close(const Path: String);
    function BeforeRequest(const Path: String): Boolean;
    // Sends every pending edit: workspace-wide requests must see all open buffers.
    {$IFDEF FPC}
    // False: the server still has old text of a buffer, so do not ask it now. Without
    // document sync it only knows the disk, which is no reason to refuse.
    function FlushAll: Boolean;
    {$ELSE}
    procedure FlushAll;
    {$ENDIF}
    {$IFDEF FPC}
    // The server has the current text of every document.
    function Synchronized: Boolean;
    function Count: Integer;
    // For a server that looks at the disk again only when a document was saved: tells
    // it so for one open document. Its text and the revisions stay as they are.
    procedure Refresh;
    // Whether another file has changed on disk since the server was given this document.
    // The server may have included it, and nothing says when it has read it again.
    function OthersChanged(const Path: String): Boolean;
    // Closes this document for the server and opens it again with its current text. The
    // server then reads what it includes from the disk.
    procedure Renew(const Path: String);
    // One that is not open and has changed on disk since it was, or at all.
    function ClosedChanged(const Path: String): Boolean;
    // One that the server has open, or ''.
    function AnyOpen: String;
    {$ENDIF}
    function AcceptDiagnostics(const Path: String; Version: TJSONValue): Boolean;
  end;

{$IFDEF FPC}
// Counts every change to any open document of any server, and every save and
// change on disk that the IDE knows of. A result computed before the count moved
// may describe text that no longer exists.
function LspMutations: Int64;
// How many of these only opened a file. That gives a server the text that it could read
// from the disk already, so what it said before still holds.
function LspOpenings: Int64;
// The IDE learned that this file changed on disk, or that some did. DocumentSaved counts
// by itself. Only graph results depend on it: the revisions that rename checks stay.
procedure LspFilesChanged(const Path: String = '');
// The same after NoteFileChange was told of each file, or if no server includes them.
procedure LspChangesTaken;
// For OthersChanged. Counts no mutation. UI thread.
procedure NoteFileChange(const Path: String);
// The same as soon as Windows reports a change that nobody has looked at. Any thread.
procedure LspDiskTouched;
{$ENDIF}

implementation

{$IFDEF FPC}
var
  Mutations, Touches, Openings: Int64;
  // The last change on disk with its file, and the last one of any other file.
  DiskCount, LatestChange, OtherChange: Int64;
  LatestFile: String;
  // By file, the count of its last change. Above the limit every file counts as changed.
  FileChanges: TDictionary<String, Int64>;
  AnyChange: Int64;

function LspMutations: Int64;
begin
  Result := Mutations + InterlockedExchangeAdd64(Touches, 0);
end;

function LspOpenings: Int64;
begin
  Result := Openings;
end;

procedure LspDiskTouched;
begin
  InterlockedIncrement64(Touches);
end;

procedure Mutated;
begin
  Inc(Mutations);
  NoteLspActivity;
end;

procedure LspFilesChanged(const Path: String);
begin
  NoteFileChange(Path);
  Mutated;
end;

procedure LspChangesTaken;
begin
  Mutated;
end;

procedure NoteFileChange(const Path: String);
var Name: String;
begin
  if Path = '' then Name := '' else Name := TLspDocuments.Key(Path);
  if Name <> LatestFile then OtherChange := LatestChange;
  Inc(DiskCount);
  LatestFile := Name;
  LatestChange := DiskCount;
  if Name = '' then OtherChange := DiskCount; // it can be any file
  if (Name = '') or (FileChanges.Count >= 20000) then begin
    AnyChange := DiskCount;
    FileChanges.Clear;
  end else FileChanges.AddOrSetValue(Name, DiskCount);
end;
{$ENDIF}

constructor TLspDocuments.Create(Read: TLspBufferReader; Prepare: TLspPrepareOpen);
begin
  inherited Create;
  FRead := Read;
  FPrepare := Prepare;
  FItems := TObjectDictionary<String, TDocument>.Create([doOwnsValues]);
  {$IFDEF FPC}FClosed := TDictionary<String, Int64>.Create;{$ENDIF}
  FTimer := TTimer.Create(nil);
  FTimer.Enabled := False;
  FTimer.Interval := 400;
  FTimer.OnTimer := OnTimer;
end;

destructor TLspDocuments.Destroy;
begin
  FTimer.Free;
  FItems.Free;
  {$IFDEF FPC}FClosed.Free;{$ENDIF}
  inherited;
end;

class function TLspDocuments.Key(const Path: String): String;
begin
  Result := AnsiLowerCase(ExpandFileName(Path));
end;

procedure TLspDocuments.Connect(Client: TLspClient{$IFDEF FPC}; const Sync: TLspSync{$ENDIF});
var D: TDocument;
begin
  {$IFDEF FPC}FSync := Sync;{$ENDIF}
  FClient := Client;
  for D in FItems.Values do SendOpen(D);
end;

function TLspDocuments.HasDocuments: Boolean;
begin
  Result := FItems.Count > 0;
end;

procedure TLspDocuments.Disconnect;
var D: TDocument;
begin
  FTimer.Enabled := False;
  FClient := nil;
  for D in FItems.Values do begin
    D.Version := 0;
    {$IFDEF FPC}D.SentText := '';{$ENDIF}
    D.Dirty := False;
  end;
end;

procedure TLspDocuments.Touch(D: TDocument);
begin
  Inc(FRevision);
  {$IFDEF FPC}Mutated;{$ENDIF}
  D.Revision := FRevision;
end;

function TLspDocuments.RevisionOf(const Path: String): Int64;
var D: TDocument;
begin
  if FItems.TryGetValue(Key(Path), D) then Result := D.Revision
  else Result := 0;
end;

function TLspDocuments.SnapshotBytesOf(const Path: String): Integer;
var D: TDocument;
begin
  Result := 0;
  if FItems.TryGetValue(Key(Path), D) and (D.Version > 0) and not D.Dirty then
    Result := D.SnapshotBytes;
end;

{$IFDEF FPC}
function TLspDocuments.Unsent(const Path: String): Boolean;
var D: TDocument;
begin
  Result := FItems.TryGetValue(Key(Path), D) and ((D.Version = 0) or D.Dirty);
end;
{$ENDIF}

function TLspDocuments.VersionOf(const Path: String): Integer;
var D: TDocument;
begin
  if FItems.TryGetValue(Key(Path), D) then Result := D.Version
  else Result := -1;
end;

procedure TLspDocuments.SendOpen(D: TDocument);
var Text: String; Doc: TJSONObject;
begin
  if not Assigned(FClient) or (D.Version <> 0) or not FRead(D.Path, Text) then Exit;
  if Assigned(FPrepare) then FPrepare(D.Path);
  {$IFDEF FPC}if D.Revision = 0 then Inc(Openings);{$ENDIF}
  Touch(D);
  D.Version := 1;
  D.Dirty := False;
  {$IFDEF FPC}D.Opened := DiskCount;{$ENDIF}
  {$IFDEF FPC}
  if FSync.Change = lcIncremental then D.SentText := Text;
  D.SnapshotBytes := Length(Text); // local source snapshot, even without didOpen support
  if not FSync.OpenClose then Exit;
  {$ENDIF}
  Doc := TJSONObject.Create;
  Doc.AddPair('uri', PathToUri(D.Path));
  Doc.AddPair('languageId', D.Language);
  Doc.AddPair('version', {$IFDEF FPC}TJSONIntegerNumber{$ELSE}TJSONNumber{$ENDIF}.Create(1));
  Doc.AddPair('text', Text);
  FClient.Notify('textDocument/didOpen', TJSONObject.Create.AddPair('textDocument', Doc));
  {$IFDEF FPC}FClient.HurrySide;{$ENDIF}
end;

function DocumentId(const Path: String): TJSONObject;
begin
  Result := TJSONObject.Create.AddPair('textDocument', TJSONObject.Create.AddPair('uri', PathToUri(Path)));
end;

procedure TLspDocuments.SendClose(D: TDocument);
begin
  if (D.Version > 0) {$IFDEF FPC}and FSync.OpenClose{$ENDIF} then
    FClient.Notify('textDocument/didClose', DocumentId(D.Path));
  {$IFDEF FPC}D.SentText := '';{$ENDIF}
  D.Version := 0;
  D.Dirty := False;
end;

procedure TLspDocuments.Reopen;
var D: TDocument;
begin
  for D in FItems.Values do begin
    SendClose(D);
    SendOpen(D);
  end;
end;

procedure TLspDocuments.Open(const Path, Language: String);
var K: String; D: TDocument;
begin
  K := Key(Path);
  if not FItems.TryGetValue(K, D) then begin
    D := TDocument.Create;
    D.Path := Path;
    D.Language := Language;
    FItems.Add(K, D);
  end;
  SendOpen(D);
end;

procedure TLspDocuments.Close(const Path: String);
var K: String; D: TDocument;
begin
  K := Key(Path);
  if not FItems.TryGetValue(K, D) then Exit;
  SendClose(D);
  {$IFDEF FPC}FClosed.AddOrSetValue(K, DiskCount);{$ENDIF}
  Inc(FRevision);
  {$IFDEF FPC}Mutated;{$ENDIF}
  FItems.Remove(K);
end;

procedure TLspDocuments.Edit(const Path: String);
var D: TDocument;
begin
  {$IFDEF FPC}Mutated;{$ENDIF}
  // During startup didOpen will read the latest contents itself.
  if not FItems.TryGetValue(Key(Path), D) or (D.Version = 0) then Exit;
  Touch(D);
  D.SnapshotBytes := 0;
  D.Dirty := True;
  FTimer.Enabled := False;
  FTimer.Enabled := True;
end;

{$IFDEF FPC}
function TLspDocuments.Count: Integer;
begin
  Result := FItems.Count;
end;

function TLspDocuments.Synchronized: Boolean;
var D: TDocument;
begin
  for D in FItems.Values do
    if D.Dirty or (D.Version = 0) then Exit(False);
  Result := FClient <> nil;
end;
{$ENDIF}

function TLspDocuments.Flush(D: TDocument{$IFDEF FPC}; Force: Boolean{$ENDIF}): Boolean;
var Text: String; Doc, Params, Change: TJSONObject; Changes: TJSONArray;
begin
  if D.Version = 0 then Exit(False);
  if not D.Dirty then Exit(True);
  {$IFDEF FPC}
  if FSync.Change = lcNone then Exit(False);
  // The server is far behind. The document stays dirty, and a later flush sends
  // its latest text once instead of queueing every version of it.
  if FClient.Congested and not Force then begin
    FTimer.Enabled := True; // the only failure that time can end
    Exit(False);
  end;
  {$ENDIF}
  if not FRead(D.Path, Text) then Exit(False);
  {$IFDEF FPC}D.SnapshotBytes := Length(Text);{$ENDIF}
  Inc(D.Version);
  Doc := TJSONObject.Create.AddPair('uri', PathToUri(D.Path));
  Doc.AddPair('version', {$IFDEF FPC}TJSONIntegerNumber{$ELSE}TJSONNumber{$ENDIF}.Create(D.Version));
  {$IFDEF FPC}
  if FSync.Change = lcIncremental then begin
    Change := IncrementalChange(D.SentText, Text, FSync.Encoding);
    D.SentText := Text;
  end else
  {$ENDIF}
    Change := TJSONObject.Create.AddPair('text', Text);
  Changes := TJSONArray.Create;
  Changes.Add(Change);
  Params := TJSONObject.Create.AddPair('textDocument', Doc);
  Params.AddPair('contentChanges', Changes);
  FClient.Notify('textDocument/didChange', Params);
  {$IFDEF FPC}FClient.HurrySide;{$ENDIF}
  D.Dirty := False;
  Result := True;
end;

procedure TLspDocuments.OnTimer(Sender: TObject);
var D: TDocument;
begin
  FTimer.Enabled := False;
  for D in FItems.Values do
    if D.Dirty then Flush(D);
end;

function TLspDocuments.BeforeRequest(const Path: String): Boolean;
var D: TDocument;
begin
  {$IFDEF FPC}if Assigned(FClient) and FClient.Congested then Exit(False);{$ENDIF}
  Result := FItems.TryGetValue(Key(Path), D) and Flush(D);
end;

{$IFDEF FPC}
function TLspDocuments.FlushAll: Boolean;
var D: TDocument;
begin
  Result := True;
  for D in FItems.Values do
    if D.Dirty and not Flush(D) and (FSync.Change <> lcNone) then Result := False;
end;
{$ELSE}
procedure TLspDocuments.FlushAll;
var D: TDocument;
begin
  for D in FItems.Values do
    if D.Dirty then Flush(D);
end;
{$ENDIF}

// False for a new file saved for the first time. The adapter picks its language.
function TLspDocuments.Save(const Path: String): Boolean;
var D: TDocument; Params: TJSONObject;
  {$IFDEF FPC}Text: String;{$ENDIF}
begin
  {$IFDEF FPC}
  NoteFileChange(Path);
  Mutated; // also for a file unknown here, which a server may read from the disk
  {$ENDIF}
  Result := FItems.TryGetValue(Key(Path), D);
  if not Result or (D.Version = 0) then Exit;
  {$IFDEF FPC}
  // With sync disabled the server only has access to the disk copy.
  if FSync.Change = lcNone then D.Dirty := False;
  {$ENDIF}
  if not Flush(D{$IFDEF FPC}, True{$ENDIF}) then Exit;
  {$IFDEF FPC}
  if not FSync.Save then Exit;
  if FSync.IncludeText and not FRead(D.Path, Text) then Exit;
  {$ENDIF}
  Params := DocumentId(D.Path);
  {$IFDEF FPC}if FSync.IncludeText then Params.AddPair('text', Text);{$ENDIF}
  FClient.Notify('textDocument/didSave', Params);
  {$IFDEF FPC}FClient.HurrySide;{$ENDIF}
end;

{$IFDEF FPC}
procedure TLspDocuments.Refresh;
var Params: TJSONObject; Path, Text: String;
begin
  Path := AnyOpen;
  if (Path = '') or not FSync.Save or FSync.IncludeText and not FRead(Path, Text) then Exit;
  Params := DocumentId(Path);
  if FSync.IncludeText then Params.AddPair('text', Text);
  FClient.Notify('textDocument/didSave', Params);
end;

function TLspDocuments.OthersChanged(const Path: String): Boolean;
var D: TDocument;
begin
  if not FItems.TryGetValue(Key(Path), D) or (D.Version = 0) then Exit(True);
  if Key(Path) = LatestFile then Result := OtherChange > D.Opened else Result := LatestChange > D.Opened;
end;

procedure TLspDocuments.Renew(const Path: String);
var D: TDocument; Text: String;
begin
  if (FClient = nil) or not FItems.TryGetValue(Key(Path), D) or (D.Version = 0) then Exit;
  if not FRead(D.Path, Text) then Exit; // it could not be opened again
  SendClose(D);
  SendOpen(D);
end;

function TLspDocuments.ClosedChanged(const Path: String): Boolean;
var K: String; Changed, Closed: Int64;
begin
  if (AnyChange = 0) and (FileChanges.Count = 0) then Exit(False);
  K := Key(Path);
  if FItems.ContainsKey(K) then Exit(False);
  if not FileChanges.TryGetValue(K, Changed) then Changed := 0;
  if not FClosed.TryGetValue(K, Closed) then Closed := 0;
  Result := (Changed > Closed) or (AnyChange > Closed);
end;

function TLspDocuments.AnyOpen: String;
var D: TDocument;
begin
  if FClient <> nil then
    for D in FItems.Values do if D.Version > 0 then Exit(D.Path);
  Result := '';
end;
{$ENDIF}

function TLspDocuments.AcceptDiagnostics(const Path: String; Version: TJSONValue): Boolean;
var D: TDocument;
begin
  Result := FItems.TryGetValue(Key(Path), D) and (D.Version > 0) and not D.Dirty;
  if not Result or not Assigned(Version) or (Version is TJSONNull) then Exit;
  {$IFDEF FPC}
  // AsInt64 would raise for a number out of its range.
  Result := FitsInteger(Version) and (Version.AsFloat = D.Version);
  {$ELSE}
  Result := (Version is TJSONNumber) and (TJSONNumber(Version).AsInt = D.Version);
  {$ENDIF}
end;

{$IFDEF FPC}
initialization
  FileChanges := TDictionary<String, Int64>.Create;
finalization
  FileChanges.Free;
{$ENDIF}
end.
