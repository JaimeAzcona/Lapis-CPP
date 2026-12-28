# M8.3a isolation gate: the same harness on the unmodified M7 sources and on this tree.
# -SelfTest builds and runs the tests of the harness itself. -Build compiles both
# benches. -Peer runs the matrix against the test peer, -Live against clangd or
# Pyright, -Trace compares foreground event traces. -Report checks all rounds in
# OutputDir and applies the frozen rules.
# Separate from the gate, each in its own folder below OutputDir:
#   -Dialog    opens the rename dialog without a graph, M7 and candidate in turns
#   -Form      typing in the real main form while another program changes files: M7, the
#              candidate without the watch and the graph, and with both, in turns
#   -Memory    the real memory of large editor replies beside the estimate
#   -TickSteps with -Build, -Peer or -Live: times the steps of a graph tick
# With -Report these name one part to report. Exit code 0: everything passed, 3: some
# graph methods are not eligible, 4: a row needs a ruling, 1: anything else.
# Everything runs on a hidden desktop. The matrix is in docs/milestones/M8_3A_HANDOFF.md.
param(
    [string]$M7Source = 'third_party/out/m83/m7/Source',
    [string]$OutputDir = 'third_party/out/m83/gate',
    [string]$Hidden = 'third_party/out/HiddenDesktop.exe',
    [switch]$SelfTest, [switch]$Build, [switch]$QualProbe, [switch]$TickSteps, [switch]$Trace, [switch]$Peer, [switch]$Report,
    [switch]$Dialog, [switch]$Memory, [switch]$Form,
    # Capture a separate native lifecycle trace for each measured process.
    [switch]$NativeEvidence,
    [ValidateSet('','m7','graph-off','graph-on')][string]$Arm = '',
    [switch]$EditedDiagnostics,
    [ValidateSet('','cpp','c','py')][string]$Live = '', [switch]$Index,
    # clangd with the reference limit of the product instead of complete lists.
    [switch]$ProductLimit,
    [string]$Scenarios = '', [ValidateRange(1,10)][int]$Round = 1,
    [ValidateRange(1,2000)][int]$Attempts = 40, [ValidateRange(1,86400)][int]$Seconds = 7200,
    [ValidateRange(1,10)][int]$Rounds = 3,
    # The manifest of a campaign. Each receipt then names it.
    [string]$Manifest = '',
    [ValidatePattern('^IsolationGate(?:-[0-9a-f]{32})?$')][string]$BuildName = 'IsolationGate',
    [ValidateSet('','m7','candidate')][string]$Only = '',
    [string]$Python = 'python', [string]$Node = '', [string]$Pyright = ''
)
$ErrorActionPreference = 'Stop'
if ($Node) { $Node = (Resolve-Path -LiteralPath $Node).ProviderPath }
if ($Pyright) { $Pyright = (Resolve-Path -LiteralPath $Pyright).ProviderPath }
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
# A measurement beside a campaign would spoil both.
$other = $null
if (!$env:LAPIS_CAMPAIGN -and [Threading.Mutex]::TryOpenExisting('Local\LapisIsolationCampaign', [ref]$other)) {
    $other.Dispose()
    throw 'A campaign is running'
}
if (!('LapisCampaign' -as [type])) { Add-Type -Path "$PSScriptRoot\CampaignTools.cs" }
$result = 0
$previousLifecycleTrace = $env:LAPIS_LIFECYCLE_TRACE
$previousNativeInputs = $env:LAPIS_NATIVE_INPUTS
$previousArm = $env:LAPIS_ISO_ARM
$previousEditedDiagnostics = $env:LAPIS_ISO_EDIT_DIAGNOSTICS
if ($Arm) {
    $variant = if ($Arm -eq 'm7') { 'm7' } else { 'candidate' }
    if (!$Live -or $Peer -or $Dialog -or $Memory -or $Form -or $Report -or $Only -ne $variant -or
        ($env:LAPIS_POLICY_FIXED_PRESSURE -ne '1' -and
         !($env:LAPIS_POLICY_NATURAL -eq '1' -and $Scenarios -eq 'stream'))) {
        throw 'Separate arms require fixed-pressure live or natural stream'
    }
    $env:LAPIS_ISO_ARM = $Arm
} else { $env:LAPIS_ISO_ARM = '' }
if ($EditedDiagnostics -and (!$Arm -or $Scenarios -ne 'edit-incoming' -or $env:LAPIS_POLICY_FIXED_PRESSURE -ne '1')) {
    throw 'Edited diagnostics requires a separate fixed-pressure edit-incoming arm'
}
$env:LAPIS_ISO_EDIT_DIAGNOSTICS = if ($EditedDiagnostics) { '1' } else { '' }
if ($NativeEvidence) { $env:LAPIS_NATIVE_INPUTS = '1' }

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
    $buildRoot = "$root/third_party/out/$BuildName" + $(if ($TickSteps) { 'Steps' })
    # Runs that are no evidence for the gate stay out of its folder.
    $runs = $OutputDir
    if ($TickSteps) { $runs = "$OutputDir/steps" } elseif ($Dialog) { $runs = "$OutputDir/dialog" } elseif ($Memory) { $runs = "$OutputDir/memory" } elseif ($Form) { $runs = "$OutputDir/form" }
    New-Item -ItemType Directory -Force $runs | Out-Null
    $sdk = "$root/third_party/lazarus/sdk/{app}"; $bin = "$sdk/fpc/3.2.2/bin/x86_64-win64"
    $tests = "$root/tests/lazarus"
    $manifestHash = if ($Manifest) { (Get-FileHash -LiteralPath $Manifest).Hash } else { '' }
    # What a receipt says about its origin.
    function Get-Origin([string]$Name, [string]$Server) {
        $program = "$Name$(if ($TickSteps) { '-steps' })"
        $bench = "$buildRoot-$Name/IsolationBench.exe"
        $files = switch ($Server) {
            'clangd' { "$root/third_party/toolchains/llvm-mingw/bin/clangd.exe" }
            'pyright' { (Split-Path $Pyright), $Node }
            default { $bench }
        }
        [ordered]@{
            program = $program; bench = (Get-FileHash $bench).Hash; manifest = $manifestHash
            servername = $(if ($Server) { $Server } else { "peer-$program" }); server = [LapisCampaign]::Hash([string[]]@($files))
        }
    }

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
        if ($QualProbe -and $TickSteps) { throw 'QualProbe and TickSteps require separate builds' }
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
            $define = @(if ($name -eq 'm7') { '-dCONTROL' } else { '-dCANDIDATE'; if ($TickSteps) { '-dTICKSTEPS' }; if ($QualProbe) { '-dLAPIS_QUAL_TICKS' } })
            $list = @('-Mdelphi','-FcUTF8','-B','-gl','-vw-n-h-') + $define + @("-Fu$out/probe","-Fu$tree","-Fu$tree/Lazarus","-Fi$tree","-Fu$tests") +
                $packages + @("-FU$out/units","-FE$out","$tests/IsolationBench.lpr")
            $code = Invoke-Native "$bin/fpc.exe" $list "$out/build.log"
            Select-String "$out/build.log" -Pattern 'Error|Fatal|lines compiled' | ForEach-Object Line
            if ($code) { throw "Cannot build the $name harness" }
        }
        $env:Path = $path
    }
    function Invoke-Harness([string]$Name, [string]$Log, [string[]]$List) {
        $script:harness = $null # its exit code, for the receipt
        $exe = (Resolve-Path "$buildRoot-$Name/IsolationBench.exe").Path
        $clock = [Diagnostics.Stopwatch]::StartNew()
        $code = Invoke-Native $Hidden @("$Seconds", (Join-Arguments (@($exe) + $List))) $Log
        $text = @(Get-Content $Log)
        $script:harness = $code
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
        Invoke-Harness m7 "$OutputDir/trace-m7.log" @('--trace','-c',"$OutputDir/cfg-trace","$OutputDir/trace-m7.txt",'0')
        Invoke-Harness candidate "$OutputDir/trace-off.log" @('--trace','-c',"$OutputDir/cfg-trace","$OutputDir/trace-off.txt",'0')
        Invoke-Harness candidate "$OutputDir/trace-graph.log" @('--trace','-c',"$OutputDir/cfg-trace","$OutputDir/trace-graph.txt",'1')
        $hashes = 'm7','off','graph' | ForEach-Object { (Get-FileHash "$OutputDir/trace-$_.txt").Hash }
        if (@($hashes | Select-Object -Unique).Count -ne 1) {
            foreach ($other in 'off','graph') {
                Compare-Object (Get-Content "$OutputDir/trace-m7.txt") (Get-Content "$OutputDir/trace-$other.txt") | Select-Object -First 20 | Out-String
            }
            throw 'Foreground traces differ'
        }
        "Foreground traces are identical: M7, graph off, graph on ($(@(Get-Content "$OutputDir/trace-m7.txt").Count) lines)"
    }
    # A failed run does not keep the others from their turn. It is reported at the end.
    $failed = @()
    if ($Memory -and !$Report) {
        $cases = '8m-locations','32m-wide','most-wide','8m-locations-graph','32m-wide-graph','most-wide-graph',
            '32m-locations','63m-locations','65m-wide','32m-locations-graph'
        if ($Scenarios) { $cases = $Scenarios.Split(',') }
        foreach ($case in $cases) {
            $run = [guid]::NewGuid().ToString('N'); $base = "$runs/$case-candidate-r$Round-$run"
            $record = [ordered]@{ run=$run; set=$case; variant='candidate'; round=$Round; status='started' } + (Get-Origin candidate '')
            Save-Text "$base.json" ($record | ConvertTo-Json)
            try {
                Invoke-Harness candidate "$base.log" @('--memory','-c',"$runs/cfg-$run",$case)
                $record.log = (Get-FileHash "$base.log").Hash
                $record.status = 'complete'
            } catch { $record.status = 'failed'; $record.exit = $script:harness; $record.error = "$_"; $failed += "$_"; "$_" }
            Save-Text "$base.json" ($record | ConvertTo-Json)
        }
    }
    $env:LAPIS_ISO_NODE = $Node; $env:LAPIS_ISO_PYRIGHT = $Pyright
    if ($Form -and !$Report) {
        $conditions = 'm7','off','candidate'
        foreach ($turn in 1..$Rounds) { foreach ($scenario in $Scenarios.Split(',')) { foreach ($place in 0..2) {
            # In three rounds each condition is at each place once.
            $condition = $conditions[($place + $turn - 1) % 3]; $name = if ($condition -eq 'm7') { 'm7' } else { 'candidate' }
            $run = [guid]::NewGuid().ToString('N'); $set = "form-live-$Live-$scenario"; $base = "$runs/$set-$condition-r$turn-$run"
            $env:LAPIS_ISO_RUN = $run; $env:LAPIS_ISO_SEED = "$(1000 + $turn)" # the same files for all three
            $record = [ordered]@{ run=$run; set=$set; variant=$name; condition=$condition; round=$turn; place=$place + 1; attempts=$Attempts
                begun=(Get-Date -Format o); status='started' } + (Get-Origin $name $(if ($Live -eq 'py') { 'pyright' } else { 'clangd' }))
            Save-Text "$base.json" ($record | ConvertTo-Json)
            try {
                Invoke-Harness $name "$base.log" @('--files','-c',"$runs/cfg-$run","$turn","$Attempts","$base.csv",$Live,$scenario,$condition)
                $record.csv = (Get-FileHash "$base.csv").Hash
                $record.log = (Get-FileHash "$base.log").Hash
                $record.writer = (Get-FileHash "$base.writer.log").Hash
                $record.status = 'complete'
                # Thousands of made-up files.
                Remove-Item -LiteralPath "$runs/cfg-$run" -Recurse -Force -ErrorAction SilentlyContinue
            } catch { $record.status = 'failed'; $record.exit = $script:harness; $record.error = "$_"; $failed += "$_"; "$_" }
            Save-Text "$base.json" ($record | ConvertTo-Json)
        } } }
    }
    $sets = @()
    $kind = if ($Live) { "live-$Live-$([int][bool]$Index)" + $(if ($ProductLimit) { '-product' }) } else { 'peer' }
    if ($Report) { }
    elseif ($Dialog) { $sets = @("dialog-$kind"); $Scenarios = 'rename-dialog' }
    elseif (!$Memory -and !$Form) { $sets = @(if ($Peer) { 'peer' }; if ($Live) { $kind }) }
    # The order alternates, so that drift during the day does not favour one side. Three
    # rounds cannot be shared equally by two programs, so half of the live lanes begin
    # with the other one. The report requires this order.
    $swapped = 'live-cpp-0','live-c-1','live-cpp-1-product'
    $order = if (($Round + [int]($swapped -contains $kind)) % 2) { 'm7','candidate' } else { 'candidate','m7' }
    # Dialogs alternate Rounds times within one call.
    $turns = if ($Dialog) { 1..$Rounds } else { @($Round) }
    $position = 0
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
                if ($NativeEvidence) { $env:LAPIS_LIFECYCLE_TRACE = "$base.lifecycle.jsonl" }
                $record = [ordered]@{
                    run=$run; set=$set; variant=$name; arm=$Arm; edited_diagnostics=[bool]$EditedDiagnostics; round=$turn; attempts=$Attempts
                    seed=$seed; scenarios=$Scenarios; position=++$position; begun=(Get-Date -Format s); status='started'
                } + (Get-Origin $name $(if ($set -like '*peer') { '' } elseif ($Live -eq 'py') { 'pyright' } else { 'clangd' }))
                Save-Text "$base.json" ($record | ConvertTo-Json)
                $list = @('-c',"$runs/cfg-$run","$turn","$Attempts","$base.csv")
                if ($set -like '*peer') { $list = @('--peer') + $list } else { $list = @('--live') + $list + @($Live,"$([int][bool]$Index)") }
                if ($Scenarios) { $list += $Scenarios }
                try {
                    Invoke-Harness $name "$base.log" $list
                    $record.csv = (Get-FileHash "$base.csv").Hash
                    $record.log = (Get-FileHash "$base.log").Hash
                    if ($NativeEvidence) {
                        if (!(Test-Path -LiteralPath "$base.lifecycle.jsonl" -PathType Leaf)) {
                            throw 'Missing native lifecycle trace'
                        }
                        $record.lifecycle = (Get-FileHash -LiteralPath "$base.lifecycle.jsonl").Hash
                        if (!(Test-Path -LiteralPath "$base.lifecycle.jsonl.work.jsonl" -PathType Leaf)) {
                            throw 'Missing native client work trace'
                        }
                        $record.client_work = (Get-FileHash -LiteralPath "$base.lifecycle.jsonl.work.jsonl").Hash
                    }
                    $record.status = 'complete'
                } catch {
                    $record.status = 'failed'
                    $record.exit = $script:harness
                    $record.error = "$_"
                    $failed += "$_"
                    "$_"
                } finally {
                    Save-Text "$base.json" ($record | ConvertTo-Json)
                }
            }
        }
    }
    if ($failed) { throw "$($failed.Count) run(s) failed: $($failed -join ' | ')" }
    if ($Report) {
        $kind = if ($Dialog) { @('--dialog') } elseif ($Memory) { @('--memory') } elseif ($Form) { @('--form') } elseif ($TickSteps) { @('--ticks') } else { @() }
        # An earlier report is evidence, too.
        $file = "$runs/report.md"; $n = 1
        while (Test-Path -LiteralPath $file) { $n++; $file = "$runs/report-$n.md" }
        $result = Invoke-Native (Get-Command $Python).Source (@('-I','-B',"$tests/report_isolation.py",$runs) + $kind) $file
        Get-Content $file
    }
} finally {
    $env:Path = $path
    if ($NativeEvidence) {
        $env:LAPIS_LIFECYCLE_TRACE = $previousLifecycleTrace
        $env:LAPIS_NATIVE_INPUTS = $previousNativeInputs
    }
    $env:LAPIS_ISO_ARM = $previousArm
    $env:LAPIS_ISO_EDIT_DIAGNOSTICS = $previousEditedDiagnostics
    foreach ($name in 'RUN','SEED','REFLIMIT','NODE','PYRIGHT') { Remove-Item "Env:LAPIS_ISO_$name" -ErrorAction SilentlyContinue }
    Pop-Location
}
exit $result
