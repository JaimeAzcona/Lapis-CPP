// SPDX-License-Identifier: GPL-2.0-or-later
unit LclSpiderHost;

{$mode delphi}{$H+}

interface

uses Classes, Controls, ComCtrls, ExtCtrls, StdCtrls;

type
  TSpiderHost = class(TPanel)
  private
    FSource: TPageControl;
    FSelector, FSurface: TPanel;
    FSourceButton, FGraphButton, FCloseButton: TButton;
    FShowingGraph: Boolean;
    procedure SelectorResized(Sender: TObject);
  public
    constructor Create(AOwner: TComponent; Source: TPageControl;
      OnSource, OnGraph, OnClose: TNotifyEvent); reintroduce;
    destructor Destroy; override;
    procedure SwitchToGraph(Value: Boolean);
    procedure FocusGraph;
    // Creates the selector buttons. True when this call showed them.
    function ShowSelector: Boolean;
    property ShowingGraph: Boolean read FShowingGraph;
    property Surface: TPanel read FSurface;
  end;

implementation

constructor TSpiderHost.Create(AOwner: TComponent; Source: TPageControl;
  OnSource, OnGraph, OnClose: TNotifyEvent);
  function Button(const AName, Title: String; Left, ButtonWidth: Integer;
    Handler: TNotifyEvent): TButton;
  begin
    Result := TButton.Create(Self);
    Result.Name := AName;
    Result.Parent := FSelector;
    Result.SetBounds(Scale96ToForm(Left), Scale96ToForm(3),
      Scale96ToForm(ButtonWidth), Scale96ToForm(26));
    Result.Caption := Title;
    Result.OnClick := Handler;
    // Their native windows follow the first graph paint, in a dispatch of their own.
    Result.Visible := False;
  end;
begin
  inherited Create(AOwner);
  FSource := Source;
  Name := 'SpiderwebHost';
  Caption := ''; // naming a panel also gives it a caption, which it paints
  Visible := False;
  Parent := FSource.Parent;
  BevelOuter := bvNone;
  FSelector := TPanel.Create(Self);
  FSelector.Parent := Self;
  FSelector.Align := alTop;
  FSelector.Height := Scale96ToForm(32);
  Height := FSelector.Height;
  Align := alTop;
  FSelector.BevelOuter := bvNone;
  FSourceButton := Button('SpiderwebSource', '&Source', 4, 72, OnSource);
  FGraphButton := Button('SpiderwebGraph', 'Spider&web', 80, 96, OnGraph);
  FCloseButton := Button('SpiderwebClose', 'Close Spiderweb', 180, 120, OnClose);
  FSurface := TPanel.Create(Self);
  FSurface.Parent := Self;
  FSurface.Align := alClient;
  FSurface.BevelOuter := bvNone;
  FSurface.Visible := False;
  FSelector.OnResize := SelectorResized;
  SelectorResized(FSelector);
  Visible := True;
end;

destructor TSpiderHost.Destroy;
begin
  if FSelector <> nil then FSelector.OnResize := nil;
  if FSource <> nil then begin
    Visible := False;
    FSource.Visible := True;
  end;
  inherited Destroy;
end;

procedure TSpiderHost.SelectorResized(Sender: TObject);
begin
  if not FShowingGraph then Height := FSelector.Height;
end;

// The host and the source tabs never share space. With Source shown the host is
// only the strip above it. Windows creates the host's window on top of the
// older tabs, so a full-size host would cover them while both count as visible.
procedure TSpiderHost.SwitchToGraph(Value: Boolean);
begin
  if FShowingGraph = Value then Exit;
  FShowingGraph := Value;
  Parent.DisableAutoSizing;
  try
    if Value then begin
      FSource.Visible := False;
      Align := alClient;
      FSurface.Visible := True;
    end else begin
      FSurface.Visible := False;
      Align := alTop;
      Height := FSelector.Height;
      FSource.Visible := True;
    end;
  finally
    Parent.EnableAutoSizing;
  end;
end;

function TSpiderHost.ShowSelector: Boolean;
begin
  Result := not FCloseButton.Visible;
  if not Result then Exit;
  FSelector.DisableAutoSizing;
  try
    FSourceButton.Visible := True;
    FGraphButton.Visible := True;
    FCloseButton.Visible := True;
  finally
    FSelector.EnableAutoSizing;
  end;
end;

procedure TSpiderHost.FocusGraph;
begin
  if FGraphButton.CanFocus then FGraphButton.SetFocus;
end;

end.
