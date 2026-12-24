# Worker 2 (lifecycle), work in progress. Delete this file before the merge.

Tip compiles. Isolation tests pass on it: 1,098 checks (`build-lazarus.ps1 -Target Isolation`, one run).
They do NOT cover the new paths. No probe of my own has run, no before/after measurement exists.
EditorTests, Core and IDE targets were not built. Delphi view of LspClient/LspSession is unchanged (`delphi.py`).

## State per finding (all: code written, new behaviour UNTESTED)
- I5: `TLspClient.EndThreads` repeats Terminate + CancelSynchronousIo until both threads end. Plain waits, no
  TThread.WaitFor, so nothing is dispatched inside Stop. Bound: Stop = TimeoutMs + 5000 ms (LspStopLimit).
  IDE exit: `TClosingServers.Destroy` ends all servers side by side, 5000 ms in total. A thread that outlasts it:
  client, thread and handles are leaked on purpose (`FreeInstance`, `fGaveUp`), Launch then refuses a restart.
- I7: `TWriterThread.Lost` runs from a finally unless the stop marker came or Terminated is set. It queues
  `WriterDone` (ignored once `fClosing`), which calls `Fail`: process terminated, sending stops. OnExit still comes
  only from `ReaderDone` (guarded by fRunning, so once). Stop calls RemoveQueuedEvents for both threads.
- I6: writer writes 64 KiB portions, outbox counts `Written`. `Poll` adds time without progress, each step capped at
  2 x LspPollMs (1 s; notice/4 for short test limits). Session polls with its existing fTimer, only from OnBusy until
  Poll is False. Notice 10 s, limit 120 s unchanged. HandleExit does not count stuck time as healthy (budget).
- I16: ExitReason set by Fail (hard limit, stall, closed connection); HandleExit shows it, else "server exited".
- I17: `TLspOutbox.Crowded` leaves out the largest single frame; NotReadyReason tells the MB waiting otherwise.
- I18: the idle writer also waits on the process handle (no extra thread or timer), then `Lost` cancels the reader
  until it ends. A read blocks only on an empty pipe, so replies already sent should still be delivered. If the
  writer is blocked in WriteFile, Poll notices the dead process.

## Known limits, to be reported
- A launcher that exits while its child serves on the same pipes now counts as a dead server (I18).
- Input that fits the pipe buffer (4 KB) counts as taken, so such a stall shows only with more input.
- A server that reads for over 60 s between stalls refills the budget, as after a crash.
- Without session polling (bare client) a grandchild holding stdin can delay OnExit after Fail.
- After BeginClose the hard limit no longer kills at once; the 2 s grace then force applies.

## Next steps
1. Write a probe program from the reviewers' `concurrency\PeerX.pas` and `ClientProbe.lpr` (scratchpad), against
   `third_party\out\w2\baseSource` (sources before my change) and `Source`. 20 runs each, with and without a
   grandchild, counting OnExit, handles, threads, longest Stop:
   Stop while idle / 8 MB editor reply / 8 MB graph reply / blocked writer / full inbox / parsing;
   server closes stdin and lives; crash idle; reply then crash; crash with blocked writer; LspProbe raising in the
   writer; hard limit (3 runs, memory); retirement of a server that closes stdin early (must keep its grace);
   reader stuck 9 s in LspProbe (Stop about 5 s, no crash after); program exit with 1 and 4 retired servers.
2. Session probe with short LspStallNotice/LspStallLimit: notice, status text, OnChange count, restart with the
   current buffer, always-deaf server stops after three restarts, blocked UI thread not counted, 20 MB document.
3. Run Isolation again, build EditorTests and run it on the hidden desktop (recovery tests, StatusText).
4. Review the diff, then report as REMEDIATION.md asks.

## Merge notes
- New client surface: Poll, OnBusy, Stalled, Failing, QuietTime, LspPollMs, LspStopLimit. New outbox: Server,
  OnQueued, Wrote, Written, Crowded; PopItem can return wrAbandoned.
- TWriterThread.Execute is now separate for FPC and Delphi. CancelPipeIO moved up next to it.
- Scratch (ignored by git): `third_party\out\remediation-scratch\*.py` (the edit scripts and delphi.py).
