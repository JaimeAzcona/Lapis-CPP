# SPDX-License-Identifier: GPL-2.0-or-later
# Build-only instrumentation. Never patch the checked-out client or provider.
# An anchor that is missing or found twice stops the build: read the changed code first.
param([Parameter(Mandatory)][string]$Tree, [Parameter(Mandatory)][string]$OutDir, [switch]$Control, [switch]$TickSteps)
$ErrorActionPreference = 'Stop'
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

$unit = [IO.File]::ReadAllText("$source/LspClient.pas")
if ($Control) {
    # M7 has no Quiet accessor. Count outstanding writes including one inside WriteFile.
    Replace-Anchor 'fQueue: TLspOutbox;' 'fQueue: TLspOutbox; ProbeClient: TLspClient;'
    Replace-Anchor 'TWriterThread(fWriter).fQueue := fOutQueue;' 'TWriterThread(fWriter).fQueue := fOutQueue; TWriterThread(fWriter).ProbeClient := Self;'
    Replace-Anchor 'constructor Create;' 'ProbePendingWrites: LongInt; function ProbeQuiet: Boolean; constructor Create;'
    Replace-Anchor 'constructor TLspClient.Create;' @"
function TLspClient.ProbeQuiet: Boolean;
begin Result := (fPending.Count = 0) and (InterlockedCompareExchange(ProbePendingWrites, 0, 0) = 0) end;
constructor TLspClient.Create;
"@
    Replace-Anchor 'fOutQueue.PushItem(Data);' 'InterlockedIncrement(ProbePendingWrites); fOutQueue.PushItem(Data);'
    Replace-Anchor 'Inc(Offset, Written);' 'Inc(Offset, Written); if Offset = DWORD(Length(Data)) then InterlockedDecrement(ProbeClient.ProbePendingWrites);'
} else {
    Replace-Anchor 'implementation' 'implementation uses IsolationPressure;'
    Replace-Anchor 'Framer.Feed(@Chunk[0], Got);' 'WireRead(fClient, @Chunk[0], Got, WireClock); Framer.Feed(@Chunk[0], Got);'
    # The writer sends a message in portions. This line follows the last one.
    Replace-Anchor 'if Assigned(LspProbe) then LspProbe(lsWritten, Id, Length(Data));' 'WireWritten(fClient, Id, WireClock); if Assigned(LspProbe) then LspProbe(lsWritten, Id, Length(Data));'
    Replace-Anchor 'Result := fNextSideId;' 'Result := fNextSideId; WireQueued(Self, Result, Method, True);'
    Replace-Anchor 'Result := fNextId;' 'Result := fNextId; WireQueued(Self, Result, Method, False);'
}
Save-Unit 'LspClient.pas'

# The run chooses the reference limit: 0 for complete lists, or the number of the product.
$unit = [IO.File]::ReadAllText("$source/ClangdSupport.pas")
$limit = "SysUtils.GetEnvironmentVariable('LAPIS_ISO_REFLIMIT')"
if ($Control) {
    if ($unit.Contains('--limit-references')) { throw 'M7 is expected to have no reference limit' }
    Replace-Anchor '--limit-results=300 ' "--limit-results=300 --limit-references=' + $limit + ' "
} else {
    Replace-Anchor "' --limit-references=' + IntToStr(ClangdReferenceLimit)" "' --limit-references=' + $limit"
}
Save-Unit 'ClangdSupport.pas'

if (!$Control) {
    # Memory runs keep the reply text of the graph until they let the decoder go on.
    $unit = [IO.File]::ReadAllText("$source/Lazarus/SpiderBroker.pas")
    Replace-Anchor 'uses fpjson, FpcJsonAccess,' 'uses IsolationPressure, fpjson, FpcJsonAccess,'
    Replace-Anchor 'Reply := TGraphReply.Create;' 'WireDecode; Reply := TGraphReply.Create;'
    if ($TickSteps) {
        Replace-Anchor 'uses IsolationPressure,' 'uses IsolationSteps, IsolationPressure,'
        Replace-Anchor '    Collect;' '    Collect; StepMark(1);'
        Replace-Anchor 'Work := Choose(Session, Why);' 'Work := Choose(Session, Why); StepMark(2);'
        Replace-Anchor 'if Work <> nil then Start(Work, Session);' 'if Work <> nil then Start(Work, Session); StepMark(3);'
    }
    Save-Unit 'SpiderBroker.pas'
}
