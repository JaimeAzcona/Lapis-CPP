### 0. Pre-M7.0 fix — requirements-file working directory

Before M7.0, fix one M6 regression from 19b6944: package commands now run with the interpreter directory as cwd, so relative paths inside a requirements file (e.g. "-e ." or "./libs/pkg") resolve against the interpreter directory instead of the requirements file's project. Run requirements installs from the requirements file's directory while still preventing a local pip.py/pip package from shadowing pip (e.g. -P on Python 3.11+, or refuse with a clear message if a shadowing pip module exists there). Add a live test with a requirements file containing "-e ." in a disposable project. Commit separately, then proceed with M7.0.

# M7 — Native Python Debugging: Execution Prompt

## Assignment

Implement, test, document, commit and push M7 — Native Python Debugging — in
the `JaimeAzcona/Lapis-CPP` repository on `lazarus-migration`.

This is a standalone execution brief. Begin with M7.0 preflight and audit. Do
not begin M8 or unrelated work. Preserve all existing repository changes and
completed milestones. The current verified M6 baseline commit, including its
post-completion review fixes, is
`19b69446a38249cc652b4a82e28ca0a7dce14325`; first verify the actual branch,
HEAD and remote state rather than assuming the checkout remains there.

## Goal

Add a native Lazarus Python debugger using the Debug Adapter Protocol (DAP),
with debugpy as the proposed adapter. Python users should be able to start and
stop a debug session, set source breakpoints, continue, pause, step, inspect
the call stack and variables, and evaluate an explicitly entered expression.
Use the selected interpreter for the owning Python project or folder. Route
debug actions by the active Python source using the same project ownership
rules as Run, Pyright and the package manager.

Keep this an IDE frontend to an approved adapter. Do not implement a Python
debug engine. Preserve the current C/C++ GDB/MI debugger, its menus, saved
state, compiler profiles, fallback GDB behavior, and regression coverage.

## Mandatory preflight — complete before implementation

Do not edit implementation files until every preflight item has been checked
and recorded in a concise M7.0 handoff in `docs/LSP_HANDOFF.md`.

### 1. Repository and worktree safety

- Confirm repository root, current branch or detached state, exact HEAD,
  working-tree status, configured remotes, and whether the requested baseline
  is an ancestor of the target branch.
- Inspect `git worktree list --porcelain`; inspect the branch, HEAD and status
  of every linked worktree, including any unrelated checkout. Preserve all
  uncommitted and untracked work. Never use `reset --hard`, forced checkout,
  force push, or cleanup commands that can remove user files.
- If the active checkout is detached or differs from `lazarus-migration`,
  safely reconcile it using a clean, existing linked branch worktree or a
  non-destructive fast-forward. Do not take over a branch already checked out
  elsewhere. Explain any required metadata permission before using it.
- Record the verified M6 baseline commit and the exact clean/dirty state. The
  current M6 baseline includes post-completion fixes for pip warnings in
  merged JSON output, shared-interpreter user-site visibility (`-E` from the
  interpreter directory), mutation timeouts, package extras, and requirements
  confirmation. Its full suite passed 26 scenarios, 351 Core checks, 529
  widget checks, 44 terminal backend checks, 9 terminal UI passes with one
  foreground-input skip, 190 live Python checks, and 11 offline package
  checks. Read the “M6 post-completion review — fixes” section in
  `docs/LAZARUS_MIGRATION.md`. Stop and report if unrelated changes prevent a
  safe baseline or branch update; do not discard them.

### 2. Dependency and approval gate

- Inventory dependencies already in the repository, staged toolkits, pinned
  versions, licenses/notices, checksums, acquisition scripts and offline test
  assets. Determine whether any debug adapter is already available without
  modifying an environment.
- **Debugpy is not approved by this prompt.** Before adding, downloading,
  installing, bundling, or making any new dependency mandatory, present a
  concrete approval request to the user. For debugpy, include the exact
  proposed version, license and notices, source/distribution and checksum,
  runtime footprint, update/security ownership, how users obtain it, whether
  it will be bundled or installed only into a user-selected environment, and
  how tests can run offline. Compare these two options explicitly:
  (a) bundling debugpy with the IDE and launching it from the bundle without
  modifying user environments, and (b) installing it into each selected
  Python environment. Explain trade-offs for offline use, supported Python
  versions, updating/security servicing, footprint, and the license/notices
  for vendored components such as pydevd under each option. Confirm with
  authoritative version-specific evidence that the proposed debugpy release
  supports the Python version installed on the development machine (M6 used
  Python 3.14.3). Include every transitive/runtime/test dependency. Wait for
  explicit approval before introducing any of them.
