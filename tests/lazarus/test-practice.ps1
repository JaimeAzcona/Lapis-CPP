# Semantic discovery in the way a user works, in the real main form with the real clangd
# and Pyright: items 6 (memory), 10 (progress) and 12 (endurance) of
# docs/milestones/M8_ACCEPTANCE.md. The window is on a hidden desktop.
#   powershell -File tests/lazarus/test-practice.ps1 -Mode progress [-Kinds c,cpp,py] [-Times 2]
#   powershell -File tests/lazarus/test-practice.ps1 -Mode memory [-Rounds 20]
#   powershell -File tests/lazarus/test-practice.ps1 -Mode endure [-Minutes 60] [-Seed 1]
# -Break <name> spoils one thing on purpose, see DiscoveryPractice.lpr. The run must fail.
param([ValidateSet('progress','memory','endure')][string]$Mode = 'progress', [string[]]$Kinds = @('c','cpp','py'), [int]$Times = 2,
    [int]$Rounds = 20, [int]$Minutes = 60, [int]$Seed = 1, [string]$Break, [string]$OutputDir, [string]$Clangd, [string]$PythonTools,
    [switch]$NoBuild, [switch]$Inside)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$sdk = "$root\third_party\lazarus\sdk\{app}"; $bin = "$sdk\fpc\3.2.2\bin\x86_64-win64"; $target = "$root\third_party\out\DiscoveryPractice"
if (!$Clangd) { $Clangd = "$root\third_party\toolchains\llvm-mingw\bin\clangd.exe" }
if (!$PythonTools) {
    $PythonTools = Get-ChildItem "$root\third_party\out\python-tools-1.1.414-24.24.0\stage-*\Tools\Python" -Directory |
        Sort-Object LastWriteTime -Descending | Select-Object -First 1 -ExpandProperty FullName
}
if (!$OutputDir) { $OutputDir = "$root\third_party\out\practice-$Mode-$([guid]::NewGuid().ToString('N').Substring(0, 8))" }
$OutputDir = [IO.Path]::GetFullPath($OutputDir)
$Kinds = @($Kinds | ForEach-Object { $_ -split ',' })
if (!$Inside) {
    if (Test-Path -LiteralPath $OutputDir) { throw "Use a fresh output directory: $OutputDir" }
    [void][IO.Directory]::CreateDirectory($OutputDir)
    [void][IO.Directory]::CreateDirectory("$target\units")
    if (!$NoBuild) {
        $oldPath = $env:Path; $env:Path = "$bin;$sdk;$oldPath"
        Push-Location $root
        try {
            if (!(Test-Path third_party\out\LapisPalette.res)) { & "$bin\windres.exe" --preprocessor=cpp.exe -I Source/Lazarus -O res -o third_party/out/LapisPalette.res Source/Lazarus/LapisPalette.rc }
            $packages = 'components\lazutils\lib','lcl\units','components\synedit\units','components\lazcontrols\lib','components\freetype\lib','components\datetimectrls\lib' |
                ForEach-Object { "-Fu$sdk\$_\x86_64-win64"; "-Fu$sdk\$_\x86_64-win64\win32" }
            & "$bin\fpc.exe" -Mdelphi -FcUTF8 -B -O2 -gl -vw-n-h- -dLAPIS_SPIDER_SEMANTICS -FuSource -FuSource\Lazarus -FiSource -Futests\lazarus $packages "-FU$target\units" "-FE$target" tests\lazarus\DiscoveryPractice.lpr > "$target\build.log"
            $code = $LASTEXITCODE
        } finally { Pop-Location; $env:Path = $oldPath }
        Select-String "$target\build.log" -Pattern 'Error|Fatal|lines compiled' | ForEach-Object Line
        if ($code) { throw "DiscoveryPractice does not compile, see $target\build.log" }
    }
    Copy-Item "$target\DiscoveryPractice.exe" $OutputDir # so that a build does not meet a running one
    $runner = "$OutputDir\HiddenDesktop.exe"
    Add-Type -Path "$PSScriptRoot\HiddenDesktop.cs" -OutputAssembly $runner -OutputType ConsoleApplication
    $env:LAPIS_PRACTICE_BREAK = $Break
    $failed = 0
    foreach ($kind in $(if ($Mode -eq 'progress') { $Kinds } else { 'all' })) {
        $seconds = switch ($Mode) { progress { 1500 } memory { 300 + 180 * $Rounds } endure { 900 + 60 * $Minutes } }
        & $runner $seconds "powershell.exe -NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`" -Inside -Mode $Mode -Kinds $kind -Times $Times -Rounds $Rounds -Minutes $Minutes -Seed $Seed -OutputDir `"$OutputDir`" -Clangd `"$Clangd`" -PythonTools `"$PythonTools`""
        if ($LASTEXITCODE) { $failed++ }
    }
    "$failed runs failed. Logs in $OutputDir"
    exit [int]($failed -gt 0)
}
$kind = $Kinds[0]
$work = "$OutputDir\$kind-work"; $profile_ = "$OutputDir\$kind-profile"; $log = "$OutputDir\$kind.log"
Copy-Item "$PSScriptRoot\practice" $work -Recurse
[void][IO.Directory]::CreateDirectory($profile_)
[IO.File]::WriteAllLines("$profile_\devcpp.ini", @('[Options]', 'UseClangd=1', 'UseCMake=0', "ClangdPath=$Clangd",
    '[Python]', 'UsePyright=1', "NodePath=$PythonTools\node.exe", "PyrightPath=$PythonTools\package\langserver.index.js"))
