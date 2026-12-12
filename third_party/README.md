# third_party

`scripts/fetch-toolchains.ps1` downloads these tools for development and testing.
Git ignores everything in this folder except this README.

| Name | Version | Source | Licence |
|---|---|---|---|
| llvm-mingw | 20261202 (Clang 23.1.7, clangd, lldb; UCRT, x86_64) | https://github.com/mstorsjo/llvm-mingw | Apache-2.0 with LLVM exception; mingw-w64 (ZPL/public domain and others) |
| WinLibs GCC | GCC 16.2.0, mingw-w64 14.0.0 r3 (POSIX threads, SEH, UCRT, x86_64) | https://github.com/brechtsanders/winlibs_mingw | GPLv3 with GCC Runtime Library Exception; mingw-w64; binutils GPLv3 |
| CMake | 4.5.1 | https://github.com/Kitware/CMake | BSD-3-Clause |
| Ninja | 1.13.2 | https://github.com/ninja-build/ninja | Apache-2.0 |

The script pins each archive to a SHA-256 hash and aborts if a download does not match.
None of these tools are bundled with or required by Lapis++. They are used to test
that Lapis++ works with modern toolchains.
