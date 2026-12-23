# Native process memory, paired on one structural fixture and fresh profiles.
param(
    [Parameter(Mandatory)][string]$OutputDir,
    [ValidateRange(1,5)][int]$Pairs = 1,
    [ValidateRange(50,20000)][int]$Units = 4200,
    # The stress fixture must fill most of a store; size sweeps pass 0.
    [ValidateRange(0,40MB)][long]$MinStoreBytes = 30MB,
    [ValidateRange(2000,30000)][int]$BuildMs = 7000,
    [string]$Exe,
    [string]$FixtureDir,
    [switch]$DirectRebuild,
    [switch]$Cleanup,
    # Priority class of this measuring process. At Normal, other processes preempt
    # the sampler for over 20 ms while a High thread still runs on time.
    [ValidateSet('Normal','High')][string]$SamplerPriority = 'High',
    # A compiled DisplayProbe.cs. Records matched witness threads and IDE UI latency.
    [string]$Witness,
    # What the no-tab control does at each scripted step. Commands posts a theme
    # switch where the active run posts its graph command, after the same script
    # work. Idle posts nothing, as in the M8.2 runs up to 74a7d6b.
    [ValidateSet('Commands','Idle')][string]$ControlWork = 'Commands',
    # Keeps the processors out of idle states with idle-priority threads (needs
    # -Witness). Wake-up delays from idle otherwise stall the sampler and
    # unrelated processes alike for 20 to 75 ms. The 20 ms limit is unchanged.
    [switch]$KeepAwake
)
$ErrorActionPreference = 'Stop'
if ($Cleanup -and $DirectRebuild) { throw 'Use ordinary Open and Close for cleanup cycles' }
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
if (!$Exe) { $Exe = Join-Path $root 'third_party\out\IDE-spider-audit\devcpp.exe' }
$Exe = (Resolve-Path -LiteralPath $Exe).Path
$output = [IO.Path]::GetFullPath($OutputDir)
if (Test-Path -LiteralPath $output) { throw "Use a fresh output directory: $output" }
[void][IO.Directory]::CreateDirectory($output)
Import-Module (Join-Path $root 'tests\ide\IdeDriver.psm1') -Force
Add-Type -Path (Join-Path $PSScriptRoot 'SpiderMemorySampler.cs')
$freq = [Diagnostics.Stopwatch]::Frequency
# Children of a High process still start at Normal, so the IDE is unaffected.
[Diagnostics.Process]::GetCurrentProcess().PriorityClass = $SamplerPriority
if ($KeepAwake -and !$Witness) { throw 'KeepAwake needs -Witness' }
if ($Witness) { $Witness = (Resolve-Path -LiteralPath $Witness).Path }

function New-Fixture([string]$Directory) {
    [void][IO.Directory]::CreateDirectory($Directory)
    $writer = [IO.StreamWriter]::new((Join-Path $Directory 'Large.dev'))
    try {
        $writer.WriteLine("[Project]`r`nName=Spider memory`r`nUnitCount=$Units`r`nType=1")
        for ($i = 1; $i -le $Units; $i++) {
            $entry = if ($i -eq 1) { 'main.cpp' } else {
                'modules\u{0:00000}\src\parts\generated\schema\metadata\runtime\compat\platform\staging\objects\links\parents\units\member.txt' -f $i
            }
            $member = Join-Path $Directory $entry
            [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($member))
            $content = if ($i -eq 1) { 'int main() { return 0; }' } else { "Recorded fixture member $i" }
            [IO.File]::WriteAllText($member, $content)
            $writer.WriteLine("`r`n[Unit$i]`r`nFileName=$entry`r`nCompile=1`r`nLink=1`r`nFolder=Generated")
        }
    } finally { $writer.Dispose() }
}

function Read-Trace([string]$Dir) {
    Get-Content -LiteralPath "$Dir\trace.csv" | ConvertFrom-Csv -Header qpc,event,a,b,c,d
}

