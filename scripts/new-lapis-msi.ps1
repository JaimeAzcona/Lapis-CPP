# Author a per-user Windows Installer database and an embedded cabinet offline.
# The caller stages only the allowlisted IDE files. Never point this at an installation.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Stage,
    [Parameter(Mandatory)][string]$Destination,
    [Parameter(Mandatory)][ValidatePattern('^\d+\.\d+\.\d+$')][string]$Version
)
$ErrorActionPreference = 'Stop'
$Stage = (Resolve-Path -LiteralPath $Stage).Path
$Destination = [IO.Path]::GetFullPath($Destination)
if (Test-Path -LiteralPath $Destination) { throw "Already exists: $Destination" }
if (!(Test-Path "$Stage\lapis-installed.txt") -or (Test-Path "$Stage\lapis-portable.txt")) { throw 'Expected installed layout' }
$v = [version]$Version
if ($v.Major -gt 255 -or $v.Minor -gt 255 -or $v.Build -gt 65535) { throw 'Invalid ProductVersion' }
$work = Join-Path (Split-Path $Destination) ('msi-' + [guid]::NewGuid().ToString('N'))
[void](New-Item -ItemType Directory -Path $work)
$installer = New-Object -ComObject WindowsInstaller.Installer
function Invoke-MsiMethod($Object, $Name, [object[]]$Values = @()) {
    $Object.GetType().InvokeMember($Name, 'InvokeMethod', $null, $Object, $Values)
}
function Invoke-MsiSql([string]$Sql, $Record = $null) {
    try {
        $view = Invoke-MsiMethod $db OpenView @($Sql)
        if ($Record) { Invoke-MsiMethod $view Execute @($Record) }
        else { Invoke-MsiMethod $view Execute }
        Invoke-MsiMethod $view Close
    } catch { throw "$Sql - $_" }
}
function New-MsiTable($Name, $Columns, $Primary) {
    $fields = foreach ($field in $Columns.Split(',')) {
        $id,$type = $field.Trim().Split(' ',2)
        ('~{0}~ {1}' -f $id,$type).Replace('~',[char]96)
    }
    $keys = ($Primary.Split(',') | ForEach-Object { ('~{0}~' -f $_).Replace('~',[char]96) }) -join ','
    Invoke-MsiSql ('CREATE TABLE ' + [char]96 + $Name + [char]96 + ' (' + ($fields -join ',') + ' PRIMARY KEY ' + $keys + ')')
    $script:columns[$Name] = @($fields | ForEach-Object { $_.Split(' ')[0] })
}
function Add-MsiRow($Name, [object[]]$Values) {
    $keys = $columns[$Name]
    if ($keys.Count -ne $Values.Count) { throw "Column mismatch $Name $Values" }
    $ids = @()
    $data = for ($i=0; $i -lt $Values.Count; $i++) {
        if ($null -eq $Values[$i]) { continue }
        $ids += $keys[$i]
        if ($Values[$i] -is [string]) {
            if ($Values[$i].Contains("'")) { throw 'Unexpected apostrophe in package metadata' }
            "'" + $Values[$i] + "'"
        } else { [string]$Values[$i] }
    }
    Invoke-MsiSql ('INSERT INTO ' + [char]96 + $Name + [char]96 + ' (' + ($ids -join ',') + ') VALUES (' + ($data -join ',') + ')')
}
function Add-MsiStream($Table, $Name, $Path) {
    $record = Invoke-MsiMethod $installer CreateRecord @(1)
    Invoke-MsiMethod $record SetStream @(1,$Path)
    Invoke-MsiSql ("INSERT INTO ~$Table~ (~Name~,~Data~) VALUES ('$Name',?)".Replace('~',[char]96)) $record
}
function Get-LapisGuid([string]$Identity) {
    # Stable component IDs for each installed path and ProductCode per version.
    $sha = [Security.Cryptography.SHA256]::Create()
    try { $bytes = $sha.ComputeHash([Text.Encoding]::UTF8.GetBytes("Lapis++ Windows x64|$Identity")) }
    finally { $sha.Dispose() }
    ([guid]::new([byte[]]$bytes[0..15])).ToString('B').ToUpperInvariant()
}
$columns = @{}
$db = Invoke-MsiMethod $installer OpenDatabase @($Destination,3)
$summary = $db.GetType().InvokeMember('SummaryInformation','GetProperty',$null,$db,@(12))
foreach ($entry in @{2='Installation Database';3="Lapis++ $Version";4='Lapis++';7='x64;1033';
    9=[guid]::NewGuid().ToString('B').ToUpperInvariant();14=500;15=10;18='Lapis++ packaging'}.GetEnumerator()) {
    $summary.GetType().InvokeMember('Property','SetProperty',$null,$summary,@($entry.Key,$entry.Value))
}
Invoke-MsiMethod $summary Persist
New-MsiTable Property 'Property CHAR(72) NOT NULL,Value CHAR(0) NOT NULL LOCALIZABLE' Property
$upgrade = '{1089188D-F741-4161-8E15-B42BC001818D}'
$props = @{
    ProductCode=(Get-LapisGuid "version $Version"); UpgradeCode=$upgrade; ProductName='Lapis++'
    ProductVersion=$Version; ProductLanguage='1033'; Manufacturer='Lapis++'; INSTALLLEVEL='1'
    ARPPRODUCTICON='Lapis.ico'; ARPNOMODIFY='1'; ARPHELPLINK='https://github.com/JaimeAzcona/Lapis-CPP'
    SecureCustomProperties='OLDLAPIS;NEWERLAPIS'
}
foreach ($p in $props.GetEnumerator()) { Add-MsiRow Property @($p.Key,$p.Value) }
New-MsiTable Directory 'Directory CHAR(72) NOT NULL,Directory_Parent CHAR(72),DefaultDir CHAR(255) NOT NULL LOCALIZABLE' Directory
Add-MsiRow Directory @('TARGETDIR',$null,'SourceDir')
Add-MsiRow Directory @('LocalAppDataFolder','TARGETDIR','.')
Add-MsiRow Directory @('ProgramMenuFolder','TARGETDIR','.')
Add-MsiRow Directory @('Programs','LocalAppDataFolder','Programs')
Add-MsiRow Directory @('INSTALLDIR','Programs','Lapis++')
New-MsiTable Feature 'Feature CHAR(38) NOT NULL,Feature_Parent CHAR(38),Title CHAR(64) LOCALIZABLE,Description CHAR(255) LOCALIZABLE,Display SHORT,Level SHORT NOT NULL,Directory_ CHAR(72),Attributes SHORT NOT NULL' Feature
Add-MsiRow Feature @('IDE',$null,'Lapis++',$null,1,1,'INSTALLDIR',16)
Add-MsiRow Feature @('OpenWith','IDE','Open With for .dev projects',$null,2,2,$null,16)
New-MsiTable FeatureComponents 'Feature_ CHAR(38) NOT NULL,Component_ CHAR(72) NOT NULL' 'Feature_,Component_'
New-MsiTable Component 'Component CHAR(72) NOT NULL,ComponentId CHAR(38),Directory_ CHAR(72) NOT NULL,Attributes SHORT NOT NULL,Condition CHAR(255),KeyPath CHAR(72)' Component
New-MsiTable File 'File CHAR(72) NOT NULL,Component_ CHAR(72) NOT NULL,FileName CHAR(255) NOT NULL LOCALIZABLE,FileSize LONG NOT NULL,Version CHAR(72),Language CHAR(20),Attributes SHORT,Sequence SHORT NOT NULL' File
New-MsiTable Media 'DiskId SHORT NOT NULL,LastSequence SHORT NOT NULL,DiskPrompt CHAR(64) LOCALIZABLE,Cabinet CHAR(255),VolumeLabel CHAR(32),Source CHAR(72)' DiskId
New-MsiTable Icon 'Name CHAR(72) NOT NULL,Data OBJECT NOT NULL' Name
Add-MsiStream Icon 'Lapis.ico' "$PSScriptRoot\..\devcpp.ico"
$ddf = @('.OPTION EXPLICIT','.Set CabinetNameTemplate=payload.cab','.Set DiskDirectoryTemplate=.','.Set CompressionType=MSZIP','.Set Cabinet=on','.Set Compress=on','.Set MaxDiskSize=0')
New-MsiTable Registry 'Registry CHAR(72) NOT NULL,Root SHORT NOT NULL,Key CHAR(255) NOT NULL LOCALIZABLE,Name CHAR(255) LOCALIZABLE,Value CHAR(0) LOCALIZABLE,Component_ CHAR(72) NOT NULL' Registry
New-MsiTable RemoveFile 'FileKey CHAR(72) NOT NULL,Component_ CHAR(72) NOT NULL,FileName CHAR(255) LOCALIZABLE,DirProperty CHAR(72) NOT NULL,InstallMode SHORT NOT NULL' FileKey
$seq = 0
$dirs = @{''='INSTALLDIR'}
foreach ($file in (Get-ChildItem -LiteralPath $Stage -File -Recurse | Sort-Object FullName)) {
    $rel = $file.FullName.Substring($Stage.Length + 1)
    $folder = [IO.Path]::GetDirectoryName($rel)
    if (!$dirs.ContainsKey($folder)) {
        if ($folder.Contains('\')) { throw "Unexpected nested payload $folder" }
        $dirs[$folder] = 'D' + $dirs.Count
        Add-MsiRow Directory @($dirs[$folder],'INSTALLDIR',("DIR$($dirs.Count)|$folder"))
    }
    $seq++
    $id = 'F' + $seq
    $comp = 'C' + $seq
    # Per-user components need an HKCU key path, stable across file ordering.
    $key = 'K' + $seq
    $guid = Get-LapisGuid "user-file $rel"
    Add-MsiRow Registry @($key,1,'Software\Lapis++\Setup\Files',$guid,'#1',$comp)
    Add-MsiRow Component @($comp,$guid,$dirs[$folder],260,$null,$key)
    Add-MsiRow FeatureComponents @('IDE',$comp)
    $fileVersion = $null
    if ($file.Extension -eq '.exe' -and $file.VersionInfo.FileVersion) {
        $info = $file.VersionInfo
        $fileVersion = "$($info.FileMajorPart).$($info.FileMinorPart).$($info.FileBuildPart).$($info.FilePrivatePart)"
    }
    Add-MsiRow File @($id,$comp,("FILE$seq|"+$file.Name),$file.Length,$fileVersion,$null,512,$seq)
    # Feed makecab ASCII-only file IDs so it also works below non-ASCII build paths.
    Copy-Item -LiteralPath $file.FullName -Destination "$work\$id"
    $ddf += "$id $id"
}
Set-Content -LiteralPath "$work\payload.ddf" -Value $ddf -Encoding ascii
Push-Location $work
try {
    & "$env:windir\System32\makecab.exe" /F payload.ddf > makecab.log
    if ($LASTEXITCODE -or !(Test-Path payload.cab)) { throw "Cabinet failed, see $work\makecab.log" }
} finally { Pop-Location }
Add-MsiRow Media @(1,$seq,$null,'#payload.cab',$null,$null)
Add-MsiStream '_Streams' 'payload.cab' "$work\payload.cab"
Add-MsiRow Component @('Menu',(Get-LapisGuid 'Menu'),'INSTALLDIR',260,$null,'MenuKey')
Add-MsiRow FeatureComponents @('IDE','Menu')
# Uninstall only empty product directories. Never target Programs, config or project files.
foreach ($dir in $dirs.Values) { Add-MsiRow RemoveFile @("Empty$dir",'Menu',$null,$dir,2) }
Add-MsiRow Registry @('MenuKey',1,'Software\Lapis++\Setup','Location','[INSTALLDIR]','Menu')
New-MsiTable Shortcut 'Shortcut CHAR(72) NOT NULL,Directory_ CHAR(72) NOT NULL,Name CHAR(128) NOT NULL LOCALIZABLE,Component_ CHAR(72) NOT NULL,Target CHAR(72) NOT NULL,Arguments CHAR(255),Description CHAR(255) LOCALIZABLE,Hotkey SHORT,Icon_ CHAR(72),IconIndex SHORT,ShowCmd SHORT,WkDir CHAR(72)' Shortcut
Add-MsiRow Shortcut @('StartMenu','ProgramMenuFolder','Lapis++','Menu','[INSTALLDIR]devcpp.exe',$null,'Lapis++ IDE',$null,'Lapis.ico',0,1,'INSTALLDIR')
Add-MsiRow Component @('ProjectVerb',(Get-LapisGuid 'ProjectVerb'),'INSTALLDIR',260,$null,'Command')
Add-MsiRow FeatureComponents @('OpenWith','ProjectVerb')
Add-MsiRow Registry @('Command',1,'Software\Classes\LapisPP.Project\shell\open\command',$null,'"[INSTALLDIR]devcpp.exe" "%1"','ProjectVerb')
Add-MsiRow Registry @('TypeIcon',1,'Software\Classes\LapisPP.Project\DefaultIcon',$null,'"[INSTALLDIR]Icons\dev.ico",0','ProjectVerb')
Add-MsiRow Registry @('OpenWithDev',1,'Software\Classes\.dev\OpenWithProgids','LapisPP.Project','#x','ProjectVerb')
New-MsiTable Upgrade 'UpgradeCode CHAR(38) NOT NULL,VersionMin CHAR(20),VersionMax CHAR(20),Language CHAR(255),Attributes LONG NOT NULL,Remove CHAR(255),ActionProperty CHAR(72) NOT NULL' 'UpgradeCode,VersionMin,VersionMax,Language,Attributes'
Add-MsiRow Upgrade @($upgrade,$null,$Version,$null,1,$null,'OLDLAPIS')
Add-MsiRow Upgrade @($upgrade,$Version,$null,$null,2,$null,'NEWERLAPIS')
New-MsiTable LaunchCondition 'Condition CHAR(255) NOT NULL,Description CHAR(255) NOT NULL LOCALIZABLE' Condition
Add-MsiRow LaunchCondition @('Installed OR NOT NEWERLAPIS','A newer version of Lapis++ is already installed.')
Add-MsiRow LaunchCondition @('NOT ALLUSERS','Install Lapis++ for the current user only.')
$sequence = [ordered]@{
    FindRelatedProducts=25; LaunchConditions=100; CostInitialize=800; FileCost=900; CostFinalize=1000
    MigrateFeatureStates=1200; InstallValidate=1400; InstallInitialize=1500; RemoveExistingProducts=1510
    ProcessComponents=1600; UnpublishFeatures=1800; RemoveRegistryValues=2600; RemoveShortcuts=3200
    RemoveFiles=3500; InstallFiles=4000; CreateShortcuts=4500; WriteRegistryValues=5000
    RegisterUser=6000; RegisterProduct=6100; PublishFeatures=6300; PublishProduct=6400; InstallFinalize=6600
}
New-MsiTable InstallExecuteSequence 'Action CHAR(72) NOT NULL,Condition CHAR(255),Sequence SHORT' Action
foreach ($step in $sequence.GetEnumerator()) { Add-MsiRow InstallExecuteSequence @($step.Key,$null,$step.Value) }
Invoke-MsiMethod $db Commit
Write-Host "Created $Destination with $seq files"
