# Lapis++ modernization plan

The goal is a modern, lightweight successor to Dev-C++: native (Delphi VCL), usable offline, with no
AI dependencies, simple enough for beginners, and still able to open one `.cpp` file and press F11.
The work is incremental and done in dependency order. Every Pascal change must be built and tested
before it counts as done (see [PROGRESS.md](PROGRESS.md)).

## Guiding decisions

- **Keep Delphi/VCL.** Do not rewrite in another language. The VCL UI is native, fast, and already exists.
- **Keep SynEdit** as the editor unless a measured limitation forces a change. It is mature and has
  folding, Unicode, large-file handling and highlighting. Improve around it.
- **Reuse established tools** instead of building our own: GCC/Clang, clangd (LSP), GDB/MI or
  lldb-dap, CMake/Ninja, vcpkg, Git, clang-format.
- **Keep the existing formats:** `.dev` projects, `Makefile.win`, compiler-set INI entries. New
  options are appended so stored indices keep their meaning.
- **Source encoding:** Pascal files are Windows-1252 with CRLF endings. Edit them only with
  encoding-preserving tools.

## Blocker 0: build the IDE (needs a person)

Install Delphi Community Edition (account registration is required) and follow
[BUILDING.md](BUILDING.md). Then:
1. Build the unmodified upstream commit `882c237` first, to get a baseline.
2. Build `modernization` and fix any compile errors in the UNVERIFIED changes.
3. Run the IDE against `tests/toolchain/*` (single file, multi-file `.dev`, compile error) with
   TDM-GCC, WinLibs GCC and llvm-mingw sets.

Until then, only work that the toolchain tests or the docs can verify is done, plus small, carefully
reviewed Pascal changes.

## Phase 1: Toolchains (in progress)

| # | Item | Status |
|---|---|---|
| 1.1 | Pinned project-local toolchains and acceptance tests | done |
| 1.2 | Detect Clang (llvm-mingw) and other GCC folders (`Toolchains\*`, `MinGW64`, PATH) | written, unverified |
| 1.3 | Newer `-std=` choices, appended | written, unverified |
| 1.4 | Count file-less diagnostics as errors | written, unverified (model-tested) |
| 1.5 | Judge build success by the **process exit code** as well as parsed errors (`RunAndGetOutputEx`, `TDevRun.ProcessExitCode`) | written, unverified (make exit codes tested) |
| 1.6 | Compiler capability probing: show or disable `-std` choices per set using a cached `-fsyntax-only` probe | planned |
| 1.7 | Compiler-set validation: warn about missing make/windres with a fix suggestion; allow adding a toolchain folder by browsing | planned |
| 1.8 | Pass the selected `-std` to the defines probe (`SetProperties` still uses `gnu++11`), so `__cplusplus` matches what the parser sees | planned |
| 1.9 | 32-bit targets: detect multilib or i686 toolchains instead of the TDM `lib32` workaround | planned |

## Phase 2: Language intelligence (clangd over LSP)

clangd 23.1.7 is in the llvm-mingw toolchain. Plan:
1. A `TLspClient` unit: JSON-RPC over pipes, on a worker thread, results posted to the UI thread
   with `TThread.Queue`. Request IDs, cancellation (`$/cancelRequest`), restart with backoff when
   clangd crashes, clean shutdown.
2. Compile flags: write `compile_flags.txt` for a single file, or `compile_commands.json` for a
   project. Generate it from the same code paths as `TCompiler.GetCompileParams` and
   `GetIncludesParams`, so clangd sees what the compiler sees.
3. Features in order: diagnostics (shown in the gutter and the messages list), completion (in place
   of `CodeCompletion` when clangd is running), hover and signature help, go to definition and
   references, rename, document symbols in the class browser.
4. If clangd is missing, fall back to the existing `CppParser`. Keep that parser until clangd has
   been proven.

Status (2026-12-12): the client (1) and the compile flags (2) are done. Each open file's flags go to
clangd through `workspace/didChangeConfiguration` (`compilationDatabaseChanges`), so no file is
written into the user's folder for a single file. Of step 3, diagnostics are done (wavy
underlines, a hover message, a status bar summary) and go to definition/declaration (Ctrl+Click,
`Shift+F12`, `Ctrl+Shift+F12`, with the old parser as fallback) and completion (clangd's proposals in
the existing list). Not done yet: `$/cancelRequest` (a go-to or completion request
whose answer comes late is not cancelled), backoff between restarts (now at most 3 restarts in a
row), diagnostics in the messages list, hover info, signature help, references,
rename, and symbols.

## Phase 3: Build systems

