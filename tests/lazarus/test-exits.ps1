# Exits of the real IDE with the real clangd and Pyright, item 11 of
# docs/milestones/M8_ACCEPTANCE.md: while idle, during an analysis, and with a suspended
# server, in turn clangd and Pyright. Each must end within 5 s, the LspStopLimit of the
# product, with exit code 0, and leave none of the processes below it. The IDE is on a hidden desktop.
#   powershell -File tests/lazarus/test-exits.ps1 [-Exe <IDE built with LAPIS_SPIDER_SEMANTICS>] [-Times 20] [-LimitMs 5000]
# -Leave counts a process of its own among those of the IDE, so that the test must fail.
param([string]$Exe, [int]$Times = 20, [int]$LimitMs = 5000, [string[]]$States = @('idle','analysis','stuck'), [switch]$Leave,
    [string]$OutputDir, [string]$Clangd, [string]$PythonTools, [switch]$Inside)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$States = @($States | ForEach-Object { $_ -split ',' })
if (!$Exe) {
    $sdk = "$root\third_party\lazarus\sdk\{app}"; $bin = "$sdk\fpc\3.2.2\bin\x86_64-win64"; $slot = "$root\third_party\out\IDE-semantics"
    [void][IO.Directory]::CreateDirectory("$slot\units")
    $Exe = "$slot\devcpp.exe"
    if (Test-Path -LiteralPath $Exe) { Remove-Item -LiteralPath $Exe }
    $oldPath = $env:Path; $env:Path = "$bin;$sdk;$oldPath"
    Push-Location $root
    try {
        if (!(Test-Path third_party\out\LapisPalette.res)) { & "$bin\windres.exe" --preprocessor=cpp.exe -I Source/Lazarus -O res -o third_party/out/LapisPalette.res Source/Lazarus/LapisPalette.rc }
        & "$sdk\lazbuild.exe" "--pcp=$root\third_party\lazarus\config" "--lazarusdir=$sdk" "--compiler=$bin\fpc.exe" --os=win64 --cpu=x86_64 --widgetset=win32 --build-all --no-write-project "--opt=-dLAPIS_SPIDER_SEMANTICS -o$Exe -FU$slot\units" "$root\Source\Lazarus\Lapis.lpi" > "$slot\build.log"
        if ($LASTEXITCODE) { throw "The IDE does not compile, see $slot\build.log" }
    } finally { Pop-Location; $env:Path = $oldPath }
}
$Exe = (Resolve-Path -LiteralPath $Exe).Path
if (!$OutputDir) { $OutputDir = "$root\third_party\out\exits-$([guid]::NewGuid().ToString('N').Substring(0, 8))" }
$OutputDir = [IO.Path]::GetFullPath($OutputDir)
if (!$Clangd) { $Clangd = "$root\third_party\toolchains\llvm-mingw\bin\clangd.exe" }
if (!$PythonTools) {
    $PythonTools = Get-ChildItem "$root\third_party\out\python-tools-1.1.414-24.24.0\stage-*\Tools\Python" -Directory |
        Sort-Object LastWriteTime -Descending | Select-Object -First 1 -ExpandProperty FullName
}
if (!$Inside) {
    if (Test-Path -LiteralPath $OutputDir) { throw "Use a fresh output directory: $OutputDir" }
    [void][IO.Directory]::CreateDirectory($OutputDir)
    $runner = Join-Path $OutputDir 'HiddenDesktop.exe'
    Add-Type -Path (Join-Path $PSScriptRoot 'HiddenDesktop.cs') -OutputAssembly $runner -OutputType ConsoleApplication
    & $runner (120 + 40 * $Times * $States.Count) "powershell.exe -NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`" -Inside -Exe `"$Exe`" -Times $Times -LimitMs $LimitMs -States $($States -join ',') $(if ($Leave) { '-Leave' }) -OutputDir `"$OutputDir`" -Clangd `"$Clangd`" -PythonTools `"$PythonTools`""
    exit $LASTEXITCODE
}
Import-Module (Join-Path $root 'tests\ide\IdeDriver.psm1') -Force
Add-Type -Path (Join-Path $PSScriptRoot 'IdeInput.cs') -ReferencedAssemblies System.Drawing, UIAutomationClient, UIAutomationTypes
[IdeInput]::UsePixels()
Add-Type -Namespace Lapis -Name Pause -MemberDefinition '
[DllImport("ntdll.dll")] public static extern int NtSuspendProcess(IntPtr process);
[DllImport("ntdll.dll")] public static extern int NtResumeProcess(IntPtr process);'
function Wait-For([scriptblock]$test, [int]$ms = 5000) {
    $end = [DateTime]::UtcNow.AddMilliseconds($ms)
    do { if (& $test) { return $true }; Start-Sleep -Milliseconds 20 } until ([DateTime]::UtcNow -gt $end)
    $false
}
# Everything below a process. A number is used again, so a child must be younger.
function Below([int]$id, [DateTime]$born) {
    foreach ($c in Get-CimInstance Win32_Process -Filter "ParentProcessId=$id") {
        if ($c.CreationDate -lt $born) { continue }
        $c
        Below $c.ProcessId $c.CreationDate
    }
}
function Status {
    foreach ($h in [IdeInput]::Children($script:main)) {
        $t = [IdeInput]::Title($h)
        if ($t -match '^(Outlines of|Asking about|Cancelled:|No language server)|every question was answered|is incomplete|no name at the cursor|is not ready' -and [IdeInput]::IsWindowVisible($h)) { return $t }
    }
}
function Press([string]$title) {
    $button = [IdeInput]::Children($script:main) | Where-Object { [IdeInput]::Title($_) -eq $title } | Select-Object -First 1
    if (!$button) { throw "no button $title" }
    [void][LapisIde]::PostMessage($button, 0xf5, [IntPtr]::Zero, [IntPtr]::Zero)
}
$script:failed = 0
foreach ($state in $States) {
    $took = @()
    for ($n = 1; $n -le $Times; $n++) {
        $python = $n % 2 -eq 0 # the active file decides which server the analysis asks
        $dir = "$OutputDir\$state-$n"; $work = "$dir\work"
        foreach ($d in $work, "$dir\profile") { [void][IO.Directory]::CreateDirectory($d) }
        Copy-Item "$PSScriptRoot\practice\cpp\shapes.*", "$PSScriptRoot\practice\py\shapes.py" $work
        [IO.File]::WriteAllText("$work\start.cpp", "#include `"shapes.h`"`nint start(const geo::Box &b) { return b.volume(); }`n")
        [IO.File]::WriteAllText("$work\begin.py", "from shapes import Box`ndef begin(b: Box): return b.volume()   `n")
        [IO.File]::WriteAllLines("$dir\profile\devcpp.ini", @('[Options]', 'UseClangd=1', 'UseCMake=0', "ClangdPath=$Clangd",
            '[Python]', 'UsePyright=1', "NodePath=$PythonTools\node.exe", "PyrightPath=$PythonTools\package\langserver.index.js"))
        $files = @('shapes.cpp', 'shapes.py') + $(if ($python) { 'start.cpp', 'begin.py' } else { 'begin.py', 'start.cpp' })
        $p = Start-Process $Exe -ArgumentList ("-c `"$dir\profile`" " + (($files | ForEach-Object { "`"$work\$_`"" }) -join ' ')) -WorkingDirectory $work -PassThru
        $problem = ''; $said = ''; $mine = @()
        try {
            $null = $p.Handle
            $script:main = [IntPtr]::Zero
            if (!(Wait-For { $w = [LapisIde]::TopWindows($p.Id) | Where-Object { $_ -match "$([regex]::Escape($files[-1])) - Lapis\+\+" } | Select-Object -First 1
                if ($w) { $script:main = [IntPtr][long]($w -split '\|')[0]; $true } } 20000)) { throw 'the IDE does not open' }
            [void][IdeInput]::ShowWindow($main, 3)
            [void][IdeInput]::SetForegroundWindow($main)
            Start-Sleep -Milliseconds 800
            Invoke-IdeMenu $main '^View > Spiderweb$' | Out-Null
            if (!(Wait-For { (Status) -match '^Outlines of 4 of 4 open files\.$' } 60000)) { throw "no rest: $(Status)" }
            $mine = @(Below $p.Id $p.StartTime)
            $servers = @($mine | Where-Object { $_.ParentProcessId -eq $p.Id -and $_.Name -in 'clangd.exe', 'node.exe' })
            if ($servers.Count -ne 2) { throw "$($servers.Count) servers" }
            if ($state -ne 'idle') {
                Press '&Source' # it gives the editor the focus
                Start-Sleep -Milliseconds 500
                # The caret into the name volume.
                [IdeInput]::Key($main, 0x24, $true, $false, $false)
                [IdeInput]::Key($main, 0x28, $false, $false, $false)
                [IdeInput]::Key($main, 0x23, $false, $false, $false)
                for ($i = 0; $i -lt 8; $i++) { [IdeInput]::Key($main, 0x25, $false, $false, $false) }
                Invoke-IdeMenu $main '^View > Spiderweb$' | Out-Null
                if (!(Wait-For { (Status) -match '^Outlines of 4 of 4 open files\.$' })) { throw "no rest: $(Status)" }
                if ($state -eq 'stuck') {
                    $server = Get-Process -Id ($servers | Where-Object Name -eq $(if ($python) { 'node.exe' } else { 'clangd.exe' })).ProcessId
                    [void][Lapis.Pause]::NtSuspendProcess($server.Handle)
                }
                Press 'Analyze symbol at cursor'
                if (!(Wait-For { (Status) -match '^Asking about volume' } 2000)) { throw "no analysis: $(Status)" }
                # At a different moment of the analysis each time. The stuck one lasts.
                Start-Sleep -Milliseconds $(if ($state -eq 'stuck') { 300 + 100 * $n } else { 10 * $n })
            }
            $said = Status
            if ($state -ne 'idle' -and $said -notmatch '^Asking about volume') { throw "the analysis was over: $said" }
        } catch { [IdeInput]::Save($main, "$dir\failed.png"); $problem = $_.Exception.Message }
        if (!$p.HasExited -and $main -ne [IntPtr]::Zero) { $asked = [DateTime]::Now; [void][LapisIde]::PostMessage($main, 0x10, [IntPtr]::Zero, [IntPtr]::Zero) }
        $gone = $p.WaitForExit(20000)
        $left = @($mine | Where-Object { $_.CreationDate -eq (Get-CimInstance Win32_Process -Filter "ProcessId=$($_.ProcessId)").CreationDate })
        if ($Leave) { $left += Get-CimInstance Win32_Process -Filter "ProcessId=$PID" }
        $ms = if ($gone) { [int]($p.ExitTime - $asked).TotalMilliseconds } else { 20000 }
        if (!$gone) { [IdeInput]::Save($main, "$dir\exit.png"); $problem += ' it does not end' } elseif ($p.ExitCode) { $problem += " exit code $($p.ExitCode)" }
        if ($ms -gt $LimitMs) { $problem += " too slow, $LimitMs ms allowed" }
        if ($left.Count) { $problem += " left: $(($left | ForEach-Object { "$($_.Name) $($_.ProcessId)" }) -join ', ')" }
        $took += $ms
        if ($problem) { $script:failed++ }
        "{0} {1} {2}: {3} ms, {4} processes below it, {5} {6}" -f $(if ($problem) { 'FAIL' } else { 'pass' }), $state, $n, $ms, $mine.Count, $said, $problem
        # Only what this test has started, by number.
        foreach ($c in $left) { if ($c.ProcessId -ne $PID) { Stop-Process -Id $c.ProcessId -Force -ErrorAction SilentlyContinue } }
        if (!$gone) { $p.Kill() }
    }
    $sorted = @($took | Sort-Object)
    "$state`: $Times exits, median $($sorted[[int][Math]::Floor(($Times - 1) / 2)]) ms, longest $($sorted[-1]) ms, limit $LimitMs ms"
}
"$script:failed failed. Work in $OutputDir"
exit [int]($script:failed -gt 0)
