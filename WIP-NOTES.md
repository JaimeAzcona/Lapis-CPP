# Worker 4 (I1, I8): stopped at the usage limit
**No product source was changed.** The tip is the base 9dd8b2f plus this file, so nothing new was compiled or tested.
Scratch, ignored by git: `third_party/out/remediation-scratch`. The design is in `draft-client.pas.txt` (never compiled).

## I1: cause and reproduction done, design drafted, fix not started
- Baseline through the real TPyright (`QualPy.lpr`, 45 modules, 24 rounds, seed 1): 24 of 24 rounds poisoned, 81 Esc.
- Read in the bundle: `onReferences` keeps `_pendingFindAllRefsCancellationSource` and never clears it. If the token is
  already cancelled when the request starts, that source holds a constant without `cancel`, and every later request throws.
- Same pattern only in `workspace/executeCommand` (long commands; Lapis never sends it). Rename and call hierarchy use the plain token.
- Trigger: only `$/cancelRequest` read before the request starts. A superseding request does not trigger it (measured once).
  didChange and didClose: read only, no path found. Declaring `window.workDoneProgress` would open a second window: do not declare it.
- `reportReferences` runs without a pause, so a cancel can never stop a running search. Not sending it loses nothing there.
  But a queued search now runs, hence the bound below.
- The same source code is in 1.1.200, 1.1.300, 1.1.350, 1.1.400 and main (read), so apply the policy to all Pyright versions.
- Design: `CancelSafe(Method)` virtual on the session, `SideAllowed` returns it. In the client a "quiet" request: at most one per
  method is with the server, the next waits in the client and is sent when the answer comes. Esc on a waiting one costs nothing.
  Limit 60 s after giving up (`LspGiveUpLimit`), so a lost answer cannot block for good.
- Side effect to report: a given-up request stays in fPending, so Pending/Quiet hold the graph until its answer. Worker 1's
  FailPending should call its handler and free its owner like any other.
## I8: rule measured, fix not started
- clangd gives no sign over LSP (HasMore is dropped). Index results from the open file use up the limit and are then discarded.
- Exact rule, 24 runs (`cl1.py`): cut if total + uses in the asked file >= limit. "Near the limit" is not enough:
  849 of 1,802 and 601 of 1,702 at limit 1,000. Exactly full also matches. With fewer uses in the asked file it is complete.
- Planned margin limit/20: unsaved deletions in open files can lower the total further (from Merge.cpp, not measured).
- Planned limit 2,000: about 180 bytes per use here, so about 360 KB. The cost of the IDE list was not measured.
- `--limit-references` exists from clangd 13.0.1 (12.0.1 lacks it and uses --limit-results; read). An unknown option is expected
  to stop the server (not tried). Plan: if a launch with the option never reached PrepareOpen, launch the next one without it and
  assume 300. `--background-index-priority` is missing in 14.0.0, present in 15.0.0, so the index already needs a newer clangd.
- "open files only" when not (BackgroundIndex and (OwnDatabase or FLaunchedIndex <> '')). An index still building is not detectable.
- Exact texts in EditorTests: '3 use(s) of area' (line 1291) and 'No references found for else.' (3454). Check them against the notes.
## Not started
LclLanguage (notes, NotReadyReason, "still finishing the previous search" while Waiting), Pyright omissions, workspace symbol and
completion limits, Help text, EditorTests, test-python.ps1, isolation tests.
## Next steps
1. Apply the draft, build `bash third_party/out/remediation-scratch/build.sh QualPy w4new` (it compiles from third_party/out/w4).
2. Run QualPy with: kit folder (Tools\Python), an empty work folder, 24 45 30 1. Expect 0 poisoned, 0 wrong. The base exe is in w4base.
3. Do I8 with the fallback, test it with a fake clangd that rejects the option, then LclLanguage and all suites above.
