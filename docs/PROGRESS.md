# Lapis++ progress

Last updated: 2026-12-12 (session 1). Branch: `modernization`. Nothing has been pushed.

**IDE build status: NOT BUILT.** No Delphi compiler was available, so every Pascal change below is
**UNVERIFIED**: it has been reviewed by diff but not compiled or run. The toolchain behaviour those
changes rely on *is* verified by `scripts/test-toolchains.ps1` against real compilers.

## Done (verified)

| Item | Evidence |
|---|---|
| Repository assessment | [ARCHITECTURE.md](ARCHITECTURE.md) |
| Pinned, SHA-256-verified, project-local toolchains: llvm-mingw 20261202 (Clang 23.1.7, clangd, lldb), WinLibs GCC 16.2.0, CMake 4.5.1, Ninja 1.13.2 | `scripts/fetch-toolchains.ps1`: all four hashes verified; `clangd --version`, `cmake --version` and `ninja --version` run |
| Toolchain acceptance tests | `scripts/test-toolchains.ps1`: **24/24 PASS**, see the table below |

Acceptance results (2026-12-12, from `tests/toolchain/out/results.md`):

| Test | TDM-GCC 9.2 | GCC 16.2.0 | Clang 23.1.7 |
|---|---|---|---|
| C program compiles and runs | PASS | PASS | PASS |
| C++ program (STL) compiles and runs | PASS | PASS | PASS |
| Multi-file C + C++ program | PASS | PASS | PASS |
| Compile errors parsed to the right file and line (ProcessOutput port) | PASS | PASS | PASS |
| Unsupported option counted as an error | PASS | PASS | PASS (fails without the Compiler.pas fix) |
| IDE-style `-I` system include flags still compile | PASS | PASS | PASS |
| Legacy `.dev` project via `Makefile.win` + make | PASS | PASS | PASS |
| Failed make (missing source) shows up in the exit code; parser counts 0 errors | PASS | PASS | PASS |

`-std=`: GCC 16.2 and Clang 23.1 accept every choice the IDE now offers. TDM-GCC 9.2 rejects
`c++2b`, `gnu++2b`, `c++2c`, `gnu++2c` (and the final names `c23`, `c++20`/`23`/`26`). With the
parser fix, choosing one of those gives a counted compile error instead of a false success.

## Written, UNVERIFIED (needs a Delphi build)

| Commit | Change | Files |
|---|---|---|
| `fcf2c69` | Count file-less `error:`/`warning:` lines (Clang) as diagnostics | `Compiler.pas` |
| `670af50` | Detect Clang/llvm-mingw; scan `Toolchains\*`, `MinGW64` and PATH; name WinLibs GCC; probe macros with the compiler driver; quote compiler paths | `devCFG.pas`, `Version.pas` |
| `670af50` | Append C11/C17/C23 and C++14–26 `-std` choices (indices preserved) | `devCFG.pas` |
| `670af50` | `LoadSet` probes each compiler set at most once (was about N²×3 launches at startup) | `devCFG.pas` |
| `670af50` | Debugger: stop cleanly when there is no bin folder; clear path in the error when a Clang set has no gdb | `Debugger.pas` |
| (next commit) | A build fails when make or the compiler exits non-zero, even with no recognised error line. `RunAndGetOutputEx` returns the exit code after the process has really exited. Output is now read 8 KB at a time instead of 3 bytes. A final line with no newline is no longer dropped | `Utils.pas`, `devRun.pas`, `Compiler.pas` |

What to check once Delphi works: it compiles. Building a project with a missing source file shows
"[Error] The build command failed (exit code 2)..." and does not run the program. Abort during a build
still works, and Rebuild (make clean all) still succeeds. First run with a clean `%APPDATA%\Dev-Cpp` lists the TDM
sets and also any `Toolchains\<name>` sets. Existing configs and `.dev` projects load with their
`-std` choice unchanged. A Clang set compiles and runs `tests/toolchain/*`. Debug with a Clang set
that has no gdb shows an error and leaves the IDE usable.

## Blocked

| Item | Blocker | Who |
|---|---|---|
| Building and running the IDE | Delphi (Community Edition 10.4+) must be installed and registered. The GetIt style Windows10 Blue Whale is needed. The vendored SynEdit and SVGIconImageList packages only target ≤ 10.4 (see [BUILDING.md](BUILDING.md)) | User |

## Known limitations and pre-existing bugs found

- Fixed, unverified: build success used to depend only on the parsed error count. A project with a
  missing source file failed with make exit code 2 and 0 counted errors, so it was reported as a
  success. The new error message for this case is English-only; it is not yet in `Lang/*.lng`.
- Clang sets: profiling (gprof) is unavailable; debugging needs a gdb next to the compiler (WinLibs
  ships one, llvm-mingw does not).
- Macros for the class browser are still probed with `-std=gnu++11`, whatever standard is selected.
- Code completion and parsing run on the UI thread. The debugger uses the deprecated GDB annotation protocol.
- `AbortThread` only sets a flag; it does not kill the compiler process tree.

## Pending (prioritised)

See [MODERNIZATION_PLAN.md](MODERNIZATION_PLAN.md). Next, in order: build the IDE (user), `compile_commands.json` export (needed by clangd and CMake), the clangd LSP client,
GDB/MI.
