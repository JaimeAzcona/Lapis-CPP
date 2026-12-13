{
    This file is part of Dev-C++
    Copyright (c) 2004 Bloodshed Software

    Dev-C++ is free software; you can redistribute it and/or modify
    it under the terms of the GNU General Public License as published by
    the Free Software Foundation; either version 2 of the License, or
    (at your option) any later version.

    Dev-C++ is distributed in the hope that it will be useful,
    but WITHOUT ANY WARRANTY; without even the implied warranty of
    MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
    GNU General Public License for more details.

    You should have received a copy of the GNU General Public License
    along with Dev-C++; if not, write to the Free Software
    Foundation, Inc., 59 Temple Place, Suite 330, Boston, MA  02111-1307  USA
}

unit DebugReader;

{$IFDEF FPC}{$mode delphi}{$H+}{$ENDIF}

// Lapis++: GDB/MI. This unit was the parser for GDB's annotation output (--annotate=2). It now reads
// GDB's machine interface (--interpreter=mi2): a reader thread splits GDB's output into lines,
// parses each into a TMIRecord and hands it to the main thread, where TDebugger acts on it. Nothing
// here touches the user interface.

interface

uses
  SysUtils, Classes, Windows{$IFNDEF FPC}, ComCtrls, editor{$ENDIF};

type
  {$IFNDEF FPC} // Delphi view records are not part of the wire protocol.
  PWatchVar = ^TWatchVar;
  TWatchVar = record
    Name: String;
    gdbindex: integer; // -1 until GDB has evaluated it in this session
    Node: TTreeNode;
  end;

  PBreakPoint = ^TBreakPoint;
  TBreakPoint = record
    line: integer;
    editor: TEditor;
  end;

  PTrace = ^TTrace;
  TTrace = record
    funcname: String;
    filename: String;
    line: String;
  end;

  PRegister = ^TRegister;
  TRegister = record
    name: String;
    valuehex: String;
    valuedec: String;
  end;

  {$ENDIF}

  TMIKind = (mkString, mkTuple, mkList);

  // A GDB/MI value: a string, a tuple {name=value,...} or a list [value,...] / [name=value,...]
  TMIValue = class
  public
    Kind: TMIKind;
    Str: String;
    Names: TArray<String>;
    Items: TArray<TMIValue>;
    destructor Destroy; override;
    function Get(const Name: String): TMIValue; // nil if absent
    function S(const Name: String): String; // '' if absent or not a string
    procedure Add(const Name: String; Value: TMIValue);
  end;

  TMIRecordKind = (
    mrResult, // ^done ^running ^error ^exit ^connected
    mrExec, // *stopped *running
    mrStatus, // +...
    mrNotify, // =thread-group-started ...
    mrConsole, // ~"text": output of CLI commands
    mrTarget, // @"text": output of the program (when GDB relays it)
    mrLog, // &"text": GDB's own messages, warnings and errors
    mrRaw, // a line that is not MI (stderr of GDB or of a script)
    mrGdbExited); // the pipe closed: GDB is gone

  TMIRecord = class
  public
    Kind: TMIRecordKind;
    Token: integer; // -1 if none
    Cls: String; // done, error, stopped, running, ...
    Results: TMIValue; // a tuple, never nil
    Text: String; // stream text, or the raw line
    constructor Create;
    destructor Destroy; override;
  end;

  TMIRecordEvent = procedure(Rec: TMIRecord; Session: integer) of object;

  TDebugReader = class(TThread)
  private
    fPipeRead: THandle;
    fOnRecord: TMIRecordEvent;
    fSession: integer;
  protected
    procedure Execute; override;
  public
    // Takes ownership of Pipe (closes it when GDB's output ends)
    constructor Create(Pipe: THandle; OnRecord: TMIRecordEvent; Session: integer);
  end;

var
  // Records are delivered only while their session is this one: the debugger sets it on Start and
  // clears it (-1) on Stop and when freed, so late records never reach a stopped or freed debugger.
  CurrentDebugSession: integer = -1;

// Parses one line of GDB/MI output; nil for the "(gdb)" prompt and empty lines
function ParseMILine(const Line: TBytes): TMIRecord;

// Quotes S as an MI/C string: "..." with \ and " escaped
function MIQuote(const S: String): String;

implementation

{ TMIValue }

destructor TMIValue.Destroy;
var
  V: TMIValue;
begin
  for V in Items do
    V.Free;
  inherited;
end;

function TMIValue.Get(const Name: String): TMIValue;
var
  I: integer;
begin
  for I := 0 to High(Names) do
    if Names[I] = Name then
      Exit(Items[I]);
  Result := nil;
end;

function TMIValue.S(const Name: String): String;
var
  V: TMIValue;
begin
  V := Get(Name);
  if Assigned(V) and (V.Kind = mkString) then
    Result := V.Str
  else
    Result := '';
end;

procedure TMIValue.Add(const Name: String; Value: TMIValue);
begin
  Names := Names + [Name];
  Items := Items + [Value];
end;

