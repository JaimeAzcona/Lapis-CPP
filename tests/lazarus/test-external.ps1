# Files changed, deleted or renamed outside the IDE: the real prompts in the running IDE.
param([string]$Exe)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
Import-Module (Join-Path $root 'tests\ide\IdeDriver.psm1') -Force
. (Join-Path $PSScriptRoot 'IdeDialogs.ps1')
if (!$Exe) { $Exe = Join-Path $root 'third_party\out\IDE\devcpp.exe' }
$Exe = (Resolve-Path -LiteralPath $Exe).Path
$dir = Join-Path $root ('third_party\out\external-' + [guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($dir)
$src = Join-Path $dir 'main.cpp'
$other = Join-Path $dir 'other.cpp'
[IO.File]::WriteAllText($src, "int main() { return 0; }`r`n")
[IO.File]::WriteAllText($other, "int other;`r`n")

function Get-Captions {
    foreach ($w in [LapisIde]::Children($main)) {
        if ($w -match '\|SysTabControl32\|') {
            $caps = [LapisIde]::TabCaptions([IntPtr][long]($w -split '\|')[0])
            if ($caps -match '\.cpp') { return @($caps) }
        }
    }
    return @()
}
function Wait-Captions([scriptblock]$ok, [string]$what) {
    $deadline = (Get-Date).AddSeconds(8)
    do {
        Start-Sleep -Milliseconds 200
        $caps = Get-Captions
        if (& $ok $caps) { return }
    } until ((Get-Date) -gt $deadline)
    throw "$what. Tabs: $($caps -join ', ')"
}
function Answer([string]$title, [string]$button) {
    $dlg = Wait-LclWindow $p ([regex]::Escape($title) + '$')
    $b = [LapisIde]::Children($dlg) | Where-Object { $_ -match ('\|Button\|&?' + [regex]::Escape($button) + '$') } | Select-Object -First 1
    if (!$b) { throw "No $button button. $([LapisIde]::Children($dlg))" }
    [void][LapisIde]::PostMessage([IntPtr][long]($b -split '\|')[0], 0xf5, [IntPtr]::Zero, [IntPtr]::Zero)
    Start-Sleep -Milliseconds 500
}
function Assert-NoDialog([string]$title) {
    Start-Sleep -Milliseconds 2500
    if ([LapisIde]::TopWindows($p.Id) | Where-Object { $_ -match ([regex]::Escape($title) + '$') }) { throw "$title asked twice" }
}

$p = Start-Process $Exe -ArgumentList ('-c "' + $dir + '" "' + $other + '" "' + $src + '"') -WorkingDirectory $dir -PassThru -WindowStyle Hidden
try {
    $main = Wait-LclWindow $p '\|Window\|.*main.cpp - Lapis'
    Wait-Captions { param($c) ($c -contains 'main.cpp') -and ($c -contains 'other.cpp') } 'Both files open'

    [IO.File]::WriteAllText($src, "int main() { return 1; }`r`n")
    Start-Sleep -Milliseconds 2500
    if ([LapisIde]::TopWindows($p.Id) | Where-Object { $_ -match 'File changed$' }) { throw 'Clean buffer asked instead of reloading' }
    Wait-Captions { param($c) $c -contains 'main.cpp' } 'Clean buffer marked modified'
    Write-Host '[PASS] clean buffer reloaded without a prompt'

    # Keep mine / Reload on a modified buffer: EditorTests ExternalChanges (no typing into SynEdit here).
    Move-Item -LiteralPath $src -Destination (Join-Path $dir 'renamed.cpp')
    Answer 'File removed' 'Keep open as unsaved'
    Wait-Captions { param($c) $c -contains 'main.cpp *' } 'Removed file not kept as unsaved'
    Assert-NoDialog 'File removed'
    Remove-Item -LiteralPath $other
    Answer 'File removed' 'Close'
    Wait-Captions { param($c) -not ($c -match '^other\.cpp') } 'Removed clean file not closed'
    Write-Host '[PASS] renamed file kept as unsaved, deleted file closed'

    # Save the kept buffer back under its old name, then exit cleanly.
    Invoke-IdeMenu $main '^File > Save$' | Out-Null
    Answer 'Warning' 'Yes'
    if ([IO.File]::ReadAllText($src) -ne "int main() { return 1; }`r`n") { throw 'Kept buffer was not saved back' }
    Invoke-IdeMenu $main '^File > Exit$'
    if (!$p.WaitForExit(8000) -or $p.ExitCode) { throw 'IDE exit failed' }
    Write-Host '[PASS] kept buffer saved back and clean exit'
} finally {
    if (!$p.HasExited) { $p.Kill() }
}
