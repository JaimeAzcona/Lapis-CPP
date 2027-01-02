# Builds and runs DiscoveryLive: what Spiderweb learns from the real clangd and Pyright,
# against the hand-written truths in tests/lazarus/semantics. Shows no window and writes
# only below third_party/out/DiscoveryLive. Exit code 0 means that every check passed.
#   powershell -File tests/lazarus/test-discovery-live.ps1 [-Only bases,c,cpp,py] [-NoBuild]
# bases, c, cpp and py take about three minutes, as they run side by side. The others
# (c-attack, cpp-attack, py-attack, c-blind, cpp-blind, py-blind) were never used to
# correct the engine. What a server gets wrong in them is printed and is no failure.
param([string[]]$Only = @('bases','c','cpp','py'), [string]$Clangd, [string]$PythonTools, [switch]$NoBuild, [int]$Seconds = 900)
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
foreach ($file in $Clangd, "$PythonTools\node.exe", "$PythonTools\package\langserver.index.js") {
    if (!(Test-Path -LiteralPath $file)) { throw "Missing server file $file" }
}
$env:LAPIS_CLANGD = $Clangd
$env:LAPIS_ISO_NODE = "$PythonTools\node.exe"
$env:LAPIS_ISO_PYRIGHT = "$PythonTools\package\langserver.index.js"
$target = "$root\third_party\out\DiscoveryLive"
New-Item -ItemType Directory -Force "$target\units" | Out-Null
$oldPath = $env:Path
Push-Location $root
try {
    if (!$NoBuild) {
        $env:Path = "$bin;$sdk;$oldPath"
        $packages = 'components\lazutils\lib','lcl\units','components\synedit\units','components\lazcontrols\lib','components\freetype\lib','components\datetimectrls\lib' |
            ForEach-Object { "-Fu$sdk\$_\x86_64-win64"; "-Fu$sdk\$_\x86_64-win64\win32" }
        & "$bin\fpc.exe" -Mdelphi -FcUTF8 -B -gl -Cr -Co -Ci -vw-n-h- -FuSource -FuSource\Lazarus -FiSource -Futests\lazarus $packages "-FU$target\units" "-FE$target" tests\lazarus\DiscoveryLive.lpr > "$target\build.log"
        $code = $LASTEXITCODE
        Select-String "$target\build.log" -Pattern 'Error|Fatal|lines compiled' | ForEach-Object Line
        if ($code) { throw "DiscoveryLive does not compile, see $target\build.log" }
    }
    # Each has its own servers and folder, so they do not wait for each other.
    $runs = @($Only | ForEach-Object { $_ -split ',' } | Where-Object { $_ } | ForEach-Object {
        $log = "$target\$_.log"
        $child = Start-Process "$target\DiscoveryLive.exe" -ArgumentList 'tests\lazarus\semantics', "`"$target\work`"", $_ -NoNewWindow -PassThru -RedirectStandardOutput $log
        $null = $child.Handle # Windows PowerShell 5.1 reports ExitCode only with a cached handle
        [pscustomobject]@{ Name = $_; Child = $child; Log = $log }
    })
    $end = (Get-Date).AddSeconds($Seconds); $bad = @()
    foreach ($run in $runs) {
        $left = [int][Math]::Max(1, ($end - (Get-Date)).TotalMilliseconds)
        if (!$run.Child.WaitForExit($left)) { $run.Child.Kill(); $run.Child.WaitForExit(); $bad += "$($run.Name) did not end" }
        elseif ($run.Child.ExitCode) { $bad += $run.Name }
        Get-Content $run.Log -Encoding UTF8
    }
    if ($bad) { "Failed: $($bad -join ', ')"; exit 1 }
} finally {
    Pop-Location
    $env:Path = $oldPath
}