# One scripted step. Both modes enumerate the same menus or child windows in full,
# then post one message, so this process and the IDE get a command in either mode.
# The control's theme switch restyles and repaints the window without a graph.
function Send-Step([IntPtr]$Main, [string]$Mode, [string]$Step, [bool]$Dark) {
    if ($Mode -eq 'no-tab' -and $ControlWork -eq 'Idle') { return }
    $target = $Main; $message = 0x0111; $id = 0
    $theme = if ($Dark) { 'View > Lapis++ Dark' } else { 'View > Lapis++ Light' }
    if ($Step -eq 'Spiderweb') {
        $script:menu = @{}
        foreach ($item in Get-IdeMenuItems $Main) {
            $at = $item.LastIndexOf('=')
            $script:menu[$item.Substring(0, $at)] = [int]$item.Substring($at + 1)
        }
    } else {
        $button = [IntPtr]::Zero
        foreach ($row in [LapisIde]::Children($Main)) {
            $parts = $row -split '\|', 3
            if ($parts[2] -ceq $Step -and [LapisIde]::IsWindowVisible([IntPtr][long]$parts[0])) {
                $button = [IntPtr][long]$parts[0]
            }
        }
    }
    if ($Mode -eq 'no-tab') { $id = $script:menu[$theme] }
    elseif ($Step -eq 'Spiderweb') { $id = $script:menu['View > Spiderweb'] }
    else { $target = $button; $message = 0xF5 }
    if ($target -eq [IntPtr]::Zero -or ($message -eq 0x0111 -and !$id)) { throw "Command not found: $Mode $Step" }
    if (![LapisIde]::PostMessage($target, $message, [IntPtr]$id, [IntPtr]::Zero)) { throw "Could not post $Mode $Step" }
}

function Get-Peaks($Rows) {
    $fields = 'ide_private','ide_ws','ide_handles','ide_gdi','ide_user','tree_private','tree_ws','members'
    $peaks = @{}
    foreach ($field in $fields) {
        $peaks[$field] = ($Rows | ForEach-Object { [long]$_.$field } | Measure-Object -Maximum).Maximum
    }
    $peaks
}

function Assert-Phases($Trace, $Marks, [string]$Mode, [string]$Dir) {
    $ready = @($Trace | Where-Object event -eq 'form_ready')
    $drained = @($Trace | Where-Object event -eq 'shutdown_drained')
    if ($ready.Count -ne 1 -or [long]$ready[0].qpc -ge $Marks.Open -or
        $drained.Count -ne 1 -or [long]$drained[0].qpc -lt $Marks.Exit) {
        throw "Native startup or shutdown marker missing or out of order in $Dir"
    }
    if ($Mode -eq 'no-tab') {
        if ($Trace.Count -ne 2) { throw "Unexpected Spiderweb events in $Dir" }
        return
    }

    $settled = @($Trace | Where-Object event -eq 'settled_paint')
    if ($settled.Count -ne 2 -or [long]$settled[1].a -le [long]$settled[0].a) {
        throw "Expected two distinct settled epochs in $Dir"
    }
    $phases = @(
        @{Start=$Marks.Open; End=$Marks.Refresh; Paint=$settled[0]; Preview=$true},
        @{Start=$Marks.Refresh; End=$Marks.CloseTab; Paint=$settled[1]; Preview=(!$DirectRebuild)}
    )
    foreach ($phase in $phases) {
        $paintAt = [long]$phase.Paint.qpc
        if ($paintAt -lt $phase.Start -or $paintAt -ge $phase.End -or [long]$phase.Paint.b -lt $MinStoreBytes) {
            throw "Settled paint is outside its phase or its store is too small in $Dir"
        }
        $work = @($Trace | Where-Object {
            $_.event -in @('build','stores') -and $_.a -eq $phase.Paint.a -and
                [long]$_.qpc -ge $phase.Start -and [long]$_.qpc -le $paintAt
        } | Sort-Object { [long]$_.qpc })
        $expected = if ($phase.Preview) { 'build:1 stores:1 build:0 stores:0' } else { 'build:0 stores:0' }
        $actual = ($work | ForEach-Object { "$($_.event):$($_.b)" }) -join ' '
        $fullBuild = $work | Where-Object { $_.event -eq 'build' -and $_.b -eq '0' }
        if ($actual -ne $expected -or [long]$fullBuild.d -lt $Units -or $work[-1].d -ne $phase.Paint.b) {
            throw "Missing or out-of-order construction events ($actual) in $Dir"
        }
    }

    $replacement = @($Trace | Where-Object { $_.event -eq 'stores' -and $_.a -eq $settled[1].a })
    $overlap = $replacement[0]
    if ($overlap.c -ne $settled[0].b -or
        ($DirectRebuild -and [long]$overlap.d -lt 30MB) -or
        (!$DirectRebuild -and ([long]$overlap.d -ge 30MB -or $replacement[1].c -ne $overlap.d))) {
        throw "Refresh did not exhibit the intended old/new store overlap in $Dir"
    }
    $detach = @($Trace | Where-Object event -eq 'tab_detaching')
    $reap = @($Trace | Where-Object event -eq 'worker_reaped')
    if ($detach.Count -ne 1 -or $reap.Count -ne 1 -or [long]$detach[0].qpc -lt $Marks.CloseTab -or
        [long]$reap[0].qpc -lt [long]$detach[0].qpc -or [long]$reap[0].qpc -ge $Marks.Exit) {
        throw "Native tab close or worker reap was not observed before IDE exit in $Dir"
    }
}

