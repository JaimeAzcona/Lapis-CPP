// SPDX-License-Identifier: GPL-2.0-or-later
// What Spiderweb learns from the language servers.
//
// By itself it asks for the outlines of open files and for the definitions of what they
// call. When the user asks about one symbol, it also asks for references and possible
// calls. Everything is stored as a report of the server with its place in the text.
//
// One kind of relationship is validated: in an analysis, that a function of a C, C++ or
// Python file names another function of the same open file. For that the calls of the
// first, the definition at the place and the symbol at the target must agree on one
// function, and the text must raise no doubt, see SpiderProof. In C++ the syntax tree must
// have the name of a function there, too, and in Python no place of the file may bind the
// name again. It never says that a call happens.
//
// The direct bases of a C++ class are validated in the same way, and without the user: the
// type hierarchy, a name in the base clause and what it is defined as must agree. The
// hierarchy alone is not enough. With two programs in one folder clangd names the base
// that has the same name in the other one.
//
// An analysis that the user started ends when it is done or when the user cancels it.
// The editor, typing and a hidden graph only make it wait. A change of any text makes
// all earlier reports outdated, and the analysis then asks again from its beginning.
//
// For the views of SpiderExplore an analysis can keep what earlier ones have found, so the
// user goes on from one symbol to the next. Validated uses of earlier analyses are kept
// only as long as no text has changed and nothing speaks against them.
unit SpiderDiscovery;

{$mode delphi}{$H+}

interface

uses Classes, SysUtils, Types, ExtCtrls, Generics.Collections, LspSession, LspManager, LspCapabilities, LspLocations, EditorPositions, SpiderGraph, SpiderBroker, SpiderProof;

const
  // The production gate, see docs/milestones/M8_ACCEPTANCE.md. Only a test build opens
  // it. No setting, file or variable does.
  SemanticDiscoveryAdmitted = {$IFDEF LAPIS_SPIDER_SEMANTICS}True{$ELSE}False{$ENDIF};

  DiscoveryFileLimit = 64;   // open files looked at, the active one first
  DiscoveryNames = 64;       // definitions asked for one file
  DiscoveryQuestions = 256;  // without the user, until a text changes
  BaseQuestions = 96;        // of them before those about names, for the bases of classes
  AnalysisQuestions = 512;   // for one analysis, repeated ones included
  AnalysisItems = 4;         // symbols followed when a place has several
  AnalysisSites = 500;       // stored for one answer
  AnalysisAttempts = 3;      // of one question that fails
  StoringMs = 5;             // in one tick
  AnalysisWaits = 12;        // for a server that does not answer, 5 s each
  AnalysisChecks = 64;       // uses that one analysis tries to validate
  AnalysisRenewals = 3;      // files given to the server again, for one command of the user
  RenewalMs = 5000;          // to wait until that is possible
  DiscoveryStore = 24 * 1024 * 1024;
  KeptAnalyses = 24;         // whose validated uses stay, the last ones
  SketchFacts = 12000;       // relationships given to a view
  SketchOld = 1000;          // outdated ones among them

type
  // Open files, the active one first.
  TDiscoveryFiles = function: TArray<String> of object;
  // Whether this open file differs from the one on disk.
  TUnsavedCheck = function(const Path: String): Boolean of object;

  TAnalysisState = (asNone, asRunning, asCancelled, asComplete, asIncomplete);

  TOutlineSymbol = record
    Name, Plain, Qualified: String; // Plain: without the scopes that some servers add
    Kind: TNodeKind;
    Line, Column, EndLine, EndColumn: Integer; // as the server counts, from 0
    NameLine, NameColumn: Integer;
    Node: Integer;
  end;

  // One report, ready to be shown.
  TSpiderReport = record
    Relation: TRelation;
    Source, Target: String; // names
    Path, Provider, Reason: String;
    Line, Column: Integer; // from 1, Column in the units of the server
    TargetPath: String;
    TargetLine, TargetColumn: Integer;
    Encoding: TLspEncoding; // of both columns
    Outdated, Validated: Boolean;
  end;

  // Which reports: with this symbol or file at either end, or from one to the other.
  // Keys as PlaceKey gives them. A key that ends with | is a whole file.
  TReportFilter = record
    Source, Target: String;
    Kinds: TRelations; // empty for the whole selection
    Either: Boolean; // Source alone, at any end
  end;

  // A symbol or a file that the user looks at, by its place in the current text.
  TSpiderFocus = record
    Path, Name, Plain: String; // Plain: without scopes
    Kind: TNodeKind;
    Line, Column: Integer; // of the name, as the server counts, from 0
    Epoch: Int64;
    Alone: Boolean; // no other symbol of the file has this name and kind
    function Key: String;
    function IsFile: Boolean;
  end;
  // fsUnread: the outline that would tell is not asked for by itself.
  TFocusState = (fsCurrent, fsWaiting, fsUnread, fsLost);

  // A copy of what is known, for a view that is made in another thread.
  TSketchNode = record
    Root, Config, Path, Name, Plain: String;
    Kind: TNodeKind;
    Line, Column: Integer;
    Encoding: TLspEncoding;
    Open, Moved: Boolean; // Moved: closed, and its file has changed since
  end;
  TSketchOutline = record
    Root, Config, Path: String;
    Encoding: TLspEncoding;
    Symbols: TArray<TOutlineSymbol>; // never changed once it is here
  end;
  TSpiderSketch = record
    Epoch: Int64;
    Nodes: TArray<TSketchNode>;
    Facts: TArray<TWebSketch>; // Src and Dst are numbers of Nodes
    Outlines: TArray<TSketchOutline>; // the current ones
    Asked: TArray<String>; // keys of the symbols that were analyzed
    AskedGaps: TArray<Integer>; // of each, questions without a full answer
    Left, Files: Integer; // relationships beyond the limit, and open files
  end;

  TSpiderDiscovery = class
  private type
    // qkSite, qkTarget, qkSyntax (C++) and qkMarks (Python): for a check. qkVerdict: asks
    // nobody, it compares the answers.
    TQuestionKind = (qkOutline, qkDefinition, qkReferences, qkPrepare, qkIncoming, qkOutgoing, qkSite, qkTarget,
      qkSyntax, qkMarks, qkVerdict, qkLinks, qkImport,
      // The class, its direct bases, and for each name in its base clause where that is
      // defined and, if that is no class, which one it stands for.
      qkClass, qkBases, qkBaseName, qkBaseType);
    TQuestion = class
      Kind: TQuestionKind;
      Explicit: Boolean;
      Path, Name, Scope, Statement: String;
      Limits: String; // what the server leaves out, when it was asked or when it answered
      Line, Column, Size: Integer; // of the name, as the server counts
      Owner: Integer; // node around the place
      Item: String; // of the call hierarchy, as the server wrote it
      Epoch: Int64; // when it was thought of
      Attempts, Waits: Integer;
      Check, Base: Integer; // the number of a TClassCheck, and which of its bases
      NotBefore: QWord;
      Ticket: Int64;
      // The answer, until it is stored.
      Items: TArray<String>;
      Seen, Skipped: Integer;
    end;
    TQuestions = TObjectList<TQuestion>;
    TFile = class
      Path: String;
      Revision: Int64;
      Outlined: Int64; // the epoch of the outline, 0 for none
      Declined: Int64; // the last epoch in which none came
      LinkWitness: Boolean;
      Edited: Boolean; // since it was opened
      Outline: TArray<TOutlineSymbol>;
      Seek: Boolean; // its names are still to be read
      ImportGaps: Integer;
      SeekBases: Boolean;
      Heads: TArray<TClassHead>; // classes and other names of types, in the order of the text
      BaseGaps: Integer; // classes beyond the limit, or without a name
      BaseLarge: Boolean; // the file is too large to be read for classes
      Unasked: Integer; // names beyond the limit
    end;
    TSeed = record
      Path, Name, LineText: String;
      Line, Column, Size: Integer;
      Ordinal, Total: Integer; // among the places of this name in the file
    end;
    // The validated uses of an earlier analysis.
    TKept = record
      Scope, Seed, Subject: String; // Subject: its key in FInquired
      Paths, Sites: TArray<String>;
    end;
    TWitness = (wtMissing, wtAgrees, wtRefuses);
    TCheckedLanguage = (clNone, clC, clCpp, clPython);
    // A reported call inside of one file that may become a validated use.
    TCheck = class
      Language: TCheckedLanguage;
      Caller, Target, Symbol: String; // Symbol: the number that the server gives the target
      Path, FromPath: String;         // of the place, and whose server was asked
      Src, Dst: Integer;
      CallerLine, CallerColumn, TargetLine, TargetColumn, Line, Column, EndLine, EndColumn: Integer;
      Definition, Present, Third: TWitness; // Third: qkSyntax or qkMarks, C needs none
      Marks: TArray<TPoint>; // the places of the target in this file, X is the column
      Judged, Good: Boolean;
    end;
    // What is asked about the base clause of one class. All of it belongs to one epoch.
    TClassCheck = class
      Id: Integer;
      Explicit, Done, Shut: Boolean; // Shut: a base is in a file that is not open
      Path, Name, Doubt, Lacks: String;
      Line, Column, Size, Good: Integer; // Good: validated ones
      Left: Integer; // names without an answer
      Parents: TArray<String>; // symbols of the direct bases, by the syntax tree
      Supers: array of record
        Name, Symbol, Path: String;
        Line, Column: Integer;
      end;
      Bases: array of record
        Name, Words, Path: String; // Path and place: of the definition of the name
        Plain, Found: Boolean;
        Line, Column, Size, DefLine, DefColumn: Integer;
        Super: Integer; // in Supers, or -1
      end;
    end;
    // How far the first of FStoring has come.
    TProgress = record
      Phase, Next: Integer;
      List: TArray<TOutlineSymbol>;
      Stack: TArray<Integer>;
      Places: TLspLocations;
      Facts, Uses_: TArray<TWebFact>; // Uses_: what a call hierarchy says about others than functions
      Count, Top, FactCount, UseCount, Mapped, UseMapped, Own, Placeless, Lost, Src, Dst: Integer;
      Checks: Integer; // how many there were before this answer
      Cut: Boolean;
      Headers: TArray<TIncludeSite>;
      Refusal: String;
      Links: array[0..IncludeLimit - 1] of record
        Path: String;
        Line, First, Limit, Answers: Integer;
      end;
    end;
  private
    FServers: TLspManager;
    FFiles: TDiscoveryFiles;
    FBroker: TGraphBroker;
    FGraph: TWebGraph;
    FTimer: TTimer;
    FOpen: TObjectList<TFile>;
    // To be asked by itself, for the analysis, sent, without an answer, and answered.
    FPassive, FFrontier, FAsked, FFailed, FStoring: TQuestions;
    FProgress: TProgress;
    FAnalysisEpoch: Int64;
    FStamp, FContent, FLeases, FEpoch: Int64;
    FHeld: TArray<Int64>; // connections seen at the last look
    FSequence: QWord;
    FPassiveCount, FBaseCount, FQuestionCount, FDone, FGaps: Integer;
    FSeed: TSeed;
    FState: TAnalysisState;
    FProblem: String;
    FScopes: TDictionary<String, Boolean>; // of the analysis
    FSkipped: Integer; // open files beyond the limit
    FLost: Boolean; // the symbol of the analysis is not found again
    FChecks: TObjectList<TCheck>;
    FUnchecked, FValidated: Integer; // calls beyond the limit, and validated uses
    FOnUnsaved: TUnsavedCheck;
    FSubject: String; // of the last finished analysis, its key in FInquired
    FRewritten: TDictionary<String, Int64>; // when the text of a file was last another one, by FileKey
    FVerdict, FVerdictSeed: String; // the scope of the validated uses, and what was analyzed
    FKept: TArray<TKept>;
    FKeep: Boolean; // the analysis leaves the results of earlier ones
    FInquired: TDictionary<String, Integer>; // symbols analyzed in this epoch, with their gaps
    FRefusal: String; // why the last analysis validates none of a file
    FAcross: Boolean; // clangd names something in another file
    FDenied: Integer; // uses that were checked and stay reports
    FDenial: String; // the first of them, and why
    FNextLook: QWord;
    FLinkProofs: Boolean;
    FClasses: TObjectList<TClassCheck>;
    FClassNumber: Integer;
    FBaseProofs: Boolean;
    FProof: TCText; // of FText, or the next one
    FPyProof: TPyText;
    FRenew: String; // a file that the server has to read again first
    FRenewUntil: QWord;
    FRenewals: Integer; // since the last command of the user
    FTarget: Integer; // what the name of the analysis stands for, by its definition
    FAnswered: TDictionary<String, Boolean>; // names asked by itself, in this epoch
    FEnabled, FVisible, FTicking: Boolean;
    // While an answer is stored: the server and the folder that it is valid for. All
    // nodes of its reports get them, also those in files of other servers.
    FSession: TLspSession;
    FRoot, FConfig: String;
    FText: String; // of FTextPath, with the beginning of each line
    FTextPath: String;
    FLines: TArray<Integer>;
    FOnChange: TNotifyEvent;
    FLongestUs: Int64;
    FLongestKind: String;
    FWork: Int64;
    procedure Timer(Sender: TObject);
    procedure Changed;
    function ListReports(AnalysisOnly: Boolean; const Filter: TReportFilter; Limit: Integer; out Left: Integer): TArray<TSpiderReport>;
    procedure NoteStep(Began: Int64; const Kind: String);
    function Leases: Int64;
    function LostServer: Boolean;
    function FileOf(const Path: String): TFile;
    function TextOf(const Path: String; out Text: String): Boolean;
    procedure Refresh;
    procedure ForgetPassive;
    procedure RestartAnalysis;
    procedure BeginAnalysis;
    function SeedKey: String;
    procedure KeepVerdict;
    function ServerNear(const Path: String; out Moved: Boolean): TLspSession;
    procedure Withdraw(Index: Integer);
    procedure WithdrawFile(const Path: String);
    procedure ForgetAnalysis;
    procedure Conclude;
    function Ask(Question: TQuestion): Boolean;
    procedure PumpAnalysis;
    procedure PumpPassive;
    procedure CountPassive(Question: TQuestion; By: Integer);
    procedure Receive(Ticket: Int64; Outcome: TGraphOutcome; Reply: TGraphReply);
    procedure Failed(Question: TQuestion; Outcome: TGraphOutcome; const Error: String);
    // Storing the largest answer takes some 40 ms, so each tick does a small part of it.
    procedure Digest;
    function StoreStep(Question: TQuestion): Boolean; // True when all is stored
    function OutlineStep(Question: TQuestion): Boolean;
    procedure FindName(var S: TOutlineSymbol);
    procedure SeekImports(F: TFile);
    function ImportStep(Question: TQuestion): Boolean;
    function LinksStep(Question: TQuestion): Boolean;
    procedure SeekBases(F: TFile; Only: Integer = 0);
    procedure AskClass(Check: TClassCheck; Kind: TQuestionKind; Line, Column, Size: Integer; const Item: String = ''; Base: Integer = 0);
    function ClassStep(Question: TQuestion): Boolean;
    procedure StoreBases(Check: TClassCheck; Explicit: Boolean);
    procedure DropEarlier(Check: TClassCheck);
    function BaseRefusal(Check: TClassCheck; F: TFile; Base: Integer): String;
    function OutlinedType(F: TFile; const Name: String; Line, Column: Integer): Boolean;
    function ValidBases: Integer; // of the class that the analysis is about
    function DefinitionStep(Question: TQuestion): Boolean;
    function ReferencesStep(Question: TQuestion): Boolean;
    function PrepareStep(Question: TQuestion): Boolean;
    function CallsStep(Question: TQuestion): Boolean;
    procedure NoteCheck(Question: TQuestion; const Fact: TWebFact; const Target, Path, Symbol: String;
      TargetLine, TargetColumn, Line, Column, EndLine, EndColumn: Integer);
    procedure AskChecks(Question: TQuestion; First: Integer);
    function WitnessStep(Question: TQuestion): Boolean;
    function VerdictStep(Question: TQuestion): Boolean;
    function Doubt(const Path: String; Included: Boolean = True): String;
    class function CheckedLanguage(Session: TLspSession; const Path: String): TCheckedLanguage; static;
    procedure WantFresh(const Path: String);
    procedure Renew;
    procedure LookAgain;
    function OneBody(F: TFile; Check: TCheck): Boolean;
    function StartVerdict: Boolean;
    procedure SeekNames(F: TFile);
    function FileNode(const Path: String): Integer;
    function NewNode(const Path, Name: String; Kind: TNodeKind; Line, Column: Integer): Integer;
    function NodeAt(const Path, Name: String; Kind: TNodeKind; Line, Column: Integer): Integer;
    function OwnerAt(const Path: String; Line, Column: Integer): Integer;
    function UseContext(const Path: String): Boolean;
    function InContext(F: TFile): Boolean;
    procedure ReadLines(const Path: String);
    procedure DropLines;
    function LineText(Line: Integer; out Text: String): Boolean; // from 0
    function Offset(Line, Column: Integer; out Value: Integer): Boolean; // from 1, in FText
    function ScopeOf(Question: TQuestion): String;
    function SeedNode: Integer;
    function NewFact(Question: TQuestion; Relation: TRelation; Src, Dst: Integer; const Path: String;
      Line, Column, EndLine, EndColumn: Integer; out Fact: TWebFact): Boolean;
    procedure Store(Question: TQuestion; Relation: TRelation; const Scope: String; const Facts: TArray<TWebFact>;
      Count, Mapped: Integer; Capped: Boolean; const Reason: String = '');
    procedure Lacks(Question: TQuestion; const What: String);
    procedure Gap(Question: TQuestion; Answer: TAnswer; const Reason: String);
    function EncodingOf(Lease: QWord): TLspEncoding;
    function Place(const Path, Text: String; Line, Column: Integer; out Seed: TSeed): Boolean;
    function SeedMoved: Boolean;
  protected
    property Servers: TLspManager read FServers;
    function NewBroker(Permit: TGraphPermit): TGraphBroker; virtual;
    function Clock: QWord; virtual;
  public
    // Without a permit only the product's own applies, which is closed. Without a timer
    // the owner calls Tick, as the tests do.
    constructor Create(Servers: TLspManager; Files: TDiscoveryFiles; Permit: TGraphPermit = nil; WithTimer: Boolean = True);
    destructor Destroy; override;
    procedure Tick;
    // Asks about the symbol at a place of an open file (from 1, bytes). '' or why not.
    function Analyze(const Path: String; Line, Column: Integer): String;
    // The same for a symbol of a view, and what is known of others stays.
    function AnalyzeAt(const Focus: TSpiderFocus): String;
    // What the analysis is about, once that is known.
    function SubjectFocus(out Focus: TSpiderFocus): Boolean;
    function FocusOn(const Path, Name, Plain: String; Kind: TNodeKind; Line, Column: Integer): TSpiderFocus;
    // Finds it in the current text. Another symbol never takes its place.
    function FindFocus(var Focus: TSpiderFocus): TFocusState;
    function WasAsked(const Focus: TSpiderFocus): Boolean; // since the last change of a text
    function Sketch: TSpiderSketch;
    procedure Cancel;
    // Goes on with a cancelled analysis, or asks again what had no answer.
    procedure Resume;
    function CanResume: Boolean;
    // One line for the user, always with what is still missing.
    function Status: String;
    function Outlined: Integer; // open files whose current outline is here
    // Of the analysis, or of everything if there is none. Current ones first, then in
    // the order of the answers. Left: how many are not in the result.
    function Reports(AnalysisOnly: Boolean; Limit: Integer = 1000): TArray<TSpiderReport>; overload;
    function Reports(AnalysisOnly: Boolean; Limit: Integer; out Left: Integer): TArray<TSpiderReport>; overload;
    function Reports(const Filter: TReportFilter; Limit: Integer; out Left: Integer): TArray<TSpiderReport>; overload;
    // Questions without a complete answer, as text.
    function Gaps(Limit: Integer = 100): TArray<String>;
    // Hidden: nothing is asked, and nothing is lost.
    procedure SetVisible(Value: Boolean);
    procedure SetEnabled(Value: Boolean);
    property Visible: Boolean read FVisible write SetVisible;
    // Off: asks nothing by itself. For the control runs of the tests.
    property Enabled: Boolean read FEnabled write SetEnabled;
    property State: TAnalysisState read FState;
    property Subject: String read FSeed.Name;
    function Current(EvidenceEpoch: Int64): Boolean;
    property Epoch: Int64 read FEpoch; // changes when all that is known becomes outdated
    property Done: Integer read FDone;
    property Graph: TWebGraph read FGraph;
    property Broker: TGraphBroker read FBroker;
    property LongestUs: Int64 read FLongestUs; // of one tick or answer. Measurement only
    property LongestKind: String read FLongestKind;
    // Performance counter ticks spent in Tick and in showing the reports. Receiving is
    // part of the broker's own time. Measurement only.
    property Work: Int64 read FWork;
    procedure NoteWork(Began: Int64);
    property OnChange: TNotifyEvent read FOnChange write FOnChange;
    // Without it nothing is validated: an unsaved header may change what a name means.
    property OnUnsaved: TUnsavedCheck read FOnUnsaved write FOnUnsaved;
    property Validated: Integer read FValidated; // uses, of the analysis
  end;

