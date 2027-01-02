// SPDX-License-Identifier: GPL-2.0-or-later
// The part of Spiderweb with which the user explores relationships: the surroundings of a
// symbol, a route between two of them, what depends on one, and the relationships between
// files on top of the structure. It exists only in builds whose production gate is open,
// see SpiderDiscovery.
//
// It asks nothing by itself. Each question is about a symbol that the user has chosen, or
// belongs to a small batch that the user has asked for. SpiderExplore makes the views in a
// thread of its own from a copy, and an unchanged view is not shown again.
unit LclSpiderExplore;

{$mode delphi}{$H+}{$codepage utf8}

interface

uses Classes, SysUtils, Controls, ExtCtrls, StdCtrls, EditorPositions, SpiderGraph, SpiderStructure, SpiderDiscovery,
  SpiderExplore, LclSpiderweb, LclSpiderReports;

const
  AskAtOnce = 6;     // symbols for one press of Ask further
  AskWaiting = 8;    // that the user has chosen one after the other
  ExploreHistory = 50;
  MostExpanded = 24;

type
  TSpiderSay = procedure(const Text: String) of object;

  TViewMaker = class(TThread)
  private
    FSketch: TSpiderSketch;
    FQuery: TExploreQuery;
    FStop, FReady: LongInt;
    function Cancelled: Boolean;
  protected
    procedure Execute; override;
  public
    View: TExploreView;
    Problem: String;
    constructor Create(const Sketch: TSpiderSketch; const Query: TExploreQuery);
    destructor Destroy; override;
    procedure Cancel;
    function Ready: Boolean;
  end;

  TSpiderExplorer = class(TPanel)
  private type
    TEntry = record
      Query: TExploreQuery;
      Selection: String;
      Camera: TSpiderCamera;
    end;
  private
    FDiscovery: TSpiderDiscovery;
    FPane: TSpiderPane;
    FReports: TSpiderReports;
    FReady: TReadyCheck;
    FTimer: TTimer;
    FTools: TFlowPanel;
    FMode, FIn, FOut, FDepth, FDirection, FFiles, FFamily: TComboBox;
    FUnverified: TCheckBox;
    FFrom, FTo, FHere, FImpact, FFurther, FMore: TButton;
    FInLabel, FOutLabel, FDepthLabel: TStaticText;
    FSummary: TStaticText; // a window of its own, so that a screen reader finds it
    FQuery: TExploreQuery;
    FSerial: Integer; // of FQuery
    FMaker: TViewMaker;
    FMakerSerial: Integer;
    FView: TExploreView; // the shown one, of the pane, or nil
    FMap: TExploreView;  // the relationships of the files
    FMapPrint: QWord;    // of the overlay on the structure that is shown
    FMade: String;       // what the last view was made from
    FNext: QWord;        // not before this time
    FPrint: QWord;
    FFresh: Boolean;     // the next view is a new one, and not the same with more in it
    FCamera: TSpiderCamera; // for it, if FReturn
    FReturn: Boolean;
    FWanted: String;     // to be selected in it
    FQueue: TArray<TSpiderFocus>;
    FQueueEpoch: Int64;
    FFollow: Boolean;    // the analysis has just begun and its subject is not known yet
    FHalf: (hNone, hStart, hFinish); // the end of a route that waits for the other one
    FHalfAt: TSpiderFocus;
    FRefused: TStringList; // symbols of FRefusedEpoch about which nothing can be asked
    FRefusedEpoch: Int64;
    FHistory: array of TEntry;
    FAt: Integer;
    FHeld: Boolean;      // the old view waits for the new text
    FOutlines: TArray<TSketchOutline>; // for the search
    FMuted: Boolean;
    FMoved: String;      // the selected symbol, at its place in the new text
    FMovedFrom: String; // what was selected then
    FFitted: TSpiderCamera; // as the last fit has left it
    FOnReveal, FOnControls: TNotifyEvent;
    FOnNavigate: TReportNavigate;
    procedure Timer(Sender: TObject);
    procedure Pressed(Sender: TObject);
    procedure Chosen(Sender: TObject);
    procedure SelectionChanged(Sender: TObject);
    procedure StructureShown(Sender: TObject);
    function Act(Which: TSpiderAct): Boolean;
    procedure Find(Scene: TSpiderScene; const Text: String);
    procedure Say(const Text: String);
    function Pointed(out Focus: TSpiderFocus; out Encoding: Integer): Boolean;
    function LinkFilter(out Filter: TReportFilter): Boolean;
    procedure Changed(Fresh: Boolean);
    procedure Enter(const Query: TExploreQuery);
    procedure KeepPlace;
    procedure Go(Index: Integer);
    procedure Leave;
    procedure Expand;
    procedure OpenPointed;
    procedure SetEnd(Finish: Boolean);
    procedure Ask(const Focus: TSpiderFocus; First: Boolean = False);
    procedure AskFurther;
    procedure NextQuestion;
    function Known(const Focus: TSpiderFocus): Boolean;
    function Refused(const Focus: TSpiderFocus): Boolean;
    function Renew: Boolean;
    procedure Build;
    procedure Take;
    procedure Overlay;
    procedure UpdateControls;
    procedure Tell(const Text: String);
  public
    // Stays hidden until Ready, like the reports.
    constructor Create(AOwner: TComponent; Container: TWinControl; Discovery: TSpiderDiscovery; Pane: TSpiderPane;
      Reports: TSpiderReports; Ready: TReadyCheck); reintroduce;
    destructor Destroy; override;
    // The user has started an analysis from the source. The view goes to its subject.
    procedure Follow;
    property OnReveal: TNotifyEvent read FOnReveal write FOnReveal;
    // Other controls are visible, and their native windows are new.
    property OnControls: TNotifyEvent read FOnControls write FOnControls;
    property OnNavigate: TReportNavigate read FOnNavigate write FOnNavigate;
    property View: TExploreView read FView;
    property Summary: TStaticText read FSummary;
  end;

