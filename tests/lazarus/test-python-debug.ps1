# Offline M7 release scenarios. Invoke from a fresh PowerShell process.
param(
    [Parameter(Mandatory)][ValidateSet('widgets','security','live')][string]$Mode,
    [Parameter(Mandatory)][string]$Interpreter,
    [Parameter(Mandatory)][string]$Kit
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
if (!(Test-Path -LiteralPath $Interpreter -PathType Leaf)) { throw "Missing Python interpreter: $Interpreter" }
if (!(Test-Path -LiteralPath $Kit -PathType Container)) { throw "Missing offline debugger kit: $Kit" }
$Interpreter = (Resolve-Path -LiteralPath $Interpreter).Path
$Kit = (Resolve-Path -LiteralPath $Kit).Path
foreach ($item in 'adapter.py','debuggee.py','native\debugpy\__init__.py','universal\debugpy\__init__.py') {
    if (!(Test-Path -LiteralPath (Join-Path $Kit $item) -PathType Leaf)) {
        throw "Incomplete offline debugpy kit: missing $item in $Kit"
    }
}
& $Interpreter -I -S -c 'import sys, sysconfig; assert sys.implementation.name == ''cpython'' and sys.version_info[:2] == (3, 14) and sysconfig.get_platform() == ''win-amd64'' and sys._is_gil_enabled(); print(sys.version)'
if ($LASTEXITCODE) { throw 'Supply regular 64-bit Windows CPython 3.14 for the release tests.' }

$run = Join-Path $root ('third_party\out\debug-release-' + [guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($run)
Write-Host "Debugger $Mode evidence in $run"
$stdout = Join-Path $run 'stdout.log'
$stderr = Join-Path $run 'stderr.log'
$program = $Interpreter
if ($Mode -eq 'widgets') {
    $editor = Join-Path $root 'third_party\out\EditorTests\EditorTests.exe'
    if (!(Test-Path -LiteralPath $editor -PathType Leaf)) { throw 'Build EditorTests before the live widget scenario.' }
    # Give this run a private executable directory so the normal kit lookup exercises the staged bundle.
    $program = Join-Path $run 'EditorTests.exe'
    Copy-Item -LiteralPath $editor -Destination $program
    $destination = Join-Path $run 'Tools\PythonDebug\1.8.22'
    [void][IO.Directory]::CreateDirectory($destination)
    Get-ChildItem -LiteralPath $Kit | Copy-Item -Destination $destination -Recurse
    $one = Join-Path $run ('Python one ' + [char]0x00e9)
    $two = Join-Path $run 'Python two'
    foreach ($environment in $one,$two) {
        & $Interpreter -I -B -m venv --without-pip $environment
        if ($LASTEXITCODE) { throw "Could not create disposable interpreter in $environment" }
    }
    $env:LAPIS_M73_PYTHON_A = Join-Path $one 'Scripts\python.exe'
    $env:LAPIS_M73_PYTHON_B = Join-Path $two 'Scripts\python.exe'
    $env:LAPIS_M73_LIVE = '1'
    $config = Join-Path $run 'config'
    $arguments = @('--python-debug','-c',('"' + $config + '"'),'--require-live')
    $completed = '(?m)^LIVE PYTHON DEBUG SUITE COMPLETED\r?$'
} else {
    $fixture = Join-Path $PSScriptRoot "python-debug-$Mode.py"
    $arguments = @('-I','-B',('"' + $fixture + '"'),('"' + $Kit + '"'))
    $completed = if ($Mode -eq 'security') {
        '(?m)^[1-9][0-9]* offline security checks passed\r?$'
    } else {
        '(?m)^[1-9][0-9]* live Python debug checks passed\r?$'
    }
}
$launch = @{
    FilePath = $program; ArgumentList = $arguments; NoNewWindow = $true; PassThru = $true
    WorkingDirectory = $root; RedirectStandardOutput = $stdout; RedirectStandardError = $stderr
}
$child = Start-Process @launch
$null = $child.Handle
$finished = $child.WaitForExit(300000)
if (!$finished) {
    $child.Kill()
    $child.WaitForExit()
}
$output = Get-Content -LiteralPath $stdout -Raw
Write-Host $output
Get-Content -LiteralPath $stderr | Write-Host
if (!$finished) { throw "Debugger $Mode timed out." }
if ($child.ExitCode -ne 0) { throw "Debugger $Mode exited $($child.ExitCode)." }
if ([string]::IsNullOrWhiteSpace($output) -or ![regex]::IsMatch($output,$completed)) {
    throw "Debugger $Mode did not report live completion."
}
if ($Mode -eq 'widgets') {
    $physical = [regex]::Matches($output,'(?m)^INPUT physical ').Count
    $physicalSkips = [regex]::Matches($output,'(?m)^SKIP physical ').Count
    $fallbacks = [regex]::Matches($output,'(?m)^FALLBACK ').Count
    $checks = [regex]::Matches($output,'(?m)^PASS ').Count
    Write-Host "Live widget checks: $checks passed"
    Write-Host "Physical input delivered: $physical; physical input skipped: $physicalSkips; simulated input paths exercised: $fallbacks"
}
Write-Host "Debugger $Mode completed (exit 0)"
