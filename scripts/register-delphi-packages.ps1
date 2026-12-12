<#
.SYNOPSIS
  Registers the Lapis++ design-time packages with the Delphi IDE (like Component > Install Packages).

.DESCRIPTION
  The forms of devcpp.exe use components from these packages. Without them the IDE cannot load the
  forms ("Error reading form: class TdevFileMonitor not found") and batch builds stop on a dialog.

  Build the packages first (see docs/BUILDING.md). This script then adds each built design-time
  package to HKCU\Software\Embarcadero\BDS\<ver>\Known Packages, the key the IDE itself uses.
  - It refuses to run while any Delphi (bds.exe) is open, because the IDE rewrites that key on exit.
  - It first exports the key to a .reg backup next to this script's output folder.
  - It only adds or updates entries for packages it finds; nothing is removed.
  Run it from a normal PowerShell window. (Inside some sandboxed or packaged hosts, HKCU writes go to
  a private copy that Delphi never sees.)

.PARAMETER BplDir
  Where the packages were built. Default: the IDE's common Bpl folder.
#>
param(
    [string]$BplDir
)

$ErrorActionPreference = 'Stop'
$studio = Get-ChildItem 'C:\Program Files (x86)\Embarcadero\Studio' -Directory |
          Where-Object { Test-Path (Join-Path $_.FullName 'bin\bds.exe') } |
          Sort-Object { [version]$_.Name } | Select-Object -Last 1
if (-not $studio) { throw 'No Delphi installation found.' }
$ver = $studio.Name
if (-not $BplDir) { $BplDir = "C:\Users\Public\Documents\Embarcadero\Studio\$ver\Bpl" }

if (Get-Process bds -ErrorAction SilentlyContinue) {
    Write-Host 'Close all Delphi windows first: the IDE rewrites its package list when it exits.'
    exit 1
}

# Design-time packages (file name pattern -> description shown in Component > Install Packages)
$packages = [ordered]@{
    'SynEditDD*.bpl'           = 'TurboPack SynEdit Delphi designtime package'
    'dclSVGIconImageList*.bpl' = 'Ethea SVGIconImageList VCL components'
    'ClassBrowsing*.bpl'       = 'ClassBrowsing components'
    'DevCpp*.bpl'              = 'Dev-C++ Components'
}

$key = "HKCU:\Software\Embarcadero\BDS\$ver\Known Packages"
if (-not (Test-Path $key)) { throw "Registry key not found: $key (start Delphi once first)." }

$backupDir = Join-Path (Split-Path -Parent $PSScriptRoot) 'third_party\backup'
New-Item -ItemType Directory -Force $backupDir | Out-Null
$backup = Join-Path $backupDir "KnownPackages-$ver-$(Get-Date -Format 'yyyyMMdd-HHmmss').reg"
& reg.exe export "HKCU\Software\Embarcadero\BDS\$ver\Known Packages" $backup /y | Out-Null
Write-Host "Backup: $backup"

$missing = @()
foreach ($pattern in $packages.Keys) {
    $bpl = Get-ChildItem $BplDir -Filter $pattern -ErrorAction SilentlyContinue | Sort-Object LastWriteTime | Select-Object -Last 1
    if (-not $bpl) { $missing += $pattern; continue }
    New-ItemProperty -Path $key -Name $bpl.FullName -Value $packages[$pattern] -PropertyType String -Force | Out-Null
    Write-Host "Registered: $($bpl.FullName)"
}

# Read back to confirm the IDE will see the entries
$now = Get-ItemProperty $key
foreach ($pattern in $packages.Keys) {
    $hit = $now.PSObject.Properties | Where-Object { (Split-Path $_.Name -Leaf) -like $pattern }
    Write-Host ("  {0,-28} {1}" -f $pattern, $(if ($hit) { 'present' } else { 'NOT registered' }))
}
if ($missing.Count -gt 0) { Write-Host "Not built yet: $($missing -join ', ')"; exit 1 }
exit 0
