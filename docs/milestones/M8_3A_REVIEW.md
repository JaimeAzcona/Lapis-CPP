# M8.3a · Material for the architecture and implementation review

**The isolation gate is closed.** On 2026-12-24 the operator kept it closed and asked for an independent review of the architecture and of the implementation before anything is decided. This page collects what that review needs.

- **Nothing here is decided.** The [restricted method set](#6-proposed-conservative-fallback) is the *proposed conservative fallback*, not an architectural decision.
- **None of the alternatives is implemented.** M8.3b is not authorized.
- **All requirements stay as they are.** No additional timing exception is approved, and the M8.2 exceptions do not apply. All failed measurements are kept in the [results](M8_3A_RESULTS.md).

**In short**

1. The shared transport and the broker do their part. Nearly all of the remaining delay arises inside the servers ([section 3](#3-where-the-remaining-delay-arises)).
2. **Pyright** works on one request at a time. With its file-based cancellation, no attempt in the probes took longer than 14.3 ms. A separate process avoided it too, for 240 to 520 MiB more memory.
3. **clangd** is a different problem. A separate process did *not* help there. The cause is not known.
4. The cost depends on the *symbol* as much as on the method. Many small queries stay within a few milliseconds.
5. The fallback costs more than it seems. Read [what becomes unavailable](#what-becomes-unavailable) before choosing it.

## 1. Review targets

| What | Commit |
| --- | --- |
| Base: accepted M8.2 with its verification record | `2a4075a` |
| **Implementation to review** | `900b7bb`, as the range `2a4075a..900b7bb` |
| Its steps | `20fc384` transport and broker, `90bd5a9` matrix and harness, `17bc1cf` pacing and memory, `44f2c73` harness only, `900b7bb` timer wake-up |
| Results and handoff | `50d9697` |
| Unmodified control, M7 | `789d3fd` |
| This page | Named in the [baton](M8_3A_BATON.md#review-target-commits) |

```powershell
git diff 2a4075a 900b7bb -- Source
```

Later commits change only documents. To repeat the checks: `scripts/build-lazarus.ps1 -Target Isolation` runs the 1,094 isolation checks without opening a window. `tests/lazarus/measure-isolation.ps1` runs the frozen matrix on a hidden desktop.

**Two reviews are needed.** The transport (section 2) is already in the editor's path, even without a graph, so it needs its own verdict. The architecture (sections 3 to 9) can be judged separately.

## 2. Shared transport

[What changed](M8_3A_HANDOFF.md#what-changed) and [all limits](M8_3A_HANDOFF.md#limits) are in the handoff. This table says what is claimed, where to look and what supports it.

| Claim | Where | Evidence |
| --- | --- | --- |
| **Correctness.** Any fragmentation gives the same messages. A reply's owner is known before it is parsed | `LspFrames`: `TLspFramer.Feed`, `ReadEnvelope`. `LspClient`: `TClientFramer.Route` | `TestFrames` (113 checks), `TestOutcomes` (185) |
| **Bounds.** Every queue has a limit, and nothing valid from M7 is refused | `TReaderThread.Post`, `TLspOutbox`, `TGraphLane`, `TGraphDecoder` | `TestClient`, `TestMemory`. Peaks in the [handoff](M8_3A_HANDOFF.md#memory-limits-and-lifecycle) |
| **Order.** Editor messages keep their order. A graph frame leaves only when no editor frame waits | `TLspOutbox.PopItem` | `TestOutbox`, `TestWire`: identical messages with and without the graph for three kinds of synchronization |
| **Cancellation.** Each ticket ends once. An unsent request is taken back, a sent one is cancelled ahead of the editor's message | `PreemptSide`, `SideCancel`, `TGraphLane.Preempt` | `TestFences` (82), `TestScheduling` (121) |
| **Nothing old is published** | `TLspSession.Lease`, `LspMutations`, `DocumentRevision`, checks in `TGraphBroker` | `TestFences` with edits, a crash, a restart, reused IDs and closed tabs |
| **Closing never waits for the server or the graph** | `TLspClient.Stop`, `TReaderThread.Close`, `TGraphDecoder.Retire` | `TestTeardown`, and `TestClient` with a full inbox and a blocked writer |
| **The editor's callbacks are unchanged** | `DispatchMessage`, `Unpend` | Identical event trace of 137 lines in M7, graph off and graph on |

### What changes in the editor without a graph

- An invalid, too large or too deeply nested reply now ends its request with an error. In M7 the command stayed busy until Escape.
- The reader stops when 8 MiB or 1,024 messages wait for the UI thread. The server then waits too.
- Above 16 MiB of unsent data, edits are held back and requests are refused. Above 256 MiB the server process is ended and the session restarts as after a crash.
- The output pipe of the server has 1 MiB instead of the system's default.
- In the comparison with M7, all 25 measurements of the IDE without Spiderweb pass.

### Points to challenge

The author found these by reading the code again. None has failed a test.

1. **A silent case remains.** For a reply over 256 MiB, the client looks for the ID in the first 16 KB only. If it comes later, the reply is dropped *without* an error, and the command waits until it is cancelled. The pinned servers write the ID first.
2. **Writer thread.** If its wait for work fails (`WAIT_FAILED`), it ends without notice. The connection then looks alive until it is stopped or reaches the hard limit.
3. **Hard limit.** Is ending the server right at 256 MiB, and is it right that it uses the session's crash budget?
4. **Pauses.** Only an editor *request* ends the pauses while a graph reply arrives. An edit does not. Diagnostics behind an 8 MiB reply can come about 0.5 s later.
5. **Locks.** Check the order of the locks in client, lane, decoder, outbox and reader. The lane is meant to be called outside the client's own lock.
6. **Lifetime.** The reader can outlive the broker. Check that the lane, held as an interface, covers every such path.
7. **Delphi.** Its branches are kept but were not compiled.

## 3. Where the remaining delay arises

The harness recorded when each request was queued, written and answered. This table gives the time from *written* to *first byte of the answer* for completion, p95 in ms, from the counted run.

| Server | No graph | References | Incoming calls | After an edit: no graph | References | Incoming calls |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| clangd, C++, index on | 16.3 | 14.7 | 38.0 | 16.7 | 18.9 | 61.6 |
| clangd, C, index on | 11.1 | 10.9 | 35.1 | 12.9 | 21.7 | 57.2 |
| clangd, C++, index off | 14.7 | 17.0 | 20.5 | 15.0 | 24.2 | 19.9 |
| Pyright | 2.2 | 19.8 | 59.8 | 13.4 | 63.8 | 96.6 |

- **The increase is inside the server.** Priority in the client cannot shorten work that the server has begun.
- **Pyright** delays every command, because it handles requests one after the other.
- **clangd** delays mainly completion. With incoming calls under way, definition still takes under 1 ms without an edit. References delay it to about 7 ms, within the limit.
- **One exception.** With C, index on and incoming calls after an edit, the wait before *writing* also reached 15.6 ms at p95. This is not explained.
- **Steps of about 16 ms.** The visible time to the popup clusters near 15.5, 31 and 47 ms. A small extra delay in the server can therefore cost one whole step on screen.

### Additional probes for this review

Sections 4 to 7 use new probes from 2026-12-24. They talk to the pinned servers directly, from a script, without the IDE. **They are diagnostic. They do not replace gate measurements and pass nothing.**

- Python projects with 40 and 150 generated modules that all use one *hub* function. A second function is *rare*: called once.
- A C++ project with 42 files and a hub called in about 3,600 places.
- 6 to 60 samples for each value, on one machine. With 6 samples, p95 is the maximum.

The script and its output are local, in `third_party/out/m83/review/`.

## 4. Pyright's file-based cancellation

**Mechanism.** Pyright takes an option at start: `--cancellationReceive=file:<name>`. To cancel request 7, the client creates `%TEMP%\python-languageserver-cancellation\<name>\cancellation-7.tmp`. While it computes, Pyright looks for that file, at most once every 5 ms, at its cancellation checks. The standard `$/cancelRequest` waits in the pipe until the computation has ended, which is why it does nothing here.

**Does it address the contention?** In the probes, yes:

| Completion right after a hub query, ms | 40 modules | 150 modules |
| --- | ---: | ---: |
| No graph, p95 | 9 to 30 | 11 to 20 |
| Graph query running, not cancelled, p95 | 483 to 632 | not run, the query takes about 1,500 |
| Cancelled with `$/cancelRequest`, p95 | 477 to 610 | not run |
| **Cancelled through the file, p95** | **8 to 14** | **9 to 10** |
| Cancelled through the file, longest | 14.3 | 13.0 |

**The catch.** A cancelled query showed no lasting progress. Asked again, it took as long as before: 422 to 460 ms with 40 modules, 1,499 to 1,527 ms with 150. A user who keeps working may never see a hub's result. The five-second limit for a request also comes into reach in larger projects.

| Question | Finding |
| --- | --- |
| Supported? | Not part of the protocol. Whether Pyright documents or promises it was not checked. It is what [Pyright's own VS Code extension](https://github.com/microsoft/pyright/blob/1.1.414/packages/vscode-pyright/src/cancellationUtils.ts) uses in 1.1.414, so it is maintained, but it can change in any version |
| Effort in the client | Small: one option at start, a random folder, one file for each cancelled request, and cleaning up. The server does not delete the client's files, and it leaves some of its own in the folder |
| Affects the editor without a graph? | **Yes.** The option applies to the whole connection from its start, and the design forbids restarting a server just to open Spiderweb. So every Python session would use it, and the editor's own cancellation needs testing again |
| User-selected Pyright | The IDE accepts any `langserver.index.js`. An older or different one may ignore the option. The client would need a check that cancellation really works, and otherwise fall back |
| Risks | A temporary folder that cannot be written or is cleaned meanwhile. File creation on the UI thread. Folders left behind by a crash. Another program of the same user could cancel requests, but gains nothing else |
| Does it guarantee 20 ms? | **No.** It depends on how often Pyright checks. Very large single files or heavy type inference were not tested |

**Still to prove, in the test harness only:** the full live matrix with it, projects with several hundred modules and large files, editor cancellation, an unwritable folder, and Pyright versions other than the pinned one.

## 5. A separate language-server process

A second process would answer the graph, while the first serves only the editor. **The approved design excludes this:** [section 5 of the architecture](M8_ARCHITECTURE.md#5-building-global-without-a-second-language-index) rules out "server clones". It needs a design decision.

**Benefit, measured.** Completion p95 in ms while a hub query runs:

| | No graph | Same process | Second process |
| --- | ---: | ---: | ---: |
| Pyright, references after an edit | 10.7 | 507 | 17.3 |
| Pyright, incoming calls after an edit | 20.5 | 632 | 9.1 |
| clangd with index, incoming calls, two rounds | 14.1 and 14.6 | 18.4 and 20.0 | **18.6 and 19.1** |

**It solves Pyright's problem and does not touch clangd's.** Unlike cancellation, it also lets a long Pyright query finish while the user works.

| Cost | Pyright, 40 modules | clangd, 42 files |
| --- | --- | --- |
| Memory of the second process | 241 MiB at start, 522 MiB after hub queries. A single server reached 768 MiB with 150 modules | 148 MiB with index (peak 232), 70 MiB without (peak 155) |
| Start | About 1 s | About 0.6 s |
| Repeated analysis | About 0.5 s of processor time for each edit followed by a hub query, on top of the editor's own analysis | 2.7 s of processor time at start when index files exist. Building them took 42 s, spread over 8 s |
| Index files | None | Both processes would use the same files on disk. Whether two may write them at once is not checked |

**Synchronization is the larger cost.** One session per language and root is assumed today. A second one needs:

- its own document versions, with every unsaved buffer sent twice
- diagnostics from it dropped, so that none appears twice
- fences that tie a result to the *editor's* text, although another connection produced it
- its own start, crash, settings and shutdown handling, and a rule for when it starts and stops
- a new isolation matrix, because two busy processes still share the processor

It helps the graph only while it runs. Starting it on demand and ending it when Spiderweb closes would limit the memory to that time.

## 6. Proposed conservative fallback

**Status: a proposal for the review, not a decision.** It contains only methods that passed their latency limits in the counted run:

| Method | clangd, index off (default) | clangd, index on | Pyright |
| --- | --- | --- | --- |
| Outline | yes | yes | yes |
| Workspace symbols | yes | yes | yes, **but see below** |
| References | yes | yes | **no** |
| Incoming calls | yes | **no** | **no** |

**The author's own objections:**

- **Pyright's workspace symbols may not hold in larger projects.** They passed with 42 files. In the probes one request took 11 ms (p95 21) with 40 modules and **33 ms (p95 53) with 150**. Pyright delays the editor by that long. They need a size limit or must go.
- **Incoming calls without the index find very little.** They see only open files ([section 8](#8-clangds-background-index)).
- **The set lacks methods that the design needs.** Definition, declaration, preparing a call hierarchy and outgoing calls were never in the matrix, so they are not admitted either.
- The open rulings on [long ticks and the rename dialog](#9-other-open-findings) affect these methods as well.

### What becomes unavailable

Planned capabilities are those of the [architecture](M8_ARCHITECTURE.md), sections 4 to 6 and 12. The structural graph of M8.2 is not affected.

| Planned capability | C and C++ | Python |
| --- | --- | --- |
| Symbols inside a file, containment | Open files only, as clangd refuses others | Available |
| Symbol search as a starting point | Available | Small projects only |
| Who uses this symbol (references) | Available. Without the index, open files only | **Unavailable** |
| Who calls this function (possible calls) | With the index **unavailable**. Without it, open files only, and only once *preparing* is qualified | **Unavailable** |
| What this function calls | **Unavailable** until measured | **Unavailable** until measured |
| Validated relationships | **Unavailable** until definition or an equal check is measured | **Unavailable** |
| **Impact**, default mode | **Empty**: it accepts only validated relationships | **Empty** |
| Impact, candidate mode | From references only | **Empty** |
| **Trace Path** | As Impact. Steps through reported calls are missing | **Empty**, except structure |
| **Local** depths 1 to 6 | Incoming through references. No outgoing | Containment only |
| Four reported hops (M8.4) | Not through call hierarchy with the index. A chain of references and outlines is untested | **Unavailable** |
| Inheritance, includes, imports (M8.5) | Not decided here. Methods not measured | Same |

Two consequences for the plan:

- **M8.3b requires a validated reference for every enabled language.** Python cannot meet that with this set, so Python would keep only structure, outlines and search.
- **Impact and Trace are required before release.** With this set they cannot work for Python and are incomplete for C and C++.

If definition and outgoing calls qualify, forward relationships return in both languages. The probes below suggest that they are cheap.

## 7. Keeping more within the shared server

One request, alone on Pyright, in ms. *After an edit* means 0.6 s after a change to the hub module, longer than the broker's quiet time. Values are p50 / longest.

| Query | 40 modules, unchanged | 40, after an edit | 150, unchanged | 150, after an edit |
| --- | ---: | ---: | ---: | ---: |
| Outline of a closed file | 0.8 / 4.4 | 2.6 / 8.5 | 0.6 / 1.7 | 1.3 / 1.7 |
| Definition | 0.4 / 0.6 | 1.0 / 1.2 | 0.4 / 0.5 | 1.0 / 1.7 |
| Prepare a call hierarchy | 0.3 / 0.9 | 1.1 / 2.2 | 0.4 / 0.7 | 1.0 / 1.4 |
| Outgoing calls, small function | 0.4 / 1.1 | 1.4 / 1.7 | 0.5 / 3.6 | 1.4 / 1.6 |
| Uses within one file (`documentHighlight`) | 0.5 / 7.8 | 1.2 / 3.0 | 0.4 / 0.4 | 1.3 / 3.5 |
| References, rare symbol | 0.7 / 1.2 | 6.0 / 8.0 | 3.2 / 8.2 | 7.3 / 11.5 |
| Incoming calls, rare symbol | 4.9 / 7.0 | 9.8 / 12.5 | 14.6 / 19.0 | 20.4 / 21.7 |
| Workspace symbols | 10.6 / 20.7 | 12.2 / 36.7 | 32.9 / 52.5 | 28.6 / 36.6 |
| **References, hub** | 12.7 / 25.1 | **518 / 610** | 41.4 / 46.0 | **1,523 / 1,666** |
| **Incoming calls, hub** | 18.4 / 36.6 | **434 / 505** | 64.5 / 89.5 | **1,425 / 1,529** |

On clangd with the index, completion behind outline, `documentHighlight`, preparing, outgoing calls or *rare* incoming calls was not slower: p95 14.7 to 15.5 ms, against 14.1 to 14.6 without a graph.

| Idea | What it could save | Limit |
| --- | --- | --- |
| **Forward discovery.** Outline, then outgoing calls and definitions from the function in focus. Callers appear as files are explored | Local, Trace and partly Impact, in both languages. Each of these steps took under 10 ms | Finds callers only in explored files, which must be shown as a gap. Large functions not tested |
| **References only for rare symbols.** Count first, in our own bounded text search, how many files contain the name | References in Python for most ordinary symbols | A text count estimates, it does not guarantee. One hard file can still take long. Prefer references to incoming calls, which grow with the whole project |
| **Uses within one file** | Relationships inside the open file | Not in the approved capability table, so it needs its own probe |
| **References in place of incoming calls** on clangd with the index | Callers, with the owner taken from the outline or from clangd's `containerName` | Gives a use, not a call. Outlines need open files |
| **Wait longer after typing** | Fewer collisions | **Does not shorten the hold.** After an edit the first hub query pays for the new analysis, whenever it starts |
| **Query only while the graph has the focus** | Fewer collisions | Same. The gate deliberately creates the collision, and that requirement stands |
| **Measure the server and stop a slow method** | Protection in unusual projects | Learns only after one long hold. A quick answer before an edit (13 ms) predicts nothing about the next one (518 ms) |
| **Ask for fewer results** | Nothing | The server computes everything before it answers |

**Conclusion.** Scheduling alone makes collisions rarer, not shorter. Only smaller queries, a cancellation that works, or another process shorten them. Smaller queries need no departure from the approved design.

## 8. clangd's background index

- **The index decides what there is to find.** It is off by default in Lapis++. Without it, incoming calls of the hub returned 0.9 KB in the probe, with it 684 KB. References gave 0.4 KB and 196 KB. The first set of [probes for M8.0](M8_PROBES.md) also got no incoming calls from unopened files without it.
- **So the proposed rule keeps the method where it finds little and removes it where it is useful.** "Incoming calls only without the index" is safe, but close to having none.
- **References pass with the index,** in both languages and also after an edit. They cover the same places, without saying which of them are calls.
- **The size of the answer matters.** A rare symbol's incoming calls had no visible effect. A limit by number of references is worth testing, as in section 7.
- **The cause is open.** Only completion suffers, and a second process suffers equally. That speaks against one queue or lock inside clangd, and for something the processes share, such as processor or memory load. It is not proven.
- **An unexplained difference.** The probe shows an increase of 4 to 6 ms, the IDE 17 to 34 ms, and up to 41 ms in the set-aside run. The IDE also cancels the query, and it draws in steps of 16 ms.

**Suggested next measurement:** clangd can write its own trace of what it does (`CLANGD_TRACE`). Together with the harness it should show where completion waits. It needs no change to the product.

## 9. Other open findings

### Waits over 50 ms in rename

[Data](M8_3A_HANDOFF.md#waits-over-50-ms). While the name dialog opens, the UI uses 23 to 48 ms of processor time in every build, M7 included, and sometimes exceeds 50 ms.

- **clangd:** 8 of 480 with the graph off, 13 of 960 with it on. Not caused by the graph.
- **Pyright:** 0 of 120 with the graph off, 12 of 240 with it on. Treated as caused by it.
- **Transport:** with the graph off, 10 of 1,400 against 4 of 1,400 in M7, over three sets. An effect is neither shown nor excluded. **This belongs to the transport review,** because it would affect users without a graph.
- **Next:** many more openings of the dialog, M7 and candidate in turn, without any server work. Opening it faster is outside M8.3a.

### Graph ticks over 8 ms

[Data](M8_3A_HANDOFF.md#graph-ticks-over-8-ms). 8 of 3,680,159 ticks, up to 25.9 ms. **The requirement is failed.**

- No tick used more than 1.32 ms of processor time. A fixed piece of arithmetic was delayed in the same way.
- It is not proven that no lock was involved, and Windows is not established as the cause.
- **Next:** record the time of each step inside every tick, which needs no special rights. A kernel trace would settle it but needs administrator rights and the operator's consent.

### Verification gaps

| Gap | Why it matters |
| --- | --- |
| Definition, declaration, preparing, outgoing calls, type hierarchy, links as graph requests | Planned for M8.3b and M8.5, never in the matrix |
| Outline and workspace symbols right after an edit | Part of the fallback, measured only without an edit |
| Projects larger than 42 files in the IDE | The probes show that Pyright's times grow with the project |
| Hover dismissal and navigation history in the UI under pressure | Named in the contract, tested only without a graph |
| Live servers for two projects or two languages at once | Tested only with the test peer |
| Memory and processor time of the servers in the live runs | Not recorded |
| Long sessions | The longest lifecycle test has 20 cycles |
| A second machine, a visible desktop | One machine, hidden desktop. No manual check |
| Python debugger widgets, M8.2 typing script | Not run again |
| `measure-isolation.ps1 -Report` ends with exit code 0 when rows fail | Read its output, not its exit code |

## 10. Options side by side

| | Pyright | clangd, incoming calls | Departs from the design | Cost |
| --- | --- | --- | --- | --- |
| **A.** File-based cancellation | Holds of at most 14 ms in the probes. Hub results only when the user pauses | No effect | Yes: non-standard option for every Python session | Small code, lasting care for each Pyright version |
| **B.** Separate process | No visible hold, long queries can finish | No benefit measured | **Yes: "server clones" are ruled out** | 240 to 520 MiB for Python. A second synchronization |
| **C.** Smaller queries, forward discovery | Under 12 ms, except incoming calls and workspace symbols | Possible replacement through references | No, apart from `documentHighlight` | New policy and more measurements. Fewer callers found |
| **D.** Conservative fallback | Outline and search | None with the index | No | Impact and Trace largely lost |

They can be combined. **The author's suggestion, for the review to accept or reject:** examine C first, because it needs no departure. Add A for hub queries that the user explicitly asks for. Keep B for the case that A fails. Keep D as the fallback. Trace clangd before choosing anything for its incoming calls.

## 11. Unresolved decisions

| # | Decision | Who |
| --- | --- | --- |
| 1 | Is the shared transport accepted for the editor, with or without changes from section 2? | Implementation review |
| 2 | Which options may be tried **in the test harness only**, with which limits agreed beforehand? | Architecture review, then operator |
| 3 | May the client depend on a non-standard option of Pyright, for every Python session? | Architecture review, then operator |
| 4 | Does the ban on server clones stand? | Architecture review, then operator |
| 5 | Is Spiderweb useful enough if callers are found only in explored files, or not at all for Python? | Operator |
| 6 | Which methods must be in the matrix before M8.3b, and at which project sizes? | Architecture review |
| 7 | What evidence would settle the long ticks and the rename dialog? Is a kernel trace wanted? | Implementation review, then operator |
| 8 | Is the fallback adopted, changed or dropped? | Operator, after the review |

The gate opens only if the review finds the required cases passing or changes the architecture so that they no longer arise. Until then nothing in the product may send a graph request.
