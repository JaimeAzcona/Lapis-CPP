# M8.3b · Baton

Semantic discovery behind the closed production gate. The rules are in the [acceptance contract](M8_ACCEPTANCE.md). M8.3a is closed, but it was never qualified for performance, see the [closure record](M8_3A_CLOSURE.md).

**State on 2026-12-28:** the broker is simplified and the three defects of the audit are fixed. The discovery engine works against a scripted server. It has not yet run with clangd or Pyright, and the IDE does not use it yet. The gate is closed.

## Defects of the audit

Each was first reproduced on the unchanged source of `b2829c2`.

| | Before | Now | Test |
| --- | --- | --- | --- |
| **H3** one late answer stopped every server until a reconnect | Another server's request ended as *unavailable* | Only the server that owes the answer waits. It is used again when the answer comes or the server restarts. A late answer is never published. | isolation `recovery`, discovery `faults`, `stuck` |
| **H4** any input ended an explicit analysis | Required by the old tests | Only *Cancel*, a finished analysis or a text change that makes its subject uncertain ends it. Typing, editor requests and a hidden graph make it wait. *Resume* asks only what is missing. | isolation `discovery`, discovery `interrupted`, `cancel` |
| **M3** a request made before the edited text was sent was refused for good | Ended as *deferred* | It waits until the server has the text. | isolation `unsent` |

## What was simplified in the broker

`SpiderBroker.pas` lost 268 lines and gained 117. `SpiderAnalysisPolicy.pas` (136 lines) is gone.

| Removed | Why it was not needed |
| --- | --- |
| Separate batches for deep analysis | They ended at any input, which was H4. An explicit request now just waits for its turn. |
| Cost classes for methods | A rest in proportion to the measured time does the same without a table that somebody must maintain. |
| Leases suspended for good, a global limit of owed answers | They caused H3. The server that owes an answer is held alone. |
| One request in all | One for each server and two in all. Servers are separate processes. |

**Kept:** one outstanding request for each server, cancelled ones included; the editor first; fixed limits for queues, replies and stored items; rejection of anything asked about an older text; no additional process and no file-based cancellation of Pyright.

## The discovery engine

`Source/Lazarus/SpiderDiscovery.pas`.

- **By itself:** outlines of open files, then the definitions of the names they call. At most 64 names for each file and 256 questions until a text changes.
- **When the user asks about a symbol:** definition, references, possible callers and calls, one step deep.
- **Every relationship is a report of the server.** The engine cannot store anything stronger, and the tests check each stored fact.
- **What is missing is named:** refused, cut off, unanswered, unsupported and outdated.
- **After an edit** nothing from before is current. A running analysis begins again if its symbol can be found without doubt. Otherwise it ends as incomplete.
- **Answers are stored in steps of about 5 ms.** Before that, storing a large outline took 35–54 ms in one piece. Now the longest step is 18–25 ms, in a file of 246 KB with 1,201 functions.

## Test results of the first checkpoint

| Suite | Result |
| --- | --- |
| Isolation | 1,751 checks passed, twice |
| Transport | 58 tests, 723 checks passed |
| Pyright pauses | 83 checks passed. Diagnostics after at most 1,375 ms with the graph and 672 ms without |
| File watching | 387 checks passed |
| Passive policy | 29 checks passed |
| Discovery, scripted server | 4,293 checks passed with the gate closed, 4,292 with it open |
| Ordinary IDE | Builds, and contains no broker, lane or discovery code |

Two tests were corrected because they relied on the old scheduler. Neither correction loosens what the tests accept:

- **`admission`** cancelled a request that had not been sent, in some runs. Then nothing is owed and the server is free. The old broker suspended it all the same. The test now waits until the request has reached the server: 0 failures in 40 runs, before that 15 in 25.
- **`pacing`** expected a second 8 MiB request to start at once. The server rests about 2,000 ms after the first, which is just what the test skipped. It now waits for the start: 0 failures in 20 runs, before that 1 in 8.

## Open

1. **One unexplained transport failure.** "The lost reply can be that of a cancelled request" (`exact`) failed once in a full run. It did not fail again in 78 single runs, nor in 72 runs of a build from before this work. It uses no broker, and neither the client nor the test has changed. The cause is unknown.
2. **Pyright without pauses.** With neither the pause nor the rest rule it gave no diagnostics within 10 s. The product always uses both. The old starvation control was judged machine-dependent, but the effect is real.
3. **References in Python.** Pyright's `references` cannot be cancelled safely, so it is not asked for and shown as a gap.
4. **The graph hides the source.** Discovery only runs while the graph is visible, so it seldom meets editor work. Performance tests must force the contention.
5. Live tests with both servers, the IDE integration, the semantic probe and the performance comparison.
6. The exit condition of M8.3b: a subset of direct uses that is validated, for each server. At present nothing is validated.

## Before production

Every item of the [gate](M8_ACCEPTANCE.md#the-gate) on one commit, then the operator's approval. None has been claimed.

Related: [branch reconciliation plan](BRANCH_RECONCILIATION.md).
