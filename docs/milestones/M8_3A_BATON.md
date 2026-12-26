# M8.3a · Baton

M8.3a is the isolation gate. It proves that graph requests can share the editor's language-server connection without harming the editor. **It adds no user-visible feature, and the product sends no graph request until the gate has passed and been reviewed.**

## State · 2026-12-25 · six independent audits before the qualification, gate closed

**Start with the [handoff](M8_3A_QUALIFICATION.md).** It has the exact procedure for the qualification and the open decisions. The [remediation page](M8_3A_REMEDIATION.md#development-round-of-2026-12-24) says what was changed and why.

- The [independent review](M8_3A_INDEPENDENT_REVIEW.md) is accepted: NO-GO, 6 P1, 29 P2 and 10 P3 findings.
- **Phase 1**, the transport and editor fixes, is on `m8-wip`. The operator approved its values provisionally, with [conditions](M8_ARCHITECTURE.md#m83a-operator-decisions--2026-12-24).
- **Phase 2**, the evidence repair, was taken over from the parallel team. Its commits and the finished harness are merged.
- **I13** is fixed: the servers hear of files that other programs change. The operator ordered it on 2026-12-24.
- The operator authorized the harness-only experiments (Phase 3) and performance measurements.

### Audits of 2026-12-25

The operator [decided all open questions](M8_3A_QUALIFICATION.md#decisions-of-the-operator) and ordered six independent audits: memory and parsing, concurrency, transport, file monitoring, semantics, and the integrity of the qualification. **The full campaign does not start before their findings are corrected and a verdict on readiness is given.**

- Reviewers report first and change nothing. The lead then assigns each file to one worker.
- Each works in its own worktree below `C:\Users\jazco\.codex\worktrees\m83a-audit`, branch `m83a-audit-<name>`.
- Reports are in `third_party/out/m83/audit` of the `m8-wip` worktree. Git ignores them, so the results also go into the remediation page.

State at 20:40 on 2026-12-25. Only the corrections named as merged are on `m8-wip`. The others are on their branches.

| Audit | Findings | Correction |
|---|---|---|
| Transport | One window message delivers all waiting messages, 900 of 900 in the test (P1). The reader pauses although the editor is idle (P2). Later reviews: a message loop that did not end during a flood (P2), and graph replies that timed out on a busy machine because their thread had a low priority (P2) | Merged, `0b9b03a` and `93e02a8`, after three reviews. Open: a measurement of typing with the new priority, and a test for one small correction |
| Memory | A damaged message of 100 KB can end the IDE, past the depth guard (rated P1). The memory estimate is up to 11% too low. Four P3 | Merged, `e960319`. Isolation, core and location tests pass, and the IDE builds |
| File monitoring | Six P2, no P0 or P1. Two reviews of the corrections found thirteen more, four of them P2. One was a broken configuration file that ends the IDE | Merged, `8169445`. Open: **the measurement of the cost, which has never run** |
| Qualification | 13, five of them P1. The review of the new harness found five more. The worst: a failed step could be repeated until it passed | **Not merged.** The five are being corrected. The operator will have to rule on `delay40`, and probably on `stream` |
| Semantics | The prover accepted 15 false edges in new fixtures | Merged, `dfa8ff3`, harness only. A blind test by another reviewer found no false edge, but one missing call without a word. That is being corrected on the branch |
| Concurrency | Three P2: the UI thread could wait for a suspended reader, also without a graph; a failed allocation ended the graph decoder, or restarted the editor's connection. Four P3 | Merged. `SideLaneTests` now runs with `TransportTests` |
| Rename prompt, found by the qualification audit | It opened in more than 50 ms, in M7 too | `70a8136`: plain buttons. `EditorTests` 626 of 626. The gain is only a diagnostic value so far |

**Tests of the merged source** (`f68d5af`, `test-all.sh`, 2026-12-25): everything passed but one of the isolation checks, among it 626 editor, 2,222 core, 1,793 Spiderweb, 249 location, 387 file and 705 transport checks. The program contains no graph requests. The failed check looked for a request that had already been answered. With a pause of 50 ms before it, it failed 3 of 3 times, and each time the answer was there. It now accepts the answer too, and the isolation tests passed 3 of 3 times. An earlier full run, before the thread of the graph replies got the normal priority, failed twice beside 32 busy processes.

**Found on the way, older than this work:** if `external-tools.json` cannot be read, the next OK in the tools dialog overwrites it. Branch `m83a-audit-tools`.

### For the next session

1. See where the audits and corrections stand, and finish them.
2. Run `tests/lazarus/test-all.sh final`, then the [campaign](M8_3A_QUALIFICATION.md#the-campaign) from step 1. The two earlier campaigns were made with older code and do not count.
3. Judge it, fix what failed, keep every failed measurement, and measure the fix again in a new folder.
4. Have the result reviewed independently, then ask the operator about the gate.

### Rules

- **The gate stays closed.** No production graph requests, no M8.3b. Discovery and size checks exist only in the test harness.
- No extra language-server processes and no Pyright file cancellation. Text search may only choose candidate files.
- All performance limits and failed measurements stay. No timing exception is approved.
- Do not change `C:\Users\jazco\Projects\Lapis-CPP-parallel`. It holds the other team's uncommitted files.

### Commits

| What | Commit |
|---|---|
| Base | `2a4075a` |
| Implementation reviewed | `900b7bb` |
| Independent review | `b3ee17b` |
| Shared interface for the workers, no behaviour change | `9dd8b2f` |
| Operator decisions | `f6e1318` |
| Shared set of owed replies, no behaviour change | `188333b` |
| Phase 1 merged | `a6b9637` |
| Commits of the parallel team merged | `c52cd04`, `1ece6a7` |
| M7 control | `789d3fd` |

The rest of this page is the original brief. It describes the state before M8.3a.

## Start here

- Continue on `m8-wip` in `C:\Users\jazco\.codex\worktrees\m8-wip\Lapis-CPP`. The M7 control is `789d3fd`, still the tip of `lazarus-migration`.
- Read the [isolation design](M8_ARCHITECTURE.md#mandatory-isolation-gate-before-m83-traffic), then the [gate itself](M8_CONTRACT_TESTS.md#isolation-gate). They are the requirements. This page only orients.
- The final M8.2 state is in the [handoff](M8_2_HANDOFF.md).

## Entry requirements

1. The operator starts M8.3a explicitly. M8.2 being complete does not start it.
2. Before any measurement, freeze the matrix of response sizes, fragmentation, concurrency and peer delays in milliseconds. Keep malformed frames and broken or stalled peers in separate fault tests.
3. Three conditions on one machine: unmodified M7, candidate with the graph off, candidate under pressure. Compare p95 with **both** controls, from at least 100 matched attempts per operation and scenario.
4. A failed required case, an unaccounted queue or a callback that cannot be protected closes the gate. Stop for architecture review. There is no exception for a single local request.

## What the shared path does today

The transport, session, document and queue units are byte-for-byte those of M7. M8.2 did not touch them. Checked again at `a9e3cab`:

| Place | Behaviour that the gate must bound |
|---|---|
| `Source/LspClient.pas`, reader thread | Copies the remaining buffer after each message and parses each whole JSON value. A valid header may announce any length |
| `fInbox` | One queued UI delivery per message, with no limit on count or bytes. A cancelled request's reply still occupies it |
| `Source/Lazarus/LspOutbox.pas` | First in, first out, with no byte limit. A queued graph frame can delay a foreground one |
| `Source/LspSession.pas`, `Finish` and `Current` | `OnFinished` arrives before the typed result. Rename and code actions treat a workspace-only change differently. Characterise both, do not change them |

A large valid reply holds up everything behind it on the same connection. Priority in the outgoing queue cannot fix that.

## What exists and can be reused

- **Graph core (M8.1):** `SpiderGraph.pas` and `SpiderWalk.pas` hold identities, evidence, proofs, coverage and bounded walks. They have no LCL or language-client imports. Keep it that way.
- **Structural pane (M8.2):** `SpiderStructure`, `SpiderWorker`, `SpiderGeometry`, `LclSpiderweb`, `LclSpiderHost`. One worker, immutable scenes, epochs that reject stale work, a shared 96 MiB reservation.
- **Fake server:** `LspTestPeer.pas`, started with `--rpc-peer`. It can hold replies, answer cancelled requests and log every method through `LAPIS_PEER_LOG`. It still needs barriers, fragmentation, large replies and slow reading.
- **Traffic comparison:** `TestSpiderPythonPeer` in `EditorTests.lpr` compares ordered language-server traffic with and without the graph.
- **Harnesses in `tests/lazarus`:** `measure-spider-typing.ps1`, `measure-spider-memory.ps1`, `measure-spider-unused.ps1`, `test-ide-views.ps1`, `test-spider-listener.ps1`, `watch-spider-tests.ps1`.

## Constraints that carry over

- Existing callbacks, their order and their ownership stay as they are. Graph requests get their own receiver, route and cancellation, and never use the foreground `FBusy`, rename state or popups.
- Any change to shared transport needs an independent review.
- Limits: graph UI tick 8 ms, one-time creation of native controls 40 ms, no wait over 50 ms, sampler gap 20 ms, typing p95 at most 2 ms slower, full readiness 300 ms p95. **The M8.2 exceptions do not carry over.** Expect the 20 ms cadence to fail at times under ordinary conditions, and get a decision before relying on kept-awake runs again.
- Run anything that opens windows through `HiddenDesktop.cs`. Ask the operator before using their screen or keyboard. To test what is visible, check which window is on top. A covered window still counts as visible.

## Deferred work

| Item | When |
|---|---|
| Organic layout, semantic zoom, visual polish | M8.6 |
| AltGr in the terminal, 200% scaling, physical-input checks skipped by the suites | When the hardware or desktop allows, M8.7 at the latest |
| Cause of the ordinary-condition cadence gaps and of the one slow opening | Open. Investigate only if they recur or block a gate |
