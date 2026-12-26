# Only launch fresh copies. Never register the installer or change actual AppData.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Payload,
    [ValidateSet('Portable','Installed')][string]$Mode = 'Portable',
    [string]$ChildDirectory,
    [switch]$Extracted,
    [switch]$CheckSetup
)
$ErrorActionPreference = 'Stop'
$root = Split-Path (Split-Path $PSScriptRoot)
if (!$ChildDirectory) {
    $payload = (Resolve-Path -LiteralPath $Payload).Path
    $run = "$root\third_party\out\launch-$([guid]::NewGuid().ToString('N'))"
    [void][IO.Directory]::CreateDirectory($run)
    Write-Host "Launch evidence in $run"
    $runner = "$run\HiddenDesktop.exe"
    & "$env:windir\Microsoft.NET\Framework64\v4.0.30319\csc.exe" /nologo "/out:$runner" "$PSScriptRoot\HiddenDesktop.cs"
    if ($LASTEXITCODE) { throw 'Cannot compile hidden desktop launcher' }
    $command = '"{0}" -NoProfile -ExecutionPolicy Bypass -File "{1}" -Payload "{2}" -Mode {3} -ChildDirectory "{4}"' -f (Get-Process -Id $PID).Path,$PSCommandPath,$payload,$Mode,$run
    if ($Extracted) { $command += ' -Extracted' }
    if ($CheckSetup) { $command += ' -CheckSetup' }
    if ($PSVersionTable.PSVersion -lt [version]'7.3') { $command = $command -replace '"','\"' }
    & $runner 90 $command *> "$run\launch.log"
    $status = $LASTEXITCODE
    Get-Content "$run\launch.log"
    if ($status -or !(Select-String -LiteralPath "$run\launch.log" -Pattern '^PASS launch')) { throw "Launch test failed ($status)" }
    return
}
Import-Module "$root\tests\ide\IdeDriver.psm1" -Force
$run = $ChildDirectory
$app = "$run\Lapis $([char]0x6771) $([char]0xe9)"
$env:LOCALAPPDATA = "$run\Local $([char]0x6771)"
$env:APPDATA = "$run\Roaming"
$env:Path = "$env:SystemRoot\System32;$env:SystemRoot"
$env:VCPKG_ROOT = $null
if ($Extracted) {
    if ($Mode -ne 'Portable' -or !$Payload.StartsWith("$root\third_party\out\pkg ",[StringComparison]::OrdinalIgnoreCase) -or
        (Test-Path "$Payload\config-lazarus") -or !(Test-Path "$Payload\payload.sha256")) { throw 'Expected a fresh package fixture' }
    $app = $Payload
} else {
[void](New-Item -ItemType Directory -Path $app)
# Test an IDE-only installation even when the full development build folder was supplied.
Copy-Item -LiteralPath "$Payload\devcpp.exe","$Payload\ConsolePauser.exe" -Destination $app
foreach ($folder in 'Templates','Lang','ClangFormat') {
    if (Test-Path -LiteralPath "$Payload\$folder") { Copy-Item -LiteralPath "$Payload\$folder" -Destination $app -Recurse }
}
Set-Content -LiteralPath "$app\lapis-$Mode.txt" -Value $Mode
}
$config = if ($Mode -eq 'Portable') { "$app\config-lazarus" } else { "$env:LOCALAPPDATA\Lapis++\config-lazarus" }
function Invoke-FreshLaunch([string]$Expected, [string]$Arguments) {
    $start = @{FilePath="$app\devcpp.exe"; WorkingDirectory=$run; WindowStyle='Hidden'; PassThru=$true}
    if ($Arguments) { $start.ArgumentList = $Arguments }
    $p = Start-Process @start
    try {
        $deadline = (Get-Date).AddSeconds(14)
        do {
            Start-Sleep -Milliseconds 150
            $window = [LapisIde]::TopWindows($p.Id) | Where-Object { $_ -match '\|Window\|Lapis\+\+ ' } |
                Where-Object { [LapisIde]::Children([IntPtr][long]($_ -split '\|')[0]) -match '\|LCLComboBox\|' } | Select-Object -First 1
        } until (($window -and (Test-Path -LiteralPath "$Expected\devcpp.ini")) -or $p.HasExited -or (Get-Date) -gt $deadline)
        if (!$window -or !(Test-Path -LiteralPath "$Expected\devcpp.ini")) {
            throw "Missing editor or settings at $Expected. $([LapisIde]::TopWindows($p.Id))"
        }
        $main = [IntPtr][long]($window -split '\|')[0]
        if ($Extracted) {
            $combo = [LapisIde]::Children($main) | Where-Object { $_ -match '\|LCLComboBox\|' } | Select-Object -First 1
            $count = [LapisIde]::SendMessage([IntPtr][long]($combo -split '\|')[0],0x146,[IntPtr]::Zero,[IntPtr]::Zero).ToInt32()
            $expectedCount = if (Test-Path "$app\Toolchains") { 2 } else { 0 }
            if ($count -ne $expectedCount) { throw "Expected $expectedCount compiler profiles, found $count" }
        }
        if ($CheckSetup) {
            Invoke-IdeMenu $main '^Tools > Toolchain Setup'
            $deadline = (Get-Date).AddSeconds(8)
            do {
                Start-Sleep -Milliseconds 150
                $box = [LapisIde]::TopWindows($p.Id) | Where-Object { $_ -match '\|Window\|Toolchain Setup' } | Select-Object -First 1
            } until ($box -or (Get-Date) -gt $deadline)
            if (!$box) { throw "Setup dialog missing. $([LapisIde]::TopWindows($p.Id))" }
            [void][LapisIde]::PostMessage([IntPtr][long]($box -split '\|')[0],16,[IntPtr]::Zero,[IntPtr]::Zero)
            Start-Sleep -Milliseconds 300
        }
        [void][LapisIde]::PostMessage($main,16,[IntPtr]::Zero,[IntPtr]::Zero)
        if (!$p.WaitForExit(7000) -or $p.ExitCode -ne 0) { throw "IDE did not close cleanly. $([LapisIde]::TopWindows($p.Id))" }
        Write-Host "Closed cleanly with $Expected"
    } finally {
        if (!$p.HasExited) { $p.Kill() }
        $p.Dispose()
    }
}
Invoke-FreshLaunch $config ''
Add-Content -LiteralPath "$config\devcpp.ini" -Value @('','[Preserve]','Unknown=keep')
Invoke-FreshLaunch $config ''
if (!(Select-String -LiteralPath "$config\devcpp.ini" -SimpleMatch 'Unknown=keep')) { throw 'Lost existing settings' }
$override = "$run\override $([char]0x6771)"
Invoke-FreshLaunch $override ('-c "{0}"' -f $override)
if ($Mode -eq 'Installed' -and (Test-Path "$app\config-lazarus")) { throw 'Settings in installation' }
if ($Mode -eq 'Portable' -and (Test-Path "$env:LOCALAPPDATA\Lapis++")) { throw 'Leaked portable settings' }
Write-Host "PASS launch $Mode"
