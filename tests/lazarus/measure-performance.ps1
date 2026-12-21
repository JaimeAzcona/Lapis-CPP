# Windows PowerShell 5.1. Run separately from the UI suite on an idle desktop.
param([ValidateRange(1,31)][int]$Runs = 5, [string]$Exe)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
if (!$Exe) { $Exe = Join-Path $root 'third_party\out\IDE\devcpp.exe' }
$Exe = (Resolve-Path -LiteralPath $Exe).Path
Import-Module (Join-Path $root 'tests\ide\IdeDriver.psm1') -Force
$out = Join-Path $root ('third_party\out\perf-' + [guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($out)

# Time individual synchronous edits without PowerShell dispatch in the timed region.
Add-Type -TypeDefinition @"
using System;
using System.Diagnostics;
using System.Runtime.InteropServices;
public static class LapisTyping {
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

function Measure-EditorInput($process, $main, $dir) {
    # Saving the fixture invokes EditorPageChanged, which focuses the active SynEdit.
    Invoke-IdeMenu $main '^File > Save$' | Out-Null
    Start-Sleep -Milliseconds 350
    $times = [LapisTyping]::Sample($main)
    Invoke-IdeMenu $main '^File > Save$' | Out-Null
    $file = Join-Path $dir 'main.cpp'
    $deadline = (Get-Date).AddSeconds(5)
    do {
        Start-Sleep -Milliseconds 100
        if ([IO.File]::ReadAllText($file).StartsWith(('x' * 100) + '#include')) { return $times }
    } until ($process.HasExited -or (Get-Date) -gt $deadline)
    throw 'Could not verify all 100 edits in the disposable source'
}

function Get-ElapsedMs([string]$from, [string]$to) {
    if (!$from -or !$to) { throw 'Missing LSP timestamp' }
    $delta = [TimeSpan]::Parse($to.Substring(0,12)) - [TimeSpan]::Parse($from.Substring(0,12))
    if ($delta.Ticks -lt 0) { $delta = $delta.Add([TimeSpan]::FromDays(1)) }
    $delta.TotalMilliseconds
}

function Measure-Launch([int]$index, [bool]$project, $row) {
    $kind = if ($project) { 'Project' } else { 'Empty' }
    $dir = Join-Path $out "$index-$kind"
    if ($project) { Copy-Item -LiteralPath (Join-Path $root 'tests\toolchain\devproject') -Destination $dir -Recurse }
    [void][IO.Directory]::CreateDirectory("$dir\config")
    $arguments = '-c "' + $dir + '\config"'
    if ($project) { $arguments += ' "' + $dir + '\LegacyProject.dev"' }
    $log = Join-Path $dir 'clangd.log'
    $oldLog = $env:LAPIS_LSP_LOG
    try {
        $env:LAPIS_LSP_LOG = $log
        $clock = [Diagnostics.Stopwatch]::StartNew()
        $p = Start-Process -FilePath $Exe -ArgumentList $arguments -WorkingDirectory $dir -WindowStyle Hidden -PassThru
    } finally { $env:LAPIS_LSP_LOG = $oldLog }
    try {
        if (!$p.WaitForInputIdle(30000)) { throw 'Startup timed out' }
        $main = [IntPtr]::Zero
        do {
            foreach ($win in [LapisIde]::TopWindows($p.Id)) {
                if ($win -notmatch '\|Window\|.*Lapis\+\+' -or ($project -and $win -notmatch 'main\.cpp')) { continue }
                $handle = [IntPtr][long]($win -split '\|')[0]
                $combo = [LapisIde]::Children($handle) | Where-Object { $_ -match '\|LCLComboBox\|' } | Select-Object -First 1
                if ($combo -and [LapisIde]::SendMessage([IntPtr][long]($combo -split '\|')[0],0x146,[IntPtr]::Zero,[IntPtr]::Zero).ToInt32() -ge 2) {
                    $main = $handle
                    break
                }
            }
            if ($main -ne [IntPtr]::Zero) { break }
            Start-Sleep -Milliseconds 10
        } until ($p.HasExited -or $clock.Elapsed.TotalSeconds -gt 30)
        if ($main -eq [IntPtr]::Zero) { throw "No ready $kind window" }
        $row["$($kind)Ms"] = $clock.ElapsedMilliseconds
        if ($project) {
            do {
                Start-Sleep -Milliseconds 100
                if (!(Test-Path -LiteralPath $log)) { continue }
                $trace = Get-Content -LiteralPath $log -Encoding UTF8
                $diag = $trace | Where-Object { $_ -match ' <- .*textDocument/publishDiagnostics' -and $_ -match 'main\.cpp' } | Select-Object -First 1
            } until ($diag -or $p.HasExited -or $clock.Elapsed.TotalSeconds -gt 60)
            if (!$diag -or $diag -notmatch '"diagnostics":\[\]') { throw "No clean diagnostics in $log" }
            $start = $trace | Where-Object { $_ -match ' start ' } | Select-Object -First 1
            $ready = $trace | Where-Object { $_ -match ' -> .*"initialized"' } | Select-Object -First 1
            $open = $trace | Where-Object { $_ -match ' -> .*textDocument/didOpen' } | Select-Object -First 1
            $row.InitMs = Get-ElapsedMs $start $ready
            $row.ParseMs = Get-ElapsedMs $open $diag
            $row.DiagMs = Get-ElapsedMs $start $diag
        }
        Start-Sleep -Seconds 2
        $p.Refresh()
        $row["$($kind)WS"] = [math]::Round($p.WorkingSet64 / 1MB, 2)
        $row["$($kind)Private"] = [math]::Round($p.PrivateMemorySize64 / 1MB, 2)
        $row["$($kind)Threads"] = $p.Threads.Count
        $servers = @(Get-CimInstance Win32_Process -Filter "ParentProcessId=$($p.Id) AND Name='clangd.exe'")
        if ($servers.Count -ne [int]$project) { throw "Unexpected clangd count for $kind" }
        if ($project) {
            $server = Get-Process -Id $servers[0].ProcessId
            $row.ClangdWS = [math]::Round($server.WorkingSet64 / 1MB, 2)
            $times = Measure-EditorInput $p $main $dir
            $row.EditP50Ms = [math]::Round(($times[49]+$times[50])/2, 4)
            $row.EditP95Ms = [math]::Round($times[94], 4)
        }
        Invoke-IdeMenu $main '^File > Exit$' | Out-Null
        if (!$p.WaitForExit(5000) -or $p.ExitCode) { throw 'Unclean IDE exit' }
        if ($project -and !$server.HasExited) { throw 'Orphaned clangd' }
    } finally {
        if (!$p.HasExited) { $p.Kill() }
        $p.Dispose()
    }
}

Write-Host "Logs in $out"
Write-Host "Windows $((Get-CimInstance Win32_OperatingSystem).Version), $((Get-CimInstance Win32_Processor).Name), $([math]::Round((Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory/1GB,1)) GiB, PS $($PSVersionTable.PSVersion)"
Write-Host "IDE SHA256 $((Get-FileHash -LiteralPath $Exe).Hash)"
$rows = foreach ($i in 0..$Runs) {
    $row = [ordered]@{Run=$i}
    Measure-Launch $i $false $row
    Measure-Launch $i $true $row
    if ($i -gt 0) { [pscustomobject]$row }
}
$rows | Export-Csv -LiteralPath "$out\results.csv" -NoTypeInformation
foreach ($key in $row.Keys) {
    if ($key -eq 'Run') { continue }
    $values = @($rows.$key | Sort-Object)
    $median = ($values[[math]::Floor(($Runs-1)/2)] + $values[[math]::Floor($Runs/2)]) / 2
    Write-Host "$key $median (range $($values[0])..$($values[-1]))"
}
