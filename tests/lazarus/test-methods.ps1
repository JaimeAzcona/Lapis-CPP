# Builds and runs MethodTests: candidate scan, short graph requests, size check for
# clangd and the rules for Pyright, against the real servers. Shows no window and
# writes only below third_party/out/<Out>. Exit code 0 means that every check passed.
#   powershell -File tests/lazarus/test-methods.ps1 [-Only scan,size] [-NoBuild] [-BuildOnly]
# Parts: truth (the hand-written truths against clang and a real run of Python), scan, checkers, size, python, native, discovery, callers, header, pace,
# semantics-c, semantics-cpp, semantics-py (relations against the hand-written truths in
# tests/lazarus/semantics, about ten minutes together), attack-c, attack-cpp, attack-py (the same with
# sources made to deceive the servers, about five minutes), blind-c, blind-cpp, blind-py, blind-variant (the same with
# sources of another reviewer, about ten minutes), spoiled (bad answers and few requests), live (the records of the measurement harness, needs IsolationScenarios.pas here or in -Scenarios)
param([string[]]$Only = @(), [string]$Out = 'methods', [string]$Clangd, [string]$PythonTools, [string]$Scenarios = 'tests\lazarus', [int]$Seconds = 3000,
    [switch]$NoBuild, [switch]$BuildOnly)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot | Split-Path -Parent
$sdk = "$root\third_party\lazarus\sdk\{app}"; $bin = "$sdk\fpc\3.2.2\bin\x86_64-win64"
if (!(Test-Path "$bin\fpc.exe")) { throw 'The Lazarus SDK is missing, see scripts\fetch-lazarus.ps1' }
if (!$Clangd) { $Clangd = "$root\third_party\toolchains\llvm-mingw\bin\clangd.exe" }
if (!$PythonTools) {
    $kit = Get-ChildItem "$root\third_party\out\python-tools-1.1.414-24.24.0\stage-*\Tools\Python" -Directory -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if ($kit) { $PythonTools = $kit.FullName }
}
$target = "$root\third_party\out\$Out"
New-Item -ItemType Directory -Force "$target\units" | Out-Null
$oldPath = $env:Path
Push-Location $root
try {
    if (!$NoBuild) {
        $env:Path = "$bin;$sdk;$oldPath"
        $packages = 'components\lazutils\lib','lcl\units','components\synedit\units','components\lazcontrols\lib','components\freetype\lib','components\datetimectrls\lib' |
            ForEach-Object { "-Fu$sdk\$_\x86_64-win64"; "-Fu$sdk\$_\x86_64-win64\win32" }
        # The records for the live runs need a unit of the measurement harness.
        $defines = @("-Fu$Scenarios")
        if (!(Test-Path "$Scenarios\IsolationScenarios.pas")) { $defines += '-dNO_LIVE_SCENARIOS'; 'Built without the live scenarios' }
        & "$bin\fpc.exe" -Mdelphi -FcUTF8 -B -gl -Cr -Co -Ci -vw-n-h- $defines -FuSource -FuSource\Lazarus -FiSource -Futests\lazarus $packages "-FU$target\units" "-FE$target" tests\lazarus\MethodTests.lpr > "$target\build.log"
        $code = $LASTEXITCODE
        Select-String "$target\build.log" -Pattern 'Error|Fatal|lines compiled' | ForEach-Object Line
        if ($code) { throw "MethodTests does not compile, see $target\build.log" }
    }
    if ($BuildOnly) { return }
    $names = @($Only | ForEach-Object { $_ -split ',' } | Where-Object { $_ })
    if (!$names -or $names -contains 'truth') {
        New-Item -ItemType Directory -Force "$target\truth" | Out-Null
        & python -I -B tests\lazarus\semantics\check_truth.py (Join-Path (Split-Path $Clangd) 'clang.exe') "$target\truth"
        if ($LASTEXITCODE) { throw 'A truth is wrong' }
        $names = @($names | Where-Object { $_ -ne 'truth' })
        if ($Only -and !$names) { return }
    }
    foreach ($file in $Clangd, "$PythonTools\node.exe", "$PythonTools\package\langserver.index.js") {
        if (!(Test-Path -LiteralPath $file)) { throw "Missing server file $file" }
    }
    # The generator refuses an existing folder. Its files never change, so one copy serves all runs.
    $matrix = "$target\matrix"
    if (!(Test-Path "$matrix\matrix.json")) {
        & python -I -B tests\lazarus\qualification\matrix.py generate $matrix
        if ($LASTEXITCODE) { throw 'The matrix was not generated' }
    }
    $env:LAPIS_CLANGD = $Clangd
    $env:LAPIS_ISO_NODE = "$PythonTools\node.exe"
    $env:LAPIS_ISO_PYRIGHT = "$PythonTools\package\langserver.index.js"
    $log = "$target\run.log"
    $names = $names -join ','
    $child = Start-Process "$target\MethodTests.exe" -ArgumentList "`"$matrix`" $names" -NoNewWindow -PassThru -RedirectStandardOutput $log
    $null = $child.Handle # Windows PowerShell 5.1 reports ExitCode only with a cached handle
    $done = $child.WaitForExit(1000 * $Seconds)
    if (!$done) { $child.Kill(); $child.WaitForExit() }
    Get-Content -LiteralPath $log -Encoding UTF8
    if (!$done) { throw "MethodTests did not end within $Seconds s" }
    if ($child.ExitCode) { exit 1 }
} finally {
    Pop-Location
    $env:Path = $oldPath
}
