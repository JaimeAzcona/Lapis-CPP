# M8.2.R · Independent acceptance review

**Current decision: GO.** Decided 2026-12-23 for product build `a9e3cab`. The operator confirmed all five manual retests and accepted the two exceptions below. The final qualification passes. The [closeout](#closeout--2026-12-23) separates what passed, what was accepted without passing, what is deferred and what was not tested.

The remediation was done and checked by the same reviewer who wrote the findings, so this update is not an independent review of the fixes. The original review of `66da6b8` follows the update, unchanged.

## Remediation update

| ID | Disposition | Evidence |
|---|---|---|
| R1 | Fixed, `39dfc68` | Hiding the terminal focuses the canvas. Tested by menu and by native Ctrl+`, with and without an editor. The old code fails the same test |
| R2 | Fixed, `39dfc68` and `74a7d6b` | Source commands are off while the graph is shown. Running renames and code actions are cancelled |
| R3 | Exception approved. Fixed further, `e08ebee` | 0 of 600 openings on `e08ebee` had a step over 40 ms, and 1 of 660 on `a9e3cab`, which is accepted as an isolated exception. Ten earlier exceedances on `74a7d6b` are kept |
| R4 | Exceptions accepted, not a pass under ordinary conditions | Five named failures excepted. Kept-awake runs accepted for M8.2: 96 of 96 before the last fixes, 40 of 40 on `a9e3cab`. Ordinary conditions still fail at times |
| R5 | Fixed, `39dfc68` | The epoch check restarts the capture. Three held-worker rounds pass |
| R6 | Measured, `e08ebee` | 0 of 600 openings had a wait over 50 ms, longest 39.0 ms. The earlier 57.3 ms wait is kept |
| R7 | Resolved, `af71418`. Remeasured on `a9e3cab` | The control was slowed by Windows text input. Earlier runs also typed into a covered editor. The comparison passes with the editor visible |
| R8 | Decision applied and tested | Select, inspect, zoom and pan work before any other control exists. Full readiness p95 is at most 283.2 ms, limit 300 ms |
| R9 | Fixed, `39dfc68` | Names return after a window is recreated. A reservation failure is shown. Comments repaired |

### R2 · Commands and late replies

- One list holds every command that edits the source or needs its caret: the Edit menu, Find, Replace, Search Again in both directions, Go to Line, the caret-based language commands, Format Current File, Toggle Breakpoint and Run to Cursor. The gate runs again after every state change that could switch them back on.
- The test sends each shortcut as a native message in both views. 33 are blocked in Spiderweb and 29 still work. Alt shortcuts and commands without a shortcut are not covered by it. Those outside the gate list are unchanged. The host suite separately runs Save All, closing, the terminal and debugger jumps with the graph shown.
- **Found during remediation:** a rename or code action already running when Spiderweb opened could still finish. Without the fix the test applied 3 edits in 2 files behind the graph. Requests that only navigate continue, because their answer shows Source.

### R3 and R6 · Opening time

Twelve runs of 100 openings, four at each size, through the real message loop, with witness processes beside them. A separate thread posts messages, and the wait for each is recorded.

| | 50 files | 1,000 files | 10,000 files |
|---|---:|---:|---:|
| Longest wait, highest run p95, ms | 33.1 | 31.9 | 30.4 |
| Longest wait, maximum, ms | **57.3** | 38.9 | 47.5 |
| Opening command, maximum, ms | **57.2** | 38.8 | **47.5** |
| Any reveal dispatch, maximum, ms | 36.9 | 31.9 | 33.7 |
| Graph UI tick, maximum, ms | 2.2 | 4.5 | 5.6 |

- **57.3 ms:** the UI thread used 13.9 ms of processor time, the normal amount. An unrelated normal-priority process stalled for 44.7 ms in the same interval, and a high-priority one for 2.3 ms. This points to the thread waiting for a processor. It does not show what held it.
- **47.5 ms:** 15.8 ms of processor time. The normal-priority witness stalled for 22.8 ms.
- Both were the first opening of their process. The other ten first openings took 8 to 27 ms, so this is not a regular first-use cost.
- Waits with nothing opening reached 30.9 ms in the same runs.
- The separate paint runs, 20 openings per size, all passed 40 ms and 50 ms.

### R4 · Cadence is still failing

These runs are new, so the approved exception does not apply to them.

| Run set | With Spiderweb | Without | Longest gap, ms |
|---|---:|---:|---:|
| `verify2`, size sweep | 2 of 6 failed | 0 of 6 | 28.5 |
| `verify3` | 9 of 18 | 2 of 18 | 39.7 |
| `verify4`, final build | 10 of 20 | 3 of 20 | 75.7, without Spiderweb |
| **Total** | **21 of 44** | **5 of 44** | |

- **The review's symmetry argument no longer holds.** It said both modes fail equally. The new failures fall mostly on the active side.
- **Many gaps are not specific to the IDE or the sampler.** In about half of the gaps that had a witness beside them, a high-priority process that queries nothing stalled for the whole gap. That also happened without Spiderweb.
- **Timing:** about two thirds of the active gaps outside the cleanup run begin within 30 ms of a scripted Open, Refresh or Close. The control sends no such commands, so the measuring script itself does more work in the active runs. The comparison is not matched in that respect. This is a possible cause, not a demonstrated one.
- **Private memory was not constant across every new gap.** Some span the release of a build or process exit, where it falls by up to 16.6 MB. Some span launch or opening, where it rises by up to 0.8 MB. The basis of the approved exception therefore does not carry over in full.
- **The memory limits do not depend on the cadence.** The continuous kernel job peak was at most 54.5 MB for whole process trees up to 10,000 files, and 69.4 MB with a forced overlap.

### R7 · Typing

Windows text input sometimes asks SynEdit for the caret position after a key. SynEdit then drops and retakes the focus (`lazsynimm.pas:352`). In the control this happened 61 to 78 times in 120 keys, against once in the other conditions. It depends on focus history, not on graph work. The audit build can now count these requests or turn input methods off.

| Final build, 480 keys each | p50, ms | p95, ms | Change in p95, limit 2 ms |
|---|---:|---:|---:|
| No tab, matched | 4.26 | 5.05 | |
| During the build | 2.77 | 3.06 | −1.99 |
| Settled | 2.82 | 3.78 | −1.27 |
| Opened, then closed | 4.32 | 5.10 | +0.05 |

The closed condition has the control's window layout and is the closest match. **Correction, fourth round:** in the two faster conditions the editor was covered by the blank panel, so it had little or nothing to paint. Those rows, and the same two conditions in `verify7`, do not show normal typing and are replaced by the [new measurement](#fourth-round--2026-12-23). Under ordinary conditions the three also pass, but against a slower control. One control key took 50.1 ms there. No key with Spiderweb exceeded 50 ms.

### R8 · First use and full readiness

First useful paint p95 on the final build was at most 46.1, 96.1 and 50.0 ms at 50, 1,000 and 10,000 files. The limits are 150, 300 and 600 ms. Full-interface readiness had a median of 122 to 138 ms, and its p95 ranged from 132.1 to 229.4 ms. A limit of 300 ms p95 at every size was proposed and later approved.

### Final verification

Final build `74a7d6b`. IDE SHA-256 `20801086…`, audit IDE `14e7fb26…`, EditorTests `a4e24117…`.

| Check | Result |
|---|---|
| Core, with toolchains | 2,150 pass, of which 1,724 Spiderweb |
| EditorTests, with toolchains | 535 pass |
| Native host | 168 pass. Six repeats on `14bb8ab` also passed |
| Paint, motion, interaction, styles | Pass |
| GDB, Python debugger | 3 pass. 198 pass, 2 physical gutter clicks skipped |
| Slow I/O, child exit | 3 pass, 5 pass |
| Typing, both input modes | Pass |
| Memory, overlap, cleanup | **Exit 1 on cadence.** The script checks cadence last, after its phase and release checks |
| Unused resources, on `14bb8ab` | 25 of 25 over four rounds. Repeated on the final build in the second round |

**Failed runs that are kept:**

- `verify2/host` failed once. A test focused the result list before it was revealed. Fixed in the test, `14bb8ab`.
- `verify2/unused` failed two Python checks: working set +1.11 MiB and edit p95 +1.93 ms, each against a limit of 1. Both builds switch between a slow and a fast state, and the control was slow in 5 of 10 runs against 6 of 10. The builds match within each state. The longer repeat passed.
- `verify2` cadence, overlap and cleanup did not start, because the script reused file names.

### Second round · 2026-12-23

The product build is unchanged, `74a7d6b`. The operator approved the 300 ms readiness limit, asked for a matched control, and kept the 40 ms, 50 ms and 20 ms limits.

**Matched control.** Until now the control received no commands. It now does the same script work at each step and posts one theme switch where the graph run posts its command (`b9c87b3`). A theme switch holds the UI thread for about 40 ms, longer than opening the graph, and does no graph work.

| `verify5` | With Spiderweb | Matched control |
|---|---:|---:|
| Conditions over 20 ms | 9 of 17 | 3 of 17 |
| Gaps over 20 ms | 14 | 4 |
| Gaps that begin within 5 ms of Open, Refresh or Close | 7 | 0 |
| Longest gap, ms | 51.8 | 36.5 |

- **The asymmetry persists.** One-sided Fisher p = 0.035. The rule was fixed before the run: asymmetric below 0.10. The unmatched script work does not explain it.
- **One gap is a harness fault.** A garbage collection in the measuring process falls in the 51.8 ms gap. It also stopped the first run before its fourth pair, so 34 of 36 conditions were measured. The failure is kept. Without that condition the result is 8 of 17 against 3 of 17, p = 0.07. The harness now closes the region safely and reports collections.
- **Attribution is still open.** In five of the seven gaps next to a command, a high-priority process that queries nothing also stopped for the whole gap, and the IDE had logged no graph event. User-mode timing cannot show what held the processors.
- **Totals on the final design:** 30 of 61 conditions with Spiderweb and 8 of 61 without, over `verify2` to `verify5`. The first 88 used the unmatched control.

**Opening time.** One reveal dispatch took 43.2 ms, over the 40 ms limit, at 1,000 files (`v5paint`). That run was about 20% slower than the earlier ones. The build without Spiderweb also started about 8% slower that day. The repeat passed, with a longest dispatch of 37.9 ms. The exceedances are now two commands and one dispatch. They remain failures.

**Readiness.** The test now enforces 300 ms p95. The highest p95 values in the two runs were 297.9 and 212.3 ms, both at 10,000 files. The first leaves almost no margin.

**Unused resources.** 25 of 25 pass on the final product build, over four rounds.

**Trace.** `tests/lazarus/trace-spider-cadence.ps1` records one kernel scheduling trace. It covers the cadence run and twelve first openings, so one trace serves both questions. It needs administrator approval and has not been run.

### Third round · 2026-12-23

The operator approved one elevated trace. It ran, stayed local and changed no system setting. The investigation led to one product change, `e08ebee`, and the complete verification was repeated on that build. No limit was changed and no new exception is claimed.

**What the trace shows.** It covers 221 s and all eight sampler conditions. It reached its 4 GB cap before the twelve planned first openings, and 33 buffers were lost.

- **Cadence:** no sampler gap failed while tracing. The longest was 7.2 ms. The trace therefore cannot attribute the earlier failures directly.
- **Interrupts and drivers:** no interrupt or deferred procedure call ran longer than 2 ms.
- **Control creation:** over four openings, about 40% of the time was spent waiting for the lock that all programs share when they create or change windows. The display driver's helper process and other desktop programs held it most. The measuring script held it for 4 to 9 ms per opening. About half was processor time, part of it the cost of tracing.

**Cadence: evidence for delayed processor wake-up.** `-KeepAwake` runs idle-priority threads that stop processors from entering idle states. The sampler, the 20 ms limit and the IDE's priority do not change. Conditions alternated between normal and awake on `74a7d6b`:

| `awake` | Normal | Kept awake |
|---|---:|---:|
| Conditions over 20 ms | 3 of 16 | 0 of 16 |
| Conditions with a gap over 10 ms | 6 of 16 | 0 of 16 |
| Longest gap, ms | 32.3 | 3.0 |

The 10 ms comparison gives p = 0.009. The 20 ms comparison alone is too small to be conclusive. All 80 later kept-awake conditions also pass: 40 on `74a7d6b` (`verify6b`) and 40 on `e08ebee` (`verify7`), with a longest gap of 3.6 ms.

- **Supported:** the gaps depend on processors going idle, which is outside the IDE.
- **Not separated:** Windows power management and the hypervisor. Either could delay the wake-up.
- **Not explained:** why the failures fell more often on the Spiderweb side.
- **Not measured:** the cadence of `e08ebee` under ordinary conditions. Expect it to fail at times, as before.
- **One anomaly:** in `verify6b` both witnesses stopped for 367 and 396 ms in a no-tab condition while the sampler's longest gap was 2.5 ms.

**Opening: the application's part is fixed.** About 23 of the 28 ms in the opening command was one layout pass that created many windows. An outside delay on top of that could pass 40 ms. The Source/Spiderweb/Close buttons and the search controls now get their windows in dispatches of their own, after the structure is painted. There are six parts instead of four.

| Ordinary conditions | `74a7d6b`, `verify6b` | `e08ebee`, `verify7` |
|---|---:|---:|
| Openings | 200, at 50 files | 600, 200 at each size |
| Steps over 40 ms | 7 | 0 |
| Longest step, ms | 47.1 | **39.0** |
| Longest wait, ms, limit 50 | 47.3 | 39.0 |
| Highest readiness p95 per run, ms | 161.3 | 189.6 |

- The 39.0 ms step was a first opening that used 8.8 ms of processor time. The rest was waiting. Outside delays still occur, so the margin is thin, and a later run could exceed 40 ms.
- During the 600 openings a normal-priority witness had 68 gaps over 20 ms, up to 49.6 ms. The passes were not obtained on a quiet machine.
- The cost is slightly later readiness. In the paint suite the highest p95 was 283.2 ms, against the 300 ms limit.

**Final verification, `verify7`, product `e08ebee`.** IDE SHA-256 `8681874F…`, audit IDE `060CB1CC…`, EditorTests `264933B8…`. The rules were fixed before the run and nothing was excluded.

| Check | Conditions | Result |
|---|---|---|
| Core with toolchains, EditorTests | Ordinary | 2,150 and 535 pass |
| Native host | Ordinary | 170 pass |
| Slow I/O, child exit, GDB, Python debugger | Ordinary | 3, 5, 3 and 198 pass. 2 physical gutter clicks skipped |
| Paint and motion twice, interaction, styles | Ordinary | Pass. Useful paint p95 at most 54.0 ms, graph tick at most 4.1 ms, close at most 45.3 ms |
| Typing, both input modes | Ordinary | Pass. Matched p95 changes −1.95, −2.11 and +0.08 ms, limit 2 ms |
| Unused resources | Ordinary | 25 of 25 |
| Sampler matrix, sizes, overlap, cleanup | **Kept awake** | 40 of 40 within 20 ms, longest 3.6 ms |
| Kernel job peak, whole process tree | Kept awake | 11.7, 25.6 and 54.4 MB at 50, 1,000 and 10,000 files. 69.3 MB with a forced overlap |

**Failures that are kept.** None of these is excused by the later passes:

- 30 of 61 Spiderweb conditions and 8 of 61 controls over 20 ms in `verify2` to `verify5`, and 3 of 16 in the normal half of `awake`.
- Opening on `74a7d6b`: commands of 57.2 and 47.5 ms, a dispatch of 43.2 ms, and seven steps over 40 ms in `verify6b`. The first was also over 50 ms.
- One Close of 52 ms in a normal block of `awake`, over the 50 ms limit. Its cause was not found.
- `verify6` was stopped and is not used. The first keep-awake helper did not exit and ran beside it. The helper was fixed and the run repeated as `verify6b`.

### Fourth round · 2026-12-23

The operator did the [manual checks](M8_2_MANUAL_CHECKS.md) on `e08ebee`. Two passed, three passed partly, one failed and one was blocked. `a9e3cab` fixes what they found.

| Finding | Cause | Fix |
|---|---|---|
| **Source**, the project tree and Ctrl+O show a blank editor | The Spiderweb panel had the same area as the editor. Its "send to back" ran before it had a window, and Windows then put it on top. The editor was active, focused and "visible", but covered | The editor and Spiderweb now have an area of their own. With Source shown, the panel is only the strip of buttons above the editor, so the two never overlap |
| Letters do not reach the terminal | The main window clears each key it sends to the terminal. The LCL then discards the character of that key. Enter works because it needs no character. **This dates from M5.3 (`f195db9`), not M8.2** | Keys that type, AltGr included, now pass. Shortcuts are still held back from the menus |
| Opening a file from the graph shows a blank editor | The blank editor above. The right document was opened, once | None of its own |
| A double-click in the project tree seems to do nothing | Not reproduced separately. On `e08ebee`, 20 of 20 double-clicks chose the right tab, behind the cover | Enter now opens the selected file too. Retest asked |
| `main.cpp` appears twice | Most likely two different files with one name: the profile's history holds a second `main.cpp` in another folder. The IDE compares full paths without regard to case, so one path gets one tab | Such tabs and tree entries now show the folder, as in `main.cpp (demo)` |
| Space is not announced | Only a changed name was reported, and Narrator does not read that after Space | The canvas answers UI Automation and sends a notification |
| Narrator reads whole paths | The path was part of the name | Short names, such as "helper.cpp, file in Library". The path is the description |
| White strip in the dark menu bar | Each theming call deleted the brush the menu was using | The brush is kept while its colour is unchanged |
| White tab arrows, faint search hint | Windows drew them for a light window | Both are drawn in the dark colours |

Also changed: an editor opened over the graph now has dark scroll bars, and **Reset layout** keeps the zoom unless nothing would be in view.

**Why the tests passed.**

- The view tests asked whether the editor counted as visible and focused. A covered window is both. Nothing asked which window was on top.
- The terminal tests sent the finished character straight to the terminal. The main window, where the character was lost, never took part.
- The accessibility test read the name on request and did not check that a change was delivered.

`test-ide-views.ps1` now runs the built IDE on a hidden desktop. It clicks and types through window messages, checks which window is on top and listens as a screen reader does. On `e08ebee` it fails 18 of 39 checks, among them each blocking defect. On `a9e3cab` all pass. The host tests also check the topmost window, and send keys instead of characters.

**Results on `a9e3cab`.** IDE SHA-256 `3C175D03…`. Evidence is in `verify8`. All suites ran on a hidden desktop, so nothing took the operator's focus.

| Check | Result |
|---|---|
| Real IDE, `test-ide-views.ps1` | 39 pass |
| Core with toolchains, EditorTests | 2,152 and 535 pass |
| Native host, slow I/O, GDB | 170, 3 and 3 pass |
| Python debugger | 205 pass, 9 physical input checks skipped |
| Opening, 300 timed at 50, 1,000 and 10,000 files | Longest step 19.0 ms, limit 40. Readiness p95 at most 128 ms, limit 300 |
| Paint, interaction and styles, 360 more openings | **One opening exceeded two limits**, see below. The rest pass. Useful paint p95 at most 42.0 ms, readiness p95 at most 229 ms, close at most 26.3 ms |
| Typing with the editor visible, both input modes | Pass. p95 changes at most +0.47 ms during the build, +0.13 ms settled and +0.01 ms after closing, limit 2 ms |

- **One slow opening, not excused.** In `paint2`, opening 7 at 10,000 files had one step of 44.9 ms (limit 40) and one graph tick of 9.4 ms (limit 8). Every step of that opening was slow, including one that only reads a list, so a pause outside the IDE is likely but not proven. It did not recur in four repeats of 20 openings.

- **Conditions differ from `verify7`.** A hidden desktop avoids other programs' windows, so the shorter times are not a proven improvement.
- **Test failures, corrected.** The first interaction run had three. Two tests assumed that Reset layout refits the view. The third counted a normal last paint of the opening as repainting: opening the empty graph painted 3 times in the 31 other runs examined, and this run had started counting after 2. The second interaction run had one, a node 61 pixels wide that rounded to 60 after a move. The first host run had one, because the test sent Enter before the letter had become a character. The product was not changed for any of these.
- **Not covered.** Physical input, a real Narrator and 200% scaling. The Python debugger skipped 9 physical input checks, which need the visible desktop. `test-terminal.ps1` was not run, because it takes over the keyboard.
- **Cadence was not measured again in this round.** The closeout below has the later runs. No earlier failure is withdrawn.

### Closeout · 2026-12-23

**M8.2 is GO and complete.** Product commit `a9e3cab`, IDE SHA-256 `3C175D03…`. Verification commit `5d20ab1`. Every later commit changes only tests and documents. M8.3 has not started, and nothing was merged.

**Final qualification, `verify9`.** The memory and cadence runs had been done on `e08ebee`, so they were repeated on `a9e3cab`. The limits were written down first and no run was excluded. Everything ran on a hidden desktop.

| Check | Conditions | Result |
|---|---|---|
| Sampler cadence, limit 20 ms | **Kept awake** | 40 of 40, longest gap 4.6 ms |
| Extra private memory at peak, limits 24, 64 and 128 MiB | Kept awake | 2.0, 16.9 and 31.1 MiB at 50, 1,000 and 10,000 files |
| Forced overlap of two graphs at 4,200 files | Kept awake | 51.1 MiB extra. Accounted peak 89,556,507 bytes, reservation 96 MiB |
| 20 open and close cycles, then 60 s | Kept awake | GDI and USER objects and handles do not grow. 1.5 MiB more private memory than the control |
| Private memory left 5 s after closing, investigate above 5 MiB | Kept awake | At most 3.7 MiB more than the control |
| Unused resources against M7 | Ordinary | 25 of 25 |
| Native host, with cancellation, shutdown and language-server isolation | Ordinary | 170 pass |
| Slow disk, child exit, real IDE views | Ordinary | 3, 5 and 39 pass |
| 20 openings and an exit while a screen reader client listens | Ordinary | 7 pass |

- **New check.** `test-spider-listener.ps1` covers a gap: the canvas gained an accessibility provider, and nothing had closed the graph or exited normally while a client was using it.
- **Isolation.** The graph units import no language client. The transport, session and document units are identical to M7. With the graph open, neither fake server received a message, and the Python traffic matched the control.
- **Core, EditorTests, GDB and Python debugger** results are those of the fourth round, on the same product build.

**Two shifts inside the limits, from a direct comparison of M7, `e08ebee` and `a9e3cab`:**

- Idle private memory is about 0.2 MiB above M7, limit 0.5. `e08ebee` did not show this. The accessibility libraries now loaded at startup are the likely reason.
- Typing p95 fell from 4.6 to 2.6 ms. The old code set the tab caption twice for each key in a modified file. The new code sets it only when it changes. That explanation comes from reading the source.

More private memory was left after closing than in `verify7`, where it was at most 1.2 MiB. The hidden desktop and the product both changed in between, so the reason is not known. It did not grow over 20 cycles.

**Accepted exceptions. None of these is a pass.** Their causes are not proven, the limits are unchanged, and nothing carries over to later milestones.

| Exception | Scope |
|---|---|
| Native control creation may take up to 40 ms in one step instead of 8 ms | One-time creation only |
| Five named cadence failures | Those five only |
| Cadence qualified with processors kept awake | M8.2 only. Ordinary conditions did not pass, and all their failures stay on record |
| One step of 44.9 ms and one graph tick of 9.4 ms | One opening of 660 |

The other [failures that are kept](#third-round--2026-12-23) came from earlier builds. They remain failures and are not covered by these exceptions.

**Deferred.** Clicking an empty part of the graph does not clear the selection. This is for later Spiderweb polish.

**Not tested.** AltGr typed by a person, 200% scaling on a real display, the light theme at 150%, `test-terminal.ps1`, and 9 physical-input checks that the Python debugger suite skipped. The operator tested C++ and Python gutter clicks by hand, on `e08ebee`. The [manual checks](M8_2_MANUAL_CHECKS.md) show what was confirmed on which build.

**Next.** [M8.3a baton](M8_3A_BATON.md). It starts only when the operator says so.

---

# Original review · 2026-12-22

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
