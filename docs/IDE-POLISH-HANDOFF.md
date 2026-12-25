# IDE polish handoff

Work is isolated on `lapis-ide-polish` from `13a0288`. Hold for explicit operator approval before qualification or after the campaign. No merge into `m8-wip`. Keep the standalone suite separate from M8.3a. Run builds and tests one at a time after checking that the other team is not measuring performance.

## Controlled wind-down, 2026-12-25

Use only `C:\Users\jazco\Projects\Lapis-CPP-polish` on `lapis-ide-polish`. The starting checkout at `C:\Users\jazco\Projects\Lapis-CPP` and all other worktrees are off limits. No merge or qualification. Commit history from base `13a0288` follows.

- `4c0e5d5` and `64ca502` cover Round 1 Git, terminal, theme and options work. `679c8d5` preserved the first wind-down record.
- `5818083` fixed the original nine Round 2 build and project failures. All 22 prior cases also passed.
- `415686b` is the last pushed code checkpoint. It protects secondary project outputs and Clean, limits selected-only replace, preserves the caret on failure, hardens document opening and recovery, and fixes read-only INI staging and native print state. The subsequent closeout commit changes only this handoff and the [audit ledger](IDE-POLISH-AUDIT.md). Resolve its exact hash with `git log -1 --format=%H -- docs/IDE-POLISH-HANDOFF.md`.
- All review workers finished. A process inventory found no running polish executables or commands referencing the output folder. No background jobs need restarting or stopping. No other team's processes were touched.

### Evidence retained locally

Paths in this table are relative to `third_party/out`. All runs were sequential with a performance activity check. Counts overlap. No full rerun after combining registrations, fresh IDE build, live compiler/GDB session, Delphi build or qualification is claimed.

| Evidence | Result |
|---|---|
| PolishRound2Base and PolishRound2WIP | Earlier 31-case baseline had nine failures. Seven preserved files matched on resume. |
| run-20261225-165841.log | 31 passed, zero failures or errors. |
| run-20261225-170058.log | 35 run, three failures and no errors. Environment, timeout child and header-only formatter output reproduced. Failed scratch files retained in IdePolish/scratch. |
| BeforeNative/run.log, BeforeProject/run.log, BeforeSearch/run.log | Respectively 4/4, 5/11 and 2/3 failed against 5818083. Project detail is truncated after the resource overwrite. The summary records all five failures. |
| AfterFixes/run.log | 16 passed, zero errors. Four native, five document, three formatter and four build cases. This run included local formatter and environment edits. |
| CloseoutPS/run.log | 14 passed, zero errors. Eleven project and three search tests, including the legal spaced resource control. |

### Local work awaiting independent review

The intended local state after the documentation commit is four unstaged modifications and one untracked unit, with no staged changes. The two tested changes below were withheld pending independent review. They are absent from the remote branch.

- `Source/FormatSupport.pas` and new `tests/IdePolishFormatTests.pas` cover timeout descendants, cleanup and rejecting damaged output before replacing a buffer.
- `Source/ProcessRun.pas` and `tests/IdePolishBuildTests.pas` cover the duplicate Python environment override. The earlier EOF fix is already in `5818083`.
- `tests/IdePolishTests.lpr` adds only the local formatter unit relative to `415686b`.

The ignored snapshot `third_party/out/PolishReviewPending` contains these five files at their relative paths, seven logs, three scratch files, `SHA256SUMS.txt` and `base.txt`. All 15 listed copies matched the originals when saved. The extra `runner-before-closeout.lpr` records the previous registration order only. Keep this worktree and its ignored evidence. Cloning the remote will not recover pending work.

### Resume only when authorized

1. Use the explicit polish working directory for every command. Run `git status --short --branch`, `git rev-parse HEAD` and `git ls-remote origin refs/heads/lapis-ide-polish`. Check the five paths against the snapshot with `Get-FileHash -Algorithm SHA256`. If a path is missing, recover only that path from the verified snapshot. Never overwrite divergent edits.
2. Review `git diff 415686b -- Source/FormatSupport.pas Source/ProcessRun.pas tests/IdePolishBuildTests.pas tests/IdePolishTests.lpr` and read the untracked formatter test separately. Obtain independent review of job assignment, timeouts, successful helper lifetime, formatter byte offsets and environment precedence before staging. Check the shared Delphi branches as well.
3. Confirm the other team is not measuring performance before every execution. Defer if active or uncertain. Run `.\tests\run-ide-polish.ps1` in the private SDK worktree and retain a new log. Expect 52 registered tests on this local tree, 48 on the pushed code alone. Verify the actual count and zero errors, failures or skips. Then build the Win64 IDE separately using the earlier direct FPC procedure below. Keep the tests standalone. Commit reviewed passing work only and use `git push origin refs/heads/lapis-ide-polish:refs/heads/lapis-ide-polish`.
4. Start with the ledger's recovery, debugger and package-dialog risks. Reproduce each before editing. Complete the outstanding test-integrity review, real spaced-path compiler failure and cancellation smoke, and manual checks below. Leave protected findings to their owners. No stash, shared SDK changes, protected infrastructure edits, EditorTests.lpr or test-all.sh changes. Integration still requires operator approval.

## Resumed Round 2

Use the separate worktree `C:\Users\jazco\Projects\Lapis-CPP-polish` and explicit working directories. The wind-down handoff at `679c8d5` records the 64ca502 baseline and its local snapshots. All seven preserved files matched on resume. The old snapshots under `third_party/out/PolishRound2WIP` and `PolishRound2Base` are historical evidence only.

- Independent review and the checked Win64 runner verified the build and project edits. All 31 tests passed, including all nine previously failing cases and all 22 earlier checks. Build cancellation remains responsive after pipe EOF and the mock compiler's real exit code is reported. Clean rejects non-source selections. Project paths resolve from the project, invalid additions and stale sections fail before rewrite, missing sources are identified, and project and template output collisions are rejected.
- See [the retrospective ledger](IDE-POLISH-AUDIT.md) for evidence, scope and follow-ups. No historical GO verdict substitutes for a new check.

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
