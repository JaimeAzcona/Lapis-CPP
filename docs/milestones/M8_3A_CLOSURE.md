# M8.3a · Engineering closure record

**Closed as an engineering milestone on 2026-12-28 at `b2829c2`, by decision of the operator. Full performance qualification was not achieved.** No later document may cite M8.3a as qualified.

## Delivered

- A bounded transport, shared by the editor and graph requests: framing, outbox, side lane, lost and late replies, shutdown and restart, file watching.
- A request broker with bounded replies, one outcome for each ticket and rejection of outdated results.
- A semantic prover in the tests, with zero false edges on its fixtures.
- Regression suites: isolation (1,712 checks at `b2829c2`), transport (722), file watching (387).

These also fixed defects that reached the editor without any graph: broken Pyright references after an early cancel, replies lost without notice, a hang when the IDE closed, and references cut off without notice.

## Not achieved

| Subject | Result on record |
| --- | --- |
| Performance qualification | Never completed. No full campaign ran. |
| Integrated preparation on one commit | Never passed as a whole. |
| Explicit Python analysis | Forced contention added 113–156 ms at p95. Single `incomingCalls` took up to 504 ms. |
| UI cadence at 20 ms | Failed: 11 of 9,044 intervals, longest 33.0 ms. |
| Semantic floor of 16 of 20 | Reached once in five runs. |
| Pyright starvation control | Failed as written. Diagnostics came after 2.3–7.5 s. |

The verdicts were NO-GO and stay so under the contract they were given for.

## What the audit found about this evidence

- **Cadence.** The tested program contained no broker, and its profile ran no language server. The figure says nothing about M8.3a. There was no control run, so it also does not show whether the structural pane has become slower since M8.2.
- **Semantic floor.** In all five runs 81–94% of the confirmed sites followed the previous one at a distance of five, in a list of twenty. The probe also dropped its memory of confirmed sites after each edit. All twenty sites had the same target.
- **Starvation control.** It assumed that Pyright never answers within 4 s of load. That depends on the machine.

## Defects handed to M8.3b

| | Defect | Reproduced | Now |
| --- | --- | --- | --- |
| H3 | One late answer stopped discovery until the server reconnected, for every server | Yes, on `b2829c2`: another server's request ended as *unavailable* | See the [M8.3b baton](M8_3B_BATON.md) |
| H4 | Input anywhere ended an explicit analysis, with no way to resume | Yes: the old tests required it, and 32 of 32 measured batches ended so | same |
| M3 | A request made before the edited text was sent was refused for good | Yes, on `b2829c2`: it ended as *deferred* | same |

All evidence stays where [M8_3A_EVIDENCE_LOCATIONS](M8_3A_EVIDENCE_LOCATIONS.md) lists it. No worktree or branch was removed.
