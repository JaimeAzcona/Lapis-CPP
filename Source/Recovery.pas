{
    This file is part of Lapis++ (a fork of Embarcadero Dev-C++).

    Lapis++ is free software; you can redistribute it and/or modify
    it under the terms of the GNU General Public License as published by
    the Free Software Foundation; either version 2 of the License, or
    (at your option) any later version.

    Lapis++ is distributed in the hope that it will be useful,
    but WITHOUT ANY WARRANTY; without even the implied warranty of
    MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
    GNU General Public License for more details.
}

{ Crash recovery: copies of unsaved editor buffers, so a crash or power cut loses at most a few
  seconds of typing. The user's own files are never written here.

  Every IDE session has its own folder, <config>\recovery\session-<GUID>, holding a lock file that
  stays open (no sharing) while the session runs. Every RecoveryInterval seconds each modified
  buffer is written there as <id>.txt (UTF-8, via a temporary file) with <id>.info (first line: the
  editor's file name, '' for an untitled buffer). The copy of a buffer is deleted when it is saved or
  closed, and the session folder when the IDE exits normally. At the next start, folders of sessions
  whose lock is free (they did not exit normally) are offered for restoring.

  All of it runs on the UI thread. }

unit Recovery;
{$IFDEF FPC}{$mode delphi}{$H+}{$ENDIF}

interface

uses
  SysUtils, Classes, ExtCtrls,
  {$IFDEF FPC}Generics.Collections, LclEditor;{$ELSE}System.Generics.Collections, Editor;{$ENDIF}

type
  TRecovery = class
  private
    fDir: String; // this session's folder, with trailing backslash
    fLock: TFileStream;
    fTimer: TTimer;
    fIds: TDictionary<TEditor, String>; // editor -> id of its copy
    fHashes: TDictionary<TEditor, integer>; // editor -> hash of the text last written
    procedure Tick(Sender: TObject);
    function EnsureSession: boolean;
    function WriteCopy(E: TEditor; const Text: String): Boolean;
    {$IFDEF FPC}
  protected
    function RestoreCopy(E: TEditor; const Txt: String): Boolean;
    {$ENDIF}
  public
    constructor Create(IntervalSeconds: integer);
    destructor Destroy; override;
    // Writes copies of all modified buffers now (also done on the timer)
    procedure Snapshot;
    {$IFDEF FPC}procedure SetInterval(Seconds: Integer);{$ENDIF}
    // The editor was saved or is being closed: its copy goes
    procedure Forget(E: TEditor);
    // Normal exit: delete this session's folder
    procedure Finish;
    // Offers the buffers left by sessions that did not exit normally; call once the main window shows
    procedure OfferRestore;
  end;

function RecoveryRoot: String;

var
  // The IDE-wide instance (nil when RecoveryInterval is 0)
  EditorRecovery: TRecovery = nil;
  {$IFDEF FPC}RecoveryConfig: String;{$ENDIF}

implementation

uses
  Windows, Dialogs,
  {$IFDEF FPC}Controls, FpcFiles, md5, LclMain, PythonProject;{$ELSE}UITypes, IOUtils, System.Hash, devCFG, main;{$ENDIF}

{$IFDEF FPC}
// Remove only files produced by this unit. Never follow a directory link.
procedure RemoveSession(const Dir: String);
var F, Ext: String; Id: TGUID;
begin
  if (FileGetAttr(Dir) and FILE_ATTRIBUTE_REPARSE_POINT) <> 0 then Exit;
  for F in TDirectory.GetFiles(Dir) do begin
    Ext := ExtractFileExt(F);
    if (Ext <> '.info') and (Ext <> '.txt') and (Ext <> '.tmp') then Continue;
    if not TryStringToGUID('{' + ChangeFileExt(ExtractFileName(F), '') + '}', Id) then Continue;
    SysUtils.DeleteFile(F);
  end;
  SysUtils.DeleteFile(IncludeTrailingPathDelimiter(Dir) + 'session.lock');
  RemoveDir(Dir);
end;
{$ENDIF}

function RecoveryRoot: String;
begin
  Result := IncludeTrailingPathDelimiter({$IFDEF FPC}RecoveryConfig{$ELSE}devDirs.Config{$ENDIF}) + 'recovery\';
end;

{ TRecovery }

constructor TRecovery.Create(IntervalSeconds: integer);
begin
  inherited Create;
  fIds := TDictionary<TEditor, String>.Create;
  fHashes := TDictionary<TEditor, integer>.Create;
  fTimer := TTimer.Create(nil);
  fTimer.Interval := IntervalSeconds * 1000;
  fTimer.OnTimer := Tick;
  fTimer.Enabled := True;
end;

destructor TRecovery.Destroy;
begin
  FreeAndNil(fTimer);
  FreeAndNil(fLock);
  FreeAndNil(fHashes);
  FreeAndNil(fIds);
  inherited;
end;

function TRecovery.EnsureSession: boolean;
var
  G: TGUID;
begin
  // The session folder is made the first time there is something to keep
  if Assigned(fLock) then
    Exit(True);
  Result := False;
  try
    CreateGUID(G);
    fDir := RecoveryRoot + 'session-' + Copy(GUIDToString(G), 2, 36) + '\';
    ForceDirectories(fDir);
    fLock := TFileStream.Create(fDir + 'session.lock', fmCreate or fmShareExclusive);
    Result := True;
  except
    FreeAndNil(fLock); // read-only or full disk: no recovery, but the IDE keeps working
  end;
end;

function TRecovery.WriteCopy(E: TEditor; const Text: String): Boolean;
var
  Id, Tmp: String;
  G: TGUID;
begin
  Result := False;
  if not fIds.TryGetValue(E, Id) then begin
    CreateGUID(G);
    Id := Copy(GUIDToString(G), 2, 36);
    fIds.Add(E, Id);
  end;
  Tmp := fDir + Id + '.tmp';
  try
    TFile.WriteAllText(fDir + Id + '.info', E.FileName + sLineBreak, TEncoding.UTF8);
    TFile.WriteAllText(Tmp, Text, TEncoding.UTF8);
    {$IFDEF FPC}
    Result := MoveFileExW(PWideChar(UTF8Decode(Tmp)), PWideChar(UTF8Decode(fDir + Id + '.txt')),
      MOVEFILE_REPLACE_EXISTING);
    {$ELSE}
    Result := MoveFileEx(PChar(Tmp), PChar(fDir + Id + '.txt'), MOVEFILE_REPLACE_EXISTING);
    {$ENDIF}
  except
    // Disk trouble: keep the previous copy and retry on the next tick.
    Result := False;
  end;
  if not Result then begin
    SysUtils.DeleteFile(Tmp);
    fHashes.Remove(E);
  end;
end;

{$IFDEF FPC}
function BufferHash(const S: String): Integer;
var Digest: TMD5Digest;
begin
  Digest := MD5String(S);
  Move(Digest[0], Result, SizeOf(Result));
end;

// Only retire the old session after this editor has its own replacement.
function TRecovery.RestoreCopy(E: TEditor; const Txt: String): Boolean;
var Bytes: TBytes; Content: String;
begin
  Result := False;
  if not Assigned(E) or E.Text.Modified then Exit;
  try
    // Snapshots are raw buffer bytes. A leading U+FEFF belongs to the text.
    Bytes := TFile.ReadAllBytes(Txt);
  except
    on EStreamError do Exit;
  end;
  SetLength(Content, Length(Bytes));
  if Length(Bytes) > 0 then Move(Bytes[0], Content[1], Length(Bytes));
  E.RestoreText(Content);
  if (E.BufferText <> Content) or not EnsureSession then Exit;
  if not WriteCopy(E, Content) then Exit;
  fHashes.AddOrSetValue(E, BufferHash(Content));
  Result := True;
end;
{$ENDIF}

procedure TRecovery.Snapshot;
var
  I, H: integer;
  E: TEditor;
  Text: String;
  Old: integer;
begin
  {$IFDEF FPC}
  if not Assigned(MainForm) then Exit;
  for I := 0 to MainForm.EditorPageControlLeft.PageCount - 1 do begin
    E := TEditor(MainForm.EditorPageControlLeft.Pages[I]);
  {$ELSE}
  if not Assigned(MainForm) or not Assigned(MainForm.EditorList) then
    Exit;
  for I := 0 to MainForm.EditorList.PageCount - 1 do begin
    E := MainForm.EditorList[I];
  {$ENDIF}
    if not Assigned(E) then
      Continue;
    if not E.Text.Modified then begin
      if fIds.ContainsKey(E) then
        Forget(E);
      Continue;
    end;
    {$IFDEF FPC}
    Text := E.BufferText;
    H := BufferHash(Text);
    {$ELSE}
    Text := E.Text.Lines.Text;
    H := THashBobJenkins.GetHashValue(Text);
    {$ENDIF}
    if fHashes.TryGetValue(E, Old) and (Old = H) and fIds.ContainsKey(E) then
      Continue; // unchanged since the last copy
    if not EnsureSession then
      Exit;
    if WriteCopy(E, Text) then fHashes.AddOrSetValue(E, H);
  end;
end;

{$IFDEF FPC}
procedure TRecovery.SetInterval(Seconds: Integer);
begin
  fTimer.Enabled := False;
  if Seconds > 0 then begin
    fTimer.Interval := Seconds * 1000;
    fTimer.Enabled := True;
  end;
end;
{$ENDIF}

procedure TRecovery.Tick(Sender: TObject);
begin
  Snapshot;
end;

procedure TRecovery.Forget(E: TEditor);
var
  Id: String;
begin
  fHashes.Remove(E);
  if fIds.TryGetValue(E, Id) then begin
    fIds.Remove(E);
    SysUtils.DeleteFile(fDir + Id + '.txt');
    SysUtils.DeleteFile(fDir + Id + '.info');
  end;
end;

procedure TRecovery.Finish;
begin
  fTimer.Enabled := False;
  fIds.Clear;
  fHashes.Clear;
  if Assigned(fLock) then begin
    FreeAndNil(fLock);
    try
      {$IFDEF FPC}RemoveSession(fDir);{$ELSE}TDirectory.Delete(ExcludeTrailingPathDelimiter(fDir), True);{$ENDIF}
    except
      // left for the next start, which finds no copies in it and removes it
    end;
  end;
end;

procedure TRecovery.OfferRestore;
type
  TItem = record
    Dir, Txt, FileName: String;
  end;
var
  Items: TList<TItem>;
  Orphans: TStringList;
  D, F, Names, Msg: String;
  {$IFDEF FPC}Restored: Boolean;{$ELSE}Content: String;{$ENDIF}
  Item: TItem;
  Lock: TFileStream;
  Info: TStringList;
  E: TEditor;
  Answer: integer;
begin
  if not DirectoryExists(RecoveryRoot) then
    Exit;
  Items := TList<TItem>.Create;
  Orphans := TStringList.Create;
  try
    {$IFDEF FPC}
    for D in TDirectory.GetDirectories(RecoveryRoot) do begin
      if (Copy(ExtractFileName(D), 1, 8) <> 'session-') or
         ((FileGetAttr(D) and FILE_ATTRIBUTE_REPARSE_POINT) <> 0) then Continue;
    {$ELSE}
    for D in TDirectory.GetDirectories(RecoveryRoot, 'session-*') do begin
    {$ENDIF}
      if Assigned(fLock) and SameFileName(IncludeTrailingPathDelimiter(D), fDir) then
        Continue;
      // a session that is still running holds its lock open
      if FileExists(D + '\session.lock') then begin
        try
          Lock := TFileStream.Create(D + '\session.lock', fmOpenReadWrite or fmShareExclusive);
          Lock.Free;
        except
          Continue;
        end;
      end;
      Orphans.Add(D);
      for F in TDirectory.GetFiles(D, '*.txt') do begin
        Item.Dir := D;
        Item.Txt := F;
        Item.FileName := '';
        Info := TStringList.Create;
        try
          try
            {$IFDEF FPC}
            Info.Text := TFile.ReadAllText(ChangeFileExt(F, '.info'));
            {$ELSE}
            Info.LoadFromFile(ChangeFileExt(F, '.info'), TEncoding.UTF8);
            {$ENDIF}
            if Info.Count > 0 then
              Item.FileName := Trim(Info[0]);
          except
          end;
        finally
          Info.Free;
        end;
        Items.Add(Item);
      end;
    end;

    if Items.Count > 0 then begin
      Names := '';
      for Item in Items do
        if Item.FileName <> '' then
          Names := Names + sLineBreak + '    ' + Item.FileName
        else
          Names := Names + sLineBreak + '    (an untitled file)';
      Msg := Format('Lapis++ did not close normally last time. Unsaved changes to %d file(s) were kept:%s' +
        sLineBreak + sLineBreak + 'Yes: restore them into editors (your files on disk are not changed until you save).' +
        sLineBreak + 'No: delete the kept copies.' + sLineBreak + 'Cancel: keep the copies and ask again next time.',
        [Items.Count, Names]);
      Answer := MessageDlg(Msg, mtConfirmation, [mbYes, mbNo, mbCancel], 0);
      if Answer = mrCancel then
        Exit;
      if Answer = mrYes then begin
        {$IFDEF FPC}Restored := True;{$ENDIF}
        for Item in Items do begin
          {$IFDEF FPC}
          // Project descriptors route to another document when opened.
          E := MainForm.FindEditor(Item.FileName);
          if (Item.FileName <> '') and FileExists(Item.FileName) and
            not SameText(ExtractFileExt(Item.FileName), '.dev') and
            not SameText(ExtractFileName(Item.FileName), PythonProjectFile) and
            ((E = nil) or not E.Text.Modified) then begin
            try
              MainForm.OpenFile(Item.FileName);
              E := MainForm.FindEditor(Item.FileName);
            except
              // The original may now be locked or binary. Recover this draft
              // untitled so it cannot overwrite that file or block other drafts.
              on Err: Exception do E := nil;
            end;
          end else E := nil;
          if E = nil then begin
            MainForm.OpenFile('');
            E := MainForm.Editor;
          end;
          if not RestoreCopy(E, Item.Txt) then Restored := False;
          {$ELSE}
          try
            Content := TFile.ReadAllText(Item.Txt, TEncoding.UTF8);
          except
            Continue;
          end;
          E := nil;
          if (Item.FileName <> '') and FileExists(Item.FileName) then begin
            MainForm.OpenFile(Item.FileName);
            E := MainForm.EditorList.FileIsOpen(Item.FileName);
          end;
          if not Assigned(E) then
            E := MainForm.EditorList.NewEditor('', False, True);
          // one undoable step: Ctrl+Z gives back the text on disk
          E.Text.SelectAll;
          E.Text.SelText := Content;
          E.Text.Modified := True;
          E.Activate;
          {$ENDIF}
        end;
        {$IFDEF FPC}
        if not Restored then Exit;
        {$ELSE}
        Snapshot;
        {$ENDIF}
      end;
    end;

    // restored or declined: the old sessions go (and empty ones left by a failed delete)
    for D in Orphans do
      try
        {$IFDEF FPC}RemoveSession(D);{$ELSE}TDirectory.Delete(D, True);{$ENDIF}
      except
      end;
  finally
    Orphans.Free;
    Items.Free;
  end;
end;

end.
