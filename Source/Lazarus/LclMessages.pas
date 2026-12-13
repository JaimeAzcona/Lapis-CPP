// SPDX-License-Identifier: GPL-2.0-or-later
// LCL adaptation of Compiler.ProcessCMakeLine, ProcessOutput and OnCompEnd.
unit LclMessages;

{$mode delphi}{$H+}

interface

uses Classes, SysUtils, ComCtrls, Controls, RegExpr;

type
  TBuildMessages = class
  private
    FSheet: TTabSheet;
    FRows: TListView;
    FDiagnostics, FCMake, FInclude: TRegExpr;
    FErrors, FWarnings: Integer;
    procedure Follow(Sender: TObject);
    procedure KeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure Add(const Line, Col, Path, Kind, Text: String);
  public
    constructor Create(Pages: TPageControl);
    destructor Destroy; override;
    procedure Clear;
    procedure Parse(const Line, Root: String; Installing: Boolean);
    procedure Finish(Code: Cardinal; Cancelled: Boolean);
    // One line per message, columns separated by tabs (TProject.SaveToLog's formatted log).
    function AsText: String;
  end;

implementation

uses StrUtils, FpcFiles, LclMain, LCLType;

constructor TBuildMessages.Create(Pages: TPageControl);
  procedure Column(const Name: String; Size: Integer);
  begin
    with FRows.Columns.Add do begin
      Caption := Name;
      Width := Size;
    end;
  end;
begin
  inherited Create;
  FSheet := TTabSheet.Create(Pages);
  FSheet.PageControl := Pages;
  FRows := TListView.Create(FSheet);
  FRows.Parent := FSheet;
  FRows.Align := alClient;
  FRows.ViewStyle := vsReport;
  FRows.RowSelect := True;
  FRows.ReadOnly := True;
  Column('Line', 60);
  Column('Col', 52);
  Column('File', 302);
  Column('Message', 770);
  FRows.OnDblClick := Follow;
  FRows.OnKeyDown := KeyDown;
  Clear;
  FCMake := TRegExpr.Create('^CMake (Error|Warning)( \(dev\))? at (.+):([0-9]+) \((.*)\):?\s*$');
  FDiagnostics := TRegExpr.Create('^((.+?):([0-9]+)(:([0-9]+))?:\s+)?(fatal error|error|warning|info|note):\s+(.+)$');
  FInclude := TRegExpr.Create('^(In file included from |from )(.+?):([0-9]+)(:([0-9]+))?[,:]');
end;

destructor TBuildMessages.Destroy;
begin
  FDiagnostics.Free;
  FCMake.Free;
  FInclude.Free;
  inherited;
end;

procedure TBuildMessages.Clear;
begin
  FRows.Clear;
  FSheet.Caption := 'Compiler';
  FErrors := 0;
  FWarnings := 0;
end;

procedure TBuildMessages.Add(const Line, Col, Path, Kind, Text: String);
var S: String;
begin
  S := Kind;
  if S = 'fatal error' then S := 'error';
  if SameText(S, 'error') then Inc(FErrors)
  else if SameText(S, 'warning') then Inc(FWarnings);
  if S <> '' then S := '[' + UpCase(S[1]) + Copy(S, 2, MaxInt) + '] ';
  with FRows.Items.Add do begin
    Caption := Line;
    SubItems.Add(Col);
    SubItems.Add(Path);
    SubItems.Add(S + Text);
  end;
end;

procedure TBuildMessages.Parse(const Line, Root: String; Installing: Boolean);
var S, Path, Manifest: String; P: Integer;
  function FullPath(const Name: String): String;
  begin
    if Name = '' then Exit('');
    Result := ExpandFileName(TPath.Combine(Root, Name));
  end;
