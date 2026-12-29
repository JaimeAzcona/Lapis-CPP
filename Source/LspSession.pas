{
    This file is part of Lapis++ (a fork of Embarcadero Dev-C++).

    Lapis++ is free software; you can redistribute it and/or modify
    it under the terms of the GNU General Public License as published by
    the Free Software Foundation; either version 2 of the License, or
    (at your option) any later version.

    Lapis++ is distributed in the hope that it will be useful,
    but WITHOUT ANY WARRANTY; without even the implied warranty of
    MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
    GNU General Public License for more details.
}

// Shared document requests and notifications for one language server.
unit LspSession;
{$IFDEF FPC}{$mode delphi}{$H+}{$ENDIF}

interface

uses
  SysUtils, Classes, LspClient, LspDocuments,
  {$IFDEF FPC}fpjson, FpcJsonAccess, Generics.Collections, Generics.Defaults, LspCapabilities, EditorPositions, LspSync, LspWorkspace, LspLocations,
    ExtCtrls, LspLifecycle, LspFileWatch;
  {$ELSE}System.JSON, System.Generics.Collections;{$ENDIF}

type
  TLspDiagnostic = record
    // SynEdit buffer coordinates (1-based line and character)
    StartLine, StartChar, EndLine, EndChar: integer;
    Severity: integer; // 1 error, 2 warning, 3 information, 4 hint (LSP DiagnosticSeverity)
    Message: String;
  end;
  TLspDiagnostics = TArray<TLspDiagnostic>;

  TLspState = (csIdle, csNotFound, csStarting, csReady, csStopped);

  // A location from the server (1-based line and character); FileName '' if the server found none
  TLspLocationProc = {$IFNDEF FPC}reference to {$ENDIF}procedure(const FileName: String; Line, Char: integer){$IFDEF FPC} of object{$ENDIF};

  // One completion proposal from the server
  TLspCompletionItem = record
    Name: String; // identifier to insert, e.g. "area"
    Signature: String; // what follows the name in the server's label, e.g. "() const"; '' if none
    Detail: String; // type or return type, e.g. "int"
    Kind: integer; // LSP CompletionItemKind
    SortText: String;
  end;
  TLspCompletionItems = TArray<TLspCompletionItem>;
  // Incomplete: the server sent only its best matches (it may send others once more text is typed)
  TLspCompletionProc = {$IFNDEF FPC}reference to {$ENDIF}procedure(const Items: TLspCompletionItems; Incomplete: boolean){$IFDEF FPC} of object{$ENDIF};

  {$IFDEF FPC}
  TLspLocation = LspLocations.TLspLocation;
  TLspLocations = LspLocations.TLspLocations;
  {$ELSE}
  // A range in a file (1-based lines and characters, like SynEdit's buffer coordinates)
  TLspLocation = record
    FileName: String;
    Line, Char, EndLine, EndChar: integer;
  end;
  TLspLocations = TArray<TLspLocation>;
  {$ENDIF}
  TLspLocationsProc = {$IFNDEF FPC}reference to {$ENDIF}procedure(const Locations: TLspLocations; const Error: String){$IFDEF FPC} of object{$ENDIF};

  TLspTextEdit = record
    StartLine, StartChar, EndLine, EndChar: integer; // 1-based
    NewText: String;
  end;
  TLspFileEdits = record
    FileName: String;
    // documentChanges: the document version the edits were computed for; -1 if none given
    Version: Integer;
    Edits: TArray<TLspTextEdit>;
  end;
  TLspWorkspaceEdit = TArray<TLspFileEdits>;
  TLspRenameProc = {$IFNDEF FPC}reference to {$ENDIF}procedure(const Changes: TLspWorkspaceEdit; const Error: String){$IFDEF FPC} of object{$ENDIF};

  // The signatures of the function being called, e.g. "max(int a, int b) -> int" (overloads too)
  TLspSignaturesProc = {$IFNDEF FPC}reference to {$ENDIF}procedure(const Labels: TArray<String>){$IFDEF FPC} of object{$ENDIF};

  {$IFDEF FPC}
  // The LCL document adapter supplies snapshots on the main thread.
  TBufferReader = TLspBufferReader;
  TLspOutcome = (loDisconnected, loRetired, loCancelled, loStale, loError, loSuccess);
  TLspHoverProc = procedure(const Text: String) of object;
  // A document or workspace symbol, flattened; Depth > 0 inside a hierarchical parent.
  TLspSymbol = record
    Name, Detail, Container, FileName: String;
    Kind, Line, Char, Depth: Integer; // 1-based position of the name (selection range)
  end;
  TLspSymbols = TArray<TLspSymbol>;
  TLspSymbolsProc = procedure(const Symbols: TLspSymbols; const Error: String) of object;
  // A code action Lapis++ can apply: a WorkspaceEdit and no server command.
  TLspCodeAction = record
    Title, Kind: String;
    Edit: TLspWorkspaceEdit;
  end;
  TLspCodeActions = TArray<TLspCodeAction>;
  // Refused: actions that need a server command (or carry an unusable edit); never run.
  TLspCodeActionsProc = procedure(const Actions: TLspCodeActions; Refused: Integer; const Error: String) of object;
  TLspFinished = procedure(Sender: TObject; Id: Integer; Outcome: TLspOutcome) of object;
  {$ENDIF}

  TLspSession = class
  private
    fClient: TLspClient;
    fState: TLspState;
    fExe: String;
    fRestarts: integer;
    {$IFDEF FPC}
    fLaunch: TLspLaunch;
    fTimer: TTimer;
    fDeadline, fReadySince: QWord;
    fDropReason: TLspOutcome;
    fLastError, fStartPath: String;
    fFeatures: TLspFeatures;
    fSync: TLspSync;
    fWorkspace: TLspWorkspace;
    fLease: Int64;
    fReferencesHere: Integer;
    fTouched: TDictionary<String, Boolean>; // files edited or saved since this server started
    fWatch: TLspFileWatch;
    fSaved: TDictionary<String, Int64>; // what the editor wrote, by LspFileStamp
    fMissed: TLspNews; // what the server could not be told yet
    fWatchAgain: QWord; // when to try once more to watch the files, 0 if there is no need
    fEpoch, fReplyEpoch: Integer;
    fReplyTouched: Boolean;
    fGiveUp: TTimer; // runs while an abandoned request is still with the server
    fStalled, fWorking: Boolean; // as last shown
    fReplyError: String;
    {$ENDIF}
    fDocuments: TLspDocuments;
    fDiags: TDictionary<String, TLspDiagnostics>;
    fOnChange: TNotifyEvent;
    class function Key(const FileName: String): String; static;

    {$IFDEF FPC}
    function GetEncoding: TLspEncoding;
    procedure Tick(Sender: TObject);
    procedure GiveUp(Sender: TObject);
    procedure Busy(Sender: TObject);
    procedure Watch;
    procedure Detach;
    procedure Failed(const Reason: String; Retry: Boolean = False);
    function Relaunched: Boolean;
    {$ENDIF}
    procedure EnsureStarted(const FileName: String);
    procedure Initialized;
    function Snapshot(const FileName: String; out Text: String): Boolean;

    procedure HandleNotification(const Method: String; Params: TJSONValue);
    procedure HandleExit(Sender: TObject);
    procedure Changed(const FileName: String);
    function PositionParams(const FileName: String; Line, Char: integer): TJSONObject;
  protected
    {$IFDEF FPC}
    function RecoveryClock: QWord; virtual;
    // The server ended before it answered initialize. True if it should start again at
    // once with other arguments. That costs no restart, so it must not be True forever.
    function OtherArguments: Boolean; virtual;
    // How the user can restart this server, as a sentence; '' if there is no way.
    function RestartHint: String; virtual;
    // Uses in the asked file itself, of the references result being delivered.
    property ReferencesHere: Integer read fReferencesHere;
    // The asked file was edited or saved since the server started, so an index may
    // still have an older text of it. Of the result being delivered, like the next.
    property AskedFileChanged: Boolean read fReplyTouched;
    function Touched(const FileName: String): Boolean;
    // Learned was called since the result was asked for.
    function LearnedSince: Boolean;
    // The server now knows more than before, so an earlier request may have missed it.
    procedure Learned;
    // Before the server starts. True declares window.workDoneProgress.
    function WantsProgress: Boolean; virtual;
    // The files whose changes on disk matter to this server; nil if none do.
    class function WatchedFiles: TLspFileFilter; virtual;
    // What else of the disk counts for it, read on the thread of the watch; nil if nothing.
    class function Survey: TLspSurvey; virtual;
    // Tells the server what other programs changed. What stays in News is told later.
    procedure TellChanges(const Changes: TLspFileChanges; var News: TLspNews; const Facts: IInterface); virtual;
    procedure RefreshDocuments;
    function AnyOpen: String;
    procedure Progress(const Token: String; Value: TJSONValue); virtual;
    // From the reply to initialize, '' if the server does not say.
    procedure ServerVersion(const Version: String); virtual;
    {$ENDIF}
    function FindServer: String; virtual; abstract;
    function Arguments: String; virtual; abstract;
    procedure PrepareOpen(const FileName: String); virtual;
    property Client: TLspClient read fClient;
  public
    {$IFDEF FPC}
    ReadBuffer: TBufferReader;
    // Synchronous bookkeeping only, before result delivery or on disposal.
    OnFinished: TLspFinished;
    ServerPath, WorkspaceRoot: String;
    OnSetting: TLspSettingReader;
    // Why the request failed. Valid in OnFinished, '' unless the outcome is loError.
    property ReplyError: String read fReplyError;
    property Features: TLspFeatures read fFeatures;
    property Encoding: TLspEncoding read GetEncoding;
    function Hover(const FileName: String; Line, Char: Integer; OnResult: TLspHoverProc;
      RequestId: PLspId = nil): Boolean;
    procedure Cancel(RequestId: Integer);
    // The request waits here for an abandoned one that the server still works on.
    function Waiting(RequestId: Integer): Boolean;
    // False if a $/cancelRequest for this method can harm the server. Then the
    // client never sends one, and the graph must not use the method at all.
    function CancelSafe(const Method: String): Boolean; virtual;
    // textDocument/documentSymbol: hierarchical DocumentSymbol[] or flat SymbolInformation[].
    // textDocument/codeAction at Line:Char (1-based, negotiated units) with the diagnostics on that
    // line as context; only edit-only actions come back.
    function CodeActions(const FileName: String; Line, Char: Integer; const OnResult: TLspCodeActionsProc;
      RequestId: PLspId = nil): Boolean;
    function DocumentSymbols(const FileName: String; const OnResult: TLspSymbolsProc;
      RequestId: PLspId = nil): Boolean;
    // workspace/symbol for Query; FileName is the open document whose revision the reply follows.
    function WorkspaceSymbols(const FileName, Query: String; const OnResult: TLspSymbolsProc;
      RequestId: PLspId = nil): Boolean;
    // Like FindDefinition, with every target the server returns (none: an empty list).
    function FindDefinitions(const FileName: String; Line, Char: Integer; Declaration: Boolean;
      const OnResult: TLspLocationsProc; RequestId: PLspId = nil): Boolean;
    procedure InitializeReply(Value: TJSONValue; const Error: String);
    // Begins to watch the files below the root, once.
    procedure WatchFiles;
    // Passes on what has been seen since the last call. Never waits. True if files
    // changed that the editor did not write itself.
    function TakeFileChanges: Boolean;

    // The narrow surface a graph request broker uses. None of it sends or
    // changes documents, and nothing in the product calls it yet.
    // Lease names one ready connection and is never reused. Zero while not ready.
    property Lease: Int64 read fLease;
    function Synchronized: Boolean;
    // No editor request is pending and everything queued has been written.
    function Quiet: Boolean;
    function Pending: Integer; // editor requests without an answer
    function DocumentRevision(const FileName: String): Int64;
    function OthersChanged(const FileName: String): Boolean;
    // Whether places in this file can be from before a change, because the server does not
    // read it again while it is closed.
    function PlacesOld(const FileName: String): Boolean; virtual;
    function ClosedChanged(const FileName: String): Boolean;
    // Lets the server read what this document includes from the disk again. Nothing else
    // makes sure of that. False if it is not possible now, since a request is under way.
    function Renew(const FileName: String): Boolean;
    // A change on disk that nobody has looked at yet.
    function FilesUnsettled: Boolean;
    function DocumentSnapshotBytes(const FileName: String): Integer;
    function DocumentUnsent(const FileName: String): Boolean;
    procedure AttachSide(const Lane: ILspSideLane);
    procedure DetachSide(const Lane: ILspSideLane);
    function SideRequest(const Method, Params: String): Integer;
    procedure SideCancel(RequestId: Integer);
    function SideOwed: Integer;
    function Load: TLspLoad;
    // False for a method that the graph must not send to this server.
    function SideAllowed(const Method: String): Boolean; virtual;
    // True if the server computes diagnostics only in a pause between requests, so
    // that steady requests would keep them away for good.
    function NeedsPauses: Boolean; virtual;
    // Open documents whose latest text has no diagnostics yet. They may never come.
    function Undiagnosed: Integer;
    // The server runs but has not taken any waiting input for some time.
    function Stalled: Boolean;
    // Why a command cannot be sent for this file now; '' if nothing special is known.
    function NotReadyReason(const FileName: String): String;
    // What a references result of this size may be missing; '' if nothing is known to be.
    // Valid while the result is delivered.
    function ReferencesNote(Count: Integer): String; virtual;
    // Which files a references search covers, if that is less than the whole project; else ''.
    function ReferencesScope: String; virtual;
    // What the answers to this method leave out at this time, whoever asks; '' if nothing
    // is known to be.
    function AnswerScope(const Method: String): String; virtual;
    // As ReferencesNote, for an answer that somebody else than the editor got. Here: how
    // many of the uses are in the file that was asked about.
    function LimitNote(const FileName: String; Count, Here: Integer): String; virtual;
    {$ENDIF}
    class function ServerName: String; virtual; abstract;
    class function LanguageId(const FileName: String): String; virtual; abstract;
    constructor Create; virtual;
    destructor Destroy; override;
    procedure DocumentOpened(const FileName: String);
    procedure DocumentChanged(const FileName: String);
    procedure DocumentSaved(const FileName: String);
    procedure DocumentClosed(const FileName: String);
    // Reopen documents with updated language settings.
    procedure SettingsChanged;
    procedure Shutdown;
    function Diagnostics(const FileName: String): TLspDiagnostics;
    // FPC drops callbacks after cancellation, disconnect or invalidation of
    // the source buffer. OnFinished also covers these discarded requests.
    // Asks the server where the symbol at Line/Char (1-based buffer coordinates) of an open file is
    // defined (or, with Declaration, declared). False if the server cannot answer for this file now;
    // otherwise OnResult is called later, on the UI thread.
    function FindDefinition(const FileName: String; Line, Char: integer; Declaration: boolean;
      const OnResult: TLspLocationProc
      {$IFDEF FPC}; RequestId: PLspId = nil{$ENDIF}): boolean;
    // Asks the server for completions at Line/Char (1-based buffer coordinates, the caret) of an open
    // file. False if the server cannot answer for this file now; otherwise OnResult is called later, on
    // the UI thread, with the items in the server's order of relevance (possibly none).
    function Complete(const FileName: String; Line, Char: integer; const OnResult: TLspCompletionProc
      {$IFDEF FPC}; RequestId: PLspId = nil{$ENDIF}): boolean;
    // Signature help at Line/Char (just after the opening parenthesis of a call). False if the server
    // cannot answer for this file now; otherwise OnResult is called later (no labels: none known).
    function SignatureHelp(const FileName: String; Line, Char: integer; const OnResult: TLspSignaturesProc
      {$IFDEF FPC}; RequestId: PLspId = nil{$ENDIF}): boolean;
    // References include the declaration. Coverage depends on the server and its index.
    function References(const FileName: String; Line, Char: integer; const OnResult: TLspLocationsProc
      {$IFDEF FPC}; RequestId: PLspId = nil{$ENDIF}): boolean;
    // The edits that rename the symbol at Line/Char to NewName; nothing is changed here
    function Rename(const FileName: String; Line, Char: integer; const NewName: String;
      const OnResult: TLspRenameProc
      {$IFDEF FPC}; RequestId: PLspId = nil{$ENDIF}): boolean;
    {$IFDEF FPC}
    // The version last sent for FileName, -1 if this session does not track it.
    function DocumentVersion(const FileName: String): Integer;
    {$ENDIF}
    // Short text for the status bar, e.g. "the server: 1 error, 2 warnings"; '' when not applicable
    function StatusText(const FileName: String): String;
    property State: TLspState read fState;
    property ExePath: String read fExe;
    // Fired when diagnostics or the state change (FileName '' for all files)
    property OnChange: TNotifyEvent read fOnChange write fOnChange;
  end;

