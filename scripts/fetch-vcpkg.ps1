<#
.SYNOPSIS
  Fetches a pinned vcpkg release into third_party\vcpkg (git-ignored) for Lapis++ development and tests.

.DESCRIPTION
  Clones https://github.com/microsoft/vcpkg (MIT) at a pinned release tag, checks that the tag
  points at the pinned commit, then downloads vcpkg.exe from the vcpkg-tool release that this vcpkg
  release names (https://github.com/microsoft/vcpkg-tool, MIT). vcpkg's own Windows bootstrap
  checks no hash, so this script does not use it: vcpkg.exe must match the SHA-256 that GitHub
  publishes for that release asset (pinned below) and carry a valid Microsoft Authenticode
  signature. A mismatch deletes the file and stops.

  Telemetry is switched off: the script writes vcpkg.disable-metrics into the vcpkg folder (what
  bootstrap -disableMetrics does). The IDE also sets VCPKG_DISABLE_METRICS=1.

  Nothing is installed system-wide; no PATH, registry or environment changes; no admin rights.
  Packages that vcpkg later builds go into the vcpkg folder or the project's build folder.

.PARAMETER Force
  Delete an existing third_party\vcpkg first.
#>
param([switch]$Force)

$ErrorActionPreference = 'Stop'
$Root   = Split-Path -Parent $PSScriptRoot
$Target = Join-Path $Root 'third_party\vcpkg'
$Tag    = '2026.10.16'
$Commit = '9eec002df1cd109f8f104cd966a763daf9751489'
$ToolTag = '2026-09-26'   # VCPKG_TOOL_RELEASE_TAG in scripts\vcpkg-tool-metadata.txt of $Tag
$ToolSha256 = '2a4ae1467b9e797964c60c919d057b9e5dc1ec03f4b9632c1150026db25201f2'

if (Test-Path $Target) {
    if (-not $Force) {
        $have = (& git -C $Target rev-parse HEAD 2>$null)
        if ($have -eq $Commit -and (Test-Path (Join-Path $Target 'vcpkg.exe'))) {
            Write-Host "vcpkg $Tag already present: $Target"
            exit 0
        }
        throw "$Target exists but is not vcpkg $Tag with vcpkg.exe; rerun with -Force to replace it"
    }
    Remove-Item $Target -Recurse -Force
}

New-Item -ItemType Directory -Force (Split-Path $Target) | Out-Null
& git -c advice.detachedHead=false clone --quiet --depth 1 --branch $Tag https://github.com/microsoft/vcpkg.git $Target
if ($LASTEXITCODE -ne 0) { throw "git clone failed ($LASTEXITCODE)" }
$have = (& git -C $Target rev-parse HEAD)
if ($have -ne $Commit) {
    Remove-Item $Target -Recurse -Force
    throw "vcpkg tag $Tag is at $have, expected $Commit; removed the checkout"
}

$meta = Get-Content (Join-Path $Target 'scripts\vcpkg-tool-metadata.txt') -Raw
if ($meta -notmatch "VCPKG_TOOL_RELEASE_TAG=$ToolTag") { throw "vcpkg $Tag names another vcpkg-tool release than $ToolTag" }

# Telemetry off before vcpkg.exe ever runs
Set-Content -Value '' -Path (Join-Path $Target 'vcpkg.disable-metrics') -Force

$exe = Join-Path $Target 'vcpkg.exe'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
Invoke-WebRequest -UseBasicParsing -Uri "https://github.com/microsoft/vcpkg-tool/releases/download/$ToolTag/vcpkg.exe" -OutFile $exe
$sha = (Get-FileHash $exe -Algorithm SHA256).Hash.ToLower()
if ($sha -ne $ToolSha256) { Remove-Item $exe -Force; throw "vcpkg.exe SHA-256 $sha, expected $ToolSha256; deleted" }
$sig = Get-AuthenticodeSignature $exe
if ($sig.Status -ne 'Valid' -or $sig.SignerCertificate.Subject -notmatch 'O=Microsoft Corporation') {
    Remove-Item $exe -Force; throw "vcpkg.exe signature: $($sig.Status), $($sig.SignerCertificate.Subject); deleted"
}
Write-Host "vcpkg.exe: SHA-256 matches, signed by $($sig.SignerCertificate.Subject -replace ',.*')"
$env:VCPKG_DISABLE_METRICS = '1'
& $exe version | Select-Object -First 1
Write-Host "vcpkg $Tag ($Commit) ready in $Target; telemetry off"
