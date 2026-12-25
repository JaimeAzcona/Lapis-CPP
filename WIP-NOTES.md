# Work notes: branch m83a-ticks

## 1. Slow graph ticks (done)

- Proven: one tick of 12.77 ms waited 12.72 ms for the lane's lock. A new test (`nowait`) stops a worker inside the lane: before the change the tick waited for it.
- Likely, not proven: the tick of 13.26 ms waited at the lock of the Free Pascal heap. The slow part was neither the lane nor the hand-over, an unchanged tick used the heap 10 to 20 times, and `rtl/inc/heap.inc` guards blocks freed by other threads with one lock. The decoder held such locks at a low priority.
- Change: no locks in `TGraphLane`, `TGraphMeter` and the decoder's queue. An unchanged tick takes nothing from the heap. The decoder scans at low priority and uses the heap at the normal one. Replies are freed on the decoder thread.
- `LspManager.Items` is new (index access without a copy).
- Diagnostic run (not qualification): 312,339 ticks, longest 1.11 ms, reading the lane at most 0.14 ms.

## 2. Pyright diagnostics (done, values provisional)

- Cause in 1.1.414 (`scheduleReanalysis`): the analysis starts 250 ms after the last definition, declaration, type definition, documentSymbol, codeAction or didChange. Each of them restarts a waiting analysis, and every slice of it waits again. References, call hierarchy, hover, completion and `$/cancelRequest` do not restart it.
- Probes: definition, documentSymbol and codeAction every 50 or 200 ms or back to back kept all diagnostics away. References, prepareCallHierarchy, hover and completion did not (253 to 257 ms). 240 ms after each answer: 3 of 6 edits got none within 4 s. 250 ms and more: all did.
- Cancels cost nothing measurable and save a request that has not started (8 to 11 ms), so they stay.
- Change, only for a server with `NeedsPauses` (Pyright): after a change the graph waits for the diagnostics of all open documents, at most `Limits.DiagnosticsMs` (3000), and after every answer for `Limits.RestMs` (400). Other limits are unchanged. For Pyright this means at most 2.5 starts in a second instead of 4.
- New read-only hooks: `TLspSession.NeedsPauses`, `TLspSession.Undiagnosed`, `TLspDocuments.Count`.
- Tests: `IsolationTests pauses` (peer with `LAPIS_PEER_PAUSE`), `test-pyright-pauses.ps1` (real server).
- `IsolationMethods.pas` (another owner) must set `RestMs` and `DiagnosticsMs` to 0 where it sets `StartsPerSecond`, else `MethodTests pace` fails: it shows the starvation that the broker now prevents.

## Open

- `TransportTests i5` ("the process ends when the program does", cases 7 and 8, a chatty grandchild) hangs now and then. Built from `67b3ee0`, before this branch, it hangs as well: 4 of 10 calls. No graph request takes part.
- Locks that a tick still takes, in files of the transport worker: `TLspClient.SideOwed`, `TLspOutbox.Idle`, and those of a start (`SideRequest`).
- `TLspDocuments.Synchronized` takes an enumerator from the heap. Only a tick that could start work gets there.
