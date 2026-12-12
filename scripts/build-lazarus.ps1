# Build only from the local, pinned Win64 SDK. Keep compiler outputs out of Source.
param([switch]$Toolchains)
$Target = 'Core'
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$sdk = Join-Path $root 'third_party\lazarus\sdk\{app}'
$bin = Join-Path $sdk 'fpc\3.2.2\bin\x86_64-win64'
if (!(Test-Path "$bin\fpc.cfg")) { throw 'Run scripts\fetch-lazarus.ps1 first' }
$out = Join-Path $root "third_party\out\$Target"
New-Item -ItemType Directory -Force -Path $out | Out-Null
$oldPath = $env:Path
Push-Location $root
try {
    $env:Path = "$bin;$sdk;$oldPath"
    & "$bin\fpc.exe" -Mdelphi -FcUTF8 -B -gl -Cr -Co -Ci -FuSource -FuSource\Lazarus "-FU$out" "-FE$out" tests\lazarus\CoreTests.lpr
    if ($LASTEXITCODE) { throw 'FPC compilation failed' }
    if ($Toolchains) {
        $env:Path = "$root\third_party\toolchains\winlibs-gcc\bin;$root\third_party\toolchains\llvm-mingw\bin;$env:Path"
        & "$out\CoreTests.exe" --toolchains
    } else {
        & "$out\CoreTests.exe"
    }
    if ($LASTEXITCODE) { throw 'Core tests failed' }
} finally {
    Pop-Location
    $env:Path = $oldPath
}
