{
    This file is part of Lapis++, a modernization of Embarcadero Dev-C++.

    Lapis++ is free software; you can redistribute it and/or modify
    it under the terms of the GNU General Public License as published by
    the Free Software Foundation; either version 2 of the License, or
    (at your option) any later version.

    This program is distributed in the hope that it will be useful,
    but WITHOUT ANY WARRANTY; without even the implied warranty of
    MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
    GNU General Public License for more details.
}

// Lapis++: Find in Files over a folder, on a worker thread. Walks the folder (skipping folders whose
// name starts with '.', such as .git, and links), reads every file that matches the masks and is not
// binary, and sends the matches to the Find results list in batches. Starting a new search, or
// closing the IDE, cancels the running one. Only finds; nothing is written.
unit FolderSearch;
{$IFDEF FPC}{$mode delphi}{$H+}{$ENDIF}

interface

uses
  Windows, SysUtils, Classes;

type
  TFolderSearchOptions = record
    Folder: String;
    Masks: String; // ';'-separated, such as *.cpp;*.h
    Text: String;
    MatchCase: boolean;
    WholeWord: boolean;
    // When set, these files are searched instead of the Folder (no masks): the open files or a
    // project's units. Texts[I] holds the editor's text of Files[I] when it is open (it may be
    // unsaved); a file without one is read from disk.
    Files: TArray<String>;
    Texts: TArray<String>;
    HasText: TArray<boolean>;
  end;

  TFolderSearchHit = record
    FileName: String;
    Line, Col: integer; // 1-based, Col in characters
    LineText: String;
  end;

{$IFDEF FPC}
  TSearchBatch = procedure(const Hits: TArray<TFolderSearchHit>; Final: Boolean;
    Total, Files: Integer; const Note: String) of object;
var
  OnSearchBatch: TSearchBatch;
{$ENDIF}

const
  FOLDER_SEARCH_MAX_HITS = 20000;
  FOLDER_SEARCH_MAX_FILE = 32 * 1024 * 1024;
  DEFAULT_SEARCH_MASKS = '*.c;*.cc;*.cpp;*.cxx;*.c++;*.h;*.hh;*.hpp;*.hxx;*.inl;*.ipp;*.rc;*.txt;*.cmake;*.json;*.md';

// Starts a search (cancelling one still running); results go to MainForm.FindOutput
procedure StartFolderSearch(const Options: TFolderSearchOptions);
procedure CancelFolderSearch;
// The user's Stop: cancels the running search and says so in the Find results caption
procedure StopFolderSearch;
function FolderSearchRunning: boolean;

// For tests and reuse: the columns (1-based) where Needle occurs in Line under the options
function FindInLine(const Line, Needle: String; MatchCase, WholeWord: boolean): TArray<integer>;

implementation

uses
  {$IFDEF FPC}
  Masks, Character, Generics.Collections, StrUtils, LConvEncoding;
  {$ELSE}
  System.Masks, System.Character, System.Generics.Collections, StrUtils, MultiLangSupport, main;
  {$ENDIF}

type
  TFolderSearchThread = class(TThread)
  private
    fOpt: TFolderSearchOptions;
    fGeneration: integer;
    fMasks: TArray<String>;
    fNeedle: String;
    fBatch: TList<TFolderSearchHit>;
    fLastFlush: Cardinal;
    fHits, fFiles: integer;
    {$IFDEF FPC}
    fFinal: Boolean;
    fNote: String;
    procedure Deliver;
    {$ENDIF}
    procedure Flush(Final: boolean; const Note: String);
    procedure SearchFile(const FileName: String);
    procedure SearchText(const FileName, Text: String);
    procedure Walk(const Dir: String);
    function Cancelled: boolean;
  protected
    procedure Execute; override;
  public
    constructor Create(const Opt: TFolderSearchOptions; Generation: integer);
    destructor Destroy; override;
  end;

