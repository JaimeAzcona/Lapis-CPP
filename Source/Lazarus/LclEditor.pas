// SPDX-License-Identifier: GPL-2.0-or-later
// LCL implementation of the document boundary in Editor.pas.
unit LclEditor;

{$mode delphi}{$H+}

interface

uses Classes, SysUtils, Controls, ComCtrls, Graphics, SynEdit, SynEditTypes, SynEditKeyCmds, LCLType, LclCppFold, LclPythonFold, SynEditHighlighterFoldBase, LclPalette, EditorPositions;

type
  TDiskStatus = (dsSame, dsChanged, dsMissing);
  // Edit > Code Folding (Delphi's Collapse All and Uncollapse All, plus the block at the caret).
  TCommentCommand = (ccComment, ccUncomment, ccToggle, ccInline);
  TFoldCommand = (fcCollapseAll, fcExpandAll, fcCollapseCurrent, fcExpandCurrent);

  TEditor = class(TTabSheet)
  private
    FName, FEol, FDiskHash, FPlace: String;
    FIdentity: Int64;
    FCMakeContext: String;
    // Size and write time seen at the last open, save or check; a hash is only read when they change.
    FDiskSize, FDiskTime: Int64;
    FDeclinedHash: String;   // disk content the user chose not to load
    FMissingSeen: Boolean;   // the user has been told the file is gone
    FBom, FAnsi: Boolean;
    FText: TSynEdit;
    FCpp: TSynLapisCppSyn;
    FPython: TSynLapisPython;
    function GetPython: Boolean;
    procedure Stamp;
    procedure Changed(Sender: TObject);
    procedure MatchBrackets(Sender: TObject; AfterProcessing: Boolean; var Handled: Boolean;
      var Command: TSynEditorCommand; var AChar: TUtf8Char; Data, HandlerData: Pointer);
    procedure SetHighlightLine(Value: Boolean);
    function GetFoldState: String;
    procedure SetFoldState(const Value: String);
    procedure SetPlace(const Value: String);
    procedure UpdateCaption;
  public
    // Editor Options > 'Insert matching brackets and quotes' (TEditor.EditorKeyPress in Delphi).
    CloseBrackets: Boolean;
    OnEdit: TNotifyEvent;
    constructor Create(AOwner: TComponent); override;
    procedure OpenFile(const Path: String);
    procedure RestoreText(const Content: String);
    procedure SetPython(Value: Boolean);
    property IsPython: Boolean read GetPython;
    function BufferText: String;
    function EncodingName: String;
    function LineEndingName: String;
    function ChangedOnDisk: Boolean;
    // External change detection: dsChanged and dsMissing are reported once per new disk state.
    function DiskStatus: TDiskStatus;
    // Reload from disk, keeping the caret and scroll position.
    procedure Reload;
    // The user keeps this buffer: it becomes unsaved, and this disk state is not reported again.
    procedure KeepBuffer;
    procedure Save(const Path: String);
    procedure SetTheme(Dark: Boolean);
    procedure SetScheme(Index: Integer); overload;
    // The scheme with the per-token changes of Editor Options > Colors.
    procedure SetScheme(Index: Integer; const Tokens: TTokenStyles); overload;
    function LspCaret(out Line, Offset: Integer; Encoding: TLspEncoding = lpeUtf16): Boolean;
    function SetLspCaret(Line, Offset: Integer; Encoding: TLspEncoding = lpeUtf16): Boolean;
    procedure Fold(Command: TFoldCommand);
    // Delphi's Comment (Ctrl+.), Uncomment (Ctrl+,), Toggle Comment (Ctrl+/) on the
    // selected lines (a selection ending in column 1 leaves that line out), and Toggle
    // Inline Comment (/* */ around the selection). One undo step each.
    procedure Comment(Command: TCommentCommand);
    // Delphi's Move Selection Up/Down (Ctrl+Shift+Up/Down): the caret line or the selected
    // lines swap with the line above (Delta -1) or below (+1); caret and selection follow.
    // SynEdit's ecMoveLineDown refuses the line before the last one.
    procedure MoveLines(Delta: Integer);
    // Delphi's TEditor.InsertString(Value, True): replaces the selection; the caret goes to
    // the '*|*' mark (removed), or stays where the insertion started. One undo step.
    procedure InsertTemplate(const Code: String);
    // SynEdit's folded blocks as text. Setting it folds only blocks that still exist with the
    // same lines; anything that no longer matches the text is left unfolded.
    property FoldState: String read GetFoldState write SetFoldState;
    property FileName: String read FName;
    // The folder shown beside the name while another file has the same name.
    property Place: String read FPlace write SetPlace;
    property Identity: Int64 read FIdentity;
    property CMakeContext: String read FCMakeContext write FCMakeContext;
    property Text: TSynEdit read FText;
    // Assign after SetScheme: the scheme sets the highlight color.
    property HighlightLine: Boolean write SetHighlightLine;
  end;