implementation

uses Windows, StrUtils, Math, Generics.Collections;

const
  PollMs = 60;
  AgainMs = 300; // between two views while answers come in

{ TViewMaker }

constructor TViewMaker.Create(const Sketch: TSpiderSketch; const Query: TExploreQuery);
begin
  FSketch := Sketch;
  FQuery := Query;
  inherited Create(False);
end;

destructor TViewMaker.Destroy;
begin
  Cancel;
  inherited Destroy; // waits for it
  View.Free;
end;

procedure TViewMaker.Cancel;
begin
  InterlockedExchange(FStop, 1);
end;

function TViewMaker.Cancelled: Boolean;
begin
  Result := InterlockedCompareExchange(FStop, 0, 0) <> 0;
end;

function TViewMaker.Ready: Boolean;
begin
  Result := InterlockedCompareExchange(FReady, 0, 0) <> 0;
end;

procedure TViewMaker.Execute;
begin
  try
    View := BuildView(FSketch, FQuery, Cancelled);
  except
    on E: Exception do Problem := E.Message;
  end;
  InterlockedExchange(FReady, 1);
end;

{ TSpiderExplorer }

constructor TSpiderExplorer.Create(AOwner: TComponent; Container: TWinControl; Discovery: TSpiderDiscovery; Pane: TSpiderPane;
  Reports: TSpiderReports; Ready: TReadyCheck);

  // A window of its own in front of a box is its name for a screen reader.
  function Text(const Title: String): TStaticText;
  begin
    Result := TStaticText.Create(Self);
    Result.Parent := FTools;
    Result.AutoSize := True;
    Result.Caption := Title;
    Result.BorderSpacing.Left := Scale96ToForm(6);
    Result.BorderSpacing.Top := Scale96ToForm(5);
  end;

  function Box(const AName: String; const Items: array of String; Index, Size: Integer; const About: String): TComboBox;
  var S: String;
  begin
    Result := TComboBox.Create(Self);
    Result.Name := AName;
    Result.Parent := FTools;
    Result.Style := csDropDownList;
    Result.Width := Scale96ToForm(Size);
    for S in Items do Result.Items.Add(S);
    Result.ItemIndex := Index;
    Result.OnChange := Chosen;
    Result.Hint := About;
    Result.ShowHint := True;
  end;

  function Button(const AName, Title, About: String): TButton;
  begin
    Result := TButton.Create(Self);
    Result.Name := AName;
    Result.Parent := FTools;
    Result.AutoSize := True;
    Result.Caption := Title;
    Result.OnClick := Pressed;
    Result.Hint := About;
    Result.ShowHint := True;
  end;

begin
  inherited Create(AOwner);
  FDiscovery := Discovery;
  FPane := Pane;
  FReports := Reports;
  FReady := Ready;
  FAt := -1;
  FQuery := ExploreQuery(emMap);
  FRefused := TStringList.Create;
  FRefused.CaseSensitive := True;
  Name := 'SpiderwebExplorer';
  Caption := '';
  Visible := False;
  Parent := Container;
  Align := alTop;
  AutoSize := True;
  BevelOuter := bvNone;
  FTools := TFlowPanel.Create(Self);
  FTools.Parent := Self;
  FTools.Align := alTop;
  FTools.BevelOuter := bvNone;
  FTools.AutoSize := True;
  Text('Show');
  FMode := Box('SpiderwebMode', ['Workspace map', 'Explore a symbol', 'Trace a route', 'Analyze impact'], 0, 130,
    'What the graph shows');
  FInLabel := Text('Users, steps');
  FIn := Box('SpiderwebInDepth', ['0', '1', '2', '3', '4', '5', '6'], 1, 44, 'How far to go to those that use the symbol');
  FOutLabel := Text('Used, steps');
  FOut := Box('SpiderwebOutDepth', ['0', '1', '2', '3', '4', '5', '6'], 1, 44, 'How far to go to what the symbol uses');
  FDepthLabel := Text('Impact, steps');
  FDepth := Box('SpiderwebImpactDepth', ['1', '2', '3', '4', '5', '6'], 1, 44, 'How far to go to those that depend on the symbol');
  FDirection := Box('SpiderwebDirection', ['Forward', 'Reverse', 'Any connection'], 0, 130,
    'Follow dependencies forward or backward, or connect in either direction.');
  FFiles := Box('SpiderwebFileView', ['File symbols', 'Dependencies'], 0, 128,
    'Show the symbols inside a file or its incoming and outgoing includes or imports');
  FFamily := Box('SpiderwebFamily', ['Uses', 'Inheritance'], 0, 110,
    'Follow what uses what, or which C++ class derives from which. The two are never mixed.');
  FUnverified := TCheckBox.Create(Self);
  FUnverified.Name := 'SpiderwebUnverified';
  FUnverified.Parent := FTools;
  FUnverified.Caption := 'Follow unverified reports';
  FUnverified.Checked := True;
  FUnverified.OnChange := Chosen;
  FUnverified.Hint := 'A language server has reported them, and nothing has validated them.';
  FUnverified.ShowHint := True;
  FUnverified.BorderSpacing.Top := Scale96ToForm(4);
  FHere := Button('SpiderwebExploreHere', 'Explore from here', 'Puts the selected symbol in the middle and asks about it');
  FImpact := Button('SpiderwebImpactHere', 'Impact of this', 'What may depend on the selected symbol');
  FFrom := Button('SpiderwebTraceFrom', 'Trace from here', 'A route begins at the selected symbol');
  FTo := Button('SpiderwebTraceTo', 'Trace to here', 'A route ends at the selected symbol');
  FFurther := Button('SpiderwebFurther', 'Ask further',
    Format('Asks about up to %d symbols of this view that were never asked about', [AskAtOnce]));
  FMore := Button('SpiderwebMore', 'Show more', 'Shows more of what is known');
  FSummary := TStaticText.Create(Self);
  FSummary.Name := 'SpiderwebSummary';
  FSummary.Parent := Self;
  FSummary.Top := FTools.Top + FTools.Height;
  FSummary.Align := alTop;
  FSummary.AutoSize := False;
  FSummary.Height := Scale96ToForm(36);
  FSummary.ShowAccelChar := False; // a name can contain &
  FSummary.BorderSpacing.Around := Scale96ToForm(3);
  FSummary.Caption := 'The relationships of the open files are being read.';
  FSummary.ShowHint := True;
  FPane.OnAct := Act;
  FPane.OnFind := Find;
  FPane.OnSelection := SelectionChanged;
  FPane.OnStructure := StructureShown;
  UpdateControls;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := PollMs;
  FTimer.OnTimer := Timer;
