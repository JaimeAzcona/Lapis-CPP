// SPDX-License-Identifier: GPL-2.0-or-later
unit PythonDebugInspection;
{$mode delphi}{$H+}
interface
uses SysUtils, fpjson, DapProtocol;
const
  PythonVariablePage = 100;
  PythonValueLimit = 16384;
type
  TPythonCapabilities = record
    Pause, Next, StepIn, StepOut, Evaluate, Raised, Uncaught, VariablePaging: Boolean;
    procedure ReadFrom(Body: TJSONObject);
    function Allows(Id: Integer; State: TDapState; Pending, HasFrame: Boolean): Boolean;
  end;
  TPythonInspection = class
  private
    FGeneration, FFrame, FThread: Integer;
  public
    procedure Invalidate;
    function Valid(Generation: Integer): Boolean;
    procedure SelectFrame(Frame, Thread: Integer);
    property Generation: Integer read FGeneration;
    property Frame: Integer read FFrame;
    property Thread: Integer read FThread;
  end;
function PythonDisplayValue(const Value: String): String;
function ExpectedDisconnectDiagnostic(const Text: String): Boolean;
function FilterDisconnectDiagnostics(const Text: String): String;
implementation
uses StrUtils, Classes;

procedure TPythonCapabilities.ReadFrom(Body: TJSONObject);
var A: TJSONArray; I: Integer; F: String;
begin
  // These requests are part of the baseline DAP protocol.
  Pause := Body.Get('supportsPauseRequest',True);
  Next := Body.Get('supportsNextRequest',True);
  StepIn := Body.Get('supportsStepInRequest',True);
  StepOut := Body.Get('supportsStepOutRequest',True);
  Evaluate := Body.Get('supportsEvaluateRequest',True);
  VariablePaging := Body.Get('supportsVariablePaging',False);
  Raised := False; Uncaught := False;
  if Body.Find('exceptionBreakpointFilters') is TJSONArray then begin
    A := Body.Arrays['exceptionBreakpointFilters'];
    for I := 0 to A.Count-1 do begin
      F := DapObject(A[I]).Get('filter','');
      if F='raised' then Raised := True;
      if F='uncaught' then Uncaught := True;
    end;
  end;
end;

function TPythonCapabilities.Allows(Id: Integer; State: TDapState; Pending, HasFrame: Boolean): Boolean;
begin
  Result := False;
  if Pending then Exit;
  case Id of
    3: Result := (State=dsStopped) and HasFrame;
    4: Result := (State=dsStopped) and HasFrame and Next;
    5: Result := (State=dsStopped) and HasFrame and StepIn;
    6: Result := (State=dsStopped) and HasFrame and StepOut;
    8,9: Result := (State=dsStopped) and HasFrame and Evaluate;
    10: Result := State=dsStopped;
    15: Result := (State=dsRunning) and Pause;
    16: Result := (State in [dsRunning,dsStopped]) and Raised;
  end;
end;

procedure TPythonInspection.Invalidate;
begin
  Inc(FGeneration); FFrame := 0; FThread := 0;
end;
function TPythonInspection.Valid(Generation: Integer): Boolean;
begin Result := Generation=FGeneration end;
procedure TPythonInspection.SelectFrame(Frame, Thread: Integer);
begin
  Invalidate; FFrame := Frame; FThread := Thread;
end;
function PythonDisplayValue(const Value: String): String;
var Limit: Integer;
begin
  // Include the truncation marker in the byte limit.
  if Length(Value)<=PythonValueLimit then Exit(Value);
  Limit := PythonValueLimit-3;
  while (Limit>0) and ((Ord(Value[Limit+1]) and $C0)=$80) do Dec(Limit);
  Result := Copy(Value,1,Limit)+'...';
end;
function ExpectedDisconnectDiagnostic(const Text: String): Boolean;
var S: String;
begin
  S := Trim(Text);
  Result := StartsText('E+',S) and ContainsText(S,'handling #') and
    ContainsText(S,'request "disconnect"') and ContainsText(S,'Client.disconnect_request') and
    ContainsText(S,'debugpy.common.messaging.NoMoreMessages: No more messages');
end;

function FilterDisconnectDiagnostics(const Text: String): String;
var Lines: TStringList; I: Integer; Block, Line: String;
  procedure Flush;
  begin
    if (Block<>'') and not ExpectedDisconnectDiagnostic(Block) then Result := Result+Block;
    Block := '';
  end;
begin
  Result := '';
  Lines := TStringList.Create;
  try
    Lines.Text := Text;
    for I := 0 to Lines.Count-1 do begin
      Line := Lines[I];
      if (Length(Line)>2) and (Line[1] in ['E','W','I','D']) and
        (Line[2] in ['+','-']) and (Pos(':',Line)>2) then Flush;
      Block := Block+Line+LineEnding;
    end;
    Flush;
  finally Lines.Free end;
end;
end.