function Request-Resources([IntPtr]$Main, [int]$Stage, [int]$Cycle) {
    if (![LapisIde]::PostMessage($Main, 0x8532, [IntPtr]$Stage, [IntPtr]$Cycle)) {
        throw 'Could not request a native resource snapshot'
    }
}

function Invoke-CleanupCycles([IntPtr]$Main, [string]$Mode, $Marks) {
    Request-Resources $Main 0 0
    for ($cycle=1; $cycle -le 20; $cycle++) {
        $Marks["Open$cycle"] = [Diagnostics.Stopwatch]::GetTimestamp()
        Send-Step $Main $Mode 'Spiderweb' $true
        Start-Sleep -Milliseconds 1500
        $Marks["Close$cycle"] = [Diagnostics.Stopwatch]::GetTimestamp()
        Send-Step $Main $Mode 'Close Spiderweb' $false
        Start-Sleep -Milliseconds 1250
        Request-Resources $Main 1 $cycle
    }
    foreach ($seconds in 5,60) {
        $elapsed = ([Diagnostics.Stopwatch]::GetTimestamp() - $Marks.Close20) * 1000.0 / $freq
        Start-Sleep -Milliseconds ([int][Math]::Max(0, [Math]::Ceiling($seconds*1000 - $elapsed)))
        Request-Resources $Main $seconds 20
    }
}

function Write-CleanupResults($Trace, $Marks, $Rows, [string]$Mode, [string]$Dir) {
    $snapshots = @($Trace | Where-Object event -eq 'cleanup_resources')
    if ($snapshots.Count -ne 23 -or $snapshots[0].a -ne '0' -or
        $snapshots[21].a -ne '5' -or $snapshots[22].a -ne '60') {
        throw "Missing cleanup snapshots in $Dir"
    }
    $paint = @($Trace | Where-Object event -eq 'settled_paint')
    $detach = @($Trace | Where-Object event -eq 'tab_detaching')
    $reap = @($Trace | Where-Object event -eq 'worker_reaped')
    if ($Mode -eq 'active' -and ($paint.Count -ne 20 -or $detach.Count -ne 20 -or $reap.Count -ne 20)) {
        throw "Cleanup did not settle, detach and reap each of the 20 tabs in $Dir"
    }
    if ($Mode -eq 'no-tab' -and ($paint -or $detach -or $reap)) { throw "Unexpected graph work in $Dir" }
    for ($cycle=1; $cycle -le 20; $cycle++) {
        $snap = $snapshots[$cycle]
        $close = $Marks["Close$cycle"]
        if ($snap.a -ne '1' -or [int]$snap.b -ne $cycle -or [long]$snap.qpc -lt $close) {
            throw "Missing post-close snapshot for cycle $cycle in $Dir"
        }
        if ($Mode -eq 'active') {
            $i = $cycle - 1
            if ([long]$paint[$i].qpc -lt $Marks["Open$cycle"] -or [long]$paint[$i].qpc -ge $close -or
                [long]$detach[$i].qpc -lt $close -or [long]$reap[$i].qpc -lt [long]$detach[$i].qpc -or
                [long]$reap[$i].qpc -gt [long]$snap.qpc) {
                throw "Misordered open, close or worker reap for cycle $cycle in $Dir"
            }
        }
    }
    $result = foreach ($snap in $snapshots) {
        $near = $Rows | Where-Object { [long]$_.qpc -le [long]$snap.qpc } | Select-Object -Last 1
        $entry = [ordered]@{stage=$snap.a; cycle=$snap.b; qpc=$snap.qpc; gdi=$snap.c; user=$snap.d
            handles=$near.ide_handles; private_bytes=$near.ide_private; ws=$near.ide_ws; process_qpc=$near.qpc}
        foreach ($kind in 'fonts','pens','brushes','bitmap') {
            $cache = @($Trace | Where-Object { $_.event -eq "cleanup_$kind" -and $_.a -eq $snap.a -and $_.b -eq $snap.b })
            if ($cache.Count -ne 1) { throw "Missing $kind snapshot in $Dir" }
            $entry[$kind] = $cache[0].c
            $detail = if ($kind -eq 'bitmap') { 'handle' } else { 'unused' }
            $entry["${kind}_$detail"] = $cache[0].d
        }
        [pscustomobject]$entry
    }
    $result | Export-Csv -LiteralPath "$Dir\cleanup.csv" -NoTypeInformation
}

