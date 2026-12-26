# IDE polish handoff

**Integration branch update** — Continue from the [single-agent integration baton](IDE-INTEGRATION-HANDOFF.md). The original polish handoff below records the earlier branch state.

## Final dedicated session, 2026-12-25

**Hold for operator approval.** The Win64 IDE built and the recovery smoke passed. The combined checked suite ran all 59 cases with **58 passes, one error and zero skips**. The remaining error is in the M8.3a results list during main form creation. Keep integration and qualification on hold pending the owner review below. No merge or qualification was performed.

Worktree `C:\Users\jazco\Projects\Lapis-CPP-polish` is on `lapis-ide-polish` from `13a0288`. Use this directory explicitly for every command. Do not edit or build in the starting checkout at `C:\Users\jazco\Projects\Lapis-CPP` or another team's worktree. No stash or shared SDK changes. No pending implementation remains outside Git. All review workers finished, and the process check found no running polish jobs. Only ignored local evidence and private binaries remain.

| Checkpoint | Scope |
|---|---|
| `4c0e5d5`, `64ca502` | Git, terminal, native controls and settings. All 22 original cases passed again. |
| `679c8d5`, `5818083` | Original failure record and nine corrected build and project failures. All 31 cases passed on resumption. |
| `415686b`, `f00bb46` | Secondary output safety, selection scope, recovery and native resource corrections, followed by the earlier wind-down. |
| `39254ff` | Reviewed and completed the five preserved files. Formatter timeouts stop descendants, successful helpers can keep inherited handles, damaged output is rejected, Python overrides win and overlapping inline delimiters keep their text. |
| `7aeaf96` | Unreadable originals recover untitled without blocking other drafts. Includes a standalone startup test. |
| `32b6b82` | Last source and test checkpoint. Preserve distinct watch and command spellings and outgoing project state. Recheck package completion after modal prompts. Keep all cases in the checked runner. |

The subsequent closeout commit changes only this handoff and [the audit ledger](IDE-POLISH-AUDIT.md). Resolve the documentation tip with `git log -1 --format=%H -- docs/IDE-POLISH-HANDOFF.md`. The old `PolishReviewPending` snapshot matched all 15 SHA-256 entries on resumption. It and the earlier `PolishRound2Base` and `PolishRound2WIP` folders are historical evidence. Do not reapply them.

## Verification and retained evidence

All paths in the table are relative to `third_party/out`. Run one operation at a time after confirming the other team is not taking performance measurements. The logs overlap and must not be added together.

| Local evidence | Outcome |
|---|---|
| `run-20261225-165841.log`, `run-20261225-170058.log` | 31 passed, then 35 with three new failures. The original formatter scratch files were preserved. |
| `BeforeNative`, `BeforeProject`, `BeforeSearch`, `AfterFixes`, `CloseoutPS` | Prior pre-fix counts were 4/4, 5/11 and 2/3 failing. The two focused post-fix runs passed 16 and 14 cases. The old project log has truncated detail. |
| `PreReview/run.log`, `close-20261225-220324.log` | Inherited handle sharing, split UTF-8 cursor and inline text loss reproduced. All 54 registered cases passed after correction. |
| `PreDialogs/TDebugStateTests,TDebugOwnerTests.log`, `PrePackages2/run.log` | Three debugger failures, vcpkg access violation and incorrect Python close result reproduced. The initial modal fixture timed out before its native prompt support was corrected. |
| `PostDialogs/run.log`, `FinalDialogsChecked/run.log` | Five of five passed on both focused builds, including A → B → A, independent standalone breakpoints and both answers to each modal prompt. No live debugger or package service was used. |
| `close-20261225-221622.log`, `IdePolish/run-20261225-221637.log` | Final single runner with FPC range, overflow and I/O checks. 59 run, 58 passed, 1 error, 0 assertion failures, 0 ignored. Exit was nonzero as intended on an error. The earlier `close-20261225-220643.log` and `close-20261225-221110.log` also show it. |
| `PolishRealCompiler/run.log` | Local disposable TBuild harness used installed MinGW g++ in `C:\mingw32\bin`. A spaced directory and filename compiled and ran with exit 0. Invalid source produced the expected diagnostic and exit 1 without running a stale executable. Cancelling a running program returned exit 1 with cancelled true. |
| `PolishFinalIDE/build.log`, `PolishFinalIDE/devcpp.exe` | Fresh direct Win64 build of the final production files, 129 warnings and 151 notes. Verified x64 PE32+ Windows GUI. SHA-256 `F1C4A60868F49FA936A0C2B72CBE67711D6D0D57BE9E0413F814D8851388518A`. Delphi and packaged builds were not run. |
| `BeforeRecoveryIDE/recovery.log`, `PolishFinalIDE/recovery.log` | The original startup recovered one of two drafts and opened an error dialog. The corrected GUI restored both, retained the healthy filename, opened the binary original's draft untitled and left both originals unchanged. Disposable configurations remain under `PolishRecovery-*`. |

## Integration plan for m8-wip

