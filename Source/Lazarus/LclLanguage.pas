// SPDX-License-Identifier: GPL-2.0-or-later
// Route editor commands and unsaved buffers through their workspace session.
unit LclLanguage;

{$mode delphi}{$H+}

interface

uses SysUtils, Classes, EditorPositions, Forms, Controls, Graphics, Dialogs, StdCtrls, ExtCtrls,
  SynEditKeyCmds, LCLType,
  LclEditor, ClangdSupport, LspClient, LspManager, LspSession, CompilerProfile, LspEditPlan, LclResultList;

const
  SymbolPickerCaption = 'Go to Symbol';
  CodeActionCaption = 'Code Actions';

type
  TLanguageActions = class
  private
    FManager: TLspManager;
    FServerPath, FDriverPaths: String;
    FUseCMake, FIndex: Boolean;
    FRequestEncoding: TLspEncoding;
    FDefaultServer: String;
    FDisabled, FPythonDisabled: Boolean;
    FNode, FScript: String;
    FPopup: TListBox;
    FTip: TStaticText;
    FDelay: TTimer;
    FPendingFile: String;
    FTyped: TUTF8Char;
    FCommand: TSynEditorCommand;
    FPendingStamp: Int64;
    FPendingCaret: TPoint;
    FAction, FPending, FStart: Integer;
    FIncomplete: Boolean;
    FItems: TLspCompletionItems;
    FLocations: TLspLocations;
    // What the results list shows: one row above the uses if FHeader is 1, one below them if
    // there is a remark. Kept apart from FLocations, which the next jump replaces.
    FShown: TLspLocations;
    FShownEncoding: TLspEncoding;
    FHeader: Integer;
    FWarning, FRemark, FShownDir: String;
    FSources: TSourceLines;
    FFailure: String; // why the command just answered failed
    FLocationsEncoding: TLspEncoding;
    FRequested, FOld, FNew: String;
    FStamp: Int64;
    FCaret: TPoint;
    FBusy: Boolean;
    FRequestId: Integer;
    FRequestSession: TLspSession;
    FLabels: TArray<String>; // overloads of the signature tip; FLabel is shown
    FLabel: Integer;
    // A validated WorkspaceEdit waiting for its preview (one at a time).
    FPlan: TEditPlan;
    FPlanChanges: TLspWorkspaceEdit;
    FPlanSession, FEditSession: TLspSession;
    FPlanStamps: array of Int64;
    FPlanOld, FPlanNew, FPlanSummary: String;
    FPlanEncoding: TLspEncoding;
    FUnopened: TStringList;
    FEditQueued: Boolean;
    // Source locations visited by navigation commands (editor coordinates), FPlace current.
    FPlaces: array of record FileName: String; Line, X: Integer end;
    FPlace: Integer;
    FSymbols: TLspSymbols;
    FSymbolsQueued: Boolean;
    FUserCancel: Boolean;
    FActions: TLspCodeActions;
    procedure ActionsArrived(const Actions: TLspCodeActions; Refused: Integer; const Error: String);
    procedure ChooseAction(Data: PtrInt);
    procedure SymbolsArrived(const Symbols: TLspSymbols; const Error: String);
    procedure ShowSymbols(Data: PtrInt);
    procedure Remember(E: TEditor);
    procedure Travel(Delta: Integer);
    function EditSource(const FileName: String): TEditSource;
    procedure PrepareEdits(Session: TLspSession; const Changes: TLspWorkspaceEdit;
      const ExpectedOld, ExpectedNew, Summary: String);
    procedure ConfirmEdits(Data: PtrInt);
    function ApplyEdits: Boolean;
    procedure Finished(Sender: TObject; Id: Integer; Outcome: TLspOutcome);
    procedure CancelPending;
    procedure Setup(Session: TLspSession);
    procedure HoverText(const Text: String);
    function Bind(const Path: String; E: TEditor = nil): TLspSession;
    procedure BindEditors;
    procedure BeforeCommand(Sender: TObject; var Command: TSynEditorCommand; var AChar: TUTF8Char; Data: Pointer);
    procedure Processed(Sender: TObject; var Command: TSynEditorCommand; var AChar: TUTF8Char; Data: Pointer);
    procedure KeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure Trigger(Sender: TObject);
    procedure AfterInput(E: TEditor; Command: TSynEditorCommand; const AChar: TUTF8Char);
    procedure Request(Action: Integer);
    procedure ShowAtCaret(C: TControl; W, H: Integer);
    procedure Filter;
    function ReadBuffer(const Path: String; out Buffer: String): Boolean;
    function Current: Boolean;
    procedure OnChange(Sender: TObject);
    procedure Definitions(const Locations: TLspLocations; const Error: String);
    function OpenLines(const FileName: String): TStrings;
    procedure KeepOpenLines;
    function RowText(Index: Integer; Detail: TRowDetail; out Text: String): Boolean;
    procedure RowsGone(Sender: TObject);
    procedure GoTo1(I: Integer);
    procedure Completions(const Items: TLspCompletionItems; Incomplete: Boolean);
    procedure Choose(Sender: TObject);
    procedure Signatures(const Labels: TArray<String>);
    procedure ShowSignature;
    procedure References(const Locations: TLspLocations; const Error: String);
    procedure Rename(const Changes: TLspWorkspaceEdit; const Error: String);
    procedure Paint(Sender: TObject; Canvas: TCanvas);
    procedure Edited(Sender: TObject);
    procedure Follow(Sender: TObject);
  protected
    procedure ShowLocations(const Locations: TLspLocations; const Warning: String = ''; const Remark: String = '');
    property Sources: TSourceLines read FSources;
  public
    Profile: TdevCompilerSet;
    ProjectDir: String;
    constructor Create(const Tools: String; Profile: TdevCompilerSet);
    destructor Destroy; override;
    procedure Execute(Sender: TObject);
    procedure Attach(E: TEditor);
    procedure Dismiss(Sender: TObject);
    procedure SourceHidden;
    property CompletionList: TListBox read FPopup;
    property SignatureTip: TStaticText read FTip;
    property Servers: TLspManager read FManager;
    procedure Refresh;
    procedure ConfigurePython(Enabled: Boolean; const Node, Script: String);
    procedure PythonChanged(const Root: String);
    function SessionFor(const Path: String): TLspSession;
    procedure Configure(Enabled, UseCMake, Index: Boolean; const Path: String);
    procedure SettingsChanged(const Root: String = '');
    procedure DocumentSaved(const Path: String; E: TEditor = nil);
    procedure OpenLocation(const FileName: String; Line: Integer = 0; Column: Integer = 0;
      Encoding: TLspEncoding = lpeUtf16; WithRange: Boolean = False);
    procedure DocumentClosed(const Path: String);
  end;

implementation

uses StrUtils, Math, FpcFiles, LclAsk, LclEditPreview, LclMain, PyrightSupport, PythonEnvironment, LclPythonFold, SynEdit, FolderSearch, LspCapabilities, CMakeSupport;

