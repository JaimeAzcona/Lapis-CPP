# M8.2 · Structural Spiderweb work-in-progress checkpoint

M8.2 is in progress on `m8-wip` from the approved baseline `478226527aa516d1ebea7324665680e9958f7520`. This checkpoint preserves the native integration for continuation. Milestone acceptance remains pending. M8.3 and independent review have not started. [Architecture](M8_ARCHITECTURE.md) · [Acceptance fixtures](M8_CONTRACT_TESTS.md) · [M8.1 handoff](M8_1_HANDOFF.md)

The lifecycle and memory follow-up started from a clean `m8-wip` at `f620a8ce4cb1bae8bfdbb5cb75093f13c5b8865f`, which matched the local `origin/m8-wip` ref. Astra’s committed changes were preserved.

## Implementation at the checkpoint

- `LclSpiderHost.pas` and `LclMain.pas` add View → Spiderweb and a closable Source/Spiderweb selector. The graph uses a sibling panel. The original editor page control retains its parent and HWND, and its pages remain real editors. Explicit source opening reveals Source even for an already-open file. Graph switches avoid the editor-page change handler. Save All and close queries still use the original editors.
- `LclMain.pas` captures existing project, Python folder and editor records in slices. `DevProject.pas` provides indexed reads without copying the unit list. `LclEditor.pas` supplies an editor-lifetime identity for untitled buffers. `LclLanguage.pas` and `LclBuild.pas` expose CMake context already selected by ordinary IDE paths. The adapter does not read compile databases or discover dependencies.
- `SpiderStructure.pas` builds and freezes structural containment in the existing `TWebGraph`. Explicit, virtual and physical membership use separate origins. Capture includes named loose documents and untitled buffers, and resolves nested Python file ownership to the longest owning root. The model counts unverified paths and omitted items. Coverage includes the source of inventory and the absence of semantic relationships.
- `SpiderWorker.pas` owns mutable construction and frozen graphs. One low-priority worker accepts input through a bounded mailbox. The UI reads immutable projected scenes and returns its prior scene through a retirement slot. The worker frees retired model and scene storage. Inventory epochs reject obsolete construction and delivery. Layout generations reject obsolete projections, and selection uses durable keys. View hiding suspends work. Graph close detaches the UI before retirement. `Lapis.lpr` drains the worker after the message loop.
- `LclSpiderweb.pas` provides an initial hierarchical canvas, a capped projection, preview followed by settled publication, file search, grouping, fit, selection, pan, zoom, drag and an inspector. These controls are a first implementation. The shared navigation helper in `LclLanguage.pas` retains the existing source history path. Graph file jumps validate the target path and use ordinary editing entry points.
- `EditorTests.lpr` adds a focused `--spider-host` fixture and a small live-canvas smoke check. The M8.1 graph core and its fixtures are unchanged.

## Memory and lifecycle

Admission takes one process-wide 96 MiB reservation for two 38 MiB stores, three 4 MiB captures and 8 MiB of auxiliary storage. The store counter includes the backing capacity and temporary overlap during fact-array growth. The core charges index and freeze scratch in its per-node and per-fact allowances. Capture growth charges both arrays before resizing, and the capture pool refuses a fourth lease. The combined high-water counter tracks concurrent store and capture charges and adds the full 8 MiB allowance for projection, structural scratch and retained metadata. Each projected scene has a 1.25 MiB accounted cap. Up to three scenes share the auxiliary allowance with model side arrays, the membership dictionary, UI keys and temporary text. Windows process data measures allocator and native widget costs separately.

The worker checks the inventory epoch at model installation under the same lock as root invalidation. Scene delivery checks the worker’s current epoch and layout as well as the caller’s view token. Root invalidation immediately clears the native result rows and hides the old scene from painting and input. Close transfers the remaining data to the worker and signals cancellation. The worker frees its data before exiting, and the UI reaps the signaled Windows thread handle from its existing timer or before opening a new worker. Process shutdown waits for thread exit after the message loop.

### Lifecycle verification commands

From the checkout root, the first read used `git status --short --branch`, `git log -8 --oneline --decorate`, `git diff`, `git diff --cached` and `git worktree list`. The pinned Win64 executables reported Lazarus 4.6 and FPC 3.2.2.