if ($Mode -ne 'progress') {
    $units = 'c\main.c','c\shapes.c','c\shapes.h','c\text.c','c\text.h','cpp\main.cpp','cpp\shapes.cpp','cpp\shapes.h','cpp\text.cpp','cpp\text.h'
    $dev = @('[Project]', 'Name=Practice', "UnitCount=$($units.Count)", 'Type=1')
    for ($i = 0; $i -lt $units.Count; $i++) { $dev += "[Unit$($i + 1)]", "FileName=$($units[$i])" }
    [IO.File]::WriteAllLines("$work\Practice.dev", $dev)
}
$number = switch ($Mode) { progress { $Times } memory { $Rounds } endure { $Minutes } }
$p = Start-Process "$OutputDir\DiscoveryPractice.exe" -ArgumentList "$Mode -c `"$profile_`" `"$work`" $kind $number $Seed" -PassThru -NoNewWindow -RedirectStandardOutput $log -RedirectStandardError "$log.err"
$null = $p.Handle
$p.WaitForExit()
$ended = $p.ExitTime
$lines = [IO.File]::ReadAllLines($log)
$lines | Where-Object { $Mode -ne 'endure' -or $_ -match 'FAIL|PASS|MISS|MiB|longest|failed|done|server |killed|^ +[0-9a-f]+  ' }
Get-Content "$log.err"
$bad = $p.ExitCode -ne 0
# The exit: in time, and without a server that this process has started.
$closing = $lines | Where-Object { $_ -match '^closing (\d+)$' } | Select-Object -Last 1
if ($closing) {
    $ms = [int](($ended.ToFileTimeUtc() - [long]($closing -replace '\D', '')) / 10000)
    if ($ms -le 5000) { "PASS the program ends after $ms ms" } else { $bad = $true; "FAIL the program ends after $ms ms, 5000 allowed" }
} else { $bad = $true; "FAIL the program did not get to its end, exit code $($p.ExitCode)" }
Start-Sleep -Milliseconds 500
$pids = @($lines | Where-Object { $_ -match 'server \S+ pid (\d+)$' } | ForEach-Object { [int]($_ -replace '.* ', '') })
$left = @($pids | ForEach-Object { Get-Process -Id $_ -ErrorAction SilentlyContinue } | Where-Object { $_.Name -in 'clangd', 'node' -and $_.StartTime -lt $ended })
if ($pids.Count -and !$left.Count) { "PASS none of its $($pids.Count) servers is left" } else { $bad = $true; "FAIL servers left: $($left.Id -join ', ') of $($pids -join ', ')" }
exit [int]$bad