// Reads a WorkspaceEdit (null gives no changes). Returns '' or a message for the user when
// the edit must be refused as a whole: file operations, malformed changes or ranges.
function ParseWorkspaceEdit(Res: TJSONValue; out Changes: TLspWorkspaceEdit): String;

implementation

uses Windows, StrUtils
  {$IFNDEF FPC}, System.Generics.Defaults, main, Editor{$ENDIF};

{$IFDEF FPC}
var LeaseCount: Int64;

type
  TJSONBool = TJSONBoolean;
  TJSONNumber = TJSONIntegerNumber;
  // Owned by the client only while the request is pending. Disconnect
  // removes all receivers before the document set can be released.
  TLspReply = class
  private
    FDocuments: TLspDocuments;
    FPath: String;
    FRevision, FWorkspaceRevision: Int64;
    FEpoch: Integer;
    FSession: TLspSession;
    procedure Finish(Outcome: TLspOutcome);
    function Current(const Error: String): Boolean;
  public
    Id: Integer;
    Location: TLspLocationProc;
    Completion: TLspCompletionProc;
    Signatures: TLspSignaturesProc;
    Locations: TLspLocationsProc;
    Rename: TLspRenameProc;
    HoverText: TLspHoverProc;
    Symbols: TLspSymbolsProc;
    Actions: TLspCodeActionsProc;
    procedure ActionsResult(Res: TJSONValue; const Error: String);
    procedure SymbolsResult(Res: TJSONValue; const Error: String);
    procedure HoverResult(Res: TJSONValue; const Error: String);
    destructor Destroy; override;
    constructor Create(Session: TLspSession; const Path: String);
    procedure DefinitionResult(Res: TJSONValue; const Error: String);
    procedure CompletionResult(Res: TJSONValue; const Error: String);
    procedure SignatureResult(Res: TJSONValue; const Error: String);
    procedure ReferencesResult(Res: TJSONValue; const Error: String);
    procedure RenameResult(Res: TJSONValue; const Error: String);
  end;

constructor TLspReply.Create(Session: TLspSession; const Path: String);
begin
  inherited Create;
  FSession := Session;
  FDocuments := Session.fDocuments;
  FPath := Path;
  FRevision := FDocuments.RevisionOf(Path);
  FWorkspaceRevision := FDocuments.Revision;
  FEpoch := Session.fEpoch;
end;

procedure TLspReply.Finish(Outcome: TLspOutcome);
var Session: TLspSession;
begin
  Session := FSession;
  FSession := nil; // result handlers may retire this session or submit another request
  if Outcome <> loError then Session.fReplyError := '';
  if (Id <> 0) and Assigned(Session.OnFinished) then Session.OnFinished(Session, Id, Outcome);
end;

destructor TLspReply.Destroy;
begin
  if Assigned(FSession) then Finish(FSession.fDropReason);
  inherited;
end;

function TLspReply.Current(const Error: String): Boolean;
begin
  FSession.fReplyEpoch := FEpoch;
  FSession.fReplyTouched := FSession.fTouched.ContainsKey(FDocuments.Key(FPath));
  Result := (FRevision <> 0) and (FDocuments.RevisionOf(FPath) = FRevision);
  if not Result or ((Assigned(Rename) or Assigned(Actions)) and (FWorkspaceRevision <> FDocuments.Revision)) then Finish(loStale)
  else if Error <> '' then begin
    FSession.fReplyError := Error;
    Finish(loError);
  end
  else Finish(loSuccess);
