# Live Python checks in the widget host: real Python, Node and Pyright, one fresh settings
# folder per mode. Build EditorTests first. -Tools: the staged Tools\Python of the kit.
param([string]$Tools)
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
foreach ($mode in 'python-editor','python-environment','python-run','pyright','python-projects') {
    $cfg = Join-Path $root ('third_party\out\check-' + [guid]::NewGuid().ToString('N'))
    [void][IO.Directory]::CreateDirectory($cfg)
    Write-Host "== $mode ($cfg)"
    $ErrorActionPreference = 'Continue'
    & $exe "--$mode" -c $cfg
    $code = $LASTEXITCODE
    $ErrorActionPreference = 'Stop'
    if ($code) { $failed += $mode }
}
if ($failed.Count) { throw "Failed Python modes: $($failed -join ', ')" }
