# M8.3a · Handoff and qualification

State on 2026-12-24, after the development round. **The isolation gate is closed.** The product sends no graph request, and M8.3b is not started. What is missing is the full qualification on the final code, an independent review and the operator's decision.

## Where things are

| What | Where |
|---|---|
| Code | Branch `m8-wip`, worktree `C:\Users\jazco\.codex\worktrees\m8-wip\Lapis-CPP` |
| What was changed and why | [Remediation page](M8_3A_REMEDIATION.md#development-round-of-2026-12-24) |
| What the language servers report | [Semantics](M8_3A_SEMANTICS.md) |
| Record of the first implementation | [M8_3A_HANDOFF.md](M8_3A_HANDOFF.md), state of `900b7bb` |
| Requirements | [Isolation gate](M8_CONTRACT_TESTS.md#isolation-gate), [operator decisions](M8_ARCHITECTURE.md#m83a-operator-decisions--2026-12-24) |
| M7 control | Commit `789d3fd` |
| Suspended campaign, old code | `third_party/out/m83/campaign` and `campaign2` with their logs. Kept, including the failed runs. They do not count for the present code |
| Workers' branches | `m83a-lists`, `m83a-ticks`, `m83a-memory`, `m83a-semantics`, `m83a-transport`. All merged. Their worktrees are idle |

`third_party/out` is not in Git and exists only on this machine.

## Before the campaign

1. Complete the audits of 2026-12-25 and their corrections, see the [baton](M8_3A_BATON.md). Any change of `Source` or `tests/lazarus` afterwards means starting again.
2. Check out the commit to qualify, with nothing uncommitted in `Source`, `tests` and `scripts`.
3. Close all programs, also other Claude or Codex sessions. Plug the machine in, set sleep on mains power to never, and use nothing on it until the end. The script refuses to start on battery, on a machine that sleeps by itself, or beside other work. It changes no setting.

## The two campaigns

A preparation, a main campaign of 41 steps and a campaign of 18 steps for files that other programs change. All on a hidden desktop. **Together roughly 24 to 28 hours**: 2.5 to 3 for the preparation, 14 to 17 for the main campaign, about 8 for the changed files. These are estimates from short runs, on a machine that other work shared. With a real server only commands count that come before the answer begins, and how many tries that needs is not known for every row. In PowerShell, from the worktree:

```powershell
$kit = "$PWD\third_party\out\python-tools-1.1.414-24.24.0\stage-bce64e5ddbfb478ca7428cd076c4f34a\Tools\Python"
function Qualify { powershell -NoProfile -ExecutionPolicy Bypass -File tests\lazarus\qualify-isolation.ps1 @args }
$out = "third_party\out\m83"
Qualify -OutputDir $out\prepare1 -Prepare -Node $kit\node.exe -Pyright $kit\package\langserver.index.js
Qualify -OutputDir $out\main1 -After $out\prepare1
Qualify -OutputDir $out\files1 -Files -After $out\prepare1
Qualify -OutputDir $out\main1 -With $out\files1     # the overall verdict
```

Without `-After` a campaign prepares for itself. The last line judges both folders again and refuses them if commit, Source, tests, scripts, programs, servers, Windows, processor or compiler differ. **Only its result is the overall one.** A single campaign says that it is not.

**The ten longest steps.** Each stands for all of its kind.

| Step | Times | Estimate each | What it proves |
|---|---:|---:|---|
| preparation | 1 | 2.5 to 3 h | The regressions pass on this very code, and M7 and the candidate send the same traffic |
| `live-py-0-methods-*` | 3 | 45 min | Commands do not wait for definition, call hierarchy and closed-file requests to Pyright. Longest because its remaining commands take about 20 s for each attempt |
| `files-py-*` (`quiet`, `build`, `save`, `burst`, `switch`, `steady`) | 6 | 35 min | What the watcher costs with Pyright, by kind of change. 16 processes |
| `files-cpp-*` (the same) | 6 | 35 min | The same with clangd |
| `live-cpp-1-*` | 3 | 25 min | clangd with its index: outline, symbols, references, callers, edits, short requests |
| `live-cpp-0-*` | 3 | 25 min | The same without the index |
| `live-c-1-*`, `live-c-0-*` | 6 | 25 min | The same for C |
| `live-py-0-*` | 3 | 25 min | The same for Pyright |
| `live-cpp-*-methods-*`, `live-c-*-methods-*` | 12 | 22 min | The other methods and the remaining commands with clangd |
| `dialog-cpp`, `dialog-peer` | 2 | 15 min | The rename dialog opens within 50 ms in 1,400 openings each |

- **The rounds of the test peer** went from 10 to 3. Each row keeps 120 attempts in each arm. M7 comes first in two of the three rounds. `-Repeat peer` adds rounds up to 10.
- **`-Prepare`** keeps the regressions for both campaigns. `-After` accepts them only if they are complete, `ALL PASSED`, and belong to the same Source, tests, scripts, programs and servers, by their hashes. The report compares them again.
- **It prepares by itself:** all regressions (`test-all.sh`, up to 2.5 hours, needs Python 3.12 or newer; the last line must be `ALL PASSED`), the control from `789d3fd`, all builds, the harness's own tests and the comparison of the traffic. It stops if one of them fails.
- **The plan is written first**, into `plan.json`, and the manifest contains its hash: 3 rounds of 40 attempts for the test peer and for each language server. `manifest.json` names the commit, the programs and the servers with their hashes. Each receipt names the manifest.
- **Everything is in the one folder:** `progress.txt` with one line per step, `steps.jsonl` with the records and the hashes of all files, `logs`, copies of the programs in `bench`, and `report.md`.
- **A failed step does not stop it.** It is recorded, never repeated, and the next one runs.
- **After an interruption**, run it with `-OutputDir <the folder> -Continue`. It finds the step itself. What the cut off step left is moved to `aside` and does not count. Without `-Continue` it only says which step is next. It refuses to go on if Source, tests, scripts, a program or a server changed.
- **Before and after each step** it compares Source, tests, scripts, programs and servers with the manifest. After a change it stops, and the step does not count.
- **A step does not count** if the machine slept or changed its power source, if other work took more than 10% of the processor time of the machine, or if a build, a test or a language server ran beside it. A step that passed is then run again, at most three times.
- **Other work excuses no failure.** A step that failed counts, whatever ran beside it: a wrong or lost answer, a crash, a timeout of the bench, a process left running, any `FAIL` line, or a failure of which nobody can tell the kind. The one exception is a step in which the bench met too few answers under way (`insufficient overlap`). It is repeated at most twice. Each such attempt stands in the verdict with exit code, load, longest time, longest wait and folder, and the best result is then a ruling.
- **A step that was cut off after its last receipt, or after a failure, counts by its receipts.** So a campaign cannot be stopped because a result displeases. If only some of its runs had ended, it runs again and the report asks for a ruling. All discarded files are kept in `aside`, with their hashes in the records, and the report looks at each of them again.
- `-List`, also with `-Files`, shows the steps and runs nothing. `-Trial` runs a few attempts of everything and can never pass.

### Files that other programs change

- **12 steps with `measure-files.ps1`**, one for each language and scenario: completion, hover, definition, diagnostics and typing in the sessions of the editor. Four conditions: M7, M7 whose servers are told of the changes, the candidate without the watcher, the candidate with it. 4 rounds of 25 attempts, and in each round another condition comes first, so each is once at each place. Its own check must end with `ACCEPTED`.
- **4 steps of typing in the real main form**, `form-*`, scenarios `switch` and `steady`. Another program writes the files while keys are due every 90 ms, in groups of five. The clock of a key runs from the moment it is due until it is drawn, so it contains whatever the form does with a report of changed files. 3 rounds of 35 groups for M7, the candidate without watcher and graph, and the candidate with both. That gives 105 first and 420 further keys for each.
- **The rules were fixed before any campaign:** all rounds count, together. The p95 of each round is printed beside the common one. A round whose p95 or median differs from that of every other round by more than the limit of the row is flagged, never left out.
- **Against both controls.** A row fails if the candidate is over the limit against M7 or against itself without the watcher. If M7 whose servers are told is just as slow, the line says so, but the row still fails. Servers that are told of changes have more to do, so **expect failures here**; the operator then has the figure that explains them.
- A row within 5 ms of its limit, or 0.5 ms for typing, needs a ruling.
- **Threads and handles:** at most 2 threads and 16 handles more at the end. That is the author's check for leaks, not a limit of the contract.

**Graph requests without an answer.** The bench waits 30 s for an answer, the product 5 s. Both campaigns count each answer that came later than 5 s, and each timeout of a request that was sent. None is left out. Any at all needs a ruling. A graph decoder that gets no processor time ([FWS-2](M8_3A_REMEDIATION.md)) shows up like this. The campaigns keep other work away, so they do not provoke it.

## Judging it

The last step is the report. Its exit code is that of the campaign. **No code opens the gate.** Starting a finished campaign again judges it anew.

| Code | Meaning |
|---|---|
| 0 | Everything passed |
| 3 | The evidence is complete and all shared parts passed, but the table of methods names some that are not eligible for a server. The [contract](M8_CONTRACT_TESTS.md#isolation-gate) then requires a review of the architecture |
| 4 | No row failed, but the operator has to rule on at least one. They stand at the top of the verdict |
| 1 | Anything else: missing or invalid evidence, a failed shared part such as the changed files, or a row that is not decided |

1. **The limits are fixed.** p95 at most 20 ms or 10% slower than both controls, whichever is more. For diagnostics the 10% leave out the editor's own wait of 400 ms. Typing at most 2 ms, a graph tick 8 ms, no wait over 50 ms, at least 100 overlapping attempts per row. The same p95 limit holds for all attempts, also those that met no graph request.
2. **Shared parts:** the test peer, the graph ticks, the memory, the dialogs, the preparation, and every row in which the candidate is worse than M7 already without the graph.
3. **A wait over 50 ms fails its row.** Only one kind is left out: a wait that ended before the graph gave the broker its request, if nothing of an earlier attempt was under way. For the others the report prints how often they come with and without the graph.
   This also holds for the warm-ups, unless a control had as many in the same round. Their times are left out of p95.
4. **The dialog passes only if no opening of the candidate took over 50 ms.** The comparison with M7 is printed for the operator.
5. **Memory:** ten cases, sampled by a second process with no gap over 20 ms. Two stored graph replies of 8 MiB may add at most 24 MiB, at the peak and afterwards. Both must still be stored at the peak, and the editor's own reply must have ended alike.
6. **A row within 5 ms of its limit is not decided.** The report names the lane. `-Repeat live-cpp-0` (or several, with commas) adds rounds up to 10 to the same folder and reports again. All rounds count. Each limit is looked at for itself: what failed clearly in the first three stays failed, also if another limit of the same row was near. For typing in the test peer, where only 2 ms are allowed, the band is 0.5 ms.
7. If something fails: keep it, find the cause, correct it, and begin again in a new folder.
8. Then have the result reviewed by somebody who did not write the code, and ask the operator about the gate.

**What the report says about itself.** It lists what the campaign does not cover, the steps that were run again, the processor load of each step and that of other work, and a 95% range for each increase.

**The order.** Graph off and graph on take turns within one process. The order is drawn for four pairs and turned round for the next four, so each is first equally often. M7 is another program and runs before or after that process. Three rounds cannot be shared equally by two programs, so M7 comes first in two of three rounds in three lanes and in one of three in the others. A lane with 10 rounds is balanced. The report refuses any other order.

**Halves instead of quarters.** Commands to a real server must meet each quarter of the time until the graph's answer begins, at least 10 times. If the bench's calibration before the first attempt finds that this time is under 1 ms, and the measured attempts agree, each half counts instead. The report says which rows those are. Every counted attempt still overlaps.

**Diagnostics at the pace of the product (`stream`): an open ruling.** An attempt counts only if a graph request was written after the change and before the diagnostic arrived. At this pace that is rare, by design. A row with fewer than 100 such attempts is no evidence. This is what was tried, at about 2.3 s for each try:

| Server | Tries | With a request in between | Tries that 100 would need |
|---|---:|---:|---:|
| Pyright | 160 | 0 | Unknown. The product sends no request between a change and its diagnostic, for up to 3 s |
| clangd, C with index | 300 (60 and 240) | 10 (2 and 8) | 3,000, about 1.9 h. By chance alone between 1,700 and 6,200 |
| clangd, C | 55 | 5 | 1,100, 0.7 h |
| clangd, C++ | 46 | 5 | 920, 0.6 h |
| clangd, C++ with index | 31 | 5 | 620, 0.4 h |

With clangd the diagnostic is there about when the product's pause of 500 ms after the input ends. **100 overlaps in all four lanes would take about 3.6 hours if these small samples were exact.** They are not: to have them with 95% certainty in each lane takes about 7.7 hours, and with one hour for each lane C with index would reach about 50. So they are not planned. The bench gives up after 3 tries for each planned attempt, 360 in each lane, and the rows go to the operator. No weaker condition counts as an overlap. A slowdown, a stall or a lost diagnostic in any of these tries still fails the row.

What the operator can rely on instead: the rows `diagnostics` of the single methods do have a request in between, but with the pauses of the bench, not of the product. `stream-free` leaves out the pauses. It has 5 attempts in each round, only shows why they are needed, and is never judged.

**`delay40` needs a ruling, too, if it is up to 40 ms over the limit.** It shows a server that cannot be interrupted for 40 ms, and only that much is excused. The [handoff](M8_3A_HANDOFF.md) declares it a diagnostic, but the contract names such delayed work as a workload. More than that, a wait over 50 ms, or a candidate that is slower without the graph fails as in any other row. About 40 ms are expected, so the best result to expect of a campaign is 4, not 0.

## Decisions of the operator

Made on 2026-12-25, recorded in the [architecture](M8_ARCHITECTURE.md#m83a-operator-decisions--2026-12-24). **Open is one:** may `stream` pass without evidence from the product's own pace? See the table above.

| Question | Decision |
|---|---|
| **Pauses for Pyright**, 400 ms and 3 s | Approved provisionally, subject to qualification |
| **May a text count refuse a request?** | Yes, if the gap is reported explicitly. A text match never establishes a fact or an edge |
| **The 512 MiB estimate** | Kept |
| **Monitoring of files that other programs change** (I13) | Approved, subject to verification of correctness and performance. See the [remediation page](M8_3A_REMEDIATION.md#files-that-other-programs-change-i13) |

## Known limits

- **Files changed by other programs** reach the servers up to about 1.5 s after the last change, at most about 4 s during steady writing, and up to 13 s when more than 200 change at once. Not watched: headers and packages outside the project folder, virtual environments, and the folders below a drive or below the user's own folder if that is the project. clangd does not index a closed source file again.
- While a project is open, Windows may refuse to rename a folder **above** it.
- The campaign measures only typing in the main window while files change, the other operations in the sessions. The comparison of the traffic does not contain such changes.
- Up to 1,024 waiting messages are delivered in one go. A slow receiver can hold the window that long.
- A server that works or sends for ever is shown as busy and never restarted by itself.
- The cause of one slow graph tick (13.26 ms) is probable, not proven.
- In C and C++ the semantic check needs both files open, and in no language can it tell a call from another use.

## Rules

- No production graph requests, no M8.3b, no change of limits.
- Push only `m8-wip`. No merge to `master`, no force-push, no release.
- Never delete a worktree or its `third_party` recursively. They contain junctions to shared folders.
- Do not touch `C:\Users\jazco\Projects\Lapis-CPP-parallel`.
