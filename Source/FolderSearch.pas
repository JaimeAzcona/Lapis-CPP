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
  end;

  TFolderSearchHit = record
    FileName: String;
    Line, Col: integer; // 1-based, Col in characters
    LineText: String;
  end;

const
  FOLDER_SEARCH_MAX_HITS = 20000;
  FOLDER_SEARCH_MAX_FILE = 32 * 1024 * 1024;
  DEFAULT_SEARCH_MASKS = '*.c;*.cc;*.cpp;*.cxx;*.c++;*.h;*.hh;*.hpp;*.hxx;*.inl;*.ipp;*.rc;*.txt;*.cmake;*.json;*.md';

// Starts a search (cancelling one still running); results go to MainForm.FindOutput
procedure StartFolderSearch(const Options: TFolderSearchOptions);
procedure CancelFolderSearch;
function FolderSearchRunning: boolean;

// For tests and reuse: the columns (1-based) where Needle occurs in Line under the options
function FindInLine(const Line, Needle: String; MatchCase, WholeWord: boolean): TArray<integer>;

implementation

uses
  System.Masks, System.Character, System.Generics.Collections, StrUtils, MultiLangSupport, main;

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
    procedure Flush(Final: boolean; const Note: String);
    procedure SearchFile(const FileName: String);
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

function IsWordChar(C: Char): boolean;
begin
  Result := C.IsLetterOrDigit or (C = '_');
end;

function FindInLine(const Line, Needle: String; MatchCase, WholeWord: boolean): TArray<integer>;
var
  Hay, Ndl: String;
  P: integer;
begin
  Result := nil;
  if (Needle = '') or (Length(Needle) > Length(Line)) then
    Exit;
  if MatchCase then begin
    Hay := Line;
    Ndl := Needle;
  end else begin
    // CharLower keeps the length, so positions stay valid
    Hay := AnsiLowerCase(Line);
    Ndl := AnsiLowerCase(Needle);
  end;
  P := PosEx(Ndl, Hay, 1);
  while P > 0 do begin
    if not WholeWord or
      (((P = 1) or not IsWordChar(Hay[P - 1]) or not IsWordChar(Ndl[1])) and
       ((P + Length(Ndl) > Length(Hay)) or not IsWordChar(Hay[P + Length(Ndl)]) or not IsWordChar(Ndl[Length(Ndl)]))) then
      Result := Result + [P];
    P := PosEx(Ndl, Hay, P + Length(Ndl));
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
      Enc := TEncoding.Default;
  end;
  Text := Enc.GetString(B, Skip, Length(B) - Skip);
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
  inherited Create(False);
end;

destructor TFolderSearchThread.Destroy;
begin
  fBatch.Free;
  InterlockedDecrement(ActiveThreads);
  inherited;
end;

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
        MainForm.SetStatusbarMessage(Format('Find in folder: %d match(es) in %d file(s) searched.%s',
          [Total, Files, Note]));
      end else
        Caption := Caption + ', searching...)';
      MainForm.FindSheet.Caption := Caption;
    end;
end;

procedure TFolderSearchThread.Flush(Final: boolean; const Note: String);
begin
  if not Final and (fBatch.Count = 0) then
    Exit;
  TThread.Queue(nil, MakeBatchProc(fGeneration, fBatch.ToArray, fNeedle, Final, fHits, fFiles, Note));
  fBatch.Clear;
  fLastFlush := GetTickCount;
end;

procedure TFolderSearchThread.SearchFile(const FileName: String);
var
  B: TBytes;
  Text: String;
  Lines: TArray<String>;
  I: integer;
  Col: integer;
  H: TFolderSearchHit;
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
begin
  fLastFlush := GetTickCount;
  try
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

procedure StartFolderSearch(const Options: TFolderSearchOptions);
begin
  CancelFolderSearch;
  TFolderSearchThread.Create(Options, SearchGeneration);
end;

end.
