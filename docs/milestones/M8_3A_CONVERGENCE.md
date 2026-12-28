# M8.3a convergence investigation

**NO-GO for qualification.** The shared-server design and end-to-end direction
remain settled. Production graph activation and certification remain closed.
The work below is focused engineering evidence. It does not replace the
historical pilot or authorize a campaign.

## Pyright control

The original unpaced test assumed no diagnostics within four seconds.
The bypass left the global in-flight, debt and per-turn adaptive rest fences
active. A traced run delivered diagnostics 2,261 ms after didChange amid
20 graph requests. The unlogged bounded run delivered at 4,109 and 7,516 ms.
The original assertion is retained as the explicit legacy-starvation probe.
The real-server default still checks diagnostics and graph progress.

The existing controlled peer models a required quiet interval. Its paced and
unpaced arms now check the edited revision, actual repeated requests and
diagnostic recovery after traffic stops. This establishes sensitivity for
the quiet-window mechanism. It does not establish deterministic starvation
for Pyright. Focused isolation passed 121 checks, including 22 retry checks.
The real Pyright check passed 17. Retry coverage includes the pre-five-second
fence, cancellation with outstanding debt, slow retry refencing and a
completed fast retry clearing the fence.

## Explicit Python

The original edited incoming deltas remain +113.87 ms completion, +113.12 ms
definition and +156.36 ms rename against graph-off. The original benchmark
overrode quiet, rest and diagnostic admission limits. Five-attempt focused
measurements produced +84.4, +108.9 and +87.7 ms with those overrides.
With actual broker defaults the corresponding deltas were +90.0, +48.2 and
+40.8 ms. Each p95 is the maximum of five measured observations.

Queue-to-write p95 was at most 0.8 ms. The fixed-pressure trace shows
foreground wire waits overlapping already-written graph requests. The
server may continue after preemption. Wire time does not isolate server
execution. The default-policy run interrupted all 32 pressure batches with
unresolved work. Six setup batches were incomplete and unverified. The
defaults protect admission before dispatch, but cannot predict future input
or undo a written request. No production timing constants were changed.
Consider resumable explicit work after interruption or a narrower operation
only when it answers the requested question. No completed result may be
claimed for skipped work.

## Native evidence and semantic progress

The original natural probe queried the declaration of each caller.
It could not establish the caller's outgoing relationship. The opt-in
probe now queries the actual area call and checks the returned definition
against fixture truth, source and target revisions and origin. The focused
Python run recorded 73 accepted submissions and 73 terminal outcomes.
Fourteen distinct relationships were confirmed, 30 were stale and 29
deferred. The fixture hashes were assembled after the run. This is
exploratory evidence, and it does not establish the proposed 16/20 floor.
The component verifier is not a trusted native receipt recorder. Complete
input-to-visible, diagnostic correlation, client timing and gate provenance
remain required before certification.

The corrected opt-in delivery probes compiled for both M7 and candidate.
Bounded foreground traces passed 15/15 M7 and 30/30 candidate attempts.
The natural diagnostic stream passed 5/5 M7 and 10/10 candidate attempts.
These counts include warmups. The initial build and trace failures remain
under `third_party/out/m83-native-delivery-*`. The inventories were derived
from the exploratory CSV after collection, so they do not establish a
predeclared qualification inventory. The trace captures partial graph tick
and synchronous submission work only.

Independent review found that a matching method within a time window can
belong to an unrelated request. It also found a stale diagnostic paint
attribution risk and incomplete client-work coverage. The native verifier
must bind run, connection, request, document revision and attempt identity.
Tick and submission timings may overlap and omit other client work. These
measurements cannot yet certify the 20 ms client budget.

Preparation now captures nested regression logs and checks them against
the recorded preparation artifacts. Reuse for qualification requires
independently recorded manifest and step hashes. Trial-only local hashes
provide integrity checks without establishing trusted provenance. This
preparation verifier does not certify individual qualification gate metrics.

The component delivery verifier subsequently passed the bounded observations
above. Independent review notes that rename's measured preview boundary
and the later harness-visible event are distinct. The sampled traces have
the required ordering, but broader modal paths and actual paint visibility
need validation. The evaluator now rejects malformed semantic outcomes,
while retaining explicitly recorded stale and deferred outcomes. The
focused verifier/evaluator suite passed 31 tests. The public certification
guard remains closed.

