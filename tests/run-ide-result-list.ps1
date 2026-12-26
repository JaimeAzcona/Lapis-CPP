# SPDX-License-Identifier: GPL-2.0-or-later
# Keep the checked owner review independent of the qualification runners.
param([switch]$WithOwnerPatch)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$sdk = Join-Path $root 'third_party\lazarus\sdk\{app}'
$bin = Join-Path $sdk 'fpc\3.2.2\bin\x86_64-win64'
$variant = if ($WithOwnerPatch) { 'candidate' } else { 'baseline' }
$relative = "third_party/out/results-$variant-$([guid]::NewGuid().ToString('N'))"
$out = Join-Path $root $relative
$source = 'Source/Lazarus/LclResultList.pas'
$oldPath = $env:Path
Push-Location -LiteralPath $root
try {
    $env:Path = "$bin;$oldPath"
    New-Item -ItemType Directory -Path "$out/Source/Lazarus" -Force | Out-Null
    Write-Output "Results-list $variant evidence in $out"
    Copy-Item -LiteralPath $source -Destination "$out/$source"
    if ($WithOwnerPatch) {
        & git apply "--directory=$relative" -- docs/owner-review/results-list-font.patch
        if ($LASTEXITCODE) { throw 'Cannot apply owner patch to the scratch copy' }
    }
    # Only the copied unit is on the project search path.
    $paths = foreach ($unit in 'components\lazutils\lib','components\synedit\units','lcl\units','packager\units') {
        "-Fu$sdk\$unit\x86_64-win64"
        "-Fu$sdk\$unit\x86_64-win64\win32"
    }
    & "$bin\fpc.exe" -Mdelphi -FcUTF8 -B -gl -Cr -Co -Ci "-Fu$out/Source/Lazarus" @paths "-FU$out" "-FE$out" tests\IdeResultListChecks.lpr |
        Tee-Object -FilePath "$out/build.log"
    if ($LASTEXITCODE) { throw 'Result-list test compilation failed' }
    $p = Start-Process -FilePath "$out/IdeResultListChecks.exe" -ArgumentList '--all --format=plain' -WorkingDirectory $out -WindowStyle Hidden -PassThru `
        -RedirectStandardOutput "$out/run.log" -RedirectStandardError "$out/run.err"
    if (!$p.WaitForExit(15000)) {
        $p.Kill()
        [void]$p.WaitForExit(5000)
        throw 'Result-list checks timed out'
    }
    $lines = Get-Content -LiteralPath "$out/run.log"
    $lines
    Get-Content -LiteralPath "$out/run.err"
    if ($p.ExitCode -ne 0 -or !($lines -match '^\s*Time:.*\bN:2 E:0 F:0 I:0\s*$')) {
        throw "Result-list checks failed. See $out/run.log"
    }
} finally {
    $env:Path = $oldPath
    Pop-Location
}
