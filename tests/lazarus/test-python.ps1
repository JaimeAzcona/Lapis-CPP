# Live Python checks in the widget host: real Python, Node and Pyright, one fresh settings
# folder per mode. Build EditorTests first. -Tools: the staged Tools\Python of the kit.
param([string]$Tools, [switch]$ProjectsOnly)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
Set-Location $root
if (!$Tools) {
    $kit = Get-ChildItem 'third_party\out\python-tools-1.1.414-24.24.0\stage-*\Tools\Python' -Directory -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if (!$kit) { throw 'Build the optional kit first: scripts\make-python-tools.ps1' }
    $Tools = $kit.FullName
}
$env:LAPIS_TEST_PYTHON_TOOLS = $Tools
$exe = Join-Path $root 'third_party\out\EditorTests\EditorTests.exe'
$failed = @()
$modes = if ($ProjectsOnly) { @('python-projects','pyright') } else { @('python-editor','python-environment','python-run','pyright','python-projects','python-usability') }
foreach ($mode in $modes) {
    $cfg = Join-Path $root ('third_party\out\check-' + [guid]::NewGuid().ToString('N'))
    [void][IO.Directory]::CreateDirectory($cfg)
    Write-Host "== $mode ($cfg)"
    # A stuck modal dialog must not hang the suite: five minutes per mode.
    $out = Join-Path $cfg 'output.txt'
    $child = Start-Process $exe -ArgumentList @("--$mode", '-c', ('"' + $cfg + '"')) -NoNewWindow -PassThru `
        -RedirectStandardOutput $out -WorkingDirectory $root
    $null = $child.Handle # Windows PowerShell 5.1 reports ExitCode only with a cached handle
    if (!$child.WaitForExit(300000)) {
        $child.Kill()
        $failed += "$mode (timed out)"
    } elseif ($child.ExitCode -ne 0) { $failed += $mode }
    Get-Content -LiteralPath $out
}
if ($failed.Count) { throw "Failed Python modes: $($failed -join ', ')" }
