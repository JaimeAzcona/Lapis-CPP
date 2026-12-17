# Run from PowerShell 5.1. The portable option tests an already staged distribution.
# -IncludePython requires the staged Pyright and debugpy kits and a CPython 3.14 executable.
param(
    [switch]$IncludeVcpkg, [switch]$Portable, [switch]$IncludePython,
    [string]$PythonDebugInterpreter, [string]$PythonDebugKit
)
$ErrorActionPreference = 'Stop'
if ($IncludePython -and (!$PythonDebugInterpreter -or !$PythonDebugKit)) {
    throw 'The Python release matrix requires -PythonDebugInterpreter and -PythonDebugKit.'
}
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$logs = Join-Path $root ('third_party\out\regression-' + [guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($logs)
$results = Join-Path $logs 'results.txt'
Write-Host "Logs in $logs"
$failed = [Collections.Generic.List[string]]::new()
function Invoke-Scenario([string]$name, [string]$file, [string[]]$options) {
    $path = Join-Path $logs ($name + '.log')
    $scriptPath = Join-Path $root $file
    if (!(Test-Path -LiteralPath $scriptPath)) { throw "Missing $scriptPath" }
    # Preserve native stderr in the log. Assertions fail the child shell.
    $ErrorActionPreference = 'Continue'
    & powershell.exe -NoProfile -NonInteractive -File $scriptPath @options *> $path
    $code = $LASTEXITCODE
    $ErrorActionPreference = 'Stop'
    if ($code -ne 0) {
        $failed.Add($name)
        $line = "FAIL $name (exit $code)"
        Get-Content -LiteralPath $path -Tail 12 | Out-Host
    } else {
        $line = "PASS $name (exit 0)"
    }
    Add-Content -LiteralPath $results -Value $line
    Write-Host $line
}
$build = 'scripts\build-lazarus.ps1'
Invoke-Scenario 'core' $build @('-Target','Core','-Toolchains')
if (!$failed.Contains('core')) {
    Invoke-Scenario 'terminal-backend' 'tests\lazarus\test-terminal-backend.ps1' @()
}
$oldTrace = $env:LAPIS_LSP_LOG
try {
    $env:LAPIS_LSP_LOG = Join-Path $logs 'clangd.log'
    Invoke-Scenario 'widgets' $build @('-Target','EditorTests','-Toolchains')
} finally {
    $env:LAPIS_LSP_LOG = $oldTrace
}
if ($Portable) {
    $ide = Join-Path $root 'dist\Lapis++-Lazarus\devcpp.exe'
} else {
    Invoke-Scenario 'build' $build @('-Target','IDE')
    if ($failed.Contains('build')) { throw 'IDE build failed. Refusing to test a stale binary.' }
    $ide = Join-Path $root 'third_party\out\IDE\devcpp.exe'
}
$exe = @('-Exe', (Resolve-Path -LiteralPath $ide).Path)
Invoke-Scenario 'terminal-ui' 'tests\lazarus\test-terminal.ps1' $exe
$ui = 'tests\lazarus\test-lcl.ps1'
Invoke-Scenario 'cmake' $ui $exe
Invoke-Scenario 'project' $ui ($exe + @('-Fixture','Dev'))
Invoke-Scenario 'project-options' $ui ($exe + @('-Fixture','Dev','-WithCompilerOptions'))
Invoke-Scenario 'new-project' $ui ($exe + @('-Fixture','NewProject'))
foreach ($case in 'console','recovery','git','options','window','theme','diagnostics','debug','external','tools','productivity') {
    if ($case -eq 'recovery' -and $failed.Contains('widgets')) {
        $failed.Add('recovery (needs widget build)')
        continue
    }
    Invoke-Scenario $case "tests\lazarus\test-$case.ps1" $exe
}
Invoke-Scenario 'debug-cmake' 'tests\lazarus\test-debug.ps1' ($exe + @('-CMake'))
if ($IncludeVcpkg) {
    Invoke-Scenario 'cmake-packages' $ui ($exe + @('-Fixture','CMakePackages'))
    Invoke-Scenario 'project-packages' $ui ($exe + @('-Fixture','Packages'))
}
if ($IncludePython) {
    Invoke-Scenario 'python-console' 'tests\lazarus\test-python-console.ps1' $exe
    $debugArgs = @('-Interpreter',$PythonDebugInterpreter,'-Kit',$PythonDebugKit)
    if ($failed.Contains('widgets')) {
        $failed.Add('python (needs widget build)')
        $failed.Add('python-debug-widgets (needs widget build)')
    } else {
        Invoke-Scenario 'python' 'tests\lazarus\test-python.ps1' @()
        Invoke-Scenario 'python-debug-widgets' 'tests\lazarus\test-python-debug.ps1' ($debugArgs + @('-Mode','widgets'))
    }
    Invoke-Scenario 'python-packages-offline' 'tests\lazarus\test-python-packages.ps1' @()
    Invoke-Scenario 'python-debug-security' 'tests\lazarus\test-python-debug.ps1' ($debugArgs + @('-Mode','security'))
    Invoke-Scenario 'python-debug-live' 'tests\lazarus\test-python-debug.ps1' ($debugArgs + @('-Mode','live'))
}
if ($failed.Count) { throw "Failed scenarios in $logs. $($failed -join ', ')" }
Write-Host "All $(@(Get-Content -LiteralPath $results).Count) selected scenarios passed."
