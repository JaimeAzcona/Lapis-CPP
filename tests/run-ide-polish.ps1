# Standalone Win64 regression suite for the IDE polish branch.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$sdk = Join-Path $root 'third_party\lazarus\sdk\{app}'
$bin = Join-Path $sdk 'fpc\3.2.2\bin\x86_64-win64'
if (!(Test-Path -LiteralPath "$bin\fpc.cfg")) { throw 'Run scripts\fetch-lazarus.ps1 first' }
$oldPath = $env:Path
$oldTemp = $env:TEMP
$oldTmp = $env:TMP
$out = Join-Path $root 'third_party\out\IdePolish'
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
    if ($LASTEXITCODE) { throw "IDE polish test compilation failed" }

    # A native modal fixture must never leave the runner waiting indefinitely.
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $log = Join-Path $out "run-$stamp"
    $p = Start-Process -FilePath "$out\IdePolishTests.exe" -WindowStyle Hidden -PassThru -WorkingDirectory $root `
        -ArgumentList '--all --format=plain' -RedirectStandardOutput "$log.log" -RedirectStandardError "$log.err"
    if (!$p.WaitForExit(90000)) {
        $p.Kill()
        [void]$p.WaitForExit(5000)
        throw "IDE polish timed out. See $log.log"
    }
    $lines = Get-Content -LiteralPath "$log.log"
    $lines
    Get-Content -LiteralPath "$log.err"
    if ($p.ExitCode -ne 0 -or !($lines -match "^\s*Time:.*\bN:62 E:0 F:0 I:0\s*$")) {
        throw "IDE polish failed or did not run all 62 checks. See $log.log"
    }
} finally {
    Pop-Location
    $env:Path = $oldPath
    $env:TEMP = $oldTemp
    $env:TMP = $oldTmp
}
