// SPDX-License-Identifier: GPL-2.0-or-later
// Route editor commands and unsaved buffers through their workspace session.
unit LclLanguage;

{$mode delphi}{$H+}

interface

uses SysUtils, Classes, EditorPositions, Forms, Controls, Graphics, Dialogs, StdCtrls, ExtCtrls,
  SynEditKeyCmds, LCLType,
  LclEditor, ClangdSupport, LspManager, LspSession, CompilerProfile;

type
  TLanguageActions = class
  private
    FManager: TLspManager;
    FServerPath, FDriverPaths: String;
    FUseCMake: Boolean;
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
    FLocationsEncoding: TLspEncoding;
    FRequested, FOld, FNew: String;
    FStamp: Int64;
    FCaret: TPoint;
    FBusy: Boolean;
    FRequestId: Integer;
    FRequestSession: TLspSession;
    FLabels: TArray<String>; // overloads of the signature tip; FLabel is shown
    FLabel: Integer;
    procedure Finished(Sender: TObject; Id: Integer; Outcome: TLspOutcome);
    procedure CancelPending;
    procedure Setup(Session: TLspSession);
    procedure HoverText(const Text: String);
    function Bind(const Path: String): TLspSession;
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
    procedure Definition(const Path: String; Line, Col: Integer);
    procedure Completions(const Items: TLspCompletionItems; Incomplete: Boolean);
    procedure Choose(Sender: TObject);
    procedure Signatures(const Labels: TArray<String>);
    procedure ShowSignature;
    procedure References(const Locations: TLspLocations; const Error: String);
    procedure Rename(const Changes: TLspWorkspaceEdit; const Error: String);
    procedure Paint(Sender: TObject; Canvas: TCanvas);
    procedure Edited(Sender: TObject);
    procedure Follow(Sender: TObject);
  public
    Profile: TdevCompilerSet;
    ProjectDir: String;
    constructor Create(const Tools: String; Profile: TdevCompilerSet);
    destructor Destroy; override;
    procedure Execute(Sender: TObject);
    procedure Attach(E: TEditor);
    procedure Dismiss(Sender: TObject);
    property CompletionList: TListBox read FPopup;
    property SignatureTip: TStaticText read FTip;
    procedure Refresh;
    procedure ConfigurePython(Enabled: Boolean; const Node, Script: String);
    procedure PythonChanged(const Root: String);
    function SessionFor(const Path: String): TLspSession;
    procedure Configure(Enabled, UseCMake: Boolean; const Path: String);
    procedure SettingsChanged(const Root: String = '');
    procedure DocumentSaved(const Path: String);
    procedure DocumentClosed(const Path: String);
  end;

implementation

uses StrUtils, Math, LclMain, PyrightSupport, PythonEnvironment, LclPythonFold, SynEdit, FolderSearch, LspCapabilities, CMakeSupport;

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
    Cpp.Profile := Profile;
    if SameFileName(ExcludeTrailingPathDelimiter(ProjectDir), Cpp.WorkspaceRoot) then
      Cpp.ProjectDir := ProjectDir
    else Cpp.ProjectDir := '';
  end;
end;

function TLanguageActions.Bind(const Path: String): TLspSession;
var Root: String;
begin
  Result := nil;
  if PythonFile(Path) then begin
    if not FPythonDisabled then Result := FManager.Bind(Path, PythonRoot(Path), TPyright);
    Exit;
  end;
  if FDisabled or (TClangd.LanguageId(Path) = '') then Exit;
  Root := '';
  if (ProjectDir <> '') and (StartsText(IncludeTrailingPathDelimiter(ProjectDir), Path) or
     (Assigned(MainForm.Project) and SameFileName(ProjectDir, MainForm.Project.Root) and
      MainForm.Project.HasFile(Path))) then Root := ProjectDir;
  if (Root = '') and FUseCMake then Root := FindCMakeRoot(Path);
  Result := FManager.Bind(Path, Root, TClangd);
end;

procedure TLanguageActions.BindEditors;
var I: Integer;
begin
  for I := 0 to MainForm.EditorPageControlLeft.PageCount - 1 do
    if not TEditor(MainForm.EditorPageControlLeft.Pages[I]).IsPython then
      Bind(TEditor(MainForm.EditorPageControlLeft.Pages[I]).FileName);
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

