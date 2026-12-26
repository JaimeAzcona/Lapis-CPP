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

{ clang-format for editor buffers.

  The buffer goes to clang-format on stdin (UTF-8) with --assume-filename set to the editor's file,
  so a .clang-format or _clang-format file in the file's folder or above is used (--style=file);
  without one, the style configured in Format options. stdout and stderr are kept apart: when
  clang-format fails, the buffer is left as it is and the error is reported. The caret stays on the
  same code (--cursor). The change is one undoable edit.

  clang-format.exe is taken from the current compiler set's bin folder when it has one (llvm-mingw
  does, matching its clangd), otherwise the copy that comes with the IDE (ClangFormat\). }

unit FormatSupport;
{$IFDEF FPC}{$mode delphi}{$H+}{$ENDIF}

interface

uses
  Windows, SysUtils, {$IFDEF FPC}LclEditor;{$ELSE}Editor;{$ENDIF}

// Runs Cmd in WorkDir with Input as its stdin; stdout and stderr go to temp files (no pipe can fill
// up). False if it could not start or ran past TimeoutMs (then it is killed).
function RunWithInput(const Cmd, WorkDir: String; const Input: TBytes; out StdOut, StdErr: TBytes;
  out ExitCode: DWORD; TimeoutMs: DWORD): boolean;

// Path of the clang-format.exe to use; '' if none is found
function ClangFormatExe: String;

// The .clang-format or _clang-format that applies to FileName, '' if none
function FindClangFormatStyleFile(const FileName: String): String;

// Formats the editor's buffer. Returns True if clang-format ran without error (whether or not the
// text changed). On failure the buffer is untouched and Error says why.
function ClangFormatEditor(E: TEditor; out Error: String): boolean;

{$IFDEF FPC}
var DefaultFormatStyle: String = '--style=LLVM';
{$ENDIF}

implementation

uses
  Classes, StrUtils, Math,
  {$IFDEF FPC}JwaWinBase, FpcFiles, fpjson, FpcJsonAccess;
  {$ELSE}IOUtils, System.JSON, devCFG, SynEditTypes;{$ENDIF}

function ClangFormatExe: String;
{$IFDEF FPC}
var Base: String;
begin
  Base := ExtractFilePath(ParamStr(0));
  Result := Base + 'Toolchains\llvm-mingw\bin\clang-format.exe';
  if not FileExists(Result) then
    Result := ExpandFileName(Base + '..\..\toolchains\llvm-mingw\bin\clang-format.exe');
  if not FileExists(Result) then Result := Base + 'ClangFormat\clang-format.exe';
  if not FileExists(Result) then Result := '';
end;
{$ELSE}
var
  I: integer;
  ASet: TdevCompilerSet;
begin
  ASet := devCompilerSets.CompilationSet;
  if Assigned(ASet) then
    for I := 0 to ASet.BinDir.Count - 1 do
      if FileExists(IncludeTrailingPathDelimiter(ASet.BinDir[I]) + 'clang-format.exe') then
        Exit(IncludeTrailingPathDelimiter(ASet.BinDir[I]) + 'clang-format.exe');
  Result := devDirs.Exec + devFormatterClang.ClangDir + devFormatterClang.ClangFile;
  if not FileExists(Result) then
    Result := '';
end;
{$ENDIF}

function FindClangFormatStyleFile(const FileName: String): String;
var
  Dir, Parent: String;
begin
  Result := '';
  if FileName = '' then
    Exit;
  Dir := ExtractFileDir(ExpandFileName(FileName));
  while Dir <> '' do begin
    if FileExists(Dir + '\.clang-format') then
      Exit(Dir + '\.clang-format');
    if FileExists(Dir + '\_clang-format') then
      Exit(Dir + '\_clang-format');
    Parent := ExtractFileDir(Dir);
    if SameText(Parent, Dir) then
      Break;
    Dir := Parent;
  end;
end;

// Runs Cmd with Input on stdin; stdout and stderr are collected separately. Temporary files
// instead of pipes: no deadlock whatever the sizes. False if it could not run or timed out.
function RunWithInput(const Cmd, WorkDir: String; const Input: TBytes; out StdOut, StdErr: TBytes;
  out ExitCode: DWORD; TimeoutMs: DWORD): boolean;