{ TMIRecord }

constructor TMIRecord.Create;
begin
  Token := -1;
  Results := TMIValue.Create;
  Results.Kind := mkTuple;
end;

destructor TMIRecord.Destroy;
begin
  Results.Free;
  inherited;
end;

{ Parsing. The line is kept as one Char per byte; C strings are decoded from their bytes with the
  ANSI code page, which is what GDB on Windows writes. }

type
  TMIParser = record
    S: String;
    P: integer;
    function AtEnd: boolean;
    function Cur: Char;
    function ParseCString: String;
    function ParseValue: TMIValue;
    procedure ParseResults(Into: TMIValue; Closing: Char);
  end;

function BytesAsChars(const B: TBytes): String;
var
  I: integer;
begin
  SetLength(Result, Length(B));
  for I := 0 to High(B) do
    Result[I + 1] := Char(B[I]);
end;

function CharsAsAnsi(const S: String): String;
var
  B: TBytes;
  I: integer;
begin
  SetLength(B, Length(S));
  for I := 1 to Length(S) do
    B[I - 1] := Byte(Ord(S[I]) and $FF);
  {$IFDEF FPC}
  Result := UTF8Encode(TEncoding.Default.GetString(B));
  {$ELSE}
  Result := TEncoding.Default.GetString(B);
  {$ENDIF}
end;

function TMIParser.AtEnd: boolean;
begin
  Result := P > Length(S);
end;

function TMIParser.Cur: Char;
begin
  if P <= Length(S) then
    Result := S[P]
  else
    Result := #0;
end;

function TMIParser.ParseCString: String;
var
  Raw: String;
  C: Char;
  Oct, N: integer;
