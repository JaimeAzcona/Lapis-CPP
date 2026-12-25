# M8.3a · Baton

M8.3a is the isolation gate. It proves that graph requests can share the editor's language-server connection without harming the editor. **It adds no user-visible feature, and the product sends no graph request until the gate has passed and been reviewed.**

## State · 2026-12-24 · Phase 1 merged, Phase 2 in progress, gate closed

**Start with [the remediation page](M8_3A_REMEDIATION.md#phase-2).** It has the branches, worktrees and open points.

- The [independent review](M8_3A_INDEPENDENT_REVIEW.md) is accepted: NO-GO, 6 P1, 29 P2 and 10 P3 findings.
- **Phase 1**, the transport and editor fixes, is on `m8-wip`. The operator approved its values provisionally, with [conditions](M8_ARCHITECTURE.md#m83a-operator-decisions--2026-12-24).
- **Phase 2**, the evidence repair, was taken over from the parallel team. Its commits are merged, its unfinished harness continues on `m83a-harness`.
- The operator authorized the harness-only experiments (Phase 3) and performance measurements.

### For the next session

1. All three Phase 2 branches are merged. The [campaign](M8_3A_REMEDIATION.md#phase-2) was suspended at step 5 by the operator on 2026-12-24. **Development comes first now.** State of the five branches on 2026-12-24, 21:50:
   - Merged: `m83a-lists` (pushed), `m83a-ticks` (`bdc37c4`), `m83a-memory` (`7f5a140`), `m83a-semantics` (`759c98e`).
   - Open: `m83a-transport` (`w2-lifecycle`, `f2459ba`), finished by its worker. Review and merge it, delete `WIP-NOTES.md` before. Then put the line for `EndHeader` in `LspFrames.pas` in: `if (Size > High(Integer)) or ((Size < 0) and Seen) then TooLong else if (Size < 0) and Strict then Malformed;` and make the `Observe` in `TestI3` a `Must`. **I13 needs the operator:** the servers are not told about files changed on disk, options in those notes.
   - The hangs of the editor suite are explained, both in the tests: the answer to the rename dialog came before the dialog, and the run that was then ended left copies of unsaved files, so the next runs asked whether to restore them. Fixed, three runs with 542 checks pass.
   - Then fix: a reply with a wrongly encoded path (`%zz`) raises in `UriToPath`, and the command gets neither a result nor an error.
   - Run `tests/lazarus/test-all.sh <folder>` after each merge. Record the results in the [remediation page](M8_3A_REMEDIATION.md), which knows only the results list so far.
   - Last: the campaign from step 1 on the final code with `tests/lazarus/qualify-isolation.ps1`. The script is untested beyond `-List`: try the preparation, an interruption and `-From` once.
2. Judge it with `measure-isolation.ps1 -Report`. Repeat rows near a limit with 8 rounds of 50 attempts in a new folder.
3. Fix what failed, keep every failed measurement, and measure the fix again.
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
