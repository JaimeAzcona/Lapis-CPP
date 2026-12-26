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
    [System.Runtime.InteropServices.DllImport("user32.dll")] public static extern IntPtr FindWindow(string cls, string title);
    [System.Runtime.InteropServices.DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
"@
# Dark parts are dark (mean below 90) in style 10 and light (mean above 180) otherwise.
function Test-Part([string]$name, [int]$style, [IntPtr]$top, [IntPtr]$ctl) {
    $c = [LapisThemeShot]::ModeColor($top, $ctl, '')
    $mean = ((($c -shr 16) -band 255) + (($c -shr 8) -band 255) + ($c -band 255)) / 3
    $detail = '{0} #{1:X6} in style {2}' -f $name,$c,$style
    if (($style -eq 10 -and $mean -gt 90) -or ($style -ne 10 -and $mean -lt 180)) {
        $shot = Join-Path $dir ($name -replace '\W','-') + '.png'
        [void][LapisThemeShot]::ModeColor($top, $ctl, $shot)
        throw "$detail. Snapshot at $shot"
    }
    Write-Host "[PASS] $detail"
}
# The File menu, opened from the menu bar (SC_KEYMENU), and closed again.
function Test-Menu([int]$style) {
    [void][Lapis.ThemeControl]::SetForegroundWindow($main)
    [void][LapisIde]::PostMessage($main, 0x112, [IntPtr]0xF100, [IntPtr][int][char]'f')
    $menu = [IntPtr]::Zero
    $until = (Get-Date).AddSeconds(5)
    while ($menu -eq [IntPtr]::Zero -and (Get-Date) -lt $until) {
        Start-Sleep -Milliseconds 150
        $menu = [Lapis.ThemeControl]::FindWindow('#32768', $null)
    }
    if ($menu -eq [IntPtr]::Zero) { throw 'The File menu did not open' }
    Start-Sleep -Milliseconds 300
    try { Test-Part "menu" $style $menu $menu }
    finally {
        # WM_CANCELMODE ends the menu loop (popup and menu bar selection).
        [void][LapisIde]::SendMessage($main, 0x1F, [IntPtr]::Zero, [IntPtr]::Zero)
        $until = (Get-Date).AddSeconds(5)
        while ([Lapis.ThemeControl]::FindWindow('#32768', $null) -ne [IntPtr]::Zero -and (Get-Date) -lt $until) {
            Start-Sleep -Milliseconds 100
        }
        Start-Sleep -Milliseconds 300
    }
}
function Test-ProductivityDialogs([int]$style) {
    $dialogs = @(
        @('^File > Quick Open File', '\|Quick Open File$'),
        @('^Tools > Keyboard Shortcuts', '\|Keyboard Shortcuts$'),
        @('^Tools > External Tools > Configure External Tools', '\|Configure External Tools$'),
        @('^Tools > Python Package Manager', '\|Python Package Manager$'),
        @('^File > File Properties', '\|File Properties$'),
        @('^Search > TODO and FIXME', '\|TODO and FIXME$')
    )
    foreach ($entry in $dialogs) {
        Invoke-IdeMenu $main $entry[0] | Out-Null
        $win = Find-Window $entry[1]
        try {
            Start-Sleep -Milliseconds 500
            Test-Part ("productivity " + $entry[1] + " " + $style) $style $win $win
        } finally {
            [void][LapisIde]::PostMessage($win, 0x10, [IntPtr]::Zero, [IntPtr]::Zero)
            Start-Sleep -Milliseconds 500
        }
    }
}
# Radio and check box captions in the Find dialog stay readable: bright text in the dark
# style (the dark Explorer theme alone draws radio captions black).
function Test-FindDialog([int]$style) {
    Invoke-IdeMenu $main '^Search > Find\.\.\.'
    $win = Find-Window '\|Find Text$'
    Start-Sleep -Milliseconds 600
    try {
        $items = [LapisIde]::Children($win)
        # Unchecked controls: their glyphs stay below the brightness level, only text exceeds it.
        foreach ($caption in 'Backward', 'C&ase sensitive') {
            $b = $items | Where-Object { $_ -match "\|Button\|$caption$" } | Select-Object -First 1
            if (!$b) { throw "Missing $caption. $items" }
            $n = [LapisThemeShot]::BrightPixels($win, [IntPtr][long]($b -split '\|')[0], 190)
            if ($style -eq 10 -and $n -lt 15) {
                [void][LapisThemeShot]::ModeColor($win, $win, (Join-Path $dir 'find-dialog.png'))
                throw "$caption caption is not readable in the dark style ($n bright pixels). Snapshot in $dir"
            }
            Write-Host "[PASS] $caption caption, $n bright pixels in style $style"
        }
        # An empty search raises a message; in the dark style it is a themed LCL form, not
        # the native (always light) task dialog.
        $find = $items | Where-Object { $_ -match '\|Button\|&Find$' } | Select-Object -First 1
        $before = [LapisIde]::TopWindows($p.Id)
        [void][LapisIde]::PostMessage([IntPtr][long]($find -split '\|')[0], 0xf5, [IntPtr]::Zero, [IntPtr]::Zero)
        $msg = $null
        $until = (Get-Date).AddSeconds(8)
        while (!$msg -and (Get-Date) -lt $until) {
            Start-Sleep -Milliseconds 200
            $msg = [LapisIde]::TopWindows($p.Id) | Where-Object { $before -notcontains $_ } | Select-Object -First 1
        }
        if (!$msg) { throw 'No message for an empty search' }
        $mw = [IntPtr][long]($msg -split '\|')[0]
        try {
            if ($msg -notmatch '\|Window\|') { throw "The dark-style message is not an LCL form: $msg" }
            Start-Sleep -Milliseconds 500
            Test-Part 'empty search message' $style $mw $mw
            $okb = [LapisIde]::Children($mw) | Where-Object { $_ -match '\|Button\|' } | Select-Object -First 1
            if (!$okb) { throw "Missing the button in the message. $([LapisIde]::Children($mw))" }
            Test-Part 'message OK button' $style $mw ([IntPtr][long]($okb -split '\|')[0])
            # The message text is painted with the form's font colour: bright on the dark form.
            $n = [LapisThemeShot]::BrightPixels($mw, $mw, 190)
            if ($n -lt 150) { throw "The message text is not readable ($n bright pixels)" }
            Write-Host "[PASS] message text, $n bright pixels"
            if ($env:LAPIS_THEME_SHOTS) { [void][LapisThemeShot]::ModeColor($mw, $mw, (Join-Path $env:LAPIS_THEME_SHOTS 'message.png')) }
        } finally {
            $ok = [LapisIde]::Children($mw) | Where-Object { $_ -match '\|Button\|' } | Select-Object -First 1
            if ($ok) { [void][LapisIde]::PostMessage([IntPtr][long]($ok -split '\|')[0], 0xf5, [IntPtr]::Zero, [IntPtr]::Zero) }
            else { [void][LapisIde]::PostMessage($mw, 0x10, [IntPtr]::Zero, [IntPtr]::Zero) }
            Start-Sleep -Milliseconds 500
        }
    } finally {
        [void][LapisIde]::PostMessage($win, 0x10, [IntPtr]::Zero, [IntPtr]::Zero)
        Start-Sleep -Milliseconds 400
    }
}
$current = 9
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
    $script:current = $style
    $combo = $all | Where-Object { $_ -match '\|LCLComboBox\|' } | Select-Object -First 1
    if (!$combo) { throw "Missing toolbar combo. $all" }
    Test-Part "$name toolbar combo" $style $main ([IntPtr][long]($combo -split '\|')[0])
    Test-Menu $style
    if ($style -eq 10) { Test-FindDialog $style }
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
    # The options page (a tab sheet inside the tab control) has the current style's colours.
    $tabctl = $items | Where-Object { $_ -match '\|SysTabControl32\|' } | Select-Object -First 1
    if (!$tabctl) { throw "Missing option pages. $items" }
    $tabctl = [IntPtr][long]($tabctl -split '\|')[0]
    $page = [LapisIde]::Children($tabctl) | Where-Object { $_ -match '\|Window\|' } |
        ForEach-Object { [IntPtr][long]($_ -split '\|')[0] } |
        Where-Object { [LapisIde]::IsWindowVisible($_) } | Select-Object -First 1
    Start-Sleep -Milliseconds 500
    Test-Part "$title page" $current $win $page
    Test-Part "$title tabs" $current $win $tabctl
    Test-Part "$title list" $current $win $combo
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
        $status = $all | Where-Object { $_ -match '\|Static\|\s*(Ready|Using .+\. Check compilers, debugging and Python in Tools > Toolchain Setup\.)$' } | Select-Object -First 1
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
            Test-ProductivityDialogs 10
        } else {
            Test-Colors 'restart' 10 0x0f1a2e
            Select-Setting 'Environment Options' 3 1
            Test-Colors 'light' 9 0xffffff
            Test-ProductivityDialogs 9
            Select-Setting 'Environment Options' 3 0
            Test-Colors 'windows' 1 0xffffff
        }
        Invoke-IdeMenu $main '^File > Exit$'
        if (!$p.WaitForExit(5000) -or $p.ExitCode) { throw 'IDE exit failed' }
    } finally {
        if (!$p.HasExited) { $p.Kill() }
    }
}
