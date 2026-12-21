# Run the native child behind an external deadline, including its RTL shutdown.
param(
    [Parameter(Mandatory)][ValidateSet('SlowIO','Host','Paint')][string]$Scenario,
    [Parameter(Mandatory)][string]$OutputDir,
    [ValidateRange(1,600000)][int]$TimeoutMs = 105000,
    [string]$Exe
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$output = [IO.Path]::GetFullPath($OutputDir)
if (Test-Path -LiteralPath $output) { throw "Use a fresh output directory: $output" }
[void][IO.Directory]::CreateDirectory($output)
if (!$Exe) { $Exe = Join-Path $root 'third_party\out\EditorTests\EditorTests.exe' }
$Exe = (Resolve-Path -LiteralPath $Exe).Path
$arguments = if ($Scenario -eq 'SlowIO') { '--spider-slow-io' } else {
    [void][IO.Directory]::CreateDirectory("$output\profile")
    [IO.File]::WriteAllLines("$output\profile\devcpp.ini", @(
        '[Options]', 'UseClangd=0', 'UseCMake=0', '[Python]', 'UsePyright=0'))
    $mode = if ($Scenario -eq 'Paint') { '--spider-paint' } else { '--spider-host' }
    $mode + ' -c "' + $output + '\profile"'
}
$options = @{
    FilePath = $exe
    ArgumentList = $arguments
    WorkingDirectory = $root
    WindowStyle = 'Hidden'
    RedirectStandardOutput = "$output\stdout.log"
    RedirectStandardError = "$output\stderr.log"
    PassThru = $true
}
$child = Start-Process @options
try {
    # Retain the Windows process handle before the child can exit. Windows
    # PowerShell otherwise sometimes leaves ExitCode empty after WaitForExit.
    $null = $child.Handle
    if (!$child.WaitForExit($TimeoutMs)) {
        # The watchdog fails and releases its handle. The child retains its
        # worker and can finish naturally if the I/O provider returns.
        "TIMEOUT pid=$($child.Id) deadline_ms=$TimeoutMs child_left_to_drain=true" |
            Tee-Object -FilePath "$output\watchdog.log"
        exit 124
    }
    $status = $child.ExitCode
    if ($null -eq $status) { throw "Could not read the exit code for PID $($child.Id)" }
    "EXIT pid=$($child.Id) code=$status deadline_ms=$TimeoutMs" |
        Tee-Object -FilePath "$output\watchdog.log"
    Get-Content -LiteralPath "$output\stdout.log"
    exit $status
} finally { $child.Dispose() }
