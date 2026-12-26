# Offline Windows x64 packages. Run build-release.ps1 first.
[CmdletBinding()]
param(
    [string]$Dependencies = "$PSScriptRoot\..\third_party",
    [string]$Output,
    [switch]$IdeOnly
)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$Dependencies = (Resolve-Path -LiteralPath $Dependencies).Path
$tc = "$Dependencies\toolchains"
$sdk = "$Dependencies\lazarus\sdk\{app}"
$bin = "$root\third_party\out\Release"
if ((Get-Content "$root\Source\Version.pas" -Raw) -notmatch "LAPIS_VERSION = '(\d+\.\d+\.\d+)'") { throw 'Cannot identify product version' }
$version = $Matches[1]
$name = "Lapis++-$version-win64"
if (!$Output) { $Output = "$root\dist\$name" }
$Output = [IO.Path]::GetFullPath($Output).TrimEnd('\')
if (Test-Path -LiteralPath $Output) { throw "Use a fresh output folder. Already exists: $Output" }
$work = "$Output.partial-$([guid]::NewGuid().ToString('N'))"
Write-Host "Private staging in $work"
$stage = "$work\installed"
$archive = "$work\Lapis++"
$final = "$work\finished"
foreach ($dir in $stage,$final,"$stage\Templates","$stage\Lang","$stage\ClangFormat","$stage\Icons","$stage\licenses") {
    [void][IO.Directory]::CreateDirectory($dir)
}
Copy-Item -LiteralPath "$bin\devcpp.exe","$bin\ConsolePauser.exe" -Destination $stage
foreach ($ext in '*.template','*.txt','*.bmp') { Copy-Item "$root\Templates\$ext" "$stage\Templates" }
Copy-Item -LiteralPath "$root\Lang\English.lng" -Destination "$stage\Lang"
Copy-Item -LiteralPath "$root\ClangFormat\clang-format.exe" -Destination "$stage\ClangFormat"
foreach ($icon in 'dev','c','cpp','h','hpp','rc') {
    Copy-Item -LiteralPath "$root\Source\Images\associations\$icon.ico" -Destination "$stage\Icons"
}
Copy-Item -LiteralPath "$root\COPYING.txt","$root\LICENSE","$root\docs\WINDOWS-DISTRIBUTION.md" -Destination $stage
$lic = "$stage\licenses"
Copy-Item "$sdk\COPYING*.txt" $lic
Copy-Item "$sdk\fpc\3.2.2\source\rtl\COPYING.FPC" $lic
Copy-Item "$sdk\components\synedit\Contributors.txt" "$lic\SynEdit-Contributors.txt"
Copy-Item "$tc\llvm-mingw\LICENSE.TXT" "$lic\llvm-mingw-LICENSE.txt"
Set-Content "$stage\lapis-installed.txt" -Encoding ascii -Value 'Per-user installation. See WINDOWS-DISTRIBUTION.md.'
foreach ($required in '2-ConsoleApp.template','2-MultiFile.template','ConsoleApp_c.txt','ConsoleApp_cpp.txt','MultiMain_cpp.txt','ball.bmp') {
    if (!(Test-Path -LiteralPath "$stage\Templates\$required")) { throw "Missing $required" }
}
& "$PSScriptRoot\new-lapis-msi.ps1" -Stage $stage -Destination "$work\$name.msi" -Version $version
# Release COM database handles before copying the committed MSI.
[GC]::Collect()
[GC]::WaitForPendingFinalizers()
Copy-Item -LiteralPath "$work\$name.msi" -Destination $final
[void][IO.Directory]::CreateDirectory($archive)
Get-ChildItem -LiteralPath $stage | Where-Object Name -ne 'lapis-installed.txt' |
    Copy-Item -Destination $archive -Recurse
Set-Content "$archive\lapis-portable.txt" -Encoding ascii -Value 'Portable. Keep this marker and config-lazarus. See WINDOWS-DISTRIBUTION.md.'
function Copy-BundledTool([string]$From,[string]$To) {
    Write-Host "Staging $From"
    & "$env:windir\System32\robocopy.exe" "$tc\$From" "$archive\$To" /E /XJ /NFL /NDL /NJH /NJS /NP /R:1 /W:1 /XD "$tc\llvm-mingw\aarch64-w64-mingw32" "$tc\llvm-mingw\armv7-w64-mingw32" | Out-Null
    if ($LASTEXITCODE -ge 8) { throw "Copy failed for $From" }
    $global:LASTEXITCODE = 0
}
$edition = 'portable-ide'
if (!$IdeOnly) {
    $edition = 'portable'
    Copy-BundledTool winlibs-gcc Toolchains\winlibs-gcc
    Copy-BundledTool llvm-mingw Toolchains\llvm-mingw
    Copy-BundledTool cmake Tools\cmake
    Copy-BundledTool ninja Tools\ninja
    foreach ($exe in 'winlibs-gcc\bin\gcc','winlibs-gcc\bin\g++','winlibs-gcc\bin\gdb','llvm-mingw\bin\clang','llvm-mingw\bin\clang++','llvm-mingw\bin\clangd') {
        if (!(Test-Path -LiteralPath "$archive\Toolchains\$exe.exe")) { throw "Missing $exe" }
    }
    foreach ($exe in 'cmake\bin\cmake','ninja\ninja') {
        if (!(Test-Path -LiteralPath "$archive\Tools\$exe.exe")) { throw "Missing $exe" }
    }
    Copy-Item "$tc\llvm-mingw\share\make\COPYING.txt" "$archive\licenses\GPL-3.0.txt"
    Copy-Item "$tc\cmake\doc\cmake\LICENSE.rst" "$archive\licenses\CMake-LICENSE.rst"
}
Add-Type -AssemblyName System.IO.Compression.FileSystem
$zipPath = "$final\$name-$edition.zip"
Write-Host "Compressing $edition"
[IO.Compression.ZipFile]::CreateFromDirectory($archive,$zipPath,[IO.Compression.CompressionLevel]::Fastest,$true)
Get-ChildItem -LiteralPath $final -File | Sort-Object Name | ForEach-Object {
    '{0}  {1}' -f (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash,$_.Name
} | Set-Content "$work\SHA256SUMS" -Encoding ascii
Copy-Item -LiteralPath "$work\SHA256SUMS" -Destination $final
# Same-volume commit. A failure or concurrent packager cannot replace existing output.
[IO.Directory]::Move($final,$Output)
Write-Host "Artifacts in $Output"
