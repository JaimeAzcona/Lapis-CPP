# M8.2.R · Independent acceptance review

**Decision: NO-GO.** Reviewed 2026-12-22 at `66da6b8`, product sources `eacc6b5`, branch `m8-wip`.

Two product defects break the contract and reproduce every time. Two mandatory measurements are also unmet: the 8 ms UI slice and the 20 ms sampler cadence. The structural core, worker, memory bounds and language-service isolation held up. The defects look small and local, so this is not an architectural rejection.

This review changed no production source and grants no exception.

## Findings

| ID | Class | Finding | Status |
|---|---|---|---|
| R1 | P1 | Hiding the terminal while Spiderweb is shown raises an exception | Reproduced |
| R2 | P1 | Source-changing commands still edit the hidden source from the canvas | Reproduced |
| R3 | P1 | Opening work exceeds the 8 ms UI slice limit | Measured |
| R4 | P1 | The full-run 20 ms sampler cadence is unmet | Confirmed from raw data |
| R5 | P2 | A refresh interrupted by Source can leave the graph blank | Reproduced only with a held worker |
| R6 | P2 | Rare opening stalls just over 50 ms have no attribution | Measured, 3 of 360 |
| R7 | P2 | The typing comparison uses a control slower than the candidate | Confirmed from raw data |
| R8 | P2 | The small useful-paint pass depends on the measurement boundary | Measured |
| R9 | P3 | Smaller gaps in names, error reporting and test comments | Source reading |

There are no P0 findings.

### R1 · P1 · Terminal toggle raises an exception

