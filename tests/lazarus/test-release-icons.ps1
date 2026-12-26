# SPDX-License-Identifier: GPL-2.0-or-later
# Use an isolated config and a hidden desktop, with no bundled tools available.
param([string]$Dependencies = "$PSScriptRoot\..\..\third_party")
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$sdk = Join-Path (Resolve-Path -LiteralPath $Dependencies).Path 'lazarus\sdk\{app}'
$fpc = "$sdk\fpc\3.2.2"
$bin = "$fpc\bin\x86_64-win64"
$out = "$root\third_party\out\release-icons"
$config = Join-Path $out ([guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($config)
Set-Content -LiteralPath "$out\lapis-portable.txt" -Value 'test'
$saved = $env:Path
Push-Location $root
try {
    $env:Path = "$bin;$saved"
    & "$bin\windres.exe" --preprocessor=cpp.exe -I Source/Lazarus -O res -o third_party/out/LapisPalette.res Source/Lazarus/LapisPalette.rc
    if ($LASTEXITCODE) { throw 'Resource compilation failed' }
    $paths = @('components\lazutils\lib','components\lazcontrols\lib','lcl\units',
        'packager\units','components\freetype\lib') | ForEach-Object { "-Fu$sdk\$_\x86_64-win64" }
    & "$bin\fpc.exe" -n -B -Mdelphi -FcUTF8 -gl -Cr -Co -Ci -FuSource -FuSource\Lazarus @paths `
        "-Fu$fpc\units\x86_64-win64\*" "-Fu$sdk\lcl\units\x86_64-win64\win32" `
        "-Fu$sdk\components\synedit\units\x86_64-win64\win32" "-FU$out" "-FE$out" tests\lazarus\ReleaseIconTests.lpr
    if ($LASTEXITCODE) { throw 'Icon tests failed to compile' }
    & "$env:windir\Microsoft.NET\Framework64\v4.0.30319\csc.exe" /nologo "/out:$out\HiddenDesktop.exe" tests\lazarus\HiddenDesktop.cs
    if ($LASTEXITCODE) { throw 'HiddenDesktop failed to compile' }
    & "$out\HiddenDesktop.exe" 30 ('"' + $out + '\ReleaseIconTests.exe" -c "' + $config + '"')
    if ($LASTEXITCODE) { throw "Icon tests failed with exit code $LASTEXITCODE" }
} finally {
    Pop-Location
    $env:Path = $saved
}
