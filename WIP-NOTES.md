# Worker 1 (framing, memory: I2, I3, I4, I10) - WIP, delete before merge

Complete on this branch, merged with 188333b. Isolation 1,098 checks and Core 2,048 checks pass on the final source. Delphi view of LspClient.pas unchanged (strip.py).

## State per finding (code complete; scratch tests before = 9dd8b2f, after = this tree)
- I2: `layouts` 248 checks: 49 failed before, 0 now. `callbacks` 42 checks (cancel, request, raise, pump, nested loss, Stop, Free): 19 failed before, 0 now, no leak. `refused` 47 checks: 6 before, 0 now.
- I3: Fram.lpr, every way to cut each stream in up to three pieces: 108 of 123 streams failed before, 0 now.
- I4: Est.lpr, estimate is 1.02 to 1.88 times the real heap (strings of a few hundred bytes full of \u escapes: 0.93 at worst). Inbox of real shapes: 126 to 182 MiB private before, 56 to 65 MiB now.
- I10: `late` 45 checks: 14 failed before, 0 now. Frame peak of a 100 MiB graph reply with its ID last: 100 MiB before, 64 KiB now.
- Watch against parser: Own.lpr, 300,000 valid and 300,000 damaged messages, no wrong owner or depth.
- No memory: `nomem`, each single allocation on the reader thread fails once: error, answer or end of the connection, never silence. Exception: if the RTL cannot allocate its own 40-byte exception record, the process ends (FPC, same before).

## Design decisions
- Snapshot of issued IDs is taken when the header ends (`Started`). fNextId by an interlocked read, graph by `LastOwed`.
- Exact error where the ID is certain. Parser rejects the text and ID not early: end all pending. Unknown integer ID: no-op. Empty body, `{}`, null ID, string ID, batch: end all pending.
- One graph request whose reply is of no use ends exactly (`SpoilSide`): the lane gets an empty text, so its ticket ends as invalid. `DropOwed` is only used when the owner is unknown.
- Rejected server request gets a JSON-RPC error -32603. Rejected notification: only `Rejected` + log.
- Unreadable header (`Content-Length: x`) only counts as malformed: IsolationTests requires that the next request survives.
- Single-quoted strings and names without quotes are refused; the parser would take them, no server writes them.

## Scratch (third_party\out\remediation-scratch)
b.sh (this tree) / bb.sh X out (base\ = 9dd8b2f). `Tr.exe layouts|callbacks|refused|late|dear`, `Tr.exe nomem "" "" 1 40`. X=-gh for heaptrc.

## Real messages (real.py, real2.py, Size.lpr: clangd and Pyright 1.1.414 from this machine, one file with 20,000 functions or uses)
| Message | Text MiB | Heap MiB | Estimate MiB | Share of 512 | Limit reached at |
|---|---|---|---|---|---|
| Pyright documentSymbol, 60,001 entries | 16.1 | 222 | 261 | 51% | 39,000 functions with two parameters |
| Pyright diagnostics, 20,000 | 6.1 | 78 | 92 | 18% | 111,000 |
| clangd documentSymbol, 20,001 | 5.4 | 73 | 87 | 17% | 117,000 |
| references, 20,001 (both) | 4.1 | 58 | 66 | 13% | 155,000 |
| clangd rename, 20,001 edits | 2.1 | 56 | 64 | 13% | 160,000 |
| completion (300 / 465), workspace symbol (300) | 0.1 | 1 to 1.4 | 1.3 to 1.7 | 0.3% | capped by the server |
clangd diagnostics stop at 20 errors. The 64 MiB text limit is never the first to be reached. Both servers write the ID or the method within the first two or three members, so the 8 MiB limit for an unknown owner never applies to them.

## Open for the lead
- `Content-Length: x` (unreadable) loses a message without ending requests, because IsolationTests.lpr:397 needs the request behind it to survive.
- DropOwed is still the empty stub here: a graph request whose owner is unknown stays owed until worker 3 is merged.
- `ILspSideLane.Receive` may now get an empty text (Size 0). TGraphLane handles it.
- The RTL ends the process if it has no memory for its own exception record. Not new.