- **Source:** `Source/Lazarus/LclMain.pas:1394`, in `TerminalAction`: `if Assigned(Editor) then Editor.Text.SetFocus else SetFocus;`
- **Evidence:** with Spiderweb shown and the Terminal page active, View > Toggle Integrated Terminal (Ctrl+`) raises `EInvalidOperation: Cannot focus a disabled or invisible window`. The same action with Source shown passes. LCL `TCustomForm.SetActiveControl` raises when the target cannot take focus.
- **Impact:** an ordinary IDE shortcut fails whenever the graph is shown. The line predates M8.2, but M8.2 is what hides the editor. The other source focus calls (1752, 1957, 2953) test `CanFocus`.
- **Remedy:** focus the canvas, or whichever surface is shown, when the source is hidden. Add a host test for hiding the terminal with the graph shown, with and without an open editor.

### R2 · P1 · Hidden source can be edited from the canvas

- **Source:** `LclMain.pas:1722` disables only the Edit category. `LclMain.pas:436` and `3098` leave Format Current File active.
- **Contract:** architecture section 7, "Disable source editing actions while canvas focus owns input."
- **Evidence:** with the canvas focused and the source page hidden, a native Ctrl+Shift+I message reformatted the hidden buffer. `int main(){int foo=1;return foo;}` became four lines and the graph stayed on screen. The control, Ctrl+D from the Edit menu, changed nothing.
- **Impact:** the user can change a file without seeing it. The change is undoable and is not saved by itself.
- **Also exposed, by source reading only:** Replace, Search Again, Rename Symbol, Code Completion, Code Actions and Toggle Breakpoint use the same hidden `Editor`.
- **Remedy:** gate every command that edits or depends on the visible source, or have it reveal Source first. Keep Save All, debugger, terminal, Git and close commands working. Test each gated shortcut through native key messages. The existing test checks only that the Edit menu is disabled.

### R3 · P1 · Opening work exceeds the 8 ms slice

- **Contract:** section 9 Active, "graph UI work slices ≤8 ms, no graph-induced stall over 50 ms". The contract tests repeat it. Neither exempts one-time work.
- **Source:** `LclSpiderweb.pas:730` `ShowPart`, `:766` `RevealPart`, and `LclMain.pas:1701` `ShowSpiderweb`. `LongestTick` times only `Tick`, so tests never apply 8 ms to these paths.
- **Evidence:** over 360 clean openings the menu command took 26 to 27 ms at the median and at most 30.0 ms at p95. Every opening had an interval over 8 ms between served messages, 22 to 23 ms at the median. The handoff reports 15 to 35 ms for each control dispatch.
- **Assessment:** native control creation of 15 to 35 ms is not permitted by the contract as written. It is inside the separate 50 ms stall limit, happens once per opening, and probably has little effect on the user. That supports an operator exception, but a reviewer cannot infer one.
- **Remedy:** split creation into slices of 8 ms or less, or record an operator-approved limit for one-time native creation. In both cases make the tests time the command and each reveal dispatch.

### R4 · P1 · Sampler cadence is unmet

- **Contract:** section 9 Peak accounting, "Sample at ≤20 ms and instrument allocation/queue high-water points to capture shorter spikes."
- **Evidence:** recomputed from the raw `samples.csv` files with a separate script. The high-priority sets pass 44 of 48 conditions. Failures are two of 24 no-tab and two of 24 active. The size sweep adds one active failure.

| Condition | Gap, ms | Overlap with high-priority witness, ms | Other evidence |
|---|---:|---:|---|
| `cad-high1/01-no-tab`, Exit | 20.441 | 2.58 | One collection in the measuring process |
| `cad-high1/03-active`, Open | 32.547 | 31.55 | Both witnesses stalled |
| `verify/cad1/02-active`, Open | 22.142 | 22.14 | Both witnesses stalled |
| `verify/cad2/02-no-tab`, Open | 32.381 | 2.00 | Normal witness overlapped 17.08 ms. IDE answered in 0.062 ms |
| `verify/f1000/02-active`, Open | 26.283 | not recorded | No attribution possible |

- **Attribution: an unresolved combination.** Scheduling outside the IDE explains two gaps well. The measuring process is a plausible cause of the collection case. The `cad2` gap hit the sampler thread alone, and the `f1000` gap cannot be attributed. The data show no IDE regression, because both modes fail equally and private bytes did not change across any of the five gaps. They do not prove its absence.
- **Correction to the handoff:** it says the witnesses kept running in the `cad2` failure. The high-priority one did. The normal-priority one had a 17.77 ms gap at that time.
- **Sampler priority change:** acceptable, because it makes the instrument less sensitive to unrelated load and the threshold did not move. It was chosen after failures, so `cad-normal1`, where all but one condition failed, is a separate population. It must stay in the record and must not be pooled.
- **Witness method:** sound as coincidence evidence. The witnesses are separate processes that query nothing. They cannot identify what occupied the processor.
- **Effect on the memory result:** small. The kernel job peak commit is continuous and does not depend on cadence. Its highest values in the size sweep were 11.7, 25.9 and 52.8 MB for whole process trees at 50, 1,000 and 10,000 files.
- **Remedy:** obtain the trace described below, or obtain a written operator exception that names these five failures and relies on the kernel peak and allocation high-water counters.

### R5 · P2 · An interrupted refresh can leave a blank graph

- **Source:** `LclSpiderweb.pas:831`, `if Value and ((FStage < 2) or (FScene = nil) or FScene.Preview) then InventoryChanged;` It does not check whether the retained scene belongs to the current epoch.
- **Evidence:** with the worker held in the preview build, Refresh, Source and Spiderweb left no scene after 5 seconds in three of three rounds. A manual Refresh recovered each time. Without the hold it occurred in 0 of 542 trials, idle and with all 16 logical processors busy.
- **Impact:** a blank canvas that says it is collecting and polls every 12 ms until the user clicks Refresh. No data is lost. It needs the preview build to outlast the settled capture, so it should be rare.
- **Remedy:** also call `InventoryChanged` when `FScene.View.Epoch <> FView.Epoch`. This remedy was not tested. Add the held-worker sequence as a regression test.

### R6 · P2 · Unattributed opening stalls

- **Evidence:** 3 of 360 clean openings blocked the first message for 52.0, 52.8 and 56.2 ms. The typical value is 27 ms. The project's own runs peaked at 36.1 ms, and its external probe on the real IDE at 33.3 ms over 12 openings.
- **Assessment:** normal-priority threads on this machine stall for up to 36 ms with no graph, which would explain the excess. No witness ran beside these openings, so that is an inference. The limit is not shown to be broken by the graph, and it is not shown to hold in the tail.
- **Remedy:** repeat at least 100 openings per size with witnesses, and attribute every value over 50 ms.

### R7 · P2 · The typing control is not a fair baseline

- **Evidence:** the no-tab control has p50 6.18 ms and p95 9.42 ms. The candidates have p50 2.71 ms and p95 of at most 4.37 ms. The control was slower in all four rounds. The reported "−5 ms increase" is a difference in setup, not an improvement.
- **Assessment:** absolute typing is good. The candidate maximum was 14.5 ms and no key exceeded 50 ms. The unused-resource pair separately shows edit p95 within 0.22 ms of M7. The relative 2 ms gate has not been demonstrated.
- **Remedy:** find out why the control is slower, then repeat with matched focus, timing and window state.

### R8 · P2 · Small useful paint depends on the boundary

- **Evidence at 50 files, limit 150 ms p95:** the new boundary gives 33.9 to 66.6 ms. The old one gives 136.7 to 149.2 ms in the four final paint runs. In this review the pump end gave 146.1 ms in a clean set and 164.6 ms in an earlier set of 120, part of which ran beside other work.
- **Assessment:** see the measurement audit. The new boundary is the better reading, but the old one has almost no margin.
- **Remedy:** record the chosen boundary in the contract. Report the time until all controls exist as a separate figure.

### R9 · P3 · Smaller issues

- `NameControls` runs only from a settled scene or the last reveal. If theme or DPI changes recreate native handles, accessible names may be missing until the next scene. Not reproduced.
- `SpiderWorker.pas:248` leaves a build silently if the reservation does not fit, so the pane would poll with no message. No reachable case was found.
- The comment above `TestSpiderFirstPaint` in `EditorTests.lpr` is joined to its neighbour, and another near `TestSpiderMotion` is cut short.

## Architecture audit

| Area | Result | Basis |
|---|---|---|
| Source editor ownership | Holds, except R1 and R2 | Host suite rerun, source |
| Worker cancellation, shutdown, retirement | Sound | Source, 20-cycle and slow-I/O logs, rerun of the host suite |
| Immutable scenes, stale epoch rejection | Sound. R5 is a missed restart, not a stale display | Source, held-worker test |
| Memory accounting and bounds | Sound | Source, kernel peaks, forced-overlap log |
| Graph completeness, spatial index, clipping, hit tests | Sound | Source, 1,724 core checks rerun, brute-force oracle design and log |
| Layout, pins, history, grouping | Sound | Source, host and interaction logs |
| Deferred control creation | Works, but breaks R3 | Source, timing |
| Virtual results, accessible names | Names present through MSAA. No screen reader run | Styles rerun, source |
| DPI and themes | Six simulated captures pass. Two inspected by eye | Styles rerun |
| Git isolation, debugger coexistence | Sound | Source, logs |
| Python and C/C++ service isolation | Sound. The structural units import no language client | Source, Python protocol pair rerun |

No semantic ingestion or added provider request was found. The core layers have no language-client imports, and the ordered Python peer trace matches the no-tab control.

One suspected fault was rejected. The Close button frees its own host inside its click handler. Thirty native closes under heaptrc finished with zero unfreed blocks and no LCL reference warning.

## Measurement audit

**Does deferred creation let input through?** Yes. Posted messages are served between dispatches. Pump totals of 60 to 125 ms are several dispatches, not one block. The longest served gap in the clean set was 32.1 ms.

**Is the response probe meaningful?** Partly. It sends messages, and Windows answers those ahead of posted messages and input, so it can under-report. This review measured from the start of the command to the first posted message served. The typical result agrees with the project's probe, and the tail is R6. Physical input remains untested.

**Is the 50 ms change faithful?** Yes, and it is stricter in one respect, because it now includes the command that the old check missed. It exposed a real 74.5 to 84.7 ms stall, since fixed. Stalls at Exit, up to 97 ms in the raw data, also occur without the graph.

**Is first useful paint a usable preview?** The contract measures "through the first presented, hit-testable scene". The canvas meets that: roots and children are present, the preview is flagged and a scripted selection resolves. The toolbar, search and results are not there yet. The contract says "disabled controls" fail, and this review reads that as ruling out a scene that cannot be used, not one whose side controls follow. The operator should confirm that reading. Paint is timed inside the process, not at the compositor.

**Is the 8 ms rule applied correctly?** No. See R3.

## GDI presentation

- **Application paths:** adequately bounded in every run with the display recorded on. The IDE no longer uses the bulk list fill that made the independent control slow.
- **Independent control:** a valid comparison for the empty-repaint case. It uses a plain panel and list box with no graph or worker, and earlier logs show 270.9 and 470.9 ms waits. Its filled-list modes still reach 55.9 ms with the display on, but they measure row insertion and do not represent current product code.
- **Display correlation:** one-sided. The recorded samples all have the display on: 42,007 in the final verification. The early slow runs did not record display state. This is enough to say the wait is not specific to Spiderweb. It is not enough to name display power management as the cause.
- **Workaround:** none is needed for acceptance. This is not a blocker. A display-off run is optional and needs operator approval, because it may lock the session.

## Evidence check

| Claim | Review result |
|---|---|
| 2,150 core checks, 1,724 Spiderweb | Log confirmed. Rerun without toolchains: 2,046 and 1,724 pass |
| 533 EditorTests passes | Log confirmed, no FAIL or SKIP |
| First EditorTests run, 15 failures | Confirmed as damaged Unicode test literals, repaired in `66da6b8` |
| 137 native host checks, repeated | Both logs confirmed. Rerun: 137 pass |
| Live GDB | Second run confirmed, 3 pass. The first failed on an outdated window title in the test |
| Python debugger | 198 pass, 2 skipped physical gutter clicks |
| Python protocol pair | Confirmed in the host rerun |
| Unused resources, 25 of 25 | Log confirmed |
| Active memory, forced overlap | Confirmed. Accounted peak 89,555,801 bytes |
| Typing | Absolute values confirmed. Comparison rejected, R7 |
| Pan, zoom, drag p95 at most 5.3 ms, hit test under 0.01 ms | Confirmed for direct handlers and repaint |
| Themes and DPI | Rerun: 41 pass |
| Shutdown and slow I/O | Logs confirmed |

Verified state: local and remote `m8-wip` both at `66da6b8` at the start. IDE, EditorTests and audit binaries match the recorded hashes. FPC 3.2.2, Lazarus 4.6, GCC 16.2.0, clangd 23.1.7.

### Review reproductions

The harness is a copy of `EditorTests` with an added mode. It is local and ignored, in `third_party/out/review-r/`: `src/review.inc`, `build.ps1`, `run.ps1` and `runs/`. Modes are `resume`, `commands`, `natural`, `fine`, `close` and `latency`. Clean latency runs are `q1*` and `q2*`.

Earlier latency runs are retained but not used for R3 and R6. `lat*` and `big*` counted the harness's own sleep against the graph. `fix*` under-reported command time, and other tools ran beside part of it.

## Outstanding manual checks

All tests here use native messages or direct handlers. These still need a person:

1. Physical keyboard, wheel, drag and gutter clicks, including Ctrl+` and typing in the terminal beside the graph.
2. A screen reader over the toolbar, search, results and canvas selection.
3. Actual display scaling at 100, 150 and 200%. The display ran at 125%.
4. What the screen shows while opening: preview, then controls, with no lasting blank area.

## Operator decisions

1. **8 ms slice.** Require smaller slices, or approve a stated limit for one-time native control creation.
2. **Cadence.** Approve an elevated trace, or grant a written exception for the five listed failures.
3. **Useful paint.** Confirm that a hit-testable canvas counts before the side controls appear.

**The trace, if approved.** One elevated Windows Performance Recorder session around repeated four-pair cadence runs, using the installed Windows Performance Toolkit. It needs context switches, ready-thread events, interrupts, deferred procedure calls and CPU sampling with stacks. It would show what ran while the sampler was ready but waiting. It records process names and activity across the whole machine, so the file should stay local. It needs one elevation prompt and no lasting system change.

## Path to GO

1. Fix R1 and R2 with native-message regression tests.
2. Resolve R3 and R4 by a fix, evidence or a written operator exception.
3. Fix R5 in the same pass, and rerun the attributed checks in R6 and R7.
4. Rerun the host, editor, interaction, styles, paint and debugger suites on the final build.
5. Complete the manual checks.

M8.3 has not started and should not start before a GO.