- Never install test packages into the developer's Python or a shared
  environment. Do not bundle debugpy with the IDE or install it into a user
  environment without approval and the approved explicit setup flow. Do not
  silently add dependencies to the optional Python tools kit. If approval is
  not granted, finish the dependency-independent
  audit/design and tests that can be completed safely, document the blocker,
  and do not claim M7 complete.
- Do not fetch or install dependencies while merely discovering them. Do not
  change the minimum Windows version, add a third-party runtime dependency,
  or substantially redesign an unrelated subsystem without explicit approval.

### 3. Compiler and development environment

- Locate the repository's pinned Lazarus/FPC SDK, `lazbuild`, compiler
  configuration, required widgetset and staged dependency directories. Check
  file existence, versions and hashes; compare linked worktree copies before
  considering any SDK change. Never replace the pinned toolchain to mask a
  launch failure.
- Confirm the compiler and build scripts actually start and report versions.
  M6 established that the pinned FPC 3.2.2 binaries can report Windows
  “Illegal System DLL Relocation” when launched inside the managed sandbox,
  while the same signed binaries work outside it. If that recurs, verify the
  executable/hash and use the authorized working execution context; record
  the evidence. Do not call it a compiler regression or modify the SDK without
  evidence.
- Check the real installed Python executable and version, pip availability,
  `LOCALAPPDATA`, `APPDATA`, and relevant PATH values. M6 found that the
  managed shell could redirect `LOCALAPPDATA` away from the machine's actual
  Python installation; child tests then failed to locate Python. Restore only
  the correct test-process environment when needed. Never change the IDE's
  global PATH or environment to make tests pass.
- Confirm required existing native test/build tools, and distinguish missing
  tools from a broken build. Do not bootstrap tools from the network.

### 4. Baseline build and regression

- Before implementation, build the existing CoreTests, EditorTests and IDE
  from this checkout using the repository scripts and the verified toolchain.
  Run the required baseline command:

  ```powershell
  tests\lazarus\test-migration.ps1 -IncludeVcpkg -IncludePython
  ```

- Record exact command, interpreter/toolchain paths and versions, scenario and
  check counts, failures, skips, log directory and any environment correction
  in M7.0. The M6 post-review counts above are historical reference only;
  execute and record the current results.
- If the baseline fails, reproduce and classify failures before editing M7.
  Resolve environment/toolchain causes or report pre-existing regressions.
  Do not hide, weaken, skip or rebaseline existing tests to proceed.

## Current architecture to inspect and reuse

Read `docs/LAZARUS_MIGRATION.md`, `docs/LSP_HANDOFF.md`,
`docs/MODERNIZATION_PLAN.md`, `docs/BUILDING.md` and the relevant code/tests.
The roadmap currently identifies M7 as Python DAP debugging using debugpy,
subject to dependency approval, and explicitly says to preserve GDB.

Inspect at least:

- `Source/Lazarus/PythonEnvironment.pas`: `TPythonSettings`, selected
  interpreter validation, environment creation and per-root settings.
- `Source/Lazarus/PythonProject.pas` and `LclMain.pas`: Python project roots,
  multiple-folder routing, owner resolution, active editor routing, action
  enablement, Run, and lifecycle/shutdown behavior.
- `PyrightSupport.pas`, `LclLanguage.pas` and `LspManager.pas`: per-root
  interpreter use and selective language-service context refresh.
- `Source/Debugger.pas`, `DebugReader.pas`, `LclCPU.pas`,
  `LclDebugState.pas`, and existing breakpoint/watch UI and state. Determine
  which are shared with Lazarus and which belong only to the Delphi/VCL
  debugger. Do not assume that a VCL class is the Lazarus implementation.
- `Source/ProcessRun.pas`: worker-thread callbacks, Windows quoting,
  Unicode paths, stdout/stderr draining, job containment and cancellation.
  M6 package operations safely reuse it because they are line-oriented.
  **DAP is a framed byte protocol:** do not pass DAP traffic through the
  current line-splitting `ProcessRun` interface. Build a dedicated byte-stream
  transport or a carefully tested extension that preserves all existing
  `ProcessRun` contracts. Use explicit executable paths and process-tree
  containment where supported.
