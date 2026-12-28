# SPDX-License-Identifier: GPL-2.0-or-later
# Build-only instrumentation. Never patch the checked-out client or provider.
# An anchor that is missing or found twice stops the build: read the changed code first.
param([Parameter(Mandatory)][string]$Tree, [Parameter(Mandatory)][string]$OutDir, [switch]$Control, [switch]$TickSteps)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot/ClientWorkHooks.ps1"
$source = (Resolve-Path $Tree).Path
$out = (New-Item -ItemType Directory -Force $OutDir).FullName
$marker = "$out/.isolation-probe"
if (!(Test-Path $marker)) {
    if (Get-ChildItem -Force $out) { throw "Use an empty probe directory ($out)" }
    New-Item -ItemType File $marker | Out-Null
}
function Replace-Anchor([string]$anchor, [string]$replacement) {
    $count = [regex]::Matches($script:unit, [regex]::Escape($anchor)).Count
    if ($count -ne 1) { throw "Recheck harness hooks after source changes, found $count times: $anchor" }
    $script:unit = $script:unit.Replace($anchor, $replacement)
}
# Free Pascal reads a file with a BOM as another code page, so write none.
function Save-Unit([string]$name) { [IO.File]::WriteAllText("$out/$name", $script:unit, (New-Object Text.UTF8Encoding $false)) }

# Lines end alike in every checkout, so an anchor may span two of them.
function Read-Unit([string]$name) { [IO.File]::ReadAllText("$source/$name").Replace("`r`n", "`n") }

