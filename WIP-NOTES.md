# Worker 3 (broker, documents): WIP notes. Delete before merge.

## State
All findings I9, I11, I12, I13, I14, I15, I19, I20 and SideAllowed are CODED.
- Compiles: LspClient, LspDocuments, LspSession, SpiderBroker, LspFrames (scratch build, private members opened).
- NOT compiled: LclMain.pas (needs -Target IDE and EditorTests).
- NOT run: the isolation tests, CoreTests, EditorTests, and the random stress (`W3.exe x`).
- After the last pacing edit (`Dec(Portion, ...)` in place of `:= 0`) the build passed, but part `p` was not rerun.

## Scratch results (W3.lpr, heaptrc on; before = 9dd8b2f, after = this tree)
| Part | Before | After |
|---|---|---|
| r: I12 receivers that raise, free the broker, nest | 11 failed | 0 failed, no leak |
| l: I11 DropOwed, 400 at random moments | 7 failed | 0 failed, no leak |
| s: I13, I19, SideAllowed | 7 failed | 0 failed, no leak |
| u: I14, I15 (127 of 3000 stuck before) | 4 failed | 0 failed, no leak |
| p: I9, pauses counted, not timed | interrupted, no result | 0 failed (before the Dec edit) |
strip.py: Delphi view of LspClient/LspDocuments/LspSession is the same as the base (run before the last pacing edit).

## Design and constants
- I9 (LspClient, PauseAfter + TReaderThread.Execute). Stored: 128 KiB portion, at most 32 pauses (~0.5 s).
  Dropped: 1 MiB, at most 8 (~0.13 s). A pause is 1 to 16 ms. The portion grows with the body, so size does not matter.
  HurrySide (after didOpen/didChange/didSave) ends pauses for graph IDs sent until then. Not at the keystroke:
  full speed there is what cost the UI thread time. Up to 4 owed replies can stand in a row. Typing is NOT measured.
- LspFrames: two read-only properties below InSideBody, BodyRoute and BodySize (worker 1's file, merge by hand).
- I11: optional interface ILspSideLoss.Lost, so other ILspSideLane classes still compile. Ticket ends goInvalid.
  Queued requests are withdrawn; sent ones get one cancel. fOwed is now TDictionary<Integer, Boolean> (True = told to stop):
  other workers may use only Count/Clear/Free or SideOwed. The constructor line changed too.
  A reply that never comes: only DropOwed or the end of the connection clears it. Four of them hold that server (ghOwed).
- I12: Guard/Unguard. CancelAll gives every ticket its outcome, then raises the first exception again. BeginBatch opens
  the batch even then. The destructor finishes cleanup and sends the exception to OutputDebugString.
- I13: TLspDocuments.Save and LspFilesChanged advance LspMutations. Workspace Revision is untouched.
  LclMain calls: SaveEditor (file without a session), CheckDiskChanges (reload, before the prompt), RefreshPythonFolder.
- I14: Flush re-arms the timer only when congested. I15: FlushAll returns False, except for lcNone.
- I19: SideCancel tells the server once. I20: OwedIds copies under the lock.

## Known gaps
- LclGit.pas (not owned): TGitWorker.Done should call LspFilesChanged when FWorktree. Open files are covered, closed ones not.
- Not seen: closed files changed outside, in-place writes to closed .py files, external tools, terminal, failed builds,
  a clean open file whose reload keeps failing.
- An own save of a .py file in a watched folder counts again 0.4 to 2 s later, through the watch.

## Next steps
1. In third_party\out\remediation-scratch: b.sh and W3.lpr use the scratchpad path in `S=`; run prep.py, then
   `bash b.sh W3.lpr new` and W3.exe with p, then x. Parts r l s u once more.
2. scripts\build-lazarus.ps1 -Target Isolation, then Core, IDE and EditorTests (hidden desktop).
   Watch TestPacing: it needs at least 64 ms for 8 MiB.
3. Rerun strip.py. Then replace this WIP commit's notes with the final report.
Original scratch folder: C:\Users\jazco\AppData\Local\Temp\claude\s\597684310182\scratchpad\w3
