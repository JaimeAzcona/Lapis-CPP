# M8.3a shared server qualification proposal

See [the proposed qualification matrix](M8_3A_QUALIFICATION_MATRIX.md) for the updated sampling design and operator decisions.

The operator selected one shared server per existing language/project owner and provisionally accepted 20/40/60 ms as engineering targets. Final acceptance requires representative evidence and explicit approval. The gate remains closed. No production graph activation is included.

## Admission and recovery

The broker defaults to one outstanding graph request across sessions. Admission requires a quiet editor, synchronized documents, an idle outgoing path, the existing typing and diagnostic fences, and no outstanding side replies. A cancelled request retains its debt until the transport settles it. Completed requests add a rest of twice their observed duration, capped at two seconds. The existing batch, rate, memory and timeout limits remain in force.

A request that exceeds its budget with outstanding debt suspends discovery on its lease. An abandoned request that remains owed past the request budget also suspends its lease. While any debt remains, no new graph request is admitted. Queued work receives an unavailable outcome when the debt is stalled. A suspended lease requires a new connection lease to resume. Foreground requests continue through their existing path. A disconnected or unsupported provider produces the corresponding outcome. Coverage must retain the unvisited or unavailable region and its reason. Empty server answers alone do not prove complete coverage. Explicit user continuation may start a new batch after a recoverable hold. Do not restart a healthy server solely to resume graph discovery.

The Pyright-only policy also tracks a decaying wall-time estimate by operation class. After activity, the quiet period is at least the existing limit and at most two seconds. A slow request cannot be preempted by this policy. The [engineering results](M8_3A_SHARED_SERVER_RESULTS.md) retain the observed stress limitations.

## Server behavior

