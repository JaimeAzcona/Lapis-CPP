# IDE polish handoff

Work is isolated on `lapis-ide-polish` from `13a0288`. Hold for explicit operator approval before qualification or after the campaign. No merge into `m8-wip`. Keep the standalone suite separate from M8.3a. Run builds and tests one at a time after checking that the other team is not measuring performance.

## Round 2 paused at operator request

**Last verified implementation** is `64ca50257e798ed5768a21975e8d7dea044cae02` on `origin/lapis-ide-polish`. The earlier checkpoint is `4c0e5d5`. The verification section below describes round 1. The wind-down commit adds this handoff only. No round 2 implementation passed post-change verification.

- Worktree and branch are `C:\Users\jazco\Projects\Lapis-CPP-polish` and `lapis-ide-polish`. The starting checkout `C:\Users\jazco\Projects\Lapis-CPP` is outside the work area. Use explicit working directories in the polish tree only.
- **Local only, unverified.** Four unstaged edits remain in `Source/Lazarus/LclBuild.pas`, `Source/ProcessRun.pas`, `Source/Lazarus/DevProject.pas` and `Source/Lazarus/ProjectTemplates.pas`. Three untracked units are `tests/IdePolishBuildTests.pas`, `tests/IdePolishProjectTests.pas` and `tests/IdePolishFormatTests.pas`. The tracked runner does not yet register them. An ignored, independent snapshot of the seven files and source diff is in `third_party/out/PolishRound2WIP/`. Preserve the working files and snapshot. Neither is in the remote branch.
- The only round 2 run used copies of the **pre-fix** sources from `64ca502`, with the build and project tests added to a disposable runner under `third_party/out/PolishRound2Base/`. The runner, source copies and binary remain there. FPCUnit reported 31 tests, 22 previous tests passed, 9 new failures, 0 errors, 15.093 seconds. Only the first 62 output lines were captured. All three build and all six project cases failed. The final two project failure messages were outside that excerpt.
- **Build evidence.** Cleaning a text file removed a same-stem executable. The mock compiler with spaced paths closed its pipes before exiting. Completion reported 259 instead of 37, and cancellation reported 259 instead of 1. The local edits guard Clean and keep waiting for the process after capture ends. Real compiler and interactive cancellation checks remain open.
- **Project evidence.** Template creation allowed a source to collide with the project, duplicate additions were accepted, relative additions used the process directory, and rewriting promoted undeclared unit sections. The other failing cases are `RefuseInputAsBuildOutput` and `MissingSourceNamesFile`. Local edits address these cases and partial creation cleanup. Verify generated private resources and secondary output paths separately before trusting Clean.
- **Document review only.** No save or recovery changes. Inspect recovery replacement after a failed snapshot, since `TRecovery.OfferRestore` compares total hashes with item count instead of verifying each restored buffer. Check a leading U+FEFF in recovery content, invalid or unrepresentable encodings, and failed saves leaving modified text and the original disk bytes intact. These are unverified leads.
- **Resource review only.** The formatter test unit contains two unrun cases. `FormatSupport.RunWithInput` still terminates only the parent on timeout. Check inherited scratch handles and child lifetime. Also reproduce read-only settings copies left behind by failed INI saves and drawing-context changes after dark checkbox or group printing before making fixes. No resource fix was implemented.
- All reviewers stopped. The baseline runner exited. No remaining polish worker, compiler, IDE or test process was detected at wind-down. No other team's process was stopped.

### Resume only when authorized

1. In the polish worktree check `git status -sb` and `git diff 64ca502 -- Source` against the snapshot. Inspect the three untracked tests too. Do not stash, reset, clean or merge. Retain all protected-area exclusions.
2. Check for active measurement or qualification processes before each build or test. Defer during measurements. Run sequentially. Add `IdePolishBuildTests` and `IdePolishProjectTests` to `tests/IdePolishTests.lpr` and run `./tests/run-ide-polish.ps1` with the private SDK. Verify the nine failures turn green and the 22 existing checks remain green. Review the diff and commit only verified changes.
3. For the separate formatter probe, point TEMP and TMP at a dedicated folder inside `third_party/out` for the test process, register `IdePolishFormatTests`, reproduce the failure, and check child exit and scratch cleanup on timeout and success. Restore environment values afterward. Reproduce document and settings risks with disposable fixtures before editing.
4. Rebuild the Win64 IDE in the polish tree using the round 1 procedure below. Verify real spaced-path compilation, failed build diagnostics, cancellation, project reopen, save failure and recovery manually. Push verified checkpoints only to `lapis-ide-polish`. Keep integration and qualification on hold.

