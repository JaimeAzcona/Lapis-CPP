# Worker 3 (broker, documents): notes. Delete before merge.

## State
I9, I11, I12, I13, I14, I15, I19, I20 and SideAllowed are coded and tested as below. Ready for the lead's review. 188333b is merged.

## Results on this tree (before = 9dd8b2f)
| Run | Before | After |
|---|---|---|
| W3 r: I12 receivers | 11 failed | 0 failed |
| W3 l: I11 lost replies, 400 at random moments | 7 failed | 0 failed |
| W3 d: DropOwed on queued requests, lanes and receivers that raise, pump, free broker or client | 9 failed (part that compiles) | 0 failed |
| W3 s: I13, I19, SideAllowed | 7 failed | 0 failed |
| W3 u: I14, I15 | 4 failed | 0 failed |
| W3 p: I9, pauses counted | no result | 0 failed |
| W3 x: random, 2 x 25 s, twice | not run | 0 failed. Few tickets got an answer: 56 of 1,023 and 63 of 963 with the timer, 8 of 1,307 and 10 of 1,242 without. The rest ended otherwise, mostly cancelled or stale |
heaptrc: no unfreed block in any run after the change.
- `build-lazarus.ps1 -Target Isolation`: 1,098 passed, pacing 47 passed. Run again after the last code change.
- `-Target Core`: 2,048 passed. `-Target IDE`: builds, LclMain and LclGit included.
- EditorTests on the hidden desktop (editor.ps1, no toolchains): exit 0, 457 PASS, no FAIL, no SKIP.
- strip.py: the Delphi view of LspClient, LspDocuments and LspSession is unchanged.
Core and IDE were run before the last one-line pacing change, Isolation and EditorTests after it.
Not tested: the LspFilesChanged calls in LclMain and LclGit (compiled and read only), typing.
Scratch: third_party\out\remediation-scratch (prep.py, `bash b.sh W3.lpr new|base`, out-new\W3.exe <parts>).

## Design and constants (proposed, not approved)
- Pauses: SidePortion 128 KiB, SidePauses 32, SideDropPortion 1 MiB, SideDropPauses 8. Carry into the next body is one pause at most.
- HurrySide (after didOpen/didChange/didSave) ends pauses for graph IDs sent until then. Not at the keystroke.
- DropOwed: own state first (withdraw or one cancel, settle), then the lane with local variables only. Every ID ends,
  then the first exception of a lane is raised again. TGraphLane itself never raises and calls no receiver.
  Tickets end with goInvalid in the next tick.
- A graph ID is used once, also when the outbox refuses the request (LastOwed may have named it already).
- LspFrames: two read-only properties below InSideBody, BodyRoute and BodySize (worker 1's file).
- CancelAll gives every ticket its outcome, then raises the first exception again.

## Known gaps
- Four graph replies that never come hold that server (ghOwed) until its connection ends. Options are in the report.
- Not seen: closed files changed by external tools, the terminal or in-place writes to closed .py files, failed builds,
  a clean open file whose reload keeps failing.
- An own save of a .py file in a watched folder counts again 0.4 to 2 s later, through the watch.