```powershell
& 'third_party/lazarus/sdk/{app}/lazbuild.exe' --version
& 'third_party/lazarus/sdk/{app}/fpc/3.2.2/bin/x86_64-win64/fpc.exe' -iV
```

The managed sandbox rejected the first launch with Illegal System DLL Relocation. The version checks, builds and native runs used the same staged binaries through the approved host execution path. Logs are under `third_party/out/m82/lifecycle/`. The checkpoint control ran before the source changes.

```powershell
$evidence = 'third_party/out/m82/lifecycle'
powershell.exe -NoProfile -File scripts/build-lazarus.ps1 -Target IDE *> "$evidence/pre-IDE.log"
powershell.exe -NoProfile -File scripts/build-lazarus.ps1 -Target EditorTests -Toolchains *> "$evidence/pre-Editor.log"
& third_party/out/EditorTests/EditorTests.exe --spider-host -c "$evidence/pre-profile-20261220-011915489" *> "$evidence/pre-host.log"
```

The final verification ran the native suites serially with a fresh profile.

```powershell
$evidence = 'third_party/out/m82/lifecycle'
powershell.exe -NoProfile -File scripts/build-lazarus.ps1 -Target Core -Toolchains *> "$evidence/final-Core.log"
powershell.exe -NoProfile -File scripts/build-lazarus.ps1 -Target IDE *> "$evidence/final-IDE.log"
powershell.exe -NoProfile -File scripts/build-lazarus.ps1 -Target EditorTests -Toolchains *> "$evidence/final-Editor.log"
$profile = "$evidence/final-profile-$(Get-Date -Format yyyyMMdd-HHmmssfff)"
$profile | Set-Content "$evidence/final-profile.txt"
& third_party/out/EditorTests/EditorTests.exe --spider-host -c $profile *> "$evidence/final-host.log"
```

The sampler follow-up rebuilt only the test executable and requested 1 ms Windows timer resolution for the duration of the overlap sampler. Its sample intervals use the performance counter.

```powershell
$evidence = 'third_party/out/m82/lifecycle'
powershell.exe -NoProfile -File scripts/build-lazarus.ps1 -Target EditorTests -Toolchains *> "$evidence/sampling-Editor.log"
$profile = "$evidence/sampling-profile-$(Get-Date -Format yyyyMMdd-HHmmssfff)"
$profile | Set-Content "$evidence/sampling-profile.txt"
& third_party/out/EditorTests/EditorTests.exe --spider-host -c $profile *> "$evidence/sampling-host.log"
```

### Lifecycle verification results

| Run | Result |
| --- | --- |
| `pre-IDE.log`, `pre-Editor.log`, `pre-host.log` | All exit 0. The regular Editor suite logged 533 passes and the fresh-profile host control logged 25. Both logged zero failures or skips. |
| `final-Core.log`, `final-IDE.log`, `final-Editor.log` | All exit 0. Core passed 2,150 checks including 1,724 Spiderweb checks. Editor logged 533 passes with zero failures or skips. |
| `final-host.log` | Exit 0 with 65 passes, zero failures or skips. Profile `final-profile-20261220-003017763`. |
| `sampling-Editor.log`, `sampling-host.log` | Both exit 0. The rebuilt Editor suite logged 533 passes and the fresh-profile host logged 65. Both logged zero failures or skips. Profile `sampling-profile-20261220-003334670`. |

The host closed a real project while Spiderweb was visible and verified the old scene and result rows disappeared immediately. The replacement contained only the loose document. The synchronized worker fixture also rejected a completed scene queued before a root change, even when the caller passed the old view token. In the sampler follow-up, the two injected cancellations were acknowledged in the same measured tick. The replacement following cancellation during construction arrived in 16 ms. Shutdown during freeze retired the native thread in 15 ms. Neither cancelled epoch reached publication. The native close query and shutdown wait took 31 ms.

The 20 settled native open/close cycles in the follow-up took 0–31 ms each to detach and reap. The first run’s maximum was 79 ms. Closed private bytes in the follow-up went from 15,695,872 on cycle 1 to 14,651,392 on cycle 20. At 5 s the harness reported 14,651,392 private bytes, 61,579,264 working-set bytes, 618 handles, 119 GDI objects and 307 USER objects. At 60 s it reported 14,487,552 private bytes, 61,468,672 working-set bytes, 605 handles, 119 GDI objects and 305 USER objects.