# EndNoGCRegion throws when a collection already ended the region.
function Stop-NoGCRegion { try { [GC]::EndNoGCRegion() } catch { } }

function Measure-Condition([int]$Pair, [string]$Mode) {
    $label = '{0:00}-{1}' -f $Pair, $Mode
    $dir = Join-Path $output $label
    [void][IO.Directory]::CreateDirectory("$dir\profile")
    # Identical project bytes and the same physical files. Distinct project
    # names keep the IDE's per-project layout files fresh too.
    $projectLabel = if ($FixtureDir) { "$(Split-Path -Leaf $output)-$label" } else { $label }
    $projectFile = Join-Path $fixture "$projectLabel.dev"
    if (Test-Path -LiteralPath $projectFile) { throw "Project layout would no longer be fresh: $projectFile" }
    Copy-Item -LiteralPath "$fixture\Large.dev" -Destination $projectFile
    [IO.File]::WriteAllLines("$dir\profile\devcpp.ini", @(
        '[Options]', 'UseClangd=0', 'UseCMake=0', '[Python]', 'UsePyright=0',
        '[Options.WindowState]', 'Left=40', 'Top=40', 'Right=1140', 'Bottom=750', 'ShowCmd=1', 'Flags=0'))
    # A collection in this process suspends the sampler thread. Reserve enough
    # memory for one condition. samples.csv still records any collection.
    # An earlier condition can leave its region open or lost, so close it first.
    Stop-NoGCRegion
    [GC]::Collect()
    $quiet = [GC]::TryStartNoGCRegion(200MB)
    $oldTrace = $env:LAPIS_SPIDER_MEMORY_TRACE
    $oldRebuild = $env:LAPIS_SPIDER_DIRECT_REBUILD
    $oldGitCeiling = $env:GIT_CEILING_DIRECTORIES
    try {
        $env:LAPIS_SPIDER_MEMORY_TRACE = "$dir\trace.csv"
        $env:LAPIS_SPIDER_DIRECT_REBUILD = if ($DirectRebuild) { '1' } else { '0' }
        $env:GIT_CEILING_DIRECTORIES = $output
        $ideArguments = '-c "' + $dir + '\profile" "' + $projectFile + '"'
        $sample = [SpiderMemorySampler]::new($Exe, $ideArguments, $dir, "$dir\samples.csv")
    } finally {
        $env:LAPIS_SPIDER_MEMORY_TRACE = $oldTrace
        $env:LAPIS_SPIDER_DIRECT_REBUILD = $oldRebuild
        $env:GIT_CEILING_DIRECTORIES = $oldGitCeiling
    }
    $marks = [ordered]@{}
    $p = $null
    $witnesses = @()
    if ($Witness) {
        $witnesses = @(foreach ($class in 'normal','high') {
            Start-Process $Witness "witness `"$dir\witness-$class.csv`" `"$dir\witness.stop`" $class" -WindowStyle Hidden -PassThru
        })
        $witnesses += Start-Process $Witness "record `"$dir\state.csv`" `"$dir\witness.stop`"" -WindowStyle Hidden -PassThru
    }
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
        if ($Witness) {
            $witnesses += Start-Process $Witness "ui `"$dir\ui.csv`" `"$dir\witness.stop`" $main" -WindowStyle Hidden -PassThru
        }
        Start-Sleep -Milliseconds 750
        if ($Cleanup) {
            Invoke-CleanupCycles $main $Mode $marks
            $marks.Open = $marks.Open1
        } else {
            $marks.Open = [Diagnostics.Stopwatch]::GetTimestamp()
            Send-Step $main $Mode 'Spiderweb' $true
            Start-Sleep -Milliseconds $BuildMs
            $marks.Refresh = [Diagnostics.Stopwatch]::GetTimestamp()
            Send-Step $main $Mode 'Refresh' $false
            Start-Sleep -Milliseconds $BuildMs
            $marks.CloseTab = [Diagnostics.Stopwatch]::GetTimestamp()
            Send-Step $main $Mode 'Close Spiderweb' $true
            Start-Sleep -Milliseconds 5000
        }
        $marks.Exit = [Diagnostics.Stopwatch]::GetTimestamp()
        if (![LapisIde]::PostMessage($main, 0x0010, [IntPtr]::Zero, [IntPtr]::Zero)) { throw 'Cannot close the native IDE window' }
        $code = $sample.WaitForExit(8000)
        if ($code -ne 0) { throw "IDE exited with code $code, PID $($p.Id)" }
        $jobPeak = $sample.Finish()
        Stop-NoGCRegion
        $exitedQueries = $sample.ExitedChildQueries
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
        if ($Witness) {
            [void](New-Item -ItemType File -Path "$dir\witness.stop" -Force)
            foreach ($child in $witnesses) { [void]$child.WaitForExit(10000); $child.Dispose() }
        }
    }

    $trace = @(Read-Trace $dir)
    if (!$Cleanup) { Assert-Phases $trace $marks $Mode $dir }
    $settled = @($trace | Where-Object event -eq 'settled_paint')
    $render = $trace | Where-Object event -eq 'canvas_bitmap_peak' | Sort-Object { [long]$_.a } -Descending | Select-Object -First 1
    $bitmapAtReap = @($trace | Where-Object event -eq 'bitmap_at_reap')
    $bitmapAtShutdown = @($trace | Where-Object event -eq 'bitmap_at_shutdown')
    $expectedReaps = if ($Cleanup) { 20 } else { 1 }
    if ($Mode -eq 'active' -and (!$render -or $bitmapAtReap.Count -ne $expectedReaps -or $bitmapAtShutdown.Count -ne 1)) {
        throw "Incomplete canvas bitmap trace in $dir"
    }
    if (Import-Csv -LiteralPath "$dir\members.csv" | Where-Object image -Match '^(clangd|node|pyright)(\.exe)?$') {
        throw "Unexpected language-server process in $dir"
    }

    $rows = @(Import-Csv -LiteralPath "$dir\samples.csv")
    if ($rows.Count -lt 2 -or [int]$rows[-1].members -ne 0) { throw "Missing final empty-job sample in $dir" }
    if ($Cleanup) { Write-CleanupResults $trace $marks $rows $Mode $dir }
    $gap = 0L
    $graphGap = 0L
    for ($i = 1; $i -lt $rows.Count; $i++) {
        $interval = [long]$rows[$i].qpc - [long]$rows[$i-1].qpc
        $gap = [Math]::Max($gap, $interval)
        if ([long]$rows[$i].qpc -ge $marks.Open) { $graphGap = [Math]::Max($graphGap, $interval) }
    }
    $peaks = Get-Peaks $rows
    if (!$Cleanup) {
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
    }
    $peaks.Pair = $Pair
    $peaks.Mode = $Mode
    $peaks.KernelJobPeakCommit = $jobPeak
    $peaks.MaxGapMs = [Math]::Round($gap * 1000.0 / $freq, 3)
    $peaks.CadenceMet = ($gap * 1000.0 -le 20 * $freq)
    $peaks.GraphThroughExitMaxGapMs = [Math]::Round($graphGap * 1000.0 / $freq, 3)
    $peaks.Samples = $rows.Count
    $peaks.NoGCRegion = $quiet
    $peaks.Collections = [int]$rows[-1].gc - [int]$rows[0].gc
    $peaks.ExitedChildQueries = $exitedQueries
    $peaks.CanvasBitmapBytes = [long]$render.a
    $peaks.CanvasBitmapWidth = [long]$render.b
    $peaks.CanvasBitmapHeight = [long]$render.c
    $peaks.CanvasBitmapBits = [long]$render.d
    $peaks.BitmapAtReap = [long]($bitmapAtReap | Select-Object -Last 1 -ExpandProperty a)
    $peaks.BitmapAtShutdown = [long]($bitmapAtShutdown | Select-Object -ExpandProperty a)
    $late = $rows | Where-Object { [long]$_.qpc -lt $marks.Exit } | Select-Object -Last 1
    foreach ($field in 'ide_private','ide_ws','ide_handles','ide_gdi','ide_user') {
        $peaks["Late_$field"] = [long]$late.$field
    }
    $peaks.AccountedPeak = [long](($settled | ForEach-Object { [long]$_.c } | Measure-Object -Maximum).Maximum)
    [pscustomobject]$peaks
}

