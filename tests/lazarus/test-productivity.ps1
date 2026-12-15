# Verify personal shortcut settings across IDE restarts in a disposable project.
param([string]$Exe)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
Import-Module (Join-Path $root 'tests\ide\IdeDriver.psm1') -Force
. (Join-Path $PSScriptRoot 'IdeDialogs.ps1')
if (!$Exe) { $Exe = Join-Path $root 'third_party\out\IDE\devcpp.exe' }
$dir = Join-Path $root ('third_party\out\productivity-' + [guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($dir)
$src = Join-Path $dir 'main.cpp'
[IO.File]::WriteAllText($src, 'int main() { return 0; }')
[IO.File]::WriteAllText((Join-Path $dir 'shortcuts.ini'), "[Shortcuts]`r`nFile > New Source File=134`r`n")
function Start-Fixture {
    $script:p = Start-Process $Exe -ArgumentList ('-c "' + $dir + '" "' + $src + '"') -WorkingDirectory $dir -PassThru
    Wait-LclWindow $p 'main.cpp - Lapis'
}
function Stop-Fixture {
    Invoke-IdeMenu $main '^File > Exit$' | Out-Null
    if (!$p.WaitForExit(8000) -or $p.ExitCode) { throw 'IDE did not exit' }
}
function Open-Shortcuts {
    Invoke-IdeMenu $main '^Tools > Keyboard Shortcuts' | Out-Null
    Wait-LclWindow $p '\|Keyboard Shortcuts$'
}
function Close-Dialog([IntPtr]$dialog) {
    [void][LapisIde]::PostMessage($dialog, 0x10, [IntPtr]::Zero, [IntPtr]::Zero)
    Start-Sleep -Milliseconds 300
}
function Assert-Binding([IntPtr]$dialog, [string]$key) {
    $list = [LapisIde]::Children($dialog) | Where-Object { $_ -match '\|SysListView32\|' } | Select-Object -First 1
    if (!$list) { throw 'Shortcut list missing' }
    $handle = [IntPtr][long]($list -split '\|')[0]
    $row = [LapisIde]::ListViewRows($handle, 2) | Where-Object { $_ -eq "File > New Source File | $key" }
    if (!$row) { throw "Shortcut $key missing from settings" }
}
function Click-Button([IntPtr]$dialog, [string]$caption) {
    $button = [LapisIde]::Children($dialog) | Where-Object { $_ -match ("\|Button\|&?" + $caption + '$') } | Select-Object -First 1
    if (!$button) { throw "Missing $caption button" }
    [void][LapisIde]::PostMessage([IntPtr][long]($button -split '\|')[0], 0xf5, [IntPtr]::Zero, [IntPtr]::Zero)
    Start-Sleep -Milliseconds 300
}
try {
    $main = Start-Fixture
    $dialog = Open-Shortcuts
    try { Assert-Binding $dialog 'F23' } finally { Close-Dialog $dialog }
    Write-Host '[PASS] personal shortcut loaded at startup'
    Stop-Fixture
    $main = Start-Fixture
    $dialog = Open-Shortcuts
    Assert-Binding $dialog 'F23'
    Click-Button $dialog 'Defaults'
    Click-Button $dialog 'OK'
    Start-Sleep -Milliseconds 300
    Stop-Fixture
    $main = Start-Fixture
    $dialog = Open-Shortcuts
    try { Assert-Binding $dialog 'Ctrl+N' } finally { Close-Dialog $dialog }
    Write-Host '[PASS] shortcut and restored defaults survive restarts'
    Stop-Fixture
} finally {
    if ($p -and !$p.HasExited) { $p.Kill() }
}
