# Lapis++ progress

Last updated: 2026-12-12 (session 2). Branch: `modernization`. Nothing has been pushed.

**IDE build status: BUILDS.** Delphi 13 Community Edition (Studio 37.0). Builds run unattended
through `scripts/delphi-build.ps1` (see [BUILDING.md](BUILDING.md)). Both the upstream baseline
(882c237, plus only the build fixes in `e71a419`, in a separate worktree) and this branch build, with
identical compiler warning/hint sets. `tests/ide/test-ide.ps1` runs the built IDE: **39/39 PASS** (full run at `524b146`); toolchain harness 24/24.

## Done (verified)

| Item | Evidence |
|---|---|
| Repository assessment | [ARCHITECTURE.md](ARCHITECTURE.md) |
| Pinned, SHA-256-verified, project-local toolchains: llvm-mingw 20261202 (Clang 23.1.7, clangd, lldb), WinLibs GCC 16.2.0, CMake 4.5.1, Ninja 1.13.2 | `scripts/fetch-toolchains.ps1`: all four hashes verified; `clangd --version`, `cmake --version` and `ninja --version` run |
| Toolchain acceptance tests | `scripts/test-toolchains.ps1`: **24/24 PASS**, see the table below |
| Unattended IDE build on Delphi 13 CE (`e71a419`): batch build with dialog handling and timeouts, package registration, resource compilation, Delphi 12+ fix for SVGIconImageList | Upstream baseline and branch both build; same warnings |
| IDE acceptance tests (`6c6846f`), run against the built `devcpp.exe` | **47/47 PASS** (full run before the release-preparation commit after `f0bf468`); toolchain harness 24/24 |
| Settings page (release prep a): Environment Options > **Tools** holds the former `devcpp.ini`-only settings: use clangd and its path, CMake builds and cmake.exe, the vcpkg folder, format on save, the crash-recovery interval. Empty paths mean "find it", and the page shows the program that would be used. At OK the entries are checked first (a changed clangd/cmake path must answer `--version` as clangd/CMake; a vcpkg folder needs vcpkg.exe and its CMake script; recovery 0 or 5-3600 s), nothing is stored while one is wrong; then they take effect at once (clangd restarts with the open files, recovery restarts on the new interval) and the settings are written to `devcpp.ini` immediately, not only at exit. Defaults button | IDE test `settings` |
| Lapis++ styles (Phase 7): **Lapis++ Light** and **Lapis++ Dark** in Environment Options and the first-run wizard, which now starts from Lapis++ Light and the Lapis Light editor colours. `LapisTheme.pas` makes each style the first time it is chosen, from the Windows10 / Windows10 Dark styles that ship with Delphi, read with Delphi's own `Vcl.StyleAPI`: every bitmap, style colour, font colour and system colour keeps its lightness and takes the sapphire hue (Dark also lifts black to navy). Two editor colour schemes, **Lapis Light** and **Lapis Dark** (`DefaultFiles.rc` 14001-15022), with their current-line colour. Existing settings keep their style | IDE test `theme` |
| Find in files over a folder (Phase 5): Search > Find in files > Where: Folder, with file masks. Runs on a worker thread; matches arrive in the Find results list in batches; the tab shows "searching..." and then the count. Skips folders starting with "." (such as .git), links, binary files and files over 32 MB; reads UTF-8, UTF-16 with BOM and ANSI. Stops after 20000 matches. A new search cancels the running one. Find only: Replace in files keeps the project/open/current scopes | IDE test `search-folder` |
| Git tab (Phase 8): a fourth tab in the left panel for the repository of the active file (else the project). Branch, upstream ahead/behind, and staged/changed/untracked files from `git status --porcelain=v2 -z`; Stage, Unstage, Diff, Discard (asks first; staged changes and untracked files are kept), Commit with a message. git.exe from PATH runs on a worker thread; paths go through `--pathspec-from-file`. Refreshes when the tab is opened, after Save, and after each action | IDE test `git` |
| Git history and branches (Phase 8): **History** shows `git log` (at most 200 commits) of the branch, or with one file selected, of that file (`--follow`). **Branches** lists the local branches: Switch (`git switch`, which keeps local changes or refuses when one would be overwritten), New... (`git switch -c`, name checked with `git check-ref-format`), Delete... (asks first; `git branch -d`, so only merged branches; never the current one) | IDE test `gitbranch` |
| Crash dialog: "Open an Issue" opens github.com/JaimeAzcona/Lapis-CPP/issues | built exe checked for the URL; dialog not driven by a test |
| Lapis++ name (Phase 7, first step): window title and taskbar `Lapis++ 0.1.0`; About, crash report and generated makefiles say "Lapis++ 0.1.0 (based on Embarcadero Dev-C++ 6.3)". Unchanged: `devcpp.exe`, `%APPDATA%\Dev-Cpp`, `<DEVCPPVERSION>` (6.3), upstream credits and links in About | IDE test `identity` |
| Debugging with Clang sets: a set without gdb.exe (llvm-mingw) uses the gdb of another detected set for the same architecture, else gdb.exe on PATH, and says so in the debug output | IDE test `debug-clang` |
| clang-format (Phase 5): a project's `.clang-format`/`_clang-format` is used; the buffer goes on stdin as UTF-8 with `--assume-filename`; stdout and stderr are kept apart, so a failure leaves the buffer as it is and shows the error (before, clang-format's error text replaced the code, and `.clang-format` files were never read); the caret stays on the same code (`--cursor`); the compiler set's clang-format is preferred (llvm-mingw: 23.1), else the bundled 12.0; optional format on save (`FormatOnSave=1` in `[FormatterClang]`) | IDE tests `format-*` |
| Crash recovery (Phase 5): every 15 s (`RecoveryInterval` in `devcpp.ini`, 0 = off) copies of unsaved buffers, untitled ones included, go to `<config>\recovery\session-<id>`; never to the user's files. Copies are dropped on save, close and normal exit; after a crash the next start offers to restore them (Yes restores, No deletes the copies, Cancel keeps them). A running instance's copies are never offered to another (lock file) | IDE test `recovery` |
| Fix: clangd messages that arrived faster than the UI handled them could be dispatched and freed twice (access violation in `TObject.Free`, seen twice in full test runs during the long vcpkg build). The queued procedure captured the reader loop's variable instead of its value | Full IDE suite twice after the fix, see below |
| vcpkg in manifest mode (Phase 4, first version): a CMake project with `vcpkg.json` is configured through vcpkg's toolchain file; vcpkg builds the dependencies with the project's compiler set (triplet `x64-mingw-static`, or `x86-` for 32-bit sets) into the build folder; vcpkg errors are listed at `vcpkg.json`; telemetry off; `scripts/fetch-vcpkg.ps1` | IDE tests `vcpkg-*` with GCC 16.2 and Clang 23.1 sets |
| Code completion through clangd: the existing completion list shows clangd's proposals, in clangd's order, and filters them as you type; the old parser is used when clangd does not have the file open | IDE test `clangd-complete` |
| Go to definition through clangd (Ctrl+Click, Goto Implementation `Shift+F12`, Goto Declaration `Ctrl+Shift+F12`), with the old parser as fallback | IDE test `clangd-goto` |
| Abort ends the whole build: make, the shells and compilers under it, at once, even while the build is silent (job object, `RunAndGetOutputEx`) | IDE test `abort` |
| CMake projects (Phase 3, first version): Compile/Rebuild/Clean/Run of files in a CMake tree; Ninja; CMake errors shown at their `CMakeLists.txt` line; clangd uses CMake's compile commands | IDE tests `cmake-*` with GCC 16.2 and Clang 23.1 sets |
| `compile_commands.json` written for `.dev` projects on every build (`89de580`); a file this IDE did not write is never overwritten | IDE tests `compile-commands`, `compile-commands-foreign-kept`; `clangd --check` loads it with 0 errors |
| clangd diagnostics while editing (Phase 2, first feature): wavy underlines, hover message, status bar summary, live update as you type, clean shutdown | IDE tests `clangd-*` with GCC 16.2 and Clang 23.1 sets |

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

