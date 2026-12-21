// SPDX-License-Identifier: GPL-2.0-or-later
unit LclSpiderweb;

{$mode delphi}{$H+}{$codepage utf8}

interface

uses Classes, SysUtils, Types, Controls, Graphics, ExtCtrls, StdCtrls,
  SpiderStructure, SpiderWorker;

type
  TSpiderCursor = record
    Stage, Root, Index, RootId, DevId, OpenId: Integer;
  end;
  TSpiderCaptureStep = function(Input: TSpiderCapture; var Cursor: TSpiderCursor): Boolean of object;
  TSpiderNavigate = procedure(const Destination: TSpiderVisual) of object;
  TSpiderPane = class;

  TSpiderCanvas = class(TCustomControl)
  private
    FPane: TSpiderPane;
    FZoom, FX, FY: Double;
    FPointer, FStart: TPoint;
    FDragging, FMoved: Boolean;
    FDrag: Integer;
    FDragX, FDragY: Double;
    FPaints, FPreviewPaints: QWord;
    {$IFDEF SPIDER_MEMORY_AUDIT}FTracedEpoch: LongInt;{$ENDIF}
    function Box(Index: Integer): TRect;
    function Pixels: Double;
    function Hit(X, Y: Integer): Integer;
    procedure Fit(OnlySelection: Boolean);
    procedure Reveal(Index: Integer);
    procedure ZoomAt(X, Y: Integer; Ratio: Double);
  protected
    procedure Paint; override;
    procedure MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure MouseMove(Shift: TShiftState; X, Y: Integer); override;
    procedure MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure DblClick; override;
    function DoMouseWheel(Shift: TShiftState; WheelDelta: Integer; MousePos: TPoint): Boolean; override;
    procedure KeyDown(var Key: Word; Shift: TShiftState); override;
    procedure DoEnter; override;
    procedure DoExit; override;
  public
    constructor Create(AOwner: TComponent); override;
    property Paints: QWord read FPaints;
    property PreviewPaints: QWord read FPreviewPaints;
  end;

  TSpiderPane = class(TPanel)
  private
    FView: TSpiderView;
    FScene: TSpiderScene;
    FWorker: TSpiderWorker;
    FInput: TSpiderCapture;
    FCursor: TSpiderCursor;
    FTimer: TTimer;
    FCanvas: TSpiderCanvas;
    FSearch: TEdit;
    FGrouping: TComboBox;
    FCoverage, FInspector: TLabel;
    FHits: TListBox;
    FOpen, FExplore: TButton;
    FActive, FInputReady, FMuted, FRevealPending, FLocatePending: Boolean;
    FStage: Integer;
    FLongestTick, FLongestStep, FLongestTake, FLongestFill: Double;
    FLongestStage, FListed, FSlowestRow: Integer;
    FFrozen: Boolean;
    FSlowestInsert, FLongestFreeze, FLongestThaw: Double;
    FSelection: String;
    FOnCapture: TSpiderCaptureStep;
    FOnNavigate: TSpiderNavigate;
    FHistory: array[0..49] of record
      View: TSpiderView;
      Selection: String;
      X, Y, Zoom: Double;
    end;
    FHistoryPos, FHistoryCount: Integer;
    FPins: array[0..31] of record
      Key: String;
      DX, DY: Double;
    end;
    procedure FreezeList;
    procedure ThawList;
    procedure Tick(Sender: TObject);
    procedure Step(Started: Int64);
    procedure Reproject;
    procedure UpdateScene;
    procedure FillList(Budget: Double);
    procedure UpdateInspector;
    procedure History(Delta: Integer);
    function OnHistoryEntry: Boolean;
    procedure RecordView;
    procedure Action(Sender: TObject);
    procedure SearchChanged(Sender: TObject);
    procedure GroupingChanged(Sender: TObject);
    procedure SearchSelected(Sender: TObject; User: Boolean);
    procedure SearchOpened(Sender: TObject);
    procedure SearchKey(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure Navigate;
    function CurrentScene: TSpiderScene;
    function IsCurrent: Boolean;
    function Selected: Integer;
    function Selection(out V: TSpiderVisual): Boolean;
    function FirstMember(Index: Integer): Integer;
    procedure SelectIndex(Index: Integer; Scroll: Boolean = True);
    procedure ShowInGroup(const V: TSpiderVisual);
    procedure LocateInScene;
    function PinIndex(const Key: String): Integer;
  public
    constructor Create(AOwner: TComponent; Container: TWinControl; Capture: TSpiderCaptureStep;
      OpenSource: TSpiderNavigate); reintroduce;
    destructor Destroy; override;
    procedure SetActive(Value: Boolean);
    procedure InventoryChanged;
    procedure Locate(const Source: String);
    procedure FocusCanvas;
    procedure FocusSearch;
    property Scene: TSpiderScene read CurrentScene;
    property GraphCanvas: TSpiderCanvas read FCanvas;
    property SelectionKey: String read FSelection;
    // The current inventory epoch. A scene is current only when it matches.
    property Epoch: LongInt read FView.Epoch;
    // The longest UI-thread tick (capture slice, scene take and submit) in ms,
    // and its parts: one capture step (with its cursor stage), installing a
    // scene and adding a chunk of result rows. Measurement only.
    property LongestTick: Double read FLongestTick write FLongestTick;
    property LongestStep: Double read FLongestStep write FLongestStep;
    property LongestStage: Integer read FLongestStage;
    property LongestTake: Double read FLongestTake write FLongestTake;
    property LongestFill: Double read FLongestFill write FLongestFill;
    property SlowestInsert: Double read FSlowestInsert write FSlowestInsert;
    property SlowestRow: Integer read FSlowestRow;
    property LongestFreeze: Double read FLongestFreeze write FLongestFreeze;
    property LongestThaw: Double read FLongestThaw write FLongestThaw;
    // Result rows are added in bounded chunks after a scene arrives.
    function Listing: Boolean;
  end;

// Test hook: observes the pane worker's build checkpoints. Nil in the IDE.
var SpiderPaneObserver: TSpiderObserver = nil;

implementation

uses Math, LCLType, LCLIntf, Windows
  {$IFDEF SPIDER_MEMORY_AUDIT}, SpiderMemoryTrace{$ENDIF};

type
  // The result list keeps its vertical scroll bar. Without LBS_DISABLENOSCROLL
  // the row that first overflows the list shows the bar and resizes the client
  // area: that one insert measured 2.3 to 3.4 ms, and up to about 7 ms under load.
  TSpiderResultList = class(TListBox)
  protected
    procedure CreateParams(var Params: TCreateParams); override;
  end;

procedure TSpiderResultList.CreateParams(var Params: TCreateParams);
begin
  inherited CreateParams(Params);
  Params.Style := Params.Style or LBS_DISABLENOSCROLL;
end;

const
  FitAll = 0;
  FitSelected = 1;
  Explore = 2;
  Workspace = 3;
  OpenFile = 4;
  RefreshInventory = 5;
  Back = 6;
  Forward = 7;
  ResetLayout = 8;
  Pin = 9;

constructor TSpiderCanvas.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  TabStop := True;
  DoubleBuffered := True;
  FZoom := 1;
  FX := 20;
  FY := 20;
  FDrag := -1;
end;

function TSpiderCanvas.Pixels: Double;
begin
  Result := FZoom * Scale96ToForm(100) / 100;
end;

function TSpiderCanvas.Box(Index: Integer): TRect;
var World: TRect; P: Double; PinId: Integer; DX, DY: Double;
begin
  World := FPane.FScene.Nodes[Index].Bounds;
  DX := 0;
  DY := 0;
  PinId := FPane.PinIndex(FPane.FScene.Nodes[Index].Key);
  if PinId >= 0 then begin
    DX := FPane.FPins[PinId].DX;
    DY := FPane.FPins[PinId].DY;
  end;
  if FDragging and (Index = FDrag) then begin
    DX := DX + FDragX;
    DY := DY + FDragY;
  end;
  P := Pixels;
  Result := Types.Rect(Round(FX + (World.Left+DX)*P), Round(FY + (World.Top+DY)*P),
    Round(FX + (World.Right+DX)*P), Round(FY + (World.Bottom+DY)*P));
end;

function TSpiderCanvas.Hit(X, Y: Integer): Integer;
var I: Integer; R: TRect;
begin
  if FPane.Scene <> nil then
    for I := High(FPane.FScene.Nodes) downto 0 do begin
      R := Box(I);
      InflateRect(R, 3, 3);
      if PtInRect(R, Types.Point(X,Y)) then Exit(I);
    end;
  Result := -1;
end;

procedure TSpiderCanvas.Fit(OnlySelection: Boolean);
var I, SelectedIndex: Integer; R, B: TRect; Margin, P, Q: Double;
begin
  if (FPane.Scene = nil) or (Length(FPane.FScene.Nodes) = 0) then Exit;
  SelectedIndex := FPane.Selected;
  if OnlySelection and (SelectedIndex < 0) then Exit;
  FZoom := 1;
  FX := 0;
  FY := 0;
  if OnlySelection then R := Box(SelectedIndex)
  else begin
    R := Box(0);
    for I := 1 to High(FPane.FScene.Nodes) do begin
      B := Box(I);
      R.Left := Min(R.Left, B.Left);
      R.Top := Min(R.Top, B.Top);
      R.Right := Max(R.Right, B.Right);
      R.Bottom := Max(R.Bottom, B.Bottom);
    end;
  end;
  Margin := Scale96ToForm(20);
  P := (ClientWidth - 2*Margin) / Max(1,R.Right-R.Left);
  Q := (ClientHeight - 2*Margin) / Max(1,R.Bottom-R.Top);
  if Q < P then P := Q;
  FZoom := EnsureRange(P, 0.025, 1.25);
  FX := (ClientWidth - (R.Right+R.Left)*FZoom) / 2;
  FY := (ClientHeight - (R.Bottom+R.Top)*FZoom) / 2;
  Invalidate;
end;

// Pan without zooming so the box is fully visible, centring it when it was
// outside the client area.
procedure TSpiderCanvas.Reveal(Index: Integer);
var R, Inner: TRect; Margin: Integer;
begin
  if (FPane.Scene = nil) or (Index < 0) or (Index > High(FPane.FScene.Nodes)) then Exit;
  R := Box(Index);
  Margin := Scale96ToForm(12);
  Inner := ClientRect;
  InflateRect(Inner, -Margin, -Margin);
  if (R.Left >= Inner.Left) and (R.Right <= Inner.Right) and
     (R.Top >= Inner.Top) and (R.Bottom <= Inner.Bottom) then Exit;
  FX := FX + ClientWidth div 2 - (R.Left + R.Right) div 2;
  FY := FY + ClientHeight div 2 - (R.Top + R.Bottom) div 2;
  Invalidate;
end;

procedure TSpiderCanvas.ZoomAt(X, Y: Integer; Ratio: Double);
var Zoom: Double;
begin
  Zoom := EnsureRange(FZoom * Ratio, 0.025, 4.0);
  FX := X + (FX-X)*Zoom/FZoom;
  FY := Y + (FY-Y)*Zoom/FZoom;
  FZoom := Zoom;
  Invalidate;
end;

function NodeLabel(const V: TSpiderVisual): String;
begin
  Result := V.Title;
  if (V.State = spNone) and (V.Children > 0) then begin
    Result := Result + ' · ' + IntToStr(V.Children);
    if V.Hidden > 0 then Result := Result + ' (' + IntToStr(V.Hidden) + ' not shown)';
  end;
end;

procedure TSpiderCanvas.Paint;
var I, ParentIndex, SelectedIndex, X, Y, PX, PY, Mid: Integer;
    A, B, Clip, DrawRect: TRect; Style: TTextStyle; Scene: TSpiderScene;
    Boxes: array[0..SpiderSceneLimit-1] of TRect;
begin
  {$IFDEF SPIDER_MEMORY_AUDIT}TraceSpiderMemory('canvas_paint', Ord(IsVisible), Width, Height);{$ENDIF}
  Canvas.Brush.Color := FPane.Color;
  Canvas.FillRect(ClientRect);
  {$IFDEF SPIDER_MEMORY_AUDIT}TraceSpiderBitmap(Canvas.Handle);{$ENDIF}
  Scene := FPane.Scene;
  if Scene <> nil then begin
    Inc(FPaints);
    if Scene.Preview then Inc(FPreviewPaints);
    {$IFDEF SPIDER_MEMORY_AUDIT}
    if not Scene.Preview and (FTracedEpoch <> Scene.View.Epoch) then begin
      FTracedEpoch := Scene.View.Epoch;
      TraceSpiderMemory('settled_paint', FTracedEpoch, Scene.Accounted, Scene.PeakAccounted, Scene.PeakCapture);
    end;
    {$ENDIF}
    Canvas.Font.Assign(FPane.Font);
    Canvas.Font.Size := EnsureRange(Round(Font.Size*Sqrt(FZoom)), 7, 16);
    SelectedIndex := FPane.Selected;
    Clip := ClientRect;
    InflateRect(Clip, 4, 4);
    for I := 0 to High(Scene.Nodes) do Boxes[I] := Box(I);
    for I := 1 to High(Scene.Nodes) do begin
      ParentIndex := Scene.Nodes[I].Parent;
      A := Boxes[ParentIndex];
      B := Boxes[I];
      PX := A.Right;
      PY := (A.Top+A.Bottom) div 2;
      X := B.Left;
      Y := (B.Top+B.Bottom) div 2;
      if (Max(PX,X) < Clip.Left) or (Min(PX,X) > Clip.Right) or
         (Max(PY,Y) < Clip.Top) or (Min(PY,Y) > Clip.Bottom) then Continue;
      Canvas.Pen.Color := FPane.Font.Color;
      Canvas.Pen.Width := 1 + Ord((I = SelectedIndex) or (ParentIndex = SelectedIndex));
      Mid := (PX+X) div 2;
      Canvas.Polyline([Types.Point(PX,PY), Types.Point(Mid,PY), Types.Point(Mid,Y), Types.Point(X,Y)]);
      if X-PX > 8 then Canvas.Polyline([Types.Point(X-4,Y-3), Types.Point(X,Y), Types.Point(X-4,Y+3)]);
    end;
    Style := Canvas.TextStyle;
    Style.Layout := tlCenter;
    Style.SingleLine := True;
    Style.EndEllipsis := True;
    Style.Clipping := True;
    for I := 0 to High(Scene.Nodes) do begin
      B := Boxes[I];
      if not IntersectRect(DrawRect, B, Clip) then Continue;
      Canvas.Pen.Color := FPane.Font.Color;
      Canvas.Brush.Color := FPane.Color;
      Canvas.Font.Color := FPane.Font.Color;
      Canvas.Pen.Width := 1;
      if I = SelectedIndex then begin
        Canvas.Pen.Color := clHighlight;
        Canvas.Brush.Color := clHighlight;
        Canvas.Font.Color := clHighlightText;
        Canvas.Pen.Width := 2;
      end;
      Canvas.RoundRect(B.Left, B.Top, B.Right, B.Bottom, 5, 5);
      if B.Bottom-B.Top < 13 then Continue;
      InflateRect(B, -5, 0);
      Canvas.TextRect(B, B.Left, B.Top, NodeLabel(Scene.Nodes[I]), Style);
    end;
  end;
  if Focused then begin
    DrawRect := ClientRect;
    InflateRect(DrawRect, -2, -2);
    Canvas.DrawFocusRect(DrawRect);
  end;
  {$IFDEF SPIDER_MEMORY_AUDIT}TraceSpiderMemory('canvas_painted', Ord(IsVisible));{$ENDIF}
end;

procedure TSpiderCanvas.MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  inherited;
  if Button <> mbLeft then Exit;
  if CanFocus then SetFocus;
  FPointer := Types.Point(X,Y);
  FStart := FPointer;
  FDrag := Hit(X,Y);
  FDragging := True;
  FMoved := False;
  FDragX := 0;
  FDragY := 0;
  MouseCapture := True;
  if FDrag >= 0 then FPane.SelectIndex(FDrag, False);
end;

procedure TSpiderCanvas.MouseMove(Shift: TShiftState; X, Y: Integer);
begin
  inherited;
  if not FDragging then Exit;
  FMoved := FMoved or (Abs(X-FStart.X)+Abs(Y-FStart.Y) > 3);
  if FDrag < 0 then begin
    FX := FX + X-FPointer.X;
    FY := FY + Y-FPointer.Y;
  end else begin
    FDragX := (X-FStart.X)/Pixels;
    FDragY := (Y-FStart.Y)/Pixels;
  end;
  FPointer := Types.Point(X,Y);
  Invalidate;
end;

procedure TSpiderCanvas.MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
var I: Integer; Key: String;
begin
  inherited;
  if (Button <> mbLeft) or not FDragging then Exit;
  if FMoved and (FDrag >= 0) and (FPane.Scene <> nil) then begin
    Key := FPane.FScene.Nodes[FDrag].Key;
    I := FPane.PinIndex(Key);
    if I < 0 then begin
      I := Low(FPane.FPins);
      while (I <= High(FPane.FPins)) and (FPane.FPins[I].Key <> '') do Inc(I);
    end;
    if I <= High(FPane.FPins) then begin
      FPane.FPins[I].Key := Key;
      FPane.FPins[I].DX := FPane.FPins[I].DX + FDragX;
      FPane.FPins[I].DY := FPane.FPins[I].DY + FDragY;
    end;
  end;
  FDragging := False;
  MouseCapture := False;
  Invalidate;
end;

procedure TSpiderCanvas.DblClick;
begin
  inherited;
  if FPane.Selected < 0 then Exit;
  if FPane.FOpen.Enabled then FPane.Navigate
  else if FPane.FExplore.Enabled then FPane.Action(FPane.FExplore);
end;

function TSpiderCanvas.DoMouseWheel(Shift: TShiftState; WheelDelta: Integer; MousePos: TPoint): Boolean;
var P: TPoint;
begin
  P := ScreenToClient(MousePos);
  ZoomAt(P.X, P.Y, Power(1.2, WheelDelta / 120));
  Result := True;
end;

procedure TSpiderCanvas.KeyDown(var Key: Word; Shift: TShiftState);
var I: Integer;
begin
  if FPane.Scene <> nil then begin
    I := FPane.Selected;
    case Key of
      // Tree moves: Left to the containing group, Right to the first shown
      // member, Up and Down between members of the same group.
      VK_LEFT: if I < 0 then FPane.SelectIndex(0)
        else if FPane.FScene.Nodes[I].Parent >= 0 then FPane.SelectIndex(FPane.FScene.Nodes[I].Parent);
      VK_RIGHT: if I < 0 then FPane.SelectIndex(0)
        else if FPane.FirstMember(I) >= 0 then FPane.SelectIndex(FPane.FirstMember(I));
      VK_DOWN: if I < 0 then FPane.SelectIndex(0)
        else if (I < High(FPane.FScene.Nodes)) and (FPane.FScene.Nodes[I+1].Parent = FPane.FScene.Nodes[I].Parent) then
          FPane.SelectIndex(I+1);
      VK_UP: if I < 0 then FPane.SelectIndex(0)
        else if (I > 0) and (FPane.FScene.Nodes[I-1].Parent = FPane.FScene.Nodes[I].Parent) then
          FPane.SelectIndex(I-1)
        else if FPane.FScene.Nodes[I].Parent >= 0 then FPane.SelectIndex(FPane.FScene.Nodes[I].Parent);
      VK_HOME: Fit(False);
      VK_END: Fit(True);
      VK_ADD, VK_OEM_PLUS: ZoomAt(ClientWidth div 2,ClientHeight div 2,1.2);
      VK_SUBTRACT, VK_OEM_MINUS: ZoomAt(ClientWidth div 2,ClientHeight div 2,1/1.2);
      VK_RETURN: if FPane.FOpen.Enabled then FPane.Navigate
        else if FPane.FExplore.Enabled then FPane.Action(FPane.FExplore);
      VK_ESCAPE: begin
        FDragging := False;
        MouseCapture := False;
        FPane.SelectIndex(-1);
      end;
      else begin inherited; Exit end;
    end;
    Key := 0;
  end;
end;

procedure TSpiderCanvas.DoEnter;
begin
  inherited;
  Invalidate;
end;

procedure TSpiderCanvas.DoExit;
begin
  inherited;
  Invalidate;
end;

constructor TSpiderPane.Create(AOwner: TComponent; Container: TWinControl; Capture: TSpiderCaptureStep;
  OpenSource: TSpiderNavigate);
var Tools, Side, SearchBar: TPanel;
  function Button(const Caption: String; Width, Id: Integer): TButton;
  begin
    Result := TButton.Create(Self);
    Result.Parent := Tools;
    Result.Left := Tools.ControlCount * Scale96ToForm(120);
    Result.Align := alLeft;
    Result.Width := Scale96ToForm(Width);
    Result.Caption := Caption;
    Result.Tag := Id;
    Result.OnClick := Action;
  end;
begin
  inherited Create(AOwner);
  Name := 'StructuralSpiderweb';
  Parent := Container;
  Align := alClient;
  BevelOuter := bvNone;
  FOnCapture := Capture;
  FOnNavigate := OpenSource;
  FView.Epoch := 1;
  FView.Layout := 1;
  FHistoryPos := -1;
  Tools := TPanel.Create(Self);
  Tools.Parent := Self;
  Tools.Align := alTop;
  Tools.Height := Scale96ToForm(30);
  Tools.BevelOuter := bvNone;
  Button('Fit all', 52, FitAll);
  Button('Fit selection', 83, FitSelected);
  FExplore := Button('Explore group', 95, Explore);
  Button('Workspace', 76, Workspace);
  Button('Back', 48, Back);
  Button('Forward', 53, Forward);
  Button('Reset layout', 79, ResetLayout);
  Button('Refresh', 57, RefreshInventory);
  Button('Pin / unpin', 76, Pin);
  FOpen := Button('Open file', 72, OpenFile);
  Side := TPanel.Create(Self);
  Side.Parent := Self;
  Side.Align := alRight;
  Side.Width := Scale96ToForm(235);
  Side.BevelOuter := bvLowered;
  SearchBar := TPanel.Create(Self);
  SearchBar.Parent := Side;
  SearchBar.Align := alTop;
  SearchBar.Height := Scale96ToForm(62);
  SearchBar.BevelOuter := bvNone;
  FGrouping := TComboBox.Create(Self);
  FGrouping.Parent := SearchBar;
  FGrouping.Align := alTop;
  FGrouping.Style := csDropDownList;
  FGrouping.Items.Add('Virtual folders');
  FGrouping.Items.Add('Physical folders');
  FGrouping.Items.Add('Project membership');
  FGrouping.ItemIndex := Ord(sgVirtual);
  FGrouping.OnChange := GroupingChanged;
  FSearch := TEdit.Create(Self);
  FSearch.Name := 'SpiderwebSearch';
  FSearch.Parent := SearchBar;
  FSearch.Top := Scale96ToForm(28);
  FSearch.Align := alTop;
  FSearch.TextHint := 'Find files by name or path';
  FSearch.MaxLength := 160;
  FSearch.OnChange := SearchChanged;
  FSearch.OnKeyDown := SearchKey;
  FInspector := TLabel.Create(Self);
  FInspector.Parent := Side;
  FInspector.Align := alBottom;
  FInspector.AutoSize := False;
  FInspector.Height := Scale96ToForm(105);
  FInspector.WordWrap := True;
  FInspector.BorderSpacing.Around := Scale96ToForm(5);
  FListed := -1;
  FHits := TSpiderResultList.Create(Self);
  FHits.Name := 'SpiderwebResults';
  FHits.Parent := Side;
  FHits.Align := alClient;
  FHits.OnSelectionChange := SearchSelected;
  FHits.OnDblClick := SearchOpened;
  FHits.OnKeyDown := SearchKey;
  FCoverage := TLabel.Create(Self);
  FCoverage.Parent := Self;
  FCoverage.Align := alBottom;
  FCoverage.AutoSize := False;
  FCoverage.Height := Scale96ToForm(44);
  FCoverage.WordWrap := True;
  FCoverage.BorderSpacing.Around := Scale96ToForm(4);
  FCoverage.Caption := 'Collecting workspace inventory…';
  FCanvas := TSpiderCanvas.Create(Self);
  FCanvas.Name := 'SpiderwebCanvas';
  FCanvas.FPane := Self;
  FCanvas.Parent := Self;
  FCanvas.Align := alClient;
  FTimer := TTimer.Create(Self);
  FTimer.Enabled := False;
  FTimer.Interval := 12;
  FTimer.OnTimer := Tick;
  UpdateInspector;
end;

destructor TSpiderPane.Destroy;
begin
  if FTimer <> nil then FTimer.Enabled := False;
  if FWorker <> nil then FWorker.Close(FScene, FInput);
  FWorker := nil;
  inherited Destroy;
end;

procedure TSpiderPane.SetActive(Value: Boolean);
begin
  if FActive = Value then Exit;
  FActive := Value;
  if Value and ((FStage < 2) or (FScene = nil) or FScene.Preview) then InventoryChanged;
  if FWorker <> nil then FWorker.SetView(FView, Value);
  FTimer.Enabled := Value;
end;

procedure TSpiderPane.InventoryChanged;
begin
  Inc(FView.Epoch);
  FStage := 0;
  {$IFDEF SPIDER_MEMORY_AUDIT}
  // Exercise the normal settled capture/build with the prior full model still
  // alive. Ordinary refresh publishes a small preview before this stage.
  if SpiderAuditDirectRebuild and (FScene <> nil) and not FScene.Preview then FStage := 1;
  {$ENDIF}
  if FWorker <> nil then FWorker.SetView(FView, FActive);
  if FActive then begin
    FCoverage.Caption := 'Collecting workspace inventory…';
    FTimer.Enabled := True;
  end;
  FCanvas.FDragging := False;
  FCanvas.MouseCapture := False;
  FCanvas.Invalidate;
  FHits.Items.Clear;
  FListed := -1;
  ThawList;
  FCoverage.Hint := '';
  UpdateInspector;
end;

function SliceClock: Int64;
begin
  QueryPerformanceCounter(Result);
end;

function SliceMs(Start: Int64): Double;
var Now, Frequency: Int64;
begin
  QueryPerformanceCounter(Now);
  QueryPerformanceFrequency(Frequency);
  Result := (Now - Start) * 1000.0 / Frequency;
end;

procedure TSpiderPane.Tick(Sender: TObject);
var Started: Int64;
begin
  if not FActive then Exit;
  Started := SliceClock;
  try
    Step(Started);
  finally
    FLongestTick := Math.Max(FLongestTick, SliceMs(Started));
  end;
end;

procedure TSpiderPane.Step(Started: Int64);
var One: Int64; Busy, ErrorText: String; Took: Double; Stage: Integer;
begin
  if FWorker = nil then begin
    FWorker := TSpiderWorker.StartWorker(SpiderPaneObserver);
    if FWorker = nil then Exit;
    FWorker.SetView(FView, True);
  end;
  One := SliceClock;
  if FWorker.Take(FScene,FView,Busy,ErrorText) then begin
    UpdateScene;
    FLongestTake := Math.Max(FLongestTake, SliceMs(One));
  end else if Busy = '' then begin
    // Rows wait for an idle worker. While it builds, a single list insert
    // stalled for 9 to 11 ms on the 10,000-file fixture, probably on the
    // process heap that the worker's allocations and the list box share.
    FillList(3);
    FLongestFill := Math.Max(FLongestFill, SliceMs(One));
  end;
  if ErrorText <> '' then begin
    FCoverage.Caption := 'Structural inventory unavailable. ' + ErrorText;
    FTimer.Enabled := False;
    Exit;
  end;
  if (FInput <> nil) and (FInput.Epoch <> FView.Epoch) then begin
    if not FWorker.Submit(FInput) then Exit;
    FInputReady := False;
  end;
  if FStage >= 2 then begin
    if (Busy = '') and IsCurrent and not FScene.Preview and not Listing then FTimer.Enabled := False;
    Exit;
  end;
  if FInput = nil then begin
    FInput := FWorker.NewCapture;
    FInput.Epoch := FView.Epoch;
    FInput.Preview := FStage = 0;
    FCursor := Default(TSpiderCursor);
    FInputReady := False;
  end;
  // Capture until the whole tick reaches 4 ms on a high-resolution clock, so a
  // capture slice and a chunk of result rows share one budget. GetTickCount64
  // would let a slice run to its 15.6 ms resolution. At least one step runs.
  if not FInputReady then begin
    repeat
      One := SliceClock;
      Stage := FCursor.Stage;
      FInputReady := FOnCapture(FInput, FCursor);
      Took := SliceMs(One);
      if Took > FLongestStep then begin FLongestStep := Took; FLongestStage := Stage end;
    until FInputReady or (SliceMs(Started) >= 4);
  end;
  if FInputReady and FWorker.Submit(FInput) then begin
    Inc(FStage);
    FInputReady := False;
  end;
end;

function TSpiderPane.CurrentScene: TSpiderScene;
begin
  Result := nil;
  if FActive and (FScene <> nil) and (FScene.View.Epoch = FView.Epoch) then Result := FScene;
end;

function TSpiderPane.IsCurrent: Boolean;
begin
  Result := (Scene <> nil) and (FScene.View.Layout = FView.Layout);
end;

procedure TSpiderPane.Reproject;
begin
  Inc(FView.Layout);
  if FWorker <> nil then FWorker.SetView(FView, FActive);
  FTimer.Enabled := FActive;
  UpdateInspector;
end;

function TSpiderPane.Listing: Boolean;
begin
  Result := FListed >= 0;
end;

// Adds result rows of the current scene for at most Budget ms. A Win32 list
// insert costs tens of microseconds, so a full scene in one tick would exceed
// the 8 ms slice bound. Each chunk leaves redraw on: re-enabling it after a
// chunk cost up to 8.6 ms on the 10,000-file fixture while the worker built.
// Rows follow the scene's own search, not the pending one.
// Rows are added with list redraw suspended. Each insert into a visible list
// box draws its scroll bar at once; a burst of a few hundred left later window
// draws, such as the Source paint after leaving the graph, blocked in
// NtGdiBitBlt for 300 ms and more.
procedure TSpiderPane.FreezeList;
var Started: Int64;
begin
  if FFrozen or not FHits.HandleAllocated then Exit;
  Started := SliceClock;
  SendMessage(FHits.Handle, WM_SETREDRAW, 0, 0);
  FFrozen := True;
  FLongestFreeze := Math.Max(FLongestFreeze, SliceMs(Started));
end;

procedure TSpiderPane.ThawList;
var Started: Int64;
begin
  if not FFrozen then Exit;
  FFrozen := False;
  if not FHits.HandleAllocated then Exit;
  Started := SliceClock;
  SendMessage(FHits.Handle, WM_SETREDRAW, 1, 0);
  InvalidateRect(FHits.Handle, nil, True);
  FLongestThaw := Math.Max(FLongestThaw, SliceMs(Started));
end;

procedure TSpiderPane.FillList(Budget: Double);
var Started, One: Int64; Count: Integer; Search: Boolean; Took: Double;
begin
  if FListed < 0 then Exit;
  if FScene = nil then begin FListed := -1; ThawList; Exit end;
  Search := FScene.View.Search <> '';
  if Search then Count := Length(FScene.Hits) else Count := Length(FScene.Nodes);
  // Redraw resumes on a tick of its own, after the last row.
  if FListed >= Count then begin FListed := -1; ThawList; Exit end;
  FreezeList;
  Started := SliceClock;
  FMuted := True;
  try
    while (FListed < Count) and (SliceMs(Started) < Budget) do begin
      One := SliceClock;
      if Search then FHits.Items.Add(FScene.Hits[FListed].Path)
      else FHits.Items.Add(FScene.Nodes[FListed].Title);
      Took := SliceMs(One);
      if Took > FSlowestInsert then begin FSlowestInsert := Took; FSlowestRow := FListed end;
      Inc(FListed);
    end;
  finally
    FMuted := False;
  end;
end;

procedure TSpiderPane.UpdateScene;
var WasEmpty: Boolean; S: String;
begin
  WasEmpty := FCanvas.Paints = 0;
  FCanvas.FDragging := False;
  FCanvas.MouseCapture := False;
  FMuted := True;
  try
    FreezeList;
    FHits.Items.Clear;
  finally
    FMuted := False;
  end;
  // Rows start on the next tick: installing the scene already costs a few ms.
  FListed := 0;
  S := Format('Snapshot %d · %d roots · %d files · %d paths unverified · %d omitted',
    [FScene.View.Epoch,FScene.RootCount,FScene.Files,FScene.Unverified,FScene.Omitted]);
  if FScene.Preview then S := S + ' · inventory in progress';
  if FScene.NodesHidden > 0 then S := S + Format(' · %d hidden branches', [FScene.NodesHidden]);
  if FView.Search <> '' then S := S + Format(' · %d/%d search results', [Length(FScene.Hits),FScene.Matches]);
  FCoverage.Caption := S + LineEnding + 'Structural membership · semantic relationships unavailable';
  if (FScene.RootCount = 0) and not FScene.Preview then
    FCoverage.Caption := FCoverage.Caption + LineEnding +
      'Open a project, a Python folder or a file to see its structure here.';
  FCoverage.Hint := Trim(FScene.Gaps);
  FCoverage.ShowHint := True;
  UpdateInspector;
  if WasEmpty then FCanvas.Fit(False);
  if FRevealPending and IsCurrent then begin
    FRevealPending := False;
    FCanvas.Reveal(Selected);
  end;
  if FLocatePending and IsCurrent and not FScene.Preview then LocateInScene;
  FCanvas.Invalidate;
end;

// Select a file node requested from Source in the settled scene. A node
// outside the projection is shown in its containing group instead.
procedure TSpiderPane.LocateInScene;
var I: Integer; V: TSpiderVisual;
begin
  FLocatePending := False;
  FView.Target := '';
  if not FScene.HasLocated then begin
    FCoverage.Caption := FCoverage.Caption + LineEnding +
      'The active source is not part of the structural inventory.';
    Exit;
  end;
  V := FScene.Located;
  for I := 0 to High(FScene.Nodes) do
    if FScene.Nodes[I].Key = V.Key then begin
      SelectIndex(I);
      Exit;
    end;
  ShowInGroup(V);
end;

procedure TSpiderPane.Locate(const Source: String);
begin
  if Source = '' then Exit;
  FView.Target := Source;
  FLocatePending := True;
  Reproject;
end;

function TSpiderPane.Selected: Integer;
var I: Integer;
begin
  if (FSelection <> '') and (FScene <> nil) then
    for I := 0 to High(FScene.Nodes) do
      if FScene.Nodes[I].Key = FSelection then Exit(I);
  Result := -1;
end;

function TSpiderPane.Selection(out V: TSpiderVisual): Boolean;
var I: Integer;
begin
  Result := False;
  if not IsCurrent then Exit;
  I := Selected;
  if I >= 0 then begin
    V := FScene.Nodes[I];
    Exit(True);
  end;
  for I := 0 to High(FScene.Hits) do
    if FScene.Hits[I].Key = FSelection then begin
      V := FScene.Hits[I];
      Exit(True);
    end;
end;

procedure TSpiderPane.UpdateInspector;
var V: TSpiderVisual;
begin
  FOpen.Enabled := False;
  FExplore.Enabled := False;
  if not Selection(V) then begin
    FInspector.Caption := 'Select a file or group to inspect its membership.';
    Exit;
  end;
  FInspector.Caption := V.Kind + ' · ' + V.Title;
  FExplore.Caption := 'Explore group';
  if V.State = spNone then begin
    FExplore.Enabled := V.Children > 0;
    FInspector.Caption := FInspector.Caption + Format('%s%d direct members', [LineEnding,V.Children]);
    if V.Hidden > 0 then
      FInspector.Caption := FInspector.Caption + Format(' · %d not shown. Explore the group to show them.', [V.Hidden]);
  end else begin
    if (Selected < 0) and (V.Container <> '') then begin
      // A search result outside the projection can be shown in its group.
      FExplore.Caption := 'Show in group';
      FExplore.Enabled := True;
    end;
    FOpen.Enabled := V.State in [spUnverified,spUntitled];
    FInspector.Caption := FInspector.Caption + LineEnding + V.Path;
    if V.State = spUnverified then
      FInspector.Caption := FInspector.Caption + LineEnding + 'Disk path checked when opened.';
  end;
end;

procedure TSpiderPane.SelectIndex(Index: Integer; Scroll: Boolean);
begin
  if (Scene <> nil) and (Index >= 0) and (Index <= High(FScene.Nodes)) then
    FSelection := FScene.Nodes[Index].Key
  else FSelection := '';
  UpdateInspector;
  // Pointer selection never pans under the cursor.
  if Scroll and (FSelection <> '') then FCanvas.Reveal(Index);
  FCanvas.Invalidate;
end;

function TSpiderPane.FirstMember(Index: Integer): Integer;
var I: Integer;
begin
  if Scene <> nil then
    for I := Index+1 to High(FScene.Nodes) do
      if FScene.Nodes[I].Parent = Index then Exit(I);
  Result := -1;
end;

// Scope the graph to the result's containing group and keep it selected. The
// view is recorded so Back returns to the previous scope.
procedure TSpiderPane.ShowInGroup(const V: TSpiderVisual);
begin
  if V.Container = '' then Exit;
  RecordView;
  FView.Scope := V.Container;
  FSelection := V.Key;
  FRevealPending := True;
  Reproject;
end;

function TSpiderPane.PinIndex(const Key: String): Integer;
var I: Integer;
begin
  for I := Low(FPins) to High(FPins) do
    if FPins[I].Key = Key then Exit(I);
  Result := -1;
end;

// True after Back or Forward until the view changes: the current view is then
// the entry at FHistoryPos rather than a view not yet recorded.
function TSpiderPane.OnHistoryEntry: Boolean;
begin
  Result := (FHistoryPos >= 0) and (FHistoryPos < FHistoryCount) and
    (FHistory[FHistoryPos].View.Grouping = FView.Grouping) and
    (FHistory[FHistoryPos].View.Scope = FView.Scope) and
    (FHistory[FHistoryPos].View.Search = FView.Search);
end;

// Called before the view changes. Leaving a history entry branches there:
// later entries are dropped and the entry is kept once.
procedure TSpiderPane.RecordView;
var I: Integer;
begin
  if OnHistoryEntry then begin
    FHistoryCount := FHistoryPos+1;
    with FHistory[FHistoryPos] do begin
      Selection := FSelection;
      X := FCanvas.FX;
      Y := FCanvas.FY;
      Zoom := FCanvas.FZoom;
    end;
    Exit;
  end;
  if FHistoryPos = High(FHistory) then begin
    for I := Low(FHistory) to High(FHistory)-1 do FHistory[I] := FHistory[I+1];
  end else Inc(FHistoryPos);
  FHistoryCount := FHistoryPos+1;
  with FHistory[FHistoryPos] do begin
    View := FView;
    Selection := FSelection;
    X := FCanvas.FX;
    Y := FCanvas.FY;
    Zoom := FCanvas.FZoom;
  end;
end;

procedure TSpiderPane.History(Delta: Integer);
var Target: Integer;
begin
  if Delta < 0 then begin
    if (FHistoryPos < 0) or (FHistoryPos >= FHistoryCount) then Exit;
    if (FHistoryPos = FHistoryCount-1) and not OnHistoryEntry then begin
      RecordView;
      Dec(FHistoryPos);
      Target := FHistoryPos;
    end else Target := FHistoryPos-1;
  end else Target := FHistoryPos+1;
  if (Target < 0) or (Target >= FHistoryCount) then Exit;
  FHistoryPos := Target;
  with FHistory[Target] do begin
    FView.Grouping := View.Grouping;
    FView.Scope := View.Scope;
    FView.Search := View.Search;
    FSelection := Selection;
    FCanvas.FX := X;
    FCanvas.FY := Y;
    FCanvas.FZoom := Zoom;
  end;
  FMuted := True;
  try
    FSearch.Text := FView.Search;
    FGrouping.ItemIndex := Ord(FView.Grouping);
  finally FMuted := False end;
  Reproject;
end;

procedure TSpiderPane.Action(Sender: TObject);
var V: TSpiderVisual; I: Integer;
begin
  case TComponent(Sender).Tag of
    FitAll: FCanvas.Fit(False);
    FitSelected: FCanvas.Fit(True);
    Explore: if Selection(V) then begin
      if V.State = spNone then begin
        RecordView;
        FView.Scope := V.Key;
        Reproject;
      end else if Selected < 0 then ShowInGroup(V);
    end;
    Workspace: if FView.Scope <> '' then begin
      RecordView;
      FView.Scope := '';
      Reproject;
    end;
    OpenFile: Navigate;
    RefreshInventory: InventoryChanged;
    Back: History(-1);
    Forward: History(1);
    ResetLayout: begin
      for I := Low(FPins) to High(FPins) do begin
        FPins[I].Key := '';
        FPins[I].DX := 0;
        FPins[I].DY := 0;
      end;
      FCanvas.Fit(False);
    end;
    Pin: if FSelection <> '' then begin
      I := PinIndex(FSelection);
      if I >= 0 then begin
        FPins[I].Key := '';
        FPins[I].DX := 0;
        FPins[I].DY := 0;
      end else begin
        I := Low(FPins);
        while (I <= High(FPins)) and (FPins[I].Key <> '') do Inc(I);
        if I <= High(FPins) then FPins[I].Key := FSelection;
      end;
      FCanvas.Invalidate;
    end;
  end;
end;

procedure TSpiderPane.SearchChanged(Sender: TObject);
begin
  if FMuted then Exit;
  FView.Search := Trim(FSearch.Text);
  Reproject;
end;

procedure TSpiderPane.GroupingChanged(Sender: TObject);
begin
  if FMuted or (FGrouping.ItemIndex < 0) then Exit;
  RecordView;
  FView.Grouping := TSpiderGrouping(FGrouping.ItemIndex);
  FView.Scope := '';
  Reproject;
end;

procedure TSpiderPane.SearchSelected(Sender: TObject; User: Boolean);
var I: Integer;
begin
  if FMuted or not IsCurrent then Exit;
  I := FHits.ItemIndex;
  if FView.Search = '' then SelectIndex(I)
  else if (I >= 0) and (I <= High(FScene.Hits)) then begin
    FSelection := FScene.Hits[I].Key;
    UpdateInspector;
    FCanvas.Reveal(Selected);
    FCanvas.Invalidate;
  end;
end;

procedure TSpiderPane.SearchOpened(Sender: TObject);
begin
  SearchSelected(Sender, True);
  Navigate;
end;

procedure TSpiderPane.SearchKey(Sender: TObject; var Key: Word; Shift: TShiftState);
begin
  if (Key = VK_DOWN) and (Sender = FSearch) and (FHits.Items.Count > 0) then begin
    FHits.ItemIndex := 0;
    SearchSelected(FHits, True);
    if FHits.CanFocus then FHits.SetFocus;
    Key := 0;
  end else if Key = VK_RETURN then begin
    Navigate;
    Key := 0;
  end;
end;

procedure TSpiderPane.Navigate;
var V: TSpiderVisual;
begin
  if Selection(V) and (V.State in [spUnverified,spUntitled]) then FOnNavigate(V);
end;

procedure TSpiderPane.FocusCanvas;
begin
  if FCanvas.CanFocus then FCanvas.SetFocus;
end;

procedure TSpiderPane.FocusSearch;
begin
  if FSearch.CanFocus then FSearch.SetFocus;
end;

end.