$fixture = if ($FixtureDir) { (Resolve-Path -LiteralPath $FixtureDir).Path } else { Join-Path $output 'fixture' }
if ($FixtureDir) {
    $entries = @([IO.File]::ReadLines("$fixture\Large.dev") | Where-Object { $_.StartsWith('FileName=') })
    if ($entries.Count -ne $Units) { throw "Fixture must contain $Units recorded members" }
    foreach ($entry in $entries) {
        if (![IO.File]::Exists((Join-Path $fixture $entry.Substring(9)))) { throw "Missing fixture member: $entry" }
    }
} else { New-Fixture $fixture }
"IDE SHA256 $((Get-FileHash -LiteralPath $Exe).Hash)"
"Fixture SHA256 $((Get-FileHash -LiteralPath "$fixture\Large.dev").Hash), populated files=$Units"
"QPC frequency $freq"
"No-tab control: $ControlWork, processors kept awake: $KeepAwake"
$awake = if ($KeepAwake) { Start-Process $Witness "awake `"$output\awake.stop`" 1200" -WindowStyle Hidden -PassThru }
try {
$summary = @(foreach ($pair in 1..$Pairs) {
    $order = if ($pair % 2 -eq 1) { 'no-tab','active' } else { 'active','no-tab' }
    foreach ($mode in $order) {
        $result = Measure-Condition $pair $mode
        $result | Export-Csv -LiteralPath "$output\summary.csv" -Append -NoTypeInformation
        $result
    }
})
} finally {
    if ($awake) {
        [void](New-Item -ItemType File -Path "$output\awake.stop" -Force)
        if (!$awake.WaitForExit(5000)) { $awake.Kill(); throw 'The keep-awake process did not stop' }
        $awake.Dispose()
    }
}
$summary | Format-List
$paired = foreach ($pair in 1..$Pairs) {
    $control = $summary | Where-Object { $_.Pair -eq $pair -and $_.Mode -eq 'no-tab' }
    $active = $summary | Where-Object { $_.Pair -eq $pair -and $_.Mode -eq 'active' }
    [pscustomobject]@{
        Pair = $pair
        CadenceMet = ($active.CadenceMet -and $control.CadenceMet)
        IdePrivatePeakDelta = $active.ide_private - $control.ide_private
        IdeWorkingSetPeakDelta = $active.ide_ws - $control.ide_ws
        IdePrivateLateDelta = $active.Late_ide_private - $control.Late_ide_private
    }
}
$paired | Export-Csv -LiteralPath "$output\paired-deltas.csv" -NoTypeInformation
$paired | Format-Table
if ($summary | Where-Object { !$_.CadenceMet }) { throw "A sampling interval exceeded 20 ms in $output" }
