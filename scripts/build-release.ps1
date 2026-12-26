# Compile against the prebuilt Win64 SDK without updating Lazarus packages or SDK config.
[CmdletBinding()]
param([string]$Dependencies = "$PSScriptRoot\..\third_party", [string]$Output = "$PSScriptRoot\..\third_party\out\Release")
$ErrorActionPreference = 'Stop'
$Dependencies = (Resolve-Path -LiteralPath $Dependencies).Path
$sdk = "$Dependencies\lazarus\sdk\{app}"
$fpc = "$sdk\fpc\3.2.2"
$bin = "$fpc\bin\x86_64-win64"
$gcc = "$Dependencies\toolchains\winlibs-gcc\bin"
$root = Split-Path $PSScriptRoot
$out = [IO.Path]::GetFullPath($Output)
$old = $env:Path
Push-Location $root
try {
    New-Item -ItemType Directory -Force "$out\units" | Out-Null
    $env:Path = "$bin;$old"
    & "$bin\windres.exe" --preprocessor=cpp.exe -I Source/Lazarus -O res -o third_party/out/LapisPalette.res Source/Lazarus/LapisPalette.rc
    if ($LASTEXITCODE) { throw 'Failed to compile resources' }
    # Ignore machine-specific absolute paths in fpc.cfg. Never rebuild shared packages.
    $units = @('components\lazutils\lib','components\lazcontrols\lib','lcl\units',
        'packager\units','components\freetype\lib') | ForEach-Object { "-Fu$sdk\$_\x86_64-win64" }
    & "$bin\fpc.exe" -n -B -Mdelphi -FcUTF8 -O2 -Xs -WG -FuSource -FuSource\Lazarus @units `
        "-Fu$fpc\units\x86_64-win64\*" "-Fu$sdk\lcl\units\x86_64-win64\win32" `
        "-Fu$sdk\components\synedit\units\x86_64-win64\win32" "-FU$out\units" "-o$out\devcpp.exe" Source\Lazarus\Lapis.lpr
    if ($LASTEXITCODE) { throw 'IDE build failed' }
    $env:Path = "$gcc;$old"
    & "$gcc\g++.exe" -std=c++17 -municode -DLAPIS_LAZARUS -O2 -s -static Source\Tools\ConsolePauser\main.cpp -o "$out\ConsolePauser.exe"
    if ($LASTEXITCODE) { throw 'ConsolePauser build failed' }
    Write-Host "Built $out"
} finally {
    Pop-Location
    $env:Path = $old
}
