# Work notes: branch m83a-ticks

## 1. Slow graph ticks (done)

- Proven: one tick of 12.77 ms waited 12.72 ms for the lane's lock. A new test (`nowait`) stops a worker inside the lane: before the change the tick waited for it.
- Likely, not proven: the tick of 13.26 ms waited at the lock of the Free Pascal heap. The slow part was neither the lane nor the hand-over, an unchanged tick used the heap 10 to 20 times, and `rtl/inc/heap.inc` guards blocks freed by other threads with one lock. The decoder held such locks at a low priority.
- Change: no locks in `TGraphLane`, `TGraphMeter` and the decoder's queue. An unchanged tick takes nothing from the heap. The decoder scans at low priority and uses the heap at the normal one. Replies are freed on the decoder thread.
- `LspManager.Items` is new (index access without a copy).
- Diagnostic run (not qualification): 312,339 ticks, longest 1.11 ms, reading the lane at most 0.14 ms.

## 2. Pyright diagnostics (in progress)

- Cause in 1.1.414: `scheduleReanalysis` waits until 250 ms have passed since the last definition, declaration, type definition, documentSymbol, codeAction or didChange, and each of them restarts a waiting analysis. Every slice of 50 ms waits like that again.
- Probes: `third_party/out/m83/pyprobe` (not in git).