end;

destructor TSpiderExplorer.Destroy;
begin
  if FTimer <> nil then FTimer.Enabled := False;
  if FPane <> nil then begin
    FPane.OnAct := nil;
    FPane.OnFind := nil;
    FPane.OnSelection := nil;
    FPane.OnStructure := nil;
  end;
  FMaker.Free;
  FMap.Free;
  FRefused.Free;
  inherited Destroy;
end;

procedure TSpiderExplorer.Tell(const Text: String);
begin
  if FSummary.Caption = Text then Exit;
  FSummary.Caption := Text;
  FSummary.Hint := Text; // a small window may not show all of it
end;

procedure TSpiderExplorer.Say(const Text: String);
begin
  FReports.Say(Text);
end;

{ What the user points at }

// Of a view: the selected symbol, or one that the search has found. Of the structure: a
// file.
function TSpiderExplorer.Pointed(out Focus: TSpiderFocus; out Encoding: Integer): Boolean;
var I, K: Integer; Key: String;
begin
  Focus := Default(TSpiderFocus);
  Encoding := Ord(lpeUtf16);
  Result := False;
  Key := FPane.SelectionKey;
  if (Key = '') or (FPane.Scene = nil) then Exit;
  if FView = nil then begin
    for I := 0 to High(FPane.Scene.Nodes) do
      if (FPane.Scene.Nodes[I].Key = Key) and (FPane.Scene.Nodes[I].State = spUnverified) then begin
        Focus := FDiscovery.FocusOn(FPane.Scene.Nodes[I].Path, FPane.Scene.Nodes[I].Title, '', nkFile, 0, 0);
        Exit(True);
      end;
    Exit;
  end;
  for I := 0 to High(FView.Nodes) do
    if FView.Nodes[I].Key = Key then begin
      Focus := FView.Focuses[I];
      Encoding := FView.Encodings[I];
      Exit(True);
    end;
  for I := 0 to High(FOutlines) do
    if StartsText(FileKey(FOutlines[I].Path), Key) then
      for K := 0 to High(FOutlines[I].Symbols) do
        with FOutlines[I].Symbols[K] do
          if PlaceKey(FOutlines[I].Path, NameLine, NameColumn, Plain) = Key then begin
            Focus := FDiscovery.FocusOn(FOutlines[I].Path, Qualified, Plain, Kind, NameLine, NameColumn);
            Encoding := Ord(FOutlines[I].Encoding);
            Exit(True);
          end;
end;

function TSpiderExplorer.LinkFilter(out Filter: TReportFilter): Boolean;
var L: Integer; S: TSpiderScene;
begin
  Filter := Default(TReportFilter);
  L := FPane.SelectedLink;
  Result := L >= 0;
  if not Result then Exit;
  S := FPane.Scene;
  Filter.Kinds := S.Links[L].Kinds;
  if FView <> nil then begin
    Filter.Source := S.Nodes[S.Links[L].Source].Key;
    Filter.Target := S.Nodes[S.Links[L].Target].Key;
  end else begin
    Filter.Source := FileKey(S.Nodes[S.Links[L].Source].Path);
    Filter.Target := FileKey(S.Nodes[S.Links[L].Target].Path);
  end;
end;

