# Live GDB stops while Spiderweb is shown. Each stop reveals Source at the stop
# line: first in a closed header reached by Step Into, then back in the
# already-open source after Step Out.
param([string]$Exe)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
Import-Module (Join-Path $root 'tests\ide\IdeDriver.psm1') -Force
if (!$Exe) { $Exe = Join-Path $root 'third_party\out\IDE\devcpp.exe' }
$Exe = (Resolve-Path -LiteralPath $Exe).Path
. (Join-Path $PSScriptRoot 'IdeDialogs.ps1')
$dir = Join-Path $root ('third_party\out\spider-debug-' + [guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($dir)
Write-Host "Evidence in $dir"
$file = Join-Path $dir 'dbg.cpp'
[IO.File]::WriteAllLines($file, @('#include <cstdio>', '#include "helper.h"', 'int main() {', '    int x = 20;',
    '    int y = twice(x);', '    std::printf("%d\n", y);', '    return 0;', '}'))
[IO.File]::WriteAllLines((Join-Path $dir 'helper.h'), @('inline int twice(int v) {', '    int r = v * 2;',
    '    return r;', '}'))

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
    Invoke-IdeMenu $main $item | Out-Null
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
# The caret line of the active editor, read from the Go to Line prompt.
function Get-GotoLine {
    Invoke-IdeMenu $main '^Search > Go to Line' | Out-Null
    $deadline = (Get-Date).AddSeconds(6)
    do {
        Start-Sleep -Milliseconds 100
        $win = [LapisIde]::TopWindows($p.Id) | Where-Object { $_ -match '\|Go to Line$' } | Select-Object -First 1
    } until ($win -or (Get-Date) -gt $deadline)
    if (!$win) { throw 'No Go to Line prompt' }
    $controls = [LapisIde]::Children([IntPtr][long]($win -split '\|')[0])
    $value = [LapisIde]::Text([IntPtr][long](($controls | Where-Object { $_ -match '\|Edit\|' } | Select-Object -First 1) -split '\|')[0])
    $cancel = $controls | Where-Object { $_ -match '\|Button\|&?Cancel$' } | Select-Object -First 1
    if (!$cancel) {
        $cancel = $controls | Where-Object { $_ -match '\|Button\|$' } |
            Sort-Object { [LclLayout]::Left([IntPtr][long]($_ -split '\|')[0]) } | Select-Object -Last 1
    }
    [void][LapisIde]::PostMessage([IntPtr][long]($cancel -split '\|')[0], 0xf5, [IntPtr]::Zero, [IntPtr]::Zero)
    Start-Sleep -Milliseconds 250
    $value
}
function Get-Visible([string]$class) {
    @([LapisIde]::Children($main) | Where-Object { ($_ -split '\|')[1] -eq $class } |
        ForEach-Object { [IntPtr][long](($_ -split '\|')[0]) } | Where-Object { [LapisIde]::IsWindowVisible($_) })
}
function Get-Title {
    $w = [LapisIde]::TopWindows($p.Id) | Where-Object { [IntPtr][long](($_ -split '\|')[0]) -eq $main } | Select-Object -First 1
    ($w -split '\|', 3)[2]
}
# The graph is a sibling of the editor tab control, which it hides. The first
# switch identifies that control as the tab control that became hidden.
$script:sourceTabs = [IntPtr]::Zero
function Wait-Graph {
    $before = Get-Visible 'SysTabControl32'
    Invoke-IdeMenu $main '^View > Spiderweb$' | Out-Null
    $deadline = (Get-Date).AddSeconds(6)
    do {
        Start-Sleep -Milliseconds 100
        $graph = @(Get-Visible 'Window' | Where-Object { [LapisIde]::Title($_) -like 'Workspace structure*' })
        if ($script:sourceTabs -eq [IntPtr]::Zero) {
            $hidden = @($before | Where-Object { ![LapisIde]::IsWindowVisible($_) })
            if ($hidden.Count -eq 1) { $script:sourceTabs = $hidden[0] }
        }
        $shown = ($script:sourceTabs -ne [IntPtr]::Zero) -and ![LapisIde]::IsWindowVisible($script:sourceTabs)
    } until (($graph.Count -eq 1 -and $shown) -or (Get-Date) -gt $deadline)
    if ($graph.Count -ne 1 -or !$shown) { throw 'Spiderweb did not replace the source editor' }
}
# Source is revealed at File:Line: a visible editor, the window title and the caret.
function Assert-Stop([string]$name, [string]$line, [string]$what) {
    $deadline = (Get-Date).AddSeconds(6)
    do {
        Start-Sleep -Milliseconds 100
        $title = Get-Title
        $source = [LapisIde]::IsWindowVisible($script:sourceTabs)
    } until (($source -and $title -match ('\\' + [regex]::Escape($name) + ' - ')) -or (Get-Date) -gt $deadline)
    if (!$source) { throw "Source was not revealed for $what" }
    if ($title -notmatch ('\\' + [regex]::Escape($name) + ' - ')) { throw "Wrong active file for ${what}: $title" }
    $at = Get-GotoLine
    if ($at -ne $line) { throw "$what shown at line $at instead of $line" }
    Write-Host "[PASS] $what reveals Source at $name line $line"
}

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
    [void][LapisIde]::SendMessage([IntPtr][long]($combo -split '\|')[0], 0x14e, [IntPtr]0, [IntPtr]::Zero)
    Invoke-DebugInput '^Search > Go to Line' 'Go to Line' '5'
    Invoke-IdeMenu $main '^Debug > Toggle Breakpoint' | Out-Null
    Invoke-IdeMenu $main '^Debug > Start Debugging' | Out-Null
    [void](Wait-Debug 'in main at .*dbg.cpp:4\b' 45)
    Invoke-IdeMenu $main '^Debug > Continue' | Out-Null
    [void](Wait-Debug 'breakpoint-hit in main at .*dbg.cpp:5\b')
    if ((Get-Title) -notmatch '\\dbg\.cpp - ') { throw "Expected dbg.cpp active: $(Get-Title)" }

    Wait-Graph
    Invoke-IdeMenu $main '^Debug > Step Into$' | Out-Null
    [void](Wait-Debug 'in twice .*helper.h:2\b')
    Assert-Stop 'helper.h' '2' 'a GDB stop in a closed file with Spiderweb shown'

    Wait-Graph
    Invoke-IdeMenu $main '^Debug > Step Out$' | Out-Null
    [void](Wait-Debug 'in main at .*dbg.cpp:5\b')
    Assert-Stop 'dbg.cpp' '5' 'a GDB stop in an already-open file with Spiderweb shown'

    Invoke-IdeMenu $main '^Debug > Stop Debugging' | Out-Null
    [void](Wait-Debug 'Debugger stopped')
    Invoke-IdeMenu $main '^File > Exit$' | Out-Null
    if (!$p.WaitForExit(8000) -or $p.ExitCode) { throw 'IDE exit failed' }
    Write-Host '[PASS] the IDE exits cleanly after debugging with Spiderweb'
} finally {
    if (!$p.HasExited) { $p.Kill() }
}
