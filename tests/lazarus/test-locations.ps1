# Builds and runs LocationTests: references replies read directly against the same
# replies read through a JSON tree. Shows no window.
#   powershell -File tests/lazarus/test-locations.ps1 [-Replies 2000] [-Seeds 1,2] [-Heap] [-NoBuild]
param([int]$Replies = 2000, [string]$Seeds = '1', [switch]$Heap, [switch]$NoBuild, [string]$Out = 'LocationTests')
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
        & "$bin\fpc.exe" -Mdelphi -FcUTF8 -B -gl -Cr -Co -Ci -vw-n-h- -FuSource -FuSource\Lazarus -FiSource -Futests\lazarus $packages "-FU$target\units" "-FE$target" tests\lazarus\LocationTests.lpr > "$target\build.log"
        $code = $LASTEXITCODE
        Select-String "$target\build.log" -Pattern 'Error|Fatal|lines compiled' | ForEach-Object Line
        if ($code) { throw "LocationTests does not compile, see $target\build.log" }
    }
    if ($Heap) { & "$target\LocationTests.exe" --heap; if ($LASTEXITCODE) { exit 1 }; return }
    foreach ($seed in $Seeds.Split(',')) {
        & "$target\LocationTests.exe" $Replies $seed
        if ($LASTEXITCODE) { throw "LocationTests failed with seed $seed" }
    }
} finally {
    Pop-Location
    $env:Path = $oldPath
}
