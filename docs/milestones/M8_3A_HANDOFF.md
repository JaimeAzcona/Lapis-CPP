# M8.3a · Language-server isolation

Work record and handoff. Branch `m8-wip`. Requirements: [baton](M8_3A_BATON.md), [architecture section 8](M8_ARCHITECTURE.md#8-scheduling-invalidation-and-safety), [isolation gate](M8_CONTRACT_TESTS.md#isolation-gate).

**The gate is closed by the operator's decision of 2026-12-24.** An independent review of the architecture and the implementation comes first. Its material is in [M8_3A_REVIEW.md](M8_3A_REVIEW.md), with the alternatives, the review targets and the open decisions. The transport and the broker do what the design asks, but some required live cases fail, and the contract then leaves no other choice. M8.3b is not authorized, and nothing in the product creates a graph request broker.

| | |
| --- | --- |
| Product commit | `900b7bb`, on top of `20fc384` and `17bc1cf` |
| Verification | Harness, tests and frozen matrix also at `900b7bb`. Results in [M8_3A_RESULTS.md](M8_3A_RESULTS.md), recorded in the commit named in the [baton](M8_3A_BATON.md) |
| Controls | M7 `789d3fd`, and the candidate with the graph off |
| Passes | All latency and typing limits against the test peer. All 1,094 isolation checks. All regressions. No cost when unused |
| Fails | `incomingCalls` on clangd with its background index. References and `incomingCalls` on Pyright |
| Failed, cause open | 8 graph ticks over 8 ms in 3.7 million. Waits over 50 ms while the rename dialog opens, also without a graph |

[Results](#results) · [Coverage of the contract](#coverage-of-the-contract) · [Limitations and risks](#limitations-and-risks) · [Decisions for the review](#decisions-for-the-review)

## What was wrong with the shared path

Every point was confirmed in the code of M7, which M8.2 had not changed.

1. **One pipe, in order.** A server writes its answers one after the other. A foreground answer behind a large graph reply waits for every byte of it. Request priority cannot change that.
2. **The reader made it far worse.** It copied its whole remaining buffer for each 8 KB it read and searched it from the start, so the cost grew with the square of the reply size. It then built a full JSON tree for every message, wanted or not.
3. **The UI thread paid as well.** It received and freed those trees, including the ones for cancelled requests.
4. **No limits.** Reply length, waiting messages, waiting bytes, nesting and outgoing bytes were all unbounded. A graph frame waited in the same queue as the editor's frames.
5. **An unusable reply was silent.** A malformed answer to an editor request was dropped, and its command stayed busy until the user pressed Escape.

## What changed

| Unit | Change |
| --- | --- |
| `Source/Lazarus/LspFrames.pas` (new) | Reads frames in any fragmentation, holds at most one body, and finds out who owns a reply from its first bytes, before anything is parsed. A JSON scanner that allocates nothing |
| `Source/LspClient.pas` | Graph replies go to a separate receiver as text and never enter the editor's inbox. Unwanted ones are read and dropped without being stored. The inbox has limits, and the reader waits when it is full. Graph requests have their own ID range, so the editor's IDs do not change |
| `Source/Lazarus/LspOutbox.pas` | A second, small queue for graph frames, used only when no editor frame waits. A graph frame that has not been written can be taken back. The UI thread wakes nobody for it: a timer wakes the writer, see [long graph ticks](#long-graph-ticks) |
| `Source/LspDocuments.pas` | Counts every change to any open document. Holds edits back while the server is far behind, then sends the latest text once |
| `Source/LspSession.pas` | A lease that names one connection and is never reused, and the narrow set of calls the broker uses |
| `Source/Lazarus/SpiderBroker.pas` (new) | Admission, scheduling, fences, cancellation, time limits and one outcome for each ticket. Replies are cut into items on one thread at normal priority, without the boost that Windows gives a woken thread |

**Editor first.** An editor request or edit ends all graph work on that connection first: a waiting graph frame is taken back, and one already sent is cancelled ahead of the editor's message. No new graph request starts while an editor request is pending, during 500 ms after input, or while any buffer of that language is unsent.

**Nothing old is published.** A result needs the same connection, the same document revision and no change to any open document since it was asked for. An item can be sent back to the server only under the same conditions.

**Closed by default.** `TGraphBroker` needs a permit that names the allowed server and method. There is no default permit, and no product unit refers to the broker, so the linker leaves it out of the IDE.

### Limits

| What | Limit | At the limit |
| --- | --- | --- |
| Messages waiting for the UI thread | 8 MiB of text or 1,024 messages | The reader stops reading, so the server waits. Nothing is lost or reordered. An empty inbox takes a message of any size |
| One editor message | 256 MiB, 512 levels | Its request gets an error. The next message is read normally |
| Header | 64 KiB | Dropped. The reader finds the next header |
| Outgoing editor data, soft | 16 MiB | Edits wait and are sent once, later. Requests are refused with the usual message. A save is always sent |
| Outgoing editor data, hard | 256 MiB | The server has stopped reading. The connection ends and the session restarts as after a crash |
| Outgoing graph data | 64 KiB a request, 256 KiB waiting | Refused |
| One graph reply | 8 MiB, 128 levels | Read and dropped, reported as too large |
| Reading a graph reply | 128 KB, then a pause of 1 to 16 ms | No pauses while an editor request waits for its answer |
| All graph replies in memory | 16 MiB | Read and dropped, reported as overloaded |
| Kept from one graph reply | 1,000 items, 2 MiB | The rest is counted, never cut inside an item |
| Graph requests | 1 for each server, 2 in all, 4 starts a second, 32 waiting | They wait, or are refused |
| Answers a server may still owe | 4 | No further graph requests to it |
| Time | 5 s for a request, 10 s for a batch | Timed out |

M7 had no limits here, so none of these removes something that worked. A document larger than the soft limit is still sent, because the limit is checked before a frame is added.

### Typing under a large reply

This took a correction, and the first explanation was wrong, so the evidence is kept here.

With large replies arriving, the first character after a pause took up to 6 ms longer at p95. The broker's own part of it was under 0.1 ms. The character used about the same processor cycles as before (10 against 9 million), but the UI thread was ready without a processor in 26 of 140 samples, against 7 of 145 with the graph off. It was blocked equally often in both, 4 times. So it was queueing for a processor, not waiting for a lock.

An external cause was tested and ruled out. 100 first characters for each condition, p95:

| Condition | p95 |
| --- | ---: |
| Graph off | 7.7 ms |
| Requests sent, 1 KB replies after 40 ms | 6.8 ms |
| Two servers sending 8 MiB replies without pause to another program | 8.0 ms |
| Two 2 MiB replies into the IDE | 9.4 ms |
| One 8 MiB reply into the IDE | 11.3 ms |
| Two 8 MiB replies into the IDE | 13.8 ms |

Load from the servers alone changes little. The delay follows the volume that the IDE itself reads at full speed. Changing thread priorities recovered at most about 2 ms. Reading in portions recovered nearly all of it: 9.2 ms with 256 KB, 7.6 ms with 128 KB, against 7.4 and 6.8 ms with the graph off in the same runs. 64 KB drained too slowly. These are trial runs that chose the value. The counted runs are below.

**The cost.** An 8 MiB reply that nobody waits for now takes about 0.5 s to arrive, a 2 MiB reply about a quarter of that. Until then the server cannot send anything else, so diagnostics behind such a reply can be that much later. An editor request ends the pauses at once.

### Long graph ticks

This took a correction too. A graph tick uses at most about 0.6 ms of processor time, but beside a busy clangd some took 10 to 35 ms by the clock. They were first put down to live lanes disturbing each other. That was wrong: they also came in lanes run alone.

To tell our own work from outside delay, the harness now runs a **fixed slice** on the UI thread every 15 ms: 0.1 ms of arithmetic that has nothing to do with the graph, in M7 as well. Whatever delays the UI thread from outside delays that slice too. With `edit-references`, 45 of 43,848 graph ticks took more than 8 ms, and none of 35,854 fixed slices in the same runs. So the cause was ours.

Timing each step of a tick put the time into one place: handing the request to the thread that writes to the pipe. The UI thread signalled that thread while it held the queue's lock. Most of the time went into the signal and into leaving the lock, for which the woken thread was by then waiting. Three versions, three runs each of `edit-references` in C, one at a time:

| Version | Ticks | Over 2 ms | Over 8 ms | Longest |
| --- | ---: | ---: | ---: | ---: |
| Signal while holding the lock | 15,017 | 10 | 4 | 12.3 ms |
| Signal after releasing it | 15,361 | 10 | 4 | 9.7 ms |
| No signal, a timer wakes the writer | 107,018 | 1 | 0 | 3.3 ms |

The third version is in the product. A graph request now leaves one clock tick later, up to about 16 ms and more on a busy machine. The editor's own messages are signalled as before, but after the lock is released. The counted run still had 8 long ticks in 3.7 million, see [graph ticks over 8 ms](#graph-ticks-over-8-ms).

## Frozen measurement matrix · 2026-12-23

Written and committed before the first counted run. Changes after a counted run must be listed here with their reason.

**Builds.** `tests/lazarus/IsolationBench.lpr` is compiled from one source against the unmodified M7 tree (`789d3fd`) and against this tree. It drives the real main form, editor, menu commands, popup, jump and rename preview on a hidden desktop, with the compiler, SDK and flags the same for both.

**Columns.** *M7* is the unmodified control. *Graph off* is the candidate with no graph request. *Graph on* is the candidate with graph work under way. *M7 unprotected* sends the same graph requests through the M7 client as an ordinary caller would. It shows the problem and is not a control.

**One attempt.** Wait until all earlier work has ended. Place the caret. Send the graph request and wait until it is written. Run one foreground command from its menu item. Stop the clock when the verified result has painted: the exact popup, the exact caret in the target file, or the exact list of edits, which is then cancelled. Rename is timed from the moment its name dialog is confirmed. Attempts alternate between the three commands. The first three of each kind are discarded. An attempt counts as pressure only if graph work was still under way when the command began.

**Harsher than the product.** The harness removes the broker's 500 ms quiet time and its limit of four starts a second. All other limits stay.

**Peer scenarios.** The peer is a single-threaded server that ignores cancellation. It keeps the graph reply until it has read the foreground request, then writes the whole reply in front of the foreground answer. That is the worst possible order.

| Name | Graph reply body | Form | Roots | Peer delay |
| --- | --- | --- | ---: | ---: |
| `256k` | 262,144 bytes | about 1,900 items | 1 | 0 |
| `2m-4k-pieces` | 2,097,152 | written in 4,093-byte pieces | 1 | 0 |
| `8m` | 8,388,608, the supported maximum | about 60,000 items | 1 | 0 |
| `8m-two-roots` | 8,388,608 each | two servers at once | 2 | 0 |
| `8m-string` | 8,388,608 | one very long string | 1 | 0 |
| `2m-nested-two-roots` | 2,097,152 each | 60 levels in each item | 2 | 0 |
| `2m-utf8` | 2,097,152 | multi-byte text and escapes | 1 | 0 |
| `2m-delay10` | 2,097,152 | items | 1 | 10 ms of server work before the reply |
| `16m-over-cap` | 16,777,216 | beyond the maximum, read and dropped | 1 | 0 |
| `burst-2m` | 2,097,152 | plus 64 diagnostics of 64 KiB, which its control `burst-off` also gets | 1 | 0 |
| `delay40` | 262,144 | **not judged**: shows what a server that cannot be interrupted for 40 ms does | 1 | 40 ms |

Typing scenarios: `off`, `2m-drip` (64 KiB pieces, 1 ms apart) and `8m-two-roots`. Each sample is one character from the editor command to the repainted editor, while a reply is arriving. `type-first` is the first character after a pause, `type-next` the up to four that follow. They are judged separately.

**Live scenarios.** clangd 23.1.7 with C++ and C, background index off and on, and Pyright 1.1.414 with Python 3.14.3. The fixture has 42 source files, a hub called 1,300 times in 2,600 places, and both project files open. Graph methods: `outline` (documentSymbol), `symbols` (workspace/symbol), `references` and `incoming` (callHierarchy/incomingCalls) on the hub. `edit-references` and `edit-incoming` repeat them right after a change to the shared file, with `edit-off` as their control. The command starts 0, 2, 5 or 15 ms after the graph request was written, in turn.

**Counts and rules.** 40 attempts for each command, scenario and build in each of three rounds, 120 in all. Rounds alternate the order of the builds. Peer runs are alone on the machine. Live runs are also alone on the machine (changed, see below).

- p95 is the nearest rank. The increase is measured against the *lower* of the two controls.
- Completion, definition and rename may increase by at most 20 ms, or 10% of the control if that is more. Typing by at most 2 ms.
- No timeouts, wrong results or failed attempts. The harness stops at the first one.
- Each graph UI slice takes at most 8 ms.
- No stall of the UI over 50 ms that graph work causes. A second thread asks the UI thread for an answer every 5 ms. For typing, the time of the character itself counts.
- A scenario with fewer than 100 counted attempts does not pass.
- A live method that does not pass is not eligible for that provider. It is not averaged away by the others.

### Changes after the first counted run

A counted run was started on 2026-12-23 and stopped after one of three rounds. Its data was set aside and is not part of the evidence. It showed two defects in the candidate and two in the harness:

- **Candidate, typing.** With two 8 MiB replies arriving, typing p95 rose by 5.3 ms. The limit is 2 ms. The cause was the speed of our own reader threads, see [typing under a large reply](#typing-under-a-large-reply). Replies are now read in portions.
- **Candidate, memory.** A new test showed that 17 MiB stayed allocated after two 8 MiB replies. FPC returns a block to the thread that allocated it, and that thread was waiting for its next message. Reply text now comes straight from the system.
- **Harness, typing.** The first character after a pause costs more than the next ones. Fewer characters fit into a short reply, so first characters were 40% of the candidate's samples and 20% of M7's. The two are now separate, each with at least 100 samples.
- **Harness, server delay.** The peer's 10 and 40 ms delays used `Sleep`, which can be late by a whole timer interrupt of 15.6 ms. They are now exact. This makes `2m-delay10` easier than in the stopped run, where rename exceeded its limit by 0.9 ms at 40 samples. Its true delay was then not known.

The peer matrix was then run in full. The first live run was discarded for two reasons:

- **Harness, file names.** Each part of a live run overwrote the result file of the part before it. The report also skipped rows without a control and still said that nothing failed. No timing from this run was reported or used to choose anything. A missing control now counts as a failure.
- **Live lanes ran three at a time**, as the matrix allowed, and disturbed each other. Live runs now go one at a time.

A complete counted run of the peer matrix and all five live lanes followed. It is set aside because the product changed after it:

- **Candidate, graph ticks.** Ticks over 8 ms in 26 of 75 live runs, see [long graph ticks](#long-graph-ticks).
- **Report.** It did not judge the limit for graph ticks at all, only printed the longest. It now counts every tick beside the fixed slice, and one tick over 8 ms fails the set.
- **Report, stalls.** A wait counts in full if the UI thread was already busy when the command began. For rename this includes the opening of its name dialog, about 30 ms of processor time in every build. M7 without a graph reaches 57 ms this way. The rule stays strict. The report now also shows how many waits exceed 50 ms in each build and how many began before the command.

Limits, scenarios, reply sizes and counts did not change.

## Results

Counted run of 2026-12-24 on `900b7bb`, one run at a time on an otherwise idle machine: Ryzen 7 8845HS, Windows 11 build 26300. 111 harness runs, all complete, with no timeout, no wrong result and no failed attempt. [M8_3A_RESULTS.md](M8_3A_RESULTS.md) has every row.

### Before and after, test peer

p95 in ms for completion / definition / rename. *Before* sends the same graph request through the M7 client (6 samples each, so the largest). *After* is the increase over the lower control, 120 samples each. The limit is 20.

| Graph reply | Before | After, increase |
| --- | ---: | ---: |
| 256 KiB | 46 / 46 / 39 | 1.8 / -0.4 / -4.7 |
| 2 MiB in small pieces | 205 / 204 / 207 | 8.0 / 7.6 / -1.7 |
| 2 MiB, multi-byte text | 157 / 162 / 166 | 1.8 / 1.2 / -3.9 |
| 2 MiB after 10 ms of server work | 203 / 189 / 224 | 17.2 / 15.4 / 7.3 |
| 2 MiB nested, two servers | 899 / 884 / 806 | 1.9 / 6.2 / -3.6 |
| 2 MiB with 64 × 64 KiB diagnostics | 252 / 251 / 190 | 1.9 / 1.7 / 1.5 |
| 8 MiB | 722 / 685 / 725 | 8.1 / 8.9 / 0.1 |
| 8 MiB, one string | 141 / 141 / 171 | 8.2 / 9.1 / 0.0 |
| 8 MiB, two servers | 1,026 / 1,071 / 1,014 | 8.5 / 8.9 / 1.0 |
| 16 MiB, over the maximum | not run | 17.3 / 14.7 / 4.9 |

Every judged row passes, and no judged row has a wait over 50 ms. Without a graph the p95 values are 14 to 25 ms, and 27 to 100 ms with the burst of diagnostics.

Typing p95 rises by 0.2 ms (first character) and 0.1 ms (next ones) with two 8 MiB replies, and by 1.2 and 0.4 ms with a steady 2 MiB reply. The limit is 2 ms. The first character under two 8 MiB replies took 85.8 ms in M7.

`delay40` is not judged. It adds 36 to 43 ms, as expected: **the client cannot shorten work that the server has already begun.** This decides the live results.

### Live servers

The larger increase of the p95 of completion and definition, in ms, limit 20. Each cell: C++ / C.

| Method | clangd, index off (IDE default) | clangd, index on | Pyright |
| --- | ---: | ---: | ---: |
| Outline | 5.5 / 5.4 | 5.6 / 6.7 | 0.4 |
| Workspace symbols | 0.9 / 0.2 | 0.6 / -5.9 | 0.3 |
| References | 5.7 / 5.5 | 5.9 / 6.6 | 15.6, but 21.7 in the set-aside run |
| References right after an edit | 6.5 / 0.8 | 0.2 / 6.8 | **48.0** |
| Incoming calls | 5.1 / 5.2 | 16.6 / **25.2** | **48.0** |
| Incoming calls right after an edit | 0.2 / 1.2 | **26.5** / **33.5** | **79.4** |

Rename stays within its latency limit everywhere except Pyright's incoming calls right after an edit (+48.7).

**Repeatable.** The complete run on the previous build, set aside because of its long ticks, had the same pattern. clangd exceeded the limit only for incoming calls with the index on, there by 25.9 to 40.5 ms, C++ without an edit included. Pyright exceeded it for the same methods and for plain references as well.

**Cause.** A server busy with a graph query answers the editor late. In a separate diagnostic run Pyright did not react to `$/cancelRequest` while it computed. It did react to its own file-based cancellation, which cut the wait to about 4 to 14 ms. That is not implemented, see the [review material](M8_3A_REVIEW.md#4-pyrights-file-based-cancellation).

### Graph ticks over 8 ms

The strict rule fails in all six sets. The timer removed the defect described [above](#long-graph-ticks), but not every long tick:

| UI thread | Count | Over 2 ms | Over 8 ms | Longest |
| --- | ---: | ---: | ---: | ---: |
| Graph ticks, graph on | 3,680,159 | 47 | 8 | 25.9 ms |
| Fixed slice, graph on | 304,250 | 39 | 9 | 18.2 ms |
| Fixed slice, graph off | 67,773 | 7 | 0 | 5.7 ms |
| Fixed slice, M7 without graph | 67,916 | 3 | 0 | 6.1 ms |
| Fixed slice, M7 unprotected | 31,244 | 5 | 1 | 13.7 ms |

- In none of the 84 candidate runs did a tick use more than 1.32 ms of processor time. The eight long ones came from eight different runs.
- The fixed slice is pure arithmetic without locks or calls into our code, and it is delayed in the same way. So the remaining delays need no work or lock of ours to happen.
- **What this does not show.** The eight ticks were not traced one by one, so it is not proven that none of them waited for a lock. A tick is also much shorter than the fixed slice, so the counts cannot be compared one to one. Long slices were seen only while graph work kept the machine busy. The load that the graph causes may therefore play a part. Windows is not established as the cause.

### Waits over 50 ms

All of them in the live runs were in rename. All but one began 40 to 73 ms *before* the measured command, while the name dialog opened. That takes 23 to 48 ms of UI processor time in every build. The exception was M7 without a graph.

| Rename right after an edit | clangd, four lanes | Pyright |
| --- | ---: | ---: |
| M7, no graph | 1 of 480 | 1 of 120 |
| Candidate, graph off | 8 of 480 | 0 of 120 |
| Candidate, references | 9 of 480 | **8 of 120** |
| Candidate, incoming calls | 4 of 480 | **4 of 120** |

- **clangd.** As frequent without graph requests as with them, so the graph is not the cause. The strict table still says `stall`, also for the four rows without a graph.
- **Pyright.** More frequent with the graph. Treat this as caused by it. Both methods fail for their latency anyway.
- **Candidate against M7, graph off.** 8 against 1 in this run. In the two earlier sets it was 2 of 600 against 0 of 600, and 0 of 320 against 3 of 320. Together 10 against 4 of 1,400. A small effect of the new transport on this dialog is neither shown nor excluded.

### Memory, limits and lifecycle

| Check | Result |
| --- | --- |
| Two 8 MiB replies at once, 12 times | +17.1 MiB private memory at the peak, about +1 MiB afterwards. Budget 24 MiB |
| Reply text in memory | At most 16,777,216 bytes, exactly the limit |
| Inbox while the UI thread stands still | 8,359,267 bytes of at most 8 MiB, 1,024 messages. All 3,512 messages arrived in order |
| Server that stops reading | Connection ended at 268,438,400 outgoing bytes (limit 256 MiB) |
| 20 cycles of pressure, cancellation and an editor request | 5.1 to 4.9 MiB private, 149 to 149 handles |
| Cancelling and closing | The ticket ends at once. Longest local stop below 1 ms, also with a blocked writer or a full inbox |
| After each harness run | No decoder thread left |
| Leak check | No unfreed block in the test process |
| Editor's own traffic | Identical messages with and without the graph, for all three kinds of synchronization. Identical event trace of 137 lines in M7, graph off and graph on |

### Regressions on `900b7bb`

| Suite | Result |
| --- | --- |
| Isolation tests, repeated 3 times | 1,094 checks pass |
| Core tests with toolchains, Spiderweb core | 2,152 and 1,724 checks pass |
| Editor tests with toolchains, `--documents` | 535 and 94 pass, 0 fail |
| `--spider-host`, `--spider-python`, `test-spider-debug` with GDB | 170 and 13 pass, exit 0 |
| `test-python`, `test-recovery`, `test-diagnostics`, `test-ide-views` | 190 pass, exit 0, exit 0, 39 pass |
| IDE without Spiderweb against M7, 25 measurements | All pass. Startup at most +7 ms, private memory at most +0.17 MiB. Edit p95 is 2 ms lower |
| Broker in `devcpp.exe` | Absent |

Not run again: the Python debugger widgets and the M8.2 typing script. The peer matrix covers typing.

## Coverage of the contract

| [Workload](M8_CONTRACT_TESTS.md#workloads) | Where | State |
| --- | --- | --- |
| 1 · Large, broken and late replies, slow peer, limits | `IsolationTests`: frames, slices, outbox, client, outcomes, memory. Peer matrix | Covered |
| 2 · Foreground commands under pressure | `IsolationBench`: completion, definition, rename, typing, two servers | Covered, except hover dismissal and navigation history in the real UI |
| 3 · Synchronization and invalidation | `IsolationTests`: fences, wire | Covered |
| 4 · Cancellation, crash, restart, teardown | `IsolationTests`: outcomes, fences, scheduling, teardown, cycles | Covered |
| 5 · Order of callbacks | `measure-isolation.ps1 -Trace`, `EditorTests` | Covered, with hover and code actions |
| 6 · Live servers | `measure-isolation.ps1 -Live`: C++, C, Python, index off and on | Run. **Some methods fail** |

## Limitations and risks

- **Servers that cannot be interrupted.** A method can only be admitted if the server's longest uninterruptible work on it stays well below 20 ms. This depends on the size of the project, and the fixture has only 42 source files.
- **Diagnostics behind a large reply** can come up to about 0.5 s later, because replies are read in portions.
- **`2m-delay10` and `16m-over-cap`** pass with less than 3 ms to spare.
- **Outline and workspace symbols right after an edit** were not measured. The product would wait 500 ms after input, the harness does not.
- **Hover dismissal and navigation history** were tested without graph pressure only. Hover and code actions under pressure were tested at the session, not in the UI.
- **Live runs** used one server and one project at a time. Memory and processor use of the servers were not recorded.
- **One machine**, on a hidden desktop. No manual check was made.
- **M8.3b must still supply** the limit of 4,000 sites a reply and the limits for each user action. The broker only takes the number of starts for a batch.

## Decisions for the review

**Nothing below is decided.** The contract says that failure on any required valid case closes the gate and requires an architecture review. The frozen matrix says that a failing method is not eligible for that provider. Whether a smaller set of methods could be enough is for the review. No additional timing exception is approved, and every requirement stays as it is.

| Topic | State | Details |
| --- | --- | --- |
| Shared transport | Needs its own implementation review, as the editor uses it even without a graph | [Section 2](M8_3A_REVIEW.md#2-shared-transport) |
| Pyright: file-based cancellation | Alternative. Short waits in probes, but a cancelled query starts again from nothing | [Section 4](M8_3A_REVIEW.md#4-pyrights-file-based-cancellation) |
| Separate language-server process | Alternative. Helped Pyright in probes, not clangd. Excluded by the approved design | [Section 5](M8_3A_REVIEW.md#5-a-separate-language-server-process) |
| Smaller queries, other ways to discover | Alternative within the approved design. Finds fewer callers | [Section 7](M8_3A_REVIEW.md#7-keeping-more-within-the-shared-server) |
| **Restricted method set** | **Proposed conservative fallback only** | [Section 6](M8_3A_REVIEW.md#6-proposed-conservative-fallback) |
| Graph ticks over 8 ms, waits in the rename dialog | Failed and open. No ruling, no exception | [Section 9](M8_3A_REVIEW.md#9-other-open-findings) |

The fallback is outline, workspace symbols and references on clangd, incoming calls on clangd only without the background index, and outline and workspace symbols on Pyright. An earlier version of this page recommended it. The probes made for the review weaken it: Pyright's workspace symbols grow with the project and took 33 ms with 150 modules, and incoming calls without the index see only open files. **No method is eligible today.**

None of the alternatives is implemented.

## To repeat

`tests/lazarus/measure-isolation.ps1` builds, runs and reports, its header explains the switches. The logs are local and ignored, in `third_party/out/m83/`: `gate/` holds the counted run, `wake-under-lock/` the set-aside one, `reg/` the regressions and `log/hashes.txt` the hashes of the builds.

## Repository consolidation · 2026-12-26

Consolidation audit verified local ancestry and live GitHub comparisons against
m8-wip ac1027bb3733595bacaa997f4ea00b721559da4f. The four proposed
retirements have zero unique commits. The operator approved retirement on 2026-12-26. All four local and origin branch refs were deleted after verifying the published archival tags.
All worktree directories were retained. The parallel, polish and integration worktrees were detached at their original tips.

| Branch | Tip | Commits behind m8-wip |
| --- | --- | ---: |
| m7-wip | c6f17685cbf4811e7e022c66e1bb1cc8f3b22772 | 356 |
| m8-parallel-dev | f6079303e621a938fa1e89b2ac70b53822b7a859 | 282 |
| lapis-ide-polish | 14674636d0a40f1d7e4b97ff32d623699d690770 | 110 |
| lapis-ide-integration | a90eebec26ac397c84f233e194adc7d0c35c10ed | 41 |

Published annotated tags archive/pre-m83a/{m7-wip,m8-parallel-dev,lapis-ide-polish,lapis-ide-integration,m8-candidate}
preserve these tips and the M8 candidate. The M7 approved baseline 789d3fd
remains on lazarus-migration and is an ancestor of m8-wip.

Preserve all worktrees, ignored outputs, logs and junction targets. The parallel
worktree has modified isolation tests and untracked test implementation. The
M8 worktree has two untracked sol-m82 notes. The original checkout and upstream
worktree also contain local changes. A supplementary snapshot of tracked
patches and untracked files is in the original checkout under
.worktrees/consolidation-preservation, with SHA256.txt. It does not replace the
original worktrees or ignored evidence. Other local M8.3a branches remain
preserved, including branches with commits outside m8-wip.

Retain master, modernization, lazarus-migration, m8-wip and
lapis-release-engineering. Release engineering is 16 commits ahead of the
audited M8 tip. Keep it separate through qualification. Afterwards review its
16 commits and artifact provenance, integrate on a separate branch, resolve
conflicts with explicit review, then rebuild and rerun affected release,
packaging, regression and M8.3a qualification on the resulting commit. Existing
evidence remains tied to its original commit. Any documentation commit also
requires fresh preparation under the qualification rules.

The M8.3a gate remains closed. No production graph traffic or M8.3b is
authorized. Follow M8_3A_QUALIFICATION.md for fresh preparation and trial.
Full campaigns require separate operator approval.
