# Run prebuilt Win64 EditorTests without a visible desktop or live debugger.
param(
    [ValidateSet('Editor','Debugger','Spiderweb')]
    [string[]]$Scenario = @('Editor','Debugger','Spiderweb')
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$out = Join-Path $root 'third_party\out'
$run = Join-Path $out ('widgets-' + [guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($run)
Write-Host "Offline widget evidence in $run"
# The default editor suite expects config-lazarus beside its executable.
$editor = Join-Path $run 'EditorTests.exe'
Copy-Item -LiteralPath "$out\EditorTests\EditorTests.exe" -Destination $editor
$runner = Join-Path $run 'HiddenDesktop.exe'
& "$env:windir\Microsoft.NET\Framework64\v4.0.30319\csc.exe" /nologo "/out:$runner" "$PSScriptRoot\HiddenDesktop.cs"
if ($LASTEXITCODE) { throw 'Cannot compile hidden desktop launcher' }
$saved = $env:LAPIS_M73_LIVE
Push-Location $root
try {
    $env:LAPIS_M73_LIVE = '0'
    foreach ($name in ($Scenario | Select-Object -Unique)) {
        $command = switch ($name) {
            Editor { '"{0}"' -f $editor }
            Debugger { '"{0}" --python-debug -c "{1}\debug"' -f $editor,$run }
            Spiderweb { '"{0}" --spider-host -c "{1}\host"' -f $editor,$run }
        }
        # Before 7.3 PowerShell drops the inner quotes of an argument.
        if ($PSVersionTable.PSVersion -lt [version]'7.3') { $command = $command -replace '"','\"' }
        $log = Join-Path $run "$name.log"
        & $runner 210 $command *> $log
        $status = $LASTEXITCODE
        $passes = (Select-String -LiteralPath $log -Pattern '^PASS ').Count
        if ($status -ne 0 -or !$passes -or (Select-String -LiteralPath $log -Pattern '^FAIL ')) {
            throw "$name failed or incomplete (exit $status). See $log"
        }
        Write-Host "$name passed $passes checks on a hidden desktop. Physical input and display unverified."
    }
} finally {
    Pop-Location
    $env:LAPIS_M73_LIVE = $saved
}
