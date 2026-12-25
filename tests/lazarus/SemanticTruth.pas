// SPDX-License-Identifier: GPL-2.0-or-later
// Harness only. Loads a fixture of tests/lazarus/semantics: sources in which
// @[label] marks the place of the next name, and truth.txt, which says by hand
// which edges exist. Compares what a server reports with it as exact sets.
unit SemanticTruth;

{$mode delphi}{$H+}

interface

uses SysUtils, Classes, Generics.Collections, IsolationMethods;

type
  TTruthEdge = record
    Kind: String; // call, use, open, not or silent
    From, Target, Site: String; // labels; '-' is outside of all functions
    Reason: String;
    function Key: String;
  end;

  TKnownGap = record
    Relation, Conditions, What, Key, Reason: String;
    Option: Integer; // 0, or 1 and 2 of which exactly one holds
    function Holds(const ARelation, Condition: String): Boolean;
  end;

  TTruth = class
  private
    FPlaces, FMoved: TDictionary<String, TPlace>;
    FNames: TDictionary<String, String>;
    procedure LoadSources(const From, Folder: String);
    procedure LoadTruth(const Path: String);
    procedure Verify;
  public
    Root: String;
    Files: TStringList;     // full paths, as deployed
    Labels: TStringList;
    Functions, Classes: TStringList;
    Others: TStringList;    // marked, but neither
    Declared: TStringList;  // label=label of the definition, or label=
    Edges: TList<TTruthEdge>;
    Gaps: TList<TKnownGap>;
    // Writes the sources without their marks below ARoot.
    constructor Create(const Folder, ARoot: String);
    destructor Destroy; override;
    function Place(const ALabel: String): TPlace;
    function NameOf(const ALabel: String): String;
    // The label at a place, or the place itself, or outside.<name>.
    function LabelAt(const At: TPlace; const Name: String = ''): String;
    function IsSymbol(const ALabel: String): Boolean;
    // The definition that a declaration belongs to, else the label.
    function Defined(const ALabel: String): String;
    function Find(const Key: String; out Edge: TTruthEdge): Boolean; // a call or a use
    function AtSite(const Site: String; out Edge: TTruthEdge): Boolean;
    // After Lines new lines at the top of a file, and back.
    procedure Move(const Path: String; Lines: Integer);
    procedure MoveBack;
  end;

  // What a server said, as keys, against what is expected.
  TComparison = class
  private
    FTruth: TTruth;
    FRelation, FCondition: String;
    FGot: TStringList;
  public
    Exact, Known: Integer;
    Unlisted, Healed: TStringList; // differences without a gap, gaps without a difference
    constructor Create(Truth: TTruth; const Relation, Condition: String);
    destructor Destroy; override;
    procedure Add(const Key: String); // each as often as it was reported
    // Wanted are the keys of this relation that the asked files must give.
    // Scope limits the gaps to look for: '' or a list of files.
    procedure Compare(Wanted: TStrings; InScope: TStrings = nil);
    function Ok: Boolean;
    function Summary: String;
    property Got: TStringList read FGot;
  end;

function EdgeKey(const From, Target, Site: String): String;
function SimpleName(const Name: String): String;

implementation

uses StrUtils, FpcFiles;

const Letters = ['A'..'Z', 'a'..'z', '0'..'9', '_'];

function EdgeKey(const From, Target, Site: String): String;
begin Result := From + ' > ' + Target + ' @ ' + Site end;

function SimpleName(const Name: String): String;
var I, Depth: Integer;
begin
  Result := Name;
  I := Pos('operator', Name);
  if I > 0 then Exit(Copy(Name, I, MaxInt));
  // The arguments of a specialization, then everything before the last ::
  I := Length(Result);
  if (I > 0) and (Result[I] = '>') then begin
    Depth := 0;
    repeat
      if Result[I] = '>' then Inc(Depth) else if Result[I] = '<' then Dec(Depth);
      Dec(I);
    until (Depth = 0) or (I = 0);
    SetLength(Result, I);
  end;
  while (I > 0) and (Result[I] <> ':') do Dec(I);
  Delete(Result, 1, I);
