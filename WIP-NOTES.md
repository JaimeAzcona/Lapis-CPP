# Worker 5 (verification): stage 1
Base 9dd8b2f. Product code is untouched. No fix was read.

Run: `powershell -NoProfile -ExecutionPolicy Bypass -File tests/lazarus/test-transport.ps1 [-Only i5,i12] [-Repeat 2] [-Out name]`. No window. Output only in third_party/out/<Out>.

## Files in tests/lazarus
- TransportTests.lpr: runner, one process and one kill-on-close job for each test. test-transport.ps1 builds and runs it.
- TransportPeer.pas, TransportKit.pas: scripted server, counters. Must = open finding, Keep = guard, Observe = note.
- TransportFrames.pas: i2, i3, i4, i10. TransportLife.pas: i5, i6, i7, i16, i17, i18, launcher.
- TransportBroker.pas: i1, i9, i11 to i15, i19, i20. ReferenceTests.pas: pyright (I1), clangd (I8).

## State
Stage 1 is complete. Two identical complete runs on the base at 0b39e10: 124 of 124 must fail, 191 of 191 keep pass. Result: tests/lazarus/TransportTests.base.txt.

## Next
Stage 2 on the lead's message: review the merged result, run these tests there, try to break it. Ideas: several servers closed at IDE exit, freeing the broker while a receiver raises (loses tickets on the base), a server that works for over 60 s before each stall.