end;
{$ENDIF}

constructor TLspSession.Create;
begin
  inherited Create;
  {$IFDEF FPC}
  fTimer := TTimer.Create(nil);
  fTimer.Enabled := False;
  fTimer.OnTimer := Tick;
  fTouched := TDictionary<String, Boolean>.Create;
  fSaved := TDictionary<String, Int64>.Create;
  {$ENDIF}
  fDocuments := TLspDocuments.Create(Snapshot, PrepareOpen);
  fDiags := TDictionary<String, TLspDiagnostics>.Create;
  fState := csIdle;
end;

destructor TLspSession.Destroy;
begin
  Shutdown;
  {$IFDEF FPC}
  if Assigned(fWatch) then fWatch.Stop; // frees itself
  fTimer.Free;
  fTouched.Free;
  fSaved.Free;
  {$ENDIF}
  FreeAndNil(fDiags);
  FreeAndNil(fDocuments);
  inherited;
end;

class function TLspSession.Key(const FileName: String): String;
begin
  Result := TLspDocuments.Key(FileName);
end;

{$IFDEF FPC}
function TLspSession.GetEncoding: TLspEncoding;
begin
  Result := fSync.Encoding;
end;

procedure TLspSession.Cancel(RequestId: Integer);
begin
  if not Assigned(fClient) then Exit;
  fDropReason := loCancelled;
  try fClient.Cancel(RequestId) finally fDropReason := loDisconnected end;
  GiveUp(nil);
end;

procedure TLspSession.GiveUp(Sender: TObject);
var Left: Cardinal;
begin
  Left := 0;
  if Assigned(fClient) then Left := fClient.DropAbandoned;
  if Assigned(fGiveUp) then fGiveUp.Enabled := False
  else if Left > 0 then begin
    fGiveUp := TTimer.Create(fTimer); // freed with it
    fGiveUp.Enabled := False;
    fGiveUp.OnTimer := GiveUp;
  end;
  if Left = 0 then Exit;
  fGiveUp.Interval := Left;
  fGiveUp.Enabled := True;
end;

function TLspSession.Waiting(RequestId: Integer): Boolean;
begin
  Result := Assigned(fClient) and fClient.Waiting(RequestId);
end;

function TLspSession.CancelSafe(const Method: String): Boolean;
begin
  Result := True;
end;

function TLspSession.Synchronized: Boolean;
begin
  // Nor does it know the files while a change on disk is on its way to it.
  Result := (fLease <> 0) and (fMissed = []) and not (Assigned(fWatch) and fWatch.Unsettled) and fDocuments.Synchronized;
end;

function TLspSession.Quiet: Boolean;
begin
  Result := (fLease <> 0) and (fClient.PendingCount = 0) and fClient.OutboxIdle;
end;

function TLspSession.Pending: Integer;
begin
  if fLease = 0 then Exit(0);
  Result := fClient.PendingCount;
end;

function TLspSession.DocumentRevision(const FileName: String): Int64;
begin
  Result := fDocuments.RevisionOf(FileName);
end;

function TLspSession.DocumentUnsent(const FileName: String): Boolean;
begin
  Result := fDocuments.Unsent(FileName);
end;

function TLspSession.PlacesOld(const FileName: String): Boolean;
begin
  Result := False;
end;

function TLspSession.ClosedChanged(const FileName: String): Boolean;
begin
  Result := fDocuments.ClosedChanged(FileName);
end;

function TLspSession.OthersChanged(const FileName: String): Boolean;
begin
  Result := fDocuments.OthersChanged(FileName);
end;

function TLspSession.Renew(const FileName: String): Boolean;
begin
  Result := (fState = csReady) and Quiet and Synchronized and (SideOwed = 0) and (fDocuments.VersionOf(FileName) > 0);
  if not Result then Exit;
  fDocuments.Renew(FileName);
  fDiags.Remove(Key(FileName)); // new ones come
  Changed(FileName);
end;

function TLspSession.FilesUnsettled: Boolean;
begin
  Result := (fMissed <> []) or (Assigned(fWatch) and fWatch.Unsettled);
end;

function TLspSession.DocumentSnapshotBytes(const FileName: String): Integer;
begin
  Result := fDocuments.SnapshotBytesOf(FileName);
end;

procedure TLspSession.AttachSide(const Lane: ILspSideLane);
begin
  if (fLease <> 0) and (fClient.SideLane <> Lane) then fClient.SideLane := Lane;
end;

procedure TLspSession.DetachSide(const Lane: ILspSideLane);
begin
  if Assigned(fClient) and (fClient.SideLane = Lane) then fClient.SideLane := nil;
end;

function TLspSession.SideRequest(const Method, Params: String): Integer;
begin
  if fLease = 0 then Exit(0);
  Result := fClient.SideRequest(Method, Params);
end;

procedure TLspSession.SideCancel(RequestId: Integer);
begin
  if fLease <> 0 then fClient.SideCancel(RequestId);
end;

function TLspSession.SideOwed: Integer;
begin
  if fLease = 0 then Exit(0);
  Result := fClient.SideOwed;
end;

function TLspSession.Load: TLspLoad;
begin
  if Assigned(fClient) then Result := fClient.Load else Result := Default(TLspLoad);
end;

function TLspSession.SideAllowed(const Method: String): Boolean;
begin
  Result := CancelSafe(Method);
end;

function TLspSession.NeedsPauses: Boolean;
begin
  Result := False;
end;

function TLspSession.Undiagnosed: Integer;
begin
  // An edit removes the entry, and only an open document has one.
  if fLease = 0 then Exit(0);
  Result := fDocuments.Count - fDiags.Count;
end;

function TLspSession.Stalled: Boolean;
begin
  Result := (fState = csReady) and Assigned(fClient) and fClient.Stalled;
end;

function TLspSession.NotReadyReason(const FileName: String): String;
begin
  Result := '';
  if LanguageId(FileName) = '' then Exit;
  case fState of
    csNotFound: Result := ServerName + ' was not found.';
    csStarting: Result := ServerName + ' is still starting.';
    csStopped: Result := ServerName + ' is not running: ' + fLastError;
    csReady:
      if not Assigned(fClient) or fClient.Failing then Result := ServerName + ' is being restarted.'
      else if fClient.Working then
        Result := TrimRight(ServerName + ' is busy and has not read your last changes yet. It goes on when it is done. ' + RestartHint)
      else if fClient.Deserted then
        Result := ServerName + ' has ended without an answer. It is restarted if nothing else comes.'
      else if fClient.Stalled then
        Result := ServerName + ' is not reading its input. It is restarted if this goes on.'
      else if fClient.Congested then
        Result := Format('%s has %d MB of changes still to read. Try again in a moment.',
          [ServerName, fClient.Load.OutBytes div (1024 * 1024)]);
  end;
end;

function TLspSession.RestartHint: String;
begin
  Result := '';
end;

function TLspSession.LearnedSince: Boolean;
begin
  Result := fReplyEpoch <> fEpoch;
end;

procedure TLspSession.Learned;
begin
  Inc(fEpoch);
end;

function TLspSession.WantsProgress: Boolean;
begin
  Result := False;
end;

procedure TLspSession.Progress(const Token: String; Value: TJSONValue);
begin
end;

procedure TLspSession.ServerVersion(const Version: String);
begin
end;

class function TLspSession.WatchedFiles: TLspFileFilter;
begin
  Result := nil;
end;

class function TLspSession.Survey: TLspSurvey;
begin
  Result := nil;
end;

procedure TLspSession.TellChanges(const Changes: TLspFileChanges; var News: TLspNews; const Facts: IInterface);
begin
  News := [];
end;

procedure TLspSession.RefreshDocuments;
begin
  fDocuments.Refresh;
end;

function TLspSession.AnyOpen: String;
begin
  Result := fDocuments.AnyOpen;
end;

procedure TLspSession.WatchFiles;
begin
  try
    if not Assigned(fWatch) and not LspWatchOff and (WorkspaceRoot <> '') and Assigned(WatchedFiles()) then
      fWatch := TLspFileWatch.Create(WorkspaceRoot, WatchedFiles(), Survey());
  except
    // No thread or no handle. The server works without it, and TakeFileChanges tries again.
    on E: Exception do fWatchAgain := GetTickCount64 + LspWatchRetry;
  end;
end;

function TLspSession.TakeFileChanges: Boolean;
var Changes: TLspFileChanges; C: TLspFileChange; News: TLspNews; Facts: IInterface; I, N: Integer; Stamp: Int64;
begin
  Result := False;
  if (fWatchAgain <> 0) and (GetTickCount64 >= fWatchAgain) then begin
    fWatchAgain := 0;
    WatchFiles;
    if Assigned(fWatch) then fMissed := [lnMany, lnSetup]; // nobody has looked until now
  end;
  if not Assigned(fWatch) then Exit;
  N := 0;
  if fWatch.Take(Changes, News, Facts) then begin
    for I := 0 to High(Changes) do begin
      C := Changes[I];
      // Of a file that is not open any more the server may have read something else meanwhile.
      if (C.Event <> feDeleted) and (fDocuments.VersionOf(C.Path) > 0) and fSaved.TryGetValue(Key(C.Path), Stamp) and
        (Stamp = LspFileStamp(C.Path)) then begin
        // The editor wrote it. The server knows the text, but not that a new file is there.
        if C.Event = feChanged then Continue;
      end else begin
        Result := True;
        NoteFileChange(C.Path);
        fSaved.Remove(Key(C.Path)); // what the editor wrote may come back with its old time
      end;
      Changes[N] := C;
      Inc(N);
    end;
    SetLength(Changes, N);
    if lnMany in News then fSaved.Clear;
    if News <> [] then NoteFileChange('');
    Result := Result or (News <> []);
  end;
  // A server that starts reads the files as they are.
  if (fState <> csReady) or not Assigned(fClient) then Exit;
  fMissed := fMissed + News;
  if (fMissed = []) and (N = 0) then Exit;
  // Without a watch it could miss the next change right after it was told of this one.
  if fWatch.Opening or fClient.Congested then Include(fMissed, lnMany)
  else TellChanges(Changes, fMissed, Facts);
