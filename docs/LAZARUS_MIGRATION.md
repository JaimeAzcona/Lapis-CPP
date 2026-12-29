# Lapis++ Lazarus migration

Branch `lazarus-migration`, based on verified `modernization` commit `624f6e526fe7dc19bd7200b834f4844d0ee8cd25`.
The Delphi project is the behavioral reference. This is an incremental port. The original
`devcpp.exe` and the portable package described in BUILDING.md still refer to Delphi.

## Resume here

M0–M6 and the M5 post-completion review fixes are complete. M6 verification,
test results and the remaining UI automation limit are recorded below. See the
milestone sections for architectural history and compatibility limits.

## M6.0 Python package manager audit and design

The M6 implementation reuses `TPythonSettings` per project root, `PythonRoot`
and the existing `TMainForm.ActivePython` / `PythonOwner` routing. It captures
the chosen root and `Settings.Executable` when an operation starts; it does not
consult the active editor again. Missing or unusable selections report the
existing Tools > Python Interpreter settings path without falling back.

Responsibilities are split into `PythonPackages` (pip argument construction,
package JSON parsing, safe requirement input and package records),
`PythonPackageRunner` (one captured interpreter/context, `TProcessRun`
callbacks, cancellation and bounded displayed output), and
`LclPythonPackages` (native dialog, selection, confirmations, status and
refresh). `LclMain` only routes Tools > Python Package Manager to the dialog
with the active Python folder and refresh notification. `ProcessRun` already
uses `CreateProcessW`, Unicode paths, continuous stdout/stderr draining and a
Windows job object for process-tree cancellation. Its single command string
will be built only from a validated absolute executable plus individually
quoted fixed or validated arguments; no shell or terminal is involved. Pip
starts with `-E` to ignore Python-specific environment overrides while preserving
normal site discovery and shared-install fallback. Only requirements installs
use the selected file's directory as the child working directory. A fixed
`-c` script removes the implicit current-directory import entry before running
pip via `runpy`. Other commands keep the interpreter directory.

The dialog identifies project, interpreter, version, environment type and
pip availability. Configured Python folders are selectable in the dialog;
each choice resolves its existing per-root settings. Package list and
outdated-package results use pip's JSON output. Metadata details come from
`importlib.metadata` serialized as JSON, without importing the package. Mutations require
explicit actions; shared interpreters require confirmation, uninstall is
single-package only, requirements files require explicit selection and
confirmation, and build-code execution is explained before install. Update
checks are explicit and may contact configured indexes. Dependency checks do
not repair conflicts. A failed or cancelled mutation triggers a best-effort
refresh and keeps the partial-change warning visible. Closing the dialog during
a mutation requests cancellation, waits for the process tree to stop, refreshes
the package list and then closes.

Focused CoreTests cover parsing, validation, absolute path checks, quoting,
state transitions and output limits. Live tests use only disposable virtual
environments and deterministic local wheels/requirements, with no public
index. Existing ProcessRun cancellation and the full migration suite cover
process-tree cleanup and retained Run/terminal behavior; GUI integration is
covered by the existing dialog driver plus focused UI checks. M6.0 reuses the
existing Python settings and process containment; it adds no runtime package
dependency and does not route operations through the terminal.

**M6.6 verification (2026-12-16).** The pinned Lazarus/FPC 3.2.2 toolchain
compiled CoreTests, EditorTests and the IDE. The compiler reported “Illegal
System DLL Relocation” only when started inside the managed sandbox; running
the same pinned, signed compiler outside that sandbox restored the normal
build environment. The installed Python interpreter is
`%USERPROFILE%\AppData\Local\Python\pythoncore-3.14-64\python.exe`; the
managed shell had redirected `LOCALAPPDATA`, so the full suite was run with
the actual user profile path restored for child tests.

The required command, `tests\lazarus\test-migration.ps1 -IncludeVcpkg
-IncludePython`, passed all 26 scenarios: 343 Core checks, 529 widget PASS
results, 44 terminal backend checks, 9 terminal UI PASS results and one
foreground-input skip, 190 live Python PASS results, and 9 offline package
checks. There were no failed scenarios. The package tests built deterministic
local wheels and requirements fixtures and used disposable virtual
environments with no public package index. The focused Core target also
passed all 343 checks. The package manager UI was opened by the theme
integration scenario in both light and dark styles.

The one UI skip is synthetic OS keyboard delivery while the test host owns
the foreground; terminal shortcut routing remains covered by CoreTests. No
test packages were installed into the developer's Python installation.

### M6 post-completion review — fixes

A post-completion source review found that `ProcessRun` merges stderr and
stdout, so pip warnings could be mistaken for malformed JSON; `-I` hid
user-site packages for shared interpreters; and the UI's ten-minute timer
could interrupt a slow mutation. The review also found that extras such as
`requests[socks]` were rejected and requirements-file installation repeated
the shared-installation confirmation.

The package parser now extracts a complete structured JSON array/object from
merged output while leaving warnings visible. Update checks identify common
index connection failures as “Could not reach the package index.” Package
commands use `-E` with the selected interpreter's directory as child working
directory, preserving site/user-site behavior without exposing the project
directory on `sys.path`. Read-only operations retain a ten-minute timeout;
install, upgrade, uninstall and requirements mutations run until completion
or user cancellation. Requirements-file confirmation now combines trust,
target and shared-installation information in one prompt. Package specs
accept extras with a restricted character set.

CoreTests cover warning-wrapped JSON, extras validation, `-E` arguments,
operation timeout policy and index-failure classification. Offline live tests
create an invalid `~broken` dist-info directory in a disposable venv and
confirm pip emits its warning alongside parseable list JSON. They also test
user-site installation/discovery with `APPDATA` redirected to a disposable
test profile; the developer's real user site is not modified. The focused
CoreTests target passed **351 checks** and the focused offline package suite
passed **11 live checks**. The required full command,
`tests\lazarus\test-migration.ps1 -IncludeVcpkg -IncludePython`, passed all
**26 scenarios**: 351 Core checks, 529 widget PASS results, 44 terminal
backend checks, 9 terminal UI PASS results with one foreground-input skip,
190 live Python PASS results, and 11 offline package checks. There were no
failed scenarios. Full logs are in
`third_party\out\regression-73418228af934e58b1895a07d7e497c3`. No test
packages were installed into the developer's actual interpreter or user site.


## M3.5 Code actions (edits only)

* Search > Code Actions... (Ctrl+.) sends `textDocument/codeAction` at the
  caret. The request context carries the published diagnostics on the
  caret line, echoed with the server's own range, severity and message:
  clangd matches its quick fixes by range and message. Code actions
  therefore apply to the diagnostic under the caret, which is where the
  underline is. clang places the missing ';' at the next token (3:5) even
  though the fix edits line 2.
* The FPC initialize (`LspWorkspace.InitializeParams`) advertises
  `codeActionLiteralSupport` (quickfix, refactor, source). Without it,
  clangd sends fixes as `clangd.applyFix` commands, which was observed.
  The Delphi builder in `LspSession` is unchanged.
* Safety: only actions with a WorkspaceEdit and no `command` are offered.
  Bare Commands, actions with a command, disabled actions, and actions
  that need `codeAction/resolve` (not advertised) are counted and refused.
  Lapis++ never executes a server command. clangd refactorings
  (`clangd.applyTweak`) therefore show as "No code action here that
  Lapis++ can apply (N would need a server command, which Lapis++ does not
  run)". An unusable edit reports its `ParseWorkspaceEdit` problem.
* The edit goes through the one existing path: `PrepareEdits`, the plan
  (versions, ranges, overlaps, file operations refused), the "Preview
  Changes" dialog, then `ApplyEdits` (unsaved, one undo step per file).
  With several actions, an `InputCombo` asks which one first. Escape
  cancels, and stale results are reported like the other requests.

Tests (`-Toolchains` 475 PASS, exit 0; `test-python.ps1` 133 PASS):
* clangd "insert ';'" shows in the preview ("Code action: insert ';': 1
  edit(s) in 1 file(s).") and applies to the unsaved buffer. The file on
  disk is unchanged, and one undo restores the line.
* A position without a fix shows no preview and leaves the text
  unchanged.

## M3.6 Integration and usability

* Escape now cancels a pending definition, declaration, references,
  rename or symbol request. Completion, signature and hover already
  cancelled this way. The status says "Cancelled. Nothing was changed."
  (`FUserCancel`, so a user cancel is not reported as an edit-caused one).
  This removes the M3.1 limit.
* Commands that used to do nothing now explain themselves:
  * no file open: "Open a file to use language commands."
  * a command already pending: "<server> is still answering the previous
    command. Press Esc to cancel it."
  * a caret that cannot be converted: "The caret position cannot be sent
    to the language server."
  * Symbol results that go stale, are cancelled, or whose server stops
    report it like definitions and references.
* Search menu order: language commands, symbols, then Back and Forward.
  Items stay enabled: disabling them would also disable their shortcuts
  until the menu reopened, so they explain instead.

Tests:
* `-Toolchains`: 472 PASS, exit 0. A second command while references is
  pending is explained. Escape cancels it, with the caret and text
  unchanged. A new references request then works ("3 use(s) of area").
* `test-python.ps1`: 133 PASS, exit 0.

## M3.2 Symbol navigation and opt-in indexing

* Capabilities `documentSymbolProvider` and `workspaceSymbolProvider`.
  `TLspSession.DocumentSymbols` and `WorkspaceSymbols` (FPC) share one
  reader for hierarchical DocumentSymbol[] (flattened with depth and a
  `A::B` container) and flat SymbolInformation[] or WorkspaceSymbol (a
  missing range opens the file start). Workspace queries flush pending
  buffers first.
* Search > Go to Symbol in File... (Ctrl+F12) and Go to Symbol in
  Workspace... (Ctrl+T). The workspace query defaults to the word at the
  caret and goes to the server of the active file: clangd for C/C++, the
  root's Pyright for Python. One server is asked per query, so a mixed
  folder searches the active language.
* The picker ("Go to Symbol") is queued, not shown inside a callback. It
  has a filter box (name or container, case-insensitive). Up, Down, Page
  Up and Page Down move, Enter or double-click opens, Escape cancels. Rows
  show indentation by depth, kind, detail and file:line. It shows at most
  500 rows and says "Showing the first 500 of N". The choice opens through
  `GoTo1`, so navigation history records it.
* Messages: no symbols, server does not offer symbol search, out-of-date
  result, cancelled.

Tests: with real clangd (`-Toolchains`, 465 PASS), file symbols are listed
and filtered and `main` opens at line 3. Back returns from the symbol
jump. A workspace symbol `Shape` opens shapes.h:2 (clangd reports the
struct as kind class). An unknown name is explained. `--pyright` (39
PASS): a workspace symbol opens helper.scale, and file symbols Cancel
without moving.

**Opt-in clangd background index (done).** Options > Tools has "Index
the whole project in the background", off by default (ini
`ClangdBackgroundIndex`, with a CPU, memory and disk hint).
`--background-index=false` stays the default. When the option is on,
clangd gets `--background-index --background-index-priority=low`.
Changing it goes through `TLanguageActions.Configure`, which retires and
rebinds only clangd sessions; Pyright stays `openFilesOnly`.

Verified on the pinned clangd 23.1.7, with a disposable fixture and no
assumptions:
* Indexing covers a database clangd finds itself: `compile_commands.json`
  in the session's root or its `build\` child. The index is written to
  `<root>\.cache\clangd\index` (with its own `.gitignore`), so the cache
  sits in the project folder. Lapis offers no other location.
* With the option on and such a database present, the session does not
  push per-file `compilationDatabaseChanges`. A pushed command answers for
  the file, so clangd would never load the database and would index only
  the open files. This was observed directly.
* **Lapis CMake builds (M3 follow-up).** The earlier note that a
  `--compile-commands-dir` at `build\lapis-<set>` indexed only the open
  file did not hold when re-tested. A raw LSP probe against clangd 23.1.7
  (root with `CMakeLists.txt`, `a.cpp` open, `b.cpp` never opened, the
  database only in `<root>\build\lapis-LLVM-MinGW`, no command pushed):
  without the flag `workspace/symbol far_away` stayed empty for 40 s; with
  `--compile-commands-dir=<root>\build\lapis-LLVM-MinGW` it was found
  after 1.1 s, and both shards were written to
  `build\lapis-LLVM-MinGW\.cache\clangd\index`. The likeliest cause of the
  earlier result is the per-file push, which was still active then; the
  probe did not test that.
  Now, with the option on, `TClangd.IndexDatabase` picks the root's own
  database first (clangd finds it, no flag). Otherwise, for a CMake root
  with `CMakeBuildDir(root, profile)\compile_commands.json`, it passes
  that folder as `--compile-commands-dir` and pushes no per-file commands.
  The database is a launch argument, so `TLanguageActions.SettingsChanged`
  (profile change, build or configure finished) retires and rebinds any
  clangd session whose `IndexMoved` is true. The index cache is clangd's
  own `.cache\clangd` inside Lapis's build folder; nothing else is
  written. With CMake integration off, nothing changes.
* .dev projects and loose files have no compilation database in the
  Lazarus IDE. They keep the open-file index; generating a database for
  them is not done.

Tests (`-Toolchains`, 482 PASS, exit 0):
* Default: a symbol defined only in an unopened file is not found, and no
  `.cache` is written.
* Opt-in: Workspace Symbols finds it, and the `b.cpp` shard exists under
  `<root>\.cache\clangd\index`.
* Lapis build (`LapisBuild`, 7 checks): two profiles with separate
  `build\lapis-<profile>` databases, profile 0 lists unopened `b.cpp`,
  profile 1 unopened `c.cpp`. With profile 0, `far_away` is found and its
  shard is only in profile 0's `.cache`. After switching to profile 1, the
  session uses profile 1's database, `only_second` is found and
  `far_away` is not. Index off clears the argument.

## M3.3 Navigation history

Search > Navigate Back (Alt+Left) and Navigate Forward (Alt+Right) in
`TLanguageActions`. They need no language server, so they work across
files and across clangd and Pyright. Only jumps are recorded. `GoTo1`,
the single path for opening a definition, declaration, reference or
diagnostic result, records the origin and the target. Caret movement is
never recorded. A jump on the same line as the newest entry updates it
instead of adding a duplicate. A new jump after Back drops the forward
entries, as in a browser. The history keeps 100 entries. Pressing Back
first stores where the user is now: within the newest entry's file it
updates that entry, from another file it adds one, so Forward returns
there. A location in a file that no longer exists (closed and deleted,
or moved) is skipped, dropped and reported. A line beyond the end of a
shortened file is clamped. Positions are editor coordinates, so edits
that shift lines are not tracked. The history is per IDE session and is
not saved. Symbol navigation (M3.2) should record through `GoTo1` too.

Tests (`--pyright`, 37 PASS): Back to the origin in the same file, across
files to helper.py and main.py, a stop at the oldest entry, Forward back
to where Back was pressed, a stop at the newest entry, skipping and
dropping entries of a deleted file, and the history still reaching
main.py afterwards. All six Python modes: 131 PASS, exit 0.

## M3 interim verification

At `da3cd8d`, `tests\lazarus\test-migration.ps1 -IncludeVcpkg -IncludePython`
exited 0: **21/21 scenarios**, 262 core checks, 461 widget PASS lines
(with toolchains, real clangd), 122 Python live PASS lines over six modes
(real Pyright 1.1.414, Node 24.24.0, installed Python 3.14), 4 Python
console checks. Both GDB groups, Git and both vcpkg groups passed. Logs in
`third_party/out/regression-89291f97ba2c498d9a82273eb207fdb6`. One run, no
reruns.

Rerun after M3.3 at `116891a`: same command, exit 0, **21/21**, 262 core,
461 widget PASS lines, 131 Python live PASS lines (no FAIL), 4 Python
console. Logs in `third_party/out/regression-b42eba5932884df09ba21ca101c3be18`.
Not yet verified, because the features are deferred: symbols, workspace
symbol search, code actions, clangd indexing.

