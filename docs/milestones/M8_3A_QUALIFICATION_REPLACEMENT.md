> Convergence update, 2026-12-28. The scenario-separated proposal and current limitations are in [M8_3A_CONVERGENCE.md](M8_3A_CONVERGENCE.md). The 30-block design and semantic floor remain unapproved. Certification is disabled.

# M8.3a proposed qualification contract

Status: operator approval required. The shared-server two-tier architecture stays in place. The operator approved end-to-end measurement and removal of the 100-overlap quota. No full campaign or production activation is authorized.

## Scope and workload

The available pilot is a generated 42-file fixture with 300 main-file callers and 1,000 additional callers. C, C++ and Python variants share the generator. Indexed and unindexed C++ share the same source. Repeated sessions are time blocks, never independent projects. The proposed claim covers this fixed corpus, pinned machine and tool versions only. A representative real-project population claim needs a separately sampled project frame and a new design.

Freeze four lanes before collection: Python, indexed C++, unindexed C++, and indexed C. Include unindexed C as a separate lane before claiming that configuration. Use ordinary edit, diagnostic and visible-result delivery scheduling without forcing overlap. Explicit pressure uses incoming calls for Python and references for C/C++, both with and without a preceding edit. Measure completion, definition, rename and diagnostics separately. A required edited diagnostic must be produced and correlated for each explicit scenario. Run fault injection and deliberate stress separately from ordinary scheduling.

The planning design is 30 matched time blocks per lane, 20 ordinary edits per arm per block and two explicit attempts per operation and scenario per arm per block. These are fixed proposed counts, not an empirically powered design. The pilot has one block per lane and cannot estimate between-block variance. Before approval, obtain additional clean candidate time blocks and check coverage and power for the planned margins, or explicitly approve an inconclusive-capable scoped design. Do not extend after seeing campaign outcomes. The fifth lane and any new workload require their own pilot and duration adjustment.

Each block runs M7, graph-off and graph-on with balanced randomized arm order, fresh server sessions, identical source snapshots and edit sequence. Record the random seed, schedule, project/fixture hashes, binaries, server versions, indexing settings, machine load and every attempted delivery. Serialize all performance work. Preserve failed, interrupted and ambiguous observations. A failed required delivery fails the row. Missing rows, invalid receipts, missing semantic proof, timeouts and insufficient evidence prevent a pass. Do not replace failed blocks.

## Acceptance

Compare graph-on p95 separately with M7 and graph-off. Use nearest-rank pooled p95 differences, never a percentile of paired differences. Measure visible foreground and diagnostic completion from the input or edit. Passive diagnostics allow +60 ms across all attempts and +20 ms for the no-observed-contention population. Directly measured additional client-controlled p95 must be at most 20 ms. Explicit completion and definition allow +100 ms, rename +150 ms, and diagnostics +100 ms. Unknown contention prevents conditional certification. Report wire intervals, both overlap classes, unknown attribution, counts, p50, p95, maximum, timeouts and conditional results separately. Wire delay cannot certify a server-only 40 ms execution bound.

Resample whole matched time blocks within fixed corpus strata, preserving arm and attempt pairing. Use seed 8303, 20,000 replicates and one-sided simultaneous 95% upper bounds with Bonferroni adjustment across all frozen lane, operation, mode and control comparisons. The four-lane design has 52 comparisons. Require each upper bound to meet its limit. Evaluate temporal dependence and bootstrap coverage during the precision pilot. A failed calibration or inadequate effective sample leaves the result inconclusive. No inference to independent projects is permitted.

Require useful current semantic evidence against fixture truths for each block and record eligible, confirmed, deferred, stale and rejected opportunities. The proposed floor is 16 distinct confirmed opportunities out of 20 predeclared eligible fixture opportunities per block. Record their identities and current revisions. This floor requires clean pilot feasibility validation and operator approval. A transport answer or graph start is insufficient proof. Require foreground interruption before any further graph submissions, current-origin confirmation, honest deferred coverage and stalled-request recovery. No prohibited Pyright cancellation.

