# Worker 1 (framing, memory: I2, I3, I4, I10) - WIP, delete before merge

**The tip does NOT compile. Nothing below has been run, except the heap calibration.**
Compiler stop: LspClient.pas, the `fGone` declaration. Its `//` comment swallows the closing `{$ENDIF}`.
Fix: move the comment in front of the line. More compile errors may follow; LspFrames.pas itself compiled.

## State per finding (code written, all untested)
- I2: `TClientFramer.Refuse`/`Lose`, inbox kinds `ikMessage/ikAnswer/ikLost`, `TLspClient.FailPending`, `Issued`.
- I3: `TLspFramer.EndHeader` and the blank-line test in `Feed`.
- I4: `TJsonWatch` (depth, cost, late ID in one streaming pass), `Admit` waits for room BEFORE parsing, `Keep` drops a body whose estimate is too high while it arrives, `Reserve` and parse handle EOutOfMemory.
- I10: `Route` skips an unknown-owner body over 8 MiB after 16 KB if a graph reply was owed when it began; the watch still finds its ID.

## Design decisions
- Snapshot of issued IDs is taken when the header ends (`Started`), under fSideLock for fOwed.Last (fNextSideId is counted up only after PushSide). fNextId is read with an interlocked operation.
- Strict early ID: exact error. Too deep or skipped, ID late: exact, if brackets and top level are sound. Parser rejects the text and ID not early: end all pending (text not trusted). Unknown integer ID: no-op.
- Rejected server request gets a JSON-RPC error -32603. Rejected notification: only `Rejected` + log; the user keeps the old diagnostics.
- FailPending looks up each ID again; `fGone` + `BeforeDestruction` detect a client freed in a callback; first exception is re-raised after all were told.
- Blank line with a lone LF ends a header only behind a line-start Content-Length; otherwise it is stray text (sets FResync, not counted). CRLFCRLF as before.
- Unreadable header other than a length over 2 GiB still only counts as malformed: IsolationTests requires that the next request survives (`Content-Length: x`).
- Pending signal not used: the 8 MiB cap applies whether or not an editor request waits.
- Single-quoted JSON is refused, since it can hide depth from the scanner.
- DispatchMessage: id + result/error + method is now a reply; IDs outside Integer no longer wrap around.

## Constants
- LspFrameLimit 64 MiB text (was 256). LspMessageCost 512 MiB, LspInboxCost 64 MiB, LspInboxBytes 8 MiB (unchanged), LspUnknownLimit 8 MiB (= GraphReplyLimit).
- Heap per item, MEASURED with Cal.lpr (bytes): number 41, "" 41, "a" 104, 60000 chars 60104 (private 66590), [] 105, [0] 201, {} 169, {"a":0} 713, 17 members 1864, 300 members 19624.
- Worst text is {"":0} at 102x, not {} at 56x as in the review. The "1.0 to 1.7 times" in the code comment is computed by hand from these figures, NOT tested.

## Next steps
1. Fix the ENDIF, compile: `bash b.sh W1Probe.lpr` (sources in third_party\out\remediation-scratch; b.sh is run from its own folder). W1Probe.lpr is still the unchanged review probe (`layouts`, `huge`, `side last`, `inbox <kind>`).
2. Check estimate against heap for Cal shapes, locations, completion, diagnostics and random JSON (never below, not over about 2x).
3. Tests to write: every layout of I2 with two pending requests and one sent later; callbacks that pump, cancel, request, raise, free the client; server request/notification refused; LF, CRLF and mixed headers, stray lines, resync, all at every split offset; late IDs with and without owed graph replies; memory refusal; no memory.
4. Run `scripts\build-lazarus.ps1 -Target Isolation` (base 1,098 checks) and `-Target Core`.
5. Remove e1.py/e2.py use (one-time edit scripts, already applied) and this file, then report.

## For the lead at merge
- DropOwed (worker 3) must also end an ID whose lane entry is still waiting: `Lose(0, Id)` relies on it. `Issued` needs fOwed to stay an ascending TList<Integer>.
- InSideBody is unchanged and still true for skipped bodies; worker 3 decides about pacing them.
- Worst case memory: 64 MiB waiting (or one message up to 512 MiB), plus one being handled, plus 64 MiB of text.