[clangd request handling](https://clangd.llvm.org/design/threads) describes per-file AST queues, discarded cancelled reads and a separate completion parse. It provides no bounded foreground preemption guarantee. Verify behavior against the pinned executable and record its version and hash.

[Pyright 1.1.414](https://github.com/microsoft/pyright/blob/1.1.414/packages/pyright-internal/src/languageServerBase.ts) maintains a previous references cancellation source. Starting a new references search can cancel the previous one. Its [analysis service](https://github.com/microsoft/pyright/blob/1.1.414/packages/pyright-internal/src/analyzer/service.ts) delays background analysis after user interaction. Neither establishes a bounded foreground priority guarantee. Keep references and workspace commands excluded from graph cancellation-safe admission for Pyright. Preserve the existing prohibition on Pyright file cancellation. The 400 ms rest and 3 s diagnostic window remain provisional.

## Attribution

The older LAPIS_ATTRIBUTION_TRACE capture described below is historical. The current isolated LAPIS_LIFECYCLE_TRACE events and nalyze_lifecycle.py support multiple requests, explicit unsent outcomes, labelled stream attempts and URI/version matching. Unknown attribution remains explicit. See the [matrix](M8_3A_QUALIFICATION_MATRIX.md) and [results](M8_3A_SHARED_SERVER_RESULTS.md).

Use monotonic clocks and correlate connection identity plus request ID. Record graph enqueue, completed pipe write, first and last reply bytes, decode and owner delivery. Record foreground enqueue, completed write, complete frame, parse, dispatch, handler and visible completion. Record edit write and matching diagnostic bytes and display. Retain missing and ambiguous events. The existing wire capture in IsolationPressure and stage probes in IsolationBench supply these observations for supported single-request cases. Stage probes alone cannot identify server execution. Multiple connections and overlapping requests need explicit identity validation before attribution.

Run `python tests/lazarus/attribute_isolation.py <bench.csv>` for an observational stage and overlap summary. This tool does not change verdicts. Queue, parse, dispatch and handler durations describe client stages. Write-to-first-byte includes server work, scheduling and pipe transport, and is an upper bound on server time. First-to-last-byte includes transfer and reader scheduling. Report the visible remainder and any unmatched stages separately. Compare matched controls and inspect per-attempt phases. Percentile differences do not identify server execution and phase percentiles cannot be added. Where server time cannot be distinguished from client transport, mark attribution unknown and keep the end-to-end result.

For a candidate bench run, set `LAPIS_ATTRIBUTION_TRACE` to a fresh JSONL path and use `--wire-jsonl` with the analysis script. This opt-in trace records capture sequence, workload labels, connection address, request IDs, queue and completed-write timestamps, first and last body bytes, graph delivery and observed edit writes where available. Connection addresses may be reused after a session ends. It marks multiple matching requests or edits ambiguous. Zero denotes a missing event. Captures begin when the bench arms them, so work already outstanding at that point is unobserved. A stream with multiple requests is ambiguous and cannot establish the proposed overlap category without further capture work. The diagnostic marker timestamps the chunk containing the end of a text match, which may be a proxy for arrival. It does not independently verify the notification URI or version. The original CSV stages still lack connection identity and remain provisional. Full client budget attribution also needs editor delivery and visible completion correlated to the same request.

## Proposed matrix for approval

| Category | Proposed rule | Evidence |
| --- | --- | --- |
| Client-controlled overhead | At most 20 ms added p95 for transport, scheduling and processing against both controls | Matched lifecycle traces, including queue, parse, dispatch and UI work, with unclassified time reported |
| Accepted non-interruptible server contention | At most 40 ms added p95 attributed to server contention, and at most 60 ms added end-to-end p95 against each control | Real pinned clangd and Pyright, actual wire overlap, matched workloads and controls; attribution unknown cannot pass this category |
| No observed contention | Existing 20 ms additional latency requirement | Same controls and operation boundaries |
| Typing and UI | Existing typing p95 +2 ms, 8 ms graph tick, 40 ms native creation, 50 ms wait and 20 ms cadence requirements | Existing form, witness and stall measurements |
| Memory and correctness | Existing 96 MiB reservation, message bounds, semantic precision and recovery requirements | High-water counters, exact fixtures, stale and failure tests |
| Unsupported or unresponsive server | No additional process or automatic retries; suspend discovery and report coverage gaps | Fault tests, wire debt and foreground completion |

The 40 ms server proposal is a conservative target for interactive work. The historical delay40 peer exceeded the original limit by 43.3 ms for completion, 41.0 ms for definition and 36.1 ms for rename. All three remain failures under the original contract. Real historical clangd C++ indexed edit-incoming completion increased 26.5 ms and C indexed completion 33.5 ms. Pyright edit-incoming completion increased 79.4 ms and incoming completion 48.0 ms. These are mixed end-to-end observations, not isolated server time. In particular the Pyright 79.4 ms result exceeds the proposed 60 ms ceiling. It remains adverse evidence and motivates slower admission. The 60 ms ceiling limits additional delay to roughly one visible interaction interval while retaining the separate 20 ms client budget. It is a proposal for operator review and may prove unattainable.

For each operation compare graph-on p95 against both M7 and graph-off, retaining all attempts, timeouts, stalls and failed rows. Report median, p95, maximum and counts. Preserve the original percentage rule where applicable to legacy rows. Freeze workload, attribution rules, server versions and thresholds before qualification. Do not use the proposed limits to relabel historical failures.

## Diagnostic overlap

The original predicate requires a graph write after the edit and before the diagnostic. Historical evidence found 25/432 clangd and 0/160 Pyright attempts. Preserve those results. For the revised experiment observe ordinary product scheduling and classify a graph already written before the edit with no first reply byte at the edit separately from a graph written after the edit. Record first and last reply bytes, edit write and diagnostic arrival. A pending wire response establishes outstanding work, with unknown execution state. Do not force overlap, delay diagnostics or change the production schedule for the measurement. Report all denominators, observed overlap and non-overlap. If the required 100 genuine observations per arm cannot be obtained, report the category inconclusive and seek an operator decision on feasibility. Never substitute test-only scheduling for product evidence.

## Remaining path

The bounded Python verification and independent reviews are complete. Extend the short experiments to representative indexed and unindexed projects with matched M7 controls. Establish reliable connection-scoped diagnostic notification and version correlation and editor delivery and visible completion timestamps. Record natural overlap and phase attribution. Obtain explicit approval of numerical limits and overlap methodology before updating qualification gates. Fresh preparation must bind the committed candidate and server hashes. Full campaigns, production activation and M8.3b require separate approval.

## Experimental evidence · 2026-12-27

The serialized hidden-desktop trials used clangd 23.1.7, LLVM revision `6532c21545b74e8dbc62183785d397da73e2442e`, and Node 24.24.0 with Pyright 1.1.414. SHA-256 hashes were `F9DE7C149BCF70CDC995B1993C4808C264DAEBE31B54200AFF4BE6549B652354` for clangd, `48D1892809AC34D21AED7B21B3FBF6D6A4273B34A6637215E02F2D8FCEFCB38E` for Node and `F200762078EB9880FAF421A5B30F9EF3055B1D85C6F10780D75DB4DA8D8499F1` for the Pyright entry point.

The short `incoming` trial used the harness stress schedule, one requested measured pair per operation, and no M7 control. The graph-off and graph-on values below are descriptive p95 milliseconds after warmup. Counts vary with the harness schedule. With these small samples p95 is the maximum. They cannot establish a limit or isolate server contention.

| Server | Operation | Graph on | Graph off | Counts on/off |
| --- | --- | ---: | ---: | ---: |
| clangd | Completion | 20.04 | 15.44 | 2/2 |
| clangd | Definition | 16.50 | 71.88 | 1/1 |
| clangd | Rename | 39.28 | 45.51 | 2/2 |
| Pyright | Completion | 52.73 | 28.71 | 1/1 |
| Pyright | Definition | 65.69 | 32.06 | 1/1 |
| Pyright | Rename | 136.29 | 40.79 | 1/1 |

The Pyright differences of 24.02, 33.63 and 95.50 ms are adverse observations. The last exceeds the proposed 60 ms total ceiling. They are not server-only measurements. A separate `commands` trial completed on both servers, including edits, code actions, navigation and a second root. The product-schedule `stream` trial completed with zero observed legacy overlaps in three tries per server. Its diagnostic p95 was 520.54 ms on versus 521.44 ms off for clangd and 739.94 ms on versus 751.29 ms off for Pyright, with three measured attempts per arm. All six lifecycle captures per server were ambiguous because multiple graph requests occurred. No revised overlap is proven.

The first standalone clangd trial lacked a compiler profile. The first command and incoming trials also exposed trace-only ambiguity leaking into the legacy outcome. The corrected trials are reported above and all failed logs remain preserved. Raw local evidence is under `.worktrees/m83a-operator/third_party/out/m83-operator-experiments{,2,3,4,5}`. These ignored outputs are local evidence and are not included in the Git push.

The bounded Python semantic verification passed 22 checks in 721,891 ms. The edited and open proofs each rejected 69,539 false claims and left 197 undecided, with zero false claims accepted. The edited check rejected all 68 old or relabelled claims. Evidence is under `.worktrees/m83a-operator/third_party/out/m83a-python-operator-verify/retry-01`. The earlier interrupted run remains preserved.