The overlap fixture held two populated stores at 39,845,687 accounted bytes each and three captures at a 12,581,331-byte aggregate peak. The combined accounted high-water mark including the auxiliary allowance was **100,661,313 bytes against 100,663,296 bytes**. Admission rejected both a fourth capture and the historical 195,745,322-byte store pair. The follow-up recorded 80,052,224 peak sampled private bytes, a 64,028,672-byte increase (61.06 MiB), and 125,284,352 peak sampled working-set bytes. Peak GDI and USER counts were 101 and 30. Its 216 samples had a maximum interval of 6.929 ms, down from 32 ms in the first process sampling run.

The stress fixture measures a real worker with synthetic structural inventory and starts no language servers. Native tab cycling measures the small host. The audit follow-up below adds paired native memory evidence.

## Audit follow-up from `5549eb6`

### Slow filesystem shutdown finding at `207af97`

The worker’s Windows drive and file-attribute queries at this checkpoint were synchronous. A thread already inside one of those calls could reach its next cancellation poll only after the call returned. Closing the pane transfers ownership to the worker, and shutdown waits for the native thread before finalizing the RTL. A wait timeout alone would leave worker-owned state live during finalization.

The historical regression substitutes a blocking Windows pipe read at the file-attribute call boundary. The test holds the reply for 750 ms after the close request, then lets the worker return normally. The worker acknowledged cancellation and exited after **766 ms** in the verified run, outside the respective 100 ms and 250 ms limits. The reservation stayed held during the wait and the cancelled epoch published no scene. The child returned exit 2. A separate run behind a 250 ms watchdog returned exit 124 and later drained independently. Returning a timeout to the caller never terminates the worker or frees its data. The shutdown fix below removes this dependency from structural construction.

Run from the checkout root. Raw output and watchdog status for the verified runs are in `third_party/out/m82/audit/verified-slow/` and `third_party/out/m82/audit/verified-watchdog-control/`. Earlier runs under `slow-io/`, `watchdog-control/` and `final-slow/` preserve the timing observations. The corrected watchdog retains its process handle before waiting to obtain the child exit status.

```powershell
$audit = 'third_party/out/m82/audit'
powershell.exe -NoProfile -File scripts/build-lazarus.ps1 -Target EditorTests -Toolchains *> "$audit/slow-build.log"
powershell.exe -NoProfile -File tests/lazarus/watch-spider-tests.ps1 -Scenario SlowIO -OutputDir "$audit/verified-slow" -TimeoutMs 15000 *> "$audit/verified-slow.log"
powershell.exe -NoProfile -File tests/lazarus/watch-spider-tests.ps1 -Scenario SlowIO -OutputDir "$audit/verified-watchdog-control" -TimeoutMs 250 *> "$audit/verified-watchdog-control.log"
```

### Paired native memory measurements

The audit build adds paint, store and retirement markers to the actual Win64 IDE. The same 4,200-entry `.dev` fixture and startup editor are used in each condition, with fresh profiles and language servers disabled. The project contains a real entry file and generated references to missing members with deep physical paths to bring each settled graph to its store limit. The external sampler assigns the IDE to a Windows job before resuming it and measures the whole job until it is empty. It records concurrent private bytes and working set, per-IDE handles and GUI objects, job member names and the kernel job commit peak. It records actual QPC intervals and fails the measurement if any interval exceeds 20 ms.

The ordinary run exercises the product’s preview and settled refresh. The audit-only direct rebuild schedules a second settled capture while the previous large model stays alive. It uses the existing capture, build, freeze, publication and teardown paths and supplies the full-store overlap case. The paint trace reads the bitmap selected in the actual canvas DC and records its stride times height times planes. The reaping and shutdown markers check whether the last observed canvas bitmap is still a live GDI object. Those pixel bytes and the store accounting are reported separately from process memory.

