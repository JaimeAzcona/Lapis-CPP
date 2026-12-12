{
    This file is part of Lapis++ (a fork of Embarcadero Dev-C++).

    Lapis++ is free software; you can redistribute it and/or modify
    it under the terms of the GNU General Public License as published by
    the Free Software Foundation; either version 2 of the License, or
    (at your option) any later version.

    Lapis++ is distributed in the hope that it will be useful,
    but WITHOUT ANY WARRANTY; without even the implied warranty of
    MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
    GNU General Public License for more details.
}

{ JSON compilation database (compile_commands.json) for Dev-C++ projects.
  See https://clang.llvm.org/docs/JSONCompilationDatabase.html. clangd and other tools read it to
  learn how each source file is compiled. }

unit CompileCommands;

{$IFDEF FPC}{$mode delphi}{$H+}{$ENDIF}

interface

type
  TCompileCommand = record
    Directory: String; // working directory of the compile (the project folder)
    FileName: String;  // absolute source file name
    Output: String;    // object file, relative to Directory
    Arguments: TArray<String>; // compiler executable first
  end;

  TCompileCommandsResult = (ccrWritten, ccrUnchanged, ccrForeignFileKept, ccrError);

// Splits a command-line fragment as the shell would: blanks separate arguments, double quotes
// group (and are removed), e.g. '-I"C:/a b" -O2' -> ['-IC:/a b', '-O2'].
function SplitCommandLine(const S: String): TArray<String>;

// The JSON text of a compilation database (UTF-8 is up to the writer).
function CompileCommandsToJson(const Commands: TArray<TCompileCommand>): String;

// True if FileName does not exist, or is a compilation database whose every entry is in Directory
// and compiles one of SourceFiles: i.e. it describes this project only and was most likely written
// by the IDE. A database written by another tool (CMake, Bear, ...) is never overwritten.
function CompileCommandsReplaceable(const FileName, Directory: String; const SourceFiles: TArray<String>): Boolean;

// Writes Directory\compile_commands.json for Commands, unless a foreign database is there.
function WriteCompileCommands(const Directory: String; const Commands: TArray<TCompileCommand>;
  out FileName, ErrorMessage: String): TCompileCommandsResult;

implementation

uses
  SysUtils, Classes,
  {$IFDEF FPC} Windows, fpjson, FpcJsonAccess, FpcFiles;
  {$ELSE} System.JSON, System.IOUtils; {$ENDIF}

const
  DatabaseName = 'compile_commands.json';

function SplitCommandLine(const S: String): TArray<String>;
var
  Current: String;
  InQuotes, HasArg: Boolean;
  C: Char;
  List: TStringList;