$unit = Read-Unit 'LspClient.pas'
Replace-Anchor 'implementation' 'implementation uses IsolationPressure, IsolationLifecycle, IsolationClientWork;'
# Both builds count the servers they start.
Replace-Anchor "LogMessage('start', {`$IFDEF FPC}UTF8Encode(Cmd){`$ELSE}Cmd{`$ENDIF});" "LogMessage('start', {`$IFDEF FPC}UTF8Encode(Cmd){`$ELSE}Cmd{`$ENDIF}); WireStarted(Exe);"
if ($Control) {
    # M7 has no Quiet accessor. Count outstanding writes including one inside WriteFile.
    Replace-Anchor 'fQueue: TLspOutbox;' 'fQueue: TLspOutbox; ProbeClient: TLspClient;'
    Replace-Anchor 'TWriterThread(fWriter).fQueue := fOutQueue;' 'TWriterThread(fWriter).fQueue := fOutQueue; TWriterThread(fWriter).ProbeClient := Self;'
    Replace-Anchor 'constructor Create;' 'ProbePendingWrites: LongInt; function ProbeQuiet: Boolean; constructor Create;'
    Replace-Anchor 'constructor TLspClient.Create;' ('function TLspClient.ProbeQuiet: Boolean; ' +
        'begin Result := (fPending.Count = 0) and (InterlockedCompareExchange(ProbePendingWrites, 0, 0) = 0) end; ' +
        'constructor TLspClient.Create;')
    Replace-Anchor 'fNextId := 1;' 'fNextId := 1; LifeOpen(Self);'
    Replace-Anchor 'FreeAndNil(fOutQueue);' 'LifeClose(Self); FreeAndNil(fOutQueue);'
    Replace-Anchor 'Result := fNextId;' 'WireBefore(Method); Result := fNextId; LifeQueue(Self, Result, Method, False);'
    Replace-Anchor 'fOnNotification(Method, Params);' 'LifeNotification(Self, Method, Params, ''diagnostic_dispatched''); fOnNotification(Method, Params);'
    Replace-Anchor 'if fPending.TryGetValue(Id, Handler) then begin' 'if fPending.TryGetValue(Id, Handler) then begin LifeStage(Self, Id, ''dispatched'');'
    Replace-Anchor 'Handler(Res, '''');' 'Handler(Res, ''''); LifeStage(Self, Id, ''delivered'');'
    Replace-Anchor 'Handler(nil, ErrText);' 'Handler(nil, ErrText); LifeStage(Self, Id, ''delivered'');'
    Replace-Anchor 'fOutQueue.PushItem(Data);' 'InterlockedIncrement(ProbePendingWrites); fOutQueue.PushItem(Data);'
    Replace-Anchor 'Inc(Offset, Written);' 'Inc(Offset, Written); if Offset = DWORD(Length(Data)) then begin InterlockedDecrement(ProbeClient.ProbePendingWrites); LifeWrite(ProbeClient, 0, Data) end;'
    Replace-Anchor 'I := Length(Buf);' 'LifeRead(fClient, @Chunk[0], Got, WireClock); I := Length(Buf);'
} else {
    Replace-Anchor 'fNextId := 1;' 'fNextId := 1; LifeOpen(Self);'
    Replace-Anchor 'FreeAndNil(fOutQueue);' 'LifeClose(Self); FreeAndNil(fOutQueue);'
    Replace-Anchor 'Framer.Feed(@Chunk[0], Got);' 'LifeRead(fClient, @Chunk[0], Got, WireClock); WireRead(fClient, @Chunk[0], Got, WireClock); Framer.Feed(@Chunk[0], Got);'
    # The writer sends a message in portions. This line follows the last one.
    Replace-Anchor 'if Assigned(LspProbe) then LspProbe(lsWritten, Id, Length(Data));' 'LifeWrite(fClient, Id, Data); WireWritten(fClient, Id, WireClock); WireNotificationWritten(fClient, Id, Data); if Assigned(LspProbe) then LspProbe(lsWritten, Id, Length(Data));'
    # Before the graph's requests are preempted.
    Replace-Anchor "NoteLspActivity;`n  PreemptSide;`n  {`$ENDIF}`n  Result := fNextId;" "WireBefore(Method); NoteLspActivity;`n  PreemptSide;`n  {`$ENDIF}`n  Result := fNextId;"
    Replace-Anchor 'Result := fNextSideId;' 'Result := fNextSideId; LifeQueue(Self, Result, Method, True); WireQueued(Self, Result, Method, True);'
    Replace-Anchor "if not Queued then begin`n      Settle(Result);" "if not Queued then begin`n      LifeUnsent(Self, Result, 'queue_rejected'); Settle(Result);"
    Replace-Anchor "Result := fOutQueue.Withdraw(RequestId);`n  if Result then begin" "Result := fOutQueue.Withdraw(RequestId);`n  if Result then begin LifeUnsent(Self, RequestId, 'withdrawn');"
    Replace-Anchor 'Result := fNextId;' 'Result := fNextId; LifeQueue(Self, Result, Method, False); WireQueued(Self, Result, Method, False);'
    Replace-Anchor 'Kind := Addressee(Item.Value, Id);' 'Kind := Addressee(Item.Value, Id); if Kind = paReply then LifeStage(TReaderThread(fReader).fClient, Id, ''decoded'');'
    Replace-Anchor 'fOnNotification(Method, Params);' 'LifeNotification(Self, Method, Params, ''diagnostic_dispatched''); fOnNotification(Method, Params);'
    Replace-Anchor 'if fPending.TryGetValue(Id, Handler) then begin' 'if fPending.TryGetValue(Id, Handler) then begin LifeStage(Self, Id, ''dispatched'');'
    Replace-Anchor 'Handler(Res, '''');' 'Handler(Res, ''''); LifeStage(Self, Id, ''delivered'');'
    Replace-Anchor 'Handler(nil, ErrText);' 'Handler(nil, ErrText); LifeStage(Self, Id, ''delivered'');'
}
Replace-Anchor "if Assigned(Params) then`n    Msg.AddPair('params', Params);`n  Inc(fNextId);" "if Assigned(Params) then`n    Msg.AddPair('params', Params);`n  LifeContext(Self, Result, Params);`n  Inc(fNextId);"
Wrap-ClientWork 'TLspClient.Send' 2
Wrap-ClientWork 'TLspClient.Request' 2
Wrap-ClientWork 'TLspClient.Notify' 2
Wrap-ClientWork 'TLspClient.DispatchMessage' 3 $true
if (!$Control) {
    Wrap-ClientWork 'TLspClient.SideRequest' 2
    Wrap-ClientWork 'TLspClient.SendWaiting' 2
}
Save-Unit 'LspClient.pas'

# The run chooses the reference limit: 0 for complete lists, or the number of the product.
$unit = Read-Unit 'ClangdSupport.pas'
$limit = "SysUtils.GetEnvironmentVariable('LAPIS_ISO_REFLIMIT')"
if ($Control) {
    if ($unit.Contains('--limit-references')) { throw 'M7 is expected to have no reference limit' }
    Replace-Anchor '--limit-results=300 ' "--limit-results=300 --limit-references=' + $limit + ' "
} else {
    Replace-Anchor "' --limit-references=' + IntToStr(ClangdReferenceLimit)" "' --limit-references=' + $limit"
}
Save-Unit 'ClangdSupport.pas'

    # Observe accepted publications and the editor's actual painted underline.
    $unit = Read-Unit 'LspSession.pas'
    Replace-Anchor 'uses Windows, StrUtils' 'uses IsolationLifecycle, IsolationClientWork, Windows, StrUtils'
    Replace-Anchor 'fDiags.AddOrSetValue(K, List.ToArray);' 'fDiags.AddOrSetValue(K, List.ToArray); LifeAccepted(fClient, Uri, Params);'
    Wrap-ClientWork 'TLspSession.HandleNotification' 4 $true
    Save-Unit 'LspSession.pas'
    $unit = Read-Unit 'Lazarus/LclLanguage.pas'
    if ($Control) {
        Replace-Anchor 'uses StrUtils, Math, FpcFiles,' 'uses IsolationLifecycle, LspClient, StrUtils, Math, FpcFiles,'
    } else {
        Replace-Anchor 'uses StrUtils, Math, FpcFiles,' 'uses IsolationLifecycle, StrUtils, Math, FpcFiles,'
    }
    Replace-Anchor 'constructor TLanguageActions.Create' "type TLifeSession = class(TLspSession);`nconstructor TLanguageActions.Create"
    Replace-Anchor 'until (X >= B.X) or (X > E.Text.Width);' 'until (X >= B.X) or (X > E.Text.Width); if (A.X < E.Text.ClientWidth) and (B.X > 0) and (Y >= 0) and (Y < E.Text.ClientHeight) then LifeDiagnosticPaint(TLifeSession(Server).Client, PathToUri(E.FileName), D.Message, Server.DocumentVersion(E.FileName), D.StartLine, D.StartChar, D.EndLine, D.EndChar);'
    Save-Unit 'LclLanguage.pas'