```powershell
$audit = 'third_party/out/m82/audit'
$root = (Get-Location).Path
$sdk = "$root/third_party/lazarus/sdk/{app}"
$bin = "$sdk/fpc/3.2.2/bin/x86_64-win64"
$out = "$root/third_party/out/IDE-spider-audit"
New-Item -ItemType Directory -Force "$out/units" | Out-Null
$env:Path = "$bin;$sdk;$env:Path"
& "$sdk/lazbuild.exe" "--pcp=$root/third_party/lazarus/config" "--lazarusdir=$sdk" "--compiler=$bin/fpc.exe" --os=win64 --cpu=x86_64 --widgetset=win32 --build-all --no-write-project "--opt=-dSPIDER_MEMORY_AUDIT -o$out/devcpp.exe -FU$out/units" Source/Lazarus/Lapis.lpi *> "$audit/memory-audit-build.log"
powershell.exe -NoProfile -File tests/lazarus/measure-spider-memory.ps1 -OutputDir "$audit/native-ordinary" -Pairs 1 -Units 4200 -BuildMs 6000 *> "$audit/native-ordinary.log"
powershell.exe -NoProfile -File tests/lazarus/measure-spider-memory.ps1 -OutputDir "$audit/native-overlap" -Pairs 1 -Units 4200 -BuildMs 6000 -DirectRebuild *> "$audit/native-overlap.log"
powershell.exe -NoProfile -File tests/lazarus/measure-spider-memory.ps1 -OutputDir "$audit/native-ordinary-buffered" -Pairs 1 -Units 4200 -BuildMs 6000 *> "$audit/native-ordinary-buffered.log"
powershell.exe -NoProfile -File tests/lazarus/measure-spider-memory.ps1 -OutputDir "$audit/native-overlap-buffered" -Pairs 1 -Units 4200 -BuildMs 6000 -DirectRebuild *> "$audit/native-overlap-buffered.log"
powershell.exe -NoProfile -File tests/lazarus/measure-spider-memory.ps1 -OutputDir "$audit/native-verified-overlap" -Pairs 2 -Units 4200 -BuildMs 6000 -DirectRebuild *> "$audit/native-verified-overlap.log"
```

Each pair directory holds `summary.csv`. Each condition holds `samples.csv`, `members.csv`, `phase-peaks.csv`, `marks.csv` and `trace.csv`. The first successful two-condition launch, under `native-final/`, had 27.243 ms and 21.998 ms sampling gaps, so those counts are exploratory. Earlier launcher attempts left raw startup and shutdown traces in `native-pair*/`. The final runner uses the main form’s reported HWND and waits on the original process handle.

The buffered ordinary pair recorded 15,904,768 versus 48,222,208 peak sampled IDE private bytes and 29,323,264 versus 61,353,984 peak sampled IDE working-set bytes (no tab versus active). The maximum job working sets were 45,899,776 and 61,353,984 bytes, and kernel job commit peaks were 15,904,768 and 48,271,360 bytes. The old large store overlapped the following small preview during ordinary refresh. The no-tab control had a 26.610 ms gap during startup. From the matched graph-open mark through process exit, its longest interval was 3.454 ms versus 8.640 ms active. The active allocation high-water mark was 49,761,174 accounted bytes.

The two direct-rebuild pairs under `native-verified-overlap/` ran in alternating order and exited 0. The run with delayed PowerShell window discovery and buffered samples recorded every interval below 20 ms through launch, build, overlapping stores, teardown and process exit. All memory values in the table are bytes. Job working set is the simultaneous sum for members of the job.

| Pair | Condition | IDE private peak | IDE WS peak | Job private peak | Job WS peak | Kernel job commit peak | IDE handles / GDI / USER peaks | Max sample gap |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- | ---: |
| 1 | No tab | 15,581,184 | 29,110,272 | 15,581,184 | 45,801,472 | 15,859,712 | 181 / 63 / 293 | 17.111 ms |
| 1 | Active | 69,849,088 | 83,419,136 | 69,849,088 | 83,419,136 | 69,926,912 | 182 / 68 / 317 | 7.611 ms |
| 2 | No tab | 15,482,880 | 29,118,464 | 15,482,880 | 45,854,720 | 15,900,672 | 184 / 64 / 293 | 6.682 ms |
| 2 | Active | 69,959,680 | 83,456,000 | 69,959,680 | 83,456,000 | 69,976,064 | 182 / 68 / 317 | 7.003 ms |

