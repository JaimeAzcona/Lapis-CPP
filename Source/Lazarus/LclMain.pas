// SPDX-License-Identifier: GPL-2.0-or-later
// LCL port of the main.dfm document, compiler and log controls.
// Based on Dev-C++ (c) 2004 Bloodshed Software and Lapis++.
unit LclMain;

{$mode delphi}{$H+}

interface

uses Classes, SysUtils, Forms, Controls, ComCtrls, ExtCtrls, StdCtrls, Menus, Buttons, LclIcons,
  Graphics, Dialogs, Contnrs, Windows, LclSearch, LclTheme, LclEditor, LclBuild, CompilerProfile, LclLanguage, LclResultList, DevProject, LclFind, LclGit, LclDebug, LclOptions, LclMessages, LclHistory, LclCodeIns, PythonProject, PythonFolderWatch, LclShortcuts, LclFilePicker, LclExternalTools, LclFileProperties, LclTodo, LclTerminal, LclPythonDebug, LclPythonPackages, ConPtySession, TerminalScreen, TerminalKeys, LclSpiderHost, LclSpiderweb, SpiderStructure
  {$IFDEF SPIDER_MEMORY_AUDIT}, LMessages{$ENDIF};

type
  // Answer for a file changed or removed outside the IDE: mrYes reloads (or closes a
  // removed file), mrNo keeps the buffer. Replaceable for tests.
  TDiskPrompt = function(const Path: String; Missing, Modified: Boolean): TModalResult;
  // Save changes to a modified editor before closing it: mrYes, mrNo or mrCancel.
  TSavePrompt = function(const Caption: String): TModalResult;
  // File > New Source File with a project open: add the new file to the project? (Delphi's
  // "Add new file to the current project?") Replaceable for tests.
  TNewUnitPrompt = function: Boolean;
  // The path of a new project unit, from Suggested (a free name in the project folder);
  // '' cancels. Replaceable for tests.
  TNewUnitFile = function(const Suggested: String): String;

  TPythonFolder = class
    Project: TPythonProject;
    Files: TStringList;
    Nodes: TFPList;
    RootNode: TTreeNode;
    Watch: TPythonFolderWatch;
    WatchProblem: String;
    constructor Create(const Folder: String);
    destructor Destroy; override;
  end;

  TMainForm = class(TForm)
    LanguageStatus: TLabel;
    FindSheet: TTabSheet;
    FindOutput: TResultList;
    Statusbar: TLapisStatusBar;
    MessageControl, LeftPageControl, EditorPageControlLeft: TPageControl;
    LeftProjectSheet, LogSheet: TTabSheet;
    ProjectView: TTreeView;
    LogOutput: TMemo;
    LogSplitter, LeftSplitter: TSplitter;
    EditorArea: TPanel; // the source tabs, and Spiderweb while it is open
    CompilerBar: TPanel;
    cmbCompilers: TComboBox;
    MainMenu: TMainMenu;
    procedure FormCreate(Sender: TObject);
    procedure FormDestroy(Sender: TObject);
    procedure FormCloseQuery(Sender: TObject; var CanClose: Boolean);
    procedure FormKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure EditorPageChanged(Sender: TObject);
    procedure ProjectViewDblClick(Sender: TObject);
    procedure ProjectViewKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
  protected
  {$IFDEF SPIDER_MEMORY_AUDIT}
    procedure WndProc(var TheMessage: TLMessage); override;
  {$ENDIF}
    procedure LoadReopen;
  private
    FProject: TDevProject;
    FFind: TFindFiles;
    FGit: TGitTab;
    FDebug: TDebugController;
    FPythonDebug: TPythonDebugger;
    FIcons: TLapisIcons;
    FDebugButton: TBitBtn;
    FDebugItems: array[0..17] of TMenuItem;
    FBuild: TBuild;
    FMessages: TBuildMessages;
    FLanguage: TLanguageActions;
    FPrefs: TPreferences;
    FSettings: String;
    FFormatOnSave: TMenuItem;
    FReopen: TMenuItem;           // File > Reopen
    FRecent: TRecentFiles;
    FReopenLoadError: String;
    FInsert, FInsertDate, FInsertHeader, FInsertConfig: TMenuItem;
    FEditorPopup: TPopupMenu;
    FPlacement: TRect; // the saved normal rectangle (workspace coordinates), empty when unusable
    FFullScreen: Boolean;
    FFullPlacement: TWindowPlacement;
    FFullBorder: TFormBorderStyle;
    FFullChrome: array[0..4] of Boolean;
    FFullItem: TMenuItem;
    FSpiderHost: TSpiderHost;
    FSpiderPane: TSpiderPane;
    FPanelSizes: TPoint; // saved ProjectWidth and OutputHeight, 0 when not saved
    FTemplates: TCodeTemplates;
    FShortcuts: TShortcutManager;
    FTemplatesLoadError, FShortcutsLoadError: String;
    FExternalTools: TExternalTools;
    FExternalUnread: Boolean; // the file could not be read, so FExternalTools is not its content
    FExternalRunner: TExternalRunner;
    FExternalMenu, FExternalStop: TMenuItem;
    FCompileItem, FRunItem, FCompileRunItem: TMenuItem;
    FTerminalSheet: TTabSheet;
    FTerminal: TTerminalControl;
    FTerminalPrevious: TTabSheet;
    FTerminalShell: String;
    FTerminalUsePython: Boolean;
    FTerminalMenu: TMenuItem;
    FProjectNumber: Integer;
    FSearch: TSearchSettings;
    FFindHistory, FReplaceHistory: TStringList;
    FDiskTimer: TTimer;
    FDebugOwner: String; // .dev or source file whose watches and GDB history are loaded
    FCheckingDisk: Boolean;
    FDebugNotes: String;          // breakpoint messages of the current reload
    FUnitNodes: TFPList;          // project tree nodes in UnitFiles order
    FFolderNodes: TStringList;    // folder path -> tree node
    FPythonFolders: TObjectList;
    FCppOnly, FPythonOnly: TArray<TMenuItem>; // enabled by the active editor's language
    // Commands that edit the active source or work at its caret. They are off
    // while Spiderweb hides it.
    FSourceOnly: TArray<TMenuItem>;
    function PythonOwner(const Path: String): TPythonFolder;
    function ActivePython: TPythonFolder;
    function PythonFolderValue: TPythonProject;
    procedure DebugAction(Sender: TObject);
    function PythonBreakpointRoot(const Path: String): String;
    procedure StartPythonDebug(CurrentFile: Boolean);
  public
    procedure UpdateLanguageCommands;
    function ShowingGraph: Boolean;
    procedure GateSourceCommands;
    property PythonDebugger: TPythonDebugger read FPythonDebug;
  private
    procedure WindowAction(Sender: TObject);
    procedure InsertAction(Sender: TObject);
    procedure EditorPopupShow(Sender: TObject);
    procedure RestoreWindowState;
    procedure FirstShow(Sender: TObject);
    // Project > New Unit (actProjectNewExecute): a new file in the project folder, added to
    // the selected virtual folder and opened.
    procedure NewProjectUnit;
  public
    // Files dropped on the window, as Delphi's OpenFileList: the first .dev project only,
    // else every file. Folders are skipped.
    procedure DropFiles(Sender: TObject; const FileNames: array of String);
  private
    procedure SaveWindowState;
    procedure RebuildInsert;
    procedure AboutAction(Sender: TObject);
    procedure RebuildReopen;
    procedure RememberFile(const Path: String; Add: Boolean);
    procedure ReopenClick(Sender: TObject);
    function CloseEditors(Keep: TEditor): Boolean;
    procedure DiskTimer(Sender: TObject);
    function DebugStore(const Owner: String): String;
    procedure SetDebugOwner(const Owner: String; Incoming: TDevProject = nil);
    procedure LoadFileDebugState(const Path: String);
    // Editor layout as in Delphi's .layout: [Editors] Order (open units, tab order) and Focused,
    // [Editor_N] CursorCol, CursorRow, TopLine, LeftChar (N = unit index), plus FoldState.
    // Files outside the project keep [Editor] in their config-folder state file.
    function LayoutStore(E: TEditor; out Section: String): String;
    procedure SaveEditorLayout(E: TEditor);
    procedure RestoreEditorLayout(E: TEditor);
    procedure SaveProjectLayout;
    procedure RestoreProjectLayout;
    procedure FolderAction(Sender: TObject);
    function SelectedFolder: String;    procedure SearchAction(Sender: TObject);
    procedure NewProject;
    function ConfirmCloseProject: Boolean;
    procedure CloseProject;
    procedure CloseEditor(E: TEditor);
    procedure RestoreSession(Sender: TObject);
    procedure GoLine(Sender: TObject);
    procedure RefreshTree;
    procedure TellNamesakes;
    procedure ProjectAction(Sender: TObject);
    procedure ChangeProjectUnits(Add: Boolean);
    procedure ParametersAction(Sender: TObject);
    procedure InterpreterAction(Sender: TObject);
    procedure PackageManagerAction(Sender: TObject);
    procedure PackageChanged(const Root: String);
    procedure PythonProjectAction(Sender: TObject);
    procedure UpdatePythonFiles(Folder: TPythonFolder; Files: TStrings);
    procedure TodoAction(Sender: TObject);
    procedure FilePropertiesAction(Sender: TObject);
    procedure ExternalConfigAction(Sender: TObject);
    procedure ExternalRunAction(Sender: TObject);
    procedure ExternalStopAction(Sender: TObject);
    procedure ExternalOutput(Lines: TStrings);
    procedure ExternalDone(Code: DWORD; Cancelled: Boolean);
    procedure RebuildExternalMenu;
    procedure FullScreenAction(Sender: TObject);
    procedure TerminalAction(Sender: TObject);
    procedure TerminalState(State: TConPtyState; const Problem: String; Code: DWORD);
    procedure TerminalInputRejected(const MessageText: String);
    procedure TerminalResizeRejected(const MessageText: String);
    function DispatchTerminalShortcut(Item: TMenuItem; var Key: Word; Shift: TShiftState): Boolean;
    procedure ConfigureTerminalAction(Sender: TObject);
    procedure StopTerminal;
    function TerminalDirectory(out PythonRootDir: String): String;
    procedure QuickOpenAction(Sender: TObject);
    procedure ShortcutsAction(Sender: TObject);
    procedure OptionsAction(Sender: TObject);
    procedure ApplySettings;
    function Profiles: TArray<TdevCompilerSet>;
    procedure ToolchainSetupAction(Sender: TObject);
    procedure CompilerSetsAction(Sender: TObject);
    procedure DebugNote(const S: String);
    procedure ApplyTheme;
    procedure ShowSpiderweb(Sender: TObject);
    procedure ThemeSpiderPart(Sender: TObject);
    procedure ShowSpiderSelector(Sender: TObject);
    procedure ShowFileInSpiderweb(Sender: TObject);
    procedure SelectSource(Sender: TObject);
    procedure CloseSpiderweb(Sender: TObject);
    procedure RevealSource;
    procedure FocusSource;
    procedure OpenSpiderSource(const Destination: TSpiderVisual);
    procedure StyleEditor(E: TEditor);
    procedure FormVisible(Sender: TObject; Form: TCustomForm);
    procedure ThemeShownForm(Data: PtrInt);
    procedure FormatAction(Sender: TObject);
    procedure ProfileChanged(Sender: TObject);
    procedure CreateMenus;
    procedure FileAction(Sender: TObject);
    procedure EditAction(Sender: TObject);
    procedure ThemeAction(Sender: TObject);
    procedure ExecuteActionClick(Sender: TObject);
    procedure RunPython(Id: Integer);
    procedure LogLines(Lines: TStrings);
    procedure LogLine(const S: String);
    procedure Finished(Code: DWORD; Cancelled: Boolean);
    function SaveEditor(E: TEditor; SaveAs: Boolean): Boolean;
    function ConfirmClose(E: TEditor): Boolean;
  public
    // Look for open files changed, deleted or renamed outside the IDE.
    procedure CheckDiskChanges;
    // Write breakpoints, watches and GDB history: the project's to its .layout sidecar,
    // single files' to the config folder (LclDebugState).
    procedure SaveDebugState;
    // Every open editor's layout and the project's open units (SaveEditorLayout, SaveProjectLayout).
    procedure SaveLayouts;
    // Opens Folder as the Python folder: its tree, entry point and project settings.
    procedure OpenPythonFolder(const Folder: String);
    // Applies completed background snapshots; True when tree nodes changed.
    function RefreshPythonFolder: Boolean;
    property PythonFolder: TPythonProject read PythonFolderValue;
    property PythonFolders: TObjectList read FPythonFolders;
    property Language: TLanguageActions read FLanguage;
    property Project: TDevProject read FProject;
    // Find/Replace settings of this session (Search Again uses them).
    property SearchSettings: TSearchSettings read FSearch write FSearch;
    // devcpp.ini of this session; the other configuration files sit next to it.
    property SettingsFile: String read FSettings;
    property Messages: TBuildMessages read FMessages;
    property Debugger: TDebugController read FDebug;
    property Git: TGitTab read FGit;
    // Remove units from the project and close their editors. Modified editors ask first;
    // Cancel (or a failed save) leaves every editor and the project unchanged.
    function RemoveProjectUnits(const Files: TArray<String>): Boolean;
    function Editor: TEditor;
    function FindEditor(const Path: String): TEditor;
    procedure OpenFile(const Path: String);
    procedure ReleaseSpiderweb;
    // One bounded step of the structural inventory capture that Spiderweb runs on
    // its timer. It reads existing IDE records only; tests drive it to a manifest.
    function CaptureSpiderStep(Input: TSpiderCapture; var Cursor: TSpiderCursor): Boolean;
    procedure WorkspaceFiles(Files, OpenFiles: TStrings);
    procedure SetFullScreen(Value: Boolean);
    property FullScreen: Boolean read FFullScreen;
    procedure SaveAssemblySyntax(UseATT: Boolean);
  end;

var
  MainForm: TMainForm;
  DiskPrompt: TDiskPrompt;
  SavePrompt: TSavePrompt;
  NewUnitPrompt: TNewUnitPrompt;
  NewUnitFile: TNewUnitFile;

implementation

{$R *.lfm}

uses AppLayout, LclToolchainSetup, Math, DapProtocol, PythonDebugRunner, PythonEnvironment, LclPythonFold, LclPythonOptions, LclCompilerSets, SynEdit, SynEditTypes, SynEditKeyCmds, LCLType, Version, CMakeSupport, LCLProc, FormatSupport, Recovery, LclProjectOptions, PackagesFrm,
  ProjectTypes, ProjectTemplates, LclNewProject, LclProjectUnits, StrUtils, LclDebugState, LclPrompt,
  ShellApi, LclCodeInsDlg, LclPalette, LclDarkPaint, LclWindowState, IniFiles, SpiderWorker, LspDocuments
  {$IFDEF SPIDER_MEMORY_AUDIT}, SpiderMemoryTrace{$ENDIF};