procedure TLanguageActions.Configure(Enabled, UseCMake: Boolean; const Path: String);
var NewPath: String;
begin
  NewPath := Path;
  if NewPath = '' then NewPath := FDefaultServer;
  if (FDisabled = not Enabled) and (FServerPath = NewPath) and (FUseCMake = UseCMake) then Exit;
  if FManager.Find(FRequested) is TClangd then begin
    CancelPending;
    Dismiss(nil);
  end;
  FDisabled := not Enabled;
  FServerPath := NewPath;
  FUseCMake := UseCMake;
  FManager.Retire(TClangd);
  BindEditors;
  Refresh;
end;

procedure TLanguageActions.SettingsChanged(const Root: String);
begin
  if TLspManager.Matches(FManager.Find(FRequested), TClangd, Root) then begin
    CancelPending;
    Dismiss(nil);
  end;
  BindEditors;
  FManager.SettingsChanged(TClangd, Root);
  Refresh;
end;

procedure TLanguageActions.DocumentSaved(const Path: String);
var Session: TLspSession;
begin
  Session := FManager.Find(Path);
  if Assigned(Session) then Session.DocumentSaved(Path) else Bind(Path);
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
  FManager.Free;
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
  Bind(E.FileName);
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
begin
  E := MainForm.Editor;
  if (E = nil) or FBusy then Exit;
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
  if not E.LspCaret(L, C, FRequestEncoding) then Exit;
  Inc(L);
  Inc(C);
  Dismiss(nil);
  if (Action = 7) and (Server.State = csReady) and not (lfHover in Server.Features) then begin
    MainForm.Statusbar.SimpleText := 'Hover is unavailable for this server.';
    Exit;
  end;
  if (Server.State = csReady) and (Action in [Low(Required)..High(Required)]) and
     not (Required[Action] in Server.Features) then begin
    MainForm.Statusbar.SimpleText := 'The language server does not support this command.';
    Exit;
  end;
  FAction := Action;
  FRequested := E.FileName;
  FStamp := E.Text.ChangeStamp;
  FCaret := E.Text.LogicalCaretXY;
  case Action of
    7: FBusy := Server.Hover(FRequested, L, C, HoverText, @FRequestId);
    0, 1: FBusy := Server.FindDefinition(FRequested, L, C, Action = 1, Definition, @FRequestId);
    2: FBusy := Server.Complete(FRequested, L, C, Completions, @FRequestId);
    3: FBusy := Server.SignatureHelp(FRequested, L, C, Signatures, @FRequestId);
    4: begin
      FOld := E.Text.GetWordAtRowCol(FCaret);
      FBusy := Server.References(FRequested, L, C, References, @FRequestId);
    end;
    5: begin
      FOld := E.Text.GetWordAtRowCol(FCaret);
      FNew := FOld;
      if (FOld = '') or not InputQuery('Rename Symbol', 'New name for ' + FOld, FNew) or
         (FNew = '') or (FNew = FOld) then Exit;
      if not Current or (FManager.Find(FRequested) <> Server) then Exit;
      FBusy := Server.Rename(FRequested, L, C, FNew, Rename, @FRequestId);
    end;
    6: begin
      FLocationsEncoding := FRequestEncoding;
      FLocations := nil;
      CancelFolderSearch;
      MainForm.FindOutput.Clear;
      for D in Server.Diagnostics(FRequested) do begin
        SetLength(FLocations, Length(FLocations) + 1);
        with FLocations[High(FLocations)] do begin
          FileName := FRequested;
          Line := D.StartLine;
          Char := D.StartChar;
        end;
        MainForm.FindOutput.Items.Add(Format('%d:%d  %s', [D.StartLine, D.StartChar, D.Message]));
      end;
      MainForm.FindOutput.OnDblClick := Follow;
      MainForm.MessageControl.ActivePage := MainForm.FindSheet;
      Exit;
    end;
  end;
  if FBusy then FRequestSession := Server
  else MainForm.Statusbar.SimpleText := Server.ServerName + ' is not ready for this document.';
end;

procedure TLanguageActions.Definition(const Path: String; Line, Col: Integer);
begin
  if not Current then Exit;
  if Path = '' then begin MainForm.Statusbar.SimpleText := 'No definition found.'; Exit end;
  MainForm.OpenFile(Path);
  MainForm.Editor.SetLspCaret(Line - 1, Col - 1, FRequestEncoding);
