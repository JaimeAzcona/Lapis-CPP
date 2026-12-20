# M8.2 · Structural Spiderweb work-in-progress checkpoint

M8.2 is in progress on `m8-wip` from the approved baseline `478226527aa516d1ebea7324665680e9958f7520`. This checkpoint preserves the native integration for continuation. Milestone acceptance remains pending. M8.3 and independent review have not started. [Architecture](M8_ARCHITECTURE.md) · [Acceptance fixtures](M8_CONTRACT_TESTS.md) · [M8.1 handoff](M8_1_HANDOFF.md)

The lifecycle and memory follow-up started from a clean `m8-wip` at `f620a8ce4cb1bae8bfdbb5cb75093f13c5b8865f`, which matched the local `origin/m8-wip` ref. Astra’s committed changes were preserved.

## Implementation at the checkpoint

- `LclSpiderHost.pas` and `LclMain.pas` add View → Spiderweb and a closable Source/Spiderweb selector. The graph uses a sibling panel. The original editor page control retains its parent and HWND, and its pages remain real editors. Explicit source opening reveals Source even for an already-open file. Graph switches avoid the editor-page change handler. Save All and close queries still use the original editors.
- `LclMain.pas` captures existing project, Python folder and editor records in slices. `DevProject.pas` provides indexed reads without copying the unit list. `LclEditor.pas` supplies an editor-lifetime identity for untitled buffers. `LclLanguage.pas` and `LclBuild.pas` expose CMake context already selected by ordinary IDE paths. The adapter does not read compile databases or discover dependencies.
- `SpiderStructure.pas` builds and freezes structural containment in the existing `TWebGraph`. Explicit, virtual and physical membership use separate origins. Capture includes named loose documents and untitled buffers, and resolves nested Python file ownership to the longest owning root. The model tracks missing and omitted items. Coverage includes the source of inventory and the absence of semantic relationships.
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

The stress fixture measures a real worker with synthetic structural inventory and starts no language servers. Native tab cycling measures the small host. Paired native large-graph private bytes, rendering buffer bytes and process-tree peaks are part of the outstanding active performance gate.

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
3. Carry the lifecycle fixture forward. Extend the native gates to in-flight navigation and independently mutated project and Python inventories. Include paired native large-graph measurements with process-tree and rendering data in step 5.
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
