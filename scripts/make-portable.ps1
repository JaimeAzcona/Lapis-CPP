<#
.SYNOPSIS
  Assembles a self-contained, portable Lapis++ folder from the built devcpp.exe and the
  project-local toolchains, and optionally zips it.

.DESCRIPTION
  The folder needs nothing installed and nothing on PATH:

    devcpp.exe, ConsolePauser.exe, lapis-portable.txt (settings go to .\config, projects to .\Projects)
    AStyle\, ClangFormat\, Help\, Icons\, Lang\, Templates\
    Toolchains\winlibs-gcc   GCC, GDB, make (found by the IDE's compiler detection)
    Toolchains\llvm-mingw    Clang, clangd, clang-format, LLDB (x86_64 and i686 targets only)
    Tools\cmake, Tools\ninja CMake and Ninja (found by the IDE before PATH)
    vcpkg\                   with -IncludeVcpkg: the ports tree and vcpkg.exe (no downloads or builds)
    THIRD_PARTY_NOTICES.md, licenses\

  Inputs: devcpp.exe in the repository root (scripts\delphi-build.ps1), third_party\toolchains
  (scripts\fetch-toolchains.ps1) and, for -IncludeVcpkg, third_party\vcpkg (scripts\fetch-vcpkg.ps1).
  Only the -Output folder (and the zip next to it) is written. An existing -Output folder is
  replaced only with -Force.

.PARAMETER Lazarus
  Stage the native Win64 migration build in a fresh dist\Lapis++-Lazarus folder.
  This is an incomplete development package. Existing folders are never replaced.
.PARAMETER Output
  The folder to create (default: dist\Lapis++ in the repository).
#>
param(
    [string]$Output,
    [switch]$IncludeVcpkg,
    [switch]$Lazarus,
    [switch]$Zip,
    [switch]$Force
)

$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $PSScriptRoot
if ($Lazarus) {
    if ($Output -or $Force -or $Zip) { throw 'Use a fresh, fixed Lazarus output folder without -Force, -Output or -Zip' }
    $Output = Join-Path $Root 'dist\Lapis++-Lazarus'
}
if (-not $Output) { $Output = Join-Path $Root 'dist\Lapis++' }
$Output = [IO.Path]::GetFullPath($Output)
$tc = Join-Path $Root 'third_party\toolchains'
$exe = Join-Path $Root 'devcpp.exe'
if ($Lazarus) {
    $exe = Join-Path $Root 'third_party\out\IDE\devcpp.exe'
    $sdk = Join-Path $Root 'third_party\lazarus\sdk\{app}'
    if (!(Test-Path "$sdk\COPYING.txt")) { throw 'Missing local SDK notices' }
}

foreach ($need in @($exe, "$tc\winlibs-gcc\bin\gcc.exe", "$tc\llvm-mingw\bin\clang.exe", "$tc\cmake\bin\cmake.exe", "$tc\ninja\ninja.exe")) {
    if (-not (Test-Path $need)) { throw "Missing: $need (build the IDE and run scripts\fetch-toolchains.ps1 first)" }
}
if ($IncludeVcpkg -and -not (Test-Path (Join-Path $Root 'third_party\vcpkg\vcpkg.exe'))) {
    throw 'Missing: third_party\vcpkg\vcpkg.exe (run scripts\fetch-vcpkg.ps1 first)'
}
if (Test-Path $Output) {
    if (-not $Force) { throw "$Output exists: pass -Force to replace it" }
    # only a folder this script made (it carries the marker) is removed
    if (-not (Test-Path (Join-Path $Output 'lapis-portable.txt'))) { throw "$Output was not made by this script: not removing it" }
    Remove-Item $Output -Recurse -Force
}
New-Item -ItemType Directory $Output | Out-Null

function Copy-Tree([string]$From, [string]$To, [string[]]$ExcludeDirs = @()) {
    $rcArgs = @($From, $To, '/E', '/NFL', '/NDL', '/NJH', '/NJS', '/NP', '/R:1', '/W:1')
    if ($ExcludeDirs.Count) { $rcArgs += "/XD"; $rcArgs += $ExcludeDirs }
    & robocopy @rcArgs | Out-Null
    if ($LASTEXITCODE -ge 8) { throw "robocopy $From -> $To failed ($LASTEXITCODE)" }
    $global:LASTEXITCODE = 0
}

Write-Host 'IDE files...'
Copy-Item $exe $Output
foreach ($f in @('devcpp.exe.manifest', 'COPYING.txt', 'LICENSE', 'NEWS.txt', 'README.md')) {
    if ($Lazarus -and $f -eq 'devcpp.exe.manifest') {
        Copy-Item (Join-Path $Root 'Source\Lazarus\Lapis.manifest') (Join-Path $Output $f)
    } elseif (Test-Path (Join-Path $Root $f)) { Copy-Item (Join-Path $Root $f) $Output }
}
foreach ($d in @('AStyle', 'ClangFormat', 'Help', 'Icons', 'Lang', 'Templates')) {
    if (Test-Path (Join-Path $Root $d)) { Copy-Tree (Join-Path $Root $d) (Join-Path $Output $d) }
}
@'
This file makes Lapis++ portable: its settings are kept in the "config" folder and new projects
go to the "Projects" folder next to devcpp.exe, and nothing is written to %APPDATA% or the registry
(file associations are only changed if you ask for them in Environment Options).
Delete this file to keep the settings in %APPDATA% instead.
'@ | Set-Content (Join-Path $Output 'lapis-portable.txt') -Encoding ASCII

Write-Host 'ConsolePauser.exe (built with the bundled GCC)...'
$pauser = Join-Path $Output 'ConsolePauser.exe'
$originalPath = $env:PATH
$env:PATH = "$tc\winlibs-gcc\bin;" + $env:PATH
$flags = @()
if ($Lazarus) { $flags = @('-std=c++17','-municode','-DLAPIS_LAZARUS') }
& "$tc\winlibs-gcc\bin\g++.exe" -O2 -s -static @flags (Join-Path $Root 'Source\Tools\ConsolePauser\main.cpp') -o $pauser
$env:PATH = $originalPath
if ($LASTEXITCODE -ne 0 -or -not (Test-Path $pauser)) { throw 'ConsolePauser.exe did not build' }

Write-Host 'Toolchains (this copies a few GB)...'
Copy-Tree "$tc\winlibs-gcc" (Join-Path $Output 'Toolchains\winlibs-gcc')
Copy-Tree "$tc\llvm-mingw" (Join-Path $Output 'Toolchains\llvm-mingw') @("$tc\llvm-mingw\aarch64-w64-mingw32", "$tc\llvm-mingw\armv7-w64-mingw32")
Copy-Tree "$tc\cmake" (Join-Path $Output 'Tools\cmake')
Copy-Tree "$tc\ninja" (Join-Path $Output 'Tools\ninja')

if ($IncludeVcpkg) {
    Write-Host 'vcpkg (ports and vcpkg.exe; no downloads, builds or installed packages)...'
    $v = Join-Path $Root 'third_party\vcpkg'
    Copy-Tree $v (Join-Path $Output 'vcpkg') @("$v\.git", "$v\buildtrees", "$v\downloads", "$v\packages", "$v\installed", "$v\archives")
}

Write-Host 'Licences...'
$lic = Join-Path $Output 'licenses'
New-Item -ItemType Directory $lic | Out-Null
Copy-Item (Join-Path $Root 'COPYING.txt') (Join-Path $lic 'Lapis++-GPL-2.0.txt')
Copy-Item "$tc\llvm-mingw\LICENSE.TXT" (Join-Path $lic 'llvm-mingw-LICENSE.txt')
Copy-Item "$tc\llvm-mingw\share\make\COPYING.txt" (Join-Path $lic 'GPL-3.0.txt')
Copy-Item "$tc\cmake\doc\cmake\LICENSE.rst" (Join-Path $lic 'CMake-LICENSE.rst')
$gccVersion = ((Get-Content "$tc\winlibs-gcc\version_info.txt" -TotalCount 1) -replace '^winlibs personal build version\s*', '').Trim()
$llvmVersion = ((& "$tc\llvm-mingw\bin\clang.exe" --version | Select-Object -First 1) -replace '\s*\(.*$', '').Trim()
$cmakeVersion = ((& "$tc\cmake\bin\cmake.exe" --version | Select-Object -First 1) -replace '^cmake version\s*', '').Trim()
$ninjaVersion = (& "$tc\ninja\ninja.exe" --version).Trim()
$vcpkgRow = if ($IncludeVcpkg) { "| vcpkg (vcpkg\) | see vcpkg\LICENSE.txt and third_party\README.md of the Lapis++ sources | MIT | vcpkg\LICENSE.txt | https://github.com/microsoft/vcpkg |`n" } else { '' }
@"
# Third-party components in this folder

Lapis++ is free software under the GNU General Public License, version 2 or later
(licenses\Lapis++-GPL-2.0.txt). It is a fork of Embarcadero Dev-C++ (based on Orwell Dev-C++ and
Bloodshed Dev-C++); their copyright notices are kept in the sources.

The compilers and tools below are unmodified copies of the upstream binary releases. Each keeps
its own licence; programs you build with them are yours (the GCC Runtime Library Exception and
the LLVM exception cover the runtime code the compilers put into your programs).

| Component | Version | Licence | Licence text | Upstream and sources |
|---|---|---|---|---|
| WinLibs GCC (Toolchains\winlibs-gcc): GCC, binutils, GDB, GNU make, mingw-w64 | $gccVersion | GPL-3.0 (GCC with the GCC Runtime Library Exception; GDB, binutils, make), mingw-w64 runtime (ZPL and public domain), Python 3.9 for GDB (PSF) | licenses\GPL-3.0.txt; Toolchains\winlibs-gcc\lib\python3.9\LICENSE.txt | https://github.com/brechtsanders/winlibs_mingw (build scripts, source tarball links), https://gcc.gnu.org, https://sourceware.org/gdb, https://www.mingw-w64.org |
| llvm-mingw (Toolchains\llvm-mingw): Clang, LLD, clangd, clang-format, LLDB, libc++, mingw-w64 | $llvmVersion | Apache-2.0 with LLVM Exceptions; mingw-w64 and its tools (see the licence file) | licenses\llvm-mingw-LICENSE.txt | https://github.com/mstorsjo/llvm-mingw |
| CMake (Tools\cmake) | $cmakeVersion | BSD-3-Clause; bundled libraries under their own licences | licenses\CMake-LICENSE.rst; Tools\cmake\doc\cmake | https://github.com/Kitware/CMake |
| Ninja (Tools\ninja) | $ninjaVersion | Apache-2.0 | the Apache License 2.0 text at the top of licenses\llvm-mingw-LICENSE.txt | https://github.com/ninja-build/ninja |
$vcpkgRow| Artistic Style (AStyle) | 3.1, as shipped by Dev-C++ | MIT | AStyle\doc\LICENSE.md | https://astyle.sourceforge.net |
| clang-format (ClangFormat) | 12.0.0, as shipped by Dev-C++ | Apache-2.0 with LLVM Exceptions | licenses\llvm-mingw-LICENSE.txt | https://llvm.org |

GCC, binutils, GDB and GNU make are licensed under the GPL: their corresponding sources are
published by their projects and by WinLibs at the addresses above.
"@ | Set-Content (Join-Path $Output 'THIRD_PARTY_NOTICES.md') -Encoding UTF8

if ($Lazarus) {
    Copy-Item "$sdk\COPYING*.txt" $lic
    Copy-Item "$sdk\fpc\3.2.2\source\rtl\COPYING.FPC" $lic
    Copy-Item "$sdk\components\synedit\Contributors.txt" "$lic\SynEdit-Contributors.txt"
    Copy-Item "$Root\docs\LAZARUS_MIGRATION.md" $Output
    'Lapis++ Win64 migration build. See LAZARUS_MIGRATION.md for supported features.' |
        Set-Content "$Output\lapis-portable.txt" -Encoding ASCII
    @"
## Windows x64 development build

Built with Lazarus 4.6 and Free Pascal 3.2.2. See licenses for the SDK notices,
LCL and LazUtils modified LGPL terms, and FPC runtime and FCL terms.
SynEdit and SynHighlighterCpp are used under their GPL v2 or later option.
Copyright 1998 Martin Waldenburg. Original C++ highlighter by Michael Trier.
See SynEdit-Contributors.txt for the Lazarus contributors.
TRegExpr copyright 1999-2004 Andrey V. Sorokin, modified LGPL option.
Project JEDI Windows API bindings include Microsoft and Marcel van Brakel
copyrights and are used under their LGPL option. The source headers are in
the Win64 SDK under fpc/3.2.2/source/packages/winunits-jedi/src.
This is a local, incomplete development build. Before redistribution supply
the matching source code, build scripts and notices for all covered components.
"@ | Add-Content "$Output\THIRD_PARTY_NOTICES.md" -Encoding UTF8
}

if ($Zip) {
    $zipPath = "$Output.zip"
    if (Test-Path $zipPath) { Remove-Item $zipPath -Force }
    Write-Host "Zip: $zipPath..."
    Compress-Archive -Path $Output -DestinationPath $zipPath -CompressionLevel Optimal
}

$size = [Math]::Round(((Get-ChildItem $Output -Recurse -File | Measure-Object Length -Sum).Sum / 1GB), 2)
Write-Host "Done: $Output ($size GB)"
