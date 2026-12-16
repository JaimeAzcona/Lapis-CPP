// SPDX-License-Identifier: GPL-2.0-or-later
// Pure key-to-VT mapping and clipboard/interrupt routing for the focused terminal.
unit TerminalKeys;
{$mode delphi}{$H+}
interface
uses Windows, SysUtils;

type
  TTerminalRoute = (trNone, trInput, trCopy, trPaste, trInterrupt, trToggle);
  TTerminalKeyResult = record
    Route: TTerminalRoute;
    Data: RawByteString;
  end;

function RouteTerminalKey(VK: Word; Ctrl, Shift, Alt, Selected, AppCursor: Boolean): TTerminalKeyResult;
function TerminalCharacter(const UTF8: RawByteString; Alt: Boolean): TTerminalKeyResult;
function TerminalPaste(const UTF8: RawByteString; Bracketed: Boolean): RawByteString;

implementation

function RouteTerminalKey(VK: Word; Ctrl, Shift, Alt, Selected, AppCursor: Boolean): TTerminalKeyResult;
var Prefix: AnsiString; F: Integer;
begin
  Result.Route := trNone;
  Result.Data := '';
  if Ctrl and Shift and (VK = VK_OEM_3) then begin Result.Route := trToggle; Exit end;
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
    VK_TAB: Result.Data := #9;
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