- `LapisTheme`, existing native Lazarus dialogs/panels and theme tests.
- `tests/lazarus/test-debug.ps1`, `test-migration.ps1`, `EditorTests.lpr`,
  `CoreTests.lpr`, Python live tests, and existing GDB integration scenarios.

M6 split Python package responsibilities among `PythonPackages.pas`,
`PythonPackageRunner.pas` and `LclPythonPackages.pas`, rather than centralizing
the feature in `LclMain.pas`. Follow that separation: protocol/framing and
session lifecycle, interpreter-bound adapter launch, DAP data/model mapping,
and native UI integration should have maintainable responsibilities.

## Interpreter isolation and trust

- Every debug launch must capture the owning Python root and the exact
  `TPythonSettings.Executable` when the operation starts. Use the same
  configured interpreter selected by Run and Pyright. Never launch bare
  `python`, `python3`, `debugpy`, or another executable found by PATH, and
  never silently fall back to another interpreter.
- Resolve a Python file to its existing active Python folder/project using
  established workspace routing. For multiple folders, test each independent
  root and interpreter. If no selected interpreter exists, it was relocated,
  or validation fails, explain the issue and direct the user to Tools > Python
  Interpreter. Do not execute untrusted interpreter hints from project files.
- Capture root, executable, launch target, arguments and relevant settings at
  session start. Switching editor/project/interpreter must not redirect an
  active session. Keep Run/Debug settings and already-running terminal
  environment unchanged. Do not mutate IDE/global PATH or source files.
- The debuggee must launch with the same interpreter flags, working directory,
  `sys.path` behavior and environment as Python Run. Do not copy the initial M6
  package manager's isolated-mode `-I` pattern to the debuggee: `-I` removes
  the script directory from `sys.path` and breaks sibling imports. The M6
  review changed pip-only operations to `-E` from the interpreter directory;
  do not copy that package-specific environment or working directory to the
  debuggee either. Derive launch settings from the existing Run path.
- Follow the approved adapter distribution design. A bundled adapter must run
  without changing the selected user environment; a per-environment adapter
  must be verified in that exact environment. Keep the adapter runtime choice
  distinct from the debuggee's selected interpreter. If unavailable, report
  the problem and the approved setup path. Do not automatically install or
  bootstrap debugpy, use pip from PATH, create/replace a venv, or bypass
  externally-managed environment protections.
- Launch local stdio only unless a separately approved design proves a
  different transport necessary. Never expose an unauthenticated debug port
  by default. Do not persist credentials or tokens. Do not automatically
  open URLs or execute project configuration as shell text.
- Debugging executes the target program. State this clearly at the first
  explicit launch when the project or launch target is untrusted. Evaluating
  a Python expression executes it in the paused debuggee and may change
  program state; make evaluation an explicit user action and explain this
  where appropriate. No automatic expression evaluation with side effects.

## Product requirements

### Native interface and routing

- Add discoverable Python debug actions to the existing Debug menu/toolbar
  using Lapis++ native Lazarus UI and theme infrastructure. Reuse familiar
  actions where appropriate: Start/Stop, Continue/Pause, Step Over, Step Into,
  Step Out, Toggle Breakpoint, stack selection, variables/watches, Evaluate,
  and debugger output. Keep C/C++ actions bound to the existing GDB path.
- Enable and route actions according to the current Python editor/project.
  Preserve today's C++ action behavior and the message shown when no valid
  Python target exists. Do not route Python source to GDB or C++ source to
  debugpy. Define and test behavior for mixed workspaces and standalone files.
- Show session state and actionable launch/adapter errors. Keep the IDE
  responsive while starting, stopping, receiving output, stepping, and
  updating views. Do not block the UI waiting for DAP replies.
- Preserve the existing light and dark themes. Do not add a web interface.

### Debugging behavior

- Launch the current Python project entry point or current Python file using
  the project's existing Run configuration where its semantics are suitable.
  Confirm and document which launch target and arguments apply; avoid adding a
  second environment/launch configuration system in M7.
- Require Run/Debug parity for a multi-file project whose entry script imports
  a sibling module. The same interpreter, arguments, flags, working directory,
  import path and environment must produce the same program behavior.
