// SPDX-License-Identifier: GPL-2.0-or-later
// Code templates of Edit > Insert, as Delphi's CodeInsList.pas: codeinsertion.ini in the
// configuration folder, one section per template (spaces as '_'), Desc, Line (lines joined
// with '$_', '*|*' marks the caret) and Sep (a menu separator before each new Sep value).
unit LclCodeIns;

{$mode delphi}{$H+}

interface

uses Classes, SysUtils;

type
  TCodeTemplate = record
    Caption, Desc, Code, Language: String;
    Sep: Integer;
  end;

  TCodeTemplates = class
  private
    FItems: TArray<TCodeTemplate>;
    function GetCount: Integer;
    function GetItem(I: Integer): TCodeTemplate;
    procedure AddPythonDefaults;
  public
    procedure Clear;
    procedure Add(const Caption, Desc, Code: String; Sep: Integer; const Language: String = '');
    procedure Delete(I: Integer);
    procedure Change(I: Integer; const Value: TCodeTemplate);
    // Delphi's first-run list.
    procedure Defaults;
    // A missing file gives the defaults (and writes them, as Delphi did on its first run).
    procedure Load(const FileName: String);
    procedure Save(const FileName: String);
    property Count: Integer read GetCount;
    property Items[I: Integer]: TCodeTemplate read GetItem; default;
  end;

// The text to insert and where the caret goes: '*|*' removed, its line and column (1-based,
// relative to the insertion point; Line 0 is the insertion line). False when there is no mark.
function TemplateCaret(var Code: String; out Line, Column: Integer): Boolean;

implementation

uses IniFiles, Windows;

function TCodeTemplates.GetCount: Integer;
begin
  Result := Length(FItems);
end;

function TCodeTemplates.GetItem(I: Integer): TCodeTemplate;
begin
  Result := FItems[I];
end;

procedure TCodeTemplates.Clear;
begin
  FItems := nil;
end;

procedure TCodeTemplates.Add(const Caption, Desc, Code: String; Sep: Integer; const Language: String);
var T: TCodeTemplate;
begin
  T.Caption := Caption;
  T.Desc := Desc;
  T.Code := Code;
  T.Sep := Sep;
  T.Language := Language;
  FItems := FItems + [T];
end;

procedure TCodeTemplates.Delete(I: Integer);
begin
  System.Delete(FItems, I, 1);
end;

procedure TCodeTemplates.Change(I: Integer; const Value: TCodeTemplate);
begin
  FItems[I] := Value;
end;

procedure TCodeTemplates.AddPythonDefaults;
  procedure AddExample(const Name, Desc, Code: String);
  var J: Integer;
  begin
    for J := 0 to Count - 1 do if SameText(FItems[J].Caption, Name) then Exit;
    Add(Name, Desc, Code, 4, 'Python');
  end;
