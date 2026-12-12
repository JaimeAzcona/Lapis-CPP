<#
.SYNOPSIS
  Downloads pinned, project-local C/C++ toolchains for Lapis++ development and testing.

.DESCRIPTION
  Everything is placed under third_party\toolchains\ (git-ignored). Nothing is installed
  system-wide, no PATH or registry changes are made, and no admin rights are needed.
  Every archive is verified against a pinned SHA-256 before extraction; a mismatch aborts.

  Sources (official GitHub releases only):
    llvm-mingw  https://github.com/mstorsjo/llvm-mingw        (Apache-2.0 w/ LLVM exception + mingw-w64 licenses)
    WinLibs GCC https://github.com/brechtsanders/winlibs_mingw (GPLv3 w/ GCC runtime exception, mingw-w64 licenses)
    CMake       https://github.com/Kitware/CMake               (BSD-3-Clause)
    Ninja       https://github.com/ninja-build/ninja           (Apache-2.0)

.PARAMETER Only
  Optional subset of names to fetch: llvm-mingw, winlibs-gcc, cmake, ninja.
#>
param(
    [string[]]$Only
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'   # Invoke-WebRequest is very slow with the progress bar

$Root      = Split-Path -Parent $PSScriptRoot
$ToolRoot  = Join-Path $Root 'third_party\toolchains'
$Downloads = Join-Path $Root 'third_party\downloads'

$Toolchains = @(
    @{ Name = 'llvm-mingw'; Version = '20261202 (LLVM/Clang, clangd, lldb; UCRT, x86_64)'
       Url = 'https://github.com/mstorsjo/llvm-mingw/releases/download/20261202/llvm-mingw-20261202-ucrt-x86_64.zip'
       Sha256 = '89853ceeae5863c9e69b13576d0da910b586aff5b250a3a4c2951cd71b497158' },
    @{ Name = 'winlibs-gcc'; Version = 'GCC 16.2.0 + mingw-w64 14.0.0 r3 (POSIX threads, SEH, UCRT, x86_64)'
       Url = 'https://github.com/brechtsanders/winlibs_mingw/releases/download/16.2.0posix-23.1.3-14.0.0-ucrt-r3/winlibs-x86_64-posix-seh-gcc-16.2.0-mingw-w64ucrt-14.0.0-r3.zip'
       Sha256 = '3c69305081e4a647144339a936244fcf7d3d9e558319e1ad7be2cd2886d4b6a1' },
    @{ Name = 'cmake'; Version = '4.5.1'
       Url = 'https://github.com/Kitware/CMake/releases/download/v4.5.1/cmake-4.5.1-windows-x86_64.zip'
       Sha256 = 'bfe6eadb245dc8213e0d3feea316b520cb2aae92f5667ffd76059ba6b05c430c' },
    @{ Name = 'ninja'; Version = '1.13.2'
       Url = 'https://github.com/ninja-build/ninja/releases/download/v1.13.2/ninja-win.zip'
       Sha256 = '07fc8261b42b20e71d1720b39068c2e14ffcee6396b76fb7a795fb460b78dc65' }
)

New-Item -ItemType Directory -Force $ToolRoot, $Downloads | Out-Null

foreach ($t in $Toolchains) {
    if ($Only -and ($Only -notcontains $t.Name)) { continue }

    $dest = Join-Path $ToolRoot $t.Name
    $stamp = Join-Path $dest '.lapis-sha256'
    if ((Test-Path $stamp) -and ((Get-Content $stamp -Raw).Trim() -eq $t.Sha256)) {
        Write-Host "[skip] $($t.Name) already present ($($t.Version))"
        continue
    }

    $zip = Join-Path $Downloads ([IO.Path]::GetFileName($t.Url))
    if (-not (Test-Path $zip) -or ((Get-FileHash $zip -Algorithm SHA256).Hash -ne $t.Sha256.ToUpper())) {
        Write-Host "[get ] $($t.Name): $($t.Url)"
        Invoke-WebRequest -Uri $t.Url -OutFile $zip -UseBasicParsing
    }

    $hash = (Get-FileHash $zip -Algorithm SHA256).Hash
    if ($hash -ne $t.Sha256.ToUpper()) {
        Remove-Item $zip -Force
        throw "SHA-256 mismatch for $($t.Name): expected $($t.Sha256), got $hash. Archive deleted."
    }
    Write-Host "[ok  ] $($t.Name) SHA-256 verified"

    # Extract into a fresh, empty staging directory, then flatten a single top-level folder.
    $stage = Join-Path $ToolRoot ".stage-$($t.Name)"
    if (Test-Path $stage) { Remove-Item $stage -Recurse -Force }
    New-Item -ItemType Directory $stage | Out-Null
    Expand-Archive -Path $zip -DestinationPath $stage

    $items = @(Get-ChildItem $stage)
    $src = if ($items.Count -eq 1 -and $items[0].PSIsContainer) { $items[0].FullName } else { $stage }

    if (Test-Path $dest) { Remove-Item $dest -Recurse -Force }
    Move-Item $src $dest
    if (Test-Path $stage) { Remove-Item $stage -Recurse -Force }

    Set-Content -Path $stamp -Value $t.Sha256 -Encoding ascii
    Write-Host "[done] $($t.Name) -> $dest"
}
