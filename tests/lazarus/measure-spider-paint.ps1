# Diagnostic only. Suspending threads perturbs timings.
param([Parameter(Mandatory)][string]$OutputDir, [switch]$NoSelection)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot/spider-stack.ps1"
$dir = (New-Item -ItemType Directory -Path $OutputDir).FullName
[void][IO.Directory]::CreateDirectory("$dir/profile")
[IO.File]::WriteAllLines("$dir/profile/devcpp.ini", @(
    '[Options]', 'UseClangd=0', 'UseCMake=0', '[Python]', 'UsePyright=0'))
$exe = "$PSScriptRoot/../../third_party/out/EditorTests/EditorTests.exe"
$mode = if ($NoSelection) { 'noselect' } else { 'select' }
$log = "$dir/stdout.log"
$p = Start-Process $exe -ArgumentList "--spider-paint -c `"$dir/profile`" 10000 $mode sample" -WindowStyle Hidden -PassThru -RedirectStandardOutput $log -RedirectStandardError "$dir/stderr.log"
try {
    $null = $p.Handle
    $deadline = [DateTime]::UtcNow.AddSeconds(90)
    while (!(Select-String -LiteralPath $log -Pattern '^SAMPLE ' -Quiet)) {
        if ($p.HasExited -or [DateTime]::UtcNow -gt $deadline) { throw 'Missing opening 2 marker' }
        Start-Sleep -Milliseconds 5
    }
    $module = $p.MainModule
    $base = $module.BaseAddress.ToInt64()
    [UiThreadSampler]::Start([IntPtr]::Zero, $p.Id, $base, $base + $module.ModuleMemorySize, 1400)
    $p.Modules | ForEach-Object { '{0:X} {1:X} {2}' -f $_.BaseAddress.ToInt64(), $_.ModuleMemorySize, $_.ModuleName } |
        Set-Content "$dir/modules.txt"
    if (!$p.WaitForExit(90000)) { throw 'Paint timed out' }
    [UiThreadSampler]::Finish("$dir/stacks.txt")
    Select-String -LiteralPath $log -Pattern '^SAMPLE |TICK .*opening=2 |^FAIL'
    if ($p.ExitCode -or (Select-String -LiteralPath $log -Pattern '^FAIL' -Quiet)) { exit 1 }
} finally {
    if (!$p.HasExited) { $p.Kill() }
    $p.Dispose()
}
