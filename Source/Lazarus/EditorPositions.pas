// SPDX-License-Identifier: GPL-2.0-or-later
unit EditorPositions;

{$mode delphi}{$H+}

interface

// Logical SynEdit columns are one-based UTF-8 byte positions. LSP positions
// are zero-based UTF-16 units. Reject partial sequences and split surrogates.
function TryLspOffset(const Line: UTF8String; Column: Integer; out Offset: Integer): Boolean;
function TryEditorColumn(const Line: UTF8String; Offset: Integer; out Column: Integer): Boolean;

implementation

function Locate(const Line: UTF8String; Target: Integer; FromEditor: Boolean;
  out Dest: Integer): Boolean;
var
  P, Units, N, I, Lead, B: Integer;
begin
  Result := False;
  Dest := -1;
  P := 1;
  Units := 0;
  while True do begin
    if FromEditor then begin
      if P = Target then begin Dest := Units; Exit(True) end;
      if P > Target then Exit;
    end else begin
      if Units = Target then begin Dest := P; Exit(True) end;
      if Units > Target then Exit;
    end;
    if P > Length(Line) then Exit;
    Lead := Ord(Line[P]);
    case Lead of
      0..$7F: N := 1;
      $C2..$DF: N := 2;
      $E0..$EF: N := 3;
      $F0..$F4: N := 4;
      else Exit;
    end;
    if P + N - 1 > Length(Line) then Exit;
    for I := 1 to N - 1 do begin
      B := Ord(Line[P + I]);
      if (B and $C0) <> $80 then Exit;
      if I = 1 then
        case Lead of
          $E0: if B < $A0 then Exit;
          $ED: if B >= $A0 then Exit;
          $F0: if B < $90 then Exit;
          $F4: if B >= $90 then Exit;
        end;
    end;
    Inc(P, N);
    Inc(Units);
    if N = 4 then Inc(Units);
  end;
end;

function TryLspOffset(const Line: UTF8String; Column: Integer; out Offset: Integer): Boolean;
begin
  Result := Locate(Line, Column, True, Offset);
end;

function TryEditorColumn(const Line: UTF8String; Offset: Integer; out Column: Integer): Boolean;
begin
  Result := Locate(Line, Offset, False, Column);
end;

end.
