# M8.3a isolation gate: the same harness on the unmodified M7 sources and on this tree.
# -SelfTest builds and runs the tests of the harness itself. -Build compiles both
# benches. -Peer runs the matrix against the test peer, -Live against clangd or
# Pyright, -Trace compares foreground event traces. -Report checks all rounds in
# OutputDir and applies the frozen rules.
# Separate from the gate, each in its own folder below OutputDir:
#   -Dialog    opens the rename dialog without a graph, M7 and candidate in turns
#   -Memory    the real memory of large editor replies beside the estimate
#   -TickSteps with -Build, -Peer or -Live: times the steps of a graph tick
# Everything runs on a hidden desktop. The matrix is in docs/milestones/M8_3A_HANDOFF.md.
param(
    [string]$M7Source = 'third_party/out/m83/m7/Source',
    [string]$OutputDir = 'third_party/out/m83/gate',
    [string]$Hidden = 'third_party/out/HiddenDesktop.exe',
    [switch]$SelfTest, [switch]$Build, [switch]$TickSteps, [switch]$Trace, [switch]$Peer, [switch]$Report,
    [switch]$Dialog, [switch]$Memory,
    [ValidateSet('','cpp','c','py')][string]$Live = '', [switch]$Index,
    # clangd with the reference limit of the product instead of complete lists.
    [switch]$ProductLimit,
    [string]$Scenarios = '', [ValidateRange(1,10)][int]$Round = 1,
    [ValidateRange(1,2000)][int]$Attempts = 40, [ValidateRange(1,86400)][int]$Seconds = 7200,
    [ValidateSet(3,8,9,10)][int]$Rounds = 3,
    [ValidateSet('','m7','candidate')][string]$Only = '',
    [string]$Python = 'python', [string]$Node = '', [string]$Pyright = ''
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot | Split-Path -Parent

# Windows PowerShell drops inner quotes and turns error output into exceptions.
# Free Pascal and Python want UTF-8 without a BOM.
function Save-Text([string]$Path, [string]$Text) { [IO.File]::WriteAllText($Path, $Text, (New-Object Text.UTF8Encoding $false)) }
function Join-Arguments([string[]]$List) {
    ($List | ForEach-Object { if ($_ -match '[\s"]' -or !$_) { '"' + $_.Replace('"', '\"') + '"' } else { $_ } }) -join ' '
}
function Invoke-Native([string]$Exe, [string[]]$List, [string]$Log) {
    $info = New-Object Diagnostics.ProcessStartInfo $Exe, (Join-Arguments $List)
    $info.UseShellExecute = $false; $info.CreateNoWindow = $true; $info.WorkingDirectory = $root
    $info.RedirectStandardOutput = $true; $info.RedirectStandardError = $true
    $info.StandardOutputEncoding = [Text.Encoding]::UTF8
    $process = [Diagnostics.Process]::Start($info)
    $output = $process.StandardOutput.ReadToEndAsync(); $errors = $process.StandardError.ReadToEndAsync()
    $process.WaitForExit()
    Save-Text $Log ($output.Result + $errors.Result)
    $process.ExitCode
}

Push-Location $root
$path = $env:Path
try {
    # .NET does not follow Push-Location, so all paths are complete.
    $trees = @{ m7 = ''; candidate = (Resolve-Path 'Source').Path }
    if (Test-Path $M7Source) { $trees.m7 = (Resolve-Path $M7Source).Path }
    if (Test-Path $Hidden) { $Hidden = (Resolve-Path $Hidden).Path }
    $OutputDir = (New-Item -ItemType Directory -Force $OutputDir).FullName
    if ($Scenarios -and $Scenarios -cnotmatch '^[a-z0-9-]+(,[a-z0-9-]+)*$') { throw 'Invalid scenario list' }
    # The IDE looks for its compilers in toolchains, two folders above its own.
    $buildRoot = "$root/third_party/out/IsolationGate" + $(if ($TickSteps) { 'Steps' })
    # Runs that are no evidence for the gate stay out of its folder.
    $runs = $OutputDir
    if ($TickSteps) { $runs = "$OutputDir/steps" } elseif ($Dialog) { $runs = "$OutputDir/dialog" } elseif ($Memory) { $runs = "$OutputDir/memory" }
    New-Item -ItemType Directory -Force $runs | Out-Null
    $sdk = "$root/third_party/lazarus/sdk/{app}"; $bin = "$sdk/fpc/3.2.2/bin/x86_64-win64"
    $tests = "$root/tests/lazarus"

    if ($SelfTest) {
        $env:Path = "$bin;$sdk;$path"
        $out = (New-Item -ItemType Directory -Force "$OutputDir/selftest/units").Parent.FullName
        foreach ($file in Get-ChildItem $tests -Filter 'Isolation*Tests.lpr' | Where-Object Name -ne 'IsolationTests.lpr') {
            $name = $file.BaseName
            $code = Invoke-Native "$bin/fpc.exe" @('-Mdelphi','-FcUTF8','-B','-gl','-vw-n-h-',"-Fu$tests","-Fu$root/Source/Lazarus","-Fu$root/Source","-Fi$tests","-FU$out/units","-FE$out",$file.FullName) "$out/build-$name.log"
            if ($code) { Get-Content "$out/build-$name.log" | Select-Object -Last 10; throw "Cannot build $name" }
            $code = Invoke-Native "$out/$name.exe" @() "$out/$name.log"
            Get-Content "$out/$name.log" | Select-Object -Last 10
            if ($code) { throw "$name failed" }
        }
        $code = Invoke-Native (Get-Command $Python).Source @('-I','-B',"$tests/test_report_isolation.py") "$out/report.log"
        Get-Content "$out/report.log" | Select-Object -Last 10
        if ($code) { throw 'test_report_isolation.py failed' }
        $env:Path = $path
    }
    if ($Build) {
        if (!$trees.m7) { throw "No M7 sources at $M7Source" }
        $env:Path = "$bin;$sdk;$path"
        foreach ($name in 'm7','candidate') {
            $out = "$buildRoot-$name"; $tree = $trees[$name]
            New-Item -ItemType Directory -Force "$out/units" | Out-Null
            & "$PSScriptRoot/New-IsolationProbe.ps1" -Tree $tree -OutDir "$out/probe" -Control:($name -eq 'm7') -TickSteps:$TickSteps
            # Resolve the shared palette inside the disposable build only.
            $res = (Resolve-Path 'third_party/out/LapisPalette.res').Path
            $palette = [IO.File]::ReadAllText("$tree/Lazarus/LclPalette.pas")
            Save-Text "$out/probe/LclPalette.pas" $palette.Replace('../../third_party/out/LapisPalette.res', "'$res'")
            $packages = 'components/lazutils/lib','lcl/units','components/synedit/units','components/lazcontrols/lib','components/freetype/lib','components/datetimectrls/lib' |
                ForEach-Object { "-Fu$sdk/$_/x86_64-win64"; "-Fu$sdk/$_/x86_64-win64/win32" }
            $define = @(if ($name -eq 'm7') { '-dCONTROL' } else { '-dCANDIDATE'; if ($TickSteps) { '-dTICKSTEPS' } })
            $list = @('-Mdelphi','-FcUTF8','-B','-gl','-vw-n-h-') + $define + @("-Fu$out/probe","-Fu$tree","-Fu$tree/Lazarus","-Fi$tree","-Fu$tests") +
                $packages + @("-FU$out/units","-FE$out","$tests/IsolationBench.lpr")
            $code = Invoke-Native "$bin/fpc.exe" $list "$out/build.log"
            Select-String "$out/build.log" -Pattern 'Error|Fatal|lines compiled' | ForEach-Object Line
            if ($code) { throw "Cannot build the $name harness" }
        }
        $env:Path = $path
    }
    function Invoke-Harness([string]$Name, [string]$Log, [string[]]$List) {
        $exe = (Resolve-Path "$buildRoot-$Name/IsolationBench.exe").Path
        $clock = [Diagnostics.Stopwatch]::StartNew()
        $code = Invoke-Native $Hidden @("$Seconds", (Join-Arguments (@($exe) + $List))) $Log
        $text = @(Get-Content $Log)
        "$Name exit=$code s=$([int]$clock.Elapsed.TotalSeconds) $(($text | Where-Object { $_ -cmatch '^(FAIL|TIMEOUT|rows|graph started|load|memory|outcome|DONE)' }) -join ' | ')"
        if ($code -ne 0 -or $text -cnotcontains 'DONE' -or ($text -cmatch '^(FAIL|TIMEOUT)')) { throw "The $Name harness failed, see $Log" }
    }
    $env:LAPIS_ISO_REFLIMIT = '0'
    if ($ProductLimit) {
        if ($Live -and !$Scenarios) { $Scenarios = 'references,edit-references' }
        $constant = [regex]::Matches([IO.File]::ReadAllText("$root/Source/ClangdSupport.pas"), 'ClangdReferenceLimit = (\d+);')
        if ($constant.Count -ne 1) { throw 'Cannot find the reference limit of the product' }
        $env:LAPIS_ISO_REFLIMIT = $constant[0].Groups[1].Value
    }
    $env:LAPIS_PEER_LOG = ''
    if ($Trace) {
        Invoke-Harness m7 "$OutputDir/trace-m7.log" @('--trace','-c',$OutputDir,"$OutputDir/trace-m7.txt",'0')
        Invoke-Harness candidate "$OutputDir/trace-off.log" @('--trace','-c',$OutputDir,"$OutputDir/trace-off.txt",'0')
        Invoke-Harness candidate "$OutputDir/trace-graph.log" @('--trace','-c',$OutputDir,"$OutputDir/trace-graph.txt",'1')
        $hashes = 'm7','off','graph' | ForEach-Object { (Get-FileHash "$OutputDir/trace-$_.txt").Hash }
        if (@($hashes | Select-Object -Unique).Count -ne 1) {
            foreach ($other in 'off','graph') {
                Compare-Object (Get-Content "$OutputDir/trace-m7.txt") (Get-Content "$OutputDir/trace-$other.txt") | Select-Object -First 20 | Out-String
            }
            throw 'Foreground traces differ'
        }
        "Foreground traces are identical: M7, graph off, graph on ($(@(Get-Content "$OutputDir/trace-m7.txt").Count) lines)"
    }
    # With -Report these two name what to report. The runs were made before.
    if ($Memory -and !$Report) {
        $cases = '8m-locations','32m-wide','63m-wide','8m-locations-graph','32m-wide-graph','63m-wide-graph',
            '32m-locations','63m-locations','65m-wide','32m-locations-graph'
        if ($Scenarios) { $cases = $Scenarios.Split(',') }
        foreach ($case in $cases) {
            $run = [guid]::NewGuid().ToString('N')
            Invoke-Harness candidate "$runs/$case-r$Round-$run.log" @('--memory','-c',"$runs/cfg-$run",$case)
        }
    }
    $env:LAPIS_ISO_NODE = $Node; $env:LAPIS_ISO_PYRIGHT = $Pyright
    $sets = @()
    $kind = if ($Live) { "live-$Live-$([int][bool]$Index)" + $(if ($ProductLimit) { '-product' }) } else { 'peer' }
    if ($Report -and ($Dialog -or $Memory)) { }
    elseif ($Dialog) { $sets = @("dialog-$kind"); $Scenarios = 'rename-dialog' }
    elseif (!$Memory) { $sets = @(if ($Peer) { 'peer' }; if ($Live) { $kind }) }
    # The order alternates, so that drift during the day does not favour one side.
    $order = if ($Round % 2) { 'm7','candidate' } else { 'candidate','m7' }
    # Dialogs alternate Rounds times within one call.
    $turns = if ($Dialog) { 1..$Rounds } else { @($Round) }
    foreach ($turn in $turns) {
        if ($Dialog) { $order = if ($turn % 2) { 'm7','candidate' } else { 'candidate','m7' } }
        foreach ($name in $order) {
            if ($Only -and $Only -ne $name) { continue }
            foreach ($set in $sets) {
                $run = [guid]::NewGuid().ToString('N')
                $env:LAPIS_ISO_RUN = $run
                $seed = Get-Random -Minimum 1 -Maximum 2147483647
                $env:LAPIS_ISO_SEED = "$seed"
                $base = "$runs/$set-$name-r$turn-$run"
                $record = [ordered]@{
                    run=$run; set=$set; variant=$name; round=$turn; attempts=$Attempts
                    seed=$seed; scenarios=$Scenarios; status='started'
                }
                Save-Text "$base.json" ($record | ConvertTo-Json)
                $list = @('-c',"$runs/cfg-$run","$turn","$Attempts","$base.csv")
                if ($set -like '*peer') { $list = @('--peer') + $list } else { $list = @('--live') + $list + @($Live,"$([int][bool]$Index)") }
                if ($Scenarios) { $list += $Scenarios }
                try {
                    Invoke-Harness $name "$base.log" $list
                    $record.csv = (Get-FileHash "$base.csv").Hash
                    $record.log = (Get-FileHash "$base.log").Hash
                    $record.status = 'complete'
                } catch {
                    $record.status = 'failed'
                    $record.error = "$_"
                    throw
                } finally {
                    Save-Text "$base.json" ($record | ConvertTo-Json)
                }
            }
        }
    }
    if ($Report) {
        $kind = if ($Dialog) { @('--dialog') } elseif ($Memory) { @('--memory') } else { @() }
        $also = if ($Scenarios -and !$Dialog -and !$Memory) { @("--also",$Scenarios) } else { @() }
        $code = Invoke-Native (Get-Command $Python).Source (@('-I','-B',"$tests/report_isolation.py",$runs,"$Rounds") + $kind + $also) "$runs/report.md"
        Get-Content "$runs/report.md"
        if ($code) { throw 'Isolation evidence rejected' }
    }
} finally {
    $env:Path = $path
    foreach ($name in 'RUN','SEED','REFLIMIT','NODE','PYRIGHT') { Remove-Item "Env:LAPIS_ISO_$name" -ErrorAction SilentlyContinue }
    Pop-Location
}