end;

function TLspSession.ReferencesNote(Count: Integer): String;
begin
  Result := '';
end;

function TLspSession.LimitNote(const FileName: String; Count, Here: Integer): String;
begin
  Result := '';
end;

// Edited or saved since this server started.
function TLspSession.Touched(const FileName: String): Boolean;
begin
  Result := fTouched.ContainsKey(Key(FileName));
end;

function TLspSession.ReferencesScope: String;
begin
  Result := '';
end;

function TLspSession.AnswerScope(const Method: String): String;
begin
  Result := '';
end;

procedure TLspSession.EnsureStarted(const FileName: String);
var Root: String;
begin
  if (fState in [csStarting, csReady]) or fTimer.Enabled then Exit;
  if (fState = csStopped) and (fRestarts >= 3) then Exit;
  fStartPath := FileName;
  fExe := FindServer;
  fLastError := '';
  Root := WorkspaceRoot;
  if Root = '' then Root := ExtractFileDir(FileName);
  fWorkspace := TLspWorkspace.Create(Root);
  fWorkspace.OnSetting := OnSetting;
  fWorkspace.Progress := WantsProgress;
  fLaunch := TLspLaunch.Create(fExe, Arguments);
  fState := csStarting;
  fDeadline := GetTickCount64 + 10000;
  fTimer.Interval := 20;
  fTimer.Enabled := True;
  Changed('');
end;

// Something waits for the server. The timer runs until it does not.
procedure TLspSession.Busy(Sender: TObject);
begin
  if (fState <> csReady) or fTimer.Enabled then Exit;
  fTimer.Interval := LspPollMs;
  fTimer.Enabled := True;
end;

procedure TLspSession.Watch;
begin
  // Can end the connection, which uses the timer for the restart.
  if not fClient.Poll and (fState = csReady) then fTimer.Enabled := False;
  if (fState <> csReady) or ((fStalled = Stalled) and (fWorking = fClient.Working)) then Exit;
  fStalled := Stalled;
  fWorking := fClient.Working;
  Changed('');
end;

procedure TLspSession.Tick(Sender: TObject);
begin
  if fState = csReady then begin
    Watch;
    Exit;
  end;
  if fState = csStopped then begin
    fTimer.Enabled := False;
    if fDocuments.HasDocuments then begin
      Inc(fRestarts);
      // The last scheduled attempt is still allowed to run.
      fState := csIdle;
      EnsureStarted(fStartPath);
    end;
    Exit;
  end;
  if GetTickCount64 >= fDeadline then begin
    Failed('initialization timed out');
    Exit;
  end;
  if Assigned(fClient) or not fLaunch.Finished then Exit;
  if fLaunch.Missing then begin
    Detach;
    fState := csNotFound;
    Changed('');
    Exit;
  end;
  fClient := fLaunch.Attach;
  if fClient = nil then begin
    Failed('cannot start ' + fExe + ' (' + fLaunch.Error + ')');
    Exit;
  end;
  fClient.OnNotification := HandleNotification;
  fClient.OnExit := HandleExit;
  fClient.OnBusy := Busy;
  fClient.OnRequest := fWorkspace.Request;
  fClient.Handshake := fClient.Request('initialize', fWorkspace.InitializeParams, InitializeReply);
end;

procedure TLspSession.InitializeReply(Value: TJSONValue; const Error: String);
begin
  if Error <> '' then Failed(Error)
  else if not ReadSync(Value, fSync) then Failed('invalid initialization capabilities')
  else begin
    fTimer.Enabled := False;
    fFeatures := ReadLspFeatures(Value);
    ServerVersion(Value.GetValue<String>('serverInfo.version', ''));
    Initialized;
  end;
end;

procedure TLspSession.Detach;
begin
  fLease := 0;
  fStalled := False;
  fWorking := False;
  if Assigned(fTimer) then fTimer.Enabled := False;
  if Assigned(fDocuments) then fDocuments.Disconnect;
  if Assigned(fDiags) then fDiags.Clear;
  if Assigned(fTouched) then fTouched.Clear;
  fFeatures := [];
  fClient := nil;
  fDropReason := loRetired;
  try
    if Assigned(fLaunch) then fLaunch.Retire;
  finally fDropReason := loDisconnected end;
  fLaunch := nil;
  FreeAndNil(fWorkspace);
end;

procedure TLspSession.Failed(const Reason: String; Retry: Boolean);
begin
  Detach;
  fLastError := Reason;
  fState := csStopped;
  if Retry and fDocuments.HasDocuments and (fRestarts < 3) then begin
    fTimer.Interval := 250 shl fRestarts;
    fTimer.Enabled := True;
    fLastError := Reason + ', restarting';
  end else if Retry and (fRestarts >= 3) then
    fLastError := Reason + ', retries exhausted. Reopen files or reconfigure the server.';
  Changed('');
end;
{$ELSE}
procedure TLspSession.EnsureStarted(const FileName: String);
var
  Err: String;
  Params: TJSONObject;
  Caps, TextDoc: TJSONObject;
begin
  if fState in [csStarting, csReady] then
    Exit;
  if (fState = csStopped) and (fRestarts >= 3) then
    Exit; // it keeps failing: do not loop
  if fState = csStopped then
    Inc(fRestarts);

  fExe := FindServer;
  if fExe = '' then begin
    fState := csNotFound;
    Changed('');
    Exit;
  end;

  if not Assigned(fClient) then begin
    fClient := TLspClient.Create;
    fClient.OnNotification := HandleNotification;
    fClient.OnExit := HandleExit;
  end;
  if not fClient.Start(fExe, Arguments, ExtractFilePath(fExe), Err) then begin
    fState := csStopped;
    Changed('');
    Exit;
  end;
  fState := csStarting;


  TextDoc := TJSONObject.Create;
  TextDoc.AddPair('synchronization', TJSONObject.Create.AddPair('didSave', TJSONBool.Create(True)));
  TextDoc.AddPair('publishDiagnostics', TJSONObject.Create.AddPair('versionSupport', TJSONBool.Create(True)));
  // Plain text only: the IDE inserts the name and adds "()" itself
  TextDoc.AddPair('completion', TJSONObject.Create.AddPair('completionItem',
    TJSONObject.Create.AddPair('snippetSupport', TJSONBool.Create(False))));
  TextDoc.AddPair('signatureHelp', TJSONObject.Create);
  TextDoc.AddPair('references', TJSONObject.Create);
  TextDoc.AddPair('rename', TJSONObject.Create);
  Caps := TJSONObject.Create;
  Caps.AddPair('textDocument', TextDoc);
  Params := TJSONObject.Create;
  Params.AddPair('processId', TJSONNumber.Create(GetCurrentProcessId));
  Params.AddPair('clientInfo', TJSONObject.Create.AddPair('name', 'Lapis++'));
  Params.AddPair('rootUri', TJSONNull.Create);
  Params.AddPair('capabilities', Caps);


  fClient.Request('initialize', Params,
    procedure(Result: TJSONValue; const Error: String)

    begin
      if (Error <> '') then begin
        fState := csStopped;
        Changed('');
      end else begin
          Initialized;
      end;
    end);
  Changed('');
end;
{$ENDIF}

procedure TLspSession.Initialized;
begin
  fClient.Notify('initialized', TJSONObject.Create);
  fState := csReady;
  {$IFDEF FPC}
  fReadySince := RecoveryClock;
  Inc(LeaseCount);
  fLease := LeaseCount;
  // What changes from here on is reported, if somebody watches already.
  fMissed := [];
  if Assigned(fWatch) and fWatch.Opening then fMissed := [lnMany, lnSetup];
  Busy(nil); // the client has been watching since the first request
  {$ENDIF}
  fDocuments.Connect(fClient{$IFDEF FPC}, fSync{$ENDIF});
  Changed('');
end;

function TLspSession.Snapshot(const FileName: String; out Text: String): Boolean;
{$IFNDEF FPC}var E: TEditor;{$ENDIF}
begin
  {$IFDEF FPC}
  Result := Assigned(ReadBuffer) and ReadBuffer(FileName, Text);
  {$ELSE}
  E := MainForm.EditorList.FileIsOpen(FileName);
  Result := Assigned(E);
  if Result then Text := E.Text.Lines.Text;
  {$ENDIF}
end;

procedure TLspSession.PrepareOpen(const FileName: String);
begin
  // Optional language-specific settings sent before didOpen.
end;

procedure TLspSession.DocumentOpened(const FileName: String);
var Lang: String;
begin
  Lang := LanguageId(FileName);
  if Lang = '' then Exit;
  fDocuments.Open(FileName, Lang);
  EnsureStarted(FileName);
end;

procedure TLspSession.DocumentChanged(const FileName: String);
var K: String;
begin
  fDocuments.Edit(FileName);
  // Whatever the graph asked for describes the text before this edit.
  {$IFDEF FPC}if fLease <> 0 then fClient.PreemptSide;{$ENDIF}
  K := Key(FileName);
  {$IFDEF FPC}fTouched.AddOrSetValue(K, True);{$ENDIF}
  if fDiags.ContainsKey(K) then begin
    fDiags.Remove(K);
    Changed(FileName);
  end;
end;

procedure TLspSession.DocumentSaved(const FileName: String);
begin
  {$IFDEF FPC}
  fTouched.AddOrSetValue(Key(FileName), True);
  if Assigned(fWatch) then fSaved.AddOrSetValue(Key(FileName), LspFileStamp(FileName));
  {$ENDIF}
  if not fDocuments.Save(FileName) then DocumentOpened(FileName);
end;

procedure TLspSession.DocumentClosed(const FileName: String);
begin
  fDocuments.Close(FileName);
  {$IFDEF FPC}
  if (fState = csStopped) and not fDocuments.HasDocuments then Shutdown;
  {$ENDIF}
  fDiags.Remove(Key(FileName));
