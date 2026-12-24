# M8.3a isolation gate: the same harness on the unmodified M7 sources and on this tree.
# -Build compiles both. -Peer runs the frozen matrix against the test peer, -Live
# against clangd or Pyright, -Trace compares foreground event traces.
# -Report joins the CSV files of all rounds and applies the frozen rules.
# Everything runs on a hidden desktop. The matrix is in docs/milestones/M8_3A_HANDOFF.md.
param(
    [string]$M7Source = 'third_party/out/m83/m7/Source',
    [string]$OutputDir = 'third_party/out/m83/gate',
    [string]$Hidden = 'third_party/out/m82/hidden/HiddenDesktop.exe',
    [switch]$Build, [switch]$Trace, [switch]$Peer, [switch]$Report,
    [ValidateSet('','cpp','c','py')][string]$Live = '', [switch]$Index,
    [string]$Scenarios = '', [int]$Round = 1, [int]$Attempts = 40, [int]$Seconds = 550,
    [ValidateSet('','m7','candidate')][string]$Only = '',
    [string]$Node = '', [string]$Pyright = ''
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot | Split-Path -Parent
Push-Location $root
try {
    $trees = @{ m7 = $M7Source; candidate = 'Source' }
    New-Item -ItemType Directory -Force $OutputDir | Out-Null
    if ($Build) {
        $sdk = "$root/third_party/lazarus/sdk/{app}"; $bin = "$sdk/fpc/3.2.2/bin/x86_64-win64"; $old = $env:Path
        $env:Path = "$bin;$sdk;$env:Path"
        foreach ($name in 'm7','candidate') {
            $out = "$root/third_party/out/Isolation-$name"; $tree = $trees[$name]
            New-Item -ItemType Directory -Force "$out/units" | Out-Null
            $packages = 'components/lazutils/lib','lcl/units','components/synedit/units','components/lazcontrols/lib','components/freetype/lib','components/datetimectrls/lib' |
                ForEach-Object { "-Fu$sdk/$_/x86_64-win64"; "-Fu$sdk/$_/x86_64-win64/win32" }
            $define = if ($name -eq 'm7') { '-dCONTROL' } else { '-dCANDIDATE' }
            & "$bin/fpc.exe" -Mdelphi -FcUTF8 -B -gl -vw-n-h- $define "-Fu$tree" "-Fu$tree/Lazarus" "-Fi$tree" -Futests/lazarus $packages "-FU$out/units" "-FE$out" tests/lazarus/IsolationBench.lpr *> "$OutputDir/build-$name.log"
            $code = $LASTEXITCODE
            Select-String "$OutputDir/build-$name.log" -Pattern 'Error|Fatal|lines compiled' | ForEach-Object Line
            if ($code) { throw "Cannot build the $name harness" }
        }
        $env:Path = $old
    }
    function Invoke-Harness([string]$Name, [string]$Log, [string]$Arguments) {
        $exe = (Resolve-Path "third_party/out/Isolation-$Name/IsolationBench.exe").Path
        # A failed run must not leave the rows of an earlier one.
        Remove-Item ($Log -replace "\.log$",".csv") -ErrorAction SilentlyContinue
        # Nor its recovery files: the IDE would ask about them.
        if ($Arguments -match '-c "([^"]+/cfg-[^"/]+)"') { Remove-Item $Matches[1] -Recurse -Force -ErrorAction SilentlyContinue }
        $clock = [Diagnostics.Stopwatch]::StartNew()
        & $Hidden $Seconds "`"$exe`" $Arguments" *> $Log
        $text = Get-Content $Log
        "$Name exit=$LASTEXITCODE s=$([int]$clock.Elapsed.TotalSeconds) $(($text | Where-Object { $_ -match '^(FAIL|rows|graph|slices|load|DONE)' }) -join ' | ')"
        if ($text -notcontains 'DONE') { throw "The $Name harness failed, see $Log" }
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
        if ($Peer) {
            $id = "peer-$name-r$Round" + $(if ($Scenarios) { '-' + ($Scenarios -replace ',','_') })
            Invoke-Harness $name "$OutputDir/$id.log" "--peer -c `"$OutputDir/cfg-$name`" $Round $Attempts `"$OutputDir/$id.csv`" $Scenarios"
        }
        if ($Live) {
            $id = "live-$Live-$([int][bool]$Index)-$name-r$Round"
            if ($Scenarios) { $id += '-' + ($Scenarios -replace ',','_') }
            Invoke-Harness $name "$OutputDir/$id.log" "--live -c `"$OutputDir/cfg-$Live-$([int][bool]$Index)-$name`" $Round $Attempts `"$OutputDir/$id.csv`" $Live $([int][bool]$Index) $Scenarios"
        }
    }
    if ($Report) {
        function P95($v) { $s = @($v | Sort-Object); $s[[Math]::Ceiling(0.95 * $s.Count) - 1] }
        $culture = [Globalization.CultureInfo]::InvariantCulture
        $failed = 0
        foreach ($set in 'peer','live-cpp-0','live-cpp-1','live-c-0','live-c-1','live-py-0') {
            $groups = @{}; $stalls = @{}; $long = @{}
            foreach ($file in Get-ChildItem $OutputDir -Filter "$set-*.csv") {
                foreach ($line in [IO.File]::ReadLines($file.FullName)) {
                    $f = $line.Split(',')
                    # An attempt without graph work under way is no evidence of anything.
                    if (($f[2] -notmatch 'off$') -and $f[7] -ne '1') { continue }
                    $key = "$($f[0])|$($f[2])|$($f[3])"
                    if (!$groups[$key]) { $groups[$key] = [Collections.Generic.List[double]]::new() }
                    $groups[$key].Add([double]::Parse($f[5], $culture))
                    $stall = [double]::Parse($f[6], $culture)
                    $stalls[$key] = [Math]::Max([double]$stalls[$key], $stall)
                    if ($stall -gt 50) {
                        if (!$long[$key]) { $long[$key] = 0, 0 }
                        $long[$key][0]++
                        # Begun before the command, while its name dialog was opening.
                        if ($f[3] -notlike 'type*' -and [double]::Parse($f[-2], $culture) -lt 0) { $long[$key][1]++ }
                    }
                }
            }
            if (!$groups.Count) { ''; "### $set"; ''; 'No data'; $failed++; continue }
            ''; "### $set"; ''
            '| Scenario | Command | n | M7 p95 | Graph off p95 | Graph on p50 / p95 / max | Increase | Limit | Result | Longest stall M7 / off / on | Over 50 ms, in brackets begun before the command | M7 unprotected p95 (n) |'
            '| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | --- | ---: | ---: | ---: |'
            foreach ($key in ($groups.Keys | Where-Object { $_ -like 'candidate|*' } | Sort-Object)) {
                $null, $scenario, $op = $key.Split('|')
                $base = if ($scenario -like 'edit-*') { 'edit-off' } elseif ($scenario -like 'burst-*') { 'burst-off' } else { 'off' }
                $m7 = $groups["m7|$base|$op"]; $off = $groups["candidate|$base|$op"]; $on = $groups[$key]
                if (!$m7 -or !$off) { "| $scenario | $op | no control |"; $failed++; continue }
                $a = P95 $m7; $b = P95 $off; $c = P95 $on; $sorted = @($on | Sort-Object)
                $low = [Math]::Min($a, $b)
                $limit = if ($op -like 'type*') { 2 } else { [Math]::Max(20, 0.1 * $low) }
                $n = [Math]::Min([Math]::Min($m7.Count, $off.Count), $on.Count)
                $verdict = if ($n -lt 100) { 'too few' } elseif (($op -like 'type*' -and $sorted[-1] -gt 50) -or $stalls[$key] -gt 50) { 'stall' } elseif ($c - $low -le $limit) { 'pass' } else { 'over' }
                if ($scenario -eq 'delay40') { $verdict = "($verdict)" } elseif ($verdict -ne 'pass') { $failed++ }
                $naive = $groups["m7|$scenario|$op"]
                $before = if ($naive -and $scenario -notmatch 'off$') { '{0:n1} ({1})' -f (P95 $naive), $naive.Count } else { '' }
                '| {0} | {1} | {2} | {3:n1} | {4:n1} | {5:n1} / {6:n1} / {7:n1} | {8:n1} | {9:n1} | {10} | {12:n0} / {13:n0} / {14:n0} | {15} | {11} |' -f $scenario, $op, $n, $a, $b,
                    $sorted[[Math]::Ceiling(0.5 * $sorted.Count) - 1], $c, $sorted[-1], ($c - $low), $limit, $verdict, $before,
                    $stalls["m7|$base|$op"], $stalls["candidate|$base|$op"], $stalls[$key],
                    (("m7|$base|$op", "candidate|$base|$op", $key | ForEach-Object { if ($long[$_]) { '{0} ({1})' -f $long[$_] } else { '0' } }) -join ' / ')
            }
            # The graph's own work on the UI thread, beside a fixed slice of 0.1 ms that also runs in M7.
            $sum = @{}
            foreach ($file in Get-ChildItem $OutputDir -Filter "$set-*.log") {
                $side = if ($file.Name -like "$set-m7-*") { 'M7' } else { 'candidate' }
                foreach ($hit in Select-String $file.FullName -Pattern 'slices \S+ witness (\d+) over2=(\d+) over8=(\d+) longest=(\S+) ticks (\d+) over2=(\d+) over8=(\d+) longest=(\S+)') {
                    $v = @($hit.Matches[0].Groups | Select-Object -Skip 1 | ForEach-Object { [double]::Parse($_.Value, $culture) })
                    foreach ($part in @("fixed slice, $side", 0), @("graph ticks, $side", 4)) {
                        if (!$v[$part[1]]) { continue }
                        if (!$sum[$part[0]]) { $sum[$part[0]] = 0.0, 0.0, 0.0, 0.0 }
                        $t = $sum[$part[0]]; $k = $part[1]
                        $t[0] += $v[$k]; $t[1] += $v[$k + 1]; $t[2] += $v[$k + 2]; $t[3] = [Math]::Max($t[3], $v[$k + 3])
                    }
                }
            }
            ''
            foreach ($name in $sum.Keys | Sort-Object) { '- {0}: {1:n0}, over 2 ms {2}, over 8 ms {3}, longest {4:n1} ms' -f (@($name) + $sum[$name]) }
            if (!$sum['graph ticks, candidate']) { '- No graph ticks were timed'; $failed++ }
            elseif ($sum['graph ticks, candidate'][2]) { '- The limit of 8 ms for a graph tick is exceeded'; $failed++ }
        }
        ''; "Rows not passing: $failed"
    }
} finally { Pop-Location }
