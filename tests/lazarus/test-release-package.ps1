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
$full = $zip[0].Name -like '*-portable.zip'
$meta = Get-Content -LiteralPath "$portable\distribution.json" -Raw | ConvertFrom-Json
$edition = if ($full) { 'portable' } else { 'portable-ide' }
if ($meta.schema -ne 1 -or $meta.edition -ne $edition -or $meta.target -ne 'win64' -or
    $meta.version -ne (Get-Item "$portable\devcpp.exe").VersionInfo.ProductVersion) { throw 'Wrong portable metadata' }
$listed = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
foreach ($line in [IO.File]::ReadLines("$portable\payload.sha256")) {
    if ($line -cnotmatch '^([0-9A-F]{64})  (.+)$') { throw "Bad digest row $line" }
    $expected = $Matches[1]
    $key = $Matches[2]
    $path = [IO.Path]::GetFullPath("$portable\$key")
    if (!$path.StartsWith("$portable\",[StringComparison]::OrdinalIgnoreCase) -or !$listed.Add($path)) { throw "Bad path $key" }
    $inputFile = [IO.File]::OpenRead($path)
    try { $actual = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($inputFile)) }
    finally { $inputFile.Dispose() }
    if ($actual -ne $expected) { throw "Corrupt file $key" }
}
if ([IO.Directory]::GetFiles($portable,'*','AllDirectories').Length -ne $listed.Count+1) { throw 'Unlisted file' }
Write-Host "PASS $($listed.Count) extracted file hashes"
if (!$full -and ($meta.tools.Count -or (Test-Path "$portable\Toolchains") -or (Test-Path "$portable\Tools"))) { throw 'Extra IDE-only tools' }
if ($full) {
    $spec = Get-Content "$root\scripts\windows-payload.v1.json" -Raw | ConvertFrom-Json
    if ($meta.tools.Count -ne 4 -or ($meta.tools.sha256 -join ',') -ne ($spec.tools.sha256 -join ',')) { throw 'Bad dependency pins' }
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
$keys = @{}
foreach ($row in Get-MsiRows 'SELECT * FROM Registry' 6) {
    $keys[$row[0]] = $row[5]
    if ($row[2] -like 'Software\Classes\.dev*' -and ($row[2] -ne 'Software\Classes\.dev\OpenWithProgids' -or $row[3] -ne 'LapisPP.Project')) { throw "Unexpected association $row" }
    if ($row[1] -ne '1' -or ($row[2] -like 'Software\Classes*' -and $row[5] -ne 'ProjectVerb')) { throw "Unexpected registry change $row" }
}
foreach ($row in Get-MsiRows 'SELECT Name FROM _Tables' 1) {
    if ($row[0] -in 'CustomAction','Environment','ServiceInstall','RemoveRegistry') { throw "Unexpected table $row" }
}
$features = @{}
foreach ($row in Get-MsiRows 'SELECT * FROM Feature' 8) { $features[$row[0]]=$row[5] }
if ($features.IDE -ne '1' -or $features.OpenWith -ne '2' -or $props.INSTALLLEVEL -ne '1') { throw 'Invalid feature defaults' }
$links = @(Get-MsiRows 'SELECT * FROM Shortcut' 12)
if ($links.Count -ne 1 -or $links[0][1] -ne 'ProgramMenuFolder' -or $links[0][4] -ne '[INSTALLDIR]devcpp.exe' -or
    $links[0][8] -ne $props.ARPPRODUCTICON -or $links[0][11] -ne 'INSTALLDIR') { throw 'Wrong Start shortcut' }
$upgrades = @{}
foreach ($row in Get-MsiRows 'SELECT * FROM Upgrade' 7) {
    if ($row[0] -ne $props.UpgradeCode) { throw 'UpgradeCode mismatch' }
    $upgrades[$row[6]]=$row
}
if ($upgrades.OLDLAPIS[2] -ne $props.ProductVersion -or $upgrades.OLDLAPIS[4] -ne '1' -or
    $upgrades.NEWERLAPIS[1] -ne $props.ProductVersion -or $upgrades.NEWERLAPIS[4] -ne '2' -or
    !(Get-MsiRows 'SELECT * FROM LaunchCondition' 2 | Where-Object { $_[0] -eq 'Installed OR NOT NEWERLAPIS' })) { throw 'Invalid upgrade rules' }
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
foreach ($row in Get-MsiRows 'SELECT * FROM Component' 6) {
    if ($row[3] -ne '260' -or $keys[$row[5]] -ne $row[0]) { throw "Bad user key path $row" }
    $components[$row[0]]=$dirs[$row[2]]
}
$empty = @(Get-MsiRows 'SELECT * FROM RemoveFile' 5)
if ($empty.Count -ne $dirs.Count) { throw 'Missing folder cleanup' }
foreach ($row in $empty) {
    if ($row[2] -or !$dirs.ContainsKey($row[3]) -or $row[4] -ne '2') { throw "Unsafe cleanup $row" }
}
$count = 0
foreach ($row in Get-MsiRows 'SELECT * FROM File' 8) {
    $file = $row[2].Split('|')[-1]
    if ($file -eq 'devcpp.exe' -and $row[4] -ne "$($props.ProductVersion).0") { throw "Wrong IDE file version $row" }
    $parent = $components[$row[1]]
    if (!$parent -or $file -match '[\\/:]' -or $row[0] -notmatch '^F[0-9]+$') { throw "Invalid MSI path $row" }
    $rel = "$parent\$file"
    $source = "$run\cab\$($row[0])"
    if ((Get-Item -LiteralPath $source).Length -ne [long]$row[3]) { throw "Wrong cabinet size $rel" }
    if ($file -notin 'lapis-installed.txt','distribution.json' -and
        (Get-FileHash -LiteralPath $source).Hash -ne (Get-FileHash -LiteralPath "$portable\$rel").Hash) { throw "Payload mismatch $rel" }
    [IO.File]::Copy($source,"$installed\$rel")
    $count++
}
foreach ($path in 'devcpp.exe','ConsolePauser.exe','Templates\2-MultiFile.template','Templates\ball.bmp','Lang\English.lng','ClangFormat\clang-format.exe','Icons\dev.ico','lapis-installed.txt','licenses\COPYING.FPC') {
    if (!(Test-Path -LiteralPath "$installed\$path")) { throw "Missing installed $path" }
}
$installedInfo = Get-Content "$installed\distribution.json" -Raw | ConvertFrom-Json
if ($installedInfo.edition -ne 'installed-ide' -or $installedInfo.tools.Count -or $installedInfo.version -ne $props.ProductVersion) { throw 'Invalid installed metadata' }
foreach ($item in 'Projects','config-lazarus','devcpp.ini','Tools\Python','Tools\PythonDebug') {
    if ((Test-Path "$installed\$item") -or (Test-Path "$portable\$item")) { throw "Unexpected package content $item" }
}
Write-Host "PASS hashes, ZIP extraction, MSI scope, upgrade actions and $count cabinet files"
if ($Launch) {
    & "$PSScriptRoot\test-release-launch.ps1" -Payload $portable -CheckSetup -Extracted
    & "$PSScriptRoot\test-release-launch.ps1" -Payload $installed -Mode Installed -CheckSetup
}
