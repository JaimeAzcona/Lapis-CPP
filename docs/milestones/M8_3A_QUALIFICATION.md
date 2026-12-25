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
3. Run all regressions with Git Bash, about 25 minutes. The last line must be `ALL PASSED`:

   ```
   bash tests/lazarus/test-all.sh final
   ```
4. Close all programs, also other Claude or Codex sessions. Plug the machine in, switch off sleep, and use nothing on it until the end.

## The campaign

About 13 hours, 44 steps, on a hidden desktop. In PowerShell, from the worktree:

```powershell
$kit = "$PWD\third_party\out\python-tools-1.1.414-24.24.0\stage-bce64e5ddbfb478ca7428cd076c4f34a\Tools\Python"
powershell -NoProfile -ExecutionPolicy Bypass -File tests\lazarus\qualify-isolation.ps1 -OutputDir third_party\out\m83\qualify1 -Node "$kit\node.exe" -Pyright "$kit\package\langserver.index.js"
```

- **It prepares by itself:** the control from `789d3fd`, the builds, the harness's own tests and the comparison of the traffic. It stops if one of them fails.
- **Progress** is in `third_party\out\m83\qualify1-logs\progress.txt`, one line per step with its exit code and the load before it. Each step has its own log beside it.
- **A failed step does not stop it.** It is recorded, and the next one runs. Never delete or repeat a failed step inside the folder.
- **After an interruption**, run the same command with `-From <the step after the last line in progress.txt>`. What the interrupted step left is moved to `qualify1-logs\interrupted-…` and does not count. The script refuses to go on if the code changed.
  If the last line says `exit -1`, that step was cut off and not finished: go on with that step itself.
- `-List` shows the steps and runs nothing.

**The script was tried** on 2026-12-24 in `third_party/out/m83/qualify-trial`: preparation, an interruption in step 3, the refusal of a step that was never begun, and going on. That folder is no evidence. The interrupted files are in `qualify-trial-logs`.

**Short diagnostics on the merged code**, no evidence for the gate either (`diag-final`):

- The memory report accepted all 10 cases. The longest time without a sample was 8.7 ms. The largest accepted reply, 63 MiB, added 69 MiB, or 77 with two graph replies stored.
- The longest graph tick against the test peer was 1.24 ms.
- With Pyright, the rows still collect overlapping attempts at the slower pace. The run was stopped after ten minutes.

## Judging it

1. The verdict is `third_party\out\m83\qualify1\report.md`, with the reasons in `qualify1-logs\44-report.log`. The memory report is step 2, the dialogs step 43.
2. **The limits are fixed.** p95 at most 20 ms or 10% slower than both controls, whichever is more. For diagnostics the 10% leave out the editor's own wait of 400 ms. Typing at most 2 ms, a graph tick 8 ms, no wait over 50 ms caused by the graph, at least 100 overlapping attempts per row.
3. A row within 5 ms of its limit needs a second campaign in a new folder with `-Rounds 8 -Attempts 50`, about 34 hours.
4. If something fails: keep it, find the cause, correct it, and begin again in a new folder.
5. Then have the result reviewed by somebody who did not write the code, and ask the operator about the gate.

**What may well fail.** The memory report rejected both earlier runs because the sampler paused for more than 20 ms (20.8 to 28.0). The rule is unchanged, and the trial stayed below it. The column that compares growth with the estimate says little for references now, because they no longer build a tree. In Pyright rows the graph sends fewer requests than before, so watch the number of overlapping attempts.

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
- The campaign's harness does not ask for these changes, so it does not measure their cost. The comparison of the traffic does not contain them either.
- Up to 1,024 waiting messages are delivered in one go. A slow receiver can hold the window that long.
- A server that works or sends for ever is shown as busy and never restarted by itself.
- The cause of one slow graph tick (13.26 ms) is probable, not proven.
- In C and C++ the semantic check needs both files open, and in no language can it tell a call from another use.

## Rules

- No production graph requests, no M8.3b, no change of limits.
- Push only `m8-wip`. No merge to `master`, no force-push, no release.
- Never delete a worktree or its `third_party` recursively. They contain junctions to shared folders.
- Do not touch `C:\Users\jazco\Projects\Lapis-CPP-parallel`.
