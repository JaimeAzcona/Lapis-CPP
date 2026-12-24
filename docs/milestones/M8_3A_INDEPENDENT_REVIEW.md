# M8.3a · Independent review

Review of the isolation gate, 2026-12-24. [M8_3A_REVIEW.md](M8_3A_REVIEW.md) is the author's preparation. This page is the verdict on it. No product code was changed, and nothing here is an approved decision.

## 1. Verdict

**NO-GO. The gate stays closed, no production graph requests, and M8.3b does not start.**

| Part | Verdict |
|---|---|
| Shared transport | **Accept with changes.** No P0 and no wrong, duplicated or misrouted reply was found. Twelve P2 findings remain. Those marked "today" affect the editor without Spiderweb |
| Isolation evidence | **Not accepted as proof for the live servers.** The failing rows stand. Most passing live rows did not measure a graph reply in progress. The rows against the test peer are valid |
| Architecture | **Not accepted as it stands, and no alternative is qualified.** Recommended for experimental qualification: forward discovery in small units, plus clangd callers limited by reply size |
| Conservative fallback | **Not recommended as the target.** It is acceptable only as an interim stop position |

Three results decide this:

1. **Pyright can lose Find References until it is restarted.** Cancelling one references request before it starts is enough. Graph preemption would send such cancels routinely (I1).
2. **clangd holds one output lock while it formats, writes and frees a large reply.** Editor replies wait behind it. The client cannot prevent this by scheduling, only by keeping replies small (A1).
3. **Pyright's file-based cancellation switches off all Python diagnostics** in the pinned package (A2).

### Findings by severity

| | P0 | P1 | P2 | P3 |
|---|---:|---:|---:|---:|
| Implementation (I) | 0 | 1 | 12 | 7 |
| Architecture and providers (A) | 0 | 2 | 10 | 1 |
| Measurement and evidence (M) | 0 | 3 | 7 | 2 |
| **Total** | **0** | **6** | **29** | **10** |

- **P1** blocks the gate. **P2** must be fixed or explicitly accepted before the phase named in section 8. **P3** can wait.
- The three P1 findings on measurement concern the evidence, not product behaviour.

## 2. What was reviewed, and how

| Target | Commit |
|---|---|
| M8.2 baseline | `2a4075a` |
| Implementation | `900b7bb` |
| Verification | `50d9697` |
| Review preparation | `e5024da` |
| Branch tip reviewed | `405421b` (source, tests and scripts identical to `900b7bb`) |
| M7 control | `789d3fd` |

Six reviewers worked separately on transport, concurrency, measurement, Pyright, clangd and Spiderweb. The transport and concurrency reviewers then tried to refute ten significant findings from other areas. The lead reviewer read the central sources and repeated the results that decide the verdict. Performance measurements by the lead ran one at a time, with no other reviewer active.

Evidence labels used below:

- **Measured:** observed in a run made for this review, or recomputed from the author's raw data.
- **Read:** follows from the source, not run.
- **Inferred:** plausible, not shown.

Line numbers refer to `405421b`.

## 3. Implementation findings

"Today" means reachable in the editor now. "Graph" means only once graph requests are sent.

### P1

**I1 · One early cancel breaks Pyright references for the whole process.** Graph; today at protocol level. Measured.

