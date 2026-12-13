// SPDX-License-Identifier: GPL-2.0-or-later
// LCL binding for ClangdSupport and the validation rules in ClangdActions.
unit LclLanguage;

{$mode delphi}{$H+}

interface

uses SysUtils, Classes, Forms, Controls, Graphics, Menus, Dialogs, StdCtrls,
  LclEditor, ClangdSupport, CompilerProfile;

type
  TLanguageActions = class
  private
    FServer: TClangd;
    FDefaultServer: String;
    FDisabled: Boolean;
    FPopup: TPopupMenu;
    FItems: TClangdCompletionItems;
    FLocations: TClangdLocations;
    FRequested, FOld, FNew: String;
    FStamp: Int64;
    FCaret: TPoint;
    FBusy: Boolean;
    function ReadBuffer(const Path: String; out Buffer: String): Boolean;
    function Current: Boolean;
    procedure OnChange(Sender: TObject);
    procedure Definition(const Path: String; Line, Col: Integer);
    procedure Completions(const Items: TClangdCompletionItems; Incomplete: Boolean);
    procedure Choose(Sender: TObject);
    procedure Signatures(const Labels: TArray<String>);
    procedure References(const Locations: TClangdLocations; const Error: String);
    procedure Rename(const Changes: TClangdWorkspaceEdit; const Error: String);
    procedure Paint(Sender: TObject; Canvas: TCanvas);
    procedure Edited(Sender: TObject);
    procedure Follow(Sender: TObject);
  public
    constructor Create(const Tools: String; Profile: TdevCompilerSet);
    destructor Destroy; override;
    procedure Execute(Sender: TObject);
    procedure Attach(E: TEditor);
    procedure Refresh;
    procedure Configure(Enabled, UseCMake: Boolean; const Path: String);
    property Server: TClangd read FServer;
  end;

implementation

uses LclMain, EditorPositions, SynEdit, FolderSearch;

