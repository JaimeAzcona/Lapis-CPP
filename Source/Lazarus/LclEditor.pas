// SPDX-License-Identifier: GPL-2.0-or-later
// LCL implementation of the document boundary in Editor.pas.
unit LclEditor;

{$mode delphi}{$H+}

interface

uses Classes, SysUtils, Controls, ComCtrls, Graphics, SynEdit, SynHighlighterCpp;

type
  TEditor = class(TTabSheet)
  private
    FName, FEol, FDiskHash: String;
    FBom, FAnsi: Boolean;
    FText: TSynEdit;
    FCpp: TSynCppSyn;
    procedure Changed(Sender: TObject);
  public
    OnEdit: TNotifyEvent;
    constructor Create(AOwner: TComponent); override;
    procedure OpenFile(const Path: String);
    function BufferText: String;
    function ChangedOnDisk: Boolean;
    procedure Save(const Path: String);
    procedure SetTheme(Dark: Boolean);
    function LspCaret(out Line, Offset: Integer): Boolean;
    function SetLspCaret(Line, Offset: Integer): Boolean;
    property FileName: String read FName;
    property Text: TSynEdit read FText;
  end;

implementation

uses Windows, FpcFiles, EditorPositions, LConvEncoding, MD5;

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

procedure TEditor.SetTheme(Dark: Boolean);
begin
  // Palette from DefaultFiles.rc, entries 14001..14022 and 15001..15022.
  if Dark then begin
    FText.Color := $002E1A0F;
    FText.Font.Color := $00EBDED6;
    FText.LineHighlightColor.Background := $003D2416;
    FCpp.KeyAttri.Foreground := $00FF9D5C;
    FCpp.CommentAttri.Foreground := $009E7F6A;
    FCpp.StringAttri.Foreground := $00A7D6A5;
    FCpp.NumberAttri.Foreground := $0080B8F2;
    FCpp.DirecAttri.Foreground := $00FFAA82;
  end else begin
    FText.Color := clWhite;
    FText.Font.Color := $0033241B;
    FText.LineHighlightColor.Background := $00F7F2EF;
    FCpp.KeyAttri.Foreground := $00913D0B;
    FCpp.CommentAttri.Foreground := $00907A6B;
    FCpp.StringAttri.Foreground := $003E7B0F;
    FCpp.NumberAttri.Foreground := $00005AB3;
    FCpp.DirecAttri.Foreground := $00BA520F;
  end;
  FText.Gutter.Color := FText.LineHighlightColor.Background;
  FCpp.KeyAttri.Style := [fsBold];
  FCpp.CommentAttri.Style := [fsItalic];
  FCpp.IdentifierAttri.Foreground := FText.Font.Color;
  FCpp.SymbolAttri.Foreground := FText.Font.Color;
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