begin
  List := TStringList.Create;
  try
    Current := '';
    InQuotes := False;
    HasArg := False;
    for C in S do begin
      if C = '"' then begin
        InQuotes := not InQuotes;
        HasArg := True; // "" is an empty argument
      end else if (not InQuotes) and CharInSet(C, [' ', #9, #10, #13]) then begin
        if HasArg then
          List.Add(Current);
        Current := '';
        HasArg := False;
      end else begin
        Current := Current + C;
        HasArg := True;
      end;
    end;
    if HasArg then
      List.Add(Current);
    {$IFDEF FPC}Result := StringArray(List);{$ELSE}Result := List.ToStringArray;{$ENDIF}
  finally
    List.Free;
  end;
end;

function CompileCommandsToJson(const Commands: TArray<TCompileCommand>): String;
var
  Root: TJSONArray;
  Entry: TJSONObject;
  Args: TJSONArray;
  Cmd: TCompileCommand;
  A: String;
begin
  Root := TJSONArray.Create;
  try
    for Cmd in Commands do begin
      Entry := TJSONObject.Create;
      Entry.AddPair('directory', Cmd.Directory);
      Entry.AddPair('file', Cmd.FileName);
      Args := TJSONArray.Create;
      for A in Cmd.Arguments do
        Args.Add(A);
      Entry.AddPair('arguments', Args);
      if Cmd.Output <> '' then
        Entry.AddPair('output', Cmd.Output);
      Root.AddElement(Entry);
    end;
    Result := Root.Format(2);
  finally
    Root.Free;
  end;
end;

function SamePath(const A, B: String): Boolean;
begin
  Result := SameText(ExcludeTrailingPathDelimiter(ExpandFileName(A)), ExcludeTrailingPathDelimiter(ExpandFileName(B)));
end;

function CompileCommandsReplaceable(const FileName, Directory: String; const SourceFiles: TArray<String>): Boolean;
var
  Value: TJSONValue;
  Item: TJSONValue;
  I: Integer;
  Dir, Src, F: String;
  Known: Boolean;
begin
  if not FileExists(FileName) then
    Exit(True);
  Result := False;
  try
    Value := TJSONObject.ParseJSONValue(TFile.ReadAllText(FileName, TEncoding.UTF8));
  except
    Exit; // unreadable: leave it alone
  end;
  if not Assigned(Value) then
    Exit;
  try
    if not (Value is TJSONArray) then
      Exit;
    for I := 0 to TJSONArray(Value).Count - 1 do begin
      Item := TJSONArray(Value).Items[I];
      if not (Item is TJSONObject) then
        Exit;
      if not (Item.TryGetValue<String>('directory', Dir)) then
        Exit;
      if not (Item.TryGetValue<String>('file', Src)) then
        Exit;
      if not SamePath(Dir, Directory) then
        Exit;
      if not TPath.IsPathRooted(Src) then
        Src := TPath.Combine(Dir, Src);
      Known := False;
      for F in SourceFiles do
        if SamePath(F, Src) then begin
          Known := True;
          Break;
        end;
      if not Known then
        Exit;
    end;
    Result := True;
  finally
    Value.Free;
  end;
end;

function WriteCompileCommands(const Directory: String; const Commands: TArray<TCompileCommand>;
  out FileName, ErrorMessage: String): TCompileCommandsResult;
var
  Sources: TArray<String>;
  I: Integer;
  Json: String;
  Bytes, Old: TBytes;
begin
  ErrorMessage := '';
  FileName := TPath.Combine(Directory, DatabaseName);
  SetLength(Sources, Length(Commands));
  for I := 0 to High(Commands) do
    Sources[I] := Commands[I].FileName;
  try
    if not CompileCommandsReplaceable(FileName, Directory, Sources) then
      Exit(ccrForeignFileKept);
    Json := CompileCommandsToJson(Commands) + sLineBreak;
    {$IFDEF FPC}Bytes := BytesOf(Json);{$ELSE}Bytes := TEncoding.UTF8.GetBytes(Json);{$ENDIF} // no byte order mark
    if FileExists(FileName) then begin
      Old := TFile.ReadAllBytes(FileName);
      if (Length(Old) = Length(Bytes)) and CompareMem(Pointer(Old), Pointer(Bytes), Length(Bytes)) then
        Exit(ccrUnchanged); // keep the time stamp: clangd reloads on change
    end;
    // Write to a temporary file first so a reader never sees half a file
    TFile.WriteAllBytes(FileName + '.tmp', Bytes);
    {$IFDEF FPC}
    if not MoveFileExW(PWideChar(UTF8Decode(FileName + '.tmp')), PWideChar(UTF8Decode(FileName)),
        MOVEFILE_REPLACE_EXISTING) then RaiseLastOSError;
    {$ELSE}
    if FileExists(FileName) then
      TFile.Delete(FileName);
    TFile.Move(FileName + '.tmp', FileName);
    {$ENDIF}
    Result := ccrWritten;
  except
    on E: Exception do begin
      ErrorMessage := E.Message;
      Result := ccrError;
    end;
  end;
end;

end.
