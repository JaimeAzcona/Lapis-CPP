# Opens and closes Spiderweb 20 times in the real IDE while a UI Automation
# client listens to the canvas, as a screen reader does, then exits the IDE with
# the graph shown and the client still listening. The memory harness has no such
# client, so it never creates the canvas's provider. Runs on a hidden desktop.
param([string]$Exe, [string]$OutputDir, [switch]$Inside)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
if (!$Exe) { $Exe = Join-Path $root 'third_party\out\IDE\devcpp.exe' }
$Exe = (Resolve-Path -LiteralPath $Exe).Path
if (!$OutputDir) { $OutputDir = Join-Path $root ('third_party\out\spider-listener-' + [guid]::NewGuid().ToString('N')) }
$OutputDir = [IO.Path]::GetFullPath($OutputDir)
if (!$Inside) {
    if (Test-Path -LiteralPath $OutputDir) { throw "Use a fresh output directory: $OutputDir" }
    [void][IO.Directory]::CreateDirectory($OutputDir)
    $runner = Join-Path $OutputDir 'HiddenDesktop.exe'
    Add-Type -Path (Join-Path $PSScriptRoot 'HiddenDesktop.cs') -OutputAssembly $runner -OutputType ConsoleApplication
    & $runner 150 "powershell.exe -NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`" -Inside -Exe `"$Exe`" -OutputDir `"$OutputDir`""
    exit $LASTEXITCODE
}
Import-Module (Join-Path $root 'tests\ide\IdeDriver.psm1') -Force
Add-Type -Path (Join-Path $PSScriptRoot 'IdeInput.cs') -ReferencedAssemblies System.Drawing, UIAutomationClient, UIAutomationTypes
Add-Type -Namespace Native -Name Gui -MemberDefinition '[DllImport("user32.dll")] public static extern int GetGuiResources(IntPtr process, int kind);'
[IdeInput]::UsePixels()
$script:failed = 0
function Check([bool]$ok, [string]$what) {
    if ($ok) { "PASS $what" } else { $script:failed++; "FAIL $what" }
}
function Wait-For([scriptblock]$test, [int]$ms = 5000) {
    $end = [DateTime]::UtcNow.AddMilliseconds($ms)
    do { if (& $test) { return $true }; Start-Sleep -Milliseconds 40 } until ([DateTime]::UtcNow -gt $end)
    $false
}

$demo = Join-Path $OutputDir 'demo'; $profile_ = Join-Path $OutputDir 'profile'
foreach ($d in $demo, $profile_) { [void][IO.Directory]::CreateDirectory($d) }
[IO.File]::WriteAllText("$demo\main.cpp", "int main() { return 0; }`r`n")
[IO.File]::WriteAllText("$demo\helper.cpp", "int add(int a, int b) { return a + b; }`r`n")
[IO.File]::WriteAllLines("$demo\Listen.dev", @('[Project]', 'Name=Listen', 'UnitCount=2', 'Type=1',
    '[Unit1]', 'FileName=main.cpp', 'Folder=App', '[Unit2]', 'FileName=helper.cpp', 'Folder=Library'))
[IO.File]::WriteAllLines("$profile_\devcpp.ini", @('[Options]', 'UseClangd=0', 'UseCMake=0', '[Python]', 'UsePyright=0'))

$p = Start-Process $Exe -ArgumentList "-c `"$profile_`" `"$demo\Listen.dev`"" -WorkingDirectory $demo -PassThru
try {
    $null = $p.Handle
    $script:main = [IntPtr]::Zero
    [void](Wait-For { $w = [LapisIde]::TopWindows($p.Id) | Where-Object { $_ -match 'main\.cpp - Lapis\+\+' } | Select-Object -First 1
        if ($w) { $script:main = [IntPtr][long]($w -split '\|')[0]; $true } } 20000)
    if ($main -eq [IntPtr]::Zero) { throw 'The IDE did not open' }
    [void][IdeInput]::SetForegroundWindow($main)
    Start-Sleep -Milliseconds 800

    function Close-Button {
        [IdeInput]::Children($main) | Where-Object { [IdeInput]::Title($_) -eq 'Close Spiderweb' -and [IdeInput]::IsWindowVisible($_) } | Select-Object -First 1
    }
    # Opens the graph, listens, selects and asks for the membership.
    function Open-Listened {
        Invoke-IdeMenu $main '^View > Spiderweb$' | Out-Null
        if (!(Wait-For { $script:canvas = [IdeInput]::Focus($main); (Close-Button) -and [IdeInput]::Title($canvas) -match 'Workspace structure|, file|contains' })) { throw 'The graph did not open' }
        Start-Sleep -Milliseconds 250
        [IdeInput]::Listen($canvas)
        [void][IdeInput]::Heard()
        foreach ($key in 0x25, 0x27, 0x20) { [IdeInput]::Key($main, $key, $false, $false, $false); Start-Sleep -Milliseconds 60 }
        Wait-For { [IdeInput]::Heard() -match ' contains ' } 2000
    }
    $heard = 0
    $rows = foreach ($cycle in 1..20) {
        if (Open-Listened) { $heard++ }
        $gone = $canvas
        [void][LapisIde]::PostMessage((Close-Button), 0xF5, [IntPtr]::Zero, [IntPtr]::Zero)
        if (!(Wait-For { !(Close-Button) -and [IdeInput]::Class($gone) -eq '' })) { throw "The graph did not close in cycle $cycle" }
        [System.Windows.Automation.Automation]::RemoveAllEventHandlers()
        # The worker is reaped about 0.7 s after the tab closes.
        Start-Sleep -Milliseconds 1200
        $p.Refresh()
        [pscustomobject]@{ Cycle = $cycle; Private = $p.PrivateMemorySize64; Handles = $p.HandleCount; Threads = $p.Threads.Count
            Gdi = [Native.Gui]::GetGuiResources($p.Handle, 0); User = [Native.Gui]::GetGuiResources($p.Handle, 1) }
    }
    $rows | Export-Csv -LiteralPath "$OutputDir\cycles.csv" -NoTypeInformation
    $rows | Format-Table | Out-String | Write-Output
    Check ($heard -eq 20) "the membership was announced in $heard of 20 openings"
    # The first cycles fill caches that stay for the session.
    foreach ($kind in 'Handles', 'Threads', 'Gdi', 'User') {
        $early = ($rows[2..6] | Measure-Object $kind -Maximum).Maximum
        $late = ($rows[15..19] | Measure-Object $kind -Minimum).Minimum
        Check ($late -le $early) "$kind do not grow from cycles 3-7 (at most $early) to cycles 16-20 (at least $late)"
    }
    $growth = ($rows[19].Private - $rows[2].Private) / 1MB
    Check ($growth -le 5) ('private memory grew {0:0.00} MiB from cycle 3 to 20, limit 5' -f $growth)

    [void](Open-Listened)
    $timer = [Diagnostics.Stopwatch]::StartNew()
    [void][LapisIde]::PostMessage($main, 0x10, [IntPtr]::Zero, [IntPtr]::Zero)
    $done = $p.WaitForExit(8000)
    Check ($done -and $p.ExitCode -eq 0) "the IDE exits normally with the graph shown and a listener attached ($($timer.ElapsedMilliseconds) ms, code $(if ($done) { $p.ExitCode } else { 'none' }))"
} finally { if (!$p.HasExited) { $p.Kill() } }
"$script:failed failed. Evidence in $OutputDir"
exit [int]($script:failed -gt 0)