## Design

The defensible scope is the fixed generated corpus on the pinned machine
and tools. Repeated sessions and related worktrees provide no independent
project inference. The proposed four lanes are Python, indexed C++, unindexed
C++ and indexed C. Explicit scenarios must remain separate. Counting both
explicit scenarios and four operations gives an illustrative 84 comparisons
including passive metrics and both controls. Reconcile all legacy rows and
the exact frozen family before approval.

Retain provisional passive diagnostic limits of +60 ms overall and +20 ms
without observed contention, with +20 ms directly measured additional client
work. Explicit completion and definition retain +100 ms, rename +150 ms and
diagnostics +100 ms. Compare pooled nearest-rank p95 separately with M7 and
graph-off. Unknown contention cannot certify the conditional result. The
existing typing, UI cadence, tick, creation, wait, readiness, memory,
correctness, freshness, recovery and changed-file requirements remain.
The staged v2 evaluator separates explicit scenarios and uses whole matched
blocks. Its native collector is still incomplete, and the public certification
guard remains closed.

The 30-block proposal is a planning ceiling. Temporal dependence and
simultaneous coverage have not been validated on a clean corrected candidate.
The offline synthetic sensitivity tool tests the proposed IID block
bootstrap under stationary Gaussian AR(1) alternatives. Its simulations
cannot establish the empirical dependence or certify coverage. With 100
simulations and 20,000 bootstrap replicates, coverage was 99/100, 100/100
and 92/100 for correlations 0, 0.4 and 0.8. The nominal marginal bound
was 99.9405%. These results warn against treating 30 IID blocks as validated.
The Monte Carlo intervals are too wide to establish the extreme tail.
A failed calibration or inadequate effective sample leaves the study
inconclusive. Thirty blocks per lane imply 120 matched blocks and 360
sessions. The prior 6–8 hour estimate excludes functional, stress and
changed-file gates. The legacy changed-file estimate is about 8 hours.
Allow roughly 14–16 hours for those measurement portions and 18–22 hours or
more including preparation and setup. These unvalidated estimates need
recalibration. Final thresholds, semantic floor, sample design and campaign
execution require operator approval.

## Remaining gate

- Confirm native input, actual visible paint and accepted diagnostic publication
  identity with a complete independently bound attempt inventory. Reject
  missing, stale, mismatched and fabricated evidence.
- Measure disjoint, complete client-controlled work and bind every required
  functional, timing, memory, freshness, recovery, stress and legacy gate to
  its actual artifacts. The certification guard remains closed.
- Predeclare distinct semantic opportunities and demonstrate an achievable
  floor on a clean run. Current exploratory counts cannot establish 16/20.
- Resolve the explicit Python progress limitation and repeat matched
  measurements on the corrected candidate without dropping interrupted work.
- Validate dependence, interval coverage, precision and the frozen comparison
  family. The current 30-block design is unpowered and remains a proposal.
- Commit the corrected candidate, run focused regressions and a serialized
  bounded pilot, then run fresh integrated preparation and inspect all nested
  receipts. The short trial requires a valid preparation. No fresh integrated
  preparation or short trial has been started at this checkpoint.

Operator approval remains necessary for the final numeric contract, semantic
floor, fixed sample size and full campaign execution. No production activation,
release integration or M8.3b work is authorized.


## Native scopes and semantic follow-up · 2026-12-28

**NO-GO remains.** The focused follow-up adds opt-in measurement and verification
infrastructure. It does not change production scheduling or activate the graph.
Both isolated M7 and candidate probes compiled. Eight focused Python suites
passed 43 tests before the final scope guard change, which was separately retested.

The separated-arm Pyright runs used fresh sessions in series. Natural stream,
edited diagnostics and edited explicit runs each retained all five attempts per
operation, including three warmups. With two measured observations, p95 is the
maximum. Under deliberately fixed pressure, the new traced explicit on-minus-off
differences were +60.26 ms completion, +83.29 ms definition and +97.87 ms rename.
These are exploratory, instrumented results. They do not supersede the adverse
clean pilot or establish that the provisional margins hold. The earlier defaults
experiment and noninterruptible written-request limitation still apply.