var
  SearchGeneration: integer = 0;
  ActiveThreads: integer = 0;

function FolderSearchRunning: boolean;
begin
  Result := ActiveThreads > 0;
end;

{$IFDEF FPC}
function IsWordChar(C: WideChar): boolean;
{$ELSE}
function IsWordChar(C: Char): boolean;
{$ENDIF}
begin
  Result := TCharacter.IsLetterOrDigit(C) or (C = '_');
end;

function FindInLine(const Line, Needle: String; MatchCase, WholeWord: boolean): TArray<integer>;
var
  Hay, Ndl: {$IFDEF FPC}UnicodeString{$ELSE}String{$ENDIF};
  P: integer;
begin
  Result := nil;
  if (Needle = '') or (Length(Needle) > Length(Line)) then
    Exit;
  {$IFDEF FPC}
  // Search and report columns in UTF-16, as in the original Delphi editor.
  Hay := UTF8Decode(Line);
  Ndl := UTF8Decode(Needle);
  if not MatchCase then begin
    CharLowerBuffW(PWideChar(Hay), Length(Hay));
    CharLowerBuffW(PWideChar(Ndl), Length(Ndl));
  end;
  P := System.Pos(Ndl, Hay);
  {$ELSE}
  if MatchCase then begin
    Hay := Line;
    Ndl := Needle;
  end else begin
    // CharLower keeps the length, so positions stay valid
    Hay := AnsiLowerCase(Line);
    Ndl := AnsiLowerCase(Needle);
  end;
  P := PosEx(Ndl, Hay, 1);
  {$ENDIF}
  while P > 0 do begin
    if not WholeWord or
      (((P = 1) or not IsWordChar(Hay[P - 1]) or not IsWordChar(Ndl[1])) and
       ((P + Length(Ndl) > Length(Hay)) or not IsWordChar(Hay[P + Length(Ndl)]) or not IsWordChar(Ndl[Length(Ndl)]))) then
      Result := Result + [P];
    {$IFDEF FPC}
    P := System.Pos(Ndl, Hay, P + Length(Ndl));
    {$ELSE}
    P := PosEx(Ndl, Hay, P + Length(Ndl));
    {$ENDIF}
  end;
end;

// File bytes as text: BOM if present, else UTF-8 when valid, else the ANSI code page.
// False for files that look binary (a zero byte in the first 8000 bytes, without a UTF-16 BOM).
function DecodeText(const B: TBytes; out Text: String): boolean;
var
  Enc: TEncoding;
  Skip, I, N: integer;
begin
  Result := False;
  Enc := nil;
  Skip := TEncoding.GetBufferEncoding(B, Enc, nil);
  if (Skip = 0) then begin
    N := Length(B);
    if N > 8000 then
      N := 8000;
    for I := 0 to N - 1 do
      if B[I] = 0 then
        Exit;
    if (Length(B) = 0) or
      (MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, PAnsiChar(@B[0]), Length(B), nil, 0) > 0) then
      Enc := TEncoding.UTF8
    else
      {$IFDEF FPC}
      begin
        SetString(Text, PAnsiChar(@B[0]), Length(B));
        Text := CP1252ToUTF8(Text);
        Exit(True);
      end;
      {$ELSE}
      Enc := TEncoding.Default;
      {$ENDIF}
  end;
  {$IFDEF FPC}
  Text := UTF8Encode(Enc.GetString(B, Skip, Length(B) - Skip));
  {$ELSE}
  Text := Enc.GetString(B, Skip, Length(B) - Skip);
  {$ENDIF}
  Result := True;
end;

{ TFolderSearchThread }

function TFolderSearchThread.Cancelled: boolean;
begin
  Result := Terminated or (fGeneration <> SearchGeneration);
end;

constructor TFolderSearchThread.Create(const Opt: TFolderSearchOptions; Generation: integer);
var
  M: String;
