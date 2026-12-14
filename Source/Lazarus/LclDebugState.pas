// SPDX-License-Identifier: GPL-2.0-or-later
// Debugger session state (breakpoints, watches, GDB command history) on disk.
// Projects keep it in the [Debugger] section of their .layout sidecar, never in the
// .dev; single files keep it in the IDE's config folder. Only that section is
// rewritten; every other line is kept (line endings follow the file's first one).
unit LclDebugState;

{$mode delphi}{$H+}

interface

uses Classes, SysUtils;

const
  DebugSection = 'Debugger';

// Key=Value lines of the [Debugger] section; empty when the file or section is missing
// or unreadable.
procedure ReadDebugSection(const FileName: String; Values: TStrings);
// Replace the keys starting with any of Prefixes by Values (Key=Value lines), keep the
// other keys of the section and the other lines of the file. Writes nothing when there was no
// file and there is nothing to store. Atomic.
procedure WriteDebugSection(const FileName: String; const Prefixes: array of String; Values: TStrings);
// The same for any section, such as the .layout's [Editors] and [Editor_N] (Delphi's editor
// layout: open units, caret, top line) and a single file's [Editor].
procedure ReadStateSection(const FileName, Section: String; Values: TStrings);
procedure WriteStateSection(const FileName, SectionName: String; const Prefixes: array of String; Values: TStrings);
// <config>\debug\<md5 of the lower-case full path>.ini
function StandaloneStateFile(const Config, Source: String): String;

implementation

uses Windows, MD5, StrUtils, FpcFiles;

function IsHeader(const Line: String; out Name: String): Boolean;
var S: String;
begin
  S := Trim(Line);
  Result := (Length(S) > 2) and (S[1] = '[') and (S[Length(S)] = ']');
  if Result then Name := Copy(S, 2, Length(S) - 2);
end;

procedure SplitText(const Text: String; Lines: TStrings);
begin
  Lines.Text := Text; // accepts CRLF, LF and CR
end;

procedure ReadDebugSection(const FileName: String; Values: TStrings);
begin
  ReadStateSection(FileName, DebugSection, Values);
end;

procedure WriteDebugSection(const FileName: String; const Prefixes: array of String; Values: TStrings);
begin
  WriteStateSection(FileName, DebugSection, Prefixes, Values);
end;

procedure ReadStateSection(const FileName, Section: String; Values: TStrings);
var L: TStringList; I: Integer; Inside: Boolean; Name: String;
begin
  Values.Clear;
  if not FileExists(FileName) then Exit;
  L := TStringList.Create;
  try
    try
      SplitText(TFile.ReadAllText(FileName), L);
    except
      Exit; // unreadable: behave as if there were no saved state
    end;
    Inside := False;
    for I := 0 to L.Count - 1 do
      if IsHeader(L[I], Name) then Inside := SameText(Name, Section)
      else if Inside and (Pos('=', L[I]) > 1) then Values.Add(L[I]);
  finally L.Free end;
end;

function HasPrefix(const Line: String; const Prefixes: array of String): Boolean;
var P: String;
begin
  for P in Prefixes do
    if StartsText(P, Line) then Exit(True);
  Result := False;
end;

procedure WriteStateSection(const FileName, SectionName: String; const Prefixes: array of String; Values: TStrings);
var
  L, Section: TStringList;
  I, Start, Stop: Integer;
  Name, Eol, Text, Temp, Old: String;
  Id: TGUID;
begin
  Old := '';
  if FileExists(FileName) then Old := TFile.ReadAllText(FileName)
  else if Values.Count = 0 then Exit;
  if Pos(#13#10, Old) > 0 then Eol := #13#10
  else if Pos(#10, Old) > 0 then Eol := #10
  else Eol := #13#10;
  L := TStringList.Create;
  Section := TStringList.Create;
  try
    SplitText(Old, L);
    Start := -1;
    Stop := L.Count;
    for I := 0 to L.Count - 1 do
      if IsHeader(L[I], Name) then begin
        if Start >= 0 then begin Stop := I; Break end;
        if SameText(Name, SectionName) then Start := I;
      end;
    if Start >= 0 then begin
      for I := Start + 1 to Stop - 1 do
        if (Trim(L[I]) <> '') and not HasPrefix(L[I], Prefixes) then Section.Add(L[I]);
      for I := Stop - 1 downto Start do L.Delete(I);
    end else Start := L.Count;
    Section.AddStrings(Values);
    if Section.Count > 0 then begin
      Section.Insert(0, '[' + SectionName + ']');
      if (Start > 0) and (Trim(L[Start - 1]) <> '') then Section.Insert(0, '');
      if Start < L.Count then Section.Add('');
      for I := Section.Count - 1 downto 0 do L.Insert(Start, Section[I]);
    end;
    Text := '';
    for I := 0 to L.Count - 1 do Text := Text + L[I] + Eol;
    if Text = Old then Exit;
    ForceDirectories(ExtractFileDir(FileName));
    CreateGUID(Id);
    Temp := FileName + GUIDToString(Id) + '.tmp';
    try
      TFile.WriteAllText(Temp, Text);
      if not MoveFileExW(PWideChar(UTF8Decode(Temp)), PWideChar(UTF8Decode(FileName)),
        MOVEFILE_REPLACE_EXISTING or $8) then RaiseLastOSError;
    finally
      if FileExists(Temp) then SysUtils.DeleteFile(Temp);
    end;
  finally
    Section.Free;
    L.Free;
  end;
end;

function StandaloneStateFile(const Config, Source: String): String;
begin
  Result := IncludeTrailingPathDelimiter(Config) + 'debug\' +
    MD5Print(MD5String(LowerCase(ExpandFileName(Source)))) + '.ini';
end;

end.
