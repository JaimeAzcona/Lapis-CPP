# SPDX-License-Identifier: GPL-2.0-or-later
# Build-only instrumentation. Never patch the checked-out client or provider.
param([Parameter(Mandatory)][string]$Tree, [Parameter(Mandatory)][string]$OutDir, [switch]$Control)
$ErrorActionPreference = 'Stop'
$source = (Resolve-Path $Tree).Path
$out = (New-Item -ItemType Directory -Force $OutDir).FullName
$marker = "$out/.isolation-probe"
if (!(Test-Path $marker)) {
    if (Get-ChildItem -Force $out) { throw "Use an empty probe directory ($out)" }
    New-Item -ItemType File $marker | Out-Null
}
function Replace-Anchor([string]$anchor,[string]$replacement) {
    if ($script:unit.Split([string[]]@($anchor),[StringSplitOptions]::None).Length -ne 2) {
        throw "Recheck harness hooks after source changes ($anchor)"
    }
    $script:unit = $script:unit.Replace($anchor, $replacement)
}
$unit = [IO.File]::ReadAllText("$source/LspClient.pas")
Replace-Anchor 'fQueue: TLspOutbox;' 'fQueue: TLspOutbox; ProbeClient: TLspClient;'
Replace-Anchor 'TWriterThread(fWriter).fQueue := fOutQueue;' 'TWriterThread(fWriter).fQueue := fOutQueue; TWriterThread(fWriter).ProbeClient := Self;'
if ($Control) {
    # M7 has no Quiet accessor. Count outstanding writes including one inside WriteFile.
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
    Replace-Anchor 'Inc(Offset, Written);' 'Inc(Offset, Written); if Offset = DWORD(Length(Data)) then WireWritten(ProbeClient, Id, WireClock);'
    Replace-Anchor 'Result := fNextSideId;' 'Result := fNextSideId; WireQueued(Self, Result, Method, True);'
    Replace-Anchor 'Result := fNextId;' 'Result := fNextId; WireQueued(Self, Result, Method, False);'
}
[IO.File]::WriteAllText("$out/LspClient.pas", $unit)
$unit = [IO.File]::ReadAllText("$source/ClangdSupport.pas")
if ($unit.Contains('--limit-references')) { throw 'Reconcile harness reference limit with new provider arguments' }
Replace-Anchor '--limit-results=300' '--limit-results=300 --limit-references=0'
[IO.File]::WriteAllText("$out/ClangdSupport.pas", $unit)
