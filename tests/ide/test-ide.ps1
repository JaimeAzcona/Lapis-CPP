<#
.SYNOPSIS
  End-to-end checks of a built devcpp.exe with the project-local toolchains: compiler detection,
  project builds with GCC and Clang, error counting, and build-failure detection.

.DESCRIPTION
  Runs unattended. Every IDE instance runs with a throwaway configuration folder (-c), so the
  user's own %APPDATA% settings are never read or changed, and works on a copy of
  tests/toolchain/devproject in a throwaway folder (the fixture itself is never modified).
  The IDE is driven by window messages (tests/ide/IdeDriver.psm1); it needs no keyboard focus.

  If the IDE opens any unexpected window (an error box, a prompt), the case fails at once: the
  window's text and an image are recorded and that IDE instance is closed. No dialog is left open.

  Results: tests/ide/out/results.md. Exit code = number of failed cases.

.PARAMETER Exe
  devcpp.exe to test (default: the repository root's).

.PARAMETER Only
  Run only the case groups whose name matches this regex (build, clangd); detection always runs.

.PARAMETER CleanPath
  For a portable package (scripts\make-portable.ps1): the IDE gets only Windows' own folders on
  PATH and no VCPKG_ROOT, so everything it uses must come from its own folder; the toolchains are
  the package's (<exe folder>\Toolchains).
#>
param(
    [string]$Exe,
    [string]$Only = '.',
    [int]$CaseTimeoutSeconds = 120,
    [switch]$CleanPath
)

$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
if (-not $Exe) { $Exe = Join-Path $Root 'devcpp.exe' }
Import-Module (Join-Path $PSScriptRoot 'IdeDriver.psm1') -Force
Add-Type -AssemblyName System.Drawing

$out = Join-Path $PSScriptRoot 'out'
if (Test-Path $out) { Remove-Item $out -Recurse -Force }
New-Item -ItemType Directory $out | Out-Null
$cfg = Join-Path $out 'config'
$fixture = Join-Path $Root 'tests\toolchain\devproject'
$tc = Join-Path $Root 'third_party\toolchains'
if ($CleanPath) { $tc = Join-Path (Split-Path -Parent ([IO.Path]::GetFullPath($Exe))) 'Toolchains' }
foreach ($d in "$tc\llvm-mingw\bin", "$tc\winlibs-gcc\bin") {
    if (-not (Test-Path $d)) { throw "Toolchain missing: $d (run scripts\fetch-toolchains.ps1)" }
}
$toolPath = "$tc\llvm-mingw\bin;$tc\winlibs-gcc\bin;" + $env:PATH
# the IDE's own PATH; with -CleanPath only Windows' folders (programs the tests run themselves still use $toolPath)
$idePath = if ($CleanPath) { "$env:SystemRoot\System32;$env:SystemRoot;$env:SystemRoot\System32\Wbem;$env:SystemRoot\System32\WindowsPowerShell\v1.0" } else { $toolPath }

# Window classes of the IDE that are not dialogs
$benign = @('TMainForm', 'TApplication', 'TCodeComplForm', 'TCodeToolTip', 'SysShadow', 'TPUtilWindow', 'tooltips_class32', 'THintWindow', 'ComboLBox')

$results = New-Object System.Collections.Generic.List[object]
function Add-Result($Case, [bool]$Pass, $Detail) {
    $results.Add([pscustomobject]@{ Case = $Case; Pass = $Pass; Detail = $Detail })
    Write-Host ("[{0}] {1}: {2}" -f $(if ($Pass) { 'PASS' } else { 'FAIL' }), $Case, $Detail)
}

function Save-WindowImage([IntPtr]$Hwnd, [string]$Path) {
    if (-not ('LapisShot' -as [type])) { Add-Type -TypeDefinition @'
using System; using System.Runtime.InteropServices;
public static class LapisShot {
    [StructLayout(LayoutKind.Sequential)] public struct RECT { public int L, T, R, B; }
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
    [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr h, IntPtr dc, uint f);
}
'@ }
    $r = New-Object LapisShot+RECT
    if (-not [LapisShot]::GetWindowRect($Hwnd, [ref]$r)) { return }
    $w = $r.R - $r.L; $h = $r.B - $r.T
    if ($w -le 0 -or $h -le 0) { return }
    $bmp = New-Object Drawing.Bitmap $w, $h
    $g = [Drawing.Graphics]::FromImage($bmp); $dc = $g.GetHdc()
    [void][LapisShot]::PrintWindow($Hwnd, $dc, 2); $g.ReleaseHdc($dc); $g.Dispose()
    $bmp.Save($Path, [Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose()
}

# Returns the first unexpected visible window of the process as "hwnd|class|title | child texts", or $null
function Get-UnexpectedWindow([Diagnostics.Process]$P) {
    foreach ($w in [LapisIde]::TopWindows([uint32]$P.Id)) {
        $f = $w -split '\|', 3
        if ($benign -notcontains $f[1]) {
            $texts = [LapisIde]::Children([IntPtr][long]$f[0]) | ForEach-Object { ($_ -split '\|', 3)[2] } | Where-Object { $_ }
            return "$w | $($texts -join ' | ')"
        }
    }
    $null
}

# A visible top-level window of class $Class (handle or Zero), and a child window matching $Re
function Wait-TopWindow([Diagnostics.Process]$P, [string]$Class, [int]$Seconds = 15) {
    $deadline = (Get-Date).AddSeconds($Seconds)
    while ((Get-Date) -lt $deadline) {
        $w = [LapisIde]::TopWindows([uint32]$P.Id) | Where-Object { ($_ -split '\|')[1] -eq $Class -and [LapisIde]::IsWindowVisible([IntPtr][long](($_ -split '\|')[0])) } | Select-Object -First 1
        if ($w) { return [IntPtr][long](($w -split '\|')[0]) }
        Start-Sleep -Milliseconds 300
    }
    [IntPtr]::Zero
}
function Get-Kid([IntPtr]$W, [string]$Re) {
    $x = [LapisIde]::Children($W) | Where-Object { $_ -match $Re } | Select-Object -First 1
    if ($x) { [IntPtr][long](($x -split '\|')[0]) } else { [IntPtr]::Zero }
}
function Stop-Ide([Diagnostics.Process]$P) {
    if ($P.HasExited) { return }
    $main = Get-IdeMainWindow $P
    if ($main -ne [IntPtr]::Zero) { [void][LapisIde]::PostMessage($main, 0x0010, [IntPtr]::Zero, [IntPtr]::Zero) }
    if (-not $P.WaitForExit(15000)) { Stop-Process -Id $P.Id -Force; [void]$P.WaitForExit(5000) }
}

# Fails the case if an unexpected window is open: records it, closes the instance, returns $true
function Test-Blocked([Diagnostics.Process]$P, [string]$Case) {
    $u = Get-UnexpectedWindow $P
    if (-not $u) { return $false }
    Start-Sleep -Milliseconds 500
    $u = Get-UnexpectedWindow $P       # ignore windows that close by themselves
    if (-not $u) { return $false }
    $img = Join-Path $out "$Case-dialog.png"
    Save-WindowImage ([IntPtr][long](($u -split '\|')[0])) $img
    # and the text of each of its controls (an error dialog's report, for example)
    $txt = foreach ($c in [LapisIde]::Children([IntPtr][long](($u -split '\|')[0]))) {
        $parts = $c -split '\|'; "--- $($parts[1])"; [LapisIde]::Text([IntPtr][long]$parts[0]) }
    Set-Content (Join-Path $out "$Case-dialog.txt") $txt -Encoding UTF8
    Stop-Process -Id $P.Id -Force
    Add-Result $Case $false "IDE opened an unexpected window: $(($u -split '\|', 2)[1]) (image: $img)"
    $true
}

function Start-Ide([string[]]$IdeArgs, [hashtable]$Env = @{}, [switch]$KeepRecovery) {
    # instances closed by force leave crash-recovery copies; only the recovery test wants them offered
    $rec = Join-Path $cfg 'recovery'
    if (-not $KeepRecovery -and (Test-Path $rec)) { Remove-Item $rec -Recurse -Force }
    $psi = New-Object Diagnostics.ProcessStartInfo $Exe, (($IdeArgs | ForEach-Object { "`"$_`"" }) -join ' ')
    $psi.UseShellExecute = $false
    $psi.EnvironmentVariables['PATH'] = $idePath
    if ($CleanPath) { [void]$psi.EnvironmentVariables.Remove('VCPKG_ROOT') }
    foreach ($k in $Env.Keys) { $psi.EnvironmentVariables[$k] = $Env[$k] }
    [Diagnostics.Process]::Start($psi)
}

# Waits until the IDE main window exists and no other window is open. Returns the handle or Zero.
function Wait-IdeReady([Diagnostics.Process]$P, [string]$Case, [switch]$AllowWizard) {
    # the first-run wizard probes every compiler it finds, which can take minutes on a busy machine
    $deadline = (Get-Date).AddSeconds($(if ($AllowWizard) { 180 } else { 60 }))
    while ((Get-Date) -lt $deadline) {
        Start-Sleep -Milliseconds 500
        if ($P.HasExited) { Add-Result $Case $false "IDE exited early (code $($P.ExitCode))"; return [IntPtr]::Zero }
        if ($AllowWizard) {
            $wiz = [LapisIde]::TopWindows([uint32]$P.Id) | Where-Object { ($_ -split '\|')[1] -eq 'TLangForm' } | Select-Object -First 1
            if ($wiz) {
                # First-run wizard: press its only button (Next, Next, OK)
                $btn = [LapisIde]::Children([IntPtr][long](($wiz -split '\|')[0])) | Where-Object { ($_ -split '\|')[1] -eq 'TBitBtn' } | Select-Object -First 1
                if ($btn) { [void][LapisIde]::PostMessage([IntPtr][long](($btn -split '\|')[0]), 0x00F5, [IntPtr]::Zero, [IntPtr]::Zero) }
                Start-Sleep 1
                continue
            }
        }
        # the wizard may appear between the check above and this one: it is expected here
        if ($AllowWizard) { $script:benign += 'TLangForm' }
        try { $blocked = Test-Blocked $P $Case } finally { if ($AllowWizard) { $script:benign = @($script:benign | Where-Object { $_ -ne 'TLangForm' }) } }
        if ($blocked) { return [IntPtr]::Zero }
        if ($AllowWizard -and ([LapisIde]::TopWindows([uint32]$P.Id) | Where-Object { ($_ -split '\|')[1] -eq 'TLangForm' })) { continue }
        $main = Get-IdeMainWindow $P
        if ($main -ne [IntPtr]::Zero -and (Get-Process -Id $P.Id).MainWindowTitle) { Start-Sleep 2; return $main }
    }
    Stop-Ide $P
    Add-Result $Case $false 'IDE main window did not appear within 60 s'
    [IntPtr]::Zero
}

# Execute menu, by position in main.dfm: 0 Compile, 1 Run, 2 Compile & Run, 3 Rebuild All
function Invoke-ExecuteMenu([IntPtr]$Main, [int]$Index) {
    $exec = @(Get-IdeMenuItems $Main | Where-Object { $_ -like 'Execute > *' })
    if ($exec.Count -ne 22) { throw "Execute menu has $($exec.Count) items, expected 22: main.dfm changed, update tests/ide/test-ide.ps1" }
    [void][LapisIde]::PostMessage($Main, 0x0111, [IntPtr][int](($exec[$Index]) -replace '^.*=', ''), [IntPtr]::Zero)
}
function Invoke-Rebuild([IntPtr]$Main) { Invoke-ExecuteMenu $Main 3 }

# Waits for the end of a build ("- Errors: N" in the compile log). Returns the log, or $null if the
# case failed (dialog or timeout; already recorded).
function Wait-BuildEnd([Diagnostics.Process]$P, [IntPtr]$Main, [string]$Case, [int]$Seconds = $CaseTimeoutSeconds) {
    $deadline = (Get-Date).AddSeconds($Seconds)
    while ((Get-Date) -lt $deadline) {
        Start-Sleep 1
        if (Test-Blocked $P $Case) { return $null }
        $log = (Get-IdeControlTexts $Main 'TMemo') -join "`n"
        if ($log -match '- Errors: \d+') { Start-Sleep 1; return (Get-IdeControlTexts $Main 'TMemo') -join "`n" }
    }
    Stop-Ide $P
    Add-Result $Case $false "build did not finish within $Seconds s"
    $null
}

# Opens a copy of the fixture project with compiler set $SetIndex, rebuilds it, returns @{Log; Rows; Dir}
function Invoke-ProjectBuild([string]$Case, [int]$SetIndex, [string]$CppFlags = '', [string]$CustomMakefile = '', [scriptblock]$Prepare, [scriptblock]$During,
    [string]$Fixture = $fixture, [string]$DevName = 'LegacyProject.dev', [int]$BuildSeconds = $CaseTimeoutSeconds, [hashtable]$Env = @{}) {
    $dir = Join-Path $out "work-$Case"
    Copy-Item $Fixture $dir -Recurse
    Remove-Item (Join-Path $dir 'Makefile.win') -ErrorAction SilentlyContinue
    $devFile = Join-Path $dir $DevName
    $lines = (Get-Content $devFile) -replace '^CompilerSet=.*', "CompilerSet=$SetIndex" -replace '^CppCompiler=.*', "CppCompiler=$CppFlags"
    if ($CustomMakefile) {
        Set-Content (Join-Path $dir 'Custom.mak') $CustomMakefile -Encoding Ascii
        $lines = $lines -replace '^UseCustomMakefile=.*', 'UseCustomMakefile=1' -replace '^CustomMakefile=.*', "CustomMakefile=$(Join-Path $dir 'Custom.mak')"
    }
    $lines | Set-Content $devFile -Encoding Ascii
    if ($Prepare) { & $Prepare $dir }   # before the IDE starts, so it cannot provoke a dialog
    $p = Start-Ide @('-c', $cfg, $devFile) $Env
    $main = Wait-IdeReady $p $Case
    if ($main -eq [IntPtr]::Zero) { return $null }
    Invoke-Rebuild $main
    if ($During) { & $During $p $main }   # e.g. abort while the build runs
    $deadline = (Get-Date).AddSeconds($BuildSeconds)
    $log = ''
    while ((Get-Date) -lt $deadline) {
        Start-Sleep 1
        if (Test-Blocked $p $Case) { return $null }
        $log = (Get-IdeControlTexts $main 'TMemo') -join "`n"
        if ($log -match '- Errors: \d+') { break }
    }
    Start-Sleep 1
    $log = (Get-IdeControlTexts $main 'TMemo') -join "`n"
    $rows = @(Get-IdeListRows $main)
    Set-Content (Join-Path $out "$Case-log.txt") ($log + "`n--- messages`n" + ($rows -join "`n")) -Encoding UTF8
    Stop-Ide $p
    if ($log -notmatch '- Errors: \d+') { Add-Result $Case $false "build did not finish within $BuildSeconds s"; return $null }
    @{ Log = $log; Rows = $rows; Dir = $dir; Errors = [int]([regex]::Match($log, '- Errors: (\d+)').Groups[1].Value) }
}

if (Get-Process devcpp -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq (Resolve-Path $Exe).Path }) {
    throw "Close the running $Exe first."
}

# ---- 1. First run: compiler detection ------------------------------------------------------
$p = Start-Ide @('-c', $cfg)
$main = Wait-IdeReady $p 'detect' -AllowWizard
$sets = @{}
if ($main -ne [IntPtr]::Zero) {
    Stop-Ide $p
    $ini = Get-Content (Join-Path $cfg 'devcpp.ini')
    $in = $false
    foreach ($l in $ini) {
        if ($l -match '^\[CompilerSets\]') { $in = $true; continue }
        if ($l -match '^\[') { $in = $false }
        if ($in -and $l -match '^(\d+)=(.+)$') { $sets[$Matches[2]] = [int]$Matches[1] }
    }
    $names = $sets.Keys -join ', '
    $clang = $sets.Keys | Where-Object { $_ -match '^Clang \d+.* Release$' } | Select-Object -First 1
    $gcc = $sets.Keys | Where-Object { $_ -match '^MinGW GCC 16\..* Release$' } | Select-Object -First 1
    Add-Result 'detect' ([bool]$clang -and [bool]$gcc -and $sets.Count -eq 4) "sets: $names"
    $sec = ($ini -join "`n") -split '\n(?=\[)' | Where-Object { $_ -match "^\[CompilerSets_$($sets[$clang])\]" }
    Add-Result 'detect-clang-exes' ($sec -match 'gcc\.exe=clang\.exe' -and $sec -match 'g\+\+\.exe=clang\+\+\.exe' -and $sec -match 'gdb\.exe=\r?\n') `
        'Clang set uses clang.exe/clang++.exe and has no gdb'
} else { $clang = $null; $gcc = $null }

# The first run picks the Lapis++ Light style (checked by the 'theme' test). Under any VCL style the
# main window has no Win32 menu (the style draws the menu bar), and the tests below send menu commands
# through that menu, so they run with the classic look (Style=0).
$iniFirst = Join-Path $cfg 'devcpp.ini'
$firstRunStyle = [IO.File]::ReadAllLines($iniFirst) | Where-Object { $_ -match '^Style=' } | Select-Object -First 1
[IO.File]::WriteAllLines($iniFirst, [string[]]([IO.File]::ReadAllLines($iniFirst) | ForEach-Object { if ($_ -match '^Style=') { 'Style=0' } else { $_ } }))

# ---- 2. Project builds ----------------------------------------------------------------------
if ('build' -notmatch $Only) { $buildGcc = $null; $buildClang = $null } else { $buildGcc = $gcc; $buildClang = $clang }
if ($buildGcc) {
    $r = Invoke-ProjectBuild 'gcc-build' $sets[$gcc]
    if ($r) { Add-Result 'gcc-build' ($r.Errors -eq 0 -and (Test-Path "$($r.Dir)\LegacyProject.exe")) "errors=$($r.Errors)" }
}
if ($r -and $buildGcc) {
    # compile_commands.json export: one entry per source, full compiler path, accepted by clangd
    $db = Join-Path $r.Dir 'compile_commands.json'
    $ok = $false; $detail = 'compile_commands.json missing'
    if (Test-Path $db) {
        $entries = @(Get-Content $db -Raw | ConvertFrom-Json)
        $files = $entries | ForEach-Object { Split-Path $_.file -Leaf } | Sort-Object
        $driverOk = @($entries | Where-Object { [IO.Path]::IsPathRooted($_.arguments[0]) -and (Test-Path $_.arguments[0]) }).Count -eq $entries.Count
        $ErrorActionPreference = 'Continue'   # clangd logs to stderr
        $check = & "$tc\llvm-mingw\bin\clangd.exe" "--check=$($r.Dir)\main.cpp" "--compile-commands-dir=$($r.Dir)" `
                   "--query-driver=$(($tc -replace '\\', '/'))/**/*.exe" 2>&1 | ForEach-Object { "$_" }
        $ErrorActionPreference = 'Stop'
        $clean = [bool]($check -match 'All checks completed, 0 errors')
        $usedDb = [bool]($check -match 'Loaded compilation database')
        $ok = ($files -join ',') -eq 'geometry.cpp,main.cpp,util.c' -and $driverOk -and $clean -and $usedDb -and $r.Log -match '- Compilation database: '
        $detail = "entries: $($files -join ', '); compiler paths exist: $driverOk; clangd loaded it: $usedDb; clangd 0 errors: $clean"
    }
    Add-Result 'compile-commands' $ok $detail
}
if ($buildClang) {
    # A compilation database from another tool (here: a CMake-style build folder) is never overwritten
    $foreign = "[`n  {`n    ""directory"": ""C:/elsewhere/build"",`n    ""file"": ""C:/elsewhere/main.cpp"",`n    ""command"": ""c++ -c C:/elsewhere/main.cpp""`n  }`n]`n"
    $r = Invoke-ProjectBuild 'clang-build' $sets[$clang] -Prepare { param($d) [IO.File]::WriteAllText((Join-Path $d 'compile_commands.json'), $foreign) }
    if ($r) {
        Add-Result 'clang-build' ($r.Errors -eq 0 -and (Test-Path "$($r.Dir)\LegacyProject.exe") -and $r.Log -match 'clang\+\+\.exe') "errors=$($r.Errors)"
        $kept = [IO.File]::ReadAllText((Join-Path $r.Dir 'compile_commands.json')) -eq $foreign
        Add-Result 'compile-commands-foreign-kept' ($kept -and $r.Log -match 'kept .*compile_commands\.json') "file unchanged: $kept"
    }

    # Clang reports an unsupported -std value as "error: ..." without a file prefix (fixed in fcf2c69)
    $r = Invoke-ProjectBuild 'clang-bad-std' $sets[$clang] '-std=c++99'
    if ($r) {
        $row = $r.Rows | Where-Object { $_ -match "\[Error\] invalid value 'c\+\+99'" }
        # File-less "note: ..." lines must not be filed under a file called "note"
        $badNote = $r.Rows | Where-Object { $_ -match '\\note \|' }
        Add-Result 'clang-bad-std' ($r.Errors -ge 1 -and [bool]$row -and -not $badNote) "errors=$($r.Errors); message row: $([bool]$row); notes misfiled: $(@($badNote).Count)"
    }
}
if ($buildGcc) {
    # make fails with no compiler diagnostic (a recipe exits non-zero; make's own "***" lines are
    # ignored by the output parser). Before 5dfbb20 the IDE reported "Errors: 0" here.
    $mak = "all:`r`n`tcmd /c exit 3`r`n`r`nclean:`r`n`tcmd /c exit 0`r`n"
    $r = Invoke-ProjectBuild 'make-failure' $sets[$gcc] '' $mak
    if ($r) {
        $msg = $r.Rows | Where-Object { $_ -match 'build command failed \(exit code 2\)' }
        Add-Result 'make-failure' ($r.Errors -eq 1 -and [bool]$msg) "errors=$($r.Errors); exit-code message row: $([bool]$msg)"
    }
}

# ---- 2b. Abort ends the whole build process tree ------------------------------------------
Add-Type -TypeDefinition @'
using System; using System.Runtime.InteropServices;
public static class LapisWin {
    [StructLayout(LayoutKind.Sequential)] public struct RECT { public int L, T, R, B; }
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
    [DllImport("user32.dll")] public static extern IntPtr GetParent(IntPtr h);
    [DllImport("user32.dll")] public static extern int GetDlgCtrlID(IntPtr h);
    [DllImport("user32.dll")] public static extern IntPtr SendMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
    // Clicks at client point (x, y) of a window, like a mouse click (for VCL controls without a window)
    public static void ClickAt(IntPtr h, int x, int y) {
        IntPtr lp = (IntPtr)((y << 16) | (x & 0xFFFF));
        SendMessage(h, 0x0200, IntPtr.Zero, lp);           // WM_MOUSEMOVE
        SendMessage(h, 0x0201, (IntPtr)1, lp);             // WM_LBUTTONDOWN
        SendMessage(h, 0x0202, IntPtr.Zero, lp);           // WM_LBUTTONUP
    }
}
'@

# The "Abort compilation" speed button sits above the compile progress bar in the same panel
function Invoke-AbortButton([IntPtr]$Main) {
    $pb = [LapisIde]::Children($Main) | Where-Object { ($_ -split '\|')[1] -eq 'TProgressBar' } | Select-Object -First 1
    if (-not $pb) { return $false }
    $pbH = [IntPtr][long](($pb -split '\|')[0])
    $panel = [LapisWin]::GetParent($pbH)
    $rp = New-Object LapisWin+RECT; $rb = New-Object LapisWin+RECT
    [void][LapisWin]::GetWindowRect($panel, [ref]$rp); [void][LapisWin]::GetWindowRect($pbH, [ref]$rb)
    $x = ($rb.L - $rp.L) + 20
    $y = [int](($rb.T - $rp.T) * 0.45)   # the button spans 4..34 above the bar at 40 (main.dfm, 96 dpi)
    [LapisWin]::ClickAt($panel, $x, $y)
    $true
}

function Get-MarkerPing { @(Get-CimInstance Win32_Process -Filter "Name='PING.EXE' or Name='ping.exe'" | Where-Object { $_.CommandLine -match '-n 61 127\.0\.0\.1' }) }

if ($gcc -and ('abort' -match $Only -or 'build' -match $Only)) {
    # all: a 60 s job below make (make -> ping, or make -> sh -> ping when an MSYS sh is on PATH).
    # No "cmd /c": an MSYS sh would rewrite "/c" as a path. No redirection: sh would create a file "nul".
    $mak = "all:`n`tping -n 61 127.0.0.1`n`nclean:`n`t-ping -n 1 127.0.0.1`n"
    $script:abortInfo = $null
    $r = Invoke-ProjectBuild 'abort' $sets[$gcc] '' $mak -During {
        param($p, $main)
        $t00 = Get-Date
        $deadline = (Get-Date).AddSeconds(30)
        while ((Get-Date) -lt $deadline -and @(Get-MarkerPing).Count -eq 0) { Start-Sleep -Milliseconds 300 }
        $seenAt = Get-Date
        Start-Sleep 3   # the job must still be running: it ends only through abort
        $running = @(Get-MarkerPing).Count
        $script:abortTrace = "ping seen after $([Math]::Round(($seenAt - $t00).TotalSeconds,1)) s; running 3 s later: $running"
        $clicked = Invoke-AbortButton $main
        $t0 = Get-Date
        while (((Get-Date) - $t0).TotalSeconds -lt 10 -and @(Get-MarkerPing).Count -gt 0) { Start-Sleep -Milliseconds 200 }
        $script:abortInfo = @{ Running = $running; Clicked = $clicked; Left = @(Get-MarkerPing).Count; Seconds = [Math]::Round(((Get-Date) - $t0).TotalSeconds, 1) }
    }
    Get-MarkerPing | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
    $a = $script:abortInfo
    if ($r -and $a) {
        Add-Result 'abort' ($a.Running -ge 1 -and $a.Clicked -and $a.Left -eq 0 -and $a.Seconds -lt 10) `
            "$script:abortTrace; job running before abort: $($a.Running -ge 1); still running after abort: $($a.Left) (waited $($a.Seconds) s); build ended: True"
    } elseif ($a) {
        Add-Result 'abort' $false "build did not end after abort; still running: $($a.Left)"
    }
}

# ---- 3. clangd diagnostics while editing ---------------------------------------------------
# Sets Key=Value in [Section] of the test configuration's devcpp.ini (adds the key if missing)
function Set-IniValue([string]$Section, [string]$Key, [string]$Value) {
    $iniPath = Join-Path $cfg 'devcpp.ini'
    $out2 = New-Object Collections.Generic.List[string]
    $in = $false; $done = $false
    foreach ($l in [IO.File]::ReadAllLines($iniPath)) {
        if ($l -match '^\[') {
            if ($in -and -not $done) { $out2.Add("$Key=$Value"); $done = $true }
            $in = ($l -eq "[$Section]")
        }
        if ($in -and $l -match "^$([regex]::Escape($Key))=") { $out2.Add("$Key=$Value"); $done = $true } else { $out2.Add($l) }
    }
    if (-not $done) { if (-not $in) { $out2.Add("[$Section]") }; $out2.Add("$Key=$Value") }
    [IO.File]::WriteAllLines($iniPath, [string[]]$out2)
}

function Set-CurrentCompilerSet([int]$Index) {
    $iniPath = Join-Path $cfg 'devcpp.ini'
    $in = $false
    $lines = foreach ($l in [IO.File]::ReadAllLines($iniPath)) {
        if ($l -match '^\[') { $in = ($l -eq '[CompilerSets]') }
        if ($in -and $l -match '^Current=') { "Current=$Index" } else { $l }
    }
    [IO.File]::WriteAllLines($iniPath, [string[]]$lines)
}

# Red pixels inside the editor control, from an image of the whole IDE window (works when covered)
function Get-EditorRedPixels([IntPtr]$Main, [IntPtr]$Editor, [string]$SaveAs) {
    if (-not ('LapisRect' -as [type])) { Add-Type -TypeDefinition @'
using System; using System.Runtime.InteropServices;
public static class LapisRect {
    [StructLayout(LayoutKind.Sequential)] public struct RECT { public int L, T, R, B; }
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
    [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr h, IntPtr dc, uint f);
}
public static class LapisPixels {
    static bool Red(byte[] b, int stride, int x, int y) {
        int i = y * stride + x * 4;
        return b[i + 2] >= 200 && b[i + 1] <= 60 && b[i] <= 60;
    }
    // BGRA pixels in [x0,x1) x [y0,y1). A wavy underline is an unbroken horizontal run of red
    // within a band 3 pixels high; red text is broken up by spaces and other colours. Returns
    // the longest such run in pixels.
    public static int LongestRedRun(byte[] b, int stride, int x0, int y0, int x1, int y1) {
        int best = 0;
        for (int y = y0 + 2; y < y1; y++) {
            int run = 0;
            for (int x = x0; x < x1; x++) {
                if (Red(b, stride, x, y) || Red(b, stride, x, y - 1) || Red(b, stride, x, y - 2)) { run++; if (run > best) best = run; }
                else run = 0;
            }
        }
        return best;
    }
}
'@ }
    $m = New-Object LapisRect+RECT; $e = New-Object LapisRect+RECT
    [void][LapisRect]::GetWindowRect($Main, [ref]$m); [void][LapisRect]::GetWindowRect($Editor, [ref]$e)
    $bmp = New-Object Drawing.Bitmap ($m.R - $m.L), ($m.B - $m.T)
    $g = [Drawing.Graphics]::FromImage($bmp); $dc = $g.GetHdc()
    [void][LapisRect]::PrintWindow($Main, $dc, 2); $g.ReleaseHdc($dc); $g.Dispose()
    $rect = New-Object Drawing.Rectangle 0, 0, $bmp.Width, $bmp.Height
    $data = $bmp.LockBits($rect, [Drawing.Imaging.ImageLockMode]::ReadOnly, [Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $bytes = New-Object byte[] ($data.Stride * $bmp.Height)
    [Runtime.InteropServices.Marshal]::Copy($data.Scan0, $bytes, 0, $bytes.Length)
    $bmp.UnlockBits($data)
    if ($SaveAs) {
        $crop = $bmp.Clone((New-Object Drawing.Rectangle ([Math]::Max(0, $e.L - $m.L)), ([Math]::Max(0, $e.T - $m.T)),
            ([Math]::Min($bmp.Width, $e.R - $m.L) - [Math]::Max(0, $e.L - $m.L)), ([Math]::Min($bmp.Height, $e.B - $m.T) - [Math]::Max(0, $e.T - $m.T))), $bmp.PixelFormat)
        $crop.Save($SaveAs, [Drawing.Imaging.ImageFormat]::Png); $crop.Dispose()
    }
    $count = [LapisPixels]::LongestRedRun($bytes, $data.Stride, [Math]::Max(0, $e.L - $m.L), [Math]::Max(0, $e.T - $m.T),
        [Math]::Min($bmp.Width, $e.R - $m.L), [Math]::Min($bmp.Height, $e.B - $m.T))
    $bmp.Dispose()
    $count
}

function Wait-StatusText([Diagnostics.Process]$P, [IntPtr]$Main, [string]$Case, [string]$Pattern, [int]$Seconds) {
    $deadline = (Get-Date).AddSeconds($Seconds)
    $t = ''
    while ((Get-Date) -lt $deadline) {
        if (Test-Blocked $P $Case) { return $null }
        $t = Get-IdeStatusText $Main 3
        if ($t -match $Pattern) { return $t }
        Start-Sleep -Milliseconds 500
    }
    "timeout; last status: '$t'"
}

$badSource = "#include <vector>`r`n#include <string>`r`n`r`nint main() {`r`n    std::vector<std::string> names = {""a"", ""b""};`r`n    undeclared_function(names);`r`n    return (int)names.size()`r`n}`r`n"
$goodSource = "#include <vector>`r`n#include <string>`r`n`r`nint main() {`r`n    std::vector<std::string> names = {""a"", ""b""};`r`n    return (int)names.size();`r`n}`r`n"

function Test-Clangd([string]$Case, [int]$SetIndex) {
    Set-CurrentCompilerSet $SetIndex
    $dir = Join-Path $out "work-$Case"
    New-Item -ItemType Directory $dir | Out-Null
    $file = Join-Path $dir 'diag.cpp'
    [IO.File]::WriteAllText($file, $badSource)
    $log = Join-Path $out "$Case-lsp.log"
    $p = Start-Ide @('-c', $cfg, $file) @{ LAPIS_LSP_LOG = $log }
    $main = Wait-IdeReady $p $Case
    if ($main -eq [IntPtr]::Zero) { return }

    # 1. diagnostics for the file as opened
    $st = Wait-StatusText $p $main $Case '^clangd: \d+ errors?' 90
    if ($null -eq $st) { return }
    $editor = Get-IdeEditorWindow $main
    Start-Sleep 1
    $red1 = Get-EditorRedPixels $main $editor (Join-Path $out "$Case-errors.png")
    $errs = if ($st -match '^clangd: (\d+) error') { [int]$Matches[1] } else { 0 }
    $lsp = if (Test-Path $log) { Get-Content $log -Raw } else { '' }
    $headersOk = $lsp -notmatch "file not found"
    Add-Result "$Case-diagnostics" ($errs -eq 2 -and $headersOk -and $lsp -match 'compilationDatabaseChanges') "status: '$st'; system headers found: $headersOk"

    # 2. edit the text (as typing would): the diagnostics must follow
    [LapisIde]::SetText($editor, $goodSource)
    $st2 = Wait-StatusText $p $main $Case '^clangd: no problems' 60
    if ($null -eq $st2) { return }
    Start-Sleep 1
    $red2 = Get-EditorRedPixels $main $editor (Join-Path $out "$Case-fixed.png")
    $lsp = if (Test-Path $log) { Get-Content $log -Raw } else { '' }
    Add-Result "$Case-live-update" ($st2 -eq 'clangd: no problems' -and $lsp -match 'textDocument/didChange') "status after edit: '$st2'"
    # 'undeclared_function' is 19 characters wide; no red text run in either version is that long
    Add-Result "$Case-squiggles" ($red1 -ge 100 -and $red2 -lt 40) "longest red underline run with errors: $red1 px, after fix: $red2 px"

    # 3. closing the IDE stops clangd; nothing is written into the source folder
    $kids = @(Get-CimInstance Win32_Process -Filter "ParentProcessId=$($p.Id)" | Where-Object Name -eq 'clangd.exe')
    [void][LapisIde]::PostMessage($main, 0x0010, [IntPtr]::Zero, [IntPtr]::Zero)
    $deadline = (Get-Date).AddSeconds(20)
    while (-not $p.HasExited -and (Get-Date) -lt $deadline) {
        Start-Sleep -Milliseconds 500
        # The edited file is unsaved: answer the IDE's "save changes?" with No
        foreach ($w in [LapisIde]::TopWindows([uint32]$p.Id)) {
            $f = $w -split '\|', 3
            if ($f[1] -eq 'TMessageForm') {
                $no = [LapisIde]::Children([IntPtr][long]$f[0]) | Where-Object { ($_ -split '\|', 3)[2] -match '^&?No$' } | Select-Object -First 1
                if ($no) { [void][LapisIde]::PostMessage([IntPtr][long](($no -split '\|')[0]), 0x00F5, [IntPtr]::Zero, [IntPtr]::Zero) }
            }
        }
    }
    if (-not $p.HasExited) { Stop-Process -Id $p.Id -Force }
    Start-Sleep 2
    $alive = @($kids | Where-Object { Get-Process -Id $_.ProcessId -ErrorAction SilentlyContinue })
    $alive | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
    $unchanged = [IO.File]::ReadAllText($file) -eq $badSource
    $extra = @(Get-ChildItem $dir -Force | Where-Object Name -ne 'diag.cpp')
    Add-Result "$Case-shutdown" ($kids.Count -eq 1 -and $alive.Count -eq 0 -and $unchanged -and $extra.Count -eq 0) `
        "clangd processes: $($kids.Count), still running after exit: $($alive.Count); file untouched: $unchanged; other files in folder: $($extra.Name -join ',')"
}

# Caret of the active editor from the status bar ("Line: 5 Col: 20 ..."): @(line, col) or $null
function Get-Caret([IntPtr]$Main) {
    $t = Get-IdeStatusText $Main 0
    if ($t -match '(\d+)\D+(\d+)') { @([int]$Matches[1], [int]$Matches[2]) } else { $null }
}

# Maps editor pixels to line/column by clicking (plain clicks only move the caret) and reading the
# status bar. Returns @{X0; W; Y0; H}: column c starts at X0 + (c-2)*W, line l at Y0 + (l-2)*H.
# Needs a first line of at least 10 characters and at least 6 lines.
function Measure-EditorGrid([IntPtr]$Main, [IntPtr]$Editor) {
    $click = { param($x, $y) [LapisWin]::ClickAt($Editor, $x, $y); Start-Sleep -Milliseconds 100; Get-Caret $Main }
    # smallest coordinate in [0, 600) where the caret's line (Index 0) or column (1) reaches Target
    $first = {
        param([int]$Index, [int]$Target, [int]$Fixed)
        $lo = 0; $hi = 600
        while ($lo -lt $hi) {
            $mid = [int][Math]::Floor(($lo + $hi) / 2)
            $c = if ($Index -eq 1) { & $click $mid $Fixed } else { & $click $Fixed $mid }
            if ($c -and $c[$Index] -ge $Target) { $hi = $mid } else { $lo = $mid + 1 }
        }
        $lo
    }
    $x2 = & $first 1 2 3; $x10 = & $first 1 10 3
    $y2 = & $first 0 2 ($x2 + 4); $y6 = & $first 0 6 ($x2 + 4)
    if ($x10 -le $x2 -or $y6 -le $y2 -or $x10 -ge 600 -or $y6 -ge 600) { return $null }
    @{ X0 = $x2; W = ($x10 - $x2) / 8.0; Y0 = $y2; H = ($y6 - $y2) / 4.0 }
}

function Test-ClangdGoto([string]$Case, [int]$SetIndex) {
    Set-CurrentCompilerSet $SetIndex
    $dir = Join-Path $out "work-$Case"
    New-Item -ItemType Directory $dir | Out-Null
    [IO.File]::WriteAllText((Join-Path $dir 'shapes.h'), "#pragma once`r`nstruct Shape {`r`n    int w, h;`r`n    int area() const { return w * h; }`r`n};`r`n")
    $file = Join-Path $dir 'main.cpp'
    [IO.File]::WriteAllText($file, "#include ""shapes.h""`r`n`r`nint main() {`r`n    Shape s{2, 3};`r`n    auto total = s.area();`r`n    return total;`r`n}`r`n")
    $log = Join-Path $out "$Case-lsp.log"
    $p = Start-Ide @('-c', $cfg, $file) @{ LAPIS_LSP_LOG = $log }
    $main = Wait-IdeReady $p $Case
    if ($main -eq [IntPtr]::Zero) { return }
    $st = Wait-StatusText $p $main $Case '^clangd: no problems' 90
    if ($null -eq $st) { return }
    $editor = Get-IdeEditorWindow $main
    $g = Measure-EditorGrid $main $editor
    if (-not $g) { Stop-Ide $p; Add-Result $Case $false 'could not map editor pixels to lines/columns'; return }
    # Ctrl+Click on "area" in line 5 ("    auto total = s.area();", columns 20-23)
    $x = [int]($g.X0 + (21 - 2) * $g.W + $g.W / 2); $y = [int]($g.Y0 + (5 - 2) * $g.H + $g.H / 2)
    $lp = [IntPtr](($y -shl 16) -bor ($x -band 0xFFFF))
    [void][LapisWin]::SendMessage($editor, 0x0200, [IntPtr]8, $lp)     # WM_MOUSEMOVE, Ctrl held
    [void][LapisWin]::SendMessage($editor, 0x0201, [IntPtr]9, $lp)     # WM_LBUTTONDOWN, Ctrl held
    [void][LapisWin]::SendMessage($editor, 0x0202, [IntPtr]8, $lp)     # WM_LBUTTONUP
    $deadline = (Get-Date).AddSeconds(20); $title = ''; $caret = $null
    while ((Get-Date) -lt $deadline) {
        Start-Sleep -Milliseconds 300
        if (Test-Blocked $p $Case) { return }
        $title = (Get-Process -Id $p.Id).MainWindowTitle
        $caret = Get-Caret $main
        if ($title -match 'shapes\.h') { Start-Sleep -Milliseconds 300; $caret = Get-Caret $main; break }
    }
    Stop-Ide $p
    $lsp = if (Test-Path $log) { Get-Content $log -Raw } else { '' }
    $where = if ($caret) { "line $($caret[0]), column $($caret[1])" } else { 'unknown' }
    Add-Result $Case ($title -match 'shapes\.h' -and $caret -and $caret[0] -eq 4 -and $caret[1] -eq 9 -and $lsp -match 'textDocument/definition') `
        "Ctrl+Click on s.area(): active file '$title', caret at $where (expected shapes.h line 4, column 9); asked clangd: $($lsp -match 'textDocument/definition')"
}

# Member completion after "shapes.front()." (a chain the built-in parser cannot resolve): type ".",
# wait for the list, narrow it with "he", accept with Enter; the line must end in ".height".
function Test-ClangdComplete([string]$Case, [int]$SetIndex) {
    Set-CurrentCompilerSet $SetIndex
    $dir = Join-Path $out "work-$Case"
    New-Item -ItemType Directory $dir | Out-Null
    $file = Join-Path $dir 'main.cpp'
    $lines = @('#include <vector>', 'struct Shape { int width; int height; int area() const { return width * height; } };',
        'int main() {', '    std::vector<Shape> shapes(1);', '    int total = 0;', '    total += shapes.front()', '    return total;', '}')
    [IO.File]::WriteAllText($file, ($lines -join "`r`n") + "`r`n")
    $log = Join-Path $out "$Case-lsp.log"
    $p = Start-Ide @('-c', $cfg, $file) @{ LAPIS_LSP_LOG = $log }
    $main = Wait-IdeReady $p $Case
    if ($main -eq [IntPtr]::Zero) { return }
    $st = Wait-StatusText $p $main $Case '^clangd: \d+ errors?' 90   # the missing ";" on line 6
    if ($null -eq $st) { return }
    $editor = Get-IdeEditorWindow $main
    $g = Measure-EditorGrid $main $editor
    if (-not $g) { Stop-Ide $p; Add-Result $Case $false 'could not map editor pixels to lines/columns'; return }
    $col = $lines[5].Length + 1
    [LapisWin]::ClickAt($editor, [int]($g.X0 + ($col - 2) * $g.W + $g.W / 2), [int]($g.Y0 + (6 - 2) * $g.H + $g.H / 2))
    Start-Sleep -Milliseconds 200
    $caret = Get-Caret $main
    if (-not $caret -or $caret[0] -ne 6 -or $caret[1] -ne $col) { Stop-Ide $p; Add-Result $Case $false "caret not at the end of line 6: $($caret -join ',')"; return }
    [void][LapisWin]::SendMessage($editor, 0x0102, [IntPtr][int][char]'.', [IntPtr]1)   # WM_CHAR
    $list = [IntPtr]::Zero; $count = 0
    $deadline = (Get-Date).AddSeconds(20)
    while ((Get-Date) -lt $deadline -and $count -eq 0) {
        Start-Sleep -Milliseconds 200
        if (Test-Blocked $p $Case) { return }
        foreach ($w in [LapisIde]::TopWindows([uint32]$p.Id)) {
            $h = [IntPtr][long]($w -split '\|')[0]
            if ([LapisIde]::Cls($h) -eq 'TCodeComplForm' -and [LapisIde]::IsWindowVisible($h)) {
                foreach ($c in [LapisIde]::Children($h)) {
                    if (($c -split '\|')[1] -eq 'TListBox') { $list = [IntPtr][long]($c -split '\|')[0] }
                }
            }
        }
        if ($list -ne [IntPtr]::Zero) { $count = [int][LapisIde]::SendMessage($list, 0x018B, [IntPtr]::Zero, [IntPtr]::Zero) } # LB_GETCOUNT
    }
    if ($count -eq 0) { Stop-Ide $p; Add-Result $Case $false 'no completion list appeared'; return }
    foreach ($ch in [char[]]"he") { [void][LapisWin]::SendMessage($list, 0x0102, [IntPtr][int]$ch, [IntPtr]1); Start-Sleep -Milliseconds 150 }
    $narrowed = [int][LapisIde]::SendMessage($list, 0x018B, [IntPtr]::Zero, [IntPtr]::Zero)
    [void][LapisWin]::SendMessage($list, 0x0102, [IntPtr]13, [IntPtr]1)
    Start-Sleep -Milliseconds 300
    $text = [LapisIde]::Text($editor)
    Stop-Ide $p
    $line6 = (($text -split "`r?`n") + @('', '', '', '', '', ''))[5]
    $lsp = if (Test-Path $log) { Get-Content $log -Raw } else { '' }
    Add-Result $Case ($line6 -eq '    total += shapes.front().height' -and $lsp -match 'textDocument/completion') `
        "items after '.': $count, after 'he': $narrowed; line 6 now '$line6' (expected '    total += shapes.front().height'); asked clangd: $($lsp -match 'textDocument/completion')"
}

if ('clangd' -match $Only) {
    if ($gcc) { Test-ClangdComplete 'clangd-complete' $sets[$gcc] }
    if ($gcc) { Test-ClangdGoto 'clangd-goto' $sets[$gcc] }
    if ($gcc) { Test-Clangd 'clangd-gcc' $sets[$gcc] }
    if ($clang) { Test-Clangd 'clangd-clang' $sets[$clang] }
}

# ---- 4. CMake projects ----------------------------------------------------------------------
$cmakeFixture = Join-Path $Root 'tests\cmake\project'

# Copies the CMake fixture, opens one of its files with compiler set $SetIndex as the default set,
# runs Execute > Compile. Returns @{Log; Rows; Dir; Errors; BuildDir; StatusBefore; StatusAfter}.
function Invoke-CMakeBuild([string]$Case, [int]$SetIndex, [string]$SetName, [scriptblock]$Prepare, [switch]$Clangd,
    [string]$Fixture = $cmakeFixture, [int]$BuildSeconds = $CaseTimeoutSeconds) {
    Set-CurrentCompilerSet $SetIndex
    $dir = Join-Path $out "work-$Case"
    Copy-Item $Fixture $dir -Recurse
    if ($Prepare) { & $Prepare $dir }
    $lspLog = Join-Path $out "$Case-lsp.log"
    # vcpkg's binary cache in the test output (not %LOCALAPPDATA%), so every run installs from source
    $vcache = Join-Path $Root 'third_party\vcpkg-binary-cache'   # kept between runs (git-ignored)
    New-Item -ItemType Directory -Force $vcache | Out-Null
    $p = Start-Ide @('-c', $cfg, (Join-Path $dir 'src\main.cpp')) @{ LAPIS_LSP_LOG = $lspLog; VCPKG_DEFAULT_BINARY_CACHE = $vcache }
    $main = Wait-IdeReady $p $Case
    if ($main -eq [IntPtr]::Zero) { return $null }
    $before = $null
    if ($Clangd) {
        # before any build there is no CMake database: geometry.h (in include/) cannot be found
        $before = Wait-StatusText $p $main $Case '^clangd: (\d+ errors?|no problems)' 90
        if ($null -eq $before) { return $null }
    }
    Invoke-ExecuteMenu $main 0
    $log = Wait-BuildEnd $p $main $Case $BuildSeconds
    if ($null -eq $log) { return $null }
    $rows = @(Get-IdeListRows $main)
    $after = $null
    if ($Clangd) {
        $after = Wait-StatusText $p $main $Case '^clangd: no problems' 60
        if ($null -eq $after) { return $null }
    }
    Set-Content (Join-Path $out "$Case-log.txt") ($log + "`n--- messages`n" + ($rows -join "`n")) -Encoding UTF8
    Stop-Ide $p
    $buildDir = Join-Path $dir ('build\lapis-' + ($SetName -replace '[^A-Za-z0-9._-]', '-'))
    @{ Log = $log; Rows = $rows; Dir = $dir; BuildDir = $buildDir; StatusBefore = $before; StatusAfter = $after; LspLog = $lspLog
       Errors = [int]([regex]::Match($log, '- Errors: (\d+)').Groups[1].Value) }
}

function Test-CMakeBuild([string]$Case, [string]$SetName) {
    $r = Invoke-CMakeBuild $Case $sets[$SetName] $SetName -Clangd
    if (-not $r) { return }
    $exe = Join-Path $r.BuildDir 'shapes.exe'
    # with the IDE's PATH: Clang-built programs need llvm-mingw's libc++/libunwind DLLs
    $savedPath = $env:PATH; $env:PATH = $toolPath
    try { $runOut = if (Test-Path $exe) { (& $exe) -join ' ' } else { '(no shapes.exe)' } } finally { $env:PATH = $savedPath }
    $gen = [regex]::Match($r.Log, '- Generator: (\S+)').Groups[1].Value
    $top = (Get-ChildItem $r.Dir -Force | Select-Object -ExpandProperty Name | Sort-Object) -join ','
    Add-Result $Case ($r.Errors -eq 0 -and $runOut -eq '3x4 area=12 checksum=102740997' -and $r.Rows.Count -eq 0 -and $top -eq 'build,CMakeLists.txt,include,src') `
        "errors=$($r.Errors); generator=$gen; shapes.exe printed '$runOut'; message rows: $($r.Rows.Count); source folder now: $top"
    $lsp = if (Test-Path $r.LspLog) { Get-Content $r.LspLog -Raw } else { '' }
    Add-Result "$Case-clangd" ($r.StatusBefore -match '^clangd: \d+ error' -and $r.StatusAfter -eq 'clangd: no problems' -and $lsp -match 'build\\\\lapis-') `
        "before the first build: '$($r.StatusBefore)'; after: '$($r.StatusAfter)'; flags taken from the CMake build folder: $($lsp -match 'build\\\\lapis-')"
}

if ('cmake' -match $Only) {
    if ($gcc) { Test-CMakeBuild 'cmake-gcc' $gcc }
    if ($clang) { Test-CMakeBuild 'cmake-clang' $clang }
    if ($gcc) {
        # a compile error is listed with its file and line, and nothing else is listed
        $r = Invoke-CMakeBuild 'cmake-compile-error' $sets[$gcc] $gcc -Prepare {
            param($d) $f = Join-Path $d 'src\main.cpp'; (Get-Content $f) -replace 'geometry::area\(r\)', 'geometry::volume(r)' | Set-Content $f -Encoding Ascii }
        if ($r) {
            $hit = @($r.Rows | Where-Object { $_ -match '^7 \|.*main\.cpp \| \[Error\].*volume' })
            $other = @($r.Rows | Where-Object { $_ -notmatch '\[(Error|Warning|Note|Info)\]|In file included|^\s*\|?\s*from ' })
            Add-Result 'cmake-compile-error' ($r.Errors -ge 1 -and $hit.Count -ge 1 -and $other.Count -eq 0) `
                "errors=$($r.Errors); row for main.cpp line 7: $($hit.Count -ge 1); unrelated rows: $($other.Count)"
        }
        # a CMake configure error points at CMakeLists.txt and its line
        $r = Invoke-CMakeBuild 'cmake-configure-error' $sets[$gcc] $gcc -Prepare {
            param($d) Add-Content (Join-Path $d 'CMakeLists.txt') 'add_executable(broken src/missing.cpp)' -Encoding Ascii }
        if ($r) {
            $line = (Get-Content (Join-Path $cmakeFixture 'CMakeLists.txt')).Count + 1
            $hit = @($r.Rows | Where-Object { $_ -match "^$line \|.*CMakeLists\.txt \| \[Error\] CMake: error in add_executable" })
            Add-Result 'cmake-configure-error' ($r.Errors -ge 1 -and $hit.Count -ge 1) "errors=$($r.Errors); row for CMakeLists.txt line ${line}: $($hit.Count -ge 1)"
        }
    }
}

# ---- 5. vcpkg (manifest mode) in CMake projects ---------------------------------------------
$vcpkgFixture = Join-Path $Root 'tests\vcpkg\project'
$haveVcpkg = Test-Path (Join-Path $Root 'third_party\vcpkg\vcpkg.exe')

# Builds the fmt fixture: vcpkg installs fmt with the set's compiler, the program runs, clangd finds
# fmt's headers, and nothing is written next to the sources except the build folder.
function Test-VcpkgBuild([string]$Case, [string]$SetName) {
    $r = Invoke-CMakeBuild $Case $sets[$SetName] $SetName -Clangd -Fixture $vcpkgFixture -BuildSeconds 900
    if (-not $r) { return }
    $exe = Join-Path $r.BuildDir 'greet.exe'
    $savedPath = $env:PATH; $env:PATH = $toolPath
    try { $runOut = if (Test-Path $exe) { (& $exe) -join ' ' } else { '(no greet.exe)' } } finally { $env:PATH = $savedPath }
    $fmtLib = @(Get-ChildItem (Join-Path $r.BuildDir 'vcpkg_installed') -Recurse -Filter 'libfmt*.a' -ErrorAction SilentlyContinue).Count
    $top = (Get-ChildItem $r.Dir -Force | Select-Object -ExpandProperty Name | Sort-Object) -join ','
    $triplet = [regex]::Match($r.Log, 'triplet (\S+);').Groups[1].Value
    Add-Result $Case ($r.Errors -eq 0 -and $runOut -eq '19 + 23 =   42' -and $fmtLib -ge 1 -and $r.Rows.Count -eq 0 -and
        $top -eq 'build,CMakeLists.txt,src,vcpkg.json' -and $r.StatusAfter -eq 'clangd: no problems') `
        "errors=$($r.Errors); triplet=$triplet; fmt library in the build folder: $fmtLib; greet.exe printed '$runOut'; message rows: $($r.Rows.Count); source folder now: $top; clangd after the build: '$($r.StatusAfter)'"
}

if ('vcpkg' -match $Only) {
    if (-not $haveVcpkg) {
        Add-Result 'vcpkg' $false 'third_party\vcpkg\vcpkg.exe is missing: run scripts\fetch-vcpkg.ps1'
    } else {
        if ($gcc) { Test-VcpkgBuild 'vcpkg-gcc' $gcc }
        if ($clang) { Test-VcpkgBuild 'vcpkg-clang' $clang }
        if ($gcc) {
            # a dependency vcpkg does not know is reported at vcpkg.json, with vcpkg's message
            $r = Invoke-CMakeBuild 'vcpkg-unknown-port' $sets[$gcc] $gcc -Fixture $vcpkgFixture -BuildSeconds 300 -Prepare {
                param($d) $f = Join-Path $d 'vcpkg.json'; (Get-Content $f -Raw) -replace '"fmt"', '"fmt", "lapis-no-such-port"' | Set-Content $f -Encoding Ascii }
            if ($r) {
                $hit = @($r.Rows | Where-Object { $_ -match 'vcpkg\.json \| \[Error\] vcpkg: lapis-no-such-port does not exist' })
                $other = @($r.Rows | Where-Object { $_ -notmatch 'vcpkg\.json \| \[Error\]' })
                Add-Result 'vcpkg-unknown-port' ($r.Errors -ge 1 -and $hit.Count -ge 1 -and $other.Count -eq 0) `
                    "errors=$($r.Errors); row at vcpkg.json naming the port: $($hit.Count -ge 1); other rows: $($other.Count) $($r.Rows -join ' / ')"
            }
        }
    }
}

# ---- 6. Crash recovery ----------------------------------------------------------------------
# Visible message dialogs of the IDE process (MessageDlg shows a Windows task dialog, class #32770)
function Get-IdeDialogs([Diagnostics.Process]$P) {
    @([LapisIde]::TopWindows([uint32]$P.Id) | Where-Object { ($_ -split '\|')[1] -in @('#32770', 'TMessageForm') } |
        ForEach-Object { [IntPtr][long](($_ -split '\|')[0]) })
}
# Clicks a button of a message dialog: by its standard id (6 Yes, 7 No) in a task dialog
# (TDM_CLICK_BUTTON), or by its caption ($Caption) in a VCL message form; $true if sent
function Invoke-DialogButton([IntPtr]$Dialog, [string]$Caption, [int]$Id) {
    if ([LapisIde]::Cls($Dialog) -eq '#32770') {
        [void][LapisIde]::SendMessage($Dialog, 0x0466, [IntPtr]$Id, [IntPtr]::Zero)
        return $true
    }
    foreach ($c in [LapisIde]::Children($Dialog)) {
        $parts = $c -split '\|'
        if ($parts[1] -eq 'TButton' -and $parts[2] -match $Caption) {
            [void][LapisIde]::SendMessage([IntPtr][long]$parts[0], 0x00F5, [IntPtr]::Zero, [IntPtr]::Zero)   # BM_CLICK
            return $true
        }
    }
    $false
}
function Get-EditorTexts([IntPtr]$Main) {
    @([LapisIde]::Children($Main) | Where-Object { ($_ -split '\|')[1] -like 'TSynEdit*' } |
        ForEach-Object { [LapisIde]::Text([IntPtr][long](($_ -split '\|')[0])) })
}
function Send-Chars([IntPtr]$Window, [string]$Text) {
    foreach ($ch in $Text.ToCharArray()) { [void][LapisIde]::SendMessage($Window, 0x0102, [IntPtr][int]$ch, [IntPtr]1); Start-Sleep -Milliseconds 20 }
}

function Test-Recovery {
    $Case = 'recovery'
    Set-IniValue 'Options' 'RecoveryInterval' '1'
    $rec = Join-Path $cfg 'recovery'
    $dir = Join-Path $out "work-$Case"
    New-Item -ItemType Directory $dir | Out-Null
    $file = Join-Path $dir 'kept.cpp'
    $original = "int a = 1;`r`n"
    [IO.File]::WriteAllText($file, $original)
    try {
        # 1. edit a file and a new untitled one, then "crash"
        $p = Start-Ide @('-c', $cfg, $file)
        $main = Wait-IdeReady $p $Case
        if ($main -eq [IntPtr]::Zero) { return }
        $ed1 = Get-IdeEditorWindow $main
        Send-Chars $ed1 '// edited'
        # File > New > Source File: the first item of File's first submenu (menu captions are not readable)
        $newItem = Get-IdeMenuItems $main | Where-Object { $_ -match '^File >  > =\d+$' } | Select-Object -First 1
        [void][LapisIde]::PostMessage($main, 0x0111, [IntPtr][int]($newItem -replace '^.*=', ''), [IntPtr]::Zero)
        Start-Sleep -Milliseconds 800
        if (Test-Blocked $p $Case) { return }
        $ed2 = [LapisIde]::Children($main) | Where-Object { ($_ -split '\|')[1] -like 'TSynEdit*' } |
            ForEach-Object { [IntPtr][long](($_ -split '\|')[0]) } | Where-Object { $_ -ne $ed1 } | Select-Object -First 1
        if (-not $ed2) { Stop-Process -Id $p.Id -Force; Add-Result $Case $false 'no editor for the new file'; return }
        Send-Chars $ed2 'int untitled_x;'
        $copies = @(); $deadline = (Get-Date).AddSeconds(15)
        while ((Get-Date) -lt $deadline) {
            Start-Sleep -Milliseconds 500
            $copies = @(Get-ChildItem $rec -Recurse -Filter '*.txt' -ErrorAction SilentlyContinue)
            if ($copies.Count -ge 2) { Start-Sleep 1; break }
        }
        $copyText = ($copies | ForEach-Object { [IO.File]::ReadAllText($_.FullName) }) -join ' | '
        Stop-Process -Id $p.Id -Force; [void]$p.WaitForExit(5000)
        $diskAfterCrash = [IO.File]::ReadAllText($file)
        if ($copies.Count -lt 2) { Add-Result $Case $false "copies written: $($copies.Count) ($copyText)"; return }

        # 2. restart: the restore question comes, Yes brings both buffers back
        $p = Start-Ide @('-c', $cfg) -KeepRecovery
        $dlg = $null; $deadline = (Get-Date).AddSeconds(60)
        while ((Get-Date) -lt $deadline -and -not $dlg) { Start-Sleep -Milliseconds 500; $dlg = Get-IdeDialogs $p | Select-Object -First 1 }
        if (-not $dlg) { $tw = ([LapisIde]::TopWindows([uint32]$p.Id) -join ' ; '); Stop-Ide $p; Add-Result $Case $false "no restore question after the crash; windows: $tw"; return }
        $clicked = Invoke-DialogButton $dlg '^&?Yes$' 6
        Start-Sleep 2
        $main = Get-IdeMainWindow $p
        $texts = Get-EditorTexts $main
        $restoredFile = @($texts | Where-Object { $_ -match '^// editedint a = 1;' }).Count
        $restoredNew = @($texts | Where-Object { $_ -match 'int untitled_x;' }).Count

        # 3. a normal exit (declining to save) leaves no copies, and the file on disk is untouched
        [void][LapisIde]::PostMessage($main, 0x0010, [IntPtr]::Zero, [IntPtr]::Zero)
        $deadline = (Get-Date).AddSeconds(30)
        while (-not $p.HasExited -and (Get-Date) -lt $deadline) {
            Start-Sleep -Milliseconds 400
            foreach ($d in Get-IdeDialogs $p) { [void](Invoke-DialogButton $d '^&?No$' 7) }
        }
        $exited = $p.HasExited
        if (-not $exited) { Stop-Process -Id $p.Id -Force }
        $left = @(Get-ChildItem $rec -Directory -ErrorAction SilentlyContinue).Count
        $diskEnd = [IO.File]::ReadAllText($file)
        Add-Result $Case ($clicked -and $restoredFile -eq 1 -and $restoredNew -eq 1 -and $exited -and $left -eq 0 -and
            $diskAfterCrash -eq $original -and $diskEnd -eq $original) `
            "copies before the crash: $($copies.Count); restore question answered: $clicked; restored kept.cpp: $restoredFile, untitled: $restoredNew; normal exit: $exited; session folders left: $left; kept.cpp on disk unchanged: $($diskAfterCrash -eq $original -and $diskEnd -eq $original)"
    } finally {
        Set-IniValue 'Options' 'RecoveryInterval' '15'
    }
}

if ('recovery' -match $Only) { Test-Recovery }

# ---- 7. clang-format ------------------------------------------------------------------------
# Sends the menu command at a position: top menu index, then submenu indexes (captions are not readable)
function Invoke-MenuPath([IntPtr]$Main, [int[]]$Path) {
    $m = [LapisIde]::GetMenu($Main)
    for ($i = 0; $i -lt $Path.Count - 1; $i++) { $m = [LapisIde]::GetSubMenu($m, $Path[$i]) }
    $id = [LapisIde]::GetMenuItemID($m, $Path[-1])
    if ($id -eq [uint32]::MaxValue -or $id -eq 0) { throw "No command at menu position $($Path -join ',')" }
    [void][LapisIde]::PostMessage($Main, 0x0111, [IntPtr][int]$id, [IntPtr]::Zero)
}
$menuClangFormatFile = @(7, 1, 0)   # Format > clang-format > Format Current File
$menuFileSave = @(0, 3)             # File > Save

# Opens $File with set $SetIndex, runs $Act (scriptblock taking $main, $editor), returns @{Text; Dialogs; P}
function Invoke-FormatCase([string]$Case, [int]$SetIndex, [string]$File, [scriptblock]$Act) {
    Set-CurrentCompilerSet $SetIndex
    $p = Start-Ide @('-c', $cfg, $File)
    $main = Wait-IdeReady $p $Case
    if ($main -eq [IntPtr]::Zero) { return $null }
    $editor = Get-IdeEditorWindow $main
    & $Act $main $editor
    $dialogs = @(); $deadline = (Get-Date).AddSeconds(8)
    while ((Get-Date) -lt $deadline -and $dialogs.Count -eq 0) { Start-Sleep -Milliseconds 400; $dialogs = @(Get-IdeDialogs $p) }
    foreach ($d in $dialogs) { [void][LapisIde]::SendMessage($d, 0x0466, [IntPtr]1, [IntPtr]::Zero) }   # OK
    Start-Sleep -Milliseconds 500
    $text = [LapisIde]::Text($editor)
    if (Test-Blocked $p $Case) { return $null }
    Stop-Process -Id $p.Id -Force; [void]$p.WaitForExit(5000)
    @{ Text = $text; Dialogs = $dialogs.Count }
}

if ('format' -match $Only) {
    $src = "// caf$([char]0xE9) $([char]0x2014) kept`r`nint main(){int x=1;return x;}`r`n"
    $utf8 = New-Object Text.UTF8Encoding $false
    # 1. a project's .clang-format is used (IndentWidth 8), non-ASCII text survives
    if ($clang) {
        $dir = Join-Path $out 'work-format-project-style'; New-Item -ItemType Directory $dir | Out-Null
        [IO.File]::WriteAllText((Join-Path $dir '.clang-format'), "BasedOnStyle: LLVM`r`nIndentWidth: 8`r`n")
        $f = Join-Path $dir 'main.cpp'; [IO.File]::WriteAllText($f, $src, $utf8)
        $r = Invoke-FormatCase 'format-project-style' $sets[$clang] $f { param($m, $e) Invoke-MenuPath $m $menuClangFormatFile }
        if ($r) {
            $want = "// caf$([char]0xE9) $([char]0x2014) kept`r`nint main() {`r`n        int x = 1;`r`n        return x;`r`n}`r`n"
            Add-Result 'format-project-style' ($r.Text -eq $want -and $r.Dialogs -eq 0 -and [IO.File]::ReadAllText($f, $utf8) -eq $src) `
                "buffer formatted with IndentWidth 8 from .clang-format and the comment intact: $($r.Text -eq $want); dialogs: $($r.Dialogs); file on disk unchanged: $([IO.File]::ReadAllText($f, $utf8) -eq $src); buffer: $(($r.Text -replace "`r`n", '\n'))"
        }
    }
    if ($gcc) {
        # 2. a broken .clang-format: the buffer is left alone and a warning is shown
        $dir = Join-Path $out 'work-format-error-safe'; New-Item -ItemType Directory $dir | Out-Null
        [IO.File]::WriteAllText((Join-Path $dir '.clang-format'), "IndentWidth: [oops`r`n")
        $f = Join-Path $dir 'main.cpp'; [IO.File]::WriteAllText($f, $src, $utf8)
        $r = Invoke-FormatCase 'format-error-safe' $sets[$gcc] $f { param($m, $e) Invoke-MenuPath $m $menuClangFormatFile }
        if ($r) {
            Add-Result 'format-error-safe' ($r.Text -eq $src -and $r.Dialogs -eq 1) `
                "buffer unchanged: $($r.Text -eq $src); warning shown: $($r.Dialogs -eq 1)"
        }
        # 3. format on save, with the configured style (LLVM: indent 2) when there is no .clang-format
        $dir = Join-Path $out 'work-format-on-save'; New-Item -ItemType Directory $dir | Out-Null
        $f = Join-Path $dir 'main.cpp'; [IO.File]::WriteAllText($f, $src, $utf8)
        Set-IniValue 'FormatterClang' 'FormatOnSave' '1'
        try {
            $r = Invoke-FormatCase 'format-on-save' $sets[$gcc] $f { param($m, $e) Send-Chars $e ' '; Start-Sleep -Milliseconds 300; Invoke-MenuPath $m $menuFileSave }
        } finally { Set-IniValue 'FormatterClang' 'FormatOnSave' '0' }
        if ($r) {
            $want = "// caf$([char]0xE9) $([char]0x2014) kept`r`nint main() {`r`n  int x = 1;`r`n  return x;`r`n}`r`n"
            $disk = [IO.File]::ReadAllText($f, $utf8)
            Add-Result 'format-on-save' ($disk -eq $want -and $r.Dialogs -eq 0) `
                "file on disk formatted (LLVM style, indent 2) and UTF-8 intact: $($disk -eq $want); dialogs: $($r.Dialogs); file: $(($disk -replace "`r`n", '\n'))"
        }
    }
}

# ---- 8. Debugger (GDB/MI) ---------------------------------------------------------------------
# Single file, Debug set (-g3), breakpoint on line 7. Debug stops at the start of main (line 5, the
# IDE's temporary breakpoint); Continue stops at the breakpoint; "print x" in the GDB box answers
# 20; the Evaluate box gives x * 3 = 60; a watch on the struct p shows its members a = 1, b = 2;
# Next line moves to line 8 where y = 42; Stop ends gdb and the program.
function Get-PanelWith([IntPtr]$Main, [string]$ButtonCaption) {
    # the TPanel that holds a button with this caption
    foreach ($pn in ([LapisIde]::Children($Main) | Where-Object { ($_ -split '\|')[1] -eq 'TPanel' })) {
        $h = [IntPtr][long](($pn -split '\|')[0])
        if ([LapisIde]::Children($h) | Where-Object { $_ -match ('\|TButton\|' + [regex]::Escape($ButtonCaption) + '$') }) { return $h }
    }
    [IntPtr]::Zero
}
function Get-ChildOf([IntPtr]$Parent, [string]$Class) {
    $c = [LapisIde]::Children($Parent) | Where-Object { ($_ -split '\|')[1] -eq $Class } | Select-Object -First 1
    if ($c) { [IntPtr][long](($c -split '\|')[0]) } else { [IntPtr]::Zero }
}
function Send-ComboLine([IntPtr]$Combo, [string]$Text) {
    $edit = Get-ChildOf $Combo 'Edit'
    [LapisIde]::SetText($edit, $Text)
    [void][LapisIde]::SendMessage($edit, 0x0102, [IntPtr]13, [IntPtr]1)   # WM_CHAR Enter
}
function Wait-Text([scriptblock]$Read, [string]$Pattern, [int]$Seconds = 15) {
    $deadline = (Get-Date).AddSeconds($Seconds); $t = ''
    while ((Get-Date) -lt $deadline) { $t = & $Read; if ($t -match $Pattern) { return $t }; Start-Sleep -Milliseconds 300 }
    "TIMEOUT: $t"
}

function Test-Debug([string]$Case, [string]$SetName, [string]$MustSay = '') {
    Set-CurrentCompilerSet $sets[$SetName]
    $dir = Join-Path $out "work-$Case"; New-Item -ItemType Directory $dir | Out-Null
    $file = Join-Path $dir 'dbg.cpp'
    $lines = @('#include <cstdio>', 'struct P { int a; int b; };', 'int twice(int v) { return v * 2; }', 'int main() {',
        '    P p = {1, 2};', '    int x = 20;', '    int y = twice(x) + p.b;', '    std::printf("%d\n", y);', '    return 0;', '}')
    [IO.File]::WriteAllText($file, ($lines -join "`r`n") + "`r`n")
    $p = Start-Ide @('-c', $cfg, $file)
    $main = Wait-IdeReady $p $Case
    if ($main -eq [IntPtr]::Zero) { return }
    Invoke-ExecuteMenu $main 0
    $log = Wait-BuildEnd $p $main $Case
    if ($null -eq $log) { return }
    $exe = [IO.Path]::ChangeExtension($file, '.exe')
    if (-not (Test-Path $exe)) { Stop-Ide $p; Add-Result $Case $false "no dbg.exe after Compile: $log"; return }
    $editor = Get-IdeEditorWindow $main
    $g = Measure-EditorGrid $main $editor
    if (-not $g) { Stop-Ide $p; Add-Result $Case $false 'could not map editor pixels to lines/columns'; return }
    $clickAt = { param([int]$Line, [double]$Col) [LapisWin]::ClickAt($editor, [int]($g.X0 + ($Col - 2) * $g.W), [int]($g.Y0 + ($Line - 2) * $g.H + $g.H / 2)); Start-Sleep -Milliseconds 200 }
    & $clickAt 7 5
    Invoke-ExecuteMenu $main 18            # Toggle Breakpoint
    Start-Sleep -Milliseconds 300
    & $clickAt 2 5                         # caret away
    Invoke-ExecuteMenu $main 19            # Debug
    $steps = [System.Collections.Generic.List[string]]::new(); $script:dbgOk = $true
    $check = { param([string]$What, [bool]$Cond, [string]$Detail) $steps.Add("${What}: $(if ($Cond) {'ok'} else {"FAILED ($Detail)"})"); if (-not $Cond) { $script:dbgOk = $false } }
    $waitLine = {
        param([int]$Line)
        $deadline = (Get-Date).AddSeconds(40)
        while ((Get-Date) -lt $deadline) {
            Start-Sleep -Milliseconds 400
            if (Test-Blocked $p $Case) { return $null }
            $c = Get-Caret $main
            if ($c -and $c[0] -eq $Line) { return $c }
        }
        Get-Caret $main
    }
    $first = & $waitLine 5
    if ($null -eq $first) { return }
    & $check 'stops at main (line 5)' ($first[0] -eq 5) "caret line $($first[0])"

    $startPanel = Get-PanelWith $main '&Next line'
    $cont = [LapisIde]::Children($startPanel) | Where-Object { $_ -match '\|TButton\|&Continue$' } | Select-Object -First 1
    if ($cont) { [void][LapisIde]::PostMessage([IntPtr][long](($cont -split '\|')[0]), 0x00F5, [IntPtr]::Zero, [IntPtr]::Zero) }
    $caret = & $waitLine 7
    if ($null -eq $caret) { return }
    & $check 'Continue stops at the breakpoint (line 7)' ($caret[0] -eq 7) "caret line $($caret[0])"

    # GDB command box: the combo box of the panel that has a combo box and a memo but no button
    $sendPanel = [LapisIde]::Children($main) | Where-Object { ($_ -split '\|')[1] -eq 'TPanel' } |
        ForEach-Object { [IntPtr][long](($_ -split '\|')[0]) } | Where-Object {
            $k = [LapisIde]::Children($_) | ForEach-Object { ($_ -split '\|')[1] }
            ($k -contains 'TComboBox') -and ($k -contains 'TMemo') -and -not ($k -contains 'TButton') } | Select-Object -First 1
    $gdbCombo = Get-ChildOf $sendPanel 'TComboBox'
    $debugMemo = { (Get-IdeControlTexts $main 'TMemo') -join "`n" }
    Send-ComboLine $gdbCombo 'print x'
    $t = Wait-Text $debugMemo '\$\d+ = 20'
    & $check 'GDB box: print x = 20' ($t -notmatch '^TIMEOUT') 'no "$N = 20" in the debug output'

    $evalCombo = Get-ChildOf $startPanel 'TComboBox'
    $evalMemo = Get-ChildOf $startPanel 'TMemo'
    Send-ComboLine $evalCombo 'x * 3'
    $t = Wait-Text { [LapisIde]::Text($evalMemo) } '^60$'
    & $check 'Evaluate x * 3 = 60' ($t -notmatch '^TIMEOUT') $t

    # watch: caret on "p" (line 5, column 7), Add watch, OK in the input dialog
    & $clickAt 5 7.2
    $addWatch = [LapisIde]::Children($startPanel) | Where-Object { $_ -match '\|TButton\|&Add watch$' } | Select-Object -First 1
    [void][LapisIde]::PostMessage([IntPtr][long](($addWatch -split '\|')[0]), 0x00F5, [IntPtr]::Zero, [IntPtr]::Zero)
    $dlg = $null; $deadline = (Get-Date).AddSeconds(10)
    while ((Get-Date) -lt $deadline -and -not $dlg) {
        Start-Sleep -Milliseconds 300
        $dlg = [LapisIde]::TopWindows([uint32]$p.Id) | Where-Object { [LapisIde]::IsWindowVisible([IntPtr][long](($_ -split '\|')[0])) -and ($_ -split '\|')[1] -notin @('TMainForm', 'TApplication') -and ([LapisIde]::Children([IntPtr][long](($_ -split '\|')[0])) -match '\|TButton\|OK$') } | Select-Object -First 1
    }
    $watchText = 'no input dialog'
    if ($dlg) {
        $dh = [IntPtr][long](($dlg -split '\|')[0])
        $okBtn = [LapisIde]::Children($dh) | Where-Object { $_ -match '\|TButton\|OK$' } | Select-Object -First 1
        [void][LapisIde]::PostMessage([IntPtr][long](($okBtn -split '\|')[0]), 0x00F5, [IntPtr]::Zero, [IntPtr]::Zero)
        $tree = [LapisIde]::Children($main) | Where-Object { ($_ -split '\|')[1] -eq 'TTreeView' } |
            ForEach-Object { [IntPtr][long](($_ -split '\|')[0]) } | Where-Object { [LapisIde]::IsWindowVisible($_) } | Select-Object -First 1
        $watchText = Wait-Text { ([LapisIde]::TreeViewItems($tree)) -join ' | ' } 'p = \{\.\.\.\} \|\s+a = 1 \|\s+b = 2'
    }
    & $check 'watch p = {a = 1, b = 2}' ($watchText -notmatch '^TIMEOUT|^no input') $watchText

    $next = [LapisIde]::Children($startPanel) | Where-Object { $_ -match '\|TButton\|&Next line$' } | Select-Object -First 1
    [void][LapisIde]::PostMessage([IntPtr][long](($next -split '\|')[0]), 0x00F5, [IntPtr]::Zero, [IntPtr]::Zero)
    $caret = & $waitLine 8
    if ($null -eq $caret) { return }
    & $check 'Next line moves to line 8' ($caret[0] -eq 8) "caret line $($caret[0])"
    Send-ComboLine $evalCombo 'y'
    $t = Wait-Text { [LapisIde]::Text($evalMemo) } '^42$'
    & $check 'Evaluate y = 42' ($t -notmatch '^TIMEOUT') $t

    # CPU window: registers, disassembly of main and the backtrace come from GDB
    $cpuBtn = [LapisIde]::Children($startPanel) | Where-Object { $_ -match '\|TButton\|&View CPU window$' } | Select-Object -First 1
    [void][LapisIde]::PostMessage([IntPtr][long](($cpuBtn -split '\|')[0]), 0x00F5, [IntPtr]::Zero, [IntPtr]::Zero)
    $cpu = [IntPtr]::Zero; $regs = @(); $trace = @(); $asm = ''; $deadline = (Get-Date).AddSeconds(15)
    while ((Get-Date) -lt $deadline) {
        Start-Sleep -Milliseconds 500
        $w = [LapisIde]::TopWindows([uint32]$p.Id) | Where-Object { ($_ -split '\|')[1] -eq 'TCPUForm' } | Select-Object -First 1
        if (-not $w) { continue }
        $cpu = [IntPtr][long](($w -split '\|')[0])
        $lvs = [LapisIde]::Children($cpu) | Where-Object { ($_ -split '\|')[1] -eq 'TListView' } | ForEach-Object { [IntPtr][long](($_ -split '\|')[0]) }
        $all = foreach ($lv in $lvs) { ,@([LapisIde]::ListViewRows($lv, 3)) }
        $regs = @($all | Where-Object { $_ -match '^RIP \|' }); $trace = @($all | Where-Object { $_ -match '^main \|' })
        $asm = (Get-IdeControlTexts $cpu 'TSynEdit') -join "`n"
        if ($regs.Count -and $trace.Count -and $asm -match '=>') { break }
    }
    & $check 'CPU window: registers, disassembly, backtrace' ($regs.Count -gt 0 -and $trace.Count -gt 0 -and $asm -match '=>') "RIP row: $($regs.Count), main frame: $($trace.Count), current instruction marked: $($asm -match '=>')"
    if ($cpu -ne [IntPtr]::Zero) { [void][LapisIde]::PostMessage($cpu, 0x0010, [IntPtr]::Zero, [IntPtr]::Zero); Start-Sleep -Milliseconds 500 }   # WM_CLOSE

    $debugOut = & $debugMemo
    Invoke-ExecuteMenu $main 21            # Stop Execution
    Start-Sleep 2
    $gdbLeft = @(Get-CimInstance Win32_Process -Filter "Name='gdb.exe'" | Where-Object { $_.ParentProcessId -eq $p.Id }).Count
    $dbgLeft = @(Get-Process -Name 'dbg' -ErrorAction SilentlyContinue).Count
    & $check 'Stop leaves no gdb or program' ($gdbLeft -eq 0 -and $dbgLeft -eq 0) "gdb $gdbLeft, dbg.exe $dbgLeft"
    if ($MustSay) { & $check 'names the borrowed gdb' ($debugOut -match $MustSay) 'note missing' }
    Set-Content (Join-Path $out "$Case-output.txt") $debugOut -Encoding UTF8
    if (Test-Blocked $p $Case) { return }
    Stop-Ide $p
    Add-Result $Case $script:dbgOk (($steps -join '; ') + " (debug output in $Case-output.txt)")
}

if ('debug' -match $Only) {
    $gccDebug = $sets.Keys | Where-Object { $_ -match '^MinGW GCC 16\..* Debug$' } | Select-Object -First 1
    if ($gccDebug) { Test-Debug 'debug-gcc' $gccDebug }
    # llvm-mingw has no gdb: the Clang set borrows the GCC set's gdb, which debugs Clang's DWARF output
    $clangDebug = $sets.Keys | Where-Object { $_ -match '^Clang \d+.* Debug$' } | Select-Object -First 1
    if ($clangDebug) { Test-Debug 'debug-clang' $clangDebug 'has no gdb\.exe; using .*winlibs-gcc.*gdb\.exe' }
}

# ---- 9. Identity -----------------------------------------------------------------------------
if ('identity' -match $Only) {
    # the window says Lapis++ and its version; settings stay in the given config folder (devcpp.ini)
    $p = Start-Ide @('-c', $cfg)
    $main = Wait-IdeReady $p 'identity'
    if ($main -ne [IntPtr]::Zero) {
        $title = [LapisIde]::Title($main)
        Stop-Ide $p
        Add-Result 'identity' ($title -match '^Lapis\+\+ \d+\.\d+\.\d+$' -and (Test-Path (Join-Path $cfg 'devcpp.ini'))) "window title: '$title'"
    }
}

# ---- 10. Git tab -----------------------------------------------------------------------------
# A throwaway repository: one commit, then a.cpp changed, b.txt changed, new.txt untracked. The Git
# tab must list them; Stage, Unstage, Diff, Discard (No keeps the change, Yes restores the file) and
# Commit are pressed like a user would and checked against git itself.
function Get-GitControl([IntPtr]$Main, [string]$Class) {
    $c = [LapisIde]::Children($Main) | Where-Object { ($_ -split '\|')[1] -eq $Class } | Select-Object -First 1
    if ($c) { [IntPtr][long](($c -split '\|')[0]) } else { [IntPtr]::Zero }
}
function Get-GitButton([IntPtr]$Main, [string]$Caption) {
    $c = [LapisIde]::Children($Main) | Where-Object { $_ -match ('\|TButton\|' + [regex]::Escape($Caption) + '$') } | Select-Object -First 1
    if ($c) { [IntPtr][long](($c -split '\|')[0]) } else { [IntPtr]::Zero }
}
function Wait-GitSummary([IntPtr]$Main, [string]$Pattern, [int]$Seconds = 20) {
    $deadline = (Get-Date).AddSeconds($Seconds); $t = ''
    while ((Get-Date) -lt $deadline) {
        $t = [LapisIde]::Text((Get-GitControl $Main 'TGitSummary'))
        if ($t -match $Pattern) { return $t }
        Start-Sleep -Milliseconds 300
    }
    "TIMEOUT: $t"
}
function Select-GitRows([IntPtr]$Main, [string[]]$Files) {
    $lv = Get-GitControl $Main 'TGitFileList'
    $rows = [LapisIde]::ListViewRows($lv, 2)
    $idx = @(for ($i = 0; $i -lt $rows.Count; $i++) { if ($Files -contains ($rows[$i] -split ' \| ')[1]) { $i } })
    [LapisIde]::SelectListViewRows($lv, [int[]]$idx)
    Start-Sleep -Milliseconds 200
}
function Invoke-GitButton([IntPtr]$Main, [string]$Caption) {
    [void][LapisIde]::PostMessage((Get-GitButton $Main $Caption), 0x00F5, [IntPtr]::Zero, [IntPtr]::Zero)  # BM_CLICK
}

if ('git' -match $Only -and (Get-Command git -ErrorAction SilentlyContinue)) {
    $repo = Join-Path $out 'work-git'; New-Item -ItemType Directory $repo | Out-Null
    $g = { $ErrorActionPreference = 'Continue'; & git -C $repo @args 2>$null }
    & $g init -q -b main | Out-Null
    & $g config user.name 'Lapis Test' | Out-Null
    & $g config user.email 'test@example.invalid' | Out-Null
    & $g config commit.gpgsign false | Out-Null
    & $g config core.autocrlf false | Out-Null
    [IO.File]::WriteAllText((Join-Path $repo 'a.cpp'), "int main() {`n    return 0;`n}`n")
    [IO.File]::WriteAllText((Join-Path $repo 'b.txt'), "original`n")
    & $g add -A | Out-Null
    & $g commit -q -m initial | Out-Null
    [IO.File]::WriteAllText((Join-Path $repo 'a.cpp'), "int main() {`n    return 42;`n}`n")
    [IO.File]::WriteAllText((Join-Path $repo 'b.txt'), "changed`n")
    [IO.File]::WriteAllText((Join-Path $repo 'new.txt'), "new`n")

    $p = Start-Ide @('-c', $cfg, (Join-Path $repo 'a.cpp'))
    $main = Wait-IdeReady $p 'git'
    if ($main -ne [IntPtr]::Zero) {
        $steps = [System.Collections.Generic.List[string]]::new(); $ok = $true
        $check = { param([string]$What, [bool]$Cond, [string]$Detail) $steps.Add("${What}: $(if ($Cond) {'ok'} else {"FAILED ($Detail)"})"); if (-not $Cond) { $script:gitOk = $false } }
        $script:gitOk = $true
        # the left page control is the one with 4 tabs (Project, Classes, Debug, Git)
        $left = [LapisIde]::Children($main) | Where-Object { ($_ -split '\|')[1] -eq 'TPageControl' } |
            ForEach-Object { [IntPtr][long](($_ -split '\|')[0]) } |
            Where-Object { [int][LapisIde]::SendMessage($_, 0x1304, [IntPtr]::Zero, [IntPtr]::Zero) -eq 4 } | Select-Object -First 1
        & $check 'left panel has a 4th tab' ([bool]$left) 'no page control with 4 tabs'
        if ($left) { [void][LapisIde]::SendMessage($left, 0x1330, [IntPtr]3, [IntPtr]::Zero) }   # TCM_SETCURFOCUS: like a click
        $t = Wait-GitSummary $main '0 staged, 2 changed, 1 untracked'
        & $check 'status' ($t -match 'Branch: main' -and $t -notmatch 'TIMEOUT') $t
        $rows = [LapisIde]::ListViewRows((Get-GitControl $main 'TGitFileList'), 2) -join '; '
        & $check 'rows' ($rows -eq '-M | a.cpp; -M | b.txt; ?? | new.txt') $rows

        Select-GitRows $main @('a.cpp', 'new.txt'); Invoke-GitButton $main 'Stage'
        $t = Wait-GitSummary $main '2 staged, 1 changed, 0 untracked'
        & $check 'stage' ($t -notmatch 'TIMEOUT' -and ((& $g diff --cached --name-only) -join ',') -eq 'a.cpp,new.txt') $t

        Select-GitRows $main @('new.txt'); Invoke-GitButton $main 'Unstage'
        $t = Wait-GitSummary $main '1 staged, 1 changed, 1 untracked'
        & $check 'unstage' ($t -notmatch 'TIMEOUT') $t
        Select-GitRows $main @('new.txt'); Invoke-GitButton $main 'Stage'
        [void](Wait-GitSummary $main '2 staged, 1 changed, 0 untracked')

        Select-GitRows $main @('a.cpp'); Invoke-GitButton $main 'Diff'
        # the diff window: its list holds the diff lines (LB_GETTEXT)
        $dw = Wait-TopWindow $p 'TGitDiffForm'
        $diff = ''
        if ($dw -ne [IntPtr]::Zero) {
            $dl = Get-Kid $dw '\|TGitDiffList\|'
            $n = [int][LapisIde]::SendMessage($dl, 0x018B, [IntPtr]::Zero, [IntPtr]::Zero)
            $diff = (0..([Math]::Max($n, 1) - 1) | ForEach-Object {
                $len = [int][LapisIde]::SendMessage($dl, 0x018A, [IntPtr]$_, [IntPtr]::Zero)
                $sb = New-Object Text.StringBuilder ([Math]::Max($len, 0) + 2)
                if ($len -ge 0) { [void][LapisIde]::SendMessage($dl, 0x0189, [IntPtr]$_, $sb) }
                $sb.ToString() }) -join "`n"
            [void][LapisIde]::PostMessage($dw, 0x0010, [IntPtr]::Zero, [IntPtr]::Zero); Start-Sleep -Milliseconds 500
        }
        & $check 'diff' ($diff -match '\+\s*return 42;' -and $diff -match '-\s*return 0;') ($diff -replace '\s+', ' ')

        foreach ($answer in @(@{ Id = 7; Want = "changed`n"; Name = 'discard No' }, @{ Id = 6; Want = "original`n"; Name = 'discard Yes' })) {
            Select-GitRows $main @('b.txt'); Invoke-GitButton $main 'Discard...'
            $dlg = $null; $deadline = (Get-Date).AddSeconds(10)
            while ((Get-Date) -lt $deadline -and -not $dlg) { Start-Sleep -Milliseconds 300; $dlg = Get-IdeDialogs $p | Select-Object -First 1 }
            & $check "$($answer.Name): asks first" ([bool]$dlg) 'no confirmation dialog'
            if ($dlg) { [void](Invoke-DialogButton $dlg '' $answer.Id) }
            Start-Sleep 2
            $now = [IO.File]::ReadAllText((Join-Path $repo 'b.txt'))
            & $check "$($answer.Name): b.txt" ($now -eq $answer.Want) "b.txt is '$($now.Trim())'"
        }

        [LapisIde]::SetText((Get-GitControl $main 'TGitMessage'), "Second commit from Lapis`r`n`r`nBody line")
        Invoke-GitButton $main 'Commit'
        $t = Wait-GitSummary $main '0 staged, 0 changed, 0 untracked'
        $subject = (& $g log -1 --format=%s) -join ''
        $files = (& $g show --name-only --format= HEAD) -join ','
        & $check 'commit' ($t -notmatch 'TIMEOUT' -and $subject -eq 'Second commit from Lapis' -and $files -eq 'a.cpp,new.txt') "$t; subject '$subject'; files $files"
        $msgLeft = [LapisIde]::Text((Get-GitControl $main 'TGitMessage'))
        & $check 'message box cleared' ($msgLeft -eq '') $msgLeft

        # picture of the window for a person to look at (not checked)
        if (-not ('LapisShot' -as [type])) {
            Add-Type -AssemblyName System.Drawing
            Add-Type @'
using System; using System.Runtime.InteropServices;
public static class LapisShot {
    [StructLayout(LayoutKind.Sequential)] public struct RECT { public int L, T, R, B; }
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
    [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr h, IntPtr dc, uint flags);
    [DllImport("user32.dll")] public static extern IntPtr SetThreadDpiAwarenessContext(IntPtr ctx);
}
'@
        }
        Select-GitRows $main @('a.cpp'); Start-Sleep -Milliseconds 300
        [void][LapisShot]::SetThreadDpiAwarenessContext([IntPtr](-4))   # per-monitor v2: real pixel sizes
        $r = New-Object LapisShot+RECT; [void][LapisShot]::GetWindowRect($main, [ref]$r)
        $bmp = New-Object Drawing.Bitmap ([Math]::Max(1, $r.R - $r.L)), ([Math]::Max(1, $r.B - $r.T))
        $gr = [Drawing.Graphics]::FromImage($bmp); $dc = $gr.GetHdc()
        [void][LapisShot]::PrintWindow($main, $dc, 2); $gr.ReleaseHdc($dc); $gr.Dispose()
        $bmp.Save((Join-Path $out 'git-tab.png'), [Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose()

        if (Test-Blocked $p 'git') { } else {
            Stop-Ide $p
            Add-Result 'git' $script:gitOk ($steps -join '; ')
        }
    }
}

# ---- 10b. Git tab: history and branches ------------------------------------------------------
# A repository with branches main, merged-old (merged), unmerged (one commit of its own that changes
# notes.txt). History lists the commits; Branches > New... makes and switches to topic/x; Branches
# switches (and git's refusal when a local change would be overwritten keeps everything), deletes a
# merged branch after Yes, and leaves an unmerged one and the current one alone.
function Open-GitBranches([Diagnostics.Process]$P, [IntPtr]$Main) {
    Invoke-GitButton $Main 'Branches'
    $deadline = (Get-Date).AddSeconds(15)
    while ((Get-Date) -lt $deadline) {
        Start-Sleep -Milliseconds 300
        $w = [LapisIde]::TopWindows([uint32]$P.Id) | Where-Object { ($_ -split '\|')[1] -eq 'TGitBranchForm' } | Select-Object -First 1
        if ($w) {
            $d = [IntPtr][long](($w -split '\|')[0])
            $l = [LapisIde]::Children($d) | Where-Object { ($_ -split '\|')[1] -eq 'TGitBranchList' } | Select-Object -First 1
            return @{ Dlg = $d; List = [IntPtr][long](($l -split '\|')[0]) }
        }
    }
    $null
}
function Invoke-BranchAction($B, [int]$Index, [string]$Button) {
    [void][LapisIde]::SendMessage($B.List, 0x0186, [IntPtr]$Index, [IntPtr]::Zero)   # LB_SETCURSEL
    $btn = [LapisIde]::Children($B.Dlg) | Where-Object { $_ -match ('\|TButton\|' + [regex]::Escape($Button) + '$') } | Select-Object -First 1
    [void][LapisIde]::PostMessage([IntPtr][long](($btn -split '\|')[0]), 0x00F5, [IntPtr]::Zero, [IntPtr]::Zero)
}
function Wait-GitOutput([IntPtr]$Main, [string]$Pattern, [int]$Seconds = 15) {
    $deadline = (Get-Date).AddSeconds($Seconds); $t = ''
    while ((Get-Date) -lt $deadline) {
        $t = [LapisIde]::Text((Get-GitControl $Main 'TGitOutput'))
        if ($t -match $Pattern) { return $t }
        Start-Sleep -Milliseconds 300
    }
    "TIMEOUT: $t"
}

if ('gitbranch' -match $Only -and (Get-Command git -ErrorAction SilentlyContinue)) {
    $repo = Join-Path $out 'work-gitbranch'; New-Item -ItemType Directory $repo | Out-Null
    $g = { $ErrorActionPreference = 'Continue'; & git -C $repo @args 2>$null }
    & $g init -q -b main | Out-Null
    & $g config user.name 'Lapis Test' | Out-Null
    & $g config user.email 'test@example.invalid' | Out-Null
    & $g config commit.gpgsign false | Out-Null
    & $g config core.autocrlf false | Out-Null
    [IO.File]::WriteAllText((Join-Path $repo 'a.cpp'), "int main() { return 0; }`n")
    [IO.File]::WriteAllText((Join-Path $repo 'notes.txt'), "first`n")
    & $g add -A | Out-Null; & $g commit -q -m 'first commit' | Out-Null
    & $g branch merged-old | Out-Null
    & $g switch -q -c unmerged | Out-Null
    [IO.File]::WriteAllText((Join-Path $repo 'notes.txt'), "unmerged change`n")
    & $g commit -q -am 'unmerged work' | Out-Null
    & $g switch -q main | Out-Null
    [IO.File]::WriteAllText((Join-Path $repo 'notes.txt'), "first`nsecond`n")
    & $g commit -q -am 'second commit' | Out-Null
    [IO.File]::WriteAllText((Join-Path $repo 'notes.txt'), "first`nsecond`nlocal edit`n")   # not committed

    $p = Start-Ide @('-c', $cfg, (Join-Path $repo 'a.cpp'))
    $main = Wait-IdeReady $p 'gitbranch'
    if ($main -ne [IntPtr]::Zero) { try {
        $steps = [System.Collections.Generic.List[string]]::new(); $script:gbOk = $true
        $check = { param([string]$What, [bool]$Cond, [string]$Detail) $steps.Add("${What}: $(if ($Cond) {'ok'} else {"FAILED ($Detail)"})"); if (-not $Cond) { $script:gbOk = $false } }
        $head = { ((& $g rev-parse --abbrev-ref HEAD) -join '').Trim() }
        $left = [LapisIde]::Children($main) | Where-Object { ($_ -split '\|')[1] -eq 'TPageControl' } |
            ForEach-Object { [IntPtr][long](($_ -split '\|')[0]) } |
            Where-Object { [int][LapisIde]::SendMessage($_, 0x1304, [IntPtr]::Zero, [IntPtr]::Zero) -eq 4 } | Select-Object -First 1
        if ($left) { [void][LapisIde]::SendMessage($left, 0x1330, [IntPtr]3, [IntPtr]::Zero) }
        $t = Wait-GitSummary $main 'Branch: main\r?\n0 staged, 1 changed'
        & $check 'status on main' ($t -notmatch 'TIMEOUT') $t

        Invoke-GitButton $main 'History'
        $h = Wait-GitOutput $main 'History of main'
        $subjects = @(([regex]::Matches($h, '(?m)^[0-9a-f]{7,} \d{4}-\d\d-\d\d Lapis Test: (.+?)\r?$')) | ForEach-Object { $_.Groups[1].Value })
        & $check 'history of the branch' (($subjects -join ',') -eq 'second commit,first commit') ($h -replace '\s+', ' ')

        Select-GitRows $main @('notes.txt'); Invoke-GitButton $main 'History'
        $h = Wait-GitOutput $main 'History of notes\.txt'
        $n = ([regex]::Matches($h, '(?m)^[0-9a-f]{7,} ')).Count
        & $check 'history of notes.txt' ($n -eq 2) ($h -replace '\s+', ' ')

        # Branches > New...: the input dialog, name topic/x, OK
        $b = Open-GitBranches $p $main
        if ($b) { Invoke-BranchAction $b 0 'New...' }
        $dlg = $null; $deadline = (Get-Date).AddSeconds(10)
        while ((Get-Date) -lt $deadline -and -not $dlg) {
            Start-Sleep -Milliseconds 300
            $dlg = [LapisIde]::TopWindows([uint32]$p.Id) | Where-Object { [LapisIde]::IsWindowVisible([IntPtr][long](($_ -split '\|')[0])) -and ($_ -split '\|')[1] -notin @('TMainForm', 'TApplication') -and ([LapisIde]::Children([IntPtr][long](($_ -split '\|')[0])) -match '\|TButton\|OK$') } | Select-Object -First 1
        }
        if ($dlg) {
            $dh = [IntPtr][long](($dlg -split '\|')[0])
            $ed = [LapisIde]::Children($dh) | Where-Object { ($_ -split '\|')[1] -eq 'TEdit' } | Select-Object -First 1
            [LapisIde]::SetText([IntPtr][long](($ed -split '\|')[0]), 'topic/x')
            $okBtn = [LapisIde]::Children($dh) | Where-Object { $_ -match '\|TButton\|OK$' } | Select-Object -First 1
            [void][LapisIde]::PostMessage([IntPtr][long](($okBtn -split '\|')[0]), 0x00F5, [IntPtr]::Zero, [IntPtr]::Zero)
        }
        $t = Wait-GitSummary $main 'Branch: topic/x'
        & $check 'new branch topic/x is current' ($t -notmatch 'TIMEOUT' -and (& $head) -eq 'topic/x') "$t; HEAD $(& $head)"

        # Branches...: main, merged-old, topic/x (current), unmerged
        $b = Open-GitBranches $p $main
        $count = if ($b) { [int][LapisIde]::SendMessage($b.List, 0x018B, [IntPtr]::Zero, [IntPtr]::Zero) } else { -1 }
        $cur = if ($b) { [int][LapisIde]::SendMessage($b.List, 0x0188, [IntPtr]::Zero, [IntPtr]::Zero) } else { -1 }
        & $check 'branch list: 4, current selected' ($count -eq 4 -and $cur -eq 2) "count $count, selected $cur"
        if ($b) { Invoke-BranchAction $b 3 'Switch' }
        $o = Wait-GitOutput $main 'Switch to unmerged'
        $notes = [IO.File]::ReadAllText((Join-Path $repo 'notes.txt'))
        & $check 'switch refused by git keeps the local edit' ($o -match 'failed' -and (& $head) -eq 'topic/x' -and $notes -match 'local edit') "$($o -replace '\s+', ' '); HEAD $(& $head)"

        $b = Open-GitBranches $p $main
        if ($b) { Invoke-BranchAction $b 0 'Switch' }
        $t = Wait-GitSummary $main 'Branch: main\r?\n0 staged, 1 changed'
        $notes = [IO.File]::ReadAllText((Join-Path $repo 'notes.txt'))
        & $check 'switch to main carries the local edit' ($t -notmatch 'TIMEOUT' -and (& $head) -eq 'main' -and $notes -match 'local edit') "$t; HEAD $(& $head)"

        foreach ($case in @(@{ Index = 1; Name = 'merged-old'; Gone = $true }, @{ Index = 2; Name = 'unmerged'; Gone = $false })) {
            $b = Open-GitBranches $p $main
            # after merged-old is deleted the list is main, topic/x, unmerged
            if ($b) { Invoke-BranchAction $b $case.Index 'Delete...' }
            $dlg = $null; $deadline = (Get-Date).AddSeconds(10)
            while ((Get-Date) -lt $deadline -and -not $dlg) { Start-Sleep -Milliseconds 300; $dlg = Get-IdeDialogs $p | Select-Object -First 1 }
            & $check "delete $($case.Name): asks first" ([bool]$dlg) 'no confirmation'
            if ($dlg) { [void](Invoke-DialogButton $dlg '&?Yes' 6) }
            $o = Wait-GitOutput $main "Delete branch $($case.Name)"
            $exists = [bool]((& $g branch --list $case.Name) -join '')
            if ($case.Gone) { & $check 'delete merged-old' (-not $exists -and $o -notmatch 'failed') ($o -replace '\s+', ' ') }
            else { & $check 'delete unmerged is refused by git' ($exists -and $o -match 'failed') ($o -replace '\s+', ' ') }
        }
        $b = Open-GitBranches $p $main
        if ($b) { Invoke-BranchAction $b 0 'Delete...' }
        $o = Wait-GitOutput $main 'is the current branch'
        & $check 'current branch is not deleted' ($o -notmatch 'TIMEOUT' -and ((& $g branch --list main) -join '') -ne '' -and -not (Get-IdeDialogs $p)) ($o -replace '\s+', ' ')

        if (-not (Test-Blocked $p 'gitbranch')) {
            Stop-Ide $p
            Add-Result 'gitbranch' $script:gbOk ($steps -join '; ')
        }
    } catch {
        Add-Result 'gitbranch' $false ("test error: $_; " + ($steps -join '; '))
    } finally { if (-not $p.HasExited) { Stop-Ide $p } } }
}

# ---- 11. Find in files: folder, in the background -----------------------------------------------
# A folder of 3000 source files (200 lines each) with matches in nested folders, a UTF-8 file, and
# decoys that must be skipped: a .git folder, a binary file, a file outside the masks. The search
# must return exactly the expected rows, keep the IDE responsive while it runs, honour Match case,
# and open a result with Enter.
if (-not ('LapisPing' -as [type])) {
    Add-Type @'
using System; using System.Runtime.InteropServices;
public static class LapisPing {
    [DllImport("user32.dll")] static extern IntPtr SendMessageTimeout(IntPtr h, uint m, IntPtr w, IntPtr l, uint flags, uint ms, out IntPtr r);
    // milliseconds the window's thread takes to answer WM_NULL (5000 = no answer)
    public static long Ping(IntPtr h) {
        var sw = System.Diagnostics.Stopwatch.StartNew(); IntPtr r;
        if (SendMessageTimeout(h, 0, IntPtr.Zero, IntPtr.Zero, 0x0002, 5000, out r) == IntPtr.Zero) return 5000;
        return sw.ElapsedMilliseconds;
    }
}
'@
}
function Invoke-FolderFind([Diagnostics.Process]$P, [IntPtr]$Main, [string]$Folder, [string]$Text, [bool]$MatchCase, [string]$Scope = 'Folder \(below\)') {
    Invoke-MenuPath $Main @(2, 1)          # Search > Find in files
    $dlg = [IntPtr]::Zero; $deadline = (Get-Date).AddSeconds(10)
    while ((Get-Date) -lt $deadline -and $dlg -eq [IntPtr]::Zero) {
        Start-Sleep -Milliseconds 300
        $w = [LapisIde]::TopWindows([uint32]$P.Id) | Where-Object { ($_ -split '\|')[1] -eq 'TFindForm' } | Select-Object -First 1
        if ($w) { $dlg = [IntPtr][long](($w -split '\|')[0]) }
    }
    if ($dlg -eq [IntPtr]::Zero) { return 'no Find dialog' }
    $kids = [LapisIde]::Children($dlg)
    $h = { param($re) [IntPtr][long]((($kids | Where-Object { $_ -match $re } | Select-Object -First 1) -split '\|')[0]) }
    $combo = $kids | Where-Object { ($_ -split '\|')[1] -eq 'TComboBox' } | ForEach-Object { [IntPtr][long](($_ -split '\|')[0]) } |
        Where-Object { [LapisIde]::IsWindowVisible($_) } | Select-Object -First 1   # the replace box is hidden
    [LapisIde]::SetText((Get-ChildOf $combo 'Edit'), $Text)
    $radio = & $h "\|TRadioButton\|$Scope`$"
    if ([int][LapisIde]::SendMessage($radio, 0x00F0, [IntPtr]::Zero, [IntPtr]::Zero) -ne 1) { [void][LapisIde]::SendMessage($radio, 0x00F5, [IntPtr]::Zero, [IntPtr]::Zero) }
    if ($Folder) {
        [LapisIde]::SetText((& $h '\|TFindFolderEdit\|'), $Folder)
        [LapisIde]::SetText((& $h '\|TFindMasksEdit\|'), '*.cpp;*.h')
    }
    foreach ($cb in @(@{ Re = '\|TCheckBox\|Case &?sensitive$|\|TCheckBox\|C&ase sensitive$'; Want = $MatchCase }, @{ Re = '\|TCheckBox\|&Whole words only$'; Want = $false })) {
        $c = & $h $cb.Re
        $on = [int][LapisIde]::SendMessage($c, 0x00F0, [IntPtr]::Zero, [IntPtr]::Zero) -eq 1
        if ($on -ne $cb.Want) { [void][LapisIde]::SendMessage($c, 0x00F5, [IntPtr]::Zero, [IntPtr]::Zero) }
    }
    [void][LapisIde]::PostMessage((& $h '\|TButton\|&?Find$'), 0x00F5, [IntPtr]::Zero, [IntPtr]::Zero)
    ''
}
function Get-TabCaptions([IntPtr]$Tabs) { [LapisIde]::TabCaptions($Tabs) }
function Get-FindRows([IntPtr]$Main, [string]$Under) {
    @([LapisIde]::Children($Main) | Where-Object { ($_ -split '\|')[1] -eq 'TListView' } |
        ForEach-Object { [LapisIde]::ListViewRows([IntPtr][long](($_ -split '\|')[0]), 5) } |
        Where-Object { ($_ -split ' \| ')[3] -like "$Under*" })
}
function Wait-FindDone([IntPtr]$Main, [int]$Seconds = 60) {
    # until the Find results tab caption no longer says "searching"; returns the slowest ping (ms)
    $deadline = (Get-Date).AddSeconds($Seconds); $worst = 0; $sawSearching = $false
    while ((Get-Date) -lt $deadline) {
        $ms = [LapisPing]::Ping($Main); if ($ms -gt $worst) { $worst = $ms }
        $tab = [LapisIde]::Children($Main) | Where-Object { ($_ -split '\|')[1] -eq 'TPageControl' } |
            ForEach-Object { [IntPtr][long](($_ -split '\|')[0]) } | Where-Object { [int][LapisIde]::SendMessage($_, 0x1304, [IntPtr]::Zero, [IntPtr]::Zero) -ge 6 }
        $caps = foreach ($t in $tab) { Get-TabCaptions $t }
        $find = $caps | Where-Object { $_ -match '^Find results' } | Select-Object -First 1
        if ($find -match 'searching') { $sawSearching = $true }
        elseif ($find -match '\(\d+\)$') { return @{ Worst = $worst; Saw = $sawSearching; Caption = $find } }
        Start-Sleep -Milliseconds 50
    }
    @{ Worst = $worst; Saw = $sawSearching; Caption = 'TIMEOUT' }
}

if ('search' -match $Only) {
    $searchRoot = Join-Path $out 'work-search'
    $filler = [Text.Encoding]::UTF8.GetBytes((1..200 | ForEach-Object { "int filler_$_ = $_; // nothing to see here" }) -join "`n")
    foreach ($d in 0..29) {
        $dir = Join-Path $searchRoot "src\d$d"; New-Item -ItemType Directory $dir -Force | Out-Null
        foreach ($f in 0..99) { [IO.File]::WriteAllBytes((Join-Path $dir "f$f.cpp"), $filler) }
    }
    New-Item -ItemType Directory (Join-Path $searchRoot 'src\a\deep'), (Join-Path $searchRoot '.git') -Force | Out-Null
    [IO.File]::WriteAllText((Join-Path $searchRoot 'src\a\deep\hit1.cpp'), "// one`n// two`nauto v = needle_Token + needle_token;`n")
    [IO.File]::WriteAllText((Join-Path $searchRoot 'src\hit2.h'), "extern int needle_token;`n")
    [IO.File]::WriteAllText((Join-Path $searchRoot 'src\utf8.cpp'), "// first`nconst char* s = `"$([char]0xFC)ber needle_token`";`n", (New-Object Text.UTF8Encoding $false))
    [IO.File]::WriteAllText((Join-Path $searchRoot '.git\skip.cpp'), "needle_token`n")
    [IO.File]::WriteAllBytes((Join-Path $searchRoot 'src\binary.cpp'), [byte[]](0, 1, 2) + [Text.Encoding]::ASCII.GetBytes('needle_token'))
    [IO.File]::WriteAllText((Join-Path $searchRoot 'src\notes.txt'), "needle_token`n")
    $open = Join-Path $searchRoot 'src\d0\f0.cpp'

    $p = Start-Ide @('-c', $cfg, $open)
    $main = Wait-IdeReady $p 'search-folder'
    if ($main -ne [IntPtr]::Zero) { try {
        $steps = [System.Collections.Generic.List[string]]::new(); $script:srchOk = $true
        $check = { param([string]$What, [bool]$Cond, [string]$Detail) $steps.Add("${What}: $(if ($Cond) {'ok'} else {"FAILED ($Detail)"})"); if (-not $Cond) { $script:srchOk = $false } }
        $err = Invoke-FolderFind $p $main $searchRoot 'needle_token' $false
        & $check 'dialog' ($err -eq '') $err
        $r = Wait-FindDone $main
        $rows = Get-FindRows $main $searchRoot | ForEach-Object { $c = $_ -split ' \| '; "$([IO.Path]::GetFileName($c[3])):$($c[1]):$($c[2])" } | Sort-Object
        $want = @('hit1.cpp:3:10', 'hit1.cpp:3:25', 'hit2.h:1:12', 'utf8.cpp:2:23')
        & $check 'any case: 4 matches, decoys skipped' ((($rows -join ',') -eq ($want -join ',')) -and $r.Caption -match '\(4\)$') "rows $($rows -join ','); tab '$($r.Caption)'"
        $utf = Get-FindRows $main $searchRoot | Where-Object { $_ -match 'utf8\.cpp' }
        & $check 'UTF-8 line text' ([bool](@($utf) -match ([string][char]0xFC + 'ber needle_token'))) "$utf"
        & $check 'IDE answered within 1 s while searching' ($r.Worst -lt 1000) "slowest answer $($r.Worst) ms (saw the search running: $($r.Saw))"
        $steps.Add("slowest answer while searching: $($r.Worst) ms; saw it running: $($r.Saw)")

        $dlg = [LapisIde]::TopWindows([uint32]$p.Id) | Where-Object { ($_ -split '\|')[1] -eq 'TFindForm' } | Select-Object -First 1
        if ($dlg) { [void][LapisIde]::PostMessage([IntPtr][long](($dlg -split '\|')[0]), 0x0010, [IntPtr]::Zero, [IntPtr]::Zero); Start-Sleep -Milliseconds 500 }
        $err = Invoke-FolderFind $p $main $searchRoot 'needle_token' $true
        $r = Wait-FindDone $main
        $rows = Get-FindRows $main $searchRoot | ForEach-Object { $c = $_ -split ' \| '; "$([IO.Path]::GetFileName($c[3])):$($c[1]):$($c[2])" } | Sort-Object
        & $check 'match case: 3 matches' ((($rows -join ',') -eq 'hit1.cpp:3:25,hit2.h:1:12,utf8.cpp:2:23') -and $r.Caption -match '\(3\)$') "rows $($rows -join ','); tab '$($r.Caption)'"
        $dlg = [LapisIde]::TopWindows([uint32]$p.Id) | Where-Object { ($_ -split '\|')[1] -eq 'TFindForm' } | Select-Object -First 1
        if ($dlg) { [void][LapisIde]::PostMessage([IntPtr][long](($dlg -split '\|')[0]), 0x0010, [IntPtr]::Zero, [IntPtr]::Zero); Start-Sleep -Milliseconds 500 }

        # open hit2.h from the results: select its row, press Enter
        $lv = [LapisIde]::Children($main) | Where-Object { ($_ -split '\|')[1] -eq 'TListView' } | ForEach-Object { [IntPtr][long](($_ -split '\|')[0]) } |
            Where-Object { @([LapisIde]::ListViewRows($_, 5)) -match 'hit2\.h' } | Select-Object -First 1
        if (-not $lv) { throw 'no results list with hit2.h' }
        $rowsNow = @([LapisIde]::ListViewRows($lv, 5))
        $idx = 0..($rowsNow.Count - 1) | Where-Object { $rowsNow[$_] -match 'hit2\.h' } | Select-Object -First 1
        [LapisIde]::SelectListViewRows($lv, [int[]]@($idx)); Start-Sleep -Milliseconds 300
        [void][LapisIde]::PostMessage($lv, 0x0100, [IntPtr]0x0D, [IntPtr]::Zero)   # WM_KEYDOWN Enter
        Start-Sleep 2
        $title = [LapisIde]::Title($main); $caret = Get-Caret $main
        & $check 'Enter opens hit2.h at line 1' ($title -match 'hit2\.h' -and $caret -and $caret[0] -eq 1) "title '$title', caret $($caret -join ':')"

        # Open files scope (f0.cpp and hit2.h are open), also in the background
        $err = Invoke-FolderFind $p $main '' 'needle_token' $true '&?Open &?Files'
        $r = Wait-FindDone $main
        $rows = Get-FindRows $main $searchRoot | ForEach-Object { $c = $_ -split ' \| '; "$([IO.Path]::GetFileName($c[3])):$($c[1]):$($c[2])" } | Sort-Object
        & $check 'open files: hit2.h only' ($err -eq '' -and ($rows -join ',') -eq 'hit2.h:1:12' -and $r.Caption -match '\(1\)$') "$err rows $($rows -join ','); tab '$($r.Caption)'"
        $dlg = [LapisIde]::TopWindows([uint32]$p.Id) | Where-Object { ($_ -split '\|')[1] -eq 'TFindForm' } | Select-Object -First 1
        if ($dlg) { [void][LapisIde]::PostMessage([IntPtr][long](($dlg -split '\|')[0]), 0x0010, [IntPtr]::Zero, [IntPtr]::Zero); Start-Sleep -Milliseconds 500 }

        # Stop: a search with a match in each of the 3000 files; Esc in the results list while it runs
        $err = Invoke-FolderFind $p $main $searchRoot 'filler_200 ' $true
        $tabs = [LapisIde]::Children($main) | Where-Object { ($_ -split '\|')[1] -eq 'TPageControl' } | ForEach-Object { [IntPtr][long](($_ -split '\|')[0]) } |
            Where-Object { [int][LapisIde]::SendMessage($_, 0x1304, [IntPtr]::Zero, [IntPtr]::Zero) -ge 6 }
        $findCaption = { $(foreach ($tb in $tabs) { Get-TabCaptions $tb }) | Where-Object { $_ -match '^Find results' } | Select-Object -First 1 }
        $deadline = (Get-Date).AddSeconds(10); $cap = ''
        while ((Get-Date) -lt $deadline -and $cap -notmatch 'searching') { Start-Sleep -Milliseconds 20; $cap = & $findCaption }
        [void][LapisIde]::PostMessage($lv, 0x0100, [IntPtr]0x1B, [IntPtr]::Zero)   # WM_KEYDOWN Esc
        Start-Sleep -Milliseconds 500
        $n1 = @(Get-FindRows $main $searchRoot).Count; $cap1 = & $findCaption
        Start-Sleep 2
        $n2 = @(Get-FindRows $main $searchRoot).Count; $cap2 = & $findCaption
        & $check 'Esc stops a running search' ($cap -match 'searching' -and $cap2 -match '\(\d+, stopped\)$' -and $n1 -eq $n2 -and $n2 -lt 3000) "while running '$cap'; after Esc '$cap1' ($n1 rows), 2 s later '$cap2' ($n2 rows)"
        $dlg = [LapisIde]::TopWindows([uint32]$p.Id) | Where-Object { ($_ -split '\|')[1] -eq 'TFindForm' } | Select-Object -First 1
        if ($dlg) { [void][LapisIde]::PostMessage([IntPtr][long](($dlg -split '\|')[0]), 0x0010, [IntPtr]::Zero, [IntPtr]::Zero); Start-Sleep -Milliseconds 500 }

        if (-not (Test-Blocked $p 'search-folder')) {
            Stop-Ide $p
            Add-Result 'search-folder' $script:srchOk ($steps -join '; ')
        }
    } catch {
        Add-Result 'search-folder' $false ("test error: $_; " + ($steps -join '; '))
    } finally { if (-not $p.HasExited) { Stop-Ide $p } } }
}

# ---- 12. Lapis++ styles and editor colours -----------------------------------------------------
# The first run picks Lapis++ Light and the Lapis Light editor colours. Lapis++ Light and Lapis++ Dark
# paint the window in the Lapis tint (blue over the plain Windows10 greys, which the same check
# shows untinted); choosing Lapis Dark in Editor Options gives the editor the Lapis Dark background.
if (-not ('LapisThemeShot' -as [type])) {
    Add-Type -ReferencedAssemblies System.Drawing @'
using System; using System.Collections.Generic; using System.Drawing; using System.Runtime.InteropServices;
public static class LapisThemeShot {
    [StructLayout(LayoutKind.Sequential)] public struct RECT { public int L, T, R, B; }
    [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr h, out RECT r);
    [DllImport("user32.dll")] static extern bool PrintWindow(IntPtr h, IntPtr dc, uint flags);
    [DllImport("user32.dll")] static extern IntPtr SetThreadDpiAwarenessContext(IntPtr ctx);
    // The most frequent colour (0xRRGGBB) inside control Ctl (inset by 4 px), from an image of the
    // top-level window Top; saves the whole image to Save when given.
    public static int ModeColor(IntPtr top, IntPtr ctl, string save) {
        SetThreadDpiAwarenessContext((IntPtr)(-4));
        RECT t, c; GetWindowRect(top, out t); GetWindowRect(ctl, out c);
        using (var bmp = new Bitmap(Math.Max(1, t.R - t.L), Math.Max(1, t.B - t.T))) {
            using (var g = Graphics.FromImage(bmp)) { IntPtr dc = g.GetHdc(); PrintWindow(top, dc, 2); g.ReleaseHdc(dc); }
            if (!string.IsNullOrEmpty(save)) bmp.Save(save, System.Drawing.Imaging.ImageFormat.Png);
            var counts = new Dictionary<int, int>(); int best = -1, bestN = 0;
            for (int y = Math.Max(0, c.T - t.T + 4); y < Math.Min(bmp.Height, c.B - t.T - 4); y++)
                for (int x = Math.Max(0, c.L - t.L + 4); x < Math.Min(bmp.Width, c.R - t.L - 4); x++) {
                    int k = bmp.GetPixel(x, y).ToArgb() & 0xFFFFFF; int n; counts.TryGetValue(k, out n); counts[k] = ++n;
                    if (n > bestN) { bestN = n; best = k; }
                }
            return best;
        }
    }
}
'@
}
function Get-StyleSample([string]$Case, [string]$Save) {
    # the IDE with the current devcpp.ini; returns @{ Status = 0xRRGGBB of the status bar; Editor = of the editor; P; Main }
    $p = Start-Ide @('-c', $cfg, (Join-Path $out 'work-search\src\hit2.h'))
    $main = Wait-IdeReady $p $Case
    if ($main -eq [IntPtr]::Zero) { return $null }
    Start-Sleep 1
    $sb = [LapisIde]::Children($main) | Where-Object { ($_ -split '\|')[1] -eq 'TStatusBar' } | Select-Object -First 1
    $ed = Get-IdeEditorWindow $main
    $st = [LapisThemeShot]::ModeColor($main, [IntPtr][long](($sb -split '\|')[0]), $Save)
    $ec = [LapisThemeShot]::ModeColor($main, $ed, '')
    @{ Status = $st; Editor = $ec; P = $p; Main = $main }
}
function Format-Rgb([int]$C) { '#{0:X6}' -f $C }
function Get-Rgb([int]$C) { @((($C -shr 16) -band 255), (($C -shr 8) -band 255), ($C -band 255)) }

if ('theme' -match $Only) {
    $steps = [System.Collections.Generic.List[string]]::new(); $script:themeOk = $true
    $check = { param([string]$What, [bool]$Cond, [string]$Detail) $steps.Add("${What}: $(if ($Cond) {'ok'} else {"FAILED ($Detail)"})"); if (-not $Cond) { $script:themeOk = $false } }
    $iniPath = Join-Path $cfg 'devcpp.ini'
    & $check 'first run chose Lapis++ Light' ($firstRunStyle -eq 'Style=9') "$firstRunStyle"
    $kw = Get-ChildItem $cfg -Filter *.ini | ForEach-Object { [IO.File]::ReadAllLines($_.FullName) } | Where-Object { $_ -match '^ReservedWord=' } | Select-Object -First 1
    & $check 'first run chose the Lapis Light editor colours (keywords navy, bold)' ([string]$kw -eq 'ReservedWord=$00913D0B, clNone, 1, 0, 0') "$kw"
    if (-not (Test-Path (Join-Path $out 'work-search\src\hit2.h'))) {
        New-Item -ItemType Directory (Join-Path $out 'work-search\src') -Force | Out-Null
        [IO.File]::WriteAllText((Join-Path $out 'work-search\src\hit2.h'), "extern int needle_token;`n")
    }

    $samples = @{}
    # the command id of Tools > Editor Options, from the classic look (which keeps the Win32 menu); under
    # a style the menu bar is drawn by the style, and the same command is sent to the window
    $editorOptionsId = 0
    $p0 = Start-Ide @('-c', $cfg)
    $m0 = Wait-IdeReady $p0 'theme-classic'
    if ($m0 -ne [IntPtr]::Zero) {
        # Tools (menu 6) > Editor Options (item 2); the owner-drawn items have no Win32 caption
        $editorOptionsId = [int][LapisIde]::GetMenuItemID([LapisIde]::GetSubMenu([LapisIde]::GetMenu($m0), 6), 2)
        if ($editorOptionsId -eq -1) { $editorOptionsId = 0 }
        Stop-Ide $p0
    }
    & $check 'Tools > Editor Options found' ($editorOptionsId -gt 0) 'not in the classic menu'
    foreach ($s in @(@{ Style = 1; Name = 'windows10' }, @{ Style = 9; Name = 'light' }, @{ Style = 10; Name = 'dark' })) {
        Set-IniValue 'Options' 'Style' "$($s.Style)"
        $r = Get-StyleSample "theme-$($s.Name)" (Join-Path $out "theme-$($s.Name).png")
        if (-not $r) { & $check "$($s.Name) started" $false 'no main window'; continue }
        $samples[$s.Name] = $r
        try {
        if ($s.Name -eq 'dark') {
            # Editor Options > Colors: pick Lapis Dark (item 15 of the colour scheme list), OK
            [void][LapisIde]::PostMessage($r.Main, 0x0111, [IntPtr]$editorOptionsId, [IntPtr]::Zero)   # WM_COMMAND
            $dlg = [IntPtr]::Zero; $deadline = (Get-Date).AddSeconds(10)
            while ((Get-Date) -lt $deadline -and $dlg -eq [IntPtr]::Zero) {
                Start-Sleep -Milliseconds 300
                $w = [LapisIde]::TopWindows([uint32]$r.P.Id) | Where-Object { ($_ -split '\|')[1] -eq 'TEditorOptForm' } | Select-Object -First 1
                if ($w) { $dlg = [IntPtr][long](($w -split '\|')[0]) }
            }
            $combo = [IntPtr]::Zero
            if ($dlg -ne [IntPtr]::Zero) {
                $combo = [LapisIde]::Children($dlg) | Where-Object { ($_ -split '\|')[1] -eq 'TComboBox' } | ForEach-Object { [IntPtr][long](($_ -split '\|')[0]) } |
                    Where-Object { $n = [int][LapisIde]::SendMessage($_, 0x0146, [IntPtr]::Zero, [IntPtr]::Zero); $n -ge 16 -and $n -le 40 } | Select-Object -First 1   # CB_GETCOUNT
            }
            if ($combo) {
                [void][LapisIde]::SendMessage($combo, 0x014E, [IntPtr]15, [IntPtr]::Zero)   # CB_SETCURSEL
                $id = [LapisWin]::GetDlgCtrlID($combo)
                [void][LapisIde]::SendMessage([LapisWin]::GetParent($combo), 0x0111, [IntPtr](($id -band 0xFFFF) -bor (1 -shl 16)), $combo)   # WM_COMMAND CBN_SELCHANGE
                Start-Sleep -Milliseconds 500
                $picked = [LapisIde]::Text($combo)
                & $check 'Editor Options lists Lapis Dark' ($picked -eq 'Lapis Dark') "picked '$picked'"
                $ok = [LapisIde]::Children($dlg) | Where-Object { $_ -match '\|(TButton|TBitBtn)\|&?OK$' } | Select-Object -First 1
                [void][LapisIde]::PostMessage([IntPtr][long](($ok -split '\|')[0]), 0x00F5, [IntPtr]::Zero, [IntPtr]::Zero)
                Start-Sleep 2
                $r.Editor = [LapisThemeShot]::ModeColor($r.Main, (Get-IdeEditorWindow $r.Main), (Join-Path $out 'theme-dark-editor.png'))
                & $check 'Lapis Dark editor background #0F1A2E' ($r.Editor -eq 0x0F1A2E) "editor $(Format-Rgb $r.Editor)"
            } else { & $check 'Editor Options colour list' $false 'dialog or list not found' }
        }
        if (Test-Blocked $r.P "theme-$($s.Name)") { $script:themeOk = $false } else { Stop-Ide $r.P }
        } catch { & $check "theme-$($s.Name)" $false "test error: $_" }
        finally { if (-not $r.P.HasExited) { Stop-Ide $r.P } }
    }
    if ($samples.windows10 -and $samples.light -and $samples.dark) {
        $w = Get-Rgb $samples.windows10.Status; $l = Get-Rgb $samples.light.Status; $d = Get-Rgb $samples.dark.Status
        & $check 'Windows10 status bar is grey (control)' ([Math]::Abs($w[2] - $w[0]) -le 3) (Format-Rgb $samples.windows10.Status)
        & $check 'Lapis++ Light status bar is light and blue' (($l[0] + $l[1] + $l[2]) / 3 -ge 180 -and $l[2] - $l[0] -ge 6) (Format-Rgb $samples.light.Status)
        & $check 'Lapis++ Dark status bar is dark and blue' (($d[0] + $d[1] + $d[2]) / 3 -le 90 -and $d[2] - $d[0] -ge 10) (Format-Rgb $samples.dark.Status)
        $steps.Add("status bars: Windows10 $(Format-Rgb $samples.windows10.Status), Lapis++ Light $(Format-Rgb $samples.light.Status), Lapis++ Dark $(Format-Rgb $samples.dark.Status)")
    }
    Set-IniValue 'Options' 'Style' '0'
    Add-Result 'theme' $script:themeOk ($steps -join '; ')
}

# ---- 12b. Git: remotes, fetch, pull, push, merge conflicts, stash, the diff window ----------
# A bare repository stands for the remote; a second clone ("someone else") pushes to it.
function Send-Click([IntPtr]$H) { [void][LapisIde]::PostMessage($H, 0x00F5, [IntPtr]::Zero, [IntPtr]::Zero) }
function Wait-Text([IntPtr]$H, [string]$Re, [int]$Seconds = 30) {
    $deadline = (Get-Date).AddSeconds($Seconds); $t = ''
    while ((Get-Date) -lt $deadline) { $t = [LapisIde]::Text($H); if ($t -match $Re) { return $t }; Start-Sleep -Milliseconds 300 }
    "TIMEOUT: $t"
}
# Fills an input dialog (InputQuery: edits top to bottom) and presses OK
function Complete-InputQuery([Diagnostics.Process]$P, [string[]]$Values) {
    $dlg = $null; $deadline = (Get-Date).AddSeconds(10)
    while ((Get-Date) -lt $deadline -and -not $dlg) {
        Start-Sleep -Milliseconds 300
        $dlg = [LapisIde]::TopWindows([uint32]$P.Id) | Where-Object { [LapisIde]::IsWindowVisible([IntPtr][long](($_ -split '\|')[0])) -and
            ([LapisIde]::Children([IntPtr][long](($_ -split '\|')[0])) -match '\|TEdit\|') -and ([LapisIde]::Children([IntPtr][long](($_ -split '\|')[0])) -match '\|TButton\|OK$') } | Select-Object -First 1
    }
    if (-not $dlg) { return $false }
    $dh = [IntPtr][long](($dlg -split '\|')[0])
    $edits = @([LapisIde]::Children($dh) | Where-Object { ($_ -split '\|')[1] -eq 'TEdit' } | ForEach-Object {
        $h = [IntPtr][long](($_ -split '\|')[0]); $r = New-Object LapisWin+RECT; [void][LapisWin]::GetWindowRect($h, [ref]$r); [pscustomobject]@{ H = $h; T = $r.T } } | Sort-Object T)
    for ($i = 0; $i -lt [Math]::Min($edits.Count, $Values.Count); $i++) { [LapisIde]::SetText($edits[$i].H, $Values[$i]) }
    Send-Click (Get-Kid $dh '\|TButton\|OK$')
    $true
}

if ('gitremote' -match $Only -and (Get-Command git -ErrorAction SilentlyContinue)) {
    $bare = Join-Path $out 'work-gitremote-origin.git'
    $repo = Join-Path $out 'work-gitremote'
    $other = Join-Path $out 'work-gitremote-other'
    $gq = { param($dir) $ErrorActionPreference = 'Continue'; & git -C $dir @args 2>$null }
    $gx = { $ErrorActionPreference = 'Continue'; & git @args 2>$null }
    & $gx init -q --bare -b main $bare | Out-Null
    foreach ($d in @($repo, $other)) {
        & $gx clone -q $bare $d | Out-Null
        & $gq $d config user.name 'Lapis Test' | Out-Null
        & $gq $d config user.email 'test@example.invalid' | Out-Null
        & $gq $d config commit.gpgsign false | Out-Null
        & $gq $d config core.autocrlf false | Out-Null
    }
    [IO.File]::WriteAllText((Join-Path $repo 'a.cpp'), "int main() { return 0; }`n")
    [IO.File]::WriteAllText((Join-Path $repo 'notes.txt'), "one`ntwo`nthree`n")
    # the file the IDE shows; the test changes only the others (a change to an open file makes the IDE ask)
    [IO.File]::WriteAllText((Join-Path $repo 'open.cpp'), "// opened by the test`n")
    & $gq $repo add -A | Out-Null; & $gq $repo commit -q -m 'first' | Out-Null; & $gq $repo push -q -u origin main | Out-Null
    & $gq $other pull -q | Out-Null
    [IO.File]::WriteAllText((Join-Path $other 'notes.txt'), "one`ntwo (theirs)`nthree`n")
    & $gq $other commit -q -am 'their change' | Out-Null; & $gq $other push -q | Out-Null
    $rev = { param($dir, $ref) ((& $gq $dir rev-parse $ref) -join '').Trim() }

    $p = Start-Ide @('-c', $cfg, (Join-Path $repo 'open.cpp'))
    $main = Wait-IdeReady $p 'gitremote'
    if ($main -ne [IntPtr]::Zero) { try {
        $steps = [System.Collections.Generic.List[string]]::new(); $script:grOk = $true
        $check = { param([string]$What, [bool]$Cond, [string]$Detail) $steps.Add("${What}: $(if ($Cond) {'ok'} else {"FAILED ($Detail)"})"); if (-not $Cond) { $script:grOk = $false } }
        $left = [LapisIde]::Children($main) | Where-Object { ($_ -split '\|')[1] -eq 'TPageControl' } |
            ForEach-Object { [IntPtr][long](($_ -split '\|')[0]) } |
            Where-Object { [int][LapisIde]::SendMessage($_, 0x1304, [IntPtr]::Zero, [IntPtr]::Zero) -eq 4 } | Select-Object -First 1
        if ($left) { [void][LapisIde]::SendMessage($left, 0x1330, [IntPtr]3, [IntPtr]::Zero) }
        $t = Wait-GitSummary $main 'Branch: main \(ahead 0, behind 0 of origin/main\)'
        & $check 'status with upstream' ($t -notmatch 'TIMEOUT') $t
        $openRemote = { Invoke-GitButton $main 'Remote...'; $d = Wait-TopWindow $p 'TGitRemoteForm'
            @{ Dlg = $d; Status = (Get-Kid $d '\|TGitDialogStatus\|'); List = (Get-Kid $d '\|TGitRemoteList\|') } }
        $closeRemote = { param($r) Send-Click (Get-Kid $r.Dlg '\|TButton\|Close$'); Start-Sleep -Milliseconds 800 }

        # Fetch: behind 1
        $r = & $openRemote
        $rows = @([LapisIde]::ListViewRows($r.List, 2))
        & $check 'Remote lists origin' ($rows.Count -eq 1 -and $rows[0] -match '^origin \| .*work-gitremote-origin\.git$') ($rows -join ' / ')
        Send-Click (Get-Kid $r.Dlg '\|TButton\|Fetch$')
        $s = Wait-Text $r.Status '^Fetch: (done|stopped)|failed' 60
        & $closeRemote $r
        $t = Wait-GitSummary $main 'behind 1 of origin/main'
        & $check 'Fetch: behind 1' ($s -match '^Fetch: done' -and $t -notmatch 'TIMEOUT') "$s; $t"

        # Pull fast-forwards
        $r = & $openRemote
        Send-Click (Get-Kid $r.Dlg '\|TButton\|Pull$')
        $s = Wait-Text $r.Status '^Pull: (done|stopped)|failed' 60
        & $closeRemote $r
        $notes = [IO.File]::ReadAllText((Join-Path $repo 'notes.txt'))
        & $check 'Pull fast-forwards' ($s -match '^Pull: done' -and $notes -match 'theirs' -and (& $rev $repo 'HEAD') -eq (& $rev $repo 'origin/main')) "$s"

        # Push a local commit
        [IO.File]::WriteAllText((Join-Path $repo 'a.cpp'), "int main() { return 1; }`n")
        & $gq $repo commit -q -am 'local commit' | Out-Null
        Invoke-GitButton $main 'Refresh'
        [void](Wait-GitSummary $main 'ahead 1, behind 0')
        $r = & $openRemote
        Send-Click (Get-Kid $r.Dlg '\|TButton\|Push$')
        $s = Wait-Text $r.Status '^Push: (done|stopped)|failed' 60
        & $closeRemote $r
        $dbg = "dlg $($r.Dlg); windows: " + (([LapisIde]::TopWindows([uint32]$p.Id) | Where-Object { [LapisIde]::IsWindowVisible([IntPtr][long](($_ -split '\|')[0])) }) -join ' // ') +
            "; summary: " + [LapisIde]::Text((Get-GitControl $main 'TGitSummary')) + "; output: " + [LapisIde]::Text((Get-GitControl $main 'TGitOutput'))
        & $check 'Push publishes the commit' ($s -match '^Push: done' -and (& $rev $bare 'main') -eq (& $rev $repo 'HEAD')) "$s; $dbg"

        # Diverged: pull refuses and keeps the local commit
        & $gq $other pull -q | Out-Null
        [IO.File]::WriteAllText((Join-Path $other 'notes.txt'), "one`ntwo (theirs again)`nthree`n")
        & $gq $other commit -q -am 'their second change' | Out-Null; & $gq $other push -q | Out-Null
        [IO.File]::WriteAllText((Join-Path $repo 'notes.txt'), "one`ntwo (mine)`nthree`n")
        & $gq $repo commit -q -am 'my change' | Out-Null
        $mine = & $rev $repo 'HEAD'
        $r = & $openRemote
        Send-Click (Get-Kid $r.Dlg '\|TButton\|Fetch$'); [void](Wait-Text $r.Status '^Fetch: ' 60)
        Send-Click (Get-Kid $r.Dlg '\|TButton\|Pull$')
        $s = Wait-Text $r.Status '^Pull(: | failed)' 60
        & $closeRemote $r
        & $check 'Pull refuses to merge diverged branches' ($s -match '^Pull failed' -and (& $rev $repo 'HEAD') -eq $mine) $s

        # Merge origin/main: conflict
        Invoke-GitButton $main 'Refresh'; Start-Sleep 1
        Invoke-GitButton $main 'Merge...'
        $pick = Wait-TopWindow $p 'TGitBranchForm'
        $list = Get-Kid $pick '\|TGitBranchList\|'
        # the list: local branches but the current one, then remote ones (no symbolic refs such as origin/HEAD)
        $names = @(& $gq $repo for-each-ref '--format=%(refname)%09%(symref)' refs/heads refs/remotes | Where-Object { ($_ -split "`t")[1] -eq '' } |
            ForEach-Object { ($_ -split "`t")[0] -replace '^refs/(heads|remotes)/', '' } | Where-Object { $_ -ne 'main' })
        $n = [int][LapisIde]::SendMessage($list, 0x018B, [IntPtr]::Zero, [IntPtr]::Zero)
        $idx = [array]::IndexOf($names, 'origin/main')
        & $check 'Merge lists the other branches' ($n -eq $names.Count -and $idx -ge 0) "listed $n, expected $($names -join ',')"
        [void][LapisIde]::SendMessage($list, 0x0186, [IntPtr]$idx, [IntPtr]::Zero)
        Send-Click (Get-Kid $pick '\|TButton\|OK$')
        $o = Wait-GitOutput $main 'stopped on conflicts|failed|done' 60
        $t = Wait-GitSummary $main 'Merging: 1 conflicted'
        & $check 'Merge stops on the conflict' ($o -match 'stopped on conflicts' -and $t -notmatch 'TIMEOUT') "$($o -replace '\s+', ' '); $t"
        $msg = [LapisIde]::Text((Get-GitControl $main 'TGitMessage'))
        & $check 'the merge message is prepared' ($msg -match "Merge remote-tracking branch 'origin/main'") $msg

        # Stage with conflict markers: asks; No keeps it unresolved
        Select-GitRows $main @('notes.txt'); Invoke-GitButton $main 'Stage'
        $dlg = $null; $deadline = (Get-Date).AddSeconds(10)
        while ((Get-Date) -lt $deadline -and -not $dlg) { Start-Sleep -Milliseconds 300; $dlg = Get-IdeDialogs $p | Select-Object -First 1 }
        & $check 'staging a file with markers asks' ([bool]$dlg) 'no warning'
        if ($dlg) { [void](Invoke-DialogButton $dlg '&?No' 7) }
        $o = Wait-GitOutput $main 'Stage: cancelled'
        & $check 'No keeps it unresolved' ($o -notmatch 'TIMEOUT' -and ((& $gq $repo diff --name-only --diff-filter=U) -join '') -match 'notes.txt') ($o -replace '\s+', ' ')

        # Diff window
        Select-GitRows $main @('notes.txt'); Invoke-GitButton $main 'Diff'
        $dw = Wait-TopWindow $p 'TGitDiffForm'
        $dl = Get-Kid $dw '\|TGitDiffList\|'
        $lines = if ($dl -ne [IntPtr]::Zero) { [int][LapisIde]::SendMessage($dl, 0x018B, [IntPtr]::Zero, [IntPtr]::Zero) } else { 0 }
        & $check 'Diff opens the diff window' ($dw -ne [IntPtr]::Zero -and $lines -ge 5 -and [LapisIde]::Text($dw) -eq 'Diff - notes.txt') "lines $lines; '$([LapisIde]::Text($dw))'"
        if ($dw -ne [IntPtr]::Zero) { [void][LapisThemeShot]::ModeColor($dw, $dw, (Join-Path $out 'git-diff.png')); [void][LapisIde]::PostMessage($dw, 0x0010, [IntPtr]::Zero, [IntPtr]::Zero) }

        # Merge... during the merge: abort (asks)
        Invoke-GitButton $main 'Merge...'
        $dlg = $null; $deadline = (Get-Date).AddSeconds(10)
        while ((Get-Date) -lt $deadline -and -not $dlg) { Start-Sleep -Milliseconds 300; $dlg = Get-IdeDialogs $p | Select-Object -First 1 }
        if ($dlg) { [void](Invoke-DialogButton $dlg '&?Yes' 6) }
        $o = Wait-GitOutput $main 'Abort merge'
        $t = Wait-GitSummary $main '^(?![\s\S]*Merging)Branch: main'
        $notes = [IO.File]::ReadAllText((Join-Path $repo 'notes.txt'))
        & $check 'Abort restores the branch' ([bool]$dlg -and $o -match 'Abort merge: done' -and (& $rev $repo 'HEAD') -eq $mine -and $notes -match 'mine' -and $notes -notmatch '<<<<<<<') "$($o -replace '\s+', ' '); $t"

        # Stash save and pop
        [IO.File]::WriteAllText((Join-Path $repo 'a.cpp'), "int main() { return 2; }`n")
        Invoke-GitButton $main 'Refresh'; [void](Wait-GitSummary $main '1 changed')
        Select-GitRows $main @('a.cpp'); Invoke-GitButton $main 'Diff'
        $dw = Wait-TopWindow $p 'TGitDiffForm'
        Start-Sleep -Milliseconds 500
        if ($dw -ne [IntPtr]::Zero) { [void][LapisThemeShot]::ModeColor($dw, $dw, (Join-Path $out 'git-diff-2.png')); [void][LapisIde]::PostMessage($dw, 0x0010, [IntPtr]::Zero, [IntPtr]::Zero) }
        Invoke-GitButton $main 'Stash...'
        $sw = Wait-TopWindow $p 'TGitStashForm'
        Send-Click (Get-Kid $sw '\|TButton\|Save\.\.\.$')
        [void](Complete-InputQuery $p @('work in progress'))
        Start-Sleep 2
        $sl = Get-Kid $sw '\|TGitStashList\|'
        $srows = @([LapisIde]::ListViewRows($sl, 3))
        $a = [IO.File]::ReadAllText((Join-Path $repo 'a.cpp'))
        $saved = $srows.Count -eq 1
        & $check 'Stash saves the change aside' ($srows.Count -eq 1 -and $srows[0] -match '^stash@\{0\} \| .* \| On main: work in progress$' -and $a -match 'return 1') "$($srows -join ' / '); a.cpp: $a"
        Send-Click (Get-Kid $sw '\|TButton\|Pop$')
        Start-Sleep 2
        $srows = @([LapisIde]::ListViewRows($sl, 3))
        $a = [IO.File]::ReadAllText((Join-Path $repo 'a.cpp'))
        & $check 'Pop brings it back' ($saved -and $srows.Count -eq 0 -and $a -match 'return 2') "$($srows -join ' / '); a.cpp: $a"
        Send-Click (Get-Kid $sw '\|TButton\|Close$'); Start-Sleep -Milliseconds 800

        # Remotes: add and remove
        $r = & $openRemote
        Send-Click (Get-Kid $r.Dlg '\|TButton\|Add\.\.\.$')
        [void](Complete-InputQuery $p @('mirror', $bare))
        Start-Sleep 1
        $rows = @([LapisIde]::ListViewRows($r.List, 2))
        & $check 'Add remote' ($rows.Count -eq 2 -and ($rows -match '^mirror \| ').Count -eq 1 -and ((& $gq $repo remote) -join ',') -match 'mirror') ($rows -join ' / ')
        $mi = [array]::IndexOf(@($rows | ForEach-Object { ($_ -split ' \| ')[0] }), 'mirror')
        [LapisIde]::SelectListViewRows($r.List, @($mi)); Start-Sleep -Milliseconds 300
        Send-Click (Get-Kid $r.Dlg '\|TButton\|Remove\.\.\.$')
        $dlg = $null; $deadline = (Get-Date).AddSeconds(10)
        while ((Get-Date) -lt $deadline -and -not $dlg) { Start-Sleep -Milliseconds 300; $dlg = Get-IdeDialogs $p | Select-Object -First 1 }
        if ($dlg) { [void](Invoke-DialogButton $dlg '&?Yes' 6) }
        Start-Sleep 1
        $rows = @([LapisIde]::ListViewRows($r.List, 2))
        & $check 'Remove remote asks, then removes it' ([bool]$dlg -and $rows.Count -eq 1 -and ((& $gq $repo remote) -join ',') -eq 'origin') ($rows -join ' / ')
        & $closeRemote $r

        if (-not (Test-Blocked $p 'gitremote')) {
            Stop-Ide $p
            Add-Result 'gitremote' $script:grOk ($steps -join '; ')
        } else { Add-Result 'gitremote-steps' $false ($steps -join '; ') }
    } catch {
        Add-Result 'gitremote' $false ("test error: $_; " + ($steps -join '; '))
    } finally { if (-not $p.HasExited) { Stop-Ide $p } } }
}

# ---- 13. Environment Options > Tools ---------------------------------------------------------
# The former devcpp.ini-only settings on a page: wrong entries are refused (nothing stored, the
# dialog stays), good ones are stored at OK and survive a restart, Defaults resets the page.
function Get-IniLine([string]$Key) {
    # the IDE may be writing the file (locked, or not complete yet): read again until the key is there
    for ($i = 0; $i -lt 40; $i++) {
        try {
            $line = [IO.File]::ReadAllLines((Join-Path $cfg 'devcpp.ini')) | Where-Object { $_ -match "^$([regex]::Escape($Key))=" } | Select-Object -First 1
            if ($line) { return $line }
        } catch { }
        Start-Sleep -Milliseconds 250
    }
    $null
}
function Open-ToolsPage([Diagnostics.Process]$P, [IntPtr]$Main) {
    # Tools (menu 6) > Environment Options (item 1)
    $id = [int][LapisIde]::GetMenuItemID([LapisIde]::GetSubMenu([LapisIde]::GetMenu($Main), 6), 1)
    [void][LapisIde]::PostMessage($Main, 0x0111, [IntPtr]$id, [IntPtr]::Zero)
    $deadline = (Get-Date).AddSeconds(15)
    while ((Get-Date) -lt $deadline) {
        Start-Sleep -Milliseconds 300
        $w = [LapisIde]::TopWindows([uint32]$P.Id) | Where-Object { ($_ -split '\|')[1] -eq 'TEnviroForm' } | Select-Object -First 1
        if ($w) { break }
    }
    if (-not $w) { return $null }
    $d = [IntPtr][long](($w -split '\|')[0])
    $kids = [LapisIde]::Children($d)
    $pc = $kids | Where-Object { ($_ -split '\|')[1] -eq 'TPageControl' } | ForEach-Object { [IntPtr][long](($_ -split '\|')[0]) } |
        Where-Object { (Get-TabCaptions $_) -contains 'Tools' } | Select-Object -First 1
    $caps = @(Get-TabCaptions $pc)
    [void][LapisIde]::SendMessage($pc, 0x1330, [IntPtr]([array]::IndexOf($caps, 'Tools')), [IntPtr]::Zero)
    Start-Sleep -Milliseconds 500
    $kids = [LapisIde]::Children($d)
    $h = { param($re) $x = $kids | Where-Object { $_ -match $re } | Select-Object -First 1; if ($x) { [IntPtr][long](($x -split '\|')[0]) } else { [IntPtr]::Zero } }
    @{ Dlg = $d; Clangd = (& $h '\|TClangdPathEdit\|'); CMake = (& $h '\|TCMakePathEdit\|'); Vcpkg = (& $h '\|TVcpkgRootEdit\|')
       Recovery = (& $h '\|TRecoveryIntervalEdit\|'); UseClangd = (& $h '\|TCheckBox\|Use clangd'); UseCMake = (& $h '\|TCheckBox\|Build the files of a CMake project')
       Format = (& $h '\|TCheckBox\|Format C/C\+\+ files'); Found = @($kids | Where-Object { ($_ -split '\|')[1] -eq 'TToolFoundLabel' } | ForEach-Object { ($_ -split '\|', 3)[2] })
       Ok = (& $h '\|TBitBtn\|&?OK$'); Cancel = (& $h '\|TBitBtn\|&?Cancel$'); Defaults = (& $h '\|TButton\|Defaults$') }
}
function Get-Checked([IntPtr]$H) { [int][LapisIde]::SendMessage($H, 0x00F0, [IntPtr]::Zero, [IntPtr]::Zero) -eq 1 }
function Set-Checked([IntPtr]$H, [bool]$On) { if ((Get-Checked $H) -ne $On) { [void][LapisIde]::SendMessage($H, 0x00F5, [IntPtr]::Zero, [IntPtr]::Zero) } }
# Presses OK; returns the text of the error dialog that appears ('' when the options dialog closed)
function Submit-Tools([Diagnostics.Process]$P, $T) {
    [void][LapisIde]::PostMessage($T.Ok, 0x00F5, [IntPtr]::Zero, [IntPtr]::Zero)
    $deadline = (Get-Date).AddSeconds(20)
    while ((Get-Date) -lt $deadline) {
        Start-Sleep -Milliseconds 300
        $dlg = Get-IdeDialogs $P | Select-Object -First 1
        if ($dlg) {
            # the message is drawn by the task dialog (not readable): check that the options stay open
            [void](Invoke-DialogButton $dlg '&?OK' 1)
            Start-Sleep -Milliseconds 500
            $still = [bool]([LapisIde]::TopWindows([uint32]$P.Id) | Where-Object { ($_ -split '\|')[1] -eq 'TEnviroForm' })
            return "ERROR (options dialog still open: $still)"
        }
        if (-not ([LapisIde]::TopWindows([uint32]$P.Id) | Where-Object { ($_ -split '\|')[1] -eq 'TEnviroForm' })) {
            Start-Sleep 2   # the settings are written right after the dialog closes
            return ''
        }
    }
    'TIMEOUT'
}

if ('settings' -match $Only) {
    $clangdExe = Join-Path $tc 'llvm-mingw\bin\clangd.exe'
    $cmakeExe = Join-Path $tc 'cmake\bin\cmake.exe'
    $p = Start-Ide @('-c', $cfg)
    $main = Wait-IdeReady $p 'settings'
    if ($main -ne [IntPtr]::Zero) { try {
        $steps = [System.Collections.Generic.List[string]]::new(); $script:setOk = $true
        $check = { param([string]$What, [bool]$Cond, [string]$Detail) $steps.Add("${What}: $(if ($Cond) {'ok'} else {"FAILED ($Detail)"})"); if (-not $Cond) { $script:setOk = $false } }
        $T = Open-ToolsPage $p $main
        & $check 'Tools page' ($T -and $T.Clangd -ne [IntPtr]::Zero -and $T.Recovery -ne [IntPtr]::Zero) 'page or controls missing'
        if ($T) { [void][LapisThemeShot]::ModeColor($T.Dlg, $T.Dlg, (Join-Path $out 'settings-tools.png')) }   # for a person to look at
        & $check 'loaded from devcpp.ini' ((Get-Checked $T.UseClangd) -and (Get-Checked $T.UseCMake) -and -not (Get-Checked $T.Format) -and [LapisIde]::Text($T.Recovery) -eq '15' -and [LapisIde]::Text($T.Clangd) -eq '') "recovery '$([LapisIde]::Text($T.Recovery))'"
        & $check 'empty paths show what is found' (($T.Found -match '^Uses: .*clangd\.exe$').Count -eq 1 -and ($T.Found -match '^Uses: .*cmake\.exe$').Count -eq 1) ($T.Found -join ' / ')

        [LapisIde]::SetText($T.Clangd, $cmakeExe)   # a program, but not clangd
        $e = Submit-Tools $p $T
        & $check 'cmake.exe as clangd is refused' ($e -eq 'ERROR (options dialog still open: True)' -and (Get-IniLine 'ClangdPath') -eq 'ClangdPath=""') "$e; $(Get-IniLine 'ClangdPath')"
        [LapisIde]::SetText($T.Clangd, $clangdExe)
        [LapisIde]::SetText($T.Vcpkg, $out)
        $e = Submit-Tools $p $T
        & $check 'a folder without vcpkg is refused' ($e -eq 'ERROR (options dialog still open: True)' -and (Get-IniLine 'ClangdPath') -eq 'ClangdPath=""') $e
        [LapisIde]::SetText($T.Vcpkg, '')
        [LapisIde]::SetText($T.Recovery, '3')
        $e = Submit-Tools $p $T
        & $check 'recovery 3 s is refused' ($e -eq 'ERROR (options dialog still open: True)' -and (Get-IniLine 'RecoveryInterval') -eq 'RecoveryInterval=15') $e
        [LapisIde]::SetText($T.Recovery, '30')
        [LapisIde]::SetText($T.CMake, $cmakeExe)
        Set-Checked $T.Format $true
        Set-Checked $T.UseCMake $false
        $e = Submit-Tools $p $T
        $ini = @((Get-IniLine 'ClangdPath'), (Get-IniLine 'CMakePath'), (Get-IniLine 'UseCMake'), (Get-IniLine 'RecoveryInterval'), (Get-IniLine 'FormatOnSave'))
        & $check 'good entries are stored at OK' ($e -eq '' -and $ini[0] -eq "ClangdPath=`"$clangdExe`"" -and $ini[1] -eq "CMakePath=`"$cmakeExe`"" -and $ini[2] -eq 'UseCMake=0' -and $ini[3] -eq 'RecoveryInterval=30' -and $ini[4] -eq 'FormatOnSave=1') "$e; $($ini -join ', ')"
        Stop-Ide $p

        $p = Start-Ide @('-c', $cfg)
        $main = Wait-IdeReady $p 'settings'
        $T = Open-ToolsPage $p $main
        & $check 'kept after a restart' ([LapisIde]::Text($T.Clangd) -eq $clangdExe -and [LapisIde]::Text($T.Recovery) -eq '30' -and (Get-Checked $T.Format) -and -not (Get-Checked $T.UseCMake)) "clangd '$([LapisIde]::Text($T.Clangd))', recovery '$([LapisIde]::Text($T.Recovery))'"
        [void][LapisIde]::SendMessage($T.Defaults, 0x00F5, [IntPtr]::Zero, [IntPtr]::Zero)
        Start-Sleep -Milliseconds 300
        & $check 'Defaults resets the page' ([LapisIde]::Text($T.Clangd) -eq '' -and [LapisIde]::Text($T.CMake) -eq '' -and [LapisIde]::Text($T.Recovery) -eq '15' -and -not (Get-Checked $T.Format) -and (Get-Checked $T.UseCMake)) "recovery '$([LapisIde]::Text($T.Recovery))'"
        [void][LapisIde]::PostMessage($T.Cancel, 0x00F5, [IntPtr]::Zero, [IntPtr]::Zero)
        Start-Sleep 1
        & $check 'Cancel stores nothing' ((Get-IniLine 'RecoveryInterval') -eq 'RecoveryInterval=30') (Get-IniLine 'RecoveryInterval')
        # back to the defaults for the tests that follow
        $T = Open-ToolsPage $p $main
        [void][LapisIde]::SendMessage($T.Defaults, 0x00F5, [IntPtr]::Zero, [IntPtr]::Zero)
        $e = Submit-Tools $p $T
        & $check 'Defaults stored at OK' ($e -eq '' -and (Get-IniLine 'RecoveryInterval') -eq 'RecoveryInterval=15' -and (Get-IniLine 'FormatOnSave') -eq 'FormatOnSave=0' -and (Get-IniLine 'ClangdPath') -eq 'ClangdPath=""') "$e; $(Get-IniLine 'FormatOnSave')"
        if (-not (Test-Blocked $p 'settings')) {
            Stop-Ide $p
            Add-Result 'settings' $script:setOk ($steps -join '; ')
        }
    } catch {
        Add-Result 'settings' $false ("test error: $_; " + ($steps -join '; '))
    } finally { if (-not $p.HasExited) { Stop-Ide $p } } }
}

# ---- 14. vcpkg packages in .dev projects; the package manager --------------------------------
# A .dev project with vcpkg.json (fmt, nlohmann-json, OpenSSL): Rebuild installs the packages with the
# project's compiler set into vcpkg_installed\<compiler key>, then builds with their flags. One
# install folder per compiler (GCC/libstdc++ and Clang/libc++ libraries do not mix).
$devVcpkgFixture = Join-Path $Root 'tests\vcpkg\devproject'
$devVcache = Join-Path $Root 'third_party\vcpkg-binary-cache'

function Test-DevVcpkg([string]$Case, [string]$SetName) {
    New-Item -ItemType Directory -Force $devVcache | Out-Null
    $r = Invoke-ProjectBuild $Case $sets[$SetName] -CppFlags '-std=c++17' -Fixture $devVcpkgFixture -DevName 'Packages.dev' `
        -BuildSeconds 3000 -Env @{ VCPKG_DEFAULT_BINARY_CACHE = $devVcache }
    if (-not $r) { return $null }
    $exe = Join-Path $r.Dir 'Packages.exe'
    # The fixture may import libwinpthread-1.dll. Run it with its own
    # compiler's runtime even when the parent shell has no MinGW on PATH.
    $runtime = if ($SetName -match '^Clang') { 'llvm-mingw' } else { 'winlibs-gcc' }
    $savedPath = $env:PATH
    $runExit = $null
    try {
        $env:PATH = "$tc\$runtime\bin;$savedPath"
        $run = if (Test-Path $exe) {
            $text = (& $exe 2>&1) -join ' / '
            $runExit = $LASTEXITCODE
            $text
        } else { 'no Packages.exe' }
    } finally { $env:PATH = $savedPath }
    $roots = @(Get-ChildItem (Join-Path $r.Dir 'vcpkg_installed') -Directory -ErrorAction SilentlyContinue | ForEach-Object Name)
    $installed = $r.Log -match 'Installing the packages in vcpkg\.json'
    $kind = if ($SetName -match '^Clang') { '^clang-' } else { '^gcc-' }
    $ok = $r.Errors -eq 0 -and $installed -and $runExit -eq 0 -and $run -match 'lapis: 19 \+ 23 = 42' -and
        $run -match 'sha256\(abc\) = ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad' -and
        $run -match 'openssl major = 3' -and $roots.Count -eq 1 -and $roots[0] -match $kind
    Add-Result $Case $ok "errors=$($r.Errors); install step: $installed; exit: $runExit; install folder: $($roots -join ','); output: $run; rows: $($r.Rows -join ' / ')"
    if ($ok) { $r } else { $null }
}

if ('packages' -match $Only) {
    if (-not $haveVcpkg) {
        Add-Result 'packages' $false 'third_party\vcpkg\vcpkg.exe is missing: run scripts\fetch-vcpkg.ps1'
    } else {
        $rg = $null
        if ($gcc) { $rg = Test-DevVcpkg 'vcpkg-dev-gcc' $gcc }
        if ($clang) { [void](Test-DevVcpkg 'vcpkg-dev-clang' $clang) }
        if ($rg) {
            $dir = $rg.Dir
            $p = Start-Ide @('-c', $cfg, (Join-Path $dir 'Packages.dev')) @{ VCPKG_DEFAULT_BINARY_CACHE = $devVcache }
            $main = Wait-IdeReady $p 'packages-dialog'
            if ($main -ne [IntPtr]::Zero) { try {
                $steps = [System.Collections.Generic.List[string]]::new(); $script:pkgOk = $true
                $check = { param([string]$What, [bool]$Cond, [string]$Detail) $steps.Add("${What}: $(if ($Cond) {'ok'} else {"FAILED ($Detail)"})"); if (-not $Cond) { $script:pkgOk = $false } }
                # a second build installs nothing
                Invoke-Rebuild $main
                $log = Wait-BuildEnd $p $main 'packages-dialog' 600
                & $check 'second build installs nothing' ($log -and $log -notmatch 'Installing the packages' -and $log -match '- Errors: 0') ([regex]::Match("$log", '- Errors: \d+').Value)

                # Project (menu 4) > Packages (vcpkg) (item 4, before Project Options)
                $pm = [LapisIde]::GetSubMenu([LapisIde]::GetMenu($main), 4)
                $id = [int][LapisIde]::GetMenuItemID($pm, 4)
                [void][LapisIde]::PostMessage($main, 0x0111, [IntPtr]$id, [IntPtr]::Zero)
                $dlg = [IntPtr]::Zero
                $deadline = (Get-Date).AddSeconds(15)
                while ((Get-Date) -lt $deadline -and $dlg -eq [IntPtr]::Zero) {
                    Start-Sleep -Milliseconds 300
                    $w = [LapisIde]::TopWindows([uint32]$p.Id) | Where-Object { ($_ -split '\|')[1] -eq 'TPackagesForm' } | Select-Object -First 1
                    if ($w) { $dlg = [IntPtr][long](($w -split '\|')[0]) }
                }
                & $check 'Project > Packages opens the dialog' ($dlg -ne [IntPtr]::Zero) 'no TPackagesForm'
                $kids = [LapisIde]::Children($dlg)
                $h = { param($re) $x = $kids | Where-Object { $_ -match $re } | Select-Object -First 1; if ($x) { [IntPtr][long](($x -split '\|')[0]) } else { [IntPtr]::Zero } }
                $status = & $h '\|TPackageStatusLabel\|'; $deps = & $h '\|TProjectPackageList\|'; $avail = & $h '\|TAvailablePackageList\|'
                $search = & $h '\|TPackageSearchEdit\|'; $add = & $h '\|TButton\|Add$'; $remove = & $h '\|TButton\|Remove\.\.\.$'; $close = & $h '\|TButton\|Close$'
                $deadline = (Get-Date).AddSeconds(90)
                while ((Get-Date) -lt $deadline -and [LapisIde]::Text($status) -notmatch '^\d+ packages available') { Start-Sleep -Milliseconds 500 }
                & $check 'the port list loads in the background' ([LapisIde]::Text($status) -match '^(\d+) packages available' -and [int]$Matches[1] -gt 1000) ([LapisIde]::Text($status))
                $rows = @([LapisIde]::ListViewRows($deps, 4))
                & $check 'the project packages are installed' ($rows.Count -eq 3 -and @($rows | Where-Object { $_ -match '^(fmt|nlohmann-json|openssl) \| [^|]+ \| [^|]+ \| installed$' }).Count -eq 3) ($rows -join ' / ')
                [LapisIde]::SetText($search, 'zlib')
                Start-Sleep -Milliseconds 800
                $arows = @([LapisIde]::ListViewRows($avail, 3))
                & $check 'search puts the exact name first' ($arows.Count -ge 1 -and $arows[0] -match '^zlib \| ') ("$($arows.Count) rows; first: $($arows | Select-Object -First 1)")
                [void][LapisIde]::PostMessage($add, 0x00F5, [IntPtr]::Zero, [IntPtr]::Zero)
                $deadline = (Get-Date).AddSeconds(900)
                while ((Get-Date) -lt $deadline -and [LapisIde]::Text($status) -notmatch '^Adding zlib: (done|vcpkg failed|stopped)') { Start-Sleep 1 }
                $manifest = Get-Content (Join-Path $dir 'vcpkg.json') -Raw
                $rows = @([LapisIde]::ListViewRows($deps, 4))
                & $check 'Add puts zlib in vcpkg.json and installs it' ([LapisIde]::Text($status) -match '^Adding zlib: done' -and $manifest -match '"zlib"' -and @($rows | Where-Object { $_ -match '^zlib \| .* \| installed$' }).Count -eq 1) "$([LapisIde]::Text($status)); $($rows -join ' / ')"
                $zi = [array]::IndexOf(@($rows | ForEach-Object { ($_ -split ' \| ')[0] }), 'zlib')
                [LapisIde]::SelectListViewRows($deps, @($zi))
                Start-Sleep -Milliseconds 300
                [void][LapisIde]::PostMessage($remove, 0x00F5, [IntPtr]::Zero, [IntPtr]::Zero)
                $confirm = $null
                $deadline = (Get-Date).AddSeconds(10)
                while ((Get-Date) -lt $deadline -and -not $confirm) { Start-Sleep -Milliseconds 300; $confirm = Get-IdeDialogs $p | Select-Object -First 1 }
                & $check 'Remove asks first' ([bool]$confirm) 'no confirmation'
                if ($confirm) { [void](Invoke-DialogButton $confirm '&?Yes' 6) }
                $deadline = (Get-Date).AddSeconds(600)
                while ((Get-Date) -lt $deadline -and [LapisIde]::Text($status) -notmatch '^Removing zlib: (done|vcpkg failed|stopped)') { Start-Sleep 1 }
                $manifest = Get-Content (Join-Path $dir 'vcpkg.json') -Raw
                $rows = @([LapisIde]::ListViewRows($deps, 4))
                $zh = @(Get-ChildItem (Join-Path $dir 'vcpkg_installed') -Recurse -Filter 'zlib.h' -ErrorAction SilentlyContinue)
                & $check 'Remove takes zlib out of vcpkg.json and uninstalls it' ([LapisIde]::Text($status) -match '^Removing zlib: done' -and $manifest -notmatch 'zlib' -and $rows.Count -eq 3 -and $zh.Count -eq 0) "$([LapisIde]::Text($status)); zlib.h files: $($zh.Count); $($rows -join ' / ')"
                [void][LapisThemeShot]::ModeColor($dlg, $dlg, (Join-Path $out 'packages-dialog.png'))   # for a person to look at
                [void][LapisIde]::PostMessage($close, 0x00F5, [IntPtr]::Zero, [IntPtr]::Zero)
                Start-Sleep 1
                & $check 'Close closes it' (-not ([LapisIde]::TopWindows([uint32]$p.Id) | Where-Object { ($_ -split '\|')[1] -eq 'TPackagesForm' })) 'still open'
                if (-not (Test-Blocked $p 'packages-dialog')) {
                    Stop-Ide $p
                    Add-Result 'packages-dialog' $script:pkgOk ($steps -join '; ')
                }
            } catch {
                Add-Result 'packages-dialog' $false ("test error: $_; " + ($steps -join '; '))
            } finally { if (-not $p.HasExited) { Stop-Ide $p } } }
        }
    }
}

# ---- 15. clangd: Find References, Rename Symbol, signature help ------------------------------
# The last two items of the Search menu (classic menu: Search = 2) are Find References and Rename Symbol
function Get-SearchMenuIds([IntPtr]$Main) {
    $m = [LapisIde]::GetSubMenu([LapisIde]::GetMenu($Main), 2)
    @(0..60 | ForEach-Object { [LapisIde]::GetMenuItemID($m, $_) } | Where-Object { $_ -ne [uint32]::MaxValue -and $_ -ne 0 })
}

function Get-ToolTipText([Diagnostics.Process]$P) {
    $tip = [LapisIde]::TopWindows([uint32]$P.Id) | Where-Object { ($_ -split '\|')[1] -eq 'TCodeToolTip' -and [LapisIde]::IsWindowVisible([IntPtr][long](($_ -split '\|')[0])) } | Select-Object -First 1
    if ($tip) { [LapisIde]::Text([IntPtr][long](($tip -split '\|')[0])) } else { '' }
}

if ('clangdnav' -match $Only -and $gcc) {
    Set-CurrentCompilerSet $sets[$gcc]
    $dir = Join-Path $out 'work-clangdnav'
    New-Item -ItemType Directory $dir | Out-Null
    $header = Join-Path $dir 'shapes.h'
    $headerText = "#pragma once`r`nstruct Shape {`r`n    int width, height;`r`n    int area() const { return width * height; }`r`n};`r`n"
    [IO.File]::WriteAllText($header, $headerText)
    $file = Join-Path $dir 'main.cpp'
    $mainLines = @('#include "shapes.h"', 'int scale(int value, int factor) { return value * factor; }', 'int main() {',
        '    Shape s{2, 3};', '    int total = s.area() + s.area();', '    total += 1;', '    return total;', '}')
    $mainText = ($mainLines -join "`r`n") + "`r`n"
    [IO.File]::WriteAllText($file, $mainText)
    $log = Join-Path $out 'clangdnav-lsp.log'
    $p = Start-Ide @('-c', $cfg, $header, $file) @{ LAPIS_LSP_LOG = $log }
    $main = Wait-IdeReady $p 'clangdnav'
    $steps = @(); $script:navOk = $true
    $check = { param($Name, [bool]$Ok, $Detail) $script:steps += "${Name}: $(if ($Ok) { 'ok' } else { "FAILED ($Detail)" })"; if (-not $Ok) { $script:navOk = $false } }
    if ($main -ne [IntPtr]::Zero) { try {
        $st = Wait-StatusText $p $main 'clangdnav' '^clangd: no problems' 90
        $title = (Get-Process -Id $p.Id).MainWindowTitle
        & $check 'main.cpp is active and clean' ($st -and $title -match 'main\.cpp') "status '$st', title '$title'"
        $editor = Get-IdeEditorWindow $main
        $g = Measure-EditorGrid $main $editor
        if (-not $g) { throw 'could not map editor pixels to lines/columns' }
        $clickAt = { param($line, $col) [LapisWin]::ClickAt($editor, [int]($g.X0 + ($col - 2) * $g.W + $g.W / 2), [int]($g.Y0 + ($line - 2) * $g.H + $g.H / 2)); Start-Sleep -Milliseconds 200 }
        $ids = Get-SearchMenuIds $main
        $refId = $ids[-2]; $renameId = $ids[-1]

        # Find References on "area" (line 5, columns 19-22): its declaration in shapes.h and two uses
        & $clickAt 5 20
        [void][LapisIde]::PostMessage($main, 0x0111, [IntPtr][int]$refId, [IntPtr]::Zero)
        $deadline = (Get-Date).AddSeconds(20); $rows = @()
        while ((Get-Date) -lt $deadline -and $rows.Count -lt 3) { Start-Sleep -Milliseconds 300; $rows = @(Get-FindRows $main $dir) }
        $summary = ($rows | ForEach-Object { $c = $_ -split ' \| '; "$(Split-Path $c[3] -Leaf):$($c[1]):$($c[2])" }) -join ', '
        & $check 'Find References lists the declaration and both uses' ($summary -eq 'main.cpp:5:19, main.cpp:5:30, shapes.h:4:9') $summary
        & $check 'the status bar counts them' ((Get-IdeStatusText $main 3) + (Get-IdeStatusText $main 4) + (Get-IdeStatusText $main 2) -match '3 use\(s\) of area') "'$(Get-IdeStatusText $main 3)'"

        # Rename Symbol: area -> surface, in both open files; nothing is saved
        & $clickAt 5 20
        [void][LapisIde]::PostMessage($main, 0x0111, [IntPtr][int]$renameId, [IntPtr]::Zero)
        $asked = Complete-InputQuery $p @('surface')
        & $check 'Rename asks for the new name' $asked 'no input dialog'
        $deadline = (Get-Date).AddSeconds(20); $text = ''
        while ((Get-Date) -lt $deadline -and $text -notmatch 'surface') { Start-Sleep -Milliseconds 300; $text = [LapisIde]::Text($editor) }
        $line5 = (($text -split "`r?`n") + @('', '', '', '', ''))[4]
        & $check 'main.cpp is renamed in the editor' ($line5 -eq '    int total = s.surface() + s.surface();') "'$line5'"
        $hdrEditor = @([LapisIde]::Children($main) | Where-Object { ($_ -split '\|')[1] -match 'SynEdit' } | ForEach-Object { [IntPtr][long](($_ -split '\|')[0]) } |
            Where-Object { [LapisIde]::Text($_) -match 'struct Shape' })
        $hdrText = if ($hdrEditor.Count) { [LapisIde]::Text($hdrEditor[0]) } else { '' }
        & $check 'shapes.h is renamed in its editor' ($hdrText -match 'int surface\(\) const') "editors with the header: $($hdrEditor.Count); $(($hdrText -split "`r?`n")[3])"
        & $check 'nothing is written to disk' ([IO.File]::ReadAllText($header) -eq $headerText -and [IO.File]::ReadAllText($file) -eq $mainText) 'a file changed on disk'

        # Signature help: type "scale(" at the end of line 6; clangd's label ends in "-> int"
        & $clickAt 6 ($mainLines[5].Length + 1)
        foreach ($ch in [char[]]' scale(') { [void][LapisWin]::SendMessage($editor, 0x0102, [IntPtr][int]$ch, [IntPtr]1); Start-Sleep -Milliseconds 60 }
        $deadline = (Get-Date).AddSeconds(15); $tip = ''
        while ((Get-Date) -lt $deadline -and $tip -notmatch '->') { Start-Sleep -Milliseconds 300; $tip = Get-ToolTipText $p }
        & $check 'the argument tip shows clangd''s signature' ($tip -match 'scale\(int value, int factor\) -> int') "'$tip'"
        $lsp = if (Test-Path $log) { Get-Content $log -Raw } else { '' }
        & $check 'clangd was asked' ($lsp -match 'textDocument/references' -and $lsp -match 'textDocument/rename' -and $lsp -match 'textDocument/signatureHelp') 'missing requests in the LSP log'
        if (-not (Test-Blocked $p 'clangdnav')) {
            Stop-Ide $p
            Add-Result 'clangdnav' $script:navOk ($steps -join '; ')
        }
    } catch {
        Add-Result 'clangdnav' $false ("test error: $_; " + ($steps -join '; '))
    } finally { if (-not $p.HasExited) { Stop-Ide $p } } }
}

# ---- 16. Theme sync: choosing a Lapis style in Environment Options switches the Lapis editor colours
if ('themesync' -match $Only) {
    Set-IniValue 'Options' 'Style' '0'
    $file = Join-Path $out 'work-themesync\a.cpp'
    New-Item -ItemType Directory (Split-Path $file) -Force | Out-Null
    [IO.File]::WriteAllText($file, "int main() { return 0; }`r`n")
    $p = Start-Ide @('-c', $cfg, $file)
    $main = Wait-IdeReady $p 'themesync'
    $steps = @(); $script:tsOk = $true
    $check = { param($Name, [bool]$Ok, $Detail) $script:steps += "${Name}: $(if ($Ok) { 'ok' } else { "FAILED ($Detail)" })"; if (-not $Ok) { $script:tsOk = $false } }
    if ($main -ne [IntPtr]::Zero) { try {
        # Tools (menu 6) > Environment Options (item 1); under a style the menu bar has no Win32 menu,
        # so the command id is taken now, in the classic look
        $envId = [int][LapisIde]::GetMenuItemID([LapisIde]::GetSubMenu([LapisIde]::GetMenu($main), 6), 1)
        $pick = {
            param([int]$Index, [string]$Png)
            [void][LapisIde]::PostMessage($main, 0x0111, [IntPtr]$envId, [IntPtr]::Zero)
            $dlg = Wait-TopWindow $p 'TEnviroForm'
            if ($dlg -eq [IntPtr]::Zero) { return 'no Environment Options' }
            $lb = [LapisIde]::Children($dlg) | Where-Object { ($_ -split '\|')[1] -eq 'TListBox' } | ForEach-Object { [IntPtr][long](($_ -split '\|')[0]) } |
                Where-Object { [int][LapisIde]::SendMessage($_, 0x018B, [IntPtr]::Zero, [IntPtr]::Zero) -eq 11 } | Select-Object -First 1   # LB_GETCOUNT
            if (-not $lb) { return 'no style list' }
            [void][LapisIde]::SendMessage($lb, 0x0186, [IntPtr]$Index, [IntPtr]::Zero)   # LB_SETCURSEL
            Send-Click (Get-Kid $dlg '\|TBitBtn\|&?OK$')
            $deadline = (Get-Date).AddSeconds(20)
            while ((Get-Date) -lt $deadline -and ([LapisIde]::TopWindows([uint32]$p.Id) | Where-Object { ($_ -split '\|')[1] -eq 'TEnviroForm' })) { Start-Sleep -Milliseconds 300 }
            Start-Sleep 2
            $asked = @(Get-IdeDialogs $p).Count
            if ($asked) { return "a question appeared ($asked)" }
            [LapisThemeShot]::ModeColor($main, (Get-IdeEditorWindow $main), (Join-Path $out $Png))
        }
        $dark = & $pick 10 'themesync-dark.png'
        & $check 'Lapis++ Dark brings the Lapis Dark editor colours (#0F1A2E)' ($dark -is [int] -and $dark -eq 0x0F1A2E) "$(if ($dark -is [int]) { Format-Rgb $dark } else { $dark })"
        # the choice was saved: a new start has the dark style and colours (the style's menu bar has no
        # Win32 menu, so the command id from the classic look is used again)
        Stop-Ide $p
        $iniStyle = (Get-Content (Join-Path $cfg 'devcpp.ini') | Where-Object { $_ -match '^Style=' } | Select-Object -First 1)
        & $check 'the style is saved' ($iniStyle -eq 'Style=10') "$iniStyle"
        $p = Start-Ide @('-c', $cfg, $file)
        $main = Wait-IdeReady $p 'themesync'
        if ($main -eq [IntPtr]::Zero) { throw 'blocked' }
        Start-Sleep 1
        $light = & $pick 9 'themesync-light.png'
        $rgb = if ($light -is [int]) { Get-Rgb $light } else { @(0, 0, 0) }
        & $check 'Lapis++ Light brings back the light editor colours' ($light -is [int] -and ($rgb[0] + $rgb[1] + $rgb[2]) / 3 -ge 200) "$(if ($light -is [int]) { Format-Rgb $light } else { $light })"
        if (-not (Test-Blocked $p 'themesync')) {
            Stop-Ide $p
            Add-Result 'themesync' $script:tsOk ($steps -join '; ')
        }
    } catch {
        Add-Result 'themesync' $false ("test error: $_; " + ($steps -join '; '))
    } finally { if (-not $p.HasExited) { Stop-Ide $p } } }
    Set-IniValue 'Options' 'Style' '0'
}

# ---- 17. Debugging a CMake project: Debug builds it, then debugs its executable --------------
# A library and an executable; Debug on main.cpp (not yet built) configures and builds with CMake,
# stops in main, steps into the library function, evaluates, steps out, and stops cleanly.
if ('debugcmake' -match $Only) {
    $gccDebug = $sets.Keys | Where-Object { $_ -match '^MinGW GCC 16\..* Debug$' } | Select-Object -First 1
    if ($gccDebug) {
        Set-CurrentCompilerSet $sets[$gccDebug]
        $dir = Join-Path $out 'work-debugcmake'; New-Item -ItemType Directory $dir | Out-Null
        [IO.File]::WriteAllText((Join-Path $dir 'CMakeLists.txt'), "cmake_minimum_required(VERSION 3.20)`nproject(dbgcm CXX)`nadd_library(calc STATIC calc.cpp)`nadd_executable(app main.cpp)`ntarget_link_libraries(app calc)`n")
        [IO.File]::WriteAllText((Join-Path $dir 'calc.cpp'), "// calc.cpp: a library source`r`nint triple(int v) {`r`n    int r = v * 3;`r`n    return r;`r`n}`r`n// end`r`n")
        $file = Join-Path $dir 'main.cpp'
        [IO.File]::WriteAllText($file, "#include <cstdio>`r`nint triple(int v);`r`nint main() {`r`n    int x = 14;`r`n    int y = triple(x);`r`n    std::printf(""%d\n"", y);`r`n    return 0;`r`n}`r`n")
        $p = Start-Ide @('-c', $cfg, $file)
        $main = Wait-IdeReady $p 'debug-cmake'
        $steps = [System.Collections.Generic.List[string]]::new(); $script:dcOk = $true
        $check = { param([string]$What, [bool]$Cond, [string]$Detail) $steps.Add("${What}: $(if ($Cond) {'ok'} else {"FAILED ($Detail)"})"); if (-not $Cond) { $script:dcOk = $false } }
        if ($main -ne [IntPtr]::Zero) { try {
            $waitAt = {
                param([string]$FileRe, [int]$Line, [int]$Seconds = 40)
                $deadline = (Get-Date).AddSeconds($Seconds)
                while ((Get-Date) -lt $deadline) {
                    Start-Sleep -Milliseconds 400
                    if (Test-Blocked $p 'debug-cmake') { throw 'blocked' }
                    $c = Get-Caret $main
                    if ($c -and $c[0] -eq $Line -and [LapisIde]::Title($main) -match $FileRe) { return "$($c[0])" }
                }
                "caret $((Get-Caret $main) -join ':') in '$([LapisIde]::Title($main))'"
            }
            Invoke-ExecuteMenu $main 19            # Debug, before any build
            $r = & $waitAt 'main\.cpp' 4 240
            & $check 'Debug builds with CMake and stops in main (line 4)' ($r -eq '4') $r
            $exe = Join-Path $dir 'build\lapis-*\app.exe'
            & $check 'the executable was built in the set''s CMake folder' ([bool](Get-ChildItem $exe -ErrorAction SilentlyContinue)) 'no app.exe'
            $panel = Get-PanelWith $main '&Next line'
            $btn = { param($re) $b = [LapisIde]::Children($panel) | Where-Object { $_ -match $re } | Select-Object -First 1; [void][LapisIde]::PostMessage([IntPtr][long](($b -split '\|')[0]), 0x00F5, [IntPtr]::Zero, [IntPtr]::Zero) }
            & $btn '\|TButton\|&Next line$'
            $r = & $waitAt 'main\.cpp' 5
            & $check 'Next line: line 5' ($r -eq '5') $r
            & $btn '\|TButton\|&?Into (function|line)$'
            $r = & $waitAt 'calc\.cpp' 3
            & $check 'Into function opens calc.cpp at line 3' ($r -eq '3') $r
            $evalCombo = Get-ChildOf $panel 'TComboBox'; $evalMemo = Get-ChildOf $panel 'TMemo'
            $waitEval = { param($re) $deadline = (Get-Date).AddSeconds(15); $x = ''
                while ((Get-Date) -lt $deadline) { $x = [LapisIde]::Text($evalMemo); if ($x -match $re) { return $x }; Start-Sleep -Milliseconds 300 }
                "TIMEOUT: $x" }
            Send-ComboLine $evalCombo 'v'
            $t = & $waitEval '^14$'
            & $check 'Evaluate v = 14 in the library' ($t -notmatch '^TIMEOUT') $t
            & $btn '\|TButton\|&?Skip function$'
            $r = & $waitAt 'main\.cpp' 5
            & $check 'Skip function returns to main' ($r -eq '5') $r
            & $btn '\|TButton\|&Next line$'
            $r = & $waitAt 'main\.cpp' 6
            Send-ComboLine $evalCombo 'y'
            $t = & $waitEval '^42$'
            & $check 'then y = 42 (line 6)' ($r -eq '6' -and $t -notmatch '^TIMEOUT') "$r; $t"
            Invoke-ExecuteMenu $main 21            # Stop Execution
            Start-Sleep 2
            $gdbLeft = @(Get-CimInstance Win32_Process -Filter "Name='gdb.exe'" | Where-Object { $_.ParentProcessId -eq $p.Id }).Count
            $appLeft = @(Get-Process -Name 'app' -ErrorAction SilentlyContinue).Count
            & $check 'Stop leaves no gdb or program' ($gdbLeft -eq 0 -and $appLeft -eq 0) "gdb $gdbLeft, app.exe $appLeft"
            if (-not (Test-Blocked $p 'debug-cmake')) {
                Stop-Ide $p
                Add-Result 'debug-cmake' $script:dcOk ($steps -join '; ')
            }
        } catch {
            if ("$_" -ne 'blocked') { Add-Result 'debug-cmake' $false ("test error: $_; " + ($steps -join '; ')) }
        } finally { if (-not $p.HasExited) { Stop-Ide $p } } }
    }
}

# ---- Report ---------------------------------------------------------------------------------
$md = @("# IDE acceptance results", "", "exe: $Exe  ", "date: $(Get-Date -Format s)", "", "| Case | Result | Detail |", "|---|---|---|")
$md += $results | ForEach-Object { "| $($_.Case) | $(if ($_.Pass) { 'PASS' } else { 'FAIL' }) | $($_.Detail -replace '\|', '/') |" }
Set-Content (Join-Path $out 'results.md') $md -Encoding UTF8
$failed = @($results | Where-Object { -not $_.Pass }).Count
Write-Host "$($results.Count - $failed)/$($results.Count) passed. Report: $(Join-Path $out 'results.md')"
exit $failed
