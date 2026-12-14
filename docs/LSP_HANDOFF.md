# Lapis++ session handoff · 2026-12-14

## Starting point

**M1 is partially complete.** The working checkpoint is M1.6, language
sessions and workspace routing. **Resume at M1.7**, asynchronous process
lifecycle and automatic crash recovery. Commit 61e85aa was a start note
while M1.6 was being tested. Only planning happened for M1.7. There is no
partially applied lifecycle implementation, patch or stash to recover.
The proposed experiments are recorded below. The user asked to wind down.

[LAZARUS_MIGRATION.md](LAZARUS_MIGRATION.md#resume-here) remains authoritative.
Use the existing linked worktree for `lazarus-migration`. On this PC that is
`C:\Users\jazco\.codex\worktrees\lazarus-migration\Lapis-CPP`. The original
checkout is on `modernization` and must stay untouched. Verify the current
directory with `git status -sb` and `git log -5 --oneline`. Stop for unexpected
edits. Before resuming an item, commit a one-line In progress entry under
Resume here. After verification, refresh both documents, commit the relevant
files explicitly and push only `HEAD:refs/heads/lazarus-migration`.

## What changed since e0ad554

| Item | Code checkpoint | Verified work |
| --- | --- | --- |
| M1.3 | 8b57841 | Shared document tracking, cache invalidation, diagnostic version checks, duplicate-open guard and a reusable stdio test peer. |
| M1.4 | fe3ead1 | Negotiated full, incremental or disabled synchronization, save text and UTF-8/16/32 positions. |
| M1.5 | 4888143 | Workspace initialization, settings queries, request IDs and JSON-RPC errors. |
| M1.6 | 4734577 | Shared session, clangd adapter, lazy per-root bindings, routing through LCL and concurrent peer tests. |

The initial M0 baseline and M1.1 cancellation and M1.2 static feature
checks are still in place. No new third-party software, runtime or bundled
dependency was added. Lazarus/FPC is primary. Delphi source compatibility
is intended but uncompiled. No changes were made to clangd itself.

## Architecture and contracts

* `Source/LspSession.pas` contains `TLspSession`, extracted from
  `ClangdSupport`. Its methods include EnsureStarted, InitializeReply,
  Initialized, HandleExit, Shutdown, PositionParams, HandleNotification and
  the completion, definition/declaration, signature, references and rename
  methods. Keep these protocol paths shared. The session owns the client,
  workspace and documents. Its virtual hooks are ServerName, LanguageId,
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
  that ownership during lifecycle changes. FPC removes queued methods by
  thread ID during destruction. Do not free a receiver during its callback.

## Verification

All commands below run in Windows PowerShell 5.1 from the linked worktree.
The pinned local toolchains were already present.

| Checkpoint | Groups | Core | Widget PASS lines |
| --- | ---: | ---: | ---: |
| M1.3 | 10/10 selected | 244 | 330 |
| M1.4 | 12/12 selected | 259 | 333 |
| M1.5 | 9/9 selected | 262 | 333 |
| M1.6 | 19/19 full development | 262 | 340 |

Full development run on the code committed as
`473457766781121675adef018ee53de970242cc3` using
`tests\lazarus\test-migration.ps1 -IncludeVcpkg` exited 0.
All groups passed, including core, widgets, build, cmake, project,
project-options, new-project, console, recovery, git, options, window,
theme, diagnostics, debug, external, debug-cmake, cmake-packages and
project-packages. No unresolved failures in that run. Local logs are in
`third_party/out/regression-0a1e40cb5418417590ea1c583ea175f9`.

Development IDE SHA-256 for the M1.6 build
`A4EA78C17D1DC709FAFD7EF7193649C46B0B77CDE6DCD58983D7D48CA24F0CBF`.
This is the development executable. The portable build, package hash and
18/18 portable result in the older handoff predate these changes. No portable
rebuild, distribution review or repeat performance run this session.

Reproduced and fixed during this session: stale cached diagnostics after
editing, acceptance of out-of-order versions, duplicate opens, missing
incremental ranges and save text, and null replies to server requests.
The test peer sends an older and a future diagnostic before a definition
reply used as an ordering barrier. The routing fixture runs three real
local child processes using two test adapter types. It checks isolation,
root reassignment, unsupported files and final binding cleanup. Existing
real clangd coverage remains enabled.

The earlier intermittent `project state in .layout, .dev unchanged` failure
is still unexplained. It did not recur in the verified runs this session.
If it returns, capture each predicate, the sidecar immediately after Close
Project, the .dev comparison, MainForm.Project and status text before the
next Restart. Inspect TMainForm.CloseProject busy guards, SaveProjectLayout,
SaveDebugState and LclDebugState.WriteStateSection. Prior final sidecar
and project hashes matched passing fixtures. Do not weaken the assertion
or assume a cause without evidence.

## Next implementation steps in order

1. **M1.7 regression first.** Extend `tests/lazarus/LspTestPeer.pas` and
   `TDocumentTests.RunDocuments` in EditorTests.lpr. Have the peer exit
   only on a particular didChange, then edit again while stopped. Require
   automatic restart without opening another tab and a fresh didOpen
   containing the latest unsaved text. Separately delay exit by 1.5 seconds
   and check that closing the last document or changing tools returns
   promptly. Pump messages and check cleanup with a deadline. Include
   closing during launch, a missing executable, repeated crashes, failed
   initialization, hung initialization and a late reply from a retired session.
   CoreTests.Transport already covers manual restart of TLspClient.
2. **Separate process waits from UI delivery.** Currently EnsureStarted calls
   TLspClient.Start on the UI thread. Stop waits up to 2 seconds for normal
   exit, may wait another 5 seconds after termination and joins workers.
   Manager.Close and Clear can therefore block. A proposed approach is to
   perform process and pipe creation in a worker, then attach the reader
   and writer after callbacks are installed on the UI thread. Prevent
   concurrent launches inheriting one another's pipe handles. Detach callbacks
   and pending owners before retiring a session. Send shutdown and wait
   asynchronously for its response before exit, with a termination deadline.
   Collect workers and handles only after they finish. Handle abandoned
   launches and application exit explicitly. Keep the existing synchronous
   core API where useful. No lifecycle code has been applied yet.
3. **Recover and report errors.** HandleExit currently retries only on a
   later open, up to three times. Add bounded backoff while documents remain,
   stop when the last one closes, avoid loops on missing tools and surface
   startup or protocol errors in status. A failed initialize can leave a live
   client in csStopped. Retire it before retry. Reuse Disconnect/Connect for
   snapshot replay. Test stale replies across edit, close/reopen, rebind,
   restart and a changed rename target. The UI currently has one busy request
   slot and uses cancellation, file, change stamp and caret guards. Versionless
   diagnostics and old v1 diagnostics after reopen can be ambiguous.
4. **M1 exit verification.** Run the real C/C++ groups and full development
   suite. Repeat the M0 performance harness on an idle desktop. Compare
   ranges, especially startup, typing and memory. Snapshot comparison is
   linear on the UI thread and incremental sessions retain one full snapshot
   per buffer. Check large files separately. Do not mark M1 complete until
   lifecycle, error handling, stale response and routing requirements pass.
5. **M2 only after M1.** Seek approval before adding Pyright or Node.js.
   Present versions, distribution, size, licenses, offline operation,
   discovery, configuration and updates. While waiting, continue independent
   Python features. No package installation, automatic downloads or new
   runtimes are authorized by the current checkpoint.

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
