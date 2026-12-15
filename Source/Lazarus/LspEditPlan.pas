// SPDX-License-Identifier: GPL-2.0-or-later
// Validates a server WorkspaceEdit against the text the IDE holds, before anything changes.
unit LspEditPlan;

{$mode delphi}{$H+}

interface

uses SysUtils, Classes, EditorPositions, LspSession;

type
  // The current text of one target as the IDE has it.
  TEditSource = record
    Problem: String;     // why this file cannot be edited; '' if it can
    Lines: TStringArray; // logical lines without line ends, as SynEdit holds them
    Version: Integer;    // document version the server last received; -1 if it does not track it
  end;
  TEditSourceProc = function(const FileName: String): TEditSource of object;

  TPlannedEdit = record
    Line, StartX, EndLine, EndX: Integer; // SynEdit logical positions: 1-based line, UTF-8 byte column
    OldText, NewText, Context: String;
  end;
  TPlannedFile = record
    FileName: String;
    Edits: TArray<TPlannedEdit>; // document order, no overlaps
  end;
  TEditPlan = TArray<TPlannedFile>;

// Converts and checks every edit: target availability, document versions, line and column
// ranges in the negotiated encoding, overlaps and, for a rename (ExpectedOld <> ''), that
// each edit replaces ExpectedOld by ExpectedNew. Returns '' and the plan, or a message for
// the user and no plan. Nothing is changed here.
function PlanWorkspaceEdit(const Changes: TLspWorkspaceEdit; Encoding: TLspEncoding;
  Source: TEditSourceProc; const ExpectedOld, ExpectedNew: String; out Plan: TEditPlan): String;
function PlanEditCount(const Plan: TEditPlan): Integer;
// The same edits on the same text: used to confirm a plan again right before applying it.
function SamePlan(const A, B: TEditPlan): Boolean;
// Splits text into SynEdit's logical lines (a final line end gives a final empty line).
function SplitLines(const Text: String): TStringArray;

implementation

function SplitLines(const Text: String): TStringArray;
var I, Start, N: Integer;
  procedure Add(Stop: Integer);
  begin
    SetLength(Result, N + 1);
    Result[N] := Copy(Text, Start, Stop - Start);
    Inc(N);
  end;
