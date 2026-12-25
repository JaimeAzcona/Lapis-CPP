# Transport defects (branch m83a-transport)
Done: 1 (exit 0 while a child has the pipes), 2 (I2, whose reply was lost), side effect for I11 (what an idle server owes ends after 120 s).
Tests: `ended`, `exact` in TransportGuards.pas. On the source of 67b3ee0 they fail (3 and 11), here they pass.
3 (I8): the note uses the limit of the running clangd (2000 with the option, 1000 for clangd 14 and later without it, 300 without a number if the version is unknown). Half the limit is allowed for uses deleted since the start. A clangd that failed once gets the option again at its next start.
   `window.workDoneProgress` is declared only by the clangd session with the index on. clangd 23.1.7 then sends only `window/workDoneProgress/create` and `$/progress`; its reply to initialize and its other answers were equal. `TClangd.IndexState` and `IndexProgress` are for the UI, `ReferencesScope` says it in the list already.
4 (I3): one line in LspFrames.pas is needed, in EndHeader. Tested on a private copy (i3, i2, lost, exact, 1431 isolation checks), not in this branch:
   `if (Size > High(Integer)) or ((Size < 0) and Seen) then TooLong else if (Size < 0) and Strict then Malformed;`
   Then the note in TestI3 says yes and can become a Must.
   I11: an editor reply that never comes ends after 120 s in which the server did nothing at all. A server that goes on working is never given up, by design.
5 (I13): not implemented, see below.
Exit cases 7 and 8 of `i5`: not the program end. Stage marks (`TRANSPORT_STAGES=<file>`) show up to 20.5 s in the 300 ms pump before it, 32 to 47 ms to free and 43 to 99 ms to end. A process that writes without a pause kept the UI thread in CheckSynchronize and in the wake-up messages of the LCL for as long as it wrote. The reader now pauses (TReaderThread.Breathe) after 32 messages in at least 100 ms without a break.
   Over 1.5 s: 13 of 132 calls and 4 of 80 on 67b3ee0, 0 of 120 with the first version of the fix, 0 of 80 with the final one. Test `flood`: longest wait 9172 ms before, 343 to 656 ms after.
   A backlog of up to 1024 messages is still delivered in one go, so slow receivers can hold the UI thread that long.
   The first version held back the first message after a burst that was over (five answers took 124 to 157 ms, now 0 to 16 ms), and the isolation test "full inbox before closing" failed once. Corrected.
`wild`, seed 4, "owed 1": reproduced once in 8 runs with the client of m8-wip under load. The log of the peer shows that the owed request was a muted one, sent after the last unowned reply, so owing it is right. That client never ends the debt, this one does after 120 s without any sign of work. The test now compares each owed ID with the log and shortens the limit. 12 of 12 runs under load passed.
`SideOwed` reads the count without the lock, `OutboxIdle` never waits. Poll still waits for the lock: a False by chance there could end a server.
The first version used ExtCtrls in LspClient.pas and broke the Core build. The timer after a lost reply is one of Windows now.

## I13: files that change on disk without the editor
Seen with real servers, a helper file rewritten outside: Pyright 1.1.414 keeps the old text, also after an edit of the open file, until `workspace/didChangeWatchedFiles` names the file. clangd 23.1.7 ignores that message; a save or an edit of an open file makes it read the header again.
A stamp check when a result is accepted cannot prove anything: the client does not know when the server read the file.
- A: call `LspFilesChanged` after own builds, CMake, tools and on return of focus. One line per place in LclMain. Cheap, but tells only that something may have changed, and what other programs write while the IDE has the focus is missed.
- B: a thread with ReadDirectoryChangesW on each project root (as TPythonFolder has). Complete for the root, not for headers outside it. It gives names, so Pyright can be told as well.
- Recommended: A now, for the graph only, B before the gate opens. Telling Pyright changes the editor's traffic and diagnostics, so that is a product decision.

## Results at 1cbcf6c (m8-wip 36a1cac merged)
`test-all.sh`: all suites passed but one check in transport. Trace: M7, graph off and graph on identical, 137 lines.
Transport suite: three rounds, 39 tests each: 1, 1 and 0 failed. Both failures are the same check in `notes`, a fault of the test: cached shards gave all uses while clangd was still indexing, and the note said so correctly. The test now waits for `IndexState`. After that only `notes` was run again, 8 times.
