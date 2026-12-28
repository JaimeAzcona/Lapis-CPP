# M8.3a passive discovery qualification proposal

## Status

Proposal for operator review only. The existing qualification contract and all historical failures remain in force. The closed production gate remains closed. The 20 ms client, 40 ms server and 60 ms combined values remain engineering targets pending approval of a measurable replacement contract.

## Observability and attribution

The shared connection can record queue admission, completed write, first/last response bytes, decode, owner dispatch and visible result. Edit and diagnostic correlation requires connection generation, URI and document version. A write before an edit with a response still pending is a wire observation. A write after an edit and before its diagnostic is a separate observation. Neither proves the server executed the graph during that interval. Mark missing, reused, unversioned and ambiguous identities unknown. Track work that began before a trace or capture from connection creation.

Wire time includes server scheduling, transport, reader scheduling and potentially response transfer. Subtracting client timestamps cannot separate these. Server logs may provide useful debugging spans, but their availability, coverage and overhead differ by server and version. OS sampling cannot reliably associate execution with an individual LSP request. Maintaining instrumented server forks would change the measured product and impose a continuing maintenance burden. Do not claim a measured server-only 40 ms pass. Optional vendor tracing can be investigated separately if a supported version exposes correlated spans without material perturbation.

## Feasibility before qualification

Use independent project/session blocks as proposed in the matrix. Each block includes matched M7, graph-off and graph-on runs, with fixed workloads and 20 ordinary edits. Stratify by server and clangd indexing. Select projects from a documented representative sampling frame, randomize matched run order, and separate project identities across blocks. Repeated sessions of one project are clustered at project level. Generated fixtures are useful for regression and stress and cannot establish project-level independence.

Thirty independent blocks per stratum imply 600 attempts per arm per stratum and 90 matched sessions. Four strata would require 120 blocks, 2,400 attempts per arm and 360 sessions. Measure session duration and available independent projects in a separate pilot before budgeting the campaign. At the historical 3/81 graph-on post-edit writes, the naive expectation is about 22 per 600 attempts, with one unknown in the historical sample. This is descriptive only and cannot be extrapolated as a reliable population rate. At 5%, 600 attempts yield 30 expected observations, far below 100. Zero observations in 30 independent blocks bound the chance of any event in a block by 1 - 0.05^(1/30) = 9.5% at one-sided 95% confidence. This also bounds the mean attempt rate for equal-sized blocks. Treat unknowns as possible events for the upper bound. Do not use 600 as an independent Bernoulli sample size.

Estimate between-project variability from separate pilot blocks. For a planned one-sided comparison, an approximate block count is ((z[1-alpha/m] + z[0.80]) * sigma / delta)^2, where m is the frozen comparison family size, sigma is the block influence standard deviation and delta is the margin to be resolved. For example, with m=24 and alpha=0.05, the multiplier is about 3.70. A 20 ms sigma and 10 ms margin suggest about 55 independent blocks, exceeding 30. This is a planning illustration, not an observed variance. Simulate the matched block design for skewed tails and check coverage and power before approving a fixed sample. If projects or precision are insufficient, request a new design before qualification. Do not add blocks in response to unfavorable interim results.

## Proposed replacement acceptance contract

Freeze the sample, commands, server hashes, project strata, matching, comparison family, missing-data rule and thresholds before collection. Obtain explicit operator approval. Preserve the legacy verdict and historical failed rows separately. Do not manufacture overlap or alter product admission for measurement.

Use ordinary scheduling for primary foreground and diagnostic end-to-end outcomes. Report p50, p95, maximum, attempts, timeouts, failures and unknowns for each arm and operation, with matched M7 and graph-off comparisons. Include every planned attempt. Treat unobserved or failed required delivery as a failure for the primary acceptance decision and show sensitivity bounds for ambiguous identity. Avoid dropping timeouts or replacing failed blocks. Report overlap rates and conditional latency separately with counts and uncertainty. Rare conditional samples may remain inconclusive without failing the primary all-attempt outcome if the operator approves that distinction.

Resample whole matched project blocks, preserving within-block dependence and arm matching. Use a predeclared seed and 10,000 replicates. Calculate one-sided simultaneous 95% upper bounds with a frozen multiplicity adjustment across server, indexing, operation and both controls. Require bounds to meet the relevant limit. Validate interval behavior in the pilot, especially with small samples and sparse tails. Differences of p95 values are not p95s of per-attempt differences. Report sensitivity to project weighting.

For passive discovery retain 20 ms client-controlled, 40 ms server and 60 ms combined engineering targets. Measure client stages directly. Where server execution is unobservable, propose end-to-end additional p95 bounds of 20 ms without observed contention and 60 ms for the all-attempt population, with conditional contention results disclosed. This is an end-to-end proxy and cannot certify a separate 40 ms server execution limit. Require the operator to approve the proxy and any conditional decision rule explicitly. Do not add stage percentiles or infer server execution from wire delay. Preserve existing typing, UI tick, native creation, wait, cadence, memory, semantic freshness and recovery limits.

Explicit deep analysis needs a separate approved foreground latency contract because a server may continue an already-written request. Measure input-to-visible and edit-to-visible latency, report residual contention and incomplete cancellation, and require no new graph submissions after foreground activity. Freeze numeric limits only after representative measurements. Deliberate stress and fault injection verify bounded work, interruption, timeout and recovery separately and cannot replace natural scheduling evidence.

## Closure sequence

1. Review policy and semantic regressions and serialized exploratory measurements. Preserve adverse results and disclose unresolved limitations.
2. Review the sampling frame, pilot precision and proposed criteria with the operator. Keep the current contract until approval.
3. Freeze and commit the approved contract and candidate. Run fresh preparation and the short trial against pinned tools. A short trial is not qualification.
4. Obtain separate approval for full main and changed-files campaigns. Run them sequentially, inspect nested results and obtain independent review before a gate verdict.

## Provisional deep-analysis limits

For operator discussion, propose additional end-to-end p95 limits of 100 ms for completion and definition, 150 ms for rename and 100 ms for diagnostics, compared separately with both controls. Require no new timeouts or missing required deliveries. Retain the existing UI, typing, memory, semantic and recovery limits. Apply the same matched-block uncertainty procedure to deep analysis, with a separately frozen comparison family and workload.

The two-attempt explicit-pressure samples in the [results](M8_3A_PASSIVE_DISCOVERY_RESULTS.md) showed Pyright edited-incoming definition at 101.31 ms with graph on versus 28.43 ms graph off, and rename at 124.53 versus 55.97 ms. The historical larger edited-incoming rename delta reached 149.7 ms. These observations motivate a separate pilot and the proposed limits, including the narrow rename headroom. They do not establish that the limits are achievable at the population tail. The existing passive 20/40/60 ms targets remain unchanged. A deep-analysis limit never permits additional graph submissions after foreground activity.
