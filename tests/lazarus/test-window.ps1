# Main window placement and panel sizes, in Delphi's [Options.WindowState] and [Options]
# ProjectWidth / OutputHeight: restored on start, saved on exit, ignored when off screen.
param([string]$Exe)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
Import-Module (Join-Path $root 'tests\ide\IdeDriver.psm1') -Force
if (!$Exe) { $Exe = Join-Path $root 'third_party\out\IDE\devcpp.exe' }
$Exe = (Resolve-Path -LiteralPath $Exe).Path
Add-Type -Namespace LapisWin -Name Place -MemberDefinition @'
[StructLayout(LayoutKind.Sequential)] public struct POINT { public int X, Y; }
[StructLayout(LayoutKind.Sequential)] public struct RECT { public int L, T, R, B; }
[StructLayout(LayoutKind.Sequential)] public struct WINDOWPLACEMENT { public int length, flags, showCmd; public POINT min, max; public RECT normal; }
[DllImport("user32.dll")] public static extern int GetWindowLong(IntPtr h, int index);
[DllImport("user32.dll")] public static extern bool GetWindowPlacement(IntPtr h, ref WINDOWPLACEMENT p);
[DllImport("user32.dll")] public static extern bool SetWindowPlacement(IntPtr h, ref WINDOWPLACEMENT p);
[DllImport("user32.dll")] public static extern IntPtr SetThreadDpiAwarenessContext(IntPtr c);
public static WINDOWPLACEMENT Get(IntPtr h) { var p = new WINDOWPLACEMENT(); p.length = Marshal.SizeOf(p); GetWindowPlacement(h, ref p); return p; }
public static void Set(IntPtr h, int l, int t, int r, int b, int show) {
    var p = new WINDOWPLACEMENT(); p.length = Marshal.SizeOf(p); p.showCmd = show;
    p.normal.L = l; p.normal.T = t; p.normal.R = r; p.normal.B = b; SetWindowPlacement(h, ref p);
}
'@
# The IDE is DPI aware: read and set its placement in physical pixels too.
[void][LapisWin.Place]::SetThreadDpiAwarenessContext([IntPtr](-4))
$dir = Join-Path $root ('third_party\out\window-' + [guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($dir)
$ini = Join-Path $dir 'devcpp.ini'
$src = Join-Path $dir 'main.cpp'
[IO.File]::WriteAllText($src, "int main() { return 0; }`r`n")

function Start-Ide {
    $script:p = Start-Process $Exe -ArgumentList ('-c "' + $dir + '" "' + $src + '"') -WorkingDirectory $dir -PassThru
    $deadline = (Get-Date).AddSeconds(15)
    do {
        Start-Sleep -Milliseconds 200
        $w = [LapisIde]::TopWindows($p.Id) | Where-Object { $_ -match 'main.cpp - Lapis' } | Select-Object -First 1
    } until ($w -or $p.HasExited -or (Get-Date) -gt $deadline)
    if (!$w) { throw "The IDE did not open. $([LapisIde]::TopWindows($p.Id))" }
    Start-Sleep -Milliseconds 700
    return [IntPtr][long]($w -split '\|')[0]
}
function Stop-Ide([IntPtr]$main) {
    Invoke-IdeMenu $main '^File > Exit$' | Out-Null
    if (!$p.WaitForExit(8000) -or $p.ExitCode) { throw 'IDE exit failed' }
}

function Find-Main {
    $w = [LapisIde]::TopWindows($p.Id) | Where-Object { $_ -match 'main.cpp - Lapis' } | Select-Object -First 1
    if (!$w) { throw 'Main window unavailable after state change' }
    [IntPtr][long]($w -split '\|')[0]
}

function Read-Ini { return @(Get-Content -LiteralPath $ini) }

try {
    # 1. A saved normal placement and panel sizes are restored.
    [IO.File]::WriteAllLines($ini, @('[Other]', 'keep=1', '[Options.WindowState]', 'Left=120', 'Top=90', 'Right=1020',
        'Bottom=740', 'ShowCmd=1', 'Flags=0', '[Options]', 'ProjectWidth=260', 'OutputHeight=210', 'UseClangd=0'))
    $main = Start-Ide
    $place = [LapisWin.Place]::Get($main)
    if ($place.showCmd -ne 1 -or $place.normal.L -ne 120 -or $place.normal.T -ne 90 -or $place.normal.R -ne 1020 -or $place.normal.B -ne 740) {
        throw "Placement not restored: $($place.showCmd) $($place.normal.L),$($place.normal.T),$($place.normal.R),$($place.normal.B)"
    }
    Write-Host '[PASS] saved window placement restored'
    Invoke-IdeMenu $main '^View > Full Screen$' | Out-Null
    Start-Sleep -Milliseconds 500
    $main = Find-Main
    if (([LapisWin.Place]::GetWindowLong($main, -16) -band 0x00C00000) -ne 0) { throw 'Full screen retained the caption' }
    Invoke-IdeMenu $main '^View > Full Screen$' | Out-Null
    Start-Sleep -Milliseconds 500
    $main = Find-Main
    $restored = [LapisWin.Place]::Get($main)
    if ($restored.showCmd -ne 1 -or $restored.normal.L -ne 120 -or $restored.normal.T -ne 90 -or
        $restored.normal.R -ne 1020 -or $restored.normal.B -ne 740) { throw "Normal placement lost after full screen: $($restored.showCmd) $($restored.normal.L),$($restored.normal.T),$($restored.normal.R),$($restored.normal.B)" }
    Write-Host '[PASS] full screen restores normal placement'
    # 2. The user moves and maximizes the window; Exit saves it, keeping the other settings.
    [LapisWin.Place]::Set($main, 150, 110, 1100, 800, 1)
    Start-Sleep -Milliseconds 300
    [LapisWin.Place]::Set($main, 150, 110, 1100, 800, 3)
    Start-Sleep -Milliseconds 500
    Invoke-IdeMenu $main '^View > Full Screen$' | Out-Null
    Start-Sleep -Milliseconds 500
    $main = Find-Main
    Invoke-IdeMenu $main '^View > Full Screen$' | Out-Null
    Start-Sleep -Milliseconds 500
    $main = Find-Main
    if (([LapisWin.Place]::Get($main)).showCmd -ne 3) { throw 'Maximized state lost after full screen' }
    Invoke-IdeMenu $main '^View > Full Screen$' | Out-Null
    Start-Sleep -Milliseconds 500
    $main = Find-Main
    Stop-Ide $main
    $saved = Read-Ini
    # The panels kept the sizes they were given: saved as restored, not scaled again.
    foreach ($entry in 'keep=1', 'Left=150', 'Top=110', 'Right=1100', 'Bottom=800', 'ShowCmd=3', 'Flags=2', 'UseClangd=0',
        'ProjectWidth=260', 'OutputHeight=210') {
        if ($saved -notcontains $entry) { throw "Missing $entry after exit. $saved" }
    }
    Write-Host '[PASS] full-screen exit saves maximized placement and original panels'
    # 3. Restart: maximized again, with the same normal rectangle to restore to.
    $main = Start-Ide
    $place = [LapisWin.Place]::Get($main)
    if ($place.showCmd -ne 3 -or $place.normal.L -ne 150 -or $place.normal.R -ne 1100) {
        throw "Maximized state not restored: $($place.showCmd) $($place.normal.L)-$($place.normal.R)"
    }
    Write-Host '[PASS] maximized window and its normal size restored'
    Stop-Ide $main
    if ((Read-Ini) -notcontains 'ProjectWidth=260' -or (Read-Ini) -notcontains 'OutputHeight=210') {
        throw "Panel sizes changed across restarts. $(Read-Ini)"
    }
    Write-Host '[PASS] panel sizes stable across restarts'
    # 4. A placement off every monitor (a disconnected screen) is ignored.
    $lines = Read-Ini | ForEach-Object { $_ -replace '^Left=\d+$', 'Left=-30000' -replace '^Right=\d+$', 'Right=-29000' -replace '^ShowCmd=\d+$', 'ShowCmd=1' }
    [IO.File]::WriteAllLines($ini, $lines)
    $main = Start-Ide
    $place = [LapisWin.Place]::Get($main)
    if ($place.normal.L -le -20000) { throw 'An off-screen placement was used' }
    Write-Host '[PASS] off-screen placement ignored'
    Stop-Ide $main
} finally {
    if ($p -and !$p.HasExited) { $p.Kill() }
}
