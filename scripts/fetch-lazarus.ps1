# Extract the compiler locally. Do not run the installer or register packages.
$ErrorActionPreference = 'Stop'
$dest = Join-Path (Split-Path -Parent $PSScriptRoot) 'third_party\lazarus'
New-Item -ItemType Directory -Force -Path $dest | Out-Null

function Get-VerifiedArchive($Name, $Url, $Hash) {
    $path = Join-Path $dest $Name
    if (-not (Test-Path -LiteralPath $path)) {
        & curl.exe --proto '=https' --proto-redir '=https' -fsSL --retry 2 $Url -o $path
        if ($LASTEXITCODE) { throw "Download failed for $Name" }
    }
    if ((Get-FileHash -LiteralPath $path).Hash -ne $Hash) {
        throw "SHA-256 mismatch for $path. Inspect the cached archive before retrying."
    }
    $path
}

# SHA-256 from microsoft/winget-pkgs Lazarus.Lazarus 4.6 (x64)
$installer = Get-VerifiedArchive 'lazarus.exe' 'https://downloads.sourceforge.net/project/lazarus/Lazarus%20Windows%2064%20bits/Lazarus%204.6/lazarus-4.6-fpc-3.2.2-win64.exe' 'E53EF697644BFA9588CEE833EDD2C76AF42F79331FFF2EB9F730FEF86FBDA00F'
# ScoopInstaller/Main innounp 2.72.0
$zip = Get-VerifiedArchive 'innounp.zip' 'https://raw.githubusercontent.com/jrathlev/InnoUnpacker-Windows-GUI/aa211ee002394ce74dcffa2c35aac22454deaf06/innounp-2/bin/innounp-2.zip' 'd987918fa192bd05c775492be3f49b73cba526d74102c6bf7d81839c6ca445fa'
$dir = Join-Path $dest 'sdk\{app}'
$fpc = Join-Path $dir 'fpc\3.2.2'
$bin = Join-Path $fpc 'bin\x86_64-win64'
if (-not (Test-Path "$dest\extracted-4.6")) {
    Expand-Archive -LiteralPath $zip -DestinationPath "$dest\unpack" -Force
    Push-Location $dest
    try {
        & .\unpack\innounp.exe -x -y -q -b -dsdk lazarus.exe '{app}\*' *> unpack.log
        if ($LASTEXITCODE) { throw "Lazarus extraction failed. See $dest\unpack.log" }
    } finally { Pop-Location }
    New-Item -ItemType File -Path "$dest\extracted-4.6" | Out-Null
}
& "$bin\fpcmkcfg.exe" -d "basepath=$fpc" -o "$bin\fpc.cfg"
if ($LASTEXITCODE) { throw 'fpcmkcfg failed' }
& "$bin\fpc.exe" -iV
if ($LASTEXITCODE) { throw 'Compiler version check failed' }