// The list below shows what the selection is about. Without one, or on the symbol that was
// analyzed last, it shows the analysis.
procedure TSpiderExplorer.SelectionChanged(Sender: TObject);
var Filter: TReportFilter; Focus, Subject: TSpiderFocus; Encoding: Integer;
begin
  if not LinkFilter(Filter) then
    if Pointed(Focus, Encoding) and not (FDiscovery.SubjectFocus(Subject) and (Subject.Key = Focus.Key)) then begin
      if (FView <> nil) and (FView.FileWalk or FQuery.Inheritance) then Filter.Kinds := FQuery.Kinds;
      Filter.Source := Focus.Key;
      Filter.Either := True;
    end;
  FReports.Filter := Filter;
  UpdateControls;
end;

procedure TSpiderExplorer.OpenPointed;
var Filter: TReportFilter; R: TArray<TSpiderReport>; Focus: TSpiderFocus; Encoding, Left: Integer;
begin
  if not Assigned(FOnNavigate) then Exit;
  if LinkFilter(Filter) then begin
    R := FDiscovery.Reports(Filter, 1, Left);
    if (R <> nil) and not R[0].Outdated and FDiscovery.Current(FDiscovery.Epoch) then FOnNavigate(R[0].Path, R[0].Line, R[0].Column, R[0].Encoding)
    else Say('The place of this relationship is not known any more.');
  end else if Pointed(Focus, Encoding) then
    FOnNavigate(Focus.Path, Focus.Line + 1, Focus.Column + 1, TLspEncoding(Encoding));
end;

// Symbols of the open files by name, so that the user can begin anywhere.
procedure TSpiderExplorer.Find(Scene: TSpiderScene; const Text: String);
var I, K, Turn, Count: Integer; V: TSpiderVisual;
begin
  SetLength(Scene.Hits, SpiderHitLimit);
  Count := 0;
  // Those that begin with the text come first.
  for Turn := 0 to 1 do
    for I := 0 to High(FOutlines) do
      for K := 0 to High(FOutlines[I].Symbols) do
        with FOutlines[I].Symbols[K] do begin
          if (Count = SpiderHitLimit) or not (Kind in [nkCallable, nkType, nkMember, nkVariable]) then Continue;
          if StartsText(Text, Plain) <> (Turn = 0) then Continue;
          if (Turn = 1) and not ContainsText(Qualified, Text) then Continue;
          V := Default(TSpiderVisual);
          V.Key := PlaceKey(FOutlines[I].Path, NameLine, NameColumn, Plain);
          V.Title := Format('%s · %s:%d', [Qualified, ExtractFileName(FOutlines[I].Path), NameLine + 1]);
          V.Path := FOutlines[I].Path;
          V.Kind := 'Symbol';
          V.Parent := -1;
          V.State := spUnverified;
          Scene.Hits[Count] := V;
          Inc(Count);
        end;
  SetLength(Scene.Hits, Count);
  Scene.Matches := Count;
end;

{ The query and its history }

procedure TSpiderExplorer.Changed(Fresh: Boolean);
begin
  Inc(FSerial);
  FNext := 0;
  FFresh := FFresh or Fresh;
  if FMaker <> nil then FMaker.Cancel;
  if (FAt >= 0) and (FQuery.Mode <> emMap) then FHistory[FAt].Query := FQuery;
  UpdateControls;
end;

procedure TSpiderExplorer.KeepPlace;
begin
  if (FAt < 0) or (FView = nil) then Exit;
  FHistory[FAt].Selection := FPane.SelectionKey;
  FHistory[FAt].Camera := FPane.Camera;
end;

// A new view. What the user has left before with Back is forgotten.
procedure TSpiderExplorer.Enter(const Query: TExploreQuery);
begin
  KeepPlace;
  SetLength(FHistory, FAt + 1);
  if Length(FHistory) = ExploreHistory then Delete(FHistory, 0, 1);
  FAt := Length(FHistory);
  SetLength(FHistory, FAt + 1);
  FQuery := Query;
  FHistory[FAt] := Default(TEntry);
  FHistory[FAt].Query := Query;
  FReturn := False;
  FWanted := '';
  Changed(True);
end;

procedure TSpiderExplorer.Go(Index: Integer);
begin
  FAt := Index;
  FQuery := FHistory[Index].Query;
  FReturn := FHistory[Index].Camera.Zoom > 0;
  FCamera := FHistory[Index].Camera;
  FWanted := FHistory[Index].Selection;
  Changed(True);
end;

procedure TSpiderExplorer.Leave;
begin
  KeepPlace;
  FQuery := ExploreQuery(emMap);
  FView := nil;
  FMapPrint := 0;
  FHeld := False;
  FPane.Present(nil, '', False);
  SelectionChanged(nil);
  Changed(True);
end;

function TSpiderExplorer.Act(Which: TSpiderAct): Boolean;
begin
  Result := True;
  case Which of
    saOpen: OpenPointed;
    saExpand: Expand;
    saLeave: Leave;
    saBack:
      if FQuery.Mode = emMap then Result := False
      else if FAt <= 0 then Leave
      else begin KeepPlace; Go(FAt - 1) end;
    saForward:
      if FQuery.Mode = emMap then begin
        Result := FAt >= 0;
        if Result then Go(FAt);
      end else begin
        Result := FAt < High(FHistory);
        if Result then begin KeepPlace; Go(FAt + 1) end;
      end;
  end;
