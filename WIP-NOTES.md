# Worker 5 · stage 2 · review of the merged result

Base of this stage: `m83a-integration` at 4e5c3d3, merged by fast-forward. Delete this file before merging.

Rules: no product edits, no push, no full suite, no performance measurements.

## State

1. The six tests that failed on 4e5c3d3 were wrong, not the product. Corrected and recorded in `TransportTests.base.txt`: on 9dd8b2f every must fails, on 4e5c3d3 all pass, twice each.
2. The whole diff of `Source` is read.
3. `tests/lazarus/TransportAttack.pas`: ten tests that combine faults (lost, search, bodies, stuck, start, zero, reuse, number, wild). There "must" fails on 4e5c3d3. Left out on the base with `-dBASE`.

Helper: `third_party/out/remediation-scratch/build.sh <source root> <out> [-dBASE]`. The base source lies next to it in `base`.

## Proven on 4e5c3d3

- `number`: `System.PInteger` points to 16 bits in FPC, so a caller gets request numbers modulo 65536. Older than M8.3a.
- `start`: any reply for nobody before the answer to `initialize` ends the healthy server, without a restart. New: on the base such a message was ignored.
- `reuse`: `fGaveUp` is never cleared. Not reachable in the product, which uses each client once.
- `zero` (note): a server that ends with code 0 while its child has the pipes is not noticed as long as the requests fit into the pipe.
- `lost` (note): a reply with an ID that was never given out ends nothing.

## Only read

- A new clangd that failed once at the start runs without the option, and `ReferencesNote` then warns from 285 uses on.
- A lost reply also ends requests that are still in the queue and will be answered.
- Pyright runs in one thread and reads nothing while it computes. If that takes longer than the stall limit while an edit over 4 KB waits, a working server is ended. Not tried with the real server.
- Not counted as changes on disk: files written by external tools, builds and CMake, and closed files outside of the watched folders.

## Proposed fixes, as text

- `number`: declare `PRequestId = ^Longint` in LspSession and use it for every `RequestId` parameter. 20 places say `System.PInteger`.
- `start`: `FailPending` leaves out editor requests until the first reply of the connection has arrived. A lost answer to `initialize` still ends by the 10 s limit, as before.
- `reuse`: `fGaveUp := False` in `BeginIO`.
- Unknown ID: in `TClientFramer.Frame` and `Refuse`, an ID of 0 or above the last one given out counts as "names nobody".

## Runs on 4e5c3d3, unchanged product source

Attack tests twice in full, `wild` three times: 84 of 84 keep pass, 6 must fail (start 4, reuse 1, number 1). The heap does not grow between seeds.