procedure TMainForm.CreateMenus;
var
  Group, M: TMenuItem;
  procedure Category(const S: String);
  begin
    Group := TMenuItem.Create(MainMenu);
    Group.Caption := S;
    MainMenu.Items.Add(Group);
  end;
  procedure Item(const S, Key: String; Id: Integer; Handler: TNotifyEvent);
  var M: TMenuItem;
  begin
    M := TMenuItem.Create(MainMenu);
    M.Caption := S;
    M.Tag := Id;
    M.OnClick := Handler;
    if Key <> '' then M.ShortCut := TextToShortCutRaw(Key);
    Group.Add(M);
    if Group.Caption='&Debug' then FDebugItems[Id] := M;
  end;
  procedure Track(var List: TArray<TMenuItem>);
  begin
    List := List + [Group.Items[Group.Count - 1]];
  end;
  // Keys without a name LCL parses (punctuation): the virtual key.
  procedure KeyItem(const S: String; VK: Word; Shift: TShiftState; Id: Integer; Handler: TNotifyEvent);
  begin
    Item(S, '', Id, Handler);
    Group.Items[Group.Count - 1].ShortCut := ShortCut(VK, Shift);
  end;
  function InsertCommand(const Caption: String; Id: Integer): TMenuItem;
  begin
    Result := TMenuItem.Create(FInsert);
    Result.Caption := Caption;
    Result.Tag := Id;
    Result.OnClick := InsertAction;
    FInsert.Add(Result);
  end;
  // Bookmarks 1..9: SynEdit's own keys, shown in the caption only.
  procedure Bookmarks(const S, Keys: String; Base: Integer);
  var Sub, M: TMenuItem; N: Integer;
  begin
    Sub := TMenuItem.Create(MainMenu);
    Sub.Caption := S;
    Group.Add(Sub);
    for N := 1 to 9 do begin
      M := TMenuItem.Create(MainMenu);
      M.Caption := Format('Bookmark &%d'#9'%s%d', [N, Keys, N]);
      M.Tag := Base + N;
      M.OnClick := EditAction;
      Sub.Add(M);
    end;
  end;
  procedure Button(const S: String; IconId: TLapisIcon; LeftPos, W, Id: Integer; Handler: TNotifyEvent);
  var B: TBitBtn;
  begin
    B := TBitBtn.Create(Self);
    B.Parent := CompilerBar;
    B.SetBounds(Scale96ToForm(LeftPos), Scale96ToForm(5), Scale96ToForm(W), Scale96ToForm(27));
    B.Images := FIcons;
    LabelButton(B, S, IconId);
    B.Tag := Id;
    B.OnClick := Handler;
    if IconId = liDebug then FDebugButton := B;
  end;
begin
  Menu := MainMenu;
  Category('&File');
  Item('&New Source File', 'Ctrl+N', 0, FileAction);
  Item('New Python File', '', 13, FileAction);
  Item('New Python Project...', '', 0, PythonProjectAction);
  Item('New &Project...', '', 6, FileAction);
  Item('&Open...', 'Ctrl+O', 1, FileAction);
  Item('Quick Open File...', 'Ctrl+P', 0, QuickOpenAction);
  Item('Open Folder...', '', 1, PythonProjectAction);
  FReopen := TMenuItem.Create(MainMenu);
  FReopen.Caption := '&Reopen';
  Group.Add(FReopen);
  Item('-', '', 0, nil);
  Item('&Save', 'Ctrl+S', 2, FileAction);
  Item('Save &As...', '', 3, FileAction);
  Item('Save A&ll', 'Ctrl+Shift+S', 8, FileAction);
  Item('-', '', 0, nil);
  Item('&Close', 'Ctrl+W', 4, FileAction);
  Item('Close All', 'Ctrl+Shift+W', 9, FileAction);
  Item('Close All Except This', '', 10, FileAction);
  Item('Close Project', '', 7, FileAction);
  Item('Close Folder', '', 2, PythonProjectAction);
  Item('-', '', 0, nil);
  Item('Open Containing Folder', 'Ctrl+B', 11, FileAction);
  Item('File Properties...', '', 0, FilePropertiesAction);
  Item('-', '', 0, nil);
  Item('E&xit', 'Alt+F4', 5, FileAction);
  Category('&Edit');
  FSourceOnly := [Group];
  Item('&Undo', 'Ctrl+Z', 0, EditAction);
  Item('&Redo', 'Ctrl+Y', 1, EditAction);
  Item('Cu&t', 'Ctrl+X', 2, EditAction);
  Item('&Copy', 'Ctrl+C', 3, EditAction);
  Item('&Paste', 'Ctrl+V', 4, EditAction);
  Item('Select &All', 'Ctrl+A', 5, EditAction);
  Item('-', '', 0, nil);
  KeyItem('Co&mment', VK_OEM_PERIOD, [ssCtrl], 10, EditAction);
  KeyItem('Uncomm&ent', VK_OEM_COMMA, [ssCtrl], 11, EditAction);
  KeyItem('To&ggle Comment', VK_OEM_2, [ssCtrl], 12, EditAction);
  KeyItem('Toggle &Inline Comment', VK_OEM_1, [ssCtrl], 13, EditAction);
  // Tab and Shift+Tab stay the editor's keys (they indent a selection there).
  Item('In&dent'#9'Tab', '', 14, EditAction);
  Item('Unin&dent'#9'Shift+Tab', '', 15, EditAction);
  Item('-', '', 0, nil);
  Item('De&lete Line', 'Ctrl+D', 16, EditAction);
  Item('D&uplicate Line', 'Ctrl+E', 17, EditAction);
  KeyItem('Move Selection U&p', VK_UP, [ssCtrl, ssShift], 18, EditAction);
  KeyItem('Move Selection Do&wn', VK_DOWN, [ssCtrl, ssShift], 19, EditAction);
  Item('-', '', 0, nil);
  FInsert := TMenuItem.Create(MainMenu);
  FInsert.Caption := 'I&nsert';
  Group.Add(FInsert);
  FInsertDate := InsertCommand('&Date/Time', 0);
  FInsertHeader := InsertCommand('&Comment Header', 1);
  FInsertConfig := InsertCommand('Code &Templates...', 2);
  Bookmarks('Toggle &Bookmark', 'Ctrl+Shift+', 100);
  Bookmarks('Goto Boo&kmark', 'Ctrl+', 200);
  Item('-', '', 0, nil);
  // SynEdit's own fold keys (Alt+Shift+1 folds every level, Alt+Shift+0 unfolds).
  Item('C&ollapse All', 'Alt+Shift+1', 6, EditAction);
  Item('U&ncollapse All', 'Alt+Shift+0', 7, EditAction);
  Item('Collapse Current &Block', 'Ctrl+Shift+-', 8, EditAction);
  Item('Uncollapse Current Bloc&k', 'Ctrl+Shift+=', 9, EditAction);
  Category('&Search');
  Item('&Find...', 'Ctrl+F', 0, SearchAction);
  Track(FSourceOnly);
  Item('&Replace...', 'Ctrl+R', 1, SearchAction);
  Track(FSourceOnly);
  Item('Search Again', 'F3', 2, SearchAction);
  Track(FSourceOnly);
  Item('Search Again Backwards', 'Shift+F3', 3, SearchAction);
  Track(FSourceOnly);
  Item('Find in Files...', 'Ctrl+Shift+F', 0, FFind.Execute);
  Item('Stop Search', '', 1, FFind.Execute);
  Item('Go to Line...', 'Ctrl+G', 0, GoLine);
  Track(FSourceOnly);
  Item('TODO and FIXME...', '', 0, TodoAction);
  Item('Goto Implementation', 'Shift+F12', 0, FLanguage.Execute);
  Track(FSourceOnly);
  Item('Goto Declaration', 'Ctrl+Shift+F12', 1, FLanguage.Execute);
  Track(FSourceOnly);
  Item('Code Completion', 'Ctrl+Space', 2, FLanguage.Execute);
  Track(FSourceOnly);
  Item('Signature Help', 'Ctrl+Shift+Space', 3, FLanguage.Execute);
  Track(FSourceOnly);
  Item('Find References', 'Shift+F6', 4, FLanguage.Execute);
  Track(FSourceOnly);
  Item('Rename Symbol...', 'Ctrl+Shift+R', 5, FLanguage.Execute);
  Track(FSourceOnly);
  Item('Diagnostics', '', 6, FLanguage.Execute);
  Item('Hover Information', 'Ctrl+Shift+H', 7, FLanguage.Execute);
  Track(FSourceOnly);
  KeyItem('Code Actions...', VK_OEM_PERIOD, [ssCtrl, ssShift], 12, FLanguage.Execute);
  Track(FSourceOnly);
  Item('Go to Symbol in File...', 'Ctrl+F12', 10, FLanguage.Execute);
  Track(FSourceOnly);
  Item('Go to Symbol in Workspace...', 'Ctrl+T', 11, FLanguage.Execute);
  Item('Navigate Back', 'Alt+Left', 8, FLanguage.Execute);
  Item('Navigate Forward', 'Alt+Right', 9, FLanguage.Execute);
  Category('&View');
  Item('&Spiderweb', '', 0, ShowSpiderweb);
  Item('Show File in Spiderweb', '', 0, ShowFileInSpiderweb);
  Item('&Full Screen', 'Shift+F11', 0, FullScreenAction);
  FFullItem := Group.Items[Group.Count - 1];
  Item('Integrated Terminal', '', 0, TerminalAction);
  KeyItem('Toggle Integrated Terminal', VK_OEM_3, [ssCtrl], 0, TerminalAction);
  FTerminalMenu := Group.Items[Group.Count - 1];
  Item('-', '', 0, nil);
  Item('Lapis++ Light', '', 0, ThemeAction);
  Item('Lapis++ Dark', '', 1, ThemeAction);
  Category('F&ormat');
  Item('Format Current File', 'Ctrl+Shift+I', 0, FormatAction);
  Track(FSourceOnly);
  Track(FCppOnly);
  Item('Format on Save', '', 1, FormatAction);
  FFormatOnSave := Group.Items[1];
  Item('Format Options...', '', 1, OptionsAction);
  Category('&Project');
  Item('&New Unit...', '', 4, ProjectAction);
  Item('&Add to Project...', '', 2, ProjectAction);
  Item('&Remove from Project...', '', 3, ProjectAction);
  Item('-', '', 0, nil);
  Item('Project Options...', 'Alt+P', 0, ProjectAction);
  Item('Packages...', '', 1, ProjectAction);
  Category('&Tools');
  Item('Environment Options...', '', 0, OptionsAction);
  Item('Editor Options...', '', 2, OptionsAction);
  Item('Keyboard Shortcuts...', '', 0, ShortcutsAction);
  Item('Python Interpreter...', '', 0, InterpreterAction);
  Item('Python Package Manager...', '', 0, PackageManagerAction);
  M := TMenuItem.Create(MainMenu);
  M.Caption := 'Terminal';
  Group.Add(M);
  Group := M;
  Item('Restart Terminal', '', 2, TerminalAction);
  Item('Terminate Terminal', '', 1, TerminalAction);
  Item('Configure Shell...', '', 0, ConfigureTerminalAction);
  Group := MainMenu.Items[MainMenu.Items.Count - 1];
  Item('Toolchain Setup...', '', 0, ToolchainSetupAction);
  Item('Compiler Options...', '', 0, CompilerSetsAction);
  FExternalMenu := TMenuItem.Create(MainMenu);
  FExternalMenu.Caption := 'External Tools';
  Group.Add(FExternalMenu);
  FExternalStop := TMenuItem.Create(FExternalMenu);
  FExternalStop.Caption := 'Stop External Tool';
  FExternalStop.OnClick := ExternalStopAction;
  FExternalStop.Enabled := False;
  M := TMenuItem.Create(FExternalMenu);
  M.Caption := 'Configure External Tools...';
  M.OnClick := ExternalConfigAction;
  FExternalMenu.Add(M);
  FExternalMenu.Add(FExternalStop);
  M := TMenuItem.Create(FExternalMenu);
  M.Caption := '-';
  FExternalMenu.Add(M);
  Category('E&xecute');
  Item('&Compile', 'F9', 1, ExecuteActionClick);
  FCompileItem := Group.Items[Group.Count - 1];
  Track(FCppOnly);
  Item('&Run', 'F10', 2, ExecuteActionClick);
  FRunItem := Group.Items[Group.Count - 1];
  Item('Compile && Run', 'F11', 3, ExecuteActionClick);
  FCompileRunItem := Group.Items[Group.Count - 1];
  Item('R&ebuild All', 'F12', 4, ExecuteActionClick);
  Track(FCppOnly);
  Item('&Syntax Check Current File', 'Ctrl+F9', 7, ExecuteActionClick);
  Track(FCppOnly);
  Item('C&lean', '', 8, ExecuteActionClick);
  Track(FCppOnly);
  Item('&Abort Compilation', 'Ctrl+F2', 5, ExecuteActionClick);
  Item('&Parameters...', '', 0, ParametersAction);
  Item('-', '', 0, nil);
  Item('Run Current Python File', 'Shift+F10', 9, ExecuteActionClick);
  Track(FPythonOnly);
  Item('Set Python Entry Point', '', 3, PythonProjectAction);
  Track(FPythonOnly);
  Category('&Debug');
  Item('Start Debugging', 'F5', 0, DebugAction);
  Item('Toggle Breakpoint', 'F4', 1, DebugAction);
  Track(FSourceOnly);
  Item('Stop Debugging', 'Shift+F5', 2, DebugAction);
  Item('Continue', 'F6', 3, DebugAction);
  Item('Next Line', 'F7', 4, DebugAction);
  Item('Step Into', 'F8', 5, DebugAction);
  Item('Step Out', 'Shift+F8', 6, DebugAction);
  Item('Run to Cursor', 'Shift+F4', 7, DebugAction);
  Track(FSourceOnly);
  Item('Evaluate...', 'Ctrl+F5', 8, DebugAction);
  Item('Add Watch...', '', 9, DebugAction);
  Item('Remove Watch', '', 10, DebugAction);
  Item('CPU Information', '', 11, DebugAction);
  Item('Next Instruction', '', 12, DebugAction);
  Item('Step Instruction', '', 13, DebugAction);
  Item('GDB Command', 'Ctrl+L', 14, DebugAction);
  Item('Pause Python', '', 15, DebugAction);
  Item('Break on Raised Exceptions', '', 16, DebugAction);
  Item('Debug Current Python File', 'Ctrl+Shift+F5', 17, DebugAction);
  Category('&Window');
  Item('&Next', 'Ctrl+Tab', 0, WindowAction);
  Item('&Previous', 'Ctrl+Shift+Tab', 1, WindowAction);
  Item('&Swap Header/Source', 'Ctrl+Q', 2, WindowAction);
  Category('&Git');
  Item('Initialize Repository...', '', 21, FGit.Execute);
  Item('Refresh', '', 0, FGit.Execute);
  Item('Stage', '', 1, FGit.Execute);
  Item('Unstage', '', 2, FGit.Execute);
  Item('Diff', '', 3, FGit.Execute);
  Item('Discard...', '', 4, FGit.Execute);
  Item('Commit', '', 5, FGit.Execute);
  Item('History', '', 6, FGit.Execute);
  Item('Branches', '', 7, FGit.Execute);
  Item('New Branch...', '', 8, FGit.Execute);
  Item('Switch Branch...', '', 9, FGit.Execute);
  Item('Delete Branch...', '', 10, FGit.Execute);
  Item('Merge...', '', 11, FGit.Execute);
  Item('Remotes', '', 12, FGit.Execute);
  Item('Stashes', '', 13, FGit.Execute);
  Item('Stash Changes...', '', 14, FGit.Execute);
  Item('Show Stash...', '', 15, FGit.Execute);
  Item('Apply Stash...', '', 16, FGit.Execute);
  Item('Drop Stash...', '', 17, FGit.Execute);
  Item('Fetch...', '', 18, FGit.Execute);
  Item('Pull...', '', 19, FGit.Execute);
  Item('Push...', '', 20, FGit.Execute);
  Category('&Help');
  Item('&About...', '', 0, AboutAction);
  FEditorPopup := TPopupMenu.Create(Self);
  FEditorPopup.OnPopup := EditorPopupShow;
  Button('Open', liOpen, 6, 78, 1, FileAction);
  Button('Save', liSave, 90, 78, 2, FileAction);
  Button('Compile', liCompile, 174, 98, 1, ExecuteActionClick);
  Button('Run', liRun, 278, 72, 2, ExecuteActionClick);
  Button('Debug', liDebug, 356, 114, 0, DebugAction);
  cmbCompilers.Left := Scale96ToForm(476);
  LanguageStatus.Left := cmbCompilers.Left + cmbCompilers.Width + Scale96ToForm(16);
  Self.Menu := MainMenu;
end;

const
  TreeMenu: array[0..6] of String = ('&Add to Project...', '&Remove from Project...', '-', '&New Folder...',
    'Re&name Folder...', 'Remove &Folder', '&Move to Folder...');
  ShortcutSettings = 'shortcuts.ini';
  TemplateSettings = 'codeinsertion.ini';

procedure CheckMenuSettingsPath(const Path: String);
var Attr, Error: DWORD;
begin
  Attr := GetFileAttributesW(PWideChar(UTF8Decode(Path)));
  if Attr = INVALID_FILE_ATTRIBUTES then begin
    Error := GetLastError;
    if (Error <> ERROR_FILE_NOT_FOUND) and (Error <> ERROR_PATH_NOT_FOUND) then RaiseLastOSError(Error);
  end else if (Attr and FILE_ATTRIBUTE_DIRECTORY) <> 0 then
    raise EInOutError.Create('The settings path is a folder.');
end;

function MenuSettingsLoadError(const Name, Path, Detail: String): String;
begin
  Result := 'Could not load ' + Name + '. Check "' + Path + '" and restart Lapis++ before saving. ' + Detail;
end;

procedure TMainForm.FormCreate(Sender: TObject);
var
  Tools, MenuSettings: String;
  FirstLaunch: Boolean;
  Ini: TMemIniFile;
  I: Integer;
  procedure Detect(const SubDir: String; Clang: Boolean);
  var Profile: TdevCompilerSet;
  begin
    if not DirectoryExists(Tools + SubDir + '\bin') then Exit;
    try
      Profile := TdevCompilerSet.Create(Tools + SubDir + '\bin', Clang);
      cmbCompilers.Items.AddObject(Profile.Name, Profile);
    except
      on E: Exception do LogLine(E.Message);
    end;
  end;
begin
  Caption := LAPIS + ' ' + LAPIS_VERSION;
  FUnitNodes := TFPList.Create;
  FDiskTimer := TTimer.Create(Self);
  FDiskTimer.Interval := 1000;
  FDiskTimer.OnTimer := DiskTimer;
  Application.AddOnActivateHandler(DiskTimer);
  FFolderNodes := TStringList.Create;
  FPythonFolders := TObjectList.Create(True);
  ProjectView.OnKeyDown := ProjectViewKeyDown;
  ProjectView.PopupMenu := TPopupMenu.Create(Self);
  for I := 0 to 6 do begin
    ProjectView.PopupMenu.Items.Add(TMenuItem.Create(ProjectView.PopupMenu));
    with ProjectView.PopupMenu.Items[I] do begin
      Caption := TreeMenu[I];
      Tag := I;
      if I <> 2 then OnClick := FolderAction;
    end;
  end;
  Tools := ToolchainDirectory;
  FMessages := TBuildMessages.Create(MessageControl);
  FBuild := TBuild.Create(Tools, LogLine, Finished);
  FBuild.OnLines := LogLines;
  Detect('winlibs-gcc', False);
  Detect('llvm-mingw', True);
  RecoveryConfig := SettingsDirectory;
  FSettings := IncludeTrailingPathDelimiter(RecoveryConfig) + 'devcpp.ini';
  FirstLaunch := not FileExists(FSettings);
  FPrefs.Read(FSettings);
  try RestoreToolchains(cmbCompilers.Items, FSettings);
  except on E: Exception do LogLine(E.Message) end;
  if FirstLaunch then
    try
      FPrefs.Save(FSettings);
    except
      on E: Exception do
        raise Exception.Create('Cannot create ' + FSettings + '. Extract to a writable folder or use -c to choose one.' +
          LineEnding + E.Message);
    end;
  Ini := TMemIniFile.Create(FSettings);
  try
    FTerminalShell := Ini.ReadString('Terminal', 'Shell', '');
    FTerminalUsePython := Ini.ReadBool('Terminal', 'UsePythonEnvironment', True);
  finally Ini.Free end;
  FTerminalSheet := TTabSheet.Create(MessageControl);
  FTerminalSheet.PageControl := MessageControl;
  FTerminalSheet.Caption := 'Terminal';
  FTerminalSheet.TabVisible := False;
  FTerminal := TTerminalControl.Create(FTerminalSheet);
  FTerminal.Parent := FTerminalSheet;
  FTerminal.Align := alClient;
  FTerminal.OnState := TerminalState;
  FTerminal.OnInputRejected := TerminalInputRejected;
  FTerminal.OnResizeRejected := TerminalResizeRejected;
  KeyPreview := True;
  OnKeyDown := FormKeyDown;
  FTerminal.SetTheme(RGBToColor(30, 30, 30), RGBToColor(220, 220, 220));
  FSearch.MatchCase := FPrefs.FindCase;
  FSearch.WholeWord := FPrefs.FindWords;
  FSearch.Prompt := FPrefs.FindPrompt;
  FSearch.Backward := FPrefs.FindBackward;
  FSearch.EntireScope := FPrefs.FindEntire;
  Screen.AddHandlerFormVisibleChanged(FormVisible);
  cmbCompilers.ItemIndex := ResolveCompiler(cmbCompilers.Items, FPrefs.ProfileKey, FPrefs.Profile);
  // Migrate positional preferences in memory. Keep a missing key so a moved
  // compiler becomes active again if its original folder returns.
  if (FPrefs.ProfileKey = '') and (cmbCompilers.ItemIndex >= 0) then begin
    FPrefs.Profile := cmbCompilers.ItemIndex;
    FPrefs.ProfileKey := TdevCompilerSet(cmbCompilers.Items.Objects[FPrefs.Profile]).Key;
  end;
  FLanguage := TLanguageActions.Create(Tools, nil);
  ProfileChanged(Self);
  cmbCompilers.OnChange := ProfileChanged;
  FFind := TFindFiles.Create;
  FFindHistory := TStringList.Create;
  FReplaceHistory := TStringList.Create;
  FDebug := TDebugController.Create(LeftPageControl, MessageControl);
  FDebug.UseATTSyntax := FPrefs.UseATTSyntax;
  FDebug.OnNote := DebugNote;
  FPythonDebug := TPythonDebugger.Create(MessageControl,ExtractFileDir(FSettings));
  FGit := TGitTab.Create(LeftPageControl, MessageControl);
  FExternalRunner := TExternalRunner.Create(ExternalOutput, ExternalDone);
  try
    LoadExternalTools(ExtractFilePath(FSettings) + 'external-tools.json', FExternalTools);
  except
    on E: Exception do begin
      FExternalTools := nil;
      FExternalUnread := True;
      LogLine('Could not load external tools. ' + E.Message);
    end;
  end;
  FIcons := TLapisIcons.Create(Self);
  FIcons.ApplyTheme(FPrefs.InterfaceStyle = 10);
  ProjectView.Images := FIcons;
  LeftPageControl.Images := FIcons;
  LeftProjectSheet.ImageIndex := Ord(liProject);
  CreateMenus;
  FShortcuts := TShortcutManager.Create(MainMenu);
  MenuSettings := ExtractFilePath(FSettings) + ShortcutSettings;
  try
    CheckMenuSettingsPath(MenuSettings);
    FShortcuts.Load(MenuSettings);
  except
    on E: Exception do begin
      FShortcutsLoadError := MenuSettingsLoadError('keyboard shortcuts', MenuSettings, E.Message);
      LogLine(FShortcutsLoadError);
    end;
  end;
  RebuildExternalMenu;
  FRecent := TRecentFiles.Create;
  LoadReopen;
  FTemplates := TCodeTemplates.Create;
  MenuSettings := ExtractFilePath(FSettings) + TemplateSettings;
  try
    CheckMenuSettingsPath(MenuSettings);
    FTemplates.Load(MenuSettings);
  except
    on E: Exception do begin
      FTemplates.Defaults;
      FTemplatesLoadError := MenuSettingsLoadError('code templates', MenuSettings, E.Message);
      LogLine(FTemplatesLoadError);
    end;
  end;
  RebuildInsert;
  RestoreWindowState;
  AllowDropFiles := True;
  OnDropFiles := DropFiles;
  Statusbar.Top := ClientHeight;
  ApplySettings;
  OnShow := FirstShow;
  I := 1;
  while I <= ParamCount do begin
    if ParamStr(I) = '-c' then Inc(I)
    else if FileExists(ParamStr(I)) then OpenFile(ParamStr(I));
    Inc(I);
  end;
  if Editor = nil then OpenFile('');
  cmbCompilers.AccessibleName := 'Active compiler';
  if cmbCompilers.ItemIndex < 0 then
    Statusbar.SimpleText := 'No active C/C++ compiler. Select one or open Tools > Toolchain Setup.'
  else if not SameText(FPrefs.ProfileKey, FLanguage.Profile.Key) then
    Statusbar.SimpleText := 'Saved compiler unavailable. Using ' + cmbCompilers.Text + '. See Tools > Toolchain Setup.'
  else if FirstLaunch then
    Statusbar.SimpleText := 'Using ' + cmbCompilers.Text + '. Check compilers, debugging and Python in Tools > Toolchain Setup.';
end;

procedure TMainForm.DebugNote(const S: String);
begin
  if FDebugNotes <> '' then FDebugNotes := FDebugNotes + ' ';
  FDebugNotes := FDebugNotes + S;
  Statusbar.SimpleText := S;
end;

function TMainForm.Profiles: TArray<TdevCompilerSet>;
var I: Integer;
begin
  SetLength(Result, cmbCompilers.Items.Count);
  for I := 0 to High(Result) do Result[I] := TdevCompilerSet(cmbCompilers.Items.Objects[I]);
end;

procedure TMainForm.ToolchainSetupAction(Sender: TObject);
var Root: String; Retired: TdevCompilerSet;
begin
  if (FBuild.Stage <> bsIdle) or FDebug.Running or FPythonDebug.Active then begin
    Statusbar.SimpleText := 'Wait until building and debugging finish.';
    Exit;
  end;
  Root := '';
  if Assigned(Editor) and Editor.IsPython and (Editor.FileName <> '') then
    Root := PythonRoot(Editor.FileName)
  else if ActivePython <> nil then Root := ActivePython.Project.Root;
  try
    if ShowToolchainSetup(Self, cmbCompilers, FSettings, Root, FPrefs, Retired) then begin
      // Refresh language sessions while their previous profile is still alive.
      try ProfileChanged(Self) finally Retired.Free end;
      if cmbCompilers.ItemIndex >= 0 then Statusbar.SimpleText := 'Selected ' + cmbCompilers.Text + '.'
      else Statusbar.SimpleText := 'No active compiler. Select one or open Tools > Toolchain Setup.';
    end;
  except
    on E: Exception do MessageDlg('Toolchain setup failed. ' + E.Message, mtError, [mbOK], 0);
  end;
end;

procedure TMainForm.CompilerSetsAction(Sender: TObject);
var D: TCompilerSetsDialog;
begin
  if cmbCompilers.ItemIndex < 0 then begin
    ToolchainSetupAction(Sender);
    Exit;
  end;
  if FBuild.Stage <> bsIdle then begin
    Statusbar.SimpleText := 'Wait for the current task to finish.';
    Exit;
  end;
  D := TCompilerSetsDialog.Create(Self);
  try
    try
      if D.Edit(Profiles, cmbCompilers.ItemIndex, FSettings) then begin
        FLanguage.SettingsChanged;
        Statusbar.SimpleText := 'Compiler options saved.';
      end;
    except
      on E: Exception do MessageDlg('Could not save the compiler options. ' + E.Message, mtError, [mbOK], 0);
    end;
  finally D.Free end;
end;

procedure TMainForm.ApplySettings;
var I: Integer; Problems: TStringList;
begin
  FBuild.CaptureOutput := FPrefs.CaptureOutput;
  FBuild.ConsolePause := FPrefs.ConsolePause;
  FBuild.UseCMake := FPrefs.UseCMake;
  FBuild.CMakePath := FPrefs.CMakePath;
  FBuild.VcpkgPath := FPrefs.VcpkgPath;
  FFormatOnSave.Checked := FPrefs.FormatOnSave;
  for I := 0 to cmbCompilers.Items.Count - 1 do begin
    TdevCompilerSet(cmbCompilers.Items.Objects[I]).AddCompiler := FPrefs.AddCompiler;
    TdevCompilerSet(cmbCompilers.Items.Objects[I]).AddLinker := FPrefs.AddLinker;
  end;
  // Tools > Compiler Options: each set's directories, programs and extra commands.
  Problems := TStringList.Create;
  try
    LoadCompilerSets(FSettings, Profiles, Problems);
    for I := 0 to Problems.Count - 1 do LogLine(Problems[I]);
  finally Problems.Free end;
  DefaultFormatStyle := FPrefs.Command;
  FLanguage.ConfigurePython(FPrefs.UsePyright, FPrefs.NodePath, FPrefs.PyrightPath);
  FLanguage.Configure(FPrefs.UseClangd, FPrefs.UseCMake, FPrefs.ClangdIndex, FPrefs.ClangdPath);
  ApplyTheme;
  if FSpiderPane <> nil then FSpiderPane.InventoryChanged;
  if Assigned(EditorRecovery) then EditorRecovery.SetInterval(FPrefs.Recovery)
  else if FPrefs.Recovery > 0 then EditorRecovery := TRecovery.Create(FPrefs.Recovery);
end;

procedure TMainForm.ProjectAction(Sender: TObject);
var D: TProjectDialog; I: Integer;
begin
  if not Assigned(FProject) then begin
    Statusbar.SimpleText := 'Open a .dev project first.';
    Exit;
  end;
  if (FBuild.Stage <> bsIdle) or FDebug.Running then begin
    Statusbar.SimpleText := 'Wait until building and debugging finish.';
    Exit;
  end;
  if TComponent(Sender).Tag in [2, 3] then begin
    ChangeProjectUnits(TComponent(Sender).Tag = 2);
    Exit;
  end;
  if TComponent(Sender).Tag = 4 then begin
    NewProjectUnit;
    Exit;
  end;
  I := cmbCompilers.ItemIndex;
  if I < 0 then begin ToolchainSetupAction(Sender); Exit end;
  if TComponent(Sender).Tag = 1 then begin
    if ShowPackageManager(FProject, TdevCompilerSet(cmbCompilers.Items.Objects[I]), FBuild.VcpkgRoot) then
      FLanguage.SettingsChanged(FProject.Root);
    Exit;
  end;
  D := TProjectDialog.CreateFor(FProject, TdevCompilerSet(cmbCompilers.Items.Objects[I]));
  try
    if D.ShowModal = mrOK then Statusbar.SimpleText := 'Project options saved. Compile to refresh the database.';
  finally D.Free end;
end;

procedure TMainForm.NewProjectUnit;
var N: Integer; Ext, Suggested, Path: String;
begin
  if not Assigned(FProject) then Exit;
  if (FBuild.Stage <> bsIdle) or FDebug.Running then begin
    Statusbar.SimpleText := 'Wait until building and debugging finish.';
    Exit;
  end;
  if FProject.Options.useGPP then Ext := '.cpp' else Ext := '.c';
  N := 1;
  repeat
    Suggested := IncludeTrailingPathDelimiter(FProject.Root) + 'untitled' + IntToStr(N) + Ext;
    Inc(N);
  until not FileExists(Suggested) and not FProject.HasFile(Suggested);
  Path := NewUnitFile(Suggested);
  if Path = '' then Exit;
  Path := ExpandFileName(Path);
  if FProject.HasFile(Path) then begin
    OpenFile(Path);
    Statusbar.SimpleText := ExtractFileName(Path) + ' is already in the project.';
    Exit;
  end;
  // A file that exists is added as it is; a new one starts empty, as Delphi's new unit.
  if not FileExists(Path) then begin
    ForceDirectories(ExtractFileDir(Path));
    with TFileStream.Create(Path, fmCreate) do Free;
  end;
  FProject.AddUnits([Path], SelectedFolder);
  FLanguage.SettingsChanged(FProject.Root);
  RefreshTree;
  OpenFile(Path);
  Statusbar.SimpleText := 'Added ' + ExtractFileName(Path) + ' to the project.';
end;

function AskAddToProject: Boolean;
begin
  Result := MessageDlg('Add new file to the current project?', mtConfirmation, [mbYes, mbNo], 0) = mrYes;
end;

function AskNewUnitFile(const Suggested: String): String;
begin
  Result := '';
  with TSaveDialog.Create(nil) do try
    Title := 'New Unit';
    Filter := 'C/C++ files (*.c;*.cpp;*.cc;*.cxx;*.h;*.hpp;*.hh;*.hxx)|*.c;*.cpp;*.cc;*.cxx;*.h;*.hpp;*.hh;*.hxx|All files (*.*)|*.*';
    InitialDir := ExtractFileDir(Suggested);
    FileName := ExtractFileName(Suggested);
    DefaultExt := Copy(ExtractFileExt(Suggested), 2, MaxInt);
    Options := Options + [ofPathMustExist];
    if Execute then Result := FileName;
  finally Free end;
end;

// Project > Add to Project and Remove from Project (actProjectAdd/RemoveExecute).
// Unlike the Delphi IDE, removing a unit keeps its editor and unsaved changes open.
procedure TMainForm.ChangeProjectUnits(Add: Boolean);
var
  D: TOpenDialog;
  Files, Names: TArray<String>;
  Chosen: TArray<Integer>;
  I: Integer;
begin
  Files := nil;
  if Add then begin
    D := TOpenDialog.Create(Self);
    try
      D.Title := 'Add to Project';
      D.Filter := 'C/C++ files (*.c;*.cpp;*.cc;*.cxx;*.h;*.hpp;*.hh;*.hxx)|*.c;*.cpp;*.cc;*.cxx;*.h;*.hpp;*.hh;*.hxx|All files (*.*)|*.*';
      D.InitialDir := FProject.Root;
      D.Options := D.Options + [ofAllowMultiSelect, ofFileMustExist, ofPathMustExist];
      if not D.Execute then Exit;
      for I := 0 to D.Files.Count - 1 do Files := Files + [D.Files[I]];
    finally D.Free end;
    FProject.AddUnits(Files, SelectedFolder);
    Statusbar.SimpleText := Format('Added %d file(s) to the project.', [Length(Files)]);
  end else begin
    Names := nil;
    for I := 0 to High(FProject.UnitFiles) do
      Names := Names + [ExtractRelativePath(IncludeTrailingPathDelimiter(FProject.Root), FProject.UnitFiles[I])];
    Chosen := ChooseUnitsToRemove(Names);
    if Length(Chosen) = 0 then Exit;
    if Length(Chosen) >= Length(Names) then raise Exception.Create('A project needs at least one unit.');
    for I := 0 to High(Chosen) do Files := Files + [FProject.UnitFiles[Chosen[I]]];
    if not RemoveProjectUnits(Files) then Exit;
  end;
  FLanguage.SettingsChanged(FProject.Root);
  RefreshTree;
end;

function TMainForm.RemoveProjectUnits(const Files: TArray<String>): Boolean;
var Editors: array of TEditor; E: TEditor; F: String;
  function Listed(X: TEditor): Boolean;
  var Y: TEditor;
  begin
    for Y in Editors do if Y = X then Exit(True);
    Result := False;
  end;
begin
  Result := False;
  Editors := nil;
  for F in Files do begin
    E := FindEditor(F);
    if Assigned(E) and not Listed(E) then Editors := Editors + [E];
  end;
  for E in Editors do
    if not ConfirmClose(E) then begin
      Statusbar.SimpleText := 'Remove from Project cancelled.';
      Exit;
    end;
  SaveDebugState;
  for F in Files do FProject.RemoveUnit(F);
  for E in Editors do begin
    E.Text.Modified := False; // already saved or discarded by the user above
    CloseEditor(E);
  end;
  Statusbar.SimpleText := Format('Removed %d file(s) from the project.', [Length(Files)]);
  Result := True;
  FLanguage.SettingsChanged(FProject.Root);
  RefreshTree;
  EditorPageChanged(Self);
end;
// The virtual folder of the selected tree node (or of the selected unit), '' for the root.
function TMainForm.SelectedFolder: String;
var Node: TTreeNode; I: Integer;
begin
  Result := '';
  Node := ProjectView.Selected;
  if Node = nil then Exit;
  if FUnitNodes.IndexOf(Node) >= 0 then Node := Node.Parent;
  if Node = nil then Exit;
  I := FFolderNodes.IndexOfObject(Node);
  if I >= 0 then Result := FFolderNodes[I];
end;

// Project tree menu: TMainForm.actProjectNewFolder/RenameFolder/RemoveFolder and moving a
// unit between folders (the Delphi IDE did that by dragging).
procedure TMainForm.FolderAction(Sender: TObject);
var
  Tag, I, J: Integer;
  Folder, Name, NewPath: String;
  Folders: TStringList;
  Units: TArray<TUnitInfo>;
  Names: TArray<String>;

  function ValidName(const S: String): String;
  begin
    Result := Trim(S);
    if (Result = '') or (Pos('/', Result) > 0) or (Pos('\', Result) > 0) or (Pos(',', Result) > 0) or
       (Pos('"', Result) > 0) then
      raise Exception.Create('Enter a folder name without slashes, commas or quotes.');
  end;
begin
  if not Assigned(FProject) then begin
    Statusbar.SimpleText := 'Open a .dev project first.';
    Exit;
  end;
  Tag := TComponent(Sender).Tag;
  if (FBuild.Stage <> bsIdle) or FDebug.Running then begin
    Statusbar.SimpleText := 'Wait until building and debugging finish.';
    Exit;
  end;
  if Tag in [0, 1] then begin
    ChangeProjectUnits(Tag = 0);
    Exit;
  end;
  Folder := SelectedFolder;
  Folders := TStringList.Create;
  try
    Folders.Assign(FProject.Folders);
    Units := FProject.Units;
    case Tag of
      3: begin
        Name := '';
        if not InputQuery('New Folder', 'Folder name:', Name) then Exit;
        Name := ValidName(Name);
        if Folder <> '' then Name := Folder + '/' + Name;
        if Folders.IndexOf(Name) >= 0 then raise Exception.Create('The folder already exists.');
        Folders.Add(Name);
      end;
      4: begin
        if Folder = '' then raise Exception.Create('Select a folder to rename.');
        Name := Copy(Folder, LastDelimiter('/', Folder) + 1, MaxInt);
        if not InputQuery('Rename Folder', 'Folder name:', Name) then Exit;
        NewPath := Copy(Folder, 1, LastDelimiter('/', Folder)) + ValidName(Name);
        RenameVirtualFolder(Folders, Units, Folder, NewPath);

      end;
      5: begin
        if Folder = '' then raise Exception.Create('Select a folder to remove.');
        RemoveVirtualFolder(Folders, Units, Folder);

      end;
      6: begin
        I := FUnitNodes.IndexOf(ProjectView.Selected);
        if I < 0 then raise Exception.Create('Select a project file to move.');
        Names := nil;
        for Name in Folders do Names := Names + [Name];
        J := ChooseFolder('Move to Folder', Names, Folders.IndexOf(Units[I].Folder));
        if J = -2 then Exit;
        if J = -1 then Units[I].Folder := '' else Units[I].Folder := Folders[J];
      end;
    end;
    FProject.SaveFolders(Folders, Units);
  finally Folders.Free end;
  RefreshTree;
end;
// Execute > Parameters (actExecParamsExecute): arguments for the open project, or for
// single files for this session; the host application only for DLL projects.
procedure TMainForm.ParametersAction(Sender: TObject);
var Args, Host: String; Settings: TPythonSettings;
begin
  if Assigned(Editor) and Editor.IsPython then begin
    if Editor.FileName = '' then begin
      Statusbar.SimpleText := 'Save the Python file first. Run parameters belong to its folder.';
      Exit;
    end;
    Settings.Load(ExtractFileDir(FSettings), PythonRoot(Editor.FileName));
    if EditPythonRun(Settings) then Statusbar.SimpleText := 'Python run parameters saved for ' + Settings.Root;
    Exit;
  end;
  if Assigned(FProject) then begin
    Args := FProject.Options.CmdLineArgs;
    Host := FProject.Options.HostApplication;
    if not EditRunParameters(Args, Host, FProject.Options.typ = dptDyn) then Exit;
    FProject.SaveRunSettings(Args, Host);
  end else begin
    Args := FBuild.RunParams;
    Host := '';
    if not EditRunParameters(Args, Host, False) then Exit;
    FBuild.RunParams := Args;
  end;
  Statusbar.SimpleText := 'Parameters saved.';
end;
procedure TMainForm.InterpreterAction(Sender: TObject);
var Settings: TPythonSettings; Version, Hint: String; P: TPythonFolder;
begin
  if Assigned(Editor) and Editor.IsPython and (Editor.FileName <> '') then
    Settings.Load(ExtractFileDir(FSettings), PythonRoot(Editor.FileName))
  else if ActivePython <> nil then Settings.Load(ExtractFileDir(FSettings), ActivePython.Project.Root)
  else begin
    Statusbar.SimpleText := 'Open a Python folder or save a Python file first.';
    Exit;
  end;
  P := PythonOwner(Settings.Root);
  if (P <> nil) and SameFileName(P.Project.Root, Settings.Root) then Hint := P.Project.Hint else Hint := '';
  if ChooseInterpreter(Settings, Version, Hint) then begin
    FLanguage.PythonChanged(Settings.Root);
    UpdateLanguageCommands;
    Statusbar.SimpleText := Version + '  ' + Settings.Executable;
  end;
end;

procedure TMainForm.PackageChanged(const Root: String);
begin
  // Rebind only Pyright sessions belonging to the mutated environment's project.
  FLanguage.PythonChanged(Root);
end;

procedure TMainForm.PackageManagerAction(Sender: TObject);
var Roots: TStringList; I: Integer; P: TPythonFolder; Initial: String; D: TPythonPackageDialog;
begin
  Roots := TStringList.Create;
  try
    Roots.CaseSensitive := False;
    for I := 0 to FPythonFolders.Count - 1 do begin
      P := TPythonFolder(FPythonFolders[I]);
      if Roots.IndexOf(P.Project.Root) < 0 then Roots.Add(P.Project.Root);
    end;
    Initial := '';
    if Assigned(Editor) and Editor.IsPython and (Editor.FileName <> '') then Initial := PythonRoot(Editor.FileName);
    if (Initial = '') and (ActivePython <> nil) then Initial := ActivePython.Project.Root;
    if (Initial <> '') and (Roots.IndexOf(Initial) < 0) then Roots.Add(Initial);
    D := TPythonPackageDialog.CreateFor(ExtractFileDir(FSettings), Roots, Initial, PackageChanged);
    try D.ShowModal finally D.Free end;
  finally Roots.Free end;
end;

procedure TMainForm.TodoAction(Sender: TObject);
var Files, OpenFiles: TStringList; Sources: TArray<TTodoSource>; Editors: TArray<TEditor>;
  N, I: Integer; Path: String; Python: Boolean; E: TEditor; D: TTodoDialog; Hit: TTodoHit;
  procedure Add(const Name: String; IsPython: Boolean; Ed: TEditor);
  begin
    Sources[N].Path := Name;
    Sources[N].DisplayName := Name;
    Sources[N].Python := IsPython;
    Editors[N] := Ed;
    if Ed <> nil then begin
      Sources[N].HasText := True;
      Sources[N].Text := Ed.Text.Text;
      if Name = '' then Sources[N].DisplayName := Ed.Caption;
    end;
    Inc(N);
  end;
begin
  Files := TStringList.Create;
  OpenFiles := TStringList.Create;
  try
    WorkspaceFiles(Files, OpenFiles);
    SetLength(Sources, Files.Count + EditorPageControlLeft.PageCount);
    SetLength(Editors, Length(Sources));
    N := 0;
    for Path in Files do
      if TodoSourceType(Path, Python) then Add(Path, Python, FindEditor(Path));
    for I := 0 to EditorPageControlLeft.PageCount - 1 do begin
      E := TEditor(EditorPageControlLeft.Pages[I]);
      if E.FileName = '' then Add('', E.IsPython, E);
    end;
    SetLength(Sources, N);
    SetLength(Editors, N);
    D := TTodoDialog.CreateFor(Sources);
    try
      if (D.ShowModal <> mrOk) or not D.Selected(Hit) then Exit;
      I := Hit.SourceIndex;
      if (I < 0) or (I >= N) then Exit;
      E := Editors[I];
      if E <> nil then begin
        RevealSource;
        EditorPageControlLeft.ActivePage := E;
        EditorPageChanged(Self);
      end else if FileExists(Sources[I].Path) then OpenFile(Sources[I].Path)
      else begin
        Statusbar.SimpleText := 'The file no longer exists: ' + Sources[I].Path;
        Exit;
      end;
      if Assigned(Editor) then Editor.SetLspCaret(Hit.Line - 1, 0);
    finally D.Free end;
  finally OpenFiles.Free; Files.Free end;
end;

procedure TMainForm.FilePropertiesAction(Sender: TObject);
begin
  if Editor = nil then begin
    Statusbar.SimpleText := 'Open a file to view its properties.';
    Exit;
  end;
  ShowFileProperties(Editor);
end;

procedure TMainForm.RebuildExternalMenu;
var I: Integer; M: TMenuItem;
begin
  while FExternalMenu.Count > 3 do FExternalMenu.Items[3].Free;
  for I := 0 to High(FExternalTools) do begin
    M := TMenuItem.Create(FExternalMenu);
    M.Caption := StringReplace(FExternalTools[I].Name, '&', '&&', [rfReplaceAll]);
    M.Tag := I;
    M.OnClick := ExternalRunAction;
    FExternalMenu.Add(M);
  end;
end;

procedure TMainForm.ExternalConfigAction(Sender: TObject);
var D: TExternalToolsDialog; Tools: TExternalTools; FileName, Kept: String;
begin
  FileName := ExtractFilePath(FSettings) + 'external-tools.json';
  if FExternalUnread then
    try
      LoadExternalTools(FileName, Tools);
      FExternalTools := Tools;
      FExternalUnread := False;
      RebuildExternalMenu;
    except
      on E: Exception do LogLine('Could not load external tools. ' + E.Message);
    end;
  D := TExternalToolsDialog.CreateFor(FExternalTools);
  try
    if not D.Edit(Tools) then Exit;
    try
      Kept := SaveExternalTools(FileName, Tools, FExternalUnread);
      if Kept <> '' then LogLine('The external tools file that could not be read was kept as ' + Kept);
      FExternalUnread := False;
      FExternalTools := Tools;
      RebuildExternalMenu;
    except
      on E: Exception do MessageDlg('Could not save external tools. ' + E.Message, mtError, [mbOK], 0);
    end;
  finally D.Free end;
end;

procedure TMainForm.ExternalRunAction(Sender: TObject);
var I: Integer; Context: TToolContext; P: TPythonFolder;
begin
  I := TComponent(Sender).Tag;
  if (I < 0) or (I >= Length(FExternalTools)) then Exit;
  Context := Default(TToolContext);
  if Assigned(Editor) then Context.FileName := Editor.FileName;
  if Assigned(FProject) and FProject.HasFile(Context.FileName) then Context.ProjectDir := FProject.Root
  else begin
    P := ActivePython;
    if P <> nil then Context.ProjectDir := P.Project.Root
    else if Assigned(FProject) then Context.ProjectDir := FProject.Root;
  end;
  Context.WorkspaceDir := Context.ProjectDir;
  try
    FExternalRunner.Start(FExternalTools[I], Context);
    FExternalStop.Enabled := True;
    Statusbar.SimpleText := 'Running ' + FExternalTools[I].Name;
    LogOutput.Lines.Add(Statusbar.SimpleText);
    MessageControl.ActivePage := LogSheet;
  except
    on E: Exception do begin
      Statusbar.SimpleText := E.Message;
      MessageDlg(E.Message, mtWarning, [mbOK], 0);
    end;
  end;
end;

procedure TMainForm.ExternalStopAction(Sender: TObject);
begin
  FExternalRunner.Cancel;
  Statusbar.SimpleText := 'Stopping external tool...';
end;

procedure TMainForm.ExternalOutput(Lines: TStrings);
begin
  LogOutput.Lines.BeginUpdate;
  try
    if LogOutput.Lines.Count > 20000 then LogOutput.Clear;
    LogOutput.Lines.AddStrings(Lines);
  finally LogOutput.Lines.EndUpdate end;
end;

procedure TMainForm.ExternalDone(Code: DWORD; Cancelled: Boolean);
begin
  FExternalStop.Enabled := False;
  if Cancelled then Statusbar.SimpleText := 'External tool stopped.'
  else Statusbar.SimpleText := 'External tool exit code ' + IntToStr(Code) + '.';
  LogOutput.Lines.Add(Statusbar.SimpleText);
end;

procedure TMainForm.SetFullScreen(Value: Boolean);
var Bounds: TRect;
begin
  if Value = FFullScreen then Exit;
  if Value then begin
    FFullPlacement.length := SizeOf(FFullPlacement);
    if not GetWindowPlacement(Handle, @FFullPlacement) then RaiseLastOSError;
    Bounds := Monitor.BoundsRect;
    FFullBorder := BorderStyle;
    FFullChrome[0] := CompilerBar.Visible;
    FFullChrome[1] := LeftPageControl.Visible;
    FFullChrome[2] := LeftSplitter.Visible;
    FFullChrome[3] := MessageControl.Visible;
    FFullChrome[4] := LogSplitter.Visible;
    FFullScreen := True;
    WindowState := wsNormal;
    BorderStyle := bsNone;
    BoundsRect := Bounds;
    CompilerBar.Visible := False;
    LeftPageControl.Visible := False;
    LeftSplitter.Visible := False;
    MessageControl.Visible := False;
    LogSplitter.Visible := False;
  end else begin
    FFullScreen := False;
    WindowState := wsNormal;
    BorderStyle := FFullBorder;
    CompilerBar.Visible := FFullChrome[0];
    LeftPageControl.Visible := FFullChrome[1];
    LeftSplitter.Visible := FFullChrome[2];
    MessageControl.Visible := FFullChrome[3];
    LogSplitter.Visible := FFullChrome[4];
    if not SetWindowPlacement(Handle, @FFullPlacement) then RaiseLastOSError;
  end;
  FFullItem.Checked := FFullScreen;
end;

function TMainForm.TerminalDirectory(out PythonRootDir: String): String;
var E: TEditor; P: TPythonFolder;
begin
  PythonRootDir := '';
  E := Editor;
  if Assigned(E) and E.IsPython and (E.FileName <> '') then begin
    PythonRootDir := PythonRoot(E.FileName);
    if PythonRootDir = '' then begin
      P := PythonOwner(E.FileName);
      if P <> nil then PythonRootDir := P.Project.Root;
    end;
    if PythonRootDir <> '' then Result := PythonRootDir
    else Result := ExtractFileDir(E.FileName);
  end else if Assigned(E) and (E.FileName <> '') and Assigned(FProject) and FProject.HasFile(E.FileName) then
    Result := FProject.Root
  else begin
    P := nil;
    if (E = nil) or (E.FileName = '') then P := ActivePython;
    if P <> nil then begin
      PythonRootDir := P.Project.Root;
      Result := PythonRootDir;
    end else if Assigned(FProject) and ((E = nil) or FProject.HasFile(E.FileName)) then
      Result := FProject.Root
    else if Assigned(E) and (E.FileName <> '') then
      Result := ExtractFileDir(E.FileName)
    else Result := SysUtils.GetEnvironmentVariable('USERPROFILE');
  end;
  if not DirectoryExists(Result) then Result := SysUtils.GetEnvironmentVariable('USERPROFILE');
  if not DirectoryExists(Result) then Result := GetCurrentDir;
end;

procedure TMainForm.TerminalState(State: TConPtyState; const Problem: String; Code: DWORD);
begin
  if State = psFailed then
    Statusbar.SimpleText := 'Terminal unavailable: ' + Problem
  else if State = psExited then
    Statusbar.SimpleText := 'Terminal shell exited with code ' + IntToStr(Code) +
      '. Use Tools > Terminal > Restart Terminal to start a new session.';
end;

procedure TMainForm.TerminalInputRejected(const MessageText: String);
begin
  Statusbar.SimpleText := MessageText;
end;

procedure TMainForm.TerminalResizeRejected(const MessageText: String);
begin
  Statusbar.SimpleText := MessageText;
end;

function TMainForm.DispatchTerminalShortcut(Item: TMenuItem; var Key: Word;
  Shift: TShiftState): Boolean;
var BoundKey: Word; BoundShift: TShiftState;
begin
  Result := False;
  if (Item = nil) or not Item.Enabled or (Item.ShortCut = 0) then Exit;
  ShortCutToKey(Item.ShortCut, BoundKey, BoundShift);
  if not TerminalShortcutDispatchAllowed(Key, ssCtrl in Shift, ssShift in Shift,
    ssAlt in Shift, BoundKey, ssCtrl in BoundShift, ssShift in BoundShift,
    ssAlt in BoundShift, Item = FTerminalMenu, FShortcuts.IsDefault(Item)) then Exit;
  Item.Click;
  Key := 0;
  Result := True;
end;

procedure TMainForm.FormKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
begin
  if (FTerminal <> nil) and FTerminal.Focused then begin
    if DispatchTerminalShortcut(FTerminalMenu, Key, Shift) then Exit;
    if DispatchTerminalShortcut(FRunItem, Key, Shift) then Exit;
    if DispatchTerminalShortcut(FCompileItem, Key, Shift) then Exit;
    if DispatchTerminalShortcut(FCompileRunItem, Key, Shift) then Exit;
    if DispatchTerminalShortcut(FFullItem, Key, Shift) then Exit;
    // A cleared key never becomes a character, so typing has to pass. Every
    // other key belongs to the terminal before the IDE's menu accelerators.
    if TerminalKeyTypes(Key, ssCtrl in Shift, ssAlt in Shift) then Exit;
    FTerminal.ProcessKeyDown(Key, Shift);
    Key := 0;
    Exit;
  end;
  if ShowingGraph and (Key = Ord('F')) and (Shift = [ssCtrl]) then begin
    FSpiderPane.FocusSearch;
    Key := 0;
  end;
end;

procedure TMainForm.StopTerminal;
var S: TConPtySession;
begin
  if (FTerminal = nil) or (FTerminal.Session = nil) then Exit;
  S := FTerminal.Session;
  FTerminal.Session := nil;
  S.Stop;
  S.Free;
end;

procedure TMainForm.ConfigureTerminalAction(Sender: TObject);
var Shell: String; Choice: TModalResult; Ini: TMemIniFile;
begin
  Shell := FTerminalShell;
  if not InputQuery('Terminal shell', 'Executable path (blank uses Windows PowerShell, then cmd.exe)', Shell) then Exit;
  Shell := Trim(Shell);
  if (Shell <> '') and ((ExtractFileDrive(Shell) = '') or not FileExists(ExpandFileName(Shell))) then begin
    MessageDlg('Select an existing absolute shell executable path.', mtError, [mbOK], 0);
    Exit;
  end;
  Choice := MessageDlg('Add the active Python interpreter directory to this terminal child''s PATH when usable?'#13#10 +
    'A selected virtual environment is enabled by default. Changes apply after restarting the terminal.',
    mtConfirmation, [mbYes, mbNo, mbCancel], 0);
  if Choice = mrCancel then Exit;
  FTerminalShell := Shell;
  FTerminalUsePython := Choice = mrYes;
  Ini := TMemIniFile.Create(FSettings);
  try
    Ini.WriteString('Terminal', 'Shell', FTerminalShell);
    Ini.WriteBool('Terminal', 'UsePythonEnvironment', FTerminalUsePython);
    Ini.UpdateFile;
  finally Ini.Free end;
  Statusbar.SimpleText := 'Terminal settings saved. Restart the terminal to apply shell or environment changes.';
end;

procedure TMainForm.TerminalAction(Sender: TObject);
var
  Id: Integer;
  Dir, PyRoot, Exe, Venv, Scripts, Prefix: String;
  Extra: TArray<String>;
  Settings: TPythonSettings;
  ActiveWasTerminal: Boolean;
  ExpectedAPI: Boolean;
begin
  Id := TComponent(Sender).Tag;
  ActiveWasTerminal := MessageControl.ActivePage = FTerminalSheet;
  if Id = 1 then begin
    StopTerminal;
    Statusbar.SimpleText := 'Terminal session terminated.';
    Exit;
  end;
  if (Id = 2) or ((Id = 0) and ActiveWasTerminal) then begin
    if Id = 2 then StopTerminal
    else begin
      FTerminalSheet.TabVisible := False;
      if (FTerminalPrevious <> nil) and (FTerminalPrevious <> FTerminalSheet) then
        MessageControl.ActivePage := FTerminalPrevious
      else MessageControl.ActivePage := LogSheet;
      if ShowingGraph then FSpiderPane.FocusCanvas
      else if Assigned(Editor) then Editor.Text.SetFocus
      else SetFocus;
      Exit;
    end;
  end;
  if (not ActiveWasTerminal) and (MessageControl.ActivePage <> nil) then
    FTerminalPrevious := MessageControl.ActivePage;
  MessageControl.Visible := True;
  FTerminalSheet.TabVisible := True;
  MessageControl.ActivePage := FTerminalSheet;
  if Assigned(FTerminal.Session) then begin
    FTerminal.FocusTerminal;
    Exit;
  end;
  Dir := TerminalDirectory(PyRoot);
  Exe := FTerminalShell;
  if Exe = '' then begin
    Exe := SysUtils.GetEnvironmentVariable('SystemRoot') + '\System32\WindowsPowerShell\v1.0\powershell.exe';
    if not FileExists(Exe) then Exe := SysUtils.GetEnvironmentVariable('SystemRoot') + '\System32\cmd.exe';
  end else Exe := ExpandFileName(Exe);
  if not FileExists(Exe) then begin
    Statusbar.SimpleText := 'Configured terminal shell is missing. Configure a valid executable in Tools > Terminal.';
    FTerminal.FocusTerminal;
    Exit;
  end;
  Prefix := '';
  Extra := nil;
  if FTerminalUsePython and (PyRoot <> '') then begin
    Settings.Load(ExtractFileDir(FSettings), PyRoot);
    if Settings.Interpreter <> '' then begin
      if SelectedPythonUsable(Settings) then begin
        Scripts := ExtractFileDir(Settings.Executable);
        if SameText(ExtractFileName(Scripts), 'Scripts') then begin
          Venv := ExtractFileDir(Scripts);
          if FileExists(IncludeTrailingPathDelimiter(Venv) + 'pyvenv.cfg') then
            Extra := Extra + ['VIRTUAL_ENV=' + Venv];
        end;
        Prefix := Scripts;
      end else
        Statusbar.SimpleText := 'The selected Python interpreter is missing or unusable. Terminal PATH was left unchanged.';
    end;
  end;
  ExpectedAPI := ConPtyAvailable;
  FTerminal.Screen.Reset;
  FTerminal.Session := TConPtySession.Create(Exe, Dir, Prefix, nil, Extra,
    FTerminal.Screen.Cols, FTerminal.Screen.Rows);
  if not ExpectedAPI then
    Statusbar.SimpleText := 'Integrated Terminal requires Windows 10 version 1809 or later.';
  FTerminal.FocusTerminal;
end;

procedure TMainForm.FullScreenAction(Sender: TObject);
begin
  SetFullScreen(not FFullScreen);
end;

procedure TMainForm.WorkspaceFiles(Files, OpenFiles: TStrings);
var Unique: TStringList; I: Integer; P: TPythonFolder; Path: String; E: TEditor;
  procedure Add(const Name: String);
  begin
    if Name <> '' then Unique.Add(ExpandFileName(Name));
  end;
begin
  Unique := TStringList.Create;
  try
    Unique.Sorted := True;
    Unique.CaseSensitive := False;
    Unique.Duplicates := dupIgnore;
    OpenFiles.Clear;
    if Assigned(FProject) then
      for Path in FProject.UnitFiles do Add(Path);
    for I := 0 to FPythonFolders.Count - 1 do begin
      P := TPythonFolder(FPythonFolders[I]);
      for Path in P.Files do Add(IncludeTrailingPathDelimiter(P.Project.Root) + Path);
    end;
    for I := 0 to EditorPageControlLeft.PageCount - 1 do begin
      E := TEditor(EditorPageControlLeft.Pages[I]);
      if E.FileName = '' then Continue;
      Path := ExpandFileName(E.FileName);
      OpenFiles.Add(Path);
      Add(Path);
    end;
    Files.Assign(Unique);
  finally Unique.Free end;
end;

procedure TMainForm.QuickOpenAction(Sender: TObject);
var Files, OpenFiles: TStringList; D: TFilePicker;
begin
  Files := TStringList.Create;
  OpenFiles := TStringList.Create;
  try
    WorkspaceFiles(Files, OpenFiles);
    D := TFilePicker.CreateFor(Files, OpenFiles);
    try
      if D.ShowModal = mrOk then
        try OpenFile(D.SelectedFile)
        except on E: Exception do MessageDlg('Could not open the file. ' + E.Message, mtError, [mbOK], 0) end;
    finally D.Free end;
  finally OpenFiles.Free; Files.Free end;
end;

procedure TMainForm.ShortcutsAction(Sender: TObject);
var D: TShortcutDialog; Previous: TArray<TShortCut>;
begin
  if FShortcutsLoadError <> '' then begin
    MessageDlg(FShortcutsLoadError, mtError, [mbOK], 0);
    Exit;
  end;
  Previous := FShortcuts.Current;
  D := TShortcutDialog.CreateFor(FShortcuts);
  try
    if D.ShowModal <> mrOk then Exit;
    try
      FShortcuts.Save(ExtractFilePath(FSettings) + ShortcutSettings);
    except
      on E: Exception do begin
        FShortcuts.Apply(Previous);
        MessageDlg('Could not save keyboard shortcuts. ' + E.Message, mtError, [mbOK], 0);
      end;
    end;
  finally D.Free end;
end;

procedure TMainForm.OptionsAction(Sender: TObject);
var D: TOptionsDialog; Value: TPreferences;
begin
  Value := FPrefs;
  D := TOptionsDialog.Create(Self);
  try
    if not D.Edit(Value, TComponent(Sender).Tag) then Exit;
    Value.Save(FSettings);
    FPrefs := Value;
    ApplySettings;
  finally D.Free end;
end;

procedure TMainForm.DropFiles(Sender: TObject; const FileNames: array of String);
var Name: String; Skipped: Integer;
begin
  for Name in FileNames do
    if SameText(ExtractFileExt(Name), '.dev') and FileExists(Name) then begin
      OpenFile(Name);
      Application.BringToFront;
      Exit;
    end;
  Skipped := 0;
  for Name in FileNames do
    if FileExists(Name) then OpenFile(Name) else Inc(Skipped);
  if Skipped > 0 then Statusbar.SimpleText := Format('%d dropped folder(s) or missing file(s) skipped.', [Skipped]);
  Application.BringToFront;
end;

// Before Windows shows the form: the saved normal rectangle, as Delphi set it with
// SetWindowPlacement; then the recovery offer.
procedure TMainForm.FirstShow(Sender: TObject);
var Place: TWindowPlacement;
begin
  OnShow := nil;
  if not IsRectEmpty(FPlacement) then begin
    Place.length := SizeOf(Place);
    if GetWindowPlacement(Handle, @Place) then begin
      Place.rcNormalPosition := FPlacement;
      Place.flags := 0;
      if not IsWindowVisible(Handle) then Place.showCmd := SW_HIDE
      else if WindowState = wsMaximized then Place.showCmd := SW_SHOWMAXIMIZED
      else Place.showCmd := SW_SHOWNORMAL;
      SetWindowPlacement(Handle, @Place);
    end;
  end;
  // In the window's own pixels, as they were saved; at most half the window.
  if FPanelSizes.X >= 100 then LeftPageControl.Width := Min(FPanelSizes.X, Max(100, Width div 2));
  if FPanelSizes.Y >= 60 then MessageControl.Height := Min(FPanelSizes.Y, Max(60, Height div 2));
  if Assigned(EditorRecovery) then RestoreSession(Sender);
end;

procedure TMainForm.RestoreSession(Sender: TObject);
begin
  OnShow := nil;
  if Assigned(EditorRecovery) then EditorRecovery.OfferRestore;
end;

procedure TMainForm.FormDestroy(Sender: TObject);
var I: Integer;
begin
  ReleaseSpiderweb;
  StopTerminal;
  Screen.RemoveHandlerFormVisibleChanged(FormVisible);
  Application.RemoveOnActivateHandler(DiskTimer);
  FDiskTimer.Enabled := False;
  for I := 0 to FPythonFolders.Count - 1 do UnregisterPythonRoot(TPythonFolder(FPythonFolders[I]).Project.Root);
  FreeAndNil(FPythonFolders);
  FreeAndNil(FUnitNodes);
  FreeAndNil(FFolderNodes);
  FreeAndNil(EditorRecovery);
  FreeAndNil(FPythonDebug);
  FreeAndNil(FDebug);
  FreeAndNil(FGit);
  FreeAndNil(FFind);
  FreeAndNil(FFindHistory);
  FreeAndNil(FRecent);
  FreeAndNil(FTemplates);
  FreeAndNil(FShortcuts);
  FreeAndNil(FExternalRunner);
  FreeAndNil(FReplaceHistory);
  FreeAndNil(FLanguage);
  FMessages.Free;
  FBuild.Free;
  FProject.Free;
  for I := 0 to cmbCompilers.Items.Count - 1 do cmbCompilers.Items.Objects[I].Free;
end;

function TMainForm.Editor: TEditor;
begin
  Result := TEditor(EditorPageControlLeft.ActivePage);
end;

procedure TMainForm.SaveAssemblySyntax(UseATT: Boolean);
begin
  if FPrefs.UseATTSyntax = UseATT then Exit;
  FPrefs.UseATTSyntax := UseATT;
  FPrefs.Save(FSettings);
end;

procedure TMainForm.ProfileChanged(Sender: TObject);
begin
  if (Sender = cmbCompilers) and (cmbCompilers.ItemIndex >= 0) then
    try SelectCompiler(cmbCompilers, FSettings, FPrefs)
    except on E: Exception do MessageDlg(E.Message, mtError, [mbOK], 0) end;
  if cmbCompilers.ItemIndex < 0 then FLanguage.Profile := nil
  else FLanguage.Profile := TdevCompilerSet(cmbCompilers.Items.Objects[cmbCompilers.ItemIndex]);
  FLanguage.SettingsChanged;
  if FSpiderPane <> nil then FSpiderPane.InventoryChanged;
end;

function TMainForm.FindEditor(const Path: String): TEditor;
var I: Integer; E: TEditor;
begin
  Result := nil;
  if Path = '' then Exit;
  for I := 0 to EditorPageControlLeft.PageCount - 1 do begin
    E := TEditor(EditorPageControlLeft.Pages[I]);
    if (E.FileName <> '') and SameFilePath(E.FileName, Path) then Exit(E);
  end;
end;

procedure TMainForm.OpenFile(const Path: String);
var E: TEditor; Project: TDevProject; PreviousRoot: String;
begin
  if SameText(ExtractFileName(Path), PythonProjectFile) then begin
    OpenPythonFolder(ExtractFileDir(ExpandFileName(Path)));
    Exit;
  end;
  if SameText(ExtractFileExt(Path), '.dev') then begin
    if FBuild.Stage <> bsIdle then raise Exception.Create('Wait for the current task to finish.');
    if FDebug.Running or FPythonDebug.Active then
      raise Exception.Create('Stop debugging before opening a project.');
    Project := TDevProject.Create(Path);
    // Route the initial source using the incoming project, even in a subfolder.
    PreviousRoot := FLanguage.ProjectDir;
    FLanguage.ProjectDir := Project.Root;
    try
      OpenFile(Project.Source);
      SetDebugOwner(Project.FileName, Project);
    except
      FLanguage.ProjectDir := PreviousRoot;
      Project.Free;
      raise;
    end;
    if Assigned(FProject) then begin
      SaveProjectLayout;
      RememberFile(FProject.FileName, True);
    end;
    FProject.Free;
    FProject := Project;
    RememberFile(Project.FileName, False);
    FLanguage.SettingsChanged(Project.Root);
    LeftProjectSheet.Caption := ExtractFileName(Path);
    RefreshTree;
    RestoreProjectLayout;
    Exit;
  end;
  E := FindEditor(Path);
  if Assigned(E) then begin
    RevealSource;
    EditorPageControlLeft.ActivePage := E;
    EditorPageChanged(Self);
    Exit;
  end;
  E := TEditor.Create(EditorPageControlLeft);
  try
    if Path <> '' then E.OpenFile(Path);
    StyleEditor(E);
    E.Text.PopupMenu := FEditorPopup;
    E.PageControl := EditorPageControlLeft;
    EditorPageControlLeft.ActivePage := E;
    FDebug.Bind(E);
    if E.IsPython then FPythonDebug.Bind(E.FileName,PythonBreakpointRoot(E.FileName));
    FLanguage.Attach(E);
    if not E.IsPython and not (Assigned(FProject) and FProject.HasFile(E.FileName)) then
      LoadFileDebugState(E.FileName);
    RestoreEditorLayout(E);
    RefreshTree;
  except
    E.Free;
    raise;
  end;
  // As Delphi: a file leaves the Reopen list while open, and returns when closed.
  if (Path <> '') and not (Assigned(FProject) and FProject.HasFile(Path)) then RememberFile(Path, False);
  RevealSource;
  EditorPageChanged(Self);
  // Dark scroll bars need the native window. A file opened over the graph gets
  // it only now, after the tree was refreshed.
  ThemeControls(E, FPrefs.InterfaceStyle);
end;

procedure TMainForm.ThemeSpiderPart(Sender: TObject);
begin
  ThemeControls(Sender as TWinControl, FPrefs.InterfaceStyle);
end;

procedure TMainForm.ShowSpiderSelector(Sender: TObject);
begin
  if FSpiderHost.ShowSelector then ThemeControls(FSpiderHost, FPrefs.InterfaceStyle);
end;

procedure TMainForm.ShowSpiderweb(Sender: TObject);
var KeepTerminalFocus, Fresh: Boolean;
begin
  KeepTerminalFocus := (FTerminal <> nil) and FTerminal.Focused;
  Fresh := FSpiderHost = nil;
  // One layout pass for the whole pane, not one for each control added to it.
  DisableAutoSizing;
  try
    if Fresh then begin
      FSpiderHost := TSpiderHost.Create(Self, EditorPageControlLeft,
        SelectSource, ShowSpiderweb, CloseSpiderweb);
      FSpiderPane := TSpiderPane.Create(Self, FSpiderHost.Surface, CaptureSpiderStep, OpenSpiderSource);
      FSpiderPane.OnReveal := ThemeSpiderPart;
      FSpiderPane.OnSelector := ShowSpiderSelector;
    end;
    FSpiderHost.SwitchToGraph(True);
  finally
    EnableAutoSizing;
  end;
  // Dark painting needs the native handles, which exist once the surface shows.
  if Fresh then ThemeControls(FSpiderHost, FPrefs.InterfaceStyle);
  if Assigned(FLanguage) then FLanguage.SourceHidden;
  FSpiderPane.SetActive(True);
  GateSourceCommands;
  if not KeepTerminalFocus then FSpiderPane.FocusCanvas;
end;

// Locate the active editor's file, or its untitled buffer identity, among the
// structural members. The graph reads only the existing inventory.
procedure TMainForm.ShowFileInSpiderweb(Sender: TObject);
var Target: String;
begin
  Target := '';
  if Assigned(Editor) then
    if Editor.FileName <> '' then Target := Editor.FileName
    else Target := 'untitled:' + IntToStr(Editor.Identity);
  ShowSpiderweb(Sender);
  FSpiderPane.Locate(Target);
end;

procedure TMainForm.RevealSource;
begin
  if (FSpiderHost = nil) or not FSpiderHost.ShowingGraph then Exit;
  {$IFDEF SPIDER_MEMORY_AUDIT}TraceSpiderMemory('reveal_source');{$ENDIF}
  FSpiderPane.SetActive(False);
  FSpiderHost.SwitchToGraph(False);
  // Source can return before the pane reached this part.
  ShowSpiderSelector(nil);
  UpdateLanguageCommands;
  {$IFDEF SPIDER_MEMORY_AUDIT}TraceSpiderMemory('revealed_source');{$ENDIF}
end;

procedure TMainForm.FocusSource;
begin
  if (FTerminal <> nil) and FTerminal.Focused then Exit;
  if Assigned(Editor) and Editor.Text.CanFocus then Editor.Text.SetFocus
  else if ProjectView.CanFocus then ProjectView.SetFocus;
end;

procedure TMainForm.SelectSource(Sender: TObject);
begin
  RevealSource;
  FocusSource;
end;

procedure TMainForm.CloseSpiderweb(Sender: TObject);
begin
  RevealSource;
  ReleaseSpiderweb;
  FocusSource;
end;

procedure TMainForm.ReleaseSpiderweb;
begin
  {$IFDEF SPIDER_MEMORY_AUDIT}
  if FSpiderPane <> nil then TraceSpiderMemory('tab_detaching');
  {$ENDIF}
  FreeAndNil(FSpiderPane);
  FreeAndNil(FSpiderHost);
end;

function TMainForm.CaptureSpiderStep(Input: TSpiderCapture; var Cursor: TSpiderCursor): Boolean;
var R: TSpiderRoot; Item: TSpiderItem; P: TPythonFolder; E: TEditor; U: TUnitInfo;
    N: Integer; CMake: String;
  function PythonRoot(P: TPythonFolder): Integer;
  begin
    R := Default(TSpiderRoot);
    R.Kind := srPython;
    R.Path := P.Project.Root;
    R.Directory := R.Path;
    R.Title := 'Python: ' + ExtractFileName(R.Path);
    R.Offered := P.Files.Count;
    R.Capped := R.Offered >= 5000;
    R.Problem := P.WatchProblem;
    if R.Problem = '' then R.Problem := P.Project.Problem;
    Result := Input.AddRoot(R);
  end;
begin
  Result := False;
  Item := Default(TSpiderItem);
  case Cursor.Stage of
    0: begin
      Input.CMakeEnabled := FPrefs.UseCMake;
      Cursor.DevId := -1;
      Cursor.OpenId := -1;
      if FProject <> nil then begin
        R := Default(TSpiderRoot);
        R.Kind := srDev;
        R.Path := FProject.FileName;
        R.Directory := FProject.Root;
        R.Title := FProject.Name;
        R.Offered := FProject.UnitCount;
        Cursor.DevId := Input.AddRoot(R);
      end;
      if EditorPageControlLeft.PageCount > 0 then begin
        R := Default(TSpiderRoot);
        R.Kind := srOpen;
        R.Path := 'open-documents';
        R.Title := 'Open documents';
        R.Offered := EditorPageControlLeft.PageCount;
        Cursor.OpenId := Input.AddRoot(R);
      end;
      Inc(Cursor.Stage);
    end;
    1: begin
      N := Min(FPythonFolders.Count, SpiderRootLimit);
      if Cursor.Index < N then begin
        PythonRoot(TPythonFolder(FPythonFolders[Cursor.Index]));
        Inc(Cursor.Index);
      end else begin
        Inc(Input.RootsOmitted, FPythonFolders.Count-N);
        Cursor.Index := 0;
        Inc(Cursor.Stage);
      end;
    end;
    2: begin
      N := Min(EditorPageControlLeft.PageCount, SpiderItemLimit);
      if Input.Preview then N := Min(N, SpiderRootLimit);
      if Cursor.Index < N then begin
        E := TEditor(EditorPageControlLeft.Pages[Cursor.Index]);
        Item.Kind := siDocument;
        Item.Path := E.FileName;
        Item.Document := E.Identity;
        Item.Root := Cursor.OpenId;
        if Item.Path = '' then Item.Caption := StringReplace(E.Caption, ' *', '', []);
        if Input.CMakeEnabled then begin
          CMake := E.CMakeContext;
          if CMake = '' then CMake := FBuild.CMakeRootFor(E.FileName);
          if CMake <> '' then begin
            R := Default(TSpiderRoot);
            R.Kind := srCMake;
            R.Path := CMake;
            R.Directory := CMake;
            R.Title := 'CMake: ' + ExtractFileName(CMake);
            R.Problem := 'Existing context, open members only';
            Item.Root := Input.AddRoot(R);
          end;
        end;
        Input.Add(Item);
        Inc(Cursor.Index);
      end else begin
        if not Input.Preview then Inc(Input.Omitted, EditorPageControlLeft.PageCount-N);
        Cursor.Index := 0;
        Inc(Cursor.Stage);
      end;
    end;
    3: begin
      if (FProject <> nil) and (Cursor.DevId >= 0) then begin
        N := Min(FProject.Folders.Count, SpiderItemLimit);
        if Input.Preview then N := Min(N,1);
        if Cursor.Index < N then begin
          Item.Kind := siFolder;
          Item.Root := Cursor.DevId;
          Item.Path := Trim(FProject.Folders[Cursor.Index]);
          if Item.Path <> '' then Input.Add(Item);
          Inc(Cursor.Index);
          Exit;
        end;
        if not Input.Preview then Inc(Input.Omitted, FProject.Folders.Count-N);
      end;
      Cursor.Index := 0;
      Inc(Cursor.Stage);
    end;
    4: begin
      if (FProject <> nil) and (Cursor.DevId >= 0) then begin
        N := Min(FProject.UnitCount, SpiderItemLimit);
        if Input.Preview then N := Min(N,1);
        if Cursor.Index < N then begin
          U := FProject.UnitAt(Cursor.Index);
          Item.Kind := siMember;
          Item.Root := Cursor.DevId;
          Item.Path := U.Path;
          Item.Folder := U.Folder;
          Input.Add(Item);
          Inc(Cursor.Index);
          Exit;
        end;
        if not Input.Preview then Inc(Input.Omitted, FProject.UnitCount-N);
      end;
      Cursor.Index := 0;
      Inc(Cursor.Stage);
    end;
    5: begin
      if Cursor.Root >= Min(FPythonFolders.Count, SpiderRootLimit) then Exit(True);
      P := TPythonFolder(FPythonFolders[Cursor.Root]);
      if Cursor.Index = 0 then Cursor.RootId := PythonRoot(P);
      N := P.Files.Count;
      if Input.Preview then N := Min(N,4);
      if (Cursor.Index < N) and (Cursor.RootId >= 0) then begin
        Item.Kind := siMember;
        Item.Root := Cursor.RootId;
        Item.Path := IncludeTrailingPathDelimiter(P.Project.Root) + P.Files[Cursor.Index];
        Input.Add(Item);
        Inc(Cursor.Index);
      end else begin
        Cursor.Index := 0;
        Inc(Cursor.Root);
      end;
    end;
  end;
end;

procedure TMainForm.OpenSpiderSource(const Destination: TSpiderVisual);
var I: Integer; E: TEditor; Current: TSpiderPathState;
begin
  if Destination.State = spUntitled then begin
    for I := 0 to EditorPageControlLeft.PageCount-1 do begin
      E := TEditor(EditorPageControlLeft.Pages[I]);
      if (E.Identity = Destination.Document) and (E.FileName = '') then begin
        RevealSource;
        EditorPageControlLeft.ActivePage := E;
        EditorPageChanged(Self);
        Exit;
      end;
    end;
    Statusbar.SimpleText := 'This untitled buffer has closed or now has a filename.';
    Exit;
  end;
  Current := SpiderPathState(Destination.Path, spCheckOpen);
  E := FindEditor(Destination.Path);
  if not (Current in [spLocal,spMissing]) or ((E = nil) and (Current = spMissing)) or
     ((E <> nil) and (E.FileName <> Destination.Path)) then begin
    Statusbar.SimpleText := 'Spiderweb could not validate this source for opening.';
    Exit;
  end;
  FLanguage.OpenLocation(Destination.Path);
end;

procedure TMainForm.EditorPageChanged(Sender: TObject);
begin
  if not Assigned(FProject) and Assigned(Editor) and not Editor.IsPython and (Editor.FileName <> '') then SetDebugOwner(Editor.FileName);
  if Assigned(FGit) then FGit.RefreshIfVisible;
  if Assigned(FLanguage) then begin
    FLanguage.Dismiss(nil);
    FLanguage.Refresh;
  end;
  UpdateLanguageCommands;
  Caption := LAPIS + ' ' + LAPIS_VERSION;
  if Editor = nil then Exit;
  if Editor.FileName <> '' then Caption := Editor.FileName + ' - ' + Caption;
  if Showing and Editor.Text.CanFocus then Editor.Text.SetFocus;
end;

// Compiler, GDB and clang-format commands for C/C++; Python commands for Python. With no
// editor everything keeps its C/C++ default.
procedure TMainForm.UpdateLanguageCommands;
var M: TMenuItem; Py, Live, Paused: Boolean; I: Integer; Settings: TPythonSettings; Root: String;
  P: TPythonFolder;
begin
  Py := Assigned(Editor) and Editor.IsPython;
  if not ShowingGraph then
    for M in FSourceOnly do M.Enabled := True;
  for M in FCppOnly do M.Enabled := not Py;
  for M in FPythonOnly do M.Enabled := Py;
  if not Assigned(FPythonDebug) or not Assigned(FDebugItems[0]) then begin
    GateSourceCommands;
    Exit;
  end;
  Live := FPythonDebug.Active;
  Paused := FPythonDebug.State=dsStopped;
  if Assigned(FDebugButton) then
    if Live then LabelButton(FDebugButton, 'Stop Debug', liStop)
    else LabelButton(FDebugButton, 'Debug', liDebug);
  for I := 0 to 14 do FDebugItems[I].Enabled := True;
  FDebugItems[0].Enabled := not Live and not FDebug.Running and (FBuild.Stage=bsIdle);
  FDebugItems[15].Enabled := False;
  FDebugItems[16].Enabled := False;
  FDebugItems[16].Checked := False;
  FDebugItems[17].Enabled := Py and not Live and not FDebug.Running and (FBuild.Stage=bsIdle);
  if Py then begin
    FDebugItems[0].Enabled := not Live and not FDebug.Running and (FBuild.Stage=bsIdle);
    FDebugItems[1].Enabled := Editor.FileName<>'';
    if Editor.FileName<>'' then begin
      FPythonDebug.Bind(Editor.FileName,PythonBreakpointRoot(Editor.FileName));
      Root := PythonRoot(Editor.FileName);
      P := ActivePython;
      if Assigned(P) then Root := P.Project.Root;
      Settings.Load(ExtractFileDir(FSettings),Root);
      FDebugItems[0].Enabled := not Live and not FDebug.Running and (FBuild.Stage=bsIdle);
    end;
  end;
  if Live or (Py and not FDebug.Running) then begin
    for I := 2 to 16 do FDebugItems[I].Enabled := Live and FPythonDebug.CanAction(I);
    FDebugItems[16].Checked := Live and FPythonDebug.Raised;
  end;
  GateSourceCommands;
end;

function TMainForm.ShowingGraph: Boolean;
begin
  Result := (FSpiderHost <> nil) and FSpiderHost.ShowingGraph;
end;

// The hidden page stays the active editor, so saving, building, debugging,
// Git and closing keep their target. Nothing may change it or use its caret
// unseen. A disabled item also blocks its shortcut.
procedure TMainForm.GateSourceCommands;
var M: TMenuItem;
begin
  if ShowingGraph then
    for M in FSourceOnly do M.Enabled := False;
end;

procedure TMainForm.GoLine(Sender: TObject);
var S: String; N: Integer;
begin
  if Editor = nil then Exit;
  S := IntToStr(Editor.Text.CaretY);
  if not InputQuery('Go to Line', 'Line number', S) then Exit;
  N := StrToIntDef(S, 0);
  if not Editor.SetLspCaret(N - 1, 0) then
    Statusbar.SimpleText := 'Line number outside this file.';
end;

// Two open files, or an open file and a project unit, can share a name. Their
// tabs and tree entries then also name the folder.
procedure TMainForm.TellNamesakes;
var I, J, Depth: Integer; E, Other: TEditor; Units: TArray<String>; Mine, Shared: Boolean; Place: String;
  // The last Depth folders of a path.
  function Folders(const Path: String): String;
  var Dir: String; N: Integer;
  begin
    if Depth = 0 then Exit('');
    Dir := ExtractFileDir(Path);
    Result := ExtractFileName(Dir);
    for N := 2 to Depth do begin
      Dir := ExtractFileDir(Dir);
      if ExtractFileName(Dir) = '' then Exit;
      Result := ExtractFileName(Dir) + '\' + Result;
    end;
  end;
  procedure Compare(const Path: String);
  begin
    if (Path <> '') and SameText(ExtractFileName(Path), ExtractFileName(E.FileName)) and
       not SameFilePath(Path, E.FileName) and SameText(Folders(Path), Place) then Shared := True;
  end;
begin
  Units := nil;
  if Assigned(FProject) then Units := FProject.UnitFiles;
  for I := 0 to EditorPageControlLeft.PageCount - 1 do begin
    E := TEditor(EditorPageControlLeft.Pages[I]);
    if E.FileName = '' then Continue;
    // Units that share a name are told apart by the project tree already.
    Mine := Assigned(FProject) and FProject.HasFile(E.FileName);
    Depth := 0;
    repeat
      if Depth = 0 then Place := '' else Place := Folders(E.FileName);
      Shared := False;
      for J := 0 to EditorPageControlLeft.PageCount - 1 do begin
        Other := TEditor(EditorPageControlLeft.Pages[J]);
        Compare(Other.FileName);
      end;
      if not Mine then
        for J := 0 to High(Units) do Compare(Units[J]);
      Inc(Depth);
    until not Shared or (Depth > 8);
    E.Place := Place;
  end;
end;

procedure TMainForm.RefreshTree;
var I: Integer; E: TEditor; Path: String; Units: TArray<TUnitInfo>; Py, Node: TTreeNode; P: TPythonFolder;
  // Virtual folders as in TProject.RebuildNodes: 'A/B' is B under A, created on demand.
  function FolderNode(const Folder: String): TTreeNode;
  var I, Slash: Integer; Parent: TTreeNode;
  begin
    I := FFolderNodes.IndexOf(Folder);
    if I >= 0 then Exit(TTreeNode(FFolderNodes.Objects[I]));
    Slash := LastDelimiter('/', Folder);
    Parent := nil;
    if Slash > 0 then Parent := FolderNode(Copy(Folder, 1, Slash - 1));
    Result := ProjectView.Items.AddChild(Parent, Copy(Folder, Slash + 1, MaxInt));
    SetNodeIcon(Result, liFolder);
    FFolderNodes.AddObject(Folder, Result);
  end;
begin
  TellNamesakes;
  ProjectView.Items.BeginUpdate;
  try
    ProjectView.Items.Clear;
    FUnitNodes.Clear;
    FFolderNodes.Clear;
    if Assigned(FProject) then begin
      for Path in FProject.Folders do
        if Trim(Path) <> '' then FolderNode(Trim(Path));
      Units := FProject.Units;
      for I := 0 to High(Units) do begin
        Node := nil;
        if Units[I].Folder <> '' then Node := FolderNode(Units[I].Folder);
        Node := ProjectView.Items.AddChild(Node,
          ExtractRelativePath(IncludeTrailingPathDelimiter(FProject.Root), Units[I].Path));
        SetNodeIcon(Node, FileIcon(Units[I].Path));
        FUnitNodes.Add(Node);
      end;
      ProjectView.FullExpand;
    end;
    for I := 0 to FPythonFolders.Count - 1 do begin
      P := TPythonFolder(FPythonFolders[I]);
      P.Nodes.Clear;
      Py := ProjectView.Items.AddChild(nil, 'Python: ' + ExtractFileName(P.Project.Root));
      SetNodeIcon(Py, liFolder);
      P.RootNode := Py;
      for Path in P.Files do begin
        Node := ProjectView.Items.AddChild(Py, Path);
        if SameFileName(IncludeTrailingPathDelimiter(P.Project.Root) + Path, P.Project.Entry) then
          Node.Text := Path + '  (entry point)';
        SetNodeIcon(Node, FileIcon(Path));
        P.Nodes.Add(Node);
      end;
      Py.Expand(False);
    end;
    for I := 0 to EditorPageControlLeft.PageCount - 1 do begin
      E := TEditor(EditorPageControlLeft.Pages[I]);
      P := PythonOwner(E.FileName);
      if (not Assigned(FProject) or not FProject.HasFile(E.FileName)) and
         ((P = nil) or (P.Files.IndexOf(ExtractRelativePath(IncludeTrailingPathDelimiter(P.Project.Root), E.FileName)) < 0)) then
        SetNodeIcon(ProjectView.Items.AddObject(nil, E.Caption, E), FileIcon(E.FileName));
    end;
  finally ProjectView.Items.EndUpdate end;
  if FSpiderPane <> nil then FSpiderPane.InventoryChanged;
end;

procedure TMainForm.ProjectViewDblClick(Sender: TObject);
var P: TPythonFolder; I, N: Integer;
begin
  if ProjectView.Selected = nil then Exit;
  for I := 0 to FPythonFolders.Count - 1 do begin
    P := TPythonFolder(FPythonFolders[I]);
    N := P.Nodes.IndexOf(ProjectView.Selected);
    if N >= 0 then begin
      OpenFile(IncludeTrailingPathDelimiter(P.Project.Root) + P.Files[N]);
      Exit;
    end;
  end;
  if FUnitNodes.IndexOf(ProjectView.Selected) >= 0 then begin
    OpenFile(FProject.UnitFiles[FUnitNodes.IndexOf(ProjectView.Selected)]);
    Exit;
  end;
  if ProjectView.Selected.Data = nil then Exit; // a folder
  RevealSource;
  EditorPageControlLeft.ActivePage := TEditor(ProjectView.Selected.Data);
  EditorPageChanged(Self);
end;

procedure TMainForm.ProjectViewKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
begin
  if (Key <> VK_RETURN) or (Shift <> []) then Exit;
  Key := 0;
  ProjectViewDblClick(Sender);
end;

function TMainForm.SaveEditor(E: TEditor; SaveAs: Boolean): Boolean;
var Path, OldPath, Err: String; D: TSaveDialog;
begin
  Result := False;
  Path := E.FileName;
  if SaveAs or (Path = '') then begin
    D := TSaveDialog.Create(Self);
    try
      D.Options := D.Options + [ofOverwritePrompt];
      if E.IsPython then begin
        D.DefaultExt := 'py';
        D.Filter := 'Python (*.py;*.pyw;*.pyi)|*.py;*.pyw;*.pyi|All files (*.*)|*.*';
      end else D.DefaultExt := 'cpp';
      D.FileName := Path;
      if Path = '' then D.InitialDir := ProjectDirectory;
      if not D.Execute then Exit;
      Path := D.FileName;
    finally D.Free end;
  end;
  OldPath := E.FileName;
  if SameFilePath(Path, OldPath) and E.ChangedOnDisk and
    (MessageDlg('This file changed or was removed on disk. Overwrite it?' + LineEnding +
      Path, mtWarning, [mbYes, mbNo], 0, mbNo) <> mrYes) then Exit;
  if Assigned(FindEditor(Path)) and (FindEditor(Path) <> E) then
    raise Exception.Create('This file is already open in another tab.');
  if not E.IsPython and FFormatOnSave.Checked and SameText(Path, OldPath) and
     not ClangFormatEditor(E, Err) then begin
    MessageDlg(Err, mtWarning, [mbOK], 0);
    Exit;
  end;
  E.Save(Path);
  if (OldPath<>'') and not SameFilePath(OldPath,Path) and PythonFile(OldPath) then FPythonDebug.Reloaded(OldPath);
  if E.IsPython then begin
    FPythonDebug.Bind(Path,PythonBreakpointRoot(Path));
    FPythonDebug.Saved(Path);
  end;
  if not SameFilePath(OldPath, Path) then StyleEditor(E);
  if Assigned(EditorRecovery) then EditorRecovery.Forget(E);
  if (OldPath <> '') and not SameFilePath(OldPath, Path) then FLanguage.DocumentClosed(OldPath);
  if FLanguage.SessionFor(E.FileName) = nil then LspFilesChanged; // the session counts its own files
  FLanguage.DocumentSaved(E.FileName, E);
  RefreshTree;
  EditorPageChanged(Self);
  Result := True;
end;

function AskToSave(const Caption: String): TModalResult;
begin
  Result := MessageDlg('Save changes to ' + Caption + '?', mtConfirmation, [mbYes, mbNo, mbCancel], 0);
end;

function AskAboutDisk(const Path: String; Missing, Modified: Boolean): TModalResult;
begin
  if Missing then
    Result := QuestionDlg('File removed', Path + LineEnding + LineEnding +
      'This file was deleted or renamed outside Lapis++.', mtWarning,
      [mrNo, 'Keep open as unsaved', mrYes, 'Close'], 0)
  else
    Result := QuestionDlg('File changed', Path + LineEnding + LineEnding +
      'This file was changed outside Lapis++ and has unsaved changes here.', mtWarning,
      [mrYes, 'Reload', mrNo, 'Keep mine'], 0);
end;

procedure TMainForm.DiskTimer(Sender: TObject);
begin
  TSpiderWorker.ReapRetired;
  CheckDiskChanges;
  if Sender = FDiskTimer then begin
    RefreshPythonFolder;
    if FLanguage.Servers.TakeFileChanges then LspFilesChanged;
  end;
end;

{$IFDEF SPIDER_MEMORY_AUDIT}
procedure TMainForm.WndProc(var TheMessage: TLMessage);
begin
  if TheMessage.Msg = SpiderResourceMessage then
    TraceSpiderResources(TheMessage.WParam, TheMessage.LParam)
  else
    inherited WndProc(TheMessage);
end;
{$ENDIF}

function TMainForm.RefreshPythonFolder: Boolean;
var Files: TStringList; P: TPythonFolder; I: Integer; Problem: String;
begin
  Result := False;
  Files := TStringList.Create;
  Files.Sorted := True;
  try
    for I := 0 to FPythonFolders.Count - 1 do begin
      P := TPythonFolder(FPythonFolders[I]);
      if (P.Watch = nil) or not P.Watch.Take(Files, Problem) then Continue;
      LspFilesChanged; // only after a Python file or folder came, went or was replaced
      if Problem <> P.WatchProblem then begin
        P.WatchProblem := Problem;
        if FSpiderPane <> nil then FSpiderPane.InventoryChanged;
        if Problem <> '' then Statusbar.SimpleText := Problem
        else Statusbar.SimpleText := 'Python folder available: ' + P.Project.Root;
      end;
      if (Problem = '') and (P.Files.Text <> Files.Text) then begin
        UpdatePythonFiles(P, Files);
        Result := True;
      end;
    end;
  finally Files.Free end;
end;

// Like the Delphi IDE's file monitor (devFileMonitor):
// a clean buffer reloads silently, a modified one asks, a removed file asks to close or keep it.
procedure TMainForm.CheckDiskChanges;
var I: Integer; E: TEditor; Status: TDiskStatus; Answer: TModalResult; Path: String; Acted: Boolean;
begin
  if FCheckingDisk or not Assigned(EditorPageControlLeft) then Exit;
  if Assigned(Screen.ActiveCustomForm) and (fsModal in Screen.ActiveCustomForm.FormState) then Exit;
  FCheckingDisk := True;
  Acted := False;
  try
    I := EditorPageControlLeft.PageCount - 1;
    while I >= 0 do begin
      if I < EditorPageControlLeft.PageCount then begin
        E := TEditor(EditorPageControlLeft.Pages[I]);
        Path := E.FileName;
        Status := E.DiskStatus;
        try
          if (Status = dsChanged) and not E.Text.Modified then begin
            FDebugNotes := '';
            if E.IsPython then begin E.Reload; FPythonDebug.Reloaded(Path) end else FDebug.ReloadEditor(E);
            if Assigned(EditorRecovery) then EditorRecovery.Forget(E);
            LspFilesChanged; // after the reload, because a failed one is tried again every second
            FLanguage.DocumentSaved(Path);
            Statusbar.SimpleText := 'Reloaded ' + Path;
            if FDebugNotes <> '' then Statusbar.SimpleText := Statusbar.SimpleText + '. ' + FDebugNotes;
          end else if Status <> dsSame then begin
            LspFilesChanged; // before the question, while graph replies still arrive
            Answer := DiskPrompt(Path, Status = dsMissing, E.Text.Modified);
            if Status = dsMissing then begin
              if Answer = mrYes then begin
                // Close it: nothing on disk to save it back to unless the user asks.
                if (not E.Text.Modified) or ConfirmClose(E) then begin
                  CloseEditor(E);
                  Acted := True;
                end
                else E.KeepBuffer;
              end else E.KeepBuffer;
            end else if Answer = mrYes then begin
              if E.IsPython then begin E.Reload; FPythonDebug.Reloaded(Path) end else FDebug.ReloadEditor(E);
              if Assigned(EditorRecovery) then EditorRecovery.Forget(E);
              FLanguage.DocumentSaved(Path);
            end else E.KeepBuffer;
          end;
        except
          on Err: Exception do Statusbar.SimpleText := 'Could not reload ' + Path + '. ' + Err.Message;
        end;
      end;
      Dec(I);
    end;
  finally FCheckingDisk := False end;
  // Only a closed editor changes the active page (a reload must not restart Git or clangd work).
  if Acted then EditorPageChanged(Self);
end;

function TMainForm.DebugStore(const Owner: String): String;
begin
  if SameText(ExtractFileExt(Owner), '.dev') then Result := ChangeFileExt(Owner, '.layout')
  else Result := StandaloneStateFile(RecoveryConfig, Owner);
end;

procedure TMainForm.SaveDebugState;
var Values, Files: TStringList; I: Integer; E: TEditor; Path, Owner: String; Session: Boolean;
  procedure Store(const FileName, Root: String; WithSession: Boolean);
  begin
    Values.Clear;
    FDebug.ExportState(Values, Root, Files, WithSession);
    try
      if WithSession then WriteDebugSection(FileName, ['Breakpoint', 'Watch', 'Command'], Values)
      else WriteDebugSection(FileName, ['Breakpoint'], Values);
    except
      on Err: Exception do Statusbar.SimpleText := 'Could not save debugger state to ' + FileName + '. ' + Err.Message;
    end;
  end;
begin
  if not Assigned(FDebug) then Exit;
  Values := TStringList.Create;
  Files := TStringList.Create;
  try
    // The project's state is in memory only once it owns the session (SetDebugOwner).
    if Assigned(FProject) and SameFileName(FDebugOwner, FProject.FileName) then begin
      for Path in FProject.UnitFiles do Files.Add(Path);
      Store(DebugStore(FProject.FileName), FProject.Root, True);
    end;
    for I := 0 to EditorPageControlLeft.PageCount - 1 do begin
      E := TEditor(EditorPageControlLeft.Pages[I]);
      if E.IsPython or (E.FileName = '') or (Assigned(FProject) and FProject.HasFile(E.FileName)) then Continue;
      Files.Clear;
      Files.Add(E.FileName);
      Owner := E.FileName;
      Session := SameFileName(FDebugOwner, Owner);
      Store(DebugStore(Owner), '', Session);
    end;
  finally
    Files.Free;
    Values.Free;
  end;
end;

// Watches and GDB history belong to the open project, otherwise to the active file.
procedure TMainForm.SetDebugOwner(const Owner: String; Incoming: TDevProject);
var Values, Files: TStringList; Path, Root: String; I: Integer; E: TEditor; SameOwner: Boolean;
begin
  if not Assigned(FDebug) or FDebug.Running then Exit;
  SameOwner := SameFileName(Owner, FDebugOwner);
  if SameOwner and ((Incoming = nil) or (FProject = nil)) then Exit;
  SaveDebugState;
  FDebugOwner := Owner;
  if Owner = '' then Exit;
  Values := TStringList.Create;
  Files := TStringList.Create;
  try
    // Project switches leave the old source tabs open. Restore standalone
    // markers for tabs that become independent. On a reopen, keep the live
    // markers for units still in the same project even if its layout save failed.
    if Assigned(FProject) and Assigned(Incoming) then begin
      for Path in FProject.UnitFiles do
        if not SameOwner or not Incoming.HasFile(Path) then Files.Add(Path);
      if Files.Count > 0 then FDebug.ImportState(Values, '', Files, False);
      Files.Clear;
      for I := 0 to EditorPageControlLeft.PageCount - 1 do begin
        E := TEditor(EditorPageControlLeft.Pages[I]);
        if not E.IsPython and FProject.HasFile(E.FileName) and not Incoming.HasFile(E.FileName) then
          LoadFileDebugState(E.FileName);
      end;
    end;
    Root := '';
    if Assigned(Incoming) then begin
      for Path in Incoming.UnitFiles do
        if not SameOwner or not FProject.HasFile(Path) then Files.Add(Path);
      Root := Incoming.Root;
    end else Files.Add(Owner);
    if not SameOwner or (Files.Count > 0) then begin
      ReadDebugSection(DebugStore(Owner), Values);
      FDebug.ImportState(Values, Root, Files, not SameOwner);
    end;
  finally
    Files.Free;
    Values.Free;
  end;
end;

const LayoutKeys: array[0..4] of String = ('CursorCol=', 'CursorRow=', 'TopLine=', 'LeftChar=', 'FoldState=');

function TMainForm.LayoutStore(E: TEditor; out Section: String): String;
var Files: TArray<String>; I: Integer;
begin
  Result := '';
  Section := '';
  if (E = nil) or (E.FileName = '') then Exit;
  if Assigned(FProject) and FProject.HasFile(E.FileName) then begin
    Files := FProject.UnitFiles;
    for I := 0 to High(Files) do
      if SameFileName(Files[I], E.FileName) then begin
        Section := 'Editor_' + IntToStr(I);
        Exit(ChangeFileExt(FProject.FileName, '.layout'));
      end;
    Exit;
  end;
  Section := 'Editor';
  Result := StandaloneStateFile(RecoveryConfig, E.FileName);
end;

procedure TMainForm.SaveEditorLayout(E: TEditor);
var Store, Section: String; Values: TStringList; Line, Offset: Integer;
begin
  Store := LayoutStore(E, Section);
  if Store = '' then Exit;
  Values := TStringList.Create;
  try
    // Delphi's CursorCol counts UTF-16 characters, as the LSP offset does.
    if not E.LspCaret(Line, Offset) then begin
      Line := E.Text.CaretY - 1;
      Offset := E.Text.CaretX - 1;
    end;
    // A file outside a project gets a state file only when there is something to remember.
    if (Section = 'Editor') and not FileExists(Store) and (Line = 0) and (Offset = 0) and
      (E.FoldState = '') then Exit;
    Values.Add('CursorCol=' + IntToStr(Offset + 1));
    Values.Add('CursorRow=' + IntToStr(Line + 1));
    Values.Add('TopLine=' + IntToStr(E.Text.TopLine));
    Values.Add('LeftChar=' + IntToStr(E.Text.LeftChar));
    if E.FoldState <> '' then Values.Add('FoldState=' + E.FoldState);
    try
      WriteStateSection(Store, Section, LayoutKeys, Values);
    except
      on Err: Exception do Statusbar.SimpleText := 'Could not save the editor layout to ' + Store + '. ' + Err.Message;
    end;
  finally Values.Free end;
end;

procedure TMainForm.RestoreEditorLayout(E: TEditor);
var Store, Section: String; Values: TStringList; Row, Col: Integer;
begin
  Store := LayoutStore(E, Section);
  if (Store = '') or not FileExists(Store) then Exit;
  Values := TStringList.Create;
  try
    ReadStateSection(Store, Section, Values);
    if Values.Count = 0 then Exit;
    // Folds first: they decide which lines can show the caret.
    E.FoldState := Values.Values['FoldState'];
    Row := StrToIntDef(Values.Values['CursorRow'], 1);
    Col := StrToIntDef(Values.Values['CursorCol'], 1);
    // A file changed elsewhere may be shorter now: keep the caret inside the text.
    Row := Max(1, Min(Row, E.Text.Lines.Count));
    if not E.SetLspCaret(Row - 1, Max(0, Col - 1)) then E.SetLspCaret(Row - 1, 0);
    E.Text.TopLine := Max(1, StrToIntDef(Values.Values['TopLine'], E.Text.TopLine));
    E.Text.LeftChar := Max(1, StrToIntDef(Values.Values['LeftChar'], 1));
  finally Values.Free end;
end;

procedure TMainForm.SaveProjectLayout;
var Values: TStringList; Files: TArray<String>; I, J: Integer; E: TEditor; Store: String;
begin
  if not Assigned(FProject) then Exit;
  Store := ChangeFileExt(FProject.FileName, '.layout');
  Files := FProject.UnitFiles;
  Values := TStringList.Create;
  try
    Values.Delimiter := ',';
    for I := 0 to EditorPageControlLeft.PageCount - 1 do begin
      E := TEditor(EditorPageControlLeft.Pages[I]);
      for J := 0 to High(Files) do
        if (E.FileName <> '') and SameFileName(Files[J], E.FileName) then begin
          Values.Add(IntToStr(J));
          SaveEditorLayout(E);
        end;
    end;
    I := -1;
    if Assigned(Editor) then
      for J := 0 to High(Files) do
        if (Editor.FileName <> '') and SameFileName(Files[J], Editor.FileName) then I := J;
    Store := ChangeFileExt(FProject.FileName, '.layout');
    J := Values.Count;
    Values.Text := 'Order=' + Values.DelimitedText;
    if I >= 0 then Values.Add('Focused=' + IntToStr(I));
    // Nothing open and no layout yet: do not create a .layout just to say so.
    if (J = 0) and not FileExists(Store) then Exit;
    try
      WriteStateSection(Store, 'Editors', ['Order=', 'Focused='], Values);
    except
      on Err: Exception do Statusbar.SimpleText := 'Could not save the editor layout to ' + Store + '. ' + Err.Message;
    end;
  finally Values.Free end;
end;

// Reopen the units listed in [Editors] Order and focus [Editors] Focused (TProject.LoadLayout).
procedure TMainForm.RestoreProjectLayout;
var Values, Order: TStringList; Files: TArray<String>; I, N: Integer; E: TEditor;
begin
  if not Assigned(FProject) then Exit;
  Files := FProject.UnitFiles;
  Values := TStringList.Create;
  Order := TStringList.Create;
  try
    ReadStateSection(ChangeFileExt(FProject.FileName, '.layout'), 'Editors', Values);
    Order.CommaText := Values.Values['Order'];
    for I := 0 to Order.Count - 1 do begin
      N := StrToIntDef(Order[I], -1);
      if (N < 0) or (N > High(Files)) or not FileExists(Files[N]) then Continue;
      E := FindEditor(Files[N]);
      try
        if Assigned(E) then RestoreEditorLayout(E) else OpenFile(Files[N]);
      except
        on Err: Exception do Statusbar.SimpleText := 'Could not reopen ' + Files[N] + '. ' + Err.Message;
      end;
    end;
    N := StrToIntDef(Values.Values['Focused'], -1);
    if (N >= 0) and (N <= High(Files)) then begin
      E := FindEditor(Files[N]);
      if Assigned(E) then begin
        EditorPageControlLeft.ActivePage := E;
        EditorPageChanged(Self);
      end;
    end;
  finally
    Order.Free;
    Values.Free;
  end;
end;

procedure TMainForm.SaveLayouts;
var I: Integer; E: TEditor;
begin
  SaveProjectLayout;
  for I := 0 to EditorPageControlLeft.PageCount - 1 do begin
    E := TEditor(EditorPageControlLeft.Pages[I]);
    if not (Assigned(FProject) and FProject.HasFile(E.FileName)) then SaveEditorLayout(E);
  end;
end;

// Breakpoints of a single file opened outside the project (its watches load with ownership).
procedure TMainForm.LoadFileDebugState(const Path: String);
var Values, Files: TStringList;
begin
  if Path = '' then Exit;
  Values := TStringList.Create;
  Files := TStringList.Create;
  try
    ReadDebugSection(DebugStore(Path), Values);
    Files.Add(Path);
    FDebug.ImportState(Values, '', Files, False);
  finally
    Files.Free;
    Values.Free;
  end;
end;

function TMainForm.ConfirmClose(E: TEditor): Boolean;
begin
  Result := True;
  if E.Text.Modified then
    case SavePrompt(E.Caption) of
      mrYes: Result := SaveEditor(E, False);
      mrNo: Result := True;
      else Result := False;
    end;
end;

procedure TMainForm.FormCloseQuery(Sender: TObject; var CanClose: Boolean);
var I: Integer;
begin
  if FPythonDebug.Active then begin
    FPythonDebug.Stop;
    Statusbar.SimpleText := 'Stopping Python debugging. Close again when it finishes.';
    CanClose := False;
    Exit;
  end;
  if FExternalRunner.Running then begin
    FExternalRunner.Cancel;
    Statusbar.SimpleText := 'Stopping the external tool. Close again when it finishes.';
    CanClose := False;
    Exit;
  end;
  if FGit.Running then begin
    Statusbar.SimpleText := 'Wait for Git to finish before closing.';
    CanClose := False;
    Exit;
  end;
  CanClose := FBuild.Stage = bsIdle;
  if not CanClose then begin
    FBuild.Cancel;
    Statusbar.SimpleText := 'Stopping the active task. Close again when it finishes.';
    Exit;
  end;
  for I := 0 to EditorPageControlLeft.PageCount - 1 do
    if not ConfirmClose(TEditor(EditorPageControlLeft.Pages[I])) then begin
      CanClose := False;
      Exit;
    end;
  if Assigned(EditorRecovery) then EditorRecovery.Finish;
  SaveDebugState;
  SaveLayouts;
  // Exit closes everything: open files and the project go back on the Reopen list.
  for I := 0 to EditorPageControlLeft.PageCount - 1 do
    with TEditor(EditorPageControlLeft.Pages[I]) do
      if (FileName <> '') and not (Assigned(FProject) and FProject.HasFile(FileName)) then
        FRecent.Add(FileName);
  if Assigned(FProject) then FRecent.Add(FProject.FileName);
  StopTerminal;
  RememberFile('', True);
  if FFullScreen then SetFullScreen(False);
  SaveWindowState;
  ReleaseSpiderweb;
end;

// Delphi's [Options.WindowState] and panel sizes: the last size and place, if it is still
// on a monitor; panels no larger than half the window.
procedure TMainForm.RestoreWindowState;
var State: TWindowState; Usable: Boolean;
begin
  FPlacement := Default(TRect);
  try
    Usable := State.Load(FSettings);
  except
    on E: Exception do begin
      LogLine('Could not read the window position. ' + E.Message);
      Exit;
    end;
  end;
  if Usable then begin
    // The exact rectangle is set in FirstShow: LCL scales bounds set while it creates the form.
    Position := poDesigned;
    FPlacement := State.Normal;
    if State.Maximized then WindowState := wsMaximized;
  end;
  FPanelSizes := Classes.Point(State.ProjectWidth, State.OutputHeight);
end;

procedure TMainForm.SaveWindowState;
var State: TWindowState; Place: TWindowPlacement;
begin
  if not HandleAllocated then Exit;
  Place.length := SizeOf(Place);
  if not GetWindowPlacement(Handle, @Place) then Exit;
  State.Normal := Place.rcNormalPosition;
  State.Maximized := (Place.showCmd = SW_SHOWMAXIMIZED) or
    ((Place.showCmd = SW_SHOWMINIMIZED) and (Place.flags and WPF_RESTORETOMAXIMIZED <> 0));
  State.ProjectWidth := LeftPageControl.Width;
  State.OutputHeight := MessageControl.Height;
  try
    State.Save(FSettings);
  except
    on E: Exception do LogLine('Could not save the window position. ' + E.Message);
  end;
end;

// Window > Next / Previous (actNext, actPrev) and Swap Header/Source (actSwapHeaderSource):
// the file with the same name and the other kind of extension, in the editors, the folder or
// the project.
procedure TMainForm.WindowAction(Sender: TObject);
var N, I: Integer; Ext, Base, Path: String; Sources, Headers, Other: TArray<String>; U: TUnitInfo;
begin
  Sources := ['.cpp', '.c', '.cc', '.cxx', '.c++'];
  Headers := ['.h', '.hpp', '.hh', '.hxx', '.h++'];
  N := EditorPageControlLeft.PageCount;
  case TComponent(Sender).Tag of
    0, 1: if N > 1 then begin
      RevealSource;
      I := EditorPageControlLeft.ActivePageIndex;
      if TComponent(Sender).Tag = 0 then I := (I + 1) mod N else I := (I + N - 1) mod N;
      EditorPageControlLeft.ActivePageIndex := I;
      EditorPageChanged(Self);
    end;
    2: begin
      if (Editor = nil) or (Editor.FileName = '') then Exit;
      Ext := LowerCase(ExtractFileExt(Editor.FileName));
      if AnsiIndexText(Ext, Sources) >= 0 then Other := Headers
      else if AnsiIndexText(Ext, Headers) >= 0 then Other := Sources
      else begin
        Statusbar.SimpleText := 'Swap Header/Source works on C and C++ files.';
        Exit;
      end;
      Base := ChangeFileExt(Editor.FileName, '');
      for Ext in Other do begin
        Path := Base + Ext;
        if Assigned(FindEditor(Path)) or FileExists(Path) then begin OpenFile(Path); Exit end;
      end;
      // Project units with the same name in another folder.
      if Assigned(FProject) then
        for U in FProject.Units do
          if SameText(ChangeFileExt(ExtractFileName(U.Path), ''), ExtractFileName(Base)) and
             (AnsiIndexText(LowerCase(ExtractFileExt(U.Path)), Other) >= 0) and FileExists(U.Path) then begin
            OpenFile(U.Path);
            Exit;
          end;
      Statusbar.SimpleText := 'No matching header or source file for ' + ExtractFileName(Editor.FileName) + '.';
    end;
  end;
end;

// Edit > Insert, as Delphi's InsertItem: Date/Time, Comment Header, then the templates of
// codeinsertion.ini with a separator before each new section, and the template editor.
procedure TMainForm.RebuildInsert;
var I, J, Sep: Integer; Python, M: TMenuItem;
  procedure Add(const S: String; Id: Integer);
  var M: TMenuItem;
  begin
    M := TMenuItem.Create(FInsert);
    M.Caption := S;
    M.Tag := Id;
    if S <> '-' then M.OnClick := InsertAction;
    FInsert.Insert(FInsert.Count - 1, M);
  end;
begin
  // Keep the fixed commands alive for the shortcut manager.
  for J := FInsert.Count - 1 downto 0 do
    if (FInsert.Items[J] <> FInsertDate) and (FInsert.Items[J] <> FInsertHeader) and
       (FInsert.Items[J] <> FInsertConfig) then FInsert.Items[J].Free;
  Sep := -1;
  for I := 0 to FTemplates.Count - 1 do begin
    if SameText(FTemplates[I].Language, 'Python') then Continue;
    if (Sep < 0) or (FTemplates[I].Sep > Sep) then begin
      Add('-', -1);
      Sep := FTemplates[I].Sep;
    end;
    Add(StringReplace(FTemplates[I].Caption, '&', '&&', [rfReplaceAll]), 1000 + I);
    FInsert.Items[FInsert.Count - 1].Hint := FTemplates[I].Desc;
  end;
  Python := nil;
  for I := 0 to FTemplates.Count - 1 do
    if SameText(FTemplates[I].Language, 'Python') then begin
      if Python = nil then begin
        Add('-', -1);
        Python := TMenuItem.Create(FInsert);
        Python.Caption := '&Python Snippets';
        FInsert.Insert(FInsert.Count - 1, Python);
      end;
      M := TMenuItem.Create(Python);
      M.Caption := StringReplace(FTemplates[I].Caption, '&', '&&', [rfReplaceAll]);
      M.Tag := 1000 + I;
      M.Hint := FTemplates[I].Desc;
      M.OnClick := InsertAction;
      Python.Add(M);
    end;
  Add('-', -1);
end;

procedure TMainForm.InsertAction(Sender: TObject);
var Id: Integer; Stamp: String;
begin
  Id := TComponent(Sender).Tag;
  if Id = 2 then begin
    if FTemplatesLoadError <> '' then begin
      MessageDlg(FTemplatesLoadError, mtError, [mbOK], 0);
      Exit;
    end;
    with TCodeTemplatesDialog.Create(Self) do try
      if not Edit(FTemplates) then Exit;
    finally Free end;
    try
      FTemplates.Save(ExtractFilePath(FSettings) + TemplateSettings);
    except
      on E: Exception do MessageDlg('Could not save the code templates. ' + E.Message, mtError, [mbOK], 0);
    end;
    RebuildInsert;
    Exit;
  end;
  if Editor = nil then Exit;
  Stamp := FormatDateTime('dd/mm/yy hh:nn', Now);
  case Id of
    0: Editor.InsertTemplate(Stamp);
    1: Editor.InsertTemplate('/*'#13#10#9'Name: '#13#10#9'Copyright: '#13#10#9'Author: '#13#10 +
      #9'Date: ' + Stamp + #13#10#9'Description: '#13#10'*/'#13#10);
  else
    if Id - 1000 < FTemplates.Count then Editor.InsertTemplate(FTemplates[Id - 1000].Code);
  end;
end;

// The editor's context menu, as Delphi's EditorPopup: the main menu's own commands, copied
// when it opens so they share their handlers, state and current Insert templates. Keys are
// shown in the captions only, so they still run once, from the main menu.
procedure TMainForm.EditorPopupShow(Sender: TObject);
const
  Paths: array[0..24] of String = ('Edit|Undo', 'Edit|Redo', '-', 'Edit|Cut', 'Edit|Copy', 'Edit|Paste',
    'Edit|Select All', '-', 'Edit|Insert', 'Edit|Toggle Comment', '-', 'Search|Goto Declaration',
    'Search|Goto Implementation', 'Search|Find References', 'Search|Rename Symbol', '-',
    'Debug|Start Debugging', 'Debug|Stop Debugging', 'Debug|Debug Current Python File', '-',
    'Debug|Toggle Breakpoint', 'Debug|Add Watch', '-', 'Window|Swap Header/Source',
    'File|Open Containing Folder');
  function Plain(const S: String): String;
  begin
    Result := StringReplace(S, '&', '', [rfReplaceAll]);
    if Pos(#9, Result) > 0 then Result := Copy(Result, 1, Pos(#9, Result) - 1);
    if EndsStr('...', Result) then SetLength(Result, Length(Result) - 3);
  end;
  function Find(const Path: String): TMenuItem;
  var Parts: TArray<String>; Level: TMenuItem; Part: String; I: Integer;
  begin
    Result := nil;
    Level := MainMenu.Items;
    Parts := Path.Split(['|']);
    for Part in Parts do begin
      Result := nil;
      for I := 0 to Level.Count - 1 do
        if SameText(Plain(Level.Items[I].Caption), Part) then begin
          Result := Level.Items[I];
          Break;
        end;
      if Result = nil then Exit;
      Level := Result;
    end;
  end;
  procedure CopyItem(Source, Parent: TMenuItem);
  var M: TMenuItem; I: Integer;
  begin
    M := TMenuItem.Create(FEditorPopup);
    M.Caption := Source.Caption;
    if (Source.ShortCut <> 0) and (Pos(#9, M.Caption) = 0) then
      M.Caption := M.Caption + #9 + ShortCutToText(Source.ShortCut);
    M.Tag := Source.Tag;
    M.Hint := Source.Hint;
    M.Enabled := Source.Enabled;
    M.Checked := Source.Checked;
    M.OnClick := Source.OnClick;
    Parent.Add(M);
    for I := 0 to Source.Count - 1 do CopyItem(Source.Items[I], M);
  end;
var Path: String; Source: TMenuItem; M: TMenuItem;
begin
  FEditorPopup.Items.Clear;
  for Path in Paths do
    if Path = '-' then begin
      // No separator first, last or twice.
      if (FEditorPopup.Items.Count > 0) and not FEditorPopup.Items[FEditorPopup.Items.Count - 1].IsLine then begin
        M := TMenuItem.Create(FEditorPopup);
        M.Caption := '-';
        FEditorPopup.Items.Add(M);
      end;
    end else begin
      Source := Find(Path);
      if Assigned(Source) and Source.Visible then CopyItem(Source, FEditorPopup.Items);
    end;
  if (FEditorPopup.Items.Count > 0) and FEditorPopup.Items[FEditorPopup.Items.Count - 1].IsLine then
    FEditorPopup.Items[FEditorPopup.Items.Count - 1].Free;
  // New submenus (Insert) get the style's background too.
  DarkMenu(FEditorPopup, FPrefs.InterfaceStyle = 10);
end;

procedure TMainForm.AboutAction(Sender: TObject);
var I: Integer; Sets: String;
begin
  Sets := '';
  for I := 0 to cmbCompilers.Items.Count - 1 do Sets := Sets + LineEnding + '  ' + cmbCompilers.Items[I];
  if Sets = '' then Sets := LineEnding + '  (none found)';
  MessageDlg('About ' + LAPIS, LAPIS + ' ' + LAPIS_VERSION + LineEnding +
    'Based on Dev-C++ ' + DEVCPP_VERSION + ' (Bloodshed Software, Orwell, Embarcadero).' + LineEnding +
    'Free software under the GNU General Public License, version 2 or later.' + LineEnding +
    'Windows x64  |  Lazarus and Free Pascal  |  ' + DistributionName + LineEnding +
    'Settings: ' + FSettings + LineEnding + LineEnding +
    'Compiler sets:' + Sets + LineEnding + LineEnding + LAPIS_URL, mtInformation, [mbOK], 0);
end;

procedure TMainForm.LoadReopen;
begin
  FReopenLoadError := '';
  try
    CheckMenuSettingsPath(FSettings);
    FRecent.Load(FSettings);
  except
    on E: Exception do begin
      FReopenLoadError := MenuSettingsLoadError('the Reopen list', FSettings, E.Message);
      LogLine(FReopenLoadError);
    end;
  end;
  RebuildReopen;
end;

// File > Reopen: projects first, then files, numbered as Delphi's RebuildMRU.
procedure TMainForm.RebuildReopen;
var Item: TMenuItem; Shown: TArray<String>; I: Integer;
begin
  FReopen.Clear;
  Shown := FRecent.Shown;
  for I := 0 to High(Shown) do begin
    Item := TMenuItem.Create(FReopen);
    Item.Caption := Format('&%1x %s', [I, Shown[I]]);
    Item.Hint := Shown[I];
    Item.OnClick := ReopenClick;
    FReopen.Add(Item);
  end;
  if Length(Shown) > 0 then FReopen.AddSeparator;
  Item := TMenuItem.Create(FReopen);
  Item.Caption := '&Clear History';
  Item.Tag := 12;
  Item.OnClick := FileAction;
  Item.Enabled := Length(Shown) > 0;
  FReopen.Add(Item);
end;

// Add (closed) or remove (opened) a path, then save [History]; '' only saves.
procedure TMainForm.RememberFile(const Path: String; Add: Boolean);
begin
  if not Assigned(FRecent) then Exit;
  if Path <> '' then
    if Add then FRecent.Add(Path) else FRecent.Remove(Path);
  if FReopenLoadError <> '' then Statusbar.SimpleText := FReopenLoadError
  else begin
    try
      FRecent.Save(FSettings);
    except
      on E: Exception do Statusbar.SimpleText := 'Could not save the Reopen list. ' + E.Message;
    end;
  end;
  RebuildReopen;
end;

procedure TMainForm.ReopenClick(Sender: TObject);
var Path: String;
begin
  Path := TMenuItem(Sender).Hint;
  if not FileExists(Path) then begin
    MessageDlg(Path + ' no longer exists.', mtWarning, [mbOK], 0);
    RememberFile(Path, False);
    Exit;
  end;
  OpenFile(Path);
end;

// Close All (Keep = nil) and Close All Except This: one by one, asking about changes,
// stopping when one is not closed (Cancel). Project units close as other files.
function TMainForm.CloseEditors(Keep: TEditor): Boolean;
var I: Integer; E: TEditor;
begin
  Result := False;
  I := EditorPageControlLeft.PageCount - 1;
  while I >= 0 do begin
    E := TEditor(EditorPageControlLeft.Pages[I]);
    if E <> Keep then begin
      if not ConfirmClose(E) then Exit;
      CloseEditor(E);
    end;
    Dec(I);
    if I >= EditorPageControlLeft.PageCount then I := EditorPageControlLeft.PageCount - 1;
  end;
  Result := True;
end;

procedure TMainForm.FileAction(Sender: TObject);
var D: TOpenDialog; E: TEditor; I: Integer;
begin
  E := Editor;
  case TComponent(Sender).Tag of
    13: begin
      OpenFile('');
      Editor.SetPython(True);
      StyleEditor(Editor);
      RefreshTree;
    end;
    0: if Assigned(FProject) and NewUnitPrompt() then NewProjectUnit else OpenFile('');
    1: begin
      D := TOpenDialog.Create(Self);
      try
        D.Filter := 'All files (*.*)|*.*|Python (*.py;*.pyw;*.pyi)|*.py;*.pyw;*.pyi|C/C++|*.c;*.cpp;*.cc;*.cxx;*.h;*.hpp|Projects|*.dev';
        D.Options := D.Options + [ofFileMustExist];
        if D.Execute then OpenFile(D.FileName);
      finally D.Free end;
    end;
    2, 3: if E <> nil then SaveEditor(E, TComponent(Sender).Tag = 3);
    4: if (E <> nil) and ConfirmClose(E) then begin
      CloseEditor(E);
      RefreshTree;
      EditorPageChanged(Self);
    end;
    5: Close;
    6: NewProject;
    7: if ConfirmCloseProject then CloseProject;
    8: for I := 0 to EditorPageControlLeft.PageCount - 1 do begin
      E := TEditor(EditorPageControlLeft.Pages[I]);
      if (E.Text.Modified or (E.FileName = '')) and not SaveEditor(E, False) then Break;
    end;
    9, 10: begin
      if TComponent(Sender).Tag = 9 then CloseEditors(nil) else CloseEditors(E);
      RefreshTree;
      EditorPageChanged(Self);
    end;
    11: if (E <> nil) and (E.FileName <> '') then
      ShellExecuteW(Handle, 'open', 'explorer.exe',
        PWideChar(UTF8Decode('/select,"' + E.FileName + '"')), nil, 1 {SW_SHOWNORMAL})
    else Statusbar.SimpleText := 'Save the file first.';
    12: begin
      FRecent.Clear;
      RememberFile('', True);
    end;
  end;
end;

// Search > Find, Replace and Search Again (actFind, actReplace, actSearchAgain).
procedure TMainForm.SearchAction(Sender: TObject);
var
  D: TSearchDialog;
  S: TSearchSettings;
  Id, Count: Integer;
  R: TModalResult;
  Ed: TSynEdit;
  procedure Remember(List: TStringList; const Value: String);
  begin
    if (Value <> '') and (List.IndexOf(Value) < 0) then List.Insert(0, Value);
  end;
begin
  if Editor = nil then Exit;
  Ed := Editor.Text;
  Id := TComponent(Sender).Tag;
  S := FSearch;
  R := mrOK;
  if (Id in [2, 3]) and (S.Find <> '') then begin
    // Like actSearchAgainExecute (and actRevSearchAgainExecute): from the cursor.
    S.EntireScope := False;
    S.Backward := Id = 3;
  end else begin
    if Id in [2, 3] then Id := 0;
    if Ed.SelAvail and (Ed.BlockBegin.Y = Ed.BlockEnd.Y) then S.Find := Ed.SelText;
    D := TSearchDialog.CreateFor(Id = 1, S, FFindHistory, FReplaceHistory);
    try
      R := D.ShowModal;
      if not (R in [mrOK, mrAll]) then Exit;
      D.Read(S);
    finally D.Free end;
    Remember(FFindHistory, S.Find);
    if Id = 1 then Remember(FReplaceHistory, S.Replace);
    FSearch := S;
    // The dialog's options become the defaults for the next session.
    if (FPrefs.FindCase <> S.MatchCase) or (FPrefs.FindWords <> S.WholeWord) or
       ((Id = 1) and (FPrefs.FindPrompt <> S.Prompt)) or (FPrefs.FindBackward <> S.Backward) or
       (FPrefs.FindEntire <> S.EntireScope) then begin
      FPrefs.FindCase := S.MatchCase;
      FPrefs.FindWords := S.WholeWord;
      if Id = 1 then FPrefs.FindPrompt := S.Prompt;
      FPrefs.FindBackward := S.Backward;
      FPrefs.FindEntire := S.EntireScope;
      try
        FPrefs.Save(FSettings);
      except
        on E: Exception do Statusbar.SimpleText := 'Could not save the Find options. ' + E.Message;
      end;
    end;
  end;
  try
    Count := RunSearch(Ed, S, Id = 1, R = mrAll);
  except on E: Exception do begin
    MessageDlg(E.Message, mtError, [mbOK], 0);
    Exit;
  end end;
  if Count = 0 then begin
    Statusbar.SimpleText := Format(NotFoundText, [S.Find]);
    MessageDlg(Format(NotFoundText, [S.Find]), mtInformation, [mbOK], 0);
  end
  else if Id = 1 then
    Statusbar.SimpleText := Format('Replaced %d occurrence(s).', [Count]);
  if Showing and Ed.CanFocus then Ed.SetFocus;
end;

procedure TMainForm.CloseEditor(E: TEditor);
begin
  if (E.FileName <> '') and not (Assigned(FProject) and FProject.HasFile(E.FileName)) then
    RememberFile(E.FileName, True);
  SaveDebugState;
  SaveEditorLayout(E);
  if Assigned(EditorRecovery) then EditorRecovery.Forget(E);
  FLanguage.DocumentClosed(E.FileName);
  if E.IsPython then FPythonDebug.Reloaded(E.FileName);
  E.Free;
end;

// Ask about every modified project file before closing any editor.
function TMainForm.ConfirmCloseProject: Boolean;
var I: Integer; E: TEditor;
begin
  if FProject = nil then Exit(True);
  Result := False;
  if (FBuild.Stage <> bsIdle) or FDebug.Running or FGit.Running then begin
    Statusbar.SimpleText := 'Wait until building, debugging and Git finish.';
    Exit;
  end;
  for I := 0 to EditorPageControlLeft.PageCount - 1 do begin
    E := TEditor(EditorPageControlLeft.Pages[I]);
    if FProject.HasFile(E.FileName) and not ConfirmClose(E) then Exit;
  end;
  Result := True;
end;

procedure TMainForm.CloseProject;
var I: Integer; E: TEditor; OldRoot: String;
begin
  if FProject = nil then Exit;
  SaveProjectLayout;
  for I := EditorPageControlLeft.PageCount - 1 downto 0 do begin
    E := TEditor(EditorPageControlLeft.Pages[I]);
    if FProject.HasFile(E.FileName) then CloseEditor(E);
  end;
  SaveDebugState;
  FDebugOwner := '';
  RememberFile(FProject.FileName, True);
  OldRoot := FProject.Root;
  FreeAndNil(FProject);
  FLanguage.ProjectDir := '';
  FLanguage.SettingsChanged(OldRoot);
  LeftProjectSheet.Caption := 'Project';
  RefreshTree;
  EditorPageChanged(Self);
end;

// Port of actNewProjectExecute. Unlike the Delphi IDE, which keeps the new units in unsaved
// editors, the units and the .dev are written at once so the project can be reopened and built.
procedure TMainForm.NewProject;
var
  D: TNewProjectDialog;
  S: TSaveDialog;
  Path, Settings: String;
  Values: TCompilerOptionsValues;
  Created: TStringList;
  ReplaceProject: Boolean;
begin
  if (FBuild.Stage <> bsIdle) or FDebug.Running then begin
    Statusbar.SimpleText := 'Wait until building and debugging finish.';
    Exit;
  end;
  D := TNewProjectDialog.CreateFor(TemplateDirectory, FPrefs.DefCpp, FProjectNumber + 1, cmbCompilers.Text);
  try
    if D.ShowModal <> mrOK then Exit;
    ReplaceProject := Assigned(FProject) and not D.SourceOnly;
    if ReplaceProject then begin
      if MessageDlg(Format('Close %s and start new project?', [ExtractFileName(FProject.FileName)]),
        mtConfirmation, [mbYes, mbNo], 0) <> mrYes then Exit;
    end;
    S := TSaveDialog.Create(Self);
    try
      S.InitialDir := ProjectDirectory;
      D.ConfigureDestination(S);
      if not S.Execute then Exit;
      Path := ExpandFileName(S.FileName);
    finally S.Free end;
    if ReplaceProject and not ConfirmCloseProject then Exit;
    Values := nil;
    if cmbCompilers.ItemIndex >= 0 then
      SetLength(Values, TdevCompilerSet(cmbCompilers.Items.Objects[cmbCompilers.ItemIndex]).OptionCount);
    Settings := Values.ToString;
    Created := TStringList.Create;
    try
      try
        CreateNewProject(D.Template.FileName, Path, D.ProjectName, D.UseCpp, Settings, Created, D.SourceOnly);
      except on E: Exception do begin
        MessageDlg(E.Message, mtError, [mbOK], 0);
        Statusbar.SimpleText := 'No project created.';
        Exit;
      end end;
    finally Created.Free end;
    // Keep the project and its editors open until the new files exist.
    if ReplaceProject then CloseProject;
    Inc(FProjectNumber);
    OpenFile(Path);
    Statusbar.SimpleText := 'Created ' + Path;
    if D.MakeDefault and (FPrefs.DefCpp <> D.UseCpp) then begin
      FPrefs.DefCpp := D.UseCpp;
      try
        FPrefs.Save(FSettings);
      except on E: Exception do begin
        FPrefs.DefCpp := not D.UseCpp;
        MessageDlg('Project created. Could not save the default language. ' + E.Message, mtWarning, [mbOK], 0);
      end end;
    end;
  finally D.Free end;
end;

procedure TMainForm.EditAction(Sender: TObject);
begin
  if Editor = nil then Exit;
  case TComponent(Sender).Tag of
    0: Editor.Text.Undo;
    1: Editor.Text.Redo;
    2: Editor.Text.CutToClipboard;
    3: Editor.Text.CopyToClipboard;
    4: Editor.Text.PasteFromClipboard;
    5: Editor.Text.SelectAll;
    6: Editor.Fold(fcCollapseAll);
    7: Editor.Fold(fcExpandAll);
    8: Editor.Fold(fcCollapseCurrent);
    9: Editor.Fold(fcExpandCurrent);
    10: Editor.Comment(ccComment);
    11: Editor.Comment(ccUncomment);
    12: Editor.Comment(ccToggle);
    13: Editor.Comment(ccInline);
    14: Editor.Text.CommandProcessor(ecBlockIndent, #0, nil);
    15: Editor.Text.CommandProcessor(ecBlockUnindent, #0, nil);
    16: Editor.Text.CommandProcessor(ecDeleteLine, #0, nil);
    17: Editor.Text.CommandProcessor(ecDuplicateLine, #0, nil);
    18: Editor.MoveLines(-1);
    19: Editor.MoveLines(1);
    101..109: Editor.Text.CommandProcessor(ecToggleMarker0 + TComponent(Sender).Tag - 100, #0, nil);
    201..209: Editor.Text.CommandProcessor(ecGotoMarker0 + TComponent(Sender).Tag - 200, #0, nil);
  end;
end;

procedure TMainForm.FormatAction(Sender: TObject);
var Err: String;
begin
  if Sender = FFormatOnSave then begin
    FPrefs.FormatOnSave := not FFormatOnSave.Checked;
    FPrefs.Save(FSettings);
    FFormatOnSave.Checked := FPrefs.FormatOnSave;
    Exit;
  end;
  if Assigned(Editor) and Editor.IsPython then begin
    Statusbar.SimpleText := 'Clang-format is for C and C++ sources.';
    Exit;
  end;
  if (Editor <> nil) and not ClangFormatEditor(Editor, Err) then
    MessageDlg(Err, mtWarning, [mbOK], 0);
end;

procedure TMainForm.ThemeAction(Sender: TObject);
begin
  FPrefs.SystemStyle := False;
  FPrefs.Dark := TComponent(Sender).Tag = 1;
  FPrefs.Scheme := 14 + Ord(FPrefs.Dark);
  // A new scheme starts without token changes, as choosing a scheme in Delphi's Editor Options.
  FPrefs.Tokens := Default(TTokenStyles);
  FPrefs.Save(FSettings);
  ApplyTheme;
end;

procedure TMainForm.StyleEditor(E: TEditor);
begin
  E.SetScheme(FPrefs.Scheme, FPrefs.Tokens);
  E.Text.Font.Name := FPrefs.EditorFont;
  E.Text.Font.Size := FPrefs.EditorSize;
  if E.IsPython then E.Text.TabWidth := FPrefs.PythonTab
  else E.Text.TabWidth := FPrefs.EditorTab;
  E.Text.RightEdge := FPrefs.Ruler;
  if FPrefs.AutoIndent then E.Text.Options := E.Text.Options + [eoAutoIndent]
  else E.Text.Options := E.Text.Options - [eoAutoIndent];
  if (E.IsPython and FPrefs.PythonSpaces) or (not E.IsPython and FPrefs.Spaces) then E.Text.Options := E.Text.Options + [eoTabsToSpaces]
  else E.Text.Options := E.Text.Options - [eoTabsToSpaces];
  E.Text.Gutter.LineNumberPart.Visible := FPrefs.LineNumbers;
  E.HighlightLine := FPrefs.HighlightLine;
  E.CloseBrackets := FPrefs.CloseBrackets;
end;

procedure TMainForm.FormVisible(Sender: TObject; Form: TCustomForm);
begin
  if not Form.Visible then Exit;
  ThemeControls(Form, FPrefs.InterfaceStyle);
  // The window (and its title bar) usually exists only after this event: theme it again then.
  if not Form.HandleAllocated then Application.QueueAsyncCall(ThemeShownForm, PtrInt(Form));
end;

procedure TMainForm.ThemeShownForm(Data: PtrInt);
var I: Integer;
begin
  // Only a form that still exists: a dialog may have closed before this runs.
  for I := 0 to Screen.CustomFormCount - 1 do
    if PtrInt(Screen.CustomForms[I]) = Data then begin
      if Screen.CustomForms[I].Visible then ThemeControls(Screen.CustomForms[I], FPrefs.InterfaceStyle);
      Exit;
    end;
end;

procedure TMainForm.ApplyTheme;
var I: Integer;
begin
  FIcons.ApplyTheme(FPrefs.InterfaceStyle = 10);
  for I := 0 to EditorPageControlLeft.PageCount - 1 do
    StyleEditor(TEditor(EditorPageControlLeft.Pages[I]));
  ThemeControls(Self, FPrefs.InterfaceStyle);
  if FTerminal <> nil then
    if FPrefs.Dark then FTerminal.SetTheme(RGBToColor(30, 30, 30), RGBToColor(220, 220, 220))
    else FTerminal.SetTheme(clWhite, clBlack);
  for I := 0 to Screen.CustomFormCount - 1 do
    if Screen.CustomForms[I] <> Self then FormVisible(Self, Screen.CustomForms[I]);
end;

procedure TMainForm.DebugAction(Sender: TObject);
var Id: Integer; Py: Boolean;
begin
  Id := TComponent(Sender).Tag;
  Py := Assigned(Editor) and Editor.IsPython;
  if Id in [0,17] then begin
    if FPythonDebug.Active then begin
      if (Id=0) and (Sender = FDebugButton) then FPythonDebug.Stop;
      Exit;
    end;
    if Py or (Id=17) or ((Editor=nil) and (ActivePython<>nil)) then StartPythonDebug(Id=17)
    else ExecuteActionClick(Sender);
    Exit;
  end;
  if Id=1 then begin
    if Py then FPythonDebug.Toggle(Editor.FileName,Editor.Text.CaretY)
    else FDebug.Execute(Sender);
  end else if FPythonDebug.Active then FPythonDebug.Action(Id)
  else if (Id<=14) and (FDebug.Running or not Py) then FDebug.Execute(Sender);
end;

procedure TMainForm.StartPythonDebug(CurrentFile: Boolean);
var E, Other: TEditor; P: TPythonFolder; Script, Root, BreakpointRoot, Exe, Dir: String;
  Settings: TPythonSettings; I, J: Integer;
begin
  if (FBuild.Stage<>bsIdle) or FDebug.Running or FPythonDebug.Active then begin
    Statusbar.SimpleText := 'Stop the current build, program or debugger first.';
    Exit;
  end;
  E := Editor;
  if ((E=nil) and (CurrentFile or (ActivePython=nil))) or
     ((E<>nil) and not E.IsPython) then begin
    Statusbar.SimpleText := 'Select a Python project or open a Python file first.';
    Exit;
  end;
  try
    if (E<>nil) and ((E.FileName='') or E.Text.Modified) then begin
      if MessageDlg('Save the current Python file before debugging?',mtConfirmation,[mbYes,mbCancel],0)<>mrYes then Exit;
      if not SaveEditor(E,False) then Exit;
      if not E.IsPython then begin Statusbar.SimpleText := 'Saved as a non-Python file. Start again with its own tools.'; Exit end;
    end;
    P := ActivePython;
    if CurrentFile or (P=nil) then begin
      Script := E.FileName;
      Root := PythonRoot(Script);
      BreakpointRoot := PythonBreakpointRoot(Script);
    end else begin
      Script := P.Project.Entry;
      Root := P.Project.Root;
      BreakpointRoot := Root;
    end;
    if Script='' then raise Exception.Create('Set a Python entry point before running this project.');
    if not FileExists(Script) then raise Exception.Create('The entry point is missing: '+Script+'. Set another with Execute > Set Python Entry Point.');
    Settings.Load(ExtractFileDir(FSettings),Root);
    Exe := DebugInterpreter(Settings);
    Dir := PythonWorkDir(Settings);
    if MessageDlg('Debugging executes this program and its imports. Continue only if you trust them.'+
      LineEnding+Script+LineEnding+'Interpreter: '+Exe+LineEnding+'Working directory: '+Dir,
      mtWarning,[mbYes,mbNo],0,mbNo)<>mrYes then Exit;
    for I := 0 to EditorPageControlLeft.PageCount-1 do begin
      Other := TEditor(EditorPageControlLeft.Pages[I]);
      if (Other.FileName<>'') and Other.Text.Modified and
        StartsText(IncludeTrailingPathDelimiter(Root),Other.FileName) then begin
        case MessageDlg('Save modified files in this root before debugging? Choosing No uses files on disk.'+LineEnding+Root,
          mtConfirmation,[mbYes,mbNo,mbCancel],0) of
          mrCancel: Exit;
          mrNo: Break;
          mrYes: begin
            for J := 0 to EditorPageControlLeft.PageCount-1 do begin
              Other := TEditor(EditorPageControlLeft.Pages[J]);
              if (Other.FileName<>'') and Other.Text.Modified and
                StartsText(IncludeTrailingPathDelimiter(Root),Other.FileName) and not SaveEditor(Other,False) then Exit;
            end;
            Break;
          end;
        end;
      end;
    end;
    FPythonDebug.Start(Settings,Script,Dir,PythonDebugKit,FPrefs.CaptureOutput,BreakpointRoot);
  except
    on Err: Exception do begin
      Statusbar.SimpleText := Err.Message;
      LogLine(Err.Message);
      FPythonDebug.ReportError(Err.Message);
    end;
  end;
end;

procedure TMainForm.ExecuteActionClick(Sender: TObject);
var Id, I, J: Integer; E, Other: TEditor; Project: TDevProject;
begin
  Id := TComponent(Sender).Tag;
  if Id = 5 then begin FBuild.Cancel; Exit end;
  if Id=0 then Id := 6;
  if FPythonDebug.Active then begin Statusbar.SimpleText := 'Stop Python debugging before rebuilding or running.'; Exit end;
  if (Assigned(Editor) and Editor.IsPython) or (Id = 9) or
     ((Editor=nil) and (Id in [2,6]) and (ActivePython <> nil)) then begin
    RunPython(Id);
    Exit;
  end;
  if Id = 6 then Id := Ord(baDebug) + 1
  else if Id = 7 then Id := Ord(baSyntax) + 1
  else if Id = 8 then Id := Ord(baClean) + 1;
  if FDebug.Running then begin Statusbar.SimpleText := 'Stop debugging before rebuilding.'; Exit end;
  if (FBuild.Stage <> bsIdle) or (Editor = nil) then Exit;
  I := cmbCompilers.ItemIndex;
  if I < 0 then begin LogLine('No active compiler. Select one or open Tools > Toolchain Setup.'); Exit end;
  if not TdevCompilerSet(cmbCompilers.Items.Objects[I]).Available then begin
    cmbCompilers.ItemIndex := ResolveCompiler(cmbCompilers.Items, '', -2);
    ProfileChanged(Self);
    Statusbar.SimpleText := 'Compiler missing. Review the selection in Tools > Toolchain Setup before building.';
    LogLine(Statusbar.SimpleText);
    Exit;
  end;
  E := Editor;
  if (E.FileName = '') or E.Text.Modified then
    if not SaveEditor(E, False) then Exit;
  Project := nil;
  if Assigned(FProject) and FProject.HasFile(E.FileName) then begin
    Project := FProject;
    for J := 0 to EditorPageControlLeft.PageCount - 1 do begin
      Other := TEditor(EditorPageControlLeft.Pages[J]);
      if Other.Text.Modified and Project.HasFile(Other.FileName) and not SaveEditor(Other, False) then Exit;
    end;
  end;
  MessageControl.ActivePage := LogSheet;
  FMessages.Clear;
  LogOutput.Clear;
  try
    if FLanguage.Profile <> cmbCompilers.Items.Objects[I] then ProfileChanged(Self);
    FBuild.Start(TdevCompilerSet(cmbCompilers.Items.Objects[I]), E.FileName, TBuildAction(Id - 1), Project);
    // Clean of files finishes at once and has already reported.
    if FBuild.Stage <> bsIdle then Statusbar.SimpleText := 'Running...';
    UpdateLanguageCommands;
  except
    on Err: Exception do begin
      LogLine(Err.Message);
      Statusbar.SimpleText := 'Failed';
    end;
  end;
end;

// Python runs directly. Compile-only commands explain that instead of reaching a compiler.
procedure TMainForm.RunPython(Id: Integer);
var E, Other: TEditor; Settings: TPythonSettings; J: Integer; Script, Hint, Version: String; P: TPythonFolder;
begin
  if FBuild.Stage <> bsIdle then begin
    Statusbar.SimpleText := 'A program or build is running. Stop it with Execute > Abort first.';
    Exit;
  end;
  case Id of
    1, 4, 7, 8: begin Statusbar.SimpleText := 'Python needs no compilation. Use Execute > Run (F10).'; Exit end;
    6: begin StartPythonDebug(False); Exit end;
  end;
  E := Editor;
  if Assigned(E) and (E.IsPython or (Id = 9)) then begin
    if not E.IsPython then begin
      Statusbar.SimpleText := 'Run Current Python File needs a Python file.';
      Exit;
    end;
    if ((E.FileName = '') or E.Text.Modified) and not SaveEditor(E, False) then Exit;
    if not E.IsPython then begin
      Statusbar.SimpleText := 'Saved as a non-Python file. Run again to use its own tools.';
      Exit;
    end;
  end else if Id = 9 then begin
    Statusbar.SimpleText := 'Run Current Python File needs a Python file.';
    Exit;
  end;
  P := ActivePython;
  if (Id <> 9) and (P <> nil) then Script := P.Project.Entry
  else if Assigned(E) and E.IsPython and (E.FileName <> '') then Script := E.FileName
  else begin
    Statusbar.SimpleText := 'Select a Python project or open a Python file first.';
    Exit;
  end;
  if Script = '' then begin
    Statusbar.SimpleText := 'Set a Python entry point before running this project.';
    Exit;
  end;
  if not FileExists(Script) then begin
    Statusbar.SimpleText := 'The entry point is missing: ' + Script + '. Set another with Execute > Set Python Entry Point.';
    LogLine(Statusbar.SimpleText);
    Exit;
  end;
  if (Id <> 9) and (P <> nil) then Settings.Load(ExtractFileDir(FSettings), P.Project.Root)
  else Settings.Load(ExtractFileDir(FSettings), PythonRoot(Script));
  P := PythonOwner(Script);
  Hint := '';
  if (P <> nil) and SameFileName(P.Project.Root, Settings.Root) then Hint := P.Project.Hint;
  if not SelectedPythonUsable(Settings) and
     ((SuggestedPython(Settings.Root, Hint) <> '') or (Hint <> '') or
       DirectoryExists(IncludeTrailingPathDelimiter(Settings.Root) + '.venv')) then begin
    if Hint = '' then Hint := SuggestedPython(Settings.Root, Hint)
    else if SuggestedPython(Settings.Root, Hint) <> '' then Hint := SuggestedPython(Settings.Root, Hint);
    if not ChooseInterpreter(Settings, Version, Hint) then begin
      Statusbar.SimpleText := 'Python run cancelled. Select a trusted interpreter in Tools > Python Interpreter.';
      Exit;
    end;
    FLanguage.PythonChanged(Settings.Root);
  end;
  // Imported modules of the same root run from disk: save them too, as a project build would.
  for J := 0 to EditorPageControlLeft.PageCount - 1 do begin
    Other := TEditor(EditorPageControlLeft.Pages[J]);
    if (Other <> E) and Other.IsPython and Other.Text.Modified and (Other.FileName <> '') and
       StartsText(IncludeTrailingPathDelimiter(Settings.Root), Other.FileName) and
       not SaveEditor(Other, False) then Exit;
  end;
  MessageControl.ActivePage := LogSheet;
  FMessages.Clear;
  LogOutput.Clear;
  try
    FBuild.RunPython(Settings.Executable, Script, Settings.Args, PythonWorkDir(Settings), Settings.Env);
    UpdateLanguageCommands;
    Statusbar.SimpleText := 'Running ' + ExtractFileName(Script) + '...';
  except
    on Err: Exception do begin
      LogLine(Err.Message);
      Statusbar.SimpleText := Err.Message;
    end;
  end;
end;

// Program output arrives in batches. Build output is parsed line by line as before; run
// output goes into the log with one edit-control call per batch, and the log keeps only
// its most recent part so a program that prints without end cannot exhaust memory.
constructor TPythonFolder.Create(const Folder: String);
begin
  inherited Create;
  Files := TStringList.Create;
  Nodes := TFPList.Create;
  Project.Load(Folder);
  PythonFolderFiles(Project.Root, Files);
  Watch := TPythonFolderWatch.Create(Project.Root);
end;

destructor TPythonFolder.Destroy;
begin
  if Watch <> nil then Watch.Stop;
  Watch := nil;
  Nodes.Free;
  Files.Free;
  inherited Destroy;
end;

function TMainForm.PythonOwner(const Path: String): TPythonFolder;
var I, L: Integer; P: TPythonFolder; Full: String;
begin
  Result := nil;
  if Path = '' then Exit;
  Full := ExpandFileName(Path);
  L := 0;
  for I := 0 to FPythonFolders.Count - 1 do begin
    P := TPythonFolder(FPythonFolders[I]);
    if (SameFileName(Full, P.Project.Root) or StartsText(IncludeTrailingPathDelimiter(P.Project.Root), Full)) and
       (Length(P.Project.Root) > L) then begin
      Result := P;
      L := Length(P.Project.Root);
    end;
  end;
end;

function TMainForm.PythonBreakpointRoot(const Path: String): String;
var P: TPythonFolder;
begin
  if Path='' then Exit('');
  P := PythonOwner(Path);
  if Assigned(P) then Result := P.Project.Root
  else Result := PythonRoot(Path);
end;

function TMainForm.ActivePython: TPythonFolder;
var I: Integer; P: TPythonFolder;
begin
  Result := nil;
  if Assigned(Editor) and Editor.IsPython and (Editor.FileName<>'') then
    Exit(PythonOwner(Editor.FileName));
  if ProjectView.Selected = nil then Exit;
  for I := 0 to FPythonFolders.Count - 1 do begin
    P := TPythonFolder(FPythonFolders[I]);
    if (P.RootNode = ProjectView.Selected) or (P.Nodes.IndexOf(ProjectView.Selected) >= 0) then Exit(P);
  end;
end;

function TMainForm.PythonFolderValue: TPythonProject;
var P: TPythonFolder;
begin
  Result := Default(TPythonProject);
  P := ActivePython;
  if P <> nil then Result := P.Project;
end;

procedure TMainForm.UpdatePythonFiles(Folder: TPythonFolder; Files: TStrings);
var I, N: Integer; Node, Sibling: TTreeNode; E: TEditor; Path: String;
  function CaptionFor(const Rel: String): String;
  begin
    Result := Rel;
    if SameFileName(IncludeTrailingPathDelimiter(Folder.Project.Root) + Rel, Folder.Project.Entry) then
      Result := Result + '  (entry point)';
  end;
begin
  if Folder.RootNode = nil then Exit;
  ProjectView.Items.BeginUpdate;
  try
    for I := Folder.Files.Count - 1 downto 0 do
      if Files.IndexOf(Folder.Files[I]) < 0 then begin
        Path := IncludeTrailingPathDelimiter(Folder.Project.Root) + Folder.Files[I];
        Node := TTreeNode(Folder.Nodes[I]);
        Folder.Nodes.Delete(I);
        Folder.Files.Delete(I);
        Node.Free;
        E := FindEditor(Path);
        if Assigned(E) and (not Assigned(FProject) or not FProject.HasFile(Path)) then
          SetNodeIcon(ProjectView.Items.AddObject(nil, E.Caption, E), FileIcon(E.FileName));
      end;
    for I := 0 to Files.Count - 1 do begin
      if (I < Folder.Files.Count) and SameText(Folder.Files[I], Files[I]) then begin
        Folder.Files[I] := Files[I];
        TTreeNode(Folder.Nodes[I]).Text := CaptionFor(Files[I]);
        Continue;
      end;
      Path := IncludeTrailingPathDelimiter(Folder.Project.Root) + Files[I];
      E := FindEditor(Path);
      if Assigned(E) then begin
        Sibling := ProjectView.Items.GetFirstNode;
        while Sibling <> nil do begin
          Node := Sibling.GetNextSibling;
          if Sibling.Data = E then Sibling.Free;
          Sibling := Node;
        end;
      end;
      N := Folder.Nodes.Count;
      if I < N then Node := ProjectView.Items.Insert(TTreeNode(Folder.Nodes[I]), CaptionFor(Files[I]))
      else Node := ProjectView.Items.AddChild(Folder.RootNode, CaptionFor(Files[I]));
      SetNodeIcon(Node, FileIcon(Files[I]));
      Folder.Files.Insert(I, Files[I]);
      Folder.Nodes.Insert(I, Node);
    end;
  finally ProjectView.Items.EndUpdate end;
  if FSpiderPane <> nil then FSpiderPane.InventoryChanged;
end;

procedure TMainForm.OpenPythonFolder(const Folder: String);
var P: TPythonFolder; Root: String;
begin
  if not DirectoryExists(Folder) then raise Exception.Create('Cannot find the folder ' + Folder);
  Root := ExcludeTrailingPathDelimiter(ExpandFileName(Folder));
  P := PythonOwner(Root);
  if (P <> nil) and SameFileName(P.Project.Root, Root) then begin
    if (P.Project.Entry <> '') and FileExists(P.Project.Entry) then OpenFile(P.Project.Entry);
    LeftPageControl.ActivePage := LeftProjectSheet;
    Statusbar.SimpleText := 'Python folder already open: ' + Root;
    Exit;
  end;
  P := TPythonFolder.Create(Root);
  FPythonFolders.Add(P);
  RegisterPythonRoot(P.Project.Root);
  if FileExists(IncludeTrailingPathDelimiter(Root) + PythonProjectFile) then
    RememberFile(IncludeTrailingPathDelimiter(Root) + PythonProjectFile, False);
  if (P.Project.Entry <> '') and FileExists(P.Project.Entry) then OpenFile(P.Project.Entry);
  RefreshTree;
  LeftPageControl.ActivePage := LeftProjectSheet;
  if P.Project.Problem <> '' then Statusbar.SimpleText := P.Project.Problem
  else Statusbar.SimpleText := 'Opened ' + Root;
end;

// File > New Python Project (0), Open Folder (1), Close Folder (2); Execute > Set Python Entry Point (3).
procedure TMainForm.PythonProjectAction(Sender: TObject);
var D: TSelectDirectoryDialog; Main: String; P: TPythonFolder; I: Integer; E: TEditor;
begin
  try
    case TComponent(Sender).Tag of
      0, 1: begin
        D := TSelectDirectoryDialog.Create(Self);
        try
          if TComponent(Sender).Tag = 0 then begin
            D.Title := 'Choose an empty folder for the new Python project';
            D.InitialDir := ProjectDirectory;
          end else D.Title := 'Open a Python folder';
          if not D.Execute then Exit;
          if TComponent(Sender).Tag = 0 then begin
            Main := CreatePythonProject(D.FileName);
            OpenPythonFolder(ExtractFileDir(Main));
            Statusbar.SimpleText := 'Created ' + ExtractFileDir(Main) + '. Choose an interpreter or create a .venv in Tools > Python Interpreter.';
          end else OpenPythonFolder(D.FileName);
        finally D.Free end;
      end;
      2: begin
        P := ActivePython;
        if P = nil then begin
          Statusbar.SimpleText := 'Select a Python project to close.';
          Exit;
        end;
        Main := P.Project.Root;
        for I := 0 to EditorPageControlLeft.PageCount - 1 do begin
          E := TEditor(EditorPageControlLeft.Pages[I]);
          if E.IsPython and (PythonOwner(E.FileName) = P) and not ConfirmClose(E) then Exit;
        end;
        if FPythonDebug.Active and (SameFileName(FPythonDebug.Root,Main) or
          SameFileName(FPythonDebug.BreakpointRoot,Main)) then FPythonDebug.Stop;
        for I := EditorPageControlLeft.PageCount - 1 downto 0 do begin
          E := TEditor(EditorPageControlLeft.Pages[I]);
          if E.IsPython and (PythonOwner(E.FileName) = P) then CloseEditor(E);
        end;
        UnregisterPythonRoot(Main);
        FLanguage.PythonChanged(Main);
        FPythonFolders.Remove(P);
        RefreshTree;
        EditorPageChanged(Self);
        Statusbar.SimpleText := 'Folder closed: ' + Main;
      end;
      3: begin
        P := ActivePython;
        if (P = nil) or (Editor = nil) or not Editor.IsPython or (PythonOwner(Editor.FileName) <> P) then begin
          Statusbar.SimpleText := 'Open a saved Python file inside the project first.';
          Exit;
        end;
        P.Project.SaveEntry(Editor.FileName);
        RefreshTree;
        Statusbar.SimpleText := 'Entry point: ' + ExtractRelativePath(IncludeTrailingPathDelimiter(P.Project.Root), P.Project.Entry) +
          ' (saved in ' + PythonProjectFile + ')';
      end;
    end;
  except
    on E: Exception do begin
      Statusbar.SimpleText := E.Message;
      MessageDlg(E.Message, mtWarning, [mbOK], 0);
    end;
  end;
end;

procedure TMainForm.LogLines(Lines: TStrings);
const Limit = 2000000; // UTF-16 code units, about 4 MB in the control
var S: String; W: UnicodeString; Len, Cut: PtrInt;
begin
  if FBuild.Stage <> bsRun then begin
    for S in Lines do LogLine(S);
    Exit;
  end;
  W := UTF8Decode(Lines.Text);
  if (Length(W) >= 2) and (W[Length(W)] = #10) then SetLength(W, Length(W) - 2);
  Len := GetWindowTextLengthW(LogOutput.Handle);
  if Len > 0 then W := #13#10 + W;
  if Len + Length(W) > Limit then begin
    // Drop whole lines from the top, down to about half the limit.
    Cut := SendMessageW(LogOutput.Handle, EM_LINEINDEX,
      SendMessageW(LogOutput.Handle, EM_LINEFROMCHAR, Min(Len, Len + Length(W) - Limit div 2), 0) + 1, 0);
    if Cut > 0 then begin
      SendMessageW(LogOutput.Handle, EM_SETSEL, 0, Cut);
      SendMessageW(LogOutput.Handle, EM_REPLACESEL, 0, LPARAM(PWideChar(UnicodeString('[Earlier output removed to limit memory]'#13#10))));
    end;
    Len := GetWindowTextLengthW(LogOutput.Handle);
  end;
  SendMessageW(LogOutput.Handle, EM_SETSEL, Len, Len);
  SendMessageW(LogOutput.Handle, EM_REPLACESEL, 0, LPARAM(PWideChar(W)));
end;

procedure TMainForm.LogLine(const S: String);
begin
  LogOutput.Lines.Add(S);
  if FBuild.Stage in [bsInstall, bsProject, bsConfigure, bsCompile] then
    FMessages.Parse(S, FBuild.WorkDir, FBuild.Stage = bsInstall);
end;

procedure TMainForm.Finished(Code: DWORD; Cancelled: Boolean);
var Args, Exe, Dir: String;
begin
  if Cancelled then Statusbar.SimpleText := 'Stopped'
  else Statusbar.SimpleText := 'Exit code ' + IntToStr(Code);
  LogLine(Statusbar.SimpleText);
  if FBuild.LastStage <> bsRun then FMessages.Finish(Code, Cancelled);
  if Assigned(FBuild.Project) and FBuild.Project.Options.LogOutputEnabled and (FBuild.Action <> baRun) then
    try
      FBuild.Project.SaveBuildLog(LogOutput.Lines.Text, FMessages.AsText);
    except on E: Exception do LogOutput.Lines.Add('Could not save the compiler log: ' + E.Message) end;
  if (Code = 0) and not Cancelled then begin
    if FBuild.Action <> baRun then begin
      if Assigned(FBuild.Project) then FLanguage.SettingsChanged(FBuild.Project.Root)
      else FLanguage.SettingsChanged(FBuild.WorkDir);
    end;
    if FBuild.Action = baDebug then begin
      Args := '';
      Exe := FBuild.Target;
      Dir := FBuild.WorkDir;
      try
        // A DLL project debugs its host application, a static library cannot run.
        if Assigned(FBuild.Project) then FBuild.Project.RunCommand(Exe, Args, Dir);
        FDebug.Start(FBuild.Profile, Exe, Dir, Args);
      except on E: Exception do begin
        MessageControl.ActivePage := LogSheet;
        LogLine(E.Message);
      end end;
    end;
  end;
  if FSpiderPane <> nil then FSpiderPane.InventoryChanged;
  UpdateLanguageCommands;
end;

initialization
  DiskPrompt := AskAboutDisk;
  SavePrompt := AskToSave;
  NewUnitPrompt := AskAddToProject;
  NewUnitFile := AskNewUnitFile;
end.
