# M8.2 · Structural Spiderweb work-in-progress checkpoint

M8.2 is in progress on `m8-wip` from the approved baseline `478226527aa516d1ebea7324665680e9958f7520`. This checkpoint preserves the native integration for continuation. Milestone acceptance remains pending. M8.3 and independent review have not started. [Architecture](M8_ARCHITECTURE.md) · [Acceptance fixtures](M8_CONTRACT_TESTS.md) · [M8.1 handoff](M8_1_HANDOFF.md)

## Implementation at the checkpoint

- `LclSpiderHost.pas` and `LclMain.pas` add View → Spiderweb and a closable Source/Spiderweb selector. The graph uses a sibling panel. The original editor page control retains its parent and HWND, and its pages remain real editors. Explicit source opening reveals Source even for an already-open file. Graph switches avoid the editor-page change handler. Save All and close queries still use the original editors.
- `LclMain.pas` captures existing project, Python folder and editor records in slices. `DevProject.pas` provides indexed reads without copying the unit list. `LclEditor.pas` supplies an editor-lifetime identity for untitled buffers. `LclLanguage.pas` and `LclBuild.pas` expose CMake context already selected by ordinary IDE paths. The adapter does not read compile databases or discover dependencies.
- `SpiderStructure.pas` builds and freezes structural containment in the existing `TWebGraph`. Explicit, virtual and physical membership use separate origins. Capture includes named loose documents and untitled buffers, and resolves nested Python file ownership to the longest owning root. The model tracks missing and omitted items. Coverage includes the source of inventory and the absence of semantic relationships.
- `SpiderWorker.pas` owns mutable construction and frozen graphs. One low-priority worker accepts input through a bounded mailbox. The UI reads immutable projected scenes and returns its prior scene through a retirement slot. The worker frees retired model and scene storage. Inventory epochs reject obsolete construction and delivery. Layout generations reject obsolete projections, and selection uses durable keys. View hiding suspends work. Graph close detaches the UI before retirement. `Lapis.lpr` drains the worker after the message loop.
- `LclSpiderweb.pas` provides an initial hierarchical canvas, a capped projection, preview followed by settled publication, file search, grouping, fit, selection, pan, zoom, drag and an inspector. These controls are a first implementation. The shared navigation helper in `LclLanguage.pas` retains the existing source history path. Graph file jumps validate the target path and use ordinary editing entry points.
- `EditorTests.lpr` adds a focused `--spider-host` fixture and a small live-canvas smoke check. The M8.1 graph core and its fixtures are unchanged.

## Memory and lifecycle

Admission takes a single process-wide worker reservation before starting graph work. The partition is two 38 MiB store allowances, three 4 MiB capture allowances and 8 MiB for projection, scratch and retained metadata, totaling 96 MiB. Active and candidate graphs share the reservation. Retirement completes before another build, and a second worker cannot start while the previous reservation is held. Capture growth checks the old and new buffers before allocation. This implementation rebuilds from capture and does not use the M8.1 compaction API or a liveness mask.

The scene exposes the current core-accounted bytes and a sampled overlap subtotal for two core stores and the build input. The subtotal does not include every transient or rendering allocation. The reservation arithmetic is in place. Allocation coverage, actual high-water marks, and refusal of the historical 186.68 MiB overlap remain to be verified with targeted tests. Process private bytes, working set and GDI allocations need separate measurement.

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
3. Complete the lifecycle and memory gate. Inject mutation, root changes, cancellation during construction and freeze, obsolete publication, navigation races and shutdown. Verify the reservation against the historical overlap and account for concurrent scratch, retained scenes and capture buffers. Add actual high-water and retirement instrumentation. Verify cancellation acknowledgment, stop latency and quiescence across 20 opens and closes.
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
