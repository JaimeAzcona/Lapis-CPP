# Python Run in the real IDE with its own console window: interactive input, Unicode
# output, ConsolePauser, Abort and an IDE that disappears mid-run. Needs an installed
# Python 3; the IDE finds it without PATH changes or saved settings.
param([string]$Exe)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
Import-Module (Join-Path $root 'tests\ide\IdeDriver.psm1') -Force
if (!$Exe) { $Exe = Join-Path $root 'third_party\out\IDE\devcpp.exe' }
$Exe = (Resolve-Path -LiteralPath $Exe).Path
$dir = Join-Path $root ('third_party\out\python console ' + [guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($dir)
$source = Join-Path $dir 'main.py'
$mode = Join-Path $dir 'mode.txt'
$ini = Join-Path $dir 'devcpp.ini'
# The program types into its own console, reads it back with input() and checks that
# its Unicode output reached the console buffer unchanged.
[IO.File]::WriteAllText($source, @"
import ctypes, os, sys, time
from ctypes import wintypes
k = ctypes.WinDLL('kernel32', use_last_error=True)
class KEY(ctypes.Structure):
    _fields_ = [('down', wintypes.BOOL), ('repeat', wintypes.WORD), ('vk', wintypes.WORD),
                ('scan', wintypes.WORD), ('char', wintypes.WCHAR), ('state', wintypes.DWORD)]
class REC(ctypes.Structure):
    _fields_ = [('type', wintypes.WORD), ('pad', wintypes.WORD), ('key', KEY)]
def key(ch):
    recs = (REC * 2)()
    for i in range(2):
        recs[i].type = 1
        recs[i].key.down = i == 0
        recs[i].key.repeat = 1
        recs[i].key.vk = 13 if ch == '\r' else ord(ch.upper())
        recs[i].key.char = ch
    n = wintypes.DWORD()
    return k.WriteConsoleInputW(k.GetStdHandle(-10), recs, 2, ctypes.byref(n)) and n.value == 2
here = os.path.dirname(os.path.abspath(__file__))
m = open(os.path.join(here, 'mode.txt')).read().strip()
if m == 'sleep':
    open(os.path.join(here, 'pid.txt'), 'w').write(str(os.getpid()))
    time.sleep(120)
    sys.exit(0)
text = 'héllo αβγ ü'
print(text, flush=True)
class COORD(ctypes.Structure):
    _fields_ = [('X', ctypes.c_short), ('Y', ctypes.c_short)]
class INFO(ctypes.Structure):
    _fields_ = [('size', COORD), ('cursor', COORD), ('attr', wintypes.WORD), ('win', ctypes.c_short * 4), ('max', COORD)]
info = INFO()
out = k.GetStdHandle(-11)
k.GetConsoleScreenBufferInfo(out, ctypes.byref(info))
buf = ctypes.create_unicode_buffer(len(text))
n = wintypes.DWORD()
k.ReadConsoleOutputCharacterW(out, buf, len(text), COORD(0, info.cursor.Y - 1), ctypes.byref(n))
if buf.value != text: sys.exit(5)
if not (key('4') and key('2') and key('\r')): sys.exit(2)
if input() != '42': sys.exit(3)
open(os.path.join(here, m + '.ok'), 'w').write('42')
if m == 'accept' and not key('a'): sys.exit(4)
sys.exit(23)
"@)
function Wait-Log([string]$pattern) {
    $until = (Get-Date).AddSeconds(40)
    do {
        Start-Sleep -Milliseconds 200
        $log = (Get-IdeControlTexts $main 'Edit') -join [Environment]::NewLine
        if ($log -match $pattern) { return }
    } until ($p.HasExited -or (Get-Date) -gt $until)
    throw "Missing $pattern. $log"
}
function Start-Run([string]$scenario, [string]$action) {
    [IO.File]::WriteAllText($mode, $scenario)
    Invoke-IdeMenu $main $action
    $result = Join-Path $dir "$scenario.ok"
    $until = (Get-Date).AddSeconds(60)
    do {
        Start-Sleep -Milliseconds 200
        if ((Test-Path $result) -and ([IO.File]::ReadAllText($result) -eq '42')) { return }
    } until ($p.HasExited -or (Get-Date) -gt $until)
    throw "Missing console result for $scenario. $(Get-IdeControlTexts $main 'Edit')"
}
function Start-Ide {
    $script:p = Start-Process $Exe -ArgumentList ('-c "' + $dir + '" "' + $source + '"') -WindowStyle Hidden -WorkingDirectory $dir -PassThru
    $until = (Get-Date).AddSeconds(25)
    do {
        Start-Sleep -Milliseconds 200
        $win = [LapisIde]::TopWindows($p.Id) | Where-Object { $_ -match '\|Window\|.*main.py - Lapis' } | Select-Object -First 1
    } until ($win -or $p.HasExited -or (Get-Date) -gt $until)
    if (!$win) { throw 'Missing Python console fixture editor' }
    $script:main = [IntPtr][long]($win -split '\|')[0]
}
function Get-Children([string]$name) {
    @(Get-CimInstance Win32_Process -Filter "Name='$name'" | Where-Object { $_.ParentProcessId -eq $p.Id })
}
foreach ($pause in 1,0) {
    if (!$pause) { [IO.File]::WriteAllLines($ini, @('[Options]', 'ConsolePause=0')) }
    Start-Ide
    try {
        if ($pause) {
            Start-Run 'pause' '^Execute > Run$'
            Start-Sleep -Milliseconds 450
            $child = @(Get-Children 'ConsolePauser.exe')
            if ($child.Count -ne 1) { throw ("The Python console did not pause. " + ((Get-IdeControlTexts $main "Edit") -join " | ") + " children: " + ((Get-CimInstance Win32_Process | Where-Object { $_.ParentProcessId -eq $p.Id } | % Name) -join ",")) }
            Invoke-IdeMenu $main '^Execute > Abort Compilation'
            Wait-Log 'Stopped'
            if (Get-Process -Id $child[0].ProcessId -ErrorAction SilentlyContinue) { throw 'Pauser survived cancellation' }
            Write-Host '[PASS] Python console input, Unicode output, pause and stop'
            Start-Run 'accept' '^Execute > Run$'
            Wait-Log 'Exit code 23'
            Write-Host '[PASS] Python exit code through the pauser and repeated run'
        } else {
            Start-Run 'direct' '^Execute > Compile +Run$'
            Wait-Log 'Exit code 23'
            if ((Get-IdeControlTexts $main 'Edit') -match 'ConsolePauser\.exe') { throw 'Disabled pauser launched' }
            Write-Host '[PASS] Python direct console input and exit code'
            # The job object ends the program when the IDE process disappears.
            [IO.File]::WriteAllText($mode, 'sleep')
            Invoke-IdeMenu $main '^Execute > Run$'
            $pidFile = Join-Path $dir 'pid.txt'
            $until = (Get-Date).AddSeconds(20)
            while (!(Test-Path $pidFile) -and (Get-Date) -lt $until) { Start-Sleep -Milliseconds 200 }
            Start-Sleep -Milliseconds 300
            $python = [int][IO.File]::ReadAllText($pidFile)
            if (!(Get-Process -Id $python -ErrorAction SilentlyContinue)) { throw 'Python did not start' }
            $p.Kill()
            $p.WaitForExit(5000) | Out-Null
            $until = (Get-Date).AddSeconds(10)
            while ((Get-Process -Id $python -ErrorAction SilentlyContinue) -and (Get-Date) -lt $until) { Start-Sleep -Milliseconds 200 }
            if (Get-Process -Id $python -ErrorAction SilentlyContinue) { throw 'Python outlived the IDE' }
            Write-Host '[PASS] no orphaned Python when the IDE process ends'
            continue
        }
        Invoke-IdeMenu $main '^File > Exit$'
        if (!$p.WaitForExit(5000) -or $p.ExitCode) { throw 'Unclean IDE exit' }
    } finally {
        if (!$p.HasExited) { $p.Kill() }
    }
}
