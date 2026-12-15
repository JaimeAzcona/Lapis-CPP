// SPDX-License-Identifier: GPL-2.0-or-later
unit LclTodo;

{$mode delphi}{$H+}

interface

uses Windows, Classes, SysUtils, Forms, Controls, StdCtrls, ExtCtrls, LCLType;

const TodoLimit = 2000;

type
  TTodoSource = record
    Path, DisplayName, Text: String;
    Python, HasText: Boolean;
  end;
  TTodoHit = record
    SourceIndex, Line: Integer;
    Text: String;
  end;
  TTodoHits = TArray<TTodoHit>;

function TodoSourceType(const Path: String; out Python: Boolean): Boolean;
function ScanTodoText(const Text: String; Python: Boolean; Limit: Integer; Stop: TThread = nil): TTodoHits;

type
  TTodoWorker = class(TThread)
  private
    FSources: TArray<TTodoSource>;
  protected
    procedure Execute; override;
  public
    Hits: TTodoHits;
    Note: String;
    constructor Create(const Sources: TArray<TTodoSource>);
  end;

  TTodoDialog = class(TForm)
  private
    FWorker: TTodoWorker;
    FTimer: TTimer;
    FList: TListBox;
    FInfo: TLabel;
    FOpen, FCancel: TButton;
    FHits: TTodoHits;
    FStopping: Boolean;
    procedure Tick(Sender: TObject);
    procedure Stop(Sender: TObject);
    procedure OpenHit(Sender: TObject);
    procedure ListKey(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure Closing(Sender: TObject; var CanClose: Boolean);
  public
    constructor CreateFor(const Sources: TArray<TTodoSource>);
    destructor Destroy; override;
    function Selected(out Hit: TTodoHit): Boolean;
  end;

implementation

uses SynHighlighterCpp, SynHighlighterPython, SynEditHighlighter, FpcFiles, EditorPositions, LConvEncoding;

type TThreadAccess = class(TThread);

function TodoSourceType(const Path: String; out Python: Boolean): Boolean;
var Ext: String;
begin
  Ext := LowerCase(ExtractFileExt(Path));
  Python := (Ext = '.py') or (Ext = '.pyw') or (Ext = '.pyi');
  Result := Python or (Ext = '.c') or (Ext = '.cc') or (Ext = '.cpp') or (Ext = '.cxx') or
    (Ext = '.c++') or (Ext = '.h') or (Ext = '.hh') or (Ext = '.hpp') or (Ext = '.hxx') or (Ext = '.h++');
end;

function ScanTodoText(const Text: String; Python: Boolean; Limit: Integer; Stop: TThread): TTodoHits;
var Lex: TSynCustomHighlighter; Lines: TStringList; I, P, N: Integer; Token, Upper: String;
  Comment: Boolean; H: TTodoHit;
  function WordChar(C: Char): Boolean;
  begin Result := (C in ['a'..'z', 'A'..'Z', '0'..'9', '_']) end;
  function MarkerAt(const S: String; AtPos: Integer): Integer;
  begin
    Result := 0;
    if (AtPos > 1) and WordChar(S[AtPos - 1]) then Exit;
    if Copy(S, AtPos, 4) = 'TODO' then Result := 4
    else if Copy(S, AtPos, 5) = 'FIXME' then Result := 5;
    if (Result > 0) and (AtPos + Result <= Length(S)) and WordChar(S[AtPos + Result]) then Result := 0;
  end;
begin
  Result := nil;
  if Limit <= 0 then Exit;
  Lines := TStringList.Create;
  if Python then Lex := TSynPythonSyn.Create(nil) else Lex := TSynCppSyn.Create(nil);
  try
    Lines.Text := Text;
    Lex.ResetRange;
    for I := 0 to Lines.Count - 1 do begin
      if Assigned(Stop) and TThreadAccess(Stop).Terminated then Exit;
      Lex.SetLine(Lines[I], I);
      while not Lex.GetEol do begin
        if Python then Comment := TSynPythonSyn(Lex).GetTokenKind = Ord(SynHighlighterPython.tkComment)
        else Comment := TSynCppSyn(Lex).GetTokenID = SynHighlighterCpp.tkComment;
        if Comment then begin
          Token := Lex.GetToken;
          Upper := UpperCase(Token);
          P := 1;
          while P <= Length(Upper) do begin
            N := MarkerAt(Upper, P);
            if N = 0 then Inc(P)
            else begin
              H.SourceIndex := -1;
              H.Line := I + 1;
              H.Text := Trim(Copy(Token, P, MaxInt));
              Result := Result + [H];
              if Length(Result) >= Limit then Exit;
              Inc(P, N);
            end;
          end;
        end;
        Lex.Next;
      end;
    end;
  finally Lex.Free; Lines.Free end;
end;

constructor TTodoWorker.Create(const Sources: TArray<TTodoSource>);
begin
  inherited Create(True);
  FreeOnTerminate := False;
  FSources := Copy(Sources);
end;

procedure TTodoWorker.Execute;
const MaxBytes = 2 * 1024 * 1024;
var I, J, Offset, Skipped: Integer; Text: String; Stream: TFileStream; Found: TTodoHits;
begin
  Skipped := 0;
  try
    for I := 0 to High(FSources) do begin
      if Terminated or (Length(Hits) >= TodoLimit) then Break;
      if FSources[I].HasText then Text := FSources[I].Text
      else begin
        try
          Stream := TFileStream.Create(FSources[I].Path, fmOpenRead or fmShareDenyNone);
          try
            if Stream.Size > MaxBytes then begin Inc(Skipped); Continue end;
            SetLength(Text, Stream.Size);
            if Length(Text) > 0 then Stream.ReadBuffer(Text[1], Length(Text));
          finally Stream.Free end;
          if Pos(#0, Text) > 0 then begin Inc(Skipped); Continue end;
          if Copy(Text, 1, 3) = #$EF#$BB#$BF then Delete(Text, 1, 3);
          if not TryLspOffset(Text, Length(Text) + 1, Offset) then Text := CP1252ToUTF8(Text);
        except
          Inc(Skipped);
          Continue;
        end;
      end;
      Found := ScanTodoText(Text, FSources[I].Python, TodoLimit - Length(Hits), Self);
      for J := 0 to High(Found) do Found[J].SourceIndex := I;
      Hits := Hits + Found;
    end;
    if Length(Hits) >= TodoLimit then Note := ' Result limit reached.'
    else if Skipped > 0 then Note := Format(' %d missing, unreadable or large file(s) skipped.', [Skipped]);
  except
    on E: Exception do Note := ' Search failed: ' + E.Message;
  end;
end;

constructor TTodoDialog.CreateFor(const Sources: TArray<TTodoSource>);
begin
  inherited CreateNew(Application.MainForm);
  Caption := 'TODO and FIXME';
  Position := poOwnerFormCenter;
  BorderStyle := bsDialog;
  ClientWidth := 760;
  ClientHeight := 440;
  FList := TListBox.Create(Self);
  FList.Parent := Self;
  FList.SetBounds(12, 12, 736, 354);
  FList.OnDblClick := OpenHit;
  FList.OnKeyDown := ListKey;
  FInfo := TLabel.Create(Self);
  FInfo.Parent := Self;
  FInfo.SetBounds(12, 374, 500, 52);
  FInfo.WordWrap := True;
  FInfo.Caption := 'Searching source comments...';
  FOpen := TButton.Create(Self);
  FOpen.Parent := Self;
  FOpen.SetBounds(536, 396, 96, 32);
  FOpen.Caption := 'Go to';
  FOpen.Enabled := False;
  FOpen.OnClick := OpenHit;
  FCancel := TButton.Create(Self);
  FCancel.Parent := Self;
  FCancel.SetBounds(644, 396, 104, 32);
  FCancel.Caption := 'Cancel';
  FCancel.Cancel := True;
  FCancel.OnClick := Stop;
  OnCloseQuery := Closing;
  FWorker := TTodoWorker.Create(Sources);
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 100;
  FTimer.OnTimer := Tick;
  FWorker.Start;
end;

destructor TTodoDialog.Destroy;
begin
  if Assigned(FWorker) then begin
    FWorker.Terminate;
    FWorker.WaitFor;
    FWorker.Free;
  end;
  inherited;
end;

procedure TTodoDialog.Tick(Sender: TObject);
var I: Integer;
begin
  if WaitForSingleObject(FWorker.Handle, 0) <> WAIT_OBJECT_0 then Exit;
  FTimer.Enabled := False;
  FWorker.WaitFor;
  if FStopping then begin ModalResult := mrCancel; Exit end;
  FHits := Copy(FWorker.Hits);
  FList.Items.BeginUpdate;
  try
    for I := 0 to High(FHits) do
      FList.Items.Add(Format('%s:%d  %s', [FWorker.FSources[FHits[I].SourceIndex].DisplayName,
        FHits[I].Line, FHits[I].Text]));
    if FList.Count > 0 then FList.ItemIndex := 0;
  finally FList.Items.EndUpdate end;
  FInfo.Caption := Format('%d comment(s).%s', [Length(FHits), FWorker.Note]);
  FOpen.Enabled := Length(FHits) > 0;
  FCancel.Caption := 'Close';
end;

procedure TTodoDialog.Stop(Sender: TObject);
begin
  if FTimer.Enabled then begin
    FStopping := True;
    FWorker.Terminate;
    FInfo.Caption := 'Stopping search...';
  end else ModalResult := mrCancel;
end;

procedure TTodoDialog.Closing(Sender: TObject; var CanClose: Boolean);
begin
  if FTimer.Enabled then begin
    CanClose := False;
    Stop(Self);
  end;
end;

procedure TTodoDialog.OpenHit(Sender: TObject);
begin
  if FOpen.Enabled and (FList.ItemIndex >= 0) then ModalResult := mrOk;
end;

procedure TTodoDialog.ListKey(Sender: TObject; var Key: Word; Shift: TShiftState);
begin
  if Key = VK_RETURN then begin Key := 0; OpenHit(Self) end;
end;

function TTodoDialog.Selected(out Hit: TTodoHit): Boolean;
begin
  Result := (FList.ItemIndex >= 0) and (FList.ItemIndex < Length(FHits));
  if Result then Hit := FHits[FList.ItemIndex];
end;

end.
