# Lapis++ architecture

Lapis++ is a fork of Embarcadero Dev-C++ 6.3, which descends from Orwell Dev-C++ and Bloodshed Dev-C++.
This document describes the code as it is today. For where it is going, see
[MODERNIZATION_PLAN.md](MODERNIZATION_PLAN.md).

## Language, framework, target

| Item | Value |
|---|---|
| Language | Delphi (Object Pascal) |
| UI framework | VCL (native Win32) with VCL Styles |
| Project | `Source/devcpp.dpr` / `Source/devcpp.dproj` (`ProjectVersion 19.2` = Delphi 10.4 Sydney) |
| Target | Win32 only (Win64 config exists but is disabled) |
| DPI | `PerMonitorV2` declared in the dproj |
| Licence | GPL v2 (`LICENSE`, `COPYING.txt`) |

**Source encoding:** most `.pas` files are Windows-1252, not UTF-8, and use CRLF line endings.
Edits must keep both, or Delphi will misread string literals. Tools that assume UTF-8 corrupt them.

## Entry point and startup

`Source/devcpp.dpr` sets up FastMM5, single-instance handling (`Instances.pas`), the config
directory (`%APPDATA%\Dev-Cpp`, or the exe folder when started by `devcppPortable.exe` with `-c`),
language selection (`LangFrm`), and then creates `TMainForm` (`main.pas`, about 7.7k lines).
`main.pas` holds almost all UI event handlers and also starts most operations. Core logic and
UI logic are not separated; see [FUTURE_INTEGRATION.md](FUTURE_INTEGRATION.md).

## Major modules

| Area | Files | Notes |
|---|---|---|
| Main window and actions | `main.pas/.dfm`, `DataFrm.pas/.dfm` (image lists, highlighter) | `TActionList` actions call methods on `TCompiler`, `TEditorList`, `TProject`, `TDebugger` |
| Configuration | `devCFG.pas` (`TdevData`, `TdevCompilerSet(s)`, `TdevEditor`, `TdevDirs`, formatter settings), `CFGData.pas` | INI-based; files listed in `Version.pas` |
| Compiler sets | `devCFG.pas` `TdevCompilerSet`, `TdevCompilerSets.FindSets` | Detection looks only at `<exe>\TDM-GCC-64`; options (`-std=`, `-O`, `-m32`, ...) are hard-coded in `SetOptions`; predefined macros are probed with `cpp.exe -dM -E` |
| Compile/build | `Compiler.pas` (`TCompiler`), `devExec.pas` (`TExecThread`), `Macros.pas` | Single file: calls gcc/g++ directly. Project: writes `Makefile.win`, then runs `mingw32-make`. Runs on a background thread; output is parsed line by line in `ProcessOutput` (`file:line:col: type: msg`) |
| Run | `Compiler.pas` `Run`, `devRun.pas`, `ConsolePauser.exe` (`Source/Tools/ConsolePauser`), `ConsoleAppHostFrm.pas` | Console programs run through ConsolePauser to keep the window open |
| Projects | `Project.pas` (`TProject`, `TProjUnit`), `ProjectTypes.pas`, `ProjectOptionsFrm.pas`, `Templates.pas` | `.dev` INI format (`Ver=2`); templates in `Templates/` |
| Editor | `Editor.pas` (`TEditor`), `EditorList.pas` (`TEditorList`, tabs and split view), SynEdit (`Source/VCL/SynEdit`) | TurboPack SynEdit (10.4 release); C++ highlighter `SynHighlighterCpp` |
| Code intelligence | `Source/VCL/ClassBrowsing`: `CppTokenizer`, `CppPreprocessor`, `CppParser`, `ClassBrowser`, `CodeCompletion`; `CodeToolTip.pas`, `CodeInsList.pas` | Hand-written C++ parser. Runs **on the UI thread**. Understands only part of modern C++ (templates, the STL) |
| Debugger | `Debugger.pas` (`TDebugger`), `DebugReader.pas` (`TDebugReader` thread), `CPUFrm.pas` | Drives GDB with `--annotate=2` (deprecated annotation protocol, not GDB/MI) |
| Formatting | `FormatterOptionsFrm`, `AStyleFormatterOptionsFrm`, `ClangFormatterOptionsFrm`; `AStyle/AStyle.exe`, `ClangFormat/clang-format.exe` | Runs external formatter executables |
| Profiling | `ProfileAnalysisFrm.pas` | gprof |
| Search | `FindFrm.pas`, `IncrementalFrm.pas`, `FunctionSearchFrm.pas` | Find in files covers project and open files |
| Shortcuts | `Source/VCL/devShortcuts` | Configurable; stored in `shortcuts.ini` |
| File monitor | `Source/VCL/devFileMonitor` | Detects external file changes |
| Packages | `Packman.exe` (legacy `.devpak`), `Source/Tools/Packman` | Unmaintained since about 2005 |
| i18n | `MultiLangSupport.pas`, `LangIDs.inc`, `Lang/*.lng` | String table IDs |
| Version control | none (the README mentions "CVS support", which has been removed) | |
| Tests | `Tests.pas` (manual in-IDE test runner), `Source/Tests/*` fixtures | No automated CI tests |

## Third-party components (vendored in `Source/VCL` and `Source`)