end;

procedure TLspSession.SettingsChanged;
begin
  if fState <> csReady then Exit;
  fDiags.Clear;
  fDocuments.Reopen;
  Changed('');
end;

procedure TLspSession.HandleNotification(const Method: String; Params: TJSONValue);
var
  Uri, K, FileName: String;
  Arr: TJSONArray;
  Item: TJSONValue;
  D: TLspDiagnostic;
  List: TList<TLspDiagnostic>;
  L, C, I: integer;
begin
  {$IFDEF FPC}
  if (Method = '$/progress') and (Params is TJSONObject) then begin
    if TJSONObject(Params).Find('value') is TJSONObject then
      Progress(Params.GetValue<String>('token', ''), TJSONObject(Params).Find('value'));
    Exit;
  end;
  {$ENDIF}
  if Method <> 'textDocument/publishDiagnostics' then
    Exit;
  if not (Params is TJSONObject) or not (Params.TryGetValue<String>('uri', Uri)) then
    Exit;
  FileName := UriToPath(Uri);
  K := Key(FileName);
  if not fDocuments.AcceptDiagnostics(FileName, TJSONObject(Params).GetValue('version')) then Exit;
  List := TList<TLspDiagnostic>.Create;
  try
    if (Params.TryGetValue<TJSONArray>('diagnostics', Arr)) then
      for I := 0 to Arr.Count - 1 do begin
        Item := Arr.Items[I];
        D := Default(TLspDiagnostic);
        if (Item.TryGetValue<integer>('range.start.line', L)) and (Item.TryGetValue<integer>('range.start.character', C)) then begin
          D.StartLine := L + 1;
          D.StartChar := C + 1;
        end;
        if (Item.TryGetValue<integer>('range.end.line', L)) and (Item.TryGetValue<integer>('range.end.character', C)) then begin
          D.EndLine := L + 1;
          D.EndChar := C + 1;
        end;
        if not (Item.TryGetValue<integer>('severity', D.Severity)) then
          D.Severity := 1;
        Item.TryGetValue<String>('message', D.Message);
        List.Add(D);
      end;
    fDiags.AddOrSetValue(K, List.ToArray);
  finally
    List.Free;
  end;
  Changed(FileName);
end;

{$IFDEF FPC}
function TLspSession.RecoveryClock: QWord;
begin
  Result := GetTickCount64;
end;
{$ENDIF}

{$IFDEF FPC}
function TLspSession.OtherArguments: Boolean;
begin
  Result := False;
end;

function TLspSession.Relaunched: Boolean;
begin
  Result := (fState = csStarting) and fDocuments.HasDocuments and OtherArguments;
  if not Result then Exit;
  Detach;
  fState := csIdle;
  EnsureStarted(fStartPath);
end;
{$ENDIF}

procedure TLspSession.HandleExit(Sender: TObject);
{$IFDEF FPC}var Reason: String;{$ENDIF}
begin
  {$IFDEF FPC}
  if Relaunched then Exit;
  // Evaluate uptime at EOF. A handshake alone never refills the budget, and
  // neither does the time in which the server took no input. A server that was
  // ended for that is never healthy: it may just not have been used before, and
  // would be restarted for ever.
  if (fState = csReady) and not fClient.Starved and
     (RecoveryClock - fReadySince >= 60000 + fClient.LostTime) then fRestarts := 0;
  Reason := fClient.ExitReason;
  if Reason = '' then Reason := 'server exited';
  Failed(Reason, True);
  {$ELSE}
  fState := csStopped;
  fDocuments.Disconnect;
  fDiags.Clear;
  Changed('');
  {$ENDIF}
end;

procedure TLspSession.Changed(const FileName: String);
{$IFDEF FPC}
begin
{$ELSE}
var
  E: TEditor;
  I: integer;
begin
  // Repaint the affected editors
  for I := 0 to MainForm.EditorList.PageCount - 1 do begin
    E := MainForm.EditorList.Editors[I];
    if Assigned(E) and ((FileName = '') or SameText(Key(E.FileName), Key(FileName))) then
      E.Text.Invalidate;
  end;
  {$ENDIF}
  if Assigned(fOnChange) then
    fOnChange(Self);
end;

procedure TLspSession.Shutdown;
begin
  {$IFDEF FPC}
  Detach;
  fRestarts := 0;
  {$ELSE}
  if Assigned(fDocuments) then fDocuments.Disconnect;
  if Assigned(fDiags) then fDiags.Clear;
  if Assigned(fClient) then begin
    fClient.OnExit := nil;
    fClient.OnNotification := nil;
    fClient.Stop(2000);
    FreeAndNil(fClient);
  end;
  {$ENDIF}
  fState := csIdle;
end;

function TLspSession.Diagnostics(const FileName: String): TLspDiagnostics;
begin
  if not fDiags.TryGetValue(Key(FileName), Result) then
    Result := nil;
end;

procedure ReadDefinitionReply(Res: TJSONValue; const Error: String; const OnResult: TLspLocationProc);
var
  Loc, Start: TJSONValue;
  Uri: String;
begin
  // Location, Location[] or LocationLink[] (or null)
  Loc := nil;
  if (Error = '') and Assigned(Res) then begin
    if Res is TJSONArray then begin
      if TJSONArray(Res).Count > 0 then
        Loc := TJSONArray(Res).Items[0];
    end else if Res is TJSONObject then
      Loc := Res;
  end;
  Start := nil;
  Uri := '';
  if Assigned(Loc) then begin
    if not (Loc.TryGetValue<String>('targetUri', Uri)) then
      Loc.TryGetValue<String>('uri', Uri);
    if not (Loc.TryGetValue<TJSONValue>('targetSelectionRange.start', Start)) then
      Loc.TryGetValue<TJSONValue>('range.start', Start);
  end;
  if (Uri <> '') and Assigned(Start) then
    OnResult(UriToPath(Uri), (Start.GetValue<integer>('line', 0)) + 1, (Start.GetValue<integer>('character', 0)) + 1)
  else
    OnResult('', 0, 0);
end;

{$IFDEF FPC}
procedure TLspReply.HoverResult(Res: TJSONValue; const Error: String);
var Value: TJSONData; Text: String;
  procedure Append(V: TJSONData);
  var I: Integer; S: String;
  begin
    if V is TJSONArray then begin
      for I := 0 to V.Count-1 do Append(V.Items[I]);
      Exit;
    end;
    if V is TJSONObject then S := V.GetValue<String>('value','')
    else if V is TJSONString then S := V.AsString else Exit;
    if Text <> '' then Text := Text + LineEnding;
    Text := Text + S;
  end;
begin
  if not Current(Error) then Exit;
  Text := Error;
  if Res is TJSONObject then begin
    Value := Res.FindPath('contents');
    Append(Value);
  end;
  HoverText(Trim(Text));
end;

function TLspSession.Hover(const FileName: String; Line, Char: Integer; OnResult: TLspHoverProc;
  RequestId: PLspId): Boolean;
var Reply: TLspReply; Params: TJSONObject; Id: Integer;
begin
  if Assigned(RequestId) then RequestId^ := 0;
  if not (lfHover in fFeatures) then Exit(False);
  Params := PositionParams(FileName, Line, Char);
  if Params = nil then Exit(False);
  Reply := TLspReply.Create(Self, FileName);
  Reply.HoverText := OnResult;
  Id := fClient.Request('textDocument/hover', Params, Reply.HoverResult, Reply);
  Result := Id <> 0;
  if Result then Reply.Id := Id;
  if Assigned(RequestId) then RequestId^ := Id;
end;

procedure TLspReply.DefinitionResult(Res: TJSONValue; const Error: String);
var Locs: TLspLocations; Loc: TLspLocation; V: TJSONValue; I, N, Kept: Integer; Uri: String; Found: Boolean;
    Seen: TDictionary<String, Boolean>;
begin
  if not Current(Error) then Exit;
  if not Assigned(Locations) then begin ReadDefinitionReply(Res, Error, Location); Exit end;
  // Every target of Location, Location[] or LocationLink[], duplicates removed, in server order.
  Locs := nil;
  N := 0;
  if (Error = '') and (Res is TJSONArray) then N := Res.Count
  else if (Error = '') and (Res is TJSONObject) then N := 1;
  SetLength(Locs, N);
  Kept := 0;
  Seen := TDictionary<String, Boolean>.Create;
  for I := 0 to N - 1 do begin
      if Res is TJSONArray then V := Res.Items[I] else V := Res;
      Loc := Default(TLspLocation);
      if not (V.TryGetValue<String>('targetUri', Uri)) and not (V.TryGetValue<String>('uri', Uri)) then Continue;
      Found := (V.TryGetValue<Integer>('targetSelectionRange.start.line', Loc.Line)) and
        (V.TryGetValue<Integer>('targetSelectionRange.start.character', Loc.Char));
      if not Found then
        Found := (V.TryGetValue<Integer>('range.start.line', Loc.Line)) and
          (V.TryGetValue<Integer>('range.start.character', Loc.Char));
      if not Found then Continue;
      Inc(Loc.Line);
      Inc(Loc.Char);
      Loc.FileName := UriToPath(Uri);
      Uri := Format('%d:%d:%s', [Loc.Line, Loc.Char, AnsiLowerCase(Loc.FileName)]);
      if Seen.ContainsKey(Uri) then Continue;
      Seen.Add(Uri, True);
      Locs[Kept] := Loc;
      Inc(Kept);
  end;
  Seen.Free;
  SetLength(Locs, Kept);
  Locations(Locs, Error);
end;