The largest paired IDE private-peak difference was 54,476,800 bytes (51.95 MiB). Both active runs showed 39,845,561 bytes in each store at the same time and a combined high-water of 89,595,345 accounted bytes including capture charges and the fixed auxiliary allowance. In both runs the sampled process peaks occurred during refresh. After the five-second teardown window, the active IDEs were at 15,065,088 private bytes each versus 14,802,944 and 14,811,136 for the two controls. All reported 180 handles at that point. The active IDEs showed 65 GDI objects and 290 USER objects versus 59 and 289 in both controls. Compiler version probes and console hosts appear in job startup. The job member logs show no language servers.

The selected Win32 canvas bitmap had 1,082 × 638 pixels at 32 bits per pixel and 2,761,264 stride bytes over its height. It was still live when the worker was reaped and when the application had drained before RTL finalization, consistent with Win32 LCL retaining a reusable widgetset bitmap. The trace measures that observed DDB and the sampled GUI object counts. Kernel GDI backing overhead and unrelated widgetset surfaces are outside the individual bitmap measurement.

### Search and regression commands

Scope lookup now locates only the requested group. The separate search pass still scans the workspace. The regression compares scoped and unscoped case-insensitive search, ordered hits capped at 100, and the full count of 103 matches.

```powershell
$audit = 'third_party/out/m82/audit'
powershell.exe -NoProfile -File scripts/build-lazarus.ps1 -Target Core *> "$audit/final-Core.log"
powershell.exe -NoProfile -File scripts/build-lazarus.ps1 -Target IDE *> "$audit/final-IDE.log"
powershell.exe -NoProfile -File scripts/build-lazarus.ps1 -Target EditorTests *> "$audit/final-Editor.log"
powershell.exe -NoProfile -File tests/lazarus/watch-spider-tests.ps1 -Scenario Host -OutputDir "$audit/verified-host" -TimeoutMs 105000 *> "$audit/verified-host.log"
```

The pinned Core rerun passed 2,046 checks including 1,724 Spiderweb checks. The ordinary IDE build exited 0. The regular EditorTests rerun logged 457 passes with zero failures or skips. These final builds and runs used the default suites. The earlier `slow-build.log` also records the existing toolchain-enabled Editor suite with 533 passes before the scoped-search cleanup. The fresh host profile disabled live language servers. The watchdog recorded exit 0 for 66 focused passes with zero failures or skips, including the scoped search assertion. The raw child output is in `verified-host/stdout.log`.

## Slow filesystem shutdown fix from `207af97`

Structural construction now uses captured membership and checks only path syntax. Named members remain visible even when their existence has never been verified. The scene counts their disk paths as unverified and the inspector explains when the check runs. The existing explicit Open action still checks the drive, parent and leaf attributes, reparse points and the editor identity before navigation. Graph construction and refresh issue no drive or file-attribute requests. Closing still transfers the model to the worker and waits for its native exit before finalizing the runtime.

The historical pipe-stall fixture remains in commit `207af97` and in the archived baseline executable. Its prior 766 ms result is in `third_party/out/m82/audit/verified-slow/stdout.log`. The archived executable reproduced the same failure with exit 2 and **765 ms** acknowledgement and exit in `third_party/out/m82/slow-shutdown/replay-207af97/`. Exit 124 from the watchdog is always a failure. The current executable uses the same focused switch to verify that the production worker publishes both a present and an absent recorded member as unverified, omits a disallowed executable, and never enters the injected file-stat callback. It also checks that the explicit Open validator still rejects a reparse-point parent. Separate host cases exercise in-flight shutdown during construction and freeze, plus root invalidation during construction.

### Matched flags and reproduction

The earlier count drops compared different suites. Core fell from **2,150 to 2,046** when the optional `-Toolchains` cases for the live language server, compiler builds and project targets were excluded. Both logs report **1,724 Spiderweb checks**. EditorTests fell from **533 to 457** under the same flag change. The toolchain-enabled log includes live diagnostics, completion, definition, references and rename, plus navigation, indexing and formatter checks absent from the default run. The matching controls for this pass are `third_party/out/m82/audit/final-Core.log` and `final-Editor.log`, and the fresh-profile `verified-host/` with live language servers disabled. The earlier toolchain-enabled comparisons are in `third_party/out/m82/lifecycle/final-Core.log` and `third_party/out/m82/audit/slow-build.log`.

