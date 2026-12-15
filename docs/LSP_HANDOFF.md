# Lapis++ handoff for M2 · 2026-12-14

## Starting point

**M1 complete. See the migration notes for M2 progress and dependency decisions.** Verified implementation
`b01d629d32a475e0c7bc06b97c0d234dddbb0985`. Later documentation commits
record verification. The previous handoff at ae44189 had M1.6 code and
M1.7 planning only. The linked worktree was clean. There was no partial
patch to recover. This session added lifecycle management (8569341) and
stale reply protection (b01d629). No dependency, toolchain, distribution
or user configuration changes.

[LAZARUS_MIGRATION.md](LAZARUS_MIGRATION.md#resume-here) remains authoritative.
Use the existing linked worktree for `lazarus-migration`. On this PC that is
`C:\Users\jazco\.codex\worktrees\lazarus-migration\Lapis-CPP`. The original
checkout is on `modernization` and must stay untouched. Verify the current
directory with `git status -sb` and `git log -5 --oneline`. Stop for unexpected
edits. Before resuming an item, commit a one-line In progress entry under
Resume here. After verification, refresh both documents, commit the relevant
files explicitly and push only `HEAD:refs/heads/lazarus-migration`.

## M2.2 checkpoint

**M2.0 through M2.2 verified.** Native Python editing uses the SDK lexer without external tools. See the migration log for tests and limitations.

## M2.3 checkpoint

**M2.0 through M2.3 verified.** Next is M2.4. Use TPythonSettings.Executable for intelligence and execution. See the migration log for tests and limitations.

## M2.4 checkpoint

**M2.0 through M2.4 verified.** Next is native Python execution. Keep interpreter resolution shared. See the migration log for tests and limitations.

## M2.1 decision

The user approved optional Pyright 1.1.414 and Node.js 24.24.0 for isolated
development and a separate kit. See migration notes for sizes, checksums
in scripts/make-python-tools.ps1 and notice inventory. The base IDE must
remain independent. No production adapter at this checkpoint.

## M2.0 amendments

Use the M2.0 section of the migration notes over the historical M1
limitations below. TLspReply.Finish bookkeeping is exposed through
TLspSession.OnFinished and must stay synchronous. Success and stale/error
release the UI slot before the result handler. Cancellation, retirement
and disconnect release it at owner destruction. New request methods must
assign the nonzero ID to their reply and use Current(Error). Bindings are
retired or refreshed by adapter and optional root. Recovery replenishes
only after a minute ready. The checked benchmark uses --measure-sync.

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

## Architecture and contracts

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

## Limitations and things to watch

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

## Priorities for the next session

1. Verify the branch, clean worktree and migration notes. Commit the next
   In progress entry before starting M2. Preserve the native Lazarus/SynEdit
   build, offline operation, existing compiler profiles and .dev projects.
   No AI services, external accounts or DoItAll dependency.
2. Present the selected Microsoft Pyright and Node.js versions, distribution
   options, compressed and unpacked cost, licenses and redistribution terms,
   offline behavior, runtime discovery, configuration and maintenance.
   Obtain approval **before** adding, installing or bundling either. No
   first-run downloads. Continue independent M2 editor and environment work
   while awaiting a decision. No Python integration was done in M1.
3. Keep adapter-specific discovery, arguments and settings outside the
   transport. Register a TLspSession subclass by language and root, use
   TLspWorkspace.OnSetting for scoped settings and share the selected
   interpreter across execution, intelligence and later debugging. Reuse
   existing request and position conversions. Add hover on the shared
   path only with the corresponding capability check. Keep tests for
   unsupported commands and missing tools.
4. Cover standalone and multi-file editing, indentation, brackets, folding,
   interpreter and virtual environment selection and persistence. Use the
   existing console path for arguments, environment, working directory,
   interactive input, stop and restart. Test mixed roots, live concurrent
   servers, config changes, diagnostics, cross-file navigation, references
   and rename. Repeat C/C++ regressions and M0 measurements. Do not replace
   .dev projects or change global Python installations.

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