end;

procedure TSpiderExplorer.Expand;
var Focus: TSpiderFocus; Encoding, I: Integer;
begin
  if (FView = nil) or not Pointed(Focus, Encoding) then Exit;
  if FQuery.Mode <> emExplore then begin
    // Those views show what follows from the question. There is only more to ask.
    Ask(Focus);
    Exit;
  end;
  if Focus.Key = FQuery.Center.Key then begin Ask(Focus); Exit end;
  for I := 0 to High(FQuery.Expanded) do
    if FQuery.Expanded[I].Key = Focus.Key then begin
      Delete(FQuery.Expanded, I, 1);
      Changed(False);
      Exit;
    end;
  if Length(FQuery.Expanded) >= MostExpanded then begin
    Say(Format('%d symbols are expanded. Collapse one, or press Explore from here.', [MostExpanded]));
    Exit;
  end;
  FQuery.Expanded := FQuery.Expanded + [Focus];
  Changed(False);
  Ask(Focus);
end;

// From another view the first end only waits for the second one, so that the user can go
// on in the view where the second one is.
procedure TSpiderExplorer.SetEnd(Finish: Boolean);
var Focus: TSpiderFocus; Encoding: Integer; Q: TExploreQuery;
begin
  if not Pointed(Focus, Encoding) then Exit;
  Q := ExploreQuery(emTrace);
  Q.Inheritance := FQuery.Inheritance;
  if FQuery.Mode = emTrace then Q := FQuery
  else begin
    if FHalf = hStart then Q.Start := FHalfAt;
    if FHalf = hFinish then Q.Finish := FHalfAt;
  end;
  if Finish then Q.Finish := Focus else Q.Start := Focus;
  if (Q.Start.Path = '') or (Q.Finish.Path = '') then begin
    if Finish then FHalf := hFinish else FHalf := hStart;
    FHalfAt := Focus;
    if FQuery.Mode <> emTrace then begin
      if Finish then Say('A route ends at ' + Focus.Name + '. Select where it begins and press Trace from here.')
      else Say('A route begins at ' + Focus.Name + '. Select where it ends and press Trace to here.');
      Exit;
    end;
  end else begin
    FHalf := hNone;
    FReports.Say(FDiscovery.Status);
  end;
  Enter(Q);
  if (Q.Start.Path = '') or (Q.Finish.Path = '') then Exit;
  FQueue := nil;
  Ask(Q.Start);
  Ask(Q.Finish);
end;

{ Questions }

function TSpiderExplorer.Known(const Focus: TSpiderFocus): Boolean;
begin
  Result := FDiscovery.WasAsked(Focus);
end;

function TSpiderExplorer.Refused(const Focus: TSpiderFocus): Boolean;
begin
  Result := (FRefusedEpoch = FDiscovery.Epoch) and (FRefused.IndexOf(Focus.Key) >= 0);
end;

procedure TSpiderExplorer.Ask(const Focus: TSpiderFocus; First: Boolean);
var F: TSpiderFocus;
begin
  if Focus.IsFile or Known(Focus) then Exit;
  if (FDiscovery.State = asRunning) and FDiscovery.SubjectFocus(F) and (F.Key = Focus.Key) then Exit;
  if (FQueueEpoch <> FDiscovery.Epoch) or First then FQueue := nil;
  FQueueEpoch := FDiscovery.Epoch;
  for F in FQueue do if F.Key = Focus.Key then Exit;
  if Length(FQueue) >= AskWaiting then begin
    Say('Many symbols are waiting for their questions. Try again in a moment.');
    Exit;
  end;
  FQueue := FQueue + [Focus];
  // What the user has chosen now is more important than what is running.
  if First and (FDiscovery.State = asRunning) then FDiscovery.Cancel;
  if First or (FDiscovery.State = asCancelled) then NextQuestion;
end;

procedure TSpiderExplorer.AskFurther;
var F: TSpiderFocus; Count: Integer;
begin
  if FView = nil then Exit;
  Count := 0;
  for F in FView.Frontier do begin
    if Refused(F) or Known(F) then Continue;
    Ask(F);
    Inc(Count);
    if Count = AskAtOnce then Break;
  end;
  if Count = 0 then Say('Every symbol of this view that can be asked about was asked about.');
end;

procedure TSpiderExplorer.NextQuestion;
var Focus: TSpiderFocus; Why: String;
begin
  while FQueue <> nil do begin
    // After an edit nobody knows whether the user still wants it.
    if FQueueEpoch <> FDiscovery.Epoch then begin FQueue := nil; Exit end;
    Focus := FQueue[0];
    Delete(FQueue, 0, 1);
    if Known(Focus) then Continue;
    Why := FDiscovery.AnalyzeAt(Focus);
    if Why = '' then Exit;
    if FRefusedEpoch <> FDiscovery.Epoch then FRefused.Clear;
    FRefusedEpoch := FDiscovery.Epoch;
    FRefused.Add(Focus.Key);
    Say(Why);
  end;
end;

procedure TSpiderExplorer.Follow;
begin
  FQueue := nil;
  FFollow := True;
  FNext := 0;
end;

{ Views }

