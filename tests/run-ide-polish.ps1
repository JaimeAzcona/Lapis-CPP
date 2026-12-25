# Standalone Win64 regression suite for the IDE polish branch.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$sdk = Join-Path $root 'third_party\lazarus\sdk\{app}'
$bin = Join-Path $sdk 'fpc\3.2.2\bin\x86_64-win64'
if (!(Test-Path -LiteralPath "$bin\fpc.cfg")) { throw 'Run scripts\fetch-lazarus.ps1 first' }
$out = Join-Path $root 'third_party\out\IdePolish'
New-Item -ItemType Directory -Force -Path $out | Out-Null
$oldPath = $env:Path
$oldTemp = $env:TEMP
$oldTmp = $env:TMP
$scratch = Join-Path $out 'scratch'
New-Item -ItemType Directory -Force -Path $scratch | Out-Null
Push-Location -LiteralPath $root
try {
    $env:TEMP = $scratch
    $env:TMP = $scratch
    $env:Path = "$bin;$oldPath"
    & "$bin\windres.exe" --preprocessor=cpp.exe -I Source/Lazarus -O res -o third_party/out/LapisPalette.res Source/Lazarus/LapisPalette.rc
    if ($LASTEXITCODE) { throw 'Palette resource compilation failed' }
    $units = 'components\lazutils\lib', 'components\synedit\units', 'lcl\units', 'packager\units'
    $paths = foreach ($unit in $units) { "-Fu$sdk\$unit\x86_64-win64"; "-Fu$sdk\$unit\x86_64-win64\win32" }
    & "$bin\fpc.exe" -Mdelphi -FcUTF8 -B -gl -Cr -Co -Ci -FuSource\Lazarus -FuSource -Futests @paths "-FU$out" "-FE$out" tests\IdePolishTests.lpr
    if ($LASTEXITCODE) { throw 'IDE polish test compilation failed' }
    & "$out\IdePolishTests.exe" --all --format=plain
    if ($LASTEXITCODE) { throw 'IDE polish regressions failed' }
} finally {
    Pop-Location
    $env:Path = $oldPath
    $env:TEMP = $oldTemp
    $env:TMP = $oldTmp
}
