# The full qualification campaign of the isolation gate, about 13 hours. Runs every
# step alone, one after another, on a hidden desktop. It decides nothing itself:
# a failed step is recorded and the next one runs. The last step is the verdict.
#
#   qualify-isolation.ps1 -OutputDir <new folder>          prepares and runs all
#   qualify-isolation.ps1 -OutputDir <same folder> -From 17  goes on at a step
#   qualify-isolation.ps1 -OutputDir <folder> -List        shows the steps only
#
# Rows near a limit need -Rounds 8 -Attempts 50 in a new folder (about 34 hours).
# Results of two builds are never mixed: going on needs the same commit.
param(
    [Parameter(Mandatory)][string]$OutputDir,
    [ValidateRange(1,200)][int]$From = 1,
    [ValidateSet(3,8,9,10)][int]$Rounds = 3, [ValidateRange(1,2000)][int]$Attempts = 40,
    # The commit of the finished milestone 7, the control.
    [string]$M7Commit = '789d3fd',
    [Parameter(Mandatory)][string]$Node, [Parameter(Mandatory)][string]$Pyright,
    [switch]$List
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot | Split-Path -Parent
$short = 'definition,prepare,outgoing'
# The servers start in another folder, so their paths must be complete.
if (!$List) {
    foreach ($file in $Node,$Pyright) { if (!(Test-Path -LiteralPath $file)) { throw "Not found: $file" } }
    $Node = (Resolve-Path -LiteralPath $Node).ProviderPath; $Pyright = (Resolve-Path -LiteralPath $Pyright).ProviderPath
}
$py = @('-Node',$Node,'-Pyright',$Pyright)
$steps = New-Object Collections.ArrayList
function Add-Step([string]$Name, [object[]]$Arguments) { [void]$steps.Add(@{ Name = $Name; Arguments = $Arguments }) }
Add-Step 'memory' @('-Memory')
Add-Step 'memory-report' @('-Memory','-Report')
Add-Step 'ticks-build' @('-Build','-TickSteps')
Add-Step 'ticks' @('-TickSteps','-Peer','-Only','candidate')
foreach ($r in 1..$Rounds) {
    $n = @('-Round',$r,'-Attempts',$Attempts)
    Add-Step "peer-$r" (@('-Peer') + $n)
    Add-Step "py-$r" (@('-Live','py') + $py + $n)
    Add-Step "cpp-index-$r" (@('-Live','cpp','-Index') + $n)
    Add-Step "py-methods-$r" (@('-Live','py') + $py + $n + @('-Scenarios',"$short,closed-outline"))
    Add-Step "cpp-index-methods-$r" (@('-Live','cpp','-Index') + $n + @('-Scenarios',"$short,sized-incoming"))
    Add-Step "cpp-$r" (@('-Live','cpp') + $n)
    Add-Step "cpp-limit-$r" (@('-Live','cpp','-Index','-ProductLimit') + $n)
    Add-Step "c-index-$r" (@('-Live','c','-Index') + $n)
    Add-Step "c-$r" (@('-Live','c') + $n)
    Add-Step "cpp-methods-$r" (@('-Live','cpp') + $n + @('-Scenarios',$short))
    Add-Step "c-index-methods-$r" (@('-Live','c','-Index') + $n + @('-Scenarios',"$short,sized-incoming"))
    Add-Step "c-methods-$r" (@('-Live','c') + $n + @('-Scenarios',$short))
}
Add-Step 'dialog-peer' @('-Dialog','-Peer','-Rounds',10,'-Attempts',140)
Add-Step 'dialog-cpp' @('-Dialog','-Live','cpp','-Rounds',10,'-Attempts',140)
Add-Step 'dialog-report' @('-Dialog','-Report','-Rounds',10)
Add-Step 'report' @('-Report','-Rounds',$Rounds,'-Scenarios',"$short,closed-outline,sized-incoming")
if ($List) { $i = 0; foreach ($s in $steps) { $i++; "$i $($s.Name) $($s.Arguments -join ' ')" }; return }
if ($From -gt $steps.Count) { throw "There are only $($steps.Count) steps" }

function Invoke-Runner([object[]]$Arguments, [string]$Log) {
    # A process of its own, so that one failure cannot end the campaign.
    $all = @('-NoProfile','-ExecutionPolicy','Bypass','-File',"$PSScriptRoot\measure-isolation.ps1") + $Arguments +
        @('-M7Source',"$m7\Source",'-Hidden',"$logs\HiddenDesktop.exe",'-OutputDir',$OutputDir)
    $line = ($all | ForEach-Object { if ("$_" -match '\s') { "`"$_`"" } else { "$_" } }) -join ' '
    & cmd.exe /d /c "powershell.exe $line > `"$Log`" 2>&1"
    $LASTEXITCODE
}
function Get-Files { @(Get-ChildItem $OutputDir -Recurse -File | ForEach-Object { $_.FullName.Substring($OutputDir.Length + 1) }) }

Push-Location $root
try {
    $OutputDir = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputDir).TrimEnd('\')
    $m7 = "$root\third_party\out\m7-control"; $logs = "$OutputDir-logs"; $progress = "$logs\progress.txt"
    if (git status --porcelain -- Source tests scripts) { throw 'Commit or remove the changes in Source, tests and scripts first' }
    $commit = "$(git rev-parse HEAD)"
    # Later commits may touch documents only.
    $state = "$(git rev-parse HEAD:Source) $(git rev-parse HEAD:tests/lazarus) $Rounds $Attempts"
    $busy = Get-Process IsolationBench,EditorTests,TransportTests,clangd,fpc,ppcx64 -ErrorAction SilentlyContinue
    if ($busy) { throw "Other work is running: $(($busy | ForEach-Object { "$($_.ProcessName) $($_.Id)" }) -join ', ')" }

    if (!(Test-Path "$logs\state.txt")) {
        if ($From -ne 1) { throw 'Nothing to go on with. Begin without -From.' }
        if (Test-Path "$logs\files-before-1.txt") { throw 'Use a new output folder' }
        # A preparation that did not end measured nothing. It is kept aside.
        foreach ($folder in $OutputDir,$logs) {
            if (Test-Path $folder) { Move-Item -LiteralPath $folder "$folder-unprepared-$(Get-Date -Format yyyyMMdd-HHmmss)" }
        }
        New-Item -ItemType Directory $OutputDir,$logs | Out-Null
        # Always written anew.
        if (Test-Path $m7) { Remove-Item -LiteralPath $m7 -Recurse -Force }
        New-Item -ItemType Directory $m7 | Out-Null
        git archive --format=zip "--output=$logs\m7.zip" $M7Commit Source
        if ($LASTEXITCODE) { throw "Cannot read the control $M7Commit" }
        # Two icons differ only in the case of their names. PowerShell and .NET stop there.
        & "$env:SystemRoot\System32\tar.exe" -xf "$logs\m7.zip" -C $m7
        if ($LASTEXITCODE) { throw 'Cannot unpack the control' }
        Add-Type -Path "$PSScriptRoot\HiddenDesktop.cs" -OutputAssembly "$logs\HiddenDesktop.exe" -OutputType ConsoleApplication
        foreach ($part in 'Build','SelfTest','Trace') {
            if (Invoke-Runner @("-$part") "$logs\0-$part.log") { throw "$part failed, see $logs\0-$part.log" }
        }
        [IO.File]::WriteAllText("$logs\state.txt", $state)
        "$(Get-Date -Format s) prepared at $commit, control $M7Commit" | Tee-Object $progress -Append
    } elseif ([IO.File]::ReadAllText("$logs\state.txt") -ne $state) {
        throw 'Source, tests, rounds or attempts changed. Begin again in a new folder.'
    } else {
        # What an interrupted step left is kept beside the evidence, not in it.
        $known = "$logs\files-before-$From.txt"
        if (!(Test-Path $known)) { throw "Step $From was never begun. See $progress" }
        $before = New-Object Collections.Generic.HashSet[string] (,[string[]][IO.File]::ReadAllLines($known))
        $aside = "$logs\interrupted-$From-$(Get-Date -Format yyyyMMdd-HHmmss)"
        foreach ($file in Get-Files) {
            if ($before.Contains($file)) { continue }
            $target = Join-Path $aside $file
            New-Item -ItemType Directory -Force (Split-Path $target) | Out-Null
            Move-Item -LiteralPath "$OutputDir\$file" $target
        }
        "$(Get-Date -Format s) going on at step $From" | Tee-Object $progress -Append
    }

    for ($i = $From; $i -le $steps.Count; $i++) {
        $step = $steps[$i - 1]
        [IO.File]::WriteAllLines("$logs\files-before-$i.txt", [string[]](Get-Files))
        $load = [int](Get-CimInstance Win32_Processor | Measure-Object LoadPercentage -Average).Average
        $watch = [Diagnostics.Stopwatch]::StartNew()
        $code = Invoke-Runner $step.Arguments "$logs\$i-$($step.Name).log"
        "$(Get-Date -Format s) step $i $($step.Name) exit $code, $([int]$watch.Elapsed.TotalSeconds) s, load before $load%" | Tee-Object $progress -Append
    }
    "$(Get-Date -Format s) end" | Tee-Object $progress -Append
    "Verdict: $OutputDir\report.md, reasons in $logs\$($steps.Count)-report.log"
    if ($code) { exit 1 }
}
finally { Pop-Location }
