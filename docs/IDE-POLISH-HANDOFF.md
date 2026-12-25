# IDE polish handoff

Work is isolated on `lapis-ide-polish` from `13a0288`. Hold for explicit operator approval before qualification or after the campaign. No merge into `m8-wip`. Keep the standalone suite separate from M8.3a. Run builds and tests one at a time after checking that the other team is not measuring performance.

## Git, terminal and dark controls

- A rejected or cancelled first push used to enable Pull and suppress the next publish prompt. The dialog now promotes the proposed upstream only on success, updates the label, and checks for completion again after the modal stop prompt. Network operations remain asynchronous.
- Diff headers ending in `+999` or a standalone plus could replace the real new line number. Parsing stops at the closing hunk marker. Status and diff parsing allocate from the number of records once instead of appending via array concatenation. No performance claim was measured.
- Shortening a terminal could drop the prompt and its preceding lines. Keep the cursor in view, save displaced primary lines in scrollback, and keep alternate output out of shell history. Preserve pending wraps on height changes and continue after the last character on growth. Shift+Tab sends reverse Tab. Reset releases scrollback cells. The shell owns command history.
- Dark combo boxes now paint into the requested print DC, restore its state, use the native drop button bounds, and show keyboard focus when the embedded edit owns it. Input and accessibility remain native.

## Verification

With the pinned Win64 Lazarus 4.6 / FPC 3.2.2 SDK installed locally, run `./tests/run-ide-polish.ps1` from the branch root. It writes to `third_party/out`. The initial 13 FPCUnit tests passed. A comparison using original units from `13a0288` failed 8 of 11 compatible cases (two diff, four terminal, two dark combo). The two publish-state tests use the new record and only run on the changed code.

## Remaining checks

- Exercise real network rejection, cancellation and completion during the stop prompt. The publish tests cover the state transition. Synchronous local Git operations can still block the UI.
- Exercise sustained ConPTY output during rapid resizing and closing. Static review found no confirmed worker or handle leak. No stress or timing run was performed.
- Check mixed-monitor DPI and a screen reader on native dialogs. The automated checks use hidden Win32 controls. Verify the lifetime of the Explorer-theme handle list on repeated dialog creation.
- Rebuild and run the host team's normal integration suite in the approved window. Review any overlapping UI changes then. No qualification result is claimed here.