begin
  Raw := '';
  if Cur = '"' then
    Inc(P);
  while not AtEnd and (Cur <> '"') do begin
    C := Cur;
    Inc(P);
    if (C = '\') and not AtEnd then begin
      C := Cur;
      Inc(P);
      case C of
        'n': Raw := Raw + #10;
        't': Raw := Raw + #9;
        'r': Raw := Raw + #13;
        'a': Raw := Raw + #7;
        'b': Raw := Raw + #8;
        'f': Raw := Raw + #12;
        'v': Raw := Raw + #11;
        'e': Raw := Raw + #27;
        '0'..'7': begin
            Oct := Ord(C) - Ord('0');
            N := 1;
            while (N < 3) and CharInSet(Cur, ['0'..'7']) do begin
              Oct := Oct * 8 + Ord(Cur) - Ord('0');
              Inc(P);
              Inc(N);
            end;
            Raw := Raw + Char(Oct and $FF);
          end;
      else
        Raw := Raw + C; // \\ \" \' and anything unknown
      end;
    end else
      Raw := Raw + C;
  end;
  if Cur = '"' then
    Inc(P);
  Result := CharsAsAnsi(Raw);
end;

procedure TMIParser.ParseResults(Into: TMIValue; Closing: Char);
var
  Start: integer;
  Name: String;
begin
  while not AtEnd and (Cur <> Closing) do begin
    Start := P;
    while CharInSet(Cur, ['A'..'Z', 'a'..'z', '0'..'9', '_', '-', '.']) do
      Inc(P);
    if Cur = '=' then begin
      Name := Copy(S, Start, P - Start);
      Inc(P);
    end else begin
      // a bare value (list elements)
      P := Start;
      Name := '';
    end;
    Into.Add(Name, ParseValue);
    if Cur = ',' then
      Inc(P)
    else
      Break;
  end;
end;

function TMIParser.ParseValue: TMIValue;
begin
  Result := TMIValue.Create;
  case Cur of
    '"': begin
        Result.Kind := mkString;
        Result.Str := ParseCString;
      end;
    '{': begin
        Result.Kind := mkTuple;
        Inc(P);
        ParseResults(Result, '}');
        if Cur = '}' then
          Inc(P);
      end;
    '[': begin
        Result.Kind := mkList;
        Inc(P);
        ParseResults(Result, ']');
        if Cur = ']' then
          Inc(P);
      end;
  else
    // not MI: take the rest up to a separator as a string
    Result.Kind := mkString;
    while not AtEnd and not CharInSet(Cur, [',', '}', ']']) do begin
      Result.Str := Result.Str + Cur;
      Inc(P);
    end;
  end;
end;

function ParseMILine(const Line: TBytes): TMIRecord;
var
  Pr: TMIParser;
  Start: integer;
  C: Char;
begin
  Pr.S := BytesAsChars(Line);
  // GDB writes CRLF on Windows
  while (Pr.S <> '') and CharInSet(Pr.S[Length(Pr.S)], [#13, #10]) do
    Delete(Pr.S, Length(Pr.S), 1);
  if (Pr.S = '') or (Trim(Pr.S) = '(gdb)') then
    Exit(nil);
  Pr.P := 1;
  Result := TMIRecord.Create;
  Start := Pr.P;
  while CharInSet(Pr.Cur, ['0'..'9']) do
    Inc(Pr.P);
  if Pr.P > Start then
    Result.Token := StrToIntDef(Copy(Pr.S, Start, Pr.P - Start), -1);
  C := Pr.Cur;
  case C of
    '^', '*', '+', '=': begin
        case C of
          '^': Result.Kind := mrResult;
          '*': Result.Kind := mrExec;
          '+': Result.Kind := mrStatus;
        else
          Result.Kind := mrNotify;
        end;
        Inc(Pr.P);
        Start := Pr.P;
        while not Pr.AtEnd and (Pr.Cur <> ',') do
          Inc(Pr.P);
        Result.Cls := Copy(Pr.S, Start, Pr.P - Start);
        if Pr.Cur = ',' then begin
          Inc(Pr.P);
          Pr.ParseResults(Result.Results, #0);
        end;
      end;
    '~', '@', '&': begin
        if C = '~' then
          Result.Kind := mrConsole
        else if C = '@' then
          Result.Kind := mrTarget
        else
          Result.Kind := mrLog;
        Inc(Pr.P);
        Result.Text := Pr.ParseCString;
      end;
  else
    Result.Kind := mrRaw;
    Result.Token := -1;
    Result.Text := CharsAsAnsi(Pr.S);
  end;
end;

function MIQuote(const S: String): String;
begin
  Result := '"' + StringReplace(StringReplace(S, '\', '\\', [rfReplaceAll]), '"', '\"', [rfReplaceAll]) + '"';
end;

{ TDebugReader }

{$IFDEF FPC}
type
  TRecordDispatch = class
    Handler: TMIRecordEvent;
    Value: TMIRecord;
    Session: Integer;
    procedure Deliver;
  end;

procedure TRecordDispatch.Deliver;
begin
  try
    if Session = CurrentDebugSession then
      Handler(Value, Session);
  finally
    Value.Free;
    Free;
  end;
end;

function MakeDispatch(OnRecord: TMIRecordEvent; Rec: TMIRecord; Session: integer): TThreadMethod;
var
  Call: TRecordDispatch;
begin
  Call := TRecordDispatch.Create;
  Call.Handler := OnRecord;
  Call.Value := Rec;
  Call.Session := Session;
  Result := Call.Deliver;
end;
{$ELSE}
function MakeDispatch(OnRecord: TMIRecordEvent; Rec: TMIRecord; Session: integer): TThreadProcedure;
begin
  // a separate function, so each queued call gets its own record (not the loop's last one)
  Result :=
    procedure
    begin
      try
        if Session = CurrentDebugSession then
          OnRecord(Rec, Session);
      finally
        Rec.Free;
      end;
    end;
end;

{$ENDIF}

constructor TDebugReader.Create(Pipe: THandle; OnRecord: TMIRecordEvent; Session: integer);
begin
  // Delphi raises "Cannot call Start on a running or suspended thread" if Start is called here;
  // its TThread starts the thread in AfterConstruction, after these fields are set.
  {$IFDEF FPC}
  inherited Create(True);
  {$ENDIF}
  fPipeRead := Pipe;
  fOnRecord := OnRecord;
  fSession := Session;
  FreeOnTerminate := True;
  {$IFDEF FPC}
  Start;
  {$ELSE}
  inherited Create(False);
  {$ENDIF}
end;

procedure TDebugReader.Execute;
var
  Buf: array[0..4095] of Byte;
  Pending: TBytes;
  Line: TBytes;
  Got: DWORD;
  I, LineStart: integer;
  Rec: TMIRecord;
begin
  Pending := nil;
  try
    while not Terminated do begin
      if not ReadFile(fPipeRead, Buf, SizeOf(Buf), Got, nil) or (Got = 0) then
        Break;
      LineStart := Length(Pending);
      SetLength(Pending, Length(Pending) + Integer(Got));
      Move(Buf[0], Pending[LineStart], Got);
      // hand over every complete line
      LineStart := 0;
      for I := 0 to High(Pending) do
        if Pending[I] = 10 then begin
          Line := Copy(Pending, LineStart, I - LineStart + 1);
          LineStart := I + 1;
          Rec := ParseMILine(Line);
          // queued without an owner: TThread.Destroy would drop calls queued in the thread's name
          if Assigned(Rec) and not Terminated then
            TThread.Queue(nil, MakeDispatch(fOnRecord, Rec, fSession))
          else
            Rec.Free;
        end;
      Pending := Copy(Pending, LineStart, MaxInt);
    end;
  finally
    CloseHandle(fPipeRead);
  end;
  if not Terminated then begin
    Rec := TMIRecord.Create;
    Rec.Kind := mrGdbExited;
    // FPC removes even ownerless queued calls by thread ID on destruction.
    // Keep the reader alive until all records preceding EOF have run.
    {$IFDEF FPC}
    Synchronize(MakeDispatch(fOnRecord, Rec, fSession));
    {$ELSE}
    TThread.Queue(nil, MakeDispatch(fOnRecord, Rec, fSession));
    {$ENDIF}
  end;
end;

end.
