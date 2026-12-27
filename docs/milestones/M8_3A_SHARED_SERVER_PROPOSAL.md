# M8.3a shared server qualification proposal

The operator selected one shared server per existing language/project owner. The gate remains closed. The numerical limits below require explicit approval before qualification. No production graph activation is included.

## Admission and recovery

The broker defaults to one outstanding graph request across sessions. Admission requires a quiet editor, synchronized documents, an idle outgoing path, the existing typing and diagnostic fences, and no outstanding side replies. A cancelled request retains its debt until the transport settles it. Completed requests add a rest of twice their observed duration, capped at two seconds. The existing batch, rate, memory and timeout limits remain in force.

A request that exceeds its budget with outstanding debt suspends discovery on its lease. An abandoned request that remains owed past the request budget also suspends its lease. While any debt remains, no new graph request is admitted. Queued work receives an unavailable outcome when the debt is stalled. A suspended lease requires a new connection lease to resume. Foreground requests continue through their existing path. A disconnected or unsupported provider produces the corresponding outcome. Coverage must retain the unvisited or unavailable region and its reason. Empty server answers alone do not prove complete coverage. Explicit user continuation may start a new batch after a recoverable hold. Do not restart a healthy server solely to resume graph discovery.

## Server behavior

[clangd request handling](https://clangd.llvm.org/design/threads) describes per-file AST queues, discarded cancelled reads and a separate completion parse. It provides no bounded foreground preemption guarantee. Verify behavior against the pinned executable and record its version and hash.

[Pyright 1.1.414](https://github.com/microsoft/pyright/blob/1.1.414/packages/pyright-internal/src/languageServerBase.ts) maintains a previous references cancellation source. Starting a new references search can cancel the previous one. Its [analysis service](https://github.com/microsoft/pyright/blob/1.1.414/packages/pyright-internal/src/analyzer/service.ts) delays background analysis after user interaction. Neither establishes a bounded foreground priority guarantee. Keep references and workspace commands excluded from graph cancellation-safe admission for Pyright. Preserve the existing prohibition on Pyright file cancellation. The 400 ms rest and 3 s diagnostic window remain provisional.

## Attribution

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

Complete the bounded Python semantic verification and independent review. Run short serialized trials with pinned real servers and representative indexed and unindexed projects, including edits, completion, definition, rename preview and diagnostics. Record natural overlap and phase attribution. Obtain explicit approval of numerical limits and overlap methodology before updating qualification gates. Fresh preparation must bind the committed candidate and server hashes. Full campaigns, production activation and M8.3b require separate approval.