1. **Address the results-list error with the M8.3a owner first.** Run `.\tests\run-ide-polish.ps1` from the polish tree in a free measurement window. The error occurs before the project-switch assertions at `Source/Lazarus/LclResultList.pas:363`. See the [ledger](IDE-POLISH-AUDIT.md) for the failing conversion and focused evidence. Keep all compiler checks enabled. The protected code was left untouched.
2. **Refresh the comparison at integration time.** At closeout both local and remote `m8-wip` pointed at `891b2a56cafa5ef6611bb045eaab738dec6e3bde`. The merge base was `13a0288ade3c28af2e316db0a92eb821ba565411`. Compared with `32b6b82`, the two sides changed 80 and 44 paths respectively, with zero common paths. `git merge-tree --write-tree --name-only origin/m8-wip HEAD` returned 0 and tree `584dbbf8fafa3ca314cfad1181249ca3ca40ccc1`. No textual conflicts. This preview leaves refs, index and checkout alone. Repeat after `git fetch origin` and inspect new overlaps, including any work that was unpublished at review time.
3. **Review behavior at shared boundaries.** Keep the target branch's protected JSON parser, client, watcher, broker and session work. The formatter consumes the parser. Project changes alter debug ownership around source activation. Recovery opens documents via the normal main form. Recheck malformed formatter responses, switching projects with shared source tabs, standalone breakpoints, project edits and recovery alongside the target's normal document handling. The prospective tree has not been built or tested.
4. **Only after explicit approval** use a separate integration worktree and branch based on the then-current target. Bring in the polish branch there and review the resulting diff against the target. Do not merge directly into an active team's checkout. Stop for owner review on any protected overlap. Keep integration outside the performance campaign.
5. **Verify before promotion.** Require 59/59 checked tests without ignored cases, then a fresh GUI build and `.\tests\test-ide-polish-recovery.ps1 -Exe .\third_party\out\PolishFinalIDE\devcpp.exe` using the newly built image. Use the private pinned SDK, regenerate the palette, and pass the runner's package paths and separate unit and executable output directories to FPC as described below. Use a fresh output folder for a new build and adjust the smoke path accordingly. Exercise live Python watches, an attempted project change during debugging, and the outstanding manual items below. Leave the host integration suite and qualification to the authorized campaign.

## Remaining limits

The active-session project guard and Python watch case distinction were reviewed statically. The project switch test uses real forms and debugger stores without a live debug engine. The package fixtures use disposable peers and English Win32 button captions. A localized or unrecognized prompt can trigger the runner timeout. A stale Python watch after an empty thread stack remains a static finding. Named recovery with differing disk line endings, hardlink and reparse aliases, and arbitrary custom build commands remain unverified. The broader historical audit was not reopened.

## Round 1 reference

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

## Earlier verification

With the pinned Win64 Lazarus 4.6 / FPC 3.2.2 SDK installed locally, run `./tests/run-ide-polish.ps1` from the branch root. It writes to `third_party/out`. The initial 13 FPCUnit tests passed. A comparison using original units from `13a0288` failed 8 of 11 compatible cases (two diff, four terminal, two dark combo). The two publish-state tests use the new record and only run on the changed code.

The first round passed **22 FPCUnit tests** (5 Git, 7 terminal, 3 dark theme and 7 options) with range, overflow and I/O checks. The options fixture uses the runner for compiler identity probes and a temporary INI beside it. Reproduced the write failure, lost keys, missing-folder fallback, final-header error, invalid priority and split folder on their original implementations. The last two control tests reproduced an offscreen prompt and retained Explorer theme entry before the fixes.

The existing `tests/lazarus/test-terminal-backend.ps1` passed **44 checks** with `CoreTests.exe --terminal` only, including cmd, Windows PowerShell, interrupts, process containment, shutdown, resize and 52,428,946 bytes drained. Other CoreTests groups were not run.

The Win64 GUI was compiled directly from `Source/Lazarus/Lapis.lpr` with FPC 3.2.2, `-Mdelphi -FcUTF8 -B -WG`, the same Lazarus package paths as the standalone suite and the generated palette resource. The linked image was checked as x64 PE GUI. This was a direct compiler build using a private copy of the cached binaries and a regenerated local fpc.cfg. No shared SDK junction was created. Compiler warnings remain, including deprecated OffsetRect calls and the existing managed result warning in TerminalScreen.NewLine. The Delphi target and packaged distribution were not built.

## Remaining checks

- Exercise real network rejection, cancellation and completion during the stop prompt. The publish tests cover the state transition. Synchronous local Git operations can still block the UI. The existing Git automation includes stash operations and was excluded.
- Check interactive responsiveness during simultaneous sustained output, rapid resizing and closing. The backend checks exercise these separately. UI polling still drains until empty and resizing is synchronous.
- Check mixed-monitor DPI and a screen reader on native dialogs. The automated checks use hidden Win32 controls.
- Rebuild and run the host team's normal integration suite in the approved window. Review any overlapping UI changes then. No qualification result is claimed here.
