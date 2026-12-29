# M8 · Acceptance contract for semantic Spiderweb

**Approved by the operator on 2026-12-28.** Replaces the M8.3a qualification contract as the condition for further work. The old contract, its thresholds and its failed verdicts stay on record in [M8_3A_QUALIFICATION](M8_3A_QUALIFICATION.md) and the [closure record](M8_3A_CLOSURE.md). M8.3a was never qualified for performance, and this document does not change that.

**Changed by the operator on 2026-12-29:** [item 9](#item-9-how-stalls-are-judged) has a rule that can be decided. The results measured before that stay judged by the old one.

## Three separate decisions

| Level | Question | Condition |
| --- | --- | --- |
| **Engineering readiness** | May development go on? | Focused and integrated tests of the change pass, and the production gate is closed. No performance certificate is needed. |
| **Production readiness** | May semantic discovery run for users? | The gate below passes on one commit, and the operator approves activation. Passive discovery and each explicit analysis are approved separately, per server. |
| **Release readiness** | May it be published? | M8.7: the gate again on the release build, both M0–M7 matrices, one comparison with M7, a second machine, and the operator's approval. |

**The production gate** is the constant `SemanticDiscoveryAdmitted` in `Source/Lazarus/SpiderDiscovery.pas`. It is False in every ordinary build. A test build defines `LAPIS_SPIDER_SEMANTICS`. There is no setting, file or variable that opens it at run time.

## What always holds

These are not measured against a limit. One violation fails.

- No relationship is shown as validated without the evidence that [section 4](M8_ARCHITECTURE.md#4-graph-contract) asks for. Reports are labelled as reports.
- What was not asked, cut off, refused, unanswered or outdated is visible as a gap.
- Nothing about text that has changed since is published.
- One outstanding graph request for each server, counting what was cancelled. No additional server processes, and no file-based cancellation of Pyright.
- Every queue, reply, request and result has a fixed limit.
- The UI thread never waits for a server or a graph thread.
- A stuck, slow or crashed server affects neither the editor nor another server.

## Definitions

- **Graph-on** and **graph-off** are the same executable, project, script and servers. In graph-off Spiderweb is open with semantic discovery switched off by the test. The build must contain the broker: the run fails if graph-on sends no graph request.
- **Latency** of an editor action runs from the input event to the moment its result is in the editor (completion list filled, destination reached, preview ready, diagnostics of the edited text stored). Waiting for the server and the editor's own delays count. A missing result counts as the timeout.
- **Pairs.** Attempts alternate between the arms, and the arm that goes first changes from pair to pair. The first three pairs warm up and are discarded. Nothing else is.
- **Increase** is the p95 of graph-on minus the p95 of graph-off. The earlier 60 ms was itself an allowed increase (20 ms client and 40 ms server), so it is no absolute budget, and it is not used here.
- **Natural** means default limits and a script that does not know what the graph is doing. **Forced** means that the editor action is sent right after a graph request was written.
- **UI stall** is the time in which the UI thread does not answer a window message. What makes one attributable to the graph is in [item 9](#item-9-how-stalls-are-judged).

## The gate

Run in this order, on one clean commit. Items 1–6 and 11 are functional and are repeated for a new commit only if it touches code. A commit that changes only documents keeps all evidence.

1. **Regression.** All existing suites pass. A retry is recorded and explained.
2. **Right build.** The IDE built with the define creates the broker, both servers run, and requests are counted. The ordinary build creates none.
3. **Semantics.** Zero false validated edges and zero unlabelled reports on the C, C++ and Python fixtures, which contain several targets, aliases, overloads, methods, address-taking and unresolved names. Every expected definition and outline entry of the positive controls is found.
4. **Freshness.** Edit, undo, save, rename, close and an external change during a request publish nothing outdated.
5. **Faults.** Crash, hang, slow answer, damaged message, oversized answer. The editor goes on, other servers go on, and discovery recovers without a restart of the IDE.
6. **Resources.** Queues and memory stay within the declared limits. After 20 rounds of load and rest private memory is within 5 MiB of the level after the first.
7. **Natural latency.** 100 pairs each of diagnostics after an edit, completion and definition, for C, C++ and Python. The increase is at most 20 ms. If a row misses it, 200 more pairs are taken once, and all 300 decide.
8. **Forced contention.** 30 attempts for each explicit method and server. No editor reply is lost or wrong, and the UI does not stall. The added time is reported. If any attempt adds more than 500 ms, explicit analysis stays off for that server.
9. **UI.** No stall over 50 ms in which discovery used more than 10 ms, and no material increase of recurring stalls over graph-off. The steps are typing, panning, zooming, switching views, opening files, resizing and looking at the graph while an analysis runs. See [below](#item-9-how-stalls-are-judged). The M8.2 limit of 40 ms for creating native controls stays.
10. **Progress.** With the user idle every open file is outlined and all 20 distinct targets of the probe are resolved. An analysis interrupted by typing and by editor commands finishes afterwards without being started again.
11. **Shutdown.** 20 exits each while idle, during an analysis and with a stuck server. Every one ends within the existing limit and leaves no process.
12. **Endurance.** One hour of mixed work, then about a week of ordinary use on at least three real projects, with a note of every problem.

Item 7 rests on 100 attempts because the largest of them exceeds the true p95 with more than 99% confidence if they are independent. That finds a clear regression. It cannot show a difference of a few milliseconds, and nobody should claim that it does.

### Item 9: how stalls are judged

Written before anything was measured by it. The numbers of the earlier runs were known.

**What counts as work of discovery.** All elapsed time of the UI thread in the engine, in the broker, in filling the list of reports, and in every window message of the report pane and its controls. That includes painting, layout and resizing them. Nested parts count once. Elapsed time decides, computing time is noted beside it: a wait inside of the list is still a wait that the list caused.

**What is run.** For each server 20 rounds of all window steps in each arm, in the order on, off, off, on, in one process. The watcher asks the UI thread about once in a millisecond.

**It fails if either is true:**

1. **Attributable stall.** Any stall over 50 ms in graph-on, in any step, contains more than 10 ms of discovery's work.
2. **Material increase.** For one server, graph-on has at least 5 more stalls over 50 ms than graph-off and more than 1.2 times as many, and exchanging the arms at random inside of the pairs of rounds gives such a difference in less than 5% of the cases. If that happens, the 20 rounds are taken once more, and all 40 decide.

The unit of the second test is the pair of rounds, not the single stall, because stalls come in groups. It is taken for all steps together. A step that stands out alone is reported.

**What is not explained stays so.** Every stall over 50 ms in graph-on is listed with its step, its length, the time of discovery and the computing time of the UI thread. Without a cause that was found it is called unexplained, not unrelated.

It cannot show that discovery never adds a stall. Twenty rounds find an increase that a user would notice.

## No longer required

| Dropped | Why | What remains unknown |
| --- | --- | --- |
| Any single interval over 20 ms fails | 20 ms was the resolution of a memory sampler. The same contract allows 50 ms stalls. The failing runs contained no broker. | Repeated short hitches. They are reported beside the control. |
| 100 natural overlaps for each arm | The scheduler exists to avoid them. | Rare natural collisions are sampled thinly. Forced contention covers their effect. |
| 16 of 20 sites while editing without pause | The probe moved in steps of five through twenty sites and forgot what it had confirmed. | How far discovery gets while someone types for a long time. |
| 1,440 processes, 84 comparisons | One generated fixture family on one machine supports no general claim, whatever the count. | Small regressions, and other machines. |
| p95 against both M7 and graph-off | The two controls differ by up to 59 ms from each other. | Slow drift since M7. Compared once for M8.7. |
| New evidence after every commit | It expired faster than it could be gathered. | None for commits that change only documents. |

Results are descriptive for the tested machine, projects and servers. They are not a certificate for others.
