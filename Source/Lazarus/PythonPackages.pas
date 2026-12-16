// SPDX-License-Identifier: GPL-2.0-or-later
// Pip arguments and structured package metadata. No process or UI dependencies.
unit PythonPackages;
{$mode delphi}{$H+}
interface
uses Classes, SysUtils, fpjson, jsonparser;

type
  TPythonPackage = record
    Name, Version, LatestVersion, Location: String;
    Editable: Boolean;
  end;
  TPythonPackageDetails = record
    Name, Version, Summary, Location, Requirements, HomePage: String;
    Editable: Boolean;
  end;
  TPythonPackages = array of TPythonPackage;
  TPackageOperationState = (posIdle, posRunning, posSucceeded, posFailed, posCancelled);

function QuotePackageArgument(const Value: String): String;
function NormalizePackageName(const Value: String): String;
function ValidPackageSpec(const Value: String): Boolean;
function AbsolutePackagePath(const Value: String): Boolean;
function ExtractPackageJSON(const Output: String; ExpectArray: Boolean): String;
function PackageIndexUnavailable(const Output: String): Boolean;
function ParsePackageList(const JSON: String): TPythonPackages;
function ParsePackageDetails(const JSON: String): TPythonPackageDetails;
function PackageDetailsScript(const Name: String): String;
function PackagePipArguments(const Operation: String; const Values: array of String): TArray<String>;
function PackageResultState(ExitCode: LongWord; Cancelled, TimedOut: Boolean): TPackageOperationState;
function PackageOperationTimeoutMS(const Operation: String): QWord;
function PackageEnvironmentType(const PythonExe: String): String;
function AppendBoundedOutput(const Existing, Incoming: String; Limit: Integer = 262144): String;
function RedactPackageOutput(const Value: String): String;

implementation
uses StrUtils;