- In M7.0 choose and document where debuggee stdin, stdout and stderr go:
  the integrated terminal, a separate console like Run, or a suitable debug
  output panel. Specify how users answer `input()` and how console lifetime,
  focus and shutdown work. Programs using `input()` must be debuggable; do not
  assume a DAP output event supplies an interactive stdin channel. Keep debuggee
  I/O separate from the adapter's framed protocol traffic.
- Support line breakpoints in files under the owning workspace. Correctly
  handle DAP initialization, launch/attach capability negotiation if needed,
  breakpoint responses/verification, configuration completion, stopped,
  continued, terminated and exited events. Support source paths with spaces,
  Unicode, and Windows separators. Make source navigation use the correct
  project and file.
- Provide continue, pause when supported, step over, step into, step out, and
  stop. Display threads, stack frames and scoped variables returned by the
  adapter. Allow selecting a frame before inspecting/evaluating. Handle
  missing values, unavailable scopes, large values and stale references
  without crashing or freezing.
- Stop on uncaught Python exceptions by default and navigate to the raising
  frame and source line. Offer an optional “raised exceptions” filter only if
  the adapter advertises it. Handle unsupported exception filters clearly.
- Provide explicit evaluate/watch behavior with clear error messages and
  bounded output. Do not pretend expressions are read-only. If M7 reuses
  existing GDB watch state or widgets, prove that adapter-specific state does
  not corrupt GDB history, breakpoints, watches, .dev files or `.layout`
  sidecars. Keep formats backward compatible; store Python-specific state
  separately when needed.
- Surface adapter stderr and DAP output in useful, bounded, secret-conscious
  logs. Do not log environment secrets, pip configuration, credentials or
  full inherited environments.
- Define explicit timeouts for adapter startup and requests. Handle malformed
  JSON, invalid/oversized Content-Length, fragmented/coalesced messages,
  unexpected events, protocol errors, adapter crash, debuggee crash, process
  launch failure, user cancellation, IDE close, and output flood. Fail the
  affected session cleanly and leave unrelated language sessions and the IDE
  usable.

### DAP process and protocol lifecycle

- Implement a byte-oriented DAP framing parser/writer: UTF-8 JSON payload,
  `Content-Length` framing, partial reads, multiple frames per read, bounded
  header/body size, sequence numbers, request correlation, response/event
  dispatch and strict malformed-frame handling. Unit-test the protocol
  independently of a real adapter.
- Use explicit `CreateProcessW`-style Windows process creation or an audited
  equivalent. Apply correct Windows argument quoting and Unicode handling;
  never concatenate untrusted project strings into shell commands. Keep
  protocol stdout separate from adapter stderr. Continuously drain both so
  neither pipe can deadlock. Avoid interactive adapter prompts. If the chosen
  console design uses DAP `runInTerminal`, handle the reverse request safely,
  validate its arguments and working directory, and track the owned process
  tree without invoking a shell for project data.
- Track the adapter and debuggee process tree. Use Windows job containment
  where possible and required by the design; do not claim cleanup if the
  process escaped. On Stop, failed launch, timeout, dialog/IDE close and
  adapter crash, close stdin, request graceful DAP termination when possible,
  then terminate the owned process tree within bounded time. Leave no orphan
  ordinary adapter/debuggee process. Do not kill processes merely by matching
  a generic executable name.
- The UI must show honest cancellation/termination status. Unlike a pip
  mutation, debugger shutdown should not report a rollback. On any test
  failure, collect child PIDs and creation/exit state and clean up only the
  test-owned process tree.

## Implementation checkpoints

### M7.0 — Preflight, architecture and dependency approval

Complete every mandatory preflight above. Read current code, document which
debugger components can be reused, propose module boundaries and the DAP
transport/lifecycle, map UI actions, define state storage and risks, and write
a focused test matrix into `docs/LSP_HANDOFF.md`. Decide and document the
debuggee console/stdin design and Run parity here. Present the concrete
dependency approval request before adding any dependency. Do not implement
until preflight and any needed approval are complete.

### M7.1 — DAP protocol core and deterministic tests

Implement protocol framing, JSON/message validation, request/event routing,
sequence/correlation, limits, timeouts and session state as testable units.
Use a deterministic fake DAP peer for parser, ordering, malformed output,
fragmentation, cancellation and failure tests. Do not require network access
or a real adapter for CoreTests.

