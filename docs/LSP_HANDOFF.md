# Lapis++ handoff · Native Python debugging

## M8.2 complete on m8-wip

The structural Spiderweb graph was accepted on 2026-12-23. See the [M8.2 handoff](milestones/M8_2_HANDOFF.md) and the [M8.3a baton](milestones/M8_3A_BATON.md). M8.3a changed the transport and is waiting for review with its gate closed, see its [handoff](milestones/M8_3A_HANDOFF.md) and the [review material](milestones/M8_3A_REVIEW.md).

## M8.1 checkpoint on m8-wip

See the [graph core handoff](milestones/M8_1_HANDOFF.md) for the implementation, measurements and unresolved timing variance. Stop for independent review before M8.2. The M7 release remains the migration baseline.

## M7 resume point

**M7 is complete.** The final independent M7.6 release audit approved
promotion of reviewed commit `c6f17685cbf4811e7e022c66e1bb1cc8f3b22772`
from `m7-wip` to `lazarus-migration`. The reviewed implementation was
promoted by fast-forward. The verification results and artifact hashes
below apply to the reviewed release.

### Final independent release audit

The audit recorded these nonblocking items for final stabilization.

- **P2.** A rejected breakpoint removal can leave a hidden active
  breakpoint. Add regression coverage for rejected removals and
  out-of-order responses.
- **P3.** Correct portable documentation links.
- **Coverage.** Verify the Python Inspection pane in both light and
  dark themes.

### Reviewed baseline

M7.6 was verified in the existing linked worktree on `m7-wip`, starting
clean at `d75f5c039c0a1cbf83c6ba610fa81b795f38af4d`. The origin and
upstream remotes matched the earlier handoff. Before promotion, local
and remote `lazarus-migration` were verified at `c7c541cd9c8d98728ccdf62dee538c4ccc1ba3c0`.
The FPC 3.2.2 and Lazarus 4.6 binaries matched the recorded SDK hashes.
The Windows host used WinLibs GCC 16.2.0, GDB 18.1, Clang 23.1.7,
CMake 4.5.1 and standard x64 CPython 3.14.3.

### Follow-up audit

| Finding | Resolution and evidence |
| --- | --- |
| Rejected breakpoint replacement | Confirmed. The debugger now tracks submitted breakpoint identities separately from the adapter's accepted verification. A rejection leaves surviving markers and adapter IDs intact and reports that saved changes may differ from active breakpoints. The fake peer rejected a replacement, sent a change for the old ID and accepted a retry with a new ID. Live toggles also exercised consecutive replacements for the same file. |
| Rejected variable expansion | Confirmed. Explicit rejection and timeout now reset the pending node and collapse it. The fake peer rejected the first expansion and returned all 3,000 entries on retry. |
| Mid-session nested folder opening | Confirmed. Breakpoint operations in the launch root use the captured store until teardown. The live test opened the nested folder while paused, moved the next stop to line 4 and verified that the parent retained the changes while the child store stayed independent. |
| Evaluate and Pause coverage | The late Evaluate reply is released by a retry after the test observes the timeout. The peer also withheld the `threads` reply, withheld the `pause` reply and acknowledged Pause without sending `stopped`. The test verified recovery after each and stopped on the final retry. The widget suite exercised IDE Exit during a live session and checked owned process shutdown. |
| Release execution gate | The Python migration matrix requires the live widget completion marker and the security and direct-live completion summaries. Missing arguments, a missing kit, widgets with live mode disabled and a zero-exit child with empty output each caused exit **1**. The first empty-output probe exposed a PowerShell false green, which the final guard corrected. |

- `5273f3ad39436bc9320059fc16da06acf4d410bb` — debugger corrections and targeted regressions.
- `057a724d4ea807486da39b8c716eafa8d389e4e7` — deterministic Evaluate, Pause and IDE-close coverage.
- `07401dfb23f0ef60a648fd8dddf6add69ed1c985` — mandatory live release scenarios and input evidence.
- `369c23497f2142d06b17174c1685f6c79830cfc5` — fail closed on empty live-test output.

### Verification and packaging

