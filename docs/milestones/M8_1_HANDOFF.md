# M8.1.R · Spiderweb graph core review handoff

**Stop for independent implementation review.** M8.1.R started on `m8-wip` at `78f7825ced719eefa937276f8900d65667a3c569`. The stable M7 baseline on `lazarus-migration` remains `789d3fd42bfc70ac84bda1b60e3cabbe1b90f649`. Initial stabilization benchmark commit `74a912da099da8a0a4a4134f93ba8a9f69d1e59a`. M8.2 remains pending. [Approved architecture](M8_ARCHITECTURE.md) · [Mandatory fixtures](M8_CONTRACT_TESTS.md)

## Final stabilization follow-up

Follow-up audit target `b2ff48a1c787a097745c712d2e62fe7d4c883156`. The review reproduced both P1s and focused on the graph core, its fixtures, and the existing Core and Editor baseline.

- **Normalization and replacement.** A nominally complete answer previously replaced an origin even when the raw item tally showed normalization loss. Replacement now requires all raw items to be represented by the normalized batch. Supply `MappedItemsKnown` and `MappedItems` when the raw-to-fact mapping differs from one-to-one, including cases where expansion and loss happen to produce equal counts. Count a raw item as mapped only when all its required materialization is represented. The ledger distinguishes raw items (`Count`), fully mapped raw items (`MappedItems`), offered normalized records (`NormalizedFacts`), raw normalization loss (`Unmaterialized`), and normalized records refused at admission (`Refused`). `Materialized` still reports retained evidence after the attempt. Lossy refreshes merge without changing the provenance or eligibility of old proofs. Explicit eviction remains a separate operation.
- **Fact backing storage.** The old per-live-fact charge fell when facts were removed, while the backing array could stay allocated. `AccountedBytes` now includes the full fact array reservation, including unused slots. Growth preflights both the staged footprint and the possible overlap of old and new arrays. Late rollback restores the previous backing length. Removing the last fact releases the backing array. Ordinary small updates reuse charged slack, and large nonempty contractions shrink when they can afford the resize. Rebuilds allocate the exact retained fact count and check the same per-store ceiling.
- **Regression assertions.** The fixtures cover an omitted semantic site, an omitted inventory file, stale-proof retention, complete replacement with independent evidence, explicit one-to-many and many-to-one normalization, and a missing raw item masked by expansion. Storage cases cover a 2,048-fact scope, complete-empty replacement, cancellation after all 2,048 records have staged, same-sequence retry, and admission after releasing capacity. A tight-budget case refuses a resize where the new record would fit but overlapping arrays would exceed the limit.
- **Deferred and integration gates.** Track P2 binding competition for correction before M8.3b. M8.2 requires overlap admission against the shared memory ceiling, off-UI snapshot retirement and incremental first paint. Compaction runs within the owner’s shared budget. M8.3a isolation remains mandatory.

| Verification | Result | Local log under `third_party/out/m81r-final/` |
| --- | --- | --- |
| Audit checkpoint with the initial focused reproductions | Exit 1, seven expected failures | `red.log` |
| Focused Spiderweb suite with checked build and heap tracing | Exit 0, 1,724 assertions, 43 additional checks, 261,510 allocations freed, zero leaks | `heap.log` |
| Fresh pinned CoreTests with toolchains | Exit 0, 2,150 checks including 1,724 Spiderweb assertions | `Core.log` |
| Fresh pinned EditorTests with toolchains | Exit 0, 533 passes, zero failures or skips | `Editor.log` |

The regular checked fixture measured FPC heap used in bytes. Populating the scope raised the sampled heap from **338,112** to **706,816**, and complete-empty replacement returned it to **338,112**. Late cancellation reached **717,344** sampled bytes before returning to **339,456**, the pre-attempt level. The staged graph reserved **1,370,092 bytes** under a **2,097,152-byte** cap. In the tight case, the compact store reserved **1,328,484 bytes**. An overlapping resize would require at least **1,656,324** against a **1,332,580-byte** ceiling. After complete-empty replacement, the large batch was admitted at **1,332,484 bytes**. The heap-traced run independently returned to its own starting levels. These are fixture heap samples and conservative reservation bounds. Process-wide allocator high-water and native first-paint measurements remain part of later integration work. The graph’s conservative resize check can refuse work near the ceiling until enough headroom is available.