constructor TLanguageActions.Create(const Tools: String; Profile: TdevCompilerSet);
var Base: String;
begin
  inherited Create;
  FDelay := TTimer.Create(nil);
  FDelay.Enabled := False;
  FDelay.Interval := 100;
  FDelay.OnTimer := Trigger;
  FPopup := TListBox.Create(nil);
  FPopup.Visible := False;
  FPopup.Parent := MainForm;
  FPopup.TabStop := False;
  FPopup.OnDblClick := Choose;
  FTip := TStaticText.Create(nil);
  FTip.Visible := False;
  FTip.AutoSize := False;
  FTip.Parent := MainForm;
  FTip.Color := clInfoBk;
  FTip.Font.Color := clInfoText;
  FTip.ShowAccelChar := False;
  FManager := TLspManager.Create(Setup);
  FSources := TSourceLines.Create(OpenLines);
  FUnopened := TStringList.Create;
  FPlace := -1;
  Self.Profile := Profile;
  FDefaultServer := Tools + 'llvm-mingw\bin\clangd.exe';
  FServerPath := FDefaultServer;
  Base := StringReplace(Tools, '\', '/', [rfReplaceAll]);
  FDriverPaths := Base + 'winlibs-gcc/bin/*,' + Base + 'llvm-mingw/bin/*';
end;

procedure TLanguageActions.Setup(Session: TLspSession);
var Cpp: TClangd; Settings: TPythonSettings;
begin
  Session.ReadBuffer := ReadBuffer;
  Session.OnFinished := Finished;
  Session.OnChange := OnChange;
  if Session is TPyright then begin
    Settings.Load(ExtractFileDir(MainForm.SettingsFile), Session.WorkspaceRoot);
    TPyright(Session).Interpreter := Settings.Executable;
    TPyright(Session).ScriptPath := FScript;
    Session.ServerPath := FNode;
  end else if Session is TClangd then begin
    Cpp := TClangd(Session);
    Cpp.ServerPath := FServerPath;
    Cpp.DriverPaths := FDriverPaths;
    Cpp.IgnoreCMake := not FUseCMake;
    Cpp.BackgroundIndex := FIndex;
    Cpp.Profile := Profile;
    if SameFileName(ExcludeTrailingPathDelimiter(ProjectDir), Cpp.WorkspaceRoot) then
      Cpp.ProjectDir := ProjectDir
    else Cpp.ProjectDir := '';
  end;
end;

function TLanguageActions.Bind(const Path: String; E: TEditor): TLspSession;
var Root: String;
begin
  Result := nil;
  if E <> nil then E.CMakeContext := '';
  if PythonFile(Path) then begin
    if not FPythonDisabled then Result := FManager.Bind(Path, PythonRoot(Path), TPyright);
    Exit;
  end;
  if FDisabled or (TClangd.LanguageId(Path) = '') then Exit;
  Root := '';
  if (ProjectDir <> '') and (StartsText(IncludeTrailingPathDelimiter(ProjectDir), Path) or
     (Assigned(MainForm.Project) and SameFileName(ProjectDir, MainForm.Project.Root) and
      MainForm.Project.HasFile(Path))) then Root := ProjectDir;
  if (Root = '') and FUseCMake then begin
    Root := FindCMakeRoot(Path);
    if E <> nil then E.CMakeContext := Root;
  end;
  Result := FManager.Bind(Path, Root, TClangd);
end;

procedure TLanguageActions.BindEditors;
var I: Integer; E: TEditor;
begin
  for I := 0 to MainForm.EditorPageControlLeft.PageCount - 1 do begin
    E := TEditor(MainForm.EditorPageControlLeft.Pages[I]);
    if not E.IsPython then Bind(E.FileName, E);
  end;
end;

function TLanguageActions.SessionFor(const Path: String): TLspSession;
begin Result := FManager.Find(Path) end;

procedure TLanguageActions.ConfigurePython(Enabled: Boolean; const Node, Script: String);
begin
  if (FPythonDisabled = not Enabled) and (FNode = Node) and (FScript = Script) then Exit;
  FPythonDisabled := not Enabled;
  FNode := Node;
  FScript := Script;
  PythonChanged('');
end;

procedure TLanguageActions.PythonChanged(const Root: String);
var I: Integer; Path: String;
begin
  if TLspManager.Matches(FManager.Find(FRequested), TPyright, Root) then begin
    CancelPending;
    Dismiss(nil);
  end;
  FManager.Retire(TPyright, Root);
  for I := 0 to MainForm.EditorPageControlLeft.PageCount - 1 do begin
    Path := TEditor(MainForm.EditorPageControlLeft.Pages[I]).FileName;
    if PythonFile(Path) then Bind(Path);
  end;
  Refresh;
end;

procedure TLanguageActions.Configure(Enabled, UseCMake, Index: Boolean; const Path: String);
var NewPath: String;
begin
  NewPath := Path;
  if NewPath = '' then NewPath := FDefaultServer;
  if (FDisabled = not Enabled) and (FServerPath = NewPath) and (FUseCMake = UseCMake) and (FIndex = Index) then Exit;
  if FManager.Find(FRequested) is TClangd then begin
    CancelPending;
    Dismiss(nil);
  end;
  FDisabled := not Enabled;
  FServerPath := NewPath;
  FUseCMake := UseCMake;
  FIndex := Index;
  FManager.Retire(TClangd);
  BindEditors;
  Refresh;
end;

procedure TLanguageActions.SettingsChanged(const Root: String);
var Session: TLspSession; Moved: TStringList; Path: String;
begin
  if TLspManager.Matches(FManager.Find(FRequested), TClangd, Root) then begin
    CancelPending;
    Dismiss(nil);
  end;
  // A clangd indexing a Lapis CMake build restarts on the database of the new profile (or
  // of a build configured since): the database is a launch argument.
  Moved := TStringList.Create;
  try
    for Session in FManager.Sessions(TClangd, Root) do begin
      Setup(Session);
      if TClangd(Session).IndexMoved then Moved.Add(Session.WorkspaceRoot);
    end;
    for Path in Moved do FManager.Retire(TClangd, Path);
  finally Moved.Free end;
  BindEditors;
  FManager.SettingsChanged(TClangd, Root);
  Refresh;
end;

procedure TLanguageActions.DocumentSaved(const Path: String; E: TEditor);
var Session: TLspSession;
begin
  Session := FManager.Find(Path);
  if Assigned(Session) then Session.DocumentSaved(Path) else Bind(Path, E);
end;

procedure TLanguageActions.DocumentClosed(const Path: String);
begin
  if SameFileName(Path, FRequested) then begin
    CancelPending;
    Dismiss(nil);
    FRequested := '';
  end;
  FManager.Close(Path);
end;

destructor TLanguageActions.Destroy;
begin
  Application.RemoveAsyncCalls(Self);
  FPlanSession := nil;
  if Assigned(MainForm) and Assigned(MainForm.FindOutput) then MainForm.FindOutput.Clear; // it asks here for its texts
  FSources.Free;
  FManager.Free;
  FUnopened.Free;
  FDelay.Free;
  FPopup.Free;
  FTip.Free;
  inherited;
end;

function TLanguageActions.ReadBuffer(const Path: String; out Buffer: String): Boolean;
var E: TEditor;
begin
  E := MainForm.FindEditor(Path);
  Result := Assigned(E);
  if Result then Buffer := E.BufferText;
end;

procedure TLanguageActions.Attach(E: TEditor);
begin
  E.OnEdit := Edited;
  E.Text.OnPaint := Paint;
  E.Text.OnProcessCommand := BeforeCommand;
  E.Text.OnCommandProcessed := Processed;
  E.Text.OnKeyDown := KeyDown;
  E.Text.OnClick := Dismiss;
  Bind(E.FileName, E);
end;

procedure TLanguageActions.Edited(Sender: TObject);
var Command: TSynEditorCommand; Session: TLspSession;
begin
  Command := FCommand;
  FCommand := ecNone;
  Session := FManager.Find(TEditor(Sender).FileName);
  if Session = nil then Exit;
  if FBusy and (SameFileName(FRequested, TEditor(Sender).FileName) or
    ((FAction = 5) and (FRequestSession = Session))) then CancelPending;
  Session.DocumentChanged(TEditor(Sender).FileName);
  if Sender = MainForm.Editor then begin
    if Command = ecNone then Dismiss(nil)
    else AfterInput(TEditor(Sender), Command, FTyped);
  end;
end;

procedure TLanguageActions.Refresh;
var E: TEditor; Session: TLspSession;
begin
  E := MainForm.Editor;
  MainForm.LanguageStatus.Caption := '';
  if E = nil then Exit;
  E.Text.Invalidate;
  Session := FManager.Find(E.FileName);
  if (Session is TPyright) and (TPyright(Session).Problem <> '') then
    MainForm.LanguageStatus.Caption := TPyright(Session).Problem
  else if (Session is TPyright) and (TPyright(Session).Warning <> '') and (Session.StatusText(E.FileName) <> '') then
    MainForm.LanguageStatus.Caption := Session.StatusText(E.FileName) + '; ' + TPyright(Session).Warning
  else if Assigned(Session) then MainForm.LanguageStatus.Caption := Session.StatusText(E.FileName)
  else if E.IsPython and FPythonDisabled then MainForm.LanguageStatus.Caption := 'Pyright disabled'
  else if FDisabled and (TClangd.LanguageId(E.FileName) <> '') then MainForm.LanguageStatus.Caption := 'clangd disabled';
end;

procedure TLanguageActions.OnChange(Sender: TObject);
begin
  Refresh;
end;

procedure TLanguageActions.Paint(Sender: TObject; Canvas: TCanvas);
var
  E: TEditor;
  D: TLspDiagnostic;
  Server: TLspSession;
  S: String;
  X1, X2, X, Y: Integer;
  A, B: TPoint;
begin
  E := TEditor(TSynEdit(Sender).Parent);
  Server := FManager.Find(E.FileName);
  if Server = nil then Exit;
  for D in Server.Diagnostics(E.FileName) do begin
    if (D.StartLine < E.Text.TopLine) or (D.StartLine > E.Text.TopLine + E.Text.LinesInWindow) or
       (D.StartLine > E.Text.Lines.Count) then Continue;
    S := E.Text.Lines[D.StartLine - 1];
    if not TryEditorColumn(S, D.StartChar - 1, X1, Server.Encoding) then Continue;
    if (D.EndLine <> D.StartLine) or not TryEditorColumn(S, D.EndChar - 1, X2, Server.Encoding) then
      X2 := Length(S) + 1;
    A := E.Text.RowColumnToPixels(E.Text.LogicalToPhysicalPos(Point(X1, D.StartLine)));
    B := E.Text.RowColumnToPixels(E.Text.LogicalToPhysicalPos(Point(X2, D.StartLine)));
    if D.Severity = 1 then Canvas.Pen.Color := clRed else Canvas.Pen.Color := $000080FF;
    Y := A.Y + E.Text.LineHeight - 2;
    X := A.X;
    Canvas.MoveTo(X, Y);
    repeat
      Inc(X, 2);
      Canvas.LineTo(X, Y - 2);
      Inc(X, 2);
      Canvas.LineTo(X, Y);
    until (X >= B.X) or (X > E.Text.Width);
  end;
end;

function TLanguageActions.Current: Boolean;
var E: TEditor;
begin
  E := MainForm.Editor;
  Result := Assigned(E) and (E.FileName = FRequested) and
    (E.Text.ChangeStamp = FStamp) and (E.Text.LogicalCaretXY.X = FCaret.X) and
    (E.Text.LogicalCaretXY.Y = FCaret.Y);
end;

procedure TLanguageActions.Execute(Sender: TObject);
begin
  Request(TComponent(Sender).Tag);
end;

// Search menu tags 0..5. Diagnostics (6) reads cached notifications.
const
  Required: array[0..5] of TLspFeature = (lfDefinition, lfDeclaration, lfCompletion,
    lfSignatureHelp, lfReferences, lfRename);

procedure TLanguageActions.Request(Action: Integer);
var
  E: TEditor;
  L, C: Integer;
  D: TLspDiagnostic;
  Server: TLspSession;
  Why: String;
begin
  // Search > Navigate Back (8) and Forward (9) need no server and work across languages.
  if Action in [8, 9] then begin
    Dismiss(nil);
    if Action = 8 then Travel(-1) else Travel(1);
    Exit;
  end;
  E := MainForm.Editor;
  if E = nil then begin
    MainForm.Statusbar.SimpleText := 'Open a file to use language commands.';
    Exit;
  end;
  // What still waits here for an abandoned search must not block other commands.
  if FBusy and FRequestSession.Waiting(FRequestId) then CancelPending;
  if FBusy then begin
    MainForm.Statusbar.SimpleText := FRequestSession.ServerName + ' is still answering the previous command. Press Esc to cancel it.';
    if FRequestSession.Stalled then
      MainForm.Statusbar.SimpleText := MainForm.Statusbar.SimpleText + ' ' + FRequestSession.NotReadyReason(FRequested);
    Exit;
  end;
  Server := FManager.Find(E.FileName);
  if Server = nil then begin
    MainForm.Statusbar.SimpleText := 'No language server enabled for this document.';
    Exit;
  end;
  if (Server is TPyright) and (TPyright(Server).Problem <> '') then begin
    MainForm.Statusbar.SimpleText := TPyright(Server).Problem;
    Exit;
  end;
  FRequestEncoding := Server.Encoding;
  if not E.LspCaret(L, C, FRequestEncoding) then begin
    MainForm.Statusbar.SimpleText := 'The caret position cannot be sent to the language server.';
    Exit;
  end;
  Inc(L);
  Inc(C);
  Dismiss(nil);
  if (Action = 7) and (Server.State = csReady) and not (lfHover in Server.Features) then begin
    MainForm.Statusbar.SimpleText := 'Hover is unavailable for this server.';
    Exit;
  end;
  if (Server.State = csReady) and (Action = 12) and not (lfCodeAction in Server.Features) then begin
    MainForm.Statusbar.SimpleText := Server.ServerName + ' offers no code actions.';
    Exit;
  end;
  if (Server.State = csReady) and (((Action = 10) and not (lfDocumentSymbol in Server.Features)) or
     ((Action = 11) and not (lfWorkspaceSymbol in Server.Features))) then begin
    MainForm.Statusbar.SimpleText := Server.ServerName + ' does not offer symbol search.';
    Exit;
  end;
  if (Server.State = csReady) and (Action in [Low(Required)..High(Required)]) and
     not (Required[Action] in Server.Features) then begin
    MainForm.Statusbar.SimpleText := 'The language server does not support this command.';
    Exit;
  end;
  FAction := Action;
  FFailure := '';
  FRequested := E.FileName;
  FStamp := E.Text.ChangeStamp;
  FCaret := E.Text.LogicalCaretXY;
  case Action of
    7: FBusy := Server.Hover(FRequested, L, C, HoverText, @FRequestId);
    12: FBusy := Server.CodeActions(FRequested, L, C, ActionsArrived, @FRequestId);
    10: begin
      FOld := 'this file';
      FBusy := Server.DocumentSymbols(FRequested, SymbolsArrived, @FRequestId);
    end;
    // Workspace symbols come from the server of the active file (clangd or Pyright for its root).
    11: begin
      FOld := E.Text.GetWordAtRowCol(FCaret);
      if not AskText('Workspace Symbols', 'Name or part of a name (' + Server.ServerName + ')', FOld) or
         (Trim(FOld) = '') then Exit;
      if not Current or (FManager.Find(FRequested) <> Server) then Exit;
      FBusy := Server.WorkspaceSymbols(FRequested, Trim(FOld), SymbolsArrived, @FRequestId);
    end;
    0, 1: begin
      FOld := E.Text.GetWordAtRowCol(FCaret);
      FBusy := Server.FindDefinitions(FRequested, L, C, Action = 1, Definitions, @FRequestId);
    end;
    2: FBusy := Server.Complete(FRequested, L, C, Completions, @FRequestId);
    3: FBusy := Server.SignatureHelp(FRequested, L, C, Signatures, @FRequestId);
    4: begin
      FOld := E.Text.GetWordAtRowCol(FCaret);
      FBusy := Server.References(FRequested, L, C, References, @FRequestId);
    end;
    5: begin
      FOld := E.Text.GetWordAtRowCol(FCaret);
      FNew := FOld;
      if (FOld = '') or not AskText('Rename Symbol', 'New name for ' + FOld, FNew) or
         (FNew = '') or (FNew = FOld) then Exit;
      if not Current or (FManager.Find(FRequested) <> Server) then Exit;
      FBusy := Server.Rename(FRequested, L, C, FNew, Rename, @FRequestId);
    end;
    6: begin
      CancelFolderSearch;
      MainForm.FindOutput.Items.BeginUpdate;
      try
        MainForm.FindOutput.Clear;
        FShownEncoding := FRequestEncoding;
        FShown := nil;
        FHeader := 0;
        for D in Server.Diagnostics(FRequested) do begin
          SetLength(FShown, Length(FShown) + 1);
          with FShown[High(FShown)] do begin
            FileName := FRequested;
            Line := D.StartLine;
            Char := D.StartChar;
          end;
          MainForm.FindOutput.Items.Add(Format('%d:%d  %s', [D.StartLine, D.StartChar, D.Message]));
        end;
      finally MainForm.FindOutput.Items.EndUpdate end;
      MainForm.FindOutput.OnDblClick := Follow;
      MainForm.MessageControl.ActivePage := MainForm.FindSheet;
      Exit;
    end;
  end;
  if FBusy then begin
    FRequestSession := Server;
    if Server.Waiting(FRequestId) then
      MainForm.Statusbar.SimpleText := Format('%s is still finishing the cancelled search. This one starts by itself after it, ' +
        'within %d s at most. Press Esc to cancel it.', [Server.ServerName, (LspGiveUpLimit + 999) div 1000])
    else if Server.Stalled then MainForm.Statusbar.SimpleText := Server.NotReadyReason(FRequested);
    Exit;
  end;
  Why := Server.NotReadyReason(FRequested);
  if Why = '' then Why := Server.ServerName + ' is not ready for this document.';
  MainForm.Statusbar.SimpleText := Why;
end;

procedure TLanguageActions.SymbolsArrived(const Symbols: TLspSymbols; const Error: String);
begin
  if not Current then begin
    MainForm.Statusbar.SimpleText := 'The symbol result is out of date (the editor changed or the caret moved).';
    Exit;
  end;
  if Error <> '' then begin MainForm.Statusbar.SimpleText := Error; Exit end;
  if Length(Symbols) = 0 then begin
    MainForm.Statusbar.SimpleText := Format('No symbols found for %s.', [FOld]);
    Exit;
  end;
  FSymbols := Symbols;
  if not FSymbolsQueued then Application.QueueAsyncCall(ShowSymbols, 0);
  FSymbolsQueued := True;
end;

const
  SymbolLimit = 500;
  KindNames: array[1..26] of String = ('file', 'module', 'namespace', 'package', 'class', 'method',
    'property', 'field', 'constructor', 'enum', 'interface', 'function', 'variable', 'constant',
    'string', 'number', 'boolean', 'array', 'object', 'key', 'null', 'enum member', 'struct',
    'event', 'operator', 'type parameter');

type
  // Go to Symbol: a filter box over the list. Up/Down move, Enter opens, Escape closes.
  TSymbolPicker = class(TForm)
  public
    Filter: TEdit;
    List: TListBox;
    Info: TLabel;
    Symbols: TLspSymbols;
    Shown: array of Integer;
    procedure Refill(Sender: TObject);
    procedure FilterKey(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure Pick(Sender: TObject);
  end;

procedure TSymbolPicker.Refill(Sender: TObject);
var I, Total: Integer; S: TLspSymbol; Text, Where: String;
begin
  Shown := nil;
  Total := 0;
  List.Items.BeginUpdate;
  try
    List.Clear;
    for I := 0 to High(Symbols) do begin
      S := Symbols[I];
      if (Filter.Text <> '') and not ContainsText(S.Name, Filter.Text) and not ContainsText(S.Container, Filter.Text) then Continue;
      Inc(Total);
      if Length(Shown) >= SymbolLimit then Continue;
      Shown := Shown + [I];
      Text := StringOfChar(' ', 3 * S.Depth) + S.Name;
      if (S.Kind >= 1) and (S.Kind <= 26) then Text := Text + '   ' + KindNames[S.Kind];
      if S.Detail <> '' then Text := Text + '   ' + Copy(S.Detail, 1, 80);
      Where := Format('%s:%d', [ExtractFileName(S.FileName), S.Line]);
      if (S.Container <> '') and (S.Depth = 0) then Where := S.Container + '   ' + Where;
      List.Items.Add(Text + '      ' + Where);
    end;
  finally List.Items.EndUpdate end;
  if List.Count > 0 then List.ItemIndex := 0;
  if Total > Length(Shown) then Info.Caption := Format('Showing the first %d of %d symbols. Type to narrow the list.', [Length(Shown), Total])
  else Info.Caption := Format('%d symbol(s). Type to filter, Enter to open.', [Total]);
end;

procedure TSymbolPicker.FilterKey(Sender: TObject; var Key: Word; Shift: TShiftState);
begin
  case Key of
    VK_DOWN: if List.ItemIndex < List.Count - 1 then List.ItemIndex := List.ItemIndex + 1;
    VK_UP: if List.ItemIndex > 0 then List.ItemIndex := List.ItemIndex - 1;
    VK_NEXT: List.ItemIndex := Min(List.Count - 1, List.ItemIndex + 10);
    VK_PRIOR: List.ItemIndex := Max(0, List.ItemIndex - 10);
    else Exit;
  end;
  Key := 0;
end;

procedure TSymbolPicker.Pick(Sender: TObject);
begin
  if List.ItemIndex >= 0 then ModalResult := mrOK;
end;

procedure TLanguageActions.ShowSymbols(Data: PtrInt);
var F: TSymbolPicker; Ok: TButton; Chosen: Integer;
begin
  FSymbolsQueued := False;
  if Length(FSymbols) = 0 then Exit;
  F := TSymbolPicker.CreateNew(MainForm);
  try
    F.Caption := SymbolPickerCaption;
    F.Position := poOwnerFormCenter;
    F.ClientWidth := 700;
    F.ClientHeight := 460;
    F.Symbols := FSymbols;
    F.Filter := TEdit.Create(F);
    F.Filter.Parent := F;
    F.Filter.SetBounds(8, 8, 684, 26);
    F.Filter.Anchors := [akLeft, akTop, akRight];
    F.Filter.OnChange := F.Refill;
    F.Filter.OnKeyDown := F.FilterKey;
    F.Info := TLabel.Create(F);
    F.Info.Parent := F;
    F.Info.SetBounds(8, 40, 684, 20);
    F.Info.ShowAccelChar := False;
    F.List := TListBox.Create(F);
    F.List.Parent := F;
    F.List.SetBounds(8, 64, 684, 388);
    F.List.Anchors := [akLeft, akTop, akRight, akBottom];
    F.List.OnDblClick := F.Pick;
    Ok := TButton.Create(F);
    Ok.Parent := F;
    Ok.Default := True;
    Ok.OnClick := F.Pick;
    Ok.SetBounds(-100, -100, 10, 10); // Enter in the filter box opens the selection
    with TButton.Create(F) do begin Parent := F; Cancel := True; ModalResult := mrCancel; SetBounds(-100, -100, 10, 10) end;
    F.Refill(nil);
    F.ActiveControl := F.Filter;
    if (F.ShowModal <> mrOK) or (F.List.ItemIndex < 0) then begin
      MainForm.Statusbar.SimpleText := 'Go to Symbol cancelled.';
      Exit;
    end;
    Chosen := F.Shown[F.List.ItemIndex];
  finally F.Free end;
  SetLength(FLocations, 1);
  FLocations[0] := Default(TLspLocation);
  FLocations[0].FileName := FSymbols[Chosen].FileName;
  FLocations[0].Line := FSymbols[Chosen].Line;
  FLocations[0].Char := FSymbols[Chosen].Char;
  FLocationsEncoding := FRequestEncoding;
  FSymbols := nil;
  GoTo1(0);
end;

// One target opens at once (as before); several fill the results list to choose from.
procedure TLanguageActions.Definitions(const Locations: TLspLocations; const Error: String);
var What: String;
begin
  if FAction = 1 then What := 'declaration' else What := 'definition';
  if not Current then begin
    MainForm.Statusbar.SimpleText := 'The ' + What + ' result is out of date (the editor changed or the caret moved).';
    Exit;
  end;
  if Error <> '' then begin MainForm.Statusbar.SimpleText := Error; Exit end;
  if Length(Locations) = 0 then begin
    MainForm.Statusbar.SimpleText := Format('No %s found for %s.', [What, FOld]);
    Exit;
  end;
  if Length(Locations) = 1 then begin
    FLocations := Locations;
    FLocationsEncoding := FRequestEncoding;
    GoTo1(0);
    Exit;
  end;
  ShowLocations(Locations);
  MainForm.Statusbar.SimpleText := Format('%d %ss of %s. Double-click one in the results list.',
    [Length(Locations), What, FOld]);
end;

function TLanguageActions.OpenLines(const FileName: String): TStrings;
var E: TEditor;
begin
  E := MainForm.FindEditor(FileName);
  if Assigned(E) then Result := E.Text.Lines else Result := nil;
end;

// The files that are open take the texts of their rows from what they show now, which is
// what the answer is about: typing in them later does not move the texts to other rows.
procedure TLanguageActions.KeepOpenLines;
var Loc: TLspLocation; Last: String; I, Whole, Part: Integer; E: TEditor;
  Names, Tried: TStringList;
begin
  Names := TStringList.Create;
  Tried := TStringList.Create;
  try
    for I := 0 to MainForm.EditorPageControlLeft.PageCount - 1 do begin
      E := TEditor(MainForm.EditorPageControlLeft.Pages[I]);
      if E.FileName = '' then Continue;
      Names.AddObject(ExtractFileName(E.FileName), E);
      Tried.Add('');
    end;
    Last := '';
    for Loc in FShown do begin
      if Names.Count = 0 then Break;
      if Loc.FileName = Last then Continue;
      Last := Loc.FileName;
      Whole := Length(Last);
      for I := Names.Count - 1 downto 0 do begin
        // The end of the path first: comparing whole paths is slow for a hundred thousand rows.
        Part := Length(Names[I]);
        if (Whole < Part) or (Tried[I] = Last) or
           (StrLIComp(PChar(Last) + Whole - Part, PChar(Names[I]), Part) <> 0) then Continue;
        Tried[I] := Last;
        E := TEditor(Names.Objects[I]);
        if not SameFilePath(E.FileName, Last) then Continue;
        FSources.Keep(Last, E.Text.Lines);
      end;
    end;
  finally Tried.Free; Names.Free end;
end;

// The rows are made when they are shown, so their files are read only then: a file that
// changed after the answer shows what is on that line now, which is where the row leads.
function TLanguageActions.RowText(Index: Integer; Detail: TRowDetail; out Text: String): Boolean;
var Loc: TLspLocation; Name: String;
begin
  Result := True;
  Dec(Index, FHeader);
  if Index < 0 then begin Text := FWarning; Exit end;
  if Index >= Length(FShown) then begin Text := FRemark; Exit end;
  Loc := FShown[Index];
  Name := Loc.FileName;
  if (FShownDir <> '') and StartsText(FShownDir, Name) then Name := ExtractRelativePath(FShownDir, Name);
  if Detail = rdStart then begin Text := Name; Exit end;
  Result := FSources.Line(Loc.FileName, Loc.Line, Detail = rdAll, Text);
  Text := Format('%s  %d:%d   %s', [Name, Loc.Line, Loc.Char, Copy(Text, 1, 200)]);
end;

procedure TLanguageActions.RowsGone(Sender: TObject);
begin
  FShown := nil;
  FSources.Clear;
end;

// Warning stands above the locations, Remark below. Neither leads anywhere.
procedure TLanguageActions.ShowLocations(const Locations: TLspLocations; const Warning, Remark: String);
begin
  CancelFolderSearch;
  MainForm.FindOutput.Items.BeginUpdate;
  try
    MainForm.FindOutput.Clear;
    FShown := Locations;
    FShownEncoding := FRequestEncoding;
    FShownDir := '';
    if ProjectDir <> '' then FShownDir := IncludeTrailingPathDelimiter(ProjectDir);
    FWarning := Warning;
    FRemark := Remark;
    FHeader := Ord(Warning <> '');
    KeepOpenLines;
    MainForm.FindOutput.ShowRows(FHeader + Length(FShown) + Ord(Remark <> ''), RowText, RowsGone);
  finally MainForm.FindOutput.Items.EndUpdate end;
  MainForm.FindOutput.OnDblClick := Follow;
  MainForm.MessageControl.ActivePage := MainForm.FindSheet;
end;

// Navigation history: only jumps are recorded (definition, declaration, results list),
// never ordinary caret movement. A jump drops the forward entries, as in a browser.
procedure TLanguageActions.Remember(E: TEditor);
var N: Integer;
begin
  if (E = nil) or (E.FileName = '') then Exit;
  N := FPlace + 1;
  if (N > 0) and SameFileName(FPlaces[N - 1].FileName, E.FileName) and (FPlaces[N - 1].Line = E.Text.CaretY) then begin
    FPlaces[N - 1].X := E.Text.LogicalCaretXY.X; // same line: no duplicate entry
    SetLength(FPlaces, N);
    Exit;
  end;
  SetLength(FPlaces, N + 1);
  FPlaces[N].FileName := E.FileName;
  FPlaces[N].Line := E.Text.CaretY;
  FPlaces[N].X := E.Text.LogicalCaretXY.X;
  FPlace := N;
  if Length(FPlaces) > 100 then begin Delete(FPlaces, 0, 1); Dec(FPlace) end;
end;

procedure TLanguageActions.Travel(Delta: Integer);
var I: Integer;
begin
  // Record where the user is now, so Forward can come back here after Back.
  // Within the file of the newest entry this updates that entry; in another file it adds one.
  if (Delta < 0) and (FPlace >= 0) and (FPlace = High(FPlaces)) and Assigned(MainForm.Editor) and
     (MainForm.Editor.FileName <> '') then
    if SameFileName(FPlaces[FPlace].FileName, MainForm.Editor.FileName) then begin
      FPlaces[FPlace].Line := MainForm.Editor.Text.CaretY;
      FPlaces[FPlace].X := MainForm.Editor.Text.LogicalCaretXY.X;
    end else Remember(MainForm.Editor);
  I := FPlace + Delta;
  while (I >= 0) and (I <= High(FPlaces)) do begin
    if FileExists(FPlaces[I].FileName) or Assigned(MainForm.FindEditor(FPlaces[I].FileName)) then begin
      FPlace := I;
      MainForm.OpenFile(FPlaces[I].FileName);
      if Assigned(MainForm.Editor) and SameFileName(MainForm.Editor.FileName, FPlaces[I].FileName) then
        with MainForm.Editor.Text do begin
          LogicalCaretXY := Point(FPlaces[I].X, Min(FPlaces[I].Line, Lines.Count));
          EnsureCursorPosVisible;
        end;
      Exit;
    end;
    // A deleted or moved file: drop the entry and keep going in the same direction.
    MainForm.Statusbar.SimpleText := 'Skipped a location in a file that no longer exists: ' + FPlaces[I].FileName;
    Delete(FPlaces, I, 1);
    // Going back the next candidate is below; going forward it moved into slot I.
    if I < FPlace then begin Dec(FPlace); Dec(I) end;
  end;
  if Delta < 0 then MainForm.Statusbar.SimpleText := 'No earlier location in the navigation history.'
  else MainForm.Statusbar.SimpleText := 'No later location in the navigation history.';
end;

procedure TLanguageActions.GoTo1(I: Integer);
begin
  with FLocations[I] do OpenLocation(FileName, Line, Char, FLocationsEncoding, True);
end;

procedure TLanguageActions.OpenLocation(const FileName: String; Line, Column: Integer;
  Encoding: TLspEncoding; WithRange: Boolean);
begin
  Remember(MainForm.Editor);
  if not FileExists(FileName) and (MainForm.FindEditor(FileName) = nil) then begin
    MainForm.Statusbar.SimpleText := 'The file no longer exists: ' + FileName;
    Exit;
  end;
  MainForm.OpenFile(FileName);
  if not Assigned(MainForm.Editor) or not SameFileName(MainForm.Editor.FileName, ExpandFileName(FileName)) then begin
    MainForm.Statusbar.SimpleText := 'Cannot open ' + FileName;
    Exit;
  end;
  if WithRange and not MainForm.Editor.SetLspCaret(Line - 1, Column - 1, Encoding) then
    MainForm.Statusbar.SimpleText := Format('%s changed: line %d, column %d is no longer there.',
      [ExtractFileName(FileName), Line, Column]);
  Remember(MainForm.Editor);
end;

procedure TLanguageActions.Finished(Sender: TObject; Id: Integer; Outcome: TLspOutcome);
begin
  if (Sender <> FRequestSession) or (Id <> FRequestId) then Exit;
  // Results that will not be delivered say why, for commands the user waits on.
  if FAction in [0, 1, 4, 5, 10, 11, 12] then
    case Outcome of
      loStale, loCancelled: if FUserCancel then
          MainForm.Statusbar.SimpleText := 'Cancelled. Nothing was changed.'
        else if FAction = 5 then
          MainForm.Statusbar.SimpleText := 'Rename cancelled: the document changed while the server worked. No changes applied.'
        else MainForm.Statusbar.SimpleText := 'Request cancelled: the document changed or another command started.';
      loDisconnected, loRetired:
        MainForm.Statusbar.SimpleText := TLspSession(Sender).ServerName + ' stopped before answering. Nothing was changed.';
    end;
  FFailure := TLspSession(Sender).ReplyError;
  FUserCancel := False;
  FBusy := False;
  FRequestSession := nil;
  FRequestId := 0;
end;

procedure TLanguageActions.CancelPending;
begin
  if FBusy then FRequestSession.Cancel(FRequestId);
end;

procedure TLanguageActions.Dismiss(Sender: TObject);
begin
  FDelay.Enabled := False;
  FCommand := ecNone;
  FPopup.Hide;
  FTip.Hide;
  if FBusy and ((FAction in [2, 3, 7]) or (MainForm.Editor = nil) or
    not SameFileName(MainForm.Editor.FileName, FRequested)) then CancelPending;
end;

// Spiderweb now covers the source. A completion, rename or code action still on
// its way, or waiting for its preview, must not change text behind the graph.
// Requests that only navigate go on: their answer shows Source.
procedure TLanguageActions.SourceHidden;
begin
  Dismiss(nil);
  if FBusy and (FAction in [2, 3, 5, 7, 12]) then begin
    FUserCancel := True;
    CancelPending;
  end;
  if (Length(FPlan) > 0) or (Length(FActions) > 0) then
    MainForm.Statusbar.SimpleText := 'Cancelled. Nothing was changed.';
  FPlan := nil;
  FActions := nil;
end;

procedure TLanguageActions.Trigger(Sender: TObject);
begin
  if FBusy then Exit;
  FDelay.Enabled := False;
  if Assigned(MainForm.Editor) and (MainForm.Editor.FileName = FPendingFile) and
     (MainForm.Editor.Text.ChangeStamp = FPendingStamp) and
     (MainForm.Editor.Text.LogicalCaretXY.X = FPendingCaret.X) and
     (MainForm.Editor.Text.LogicalCaretXY.Y = FPendingCaret.Y) then
    Request(FPending);
end;

function WordStart(const S: String; X: Integer): Integer;
begin
  Result := Min(Length(S) + 1, X);
  while (Result > 1) and (S[Result-1] in ['a'..'z','A'..'Z','0'..'9','_']) do Dec(Result);
end;

procedure TLanguageActions.Processed(Sender: TObject; var Command: TSynEditorCommand;
  var AChar: TUTF8Char; Data: Pointer);
begin
  // SynEdit finalizes ChangeStamp after OnCommandProcessed, before OnChange.
  FCommand := ecNone;
  if Command = ecNone then Exit;
  if (Command <> ecChar) and (Command <> ecDeleteLastChar) then begin Dismiss(nil); Exit end;
  FCommand := Command;
  FTyped := AChar;
end;

procedure TLanguageActions.AfterInput(E: TEditor; Command: TSynEditorCommand; const AChar: TUTF8Char);
var P: TPoint; S, Prefix: String; X: Integer; Server: TLspSession;
begin
  P := E.Text.LogicalCaretXY;
  S := E.Text.LineText;
  if (P.X < 1) or (P.X > Length(S) + 1) then begin Dismiss(nil); Exit end;
  X := WordStart(S, P.X);
  if FPopup.Visible and (E.FileName = FRequested) and (P.Y = FCaret.Y) and
     (X = FStart) and not E.Text.SelAvail then begin
    FCaret := P;
    FStamp := E.Text.ChangeStamp;
    Filter;
    if FPopup.Visible and not FIncomplete then Exit;
  end;
  Dismiss(nil);
  if Command <> ecChar then Exit;
  Prefix := Copy(S, Max(1, X - 2), Min(2, X - 1));
  if (AChar = '(') or (AChar = ',') then FPending := 3
  else if EndsStr('.', Prefix) or (Prefix = '->') or (Prefix = '::') then FPending := 2
  else Exit;
  Server := FManager.Find(E.FileName);
  if Server = nil then Exit;
  if (Server.State = csReady) and not (Required[FPending] in Server.Features) then Exit;
  FPendingFile := E.FileName;
  FPendingCaret := P;
  FPendingStamp := E.Text.ChangeStamp;
  FDelay.Enabled := True;
end;

procedure TLanguageActions.KeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
begin
  if (Key = VK_ESCAPE) and (FPopup.Visible or FTip.Visible or FDelay.Enabled or
     (FBusy and (FAction in [2,3,7]))) then begin
    Dismiss(nil);
    Key := 0;
  end else if (Key = VK_ESCAPE) and FBusy then begin
    // Definitions, references, rename and symbols: Escape drops the pending request.
    FUserCancel := True;
    CancelPending;
    Key := 0;
  end;
end;

procedure TLanguageActions.BeforeCommand(Sender: TObject; var Command: TSynEditorCommand;
  var AChar: TUTF8Char; Data: Pointer);
var N: Integer;
begin
  // Up and Down cycle through the overloads while the signature tip shows several.
  if FTip.Visible and not FPopup.Visible and (Length(FLabels) > 1) and (Command in [ecUp, ecDown]) then begin
    if Command = ecUp then FLabel := (FLabel + Length(FLabels) - 1) mod Length(FLabels)
    else FLabel := (FLabel + 1) mod Length(FLabels);
    ShowSignature;
    Command := ecNone;
    Exit;
  end;
  if not FPopup.Visible then Exit;
  if not Current then begin Dismiss(nil); Exit end;
  N := FPopup.ItemIndex;
  case Command of
    ecLineBreak, ecTab: Choose(nil);
    ecUp: FPopup.ItemIndex := Max(0, N - 1);
    ecDown: FPopup.ItemIndex := Min(FPopup.Count - 1, N + 1);
    else Exit;
  end;
  Command := ecNone;
end;

procedure TLanguageActions.ShowAtCaret(C: TControl; W, H: Integer);
var P: TPoint; Ed: TSynEdit;
begin
  Ed := MainForm.Editor.Text;
  P := MainForm.ScreenToClient(Ed.ClientToScreen(Ed.RowColumnToPixels(Ed.CaretXY)));
  W := Min(W, MainForm.ClientWidth);
  P.X := EnsureRange(P.X, 0, MainForm.ClientWidth - W);
  if P.Y + Ed.LineHeight + H <= MainForm.ClientHeight then Inc(P.Y, Ed.LineHeight)
  else P.Y := Max(0, P.Y - H);
  C.SetBounds(P.X, P.Y, W, H);
  C.Show;
  C.BringToFront;
end;

procedure TLanguageActions.Filter;
var I: Integer; Prefix: String;
begin
  Prefix := Copy(MainForm.Editor.Text.LineText, FStart, FCaret.X - FStart);
  FPopup.Items.BeginUpdate;
  try
    FPopup.Clear;
    for I := 0 to High(FItems) do
      if StartsText(Prefix, FItems[I].Name) then
        FPopup.Items.AddObject(FItems[I].Name + FItems[I].Signature, TObject(PtrInt(I)));
  finally FPopup.Items.EndUpdate end;
  if FPopup.Count = 0 then begin FPopup.Hide; Exit end;
  FPopup.ItemIndex := 0;
  ShowAtCaret(FPopup, 410, Min(9, FPopup.Count) * FPopup.ItemHeight + 6);
end;

procedure TLanguageActions.Completions(const Items: TLspCompletionItems; Incomplete: Boolean);
begin
  if not Current then Exit;
  FItems := Items;
  FIncomplete := Incomplete;
  FStart := WordStart(MainForm.Editor.Text.LineText, FCaret.X);
  Filter;
  if FFailure <> '' then MainForm.Statusbar.SimpleText := FFailure
  else if FPopup.Count = 0 then MainForm.Statusbar.SimpleText := 'No completions.';
end;

procedure TLanguageActions.Choose(Sender: TObject);
var S: String;
begin
  if Current and (FPopup.ItemIndex >= 0) then begin
    S := FItems[PtrInt(FPopup.Items.Objects[FPopup.ItemIndex])].Name;
    Dismiss(nil);
    with MainForm.Editor.Text do begin
      TextBetweenPoints[Point(FStart, FCaret.Y), FCaret] := S;
      LogicalCaretXY := Point(FStart + Length(S), FCaret.Y);
      if MainForm.Showing and CanFocus then SetFocus;
    end;
  end else Dismiss(nil);
end;

procedure TLanguageActions.HoverText(const Text: String);
var Lines: TStringList; I, Width: Integer;
begin
  if not Current then Exit;
  FLabels := nil;
  if Text = '' then begin MainForm.Statusbar.SimpleText := 'No hover information.'; Exit end;
  Lines := TStringList.Create;
  try
    Lines.Text := Text;
    while Lines.Count > 12 do Lines.Delete(Lines.Count-1);
    Width := 0;
    for I := 0 to Lines.Count-1 do Width := Max(Width, MainForm.Canvas.TextWidth(Lines[I]));
    FTip.Caption := TrimRight(Lines.Text);
    ShowAtCaret(FTip, Width+32, Lines.Count * MainForm.Editor.Text.LineHeight + 8);
  finally Lines.Free end;
end;

procedure TLanguageActions.Signatures(const Labels: TArray<String>);
begin
  if not Current then Exit;
  FLabels := Labels;
  FLabel := 0;
  if Length(Labels) > 0 then ShowSignature
  else if FFailure <> '' then MainForm.Statusbar.SimpleText := FFailure
  else MainForm.Statusbar.SimpleText := 'No signature found.';
end;

procedure TLanguageActions.ShowSignature;
var S: String;
begin
  S := FLabels[FLabel];
  if Length(FLabels) > 1 then S := Format('%s   (%d of %d, Up/Down for others)', [S, FLabel + 1, Length(FLabels)]);
  FTip.Caption := S;
  MainForm.Statusbar.SimpleText := S;
  ShowAtCaret(FTip, MainForm.Canvas.TextWidth(S) + 32, MainForm.Editor.Text.LineHeight + 8);
end;

procedure TLanguageActions.References(const Locations: TLspLocations; const Error: String);
var Session: TLspSession; Note, Scope: String;
begin
  if not Current then begin
    MainForm.Statusbar.SimpleText := 'The references result is out of date (the editor changed or the caret moved).';
    Exit;
  end;
  if Error <> '' then begin MainForm.Statusbar.SimpleText := Error; Exit end;
  Session := FManager.Find(FRequested);
  Note := '';
  Scope := '';
  if Assigned(Session) then begin
    Note := Session.ReferencesNote(Length(Locations));
    Scope := Session.ReferencesScope;
  end;
  if Length(Locations) = 0 then begin
    MainForm.Statusbar.SimpleText := TrimRight(Format('No references found for %s. ', [FOld]) + Scope);
    Exit;
  end;
  // The status bar shows the next message soon, so the list says it too.
  ShowLocations(Locations, Note, Scope);
  if Note <> '' then Note := '. ' + Note;
  MainForm.Statusbar.SimpleText := Format('%d use(s) of %s', [Length(Locations), FOld]) + Note;
end;

procedure TLanguageActions.Follow(Sender: TObject);
var I: Integer;
begin
  I := MainForm.FindOutput.ItemIndex - FHeader;
  if (I < 0) or (I >= Length(FShown)) then Exit;
  FLocations := FShown;
  FLocationsEncoding := FShownEncoding;
  GoTo1(I);
end;

// The text an edit will apply to: the open buffer, or the file on disk for an unopened one.
// A modified buffer this session does not track was never seen by the server: refuse it.
function TLanguageActions.EditSource(const FileName: String): TEditSource;
var E: TEditor; Data: TBytes; S: String; I: Integer;
begin
  Result := Default(TEditSource);
  Result.Version := -1;
  E := MainForm.FindEditor(FileName);
  if Assigned(E) then begin
    if Assigned(FEditSession) and (FManager.Find(FileName) = FEditSession) then
      Result.Version := FEditSession.DocumentVersion(FileName)
    else if E.Text.Modified then begin
      Result.Problem := ExtractFileName(FileName) + ' has unsaved changes that the language server has not seen. ' +
        'Save it, then try again. No edits applied.';
      Exit;
    end;
    SetLength(Result.Lines, E.Text.Lines.Count);
    for I := 0 to E.Text.Lines.Count - 1 do Result.Lines[I] := E.Text.Lines[I];
    if Length(Result.Lines) = 0 then Result.Lines := [''];
    Exit;
  end;
  if not FileExists(FileName) then begin
    Result.Problem := 'The server targets a file that does not exist: ' + FileName + '. No edits applied.';
    Exit;
  end;
  try
    Data := TFile.ReadAllBytes(FileName);
  except on Err: Exception do begin
    Result.Problem := 'Cannot read ' + FileName + ': ' + Err.Message + ' No edits applied.';
    Exit;
  end end;
  SetLength(S, Length(Data));
  if Length(Data) > 0 then Move(Data[0], S[1], Length(Data));
  if Copy(S, 1, 3) = #$EF#$BB#$BF then Delete(S, 1, 3);
  if (Pos(#0, S) > 0) or not TryLspOffset(S, Length(S) + 1, I) then begin
    Result.Problem := ExtractFileName(FileName) + ' is not UTF-8 text. Open it in the editor, then try again. No edits applied.';
    Exit;
  end;
  Result.Lines := SplitLines(S);
end;

// The one path that applies a server WorkspaceEdit: plan and validate everything, show the
// preview, open unopened targets, confirm the plan again on the buffers, then edit each buffer
// in one undo block (reverse order, so earlier spans stay valid). Nothing is saved. Buffers are
// only changed after every check passed; opening a target can still fail, and then no edit is
// made at all, though files opened for the preview stay open, unchanged.
// Runs while the reply is current: the buffers are what the server saw. Validates the whole
// edit now and queues the preview; nothing modal runs inside a server callback.
procedure TLanguageActions.PrepareEdits(Session: TLspSession; const Changes: TLspWorkspaceEdit;
  const ExpectedOld, ExpectedNew, Summary: String);
var Problem: String; I: Integer; E: TEditor;
begin
  if FEditQueued then Exit; // one preview at a time
  FEditSession := Session;
  try
    Problem := PlanWorkspaceEdit(Changes, FRequestEncoding, EditSource, ExpectedOld, ExpectedNew, FPlan);
  finally FEditSession := nil end;
  if (Problem = '') and (Length(FPlan) = 0) then Problem := 'The server proposed no changes.';
  if Problem <> '' then begin MainForm.Statusbar.SimpleText := Problem; FPlan := nil; Exit end;
  FPlanChanges := Changes;
  FPlanSession := Session;
  FPlanOld := ExpectedOld;
  FPlanNew := ExpectedNew;
  FPlanSummary := Summary;
  FPlanEncoding := FRequestEncoding;
  FUnopened.Clear;
  SetLength(FPlanStamps, Length(FPlan));
  for I := 0 to High(FPlan) do begin
    E := MainForm.FindEditor(FPlan[I].FileName);
    if Assigned(E) then FPlanStamps[I] := E.Text.ChangeStamp
    else FUnopened.Add(FPlan[I].FileName);
  end;
  FEditQueued := True;
  Application.QueueAsyncCall(ConfirmEdits, 0);
end;

procedure TLanguageActions.ConfirmEdits(Data: PtrInt);
begin
  FEditQueued := False;
  if Length(FPlan) > 0 then ApplyEdits;
  FPlan := nil;
  FPlanChanges := nil;
  FPlanSession := nil;
end;

function TLanguageActions.ApplyEdits: Boolean;
var Again: TEditPlan; Problem: String; P: TPlannedFile; Original, E: TEditor; I, J, Count: Integer;
  function Unchanged: Boolean;
  var K: Integer; Ed: TEditor;
  begin
    Result := FManager.Find(FPlan[0].FileName) = FPlanSession;
    for K := 0 to High(FPlan) do begin
      Ed := MainForm.FindEditor(FPlan[K].FileName);
      if Assigned(Ed) and ((FUnopened.IndexOf(FPlan[K].FileName) >= 0) or (Ed.Text.ChangeStamp <> FPlanStamps[K])) or
         (not Assigned(Ed) and (FUnopened.IndexOf(FPlan[K].FileName) < 0)) then Result := False;
    end;
  end;
begin
  Result := False;
  Count := PlanEditCount(FPlan);
  if not Unchanged then begin
    MainForm.Statusbar.SimpleText := 'A file changed before the preview opened. No changes applied. Try again.';
    Exit;
  end;
  if not PreviewEdits(Format('%s: %d edit(s) in %d file(s).', [FPlanSummary, Count, Length(FPlan)]), FPlan, FUnopened) then begin
    MainForm.Statusbar.SimpleText := 'Cancelled. No changes applied.';
    Exit;
  end;
  // Buffers cannot change behind a modal preview, but check: nothing is applied over a change.
  if not Unchanged then begin
    MainForm.Statusbar.SimpleText := 'A file changed while the preview was open. No changes applied.';
    Exit;
  end;
  begin
    Original := MainForm.Editor;
    try
      for I := 0 to FUnopened.Count - 1 do begin
        MainForm.OpenFile(FUnopened[I]);
        if MainForm.FindEditor(FUnopened[I]) = nil then raise Exception.Create('Cannot open ' + FUnopened[I]);
      end;
    except on Err: Exception do begin
      MainForm.Statusbar.SimpleText := Err.Message + '. No changes applied.';
      if Assigned(Original) then MainForm.OpenFile(Original.FileName);
      Exit;
    end end;
    // A file on disk may differ from the opened buffer (another program, an encoding): plan again.
    if FUnopened.Count > 0 then begin
      FEditSession := FPlanSession;
      try
        Problem := PlanWorkspaceEdit(FPlanChanges, FPlanEncoding, EditSource, FPlanOld, FPlanNew, Again);
      finally FEditSession := nil end;
      if (Problem <> '') or not SamePlan(FPlan, Again) then begin
        if Problem = '' then Problem := 'A file changed on disk since the preview. No changes applied.';
        MainForm.Statusbar.SimpleText := Problem + ' Files opened for it stay open, unchanged.';
        if Assigned(Original) then MainForm.OpenFile(Original.FileName);
        Exit;
      end;
    end;
    for P in FPlan do begin
      E := MainForm.FindEditor(P.FileName);
      E.Text.BeginUndoBlock;
      try
        for J := High(P.Edits) downto 0 do
          with P.Edits[J] do
            E.Text.TextBetweenPoints[Point(StartX, Line), Point(EndX, EndLine)] := NewText;
      finally E.Text.EndUndoBlock end;
    end;
    if Assigned(Original) then MainForm.OpenFile(Original.FileName);
    MainForm.Statusbar.SimpleText := Format('Applied %d edit(s) in %d file(s). Changes are unsaved; undo works per file.',
      [Count, Length(FPlan)]);
    Result := True;
  end;
end;

procedure TLanguageActions.Rename(const Changes: TLspWorkspaceEdit; const Error: String);
begin
  if not Current then begin
    MainForm.Statusbar.SimpleText := 'Rename result is out of date (the editor changed). No changes applied.';
    Exit;
  end;
  if Error <> '' then begin MainForm.Statusbar.SimpleText := Error; Exit end;
  if Length(Changes) = 0 then begin
    MainForm.Statusbar.SimpleText := 'The server found nothing to rename here.';
    Exit;
  end;
  PrepareEdits(FManager.Find(FRequested), Changes, FOld, FNew, Format('Rename %s to %s', [FOld, FNew]));
end;

// Code actions: only WorkspaceEdits, through the same plan, preview and apply as rename.
// Server commands are never executed; the session already left those out (Refused).
procedure TLanguageActions.ActionsArrived(const Actions: TLspCodeActions; Refused: Integer; const Error: String);
begin
  if not Current then begin
    MainForm.Statusbar.SimpleText := 'The code action result is out of date (the editor changed or the caret moved).';
    Exit;
  end;
  if Error <> '' then begin MainForm.Statusbar.SimpleText := Error; Exit end;
  if Length(Actions) = 0 then begin
    if Refused > 0 then
      MainForm.Statusbar.SimpleText := Format('No code action here that Lapis++ can apply (%d would need a server command, which Lapis++ does not run).', [Refused])
    else MainForm.Statusbar.SimpleText := 'No code actions here.';
    Exit;
  end;
  FActions := Actions;
  if Length(Actions) = 1 then begin
    PrepareEdits(FManager.Find(FRequested), Actions[0].Edit, '', '', 'Code action: ' + Actions[0].Title);
    FActions := nil;
  end else Application.QueueAsyncCall(ChooseAction, 0);
end;

procedure TLanguageActions.ChooseAction(Data: PtrInt);
var Titles: array of String; I: Integer; Chosen: TLspCodeAction;
begin
  if Length(FActions) = 0 then Exit;
  SetLength(Titles, Length(FActions));
  for I := 0 to High(FActions) do Titles[I] := FActions[I].Title;
  I := InputCombo(CodeActionCaption, 'Apply which change? You will see a preview first.', Titles);
  if I < 0 then begin
    FActions := nil;
    MainForm.Statusbar.SimpleText := 'Code action cancelled.';
    Exit;
  end;
  Chosen := FActions[I];
  FActions := nil;
  if not Current then begin
    MainForm.Statusbar.SimpleText := 'The code action result is out of date (the editor changed or the caret moved).';
    Exit;
  end;
  PrepareEdits(FManager.Find(FRequested), Chosen.Edit, '', '', 'Code action: ' + Chosen.Title);
end;

end.
