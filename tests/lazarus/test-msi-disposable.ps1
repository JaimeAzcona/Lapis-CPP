#requires -Version 7.3
# GUEST ONLY. The host-side package verifier never imports or invokes this script.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Base,
    [Parameter(Mandatory)][string]$Upgrade,
    [Parameter(Mandatory)][string]$RollbackFixture,
    [Parameter(Mandatory)][string]$GuestComputer,
    [Parameter(Mandatory)][switch]$ApprovedDisposableGuest
)
$ErrorActionPreference = 'Stop'
$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
if (!$ApprovedDisposableGuest -or $GuestComputer -ne $env:COMPUTERNAME -or
    $env:USERNAME -notlike 'LapisVmTest*' -or $env:USERPROFILE -notmatch '[^\x00-\x7f]' -or
    [Security.Principal.WindowsPrincipal]::new($identity).IsInRole('Administrators')) {
    throw 'Use only the approved disposable guest, with a fresh standard LapisVmTest account and Unicode profile'
}
$baseMsi,$nextMsi,$badMsi = @($Base,$Upgrade,$RollbackFixture) | ForEach-Object { (Resolve-Path -LiteralPath $_).Path }
$app = "$env:LOCALAPPDATA\Programs\Lapis++"
$settings = "$env:LOCALAPPDATA\Lapis++\config-lazarus"
$shortcut = Join-Path ([Environment]::GetFolderPath('Programs')) 'Lapis++.lnk'
$classes = 'HKCU:\Software\Classes'
$verb = "$classes\LapisPP.Project"
$setup = 'HKCU:\Software\Lapis++\Setup'
$project = "$env:USERPROFILE\Lapis test 東\mine.dev"
$logs = "$env:USERPROFILE\lifecycle-$([guid]::NewGuid().ToString('N'))"
foreach ($item in $app,$settings,$shortcut,$verb,$setup,(Split-Path $project)) {
    if (Test-Path -LiteralPath $item) { throw "Requires a clean snapshot. Found $item" }
}
[void][IO.Directory]::CreateDirectory($logs)
Write-Host "Guest evidence in $logs"
function Get-Default {
    if (Test-Path "$classes\.dev") { (Get-Item "$classes\.dev").GetValue('') }
}
$default = Get-Default
function Invoke-Installer([string]$Case,[string]$ArgsLine,[int]$Expected=0) {
    $process = Start-Process "$env:SystemRoot\System32\msiexec.exe" -ArgumentList "$ArgsLine /qn /norestart /l*v `"$logs\$Case.log`"" -WindowStyle Hidden -PassThru -Wait
    if ($process.ExitCode -ne $Expected) { throw "$Case returned $($process.ExitCode), expected $Expected" }
    if ((Get-Default) -ne $default) { throw "Changed default registration in $Case" }
    foreach ($file in "$settings\devcpp.ini",$project) {
        if ([IO.File]::ReadAllText($file) -ne 'sentinel') { throw "Changed $file in $Case" }
    }
    Write-Host "PASS $Case ($Expected)"
}
function Assert-Installed([bool]$OptIn,[string]$Version) {
    if (!(Test-Path "$app\lapis-installed.txt") -or !(Test-Path $shortcut) -or
        (Get-Content "$app\distribution.json" -Raw | ConvertFrom-Json).version -ne $Version) { throw 'Invalid installed payload' }
    $link = (New-Object -ComObject WScript.Shell).CreateShortcut($shortcut)
    if ($link.TargetPath -ne "$app\devcpp.exe" -or $link.WorkingDirectory.TrimEnd('\') -ne $app) { throw 'Shortcut mismatch' }
    $registered = (Test-Path "$classes\.dev\OpenWithProgids") -and
        ((Get-Item "$classes\.dev\OpenWithProgids").GetValueNames() -contains 'LapisPP.Project')
    if ($registered -ne $OptIn -or (Test-Path "$verb\shell\open\command") -ne $OptIn) { throw 'Unexpected Open With state' }
    if ($OptIn -and (Get-Item "$verb\shell\open\command").GetValue('') -ne ('"{0}\devcpp.exe" "%1"' -f $app)) { throw 'Invalid quoted verb' }
}
function Assert-Removed {
    foreach ($file in "$app\devcpp.exe",$shortcut,"$verb\shell\open\command") {
        if (Test-Path $file) { throw "Uninstall left $file" }
    }
    if ((Test-Path "$classes\.dev\OpenWithProgids") -and
        (Get-Item "$classes\.dev\OpenWithProgids").GetValueNames() -contains 'LapisPP.Project') { throw 'Open With left behind' }
}
foreach ($file in "$settings\devcpp.ini",$project) {
    [void][IO.Directory]::CreateDirectory((Split-Path $file))
    [IO.File]::WriteAllText($file,'sentinel')
}
Invoke-Installer fresh ('/i "{0}"' -f $baseMsi)
$version = (Get-Content "$app\distribution.json" -Raw | ConvertFrom-Json).version
Assert-Installed $false $version
$hash = (Get-FileHash "$app\devcpp.exe").Hash
[IO.File]::Move("$app\devcpp.exe","$logs\removed-for-repair.exe")
Invoke-Installer repair ('/fomus "{0}"' -f $baseMsi)
if ((Get-FileHash "$app\devcpp.exe").Hash -ne $hash) { throw 'Repair failed' }
Invoke-Installer reinstall ('/i "{0}" REINSTALL=ALL REINSTALLMODE=amus' -f $baseMsi)
Assert-Installed $false $version
Invoke-Installer remove ('/x "{0}"' -f $baseMsi)
Assert-Removed
Invoke-Installer optIn ('/i "{0}" ADDLOCAL=IDE,OpenWith' -f $baseMsi)
Assert-Installed $true $version
Invoke-Installer rollback ('/i "{0}"' -f $badMsi) 1603
if (!(Select-String "$logs\rollback.log" -SimpleMatch 'LAPIS_TEST_ROLLBACK') -or
    (Get-FileHash "$app\devcpp.exe").Hash -ne $hash) { throw 'Rollback failure was not the planned one' }
Assert-Installed $true $version
Invoke-Installer upgrade ('/i "{0}"' -f $nextMsi)
$new = (Get-Content "$app\distribution.json" -Raw | ConvertFrom-Json).version
if ([version]$new -le [version]$version) { throw 'Upgrade did not advance version' }
Assert-Installed $true $new
Invoke-Installer downgrade ('/i "{0}"' -f $baseMsi) 1603
if (!(Select-String "$logs\downgrade.log" -SimpleMatch 'A newer version of Lapis++')) { throw 'Wrong downgrade failure' }
Assert-Installed $true $new
Invoke-Installer uninstall ('/x "{0}"' -f $nextMsi)
Assert-Removed
Write-Host 'PASS disposable lifecycle. Check interruption, double-click and actual shortcut launch separately.'
