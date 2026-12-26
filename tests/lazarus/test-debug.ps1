# Debug the same source and expressions as Test-Debug in tests/ide/test-ide.ps1.
param([string]$Exe, [switch]$CMake)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
Import-Module (Join-Path $root 'tests\ide\IdeDriver.psm1') -Force
if (!$Exe) { $Exe = Join-Path $root 'third_party\out\IDE\devcpp.exe' }
$Exe = (Resolve-Path -LiteralPath $Exe).Path
. (Join-Path $PSScriptRoot 'IdeDialogs.ps1')
$dir = Join-Path $root ('third_party\out\debug-' + [guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($dir)
$file = Join-Path $dir 'dbg.cpp'
[IO.File]::WriteAllLines($file, @('#include <cstdio>', 'struct P { int a; int b; };',
    'int twice(int v) { return v * 2; }', 'int main() {', '    P p = {1, 2};', '    int x = 20;',
    '    int y = twice(x) + p.b;', '    std::printf("%d\n", y);', '    return 0;', '}'))
if ($CMake) {
    [IO.File]::WriteAllLines((Join-Path $dir 'CMakeLists.txt'), @('cmake_minimum_required(VERSION 3.20)',
        'project(debug_fixture LANGUAGES CXX)', 'add_executable(dbg dbg.cpp)'))
}
function Wait-Debug([string]$pattern, [int]$seconds = 15) {
    $deadline = (Get-Date).AddSeconds($seconds)
    do {
        Start-Sleep -Milliseconds 140
        $text = (Get-IdeControlTexts $main 'Edit') -join [Environment]::NewLine
        if ($text -match $pattern) { return $text }
    } until ($p.HasExited -or (Get-Date) -gt $deadline)
    throw "Missing $pattern. $([LapisIde]::TopWindows($p.Id)) $text"
}
function Invoke-DebugInput([string]$item, [string]$title, [string]$value) {
    Invoke-IdeMenu $main $item
    $deadline = (Get-Date).AddSeconds(6)
    do {
        Start-Sleep -Milliseconds 100
        $win = [LapisIde]::TopWindows($p.Id) | Where-Object { $_ -match "\|$title$" } | Select-Object -First 1
    } until ($win -or (Get-Date) -gt $deadline)
    if (!$win) { throw "Did not open $title. $([LapisIde]::TopWindows($p.Id))" }
    $controls = [LapisIde]::Children([IntPtr][long]($win -split '\|')[0])
    $edit = $controls | Where-Object { $_ -match '\|Edit\|' } | Select-Object -First 1
    $ok = $controls | Where-Object { $_ -match '\|Button\|&?OK$' } | Select-Object -First 1
    if (!$ok) {
        $ok = $controls | Where-Object { $_ -match '\|Button\|$' } |
            Sort-Object { [LclLayout]::Left([IntPtr][long]($_ -split '\|')[0]) } | Select-Object -First 1
    }
    if (!$edit -or !$ok) { throw "Missing input controls. $controls" }
    [LapisIde]::SetText([IntPtr][long]($edit -split '\|')[0], $value)
    [void][LapisIde]::PostMessage([IntPtr][long]($ok -split '\|')[0], 0xf5, [IntPtr]::Zero, [IntPtr]::Zero)
    Start-Sleep -Milliseconds 250
}
Add-Type -Name FocusInfo -Namespace Lapis -MemberDefinition @"
    [System.Runtime.InteropServices.StructLayout(System.Runtime.InteropServices.LayoutKind.Sequential)]
    public struct GUITHREADINFO {
        public int cbSize; public int flags; public System.IntPtr hwndActive; public System.IntPtr hwndFocus;
        public System.IntPtr hwndCapture; public System.IntPtr hwndMenuOwner; public System.IntPtr hwndMoveSize;
        public System.IntPtr hwndCaret; public int left, top, right, bottom;
    }
    [System.Runtime.InteropServices.DllImport("user32.dll")]
    public static extern bool GetGUIThreadInfo(uint thread, ref GUITHREADINFO info);
    [System.Runtime.InteropServices.DllImport("user32.dll")]
    public static extern uint GetWindowThreadProcessId(System.IntPtr hwnd, System.IntPtr pid);
"@
Add-Type -Name DebugEdit -Namespace Lapis -MemberDefinition @"
    [System.Runtime.InteropServices.DllImport("user32.dll", EntryPoint="GetWindowLongW")]
    public static extern int GetStyle(IntPtr hwnd, int index);
"@
foreach ($index in 0,1) {
    $p = Start-Process $Exe -ArgumentList ('-c "' + $dir + '" "' + $file + '"') -WindowStyle Hidden -WorkingDirectory $dir -PassThru
    try {
        $deadline = (Get-Date).AddSeconds(20)
        do {
            Start-Sleep -Milliseconds 150
            $win = [LapisIde]::TopWindows($p.Id) | Where-Object { $_ -match 'dbg.cpp - Lapis\+\+' } | Select-Object -First 1
        } until ($win -or $p.HasExited -or (Get-Date) -gt $deadline)
        if (!$win) { throw "No editor. $([LapisIde]::TopWindows($p.Id))" }
        $main = [IntPtr][long]($win -split '\|')[0]
        $combo = [LapisIde]::Children($main) | Where-Object { $_ -match '\|LCLComboBox\|' } | Select-Object -First 1
        [void][LapisIde]::SendMessage([IntPtr][long]($combo -split '\|')[0], 0x14e, [IntPtr]$index, [IntPtr]::Zero)
        Invoke-DebugInput '^Search > Go to Line' 'Go to Line' '7'
        Invoke-IdeMenu $main '^Debug > Toggle Breakpoint'
        Invoke-IdeMenu $main '^Debug > Start Debugging'
        $output = Wait-Debug 'breakpoint-hit in main at .*dbg.cpp:5\b' 45
        if ($output -match 'Could not load the Python gdb module|Could not find platform independent libraries') {
            throw "GDB did not resolve its bundled runtime. $output"
        }
        if ($index -and $output -notmatch 'has no gdb\.exe; using .*winlibs-gcc.*gdb\.exe') { throw "Missing fallback. $output" }
        Invoke-IdeMenu $main '^Debug > Continue'
        [void](Wait-Debug 'breakpoint-hit in main at .*dbg.cpp:7\b')
        Write-Host '[PASS] main and user breakpoint at lines 5 and 7'
        Invoke-IdeMenu $main '^Debug > GDB Command'
        Start-Sleep -Milliseconds 200
        $inputBox = [LapisIde]::Children($main) | Where-Object { $_ -match '\|Edit\|' } |
            ForEach-Object { [IntPtr][long]($_ -split '\|')[0] } |
            Where-Object { !([Lapis.DebugEdit]::GetStyle($_,-16) -band 4) }
        if (@($inputBox).Count -ne 1) { throw "Ambiguous command boxes. $([LapisIde]::Children($main))" }
        if (!$inputBox) { throw 'No GDB command input' }
        [LapisIde]::SetText($inputBox, 'print x')
        [void][LapisIde]::SendMessage($inputBox, 0x100, [IntPtr]13, [IntPtr]1)
        [void][LapisIde]::SendMessage($inputBox, 0x102, [IntPtr]13, [IntPtr]1)
        [void][LapisIde]::SendMessage($inputBox, 0x101, [IntPtr]13, [IntPtr]1)
        [void](Wait-Debug '\$\d+ = 20' 6)
        [LapisIde]::SetText($inputBox, 'print x + 1')
        [void][LapisIde]::SendMessage($inputBox, 0x100, [IntPtr]13, [IntPtr]1)
        [void][LapisIde]::SendMessage($inputBox, 0x102, [IntPtr]13, [IntPtr]1)
        [void][LapisIde]::SendMessage($inputBox, 0x101, [IntPtr]13, [IntPtr]1)
        [void](Wait-Debug '\$\d+ = 21' 6)
        # Up and Down walk the command history (newest first); past the newest the field is empty.
        $recalled = foreach ($key in 0x26, 0x26, 0x26, 0x28, 0x28) {
            [void][LapisIde]::SendMessage($inputBox, 0x100, [IntPtr]$key, [IntPtr]1)
            [void][LapisIde]::SendMessage($inputBox, 0x101, [IntPtr]$key, [IntPtr]1)
            [LapisIde]::Text($inputBox)
        }
        if (($recalled -join '|') -ne 'print x + 1|print x|print x|print x + 1|') {
            throw "GDB history recall: $($recalled -join '|')"
        }
        Write-Host '[PASS] Up and Down recall GDB commands'
        Invoke-DebugInput '^Debug > Evaluate' 'Evaluate' 'x * 3'
        [void](Wait-Debug 'x \* 3 = 60')
        Invoke-DebugInput '^Debug > Add Watch' 'Add Watch' 'p'
        [void](Wait-Debug 'Watch p = \{a = 1, b = 2\}')
        Invoke-IdeMenu $main '^Debug > Next Line'
        [void](Wait-Debug 'end-stepping-range in main at .*dbg.cpp:8\b')
        Invoke-DebugInput '^Debug > Evaluate' 'Evaluate' 'y'
        [void](Wait-Debug 'y = 42')
        Write-Host '[PASS] command input, evaluation, structure watch and next line'
        Invoke-IdeMenu $main '^Debug > CPU Information'
        $trace = Wait-Debug '#0 .*main'
        if ($trace -notmatch 'rip\s+0x' -or $trace -notmatch '=>\s*0x') { throw "Missing registers or disassembly. $trace" }
        $win = [LapisIde]::TopWindows($p.Id) | Where-Object { $_ -match '\|CPU Window$' } | Select-Object -First 1
        if (!$win) { throw 'Missing CPU window' }
        $cpu = [IntPtr][long]($win -split '\|')[0]
        $controls = [LapisIde]::Children($cpu)
        $tables = @($controls | Where-Object { $_ -match '\|SysListView32\|' })
        $rows = @($tables | ForEach-Object { [LapisIde]::ListViewRows([IntPtr][long]($_ -split '\|')[0],3) })
        if ($tables.Count -ne 2 -or !($rows -match '^RIP \| 0x[0-9a-f]+ \| ') -or
            !($rows -match '^main \| .*dbg.cpp \| 8$')) { throw "Invalid CPU tables. $rows" }
        $assembly = (Get-IdeControlTexts $cpu 'Edit') -join [Environment]::NewLine
        if ($assembly -notmatch '=>\s*0x' -or $assembly -notmatch 'function main') { throw "Missing current instruction. $assembly" }
        if (!$index) {
            $intel = $controls | Where-Object { $_ -match '\|Button\|Intel$' } | Select-Object -First 1
            if (!$intel -or $assembly -notmatch '%r') { throw "Missing AT&T syntax or Intel switch. $assembly" }
            [void][LapisIde]::PostMessage([IntPtr][long]($intel -split '\|')[0], 0xf5, [IntPtr]::Zero, [IntPtr]::Zero)
            $deadline = (Get-Date).AddSeconds(6)
            do {
                Start-Sleep -Milliseconds 150
                $assembly = (Get-IdeControlTexts $cpu 'Edit') -join [Environment]::NewLine
            } until ($assembly -notmatch '%r' -or (Get-Date) -gt $deadline)
        }
        if ($assembly -match '%r' -or $assembly -notmatch '=>\s*0x' -or $assembly -notmatch '\brsp\b') {
            throw "Intel syntax did not take effect or persist. $assembly"
        }
        Write-Host '[PASS] CPU window, register and frame tables, syntax and current instruction'
        $pc = [regex]::Match($assembly, '=>\s*(0x[0-9a-f]+)').Groups[1].Value
        Invoke-IdeMenu $main '^Debug > Next Instruction'
        $deadline = (Get-Date).AddSeconds(12)
        do {
            Start-Sleep -Milliseconds 150
            $next = (Get-IdeControlTexts $cpu 'Edit') -join [Environment]::NewLine
            $address = [regex]::Match($next, '=>\s*(0x[0-9a-f]+)').Groups[1].Value
        } until (($address -and $address -ne $pc) -or (Get-Date) -gt $deadline)
        if (!$address -or $address -eq $pc) { throw "CPU window did not follow instruction pointer $pc" }
        Write-Host '[PASS] single instruction refreshes the CPU window'
        # Insert a line above main while stopped: a new breakpoint and the execution point
        # must use the edited line numbers in the editor and the built ones in GDB.
        # The focused control of the IDE's UI thread: the source editor after Go to Line.
        function Get-SourceEditor {
            $info = New-Object Lapis.FocusInfo+GUITHREADINFO
            $info.cbSize = [Runtime.InteropServices.Marshal]::SizeOf($info)
            $thread = [Lapis.FocusInfo]::GetWindowThreadProcessId($main, [IntPtr]::Zero)
            if (![Lapis.FocusInfo]::GetGUIThreadInfo($thread, [ref]$info) -or $info.hwndFocus -eq [IntPtr]::Zero) { throw 'No focused control' }
            if ([LapisIde]::Cls($info.hwndFocus) -ne 'Window') { throw "Focus is on $([LapisIde]::Cls($info.hwndFocus))" }
            $info.hwndFocus
        }
        function Get-GotoLine {
            Invoke-IdeMenu $main '^Search > Go to Line' | Out-Null
            $deadline = (Get-Date).AddSeconds(6)
            do {
                Start-Sleep -Milliseconds 100
                $win = [LapisIde]::TopWindows($p.Id) | Where-Object { $_ -match '\|Go to Line$' } | Select-Object -First 1
            } until ($win -or (Get-Date) -gt $deadline)
            $controls = [LapisIde]::Children([IntPtr][long]($win -split '\|')[0])
            $value = [LapisIde]::Text([IntPtr][long](($controls | Where-Object { $_ -match '\|Edit\|' } | Select-Object -First 1) -split '\|')[0])
            $cancel = $controls | Where-Object { $_ -match '\|Button\|&?Cancel$' } | Select-Object -First 1
            [void][LapisIde]::PostMessage([IntPtr][long]($cancel -split '\|')[0], 0xf5, [IntPtr]::Zero, [IntPtr]::Zero)
            Start-Sleep -Milliseconds 250
            $value
        }
        Invoke-DebugInput '^Search > Go to Line' 'Go to Line' '4'
        $editor = Get-SourceEditor
        [void][LapisIde]::PostMessage($editor, 0x100, [IntPtr]0x0D, [IntPtr]0x001C0001)
        [void][LapisIde]::PostMessage($editor, 0x101, [IntPtr]0x0D, [IntPtr]0xC01C0001)
        Start-Sleep -Milliseconds 400

        Invoke-DebugInput '^Search > Go to Line' 'Go to Line' '10'
        Invoke-IdeMenu $main '^Debug > Toggle Breakpoint'
        Invoke-IdeMenu $main '^Debug > Continue'
        [void](Wait-Debug 'breakpoint-hit in main at .*dbg.cpp:9\b')
        $at = Get-GotoLine
        if ($at -ne '10') { throw "Execution point shown at editor line $at instead of 10" }
        # Undo leaves the buffer unmodified, so the clean exit below also checks it.
        Invoke-IdeMenu $main '^Edit > Undo'
        Start-Sleep -Milliseconds 300
        Write-Host '[PASS] breakpoint added after an edit and the execution point follow the edited lines'
        $gdb = @(Get-CimInstance Win32_Process -Filter "Name='gdb.exe'" | Where-Object { $_.ParentProcessId -eq $p.Id })
        $target = @(Get-CimInstance Win32_Process -Filter "Name='dbg.exe'" | Where-Object { $_.ParentProcessId -eq $gdb[0].ProcessId })
        if ($gdb.Count -ne 1 -or $target.Count -ne 1) { throw 'Expected GDB and its child' }
        Invoke-IdeMenu $main '^Debug > Stop Debugging'
        [void](Wait-Debug 'Debugger stopped')
        foreach ($child in @($gdb[0],$target[0])) {
            if (Get-Process -Id $child.ProcessId -ErrorAction SilentlyContinue) { throw "$($child.Name) survived Stop" }
        }
        Write-Host "[PASS] registers, disassembly, backtrace and GDB tree shutdown for profile $index"
        Invoke-IdeMenu $main '^File > Exit$'
        if (!$p.WaitForExit(5000) -or $p.ExitCode) { throw 'IDE exit failed' }
        # Exit saves this file's breakpoints, watches and GDB history in the config folder.
        $state = @(Get-ChildItem (Join-Path $dir 'debug') -Filter *.ini -ErrorAction SilentlyContinue)
        if ($state.Count -ne 1) { throw "Expected one saved debugger state, found $($state.Count)" }
        # Only the [Debugger] section: the same file keeps the editor's caret and folds in [Editor].
        $saved = @(); $inside = $false
        foreach ($line in Get-Content $state[0].FullName) {
            if ($line -match '^\[') { $inside = $line -eq '[Debugger]' }
            if ($inside -and $line) { $saved += $line }
        }
        $expected = '[Debugger]', "Breakpoint0=7,$file", 'BreakpointLine0=int y = twice(x) + p.b;', "Breakpoint1=9,$file", 'BreakpointLine1=return 0;', 'Watch0=p', 'Command0=print x', 'Command1=print x + 1'
        if (($saved -join '|') -ne ($expected -join '|')) { throw "Saved debugger state: $($saved -join ' ; ')" }
        Write-Host "[PASS] breakpoints (as moved by the edit and undo), watch and GDB history saved for profile $index"
        # The next profile starts from a fresh session.
        Remove-Item (Join-Path $dir 'debug') -Recurse -Force
    } finally {
        if (!$p.HasExited) { $p.Kill() }
    }
}
