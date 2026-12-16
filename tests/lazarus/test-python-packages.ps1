$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
Set-Location $root
$python = $env:LAPIS_TEST_PYTHON
if (!$python) {
    # Prefer a real per-user Python installation over the WindowsApps execution alias.
    $candidates = @()
    $localRoots = @($env:LOCALAPPDATA, (Join-Path $env:USERPROFILE 'AppData\Local')) | Select-Object -Unique
    foreach ($localRoot in $localRoots) {
        $localPython = Join-Path $localRoot 'Python'
        if (Test-Path -LiteralPath $localPython) {
            $candidates += Get-ChildItem -LiteralPath $localPython -Directory -Filter 'pythoncore-*' -ErrorAction SilentlyContinue |
                ForEach-Object { Join-Path $_.FullName 'python.exe' }
        }
    }
    foreach ($localRoot in $localRoots) {
        $candidates += Get-ChildItem (Join-Path $localRoot 'Programs\Python') -Directory -Filter 'Python*' -ErrorAction SilentlyContinue |
            ForEach-Object { Join-Path $_.FullName 'python.exe' }
    }
    $python = $candidates | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
}
if (!$python) { $python = (Get-Command python.exe -ErrorAction Stop).Source }
$python = (Resolve-Path -LiteralPath $python).Path
if ($python -match '\\WindowsApps\\') { throw 'Select an installed Python executable with LAPIS_TEST_PYTHON.' }
& $python -I (Join-Path $PSScriptRoot 'python-packages-live.py')
if ($LASTEXITCODE -ne 0) { throw "Offline Python package tests failed with exit $LASTEXITCODE" }
