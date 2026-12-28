// Pump first. Recheck the visible result before any blocking wait.
procedure WaitForInput;
var None: THandle;
begin
  None := 0;
  MsgWaitForMultipleObjects(0, None, False, 1, QS_ALLINPUT);
end;

function TBench.Completion(Expect: Integer; const First: String): Double;
var T: QWord; L: TListBox; EndStamp: Int64;
begin
  L := MainForm.Language.CompletionList;
  Need(not L.Visible, 'no popup before');
  Stall.Arm;
  try
    T0 := Counter;
    WireAttemptInput(TSessionAccess(Session(MainFile)).Client, T0);
    WireArmVisible(TSessionAccess(Session(MainFile)).Client, 'textDocument/completion');
    MenuPath('Search|Code Completion').Click;
    T := GetTickCount64 + 10000;
    while not L.Visible and (GetTickCount64 < T) do begin
      Application.ProcessMessages;
      if not L.Visible then WaitForInput;
    end;
    L.Update;
    EndStamp := Counter;
    Result := Ms(EndStamp - T0);
    WireAttemptMeasure(TSessionAccess(Session(MainFile)).Client, EndStamp, 0);
  finally Stall.Finish end;
  if L.Visible then WireVisible(TSessionAccess(Session(MainFile)).Client, 'textDocument/completion');
  Need(L.Visible, 'completion popup, status ' + MainForm.Statusbar.SimpleText);
  if Expect > 0 then Need((L.Count = Expect) and (Pos(First, L.Items[0]) = 1), 'exact completion')
  else Need(Pos(First, L.Items.Text) > 0, 'completion has ' + First + ': ' + L.Items.Text);
  MainForm.Language.Dismiss(nil);
end;

function TBench.Definition(Line, Col: Integer): Double;
var T: QWord; Other: TEditor; EndStamp: Int64;
begin
  Other := MainForm.FindEditor(OtherFile);
  Other.Text.LogicalCaretXY := Point(1, 1);
  Stall.Arm;
  try
    T0 := Counter;
    WireAttemptInput(TSessionAccess(Session(MainFile)).Client, T0);
    WireArmVisible(TSessionAccess(Session(MainFile)).Client, 'textDocument/definition');
    MenuPath('Search|Goto Implementation').Click;
    T := GetTickCount64 + 10000;
    while (MainForm.Editor <> Other) and (GetTickCount64 < T) do begin
      Application.ProcessMessages;
      if MainForm.Editor <> Other then WaitForInput;
    end;
    Other.Text.Update;
    EndStamp := Counter;
    Result := Ms(EndStamp - T0);
    WireAttemptMeasure(TSessionAccess(Session(MainFile)).Client, EndStamp, 0);
  finally Stall.Finish end;
  if MainForm.Editor = Other then WireVisible(TSessionAccess(Session(MainFile)).Client, 'textDocument/definition');
  Need((MainForm.Editor = Other) and (Other.Text.LogicalCaretXY.Y = Line) and (Other.Text.LogicalCaretXY.X = Col),
    'definition destination ' + MainForm.Statusbar.SimpleText);
end;

// A definition right after a typed character. The change must reach the server first.
function TBench.EditNow(Line, Col: Integer): Double;
var T: QWord; Other: TEditor; Before: String; Version: Integer;
begin
  Other := MainForm.FindEditor(OtherFile);
  Other.Text.LogicalCaretXY := Point(1, 1);
  Before := Main.BufferText;
  Caret('total = ', 'total = ', 8);
  Application.ProcessMessages;
  ThinkMs := 0;
  Stall.Arm;
  try
    T0 := Counter;
    Main.Text.CommandProcessor(ecChar, ' ', nil);
    Main.Text.Update;
    {$IFNDEF CONTROL}Broker.NoteInput;{$ENDIF}
    Main.Text.LogicalCaretXY := Point(Pos('mix(', Main.Text.LineText) + 1, Main.Text.CaretY);
    WireArmVisible(TSessionAccess(Session(MainFile)).Client, 'textDocument/definition');
    MenuPath('Search|Goto Implementation').Click;
    T := GetTickCount64 + 10000;
    while (MainForm.Editor <> Other) and (GetTickCount64 < T) do begin
      Application.ProcessMessages;
      if MainForm.Editor <> Other then WaitForInput;
    end;
    Other.Text.Update;
    Result := Ms(Counter - T0) - ThinkMs;
  finally Stall.Finish end;
  if MainForm.Editor = Other then WireVisible(TSessionAccess(Session(MainFile)).Client, 'textDocument/definition');
  Need((MainForm.Editor = Other) and (Other.Text.LogicalCaretXY.Y = Line) and (Other.Text.LogicalCaretXY.X = Col),
    'definition after an edit ' + MainForm.Statusbar.SimpleText);
  Version := Session(MainFile).DocumentVersion(MainFile);
  while Main.Text.CanUndo and (Main.BufferText <> Before) do Main.Text.Undo;
  Need(Main.BufferText = Before, 'the text is restored');
  Main.Text.Modified := False;
  T := GetTickCount64 + 10000;
  while (Session(MainFile).DocumentVersion(MainFile) = Version) and (GetTickCount64 < T) do Spin;
  Need(Session(MainFile).DocumentVersion(MainFile) <> Version, 'the server has the old text again');
