# Offline artifact checks. Extract both payloads but never invoke msiexec.
[CmdletBinding()]
param([Parameter(Mandatory)][string]$Directory, [switch]$Launch)
$ErrorActionPreference = 'Stop'
$root = Split-Path (Split-Path $PSScriptRoot)
$Directory = (Resolve-Path -LiteralPath $Directory).Path
$run = "$root\third_party\out\pkg $([char]0x6771)-$([guid]::NewGuid().ToString('N').Substring(0,8))"
$installed = "$run\installed"
$portable = "$run\Lapis++"
Write-Host "Package evidence in $run"
[void](New-Item -ItemType Directory -Path $installed)
$files = @(Get-ChildItem -LiteralPath $Directory -File)
$msi = @($files | Where-Object Extension -eq '.msi')
$zip = @($files | Where-Object Extension -eq '.zip')
if ($msi.Count -ne 1 -or $zip.Count -ne 1) { throw 'Expected one MSI and one portable ZIP' }
$hashes = Get-Content -LiteralPath "$Directory\SHA256SUMS"
foreach ($item in $msi[0],$zip[0]) {
    if ($hashes -notcontains ('{0}  {1}' -f (Get-FileHash -LiteralPath $item.FullName).Hash,$item.Name)) {
        throw "Checksum mismatch $item"
    }
}
Add-Type -AssemblyName System.IO.Compression.FileSystem
[IO.Compression.ZipFile]::ExtractToDirectory($zip[0].FullName,$run)
if (!(Test-Path "$portable\lapis-portable.txt") -or (Test-Path "$portable\lapis-installed.txt")) { throw 'Wrong portable marker' }
if ($zip[0].Name -like '*-portable.zip') {
    foreach ($file in 'Toolchains\winlibs-gcc\bin\gcc.exe','Toolchains\winlibs-gcc\bin\gdb.exe','Toolchains\llvm-mingw\bin\clang++.exe','Toolchains\llvm-mingw\bin\clangd.exe','Tools\cmake\bin\cmake.exe','Tools\ninja\ninja.exe') {
        if (!(Test-Path -LiteralPath "$portable\$file")) { throw "Missing $file" }
    }
}
if (!('ReleaseCabinet' -as [type])) { Add-Type -Path "$PSScriptRoot\ReleaseCabinet.cs" }
[ReleaseCabinet]::Extract($msi[0].FullName,"$run\payload.cab")
[void](New-Item -ItemType Directory -Path "$run\cab")
Push-Location $run
try {
    & "$env:windir\System32\expand.exe" -F:* payload.cab cab > expand.log
    if ($LASTEXITCODE) { throw 'Cabinet did not expand' }
} finally { Pop-Location }
function Invoke-DatabaseMethod($Object,$Name,[object[]]$Arguments=@()) {
    $Object.GetType().InvokeMember($Name,'InvokeMethod',$null,$Object,$Arguments)
}
function Get-MsiRows([string]$Sql,[int]$Count) {
    $view = Invoke-DatabaseMethod $db OpenView @($Sql)
    [void](Invoke-DatabaseMethod $view Execute)
    try {
        while ($record = Invoke-DatabaseMethod $view Fetch) {
            $values = for ($i=1; $i -le $Count; $i++) {
                $record.GetType().InvokeMember('StringData','GetProperty',$null,$record,@($i))
            }
            ,@($values)
        }
    } finally { [void](Invoke-DatabaseMethod $view Close) }
}
$installer = New-Object -ComObject WindowsInstaller.Installer
$db = Invoke-DatabaseMethod $installer OpenDatabase @($msi[0].FullName,0)
$props = @{}
foreach ($row in Get-MsiRows 'SELECT * FROM Property' 2) { $props[$row[0]]=$row[1] }
if ($props['ALLUSERS'] -or !$props.UpgradeCode -or !$props.ProductVersion) { throw 'Unexpected install scope or identity' }
foreach ($row in Get-MsiRows 'SELECT * FROM Registry' 6) {
    if ($row[1] -ne '1' -or ($row[2] -like 'Software\Classes*' -and $row[5] -ne 'ProjectVerb')) { throw "Unexpected registry change $row" }
}
foreach ($row in Get-MsiRows 'SELECT Name FROM _Tables' 1) {
    if ($row[0] -in 'RemoveFile','CustomAction','Environment','ServiceInstall','RemoveRegistry') { throw "Unexpected table $row" }
}
$actions = @{}
foreach ($row in Get-MsiRows 'SELECT * FROM InstallExecuteSequence' 3) { $actions[$row[0]]=[int]$row[2] }
if (!$actions.FindRelatedProducts -or $actions.RemoveExistingProducts -le $actions.InstallInitialize -or
    $actions.RemoveExistingProducts -ge $actions.InstallFiles -or !$actions.RemoveFiles -or !$actions.RemoveShortcuts) { throw 'Unexpected upgrade or uninstall sequence' }
$dirs = @{}
foreach ($row in Get-MsiRows 'SELECT * FROM Directory' 3) {
    if ($row[0] -eq 'INSTALLDIR' -and $row[1] -ne 'Programs') { throw 'Unexpected application folder' }
    if ($row[1] -eq 'INSTALLDIR') {
        $folder = $row[2].Split('|')[-1]
        if ($folder -notin 'licenses','Icons','Templates','Lang','ClangFormat') { throw "Unexpected application folder $folder" }
        $dirs[$row[0]]=$folder
        [void](New-Item -ItemType Directory -Path "$installed\$folder")
    }
}
$dirs['INSTALLDIR']='.'
$components = @{}
foreach ($row in Get-MsiRows 'SELECT Component,Directory_ FROM Component' 2) { $components[$row[0]]=$dirs[$row[1]] }
$count = 0
foreach ($row in Get-MsiRows 'SELECT * FROM File' 8) {
    $file = $row[2].Split('|')[-1]
    $parent = $components[$row[1]]
    if (!$parent -or $file -match '[\\/:]' -or $row[0] -notmatch '^F[0-9]+$') { throw "Invalid MSI path $row" }
    $rel = "$parent\$file"
    $source = "$run\cab\$($row[0])"
    if ((Get-Item -LiteralPath $source).Length -ne [long]$row[3]) { throw "Wrong cabinet size $rel" }
    if ($file -ne 'lapis-installed.txt' -and
        (Get-FileHash -LiteralPath $source).Hash -ne (Get-FileHash -LiteralPath "$portable\$rel").Hash) { throw "Payload mismatch $rel" }
    [IO.File]::Copy($source,"$installed\$rel")
    $count++
}
foreach ($path in 'devcpp.exe','ConsolePauser.exe','Templates\2-MultiFile.template','Templates\ball.bmp','Lang\English.lng','ClangFormat\clang-format.exe','Icons\dev.ico','lapis-installed.txt','licenses\COPYING.FPC') {
    if (!(Test-Path -LiteralPath "$installed\$path")) { throw "Missing installed $path" }
}
foreach ($item in 'Projects','config-lazarus','devcpp.ini','Tools\Python','Tools\PythonDebug') {
    if ((Test-Path "$installed\$item") -or (Test-Path "$portable\$item")) { throw "Unexpected package content $item" }
}
Write-Host "PASS hashes, ZIP extraction, MSI scope, upgrade actions and $count cabinet files"
if ($Launch) {
    & "$PSScriptRoot\test-release-launch.ps1" -Payload $portable -CheckSetup
    & "$PSScriptRoot\test-release-launch.ps1" -Payload $installed -Mode Installed -CheckSetup
}
