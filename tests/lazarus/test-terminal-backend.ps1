# Run after building CoreTests. ConPTY tests simulate missing exports on older Windows.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
& (Join-Path $root 'third_party\out\Core\CoreTests.exe') --terminal
if ($LASTEXITCODE -ne 0) { throw "Terminal backend tests failed ($LASTEXITCODE)" }
