// SPDX-License-Identifier: GPL-2.0-or-later
// The results list in the main window: texts, places and cost of long lists. Run it on
// the hidden desktop only: EditorTests --result-lists -c <profile folder>
unit ResultListTests;

{$mode delphi}{$H+}

interface

type TResultCheck = procedure(OK: Boolean; const Name: String);

procedure TestResultLists(const Dir: String; Check: TResultCheck);

implementation

uses Windows, SysUtils, Classes, Math, Forms, Controls, StdCtrls, ExtCtrls, Graphics, Menus, StrUtils, LCLType, FpcFiles, LspClient, LspSession,
  FolderSearch, LclMain, LclEditor, LclLanguage, LclResultList;

type
  TOpenActions = class(TLanguageActions);
  // Fills in Find in Files, which waits for its user.
  TFindUser = class
    Text, Folder: String;
    Seen: Boolean;
    procedure Answer(Sender: TObject);
  end;

procedure TFindUser.Answer(Sender: TObject);
var F: TCustomForm; I, N: Integer;
begin
  F := Screen.ActiveCustomForm;
  if not Assigned(F) or (F.Caption <> 'Find in Files') then Exit;
  TTimer(Sender).Enabled := False;
  Seen := True;
  N := 0;
  for I := 0 to F.ControlCount - 1 do
    if F.Controls[I] is TEdit then begin
      if N = 0 then TEdit(F.Controls[I]).Text := Text;
      if N = 1 then TEdit(F.Controls[I]).Text := Folder;
      Inc(N);
    end;
  F.ModalResult := mrOK;
end;

function Cpu: Int64; // ms of this thread, whatever else the machine does
var C, X, K, U: TFileTime;
begin
  GetThreadTimes(GetCurrentThread, C, X, K, U);
  Result := (Int64(K) + Int64(U)) div 10000;
end;

procedure TestResultLists(const Dir: String; Check: TResultCheck);
const
  Files = 2000;
  Above = 'This list may be incomplete';
  Below = 'Only open files were searched';
var
  L: TOpenActions;
  List: TResultList;
  Places: TLspLocations;
  E: TEditor;
  I, J, Row: Integer;
  OK: Boolean;
  T: Int64;
  S: String;
  Sizes: array[0..3] of Int64;
  User: TFindUser;
  Timer: TTimer;
  Picture: TBitmap;
  Sources: TSourceLines;

  Before: PtrUInt;
  Key: TUTF8Char;

  procedure Expect(OK: Boolean; const Name: String); begin Check(OK, 'result list: ' + Name) end;
  function Name(I: Integer): String; begin Result := Dir + Format('many\file%.4d.cpp', [I]) end;
  function Follow(Row: Integer): String;
  begin
    MainForm.Statusbar.SimpleText := '';
    List.ItemIndex := Row;
    List.OnDblClick(List);
    Result := MainForm.Editor.FileName + ':' + IntToStr(MainForm.Editor.Text.CaretY);
  end;
  procedure Pump;
  var I: Integer;
  begin
    for I := 1 to 20 do Application.ProcessMessages;
  end;
  procedure Make(Count: Integer; const Folder: String);
  var I: Integer; Names: array[0..96] of String;
  begin
    for I := 0 to 96 do Names[I] := Folder + Format('f%.2d.h', [I]);
    Places := nil;
    SetLength(Places, Count);
    for I := 0 to Count - 1 do begin
      Places[I] := Default(TLspLocation);
      Places[I].FileName := Names[Int64(I) * 97 div Count];
      Places[I].Line := I + 1;
      Places[I].Char := 5;
    end;
  end;
  function Native(Row: Integer): String; // what another program reads
  var W: UnicodeString;
  begin
    SetLength(W, SendMessageW(List.Handle, LB_GETTEXTLEN, Row, 0));
    SendMessageW(List.Handle, LB_GETTEXT, Row, LPARAM(PWideChar(W)));
    Result := UTF8Encode(W);
  end;