// After an edit: finds the symbols again. False while the new text is not known yet.
function TSpiderExplorer.Renew: Boolean;
var I: Integer; Lost, Unread: String; Waits: Boolean; Selected: TSpiderFocus; Encoding: Integer;

  // Only what the view needs makes it wait.
  procedure Look(var Focus: TSpiderFocus; Needed: Boolean);
  var Name: String;
  begin
    Name := Focus.Name;
    case FDiscovery.FindFocus(Focus) of
      fsWaiting: Waits := Waits or Needed;
      fsUnread: if Needed then begin
        Focus := Default(TSpiderFocus);
        if Unread = '' then Unread := Name;
      end;
      fsLost: begin
        Focus := Default(TSpiderFocus);
        if Lost = '' then Lost := Name;
      end;
    end;
  end;

begin
  Lost := '';
  Unread := '';
  Waits := False;
  if (FView <> nil) and Pointed(Selected, Encoding) and (Selected.Epoch <> FDiscovery.Epoch) then
    if FDiscovery.FindFocus(Selected) = fsCurrent then begin
      FMoved := Selected.Key;
      FMovedFrom := FPane.SelectionKey;
    end;
  if FQuery.Mode in [emExplore, emImpact] then Look(FQuery.Center, True);
  Look(FQuery.Start, FQuery.Mode = emTrace);
  Look(FQuery.Finish, FQuery.Mode = emTrace);
  if FHalf <> hNone then begin
    Look(FHalfAt, False);
    if FHalfAt.Path = '' then FHalf := hNone;
  end;
  for I := High(FQuery.Expanded) downto 0 do begin
    Look(FQuery.Expanded[I], FQuery.Mode = emExplore);
    if FQuery.Expanded[I].Path = '' then Delete(FQuery.Expanded, I, 1);
  end;
  if Lost <> '' then begin
    Say(Lost + ' was not found in the changed text. It is not guessed which symbol took its place.');
    Changed(True);
  end else if Unread <> '' then begin
    Say('The outline of the changed file is not read by itself, so ' + Unread +
      ' is not found again. Put the cursor on it in the source and press Analyze symbol at cursor.');
    Changed(True);
  end;
  Result := not Waits;
end;

procedure TSpiderExplorer.Build;
var From: String; Sketch: TSpiderSketch; Began, Ended, Rate: Int64;
begin
  if (FMaker <> nil) or (GetTickCount64 < FNext) then Exit;
  if not Renew then begin
    if not FHeld and (FView <> nil) then begin
      FHeld := True;
      Tell('The text has changed. This is the view from before, until the new text is known.');
    end;
    Exit;
  end;
  From := Format('%d|%d|%d|%d|%d', [FSerial, FDiscovery.Graph.Instance, FDiscovery.Graph.Version, FDiscovery.Epoch, Ord(FDiscovery.State)]) +
    '|' + IntToStr(FDiscovery.Outlined);
  if From = FMade then Exit;
  FMade := From;
  QueryPerformanceCounter(Began);
  Sketch := FDiscovery.Sketch;
  QueryPerformanceCounter(Ended);
  QueryPerformanceFrequency(Rate);
  // Never more than a small part of the time of this thread.
  FNext := GetTickCount64 + Max(AgainMs, (Ended - Began) * 50000 div Rate);
  FOutlines := Sketch.Outlines;
  FMakerSerial := FSerial;
  FMaker := TViewMaker.Create(Sketch, FQuery);
end;

procedure TSpiderExplorer.Take;
var V: TExploreView; Selection, Problem: String; Whole, Untouched: Boolean; C: TSpiderCamera; Epoch: Int64;
begin
  if (FMaker = nil) or not FMaker.Ready then Exit;
  Epoch := FMaker.FSketch.Epoch;
  V := FMaker.View;
  FMaker.View := nil;
  Problem := FMaker.Problem;
  FreeAndNil(FMaker);
  if (FMakerSerial <> FSerial) or not FDiscovery.Current(Epoch) then begin
    // The user wants something else by now.
    V.Free;
    FMade := '';
    Exit;
  end;
  if V = nil then begin
    if Problem <> '' then Say('This view could not be made: ' + Problem);
    Exit;
  end;
  if V.Mode = emMap then begin
    FMap.Free;
    FMap := V;
    Overlay;
    Exit;
  end;
  if (FView <> nil) and not FFresh and not FHeld and (V.Print = FPrint) then begin
    FView.Frontier := V.Frontier;
    FView.Focuses := V.Focuses;
    V.Free;
    SelectionChanged(nil); // another symbol may have been analyzed
    Exit;
  end;
  FHeld := False;
  FPrint := V.Print;
  Selection := FPane.SelectionKey;
  // Not if the user has chosen something else in the meantime.
  if (FMoved <> '') and (Selection = FMovedFrom) then Selection := FMoved;
  FMoved := '';
  // While the user has not moved the picture, all of it stays in sight as it grows.
  C := FPane.Camera;
  Untouched := (C.X = FFitted.X) and (C.Y = FFitted.Y) and (C.Zoom = FFitted.Zoom);
  Whole := FFresh or (FView = nil);
  if Whole then begin
    Selection := FWanted;
    if (Selection = '') and (V.Center >= 0) then Selection := V.Nodes[V.Center].Key;
  end;
  FFresh := False;
  FView := V;
  FPane.Present(V, Selection, Whole and not FReturn);
  if FReturn and Whole then FPane.Camera := FCamera
  else begin
    if not Whole and Untouched then FPane.ShowAll;
    if Whole or Untouched then FFitted := FPane.Camera;
  end;
  FReturn := False;
  Tell(V.Summary);
  SelectionChanged(nil);