procedure TLspReply.ActionsResult(Res: TJSONValue; const Error: String);
var List: TLspCodeActions; A: TLspCodeAction; I, Refused: Integer; V, Edit, Cmd: TJSONValue; S, Problem, Why: String;
begin
  if not Current(Error) then Exit;
  List := nil;
  Refused := 0;
  Problem := '';
  if (Error = '') and (Res is TJSONArray) then
    for I := 0 to Res.Count - 1 do begin
      V := Res.Items[I];
      // A bare Command ({"command": "name"}), or an action that also needs a command: never run.
      if (V.TryGetValue<String>('command', S)) or (V.TryGetValue<TJSONValue>('command', Cmd)) then begin
        Inc(Refused);
        Continue;
      end;
      if (V.TryGetValue<TJSONValue>('disabled', Cmd)) then Continue;
      if not (V.TryGetValue<TJSONValue>('edit', Edit)) then begin
        Inc(Refused); // needs codeAction/resolve, which Lapis++ does not ask for
        Continue;
      end;
      A := Default(TLspCodeAction);
      A.Title := (V.GetValue<String>('title', ''));
      A.Kind := (V.GetValue<String>('kind', ''));
      Why := ParseWorkspaceEdit(Edit, A.Edit);
      if (Why = '') and (Length(A.Edit) = 0) then Why := 'The server proposed no changes.';
      if Why <> '' then begin
        // An edit Lapis++ cannot use: say why when nothing else is offered.
        if Problem = '' then Problem := Format('%s: %s', [V.GetValue<String>('title', 'Code action'), Why]);
        Continue;
      end;
      List := List + [A];
    end;
  if (Error = '') and (Length(List) = 0) and (Problem <> '') then Actions(List, Refused, Problem)
  else Actions(List, Refused, Error);
end;

function TLspSession.CodeActions(const FileName: String; Line, Char: Integer; const OnResult: TLspCodeActionsProc;
  RequestId: PLspId): Boolean;
var Reply: TLspReply; Id: Integer; Params, Pos, Range, Context, Diag: TJSONObject; Diags: TJSONArray;
  D: TLspDiagnostic;
  function Point(L, C: Integer): TJSONObject;
  begin
    Result := TJSONObject.Create;
    Result.AddPair('line', TJSONNumber.Create(L));
    Result.AddPair('character', TJSONNumber.Create(C));
  end;
begin
  if Assigned(RequestId) then RequestId^ := 0;
  if not (lfCodeAction in fFeatures) then Exit(False);
  if (fState = csReady) and not fDocuments.FlushAll then Exit(False); // edits may target any open buffer
  Pos := PositionParams(FileName, Line, Char);
  if not Assigned(Pos) then Exit(False);
  Params := TJSONObject.Create;
  Params.AddPair('textDocument', TJSONObject.Create.AddPair('uri', PathToUri(FileName)));
  Pos.Free;
  Range := TJSONObject.Create;
  Range.AddPair('start', Point(Line - 1, Char - 1));
  Range.AddPair('end', Point(Line - 1, Char - 1));
  Params.AddPair('range', Range);
  // The published diagnostics on this line, as the server sent them (diagnostics keep the
  // server's positions plus one): servers match their quick fixes by range and message.
  Diags := TJSONArray.Create;
  for D in Diagnostics(FileName) do
    if (D.StartLine <= Line) and (D.EndLine >= Line) then begin
      Diag := TJSONObject.Create;
      Range := TJSONObject.Create;
      Range.AddPair('start', Point(D.StartLine - 1, D.StartChar - 1));
      Range.AddPair('end', Point(D.EndLine - 1, D.EndChar - 1));
      Diag.AddPair('range', Range);
      Diag.AddPair('severity', TJSONNumber.Create(D.Severity));
      Diag.AddPair('message', D.Message);
      Diags.Add(Diag);
    end;
  Context := TJSONObject.Create;
  Context.AddPair('diagnostics', Diags);
  Params.AddPair('context', Context);
  Reply := TLspReply.Create(Self, FileName);
  Reply.Actions := OnResult;
  Id := fClient.Request('textDocument/codeAction', Params, Reply.ActionsResult, Reply);
  if Assigned(RequestId) then RequestId^ := Id;
  if Id = 0 then Exit(False);
  Reply.Id := Id;
  Result := True;
end;

procedure TLspReply.SymbolsResult(Res: TJSONValue; const Error: String);
var List: TLspSymbols;
  procedure Walk(Arr: TJSONData; const Container: String; Depth: Integer);
  var I: Integer; V, Kids: TJSONValue; S: TLspSymbol; Uri: String; Found: Boolean;
  begin
    if not (Arr is TJSONArray) then Exit;
    for I := 0 to Arr.Count - 1 do begin
      V := Arr.Items[I];
      S := Default(TLspSymbol);
      if not (V.TryGetValue<String>('name', S.Name)) then Continue;
      S.Detail := (V.GetValue<String>('detail', ''));
      S.Kind := (V.GetValue<Integer>('kind', 0));
      S.Depth := Depth;
      S.Container := (V.GetValue<String>('containerName', Container));
      // DocumentSymbol: selectionRange in this document; SymbolInformation: location.
      Found := (V.TryGetValue<Integer>('selectionRange.start.line', S.Line)) and
        (V.TryGetValue<Integer>('selectionRange.start.character', S.Char));
      if Found then S.FileName := FPath
      else if (V.TryGetValue<String>('location.uri', Uri)) then begin
        S.FileName := UriToPath(Uri);
        // A WorkspaceSymbol may omit the range: its file start.
        if not ((V.TryGetValue<Integer>('location.range.start.line', S.Line)) and
                (V.TryGetValue<Integer>('location.range.start.character', S.Char))) then begin
          S.Line := 0; S.Char := 0;
        end;
        Found := True;
      end;
      if not Found then Continue;
      Inc(S.Line);
      Inc(S.Char);
      List := List + [S];
      if (V.TryGetValue<TJSONValue>('children', Kids)) then
        if Container = '' then Walk(Kids, S.Name, Depth + 1) else Walk(Kids, Container + '::' + S.Name, Depth + 1);
    end;
  end;
begin
  if not Current(Error) then Exit;
  List := nil;
  if Error = '' then Walk(Res, '', 0);
  Symbols(List, Error);
end;

function TLspSession.DocumentSymbols(const FileName: String; const OnResult: TLspSymbolsProc;
  RequestId: PLspId): Boolean;
var Reply: TLspReply; Id: Integer; Params: TJSONObject;
begin
  if Assigned(RequestId) then RequestId^ := 0;
  if not (lfDocumentSymbol in fFeatures) or (fState <> csReady) or not fDocuments.BeforeRequest(FileName) then Exit(False);
  Params := TJSONObject.Create;
  Params.AddPair('textDocument', TJSONObject.Create.AddPair('uri', PathToUri(FileName)));
  Reply := TLspReply.Create(Self, FileName);
  Reply.Symbols := OnResult;
  Id := fClient.Request('textDocument/documentSymbol', Params, Reply.SymbolsResult, Reply);
  if Assigned(RequestId) then RequestId^ := Id;
  if Id = 0 then Exit(False);
  Reply.Id := Id;
  Result := True;
end;

function TLspSession.WorkspaceSymbols(const FileName, Query: String; const OnResult: TLspSymbolsProc;
  RequestId: PLspId): Boolean;
var Reply: TLspReply; Id: Integer; Params: TJSONObject;
begin
  if Assigned(RequestId) then RequestId^ := 0;
  if not (lfWorkspaceSymbol in fFeatures) or (fState <> csReady) or not fDocuments.BeforeRequest(FileName) then Exit(False);
  if not fDocuments.FlushAll then Exit(False);
  Params := TJSONObject.Create;
  Params.AddPair('query', Query);
  Reply := TLspReply.Create(Self, FileName);
  Reply.Symbols := OnResult;
  Id := fClient.Request('workspace/symbol', Params, Reply.SymbolsResult, Reply);
  if Assigned(RequestId) then RequestId^ := Id;
  if Id = 0 then Exit(False);
  Reply.Id := Id;
  Result := True;
end;

function TLspSession.FindDefinitions(const FileName: String; Line, Char: Integer; Declaration: Boolean;
  const OnResult: TLspLocationsProc; RequestId: PLspId): Boolean;
var Reply: TLspReply; Id: Integer; Params: TJSONObject; Method: String;
begin
  if Assigned(RequestId) then RequestId^ := 0;
  if (Declaration and not (lfDeclaration in fFeatures)) or
     (not Declaration and not (lfDefinition in fFeatures)) then Exit(False);
  Params := PositionParams(FileName, Line, Char);
  if not Assigned(Params) then Exit(False);
  if Declaration then Method := 'textDocument/declaration' else Method := 'textDocument/definition';
  Reply := TLspReply.Create(Self, FileName);
  Reply.Locations := OnResult;
  Id := fClient.Request(Method, Params, Reply.DefinitionResult, Reply);
  if Assigned(RequestId) then RequestId^ := Id;
  if Id = 0 then Exit(False);
  Reply.Id := Id;
  Result := True;
end;
{$ENDIF}

function TLspSession.FindDefinition(const FileName: String; Line, Char: integer; Declaration: boolean;
  const OnResult: TLspLocationProc
      {$IFDEF FPC}; RequestId: PLspId = nil{$ENDIF}): boolean;
var
  {$IFDEF FPC}Reply: TLspReply; Id: Integer;{$ENDIF}
  Method: String;
  Params: TJSONObject;
begin
  {$IFDEF FPC}
  if Assigned(RequestId) then RequestId^ := 0;
  if (Declaration and not (lfDeclaration in fFeatures)) or
     (not Declaration and not (lfDefinition in fFeatures)) then Exit(False);
  {$ENDIF}
  Params := PositionParams(FileName, Line, Char);
  if not Assigned(Params) then Exit(False);
  if Declaration then
    Method := 'textDocument/declaration'
  else
    Method := 'textDocument/definition';

  {$IFDEF FPC}
  Reply := TLspReply.Create(Self, FileName);
  Reply.Location := OnResult;
  Id := fClient.Request(Method, Params, Reply.DefinitionResult, Reply);
  if Assigned(RequestId) then RequestId^ := Id;
  if Id = 0 then Exit(False); // offline, receiver already disposed
  Reply.Id := Id;
  {$ELSE}
  fClient.Request(Method, Params,
    procedure(Res: TJSONValue; const Error: String)
    begin
      ReadDefinitionReply(Res, Error, OnResult);
    end);
  {$ENDIF}
  Result := True;
