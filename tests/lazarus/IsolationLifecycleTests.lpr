// SPDX-License-Identifier: GPL-2.0-or-later
program IsolationLifecycleTests;
{$mode delphi}{$H+}
uses Windows, SysUtils, Classes, fpjson, jsonparser, IsolationLifecycle;

var G: TGUID; Path: String; SI: TStartupInfo; PI: TProcessInformation;
  Code: DWORD; Lines: TStringList; J: TJSONData; I, A, B: Integer;
  First, Other, Again, Unknown, Visible, Missing, Withdrawn, Rejected: Integer;
  Bytes: TBytes; Body, Frame: RawByteString; RawUri: String;

procedure Check(Ok: Boolean; const What: String);
begin if not Ok then raise Exception.Create('FAIL ' + What) end;

begin
  Check(LifeUriKey('file:///C:/Work/a%20b.py') = LifeUriKey('file:///c%3A/Work/a%20b.py'), 'drive and escapes');
  Check(LifeUriKey('file:///c%3a/Work/%C3%A9.py') = 'file:///C:/Work/%C3%A9.py', 'UTF-8');
  RawUri := 'file:///C:/Work/'; SetLength(RawUri, Length(RawUri)+2);
  RawUri[Length(RawUri)-1] := AnsiChar($C3); RawUri[Length(RawUri)] := AnsiChar($A9);
  Check(LifeUriKey(RawUri) = 'file:///C:/Work/%C3%A9', 'literal UTF-8');
  Check(LifeUriKey('file:///C:/Work/A.py') <> LifeUriKey('file:///C:/Work/a.py'), 'path case');
  Check(LifeUriKey('file:///C:/Work/%2Fbad') = '', 'encoded separator');
  Check(LifeUriKey('file:///C:/Work/%5Cbad') = '', 'encoded backslash');
  Check(LifeUriKey('file:///C:/Work/%2e%2e/a') = '', 'dot segment');
  Check(LifeUriKey('file:///C:/Work/%FF') = '', 'invalid UTF-8');
  Check(LifeUriKey('file:///C:/Work/%zz') = '', 'invalid escape');
  Check(LifeUriKey('file://server/share/a') = '', 'nonlocal authority');
  Check(LifeUriKey('file:///C:/Work/a?x') = '', 'query');
  if ParamStr(1) <> '--child' then begin
    CreateGUID(G); Path := IncludeTrailingPathDelimiter(GetTempDir(False)) + GUIDToString(G) + '.jsonl';
    SetEnvironmentVariable('LAPIS_LIFECYCLE_TRACE', PChar(Path));
    FillChar(SI, SizeOf(SI), 0); SI.cb := SizeOf(SI); FillChar(PI, SizeOf(PI), 0);
    Check(CreateProcess(nil, PChar('"' + ParamStr(0) + '" --child'), nil, nil, False,
      CREATE_NO_WINDOW, nil, nil, SI, PI), 'start child');
    WaitForSingleObject(PI.hProcess, INFINITE); GetExitCodeProcess(PI.hProcess, Code);
    CloseHandle(PI.hThread); CloseHandle(PI.hProcess);
    try
      Check(Code = 0, 'child'); Lines := TStringList.Create;
      try
        Lines.LoadFromFile(Path); First := 0; Other := 0; Again := 0; Unknown := 0; Visible := 0; Missing := 0;
        Withdrawn := 0; Rejected := 0;
        for I := 0 to Lines.Count-1 do begin
          J := GetJSON(Lines[I], True);
          try
            if not (J is TJSONObject) then Continue;
            A := TJSONObject(J).Get('connection', 0); B := TJSONObject(J).Get('request', 0);
            if TJSONObject(J).Get('event', '') = 'queued' then begin
              if (A = 1) and (TJSONObject(J).Get('id', 0) = 7) then First := B;
              if (A = 2) and (TJSONObject(J).Get('id', 0) = 7) then Other := B;
              if (A = 1) and (TJSONObject(J).Get('id', 0) = 8) then Again := B;
            end;
            if (TJSONObject(J).Get('event', '') = 'last') and (B = 0) then Inc(Unknown);
            if TJSONObject(J).Get('event', '') = 'visible' then Inc(Visible);
            if TJSONObject(J).Get('event', '') = 'visible_unknown' then Inc(Missing);
            if TJSONObject(J).Get('event', '') = 'unsent' then begin
              Check((A = 2) and (B > 0) and (TJSONObject(J).Get('kind', '') = 'graph'), 'scoped unsent');
              if TJSONObject(J).Get('reason', '') = 'withdrawn' then begin
                Check(B = Other, 'withdrawn identity'); Inc(Withdrawn)
              end;
              if TJSONObject(J).Get('reason', '') = 'queue_rejected' then Inc(Rejected);
            end;
          finally J.Free end;
        end;
        Check((First > 0) and (Other > 0) and (First <> Other) and (Again > 0), 'scoped tokens');
        Check(Unknown > 0, 'reused id remains unknown');
        Check((Visible = 1) and (Missing = 1), 'armed visible outcomes');
        Check((Withdrawn = 1) and (Rejected = 1), 'proven unsent reasons');
      finally Lines.Free end;
    finally if FileExists(Path) then DeleteFile(Path) end;
    WriteLn('PASS lifecycle identity and visibility'); Exit;
  end;
  LifeOpen(@A); LifeOpen(@B);
  LifeQueue(@A, 7, 'textDocument/definition', False);
  LifeQueue(@B, 7, 'textDocument/definition', True);
  LifeUnsent(@B, 7, 'withdrawn');
  LifeQueue(@B, 9, 'textDocument/definition', True);
  LifeUnsent(@B, 9, 'queue_rejected');
  LifeArmVisible(@A, 'textDocument/definition');
  LifeQueue(@A, 8, 'textDocument/definition', False);
  Body := '{"jsonrpc":"2.0","id":8,"result":null}';
  Frame := 'Content-Length: ' + RawByteString(IntToStr(Length(Body))) + #13#10#13#10 + Body;
  SetLength(Bytes, Length(Frame)); Move(Frame[1], Bytes[0], Length(Frame));
  LifeRead(@A, @Bytes[0], 5, 100); LifeRead(@A, @Bytes[5], Length(Bytes)-5, 110);
  LifeStage(@A, 8, 'delivered'); LifeVisible(@A, 'textDocument/definition');
  LifeQueue(@A, 8, 'textDocument/definition', False);
  LifeRead(@A, @Bytes[0], Length(Bytes), 120);
  LifeArmVisible(@A, 'textDocument/definition'); LifeVisible(@A, 'textDocument/definition');
  LifeClose(@A); LifeClose(@B); LifeFlush;
end.