begin
  S := Trim(Line);
  if (S = '') or StartsStr('-- ', S) or StartsStr('FAILED: ', S) or
    StartsStr('ninja: ', S) or StartsStr('Change Dir: ', S) or (S[1] = '[') then Exit;
  Manifest := IncludeTrailingPathDelimiter(Root) + 'vcpkg.json';
  if FCMake.Exec(S) then begin
    Path := FullPath(FCMake.Match[3]);
    if FileExists(Manifest) and SameText(ExtractFileName(Path), 'vcpkg.cmake') then
      Add('', '', Manifest, 'error', 'vcpkg could not install the dependencies in vcpkg.json')
    else Add(FCMake.Match[4], '', Path, FCMake.Match[1],
      'CMake: ' + LowerCase(FCMake.Match[1]) + ' in ' + FCMake.Match[5] + ' (details in the Compile Log)');
    Exit;
  end;
  if StartsStr('CMake Error', S) then begin Add('', '', '', 'error', S); Exit end;
  if StartsStr('CMake Warning', S) then begin Add('', '', '', 'warning', S); Exit end;
  if FInclude.Exec(S) then begin
    Add(FInclude.Match[3], FInclude.Match[5], FullPath(FInclude.Match[2]), '', FInclude.Match[1] + FInclude.Match[2]);
    Exit;
  end;
  if Line[1] = ' ' then Exit;
  if FDiagnostics.Exec(S) and (FDiagnostics.Match[2] <> '') then begin
    Add(FDiagnostics.Match[3], FDiagnostics.Match[5], FullPath(FDiagnostics.Match[2]),
      FDiagnostics.Match[6], FDiagnostics.Match[7]);
    Exit;
  end;
  P := Pos('error: ', S);
  if (P > 0) and (Installing or FileExists(Manifest)) and
    ((P = 1) or (Pos('vcpkg', S) > 0) or (Pos('\ports\', S) > 0) or (Pos('/ports/', S) > 0)) then begin
    Add('', '', Manifest, 'error', 'vcpkg: ' + Copy(S, P + 7, MaxInt));
    Exit;
  end;
  if Installing then Exit;
  if FDiagnostics.Exec(S) then Add('', '', '', FDiagnostics.Match[6], FDiagnostics.Match[7])
  else if (Pos('undefined reference', S) <> 0) or (Pos('multiple definition', S) <> 0) or
          (Pos('ld.lld: error:', S) <> 0) then Add('', '', '', 'error', S);
end;

function TBuildMessages.AsText: String;
var I, J: Integer; S: String;
begin
  Result := '';
  for I := 0 to FRows.Items.Count - 1 do begin
    S := FRows.Items[I].Caption;
    for J := 0 to FRows.Items[I].SubItems.Count - 1 do S := S + #9 + FRows.Items[I].SubItems[J];
    Result := Result + S + LineEnding;
  end;
end;

procedure TBuildMessages.Finish(Code: Cardinal; Cancelled: Boolean);
begin
  if Cancelled then Exit;
  if (Code <> 0) and (FErrors = 0) then
    Add('', '', '', 'error', Format('The build command failed (exit code %d) without a recognised error message. See the Compile Log.', [Code]));
  FSheet.Caption := Format('Compiler (%d errors, %d warnings)', [FErrors, FWarnings]);
  if FErrors <> 0 then FSheet.PageControl.ActivePage := FSheet;
end;

procedure TBuildMessages.Follow(Sender: TObject);
var Path: String; Line, Col: Integer;
begin
  if FRows.Selected = nil then Exit;
  with FRows.Selected do begin
    Path := SubItems[1];
    Line := StrToIntDef(Caption, 1);
    Col := StrToIntDef(SubItems[0], 1);
  end;
  if not FileExists(Path) then Exit;
  MainForm.OpenFile(Path);
  if not MainForm.Editor.SetLspCaret(Line - 1, Col - 1) then MainForm.Editor.SetLspCaret(Line - 1, 0);
end;

procedure TBuildMessages.KeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
begin
  if Key = VK_RETURN then begin Key := 0; Follow(Sender) end;
end;

end.