Run serially from the checkout root with the staged Win64 SDK. The baseline copy command ran before rebuilding.

```powershell
$out = 'third_party/out/m82/slow-shutdown'
New-Item -ItemType Directory -Force "$out/baseline" | Out-Null
Copy-Item -LiteralPath 'third_party/out/EditorTests/EditorTests.exe' -Destination "$out/baseline/EditorTests.exe"
Get-FileHash -LiteralPath "$out/baseline/EditorTests.exe" | Format-List | Out-File "$out/baseline/executable-sha256.log"
powershell.exe -NoProfile -File tests/lazarus/watch-spider-tests.ps1 -Scenario SlowIO -Exe "$out/baseline/EditorTests.exe" -OutputDir "$out/replay-207af97" -TimeoutMs 15000 *> "$out/replay-207af97.log"
powershell.exe -NoProfile -File scripts/build-lazarus.ps1 -Target Core *> "$out/Core.log"
powershell.exe -NoProfile -File scripts/build-lazarus.ps1 -Target IDE *> "$out/IDE.log"
powershell.exe -NoProfile -File scripts/build-lazarus.ps1 -Target EditorTests *> "$out/EditorTests.log"
powershell.exe -NoProfile -File tests/lazarus/watch-spider-tests.ps1 -Scenario SlowIO -OutputDir "$out/recorded-paths" -TimeoutMs 15000 *> "$out/recorded-paths.log"
powershell.exe -NoProfile -File tests/lazarus/watch-spider-tests.ps1 -Scenario Host -OutputDir "$out/host" -TimeoutMs 105000 *> "$out/host.log"
```

Core passed **2,046 checks** including **1,724 Spiderweb checks**. The IDE built successfully and regular EditorTests logged **457 passes**. The recorded-path regression logged **3 passes** and `stat_callbacks=0`. The fresh-profile host logged **70 passes**, up from 66 with the added construction-shutdown assertions. Both candidate watchdog runs recorded exit 0. All three test logs with pass markers had zero failures or skips.

In `host/stdout.log`, both in-flight shutdowns acknowledged cancellation in the same measured tick as the close request. The worker exited in that same tick during construction and in 15 ms during freeze. Neither cancelled epoch published a scene. The root-change control delivered the replacement in 15 ms with no obsolete publication. Raw watchdog exit status and child streams are under `recorded-paths/` and `host/`. The native memory sampler follow-ups remain for a separate pass.

## Executed controls and evidence

The preflight confirmed the expected clean worktree and SHA. Lazarus 4.6 and FPC 3.2.2 matched the recorded SHA-256 values. Their host version checks passed after the documented sandbox DLL relocation error. GCC 16.2.0 r3, GDB 18.1, clangd 23.1.7, CMake 4.5.1, Ninja 1.13.2, Node 24.24.0, Pyright 1.1.414 and CPython 3.14.3 reported the expected versions.

| Control | Observed result | Evidence under `third_party/out/m82/` |
| --- | --- | --- |
| Baseline Core with toolchains | 2,150 checks including 1,724 Spiderweb checks | `baseline/Core.log` |
| Baseline IDE | Exit 0, SHA-256 `BCCD760A4128091EB5D00D1A71AC861675A12607E55A5FC6E0AEBEE7C96CEBB5` | `baseline/IDE.log` |
| Baseline Editor with toolchains | Exit 0, 533 PASS markers | `baseline/EditorTests.log` |
| Baseline native startup, input and sync | C++ and Python harnesses passed with five measured runs and separate warm-up. Sync control exited 0. | `baseline/performance.log`, `baseline/python.log`, `baseline/sync.log` |
| Checkpoint Core with toolchains | Exit 0, 2,150 checks including 1,724 Spiderweb checks | `checkpoint/Core.log` |
| Checkpoint IDE | Exit 0 on the pinned Win64 SDK | `checkpoint/IDE.log` |
| Checkpoint Editor with toolchains | Exit 0, 533 PASS markers, zero FAIL or SKIP markers | `checkpoint/EditorTests.log` |
| Initial integrated native host run | 24 passes and one preview observation failure. Save All, close cancellation, native editor ownership, focus, bindings for closed files, and worker drain passed. | `checkpoint/host.log` |
| Final focused native host run | Exit 0, 25 passes. Both binaries rebuilt with a counter in the actual canvas paint event. It observed preview paint before the settled scene. | `checkpoint/IDE-preview-count.log`, `checkpoint/EditorTests-preview-count.log`, `checkpoint/host-preview-count.log` |

