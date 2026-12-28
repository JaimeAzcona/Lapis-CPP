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
