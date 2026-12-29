# M8.3b · Baton

Semantic discovery behind the closed production gate. The rules are in the [acceptance contract](M8_ACCEPTANCE.md). M8.3a is closed, but it was never qualified for performance, see the [closure record](M8_3A_CLOSURE.md).

**State on 2026-12-28:** the broker is simplified and the three defects of the audit are fixed. The discovery engine works against a scripted server and with the real clangd and Pyright. A test build of the IDE shows its reports. The ordinary build contains no part of it. The gate is closed.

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
| One request in all | One for each server and two in all. Servers are separate processes. The two do not include cancelled requests that a server still owes; the one for each server does. |

**Kept:** one outstanding request for each server, cancelled ones included; the editor first; fixed limits for queues, replies and stored items; rejection of anything asked about an older text; no additional process and no file-based cancellation of Pyright.

## The discovery engine

`Source/Lazarus/SpiderDiscovery.pas`.

- **By itself:** outlines of open files, then the definitions of the names they call. At most 64 names for each file and 256 questions until a text changes.
- **When the user asks about a symbol:** definition, references, possible callers and calls, one step deep.
- **Every relationship is a report of the server.** The engine cannot store anything stronger, and the tests check each stored fact.
- **What is missing is named:** refused, cut off, unanswered, unsupported and outdated.
- **After an edit** nothing from before is current. A running analysis begins again if its symbol can be found without doubt. Otherwise it ends as incomplete.
- **Answers are stored in steps of about 5 ms.** Before that, storing a large outline took 35–54 ms in one piece. Now the longest step is 18–25 ms, in a file of 246 KB with 1,201 functions.

## With the real servers

`tests/lazarus/test-discovery-live.ps1` asks about every marked place in the hand-written fixtures, as a user would.

| | C | C++ | Python |
| --- | --- | --- | --- |
| Outline, functions found | 28 of 28 | 46 of 46 | 40 of 40 |
| Definitions asked for, exact of wanted | 45 of 49 | 50 of 53 | 41 of 42 |
| Possible callers, exact of wanted | 38 of 38 | 46 of 48 | 18 of 26 |
| References, exact of wanted | 48 of 48 | 53 of 56 | not asked |
| Differences without a listed reason | 0 | 0 | 0 |

The listed reasons are in the `truth.txt` of each fixture. The servers also report relationships that do not exist, for example clangd counts the use of a method for its whole family of overrides. **That is why nothing here may be shown as more than a report.**

The six attack and blind fixtures were not used to correct the engine. The engine had no fault of its own in them, but the servers differ from the truth in places that nobody has listed. The test prints these and does not fail. One definition that was found by itself was wrong: clangd merges functions of the same name in two programs.

**Faults of the engine that only the real servers showed**, all corrected and now covered by the scripted server too:

- A symbol was stored at the start of its declaration, not at its name.
- A call inside an overload was taken for a call of that overload, so its references went to the wrong function.
- Callers of a function that Pyright calls a module, because it is imported by another name, were dropped.
- Calls that a server reports without a place were dropped without the right reason.
- **An answer that covers only a part of the project counted as complete**, for example without a project index. It is now a gap, also if the index is finished while the question runs. For Pyright it is always one: it does not report calls by another name of the function.

## In the IDE

Only in a build with `LAPIS_SPIDER_SEMANTICS`. A list below the graph shows the reports with their places and what is not fully known. *Analyze symbol at cursor*, *Cancel*, *Resume*, *Go to place* and *Go to target* work on it. Each row says that it is not validated. An analysis stays when the user goes to the source and back.

`tests/lazarus/test-ide-discovery.ps1` builds this IDE and drives it on a hidden desktop with both real servers. It passed five times in a row. With clangd suspended, typing went on after 62–105 ms (time until the test saw the change), Cancel worked, and the IDE closed within 150 ms and left no server.

It found that the status said "done" while the last answers were still missing. That is corrected.

## Independent review of `9210c14`

A reviewer who had not written the code read all of it and reported 12 findings. Nine were reproduced on that commit with the new tests `symbols`, `honest` and `many`. The table says so where one was not.

| | Finding | Now |
| --- | --- | --- |
| 1 | An answer that was half stored when the user asked about another symbol went into the new analysis. In the test, 960 uses of the wrong function | Dropped with the old analysis |
| 2 | After an edit, the status still said that every question was answered, even when the reports had been thrown away | Incomplete, with the reason. *Resume* asks again |
| 3 | More than 500 calls in the last item were cut without a word | A gap |
| 4 | The list stopped at 1,000 rows and showed the oldest | Current ones first, and it says how many are left out |
| 5 | A partial answer after an edit was called "not asked again" | The real reason |
| 6 | Open files beyond 64 were not mentioned | Counted, and a gap |
| 7 | Outgoing calls were taken as complete. The limit of clangd's references was judged by the editor's last search. Read in the code, not reproduced | Always a gap for Pyright and for clangd before 20. The graph's own answer is judged |
| 8 | A number that is none raised an error, again in every tick | The answer is dropped once and named |
| 9 | The list copied every stored fact at each refresh. Not reproduced as a delay | Copies only what it shows, 0.8 ms with 2,000 facts |
| 10 | All calls of a function in a closed file were refused if the server called it a module | Kept |
| 11 | Cancelled requests can add to the two in all | Intended, see above. Now written down |
| 12 | A call outside of the text was dropped without a word | A gap |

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
5. **`semantics-c`** in `test-methods.ps1` fails with "differences in indexed: calls", `two.start > two.report`. It did so on 2026-12-26 and 27 too, before this work. A true call is not confirmed, because clangd merges two programs. No false one passes.
6. The performance comparison in the IDE. The semantic probe no longer moves in steps of five and keeps what it confirmed. That compiles, but has not been run.
7. The exit condition of M8.3b: a subset of direct uses that is validated, for each server. At present nothing is validated.

## Before production

Every item of the [gate](M8_ACCEPTANCE.md#the-gate) on one commit, then the operator's approval. None has been claimed.

Related: [branch reconciliation plan](BRANCH_RECONCILIATION.md).
