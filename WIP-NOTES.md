# Worker 5 (verification): stage 1
Base 9dd8b2f. Product code is untouched. No fix was read.

Run: `powershell -NoProfile -ExecutionPolicy Bypass -File tests/lazarus/test-transport.ps1 [-Only i5,i12] [-Repeat 2] [-Out name]`. No window. Output only in third_party/out/<Out>.

## Files in tests/lazarus
- TransportTests.lpr: runner, one process and one kill-on-close job for each test. test-transport.ps1 builds and runs it.
- TransportPeer.pas, TransportKit.pas: scripted server, counters. Must = open finding, Keep = guard, Observe = note.
- TransportFrames.pas: i2, i3, i4, i10. TransportLife.pas: i5, i6, i7, i16, i17, i18, launcher.
- TransportBroker.pas: i1, i9, i11 to i15, i19, i20. ReferenceTests.pas: pyright (I1), clangd (I8).

## State
All written, all compile, each ran at least once on the base with the expected result.

## Next
1. Complete run twice on the base, result to tests/lazarus/TransportTests.base.txt.
2. Report. 3. Stage 2 on the lead's message: review the merged result, try to break it.
