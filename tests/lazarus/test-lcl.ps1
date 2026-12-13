# Run the native LCL build against a fresh copy of the CMake fixture.
param([string]$Exe)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
if (!$Exe) { $Exe = Join-Path $root 'third_party\out\IDE\devcpp.exe' }
$Exe = (Resolve-Path -LiteralPath $Exe).Path
$bytes = [IO.File]::ReadAllBytes($Exe)
$pe = [BitConverter]::ToInt32($bytes, 60)
if ([BitConverter]::ToUInt32($bytes, $pe) -ne 0x4550 -or
    [BitConverter]::ToUInt16($bytes, $pe + 4) -ne 0x8664 -or
    [BitConverter]::ToUInt16($bytes, $pe + 24) -ne 0x20b) { throw 'Expected AMD64 PE32+' }
Import-Module (Join-Path $root 'tests\ide\IdeDriver.psm1') -Force
$out = Join-Path $root ('third_party\out\ui-' + [guid]::NewGuid().ToString('N'))
Copy-Item -LiteralPath (Join-Path $root 'tests\cmake\project') -Destination $out -Recurse
$src = Join-Path $out 'src\main.cpp'
$before = (Get-FileHash $src).Hash
$originalPath = $env:Path
$env:Path = "$env:SystemRoot\System32;$env:SystemRoot;$env:SystemRoot\System32\Wbem;$env:SystemRoot\System32\WindowsPowerShell\v1.0"
$env:VCPKG_ROOT = $null
$env:LAPIS_LSP_LOG = Join-Path $out 'clangd.log'
$p = Start-Process -FilePath $Exe -ArgumentList ('"' + $src + '"') -WorkingDirectory $out -WindowStyle Hidden -PassThru
$env:Path = $originalPath
try {
    $deadline = (Get-Date).AddSeconds(30)
    do {
        Start-Sleep -Milliseconds 200
        $window = [LapisIde]::TopWindows($p.Id) | Where-Object { $_ -match '\|Window\|.*main.cpp - Lapis\+\+ 0\.1\.0$' } | Select-Object -First 1
    } until ($window -or $p.HasExited -or (Get-Date) -gt $deadline)
    if (!$window) { throw "No editor window. $([LapisIde]::TopWindows($p.Id))" }
    $main = [IntPtr][long]($window -split '\|')[0]
    $combo = [LapisIde]::Children($main) | Where-Object { $_ -match '\|LCLComboBox\|' } | Select-Object -First 1
    $combo = [IntPtr][long]($combo -split '\|')[0]
    if ([LapisIde]::SendMessage($combo,0x146,[IntPtr]::Zero,[IntPtr]::Zero).ToInt32() -ne 2) { throw 'Missing compiler profiles' }
    foreach ($index in 0,1) {
        [void][LapisIde]::SendMessage($combo,0x14e,[IntPtr]$index,[IntPtr]::Zero)
        Invoke-IdeMenu $main '^Execute > Compile +Run$'
        $deadline = (Get-Date).AddSeconds(90)
        $compiler = @('MinGW-GCC','Clang')[$index]
        do {
            Start-Sleep -Milliseconds 250
            $log = (Get-IdeControlTexts $main 'Edit') -join [Environment]::NewLine
        } until (($log -match $compiler -and $log -match 'Exit code|Failed') -or $p.HasExited -or (Get-Date) -gt $deadline)
        if ($log -notmatch $compiler -or $log -notmatch '3x4 area=12 checksum=102740997' -or $log -notmatch 'Exit code 0') {
            throw "Failed $compiler build or run. $log"
        }
        $deadline = (Get-Date).AddSeconds(20)
        do {
            Start-Sleep -Milliseconds 200
            $trace = @(Get-Content -LiteralPath $env:LAPIS_LSP_LOG -Encoding UTF8)
            $updates = @($trace | Where-Object { $_ -match 'publishDiagnostics' -and $_ -match '"version":1' -and $_ -match '"diagnostics":\[\]' })
        } until ($updates.Count -gt $index -or (Get-Date) -gt $deadline)
        if ($updates.Count -le $index) { throw "Missing clean clangd diagnostics after $compiler build" }
        Write-Host "[PASS] $compiler CMake compile and run with clean diagnostics"
    }
    if ((Get-FileHash $src).Hash -ne $before) { throw 'Source changed on disk' }
    [IO.File]::WriteAllText((Join-Path $out '.clang-format'), "BasedOnStyle: LLVM" + [Environment]::NewLine + "IndentWidth: 8")
    Invoke-IdeMenu $main '^Format > Format Current File'
    Start-Sleep -Milliseconds 500
    if ((Get-FileHash $src).Hash -ne $before) { throw 'Formatter wrote to disk before save' }
    Invoke-IdeMenu $main '^Edit > Undo'
    Invoke-IdeMenu $main '^Format > Format on Save'
    Invoke-IdeMenu $main '^File > Save$'
    $deadline = (Get-Date).AddSeconds(10)
    do { Start-Sleep -Milliseconds 200 } until ((Get-FileHash $src).Hash -ne $before -or (Get-Date) -gt $deadline)
    if (!(Select-String '^        \S' $src)) { throw 'Format on save did not apply the project indentation' }
    Write-Host '[PASS] format on save'
    $servers = @(Get-CimInstance Win32_Process -Filter "Name='clangd.exe'" | Where-Object { $_.ParentProcessId -eq $p.Id })
    if ($servers.Count -ne 1) { throw 'Expected one clangd child' }
    Invoke-IdeMenu $main '^File > Exit$'
    if (!$p.WaitForExit(5000) -or $p.ExitCode) { throw 'Unclean IDE exit' }
    if (Get-Process -Id $servers[0].ProcessId -ErrorAction SilentlyContinue) { throw 'clangd outlived IDE' }
    Write-Host '[PASS] AMD64 PE32+, native menu, two compiler profiles and clean shutdown'
} finally {
    if (!$p.HasExited) { $p.Kill() }
}
