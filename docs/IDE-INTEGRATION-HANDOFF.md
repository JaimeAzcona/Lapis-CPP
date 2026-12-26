# Single-agent integration baton

## NO-GO for promotion or qualification

### Latest focused checkpoint

`59919d2` fixes debugger state loss on reopening a changed project. The equal-path shortcut now applies only when there is no incoming project. A reopened descriptor uses the existing project-switch logic to restore standalone markers for removed units. The extended DirectProjectSwitch test checks the saved and live breakpoint, incoming unit, watch and history.

Checked Win64 evidence under `third_party/out` with range, overflow and I/O checks enabled:

- `ReopenOwnerControl/run.log` reproduced standalone line 1 being replaced by project line 2. `ReopenOwnerAfter/run.log` passed 3/3. Both builds used the same scratch-only results-list patch from e261c1a to reach the debugger assertions.
- `ReopenOwnerBefore/run.log` and `ReopenOwnerStock/run.log` used unchanged protected source. Both passed two tests and hit the known FitRows range error during form creation in the third. Repeat the debugger checks after owner acceptance. No live debugger, full suite or qualification run was attempted.

The compilation database data-loss blocker and the protected results-list owner decision remain open. No other blocker was changed.

### Previous results-list checkpoint

`e261c1a` contains the [results-list correction and owner review instructions](owner-review/results-list-font.md), an unapplied patch and a standalone checked runner. The synthetic high-bit font message reproduced the line 363 range error on the unmodified integration source. The ordinary row-height control passed. The tested copy with the patch passed both checks under identical Win64 compiler flags.

**Pending M8.3a owner acceptance.** The protected source remains unchanged. Before applying anything, review `docs/owner-review/results-list-font.patch` and follow the two focused commands in the review note. Once approved and applied, require the unpatched runner invocation to pass both checks on the updated source. At this checkpoint the project-input and debugger-state defects were both open. This focused session stopped after the results-list correction. No broad rerun, qualification or promotion took place.

### Earlier integration record

Controlled stop on 2026-12-25. The integrated branch passed its 59 existing checks, fresh Win64 build and recovery smoke. Additional isolated probes reproduced a checked startup exception, loss of project inputs and a debugger state overwrite. Those defects remain open. No protected correction was applied. No qualification or promotion was attempted.

Work only in `C:\Users\jazco\Projects\Lapis-CPP-integration`, using that explicit working directory. All reviewers returned and stopped. No integration processes remained at closeout. The private SDK is a standalone copy with local compiler configuration. Keep ignored evidence in this worktree. Leave every other checkout, toolchain junction and shared SDK alone.

| Ref | Verified code hash |
|---|---|
| `origin/m8-wip` | `891b2a56cafa5ef6611bb045eaab738dec6e3bde` |
| `origin/lapis-ide-polish` | `14674636d0a40f1d7e4b97ff32d623699d690770` |
| `origin/lapis-ide-integration` before this documentation commit | `2833dc48301b4009e4ddd55b5dcbe24788804a47` |

The integration merge has the first two commits as parents in that order. The base was `13a0288`. The 80 target and 44 polish paths had zero overlaps. The merged tree matched the preview `1c824a879aaec14ee49c7067cce1dcf0b2168a85`. Only the integration branch received pushes. Resolve this baton commit with `git log -1 --format=%H -- docs/IDE-INTEGRATION-HANDOFF.md`.

## Evidence under third_party/out

- `integration-20261225-222522.log` records 59/59, zero errors, assertion failures or ignored cases on the unpatched merge. The previous polish worktree's 58/59 result is historical. The font failure depends on the returned handle and can occur even when a normal run passes.
- `IntegrationIDE/build.log` records the fresh FPC 3.2.2 build with the private Lazarus SDK, 133 warnings and 158 notes. Verified `IntegrationIDE/devcpp.exe` as x64 PE32+ GUI, SHA-256 `A7FA73FFF55876D597C31A10BC04599F9DC90EFD7C0567D66B39CB5FA577061B`. No Delphi or packaged build.
- `IntegrationIDE/recovery.log` passed. Both drafts recovered with the binary original's draft untitled, and both disk originals stayed unchanged. The fixture remains in `PolishRecovery-7e9f0fcef07748ecae83f85536ada602`.
- `OwnerBaseline2/run.log` records six extra cases, two controls passed, three input-preservation assertions failed and one range error occurred. `IntegrationDebugBefore/run.log` records two extra cases, one pass and one failure. These eight are additional to the 59. The initial probe compile error was corrected before these runs. These are the original pre-fix runs. The results-list follow-up is recorded above.

## Findings and owner boundaries

