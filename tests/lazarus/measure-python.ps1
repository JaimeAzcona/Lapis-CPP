# Windows PowerShell 5.1. Python and mixed startup, memory, first diagnostics and typing,
# with the same warm-up-then-N method as measure-performance.ps1. Run on an idle desktop
# after the suite. Needs an installed Python 3 and the optional kit (-Tools).
param([ValidateRange(1,31)][int]$Runs = 5, [ValidateRange(1,31)][int]$LargeRuns = 3, [string]$Exe, [string]$Tools)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
if (!$Exe) { $Exe = Join-Path $root 'third_party\out\IDE\devcpp.exe' }
$Exe = (Resolve-Path -LiteralPath $Exe).Path
if (!$Tools) {
    $Tools = (Get-ChildItem (Join-Path $root 'third_party\out\python-tools-1.1.414-24.24.0\stage-*\Tools\Python') -Directory |
        Sort-Object LastWriteTime -Descending | Select-Object -First 1).FullName
}
if (!$Tools -or !(Test-Path "$Tools\node.exe")) { throw 'Pass -Tools with the staged Tools\Python folder' }
$Python = (& py -3 -c "import sys; print(sys.executable)").Trim()
if (!(Test-Path -LiteralPath $Python)) { throw 'An installed Python 3 is needed' }
Import-Module (Join-Path $root 'tests\ide\IdeDriver.psm1') -Force
$out = Join-Path $root ('third_party\out\perf-python-' + [guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($out)

Add-Type -TypeDefinition @"
using System;
using System.Diagnostics;
using System.Runtime.InteropServices;
public static class LapisPyTyping {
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
    public static double[] Sample(IntPtr main) {
        Gui info = new Gui();
        info.Size = Marshal.SizeOf(info);
        uint thread = GetWindowThreadProcessId(main, IntPtr.Zero);
        if (thread == 0 || !GetGUIThreadInfo(thread, ref info) || !IsChild(main, info.Focus) || info.Focus != info.Caret)
            throw new InvalidOperationException("No focused editor");
        double[] times = new double[100];
        for (int i = 0; i < times.Length; ++i) {
            IntPtr result;
            long start = Stopwatch.GetTimestamp();
            if (SendMessageTimeoutW(info.Focus, 0x100, (IntPtr)88, (IntPtr)0x2d0001, 2, 3000, out result) == IntPtr.Zero ||
                SendMessageTimeoutW(info.Focus, 0x102, (IntPtr)120, (IntPtr)0x2d0001, 2, 3000, out result) == IntPtr.Zero ||
                SendMessageTimeoutW(info.Focus, 0x101, (IntPtr)88, (IntPtr)0xc02d0001L, 2, 3000, out result) == IntPtr.Zero)
                throw new TimeoutException("Editor did not accept a keystroke");
            times[i] = (Stopwatch.GetTimestamp() - start) * 1000.0 / Stopwatch.Frequency;
        }
        Array.Sort(times);
        return times;
    }
}
"@

$fixture = Join-Path $out 'fixtures'
function New-Fixture([string]$kind) {
    $d = Join-Path $fixture $kind
    [void][IO.Directory]::CreateDirectory($d)
    [IO.File]::WriteAllText("$d\lapis-project.json", '{ "format": 1, "python": { "entry": "main.py" } }')
    [IO.File]::WriteAllText("$d\helper.py", "def scale(value: int) -> int:`n    return value * 2`n")
    $main = "import helper`n`n`ndef run() -> int:`n    return helper.scale(21)`n`n`nprint(run())`n"
    if ($kind -eq 'Large') {
        # The M1 2 MiB comment case, as Python comments.
        $main += (('# ' + ('a' * 60) + "`n") * 32768)
    }
    if ($kind -eq 'Package') {
        # 40 typed modules with classes, dataclasses and cross-module calls, all imported by main.
        [void][IO.Directory]::CreateDirectory("$d\app")
        [IO.File]::WriteAllText("$d\app\__init__.py", '')
        $imports = ''
        for ($m = 0; $m -lt 40; $m++) {
            $prev = if ($m) { "from app.mod$($m-1) import Item$($m-1)`n" } else { '' }
            $body = "from __future__ import annotations`nfrom dataclasses import dataclass, field`nfrom typing import Iterable`n$prev`n"
            for ($c = 0; $c -lt 6; $c++) {
                $body += "@dataclass`nclass Item${m}${c}:`n    name: str`n    weight: float = 0.0`n    tags: list[str] = field(default_factory=list)`n`n"
                $body += "    def score(self, factor: float) -> float:`n        total = self.weight * factor`n        for tag in self.tags:`n            total += len(tag)`n        return total`n`n"
                $body += "def build${c}(names: Iterable[str]) -> list[Item${m}${c}]:`n    return [Item${m}${c}(n, float(i)) for i, n in enumerate(names)]`n`n"
            }
            $body += "class Item$m(Item$($m)0):`n    pass`n"
            [IO.File]::WriteAllText("$d\app\mod$m.py", $body)
            $imports += "from app import mod$m`n"
        }
        $main = $imports + "`n`ndef run() -> int:`n    return len(mod39.build0(['a', 'b']))`n`n`nprint(run())`n"
    }
    [IO.File]::WriteAllText("$d\main.py", $main)
    if ($kind -eq 'Mixed') { Copy-Item (Join-Path $root 'tests\toolchain\devproject\main.cpp') "$d\native.cpp" }
    $d
}
$sources = @{}
foreach ($k in 'Python','Mixed','Large','Package') { $sources[$k] = New-Fixture $k }

function Get-ElapsedMs([string]$from, [string]$to) {
    if (!$from -or !$to) { throw 'Missing LSP timestamp' }
    $delta = [TimeSpan]::Parse($to.Substring(0,12)) - [TimeSpan]::Parse($from.Substring(0,12))
    if ($delta.Ticks -lt 0) { $delta = $delta.Add([TimeSpan]::FromDays(1)) }
    $delta.TotalMilliseconds
}
function Get-Children($p, [string]$name) {
    @(Get-CimInstance Win32_Process -Filter "ParentProcessId=$($p.Id) AND Name='$name'")
}

function Measure-Python([int]$index, [string]$kind, $row) {
    $dir = Join-Path $out "$index-$kind"
    Copy-Item -LiteralPath $sources[$kind] -Destination $dir -Recurse
    [void][IO.Directory]::CreateDirectory("$dir\config")
    # Explicit tool paths in Editor Options > Python, as a user of the separate kit would set.
    [IO.File]::WriteAllLines("$dir\config\devcpp.ini", @('[Python]', "NodePath=$Tools\node.exe",
        "PyrightPath=$Tools\package\langserver.index.js"))
    # The interpreter the user would have chosen in Tools > Python Interpreter, stored per root.
    $md5 = [Security.Cryptography.MD5]::Create()
    $hash = -join ($md5.ComputeHash([Text.Encoding]::UTF8.GetBytes($dir.ToLowerInvariant())) | ForEach-Object { $_.ToString('x2') })
    [void][IO.Directory]::CreateDirectory("$dir\config\python")
    [IO.File]::WriteAllLines("$dir\config\python\$hash.ini", @('[Python]', "Folder=$dir", "Interpreter=$Python"))
    $arguments = '-c "' + $dir + '\config" "' + $dir + '\lapis-project.json"'
    if ($kind -eq 'Mixed') { $arguments += ' "' + $dir + '\native.cpp"' }
    $log = Join-Path $dir 'lsp.log'
    $oldLog = $env:LAPIS_LSP_LOG
    try {
        $env:LAPIS_LSP_LOG = $log
        $clock = [Diagnostics.Stopwatch]::StartNew()
        $p = Start-Process -FilePath $Exe -ArgumentList $arguments -WorkingDirectory $dir -WindowStyle Hidden -PassThru
    } finally { $env:LAPIS_LSP_LOG = $oldLog }
    try {
        if (!$p.WaitForInputIdle(30000)) { throw 'Startup timed out' }
        $title = if ($kind -eq 'Mixed') { 'native\.cpp' } else { 'main\.py' }
        $main = [IntPtr]::Zero
        do {
            foreach ($win in [LapisIde]::TopWindows($p.Id)) {
                if ($win -match '\|Window\|.*Lapis\+\+' -and $win -match $title) { $main = [IntPtr][long]($win -split '\|')[0]; break }
            }
            if ($main -ne [IntPtr]::Zero) { break }
            Start-Sleep -Milliseconds 10
        } until ($p.HasExited -or $clock.Elapsed.TotalSeconds -gt 30)
        if ($main -eq [IntPtr]::Zero) { throw "No ready $kind window" }
        $row["$($kind)StartMs"] = $clock.ElapsedMilliseconds
        do {
            Start-Sleep -Milliseconds 100
            if (!(Test-Path -LiteralPath $log)) { continue }
            $trace = Get-Content -LiteralPath $log -Encoding UTF8
            $pyDiag = $trace | Where-Object { $_ -match ' <- .*textDocument/publishDiagnostics' -and $_ -match 'main\.py' } | Select-Object -First 1
            $cDiag = $trace | Where-Object { $_ -match ' <- .*textDocument/publishDiagnostics' -and $_ -match 'native\.cpp' } | Select-Object -First 1
        } until (($pyDiag -and ($kind -ne 'Mixed' -or $cDiag)) -or $p.HasExited -or $clock.Elapsed.TotalSeconds -gt 90)
        if (!$pyDiag) { throw "No Pyright diagnostics in $log" }
        $pyStart = $trace | Where-Object { $_ -match ' start .*node\.exe' } | Select-Object -First 1
        $pyOpen = $trace | Where-Object { $_ -match ' -> .*textDocument/didOpen' -and $_ -match 'main\.py' } | Select-Object -First 1
        $row["$($kind)PyDiagMs"] = Get-ElapsedMs $pyStart $pyDiag
        $row["$($kind)PyOpenToDiagMs"] = Get-ElapsedMs $pyOpen $pyDiag
        if ($kind -eq 'Mixed') {
            if (!$cDiag) { throw "No clangd diagnostics in $log" }
            $cStart = $trace | Where-Object { $_ -match ' start .*clangd\.exe' } | Select-Object -First 1
            $row.MixedClangdDiagMs = Get-ElapsedMs $cStart $cDiag
        }
        Start-Sleep -Seconds 2
        $p.Refresh()
        $row["$($kind)IdeWS"] = [math]::Round($p.WorkingSet64 / 1MB, 2)
        $row["$($kind)IdePrivate"] = [math]::Round($p.PrivateMemorySize64 / 1MB, 2)
        $nodes = @(Get-Children $p 'node.exe')
        $clangs = @(Get-Children $p 'clangd.exe')
        if ($nodes.Count -ne 1) { throw "Expected one node.exe for $kind, found $($nodes.Count)" }
        if ($clangs.Count -ne [int]($kind -eq 'Mixed')) { throw "Unexpected clangd count for $kind" }
        $node = Get-Process -Id $nodes[0].ProcessId
        $row["$($kind)NodeWS"] = [math]::Round($node.WorkingSet64 / 1MB, 2)
        $row["$($kind)NodePrivate"] = [math]::Round($node.PrivateMemorySize64 / 1MB, 2)
        if ($kind -eq 'Mixed') {
            $clang = Get-Process -Id $clangs[0].ProcessId
            $row.MixedClangdWS = [math]::Round($clang.WorkingSet64 / 1MB, 2)
        }
        if ($kind -ne 'Mixed') {
            Invoke-IdeMenu $main '^File > Save$' | Out-Null
            Start-Sleep -Milliseconds 350
            $times = [LapisPyTyping]::Sample($main)
            Invoke-IdeMenu $main '^File > Save$' | Out-Null
            $file = Join-Path $dir 'main.py'
            $deadline = (Get-Date).AddSeconds(5)
            do { Start-Sleep -Milliseconds 100 } until (([IO.File]::ReadAllText($file).StartsWith('x' * 100)) -or (Get-Date) -gt $deadline)
            if (![IO.File]::ReadAllText($file).StartsWith('x' * 100)) { throw 'Could not verify the 100 edits' }
            $row["$($kind)EditP50Ms"] = [math]::Round(($times[49]+$times[50])/2, 4)
            $row["$($kind)EditP95Ms"] = [math]::Round($times[94], 4)
        }
        Invoke-IdeMenu $main '^File > Exit$' | Out-Null
        if (!$p.WaitForExit(8000) -or $p.ExitCode) { throw 'Unclean IDE exit' }
        $node.WaitForExit(3000) | Out-Null
        if (!$node.HasExited) { throw "Orphaned node.exe after $kind" }
        if ($kind -eq 'Mixed') { $clang.WaitForExit(3000) | Out-Null; if (!$clang.HasExited) { throw 'Orphaned clangd' } }
    } finally {
        if (!$p.HasExited) { $p.Kill() }
        $p.Dispose()
    }
}

Write-Host "Logs in $out"
Write-Host "Windows $((Get-CimInstance Win32_OperatingSystem).Version), $((Get-CimInstance Win32_Processor).Name), PS $($PSVersionTable.PSVersion)"
Write-Host "IDE SHA256 $((Get-FileHash -LiteralPath $Exe).Hash)"
function Report($rows, [int]$n) {
    foreach ($key in $rows[0].Keys) {
        if ($key -eq 'Run') { continue }
        $values = @($rows | ForEach-Object { $_[$key] } | Sort-Object)
        $median = ($values[[math]::Floor(($n-1)/2)] + $values[[math]::Floor($n/2)]) / 2
        Write-Host "$key $median (range $($values[0])..$($values[-1]))"
    }
}
$rows = @(foreach ($i in 0..$Runs) {
    $row = [ordered]@{Run=$i}
    Measure-Python $i 'Python' $row
    Measure-Python $i 'Mixed' $row
    if ($i -gt 0) { $row }
})
Report $rows $Runs
$large = @(foreach ($i in 0..$LargeRuns) {
    $row = [ordered]@{Run=$i}
    Measure-Python (100 + $i) 'Large' $row
    Measure-Python (100 + $i) 'Package' $row
    if ($i -gt 0) { $row }
})
Report $large $LargeRuns
# Export-Csv takes its columns from the first object, so the two row shapes go to separate files.
$rows | ForEach-Object { [pscustomobject]$_ } | Export-Csv -LiteralPath "$out\results.csv" -NoTypeInformation
$large | ForEach-Object { [pscustomobject]$_ } | Export-Csv -LiteralPath "$out\results-large.csv" -NoTypeInformation
