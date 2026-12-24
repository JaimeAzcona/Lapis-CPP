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
- Fallback: `OtherArguments`/`Relaunched` in the session. Costs no restart, happens once. Not tried with a real clangd before 13.0.1.
- Known gap: many unsaved deletions hide a cut (1,829 of 1,892, 150 deleted: no note).
- Without the index only the open files are searched (151 of 1,802) and nothing says so. Open: EditorTests fixes the text '3 use(s) of area'.
## Next
Isolation, Core, IDE, EditorTests (hidden desktop, --toolchains), test-python.ps1, then review of the diff against 9dd8b2f.
