# M8.3a · Baton

M8.3a is the isolation gate. It proves that graph requests can share the editor's language-server connection without harming the editor. **It adds no user-visible feature, and the product sends no graph request until the gate has passed and been reviewed.**

## State · 2026-12-24 · Phase 1 resumed, gate closed

**Start with [the remediation page](M8_3A_REMEDIATION.md).** It has the state of each branch, the file ownership, the merge conflicts and the next steps.

- The [independent review](M8_3A_INDEPENDENT_REVIEW.md) is accepted: NO-GO, 6 P1, 29 P2 and 10 P3 findings.
- The operator authorized **Phase 1**, the transport and editor fixes. Another team does **Phase 2**, the measurement harness. The [decisions](M8_ARCHITECTURE.md#m83a-operator-decisions--2026-12-24) are in the architecture.
- Five workers were stopped once at the usage limit and work again since `188333b`. **No fix is merged or pushed yet.** Their work is in local commits, in five worktrees under `C:\Users\jazco\.codex\worktrees\m83a-remediation`.

The table shows where they resumed. The tip of each branch and its `WIP-NOTES.md` are newer.

| Branch | Findings | State |
|---|---|---|
| `m83a-w1-framing` | I2, I3, I4, I10 | Written, does not compile |
| `m83a-w2-lifecycle` | I5, I6, I7, I16 to I18 | Written, compiles, new behaviour untested |
| `m83a-w3-broker` | I9, I11 to I15, I19, I20 | Written, partly tested |
| `m83a-w4-editor` | I1, I8 | Causes found, no source change |
| `m83a-w5-verify` | Independent tests | Partly written, never compiled |

### For the next session

1. Continue Phase 1 with parallel coding agents, as the operator asked. Each worktree has a `WIP-NOTES.md`.
2. The conflict over `fOwed` between workers 1 and 3 is settled: a dictionary, see `188333b`.
3. Test before merging, merge one branch at a time, and push verified checkpoints to `origin/m8-wip`.
4. Ask the operator before full performance measurements. The other team uses the same machine.

### Rules

- **The gate stays closed.** No production graph requests, no M8.3b, no architectural alternative.
- Do not edit the isolation harness, and do not merge or cherry-pick `m8-parallel-dev`.
- No extra language-server processes and no Pyright file cancellation. Text search may only choose candidate files.
- All performance limits and failed measurements stay. No timing exception is approved.
- After the transport changes, run the [regressions](M8_3A_HANDOFF.md#regressions-on-900b7bb) again. The performance matrix follows once the harness is repaired.

### Commits

| What | Commit |
|---|---|
| Base | `2a4075a` |
| Implementation reviewed | `900b7bb` |
| Independent review | `b3ee17b` |
| Shared interface for the workers, no behaviour change | `9dd8b2f` |
| Operator decisions | `f6e1318` |
| Shared set of owed replies, no behaviour change | `188333b` |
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
| Binding competition, P2 from M8.1 | Before M8.3b |
| Clicking an empty part of the graph should clear the selection | Later Spiderweb polish, M8.6 at the latest |
| Organic layout, semantic zoom, visual polish | M8.6 |
| AltGr in the terminal, 200% scaling, physical-input checks skipped by the suites | When the hardware or desktop allows, M8.7 at the latest |
| Cause of the ordinary-condition cadence gaps and of the one slow opening | Open. Investigate only if they recur or block a gate |
