# Records one kernel scheduling trace beside the Spiderweb cadence runs.
# Run this elevated. It starts and stops the Windows kernel logger and nothing
# else: the IDE and the measurements run in a separate, unelevated process.
# It records process, thread and image names, context switches, thread wake-ups,
# interrupts, deferred calls, 1 ms processor samples, call stacks and processor
# power states for the whole machine. It records no file or registry activity,
# network traffic, window contents or keystrokes. It changes no setting.
param(
    [Parameter(Mandatory)][string]$OutputDir,
    # The trace stops at the stop file or after this time, whichever is first.
    [ValidateRange(10,600)][int]$MaxSeconds = 480,
    [ValidateRange(256,8192)][int]$MaxFileMB = 4096
)
$ErrorActionPreference = 'Stop'
$xperf = 'C:\Program Files (x86)\Windows Kits\10\Windows Performance Toolkit\xperf.exe'
$dir = [IO.Path]::GetFullPath($OutputDir)
if (Test-Path -LiteralPath $dir) { throw "Use a fresh output directory: $dir" }
$signature = Get-AuthenticodeSignature -LiteralPath $xperf
if ($signature.Status -ne 'Valid' -or $signature.SignerCertificate.Subject -notmatch 'O=Microsoft Corporation') {
    throw "xperf.exe is not signed by Microsoft"
}
[void][IO.Directory]::CreateDirectory($dir)
$log = "$dir\trace.log"

function Invoke-Xperf([string[]]$Arguments) {
    # Native errors go to the log. A stderr line must not end the script early.
    $ErrorActionPreference = 'Continue'
    & $xperf @Arguments 2>&1 | ForEach-Object { "$_" } | Add-Content -LiteralPath $log
    if ($LASTEXITCODE -ne 0) { throw "xperf $($Arguments[0]) failed with $LASTEXITCODE" }
}

# Brackets a named mark with QPC, so the trace lines up with the samples.
function Add-Mark([string]$Name) {
    $before = [Diagnostics.Stopwatch]::GetTimestamp()
    Invoke-Xperf @('-m', $Name)
    "$Name,$before,$([Diagnostics.Stopwatch]::GetTimestamp())" | Add-Content -LiteralPath "$dir\marks.csv"
}

$started = $false
try {
    # Fails if another tool owns the kernel logger. That session is left alone.
    $flags = 'PROC_THREAD+LOADER+CSWITCH+DISPATCHER+DPC+INTERRUPT+POWER'
    $limits = '-BufferSize', '1024', '-MinBuffers', '256', '-MaxBuffers', '1024',
        '-MaxFile', "$MaxFileMB", '-FileMode', 'Sequential', '-f', "$dir\kernel.etl"
    try {
        Invoke-Xperf (@('-on', "$flags+PROFILE", '-stackwalk', 'CSwitch+ReadyThread+Profile') + $limits)
    } catch {
        # Some systems refuse processor sampling. The scheduling events still answer
        # which thread or interrupt held each processor.
        'Retrying without processor samples' | Add-Content -LiteralPath $log
        Invoke-Xperf (@('-on', $flags, '-stackwalk', 'CSwitch+ReadyThread') + $limits)
    }
    $started = $true
    foreach ($i in 1..5) { Add-Mark "start$i" }
    [void](New-Item -ItemType File -Path "$dir\ready")
    $clock = [Diagnostics.Stopwatch]::StartNew()
    while ($clock.Elapsed.TotalSeconds -lt $MaxSeconds -and !(Test-Path -LiteralPath "$dir\stop")) {
        Start-Sleep -Milliseconds 250
    }
    foreach ($i in 1..5) { Add-Mark "end$i" }
    "traced seconds=$([int]$clock.Elapsed.TotalSeconds)" | Add-Content -LiteralPath $log
} catch {
    "$_" | Add-Content -LiteralPath $log
    throw
} finally {
    if ($started) { Invoke-Xperf @('-d', "$dir\trace.etl") }
    [void](New-Item -ItemType File -Path "$dir\done" -Force)
}
