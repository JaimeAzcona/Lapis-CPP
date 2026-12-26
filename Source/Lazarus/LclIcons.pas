// SPDX-License-Identifier: GPL-2.0-or-later
unit LclIcons;

{$mode delphi}{$H+}

interface

uses Classes, Controls, Buttons, ComCtrls;

type
  // Ordinals are image indices for the life of the form, including theme changes.
  TLapisIcon = (liOpen, liSave, liCompile, liRun, liDebug, liStop, liDocument,
    liPython, liFolder, liProject, liC, liCpp, liH, liHpp, liResource, liObject);

  TLapisIcons = class(TImageList)
  private
    FDark: Boolean;
  public
    procedure ApplyTheme(Dark: Boolean);
  end;

function FileIcon(const Path: String): TLapisIcon;
procedure SetNodeIcon(Node: TTreeNode; Id: TLapisIcon);
procedure LabelButton(B: TBitBtn; const Text: String; Id: TLapisIcon);

implementation

uses SysUtils, StrUtils, Windows, Graphics, PythonProject;

const
  ResourceNames: array[TLapisIcon] of String = ('LAPIS_OPEN', 'LAPIS_SAVE',
    'LAPIS_COMPILE', 'LAPIS_RUN', 'LAPIS_DEBUG', 'LAPIS_STOP', 'LAPIS_DOCUMENT',
    'LAPIS_PYTHON', 'LAPIS_FOLDER', 'LAPIS_PROJECT', 'LAPIS_C', 'LAPIS_CPP',
    'LAPIS_H', 'LAPIS_HPP', 'LAPIS_RESOURCE', 'LAPIS_OBJECT');

function FileIcon(const Path: String): TLapisIcon;
var Ext: String;
begin
  Ext := LowerCase(ExtractFileExt(Path));
  if Ext = '.dev' then Exit(liProject);
  if Ext = '.c' then Exit(liC);
  if MatchStr(Ext, ['.cpp', '.cc', '.cxx', '.c++']) then Exit(liCpp);
  if MatchStr(Ext, ['.h', '.rh']) then Exit(liH);
  if MatchStr(Ext, ['.hpp', '.hh', '.hxx', '.h++']) then Exit(liHpp);
  if Ext = '.rc' then Exit(liResource);
  if MatchStr(Ext, ['.o', '.obj']) then Exit(liObject);
  if IsPythonSource(Path) then Exit(liPython);
  Result := liDocument;
end;

procedure SetNodeIcon(Node: TTreeNode; Id: TLapisIcon);
begin
  Node.ImageIndex := Ord(Id);
  Node.SelectedIndex := Ord(Id);
end;

procedure LabelButton(B: TBitBtn; const Text: String; Id: TLapisIcon);
begin
  B.Caption := Text;
  B.AccessibleName := Text;
  B.Hint := Text;
  B.ShowHint := True;
  B.ImageIndex := Ord(Id);
end;

function ReadImage(const Name: String): TRasterImage;
var Stream: TResourceStream; Signature: Word;
begin
  Result := nil;
  if FindResource(HInstance, PChar(Name), RT_RCDATA) = 0 then Exit;
  try
    Stream := TResourceStream.Create(HInstance, Name, RT_RCDATA);
    try
      Signature := Stream.ReadWord;
      Stream.Position := 0;
      case Signature of
        $4D42: Result := TBitmap.Create;
        0: Result := TIcon.Create;
        else Exit;
      end;
      Result.LoadFromStream(Stream);
      if Result.Empty then FreeAndNil(Result);
    finally Stream.Free end;
  except
    // A bad optional resource must not prevent the IDE opening.
    on E: Exception do FreeAndNil(Result);
  end;
end;

procedure TLapisIcons.ApplyTheme(Dark: Boolean);
const Suffix: array[Boolean] of String = ('_LIGHT', '_DARK');
var Id: TLapisIcon; Image: TRasterImage; B: TBitmap;
begin
  if (Count <> 0) and (FDark = Dark) then Exit;
  BeginUpdate;
  try
    Clear;
    Scaled := True;
    RegisterResolutions([16, 20, 24, 28, 32, 40, 48]);
    for Id := Low(TLapisIcon) to High(TLapisIcon) do begin
      Image := ReadImage(ResourceNames[Id] + Suffix[Dark]);
      if Image = nil then Image := ReadImage(ResourceNames[Id]);
      try
        if Image is TIcon then AddIcon(TIcon(Image)) // LCL picks the nearest ICO frame per size.
        else begin
          // Legacy bitmaps use their top left pixel as the transparent colour.
          // Keep an empty slot for missing assets. Captions remain available.
          if Image = nil then begin
            Image := TBitmap.Create;
            TBitmap(Image).SetSize(16, 16);
            TBitmap(Image).Canvas.FillRect(0, 0, 16, 16);
          end;
          B := TBitmap(Image);
          InsertMasked(Ord(Id), B, B.Canvas.Pixels[0, 0]);
        end;
      finally Image.Free end;
    end;
    FDark := Dark;
  finally EndUpdate end;
end;

end.
