# SPDX-License-Identifier: GPL-2.0-or-later
# Runs on a private desktop. Uses the existing SDK without rebuilding its packages.
param([string]$Sdk)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
if (!$Sdk) { $Sdk = Join-Path $root 'third_party\lazarus\sdk\{app}' }
$Sdk = (Resolve-Path -LiteralPath $Sdk).Path
$bin = Join-Path $Sdk 'fpc\3.2.2\bin\x86_64-win64'
$out = Join-Path $root 'third_party\out\release-settings'
[void][IO.Directory]::CreateDirectory($out)
$saved = $env:Path
Push-Location $root
try {
    $env:Path = "$bin;$saved"
    & "$bin\windres.exe" --preprocessor=cpp.exe -I Source/Lazarus -O res -o third_party/out/LapisPalette.res Source/Lazarus/LapisPalette.rc
    if ($LASTEXITCODE) { throw 'Palette build failed' }
    $paths = @('components\lazutils\lib','components\lazedit\lib','packager\units','lcl\units',
        'components\synedit\units','components\lazcontrols\lib') | ForEach-Object {
        "-Fu$Sdk\$_\x86_64-win64"
        "-Fu$Sdk\$_\x86_64-win64\win32"
    }
    & "$bin\fpc.exe" -Mdelphi -FcUTF8 -B -gl -Cr -Co -Ci -FuSource -FuSource\Lazarus @paths "-FU$out" "-FE$out" tests\lazarus\ReleaseSettingsTests.lpr
    if ($LASTEXITCODE) { throw 'Settings tests failed to compile' }
    & "$env:windir\Microsoft.NET\Framework64\v4.0.30319\csc.exe" /nologo "/out:$out\HiddenDesktop.exe" tests\lazarus\HiddenDesktop.cs
    if ($LASTEXITCODE) { throw 'HiddenDesktop failed to compile' }
    & "$out\HiddenDesktop.exe" 30 ('"' + $out + '\ReleaseSettingsTests.exe"')
    if ($LASTEXITCODE) { throw "Settings tests failed with exit code $LASTEXITCODE" }
} finally {
    Pop-Location
    $env:Path = $saved
}
