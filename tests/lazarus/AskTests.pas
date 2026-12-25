// SPDX-License-Identifier: GPL-2.0-or-later
// The dialog for one line of text, with real key messages. Hidden desktop only.
unit AskTests;

{$mode delphi}{$H+}

interface

type TAskCheck = procedure(OK: Boolean; const Name: String);

procedure TestAskText(Check: TAskCheck);

implementation

uses Windows, SysUtils, Classes, Forms, Controls, StdCtrls, Buttons, LclAsk;

type
  TAsker = class
    Key: Word;
    Typed, Seen: String;
    Turns: Integer;
    procedure Look(Data: PtrInt);
  end;

// Runs while the dialog waits, and answers it with the keyboard.
procedure TAsker.Look(Data: PtrInt);
var F: TCustomForm; C: TComponent; I: Integer; Entry: TEdit;
begin
  F := Screen.ActiveCustomForm;
  Inc(Turns);
  if (F = nil) or (F.Caption <> 'Rename Symbol') or not F.Visible then begin
    Sleep(1);
    if Turns < 5000 then Application.QueueAsyncCall(Look, 0);
    Exit;
  end;
  Entry := nil;
  for I := 0 to F.ComponentCount - 1 do begin
    C := F.Components[I];
    if C is TEdit then Entry := TEdit(C)
    else if C is TCustomBitBtn then Seen := Seen + 'image '
    else if C is TLabel then Seen := Seen + TLabel(C).Caption + ' '
    else if C is TButton then begin
      Seen := Seen + TButton(C).Caption + ' ';
      if TButton(C).Default then Seen := Seen + 'default ';
      if TButton(C).Cancel then Seen := Seen + 'cancel ';
      if (TButton(C).Left < 0) or (TButton(C).Left + TButton(C).Width > F.ClientWidth) or
        (TButton(C).Top < Entry.Top + Entry.Height) or (TButton(C).Top + TButton(C).Height > F.ClientHeight) then Seen := Seen + 'outside ';
    end;
  end;
  if F.ActiveControl = Entry then Seen := Seen + 'selected ' + Entry.SelText;
  if Typed <> '' then Entry.Text := Typed;
  PostMessage(Entry.Handle, WM_KEYDOWN, Key, 1);
  PostMessage(Entry.Handle, WM_KEYUP, Key, LPARAM($C0000001));
end;

procedure TestAskText(Check: TAskCheck);
const Looks = 'New name for a&b OK default Cancel cancel selected a&b';

  procedure Ask(Key: Word; const Typed, Want: String; Answer: Boolean; const Name: String);
  var Asker: TAsker; Value: String; Got: Boolean;
  begin
    Asker := TAsker.Create;
    try
      Asker.Key := Key;
      Asker.Typed := Typed;
      Value := 'a&b';
      Application.QueueAsyncCall(Asker.Look, 0);
      Got := AskText('Rename Symbol', 'New name for a&b', Value);
      Check((Got = Answer) and (Value = Want), Name + ': ' + BoolToStr(Got, True) + ' ' + Value);
      Check(Asker.Seen = Looks, Name + ' shows: ' + Asker.Seen);
    finally
      Application.RemoveAsyncCalls(Asker);
      Asker.Free;
    end;
  end;

begin
  Ask(VK_RETURN, 'surface', 'surface', True, 'Enter takes the new name');
  Ask(VK_RETURN, '', 'a&b', True, 'Enter without typing');
  Ask(VK_ESCAPE, 'surface', 'a&b', False, 'Esc leaves the name as it was');
end;

end.
