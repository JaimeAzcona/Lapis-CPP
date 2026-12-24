# M8.3a · Language-server isolation

Work record and handoff. Branch `m8-wip`. Requirements: [baton](M8_3A_BATON.md), [architecture section 8](M8_ARCHITECTURE.md#8-scheduling-invalidation-and-safety), [isolation gate](M8_CONTRACT_TESTS.md#isolation-gate).

**The gate is closed until an independent review opens it. M8.3b is not authorized, and nothing in the product creates a graph request broker.**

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

**Counts and rules.** 40 attempts for each command, scenario and build in each of three rounds, 120 in all. Rounds alternate the order of the builds. Peer runs are alone on the machine. Up to four live configurations run at the same time, each with its own control in the same lane.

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

Limits, scenarios, reply sizes and counts did not change.
