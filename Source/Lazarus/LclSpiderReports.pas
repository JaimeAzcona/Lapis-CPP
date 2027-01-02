// SPDX-License-Identifier: GPL-2.0-or-later
// The part of Spiderweb that shows what the language servers report: progress, the
// reports with their places, and what is not known. It exists only in builds whose
// production gate is open, see SpiderDiscovery.
unit LclSpiderReports;

{$mode delphi}{$H+}

interface

uses Classes, SysUtils, Controls, ComCtrls, ExtCtrls, StdCtrls, EditorPositions, SpiderGraph, SpiderDiscovery;

type
  TReadyCheck = function: Boolean of object;
  TReportNavigate = procedure(const Path: String; Line, Column: Integer; Encoding: TLspEncoding) of object;

  TSpiderReports = class(TPanel)
  private
    FDiscovery: TSpiderDiscovery;
    FStatus: TStaticText; // a window of its own, so that a screen reader finds it
    FAnalyze, FCancel, FResume, FOpenPlace, FOpenTarget: TButton;
    FList: TListView;
    FTimer: TTimer;
    FAll, FRows: TArray<TSpiderReport>; // as given, and each only once
    FGaps: TArray<String>;
    FDirty: Boolean;
    FListEpoch: Int64;
    FPlaced: TPoint; // the size that the controls inside have been placed for
    FLate: Boolean;
    FFilter: TReportFilter;
    FReady: TReadyCheck;
    FOnAnalyze, FOnReveal: TNotifyEvent;
    FOnNavigate: TReportNavigate;
    procedure Changed(Sender: TObject);
    procedure Timer(Sender: TObject);
    procedure RowData(Sender: TObject; Item: TListItem);
    procedure Selected(Sender: TObject; Item: TListItem; Now: Boolean);
    procedure Pressed(Sender: TObject);
    procedure Opened(Sender: TObject);
    procedure KeyPressed(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure Open(Target: Boolean);
    procedure UpdateList;
    procedure UpdateButtons;
    procedure SetFilter(const Value: TReportFilter);
  protected
    procedure AlignControls(AControl: TControl; var RemainingClientRect: TRect); override;
  public
    // Stays hidden until Ready, so that the graph is painted before these native
    // controls are made.
    constructor Create(AOwner: TComponent; Container: TWinControl; Discovery: TSpiderDiscovery;
      Ready: TReadyCheck); reintroduce;
    destructor Destroy; override;
    procedure Update; reintroduce;
    procedure Say(const Text: String); // until something changes
    property OnAnalyze: TNotifyEvent read FOnAnalyze write FOnAnalyze;
    property OnReveal: TNotifyEvent read FOnReveal write FOnReveal;
    property OnNavigate: TReportNavigate read FOnNavigate write FOnNavigate;
    // Only these reports. An empty one: those of the analysis.
    property Filter: TReportFilter read FFilter write SetFilter;
    property List: TListView read FList;
    property Status: TStaticText read FStatus;
  end;

implementation

uses Windows, StrUtils, LCLType, Generics.Collections;

const RefreshMs = 200;

function RelationText(Kind: TRelation): String;
begin
  if Kind = wrIncludes then Exit('includes');
  if Kind = wrImports then Exit('imports');
  if Kind = wrInherits then Exit('derives from');
  if Kind = wrCalls then Result := 'may call' else Result := 'uses';
end;

constructor TSpiderReports.Create(AOwner: TComponent; Container: TWinControl; Discovery: TSpiderDiscovery;
  Ready: TReadyCheck);
var Tools: TFlowPanel;

  function Button(const AName, Title: String): TButton;
  begin
    Result := TButton.Create(Self);
    Result.Name := AName;
    Result.Parent := Tools;
    Result.AutoSize := True;
    Result.Caption := Title;
    Result.OnClick := Pressed;
  end;

  procedure Column(const Title: String; Size: Integer);
  begin
    with FList.Columns.Add do begin
      Caption := Title;
      Width := Scale96ToForm(Size);
    end;
  end;

begin
  inherited Create(AOwner);
  FDiscovery := Discovery;
  FReady := Ready;
  Name := 'SpiderwebReports';
  Caption := '';
  Visible := False;
  Parent := Container;
  Align := alBottom;
  Height := Scale96ToForm(190);
  BevelOuter := bvNone;
  Tools := TFlowPanel.Create(Self);
  Tools.Parent := Self;
  Tools.Align := alTop;
  Tools.BevelOuter := bvNone;
  Tools.AutoSize := True;
  FAnalyze := Button('SpiderwebAnalyze', 'Analyze symbol at cursor');
  FCancel := Button('SpiderwebCancel', 'Cancel');
  FResume := Button('SpiderwebResume', 'Resume');
  FOpenPlace := Button('SpiderwebOpenPlace', 'Go to place');
  FOpenTarget := Button('SpiderwebOpenTarget', 'Go to target');
  FStatus := TStaticText.Create(Self);
  FStatus.Parent := Self;
  FStatus.Top := Tools.Top + Tools.Height;
  FStatus.Align := alTop;
  FStatus.AutoSize := False;
  FStatus.Height := Scale96ToForm(34);
  FStatus.ShowAccelChar := False; // a name can contain &
  FStatus.BorderSpacing.Around := Scale96ToForm(3);
  FList := TListView.Create(Self);
  FList.Name := 'SpiderwebReportList';
  FList.OwnerData := True;
  FList.ViewStyle := vsReport;
  FList.ReadOnly := True;
  FList.RowSelect := True;
  FList.HideSelection := False;
  FList.AccessibleName := 'Reports of the language servers';
  FList.OnData := RowData;
  FList.OnSelectItem := Selected;
  FList.OnDblClick := Opened;
  FList.OnKeyDown := KeyPressed;
  FList.Parent := Self;
  FList.Align := alClient;
  Column('From', 200);
  Column('Relationship', 90);
  Column('To', 200);
  Column('Place', 190);
  Column('Evidence', 620);
  FDiscovery.OnChange := Changed;
  FDirty := True;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := RefreshMs;
  FTimer.OnTimer := Timer;
end;

destructor TSpiderReports.Destroy;
begin
  if FTimer <> nil then FTimer.Enabled := False;
  if FList <> nil then FList.OnData := nil;
  FDiscovery.OnChange := nil;
  inherited Destroy;
end;

// Placing and painting the list and the buttons again takes several ms, and a window that
// is resized has much else to do. They follow with the timer, five times in a second.
procedure TSpiderReports.AlignControls(AControl: TControl; var RemainingClientRect: TRect);
begin
  if Showing and (FPlaced.X > 0) and ((FPlaced.X <> ClientWidth) or (FPlaced.Y <> ClientHeight)) then begin
    FLate := True;
    Exit;
  end;
  inherited AlignControls(AControl, RemainingClientRect);
  if Showing then FPlaced := Classes.Point(ClientWidth, ClientHeight);
end;

procedure TSpiderReports.SetFilter(const Value: TReportFilter);
begin
  if (Value.Source = FFilter.Source) and (Value.Target = FFilter.Target) and (Value.Either = FFilter.Either) and (Value.Kinds = FFilter.Kinds) then Exit;
  FFilter := Value;
  UpdateList;
  UpdateButtons;
end;

procedure TSpiderReports.Changed(Sender: TObject);
begin
  FDirty := True; // the timer shows many changes at once
end;

procedure TSpiderReports.Timer(Sender: TObject);
var Began: Int64;
begin
  if not Visible then begin
    if not FReady() then Exit;
    Visible := True;
    if Assigned(FOnReveal) then FOnReveal(Self);
  end;
  if FLate then begin
    FLate := False;
    FPlaced := Classes.Point(0, 0);
    ReAlign;
  end;
  if not FDiscovery.Visible then Exit;
  QueryPerformanceCounter(Began);
  Update;
  FDiscovery.NoteWork(Began);
end;

procedure TSpiderReports.Update;
begin
  // A pause begins and ends without a report.
  if (FStatus.Tag = 0) and (FStatus.Caption <> FDiscovery.Status) then FStatus.Caption := FDiscovery.Status;
  if FDirty then begin
    FDirty := False;
    FStatus.Tag := 0;
    if FStatus.Caption <> FDiscovery.Status then FStatus.Caption := FDiscovery.Status;
    UpdateList;
  end;
  UpdateButtons;
end;

procedure TSpiderReports.Say(const Text: String);
begin
  FStatus.Caption := Text;
  FStatus.Tag := 1;
end;

// Several answers can report the same use. The user sees it once, and validated if one
// of them is.
function Distinct(const All: TArray<TSpiderReport>): TArray<TSpiderReport>;
var Known: TDictionary<String, Integer>; R: TSpiderReport; Key: String; Count, Row: Integer;
begin
  Result := nil;
  SetLength(Result, Length(All));
  Count := 0;
  Known := TDictionary<String, Integer>.Create;
  try
    for R in All do begin
      Key := Format('%d|%s|%d:%d|%s|%s|%s|%d:%d|%d', [Ord(R.Relation), R.Path, R.Line, R.Column, R.Source, R.Target,
        R.TargetPath, R.TargetLine, R.TargetColumn, Ord(R.Outdated)]);
      if Known.TryGetValue(Key, Row) then begin
        if R.Validated then Result[Row] := R;
        Continue;
      end;
      Known.Add(Key, Count);
      Result[Count] := R;
      Inc(Count);
    end;
  finally Known.Free end;
  SetLength(Result, Count);
end;

function SameRows(const A, B: TArray<TSpiderReport>): Boolean;
var I: Integer;
begin
  Result := Length(A) = Length(B);
  I := 0;
  while Result and (I < Length(A)) do begin
    Result := (A[I].Line = B[I].Line) and (A[I].Column = B[I].Column) and (A[I].Relation = B[I].Relation) and
      (A[I].TargetLine = B[I].TargetLine) and (A[I].TargetColumn = B[I].TargetColumn) and (A[I].Encoding = B[I].Encoding) and
      (A[I].Validated = B[I].Validated) and (A[I].Outdated = B[I].Outdated) and (A[I].Source = B[I].Source) and
      (A[I].Target = B[I].Target) and (A[I].Path = B[I].Path) and (A[I].TargetPath = B[I].TargetPath) and
      (A[I].Provider = B[I].Provider) and (A[I].Reason = B[I].Reason);
    Inc(I);
  end;
end;

function SameTexts(const A, B: TArray<String>): Boolean;
var I: Integer;
begin
  Result := Length(A) = Length(B);
  for I := 0 to High(A) do Result := Result and (A[I] = B[I]);
end;

procedure TSpiderReports.UpdateList;
const Shown = 1000;
var Was: TSpiderReport; All: TArray<TSpiderReport>; Gaps: TArray<String>; I, Index, Left: Integer; Had: Boolean;
begin
  if FFilter.Source <> '' then All := FDiscovery.Reports(FFilter, Shown, Left)
  else All := FDiscovery.Reports(FDiscovery.State <> asNone, Shown, Left);
  Gaps := FDiscovery.Gaps;
  if Left > 0 then Gaps := [Format('%d more reports are not shown', [Left])] + Gaps;
  // Most changes are only progress. Then the list is not painted again.
  FListEpoch := FDiscovery.Epoch;
  if SameRows(All, FAll) and SameTexts(Gaps, FGaps) then Exit;
  Index := FList.ItemIndex;
  Had := (Index >= 0) and (Index <= High(FRows));
  if Had then Was := FRows[Index];
  FAll := All;
  FRows := Distinct(All);
  FGaps := Gaps;
  // LCL caches one virtual item by index, even across a change of filter.
  // Otherwise two consecutive one-row selections show the previous evidence.
  if FList.Items.Count > 0 then TOwnerDataListItem(FList.Items[0]).SetDataIndex(-1);
  FList.Items.Count := Length(FRows) + Length(FGaps);
  // The selection stays with its report, not with its number.
  Index := -1;
  if Had then
    for I := 0 to High(FRows) do
      if (FRows[I].Relation = Was.Relation) and (FRows[I].Line = Was.Line) and (FRows[I].Column = Was.Column) and
         (FRows[I].Path = Was.Path) and (FRows[I].Target = Was.Target) and (FRows[I].TargetPath = Was.TargetPath) then begin Index := I; Break end;
  if FList.ItemIndex <> Index then FList.ItemIndex := Index;
  FList.Invalidate;
end;

procedure TSpiderReports.UpdateButtons;

  procedure Enable(Control: TControl; Value: Boolean);
  begin
    if Control.Enabled <> Value then Control.Enabled := Value;
  end;

var Row: Boolean;
begin
  Row := (FList.ItemIndex >= 0) and (FList.ItemIndex <= High(FRows));
  if Row then Row := not FRows[FList.ItemIndex].Outdated;
  Enable(FCancel, FDiscovery.State = asRunning);
  Enable(FResume, FDiscovery.CanResume);
  Enable(FOpenPlace, Row);
  Enable(FOpenTarget, Row and (FRows[FList.ItemIndex].TargetPath <> ''));
end;

procedure TSpiderReports.RowData(Sender: TObject; Item: TListItem);
var I: Integer;
begin
  I := Item.Index;
  Item.Caption := '';
  Item.SubItems.Clear;
  if I < 0 then Exit;
  if I <= High(FRows) then
    with FRows[I] do begin
      Item.Caption := Source;
      Item.SubItems.Add(RelationText(Relation));
      Item.SubItems.Add(Target);
      Item.SubItems.Add(Format('%s:%d', [ExtractFileName(Path), Line]));
      Item.SubItems.Add(Format('%s: %s, %s', [Provider, Reason, IfThen(Validated, 'validated with its settings', 'not validated')]));
    end
  else if I - Length(FRows) <= High(FGaps) then begin
    Item.Caption := 'Not fully known';
    Item.SubItems.Add('');
    Item.SubItems.Add('');
    Item.SubItems.Add('');
    Item.SubItems.Add(FGaps[I - Length(FRows)]);
  end;
end;

procedure TSpiderReports.Selected(Sender: TObject; Item: TListItem; Now: Boolean);
begin
  UpdateButtons;
end;

procedure TSpiderReports.Pressed(Sender: TObject);
begin
  if Sender = FAnalyze then begin
    if Assigned(FOnAnalyze) then FOnAnalyze(Self);
  end else if Sender = FCancel then FDiscovery.Cancel
  else if Sender = FResume then FDiscovery.Resume
  else begin
    Open(Sender = FOpenTarget); // it can hide this panel
    Exit;
  end;
  Update;
end;

procedure TSpiderReports.Opened(Sender: TObject);
begin
  Open(False);
end;

procedure TSpiderReports.KeyPressed(Sender: TObject; var Key: Word; Shift: TShiftState);
begin
  if Key <> VK_RETURN then Exit;
  Key := 0;
  Open(ssCtrl in Shift);
end;

procedure TSpiderReports.Open(Target: Boolean);
var R: TSpiderReport;
begin
  if (FList.ItemIndex < 0) or (FList.ItemIndex > High(FRows)) or not Assigned(FOnNavigate) then Exit;
  R := FRows[FList.ItemIndex];
  if R.Outdated or not FDiscovery.Current(FListEpoch) then Exit;
  if not Target then FOnNavigate(R.Path, R.Line, R.Column, R.Encoding)
  else if R.TargetPath <> '' then FOnNavigate(R.TargetPath, R.TargetLine, R.TargetColumn, R.Encoding);
end;

end.