| Component | Licence | Use |
|---|---|---|
| SynEdit (TurboPack) | MPL 1.1 / GPL 2 | Editor control |
| SVGIconImageList (Ethea) | Apache 2.0 | SVG icons |
| vcl-styles-utils (RRUZ) | MPL 1.1 | Fixes for VCL Styles |
| DDetours | MPL 2.0 | API hooking (used by vcl-styles-utils) |
| Abbrevia (TurboPack) | MPL 1.1 | Compression |
| FastMM5 | GPL / commercial (dual) | Memory manager |
| AStyle (binary) | MIT | Formatter |
| clang-format (binary) | Apache 2.0 with LLVM exception | Formatter |

Design-time packages that must be installed in the Delphi IDE: `Source/VCL/DevCpp.dpk`,
SynEdit, `ClassBrowsing.dpk`, and SVGIconImageList. A GetIt style (Windows10BlueWhale) is also
needed. See [BUILDING.md](BUILDING.md).

## Other executables

`Source/Tools`: ConsolePauser, DevCppPortable, LangCheck, KeywordHighlighter, and GitPush (C++,
`.dev` projects); PackMaker and Packman (Delphi). The NSIS installer scripts are in the repo root
(`devcpp*.nsi`).

## Threading model (summary)

- Compile, make and run use `TExecThread` (`devExec.pas`) with output callbacks back on the UI thread.
- The GDB reader is `TDebugReader` (a `TThread` that uses `Synchronize`).
- C++ parsing, class browser updates, and code completion run on the UI thread, which is why
  large projects feel slow.
- clangd (Lapis++) runs as a separate process. `TLspClient` has a reader thread and a writer thread
  on its pipes. Every message is handled on the UI thread (`TThread.Queue`), so `TClangd` and the
  editors need no locks. Typing only restarts a 400 ms timer, and the full text is sent when it fires.

## Lapis++ additions (this fork)

| Path | Purpose |
|---|---|
| `scripts/fetch-toolchains.ps1` | Downloads pinned, SHA-256-verified, project-local GCC, Clang, CMake, and Ninja into `third_party/toolchains/` |
| `scripts/test-toolchains.ps1` | Toolchain acceptance tests (no Delphi needed) |
| `tests/toolchain/` | Fixtures: C, C++, multi-file, compile error, legacy `.dev` project |
| `scripts/delphi-build.ps1` | Unattended Delphi CE batch build with dialog handling and a timeout |
| `tests/ide/` | Acceptance tests that drive the built `devcpp.exe` through window messages |
| `Source/CompileCommands.pas` | Builds and writes `compile_commands.json` (overwrites only a file this IDE wrote) |
| `Source/LspClient.pas` | Language Server Protocol client: JSON-RPC over the server's stdin/stdout; reader and writer threads; replies and notifications handled on the UI thread |
| `Source/ClangdSupport.pas` | One clangd per IDE: finds and starts it, syncs open editors (open/change/save/close), keeps diagnostics per file, provides status text |
| `TCompiler.CompileArgumentsFor` (`Compiler.pas`) | The exact compiler command line for one file; used by both `compile_commands.json` and clangd |
| `Source/CMakeSupport.pas` | CMake projects: finds the source root, the tools and the build folder; reads the File API reply (executables) and CMake's `compile_commands.json` (for clangd) |
| `TCompiler` target `ctCMake` | Compile, Rebuild, Clean and Run of a file in a CMake tree. `TMainForm.SelectCMakeTarget` switches to it in `PrepareFor*`, and `GetCompileTarget` never returns it, so Debug and Profile still treat the file on its own |
| `TEditor` (`Editor.pas`) | Lapis++ hooks: `TDiagnosticsPainter` draws wavy underlines, a hover shows the message, and every text change goes to clangd |
| `Source/ToolsOptions.pas` | Environment Options > Tools: clangd, CMake, vcpkg, format on save, crash recovery; checks each path (`--version`) before saving |
| `Source/ProcessRun.pas` | `TProcessRun`: runs a console tool on a worker thread in a job object (killed with the IDE or on Stop), streams whole UTF-8 lines to the UI thread; extra PATH folders and environment variables per run |
| `Source/VcpkgSupport.pas` | vcpkg for `.dev` projects: reads the ports tree and the installed database, edits `vcpkg.json`, builds the install command, and turns the installed packages' pkg-config files (or, without one, their `lib*.a` files) into compiler and linker flags. Packages go to `vcpkg_installed\<compiler key>` next to the project, one folder per compiler, version and target |
| `Source/PackagesFrm.pas` | Project > Packages: search the ports, add, remove, install/update, with vcpkg's output shown as it runs |
| `Source/ClangdActions.pas` | Find References (results in the Find tab) and Rename Symbol (checks every range, edits open editors in one undo step each, saves nothing) on clangd's answers |
| `Source/GitPanel.pas` | The Git tab: status, stage, unstage, discard (asks), commit, history, branches, merge (refuses with tracked changes; conflict state shown), all git calls on worker threads |
| `Source/GitDialogs.pas` | The diff window (coloured, line numbers, combined diffs of conflicts), the remotes dialog (add, remove, fetch, `pull --ff-only`, push; never forced), the stash dialog |
| `docs/` | These documents |
