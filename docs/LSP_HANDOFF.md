# Lapis++ M2 checkpoint · 2026-12-14

**M2 remains open. M2.R and M2.5–M2.7 are done; resume at M2.8.** The last M2.4 implementation commit is
`599a0a0106f07343dacc1013cacfb7a787bf9620`. The M2.5 start marker
`59d7998` changes documentation only. The user requested wind-down
before any execution implementation. No pending source patch, M2 exit
verification, M3 handoff or M3 work.

[LAZARUS_MIGRATION.md](LAZARUS_MIGRATION.md#resume-here) remains authoritative.
Use the existing linked worktree for `lazarus-migration`. On this PC that is
`C:\Users\jazco\.codex\worktrees\lazarus-migration\Lapis-CPP`. The original
checkout is on `modernization` and must stay untouched. Verify the current
directory with `git status -sb` and `git log -5 --oneline`. Stop for unexpected
edits. M2.5 already has its In progress entry. Commit a new entry
under Resume here before each later subsection. After verification, refresh both documents, commit the relevant
files explicitly and push only `HEAD:refs/heads/lazarus-migration`.

## Verified scope and evidence

| Item | Checkpoint | Implemented and checked | Still to verify |
| --- | --- | --- | --- |
| M2.0 | d4f6cbc | Recovery, terminal callbacks, scoped refresh and retirement. 262 core, 412 widgets with toolchains, IDE build, cmake, project, options and diagnostics passed. | Representative timing is a four-buffer, two-peer baseline. Repeat with actual servers in M2.8. |
| M2.1 | 7a74eee, 384c9db | Dependency proposal, user-approved optional kit, integrity, version and archive checks, notice inventory. | No full IDE redistribution or release certification. |
| M2.2 | ff468fb | SynEdit Python creation, recognition, lexer, colors, indentation, folds, comments, pairing and preferences. 426 toolchain widget checks passed. | Manual edge cases and project workflows. |
| M2.3 | cceb077 | Interpreter selection, version, discovery, per-root storage, confirmed venv creation and refusal. 11 focused checks passed with installed Python 3.14.3. | Multiple distinct base versions, moved folders and dialog automation. |
| M2.4 | 599a0a0 | Real clangd and Pyright in one native form. 18 checks including diagnostics, unsaved changes, completion, signature, hover, references, definition, two-file rename response, scoped settings, close and a venv-only import. | Closed by M2.R. |
| M2.R | see Resume here | Review fixes: pip in new venvs, background creation with own-folder cleanup, output draining, Pyright without an interpreter. UI rename and undo, two real roots, real crash recovery. 15 environment and 24 Pyright checks. | None for these items. |
| M2.5 | see Resume here | Python Run through TBuild.RunPython, StartProcess, ProcessRun and ConsolePauser. Parameters per root. Output batching fix. 20 captured-run checks and 4 real-IDE console checks. | Project entry point (M2.6). |
| M2.6 | see Resume here | Folder projects with lapis-project.json (entry, untrusted relative hint), New Python Project, Open/Close Folder, folder tree, entry point Run, lazy servers in mixed folders. 26 checks. | Folder watcher, several Python folders. |
| M2.7 | see Resume here | Language-aware commands, broken-environment refusal, runner timeouts and exit codes. Save As across languages, server start failure, interpreter dialog with background venv. 16 checks. | Machine without any Python. |

## Wind-down verification

Windows development IDE and widget target rebuilt from 599a0a0.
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
No full suite, portable rebuild or performance rerun at wind-down.
The M1 19/19 result below belongs only to M1.

## Current architecture and known limits

* Source/LspSession.pas owns the protocol. TLspReply.Finish signals
  OnFinished before delivery or on disposal. UI bookkeeping must stay
  synchronous and match both session and ID. New requests must assign the
  nonzero ID and call Current(Error). At EOF a minute continuously ready
  replenishes three retries. Initialization alone earns nothing.
  Source/Lazarus/LspManager.pas scopes SettingsChanged and Retire by
  adapter and optional normalized root. Keep one session per pair.
* LclEditor, LclPythonFold, LclMain and LclOptions share the editor, palettes,
  pairing, comments, undo and folding. .py, .pyw and .pyi select Python.
  Width and spaces default to four spaces independently of C++. Indentation
  is line-based. Multiline constructs and strings can need manual correction.
* PythonEnvironment.TPythonSettings.Load(config directory, PythonRoot(path))
  and .Executable are the common selection boundary. LclPythonOptions
  lists local candidates without probing untrusted project executables on
  open. Version checks are synchronous (3 s). Since M2.R, creation includes
  pip (offline ensurepip), runs on TEnvironmentJob (180 s) and removes only a
  folder it created itself when it fails. Config/python holds personal INIs keyed by absolute root. Moving a root
  currently requires reselection. No global install or system PATH change.
* PyrightSupport.TPyright implements discovery, --stdio and workspace
  settings. LclLanguage routes tabs and requests, including shared hover
  through LspCapabilities and LspWorkspace. Hover uses a command and displays
  up to 12 lines. Live tests established interpreter-dependent resolution.
  Since M2.R the adapter starts without a usable interpreter. Its Warning
  says imports are limited and pythonPath names a never-existing path so
  Pyright cannot pick a PATH python itself. Basic editing works independently. Missing tools result in guidance. Keep M1 limitations
  on static providers, versionless diagnostics and one UI request slot.
* The user approved Pyright 1.1.414 and Node 24.24.0 as independently
  discoverable optional tools, with isolated development copies and a
  separate offline kit. Explicit paths in Editor Options > Python take
  priority. No downloads from the IDE. scripts/make-python-tools.ps1 is
  maintainer-only. It checks release SHA-256, npm SHA-512 and the license
  file hashes in scripts/python-notices.sha256. Keep Node's complete
  LICENSE, Microsoft MIT, typeshed Apache-2.0/MIT and bundled notices.
  ZIP 41,911,236 bytes, unpacked files 110,742,316 bytes. No interpreter
  included. See the migration notes for the audit and benchmark methodology.

## Resume sequence

1. Done in M2.5 (kept for reference). Before M2.5 there was no Python Run path.
   Execute still dispatches through C++ actions. Use disposable settings.
   In LclMain.ExecuteActionClick branch on Editor.IsPython before the compiler
   check, handle ParametersAction separately, and preserve .dev, CMake,
   profiles, GDB and existing C++ shortcuts. Resolve the same TPythonSettings
   as Pyright. Handle untitled, unsaved and externally changed files through
   SaveEditor and respect cancellation. Avoid sending Python to C++ builds.
2. Reuse LclBuild.TBuild.Run/StartTool, ProcessRun.TProcessRun and
   Source/Tools/ConsolePauser/main.cpp. StartTool currently assumes a
   compiler profile. Provide Python's interpreter, quoted script, arguments,
   working directory and child-only environment without compiler PATH
   requirements. Run the active file or a configured project entry point.
   Verify interactive console input, Unicode output, stderr, captured output,
   exit codes, errors, stop and restart, including paths with spaces.
   tests/lazarus/test-console.ps1 provides the existing native fixture pattern.
3. Done in M2.6 (kept for reference). Before it there was no dedicated Python folder/project workflow. Add create/open,
   multi-file navigation, portable project settings and mixed workspaces.
   Marker-based inference already works for some roots. Keep personal
   choices outside shared project files. Avoid forcing a .dev structure.
4. Done in M2.7 (kept for reference). It needed end-to-end missing/removed interpreter and server,
   invalid environment, moved project, process failure, crash, multiple
   projects, unsaved-buffer and clean shutdown checks. Verify C++-only
   launches start no Python processes and editing works with neither tool.
5. M2.8 still needs the full development suite with toolchains and vcpkg,
   explicit real-server and execution tests and M0/M1 warm-cache comparisons.
   Include Python startup, initialization and first diagnostics, key latency,
   the 2 MiB comment case, large meaningful include/import projects, repeated
   edits, snapshot/delta costs, responsiveness during flush and separate
   IDE, clangd and Node memory in mixed workspaces. Investigate regressions.
   Only after all gates pass update both notes, prepare the M3 handoff,
   commit, push, verify a clean tree and stop. Do not implement M3.

## Focused reruns

Build EditorTests with the existing Lazarus SDK. Point the test-only
variable at the verified staged directory. Use a fresh -c folder each run.
No external Git remotes in tests.

```powershell
$kit = Get-ChildItem third_party/out/python-tools-1.1.414-24.24.0/stage-*/Tools/Python -Directory |
  Sort-Object LastWriteTime -Descending | Select-Object -First 1
if (!$kit) { throw 'Locate or build the approved optional kit first' }
$env:LAPIS_TEST_PYTHON_TOOLS = $kit.FullName
foreach ($mode in 'python-editor','python-environment','pyright','documents') {
  $cfg = Join-Path (Get-Location) ('third_party/out/check-' + [guid]::NewGuid().ToString('N'))
  [void][IO.Directory]::CreateDirectory($cfg)
  & .\third_party\out\EditorTests\EditorTests.exe "--$mode" -c $cfg
  if ($LASTEXITCODE) { throw $mode }
}
```

## Historical M1 record

The sections below describe the M1 exit state at 5d960c2. The M2
checkpoint above supersedes the clangd-only, recovery and UI limitations
where indicated. Retain the ownership and regression guidance.

## M1 checkpoints

* M1.1 introduced transport request IDs, owner lifetime and immediate
  cancellation. M1.2 added static provider checks.

| Item | Code checkpoint | Verified work |
| --- | --- | --- |
| M1.3 | 8b57841 | Shared document tracking, cache invalidation, diagnostic version checks, duplicate-open guard and a reusable stdio test peer. |
| M1.4 | fe3ead1 | Negotiated full, incremental or disabled synchronization, save text and UTF-8/16/32 positions. |
| M1.5 | 4888143 | Workspace initialization, settings queries, request IDs and JSON-RPC errors. |
| M1.6 | 4734577 | Shared session, clangd adapter, lazy per-root bindings, routing through LCL and concurrent peer tests. |
| M1.7 | 8569341 | Worker launch, timed initialization, explicit errors, asynchronous retirement and automatic crash recovery. |
| M1.8 | b01d629 | Independent buffer revisions, guarded callbacks and whole-session rename invalidation. |

## M1 architecture and contracts

* `Source/LspSession.pas` contains `TLspSession`, extracted from
  `ClangdSupport`. Its methods include EnsureStarted, InitializeReply,
  Initialized, HandleExit, Shutdown, PositionParams, HandleNotification and
  the completion, definition/declaration, signature, references and rename
  methods. Keep these protocol paths shared. The session owns its launch, workspace and documents.
  It borrows the launch's client only after attachment. Its virtual hooks are ServerName, LanguageId,
  FindServer, Arguments and PrepareOpen. The compatibility aliases in
  `Source/ClangdSupport.pas` protect existing call sites. TClangd supplies
  C-family extensions, compiler profile, driver allowlist, CMake and .dev
  command lookup, and fallback arguments. Formatting still uses FormatSupport
  and clang-format independently.
* `Source/Lazarus/LspManager.pas` owns sessions by adapter class and
  normalized root. Bind is lazy. Find routes edits and requests without
  repeated directory walks. Close releases the last binding's process.
  The same root may host different adapters. Separate roots get separate
  instances of the same adapter. SettingsChanged reconfigures sessions.
  Only clangd is wired into the product so far. A second adapter exists
  **only in EditorTests**. Real clangd plus Pyright remains an M2 gate.
* `LclLanguage.TLanguageActions` binds SynEdit events, supplies live text,
  and resolves .dev membership, then CMake, then the file directory.
  Setup applies the C++ settings. Edited, DocumentSaved, DocumentClosed,
  Request, CancelPending, Current and Paint use the binding. Locations keep
  their original encoding when navigation opens another file. LclMain.OpenFile
  sets the incoming project root before opening its first source. On failure
  it restores the previous root. LclGit.ReloadChanged follows the same save
  path. Personal state belongs in .layout, never in .dev.
* `Source/LspDocuments.pas` tracks open buffers for each connection.
  Connect reads current snapshots, including edits during startup. Disconnect
  forgets sent state but retains paths for replay. Edit debounces for 400 ms.
  BeforeRequest and Save flush pending text. Close discards pending edits.
  Reopen restarts at version 1, required by the existing native clangd tests.
  AcceptDiagnostics rejects closed, dirty and mismatched versions.
* `Source/Lazarus/LspSync.pas` compares the last sent snapshot with current
  text for incremental sync. It emits one replacement on scalar and CRLF
  boundaries. EditorPositions and LclEditor default to UTF-16 for layout
  and debugger callers. Real clangd selected UTF-16 and incremental sync.
  LspCapabilities reads six static feature providers. LspWorkspace sends
  rootUri and workspaceFolders and handles settings per section and scope.
  Its callback returns a newly owned JSON value or nil. Unknown settings
  yield null in the correct array position. Unknown methods yield -32601.
* `Source/LspClient.pas` owns JSON-RPC framing, IDs, cancellation,
  per-request receiver ownership and queued UI callbacks. The reader owns
  its undelivered JSON inbox. The writer drains Lazarus/LspOutbox. Preserve
  this ownership across disconnect and settings changes. FPC removes queued methods by
  thread ID during destruction. Do not free a receiver during its callback.
* `Source/Lazarus/LspLifecycle.pas` owns the process lifetime on FPC.
  TLspLaunch.Execute checks the path and calls TLspClient.Launch in a
  worker. A critical section serializes the short inheritable pipe setup
  among launches. No worker touches LCL. TLspSession.Tick attaches a
  completed launch, starts the reader and writer and queues initialize.
  The ten-second deadline includes launch. StatusText reports missing
  executables, launch errors, rejected initialization and timeouts.
  Successful initialization stops the timer. A crash triggers HandleExit,
  Detach and a timer retry after 250, 500 or 1000 ms, up to three per
  session with documents. A new connection gets a fresh transport,
  capability negotiation, workspace and snapshots. Close/reopen the last
  binding or reconfigure the tool to start fresh after exhaustion.
* TLspLaunch.Retire transfers ownership to TClosingServers. BeginClose
  disconnects handlers and pending receivers before releasing the workspace.
  A shutdown reply triggers exit. A 25 ms timer polls process and thread
  completion, forcing termination after two seconds. Abandoned launches
  never attach. The queue stops polling when empty. Process teardown at
  application finalization can join remaining workers synchronously.
  CoreTests still uses the synchronous Start and Stop API directly.
* TLspClient.Request takes ownership of parameters and its optional receiver.
  A zero ID means offline. Cancel removes the receiver before sending
  `$/cancelRequest`. IDs belong to a single connection. TLspReply captures
  TLspDocuments.RevisionOf after flushing and checks it on delivery. A close,
  reopen, settings refresh or edit invalidates old requests even if the wire
  version matches. A rename also compares the session-wide Revision. A
  different file changing causes an error with no edits. Existing UI guards
  check the active file, caret and SynEdit change stamp. Explicitly clear
  any future pending UI state on cancellation, invalidation and disconnect.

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

### Performance

The [M1 comparison](LAZARUS_MIGRATION.md#m1-performance-compared-with-m0)
records medians, ranges, log paths, trace analysis and the large-file check.
On Windows 10.0.26300 with a Ryzen 7 8845HS, 15.3 GiB usable RAM, Lazarus
4.6 and FPC 3.2.2, one warm-up and five measured pairs gave these medians.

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

The trace timing shifted with asynchronous startup. The initialization
interval grew by 14 ms. First diagnostics and typing
medians stayed inside M0 ranges. The separate 2 MiB comment-heavy buffer
gave 31.79 MiB project IDE working set and 5.77/9.41 ms edit p50/p95 over
three measured runs. There was no large-buffer M0 control. This harness
does not time the debounced flush or full background indexing.

## M1 limitations and things to watch

* The IDE currently registers only clangd. Concurrent adapter coverage is
  deterministic and local. It does not establish compatibility with a
  second production server. LclLanguage.Bind, Configure and Setup still
  make C++ decisions. Configure currently clears the entire manager, and
  SettingsChanged reopens all sessions. Scope these changes by adapter
  when adding a second one. The UI has one active request slot.
* Only static providers are advertised. There is one root per session.
  No dynamic registration or live folder mutation. Completion is plain text.
  No background clangd index. Navigation and references depend on the
  server's available index. Formatting remains a separate native command.
* Versionless diagnostics and an old diagnostic with a reused version
  (e.g. v1 after reopen) can be indistinguishable from current ones on
  the same connection. Closed, dirty and mismatched versions are rejected.
  Request revisions are local and cannot identify unsolicited messages.
  Rename validation is conservative for open buffers. Disk conflict
  detection, edit previews and broader refactoring safety belong to M3.
* Snapshot capture, incremental comparison and compile-command lookup
  still take place on the UI thread. Incremental sessions keep the last
  text per buffer. The writer FIFO is unbounded. A blocked Windows launch
  cannot be interrupted inside CreateProcess. The timeout detaches the UI
  and a late result is retired. Final teardown can wait for such a worker.
  The crash budget is per session, with no reset on a successful handshake.
* Delphi is source-only and was not compiled. The old portable package
  predates M1. This checkpoint covers development builds. No notices
  changed because no dependency or bundled tool was added.

The earlier intermittent `project state in .layout, .dev unchanged` failure
is still unexplained. It passed in the targeted toolchain runs and full suite.
If it returns, capture each predicate, the sidecar immediately after Close
Project, the .dev comparison, MainForm.Project and status text before the
next Restart. Inspect TMainForm.CloseProject busy guards, SaveProjectLayout,
SaveDebugState and LclDebugState.WriteStateSection. Prior final sidecar
and project hashes matched passing fixtures. Do not weaken the assertion
or assume a cause without evidence.

### Useful commands

```powershell
git status -sb
git log -5 --oneline
.\scripts\build-lazarus.ps1
.\scripts\build-lazarus.ps1 -Target Core -Toolchains
.\scripts\build-lazarus.ps1 -Target EditorTests -Toolchains
# Focused rerun after building the widget target
.\third_party\out\EditorTests\EditorTests.exe --documents
powershell.exe -NoProfile -File tests\lazarus\test-migration.ps1 -IncludeVcpkg
powershell.exe -NoProfile -File tests\lazarus\measure-performance.ps1
```

Use disposable fixture copies and separate -c settings. No real remotes or
network writes in tests. Keep logs, toolchains, local configuration and
.layout out of Git. LAPIS_LSP_LOG can contain full buffers, so use it only
with disposable sources. Reserve final packaging for M8 or an explicit
earlier request.