Preserve the existing +2 ms typing p95, 8 ms graph tick, 40 ms native creation, 50 ms wait, 20 ms UI cadence, 300 ms readiness, 512 MiB message estimate and all other memory, correctness, freshness, recovery and changed-file gates. Preserve legacy percentage and diagnostic-delay accounting for rows outside the explicitly replaced passive and deep latency criteria. Retain historical legacy verdicts. The legacy 100-overlap quota and server-only attribution requirement are superseded only on operator approval of this replacement. Resolve any remaining legacy percentage conflict before approval.

## Execution gate

The evaluator and legacy receipt reader are preparation tools. The legacy reader deliberately emits unverified observations. The native runner still lacks complete correlated client overhead and semantic confirmation records, so a full qualification command cannot yet be certified. Freeze the final manifest, actual minimum progress and independent review before campaign approval. Run separate deliberate stress and fault tests and retain the existing changed-files campaign. A short trial cannot qualify the gate.


## Post-pilot decision

The clean pilot completed three time blocks on a generated fixture family. It did not establish independent-project variability, complete client overhead, contention classification or semantic relationship coverage. The observed edited Python explicit rows exceeded several provisional limits. The 30-block design remains a planning proposal and is not a powered fixed sample size. Do not launch a campaign from this document.

For planning only, the four natural lanes took about 233 seconds per pilot block at 12 edits per arm. Scaling to 20 edits gives roughly 388 seconds. The two sampled explicit lanes averaged 77 seconds each. Extrapolating four such lanes gives about 307 seconds. Thirty blocks therefore suggest about 5.8 hours of serialized measurement, provisionally 6–8 hours with setup. This excludes full functional gates, missing edited diagnostic correlation, deliberate stress, fault injection and changed-file checks. The earlier 8–12 hour estimate remains a conservative allowance pending calibration. Additional samples or a different design would change it.

Operator approval is still needed for the final fixed sample size, scope and numeric contract, and separately for campaign execution. The replacement must explicitly resolve the legacy percentage/diagnostic rows against the new latency endpoints. The pilot cannot justify a population-wide claim or the proposed 16/20 semantic relationship floor. Required deliveries, unknown attribution, missing rows and unresolved evidence prevent certification.

Available preparation command from the pinned worktree is `powershell -NoProfile -ExecutionPolicy Bypass -File tests/lazarus/qualify-isolation.ps1 -Prepare -OutputDir <new-directory> -Node <pinned-node.exe> -Pyright <pinned-package/langserver.index.js>`. The short legacy workflow uses `-Trial -After <complete-preparation> -OutputDir <new-directory>`. Neither command authorizes a full replacement campaign. The native replacement collector and artifact verifiers are incomplete, and the certification CLI deliberately refuses a pass.

## Follow-up status

The offline balanced plan remains unpowered and cannot yet be executed by the runner. The 16/20 semantic floor failed the frozen Python probe, including the fair test-only variant. Complete native overhead, gate collection, temporal coverage and the receipt adapter remain unresolved. See [convergence](M8_3A_CONVERGENCE.md). No numerical contract or campaign is approved.

## Follow-up evidence

One corrected 60-edit Python probe reached 16/20 frozen sites. Repeatability and other lanes remain unverified. The offline adapter implies 1,440 subruns at the unapproved 30-block ceiling. See the convergence report for revised planning estimates and unresolved gate evidence.


## Native gate decision

The native typing probe passed on its recorded candidate. A freshly built UI
candidate passed view behavior and failed the unchanged 20 ms cadence gate
with 11 excessive intervals, maximum 33.0023 ms. Complete native overhead,
memory and legacy evidence, repeatable semantic coverage, temporal interval
coverage and supported execution remain unresolved. Certification stays
closed. The 30-block ceiling and 36–48+ hour estimate remain unapproved and
unvalidated planning figures. No fresh preparation or short trial was run.