const
  LinksMethod = 'textDocument/documentLink';
  OutlineMethod = 'textDocument/documentSymbol';
  DefinitionMethod = 'textDocument/definition';
  ReferencesMethod = 'textDocument/references';
  PrepareMethod = 'textDocument/prepareCallHierarchy';
  IncomingMethod = 'callHierarchy/incomingCalls';
  OutgoingMethod = 'callHierarchy/outgoingCalls';
  SyntaxMethod = 'textDocument/ast'; // of clangd
  MarksMethod = 'textDocument/documentHighlight';
  ClassMethod = 'textDocument/prepareTypeHierarchy';
  BasesMethod = 'typeHierarchy/supertypes';
  ValidatedMethod = 'direct use'; // of a validated fact, in place of a request

// Which methods the graph may use with which server. Nothing while the gate is closed.
function SemanticPermit(Session: TLspSession; const Method: String): Boolean;

// The same for a symbol wherever it was reported.
function PlaceKey(const Path: String; Line, Column: Integer; const Plain: String): String;
function FileKey(const Path: String): String;

type
  TNamePlace = record Name: String; Line, First: Integer end; // both from 1, bytes
// Names that a bracket follows, in text order. Only a hint where to ask: comments,
// texts, preprocessor lines and keywords are left out as far as this can tell.
function CalledNames(const Text: String; Python: Boolean): TArray<TNamePlace>;

implementation

uses Windows, StrUtils, Generics.Defaults, fpjson, jsonparser, FpcJsonAccess, LspClient, LspDocuments;