end;

{$IFDEF FPC}
function CompareItems(constref A, B: TLspCompletionItem): Integer;
begin
  Result := CompareStr(A.SortText, B.SortText);
end;
{$ENDIF}

procedure ReadCompletionReply(Res: TJSONValue; const Error: String; const OnResult: TLspCompletionProc);
var
  Arr: TJSONArray;
  V: TJSONValue;
  Items: TLspCompletionItems;
  Item: TLspCompletionItem;
  L: String;
  I{$IFDEF FPC}, N{$ENDIF}: integer;
  Incomplete: boolean;
begin
  {$IFDEF FPC}N := 0;{$ENDIF}
  Items := nil;
  Arr := nil;
  Incomplete := False;
  if (Error = '') and Assigned(Res) then begin
    if Res is TJSONArray then
      Arr := TJSONArray(Res)
    else if Res is TJSONObject then begin
      Res.TryGetValue<TJSONArray>('items', Arr); // CompletionList
      Res.TryGetValue<boolean>('isIncomplete', Incomplete);
    end;
  end;
  {$IFDEF FPC}
  // As for references: growing one by one copies the whole list each time.
  if Assigned(Arr) then SetLength(Items, Arr.Count);
  {$ENDIF}
  if Assigned(Arr) then
    for I := 0 to Arr.Count - 1 do begin
      V := Arr.Items[I];
      Item := Default(TLspCompletionItem);
      L := Trim((V.GetValue<String>('label', '')));
      {$IFDEF FPC}
      if StartsStr(#$E2#$80#$A2, L) then L := Trim(Copy(L, 4, MaxInt));
      {$ELSE}
      if StartsStr(#$2022, L) then // the server marks items that would need an #include with a bullet
        L := Trim(Copy(L, 2, MaxInt));
      {$ENDIF}
      if not (V.TryGetValue<String>('filterText', Item.Name)) then
        if not (V.TryGetValue<String>('insertText', Item.Name)) then
          Item.Name := L;
      Item.Name := Trim(Item.Name);
      if Item.Name = '' then
        Continue;
      if StartsStr(Item.Name, L) then
        Item.Signature := Copy(L, Length(Item.Name) + 1, MaxInt);
      Item.Detail := (V.GetValue<String>('detail', ''));
      Item.Kind := (V.GetValue<integer>('kind', 1));
      Item.SortText := (V.GetValue<String>('sortText', ''));
      {$IFDEF FPC}
      Items[N] := Item;
      Inc(N);
      {$ELSE}
      Items := Items + [Item];
      {$ENDIF}
    end;
  {$IFDEF FPC}SetLength(Items, N);{$ENDIF}
  {$IFDEF FPC}
  TArrayHelper<TLspCompletionItem>.Sort(Items, TComparer<TLspCompletionItem>.Construct(CompareItems));
  {$ELSE}
  TArray.Sort<TLspCompletionItem>(Items, TComparer<TLspCompletionItem>.Construct(
    function(const A, B: TLspCompletionItem): integer
    begin
      Result := CompareStr(A.SortText, B.SortText);
    end));
  {$ENDIF}
  OnResult(Items, Incomplete);
end;

{$IFDEF FPC}
procedure TLspReply.CompletionResult(Res: TJSONValue; const Error: String);
begin
  if Current(Error) then ReadCompletionReply(Res, Error, Completion);
end;
{$ENDIF}

function TLspSession.Complete(const FileName: String; Line, Char: integer; const OnResult: TLspCompletionProc
      {$IFDEF FPC}; RequestId: PLspId = nil{$ENDIF}): boolean;
var
  {$IFDEF FPC}Reply: TLspReply; Id: Integer;{$ENDIF}
  Params: TJSONObject;
begin
  {$IFDEF FPC}
  if Assigned(RequestId) then RequestId^ := 0;
  if not (lfCompletion in fFeatures) then Exit(False);
  {$ENDIF}
  Params := PositionParams(FileName, Line, Char);
  if not Assigned(Params) then Exit(False);

  {$IFDEF FPC}
  Reply := TLspReply.Create(Self, FileName);
  Reply.Completion := OnResult;
  Id := fClient.Request('textDocument/completion', Params, Reply.CompletionResult, Reply);
  if Assigned(RequestId) then RequestId^ := Id;
  if Id = 0 then Exit(False); // offline, receiver already disposed
  Reply.Id := Id;
  {$ELSE}
  fClient.Request('textDocument/completion', Params,
    procedure(Res: TJSONValue; const Error: String)
    begin
      ReadCompletionReply(Res, Error, OnResult);
    end);
  {$ENDIF}
  Result := True;
end;

function TLspSession.PositionParams(const FileName: String; Line, Char: integer): TJSONObject;
var
  P: TJSONObject;
begin
  Result := nil;
  if (fState <> csReady) or not fDocuments.BeforeRequest(FileName) then Exit;
  P := TJSONObject.Create;
  P.AddPair('line', TJSONNumber.Create(Line - 1));
  P.AddPair('character', TJSONNumber.Create(Char - 1)); // caller supplies negotiated units
  Result := TJSONObject.Create;
  Result.AddPair('textDocument', TJSONObject.Create.AddPair('uri', PathToUri(FileName)));
  Result.AddPair('position', P);
end;

// LSP range (0-based) -> 1-based coordinates; False if V has none
function ReadRange(V: TJSONValue; out StartLine, StartChar, EndLine, EndChar: integer): boolean;
begin
  Result := Assigned(V) and (V.TryGetValue<integer>('range.start.line', StartLine)) and
    (V.TryGetValue<integer>('range.start.character', StartChar)) and
    (V.TryGetValue<integer>('range.end.line', EndLine)) and (V.TryGetValue<integer>('range.end.character', EndChar));
  if Result then begin
    Inc(StartLine);
    Inc(StartChar);
    Inc(EndLine);
    Inc(EndChar);
  end;
end;

procedure ReadSignatureReply(Res: TJSONValue; const Error: String; const OnResult: TLspSignaturesProc);
var
  Arr: TJSONArray;
  V: TJSONValue;
  Labels: TArray<String>;
  I, Active: Integer;
  L: String;
begin
  Labels := nil;
  if (Error = '') and Assigned(Res) and (Res.TryGetValue<TJSONArray>('signatures', Arr)) then begin
    // The server's best match (activeSignature) first, then the other overloads in order.
    Active := Res.GetValue<Integer>('activeSignature', 0);
    if (Active < 0) or (Active >= Arr.Count) then Active := 0;
    for I := 0 to Arr.Count - 1 do begin
      V := Arr.Items[(Active + I) mod Arr.Count];
      L := Trim((V.GetValue<String>('label', '')));
      if L <> '' then
        Labels := Labels + [L];
    end;
  end;
  OnResult(Labels);
end;

{$IFDEF FPC}
procedure TLspReply.SignatureResult(Res: TJSONValue; const Error: String);
begin
  if Current(Error) then ReadSignatureReply(Res, Error, Signatures);
end;
{$ENDIF}

function TLspSession.SignatureHelp(const FileName: String; Line, Char: integer; const OnResult: TLspSignaturesProc
      {$IFDEF FPC}; RequestId: PLspId = nil{$ENDIF}): boolean;
var
  {$IFDEF FPC}Reply: TLspReply; Id: Integer;{$ENDIF}
  Params: TJSONObject;
begin
  {$IFDEF FPC}
  if Assigned(RequestId) then RequestId^ := 0;
  if not (lfSignatureHelp in fFeatures) then Exit(False);
  {$ENDIF}
  Params := PositionParams(FileName, Line, Char);
  Result := Assigned(Params);
  if not Result then
    Exit;
  {$IFDEF FPC}
  Reply := TLspReply.Create(Self, FileName);
  Reply.Signatures := OnResult;
  Id := fClient.Request('textDocument/signatureHelp', Params, Reply.SignatureResult, Reply);
  if Assigned(RequestId) then RequestId^ := Id;
  if Id = 0 then Exit(False); // offline, receiver already disposed
  Reply.Id := Id;
  {$ELSE}
  fClient.Request('textDocument/signatureHelp', Params,
    procedure(Res: TJSONValue; const Error: String)
    begin
      ReadSignatureReply(Res, Error, OnResult);
    end);
  {$ENDIF}
end;

procedure ReadReferencesReply(Res: TJSONValue; const Error: String; const OnResult: TLspLocationsProc);
var
  V: TJSONValue;
  I: Integer;
  Locs: TLspLocations;
  Loc: TLspLocation;
  Uri: String;
  {$IFDEF FPC}N: Integer;{$ENDIF}
begin
  Locs := nil;
  {$IFDEF FPC}
  // Growing one by one copies the whole list for every use.
  N := 0;
  if (Error = '') and (Res is TJSONArray) then SetLength(Locs, Res.Count);
  {$ENDIF}
  if (Error = '') and (Res is TJSONArray) then
    for I := 0 to TJSONArray(Res).Count - 1 do begin
      V := TJSONArray(Res).Items[I];
      Loc := Default(TLspLocation);
      if (V.TryGetValue<String>('uri', Uri)) and ReadRange(V, Loc.Line, Loc.Char, Loc.EndLine, Loc.EndChar) then begin
        Loc.FileName := UriToPath(Uri);
        {$IFDEF FPC}
        Locs[N] := Loc;
        Inc(N);
        {$ELSE}
        Locs := Locs + [Loc];
        {$ENDIF}
      end;
    end;
  {$IFDEF FPC}SetLength(Locs, N);{$ENDIF}
  // In file order, then by position
  {$IFDEF FPC}
  SortLocations(Locs);
  {$ELSE}
  TArray.Sort<TLspLocation>(Locs, TComparer<TLspLocation>.Construct(
    function(const A, B: TLspLocation): integer
    begin
      Result := CompareText(A.FileName, B.FileName);
      if Result = 0 then
        Result := A.Line - B.Line;
      if Result = 0 then
        Result := A.Char - B.Char;
    end));
  {$ENDIF}
  OnResult(Locs, Error);
end;

{$IFDEF FPC}
procedure TLspReply.ReferencesResult(Res: TJSONValue; const Error: String);
var I, Here: Integer; Uri, Last: String; Same: Boolean; List: TLspLocationList;
begin
  Here := 0;
  if Res is TLspLocationList then begin
    List := TLspLocationList(Res);
    Last := FDocuments.Key(FPath);
    for I := 0 to High(List.Files) do if FDocuments.Key(List.Files[I]) = Last then Inc(Here, List.Counts[I]);
    FSession.fReferencesHere := Here;
    if Current(Error) then Locations(List.Items, Error);
    Exit;
  end;
  Last := '';
  Same := False;
  if (Error = '') and (Res is TJSONArray) then
    for I := 0 to Res.Count - 1 do begin
      if not (Res.Items[I].TryGetValue<String>('uri', Uri)) then Continue;
      if Uri <> Last then Same := FDocuments.Key(UriToPath(Uri)) = FDocuments.Key(FPath);
      Last := Uri;
      if Same then Inc(Here);
    end;
  FSession.fReferencesHere := Here; // Current lets go of the session
  if Current(Error) then ReadReferencesReply(Res, Error, Locations);
end;
{$ENDIF}

function TLspSession.References(const FileName: String; Line, Char: integer; const OnResult: TLspLocationsProc
      {$IFDEF FPC}; RequestId: PLspId = nil{$ENDIF}): boolean;
var
  {$IFDEF FPC}Reply: TLspReply; Id: Integer;{$ENDIF}
  Params: TJSONObject;
begin
  {$IFDEF FPC}
  if Assigned(RequestId) then RequestId^ := 0;
  if not (lfReferences in fFeatures) then Exit(False);
  {$ENDIF}
  Params := PositionParams(FileName, Line, Char);
  Result := Assigned(Params);
  if not Result then
    Exit;
  Params.AddPair('context', TJSONObject.Create.AddPair('includeDeclaration', TJSONBool.Create(True)));
  {$IFDEF FPC}
  Reply := TLspReply.Create(Self, FileName);
  Reply.Locations := OnResult;
  Id := fClient.Request('textDocument/references', Params, Reply.ReferencesResult, Reply,
    not CancelSafe('textDocument/references'), True);
  if Assigned(RequestId) then RequestId^ := Id;
  if Id = 0 then Exit(False); // offline, receiver already disposed
  Reply.Id := Id;
  {$ELSE}
  fClient.Request('textDocument/references', Params,
    procedure(Res: TJSONValue; const Error: String)
    begin
      ReadReferencesReply(Res, Error, OnResult);
    end);
  {$ENDIF}
end;

// Adds the TextEdits of one file of a WorkspaceEdit to Changes. False if an edit has no
// valid range or text: the whole WorkspaceEdit is then refused, never applied in part.
function AddFileEdits(var Changes: TLspWorkspaceEdit; const Uri: String; Edits: TJSONArray; Version: Integer): Boolean;
var
  I: Integer;
  F: TLspFileEdits;
  E: TLspTextEdit;
  V: TJSONValue;
begin
  Result := True;
  F := Default(TLspFileEdits);
  F.FileName := UriToPath(Uri);
  F.Version := Version;
  {$IFDEF FPC}SetLength(F.Edits, Edits.Count);{$ENDIF}
  for I := 0 to Edits.Count - 1 do begin
    V := Edits.Items[I];
    E := Default(TLspTextEdit);
    if not ReadRange(V, E.StartLine, E.StartChar, E.EndLine, E.EndChar) or
       not (V.TryGetValue<String>('newText', E.NewText)) then Exit(False);
    {$IFDEF FPC}F.Edits[I] := E;{$ELSE}F.Edits := F.Edits + [E];{$ENDIF}
  end;
  if Length(F.Edits) > 0 then
    Changes := Changes + [F];
end;

function ParseWorkspaceEdit(Res: TJSONValue; out Changes: TLspWorkspaceEdit): String;
var
  Obj: TJSONObject;
  I, Version: Integer;
  {$IFNDEF FPC}Pair: TJSONPair;{$ENDIF}
  Arr, Edits: TJSONArray;
  V: TJSONValue;
  Uri, Kind: String;
begin
  Changes := nil;
  Result := '';
  if not (Res is TJSONObject) then Exit;
  // WorkspaceEdit: "documentChanges" [{textDocument, edits} | file operation] takes
  // precedence over "changes" {uri: TextEdit[]}, as the specification says.
  if (Res.TryGetValue<TJSONArray>('documentChanges', Arr)) then begin
    for I := 0 to Arr.Count - 1 do begin
      V := Arr.Items[I];
      if (V.TryGetValue<String>('kind', Kind)) then
        Exit('The server proposed a file operation (' + Kind + '), which Lapis++ does not apply. No edits applied.');
      if not (V.TryGetValue<String>('textDocument.uri', Uri)) or not (V.TryGetValue<TJSONArray>('edits', Edits)) then
        Exit('The server sent a malformed document change. No edits applied.');
      if not (V.TryGetValue<Integer>('textDocument.version', Version)) then Version := -1;
      if not AddFileEdits(Changes, Uri, Edits, Version) then
        Exit('The server sent an edit without a valid range. No edits applied.');
    end;
  end else if (Res.TryGetValue<TJSONObject>('changes', Obj)) then begin
    {$IFDEF FPC}
    for I := 0 to Obj.Count - 1 do
      if not (Obj.Items[I] is TJSONArray) or not AddFileEdits(Changes, Obj.Names[I], TJSONArray(Obj.Items[I]), -1) then
        Exit('The server sent an edit without a valid range. No edits applied.');
    {$ELSE}
    for Pair in Obj do
      if not (Pair.JsonValue is TJSONArray) or not AddFileEdits(Changes, Pair.JsonString.Value, TJSONArray(Pair.JsonValue), -1) then
        Exit('The server sent an edit without a valid range. No edits applied.');
    {$ENDIF}
  end;
end;

procedure ReadRenameReply(Res: TJSONValue; const Error: String; const OnResult: TLspRenameProc);
var
  Changes: TLspWorkspaceEdit;
  Problem: String;
begin
  Changes := nil;
  Problem := Error;
  if Problem = '' then Problem := ParseWorkspaceEdit(Res, Changes);
  if Problem <> '' then Changes := nil;
  OnResult(Changes, Problem);
end;

{$IFDEF FPC}
procedure TLspReply.RenameResult(Res: TJSONValue; const Error: String);
begin
  if not Current(Error) then Exit;
  // The server can target other open files. Reject the entire edit when
  // the session changed, and release the caller's pending rename state.
  if FWorkspaceRevision <> FDocuments.Revision then
    Rename(nil, 'Workspace changed during rename. No edits applied.')
  else
    ReadRenameReply(Res, Error, Rename);
end;
{$ENDIF}

function TLspSession.Rename(const FileName: String; Line, Char: integer; const NewName: String;
  const OnResult: TLspRenameProc
      {$IFDEF FPC}; RequestId: PLspId = nil{$ENDIF}): boolean;
var
  {$IFDEF FPC}Reply: TLspReply; Id: Integer;{$ENDIF}
  Params: TJSONObject;
begin
  {$IFDEF FPC}
  if Assigned(RequestId) then RequestId^ := 0;
  if not (lfRename in fFeatures) then Exit(False);
  // Edits may target any open buffer: the server must have seen all of them.
  if (fState = csReady) and not fDocuments.FlushAll then Exit(False);
  {$ENDIF}
  Params := PositionParams(FileName, Line, Char);
  Result := Assigned(Params);
  if not Result then
    Exit;
  Params.AddPair('newName', NewName);
  {$IFDEF FPC}
  Reply := TLspReply.Create(Self, FileName);
  Reply.Rename := OnResult;
  Id := fClient.Request('textDocument/rename', Params, Reply.RenameResult, Reply);
  if Assigned(RequestId) then RequestId^ := Id;
  if Id = 0 then Exit(False); // offline, receiver already disposed
  Reply.Id := Id;
  {$ELSE}
  fClient.Request('textDocument/rename', Params,
    procedure(Res: TJSONValue; const Error: String)
    begin
      ReadRenameReply(Res, Error, OnResult);
    end);
  {$ENDIF}
end;

{$IFDEF FPC}
function TLspSession.DocumentVersion(const FileName: String): Integer;
begin
  Result := fDocuments.VersionOf(FileName);
end;
{$ENDIF}

function TLspSession.StatusText(const FileName: String): String;
var
  D: TLspDiagnostic;
  Errors, Warnings: integer;

  function Plural(N: integer; const Word: String): String;
  begin
    Result := IntToStr(N) + ' ' + Word;
    if N <> 1 then
      Result := Result + 's';
  end;

begin
  Result := '';
  if LanguageId(FileName) = '' then
    Exit;
  {$IFDEF FPC}
  if fState = csStopped then Exit(ServerName + ': ' + fLastError);
  if (fState = csNotFound) and (fExe <> '') then Exit(ServerName + ': not found ' + fExe);
  if Stalled and fClient.Working then Exit(ServerName + ': busy, input is waiting');
  if Stalled and fClient.Deserted then Exit(ServerName + ': not responding, an answer is due');
  if Stalled then Exit(ServerName + ': not responding, input is waiting');
  {$ENDIF}
  case fState of
    csNotFound: Exit(ServerName + ': not found');
    csStarting: Exit(ServerName + ': starting');
    csStopped: Exit(ServerName + ': stopped');
    csIdle: Exit('');
  end;
  if not fDiags.ContainsKey(Key(FileName)) then
    Exit(ServerName + ': checking');
  Errors := 0;
  Warnings := 0;
  for D in Diagnostics(FileName) do
    if D.Severity = 1 then
      Inc(Errors)
    else if D.Severity = 2 then
      Inc(Warnings);
  if (Errors = 0) and (Warnings = 0) then
    Result := ServerName + ': no problems'
  else
    Result := ServerName + ': ' + Plural(Errors, 'error') + ', ' + Plural(Warnings, 'warning');
end;

end.