begin
  {$IFDEF FPC}inherited Create(True);{$ENDIF}
  fOpt := Opt;
  fGeneration := Generation;
  fNeedle := Opt.Text;
  for M in Opt.Masks.Split([';', ',']) do
    if Trim(M) <> '' then
      fMasks := fMasks + [Trim(M)];
  if Length(fMasks) = 0 then
    fMasks := ['*'];
  fBatch := TList<TFolderSearchHit>.Create;
  FreeOnTerminate := True;
  InterlockedIncrement(ActiveThreads);
  {$IFDEF FPC}Start;{$ELSE}inherited Create(False);{$ENDIF}
end;

destructor TFolderSearchThread.Destroy;
begin
  fBatch.Free;
  InterlockedDecrement(ActiveThreads);
  inherited;
end;

{$IFDEF FPC}
procedure TFolderSearchThread.Deliver;
begin
  if not Cancelled and Assigned(OnSearchBatch) then
    OnSearchBatch(fBatch.ToArray, fFinal, fHits, fFiles, fNote);
end;
{$ELSE}
function MakeBatchProc(Generation: integer; const Hits: TArray<TFolderSearchHit>; const Needle: String;
  Final: boolean; Total, Files: integer; const Note: String): TThreadProcedure;
begin
  Result :=
    procedure
    var
      H: TFolderSearchHit;
      Caption: String;
    begin
      if (Generation <> SearchGeneration) or not Assigned(MainForm) then
        Exit; // cancelled or superseded
      MainForm.FindOutput.Items.BeginUpdate;
      try
        for H in Hits do
          MainForm.AddFindOutputItem(IntToStr(H.Line), IntToStr(H.Col), H.FileName, H.LineText, Needle);
      finally
        MainForm.FindOutput.Items.EndUpdate;
      end;
      Caption := Lang[ID_SHEET_FIND] + ' (' + IntToStr(Total);
      if Final then begin
        Caption := Caption + ')';
        MainForm.SetStatusbarMessage(Format('Find in files: %d match(es) in %d file(s) searched.%s',
          [Total, Files, Note]));
      end else
        Caption := Caption + ', searching...)';
      MainForm.FindSheet.Caption := Caption;
    end;
end;

{$ENDIF}

procedure TFolderSearchThread.Flush(Final: boolean; const Note: String);
begin
  if not Final and (fBatch.Count = 0) then
    Exit;
  {$IFDEF FPC}
  fFinal := Final;
  fNote := Note;
  Synchronize(Deliver);
  {$ELSE}
  TThread.Queue(nil, MakeBatchProc(fGeneration, fBatch.ToArray, fNeedle, Final, fHits, fFiles, Note));
  {$ENDIF}
  fBatch.Clear;
  fLastFlush := GetTickCount;
end;

procedure TFolderSearchThread.SearchFile(const FileName: String);
var
  B: TBytes;
  Text: String;
  F: TFileStream;
begin
  try
    F := TFileStream.Create(FileName, fmOpenRead or fmShareDenyNone);
    try
      if F.Size > FOLDER_SEARCH_MAX_FILE then
        Exit;
      SetLength(B, F.Size);
      if Length(B) > 0 then
        F.ReadBuffer(B[0], Length(B));
    finally
      F.Free;
    end;
  except
    Exit; // locked or vanished: skip it
  end;
  if not DecodeText(B, Text) then
    Exit;
  SearchText(FileName, Text);
end;

procedure TFolderSearchThread.SearchText(const FileName, Text: String);
var
  Lines: TArray<String>;
  I: integer;
  Col: integer;
  H: TFolderSearchHit;