function QuotePackageArgument(const Value: String): String;
var I, Slashes: Integer;
begin
  Result := '"';
  Slashes := 0;
  for I := 1 to Length(Value) do
    if Value[I] = '\' then Inc(Slashes)
    else begin
      if Value[I] = '"' then Result := Result + StringOfChar('\', Slashes * 2 + 1) + '"'
      else Result := Result + StringOfChar('\', Slashes) + Value[I];
      Slashes := 0;
    end;
  Result := Result + StringOfChar('\', Slashes * 2) + '"';
end;

function PackageResultState(ExitCode: LongWord; Cancelled, TimedOut: Boolean): TPackageOperationState;
begin
  if TimedOut then Result := posFailed
  else if Cancelled then Result := posCancelled
  else if ExitCode = 0 then Result := posSucceeded
  else Result := posFailed;
end;

function PackageOperationTimeoutMS(const Operation: String): QWord;
begin
  // Mutations can be slow on constrained or offline networks. Cancellation is
  // user-controlled; only read-only operations have the bounded ten-minute cap.
  if SameText(Operation, 'install') or SameText(Operation, 'upgrade') or
     SameText(Operation, 'uninstall') then Result := 0
  else Result := 600000;
end;

function NormalizePackageName(const Value: String): String;
var C: Char; Dash: Boolean;
begin
  Result := '';
  Dash := False;
  for C in Trim(Value) do begin
    if C in ['-', '_', '.'] then begin
      if not Dash then Result := Result + '-';
      Dash := True;
    end else begin
      Result := Result + LowerCase(C);
      Dash := False;
    end;
  end;
end;

function ValidPackageSpec(const Value: String): Boolean;
var S, NamePart, BaseName, Extras, VersionPart, Op: String; I, OpenAt, CloseAt: Integer; C: Char;
begin
  S := Trim(Value);
  Result := False;
  if S = '' then Exit;
  if (Length(S) > 200) or (S[1] = '-') or (Pos('/', S) > 0) or (Pos('\', S) > 0) or (Pos(':', S) > 0) or
    (Pos('@', S) > 0) or (Pos(';', S) > 0) or (Pos(#0, S) > 0) or
    (Pos(#13, S) > 0) or (Pos(#10, S) > 0) or (Pos(' ', S) > 0) then Exit;
  I := 1;
  while (I <= Length(S)) and not (S[I] in ['=', '<', '>', '!', '~']) do Inc(I);
  if I <= Length(S) then begin
    NamePart := Copy(S,1,I - 1);
    if Copy(S,I,3) = '===' then Op := '==='
    else if (Copy(S,I,2) = '==') or (Copy(S,I,2) = '!=') or
      (Copy(S,I,2) = '~=') or (Copy(S,I,2) = '>=') or (Copy(S,I,2) = '<=') then Op := Copy(S,I,2)
    else if S[I] in ['<','>'] then Op := S[I]
    else Exit;
    VersionPart := Copy(S,I + Length(Op),MaxInt);
    if VersionPart = '' then Exit;
    for C in VersionPart do if not (C in ['0'..'9','a'..'z','A'..'Z','.','+','-','_','*']) then Exit;
  end else NamePart := S;
  if NamePart = '' then Exit;
  BaseName := NamePart;
  OpenAt := Pos('[', NamePart);
  CloseAt := Pos(']', NamePart);
  if (OpenAt > 0) or (CloseAt > 0) then begin
    if (OpenAt < 2) or (CloseAt <> Length(NamePart)) or (CloseAt <= OpenAt + 1) or
       (Pos('[', Copy(NamePart, OpenAt + 1, MaxInt)) > 0) or
       (Pos(']', Copy(NamePart, CloseAt + 1, MaxInt)) > 0) then Exit;
    BaseName := Copy(NamePart, 1, OpenAt - 1);
    Extras := Copy(NamePart, OpenAt + 1, CloseAt - OpenAt - 1);
    if (Extras[1] = ',') or (Extras[Length(Extras)] = ',') or (Pos(',,', Extras) > 0) then Exit;
    for C in Extras do if not (C in ['a'..'z','A'..'Z','0'..'9','-','_','.',',']) then Exit;
  end;
  if BaseName = '' then Exit;
  if not (BaseName[1] in ['a'..'z','A'..'Z','0'..'9']) or
    not (BaseName[Length(BaseName)] in ['a'..'z','A'..'Z','0'..'9']) then Exit;
  for C in BaseName do if not (C in ['a'..'z','A'..'Z','0'..'9','-','_','.']) then Exit;
  Result := True;
end;

function AbsolutePackagePath(const Value: String): Boolean;
begin
  if Length(Value) >= 3 then
    if (Value[2] = ':') and (Value[3] in [#92,'/']) then Exit(True);
  Result := StartsStr(#92#92,Value);
end;

function JSONString(O: TJSONObject; const Key: String): String;
var D: TJSONData;
begin
  Result := '';
  D := O.Find(Key);
  if Assigned(D) and (D.JSONType = jtString) then Result := D.AsString;
end;

function ValidPackageArray(D: TJSONData): Boolean;
var A: TJSONArray; Item: TJSONData; I: Integer;
begin
  Result := False;
  if not (D is TJSONArray) then Exit;
  A := TJSONArray(D);
  for I := 0 to A.Count - 1 do begin
    Item := A.Items[I];
    if not (Item is TJSONObject) then Exit;
    if (JSONString(TJSONObject(Item), 'name') = '') or (JSONString(TJSONObject(Item), 'version') = '') then Exit;
  end;
  Result := True;
end;

function ExtractPackageJSON(const Output: String; ExpectArray: Boolean): String;
var StartAt, I, Depth: Integer; InString, Escaped: Boolean; Candidate, EmptyArray: String; D: TJSONData;
begin
  Result := '';
  EmptyArray := '';
  for StartAt := 1 to Length(Output) do begin
    if ExpectArray and (Output[StartAt] <> '[') then Continue;
    if not ExpectArray and (Output[StartAt] <> '{') then Continue;
    Depth := 0; InString := False; Escaped := False;
    for I := StartAt to Length(Output) do begin
      if InString then begin
        if Escaped then Escaped := False
        else if Output[I] = '\' then Escaped := True
        else if Output[I] = '"' then InString := False;
      end else case Output[I] of
        '"': InString := True;
        '[', '{': Inc(Depth);
        ']', '}': begin
          Dec(Depth);
          if Depth = 0 then begin
            Candidate := Copy(Output, StartAt, I - StartAt + 1);
            D := nil;
            try
              D := GetJSON(Candidate);
              if ExpectArray and ValidPackageArray(D) then begin
                if TJSONArray(D).Count > 0 then begin Result := Candidate; D.Free; Exit end;
                EmptyArray := Candidate;
              end;
              if not ExpectArray and (D.JSONType = jtObject) then begin Result := Candidate; D.Free; Exit end;
            except
              // A warning can contain bracket-like text. Keep scanning for the
              // actual structured payload instead of treating it as the result.
            end;
            FreeAndNil(D);
            Break;
          end;
          if Depth < 0 then Break;
        end;
      end;
    end;
  end;
  if ExpectArray and (EmptyArray <> '') then Exit(EmptyArray);
  if ExpectArray then raise Exception.Create('No valid JSON array was found in pip output.')
  else raise Exception.Create('No valid JSON object was found in interpreter output.');
end;

function PackageIndexUnavailable(const Output: String): Boolean;
begin
  Result := ContainsText(Output, 'could not fetch url') or
    ContainsText(Output, 'failed to establish a new connection') or
    ContainsText(Output, 'max retries exceeded') or
    ContainsText(Output, 'temporary failure in name resolution') or
    ContainsText(Output, 'name or service not known') or
    ContainsText(Output, 'network is unreachable') or ContainsText(Output, 'no route to host') or
    ContainsText(Output, 'connection refused') or ContainsText(Output, 'connection timed out') or
    ContainsText(Output, 'proxyerror') or ContainsText(Output, 'retrying (retry(');
end;

function ParsePackageList(const JSON: String): TPythonPackages;
var D, Item: TJSONData; A: TJSONArray; O: TJSONObject; I: Integer;
begin
  Result := nil;
  D := GetJSON(ExtractPackageJSON(JSON, True));
  try
    if not (D is TJSONArray) then raise Exception.Create('pip package list must be a JSON array.');
    A := TJSONArray(D);
    if A.Count > 100000 then raise Exception.Create('pip returned an unexpectedly large package list.');
    SetLength(Result, A.Count);
    for I := 0 to A.Count - 1 do begin
      Item := A.Items[I];
      if not (Item is TJSONObject) then raise Exception.CreateFmt('Invalid package entry at row %d.', [I + 1]);
      O := TJSONObject(Item);
      Result[I].Name := JSONString(O, 'name');
      Result[I].Version := JSONString(O, 'version');
      Result[I].LatestVersion := JSONString(O, 'latest_version');
      Result[I].Location := JSONString(O, 'editable_project_location');
      Result[I].Editable := Result[I].Location <> '';
      if (Result[I].Name = '') or (Result[I].Version = '') then
        raise Exception.CreateFmt('Package entry %d has no name or version.', [I + 1]);
    end;
  finally D.Free end;
end;

function ParsePackageDetails(const JSON: String): TPythonPackageDetails;
var D, Item: TJSONData; O: TJSONObject; A: TJSONArray; I: Integer;
begin
  Result := Default(TPythonPackageDetails);
  D := GetJSON(ExtractPackageJSON(JSON, False));
  try
    if not (D is TJSONObject) then raise Exception.Create('Package metadata must be a JSON object.');
    O := TJSONObject(D);
    Result.Name := JSONString(O,'name');
    Result.Version := JSONString(O,'version');
    Result.Summary := JSONString(O,'summary');
    Result.Location := JSONString(O,'location');
    Result.HomePage := JSONString(O,'home_page');
    Item := O.Find('editable');
    if Assigned(Item) and (Item.JSONType = jtBoolean) then Result.Editable := Item.AsBoolean;
    Item := O.Find('requires');
    if Assigned(Item) then begin
      if not (Item is TJSONArray) then raise Exception.Create('Package dependency metadata must be a JSON array.');
      A := TJSONArray(Item);
      for I := 0 to A.Count - 1 do begin
        if A.Items[I].JSONType <> jtString then raise Exception.Create('Package dependency metadata contains an invalid entry.');
        if Result.Requirements <> '' then Result.Requirements := Result.Requirements + LineEnding;
        Result.Requirements := Result.Requirements + A.Items[I].AsString;
      end;
    end;
  finally D.Free end;
end;

function PackageDetailsScript(const Name: String): String;
begin
  // The value is data in argv, looked up by normalized distribution name.
  Result := 'import importlib.metadata as m,json,sys; n=sys.argv[1].lower().replace("_","-").replace(".","-"); ' +
    'd=next((x for x in m.distributions() if x.metadata.get("Name","").lower().replace("_","-").replace(".","-")==n),None); ' +
    'u=(d.read_text("direct_url.json") or "{}") if d else "{}"; ' +
    'print(json.dumps({"name":d.metadata.get("Name",""),"version":d.version,"summary":d.metadata.get("Summary",""),' +
    '"location":str(d.locate_file("")),"requires":d.requires or [],"home_page":d.metadata.get("Home-page","") or ' +
    '(d.metadata.get_all("Project-URL") or [""])[0].split(",",1)[-1].strip(),"editable":json.loads(u).get("dir_info",{}).get("editable",False)},ensure_ascii=False) if d else "{}")';
end;

function PackagePipArguments(const Operation: String; const Values: array of String): TArray<String>;
var I: Integer; HaveOperator: Boolean;
begin
  // -E ignores PYTHON* overrides while preserving normal and user-site discovery.
  Result := ['-E', '-m', 'pip', '--no-input', '--disable-pip-version-check'];
  if SameText(Operation, 'list') then begin if Length(Values) <> 0 then raise Exception.Create('Invalid package list arguments.'); Result := Result + ['list', '--format=json'] end
  else if SameText(Operation, 'outdated') then begin if Length(Values) <> 0 then raise Exception.Create('Invalid update check arguments.'); Result := Result + ['list', '--outdated', '--format=json'] end
  else if SameText(Operation, 'check') then begin if Length(Values) <> 0 then raise Exception.Create('Invalid dependency check arguments.'); Result := Result + ['check'] end
  else if SameText(Operation, 'show') then begin
    if Length(Values) <> 1 then raise Exception.Create('Invalid package details argument.');
    if not ValidPackageSpec(Values[0]) then raise Exception.Create('Invalid package details argument.');
    Result := Result + ['show', '--'];
  end
  else if SameText(Operation, 'install') then begin
    Result := Result + ['install'];
    if Length(Values) = 1 then begin
      if ValidPackageSpec(Values[0]) then begin end
      else if AbsolutePackagePath(Values[0]) and SameText(ExtractFileExt(Values[0]), '.whl') and FileExists(Values[0]) then begin end
      else raise Exception.Create('Enter one valid package specification or select an existing wheel.');
    end else if (Length(Values) = 2) then begin
      if (Values[0] <> '-r') or not AbsolutePackagePath(Values[1]) or not FileExists(Values[1]) then
        raise Exception.Create('Select an existing requirements file.');
      // -c prepends '' for the working directory. Remove it before importing
      // anything from disk, including runpy. This also works before Python 3.11
      // introduced -P. Keep all user input in argv, outside the fixed script.
      Result[1] := '-c';
      Result[2] := 'import sys; sys.path[:] = [p for p in sys.path if p]; ' +
        'import runpy; runpy.run_module("pip", run_name="__main__", alter_sys=True)';
    end else raise Exception.Create('Enter one package specification or select one install file.');
  end
  else if SameText(Operation, 'upgrade') then begin
    if Length(Values) <> 1 then raise Exception.Create('Invalid package upgrade name.');
    if not ValidPackageSpec(Values[0]) then raise Exception.Create('Invalid package upgrade name.');
    HaveOperator := (Pos('=',Values[0]) > 0) or (Pos('<',Values[0]) > 0) or (Pos('>',Values[0]) > 0) or (Pos('!',Values[0]) > 0) or (Pos('~',Values[0]) > 0);
    if HaveOperator then raise Exception.Create('Upgrade accepts a selected package name, not a version constraint.');
    Result := Result + ['install', '--upgrade'];
  end
  else if SameText(Operation, 'uninstall') then begin
    if Length(Values) <> 1 then raise Exception.Create('Invalid package uninstall name.');
    if not ValidPackageSpec(Values[0]) then raise Exception.Create('Invalid package uninstall name.');
    HaveOperator := (Pos('=',Values[0]) > 0) or (Pos('<',Values[0]) > 0) or (Pos('>',Values[0]) > 0) or (Pos('!',Values[0]) > 0) or (Pos('~',Values[0]) > 0);
    if HaveOperator then raise Exception.Create('Uninstall accepts one selected package name.');
    Result := Result + ['uninstall', '-y', '--'];
  end
  else if SameText(Operation, 'bootstrap') then begin if Length(Values) <> 0 then raise Exception.Create('Invalid pip bootstrap arguments.'); Result := ['-E', '-m', 'ensurepip'] end
  else raise Exception.Create('Unknown Python package operation.');
  for I := 0 to High(Values) do Result := Result + [Values[I]];
end;

function PackageEnvironmentType(const PythonExe: String): String;
var Root: String;
begin
  Root := ExtractFileDir(ExtractFileDir(PythonExe));
  if SameText(ExtractFileName(ExtractFileDir(PythonExe)), 'Scripts') and
     FileExists(IncludeTrailingPathDelimiter(Root) + 'pyvenv.cfg') then Result := 'virtual environment'
  else Result := 'shared Python installation';
end;

function AppendBoundedOutput(const Existing, Incoming: String; Limit: Integer): String;
begin
  if Limit < 1 then Exit('');
  Result := Existing + Incoming;
  if Length(Result) > Limit then begin
    Delete(Result, 1, Length(Result) - Limit + 1);
    while (Length(Result) > 0) and ((Ord(Result[1]) and $C0) = $80) do Delete(Result,1,1);
    Result := '[Earlier output omitted; retained output is limited.]' + LineEnding + Result;
    if Length(Result) > Limit then Delete(Result, 1, Length(Result) - Limit);
  end;
end;

function RedactPackageOutput(const Value: String): String;
var I, J, AtPos, StopAt: Integer;
begin
  Result := Value;
  I := 1;
  while I <= Length(Result) - 2 do begin
    if Copy(Result,I,3) = '://' then begin
      J := I + 3; AtPos := 0;
      while (J <= Length(Result)) and not (Result[J] in ['/','\',' ',#9,#10,#13]) do begin
        if Result[J] = '@' then AtPos := J;
        Inc(J);
      end;
      if AtPos > I + 3 then begin
        StopAt := AtPos;
        Delete(Result,I + 3,StopAt - I - 3);
        Insert('[redacted]',Result,I + 3);
        I := I + Length('[redacted]');
      end else I := J;
    end else Inc(I);
  end;
end;

end.