Baseline startup medians in ms were empty 569, C++ project 601, Python 586, mixed 598, large Python 702 and 40-module Python 585. The corresponding C++, Python, large Python and 40-module Python edit p95 medians were 8.8323, 9.0646, 9.5409 and 9.5701 ms. The launch CSVs are in the `perf-*` and `perf-python-*` directories named in the logs. These are baseline controls. There is no paired candidate performance result at this checkpoint.

Prototype runs under `prototype/` exercised the real Windows filename dialog. Early failures included a fixture that set text without marking it dirty, a duplicated path separator in the filename and a byte assertion that expected a trailing newline on an untitled buffer. The initial integrated test sampled the scene after the message pump could already have advanced past the preview. The final focused run counts paints inside the canvas, with no claim about first-paint latency. The regular Core and Editor regression runs preceded this instrumentation-only change. The focused harness drives native controls and messages. Physical input, terminal key forwarding and live debugger jumps under graph load were not exercised.

## Continuation sequence

1. Rebuild and rerun the focused host and existing regressions on this checkpoint. Complete the host gate with exact source Back/Forward and graph history independence, Ctrl+Tab, project/search jumps, Git refresh counts, terminal keyboard delivery and live GDB and Python stops to already-open and closed files. Verify normal source commands and focus with both host views. Compare source and graph controls under identical fixtures.
2. Freeze exact structural manifests for .dev virtual folders, physical groups, nested Python roots, loose documents and available CMake contexts. Verify membership tuples, stable identity, exclusions, unsafe paths, missing/capped input and first useful paint across all roots. Improve root-level coverage, limit reporting, and native navigation and accessibility where the fixtures expose gaps. Compile-database hints remain optional.
3. Carry the recorded-inventory and in-flight shutdown checks forward. Extend the native gates to in-flight navigation and independently mutated project and Python inventories.
4. Finish and check the hierarchical projection and interaction requirements. In particular, check layout stability, search selection outside the projection, history branching, edge/adjacency interaction, focus, keyboard equivalents, and clipping. The current scene uses simple layered placement and bounded scans for paint and hit testing. It has no spatial grid or measured DPI/theme coverage yet.
5. Run the paired unused and active native measurements from the architecture, with raw timings, process sampling, and physical-input limitations. Baseline shortfalls or variability need paired analysis. Verify zero graph semantic requests, ingestion, capability changes and hidden bindings using protocol controls. Keep the deferred binding-competition finding separate. Update the handoff and stop for independent M8.2 review only once its gates pass.

## Reproduction

Use the verified Win64 SDK and staged local toolchains. Run native suites serially from the checkout root. Supply a fresh, disposable profile for each focused run.

```powershell
powershell.exe -NoProfile -File scripts/build-lazarus.ps1 -Target Core -Toolchains
powershell.exe -NoProfile -File scripts/build-lazarus.ps1 -Target IDE
powershell.exe -NoProfile -File scripts/build-lazarus.ps1 -Target EditorTests -Toolchains
third_party/out/EditorTests/EditorTests.exe --spider-host -c third_party/out/m82/native-profile
powershell.exe -NoProfile -File tests/lazarus/measure-performance.ps1 -Runs 5
powershell.exe -NoProfile -File tests/lazarus/measure-python.ps1 -Runs 5 -LargeRuns 5
third_party/out/EditorTests/EditorTests.exe --measure-sync
```

For an alternating run, stage the control executable alongside the IDE output directory at `third_party/out/IDE-control/devcpp.exe` so the existing toolchain lookup works. Use fresh fixture and profile copies for each label.
