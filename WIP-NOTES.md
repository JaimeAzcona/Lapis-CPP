# Worker 2 (lifecycle), finished. Delete this file before the merge.

I5, I6, I7, I16, I17, I18 are coded and tested. Probes: `third_party\out\remediation-scratch\probe`
(ignored by git, results in its *.txt): `ClientW2.lpr`, `SessionW2.lpr`, `PeerW2.pas`, `build.ps1`, `run.sh`.
`outbase*` is 9dd8b2f, `outold*` is c45fcb9, `*fast` has 600 ms instead of 60 s of healthy time in a scratch copy.

## Changes since c45fcb9
- Restarts: at c45fcb9 a server that stalls after 60 s of idle readiness restarted without end (16 starts in 40 s,
  scaled). Now an end for a stall never refills the budget (`Starved`), and all time without progress is left out
  of the healthy time (`LostTime`, was QuietTime). 4 starts, also with the real limits.
- Launcher: a process that ends with 0 no longer counts as a crash. The pipes then decide, as before the change.
- LogLock is not freed at exit while a thread of a connection may still run (`Connected`).

## Results
- Isolation 1,098, Core 2,048, EditorTests 457 PASS lines, exit code 0 (hidden desktop). IDE target not built.
- Details are in the report to the lead.

## Known limits
- A server that closes its input while a child process still holds it shows only as a stall.
- A server that ends with 0 unasked while another process holds its output is noticed only as a stall.
- Input that fits the 4 KB pipe counts as taken.
- Crashes with 60 s of healthy time between them still restart without end, as in M8.2.

## Merge notes
- fOwed of 188333b was not merged here. `BeginIO` calls `fOwed.Clear`, which both types have.
- New client surface: Poll, OnBusy, Stalled, Failing, LostTime, Starved, LspPollMs, LspStopLimit. New outbox:
  Server, OnQueued, Wrote, Written, Crowded; PopItem can return wrAbandoned.
- TWriterThread.Execute is separate for FPC and Delphi. CancelPipeIO moved up next to it.
