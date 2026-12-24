# Worker 5 (verification): WIP, stage 1 not finished
Base 9dd8b2f. NOTHING HAS BEEN COMPILED OR RUN. There are no before-results of ours. Product code is untouched.

## Files in tests/lazarus
- TransportPeer.pas: scripted server and grandchild. Written.
- TransportKit.pas: Must (open finding, fails on base) / Keep (guard, passes on base), heap counting over all threads, TWire (client), THost (session + broker), server logs. Written.
- TransportFrames.pas: I2, I3, I4, I10. Written.
- TransportLife.pas: I5, I6, I7, RunExitCase. Written, edits below still to make.
- TransportBroker.pas: NOT SAVED (the write was interrupted). Rewrite from the plan below.
- TransportTests.lpr, ReferenceTests.pas (I1 Pyright, I8 clangd): NOT written.

## Edits still to make in saved files
- TransportPeer: fpjson writes spaces, so detect pads with Pos('"t/pad"', Copy(Body,1,80)). t/spawn needs {output:true}: clear HANDLE_FLAG_INHERIT on Input first, so the grandchild holds only the output pipe.
- TransportLife I7, second block: replace Must(True,'reached') by spawn output:true, closeinput, request, then exactly one exit with a reason within 5 s. As saved it proves nothing.
- TransportLife: the peer logs the last 20 characters. Expect 'end=lso the current text' and 'end= before it was known', and count occurrences over all logs, not logs containing them. Remove the t/burst line in RunExitCase.

## Plan for TransportBroker.pas
- I1 graph: session subclass with SideAllowed False for references. Must: goUnsupported, nothing on the wire.
- I9: notification behind 8/32/64 MiB of refused graph text, bound 1200 ms. Rest of a wanted 8 MiB reply read within 400 ms after an edit. Diagnostics for an edit behind 32 MiB.
- I11: six garbled graph replies (malformed, deep, truncated) each end a ticket, SideOwed 0, next request answered, late reply harmless. A lost editor reply does not stay pending or hold the graph (the peer needs a way to garble a definition).
- I12: 1 to 3 of 3 receivers raise in BeginBatch, CancelAll, Tick, Free. Every ticket once. Free the broker under a 32 KB stack array filled with 1 and count changed bytes.
- I13: save of b.h and LspFilesChanged make in-flight, arrived and waiting graph replies stale. Keep: definition, rename, code actions survive both.
- I14: 6000 dirty documents, server gated by an event behind 18 pads of 1 MB. A helper thread suspends the main thread inside the timer loop, opens the gate, waits 250 ms, resumes. All must be sent within 3 s.
- I15: b.h unreadable: rename, code actions, workspace symbols must be refused. Keep: a readable buffer is sent first.
- I19: one 'cancel #' in the log when preempted by a request or an edit. Keep: user cancel, timeout.
- I20: guard only, 60 closes while 40 replies arrive. It cannot fail reliably on the base.

## Plan for TransportTests.lpr and ReferenceTests.pas
- The parent runs each test as its own child in a kill-on-close job with a timeout, so a hang is a failure. Names on the command line. Exit 0 only if all pass. Child switches: --transport-peer, --transport-grandchild <0|1> <ms>, --transport-exit <n>. Set Files per test.
- --servers: Pyright = third_party/out/python-tools-1.1.414-24.24.0/stage-*/Tools/Python (node.exe, package/langserver.index.js), clangd = third_party/toolchains/llvm-mingw/bin/clangd.exe. Print SKIP if missing.
- I1: busy server, References and Cancel repeatedly, then complete references, OnFinished once each. I8: about 30,000 uses in 12 files with index: complete, or ReferencesNote <> ''. 1,800 uses the same. 3 uses: no note.

## Points to check in the workers' designs (from reading only)
- LspStallLimit 120 s exceeds the 60 s of readiness that refills the restart budget, so a server that is always stuck could restart for ever. I6 tests it with RecoverySpeed.
- One large frame read slowly is progress inside a single WriteFile. I6 tests that it is not killed.
- Stop with a grandchild that keeps writing: the base reader never sees Terminated. I5 tests it.

## Build and next steps
Build: the fpc line of -Target Isolation in scripts/build-lazarus.ps1, own output folder below third_party/out. ReferenceTests also needs -FiSource and the synedit, lazcontrols, freetype, datetimectrls units, as in measure-isolation.ps1 -Build.
1. Make the edits, write the missing files, compile on the base. 2. Run there, record the before-output, correct wrong Must/Keep marks. 3. Commit and send the stage 1 report. 4. Stage 2, on the lead's message: review each worker branch and the integrated branch, run these tests there, try to break the fixes.
