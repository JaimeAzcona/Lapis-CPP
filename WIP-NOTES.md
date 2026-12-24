# Worker 4 (I1, I8)
Scratch, ignored by git: `third_party/out/remediation-scratch` (QualPy.lpr, W4Tests.lpr, buildtests.sh). Programs compile from `third_party/out/w4`.
## I1: fixed, tested against Pyright 1.1.414
- `CancelSafe` on the session, False in Pyright for references and workspace/executeCommand. `SideAllowed` uses it.
- Client: `Request(..., NoCancel)`, class `THeldRequest` (owned by fReplyOwners, handler in fPending), `Waiting`, `SendWaiting`, `DropAbandoned`.
  `LspGiveUpLimit` 60 s from the first Esc; the timer is in the session (`GiveUp`), because CoreTests builds LspClient without the LCL.
- QualPy, 24 rounds: base 24 poisoned; new, seeds 1 to 3: 0 poisoned, 0 wrong, no cancel for references on the wire.
- W4Tests: policy and held parts pass, no leak in heaptrc.
## I8: fixed, tested against clangd 23.1.7
- `--limit-references=2000`, note from `ReferencesNote`, rule: count + uses in the asked file + 5% >= limit.
- Fallback: `OtherArguments`/`Relaunched` in the session. The second start costs no restart and happens once; later restarts take turns
  with and without the option. A real clangd before 13.0.1 was not tried, only a fake one and 23.1.7 with another unknown option.
- Known gap: more unsaved deletions than the margin hide a cut (1,829 of 1,892, 150 deleted: no note).
- Without the index only open files are searched (151 of 1,802) and nothing says so. Open: EditorTests fixes the text '3 use(s) of area'.
- In the real window (scratch `w4ui`): waiting text, Esc, 8 rounds with Pyright, and the note of clangd.
## Open
Pyright omissions (A5), "open files only", limits of workspace symbols and completion (300), Help text, `--background-index-priority` on
clangd 14, no test in tests/lazarus (scratch only).
## For the merge
- Worker 1, `FailPending`: leave out requests that were `Waiting` when it began. They were never sent, so their reply cannot be lost.
- Worker 2, `HandleExit`: `if Relaunched then Exit;` stays the first statement. All other conflicts: keep both sides.
## Suites on the final sources
Isolation 1,098; Core with toolchains 2,152; IDE builds; EditorTests --toolchains on the hidden desktop 535 PASS; test-python.ps1 190 PASS.
Again with `bash third_party/out/remediation-scratch/all.sh`, logs in `third_party/out/w4run`.
