# M8.3a · Language-server isolation

Work record and handoff. Branch `m8-wip`. Requirements: [baton](M8_3A_BATON.md), [architecture section 8](M8_ARCHITECTURE.md#8-scheduling-invalidation-and-safety), [isolation gate](M8_CONTRACT_TESTS.md#isolation-gate).

**The gate is closed until an independent review opens it. M8.3b is not authorized, and nothing in the product creates a graph request broker.**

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
| `Source/Lazarus/SpiderBroker.pas` (new) | Admission, scheduling, fences, cancellation, time limits and one outcome for each ticket. Replies are cut into items on a low-priority thread |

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

The third version is in the product. A graph request now leaves one clock tick later, up to about 16 ms and more on a busy machine. The editor's own messages are signalled as before, but after the lock is released.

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
