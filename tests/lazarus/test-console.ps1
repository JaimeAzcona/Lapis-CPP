# Verify standard handles on a real child console, without sending desktop keystrokes.
param([string]$Exe)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
Import-Module (Join-Path $root 'tests\ide\IdeDriver.psm1') -Force
if (!$Exe) { $Exe = Join-Path $root 'third_party\out\IDE\devcpp.exe' }
$Exe = (Resolve-Path -LiteralPath $Exe).Path
$dir = Join-Path $root ('third_party\out\console test ' + [guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($dir)
$source = Join-Path $dir 'main.cpp'
$mode = Join-Path $dir 'mode.txt'
$ini = Join-Path $dir 'devcpp.ini'
[IO.File]::WriteAllText($source, @"
#include <windows.h>
#include <fstream>
#include <string>

bool key(HANDLE h, wchar_t ch) {
    INPUT_RECORD input[2]{};
    input[0].EventType = KEY_EVENT;
    auto& k = input[0].Event.KeyEvent;
    k.bKeyDown = TRUE;
    k.wRepeatCount = 1;
    k.wVirtualKeyCode = ch == L'\r' ? VK_RETURN : ch;
    k.uChar.UnicodeChar = ch;
    input[1] = input[0];
    input[1].Event.KeyEvent.bKeyDown = FALSE;
    DWORD sent{};
    return WriteConsoleInputW(h, input, 2, &sent) && sent == 2;
}

int main() {
    auto h = GetStdHandle(STD_INPUT_HANDLE);
    DWORD flags{}, n{};
    if (!GetConsoleMode(h, &flags) || !GetConsoleMode(GetStdHandle(STD_OUTPUT_HANDLE), &flags)) return 1;
    if (!key(h, L'4') || !key(h, L'2') || !key(h, L'\r')) return 2;
    wchar_t data[16]{};
    if (!ReadConsoleW(h, data, 15, &n, nullptr) || std::wstring(data, n) != L"42\r\n") return 3;
    std::string mode;
    std::ifstream("mode.txt") >> mode;
    std::ofstream(mode + ".ok") << "42";
    if (mode == "accept" && !key(h, L'A')) return 4;
    return 23;
}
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
    [IO.File]::WriteAllText($mode,$scenario)
    Invoke-IdeMenu $main $action
    $result = Join-Path $dir "$scenario.ok"
    $until = (Get-Date).AddSeconds(60)
    do {
        Start-Sleep -Milliseconds 200
        if ((Test-Path $result) -and ([IO.File]::ReadAllText($result) -eq '42')) { return }
    } until ($p.HasExited -or (Get-Date) -gt $until)
    throw "Missing console result for $scenario. $(Get-IdeControlTexts $main 'Edit')"
}
foreach ($pause in 1,0) {
    if (!$pause) { [IO.File]::WriteAllLines($ini,@('[Options]', 'ConsolePause=0')) }
    $p = Start-Process $Exe -ArgumentList ('-c "' + $dir + '" "' + $source + '"') -WindowStyle Hidden -WorkingDirectory $dir -PassThru
    try {
        $until = (Get-Date).AddSeconds(25)
        do {
            Start-Sleep -Milliseconds 200
            $win = [LapisIde]::TopWindows($p.Id) | Where-Object { $_ -match '\|Window\|.*main.cpp - Lapis' } | Select-Object -First 1
        } until ($win -or $p.HasExited -or (Get-Date) -gt $until)
        if (!$win) { throw 'Missing console fixture editor' }
        $main = [IntPtr][long]($win -split '\|')[0]
        if ($pause) {
            Start-Run 'pause' '^Execute > Compile +Run$'
            Start-Sleep -Milliseconds 450
            $child = @(Get-CimInstance Win32_Process -Filter "Name='ConsolePauser.exe'" | Where-Object { $_.ParentProcessId -eq $p.Id })
            if ($child.Count -ne 1) { throw 'The console did not pause' }
            Invoke-IdeMenu $main '^Execute > Abort Compilation'
            Wait-Log 'Stopped'
            if (Get-Process -Id $child[0].ProcessId -ErrorAction SilentlyContinue) { throw 'Pauser survived cancellation' }
            Write-Host '[PASS] console input, pause and cancellation'
            Start-Run 'accept' '^Execute > Run$'
            Wait-Log 'Exit code 23'
            Write-Host '[PASS] console pause preserves target exit code'
        } else {
            Start-Run 'direct' '^Execute > Run$'
            Wait-Log 'Exit code 23'
            if ((Get-IdeControlTexts $main 'Edit') -match 'ConsolePauser\.exe') { throw 'Disabled pauser launched' }
            Write-Host '[PASS] direct console input and return code'
        }
        Invoke-IdeMenu $main '^File > Exit$'
        if (!$p.WaitForExit(5000) -or $p.ExitCode) { throw 'Unclean IDE exit' }
    } finally {
        if (!$p.HasExited) { $p.Kill() }
    }
}
