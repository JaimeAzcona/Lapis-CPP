# Reuse the original recovery acceptance scenario with real LCL buffers.
param([string]$Exe)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
Import-Module (Join-Path $root 'tests\ide\IdeDriver.psm1') -Force
if (!$Exe) { $Exe = Join-Path $root 'third_party\out\IDE\devcpp.exe' }
$Exe = (Resolve-Path -LiteralPath $Exe).Path
$test = Join-Path $root 'third_party\out\EditorTests\EditorTests.exe'
$cfg = Join-Path $root ('third_party\out\recovery-' + [guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($cfg)
$rec = Join-Path $cfg 'recovery'
$src = Join-Path $cfg 'kept.cpp'
$original = 'int a = 1;' + [Environment]::NewLine
[IO.File]::WriteAllText($src, $original)
[IO.File]::WriteAllLines((Join-Path $cfg 'devcpp.ini'), @('[Options]','RecoveryInterval=1'))
$prefix = '// edited ' + [char]0x4e2d + [char]::ConvertFromUtf32(0x1f600)
$argsCfg = '-c "' + $cfg + '"'
function Assert-Copies([string]$skip) {
    $deadline = (Get-Date).AddSeconds(20)
    do {
        Start-Sleep -Milliseconds 200
        $copies = @(Get-ChildItem "$rec\session-*\*.txt" -ErrorAction SilentlyContinue | Where-Object { $_.DirectoryName -ne $skip })
    } until ($copies.Count -ge 2 -or (Get-Date) -gt $deadline)
    $texts = @($copies | ForEach-Object { [IO.File]::ReadAllText($_.FullName) })
    if ($copies.Count -ne 2 -or $texts -cnotcontains ($prefix + $original) -or $texts -cnotcontains 'int untitled_x;') {
        throw "Unexpected recovered content. $texts"
    }
    if ([IO.File]::ReadAllText($src) -cne $original) { throw 'Recovery changed the file on disk' }
    return $copies[0].DirectoryName
}
# LCL TBitBtn captions are painted by the form. Windows reports empty titles.
Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public static class RecoveryLayout {
    [StructLayout(LayoutKind.Sequential)]
    struct Rect { public int Left, Top, Right, Bottom; }
    [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr window, out Rect r);
    public static int Left(IntPtr window) {
        Rect r;
        if (!GetWindowRect(window, out r)) throw new InvalidOperationException();
        return r.Left;
    }
}
"@
function Invoke-Answer($p, [string]$title, [int]$seconds) {
    $deadline = (Get-Date).AddSeconds($seconds)
    do {
        Start-Sleep -Milliseconds 200
        foreach ($win in [LapisIde]::TopWindows($p.Id)) {
            $handle = [IntPtr][long]($win -split '\|')[0]
            $buttons = [LapisIde]::Children($handle)
            $button = $buttons | Where-Object { $_ -match "\|Button\|&?$title$" } | Select-Object -First 1
            if (!$button -and $win -match '\|Window\|Confirmation$') {
                $ordered = @($buttons | Where-Object { $_ -match '\|Button\|$' } |
                    Sort-Object { [RecoveryLayout]::Left([IntPtr][long]($_ -split '\|')[0]) })
                if ($ordered.Count -eq 3) {
                    $button = if ($title -eq 'Yes') { $ordered[0] } else { $ordered[1] }
                }
            }
            if ($button) {
                [void][LapisIde]::PostMessage([IntPtr][long]($button -split '\|')[0], 0xf5, [IntPtr]::Zero, [IntPtr]::Zero)
                return
            }
        }
    } until ($p.HasExited -or (Get-Date) -gt $deadline)
    throw "Expected $title in dialog. $([LapisIde]::TopWindows($p.Id)) $buttons"
}
$p = Start-Process $test -ArgumentList ('--prepare-recovery ' + $argsCfg + ' "' + $src + '"') -WindowStyle Hidden -PassThru -WorkingDirectory $cfg
try {
    $old = Assert-Copies ''
    Write-Host '[PASS] live timer copied named and untitled edits'
    $other = Start-Process $Exe -ArgumentList $argsCfg -WindowStyle Hidden -PassThru -WorkingDirectory $cfg
    try {
        $deadline = (Get-Date).AddSeconds(10)
        do {
            Start-Sleep -Milliseconds 200
            $wins = [LapisIde]::TopWindows($other.Id)
            if ($wins -match '\|Confirmation$') { throw 'Live session offered for recovery' }
            $main = $wins | Where-Object { $_ -match '\|Window\|Lapis\+\+ 0\.1\.0$' } |
                Where-Object { [LapisIde]::Children([IntPtr][long]($_ -split '\|')[0]) -match 'LCLComboBox' } |
                Select-Object -First 1
        } until ($main -or (Get-Date) -gt $deadline)
        if (!$main) { throw "Second main window missing. $wins" }
        Invoke-IdeMenu ([IntPtr][long]($main -split '\|')[0]) '^File > Exit$'
        if (!$other.WaitForExit(5000) -or $other.ExitCode -or !(Test-Path -LiteralPath $old)) { throw 'Active session lost' }
        Write-Host '[PASS] second instance skipped the live session'
    } finally { if (!$other.HasExited) { $other.Kill() } }
    $p.Kill()
    if (!$p.WaitForExit(5000)) { throw 'Test process remained alive' }
    $p = Start-Process $Exe -ArgumentList $argsCfg -WindowStyle Hidden -PassThru -WorkingDirectory $cfg
    Invoke-Answer $p 'Yes' 15
    $new = Assert-Copies $old
    if ($new -eq $old -or (Test-Path -LiteralPath $old)) { throw 'Old recovery session was not replaced' }
    Write-Host '[PASS] IDE restored both Unicode buffers into a new session without a disk change'
    $window = [LapisIde]::TopWindows($p.Id) | Where-Object { $_ -match '\|Window\|.*Lapis\+\+ 0\.1\.0$' } | Select-Object -First 1
    if (!$window) { throw 'Main form not found' }
    [void][LapisIde]::PostMessage([IntPtr][long]($window -split '\|')[0], 0x10, [IntPtr]::Zero, [IntPtr]::Zero)
    Invoke-Answer $p 'No' 10
    Invoke-Answer $p 'No' 10
    if (!$p.WaitForExit(5000) -or $p.ExitCode -or @(Get-ChildItem $rec -Directory).Count -ne 0 -or
        [IO.File]::ReadAllText($src) -cne $original) { throw 'Normal close failed to clean up safely' }
    Write-Host '[PASS] normal exit discarded edits and removed only the session data'
} finally {
    if (!$p.HasExited) { $p.Kill() }
}