The client scope tracer directly measures disjoint UI-thread wall intervals for
selected methods. Nested foreign callbacks are identified and all other time
remains unobserved. It cannot establish total client-controlled work or the
20 ms limit. The connection-scoped classifier identifies preexisting wire overlap
and post-input writes. It cannot determine server execution or prove absence of
contention. The evaluator still rejects asserted client totals and contention
labels. Instrumentation itself perturbs timing. The raw traces, receipts and
per-file hash inventory are in `evidence/M8_3A_native_scopes_raw.zip` with SHA-256
`B654020E7611E6763C317AE5D9D2DAA26ED03B5AC4DBF45A596672C91D502DF5`.
The accompanying stream and explicit JSON summaries identify each receipt.
The initial two launches failed because the hidden desktop helper path was absent
or empty. The successful runs used the existing `m83-hidden.exe` by absolute path.

The semantic probe froze the first 20 Python caller-to-area sites and a proposed
16/20 floor before collection. The unrestricted natural run confirmed 18 outcomes
overall but only 4 distinct frozen sites. Restricting the exploratory rotation
to 20 sites still confirmed 4/20. A confirmation-aware fair probe reached 7/20,
with 18 confirmed outcomes, 48 stale and 43 deferred among 109 accepted tickets.
The floor failed in all three runs. Outcomes were verified against source and
target hashes, request origin, revisions and the returned target location.
Repeated confirmations of a site do not count as additional relationships.
The natural probe's rotating source sites and mutation invalidation explain much
of the lost coverage. Fair scheduling helped in this single trial and remains
insufficient. No lower floor is approved. The fair probe is test-only and counts
distinct caller sites to one callee. It does not establish general graph coverage.
The independent review found missing initialization and source bounds guards,
which were added and compiled after the fair run. The measured run predates those
guards. Raw observations and fixtures are in `evidence/M8_3A_semantic_raw.zip`,
SHA-256 `8977C985420AE8CB967730ED44A68D2081669E41917E62D2437BF5BC1E63AE66`.
The frozen specification and three result summaries are adjacent.

The independent reviewers also found incomplete client coverage, ambiguity in
wire attribution, missing binding of typing and UI cadence to native intervals,
and unsupported planned runner combinations. The scope verifier rejects empty
work evidence and reports execution contention as unknown. Gate verification
remains fail-closed for memory and legacy artifacts. Typing/UI collectors and
their run-bound coverage remain incomplete. Gate paths in the proposed verifier
describe required future artifacts and do not establish that preparation emits
them. Gate manifest binding must avoid a circular dependency on its own hash.

The offline plan generator predeclares balanced arm order and attempt inventories
for a fixed corpus. It is explicitly unpowered and not executable. The runner
currently generates random run IDs and lacks a planned-order orchestrator.
Edited diagnostics require a separate opt-in run and the C/C++ edited references
combination is not yet supported. A verified receipt adapter is also missing.
The planned 16/20 floor lacks per-language evidence. Temporal dependence and
sparse-tail coverage remain unvalidated. The 30-block ceiling and 18–22+ hour
estimate remain planning figures, not a frozen sample size or approved duration.

A separately compiled resume experiment passed 38 policy and 13 broker checks.
Its first focused test had an incorrect empty-outcome expectation, retained in
`third_party/out/m83a-convergence-20261228/resume-api-experiment`. It requires
unchanged revisions and no outstanding debt. It cannot undo a written request
or improve first-request latency, and there is no production caller. The unused
API was excluded from the candidate.

No fresh integrated preparation, short trial or full campaign was run. The
preparation and trial depend on a corrected candidate, complete trusted native
and gate evidence, demonstrated semantic progress and an executable reviewed
plan. Preserve the provisional latency and existing correctness, cadence, tick,
creation, wait, memory, freshness, recovery and changed-file requirements.
Final numerical contract, semantic floor, sample design and campaign execution
remain subject to operator approval.

## Extended semantic window · 2026-12-28

A single bounded fair-probe run used 60 natural edits at unchanged cadence. It confirmed 15 of the 20 frozen sites, below the proposed 16/20 floor. The run recorded 284 accepted tickets, 51 confirmed outcomes, 110 stale and 123 deferred outcomes. The longer window improved distinct coverage from 7/20, but does not establish the floor or a repeatable rate. No further window tuning was performed. Raw evidence is in `evidence/M8_3A_semantic_fair60_raw.zip` with SHA-256 `1CFD2F8EDB399C9F6EDB3768B1EF81FC17B8F4F74005CD408FC5F1B9317F46BB`. The adjacent result records all distinct matches. **NO-GO remains.**