begin
  Inc(fFiles);
  Lines := Text.Split([#10]);
  for I := 0 to High(Lines) do begin
    if Cancelled or (fHits >= FOLDER_SEARCH_MAX_HITS) then
      Exit;
    if (Lines[I] <> '') and (Lines[I][Length(Lines[I])] = #13) then
      SetLength(Lines[I], Length(Lines[I]) - 1);
    for Col in FindInLine(Lines[I], fNeedle, fOpt.MatchCase, fOpt.WholeWord) do begin
      H.FileName := FileName;
      H.Line := I + 1;
      H.Col := Col;
      H.LineText := Lines[I];
      fBatch.Add(H);
      Inc(fHits);
      {$IFDEF FPC}if fHits >= FOLDER_SEARCH_MAX_HITS then Break;{$ENDIF}
    end;
  end;
  if (fBatch.Count >= 200) or ((fBatch.Count > 0) and (GetTickCount - fLastFlush > 150)) then
    Flush(False, '');
end;

procedure TFolderSearchThread.Walk(const Dir: String);
var
  SR: TSearchRec;
  M: String;
  Subdirs: TArray<String>;
  S: String;
begin
  Subdirs := nil;
  if FindFirst(IncludeTrailingPathDelimiter(Dir) + '*', faAnyFile, SR) = 0 then
    try
      repeat
        if Cancelled or (fHits >= FOLDER_SEARCH_MAX_HITS) then
          Exit;
        if (SR.Name = '.') or (SR.Name = '..') then
          Continue;
        if (SR.Attr and faSymLink) <> 0 then
          Continue; // junctions and links can loop
        if (SR.Attr and faDirectory) <> 0 then begin
          if not StartsStr('.', SR.Name) then
            Subdirs := Subdirs + [IncludeTrailingPathDelimiter(Dir) + SR.Name];
        end else
          for M in fMasks do
            if MatchesMask(SR.Name, M) then begin
              SearchFile(IncludeTrailingPathDelimiter(Dir) + SR.Name);
              Break;
            end;
      until FindNext(SR) <> 0;
    finally
      FindClose(SR);
    end;
  for S in Subdirs do
    Walk(S);
end;

procedure TFolderSearchThread.Execute;
var
  I: integer;
begin
  fLastFlush := GetTickCount;
  try
    if Length(fOpt.Files) > 0 then begin
      for I := 0 to High(fOpt.Files) do begin
        if Cancelled or (fHits >= FOLDER_SEARCH_MAX_HITS) then
          Break;
        if (I <= High(fOpt.HasText)) and fOpt.HasText[I] then
          SearchText(fOpt.Files[I], fOpt.Texts[I])
        else if FileExists(fOpt.Files[I]) then
          SearchFile(fOpt.Files[I]);
      end;
    end else
      Walk(ExcludeTrailingPathDelimiter(fOpt.Folder));
  except
    on E: Exception do begin
      Flush(True, ' Stopped: ' + E.Message);
      Exit;
    end;
  end;
  if Cancelled then
    Exit;
  if fHits >= FOLDER_SEARCH_MAX_HITS then
    Flush(True, Format(' Stopped after %d matches.', [FOLDER_SEARCH_MAX_HITS]))
  else
    Flush(True, '');
end;

procedure CancelFolderSearch;
begin
  // a running thread sees the new generation, stops and frees itself; its queued batches are ignored
  InterlockedIncrement(SearchGeneration);
end;

procedure StopFolderSearch;
var
  N: integer;
begin
  if not FolderSearchRunning then
    Exit;
  CancelFolderSearch;
  {$IFNDEF FPC}
  N := MainForm.FindOutput.Items.Count;
  MainForm.FindSheet.Caption := Lang[ID_SHEET_FIND] + ' (' + IntToStr(N) + ', stopped)';
  MainForm.SetStatusbarMessage(Format('Find in files: stopped; %d match(es) found before stopping.', [N]));
  {$ENDIF}
end;

procedure StartFolderSearch(const Options: TFolderSearchOptions);
begin
  CancelFolderSearch;
  TFolderSearchThread.Create(Options, SearchGeneration);
end;

end.