## Initial audit dispositions

| Finding | Reproduced defect and correction |
| --- | --- |
| P1.1 · Refresh and retention | Confirmed. The checkpoint removed the whole origin for every successful Submit, including queued and failed attempts. An attempt now updates the scope ledger independently of retained observations. Partial and capped answers merge, preserving unseen observations and their original provenance. Complete answers and eviction replace or remove only the producing origin. The two-site fixture asserts exact sites, origins, request sequences and grades through refresh, invalidation, replacement, eviction and independent revalidation. |
| P1.2 · Contradiction eligibility | Confirmed. The checkpoint treated `wfUnknown` dependency inputs as sufficient for a veto and allowed competing negative targets to quarantine a whole site. A denial now needs a current independent proof capture, applicable configuration, matched site, target and fingerprinted relevant inputs. It can quarantine only its own canonical owner/target pair. The fixture checks both insertion orders, explicit removal of either observation, and unknown, stale, incompatible, unproven, unfingerprinted and different-target negatives. Both original observations remain inspectable. |
| P1.3 · Structural lifetime | Confirmed. Semantic invalidation made inventory observations ineligible even though the membership facts remained in the store. Structural browsing now uses explicitly owned group/group and group/file membership independently of source anchors. The fixture keeps sibling membership visible across file edits, configuration invalidation and session retirement, checks stale navigation coordinates and revalidated semantic evidence, then removes only the actual withdrawn membership. |
| P2.1 · Coverage | Confirmed. An answered scope could report complete coverage with zero qualifying evidence and a capacity refusal exposed only a global flag. The ledger exposes the raw outcome and count, retained and validated observation counts, validation loss, missing materialization, edge omissions, eviction and scoped admission refusal. A refusal returns scope and reason even if the ledger lacks room for a new record. Fixtures assert a positive-but-unusable response, a refused populated refresh, a full ledger and an unrequested scope without an admitted seed. |
| P2.2 · Ordering and witnesses | Confirmed. The checkpoint sorted expansion layers while returning equal-distance hits in parent discovery order. Result lists now order by distance and semantic node key. Exact repeats coalesce in batches and in the frozen view. Distinct proof details have ordinal tie-breakers. Twelve permutations of A→B,C; B→Z; C→D assert B, C, D, Z, exact directed routes and the complete selected B witness, including endpoints, range, scope, method, generations, roles and input fingerprint. Existing diamond and frontier permutations remain in the suite. |
| P2.3 · Capacity and performance | Confirmed. The checkpoint retained orphaned handles for the lifetime of the store and measured essentially cold admission plus traversal. A cancellable frozen-source compaction reclaims explicitly obsolete nodes, preserves stale proof provenance and records scoped evidence dropped with endpoints. The fixture covers 20 capacity/rename cycles, the 50,000-node ceiling, cancelled rebuilds and obsolete publication. The benchmark adds populated updates, refresh acceptance and refusal, cancellation, freeze, rebuilding, ownership transfer and teardown. |

[Core implementation](../../Source/Lazarus/SpiderGraph.pas) · [Traversal](../../Source/Lazarus/SpiderWalk.pas) · [Deterministic fixtures](../../tests/lazarus/SpiderTests.pas) · [Benchmark](../../tests/lazarus/SpiderBench.lpr)

## Integration and snapshot ownership

