# Exercise the production DAP breakpoint model without opening a window.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$sdk = Join-Path $root 'third_party\lazarus\sdk\{app}'
$out = Join-Path $root ('third_party\out\breakpoints-' + [guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($out)
$cpu = 'x86_64-win64'
$options = @(
    "-Fu$root\Source\Lazarus", "-Fu$root\Source",
    "-Fu$sdk\lcl\units\$cpu", "-Fu$sdk\lcl\units\$cpu\nogui",
    "-Fu$sdk\components\synedit\units\$cpu\nogui",
    "-Fu$sdk\components\lazutils\lib\$cpu", "-Fu$sdk\packager\units\$cpu",
    "-FU$out", "-FE$out", '-FcUTF8'
)
& "$sdk\fpc\3.2.2\bin\$cpu\fpc.exe" @options "$PSScriptRoot\PythonBreakpointTests.lpr"
if ($LASTEXITCODE -ne 0) { throw "Breakpoint compilation failed ($LASTEXITCODE)" }
$lines = & "$out\PythonBreakpointTests.exe" "$out\fixture"
$lines
if ($LASTEXITCODE -ne 0 -or !($lines -match '^[1-9][0-9]* Python breakpoint checks passed$')) {
    throw "Breakpoint regression failed or incomplete ($LASTEXITCODE)"
}