implementation

uses Windows, FpcFiles, LConvEncoding, MD5, StrUtils, Math, LclCodeIns;

type TSynEditAccess = class(TSynEdit); // TextBuffer is protected

var EditorIdentity: Int64;

// SynEdit scans fold ranges only once the control has its first size (later in an idle
// handler otherwise), so folds could not be set on a tab that was never shown.
procedure ScanFolds(Ed: TSynEdit);
begin
  with TSynCustomFoldHighlighter(Ed.Highlighter) do begin
    CurrentLines := TSynEditAccess(Ed).TextBuffer;
    ScanRanges;
  end;
end;

constructor TEditor.Create(AOwner: TComponent);
begin
  inherited;
  FIdentity := InterlockedIncrement64(EditorIdentity);
  FEol := #13#10;
  FText := TSynEdit.Create(Self);
  FText.Parent := Self;
  FText.Align := alClient;
  FText.Font.Name := 'Consolas';
  FText.Font.Size := 11;
  FCpp := TSynLapisCppSyn.Create(Self);
  FText.Highlighter := FCpp;
  // Start with one editable, empty line, the same as opening a zero-byte file.
  FText.Text := FEol;
  FText.ClearUndo;
  FText.Modified := False;
  FText.OnChange := Changed;
  FText.RegisterCommandHandler(MatchBrackets, nil, [hcfPreExec, hcfPostExec]);
  Changed(Self);
end;

function TEditor.GetPython: Boolean;
begin
  Result := Assigned(FPython) and (FText.Highlighter = FPython);
end;

procedure TEditor.SetPython(Value: Boolean);
begin
  if IsPython = Value then Exit;
  if Value then begin
    if FPython = nil then FPython := TSynLapisPython.Create(Self);
    FPython.Palette(FCpp.Cpp);
    FText.Highlighter := FPython;
  end else FText.Highlighter := FCpp;
  Changed(Self);
end;

procedure TEditor.SetPlace(const Value: String);
begin
  if FPlace = Value then Exit;
  FPlace := Value;
  UpdateCaption;
end;

procedure TEditor.UpdateCaption;
var S: String;
begin
  if (FName = '') and IsPython then S := 'Untitled.py'
  else if FName = '' then S := 'Untitled.cpp' else S := ExtractFileName(FName);
  if FPlace <> '' then S := S + ' (' + FPlace + ')';
  if FText.Modified then S := S + ' *';
  Caption := S;
end;

procedure TEditor.Changed(Sender: TObject);
begin
  UpdateCaption;
  if Assigned(OnEdit) and (FName <> '') then OnEdit(Self);
end;

