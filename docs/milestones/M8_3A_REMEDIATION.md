# M8.3a · Remediation, Phase 1

Fixes for the shared transport and the editor, from the [independent review](M8_3A_INDEPENDENT_REVIEW.md). Authorized by the operator on 2026-12-24, with the [decisions](M8_ARCHITECTURE.md#m83a-operator-decisions--2026-12-24) recorded in the architecture.

## Status · 2026-12-24 · merged into `m8-wip`, values approved provisionally

**The isolation gate is closed.** The operator approved the [values](#values) with [conditions](M8_ARCHITECTURE.md#m83a-operator-decisions--2026-12-24). The fixes are on `m8-wip` with `a6b9637`. The verified commits of `m8-parallel-dev` followed in two steps, `c52cd04` (product fixes) and `1ece6a7` (tests and matrix). [Phase 2](#phase-2) has the work in progress.

The table shows where the workers stood when they first paused. [Progress](#progress-since-188333b) has what followed.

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
  - The memory estimate is 1.02 to 1.88 times the real heap, 0.93 for a few strings full of `\u` escapes. (Corrected on 2026-12-25: other shapes went down to 0.89. See the [last section](#corrections-after-the-audits-of-2026-12-25).) Of 512 MiB, the outline of a Python file with 20,000 functions takes 51% and 20,000 references take 13%. The 512 MiB were always reached before the 64 MiB of text.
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
- **I13:** files written by external tools, builds or CMake, and closed files that nothing watches, are not counted. *Fixed later, [see below](#files-that-other-programs-change-i13).*
- **I8:** if a new clangd fails once at its start, the note about missing references appears from about 285 uses on (suspected).
- **I11 and I3:** see workers 3 and 1 above.

## Findings from this stage

Reported by the workers. The lead has not checked them.

- **I1** · Reproduced through the real `TPyright` class: 24 of 24 rounds broke references. Only `textDocument/references` and `workspace/executeCommand` are affected. The only trigger found is a `$/cancelRequest` that is read before the request starts. A cancel never stops a running search, so leaving it out loses nothing.
- **I8** · A result was cut whenever the total plus the uses in the asked file reached the limit, in all 24 runs. **Being near the limit is not a sufficient test:** 849 of 1,802 uses came back at a limit of 1,000.
- **I4** · The worst case is 102 times the text (`{"":0}`), not 56.

## Values

Approved provisionally on 2026-12-24, subject to conditions and performance qualification.

None is measured in the IDE yet. Also approved: the note about missing clangd references appears from 5% below the limit.

| Value | Limit |
|---|---|
| Text of one message | 64 MiB (256 before) |
| Estimated memory of one message, and of waiting messages | 512 MiB, 64 MiB |
| Body with unknown owner while graph replies are owed | 8 MiB |
| Stalled server: report, then end the connection | 10 s, 120 s |
| Shutdown | `Stop`: its timeout + 5 s. IDE exit: 5 s for all servers |
| clangd references | 2,000, with a fallback for versions without the option |
| Pauses per graph reply | At most 32 while it is stored (about 0.5 s), 8 while it is dropped (about 0.13 s) |
| Pyright references | One at a time, the next waits up to 60 s |
| Graph and Pyright, **new, not approved yet** | Waits for diagnostics up to 3 s after an edit, and 400 ms after every answer |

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

## Phase 2

The parallel team stopped at its usage limit. Its eight commits (`f607930`) were complete and pushed, and are merged unchanged. Its unfinished harness was never committed. It stays untouched in `C:\Users\jazco\Projects\Lapis-CPP-parallel`, a copy with checksums is in `C:\Users\jazco\.codex\worktrees\m83a-remediation\parallel-dev-snapshot-20261224`, and commit `cfbc184` holds it unmodified.

| Branch | Worktree | Work |
|---|---|---|
| `m83a-harness` | `w3-broker` | Finish the harness: findings M1 to M8 and M11, memory, tick steps. **Merged** with `cf8355f` |
| `m83a-safeguards` | `w2-lifecycle` | The operator's conditions on the values. **Merged** with `3bd0d86` |
| `m83a-methods` | `w1-framing` | Harness only: candidate search, short requests, size check for clangd callers. **Merged** with `0ba02f0` |

`WIP-NOTES.md` in each worktree has the current state. The lead reviews and merges one branch at a time, then measures alone on an idle machine, then has the result reviewed independently.

**Safeguards.** All regressions pass on `3bd0d86`: isolation 1,431, core 2,221, Spiderweb core 1,793, editor 569, documents 94, Spiderweb host 179 and Python 13, Python 190, IDE views 39, transport 154 must and 349 keep. Recovery, diagnostics and Spiderweb debugger exit with 0.

| Condition | State | Tests |
|---|---|---|
| Restart | The clock resets on input taken or output received. It stands still while the server or a child works: 5% of a processor, or over 4 KB of file traffic per poll. Such a server is shown as busy, with the way to restart it | `busy`, language guards |
| Reply without a known owner | Every editor command ends with a visible error, once, and works again. Completion and signature help used to hide the error | `large` (signature help not tested) |
| Shutdown | With stuck servers, cancel took 0 ms (limit 100) and closing the graph at most 32 ms (limit 250) | `leave`, editor tests |
| 2,000 references | The warning is the first row of the results. A last row says when only open files were searched | Language guards |
| Python references held back | Esc closes at once, the message names the 60 s, the next search starts by itself, a new command replaces a waiting search | `held`, language guards |

Accepted consequences and gaps: a server that works or sends forever without reading is never restarted automatically. A server that exits with 0 while a child holds its pipes leaves a request in flight hanging until the next message or Esc. With the index on, the list does not say whether indexing is still running.

### Development round of 2026-12-24

**Results list (merged with `bf7fbcf`).** Windows' list box copied all its texts again and again while it grew: 99 of about 113 s for 61,847 rows with long paths. The lookup of file names took 13.5 s more. The list now makes the text of a row when the row is shown (`LclResultList.pas`). Showing 61,847 rows takes 0.19 s and 121,642 rows 0.38 s of processor time, measured by the worker beside other work, so no evidence for the gate. No row is cut. Rows of files that are not open show the line that is on the disk when they appear. One slow file can still block the window.

All regressions pass on `bf7fbcf`: isolation 1,431, core 2,221, Spiderweb core 1,793, editor 620, documents 94, Spiderweb host 179 and Python 13, Python 190, IDE views 39, transport 154 must and 349 keep. Recovery, diagnostics and Spiderweb debugger exit with 0.

**Memory of large replies (merged with `7f5a140`).** A references reply no longer builds a JSON tree. `LspLocations.pas` reads it straight from its text on the reader thread, and anything unusual still goes to the JSON parser. Large texts are kept outside the heap and go back to Windows at once. One diagnostic run each, no evidence for the gate:

| Accepted reply | Peak growth before | After | Kept before | Kept after |
|---|---|---|---|---|
| 8 MiB | 203 MiB | 11 | 202 | 4 |
| 32 MiB, long paths | 235 MiB | 35 | 233 | 4 |
| 63 MiB, long paths | 462 MiB | 67 | 455 | 6 |

Definitions, symbols and other replies still use a tree. The limit of 512 MiB is unchanged and still estimates a tree. So 32 MiB of short references are refused although they would now fit.

**Slow graph ticks (merged with `bdc37c4`).** The tick of 12.77 ms waited for the lane's lock. The lane, the meter and the decoder's queue now work without locks, and a tick that finds nothing new takes nothing from the heap. A new test stops a worker inside the lane, and the tick no longer waits for it. The other slow tick (13.26 ms) probably waited for the lock of the heap. **That is not proven.** Diagnostic run: 312,339 ticks, longest 1.11 ms.

**Pyright diagnostics (merged with `bdc37c4`).** Pyright waits 250 ms after a definition, a symbol list, a code action or an edit before it analyses. Each new one starts the wait again. For Pyright only, the graph now waits after an edit until the open files have diagnostics, at most 3 s (`DiagnosticsMs`), and 400 ms after every answer (`RestMs`). That leaves about 2.5 requests a second instead of 4. In the diagnostic run diagnostics came after all 24 edits, the slowest after 2.1 s. **Both values are new and provisional.**

**Transport defects (merged with `84888d0`).**

| Defect | Now |
|---|---|
| A server exits with 0 while a child holds its pipes | Waiting requests end with an error, and the session restarts |
| A reply was lost and its owner is not clear | Only requests that were really sent can end. If several are possible, the client waits until the server has been quiet for 1 s |
| A length that cannot be read | Its request ends with an error instead of waiting for ever |
| A request that is never answered | Ends after the server was silent for 120 s in sum. Work turns this clock back as fast as rest advances it |
| A server that writes without a pause | Held the UI thread for up to 20.5 s. Messages now come in turns, [see below](#transport-merged). This was also the hang at the end of the program |
| The note about missing references | Uses the real limit of the running clangd, and says when the index is still being built |
| A wrongly encoded path, or a number out of range, in a reply | Raised an exception, and the command got no answer. The path is now taken literally, and a place with such a number is left out (`eead26c`) |

The delivery of up to 1,024 waiting messages in one go was corrected [on 2026-12-25](#transport-merged).

**What the servers really report (merged with `759c98e`).** Tests with hand-written truth for C, C++ and Python are described in [their own page](M8_3A_SEMANTICS.md). No false edge passed the new check. It confirms that a place names a symbol, never that it calls it.

**Hangs of the editor tests.** Two full runs stopped without a failed check. Both causes were in the tests: the answer to the rename dialog could come before the dialog, and an ended run left copies of unsaved files, so that the next one asked whether to restore them.

**A correction.** The check that `devcpp.exe` contains no graph broker used a tool that is not installed here, so for some builds it always said 0. `test-all.sh` now searches the file itself, with a class that must be found as control.

| Regressions on `eead26c`, all branches merged | Result |
|---|---|
| Isolation / core / Spiderweb core | 1,618 / 2,222 / 1,793 checks passed |
| Editor / documents / Spiderweb host and Python / language guards | 620 / 94 / 179 and 13 / 35 passed |
| Python / IDE views / locations | 190 / 39 / 159 passed |
| Recovery, diagnostics, Spiderweb debugger | exit 0 |
| Transport | 184 must and 378 keep passed, **1 keep failed** |

The failed check was a fault of the test: clangd had given all uses before it said that its index was complete, and the note said so correctly. The test now waits for that. After that the whole transport suite passed with 184 must and 379 keep, and so did three repeats of its tests that depend on timing (`clangd`, `notes`, `wild`, `flood`, `i5`). Only that test changed in between.

**Results of the methods work.** Functional only, nothing was measured. `tests/lazarus/test-methods.ps1` passes 507 checks in the lead's run.

- **Size check:** complete references are no usable check, because their reply is large for exactly the hubs it should catch. Counting the name in the text first is cheaper: at 200 hits or a predicted 100 KB nothing is sent. Calls that a macro hides from the text still cause a references reply of up to about 400 KB. **Whether a text count may also refuse a request needs the operator's ruling.** The present one covers choosing files.
- **Pyright postpones all diagnostics while requests keep arriving.** None came during 4 s of steady definitions. In one probe gaps of 200 ms starved them and 250 ms did not, and 250 ms is the broker's present pace. The harness must measure diagnostic latency under sustained requests.
- **Candidate search** finds aliases, and misses re-exports under another name and names built at run time. clangd refuses files that are not open, so candidate files help Python only.
- **Discovery on 1,000 Python files:** 108 requests, 15 of 25 callers agreed. Module-level and class-level calls are missed. All gaps are recorded.
- For M8.3b, not now: do not cancel short Pyright requests, keep a pause of about 400 ms for Pyright, and declare hierarchical symbols and work progress to the servers.

**Harness.** 1,431 isolation checks, the harness's own tests (26 + 6 + 14) and the trace comparison (137 identical lines) pass on `cf8355f`. Rules fixed before measuring: a diagnostic that does not come within 10 s is a failure, not a discard. Its 10% allowance is taken without the 400 ms that the editor waits before it sends an edit.

**Campaign**, started on 2026-12-24 at `cf8355f`. `third_party/out/m83/campaign.sh [first step]` runs every step alone, one after another, about 13 hours. Progress is in `campaign-progress.txt`, logs in `campaign-logs`, raw data in `campaign`. Resume it with the number of the step that was cut off, after moving that step's files away. **Run nothing else on the machine meanwhile.** Seen in smoke runs, to be confirmed: the rename dialog took more than 50 ms in both builds.

**Stopped after step 4 on 2026-12-24** to explain two results first. Only the first process of step 5 had begun, so its files are incomplete and do not count.

- **Memory (steps 1 and 2).** The largest accepted reply, 63 MiB with long paths, made the editor grow by 669 MiB, and by 677 MiB with two graph replies stored. The estimate for that message is 445 MiB. The estimate itself is right: measured alone, the parsed tree takes 12 to 13% less than estimated (8 and 32 MiB, short and long paths). The rest is the text, the locations and the rows of the results list. So the bound of 512 MiB holds for the parsed message, **not for the whole program**. About 573 MiB stay allocated while the list is shown. clangd is asked for at most 2,000 references, so only a faulty server sends such a reply.
- **The report rejects the memory runs**: 5 of 10 had 20.8 to 28.0 ms without a sample, more than the 20 allowed. The rule is unchanged. In those five the peak that Windows records agrees with the sampled one within 0.1 MiB.
- **Slow list.** 61,847 rows with paths of over 420 characters took about 100 s to show and 121,642 rows over 400 s. 68,998 short rows took seconds. Explained and fixed, see the development round.
- **Tick steps (step 4).** One of 651,491 ticks took 15.10 ms, over the limit of 8, in `2m-nested-two-roots`. It used about 0.05 ms of processor time, so the UI thread was waiting. **It did not come back** in four more runs of that scenario (152,632 ticks, longest 1.59 ms, `third_party/out/m83/tick-diagnosis`). There the lane's lock took at most 0.64 ms and handing over a result at most 0.84 ms, and the step touches no disk. In the same runs a control timer without any graph work was held up for 16.04 ms. That points to Windows and not to the product, but it does not prove what held up the first tick. The product and the limit are unchanged: a run with a tick over 8 ms stays rejected and is reported.

**Second start** on 2026-12-24 from step 1, folders `campaign2` and `campaign2-logs`, progress in `campaign2-progress.txt`. The product is the same. Only the build for the tick steps changed: it now times the lock and the handing over as well. The first folder is kept.

**Suspended on 2026-12-24 at 19:35 on the operator's order.** Development comes first, the 13 hours later. Product and harness were those of `a72bc5b`.

| Step | State |
|---|---|
| 1 memory | Done, 10 cases |
| 2 memory report | **Rejected**: two cases had 27.3 and 20.8 ms without a sample. All peaks are within 5% of the first start for accepted replies (686, 678, 358, 350, 231 and 223 MiB) |
| 3 build for tick steps | Done |
| 4 tick steps | Done. **Two of 626,592 ticks took over 8 ms** (13.26 and 12.77) |
| 5 `peer-1` | **Interrupted.** M7 was complete, the candidate was not. Moved to `campaign2-interrupted-step5`, does not count |
| 6 to 44 | Not run |

**The slow ticks are a defect to fix, not noise.** One of the two waited 12.72 ms in the call that reads the lane under its lock (`TGraphLane.Poll`). The other waited 13.2 ms elsewhere in `Collect`, neither at that lock nor in the hand-over. Both used less than 0.1 ms of processor time. The paired work of equal size never took more than 4.34 ms. The remark above that it points to Windows was wrong.

**This campaign is superseded.** The code has changed since, so the qualification begins again at step 1, see the [handoff](M8_3A_QUALIFICATION.md). Its files are kept as they are.

**Restart of this campaign**, only with product and harness exactly as in `a72bc5b`: check out that commit, run `measure-isolation.ps1 -Build` with `-OutputDir third_party/out/m83/campaign2`, then `bash third_party/out/m83/campaign2.sh 5`. With any later product or harness, use a new folder and begin at step 1. Results of different builds are never put together.

**Checks on the merged branch.** One random transport test (seed 5) failed once, and again in 1 of 9 repeats. It was a race in the test: it read the number of owed replies at once, although a cancelled request stays owed until its late reply arrives. It now waits up to 3 s for the same conditions, and 12 of 12 repeats pass under load.

| Suite on `342edde` | Result |
|---|---|
| Isolation / core / Spiderweb core | 1,431 / 2,221 / 1,793 checks passed |
| Editor / documents / Spiderweb host / Spiderweb Python | 535 / 94 / 179 / 13 passed |
| Python, recovery, diagnostics, Spiderweb debugger | exit 0 |
| IDE views | 39 passed |
| Transport | 139 must and 279 keep passed |
| Breakpoint model, offline widgets | 30 passed. 457 + 36 + 179 passed |
| Fixture and matrix generators | 2 + 3 tests passed |

The IDE builds, and `devcpp.exe` contains no graph broker (0 names, 3 for a control class). The only language-server method that `Source` gained since `9dd8b2f` is `workspace/executeCommand`, in a list of methods that Pyright must not have cancelled.

## Files that other programs change (I13)

Added on 2026-12-24 on the operator's order. Before, neither server heard of a file that Git, a build or another editor had changed. Pyright kept the old text of closed files, and clangd that of headers until the next edit or save.

**How it works.** Each server session has one thread that waits for Windows to report changes below its root ([LspFileWatch.pas](../../Source/Lazarus/LspFileWatch.pas)). Nothing polls or walks through the project. The UI thread takes finished reports in the timer that already checks the open files once a second.

| | |
|---|---|
| **Which files** | Python files and the two configuration files for Pyright, C and C++ files for clangd. Not `.git` and other folders with a dot, `__pycache__`, `node_modules`, `CMakeFiles` and virtual environments |
| **When** | After 500 ms without a change, at the latest 3 s after the first one |
| **How much** | At most 200 names. More, or a report that Windows lost, becomes one message that anything may have changed. It may wait 12 s |
| **What counts** | What is there at the end. A replaced file has changed, one that came and went is nothing. The editor's own saves are not told again |
| **Pyright gets** | One `workspace/didChangeWatchedFiles` per report |
| **clangd gets** | One `textDocument/didSave` of an open file, because it ignores the other message. Only when a header changed. It then looks at the headers of all open files |
| **Graph results** | Outdated as soon as Windows reports the first change. The revisions that rename checks are not touched |

**What Pyright ignores.** It drops the message for most new folders. If its configuration names the folders to include, it also drops those for files outside them, even deleted ones. Tried with the real server: an open file reported as new makes it look at everything, and the configuration file reported as changed makes it notice files that came or went. Both are used where needed.

**Tests:** `tests/lazarus/test-file-watch.ps1`, 59 checks with the real clangd and Pyright, part of `test-all.sh`. Limits are in the [handoff](M8_3A_QUALIFICATION.md#known-limits).

| Check on `26bfcc2` | Result |
|---|---|
| `test-all.sh` | `ALL PASSED`: isolation 1,615, core 2,222 and 1,793, editor 620, documents 94, Spiderweb 179 and 13, language guards 35, Python 190, IDE views 39, locations 159, transport 184 must and 379 keep |
| File watch | 59 passed, four times |
| Traffic compared with M7 | Identical, 137 lines. The harness never asks for changed files |
| Real program on a hidden desktop, a Python module and a header changed from outside | One message to each server 1.5 s later, and both corrected their diagnostics within 0.1 s |
| Gate | 0 graph names in `devcpp.exe`, 3 for the control |

The number of isolation checks varies between 1,615 and 1,618, because one test checks in a loop that ends by time. The Delphi view of the three shared units is unchanged. The cost of the watching was not measured.

## Practical notes

- `third_party\lazarus\sdk`, `third_party\toolchains` and `third_party\out\python-tools-*` in the worktrees are **junctions to shared folders**. Never delete a worktree or its `third_party` recursively. Remove the junctions first with `cmd /c rmdir`.
- The review's probes and raw results are in `third_party\out\m83a-review` of the `m8-wip` worktree. Drafts of the workers are in `third_party\out\remediation-scratch` of each worktree. Git ignores both, so they exist only on this machine.
- Build: `scripts\build-lazarus.ps1 -Target Isolation`, about 75 s, no window.
- The other team works on `m8-parallel-dev`. Do not merge or cherry-pick it. It also changes `EditorTests.lpr`, `SpiderTests.pas` and `SpiderGraph.pas`.

## Corrections after the audits of 2026-12-25

Each audit was made by a reviewer who had not written the code. The lead checked the main findings in the source and read each source change before its merge.

### Concurrency, merged

- **The UI thread could wait for the reader.** Both used one lock for the notes about graph requests. If Windows suspended the reader inside it, a keystroke or a request waited, also without any graph. Now there is no lock: a fixed table of 64 requests per server, changed by atomic operations. If a server answers none of them, further graph requests are refused and reported until an answer comes or it restarts.
- **A failed allocation in graph work** ended the graph decoder for good, or restarted the editor's connection. Now it costs that one graph request.
- Tests: `SideLaneTests.pas`. They fail on the old source, or on a copy of it with the test hooks added.

### Memory, merged

- **A damaged message could end the IDE.** A line break inside a string, in a message that ends too early, hid any depth from the guard. 100 KB were enough. Such a message is now refused with one error, and the connection goes on. A complete message with such a break and other text behind it is refused too.
- **The estimate was too low** for some lists, down to 0.89 of the real heap. Now it is 1.01 to 1.94 times the real heap in all measured shapes, and up to 2.9 times for strings full of `\u` escapes. The limit of 512 MiB is the same, so about 2% fewer references fit.
- The direct reader took the ID 7.5 for 7. Now it declines it, like the tree parser.
- Tests: `FrameGuardTests.pas`, called by `LocationTests`.

On the merged source 1,615 isolation, 2,117 core, 1,793 Spiderweb and 83 location checks pass, and the IDE builds. The number of isolation checks differs by a few from run to run, and the reason has not been looked into.

### Transport, merged

- **Input and painting get their turn.** One window message used to deliver everything that waited, up to 1,024 messages. Now the window looks for input and painting after about 12 ms, at most about 50 ms, unless one callback takes longer. While they always wait, delivery gets about half of the time. All servers share these turns, and the order of the messages stays.
- **The message loop always comes to its end.** A server that never stops, whose messages cause slow painting, kept `ProcessMessages`, `ShowModal` and the end of the program waiting for 11 to 15 s in the test. Now each returns within about 0.3 s, by a longer rest every 100 ms.
- **The thread that reads graph replies runs at normal priority.** It ran below, to protect typing. Programs that used every processor then kept it from running, and requests ended after 5 s although their replies had arrived: 10 of 16 replies of 8 MiB with 32 busy processes, now none. Whether typing suffers is still to be measured. The architecture asks for low-priority workers, so the operator should confirm this exception.
- **The price:** if painting always waits, the reply behind 900 messages takes 379 ms instead of 188 ms on an idle machine, and about 1,360 instead of 1,070 ms on a busy one. Before, the window was painted once in that time. Without painting it is 198 instead of 187 ms, and 650 instead of 1,050 ms on a busy machine. These are diagnostic values.
- Diagnostics with a version out of range are ignored.
- Tests: `TransportTurns.pas` and `siderank` in `SideLaneTests.pas`, both in `TransportTests`.

### File monitoring, merged

- **Pyright's configuration** is noticed also above the project, and in files that it `extends`. It no longer makes Python start again and again: at most once in 10 s, and only when nothing cheaper works.
- **Folders without sources** no longer count as changes. A lost notice, a refused watch, a replaced project folder and a server that is ready too early are handled.
- **A broken file could end the IDE.** The JSON parser went down one level for each bracket, without a limit. About 14,000 in `pyrightconfig.json`, or a million in a file of CMake, vcpkg, the compile commands, the project settings or the external tools, were enough. Every reader of JSON text now refuses more than 512 levels.
- Tests: `FileWatchTests`, 387 checks.
- **Its cost has not been measured.** The measurement exists, but has not been run.

### Semantics, merged

The check for edges is stricter, in the test harness only, see [its page](M8_3A_SEMANTICS.md). Another reviewer then wrote C, C++ and Python projects before reading it. No false edge was accepted, and no use was taken for a call. Of 63 true edges in Python only 25 were accepted. One missing call was not mentioned. Since then every such call gets a stated gap at its place.

### Known limits found by the audits

- If Windows gives neither a timer nor a thread, messages are delivered without breaks, as before. With the timer alone, nothing is delivered while painting never stops.
- Changes behind a junction or link inside the project are not seen. File systems that send no notifications are not watched, and nothing says so. Network folders were not tested.
- A changed configuration above the project, or one named by `extends`, is noticed within about 6 s. If the project folder is missing, or while a program keeps writing matching files, the graph waits. If a file system refuses the watch, the graph waits 10 to 15 s when a project opens.
- After an external change, corrected diagnostics get no priority of 3 s over the graph, because only missing diagnostics count.
- While Lapis++ looks into a new folder or reads Pyright's configuration, Windows can briefly refuse another program that renames or deletes that folder, or replaces that file in one step.
- A very large number of changes at once, also in folders such as `.git`, makes the servers look at everything again.

- If Windows has no memory left even for small blocks, the program can end without a message. Raising an exception needs memory in FPC 3.2.2, and that fails again without end. Large replies that do not fit are normally refused with an error.
- The limits of 512 MiB for one message and 64 MiB for waiting messages do not bound the whole program. A message no longer counts once its callback runs, and an empty queue admits one message of any allowed size. So one tree in use and one waiting can exist together, plus their text.
- The UI thread can still wait briefly for the lock of the outbox or inbox if Windows suspends the reader or writer inside it. The lock is never held during a write to the pipe.
- At exit, an unfinished launch can raise an exception that its own thread catches. With logging on, the lock of the log can be freed under a launch that is still running.
