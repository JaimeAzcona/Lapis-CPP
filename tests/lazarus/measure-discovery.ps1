# What semantic discovery costs the editor, in the real main form with the real servers:
# latency of definition, completion and diagnostics with discovery on and off in pairs,
# and how long the UI thread does not answer. See docs/milestones/M8_ACCEPTANCE.md, items
# 7 to 9. The window is on a hidden desktop. Do nothing else on the machine meanwhile.
#   powershell -File tests/lazarus/measure-discovery.ps1 [-Kinds cpp] [-Natural 100] [-Forced 30] [-Rounds 20]
# Only item 9, the window: -Natural 0 -Forced 0. If the report asks for 20 more rounds, run
# it again, then: python tests/lazarus/report_discovery.py <first folder> <second folder>
# -Fault tick or paint puts a stall into each round, which the report must find.
# The largest views of symbols: -Kinds cpp -Fault view -Rounds 0 -Natural 0 -Forced 0
param([string[]]$Kinds = @('c','cpp','py'), [int]$Natural = 100, [int]$Forced = 30, [int]$Rounds = 20, [int]$Seed = 1,
    [ValidateSet('', 'tick', 'paint', 'view')][string]$Fault = '',
    [string]$OutputDir, [string]$Clangd, [string]$PythonTools, [switch]$NoBuild)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$sdk = "$root\third_party\lazarus\sdk\{app}"; $bin = "$sdk\fpc\3.2.2\bin\x86_64-win64"; $target = "$root\third_party\out\DiscoveryBench"
if (!$Clangd) { $Clangd = "$root\third_party\toolchains\llvm-mingw\bin\clangd.exe" }
if (!$PythonTools) {
    $PythonTools = Get-ChildItem "$root\third_party\out\python-tools-1.1.414-24.24.0\stage-*\Tools\Python" -Directory |
        Sort-Object LastWriteTime -Descending | Select-Object -First 1 -ExpandProperty FullName
}
if (!$OutputDir) { $OutputDir = "$root\third_party\out\discovery-cost-$([guid]::NewGuid().ToString('N'))" }
$OutputDir = [IO.Path]::GetFullPath($OutputDir)
if (Test-Path -LiteralPath $OutputDir) { throw "Use a fresh output directory: $OutputDir" }
[void][IO.Directory]::CreateDirectory($OutputDir)
[void][IO.Directory]::CreateDirectory("$target\units")
$oldPath = $env:Path
Push-Location $root
try {
    if (!$NoBuild) {
        $env:Path = "$bin;$sdk;$oldPath"
        $packages = 'components\lazutils\lib','lcl\units','components\synedit\units','components\lazcontrols\lib','components\freetype\lib','components\datetimectrls\lib' |
            ForEach-Object { "-Fu$sdk\$_\x86_64-win64"; "-Fu$sdk\$_\x86_64-win64\win32" }
        & "$bin\fpc.exe" -Mdelphi -FcUTF8 -B -O2 -gl -vw-n-h- -dLAPIS_SPIDER_SEMANTICS -dLAPIS_QUAL_TICKS -FuSource -FuSource\Lazarus -FiSource -Futests\lazarus $packages "-FU$target\units" "-FE$target" tests\lazarus\DiscoveryBench.lpr > "$target\build.log"
        $code = $LASTEXITCODE
        Select-String "$target\build.log" -Pattern 'Error|Fatal|lines compiled' | ForEach-Object Line
        if ($code) { throw "DiscoveryBench does not compile, see $target\build.log" }
    }
    $runner = "$OutputDir\HiddenDesktop.exe"
    Add-Type -Path "$PSScriptRoot\HiddenDesktop.cs" -OutputAssembly $runner -OutputType ConsoleApplication
    $failed = $false
    foreach ($kind in @($Kinds | ForEach-Object { $_ -split ',' })) {
        $profile_ = "$OutputDir\$kind-profile"
        [void][IO.Directory]::CreateDirectory($profile_)
        [IO.File]::WriteAllLines("$profile_\devcpp.ini", @('[Options]', 'UseClangd=1', 'UseCMake=0', "ClangdPath=$Clangd",
            '[Python]', 'UsePyright=1', "NodePath=$PythonTools\node.exe", "PyrightPath=$PythonTools\package\langserver.index.js"))
        $seconds = 300 + 14 * (3 * $Natural + 10 * $Forced) + 60 * $Rounds
        & $runner $seconds "`"$target\DiscoveryBench.exe`" $kind -c `"$profile_`" `"$OutputDir\$kind-work`" `"$OutputDir\$kind.csv`" $Natural $Forced $Seed $Rounds $Fault"
        if ($LASTEXITCODE) { $failed = $true; "FAIL $kind" }
    }
    & python -I -B tests\lazarus\report_discovery.py $OutputDir
    if ($LASTEXITCODE -or $failed) { exit 1 }
} finally { Pop-Location; $env:Path = $oldPath }