end;

procedure TSpiderExplorer.StructureShown(Sender: TObject);
begin
  FMapPrint := 0;
  Overlay;
end;

// The relationships of files that the structure shows. A file inside of a closed group
// is counted, and nothing is drawn for it.
procedure TSpiderExplorer.Overlay;
var S: TSpiderScene; Places: TDictionary<String, Integer>; I, A, B, Hidden, Count: Integer; L: TFileLink; Links: array of TSpiderLink;
  Details: array of String; Text: String; Style: TSpiderLinkStyle;
const Names: array[TSpiderLinkStyle] of String = ('validated', 'reported, not validated', 'not followed', 'outdated');
  Inside: array[TLinkFamily] of String = ('Uses inside of the file: ', 'Includes itself: ', 'Imports itself: ', 'Base classes inside of the file: ');

  function Counts(const L: TFileLink): String;
  var X: TSpiderLinkStyle;
  begin
    Result := '';
    for X := Low(X) to High(X) do
      if L.Sites[X] > 0 then Result := Result + IfThen(Result <> '', ', ', '') + IntToStr(L.Sites[X]) + ' ' + Names[X];
  end;

begin
  S := FPane.Structure;
  if (S = nil) or (FMap = nil) or (FView <> nil) or (FMapPrint = FMap.Print) then Exit;
  FMapPrint := FMap.Print;
  Links := nil;
  Details := nil;
  SetLength(Details, Length(S.Nodes));
  SetLength(Links, SpiderLinkLimit);
  Count := 0;
  Hidden := 0;
  Places := TDictionary<String, Integer>.Create;
  try
    for I := High(S.Nodes) downto 0 do
      if S.Nodes[I].State = spUnverified then Places.AddOrSetValue(FileKey(S.Nodes[I].Path), I);
    // The best known ones first.
    for Style := Low(Style) to High(Style) do
      for L in FMap.FileLinks do begin
        if L.Best <> Style then Continue;
        if not Places.TryGetValue(FileKey(L.Source), A) or not Places.TryGetValue(FileKey(L.Target), B) then begin
          Inc(Hidden);
          Continue;
        end;
        if A = B then begin
          if Details[A] <> '' then Details[A] := Details[A] + LineEnding;
          Details[A] := Details[A] + Inside[FamilyOf(L.Kinds)] + Counts(L);
          Continue;
        end;
        if Count = SpiderLinkLimit then begin Inc(Hidden); Continue end;
        Links[Count].Source := A;
        Links[Count].Target := B;
        Links[Count].Style := Style;
        Links[Count].Kinds := L.Kinds;
        Links[Count].Title := S.Nodes[A].Title + ' ' + LinkVerbs[FamilyOf(L.Kinds)] + ' ' +
          S.Nodes[B].Title + LineEnding + Counts(L);
        Inc(Count);
      end;
  finally Places.Free end;
  SetLength(Links, Count);
  Text := FMap.Summary;
  if Count > 0 then Text := Text + ' ' + Several(Count, 'relationship between files is', 'relationships between files are') + ' drawn.';
  if Hidden > 0 then Text := Text + ' ' + Several(Hidden, 'leads', 'lead') + ' to files that are not shown here.';
  FPane.Overlay(Links, Details);
  Tell(Text);
end;

procedure TSpiderExplorer.Timer(Sender: TObject);
var Began: Int64; Subject: TSpiderFocus; Q: TExploreQuery;
begin
  if not Visible then begin
    if not FReady() then Exit;
    Visible := True;
    if Assigned(FOnReveal) then FOnReveal(Self);
  end;
  if not FDiscovery.Visible then Exit;
  QueryPerformanceCounter(Began);
  if FFollow and FDiscovery.SubjectFocus(Subject) then begin
    FFollow := False;
    if (FQuery.Mode in [emExplore, emImpact]) and (FQuery.Center.Key = Subject.Key) then
      FQuery.Center := Subject
    else begin
      Q := ExploreQuery(emExplore);
      if FQuery.Mode = emImpact then begin
        Q := ExploreQuery(emImpact);
        Q.ImpactDepth := FQuery.ImpactDepth;
        Q.Reports := FQuery.Reports;
      end;
      Q.Center := Subject;
      Enter(Q);
    end;
  end;
  if FFollow and (FDiscovery.State in [asNone, asCancelled, asComplete, asIncomplete]) then FFollow := False;
  if FQueue <> nil then
    if FDiscovery.State = asCancelled then FQueue := nil // Cancel is about all of them
    else if FDiscovery.State <> asRunning then NextQuestion;
  Take;
  Build;
  FDiscovery.NoteWork(Began);
end;

{ Controls }

procedure TSpiderExplorer.UpdateControls;
var Focus: TSpiderFocus; Encoding: Integer; Any, Other: Boolean;

  procedure Show(Control: TControl; Value: Boolean);
  begin
    if Control.Visible = Value then Exit;
    Control.Visible := Value;
    Other := True;
  end;

  procedure Enable(Control: TControl; Value: Boolean);
  begin
    if Control.Enabled <> Value then Control.Enabled := Value;
  end;

