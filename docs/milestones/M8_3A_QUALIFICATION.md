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

## The campaign

48 steps and a preparation, on a hidden desktop, roughly 17 to 20 hours. That is an estimate: with a real server only commands count that come before the answer begins, and how many tries that needs is not known for every row. In PowerShell, from the worktree:

```powershell
$kit = "$PWD\third_party\out\python-tools-1.1.414-24.24.0\stage-bce64e5ddbfb478ca7428cd076c4f34a\Tools\Python"
powershell -NoProfile -ExecutionPolicy Bypass -File tests\lazarus\qualify-isolation.ps1 -OutputDir third_party\out\m83\qualify1 -Node "$kit\node.exe" -Pyright "$kit\package\langserver.index.js"
```

- **It prepares by itself:** all regressions (`test-all.sh`, the last line must be `ALL PASSED`), the control from `789d3fd`, the builds, the harness's own tests and the comparison of the traffic. It stops if one of them fails.
- **The plan is written first**, into `plan.json`: 10 rounds of 40 attempts for the test peer, 3 of 40 for each language server. `manifest.json` names the commit, the programs and the servers with their hashes. Each receipt names the manifest.
- **Everything is in the one folder:** `progress.txt` with one line per step, `steps.jsonl` with the records and the hashes of all files, `logs`, copies of the programs in `bench`, and `report.md`.
- **A failed step does not stop it.** It is recorded, never repeated, and the next one runs.
- **After an interruption**, run it with `-OutputDir <the folder> -Continue`. It finds the step itself. What the cut off step left is moved to `aside` and does not count. Without `-Continue` it only says which step is next. It refuses to go on if Source, tests, scripts, a program or a server changed.
- **A step in which the machine slept or changed its power source** does not count. It runs again by itself, at most three times.
- `-List` shows the steps and runs nothing. `-Trial` runs a few attempts of everything and can never pass.

A step for files that other programs change is still missing. Its place is marked in `New-Plan`, before the report.

## Judging it

The last step is the report. Its exit code is that of the campaign. **No code opens the gate.**

| Code | Meaning |
|---|---|
| 0 | Everything passed |
| 3 | The evidence is complete and all shared parts passed, but the table of methods names some that are not eligible for a server. The [contract](M8_CONTRACT_TESTS.md#isolation-gate) then requires a review of the architecture |
| 1 | Anything else: missing or invalid evidence, a failed shared part, or a row that is not decided |

1. **The limits are fixed.** p95 at most 20 ms or 10% slower than both controls, whichever is more. For diagnostics the 10% leave out the editor's own wait of 400 ms. Typing at most 2 ms, a graph tick 8 ms, no wait over 50 ms, at least 100 overlapping attempts per row. The same p95 limit holds for all attempts, also those that met no graph request.
2. **Shared parts:** the test peer, the graph ticks, the memory, the dialogs, the preparation, and every row in which the candidate is worse than M7 already without the graph.
3. **A wait over 50 ms fails its row.** Only one kind is left out: a wait that ended before the graph gave the broker its request, if nothing of an earlier attempt was under way. For the others the report prints how often they come with and without the graph.
4. **The dialog passes only if no opening of the candidate took over 50 ms.** The comparison with M7 is printed for the operator.
5. **Memory:** ten cases, sampled by a second process with no gap over 20 ms. Two stored graph replies may add at most 24 MiB, at the peak and afterwards.
6. **A row within 5 ms of its limit is not decided.** The report names the lane. `-Repeat live-cpp-0` (or several, with commas) adds rounds up to 10 to the same folder and reports again. All rounds count. What failed clearly in the first three stays failed.
7. If something fails: keep it, find the cause, correct it, and begin again in a new folder.
8. Then have the result reviewed by somebody who did not write the code, and ask the operator about the gate.

**What the report says about itself.** It lists what the campaign does not cover, the steps that were run again, the processor load, and a 95% range for each increase. Three rounds are not balanced: M7 runs first in two of them.

**Diagnostics at the pace of the product (`stream`).** With Pyright an attempt counts only if a graph request came between the change and the diagnostic, because each request puts Pyright's analysis off. With clangd that hardly ever happens: its diagnostics come before the graph's next request. There all attempts count, and the report says in how many a request came between.

## Decisions of the operator

All made on 2026-12-25, recorded in the [architecture](M8_ARCHITECTURE.md#m83a-operator-decisions--2026-12-24). None is open.

| Question | Decision |
|---|---|
| **Pauses for Pyright**, 400 ms and 3 s | Approved provisionally, subject to qualification |
| **May a text count refuse a request?** | Yes, if the gap is reported explicitly. A text match never establishes a fact or an edge |
| **The 512 MiB estimate** | Kept |
| **Monitoring of files that other programs change** (I13) | Approved, subject to verification of correctness and performance. See the [remediation page](M8_3A_REMEDIATION.md#files-that-other-programs-change-i13) |

## Known limits

- **Files changed by other programs** reach the servers up to about 1.5 s after the last change, at most about 4 s during steady writing, and up to 13 s when more than 200 change at once. Not watched: headers and packages outside the project folder, virtual environments, and the folders below a drive or below the user's own folder if that is the project. clangd does not index a closed source file again.
- While a project is open, Windows may refuse to rename a folder **above** it.
- The campaign does not make such changes yet, so it does not measure their cost. The comparison of the traffic does not contain them either.
- Up to 1,024 waiting messages are delivered in one go. A slow receiver can hold the window that long.
- A server that works or sends for ever is shown as busy and never restarted by itself.
- The cause of one slow graph tick (13.26 ms) is probable, not proven.
- In C and C++ the semantic check needs both files open, and in no language can it tell a call from another use.

## Rules

- No production graph requests, no M8.3b, no change of limits.
- Push only `m8-wip`. No merge to `master`, no force-push, no release.
- Never delete a worktree or its `third_party` recursively. They contain junctions to shared folders.
- Do not touch `C:\Users\jazco\Projects\Lapis-CPP-parallel`.