end;

procedure TLanguageActions.Finished(Sender: TObject; Id: Integer; Outcome: TLspOutcome);
begin
  if (Sender <> FRequestSession) or (Id <> FRequestId) then Exit;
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
  if FPopup.Count = 0 then MainForm.Statusbar.SimpleText := 'No completions.';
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
var Loc: TLspLocation;
begin
  if not Current then Exit;
  CancelFolderSearch;
  FLocationsEncoding := FRequestEncoding;
  FLocations := Locations;
  MainForm.FindOutput.Clear;
  for Loc in Locations do
    MainForm.FindOutput.Items.Add(Format('%s  %d:%d', [Loc.FileName, Loc.Line, Loc.Char]));
  MainForm.FindOutput.OnDblClick := Follow;
  MainForm.MessageControl.ActivePage := MainForm.FindSheet;
  if Error <> '' then MainForm.Statusbar.SimpleText := Error
  else MainForm.Statusbar.SimpleText := Format('%d use(s) of %s', [Length(Locations), FOld]);
end;

procedure TLanguageActions.Follow(Sender: TObject);
var I: Integer;
begin
  I := MainForm.FindOutput.ItemIndex;
  if (I < 0) or (I >= Length(FLocations)) then Exit;
  with FLocations[I] do begin
    MainForm.OpenFile(FileName);
    MainForm.Editor.SetLspCaret(Line - 1, Char - 1, FLocationsEncoding);
  end;
end;

procedure TLanguageActions.Rename(const Changes: TLspWorkspaceEdit; const Error: String);
type
  TReplacement = record
    E: TEditor;
    A, B: TPoint;
  end;
var
  Replacements: array of TReplacement;
  FileEdits: TLspFileEdits;
  Edit: TLspTextEdit;
  R: TReplacement;
  Original, E: TEditor;
  I, J: Integer;
  S: String;
begin
  if not Current then Exit;
  if Error <> '' then begin MainForm.Statusbar.SimpleText := Error; Exit end;
  Original := MainForm.Editor;
  MainForm.Statusbar.SimpleText := 'Rename cancelled. No changes applied.';
  Replacements := nil;
  // Validate every original span before touching any document. Keep edits
  // in reverse document order so a longer name cannot shift a later span.
  for FileEdits in Changes do begin
    if not FileExists(FileEdits.FileName) then Exit;
    MainForm.OpenFile(FileEdits.FileName);
    E := MainForm.Editor;
    for Edit in FileEdits.Edits do begin
      if (Edit.StartLine <> Edit.EndLine) or (Edit.StartLine < 1) or
         (Edit.StartLine > E.Text.Lines.Count) or (Edit.NewText <> FNew) then Exit;
      R.E := E;
      R.A.Y := Edit.StartLine;
      R.B.Y := Edit.EndLine;
      S := E.Text.Lines[R.A.Y - 1];
      if not TryEditorColumn(S, Edit.StartChar - 1, R.A.X, FRequestEncoding) or
         not TryEditorColumn(S, Edit.EndChar - 1, R.B.X, FRequestEncoding) or
         (Copy(S, R.A.X, R.B.X - R.A.X) <> FOld) then Exit;
      J := Length(Replacements);
      SetLength(Replacements, J + 1);
      while (J > 0) and (Replacements[J-1].E = E) and
        ((Replacements[J-1].A.Y < R.A.Y) or
        ((Replacements[J-1].A.Y = R.A.Y) and (Replacements[J-1].A.X < R.A.X))) do begin
        Replacements[J] := Replacements[J-1];
        Dec(J);
      end;
      Replacements[J] := R;
    end;
  end;
  I := 0;
  while I < Length(Replacements) do begin
    E := Replacements[I].E;
    E.Text.BeginUndoBlock;
    try
      while (I < Length(Replacements)) and (Replacements[I].E = E) do begin
        E.Text.TextBetweenPoints[Replacements[I].A, Replacements[I].B] := FNew;
        Inc(I);
      end;
    finally E.Text.EndUndoBlock end;
  end;
  MainForm.OpenFile(Original.FileName);
  MainForm.Statusbar.SimpleText := Format('Renamed %d occurrences. Changes are unsaved.', [I]);
end;

end.