constructor TLanguageActions.Create(const Tools: String; Profile: TdevCompilerSet);
var Base: String;
begin
  inherited Create;
  FPopup := TPopupMenu.Create(nil);
  FServer := TClangd.Create;
  FServer.ReadBuffer := ReadBuffer;
  FServer.OnChange := OnChange;
  FServer.Profile := Profile;
  FServer.ServerPath := Tools + 'llvm-mingw\bin\clangd.exe';
  FDefaultServer := FServer.ServerPath;
  Base := StringReplace(Tools, '\', '/', [rfReplaceAll]);
  FServer.DriverPaths := Base + 'winlibs-gcc/bin/*,' + Base + 'llvm-mingw/bin/*';
end;

procedure TLanguageActions.Configure(Enabled, UseCMake: Boolean; const Path: String);
var NewPath, Drivers, ProjectDir: String; Profile: TdevCompilerSet; I: Integer;
begin
  NewPath := Path;
  if NewPath = '' then NewPath := FDefaultServer;
  if not Enabled then NewPath := '';
  FDisabled := not Enabled;
  if (FServer.ServerPath = NewPath) and (FServer.IgnoreCMake <> UseCMake) then Exit;
  Drivers := FServer.DriverPaths;
  ProjectDir := FServer.ProjectDir;
  Profile := FServer.Profile;
  FServer.OnChange := nil;
  FServer.Free;
  FBusy := False;
  FServer := TClangd.Create;
  FServer.ServerPath := NewPath;
  FServer.DriverPaths := Drivers;
  FServer.ProjectDir := ProjectDir;
  FServer.IgnoreCMake := not UseCMake;
  FServer.Profile := Profile;
  FServer.ReadBuffer := ReadBuffer;
  FServer.OnChange := OnChange;
  if Enabled then
    for I := 0 to MainForm.EditorPageControlLeft.PageCount - 1 do
      FServer.DocumentOpened(TEditor(MainForm.EditorPageControlLeft.Pages[I]).FileName);
  Refresh;
end;

destructor TLanguageActions.Destroy;
begin
  FServer.Free;
  FPopup.Free;
  inherited;
end;

function TLanguageActions.ReadBuffer(const Path: String; out Buffer: String): Boolean;
var E: TEditor;
begin
  E := MainForm.FindEditor(Path);
  Result := Assigned(E);
  if Result then Buffer := E.Text.Lines.Text;
end;

procedure TLanguageActions.Attach(E: TEditor);
begin
  E.OnEdit := Edited;
  E.Text.OnPaint := Paint;
  if not FDisabled then FServer.DocumentOpened(E.FileName);
end;

procedure TLanguageActions.Edited(Sender: TObject);
begin
  if not FDisabled then FServer.DocumentChanged(TEditor(Sender).FileName);
end;

procedure TLanguageActions.Refresh;
var E: TEditor;
begin
  E := MainForm.Editor;
  if Assigned(E) then begin
    E.Text.Invalidate;
    if FDisabled then MainForm.LanguageStatus.Caption := 'clangd disabled'
    else MainForm.LanguageStatus.Caption := FServer.StatusText(E.FileName);
  end else MainForm.LanguageStatus.Caption := '';
end;

procedure TLanguageActions.OnChange(Sender: TObject);
begin
  Refresh;
  if FServer.State = csStopped then FBusy := False;
end;

procedure TLanguageActions.Paint(Sender: TObject; Canvas: TCanvas);
var
  E: TEditor;
  D: TClangdDiagnostic;
  S: String;
  X1, X2, X, Y: Integer;
  A, B: TPoint;
begin
  E := TEditor(TSynEdit(Sender).Parent);
  if (FServer = nil) or (E.FileName = '') then Exit;
  for D in FServer.Diagnostics(E.FileName) do begin
    if (D.StartLine < E.Text.TopLine) or (D.StartLine > E.Text.TopLine + E.Text.LinesInWindow) or
       (D.StartLine > E.Text.Lines.Count) then Continue;
    S := E.Text.Lines[D.StartLine - 1];
    if not TryEditorColumn(S, D.StartChar - 1, X1) then Continue;
    if (D.EndLine <> D.StartLine) or not TryEditorColumn(S, D.EndChar - 1, X2) then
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
var
  E: TEditor;
  L, C, Action: Integer;
  D: TClangdDiagnostic;
begin
  E := MainForm.Editor;
  if (E = nil) or FBusy or not E.LspCaret(L, C) then Exit;
  Inc(L);
  Inc(C);
  Action := TComponent(Sender).Tag;
  FRequested := E.FileName;
  FStamp := E.Text.ChangeStamp;
  FCaret := E.Text.LogicalCaretXY;
  case Action of
    0, 1: FBusy := FServer.FindDefinition(FRequested, L, C, Action = 1, Definition);
    2: FBusy := FServer.Complete(FRequested, L, C, Completions);
    3: FBusy := FServer.SignatureHelp(FRequested, L, C, Signatures);
    4: FBusy := FServer.References(FRequested, L, C, References);
    5: begin
      FOld := E.Text.GetWordAtRowCol(FCaret);
      FNew := FOld;
      if (FOld = '') or not InputQuery('Rename Symbol', 'New name for ' + FOld, FNew) or
         (FNew = '') or (FNew = FOld) then Exit;
      FBusy := FServer.Rename(FRequested, L, C, FNew, Rename);
    end;
    6: begin
      FLocations := nil;
      CancelFolderSearch;
      MainForm.FindOutput.Clear;
      for D in FServer.Diagnostics(FRequested) do begin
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
  if not FBusy then MainForm.Statusbar.SimpleText := 'clangd is not ready for this document.';
end;

procedure TLanguageActions.Definition(const Path: String; Line, Col: Integer);
begin
  FBusy := False;
  if not Current then Exit;
  if Path = '' then begin MainForm.Statusbar.SimpleText := 'No definition found.'; Exit end;
  MainForm.OpenFile(Path);
  MainForm.Editor.SetLspCaret(Line - 1, Col - 1);
end;

procedure TLanguageActions.Completions(const Items: TClangdCompletionItems; Incomplete: Boolean);
var I: Integer; M: TMenuItem; P: TPoint;
begin
  FBusy := False;
  if not Current then Exit;
  FItems := Items;
  FPopup.Items.Clear;
  for I := 0 to High(Items) do begin
    M := TMenuItem.Create(FPopup);
    M.Caption := Items[I].Name + Items[I].Signature;
    M.Tag := I;
    M.OnClick := Choose;
    FPopup.Items.Add(M);
  end;
  if Length(Items) = 0 then begin MainForm.Statusbar.SimpleText := 'No completions.'; Exit end;
  with MainForm.Editor.Text do begin
    P := RowColumnToPixels(CaretXY);
    Inc(P.Y, LineHeight);
    P := ClientToScreen(P);
  end;
  FPopup.PopUp(P.X, P.Y);
end;

procedure TLanguageActions.Choose(Sender: TObject);
var X: Integer; S: String;
begin
  if not Current then Exit;
  S := MainForm.Editor.Text.LineText;
  X := FCaret.X;
  while (X > 1) and (S[X - 1] in ['a'..'z','A'..'Z','0'..'9','_']) do Dec(X);
  MainForm.Editor.Text.TextBetweenPoints[Point(X, FCaret.Y), FCaret] :=
    FItems[TMenuItem(Sender).Tag].Name;
end;

procedure TLanguageActions.Signatures(const Labels: TArray<String>);
begin
  FBusy := False;
  if not Current then Exit;
  if Length(Labels) > 0 then MainForm.Statusbar.SimpleText := Labels[0]
  else MainForm.Statusbar.SimpleText := 'No signature found.';
end;

procedure TLanguageActions.References(const Locations: TClangdLocations; const Error: String);
var Loc: TClangdLocation;
begin
  FBusy := False;
  if not Current then Exit;
  CancelFolderSearch;
  FLocations := Locations;
  MainForm.FindOutput.Clear;
  for Loc in Locations do
    MainForm.FindOutput.Items.Add(Format('%s  %d:%d', [Loc.FileName, Loc.Line, Loc.Char]));
  MainForm.FindOutput.OnDblClick := Follow;
  MainForm.MessageControl.ActivePage := MainForm.FindSheet;
  if Error <> '' then MainForm.Statusbar.SimpleText := Error
  else MainForm.Statusbar.SimpleText := Format('Find References: %d', [Length(Locations)]);
end;

procedure TLanguageActions.Follow(Sender: TObject);
var I: Integer;
begin
  I := MainForm.FindOutput.ItemIndex;
  if (I < 0) or (I >= Length(FLocations)) then Exit;
  with FLocations[I] do begin
    MainForm.OpenFile(FileName);
    MainForm.Editor.SetLspCaret(Line - 1, Char - 1);
  end;
end;

procedure TLanguageActions.Rename(const Changes: TClangdWorkspaceEdit; const Error: String);
type
  TReplacement = record
    E: TEditor;
    A, B: TPoint;
  end;
var
  Replacements: array of TReplacement;
  FileEdits: TClangdFileEdits;
  Edit: TClangdTextEdit;
  R: TReplacement;
  Original, E: TEditor;
  I, J: Integer;
  S: String;
begin
  FBusy := False;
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
      if not TryEditorColumn(S, Edit.StartChar - 1, R.A.X) or
         not TryEditorColumn(S, Edit.EndChar - 1, R.B.X) or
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
