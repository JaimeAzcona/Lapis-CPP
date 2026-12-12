# third_party

`scripts/fetch-toolchains.ps1` downloads these tools for development and testing.
Git ignores everything in this folder except this README.

| Name | Version | Source | Licence |
|---|---|---|---|
| llvm-mingw | 20261202 (Clang 23.1.7, clangd, lldb; UCRT, x86_64) | https://github.com/mstorsjo/llvm-mingw | Apache-2.0 with LLVM exception; mingw-w64 (ZPL/public domain and others) |
| WinLibs GCC | GCC 16.2.0, mingw-w64 14.0.0 r3 (POSIX threads, SEH, UCRT, x86_64) | https://github.com/brechtsanders/winlibs_mingw | GPLv3 with GCC Runtime Library Exception; mingw-w64; binutils GPLv3 |
| CMake | 4.5.1 | https://github.com/Kitware/CMake | BSD-3-Clause |
| Ninja | 1.13.2 | https://github.com/ninja-build/ninja | Apache-2.0 |
| vcpkg (`third_party\vcpkg`, from `scripts/fetch-vcpkg.ps1`) | release 2026.10.16 (commit 9eec002d), vcpkg.exe 2026-09-26 | https://github.com/microsoft/vcpkg, https://github.com/microsoft/vcpkg-tool | MIT |

The script pins each archive to a SHA-256 hash and aborts if a download does not match.
`fetch-vcpkg.ps1` checks that the vcpkg tag is the pinned commit and that vcpkg.exe has the pinned
SHA-256 and a valid Microsoft signature; it switches vcpkg telemetry off. When vcpkg installs a
package it downloads the package's sources and its helper tools (for example PowerShell, 7-Zip,
MSYS2 packages) into `third_party\vcpkg\downloads`; vcpkg checks each against a SHA-512 pinned
in its port or tool list. Each package keeps its own licence (in `share\<package>\copyright` of
the install folder).
None of these tools are bundled with or required by Lapis++. They are used to test
that Lapis++ works with modern toolchains.
