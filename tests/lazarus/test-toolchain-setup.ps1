# SPDX-License-Identifier: GPL-2.0-or-later
# Run with the existing local Win64 SDK. Optional real compiler probes are explicit.
param(
    [string]$Sdk = "$PSScriptRoot\..\..\third_party\lazarus\sdk\{app}",
    [string]$Toolchains = ''
)
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path "$PSScriptRoot\..\..").Path
$Sdk = (Resolve-Path -LiteralPath $Sdk).Path
$bin = "$Sdk\fpc\3.2.2\bin\x86_64-win64"
$out = "$root\third_party\out\setup-$([guid]::NewGuid().ToString('N'))"
New-Item -ItemType Directory -Path $out | Out-Null
$oldPath = $env:PATH
Push-Location $root
try {
    $env:PATH = "$bin;$Sdk;$oldPath"
    & "$bin\windres.exe" --preprocessor=cpp.exe -I Source/Lazarus -O res -o third_party/out/LapisPalette.res Source/Lazarus/LapisPalette.rc
    if ($LASTEXITCODE) { throw 'Palette resource compilation failed' }
    $units = @("-Fu$Sdk\components\lazutils\lib\x86_64-win64", "-Fu$Sdk\lcl\units\x86_64-win64",
        "-Fu$Sdk\lcl\units\x86_64-win64\win32", "-Fu$Sdk\components\synedit\units\x86_64-win64\win32",
        "-Fu$Sdk\components\lazedit\lib\x86_64-win64")
    & "$bin\fpc.exe" -Mdelphi -FcUTF8 -B -gl -Cr -Co -Ci -FuSource -FuSource\Lazarus @units "-FU$out" "-FE$out" tests\lazarus\ToolchainSetupTests.lpr
    if ($LASTEXITCODE) { throw 'Toolchain test build failed' }
    & "$env:WINDIR\Microsoft.NET\Framework64\v4.0.30319\csc.exe" /nologo "/out:$out\HiddenDesktop.exe" tests\lazarus\HiddenDesktop.cs
    if ($LASTEXITCODE) { throw 'HiddenDesktop build failed' }
    $cmd = '"' + $out + '\ToolchainSetupTests.exe"'
    if ($Toolchains) { $cmd += ' "' + (Resolve-Path -LiteralPath $Toolchains).Path + '"' }
    & "$out\HiddenDesktop.exe" 45 $cmd
    if ($LASTEXITCODE) { throw "Toolchain tests failed ($LASTEXITCODE). See $out" }
} finally {
    Pop-Location
    $env:PATH = $oldPath
}