- **Reproduction:** Pyright 1.1.414 is busy. Send `textDocument/references`, then `$/cancelRequest` before the request starts. It ends with -32800. Every later references request returns -32603, `this._token.cancel is not a function`, until the server restarts. Cancelling a request that is already running does not trigger it.
- **Today:** the editor also cancels ([LclLanguage.pas:839](../../Source/Lazarus/LclLanguage.pas#L839)). Find References, Esc, Find References, Esc, sent 60 ms apart to a busy server, triggered it in one of two tries. That was a script speaking the protocol, not the IDE itself. M7 is exposed in the same way.
- **Consequence:** graph preemption ([LspClient.pas:1044](../../Source/LspClient.pas#L1044)) would send exactly these cancels and take away the user's own Find References.
- **Remedy:** send no graph `references` to this Pyright version. For the editor, ignore the result instead of cancelling a references request, or detect this error and restart the server.

### P2, reachable today

| ID | Finding and reproduction | Consequence | Remedy |
|---|---|---|---|
| **I2** | **Replies can be lost silently in several layouts, not one.** [LspClient.pas:459](../../Source/LspClient.pas#L459), `Refuse` at 480. The ID is not found if it follows malformed JSON or more than 512 levels, stands after the first 16 KB of a body over 256 MiB, is a string, or is in a batch. Measured, except the length over 2 GiB (read) | The command stays busy until Esc. The case of over 512 levels with the ID last worked in M8.2, so it is a regression; taken alone it is P3. The pinned servers are expected to write the ID early, but this was not checked in their source | If a body belongs to no known request and is not a notification, end all pending editor requests with an error |
| **I3** | **Header lines ending in a lone LF are no longer accepted.** [LspFrames.pas:337](../../Source/Lazarus/LspFrames.pas#L337). A server that prints `warning` and LF before a valid message loses that message. Measured against both clients | Undisclosed regression from M8.2. If the lost message answers `initialize`, startup times out | Accept LF as a line end. Add both cases to the frame tests |
| **I4** | **The 8 MiB inbox limit counts text, not memory.** [LspClient.pas:413](../../Source/LspClient.pas#L413). 8 MiB of text became 120 to 172 MiB for diagnostics, completion items and locations, and 280 MiB in the worst shape. Measured | "Bounded" holds for text only. Not a regression, because M8.2 had no limit. A 256 MiB message would need several GB (inferred) | Charge an estimate of the parsed size. Document the factor. Reconsider the 256 MiB limit |
| **I5** | **`Stop` can wait without limit.** [LspClient.pas:896](../../Source/LspClient.pas#L896) cancels the reader's I/O once, then waits. If the reader is between two reads and a child of the server still holds the pipe, it blocks until that child ends. Measured: 22 of 30 now, 12 of 30 in M8.2, 0 of 30 with the remedy | Affects only IDE exit ([LspLifecycle.pas:134](../../Source/Lazarus/LspLifecycle.pas#L134)). The process stays behind after its window has closed. Retiring a server while the IDE runs is safe, since the cancel is repeated there | Repeat the cancel until the thread has ended |
| **I6** | **A server that runs but does not read is never recovered.** [LspDocuments.pas:257](../../Source/LspDocuments.pas#L257), 291. After 16 MiB of backlog, edits are held back, so typing never reaches the hard limit. Measured | Requests are refused, and nothing says that the server is stuck. M8.2 did not recover either | Show the state. End the connection after a set time without progress in the queue |
| **I7** | **The writer can end without notice.** [LspClient.pas:673](../../Source/LspClient.pas#L673). Measured for a server that closes its input and lives on. The author's `WAIT_FAILED` case takes the same path but is practically unreachable (read) | The connection looks ready and requests stay pending | If the loop ends without its stop marker and closing has not begun, end the process **and** notify the UI thread. The notice is needed because another process may hold the output pipe |
| **I8** | **Find References in C and C++ can omit whole files without saying so.** [ClangdSupport.pas:147](../../Source/ClangdSupport.pas#L147) leaves clangd's default limit of 1,000. [LclLanguage.pas:1055](../../Source/Lazarus/LclLanguage.pas#L1055) shows no warning. 1,800 real uses gave 997, from 7 of 12 files. Needs the opt-in index. Measured | The user sees an incomplete list as complete. Older than M8.3a | Set the limit deliberately and mark results near it as possibly incomplete. A test for exactly 1,000 is not enough |

### P2, only with graph requests

| ID | Finding and reproduction | Consequence | Remedy |
|---|---|---|---|
| **I9** | **Unwanted graph text is still read slowly.** [LspClient.pas:568](../../Source/LspClient.pas#L568). Pauses also apply to text that is being thrown away, and an edit does not end them. Measured: 1.05 s for 8 MiB and 13 s for 100 MiB, against 0.03 s and 0.07 s without pauses | Diagnostics behind such a reply are late by that much. The author's figure of 0.5 s is too low, and nothing limits it above the size cap | End the pauses once an edit is sent. Do not pace discarded text. Then measure typing again |
| **I10** | **A reply with its result before its ID avoids the graph limits.** [LspFrames.pas:426](../../Source/Lazarus/LspFrames.pas#L426). A 100 MB reply was held in full and refused only at its end. Measured | Neither the size cap nor preemption works while it arrives | While graph replies are owed, cap bodies whose owner is unknown |
| **I11** | **One lost reply can block the graph for good.** [SpiderBroker.pas:928](../../Source/Lazarus/SpiderBroker.pas#L928), 938. A lost editor reply holds the graph on every server until Esc. Four lost graph replies hold that connection until restart. Leak measured, holds read | The graph stops without an explanation | I2 solves the editor side. Settle owed graph replies when a body cannot be attributed |
| **I12** | **`BeginBatch` leaves a dangling pointer if a receiver raises.** [SpiderBroker.pas:786](../../Source/Lazarus/SpiderBroker.pas#L786). Freeing the broker afterwards overwrote one byte of an unrelated variable. Measured | Memory corruption | Restore `FAlive` in `try..finally`, as `Tick` does |
| **I13** | **Saving and external file changes do not mark results as outdated.** [LspDocuments.pas:303](../../Source/LspDocuments.pas#L303). A header was edited and sent, a graph request started, and the header was then saved. The reply was still published as current. Measured for the save, read for disk changes | Wrong where the server reads that file from disk. clangd does so for unsaved headers (A4) | Count saves and known disk changes as changes |

### P3

| ID | Finding |
|---|---|
| **I14** | A document can stay unsent if the backlog drains while the timer runs ([LspDocuments.pas:279](../../Source/LspDocuments.pas#L279)). Its next edit, request or save corrects this |
| **I15** | `FlushAll` can skip buffers without telling its caller ([LspDocuments.pas:295](../../Source/LspDocuments.pas#L295)) |
| **I16** | The hard limit reports only "server exited" ([LspSession.pas:695](../../Source/LspSession.pas#L695)) |
| **I17** | One document over 16 MiB makes commands "not ready" until the server has read it. Not disclosed |
| **I18** | A server crash goes unnoticed while another process holds its output pipe. Unchanged from M8.2 |
| **I19** | A preempted request is cancelled twice ([SpiderBroker.pas:901](../../Source/Lazarus/SpiderBroker.pas#L901)) |
| **I20** | `fOwed` is read without its lock ([LspClient.pas:986](../../Source/LspClient.pas#L986)). At worst one ID is missed |

### The author's points to challenge

| Point | Answer |
|---|---|
| 1. Oversized replies with a late ID | Confirmed, but it is one of several silent layouts (I2) |
| 2. Silent end of the writer | Confirmed. A failed write is the realistic trigger, not `WAIT_FAILED` (I7) |
| 3. Hard limit and crash budget | **Both are right.** Dropping one message would leave the server with wrong text. The budget is restored after 60 s of readiness, so only quick repeats use it up. Improve the message (I16). The limit does not detect a stuck server (I6) |
| 4. Late diagnostics behind paced replies | Confirmed, and worse than stated (I9) |
| 5. Lock order | **Sound.** No cycle was found. The orders are lane, decoder, meter and launch lock, log lock. I20 is the only unlocked read found |
| 6. Lifetime of reader, lane and broker | **Sound for normal retirement.** About 2,900 stressed requests gave no missing, duplicate or stale outcome. The exceptions are I5 and I12 |
| 7. Delphi | **The change cannot have broken it.** With the FPC branches removed, `LspClient`, `LspDocuments` and `LspSession` are the same source as at `2a4075a`. Whether that base compiled remains unknown |

### What is sound

- Messages split at any point, invalid UTF-8, malformed bodies and oversized bodies with an early ID.
- Order of editor messages, ownership of values, and backpressure without deadlock.
- One final outcome per graph request, including during teardown.
- The hook that cancels graph work before an editor request or an edit.
- Editor behaviour with Spiderweb unused, except for the "today" findings. The code is shared, so C, C++ and Python are affected alike. I1 concerns Python only and I8 concerns C and C++ only.

## 4. Measurement findings

### P1

**M1 · Most passing live rows did not measure pressure.** An attempt counted as "under pressure" when the broker had not yet *collected* the reply ([IsolationBench.lpr:259](../../tests/lazarus/IsolationBench.lpr#L259), 506, 701). The reply had usually arrived already. Recomputed from skipped bytes, these are upper bounds on the share with a reply in progress:

| Rows | Real overlap |
|---|---:|
| clangd outline, symbols, references | 8 to 19% |
| clangd references after an edit | 12 to 22% |
| clangd incoming calls, index off | 10 to 15%, after an edit 19 to 34% |
| Pyright outline, symbols | 4 to 12%, about 45% |
| clangd incoming calls with index, Pyright incoming calls | 97 to 100% |

The contract excludes runs without real graph pressure. Rename has a further problem: overlap is judged before its dialog opens, 25 to 45 ms early.

**M2 · Half of the Pyright reference runs mix real queries with instant errors.** The failure in I1 occurred in `references` rounds 1 and 3 and in `edit-references` rounds 1 and 2. The harness never checks the outcome of a graph request ([IsolationBench.lpr:139](../../tests/lazarus/IsolationBench.lpr#L139)).

**M3 · clangd references with the index were not tested.** The replies have the same size with the index off and on, because they contain only the open file. This is I8 at work. The complete answer has 2,601 uses from 42 files. "References pass with the index" must be withdrawn.

### P2 and P3

| ID | Sev. | Finding |
|---|---|---|
| **M4** | P2 | **Three functional tests were nearly empty.** Of "20 cancelled late replies" the server saw none ([IsolationTests.lpr:751](../../tests/lazarus/IsolationTests.lpr#L751)). In the wire comparison it saw 0 or 1 of 8 to 11 requests, and in two teardown cases none. After waiting for the write, copies of all these tests **pass**. The product is right and the tests need the fix |
| **M5** | P2 | **`-Report` accepts incomplete evidence** ([measure-isolation.ps1:77](../../tests/lazarus/measure-isolation.ps1#L77)). Missing scenarios, a round copied three times and a failed run all went unnoticed. It always exits with 0 |
| **M6** | P2 | **The harness rounds completion and definition up to a clock step of about 15.6 ms** ([IsolationBench.lpr:117](../../tests/lazarus/IsolationBench.lpr#L117)). It waits for a tick after the popup is already visible. The claim that a small delay costs a whole step on screen is not supported |
| **M7** | P2 | The stall sampler often takes no sample during an attempt and reads low ([IsolationBench.lpr:148](../../tests/lazarus/IsolationBench.lpr#L148)) |
| **M8** | P2 | The rename dialog may have become slower without any graph. See below |
| **M9** | P2 | The probe that found no benefit from a second clangd sent its requests before the blocking began. The conclusion is wrong (A1) |
| **M10** | P2 | The Pyright cancellation figures come from a server that had stopped checking files (A2). "No lasting progress" is refuted: after a cancel at 50% of the work, 50% was left. Only an edit discards the progress |
| **M11** | P3 | Not disclosed: about 31% of live attempts were discarded, commands ran in blocks instead of alternating, and the two builds wait for idle differently |
| **M12** | P3 | "First byte" in the stage table is the complete message |

### Answers to the measurement questions

- **Controls:** same harness source and balanced order, so the comparison is broadly fair. M7 and the candidate without a graph already differ by up to 15 ms at p95. Single rows close to the limit therefore prove little.
- **What is timed:** completed, visible editor operations. The opening of the rename dialog is outside the time.
- **Arithmetic:** correct. All 165 published rows were reproduced from 27,702 raw rows. The failures were reported honestly.
- **Peer rows:** valid. Each attempt overlaps in the worst order. `2m-delay10` and `16m-over-cap` are stable passes. The first character under `2m-drip` is marginal: +1.2 ms, interval 0.1 to 2.6, limit 2.
- **Memory:** text is covered. Parsed trees, short peaks and a large editor reply together with graph load are not.
- **Races:** crash, retirement and a blocked writer are realistic but occur at fixed times. There is no random timing and no cancellation test against the real servers.
- **The 137-line trace:** identical, and 27 of its 28 graph requests reached the server. It supports callback compatibility **at session level, for one fast test server in one sync mode**. It does not cover order between two servers, timing, malformed replies, editor popups or the real servers.

### Eight graph ticks over 8 ms

- **Measured:** each occurred in a different run. The busiest tick in those runs used 0.15 to 0.67 ms of processor time. A fixed piece of work without any graph also exceeded 8 ms, 9 times in 304,250. In this review's runs, none of 3.4 million ticks exceeded 8 ms; the longest was 5.5 ms. Most of these ticks had nothing to do, and the runs had no scenario after an edit.
- **Plausible:** the thread was interrupted.
- **Not proven:** no step inside a tick was timed. The limit was exceeded, so the result remains a failure.

### Rename dialog over 50 ms

- **Measured:** without a graph, 10 of 1,400 openings against 4 of 1,400 in M7. This could be chance (p = 0.18).
- **A lead, not proof:** for clangd over 40 ms it is 50 of 960 against 23 of 960 (p = 0.002). That threshold was chosen after seeing the data, and the two builds wait for idle differently.
- **Pyright:** 12 of 240 with a graph against 0 of 120, but a set-aside run had 0 of 240. "Caused by the graph" is not shown.

## 5. Independent checks

### Corrected latency measurement

A copy of the harness, outside the repository, was changed in two ways. It stops the clock as soon as the result is visible, and it counts only attempts where reply bytes were still outstanding. Each row has 120 attempts, and the C++ rows with index pool two runs of 120. The increase is against the better of the two controls at p95. The limit is 20 ms.

| Graph request | Completion | Definition |
|---|---:|---:|
| C++ with index, **incoming calls** | **+18.0** (15.1 to 20.1) | +8.7 |
| C++ with index, outline / symbols | −0.7 / −1.3 | +6.1 / +0.5 |
| C++ with index, references (capped, see M3) | −1.4 | +9.2 |
| C++ without index, outline / symbols | −2.2 / +0.4 | +5.1 / +0.4 |
| C++ without index, references / incoming calls | −2.7 / +2.3 | +6.1 / +2.0 |
| Pyright, outline | +2.6 | +0.7 |
| Pyright, symbols | +6.2 | +7.6 |

- **The short requests look good.** With real overlap, all are well inside the limit. This is encouraging and not a qualification.
- **Incoming calls with the index have no reliable margin.** The two runs gave +18.4 and +15.8, and the interval reaches the limit. One completion took 52 ms.
- **Overlap is hard to reach.** It took about 7 to 11 tries for each counted clangd attempt of the short requests. This confirms M1.
- **Not covered:** C, rename, any scenario after an edit, Pyright references and incoming calls. The first attempt at the run without index failed during setup, before any measurement. The second completed.

The author's raw data also hold the time at which the reply was handled, without the clock step. Measured that way, two C++ rows with index are over the limit: incoming calls +21.7 (published as a pass at +16.6), and +32.0 after an edit. For this stage only the graph-off control exists.

### clangd: what blocks

One request at each of nine phases of a graph reply, 180 per cell, p95 in ms:

| Graph reply | Completion alone / same server / second server | Definition alone / same / second |
|---|---:|---:|
| Incoming calls, 641 KB | 15.0 / **32.4** / 15.3 | 0.6 / **25.2** / 0.8 |
| Incoming calls, 325 KB | 17.3 / 27.9 / 16.4 | 1.7 / 13.5 / 1.6 |
| Incoming calls, 162 KB | 16.0 / 18.8 / 16.5 | 1.6 / 6.8 / 1.6 |
| Incoming calls, 97 KB | 16.9 / 16.4 / 16.3 | 1.6 / 4.4 / 1.5 |
| **Complete** references, 566 KB | 17.0 / 29.8 / 16.5 | 1.7 / **43.1** / 1.7 |

- For the 641 KB reply, all 38 late completions arrived after the graph reply had ended. Waits for clangd's request slots over 2 ms: none.
- Definition behind references also waits in the queue of its file. It was slowest when sent at the same moment, 41 ms at the median.
- clangd's own wait to deliver a completion never exceeded 3 ms at 97 KB. It reached 8 ms at 162 KB.
- The two 641 KB runs, with and without clangd's metrics file, agree.

### Pyright: small units

| Unit | p95 | Longest |
|---|---:|---:|
| `definition` at a use, 40 / 150 files, after an edit | 1.5 / 0.7 ms | 10.2 / 6.3 ms |
| `prepareCallHierarchy` + `outgoingCalls` | 7.3 / 3.5 ms | 24.8 / 11.9 ms |
| `documentHighlight` per file | 24.8 / 21.3 ms | **99.2 / 89.4 ms** |
| First outline of a closed file, 10 / 50 / 100 KB | 22 / 64 / 109 ms | 23 / 69 / 113 ms |
| First outline of a closed file, 200 / 500 KB | 231 / 434 ms | 296 / 463 ms |

- **`definition` is the best unit.** `documentHighlight` is not short enough.
- **Reading a file for the first time cannot be interrupted.** This also applies to other requests that open an unread file.
- **Rate:** outline and definition requests on files already read, at 4 to 40 per second, did not increase completion p95 in either round.
- **File cancellation:** with the worker repaired, completion p95 stayed level (17.5 ms without a graph query, 15.6 and 11.1 with a cancelled one). Single completions after incoming calls still took 181 ms.

### Repeated by the lead reviewer

- The Pyright references failure (I1) and the loss of diagnostics (A2, two runs each way).
- The output lock and the missing cancel check in clangd's source at tag `llvmorg-23.1.7`.
- The recorded reply sizes behind M2 and M3.

## 6. Architecture findings

### P1

**A1 · A large clangd reply blocks editor replies.** `ClangdLSPServer.cpp:379` takes the output lock. `JSONTransport.cpp:135` then formats, writes and frees the reply inside it. `callHierarchy/incomingCalls` has no size limit and does not check for cancellation (`ClangdServer.cpp:915`). 129 of 129 cancelled requests still sent the full reply. **The delay follows the reply size, so size must be known or bounded before the request is sent.**

**A2 · `--cancellationReceive=file:` disables all diagnostics.** With this option, Pyright checks open files in a background worker. In the pinned npm package that worker starts a file that does nothing. The same edits gave 43 diagnostic messages without the option and none with it. The author's own probe output shows it (`ready 20.0 []`). It would hit every Python user, with or without a graph. With a repaired worker, private memory rose from 244 to 450 MiB. Reusing a folder can also cancel the editor's own requests.

### P2 and P3

| ID | Sev. | Finding |
|---|---|---|
| **A3** | P2 | clangd handles references, definition, outline and rename for one file in a single queue. A long references request delays an editor definition in the same file, whatever the reply size |
| **A4** | P2 | **Agreeing answers can all be wrong.** With an unsaved header, clangd's definition and outgoing calls both kept the old target until the header was saved. An unsaved header must block validation |
| **A5** | P2 | **Neither direction is complete in Pyright.** Incoming calls and references miss calls through `import … as` and re-exports. Outgoing calls miss module-level and class-level calls |
| **A6** | P2 | A result can look complete although nobody asked for callers. The core offers the state "unrequested" ([SpiderGraph.pas:1079](../../Source/Lazarus/SpiderGraph.pas#L1079)), but nothing makes the provider record it. Not a core defect; it must be a tested duty in M8.3b |
| **A7** | P2 | A text match stored as an inference gets the same grade as a server report ([SpiderGraph.pas:266](../../Source/Lazarus/SpiderGraph.pas#L266)) |
| **A8** | P2 | Pyright reports a call in a nested function for the outer function too. The core then excludes both. The provider must choose the innermost owner |
| **A9** | P2 | **Unguided discovery does not fit the approved budgets.** Simulated for 1,000 files and 25 callers: 20,433 requests in 85 minutes. Starting from files that contain the name: 49 requests in 12 s |
| **A10** | P2 | Synthetic facts filled the 38 MiB store at 689 files, and 96 MiB at 1,758. A full sweep of a large project does not fit |
| **A11** | P2 | There is no complete file list to search. CMake projects offer open files only ([LclMain.pas:1892](../../Source/Lazarus/LclMain.pas#L1892)) |
| **A12** | P2 | The first read of a closed Python file blocks Pyright, 64 to 69 ms for 50 KB. The author's "yes" for outline rests on files already read |
| **A13** | P3 | Any invalidation marks all semantic coverage as outdated ([SpiderGraph.pas:809](../../Source/Lazarus/SpiderGraph.pas#L809)). Safe but wasteful |

## 7. Alternatives

| Option | Isolation | Value | Judgement |
|---|---|---|---|
| **A. Incremental discovery** | Best evidence so far. Small units, results kept after each | Good for ordinary symbols, partial for hubs. No proof across files | **Recommended for experimental qualification** |
| **B. Pyright file cancellation** | Works only with a repaired package | Python hubs, only while the user does not edit | **Reject with the pinned package** (A2) |
| **C. clangd incoming calls with index** | Unlimited: no. Up to about 100 KB: promising | The best source of C and C++ callers | **Recommended for experimental qualification, only with a size check first** |
| **D. Separate processes** | Technically works for clangd, against the author's conclusion | Long queries can finish | **Keep the ban.** A second synchronization, more memory (240 to 520 MiB for Python in the author's probes), and results from two servers |
| **E. Conservative fallback** | Not shown by the published rows; short requests look good here | Structure and outlines. No default Impact or Trace, no Python relationships | **Only as an interim stop.** It cannot meet M8.3b, M8.4 or the release |

### Against the original objectives

- **No option delivers all four parts of Spiderweb.** Visualize works and Explore can work with visible gaps. Trace and Impact can show *reported* relationships if the user opts in.
- **The default Impact and Trace stay empty across files under every option.** Validated proof is missing, not transport. Within one document, validation is plausible but not shown.

### Recommended direction

Combine discovery with a separate cancellation policy for each server:

1. **Start from the symbol in focus.** Outline and outgoing calls, with one definition request per use to confirm the target.
2. **Find callers through candidate files.** A bounded text search only decides which files to ask about. It never creates an edge and is not stored. The architecture does not currently allow this use, so it needs a ruling.
3. **clangd:** ask for incoming calls only if the reply is expected to stay under about 100 KB, or 200 callers. A count at or near the reference limit means "too many". Without a size check that itself passes isolation, do not send the request.
4. **Pyright:** no graph references or hub incoming calls, and no file cancellation. Let short units finish instead of cancelling them. Read closed files only while the user is idle, with a size limit.
5. **Show what is missing:** callers not searched, files not read, results cut off.

This keeps one server per language, needs no patched server and leaves every limit unchanged.

## 8. Remediation sequence

Proposed. Each phase needs the operator's go-ahead, and none opens the gate by itself.

| Phase | Work | Done when |
|---|---|---|
| **1. Transport** | Fix I2 to I7 and I9 to I13. Decide the handling of I1 and I8 in the editor. State the memory factor | Each has a test that fails before the fix. All regressions pass again. Typing is measured again after I9 |
| **2. Evidence** | Fix M1 to M7. Assert graph outcomes. Alternate commands. Make the report fail on missing, repeated or failed runs | The tampering cases of M5 are rejected. The tests of M4 reach the server |
| **3. Method qualification**, harness only | The matrix in section 9 for the recommended direction | Every method that is to be used passes. Others stay off |
| **4. Validator**, harness only | Test proof within one document, for each language | The contract's control cases give the exact set, with no false edge |
| **5. Gate decision** | Independent check of phases 1 to 4, then the operator | The operator opens the gate for a named list of methods |
| **6. M8.3b**, only after 5 | Smallest honest slice: one symbol in an open file, outline, "possible calls", validated uses within the document, a visible "callers not searched" | A4 to A8 are covered by tests |

Callers across files (candidate search, size-checked incoming calls) follow after phase 6. Phases 1 and 2 are worth doing whichever direction is chosen.

## 9. Proposed qualification matrix

**Limits stay as approved:** p95 increase at most the greater of 20 ms and 10%, typing at most 2 ms, graph ticks at most 8 ms, no graph-induced stall over 50 ms.

| Dimension | Values |
|---|---|
| Methods | Definition, prepare, outgoing calls, outline (closed files for Python), workspace symbols, complete references (clangd), incoming calls below the size limit (clangd) |
| Editor commands | First and following typed characters, completion, definition, rename including its dialog, hover, code actions, navigation history |
| Projects | 40, 150 and 1,000 files. Callers per symbol: 10, 200, 660, 1,300 and 5,000. Few uses in the open file |
| Difficult files | C++ unit of 10,000 lines, template-heavy header. Python: 10 to 500 KB unread, a function with 3,000 branches, 300 missing imports, a dependency with many stubs |
| State | No edit, right after an edit, unsaved header, index cold, building and ready |
| Languages | C, C++, Python, and one mixed session with all servers |

A row counts only if:

1. At least 100 attempts had a reply outstanding when the editor's request was written. Rows within 5 ms of the limit need 400 to 600 attempts from 8 to 10 server starts.
2. Each graph request ended as expected, and reply size and file count were checked.
3. The editor's request was sent at phases spread over the whole graph reply.
4. Attempts without and with a graph alternate in random order in the same process, with M7 beside them.
5. All attempts, discards and missing rows are reported.

### Experiments that settle open points

| Question | Experiment | Accept if | Decides |
|---|---|---|---|
| Is a size limit enough for clangd callers? | Incoming calls of 50, 100, 160 and 320 KB, many files, all states | Isolation limits, and no delivery wait over 5 ms in clangd's metrics | Option C and its limit |
| Can the size be known beforehand? | Complete references first, then incoming calls only if few | The size check itself meets the limits | Whether C can be used at all |
| Can unread Python files be read? | First read of 10 to 500 KB files at idle, with typing starting at random moments | Isolation limits, all samples shown | The file-size limit, or open files only |
| Is candidate search good enough? | Text scan of 1,000 and 10,000 files, with aliases and re-exports | UI slices up to 8 ms, cancel within 250 ms, missed uses reported by kind | Option A for callers |
| Is a single-document proof correct? | Contract cases plus `&name`, shadowing, macros, rebinding, unsaved header | Exact set, no false edge | Start of M8.3b per language |
| Does the rename dialog differ? | M7 against the candidate without a graph, 1,500 to 2,000 openings each, alternating processes, same idle rule | 50 ms threshold fixed beforehand. Upper 95% bound on the extra rate below a value the operator sets first | M8 |
| What are the long ticks? | A time stamp at each step of `Tick`, beside fixed work of equal length | A named step is slow, or both are equally often late | Fix, or a decision on the limit |

## 10. Unresolved decisions

These answer [section 11 of the preparation](M8_3A_REVIEW.md#11-unresolved-decisions). They are recommendations until the operator decides.

| # | Decision | Answer |
|---|---|---|
| 1 | Is the shared transport accepted? | **Yes, with changes.** I2 to I7 for the editor, and I9 to I13 before any graph request. I1 and I8 need a decision of their own |
| 2 | Which options may be tried in the harness? | **A, and C with a size check.** Limits as in section 9. Not B with the pinned package, and not D |
| 3 | May the client depend on Pyright's non-standard option? | **No.** It would remove Python diagnostics. Reconsider only if upstream fixes the package, and then with a check at startup that diagnostics arrive |
| 4 | Does the ban on server clones stand? | **Yes.** The author's reason, no benefit for clangd, is wrong. The cost and the design are reason enough while small units look workable |
| 5 | Is Spiderweb useful enough if callers come only from explored files, or not at all for Python? | **The operator decides.** Assessment: useful for ordinary symbols if gaps are visible, weak for hubs. "Not at all for Python" would miss the objective. Best judged on a real cross-file task |
| 6 | Which methods and sizes must be in the matrix before M8.3b? | **Those the first slice uses:** definition, prepare, outgoing calls and outline, also right after an edit, at 40, 150 and 1,000 files plus the difficult files. References and incoming calls before callers are offered |
| 7 | What settles the long ticks and the rename dialog? | **The last two experiments in section 9.** A kernel trace is not needed yet. Ask for one only if the step times show both kinds of work late equally often and the operator wants the cause |
| 8 | Is the fallback adopted? | **No, not as the target.** Use it as a stop position, and only for methods that pass the corrected matrix |

### Decisions for the operator

1. Approve phases 1 and 2, changes to shared transport and to the harness.
2. Approve harness-only qualification of options A and C.
3. Allow or refuse text search as a way to choose which files to ask about.
4. Confirm that server clones stay banned and that Pyright's option is not used.
5. Decide on two editor problems that exist today: Python references that stop working (I1), and incomplete C and C++ references (I8).
6. Say what Spiderweb must at least offer for hubs and for Python callers.

## 11. Uncertainties and limits of this review

- One Windows machine, one version of each server and generated projects. No real project was tested.
- The corrected measurement is a small sample: 120 attempts per row, one or two processes, no scenario after an edit. It can support a direction, not a qualification.
- I1 was reproduced by speaking to Pyright directly, not by using the IDE.
- The size limit of 100 KB comes from one fixture. The wait of up to 36 ms before writing after an edit is unexplained.
- The request counts in A9 are from a simulation.
- Not verified: hover dismissal, code actions and navigation history under pressure, mixed live sessions, the Python debugger's popups with a graph, projects over 150 modules, and compilation with Delphi.
- The author's regression suites were not run again. Their logs were read.
- The probes and the corrected harness are scratch files and are not in the repository. Phase 2 has to rebuild the corrections properly.
- No elevated tracing was used, and the visible desktop was not touched.