- `Submit` uses a monotonic attempt sequence and a scope encoding the provider, session, effective context, relation, direction and seed if admitted. A scope-only frontier uses seed `-1`. Check the returned Boolean and `TCoverage.AdmissionLoss`. Preserve the returned outcome in the owner’s bounded frontier when `alLedgerCapacity` prevents retention. An answered observation can be filtered, refused or unmaterialized. Read `Assessed`, `Materialized`, `Eligible`, `ValidationLoss` and `EdgeOmitted` on the published view. Counts are observation counts. Edges separately count unique sites by strongest grade.
- Capture `ProofFence` when independently checking current bindings or denials. The reply’s delivery `Fence` has a separate lifetime. An old proof retains its provenance and stale state. The adapter identifies the actual proof inputs, source incarnations and configuration. Invalidate affected keys or the entire affected context when closure is unknown. The normal single-writer rule applies to mutation and cancellation callbacks poll only.
- Represent inventory membership with `wsStructure` and specify `TCoverage.Inventory` for inventory scans. Lexical containment needs its own semantic proof. Diff authoritative inventories and call `RemoveMembership` for each deleted membership. Use semantic invalidation for affected anchors, dependencies and negative queries. Check `NavigationCurrent` and verify the actual source incarnation before consuming coordinates.
- The owner captures `Stamp` and an explicit liveness mask from bounded workspace inputs. Keep isolated live inventory nodes, live evidence endpoints and known query seeds. Pin the frozen source for the full worker borrow. One worker calls `TryRebuild` on the immutable source. It owns the new graph, can apply further inventory deltas to it in isolation, and freezes it before handing it back. Remap selections by semantic keys. Target handles, traversal results and edge/evidence offsets belong to a single snapshot instance.
- The owner compares the tab, project and inventory epochs at publication. `TryReplace` additionally checks the source instance, version and fence. Success transfers the candidate into the active slot and returns the old graph for deferred reclamation. Rejection leaves both inputs owned. Discard cancelled or obsolete candidates and reclaim retired snapshots off the UI thread after the last reader releases them. A borrowed graph must stay alive and frozen. Charge active, rebuilding and retained snapshot contents, liveness mask, capture and sorting scratch against the shared owner budget before scheduling work. Limit work to one replacement and drain the retired snapshot before allocating its successor. Each core store enforces its own ceiling. The owner must enforce the shared 96 MiB accounted ceiling and avoid a whole-store overlap when the combined reservation would exceed it. Prefer bounded structural captures, explicit eviction and deferred reclamation in that case. A compacted graph retains unresolved cap history. When the adapter can enumerate a complete authoritative inventory, its refreshed coverage must explicitly resolve the affected frontier.
- The traversal contract covers typed relations, explicit member seeds, terminal ownerless references, candidate opt-in and shortest-path qualification. Expose the snapshot’s gaps and frontier beside positive and empty results. [Traversal contract](M8_CONTRACT_TESTS.md#traversal-fixtures)

## Pre-follow-up M8.1.R verification

Reran the checkpoint graph with the three P1 reproductions. It failed 12 assertions, eight for lost refresh evidence, two for an unverified contradiction veto, and two for missing inventory membership. The fixes and fixtures landed in `b7bc413cd2f85c8dd49db5f91e5fa16c4dbdbb78`. Logs for this section are under `third_party/out/m81r/` in the `m8-wip` worktree.

| Verification | Result | Log |
| --- | --- | --- |
| Checkpoint against P1 reproductions | Exit 1, 12 expected failures | `red.log` |
| Final pinned FPC 3.2.2 CoreTests with toolchains | Exit 0, 2,107 checks including 1,681 Spiderweb assertions | `final-Core.log` |
| Final focused graph tests, checked build and heap tracing | Exit 0, all 1,681 assertions passed, all 261,136 allocations freed | `final-heap-build.log`, `final-heap.log` |
| Fresh pinned Lazarus 4.6 EditorTests with toolchains | Exit 0, 533 PASS markers, zero failure or skip markers | `Editor.log` |
| Fresh pinned IDE | Exit 0, identical to the checkpoint and M7 control | `IDE.log`, `checkpoint-IDE-hash.log`, `candidate-IDE-hash.log` |

IDE SHA-256 `BCCD760A4128091EB5D00D1A71AC861675A12607E55A5FC6E0AEBEE7C96CEBB5`. Core emitted the same 48 warnings as the M8.1 checkpoint, including the FPC generic enumerator warnings. The production diff is limited to the standalone Pascal graph and traversal units.

## Pre-follow-up M8.1.R graph measurements

Win64, Ryzen 7 8845HS, Windows 10.0.26300, FPC 3.2.2 with range/overflow/I/O checks and `-O2`. Each size and label ran in a separate process with one warm-up, 20 builds and 200 Local queries. Alternated checkpoint and candidate, then reversed the order. Repeated on the final source after adding scope-only coverage and the retirement control. Pair logs are `graph-<size>-<round>-<label>.log`, final logs are in `final-graph/`. Candidate logs include individual samples. All runs exited 0, with zero sampled neighbor mismatches.

| Fixture | Pair | Build and freeze median / p95 / max ms, checkpoint → candidate | One-hop both directions median / p95 / max ms, checkpoint → candidate |
| --- | --- | --- | --- |
| small | 1 | 5.6460 / 5.8494 / 5.8818 → 5.7835 / 6.3595 / 7.4186 | 0.0077 / 0.0227 / 0.0338 → 0.0081 / 0.0148 / 0.0258 |
| small | 2 | 5.6249 / 8.2983 / 9.4324 → 5.7862 / 6.1317 / 6.3376 | 0.0084 / 0.0233 / 0.0607 → 0.0081 / 0.0142 / 0.0206 |
| medium | 1 | 162.8536 / 192.0223 / 204.0478 → 192.4833 / 220.4326 / 220.8352 | 0.0192 / 0.0562 / 0.1302 → 0.0281 / 0.0654 / 0.0857 |
| medium | 2 | 176.6450 / 245.9437 / 249.0409 → 205.3969 / 244.8867 / 247.4494 | 0.0208 / 0.0591 / 0.0809 → 0.0281 / 0.0636 / 0.0834 |
| large | 1 | 1113.0190 / 1172.1292 / 1211.9198 → 1033.9167 / 1157.1979 / 1174.2128 | 0.4104 / 0.4837 / 0.5511 → 0.0547 / 0.1621 / 0.2391 |
| large | 2 | 968.2800 / 1024.0658 / 1034.0116 → 981.2273 / 1294.6968 / 1322.0306 | 0.3134 / 0.4180 / 0.4627 → 0.0559 / 0.1603 / 0.2323 |
| small | Final | 8.6516 / 8.9553 / 9.4505 → 5.8523 / 7.4371 / 8.4795 | 0.0126 / 0.0337 / 0.0657 → 0.0082 / 0.0158 / 0.0241 |
| medium | Final | 164.0065 / 206.6233 / 208.8986 → 168.1785 / 197.4711 / 207.9834 | 0.0195 / 0.0578 / 0.0735 → 0.0201 / 0.0568 / 0.0704 |
| large | Final | 950.5924 / 1017.8672 / 1083.4446 → 1092.8623 / 1188.6238 / 1204.0304 | 0.3111 / 0.4845 / 0.8901 → 0.0540 / 0.1642 / 0.3318 |

Small admitted 550 nodes and 1,500 links. Medium admitted 11,000 nodes and 35,000 links. Both admitted their complete workloads. Large admitted 50,000 of 110,000 nodes and 113,722 of 400,000 links, with 286,278 omitted. The checkpoint admitted 115,157 links under the same 96 MiB store ceiling. The candidate charges the additional eight-byte proof capture for each fact. Large full load remained around one second, and its p95 ranged from 1,157 to 1,295 ms across candidate rounds.

### Populated store

Final `final-graph/populated-<size>.log` records the same opening and query samples followed by 20 measured updates per phase. The capped case first refused an entire refresh. All sizes then invalidated a source input, evicted 256 facts, refreshed a 128-site scope and compacted a deterministic liveness mask. Cancellation was deliberately injected after work started. Timings are median / p95 / max in ms.

| Phase | Small | Medium | Large |
| --- | --- | --- | --- |
| build+freeze | 7.1548 / 10.1760 / 10.1772 | 177.8336 / 227.5556 / 259.1544 | 1054.8337 / 1169.1428 / 1317.1667 |
| one-hop both | 0.0086 / 0.0180 / 0.0260 | 0.0198 / 0.0380 / 0.0567 | 0.0535 / 0.1610 / 0.2223 |
| refused refresh | — | — | 0.0401 / 0.0643 / 0.1002 |
| invalidate + evict | 1.2602 / 2.0683 / 2.0774 | 29.5454 / 44.5785 / 46.2764 | 101.6320 / 126.1859 / 138.3020 |
| cancel refresh | 0.0073 / 0.0116 / 0.0117 | 0.0090 / 0.0144 / 0.0148 | 0.0095 / 0.0138 / 0.0138 |
| refresh | 0.2927 / 0.5285 / 0.5356 | 5.6402 / 9.4424 / 11.0198 | 18.3554 / 28.3483 / 29.1306 |
| cancel freeze | 0.0598 / 0.0934 / 0.0942 | 0.0478 / 0.0604 / 0.0668 | 0.0548 / 0.0676 / 0.0727 |
| freeze | 2.2862 / 3.8779 / 4.0362 | 99.3086 / 124.1038 / 147.2170 | 379.6067 / 441.2264 / 465.1819 |
| cancel rebuild | 2.5654 / 3.9551 / 4.0701 | 12.8428 / 18.9504 / 19.2761 | 13.9269 / 18.7984 / 19.3161 |
| rebuild + freeze | 4.3233 / 6.7628 / 7.1511 | 133.3114 / 164.6026 / 175.0514 | 588.9223 / 679.2769 / 684.5717 |
| publish | 0.0001 / 0.0001 / 0.0001 | 0.0001 / 0.0001 / 0.0001 | 0.0001 / 0.0001 / 0.0002 |
| retire | 0.1766 / 0.2428 / 0.2472 | 4.6504 / 6.7422 / 6.7463 | 20.6757 / 26.6502 / 26.6930 |
| teardown | 0.3331 / 0.3740 / 0.3985 | 7.7071 / 8.0793 / 8.3133 | 22.4763 / 27.1117 / 27.3152 |

| Size | Initial nodes / facts / omitted generated links | Evicted / refreshed / refused / facts after refresh | Rebuild retained nodes / facts | Rebuild dropped nodes / facts |
| --- | --- | --- | --- | --- |
| small | 550 / 1,501 / 0 | 256 / 128 / 0 / 1,372 | 532 / 1,292 | 18 / 80 |
| medium | 11,000 / 35,001 / 0 | 256 / 128 / 0 / 34,872 | 10,656 / 32,703 | 344 / 2,169 |
| large | 50,000 / 113,722 / 286,279 | 256 / 128 / 128 / 113,593 | 48,437 / 106,503 | 1,563 / 7,090 |

Each initial populated store has one extra scope witness. The large store admitted 113,721 generated calls plus that witness. Its refusal identified all 128 offered sites and preserved the prior materialization. Recovery then admitted the same 128-site batch. The omitted rebuild work is from the explicit liveness mask.

| Size | Initial / compacted / overlap accounted MiB | Live / overlap / post-retire private MiB, sampled maxima | Peak incremental private MiB / isolated budget | Peak working set / ending private MiB |
| --- | --- | --- | --- | --- |
| small | 1.20 / 1.07 / 2.19 | 4.55 / 4.55 / 4.55 | 2.05 / 24 | 8.08 / 3.26 |
| medium | 27.16 / 25.58 / 52.66 | 17.17 / 26.48 / 24.03 | 28.85 / 64 | 34.46 / 8.76 |
| large | 96.00 / 90.76 / 186.68 | 52.86 / 94.58 / 69.54 | 107.86 / 128 | 110.21 / 22.36 |

The final large run peaked at 110.39 MiB total private commit, 107.86 MiB above its initial process. All isolated increments fit the corresponding 24 / 64 / 128 MiB private-memory envelopes. The large overlap accounted for 195,745,322 bytes across two stores, above the shared 96 MiB allowance for integrated admission. M8.2 must budget overlap explicitly and use bounded structural captures or retire old data before admitting a replacement that cannot fit. Final private commit remained 6.20 MiB above base for medium and 19.83 MiB for large after teardown, consistent with allocator retention in this process. Track quiescence and repeated retained memory in the integrated host. The three injected cancellation paths returned within 19.32 ms in the final runs, inside the 100 / 250 ms local targets for these cases. Native paint, frames and process-tree peaks remain unmeasured. [Performance budgets](M8_ARCHITECTURE.md#9-performance-targets-and-measurement)

Reproduce with the pinned Win64 SDK and checked compiler flags in the historical commands below. Run `SpiderBench.exe <small|medium|large> core raw` for cold loads and `SpiderBench.exe <small|medium|large> populated raw` for live-store operations. Alternate fresh checkpoint and candidate processes. Keep the flags identical.

## Pre-follow-up M8.1.R unused IDE measurements

Both labels used the freshly built IDE binary after verifying its checkpoint hash. Runs alternated pair order, used one warm-up per label and retained five measured pairs per workload. Values are medians. Edit figures are medians of per-launch p95 for 100 verified edits. Peak observations and all samples remain in the CSVs and console logs. Times are milliseconds and memory is MiB.

| Workload | Startup | First diagnostics | Edit p95 | Private | Working set |
| --- | --- | --- | --- | --- | --- |
| Empty | 514 → 511 | — | — | 4.75 → 4.77 | 18.50 → 18.50 |
| C++ project | 526 → 527 | 884 → 878 | 5.4862 → 5.2140 | 5.49 → 5.48 | 19.41 → 19.41 |
| 2 MiB C++, initial | 994 → 1120 | 1408 → 1489 | 5.2857 → 5.6061 | 14.64 → 14.64 | 28.64 → 28.65 |
| 2 MiB C++, repeat | 1126 → 1100 | 1525 → 1486 | 5.7788 → 5.3852 | 14.66 → 14.64 | 28.64 → 28.62 |
| Python | 517 → 507 | 1026 → 1020 | 5.2436 → 5.4391 | 6.14 → 6.14 | 20.23 → 20.25 |
| Mixed | 534 → 519 | Pyright 1062 → 1075, clangd 962 → 956 | — | 6.84 → 6.83 | 20.58 → 20.77 |
| Large Python, initial | 754 → 1103 | 1234 → 1548 | 5.7441 → 5.6742 | 16.51 → 16.54 | 30.66 → 30.61 |
| Large Python, repeat | 613 → 620 | 1154 → 1134 | 5.7954 → 5.6121 | 16.76 → 16.77 | 30.82 → 30.90 |
| 40-module Python package | 509 → 515 | 1243 → 1244 | 5.7600 → 5.6776 | 6.37 → 5.87 | 20.07 → 19.75 |

The initial large C++ timings missed the unused startup threshold by increasing 126 ms against a 49.7 ms allowance. First diagnostics increased 81 ms (5.75%) against 5%. Startup ranges were 631–1132 and 621–1154 ms on the same executable. Neither miss recurred in the five-pair repeat. Its control edit p95 reached 11.6831 ms on one launch. The first Large Python population also missed startup and diagnostics, by 349 ms and 314 ms (25.45%). Startup ranged 615–1134 and 724–1122 ms. The five-pair repeat met both thresholds, with startup ranges of 605–1142 and 604–1130 ms. These timings varied across labels on identical binaries. The remaining measured unused budgets passed, including idle memory and edit p95.

The ordinary C++ and repeat runs are in `paired-cpp.log` and `paired-large-cpp-repeat.log`, with complete CSVs and fixtures in the logged `perf-*` directories. Earlier relocated harness launches exited during checkout-path resolution. The final paired launchers use the worktree root. They retain ordinary foreground diagnostics and the existing pinned tools. The Python, mixed, large and package run is in `paired-python-final.log`. The large verification repeat is in `paired-large-python-repeat.log`. Their `perf-python-*` folders contain the launch-by-launch CSVs and diagnostics logs.

The edit/sync peer control passed 12 measured paired changes per label after warm-up. For 627,809-byte C++ and 717,814-byte Python buffers, median edit / snapshot / delta were 2.3990 / 0.9485 / 2.9510 → 2.1155 / 0.8365 / 2.9020 ms and 2.0475 / 1.4960 / 2.6035 → 2.0105 / 1.5130 / 2.8415 ms. Median capture pair was 3.1055 → 3.1665 ms. Median worst pump was 5.497 → 6.425 ms and maxima were 11.732 → 12.565 ms. Both launches exited 0. See `sync-control.log` and `sync-candidate.log`. All controls ran with the graph unused.

## Remaining limits and review gate

- The store uses whole bounded snapshots and a linear scan for invalidation, compaction and origin replacement. Admission order still determines the retained subset under hard caps. Exact ordering applies to the same admitted evidence. The pressure benchmark measures local polling and teardown on a worker-equivalent thread. The native first-useful-paint, projection, typing-under-load, frame and process-tree budgets require M8.2 or later integration measurements.
- The evidence boundary is supplied records. Live binding accuracy, provider pressure, response leases and foreground behavior under Spiderweb semantic traffic remain gated. M8.3a remains mandatory before any Spiderweb semantic traffic. Full M0–M7 development and portable release matrices remain scheduled for release. [Isolation gate](M8_CONTRACT_TESTS.md#isolation-gate)
- Stop on this checkpoint for independent review. Keep the M7 baseline and proceed with the M8.2 structural-only milestone only after review.

## Historical M8.1 checkpoint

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

### Initial graph measurements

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

### Initial unused IDE measurements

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

### Initial reproduction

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