## Git, terminal and dark controls

- A rejected or cancelled first push used to enable Pull and suppress the next publish prompt. The dialog now promotes the proposed upstream only on success, updates the label, and checks for completion again after the modal stop prompt. Network operations remain asynchronous.
- Diff headers ending in `+999` or a standalone plus could replace the real new line number. Parsing stops at the closing hunk marker. Status and diff parsing allocate from the number of records once instead of appending via array concatenation. No performance claim was measured.
- Shortening a terminal could drop the prompt and its preceding lines. Keep the cursor in view, save displaced primary lines in scrollback, and keep alternate output out of shell history. Preserve pending wraps on height changes and continue after the last character on growth. Shift+Tab sends reverse Tab. Reset releases scrollback cells. The shell owns command history. Typing, pasting or navigating history now returns a scrolled terminal to the prompt. Automatic VT replies leave the viewport alone.
- Dark combo boxes now paint into the requested print DC, restore its state, use the native drop button bounds, and show keyboard focus when the embedded edit owns it. Input and accessibility remain native. Closing a dark dialog left one stale Explorer-theme handle per edit. The native control now owns its theme marker and releases it on destruction or return to light mode.

## Project and compiler settings

- A failed replacement of the compiler INI previously left the next build using unsaved edits. The dialog resolves changes on private copies without running discovery again, then updates live profiles after the write succeeds. Saving updates only owned keys. The detected binary folder remains available if a custom folder disappears.
- The folder reader and writer now use the same quoted semicolon format. A single include path containing a semicolon previously reopened as two paths.
- A project ending with an empty `[VersionInfo]` header and no newline incorrectly raised a missing-section error. Insertion now uses the project's line ending. Other keys and the lack of a trailing newline are preserved.
- Typing `12x` after `12` could silently save the partial priority. Each file keeps the typed text across selection changes. OK identifies the offending file and field before writing anything. Other project validation errors also select the field to repair.

## Verification

With the pinned Win64 Lazarus 4.6 / FPC 3.2.2 SDK installed locally, run `./tests/run-ide-polish.ps1` from the branch root. It writes to `third_party/out`. The initial 13 FPCUnit tests passed. A comparison using original units from `13a0288` failed 8 of 11 compatible cases (two diff, four terminal, two dark combo). The two publish-state tests use the new record and only run on the changed code.

The complete branch passed **22 FPCUnit tests** (5 Git, 7 terminal, 3 dark theme and 7 options) with range, overflow and I/O checks. The options fixture uses the runner for compiler identity probes and a temporary INI beside it. Reproduced the write failure, lost keys, missing-folder fallback, final-header error, invalid priority and split folder on their original implementations. The last two control tests reproduced an offscreen prompt and retained Explorer theme entry before the fixes.

The existing `tests/lazarus/test-terminal-backend.ps1` passed **44 checks** with `CoreTests.exe --terminal` only, including cmd, Windows PowerShell, interrupts, process containment, shutdown, resize and 52,428,946 bytes drained. Other CoreTests groups were not run.

The Win64 GUI was compiled directly from `Source/Lazarus/Lapis.lpr` with FPC 3.2.2, `-Mdelphi -FcUTF8 -B -WG`, the same Lazarus package paths as the standalone suite and the generated palette resource. The linked image was checked as x64 PE GUI. This was a direct compiler build using a private copy of the cached binaries and a regenerated local fpc.cfg. No shared SDK junction was created. Compiler warnings remain, including deprecated OffsetRect calls and the existing managed result warning in TerminalScreen.NewLine. The Delphi target and packaged distribution were not built.

## Remaining checks

- Exercise real network rejection, cancellation and completion during the stop prompt. The publish tests cover the state transition. Synchronous local Git operations can still block the UI. The existing Git automation includes stash operations and was excluded.
- Check interactive responsiveness during simultaneous sustained output, rapid resizing and closing. The backend checks exercise these separately. UI polling still drains until empty and resizing is synchronous.
- Check mixed-monitor DPI and a screen reader on native dialogs. The automated checks use hidden Win32 controls.
- Rebuild and run the host team's normal integration suite in the approved window. Review any overlapping UI changes then. No qualification result is claimed here.