end;

function TTruthEdge.Key: String;
begin Result := EdgeKey(From, Target, Site) end;

function TKnownGap.Holds(const ARelation, Condition: String): Boolean;
begin
  Result := (Relation = ARelation) and ((Conditions = '*') or MatchStr(Condition, SplitString(Conditions, ',')));
end;

{ Loading }

constructor TTruth.Create(const Folder, ARoot: String);
begin
  inherited Create;
  Root := IncludeTrailingPathDelimiter(ARoot);
  FPlaces := TDictionary<String, TPlace>.Create;
  FMoved := TDictionary<String, TPlace>.Create;
  FNames := TDictionary<String, String>.Create;
  Files := TStringList.Create;
  Labels := TStringList.Create;
  Functions := TStringList.Create;
  Classes := TStringList.Create;
  Others := TStringList.Create;
  Declared := TStringList.Create;
  Edges := TList<TTruthEdge>.Create;
  Gaps := TList<TKnownGap>.Create;
  Labels.CaseSensitive := True;
  Functions.CaseSensitive := True;
  Classes.CaseSensitive := True;
  Others.CaseSensitive := True;
  Declared.CaseSensitive := True;
  LoadSources(IncludeTrailingPathDelimiter(Folder), '');
  LoadTruth(IncludeTrailingPathDelimiter(Folder) + 'truth.txt');
  Verify;
end;

destructor TTruth.Destroy;
begin
  FPlaces.Free;
  FMoved.Free;
  FNames.Free;
  Files.Free;
  Labels.Free;
  Functions.Free;
  Classes.Free;
  Others.Free;
  Declared.Free;
  Edges.Free;
  Gaps.Free;
end;