begin
  ForceDirectories(Dir + 'many');
  for I := 0 to Files - 1 do TFile.WriteAllText(Name(I), Format('first %d'#13#10'  int é%d = 0;'#13#10'third'#13#10, [I, I]));
  TFile.WriteAllText(Dir + 'open.cpp', 'one'#13#10'two'#13#10'three'#13#10);
  TFile.WriteAllText(Dir + 'wide.cpp', 'x'#13#10'  ' + StringOfChar('w', 300) + #13#10);
  Application.CreateForm(TMainForm, MainForm);
  try
    MainForm.Show;
    MainForm.Language.Configure(False, False, False, ParamStr(0));
    L := TOpenActions(MainForm.Language);
    List := MainForm.FindOutput;
    MainForm.OpenFile(Dir + 'open.cpp');
    E := MainForm.Editor;
    E.Text.TextBetweenPoints[Point(1, 2), Point(4, 2)] := 'unsaved';

    // 2,000 files, with the kinds of place a row can have at the start and the end.
    SetLength(Places, Files + 5);
    for I := 0 to High(Places) do Places[I] := Default(TLspLocation);
    for I := 0 to Files - 1 do begin
      Places[I + 2].FileName := Name(I);
      Places[I + 2].Line := 2;
      Places[I + 2].Char := 7;
    end;
    Places[0].FileName := UpperCase(Dir) + 'open.cpp'; Places[0].Line := 2; Places[0].Char := 1;
    Places[1].FileName := Dir + 'wide.cpp'; Places[1].Line := 2; Places[1].Char := 3;
    Places[Files + 2].FileName := Dir + 'none.cpp'; Places[Files + 2].Line := 1; Places[Files + 2].Char := 1;
    Places[Files + 3].FileName := Name(5); Places[Files + 3].Line := 99; Places[Files + 3].Char := 1;
    Places[Files + 4].FileName := Name(7); Places[Files + 4].Line := 1; Places[Files + 4].Char := 2;
    T := Cpu;
    L.ShowLocations(Places, Above, Below);
    Pump;
    T := Cpu - T;
    Expect((List.Count = Files + 7) and (SendMessageW(List.Handle, LB_GETCOUNT, 0, 0) = Files + 7), 'a row for every place, the warning and the remark');
    Expect((L.Sources.Reads > 0) and (L.Sources.Reads < 200) and (T < 1000), Format('only the files on screen are read (%d, %d ms)', [L.Sources.Reads, T]));
    Expect((List.Items[0] = Above) and (List.Items[Files + 6] = Below) and (List.ItemIndex = -1), 'the warning is first and the remark last');
    // Typing now must not move the texts.
    E.Text.TextBetweenPoints[Point(1, 1), Point(1, 1)] := 'later'#13#10;
    Expect(List.Items[1] = UpperCase(Dir) + 'open.cpp  2:1   unsaved', 'an open file shows what its editor had: ' + List.Items[1]);
    Expect(List.Items[2] = Dir + 'wide.cpp  2:3   ' + StringOfChar('w', 200), 'a source line has 200 characters at most');
    OK := True;
    for I := 0 to Files - 1 do
      if List.Items[I + 3] <> Format('%s  2:7   int é%d = 0;', [Name(I), I]) then OK := False;
    Expect(OK, 'the text of every row');
    Expect((List.Items[Files + 3] = Dir + 'none.cpp  1:1   ') and (List.Items[Files + 4] = Name(5) + '  99:1   ') and
      (List.Items[Files + 5] = Name(7) + '  1:2   first 7'), 'a file or a line that is missing has no text');
    Expect((Native(0) = Above) and (Native(3) = List.Items[3]) and (Native(Files + 6) = Below) and
      (SendMessageW(List.Handle, LB_GETTEXTLEN, Files + 7, 0) = LB_ERR), 'other programs read the same texts');
    S := MainForm.Editor.FileName + ':' + IntToStr(MainForm.Editor.Text.CaretY);
    Expect((Follow(0) = S) and (Follow(Files + 6) = S), 'the warning and the remark lead nowhere');
    Expect(Follow(3) = Name(0) + ':2', 'the first file: ' + Follow(3));
    Expect(Follow(3 + Files div 2) = Name(Files div 2) + ':2', 'the middle');
    Expect(Follow(Files + 5) = Name(7) + ':1', 'the last');
    Follow(Files + 3);
    Expect(ContainsText(MainForm.Statusbar.SimpleText, 'no longer exists'), 'a missing file says so');

    // The rows that come into view get their lines, a few files at a time.
    List.TopIndex := 1000;
    Pump;
    Row := List.TopIndex;
    I := L.Sources.Reads;
    S := List.Items[Row];
    Expect((Row >= 990) and ContainsText(S, 'int é') and (L.Sources.Reads = I), 'rows scrolled into view have their lines');
    List.ItemIndex := Row;
    RecreateWnd(List);
    Pump;
    Expect((List.ItemIndex = Row) and (List.TopIndex = Row) and (List.Items[Row] = S) and (List.Count = Files + 7), 'a new window keeps the rows and the place');
    if MainForm.WindowState <> wsMinimized then begin
      Picture := TBitmap.Create;
      try
        Picture.PixelFormat := pf24bit;
        Picture.SetSize(List.Width, List.Height);
        SendMessage(List.Handle, WM_PRINT, Picture.Canvas.Handle, PRF_CLIENT or PRF_NONCLIENT or PRF_ERASEBKGND);
        Picture.Canvas.Pixels[0, 0] := Picture.Canvas.Pixels[0, 0];
        Picture.SaveToFile(Dir + 'list.bmp');
      finally Picture.Free end;
    end;

    // Another list while this one is on screen; no warning or remark now.
    SetLength(Places, 0);
    SetLength(Places, 2);
    Places[0].FileName := Name(3); Places[0].Line := 3; Places[0].Char := 1;
    Places[1].FileName := Name(4); Places[1].Line := 1; Places[1].Char := 1;
    L.ShowLocations(Places);
    Pump;
    Expect((List.Count = 2) and (List.ItemIndex = -1) and (List.TopIndex = 0) and (List.Items[0] = Name(3) + '  3:1   third'), 'the next list replaces it');
    Expect((Follow(1) = Name(4) + ':1') and (Follow(0) = Name(3) + ':3'), 'and leads to its own places');
    List.Clear;
    Pump;
    Expect((List.Count = 0) and (List.ItemIndex = -1) and (SendMessageW(List.Handle, LB_GETCOUNT, 0, 0) = 0), 'an empty list');
    List.OnDblClick(List);
    L.ShowLocations(nil, Above);
    Expect((List.Count = 1) and (List.Items[0] = Above), 'a warning alone');

    // The cost grows with the number of rows, whatever the length of the paths.
    for J := 0 to 3 do begin
      Make(IfThen(Odd(J), 120000, 30000), 'C:\none\' + IfThen(J < 2, '', DupeString(StringOfChar('d', 99) + '\', 4)));
      List.Clear;
      Before := GetFPCHeapStatus.CurrHeapUsed;
      T := Cpu;
      L.ShowLocations(Places, Above, Below);
      Pump;
      Sizes[J] := Cpu - T;
      Before := GetFPCHeapStatus.CurrHeapUsed - Before;
      Row := Length(Places);
      Expect((List.Count = Row + 2) and (List.Items[0] = Above) and (List.Items[Row + 1] = Below) and
        (List.Items[1] = Places[0].FileName + '  1:5   ') and (List.Items[Row] = Places[Row - 1].FileName + Format('  %d:5   ', [Row])),
        Format('%d rows with paths of %d characters: %d ms, %d KiB', [Row, Length(Places[0].FileName), Sizes[J], Before div 1024]));
      Expect(Before < 1024 * 1024, 'which copies no texts');
      List.TopIndex := Row - 1;
      List.ItemIndex := Row div 2;
      T := Cpu;
      Pump;
      Expect(Cpu - T < 1000, 'and is shown at once');
      Key := 'z';
      T := Cpu;
      List.UTF8KeyPress(Key);
      Expect((Cpu - T < 2000) and (List.ItemIndex = Row div 2), Format('a letter no row starts with (%d ms)', [Cpu - T]));
      Key := 't';
      List.UTF8KeyPress(Key);
      Expect(List.ItemIndex = 0, 'a letter leads to the next row that starts with it');
      Follow(Row);
      Expect(MainForm.Statusbar.SimpleText = 'The file no longer exists: ' + Places[Row - 1].FileName, 'its last place is reached');
    end;
    // 4 times the rows took over 16 times as long before.
    Expect((Sizes[1] <= Sizes[0] * 8 + 100) and (Sizes[3] <= Sizes[2] * 8 + 100) and (Max(Sizes[1], Sizes[3]) < 5000),
      Format('four times the rows: %d to %d ms, long paths %d to %d ms', [Sizes[0], Sizes[1], Sizes[2], Sizes[3]]));

    // Find in Files uses the same list afterwards.
    User := TFindUser.Create;
    Timer := TTimer.Create(nil);
    try
      User.Text := 'int é1234 ';
      User.Folder := Dir + 'many';
      Timer.Interval := 50;
      Timer.OnTimer := User.Answer;
      for I := 0 to MainForm.MainMenu.Items.Count - 1 do
        for J := 0 to MainForm.MainMenu.Items[I].Count - 1 do
          if StartsText('Find in Files', StringReplace(MainForm.MainMenu.Items[I].Items[J].Caption, '&', '', [])) then
            MainForm.MainMenu.Items[I].Items[J].Click;
      T := GetTickCount64;
      while FolderSearchRunning and (GetTickCount64 - QWord(T) < 30000) do begin Application.ProcessMessages; Sleep(5) end;
      Pump;
      Expect(User.Seen and (List.Count = 1) and (List.Items[0] = Name(1234) + '  2:3  int é1234 = 0;') and (Native(0) = List.Items[0]),
        'a folder search afterwards');
      Expect(Follow(0) = Name(1234) + ':2', 'whose match opens');
    finally Timer.Free; User.Free end;

    // Matches that arrive later leave the selection and the place alone.
    List.Clear;
    List.Items.BeginUpdate;
    for I := 1 to 5000 do List.Items.Add('match ' + IntToStr(I));
    List.Items.EndUpdate;
    List.ItemIndex := 3000;
    List.TopIndex := 2990;
    for I := 5001 to 5100 do List.Items.Add('match ' + IntToStr(I));
    Pump;
    Expect((List.ItemIndex = 3000) and (List.TopIndex = 2990) and (List.Count = 5100) and (List.Items[5099] = 'match 5100') and
      (Native(3000) = 'match 3001'), 'more rows below keep the selection');
    L.ShowLocations(Places, Above, Below); // closed with such a list
  finally
    MainForm.Free;
    MainForm := nil;
  end;

  Sources := TSourceLines.Create(nil);
  try
    Sources.Limit := 1000;
    OK := True;
    for I := 0 to 99 do OK := OK and Sources.Line(Name(I), 1, True, S) and (S = 'first ' + IntToStr(I));
    Expect(OK and (Sources.Reads = 100) and (Sources.Bytes <= 1000), 'texts of files read are limited');
    OK := Sources.Line(Name(99), 3, False, S) and (S = 'third');
    Expect(OK and not Sources.Line(Name(0), 1, False, S) and (S = ''), 'and are not read again unless allowed');
    Expect(Sources.Line(Name(0), 1, True, S) and (S = 'first 0') and (Sources.Reads = 101), 'then they are');
  finally Sources.Free end;
end;

end.