begin
  Any := Pointed(Focus, Encoding);
  Other := False;
  FTools.DisableAutoSizing;
  FMuted := True;
  try
    if FMode.ItemIndex <> Ord(FQuery.Mode) then FMode.ItemIndex := Ord(FQuery.Mode);
    if FIn.ItemIndex <> FQuery.InDepth then FIn.ItemIndex := FQuery.InDepth;
    if FOut.ItemIndex <> FQuery.OutDepth then FOut.ItemIndex := FQuery.OutDepth;
    if FDepth.ItemIndex <> FQuery.ImpactDepth - 1 then FDepth.ItemIndex := FQuery.ImpactDepth - 1;
    if FDirection.ItemIndex <> Ord(FQuery.Direction) then FDirection.ItemIndex := Ord(FQuery.Direction);
    if FUnverified.Checked <> FQuery.Reports then FUnverified.Checked := FQuery.Reports;
    Show(FInLabel, FQuery.Mode = emExplore);
    Show(FIn, FQuery.Mode = emExplore);
    Show(FOutLabel, FQuery.Mode = emExplore);
    Show(FOut, FQuery.Mode = emExplore);
    Show(FDepthLabel, FQuery.Mode = emImpact);
    Show(FDepth, FQuery.Mode = emImpact);
    Show(FDirection, FQuery.Mode = emTrace);
    Show(FFiles, (FQuery.Mode = emExplore) and FQuery.Center.IsFile);
    FFiles.ItemIndex := Ord(not FQuery.FileSymbols);
    Show(FFamily, (FQuery.Mode <> emMap) and (FQuery.Kinds * [wrIncludes, wrImports] = []));
    FFamily.ItemIndex := Ord(FQuery.Inheritance);
    Show(FUnverified, FQuery.Mode <> emMap);
    Show(FFurther, FQuery.Mode <> emMap);
    Show(FMore, FQuery.Mode <> emMap);
    Enable(FHere, Any);
    Enable(FImpact, Any);
    Enable(FFrom, Any);
    Enable(FTo, Any);
    Enable(FFurther, (FView <> nil) and (FView.Frontier <> nil));
    Enable(FMore, (FView <> nil) and (FView.Omitted > 0) and not FQuery.More);
  finally
    FMuted := False;
    FTools.EnableAutoSizing;
  end;
  if Other and Visible and Assigned(FOnControls) then FOnControls(Self);
end;

procedure TSpiderExplorer.Chosen(Sender: TObject);
var Q: TExploreQuery; Focus: TSpiderFocus; Encoding: Integer;
begin
  if FMuted then Exit;
  if Sender = FMode then begin
    if FMode.ItemIndex = Ord(FQuery.Mode) then Exit;
    if FMode.ItemIndex = Ord(emMap) then begin Leave; Exit end;
    Q := ExploreQuery(TExploreMode(FMode.ItemIndex));
    Q.Inheritance := FQuery.Inheritance;
    // The same symbol in another light. A symbol that is selected comes first.
    if Pointed(Focus, Encoding) then Q.Center := Focus
    else if FQuery.Mode in [emExplore, emImpact] then Q.Center := FQuery.Center
    else if FDiscovery.SubjectFocus(Focus) then Q.Center := Focus;
    if Q.Mode = emTrace then begin
      Q.Start := FQuery.Start;
      Q.Finish := FQuery.Finish;
      if FHalf = hStart then Q.Start := FHalfAt;
      if FHalf = hFinish then Q.Finish := FHalfAt;
      if (Q.Start.Path = '') and (Q.Finish.Path = '') then Q.Start := Q.Center;
      Q.Center := Default(TSpiderFocus);
    end;
    Enter(Q);
    Exit;
  end;
  if Sender = FFiles then begin
    FQuery.FileSymbols := FFiles.ItemIndex = 0;
    FQuery.Expanded := nil;
    Changed(True);
    Exit;
  end;
  if Sender = FFamily then begin
    FQuery.Inheritance := FFamily.ItemIndex = 1;
    FQuery.Expanded := nil;
    Changed(True);
    Exit;
  end;
  if Sender = FIn then FQuery.InDepth := FIn.ItemIndex
  else if Sender = FOut then FQuery.OutDepth := FOut.ItemIndex
  else if Sender = FDepth then FQuery.ImpactDepth := FDepth.ItemIndex + 1
  else if Sender = FDirection then FQuery.Direction := TDirection(FDirection.ItemIndex)
  else if Sender = FUnverified then FQuery.Reports := FUnverified.Checked;
  Changed(False);
end;

procedure TSpiderExplorer.Pressed(Sender: TObject);
var Q: TExploreQuery; Focus: TSpiderFocus; Encoding: Integer;
begin
  if Sender = FFurther then AskFurther
  else if Sender = FMore then begin
    FQuery.More := True;
    Changed(False);
  end else if Sender = FFrom then SetEnd(False)
  else if Sender = FTo then SetEnd(True)
  else if Pointed(Focus, Encoding) then begin
    if Sender = FHere then Q := ExploreQuery(emExplore) else Q := ExploreQuery(emImpact);
    Q.Center := Focus;
    // From class to class the user stays with what was chosen.
    Q.Inheritance := FQuery.Inheritance and (Focus.Kind = nkType);
    Enter(Q);
    Ask(Focus, True);
  end;
end;

end.