function DetectLineEnding(const S: String): String;
begin
  Result := #13#10;
  if Pos(#13#10, S) > 0 then Exit;
  if Pos(#10, S) > 0 then Result := #10
  else if Pos(#13, S) > 0 then Result := #13;
end;

procedure TEditor.RestoreText(const Content: String);
begin
  // An untitled replacement for a missing file has no disk line ending to keep.
  if FName = '' then FEol := DetectLineEnding(Content);
  FText.SelectAll;
  FText.SelText := Content;
  FText.Modified := True;
end;

procedure TEditor.OpenFile(const Path: String);
var
  Data: TBytes;
  S, Hash: String;
  Bom, Ansi: Boolean;
  Offset: Integer;
begin
  Data := TFile.ReadAllBytes(Path);
  SetLength(S, Length(Data));
  if Length(Data) > 0 then Move(Data[0], S[1], Length(Data));
  // UTF-16 text outside the Latin range need not contain any zero bytes.
  if (Pos(#0, S) <> 0) or (Copy(S, 1, 2) = #$FF#$FE) or (Copy(S, 1, 2) = #$FE#$FF) then
    raise Exception.Create('Binary or UTF-16 file. Cannot open safely.');
  Hash := MD5Print(MD5String(S));
  Bom := Copy(S, 1, 3) = #$EF#$BB#$BF;
  if Bom then Delete(S, 1, 3);
  Ansi := not TryLspOffset(S, Length(S) + 1, Offset);
  if Ansi then begin
    if Bom then raise Exception.Create('Invalid UTF-8 after byte order mark');
    S := CP1252ToUTF8(S);
  end;
  FDiskHash := Hash;
  FDeclinedHash := '';
  FMissingSeen := False;
  FBom := Bom;
  FAnsi := Ansi;
  FEol := DetectLineEnding(S);
  FName := ExpandFileName(Path);
  SetPython(PythonFile(FName));
  Stamp;
  // SynEdit's Text setter consumes a trailing line ending. Supply one
  // terminator per logical line, including the final empty line.
  FText.Text := S + FEol;
  FText.ClearUndo;
  FText.Modified := False;
  Changed(Self);
end;

function TEditor.ChangedOnDisk: Boolean;
var Data: TBytes;
begin
  if (FName = '') or (FDiskHash = '') then Exit(False);
  if not FileExists(FName) then Exit(True);
  Data := TFile.ReadAllBytes(FName);
  if Length(Data) = 0 then Result := FDiskHash <> MD5Print(MD5String(''))
  else Result := FDiskHash <> MD5Print(MD5Buffer(Data[0], Length(Data)));
end;

procedure TEditor.Stamp;
var Info: TWin32FileAttributeData;
begin
  FDiskSize := -1;
  FDiskTime := -1;
  if GetFileAttributesExW(PWideChar(UTF8Decode(FName)), GetFileExInfoStandard, @Info) then begin
    FDiskSize := Int64(Info.nFileSizeHigh) shl 32 or Info.nFileSizeLow;
    FDiskTime := Int64(Info.ftLastWriteTime.dwHighDateTime) shl 32 or Info.ftLastWriteTime.dwLowDateTime;
  end;
end;

function TEditor.DiskStatus: TDiskStatus;
var OldSize, OldTime: Int64; Data: TBytes; Hash: String;
begin
  Result := dsSame;
  if (FName = '') or (FDiskHash = '') then Exit;
  OldSize := FDiskSize;
  OldTime := FDiskTime;
  Stamp;
  if FDiskSize < 0 then begin
    if not FMissingSeen then Result := dsMissing;
    Exit;
  end;
  if (FDiskSize = OldSize) and (FDiskTime = OldTime) and not FMissingSeen then Exit;
  try
    Data := TFile.ReadAllBytes(FName);
  except
    // Still being written or locked: look again next time.
    FDiskSize := OldSize;
    FDiskTime := OldTime;
    Exit;
  end;
  if Length(Data) = 0 then Hash := MD5Print(MD5String(''))
  else Hash := MD5Print(MD5Buffer(Data[0], Length(Data)));
  if (Hash = FDiskHash) or (Hash = FDeclinedHash) then begin
    if Hash = FDiskHash then FMissingSeen := False;
    Exit;
  end;
  Result := dsChanged;
end;

procedure TEditor.Reload;
var P: TPoint; Top: Integer; Folds: String;
begin
  P := FText.LogicalCaretXY;
  Top := FText.TopLine;
  Folds := FoldState;
  OpenFile(FName);
  FoldState := Folds;
  if P.Y > FText.Lines.Count then P.Y := FText.Lines.Count;
  FText.LogicalCaretXY := P;
  FText.TopLine := Top;
end;

function TEditor.GetFoldState: String;
begin
  Result := FText.FoldState;
end;

procedure TEditor.SetFoldState(const Value: String);
begin
  if Value = '' then Exit;
  ScanFolds(FText);
  try
    FText.FoldState := Value;
  except
    // A damaged or outdated description: keep the text unfolded.
  end;
end;

procedure TEditor.Comment(Command: TCommentCommand);
var
  First, Last, Y, X: Integer;
  B, E: TPoint;
  S, Prefix: String;
  Had: Boolean;
  function Commented(const Line: String): Boolean;
  begin
    Result := StartsStr(Prefix, TrimLeft(Line));
  end;
  // Position of the prefix after leading blanks, 0 if none.
  function PrefixColumn(const Line: String): Integer;
  begin
    Result := 1;
    while (Result <= Length(Line)) and (Line[Result] <= ' ') do Inc(Result);
    if Copy(Line, Result, Length(Prefix)) <> Prefix then Result := 0;
  end;
  procedure Shift(var P: TPoint; Line, Col, Delta: Integer);
  begin
    if (P.Y = Line) and (P.X > Col) then P.X := Max(Col, P.X + Delta);
  end;
begin
  if FText.ReadOnly then Exit;
  B := FText.BlockBegin;
  E := FText.BlockEnd;
  Had := FText.SelAvail;
  Prefix := '//';
  if IsPython then begin
    Prefix := '#';
    if Command = ccInline then Command := ccToggle;
  end;
  if Command = ccInline then begin
    if not Had then Exit;
    S := FText.SelText;
    FText.BeginUndoBlock;
    try
      X := 1;
      while (X <= Length(S)) and (S[X] in [#9, ' ']) do Inc(X);
      Y := Length(S);
      while (Y > 0) and (S[Y] in [#9, ' ']) do Dec(Y);
      if (Copy(S, X, 2) = '/*') and (Y - X >= 3) and (Copy(S, Y - 1, 2) = '*/') then begin
        S := Copy(S, 1, X - 1) + Copy(S, X + 2, Y - X - 3) + Copy(S, Y + 1, MaxInt);
        FText.SelText := S;
        if E.Y = B.Y then Dec(E.X, 4) else Dec(E.X, 2);
      end else begin
        FText.SelText := '/*' + S + '*/';
        if E.Y = B.Y then Inc(E.X, 4) else Inc(E.X, 2);
      end;
    finally FText.EndUndoBlock end;
    FText.BlockBegin := B;
    FText.BlockEnd := E;
    Exit;
  end;
  if Had then begin
    First := B.Y;
    Last := E.Y;
    if (E.X = 1) and (Last > First) then Dec(Last);
  end else begin
    First := FText.CaretY;
    Last := First;
    E := FText.LogicalCaretXY;
  end;
  if Command = ccToggle then begin
    Command := ccUncomment;
    for Y := First to Last do
      if not Commented(FText.Lines[Y - 1]) then begin Command := ccComment; Break end;
  end;
  FText.BeginUndoBlock;
  try
    for Y := First to Last do
      if Command = ccComment then begin
        FText.TextBetweenPoints[Classes.Point(1, Y), Classes.Point(1, Y)] := Prefix;
        Shift(B, Y, 1, Length(Prefix));
        Shift(E, Y, 1, Length(Prefix));
      end else begin
        X := PrefixColumn(FText.Lines[Y - 1]);
        if X = 0 then Continue;
        FText.TextBetweenPoints[Classes.Point(X, Y), Classes.Point(X + Length(Prefix), Y)] := '';
        Shift(B, Y, X, -Length(Prefix));
        Shift(E, Y, X, -Length(Prefix));
      end;
  finally FText.EndUndoBlock end;
  if Had then begin FText.BlockBegin := B; FText.BlockEnd := E end
  else FText.LogicalCaretXY := E;
end;
procedure TEditor.InsertTemplate(const Code: String);
var S: String; Line, Column: Integer; Start: TPoint; Marked: Boolean;
begin
  S := AdjustLineBreaks(Code, tlbsCRLF);
  Marked := TemplateCaret(S, Line, Column);
  Text.BeginUndoBlock;
  try
    if Text.SelAvail then Start := Text.BlockBegin else Start := Text.LogicalCaretXY;
    Text.SelText := S;
    if Marked then begin
      if Line = 0 then Column := Start.X + Column - 1;
      Text.LogicalCaretXY := Classes.Point(Column, Start.Y + Line);
    end else
      Text.LogicalCaretXY := Start;
    Text.BlockBegin := Text.LogicalCaretXY;
    Text.BlockEnd := Text.LogicalCaretXY;
  finally Text.EndUndoBlock end;
end;

procedure TEditor.MoveLines(Delta: Integer);
var First, Last, Y: Integer; B, E, C: TPoint; Had: Boolean; Moved: String; Parts: TStringList;
begin
  if FText.ReadOnly or (FText.Lines.Count = 0) then Exit;
  Had := FText.SelAvail;
  B := FText.BlockBegin;
  E := FText.BlockEnd;
  C := FText.LogicalCaretXY;
  if Had then begin
    First := B.Y;
    Last := E.Y;
    if (E.X = 1) and (Last > First) then Dec(Last);
  end else begin
    First := C.Y;
    Last := First;
  end;
  if ((Delta < 0) and (First <= 1)) or ((Delta > 0) and (Last >= FText.Lines.Count)) then Exit;
  Parts := TStringList.Create;
  try
    if Delta < 0 then begin
      for Y := First to Last do Parts.Add(FText.Lines[Y - 1]);
      Parts.Add(FText.Lines[First - 2]);
      Moved := Parts[0];
      for Y := 1 to Parts.Count - 1 do Moved := Moved + LineEnding + Parts[Y];
      FText.BeginUndoBlock;
      try
        FText.TextBetweenPoints[Classes.Point(1, First - 1),
          Classes.Point(Length(FText.Lines[Last - 1]) + 1, Last)] := Moved;
      finally FText.EndUndoBlock end;
    end else begin
      Parts.Add(FText.Lines[Last]);
      for Y := First to Last do Parts.Add(FText.Lines[Y - 1]);
      Moved := Parts[0];
      for Y := 1 to Parts.Count - 1 do Moved := Moved + LineEnding + Parts[Y];
      FText.BeginUndoBlock;
      try
        FText.TextBetweenPoints[Classes.Point(1, First),
          Classes.Point(Length(FText.Lines[Last]) + 1, Last + 1)] := Moved;
      finally FText.EndUndoBlock end;
    end;
  finally Parts.Free end;
  Inc(B.Y, Delta);
  Inc(E.Y, Delta);
  Inc(C.Y, Delta);
  // A selection that ended at the start of the next line now ends past the last line.
  if E.Y > FText.Lines.Count then E := Classes.Point(Length(FText.Lines[FText.Lines.Count - 1]) + 1, FText.Lines.Count);
  if C.Y > FText.Lines.Count then C := E;
  FText.LogicalCaretXY := C;
  if Had then begin
    FText.BlockBegin := B;
    FText.BlockEnd := E;
  end;
end;
procedure TEditor.Fold(Command: TFoldCommand);
const Commands: array[TFoldCommand] of TSynEditorCommand =
  (EcFoldLevel1, EcFoldLevel0, EcFoldCurrent, EcUnFoldCurrent);
begin
  ScanFolds(FText);
  FText.CommandProcessor(Commands[Command], #0, nil);
end;

procedure TEditor.KeepBuffer;
var Data: TBytes;
begin
  if FileExists(FName) then begin
    FMissingSeen := False;
    Data := TFile.ReadAllBytes(FName);
    if Length(Data) = 0 then FDeclinedHash := MD5Print(MD5String(''))
    else FDeclinedHash := MD5Print(MD5Buffer(Data[0], Length(Data)));
  end else FMissingSeen := True;
  FText.Modified := True;
  Changed(Self);
end;

function TEditor.EncodingName: String;
begin
  if FAnsi then Result := 'Windows-1252'
  else if FBom then Result := 'UTF-8 with BOM'
  else Result := 'UTF-8';
end;

function TEditor.LineEndingName: String;
begin
  if FEol = #13#10 then Result := 'CRLF'
  else if FEol = #10 then Result := 'LF'
  else if FEol = #13 then Result := 'CR'
  else Result := 'Unknown';
end;

function TEditor.BufferText: String;
var
  S: String;
  I, Size, P: Integer;
  procedure Append(const Value: String);
  begin
    if Value = '' then Exit;
    Move(Value[1], S[P], Length(Value));
    Inc(P, Length(Value));
  end;
begin
  Size := 0;
  for I := 0 to FText.Lines.Count - 1 do begin
    if I > 0 then Inc(Size, Length(FEol));
    Inc(Size, Length(FText.Lines[I]));
  end;
  SetLength(S, Size);
  P := 1;
  for I := 0 to FText.Lines.Count - 1 do begin
    if I > 0 then Append(FEol);
    Append(FText.Lines[I]);
  end;
  Result := S;
end;

procedure TEditor.Save(const Path: String);
var
  S, Data, Temp: String;
  Attempt: Integer;
  Reason: DWORD;
  Id: TGUID;
begin
  S := BufferText;
  Data := S;
  if FAnsi then begin
    Data := UTF8ToCP1252(S);
    if CP1252ToUTF8(Data) <> S then
      raise Exception.Create('This edit cannot be saved in Windows-1252 without losing characters.');
  end;
  if FBom then Data := #$EF#$BB#$BF + Data;
  CreateGUID(Id);
  Temp := Path + GUIDToString(Id) + '.tmp';
  try
    TFile.WriteAllText(Temp, Data);
    for Attempt := 0 to 5 do begin
      if MoveFileExW(PWideChar(UTF8Decode(Temp)), PWideChar(UTF8Decode(Path)),
        MOVEFILE_REPLACE_EXISTING or $8 {MOVEFILE_WRITE_THROUGH}) then Break;
      Reason := GetLastError;
      if (Attempt = 5) or not (Reason in [ERROR_SHARING_VIOLATION, ERROR_ACCESS_DENIED]) then
        raise EInOutError.CreateFmt('Could not save %s (%d): %s', [Path, Reason, SysErrorMessage(Reason)]);
      Sleep(20 * (Attempt + 1));
    end;
  finally
    if FileExists(Temp) then SysUtils.DeleteFile(Temp);
  end;
  FDiskHash := MD5Print(MD5String(Data));
  FDeclinedHash := '';
  FMissingSeen := False;
  FName := ExpandFileName(Path);
  SetPython(PythonFile(FName));
  Stamp;
  FText.Modified := False;
  Changed(Self);
end;

procedure TEditor.SetHighlightLine(Value: Boolean);
begin
  if not Value then FText.LineHighlightColor.Background := clNone;
end;

// Typing an opening bracket or quote inserts its partner after the caret when the next
// character is blank or a closer; typing a closer over the same closer steps past it.
procedure TEditor.MatchBrackets(Sender: TObject; AfterProcessing: Boolean; var Handled: Boolean;
  var Command: TSynEditorCommand; var AChar: TUtf8Char; Data, HandlerData: Pointer);
const
  Opening = '([{"''';
  Closing = ')]}"''';
var
  Line: String;
  Caret: TPoint;
  Next, Prev: Char;
  K: Integer;
begin
  if IsPython and not AfterProcessing and not Handled and (Command = ecChar) and
     (AChar = ':') and (eoAutoIndent in FText.Options) and not FText.ReadOnly and not FText.SelAvail then begin
    Caret := FText.LogicalCaretXY;
    Line := Copy(FText.Lines[Caret.Y - 1], 1, Caret.X - 1);
    if PythonClause(FText.Lines, Caret.Y - 1, Line, K) then begin
      FText.TextBetweenPoints[Classes.Point(1,Caret.Y), Caret] := Copy(Line, 1, K) + TrimLeft(Line) + ':';
      FText.LogicalCaretXY := Classes.Point(K + Length(TrimLeft(Line)) + 2, Caret.Y);
      Handled := True;
      Exit;
    end;
  end;
  if IsPython and not AfterProcessing and not Handled and (Command = ecLineBreak) and
     (eoAutoIndent in FText.Options) and not FText.ReadOnly and not FText.SelAvail then begin
    Caret := FText.LogicalCaretXY;
    Line := Copy(FText.Lines[Caret.Y - 1], 1, Caret.X - 1);
    FText.SelText := LineEnding + NextPythonIndent(Line, FText.TabWidth, eoTabsToSpaces in FText.Options);
    Handled := True;
    Exit;
  end;
  if not CloseBrackets or (Command <> ecChar) or (Length(AChar) <> 1) or FText.SelAvail then Exit;
  Caret := FText.LogicalCaretXY;
  if (Caret.Y < 1) or (Caret.Y > FText.Lines.Count) then Exit;
  Line := FText.Lines[Caret.Y - 1];
  if Caret.X <= Length(Line) then Next := Line[Caret.X] else Next := #0;
  if not AfterProcessing then begin
    if (Pos(AChar[1], Closing) > 0) and (Next = AChar[1]) then begin
      FText.LogicalCaretXY := Classes.Point(Caret.X + 1, Caret.Y);
      Handled := True;
    end;
    Exit;
  end;
  K := Pos(AChar[1], Opening);
  if K = 0 then Exit;
  if not ((Next = #0) or (Next in [' ', #9, ')', ']', '}', ';', ','])) then Exit;
  if K >= 4 then begin
    // A quote after a word character or backslash is a closing quote or an escape.
    if Caret.X > 2 then Prev := Line[Caret.X - 2] else Prev := ' ';
    if Prev in ['A'..'Z', 'a'..'z', '0'..'9', '_', '\'] then Exit;
  end;
  FText.TextBetweenPoints[Caret, Caret] := Closing[K];
  FText.LogicalCaretXY := Caret;
end;

procedure TEditor.SetTheme(Dark: Boolean);
begin
  SetScheme(14 + Ord(Dark));
end;

procedure TEditor.SetScheme(Index: Integer);
begin
  SetScheme(Index, Default(TTokenStyles));
end;

procedure TEditor.SetScheme(Index: Integer; const Tokens: TTokenStyles);
begin
  ApplyPalette(FText, FCpp.Cpp, Index, Tokens);
  if IsPython then FPython.Palette(FCpp.Cpp);
end;

function TEditor.LspCaret(out Line, Offset: Integer; Encoding: TLspEncoding = lpeUtf16): Boolean;
begin
  Line := FText.LogicalCaretXY.Y - 1;
  Result := (Line >= 0) and (Line < FText.Lines.Count) and
    TryLspOffset(FText.Lines[Line], FText.LogicalCaretXY.X, Offset, Encoding);
end;

function TEditor.SetLspCaret(Line, Offset: Integer; Encoding: TLspEncoding = lpeUtf16): Boolean;
var Col: Integer;
begin
  Result := (Line >= 0) and (Line < FText.Lines.Count) and
    TryEditorColumn(FText.Lines[Line], Offset, Col, Encoding);
  if Result then FText.LogicalCaretXY := Classes.Point(Col, Line + 1);
end;

end.