The development matrix passed **29/29** scenarios and the portable matrix
passed **28/28**, both with exit **0**, on the verification commit
`369c23497f2142d06b17174c1685f6c79830cfc5`. Both used `-IncludeVcpkg
-IncludePython` with the pinned interpreter and the kit extracted from
the generated ZIP. The [build guide](BUILDING.md#python-debugging-in-the-lazarus-ide)
has the reproducible command. The portable matrix adds `-Portable` and
uses the staged executable in place of the development build step.

| Suite | Passed in each matrix |
| --- | ---: |
| CoreTests with toolchains | 426 |
| EditorTests with toolchains | 533 |
| Terminal backend / terminal UI | 44 / 9 |
| GDB standalone / CMake | 16 / 16 |
| Python editor, projects, Run, Pyright and usability | 190 |
| Offline Python package manager | 13 |
| Live debugger widgets and deterministic peer | 196 |
| Debugger security | 21 |
| Direct live debugpy, both builds | 62 |

Logs for the final development and portable matrices are in
`third_party/out/regression-70d7ee497d7e4eb4847489403ec681bc/` and
`third_party/out/regression-7917051935a9446bad4dfe8708d625df/`.
`third_party/out/m76/verification-summary.txt` records per-scenario
counts and exit codes. The production follow-up run passed **184** focused
checks before the release coverage additions. The first integrated
development run also passed **29/29** with exit **0**. The release
negative probes and packaging logs are alongside the summary.

In each final run, the host did not give the IDE foreground input.
The terminal UI recorded **one** OS keyboard skip. The debugger
recorded **seven** physical shortcut skips and **two** physical gutter
click skips. It exercised **nine** LCL or Win32-message fallback paths
and passed all functional assertions. The dedicated-console test
entered text through the Windows console input buffer and inspected
the value at the second breakpoint. Windows 7 and other CPython minors
remain unverified. Unpaged adapter replies remain subject to the
8 MiB DAP message cap.

`scripts/make-python-debug.ps1` assembled the optional
`Lapis-Python-Debug-1.8.22.zip` from the pinned offline wheels and source
with exit **0**. The ZIP has **682 entries** and **23,246,298 bytes**.
Its SHA-256 is
`D980E484F604B7D9CF99E7CEFB0B10A2D4CE846D6312BF95DB48E2DDC265D8C6`.
The release suites used its extracted contents.

`scripts/make-portable.ps1 -Lazarus -IncludeVcpkg` staged the
matrix-tested copy `dist/Lapis++-Lazarus.m76-113befd161c8` with exit **0**.
The portable tests populated vcpkg working folders in that copy. The clean
delivery folder `dist/Lapis++-Lazarus.m76-clean-9c638d032422` was restaged
with exit **0** and includes the final README and migration guide. It
contains **43,100 files** and **1,818,797,745 bytes** after smoke testing.
The IDE's SHA-256 in development, in the matrix-tested copy and in
the clean folder is
`1C7EEFCA0FD176C2F9F4EA34898CD5685094B65EB60C2A5BA255A0BF579A5CC7`.
The pre-existing default portable folder was restored after both builds.

The packaged IDE loaded the produced optional ZIP, hit a real Python
breakpoint and continued to exit code **0**. The first smoke attempt
on the clean copy saw normal debuggee exit but timed out waiting for IDE
close (exit **1**). The smoke driver was adjusted to handle the IDE's
second-close prompt if session teardown is still pending. The clean
copy then passed both smoke checks with exit **0**. The optional kit
was removed from the base folder after verification and remains
available as the separate ZIP. The `packaged-smoke*.log` and
`portable-artifact*.txt` evidence is in `third_party/out/m76/`.

### Previous M7.5 checkpoint

M7.5 stabilization was performed in the existing linked
`.codex\worktrees\lazarus-migration\Lapis-CPP` worktree on `m7-wip`.
The worktree started clean at `40b39c91574dd27a5942ffaeb9663572bda3016e`,
matching `origin/m7-wip`. Origin is `JaimeAzcona/Lapis-CPP` and upstream is
`Embarcadero/Dev-Cpp`. Local and remote `lazarus-migration` were verified
at `c7c541cd9c8d98728ccdf62dee538c4ccc1ba3c0`.

| Audit | Disposition and verification |
|---|---|
| P1.1 Focused exit status | Refuted at the pinned HEAD. The focused branch exits `RunSuite`, then the outer program checks `Failures`. A temporary assertion inside that branch produced exactly one failure and exit **1**. The control exited **0**. The probe was removed. |
| P1.2 Inspection deadlines | Confirmed. Stale inspection requests remained pending and their common deadline terminated the worker. Scope retirement now removes obsolete inspection requests and a current inspection timeout reports an error while keeping the session. A delayed peer verified a stale scope reply after a frame switch and deadline, watch timeout, ignored late Evaluate response and successful retry. CoreTests retained the required-request deadline, startup timeout and adapter-crash cleanup checks. |
| P1.3 Nested breakpoint ownership | Confirmed. A nested marker changes the current-file Run root even when the open parent folder owns the editor's breakpoint store. Debug uses the same interpreter and working-directory settings as Run, takes breakpoints from the editor's store and sends only paths inside the launch root. The live fixture hit the nested file's breakpoint, removed the next one while paused and checked the reopened tab and on-disk parent store. |
| P2.4 Relocated and joined breakpoints | Confirmed. The marker lookup previously matched only the resolved line after verification. Toggles now remove all requests matching the requested or resolved line. Collapsed saved locations persist once and are coalesced for the next session. Model coverage exercised both toggle locations, a collision, a line join and reopening the store. |
| P2.5 Breakpoint verification | Confirmed. Verification was derived only from the original reply and cleared on tab close. Track the adapter ID and original adapter line, accept matching changed events and preserve verification while remapping edited lines on reload. The delayed peer verified an initially unverified imported source. Model coverage rejected events for removed or unrelated breakpoints. The live debugpy fixture hit a relocated breakpoint in an imported module and preserved it when the tab reopened. |
| P2.6 Closing a Python owner | Confirmed. Folder removal did not stop its session. Closing now stops the session after save prompts succeed. The focused test kept the session paused after unrelated folder close and cancelled save, then confirmed the session ended and the owned debuggee process exited after owner close. |
| P2.7 Start after build or GDB | Confirmed. The actions were refreshed on tab change but not when the busy state ended. Build completion and GDB Stop now refresh them. The mixed widget test switched tabs during a real build and a live GDB session, continued both debuggers from the other language and invoked F5 from the same Python tab after GDB Stop. |
| P2.8 Pause acknowledgement | Confirmed. A successful reply could leave Pause pending indefinitely. Pause requests and the subsequent wait for a stopped event have recoverable deadlines. The peer acknowledged the first Pause without stopping, then stopped on retry. |
| Paging | Confirmed the placeholder assertion could pass before data arrived. The live list test checks the IDE pages, debugpy's nested range of indices 100–119, item 119 and the absence of further pages. The fake peer supplied a 3,000-entry unpaged scope, and every entry was checked across 30 pages. The IDE retains the original parsed array for large replies without cloning it. |
| Real entry points and console | Exercised LCL shortcuts, SynEdit gutter hit-testing, both live mixed-tab flows and an IDE-started Python session with breakpoints before and after `input()`. Test keystrokes entered through the debuggee's Windows console input buffer, and Evaluate returned `'M7 answer'` at the second stop. The direct live debugpy console checks also passed. |

### Implementation commits

- `8baba8970dffc4664cb3460cc75a08ed18bab3e9` — inspection request lifetime and deadlines.
- `2ef50b888f35a1dd5a022534ba873fc67ed7c2a0` — nested-file breakpoint ownership.
- `e7e37752e530bb782ff71549ce0a663f94ace59d` — relocation, collisions and verification.
- `dc80a767072ac66d049bffc00f3fcc75dcda6d32` — build/GDB action refresh, owner close and Pause recovery.
- `31b4d4d0232a28f27c9fbaea28c0d19e9d45f778` — integration regressions and paging cache ownership.

The pinned FPC **3.2.2**, Lazarus **4.6**, GDB **18.1**, CPython **3.14.3**
and debugpy **1.8.22** were used on Windows. The FPC and lazbuild SHA-256
hashes matched the recorded tools. The sandbox reported the known DLL
relocation error and could not resolve GitHub. The authorized host ran
the pinned binaries and verified the remote refs.

| Verification | Result |
|---|---|
| `scripts/build-lazarus.ps1 -Target Core -Toolchains` | **426 passed**, exit **0** |
| `scripts/build-lazarus.ps1 -Target EditorTests` | **457 passed**, exit **0** |
| `scripts/build-lazarus.ps1 -Target IDE` | Build succeeded, exit **0** |
| `EditorTests.exe --python-debug -c <isolated config>` | **173 passed**, exit **0**. Two disposable virtual environments, including a Unicode path. |
| `EditorTests.exe --python-usability -c <isolated config>` | **18 passed**, exit **0**, automatic interpreter discovery |
| `python-debug-security.py` against the staged kit | **21 passed**, exit **0** |
| `python-debug-live.py` against the staged kit | **62 passed**, exit **0**, native and universal |
| `test-debug.ps1` standalone and `test-debug.ps1 -CMake` | **16 passed per mode**, both exit **0** |

Windows host logs are in `third_party/out/m75/`, with the failure probe in
`third_party/out/m75-baseline/control-fail.log` and the passing control
in `control-pass.log` beside it. The initial focused fixture run exited **1** with **32 passes and 21 failures**. It corrupted
the Unicode interpreter path through the ANSI environment accessor.
Reading it as UTF-8 resolved that failure. The P1 run using ASCII paths
passed **78** checks with exit **0**. The first strengthened paging run
had **165 passes and 2 failures**. The run retained as
`focused-fixture-diagnosis.log` had **166 passes and 5 failures** from
fixtures assuming a flat adapter list and forward relocation. The final
assertions check the pinned adapter's nested range and backward relocation.

The host did not give the test IDE foreground focus. Physical F4, F5 and
F6 delivery and physical gutter clicks were unverified in Python and
C++ (**7 keyboard and 2 mouse skips**). The shortcut and hit-testing
fallbacks passed. The console test used its Windows input buffer without
requiring physical foreground input. Windows 7 and other CPython minor
versions remain unverified.

**Ready for M7.6.** The focused matrix passed with the documented input
limitations. The full migration regression and M7.6 delivery work are
pending. This checkpoint is for `m7-wip` only.

### Previous M7.4 checkpoint

* Work on `m7-wip` in `.codex\worktrees\lazarus-migration\Lapis-CPP`.
  M7.4 implementation is committed at
  `9d472f6be11f15d6f9699dd257d8cec76a923dcd`; this handoff follows it.
  `lazarus-migration` remains at `c7c541cd9c8d98728ccdf62dee538c4ccc1ba3c0`.
* M7.0–M7.4 are complete. Python run control, native threads and stack
  selection, scoped variables and paging, explicit evaluation and session
  watches, exception filters and source navigation are integrated. Debugpy
  returns unpaged variables, so the pane caches the response and displays
  pages of 100. References are invalidated on resume and frame change.
  Expected disconnect diagnostics are classified during shutdown. GDB
  routing and state remain unchanged. The approved adapter, debuggee and
  runner security behavior were unchanged.
* Final authorized host verification built the IDE with the pinned SDK.
  CoreTests with `-Toolchains` passed **422** checks, EditorTests passed
  **457**, focused `--python-debug` passed **74**, and unattended
  `--python-usability` passed **18** with automatic interpreter discovery.
  The Python security suite passed **21** checks and the live suite **62**.
  `test-debug.ps1` passed **16** in standalone mode and **16** in CMake
  mode. Full migration regression was not run.
* Earlier focused live run had **55 passed / 10 failed**. A frame-readiness
  race caused cascading failures, and the evaluation fixture relied on
  name lookup within the same expression. Corrected both and reran with
  **66 passed**, then expanded paging and raised-filter coverage and ran
  **74 passed** twice. Initial IDE compilation attempts corrected Pascal
  declaration and boolean syntax errors. The first Core build failed on
  an LCL dependency, removed from the inspection model. Final builds and
  tests passed. The usability suite passed twice without a supplied
  interpreter path.
* Open limits include physical keyboard delivery, Windows 7, and other
  Python versions. Menu and action routing were tested directly. Full
  stabilization and regression remain for the subsequent milestones.
* **Next step** — Perform the M7.5 stabilization review on `m7-wip`.

## M7.0 preflight record (approval since granted)

## Verified M6 baseline

* Origin `https://github.com/JaimeAzcona/Lapis-CPP.git`, upstream
  `https://github.com/Embarcadero/Dev-Cpp.git`. Under `C:\Users\jazco`,
  `Projects\Lapis-CPP` was clean and detached at
  `b3427effedccbd0f45a8e913b2066faeebca3904`. The clean branch worktree
  `.codex\worktrees\lazarus-migration\Lapis-CPP` started there too. Only
  that worktree was fast-forwarded to the prompt-only remote update
  `bc885a176cb811ba1caec0d2b8bd5dfa5e88161b`. The reviewed
  `19b69446a38249cc652b4a82e28ca0a7dce14325` is an ancestor. The detached
  `Projects\Lapis-CPP-upstream` at `882c23760e3b66be75b877a8d1e33aee9f52e44f`
  retained 8 modified and 11 untracked Delphi files. No changes there.
* The new offline runner fixture reproduced pip treating the venv's
  `Scripts` folder as the project. Section 0 runs only requirements installs
  from the selected file's directory. The selected Python uses `-E -c`
  with a fixed script removing the implicit cwd entry before loading pip
  via `runpy`. No interpolation of user arguments. Live tests installed
  `-e .` and a relative wheel in separate disposable environments despite
  local `pip.py` and `pip/` shadows. Focused Core with `-Toolchains` passed
  353 checks and `tests\lazarus\test-python-packages.ps1` passed 13 after
  rebuilding CoreTests. Normal push verified clean local and remote
  `lazarus-migration` at **`152db3b54d9046bce775caec7d08512c0d0cdc17`**.
* Ran `powershell.exe -NoProfile -NonInteractive -File tests\lazarus\test-migration.ps1 -IncludeVcpkg -IncludePython`
  twice in the branch worktree. Each rebuilt CoreTests, EditorTests and
  the IDE via `scripts/build-lazarus.ps1`. The second run tested the exact
  section 0 tree before commit. Log names below are under `third_party\out\`.

| Tree | Scenarios | Core | Widgets | Terminal backend / UI | Live Python / offline packages | Log directory |
|---|---:|---:|---:|---:|---:|---|
| bc885a1 | 26/26 | 351 | 529 | 44 / 9 | 190 / 11 | `regression-fab7ce6868cd44d68f8fa276dbab2b29` |
| 152db3b | 26/26 | 353 | 529 | 44 / 9 | 190 / 13 | `regression-ba1fb8f6b8b54557a69f3eb35f6540e6` |

Zero failed scenarios. Each terminal UI run skipped OS keyboard delivery
because the test host retained foreground focus. Routing and menu tests
passed. Physical key delivery and Windows 7 remain unverified.

### Build and dependency inventory

* Windows PowerShell 5.1.26100.10248, Git 2.56.0.windows.3. Lazarus 4.6
  at `third_party\lazarus\sdk\{app}\lazbuild.exe`, Win64 x86_64, Win32
  LCL, local `third_party\lazarus\config`. Under that SDK,
  `fpc\3.2.2\bin\x86_64-win64\` contains FPC, ppcx64, windres, cpp and
  `fpc.cfg` pointing to branch units. All six file hashes matched across
  the two Lapis checkouts. Sandbox FPC and lazbuild both failed with
  “Illegal System DLL Relocation”. The same binaries reported 3.2.2 and
  4.6 and built successfully in the authorized host context. SHA-256
  for FPC `8ba500bbb84bd7100c169f151082b1461e9241e4491e0f6f38f2376bec49c319`,
  lazbuild `9554983fff43cfe5b5cef9a8374a37ff8a152e2de9c40c5750e723501f6edfd1`.
  Installer and innounp 2.72 hashes matched `scripts/fetch-lazarus.ps1`.
  SDK includes GPL/LGPL and modified LGPL texts.
* Under `third_party\toolchains`, `winlibs-gcc\bin` GCC 16.2.0 r3 and
  GDB 18.1, `llvm-mingw\bin` Clang/clangd 23.1.7 (20261202),
  `cmake\bin` 4.5.1 and `ninja` 1.13.2 matched the other checkout's
  executable hashes. Its four cached archives matched `fetch-toolchains.ps1`.
  See [tool licenses](../third_party/README.md) and `make-portable.ps1`
  for notices. MIT vcpkg 2026.10.16, `third_party\vcpkg\vcpkg.exe`
  2026-09-26 matched `fetch-vcpkg.ps1` SHA-256 and signature. Branch
  staging lacks nested Git metadata. All 14,349 expected file sizes
  matched the local checkout at `9eec002df1cd109f8f104cd966a763daf9751489`.
  Existing binary cache and both vcpkg test fixtures worked.
* Host `LOCALAPPDATA=C:\Users\jazco\AppData\Local`, `APPDATA=C:\Users\jazco\AppData\Roaming`.
  Sandbox LOCALAPPDATA pointed inside the Codex package. Host tests
  inherited correct values without overrides. PATH puts WindowsApps
  aliases before `%LOCALAPPDATA%\Python\bin`. Actual interpreter
  `C:\Users\jazco\AppData\Local\Python\pythoncore-3.14-64\python.exe`
  is CPython 3.14.3, win-amd64, GIL enabled, pip 26.2.2. No global changes.
* `scripts/make-python-tools.ps1` pins Node 24.24.0 and Pyright 1.1.414
  (MIT with bundled notices). Verified archive SHA-256 / SHA-512 and
  all 38 hashes in `scripts/python-notices.sha256` under
  `third_party\out\python-tools-1.1.414-24.24.0\stage-be4dacbea5df41d18c80cadc6ad12702\Tools\Python`.
  Existing assets include LSP peers, console input fixtures and local wheel
  builders. LLVM's `lldb-dap.exe` targets native debugging. No debugpy
  in selected Python, PATH, staged kit or repository test assets.

## Approval request and distribution

Recommend **debugpy 1.8.22 as a separate optional offline bundle** under
`Tools\PythonDebug\1.8.22\cp314-win_amd64`. Keep the IDE, Python tools
kit and user environments unchanged. Initial target is standard x64
CPython 3.14 including the installed 3.14.3. [PyPI](https://pypi.org/project/debugpy/1.8.22/)
and [tagged setup](https://github.com/microsoft/debugpy/blob/v1.8.22/setup.py)
require Python >=3.10, classify 3.10–3.15 and publish a specific cp314
Win64 wheel. This establishes upstream compatibility, pending live tests.
Reject mismatched ABI, architecture or free-threaded builds with guidance.
Other minors need separately verified matching artifacts before support.

| [PyPI release metadata](https://pypi.org/pypi/debugpy/1.8.22/json) | Bytes | Published SHA-256 |
|---|---:|---|
| `debugpy-1.8.22-cp314-cp314-win_amd64.whl` | 5,397,429 | `d593a330297332ec435f3965c448b6d500e03f33675cf2063178bc76377a788e` |
| `debugpy-1.8.22.tar.gz` for corresponding source review only | 1,710,877 | `e489c7268e1c7b41e13b438d9c533d2a7af73fb59bf8cd30fead8286c1c39c4e` |

* [Microsoft tag v1.8.22](https://github.com/microsoft/debugpy/tree/e2208059db34fa1055c809ff0b303ae1cf1868d7).
  No declared `Requires-Dist`, extra or external transitive install.
  Includes vendored pydevd 3.5.0 and native support. Two Python processes
  during debugging, one extracted copy per ABI, no bundled interpreter or
  resident service. Measure extracted size, native imports and RSS after
  approval. Stop for review on any extra runtime or test prerequisite.
  Existing FPC/LCL, Windows APIs, PowerShell, CPython stdlib and disposable
  venvs suffice for the proposed tests. No pytest, compiler for extensions,
  separate pydevd install or online pip resolution.
* **Bundle.** After approval only, a maintainer may acquire these exact
  artifacts from PyPI outside tests, verify hashes, inspect contents and
  publish the checked kit, manifest, notices and source. Users explicitly
  unpack it beside the IDE. Verify the manifest and version before use.
  One offline copy serves multiple venvs. Lapis++ maintainers own advisory
  monitoring, pin changes, security updates, retesting and redistribution.
* **Per environment.** Less IDE packaging. Each selected environment
  needs a compatible wheel, writable site and explicit user setup, even
  offline. Verify origin/version each time. Copies multiply, project
  dependencies can drift and users must patch each environment. No shared
  environment changes, automatic setup or externally managed overrides.
  Upstream notices still apply. Supplying wheels ourselves entails
  redistribution review here too.
* Retain [Microsoft MIT](https://github.com/microsoft/debugpy/blob/v1.8.22/LICENSE),
  complete [ThirdPartyNotices.txt](https://github.com/microsoft/debugpy/blob/v1.8.22/src/debugpy/ThirdPartyNotices.txt)
  and [pydevd LICENSE-EPL](https://github.com/microsoft/debugpy/blob/v1.8.22/src/debugpy/_vendored/pydevd/LICENSE-EPL).
  Include all embedded Python, Apache, BSD and MIT notices, including
  IPython, Spyder, six, WinAppDbg, XML-RPC and bytecode. Keep the adapter
  separate from GPL IDE code. Before redistribution verify corresponding
  source coverage for all [EPL-1.0](https://www.eclipse.org/legal/epl-v10.html)
  components including binaries, provide source and instructions, preserve
  attribution and review distribution terms. Block release on gaps.

## Proposed launch and trust boundary

**Why a bootstrap is needed.** Upstream's [entry point](https://github.com/microsoft/debugpy/blob/v1.8.22/src/debugpy/adapter/__main__.py)
calls `clients.serve` even for stdio. Its [launch path](https://github.com/microsoft/debugpy/blob/v1.8.22/src/debugpy/adapter/launchers.py)
also opens a launcher socket, and the [launcher](https://github.com/microsoft/debugpy/blob/v1.8.22/src/debugpy/launcher/handlers.py)
adds `-X frozen_modules=off` on 3.11+. A plain module invocation would
leave a second DAP listener and change Run flags. An output event cannot
answer `input()`.

Propose two small version-locked, first-party entry scripts, no upstream
edits. Keep IDE↔adapter DAP **stdio only**. Start the captured executable
in isolated mode for the adapter only, importing from the verified kit.
Initialize [Client("stdio")](https://github.com/microsoft/debugpy/blob/v1.8.22/src/debugpy/adapter/clients.py)
directly, without the TCP client or launcher listeners. Set a fresh
256-bit adapter token before serving. Use internal DAP `attach` in
connect mode solely for the child we launch. Validate the
`debugpyWaitingForServer` endpoint as an ephemeral numeric loopback
endpoint owned by this adapter. Never use `attach.listen` (clears the
token), PID injection, shell commands, reverse `runInTerminal` or remote
addresses. Reject unsupported reverse requests.

**Separate approval needed** for debugpy's single internal loopback
connection between the adapter and pydevd. The debuggee calls
[`debugpy.connect`](https://github.com/microsoft/debugpy/blob/v1.8.22/src/debugpy/server/api.py)
with that token, subprocess tracing off, then waits for configuration.
[Server authentication](https://github.com/microsoft/debugpy/blob/v1.8.22/src/debugpy/adapter/servers.py)
must succeed before accepting the child. Use private inherited pipes for
secrets, never arguments, environment, files or logs. Check the child
PID and close the listener after connection. These private APIs require
a focused proof after approval. Fail closed if isolation, authentication,
Run parity or containment cannot be demonstrated. No fallback to a stock
listening adapter.

### Target, console and environment

* Use `LclMain.ExecuteActionClick` and `RunPython` routing. Python F5
  uses `ActivePython` (deepest `PythonOwner`, then selected Python node)
  and `TPythonProject.Entry`, otherwise the standalone editor. Add Debug
  Current Python File mirroring Run Current (id 9, `PythonRoot(script)`).
  Show the resolved target, especially with a selected tree node. Keep
  existing missing target/entry messages and no-editor C++ defaults.
  Require a saved target and explicit consent for untrusted code before
  running. Offer to save modified same-root buffers. Cancel does nothing.
* Load personal `TPythonSettings` once per launch. Check nonempty
  `Interpreter` and `SelectedPythonUsable` **before** using `Executable`
  (empty selection permits discovery). Validate absolute path, venv
  config/home, Python version and ABI asynchronously. Reject aliases and
  relocation, guide to Tools > Python Interpreter. Never run project
  hints, search PATH, or call `CreateEnvironment`. Freeze root, executable,
  target, args, cwd and child environment. `LclLanguage.PythonChanged`
  retires only matching `TPyright` via `TLspManager`. Keep DAP independent
  of that lifecycle and of Pyright's missing-interpreter sentinel.
* Match `TBuild.RunPython` and `PythonWorkDir`. Reuse `BuildEnvironment`
  with interpreter directory first on child PATH, root-relative or
  absolute cwd, validated NAME=value overrides and captured-mode encoding
  defaults when applicable. Preserve Windows argv including empty, quoted
  and Unicode arguments. No interpreter flags on the debuggee. The child
  bootstrap loads only the pinned adapter, restores script argv, normal
  script import path (respect safe-path), and Run environment including
  undoing debugger-only overrides before executing as `__main__`.
  Compare sibling imports and effective settings against Run. Report any
  unavoidable difference before proceeding.
* Always open a dedicated `CREATE_NEW_CONSOLE` for the debuggee, even
  when Run output capture is enabled. Users type directly there and read
  program stdout/stderr there. Request focus on launch, navigate to the
  editor on stop, allow Alt+Tab back for input. Close the console on exit
  or Stop, display exit code in the IDE. No ConsolePauser, shell, ConPTY
  session changes or protocol handles in the console. Closing its window
  ends that session. Keep DAP output and adapter errors in a bounded panel.

## Lazarus integration and verification plan

* **Routing.** `Source/Debugger.pas` is Delphi/VCL. Lazarus uses
  `LclDebug.TDebugController`, shared `DebugReader` MI records and
  `LclCPU`. Preserve `baDebug`, profile lookup, WinLibs fallback, MI2,
  CPU/instruction actions, Run to Cursor and GDB Command. F5/F4 are
  currently marked C++ only. Other Debug actions call GDB directly and
  `FDebug.Bind` installs gutter, markup and edit callbacks on every editor.
  Route menu, popup, shortcuts, CompilerBar and gutter consistently,
  including Save As. Start and breakpoints follow source language.
  Control follows the sole live session even after switching tabs.
  Block conflicting builds or another debugger. Keep Python Stop available.
* **Native UI and state.** `LclPythonDebug` owns themed native panes using
  `LclTheme.ThemeControls`, `LapisTheme` and `LclDarkPaint`. Share action
  meanings for Shift+F5 Stop, F6 Continue, F7 Next, F8 Step Into,
  Shift+F8 Step Out and Ctrl+F5 Evaluate. Add Pause. Gate on state and
  capabilities. Inspect threads, frames, scopes and lazy paged variables.
  Warn that evaluation executes code. Evaluate/watch only on explicit
  request, never refresh expressions automatically. Invalidate references
  on resume or frame/session change. Borrow edit tracking and line mapping
  patterns. Store Python breakpoints by root and relative path in separate
  personal `config\python-debug\<root-hash>.ini` files using generic
  `LclDebugState` section helpers. Keep watches session-local. Never pass
  Python data to `SetDebugOwner`, GDB history, `[Debugger]`, .dev or .layout.
* **Transport.** `DapProtocol` handles byte framing and strict UTF-8 JSON.
  `DapTransport` owns independent queued stdin writes and continuous
  stdout/stderr readers. `ProcessRun` merges and splits lines. `LspClient`
  resynchronizes malformed headers and discards stderr. Neither is a
  suitable DAP transport. Reuse lifecycle patterns from `LspLifecycle`
  and generation guards from `DebugReader`, with independent IDs. Limit
  headers to 8 KiB, bodies to 8 MiB, displayed logs to 256 KiB and
  displayed values to 16 KiB. Bound queues, batch UI events, redact
  secrets, never log raw traffic. Fail on invalid lengths, malformed
  payloads, partial EOF or protocol queue overflow.
* **Session.** `PythonDebugRunner` owns the snapshot, Windows quoting,
  explicit `CreateProcessW`, Unicode environment and handle allowlists.
  Start both processes suspended, require kill-on-close job assignment
  before resume. `DapSession` tracks sequence, pending requests and
  starting/configuring/running/stopped/closing states. Initialize, attach,
  wait for `initialized`, replace breakpoints per file (including empty
  sets), reconcile verified/moved lines, set advertised `uncaught` by
  default, opt in to `raised` only if offered, then `configurationDone`.
  Allow deferred attach response. Report unsupported filters. Map
  events through `PythonDebugModel`, navigate to the raising frame, guard
  stale replies and validate source ownership. Handle continued, exited
  and terminated separately. Use the owned process for actual exit code.
* **Shutdown.** 10 s startup, 5 s ordinary requests, 2 s graceful close.
  Never wait on the UI thread. On Stop, owner close, IDE close, timeout,
  malformed data or crash, retire callbacks, request disconnect with
  termination where possible, close protocol stdin and force remaining
  owned job members at deadline. Verify exit, surface unresolved PIDs,
  never kill by name or promise cleanup of service escapes. Integrate
  with `FormCloseQuery` and `FormDestroy`. No automatic relaunch.

| Phase | Required evidence after approval |
|---|---|
| M7.1 | CoreTests and local fake peer, fragmented/coalesced frames, CRLF and Unicode byte lengths, duplicates, invalid/oversized input, out-of-order and stale replies, unknown messages, capability gaps, floods, EOF, cancellation and deadlines. No adapter required. |
| M7.2 | Offline, hash-verified local kit only. Prove stdio isolation, token rejection, loopback ownership, no client listener, no secret logging, Unicode/space paths, two disposable venvs, missing/moved/wrong interpreter or kit, quoting, job failure, crash and orphan checks with PID/creation evidence. |
| M7.3–4 | EditorTests and live IDE, independent roots, nested and standalone files, mixed/no editor, missing entry, explicit trust, Save As, edits/reload/reopen, owner switching, breakpoints before and after console input, entered value, stepping, pause, frame selection, large/stale values, explicit evaluate, handled vs uncaught and optional raised exceptions. |
| M7.5–6 | Compare multifile Run and Debug imports, argv, flags, cwd, environment, output and exit. Test both themes, console close, Stop, IDE shutdown and crash. Preserve existing disabled-GDB assertions and add Python routing checks. Verify GDB state round trips and both `test-debug.ps1` modes, Run, Pyright/clangd, terminal and all prior migration scenarios. Record any foreground-input skip separately. |

No live adapter or M7 implementation results yet. Keep live tests blocked
without an approved offline artifact. Do not advance to M8.

---

# Lapis++ LSP handoff · M6 package manager · 2026-12-16

M5 completed at `ec32aa8`; a localized post-completion review fixed shortcut
routing, AltGr handling, selective IDE key forwarding, and redundant ConPTY
resize calls. See the M5 post-completion source review in
`LAZARUS_MIGRATION.md` for scope, tests, and limits. The UI harness reached the
terminal panel and lifecycle checks, but the managed test host retained the
foreground input queue, so synthetic OS shortcut delivery could not be
asserted there. CoreTests covers the application's shortcut decision and
terminal key routing. Do not claim Windows 7 verification. That M5 review did
not start a later milestone.

## Resume here — M6 complete

M6 is implemented and verified on `lazarus-migration`. It reuses per-root
`TPythonSettings`, active Python project routing, `ProcessRun` job containment
and the existing theme infrastructure. Package service, asynchronous runner
and native dialog responsibilities are split across `PythonPackages`,
`PythonPackageRunner` and `LclPythonPackages`.

Full verification passed all 26 scenarios: 343 Core checks, 529 widget
passes, 44 terminal backend checks, 9 terminal UI passes with one documented
foreground-input skip, 190 live Python passes, and 9 offline package checks.
See the M6.0 section in `LAZARUS_MIGRATION.md` for architecture, environment
restoration details and limitations.

## Current M5 review checks

* Terminal toggle uses its loaded configurable menu shortcut in terminal or
  editor focus; unsafe conflicting toggle bindings are rejected.
* Terminal focus allows only Toggle, Run, Compile, Compile and Run, and Full
  Screen through the IDE dispatch path. Customized IDE shortcuts that collide
  with shell input are left with the terminal.
* Ctrl+Alt text input follows the Unicode path; ordinary Ctrl+letter controls
  remain supported.
* The renderer and ConPTY share the bounded screen dimensions. Repeated output
  polling does not resize ConPTY; actual size changes are applied once and
  failed requests do not update recorded dimensions.

Verification: `tests\lazarus\test-migration.ps1 -IncludeVcpkg -IncludePython`
passed all 25 selected scenarios. CoreTests: 318 checks; terminal backend: 44
checks and 52,428,939 streamed bytes; widgets: 529 PASS; live Python: 190
PASS; terminal UI lifecycle: 9 PASS and 1 foreground-input SKIP. The focused
terminal backend run also passed 44 checks. Physical keyboard shortcut delivery
was not verified because this managed test host kept its terminal as foreground.

Current review worktree: `C:\Users\jazco\Projects\Lapis-CPP` (detached at
the requested base because another linked worktree holds the branch). Preserve
that other worktree; publish this worktree's verified commit with
`git push origin HEAD:refs/heads/lazarus-migration`.

---

Historical M3 handoff notes follow.

# Lapis++ LSP handoff · M3 complete · 2026-12-15

**M2 is complete (M2.R and M2.5–M2.8). M3 started from d0dd9a5.**
M3.P (carryover), M3.4 (rename preview and safety), M3.1 (definitions
and references), M3.3 (navigation history) and M3.2 (symbols 05dda5a,
opt-in clangd background index 868eaf6: it needs a database clangd finds
itself, skips the per-file command push then, and writes
`<root>\.cache\clangd\index`), M3.6 (Escape cancels every pending
request, silent no-ops now explain) and M3.5 (code actions: edit-only,
through PrepareEdits; server commands are counted and refused, never run)
are done. **M3 is complete**: the full `test-migration.ps1 -IncludeVcpkg
-IncludePython` run at 5f00de8 passed 21/21 (262 core, 475 widgets, 133
Python live, 0 FAIL). After M3 the opt-in index also covers Lapis CMake
builds (`--compile-commands-dir` at `build\lapis-<profile>`, rebound on a
profile change). M3.P P4 is resolved with multiple Python project folders;
P5 stays deferred. M4.0–M4.9 are verified and M4 is complete.
The roadmap and current checkpoints are in the migration notes. Search menu tags in
TLanguageActions.Request: 0–7 LSP, 8/9 Back and Forward, 10/11 file and
workspace symbols, 12 code actions. All result jumps go through GoTo1.
FPC initialize capabilities live in `LspWorkspace.InitializeParams` (the
builder in LspSession is the Delphi path). For
current M3 status, see Resume here in the migration notes. Every server
WorkspaceEdit must go through TLanguageActions.PrepareEdits:
ParseWorkspaceEdit, then LspEditPlan, then the preview, then
ApplyEdits. Do not add another path. The M2 record below is kept as reference.

[LAZARUS_MIGRATION.md](LAZARUS_MIGRATION.md#resume-here) remains authoritative.
Use the existing linked worktree for `lazarus-migration`. On this PC that is
`C:\Users\jazco\.codex\worktrees\lazarus-migration\Lapis-CPP`. The original
checkout is on `modernization` and must stay untouched. Verify the current
directory with `git status -sb`, `git log -5 --oneline` and a fetch. Stop for
unexpected edits. Commit an In progress entry under Resume here before each
new subsection. After verification, refresh both documents, commit the
relevant files explicitly and push only `HEAD:refs/heads/lazarus-migration`.

## Multiple Python folders

File > Open Folder adds each normalized root to the project tree. The active
Python editor's folder takes priority, followed by the selected Python
tree node. Without either, folder commands report that a selection is
needed. Run uses the folder's entry and personal settings. Run Current
Python File uses the active editor. Close Folder prompts for modified
Python buffers, closes only that folder's Python editors and retires its
Pyright session. Other roots remain bound. The project file stays shareable
and personal interpreter and run settings remain per root.

The focused `test-python.ps1 -ProjectsOnly` passed with 91 PASS lines
and no failures. The full `test-migration.ps1 -IncludeVcpkg -IncludePython`
passed 21/21 with 262 core checks, 482 widget PASS lines and 155 Python
live PASS lines, with no failures. The run includes Unicode paths, close
cancellation and C++ compilation alongside Python folders. Logs are in
`third_party\out\regression-e316f9546b7a48a5835ae8fa7bd7c1eb`. There is
The follow-up below supersedes the activation-only refresh and relocation
limits. M4 remains unstarted.

## Python project management follow-up

The per-root Windows notification worker uses overlapped
ReadDirectoryChangesW. Relevant name changes are coalesced for 400 ms up to
two seconds during continuous activity. Scans run on the worker and the
one-second UI timer applies changed nodes. Missing or inaccessible folders
retain the last good snapshot and are retried after five seconds. Closing
signals the worker and a cleanup thread releases its I/O resources. The
5,000-file limit remains. Filesystems without notification support report an
error and are retried. Initial folder opening still scans synchronously.

Interpreter discovery only inspects paths and pyvenv.cfg. A valid existing
personal selection wins. Local .venv and validated relative project hints
are suggestions requiring an explicit interpreter choice. Version checks
execute only after the user requests them. Tools > Python Interpreter offers
Import previous run settings. The user selects a saved root and confirms
arguments and a project-relative working directory. Changes are saved after
Use interpreter succeeds. External working directories are omitted.
Interpreter paths and environment variables are never migrated. No stable
project identifier is needed because there is no automatic name matching.
A moved or broken environment may need recreation.

All six focused Python modes passed with 189 PASS lines and no failures.
The full `test-migration.ps1 -IncludeVcpkg -IncludePython` passed 21/21,
with 262 core checks, 482 widget PASS lines and 189 Python live PASS lines.
Logs are in
`third_party\out\regression-1fea85805a7044929341bbfde8552e13`.
The run covers notifications, inaccessible and missing roots, cleanup,
Unicode paths, cancellation, relocation and C++ compatibility.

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
| M2.6 | see Resume here | Folder projects with lapis-project.json (entry, untrusted relative hint), New Python Project, Open/Close Folder, folder tree, entry point Run, lazy servers in mixed folders. 26 checks. | Multiple folders and background notifications are now supported. |
| M2.7 | see Resume here | Language-aware commands, broken-environment refusal, runner timeouts and exit codes. Save As across languages, server start failure, interpreter dialog with background venv. 16 checks. | Machine without any Python. |
| M2.8 | see Resume here | Full suite with vcpkg and Python 21/21 (262 core, 432 widgets, 112 Python live, 4 Python console). C/C++, 2 MiB, Python, mixed and package performance; sync benchmark; kit rebuild and drop-in discovery. | Portable rebuild deferred. Machine without any Python not tested. |

## Archived: M2.4 interim checkpoint (superseded by M2.8)

History only. The M2.8 row above and the migration notes hold the M2
result. Windows development IDE and widget target rebuilt from 599a0a0.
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
M2.8 ran the suite and performance later. The M1 19/19 result below
belongs only to M1.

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
  folder it created itself when it fails. Config/python holds personal INIs keyed by absolute root. Relocation
  recovery is explicit, as described below. No global install or PATH change.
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

## M2.8 results and M3 notes

Performance tables are in the migration notes. C/C++ startup, memory,
clangd timing and typing are at or below M0/M1. Python numbers have no
earlier baseline: Pyright first diagnostics about 1.1 s after server start
(0.76 s after didOpen), node.exe about 113 MiB working set, Python edit
p50/p95 3.87/4.38 ms. `EditorTests --measure-sync` medians were edit
1.72/1.73 ms, snapshot 1.16/1.46 ms, delta 2.92/2.49 ms (C++/Python),
longest pump median 5.46 ms, max 8.81 ms; all within the M2.0 baseline.

Known limits carried into M3:

* Folder refresh and relocation limits in this historical M3 record are
  superseded by the project management follow-up above.
* Since M3.P, version checks run on a worker thread (3 s limit).
* Python debugging, an integrated terminal and pip/package UI are absent
  (planned M7, M5, M6 since the 2026-12-15 reordering). Execute > Debug on Python says so.
* Pyright runs with openFilesOnly. No workspace-wide diagnostics.
* A machine with no Python at all was simulated (sentinel path, missing
  interpreter checks) but not tested on a clean VM.
* The portable package was not rebuilt in M2; its notices omit the
  separate optional kit. The license inventory is not a legal audit.

Still deferred to packaging (not M3): rebuild and smoke the portable
package with and without the kit; test on a clean VM without Python;
check the relocation workflow on a clean installation.

## Focused reruns

Build EditorTests with `scripts\build-lazarus.ps1 -Target EditorTests`
(it runs the default widget suite). The Python live checks need the staged
optional kit (`scripts\make-python-tools.ps1`) and an installed Python 3.

```powershell
powershell.exe -NoProfile -File tests\lazarus\test-python.ps1
powershell.exe -NoProfile -File tests\lazarus\test-python-console.ps1 third_party\out\IDE\devcpp.exe
powershell.exe -NoProfile -File tests\lazarus\test-migration.ps1 -IncludeVcpkg -IncludePython
powershell.exe -NoProfile -File tests\lazarus\measure-performance.ps1
powershell.exe -NoProfile -File tests\lazarus\measure-python.ps1
```

Run the measurements separately on an idle desktop after the suite.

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
with disposable sources. Reserve final packaging for the final milestone (M8) or an explicit
earlier request.

## M4 handoff

M4 is complete on lazarus-migration. The source audit and implementation sequence are in LAZARUS_MIGRATION.md. Preserve existing menu handlers, SynEdit undo, project snapshots, process cleanup and LSP navigation. Work only in the linked worktree and push HEAD:refs/heads/lazarus-migration after each verified checkpoint.

M4.1 Configurable shortcuts is verified. Tools > Keyboard Shortcuts edits existing menu bindings, checks conflicts and reserves native text keys. Personal overrides live in shortcuts.ini and defaults can be restored. The IDE build and EditorTests passed, including 7 new menu, conflict, persistence and default checks. The editor keeps its native editing keys.

M4.2 Quick Open File is verified. File > Quick Open File (Ctrl+P) filters normalized, deduplicated project, Python folder and open-editor paths. Results show full parent paths, cap at 500 and report deleted files on selection. EditorTests passed the filter and menu checks; test-python.ps1 -ProjectsOnly passed, including a mixed C++ and two-root Python snapshot. No filesystem index was added.

M4.3 Language snippets is verified. The existing Code Templates editor now stores a language in codeinsertion.ini. Python snippets appear under Edit > Insert > Python Snippets; existing C++ and legacy menu entries keep their locations. Legacy custom templates load unchanged with Python examples offered in memory. EditorTests passed insertion, caret, undo, legacy loading and language round-trip checks. Advanced placeholders remain deferred.

M4.4 Full Screen is verified. View > Full Screen (Shift+F11) hides the compiler, project and output panels while keeping the menu and editor accessible. Native window placement restores normal or maximized state and original panel visibility. Closing in full screen restores the saved layout first. test-window.ps1 passed six checks, including restart and full-screen exit.

M4.5 External tools is verified. Tools > External Tools configures, orders and removes personal entries in external-tools.json. Arguments are entered one per line, expanded with documented path substitutions and quoted for Windows. Launch is explicit, uses ProcessRun and supports cancellation. No project command is loaded or run. EditorTests passed round-trip, validation, Unicode quoting and cancellation checks. test-tools.ps1 passed three UI and security checks and is included in the migration suite.

M4.6 File Properties is verified. File > File Properties shows path, extension, disk size, timestamps, read-only status, encoding, line endings and buffer state. Untitled and removed files are handled. EditorTests passed checks for untitled, Unicode, BOM, LF, read-only, unsaved and missing files. The dialog is read-only.

M4.7 TODO navigation is verified. Search > TODO and FIXME scans the existing workspace snapshots and open buffers with SynEdit's C++ and Python tokenizers. It runs in a cancellable worker, skips unreadable or over-2-MiB disk files and limits results to 2,000. EditorTests passed comment/string, multiline, limit, missing-file, unsaved navigation and cancellation checks.

M4.8 Usability and integration is verified. The integration review retained fixed Insert actions across template rebuilds, displayed native editor bindings read-only, and reserved typing and AltGr keys. Code Actions now uses Ctrl+Shift+period to avoid the existing Comment binding. EditorTests passed dialog, conflict, dispatch and unique-default checks. test-productivity.ps1 passed restart and default restoration; test-tools.ps1 passed editing and ordering; test-theme.ps1 passed dark and light checks for all five new dialogs.

M4.9 is verified. The full migration regression with vcpkg and Python passed 23/23 scenarios, with 262 core checks, 529 widget PASS lines and 190 Python live PASS lines. M4 is complete. M5 remains deferred.

## M5 handoff

M5 is complete and pushed to `lazarus-migration`. The final `tests\lazarus\test-migration.ps1 -IncludeVcpkg -IncludePython` run passed all 25 scenarios, with 299 core checks, 529 widget PASS lines, 34 terminal backend checks, 9 terminal UI checks and 190 live Python PASS lines. The 50 MiB output test drained 52,428,990 bytes. Logs are in `third_party\out\regression-e7fd4c2cc68d4a66b1bd71974bd98c3a`. The terminal uses dynamically resolved ConPTY APIs on the x86_64 Win64 Win32-widgetset build. Windows 7 was not tested. M6–M8 were outstanding at this historical checkpoint.

## M6 handoff

M6 is complete and verified; see “Resume here — M6 complete” above and the
M6.6 record in `LAZARUS_MIGRATION.md`. No M7 work was started.