if (!$Control) {
    # Memory runs keep the reply text of the graph until they let the decoder go on.
    $unit = Read-Unit 'Lazarus/SpiderBroker.pas'
    Replace-Anchor 'uses fpjson, FpcJsonAccess, LspDocuments;' 'uses IsolationPressure, IsolationLifecycle, IsolationClientWork, fpjson, FpcJsonAccess, LspDocuments; type TLifeSession = class(TLspSession);'
    Replace-Anchor 'Reply := TGraphReply.Create;' 'WireDecode; Reply := TGraphReply.Create;'
    Replace-Anchor 'Inc(FStats.Started);' 'Inc(FStats.Started); WireGraphStarted(Work.Ticket);'
    Replace-Anchor 'Work.Id := Session.SideRequest(Work.Intent.Method, Work.Intent.Params);' 'Work.Id := Session.SideRequest(Work.Intent.Method, Work.Intent.Params); LifeBindLane(TLifeSession(Session).Client, Work.Lane, Work.Id);'
    Replace-Anchor 'Job.Lane.Decoded(Job.Id, Reply);' 'LifeLaneStage(Job.Lane, Job.Id, ''decoded''); Job.Lane.Decoded(Job.Id, Reply);'
    Replace-Anchor 'if Assigned(Work.Intent.Receiver) then Work.Intent.Receiver(Work.Ticket, Outcome, Reply);' 'LifeLaneStage(Work.Lane, Work.Id, ''delivered''); ClientWorkEnter(5, True); try if Assigned(Work.Intent.Receiver) then Work.Intent.Receiver(Work.Ticket, Outcome, Reply); finally ClientWorkLeave end;'
    if ($TickSteps) {
        Replace-Anchor 'uses IsolationPressure,' 'uses IsolationSteps, IsolationPressure,'
        Replace-Anchor '    Collect;' '    Collect; StepMark(1);'
        Replace-Anchor 'Work.Lane.Poll(Work.Id, State, Reply) then begin' 'TimedPoll(Work.Lane, Work.Id, State, Reply) then begin'
        Replace-Anchor '    if not Finish(Work, Outcome, Reply) then Exit(False);' '    PartBegin(1); if not Finish(Work, Outcome, Reply) then Exit(False); PartEnd(1);'
        Replace-Anchor '// Ends whatever can end now. False if the broker is gone.' "function TimedPoll(Lane: TGraphLane; Id: Integer; out State: TLaneState; out Reply: TGraphReply): Boolean;`nbegin`n  PartBegin(0);`n  Result := Lane.Poll(Id, State, Reply);`n  PartEnd(0);`nend;`n"
        Replace-Anchor 'Work := Choose(Session, Why);' 'Work := Choose(Session, Why); StepMark(2);'
        Replace-Anchor 'if Work <> nil then Start(Work, Session);' 'if Work <> nil then Start(Work, Session); StepMark(3);'
    }
    Wrap-ClientWork 'TGraphBroker.Tick' 0
    Wrap-ClientWork 'TGraphBroker.Submit' 1
    Wrap-ClientWork 'TGraphBroker.SubmitDeep' 1
    Wrap-ClientWork 'TGraphBroker.SubmitFor' 1 $true
    Wrap-ClientWork 'TGraphBroker.Finish' 5
    Wrap-ClientWork 'TGraphBroker.Start' 5
    Wrap-ClientWork 'TGraphBroker.BeginBatch' 1
    Wrap-ClientWork 'TGraphBroker.Cancel' 1
    Wrap-ClientWork 'TGraphBroker.CancelAll' 1
    Wrap-ClientWork 'TGraphBroker.NoteInput' 1
    Wrap-ClientWork 'TGraphBroker.InterruptDeep' 1
    Save-Unit 'SpiderBroker.pas'
}