end;

// At a place without any. The answer is shown in the status bar.
function TBench.CodeAction: Double;
const Answer = 'No code action';
var T: QWord;
begin
  MainForm.Statusbar.SimpleText := '';
  Stall.Arm;
  try
    T0 := Counter;
    WireArmVisible(TSessionAccess(Session(MainFile)).Client, 'textDocument/codeAction');
    MenuPath('Search|Code Actions').Click;
    T := GetTickCount64 + 10000;
    while (Pos(Answer, MainForm.Statusbar.SimpleText) <> 1) and (GetTickCount64 < T) do begin
      Application.ProcessMessages;
      if Pos(Answer, MainForm.Statusbar.SimpleText) <> 1 then WaitForInput;
    end;
    MainForm.Statusbar.Update;
    Result := Ms(Counter - T0);
  finally Stall.Finish end;
  if Pos(Answer, MainForm.Statusbar.SimpleText) = 1 then WireVisible(TSessionAccess(Session(MainFile)).Client, 'textDocument/codeAction');
  Need(Pos(Answer, MainForm.Statusbar.SimpleText) = 1, 'code actions: ' + MainForm.Statusbar.SimpleText);
end;

// The jump was made before, outside the attempt.
function TBench.GoBack: Double;
begin
  Need(MainForm.Editor <> Main, 'a place to go back from');
  {$IFNDEF CONTROL}FillChar(Stages, SizeOf(Stages), 0);{$ENDIF}
  Stall.Arm;
  try
    T0 := Counter;
    MenuPath('Search|Navigate Back').Click;
    MainForm.Editor.Text.Update;
    Result := Ms(Counter - T0);
  finally Stall.Finish end;
  Need((MainForm.Editor = Main) and (Pos('total = ', Main.Text.LineText) > 0), 'back at the call');
end;

// A definition in a second project, which has a server of its own.
function TBench.OtherRoot: Double;
var T: QWord; E: TEditor;
begin
  E := MainForm.FindEditor(SecondFile);
  Need(MainForm.Editor = E, 'the second project is in front');
  Need(E.Text.CaretY = 3, 'the caret is at the call');
  Stall.Arm;
  try
    T0 := Counter;
    WireArmVisible(TSessionAccess(Session(SecondFile)).Client, 'textDocument/definition');
    MenuPath('Search|Goto Implementation').Click;
    T := GetTickCount64 + 10000;
    while (E.Text.CaretY <> 1) and (GetTickCount64 < T) do begin
      Application.ProcessMessages;
      if E.Text.CaretY <> 1 then WaitForInput;
    end;
    E.Text.Update;
    Result := Ms(Counter - T0);
  finally Stall.Finish end;
  if MainForm.Editor = E then WireVisible(TSessionAccess(Session(SecondFile)).Client, 'textDocument/definition');
  Need((MainForm.Editor = E) and (E.Text.CaretY = 1), 'definition in the second project ' + MainForm.Statusbar.SimpleText);
end;

function TBench.Hover(const Expect: String): Double;
var T: QWord; Tip: TStaticText;
begin
  Tip := MainForm.Language.SignatureTip;
  Need(not Tip.Visible, 'no tip before');
  Stall.Arm;
  try
    T0 := Counter;
    WireArmVisible(TSessionAccess(Session(MainFile)).Client, 'textDocument/hover');
    MenuPath('Search|Hover Information').Click;
    T := GetTickCount64 + 10000;
    while not Tip.Visible and (GetTickCount64 < T) do begin
      Application.ProcessMessages;
      if not Tip.Visible then WaitForInput;
    end;
    Tip.Update;
    Result := Ms(Counter - T0);
  finally Stall.Finish end;
  if Tip.Visible then WireVisible(TSessionAccess(Session(MainFile)).Client, 'textDocument/hover');
  Need(Tip.Visible and (Pos(Expect, Tip.Caption) > 0), 'hover shows ' + Expect + ': ' + Tip.Caption + ' ' + MainForm.Statusbar.SimpleText);
  MainForm.Language.Dismiss(nil);
