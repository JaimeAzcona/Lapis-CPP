// SPDX-License-Identifier: GPL-2.0-or-later
unit CompilerProfile;

{$mode delphi}{$H+}

interface

uses Classes, SysUtils;

type
  TCompilerOption = record
    NameID: Integer;
    Setting: String;
    IsC, IsCpp, IsLinker: Boolean;
    Choices: TStringList;
  end;
  TCompilerFlags = record
    C, Cpp, Link, Make: String;
    SyntaxOnly, Assembly: Boolean;
  end;

  // Fields consumed by the shared build metadata units. Keep VCL settings
  // and dialog validation out of compiler discovery.
  TdevCompilerSet = class
  private
    FOptions: array of TCompilerOption;
    procedure SetOptions;
    procedure AddOption(Name, Section: Integer; IsC, IsCpp, IsLinker: Boolean;
      Value: Integer; const Setting: String; Choices: TStringList);
  public
    Name, Version, DumpMachine, CC, CXX: String;
    BinDir: TStringList;
    IsClang: Boolean;
    // Compiler Options > 'Add the following commands when calling the compiler/linker'.
    AddCompiler, AddLinker: String;
    function OptionCount: Integer;
    function OptionAt(Index: Integer): TCompilerOption;
    function Flags(const Values: TArray<Integer>; Debug: Boolean): TCompilerFlags;
    constructor Create(const Bin: String; Clang: Boolean);
    destructor Destroy; override;
  end;

implementation

uses Process;

{$I ../LangIDs.inc}
{$I ../CompilerOptions.inc}

procedure TdevCompilerSet.AddOption(Name, Section: Integer; IsC, IsCpp, IsLinker: Boolean;
  Value: Integer; const Setting: String; Choices: TStringList);
var Option: TCompilerOption;
begin
  Option.NameID := Name;
  Option.Setting := Setting;
  Option.IsC := IsC;
  Option.IsCpp := IsCpp;
  Option.IsLinker := IsLinker;
  Option.Choices := Choices;
  FOptions := FOptions + [Option];
end;

function TdevCompilerSet.OptionCount: Integer;
begin
  Result := Length(FOptions);
end;

function TdevCompilerSet.OptionAt(Index: Integer): TCompilerOption;
begin
  if (Index < 0) or (Index >= OptionCount) then raise ERangeError.Create('Invalid option index');
  Result := FOptions[Index];
end;

function TdevCompilerSet.Flags(const Values: TArray<Integer>; Debug: Boolean): TCompilerFlags;
var I, V: Integer; Option: TCompilerOption; Arg: String;
begin
  Result := Default(TCompilerFlags);
  for I := 0 to High(Values) do begin
    V := Values[I];
    if V = 0 then Continue;
    if I >= Length(FOptions) then raise Exception.CreateFmt('Unknown compiler option index %d.', [I]);
    Option := FOptions[I];
    Arg := Option.Setting;
    if Assigned(Option.Choices) then begin
      if (V < 0) or (V >= Option.Choices.Count) then
        raise Exception.CreateFmt('Invalid choice %d for %s.', [V, Arg]);
      Arg := Arg + Option.Choices.ValueFromIndex[V];
    end else if V <> 1 then raise Exception.CreateFmt('Invalid switch value %d for %s.', [V, Arg]);
    if Option.Setting = '-std=' then begin
      // One project index represents a C or a C++ dialect. Clang rejects the other language.
      Option.IsCpp := Pos('++', Arg) <> 0;
      Option.IsC := not Option.IsCpp;
    end;
    if Debug and ((Arg = '-s') or (Option.Setting = '-O')) then Continue;
    if Arg = '-S' then Result.Assembly := True;
    if Arg = '-fsyntax-only' then Result.SyntaxOnly := True;
    if Option.IsC then Result.C := Result.C + ' ' + Arg;
    if Option.IsCpp then Result.Cpp := Result.Cpp + ' ' + Arg;
    if Option.IsLinker then Result.Link := Result.Link + ' ' + Arg;
    if Option.Setting = '-j' then Result.Make := ' ' + Arg;
  end;
  if Trim(AddCompiler) <> '' then begin
    Result.C := Result.C + ' ' + Trim(AddCompiler);
    Result.Cpp := Result.Cpp + ' ' + Trim(AddCompiler);
  end;
  if Trim(AddLinker) <> '' then Result.Link := Result.Link + ' ' + Trim(AddLinker);
end;

constructor TdevCompilerSet.Create(const Bin: String; Clang: Boolean);
var
  Output: String;
begin
  inherited Create;
  SetOptions;
  BinDir := TStringList.Create;
  BinDir.Add(ExpandFileName(Bin));
  IsClang := Clang;
  if Clang then begin
    Name := 'Clang';
    CC := 'clang.exe';
    CXX := 'clang++.exe';
  end else begin
    Name := 'MinGW GCC';
    CC := 'gcc.exe';
    CXX := 'g++.exe';
  end;
  CC := IncludeTrailingPathDelimiter(BinDir[0]) + CC;
  CXX := IncludeTrailingPathDelimiter(BinDir[0]) + CXX;
  if not FileExists(CXX) or not RunCommand(CC, ['-dumpmachine'], Output, [poNoConsole]) then
    raise Exception.Create('Cannot identify compiler in ' + Bin);
  DumpMachine := Trim(Output);
  if not RunCommand(CC, ['-dumpversion'], Output, [poNoConsole]) then
    raise Exception.Create('Cannot determine compiler version for ' + CC);
  Version := Trim(Output);
  Name := Name + ' ' + Version;
end;

destructor TdevCompilerSet.Destroy;
var Option: TCompilerOption;
begin
  for Option in FOptions do Option.Choices.Free;
  BinDir.Free;
  inherited;
end;
end.
