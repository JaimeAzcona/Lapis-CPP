// SPDX-License-Identifier: GPL-2.0-or-later
program ReleaseIconTests;

{$mode delphi}{$H+}

uses Interfaces, Forms, Controls, SysUtils, Buttons, ComCtrls, GraphType, LCLType, ImgList, LclIcons, LclMain;

procedure Check(Condition: Boolean; const Problem: String);
begin
  if not Condition then raise Exception.Create(Problem);
end;

procedure CheckPixels(Icons: TLapisIcons; DPI: Integer);
var R: TScaledImageListResolution; Raw: TRawImage; Id: TLapisIcon; I, Visible: Integer;
  Pixel: PRGBAQuad;
begin
  R := Icons.ResolutionForPPI[16, DPI, 1];
  Check(R.Valid and (R.Width = DPI div 6) and (R.Height = R.Width), 'DPI size');
  Check(R.Count = Ord(High(TLapisIcon)) + 1, 'Incomplete image list');
  for Id := Low(TLapisIcon) to High(TLapisIcon) do begin
    R.Resolution.GetRawImage(Ord(Id), Raw);
    Check(Raw.Description.AlphaPrec = 8, 'Expected RGBA');
    Visible := 0;
    // GetRawImage exposes the resolution's TRGBAQuad array directly.
    Pixel := PRGBAQuad(Raw.Data);
    for I := 0 to R.Width * R.Height - 1 do begin
      if Pixel^.Alpha <> 0 then Inc(Visible);
      Inc(Pixel);
    end;
    Check((Visible > 0) and (Visible < R.Width * R.Height),
      Format('Blank or unmasked icon %d at %d DPI, %d visible', [Ord(Id), DPI, Visible]));
  end;
end;

procedure CheckToolbar(F: TMainForm);
var I, N: Integer; B: TBitBtn;
begin
  N := 0;
  for I := 0 to F.CompilerBar.ControlCount - 1 do
    if F.CompilerBar.Controls[I] is TBitBtn then begin
      B := TBitBtn(F.CompilerBar.Controls[I]);
      Inc(N);
      Check((B.Images = F.ProjectView.Images) and (B.ImageIndex >= 0), 'Toolbar images');
      Check(B.TabStop and (B.Caption <> '') and (B.Hint = B.Caption) and
        (B.AccessibleName = B.Caption), 'Missing accessible caption');
      Check((B.Left + B.Width < F.cmbCompilers.Left) and
        (B.Top + B.Height <= F.CompilerBar.ClientHeight), 'Toolbar bounds');
    end;
  Check(N = 5, 'Toolbar button count');
end;

procedure Run;
var Icons: TLapisIcons; Node: TTreeNode; Dark: Boolean;
begin
  Check((FileIcon('file.C') = liC) and (FileIcon('file.CXX') = liCpp) and
    (FileIcon('file.h') = liH) and (FileIcon('file.hh') = liHpp) and
    (FileIcon('file.DEV') = liProject) and (FileIcon('file.pyw') = liPython) and
    (FileIcon('file.pyi') = liPython) and (FileIcon('file.rc') = liResource) and
    (FileIcon('file.obj') = liObject) and (FileIcon('README') = liDocument), 'File mappings');
  Application.CreateForm(TMainForm, MainForm);
  try
    MainForm.Show;
    Icons := MainForm.ProjectView.Images as TLapisIcons;
    Check(MainForm.LeftProjectSheet.ImageIndex = Ord(liProject), 'Project sheet');
    Node := MainForm.ProjectView.Items.GetFirstNode;
    Check((Node <> nil) and (Node.ImageIndex = Ord(liDocument)) and
      (Node.SelectedIndex = Node.ImageIndex), 'Untitled document');
    for Dark := False to True do begin
      Icons.ApplyTheme(Dark);
      CheckPixels(Icons, 96);
      CheckPixels(Icons, 120);
      CheckPixels(Icons, 144);
      CheckPixels(Icons, 192);
      CheckPixels(Icons, 288);
      CheckToolbar(MainForm);
    end;
    MainForm.AutoAdjustLayout(lapAutoAdjustForDPI, MainForm.PixelsPerInch, 192,
      MainForm.Width, MainForm.Width);
    CheckToolbar(MainForm);
  finally FreeAndNil(MainForm) end;
end;

begin
  try
    Application.Scaled := True;
    Application.Initialize;
    Run;
    WriteLn('PASS icon mapping, selected node, project tab, toolbar, two themes at five DPI sizes');
  except
    on E: Exception do begin
      WriteLn(E.ClassName, ': ', E.Message);
      Halt(1);
    end;
  end;
end.
