// SPDX-License-Identifier: GPL-2.0-or-later
// Pure key-to-VT mapping and clipboard/interrupt routing for the focused terminal.
unit TerminalKeys;
{$mode delphi}{$H+}
interface
uses Windows, SysUtils;

type
  TTerminalRoute = (trNone, trInput, trCopy, trPaste, trInterrupt);
  TTerminalKeyResult = record
    Route: TTerminalRoute;
    Data: RawByteString;
  end;

function RouteTerminalKey(VK: Word; Ctrl, Shift, Alt, Selected, AppCursor: Boolean): TTerminalKeyResult;
function TerminalCharacter(const UTF8: RawByteString; Alt: Boolean): TTerminalKeyResult;
function TerminalPaste(const UTF8: RawByteString; Bracketed: Boolean): RawByteString;
// Windows may follow this key with a character, so the key itself must pass.
function TerminalKeyTypes(VK: Word; Ctrl, Alt: Boolean): Boolean;
function IsAltGrCombination(VK: Word; Ctrl, Alt: Boolean): Boolean;
function TerminalBindingConflicts(VK: Word; Ctrl, Shift, Alt: Boolean): Boolean;
function SafeTerminalToggleBinding(VK: Word; Ctrl, Shift, Alt: Boolean): Boolean;
function TerminalShortcutDispatchAllowed(VK: Word; Ctrl, Shift, Alt: Boolean;
  BoundVK: Word; BoundCtrl, BoundShift, BoundAlt, IsToggle, IsDefault: Boolean): Boolean;

implementation

function RouteTerminalKey(VK: Word; Ctrl, Shift, Alt, Selected, AppCursor: Boolean): TTerminalKeyResult;
var Prefix: AnsiString; F: Integer;
begin
  Result.Route := trNone;
  Result.Data := '';
  if IsAltGrCombination(VK, Ctrl, Alt) then Exit;
  if Ctrl and Shift and (VK = Ord('C')) then begin Result.Route := trCopy; Exit end;
  if Ctrl and Shift and (VK = Ord('V')) then begin Result.Route := trPaste; Exit end;
  if (Ctrl and (VK = Ord('C'))) and Selected then begin
    Result.Route := trCopy; Exit;
  end;
  if (Ctrl and (VK = Ord('C'))) and not Selected then begin
    Result.Route := trInterrupt; Result.Data := #3; Exit;
  end;
  if (Ctrl and (VK = Ord('V'))) or (Shift and (VK = VK_INSERT)) then begin Result.Route := trPaste; Exit end;
  if Ctrl and (VK in [Ord('A')..Ord('Z')]) then begin
    Result.Route := trInput;
    Result.Data := AnsiChar(Ord(UpCase(AnsiChar(VK))) - Ord('A') + 1);
    Exit;
  end;
  if Ctrl and (VK = VK_SPACE) then begin Result.Route := trInput; Result.Data := #0; Exit end;
  Result.Route := trInput;
  Prefix := #27'[';
  case VK of
    VK_RETURN: Result.Data := #13;
    VK_BACK: Result.Data := #8;
    VK_TAB: if Shift then Result.Data := #27'[Z' else Result.Data := #9;
    VK_ESCAPE: Result.Data := #27;
    VK_DELETE: Result.Data := #27'[3~';
    VK_INSERT: Result.Data := #27'[2~';
    VK_UP: begin if AppCursor then Prefix := #27'O'; Result.Data := Prefix + 'A' end;
    VK_DOWN: begin if AppCursor then Prefix := #27'O'; Result.Data := Prefix + 'B' end;
    VK_RIGHT: begin if AppCursor then Prefix := #27'O'; Result.Data := Prefix + 'C' end;
    VK_LEFT: begin if AppCursor then Prefix := #27'O'; Result.Data := Prefix + 'D' end;
    VK_HOME: Result.Data := #27'[H';
    VK_END: Result.Data := #27'[F';
    VK_PRIOR: Result.Data := #27'[5~';
    VK_NEXT: Result.Data := #27'[6~';
    VK_F1..VK_F12: begin
      F := VK - VK_F1 + 1;
      case F of
        1..4: Result.Data := #27'O' + AnsiChar(Ord('P') + F - 1);
        5: Result.Data := #27'[15~';
        6: Result.Data := #27'[17~';
        7: Result.Data := #27'[18~';
        8: Result.Data := #27'[19~';
        9: Result.Data := #27'[20~';
        10: Result.Data := #27'[21~';
        11: Result.Data := #27'[23~';
        12: Result.Data := #27'[24~';
      end;
    end;
  else
    Result.Route := trNone;
  end;
  if (Result.Data <> '') and Alt then Result.Data := #27 + Result.Data;
end;

function IsAltGrCombination(VK: Word; Ctrl, Alt: Boolean): Boolean;
begin
  Result := Ctrl and Alt and (((VK >= $20) and (VK <= $5A)) or
    ((VK >= $60) and (VK <= $6F)) or ((VK >= $BA) and (VK <= $E2)));
end;

function TerminalKeyTypes(VK: Word; Ctrl, Alt: Boolean): Boolean;
begin
  if Ctrl or Alt then Exit(IsAltGrCombination(VK, Ctrl, Alt));
  // Space, digits, letters, the number pad, then the layout's own keys, input
  // methods and VK_PACKET.
  Result := (VK = VK_SPACE) or ((VK >= $30) and (VK <= $5A)) or
    ((VK >= $60) and (VK <= $6F)) or ((VK >= $BA) and (VK <= $FE));
end;

function TerminalBindingConflicts(VK: Word; Ctrl, Shift, Alt: Boolean): Boolean;
begin
  Result := IsAltGrCombination(VK, Ctrl, Alt) or
    (RouteTerminalKey(VK, Ctrl, Shift, Alt, False, False).Route <> trNone);
end;

function SafeTerminalToggleBinding(VK: Word; Ctrl, Shift, Alt: Boolean): Boolean;
begin
  Result := Ctrl and not Alt and not TerminalBindingConflicts(VK, Ctrl, Shift, Alt);
end;

function TerminalShortcutDispatchAllowed(VK: Word; Ctrl, Shift, Alt: Boolean;
  BoundVK: Word; BoundCtrl, BoundShift, BoundAlt, IsToggle, IsDefault: Boolean): Boolean;
begin
  Result := (VK = BoundVK) and (Ctrl = BoundCtrl) and (Shift = BoundShift) and
    (Alt = BoundAlt);
  if not Result then Exit;
  if IsToggle then
    Result := SafeTerminalToggleBinding(VK, Ctrl, Shift, Alt)
  else if not IsDefault then
    Result := not TerminalBindingConflicts(VK, Ctrl, Shift, Alt);
end;

function TerminalCharacter(const UTF8: RawByteString; Alt: Boolean): TTerminalKeyResult;
begin
  Result.Route := trInput;
  Result.Data := UTF8;
  if Alt and (UTF8 <> '') then Result.Data := #27 + Result.Data;
end;

function TerminalPaste(const UTF8: RawByteString; Bracketed: Boolean): RawByteString;
begin
  Result := StringReplace(UTF8, #13#10, #10, [rfReplaceAll]);
  Result := StringReplace(Result, #13, #10, [rfReplaceAll]);
  if Bracketed then Result := #27'[200~' + Result + #27'[201~';
end;

end.