## URI correction and native gate follow-up · 2026-12-28

**NO-GO remains.** Independent review found the fair probe compared URI strings
literally. Pyright returned an encoded drive colon, so the probe repeatedly
visited already confirmed sites. The fix uses the existing strict canonical
URI key and rejects invalid keys, wrong paths and malformed escapes. A first
compile failed because the lifecycle unit was not imported. The fresh build
passed after adding that dependency. Its failed build log is preserved.

The same bounded 60-edit fair probe then confirmed 16/20 frozen sites once.
It recorded 291 accepted tickets, 50 confirmed outcomes, 121 stale and 120
deferred. The earlier 20-edit probes and the 15/20 pre-fix run remain adverse.
This establishes one achievable observation for the longer Python window.
It does not establish repeatability, a 20-edit floor, or C/C++ coverage.
The fair probe is test-only. Raw results are in
`evidence/M8_3A_uri_scope_followup_raw.zip`, SHA-256
`D45D4FD0F3EE10EE9346F280C4284451B546FA519399A173A742C7575A7C48CD`.

Nested scope accounting now separates foreign callback intervals from their
parent broker scopes. The instrumented explicit probe passed native delivery
verification for all three serialized arms. Two measured observations per
operation gave on-minus-off +70.72 ms completion, +68.38 ms definition and
+64.22 ms rename. These small, instrumented observations do not establish
compliance. Complete client-controlled coverage and server execution
attribution remain unavailable.

The preparation path now stages native typing and UI cadence collection with
the existing tests and binds their outputs to the preparation inventory.
The collector has passed parser and synthetic verifier tests. Its native
execution still requires a focused run. Memory high-water and legacy gate
evidence remain explicitly fail-closed. The focused Python suite passed
51 tests. The public certification guard remains closed.

The offline planned-arm adapter verifies original subrun receipts and never
merges native traces. It supports Python planning and rejects unsupported
edited C/C++ diagnostics. At 30 blocks per lane, its four subruns per arm imply
1,440 process runs, including 270 unsupported subruns. The previous 18–22+
hour estimate omitted this multiplication. A rough 36–48+ hour planning range
includes 24–32 hours of measurement, approximately 8 hours of changed-file
work and 4–8 hours of preparation and setup. This extrapolation is unvalidated.
No powered sample or executable campaign is approved. Fixed-corpus scope,
temporal coverage and all provisional margins remain unchanged.

No fresh integrated preparation or short trial was run. Complete native
overhead, memory and legacy evidence, supported runner combinations,
repeatable semantic progress and temporal coverage remain open. Final
numerical contract, semantic floor, sample design and campaign execution
require operator approval.


## Native gate follow-up · 2026-12-28

The focused typing run passed the native verifier with 600 keys per mode.
Its p95 differences from no-tab were +0.0435 ms mid-build and +0.0782 ms
settled. These observations belong to their recorded candidate and do not
certify a later candidate. The fresh UI build binds the normal executable,
build log, process image and view actions to candidate
`a727f8b0708d1e43eaf5d37c46738e867926fb8e`. All view checks passed.
The cadence verifier failed on 11 intervals above 20 ms among 9,044 samples.
Maximum interval was 33.0023 ms and maximum reply 31.2517 ms. Earlier UI runs
also exceeded cadence and used an unpinned executable. No threshold changed.

Raw gate evidence and SHA-256 inventory are in
`evidence/M8_3A_native_gate_followup_raw.zip`, SHA-256
`6DD24DA1ED9CB873C372010E09E086DCAF9DD6238E384EE59DB7FA3F5E77A396`.
The archive includes binaries, logs, native key and trace records, UI
samples and marks. Focused verifier regressions passed 51 tests. A broader
discovery run was stopped after several minutes and is incomplete.

Independent review identified the encoded Pyright URI retirement defect and
native gate provenance gaps. The URI fix reached the proposed 16/20 floor once
in a 60-edit Python probe. Gate provenance is stronger, but cadence still fails
and full client overhead, memory and legacy evidence remain incomplete.
The certification guard stays closed. No integrated preparation, short trial
or full campaign was run after these blockers were identified.