begin
  Result := nil;
  N := 0;
  Start := 1;
  I := 1;
  while I <= Length(Text) do begin
    if Text[I] in [#10, #13] then begin
      Add(I);
      if (Text[I] = #13) and (I < Length(Text)) and (Text[I + 1] = #10) then Inc(I);
      Start := I + 1;
    end;
    Inc(I);
  end;
  Add(Length(Text) + 1);
end;

function Before(L1, X1, L2, X2: Integer): Boolean;
begin
  Result := (L1 < L2) or ((L1 = L2) and (X1 < X2));
end;

function PlanWorkspaceEdit(const Changes: TLspWorkspaceEdit; Encoding: TLspEncoding;
  Source: TEditSourceProc; const ExpectedOld, ExpectedNew: String; out Plan: TEditPlan): String;
var
  F, I, J, K, L: Integer;
  Src: TEditSource;
  Edit: TLspTextEdit;
  P: TPlannedEdit;
  Name, Where: String;
begin
  Plan := nil;
  Result := '';
  try
  for F := 0 to High(Changes) do begin
    Name := Changes[F].FileName;
    if (Name = '') or (ExtractFileDrive(Name) = '') then
      Exit('The server targets a resource that is not a local file (' + Name + '). No edits applied.');
    Src := Source(Name);
    if Src.Problem <> '' then Exit(Src.Problem);
    if (Changes[F].Version >= 0) and (Changes[F].Version <> Src.Version) then
      Exit(ExtractFileName(Name) + ' changed after the server computed the edits. No edits applied. Try again.');
    // Several entries for one file are merged and checked together.
    J := -1;
    for K := 0 to High(Plan) do
      if SameFileName(Plan[K].FileName, Name) then J := K;
    if J < 0 then begin
      J := Length(Plan);
      SetLength(Plan, J + 1);
      Plan[J].FileName := Name;
    end;
    for Edit in Changes[F].Edits do begin
      Where := Format('%s:%d:%d', [ExtractFileName(Name), Edit.StartLine, Edit.StartChar]);
      if (Edit.StartLine < 1) or (Edit.EndLine < Edit.StartLine) or (Edit.EndLine > Length(Src.Lines)) or
         not TryEditorColumn(Src.Lines[Edit.StartLine - 1], Edit.StartChar - 1, P.StartX, Encoding) or
         not TryEditorColumn(Src.Lines[Edit.EndLine - 1], Edit.EndChar - 1, P.EndX, Encoding) or
         ((Edit.EndLine = Edit.StartLine) and (P.EndX < P.StartX)) then
        Exit('The server sent a range outside the current text at ' + Where +
          '. The file may have changed. No edits applied.');
      P.Line := Edit.StartLine;
      P.EndLine := Edit.EndLine;
      P.NewText := Edit.NewText;
      if P.Line = P.EndLine then P.OldText := Copy(Src.Lines[P.Line - 1], P.StartX, P.EndX - P.StartX)
      else begin
        P.OldText := Copy(Src.Lines[P.Line - 1], P.StartX, MaxInt);
        for L := P.Line + 1 to P.EndLine - 1 do P.OldText := P.OldText + #10 + Src.Lines[L - 1];
        P.OldText := P.OldText + #10 + Copy(Src.Lines[P.EndLine - 1], 1, P.EndX - 1);
      end;
      if (ExpectedOld <> '') and ((P.OldText <> ExpectedOld) or (P.NewText <> ExpectedNew)) then
        Exit('The server proposed an edit at ' + Where + ' that is not a rename of ' + ExpectedOld +
          '. The file may have changed. No edits applied.');
      P.Context := Trim(Copy(Src.Lines[P.Line - 1], 1, 240));
      // Insert in document order (stable for equal starts).
      I := Length(Plan[J].Edits);
      SetLength(Plan[J].Edits, I + 1);
      while (I > 0) and Before(P.Line, P.StartX, Plan[J].Edits[I - 1].Line, Plan[J].Edits[I - 1].StartX) do begin
        Plan[J].Edits[I] := Plan[J].Edits[I - 1];
        Dec(I);
      end;
      Plan[J].Edits[I] := P;
    end;
  end;
  // Overlapping ranges, and two edits at one position (their order would be ambiguous).
  for J := 0 to High(Plan) do
    for I := 1 to High(Plan[J].Edits) do
      with Plan[J].Edits[I] do
        if not Before(Plan[J].Edits[I - 1].EndLine, Plan[J].Edits[I - 1].EndX, Line, StartX) and
           ((Plan[J].Edits[I - 1].EndLine <> Line) or (Plan[J].Edits[I - 1].EndX <> StartX) or
            ((Plan[J].Edits[I - 1].Line = Line) and (Plan[J].Edits[I - 1].StartX = StartX))) then begin
          Result := Format('The server sent overlapping edits in %s at line %d. No edits applied.',
            [ExtractFileName(Plan[J].FileName), Line]);
          Exit;
        end;
  finally
    if Result <> '' then Plan := nil; // a refused edit leaves no partial plan
  end;
end;

function PlanEditCount(const Plan: TEditPlan): Integer;
var F: TPlannedFile;
begin
  Result := 0;
  for F in Plan do Inc(Result, Length(F.Edits));
end;

function SamePlan(const A, B: TEditPlan): Boolean;
var I, J: Integer;
begin
  Result := Length(A) = Length(B);
  for I := 0 to High(A) do begin
    if not Result then Exit;
    Result := SameFileName(A[I].FileName, B[I].FileName) and (Length(A[I].Edits) = Length(B[I].Edits));
    for J := 0 to High(A[I].Edits) do
      if Result then
        with A[I].Edits[J] do
          Result := (Line = B[I].Edits[J].Line) and (StartX = B[I].Edits[J].StartX) and
            (EndLine = B[I].Edits[J].EndLine) and (EndX = B[I].Edits[J].EndX) and
            (OldText = B[I].Edits[J].OldText) and (NewText = B[I].Edits[J].NewText);
  end;
end;

end.
