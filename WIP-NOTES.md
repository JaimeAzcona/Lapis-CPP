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
Found: a process that writes small messages without a pause keeps the UI thread in CheckSynchronize for as long as it writes. Also on 67b3ee0 (over 1.5 s in 13 of 132 runs there, 12 of 132 here). It fails `i5` "the process ends when the program does" now and then.

## I13: files that change on disk without the editor
Seen with real servers, a helper file rewritten outside: Pyright 1.1.414 keeps the old text, also after an edit of the open file, until `workspace/didChangeWatchedFiles` names the file. clangd 23.1.7 ignores that message; a save or an edit of an open file makes it read the header again.
A stamp check when a result is accepted cannot prove anything: the client does not know when the server read the file.
- A: call `LspFilesChanged` after own builds, CMake, tools and on return of focus. One line per place in LclMain. Cheap, but tells only that something may have changed, and what other programs write while the IDE has the focus is missed.
- B: a thread with ReadDirectoryChangesW on each project root (as TPythonFolder has). Complete for the root, not for headers outside it. It gives names, so Pyright can be told as well.
- Recommended: A now, for the graph only, B before the gate opens. Telling Pyright changes the editor's traffic and diagnostics, so that is a product decision.
