# Share the original IDE's PrintWindow sampling and RGB acceptance thresholds.
param([string]$Exe)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
Import-Module (Join-Path $root 'tests\ide\IdeDriver.psm1') -Force
. (Join-Path $root 'tests\ide\ThemeShot.ps1')
if (!$Exe) { $Exe = Join-Path $root 'third_party\out\IDE\devcpp.exe' }
$Exe = (Resolve-Path -LiteralPath $Exe).Path
$dir = Join-Path $root ('third_party\out\theme-' + [guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($dir)
$ini = Join-Path $dir 'devcpp.ini'
$src = Join-Path $dir 'theme.cpp'
[IO.File]::WriteAllText($src,'int main() { return 0; }')
Add-Type -Name ThemeControl -Namespace Lapis -MemberDefinition @"
    [System.Runtime.InteropServices.DllImport("user32.dll")] public static extern IntPtr GetParent(IntPtr h);
    [System.Runtime.InteropServices.DllImport("user32.dll")] public static extern int GetDlgCtrlID(IntPtr h);
    [System.Runtime.InteropServices.DllImport("dwmapi.dll")] public static extern int DwmGetWindowAttribute(IntPtr h, int attribute, out int value, int size);
"@
function Find-Window([string]$pattern) {
    $until = (Get-Date).AddSeconds(16)
    do {
        Start-Sleep -Milliseconds 170
        $w = [LapisIde]::TopWindows($p.Id) | Where-Object { $_ -match $pattern } | Select-Object -First 1
        if ($w) { return [IntPtr][long]($w -split '\|')[0] }
    } until ($p.HasExited -or (Get-Date) -gt $until)
    throw "Missing $pattern. $([LapisIde]::TopWindows($p.Id))"
}
function Test-Colors([string]$name, [int]$style, [int]$background) {
    Start-Sleep -Milliseconds 650
    $values = Get-Content $ini
    if ($values -notcontains "Style=$style") { throw "Missing Style=$style in $values" }
    $shot = Join-Path $dir "$name.png"
    $sc = [LapisThemeShot]::ModeColor($main, $status, $shot)
    $ec = [LapisThemeShot]::ModeColor($main, $ed, '')
    $r = ($sc -shr 16) -band 255
    $b = $sc -band 255
    $mean = ($r + (($sc -shr 8) -band 255) + $b) / 3
    $detail = '{0} status #{1:X6}, editor #{2:X6}' -f $name,$sc,$ec
    if (($style -eq 10 -and ($mean -gt 90 -or $b-$r -lt 10)) -or
        ($style -eq 9 -and ($mean -lt 180 -or $b-$r -lt 6)) -or
        ($style -eq 1 -and [Math]::Abs($b-$r) -gt 3) -or $ec -ne $background) {
        throw "$detail. Snapshot at $shot"
    }
    # The title bar follows the dark style (DWMWA_USE_IMMERSIVE_DARK_MODE) where Windows supports it.
    $dark = 0
    if ([Lapis.ThemeControl]::DwmGetWindowAttribute($main, 20, [ref]$dark, 4) -eq 0 -and ($dark -ne 0) -ne ($style -eq 10)) {
        throw "$detail. Dark title bar is $dark"
    }
    Write-Host "[PASS] $detail, dark title $dark"
}
function Select-Setting([string]$title, [int]$count, [int]$index) {
    Invoke-IdeMenu $main "^Tools > $title"
    $win = Find-Window "\|$title$"
    $items = [LapisIde]::Children($win)
    $combo = $items | Where-Object { $_ -match '\|LCLComboBox\|' } |
        ForEach-Object { [IntPtr][long]($_ -split '\|')[0] } |
        Where-Object { [LapisIde]::SendMessage($_,0x146,[IntPtr]::Zero,[IntPtr]::Zero).ToInt32() -eq $count } |
        Select-Object -First 1
    if (!$combo) { throw "Missing $count-item list. $items" }
    [void][LapisIde]::SendMessage($combo, 0x14e, [IntPtr]$index, [IntPtr]::Zero)
    $id = [Lapis.ThemeControl]::GetDlgCtrlID($combo)
    [void][LapisIde]::SendMessage([Lapis.ThemeControl]::GetParent($combo),0x111,[IntPtr](65536 + ($id -band 65535)),$combo)
    if ($count -eq 16 -and [LapisIde]::Text($combo) -ne 'Lapis Dark') { throw 'Missing Lapis Dark scheme' }
    $ok = $items | Where-Object { $_ -match '\|Button\|OK$' } | Select-Object -First 1
    if (!$ok) { throw 'Missing OK' }
    [void][LapisIde]::PostMessage([IntPtr][long]($ok -split '\|')[0],0xf5,[IntPtr]::Zero,[IntPtr]::Zero)
}
foreach ($pass in 1,2) {
    $p = Start-Process $Exe -ArgumentList ('-c "' + $dir + '" "' + $src + '"') -WindowStyle Hidden -WorkingDirectory $dir -PassThru
    try {
        $main = Find-Window '\|Window\|.*theme.cpp - Lapis'
        $all = [LapisIde]::Children($main)
        $status = $all | Where-Object { $_ -match '\|Static\|\s*Ready$' } | Select-Object -First 1
        if (!$status) { throw "Missing status area. $all" }
        $status = [IntPtr][long]($status -split '\|')[0]
        $tabs = $all | Where-Object { $_ -match '\|SysTabControl32\|' } |
            ForEach-Object { [IntPtr][long]($_ -split '\|')[0] } |
            Where-Object { [LapisIde]::TabCaptions($_) -contains 'theme.cpp' } | Select-Object -First 1
        if (!$tabs) { throw "No source tab. $all" }
        $editor = [LapisIde]::Children($tabs) | Where-Object { $_ -match '\|Window\|' } | Select-Object -Last 1
        $ed = [IntPtr][long]($editor -split '\|')[0]
        if ($pass -eq 1) {
            Test-Colors 'initial' 9 0xffffff
            if ((Get-Content $ini) -notcontains 'ReservedWord=$00913D0B, clNone, 1, 0, 0') { throw 'Wrong initial keywords' }
            Select-Setting 'Editor Options' 16 15
            Test-Colors 'editor-dark' 9 0x0f1a2e
            Select-Setting 'Environment Options' 3 2
            Test-Colors 'dark' 10 0x0f1a2e
        } else {
            Test-Colors 'restart' 10 0x0f1a2e
            Select-Setting 'Environment Options' 3 1
            Test-Colors 'light' 9 0xffffff
            Select-Setting 'Environment Options' 3 0
            Test-Colors 'windows' 1 0xffffff
        }
        Invoke-IdeMenu $main '^File > Exit$'
        if (!$p.WaitForExit(5000) -or $p.ExitCode) { throw 'IDE exit failed' }
    } finally {
        if (!$p.HasExited) { $p.Kill() }
    }
}