### M7.2 — Contained interpreter-bound adapter runner

Implement async adapter launch using a captured `TPythonSettings` context,
explicit interpreter executable, quoted arguments, isolated protocol and
stderr channels, bounded output, responsive cancellation, job/process-tree
cleanup and IDE shutdown handling. Test missing/relocated interpreter,
missing adapter, startup timeout, crash and two independent environments.
Do not modify Run, Pyright or terminal environment behavior.

### M7.3 — Native Python debug session and source breakpoints

Integrate Python start/stop, routing, project/file launch, output and
breakpoint synchronization into the native UI. Preserve the C++ GDB route.
Test editing, closing or switching projects during a live session and verify
the captured target never changes. Verify Python-specific persisted state
does not alter the existing GDB state.

### M7.4 — Run control and inspection

Add continue/pause, step over/into/out, stopped state, thread/frame selection,
scopes/variables, explicit evaluate/watch and source navigation. Handle
adapter-declared capability differences without offering unsupported actions
as successful. Configure uncaught-exception breaks by default, navigate to the
raising frame, and add responsive UI and theme checks.

### M7.5 — Stabilization and focused integration

Review quoting, protocol limits, output bounds, timeouts, process containment,
shutdown, stale events, adapter failures, interpreter isolation, multi-root
routing, state persistence, theme behavior, GDB regression, Run/Pyright and
terminal invariants. Fix defects. Run all focused service, fake-peer, GUI and
live tests. Document any physical UI action that cannot be automated and any
limitation that remains.

### M7.6 — Full regression, documentation and delivery

Integrate Python debugging tests into the migration regression runner without
removing or weakening prior scenarios. Run the complete required regression
matrix, record exact counts/failures/skips, update user/build/migration/LSP
documentation and roadmap only after successful verification, then commit and
push the verified result to `lazarus-migration` with a normal fast-forward
push. Verify final branch/remote/worktree state. Do not begin M8.

## Testing requirements

Tests must accompany implementation. Prefer deterministic service tests over
fragile GUI automation. No test may download from PyPI or another public
service or depend on a changing external package version. Never install test
packages into the developer's actual interpreter.

### Core and protocol tests

Cover at minimum:

- DAP `Content-Length` parsing/writing, UTF-8 and Unicode paths, partial and
  multiple frames, CRLF headers, size limits, malformed headers/JSON and
  unsupported messages.
- Sequence IDs, request/response matching, event ordering, timeouts, duplicate
  or stale responses, session state transitions and graceful shutdown.
- Windows command-line quoting and executable/path validation; spaces,
  non-ASCII and quotes where supported; invalid project arguments must not
  become shell commands or adapter flags.
- Captured interpreter/root semantics, per-root routing, missing or relocated
  interpreter, missing adapter, no fallback to PATH and no cross-environment
  redirection when the active editor changes.
- Bounded output, stderr/protocol separation, cancellation, process exit and
  process-tree containment failure paths.
- Adapter-declared unsupported capabilities and unavailable frames/scopes.

### Live adapter tests

After dependency approval, use a disposable, isolated environment and a
deterministic local source/wheel or approved offline test bundle. Never use
the public network. If the approved adapter's distribution cannot be staged
without public access or unapproved transitive dependencies, keep those tests
explicitly blocked and do not claim M7 complete.

Verify launch, a breakpoint hit, continue, step, stack/frame selection,
variable inspection, explicit evaluation, output, normal exit, exception or
nonzero exit, Stop, cancellation, timeout, adapter crash, IDE close, and no
orphan adapter/debuggee. Verify a Unicode/space-containing venv path and two
disposable Python environments. Prove the wrong interpreter is never run and
failure leaves no process in the wrong environment.

- Run and debug a multi-file project whose entry script imports a sibling
  module. Compare output, exit status and import behavior under both paths.
- Set breakpoints before and after `input()` in a script. Continue from the
  first breakpoint, answer the prompt through the chosen console, and verify
  the second breakpoint and entered value. Test the documented console flow.
- Verify an uncaught exception stops at the raising frame and source line by
  default, and a handled exception does not. If raised-exception breaks are
  offered, test the advertised capability and its optional setting.

### IDE integration and preserved workflows

Verify:

