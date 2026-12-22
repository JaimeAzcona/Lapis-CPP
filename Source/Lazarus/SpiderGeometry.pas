// SPDX-License-Identifier: GPL-2.0-or-later
unit SpiderGeometry;

{$mode delphi}{$H+}

interface

uses Types, SpiderStructure;

type
  TSpiderBoxes = array[0..SpiderSceneLimit-1] of TRect;
  TSpiderRoute = array[0..3] of TPoint;
  TSpiderMask = array[0..(SpiderSceneLimit-1) div 64] of QWord;
  TSpiderCell = record
    Nodes, Edges: TSpiderMask;
  end;
  TSpiderGrid = class
  private
    FCells: array[0..15,0..15] of TSpiderCell;
    FWidth, FHeight, FTolerance: Integer;
    procedure Mark(R: TRect; Index: Integer; Edge: Boolean);
  public
    Boxes: TSpiderBoxes;
    Routes: array[0..SpiderSceneLimit-1] of TSpiderRoute;
    procedure Build(Scene: TSpiderScene; W, H, Tolerance: Integer);
    // Nonnegative node, -1 for empty, or -(child+1) for containment.
    function Pick(Scene: TSpiderScene; X,Y: Integer; Indexed: Boolean): Integer;
  end;

implementation

uses Math;

procedure TSpiderGrid.Mark(R: TRect; Index: Integer; Edge: Boolean);
var X, Y, WordIndex: Integer; Bit: QWord;
begin
  InflateRect(R, FTolerance, FTolerance);
  if not IntersectRect(R, R, Rect(0,0,FWidth,FHeight)) then Exit;
  WordIndex := Index shr 6;
  Bit := QWord(1) shl (Index and 63);
  // Even a viewport-spanning segment uses at most 16 cells along its axis.
  // Fixed masks fit every projected item without allocation or overflow.
  for Y := R.Top*16 div FHeight to (R.Bottom-1)*16 div FHeight do
    for X := R.Left*16 div FWidth to (R.Right-1)*16 div FWidth do
      with FCells[X,Y] do
        if Edge then Edges[WordIndex] := Edges[WordIndex] or Bit
        else Nodes[WordIndex] := Nodes[WordIndex] or Bit;
end;

procedure TSpiderGrid.Build(Scene: TSpiderScene; W,H,Tolerance: Integer);
var I,J,Mid: Integer; A,B: TRect; P: TSpiderRoute;
begin
  FillChar(FCells, SizeOf(FCells), 0);
  FWidth := Max(1,W);
  FHeight := Max(1,H);
  FTolerance := Tolerance;
  for I := 0 to High(Scene.Nodes) do begin
    B := Boxes[I];
    Mark(B,I,False);
    if I = 0 then Continue;
    A := Boxes[Scene.Nodes[I].Parent];
    Mid := (A.Right+B.Left) div 2;
    P[0] := Point(A.Right,(A.Top+A.Bottom) div 2);
    P[3] := Point(B.Left,(B.Top+B.Bottom) div 2);
    P[1] := Point(Mid,P[0].Y);
    P[2] := Point(Mid,P[3].Y);
    Routes[I] := P;
    for J := 1 to 3 do
      Mark(Rect(Min(P[J-1].X,P[J].X),Min(P[J-1].Y,P[J].Y),
        Max(P[J-1].X,P[J].X)+1,Max(P[J-1].Y,P[J].Y)+1),I,True);
  end;
end;

function TSpiderGrid.Pick(Scene: TSpiderScene; X,Y: Integer; Indexed: Boolean): Integer;
var Cell: TSpiderCell; I,J,Best,D,DX,DY: Integer; R: TRect; A,B: TPoint;
  function Has(const Mask: TSpiderMask): Boolean;
  begin
    Result := (Mask[I shr 6] and (QWord(1) shl (I and 63))) <> 0;
  end;
begin
  Result := -1;
  if (X<0) or (Y<0) or (X>=FWidth) or (Y>=FHeight) then Exit;
  if Indexed then Cell := FCells[X*16 div FWidth,Y*16 div FHeight]
  else FillChar(Cell,SizeOf(Cell),255);
  for I := High(Scene.Nodes) downto 0 do
    if Has(Cell.Nodes) then begin
      R := Boxes[I];
      InflateRect(R,FTolerance,FTolerance);
      if PtInRect(R,Point(X,Y)) then Exit(I);
    end;
  Best := Sqr(FTolerance)+1;
  for I := High(Scene.Nodes) downto 1 do
    if Has(Cell.Edges) then
      for J := 1 to 3 do begin
        A := Routes[I][J-1];
        B := Routes[I][J];
        DX := X-EnsureRange(X,Min(A.X,B.X),Max(A.X,B.X));
        DY := Y-EnsureRange(Y,Min(A.Y,B.Y),Max(A.Y,B.Y));
        if (Abs(DX)>FTolerance) or (Abs(DY)>FTolerance) then Continue;
        D := Sqr(DX)+Sqr(DY);
        if D < Best then begin
          Best := D;
          Result := -I-1;
        end;
      end;
end;

end.
