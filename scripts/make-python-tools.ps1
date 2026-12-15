# Optional Windows x64 offline kit. Never invoked by the IDE or the base package.
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
$base=Join-Path $root 'third_party\out\python-tools-1.1.414-24.24.0'
New-Item -ItemType Directory -Force -Path $base | Out-Null
$node=Join-Path $base 'node.zip'
$py=Join-Path $base 'pyright.tgz'
if (!(Test-Path $node)) {curl.exe -fLsS https://nodejs.org/dist/v24.24.0/node-v24.24.0-win-x64.zip -o $node}
if ((Get-FileHash $node -Algorithm SHA256).Hash -ne '97cde0e6f2bfc44422cdb37ea507ca06f257b8bd70852ee532d44684e46561fc') { throw 'Node integrity failure' }
if (!(Test-Path $py)) {curl.exe -fLsS https://registry.npmjs.org/pyright/-/pyright-1.1.414.tgz -o $py}
$hash=[Convert]::ToBase64String([Security.Cryptography.SHA512]::Create().ComputeHash([IO.File]::ReadAllBytes($py)))
if ($hash -cne 'FPZZb51jepDX4eP7TEYDeNFtmE3WgwkkEcJpvH3/QmUSsj0EAy3LXu+xB4T/FWDejtsXlCfFr/rbWFjwuwuXww==') {throw 'Pyright integrity failure'}
# Rebuild the kit from verified archives, never from an existing installation.
$stage=Join-Path $base ('stage-'+[guid]::NewGuid().ToString('N'))
$tools=Join-Path $stage 'Tools\Python'
$notices=Join-Path $tools 'notices'
[void][IO.Directory]::CreateDirectory($notices)
tar.exe -xf $node -C $tools --strip-components 1 node-v24.24.0-win-x64/node.exe node-v24.24.0-win-x64/LICENSE
if ($LASTEXITCODE) {throw 'extract Node'}
tar.exe -xf $py -C $tools
if ($LASTEXITCODE) {throw 'extract Pyright'}
foreach ($line in Get-Content "$PSScriptRoot\python-notices.sha256") {
    $hash,$file,$url=$line.Split(' ')
    $target=Join-Path $notices $file
    $cached=Join-Path "$base\notices" $file
    if (Test-Path -LiteralPath $cached) {Copy-Item -LiteralPath $cached -Destination $target}
    else {curl.exe -fsSL $url -o $target}
    if ((Get-FileHash -LiteralPath $target).Hash -ne $hash) {throw "License verification failed for $file"}
}
$modules=(Get-Content "$tools\package\dist\vendor.js.map" -Raw | ConvertFrom-Json).sources | ForEach-Object {
    if ($_ -notmatch '/\.pnpm/([^/]+)/node_modules/') {throw "Unknown module $_"}
    $Matches[1]
} | Sort-Object -Unique
foreach ($m in $modules) {
    $notice=if ($m -like '@yarnpkg+*') {'yarn'} else {$m}
    if (!(Test-Path -LiteralPath "$notices\$notice.txt")) {throw "Missing notice for $m"}
}
$modules | Set-Content "$notices\vendor-modules.txt" -Encoding ascii
& "$tools\node.exe" --version
if ($LASTEXITCODE) {throw 'Node failed'}
& "$tools\node.exe" "$tools\package\index.js" --version
if ($LASTEXITCODE) {throw 'Pyright failed'}
$zip=Join-Path $stage 'Lapis-Python-tools-1.1.414-24.24.0.zip'
tar.exe -acf $zip -C $stage Tools
if ($LASTEXITCODE) {throw 'zip failed'}
Write-Host "$zip $((Get-Item $zip).Length) bytes compressed"
Write-Host "$((Get-ChildItem $tools -Recurse -File | Measure-Object Length -Sum).Sum) bytes installed"