begin
  AddExample('Python function', 'Function definition', 'def *|*name():'#13#10'    pass');
  AddExample('Python for', 'For loop', 'for *|*item in items:'#13#10'    pass');
  AddExample('Python if', 'If statement', 'if *|*condition:'#13#10'    pass');
  AddExample('Python try', 'Exception handler', 'try:'#13#10'    *|*pass'#13#10'except Exception:'#13#10'    raise');
end;

procedure TCodeTemplates.Defaults;
var I: Integer;
  procedure AddItemByValues(const Caption, Desc, Code: String; Sep: Integer);
  begin
    Add(Caption, Desc, Code, Sep);
  end;
begin
  Clear;
  // Win32
  AddItemByValues('MessageBox', 'Win32 MessageBox', 'MessageBox(*|*,"Hello","Caption",MB_OK);', 1);
  AddItemByValues('WinMain', 'Win32 Main Function',

    'int WINAPI WinMain(HINSTANCE hInstance, HINSTANCE hPrevInstance, LPSTR lpCmdLine, int nCmdShow) {' + #13#10 +
    '	WNDCLASSEX wc;' + #13#10 +
    '	HWND hwnd;' + #13#10 +
    '	MSG Msg;' + #13#10 +
    '' + #13#10 +
    '	memset(&wc,0,sizeof(wc));' + #13#10 +
    '	wc.cbSize		 = sizeof(WNDCLASSEX);' + #13#10 +
    '	wc.lpfnWndProc	 = *|*; /* insert window procedure function here */' + #13#10 +
    '	wc.hInstance	 = hInstance;' + #13#10 +
    '	wc.hCursor		 = LoadCursor(NULL, IDC_ARROW);' + #13#10 +
    '	wc.hbrBackground = (HBRUSH)(COLOR_WINDOW+1);' + #13#10 +
    '	wc.lpszClassName = "WindowClass";' + #13#10 +
    '	wc.hIcon		 = LoadIcon(NULL, IDI_APPLICATION); /* use "A" as icon name when you want to use the project icon */' + #13#10
    +
    '	wc.hIconSm		 = LoadIcon(NULL, IDI_APPLICATION); /* as above */' + #13#10 +
    '' + #13#10 +
    '	if(!RegisterClassEx(&wc)) {' + #13#10 +
    '		MessageBox(NULL, "Window Registration Failed!","Error!",MB_ICONEXCLAMATION|MB_OK);' + #13#10 +
    '		return 0;' + #13#10 +
    '	}' + #13#10 +
    '' + #13#10 +
    '	hwnd = CreateWindowEx(WS_EX_CLIENTEDGE,"WindowClass","Caption",WS_VISIBLE|WS_OVERLAPPEDWINDOW,CW_USEDEFAULT,CW_USEDEFAULT,640,480,NULL,NULL,hInstance,NULL);' + #13#10
    +
    '	if(hwnd == NULL) {' + #13#10 +
    '		MessageBox(NULL, "Window Creation Failed!","Error!",MB_ICONEXCLAMATION|MB_OK);' + #13#10 +
    '		return 0;' + #13#10 +
    '	}' + #13#10 +
    '' + #13#10 +
    '	while(GetMessage(&Msg, NULL, 0, 0) > 0) {' + #13#10 +
    '		TranslateMessage(&Msg);' + #13#10 +
    '		DispatchMessage(&Msg);' + #13#10 +
    '	}' + #13#10 +
    '	return Msg.wParam;' + #13#10 +
    '}', 1);

  AddItemByValues('Main Window Proc', 'Win32 Main Proc Function',

    'LRESULT CALLBACK WndProc(HWND hwnd, UINT Message, WPARAM wParam, LPARAM lParam) {' + #13#10 +
    '	switch(Message) {' + #13#10 +
    '		case *|*: {' + #13#10 +
    '			break;' + #13#10 +
    '		}' + #13#10 +
    '		case WM_DESTROY: {' + #13#10 +
    '			PostQuitMessage(0);' + #13#10 +
    '			break;' + #13#10 +
    '		}' + #13#10 +
    '		default:' + #13#10 +
    '			return DefWindowProc(hwnd, Message, wParam, lParam);' + #13#10 +
    '	}' + #13#10 +
    '	return 0;' + #13#10 +
    '}', 1);

  AddItemByValues('Child Window Proc', 'Win32 Child Proc Function',

    'BOOL CALLBACK ChildProc(HWND hwnd, UINT Message, WPARAM wParam, LPARAM lParam) {' + #13#10 +
    '	switch(Message) {' + #13#10 +
    '		case *|*: {' + #13#10 +
    '			break;' + #13#10 +
    '		}' + #13#10 +
    '		default:' + #13#10 +
    '			return false;' + #13#10 +
    '	}' + #13#10 +
    '	return true;' + #13#10 +
    '}', 1);

  // Generic C
  AddItemByValues('for()', 'for loop', 'for(*|*;;) {' + #13#10 + '}', 2);
  AddItemByValues('while()', 'while loop', 'while(*|*) {' + #13#10 + '}', 2);
  AddItemByValues('do-while()', 'do-while loop', 'do {' + #13#10 + '} while(*|*);', 2);
  AddItemByValues('if()', 'if statement', 'if(*|*) {' + #13#10 + '}', 2);
  AddItemByValues('switch()', 'switch statement', 'switch(*|*) {' + #13#10 + '	default:' + #13#10 + '}', 2);

  // C++
  AddItemByValues('Class', 'Class',

    'class *|* {' + #13#10 +
    '	// Private section' + #13#10 +
    '	public:' + #13#10 +
    '		// Public Declarations' + #13#10 +
    '	protected:' + #13#10 +
    '		// Protected Declarations' + #13#10 +
    '};', 2);

  AddItemByValues('Class Header Template', 'Class',

    '#ifndef SOMETHING_H' + #13#10 +
    '#define SOMETHING_H' + #13#10#13#10 +
    'class *|* {' + #13#10 +
    '	// Private section' + #13#10 +
    '	public:' + #13#10 +
    '		// Public Declarations' + #13#10 +
    '	protected:' + #13#10 +
    '		// Protected Declarations' + #13#10 +
    '};' + #13#10 + #13#10 +
    '#endif', 2);

  // Preprocessor
  AddItemByValues('#ifdef', 'Preprocessor if', '#ifdef *|*' + #13#10#13#10 + '#endif', 3);
  AddItemByValues('#ifndef', 'Preprocessor !if', '#ifndef *|*' + #13#10#13#10 + '#endif', 3);
  AddItemByValues('#ifdef/else', 'Preprocessor if-else', '#ifdef *|*' + #13#10#13#10 + '#elif' + #13#10#13#10 +
    '#endif', 3);
  AddItemByValues('#ifndef/else', 'Preprocessor !if-else', '#ifndef *|*' + #13#10#13#10 + '#elif' + #13#10#13#10 +
    '#endif', 3);

  for I := 0 to High(FItems) do FItems[I].Language := 'C++';
  AddPythonDefaults;
end;

procedure TCodeTemplates.Load(const FileName: String);
var Ini: TMemIniFile; Sections: TStringList; S: String; HasLanguageFormat: Boolean;
begin
  if not FileExists(FileName) then begin
    Defaults;
    try Save(FileName) except end; // a read-only configuration keeps the defaults in memory
    Exit;
  end;
  Clear;
  Ini := TMemIniFile.Create(FileName);
  Sections := TStringList.Create;
  try
    HasLanguageFormat := Ini.ReadInteger('LapisSnippets', 'Version', 0) = 1;
    Ini.ReadSections(Sections);
    for S in Sections do begin
      if SameText(S, 'LapisSnippets') then Continue;
      Add(StringReplace(S, '_', ' ', [rfReplaceAll]), Ini.ReadString(S, 'Desc', ''),
        StringReplace(Ini.ReadString(S, 'Line', ''), '$_', #13#10, [rfReplaceAll]), Ini.ReadInteger(S, 'Sep', 0),
        Ini.ReadString(S, 'Language', ''));
    end;
    // Legacy entries stay intact. Examples are persisted only when the user saves.
    if not HasLanguageFormat then AddPythonDefaults;
  finally
    Sections.Free;
    Ini.Free;
  end;
end;

procedure TCodeTemplates.Save(const FileName: String);
var Ini: TMemIniFile; Tmp, Section: String; T: TCodeTemplate; ID: TGUID;
begin
  ForceDirectories(ExtractFileDir(FileName));
  CreateGUID(ID);
  Tmp := FileName + GUIDToString(ID) + '.tmp';
  try
    Ini := TMemIniFile.Create(Tmp);
    try
      Ini.WriteInteger('LapisSnippets', 'Version', 1);
      for T in FItems do begin
        Section := StringReplace(T.Caption, ' ', '_', [rfReplaceAll]);
        Ini.WriteString(Section, 'Desc', T.Desc);
        Ini.WriteString(Section, 'Language', T.Language);
        Ini.WriteString(Section, 'Line', StringReplace(T.Code, #13#10, '$_', [rfReplaceAll]));
        Ini.WriteInteger(Section, 'Sep', T.Sep);
      end;
      Ini.UpdateFile;
    finally Ini.Free end;
    if not MoveFileExW(PWideChar(UnicodeString(Tmp)), PWideChar(UnicodeString(FileName)), MOVEFILE_REPLACE_EXISTING or $8) then
      RaiseLastOSError;
  finally
    if FileExists(Tmp) then SysUtils.DeleteFile(Tmp);
  end;
end;

function TemplateCaret(var Code: String; out Line, Column: Integer): Boolean;
var P, I: Integer;
begin
  P := Pos('*|*', Code);
  Result := P > 0;
  Line := 0;
  Column := 1;
  if not Result then Exit;
  System.Delete(Code, P, 3);
  for I := 1 to P - 1 do
    if Code[I] = #10 then begin
      Inc(Line);
      Column := 1;
    end else if Code[I] <> #13 then
      Inc(Column);
end;

end.