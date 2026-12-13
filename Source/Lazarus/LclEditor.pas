// SPDX-License-Identifier: GPL-2.0-or-later
// LCL implementation of the document boundary in Editor.pas.
unit LclEditor;

{$mode delphi}{$H+}

interface

uses Classes, SysUtils, Controls, ComCtrls, Graphics, SynEdit, SynEditTypes, SynEditKeyCmds, LCLType, SynHighlighterCpp;

type
  TEditor = class(TTabSheet)
  private
    FName, FEol, FDiskHash: String;
    FBom, FAnsi: Boolean;
    FText: TSynEdit;
    FCpp: TSynCppSyn;
    procedure Changed(Sender: TObject);
    procedure MatchBrackets(Sender: TObject; AfterProcessing: Boolean; var Handled: Boolean;
      var Command: TSynEditorCommand; var AChar: TUtf8Char; Data, HandlerData: Pointer);
    procedure SetHighlightLine(Value: Boolean);
  public
    // Editor Options > 'Insert matching brackets and quotes' (TEditor.EditorKeyPress in Delphi).
    CloseBrackets: Boolean;
    OnEdit: TNotifyEvent;
    constructor Create(AOwner: TComponent); override;
    procedure OpenFile(const Path: String);
    function BufferText: String;
    function ChangedOnDisk: Boolean;
    procedure Save(const Path: String);
    procedure SetTheme(Dark: Boolean);
    procedure SetScheme(Index: Integer);
    function LspCaret(out Line, Offset: Integer): Boolean;
    function SetLspCaret(Line, Offset: Integer): Boolean;
    property FileName: String read FName;
    property Text: TSynEdit read FText;
    // Assign after SetScheme: the scheme sets the highlight color.
    property HighlightLine: Boolean write SetHighlightLine;
  end;

implementation

uses Windows, FpcFiles, EditorPositions, LConvEncoding, MD5, LclPalette;

constructor TEditor.Create(AOwner: TComponent);
begin
  inherited;
  FEol := #13#10;
  FText := TSynEdit.Create(Self);
  FText.Parent := Self;
  FText.Align := alClient;
  FText.Font.Name := 'Consolas';
  FText.Font.Size := 11;
  FCpp := TSynCppSyn.Create(Self);
  FText.Highlighter := FCpp;
  // Start with one editable, empty line, the same as opening a zero-byte file.
  FText.Text := FEol;
  FText.ClearUndo;
  FText.Modified := False;
  FText.OnChange := Changed;
  FText.RegisterCommandHandler(MatchBrackets, nil, [hcfPreExec, hcfPostExec]);
  Changed(Self);
end;

procedure TEditor.Changed(Sender: TObject);
begin
  if FName = '' then Caption := 'Untitled.cpp' else Caption := ExtractFileName(FName);
  if FText.Modified then Caption := Caption + ' *';
  if Assigned(OnEdit) and (FName <> '') then OnEdit(Self);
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
  if Pos(#0, S) <> 0 then raise Exception.Create('Binary or UTF-16 file. Cannot open safely.');
  Hash := MD5Print(MD5String(S));
  Bom := Copy(S, 1, 3) = #$EF#$BB#$BF;
  if Bom then Delete(S, 1, 3);
  Ansi := not TryLspOffset(S, Length(S) + 1, Offset);
  if Ansi then begin
    if Bom then raise Exception.Create('Invalid UTF-8 after byte order mark');
    S := CP1252ToUTF8(S);
  end;
  FDiskHash := Hash;
  FBom := Bom;
  FAnsi := Ansi;
  if Pos(#13#10, S) > 0 then FEol := #13#10
  else if Pos(#10, S) > 0 then FEol := #10
  else if Pos(#13, S) > 0 then FEol := #13;
  FName := ExpandFileName(Path);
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
  FName := ExpandFileName(Path);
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
  ApplyPalette(FText, FCpp, Index);
end;

function TEditor.LspCaret(out Line, Offset: Integer): Boolean;
begin
  Line := FText.LogicalCaretXY.Y - 1;
  Result := (Line >= 0) and (Line < FText.Lines.Count) and
    TryLspOffset(FText.Lines[Line], FText.LogicalCaretXY.X, Offset);
end;

function TEditor.SetLspCaret(Line, Offset: Integer): Boolean;
var Col: Integer;
begin
  Result := (Line >= 0) and (Line < FText.Lines.Count) and
    TryEditorColumn(FText.Lines[Line], Offset, Col);
  if Result then FText.LogicalCaretXY := Classes.Point(Col, Line + 1);
end;

end.
