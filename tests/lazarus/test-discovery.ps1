# Builds and runs DiscoveryTests: what Spiderweb learns from a language server, against
# a small server whose true relationships are known. Shows no window. Exit code 0 means
# that every check passed.
#   powershell -File tests/lazarus/test-discovery.ps1 [-Parts gate-faults] [-Open] [-NoBuild]
# -Open builds with the production gate open, as only test builds may.
param([string]$Parts = '', [switch]$Open, [switch]$NoBuild, [int]$Seconds = 300)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot | Split-Path -Parent
$sdk = "$root\third_party\lazarus\sdk\{app}"; $bin = "$sdk\fpc\3.2.2\bin\x86_64-win64"
if (!(Test-Path "$bin\fpc.exe")) { throw 'The Lazarus SDK is missing, see scripts\fetch-lazarus.ps1' }
$target = "$root\third_party\out\DiscoveryTests"
$define = @()
if ($Open) { $target += '-open'; $define = @('-dLAPIS_SPIDER_SEMANTICS') }
New-Item -ItemType Directory -Force "$target\units" | Out-Null
$oldPath = $env:Path
Push-Location $root
try {
    if (!$NoBuild) {
        $env:Path = "$bin;$sdk;$oldPath"
        $packages = 'components\lazutils\lib','lcl\units' |
            ForEach-Object { "-Fu$sdk\$_\x86_64-win64"; "-Fu$sdk\$_\x86_64-win64\win32" }
        & "$bin\fpc.exe" -Mdelphi -FcUTF8 -B -gl -Cr -Co -Ci -vw-n-h- @define -FuSource -FuSource\Lazarus -Futests\lazarus $packages "-FU$target\units" "-FE$target" tests\lazarus\DiscoveryTests.lpr > "$target\build.log"
        $code = $LASTEXITCODE
        Select-String "$target\build.log" -Pattern 'Error|Fatal|lines compiled' | ForEach-Object Line
        if ($code) { throw "DiscoveryTests does not compile, see $target\build.log" }
    }
    $log = "$target\run.log"
    $start = @{ FilePath = "$target\DiscoveryTests.exe"; NoNewWindow = $true; PassThru = $true; RedirectStandardOutput = $log }
    if ($Parts) { $start.ArgumentList = $Parts }
    $child = Start-Process @start
    $null = $child.Handle # Windows PowerShell 5.1 reports ExitCode only with a cached handle
    if (!$child.WaitForExit(1000 * $Seconds)) { $child.Kill(); $child.WaitForExit(); Get-Content $log -Encoding UTF8; throw "No end within $Seconds s" }
    Get-Content $log -Encoding UTF8
    if ($child.ExitCode) { exit 1 }
} finally {
    Pop-Location
    $env:Path = $oldPath
}
