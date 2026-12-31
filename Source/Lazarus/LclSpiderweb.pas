// SPDX-License-Identifier: GPL-2.0-or-later
unit LclSpiderweb;

{$mode delphi}{$H+}{$codepage utf8}

interface

uses Classes, SysUtils, Types, Controls, Graphics, ExtCtrls, StdCtrls, ComCtrls, LCLType, LMessages,
  SpiderGraph, SpiderStructure, SpiderWorker, SpiderGeometry;

const
  // Index of the last part of the controls that follow the first paint.
  SpiderLastPart = 5;

type
  // oleacc's annotation service. Only the two calls at slots 5 and 7 are used.
  IAccPropServices = interface(IUnknown)
    ['{6E26E776-04F0-495D-80E4-3330352E3169}']
    procedure SetPropValue; stdcall;
    procedure SetPropServer; stdcall;
    procedure ClearProps; stdcall;
    procedure SetHwndProp; stdcall;
    function SetHwndPropStr(Wnd: HWND; ObjectId, ChildId: DWORD; const Prop: TGUID; Text: PWideChar): HRESULT; stdcall;
    procedure SetHwndPropServer; stdcall;
    function ClearHwndProps(Wnd: HWND; ObjectId, ChildId: DWORD; Props: PGUID; Count: Integer): HRESULT; stdcall;
  end;

  // UI Automation's smallest provider (IRawElementProviderSimple).
  ISpiderProvider = interface(IUnknown)
    ['{D6DD68D1-86FD-4332-8666-9ABEDEA2D24C}']
    function Options(out Value: LongInt): HRESULT; stdcall;
    function Pattern(Id: LongInt; out Value: Pointer): HRESULT; stdcall;
    function PropertyValue(Id: LongInt; Value: Pointer): HRESULT; stdcall; // a VARIANT
    function Host(out Value: Pointer): HRESULT; stdcall;
  end;

  TSpiderCursor = record
    Stage, Root, Index, RootId, DevId, OpenId: Integer;
  end;
  TSpiderCaptureStep = function(Input: TSpiderCapture; var Cursor: TSpiderCursor): Boolean of object;
  TSpiderNavigate = procedure(const Destination: TSpiderVisual) of object;
  // What the user wants of a scene that is not the structure. saBack and saForward are
  // offered in the structure, too. False: nothing was done.
  TSpiderAct = (saOpen, saExpand, saLeave, saBack, saForward);
  TSpiderActEvent = function(Act: TSpiderAct): Boolean of object;
  TSpiderFind = procedure(Scene: TSpiderScene; const Text: String) of object;
  TSpiderCamera = record
    X, Y, Zoom: Double;
  end;
  TSpiderPane = class;

  TSpiderCanvas = class(TCustomControl)
  private
    FPane: TSpiderPane;
    FGrid: TSpiderGrid;
    FIndexed: Boolean;
    FHover, FEdge, FLink: Integer;
    FZoom, FX, FY: Double;
    FPointer, FStart: TPoint;
    FDragging, FMoved: Boolean;
    FDrag: Integer;
    FDragX, FDragY: Double;
    FPaints, FPreviewPaints: QWord;
    // Set once UI Automation has asked for the canvas; FSpeaker is the same object.
    FProvider: IUnknown;
    FSpeaker: TObject;
    {$IFDEF SPIDER_MEMORY_AUDIT}FTracedEpoch: LongInt;{$ENDIF}
    function Box(Index: Integer): TRect;
    function Pixels: Double;
    procedure IndexScene;
    function Provider: ISpiderProvider;
    procedure SelectEdge(Child: Integer);
    procedure SelectLink(Index: Integer);
    procedure NextLink(Node: Integer);
    procedure PaintLinks(Scene: TSpiderScene; const Clip: TRect; SelectedIndex: Integer);
    function Beside(Index, DX, DY: Integer): Integer;
    function AnyVisible: Boolean;
    procedure Fit(OnlySelection: Boolean);
    procedure Reveal(Index: Integer);
    function PastDragThreshold(X, Y: Integer): Boolean;
    procedure MoveNode(Index: Integer; DX, DY: Double);
    procedure SceneReady(var Message: TLMessage); message SpiderReadyMessage;
  protected
    procedure CreateWnd; override;
    procedure ZoomAt(X, Y: Integer; Ratio: Double);
    procedure Pan(DX, DY: Integer);
    procedure Paint; override;
    procedure MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure MouseMove(Shift: TShiftState; X, Y: Integer); override;
    procedure MouseLeave; override;
    procedure MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure DblClick; override;
    function DoMouseWheel(Shift: TShiftState; WheelDelta: Integer; MousePos: TPoint): Boolean; override;
    procedure KeyDown(var Key: Word; Shift: TShiftState); override;
    procedure DoEnter; override;
    procedure DoExit; override;
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
    function Hit(X, Y: Integer; Indexed: Boolean = True): Integer;
    function NodeBox(Index: Integer): TRect;
    property SelectedEdge: Integer read FEdge;
    property SelectedLink: Integer read FLink; // or -1
    property Paints: QWord read FPaints;
    property PreviewPaints: QWord read FPreviewPaints;
  end;

  TSpiderPane = class(TPanel)
  private
    FView: TSpiderView;
    FScene: TSpiderScene;     // what is shown: one of these two
    FStructure: TSpiderScene; // of the worker
    FSemantic: TSpiderScene;
    FLeft: record             // the structure as the user has left it
      Selection: String;
      Camera: TSpiderCamera;
    end;
    FOnAct: TSpiderActEvent;
    FOnFind: TSpiderFind;
    FOnSelection, FOnStructure: TNotifyEvent;
    FWorker: TSpiderWorker;
    FInput: TSpiderCapture;
    FCursor: TSpiderCursor;
    FTimer: TTimer;
    FCanvas: TSpiderCanvas;
    FSearch: TEdit;
    FGrouping: TComboBox;
    FCoverage, FInspector: TLabel;
    FHits: TListView;
    FTools: TFlowPanel;
    // The Source selector, two halves of the toolbar, grouping, search and
    // results. FPart counts those shown.
    FPart: Integer;
    FPartQueued: Boolean;
    FOpened: QWord;
    FOnReveal, FOnSelector: TNotifyEvent;
    FOpen, FExplore: TButton;
    FActive, FInputReady, FMuted, FRevealPending, FLocatePending: Boolean;
    FStage: Integer;
    FLongestTick, FLongestStep, FLongestTake, FLongestFill: Double;
    FPartMs: array[0..SpiderLastPart] of Double;
    FLongestStage: Integer;
    FSelection: String;
    FOnCapture: TSpiderCaptureStep;
    FOnNavigate: TSpiderNavigate;
    FHistory: array[0..49] of record
      View: TSpiderView;
      Selection: String;
      X, Y, Zoom: Double;
    end;
    FHistoryPos, FHistoryCount: Integer;
    // A pin fixes a world position within one projection, so a changed
    // inventory lays out other nodes around it without moving it.
    FPins: array[0..31] of record
      Key, Scope: String;
      Grouping: TSpiderGrouping;
      X, Y: Double;
    end;
    // The selected node's row in the last settled projection. The camera
    // follows it when a refreshed inventory shifts the rows.
    FAnchor: record
      Key, Scope: String;
      Grouping: TSpiderGrouping;
      Top: Integer;
    end;
    FNames: IAccPropServices;
    FNamed: array[0..2] of HWND;
    FDescribed: HWND; // the canvas window that has a description
    FDescription: String;
    FNamesQueued: Boolean;
    procedure DescribeCanvas;
    procedure Announce;
    procedure NameChanged(const Before: String);
    function SpokenSelection: String;
    function NamesLost: Boolean;
    procedure NameLater(Data: PtrInt);
    procedure NameControls;
    procedure ShowPart(Part: Integer);
    procedure QueuePart;
    procedure RevealPart(Data: PtrInt);
    procedure Tick(Sender: TObject);
    procedure Step(Started: Int64);
    procedure Reproject;
    procedure UpdateScene;
    procedure UpdateInspector;
    procedure DescribeSelection;
    procedure History(Delta: Integer);
    function OnHistoryEntry: Boolean;
    procedure RecordView;
    procedure Action(Sender: TObject);
    procedure SearchChanged(Sender: TObject);
    procedure GroupingChanged(Sender: TObject);
    procedure ResultData(Sender: TObject; Item: TListItem);
    procedure SearchSelected(Sender: TObject; Item: TListItem; SelectedNow: Boolean);
    procedure SearchOpened(Sender: TObject);
    procedure SearchKey(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure Navigate;
    function CurrentScene: TSpiderScene;
    function StructureCurrent: Boolean;
    function Act(Which: TSpiderAct): Boolean;
    function GetCamera: TSpiderCamera;
    procedure SetCamera(const Value: TSpiderCamera);
    procedure ShowRows;
    procedure ShowSummary;
    procedure SelectionChanged;
    function LinkKey(Index: Integer): String;
    procedure KeepLink(const Key: String);
    function IsCurrent: Boolean;
    function Selected: Integer;
    function Selection(out V: TSpiderVisual): Boolean;
    function FirstMember(Index: Integer): Integer;
    procedure ShowInGroup(const V: TSpiderVisual);
    procedure LocateInScene;
    function PinIndex(const Key: String): Integer;
    function PinAt(const Key: String; X, Y: Double): Boolean;
    function PinsOverlap(Index: Integer): Boolean;
    procedure KeepAnchor;
    procedure SideResized(Sender: TObject);
    procedure HitsResized(Sender: TObject);
  public
    constructor Create(AOwner: TComponent; Container: TWinControl; Capture: TSpiderCaptureStep;
      OpenSource: TSpiderNavigate); reintroduce;
    destructor Destroy; override;
    procedure SetActive(Value: Boolean);
    function PartMs(Part: Integer): Double;
    function ControlsShown: Boolean;
    procedure ShowAll;
    procedure InventoryChanged;
    procedure Locate(const Source: String);
    procedure SelectIndex(Index: Integer; Scroll: Boolean = True);
    // Shows another scene in place of the structure and owns it. Nil: the structure again.
    // Whole: the user sees all of it. Otherwise the camera stays where it is.
    procedure Present(Scene: TSpiderScene; const Selection: String; Whole: Boolean);
    // Relationships and details for the structure that is shown now.
    procedure Overlay(const Links: array of TSpiderLink; const Details: array of String);
    function SelectedLink: Integer;
    function Structure: TSpiderScene; // if it is shown and complete
    procedure FocusCanvas;
    procedure FocusSearch;
    // Called with a panel after its controls get their native windows.
    property OnReveal: TNotifyEvent read FOnReveal write FOnReveal;
    // Shows the host's selector buttons, the first part after the first paint.
    property OnSelector: TNotifyEvent read FOnSelector write FOnSelector;
    property Scene: TSpiderScene read CurrentScene;
    property GraphCanvas: TSpiderCanvas read FCanvas;
    property SelectionKey: String read FSelection;
    property Camera: TSpiderCamera read GetCamera write SetCamera;
    property OnAct: TSpiderActEvent read FOnAct write FOnAct;
    property OnFind: TSpiderFind read FOnFind write FOnFind; // fills Hits
    property OnSelection: TNotifyEvent read FOnSelection write FOnSelection;
    property OnStructure: TNotifyEvent read FOnStructure write FOnStructure; // there is a new one
    // The current inventory epoch. A scene is current only when it matches.
    property Epoch: LongInt read FView.Epoch;
    // The longest UI-thread tick (capture slice, scene take and submit) in ms,
    // and its parts: one capture step (with its cursor stage), installing a
    // scene and publishing the virtual row count. Measurement only.
    property LongestTick: Double read FLongestTick write FLongestTick;
    property LongestStep: Double read FLongestStep write FLongestStep;
    property LongestStage: Integer read FLongestStage;
    property LongestTake: Double read FLongestTake write FLongestTake;
    property LongestFill: Double read FLongestFill write FLongestFill;

  end;

// Test hook: observes the pane worker's build checkpoints. Nil in the IDE.
var SpiderPaneObserver: TSpiderObserver = nil;

implementation

uses Math, Forms, LCLIntf, Windows, ActiveX
  {$IFDEF SPIDER_MEMORY_AUDIT}, SpiderMemoryTrace{$ENDIF};

const
  ClassAccPropServices: TGUID = '{B5F8350B-0548-48B1-A6EE-88BD00B4A5E7}';
  AccessibleNameProperty: TGUID = '{608D3DF8-8128-4AA7-A428-F55E49267291}';
  AccessibleDescriptionProperty: TGUID = '{4D48DFE4-BD3F-491F-A648-492D6F20C588}';
  ObjectClient = DWORD(-4);
  LastPart = SpiderLastPart;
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

type
  // Speaks for the canvas. UI Automation delivers a notification to other
  // processes only from a window that has a provider of its own. The window
  // supplies everything except the name and description.
  TSpiderProvider = class(TInterfacedObject, ISpiderProvider)
  private
    FCanvas: TSpiderCanvas; // nil once the canvas is gone
  public
    function Options(out Value: LongInt): HRESULT; stdcall;
    function Pattern(Id: LongInt; out Value: Pointer): HRESULT; stdcall;
    function PropertyValue(Id: LongInt; Value: Pointer): HRESULT; stdcall; // a VARIANT
    function Host(out Value: Pointer): HRESULT; stdcall;
  end;

const
  RootObject = -25; // UiaRootObjectId
  NameId = 30005;

var
  HostProvider: function(Wnd: HWND; out Provider: Pointer): HRESULT; stdcall;
  ReturnProvider: function(Wnd: HWND; W: WPARAM; L: LPARAM; const Provider: ISpiderProvider): LRESULT; stdcall;
  // The two values are VARIANTs, which this calling convention passes by address.
  RaisePropertyChanged: function(const Provider: ISpiderProvider; Id: LongInt; OldValue, NewValue: Pointer): HRESULT; stdcall;
  // Windows 10 1709 and later. The two texts are BSTRs.
  RaiseNotification: function(const Provider: ISpiderProvider; Kind, Processing: LongInt;
    Text, Activity: PWideChar): HRESULT; stdcall;
  SetSubclass: function(Wnd: HWND; Proc: Pointer; Id: UINT_PTR; Data: DWORD_PTR): BOOL; stdcall;
  RemoveSubclass: function(Wnd: HWND; Proc: Pointer; Id: UINT_PTR): BOOL; stdcall;
  DefSubclass: function(Wnd: HWND; Msg: UINT; W: WPARAM; L: LPARAM): LRESULT; stdcall;

procedure SetText(var Value: TVariantArg; const S: String);
begin
  Value.vt := VT_BSTR;
  Value.bstrVal := SysAllocString(PWideChar(UTF8Decode(S)));
end;

function TSpiderProvider.Options(out Value: LongInt): HRESULT; stdcall;
begin
  Value := 2 or $20; // server side, called on the window's own thread
  Result := S_OK;
end;

function TSpiderProvider.Pattern(Id: LongInt; out Value: Pointer): HRESULT; stdcall;
begin
  Value := nil;
  Result := S_OK;
end;

function TSpiderProvider.PropertyValue(Id: LongInt; Value: Pointer): HRESULT; stdcall;
const
  ControlTypeId = 30003;
  FullDescriptionId = 30159;
  PaneControl = 50033;
begin
  PVariantArg(Value)^ := Default(TVariantArg);
  Result := S_OK;
  if FCanvas = nil then Exit;
  case Id of
    NameId: SetText(PVariantArg(Value)^, FCanvas.Caption);
    FullDescriptionId: SetText(PVariantArg(Value)^,
      StringReplace(FCanvas.FPane.FInspector.Caption, LineEnding, '. ', [rfReplaceAll]));
    ControlTypeId: begin
      PVariantArg(Value)^.vt := VT_I4;
      PVariantArg(Value)^.lVal := PaneControl;
    end;
  end;
end;

function TSpiderProvider.Host(out Value: Pointer): HRESULT; stdcall;
begin
  Value := nil;
  if FCanvas = nil then Exit(E_FAIL);
  Result := HostProvider(FCanvas.Handle, Value);
end;

// The LCL does not pass this query to controls.
function CanvasProc(Wnd: HWND; Msg: UINT; W: WPARAM; L: LPARAM; Id: UINT_PTR; Data: DWORD_PTR): LRESULT; stdcall;
begin
  case Msg of
    WM_GETOBJECT: if LongInt(L) = RootObject then
      Exit(ReturnProvider(Wnd, W, L, TSpiderCanvas(Data).Provider));
    WM_NCDESTROY: begin
      ReturnProvider(Wnd, 0, 0, nil); // lets UI Automation release the provider
      RemoveSubclass(Wnd, @CanvasProc, Id);
    end;
  end;
  Result := DefSubclass(Wnd, Msg, W, L);
end;

procedure TSpiderCanvas.CreateWnd;
begin
  inherited;
  if Assigned(SetSubclass) and Assigned(RemoveSubclass) and Assigned(DefSubclass) and
     Assigned(HostProvider) and Assigned(ReturnProvider) then
    SetSubclass(Handle, @CanvasProc, 1, DWORD_PTR(Self));
end;

function TSpiderCanvas.Provider: ISpiderProvider;
var P: TSpiderProvider;
begin
  if FProvider = nil then begin
    P := TSpiderProvider.Create;
    P.FCanvas := Self;
    FProvider := P as ISpiderProvider;
    FSpeaker := P;
  end;
  Result := FProvider as ISpiderProvider;
end;

constructor TSpiderCanvas.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  TabStop := True;
  DoubleBuffered := True;
  FZoom := 1;
  FX := 20;
  FY := 20;
  FDrag := -1;
  FHover := -1;
  FEdge := -1;
  FLink := -1;
  FGrid := TSpiderGrid.Create;
  AccessibleName := 'Workspace structure';
  Hint := 'Arrows follow membership. Space selects the incoming edge. Enter opens or explores.' + LineEnding +
    'Ctrl+arrows pan. Shift+arrows move and pin the selection. Plus and minus zoom.';
  ShowHint := True;
end;

destructor TSpiderCanvas.Destroy;
begin
  if FSpeaker <> nil then TSpiderProvider(FSpeaker).FCanvas := nil;
  FGrid.Free;
  inherited;
end;

// Windows may deliver the poll timer late, so a finished scene announces itself.
procedure TSpiderCanvas.SceneReady(var Message: TLMessage);
begin
  FPane.Tick(nil);
  // The next scene's message would overtake a pending paint and hide this one.
  Update;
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
    DX := FPane.FPins[PinId].X - World.Left;
    DY := FPane.FPins[PinId].Y - World.Top;
  end;
  if FDragging and (Index = FDrag) then begin
    DX := DX + FDragX;
    DY := DY + FDragY;
  end;
  P := Pixels;
  Result := Types.Rect(Round(FX + (World.Left+DX)*P), Round(FY + (World.Top+DY)*P),
    Round(FX + (World.Right+DX)*P), Round(FY + (World.Bottom+DY)*P));
end;

procedure TSpiderCanvas.IndexScene;
var I: Integer;
begin
  for I := 0 to High(FPane.FScene.Nodes) do FGrid.Boxes[I] := Box(I);
  FGrid.Build(FPane.FScene,ClientWidth,ClientHeight,Scale96ToForm(3));
  FIndexed := True;
end;

function TSpiderCanvas.NodeBox(Index: Integer): TRect;
begin
  Result := Box(Index);
end;

function TSpiderCanvas.Hit(X,Y: Integer; Indexed: Boolean): Integer;
begin
  if FPane.Scene = nil then Exit(-1);
  if not FIndexed then IndexScene;
  Result := FGrid.Pick(FPane.FScene,X,Y,Indexed);
end;

procedure TSpiderCanvas.SelectEdge(Child: Integer);
begin
  if (FPane.Scene = nil) or (Child <= 0) then Exit;
  FPane.SelectIndex(Child,False);
  FEdge := Child;
  FPane.UpdateInspector;
  FPane.Announce;
end;

// The selected node stays, so that Space goes on with its next link.
procedure TSpiderCanvas.SelectLink(Index: Integer);
var I: Integer;
begin
  if (FPane.Scene = nil) or (Index < 0) or (Index > High(FPane.FScene.Links)) then Exit;
  I := FPane.Selected;
  with FPane.FScene.Links[Index] do
    if (I < 0) or ((I <> Source) and (I <> Target)) then FPane.FSelection := FPane.FScene.Nodes[Source].Key;
  FEdge := -1;
  FLink := Index;
  FPane.SelectionChanged;
  FPane.Announce;
  Invalidate;
end;

procedure TSpiderCanvas.NextLink(Node: Integer);
var I: Integer;
begin
  for I := FLink+1 to High(FPane.FScene.Links) do
    with FPane.FScene.Links[I] do
      if (Source = Node) or (Target = Node) then begin SelectLink(I); Exit end;
  // After the last one, the node itself again.
  if FLink < 0 then Exit;
  FPane.SelectIndex(Node,False);
  FPane.Announce;
end;

// The nearest node in a direction. What is straight ahead comes before what is aside.
function TSpiderCanvas.Beside(Index, DX, DY: Integer): Integer;
var I, Along, Aside, Score, Best: Integer; A, B: TRect;
begin
  Result := -1;
  Best := MaxInt;
  A := FPane.FScene.Nodes[Index].Bounds;
  for I := 0 to High(FPane.FScene.Nodes) do begin
    B := FPane.FScene.Nodes[I].Bounds;
    Along := (B.Left-A.Left)*DX + (B.Top-A.Top)*DY;
    Aside := Abs((B.Left-A.Left)*DY) + Abs((B.Top-A.Top)*DX);
    if (I = Index) or (Along <= 0) or ((DY <> 0) and (Aside > 0)) then Continue;
    Score := Along*4 + Aside;
    if Score < Best then begin Best := Score; Result := I end;
  end;
end;

function TSpiderCanvas.AnyVisible: Boolean;
var I: Integer; R: TRect;
begin
  Result := False;
  if FPane.Scene <> nil then
    for I := 0 to High(FPane.FScene.Nodes) do
      if IntersectRect(R, Box(I), ClientRect) then Exit(True);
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
  FIndexed := False;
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
  FIndexed := False;
  Invalidate;
end;

procedure TSpiderCanvas.ZoomAt(X, Y: Integer; Ratio: Double);
var Zoom: Double;
begin
  Zoom := EnsureRange(FZoom * Ratio, 0.025, 4.0);
  FX := X + (FX-X)*Zoom/FZoom;
  FY := Y + (FY-Y)*Zoom/FZoom;
  FZoom := Zoom;
  FIndexed := False;
  Invalidate;
end;

procedure TSpiderCanvas.Pan(DX, DY: Integer);
begin
  FX := FX + DX;
  FY := FY + DY;
  FIndexed := False;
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

// Validated ones are solid with a filled arrow, reports are dashed, and what is not
// followed or outdated is dotted. No difference is only a colour.
procedure TSpiderCanvas.PaintLinks(Scene: TSpiderScene; const Clip: TRect; SelectedIndex: Integer);
var Dashes, Dots: TPenPattern; I, J, D, Size: Integer; P: TSpiderRoute; Bold, Seen: Boolean; Arrow: array[0..2] of TPoint;
begin
  Dashes := [6, 4];
  Dots := [2, 4];
  Size := Max(3, Min(Scale96ToForm(6), Round(8*Pixels)));
  Canvas.Pen.Color := FPane.Font.Color;
  Canvas.Pen.EndCap := pecFlat;
  Canvas.Pen.Cosmetic := False;
  for I := 0 to Min(High(Scene.Links), SpiderLinkLimit-1) do begin
    P := FGrid.LinkRoutes[I];
    Seen := False;
    for J := 1 to 3 do
      Seen := Seen or ((Max(P[J-1].X,P[J].X) >= Clip.Left) and (Min(P[J-1].X,P[J].X) <= Clip.Right) and
        (Max(P[J-1].Y,P[J].Y) >= Clip.Top) and (Min(P[J-1].Y,P[J].Y) <= Clip.Bottom));
    if not Seen then Continue;
    with Scene.Links[I] do Bold := (I = FLink) or (FHover = FirstLink-I) or
      ((FLink < 0) and (SelectedIndex >= 0) and ((Source = SelectedIndex) or (Target = SelectedIndex)));
    Canvas.Pen.Width := 1 + Ord(Bold) + Ord(I = FLink);
    if Scene.Links[I].Style = slValidated then Canvas.Pen.Style := psSolid
    else begin
      Canvas.Pen.Style := psPattern;
      if Scene.Links[I].Style = slReported then Canvas.Pen.SetPattern(Dashes) else Canvas.Pen.SetPattern(Dots);
    end;
    Canvas.Polyline(P);
    // At the end that is used.
    D := Sign(P[3].X-P[2].X);
    if D = 0 then Continue;
    Arrow[0] := Types.Point(P[3].X-D*Size, P[3].Y-Size div 2);
    Arrow[1] := P[3];
    Arrow[2] := Types.Point(P[3].X-D*Size, P[3].Y+Size div 2);
    Canvas.Pen.Style := psSolid;
    if Scene.Links[I].Style = slValidated then begin
      Canvas.Brush.Color := FPane.Font.Color;
      Canvas.Polygon(Arrow);
    end else Canvas.Polyline(Arrow);
  end;
  Canvas.Pen.Style := psSolid;
  Canvas.Pen.Cosmetic := True;
  Canvas.Pen.EndCap := pecRound;
end;

procedure TSpiderCanvas.Paint;
var I, ParentIndex, SelectedIndex, X, Y, PX, PY: Integer;
    A, B, Clip, DrawRect: TRect; Style: TTextStyle; Scene: TSpiderScene;
begin
  {$IFDEF SPIDER_MEMORY_AUDIT}TraceSpiderMemory('canvas_paint', Ord(IsVisible), Width, Height);{$ENDIF}
  Canvas.Brush.Color := FPane.Color;
  Canvas.FillRect(ClientRect);
  {$IFDEF SPIDER_MEMORY_AUDIT}TraceSpiderBitmap(Canvas.Handle);{$ENDIF}
  Scene := FPane.Scene;
  if Scene <> nil then begin
    Inc(FPaints);
    if Scene.Preview then Inc(FPreviewPaints);
    if not FPane.FNamesQueued and (FPane.FPart > LastPart) and FPane.NamesLost then begin
      FPane.FNamesQueued := True;
      Application.QueueAsyncCall(FPane.NameLater, 0);
    end;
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
    IndexScene;
    for I := 1 to High(Scene.Nodes) do begin
      ParentIndex := Scene.Nodes[I].Parent;
      if ParentIndex < 0 then Continue;
      A := FGrid.Boxes[ParentIndex];
      B := FGrid.Boxes[I];
      PX := A.Right;
      PY := (A.Top+A.Bottom) div 2;
      X := B.Left;
      Y := (B.Top+B.Bottom) div 2;
      if (Max(PX,X) < Clip.Left) or (Min(PX,X) > Clip.Right) or
         (Max(PY,Y) < Clip.Top) or (Min(PY,Y) > Clip.Bottom) then Continue;
      Canvas.Pen.Color := FPane.Font.Color;
      Canvas.Pen.Width := 1 + Ord((I = SelectedIndex) or (ParentIndex = SelectedIndex) or
        (I = FHover) or (ParentIndex = FHover) or (FHover = -I-1)) + Ord(I = FEdge);
      Canvas.Polyline(FGrid.Routes[I]);
      if X-PX > 8 then Canvas.Polyline([Types.Point(X-4,Y-3), Types.Point(X,Y), Types.Point(X-4,Y+3)]);
    end;
    if Length(Scene.Links) > 0 then PaintLinks(Scene, Clip, SelectedIndex);
    Style := Canvas.TextStyle;
    Style.Layout := tlCenter;
    Style.SingleLine := True;
    Style.EndEllipsis := True;
    Style.Clipping := True;
    for I := 0 to High(Scene.Nodes) do begin
      B := FGrid.Boxes[I];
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
      if FPane.PinIndex(Scene.Nodes[I].Key) >= 0 then begin
        // A solid corner marks a pin without relying on colour.
        Canvas.Brush.Color := Canvas.Font.Color;
        X := Max(4, Min(Scale96ToForm(9), (B.Bottom-B.Top) div 2));
        Canvas.Polygon([Types.Point(B.Right-X,B.Top), Types.Point(B.Right-1,B.Top),
          Types.Point(B.Right-1,B.Top+X)]);
        Canvas.Brush.Color := FPane.Color;
        if I = SelectedIndex then Canvas.Brush.Color := clHighlight;
      end;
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
  if FDrag < -1 then begin
    if FDrag <= FirstLink then SelectLink(FirstLink-FDrag) else SelectEdge(-FDrag-1);
    Exit;
  end;
  FDragging := True;
  FMoved := False;
  FDragX := 0;
  FDragY := 0;
  MouseCapture := True;
  if FDrag >= 0 then FPane.SelectIndex(FDrag, False);
end;

function TSpiderCanvas.PastDragThreshold(X, Y: Integer): Boolean;
begin
  Result := Abs(X-FStart.X)+Abs(Y-FStart.Y) > 3;
end;

procedure TSpiderCanvas.MouseMove(Shift: TShiftState; X, Y: Integer);
var Target: Integer;
begin
  inherited;
  if not FDragging then begin
    Target := Hit(X,Y);
    if Target <> FHover then begin FHover := Target; Invalidate end;
    Exit;
  end;
  FMoved := FMoved or PastDragThreshold(X,Y);
  if FDrag < 0 then begin
    // Keep the press point until a pan begins so click jitter never moves
    // the camera and the first pan step includes the whole displacement.
    if not FMoved then Exit;
    FX := FX + X-FPointer.X;
    FY := FY + Y-FPointer.Y;
  end else begin
    FDragX := (X-FStart.X)/Pixels;
    FDragY := (Y-FStart.Y)/Pixels;
  end;
  FPointer := Types.Point(X,Y);
  Invalidate;
end;

procedure TSpiderCanvas.MouseLeave;
begin
  inherited;
  if FHover <> -1 then begin FHover := -1; Invalidate end;
end;

procedure TSpiderCanvas.MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  inherited;
  if (Button <> mbLeft) or not FDragging then Exit;
  FDragging := False;
  MouseCapture := False;
  if FMoved and (FDrag >= 0) then MoveNode(FDrag, FDragX, FDragY);
  // Capture can deliver a release outside the canvas or without a final
  // move. Returning to the start of a pan must not turn it into a click.
  if (FDrag = -1) and not FMoved and not PastDragThreshold(X,Y) and
     Types.PtInRect(ClientRect,Types.Point(X,Y)) and (Hit(X,Y) = -1) then
    FPane.SelectIndex(-1);
  FIndexed := False;
  Invalidate;
end;

// Place a node at an offset from where it is shown and pin it there.
procedure TSpiderCanvas.MoveNode(Index: Integer; DX, DY: Double);
var I: Integer; Key: String; X, Y: Double;
begin
  if (FPane.Scene = nil) or (Index < 0) or (Index > High(FPane.FScene.Nodes)) then Exit;
  Key := FPane.FScene.Nodes[Index].Key;
  X := FPane.FScene.Nodes[Index].Bounds.Left;
  Y := FPane.FScene.Nodes[Index].Bounds.Top;
  I := FPane.PinIndex(Key);
  if I >= 0 then begin
    X := FPane.FPins[I].X;
    Y := FPane.FPins[I].Y;
  end;
  FPane.PinAt(Key, X+DX, Y+DY);
  FIndexed := False;
  FPane.UpdateInspector;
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
var I, DX, DY: Integer;
begin
  if FPane.Scene <> nil then begin
    I := FPane.Selected;
    // Keyboard equivalents of dragging: Ctrl moves the view, Shift moves and
    // pins the selected node.
    if (Key in [VK_LEFT,VK_RIGHT,VK_UP,VK_DOWN]) and (Shift * [ssCtrl,ssShift] <> []) then begin
      DX := Ord(Key = VK_RIGHT) - Ord(Key = VK_LEFT);
      DY := Ord(Key = VK_DOWN) - Ord(Key = VK_UP);
      if ssCtrl in Shift then Pan(-DX * Max(1,ClientWidth div 8), -DY * Max(1,ClientHeight div 8))
      else MoveNode(I, DX*15, DY*15);
      Key := 0;
      Exit;
    end;
    if FPane.FScene.Semantic then
      case Key of
        VK_LEFT, VK_RIGHT, VK_UP, VK_DOWN: begin
          DX := Ord(Key = VK_RIGHT) - Ord(Key = VK_LEFT);
          DY := Ord(Key = VK_DOWN) - Ord(Key = VK_UP);
          if I < 0 then FPane.SelectIndex(0)
          else if Beside(I, DX, DY) >= 0 then FPane.SelectIndex(Beside(I, DX, DY));
          Key := 0;
          Exit;
        end;
        VK_RETURN: if ssCtrl in Shift then begin
          if FPane.FExplore.Enabled then FPane.Action(FPane.FExplore);
          Key := 0;
          Exit;
        end;
      end;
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
      // The line of membership first, then the relationships.
      VK_SPACE: if (Shift = []) and (I >= 0) then
        if (FEdge < 0) and (FLink < 0) and (FPane.FScene.Nodes[I].Parent >= 0) then SelectEdge(I)
        else if Length(FPane.FScene.Links) > 0 then NextLink(I);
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
var Tools: TFlowPanel; Side: TPanel;
  function Button(const Caption: String; Id: Integer): TButton;
  begin
    Result := TButton.Create(Self);
    Result.Parent := Tools;
    // The caption sets the width at any font and DPI.
    Result.AutoSize := True;
    Result.Caption := Caption;
    Result.Tag := Id;
    Result.OnClick := Action;
    Result.Visible := False;
  end;
begin
  inherited Create(AOwner);
  Name := 'StructuralSpiderweb';
  Caption := ''; // naming a panel also gives it a caption, which it paints
  Parent := Container;
  Align := alClient;
  BevelOuter := bvNone;
  FOnCapture := Capture;
  FOnNavigate := OpenSource;
  FView.Epoch := 1;
  FView.Layout := 1;
  FHistoryPos := -1;
  // Buttons wrap to another row when the editor area is narrow.
  Tools := TFlowPanel.Create(Self);
  FTools := Tools;
  Tools.BevelOuter := bvNone;
  Tools.Parent := Self;
  Tools.Align := alTop;
  // The usual height, held until the buttons show and size the panel.
  Tools.Height := Scale96ToForm(29);
  Button('Fit all', FitAll);
  Button('Fit selection', FitSelected);
  FExplore := Button('Explore group', Explore);
  Button('Workspace', Workspace);
  Button('Back', Back);
  Button('Forward', Forward);
  Button('Reset layout', ResetLayout);
  Button('Refresh', RefreshInventory);
  Button('Pin / unpin', Pin);
  FOpen := Button('Open file', OpenFile);
  Side := TPanel.Create(Self);
  Side.Parent := Self;
  Side.Align := alRight;
  Side.Width := Scale96ToForm(235);
  Side.BevelOuter := bvLowered;
  FGrouping := TComboBox.Create(Self);
  FGrouping.Parent := Side;
  FGrouping.Align := alTop;
  FGrouping.Style := csDropDownList;
  FGrouping.Items.Add('Virtual folders');
  FGrouping.Items.Add('Physical folders');
  FGrouping.Items.Add('Project membership');
  FGrouping.ItemIndex := Ord(sgVirtual);
  FGrouping.OnChange := GroupingChanged;
  FSearch := TEdit.Create(Self);
  FSearch.Name := 'SpiderwebSearch';
  FSearch.Text := ''; // naming the control also sets its text
  FSearch.Parent := Side;
  FSearch.Top := FGrouping.Top + FGrouping.Height;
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
  FInspector.ShowHint := True;
  // A virtual native report view requests only the visible labels. Publishing
  // a scene changes one count without inserting rows or suspending redraw.
  FHits := TListView.Create(Self);
  FHits.OwnerData := True;
  FHits.ViewStyle := vsReport;
  FHits.ShowColumnHeaders := False;
  FHits.ReadOnly := True;
  FHits.RowSelect := True;
  FHits.HideSelection := False;
  FHits.AccessibleName := 'Spiderweb results';
  FHits.OnData := ResultData;
  FHits.Name := 'SpiderwebResults';
  FHits.Parent := Side;
  FHits.Align := alClient;
  FHits.Columns.Add;
  FHits.OnResize := HitsResized;
  FHits.OnSelectItem := SearchSelected;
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
  Side.OnResize := SideResized;
  SideResized(Side);
  UpdateInspector;
  FGrouping.Visible := False;
  FSearch.Visible := False;
  FHits.Visible := False;
  FOpened := GetTickCount64;
end;

// Creating every native window in the opening command would block input for
// longer than one graph stall may, and would delay the structure itself. The
// command reserves the panels and shows the canvas. After the first scene has
// painted, each part of the controls follows in a dispatch of its own.
procedure TSpiderPane.ShowPart(Part: Integer);
var I: Integer; Panel: TWinControl;
begin
  if Part = 0 then begin
    if Assigned(FOnSelector) then FOnSelector(Self);
    Exit;
  end;
  Panel := FTools;
  if Part > 2 then Panel := FSearch.Parent;
  DisableAutoSizing;
  try
    case Part of
      1: for I := 0 to FTools.ControlCount div 2-1 do FTools.Controls[I].Visible := True;
      2: begin
        for I := 0 to FTools.ControlCount-1 do FTools.Controls[I].Visible := True;
        FTools.AutoSize := True;
      end;
      3: FGrouping.Visible := True;
      4: FSearch.Visible := True;
      5: FHits.Visible := True;
    end;
  finally
    EnableAutoSizing;
  end;
  if Assigned(FOnReveal) then FOnReveal(Panel);
end;

procedure TSpiderPane.QueuePart;
const
  LatestMs = 200; // a slow inventory must not hold back the controls
begin
  if FPartQueued or (FPart > LastPart) then Exit;
  if (FCanvas.Paints = 0) and FTimer.Enabled and (FWorker <> nil) and
     (GetTickCount64-FOpened < LatestMs) then Exit;
  FPartQueued := True;
  Application.QueueAsyncCall(RevealPart, 0);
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

// Time one dispatch took to create its native controls. Measurement only.
function TSpiderPane.PartMs(Part: Integer): Double;
begin
  Result := FPartMs[Part];
end;

procedure TSpiderPane.ShowAll;
begin
  FCanvas.Fit(False);
end;

function TSpiderPane.ControlsShown: Boolean;
begin
  Result := FPart > LastPart;
end;

procedure TSpiderPane.RevealPart(Data: PtrInt);
var Started: Int64;
begin
  FPartQueued := False;
  Started := SliceClock;
  ShowPart(FPart);
  FPartMs[FPart] := SliceMs(Started);
  Inc(FPart);
  if FPart > LastPart then NameControls;
end;

// The inspector never takes more than a third of the side panel, so results
// stay visible in a short editor area. Its hint holds the full text. A symbol has more
// to say, such as what was not asked yet, and gets half.
procedure TSpiderPane.SideResized(Sender: TObject);
var Share: Integer;
begin
  Share := 3;
  if FSemantic <> nil then Share := 2;
  // Measuring text here would create every native handle before the layout.
  FInspector.Height := Min(Scale96ToForm(105), Max(Scale96ToForm(18),
    TWinControl(Sender).ClientHeight div Share));
end;

// One column inside the list needs no horizontal scroll bar. It always leaves
// room for the vertical one, so publishing rows never resizes the column.
procedure TSpiderPane.HitsResized(Sender: TObject);
var Room: Integer;
begin
  Room := Max(1, FHits.Width - GetSystemMetrics(SM_CXVSCROLL) - 2*GetSystemMetrics(SM_CXEDGE));
  if FHits.Columns[0].Width <> Room then FHits.Columns[0].Width := Room;
end;

// Windows names an edit, list or combo box after a preceding label window.
// This pane has none, so it annotates the native handles directly.
procedure TSpiderPane.NameControls;
const
  Titles: array[0..2] of UnicodeString = ('Group structure by', 'Find files by name or path', 'Spiderweb results');
var I: Integer; Controls: array[0..2] of TWinControl;
begin
  Controls[0] := FGrouping;
  Controls[1] := FSearch;
  Controls[2] := FHits;
  for I := 0 to High(Controls) do begin
    if not Controls[I].HandleAllocated or (FNamed[I] = Controls[I].Handle) then Continue;
    if (FNames = nil) and Failed(CoCreateInstance(ClassAccPropServices, nil, CLSCTX_INPROC_SERVER,
      IAccPropServices, FNames)) then Exit;
    if Succeeded(FNames.SetHwndPropStr(Controls[I].Handle, ObjectClient, 0, AccessibleNameProperty,
      PWideChar(Titles[I]))) then FNamed[I] := Controls[I].Handle;
  end;
  DescribeCanvas;
end;

// A theme or DPI change can recreate a control's window, which drops its name.
function TSpiderPane.NamesLost: Boolean;
begin
  Result := (FNames <> nil) and (
    (FGrouping.HandleAllocated and (FNamed[0] <> FGrouping.Handle)) or
    (FSearch.HandleAllocated and (FNamed[1] <> FSearch.Handle)) or
    (FHits.HandleAllocated and (FNamed[2] <> FHits.Handle)));
end;

procedure TSpiderPane.NameLater(Data: PtrInt);
begin
  FNamesQueued := False;
  NameControls;
end;

destructor TSpiderPane.Destroy;
var I: Integer;
begin
  Application.RemoveAsyncCalls(Self);
  if FNames <> nil then
    for I := 0 to High(FNamed) do
      if Windows.IsWindow(FNamed[I]) then
        FNames.ClearHwndProps(FNamed[I], ObjectClient, 0, @AccessibleNameProperty, 1);
  if (FNames <> nil) and Windows.IsWindow(FDescribed) then
    FNames.ClearHwndProps(FDescribed, ObjectClient, 0, @AccessibleDescriptionProperty, 1);
  FNames := nil;
  if FTimer <> nil then FTimer.Enabled := False;
  if FHits <> nil then FHits.OnData := nil;
  FScene := nil;
  if FWorker <> nil then FWorker.Close(FStructure, FInput);
  FWorker := nil;
  FreeAndNil(FSemantic);
  inherited Destroy;
end;

procedure TSpiderPane.SetActive(Value: Boolean);
begin
  if FActive = Value then Exit;
  FActive := Value;
  // Hiding the graph drops captures the worker had not built. Without a settled
  // scene of this epoch nothing else would ever deliver one.
  if Value and ((FStage < 2) or (FStructure = nil) or FStructure.Preview or
     (FStructure.View.Epoch <> FView.Epoch)) then InventoryChanged;
  if FWorker <> nil then FWorker.SetView(FView, Value);
  FTimer.Enabled := Value;
  // The first capture slice starts now, not at the first timer message.
  if Value then Tick(nil);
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
    if FSemantic = nil then FCoverage.Caption := 'Collecting workspace inventory…';
    FTimer.Enabled := True;
  end;
  if FSemantic <> nil then Exit; // the structure is made again behind it
  FCanvas.FDragging := False;
  FCanvas.MouseCapture := False;
  FCanvas.Invalidate;
  FHits.Items.Clear;
  FCoverage.Hint := '';
  UpdateInspector;
end;

procedure TSpiderPane.Tick(Sender: TObject);
var Started: Int64;
begin
  if not FActive then Exit;
  Started := SliceClock;
  try
    Step(Started);
    QueuePart;
    if FPart <= LastPart then FTimer.Enabled := True;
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
  if FCanvas.HandleAllocated then FWorker.Listener := FCanvas.Handle;
  One := SliceClock;
  if FWorker.Take(FStructure,FView,Busy,ErrorText) then begin
    if FSemantic = nil then begin
      FScene := FStructure;
      UpdateScene;
    end;
    FLongestTake := Math.Max(FLongestTake, SliceMs(One));
  end;
  if ErrorText <> '' then begin
    if FSemantic = nil then FCoverage.Caption := 'Structural inventory unavailable. ' + ErrorText;
    FTimer.Enabled := False;
    Exit;
  end;
  if (FInput <> nil) and (FInput.Epoch <> FView.Epoch) then begin
    if not FWorker.Submit(FInput) then Exit;
    FInputReady := False;
  end;
  if FStage >= 2 then begin
    if (Busy = '') and StructureCurrent and not FStructure.Preview then FTimer.Enabled := False;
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
  if FActive and (FScene <> nil) and (FScene.Semantic or (FScene.View.Epoch = FView.Epoch)) then Result := FScene;
end;

function TSpiderPane.StructureCurrent: Boolean;
begin
  Result := (FStructure <> nil) and (FStructure.View.Epoch = FView.Epoch) and (FStructure.View.Layout = FView.Layout);
end;

function TSpiderPane.Structure: TSpiderScene;
begin
  Result := nil;
  if FActive and (FSemantic = nil) and StructureCurrent and not FStructure.Preview then Result := FStructure;
end;

function TSpiderPane.Act(Which: TSpiderAct): Boolean;
begin
  Result := Assigned(FOnAct) and FOnAct(Which);
end;

function TSpiderPane.GetCamera: TSpiderCamera;
begin
  Result.X := FCanvas.FX;
  Result.Y := FCanvas.FY;
  Result.Zoom := FCanvas.FZoom;
end;

procedure TSpiderPane.SetCamera(const Value: TSpiderCamera);
begin
  FCanvas.FX := Value.X;
  FCanvas.FY := Value.Y;
  FCanvas.FZoom := Value.Zoom;
  FCanvas.FIndexed := False;
  FCanvas.Invalidate;
end;

function TSpiderPane.SelectedLink: Integer;
begin
  Result := -1;
  if (Scene <> nil) and (FCanvas.FLink <= High(FScene.Links)) then Result := FCanvas.FLink;
end;

procedure TSpiderPane.SelectionChanged;
begin
  UpdateInspector;
  if Assigned(FOnSelection) then FOnSelection(Self);
end;

function TSpiderPane.LinkKey(Index: Integer): String;
begin
  Result := '';
  if (Index < 0) or (FScene = nil) or (Index > High(FScene.Links)) then Exit;
  with FScene.Links[Index] do Result := FScene.Nodes[Source].Key + #1 + FScene.Nodes[Target].Key + #1 + IntToStr(Ord(wrIncludes in Kinds) + 2 * Ord(wrImports in Kinds));
end;

// Answers come in while the user looks at a link. It stays selected.
procedure TSpiderPane.KeepLink(const Key: String);
var I: Integer;
begin
  FCanvas.FLink := -1;
  if Key = '' then Exit;
  for I := 0 to High(FScene.Links) do
    if LinkKey(I) = Key then begin FCanvas.FLink := I; Exit end;
end;

procedure TSpiderPane.Present(Scene: TSpiderScene; const Selection: String; Whole: Boolean);
var Was, Before: TSpiderScene; Link: String;
begin
  Was := FSemantic;
  if (Was = nil) and (Scene = nil) then Exit;
  Link := '';
  if (Was <> nil) and (Scene <> nil) and not Whole then Link := LinkKey(FCanvas.FLink);
  Before := FScene;
  if Was = nil then begin
    FLeft.Selection := FSelection;
    FLeft.Camera := Camera;
  end;
  FSemantic := Scene;
  if Scene <> nil then begin
    FScene := Scene;
    FSelection := Selection;
  end else begin
    FScene := FStructure;
    FSelection := FLeft.Selection;
    Camera := FLeft.Camera;
  end;
  if (Was = nil) <> (Scene = nil) then begin
    FAnchor.Key := '';
    FGrouping.Enabled := Scene = nil;
    FMuted := True;
    try
      FSearch.TextHint := 'Find files by name or path';
      if Scene <> nil then FSearch.TextHint := 'Find symbols by name';
      if Scene <> nil then FSearch.Text := '' else FSearch.Text := FView.Search;
    finally FMuted := False end;
    FCanvas.AccessibleName := 'Workspace structure';
    if Scene <> nil then FCanvas.AccessibleName := 'Source relationships';
    SideResized(FInspector.Parent);
  end;
  if (Scene <> nil) and (FSearch.Text <> '') and Assigned(FOnFind) then begin
    Scene.View.Search := Trim(FSearch.Text);
    FOnFind(Scene, Scene.View.Search);
  end;
  if Before = Was then Was.Free;
  if FScene = nil then begin
    FCanvas.FIndexed := False;
    InventoryChanged;
    Exit;
  end;
  UpdateScene;
  KeepLink(Link);
  if Link <> '' then UpdateInspector;
  if Whole then FCanvas.Fit(False);
end;

procedure TSpiderPane.Overlay(const Links: array of TSpiderLink; const Details: array of String);
var I: Integer; Link: String;
begin
  if Structure = nil then Exit;
  Link := LinkKey(FCanvas.FLink);
  SetLength(FScene.Links, Min(Length(Links), SpiderLinkLimit));
  for I := 0 to High(FScene.Links) do FScene.Links[I] := Links[I];
  SetLength(FScene.Details, Length(Details));
  for I := 0 to High(Details) do FScene.Details[I] := Details[I];
  KeepLink(Link);
  FCanvas.FHover := -1;
  FCanvas.FIndexed := False;
  ShowSummary;
  UpdateInspector;
  FCanvas.Invalidate;
end;

function TSpiderPane.IsCurrent: Boolean;
begin
  Result := (Scene <> nil) and (FScene.Semantic or (FScene.View.Layout = FView.Layout));
end;

procedure TSpiderPane.Reproject;
begin
  Inc(FView.Layout);
  if FWorker <> nil then FWorker.SetView(FView, FActive);
  FTimer.Enabled := FActive;
  UpdateInspector;
end;

procedure TSpiderPane.ResultData(Sender: TObject; Item: TListItem);
var I: Integer;
begin
  I := Item.Index;
  Item.Caption := '';
  if (Scene = nil) or (I < 0) then Exit;
  if FScene.View.Search <> '' then begin
    if I <= High(FScene.Hits) then
      if FScene.Semantic then Item.Caption := FScene.Hits[I].Title else Item.Caption := FScene.Hits[I].Path;
  end else if I <= High(FScene.Nodes) then Item.Caption := FScene.Nodes[I].Title;
end;

procedure TSpiderPane.ShowRows;
var Started: Int64;
begin
  Started := SliceClock;
  FMuted := True;
  try
    FHits.ItemIndex := -1;
    if FScene.View.Search <> '' then FHits.Items.Count := Length(FScene.Hits)
    else FHits.Items.Count := Length(FScene.Nodes);
    // LCL caches one owner-data item by index, even across equal counts.
    if FHits.Items.Count > 0 then ResultData(FHits, FHits.Items[0]);
    FHits.Invalidate;
  finally
    FMuted := False;
  end;
  FLongestFill := Math.Max(FLongestFill, SliceMs(Started));
end;

procedure TSpiderPane.ShowSummary;
const Legend = 'Solid: validated · dashed: reported, not validated · dotted: not followed or outdated';
var S: String;
begin
  if FScene.Semantic then begin
    if FScene.FileWalk then
      FCoverage.Caption := Format('Shown: files %d · relationships %d', [Length(FScene.Nodes), Length(FScene.Links)]) + LineEnding + Legend
    else FCoverage.Caption := Format('Shown: symbols %d · relationships %d', [Length(FScene.Nodes), Length(FScene.Links)]) +
      LineEnding + Legend + ' · +: not asked about yet';
    FCoverage.Hint := '';
    Exit;
  end;
  S := Format('Snapshot %d · %d roots · %d files · %d paths unverified · %d omitted',
    [FScene.View.Epoch,FScene.RootCount,FScene.Files,FScene.Unverified,FScene.Omitted]);
  if FScene.Preview then S := S + ' · inventory in progress';
  if FScene.NodesHidden > 0 then S := S + Format(' · %d hidden branches', [FScene.NodesHidden]);
  if FView.Search <> '' then S := S + Format(' · %d/%d search results', [Length(FScene.Hits),FScene.Matches]);
  FCoverage.Caption := S + LineEnding + {$IFDEF LAPIS_SPIDER_SEMANTICS}'Structural membership · reported relationships are listed below'
    {$ELSE}'Structural membership · semantic relationships unavailable'{$ENDIF};
  if Length(FScene.Links) > 0 then FCoverage.Caption := S + LineEnding + Legend;
  if (FScene.RootCount = 0) and not FScene.Preview then
    FCoverage.Caption := FCoverage.Caption + LineEnding +
      'Open a project, a Python folder or a file to see its structure here.';
  FCoverage.Hint := Trim(FScene.Gaps);
  FCoverage.ShowHint := True;
end;

procedure TSpiderPane.UpdateScene;
var WasEmpty: Boolean;
begin
  WasEmpty := FCanvas.Paints = 0;
  FCanvas.FHover := -1;
  FCanvas.FIndexed := False;
  FCanvas.FEdge := -1;
  FCanvas.FLink := -1;
  FCanvas.FDragging := False;
  FCanvas.MouseCapture := False;
  ShowRows;
  ShowSummary;
  UpdateInspector;
  KeepAnchor;
  if FScene.Semantic then begin
    FCanvas.Invalidate;
    Exit;
  end;
  if WasEmpty then FCanvas.Fit(False);
  // The first paint does not wait for the annotation service.
  if not FScene.Preview then NameControls;
  if FRevealPending and IsCurrent then begin
    FRevealPending := False;
    FCanvas.Reveal(Selected);
  end;
  if FLocatePending and IsCurrent and not FScene.Preview then LocateInScene;
  FCanvas.Invalidate;
  if Assigned(FOnStructure) and (Structure <> nil) then FOnStructure(Self);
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
  if FSemantic <> nil then Act(saLeave);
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
var Before: String;
begin
  DescribeSelection;
  FInspector.Hint := FInspector.Caption;
  // The window text is the canvas's accessible name, so assistive tools read
  // the selection from the focused canvas. The path and other details are its
  // description, which they read on request.
  Before := FCanvas.Caption;
  FCanvas.Caption := SpokenSelection;
  DescribeCanvas;
  if FCanvas.Caption <> Before then NameChanged(Before);
end;

// A window with its own provider reports its own changes to UI Automation.
procedure TSpiderPane.NameChanged(const Before: String);
var OldValue, NewValue: TVariantArg;
begin
  if not Assigned(RaisePropertyChanged) or (FCanvas.FProvider = nil) then Exit;
  OldValue := Default(TVariantArg);
  NewValue := Default(TVariantArg);
  SetText(OldValue, Before);
  SetText(NewValue, FCanvas.Caption);
  RaisePropertyChanged(FCanvas.Provider, NameId, @OldValue, @NewValue);
  SysFreeString(OldValue.bstrVal);
  SysFreeString(NewValue.bstrVal);
end;

function TSpiderPane.SpokenSelection: String;
var V: TSpiderVisual; I: Integer;
begin
  if not Selection(V) then Exit(FCanvas.AccessibleName + '. Nothing selected');
  I := Selected;
  if SelectedLink >= 0 then
    Exit(StringReplace(FScene.Links[SelectedLink].Title, LineEnding, ', ', [rfReplaceAll]));
  if FCanvas.FEdge > 0 then
    Exit(FScene.Nodes[FScene.Nodes[FCanvas.FEdge].Parent].Title + ' contains ' + V.Title);
  Result := V.Title + ', ' + LowerCase(V.Kind);
  if I < 0 then Result := Result + ', not shown in the graph'
  else if FScene.Nodes[I].Parent >= 0 then
    Result := Result + ' in ' + FScene.Nodes[FScene.Nodes[I].Parent].Title;
  if (V.State = spNone) and not FScene.Semantic then
    if V.Children = 1 then Result := Result + ', 1 member'
    else Result := Result + Format(', %d members', [V.Children]);
  if (I >= 0) and (PinIndex(V.Key) >= 0) then Result := Result + ', pinned';
end;

// The annotation service starts after the first paint, so opening does not
// wait for it. NameControls then adds the first description.
procedure TSpiderPane.DescribeCanvas;
var S: UnicodeString;
begin
  if (FNames = nil) or not FCanvas.HandleAllocated then Exit;
  if (FDescribed = FCanvas.Handle) and (FDescription = FInspector.Caption) then Exit;
  FDescription := FInspector.Caption;
  S := UTF8Decode(StringReplace(FDescription, LineEnding, '. ', [rfReplaceAll]));
  if Succeeded(FNames.SetHwndPropStr(FCanvas.Handle, ObjectClient, 0, AccessibleDescriptionProperty,
    PWideChar(S))) then FDescribed := FCanvas.Handle;
end;

// Narrator reads a changed name after an arrow key, but after Space it only
// echoes the key. A UI Automation notification is read in either case.
procedure TSpiderPane.Announce;
const
  ActionCompleted = 2;
  ImportantMostRecent = 1;
var Text, Activity: WideString;
begin
  // Without a provider nothing has asked, so nothing listens.
  if not Assigned(RaiseNotification) or (FCanvas.FProvider = nil) or not FCanvas.Focused then Exit;
  Text := UTF8Decode(FCanvas.Caption);
  Activity := 'SpiderwebMembership';
  RaiseNotification(FCanvas.Provider, ActionCompleted, ImportantMostRecent, PWideChar(Text), PWideChar(Activity));
end;

procedure TSpiderPane.DescribeSelection;
var V: TSpiderVisual;
begin
  FOpen.Enabled := False;
  FExplore.Enabled := False;
  FExplore.Caption := 'Explore group';
  FOpen.Caption := 'Open file';
  if FSemantic <> nil then begin
    FExplore.Caption := 'Expand / collapse';
    FOpen.Caption := 'Go to source';
  end;
  if not Selection(V) then begin
    FInspector.Caption := 'Select a file or group to inspect its membership.';
    if FSemantic <> nil then FInspector.Caption := 'Select a symbol or a link to inspect it.';
    Exit;
  end;
  if SelectedLink >= 0 then begin
    FOpen.Enabled := True;
    FOpen.Caption := 'Go to source';
    FInspector.Caption := FScene.Links[SelectedLink].Title;
    Exit;
  end;
  FInspector.Caption := V.Kind + ' · ' + V.Title;
  if FCanvas.FEdge > 0 then
    FInspector.Caption := FScene.Nodes[FScene.Nodes[FCanvas.FEdge].Parent].Title +
      ' contains ' + V.Title + LineEnding + V.Kind;
  if FScene.Semantic then begin
    FOpen.Enabled := True;
    FExplore.Enabled := True;
    if (Selected >= 0) and (Selected <= High(FScene.Details)) then
      FInspector.Caption := FInspector.Caption + LineEnding + FScene.Details[Selected]
    else FInspector.Caption := FInspector.Caption + LineEnding + V.Path + LineEnding + 'Not shown in the graph.';
  end else if V.State = spNone then begin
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
    if (Selected >= 0) and (Selected <= High(FScene.Details)) and (FScene.Details[Selected] <> '') then
      FInspector.Caption := FInspector.Caption + LineEnding + FScene.Details[Selected];
  end;
  if (Selected >= 0) and (PinIndex(V.Key) >= 0) then begin
    FInspector.Caption := FInspector.Caption + LineEnding + 'Pinned';
    if PinsOverlap(Selected) then
      FInspector.Caption := FInspector.Caption + ' · overlaps another pinned item';
  end;
end;

procedure TSpiderPane.SelectIndex(Index: Integer; Scroll: Boolean);
begin
  FCanvas.FEdge := -1;
  FCanvas.FLink := -1;
  if (Scene <> nil) and (Index >= 0) and (Index <= High(FScene.Nodes)) then
    FSelection := FScene.Nodes[Index].Key
  else begin
    FSelection := '';
    if FHits.ItemIndex >= 0 then FHits.ClearSelection;
  end;
  if FScene <> nil then KeepAnchor;
  SelectionChanged;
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
  Result := -1;
  if (Key = '') or (FScene = nil) then Exit;
  for I := Low(FPins) to High(FPins) do
    if (FPins[I].Key = Key) and (FPins[I].Grouping = FScene.View.Grouping) and
       (FPins[I].Scope = FScene.View.Scope) then Exit(I);
end;

function TSpiderPane.PinAt(const Key: String; X, Y: Double): Boolean;
var I: Integer;
begin
  I := PinIndex(Key);
  if I < 0 then begin
    I := Low(FPins);
    while (I <= High(FPins)) and (FPins[I].Key <> '') do Inc(I);
  end;
  Result := (Key <> '') and (FScene <> nil) and (I <= High(FPins));
  if not Result then begin
    FCoverage.Caption := FCoverage.Caption + LineEnding + 'Every pin is in use. Unpin an item or reset the layout.';
    Exit;
  end;
  FPins[I].Key := Key;
  FPins[I].Grouping := FScene.View.Grouping;
  FPins[I].Scope := FScene.View.Scope;
  FPins[I].X := X;
  FPins[I].Y := Y;
end;

// Overlapping pins are reported, never moved apart.
function TSpiderPane.PinsOverlap(Index: Integer): Boolean;
var I: Integer; R: TRect;
begin
  for I := 0 to High(FScene.Nodes) do
    if (I <> Index) and (PinIndex(FScene.Nodes[I].Key) >= 0) and
       IntersectRect(R, FCanvas.Box(I), FCanvas.Box(Index)) then Exit(True);
  Result := False;
end;

procedure TSpiderPane.KeepAnchor;
var I: Integer;
begin
  if FScene.Preview then Exit;
  I := Selected;
  if (I >= 0) and (FAnchor.Key = FSelection) and (FAnchor.Scope = FScene.View.Scope) and
     (FAnchor.Grouping = FScene.View.Grouping) and (PinIndex(FSelection) < 0) then
    FCanvas.FY := FCanvas.FY - (FScene.Nodes[I].Bounds.Top - FAnchor.Top) * FCanvas.Pixels;
  FAnchor.Key := '';
  if I < 0 then Exit;
  FAnchor.Key := FSelection;
  FAnchor.Scope := FScene.View.Scope;
  FAnchor.Grouping := FScene.View.Grouping;
  FAnchor.Top := FScene.Nodes[I].Bounds.Top;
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
  if FSemantic <> nil then begin
    if Delta < 0 then Act(saBack) else Act(saForward);
    Exit;
  end;
  // Behind the last view of the structure are those of the relationships.
  if (Delta > 0) and (FHistoryPos+1 >= FHistoryCount) and Act(saForward) then Exit;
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
    Explore: if FSemantic <> nil then Act(saExpand)
    else if Selection(V) then begin
      if V.State = spNone then begin
        RecordView;
        FView.Scope := V.Key;
        Reproject;
      end else if Selected < 0 then ShowInGroup(V);
    end;
    Workspace: if FSemantic <> nil then Act(saLeave)
    else if FView.Scope <> '' then begin
      RecordView;
      FView.Scope := '';
      Reproject;
    end;
    OpenFile: Navigate;
    RefreshInventory: InventoryChanged;
    Back: History(-1);
    Forward: History(1);
    ResetLayout: begin
      for I := Low(FPins) to High(FPins) do FPins[I].Key := '';
      UpdateInspector;
      // The zoom stays. Fit all changes it on request.
      FCanvas.FIndexed := False;
      if not FCanvas.AnyVisible then FCanvas.Fit(False);
      FCanvas.Invalidate;
    end;
    Pin: if (Scene <> nil) and (Selected >= 0) then begin
      I := PinIndex(FSelection);
      if I >= 0 then FPins[I].Key := ''
      else with FScene.Nodes[Selected].Bounds do PinAt(FSelection, Left, Top);
      FCanvas.FIndexed := False;
      UpdateInspector;
      FCanvas.Invalidate;
    end;
  end;
end;

procedure TSpiderPane.SearchChanged(Sender: TObject);
begin
  if FMuted then Exit;
  if FSemantic <> nil then begin
    FSemantic.View.Search := Trim(FSearch.Text);
    FSemantic.Hits := nil;
    if (FSemantic.View.Search <> '') and Assigned(FOnFind) then FOnFind(FSemantic, FSemantic.View.Search);
    ShowRows;
    Exit;
  end;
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

procedure TSpiderPane.SearchSelected(Sender: TObject; Item: TListItem; SelectedNow: Boolean);
var I: Integer;
begin
  if FMuted or not IsCurrent then Exit;
  if not SelectedNow or (Item = nil) then Exit;
  FCanvas.FEdge := -1;
  FCanvas.FLink := -1;
  I := Item.Index;
  if FScene.View.Search = '' then SelectIndex(I)
  else if (I >= 0) and (I <= High(FScene.Hits)) then begin
    FSelection := FScene.Hits[I].Key;
    SelectionChanged;
    FCanvas.Reveal(Selected);
    FCanvas.Invalidate;
  end;
end;

procedure TSpiderPane.SearchOpened(Sender: TObject);
begin
  SearchSelected(Sender, FHits.Selected, True);
  Navigate;
end;

procedure TSpiderPane.SearchKey(Sender: TObject; var Key: Word; Shift: TShiftState);
begin
  if (Key = VK_DOWN) and (Sender = FSearch) and (FHits.Items.Count > 0) then begin
    FHits.ItemIndex := 0;
    FHits.Items[0].Focused := True;
    SearchSelected(FHits, FHits.Items[0], True);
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
  if (FSemantic <> nil) or (SelectedLink >= 0) then Act(saOpen)
  else if Selection(V) and (V.State in [spUnverified,spUntitled]) then FOnNavigate(V);
end;

procedure TSpiderPane.FocusCanvas;
begin
  if FCanvas.CanFocus then FCanvas.SetFocus;
end;

procedure TSpiderPane.FocusSearch;
begin
  if not FSearch.Visible then ShowPart(2);
  if FSearch.CanFocus then FSearch.SetFocus;
end;

var Lib: HMODULE;

initialization
  Lib := LoadLibrary('uiautomationcore.dll');
  if Lib <> 0 then begin
    @HostProvider := GetProcAddress(Lib, 'UiaHostProviderFromHwnd');
    @ReturnProvider := GetProcAddress(Lib, 'UiaReturnRawElementProvider');
    @RaisePropertyChanged := GetProcAddress(Lib, 'UiaRaiseAutomationPropertyChangedEvent');
    @RaiseNotification := GetProcAddress(Lib, 'UiaRaiseNotificationEvent');
  end;
  Lib := LoadLibrary('comctl32.dll');
  if Lib <> 0 then begin
    @SetSubclass := GetProcAddress(Lib, 'SetWindowSubclass');
    @RemoveSubclass := GetProcAddress(Lib, 'RemoveWindowSubclass');
    @DefSubclass := GetProcAddress(Lib, 'DefSubclassProc');
  end;
end.
