# Native process memory, paired on one structural fixture and fresh profiles.
param(
    [Parameter(Mandatory)][string]$OutputDir,
    [ValidateRange(1,5)][int]$Pairs = 1,
    [ValidateRange(1000,20000)][int]$Units = 4200,
    [ValidateRange(2000,30000)][int]$BuildMs = 7000,
    [string]$Exe,
    [switch]$DirectRebuild
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
if (!$Exe) { $Exe = Join-Path $root 'third_party\out\IDE-spider-audit\devcpp.exe' }
$Exe = (Resolve-Path -LiteralPath $Exe).Path
$output = [IO.Path]::GetFullPath($OutputDir)
if (Test-Path -LiteralPath $output) { throw "Use a fresh output directory: $output" }
[void][IO.Directory]::CreateDirectory($output)
Import-Module (Join-Path $root 'tests\ide\IdeDriver.psm1') -Force
Add-Type -Path (Join-Path $PSScriptRoot 'SpiderMemorySampler.cs')
$freq = [Diagnostics.Stopwatch]::Frequency

function New-Fixture([string]$Path) {
    $writer = [IO.StreamWriter]::new($Path)
    try {
        $writer.WriteLine("[Project]`r`nName=Spider memory`r`nUnitCount=$Units`r`nType=1")
        for ($i = 1; $i -le $Units; $i++) {
            $entry = if ($i -eq 1) { 'main.cpp' } else {
                'modules\u{0:00000}\src\parts\generated\schema\metadata\runtime\compat\platform\staging\objects\links\parents\units\member.txt' -f $i
            }
            $writer.WriteLine("`r`n[Unit$i]`r`nFileName=$entry`r`nCompile=1`r`nLink=1`r`nFolder=Generated")
        }
    } finally { $writer.Dispose() }
}

function Read-Trace([string]$Dir) {
    Get-Content -LiteralPath "$Dir\trace.csv" | ConvertFrom-Csv -Header qpc,event,a,b,c,d
}

function Click-Control([IntPtr]$Owner, [string]$Label) {
    $row = [LapisIde]::Children($Owner) | Where-Object {
        $parts = $_ -split '\|', 3
        $parts[2] -ceq $Label -and [LapisIde]::IsWindowVisible([IntPtr][long]$parts[0])
    } | Select-Object -First 1
    if (!$row) { throw "Control not found: $Label" }
    $control = [IntPtr][long]($row -split '\|')[0]
    if (![LapisIde]::PostMessage($control, 0xF5, [IntPtr]::Zero, [IntPtr]::Zero)) { throw "Could not click $Label" }
}

function Get-Peaks($Rows) {
    $fields = 'ide_private','ide_ws','ide_handles','ide_gdi','ide_user','tree_private','tree_ws','members'
    $peaks = @{}
    foreach ($field in $fields) {
        $peaks[$field] = ($Rows | ForEach-Object { [long]$_.$field } | Measure-Object -Maximum).Maximum
    }
    $peaks
}

function Measure-Condition([int]$Pair, [string]$Mode) {
    $dir = Join-Path $output ('{0:00}-{1}' -f $Pair, $Mode)
    [void][IO.Directory]::CreateDirectory("$dir\profile")
    Copy-Item -LiteralPath "$output\Large.dev" -Destination "$dir\Large.dev"
    [IO.File]::WriteAllText("$dir\main.cpp", 'int main() { return 0; }')
    [IO.File]::WriteAllLines("$dir\profile\devcpp.ini", @(
        '[Options]', 'UseClangd=0', 'UseCMake=0', '[Python]', 'UsePyright=0',
        '[Options.WindowState]', 'Left=40', 'Top=40', 'Right=1140', 'Bottom=750', 'ShowCmd=1', 'Flags=0'))
    $oldTrace = $env:LAPIS_SPIDER_MEMORY_TRACE
    $oldRebuild = $env:LAPIS_SPIDER_DIRECT_REBUILD
    $oldGitCeiling = $env:GIT_CEILING_DIRECTORIES
    try {
        $env:LAPIS_SPIDER_MEMORY_TRACE = "$dir\trace.csv"
        $env:LAPIS_SPIDER_DIRECT_REBUILD = if ($DirectRebuild) { '1' } else { '0' }
        $env:GIT_CEILING_DIRECTORIES = $output
        $args = '-c "' + $dir + '\profile" "' + $dir + '\Large.dev"'
        $sample = [SpiderMemorySampler]::new($Exe, $args, $dir, "$dir\samples.csv")
    } finally {
        $env:LAPIS_SPIDER_MEMORY_TRACE = $oldTrace
        $env:LAPIS_SPIDER_DIRECT_REBUILD = $oldRebuild
        $env:GIT_CEILING_DIRECTORIES = $oldGitCeiling
    }
    $marks = [ordered]@{}
    $p = $null
    try {
        # Keep the PowerShell discovery pipeline idle during compiler probes.
        Start-Sleep -Milliseconds 2500
        $p = [Diagnostics.Process]::GetProcessById($sample.Id)
        "$($p.Id)" | Set-Content -LiteralPath "$dir\pid.txt"
        $main = [IntPtr]::Zero
        $deadline = [Diagnostics.Stopwatch]::StartNew()
        do {
            if ($p.HasExited) { throw "IDE exited at startup ($($p.ExitCode))" }
            if (Test-Path -LiteralPath "$dir\trace.csv") {
                $ready = Read-Trace $dir | Where-Object event -eq 'form_ready' | Select-Object -First 1
                if ($ready) { $main = [IntPtr][long]$ready.a; break }
            }
            Start-Sleep -Milliseconds 50
        } while ($deadline.ElapsedMilliseconds -lt 45000)
        if ($main -eq [IntPtr]::Zero) { throw 'IDE did not report its native main form handle' }
        Start-Sleep -Milliseconds 750
        $marks.Open = [Diagnostics.Stopwatch]::GetTimestamp()
        if ($Mode -eq 'active') { Invoke-IdeMenu $main '^View > Spiderweb$' | Out-Null }
        Start-Sleep -Milliseconds $BuildMs
        $marks.Refresh = [Diagnostics.Stopwatch]::GetTimestamp()
        if ($Mode -eq 'active') { Click-Control $main 'Refresh' }
        Start-Sleep -Milliseconds $BuildMs
        $marks.CloseTab = [Diagnostics.Stopwatch]::GetTimestamp()
        if ($Mode -eq 'active') { Click-Control $main 'Close Spiderweb' }
        Start-Sleep -Milliseconds 5000
        $marks.Exit = [Diagnostics.Stopwatch]::GetTimestamp()
        if (![LapisIde]::PostMessage($main, 0x0010, [IntPtr]::Zero, [IntPtr]::Zero)) { throw 'Cannot close the native IDE window' }
        $code = $sample.WaitForExit(8000)
        if ($code -ne 0) { throw "IDE exited with code $code, PID $($p.Id)" }
        $jobPeak = $sample.Finish()
    } catch {
        if ($null -ne $p -and !$p.HasExited -and $p.CloseMainWindow()) {
            [void]$p.WaitForExit(8000)
        }
        throw
    } finally {
        $marks.GetEnumerator() | ForEach-Object { [pscustomobject]@{event=$_.Key; qpc=$_.Value} } |
            Export-Csv -LiteralPath "$dir\marks.csv" -NoTypeInformation
        if ($null -ne $p) { $p.Dispose() }
        $sample.Dispose()
    }

    $trace = @(Read-Trace $dir)
    $settled = @($trace | Where-Object event -eq 'settled_paint')
    $overlaps = @($trace | Where-Object { $_.event -eq 'stores' -and [long]$_.c -gt 0 })
    $render = ($trace | Where-Object event -eq 'canvas_bitmap_peak' | ForEach-Object { [long]$_.a } |
        Measure-Object -Maximum).Maximum
    if (!($trace | Where-Object event -eq 'shutdown_drained')) { throw "Missing shutdown marker in $dir" }
    if ($Mode -eq 'active' -and ($settled.Count -ne 2 -or !$render -or !$overlaps -or
        [long]$settled[0].b -lt 30MB -or [long]$settled[1].b -lt 30MB -or
        !($trace | Where-Object event -eq 'worker_reaped'))) { throw "Did not observe two large native paints and retirement in $dir" }
    if ($Mode -eq 'active' -and $DirectRebuild -and
        !($overlaps | Where-Object { [long]$_.c -ge 30MB -and [long]$_.d -ge 30MB })) {
        throw "Did not observe both large models alive together in $dir"
    }
    if ($Mode -eq 'no-tab' -and ($settled -or $render -or $overlaps)) { throw "Unexpected Spiderweb work in $dir" }
    if (Import-Csv -LiteralPath "$dir\members.csv" | Where-Object image -Match '^(clangd|node|pyright)(\.exe)?$') {
        throw "Unexpected language-server process in $dir"
    }

    $rows = @(Import-Csv -LiteralPath "$dir\samples.csv")
    $gap = 0L
    $graphGap = 0L
    for ($i = 1; $i -lt $rows.Count; $i++) {
        $interval = [long]$rows[$i].qpc - [long]$rows[$i-1].qpc
        $gap = [Math]::Max($gap, $interval)
        if ([long]$rows[$i].qpc -ge $marks.Open) { $graphGap = [Math]::Max($graphGap, $interval) }
    }
    $peaks = Get-Peaks $rows
    $peakRows = foreach ($phase in @(
        @{Name='launch'; Start=0; End=$marks.Open},
        @{Name='build'; Start=$marks.Open; End=$marks.Refresh},
        @{Name='refresh'; Start=$marks.Refresh; End=$marks.CloseTab},
        @{Name='teardown'; Start=$marks.CloseTab; End=$marks.Exit},
        @{Name='shutdown'; Start=$marks.Exit; End=[long]::MaxValue}
    )) {
        $phasePeaks = Get-Peaks @($rows | Where-Object { [long]$_.qpc -ge $phase.Start -and [long]$_.qpc -lt $phase.End })
        $phasePeaks.Phase = $phase.Name
        [pscustomobject]$phasePeaks
    }
    $peakRows | Export-Csv -LiteralPath "$dir\phase-peaks.csv" -NoTypeInformation
    $peaks.Pair = $Pair
    $peaks.Mode = $Mode
    $peaks.KernelJobPeakCommit = $jobPeak
    $peaks.MaxGapMs = [Math]::Round($gap * 1000.0 / $freq, 3)
    $peaks.GraphThroughExitMaxGapMs = [Math]::Round($graphGap * 1000.0 / $freq, 3)
    $peaks.Samples = $rows.Count
    $peaks.CanvasBitmapBytes = [long]$render
    $peaks.AccountedPeak = [long](($settled | ForEach-Object { [long]$_.c } | Measure-Object -Maximum).Maximum)
    [pscustomobject]$peaks
}

New-Fixture "$output\Large.dev"
"IDE SHA256 $((Get-FileHash -LiteralPath $Exe).Hash)"
"Fixture SHA256 $((Get-FileHash -LiteralPath "$output\Large.dev").Hash)"
"QPC frequency $freq"
$summary = foreach ($pair in 1..$Pairs) {
    $order = if ($pair % 2 -eq 1) { 'no-tab','active' } else { 'active','no-tab' }
    foreach ($mode in $order) { Measure-Condition $pair $mode }
}
$summary | Export-Csv -LiteralPath "$output\summary.csv" -NoTypeInformation
$summary | Format-List
if ($summary | Where-Object MaxGapMs -gt 20) { throw "A sampling interval exceeded 20 ms in $output" }
