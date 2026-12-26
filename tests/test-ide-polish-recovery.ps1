# SPDX-License-Identifier: GPL-2.0-or-later
# Exercise the real startup prompt in a disposable config. This launches only
# the specified IDE and leaves the isolated fixture for inspection.
param([Parameter(Mandatory)][string]$Exe)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$exe = (Resolve-Path -LiteralPath $Exe).Path
Import-Module (Join-Path $root 'tests\ide\IdeDriver.psm1') -Force
. (Join-Path $root 'tests\lazarus\IdeDialogs.ps1')
$cfg = Join-Path $root ('third_party\out\PolishRecovery-' + [guid]::NewGuid().ToString('N'))
$rec = Join-Path $cfg 'recovery'
$old = Join-Path $rec ('session-' + [guid]::NewGuid())
[void][IO.Directory]::CreateDirectory($old)
Write-Output "Recovery fixture $cfg"
[IO.File]::WriteAllLines("$cfg\devcpp.ini", @('[Options]', 'RecoveryInterval=1'))
# Keep an actual file on disk that can no longer be opened in a text editor.
[IO.File]::WriteAllBytes("$cfg\binary.cpp", [byte[]](1,0,3))
[IO.File]::WriteAllText("$cfg\valid.cpp", 'original')
$drafts = @{'binary.cpp' = 'unsaved first'; 'valid.cpp' = 'unsaved second'}
foreach ($file in 'binary.cpp','valid.cpp') {
    $base = Join-Path $old ([guid]::NewGuid().ToString())
    [IO.File]::WriteAllText("$base.info", "$cfg\$file")
    [IO.File]::WriteAllText("$base.txt", $drafts[$file])
}
$p = Start-Process -FilePath $exe -WorkingDirectory $cfg -ArgumentList ('-c "' + $cfg + '"') -WindowStyle Hidden -PassThru
try {
    Invoke-LclAnswer $p 'Yes' 12
    $deadline = (Get-Date).AddSeconds(7)
    do {
        Start-Sleep -Milliseconds 150
        $copies = @(Get-ChildItem "$rec\session-*\*.txt" -ErrorAction SilentlyContinue |
            Where-Object { $_.DirectoryName -ne $old })
    } until (($copies.Count -ge 2 -and !(Test-Path -LiteralPath $old)) -or $p.HasExited -or (Get-Date) -gt $deadline)
    if ($p.HasExited -or $copies.Count -ne 2 -or (Test-Path -LiteralPath $old)) {
        throw "Incomplete restore. Replacements $($copies.Count). Windows $([LapisIde]::TopWindows($p.Id))"
    }
    $names = @{}
    foreach ($copy in $copies) {
        $text = [IO.File]::ReadAllText($copy.FullName)
        $names[$text] = [IO.File]::ReadAllText([IO.Path]::ChangeExtension($copy.FullName, '.info')).Trim()
    }
    if (!$names.ContainsKey('unsaved first') -or $names['unsaved first'] -cne '' -or
        $names['unsaved second'] -cne "$cfg\valid.cpp") { throw 'Wrong restore target or content' }
    if (([IO.File]::ReadAllBytes("$cfg\binary.cpp") -join ',') -ne '1,0,3' -or
        [IO.File]::ReadAllText("$cfg\valid.cpp") -cne 'original') { throw 'Disk original changed' }
    Write-Output '[PASS] Both drafts recovered, unreadable original restored untitled, originals intact'
} finally {
    # Simulate a second crash, retaining the replacement snapshots as evidence.
    if (!$p.HasExited) { $p.Kill(); if (!$p.WaitForExit(5000)) { throw 'Test IDE did not stop' } }
}
