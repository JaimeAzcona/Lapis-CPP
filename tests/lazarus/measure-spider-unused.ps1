# Windows PowerShell 5.1. The M8 "unused" responsiveness budget: a candidate IDE
# whose graph is never opened against a paired control build. Rounds alternate
# the order of the two builds through measure-performance.ps1 and
# measure-python.ps1, and the budgets apply to the pooled warm runs.
# -Samples re-summarises an earlier run's samples.csv without measuring again.
param(
    [string]$OutputDir,
    [string]$Control,
    [string]$Candidate,
    [ValidateRange(1,6)][int]$Rounds = 2,
    [ValidateRange(1,31)][int]$Runs = 5,
    [ValidateRange(1,31)][int]$LargeRuns = 3,
    [switch]$SkipPython,
    [string]$Samples
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
if ($Samples) {
    $output = Split-Path -Parent ([IO.Path]::GetFullPath($Samples))
} else {
    if (!$OutputDir -or !$Control) { throw 'Pass -OutputDir and -Control, or -Samples' }
    if (!$Candidate) { $Candidate = Join-Path $root 'third_party\out\IDE\devcpp.exe' }
    # Both builds must sit two levels below third_party, beside its toolchains folder,
    # because the IDE finds its compilers relative to its own executable.
    $builds = [ordered]@{ control = (Resolve-Path -LiteralPath $Control).Path; candidate = (Resolve-Path -LiteralPath $Candidate).Path }
    $output = [IO.Path]::GetFullPath($OutputDir)
    if (Test-Path -LiteralPath $output) { throw "Use a fresh output directory: $output" }
    [void][IO.Directory]::CreateDirectory($output)
    foreach ($name in $builds.Keys) { Write-Host "$name $($builds[$name]) SHA256 $((Get-FileHash -LiteralPath $builds[$name]).Hash)" }
}

function Invoke-Harness([string]$Script, [string]$Exe, [string]$Log, [string[]]$Extra) {
    $arguments = @('-NoProfile', '-File', (Join-Path $PSScriptRoot $Script), '-Runs', $Runs, '-Exe', $Exe) + $Extra
    & powershell.exe @arguments *> $Log
    if ($LASTEXITCODE) { throw "$Script failed for $Exe; see $Log" }
    $line = Select-String -LiteralPath $Log -Pattern '^Logs in (.+)$' | Select-Object -First 1
    if (!$line) { throw "No log directory in $Log" }
    $line.Matches[0].Groups[1].Value.Trim()
}

$rows = New-Object System.Collections.ArrayList
$measured = $Rounds
if ($Samples) {
    foreach ($row in Import-Csv -LiteralPath $Samples) { $row.Value = [double]$row.Value; [void]$rows.Add($row) }
    $measured = 0
}
for ($round = 1; $round -le $measured; $round++) {
    $order = if ($round % 2) { 'control','candidate' } else { 'candidate','control' }
    foreach ($name in $order) {
        $prefix = Join-Path $output ('{0}-{1}' -f $round, $name)
        $dir = Invoke-Harness 'measure-performance.ps1' $builds[$name] "$prefix-cpp.log" @()
        $files = @("$dir\results.csv")
        if (!$SkipPython) {
            $dir = Invoke-Harness 'measure-python.ps1' $builds[$name] "$prefix-python.log" @('-LargeRuns', $LargeRuns)
            $files += "$dir\results.csv", "$dir\results-large.csv"
        }
        foreach ($file in $files) {
            foreach ($row in Import-Csv -LiteralPath $file) {
                foreach ($property in $row.PSObject.Properties) {
                    if ($property.Name -eq 'Run') { continue }
                    [void]$rows.Add([pscustomobject]@{ Round = $round; Build = $name; Metric = $property.Name
                        Value = [double]$property.Value; Source = $file })
                }
            }
        }
        Write-Host "Round $round $name done"
    }
}
if (!$Samples) { $rows | Export-Csv -LiteralPath "$output\samples.csv" -NoTypeInformation }

function Get-Median([double[]]$Values) {
    $sorted = @($Values | Sort-Object)
    if (!$sorted.Count) { return [double]::NaN }
    ($sorted[[math]::Floor(($sorted.Count-1)/2)] + $sorted[[math]::Floor($sorted.Count/2)]) / 2
}
# Each limit is on the increase of the candidate median over the control median.
$limits = @(
    @{ Kind = 'startup'; Metrics = 'EmptyMs','ProjectMs','PythonStartMs','MixedStartMs','LargeStartMs'
       Limit = { param($c) [math]::Max(20, 0.05 * $c) }; Unit = 'ms' }
    @{ Kind = 'idle private'; Metrics = 'EmptyPrivate','ProjectPrivate','PythonIdePrivate','MixedIdePrivate','LargeIdePrivate'
       Limit = { param($c) 0.5 }; Unit = 'MiB' }
    @{ Kind = 'idle working set'; Metrics = 'EmptyWS','ProjectWS','PythonIdeWS','MixedIdeWS','LargeIdeWS'
       Limit = { param($c) 1 }; Unit = 'MiB' }
    @{ Kind = 'edit p95'; Metrics = 'EditP95Ms','PythonEditP95Ms','LargeEditP95Ms'
       Limit = { param($c) 1 }; Unit = 'ms' }
    @{ Kind = 'first diagnostics'; Metrics = 'DiagMs','PythonPyDiagMs','MixedPyDiagMs','MixedClangdDiagMs','LargePyDiagMs'
       Limit = { param($c) 0.05 * $c }; Unit = 'ms' }
    @{ Kind = 'idle threads'; Metrics = 'EmptyThreads','ProjectThreads'
       Limit = { param($c) 0 }; Unit = 'threads' }
)
$failed = 0
$summary = foreach ($group in $limits) {
    foreach ($metric in $group.Metrics) {
        $base = [double[]]@($rows | Where-Object { $_.Build -eq 'control' -and $_.Metric -eq $metric } | ForEach-Object { [double]$_.Value })
        $test = [double[]]@($rows | Where-Object { $_.Build -eq 'candidate' -and $_.Metric -eq $metric } | ForEach-Object { [double]$_.Value })
        if (!$base.Count -or $base.Count -ne $test.Count) {
            if ($SkipPython -and $metric -notmatch '^(Empty|Project|Edit|Diag)') { continue }
            Write-Host "FAIL $metric has $($base.Count) control and $($test.Count) candidate samples"
            $failed++
            continue
        }
        $c = Get-Median $base; $d = Get-Median $test
        $limit = & $group.Limit $c
        $pass = ($d - $c) -le $limit
        if (!$pass) { $failed++ }
        $verdict = if ($pass) { 'PASS' } else { 'FAIL' }
        Write-Host ('{0} {1} {2}: control {3:0.####} candidate {4:0.####} increase {5:0.####} limit {6:0.####} {7} (n={8} each)' -f
            $verdict, $group.Kind, $metric, $c, $d, ($d - $c), $limit, $group.Unit, $base.Count)
        [pscustomobject]@{ Kind = $group.Kind; Metric = $metric; Control = $c; Candidate = $d; Increase = $d - $c
            Limit = $limit; Unit = $group.Unit; Samples = $base.Count; Pass = $pass }
    }
}
$summary | Export-Csv -LiteralPath "$output\summary.csv" -NoTypeInformation
Write-Host "Unused pair: $failed failing metrics. Samples in $output"
exit [int]($failed -gt 0)