1. **High, data loss.** In a disposable two-unit .dev project, `TDevProject.Plan` replaced a declared `compile_commands.json` containing `[]`. It also removed a pre-existing `compile_commands.json.tmp` both as a declared unit and as an unrelated file. No compiler invocation was needed for the overwrite. See `Source/Lazarus/DevProject.pas` around 1195 and `Source/CompileCommands.pas` around 128–217. The replaceability test accepts an empty array and the writer stages to a fixed filename. Propose preserving declared inputs and using exclusively created same-directory temporary files with failure cleanup. Coordinate this through a separate compilation-database owner patch.
2. **High, checked startup.** The probe subclasses only a disposable list and returns a synthetic signed high-bit result for WM_GETFONT. The real `TResultList.FitRows` raises ERangeError at `Source/Lazarus/LclResultList.pas:363`. The ordinary font height control passed. The implicit signed LRESULT to unsigned HGDIOBJ conversion fails before SelectObject, after GetDC. The independent recommendation is an explicit pointer-width HGDIOBJ cast, no narrowing or disabled checks, and try/finally to restore the previous font and release the DC. The separate patch at `e261c1a` passed the two focused controls on a scratch copy. Application to the protected source remains with its owner.
3. **Debugger state loss, corrected in 59919d2.** Rewrite A.dev to replace a.cpp with b.cpp, then reopen A.dev while the outgoing tab stays open. Saving changed the standalone a.cpp breakpoint from line 1 to the project’s line 2. `TMainForm.SetDebugOwner` returns early on equal owner names even if membership changed. A → B with shared source passed. See the latest checkpoint for the regression and verification conditions.
4. **Review limits.** No new formatter interaction was confirmed with the depth-limited parser. A nonblank response with IncompleteFormat true remains a policy question. Python values after a failed or empty thread stack and named recovery with changed line endings remain static concerns. Live Python debug switching, non-English dialogs and the five analogous dark-paint font sites are unverified. Do not infer a release-build crash from the checked failure.

## Resume with one agent only

1. Confirm authorization to resume. Check `git status -sb`, `git rev-parse HEAD` and `git ls-remote origin refs/heads/lapis-ide-integration refs/heads/lapis-ide-polish refs/heads/m8-wip`. Recompare if refs advanced. Do not merge into m8-wip, start qualification or promote without explicit approval.
2. The two original supplemental test units ran locally but were not independently reviewed for publication. The two isolated font cases now have their own published runner at `tests/run-ide-result-list.ps1` and need no archive restoration. Their exact original files, diffs and seven evidence files are archived in the ignored directory below. All 12 manifest entries were verified, including the base commit file. The extra `originals` directory holds the moved original units. These files are absent from a fresh clone. The integration tree had no remaining implementation edits after archiving.
3. From this integration worktree, the following PowerShell restores the two tests only. Both patches passed `git apply --check`. Do not overwrite a divergent file.

```powershell
$d = 'third_party\out\IntegrationWindDown-2833dc4'
foreach ($line in Get-Content -LiteralPath "$d\SHA256SUMS.txt") {
    $sha, $file = $line -split '  ', 2
    if ((Get-FileHash -LiteralPath (Join-Path $d $file)).Hash -ne $sha) { throw $file }
}
foreach ($unit in 'IdeIntegrationOwnerTests.pas','IdeIntegrationDebugTests.pas') {
    if (Test-Path -LiteralPath "tests\$unit") { throw "Inspect existing tests\$unit" }
    git apply --check "$d\$unit.patch"
    if ($LASTEXITCODE) { throw "Check $unit against current HEAD" }
    Copy-Item -LiteralPath "$d\tests\$unit" -Destination "tests\$unit"
}
```

4. Check for active performance measurements before every build or test. Defer on uncertainty and run sequentially. To repeat either extra run, copy its archived `$d\third_party\out\OwnerBaseline2\IdePolishTests.lpr` or `$d\third_party\out\IntegrationDebugBefore\IdePolishTests.lpr` to a new empty directory under `third_party/out`. Use the palette, compiler and package paths from `tests/run-ide-polish.ps1`, the copied .lpr as the program and this new directory for TEMP, TMP, -FU and -FE. Keep `-B -gl -Cr -Co -Ci`, `-FuSource\Lazarus -FuSource -Futests`. Run that directory's `IdePolishTests.exe --all --format=plain` with a bounded timeout and separate new log. Do not reuse the 59-case count assertion for these smaller probes.
5. Coordinate the separate protected patches before changing any protected product or test file. Recheck the extra cases after authorized corrections, then run `.\tests\run-ide-polish.ps1`, rebuild the GUI from `Source\Lazarus\Lapis.lpr` with `-Mdelphi -FcUTF8 -B -WG` and fresh output directories, and run `.\tests\test-ide-polish-recovery.ps1 -Exe <fresh-exe>`. Preserve failed evidence and update the verdict. See [the polish record](IDE-POLISH-HANDOFF.md) for historical evidence. This baton supersedes its pre-integration plan.