IDE acceptance results (2026-12-12, from `tests/ide/out/results.md`; throwaway config folder,
toolchains found on PATH):

| Case | Result | Verifies |
|---|---|---|
| detect: first run finds Clang 23.1.7 and MinGW GCC 16.2.0 (Release + Debug each, no duplicates) | PASS | `670af50` detection, naming, dedup |
| detect-clang-exes: Clang set uses `clang.exe`/`clang++.exe`, no gdb | PASS | `670af50` |
| gcc-build: Rebuild All of the `.dev` fixture with GCC 16.2, 0 errors, exe produced | PASS | build pipeline, `5dfbb20` output reading |
| clang-build: same with Clang 23.1.7 | PASS | `670af50` |
| clang-bad-std: `-std=c++99` gives 1 counted error, shown in the message list; notes not misfiled | PASS | `fcf2c69`, `d78a0f1` |
| make-failure: a make recipe exits non-zero with no diagnostic: "Errors: 1" and "[Error] The build command failed (exit code 2)…" | PASS | `5dfbb20` |
| compile-commands: GCC build writes one entry per source (`geometry.cpp`, `main.cpp`, `util.c`), each with a full compiler path that exists; `clangd --check` reports 0 errors | PASS | `89de580` |
| compile-commands-foreign-kept: an existing `compile_commands.json` pointing elsewhere stays byte-identical | PASS | `89de580` |
| clangd-complete: typing `.` after `shapes.front()` (a `std::vector<Shape>`) lists clangd's 3 members; `he` narrows it to 1; Enter inserts `height` | PASS | `TClangd.Complete`, `TCodeCompletion.ShowStatements` |
| clangd-goto: Ctrl+Click on `s.area()` in `main.cpp` opens `shapes.h` at line 4, column 9, the exact position clangd reports (the old parser jumps to column 1) | PASS | `TClangd.FindDefinition` |
| clangd-{gcc,clang}-diagnostics: opening a file with 2 errors gives "clangd: 2 errors, 0 warnings" in the status bar; standard headers found through `--query-driver` | PASS | clangd integration |
| clangd-{gcc,clang}-live-update: replacing the editor text with a fixed version gives "clangd: no problems" (`didChange`) | PASS | clangd integration |
| clangd-{gcc,clang}-squiggles: the editor image shows a red wavy underline of 171 px under `undeclared_function`, and none (longest red run 7 px) after the fix | PASS | `TDiagnosticsPainter` |
| abort: a make recipe runs a 60 s `ping` below make; clicking "Abort compilation" ends it within 0.2 s, and the build ends | PASS | job object in `RunAndGetOutputEx` |
| cmake-{gcc,clang}: Execute > Compile on `src/main.cpp` of the CMake fixture (`tests/cmake/project`: static library, `include/` folder, C and C++20 sources) configures with Ninja and builds; `shapes.exe` prints the expected line; no rows in the message list; only `build/` is added to the source folder | PASS | CMake support |
| cmake-{gcc,clang}-clangd: before the first build clangd reports 5 errors (it cannot find `geometry.h`); after the build, with CMake's compile commands, it reports no problems | PASS | CMake + clangd |
| vcpkg-{gcc,clang}: Execute > Compile on the fmt fixture (`tests/vcpkg/project`, `vcpkg.json` lists `fmt`) installs fmt 12.2.0 with that set's compiler, builds, and `greet.exe` prints `19 + 23 =   42`; no rows in the message list; only `build/` is added to the source folder; clangd reports no problems (it finds fmt's headers through CMake's compile commands). Checked by hand: the GCC build's `libfmt.a` uses libstdc++ (`std::__cxx11`), the Clang build's uses libc++ (`std::__1`) | PASS | `CMakeCommand`, `FindVcpkgRoot`, `VcpkgTriplet` |
| debug-gcc: GDB/MI with GCC 16.2 and GDB 18.1: Debug stops at the start of `main`; Continue stops at a breakpoint set with Toggle Breakpoint; `print x` in the GDB box answers 20; the Evaluate box gives `x * 3` = 60; a watch on a struct shows its members as child nodes; Next line steps; the CPU window shows registers, disassembly and the backtrace; Stop leaves no gdb or program process | PASS | `Debugger.pas`, `DebugReader.pas` |
| debug-clang: the same steps with the Clang 23.1 Debug set; the debug output names the borrowed gdb (WinLibs GDB 18.1) | PASS | `FallbackGdb` |
| identity: the main window title is `Lapis++ 0.1.0` | PASS | `version.pas` |
| gitbranch: branches main, merged-old, unmerged; History of the branch (2 commits in order) and of notes.txt; New... makes topic/x current; the list shows 4 branches with the current one selected; switching to unmerged is refused by git and the local edit stays; switching to main carries the edit; Delete merged-old after Yes removes it; Delete unmerged after Yes is refused by git; Delete on the current branch only explains | PASS | `GitPanel.pas` |
| git: a throwaway repository with a changed, a to-be-discarded and an untracked file; the tab lists them; Stage, Unstage, Diff, Discard (No keeps the change, Yes restores it), Commit (git log shows the subject and the two files), checked against git; saves `out/git-tab.png` | PASS | `GitPanel.pas` |
| gitremote: a bare origin and two clones. Fetch shows behind 1; Pull fast-forwards; Push publishes; a diverged Pull is refused (`--ff-only`); Merge lists the other branches (no `origin/HEAD`), stops on a conflict, the summary shows the merge and the message is prepared from MERGE_MSG; Stage of a file that still has conflict markers asks (No keeps it unresolved); Diff opens the diff window (coloured, line numbers, combined `--cc` diffs); Merge... while merging offers abort, which restores the branch; Stash saves (with untracked files) and Pop restores; Add/Remove remote (Remove asks) | PASS | `GitDialogs.pas`, `GitPanel.pas` |
| settings: the page shows the ini values and the clangd/cmake that would be used; cmake.exe as clangd, a folder without vcpkg and a 3 s interval are each refused (the dialog stays, the ini is unchanged); good entries are in `devcpp.ini` right after OK and on the page after a restart; Defaults resets the page; Cancel stores nothing | PASS (full run: 39/40, the miss was this test reading `devcpp.ini` while the IDE rewrote it; the test now reads again until the key is there, then passed) | `ToolsOptions.pas` |
| theme: a fresh configuration's wizard picks Lapis++ Light (`Style=9`) and the Lapis Light keywords (`ReservedWord=$00913D0B, ..., bold`); status bar colour: Windows10 #F3F3F3 (grey), Lapis++ Light #EFF2F7, Lapis++ Dark #0F1929; Tools > Editor Options sent as a command under the dark style, Lapis Dark chosen in the colour list, OK: editor background #0F1A2E, current line #16243D. Screenshots `out/theme-*.png` | PASS | `LapisTheme.pas` |
| search-folder: 3000 files of 200 lines plus matches in nested folders, a UTF-8 file, and decoys (.git folder, binary file, file outside the masks); any case gives the 4 expected rows, Match case 3; the IDE answers WM_NULL within 1 s throughout (slowest 86 ms); Enter on a result opens the file at the line | PASS | `FolderSearch.pas` |
| format-project-style: with the Clang set, Format > clang-format > Format Current File applies `IndentWidth: 8` from the folder's `.clang-format`; a UTF-8 comment (`café —`) survives; the file on disk is unchanged | PASS | `ClangFormatEditor` |
| format-error-safe: with an invalid `.clang-format`, the buffer is unchanged and a warning is shown | PASS | `ClangFormatEditor` |
| format-on-save: with `FormatOnSave=1` and no `.clang-format`, File > Save writes the file formatted in the configured style (LLVM, indent 2) | PASS | `TEditor.Save` |
| recovery: edit `kept.cpp` and a new untitled file; copies of both appear; kill the IDE; the next start asks, Yes restores both edits into editors; closing normally and declining to save leaves no copies; `kept.cpp` on disk is never changed | PASS | `TRecovery` |
| vcpkg-unknown-port: a dependency vcpkg does not know is listed at `vcpkg.json` with vcpkg's message ("lapis-no-such-port does not exist"), and nothing else is listed | PASS | `ProcessCMakeLine` |
| cmake-compile-error: a C++ error is listed at `main.cpp` line 7, and nothing else is listed | PASS | `ProcessCMakeLine` filter |
| cmake-configure-error: `add_executable` with a missing source is listed at its `CMakeLists.txt` line | PASS | `ProcessCMakeLine` |
| clangd-{gcc,clang}-shutdown: one clangd per IDE, gone after the IDE closes; no files written next to the source | PASS | `TLspClient.Stop` |
| clangdnav: main.cpp and shapes.h open; Search > Find References on `area` lists its declaration (shapes.h 4:9) and both uses (main.cpp 5:19, 5:30) in Find results; Rename Symbol to `surface` changes both editors and writes nothing to disk; typing `scale(` shows clangd's signature `scale(int value, int factor) -> int` in the argument tip | PASS | `ClangdActions.pas`, `TClangd.References/Rename/SignatureHelp` |
| search-folder (Stop): Esc in Find results while a 3000-file search runs stops it; the tab says `(N, stopped)` and the list does not grow | PASS | `StopFolderSearch` |
| themesync: choosing Lapis++ Dark in Environment Options gives the editor the Lapis Dark colours (#0F1A2E) at once, with no question (the colours were the unchanged Lapis Light scheme); the choice is saved; Lapis++ Light brings back the light colours | PASS | `TMainForm.SyncLapisEditorColors` |
| debug-cmake: a CMake project (static library + executable), never built: Debug builds it with CMake (Debug build type) and stops in main; Next line; Into function opens calc.cpp in the library; Evaluate `v` = 14; Skip function returns to main; `y` = 42; Stop leaves no gdb or program | PASS | `actDebugExecute` (CMake branch), `CMakeExecutableFor` |
| portable: `scripts/make-portable.ps1 -IncludeVcpkg` builds `dist\Lapis++` (1.65 GB: IDE, WinLibs GCC 16.2 with GDB, llvm-mingw Clang 23.1 with clangd, CMake 4.5.1, Ninja 1.13.2, vcpkg ports, `licenses\`, `THIRD_PARTY_NOTICES.md`, `lapis-portable.txt` so settings stay in the folder). `test-ide.ps1 -Exe dist\Lapis++\devcpp.exe -CleanPath` (PATH = Windows system folders only, no `VCPKG_ROOT`): the first run finds the four bundled compiler sets, and the build, abort, clangd, cmake, vcpkg, format and debug groups pass, **34/34** | PASS | `make-portable.ps1`, `FindCMakeTool`, portable marker in `devcpp.dpr` |
| vcpkg-dev-{gcc,clang}: a `.dev` project with `vcpkg.json` (fmt, nlohmann-json, OpenSSL): Compile installs the three packages with that set's compiler (triplet `x64-mingw-static`) into `vcpkg_installed\<gcc-16.2.0|clang-23.1.7>-<hash>`, adds their include/lib flags and libraries (in vcpkg's link order, with OpenSSL's Windows libraries) and builds; the program prints `lapis: 19 + 23 = 42` (fields parsed by nlohmann-json, printed by fmt), `sha256(abc) = ba7816bf...` and `openssl major = 3`; no error rows | PASS | `PrepareProjectVcpkg`, `VcpkgBuildFlags` |
| packages-dialog: a second build installs nothing; Project > Packages lists the project's packages with available and installed versions; the vcpkg port list loads in the background; a search puts the exact name first; Add puts zlib in `vcpkg.json` and installs it; Remove asks, then takes it out of `vcpkg.json` and uninstalls it; Close closes | PASS | `PackagesFrm.pas`, `ProcessRun.pas` |
| search-folder (open files): Find in files with the Open Files scope runs on the worker thread with the editors' text (unsaved changes included) and lists only the open files' matches | PASS | `TFindForm.StartFileListFind` |

## Verified by the IDE tests (formerly UNVERIFIED)

| Commit | Change |
|---|---|
| `fcf2c69` | Count file-less `error:`/`warning:` lines (Clang) as diagnostics (`d78a0f1` adds `note:`/`info:`) |
| `670af50` | Detect Clang/llvm-mingw and WinLibs GCC on PATH; name them; quote compiler paths; `LoadSet` probes once |
| `5dfbb20` | Build fails on a non-zero exit code even with no recognised error line; output read in 8 KB blocks |

## Compiled but not yet exercised

- `670af50`: detection under `<exe>\Toolchains\*` and `<exe>\MinGW64` (only PATH was tested); the
  TDM-GCC set at `<exe>\TDM-GCC-64` (no TDM-GCC next to the built exe); `-std` choices round-tripping
  through an existing config and `.dev` files.
- `670af50`: Debugger with a Clang set that has no gdb.
- clangd go to definition: the `Shift+F12`/`Ctrl+Shift+F12` keys and the fallback to the old parser
  when clangd finds nothing (tests use Ctrl+Click; keys cannot be sent with Shift to another process).
- clangd: the diagnostic hover hint (built, not driven by the tests: it needs a real mouse move);
  the restart after a clangd crash; switching compiler set while files are open (`SettingsChanged`);
  behaviour when no clangd is found (status shows "clangd: not found").

## Blocked

Nothing. Optional, user's choice: the GetIt styles Calypso, Flat UI Light, Material Patterns Blue,
Windows10 BlackPearl and Windows10 Blue Whale were removed from `devcpp.dproj` because installing
them needs a GetIt licence acceptance. Selecting one of those themes in the IDE keeps the current
style. Install them in Delphi (Tools > GetIt) and restore the `Custom_Styles` entries to bring them back.

## Known limitations and pre-existing bugs found

- Rebuild All silently recreates a missing project source file as an empty file before running make
  (upstream behaviour, seen in testing; not changed).
- make's own `mingw32-make: *** ...` lines appear in the message list with "mingw32-make" as the
  file name (upstream behaviour; they are not counted as errors).
- Fixed and verified: build success used to depend only on the parsed error count. A project with a
  missing source file failed with make exit code 2 and 0 counted errors, so it was reported as a
  success. The new error message for this case is English-only; it is not yet in `Lang/*.lng`.
- Clang sets: profiling (gprof) is unavailable; debugging needs a gdb next to the compiler (WinLibs
  ships one, llvm-mingw does not).
- Macros for the class browser are still probed with `-std=gnu++11`, whatever standard is selected.
- Code completion and parsing run on the UI thread.
- CMake: Run is not tested by the suite, because it would open a console window. The executable it
  starts was checked by the tests running it directly. Programs built by Clang need llvm-mingw's
  `bin` folder on PATH for `libc++`/`libunwind` DLLs; the IDE adds the set's bin folder when it
  builds. Debug on a CMake file builds the project with CMake (it reconfigures when the set's
  debug option changes the build type) and debugs the executable built from that file, else the
  first executable target. Profile on a CMake file still compiles that file alone. Settings
  are on Environment Options > Tools. Log texts for CMake are
  English-only.
- clangd: Diagnostics are not shown in the messages list. Unsaved new files
  are sent to clangd only after they are first saved. The class browser still uses the old parser.
- Folder search: Esc in the Find results list or Search > Stop Find in Folder stops it. Find in files still needs an open editor (the menu item is disabled otherwise); no regular
  expressions. The folder, open-files and project scopes search on a worker thread (editor text is
  copied first); the current-file scope and Replace in files still run on the UI thread.
- Git tab: fetch, pull (fast-forward only), push (never forced; asks before setting an upstream),
  remotes, stash, merge with conflict handling and a diff window are done. No blame or rebase; conflicts
  are resolved by editing the file (no three-way merge view); pushing asks for no credentials (git's
  prompt is off, so a remote that needs a password fails with git's message; a credential helper
  works). History only covers files in the changed list (or the whole branch). It does not refresh
  when another program changes the repository (use Refresh), nor when switching editor tabs. Not
  tested: a failing commit (no user.name, a rejecting hook), repositories with submodules, a
  missing git.exe. The left panel's tabs now wrap onto two rows when they do not fit.
- Identity: the splash/banner images, the
  language files and the installer still say Dev-C++.
- Lapis styles: the first-run wizard has no preview picture for them; choosing a Lapis interface
  style brings the matching Lapis editor colours when the editor uses the other Lapis scheme
  unchanged; with other colours it asks first. Under any
  VCL style (Lapis or upstream) the main window has no Win32 menu, because the style draws the menu
  bar; the IDE tests therefore run with the classic look, except `theme`. Not tested: high-DPI
  monitors other than the test machine's, every dialog in the dark style.
- Debugger: GDB/MI (`--interpreter=mi2`) replaces the annotations. Commands typed in the GDB box
  still take CLI form (they run through `-interpreter-exec console`); watches are re-evaluated at
  every stop (MI has no `display`). Not tested: signals (the "received signal" dialog), attach to
  a process, a DLL project's host application, Into line/Skip function/instruction stepping,
  changing a variable from the watch list, the "source newer than executable" question, the
  32-bit TDM-GCC GDB. WinLibs' GDB 18.1 embeds Python 3.9 without its standard library, so its `gdbinit`
  fails at start-up (an error in the debug output, and no libstdc++ pretty printers). The Clang
  sets borrow another set's GDB (llvm-mingw ships LLDB, not GDB); with no GCC set installed they
  find gdb.exe only on PATH.
- clang-format: the Format options dialog still
  previews with the bundled 12.0, while formatting prefers the compiler set's clang-format. Runs on
  the UI thread (15 s limit). Not tested: the caret position after formatting, untitled buffers,
  `_clang-format`. AStyle is unchanged.
- Crash recovery: the restore
  question is English only. Restoring a file that no longer exists opens its text as an untitled
  buffer. Not tested: Cancel, two IDE instances at once (the lock), a read-only config folder.
  The old AutoSave (off by default) is unchanged.
- vcpkg: CMake projects (a `vcpkg.json` next to the top `CMakeLists.txt`) and `.dev` projects (a
  `vcpkg.json` next to the `.dev` file). Packages are built with the compiler set's own compiler, so a
  GCC build (libstdc++) and a Clang build (libc++) never share binaries: each set has its own install
  folder, named after compiler, version and a hash of its paths. The package manager (Project >
  Packages) searches the ports, adds, removes, and installs/updates to the versions of the bundled
  vcpkg; there is no per-package version pinning in the dialog (vcpkg.json `overrides` work).
  Conan is not done. The MinGW triplets are vcpkg community triplets. fmt, nlohmann-json and OpenSSL
  are tested; the first build of OpenSSL takes several minutes per compiler. The first
  configure of a project runs vcpkg's install and can take minutes; the IDE shows the output in the
  Compile Log as it comes. Not tested: changing `vcpkg.json` in an existing build folder (CMake
  reruns the install then), and the `--fresh` path for a build folder configured without vcpkg.
- clangd completion: clangd sends up to 300 proposals; when it says the list is incomplete, typing
  asks it again. Typed text filters the list by prefix (exact case first) and then by fuzzy match
  (`pb` finds `push_back`). Argument tips come from clangd's signature help (the old parser when
  clangd has no answer). Find References and Rename Symbol know only what clangd knows without a
  background index: the open files and the headers they include. Rename therefore changes a use
  in a file that is not open only if clangd reports it; open the files that use a symbol before
  renaming it. Rename edits open editors (files it changes are opened) and saves nothing; Ctrl+Z
  undoes it per file. The class browser still uses the old parser. Not tested: `->` and `::`
  triggers (same code path as `.`), Ctrl+Space, the fuzzy filter by the suite.

## Pending (prioritised)

See [MODERNIZATION_PLAN.md](MODERNIZATION_PLAN.md). Done for the release preparation: the Tools settings page;
vcpkg for `.dev` projects and the package manager; Git fetch/pull/push/remotes/stash/merge/conflicts and
the diff window; clangd fuzzy filtering, re-query, signature help, Find References and Rename Symbol;
CMake project debugging; stopping Find in files and moving the open-files/project scopes off the UI
thread; style/editor colour sync; the portable package. Next, in order:

1. Debugger: tests for signals, instruction stepping, the stack and threads views, changing a
   variable; `-var-create` variable objects for large structures; an LLDB path through `lldb-mi`.
2. UI thread: the current-file scope and Replace in files, clang-format, and the old parser
   (class browser) still run on it.
3. High-DPI: the manifest declares per-monitor v2, and the new dialogs built in code scale their sizes,
   but only the test machine's scaling was checked; other scale factors need a manual pass.
4. Interface: Lapis images and language files, a preview of the Lapis styles in the wizard,
   dockable panels, a terminal (ConPTY). Exe/config renames need a migration.
5. Git: file decorations in the editor tabs, blame, rebase, a three-way merge view.

Phase 4 leftovers: Conan.
