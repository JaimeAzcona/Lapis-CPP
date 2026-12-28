# Windows PowerShell 5.1. Editor typing with the Spiderweb tab open against a
# no-tab control, on the SPIDER_MEMORY_AUDIT build so its trace synchronizes
# each step. Showing Source hides the graph and suspends its worker, so an
# editor keystroke can never overlap graph work in M8.2. The conditions are
# therefore: Source shown while the settled build is in flight (the trace must
# show the build started and not finished before the switch), Source shown
# after the settled scene was painted, and no Spiderweb tab. Each condition is
# a fresh IDE on the same generated project and rounds rotate the order.
# Windows' text service sometimes asks SynEdit for the caret position after each
# key, and SynEdit then drops and retakes the focus. Whether it asks depends on
# the focus history, not on graph work, and it more than doubles a keystroke.
# -Ime off removes it from every condition; the run reports the counts.
param(
    [Parameter(Mandatory)][string]$OutputDir,
    [string]$Exe,
    [ValidateRange(50,20000)][int]$Units = 10000,
    [ValidateRange(1,10)][int]$Rounds = 3,
    [ValidateRange(100,1000)][int]$Keys = 120,
    [ValidateRange(5000,60000)][int]$WaitMs = 20000,
    # Comma-separated when run with -File: no-tab, mid-build, settled, closed.
    [string]$Modes = 'no-tab,mid-build,settled',
    [ValidateSet('count','off')][string]$Ime = 'count',
    # UI-thread profile after the switch to Source, before saving and typing.
    [ValidateRange(300,10000)][int]$ProfileMs = 300,
    # Diagnostic: sample the IDE UI thread for this long after the switch.
    [ValidateRange(0,5000)][int]$StackMs = 0,
    # Extra wait between the settled paint and the switch to Source.
    [ValidateRange(0,10000)][int]$SettledDelayMs = 0
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
if (!$Exe) { $Exe = Join-Path $root 'third_party\out\IDE-spider-audit\devcpp.exe' }
$Exe = (Resolve-Path -LiteralPath $Exe).Path
Import-Module (Join-Path $root 'tests\ide\IdeDriver.psm1') -Force
$output = [IO.Path]::GetFullPath($OutputDir)
if (Test-Path -LiteralPath $output) { throw "Use a fresh output directory: $output" }
[void][IO.Directory]::CreateDirectory($output)

Add-Type -TypeDefinition @"
using System;
using System.Diagnostics;
using System.Runtime.InteropServices;
public static class SpiderTyping {
    [StructLayout(LayoutKind.Sequential)]
    struct Gui {
        public int Size, Flags;
        public IntPtr Active, Focus, Capture, Menu, Move, Caret;
        public int Left, Top, Right, Bottom;
    }
    [DllImport("user32.dll")] static extern bool GetGUIThreadInfo(uint thread, ref Gui info);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr window, IntPtr pid);
    [DllImport("user32.dll")] static extern bool IsChild(IntPtr parent, IntPtr child);
    [DllImport("user32.dll")] static extern IntPtr SendMessageTimeoutW(IntPtr window, uint msg,
        IntPtr w, IntPtr l, uint flags, uint timeout, out IntPtr result);
    // QPC at the start of each keystroke, to align stalls with the IDE trace.
    public static long[] Starts, Ends;
    // A WM_NULL round trip just before the first key: a slow probe means the UI
    // thread was already busy, a fast probe and slow key mean the edit was slow.
    public static double Probe;
    // Same keystroke as measure-performance.ps1: KEYDOWN, CHAR and KEYUP for 'x'.
    // Round trip of WM_NULL to the main window: how long the UI thread stays busy.
    public static double Busy(IntPtr main) {
        IntPtr ignored;
        long start = Stopwatch.GetTimestamp();
        if (SendMessageTimeoutW(main, 0, IntPtr.Zero, IntPtr.Zero, 2, 10000, out ignored) == IntPtr.Zero)
            throw new TimeoutException("Main window did not answer WM_NULL");
        return (Stopwatch.GetTimestamp() - start) * 1000.0 / Stopwatch.Frequency;
    }
    // WM_NULL every 2 ms for the given time; return "qpc:ms" for round trips over 5 ms.
    public static string Profile(IntPtr main, int milliseconds) {
        var slow = new System.Collections.Generic.List<string>();
        var clock = Stopwatch.StartNew();
        while (clock.ElapsedMilliseconds < milliseconds) {
            long start = Stopwatch.GetTimestamp();
            double took = Busy(main);
            if (took > 5) slow.Add(start + ":" + took.ToString("0.###"));
            System.Threading.Thread.Sleep(2);
        }
        return string.Join(" ", slow);
    }
    [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr window, out Area area);
    [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
    [StructLayout(LayoutKind.Sequential)] public struct Area { public int Left, Top, Right, Bottom; }
    // What a keystroke meets: the focused window, its size and the foreground.
    public static string State(IntPtr main) {
        Gui info = new Gui(); info.Size = Marshal.SizeOf(info); Area a;
        GetGUIThreadInfo(GetWindowThreadProcessId(main, IntPtr.Zero), ref info);
        GetWindowRect(info.Focus, out a);
        return string.Format("focus={0} caret={1} size={2}x{3} active={4} foreground={5}", info.Focus != IntPtr.Zero,
            info.Focus == info.Caret, a.Right - a.Left, a.Bottom - a.Top, info.Active == main, GetForegroundWindow() == main);
    }
    public static double[] Sample(IntPtr main, int count) {
        Gui info = new Gui();
        info.Size = Marshal.SizeOf(info);
        uint thread = GetWindowThreadProcessId(main, IntPtr.Zero);
        if (thread == 0 || !GetGUIThreadInfo(thread, ref info) || !IsChild(main, info.Focus) || info.Focus != info.Caret)
            throw new InvalidOperationException("No focused editor");
        double[] times = new double[count];
        Starts = new long[count];
        Ends = new long[count];
        IntPtr ignored;
        long probe = Stopwatch.GetTimestamp();
        if (SendMessageTimeoutW(info.Focus, 0, IntPtr.Zero, IntPtr.Zero, 2, 3000, out ignored) == IntPtr.Zero)
            throw new TimeoutException("Editor did not answer WM_NULL");
        Probe = (Stopwatch.GetTimestamp() - probe) * 1000.0 / Stopwatch.Frequency;
        for (int i = 0; i < count; ++i) {
            IntPtr result;
            long start = Stopwatch.GetTimestamp();
            Starts[i] = start;
            if (SendMessageTimeoutW(info.Focus, 0x100, (IntPtr)88, (IntPtr)0x2d0001, 2, 3000, out result) == IntPtr.Zero ||
                SendMessageTimeoutW(info.Focus, 0x102, (IntPtr)120, (IntPtr)0x2d0001, 2, 3000, out result) == IntPtr.Zero ||
                SendMessageTimeoutW(info.Focus, 0x101, (IntPtr)88, (IntPtr)0xc02d0001L, 2, 3000, out result) == IntPtr.Zero)
                throw new TimeoutException("Editor did not accept a keystroke");
            Ends[i] = Stopwatch.GetTimestamp();
            times[i] = (Ends[i] - start) * 1000.0 / Stopwatch.Frequency;
        }
        return times;
    }
}
"@
. "$PSScriptRoot/spider-stack.ps1"

$fixture = Join-Path $output 'fixture'
[void][IO.Directory]::CreateDirectory($fixture)
$writer = [IO.StreamWriter]::new((Join-Path $fixture 'Typing.dev'))
try {
    $writer.WriteLine("[Project]`r`nName=Spider typing`r`nUnitCount=$Units`r`nType=1")
    for ($i = 1; $i -le $Units; $i++) {
        $entry = if ($i -eq 1) { 'main.cpp' } else { 'modules\g{0:000}\src\member{1:00000}.cpp' -f ($i % 100), $i }
        $member = Join-Path $fixture $entry
        [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($member))
        $content = if ($i -eq 1) { 'int main() { return 0; }' } else { "int member$i;" }
        [IO.File]::WriteAllText($member, $content)
        $writer.WriteLine("`r`n[Unit$i]`r`nFileName=$entry`r`nCompile=1`r`nLink=1`r`nFolder=Group$($i % 10)")
    }
} finally { $writer.Dispose() }
Write-Host "IDE SHA256 $((Get-FileHash -LiteralPath $Exe).Hash)"
Write-Host "Fixture $Units units in $fixture"

function Click-Label([IntPtr]$Owner, [string]$Label) {
    $row = [LapisIde]::Children($Owner) | Where-Object {
        $parts = $_ -split '\|', 3
        $parts[2] -ceq $Label -and [LapisIde]::IsWindowVisible([IntPtr][long]$parts[0])
    } | Select-Object -First 1
    if (!$row) { throw "Control not found: $Label" }
    [void][LapisIde]::SendMessage([IntPtr][long]($row -split '\|')[0], 0xF5, [IntPtr]::Zero, [IntPtr]::Zero)
}

function Read-Trace([string]$Dir) {
    if (!(Test-Path -LiteralPath "$Dir\trace.csv")) { return @() }
    @(Get-Content -LiteralPath "$Dir\trace.csv" | ConvertFrom-Csv -Header qpc,event,a,b,c,d)
}

# Poll the trace until a row satisfies the filter; return that row.
function Wait-Trace([string]$Dir, [scriptblock]$Match, [string]$What, $Process) {
    $clock = [Diagnostics.Stopwatch]::StartNew()
    do {
        $row = Read-Trace $Dir | Where-Object $Match | Select-Object -First 1
        if ($row) { return $row }
        if ($Process.HasExited) { throw "IDE exited waiting for $What" }
        Start-Sleep -Milliseconds 2
    } while ($clock.ElapsedMilliseconds -lt $WaitMs)
    throw "Timed out waiting for $What in $Dir"
}

function Measure-Condition([int]$Round, [string]$Mode) {
    $dir = Join-Path $output ('{0}-{1}' -f $Round, $Mode)
    [void][IO.Directory]::CreateDirectory("$dir\profile")
    [IO.File]::WriteAllLines("$dir\profile\devcpp.ini", @(
        '[Options]', 'UseClangd=0', 'UseCMake=0', '[Python]', 'UsePyright=0'))
    # A distinct project and source per launch keep each layout file fresh and
    # let the saved bytes prove every keystroke reached the editor.
    $project = Join-Path $fixture ('{0}-{1}.dev' -f $Round, $Mode)
    $source = Join-Path $fixture 'main.cpp'
    Copy-Item -LiteralPath (Join-Path $fixture 'Typing.dev') -Destination $project
    [IO.File]::WriteAllText($source, 'int main() { return 0; }')
    $arguments = '-c "' + $dir + '\profile" "' + $project + '"'
    $oldTrace = $env:LAPIS_SPIDER_MEMORY_TRACE
    $oldMessages = $env:LAPIS_SPIDER_MESSAGE_TRACE
    try {
        $env:LAPIS_SPIDER_MEMORY_TRACE = "$dir\trace.csv"
        $env:LAPIS_SPIDER_MESSAGE_TRACE = if ($StackMs) { '1' } else { '' }
        $env:LAPIS_SPIDER_IME = $Ime
        $p = Start-Process -FilePath $Exe -ArgumentList $arguments -WorkingDirectory $fixture -PassThru
    } finally {
        $env:LAPIS_SPIDER_MEMORY_TRACE = $oldTrace
        $env:LAPIS_SPIDER_MESSAGE_TRACE = $oldMessages
        $env:LAPIS_SPIDER_IME = ''
    }
    $run = [ordered]@{ Round = $Round; Mode = $Mode; SwitchBusyMs = ''; Slow = ''; SaveBusyMs = ''; SaveQpc = ''; SlowAfterSave = ''; Before = ''; State = ''; CpuMs = ''; ProbeMs = ''; Epoch = ''; BuildQpc = ''; SwitchStartQpc = ''; SwitchQpc = ''; StoresQpc = ''; PaintQpc = '' }
    try {
        $ready = Wait-Trace $dir { $_.event -eq 'form_ready' } 'form_ready' $p
        $main = [IntPtr][long]$ready.a
        # The project opens main.cpp; wait for its editor before measuring.
        $clock = [Diagnostics.Stopwatch]::StartNew()
        while ([LapisIde]::Title($main) -notmatch 'main\.cpp') {
            if ($p.HasExited -or $clock.ElapsedMilliseconds -gt $WaitMs) { throw "No main.cpp editor for $Mode" }
            Start-Sleep -Milliseconds 20
        }
        Start-Sleep -Milliseconds 1500
        $tab = $Mode -ne 'no-tab'
        if ($tab) {
            Invoke-IdeMenu $main '^View > Spiderweb$' | Out-Null
            $build = Wait-Trace $dir { $_.event -eq 'build' -and $_.b -eq '0' } 'the settled build' $p
            $run.Epoch = $build.a
            $run.BuildQpc = $build.qpc
            if ($Mode -in 'settled', 'closed') {
                $paint = Wait-Trace $dir { $_.event -eq 'settled_paint' -and $_.a -eq $build.a } 'the settled paint' $p
                $run.PaintQpc = $paint.qpc
                if ($SettledDelayMs) { Start-Sleep -Milliseconds $SettledDelayMs }
            }
            if ($StackMs) {
                $module = $p.MainModule
                "$([UiThreadSampler]::UiThread($main))" | Set-Content -LiteralPath "$dir\uithread.txt"
                [UiThreadSampler]::Start($main, $p.Id, $module.BaseAddress.ToInt64(),
                    $module.BaseAddress.ToInt64() + $module.ModuleMemorySize, $StackMs)
                "$($module.BaseAddress.ToInt64().ToString('X'))" | Set-Content -LiteralPath "$dir\base.txt"
                $p.Refresh()
                $p.Modules | ForEach-Object { '{0:X} {1:X} {2}' -f $_.BaseAddress.ToInt64(), $_.ModuleMemorySize, $_.FileName } |
                    Set-Content -LiteralPath "$dir\modules.txt"
            }
            $run.SwitchStartQpc = [Diagnostics.Stopwatch]::GetTimestamp()
            Click-Label $main '&Source'
            if ($Mode -eq 'closed') { Click-Label $main 'Close Spiderweb' }
            $run.SwitchQpc = [Diagnostics.Stopwatch]::GetTimestamp()
            $run.SwitchBusyMs = [SpiderTyping]::Busy($main)
            $run.Slow = [SpiderTyping]::Profile($main, $ProfileMs)
            if ($StackMs) { [UiThreadSampler]::Finish("$dir\stacks.txt") }
        } else {
            # The same wait as after a switch to Source.
            $run.SwitchBusyMs = [SpiderTyping]::Busy($main)
            $run.Slow = [SpiderTyping]::Profile($main, $ProfileMs)
        }
        $run.Before = [SpiderTyping]::State($main)
        # Saving focuses the active editor, as in measure-performance.ps1.
        $run.SaveQpc = [Diagnostics.Stopwatch]::GetTimestamp()
        Invoke-IdeMenu $main '^File > Save$' | Out-Null
        $run.SaveBusyMs = [SpiderTyping]::Busy($main)
        $run.SlowAfterSave = [SpiderTyping]::Profile($main, 400)
        $run.State = [SpiderTyping]::State($main)
        $p.Refresh(); $cpu = $p.TotalProcessorTime
        $times = [SpiderTyping]::Sample($main, $Keys)
        $p.Refresh(); $run.CpuMs = ($p.TotalProcessorTime - $cpu).TotalMilliseconds
        $run.ProbeMs = [SpiderTyping]::Probe
        Invoke-IdeMenu $main '^File > Save$' | Out-Null
        $clock = [Diagnostics.Stopwatch]::StartNew()
        $saved = ''
        while (!$saved.StartsWith(('x' * $Keys) + 'int main')) {
            # The save may still hold the file; retry the read.
            try { $saved = [IO.File]::ReadAllText($source) } catch [IO.IOException] { $saved = '' }
            if ($saved.StartsWith(('x' * $Keys) + 'int main')) { break }
            if ($clock.ElapsedMilliseconds -gt 5000) { throw "Could not verify all $Keys edits for $Mode" }
            Start-Sleep -Milliseconds 100
        }
        if ($tab) {
            $stores = Read-Trace $dir | Where-Object { $_.event -eq 'stores' -and $_.a -eq $run.Epoch -and $_.b -eq '0' } | Select-Object -First 1
            if ($stores) { $run.StoresQpc = $stores.qpc }
            if ($Mode -eq 'mid-build' -and $stores -and [long]$stores.qpc -lt [long]$run.SwitchQpc) {
                throw "The settled build finished before Source was shown in $dir"
            }
        }
        [pscustomobject]$run | Export-Csv -LiteralPath "$dir\run.csv" -NoTypeInformation
        $starts = [SpiderTyping]::Starts
        $ends = [SpiderTyping]::Ends
        0..($times.Count - 1) | ForEach-Object { [pscustomobject]@{ Round = $Round; Mode = $Mode; Ms = $times[$_]; Qpc = $starts[$_]; EndQpc = $ends[$_] } } |
            Export-Csv -LiteralPath "$dir\keys.csv" -NoTypeInformation
        [void][LapisIde]::PostMessage($main, 0x0010, [IntPtr]::Zero, [IntPtr]::Zero)
        if (!$p.WaitForExit(15000)) { throw "IDE did not exit for $Mode" }
        if ($p.ExitCode -ne 0) { throw "IDE exited with $($p.ExitCode) for $Mode" }
        $counts = Read-Trace $dir | Where-Object { $_.event -eq 'input_method' } | Select-Object -First 1
        Write-Host "  caret queries $($counts.a), focus losses $($counts.b), CPU $($run.CpuMs) ms, $($run.State)"
        $times
    } finally {
        if (!$p.HasExited) { $p.Kill() }
        $p.Dispose()
    }
}

$conditions = @($Modes -split '[,\s]+' | Where-Object { $_ })
foreach ($mode in $conditions) { if ($mode -notin 'no-tab', 'mid-build', 'settled', 'closed') { throw "Unknown mode: $mode" } }
$all = @{}
foreach ($mode in $conditions) { $all[$mode] = New-Object System.Collections.Generic.List[double] }
# One uncounted launch first: the cold launch stalled the first key 490 ms.
[void](Measure-Condition 0 'no-tab')
Write-Host 'Warm-up done'
for ($round = 1; $round -le $Rounds; $round++) {
    $shift = ($round - 1) % $conditions.Count
    $order = $conditions[$shift..($conditions.Count-1)] + $(if ($shift) { $conditions[0..($shift-1)] } else { @() })
    foreach ($mode in $order) {
        foreach ($t in (Measure-Condition $round $mode)) { $all[$mode].Add($t) }
        Write-Host "Round $round $mode done"
    }
}
function Get-Rank([double[]]$Values, [double]$Rank) {
    $sorted = @($Values | Sort-Object)
    $sorted[[math]::Max(0, [math]::Ceiling($Rank * $sorted.Count) - 1)]
}
$failed = 0
$control = $null
if ($all.ContainsKey('no-tab')) { $control = Get-Rank $all['no-tab'].ToArray() 0.95 }
foreach ($mode in $conditions) {
    $values = $all[$mode].ToArray()
    $p95 = Get-Rank $values 0.95
    $stalls = @($values | Where-Object { $_ -gt 50 }).Count
    $line = '{0}: p50 {1:0.####} ms p95 {2:0.####} ms max {3:0.####} ms, keys over 50 ms {4} (n={5})' -f
        $mode, (Get-Rank $values 0.5), $p95, ($values | Measure-Object -Maximum).Maximum, $stalls, $values.Count
    if ($mode -eq 'no-tab') { Write-Host "CONTROL $line"; continue }
    $pass = $stalls -eq 0
    if ($null -ne $control) {
        $pass = $pass -and ($p95 - $control) -le 2
        $line += (', p95 increase {0:0.####} ms, limit 2 ms' -f ($p95 - $control))
    }
    if (!$pass) { $failed++ }
    Write-Host "$(if ($pass) { 'PASS' } else { 'FAIL' }) typing $line"
}
exit [int]($failed -gt 0)