var
  Base: String;
  G: TGUID;
  SA: TSecurityAttributes;
  hIn, hOut, hErr, Job: THandle;
  SI: TStartupInfoW;
  PI: TProcessInformation;
  CmdBuf, WideDir: UnicodeString;

  // A successful Git helper may still hold the inherited write handles.
  // Read a snapshot without requiring exclusive access to the output files.
  function ReadRedirect(const Name: String): TBytes;
  var Stream: TFileStream;
  begin
    Result := nil;
    Stream := TFileStream.Create(Name, fmOpenRead or fmShareDenyNone);
    try
      SetLength(Result, Stream.Size);
      if Length(Result) > 0 then Stream.ReadBuffer(Result[0], Length(Result));
    finally Stream.Free end;
  end;

  function OpenFor(const Name: String; Write: boolean): THandle;
  begin
    if Write then
      Result := CreateFileW(PWideChar({$IFDEF FPC}UTF8Decode(Name){$ELSE}Name{$ENDIF}), GENERIC_WRITE, FILE_SHARE_READ or FILE_SHARE_DELETE, @SA, CREATE_ALWAYS,
        FILE_ATTRIBUTE_TEMPORARY, 0)
    else
      Result := CreateFileW(PWideChar({$IFDEF FPC}UTF8Decode(Name){$ELSE}Name{$ENDIF}), GENERIC_READ, FILE_SHARE_READ or FILE_SHARE_DELETE, @SA, OPEN_EXISTING,
        FILE_ATTRIBUTE_TEMPORARY, 0);
  end;

begin
  Result := False;
  StdOut := nil;
  StdErr := nil;
  ExitCode := $FFFFFFFF;
  CreateGUID(G);
  Base := TPath.Combine({$IFDEF FPC}GetTempDir(False){$ELSE}TPath.GetTempPath{$ENDIF}, 'lapis-fmt-' + Copy(GUIDToString(G), 2, 36));
  SA.nLength := SizeOf(SA);
  SA.lpSecurityDescriptor := nil;
  SA.bInheritHandle := True;
  hIn := INVALID_HANDLE_VALUE;
  hOut := INVALID_HANDLE_VALUE;
  hErr := INVALID_HANDLE_VALUE;
  try
    TFile.WriteAllBytes(Base + '.in', Input);
    hIn := OpenFor(Base + '.in', False);
    hOut := OpenFor(Base + '.out', True);
    hErr := OpenFor(Base + '.err', True);
    if (hIn = INVALID_HANDLE_VALUE) or (hOut = INVALID_HANDLE_VALUE) or (hErr = INVALID_HANDLE_VALUE) then
      Exit;
    FillChar(SI, SizeOf(SI), 0);
    SI.cb := SizeOf(SI);
    SI.dwFlags := STARTF_USESTDHANDLES or STARTF_USESHOWWINDOW;
    SI.wShowWindow := SW_HIDE;
    SI.hStdInput := hIn;
    SI.hStdOutput := hOut;
    SI.hStdError := hErr;
    {$IFDEF FPC}
    CmdBuf := UTF8Decode(Cmd);
    WideDir := UTF8Decode(WorkDir);
    {$ELSE}
    CmdBuf := Cmd;
    WideDir := WorkDir;
    {$ENDIF}
    UniqueString(CmdBuf);
    // Assign before the program can spawn children that inherit our files.
    // Only a timeout kills the tree. Successful Git helpers may outlive Git.
    Job := CreateJobObject(nil, nil);
    if Job = 0 then Exit;
    try
      if not CreateProcessW(nil, PWideChar(CmdBuf), nil, nil, True,
        CREATE_NO_WINDOW or CREATE_SUSPENDED, nil, PWideChar(WideDir), SI, PI) then Exit;
      try
        if not AssignProcessToJobObject(Job, PI.hProcess) or
           (ResumeThread(PI.hThread) = DWORD(-1)) then begin
          TerminateProcess(PI.hProcess, 1);
          WaitForSingleObject(PI.hProcess, 2000);
          Exit;
        end;
        if WaitForSingleObject(PI.hProcess, TimeoutMs) <> WAIT_OBJECT_0 then begin
          TerminateJobObject(Job, 1);
          WaitForSingleObject(PI.hProcess, 2000);
          Exit;
        end;
        if not GetExitCodeProcess(PI.hProcess, ExitCode) then Exit;
      finally
        CloseHandle(PI.hThread);
        CloseHandle(PI.hProcess);
      end;
    finally CloseHandle(Job) end;
    CloseHandle(hOut);
    hOut := INVALID_HANDLE_VALUE;
    CloseHandle(hErr);
    hErr := INVALID_HANDLE_VALUE;
    StdOut := ReadRedirect(Base + '.out');
    StdErr := ReadRedirect(Base + '.err');
    Result := True;
  finally
    if hIn <> INVALID_HANDLE_VALUE then
      CloseHandle(hIn);
    if hOut <> INVALID_HANDLE_VALUE then
      CloseHandle(hOut);
    if hErr <> INVALID_HANDLE_VALUE then
      CloseHandle(hErr);
    SysUtils.DeleteFile(Base + '.in');
    SysUtils.DeleteFile(Base + '.out');
    SysUtils.DeleteFile(Base + '.err');
  end;
