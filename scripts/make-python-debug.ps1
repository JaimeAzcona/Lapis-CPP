# Maintainer only. Tests and the IDE never download or install debugpy.
param([switch]$Acquire)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$base = Join-Path $root 'third_party\out\python-debug-1.8.22'
$cache = Join-Path $base 'artifacts'
[void][IO.Directory]::CreateDirectory($cache)
function Confirm-Artifact($Name, $Sha) {
    $path = Join-Path $cache $Name
    if (!(Test-Path -LiteralPath $path)) {
        if (!$Acquire) { throw "Stage approved offline artifact $path first." }
        $release = Invoke-RestMethod 'https://pypi.org/pypi/debugpy/1.8.22/json'
        $asset = $release.urls | Where-Object filename -eq $Name
        if ($asset.digests.sha256 -ne $Sha -or $asset.url -notlike 'https://files.pythonhosted.org/packages/*') {
            throw "Unexpected upstream metadata for $Name"
        }
        curl.exe --proto '=https' -fsS --retry 2 $asset.url -o $path
        if ($LASTEXITCODE) { throw "Download failed for $Name" }
    }
    if ((Get-FileHash -LiteralPath $path).Hash -ne $Sha) { throw "SHA-256 mismatch for $Name" }
    Write-Host "Verified $Name $Sha"
    return $path
}
$native = Confirm-Artifact 'debugpy-1.8.22-cp314-cp314-win_amd64.whl' 'd593a330297332ec435f3965c448b6d500e03f33675cf2063178bc76377a788e'
$universal = Confirm-Artifact 'debugpy-1.8.22-py2.py3-none-any.whl' 'a9e9d3550e15ca479c59333e90845029190531f0cacfedab3b815a57bd913947'
$source = Confirm-Artifact 'debugpy-1.8.22.tar.gz' 'e489c7268e1c7b41e13b438d9c533d2a7af73fb59bf8cd30fead8286c1c39c4e'
$stage = Join-Path $base ('stage-' + [guid]::NewGuid().ToString('N'))
$kit = Join-Path $stage 'Tools\PythonDebug\1.8.22'
[void][IO.Directory]::CreateDirectory($kit)
foreach ($wheel in $native,$universal) {
    $folder = if ($wheel -match 'cp314') { 'native' } else { 'universal' }
    [void][IO.Directory]::CreateDirectory("$kit\$folder")
    Copy-Item -LiteralPath $wheel -Destination $kit
    tar.exe -xf $wheel -C "$kit\$folder"
    if ($LASTEXITCODE) { throw "Could not unpack $wheel" }
}
Copy-Item -LiteralPath $source -Destination $kit
$epl = Join-Path $cache 'LICENSE-EPL'
if (!(Test-Path $epl) -and $Acquire) {
    curl.exe --proto '=https' -fsS https://raw.githubusercontent.com/microsoft/debugpy/e2208059db34fa1055c809ff0b303ae1cf1868d7/src/debugpy/_vendored/pydevd/LICENSE-EPL -o $epl
    if ($LASTEXITCODE) {throw 'Could not get the pydevd license'}
}
if ((Get-FileHash $epl).Hash -ne 'D8288E11FC42988629F7C0B649FA007332DD0187B010D025FEAF7B1925376E8D') {throw 'Invalid EPL notice'}
Copy-Item $epl, "$kit\native\debugpy-1.8.22.dist-info\licenses\LICENSE", "$kit\native\debugpy\ThirdPartyNotices.txt" -Destination $kit
Copy-Item "$root\Source\Lazarus\PythonDebug\*.py" -Destination $kit
@"
debugpy 1.8.22 by Microsoft (MIT). See LICENSE and ThirdPartyNotices.txt.
Includes PyDev.Debugger under EPL-1.0. See LICENSE-EPL.
Corresponding source is included in debugpy-1.8.22.tar.gz. Extract with tar -xf.
Upstream https://github.com/microsoft/debugpy/tree/v1.8.22
The Lapis++ Python entry scripts are GPL-2.0-or-later. See COPYING.txt.
"@ | Set-Content -LiteralPath "$kit\NOTICE.txt" -Encoding UTF8
Copy-Item "$root\LICENSE" -Destination "$kit\COPYING.txt"
tar.exe -acf "$stage\Lapis-Python-Debug-1.8.22.zip" -C $stage Tools
if ($LASTEXITCODE) {throw 'Debugger kit zip failed'}
Write-Host $kit
