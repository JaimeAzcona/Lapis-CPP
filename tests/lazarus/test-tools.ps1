# Exercise personal external tools with a disposable project and child executable.
param([string]$Exe)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
Import-Module (Join-Path $root 'tests\ide\IdeDriver.psm1') -Force
. (Join-Path $PSScriptRoot 'IdeDialogs.ps1')
if (!$Exe) { $Exe = Join-Path $root 'third_party\out\IDE\devcpp.exe' }
$child = (Resolve-Path (Join-Path $root 'third_party\out\EditorTests\EditorTests.exe')).Path
$dir = Join-Path $root ('third_party\out\tools-' + [guid]::NewGuid().ToString('N') + ' ' + [char]0xfc)
[void][IO.Directory]::CreateDirectory($dir)
$source = Join-Path $dir 'main.cpp'
$project = Join-Path $dir 'fixture.dev'
$result = Join-Path $dir 'result.txt'
[IO.File]::WriteAllText($source, "int main() { return 0; }`r`n")
[IO.File]::WriteAllText($project, "[Project]`r`nName=fixture`r`nUnitCount=1`r`nType=1`r`nIsCpp=1`r`n[Unit1]`r`nFileName=main.cpp`r`n")
$tool = @{ name = 'Fixture Tool'; executable = $child; directory = '$(ProjectDir)';
    arguments = "--external-child`r`n" + $result + "`r`n" + '$(File)' + "`r`na & b`r`na`"b`r`nend\" }
$json = ConvertTo-Json -InputObject @($tool) -Depth 4
[IO.File]::WriteAllText((Join-Path $dir 'external-tools.json'), $json, [Text.UTF8Encoding]::new($false))
$p = Start-Process $Exe -ArgumentList ('-c "' + $dir + '" "' + $project + '"') -WorkingDirectory $dir -PassThru
try {
    $main = Wait-LclWindow $p 'main.cpp - Lapis'
    Start-Sleep -Milliseconds 700
    if (Test-Path -LiteralPath $result) { throw 'A tool ran automatically when the project opened' }
    Write-Host '[PASS] opening a project does not run a personal tool'
    Invoke-IdeMenu $main '^Tools > External Tools > Fixture Tool$' | Out-Null
    $deadline = (Get-Date).AddSeconds(15)
    while (!(Test-Path -LiteralPath $result) -and (Get-Date) -lt $deadline) { Start-Sleep -Milliseconds 100 }
    if (!(Test-Path -LiteralPath $result)) { throw 'External tool did not run' }
    $expected = $source + "`r`na & b`r`na`"b`r`nend\"
    if ([IO.File]::ReadAllText($result) -ne $expected) { throw 'External tool arguments changed' }
    Write-Host '[PASS] menu launch preserves paths and arguments'
    Invoke-IdeMenu $main '^Tools > External Tools > Configure External Tools' | Out-Null
    $dialog = Wait-LclWindow $p 'Configure External Tools$'
    [void][LapisIde]::PostMessage($dialog, 0x0010, [IntPtr]::Zero, [IntPtr]::Zero)
    Start-Sleep -Milliseconds 300
    Invoke-IdeMenu $main '^File > Exit$' | Out-Null
    if (!$p.WaitForExit(8000) -or $p.ExitCode) { throw 'IDE did not exit cleanly' }
    Write-Host '[PASS] configuration cancellation and shutdown'
} finally {
    if (!$p.HasExited) { $p.Kill() }
}
