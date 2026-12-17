# M8.1 · Spiderweb graph core review handoff

**Stop for independent implementation review.** Approval covered M8.1 at `f6c52954cdf228afb8904bf315b7216682434cf9`. On `m8-wip` the separate [acceptance amendments](M8_CONTRACT_TESTS.md#phase-specific-acceptance) landed first (`767f52a`), followed by the core (`d8f7578`), fixtures (`1317338`) and witness refinements (`b8302be`). The IDE has no Spiderweb entry point, initialization, traffic, cache, worker or runtime dependency. Keep `lazarus-migration` at the M7 baseline.

## Integration contract and decisions

- [SpiderGraph](../../Source/Lazarus/SpiderGraph.pas) interns exact case-sensitive context keys. Callers provide verified source identity, root, effective configuration including translation unit, linkage, binding disambiguators, normalized offsets and source incarnation. Use a different binding anchor for ambiguous declarations, anonymous symbols and rebindings. Handles live only in one graph. Structural groups share one node kind. Only supplied, compatible, unique provisional-to-concrete proofs reconcile identities. Rebuilding from original endpoints makes the join reversible.
- Use `Add` for individual supplied facts and `Submit` for a whole sequenced response. Give every independent query a unique scope encoding provider, session, configuration, concrete seed, direction and relation. Retain proof and report as separate origins. Use the captured fence, retire old sessions by invalidation and keep sequences monotonic. Replacement preflights the complete incoming batch while charging the existing data. Failed admission preserves the previous batch and exposes capacity loss. Record pending, empty, failed, cancelled and unexplored scopes explicitly. Missing coverage records imply no census.
- A proof is an assertion supplied by a trusted adapter. The core checks its grade and consistency, and cannot authenticate source bytes or establish a language binding. The adapter must supply the worst relevant input state and all dependency keys, call `Invalidate` on edits or retirement, and invalidate the whole affected context when closure is unknown. A linear scan follows input keys to dependent proofs across roots. Coverage is conservatively marked stale globally. New requests cannot refresh old proofs. Independent site validation leaves index freshness unknown.
- Single writer, in-place frozen view. Finish readers before `Thaw`. `TryFreeze` builds aliases, groups by site, resolves conflicts and indexes both directions. Failed or cancelled builds publish no view. Check `Current` against the same still-frozen graph before consuming a walk. Never reuse edge offsets across snapshots. There is no concurrent mutation support, automatic eviction, retained snapshot history or persistence. Rebuild cost grows with the admitted store. Admission at capacity follows input order. Deterministic ordering applies to the same admitted records.
- [SpiderWalk](../../Source/Lazarus/SpiderWalk.pas) returns independent forward and incoming Local passes, reverse Impact, or Trace to the nearest specified target set. Connection search can turn. An ownerless file use ends reverse traversal at that file. Only an explicit file seed can follow such a use forward. Member seeds must be enumerated explicitly. Display grouping creates no edges. `wmStructure` is separate.
- Inspect `Edges[step.Edge].Witness` with `Evidence` to get a qualifying origin even when the earliest site is stale. Count sites by strongest grade. Never count all observations as uses. Routes carry their worst grade. `Candidates` adds a mixed pass after validated work, with a further `UnknownInputs` switch for uncertain inputs. Read both passes, including exclusions, coverage gaps, limits and frontier, for positive and empty results. `Proven` covers shortest distance only in this snapshot under these filters. Alternative paths may still be capped.
- Traversals share 5,000 visits, 20,000 examinations, six hops and 100 ms per request. Retain up to three equal shortest witnesses per hit. The store stops at 50,000 nodes, 150,000 edges, 300,000 site observations or 96 MiB reserved. Duplicate observations also consume capacity. Reservation estimates include text, indexes and scratch. Walk results and caller-owned input batches have separate lifetimes. Capacity is a reason for partial coverage.

## Correctness and regression

Fresh M7 control at `767f52a` (only four Markdown files differ from `789d3fd`). Same Win64 checkout and kits, Windows 10.0.26300, Ryzen 7 8845HS, 15.3 GiB, Windows PowerShell 5.1.26100.10248, Lazarus 4.6, FPC 3.2.2, GCC 16.2.0, clangd 23.1.7, Pyright 1.1.414 and Node 24.24.0. Both IDE builds produced SHA-256 `BCCD760A4128091EB5D00D1A71AC861675A12607E55A5FC6E0AEBEE7C96CEBB5`. All local log paths below are relative to `third_party/out/m81/` in the m8-wip worktree unless stated otherwise. Generated tools, binaries and logs stay ignored.

| Check | Control | Candidate | Evidence |
| --- | ---: | ---: | --- |
| Core with toolchains | 426 | 1,322 | `control-Core.log`, `review-Core.log`. Includes 896 Spiderweb checks. |
| IDE build | exit 0 | exit 0 | `control-IDE.log`, `final-IDE.log` |
| EditorTests with toolchains | 533 PASS | 533 PASS | `control-Editor.log`, `final-Editor.log`. Includes ordinary foreground and index controls. |
| Checked focused core with heap tracing | N/A | 896 | `heap-build.log`, `heap.log`. All 4,506 blocks freed, zero leaks. |

All listed commands exited 0. No explicit failure or skip markers in these regression runs. The interim `final-Core.log` had 1,237 checks before adding the last 85. The last code change only affected the standalone core and tests. The IDE and editor targets do not consume these units. Core compiler warnings rose from 44 to 48 with four FPC generic dictionary enumerator warnings. No new dependencies were installed in the product.

[SpiderTests](../../tests/lazarus/SpiderTests.pas) checks the [contract](M8_CONTRACT_TESTS.md) with supplied records. Includes H1 → H2 unchanged-caller replay, separate roots, changed profile, reopened v1, alias collision and split, duplicate origin withdrawal, ambiguity, invalid batches, stale fences, coverage outcomes, cancellation, structural and file boundaries, mixed directions, both ownerless connection negatives, shorter candidate, cycles, diamonds and incomplete predecessor layers. Twelve diamond permutations vary handles and insertion order. Reordered multi-origin and conflicting-owner cases assert the same qualifying sites and ordered witnesses. Exact expected results and negative assertions passed. Synthetic evidence establishes **no live provider precision, recall or binding correctness**.

During development an inherited reverse direction in a depth fixture, an unsupported string-case expression in the benchmark and an incorrect wraparound assumption for the capped generator were corrected. A focused runner early exit left a 33-byte temporary under heap tracing. Normal return cleared it. Final review added an explicit strongest witness offset and quarantined competing candidate owners at one site.

## Graph measurements

[SpiderBench](../../tests/lazarus/SpiderBench.lpr) uses one fresh Win64 process per size, fixed modular offsets `1 + 17 × layer`, synthetic validated calls, one warm-up, 20 builds and 200 checked Local queries per size. Build includes generation, admission and freeze. Query measures both directions, one hop, without rendering. Timings use the performance counter and nearest-rank p95. No sampled neighbor misses, extra hits, cancellations or server requests. Log names are `bench-build.log`, `small.log`, `medium.log` and `large.log`.

| Files / symbols / calls offered | Nodes / calls retained | Omitted calls | Build median / p95 / max ms | Query median / p95 / max ms |
| --- | --- | ---: | --- | --- |
| 50 / 500 / 1,500 | 550 / 1,500 | 0 | 5.5752 / 6.9142 / 8.4323 | 0.0080 / 0.0241 / 0.2001 |
| 1,000 / 10,000 / 35,000 | 11,000 / 35,000 | 0 | 148.5012 / 155.0859 / 158.5712 | 0.0185 / 0.0514 / 0.0570 |
| 10,000 / 100,000 / 400,000 | 50,000 / 115,157 | 284,843 | 806.0772 / 994.2043 / 1189.0061 | 0.3104 / 0.4285 / 0.8772 |

| Size | Reserved bytes | Base / peak / ending private bytes | Incremental peak bytes | Peak working set bytes |
| --- | ---: | --- | ---: | ---: |
| Small | 1,247,560 | 2,727,936 / 3,293,184 / 2,949,120 | 565,248 | 8,339,456 |
| Medium | 28,198,510 | 2,719,744 / 19,980,288 / 7,102,464 | 17,260,544 | 24,391,680 |
| Large | 100,662,898 | 2,691,072 / 55,296,000 / 4,116,480 | 52,604,928 | 58,134,528 |

Windows process high-water counters cover warm-up through teardown including allocator retention. Peak private commit minus initial private commit stayed below the respective 24 / 64 / 128 MiB envelopes in isolation. Large omitted 60,000 symbols and explicitly flagged the cut at 28.78925% of offered calls. The benchmark checks counts and sampled neighborhoods, without scoring every generated tuple. It does not test UI memory, process-tree peaks, paint or frame budgets. A full large build already exceeds the future 600 ms first-useful-paint target. M8.2 must present structural content incrementally and keep rebuild work off the UI thread.

## Unused IDE measurements

Original harnesses ran control then candidate in separate batches, one warm-up and five measured launches per condition. Values are medians, control → candidate. Edit values are medians of per-launch p95 for 100 verified edits. Logs `control-Startup.log`, `final-Startup.log`, `control-Python.log` and `final-Python.log` identify the disposable output directories and CSV files. The Python harness's final CSV uses the first row's columns, so keep the console logs for Large and Package results.

| Workload | Startup ms | First diagnostics ms | Edit p95 ms | Private MiB | Working set MiB |
| --- | --- | --- | --- | --- | --- |
| Empty | 543 → 548 | – | – | 4.75 → 4.77 | 18.79 → 18.75 |
| C++ project | 574 → 572 | 872 → 869 | 4.6271 → 5.2974 | 5.50 → 5.50 | 19.66 → 19.66 |
| Python | 592 → 582 | 1062 → 1004 | 4.7922 → 4.4146 | 6.14 → 6.14 | 20.52 → 20.54 |
| Mixed | 616 → 599 | Python 1116 → 1110, clangd 1018 → 1017 | – | 6.77 → 6.84 | 20.98 → 21.04 |
| Large Python | 994 → 1180 | 1482 → 1659 | 5.0066 → 5.5975 | 16.51 → 16.51 | 30.90 → 30.87 |
| 40 modules | 576 → 595 | 1205 → 1226 | 4.9133 → 4.7811 | 5.88 → 5.79 | 20.00 → 19.97 |
| 2 MiB C++ comments, alternating | 1111 → 683 | 1463 → 1161 | 4.9002 → 5.7294 | 14.68 → 14.65 | 28.96 → 28.90 |

**Budget misses.** Large Python startup +186 ms and first diagnostics +177 ms exceeded the [unused thresholds](M8_ARCHITECTURE.md#9-performance-targets-and-measurement). Open-to-diagnostics was 783 → 781 ms. Start times ranged 663–1162 and 1094–1211 ms. The same IDE executable also showed considerable startup variance on C++. Empty/project maxima of 1200/1151 ms fell to 566/589 on a five-run repeat (`repeat-Startup.log`, medians 537/579, diagnostics 878, edit p95 4.3514). No causal attribution to the graph is possible from these runs.

The supplementary `measure-large.ps1` in the ignored log directory reused the C++ harness with 16,384 extra 128-byte comment lines in disposable main.cpp. `large-cpp.log` records alternating control/candidate labels on the identical binary, one warm-up each and five pairs. The Core rerun overlapped the start of this supplementary harness. Treat these figures as variability controls.

`control-sync.log` and `final-sync.log` used EditorTests with incremental peers, four buffers including 627,809-byte C++ and 717,814-byte Python. After warm-up, 12 paired changes each passed both capture and acknowledgement assertions. Median edit / snapshot / delta in ms was 2.4165 / 1.1045 / 3.2525 → 2.704 / 1.0455 / 2.892 for C++ and 2.3275 / 1.699 / 2.4985 → 2.162 / 1.5 / 2.529 for Python. Median capture pair 3.2155 → 2.9915 ms. Median worst pump 4.85 → 5.69 ms with outliers of 318.725 → 268.983 ms. No graph was active.

The alternating Python repeat (`measure-paired.ps1`, `paired-py.log`, exit 0, warm-up plus five pairs on the identical binary) gave Large startup 671 → 661 ms, first diagnostics 1153 → 1128 ms, edit p95 5.2590 → 4.8462 ms, private 16.52 → 16.42 MiB and working set 30.93 → 30.80 MiB. Regular Python gave 568 → 584 ms, 984 → 1002 ms, 4.4007 → 4.6087 ms, 6.12 → 6.12 MiB and 20.51 → 20.49 MiB respectively. The original timing misses did not recur. Keep both populations for review.

## Reproduction

Run in the verified Win64 worktree with the SDK compiler on PATH, the staged optional kits and the ignored output directory present. Run GUI harnesses serially.

```powershell
powershell.exe -NoProfile -File scripts/build-lazarus.ps1 -Target Core -Toolchains
powershell.exe -NoProfile -File scripts/build-lazarus.ps1 -Target IDE
powershell.exe -NoProfile -File scripts/build-lazarus.ps1 -Target EditorTests -Toolchains
third_party/out/Core/CoreTests.exe --spider
powershell.exe -NoProfile -File tests/lazarus/measure-performance.ps1 -Runs 5
powershell.exe -NoProfile -File tests/lazarus/measure-python.ps1 -Runs 5 -LargeRuns 5
third_party/out/EditorTests/EditorTests.exe --measure-sync
fpc.exe -Mdelphi -FcUTF8 -B -gl -Cr -Co -Ci -gh -FuSource -FuSource/Lazarus "-Futhird_party/lazarus/sdk/{app}/components/lazutils/lib/x86_64-win64" -FUthird_party/out/m81 -FEthird_party/out/m81 tests/lazarus/CoreTests.lpr
third_party/out/m81/CoreTests.exe --spider
fpc.exe -Mdelphi -FcUTF8 -B -gl -Cr -Co -Ci -O2 -FuSource/Lazarus -FUthird_party/out/m81 -FEthird_party/out/m81 tests/lazarus/SpiderBench.lpr
foreach ($size in 'small','medium','large') { & ./third_party/out/m81/SpiderBench.exe $size }
```

## Open at checkpoint

- **M8.1 remains under review.** Resolve the timing variance against the unchanged acceptance criteria. The full performance suite was not interleaved. Reproduce any disputed measurements with strictly alternating, isolated runs. Review the supplied-proof trust boundary, invalidation, admission accounting, deterministic ordering and fixture coverage against the [approved contract](M8_CONTRACT_TESTS.md). The standalone measurements do not establish integrated cancellation latency, responsiveness or process-tree budgets.
- No M8.2 work started. The [roadmap](M8_ARCHITECTURE.md#12-provisional-implementation-sequence) and [execution prompt](M8_PROMPT.md) retain the sibling host and structural-only hierarchical Global, mandatory M8.3a isolation before **any** Spiderweb semantic traffic, M8.3b live provider controls and rebind, M8.4 comparative usefulness and both layouts with semantic zoom by M8.6. No production binding validation or direct-call claim.
- Full development and portable release matrices, physical interaction, UI performance and provider pressure tests were outside these focused runs and remain required in their scheduled phases. Preserve M0–M7 coverage. Stop on this branch for independent review.
