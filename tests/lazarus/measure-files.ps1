# What it costs the editor when other programs change files, with the real clangd
# and Pyright. Shows no window. Not a part of the isolation gate, but with its limits.
#   -SelfTest  tests the check of the results with made-up ones
#   -Build     builds FileLoadBench against the M7 sources and against this tree
#   -Run       makes the runs that are missing in OutputDir, one after the other
#   -Report    checks them all. Ends with 0 only if every one is there and within the limits
# Conditions: m7 (nobody tells the servers), m7-told (the harness does, with the smallest
# message that is right), off (this tree without the watch), candidate. The candidate is
# judged against m7-told, the others are only shown.
# All rounds of a row are judged together, rounds times attempts must be at least 100.
# With four rounds each condition runs once at each place of the order.
# Limits for threads and handles are this script's own check for leaks, not limits of the gate.
param(
    [string]$OutputDir = 'third_party/out/file-load/results',
    [string]$BuildDir = 'third_party/out/file-load',
    [string]$M7Commit = '789d3fd',
    [string]$PythonTools = '',
    [string]$Manifest = '',
    [switch]$SelfTest, [switch]$Build, [switch]$Run, [switch]$Report,
    [string]$Kinds = 'cpp,py',
    [string]$Scenarios = 'quiet,build,save,burst,switch,steady',
    [string]$Conditions = 'm7,m7-told,off,candidate',
    [ValidateRange(1,10)][int]$Rounds = 1,
    [ValidateRange(1,2000)][int]$Attempts = 100,
    [ValidateRange(10,7200)][int]$Seconds = 1800
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot | Split-Path -Parent
function Save-Text([string]$Path, [string]$Text) { [IO.File]::WriteAllText($Path, $Text, (New-Object Text.UTF8Encoding $false)) }
function Hash([string]$Path) { (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash }
function Test-Names([string]$List, [string[]]$Known) {
    foreach ($name in $List.Split(',')) { if ($Known -cnotcontains $name) { throw "Unknown: $name. One of $($Known -join ', ')" } }
    $List.Split(',')
}
Push-Location $root
$oldPath = $env:Path
try {
    $kindList = @(Test-Names $Kinds @('cpp','py'))
    $scenarioList = @(Test-Names $Scenarios @('quiet','build','save','burst','switch','steady'))
    $conditionList = @(Test-Names $Conditions @('m7','m7-told','off','candidate'))
    $OutputDir = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputDir).TrimEnd('\')
    $BuildDir = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($BuildDir).TrimEnd('\')
    $m7Exe = "$BuildDir\m7\FileLoadBench.exe"; $exe = "$BuildDir\candidate\FileLoadBench.exe"
    if ($Build -or $SelfTest) {
        $sdk = "$root\third_party\lazarus\sdk\{app}"; $bin = "$sdk\fpc\3.2.2\bin\x86_64-win64"
        if (!(Test-Path "$bin\fpc.exe")) { throw 'The Lazarus SDK is missing, see scripts\fetch-lazarus.ps1' }
        $env:Path = "$bin;$sdk;$oldPath"
        $packages = 'components\lazutils\lib','lcl\units','components\synedit\units','components\lazcontrols\lib','components\freetype\lib','components\datetimectrls\lib' |
            ForEach-Object { "-Fu$sdk\$_\x86_64-win64"; "-Fu$sdk\$_\x86_64-win64\win32" }
        # The M7 sources, unpacked anew beside the program. The checked-out files stay as they are.
        $m7Tree = "$BuildDir\m7-source\$M7Commit"
        if ($Build -and !(Test-Path "$m7Tree\Source")) {
            New-Item -ItemType Directory -Force $m7Tree | Out-Null
            git archive --format=tar "--output=$BuildDir\m7-source\$M7Commit.tar" $M7Commit Source
            if ($LASTEXITCODE) { throw "Cannot read $M7Commit" }
            & "$env:SystemRoot\System32\tar.exe" -xf "$BuildDir\m7-source\$M7Commit.tar" -C $m7Tree
            if ($LASTEXITCODE) { throw 'Cannot unpack the M7 sources' }
        }
        $trees = [ordered]@{ candidate = "$root\Source" }
        if ($Build) { $trees.m7 = "$m7Tree\Source" }
        foreach ($name in $trees.Keys) {
            $out = "$BuildDir\$name"; $tree = $trees[$name]
            New-Item -ItemType Directory -Force "$out\units" | Out-Null
            $define = @(if ($name -eq 'm7') { '-dCONTROL' })
            & "$bin\fpc.exe" -Mdelphi -FcUTF8 -B -O2 -gl -vw-n-h- $define "-Fu$tree" "-Fu$tree\Lazarus" "-Fi$tree" "-Fu$root\tests\lazarus" $packages "-FU$out\units" "-FE$out" "$root\tests\lazarus\FileLoadBench.lpr" > "$out\build.log"
            $code = $LASTEXITCODE
            Select-String "$out\build.log" -Pattern 'Error|Fatal|lines compiled' | ForEach-Object Line
            if ($code) { throw "Cannot build the $name program, see $out\build.log" }
        }
        # What the programs were made of, for the manifests.
        if ($Build) {
            $dirty = [bool](git status --porcelain -- Source tests)
            Save-Text "$BuildDir\build.json" ([ordered]@{ commit = "$(git rev-parse HEAD)"; changed = $dirty; m7Commit = "$(git rev-parse $M7Commit)"
                candidate = Hash $exe; m7 = Hash $m7Exe } | ConvertTo-Json)
        }
        $env:Path = $oldPath
    }
    if ($SelfTest) {
        & $exe --selftest "$BuildDir\selftest"
        if ($LASTEXITCODE) { throw 'The check of the results is wrong' }
    }
    if ($Run) {
        if (!$PythonTools) {
            $kit = Get-ChildItem "$root\third_party\out\python-tools-1.1.414-24.24.0\stage-*\Tools\Python" -Directory -ErrorAction SilentlyContinue |
                Sort-Object LastWriteTime -Descending | Select-Object -First 1
            if ($kit) { $PythonTools = $kit.FullName }
        }
        $clangd = "$root\third_party\toolchains\llvm-mingw\bin\clangd.exe"
        foreach ($file in "$PythonTools\node.exe", "$PythonTools\package\langserver.index.js", "$PythonTools\package\package.json", $clangd, $exe, $m7Exe, "$BuildDir\build.json") {
            if (!(Test-Path -LiteralPath $file)) { throw "Missing $file" }
        }
        $built = Get-Content -Raw "$BuildDir\build.json" | ConvertFrom-Json
        if ($built.candidate -ne (Hash $exe) -or $built.m7 -ne (Hash $m7Exe)) { throw 'The programs are not those of build.json. Use -Build.' }
        $env:LAPIS_ISO_NODE = "$PythonTools\node.exe"
        $env:LAPIS_ISO_PYRIGHT = "$PythonTools\package\langserver.index.js"
        $env:LAPIS_ISO_CLANGD = $clangd
        $env:LAPIS_LSP_LOG = ''
        $identity = [ordered]@{}
        if ($Manifest) {
            if (!('LapisCampaign' -as [type])) { Add-Type -Path "$PSScriptRoot\CampaignTools.cs" }
            $identity.manifest = Hash $Manifest
            $identity.serverHashes = [ordered]@{
                clangd = [LapisCampaign]::Hash([string[]]@($clangd))
                node = Hash $env:LAPIS_ISO_NODE
                pyright = [LapisCampaign]::Hash([string[]]@("$PythonTools\package", $env:LAPIS_ISO_NODE))
            }
        }
        $servers = [ordered]@{
            clangd = "$((& $clangd --version | Select-Object -First 1))"
            node = "$(& $env:LAPIS_ISO_NODE --version)"
            pyright = (Get-Content -Raw "$PythonTools\package\package.json" | ConvertFrom-Json).version
        }
        New-Item -ItemType Directory -Force $OutputDir | Out-Null
        $failed = @()
        foreach ($round in 1..$Rounds) { foreach ($kind in $kindList) { foreach ($scenario in $scenarioList) {
            # Another order in each round, so that drift favours no condition.
            $turn = 0..($conditionList.Count - 1) | ForEach-Object { $conditionList[($_ + $round - 1) % $conditionList.Count] }
            foreach ($condition in $turn) {
                $name = "$kind-$scenario-$condition-r$round"; $base = "$OutputDir\$name"
                if (Test-Path "$base.manifest.json") {
                    if ((Get-Content -Raw "$base.manifest.json" | ConvertFrom-Json).status -eq 'complete') { "$name is there"; continue }
                    # A run that failed or was cut off is evidence. It is kept aside.
                    $aside = "$OutputDir\failed-$(Get-Date -Format yyyyMMdd-HHmmss)-$name"
                    New-Item -ItemType Directory $aside | Out-Null
                    Get-ChildItem $OutputDir -File -Filter "$name.*" | Move-Item -Destination $aside
                }
                $program = if ($condition -like 'm7*') { $m7Exe } else { $exe }
                # The same seed for all conditions of a round.
                $seed = 1000 * $round + 10 * [array]::IndexOf(@('quiet','build','save','burst','switch','steady'), $scenario) + [int]($kind -eq 'py')
                $record = [ordered]@{ run = $name; commit = $built.commit; changed = $built.changed; m7Commit = $built.m7Commit
                    program = Hash $program; candidate = $built.candidate; m7 = $built.m7; runner = Hash $PSCommandPath
                    servers = $servers; windows = [Environment]::OSVersion.VersionString; processors = [Environment]::ProcessorCount
                    attempts = $Attempts; seed = $seed; started = (Get-Date).ToString('o'); status = 'started' } + $identity
                Save-Text "$base.manifest.json" ($record | ConvertTo-Json)
                # A folder of its own for each run, so that nothing is left from the last one.
                $work = "$BuildDir\work\$([guid]::NewGuid().ToString('N'))"
                $list = '--run', "`"$work`"", $kind, $scenario, $condition, $round, $Attempts, $Seconds, $seed, "`"$base.json`""
                $child = Start-Process $program -ArgumentList $list -NoNewWindow -PassThru -RedirectStandardOutput "$base.log"
                $null = $child.Handle # Windows PowerShell 5.1 reports ExitCode only with a cached handle
                if (!$child.WaitForExit(1000 * ($Seconds + 240))) { $child.Kill(); $child.WaitForExit(); "No end of $name" }
                Get-Content -LiteralPath "$base.log" -Encoding UTF8
                $record.ended = (Get-Date).ToString('o')
                $record.log = Hash "$base.log"
                $record.status = if ($child.ExitCode -eq 0 -and (Test-Path "$base.json")) { 'complete' } else { 'failed' }
                if (Test-Path "$base.json") { $record.result = Hash "$base.json" }
                if (Test-Path "$base.writer.log") { $record.writer = Hash "$base.writer.log" }
                Save-Text "$base.manifest.json" ($record | ConvertTo-Json)
                # Thousands of made-up files. Those of a failed run are kept.
                if ($record.status -eq 'complete') { Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue }
                else { "FAILED $name"; $failed += $name }
            }
        } } }
        if ($failed) { throw "$($failed.Count) runs failed. The same command makes them again and keeps the failed ones aside." }
    }
    if ($Report) {
        $bad = @(); $same = @{}
        foreach ($round in 1..$Rounds) { foreach ($kind in 'cpp','py') { foreach ($scenario in 'quiet','build','save','burst','switch','steady') { foreach ($condition in 'm7','m7-told','off','candidate') {
            $name = "$kind-$scenario-$condition-r$round"; $base = "$OutputDir\$name"
            if (!(Test-Path "$base.manifest.json")) { $bad += "$name has no manifest"; continue }
            try { $m = Get-Content -Raw "$base.manifest.json" | ConvertFrom-Json } catch { $bad += "$name has a broken manifest"; continue }
            if ($m.run -ne $name -or $m.status -ne 'complete') { $bad += "$name is not complete"; continue }
            if ($m.changed) { $bad += "$name was built from files that are not in the commit" }
            if (!(Test-Path "$base.json") -or $m.result -ne (Hash "$base.json")) { $bad += "$name has another result than its manifest" }
            if (!(Test-Path "$base.writer.log") -or $m.writer -ne (Hash "$base.writer.log")) { $bad += "$name has another log of the writer than its manifest" }
            if ($m.program -ne $(if ($condition -like 'm7*') { $m.m7 } else { $m.candidate })) { $bad += "$name was made by another program" }
            foreach ($key in 'commit','m7Commit','candidate','m7','runner','windows','processors') {
                if ($same.ContainsKey($key) -and $same[$key] -ne $m.$key) { $bad += "$name differs in $key" } else { $same[$key] = $m.$key }
            }
            $versions = "$($m.servers.clangd) $($m.servers.node) $($m.servers.pyright)"
            if ($same.ContainsKey('servers') -and $same.servers -ne $versions) { $bad += "$name differs in its servers" } else { $same.servers = $versions }
        } } } }
        $bad | ForEach-Object { "REFUSED $_" }
        & $exe --report $OutputDir $Rounds $Attempts
        if ($LASTEXITCODE -or $bad) { throw 'The results are not accepted' }
    }
} finally {
    $env:Path = $oldPath
    foreach ($name in 'LAPIS_ISO_NODE','LAPIS_ISO_PYRIGHT','LAPIS_ISO_CLANGD','LAPIS_LSP_LOG') { Remove-Item "Env:$name" -ErrorAction SilentlyContinue }
    Pop-Location
}