end;

procedure TBench.EnterName(Data: PtrInt);
var Form: TCustomForm; I: Integer;
begin
  Form := Screen.ActiveCustomForm;
  if (Form = nil) or (Form.Caption <> 'Rename Symbol') or not Form.Visible then begin
    Inc(Popups);
    if Popups < 1000 then Application.QueueAsyncCall(EnterName, 0);
    Exit;
  end;
  Form.Update;
  Stall.DialogMs := Ms(Counter - T0);
  for I := 0 to Form.ComponentCount - 1 do
    if Form.Components[I] is TEdit then TEdit(Form.Components[I]).Text := NewName;
  // A short graph request has to begin here or even later, just before the rename
  // request. Else its answer is over by then. The wait is the same without a graph
  // and not part of the time.
  if DialogWait >= 0 then Think(DialogWait, True);
  Accepted := Counter;
  Form.ModalResult := mrOK;
end;

procedure TBench.Think(Wait: Double; Messages: Boolean);
var Began: Int64;
begin
  Began := Counter;
  if AskLate then Press(LateMethod, LateParams, False);
  Pause(Wait, Messages);
  ThinkMs := Ms(Counter - Began);
end;

// No messages here: the command is on the stack.
procedure TBench.BeforeRequest(const Method: String);
begin
  if (LastWait >= 0) and ((Method = 'textDocument/rename') or
    (Method = 'textDocument/definition') and (Current = 'edit-now')) then Think(LastWait, False);
end;

procedure TBench.FormShown(Sender: TObject; Form: TCustomForm);
begin
  if (Form <> nil) and (Form.Caption = PreviewCaption) and Form.Visible and (Shown = 0) then begin
    Form.Update;
    Shown := Counter;
    Stall.Finish;
    Application.QueueAsyncCall(ClosePreview, 0);
  end;
end;

procedure TBench.ClosePreview(Data: PtrInt);
var I, K, N: Integer; Form: TCustomForm;
begin
  for I := 0 to Screen.CustomFormCount - 1 do begin
    Form := Screen.CustomForms[I];
    if Form.Caption <> PreviewCaption then Continue;
    Preview := '';
    for K := 0 to Form.ComponentCount - 1 do
      if Form.Components[K] is TTreeView then
        for N := 0 to TTreeView(Form.Components[K]).Items.Count - 1 do
          Preview := Preview + Trim(TTreeView(Form.Components[K]).Items[N].Text) + '|';
    Form.ModalResult := mrCancel;
  end;
end;

function TBench.Rename(const Expect: String): Double;
var T: QWord; Before: String;
begin
  Shown := 0;
  Popups := 0;
  Preview := '';
  ThinkMs := 0;
  Accepted := 0;
  Before := Main.BufferText;
  Application.QueueAsyncCall(EnterName, 0);
  Stall.Arm;
  T0 := Counter;
  WireAttemptInput(TSessionAccess(Session(MainFile)).Client, T0);
  WireArmVisible(TSessionAccess(Session(MainFile)).Client, 'textDocument/rename');
  MenuPath('Search|Rename Symbol').Click;
  T := GetTickCount64 + 10000;
  while (Preview = '') and (GetTickCount64 < T) do begin
    Application.ProcessMessages;
    if Preview = '' then WaitForInput;
  end;
  Result := Ms(Shown - T0) - ThinkMs;
  if Shown > 0 then WireAttemptMeasure(TSessionAccess(Session(MainFile)).Client, Shown, ThinkMs);
  Application.ProcessMessages;
  Need((Stall.DialogMs > 0) and (Stall.DialogMs <= Result), 'rename dialog before preview');
  if Shown > 0 then WireVisible(TSessionAccess(Session(MainFile)).Client, 'textDocument/rename');
  Need((Shown > 0) and (Preview = Expect), 'exact preview, got ' + Preview + ' ' + MainForm.Statusbar.SimpleText);
  Need((Main.BufferText = Before) and not Main.Text.Modified, 'a cancelled preview changes nothing');
end;

