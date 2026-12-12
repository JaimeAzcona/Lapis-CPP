# Lapis++ Lazarus migration

Branch `lazarus-migration`, based on verified `modernization` commit `624f6e526fe7dc19bd7200b834f4844d0ee8cd25`.
The Delphi project is the behavioral reference. This is an incremental port. The original
`devcpp.exe` and the portable package described in BUILDING.md still refer to Delphi.

## Local Windows x64 build

Run in a short, writable checkout using Windows PowerShell 5.1 and curl.exe.

```powershell
.\scripts\fetch-lazarus.ps1
.\scripts\build-lazarus.ps1
```

The first command downloads Lazarus 4.6 / FPC 3.2.2 (Win64) and innounp 2.72.0
(GPLv3 build tool), verifies both archives against pinned SHA-256 digests and extracts
the SDK without invoking setup. No registry, Delphi or global PATH changes are required.
The generated fpc.cfg contains an absolute local path. Rerun fetch after moving a checkout.
The second command builds and executes the range- and overflow-checked console tests.
SDK, binaries and test scratch data stay in ignored third_party. Use separate copies
of C++ dependencies per checkout as described in BUILDING.md.

## Audit and decisions

* 78 top-level Pascal units, 39 Delphi forms. Keep Windows-1252 and CRLF in the old
  files. New FPC units use Delphi mode and UTF-8. Retain the existing feature code.
  Delphi's System.JSON is used in CompileCommands, CMakeSupport, VcpkgSupport,
  LspClient, ClangdSupport and FormatSupport. IOUtils, generics comparers, anonymous
  closures, TTask, the VCL styles API and design-time component packages need adapters.
* DebugReader now also builds without VCL view records. Keep MI2, session checks and
  record ownership. FPC 3.2.2 removes queued methods by originating thread ID on
  destruction even for Queue(nil,...). The final synchronized EOF preserves delivery.
  This matters for ProcessRun and FolderSearch too.
* XiaoLoong snapshot inspected as text only. Its DevCpp.lpi uses ATSynEdit add-ons,
  EControl, EncConv and MetaDarkStyle with absolute output paths. Editor.pas tracks
  encoding via ATSynEdit. Utils.pas uses TProcess. Debugger.pas uses --annotate=2.
  No code, lexers, assets or updater were imported. The bundled Lazarus SynEdit has
  a closer interface to TEditor and avoids additional lexer licensing questions.
  synedit.pp allows GPL v2 or later as an alternative to MPL 1.1. LCL is modified
  LGPL per the SDK's COPYING.txt. Keep attribution, license texts and corresponding
  source available when distributing. No release package approved by these tests.
* SynEdit.LogicalCaretXY maps to LineBytePos. EditorPositions maps that one-based
  column to zero-based UTF-16 units and back. Never use the rendered tab column.
* Audit Instances.pas WM_COPYDATA Integer(@DataStruct) and GWL_HINSTANCE for LPARAM
  and GetWindowLongPtr. Check node index casts in main/ProjectOptionsFrm and remote
  control structures in IdeDriver.psm1 before using them across process bitness.
* The VCL forms, compiler/project model, LSP, Git panel, search, recovery, themes,
  debugger UI and portable packaging still need integration and end-to-end parity
  testing. Keep configuration outside the Delphi profile. Do not ship the test runner.

## Verification on 2026-12-12

* Fresh isolated toolchain suite passed 24/24 (TDM, WinLibs GCC, llvm-mingw).
  Delphi baseline executed from a copy of the local exe matching the portable exe
  (SHA-256 D133708F4650762D1BE434B51AB1DD5589D23E5D1BB4BA8DA3BBBCDF2D51F0F5).
  No Delphi rebuild or installation changes.
* FPC x86_64-win64 passed 50 assertions, repeated 12 more times. Includes real
  Windows pipe delivery, ordered MI results, EOF, quoted and nested values,
  tab, accented, CJK, combining and supplementary text, split and malformed sequences.
  The original pipe test failed with missing EOF before the lifetime fix.

* CompileCommands, CMakeSupport and VcpkgSupport share their Delphi logic with
  FPC via FCL JSON, UTF-8 metadata files and CompilerProfile. The latter probes
  real compiler targets and versions. It does not replace the devCFG options UI.
  With the pinned C++ tools from scripts/fetch-toolchains.ps1, run
  `scripts/build-lazarus.ps1 -Toolchains`. 81 assertions passed, including two
  Ninja builds of tests/cmake/project with GCC and Clang, File API executable and
  compile command lookup, expected runtime output, foreign database protection,
  vcpkg feature retention, marker invalidation, metadata and missing package reporting.
  FPC emits warnings from Generics.Collections dictionary enumerators. No Delphi
  rebuild has verified the conditional branches in this checkout.

* Original Delphi run passed 45/46. vcpkg-dev-gcc linked but Packages.exe exited
  0xC0000135. Its imports include libwinpthread-1.dll. The same file exited 0 with
  the matching compiler bin directory on PATH. The failure also skipped the dialog.
  The harness now scopes the selected runtime to that child, restores PATH, checks
  exit 0 and retains all output assertions. The focused `-Only '^packages$'` rerun
  passed 5/5 including both compiler sets and the package dialog. All 47 distinct
  cases passed across the two runs. Original results under third_party/baseline-full,
  rerun in tests/ide/out. These results belong to the copied Delphi binary only.
* ProcessRun now uses CreateProcessW, the FPC JEDI Win32 job bindings and method
  callbacks. 73 core assertions passed with environment inheritance, Unicode stdout,
  a partial last line, cancellation of a waiting process and exit status 17.

Next step is to connect the existing compiler paths and CMake File API to the LCL
main form, test edits with the real SynEdit widget, and migrate LspClient.