end;

// Character index (0-based) in Text of line/char (1-based); lines end in CRLF
function CharIndexOf(Lines: TStrings; Line, Char: integer): integer;
var
  I: integer;
begin
  Result := 0;
  for I := 0 to Min(Line - 1, Lines.Count) - 1 do
    Inc(Result, Length(Lines[I]) + 2);
  Inc(Result, Char - 1);
end;

function ClangFormatEditor(E: TEditor; out Error: String): boolean;
var
  Exe, StyleFile, StyleArg, AssumeName, Text, Formatted, Header, ErrText: String;
  InBytes, OutBytes, ErrBytes: TBytes;
  ExitCode: DWORD;
  CaretChar, CaretByte, NewByte, NewChar, NewLine, P, I: integer;
  Json: TJSONValue;
  {$IFNDEF FPC}Caret: TBufferCoord;{$ENDIF}
  TopLine: integer;
begin
  Result := False;
  Error := '';
  Exe := ClangFormatExe;
  if Exe = '' then begin
    Error := 'clang-format.exe was not found (neither in the compiler set''s bin folder nor in ClangFormat\).';
    Exit;
  end;

  // The file name decides the language and where clang-format looks for a .clang-format file
  if {$IFNDEF FPC}E.New or {$ENDIF}(E.FileName = '') then
    AssumeName := TPath.Combine({$IFDEF FPC}GetTempDir(False){$ELSE}TPath.GetTempPath{$ENDIF}, 'untitled.cpp')
  else
    AssumeName := E.FileName;
  StyleFile := FindClangFormatStyleFile(AssumeName);
  if StyleFile <> '' then
    StyleArg := '--style=file'
  else
    {$IFDEF FPC}StyleArg := DefaultFormatStyle;{$ELSE}StyleArg := devFormatterClang.FullCommand;{$ENDIF} // --style="{...}" from Format options

  {$IFDEF FPC}
  // clang-format and SynEdit both count UTF-8 bytes. Use CRLF explicitly
  // for the request without inserting a newline at end of file.
  Text := E.Text.TextBetweenPoints[Point(1, 1),
    Point(Length(E.Text.Lines[E.Text.Lines.Count-1]) + 1, E.Text.Lines.Count)];
  Text := AdjustLineBreaks(Text, tlbsCRLF);
  CaretByte := Min(CharIndexOf(E.Text.Lines, E.Text.LogicalCaretXY.Y, E.Text.LogicalCaretXY.X), Length(Text));
  InBytes := BytesOf(Text);
  {$ELSE}
  Text := E.Text.Lines.Text;
  CaretChar := Min(CharIndexOf(E.Text.Lines, E.Text.CaretY, E.Text.CaretX), Length(Text));
  CaretByte := TEncoding.UTF8.GetByteCount(Copy(Text, 1, CaretChar));
  InBytes := TEncoding.UTF8.GetBytes(Text);
  {$ENDIF}

  if not RunWithInput(Format('"%s" %s --cursor=%d "--assume-filename=%s"', [Exe, StyleArg, CaretByte, AssumeName]),
    ExtractFilePath(Exe), InBytes, OutBytes, ErrBytes, ExitCode, 15000) then begin
    Error := 'clang-format could not be run or did not finish within 15 seconds: ' + Exe;
    Exit;
  end;
  ErrText := Trim({$IFDEF FPC}UTF8Encode(TEncoding.UTF8.GetString(ErrBytes)){$ELSE}TEncoding.UTF8.GetString(ErrBytes){$ENDIF});
  if ExitCode <> 0 then begin
    if ErrText = '' then
      ErrText := Format('exit code %d', [ExitCode]);
    if StyleFile <> '' then
      Error := 'clang-format failed (style from ' + StyleFile + '):' + sLineBreak + ErrText
    else
      Error := 'clang-format failed:' + sLineBreak + ErrText;
    Exit;
  end;

  // With --cursor, the first line is JSON: { "Cursor": N, "IncompleteFormat": false }
  Error := 'clang-format returned invalid or incomplete output. The buffer was not changed.';
  if (Length(OutBytes) = 0) or (MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS,
    PAnsiChar(@OutBytes[0]), Length(OutBytes), nil, 0) = 0) then Exit;
  {$IFDEF FPC}
  SetLength(Formatted, Length(OutBytes));
  if Length(OutBytes) > 0 then Move(OutBytes[0], Formatted[1], Length(OutBytes));
  {$ELSE}
  Formatted := TEncoding.UTF8.GetString(OutBytes);
  {$ENDIF}
  P := Pos(#10, Formatted);
  if (P = 0) or not StartsStr('{', TrimLeft(Formatted)) then begin
    Error := 'clang-format gave unexpected output; the buffer was not changed.';
    Exit;
  end;
  Header := Copy(Formatted, 1, P - 1);
  Delete(Formatted, 1, P);
  // A successful exit alone is not enough for Format on Save. A truncated
  // response must never turn a nonempty source file into a blank document.
  if ((Trim(Text) <> '') and (Trim(Formatted) = '')) or (Pos(#0, Formatted) <> 0) then Exit;
  try
    Json := TJSONObject.ParseJSONValue(Header);
    try
      if not (Json is TJSONObject) then Exit;
      {$IFDEF FPC}
      if TJSONObject(Json).Find('Cursor') is TJSONFloatNumber then Exit;
      {$ELSE}
      if not (TJSONObject(Json).GetValue('Cursor') is TJSONNumber) then Exit;
      {$ENDIF}
      if not (Json.TryGetValue<integer>('Cursor', NewByte)) then Exit;
    finally Json.Free end;
  except
    on E: Exception do Exit;
  end;
  // The cursor is relative to the first byte after the JSON line.
  {$IFNDEF FPC}P := TEncoding.UTF8.GetByteCount(Header) + 1;{$ENDIF}
  if (NewByte < 0) or (NewByte > Length(OutBytes) - P) then Exit;
  if (P + NewByte < Length(OutBytes)) and ((OutBytes[P + NewByte] and $C0) = $80) then Exit;
  Error := '';
  Result := True;
  if Formatted = Text then
    Exit; // already formatted

  TopLine := E.Text.TopLine;
  E.Text.BeginUpdate;
  try
    E.Text.SelectAll;
    E.Text.SelText := Formatted; // one undoable edit, unlike Lines.Text
  finally
    E.Text.EndUpdate;
  end;

  // Caret: byte offset in the formatted UTF-8 -> line/char
  {$IFDEF FPC}
  NewChar := EnsureRange(NewByte, 0, Length(Formatted));
  {$ELSE}
  OutBytes := TEncoding.UTF8.GetBytes(Formatted);
  NewByte := Max(0, Min(NewByte, Length(OutBytes)));
  NewChar := Length(TEncoding.UTF8.GetString(OutBytes, 0, NewByte));
  {$ENDIF}
  NewLine := 1;
  P := 0;
  I := 1;
  while I <= NewChar do begin
    if Formatted[I] = #10 then begin
      Inc(NewLine);
      P := I; // last line break
    end;
    Inc(I);
  end;
  {$IFDEF FPC}
  E.Text.LogicalCaretXY := Point(NewChar - P + 1, NewLine);
  {$ELSE}
  if NewLine = 1 then
    Caret.Char := NewChar + 1
  else
    Caret.Char := NewChar - P + 1;
  Caret.Line := NewLine;
  if (Caret.Char > 1) and (Caret.Line <= E.Text.Lines.Count) and
    (Caret.Char > Length(E.Text.Lines[Caret.Line - 1]) + 1) then
    Caret.Char := Length(E.Text.Lines[Caret.Line - 1]) + 1; // never inside the CR of a CRLF
  E.Text.CaretXY := Caret;
  {$ENDIF}
  E.Text.TopLine := TopLine;
end;

end.