**Done · M3.1** Definitions and references. See [M3.1](#m31-definitions-and-references).

**Done · M3.4** Rename preview and safety. See [M3.4](#m34-rename-preview-and-safety).

**Done · M3.P** M2 carryover. See [M3.P](#m3p-m2-carryover). P4 is
resolved. P5 (packaging checks) remains deferred.

**M3 plan (2026-12-15).** Order: M3.P, M3.4 rename preview and safety,
M3.1 definitions and references, M3.3 navigation history, M3.2 symbols
(clangd background indexing stays off by default; opt-in only), M3.6
integration, M3.5 code actions (lowest priority), M3.7 final verification.
The session started with 82% of the weekly usage allowance already used,
so subsections that do not fit are deferred explicitly rather than rushed.
Everything extends TLspSession, TLspManager and TLanguageActions; there is
no second LSP client, rename or edit-application path.

**Done · M2** M2.R review and M2.5–M2.8 are complete. See [M2.8 exit
verification](#m28-exit-verification). Read the [M2 handoff](LSP_HANDOFF.md) first.

**Done · M2.8** Full suite 21/21, Python live checks, performance and
distribution. See [M2.8](#m28-exit-verification).

**Done · M2.7** Usability and failure handling. See [M2.7](#m27-usability-and-failure-handling).

**Done · M2.6** Python and mixed projects. See [M2.6](#m26-python-and-mixed-projects).

**Done · M2.5** Run Python. See [M2.5 Run Python](#m25-run-python).

**Done · M2.R** Independent review of M2.0–M2.4. See [M2.R review](#m2r-independent-review).

M2.0 readiness, M2.1 distribution planning and the optional kit, M2.2
native editing, M2.3 interpreter management and M2.4 Pyright integration
were implemented by the previous agent and reviewed in M2.R. Pyright
1.1.414 and Node.js 24.24.0 are approved optional pinned tools. The base
distribution stays independent of Python, Node, npm and the network. Obtain
approval for any additional dependency. To resume, start in the existing
linked lazarus-migration worktree, check status, recent commits and a
fetch, then commit an In progress entry before each new subsection.

## M3.1 Definitions and references

* `TLspSession.FindDefinitions` reuses the definition and declaration
  request. It returns every target of Location, Location[] or
  LocationLink[] (targetSelectionRange, else range), with duplicates
  removed. `FindDefinition` (single target) stays for existing callers.
* One target opens directly, as before. Several fill the results list:
  "N definitions of X. Double-click one in the results list."
* Definitions, references and diagnostics share `ShowLocations` and
  `GoTo1`. Each row is path, line:column and the trimmed line text, read
  from the open buffer or from disk for unopened files. Paths are relative
  inside the project. Opening a result opens unopened files and converts
  the column with the encoding of the request. It says so when the file no
  longer exists, cannot be opened, or the position is gone.
* Empty results say "No definition/declaration/references found for X".
  A result that arrives after an edit or caret move says it is out of
  date. Undelivered requests (stale, cancelled, server stopped) say why.
  Routing to clangd or Pyright is unchanged (TLspManager by language and
  root). Requests stay asynchronous.

Not done in M3.1: an Escape cancel for a pending definition or references
request (a new command or an edit already cancels it). Opening a result
whose file was deleted is implemented but not exercised by a test.
Cross-file results without clangd indexing are limited to what clangd
knows from open files. That is expected with background indexing off.

Tests: `--pyright` 28 PASS (new: two `pick` definitions listed with line
text, the second opened at 6:9, an empty references message). With real
clangd, the single-target jump and the ordered references (now with line
text) still pass: `-Toolchains` 461 PASS.

## M3.4 Rename preview and safety

The rename command keeps its single edit path, now `TLanguageActions`
PrepareEdits → ConfirmEdits → ApplyEdits. That path is shared and ready
for code actions.

* `LspSession.ParseWorkspaceEdit` reads `documentChanges` before `changes`,
  as the specification says, and keeps each document version. It refuses
  the whole edit for any file operation (create, rename, delete), a
  malformed change, or an edit without a complete range or `newText`.
  Rename now flushes every pending buffer of the session first, so the
  server sees all open buffers. Before, only the requesting file was
  flushed, and another open file's debounced edit could be unsent.
* `LspEditPlan.PlanWorkspaceEdit` (no LCL) validates everything before any
  change. It rejects targets that are not local files, missing or
  non-UTF-8 unopened files, and stale document versions. It rejects lines
  and columns outside the current text, positions inside a UTF-8 sequence
  or surrogate pair (negotiated encoding), and reversed ranges. Overlaps
  and two edits at one position are refused. For rename, each edit must
  replace exactly the old name with the new one. Several entries for one
  file are merged. A refused edit leaves no plan.
* Unsaved buffers: a modified buffer that the server tracks is edited in
  place, so its unrelated unsaved changes are kept. A modified buffer that
  this server does not track (another root or language) is refused: the
  server never saw it. Unopened files are read from disk.
* The plan is made inside the current reply, so the buffers are what the
  server saw. The preview (`LclEditPreview`, "Preview Changes") is queued
  and not shown inside the callback. It lists each file with its edit
  count, unopened files marked "not open, will be opened", and each edit
  as line:column, old -> new and its line. Cancel changes nothing. Apply
  first rechecks every buffer's change stamp and the session. It then
  opens unopened targets and plans again on their buffers, which must
  match the preview. Only then does it edit each buffer in one undo block,
  in reverse order. Nothing is written to disk. Every failure says why and
  ends in "No changes applied".
* An edit to the file while the server works cancels the request. Status:
  "Rename cancelled: the document changed while the server worked."
  Results that are not delivered for definition and references also
  explain themselves.

**Limits.** This is preflight validation, not a transaction. Buffer edits
cannot fail half-way after the checks, but a file that fails to open
during Apply stops everything, and files already opened for the rename
stay open, unchanged. Only one preview at a time. Disk changes to
already-open targets go through the existing external-change prompt, not
this path. An edit ending on the line after the last line (an LSP
end-of-document position) is refused as out of range.

Tests: the default widget suite has 21 new planner and WorkspaceEdit
checks: sorting, UTF-16 columns, merge, overlaps, same-position inserts,
adjacent edits, line, column, reversed and surrogate ranges, multi-line
text, stale versions, wrong text, an unavailable target, non-file
resources, file operations, incomplete ranges, missing newText, and
precedence, versions and a Unicode path. With real clangd the fixture now
sits in `navigation ü 中`: preview content, Cancel, Apply with an
unrelated unsaved change kept, per-file undo, a closed header opened and
edited unsaved, and an edit during the request rejected as stale. Pyright
(`--pyright`) adds the preview of a two-file rename. Results:
`build-lazarus -Target EditorTests -Toolchains` 461 PASS, exit 0; six
Python modes 119 PASS, exit 0; the IDE target builds.

## M3.P M2 carryover

* **P1** The interim M2.4 wind-down text that contradicted M2.8 is now
  labelled as archived history here and in the handoff.
* **P2** Tools > Python Interpreter runs Check version and the implicit
  check of Use interpreter and Create .venv on `TEnvironmentJob` (an empty
  root means version only). The dialog paints, refuses to close while busy
  and shows "Checking ...". Limits are unchanged: 3 s for a version, 180 s
  for creation. Errors appear in the dialog. Selection still happens only
  on Use interpreter and is saved per root in the personal INI.
* **P3 (historical)** No folder watcher. When the IDE is activated (Windows focus
  returns to it) the open Python folder is rescanned. The tree is rebuilt
  only if the list of sources changed. Saving or opening a file inside the
  folder still adds it at once. A folder deleted outside the IDE is
  reported in the status bar. Activation-only refresh means a change made
  while the IDE stays in front, such as a script it runs, appears after
  the next activation or save.
* **P4 resolved.** Multiple Python folders share the existing project tree.
  See [Multiple Python folders](#multiple-python-folders) for behavior and
  verification. The existing language manager continues to bind by root.
* **P5 deferred to packaging (not M3):** rebuild the portable package with
  and without the optional Python kit; test on a clean VM without Python;
  check the relocation workflow on a clean installation (personal
  INIs are keyed by absolute root).

Tests: `--python-projects` 30 PASS (new: unchanged folder, created file
on activation, rename and delete on refresh) and `--python-usability` 18
PASS (new: a stand-in interpreter that hangs on `--version` times out
after 3 s with 47 dialog timer ticks in 3.36 s, and the selection is
kept). The default widget suite gave 385 PASS lines.

## M2.8 exit verification

Clean tree at `12396a9` plus the new `tests/lazarus/measure-python.ps1`.
`tests\lazarus\test-migration.ps1 -IncludeVcpkg -IncludePython` exited 0:
**21/21 scenarios**, 262 core checks, 432 widget PASS lines (the widget
scenario's FAIL matches are compiler hints for unused LangIDs constants),
4 python-console and 112 Python live PASS lines across six modes (editor,
environment, run, Pyright, projects, usability). Both GDB groups, Git and
both vcpkg groups passed. Logs in
`third_party/out/regression-f4112bf90f184cc1969bd0d50e804cbf`. The historical
intermittent .layout assertion did not recur. One run, no reruns.

### Performance

Same machine as M0/M1 (Ryzen 7 8845HS, Windows 10.0.26300, PS 5.1), idle,
after the suite. IDE SHA-256
`A25A290233D7E1A5BA8714C6143A11B917446FEC3362242C7396B861D3ED5901`.
One warm-up and five measured runs (three for the large cases). IDE memory
is the devcpp.exe process only; server memory is measured separately.

| Median | M0 | M1 | M2.8 |
| --- | ---: | ---: | ---: |
| Empty startup ms | 553 | 525 | 461 |
| C++ project startup ms | 597 | 579 | 530 |
| Empty WS / private MiB | 20.46 / 4.70 | 20.30 / 4.71 | 18.27 / 4.56 |
| C++ project WS / private MiB | 21.26 / 5.33 | 21.19 / 5.39 | 19.16 / 5.18 |
| clangd WS MiB | 58.26 | 57.09 | 57.11 |
| clangd start→diagnostics ms | 899 | 905 | 888 |
| C++ edit p50 / p95 ms | 5.23 / 9.32 | 5.33 / 9.49 | 4.66 / 5.60 |
| 2 MiB C++ startup ms | – | 668 | 593 |
| 2 MiB C++ IDE WS / private MiB | – | 31.79 / 16.15 | 29.79 / 15.93 |
| 2 MiB clangd WS MiB, diagnostics ms | – | 67.36, 1075 | 68.96, 1023 |
| 2 MiB C++ edit p50 / p95 ms | – | 5.77 / 9.41 | 4.19 / 5.16 |

Python and mixed numbers have **no M0/M1 baseline**. Fixture: a
lapis-project.json folder with main.py importing helper.py, the installed
Python 3.14 selected per root, the staged kit set in Editor Options.

| Median (no baseline) | Python | Mixed | 2 MiB Python | 40-module package |
| --- | ---: | ---: | ---: | ---: |
| Startup to ready window ms | 500 | 520 | 618 | 506 |
| Pyright start→diagnostics ms | 1059 | 1233 | 1202 | 1298 |
| Pyright didOpen→diagnostics ms | 761 | 900 | 851 | 993 |
| clangd start→diagnostics ms | – | 916 | – | – |
| IDE WS / private MiB | 19.12 / 5.16 | 19.71 / 5.86 | 29.39 / 15.56 | 19.17 / 5.16 |
| node.exe WS / private MiB | 112.71 / 131.23 | 113.11 / 131.32 | 122.13 / 138.62 | 137.17 / 143.64 |
| clangd WS MiB | – | 57.17 | – | – |
| Python edit p50 / p95 ms | 3.87 / 4.38 | – | 4.26 / 4.78 | 4.07 / 4.78 |

Every run checked a clean IDE exit and that node.exe and clangd exited
within three seconds of closing. Python-only runs had exactly one node.exe
and no clangd child; mixed runs one of each. That C/C++-only work starts no
node.exe is covered by the python-projects live check, not this harness. Pyright uses
`openFilesOnly`, so the package case measures the open file plus its
imports, not a full workspace index. Logs in
`third_party/out/perf-d5cf1ff0b7bf45a09cca6d7d6b883036` (C/C++),
`perf-01db88d9d6b84f51a99637348b50e2f1` (2 MiB C++, disposable copy of the
harness as in M1) and `perf-python-afe2e1ae5695464bb3640e689b7699fe`.
The 2 MiB C++ ranges include one 1184 ms startup outlier. Startup and
typing are at or below M0/M1; Node/Pyright memory (about 113 MiB working
set) is the main cost of Python support and is paid only when a Python
file is open.

`EditorTests --measure-sync` (one warm-up, 12 pairs) gave medians of
edit 1.72/1.73 ms, snapshot 1.16/1.46 ms and delta 2.92/2.49 ms for
C++/Python, longest pump per pair median 5.46 ms and maximum 8.81 ms,
initial open 22.33 ms; within the M2.0 baseline.

### Distribution

- The suite ran the IDE from `third_party/out/IDE`, which has no
  Tools\Python; all C/C++ scenarios passed without Python, Node or network.
- `scripts\make-python-tools.ps1` rebuilt the kit offline from the cached,
  hash-verified archives and 38 pinned notices: Node v24.24.0, Pyright
  1.1.414, ZIP 41,911,236 bytes, 110,742,316 bytes installed (unchanged
  from M2.1).
- Drop-in check: devcpp.exe plus the staged Tools folder in a new folder,
  launched with PATH set to System32 and Windows only. Pyright started from
  `<ide>\Tools\Python\node.exe` and published diagnostics; no file was
  created next to the IDE, the user PATH was unchanged, node.exe exited
  after File > Exit and also after a forced IDE kill (job object).
- No first-run download exists; the IDE never invokes the kit script.
- The portable package in `dist/Lapis++-Lazarus` was **not rebuilt** in
  M2.8 (optional, deferred). It still contains no Tools\Python.
- THIRD_PARTY_NOTICES.md for the portable package does not list the
  optional kit, which ships separately with its own notices folder. This is
  a notice inventory, not a legal audit.

## Archived: M2.4 interim checkpoint (superseded by M2.8)

Kept for history only. This was an interim stop at 599a0a0, before M2.R and
M2.5–M2.8; the [M2.8 exit verification](#m28-exit-verification) above is the
M2 result. Windows development IDE and widget target rebuilt from 599a0a0.
IDE SHA-256
`1C6765058AC28930B5C7337D13A3A3D08968070083A918C8176F4341FA7C8548`.
All four focused invocations exited 0. Python editor 11, environment 11,
live Pyright 18 and documents 94 PASS lines (134 total). Logs in
`third_party/out/m2-checkpoint-5900fea1e1f749908bc9ff04909602aa`.
No open failure in these checks. The initial live test failed unsaved
diagnostic clearing and buffer retention because direct Lines assignment
did not generate SynEdit user changes. The corrected test types through
CommandProcessor and verifies Modified and disk content. The initial
benchmark's trailing blank was trimmed. Interior edits now verify size.
The historical intermittent .layout assertion remains unexplained.
That interim stop had no full suite, portable rebuild or performance rerun;
M2.8 later ran all three except the portable rebuild.

## M2.7 Usability and failure handling

Walked open, create project, choose or create an interpreter, edit, run, read
output and reopen. Changes:

* Commands follow the active editor. With a Python file active, Compile,
  Rebuild, Syntax Check, Clean, Start Debugging, Toggle Breakpoint and Format
  Current File are disabled; Run Current Python File and Set Python Entry Point
  are enabled only then. With no editor, C/C++ defaults stay. Handlers still
  explain themselves if reached by shortcut.
* Run refuses a broken virtual environment (python.exe under Scripts without
  pyvenv.cfg) with a message naming Tools > Python Interpreter, before starting
  anything. Pyright's status already said "invalid environment".
* Test runners got hard limits (five minutes per live mode) and read exit codes
  through a cached process handle, since Windows PowerShell 5.1 otherwise reports
  none for `Start-Process -NoNewWindow`.

Behaviour verified rather than changed: Save As to another language restyles the
buffer and moves it between Pyright and clangd; the old document closes. A
Pyright that exits at start retries three times and then shows "retries
exhausted. Reopen files or reconfigure the server." while editing and clangd
continue. Missing Node or script: "Select ... in Editor Options > Python".
Missing, moved or deleted interpreter: Run says which path is missing; Pyright
runs with limited imports. No interpreter found at all: Run says "No Python
interpreter found. Select one in Tools > Python Interpreter." Bad project file,
unsaved and untitled buffers, run failure and cancel, and shutdown cleanup are
covered by the M2.5 and M2.6 tests.

`EditorTests --python-usability -c <fresh>` (16 checks, dark style): menu states
for both languages, clangd and Pyright ready, Save As .py to .cpp and back
(native dialog filled by a thread timer) with routing, tab width and Run, broken
environment, Pyright invalid-environment status, a server script that exits at
start, editing and clangd unaffected, and Tools > Python Interpreter driven end
to end: Create .venv, confirm, background creation with the dialog processing 140
timer ticks over about seven seconds, pip present, selection saved and Pyright
restarted with it. The light-style confirmation is a native task dialog that
the driver cannot answer; the dark style's themed form is used for this test.

Not covered by automation: a machine with no Python at all (discovery reads the
registry, install folders and PATH; tested through missing selections instead).

## M2.6 Python and mixed projects

A Python project is a folder. PythonProject.IsPythonFolder and PythonRoot
recognise `lapis-project.json`, pyproject.toml, pyrightconfig.json, setup.cfg,
.venv or venv\pyvenv.cfg. The optional shareable file is JSON:

```json
{ "format": 1, "python": { "entry": "src/main.py", "interpreter": ".venv/Scripts/python.exe" } }
```

Only these two settings, both relative to the folder with / or \. Absolute paths,
`..` and non-.py entries are rejected with a status message; malformed JSON is
reported and ignored. The IDE rewrites only `python.entry` and keeps other keys.
The interpreter hint is never executed by opening the folder, by Pyright or by
Run: TPythonSettings.Executable ignores it. Tools > Python Interpreter offers it
only when nothing is chosen, says it has not been run, and running it (Check
version or Use interpreter) is the user's confirmation; the confirmed absolute
path is saved in the personal config. Arguments, working directory, variables
and layout stay personal. .dev and CMake are unchanged.

File > New Python Project creates the folder if needed, main.py (kept if present)
and the project file. File > Open Folder opens any folder, as does opening its
lapis-project.json (which also enters File > Reopen and the command line). The
Project tab shows a `Python: <folder>` node with the sources, skipping dot
folders, environments (pyvenv.cfg), `__pycache__`, `node_modules`, venv and env;
double-click opens. The list is cached and rescanned on open, when a new file is
saved into the folder or opened from it. Execute > Set Python Entry Point stores
the active file. Execute > Run starts the entry point when the active file is in
the folder (or nothing is open); Run Current Python File (Shift+F10) starts the
active file. A file outside the folder runs with its own root's settings. Close
Folder forgets the folder and keeps editors. A .dev project and a Python folder
can be open together.

Language servers stay lazy: opening a folder only opens the entry point, so
Pyright starts with the first Python editor and clangd with the first C/C++ one.

`EditorTests --python-projects -c <fresh>` (26 checks, paths with spaces):
creation, refusal to overwrite, malformed file, escaping entry and absolute hint,
marker root, open via the project file, tree contents and exclusions, Python-only
use starts node and no clangd, hint read but not selected, entry from another
module, Run Current Python File, entry change keeping other keys, saved
arguments, a file added outside the IDE, mixed routing started on first use, two
roots with two Pyright sessions, isolation of a moved interpreter in the second
root, the hint stand-in never executed, no server process after closing, reopen
with entry and arguments, no clangd on reopen, Close Folder, and a .dev project
that starts clangd and never Node.

Limits: no folder watcher (deleted files leave the tree on the next scan), one
Python folder at a time, no rename/move from the tree, and the first 5,000
sources only.

## M2.5 Run Python

Execute > Run, Compile & Run and the toolbar Run start the active Python file with
TPythonSettings.Executable, the same resolution Pyright uses. The branch in
ExecuteActionClick comes before the compiler check, so Python runs with no
compiler installed. Compile, Rebuild, Syntax Check and Clean on a Python file
explain that Python needs no compilation; Start Debugging says Python debugging
is not available yet (M7). C++ single files, .dev, CMake, profiles and GDB keep
their paths. Execute > Parameters on a Python file opens Python Run Parameters:
arguments (a command line, as for C++), working directory (empty: the root;
relative: under the root) and NAME=value variables for the child only. They are
personal and stored per root in the same config\python INI as the interpreter.

TBuild.RunPython uses StartProcess, the compiler-free part of StartTool, and
the existing TProcessRun and ConsolePauser. No shell: CreateProcessW gets the
quoted interpreter and script plus the argument text. The interpreter's folder
goes first on the child's PATH. Captured output adds PYTHONIOENCODING=utf-8 and
PYTHONUNBUFFERED=1 unless the user sets them. The console window mode uses the
real console, so input() and Unicode work there. Run saves the active buffer
through SaveEditor (an untitled one asks for a name, Cancel runs nothing) and
saves other modified Python buffers under the same root. Missing interpreter,
missing working directory and malformed variables are reported in the log and
status bar before anything starts.

Abort stops the job object and so the whole tree. Closing the IDE during a run
stops the program and keeps the IDE open with "Close again when it finishes";
the second close proceeds. If the IDE process itself dies, the job's
kill-on-close ends the program.

Heavy output was a real defect, also for C++ captured runs: each line was a
separate queued call and memo insert, and 200,000 lines held the UI for 293 s in
one pass. TProcessRun now coalesces lines under a lock and delivers one batch per
queued call, stops reading above 50,000 pending lines (the child blocks on its
pipe) and TMainForm.LogLines appends run output with one EM_REPLACESEL per batch.
The run log keeps about the last 2,000,000 UTF-16 units and notes the removal.
Build output still goes through LogLine for message parsing.

Tests: `EditorTests --python-run -c <fresh>` (20 checks, captured mode, root path
with spaces): stdout, stderr, exit code, quoted script path, Unicode, arguments
with spaces and Unicode, relative working directory, missing directory,
child-only variables, traceback with exit 1, exit 7, refusal of a second Run,
stop without a surviving process, three repeated runs, 200,000 lines with the
longest UI pass at 78 ms and a bounded log, save before run, cancelled save of
an untitled buffer, missing interpreter, close during a run without an orphan.
`tests\lazarus\test-python-console.ps1` drives the real IDE: the script types
into its own console, reads it with input(), verifies its Unicode output in the
console buffer, pauses, stops, returns exit 23 with and without ConsolePauser
and dies with a killed IDE. `test-python.ps1` runs all live Python modes;
`test-migration.ps1 -IncludePython` adds both. The C++ console test still passes.

Limits: no terminal emulation (M5) and no traceback links in Messages. Arguments
are one command-line string. The project entry point comes with M2.6.

## M2.R independent review

A second agent reviewed M2.0–M2.4 before M2.5. Findings and outcomes:

| # | Finding | Class | Outcome |
| --- | --- | --- | --- |
| 1 | Venv creation passed `--without-pip`, so `pip install` failed in Lapis-made environments. | Confirmed defect | Removed. `python -m venv` runs ensurepip from the interpreter's bundled wheel, which needs no network. Test runs `pip --version` in the new environment. |
| 2 | Creation ran on the UI thread with a 30 s limit and left a partial `.venv` on failure. | Confirmed defect | TEnvironmentJob runs it on a worker. The dialog keeps painting, disables its controls and refuses to close until done. Limit 180 s. On failure the folder is removed only because this call created it (CreateDir fails if it exists). A pre-existing folder is refused and left untouched. Tests use a compiled stand-in interpreter that fails half-way. |
| 2a | InvokePython read output only after exit, so more than one pipe buffer of output stalled the child until the time limit, and the error text was lost. | Confirmed defect | Output is drained while the child runs (last 64 KiB kept). The exit code and output appear in the message. |
| 3 | Pyright refused to start without an interpreter. | Confirmed defect | Pyright now starts. Missing node.exe or the script still blocks. With no usable interpreter the status says imports are limited to the standard library. pythonPath then names a path that is never a file. Without it, Pyright runs a bare `python` from PATH, a second selection path outside TPythonSettings. Negative control: with an empty pythonPath and a stand-in python.exe first on PATH, the new test fails. Node 24 did not search the working folder in a direct check. |
| 4 | Not verified with real servers: rename applied in the UI and undone, two Python roots, real crash recovery. | Gap | Added to `--pyright`. Menu rename through the dialog in two buffers, disk untouched, one undo per buffer. Two roots with different interpreters at once. Killing one real node process recovers that root with a new process and diagnostics, while the other root keeps its process. |
| 5 | The live rename test asserted only the server reply. | Confirmed (test) | Replaced by the UI-level test above. Other live checks already assert visible state (tips, lists, status, editor text). |

Short pass over lifecycle, cancellation, recovery and config isolation found no
further defect. Limitations kept: a moved root needs its interpreter selected
again; the crash budget is per session; an interpreter process started by the
dialog is not in a job object, so killing the IDE during creation can leave it
running until it finishes or reaches its limit.

Verified at the M2.R commit: default widget suite 385 PASS. `--python-environment`
15 PASS, `--pyright` 24 PASS with Python 3.14.3, Pyright 1.1.414 and Node 24.24.0,
each with a fresh `-c` folder.

## M2.2 native Python editor

File > New Python File, Open and Save As recognize .py, .pyw and .pyi.
The existing TEditor chooses the SynEdit Python lexer and a suite fold
stack. Dedented lines stay visible. Existing palettes, comments (#),
bracket matching, pairing, undo and layout infrastructure are shared.
Enter handles suite headers, opening delimiters and flow terminators.
A branch colon aligns common else, elif, except and finally clauses.
Editor Options > Python stores independent width and spaces (default four
spaces). Clang-format skips Python including format on save.

EditorTests -Toolchains passed 426 checks (third_party/out/m22-widgets.log)
including native creation, fold boundaries, comments, pairing, indentation,
theme application, preference round trip and switching back to C++.
Focused rerun with --python-editor. Indentation is a line-based heuristic,
not a parser. Multiline expressions and embedded strings can require manual
alignment. File detection uses extensions. No Python runtime needed.

## M2.3 interpreters

Tools > Python Interpreter lists local environments and installed interpreters,
allows typed paths or Browse and checks the version of the chosen executable.
Discovery inspects PythonCore registry keys, Python install manager folders,
traditional install folders and absolute PATH entries. Skip Store aliases and
manager shims. Auto selection uses installed candidates only. Choose local
environments explicitly. A missing saved choice never silently falls back.
Settings use the config folder's python subdirectory keyed by absolute root,
with atomic writes via LclDebugState. Markers and standalone directory fallback
handle subfolders. A moved root requires selecting its interpreter again.

Create .venv requires an explicit Yes and refuses an existing target. Since M2.R it
includes pip from the interpreter's bundled wheel (offline), runs on a worker and
removes its own partial folder on failure. Version checks are synchronous (3 s);
creation is limited to 180 s. Only the explicit dialog runs these operations.
No PATH or global installation changes.

EditorTests --python-environment passed 11 checks with installed Python
3.14.3 and a disposable local environment including spaces, refusal, missing
and invalid selections, isolation and persistence. One installed base version
was available. The live test is opt-in. Basic cases also run in the regular suite.

## M2.4 Pyright

TPyright subclasses TLspSession. Explicit Node and langserver.index.js
paths in Editor Options > Python override independent discovery under
Tools/Python, standard installation folders and PATH. No npm or shell.
Scoped workspace/configuration returns the selected pythonPath, basic
checking and open-file diagnostics. The IDE skips launch on missing tools.
The shared client now advertises plain text hover and checks the provider.
Search > Hover Information (Ctrl+Shift+H) shows up to 12 lines. The other
features use the existing shared request, UI and document paths.

Verified EditorTests --pyright -c <fresh config> with LAPIS_TEST_PYTHON_TOOLS
pointing to the staged Tools/Python directory. 18 checks passed with real
clangd 23.1.7 and Pyright 1.1.414 on Node 24.24.0. Disposable log under
third_party/out/py-7e4f714c305c4b6082fd2392182a5698. Tested simultaneous
sessions, member completion, type error, hover, signature, cross-file
references, definition and two-file rename response, unsaved correction,
missing script, independent close, disable and interpreter change. A module
available only inside the selected .venv resolved, then became a missing
import on switching to the base interpreter. Direct test assignment to
SynEdit Lines bypassed change tracking. The fixture now types through
CommandProcessor and asserts Modified as well as unchanged disk text.

Hover is command-driven. The live rename test examines the returned edits.
The existing clangd UI suite covers the shared application and undo path.
Retain M1 caveats for versionless diagnostics and static capabilities.

## M2.0 shared LSP readiness

Source review confirmed that M1 counted crashes for the full session lifetime.
At unexpected EOF we now refill after 60,000 ms continuously ready, measured
on a monotonic clock. The existing 250/500/1000 ms delays and three retries
remain. A handshake alone earns nothing. Exhaustion gives recovery advice.
Closing the final document during backoff cancels it. A deterministic test
clock covers repeated ready crashes, replenishment and exhaustion, alongside
pre-initialize crashes, shutdown, reconfiguration and replay.

M1 cancelled most requests proactively, but a discarded response bypassed
the result handler that cleared the UI flag. TLspReply now signals exactly
one outcome through OnFinished before delivery or on receiver disposal.
Only the originating session and ID release the slot. This bookkeeping
callback must not pump messages. Tests cover errors, stale source and target,
overlap, immediate reuse, success, cancel, EOF and retirement. No second
pending map. TLspManager.SettingsChanged and Retire now filter by adapter
and optional normalized workspace. Global compiler preferences affect all
clangd roots. Project operations and successful builds refresh their own
root. Running a program no longer reopens buffers. Two test adapters
exercise three live sessions, including close, rebind and refresh.

Windows development verification passed 262 core and 412 widget checks
with toolchains, IDE build and native cmake, project, options and diagnostics.
Logs under third_party/out/m20-*.log and m2.log. Real clangd exercised.
M2.4 later verified concurrent Pyright. The full vcpkg suite remains open.

### Representative synchronization baseline

Keep the M1 2 MiB comment case and M0 harness below. Also run the checked
EditorTests.exe --measure-sync. Four SynEdit buffers share two incremental
stdio peers. Each large file defines 10,000 functions calling scale from a
separate included header or imported module. One warm-up and 12 measured
pairs insert a space at the call on line 8001, verify size and await both
debounced changes. QueryPerformanceCounter measures the edit plus dirty
mark, explicit BufferText and UTF-16 IncrementalChange separately. Each
pump sample is the longest Application.ProcessMessages pass during that
pair, including the real 400 ms timer flush but excluding sleeps.

| Median ms | Bytes | Edit | Snapshot | Delta |
| --- | ---: | ---: | ---: | ---: |
| C++ | 627809 | 2.32 | 1.12 | 3.90 |
| Python | 717814 | 2.26 | 2.18 | 3.33 |

Two timer snapshots together took 3.28 ms median. Longest pump per pair
had median 5.86 ms and maximum 10.84 ms. Initial open peak was 22.76 ms.
Widget host working set/private at four seconds was 30.12/17.87 MiB.
Raw local output in third_party/out/sync.txt. This isolates editor work
before Python highlighting. Peers acknowledge changes without parsing or
indexing. This is neither full IDE memory nor a server performance result.
No evidence here warrants changing the threading model. Repeat with native
highlighting and measure actual language processes separately in M2.8.

## M2.1 distribution decision

Approved optional pinned development copies and a separate offline kit.
No base bundle changes. scripts/make-python-tools.ps1 is a manual maintainer
command only. It checks the Node ZIP against the upstream SHA-256 and the
npm package against its SHA-512 before extracting to a fresh staging folder.
Both version commands returned the expected versions. Keep the kit separate
or unpack Tools/Python next to the IDE. No npm, global install, first-run
download, system PATH modification or Python interpreter in the ZIP.

Measured optional ZIP **41,911,236 bytes** (39.97 MiB), extracted files
**110,742,316 bytes** (105.61 MiB) excluding allocation overhead. The
unmodified Node executable is 91,081,032 bytes. Keep the full Node LICENSE,
Microsoft MIT and typeshed Apache-2.0/MIT texts. vendor.js.map identified
37 packages. The notice manifest pins the 35 individual license files
(MIT, ISC, BSD-3-Clause, 0BSD), the shared [Yarn BSD-2-Clause notice](https://github.com/yarnpkg/berry/blob/master/LICENSE.md)
for fslib and libzip, and underlying libzip and zlib notices. Preserve all
copyrights, terms, disclaimers and attribution, avoid implied endorsement
and identify any modified files. The script checks every module has a
notice. Recheck upstream terms and nested code on updates. License inventory
covers this optional kit, not release clearance for the full portable IDE.

### Original M2.1 proposal

Recommend optional external tools with isolated development copies under
ignored third_party. No installer, global PATH edits, npm, runtime downloads
or bundled tools. The IDE adds zero redistribution bytes for these tools.
Windows x64 planning data from official metadata on 2026-12-14 (decimal MB).

| Component | Compressed | Unpacked payload |
| --- | ---: | ---: |
| [Microsoft Pyright 1.1.414](https://registry.npmjs.org/pyright/1.1.414) | 4,226,827 B tgz (range header) | 19,457,120 B across 5,423 files |
| [Node.js 24.24.0](https://nodejs.org/dist/v24.24.0/) | 38 MB full zip or 24 MB 7z | ~91 MB [node.exe](https://nodejs.org/dist/v24.24.0/win-x64/) alone |

An offline kit could extract just node.exe, notices and the whole Pyright
package (~110 MB plus notices and filesystem overhead). Before shipping,
retain [Microsoft's MIT notice](https://github.com/microsoft/pyright/blob/main/LICENSE.txt),
audit bundled JS, typeshed and associated notices and retain the complete
[Node license including third-party terms](https://github.com/nodejs/node/blob/v24.x/LICENSE).
No authorization to redistribute is inferred from development testing.

Explicit trusted executable and langserver.index.js overrides should win
over installed locations. Avoid searching arbitrary project scripts. Start
node with that script and --stdio on Python open only. Use the selected
interpreter for import resolution and execution. Everything runs offline.
Missing Node or Pyright disables intelligence only. Missing Python should
leave editing available. No automatically fetched interpreters.
Review upstream releases and security fixes manually, pin exact versions,
verify npm SHA-512 integrity and Node SHA-256 against the release manifest,
repeat licensing, mixed-server, regression and performance checks before
changing pins. Keep previous known-good versions available for rollback.

## M7 native Python debugging

M7 adds native debugging for Python files and folders in the Lazarus
IDE. It uses the approved offline **debugpy 1.8.22** kit with standard
CPython. The IDE selects the project's Run interpreter, arguments,
environment and working directory at launch. Debug Current Python File
follows the current-file Run root and uses the editor's captured
breakpoint store. The launch confirmation names the target and
interpreter. Explicit Evaluate and watches can execute code in the
debuggee. Python debugging supports start, stop, continue, pause, step,
source breakpoints, threads, frames, variables, watches and exception
filters. C/C++ retains its GDB workflow and persistence.

`DapProtocol` and `DapTransport` handle framed JSON over isolated stdio
and drain adapter stderr separately. `PythonDebugRunner` holds the
interpreter and launch snapshot. `PythonDebugModel`,
`PythonDebugInspection` and `LclPythonDebug` maintain Python breakpoint
state and implement the Lazarus debugger panes. The pinned isolated
adapter is started with `-I -S -B`. Its internal debugpy connection uses an
authenticated, ephemeral loopback endpoint for the owned debuggee.
The adapter verifies the pinned wheel and extracted import tree. Windows
job containment shuts down the owned processes on Stop, owner or IDE
close, and failure. The debuggee gets a dedicated Windows console for
stdin, stdout and stderr.

The optional ZIP is built separately from the base portable IDE. Offline
verification used the extracted ZIP with both adapter builds, isolated
interpreters and the fake peer for deterministic debugger UI behavior.
The complete result, exact counts, artifact hashes and input skips are in
the [M7 resume point](LSP_HANDOFF.md#m7-resume-point). Setup and build
commands are in [Python debugging in the Lazarus IDE](BUILDING.md#python-debugging-in-the-lazarus-ide).

## Product roadmap

| Milestone | Status and scope |
| --- | --- |
| M0 | Complete. [Baseline and performance](#m0-baseline-2026-12-13-to-2026-12-14), [architecture notes](#architecture-notes). |
| M1 | Complete. [M1.1 through M1.8](#m1-shared-language-server-work) and [exit checks](#m1-exit-verification-2026-12-14) verified. |
| M2 | Complete. Python editor, environments, running, projects and mixed workspaces. Optional Pyright and Node.js kit approved. |
| M3 | Complete. Language-aware navigation, symbols, code actions and safe refactoring previews. |
| M4 | Complete (formerly M5). Productivity and legacy functionality: configurable shortcuts, quick open, snippets and selected legacy commands. |
| M5 | Complete. Native interactive Windows ConPTY terminal with a custom Lazarus cell-grid renderer. |
| M6 | Complete. Native package management through each selected Python interpreter; offline package tests and full regression passed. [M6 verification](#m60-python-package-manager-audit-and-design). |
| M7 | Complete. Independent release audit approved promotion to `lazarus-migration`. [Native Python debugging and verification](#m7-native-python-debugging) and [nonblocking audit items](LSP_HANDOFF.md#final-independent-release-audit). |
| M8 | In progress on `m8-wip` (formerly M4). M8.1 and M8.2 are complete, see the [M8.2 handoff](milestones/M8_2_HANDOFF.md). M8.3a is [closed as engineering, not qualified](milestones/M8_3A_CLOSURE.md). M8.3b is [in progress](milestones/M8_3B_BATON.md) with semantic discovery switched off, under the [acceptance contract](milestones/M8_ACCEPTANCE.md). Native Spiderweb dependency and function graphs with interactive navigation. |

Reordered on 2026-12-15; scopes, requirements and deferred items are
unchanged. Completed M0–M3 records are not renumbered; their forward
references to later milestones were updated to the new numbers.

After the final milestone (M8) or on explicit request, repeat full development and portable
regression, rebuild the package from scratch, check SHA-256 and portability,
repeat measurements and review notices. The optional M2 kit is separate.

## Historical migration handoff

**Stabilization pass (2026-12-13), complete.** All seven tasks are done, tested and pushed.
(Before it, the full regression passed 18/18 at 3da9942.) Task status:

1. Done: breakpoints follow edits (see [Breakpoints follow edits](#breakpoints-follow-edits)).
2. Done: breakpoints, watches and GDB history are saved (see [Debugger session state](#debugger-session-state)).
3. Done: removing a unit closes its editor (`TMainForm.RemoveProjectUnits`: every
   modified editor is asked first through the `SavePrompt` hook; Cancel or a failed
   save changes nothing; widget `RemoveUnits` and the new-project UI test).
4. Done: signature help shows clangd's active overload first with "n of m", and Up/Down
   cycle through all overloads while the tip is shown (caret unchanged). Replies are
   still checked by `Current` (file, change stamp, caret), and Dismiss drops a pending
   one. Widget checks in the clangd run.
5. Done: the Find and Replace options (case, whole words, prompt, direction, origin;
   not the scope) are saved in `[Find]` of devcpp.ini when the dialog changes them.
   Insert matching brackets is on in new settings files; an existing file without the
   key keeps it off, and Defaults in Environment Options turns it on.
6. Done: `test-git.ps1` now also publishes with Push (upstream set), fast-forwards with
   Pull from a second local clone, checks that Pull refuses diverged branches, merges
   `origin/main` into a conflict, declines and then confirms Merge > abort, refuses to
   stage a file with markers, resolves, commits the merge (two parents) and pushes it.
   All repositories are under the test's own folder with no global Git config.
   Fixed in `LclGit.pas` (the Lazarus Git tab; `GitPanel.pas` is the Delphi one): a
   merge that stops on conflicts said only "Git failed (1)"; it now says what to do
   next. Declining the abort or the marker check now says so.
7. Done (time-boxed): the dark style now darkens window and dialog title bars
   (DWMWA_USE_IMMERSIVE_DARK_MODE), scroll bars of the editor, lists, trees and logs, and
   push buttons and check boxes off tab pages (SetWindowTheme DarkMode_Explorer). Both are
   documented Win32 calls loaded at run time, and light styles undo exactly what was set.
   Fixed: labels on tab pages (Editor Options, the Git summary) were light text on the
   light native page. `test-theme.ps1` checks the title bar in every style. No new
   dependency. Remaining gaps are under Known limitations.
8. Final verification (2026-12-13), at 4486912 (source unchanged since 673b0ea):
   * Full regression with `-IncludeVcpkg`: 17 of 18 groups passed; new-project
     failed on a test race (LCL's hidden application window shares the empty main
     form's title). Fixed in `test-lcl.ps1`; new-project then passed three runs in a
     row and Dev once. The full suite was not rerun after that test-only fix.
   * `scripts\make-portable.ps1 -Lazarus -IncludeVcpkg` from scratch into
     `dist\Lapis++-Lazarus` (1.69 GB). The old package, with its `config-lazarus`
     settings, was renamed to `dist\Lapis++-Lazarus.before-stabilization`; the
     older `dist\Lapis++-Lazarus.previous` is untouched. Both can be deleted by the
     owner when no longer needed.
   * `test-migration.ps1 -Portable -IncludeVcpkg`: all 17 selected groups passed.
   * Packaged `devcpp.exe` = tested build, SHA-256 847DB982...EB4B08BF.

**Completion pass (2026-12-13), complete.** Brief: finish the dark theme, debugger
follow-ups, Delphi parity, C/C++ code folding, a usability audit and a final
verification. Progress:

1. Done: dark menus, tabs, combo boxes and dialogs (see [Dark style](#dark-style)).
2. Done: C/C++ code folding with gutter controls, Edit menu commands and saved fold
   state; Delphi's .layout editor sections (see [Code folding and editor layout](#code-folding-and-editor-layout)).
3. Done: per-compiler-set directories, program names and extra commands
   (see [Compiler sets](#compiler-sets)).
4. Done: GDB history recall test; breakpoints in files changed outside the IDE
   (see [Breakpoints in changed files](#breakpoints-in-changed-files)).
5. Done: personal session state stays in `.layout` (decision below); Git > Initialize
   Repository writes `*.layout` to `.gitignore`. Dark tab state records are freed when
   the light style is chosen (they were kept until the window closed).
6. Done: CPU window copy shortcuts as Delphi (Ctrl+C, Ctrl+Shift+C Copy All, Ctrl+A;
   Ctrl+C on the register and backtrace tables copies the selected rows) and Enter on a
   backtrace frame opens it like a click (widget test `CpuWindow`).
7. Done: Delphi's everyday menu commands (see [Menu commands](#menu-commands)).
8. Done: code templates (Edit > Insert) and per-token editor styles (Editor Options >
   Colors); see [Menu commands](#menu-commands).
9. Done: editor and Messages context menus.
10. Done (audit): the main window and panel sizes are remembered (they were not).
11. Done (audit): files dropped on the window open (Delphi's OpenFileList); Project >
    New Unit, and New Source File offers to add the file to an open project.
12. Final verification at f2153d9 (later commits change only this document):
    * `test-migration.ps1 -IncludeVcpkg`: all 19 groups passed (new: `window`).
    * `scripts\make-portable.ps1 -Lazarus -IncludeVcpkg` from scratch into
      `dist\Lapis++-Lazarus` (1.69 GB). The previous package (no settings in it) was
      renamed to `dist\Lapis++-Lazarus.before-completion`; `.before-stabilization` and
      `.previous` are untouched. All three can be deleted by the owner.
    * `test-migration.ps1 -Portable -IncludeVcpkg`: all 18 selected groups passed.
    * Packaged `devcpp.exe` = tested build, SHA-256
      88EEC5EC65A8D82286FAFAC163BC5456094DA8FFA382970FCBC69513948835DD.
    * Redistribution: no new third-party code in this pass (the colour box is LCL; the
      default code templates are Dev-C++'s own GPL source). The generated
      THIRD_PARTY_NOTICES.md and licences folder cover the SDK, toolchains, CMake,
      Ninja, clang-format and vcpkg. A licence review is still needed before sharing.

**Completion pass test hooks.** `NewUnitPrompt`, `NewUnitFile` (LclMain) and `CopyText`
(LclCPU, also used by the Messages list); `MainForm.Messages`, `SearchSettings`,
`SettingsFile` and `DropFiles` are public for EditorTests.

**Decision: personal state stays in `.layout`.** Delphi Dev-C++ already keeps the
personal side of a project (open tabs, carets) in `<project>.layout` next to the shared
`<project>.dev`; Lapis++ adds its debugger and fold state there in sections Delphi
ignores. Moving it elsewhere would lose it for existing projects and for users who
switch between the builds. The shared `.dev` is never written with personal state.
Repositories made with Git > Initialize Repository ignore `*.layout`; existing
repositories should add it themselves (the IDE does not edit a `.gitignore` it did not
create a repository for).

Handoff notes (things this session had to discover):

* An empty main form has the same title ("Lapis++ 0.1.0") as LCL's hidden application
  window. UI tests must pick the window that has the expected child controls; the
  new-project group failed now and then ("Missing compiler profiles") until it did.
* FPC 3.2.2 has no anonymous functions. EditorTests uses
  `{$modeswitch nestedprocvars}` and `TDone = function: Boolean is nested`.
  In a class section, fields must come before methods.
* SynEdit line insert/delete events: `TextView.AddEditHandler` (a
  `TSynEditStringsLinked`). `TextBuffer`/`TextView` are protected; use an access
  subclass (`type TSynEditAccess = class(TSynEdit)`). Events may come from
  either object, so compare against both.
* LCL only creates window handles for tab sheets when they are shown. Dialogs
  that UI tests drive call `HandleNeeded` on every page (Environment and Project
  Options). Tab sheets have no window text: find controls by parent
  (`[LclLayout]::GetParent`) and position (`[LclLayout]::Top`).
* UI tests must not use the clipboard. Prefer testing editor behaviour in
  EditorTests, through hooks such as `DiskPrompt`.
* SynEdit's window text is not its buffer. To type into it from PowerShell,
  focus it first (Go to Line does), get the focused window with GetGUIThreadInfo,
  and post WM_KEYDOWN/WM_KEYUP (see 	est-debug.ps1).
* Anything that calls `EditorPageChanged` also refreshes the Git panel. Avoid
  calling it from background or timer work, because the Git regression's next
  command then finds Git busy.
* `CheckDiskChanges` runs once a second. Tests that edit files outside the IDE
  now see silent reloads of clean buffers. `test-git.ps1` still passes.

**Lazarus is the primary implementation of Lapis++** (decided 2026-12-13).
Delphi sources are kept and must still compile in principle (keep the
`{$IFDEF FPC}` branches), but Delphi-specific build, resource and visual
regressions are no longer worked on. See [Delphi status](#delphi-status).

Use the attached `lazarus-migration` worktree. On the development PC the sibling
`Lapis-CPP-Lazarus` junction points to that worktree. Keep `modernization` and
the Delphi distribution separate. The earlier test counts below are historical.

1. From the worktree root check `git status -sb` and `git log -1 --oneline`.
2. Rebuild with `scripts\build-lazarus.ps1` (it runs windres for
   `third_party\out\LapisPalette.res` first), then run
   `powershell.exe -NoProfile -File tests\lazarus\test-migration.ps1 -IncludeVcpkg`.
   Check `third_party\out\regression-<id>\results.txt`; rerun a failing group on
   its own, checking DPI-sensitive UI automation first.
3. The LCL IDE is meant for daily use as a C++ IDE: single files, .dev projects
   (all target types, resources, virtual folders, custom unit commands, make
   includes, build log), CMake and vcpkg, clangd, formatting, Git, GDB and the
   portable package. Read [Known limitations](#known-limitations) before relying
   on a feature, then continue with [Remaining work](#remaining-work).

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
The second command builds the x86_64-win64 graphical IDE using lazbuild with the
Win32 LCL widget set (also used on Win64). Output is third_party/out/IDE/devcpp.exe.
Use the following additional commands to verify the port and stage a development package.

```powershell
.\scripts\build-lazarus.ps1 -Target Core
.\scripts\build-lazarus.ps1 -Target EditorTests
.\scripts\fetch-toolchains.ps1
.\scripts\build-lazarus.ps1 -Target EditorTests -Toolchains
.\scripts\build-lazarus.ps1 -Target Core -Toolchains
powershell.exe -NoProfile -File tests\lazarus\test-lcl.ps1
powershell.exe -NoProfile -File tests\lazarus\test-lcl.ps1 -Fixture Dev
powershell.exe -NoProfile -File tests\lazarus\test-lcl.ps1 -Fixture Dev -WithCompilerOptions
powershell.exe -NoProfile -File tests\lazarus\test-console.ps1
powershell.exe -NoProfile -File tests\lazarus\test-recovery.ps1
powershell.exe -NoProfile -File tests\lazarus\test-git.ps1
powershell.exe -NoProfile -File tests\lazarus\test-options.ps1
powershell.exe -NoProfile -File tests\lazarus\test-theme.ps1
powershell.exe -NoProfile -File tests\lazarus\test-diagnostics.ps1
powershell.exe -NoProfile -File tests\lazarus\test-debug.ps1
powershell.exe -NoProfile -File tests\lazarus\test-debug.ps1 -CMake
# With vcpkg and the package cache available
powershell.exe -NoProfile -File tests\lazarus\test-lcl.ps1 -Fixture Packages
powershell.exe -NoProfile -File tests\lazarus\test-lcl.ps1 -Fixture CMakePackages
.\scripts\make-portable.ps1 -Lazarus
powershell.exe -NoProfile -File tests\lazarus\test-lcl.ps1 -Exe dist\Lapis++-Lazarus\devcpp.exe
```

For the combined Lazarus tests run `powershell.exe -NoProfile -File
tests\lazarus\test-migration.ps1 -IncludeVcpkg`. Add `-Portable` to test the staged
package instead of rebuilding the IDE. The core and widget targets are built
in both modes. Omit -IncludeVcpkg to skip both package fixtures. Per-group
logs and results.txt are in third_party/out/regression-<id>.

The package target requires a fresh dist/Lapis++-Lazarus directory name.
For optional vcpkg use fetch-vcpkg.ps1 first and add -IncludeVcpkg.
Keep this local until corresponding sources and all license notices are assembled.
Settings live in config-lazarus next to the executable or a folder supplied with
-c. Use a separate folder from Delphi. All application tests use disposable settings.
SDK, binaries and test scratch data stay in ignored third_party. After fetching toolchains, rerun build-lazarus.ps1 to build ConsolePauser.exe
with bundled GCC. The IDE can run without the helper, with no pause after exit.
Use separate copies of C++ dependencies per checkout as described in BUILDING.md.

## M1 shared language server work

### M1.1 request lifetime and cancellation (2026-12-14)

* `TLspClient.Request` returns a transport-local ID (0 offline). Cancel
  removes the pending callback immediately, releases its receiver and sends
  `$/cancelRequest` once. Late replies cannot affect a replacement request.
  EOF drops pending callbacks and owners before OnExit. A callback already
  being delivered keeps its owner until it returns, even across nested events.
* Dismissing a pending completion or signature tip frees the editor to
  request another one immediately. Before the fix both compiler profiles
  failed the immediate completion retry and the core test retained the
  pending receiver after server exit. Both tests now pass.
* CoreTests acts as its own local stdio peer for missing executable, child
  exit, explicit restart on the same client, offline requests and a reply
  after cancellation. This tests the transport, not automatic IDE restart.
  Ten extra runs of CoreTests without toolchains passed (137 checks each).
* Development `test-migration.ps1 -IncludeVcpkg` **19/19**, 241 core checks
  and 319 widget PASS lines. Logs in
  `third_party/out/regression-b5b557d585984459a414ea198a7fa061`. The real
  clangd trace includes both cancellations. One earlier standalone widget
  run failed the compound "project state in .layout, .dev unchanged" check.
  The subsequent restore passed and both final files were byte-identical
  to those of the successful run. Cause unknown. Keep this assertion intact
  and capture the intermediate contents and close status if it recurs.

### M1.2 static request capabilities (2026-12-14)

`LspCapabilities.ReadLspFeatures` reads the initialize result without retaining
JSON objects. Definition, declaration, references and rename accept booleans
or options. Completion and signature help require options. Each TClangd
stores its own feature set and clears it on exit or shutdown. The LCL editor
skips unsupported automatic hints and reports unsupported manual commands
before prompting for a rename. The adapter also checks before dispatch.
Definition and completion now share the existing PositionParams path with
the other requests, including flushing pending text before the request.

Verified 244 core checks with toolchains (including mixed, missing, null and
malformed providers), IDE rebuild, 319 widget PASS lines with real clangd,
and native project, cmake, options and diagnostics groups (7/7 including
core, widgets and build). UI group logs under
`third_party/out/m1-checks-f724badc2e24443181fbeac30a46a11d`. Development
IDE SHA-256 `71170F222ABA7B7E9FD6D72474D635429ACDE3368DD955990EB19049E1BB1153`.
The .layout check passed again. The bundled clangd offers all six features.
The unsupported-provider cases use JSON fixtures. The unavailable-command
message has not been exercised with a reduced-capability server in the GUI.
Dynamic registration is not advertised. Sync capability, workspace and
position negotiation remain open. No new dependencies or package changes.

### M1.3 document state and diagnostic versions (2026-12-14)

`LspDocuments.TLspDocuments` tracks paths, language IDs, versions and dirty
state per connection. The adapter supplies an in-memory reader and a hook
for clangd compile commands. The tracker takes a fresh snapshot at startup
or reconnect, debounces typing for 400 ms and flushes before requests or
save. Closing drops queued changes. Reopening starts at v1 as before.

The shared local `LspTestPeer` now serves CoreTests and EditorTests. The
widget peer failed against e0ad554 on cached diagnostics after an edit,
out-of-order notifications and duplicate opens. All three now pass. An
edit clears diagnostics immediately. Closed or dirty documents reject
notifications, and a supplied version must match exactly. A server omitting
the version, or reusing v1 across reopen, cannot identify which earlier
snapshot produced a delayed diagnostic. The client advertises version
support. See `EditorTests.exe --documents` for a focused rerun.

IDE rebuilt, 244 core checks and 330 widget checks with toolchains passed,
including the previously intermittent .layout assertion. Native project,
CMake, options, diagnostics, external, project-options and new-project
passed (10/10 selected groups including build, core and widgets). UI logs in
`third_party/out/m1-checks-d866937103654105b51ba7c4691b20ba`. No new tools.

### M1.4 synchronization and position negotiation (2026-12-14)

`LspSync` reads numeric and object textDocumentSync options and negotiates
UTF-16 (default), UTF-8 or UTF-32. The editor now uses the session encoding
for requests, diagnostics, navigation, references and rename. Saved layouts
and debugger navigation retain their UTF-16 defaults. The language client
honors open/close, full, incremental or no changes, and save/includeText.
Incremental sessions retain one last sent snapshot per document. Each flush
compares prefix and suffix to produce a single replacement without splitting
a UTF-8 character or CRLF. This is linear in document size on the UI thread.
Large-file responsiveness remains to be checked. No new runtime.

Before implementation the test peer received full changes and no save text
despite requesting incremental changes and includeText. The same test now
receives the single replacement emoji at UTF-8 positions 1:2 to 1:6 and the
full saved text. Core cases also cover UTF-32 and newline changes. Real
clangd 23.1.7 selected UTF-16 with incremental changes. Trace in
`third_party/out/m1-trace-db8519a5-aec6-4a82-908b-cc3ebabc01df.log`.

Verified IDE build, 259 core checks, 333 widget checks, project, CMake,
options, diagnostics, external, project-options, new-project, debug and
debug-cmake (12/12 selected groups). The .layout assertion passed. Logs in
`third_party/out/m1-checks-43150c37b9ed4e7d8abe321adbdbeb5e`.

### M1.5 workspace initialization and server requests (2026-12-14)

The FPC client now sends rootUri and workspaceFolders from one workspace
instance and handles workspace/workspaceFolders and workspace/configuration.
Configuration is a per-session callback (section, scope URI) with ordered
results and nulls for missing values. No language-specific defaults are
embedded in the transport. Unknown methods return -32601. The peer test
previously received null instead of the expected data and error. It now
verifies both numeric and string request IDs. Each session keeps one fixed
root. The IDE still needs separate sessions for unrelated roots.

Verified 9/9 selected groups including 262 core and 333 widget checks,
IDE build, project, CMake, options, diagnostics, project-options and
new-project. Native logs in `third_party/out/m1-checks-b16f9f6f525f4412b44a3b1e2d252edc`.
The .layout assertion passed. Real clangd received the navigation fixture
folder. Pyright configuration remains untested and is reserved for M2.

### M1.6 shared sessions and workspace routing (2026-12-14)

Verified source 4734577. TLspSession owns protocol requests, dispatch,
document sync and diagnostics. TClangd retains C/C++ configuration.
TLspManager binds a file to one adapter and normalized root on demand.
LclLanguage routes commands and buffer updates by binding. The native
project path assigns the incoming root before opening its first source.
Closing the last bound file releases the session. M1.7 addresses process waits.

Full development `test-migration.ps1 -IncludeVcpkg` passed 19/19, including
262 core checks and 340 widget PASS lines, both GDB and both package groups.
The concurrency test used three local peer processes across two adapter
types and two roots. Only clangd is enabled in the IDE. No live Python
server or new package was tested.

### M1.7 asynchronous lifecycle (2026-12-14)

TLspLaunch creates the process and pipes off the UI thread. TLspSession
attaches I/O and starts initialization on the UI thread. A ten-second
deadline covers startup. Missing paths, failed initialization and timeouts
reach StatusText. Unexpected EOF detaches callbacks, clears capabilities
and diagnostics, and schedules up to three retries (250, 500, 1000 ms)
while documents remain. Each fresh client replays live buffers. Closing
detaches immediately and polls for shutdown, exit and worker completion,
forcing termination after two seconds. Application finalization drains
remaining ownership. The synchronous core transport entry points remain.

Five failing peer checks reproduced the previous behavior. With the fix,
Core -Toolchains passed 262 checks and EditorTests -Toolchains passed
352 assertions, including unsaved replay, retirement during launch and
eventual cleanup of a hung process. The .layout assertion passed.

### M1.8 stale responses (2026-12-14)

A buffer's local revision advances independently of the wire version.
TLspReply captures it after the source flush. Definition/declaration,
completion, signature help, references and rename ignore replies for a
changed or closed source, even after a new didOpen at version 1. Rename
also rejects the whole edit if any buffer in the session changed while
waiting. Other requests remain usable across unrelated edits. Cancel and
EOF remove pending receivers. The UI still checks the active file, caret
and change stamp.

Local peer tests reproduced stale delivery after editing, reopening,
settings refresh and rebinding, plus a rename against a changed target.
The current response on the same stream is the ordering check. Verified
377 widget PASS lines with toolchains, including a live second root, a
retired session, a crash with a pending request and valid rename delivery.

## M1 exit verification (2026-12-14)

Verified development source `b01d629d32a475e0c7bc06b97c0d234dddbb0985`
with Windows PowerShell 5.1. The command
`tests\lazarus\test-migration.ps1 -IncludeVcpkg` exited 0 with **19/19**
groups, **262 core checks** and **377 widget PASS lines**. Core and widgets
both used -Toolchains. The development IDE was rebuilt. Its SHA-256 was
`2BB9BF8F4A26E5C7ADEC64E0E5298E53EB2F504A6804B0E4D9F515AA029759BF`.
Local logs are in `third_party/out/regression-84d93643fc2940cd82571eae02c54828`.

All groups passed, including core, widgets, build, cmake, project,
project-options, new-project, console, recovery, git, options, window,
theme, diagnostics, debug, external, debug-cmake, cmake-packages and
project-packages. Real clangd tests cover completion, overload cycling,
diagnostics, navigation, references and multi-file rename with undo.
Formatting, both GDB groups, .dev, CMake and vcpkg passed. The existing
.layout assertion passed throughout this session. Its older intermittent
failure remains unexplained. No unresolved failures in this run.

`tests/lazarus/CoreTests.lpr` covers transport ownership, cancellation,
capabilities and position handling. `EditorTests.lpr` and `LspTestPeer.pas`
exercise process failure and replay, initialization refusal and timeout,
missing executables, delayed shutdown, abandoned launches, bounded retries,
full and incremental synchronization and stale replies. TRouteTests uses
three concurrent processes on two roots with two adapter classes. The
second adapter exists only in tests. No new dependencies or portable run.

### M1 performance compared with M0

Same PC, Windows, local tools, fixture and warm-cache procedure as M0.
Ran `tests/lazarus/measure-performance.ps1` after the suite. Discarded
one warm-up pair and kept five pairs. Local data in
`third_party/out/perf-5bed9051bd2c4b63807e8abeeb03c963`. Each empty IDE had
zero clangd children. Each project had one and none remained on exit.

| Measurement | M0 median | M1 median | M1 range |
| --- | ---: | ---: | ---: |
| Empty startup, ms | 553 | 525 | 506–535 |
| Project startup, ms | 597 | 579 | 573–584 |
| Empty IDE working set, MiB | 20.46 | 20.30 | 20.29–20.31 |
| Empty private bytes, MiB | 4.70 | 4.71 | 4.70–4.71 |
| Project IDE working set, MiB | 21.26 | 21.19 | 21.18–21.21 |
| Project private bytes, MiB | 5.33 | 5.39 | 5.38–5.42 |
| clangd working set, MiB | 58.26 | 57.09 | 56.48–58.22 |
| clangd start to initialized, ms | 220 | 234 | 232–238 |
| didOpen to first clean diagnostics, ms | 672 | 669 | 659–683 |
| clangd start to first clean diagnostics, ms | 899 | 905 | 891–921 |
| Edit p50, ms | 5.23 | 5.33 | 4.95–7.19 |
| Edit p95, ms | 9.32 | 9.49 | 9.36–10.25 |

Initialization took 14 ms longer at the median. The five traces from
each run show that the median delay before sending initialize rose from
13 to 223 ms. The request-to-reply median fell from 67 to 6 ms and the
reply-to-initialized median from 138 to 6 ms. This is consistent with
overlapping process launch with startup and waiting for UI dispatch to
attach the transport. End-to-end first diagnostics and both typing medians
remained within the M0 ranges. The highest single p50 was 7.19 ms. No
sustained typing or startup slowdown was evident. Background indexing
remains off. This measures initial parsing of the open translation unit.

A separate large-buffer check used a disposable copy of the same harness
and project. Append CRLF and 32,768 lines of two slashes, 60 ASCII a
characters and CRLF to the copied main.cpp before launch (2,097,429 bytes).
After warm-up, three runs gave medians of 668 ms project startup, 31.79 MiB
IDE working set, 16.15 MiB private bytes, 67.36 MiB clangd working set,
1075 ms to clean diagnostics and 5.77/9.41 ms edit p50/p95. Local data in
`third_party/out/perf-5fa5469651c94a36804c1f74bf8a73cf`. No M0 large-file control.
The input sample measures key round trips, excluding the later debounced
flush. A comment-heavy file is not representative of a large index.

## M0 baseline (2026-12-13 to 2026-12-14)

Clean `lazarus-migration` at 93e04a8ec6a3601f0c794a7753935f0e586c24ef
matched origin. Rebuilt with `scripts\build-lazarus.ps1`. Independent
`tests\lazarus\test-migration.ps1 -IncludeVcpkg` passed **19/19** including
229 core checks, 317 widget PASS lines, both GDB groups, Git and both vcpkg
groups. Logs in `third_party/out/regression-97e9e1f80a78444ea8eb0b3c0bce96e7`.
Development IDE SHA-256
`88EEC5EC65A8D82286FAFAC163BC5456094DA8FFA382970FCBC69513948835DD`
matches the completion checkpoint. No new portable build or portable run in M0.

Run `powershell.exe -NoProfile -File tests\lazarus\measure-performance.ps1`
on an idle desktop after rebuilding. Optional `-Exe` selects another build.
Windows x64 10.0.26300, Ryzen 7 8845HS, 15.3 GiB usable RAM, Windows PowerShell
5.1.26100.10248, local Lazarus 4.6 / FPC 3.2.2, bundled clangd. Fresh -c folders
and fresh copies of tests/toolchain/devproject/LegacyProject.dev (four units,
main.cpp open, includes iostream). One warm-up pair discarded, five measured
empty/project pairs. OS file caches left warm. CSV and traces stay under
`third_party/out/perf-414a354203ef49c2bab17491b286f3de` for this run.

| Measurement | Median | Min to max |
| --- | ---: | ---: |
| Empty startup (ms) | 553 | 531–563 |
| Project startup (ms) | 597 | 579–632 |
| Empty IDE working set (MiB) | 20.46 | 20.46–20.48 |
| Empty IDE private bytes (MiB) | 4.70 | 4.70–4.71 |
| Project IDE working set (MiB) | 21.26 | 21.25–21.28 |
| Project IDE private bytes (MiB) | 5.33 | 5.32–5.35 |
| clangd working set (MiB) | 58.26 | 56.52–59.26 |
| clangd start to initialized (ms) | 220 | 208–233 |
| didOpen to first clean diagnostics (ms) | 672 | 665–701 |
| clangd start to first clean diagnostics (ms) | 899 | 876–930 |
| Edit p50 (ms) | 5.23 | 4.92–5.72 |
| Edit p95 (ms) | 9.32 | 9.13–10.42 |

Startup includes Start-Process through input idle and the main window with
both compiler profiles ready (and main.cpp title for project). Memory sampled
two seconds after readiness or first project diagnostics. Zero clangd children
empty, one with project, gone on exit. LSP timestamps come from LAPIS_LSP_LOG.
Background indexing is disabled. Initial parsing is measured for the open
translation unit only. The harness saves the disposable file to focus SynEdit,
times 100 synchronous keydown/char/keyup round trips for x at the beginning
of line 1 and verifies the entire inserted prefix on save. These are command
latencies including Windows message overhead, excluding display presentation.
Repeat after major milestones. Compare ranges on the same machine and rerun
outliers before drawing conclusions.

## Architecture notes

### M1 implementation (2026-12-14)

* The LCL document adapter binds a path at open or workspace change.
  TLspManager owns one TLspSession per adapter class and normalized root.
  Find reuses the binding for editor events. Closing the last binding
  retires the session. The incoming .dev project root is set before its
  source opens. TClangd owns C/C++ extensions, arguments and commands.
  Formatting remains in FormatSupport.
* Each session owns capabilities, encoding, workspace, documents and
  diagnostic state. The workspace answers settings and folder requests.
  Requests flush dirty text and capture local revisions. SynEdit positions
  are converted at the boundary. Layout and debugger positions are unchanged.
* TLspLaunch owns a fresh transport for each attempt. Child creation, pipe
  reads, framing and writes run on workers. Only UI callbacks touch editors.
  Timers run during startup, recovery, pending changes or retirement.
  Detach invalidates receivers before releasing the workspace. Closing
  a tab or changing tools does not wait for the process. Final application
  teardown can still join residual workers. See [the handoff](LSP_HANDOFF.md)
  for ownership, verification and known limitations.

### Historical M0 inspection

Focused M0 audit of 93e04a8 (Lazarus path).

* `LclMain.OpenFile` opens the .dev source **before** assigning the project and
  updating `Server.ProjectDir`. Project changes, compiler selection and builds
  trigger `SettingsChanged` (close and reopen for new compile commands). Resolve
  the intended root before dispatch in M1. Preserve CMake database and
  standalone fallback paths in `ClangdSupport.SendOpen`. Formatting uses
  clang-format separately in `FormatSupport`, including format on save.
* `LclLanguage.TLanguageActions` owns one TClangd and one busy flag. Attach binds
  SynEdit hooks, ReadBuffer gets unsaved text, Current checks path, change stamp
  and caret. `LclEditor.LspCaret` uses UTF-16 offsets and SynEdit byte columns.
  Saved .layout positions also use UTF-16. Convert negotiated wire positions at
  the LSP boundary to keep layout and debugger navigation stable.
* `ClangdSupport` starts on a C-family open. It tracks paths, sent versions and
  dirty buffers (400 ms timer, full text, flush before save). Version resets to
  1 on reopen. Diagnostics check the path but ignore version. Initialization
  uses a null root and discards capabilities. A crash clears versions and
  diagnostics and retries on a subsequent open (three retries). Keep clangd
  discovery, driver allowlist and compile commands separate from shared state.
* `LspClient` handles Content-Length framing, numeric request IDs and owned
  callbacks. Its reader parses off-thread and queues delivery from a locked
  inbox. The writer drains `LspOutbox` (unbounded FIFO, nil sentinel, clear
  only after join). Server requests currently receive null. M1 needs real
  configuration responses, cancellation and stale reply handling. Stop waits
  on the process and joins both workers on the caller, including when changing
  tools. Keep shutdown waits off the interactive path and guard old callbacks.
* `ProcessRun` handles finite commands with a Windows job and synchronized
  completion. `LclDebug` owns a separate GDB job. `DebugReader` delivers MI2
  records with a session number and synchronized EOF. Preserve session checks
  and record ownership when adding DAP later.

The M0 audit made no runtime changes. The M1 tests now cover version skew,
restart and reconfiguration.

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
  debugger UI and portable packaging need complete end-to-end parity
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
  `scripts/build-lazarus.ps1 -Target Core -Toolchains`. 81 assertions passed, including two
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

* Lapis.lpi builds an AMD64 PE32+ program. LclMain.lfm ports the main document
  area, file tree, compiler selector, log and status controls from main.dfm.
  Single C/C++ sources use the selected driver. CMake trees use the existing root
  search, separate build directories, Ninja and File API. F9..F12 drive compile,
  run, compile and run, and rebuild. The run log captures noninteractive output.
  Native menu tests with a Windows-only PATH passed both compiler builds and runs
  of a copied CMake project, original source hash and clean exit. The same checks
  passed in the separate 1.68 GB portable build with vcpkg included.
* EditorTests passed 14 widget checks after fixing loss of final newlines. Tested
  UTF-8, UTF-8 BOM, Windows-1252, LF, CRLF, no final newline, undo/redo, logical
  caret positions and light/dark editor colors. UTF-16 and binary files are refused.
  Mixed line endings are normalized. Theme coverage outside the editor is partial.

* Shared LspClient and ClangdSupport run against clangd 23.1.7. FPC method
  callbacks have per-request ownership and a locked inbound queue. Both the core
  suite (99 checks with -Toolchains) and editor suite (26 checks with -Toolchains)
  passed. Real clangd reported an error at the expected UTF-16 offset after emoji,
  cleared it after a buffer edit and returned all five concurrently requested
  responses (definition, completion, signature, references, workspace edit).
  LCL Search actions use these responses. The menu test now checks clean clangd
  diagnostics after each build, one server per session and shutdown.
  GUI-level completion filtering, triggers, tooltip behavior, rename undo and
  squiggle rendering still need parity tests. Completion currently uses a menu,
  and signature help appears in the status bar.

* Ported FormatSupport with Unicode process paths and SynEdit byte positions.
  The editor suite now passes 32 checks including project style, cursor, Unicode,
  undo, error preservation and unchanged disk content. The application test also
  verified Format on Save. Without a style file the current default is LLVM.
  The widget harness now reports exceptions directly.
  A transient Windows access-denied error occurred during replacement in one run.
  Temporary locks are retried briefly before reporting a failed save.

* ProjectTypes and the LCL .dev reader now drive the existing compiler profiles,
  vcpkg metadata, database writer, clangd and process jobs. The tree lists project
  units and opens them on double-click. Verified header and C source navigation
  on the main form (34 widget checks total), then GCC and Clang builds and runs of LegacyProject.dev via
  the IDE menus. Verified three object files, C and C++ drivers, output, clean
  diagnostics and unchanged SHA-256 for a foreign database. An empty JSON array
  is replaceable under the original ownership rules. The test uses a different
  source file for an actual foreign database.
  Packages.dev passed with both GCC and Clang including separate install markers,
  fmt output, nlohmann-json, the full SHA-256 digest, OpenSSL 3 and clean diagnostics.
  The first Clang run built OpenSSL from cached sources.
  Ordinary executable projects compile sequentially. Custom makefiles are
  supported by the reader but unverified. Resources,
  per-unit build overrides and libraries need further work. The selected profile
  takes precedence over the project index. Project editing and saving remain open.

* FolderSearch runs the existing worker in FPC, handing off batches to the LCL
  results tab through Synchronize. Use Ctrl+Shift+F for folders, open files or
  project units. The editor suite passed 40 checks including Unicode case, UTF-16
  offsets, mask and binary exclusion, whole words, unsaved content, cancellation
  and immediate restart. The native dialog found exactly both includes of
  geometry.h in the mixed project. Result navigation for unnamed files is pending.

* Recovery.pas uses the LCL document list, exact buffer bytes and an exclusive
  lock per session. The default recovery interval is 15 seconds. Pass -c with
  a separate folder to read [Options] RecoveryInterval from devcpp.ini there.
  The default folder is config-lazarus alongside the executable. The recovery
  test terminated the writer after two live timer snapshots, proved a second
  instance skipped the active session, restored the exact named and untitled
  buffers (including CJK and emoji) in the real IDE, declined to save twice
  and verified clean shutdown with no session folder or original file changes.
  Also corrected a spurious CRLF on first insertion into an untitled document.

* GitPanel shares Git discovery, RunGit and the porcelain v2 parser with LCL.
  The Git tab runs commands off the UI thread and uses literal pathspecs.
  The widget suite passed 42 checks, including rename, upstream and conflict
  records. A separate native test created an isolated repository with spaces in
  its path. Verified status rows, staging two files, unstaging, a staged diff,
  both discard choices, committing, clearing the message and two-commit history.
  Git must be on PATH. Branch, stash and network commands are exposed through
  the menu but have not passed their Delphi dialog scenarios. No external remote
  is used by this test. The current diff and history use the Git output pane.
  Reopen editors after externally changing their files. File change detection
  and the original remote management and merge conflict dialogs are pending.
* After an FPC internal exception with incremental compilation, the documented
  build now uses --build-all for project units. A clean IDE and widget build
  passed along with the Git and recovery scenarios.

* GDB/MI2 sessions use the original DebugReader, Unicode environment and process
  handles, a kill-on-close Windows job, LCL watch and output panes and SynEdit
  line markers. F4 toggles a breakpoint, F5 builds with debug info, F6 continues,
  F7 steps over, and Ctrl+L focuses the GDB command field. Standalone and CMake
  native tests with both compiler profiles verified stops at main and line 7,
  print, evaluation, a structure watch, next line, registers, assembly, backtrace
  and process cleanup. Clang borrowed the WinLibs GDB. CPU information is text in
  the debug pane. Breakpoints now follow edits (see below).
  Watches, marks and the command history are not persisted.

* Environment Options and Format Options persist the tool toggles and overrides,
  recovery interval, formatter options, compiler profile and palette. Original
  [Options] and [FormatterClang] key names are used. Reads and writes are local.
  45 widget checks passed, including Unicode and unknown key preservation. The
  running IDE refused invalid paths and short recovery times, applied changes,
  honored disabled clangd on restart, applied format-on-save, cancelled a reset
  without changing settings, then restarted clangd on accepting defaults.
  The mixed project and search checks passed with explicit -c isolation.

## Verification on 2026-12-13

* Compiler output now populates an LCL messages list with line, column, file,
  severity, error counts and double-click/Enter navigation. Four native failure
  scenarios passed. Clang rejected c++99 without treating note as a file. A
  custom make recipe produced a single exit-code-2 fallback. CMake errors
  referenced main.cpp line 7 and the exact failing add_executable line in
  CMakeLists.txt. The Git regression also passed with the new output control.
  Navigation to non-ASCII compiler display columns still needs a specific test.

* Extracted SetOptions from devCFG into shared CompilerOptions.inc. All 26
  AddOption calls are in the original order, with the same 163 choice additions.
  Both index formats are supported. C and C++ dialect flags apply only to matching
  units. FPC core passed 109 checked assertions. Both native mixed-project runs
  verified the driver, -O2, -Wall, -Wextra, -m64, -pipe, -g3 and C++17 selection
  in the compilation database and the actual program output. Invalid choices
  report an error instead of silently selecting a different option. No Delphi
  compiler was run to verify the include. A custom makefile receives the jobs
  flag. Ordinary direct builds are still sequential.

* Project Options exposes the shared switches, compiler and linker arguments
  and program arguments. It updates the affected project keys via a temporary
  file, preserving unrelated bytes and refusing detected concurrent changes.
  The widget suite passed 47 checks, including reopen and external edits. Both
  compiler profiles passed the native dialog, cancel, save, flag and run checks.
  This is not a complete port of all Delphi project property pages.

* PackagesFrm now runs under LCL with a synchronized port loader and method
  callbacks for install, stop and close. Both compiler profiles built and ran
  Packages.dev. Rebuild reused the install. The native dialog enumerated 2,877
  ports, displayed all three installed versions, filtered for zlib, installed it,
  and removed it after confirmation. The first run misreported nlohmann-json
  3.12.0#2 as #2 in the catalog. An explicitly typed version key array fixed
  the lookup. The new failing regression now passes with all 110 core checks.
  Stop during installation and closing during catalog load need separate tests.

* Environment Options validates a vcpkg folder and saves the VcpkgPath key.
  The dialog and both builders share the same resolver. Invalid path, restart,
  Cancel and Defaults passed. The CMake manifest fixture built and ran with
  GCC and Clang under a Windows-only PATH, producing separate CMake caches,
  compile databases, fmt headers and greet.exe, with clean clangd diagnostics.

* SynEdit now offers a nonblocking member list after dot, arrow or scope access
  and an argument tip after opening parentheses or commas. Record the document
  version in OnChange because SynEdit increments it after OnCommandProcessed.
  The checked widget suite passed 71 assertions. GCC and Clang profiles both
  completed shapes.front().height, filtered the list, accepted with Enter,
  dismissed with Escape and rejected stale results. The original area example
  passed implementation lookup, three ordered references, two-file rename,
  per-file undo, disk preservation and the scale argument tip. The native Dev
  fixture passed both compiler runs, search, foreign database and format checks.
  The completion UI then displayed the first signature only (overloads cycle since the
  stabilization pass).

* Run now opens a Windows console by default. The original ConsolePauser has a
  Lazarus build path for wide command lines, direct key input and propagation of
  the target exit code. Environment Options controls pausing and optional
  noninteractive capture to Compile Log. The console fixture exercised Windows
  console input and output, cancellation during pause and exit code 23 in both
  modes. The portable copy passed these checks as well as CMake, both mixed
  project configurations, core and widgets.

* The full test-migration.ps1 -Portable -IncludeVcpkg run against the bc143f6
  binaries passed all 14 groups, including 110 core checks, 71 widget checks
  and 12 application scenarios. This run predates the separate CPU window.
  These groups do not correspond one for one to the original 47 IDE cases.

* CPU Window now displays registers, selected instruction, disassembly and
  MI stack frames. The function field accepts Enter and the frame list follows
  source locations. Standalone and CMake debug tests with GCC and Clang checked
  RIP, main at line 8, assembly, the syntax change from AT&T to Intel across
  restarts, Next Instruction, and GDB and target cleanup. The first run exposed
  a missing preference save, now fixed. Named function entry, frame clicks and
  clipboard actions need further coverage. The code view is read-only.

* Shared the GitPanel branch chooser with LCL. History includes decorations,
  subject, author, date and --follow for a single selected tracked file.
  A disposable local repo passed branch selection, creation, refusal to
  overwrite a conflicting edit, switching, reload of an open source, current
  and unmerged branch protection, cancellation and merged branch deletion.
  Changed files reload after Git operations when the buffer is clean. Save
  checks for external modifications before replacing a file. The widget suite
  passed 89 checks, including initial, saved and externally edited disk states
  for every existing round-trip case. History still uses the output tab.

* Original GitDialogs diff, remote and stash forms now build with LCL. The
  native Git fixture passed owner-drawn diff list population, previous Git
  scenarios, stash save and pop with file contents checked, remote addition,
  fetch and both removal responses using a second local repository. There was
  no external remote or push in the fixture. Pull, push and cancellation during
  remote work have not been exercised through these dialogs.

* The shared GitPanel merge chooser omits the current branch and symbolic
  aliases. The Git test passed cancellation, selection count and refusal when
  tracked edits were present, along with all preceding cases. The implementation
  reads MERGE_MSG via git-path, checks conflict markers when staging and offers
  abort with confirmation. No merge or abort was performed. These final paths
  remain unverified.

### Theme checkpoint

* LclPalette loads all 16 original palettes with 22 entries each from
  DefaultFiles.rc via LapisPalette.rc. The resource guard keeps the Delphi
  defaults intact. The build passes cpp explicitly to windres to avoid a
  stalled preprocessor. The IDE embeds a DPI-aware common controls manifest.
* Environment Options synchronizes styles 9 and 10 with the editor and status
  colors. Editor Options allows an independent palette, font size, right edge,
  tab width, spaces and auto-indent. A static text status control avoids the
  intermittent gray background seen with native owner drawing.
* The Win64 build, 107 widget checks and test-options.ps1 passed. The new
  test-theme.ps1 shares the Delphi driver's ThemeShot helper. All six pixel
  checks passed on both the development and portable executables, covering
  initial light colors, an independent dark editor, dark UI, restart, return
  to light and neutral Windows colors. The regression runner includes this test.
* Only the changed executables, manifest and notes were refreshed in the
  existing `dist\Lapis++-Lazarus` stage. Binary and manifest hashes matched.
  All six changed PowerShell scripts parsed cleanly. A fresh package build,
  the full updated regression run and a Delphi rerun remain unverified.

### New Project checkpoint

* File > New Project ports NewProjectFrm and actNewProjectExecute. The dialog
  lists every `Templates\*.template` with units, in file order, with the
  original English captions (name, C or C++ project, make default language).
  The default language is the original `[Options] DefCpp` key. With a project
  open it asks "Close X and start new project?" and then saves through a save
  dialog with overwrite prompt. File > Close Project asks about modified
  project files and closes them.
* Behaviour difference: the Delphi IDE keeps new units in unsaved editors. The
  LCL version writes the units and the .dev at once (`ProjectTemplates.pas`),
  so the project opens through the same .dev reader and can be built at once.
  Existing unit files are never replaced: one conflict writes nothing and shows
  the list. Units are written with CREATE_NEW, the .dev through a temporary file.
  Blank template unit names (Empty Project) become main.c/main.cpp. Template
  icons are not copied (no resource build yet).
* Core tests (102 without toolchains) cover the template list, C++ and C console
  projects, the DLL template's compiler flags, the Empty template, protection of
  an existing unit including a second-unit conflict, replacement of an existing
  .dev, a missing folder and a wrong extension, and loading by TDevProject.
* `test-lcl.ps1 -Fixture NewProject` (helper `test-newproject.ps1`, regression
  group `new-project`) drives the real dialogs, including the native save and
  open dialogs. Passed: cancel in the template dialog and in the save dialog
  with no files written; refusal with an existing main.cpp left unchanged;
  creation of "Lapis New.dev" (space in name) with the template text; Close
  Project; reopening through File > Open; declining to close the open project;
  GCC and Clang build and run; the expected clangd unused-include note only;
  format on save; clean exit. The project tree is drawn by LCL, so the test
  checks the project tab caption instead of tree items.
* Not verified: the C variant and other templates through the UI (core only),
  overwriting an existing .dev through the dialog, and non-ASCII project names.
  GUI, DLL and static-library templates are created but library builds and
  resources are still unsupported by the LCL builder.

### Project Options checkpoint

* Project > Project Options has the ProjectOptionsFrm pages: General (name,
  type, icon, XP themes, default language), Files (per-unit compile, link, C++,
  priority and override command), Compiler (the profile options), Parameters
  (extra C, C++ and linker options, program arguments), Directories (library,
  include and resource folders, one per line instead of Delphi's list editor),
  Output (executable and object folders, output name override, log file),
  Makefile (custom makefile and make includes) and Version Info.
* `TDevProject.SaveOptions` compares every field with the loaded project and
  rewrites only changed keys through `SetIniKey` (any section; a missing
  `[VersionInfo]` is appended), so unknown keys and formatting survive. Lists use
  Delphi's `TStrings.DelimitedText` encoding (`;`, quoted paths with spaces);
  the reader no longer strips quotes, which also fixes include and library paths
  with spaces written by the Delphi IDE.
* Tests: 7 core checks (`ProjectOptions`: quoted lists, no-op save, type, name,
  libraries, version info, output override, unit flags, missing section); the
  `project-options` UI scenario still edits the compiler options, and
  `new-project` turns on XP themes and version info through the dialog, then
  checks that the IDE-built exe carries the manifest and FILEVERSION 1.0.0.0.
* Icons are not tested. Make includes and the compiler log are now used (see
  [Makefile mode and build log](#makefile-mode-and-build-log)).

### Project targets checkpoint

* `TDevProject.Plan` builds every project type. Static libraries (`Type=2`,
  `<name>.a`) run `ar r` on a fresh archive; DLLs (`Type=3`) link with
  `-shared` and write `lib<name>.def` and `lib<name>.a` like
  CreateDynamicMakeFile. `--add-stdcall-alias` is passed to GNU ld only,
  because lld rejects it (it only affects 32-bit stdcall exports).
* `WritePrivateResource` ports BuildPrivateResource: `<project>_private.rc`
  (spaces become `_`) includes the compiled `.rc` units, the icon, the XP
  manifest line and VERSIONINFO; `<project>_private.h` holds the `VER_*` defines;
  `<target>.Manifest` is written or removed. Files are rewritten only when the
  text changes. windres (`-F pe-i386` for 32-bit targets, `--include-dir` for
  ResourceIncludes) writes a COFF `.res` into the object folder, which is linked
  into programs and DLLs (not into static libraries).
* Run and Debug of a DLL start `HostApplication` in its folder; a static library
  reports "Project is not executable" (Compiler.Run messages).
* Execute > Parameters (ParamsFrm) edits the project's `CommandLine` and, for DLL
  projects, `HostApplication` (written with the same key-preserving writer), or
  the run arguments of single files for the session.
* Tests: toolchain core checks with both GCC and Clang build a DLL whose
  ProductName is read back with GetFileVersionInfo, a program that loads it,
  reads its own `.rc` string table and `VER_STRING` and embeds the manifest, and
  a static library listed with `ar t` (167 checks with toolchains at that
  point). The `new-project` UI scenario checks Execute > Parameters.
* Not verified: icons (no fixture `.ico`), 32-bit targets and debugging a DLL
  through its host.

### Project units checkpoint

* Project > Add to Project (multi-select open dialog) and Remove from Project
  (multi-select list, `LclProjectUnits.pas`) port actProjectAdd/RemoveExecute.
  `TDevProject.AddUnits`/`RemoveUnit` rewrite only the `[UnitN]` sections and
  `UnitCount`: units are renumbered in section order, new units get the
  TProject.AddUnit flags (sources and headers compile and link, `.rc` files
  compile only, other files are listed only, CompileCpp follows the project
  language) and every other section, key and line ending keeps its text. Writes
  are atomic and refuse a project changed on disk since it was read.
* Differences: removing a unit closes its editor, asking first if it is modified (it
  was left open until the stabilization pass; the Delphi IDE force-closed it); the last unit cannot be removed;
  duplicates are refused. New units go into the virtual folder selected in the
  project tree (Add to Project from the tree's context menu), otherwise the root.
* Tests: core checks (`ProjectUnits`) and the `new-project` UI scenario
  (adds `helper.h`, removes it again, the file stays on disk).

### In-editor Find and Replace

* Search > Find (Ctrl+F), Replace (Ctrl+R) and Search Again (F3) port the
  find and replace pages of FindFrm and actSearchAgain (`LclSearch.pas`).
  Options: case sensitive, whole words, prompt on replace (Yes, No, Cancel,
  All like TEditor.EditorReplaceText), direction, global or selected-only scope
  and origin from cursor or entire scope. Search Again repeats forwards from
  the cursor. A one-line selection fills the search text. Missing text shows
  the original "Search string '...' not found" message and the status line.
  Find and replace histories last for the session; the Delphi IDE stored the
  option defaults in devcpp.ini, the LCL version does not yet.
* LCL SynEdit moves the caret to the end of the searched range when nothing is
  found; RunSearch restores the caret and selection like the Delphi editor.
* Widget checks (75 without toolchains): forward continuation without wrap,
  case and whole words, backward search, replacement of a selected match,
  replace all within a selection, whole-word replace all, the console template
  with the caret at the end, blank text, missing text keeping the caret, and
  UTF-8 byte positions. The `new-project` UI scenario opens both dialogs,
  answers the not-found message, replaces `return 0` with `return 7` in the
  entire scope, then saves, builds and runs to exit code 7.
* Not verified: the replace prompt through the UI (modal per match) and Find in
  Files' replace mode, which the LCL Find in Files dialog does not offer.
* The widget suite now clicks menu items by caption (`MenuPath`), so inserting
  menu entries no longer shifts the items the tests use.

### Makefile mode and build log

* Custom unit build commands (`OverrideBuildCmd`/`BuildCmd`, `<CRTAB>` becomes a
  newline plus tab) and make includes (`MakeIncludes`) are built like Delphi's
  Makefile.win. `TDevProject.Plan` still builds ordinary projects with direct
  compiler commands. With a make include, or a compiled unit with a non-empty
  override command, it writes `Makefile.win` next to the .dev instead, with the
  original variables (`CPP`, `CC`, `WINDRES`, `OBJ`, `LINKOBJ`, `LIBS`, `INCS`,
  `CXXINCS`, `BIN`, `CXXFLAGS`, `CFLAGS`, `DEL`), the phony targets `all-before`
  and `all-after`, the include lines and a `clean` rule. It then runs
  `mingw32-make -B -f Makefile.win all` from the profile's bin folder. Resource
  and private-resource steps, DLL and static-library link lines are the same as
  in direct mode. Syntax-only and assembly output are refused in this mode.
* Project Options > Output > compiler log autosave (`LogOutputEnabled`,
  `LogOutput`) works like TProject.SaveToLog. After each compile or rebuild of a
  project, the IDE appends the raw build output to `Raw Build Output.txt` and
  the messages list (tab-separated) to `Formatted Compiler Output.txt`, each with
  a "Creating log..." or "Appending to log..." timestamp header. The formatted
  file is only written when there are messages. Run-only actions are not logged.
* Tests: toolchain core checks with GCC and Clang build a project whose
  `custom.cpp` uses a custom command defining `CUSTOM_VALUE=41` and writing a
  marker file, plus an included `extra.mak` whose `all-after` rule writes another
  marker. The program prints 42. The `new-project` UI scenario turns on log
  autosave in Project Options and checks that three IDE builds created and then
  appended to the raw log.

### Virtual folders

* The project tree shows `[Project] Folders` (comma-separated, `/` for nested
  folders) and each unit's `Folder` key, like TProject.RebuildNodes, with
  folders created on demand when only a unit names them. Double-click opens a
  unit inside a folder and does nothing on a folder.
* The tree's context menu has Add to Project and Remove from Project, plus New
  Folder (inside the selected folder), Rename Folder (subfolders and units
  follow), Remove Folder (its units move to the parent folder, and no file is
  deleted) and Move to Folder (a list chooser instead of Delphi's drag and drop).
  `TDevProject.SaveFolders` writes only the changed `Folders` and `Folder` keys
  with the same atomic, key-preserving writer.
* Tests: core `VirtualFolders` (load, add into a folder, rename with
  subfolders, rename collision refused, remove handing units to the parent, save
  and reload, exact keys on disk) and widget checks for nested folder nodes and
  double-click. The context menu itself is not driven by a UI test.

### Editor and compiler preferences

* Editor Options adds Show line numbers, Highlight current line (both on by
  default) and Insert matching brackets and quotes (on for new settings files since the
  stabilization pass; original
  keys `ShowLineNumbers`, `HighCurrLine`, `InsertMatchingBracket`). Matching
  inserts `)`, `]`, `}`, `"` or `'` only before a blank or a closer, never after
  a word character or backslash for quotes. Typing a closer over the same
  character steps past it.
* A new Compiler page holds "Add to compiler command" and "Add to linker
  command" (`[Compiler] AddToCompiler`/`AddToLinker`), applied with every
  compiler profile to single-file builds and to .dev projects (direct and
  Makefile mode). This replaces the per-compiler-set fields of Delphi's Compiler
  Options. CMake projects take their flags from CMakeLists.txt.
* Tests: widget checks for the preference round trip and six bracket cases;
  toolchain core checks that a project gets `-DADDED_VALUE=5` and a linker
  option with GCC and Clang.

### Daily-use checkpoint verification (2026-12-13)

* Development build: core 125 checks (187 with toolchains), widgets 85,
  `test-migration.ps1 -IncludeVcpkg` 17/17 groups. `test-options.ps1` now also
  sets both compiler command fields and bracket matching through the dialog and
  checks that Defaults clears them. Environment Options creates the window
  handles of every page up front, as Project Options does, so controls on
  unvisited pages can be reached.
* Portable package rebuilt from scratch with
  `scripts\make-portable.ps1 -Lazarus -IncludeVcpkg` into a new
  `dist\Lapis++-Lazarus` (the previous stage was moved aside, not reused), then
  `test-migration.ps1 -Portable -IncludeVcpkg` passed all 16 portable groups
  against it (the IDE build group is skipped in portable mode). The packaged
  devcpp.exe is byte-identical to the tested development build.

### External file changes

* Every open file is checked once a second and when Lapis++ is activated
  (`TMainForm.CheckDiskChanges`). The check reads size and write time, and hashes
  the file only when they change, so rewriting identical bytes is not a change.
  Checks are skipped while a modal dialog is open.
* A clean buffer reloads silently, keeping the caret and scroll position. A
  modified buffer asks "File changed" with Reload or Keep mine. After Keep mine,
  that disk version is not asked about again, and saving still asks before
  overwriting it. A deleted or renamed file asks "File removed" with Keep open as
  unsaved (the tab is marked modified, so Save writes it back) or Close (asks to
  save first if modified). A rename is handled as a removal: the editor does not
  follow the file to its new name. The Git panel's reload after Git commands is
  unchanged.
* Tests: widget `ExternalChanges` (8 checks; all 7 behaviour checks failed with the
  monitor disabled) covers reload, identical rewrite, Keep mine asked once, save
  protection, Reload, rename kept and delete closed through a prompt hook
  (`DiskPrompt`). The new regression group `external` (`test-external.ps1`)
  drives the real dialogs in the IDE: silent reload, Keep open as unsaved, Close,
  the overwrite warning and saving the kept buffer back. The modified-buffer
  prompt is only tested through the hook, because the UI test cannot type into
  SynEdit.
* Verification: the full regression with the new `external` group passed 17 of 18.
  `git` failed because a silent reload called `EditorPageChanged`, which restarted
  the Git status refresh, so the test's Branches command found Git busy. The monitor
  now updates the page only after closing an editor. After that fix, `git` (9
  checks), `external` and widgets (94) passed on their own. The full regression was
  not repeated after the fix, and the portable package was not rebuilt.

### Breakpoints follow edits

* `TDebugController` keeps `TBreakpoint` objects (Id, Path, current Line, GDB
  Number) instead of `file:line` keys. Each editor's `TextView` edit events move
  them with the TSynEditMarkList rules: a line break moves the lines below it, and
  the line itself when the break is at column 1; a deleted or joined line moves
  its breakpoint onto the line it joins; two breakpoints that end up on one line
  are merged. Undo and redo send the same events.
* While debugging, the binary keeps the line numbers it was built with. For each
  file edited during the session, `TLineMap` maps GDB lines to current lines. The
  execution point and caret use it after each stop, and new breakpoints and Run to
  Cursor send the GDB line. The maps are cleared at Start (the program was just
  built from the saved files) and at Stop.
* Edit events may come from any view in the editor's chain (the trailing-space
  trimmer sends line breaks itself), so `IsEditorText` walks `NextLines` down to
  the buffer.
* Tests: widget `BreakpointEdits` (9 checks: Enter above, Enter at column 1,
  Enter inside, delete line, Backspace join, two joined, undo, closed file; 8
  failed with the edit handler disabled). `test-debug.ps1`, standalone and CMake
  with GCC and Clang: while stopped, press Enter above `main` (a real key
  sent to the focused SynEdit), set a breakpoint on editor line 10, continue, and
  check that GDB reports line 9, Go to Line offers 10 (the execution point), and
  Undo leaves a clean buffer.

### Debugger session state

* `LclDebugState` reads and rewrites only a `[Debugger]` section; all other lines
  of the file are kept (atomic replace, the file's line endings). Keys:
  `BreakpointN=line,path`, `WatchN=expr`, `CommandN=text` (last 50 commands).
* A project's state goes in its `.layout` sidecar, never the `.dev`; paths inside
  the project folder are stored relative. A file opened without a project keeps
  its state in `<config>\debug\<md5 of the lower-case path>.ini`, so nothing is
  written next to it. The `.layout` holds personal state: projects in Git should
  ignore `*.layout` (Git > Initialize Repository adds it to `.gitignore`).
* Watches and history belong to the open project, otherwise to the active file
  (`TMainForm.SetDebugOwner`, not while debugging). Breakpoints of every open
  single file load when it opens. State is saved when an editor or the project
  closes, when the owner changes and on exit. The project section is written only
  after the project's state was loaded, so opening a project never wipes it.
* Loading skips bad lines, missing files, files outside the project, duplicates and
  lines past the end of an open buffer. Unreadable files act as empty; a failed
  save is reported in the status bar.
* The GDB field recalls history with Up and Down.
* Tests: widget `DebugPersistence` (config-folder file, restore after a restart,
  invalid entries skipped and other sections kept, project state in `.layout` with
  the `.dev` unchanged, restore after a restart). `test-debug.ps1` checks the saved
  file after exit for both profiles, standalone and CMake, then removes it so each
  profile starts fresh.

## Dark style

`LclDarkPaint.pas` paints what the native dark theme (SetWindowTheme DarkMode_Explorer,
DWM title bars) leaves light. Only documented Win32 APIs are used, loaded at run time:
comctl32 window subclassing (SetWindowSubclass/DefSubclassProc), SetMenuInfo,
GetMenuBarInfo, GetComboBoxInfo and uxtheme part drawing. Nothing is used when a
function is missing; light styles remove every subclass and owner-draw handler.

* Menus: LCL already makes every menu item owner-drawn; `DarkMenu` sets the menu's
  `OnDrawItem` (bar and popups: hover, disabled, separators, check and radio marks,
  shortcut text, submenu arrows) and a dark menu background. Keyboard navigation,
  accelerators and screen readers still use the native menu.
* Tab controls: headers (selected, hot, focus rectangle) and the page background.
  LCL tab pages draw their background from the tab control, so pages are dark too,
  and their labels use the dark text colour.
* Combo boxes: the closed box (frame, arrow, text; hot and focused frame) and the
  dropdown list (WM_CTLCOLORLISTBOX).
* Check boxes and radio buttons draw their caption themselves (the dark theme draws
  them black); the glyph is the theme's own, in every state. Group boxes draw their
  frame and caption.
* Edit, list, tree and editor borders, the corner between two scroll bars and the
  light line under the menu bar.
* Message boxes: Windows task dialogs cannot be dark, so in the dark style
  `LclPrompt.MessageDlg` shows LCL's own message form (same buttons, default button,
  result). Other styles keep the native dialog.
* Subclass handlers must pass WM_ERASEBKGND on to the next handler: LCL pops an
  internal stack there, and skipping it left the status bar and toolbar light.
* Tests: `test-theme.ps1` checks the toolbar combo, an open menu, the options
  dialog's page, tab header and list, Find dialog captions (bright pixel counts) and
  the dark message form, in all three styles and after a restart; the light styles
  must stay light. `LAPIS_THEME_SHOTS=<folder>` saves a picture of the message form.

## Code folding and editor layout

* `LclCppFold.TSynLapisCppSyn` is a SynEdit fold highlighter around SynEdit's own C++
  tokenizer (TSynCppSyn has no folding): tokens and colours are unchanged. Folds:
  braces (functions, classes, namespaces, nested blocks), `/* */` comments over more
  than one line, `#if`/`#ifdef`/`#ifndef` with each `#elif`/`#else` branch folding on
  its own up to `#endif`, and `#pragma region`/`#pragma endregion`. Braces in strings,
  characters and comments do not count. Ranges are recomputed by SynEdit after every
  edit, undo and redo.
* The gutter shows SynEdit's fold markers. Edit > Collapse All (Alt+Shift+1, SynEdit's
  own key), Uncollapse All (Alt+Shift+0), Collapse/Uncollapse Current Block
  (Ctrl+Shift+- and Ctrl+Shift+=; SynEdit's Alt+Shift+-/+ map to other keys).
* Saved state: projects use Delphi's `.layout` sections, `[Editors]` `Order` (open
  units, tab order) and `Focused`, and `[Editor_N]` `CursorCol` (UTF-16, as Delphi),
  `CursorRow`, `TopLine`, `LeftChar` for unit N, plus `FoldState` (SynEdit's text
  form; Delphi ignores it). Opening a project reopens its units; a Delphi-written
  layout opens the same way. Other files keep `[Editor]` in their config-folder state
  file (created only once there is a caret position or fold to keep). Saved folds
  apply only where the same blocks still exist; a reload from disk keeps them.
  Fold ranges are scanned before folding, because SynEdit scans a never-shown tab
  only from an idle handler.
* Tests: widget `Folding` (ranges for every construct, edit/undo/redo, commands,
  fold state on the same and on changed text, damaged state, reload) and
  `EditorLayout` (a Delphi layout reopens units, focus and a UTF-16 caret; layout and
  folds saved on project close and restored; single-file folds; shorter files).

## Compiler sets

Tools > Compiler Options edits each detected toolchain like Delphi's compiler sets:
General (extra compiler and linker commands for this set only, after the IDE-wide ones
in Environment Options > Compiler), Directories (binaries, libraries, C includes, C++
includes; one per line) and Programs (gcc, g++, make, gdb, windres, gprof file names).

* Stored in the Lazarus `devcpp.ini` as `[CompilerSet <toolchain folder>]` with
  Delphi's `[CompilerSets_N]` keys (`gcc`, `gpp`, `make`, `gdb`, `windres`, `gprof`,
  `Bins`, `Lib`, `C`, `Cpp`, `CompOpt`, `LinkOpt`, `CompAdd`, `LinkAdd`); folders
  inside the IDE folder are written as `%path%\`. The folder name keys the section, so
  a missing toolchain never shifts another's settings.
* Programs are searched in the binary folders in order and the folders go first on
  PATH for builds and GDB. The toolchain's own folder always stays first. C and C++
  include folders become `-I`, library folders `-L`, for single files and .dev projects
  (CMake projects use their CMakeLists.txt).
* OK refuses missing compilers (nothing is changed or saved) and warns about other
  missing programs of the sets that were changed. Stored settings whose compilers are
  missing fall back to the defaults with a message in the compile log.
* Tests: core `ProfileSettings` (Delphi keys, `%path%`, order, CompAdd, flags, refusal,
  defaults) and a .dev build with a set include folder, library folder and command on
  both toolchains; `test-options.ps1` refuses a missing compiler, saves an include
  folder, compiles a file that needs it, and checks restart, Defaults and Cancel.

## Breakpoints in changed files

Each breakpoint keeps the text of its line (`BreakpointLineN` next to `BreakpointN` in
`[Debugger]`; older builds ignore it). When the file was changed outside the IDE, on
reload or when saved breakpoints load, a breakpoint stays only where that text is: on
its own line, or on the one line that has it now. If the text is gone or on more than
one line, the breakpoint is removed and the Debug pane and status bar say which and why.
It is never put on another statement. State saved before this has no line text and
loads by line number as before. Tests: widget `ExternalBreakpoints`; `test-debug.ps1`
now also checks Up/Down recall in the GDB field and compares only `[Debugger]`.

## Menu commands

Ported from Delphi's main form, with Delphi's shortcuts (tests: widget `FileCommands`,
`EditCommands`, `WindowCommands`; core syntax check and clean on both toolchains).

* File: Reopen (Delphi's `[History]` in devcpp.ini, `0=path`...; a file joins the list
  when closed and leaves it when opened; projects first; `[Options] MRUMax`, default 15;
  Clear History), Save All (Ctrl+Shift+S; Save As has no key, as in Delphi), Close All
  (Ctrl+Shift+W), Close All Except This, Open Containing Folder (Ctrl+B, Explorer).
* Edit: Comment (Ctrl+.), Uncomment (Ctrl+,), Toggle Comment (Ctrl+/), Toggle Inline
  Comment (Ctrl+;), Indent and Unindent (Tab and Shift+Tab stay the editor's keys and
  are shown only), Delete Line (Ctrl+D), Duplicate Line (Ctrl+E), Move Selection Up/Down
  (Ctrl+Shift+Up/Down; SynEdit's own command refuses the line before the last, so
  `TEditor.MoveLines` does it), Toggle and Goto Bookmark 1-9 (SynEdit's Ctrl+Shift+n and
  Ctrl+n). Each comment or move is one undo step.
* Search: Search Again Backwards (Shift+F3).
* Execute: Syntax Check Current File (Ctrl+F9; `-fsyntax-only` with the project's
  include folders and options, or the compiler set's for single files; not for CMake
  projects) and Clean (deletes exactly the objects, resource and target a .dev build
  writes, the single file's .exe, or `cmake --build --target clean`).
* Window: Next (Ctrl+Tab), Previous (Ctrl+Shift+Tab), Swap Header/Source (Ctrl+Q; same
  name in the folder, then project units elsewhere).
* Help: About (version, the Dev-C++ origin, licence, compiler sets).
* Project > New Unit, and File > New Source File with a project open ("Add new file to the
  current project?", as Delphi): asks for the file name (the next free `untitledN.cpp`, or
  `.c` for C projects, in the project folder), creates it empty unless it exists (an
  existing file is added unchanged), adds it to the selected virtual folder and opens it.
* Dropping files on the main window opens them; when a `.dev` is among them only the
  first project opens, as Delphi's OpenFileList. Folders are skipped.
* Window position: the main window's size, place and maximized state, and the widths of
  the project panel and messages panel, are saved on exit and restored, in Delphi's keys
  (`[Options.WindowState]` Left/Top/Right/Bottom/ShowCmd/Flags from GetWindowPlacement,
  `[Options]` ProjectWidth/OutputHeight). A placement off every monitor is ignored;
  panels are at most half the window. Applied when the form first shows, in the window's
  own pixels, so LCL's DPI scaling does not grow them at each start (`test-window.ps1`).
* Context menus: the editor's (Undo, Redo, clipboard, Select All, Insert, Toggle Comment,
  Goto Declaration/Implementation, Find References, Rename Symbol, Toggle Breakpoint, Add
  Watch, Swap Header/Source, Open Containing Folder) copies the main menu's items when it
  opens, so both share handlers, state and templates; keys are shown in its captions
  only. The Messages list has Delphi's Copy (Ctrl+C, the selected rows), Copy All
  (Ctrl+Shift+C), Save All and Clear; rows are tab-separated as in the saved build log.
  Both follow the dark style.
* Edit > Insert: Date/Time, Comment Header and the code templates of Delphi's
  `codeinsertion.ini` (same file and format: one section per template with spaces as `_`,
  `Desc`, `Line` with lines joined by `$_` and `*|*` for the caret, `Sep` for the menu
  separators). A missing file gets Delphi's fifteen default templates. Insert replaces the
  selection as one undo step. Insert > Code Templates edits the list (menu text, section,
  description, code; menu texts must be unique and free of `_`, `[` and `]`, as the file
  keys them).
* Editor Options > Colors: Delphi's per-token list (assembler, comment, identifier,
  illegal character, number, preprocessor, reserved word, space, string, symbol) with
  foreground, background, bold, italic and underline, over the scheme of the Editor page,
  with a preview. Changes are saved in `[Editor.TokenStyles]` with Delphi's
  `[Editor.Syntax]` key names and value form (`$00BBGGRR, clNone, 1, 0, 0`); only the
  tokens that differ from the scheme are written. A separate section, because Delphi's
  `[Editor.Syntax]` holds a whole scheme and would otherwise override the Lazarus scheme of
  configurations that both IDEs used. Choosing a scheme (or View > Light/Dark) starts over
  without changes, as choosing a scheme did in Delphi. A damaged entry is ignored.
* Not ported (beyond the scheme and per-token colors: gutter, selection and breakpoint line colors stay the scheme's): Print and Printer Setup (Delphi used SynEdit's TSynEditPrint, which Lazarus
  SynEdit does not have; Printer4Lazarus is bundled, so a page renderer could be added), export to HTML/RTF/TeX, Goto Function, the To-Do list, class browser
  actions, Full Screen, Configure Tools and Shortcuts, Attach to Process, profiling.

## Known limitations

Things a daily user will notice, in rough order of impact:

* **Look and feel.** Dark style: the open/save dialogs, the font chooser and other
  system common dialogs stay light (they are Windows' own windows); the CPU window's
  tables and the status bar panels use LCL colours. Code completion is a popup menu.
* **Editor.** Editor Options > Colors covers the ten highlighter tokens; the gutter,
  selection, breakpoint and error line colours stay the scheme's. No printing (Delphi
  used TSynEditPrint, which Lazarus SynEdit lacks). Code templates have no per-template
  keyboard shortcut (Delphi had none either).
* **Menus.** Not ported: Goto Function, the To-Do list, Full Screen, Configure Tools,
  Configure Shortcuts, File Properties, export to HTML/RTF/TeX, Attach to Process and
  Check for Updates.
* **Projects.** Moving units between virtual folders uses a chooser, not drag and
  drop. Project icons, 32-bit targets
  and debugging a DLL through its host application are built but not tested.
  In Makefile mode (custom unit commands or make includes) syntax-only and
  assembly output are refused, and the generated Makefile.win is always rebuilt
  with `-B`.
* **Compiler settings.** Sets are detected from the bundled `Toolchains` folder only;
  Delphi's option presets per set and adding a set from another folder are missing.
* **Search.** Find in Files has no replace mode. The replace confirmation prompt is
  not driven by a UI test.
* **Git.** Tests use local disposable repositories only (no network remotes).
* **External changes.** A file renamed outside the IDE is treated as removed;
  the editor does not follow the new name.
* **Not ported.** Translations (English only), the Delphi help, the update
  checker, profiling, the class browser and Spiderweb. Python status is above.
* **Distribution.** The portable package is a development stage: review the
  redistribution licences of the SDK, toolchains and vcpkg before sharing it.

## Delphi status

Lazarus is the primary implementation; Delphi is kept as source only.
State on 2026-12-13, not further investigated by decision:

* Fixed so Delphi compiles again: CMakeSupport used an FPC-only `SysUtils.`
  qualifier; DebugReader called `Start` inside the thread constructor (Delphi
  raised "Cannot call Start on a running or suspended thread" when debugging),
  now `{$IFDEF FPC}` only; `scripts\compile-resources.ps1` produced empty
  32-byte .RES files from a path containing a dot (this worktree lies under
  `.codex`; brcc32 truncates at the first dot). It now runs brcc32 from the 8.3
  path and fails on empty output. test-ide.ps1 defined `LapisShot` twice with
  different members, which crashed the run after a failing case.
* Last full `tests\ide\test-ide.ps1` run on this branch: all cases passed except
  `theme`, `settings` and `themesync` (palette colours, a stored settings value).
  The same three passed with the `modernization` executable. The branch exe had
  been linked once against the empty .RES files; a forced relink was not
  retested. The `settings` difference is unexplained. Treat these as open
  Delphi-only issues.

## Remaining work

* Remaining dialogs (see Known limitations > Menus) and translations: the LCL IDE is
  English only; Delphi's `Lang\*.lng` files are shipped but not read by it.
* Printing: a page renderer over Printer4Lazarus (bundled) would replace Delphi's
  TSynEditPrint.
* Keep destructive scenarios confined to disposable fixtures and avoid network writes
  in tests.
* Map remaining Delphi IDE cases to LCL tests (the Delphi driver itself is no
  longer a release gate). Review redistribution licenses before release. This is
  a development checkpoint with incomplete feature parity.

## Multiple Python folders

File > Open Folder adds a folder to the existing tree. New Python Project
and opening a recent lapis-project.json also add a folder. Opening an
already open folder selects its entry editor without adding another node.
Each folder retains its own project configuration, source list and tree
nodes. C++ .dev projects remain available alongside them.

The active Python editor's open folder takes priority. If the editor does
not belong to an open Python folder, the selected Python tree node supplies
the folder. Commands requiring a folder explain when none is selected.
Run starts the selected project's configured entry point with that root's
personal interpreter and arguments. Run Current Python File uses the active
editor. Set Python Entry Point saves the active file's path to its own
project file. Close Folder prompts for modified Python files belonging to
that folder, closes those editors and retires only that root's server.
Cancellation leaves the folder open.

At this checkpoint activation rescanned every open folder. The subsequent
[project management follow-up](#python-project-management-follow-up) adds
background notifications and explicit relocation recovery. Personal settings
remain in per-root user configuration. The shareable project file contains
the entry and an optional relative interpreter hint.

Verification on 2026-12-15 used disposable paths with spaces and Unicode.
`tests\lazarus\test-python.ps1 -ProjectsOnly` passed with 91 PASS
lines and no failures, covering project selection, independent execution,
close cancellation, refresh, reopening, mixed C++ compilation and Pyright
session isolation. The full
`tests\lazarus\test-migration.ps1 -IncludeVcpkg -IncludePython` exited 0
with 21/21 scenarios, 262 core checks, 482 widget PASS lines and 155 Python
live PASS lines, with no failures. Logs are in
`third_party\out\regression-e316f9546b7a48a5835ae8fa7bd7c1eb` and remain
uncommitted. M4 has not started.

## Python project management follow-up

Each open folder owns a Windows directory notification worker. It watches
file and directory names recursively, ignores excluded environments and cache
directories, and coalesces relevant changes for 400 ms, with a two-second
maximum delay during a burst. The worker scans off the UI thread. The UI
takes completed snapshots on its existing one-second timer and changes only
affected Python nodes, preserving other selections and expanded nodes.
Closing a folder or the IDE signals its worker and releases it after pending
I/O completes. A missing or inaccessible root retains its last good tree and
reports the problem. The worker retries after five seconds.

The existing project limit of 5,000 source files remains. The filesystem must
support Windows directory notifications. If notifications cannot be opened,
the IDE reports the problem and retries. Large initial folder scans still occur
when opening a folder. Open buffers continue to use the existing disk-change
prompts.

Personal settings remain keyed by absolute root. A usable explicitly selected
interpreter takes priority. Otherwise the IDE can suggest a local .venv or
the project's validated relative hint. Discovery checks paths and the virtual
environment's base directory without running an interpreter or script. Run
asks for an interpreter selection when a project suggestion or local .venv
needs attention. Check version and Use interpreter execute the chosen
executable only after the user invokes them. A missing selection without a
candidate produces the existing error and points to Tools > Python Interpreter.

To recover run settings after a move, open Tools > Python Interpreter and
choose Import previous run settings. Select the old root from the saved
personal settings list and confirm the displayed arguments and working
directory. The settings are staged until Use interpreter succeeds. Only
arguments and a working directory inside the old root are transferred.
The directory becomes relative to the new root. External directories are
omitted with a warning. Interpreter paths and environment variables are
never imported. Cancel discards the staged changes. Similar folder names
never trigger migration. No project identifier or shareable format change is
required. A moved environment with a missing base needs a new selection or
recreation.

Verification on 2026-12-15 passed all six focused Python modes with 189 PASS
lines and no failures. The full
`tests\lazarus\test-migration.ps1 -IncludeVcpkg -IncludePython` exited 0
with 21/21 scenarios, 262 core checks, 482 widget PASS lines and 189 Python
live PASS lines. Logs are in
`third_party\out\regression-1fea85805a7044929341bbfde8552e13` and remain
uncommitted. Tests include notification bursts, rename and deletion, missing
and exclusively locked directories, cleanup, Unicode paths, explicit
interpreter cancellation and selection, and independent settings.

## M4 — Productivity and Legacy Functionality

**M4 Complete** · Audit M4.0 completed from the Lazarus source at a76409a.

| Capability | Status | Existing implementation and plan |
| --- | --- | --- |
| Commands and context menus | A | LclMain.CreateMenus dispatches through existing handlers; EditorPopupShow copies their state and handlers. Preserve this routing. |
| Keyboard shortcuts | B | Menu items have fixed ShortCut values, with SynEdit native keys and caption-only bookmarks. Add personal overrides to menu items, conflict validation and settings UI. Keep native editing keys reserved. |
| Quick Open | C | DevProject.UnitFiles and each TPythonFolder.Files supply existing lists. Combine with open editors, filter in a bounded picker and skip missing files. |
| Templates | B | LclCodeIns and LclCodeInsDlg load and edit codeinsertion.ini, LclEditor.InsertTemplate supports the caret marker and undo. Add language organization and Python defaults without replacing custom files. |
| Full Screen | C | LclWindowState persists normal placement and panel sizes. Save and restore live state around native window changes. |
| External tools | C | ProcessRun provides asynchronous output and cancellation for builds and Git. Add explicitly launched personal tools with executable and directory validation. |
| File Properties | C | TEditor tracks filename, modified state and line ending. Expose available metadata in a read-only dialog. |
| TODO navigation | C | LclFind and FolderSearch handle text search; existing C++ and Python highlighters can distinguish comments. Scan the existing file lists and unsaved buffers in bounded batches. |
| Navigation and preferences | A | Window actions, LSP navigation history, LclOptions and theme services already exist. Reuse them. |
| Legacy commands | D | Delphi remains the reference. Existing restored edit, project and window commands use LCL and SynEdit equivalents; no Delphi form or command framework is needed. |
| Tests | A | EditorTests exercises menu shortcuts, templates, undo, navigation and themes. The PowerShell UI scenarios cover window, options, Git, Python and process flows. Extend these suites. |

### M4 implementation sequence

1. M4.1 Add configurable menu shortcuts and persist overrides in personal settings, with native editing protection and conflict checks.
2. M4.2 Build a keyboard picker from existing project and folder snapshots.
3. M4.3 Extend the template engine and editor for language-specific snippets.
4. M4.4 Restore window and panel state around full screen.
5. M4.5 Configure and explicitly launch personal external tools through the process utility.
6. M4.6 Show active-file and buffer properties.
7. M4.7 Navigate comments containing TODO or FIXME using existing language highlighting.
8. M4.8 Review integrated workflows and M4.9 run the full migration regression.

Each subsection will record its progress, focused tests and limitations. M5 remains out of scope.

### M4.1 Configurable shortcuts — Verified

Tools > Keyboard Shortcuts edits existing menu bindings, checks conflicts and reserves native text keys. Personal overrides live in shortcuts.ini and defaults can be restored. The IDE build and EditorTests passed, including 7 new menu, conflict, persistence and default checks. The editor keeps its native editing keys.

### M4.2 Quick Open File — Verified

File > Quick Open File (Ctrl+P) filters normalized, deduplicated project, Python folder and open-editor paths. Results show full parent paths, cap at 500 and report deleted files on selection. EditorTests passed the filter and menu checks; test-python.ps1 -ProjectsOnly passed, including a mixed C++ and two-root Python snapshot. No filesystem index was added.

### M4.3 Language snippets — Verified

The existing Code Templates editor now stores a language in codeinsertion.ini. Python snippets appear under Edit > Insert > Python Snippets; existing C++ and legacy menu entries keep their locations. Legacy custom templates load unchanged with Python examples offered in memory. EditorTests passed insertion, caret, undo, legacy loading and language round-trip checks. Advanced placeholders remain deferred.

### M4.4 Full Screen — Verified

View > Full Screen (Shift+F11) hides the compiler, project and output panels while keeping the menu and editor accessible. Native window placement restores normal or maximized state and original panel visibility. Closing in full screen restores the saved layout first. test-window.ps1 passed six checks, including restart and full-screen exit.

### M4.5 External tools — Verified

Tools > External Tools configures, orders and removes personal entries in external-tools.json. Arguments are entered one per line, expanded with documented path substitutions and quoted for Windows. Launch is explicit, uses ProcessRun and supports cancellation. No project command is loaded or run. EditorTests passed round-trip, validation, Unicode quoting and cancellation checks. test-tools.ps1 passed three UI and security checks and is included in the migration suite.

### M4.6 File Properties — Verified

File > File Properties shows path, extension, disk size, timestamps, read-only status, encoding, line endings and buffer state. Untitled and removed files are handled. EditorTests passed checks for untitled, Unicode, BOM, LF, read-only, unsaved and missing files. The dialog is read-only.

### M4.7 TODO navigation — Verified

Search > TODO and FIXME scans the existing workspace snapshots and open buffers with SynEdit's C++ and Python tokenizers. It runs in a cancellable worker, skips unreadable or over-2-MiB disk files and limits results to 2,000. EditorTests passed comment/string, multiline, limit, missing-file, unsaved navigation and cancellation checks.

### M4.8 Usability and integration — Verified

The integration review retained fixed Insert actions across template rebuilds, displayed native editor bindings read-only, and reserved typing and AltGr keys. Code Actions now uses Ctrl+Shift+period to avoid the existing Comment binding. EditorTests passed dialog, conflict, dispatch and unique-default checks. test-productivity.ps1 passed restart and default restoration; test-tools.ps1 passed editing and ordering; test-theme.ps1 passed dark and light checks for all five new dialogs.

### M4.9 Final verification — Verified

The full `tests\lazarus\test-migration.ps1 -IncludeVcpkg -IncludePython` run passed 23/23 scenarios with 262 core checks, 529 widget PASS lines and 190 Python live PASS lines. The run covered core, widgets, build, CMake, project, project options, new project, console, recovery, Git, options, window, theme, diagnostics, debug, external execution, tools, productivity, debug CMake, CMake packages, project packages, Python console and Python. Logs are in the ignored `third_party/out/regression-23f60b7c56cd4fecbd4decf359f16fe0` directory.

M4 is complete. Existing actions, SynEdit, workspace snapshots, process management and configuration were reused. No dependencies were added. Native text-editing bindings remain read-only in shortcut settings. Quick Open limits results to 500 and TODO navigation to 2,000; disk files over 2 MiB are skipped. Advanced snippet placeholders remain future work. Shortcut dispatch was checked through the form handler and restart tests; physical foreground key delivery was unavailable in the automated environment.



## M5 — Native interactive Windows terminal

**Complete**. M5.0–M5.6 are implemented and verified. The terminal remains independent of existing build, Run, Debug, ConsolePauser and Git workflows.

* The Lazarus project targets x86_64 Win64 using the Windows API and LCL.
  Preserve its existing Windows baseline. Resolve ConPTY exports at runtime;
  ConPTY requires Windows 10 1809. No Windows 7 verification is claimed.
* ProcessRun supplies patterns for child environment blocks, job containment
  and asynchronous output. Its line-oriented transport remains independent.
  Existing build, Run, debugger, ConsolePauser and Git paths remain unchanged.
* Separate the ConPTY session and bounded transport, VT screen/parser, native
  grid control and IDE integration. Drain output continuously and close the
  pseudoconsole while draining. Use a job for ordinary child cleanup.
* LclMain owns menu actions and panel layout. LclShortcuts collects menu
  bindings; LclWindowState and full-screen code manage panel visibility.
  LclTheme supplies appearance. Personal preferences use devcpp.ini.
* ActivePython, PythonOwner, project root and saved editor paths supply the
  initial directory. TPythonSettings.Executable and SelectedPythonUsable
  resolve the selected interpreter. Apply environment changes only to the
  new child. A running shell retains its directory and environment.
* Test the backend with a deterministic console peer, simulated API failures,
  large streamed output and real shells. Test parser and key generation in
  CoreTests, then focused panel and environment integration. Finish with the
  full migration regression including vcpkg and Python.
### M5.1 ConPTY backend — verified

ConPtySession owns a coordinator, pipe workers, bounded 256 KiB input and 1 MiB output queues, and a kill-on-close job. It resolves ConPTY and process attribute APIs at runtime. Shutdown keeps the reader draining while closing the pseudoconsole. Explicit stop discards remaining output. The child starts suspended and joins the job before resuming. A failed job assignment aborts startup. Processes that escape through external services are outside the job. Standard handles are cleared at startup to prevent inheritance from a console host.

Focused CoreTests --terminal passed 34 checks on Windows 10.0.26300.10251 with FPC 3.2.2. The streaming flood drained 52,428,990 bytes. Tests covered simulated missing exports and startup failures including synchronization-event initialization, Unicode, working directory, resize, interrupt, exit code, contained child termination, rapid stop, and CMD and Windows PowerShell. Windows 7 was not tested.

### M5.2 Terminal screen and input — verified

`TerminalScreen.pas` implements a bounded cell grid, primary and alternate
buffers, 5,000-line scrollback, incremental UTF-8 decoding, common CSI cursor,
erase, insert/delete and scrolling operations, scroll regions, SGR 16/256/true
color, cursor visibility/save/restore, bracketed paste, application cursor
keys, and basic status queries. OSC titles are ignored. Escape buffers are
bounded and unsupported sequences are discarded safely. Wide characters and
combining marks are handled at cell level. Grapheme clusters, emoji shaping,
complex scripts, and complete xterm behavior are not claimed.

`LclTerminal.pas` is a native custom-drawn cell-grid control with monospace
metrics, explicit ANSI palette rendering, cursor, selection, wheel scroll,
copy/paste, and batched timer-driven output parsing. `TerminalKeys.pas` keeps
input encoding and Ctrl+C/copy/interrupt decisions testable without the GUI.
CoreTests passed 195 checks, including parser, resize, memory-bound, malformed
sequence, key-routing, clipboard and interrupt cases.

### M5.3 IDE integration — focused verification

LclMain adds View > Toggle Integrated Terminal (Ctrl+backtick), a persistent
panel session, Tools > Terminal restart/terminate actions, and personal shell
and Python-environment settings in `devcpp.ini`. Shell choice defaults to
Windows PowerShell 5.1, accepts a configured executable such as `pwsh.exe`,
and falls back to `cmd.exe`. The initial directory follows active Python or
C++ project context, saved-file directory, then the user profile. The session
directory remains fixed after launch. Terminal input receives focus-first
routing, with editor shortcuts resuming when focus returns to the editor.

The Windows UI integration script passed opening, typed command execution,
hide/reopen with persistent shell state, full-screen hide/restore, theme
switching, explicit termination/restart, and IDE shutdown. The IDE rebuilt for
the Win64 Win32-widgetset target.

### M5.4 Python environment and lifecycle — focused verification

The terminal uses TPythonSettings and SelectedPythonUsable for the active
Python root. A usable selected environment prepends its Scripts directory to
the terminal child's PATH and sets VIRTUAL_ENV for a venv. The setting is
personal, defaults on, and can be disabled. The UI test used a temporary,
synthetic venv record to verify selected-root routing, child-only PATH and
VIRTUAL_ENV, and preference-disabled behavior. The IDE process PATH remained
unchanged. Separate-root settings are keyed by the existing root hash. Existing
shells retain their startup environment and directory; restart applies current
settings. Missing or relocated selections leave PATH unchanged. Profiles,
Conda activation, aliases, and other shell-managed environments remain the
shell's responsibility. No activation script or package installation runs.

### M5.5–M5.6 Stabilization and final verification — complete

The final command `tests\lazarus\test-migration.ps1 -IncludeVcpkg
-IncludePython` passed all 25 selected scenarios. CoreTests reported 299
checks, the widget suite reported 529 PASS lines, the terminal backend reported
34 checks and drained 52,428,990 streamed bytes, the terminal UI scenario
reported 9 PASS checks, and the live Python suite reported 190 PASS lines.
The run included the existing C++ build/run, CMake/vcpkg, debugging, Git,
Python, LSP and editor regressions. Logs are in the ignored directory
`third_party\out\regression-e7fd4c2cc68d4a66b1bd71974bd98c3a`.

Compatibility was tested on Windows 10.0.26300.10251 with FPC 3.2.2. ConPTY
availability failure was simulated by withholding dynamic API resolution. No
Windows 7 machine was tested. The UI targets x86_64 Win64 with the Win32
widgetset, and no ConPTY API is statically imported. ANSI behavior is scoped
to the documented parser coverage and is not complete xterm compatibility.
Complex-script shaping, grapheme clusters and some emoji presentation remain
limited. Job containment applies to ordinary child processes. A child that
escapes through an external service may outlive the IDE.

### M5 post-completion source review — fixes

The follow-up review confirmed four defects and corrected them:

* Focused terminal routing now dispatches the terminal toggle from its current
  `TMenuItem.ShortCut`, so both default and configured bindings use M4's
  shortcut manager. The toggle binding is validated against terminal input
  conflicts. Run, Compile, Compile and Run, and Full Screen are the only other
  IDE commands allowed through terminal focus. A customized conflicting IDE
  binding yields to shell input. Terminal navigation, Ctrl+C interrupt/copy,
  clipboard and ordinary shell keys stay terminal-owned. Editor routing resumes
  when focus returns to the editor.
* Ctrl+Alt printable key combinations are treated as AltGr candidates, not
  terminal control bytes. Their Unicode character remains on the UTF-8 keypress
  path; genuine Ctrl+letter input remains a terminal control byte.
* Output polling no longer resizes ConPTY. Resize calls occur only for a
  changed bounded grid. Actual pseudoconsole dimensions update only after a
  successful API call; failed resizes retain the prior dimensions and can be
  retried. Tests cover repeated dimensions, real changes and maximum rows and
  columns.

CoreTests now verifies default and customized shortcut decisions, conflict
ownership, AltGr/Ctrl input and ConPTY resize call counts. The UI harness
exercises the Win32 SendInput path when the test process can make the IDE the
foreground window. In this managed test host the terminal host retains
foreground ownership, so those physical shortcut assertions are explicitly
skipped; menu-driven panel/lifecycle coverage still passes. Exact follow-up
test results: the full required regression command passed all 25 scenarios;
CoreTests reported 318 checks, the terminal backend 44 checks (draining
52,428,939 streamed bytes), widgets 529 PASS results, Python live tests 190
PASS results, and the terminal UI lifecycle script 9 PASS results with 1
foreground-input SKIP. The focused `--terminal` run independently passed 44
checks. Physical keyboard dispatch remains unverified in this host; the pure
dispatch policy is covered by CoreTests and the application key handler uses
that same policy helper. This limitation does not represent a Windows 7 or
full-xterm compatibility claim.
