// SPDX-License-Identifier: GPL-2.0-or-later
unit LclFileProperties;

{$mode delphi}{$H+}

interface

uses Classes, SysUtils, Forms, Controls, StdCtrls, LclEditor;

function FilePropertyText(Editor: TEditor): String;
procedure ShowFileProperties(Editor: TEditor);

implementation

uses Windows;

function FilePropertyText(Editor: TEditor): String;
var Info: TWin32FileAttributeData; Ext, Name, Disk: String;
  function DateText(const FT: TFileTime): String;
  var Local: TFileTime; ST: TSystemTime;
  begin
    if not FileTimeToLocalFileTime(FT, Local) or not FileTimeToSystemTime(Local, ST) then Exit('Unavailable');
    Result := FormatDateTime('yyyy-mm-dd hh:nn:ss', SystemTimeToDateTime(ST));
  end;
begin
  if Editor = nil then Exit('No active file.');
  Name := Editor.FileName;
  if Name = '' then begin
    Name := 'Untitled';
    Disk := 'Not saved';
    Ext := '';
  end else begin
    Ext := ExtractFileExt(Name);
    Disk := 'Unavailable';
  end;
  Result := 'Name: ' + ExtractFileName(Name) + LineEnding +
    'Path: ' + Name + LineEnding;
  if Ext = '' then Ext := 'No extension';
  Result := Result + 'Type: ' + Ext + LineEnding;
  if (Editor.FileName <> '') and GetFileAttributesExW(PWideChar(UTF8Decode(Editor.FileName)),
    GetFileExInfoStandard, @Info) then begin
    Result := Result + 'Size: ' + IntToStr((Int64(Info.nFileSizeHigh) shl 32) or Info.nFileSizeLow) + ' bytes' + LineEnding +
      'Created: ' + DateText(Info.ftCreationTime) + LineEnding +
      'Modified on disk: ' + DateText(Info.ftLastWriteTime) + LineEnding;
    if (Info.dwFileAttributes and FILE_ATTRIBUTE_READONLY) <> 0 then Disk := 'Read-only'
    else Disk := 'Writable';
  end;
  Result := Result + 'Disk status: ' + Disk + LineEnding +
    'Encoding: ' + Editor.EncodingName + LineEnding +
    'Line endings: ' + Editor.LineEndingName + LineEnding;
  if Editor.Text.Modified then Result := Result + 'Buffer: Unsaved changes'
  else if Editor.FileName = '' then Result := Result + 'Buffer: Untitled'
  else Result := Result + 'Buffer: No unsaved changes';
end;

procedure ShowFileProperties(Editor: TEditor);
var D: TForm; M: TMemo; B: TButton;
begin
  D := TForm.CreateNew(Application.MainForm);
  try
    D.Caption := 'File Properties';
    D.Position := poOwnerFormCenter;
    D.BorderStyle := bsDialog;
    D.ClientWidth := 600;
    D.ClientHeight := 300;
    M := TMemo.Create(D);
    M.Parent := D;
    M.SetBounds(12, 12, 576, 234);
    M.ReadOnly := True;
    M.WordWrap := False;
    M.ScrollBars := ssAutoBoth;
    M.Text := FilePropertyText(Editor);
    B := TButton.Create(D);
    B.Parent := D;
    B.SetBounds(486, 256, 102, 32);
    B.Caption := 'Close';
    B.Default := True;
    B.Cancel := True;
    B.ModalResult := mrOk;
    D.ShowModal;
  finally D.Free end;
end;

end.
