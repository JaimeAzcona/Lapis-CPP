# Builds and runs TransportTests, the regression tests for the M8.3a review, in
# whatever worktree this script lies. Shows no window and changes nothing outside
# third_party/out/<Out>. Exit code 0 means that every check passed.
#   powershell -File tests/lazarus/test-transport.ps1 [-Only i5,i12] [-Repeat 2] [-NoBuild]
param([string[]]$Only = @(), [int]$Repeat = 1, [string]$Out = 'TransportTests', [switch]$NoBuild, [switch]$BuildOnly)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot | Split-Path -Parent
$sdk = "$root\third_party\lazarus\sdk\{app}"; $bin = "$sdk\fpc\3.2.2\bin\x86_64-win64"
if (!(Test-Path "$bin\fpc.exe")) { throw 'The Lazarus SDK is missing, see scripts\fetch-lazarus.ps1' }
$target = "$root\third_party\out\$Out"
New-Item -ItemType Directory -Force "$target\units" | Out-Null
$oldPath = $env:Path
Push-Location $root
try {
    if (!$NoBuild) {
        $env:Path = "$bin;$sdk;$oldPath"
        $packages = 'components\lazutils\lib','lcl\units','components\synedit\units','components\lazcontrols\lib','components\freetype\lib','components\datetimectrls\lib' |
            ForEach-Object { "-Fu$sdk\$_\x86_64-win64"; "-Fu$sdk\$_\x86_64-win64\win32" }
        & "$bin\fpc.exe" -Mdelphi -FcUTF8 -B -gl -Cr -Co -Ci -vw-n-h- -FuSource -FuSource\Lazarus -FiSource -Futests\lazarus $packages "-FU$target\units" "-FE$target" tests\lazarus\TransportTests.lpr > "$target\build.log"
        $code = $LASTEXITCODE
        Select-String "$target\build.log" -Pattern 'Error|Fatal|lines compiled' | ForEach-Object Line
        if ($code) { throw "TransportTests does not compile, see $target\build.log" }
    }
    if ($BuildOnly) { return }
    $names = @($Only | ForEach-Object { $_ -split ',' } | Where-Object { $_ })
    $failed = $false
    for ($i = 1; $i -le $Repeat; $i++) {
        $log = "$target\run-$i.log"
        & "$target\TransportTests.exe" @names | Tee-Object $log
        if ($LASTEXITCODE) { $failed = $true }
        "Log: $log"
    }
    if ($failed) { exit 1 }
} finally {
    Pop-Location
    $env:Path = $oldPath
}
