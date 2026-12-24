# M8.3a isolation gate: the same harness on the unmodified M7 sources and on this tree.
# -Build compiles both. -Peer runs the frozen matrix against the test peer, -Live
# against clangd or Pyright, -Trace compares foreground event traces.
# -Report joins the CSV files of all rounds and applies the frozen rules.
# Everything runs on a hidden desktop. The matrix is in docs/milestones/M8_3A_HANDOFF.md.
param(
    [string]$M7Source = 'third_party/out/m83/m7/Source',
    [string]$OutputDir = 'third_party/out/m83/gate',
    [string]$Hidden = 'third_party/out/HiddenDesktop.exe',
    [switch]$Build, [switch]$TickSteps, [switch]$Trace, [switch]$Peer, [switch]$Report,
    [ValidateSet('','cpp','c','py')][string]$Live = '', [switch]$Index,
    [string]$Scenarios = '', [ValidateRange(1,10)][int]$Round = 1,
    [ValidateRange(1,2000)][int]$Attempts = 40, [ValidateRange(1,86400)][int]$Seconds = 7200,
    [ValidateSet(3,8,9,10)][int]$Rounds = 3,
    [ValidateSet('','m7','candidate')][string]$Only = '',
    [string]$Python = 'python', [string]$Node = '', [string]$Pyright = ''
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot | Split-Path -Parent
Push-Location $root
try {
    $trees = @{ m7 = $M7Source; candidate = 'Source' }
    $OutputDir = (New-Item -ItemType Directory -Force $OutputDir).FullName
    if ($Scenarios -and $Scenarios -cnotmatch '^[a-z0-9-]+(,[a-z0-9-]+)*$') { throw 'Invalid scenario list' }
    $buildRoot = if ($TickSteps) { "$OutputDir/diagnostic" } else { "$OutputDir/build" }
    if ($Build) {
        $sdk = "$root/third_party/lazarus/sdk/{app}"; $bin = "$sdk/fpc/3.2.2/bin/x86_64-win64"; $old = $env:Path
        $env:Path = "$bin;$sdk;$env:Path"
        foreach ($name in 'm7','candidate') {
            $out = "$buildRoot/$name"; $tree = $trees[$name]
            New-Item -ItemType Directory -Force "$out/units" | Out-Null
            & "$PSScriptRoot/New-IsolationProbe.ps1" -Tree $tree -OutDir "$out/probe" -Control:($name -eq 'm7')
            # Resolve the shared palette inside the disposable build only.
            $res = (Resolve-Path 'third_party/out/LapisPalette.res').Path
            $palette = [IO.File]::ReadAllText((Resolve-Path "$tree/Lazarus/LclPalette.pas").Path)
            [IO.File]::WriteAllText("$out/probe/LclPalette.pas", $palette.Replace('../../third_party/out/LapisPalette.res', "'$res'"))
            $packages = 'components/lazutils/lib','lcl/units','components/synedit/units','components/lazcontrols/lib','components/freetype/lib','components/datetimectrls/lib' |
                ForEach-Object { "-Fu$sdk/$_/x86_64-win64"; "-Fu$sdk/$_/x86_64-win64/win32" }
            $define = if ($name -eq 'm7') { '-dCONTROL' } else { '-dCANDIDATE' }
            if ($TickSteps -and $name -eq 'candidate') {
                # Instrument only a private diagnostic build. Refuse ambiguous
                # anchors so upstream Tick changes force a fresh review.
                $unit = [IO.File]::ReadAllText((Resolve-Path "$tree/Lazarus/SpiderBroker.pas").Path)
                foreach ($patch in @(
                    @('uses fpjson, FpcJsonAccess,', 'uses IsolationSteps, fpjson, FpcJsonAccess,'),
                    @('    Collect;', '    Collect; StepMark(1);'),
                    @('Work := Choose(Session, Why);', 'Work := Choose(Session, Why); StepMark(2);'),
                    @('if Work <> nil then Start(Work, Session);', 'if Work <> nil then Start(Work, Session); StepMark(3);')
                )) {
                    if ([regex]::Matches($unit, [regex]::Escape($patch[0])).Count -ne 1) { throw "Check Tick hook $($patch[0])" }
                    $unit = $unit.Replace($patch[0], $patch[1])
                }
                [IO.File]::WriteAllText("$out/probe/SpiderBroker.pas", $unit)
                $define = '-dTICKSTEPS','-dCANDIDATE'
            }
            & "$bin/fpc.exe" -Mdelphi -FcUTF8 -B -gl -vw-n-h- $define "-Fu$out/probe" "-Fu$tree" "-Fu$tree/Lazarus" "-Fi$tree" -Futests/lazarus $packages "-FU$out/units" "-FE$out" tests/lazarus/IsolationBench.lpr 2>&1 | Out-File -Encoding utf8NoBOM "$OutputDir/build-$name.log"
            $code = $LASTEXITCODE
            Select-String "$OutputDir/build-$name.log" -Pattern 'Error|Fatal|lines compiled' | ForEach-Object Line
            if ($code) { throw "Cannot build the $name harness" }
        }
        $env:Path = $old
    }
    function Invoke-Harness([string]$Name, [string]$Log, [string]$Arguments) {
        $exe = (Resolve-Path "$buildRoot/$Name/IsolationBench.exe").Path
        $clock = [Diagnostics.Stopwatch]::StartNew()
        & $Hidden $Seconds "`"$exe`" $Arguments" 2>&1 | Out-File -Encoding utf8NoBOM $Log
        $code = $LASTEXITCODE
        $text = @(Get-Content $Log)
        "$Name exit=$LASTEXITCODE s=$([int]$clock.Elapsed.TotalSeconds) $(($text | Where-Object { $_ -match '^(FAIL|rows|graph|slices|load|DONE)' }) -join ' | ')"
        if ($code -ne 0 -or $text -notcontains 'DONE' -or ($text -match '^(FAIL|TIMEOUT)')) { throw "The $Name harness failed, see $Log" }
    }
    if ($Trace) {
        $env:LAPIS_PEER_LOG = ''
        Invoke-Harness m7 "$OutputDir/trace-m7.log" "--trace -c `"$OutputDir`" `"$OutputDir/trace-m7.txt`" 0"
        Invoke-Harness candidate "$OutputDir/trace-off.log" "--trace -c `"$OutputDir`" `"$OutputDir/trace-off.txt`" 0"
        Invoke-Harness candidate "$OutputDir/trace-graph.log" "--trace -c `"$OutputDir`" `"$OutputDir/trace-graph.txt`" 1"
        $hashes = 'm7','off','graph' | ForEach-Object { (Get-FileHash "$OutputDir/trace-$_.txt").Hash }
        if (@($hashes | Select-Object -Unique).Count -ne 1) {
            Compare-Object (Get-Content "$OutputDir/trace-m7.txt") (Get-Content "$OutputDir/trace-graph.txt") | Select-Object -First 20 | Out-String
            throw 'Foreground traces differ'
        }
        "Foreground traces are identical: M7, graph off, graph on ($(@(Get-Content "$OutputDir/trace-m7.txt").Count) lines)"
    }
    $env:LAPIS_ISO_NODE = $Node; $env:LAPIS_ISO_PYRIGHT = $Pyright
    # The order alternates, so that drift during the day does not favour one side.
    $order = if ($Round % 2) { 'm7','candidate' } else { 'candidate','m7' }
    foreach ($name in $order) {
        if ($Only -and $Only -ne $name) { continue }
        foreach ($set in @($(if ($Peer) { 'peer' }), $(if ($Live) { "live-$Live-$([int][bool]$Index)" }))) {
            if (!$set) { continue }
            $run = [guid]::NewGuid().ToString('N')
            $env:LAPIS_ISO_RUN = $run
            $seed = Get-Random -Minimum 1 -Maximum 2147483647
            $env:LAPIS_ISO_SEED = "$seed"
            $base = "$OutputDir/$set-$name-r$Round-$run"
            $record = [ordered]@{
                run=$run; set=$set; variant=$name; round=$Round; attempts=$Attempts
                seed=$seed; scenarios=$Scenarios; status='started'
            }
            $record | ConvertTo-Json | Set-Content "$base.json" -Encoding utf8NoBOM
            $argsLine = "-c `"$OutputDir/cfg-$run`" $Round $Attempts `"$base.csv`""
            try {
                if ($set -eq 'peer') {
                    Invoke-Harness $name "$base.log" "--peer $argsLine $Scenarios"
                } else {
                    Invoke-Harness $name "$base.log" "--live $argsLine $Live $([int][bool]$Index) $Scenarios"
                }
                $record.csv = (Get-FileHash "$base.csv").Hash
                $record.log = (Get-FileHash "$base.log").Hash
                $record.status = 'complete'
            } catch {
                $record.status = 'failed'
                $record.error = "$_"
                throw
            } finally {
                $record | ConvertTo-Json | Set-Content "$base.json" -Encoding utf8NoBOM
            }
        }
    }
    if ($Report) {
        & $Python -I -B "$PSScriptRoot/report_isolation.py" $OutputDir $Rounds
        if ($LASTEXITCODE) { throw 'Isolation evidence rejected' }
    }
} finally { Pop-Location }