- Write `compile_commands.json` from `.dev` projects (also needed by Phase 2). **Done** (`89de580`).
- CMake projects: open a `CMakeLists.txt` folder, configure out-of-source
  (`build/<config>`) with Ninja, build Debug and Release, parse diagnostics with the existing
  parser. CMake 4.5.1 and Ninja 1.13.2 are already fetched for testing.
  **Done, first version (2026-12-12):** no "open folder" command is needed. Any file outside a `.dev`
  project whose folder tree has a `CMakeLists.txt` with `project()` is built with CMake when you use
  Compile, Rebuild or Clean. The build folder is `build/lapis-<compiler set>`, with Ninja when found,
  else MinGW Makefiles. The set's C and C++ compilers are used, and the build is Debug when the set
  has `-g3`. Run starts the executable target that contains the active file, found through the CMake
  File API. clangd gets CMake's compile commands. Not done yet: choosing a target or build type in
  the UI, CMake presets, a project tree view for CMake folders, debugging CMake targets.
- Plain Makefiles: run `make` in the folder.
- Cancelling builds: kill the whole process tree (a Job Object). **Done** (2026-12-12): every tool the
  IDE runs is in a job object. Abort ends the whole tree at once, even while the build prints
  nothing, and leftovers are ended when the IDE stops waiting.

## Phase 4: Dependencies (vcpkg first)

vcpkg in manifest mode (`vcpkg.json`) fits the MinGW triplets (`x64-mingw-dynamic`,
`x64-mingw-static`) and CMake. Conan is the fallback to evaluate. Plan: use a vcpkg checkout in the
user's profile (no admin rights), add a search and install dialog, and for `.dev` projects add the
installed include/lib folders and link flags from vcpkg's output. Test with fmt, nlohmann/json and
OpenSSL. Do not report a library as installed until a fixture builds against it.

Status (2026-12-12): CMake projects in manifest mode are done (vcpkg found in `VcpkgPath`,
`VCPKG_ROOT` or next to the IDE; triplet from the compiler set; errors listed at `vcpkg.json`;
telemetry off), tested with fmt for GCC and Clang. Not done: `.dev` projects, the search and install
dialog, nlohmann/json and OpenSSL fixtures, Conan.

## Phase 5: Editor

Keep SynEdit. Candidates: clang-format on save or on demand (already bundled), saving unsaved
buffers on a timer to `%APPDATA%` for crash recovery, project-wide search off the UI thread,
multi-caret (check what SynEdit supports), large-file test fixtures.

Status (2026-12-12): crash recovery is done (copies in the config folder, restore offered after a
crash), and clang-format on demand and on save (project style files, safe on errors). Next:
project-wide search off the UI thread.

## Phase 6: Debugger

Status (2026-12-12): migrated to GDB/MI. A reader thread parses MI records; the main thread acts
on them by command token, so the debugger no longer edits the UI from the reader thread. IDE
tests `debug-gcc` and `debug-clang` cover breakpoints, continue, next, the GDB box, evaluate,
watches with struct members, the CPU window and stop. Clang sets borrow another set's GDB.

Replace `--annotate=2` (deprecated) with **GDB/MI** (`--interpreter=mi3`): structured breakpoints,
conditions, stack, threads, and variables with `-var-create`. llvm-mingw ships `lldb-dap` and
`lldb-mi`. lldb-mi speaks MI, so one MI client could drive both GDB and LLDB. The reader thread
already exists (`TDebugReader`) and must never block the UI.

## Phase 7: Interface

High-DPI review (the dproj already declares `PerMonitorV2`), a Lapis light/dark VCL style (navy and
sapphire), dockable output and diagnostics panels, an integrated terminal (ConPTY), and the Lapis++
name and identity. **Do not move the config folder or rename the exe without a migration.** Users'
`%APPDATA%\Dev-Cpp` settings must carry over.

Status (2026-12-12): the name and version (`Lapis++ 0.1.0`) are shown in the title, About, crash
report and generated makefiles, with the Dev-C++ attribution kept. The Lapis++ Light and Lapis++
Dark styles and the Lapis Light/Dark editor colours exist and are the first-run defaults
(`LapisTheme.pas`). Not done: images, language files, exe and config folder names, DPI review,
terminal, dockable panels.

## Phase 8: Git

Use `git.exe` as a subprocess with `--porcelain=v2` output: status, file decorations, diff view,
stage and unstage, commit, branches, log. Ask for confirmation before destructive operations
(`reset --hard`, `checkout -- <file>`, branch delete).

Status (2026-12-12): the Git tab does status, stage, unstage, diff, discard (with confirmation) and
commit, tested by IDE test `git`; history (`git log`) and local branches (switch, new, delete merged
after confirmation), tested by `gitbranch`. Not done: file decorations in the editor tabs, diff in an
editor, stash, merge, remotes.

## Later: Doitall

Architecture notes only: [FUTURE_INTEGRATION.md](FUTURE_INTEGRATION.md).
