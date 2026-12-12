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

// Lapis++: what the IDE does with clangd's answers to Find References (the Find results list)
// and Rename Symbol (edits in the editors, checked first, never saved).
unit ClangdActions;

interface

uses
  ClangdSupport;

procedure ShowReferences(const Name: String; const Locations: TClangdLocations; const Error: String);
procedure ApplyRename(const OldName, NewName: String; const Changes: TClangdWorkspaceEdit; const Error: String);

implementation

uses
  SysUtils, Classes, Dialogs, System.UITypes, System.Generics.Collections, System.Generics.Defaults,
  SynEditTypes, main, Editor, MultiLangSupport;

procedure ShowReferences(const Name: String; const Locations: TClangdLocations; const Error: String);
var
  Loc: TClangdLocation;
  e: TEditor;
  Files: TObjectDictionary<String, TStringList>;
  Lines: TStringList;
  Text: String;
  FileCount: integer;
begin
  if Error <> '' then begin
    MainForm.SetStatusbarMessage('Find References failed: ' + Error);
    Exit;
  end;
  Files := TObjectDictionary<String, TStringList>.Create([doOwnsValues]);
  MainForm.FindOutput.Items.BeginUpdate;
  try
    MainForm.FindOutput.Clear;
    for Loc in Locations do begin
      // The line's text: from the editor if the file is open (it may be unsaved), else from disk
      Text := '';
      e := MainForm.EditorList.FileIsOpen(Loc.FileName);
      if Assigned(e) then begin
        if Loc.Line <= e.Text.Lines.Count then
          Text := e.Text.Lines[Loc.Line - 1];
        if not Files.ContainsKey(AnsiLowerCase(Loc.FileName)) then
          Files.Add(AnsiLowerCase(Loc.FileName), nil);
      end else begin
        if not Files.TryGetValue(AnsiLowerCase(Loc.FileName), Lines) then begin
          Lines := TStringList.Create;
          try
            Lines.LoadFromFile(Loc.FileName, TEncoding.UTF8);
          except
            Lines.Clear;
          end;
          Files.Add(AnsiLowerCase(Loc.FileName), Lines);
        end;
        if Assigned(Lines) and (Loc.Line <= Lines.Count) then
          Text := Lines[Loc.Line - 1];
      end;
      MainForm.AddFindOutputItem(IntToStr(Loc.Line), IntToStr(Loc.Char), Loc.FileName, Text, Name);
    end;
    FileCount := Files.Count;
  finally
    MainForm.FindOutput.Items.EndUpdate;
    Files.Free;
  end;
  MainForm.FindSheet.Caption := Lang[ID_SHEET_FIND] + ' (' + IntToStr(Length(Locations)) + ')';
  MainForm.MessageControl.ActivePage := MainForm.FindSheet;
  MainForm.OpenCloseMessageSheet(True);
  MainForm.SetStatusbarMessage(Format('Find References: %d use(s) of %s in %d file(s).', [Length(Locations), Name, FileCount]));
end;

procedure ApplyRename(const OldName, NewName: String; const Changes: TClangdWorkspaceEdit;
  const Error: String);
var
  F: TClangdFileEdits;
  Ed: TClangdTextEdit;
  e, Current: TEditor;
  Editors: TList<TEditor>;
  Edits: TArray<TClangdTextEdit>;
  I, Count: integer;
  Line: String;
  Caret: TBufferCoord;
begin
  if Error <> '' then begin
    MessageDlg('Rename Symbol: clangd cannot rename this symbol.' + #13#10#13#10 + Error, mtWarning, [mbOK], 0);
    MainForm.SetStatusbarMessage('Rename Symbol: nothing was changed.');
    Exit;
  end;
  if Length(Changes) = 0 then begin
    MainForm.SetStatusbarMessage('Rename Symbol: clangd found nothing to rename.');
    Exit;
  end;
  Current := MainForm.EditorList.GetEditor;
  Editors := TList<TEditor>.Create;
  try
    // Check first: every range must still hold the old name (the text may have changed since the
    // request). Files that are not open are opened, so that every change can be reviewed and undone.
    for F in Changes do begin
      e := MainForm.EditorList.FileIsOpen(F.FileName);
      if not Assigned(e) then
        e := MainForm.EditorList.GetEditorFromFileName(F.FileName);
      if not Assigned(e) then begin
        MessageDlg(Format('Rename Symbol: cannot open %s. Nothing was changed.', [F.FileName]), mtWarning, [mbOK], 0);
        Exit;
      end;
      for Ed in F.Edits do begin
        Line := '';
        if (Ed.StartLine = Ed.EndLine) and (Ed.StartLine <= e.Text.Lines.Count) then
          Line := Copy(e.Text.Lines[Ed.StartLine - 1], Ed.StartChar, Ed.EndChar - Ed.StartChar);
        if Line <> OldName then begin
          MessageDlg(Format('Rename Symbol: %s changed since clangd was asked (line %d). Nothing was changed; ' +
            'try again.', [ExtractFileName(F.FileName), Ed.StartLine]), mtWarning, [mbOK], 0);
          Exit;
        end;
      end;
      Editors.Add(e);
    end;

    // Apply, last edit first, as one undo step per file. Nothing is saved.
    Count := 0;
    for I := 0 to High(Changes) do begin
      e := Editors[I];
      Edits := Copy(Changes[I].Edits);
      TArray.Sort<TClangdTextEdit>(Edits, TComparer<TClangdTextEdit>.Construct(
        function(const A, B: TClangdTextEdit): integer
        begin
          Result := B.StartLine - A.StartLine;
          if Result = 0 then
            Result := B.StartChar - A.StartChar;
        end));
      Caret := e.Text.CaretXY;
      e.Text.BeginUndoBlock;
      try
        for Ed in Edits do begin
          e.Text.BlockBegin := BufferCoord(Ed.StartChar, Ed.StartLine);
          e.Text.BlockEnd := BufferCoord(Ed.EndChar, Ed.EndLine);
          e.Text.SelText := Ed.NewText;
          Inc(Count);
        end;
      finally
        e.Text.EndUndoBlock;
      end;
      e.Text.CaretXY := Caret;
    end;
  finally
    Editors.Free;
  end;
  if Assigned(Current) then
    Current.Activate;
  MainForm.SetStatusbarMessage(Format('Rename Symbol: %s renamed to %s, %d change(s) in %d file(s). Nothing is saved yet ' +
    '(Ctrl+Z undoes it in each file).', [OldName, NewName, Count, Length(Changes)]));
end;

end.
