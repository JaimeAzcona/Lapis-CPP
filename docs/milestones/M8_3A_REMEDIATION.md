# M8.3a · Remediation, Phase 1

Fixes for the shared transport and the editor, from the [independent review](M8_3A_INDEPENDENT_REVIEW.md). Authorized by the operator on 2026-12-24, with the [decisions](M8_ARCHITECTURE.md#m83a-operator-decisions--2026-12-24) recorded in the architecture.

## Status · 2026-12-24 · fixes tested on a local trial branch, waiting for the operator

**The isolation gate is closed. No finding is fixed on `m8-wip` yet.** All four fix branches are combined on the local branch `m83a-integration`, tip `0e9232b`, and pass every test. They are **not merged and not pushed**, because the [proposed values](#proposed-values) are not approved. The table shows where the workers stood when they paused. [Progress](#progress-since-188333b) has what followed.

On `m8-wip` there are only two steps: `9dd8b2f` declares the interface shared by the workers and changes no behaviour (1,098 isolation checks pass), and `f6e1318` records the operator's decisions.

Worktrees: `C:\Users\jazco\.codex\worktrees\m83a-remediation\<name>`, branch `m83a-<name>`, base `9dd8b2f`. **Read `WIP-NOTES.md` in each first.** It has the design, the open points and the next steps. Delete it before merging.

| Worker | Findings | Commit | State |
|---|---|---|---|
| `w1-framing` | I2, I3, I4, I10 | `bd01236` | Code written for all four. **Does not compile**, nothing tested |
| `w2-lifecycle` | I5, I6, I7, I16, I17, I18 | `c45fcb9` | Code written for all six. Compiles, 1,098 isolation checks pass, but these **do not cover the new behaviour** |
| `w3-broker` | I9, I11 to I15, I19, I20 | `a13215c` | Code written for all eight. The units compile in a scratch build, `LclMain.pas` was not compiled. Scratch tests that failed before now pass for I11 to I15 and I19. I9 was changed after its last test. Isolation, core and editor tests **not run** |
| `w4-editor` | I1, I8 | `4f7ca9b` | **No source change.** Causes found, design drafted |
| `w5-verify` | Independent tests | `d40caaf` | Tests written for I2 to I7 and I10, never compiled. No runner and no result on the base yet |

### Progress since `188333b`

- **Worker 3 is ready to merge** at `0901bc9`. The lead has read the whole diff and found no defect. The worker reports 1,098 isolation, 2,048 core and 457 editor checks passed, not yet repeated by the lead. Before the merge: the independent tests, and the operator's decision on the pacing.
  - I20 was only read, not tested. The calls that report disk changes from `LclMain` and `LclGit` are compiled and read, not tested.
  - Item 6 below is done on the branch, also for *Discard*. Item 7 stays open: no bound is provably safe, because a lost reply looks like a slow one.
- **Worker 4 has fixed I1 and I8** at `8c79619`. The lead has read the whole diff and found no defect in it. The worker reports 0 of 24 rounds broken with real Pyright, 24 before, and 1,098 isolation, 2,152 core, 535 editor and 190 Python checks passed. Before the merge: the independent tests, and the operator's decision on the limit of 2,000 references and the 60 s.
  - **Merge with worker 1:** `FailPending` must skip requests that were `Waiting` when it began, collected before its loop. They were never sent, and the loop sends the next one while it runs.
  - **Merge with worker 2:** `if Relaunched then Exit;` stays the first statement of `HandleExit`.
  - Open: a list that is cut because of many unsaved deletions can still come without a note (1,829 of 1,892). Without the index clangd searches only open files, and nothing says so. No clangd before 13.0.1 was tried.
- **Worker 2 has fixed I5, I6, I7, I16, I17 and I18** on `m83a-w2-lifecycle`. The lead has read the whole diff and corrected one thing: `Poll` read the client after its exit callback, which may free it. 1,098 isolation checks pass with that. Core (2,048) and editor tests (457) passed for the worker just before the last changes. The IDE target was not built. Before the merge: the independent tests, and the operator's decision on the stall and shutdown times.
  - Item 3 below was a real defect: a server that always stalls restarted 16 times in 40 s of scaled time. Now it stops after 4 starts.
  - Item 4: no server that the product starts by itself is such a launcher. A path typed by the user can be one. It goes on working if the launcher ends with exit code 0, and counts as crashed otherwise.
  - Item 5: checked by reading and with threads stuck for 9 s. The log lock was the one thing freed too early, now fixed.
  - Remaining: a server that ends with code 0, or closes its input, while another process holds the pipes is noticed only as a stall. Crashes 60 s or more apart still restart without end, as before.
- **Worker 1 has fixed I2, I3, I4 and I10** on `m83a-w1-framing`. The lead has read the whole diff and found no defect. Before the merge: the independent tests, and the operator's decision on the message limits.
  - The memory estimate is 1.02 to 1.88 times the real heap, 0.93 for a few strings full of `\u` escapes. Of 512 MiB, the outline of a Python file with 20,000 functions takes 51% and 20,000 references take 13%. The 512 MiB were always reached before the 64 MiB of text.
  - Open: `Content-Length: x` still loses a message without ending requests, because `IsolationTests.lpr:397` wants the request behind it to survive.
- **Worker 5 has finished the independent tests** at `11f6abf`, without reading a fix. On the unchanged base, twice in full: all 124 checks for open findings fail, all 191 guards pass. I1 to I19 have a failing test there, I20 has only a guard. The record is `tests/lazarus/TransportTests.base.txt`. Its time and memory limits are the worker's own. It now reviews the combined branches and tries to break them.

**Trial of all four together.** The local branch `m83a-integration`, worktree `lead-integration`, holds the four branches merged one at a time, in the order 1, 3, 4, 2. It is not on `m8-wip`, because the values are not approved. After each merge 1,098 isolation checks passed. With all four 2,152 core checks pass. The workers' own tests ran again on the merged source where branches meet: lost replies with the real `DropOwed` (workers 1 and 3), abandoned searches with the real `FailPending` (worker 4), 0 of 24 rounds broken with real Pyright. The lead added there that `FailPending` leaves out searches that were never sent. The IDE builds, and 535 editor checks with toolchains pass. The independent tests are merged there too, tip `4e5c3d3`. The Python suite passes there with 190 checks.

**Independent tests on the combination.** In the first run 12 checks failed. Worker 5 checked each one: the tests were wrong, not the product. The corrected tests still fail on the base and pass on the combination. I14 now reaches its moment and is confirmed.

**Attack on the combination** (`TransportAttack.pas`). Three defects were found, and the lead fixed them on the trial branch, tip `0e9232b`:

- **P2, older than M8.3a:** the caller of a request got its number through a 16-bit pointer. From request 65,536 on one connection its command would stay busy, and Esc would do nothing.
- **P3, new with these fixes:** a message without an owner before the answer to `initialize` ended a healthy server.
- **P3, not reachable in the product:** a reused client gave up at once after an earlier shutdown had timed out.

**Regressions on `0e9232b`,** all with exit code 0 and without a failure:

| Suite | Result |
|---|---|
| Isolation, core with toolchains, Spiderweb core | 1,098, 2,152 and 1,724 checks |
| Editor with toolchains, `--documents` | 535 and 94 |
| `--spider-host`, `--spider-python`, `test-spider-debug` | 170, 13, exit 0 |
| `test-python`, `test-recovery`, `test-diagnostics`, `test-ide-views` | 190, exit 0, exit 0, 39 |
| Independent transport tests, 31 | 139 checks for defects, 279 guards |

Not run: the comparison of the IDE with M7 (startup, memory, edit time) and any other performance measurement. They need the operator's agreement.

**Open after the attack:**

- **Suspected, P2:** Pyright has one thread and may read nothing while it computes. If it computes for 120 s while an edit over 4 KB waits, a working server would be ended. To weigh before the stall limit is approved.
- **I18, partly fixed:** if a server ends with code 0 while its child holds the pipes, small requests stay open without a message. Only a large edit starts the recovery.
- **I2:** a reply with an ID that was never given out, or a malformed one with the ID 0, still ends nothing. A lost reply also ends requests that are still queued.
- **I13:** files written by external tools, builds or CMake, and closed files that nothing watches, are not counted.
- **I8:** if a new clangd fails once at its start, the note about missing references appears from about 285 uses on (suspected).
- **I11 and I3:** see workers 3 and 1 above.

## Findings from this stage

Reported by the workers. The lead has not checked them.

- **I1** · Reproduced through the real `TPyright` class: 24 of 24 rounds broke references. Only `textDocument/references` and `workspace/executeCommand` are affected. The only trigger found is a `$/cancelRequest` that is read before the request starts. A cancel never stops a running search, so leaving it out loses nothing.
- **I8** · A result was cut whenever the total plus the uses in the asked file reached the limit, in all 24 runs. **Being near the limit is not a sufficient test:** 849 of 1,802 uses came back at a limit of 1,000.
- **I4** · The worst case is 102 times the text (`{"":0}`), not 56.

## Proposed values

None is approved or measured in the IDE. Also proposed: the note about missing clangd references appears from 5% below the limit.

| Value | Proposal |
|---|---|
| Text of one message | 64 MiB (now 256) |
| Estimated memory of one message, and of waiting messages | 512 MiB, 64 MiB |
| Body with unknown owner while graph replies are owed | 8 MiB |
| Stalled server: report, then end the connection | 10 s, 120 s |
| Shutdown | `Stop`: its timeout + 5 s. IDE exit: 5 s for all servers |
| clangd references | 2,000, with a fallback for versions without the option |
| Pauses per graph reply | At most 32 while it is stored (about 0.5 s), 8 while it is dropped (about 0.13 s) |
| Pyright references | One at a time, the next waits up to 60 s |

## Ownership

Three workers need `LspClient.pas` and `LspSession.pas`. Each routine has one owner, so that the branches can be merged.

| Worker | Whole files | Routines in shared files |
|---|---|---|
| 1 | `LspFrames` | Client: inbox constants and fields, `Post`, `Deliver`, `Load`, `TClientFramer`, `DispatchMessage`, `FailPending` |
| 2 | `LspLifecycle`, `LspOutbox` | Client: `TWriterThread`, `Launch`, `BeginIO`, `BeginClose`, `ShutdownReply`, `ReadyToFree`, `Stop`, `Destroy`, `CloseHandles`, `Send`, `Congested`, `OutboxIdle`, `ReaderDone`. Session: start, exit, status, `Stalled`, `NotReadyReason` |
| 3 | `SpiderBroker`, `LspDocuments` | Client: `TReaderThread.Execute`, lane and owed-reply routines, `SideRequest`, `SideCancel`, `PreemptSide`, `Unpend`. Session: document events, `FlushAll` calls. IDE: one-line calls that report disk changes |
| 4 | `PyrightSupport`, `ClangdSupport`, `LclLanguage` | Client: `Cancel`, `Request`. Session: `Cancel`, `References`, `ReferencesResult`, `SideAllowed`, `ReferencesNote` |
| 5 | `tests/lazarus/Transport*.pas`, `TransportTests.lpr`, `ReferenceTests.pas` | None |

**Nobody edits** `IsolationBench.lpr`, `measure-isolation.ps1`, `IsolationTests.lpr` or `IsolationPeer.pas`. They belong to the team that repairs the evidence.

## To check when merging

1. **Workers 1 and 3, `fOwed`: settled on 2026-12-24.** It is a `TDictionary<Integer, Boolean>`, True once the server was told to stop. I19 needs that flag to change together with the membership. Worker 1 needed only the highest owed ID, which `LastOwed` returns under the lock (0 if nothing is owed). `OwedIds` returns an ascending copy. Both are on `m8-wip` without a change of behaviour, and workers 1 and 3 merge them first. Still to check: `DropOwed` must also end requests whose lane entry still waits. Worker 3 added two properties to `LspFrames.pas`, worker 1's file.
2. **Workers 1 and 4:** in the draft, an abandoned Pyright search stays in `fPending` until its late answer. This also holds back the graph. `FailPending` must end it like any other request.
3. **Worker 2, restarts:** worker 5 pointed out that 60 s of readiness refills the restart budget while a stall takes 120 s to end. Worker 2 reports that stalled time does not count. **Test that a server which always stalls does not restart forever.**
4. **Worker 2, launchers:** a launcher that exits while its child goes on serving over the same pipes now counts as a dead server. Decide whether that is acceptable.
5. **Worker 2, shutdown:** a thread that outlasts the limit is leaked on purpose. Check that nothing it uses is freed.

6. **Worker 3, missing call:** `TGitWorker.Done` in `LclGit.pas` should also call `LspFilesChanged`. Nobody owns that file yet. Files changed outside that the IDE does not watch remain a gap.
7. **Worker 3, a reply that never comes:** four such graph requests still hold that server until its connection ends.

## Next steps

1. Continue workers 1 to 4 in their worktrees, from their notes. Worker 1 first has to compile.
2. Worker 5 finishes the tests **without reading the fixes**, and records that they fail on `9dd8b2f`.
3. The lead reviews and merges one branch at a time, and runs the new tests and the isolation tests after each merge.
4. Worker 5 reviews the merged result and tries to break it.
5. Run the [regressions](M8_3A_HANDOFF.md#regressions-on-900b7bb), with editor tests on the hidden desktop. Push each verified checkpoint to `origin/m8-wip`.
6. **Ask the operator before measuring performance.** I9 changes the pacing, so typing must be measured again.
7. Resolve or record every remaining P2 and P3 finding here.

## Practical notes

- `third_party\lazarus\sdk`, `third_party\toolchains` and `third_party\out\python-tools-*` in the worktrees are **junctions to shared folders**. Never delete a worktree or its `third_party` recursively. Remove the junctions first with `cmd /c rmdir`.
- The review's probes and raw results are in `third_party\out\m83a-review` of the `m8-wip` worktree. Drafts of the workers are in `third_party\out\remediation-scratch` of each worktree. Git ignores both, so they exist only on this machine.
- Build: `scripts\build-lazarus.ps1 -Target Isolation`, about 75 s, no window.
- The other team works on `m8-parallel-dev`. Do not merge or cherry-pick it. It also changes `EditorTests.lpr`, `SpiderTests.pas` and `SpiderGraph.pas`.