const
  LongestText = 262144; // read for names, and outlined without the user
  Letters = ['A'..'Z', 'a'..'z', '0'..'9', '_', #128..#255];
  MethodOf: array[TSpiderDiscovery.TQuestionKind] of String =
    (OutlineMethod, DefinitionMethod, ReferencesMethod, PrepareMethod, IncomingMethod, OutgoingMethod,
     DefinitionMethod, PrepareMethod, SyntaxMethod, MarksMethod, ValidatedMethod, LinksMethod, DefinitionMethod,
     ClassMethod, BasesMethod, DefinitionMethod, ClassMethod);
  FeatureOf: array[TSpiderDiscovery.TQuestionKind] of TLspFeature =
    (lfDocumentSymbol, lfDefinition, lfReferences, lfCallHierarchy, lfCallHierarchy, lfCallHierarchy,
     lfDefinition, lfCallHierarchy, lfSyntaxTree, lfHighlight, lfDefinition, lfDocumentLink, lfDefinition,
     lfTypeHierarchy, lfTypeHierarchy, lfDefinition, lfTypeHierarchy);
  RelationOf: array[TSpiderDiscovery.TQuestionKind] of TRelation =
    (wrContains, wrReferences, wrReferences, wrCalls, wrCalls, wrCalls, wrReferences, wrReferences, wrReferences,
     wrReferences, wrReferences, wrIncludes, wrImports, wrInherits, wrInherits, wrInherits, wrInherits);
  TitleOf: array[TSpiderDiscovery.TQuestionKind] of String =
    ('outline', 'definition', 'references', 'possible calls', 'possible callers', 'possible calls',
     'check of a use', 'check of a use', 'check of a use', 'check of a use', 'check of a use', 'includes', 'imports',
     'base classes', 'base classes', 'base classes', 'base classes');
  PassiveKinds = [wrIncludes, wrImports, wrInherits]; // asked for without the user, whatever is analyzed

function SemanticPermit(Session: TLspSession; const Method: String): Boolean;
begin
  Result := SemanticDiscoveryAdmitted and
    (SameText(Session.ServerName, 'clangd') or SameText(Session.ServerName, 'Pyright')) and
    ((Method = OutlineMethod) or (Method = DefinitionMethod) or (Method = ReferencesMethod) or
     (Method = PrepareMethod) or (Method = IncomingMethod) or (Method = OutgoingMethod) or
     (Method = SyntaxMethod) or (Method = MarksMethod) or
     (((Method = LinksMethod) or (Method = ClassMethod) or (Method = BasesMethod)) and (Session.ServerName = 'clangd')));
end;

{ Text }

function LineOf(const Text: String; Line: Integer; out Start: Integer): String; // Line from 1
var I: Integer;
begin
  Start := 1;
  I := 1;
  while (Line > 1) and (I <= Length(Text)) do begin
    if (Text[I] = #10) or ((Text[I] = #13) and ((I = Length(Text)) or (Text[I + 1] <> #10))) then begin
      Dec(Line);
      Start := I + 1;
    end;
    Inc(I);
  end;
  if Line > 1 then begin Start := 0; Exit('') end;
  I := Start;
  while (I <= Length(Text)) and not (Text[I] in [#10, #13]) do Inc(I);
  Result := Copy(Text, Start, I - Start);
end;

function IsKeyword(const S: String; Python: Boolean): Boolean;
const
  Cpp = ' if for while switch return sizeof alignof alignas catch decltype noexcept static_assert typeid defined ' +
    'new delete throw operator co_await co_yield co_return requires explicit __attribute__ __declspec _Static_assert _Alignof ' +
    'static_cast dynamic_cast const_cast reinterpret_cast int char bool float double long short unsigned signed void auto ';
  Py = ' if elif while for in is not and or return yield await lambda assert del raise except with print from import class def match case ';
begin
  if Python then Result := (S <> 'print') and (Pos(' ' + S + ' ', Py) > 0)
  else Result := Pos(' ' + S + ' ', Cpp) > 0;
end;

function CalledNames(const Text: String; Python: Boolean): TArray<TNamePlace>;
var I, Start, Line, LineStart, Count, K: Integer; Quote: Char; Triple, Fresh: Boolean; Name, Before, Mark: String;

  procedure NewLine;
  begin
    Inc(Line);
    LineStart := I + 1;
    Fresh := True;
  end;

  procedure SkipLine; // to its end, with the lines that a backslash adds
  begin
    while (I <= Length(Text)) and (Text[I] <> #10) do Inc(I);
    while (I <= Length(Text)) and not Python and
      ((Text[I - 1] = '\') or ((Text[I - 1] = #13) and (I > 2) and (Text[I - 2] = '\'))) do begin
      NewLine;
      Inc(I);
      while (I <= Length(Text)) and (Text[I] <> #10) do Inc(I);
    end;
  end;

begin
  Result := nil;
  Count := 0;
  I := 1;
  Line := 1;
  LineStart := 1;
  Fresh := True;
  Before := '';
  while I <= Length(Text) do begin
    case Text[I] of
      #10: begin NewLine; Inc(I) end;
      #9, #13, ' ': Inc(I);
      '#':
        if Python or Fresh then SkipLine else begin Fresh := False; Inc(I) end;
      '/':
        if not Python and (Copy(Text, I, 2) = '//') then SkipLine
        else if not Python and (Copy(Text, I, 2) = '/*') then begin
          Inc(I, 2);
          while (I <= Length(Text)) and (Copy(Text, I, 2) <> '*/') do begin
            if Text[I] = #10 then NewLine;
            Inc(I);
          end;
          Inc(I, 2);
        end else begin Fresh := False; Inc(I) end;
      '"', '''': begin
        Fresh := False;
        Quote := Text[I];
        if not Python and (Quote = '"') and (I > 1) and (Text[I - 1] = 'R') then begin
          Start := I + 1;
          while (I <= Length(Text)) and (Text[I] <> '(') and (I - Start < 17) do Inc(I);
          Mark := ')' + Copy(Text, Start, I - Start) + '"';
          while (I <= Length(Text)) and (Copy(Text, I, Length(Mark)) <> Mark) do begin
            if Text[I] = #10 then NewLine;
            Inc(I);
          end;
          Inc(I, Length(Mark));
          Fresh := False;
          Continue;
        end;
        Triple := Python and (Copy(Text, I, 3) = StringOfChar(Quote, 3));
        if Triple then Inc(I, 3) else Inc(I);
        while I <= Length(Text) do begin
          if Text[I] = '\' then begin
            if (I < Length(Text)) and (Text[I + 1] = #10) then begin Inc(I); NewLine end
            else Inc(I);
          end else if Triple and (Copy(Text, I, 3) = StringOfChar(Quote, 3)) then begin Inc(I, 3); Break end
          else if not Triple and (Text[I] = Quote) then begin Inc(I); Break end
          else if Text[I] = #10 then begin
            if not Triple then Break; // it was never closed
            NewLine;
          end;
          Inc(I);
        end;
        Fresh := False;
      end;
    else
      Fresh := False;
      if not (Text[I] in Letters) then begin Inc(I); Before := ''; Continue end;
      Start := I;
      while (I <= Length(Text)) and (Text[I] in Letters) do Inc(I);
      // 1'000 is one number.
      if Text[Start] in ['0'..'9'] then begin
        while (I < Length(Text)) and (Text[I] = '''') and (Text[I + 1] in Letters) do begin
          Inc(I);
          while (I <= Length(Text)) and (Text[I] in Letters) do Inc(I);
        end;
        Continue;
      end;
      Name := Copy(Text, Start, I - Start);
      K := I;
      while (K <= Length(Text)) and (Text[K] in [' ', #9]) do Inc(K);
      if (K <= Length(Text)) and (Text[K] = '(') and not IsKeyword(Name, Python) and
         not (Python and ((Before = 'def') or (Before = 'class'))) then begin
        if Count = Length(Result) then SetLength(Result, Count * 2 + 32);
        Result[Count].Name := Name;
        Result[Count].Line := Line;
        Result[Count].First := Start - LineStart + 1;
        Inc(Count);
      end;
      Before := Name;
    end;
  end;
  SetLength(Result, Count);
end;

function Several(Count: Integer; const One, Many: String): String;
begin
  if Count = 1 then Result := '1 ' + One else Result := IntToStr(Count) + ' ' + Many;
end;

function PlainName(const Name: String): String; // without its scopes
var I: Integer;
begin
  Result := Name;
  I := Pos('::', Result);
  while I > 0 do begin
    Delete(Result, 1, I + 1);
    I := Pos('::', Result);
  end;
end;

function BareName(const Name, Server: String): String;
var I: Integer;
begin
  Result := PlainName(Name);
  if not SameText(Server, 'Pyright') then Exit;
  for I := Length(Result) downto 1 do
    if Result[I] = '.' then Exit(Copy(Result, I + 1, MaxInt));
end;

function FileKey(const Path: String): String;
begin
  Result := LowerCase(Path) + '|';
end;

function PlaceKey(const Path: String; Line, Column: Integer; const Plain: String): String;
begin
  Result := FileKey(Path) + IntToStr(Line) + ':' + IntToStr(Column) + '|' + Plain;
end;

function TSpiderFocus.IsFile: Boolean;
begin
  Result := Kind = nkFile;
end;

function TSpiderFocus.Key: String;
begin
  if Path = '' then Result := ''
  else if IsFile then Result := FileKey(Path)
  else Result := PlaceKey(Path, Line, Column, Plain);
end;

function KindOf(SymbolKind: Integer): TNodeKind;
begin
  case SymbolKind of
    2..4: Result := nkGroup; // module, namespace, package
    5, 10, 11, 23, 26: Result := nkType;
    6, 9, 12, 25: Result := nkCallable;
    7, 8, 22: Result := nkMember;
  else Result := nkVariable end;
end;

type
  TReportedPlace = record
    Path, Name: String;
    Kind: Integer; // 0 if none was given
    Line, Column, EndLine, EndColumn: Integer; // all of it
    NameLine, NameColumn, NameEndLine, NameEndColumn: Integer;
  end;

function ReadRange(Value: TJSONData; const Name: String; out L1, C1, L2, C2: Integer): Boolean;
var R, P: TJSONData;
  function Corner(const Which: String; out L, C: Integer): Boolean;
  begin
    P := TJSONObject(R).Find(Which);
    Result := P is TJSONObject;
    if not Result then Exit;
    L := TJSONObject(P).Get('line', -1);
    C := TJSONObject(P).Get('character', -1);
    Result := (L >= 0) and (C >= 0) and (L < 10000000) and (C < 100000000);
  end;
begin
  L1 := 0; C1 := 0; L2 := 0; C2 := 0;
  Result := Value is TJSONObject;
  if not Result then Exit;
  R := TJSONObject(Value).Find(Name);
  Result := (R is TJSONObject) and Corner('start', L1, C1) and Corner('end', L2, C2) and
    ((L2 > L1) or ((L2 = L1) and (C2 >= C1)));
end;

// Location, LocationLink, CallHierarchyItem, SymbolInformation and DocumentSymbol.
function ReadPlace(Value: TJSONData; const Path: String; out Place: TReportedPlace): Boolean;
var O: TJSONObject; Uri: String;
begin
  Place := Default(TReportedPlace);
  Result := False;
  if not (Value is TJSONObject) then Exit;
  O := TJSONObject(Value);
  Place.Name := O.Get('name', '');
  Place.Kind := O.Get('kind', 0);
  if O.Find('location') is TJSONObject then O := TJSONObject(O.Find('location'));
  Uri := O.Get('uri', O.Get('targetUri', ''));
  if Uri = '' then Place.Path := Path
  else if SameText(Copy(Uri, 1, 7), 'file://') then Place.Path := UriToPath(Uri);
  if Place.Path = '' then Exit;
  if (Length(Place.Path) > 1) and (Place.Path[2] = ':') then Place.Path[1] := UpCase(Place.Path[1]);
  with Place do begin
    if not ReadRange(O, 'range', Line, Column, EndLine, EndColumn) and
       not ReadRange(O, 'targetRange', Line, Column, EndLine, EndColumn) then Exit;
    if not ReadRange(O, 'selectionRange', NameLine, NameColumn, NameEndLine, NameEndColumn) and
       not ReadRange(O, 'targetSelectionRange', NameLine, NameColumn, NameEndLine, NameEndColumn) then begin
      NameLine := Line; NameColumn := Column; NameEndLine := EndLine; NameEndColumn := EndColumn;
    end;
  end;
  Result := True;
end;

function Position(Line, Column: Integer): String;
begin
  Result := '{"line":' + IntToStr(Line) + ',"character":' + IntToStr(Column) + '}';
end;

function Within(Line, Column: Integer; const S: TOutlineSymbol): Boolean;
begin
  Result := ((Line > S.Line) or ((Line = S.Line) and (Column >= S.Column))) and
    ((Line < S.EndLine) or ((Line = S.EndLine) and (Column < S.EndColumn)));
end;

procedure SplitPlace(const S: String; out Line, Column: Integer); // 'line:column…' from 0
var I: Integer;
begin
  Line := 0;
  Column := 0;
  I := 1;
  while (I <= Length(S)) and (S[I] in ['0'..'9']) do begin Line := Line * 10 + Ord(S[I]) - 48; Inc(I) end;
  Inc(I);
  while (I <= Length(S)) and (S[I] in ['0'..'9']) do begin Column := Column * 10 + Ord(S[I]) - 48; Inc(I) end;
end;

{ TSpiderDiscovery }

constructor TSpiderDiscovery.Create(Servers: TLspManager; Files: TDiscoveryFiles; Permit: TGraphPermit; WithTimer: Boolean);
begin
  inherited Create;
  FServers := Servers;
  FFiles := Files;
  if not Assigned(Permit) then Permit := SemanticPermit;
  FBroker := NewBroker(Permit);
  // A question may have to wait for the rest that follows a slow one.
  FBroker.Limits.BatchMs := 30000;
  FBroker.Visible := False;
  FGraph := TWebGraph.Create(DiscoveryStore);
  FOpen := TObjectList<TFile>.Create;
  FPassive := TQuestions.Create;
  FFrontier := TQuestions.Create;
  FAsked := TQuestions.Create;
  FFailed := TQuestions.Create;
  FStoring := TQuestions.Create;
  FChecks := TObjectList<TCheck>.Create;
  FClasses := TObjectList<TClassCheck>.Create;
  FScopes := TDictionary<String, Boolean>.Create;
  FAnswered := TDictionary<String, Boolean>.Create;
  FInquired := TDictionary<String, Integer>.Create;
  FRewritten := TDictionary<String, Int64>.Create;
  FTarget := -1;
  FEnabled := True;
  FStamp := -1;
  FContent := -1;
  FEpoch := 1;
  if WithTimer then begin
    FTimer := TTimer.Create(nil);
    FTimer.Enabled := False;
    FTimer.Interval := 100;
    FTimer.OnTimer := Timer;
  end;
end;

destructor TSpiderDiscovery.Destroy;
begin
  FOnChange := nil;
  FState := asNone;
  FTimer.Free;
  FBroker.Free; // ends every question
  FAsked.Free;
  FFrontier.Free;
  FPassive.Free;
  FFailed.Free;
  FStoring.Free;
  FChecks.Free;
  FClasses.Free;
  FProof.Free;
  FScopes.Free;
  FAnswered.Free;
  FInquired.Free;
  FRewritten.Free;
  FOpen.Free;
  FGraph.Free;
  inherited;
end;

function TSpiderDiscovery.NewBroker(Permit: TGraphPermit): TGraphBroker;
begin
  Result := TGraphBroker.Create(FServers, Permit);
end;

function TSpiderDiscovery.Clock: QWord;
begin
  Result := GetTickCount64;
end;

procedure TSpiderDiscovery.Timer(Sender: TObject);
begin
  Tick;
end;

procedure TSpiderDiscovery.Changed;
begin
  if Assigned(FOnChange) then FOnChange(Self);
end;

procedure TSpiderDiscovery.SetVisible(Value: Boolean);
begin
  if FVisible = Value then Exit;
  FVisible := Value;
  FBroker.Visible := Value;
  if FTimer <> nil then FTimer.Enabled := Value;
end;

procedure TSpiderDiscovery.SetEnabled(Value: Boolean);
begin
  if FEnabled = Value then Exit;
  FEnabled := Value;
  FStamp := -1; // look at everything again
  FContent := -1;
  if not Value then ForgetPassive;
end;

// Changes when a server was started, stopped or connected again.
function TSpiderDiscovery.Leases: Int64;
var I: Integer;
begin
  Result := 0;
  {$PUSH}{$Q-}{$R-}
  for I := 0 to FServers.Count - 1 do Result := Result * 31 + FServers.Items[I].Lease;
  {$POP}
end;

// A connection that was there has ended. Another server that starts says nothing about
// what the others have answered.
function TSpiderDiscovery.LostServer: Boolean;
var I, K: Integer; Now: TArray<Int64>; Found: Boolean;
begin
  Now := nil;
  for I := 0 to FServers.Count - 1 do
    if FServers.Items[I].Lease <> 0 then Now := Now + [FServers.Items[I].Lease];
  Result := False;
  for I := 0 to High(FHeld) do begin
    Found := False;
    for K := 0 to High(Now) do Found := Found or (Now[K] = FHeld[I]);
    Result := Result or not Found;
  end;
  FHeld := Now;
end;

function TSpiderDiscovery.FileOf(const Path: String): TFile;
begin
  for Result in FOpen do if SameFileName(Result.Path, Path) then Exit;
  Result := nil;
end;

function TSpiderDiscovery.TextOf(const Path: String; out Text: String): Boolean;
var S: TLspSession;
begin
  Text := '';
  S := FServers.Find(Path);
  Result := (S <> nil) and Assigned(S.ReadBuffer) and S.ReadBuffer(Path, Text);
end;

// The outcomes arrive while the broker cancels, and find nothing here any more.
procedure TSpiderDiscovery.ForgetPassive;
var I: Integer; Tickets: TArray<Int64>; Ticket: Int64;
begin
  FPassive.Clear;
  for I := FClasses.Count - 1 downto 0 do
    if not FClasses[I].Explicit and not FClasses[I].Done then FClasses.Delete(I);
  Tickets := nil;
  for I := FAsked.Count - 1 downto 0 do
    if not FAsked[I].Explicit then begin
      Tickets := Tickets + [FAsked[I].Ticket];
      FAsked.Delete(I);
    end;
  for Ticket in Tickets do FBroker.Cancel(Ticket);
end;

// Looks for changes. Everything that is asked or stored afterwards belongs to FEpoch.
procedure TSpiderDiscovery.Refresh;
var Path: String; Paths: TArray<String>; F: TFile; S: TLspSession; Content, Happened, Now: Int64; Kept: TObjectList<TFile>; Q: TQuestion; Outdated: Boolean;
begin
  Now := Leases;
  if (LspMutations = FStamp) and (Now = FLeases) then Exit;
  Content := LspMutations - LspOpenings;
  // An opening can also push an endpoint past the enrollment limit.
  Outdated := LostServer or (Content <> FContent) or (FOpen.Count = DiscoveryFileLimit);
  Happened := Content - FContent;
  FContent := Content;
  FLeases := Now;
  if Outdated then begin
    Inc(FEpoch);
    FLinkProofs := False;
    for F in FOpen do F.LinkWitness := False;
    FBaseProofs := False;
    FClasses.Clear;
    FStoring.Clear;
    FProgress := Default(TProgress);
    DropLines;
    // What else depends on the change is not known, so nothing stays current.
    FGraph.Invalidate('');
    FPassiveCount := 0;
    FBaseCount := 0;
    FAnswered.Clear;
    FInquired.Clear;
    if (FGraph.AccountedBytes > DiscoveryStore div 2) or (FGraph.CoverageCount > 8192) then begin
      FGraph.Free;
      FGraph := TWebGraph.Create(DiscoveryStore);
      for F in FOpen do F.Outlined := 0;
    end;
  end;
  FStamp := LspMutations;
  Paths := FFiles();
  FSkipped := 0;
  Kept := TObjectList<TFile>.Create;
  try
    for Path in Paths do begin
      S := FServers.Find(Path);
      if (Path = '') or (S = nil) then Continue;
      if Kept.Count = DiscoveryFileLimit then begin Inc(FSkipped); Continue end;
      F := FileOf(Path);
      if F = nil then begin
        F := TFile.Create;
        F.Path := Path;
      end else FOpen.Extract(F);
      if F.Revision <> S.DocumentRevision(Path) then begin
        F.Edited := F.Edited or (F.Revision <> 0);
        F.Revision := S.DocumentRevision(Path);
        FRewritten.AddOrSetValue(FileKey(Path), FEpoch);
        F.Outline := nil;
        F.Outlined := 0;
        F.Heads := nil;
      end;
      Kept.Add(F);
    end;
  finally
    // Closing an edited file can take back what was not saved. If more has happened than the
    // closing, the text can have changed just before.
    for F in FOpen do
      if F.Edited or (Happened > FOpen.Count) then FRewritten.AddOrSetValue(FileKey(F.Path), FEpoch);
    FOpen.Free;
    FOpen := Kept;
  end;
  ForgetPassive;
  if FEnabled then
    for F in FOpen do
      if F.Outlined <> FEpoch then begin
        Q := TQuestion.Create;
        Q.Kind := qkOutline;
        Q.Path := F.Path;
        Q.Epoch := FEpoch;
        FPassive.Add(Q);
      end else begin
        F.Seek := True;
        F.SeekBases := True;
      end;
  if Outdated then
    case FState of
      asRunning: RestartAnalysis;
      // Its reports are outdated, and may have been thrown away.
      asComplete: FState := asIncomplete;
    end;
  Changed;
end;

procedure TSpiderDiscovery.NoteStep(Began: Int64; const Kind: String);
var Ended, Rate: Int64;
begin
  QueryPerformanceCounter(Ended);
  QueryPerformanceFrequency(Rate);
  Ended := (Ended - Began) * 1000000 div Rate;
  if Ended > FLongestUs then begin FLongestUs := Ended; FLongestKind := Kind end;
end;

procedure TSpiderDiscovery.NoteWork(Began: Int64);
var Ended: Int64;
begin
  QueryPerformanceCounter(Ended);
  Inc(FWork, Ended - Began);
end;

function TSpiderDiscovery.Current(EvidenceEpoch: Int64): Boolean;
begin
  Result := (EvidenceEpoch = FEpoch) and (FStamp = LspMutations) and (FLeases = Leases);
end;

procedure TSpiderDiscovery.Tick;
var Began: Int64;
begin
  if FTicking then Exit;
  FTicking := True;
  QueryPerformanceCounter(Began);
  try
    Refresh;
    if FLinkProofs or FBaseProofs or (FValidated > 0) or (FKept <> nil) then LookAgain;
    Digest;
    if FRenew <> '' then Renew;
    if FVisible then begin
      PumpAnalysis;
      PumpPassive;
    end;
  finally FTicking := False end;
  NoteStep(Began, 'tick');
  NoteWork(Began);
end;

{ The analysis }

// Finds the name at a place, and what tells it from others of the same name.
function TSpiderDiscovery.Place(const Path, Text: String; Line, Column: Integer; out Seed: TSeed): Boolean;
var S: String; First, Last, Start, I: Integer; Session: TLspSession;
begin
  Result := False;
  Seed := Default(TSeed);
  S := LineOf(Text, Line, Start);
  if (Start = 0) or (Column < 1) or (Column > Length(S) + 1) then Exit;
  First := Column;
  while (First > 1) and (S[First - 1] in Letters) do Dec(First);
  Last := Column;
  while (Last <= Length(S)) and (S[Last] in Letters) do Inc(Last);
  if (Last = First) or (S[First] in ['0'..'9']) then Exit;
  Session := FServers.Find(Path);
  if (Session = nil) or not TryLspOffset(S, First, Seed.Column, Session.Encoding) or
     not TryLspOffset(S, Last, Seed.Size, Session.Encoding) then Exit;
  Dec(Seed.Size, Seed.Column);
  Seed.Path := Path;
  Seed.Name := Copy(S, First, Last - First);
  Seed.LineText := Trim(S);
  Seed.Line := Line - 1;
  Inc(Start, First - 1);
  I := Pos(Seed.Name, Text);
  while I > 0 do begin
    if ((I = 1) or not (Text[I - 1] in Letters)) and
       ((I + Length(Seed.Name) > Length(Text)) or not (Text[I + Length(Seed.Name)] in Letters)) then begin
      Inc(Seed.Total);
      if I <= Start then Seed.Ordinal := Seed.Total;
    end;
    I := Pos(Seed.Name, Text, I + Length(Seed.Name));
  end;
  Result := True;
end;

// Finds the symbol of the analysis again in a text that has changed. True if it cannot
// be told which one it is: another symbol of the same name must not take its place.
function TSpiderDiscovery.SeedMoved: Boolean;
var Text: String; I, N, K, Line, LineStart: Integer; Found: TSeed;
begin
  Result := True;
  if not TextOf(FSeed.Path, Text) then Exit;
  N := 0;
  I := Pos(FSeed.Name, Text);
  while I > 0 do begin
    if ((I = 1) or not (Text[I - 1] in Letters)) and
       ((I + Length(FSeed.Name) > Length(Text)) or not (Text[I + Length(FSeed.Name)] in Letters)) then begin
      Inc(N);
      if N = FSeed.Ordinal then begin
        Line := 1;
        LineStart := 1;
        for K := 1 to I - 1 do
          if (Text[K] = #10) or ((Text[K] = #13) and (Text[K + 1] <> #10)) then begin Inc(Line); LineStart := K + 1 end;
        if not Place(FSeed.Path, Text, Line, I - LineStart + 1, Found) then Exit;
        if (Found.Total <> FSeed.Total) or (Found.LineText <> FSeed.LineText) then Exit;
        FSeed := Found;
        Exit(False);
      end;
    end;
    I := Pos(FSeed.Name, Text, I + Length(FSeed.Name));
  end;
end;

function TSpiderDiscovery.Analyze(const Path: String; Line, Column: Integer): String;
var Text: String; Seed: TSeed; S: TLspSession;
begin
  Refresh;
  S := FServers.Find(Path);
  if S = nil then Exit('No language server has this file.');
  if S.Lease = 0 then Exit(S.ServerName + ' is not ready.');
  if not TextOf(Path, Text) or not Place(Path, Text, Line, Column, Seed) then Exit('There is no name at the cursor.');
  Cancel;
  FSeed := Seed;
  FRenewals := 0;
  FKeep := False;
  BeginAnalysis;
  Result := '';
end;

function TSpiderDiscovery.AnalyzeAt(const Focus: TSpiderFocus): String;
var Text, S: String; Seed: TSeed; Session: TLspSession; Start, Column: Integer;
begin
  Refresh;
  if Focus.IsFile then Exit(ExtractFileName(Focus.Path) + ' is a file. Choose one of its symbols.');
  if FileOf(Focus.Path) = nil then
    Exit(Focus.Name + ' is in ' + ExtractFileName(Focus.Path) + ', which is not open. Open it to ask about this symbol.');
  Session := FServers.Find(Focus.Path);
  if (Session = nil) or (Session.Lease = 0) then Exit('The language server for ' + ExtractFileName(Focus.Path) + ' is not ready.');
  if Focus.Epoch <> FEpoch then Exit('The text has changed since ' + Focus.Name + ' was found.');
  if not TextOf(Focus.Path, Text) then Exit(ExtractFileName(Focus.Path) + ' could not be read.');
  S := LineOf(Text, Focus.Line + 1, Start);
  if (Start = 0) or not TryEditorColumn(S, Focus.Column, Column, Session.Encoding) or
     not Place(Focus.Path, Text, Focus.Line + 1, Column, Seed) or (Seed.Name <> Focus.Plain) then
    Exit(Focus.Name + ' has no name of its own in the text, so nothing can be asked about it.');
  Cancel;
  FSeed := Seed;
  FRenewals := 0;
  FKeep := True;
  BeginAnalysis;
  Result := '';
end;

function TSpiderDiscovery.SeedKey: String;
begin
  Result := LowerCase(FSeed.Path) + '|' + FSeed.Name + '|' + IntToStr(FSeed.Ordinal);
end;

// Its symbol can be asked about again.
procedure TSpiderDiscovery.Withdraw(Index: Integer);
begin
  FGraph.RemoveOrigin(FKept[Index].Scope);
  FInquired.Remove(FKept[Index].Subject);
  Delete(FKept, Index, 1);
end;

procedure TSpiderDiscovery.WithdrawFile(const Path: String);
var I: Integer; P: String;
begin
  for I := High(FKept) downto 0 do
    for P in FKept[I].Paths do
      if SameFileName(P, Path) then begin Withdraw(I); Break end;
end;

// Before the next analysis begins. In a text that has changed nothing is kept.
procedure TSpiderDiscovery.KeepVerdict;
var K: TKept; C: TCheck; I: Integer;
begin
  if not FKeep or (FAnalysisEpoch <> FEpoch) then begin
    // What the next one refuses must not stay from an earlier one.
    for I := High(FKept) downto 0 do Withdraw(I);
    if FVerdict <> '' then begin
      FGraph.RemoveOrigin(FVerdict);
      FInquired.Remove(FSubject);
    end;
  end else if FVerdict <> '' then begin
    K := Default(TKept);
    K.Scope := FVerdict;
    K.Seed := FVerdictSeed;
    K.Subject := FSubject;
    for C in FChecks do
      if C.Good then begin
        K.Sites := K.Sites + [PlaceKey(C.Path, C.Line, C.Column, '')];
        if (K.Paths = nil) or (K.Paths[High(K.Paths)] <> C.Path) then K.Paths := K.Paths + [C.Path];
      end;
    FKept := FKept + [K];
  end;
  FVerdict := '';
  for I := High(FKept) downto 0 do
    if (FKept[I].Seed = SeedKey) or (I < Length(FKept) - KeptAnalyses) then Withdraw(I);
end;

procedure TSpiderDiscovery.BeginAnalysis;
var F: TFile; Session: TLspSession; Place_: Integer; Line: String;

  procedure Add(Kind: TQuestionKind; const Path: String);
  var Q: TQuestion;
  begin
    Q := TQuestion.Create;
    Q.Kind := Kind;
    Q.Explicit := True;
    Q.Path := Path;
    Q.Name := FSeed.Name;
    Q.Line := FSeed.Line;
    Q.Column := FSeed.Column;
    Q.Size := FSeed.Size;
    Q.Owner := -1;
    Q.Epoch := FEpoch;
    FFrontier.Add(Q);
  end;

begin
  KeepVerdict;
  FSubject := '';
  ForgetAnalysis;
  FScopes.Clear;
  FLost := False;
  FQuestionCount := 0;
  FDone := 0;
  FGaps := Ord(FSkipped > 0); // their outlines are never asked for
  FProblem := '';
  FState := asRunning;
  FTarget := -1;
  FAnalysisEpoch := FEpoch;
  // Outlines first: they give a place the name of the function around it.
  Session := FServers.Find(FSeed.Path);
  for F in FOpen do
    if (F.Outlined <> FEpoch) and (FServers.Find(F.Path) = Session) and
       (SameFileName(F.Path, FSeed.Path) or (Session.DocumentSnapshotBytes(F.Path) <= LongestText)) then
      Add(qkOutline, F.Path);
  Add(qkDefinition, FSeed.Path);
  Add(qkReferences, FSeed.Path);
  Add(qkPrepare, FSeed.Path);
  F := FileOf(FSeed.Path);
  if (F <> nil) and UseContext(F.Path) then begin
    ReadLines(F.Path);
    if Offset(FSeed.Line, FSeed.Column, Place_) then SeekBases(F, Place_);
    // Whether it is a class is not known yet. Its line tells enough.
    if F.BaseLarge and LineText(FSeed.Line, Line) and (ContainsStr(Line, 'class ') or ContainsStr(Line, 'struct ')) then Inc(FGaps);
    DropLines;
  end;
  Changed;
end;

// Also an answer that is half stored: it would be taken for one about the next symbol.
procedure TSpiderDiscovery.ForgetAnalysis;
var I: Integer; Tickets: TArray<Int64>; Ticket: Int64;
begin
  Tickets := nil;
  for I := FAsked.Count - 1 downto 0 do
    if FAsked[I].Explicit then begin
      Tickets := Tickets + [FAsked[I].Ticket];
      FAsked.Delete(I);
    end;
  for Ticket in Tickets do FBroker.Cancel(Ticket);
  for I := FStoring.Count - 1 downto 0 do
    if FStoring[I].Explicit then begin
      if I = 0 then begin
        FProgress := Default(TProgress);
        DropLines;
      end;
      FStoring.Delete(I);
    end;
  FFrontier.Clear;
  FFailed.Clear;
  for I := FClasses.Count - 1 downto 0 do
    if FClasses[I].Explicit and not FClasses[I].Done then begin
      // It took the place of the question that is asked without the user.
      if FileOf(FClasses[I].Path) <> nil then FileOf(FClasses[I].Path).SeekBases := FEnabled;
      FClasses.Delete(I);
    end;
  FChecks.Clear;
  FUnchecked := 0;
  FValidated := 0;
  FRefusal := '';
  FAcross := False;
  FDenied := 0;
  FDenial := '';
  FRenew := '';
end;

procedure TSpiderDiscovery.RestartAnalysis;
begin
  ForgetAnalysis;
  if SeedMoved then begin
    FLost := True;
    FState := asIncomplete;
    FProblem := 'The text around ' + FSeed.Name + ' has changed. Start the analysis again.';
    Changed;
  end else BeginAnalysis;
end;

procedure TSpiderDiscovery.Cancel;
var I: Integer; Tickets: TArray<Int64>; Ticket: Int64;
begin
  if FState <> asRunning then Exit;
  FState := asCancelled;
  Tickets := nil;
  for I := 0 to FAsked.Count - 1 do
    if FAsked[I].Explicit then Tickets := Tickets + [FAsked[I].Ticket];
  // Each comes back through Receive and waits in the frontier for Resume.
  for Ticket in Tickets do FBroker.Cancel(Ticket);
  Changed;
end;

function TSpiderDiscovery.CanResume: Boolean;
begin
  Result := (FState = asCancelled) or
    ((FState = asIncomplete) and not FLost and ((FFailed.Count + FFrontier.Count > 0) or (FAnalysisEpoch <> FEpoch)));
end;

procedure TSpiderDiscovery.Resume;
var Q: TQuestion;
begin
  if not CanResume then Exit;
  Refresh;
  FState := asRunning;
  FProblem := '';
  FQuestionCount := 0;
  FRenewals := 0;
  while FFailed.Count > 0 do begin
    Q := FFailed.Extract(FFailed[0]);
    Q.Attempts := 0;
    Q.Waits := 0;
    Q.NotBefore := 0;
    FFrontier.Add(Q);
    Dec(FGaps);
    Dec(FDone);
  end;
  if FAnalysisEpoch <> FEpoch then RestartAnalysis;
  Changed;
end;

procedure TSpiderDiscovery.Conclude;
var Q: TQuestion; F: TSpiderFocus;
begin
  if FState <> asRunning then Exit;
  for Q in FAsked do if Q.Explicit then Exit;
  for Q in FStoring do if Q.Explicit then Exit;
  if FFrontier.Count > 0 then begin
    if FQuestionCount < AnalysisQuestions then Exit;
    FProblem := 'It stopped after ' + IntToStr(AnalysisQuestions) + ' questions.';
  end;
  if StartVerdict then Exit;
  if (FGaps > 0) or (FFrontier.Count > 0) then FState := asIncomplete else FState := asComplete;
  if SubjectFocus(F) then begin
    FSubject := F.Key;
    FInquired.AddOrSetValue(FSubject, FGaps + FFrontier.Count);
  end;
  Changed;
end;

{ Questions }

// Takes over the question if the broker accepts it.
function TSpiderDiscovery.Ask(Question: TQuestion): Boolean;
var I: TGraphIntent; Q: TQuestion;
begin
  I := Default(TGraphIntent);
  I.Method := MethodOf[Question.Kind];
  I.Path := Question.Path;
  I.Explicit := Question.Explicit;
  I.Focus := Question.Explicit;
  I.Needs := [FeatureOf[Question.Kind]];
  I.Receiver := Receive;
  // An item of the hierarchy is only sent in the epoch that it came from. Opening
  // files does not end that, so the broker is not told where it came from.
  if Question.Item <> '' then I.Params := '{"item":' + Question.Item + '}'
  else begin
    I.Params := '{"textDocument":{"uri":"' + PathToUri(Question.Path) + '"}';
    if Question.Kind = qkSyntax then
      I.Params := I.Params + ',"range":{"start":' + Position(Question.Line, Question.Column) +
        ',"end":' + Position(Question.Line, Question.Column + Question.Size) + '}'
    else if not (Question.Kind in [qkOutline, qkLinks]) then I.Params := I.Params + ',"position":' + Position(Question.Line, Question.Column);
    if Question.Kind = qkReferences then I.Params := I.Params + ',"context":{"includeDeclaration":false}';
    I.Params := I.Params + '}';
  end;
  // An index that is finished in the meantime does not complete an answer.
  Question.Limits := '';
  if FServers.Find(Question.Path) <> nil then
    Question.Limits := FServers.Find(Question.Path).AnswerScope(MethodOf[Question.Kind]);
  Question.Ticket := FBroker.Submit(I);
  Result := Question.Ticket <> 0;
  if not Result then Exit;
  for Q in FAsked do
    if Q.Ticket = Question.Ticket then begin
      // The same question twice, for example if a server names a symbol twice.
      if Question.Explicit then Inc(FDone);
      Question.Free;
      Exit;
    end;
  FAsked.Add(Question);
end;

procedure TSpiderDiscovery.PumpAnalysis;
var I, Out_: Integer; Q: TQuestion; Outlines: Boolean;
begin
  if (FState <> asRunning) or (FRenew <> '') then Exit;
  Out_ := 0;
  Outlines := False;
  for Q in FAsked do
    if Q.Explicit then begin
      Inc(Out_);
      Outlines := Outlines or (Q.Kind = qkOutline);
    end;
  for Q in FStoring do Outlines := Outlines or (Q.Explicit and (Q.Kind = qkOutline));
  for Q in FFrontier do Outlines := Outlines or ((Q.Kind = qkOutline) and (Q.Waits + Q.Attempts = 0));
  I := 0;
  while (I < FFrontier.Count) and (Out_ < 2) and (FQuestionCount < AnalysisQuestions) do begin
    Q := FFrontier[I];
    if Clock < Q.NotBefore then begin Inc(I); Continue end;
    if Outlines and (Q.Kind <> qkOutline) then begin Inc(I); Continue end;
    FFrontier.Extract(Q);
    Inc(FQuestionCount);
    if not Ask(Q) then begin
      // The broker is full, or the question is too large for it.
      Inc(Q.Attempts);
      Q.NotBefore := Clock + 1000;
      if Q.Attempts < AnalysisAttempts then FFrontier.Insert(I, Q)
      else Failed(Q, goOverloaded, '');
      Break;
    end;
    Inc(Out_);
  end;
  Conclude;
end;

procedure TSpiderDiscovery.CountPassive(Question: TQuestion; By: Integer);
begin
  Inc(FPassiveCount, By);
  if Question.Kind in [qkClass, qkBases, qkBaseName, qkBaseType] then Inc(FBaseCount, By);
end;

procedure TSpiderDiscovery.PumpPassive;
var I, N, Turn: Integer; Q: TQuestion; Next: TQuestions; F: TFile;
begin
  if not FEnabled then Exit;
  // The analysis comes first, but not while all of it waits for a server that does not
  // answer. The other servers have nothing to do with that.
  if FState = asRunning then begin
    for Q in FAsked do if Q.Explicit then Exit;
    for Q in FFrontier do if Clock >= Q.NotBefore then Exit;
  end;
  // One file for each tick. A long one takes some ms.
  for F in FOpen do
    if F.Seek then begin SeekNames(F); Exit end
    else if F.SeekBases and (F.Outlined = FEpoch) then begin SeekBases(F); Exit end;
  if (FPassive.Count = 0) or (FPassiveCount >= DiscoveryQuestions) then Exit;
  // A batch only opens when it can be used at once.
  if Clock < LspActivity + QWord(FBroker.Limits.QuietMs) then Exit;
  for Q in FAsked do if not Q.Explicit then Exit;
  Next := TQuestions.Create(False);
  try
    // Many classes do not take the place of everything else: half of a batch while others
    // wait, and after a number of questions no new class. What has begun is finished.
    N := 0;
    for Turn := 0 to 2 do
      for Q in FPassive do begin
        if Next.Count = 4 then Break;
        if (Clock < Q.NotBefore) or (Next.IndexOf(Q) >= 0) then Continue;
        if (Turn < 2) and (Q.Kind = qkClass) and (FBaseCount >= BaseQuestions) then Continue;
        if Q.Kind in [qkClass, qkBases, qkBaseName, qkBaseType] then begin
          if (Turn = 0) and (N = 2) then Continue;
          Inc(N);
        end;
        Next.Add(Q);
      end;
    if Next.Count = 0 then Exit;
    N := Next.Count;
    FBroker.BeginBatch(N);
    for I := 0 to N - 1 do begin
      Q := FPassive.Extract(Next[I]);
      CountPassive(Q, 1);
      if not Ask(Q) then Failed(Q, goOverloaded, '');
    end;
  finally Next.Free end;
end;

procedure TSpiderDiscovery.Receive(Ticket: Int64; Outcome: TGraphOutcome; Reply: TGraphReply);
var Q, Each: TQuestion; Began: Int64; Error, Kind: String;
begin
  Q := nil;
  for Each in FAsked do if Each.Ticket = Ticket then Q := Each;
  if Q = nil then Exit; // forgotten in the meantime
  QueryPerformanceCounter(Began);
  FAsked.Extract(Q);
  Kind := TitleOf[Q.Kind];
  if Q.Explicit and (FState = asCancelled) and not (Outcome in [goAnswered, goEmpty, goCapped]) then begin
    FFrontier.Insert(0, Q);
    Exit;
  end;
  if Q.Epoch <> FEpoch then Outcome := goStale;
  case Outcome of
    goAnswered, goEmpty, goCapped: begin
      if Reply <> nil then begin
        Q.Items := Copy(Reply.Items);
        Q.Seen := Reply.Seen;
        Q.Skipped := Reply.Skipped;
      end;
      if (Q.Limits = '') and UseContext(Q.Path) then Q.Limits := FSession.AnswerScope(MethodOf[Q.Kind]);
      if not Q.Explicit and (Q.Kind = qkDefinition) then FAnswered.AddOrSetValue(Q.Scope, True);
      FStoring.Add(Q);
      if FStoring.Count = 1 then Digest; // a small answer is done at once
    end;
    // The editor came first, or a file was opened. That is no failure. If a text has
    // changed, Refresh has thrown the question away or does so in the next tick.
    goPreempted, goStale, goCancelled:
      if Q.Explicit then FFrontier.Insert(0, Q)
      else begin FPassive.Insert(0, Q); CountPassive(Q, -1) end;
  else
    Error := '';
    if Reply <> nil then Error := Reply.Error;
    Failed(Q, Outcome, Error);
  end;
  Conclude;
  Changed;
  NoteStep(Began, Kind);
end;

procedure TSpiderDiscovery.Failed(Question: TQuestion; Outcome: TGraphOutcome; const Error: String);
var Answer: TAnswer; Reason: String;

  procedure Again(Ms: Integer);
  begin
    Question.NotBefore := Clock + QWord(Ms);
    if Question.Explicit then FFrontier.Add(Question) else FPassive.Add(Question);
  end;

begin
  Answer := anUnanswered;
  case Outcome of
    // Nothing was sent. The server owes an older answer or is not connected.
    goUnavailable, goDisconnected: begin
      Inc(Question.Waits);
      if not Question.Explicit then CountPassive(Question, -1);
      if not Question.Explicit or (Question.Waits < AnalysisWaits) then begin Again(5000); Exit end;
      Answer := anUnavailable;
      Reason := 'the language server does not answer';
    end;
    goTimedOut, goOverloaded: begin
      Inc(Question.Attempts);
      if Question.Attempts < AnalysisAttempts then begin Again(1000); Exit end;
      Reason := 'no answer in time';
    end;
    goUnsupported: begin
      Answer := anUnsupported;
      Reason := 'the language server does not offer it, or it cannot be stopped safely';
    end;
    goDeferred: begin
      Answer := anUnrequested;
      Reason := 'the file is too large to ask without you';
      if Question.Kind = qkBases then Reason := 'the bases of the bases are too many to ask without you';
    end;
    goOversized: Reason := 'the answer was too large';
    goInvalid: Reason := 'the answer could not be read';
    goError: begin
      Reason := 'the language server refused';
      if Error <> '' then Reason := Reason + ': ' + Copy(Error, 1, 200);
    end;
  else Reason := 'no answer' end;
  if (Question.Kind = qkOutline) and (FileOf(Question.Path) <> nil) then FileOf(Question.Path).Declined := Question.Epoch;
  Gap(Question, Answer, Reason);
  if not Question.Explicit then begin Question.Free; Exit end;
  Inc(FDone);
  Inc(FGaps);
  if Outcome in [goUnsupported, goError, goOversized] then Question.Free
  else FFailed.Add(Question); // worth another try when the user says so
end;

procedure TSpiderDiscovery.Digest;
var Q: TQuestion; Began, Now, Rate: Int64; Done: Boolean;
begin
  if FStoring.Count = 0 then Exit;
  QueryPerformanceCounter(Began);
  QueryPerformanceFrequency(Rate);
  Q := FStoring[0];
  Done := not UseContext(Q.Path);
  while not Done do begin
    try
      Done := StoreStep(Q);
    except
      // Such as a number that is none. Without this every tick would try it again.
      on Exception do begin
        Done := True;
        Gap(Q, anUnanswered, 'the answer could not be read');
        if Q.Explicit and (Q.Skipped = 0) then Inc(FGaps);
      end;
    end;
    QueryPerformanceCounter(Now);
    if (Now - Began) * 1000 >= Rate * StoringMs then Break;
  end;
  if (FTimer <> nil) and Done and (FStoring.Count = 1) then FTimer.Interval := 100
  else if FTimer <> nil then FTimer.Interval := 15;
  if not Done then Exit;
  DropLines;
  FProgress := Default(TProgress);
  if Q.Explicit and (Q.Kind <> qkVerdict) then begin
    Inc(FDone);
    if Q.Skipped > 0 then Inc(FGaps);
  end;
  FStoring.Delete(0);
  Conclude;
  Changed;
end;

function TSpiderDiscovery.StoreStep(Question: TQuestion): Boolean;
begin
  case Question.Kind of
    qkOutline: Result := OutlineStep(Question);
    qkLinks: Result := LinksStep(Question);
    qkImport: Result := ImportStep(Question);
    qkDefinition: Result := DefinitionStep(Question);
    qkReferences: Result := ReferencesStep(Question);
    qkPrepare: Result := PrepareStep(Question);
    qkSite, qkTarget, qkSyntax, qkMarks: Result := WitnessStep(Question);
    qkVerdict: Result := VerdictStep(Question);
    qkClass, qkBases, qkBaseName, qkBaseType: Result := ClassStep(Question);
  else Result := CallsStep(Question) end;
end;

{ The store }

function TSpiderDiscovery.UseContext(const Path: String): Boolean;
begin
  FSession := FServers.Find(Path);
  Result := FSession <> nil;
  if not Result then Exit;
  FRoot := FSession.WorkspaceRoot;
  if FRoot = '' then FRoot := '(no folder)';
  // Which settings the server really uses for a file is not known here.
  FConfig := FSession.ServerName;
end;

function TSpiderDiscovery.InContext(F: TFile): Boolean;
begin
  Result := (F <> nil) and (FServers.Find(F.Path) = FSession);
end;

function TSpiderDiscovery.FileNode(const Path: String): Integer;
var N: TWebNode;
begin
  N := Default(TWebNode);
  N.Root := FRoot;
  N.Config := FConfig;
  N.Source := Path;
  N.Qualified := ExtractFileName(Path);
  N.Kind := nkFile;
  Result := FGraph.Intern(N);
end;

function TSpiderDiscovery.NewNode(const Path, Name: String; Kind: TNodeKind; Line, Column: Integer): Integer;
var N: TWebNode;
begin
  N := Default(TWebNode);
  N.Root := FRoot;
  N.Config := FConfig;
  N.Source := Path;
  N.Qualified := Name;
  N.Kind := Kind;
  // Only its place tells it from others, and only until a text changes.
  N.Provisional := True;
  N.Binding := IntToStr(Line) + ':' + IntToStr(Column);
  Result := FGraph.Intern(N);
end;

// The symbol of an outline whose own name is at this place, else a new node. It is not
// enough to be inside of it: an overload can call another one of the same name.
// nkExternal: the server did not say what it is.
function TSpiderDiscovery.NodeAt(const Path, Name: String; Kind: TNodeKind; Line, Column: Integer): Integer;
var F: TFile; I: Integer; Plain: String;
begin
  F := FileOf(Path);
  if F = nil then Exit(NewNode(Path, Name, Kind, Line, Column));
  Plain := PlainName(Name);
  // They are sorted, so the last one that fits is the innermost.
  if (F.Outlined = FEpoch) and InContext(F) then
    for I := High(F.Outline) downto 0 do
      if (((Line = F.Outline[I].NameLine) and (Column = F.Outline[I].NameColumn)) or
          ((Line = F.Outline[I].Line) and (Column = F.Outline[I].Column))) and
         (F.Outline[I].Node >= 0) and (F.Outline[I].Plain = Plain) and
         ((F.Outline[I].Kind = Kind) or ((Kind = nkExternal) and (F.Outline[I].Kind <> nkGroup))) then
        Exit(F.Outline[I].Node);
  Result := NewNode(F.Path, Name, Kind, Line, Column);
end;

// The innermost function or type around a place, else its file.
function TSpiderDiscovery.OwnerAt(const Path: String; Line, Column: Integer): Integer;
var F: TFile; I: Integer;
begin
  F := FileOf(Path);
  if F = nil then Exit(FileNode(Path));
  if (F.Outlined = FEpoch) and InContext(F) then
    for I := High(F.Outline) downto 0 do
      if Within(Line, Column, F.Outline[I]) and (F.Outline[I].Node >= 0) and (F.Outline[I].Kind in [nkCallable, nkType]) then
        Exit(F.Outline[I].Node);
  Result := FileNode(F.Path);
end;

// What the analysis is about.
function TSpiderDiscovery.SeedNode: Integer;
begin
  Result := NodeAt(FSeed.Path, FSeed.Name, nkExternal, FSeed.Line, FSeed.Column);
  if (Result >= 0) and (FGraph.Nodes[Result].Kind = nkExternal) and (FTarget >= 0) then Result := FTarget;
end;

procedure TSpiderDiscovery.ReadLines(const Path: String);
var I, Count: Integer;
begin
  if SameFileName(FTextPath, Path) then Exit;
  FreeAndNil(FProof);
  FreeAndNil(FPyProof);
  FTextPath := Path;
  FLines := nil;
  if not TextOf(Path, FText) then Exit;
  SetLength(FLines, 256);
  FLines[0] := 1;
  Count := 1;
  for I := 1 to Length(FText) do
    if (FText[I] = #10) or ((FText[I] = #13) and ((I = Length(FText)) or (FText[I + 1] <> #10))) then begin
      if Count = Length(FLines) then SetLength(FLines, Count * 2);
      FLines[Count] := I + 1;
      Inc(Count);
    end;
  SetLength(FLines, Count);
end;

procedure TSpiderDiscovery.DropLines;
begin
  FreeAndNil(FProof);
  FreeAndNil(FPyProof);
  FText := '';
  FTextPath := '';
  FLines := nil;
end;

function TSpiderDiscovery.LineText(Line: Integer; out Text: String): Boolean;
var Last: Integer;
begin
  Text := '';
  Result := (Line >= 0) and (Line < Length(FLines));
  if not Result then Exit;
  if Line < High(FLines) then Last := FLines[Line + 1] - 1 else Last := Length(FText);
  while (Last >= FLines[Line]) and (FText[Last] in [#10, #13]) do Dec(Last);
  Text := Copy(FText, FLines[Line], Last - FLines[Line] + 1);
end;

function TSpiderDiscovery.Offset(Line, Column: Integer; out Value: Integer): Boolean;
var Text: String;
begin
  Result := LineText(Line, Text) and TryEditorColumn(Text, Column, Value, FSession.Encoding);
  if Result then Inc(Value, FLines[Line] - 1);
end;

// A report, and never more. Grade then gives "uncertain" at best, since nobody has
// checked the binding or what else it depends on.
function TSpiderDiscovery.NewFact(Question: TQuestion; Relation: TRelation; Src, Dst: Integer; const Path: String;
  Line, Column, EndLine, EndColumn: Integer; out Fact: TWebFact): Boolean;

var F: TFile; Known: Boolean;
begin
  Fact := Default(TWebFact);
  Result := (Src >= 0) and (Dst >= 0);
  if not Result then Exit;
  F := FileOf(Path);
  Known := F <> nil;
  if Known then begin
    ReadLines(F.Path);
    // A place outside the text cannot belong to it.
    Known := Offset(Line, Column, Fact.Site.First) and Offset(EndLine, EndColumn, Fact.Site.Limit);
    Dec(Fact.Site.First); // from 0
    Dec(Fact.Site.Limit);
    if not Known then Exit(False);
  end;
  Fact.Src := Src;
  Fact.Dst := Dst;
  Fact.Kind := Relation;
  if F <> nil then begin
    Fact.Site.Source := F.Path;
    Fact.Site.Incarnation := 'r' + IntToStr(F.Revision);
    Fact.Site.Encoding := 'bytes';
    // Another server's buffer can differ from what this server has read.
    if InContext(F) then Fact.SiteState := wfMatched;
  end else begin
    // Nobody has read this file, so there are only the numbers of the server.
    Fact.Site.Source := Path;
    Fact.Site.Incarnation := 'not read';
    Fact.Site.Encoding := 'line and column';
    Fact.Site.First := (Line and $3FFFF) * 4096 + (Column and $FFF);
    Fact.Site.Limit := (EndLine and $3FFFF) * 4096 + (EndColumn and $FFF);
    Fact.SiteState := wfUnknown;
  end;
  if Fact.Site.Limit <= Fact.Site.First then Fact.Site.Limit := Fact.Site.First + 1;
  Fact.Site.OriginalRange := Format('%d:%d-%d:%d', [Line, Column, EndLine, EndColumn]);
  Fact.Provider := FSession.ServerName;
  if Question.Explicit and (Relation <> wrInherits) and (Fact.Provider = 'clangd') and not SameFileName(FGraph.Nodes[Dst].Source, Path) then FAcross := True;
  Fact.Method := MethodOf[Question.Kind];
  Fact.Session := QWord(FSession.Lease);
  Fact.Support := wsReport;
  Fact.Applies := waApplicable; // to the settings of this server, whatever they are
  Fact.TargetState := wfUnknown;
  if InContext(FileOf(FGraph.Nodes[Dst].Source)) then Fact.TargetState := wfMatched;
  Fact.InputState := wfUnknown;
  Fact.IndexState := wfUnknown;
end;

function TSpiderDiscovery.ScopeOf(Question: TQuestion): String;
var C: TClassCheck;
begin
  Result := TitleOf[Question.Kind];
  if Question.Kind = qkVerdict then Exit(ValidatedMethod + '|' + FConfig + '|' + FRoot + '|' + Question.Path + '|' + SeedKey);
  // All of one class under one name, so that its result takes the place of a gap.
  if Question.Kind in [qkClass, qkBases, qkBaseName, qkBaseType] then
    for C in FClasses do
      if C.Id = Question.Check then
        Exit(Result + '|' + IntToStr(C.Line) + ':' + IntToStr(C.Column) + '|' + FConfig + '|' + FRoot + '|' + C.Path);
  if Question.Kind in [qkSite, qkTarget, qkSyntax, qkMarks, qkImport] then
    Result := Result + '|' + IntToStr(Ord(Question.Kind)) + '|' + IntToStr(Question.Line) + ':' + IntToStr(Question.Column)
  else if Question.Kind in [qkIncoming, qkOutgoing] then
    Result := MethodOf[Question.Kind] + '|' + Question.Name + '|' + IntToStr(Question.Line) + ':' + IntToStr(Question.Column)
  else if Question.Explicit and (Question.Kind <> qkOutline) then
    Result := MethodOf[Question.Kind] + '|' + Question.Name + '|' + IntToStr(FSeed.Ordinal)
  else if Question.Kind = qkDefinition then
    Exit(Question.Scope);
  Result := Result + '|' + FConfig + '|' + FRoot + '|' + Question.Path;
end;

procedure TSpiderDiscovery.Store(Question: TQuestion; Relation: TRelation; const Scope: String; const Facts: TArray<TWebFact>;
  Count, Mapped: Integer; Capped: Boolean; const Reason: String);
var C, Outcome: TCoverage; I: Integer; Marked: TArray<TWebFact>;
begin
  C := Default(TCoverage);
  C.Scope := Scope;
  C.Reason := Question.Limits;
  if Reason <> '' then begin
    if C.Reason <> '' then C.Reason := C.Reason + ' Also, ';
    C.Reason := C.Reason + Reason;
  end;
  C.Partial := Question.Limits <> '';
  C.Seed := FileNode(Question.Path);
  C.Kind := Relation;
  C.Direction := wdForward;
  Inc(FSequence);
  C.Sequence := FSequence;
  C.Count := Count;
  if Count > 0 then C.Answer := anAnswered else C.Answer := anEmpty;
  C.Capped := Capped;
  C.MappedItemsKnown := True;
  if Length(Facts) > 0 then C.MappedItems := Mapped;
  Marked := Copy(Facts);
  for I := 0 to High(Marked) do Marked[I].Origin := Scope;
  // An incomplete answer is added to what is there. Outdated reports must not stay with it.
  if C.Partial or Capped or (Mapped < Count) then FGraph.RemoveOrigin(Scope);
  if FGraph.Submit(C, Marked, FGraph.Fence, Outcome) then begin
    // Uses that come with the calls are counted with them.
    if Question.Explicit and not Capped and not StartsStr('uses|', Scope) and (C.Partial or ((Count > 0) and (Outcome.Unmaterialized > 0))) then Inc(FGaps);
  end else if Question.Explicit then begin
    Inc(FGaps);
    if Outcome.AdmissionLoss = alInvalidBatch then FProblem := 'An answer does not fit together.'
    else FProblem := 'There is no room for all results.';
  end;
  if Question.Explicit then FScopes.AddOrSetValue(Scope, True);
end;

// Makes the answer a partial one.
procedure TSpiderDiscovery.Lacks(Question: TQuestion; const What: String);
begin
  if Question.Limits <> '' then Question.Limits := Question.Limits + ' Also, ';
  Question.Limits := Question.Limits + What;
end;

procedure TSpiderDiscovery.Gap(Question: TQuestion; Answer: TAnswer; const Reason: String);
var C: TCoverage; Scope: String;
begin
  if not UseContext(Question.Path) then Exit;
  Scope := ScopeOf(Question);
  C := Default(TCoverage);
  C.Scope := Scope;
  C.Reason := Reason;
  C.Seed := FileNode(Question.Path);
  C.Kind := RelationOf[Question.Kind];
  C.Direction := wdForward;
  Inc(FSequence);
  C.Sequence := FSequence;
  C.Answer := Answer;
  FGraph.RemoveOrigin(Scope); // what is left there is outdated
  FGraph.Submit(C, [], FGraph.Fence);
  if Question.Explicit then FScopes.AddOrSetValue(Scope, True);
end;

function ParseItem(const Text: String): TJSONData;
begin
  Result := nil;
  try
    Result := GetJSON(Text, True);
  except
    on Exception do ; // counted as not understood
  end;
end;

function CompareSymbols(constref A, B: TOutlineSymbol): Integer;
begin
  Result := A.Line - B.Line;
  if Result = 0 then Result := A.Column - B.Column;
  // The outer one first.
  if Result = 0 then Result := B.EndLine - A.EndLine;
  if Result = 0 then Result := B.EndColumn - A.EndColumn;
end;

// A flat outline only says where the declaration begins. The name is in its first
// lines, for a function before a bracket. Not found, the beginning stays. This decides
// where the user is taken, never which symbol it is.
procedure TSpiderDiscovery.FindName(var S: TOutlineSymbol);
const HeadLines = 8; LongestLine = 1000;
var L, I, First, Column: Integer; Text: String; Found: Boolean;
begin
  if (S.NameLine <> S.Line) or (S.NameColumn <> S.Column) or (S.Plain = '') or not (S.Plain[1] in Letters) then Exit;
  Found := False;
  for L := S.Line to Min(S.EndLine, S.Line + HeadLines - 1) do begin
    if not LineText(L, Text) then Exit;
    if Length(Text) > LongestLine then SetLength(Text, LongestLine);
    First := 1;
    if (L = S.Line) and not TryEditorColumn(Text, S.Column, First, FSession.Encoding) then Exit;
    I := PosEx(S.Plain, Text, First);
    while I > 0 do begin
      First := I + Length(S.Plain);
      if ((I = 1) or not (Text[I - 1] in Letters)) and ((First > Length(Text)) or not (Text[First] in Letters)) then begin
        while (First <= Length(Text)) and (Text[First] = ' ') do Inc(First);
        if (not Found or ((First <= Length(Text)) and (Text[First] = '('))) and TryLspOffset(Text, I, Column, FSession.Encoding) then begin
          S.NameLine := L;
          S.NameColumn := Column;
          Found := True;
        end;
        if Found and ((S.Kind <> nkCallable) or ((First <= Length(Text)) and (Text[First] = '('))) then Exit;
      end;
      I := PosEx(S.Plain, Text, First);
    end;
  end;
end;

function TSpiderDiscovery.OutlineStep(Question: TQuestion): Boolean;
var F: TFile; V: TJSONData; I, Parent: Integer; Mark: String;

  procedure Add(Value: TJSONData; Depth: Integer);
  var P: TReportedPlace; Kids: TJSONData; K: Integer;
  begin
    with FProgress do begin
      if (Count >= GraphItemLimit) or (Depth > 32) or not ReadPlace(Value, F.Path, P) or (P.Name = '') or
         not SameFileName(P.Path, F.Path) then begin Inc(Lost); Exit end;
      if Count = Length(List) then SetLength(List, Count * 2 + 32);
      List[Count] := Default(TOutlineSymbol);
      List[Count].Name := P.Name;
      List[Count].Plain := PlainName(P.Name);
      List[Count].Kind := KindOf(P.Kind);
      List[Count].Line := P.Line;
      List[Count].Column := P.Column;
      List[Count].EndLine := P.EndLine;
      List[Count].EndColumn := P.EndColumn;
      List[Count].NameLine := P.NameLine;
      List[Count].NameColumn := P.NameColumn;
      Inc(Count);
    end;
    Kids := TJSONObject(Value).Find('children');
    if Kids is TJSONArray then
      for K := 0 to Kids.Count - 1 do Add(Kids.Items[K], Depth + 1);
  end;

begin
  Result := False;
  F := FileOf(Question.Path);
  if F = nil then Exit(True);
  with FProgress do begin
    if (Phase = 0) and (Next < Length(Question.Items)) then begin
      V := ParseItem(Question.Items[Next]);
      try
        if V <> nil then Add(V, 0);
      finally V.Free end;
      Inc(Next);
      Exit;
    end;
    if Phase = 0 then begin
      SetLength(List, Count);
      TArrayHelper<TOutlineSymbol>.Sort(List, TComparer<TOutlineSymbol>.Construct(CompareSymbols));
      SetLength(Stack, Count + 1);
      SetLength(Facts, Count);
      Next := 0;
      Phase := 1;
      Exit;
    end;
    // Which symbol lies in which other one follows from their places alone.
    if Next < Count then begin
      I := Next;
      while (Top > 0) and not Within(List[I].Line, List[I].Column, List[Stack[Top - 1]]) do Dec(Top);
      List[I].Qualified := List[I].Name;
      if Top > 0 then begin
        Mark := '::';
        if SameText(FSession.ServerName, 'Pyright') then Mark := '.';
        Parent := List[Stack[Top - 1]].Node;
        List[I].Qualified := List[Stack[Top - 1]].Qualified + Mark + List[I].Name;
      end else Parent := FileNode(F.Path);
      ReadLines(F.Path);
      FindName(List[I]);
      List[I].Node := NewNode(F.Path, List[I].Qualified, List[I].Kind, List[I].NameLine, List[I].NameColumn);
      Stack[Top] := I;
      Inc(Top);
      if NewFact(Question, wrContains, Parent, List[I].Node, F.Path, List[I].Line, List[I].Column,
         List[I].EndLine, List[I].EndColumn, Facts[Mapped]) then Inc(Mapped) else Inc(Lost);
      Inc(Next);
      Exit;
    end;
    SetLength(Facts, Mapped);
    F.Outline := List;
    F.Outlined := FEpoch;
    if Lost > 0 then Lacks(Question, Several(Lost, 'symbol was', 'symbols were') + ' not understood');
    // With nested symbols there are more reports than items.
    if Mapped > Question.Seen then Mapped := Question.Seen;
    Store(Question, wrContains, ScopeOf(Question), Facts, Question.Seen, Mapped, Question.Skipped > 0);
  end;
  for I := FPassive.Count - 1 downto 0 do
    if (FPassive[I].Kind = qkOutline) and SameFileName(FPassive[I].Path, F.Path) then FPassive.Delete(I);
  F.Seek := FEnabled;
  F.SeekBases := FEnabled;
  Result := True;
end;

// Thinks of the definitions to ask for: each name once for each function that calls it.
procedure TSpiderDiscovery.SeekNames(F: TFile);
const Examined = 1500;
var Line, Scope, Declared: String; Names: TArray<TNamePlace>; N: TNamePlace; Q: TQuestion;
  I, K, Column, Size, Owner, Added: Integer; Skip: Boolean; Seen: TDictionary<String, Boolean>;
begin
  F.Seek := False;
  F.Unasked := 0;
  if not UseContext(F.Path) or (FSession.DocumentSnapshotBytes(F.Path) > LongestText) then Exit;
  Seen := TDictionary<String, Boolean>.Create;
  try
    ReadLines(F.Path);
    // A cheap scheduling hint only. The lexer checks actual directives at delivery.
    if (FSession.ServerName = 'clangd') and (Pos('include', FText) > 0) and (Pos('#', FText) > 0) then begin
      Q := TQuestion.Create;
      Q.Kind := qkLinks;
      Q.Path := F.Path;
      Q.Epoch := FEpoch;
      FPassive.Add(Q);
    end;
    if FSession.ServerName = 'Pyright' then SeekImports(F);
    Names := CalledNames(FText, SameText(FSession.ServerName, 'Pyright'));
    Added := 0;
    for I := 0 to High(Names) do begin
      N := Names[I];
      if (I >= Examined) or (Added >= DiscoveryNames) then begin
        F.Unasked := Length(Names) - I;
        Break;
      end;
      if not LineText(N.Line - 1, Line) or not TryLspOffset(Line, N.First, Column, FSession.Encoding) or
         not TryLspOffset(Line, N.First + Length(N.Name), Size, FSession.Encoding) then Continue;
      Dec(Size, Column);
      // Where a function is declared, its name comes first inside its own range.
      Skip := False;
      for K := 0 to High(F.Outline) do
        if Within(N.Line - 1, Column, F.Outline[K]) and (F.Outline[K].Plain = N.Name) then begin
          Declared := 'declared|' + IntToStr(K);
          if Seen.ContainsKey(Declared) then Continue;
          Seen.Add(Declared, True);
          Skip := True;
        end;
      if Skip then Continue;
      Owner := OwnerAt(F.Path, N.Line - 1, Column);
      if Owner < 0 then Continue;
      Scope := 'definition|' + N.Name + '|' + FGraph.Nodes[Owner].Qualified + '|' + FConfig + '|' + FRoot + '|' + F.Path;
      if Seen.ContainsKey(Scope) then Continue;
      Seen.Add(Scope, True);
      Inc(Added);
      if FAnswered.ContainsKey(Scope) then Continue;
      Q := TQuestion.Create;
      Q.Kind := qkDefinition;
      Q.Path := F.Path;
      Q.Name := N.Name;
      Q.Scope := Scope;
      Q.Line := N.Line - 1;
      Q.Column := Column;
      Q.Size := Size;
      Q.Epoch := FEpoch;
      FPassive.Add(Q);
    end;
  finally
    Seen.Free;
    DropLines;
  end;
end;

// File links come from the current main document of clangd, never from searching
// the workspace by basename. Do not open, stat or index a target here.
function LocalLink(const Uri, Root: String): String;
var Path, Part, Device: String; I: Integer;
begin
  Result := '';
  if (Length(Uri) > 3072) or not StartsText('file:///', Uri) then Exit;
  Path := UriToPath(Uri);
  if (Length(Path) < 4) or (Length(Path) > 1024) or not (Path[1] in ['a'..'z', 'A'..'Z']) or
     (Copy(Path, 2, 2) <> ':\') then Exit;
  Path[1] := UpCase(Path[1]);
  if not StartsStr(IncludeTrailingPathDelimiter(Root), Path) or
     (Pos('\..\', Path) > 0) or (Pos('\.\', Path) > 0) or (Pos('\\', Path) > 0) then Exit;
  for I := 3 to Length(Path) do
    if (Path[I] < ' ') or (Path[I] in ['?', '*', '|', '<', '>', '"', ':']) then Exit;
  for Part in Copy(Path, 4, MaxInt).Split(['\']) do begin
    if (Part = '') or (Part[Length(Part)] in ['.', ' ']) then Exit;
    Device := UpperCase(Trim(Copy(Part, 1, Pos('.', Part + '.') - 1)));
    if MatchStr(Device, ['CON', 'NUL', 'PRN', 'AUX', 'CONIN$', 'CONOUT$']) or
       ((Length(Device) = 4) and MatchStr(Copy(Device, 1, 3), ['COM', 'LPT'])) then Exit;
  end;
  Result := Path;
end;

procedure TSpiderDiscovery.SeekImports(F: TFile);
var Py: TPyText; Site: TImportSite; Q: TQuestion; Line, Column: Integer; Text: String;
begin
  F.ImportGaps := 0;
  if Pos('import', FText) = 0 then Exit;
  if Length(FText) > 65536 then begin Inc(F.ImportGaps); Exit end;
  Py := TPyText.Create(FText);
  try
    Line := 0;
    for Site in Py.Imports(F.ImportGaps) do begin
      while (Line < High(FLines)) and (FLines[Line + 1] <= Site.First) do Inc(Line);
      if not LineText(Line, Text) or not TryLspOffset(Text, Site.First - FLines[Line] + 1, Column, FSession.Encoding) then begin
        Inc(F.ImportGaps);
        Continue;
      end;
      Q := TQuestion.Create;
      Q.Kind := qkImport;
      Q.Path := F.Path;
      Q.Name := Site.Name;
      Q.Statement := Site.Statement;
      Q.Line := Line;
      Q.Column := Column;
      Q.Size := Length(Site.Name); // the admitted names are ASCII
      Q.Epoch := FEpoch;
      FPassive.Add(Q);
    end;
  finally Py.Free end;
end;

// A module definition from Pyright is a location at the start of its file.
// An ordinary symbol definition, a stub elsewhere or a list of alternatives
// is insufficient. Even an exact answer cannot attest the environment.
function TSpiderDiscovery.ImportStep(Question: TQuestion): Boolean;
var L, C, E, D: Integer; Item: TJSONData; Path, Name: String; F: TWebFact; Target: TFile;
begin
  Result := True;
  if (Question.Seen <> 1) or (Length(Question.Items) <> 1) or (Question.Skipped <> 0) then begin
    Gap(Question, anUnanswered, Question.Statement + ' has no unique complete module answer');
    Exit;
  end;
  Item := ParseItem(Question.Items[0]);
  try
    Path := '';
    if ReadRange(Item, 'range', L, C, E, D) and (L = 0) and (C = 0) and (E = 0) and (D = 0) and
       (TJSONObject(Item).Find('location') = nil) and (TJSONObject(Item).Find('targetUri') = nil) then
      Path := LocalLink(TJSONObject(Item).Get('uri', ''), FRoot);
  finally Item.Free end;
  Name := ChangeFileExt(ExtractFileName(Path), '');
  if Name = '__init__' then Name := ExtractFileName(ExtractFileDir(Path));
  Target := FileOf(Path);
  if not MatchStr(ExtractFileExt(Path), ['.py', '.pyi', '.pyw']) or (Name <> Question.Name) or
     ((Target <> nil) and (Target.Path <> Path)) or
     not NewFact(Question, wrImports, FileNode(Question.Path), FileNode(Path), Question.Path,
       Question.Line, Question.Column, Question.Line, Question.Column + Question.Size, F) then begin
    Gap(Question, anUnanswered, Question.Statement + ' has no matching local module location');
    Exit;
  end;
  F.Reason := 'module in ' + Question.Statement + ' (environment and search order unverified)';
  if StartsStr('from', Question.Statement) then
    F.Reason := F.Reason + ', imported member binding unknown';
  if FSession.OthersChanged(Question.Path) then F.SiteState := wfStale;
  Store(Question, wrImports, ScopeOf(Question), [F], 1, 1, False);
end;

function FirstLookup(const Source, Literal, Target: String): Boolean;
var Name: String;
begin
  Result := False;
  if Literal[1] <> '"' then Exit;
  Name := StringReplace(Copy(Literal, 2, Length(Literal) - 2), '/', '\', [rfReplaceAll]);
  // A child directory may be a junction outside the watched root.
  Result := (Pos('\', Name) = 0) and (ExtractFilePath(Source) + Name = Target);
end;

function TSpiderDiscovery.LinksStep(Question: TQuestion): Boolean;
var I, L, C, E, D, A, B: Integer; Item: TJSONData; F, T: TFile; Proof: TCText;
  Site: TIncludeSite; Fact: TWebFact; Why: String;
begin
  Result := False;
  F := FileOf(Question.Path);
  if (F = nil) or (FSession.DocumentSnapshotBytes(F.Path) > LongestText) then begin
    Gap(Question, anUnavailable, 'the current source could not be checked');
    Exit(True);
  end;
  ReadLines(F.Path);
  with FProgress do begin
    if Phase = 0 then begin
      Proof := TCText.Create(FText, ExtractFileExt(F.Path) <> '.c', True);
      try
        Headers := Proof.Includes;
        Lost := Proof.Directives;
        Cut := Proof.Unclear or (Proof.Directives > IncludeLimit) or (Question.Skipped > 0);
      finally Proof.Free end;
      SetLength(Facts, Length(Headers));
      Phase := 1;
      Exit;
    end;
    // Finish matching the whole answer before admitting even the first witness.
    if (Phase = 1) and (Next < Length(Question.Items)) then begin
      Item := ParseItem(Question.Items[Next]);
      Inc(Next);
      try
        if not ReadRange(Item, 'range', L, C, E, D) or (L <> E) or
           not Offset(L, C, A) or not Offset(E, D, B) then begin Cut := True; Exit end;
        for I := 0 to High(Headers) do
          if (Headers[I].First = A) and (Headers[I].Limit = B) then begin
            Inc(Links[I].Answers);
            Links[I].Path := LocalLink(TJSONObject(Item).Get('target', ''), FRoot);
            Links[I].Line := L;
            Links[I].First := C;
            Links[I].Limit := D;
            Exit;
          end;
      finally Item.Free end;
      Exit;
    end;
    if Phase = 1 then begin
      Phase := 2;
      Next := 0;
      Src := FileNode(F.Path);
      Refusal := Doubt(F.Path);
      if (Refusal = '') and FOnUnsaved(F.Path) then Refusal := 'the source is unsaved';
    end;
    if Next < Length(Headers) then begin
      I := Next;
      Inc(Next);
      Site := Headers[I];
      with Links[I] do begin
        if (Answers <> 1) or (Path = '') then Exit;
        T := FileOf(Path);
        if (T <> nil) and (T.Path <> Path) then Exit;
        if not NewFact(Question, wrIncludes, Src, FileNode(Path), F.Path, Line, First, Line, Limit, Fact) then Exit;
        Fact.Reason := 'literal include ' + Site.Literal;
        Why := Refusal;
        if FSession.OthersChanged(F.Path) then begin
          Fact.SiteState := wfStale;
          Why := 'disk inputs changed, reopen the source';
        end else if Cut or (Question.Limits <> '') then Why := 'incomplete answer or uncertain source'
        else if not Site.Unconditional then Why := 'conditional or complex directive'
        else if not InContext(T) then Why := 'target not open in this workspace'
        else if (IncludeTrailingPathDelimiter(FRoot) <> ExtractFilePath(F.Path)) or
                not FirstLookup(F.Path, Site.Literal, Path) then Why := 'search order unknown'
        else if (Why = '') and (FOnUnsaved(T.Path) or FOnUnsaved(F.Path)) then Why := 'unsaved endpoint';
        if Why = '' then begin
          F.LinkWitness := True;
          T.LinkWitness := True;
          FLinkProofs := True;
          Fact.Support := wsProof;
          Fact.Proof := 'clangd document link and first quoted lookup agree';
          Fact.ProofFence := FGraph.Fence;
          Fact.InputState := wfMatched;
          SetLength(Fact.Inputs, 2);
          Fact.Inputs[0].Key := F.Path;
          Fact.Inputs[0].Fingerprint := Fact.Site.Incarnation;
          Fact.Inputs[1].Key := T.Path;
          Fact.Inputs[1].Fingerprint := 'r' + IntToStr(T.Revision);
        end else Fact.Reason := Fact.Reason + ' (' + Why + ')';
        Facts[Mapped] := Fact;
        Inc(Mapped);
        Dec(Lost);
      end;
      Exit;
    end;
    SetLength(Facts, Mapped);
    if Lost > 0 then Lacks(Question, ExtractFileName(F.Path) + ': ' +
      Several(Lost, 'directive without a unique local link', 'directives without unique local links') +
      ' (missing, conditional, macro, ambiguous or external)');
    if Cut then Lacks(Question, 'the source or answer could not be checked completely');
    Store(Question, wrIncludes, ScopeOf(Question), Facts, Question.Seen, Mapped, Question.Skipped > 0);
    Result := True;
  end;
end;

{ Base classes }

// Thinks of the classes to ask about: those with a base clause. Only: the class of the
// analysis, by the place of its name.
procedure TSpiderDiscovery.SeekBases(F: TFile; Only: Integer);
var Text: TCText; C: TBaseClause; K: TClassCheck; I, N, Skipped: Integer; Known: Boolean;

  function Place(At: Integer; const Name: String; out Line, Column, Size: Integer): Boolean;
  var S: String; Low_, High_: Integer;
  begin
    Low_ := 0;
    High_ := High(FLines);
    while Low_ < High_ do
      if FLines[(Low_ + High_ + 1) div 2] <= At then Low_ := (Low_ + High_ + 1) div 2 else High_ := (Low_ + High_ + 1) div 2 - 1;
    Line := Low_;
    Result := LineText(Line, S) and TryLspOffset(S, At - FLines[Line] + 1, Column, FSession.Encoding) and
      TryLspOffset(S, At - FLines[Line] + 1 + Length(Name), Size, FSession.Encoding);
    if Result then Dec(Size, Column);
  end;

begin
  if Only = 0 then begin F.SeekBases := False; F.BaseGaps := 0 end;
  if not UseContext(F.Path) or (FSession.ServerName <> 'clangd') or (ExtractFileExt(F.Path) = '.c') then Exit;
  F.BaseLarge := FSession.DocumentSnapshotBytes(F.Path) > LongestText;
  if F.BaseLarge then Exit;
  ReadLines(F.Path);
  Text := nil;
  try
    if (Pos(':', FText) = 0) or ((Pos('class', FText) = 0) and (Pos('struct', FText) = 0)) then Exit;
    Text := TCText.Create(FText, True);
    N := 0;
    for C in Text.BaseClauses(F.Heads, Skipped, Only) do begin
      K := TClassCheck.Create;
      if not Place(C.Head.At, C.Head.Name, K.Line, K.Column, K.Size) then begin K.Free; Inc(Skipped); Continue end;
      Known := False;
      for I := FClasses.Count - 1 downto 0 do
        if (FClasses[I].Path = F.Path) and (FClasses[I].Line = K.Line) and (FClasses[I].Column = K.Column) then
          if Only = 0 then begin
            Known := True;
            // No text has changed, so the answers stay. But the file of a base can be open now.
            if FClasses[I].Shut then StoreBases(FClasses[I], False);
          end;
          // The analysis asks again. What is known stays, and is watched, until its answer
          // is there: see ClassStep.
      if Known then begin K.Free; Continue end;
      Inc(FClassNumber);
      K.Id := FClassNumber;
      K.Explicit := Only > 0;
      K.Path := F.Path;
      K.Name := C.Head.Name;
      K.Doubt := C.Head.Doubt;
      if C.Skipped > 0 then K.Lacks := Several(C.Skipped, 'base is', 'bases are') + ' beyond the limit; ';
      SetLength(K.Bases, Length(C.Bases));
      for I := 0 to High(C.Bases) do
        with K.Bases[I] do begin
          Name := C.Bases[I].Name;
          Words := C.Bases[I].Words;
          Plain := C.Bases[I].Plain;
          Super := -1;
          if (Name = '') or not Place(C.Bases[I].At, Name, Line, Column, Size) then Size := 0;
        end;
      FClasses.Add(K);
      if K.Explicit then AskClass(K, qkClass, K.Line, K.Column, K.Size)
      else begin
        // In the order of the text, before the names, and after what each file is asked once.
        AskClass(K, qkClass, K.Line, K.Column, K.Size);
        I := 0;
        while (I < FPassive.Count) and (FPassive[I].Kind in [qkOutline, qkLinks, qkImport, qkClass]) and (FPassive[I].Check <> K.Id) do Inc(I);
        FPassive.Move(FPassive.Count - 1, I);
      end;
      Inc(N);
    end;
    if Only = 0 then F.BaseGaps := Skipped;
  finally
    Text.Free;
    DropLines;
  end;
end;

procedure TSpiderDiscovery.AskClass(Check: TClassCheck; Kind: TQuestionKind; Line, Column, Size: Integer; const Item: String; Base: Integer);
var Q: TQuestion;
begin
  Q := TQuestion.Create;
  Q.Kind := Kind;
  Q.Explicit := Check.Explicit;
  Q.Path := Check.Path;
  Q.Name := Check.Name;
  Q.Line := Line;
  Q.Column := Column;
  Q.Size := Size;
  Q.Owner := -1;
  Q.Item := Item;
  Q.Check := Check.Id;
  Q.Base := Base;
  Q.Epoch := FEpoch;
  if Check.Explicit then FFrontier.Add(Q)
  else if Kind = qkClass then FPassive.Add(Q)
  else FPassive.Insert(0, Q); // what has begun is finished first
end;

function TSpiderDiscovery.ClassStep(Question: TQuestion): Boolean;
const SuperLimit = 64;
var C: TClassCheck; V, P: TJSONData; Place: TReportedPlace; I, N: Integer; Whole: Boolean;

  // One answer, and all of it.
  function One: Boolean;
  begin
    Result := False;
    if (Question.Seen <> 1) or (Question.Skipped <> 0) or (Length(Question.Items) <> 1) then Exit;
    V := ParseItem(Question.Items[0]);
    Result := ReadPlace(V, '', Place);
  end;

  function SymbolOf(Value: TJSONData): String;
  var S: TJSONData;
  begin
    Result := '';
    if Value = nil then Exit;
    S := Value.FindPath('data.symbolID');
    if S is TJSONString then Result := S.AsString;
  end;

  procedure GiveUp(const Why: String);
  begin
    C.Lacks := C.Lacks + Why + '; ';
    SetLength(C.Supers, 0);
    StoreBases(C, C.Explicit);
  end;

begin
  Result := True;
  C := nil;
  for I := 0 to FClasses.Count - 1 do if FClasses[I].Id = Question.Check then C := FClasses[I];
  if (C = nil) or C.Done then Exit; // asked anew in the meantime
  V := nil;
  try
    case Question.Kind of
      qkClass: begin
        // On another name clangd answers with the class around it.
        if not One or not SameFileName(Place.Path, C.Path) or (Place.NameLine <> C.Line) or (Place.NameColumn <> C.Column) or
           (KindOf(Place.Kind) <> nkType) then begin
          GiveUp('the language server does not know this class');
          Exit;
        end;
        P := V.FindPath('data.parents');
        if not (P is TJSONArray) or (SymbolOf(V) = '') then begin
          GiveUp('the language server does not say what its direct bases are');
          Exit;
        end;
        for I := 0 to P.Count - 1 do
          if (P.Items[I] is TJSONObject) and (TJSONObject(P.Items[I]).Find('symbolID') is TJSONString) then
            C.Parents := C.Parents + [TJSONObject(P.Items[I]).Find('symbolID').AsString];
        if P.Count = 0 then begin GiveUp('the language server knows no direct base of it'); Exit end;
        if C.Explicit then WantFresh(C.Path);
        AskClass(C, qkBases, C.Line, C.Column, C.Size, Question.Items[0]);
      end;
      qkBases: begin
        Whole := (Question.Skipped = 0) and (Length(Question.Items) = Question.Seen) and (Question.Seen <= SuperLimit);
        for I := 0 to High(Question.Items) do begin
          if not Whole then Break;
          FreeAndNil(V);
          V := ParseItem(Question.Items[I]);
          Whole := ReadPlace(V, '', Place) and (Place.Name <> '') and (KindOf(Place.Kind) = nkType) and MatchStr(SymbolOf(V), C.Parents);
          for N := 0 to High(C.Supers) do Whole := Whole and (C.Supers[N].Symbol <> SymbolOf(V));
          if not Whole then Break;
          SetLength(C.Supers, I + 1);
          C.Supers[I].Name := PlainName(Place.Name);
          C.Supers[I].Symbol := SymbolOf(V);
          C.Supers[I].Path := Place.Path;
          C.Supers[I].Line := Place.NameLine;
          C.Supers[I].Column := Place.NameColumn;
        end;
        if not Whole then begin GiveUp('the answer about its direct bases does not fit together'); Exit end;
        // Each only names a symbol that it has found.
        if Length(C.Supers) < Length(C.Parents) then C.Lacks := C.Lacks + 'the language server does not find all of its bases; ';
        if C.Supers = nil then begin StoreBases(C, C.Explicit); Exit end;
        for I := 0 to High(C.Bases) do if C.Bases[I].Size > 0 then Inc(C.Left);
        for I := High(C.Bases) downto 0 do
          if C.Bases[I].Size > 0 then AskClass(C, qkBaseName, C.Bases[I].Line, C.Bases[I].Column, C.Bases[I].Size, '', I);
        if C.Left = 0 then StoreBases(C, C.Explicit);
      end;
      qkBaseName, qkBaseType: begin
        N := -1;
        with C.Bases[Question.Base] do begin
          if One then begin
            for I := 0 to High(C.Supers) do
              if SameFileName(C.Supers[I].Path, Place.Path) and (C.Supers[I].Line = Place.NameLine) and (C.Supers[I].Column = Place.NameColumn) and
                 (((Question.Kind = qkBaseName) and (C.Supers[I].Name = Name)) or
                  ((Question.Kind = qkBaseType) and (C.Supers[I].Symbol = SymbolOf(V)))) then N := I;
            if Question.Kind = qkBaseName then begin
              Found := True;
              Path := Place.Path;
              DefLine := Place.NameLine;
              DefColumn := Place.NameColumn;
            end;
          end;
          Super := N;
          if (N < 0) and (Question.Kind = qkBaseName) then begin
            AskClass(C, qkBaseType, Line, Column, Size, '', Question.Base);
            Exit;
          end;
        end;
        Dec(C.Left);
        if C.Left = 0 then StoreBases(C, C.Explicit);
      end;
    end;
    if C.Done then DropEarlier(C);
  finally V.Free end;
end;

// What was known about the same class has been replaced.
procedure TSpiderDiscovery.DropEarlier(Check: TClassCheck);
var I: Integer;
begin
  for I := FClasses.Count - 1 downto 0 do
    if (FClasses[I] <> Check) and FClasses[I].Done and (FClasses[I].Line = Check.Line) and (FClasses[I].Column = Check.Column) and
       (FClasses[I].Path = Check.Path) then FClasses.Delete(I);
end;

function TSpiderDiscovery.OutlinedType(F: TFile; const Name: String; Line, Column: Integer): Boolean;
var S: TOutlineSymbol;
begin
  Result := False;
  for S in F.Outline do
    if (S.NameLine = Line) and (S.NameColumn = Column) and (S.Plain = Name) and (S.Kind = nkType) then Exit(True);
end;

// Why this base is only reported, or ''.
function TSpiderDiscovery.BaseRefusal(Check: TClassCheck; F: TFile; Base: Integer): String;
var At, Steps, Same: Integer; Target: TClassHead; Word, Means: String;

  function Find(Line, Column: Integer; const Name: String; Alias: Boolean; out Head: TClassHead): Boolean;
  var Low_, High_, Middle: Integer;
  begin
    Result := False;
    if not Offset(Line, Column, At) then Exit;
    Low_ := 0;
    High_ := High(F.Heads);
    while Low_ <= High_ do begin
      Middle := (Low_ + High_) div 2;
      Head := F.Heads[Middle];
      if Head.At = At then Exit((Head.Name = Name) and (Head.Alias = Alias));
      if Head.At < At then Low_ := Middle + 1 else High_ := Middle - 1;
    end;
  end;

begin
  if Check.Doubt <> '' then Exit(Check.Doubt);
  with Check.Bases[Base], Check.Supers[Check.Bases[Base].Super] do begin
    if not Check.Bases[Base].Plain then Exit('it is no plain name there');
    if CheckedLanguage(FSession, Check.Path) <> clCpp then Exit('a header can mean something else in each program');
    if not SameFileName(Path, Check.Path) then Exit('it is in another file');
    if (F = nil) or (F.Outlined <> FEpoch) or not InContext(F) then Exit('the file has no current outline');
    if not Find(Line, Column, Name, False, Target) then Exit('the text has no class at its place');
    if Target.Doubt <> '' then Exit(Target.Doubt);
  end;
  with Check.Bases[Base] do
    if (DefLine <> Check.Supers[Super].Line) or (DefColumn <> Check.Supers[Super].Column) or (Name <> Check.Supers[Super].Name) then begin
      if not Found or not SameFileName(Path, Check.Path) or not Find(DefLine, DefColumn, Name, True, Target) then
        Exit('what ' + Name + ' stands for is not clear in this file');
      if Target.Doubt <> '' then Exit(Target.Doubt);
      // clangd says what it stands for now. The text must not make that depend on anything.
      Word := Target.Means;
      Steps := 0;
      while (Word = '') or (Word <> Check.Supers[Super].Name) do begin
        Inc(Steps);
        Same := 0;
        for Target in F.Heads do
          if (Word <> '') and (Target.Name = Word) then begin
            if Target.Doubt <> '' then Exit(Target.Doubt);
            Inc(Same);
            Means := '';
            if Target.Alias then Means := Target.Means;
          end;
        if (Same <> 1) or (Means = '') or (Steps = 8) then Exit('what ' + Name + ' stands for is not clear in this file');
        Word := Means;
      end;
      // Another name can be written like the class itself, and stand for something else.
      for Target in F.Heads do
        if Target.Alias and (Target.Name = Word) and ((Target.Doubt <> '') or (Target.Means <> Word)) then
          Exit('what ' + Name + ' stands for is not clear in this file');
    end;
  // Another one of this name that is there in some programs can hide the one that is meant.
  for Target in F.Heads do
    if Target.Conditional and ((Target.Name = Check.Bases[Base].Name) or (Target.Name = Check.Supers[Check.Bases[Base].Super].Name)) then
      Exit('another ' + Target.Name + ' depends on a condition of the preprocessor');
  with Check.Supers[Check.Bases[Base].Super] do
    if not OutlinedType(F, Check.Name, Check.Line, Check.Column) or not OutlinedType(F, Name, Line, Column) then
      Exit('the outline does not have both classes clearly');
  Result := Doubt(Check.Path);
end;

// Everything that is known about one base clause, in place of what was stored before.
procedure TSpiderDiscovery.StoreBases(Check: TClassCheck; Explicit: Boolean);
var Q: TQuestion; Facts: TArray<TWebFact>; F: TFile; Src, I, K, Count: Integer; Why, Missing: String; Twice: Boolean;
begin
  Check.Done := True;
  Check.Good := 0;
  Check.Shut := False;
  F := FileOf(Check.Path);
  Facts := nil;
  SetLength(Facts, Length(Check.Bases));
  Count := 0;
  Missing := '';
  ReadLines(Check.Path);
  Q := TQuestion.Create;
  try
    Q.Kind := qkBases;
    Q.Explicit := Explicit;
    Q.Path := Check.Path;
    Q.Check := Check.Id;
    Q.Epoch := FEpoch;
    Src := NodeAt(Check.Path, Check.Name, nkType, Check.Line, Check.Column);
    for I := 0 to High(Check.Bases) do
      with Check.Bases[I] do begin
        Twice := False;
        for K := 0 to High(Check.Bases) do Twice := Twice or ((K <> I) and (Super >= 0) and (Check.Bases[K].Super = Super));
        if (Check.Supers = nil) or (Super < 0) or Twice or
           not NewFact(Q, wrInherits, Src, NodeAt(Check.Supers[Super].Path, Check.Supers[Super].Name, nkType,
             Check.Supers[Super].Line, Check.Supers[Super].Column), Check.Path, Line, Column, Line, Column + Size, Facts[Count]) then begin
          if Missing <> '' then Missing := Missing + ', ';
          if Name = '' then Missing := Missing + '(no name)' else Missing := Missing + Name;
          Continue;
        end;
        Check.Shut := Check.Shut or (FileOf(Check.Supers[Super].Path) = nil);
        Facts[Count].Reason := Trim(Words + ' base');
        if Name <> Check.Supers[Super].Name then Facts[Count].Reason := Facts[Count].Reason + ' through ' + Name;
        Why := BaseRefusal(Check, F, I);
        if Why = '' then begin
          Facts[Count].Support := wsProof;
          Facts[Count].Proof := 'hierarchy, base clause and definition agree in the current text';
          Facts[Count].ProofFence := FGraph.Fence;
          Facts[Count].InputState := wfMatched;
          SetLength(Facts[Count].Inputs, 1);
          Facts[Count].Inputs[0].Key := Check.Path;
          Facts[Count].Inputs[0].Fingerprint := Facts[Count].Site.Incarnation;
          Inc(Check.Good);
        end else Facts[Count].Reason := Facts[Count].Reason + ' (' + Why + ')';
        Inc(Count);
      end;
    SetLength(Facts, Count);
    if (Missing <> '') or (Check.Lacks <> '') then begin
      Why := Check.Name + ': ' + Check.Lacks;
      if Missing <> '' then Lacks(Q, Why + 'not confirmed as a direct base: ' + Missing)
      else Lacks(Q, Copy(Why, 1, Length(Why) - 2));
    end;
    Store(Q, wrInherits, ScopeOf(Q), Facts, Length(Check.Bases), Count, False);
  finally Q.Free end;
  FBaseProofs := FBaseProofs or (Check.Good > 0);
end;

function TSpiderDiscovery.ValidBases: Integer;
var C: TClassCheck;
begin
  Result := 0;
  for C in FClasses do
    if C.Done and (C.Line = FSeed.Line) and (C.Column = FSeed.Column) and SameFileName(C.Path, FSeed.Path) then Result := C.Good;
end;

function TSpiderDiscovery.DefinitionStep(Question: TQuestion): Boolean;
var Reason: String; V: TJSONData; P: TReportedPlace; Ok: Boolean;
begin
  Result := False;
  with FProgress do begin
    if Phase = 0 then begin
      SetLength(Facts, Length(Question.Items));
      Src := OwnerAt(Question.Path, Question.Line, Question.Column);
      Dst := -1;
      Phase := 1;
    end;
    if Next < Length(Question.Items) then begin
      V := ParseItem(Question.Items[Next]);
      try Ok := ReadPlace(V, '', P) finally V.Free end;
      Inc(Next);
      if not Ok then Exit;
      // The name is itself the definition.
      if SameFileName(P.Path, Question.Path) and (P.NameLine = Question.Line) and (P.NameColumn = Question.Column) then begin
        Inc(Own);
        Exit;
      end;
      Dst := NodeAt(P.Path, Question.Name, nkExternal, P.NameLine, P.NameColumn);
      if NewFact(Question, wrReferences, Src, Dst, Question.Path, Question.Line, Question.Column,
         Question.Line, Question.Column + Question.Size, Facts[Mapped]) then Inc(Mapped);
      Exit;
    end;
    SetLength(Facts, Mapped);
    if Question.Explicit and (Question.Seen = 1) and (Mapped = 1) then FTarget := Dst;
    Reason := '';
    if Question.Seen - Own > 1 then Reason := 'the server names several places';
    Store(Question, wrReferences, ScopeOf(Question), Facts, Question.Seen - Own, Mapped, Question.Skipped > 0, Reason);
  end;
  Result := True;
end;

function TSpiderDiscovery.ReferencesStep(Question: TQuestion): Boolean;
var Text: String; Whole: TJSONObject; L: TLspLocation; I, Size: Integer;
begin
  Result := False;
  with FProgress do begin
    if Phase = 0 then begin
      // One pass over the text is much cheaper than a tree for each place.
      Size := 0;
      for I := 0 to High(Question.Items) do Inc(Size, Length(Question.Items[I]) + 1);
      Text := '';
      SetLength(Text, Size);
      Size := 1;
      for I := 0 to High(Question.Items) do begin
        Move(Question.Items[I][1], Text[Size], Length(Question.Items[I]));
        Inc(Size, Length(Question.Items[I]));
        Text[Size] := ',';
        Inc(Size);
      end;
      if Text <> '' then SetLength(Text, Length(Text) - 1);
      Text := '{"jsonrpc":"2.0","id":1,"result":[' + Text + ']}';
      Whole := ReadLocationReply(PAnsiChar(Text), Length(Text), 1);
      try
        if (Whole <> nil) and (Whole.Find('result') is TLspLocationList) then
          Places := TLspLocationList(Whole.Find('result')).Items;
      finally Whole.Free end;
      // The server does not say when it stops at a limit of its own.
      Size := 0;
      for I := 0 to High(Places) do Inc(Size, Ord(SameFileName(Places[I].FileName, Question.Path)));
      Text := FSession.LimitNote(Question.Path, Question.Seen, Size);
      if Text <> '' then Lacks(Question, Text);
      Dst := SeedNode;
      SetLength(Facts, AnalysisSites);
      Phase := 1;
      Exit;
    end;
    if (Next < Length(Places)) and (Mapped < AnalysisSites) then begin
      L := Places[Next];
      Inc(Next);
      Text := L.FileName;
      if (Length(Text) > 1) and (Text[2] = ':') then Text[1] := UpCase(Text[1]);
      if NewFact(Question, wrReferences, OwnerAt(Text, L.Line - 1, L.Char - 1), Dst, Text,
         L.Line - 1, L.Char - 1, L.EndLine - 1, L.EndChar - 1, Facts[Mapped]) then Inc(Mapped);
      Exit;
    end;
    SetLength(Facts, Mapped);
    Cut := Next < Length(Places);
    if Cut and (Question.Skipped = 0) then Inc(FGaps);
    Store(Question, wrReferences, ScopeOf(Question), Facts, Question.Seen, Mapped, Cut or (Question.Skipped > 0));
  end;
  Result := True;
end;

// The symbols at the place. Each is asked for its callers and its calls.
function TSpiderDiscovery.PrepareStep(Question: TQuestion): Boolean;
var I, Used, Node: Integer; Kind: TNodeKind; V: TJSONData; P: TReportedPlace; Ok: Boolean;

  procedure Add(Kind: TQuestionKind);
  var Q: TQuestion;
  begin
    Q := TQuestion.Create;
    Q.Kind := Kind;
    Q.Explicit := True;
    Q.Path := Question.Path; // open here, while the symbol can lie in a closed file
    Q.Name := P.Name;
    Q.Line := P.NameLine;
    Q.Column := P.NameColumn;
    Q.Owner := Node;
    Q.Item := Question.Items[I];
    Q.Epoch := FEpoch;
    FFrontier.Add(Q);
  end;

begin
  Used := 0;
  for I := 0 to High(Question.Items) do begin
    if Used = AnalysisItems then Break;
    V := ParseItem(Question.Items[I]);
    try Ok := ReadPlace(V, '', P) and (P.Name <> '') finally V.Free end;
    if not Ok then Continue;
    // Pyright calls another name for an imported function a module. What has callers is
    // none, so what it is stays open.
    Kind := KindOf(P.Kind);
    if Kind = nkGroup then Kind := nkExternal;
    Node := NodeAt(P.Path, P.Name, Kind, P.NameLine, P.NameColumn);
    if Node < 0 then Continue;
    Add(qkIncoming);
    // What calls something is code, whatever the server calls it.
    if FGraph.Nodes[Node].Kind = nkExternal then Node := NewNode(P.Path, P.Name, nkCallable, P.NameLine, P.NameColumn);
    if Node >= 0 then Add(qkOutgoing);
    Inc(Used);
  end;
  if Used < Question.Seen then begin
    if Question.Skipped = 0 then Inc(FGaps);
    Gap(Question, anUnanswered, 'only some of the symbols at this place were followed');
  end else if Question.Seen = 0 then
    Store(Question, wrCalls, ScopeOf(Question), nil, 0, 0, False, 'the server knows no function here');
  Result := True;
end;

// Possible calls. That a call happens, or that it reaches this function, is not known.
function TSpiderDiscovery.CallsStep(Question: TQuestion): Boolean;
var Path, Member, Reason, Symbol: String; V, Ranges: TJSONData; P: TReportedPlace; Fact: TWebFact; Any: Boolean;
  Node, I, L1, C1, L2, C2: Integer; Wrapped: TJSONObject;
begin
  Result := False;
  with FProgress do begin
    if Phase = 0 then begin
      SetLength(Facts, AnalysisSites);
      SetLength(Uses_, AnalysisSites);
      Checks := FChecks.Count;
      Phase := 1;
    end;
    if (Next < Length(Question.Items)) and (FactCount + UseCount < AnalysisSites) then begin
      Member := 'to';
      if Question.Kind = qkIncoming then Member := 'from';
      V := ParseItem(Question.Items[Next]);
      Inc(Next);
      try
        if not (V is TJSONObject) or not ReadPlace(TJSONObject(V).Find(Member), '', P) then Exit;
        if KindOf(P.Kind) = nkGroup then Node := FileNode(P.Path) // code outside of functions
        else Node := NodeAt(P.Path, P.Name, KindOf(P.Kind), P.NameLine, P.NameColumn);
        if Node < 0 then Exit;
        if Question.Kind = qkIncoming then begin
          Src := Node; Dst := Question.Owner; Path := P.Path;
        end else begin
          Src := Question.Owner; Dst := Node; Path := FGraph.Nodes[Question.Owner].Source;
        end;
        // Files and namespaces are no targets of a use.
        if not (FGraph.Nodes[Dst].IsSymbol or (FGraph.Nodes[Dst].Kind = nkExternal)) then Exit;
        Ranges := TJSONObject(V).Find('fromRanges');
        Any := False;
        if (Ranges = nil) or (Ranges.Count = 0) then Inc(Placeless);
        if Ranges is TJSONArray then
          for I := 0 to Ranges.Count - 1 do begin
            if FactCount + UseCount >= AnalysisSites then begin Cut := True; Break end;
            Wrapped := TJSONObject.Create;
            try
              Wrapped.Add('range', Ranges.Items[I].Clone);
              if not ReadRange(Wrapped, 'range', L1, C1, L2, C2) then begin Inc(Lost); Continue end;
            finally Wrapped.Free end;
            // A class that is called, or code outside of functions, is a use and no call
            // between two functions.
            if (FGraph.Nodes[Src].Kind = nkCallable) and (FGraph.Nodes[Dst].Kind = nkCallable) then begin
              if not NewFact(Question, wrCalls, Src, Dst, Path, L1, C1, L2, C2, Fact) then begin Inc(Lost); Continue end;
              Facts[FactCount] := Fact;
              Inc(FactCount);
              if not Any then Inc(Mapped);
              Symbol := '';
              if TJSONObject(V).FindPath('to.data') is TJSONString then Symbol := TJSONObject(V).FindPath('to.data').AsString;
              NoteCheck(Question, Fact, P.Name, P.Path, Symbol, P.NameLine, P.NameColumn, L1, C1, L2, C2);
            end else begin
              if not NewFact(Question, wrReferences, Src, Dst, Path, L1, C1, L2, C2, Fact) then begin Inc(Lost); Continue end;
              Uses_[UseCount] := Fact;
              Inc(UseCount);
              if not Any then Inc(UseMapped);
            end;
            Any := True;
          end;
      finally V.Free end;
      Exit;
    end;
    Cut := Cut or (Next < Length(Question.Items));
    if Lost > 0 then Lacks(Question, Several(Lost, 'place is', 'places are') + ' not in the text');
    if Cut and (Question.Skipped = 0) then Inc(FGaps);
    SetLength(Facts, FactCount);
    SetLength(Uses_, UseCount);
    if UseMapped > 0 then
      Store(Question, wrReferences, 'uses|' + ScopeOf(Question), Uses_, UseMapped, UseMapped, False);
    Reason := '';
    if Placeless > 0 then Reason := 'the server reports ' + Several(Placeless, 'call', 'calls') + ' without a place';
    // From an answer that is not whole nothing is validated.
    // What Pyright always leaves out says nothing against what it has.
    if Cut or (Question.Skipped > 0) or (Lost > 0) or
       ((Question.Limits <> '') and
        ((FSession.ServerName <> 'Pyright') or (Question.Limits <> FSession.AnswerScope(OutgoingMethod)))) then
      while FChecks.Count > Checks do FChecks.Delete(FChecks.Count - 1)
    else AskChecks(Question, Checks);
    if FChecks.Count > Checks then WantFresh(FChecks[Checks].Path);
    Store(Question, wrCalls, ScopeOf(Question), Facts, Question.Seen - UseMapped, Mapped, Cut or (Question.Skipped > 0), Reason);
  end;
  Result := True;
end;

{ Validated uses }

procedure TSpiderDiscovery.NoteCheck(Question: TQuestion; const Fact: TWebFact; const Target, Path, Symbol: String;
  TargetLine, TargetColumn, Line, Column, EndLine, EndColumn: Integer);
var C: TCheck; Language: TCheckedLanguage;
begin
  if not Assigned(FOnUnsaved) or (Question.Kind <> qkOutgoing) then Exit;
  Language := CheckedLanguage(FSession, Path);
  // Pyright gives no numbers.
  if (Language = clNone) or ((Language <> clPython) and (Symbol = '')) then Exit;
  if not SameFileName(Path, Fact.Site.Source) or not InContext(FileOf(Path)) then Exit;
  if FChecks.Count >= AnalysisChecks then begin Inc(FUnchecked); Exit end;
  C := TCheck.Create;
  FChecks.Add(C);
  C.Language := Language;
  C.Caller := PlainName(Question.Name);
  C.CallerLine := Question.Line;
  C.CallerColumn := Question.Column;
  C.Target := PlainName(Target);
  C.TargetLine := TargetLine;
  C.TargetColumn := TargetColumn;
  C.Symbol := Symbol;
  C.Path := FileOf(Path).Path;
  C.Src := Fact.Src;
  C.Dst := Fact.Dst;
  C.Line := Line;
  C.Column := Column;
  C.EndLine := EndLine;
  C.EndColumn := EndColumn;
end;

// Two or three questions for each check of this answer, but none twice.
procedure TSpiderDiscovery.AskChecks(Question: TQuestion; First: Integer);
var I: Integer; Known: TDictionary<String, Boolean>; C: TCheck;

  procedure Add(Kind: TQuestionKind; Line, Column: Integer; Size: Integer = 0);
  var Q: TQuestion; Key: String;
  begin
    Key := Format('%d|%d:%d|%s', [Ord(Kind), Line, Column, LowerCase(C.Path)]);
    if Known.ContainsKey(Key) then Exit;
    Known.Add(Key, True);
    Q := TQuestion.Create;
    Q.Kind := Kind;
    Q.Explicit := True;
    Q.Path := C.Path;
    Q.Name := C.Target;
    Q.Line := Line;
    Q.Column := Column;
    Q.Size := Size;
    Q.Owner := -1;
    Q.Epoch := FEpoch;
    FFrontier.Add(Q);
  end;

begin
  Known := TDictionary<String, Boolean>.Create;
  try
    for I := First to FChecks.Count - 1 do begin
      C := FChecks[I];
      Add(qkSite, C.Line, C.Column);
      Add(qkTarget, C.TargetLine, C.TargetColumn);
      if C.Language = clCpp then Add(qkSyntax, C.Line, C.Column, C.EndColumn - C.Column);
      if C.Language = clPython then Add(qkMarks, C.TargetLine, C.TargetColumn);
    end;
  finally Known.Free end;
end;

// One answer can serve several checks. Anything but one clear answer refuses.
function TSpiderDiscovery.WitnessStep(Question: TQuestion): Boolean;
var C: TCheck; V: TJSONData; P: TReportedPlace; Clear: Boolean; Symbol: String; Marks: TArray<TPoint>;

  // The name itself is an expression that names a function. In a template it can also be
  // one that nobody can look up yet.
  function Named(Check: TCheck): Boolean;
  var L1, C1, L2, C2: Integer; T: TJSONObject;
  begin
    Result := (V is TJSONObject) and ReadRange(V, 'range', L1, C1, L2, C2) and
      (Check.EndLine = L2) and (Check.EndColumn = C2);
    if not Result then Exit;
    T := TJSONObject(V);
    Result := (T.Get('role', '') = 'expression') and MatchStr(T.Get('kind', ''), ['DeclRef', 'Member']) and
      (T.Get('detail', '') = Check.Target) and (Pos('contains-errors', T.Get('arcana', '')) = 0);
  end;

  // Every place of the target in the file. False if one of them binds the name again.
  function ReadMarks: Boolean;
  var I, L2, C2: Integer; Data: TJSONData;
  begin
    Result := (Question.Skipped = 0) and (Question.Seen = Length(Question.Items)) and (Question.Seen > 0);
    SetLength(Marks, Length(Question.Items));
    for I := 0 to High(Marks) do begin
      if not Result then Exit;
      Data := ParseItem(Question.Items[I]);
      try
        Result := (Data is TJSONObject) and ReadRange(Data, 'range', Marks[I].Y, Marks[I].X, L2, C2) and
          (TJSONObject(Data).Get('kind', 1) <> 3);
      finally Data.Free end;
    end;
  end;

  function Verdict(Good: Boolean): TWitness;
  begin
    if Clear and Good then Result := wtAgrees else Result := wtRefuses;
  end;

begin
  Result := True;
  Symbol := '';
  Marks := nil;
  if Question.Kind in [qkSyntax, qkMarks] then begin
    V := nil;
    Clear := (Question.Kind = qkMarks) and ReadMarks;
    try
      if (Question.Kind = qkSyntax) and (Question.Seen = 1) and (Length(Question.Items) = 1) then begin
        V := ParseItem(Question.Items[0]);
        Clear := True;
      end;
      for C in FChecks do begin
        if not SameFileName(C.Path, Question.Path) then Continue;
        if (Question.Kind = qkSyntax) and (C.Language = clCpp) and (C.Line = Question.Line) and (C.Column = Question.Column) then
          C.Third := Verdict(Clear and Named(C))
        else if (Question.Kind = qkMarks) and (C.Language = clPython) and (C.TargetLine = Question.Line) and
          (C.TargetColumn = Question.Column) then begin
          C.Third := Verdict(True);
          C.Marks := Marks;
        end;
      end;
    finally V.Free end;
    Exit;
  end;
  P := Default(TReportedPlace);
  Clear := (Question.Seen = 1) and (Question.Skipped = 0) and (Length(Question.Items) = 1);
  if Clear then begin
    V := ParseItem(Question.Items[0]);
    try
      Clear := ReadPlace(V, '', P);
      if Clear and (V.FindPath('data') is TJSONString) then Symbol := V.FindPath('data').AsString;
    finally V.Free end;
  end;
  for C in FChecks do begin
    if not SameFileName(C.Path, Question.Path) then Continue;
    if (Question.Kind = qkSite) and (C.Line = Question.Line) and (C.Column = Question.Column) then
      C.Definition := Verdict(SameFileName(P.Path, C.Path) and (P.NameLine = C.TargetLine) and (P.NameColumn = C.TargetColumn))
    else if (Question.Kind = qkTarget) and (C.TargetLine = Question.Line) and (C.TargetColumn = Question.Column) then
      // Another function can stand where an old index has this one.
      C.Present := Verdict(SameFileName(P.Path, C.Path) and (P.NameLine = C.TargetLine) and (P.NameColumn = C.TargetColumn) and
        (PlainName(P.Name) = C.Target) and (Symbol = C.Symbol));
  end;
end;

// Why the server may not know what the file includes, or ''. All its answers can agree and
// still be about old headers: it goes on answering from them while it reads the new ones,
// and it is not told of every file. So only what it read when it opened this file counts.
// Included: without it only what a renewal cannot help.
function TSpiderDiscovery.Doubt(const Path: String; Included: Boolean): String;
var Other: String; Session: TLspSession; I: Integer;
begin
  Result := '';
  Session := FServers.Find(Path);
  if not Assigned(FOnUnsaved) or (Session = nil) then Exit('it is not known which files are saved');
  // Which function of the same file a Python name stands for, no other file says. One
  // with "import *" is refused by its text.
  if CheckedLanguage(Session, Path) = clPython then Exit;
  if Included and Session.OthersChanged(Path) then
    Exit('another file has changed since the language server read ' + ExtractFileName(Path) + '. Start the analysis again to have its uses checked');
  for I := 0 to FServers.Count - 1 do
    if (FServers.Items[I] <> Session) and FServers.Items[I].FilesUnsettled then Exit('files are changing on the disk');
  // Any name can be included. Python files are the exception.
  for Other in FFiles() do
    if not SameFileName(Other, Path) and not MatchText(ExtractFileExt(Other), ['.py', '.pyw', '.pyi']) and FOnUnsaved(Other) then
      Exit(ExtractFileName(Other) + ' is not saved, and the language server may read it from the disk');
end;

class function TSpiderDiscovery.CheckedLanguage(Session: TLspSession; const Path: String): TCheckedLanguage;
var Ext: String;
begin
  Result := clNone;
  if Session = nil then Exit;
  Ext := ExtractFileExt(Path);
  if Session.ServerName = 'Pyright' then begin
    if MatchText(Ext, ['.py', '.pyw']) then Result := clPython;
  end else if Session.ServerName = 'clangd' then
    // clang takes ".C" for C++.
    if Ext = '.c' then Result := clC
    else if MatchText(Ext, ['.c', '.cpp', '.cc', '.cxx', '.c++']) then Result := clCpp;
end;

// There is something to validate in this file, but another one has changed since the
// server read it. Then the server gets it again, and the analysis begins anew.
procedure TSpiderDiscovery.WantFresh(const Path: String);
begin
  if (FRenewals >= AnalysisRenewals) or (CheckedLanguage(FSession, Path) = clPython) or
     not FSession.OthersChanged(Path) or (Doubt(Path, False) <> '') then Exit;
  FRenew := Path;
  FRenewUntil := Clock + RenewalMs;
end;

// Nothing else is asked until this is done or given up. Then the check says why not.
procedure TSpiderDiscovery.Renew;
var Session: TLspSession;
begin
  Session := FServers.Find(FRenew);
  if (FState <> asRunning) or (Session = nil) or not Session.OthersChanged(FRenew) then FRenew := ''
  else if not FVisible then FRenewUntil := Clock + RenewalMs
  else if Session.Renew(FRenew) then begin
    Inc(FRenewals);
    WithdrawFile(FRenew);
    FRenew := '';
  end else if Clock >= FRenewUntil then FRenew := '';
end;

// Not every change of a file that could be included is counted as one.
procedure TSpiderDiscovery.LookAgain;
var C: TCheck; Last, Why, P: String; I: Integer; F: TFile; K: TClassCheck; Stored: Boolean;
begin
  if GetTickCount64 < FNextLook then Exit;
  FNextLook := GetTickCount64 + 250;
  // A buffer can become dirty without a language-server notification.
  if FLinkProofs then
    for F in FOpen do
      if F.LinkWitness and (not Assigned(FOnUnsaved) or FOnUnsaved(F.Path)) then begin
        FStamp := -1;
        FContent := -1;
        Refresh;
        Exit;
      end;
  Last := '';
  Why := '';
  if FBaseProofs then begin
    FBaseProofs := False;
    Stored := False;
    for K in FClasses do begin
      if K.Good = 0 then Continue;
      if K.Path <> Last then Why := Doubt(K.Path);
      Last := K.Path;
      if Why = '' then FBaseProofs := True
      else if UseContext(K.Path) then begin
        // Everything was answered. Only the files around it are in doubt now.
        StoreBases(K, False);
        Stored := True;
      end;
    end;
    if Stored then begin DropLines; Changed end;
  end;
  Last := '';
  Why := '';
  for I := High(FKept) downto 0 do
    for P in FKept[I].Paths do begin
      if P <> Last then Why := Doubt(P);
      Last := P;
      if Why = '' then Continue;
      Withdraw(I);
      FRefusal := Why;
      Changed;
      Break;
    end;
  Last := '';
  for C in FChecks do begin
    if not C.Good or (C.Path = Last) then Continue;
    Last := C.Path;
    Why := Doubt(Last);
    if Why = '' then Continue;
    FGraph.RemoveOrigin(FVerdict);
    FScopes.Remove(FVerdict);
    FInquired.Remove(FSubject);
    FVerdict := '';
    FValidated := 0;
    FRefusal := Why;
    Changed;
    Exit;
  end;
end;

// The outline of the current text must have the caller around the place, and the target
// once, with a body. What else has its name in C may only be a declaration, or a field,
// whose names are apart from others. In C++ and Python several functions can have one name,
// and the other witnesses tell them apart.
function TSpiderDiscovery.OneBody(F: TFile; Check: TCheck): Boolean;
var I, K, First, Last, Around, Begins: Integer; Body, Here: Boolean;

  // Of functions with the same name Pyright lists only the last one. The code of another
  // one would then seem to belong to the function around it.
  function Hidden: Boolean;
  var At, Caller, Site, Start: Integer; Listed: Boolean; S: TOutlineSymbol;
  begin
    Result := True;
    if not Offset(Check.CallerLine, Check.CallerColumn, Caller) or not Offset(Check.Line, Check.Column, Site) then Exit;
    for At in FPyProof.Functions(Caller, Site) do begin
      Listed := False;
      for S in F.Outline do
        if (S.Kind = nkCallable) and Offset(S.NameLine, S.NameColumn, Start) and (Start = At) then begin Listed := True; Break end;
      if not Listed then Exit;
    end;
    Result := False;
  end;

begin
  Result := False;
  Around := -1;
  Body := False;
  for I := 0 to High(F.Outline) do
    with F.Outline[I] do begin
      if (Kind = nkCallable) and Within(Check.Line, Check.Column, F.Outline[I]) then Around := I;
      Here := (NameLine = Check.TargetLine) and (NameColumn = Check.TargetColumn);
      if (Plain <> Check.Target) or ((Kind = nkMember) and (Check.Language = clC)) or
         ((Check.Language <> clC) and not Here) then Continue;
      if (Kind <> nkCallable) or not Offset(Line, Column, First) or not Offset(EndLine, EndColumn, Last) then Exit;
      // A brace can also be in the head of one that is only declared here. For another one
      // any brace counts, since that only refuses.
      if Here and (Check.Language <> clPython) then begin
        if not Offset(NameLine, NameColumn, Begins) or not FProof.InBody(Check.Target, Begins, Last) then Exit;
      end;
      K := PosEx('{', FText, First);
      if (Check.Language = clPython) or ((K > 0) and (K < Last)) then begin
        // A second one, or one at another place.
        if Body or not Here then Exit;
        Body := True;
      end;
    end;
  Result := Body and (Around >= 0) and (F.Outline[Around].Plain = Check.Caller) and
    (F.Outline[Around].NameLine = Check.CallerLine) and (F.Outline[Around].NameColumn = Check.CallerColumn) and
    ((Check.Language <> clPython) or not Hidden);
end;

// When everything is answered. True if there is something to compare.
function TSpiderDiscovery.StartVerdict: Boolean;
var C: TCheck; Q: TQuestion;
begin
  Result := False;
  if FAnalysisEpoch <> FEpoch then Exit;
  for C in FChecks do Result := Result or not C.Judged;
  if not Result then Exit;
  Q := TQuestion.Create;
  Q.Kind := qkVerdict;
  Q.Explicit := True;
  Q.Path := FChecks[0].Path;
  Q.Epoch := FEpoch;
  Q.Owner := -1;
  FStoring.Add(Q);
end;

// One check in each step. All facts are stored together at the end.
function TSpiderDiscovery.VerdictStep(Question: TQuestion): Boolean;
var C, Other: TCheck; F: TFile; Good: Boolean; Caller, Target, Site, I: Integer; Why: String; Marks: TArray<Integer>;

  procedure Deny(const Reason: String);
  begin
    Inc(FDenied);
    if FDenial = '' then FDenial := Format('%s in line %d: %s', [C.Target, C.Line + 1, Reason]);
  end;

  function MarkedPlaces(Check: TCheck; out List: TArray<Integer>): Boolean;
  var I: Integer;
  begin
    List := nil;
    SetLength(List, Length(Check.Marks));
    Result := True;
    for I := 0 to High(List) do Result := Result and Offset(Check.Marks[I].Y, Check.Marks[I].X, List[I]);
    TArrayHelper<Integer>.Sort(List);
  end;

begin
  Result := False;
  with FProgress do begin
    if Phase = 0 then begin
      SetLength(Facts, FChecks.Count);
      Phase := 1;
    end;
    if Next < FChecks.Count then begin
      C := FChecks[Next];
      Inc(Next);
      C.Judged := True;
      F := FileOf(C.Path);
      if (C.Definition = wtMissing) or (C.Present = wtMissing) or ((C.Language <> clC) and (C.Third = wtMissing)) then begin
        Deny('the language server did not answer');
        Exit;
      end;
      Good := (C.Definition = wtAgrees) and (C.Present = wtAgrees);
      for Other in FChecks do
        Good := Good and ((Other.Line <> C.Line) or (Other.Column <> C.Column) or (Other.Path <> C.Path) or
          ((Other.TargetLine = C.TargetLine) and (Other.TargetColumn = C.TargetColumn)));
      if not Good then begin Deny('the answers of the language server name different functions'); Exit end;
      if (C.Language = clCpp) and (C.Third = wtRefuses) then begin Deny('no plain name of a function stands there'); Exit end;
      if (C.Language = clPython) and (C.Third = wtRefuses) then begin Deny('the name is bound again in this file'); Exit end;
      if (F = nil) or (F.Outlined <> FEpoch) or not InContext(F) or (FSession.DocumentSnapshotBytes(F.Path) > LongestText) then begin
        Deny('the file is too large or has no outline');
        Exit;
      end;
      Why := Doubt(C.Path);
      if Why <> '' then begin FRefusal := Why; Exit end;
      ReadLines(F.Path);
      if (C.Language = clPython) and (FPyProof = nil) then FPyProof := TPyText.Create(FText);
      if (C.Language <> clPython) and (FProof = nil) then FProof := TCText.Create(FText, C.Language = clCpp);
      if not OneBody(F, C) or not Offset(C.CallerLine, C.CallerColumn, Caller) or
         not Offset(C.TargetLine, C.TargetColumn, Target) or not Offset(C.Line, C.Column, Site) then begin
        Deny('the outline does not have both functions clearly');
        Exit;
      end;
      if C.Language <> clPython then Why := FProof.Refusal(C.Caller, C.Target, Caller, Target, Site)
      else if MarkedPlaces(C, Marks) then Why := FPyProof.Refusal(C.Caller, C.Target, Caller, Target, Site, Marks)
      else Why := 'a place is not in the text';
      if Why <> '' then begin Deny(Why); Exit end;
      if not NewFact(Question, wrReferences, C.Src, C.Dst, C.Path, C.Line, C.Column, C.EndLine, C.EndColumn, Facts[Mapped]) then Exit;
      Facts[Mapped].Support := wsProof;
      Facts[Mapped].Proof := 'calls, definition and target agree in the current text';
      Facts[Mapped].ProofFence := FGraph.Fence;
      Facts[Mapped].InputState := wfMatched;
      SetLength(Facts[Mapped].Inputs, 1);
      Facts[Mapped].Inputs[0].Key := C.Path;
      Facts[Mapped].Inputs[0].Fingerprint := Facts[Mapped].Site.Incarnation;
      C.Good := True;
      Inc(Mapped);
      Exit;
    end;
    // An earlier analysis can have validated what this one refuses.
    for C in FChecks do begin
      C.Judged := True;
      if C.Good then Continue;
      Why := PlaceKey(C.Path, C.Line, C.Column, '');
      for I := High(FKept) downto 0 do
        if MatchStr(Why, FKept[I].Sites) then Withdraw(I);
    end;
    SetLength(Facts, Mapped);
    FValidated := Mapped;
    if Mapped > 0 then begin
      FVerdict := ScopeOf(Question);
      FVerdictSeed := SeedKey;
      Store(Question, wrReferences, FVerdict, Facts, Mapped, Mapped, False);
    end;
  end;
  Result := True;
end;

{ For the user }

function TSpiderDiscovery.Outlined: Integer;
var F: TFile;
begin
  Result := 0;
  for F in FOpen do Inc(Result, Ord(F.Outlined = FEpoch));
end;

function TSpiderDiscovery.Status: String;
var F: TFile; Left, Unasked: Integer; Q: TQuestion; Waits, Seeks: Boolean;

  function Pause: String;
  begin
    case FBroker.Hold of
      ghHidden: Result := ' It goes on when Spiderweb is shown.';
      ghTyping, ghEditor: Result := ' Paused while the editor works.';
      ghUnsynchronized: Result := ' Waiting until the language server has the current text.';
      ghDiagnostics: Result := ' Waiting for the diagnostics.';
      ghSuspended: Result := ' The language server does not answer. The editor is not affected.';
    else Result := '' end;
    if Waits and (Result = '') then Result := ' The language server does not answer. Trying again.';
    if not FVisible then Result := ' It goes on when Spiderweb is shown.';
  end;

begin
  Left := FFrontier.Count;
  Waits := False;
  for Q in FAsked do Inc(Left, Ord(Q.Explicit));
  for Q in FStoring do Inc(Left, Ord(Q.Explicit));
  for Q in FFrontier do Waits := Waits or (Q.Waits > 0);
  case FState of
    asRunning: Exit(Format('Asking about %s: %d answered, %d to go.', [FSeed.Name, FDone, Left]) + Pause);
    asCancelled: Exit(Format('Cancelled: %s, %d answered, %d not asked. Resume goes on from here.', [FSeed.Name, FDone, Left]));
    asComplete: begin
      Result := FSeed.Name + ': every question was answered. These are reports of the language server, ' +
        'which may not know all files. ';
      if FValidated + ValidBases = 0 then Exit(Result + 'Nothing here is validated.');
      if FValidated > 0 then Result := Result + Several(FValidated, 'use is', 'uses are') + ' validated.'
      else Result := Result + Several(ValidBases, 'direct base is', 'direct bases are') + ' validated.';
      if (FValidated > 0) and (ValidBases > 0) then Result := Result + ' ' + Several(ValidBases, 'direct base', 'direct bases') + ' too.';
      if CheckedLanguage(FServers.Find(FSeed.Path), FSeed.Path) = clPython then
        Result := Result + ' What a program replaces at run time is not looked at.';
      Exit;
    end;
    asIncomplete: begin
      if (FAnalysisEpoch <> FEpoch) and not FLost then
        Exit('A text or a language server has changed since ' + FSeed.Name + ' was analyzed. Resume asks again.');
      Result := FSeed.Name + ' is incomplete: ' + Several(FGaps, 'question has', 'questions have') + ' no full answer.';
      if FProblem <> '' then Result := Result + ' ' + FProblem;
      if CanResume then Result := Result + ' Resume asks again.';
      Exit;
    end;
  end;
  if FOpen.Count = 0 then Exit('No language server is running for an open file.');
  Unasked := 0;
  Seeks := False;
  for F in FOpen do begin
    Inc(Unasked, F.Unasked);
    Seeks := Seeks or ((F.Seek or F.SeekBases) and (F.Outlined = FEpoch));
  end;
  Result := Format('Outlines of %d of %s.', [Outlined, Several(FOpen.Count + FSkipped, 'open file', 'open files')]);
  // What was sent is not known yet either.
  Left := FPassive.Count + FStoring.Count + FAsked.Count;
  if Left > 0 then begin
    if (FPassiveCount >= DiscoveryQuestions) and (Left = FPassive.Count) then
      Result := Result + ' ' + Several(FPassive.Count, 'name was', 'names were') + ' not asked, there are too many.'
    else Result := Result + ' ' + Several(Left, 'question', 'questions') + ' to go.' + Pause;
  end else if Seeks then Result := Result + ' Looking for the names that they use.';
  if Unasked > 0 then Result := Result + ' ' + Several(Unasked, 'more place was', 'more places were') + ' left out.';
end;

// What is not known any more is counted as most servers do.
function TSpiderDiscovery.EncodingOf(Lease: QWord): TLspEncoding;
var I: Integer;
begin
  Result := lpeUtf16;
  for I := 0 to FServers.Count - 1 do
    if QWord(FServers.Items[I].Lease) = Lease then Result := FServers.Items[I].Encoding;
end;

function TSpiderDiscovery.Reports(AnalysisOnly: Boolean; Limit: Integer): TArray<TSpiderReport>;
var Left: Integer;
begin
  Result := Reports(AnalysisOnly, Limit, Left);
end;

function TSpiderDiscovery.Reports(AnalysisOnly: Boolean; Limit: Integer; out Left: Integer): TArray<TSpiderReport>;
begin
  Result := ListReports(AnalysisOnly, Default(TReportFilter), Limit, Left);
end;

function TSpiderDiscovery.Reports(const Filter: TReportFilter; Limit: Integer; out Left: Integer): TArray<TSpiderReport>;
begin
  Result := ListReports(False, Filter, Limit, Left);
end;

{ For the views }

function TSpiderDiscovery.FocusOn(const Path, Name, Plain: String; Kind: TNodeKind; Line, Column: Integer): TSpiderFocus;
var F: TFile; S: TOutlineSymbol; Same: Integer;
begin
  Result := Default(TSpiderFocus);
  Result.Path := Path;
  Result.Name := Name;
  Result.Plain := Plain;
  Result.Kind := Kind;
  Result.Line := Line;
  Result.Column := Column;
  Result.Epoch := FEpoch;
  F := FileOf(Path);
  if (F = nil) or (F.Outlined <> FEpoch) then Exit;
  Same := 0;
  for S in F.Outline do Inc(Same, Ord((S.Qualified = Name) and (S.Kind = Kind)));
  Result.Alone := Same = 1;
end;

function TSpiderDiscovery.SubjectFocus(out Focus: TSpiderFocus): Boolean;
var F: TFile; S: TOutlineSymbol; N: TWebNode; L, C: Integer;
begin
  Focus := Default(TSpiderFocus);
  Result := False;
  if (FState = asNone) or FLost or (FAnalysisEpoch <> FEpoch) then Exit;
  F := FileOf(FSeed.Path);
  if (F <> nil) and (F.Outlined = FEpoch) then
    for S in F.Outline do
      if (S.NameLine = FSeed.Line) and (S.NameColumn = FSeed.Column) and (S.Plain = FSeed.Name) then begin
        Focus := FocusOn(F.Path, S.Qualified, S.Plain, S.Kind, S.NameLine, S.NameColumn);
        Exit(True);
      end;
  // The name was used at the place, and the server knows one definition.
  if FTarget < 0 then Exit;
  N := FGraph.Nodes[FTarget];
  SplitPlace(N.Binding, L, C);
  Focus := FocusOn(N.Source, N.Qualified, BareName(N.Qualified, N.Config), N.Kind, L, C);
  Result := True;
end;

// A closed file belongs to no server. Those of the open files of its language know whether
// its places are still right.
function TSpiderDiscovery.ServerNear(const Path: String; out Moved: Boolean): TLspSession;
var F: TFile; S: TLspSession;

  function Python(const Name: String): Boolean;
  begin Result := MatchText(ExtractFileExt(Name), ['.py', '.pyi', '.pyw']) end;

begin
  Moved := False;
  Result := FServers.Find(Path);
  if Result <> nil then Exit;
  for F in FOpen do begin
    if Python(F.Path) <> Python(Path) then Continue;
    S := FServers.Find(F.Path);
    if S = nil then Continue;
    if Result = nil then Result := S;
    Moved := Moved or S.PlacesOld(Path);
  end;
end;

function TSpiderDiscovery.FindFocus(var Focus: TSpiderFocus): TFocusState;
var F: TFile; S, Found: TOutlineSymbol; Same: Integer; Moved: Boolean; Changed_: Int64;
begin
  if (Focus.Path = '') or (Focus.Epoch = FEpoch) then Exit(fsCurrent);
  F := FileOf(Focus.Path);
  if Focus.IsFile then begin Focus.Epoch := FEpoch; Exit(fsCurrent) end;
  if F = nil then begin
    // A closed file has its places as long as nobody changes it, here or on the disk.
    if (ServerNear(Focus.Path, Moved) = nil) or Moved or
       (FRewritten.TryGetValue(FileKey(Focus.Path), Changed_) and (Changed_ > Focus.Epoch)) then Exit(fsLost);
    Focus.Epoch := FEpoch;
    Exit(fsCurrent);
  end;
  if F.Outlined <> FEpoch then begin
    if (FState <> asRunning) and ((F.Declined = FEpoch) or (FPassiveCount >= DiscoveryQuestions)) then Exit(fsUnread);
    Exit(fsWaiting);
  end;
  if not Focus.Alone then Exit(fsLost);
  Same := 0;
  for S in F.Outline do
    if (S.Qualified = Focus.Name) and (S.Kind = Focus.Kind) then begin
      Inc(Same);
      Found := S;
    end;
  if Same <> 1 then Exit(fsLost);
  Focus.Line := Found.NameLine;
  Focus.Column := Found.NameColumn;
  Focus.Epoch := FEpoch;
  Result := fsCurrent;
end;

function TSpiderDiscovery.WasAsked(const Focus: TSpiderFocus): Boolean;
begin
  Result := (Focus.Epoch = FEpoch) and FInquired.ContainsKey(Focus.Key);
end;

// Runs in the window's thread, so it takes numbers and leaves everything else to the view.
function TSpiderDiscovery.Sketch: TSpiderSketch;
type TPlaceInfo = record Open, Moved: Boolean; Encoding: TLspEncoding end;
var I, Count, Old, NodeCount: Integer; W: TWebSketch; Known: TArray<Integer>; Info: TDictionary<String, TPlaceInfo>;
  F: TFile; O: TSketchOutline; Pair: TPair<String, Integer>; Nodes: TArray<TSketchNode>;

  function Number(Node: Integer): Integer;
  var N: TWebNode; P: TPlaceInfo; S: TLspSession;
  begin
    Result := Known[Node] - 1;
    if Result >= 0 then Exit;
    N := FGraph.Nodes[Node];
    if not Info.TryGetValue(N.Source, P) then begin
      P := Default(TPlaceInfo);
      P.Open := FileOf(N.Source) <> nil;
      S := ServerNear(N.Source, P.Moved);
      P.Encoding := lpeUtf16;
      if S <> nil then P.Encoding := S.Encoding;
      Info.Add(N.Source, P);
    end;
    if NodeCount = Length(Nodes) then SetLength(Nodes, NodeCount * 2 + 64);
    Result := NodeCount;
    Inc(NodeCount);
    Known[Node] := NodeCount;
    with Nodes[Result] do begin
      Root := N.Root;
      Config := N.Config;
      Path := N.Source;
      Name := N.Qualified;
      Plain := BareName(N.Qualified, N.Config);
      Kind := N.Kind;
      SplitPlace(N.Binding, Line, Column);
      Encoding := P.Encoding;
      Open := P.Open;
      Moved := P.Moved;
    end;
  end;

begin
  Result := Default(TSpiderSketch);
  Result.Epoch := FEpoch;
  Result.Files := FOpen.Count + FSkipped;
  Known := nil;
  Nodes := nil;
  SetLength(Known, FGraph.NodeCount);
  SetLength(Result.Facts, Min(FGraph.FactCount, SketchFacts));
  Count := 0;
  Old := 0;
  NodeCount := 0;
  Info := TDictionary<String, TPlaceInfo>.Create;
  try
    // The last ones first: they are what the user has asked for.
    for I := FGraph.FactCount - 1 downto 0 do begin
      FGraph.Sketch(I, W);
      if W.Kind = wrContains then Continue;
      if (Count = Length(Result.Facts)) or (W.Outdated and (Old >= SketchOld)) then begin Inc(Result.Left); Continue end;
      Inc(Old, Ord(W.Outdated));
      W.Src := Number(W.Src);
      W.Dst := Number(W.Dst);
      Result.Facts[Count] := W;
      Inc(Count);
    end;
  finally Info.Free end;
  SetLength(Result.Facts, Count);
  SetLength(Nodes, NodeCount);
  Result.Nodes := Nodes;
  for F in FOpen do
    if (F.Outlined = FEpoch) and UseContext(F.Path) then begin
      O.Root := FRoot;
      O.Config := FConfig;
      O.Path := F.Path;
      O.Encoding := FSession.Encoding;
      O.Symbols := F.Outline;
      Result.Outlines := Result.Outlines + [O];
    end;
  for Pair in FInquired do begin
    Result.Asked := Result.Asked + [Pair.Key];
    Result.AskedGaps := Result.AskedGaps + [Pair.Value];
  end;
end;

// Runs while the user looks on, over everything that is stored. So it only copies what
// it shows.
function TSpiderDiscovery.ListReports(AnalysisOnly: Boolean; const Filter: TReportFilter; Limit: Integer; out Left: Integer): TArray<TSpiderReport>;
var I, Count, L, C: Integer; F: TWebFact; N: TWebNode; R: TSpiderReport; Kind: TRelation; Old, Outdated, Wanted: Boolean;
  Origin, Last, Asked: String; Moved: Boolean; Fits: TArray<Byte>;

  // 1: the source key, 2: the target key. Each node is looked at once.
  function Fit(Node: Integer): Integer;
  var N: TWebNode; Key: String; A, B: Integer;

    function Same(const Wanted: String): Boolean;
    begin
      if Wanted = '' then Exit(False);
      if Wanted[Length(Wanted)] = '|' then Result := Wanted = FileKey(N.Source) else Result := Wanted = Key;
    end;

  begin
    if Fits[Node] = 0 then begin
      N := FGraph.Nodes[Node];
      if N.IsFile then Key := FileKey(N.Source)
      else begin
        SplitPlace(N.Binding, A, B);
        Key := PlaceKey(N.Source, A, B, BareName(N.Qualified, N.Config));
      end;
      Fits[Node] := 4 + Ord(Same(Filter.Source)) + 2 * Ord(Same(Filter.Target));
    end;
    Result := Fits[Node] and 3;
  end;

  function Chosen: Boolean;
  var W: TWebSketch;
  begin
    if Filter.Source = '' then Exit(True);
    FGraph.Sketch(I, W);
    if Filter.Either then Result := (Fit(W.Src) or Fit(W.Dst)) and 1 <> 0
    else Result := (Fit(W.Src) and 1 <> 0) and (Fit(W.Dst) and 2 <> 0);
  end;

  function FileOld(const Path: String): Boolean;
  var S: TLspSession;
  begin
    if Path <> Asked then begin
      Asked := Path;
      S := FServers.Find(R.Path);
      if S = nil then S := FServers.Find(R.TargetPath);
      if S = nil then S := FSession;
      Moved := (S <> nil) and S.PlacesOld(Path);
    end;
    Result := Moved;
  end;

begin
  Result := nil;
  Asked := '';
  Moved := False;
  Count := 0;
  Left := 0;
  Last := '';
  Wanted := False;
  Fits := nil;
  if Filter.Source <> '' then SetLength(Fits, FGraph.NodeCount);
  for Old := False to True do
  for I := 0 to FGraph.FactCount - 1 do begin
    Origin := FGraph.Glance(I, Kind, Outdated);
    if (Kind = wrContains) or (Outdated <> Old) or ((Filter.Kinds <> []) and not (Kind in Filter.Kinds)) then Continue;
    if AnalysisOnly then begin
      // Those of one answer share their text.
      if Pointer(Origin) <> Pointer(Last) then Wanted := FScopes.ContainsKey(Origin);
      Last := Origin;
      if not Wanted then Continue;
    end;
    if not Chosen then Continue;
    if Count >= Limit then begin Inc(Left); Continue end;
    F := FGraph.Observation(I);
    R := Default(TSpiderReport);
    R.Relation := F.Kind;
    N := FGraph.Nodes[F.Src];
    R.Source := N.Qualified;
    R.Path := F.Site.Source;
    SplitPlace(F.Site.OriginalRange, L, C);
    R.Line := L + 1;
    R.Column := C + 1;
    N := FGraph.Nodes[F.Dst];
    R.Target := N.Qualified;
    R.TargetPath := N.Source;
    SplitPlace(N.Binding, L, C);
    R.TargetLine := L + 1;
    R.TargetColumn := C + 1;
    R.Provider := F.Provider;
    R.Encoding := EncodingOf(F.Session);
    R.Outdated := Outdated;
    R.Validated := not R.Outdated and (F.Support = wsProof) and (F.Grade = wgValidated);
    if R.Outdated and (F.Kind = wrIncludes) then R.Reason := 'outdated include, reopen the source to refresh clangd'
    else if R.Outdated then R.Reason := 'from before the last change'
    else if FileOld(R.Path) or FileOld(R.TargetPath) then begin
      R.Outdated := True;
      R.Validated := False;
      R.Reason := 'its closed file has changed, open it for the new place';
    end
    else if F.Kind in PassiveKinds then R.Reason := F.Reason
    else if R.Validated then R.Reason := 'direct use'
    else if F.SiteState <> wfMatched then R.Reason := 'in a file that was not read'
    else if F.Kind = wrCalls then R.Reason := 'possible call'
    else R.Reason := 'reported use';
    if Count = Length(Result) then SetLength(Result, Count * 2 + 32);
    Result[Count] := R;
    Inc(Count);
  end;
  SetLength(Result, Count);
end;

function TSpiderDiscovery.Gaps(Limit: Integer): TArray<String>;
var I, Left, Waiting: Integer; C: TCoverage; S, What: String; K: TQuestionKind; K_: TClassCheck;
begin
  Result := nil;
  Left := 0;
  if FSkipped > 0 then
    Result := ['outline: ' + Several(FSkipped, 'open file is', 'open files are') + ' beyond the limit of ' + IntToStr(DiscoveryFileLimit)];
  if (FState <> asNone) and (FUnchecked > 0) then
    Result := Result + ['check of a use: ' + Several(FUnchecked, 'use was', 'uses were') + ' not checked, there are too many'];
  if (FState <> asNone) and (FRefusal <> '') then Result := Result + ['check of a use: ' + FRefusal];
  if (FState <> asNone) and (FDenied > 0) then
    Result := Result + ['check of a use: ' + Several(FDenied, 'use stays a report', 'uses stay reports') + ', such as ' + FDenial];
  for I := 0 to FOpen.Count - 1 do
    if (FOpen[I].Outlined = FEpoch) and (FOpen[I].ImportGaps > 0) then
      if Length(Result) >= Limit then Inc(Left)
      else Result := Result + ['imports: ' + ExtractFileName(FOpen[I].Path) + ' has unsupported, dynamic or capped import sites'];
  for I := 0 to FOpen.Count - 1 do
    if (FOpen[I].Outlined = FEpoch) and (FOpen[I].BaseGaps > 0) then
      if Length(Result) >= Limit then Inc(Left)
      else Result := Result + ['base classes: ' + ExtractFileName(FOpen[I].Path) + ' has ' +
        Several(FOpen[I].BaseGaps, 'base clause', 'base clauses') + ' without a name or beyond the limit'];
  for I := 0 to FOpen.Count - 1 do
    if (FOpen[I].Outlined = FEpoch) and FOpen[I].BaseLarge then
      if Length(Result) >= Limit then Inc(Left)
      else Result := Result + ['base classes: ' + ExtractFileName(FOpen[I].Path) + ' is too large to be read for them'];
  // The questions without the user are used up.
  Waiting := 0;
  if FPassiveCount >= DiscoveryQuestions then
    for K_ in FClasses do Inc(Waiting, Ord(not K_.Done));
  if Waiting > 0 then
    if Length(Result) >= Limit then Inc(Left)
    else Result := Result + ['base classes: ' + Several(Waiting, 'class was', 'classes were') + ' not fully asked about, there are too many questions'];
  for I := 0 to FGraph.CoverageCount - 1 do begin
    C := FGraph.Coverage[I];
    if not C.Gap or ((FState <> asNone) and not (C.Kind in PassiveKinds) and not FScopes.ContainsKey(C.Scope)) then Continue;
    // Uses are stored with the calls of the same answer, which has the same limits.
    if StartsStr('uses|', C.Scope) and (C.AdmissionLoss = alNone) then Continue;
    if Length(Result) >= Limit then begin Inc(Left); Continue end;
    S := C.Reason;
    if C.Stale then S := 'not asked again since the last change'
    else if C.AdmissionLoss = alInvalidBatch then S := 'the answer does not fit together, so nothing of it is shown'
    else if C.Capped or (C.AdmissionLoss <> alNone) then S := 'cut off, there is more'
    else if (S = '') and (C.Unmaterialized > 0) then S := Several(C.Unmaterialized, 'item was', 'items were') + ' not understood';
    What := Copy(C.Scope, 1, Pos('|', C.Scope + '|') - 1);
    for K := Low(K) to High(K) do if What = MethodOf[K] then What := TitleOf[K];
    Result := Result + [What + ': ' + S];
  end;
  if Left > 0 then Result := Result + [Several(Left, 'more gap is', 'more gaps are') + ' not shown'];
  // Seen in the fixture semantics/c, in both directions.
  if (FState <> asNone) and FAcross then
    Result := Result + ['other files: clangd takes functions with the same name in two programs for one, so it can name the wrong one there'];
end;

end.
