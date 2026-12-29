#requires -Version 7.3
# Offline Windows x64 packages. Run build-release.ps1 first.
[CmdletBinding()]
param(
    [string]$Dependencies = "$PSScriptRoot\..\third_party",
    [string]$Output,
    [string]$Binaries = "$PSScriptRoot\..\third_party\out\Release",
    [switch]$IdeOnly,
    [switch]$KeepStage,
    [string]$SignerThumbprint
)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$Dependencies = (Resolve-Path -LiteralPath $Dependencies).Path
$sdk = "$Dependencies\lazarus\sdk\{app}"
$spec = Get-Content "$PSScriptRoot\windows-payload.v1.json" -Raw | ConvertFrom-Json
if ($spec.schema -ne 1 -or $spec.target -ne 'win64' -or $spec.tools.Count -ne 4) { throw 'Invalid payload definition' }
if ((Get-Content "$root\Source\Version.pas" -Raw) -notmatch "LAPIS_VERSION = '(\d+\.\d+\.\d+)'") { throw 'Cannot identify product version' }
$version = $Matches[1]
$name = "Lapis++-$version-win64"
if (!$Output) { $Output = "$root\dist\$name" }
$Output = [IO.Path]::GetFullPath($Output).TrimEnd('\')
if (Test-Path -LiteralPath $Output) { throw "Use a fresh output folder. Already exists: $Output" }
$work = "$Output.partial-$([guid]::NewGuid().ToString('N'))"
$stage = "$work\installed"
$final = "$work\finished"
function Copy-VerifiedFile($Source,$Destination,$Hash) {
    [IO.File]::Copy($Source,$Destination)
    if ((Get-FileHash -LiteralPath $Destination).Hash -ne $Hash) { throw "SHA-256 mismatch $Source" }
}
function Assert-ReleaseExecutable([string]$Path, [string]$Subsystem) {
    $stream = [IO.File]::OpenRead($Path)
    $reader = $null
    try {
        $reader = [System.Reflection.PortableExecutable.PEReader]::new($stream, 'LeaveOpen')
        $image = $reader.PEHeaders
        if (!$image.IsExe -or $image.IsDll -or $image.CoffHeader.Machine -ne 'Amd64' -or
            $image.PEHeader.Magic -ne 'PE32Plus' -or $image.PEHeader.Subsystem -ne $Subsystem -or
            $image.SectionHeaders.Length -eq 0) {
            throw "Expected an AMD64 PE32+ $Subsystem executable"
        }
        $headerSize = $image.PEHeader.SizeOfHeaders
        if ($headerSize -le 0 -or $headerSize -gt $stream.Length) { throw 'Incomplete PE headers' }
        foreach ($section in $image.SectionHeaders) {
            if ($section.SizeOfRawData -eq 0) { continue }
            if ($section.SizeOfRawData -lt 0 -or $section.PointerToRawData -lt $headerSize -or
                ([long]$section.PointerToRawData + $section.SizeOfRawData) -gt $stream.Length) {
                throw "Incomplete PE section $($section.Name)"
            }
        }
    } catch {
        throw "Invalid release executable '$Path': $($_.Exception.GetBaseException().Message)"
    } finally {
        if ($reader) { $reader.Dispose() }
        $stream.Dispose()
    }
}
function Assert-ApprovedSignature($Path) {
    if (!$SignerThumbprint) { return }
    $sig = Get-AuthenticodeSignature -LiteralPath $Path
    if ($sig.Status -ne 'Valid' -or $sig.SignerCertificate.Thumbprint -ne $SignerThumbprint) {
        throw "Expected a valid approved signature on $Path"
    }
}
function Remove-OwnedStage([string]$Path) {
    if (([IO.File]::GetAttributes($Path) -band [IO.FileAttributes]::ReparsePoint) -or
        !$Path.StartsWith("$work\",[StringComparison]::OrdinalIgnoreCase) -and $Path -ne $work) {
        throw "Unexpected staging path $Path"
    }
    foreach ($child in [IO.Directory]::GetDirectories($Path)) { Remove-OwnedStage $child }
    foreach ($file in [IO.Directory]::GetFiles($Path)) { [IO.File]::Delete($file) }
    [IO.Directory]::Delete($Path)
}
if (!('PortableArchive' -as [type])) { Add-Type -Path "$PSScriptRoot\PortableArchive.cs" }
$archive = [PortableArchive]::new()
[void](New-Item -ItemType Directory -Path $work)
Write-Host "Private staging in $work"
try {
    foreach ($dir in $stage,$final,"$stage\Templates","$stage\Lang","$stage\ClangFormat","$stage\Icons","$stage\licenses") {
        [void][IO.Directory]::CreateDirectory($dir)
    }
    Copy-Item -LiteralPath "$Binaries\devcpp.exe","$Binaries\ConsolePauser.exe" -Destination $stage
    Assert-ReleaseExecutable "$stage\devcpp.exe" WindowsGui
    Assert-ReleaseExecutable "$stage\ConsolePauser.exe" WindowsCui
    foreach ($exe in 'devcpp','ConsolePauser') { Assert-ApprovedSignature "$stage\$exe.exe" }
    if ((Get-Item "$stage\devcpp.exe").VersionInfo.ProductVersion -ne $version) { throw 'Rebuild the IDE for this version' }
    foreach ($file in $spec.templates) { Copy-Item -LiteralPath "$root\Templates\$file" -Destination "$stage\Templates" }
    Copy-Item -LiteralPath "$root\Lang\English.lng" -Destination "$stage\Lang"
    Copy-VerifiedFile "$root\ClangFormat\clang-format.exe" "$stage\ClangFormat\clang-format.exe" $spec.formatterSha256
    foreach ($icon in 'dev','c','cpp','h','hpp','rc') {
        Copy-Item -LiteralPath "$root\Source\Images\associations\$icon.ico" -Destination "$stage\Icons"
    }
    Copy-Item -LiteralPath "$root\COPYING.txt","$root\LICENSE","$root\docs\WINDOWS-DISTRIBUTION.md","$root\docs\REDISTRIBUTION.md" -Destination $stage
    foreach ($notice in $spec.sdkNotices) {
        Copy-VerifiedFile "$sdk\$($notice.path)" "$stage\licenses\$($notice.name)" $notice.sha256
    }
    Copy-VerifiedFile "$Dependencies\toolchains\llvm-mingw\LICENSE.TXT" "$stage\licenses\llvm-mingw-LICENSE.txt" $spec.llvmNoticeSha256
    $metadata = [ordered]@{schema=1; product='Lapis++'; version=$version; target=$spec.target; sdk=$spec.sdk
        edition='installed-ide'; formatterSha256=$spec.formatterSha256; tools=@()}
    $metadata | ConvertTo-Json -Depth 6 | Set-Content "$stage\distribution.json" -Encoding utf8NoBOM
    Set-Content "$stage\lapis-installed.txt" -Encoding ascii -Value 'Per-user installation. See WINDOWS-DISTRIBUTION.md.'
    $required = @('devcpp.exe','ConsolePauser.exe','lapis-portable.txt','distribution.json','Templates/2-MultiFile.template')
    $edition = 'portable-ide'
    if (!$IdeOnly) {
        $edition = 'portable'
        $metadata.tools = $spec.tools
        foreach ($t in $spec.tools) {
            $archive.IncludeZip("$Dependencies\downloads\$([IO.Path]::GetFileName($t.url))",$t.sha256,$t.prefix,$t.destination,[string[]]$t.excludePrefixes)
            Write-Host "Verified $($t.name) $($t.sha256)"
        }
        $required += @('Toolchains/winlibs-gcc/bin/gcc.exe','Toolchains/winlibs-gcc/bin/g++.exe','Toolchains/winlibs-gcc/bin/gdb.exe',
            'Toolchains/llvm-mingw/bin/clang.exe','Toolchains/llvm-mingw/bin/clang++.exe','Toolchains/llvm-mingw/bin/clangd.exe',
            'Tools/cmake/bin/cmake.exe','Tools/ninja/ninja.exe','licenses/GPL-3.0.txt','licenses/CMake-LICENSE.rst')
    }
    # COM can retain handles beyond the last GC. Exit the authoring process before cleanup.
    & "$PSHOME\pwsh.exe" -NoProfile -NonInteractive -File "$PSScriptRoot\new-lapis-msi.ps1" -Stage $stage -Destination "$work\$name.msi" -Version $version
    if ($LASTEXITCODE) { throw 'MSI authoring failed' }
    Copy-Item -LiteralPath "$work\$name.msi" -Destination $final
    $metadata.edition = $edition
    $metadata | ConvertTo-Json -Depth 6 | Set-Content "$work\distribution.json" -Encoding utf8NoBOM
    Set-Content "$work\lapis-portable.txt" -Encoding ascii -Value 'Portable. Keep this marker and config-lazarus. See WINDOWS-DISTRIBUTION.md.'
    $archive.Include("$work\lapis-portable.txt",'lapis-portable.txt')
    $archive.Include("$work\distribution.json",'distribution.json')
    foreach ($file in Get-ChildItem -LiteralPath $stage -File -Recurse) {
        if ($file.Name -in 'lapis-installed.txt','distribution.json') { continue }
        $archive.Include($file.FullName,$file.FullName.Substring($stage.Length + 1).Replace('\','/'))
    }
    Write-Host "Compressing $edition"
    $count = $archive.Write("$final\$name-$edition.zip",$required)
    Write-Host "Hashed $count files"
    Get-ChildItem -LiteralPath $final -File | Sort-Object Name | ForEach-Object {
        '{0}  {1}' -f (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash,$_.Name
    } | Set-Content "$final\SHA256SUMS" -Encoding ascii
    [IO.Directory]::Move($final,$Output)
    Write-Host "Artifacts in $Output"
} finally {
    $archive.Dispose()
    if (!$KeepStage) { Remove-OwnedStage $work }
}