- Python menu/action enablement for standalone Python files, one project,
  multiple Python folders with independent interpreters, mixed Python/C++
  workspace, no editor, and invalid/moved interpreter.
- Breakpoints survive intended restart/reopen behavior without changing GDB
  breakpoint/watch/history persistence.
- Editing or switching roots during a session does not redirect it; Python
  output, stack navigation and source paths resolve to the correct root.
- Theme compatibility, UI responsiveness during start/run/stop, close during
  an active session, and no orphan processes.
- Existing GDB tests (including `tests/lazarus/test-debug.ps1` standalone and
  CMake coverage), C++ build/run, CMake/vcpkg, Python Run/Stop, multiple Python
  projects, interpreter/venv settings, Pyright/clangd, terminal, themes,
  shortcuts and IDE shutdown remain functional.
- If keyboard injection cannot be exercised because the test host retains
  foreground input, document the exact skip and test the menu/action routing
  separately. Do not claim that physical UI path passed.

## Known open issues

- M5/M6 terminal UI regression runs skipped physical foreground keyboard
  dispatch because the test host retained focus. Menu/lifecycle checks and
  CoreTests routing passed; physical delivery remains unverified.
- Windows 7 was not tested. The native terminal requires ConPTY on supported
  Windows versions. Its VT support is partial; complete xterm behavior,
  grapheme clusters and complex-script shaping are not claimed.
- Process jobs cover ordinary child processes. Processes launched through an
  external service can escape containment; do not claim cleanup of such
  processes without evidence.
- The managed sandbox can prevent the pinned FPC compiler from starting with
  “Illegal System DLL Relocation.” The same compiler succeeded in the
  authorized host context during M6; verify the environment before diagnosing
  a compiler regression.
- M6 automated package tests exercised pip in disposable environments and the
  theme scenario opened the native dialog. Physical package-manager interaction
  was not fully verified by those service tests. Record any M7 UI automation
  gaps separately. Debugpy remains unapproved until the dependency gate.

## Failure handling and scope limits

- Baseline or final regressions must be reported with exact scenario, logs and
  environment facts. Distinguish pre-existing failures from M7 regressions;
  fix M7 regressions. Do not reduce coverage or label an unexecuted test as
  passed.
- Dependency approval, license review, toolchain unavailability, external
  environment policy, or inaccessible process containment are blockers to
  report honestly. Never work around them by silent downloads, administrator
  elevation, PATH/global environment mutation or disabling security controls.
- Preserve unrelated user changes and all prior milestones. Do not kill
  unrelated processes, force-update history, or overwrite another worktree.
- M7 does not include remote attach, remote/container debugging, a Python
  debugger engine, automatic environment creation, automatic debugpy
  installation, package upgrades, automatic dependency repair, debugger
  marketplace, Conda/Poetry/uv integration, Python profiling, C/C++ debugger
  redesign, automatic source edits, or M8 Spiderweb work.
- Do not silently change interpreter selection or existing Python Run,
  Pyright, package manager, integrated terminal, GDB, compiler profile,
  minimum Windows version or project file format. Any necessary substantial
  change needs explicit approval.

## Documentation and completion report

Update `docs/LAZARUS_MIGRATION.md`, `docs/LSP_HANDOFF.md`,
`docs/BUILDING.md`, the README/user-facing documentation as appropriate, and
the roadmap only after final verification. Document the DAP architecture,
approved adapter/version and acquisition, interpreter/root isolation, trust
and evaluation boundary, process cleanup, supported actions, network
behavior, offline test strategy, exact results and known limits.

M7 is complete only when:

1. Preflight and dependency approval requirements are satisfied.
2. The implementation meets the user-facing and isolation requirements above.
3. Focused Core, fake-peer, live offline and IDE integration tests pass, with
   only explicitly documented environment-bound skips.
4. The complete required regression suite passes, including all prior GDB and
   Python Run/Pyright/terminal tests.
5. Documentation and roadmap are updated with exact executed results.
6. Changes are committed and pushed to `lazarus-migration` without force.

Final report must list implemented modules and user features, architecture,
dependency approval/version, interpreter/process safeguards, exact focused
and full regression counts, failures/skips/limitations, final commit SHA,
push and branch status, and whether M7 is complete. Do not claim completion
because of time or resource limits. If blocked, leave a clean, committed
checkpoint when possible and state the precise remaining work. Do not start
M8.
