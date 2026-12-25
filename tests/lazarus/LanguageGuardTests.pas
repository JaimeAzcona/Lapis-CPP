// SPDX-License-Identifier: GPL-2.0-or-later
// What the user sees while a language server is slow, silent or incomplete, in the
// main window against TransportPeer. Run it on the hidden desktop only:
//   EditorTests --language-guards -c <profile folder>
unit LanguageGuardTests;

{$mode delphi}{$H+}{$modeswitch nestedprocvars}

interface

type TGuardCheck = procedure(OK: Boolean; const Name: String);

// True if this process was started as the server of these tests.
function RanGuardPeer: Boolean;
procedure TestLanguageGuards(const Dir: String; Check: TGuardCheck);

implementation

uses Windows, SysUtils, Classes, Forms, Menus, StrUtils, LCLType, fpjson, FpcJsonAccess, FpcFiles, LspClient, LspSession, ClangdSupport,
  PyrightSupport, LclMain, LclEditor, LclLanguage, TransportPeer;

const Mark = 'LAPIS_GUARD_PEER';

function RanGuardPeer: Boolean;
begin
  Result := (SysUtils.GetEnvironmentVariable(Mark) = '1') and
    ((Pos('--background-index', ParamStr(1)) = 1) or (ParamStr(2) = '--stdio'));
  if Result then RunTransportPeer;
end;

type
  TOpenSession = class(TLspSession); // for the client
  TAnswer = class
    Done: Boolean;
    Text: String;
    procedure Take(Value: TJSONValue; const Error: String);
  end;
  TWaiting = function: Boolean is nested;

procedure TAnswer.Take(Value: TJSONValue; const Error: String);
begin
  Done := True;
  if Value is TJSONString then Text := Value.AsString else Text := Error;
end;

function Await(Condition: TWaiting; Ms: Integer): Boolean;
var T: QWord;
begin
  T := GetTickCount64 + QWord(Ms);
  repeat
    if Condition() then Exit(True);
    Application.ProcessMessages;
    Sleep(5);
  until GetTickCount64 >= T;
  Result := Condition();
end;

