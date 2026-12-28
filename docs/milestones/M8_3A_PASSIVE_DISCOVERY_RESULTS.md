# M8.3a passive and explicit analysis engineering results

## Status

Engineering checkpoint only. Production graph traffic remains closed. No qualification verdict, release integration, full campaign or M8.3b work was undertaken. The existing qualification contract and all historical failures remain in force. The [replacement proposal](M8_3A_PASSIVE_QUALIFICATION_PROPOSAL.md) needs explicit operator approval.

## Policy

The shared-server broker admits document symbols, call-hierarchy preparation, definitions and (clangd only) type definitions for known servers, bounded current documents and bounded request inputs. The document limit is 64 KiB for Pyright and 256 KiB for clangd. References, incoming/outgoing hierarchy and other workspace searches require explicit analysis. Unknown sizes and servers are deferred. A request exceeding 40 ms of observed wall cost marks its method cost class expensive for the lease. Admission is checked again before dispatch. These limits bound inputs and local work, and cannot bound server execution.

The existing adaptive rests, one-request default, debt fencing, memory bounds and stalled-request suspension remain. Deferred work is reported as such. Semantic evidence must still be validated against the current origin and document stamp. No text-derived edges are substituted. Document byte counts must come from the snapshot owner. The broker cannot independently verify a caller-supplied size.

Explicit batches require a fresh user-initiated token, at most 128 submissions and one outstanding ticket. The existing batch deadline and debt fences apply. Foreground activity interrupts the batch, including submissions between timer ticks. Cancellation follows the existing server policy and never requests prohibited Pyright cancellation. A written request may continue on the server. Progress reports unresolved work and possible contention. A successful transport reply needs separate consumer validation before it can count as verified. No server is restarted to resume a batch. The explicit entry points are harness/core APIs only.

## Natural streams

Serialized exploratory streams used the same generated fixture per language, 3 warmup pairs and 12 measured edits per arm. C++ used indexed clangd. Values are nearest-rank p95 in ms, M7 / graph-off / graph-on. Stall is the measured UI stall associated with each edit. These small, single-project samples cannot establish population bounds.

| Lane | Diagnostic p95 | Stall p95 | Graph starts, whole session | Observed graph-on overlap |
| --- | --- | --- | --- | --- |
| Pyright | 749.26 / 746.70 / 772.25 | 11.31 / 16.07 / 16.15 | 24 | 0 / 12 |
| clangd indexed | 542.73 / 526.87 / 566.32 | 31.66 / 11.31 / 24.44 | 5 | 0 / 12 |

The graph-on longest tick was 0.156 ms for Pyright and 0.971 ms for clangd. Each session started one language server. Two clangd graph operations were late under the harness limit accounting. The diagnostic differences versus graph-off were +25.55 and +39.45 ms. These observations are not passes against a final contract. No observed wire overlap is not proof of absence of server execution. Earlier exploratory runs and failed setup attempts are retained separately. Final streams used build 9, before the final deep-submission activity guard and contention-warning clearing, which were then covered by focused tests.

Raw receipts, CSV and logs are in the worktree's ignored third_party/out/m83a-natural-final2-py and m83a-natural-final2-cpp directories. The failed hidden-desktop setup is retained in m83a-natural-final.

## Explicit pressure

Fixed-attempt exploratory pressure uses explicit analysis and deliberately exercises contention. It is separate from natural scheduling. Each reported arm has two measured attempts per operation, so p95 is the maximum. Values below are end-to-end ms, M7 / graph-off / graph-on. They cannot establish a stable tail.

| Lane and operation | Completion | Definition | Rename |
| --- | --- | --- | --- |
| Pyright edited incoming | 14.12 / 11.03 / 87.59 | 23.11 / 28.43 / 101.31 | 69.50 / 55.97 / 124.53 |
| Pyright incoming | 25.66 / 18.38 / 62.61 | 85.98 / 16.79 / 49.43 | 55.71 / 35.92 / 79.77 |
| clangd edited references | 18.96 / 13.21 / 22.26 | 16.19 / 17.00 / 62.94 | 89.66 / 53.93 / 88.02 |
| clangd references | 13.87 / 16.29 / 21.97 | 13.91 / 11.44 / 43.02 | 59.43 / 36.74 / 81.23 |

Pyright incoming diagnostic p95 was 725.05 / 722.98 / 729.82 ms. clangd references diagnostic p95 was 522.42 / 525.33 / 546.58 ms. A clangd cancellation was terminal without providing a semantic result. Pyright started 58 graph operations, clangd 60, across the exploratory runs. Maximum ticks were 0.707 and 3.462 ms respectively. One server per session was observed. Historical Pyright edited-incoming rename reached +149.7 ms versus graph-off and remains adverse evidence.

Raw evidence is in third_party/out/m83a-deep-fixed2-py and m83a-deep-fixed4-cpp. Earlier failed experiments remain in their original directories. These measurements support deferring incoming and references from passive discovery. They do not establish that an already-written request can be stopped.

## Verification and review

Native policy tests passed 28 deep-state and 27 passive checks. The final focused broker run passed 120 checks across fences, cost and discovery, including interruption before the next tick. Logs are in third_party/out/m83a-final-focused and m83a-race-final2. An earlier broad synthetic run had failures in outcomes, scheduling, wire, no-wait and heap. The same five failures were reproduced against the original checkpoint in m83a-baseline-diagnostic. The earlier discovery fixture failure was corrected and the focused rerun passed. The broad suite is not fully passing.

The focused transport admission, held-debt and rest tests passed 8 must and 8 keep checks. The three-edit pinned Pyright pause test passed 20 checks after its test-only negative control was adjusted to bypass passive admission. The preceding two failed pause runs remain in m83a-final-focused and m83a-pause-final2; the passing run is in m83a-pause-final3. The final broker check is in m83a-final-check.

Independent review identified the need for a pre-send policy recheck, activity generations to distinguish same-millisecond events, hard deep payload bounds and avoidance of full editor copies in the benchmark. These changes were applied. Final review also identified the caller-supplied size trust boundary and that invalid observations abort fixed-attempt runs. Invalid or aborted runs must remain failures in any approved qualification design. The final guard closes the gap between foreground activity and the next timer tick.

## Remaining decisions

Server execution is not observable from wire timing. Vendor logs and OS sampling cannot generally provide correlated per-request execution spans without product-specific instrumentation. The proposal therefore uses conservative end-to-end comparisons, with separate directly measured client stages. No server-only 40 ms pass is claimed. The 20/40/60 ms engineering targets remain unchanged.

The independent-project design needs a representative sampling frame and a separate precision pilot. Thirty blocks per stratum give limited rare-event precision. Obtain operator approval of thresholds, sample size, unknown handling and the replacement overlap rule before freezing any contract. No full campaign has started.