procedure TTruth.LoadSources(const From, Folder: String);
var S: TSearchRec; Lines: TStringList; Line, Name, Mark: String; I, A, B, C: Integer; Path: String;
begin
  if FindFirst(From + Folder + '*', faAnyFile, S) <> 0 then Exit;
  Lines := TStringList.Create;
  try
    repeat
      if (S.Name = '.') or (S.Name = '..') then Continue;
      if S.Attr and faDirectory <> 0 then begin LoadSources(From, Folder + S.Name + '\'); Continue end;
      if S.Name = 'truth.txt' then Continue;
      Path := Root + Folder + S.Name;
      Files.Add(Path);
      Lines.Text := TFile.ReadAllText(From + Folder + S.Name);
      for I := 0 to Lines.Count - 1 do begin
        Line := Lines[I];
        A := Pos('@[', Line);
        while A > 0 do begin
          B := PosEx(']', Line, A);
          Mark := Copy(Line, A + 2, B - A - 2);
          Delete(Line, A, B - A + 1);
          C := A;
          while (C <= Length(Line)) and (Line[C] in Letters) do Inc(C);
          Name := Copy(Line, A, C - A);
          if (Name = '') and (Line[A] = '~') then begin
            C := A + 1;
            while Line[C] in Letters do Inc(C);
            Name := Copy(Line, A, C - A);
          end;
          if Name = 'operator' then begin
            C := PosEx('(', Line, A);
            // Only of operator() the brackets belong to the name.
            if C = A + Length('operator') then C := C + 2;
            Name := Copy(Line, A, C - A);
          end;
          // @[label=name] where a macro makes up the name.
          if Pos('=', Mark) > 0 then begin
            Name := Copy(Mark, Pos('=', Mark) + 1, MaxInt);
            SetLength(Mark, Pos('=', Mark) - 1);
          end;
          if FPlaces.ContainsKey(Mark) then raise Exception.Create('FAIL the mark ' + Mark + ' is there twice');
          FPlaces.Add(Mark, PlaceOf(Path, I, A - 1)); // the fixtures are plain ASCII
          FNames.Add(Mark, Name);
          Labels.Add(Mark);
          A := Pos('@[', Line);
        end;
        Lines[I] := Line;
      end;
      Lines.LineBreak := #10;
      ForceDirectories(ExtractFileDir(Path));
      TFile.WriteAllBytes(Path, BytesOf(Lines.Text));
    until FindNext(S) <> 0;
  finally
    SysUtils.FindClose(S);
    Lines.Free;
  end;
end;

procedure TTruth.LoadTruth(const Path: String);
var Lines: TStringList; I, A: Integer; Text, Word, Reason, Item: String; E: TTruthEdge; G: TKnownGap;

  function Next: String;
  var N: Integer;
  begin
    Text := TrimLeft(Text);
    N := Pos(' ', Text + ' ');
    Result := Copy(Text, 1, N - 1);
    Delete(Text, 1, N);
  end;

  procedure Expect(const What: String);
  begin
    if Next <> What then raise Exception.CreateFmt('FAIL %s line %d: %s expected', [Path, I + 1, What]);
  end;

begin
  Lines := TStringList.Create;
  try
    Lines.Text := TFile.ReadAllText(Path);
    for I := 0 to Lines.Count - 1 do begin
      Text := Trim(Lines[I]);
      if (Text = '') or (Text[1] = '#') then Continue;
      Reason := '';
      A := Pos(' : ', Text);
      if A > 0 then begin
        Reason := Trim(Copy(Text, A + 3, MaxInt));
        SetLength(Text, A - 1);
      end;
      Word := Next;
      // For check_truth.py, which compares this file with a compiler and a real run.
      if MatchStr(Word, ['run', 'unchecked', 'reached']) then Continue;
      if Word = 'fn' then Functions.Add(Next)
      else if Word = 'class' then Classes.Add(Next)
      else if Word = 'other' then Others.Add(Next)
      else if Word = 'decl' then begin
        Item := Next;
        if Next = '=' then Declared.Values[Item] := Next else Declared.Add(Item + '=');
      end else if MatchStr(Word, ['call', 'use', 'open', 'not', 'silent']) then begin
        E := Default(TTruthEdge);
        E.Kind := Word;
        E.From := Next;
        E.Reason := Reason;
        if Word <> 'open' then begin Expect('>'); E.Target := Next end;
        if Word <> 'silent' then begin Expect('@'); E.Site := Next end;
        if (Reason = '') and MatchStr(Word, ['open', 'not', 'silent']) then
          raise Exception.CreateFmt('FAIL %s line %d has no reason', [Path, I + 1]);
        Edges.Add(E);
      end else if Word = 'gap' then begin
        G.Relation := Next;
        G.Conditions := Next;
        G.What := Next;
        G.Option := 0;
        A := Pos('/', G.What);
        if A > 0 then begin
          G.Option := StrToInt(Copy(G.What, A + 1, 1));
          SetLength(G.What, A - 1);
        end;
        G.Reason := Reason;
        if Reason = '' then raise Exception.CreateFmt('FAIL %s line %d has no reason', [Path, I + 1]);
        if MatchStr(G.Relation, ['proof', 'calls', 'silence']) and (G.What <> 'missing') then raise Exception.Create('FAIL no false edge may pass, whatever the reason');
        // Either one edge in full, or the sites of true edges, or symbols.
        if Pos(' > ', Text) > 0 then begin G.Key := Trim(Text); Gaps.Add(G) end
        else repeat
          G.Key := Next;
          if G.Key = '' then Break;
          if not MatchStr(G.Relation, ['outline', 'prepare']) and AtSite(G.Key, E) then G.Key := E.Key;
          Gaps.Add(G);
        until False;
      end else raise Exception.CreateFmt('FAIL %s line %d: %s', [Path, I + 1, Word]);
      if (Word <> 'gap') and (Trim(Text) <> '') then raise Exception.CreateFmt('FAIL %s line %d: too long', [Path, I + 1]);
    end;
  finally Lines.Free end;
end;

// A truth that contradicts itself or the sources proves nothing.
procedure TTruth.Verify;
var E, F: TTruthEdge; Used: TStringList; I: Integer; S: String;

  procedure Use(const ALabel: String);
  begin
    if (ALabel = '') or StartsStr('outside.', ALabel) then Exit;
    if (ALabel <> '-') and not FPlaces.ContainsKey(ALabel) then raise Exception.Create('FAIL no mark ' + ALabel);
    Used.Add(ALabel);
  end;

begin
  Used := TStringList.Create;
  try
    Used.CaseSensitive := True;
    Used.Sorted := True;
    Used.Duplicates := dupIgnore;
    for S in Functions do Use(S);
    for S in Classes do Use(S);
    for S in Others do Use(S);
    for I := 0 to Declared.Count - 1 do begin Use(Declared.Names[I]); Use(Declared.ValueFromIndex[I]) end;
    for E in Edges do begin
      Use(E.From);
      Use(E.Target);
      Use(E.Site);
      if (E.From <> '-') and not IsSymbol(E.From) or (E.Target <> '') and not IsSymbol(E.Target) then
        raise Exception.Create('FAIL no function in ' + E.Key);
      if E.Kind = 'silent' then Continue;
      I := 0;
      for F in Edges do begin
        if F.Key <> E.Key then Continue;
        Inc(I);
      end;
      if I <> 1 then raise Exception.Create('FAIL said twice: ' + E.Key);
      if E.Kind = 'open' then
        for F in Edges do
          if (F.Site = E.Site) and MatchStr(F.Kind, ['call', 'use']) then raise Exception.Create('FAIL both open and settled: ' + E.Site);
    end;
    for S in Labels do
      if (Used.IndexOf(S) < 0) then raise Exception.Create('FAIL nothing is said about the mark ' + S);
  finally Used.Free end;
end;

function TTruth.Place(const ALabel: String): TPlace;
begin
  if not FMoved.TryGetValue(ALabel, Result) then Result := FPlaces[ALabel];
end;

function TTruth.NameOf(const ALabel: String): String;
begin Result := FNames[ALabel] end;

function TTruth.LabelAt(const At: TPlace; const Name: String): String;
var S: String;
begin
  for S in Labels do if Place(S).Same(At) then Exit(S);
  // Where a library has its functions is not for a truth to say.
  if (Name <> '') and not StartsText(Root, ExpandFileName(At.Path)) then Exit('outside.' + Name);
  Result := At.Text;
end;

function TTruth.IsSymbol(const ALabel: String): Boolean;
begin
  Result := StartsStr('outside.', ALabel) or (Functions.IndexOf(ALabel) >= 0) or (Classes.IndexOf(ALabel) >= 0) or (Declared.IndexOfName(ALabel) >= 0);
end;

function TTruth.Defined(const ALabel: String): String;
begin
  Result := Declared.Values[ALabel];
  if Result = '' then Result := ALabel;
end;

function TTruth.Find(const Key: String; out Edge: TTruthEdge): Boolean;
begin
  for Edge in Edges do
    if MatchStr(Edge.Kind, ['call', 'use']) and (Edge.Key = Key) then Exit(True);
  Result := False;
end;

function TTruth.AtSite(const Site: String; out Edge: TTruthEdge): Boolean;
begin
  for Edge in Edges do
    if MatchStr(Edge.Kind, ['call', 'use']) and (Edge.Site = Site) then Exit(True);
  Result := False;
end;

procedure TTruth.Move(const Path: String; Lines: Integer);
var S: String; P: TPlace;
begin
  for S in Labels do begin
    P := Place(S);
    if not SameFileName(P.Path, Path) then Continue;
    Inc(P.Line, Lines);
    FMoved.AddOrSetValue(S, P);
  end;
end;

procedure TTruth.MoveBack;
begin FMoved.Clear end;

{ Comparison }

constructor TComparison.Create(Truth: TTruth; const Relation, Condition: String);
begin
  inherited Create;
  FTruth := Truth;
  FRelation := Relation;
  FCondition := Condition;
  FGot := TStringList.Create;
  FGot.CaseSensitive := True;
  Unlisted := TStringList.Create;
  Healed := TStringList.Create;
end;

destructor TComparison.Destroy;
begin
  FGot.Free;
  Unlisted.Free;
  Healed.Free;
end;

procedure TComparison.Add(const Key: String);
begin FGot.Add(Key) end;

procedure TComparison.Compare(Wanted, InScope: TStrings);
var Found, Seen, Differences, Left, Gone: TStringList; Key, Meant, What: String; E: TTruthEdge; G: TKnownGap; I, N, Option, Fewest: Integer; Parts: TStringArray;
begin
  Found := TStringList.Create;
  Seen := TStringList.Create;
  Left := TStringList.Create;
  Gone := TStringList.Create;
  Left.CaseSensitive := True;
  Seen.CaseSensitive := True;
  Differences := TStringList.Create;
  Found.CaseSensitive := True;
  Differences.CaseSensitive := True;
  Exact := 0;
  Known := 0;
  Unlisted.Clear;
  Healed.Clear;
  try
    for Key in FGot do begin
      // The right symbol, but at its declaration.
      Meant := Key;
      Parts := Key.Split([' > ', ' @ ']);
      if Length(Parts) = 3 then Meant := EdgeKey(Parts[0], FTruth.Defined(Parts[1]), Parts[2]);
      What := '';
      if (Found.IndexOf(Meant) >= 0) or (Seen.IndexOf(Key) >= 0) then What := 'twice'
      else if Wanted.IndexOf(Meant) >= 0 then begin
        Found.Add(Meant);
        if Meant <> Key then What := 'declaration';
      end else if FTruth.Find(Meant, E) and (E.Kind = 'use') then What := 'kind'
      else What := 'extra';
      Seen.Add(Key);
      if What = 'extra' then Differences.Add('extra ' + Key)
      else if (What = 'twice') and (Differences.IndexOf('twice ' + Meant) >= 0) then Continue
      else if What <> '' then Differences.Add(What + ' ' + Meant)
      else Inc(Exact);
    end;
    for Key in Wanted do if Found.IndexOf(Key) < 0 then Differences.Add('missing ' + Key);
    Fewest := MaxInt;
    for Option := 1 to 2 do begin
      Left.Assign(Differences);
      Gone.Clear;
      N := 0;
      for G in FTruth.Gaps do begin
        if not G.Holds(FRelation, FCondition) or (G.Option > 0) and (G.Option <> Option) then Continue;
        I := Left.IndexOf(G.What + ' ' + G.Key);
        if I >= 0 then begin Left.Delete(I); Inc(N) end
        else if (InScope = nil) or (InScope.IndexOf(G.Key) >= 0) then Gone.Add(G.What + ' ' + G.Key);
      end;
      if Left.Count + Gone.Count >= Fewest then Continue;
      Fewest := Left.Count + Gone.Count;
      Unlisted.Assign(Left);
      Healed.Assign(Gone);
      Known := N;
    end;
    Unlisted.Sort;
  finally
    Found.Free;
    Seen.Free;
    Left.Free;
    Gone.Free;
    Differences.Free;
  end;
end;

function TComparison.Ok: Boolean;
begin Result := (Unlisted.Count = 0) and (Healed.Count = 0) end;

function TComparison.Summary: String;
var S: String;
begin
  Result := Format('%-10s %-8s %3d exact, %2d known gaps', [FRelation, FCondition, Exact, Known]);
  for S in Unlisted do Result := Result + LineEnding + '  UNLISTED ' + S;
  for S in Healed do Result := Result + LineEnding + '  GONE     ' + S;
end;

end.