procedure Command(const Name: String);
var Menu: TMenuItem; I: Integer;
begin
  MainForm.Statusbar.SimpleText := ''; // nothing below may see an old message
  for Menu in MainForm.MainMenu.Items do
    if StringReplace(Menu.Caption, '&', '', []) = 'Search' then
      for I := 0 to Menu.Count - 1 do
        if StringReplace(Copy(Menu.Items[I].Caption + #9, 1, Pos(#9, Menu.Items[I].Caption + #9) - 1), '&', '', []) = Name then begin
          Menu.Items[I].Click;
          Exit;
        end;
  raise Exception.Create('No command ' + Name);
end;

procedure Escape;
var Key: Word;
begin
  Key := VK_ESCAPE;
  MainForm.Editor.Text.OnKeyDown(MainForm.Editor.Text, Key, []);
end;

procedure TestLanguageGuards(const Dir: String; Check: TGuardCheck);
const
  Many = 350000;
  Commands: array[0..3] of String = ('Code Completion', 'Hover Information', 'Goto Implementation', 'Find References');
var S: TLspSession; Path, Script, Text, Seen: String; E: TEditor; Notice, Limit, Hold: Cardinal; T: QWord; I: Integer; Lease: Int64;

  procedure Expect(OK: Boolean; const Name: String);
  begin
    Check(OK, 'language guard: ' + Name + IfThen(OK, '', ' [' + MainForm.Statusbar.SimpleText + ']'));
  end;
  function Status(const Part: String): Boolean; begin Result := ContainsText(MainForm.Statusbar.SimpleText, Part) end;
  function Used: Boolean; begin Result := Status('use(s) of') end;
  function Moved: Boolean; begin Result := MainForm.Editor.Text.CaretY = 7 end;
  function Refused: Boolean; begin Result := Status('the peer refuses') end;
  function Unfound: Boolean; begin Result := Status('No hover information') or Status('No completions') end;
  function Ready: Boolean;
  begin
    S := MainForm.Language.SessionFor(Path);
    Result := Assigned(S) and (S.State = csReady);
  end;
  function Replaced: Boolean; begin Result := Ready and (S.Lease <> Lease) and S.Synchronized end;
  function Busy: Boolean; begin Result := ContainsText(MainForm.LanguageStatus.Caption, 'busy') end;
  procedure Tell(const Method: String; Params: TJSONObject);
  begin
    TOpenSession(S).Client.Notify(Method, Params);
  end;
  procedure Caret(Line: Integer);
  begin
    MainForm.Editor.Text.LogicalCaretXY := Point(3, Line);
  end;
  function ServerText: String;
  var A: TAnswer;
    function Came: Boolean; begin Result := A.Done end;
  begin
    A := TAnswer.Create;
    TOpenSession(S).Client.Request('t/text', TJSONObject.Create(['name', ExtractFileName(Path)]), A.Take);
    if not Await(Came, 10000) then Exit('no answer'); // the client may still call it
    Result := A.Text;
    A.Free;
  end;
  procedure Choose(Row: Integer);
  begin
    MainForm.FindOutput.ItemIndex := Row;
    MainForm.FindOutput.OnDblClick(MainForm.FindOutput);
  end;

begin
  ForceDirectories(Dir);
  Text := '';
  for I := 1 to 120 do Text := Text + 'name' + IntToStr(I) + ' = 1'#13#10;
  TFile.WriteAllText(Dir + 'held.py', Text);
  TFile.WriteAllText(Dir + 'guard.cpp', Text);
  Script := Dir + 'guard-peer.js';
  TFile.WriteAllText(Script, '');
  Notice := LspStallNotice;
  Limit := LspStallLimit;
  Hold := LspGiveUpLimit;
  SetEnvironmentVariable(Mark, '1');
  Application.CreateForm(TMainForm, MainForm);
  try
    MainForm.Show;
    MainForm.Language.ConfigurePython(True, ParamStr(0), Script);
    MainForm.Language.Configure(True, False, False, ParamStr(0));

    // A cancelled Python search holds the next one back.
    LspGiveUpLimit := 3000;
    Path := Dir + 'held.py';
    MainForm.OpenFile(Path);
    Expect(Await(Ready, 15000), 'the Python peer is ready');
    Caret(98); // never answered
    Command('Find References');
    T := GetTickCount64;
    Escape;
    T := GetTickCount64 - T;
    Expect(Status('Cancelled') and (T <= 100), Format('Escape ends a search at once (%d ms)', [T]));
    T := GetTickCount64;
    Caret(3);
    Command('Find References');
    Expect(Status('still finishing the cancelled search') and Status('starts by itself') and Status('3 s') and Status('Esc'),
      'the next one says what it waits for');
    Expect(MainForm.Statusbar.SimpleText <> '', '"' + MainForm.Statusbar.SimpleText + '"');
    Escape;
    Expect(Status('Cancelled'), 'and can be cancelled');
    Command('Code Completion');
    Expect(Await(Unfound, 2000) and (GetTickCount64 - T < LspGiveUpLimit), 'completion works meanwhile');
    Command('Find References');
    Command('Hover Information');
    Expect(Await(Unfound, 2000) and Status('hover') and (GetTickCount64 - T < LspGiveUpLimit), 'also while a search waits, which it replaces');
    Command('Goto Implementation');
    Seen := MainForm.Statusbar.SimpleText;
    Expect(not ContainsText(Seen, 'still answering'), 'and so does the definition');
    Expect(Await(Moved, 2000), 'which answers');
    Caret(4);
    Command('Find References');
    Expect(Await(Used, 6000), 'a search started then is answered when the limit has passed');
    Expect(S is TPyright, 'all with the session of Pyright');
    LspGiveUpLimit := Hold;

    // What a list of uses may lack stands in the list.
    Path := Dir + 'guard.cpp';
    MainForm.OpenFile(Path);
    Expect(Await(Ready, 15000) and (S is TClangd), 'the C++ peer is ready');
    E := MainForm.Editor;
    Caret(3);
    Command('Find References');
    Expect(Await(Used, 5000) and (MainForm.FindOutput.Count = 2) and (Pos('Only open files', MainForm.FindOutput.Items[1]) = 1),
      'without an index the list says what was searched');
    Expect(not ContainsText(MainForm.FindOutput.Items.Text, 'incomplete') and not Status('incomplete'), 'a short list is not called cut');
    Choose(1);
    Expect(E.Text.CaretY = 3, 'that row leads nowhere');
    Choose(0);
    Expect(E.Text.CaretY = 7, 'the use above it does');
    MainForm.Statusbar.SimpleText := '';
    Caret(3);
    Tell('t/heavy', TJSONObject.Create(['bytes', Many]));
    Command('Find References');
    Expect(Await(Used, 20000) and Status('may be incomplete'), 'a list at the limit is called incomplete');
    MainForm.Statusbar.SimpleText := 'something else';
    Seen := MainForm.FindOutput.Items[0];
    I := MainForm.FindOutput.Count - 2;
    Expect((I >= 2000) and (Pos('This list may be incomplete: ' + IntToStr(I) + ' uses shown', Seen) = 1) and ContainsText(Seen, '2000') and
      ContainsText(Seen, 'missing'), 'above the uses, also when the status bar has moved on: "' + Seen + '"');
    Choose(0);
    Expect(Status('something else') and (E.Text.CaretY = 3), 'that row leads nowhere either');
    Seen := MainForm.FindOutput.Items[1];
    Choose(1);
    Expect(Status('The file no longer exists: ' + Copy(Seen, 1, Pos('  ', Seen) - 1)), 'and each use still leads to its own place');
    Caret(3);
    Command('Goto Implementation');
    Await(Moved, 5000);
    Choose(1);
    Expect(Status('The file no longer exists: ' + Copy(Seen, 1, Pos('  ', Seen) - 1)), 'also after a jump to somewhere else');

    // Every failed command says so, and the next one works.
    Caret(3);
    for Text in Commands do begin
      MainForm.Statusbar.SimpleText := '';
      Tell('t/error', nil);
      Command(Text);
      if Text = 'Hover Information' then begin
        Await(Refused, 500);
        Expect(MainForm.Language.SignatureTip.Visible and ContainsText(MainForm.Language.SignatureTip.Caption, 'the peer refuses'), Text + ' shows its error');
      end else Expect(Await(Refused, 5000), Text + ' shows its error');
      Escape;
      Caret(3);
      Command('Find References');
      Expect(Await(Used, 5000), 'and the next command works');
    end;

    // A silent server is replaced, and unsaved text stays unsaved.
    LspStallNotice := 500;
    LspStallLimit := 1500;
    Lease := S.Lease;
    Tell('t/deaf', TJSONObject.Create(['ms', 60000]));
    E.Text.TextBetweenPoints[Point(1, 1), Point(1, 1)] := StringOfChar('a', 300000) + #13#10;
    T := GetTickCount64 + 700;
    while GetTickCount64 < T do begin Application.ProcessMessages; Sleep(5) end;
    E.Text.TextBetweenPoints[Point(1, 1), Point(1, 1)] := 'typed while it is silent é'#13#10;
    Expect(Await(Replaced, 20000), 'a silent server is replaced');
    Expect(E.Text.Modified and (ServerText = E.BufferText) and (Pos('typed while it is silent é'#13#10'aaa', E.BufferText) = 1) and
      (TFile.ReadAllText(Path) <> E.BufferText), 'it has the unsaved text, which is still unsaved');
    Caret(5);
    Command('Find References');
    Expect(Await(Used, 5000), 'and commands work again');

    // A server that never stops working needs the user.
    Tell('t/busy', TJSONObject.Create(['ms', 60000]));
    E.Text.TextBetweenPoints[Point(1, 1), Point(1, 1)] := StringOfChar('b', 300000) + #13#10;
    Expect(Await(Busy, 5000), 'a server that works on is called busy: ' + MainForm.LanguageStatus.Caption);
    Caret(5);
    Command('Find References');
    Expect(Status('is busy') and Status('turn "Use clangd" off and on again in Tools > Editor Options'), 'a command then says how to restart it');
    Lease := S.Lease;
    MainForm.Language.Configure(False, False, False, ParamStr(0));
    MainForm.Language.Configure(True, False, False, ParamStr(0));
    Expect(Await(Replaced, 15000) and (ServerText = E.BufferText) and E.Text.Modified, 'which works, with the current text');
  finally
    LspStallNotice := Notice;
    LspStallLimit := Limit;
    LspGiveUpLimit := Hold;
    MainForm.Free;
    MainForm := nil;
    SetEnvironmentVariable(Mark, nil);
  end;
end;

end.
