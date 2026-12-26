// SPDX-License-Identifier: GPL-2.0-or-later
unit FpcFiles;

{$mode delphi}{$H+}

interface

uses SysUtils, Classes;

type
  TFile = class
    class function SettingsTempName(const Path: String): String; static;
    class function ReadAllBytes(const Path: String): TBytes; static;
    class procedure WriteNew(const Path: String; const Data: RawByteString); static;
    class procedure WriteAllBytes(const Path: String; const Data: TBytes); static;
    class function ReadAllText(const Path: String; Encoding: TEncoding = nil): String; static;
    class function ReadAllLines(const Path: String; Encoding: TEncoding): TArray<String>; static;
    class procedure WriteAllText(const Path, Text: String; Encoding: TEncoding = nil); static;
  end;

  TPath = class
    class function Combine(const Dir, Name: String): String; static;
    class function IsPathRooted(const Name: String): Boolean; static;
  end;

  TDirectory = class
    class function GetFiles(const Dir: String; const Mask: String = '*'): TArray<String>; static;
    class function GetDirectories(const Dir: String): TArray<String>; static;
  end;

function StringArray(List: TStrings): TArray<String>;

implementation

uses Windows;

function StringArray(List: TStrings): TArray<String>;
var I: Integer;
begin
  Result := nil;
  SetLength(Result, List.Count);
  for I := 0 to List.Count - 1 do Result[I] := List[I];
end;

class function TFile.SettingsTempName(const Path: String): String;
var ID: TGUID;
begin
  // CopyFileW would create a read-only copy which the writer could neither
  // update nor delete. Reject the target before creating a staging file.
  if FileExists(Path) and ((FileGetAttr(Path) and faReadOnly) <> 0) then
    raise EOSError.CreateFmt('Cannot update read-only settings file: %s', [Path]);
  ForceDirectories(ExtractFileDir(Path));
  CreateGUID(ID);
  Result := Path + GUIDToString(ID) + '.tmp';
end;

class function TFile.ReadAllBytes(const Path: String): TBytes;
var Stream: TFileStream;
begin
  Result := nil;
  Stream := TFileStream.Create(Path, fmOpenRead or fmShareDenyWrite);
  try
    SetLength(Result, Stream.Size);
    if Length(Result) > 0 then Stream.ReadBuffer(Result[0], Length(Result));
  finally Stream.Free end;
end;

class procedure TFile.WriteNew(const Path: String; const Data: RawByteString);
var H: THandle; Written: DWORD;
begin
  H := CreateFileW(PWideChar(UTF8Decode(Path)), GENERIC_WRITE, 0, nil, CREATE_NEW,
    FILE_ATTRIBUTE_NORMAL, 0);
  if H = INVALID_HANDLE_VALUE then RaiseLastOSError;
  try
    try
      if Length(Data) > 0 then begin
        if not WriteFile(H, Data[1], Length(Data), Written, nil) then RaiseLastOSError;
        if Written <> DWORD(Length(Data)) then raise EWriteError.Create('Incomplete write to ' + Path);
      end;
    finally CloseHandle(H) end;
  except
    // CREATE_NEW succeeded, but this unit is not in the caller's rollback list yet.
    SysUtils.DeleteFile(Path);
    raise;
  end;
end;

class procedure TFile.WriteAllBytes(const Path: String; const Data: TBytes);
var Stream: TFileStream;
begin
  Stream := TFileStream.Create(Path, fmCreate);
  try
    if Length(Data) > 0 then Stream.WriteBuffer(Data[0], Length(Data));
  finally Stream.Free end;
end;

procedure RequireUTF8(Encoding: TEncoding);
begin
  if Assigned(Encoding) and (Encoding <> TEncoding.UTF8) then
    raise EEncodingError.Create('Expected UTF-8 for project metadata');
end;

class function TFile.ReadAllText(const Path: String; Encoding: TEncoding): String;
var B: TBytes;
begin
  RequireUTF8(Encoding);
  B := ReadAllBytes(Path);
  SetLength(Result, Length(B));
  if Length(B) > 0 then Move(B[0], Result[1], Length(B));
  if Copy(Result, 1, 3) = #$EF#$BB#$BF then Delete(Result, 1, 3);
end;

class procedure TFile.WriteAllText(const Path, Text: String; Encoding: TEncoding);
begin
  RequireUTF8(Encoding);
  WriteAllBytes(Path, BytesOf(Text));
end;

class function TFile.ReadAllLines(const Path: String; Encoding: TEncoding): TArray<String>;
var Lines: TStringList;
begin
  Lines := TStringList.Create;
  try
    Lines.Text := ReadAllText(Path, Encoding);
    Result := StringArray(Lines);
  finally Lines.Free end;
end;

class function TPath.Combine(const Dir, Name: String): String;
begin
  if (Dir = '') or IsPathRooted(Name) then Exit(Name);
  Result := IncludeTrailingPathDelimiter(Dir) + Name;
end;

class function TPath.IsPathRooted(const Name: String): Boolean;
begin
  Result := (Name <> '') and ((Name[1] in ['\', '/']) or (ExtractFileDrive(Name) <> ''));
end;

function Entries(const Dir, Mask: String; Folders: Boolean): TArray<String>;
var
  List: TStringList;
  SR: TSearchRec;
  Base: String;
begin
  Base := IncludeTrailingPathDelimiter(Dir);
  List := TStringList.Create;
  try
    if FindFirst(Base + Mask, faAnyFile, SR) = 0 then
      try
        repeat
          if ((SR.Attr and faDirectory <> 0) = Folders) and
             (SR.Name <> '.') and (SR.Name <> '..') then List.Add(Base + SR.Name);
        until FindNext(SR) <> 0;
      finally SysUtils.FindClose(SR) end;
    List.Sort;
    Result := StringArray(List);
  finally List.Free end;
end;

class function TDirectory.GetFiles(const Dir, Mask: String): TArray<String>;
begin
  Result := Entries(Dir, Mask, False);
end;

class function TDirectory.GetDirectories(const Dir: String): TArray<String>;
begin
  Result := Entries(Dir, '*', True);
end;

end.
