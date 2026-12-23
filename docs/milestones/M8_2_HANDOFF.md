# M8.2 · Structural Spiderweb work-in-progress checkpoint

## Resume here · 2026-12-23 · NO-GO pending a cadence decision and the manual retest

This section supersedes every list below. The [review](M8_2_REVIEW.md#fourth-round--2026-12-23) has the evidence. The product build is `a9e3cab`; later commits change only tests and documents. Continue on `m8-wip` in `C:\Users\jazco\.codex\worktrees\m8-wip\Lapis-CPP`. Keep `sol-m82-code.txt` and `sol-m82-followup.txt` untracked. No merge, semantic integration or M8.3 before the operator confirms final acceptance.

**Done:** every review finding except R4, and every defect from the operator's first manual round. The approved trace has run, and that approval is used up. The functional suites and targeted timing pass on `a9e3cab`. The memory and unused-resource runs are from `e08ebee`. Do not reopen these without new evidence.

**Open, both for the operator:**

1. **Cadence, R4.** The 20 ms limit is met in 96 of 96 conditions with processors kept out of idle states (`-KeepAwake`), and fails at times without that. The operator decides whether the kept-awake runs satisfy the gate. Do not treat this as accepted, and do not extend the five-failure exception.
2. **Manual retest.** Five short checks, in [M8.2 manual checks](M8_2_MANUAL_CHECKS.md). None is done.

**Next:** record both answers. If the cadence evidence is accepted, write the decision into the [architecture](M8_ARCHITECTURE.md#m82-operator-decisions--2026-12-22) and [contract](M8_CONTRACT_TESTS.md#m82-approved-clarifications--2026-12-22). Fix anything the manual checks find, then ask for final acceptance. Do not start another measurement campaign.

Evidence is local and ignored: `third_party/out/m82/final/` (`trace1`, `awake`, `verify6b`, `split-host1`, `verify7`, `verify8` and the earlier sets) and `third_party/out/review-r/runs`. The run scripts are `third_party/out/m82/verify7.ps1` and `perf8.ps1`. Run anything that opens windows through `HiddenDesktop.cs`, so it does not disturb the operator. When a test asks whether something is visible, check the topmost window as `test-ide-views.ps1` does: a covered window still counts as visible. `trace1/kernel.etl` takes 4 GB and can be deleted once the operator no longer wants it.

## Review checkpoint · 2026-12-22 · superseded by the section above

The [M8.2.R review](M8_2_REVIEW.md) examined `66da6b8` (product `eacc6b5`) and decided **NO-GO**. This section supersedes every continuation list below. Continue on `m8-wip` in `C:\Users\jazco\.codex\worktrees\m8-wip\Lapis-CPP`. Keep `sol-m82-code.txt` and `sol-m82-followup.txt` untracked. No semantic integration, merge or M8.3 before a GO.

The review changed no production source and granted no exception. The structural core, worker, memory bounds and language-service isolation held up.

### Blockers

1. **R1.** Hiding the terminal while Spiderweb is shown raises `EInvalidOperation` (`LclMain.pas:1394`). Reproduced.
2. **R2.** Format Current File edits the hidden source while the canvas has focus. Only the Edit menu is disabled. Reproduced.
3. **R3.** The opening command and control dispatches exceed the 8 ms slice limit, which has no one-time exemption.
4. **R4.** The 20 ms sampler cadence is unmet: 44 of 48 conditions, plus one failure in the size sweep. Attribution is unresolved.

### Next actions, in order

1. Fix R1 and R2. Test them through native key messages, including Replace, Search Again, Rename, Completion, Code Actions and Toggle Breakpoint.
2. Fix R5 in the same pass: returning to the graph after an interrupted refresh can leave it blank (`LclSpiderweb.pas:831`). Use the held-worker sequence as the regression test.
3. Get the operator decisions on the 8 ms slice, on an elevated trace or written cadence exception, and on useful paint before the side controls appear. Do not elevate or waive a gate without them.
4. If R3 is not excepted, split native control creation into slices of 8 ms or less. In both cases time the command and each reveal dispatch in the tests.
5. Repeat the opening-stall check with witnesses (R6), and the typing pair with a matched control (R7).
6. Rerun the host, editor, interaction, styles, paint and debugger suites on the final build.
7. Complete the manual checks: physical input, a screen reader, real display scaling and what the screen shows while opening.

The review harness is local in `third_party/out/review-r/`.

## Checkpoint submitted for review · 2026-12-22 · superseded by the section above

Continue on `m8-wip` in `C:\Users\jazco\.codex\worktrees\m8-wip\Lapis-CPP`. Keep `sol-m82-code.txt` and `sol-m82-followup.txt` untracked. Evidence for this pass is local in `third_party/out/m82/final/`. No semantic integration, merge or M8.3.

### Interaction, themes and DPI: done, pending independent review

- The toolbar wraps and sizes each button to its caption. The search field starts empty. The inspector takes at most a third of the side panel and keeps its full text in a hint. The result column leaves room for the vertical scroll bar, so the list has no horizontal one.
- A pin stores a world position for one grouping and scope. An inventory change lays out other nodes around it. The selected node stays under the camera when rows above it change. Ctrl+arrows pan. Shift+arrows move and pin the selected node.
- The canvas window text carries its name and selection. The grouping, search and result controls have native accessible names through the Windows annotation service. Opening the graph in the dark style now themes its native controls.
- Opening the pane batches layout instead of repeating it for each control.

`EditorTests --spider-paint -c <fresh> 50 interaction` checks 57 real edge crossings and a grid over the canvas against an independent brute-force oracle, edges whose two nodes are outside the view, partial repaint equality, label clipping, layout and pin stability through file creation, removal and Refresh, native key messages, Tab order and MSAA names. `50 styles` checks caption fit, at least three result rows and an empty search field in both styles at 96, 144 and 192 DPI, and fails on a blank window capture.

| Log | Result |
|---|---|
| `interaction-1`, `styles-1` | Failed. Test geometry produced no crossing, the MSAA read was malformed, two result rows at 192 DPI, useful p95 152.7 ms |
| `interaction-2`, `styles-2` | Interaction assertions passed. Useful p95 170.0 and 151.0 ms failed. Captures were blank |
| `styles-3`, `interaction-3`, `fifty-1`, `fifty-2` | One layout pass. Useful p95 144.8, 154.5, 146.9 and 150.5 ms. Ticks of 13.2 to 15.1 ms failed because publishing rows resized the column |
| `styles-4`, `fifty-3` | Passed. Useful p95 143.7 and 139.4 ms, longest tick 4.731 and 4.862 ms |
| `host-1` | 137 PASS, exit 0 |

The actual display ran at 120 DPI. The 96, 144 and 192 DPI cases are simulated LCL changes. Automated messages and direct handlers only. Physical keyboard and mouse, a screen reader and compositor output are unverified.

### Presentation stall: not reproduced with the display on

`DisplayProbe.cs` records the console display state beside each run. With it on throughout, `blit1` (a window with no LCL code) peaked at 3.41 ms after idle periods up to 1,000 ms. `large-1` to `large-3` opened the 10,000-file graph 60 times with a longest pump, close or repaint of 31.383 ms. This strengthens the display-state correlation. It does not prove the cause.

### Ordinary cadence: gate still open

`cad-normal1` ran four pairs with the original sampler priority and exited 1. No-tab/active maxima were 34.690/36.689, 11.190/34.882, 34.186/31.685 and 34.218/33.506 ms. A thread that queries nothing stalled at the same instants, while one in a high-priority process never exceeded 10.41 ms. The gaps are sampler scheduling, present in both modes. `measure-spider-memory.ps1` now runs its sampler at high priority and can record both witnesses and IDE response time. The threshold is unchanged. `analyze-spider-cadence.ps1` attributes each gap. 

### Opening stall: found and fixed after `7291905`

External response sampling of the real IDE showed that View > Spiderweb itself blocked input for 74.5 to 84.7 ms in all eight high-priority active conditions. That breaks the 50 ms stall budget. Earlier paint checks missed it because their pump timing began after the command returned. Stack samples put the time in creating and showing about 24 native windows, plus form-wide LCL layout passes.

- The command now reserves the panels, shows the canvas and runs the first capture slice. After the first scene paints, two halves of the toolbar, grouping and search, and the result list each get their windows in a dispatch of their own. A slow inventory holds them back for at most 200 ms.
- The worker posts one message to the canvas for each delivered scene, because Windows can deliver the 12 ms poll timer tens of milliseconds late. The timer remains as a fallback. The canvas paints before that message returns, so a settled scene cannot hide its preview. `host-3` and `host-4` failed on exactly that before the fix.
- `slice-1` to `slice-6`, `rep-*`, `early-*`, `notify-*` and `half-*` are the intermediate builds, including their failures.

**Two measurement changes for the reviewer to judge.** `EditorTests --spider-paint` now asserts the 50 ms budget on the longest time the main window leaves another thread's message unanswered, from before the command to the settled scene. It previously asserted the length of one message pump, which excluded the command and now contains several dispatches with input served between them. That pump total is still logged as `PUMP` and reaches about 60 to 125 ms. The first useful scene is now timed at the first message fetch after its paint instead of at the end of the pump. The old value is still logged as `FIRST at_pump_end_ms`.

| Final build, display on | 50 files | 1,000 files | 10,000 files |
|---|---|---|---|
| Useful p95, `paint-1` / `paint-2`, ms | 66.6 / 37.8 | 35.9 / 38.0 | 37.2 / 58.4 |
| Settled p95, ms | 144.9 / 140.8 | 143.3 / 149.0 | 490.9 / 512.6 |
| Longest unanswered, ms | 35.2 / 31.3 | 36.1 / 30.8 | 31.7 / 32.7 |

`host-5` to `host-7` passed 137 checks each. `interaction-8`, `styles-10` and `motion-3` passed. `slow-1` passed 3 checks on the build before the preview-paint fix.

The control dispatches are one-time native window creation of roughly 15 to 35 ms each. They are under the 50 ms stall budget but above the 8 ms slice budget, which the tests apply to capture, scene and row work.

### Ordinary cadence: gate not met

The 20 ms full-run threshold is unchanged and no run is discarded. With the sampler at high priority, six sets of four pairs on the 4,200-file fixture gave 44 passing conditions out of 48. Three of the six sets failed.

| Set | Conditions over 20 ms |
|---|---|
| `cad-high1` | no-tab 20.441 ms at Exit, during a garbage collection in the measuring process. Active 32.547 ms at Open |
| `cad-high2`, `ui-slice1`, `verify/cad3` | none |
| `verify/cad1` | active 22.142 ms at Open |
| `verify/cad2` | no-tab 32.381 ms at Open |

The size sweep `verify/f1000` also had one active gap of 26.283 ms, with no witness recorded. `f50`, `f10000`, overlap and cleanup had none.

**Attribution.** Failures occur in both modes, two each in the 48 conditions. In both active failures an independent high-priority process that queries nothing stalled at the same instant, by 31.570 and 22.178 ms. In the `cad2` no-tab failure the witnesses kept running and the IDE answered in 0.062 ms, so only the sampler thread was delayed. Sampler queries took under 0.02 ms in every attributed gap. This points to Windows scheduling outside the IDE. It is not proven, because a kernel trace needs elevation, which this session did not have. **The reviewer must decide** whether to accept this evidence, ask for an elevated trace, or keep the gate closed. This pass does not waive it.

### Presentation stall: the open question

No long GDI wait recurred in this pass with the display recorded on, including 42,007 state samples across the final verification. A causal test would switch the display off during a run. That affects the operator's desktop and may lock the session, so it was not done.

### Final verification

Product sources are those of `eacc6b5`. Logs are in `third_party/out/m82/final/verify/`. AC power, display on, actual display at 120 DPI.

| Check | Result |
|---|---|
| Core with toolchains | 2,150 checks, 1,724 of them Spiderweb |
| IDE and audit IDE builds | exit 0 |
| EditorTests with toolchains | `editor2`: 533 PASS, no FAIL or SKIP |
| Native host, including the Python protocol pair | `host`, `host2`: 137 PASS each |
| SlowIO, child exit | 3 PASS, 5 PASS |
| Live GDB with Spiderweb | `gdb2`: 3 PASS |
| Python debugger widgets, CPython 3.14.3 | 198 PASS, 2 SKIP: physical gutter clicks, IDE window not in the foreground |
| Unused pair against the M7 control | 25 of 25 metrics |
| Typing p95 increase, mid-build and settled | -5.05 and -5.51 ms, limit 2 ms |
| Active private peak increase, 50 / 1,000 / 10,000 files | 2.1 / 18.4 / 29.4 MB at most |
| Forced overlap, 20-cycle cleanup | exit 0. Accounted peak 89,555,801 bytes under the 96 MiB reservation |
| Useful p95, two runs, 50 / 1,000 / 10,000 files | at most 35.6 / 44.2 / 46.7 ms |
| Settled p95 | at most 149.2 / 150.2 / 546.6 ms |
| Pan, zoom, drag p95 | at most 5.3 ms |
| Longest unanswered interval while opening | 36.051 ms |
| Real IDE response while opening, 12 active conditions | 21.7 to 33.3 ms |

The first `editor` and `gdb` runs failed and are retained. `editor` had 15 failures because a scripted edit in `7291905` re-encoded the Unicode literals in `EditorTests.lpr`. All 38 affected lines now match `ee267a6`. `gdb` looked for the canvas by its former window title, which now carries the accessible text. Both were test defects. IDE response stalls of 40 to 76 ms at Exit occur equally without the graph.

SHA-256: IDE `5FDA08A3…9B6`, EditorTests `89A234AB…464`, audit IDE `52DF6FF5…3AA`.

### Not verified

Physical keyboard and mouse, a screen reader, compositor output, and real display scaling other than 125%. The 100, 150 and 200% cases are simulated LCL changes.

### Next action

Independent M8.2 acceptance review. Do not begin M8.3 before it. The decisions for the reviewer are the cadence gate, the two paint measurement changes above, the one-time control dispatches above 8 ms, and whether to run the display-off or elevated-trace experiments.

## Presentation and visual state at `ee267a6`

Continue on `m8-wip` in `C:\Users\jazco\.codex\worktrees\m8-wip\Lapis-CPP`. Keep `sol-m82-code.txt` and `sol-m82-followup.txt` untracked. Evidence is local in `third_party/out/m82/review/` unless specified. No semantic integration, merge or M8.3. [Architecture](M8_ARCHITECTURE.md) · [Contract tests](M8_CONTRACT_TESTS.md) · [M8.1](M8_1_HANDOFF.md).

### What changed since d0842f0

- `9b602c9` shares the typing sampler with a second-opening all-thread probe. `08446cd` replaces per-row native list inserts and WM_SETREDRAW with a read-only owner-data TListView. It also separates a pending source Git refresh from graph-only navigation. `v1` and `v2` each passed 124 host checks, including list Home/Down, 20 retirement cycles, one deferred source refresh and zero graph refreshes. The earlier uninstrumented Git failure cannot be attributed conclusively.
- `786d0c0` added the deterministic TPyright peer. `peer2.log` passed 13 checks with matching capabilities and the full seven-message no-tab/graph trace through exit, no extra requests and no closed-member binding. `4260966` added indexed nodes and containment segments, hover, edge selection and Space. `motion1.log` passed 51 checks at 1920×1080, 120 DPI, 20 openings and 200 samples per action per size. See the next section for individual p95 values. Those checks missed long dispatches.
- This checkpoint extends EditorTests to time the full open pump, close and source repaint separately from the 8 ms tick. It adds an isolated native control and DPI/theme captures. No experimental production buffering changes retained. Automated messages and direct LCL handlers only. No physical input, screen reader or compositor verification.

### GDI finding and final verification

**Confirmed.** The stall survives removing list redraw toggles. Both selection conditions blocked at NtGdiBitBlt. Keep `probe9` and `probe10` (stdout, module bases, thread samples). The message probe in `hooks2.log` observed 16 slow result-view WM_PAINT dispatches. Disabling that view's LCL buffer moved the block to close (18/20, maximum 414.184 ms in `native2.log`). Hiding the list did not eliminate it (`nolist1.log`). Disabling host buffering moved it to EditorPageControlLeft repaint (17/20, maximum 477.542 ms in `hostbuffer1.log`). Even a blank canvas reproduced it (`blank1.log`). A separate canvas bitmap failed at 393.626 ms (`dib1.log`). These were diagnostic variants only.

**Independent control.** `isolated.log` has 20 trials per mode. A panel and standard list box without Spiderweb or workers showed maxima of 1.070/29.240 ms after 50 ms idle and 270.851/254.955 ms after 500 ms idle, without/with a 300-row frozen fill respectively. The long wait occurs even without filling. Test idle intervals are outside the measured calls and never used to defer IDE work. Windows 11 Home 10.0.26300, AMD Radeon display at 1920×1080 and NVIDIA RTX 4060 Laptop GPU. The initial AC display timeout was 120 seconds. An awake request alone did not eliminate stalls (`awake-isolated.log` mode 2 maximum 470.910 ms). The user reported the screen lit up during the prompt and disabled sleep. A display power-state effect is plausible. No driver or power-state cause proven.

**Retained failures.** During that transition `awake1.log` failed small zoom, small useful p95 (169.134 ms), small/medium ticks (20.374/10.063 ms) and medium dispatch (54.614 ms). Large passed, with longest dispatch 32.332 ms. `styles1.log` passed all six light/dark 96/144/192 LCL DPI geometry comparisons but failed small tick (9.129 ms) and useful p95 (192.113 ms). The style test overlapped the start of the awake experiment. Inspect `styles1/style-*.bmp`. At 96 DPI some buttons clip, the search field displays its component name, and at 192 DPI the inspector can squeeze out the list. These are simulated DPI changes. Visual acceptance is open.

**Wind-down checks.** The pinned Win64 incremental EditorTests build linked successfully (`winddown-build.log`, 47,214 lines, 126 warnings). After the user's display confirmation, `lit-isolated.log` completed all 80 trials. Modes 0–3 peaked at 1.596, 57.642, 29.790 and 66.033 ms. The independent long-idle empty repaint improved, while the old bulk fill still exceeded 50 ms. Screen power was not continuously monitored. `lit-paint.log` passed 15 checks with zero failures in 20 openings at 10,000 files. Useful/settled p95 134.077/617.629 ms, worst tick 5.471 ms and worst open pump, close or source repaint 22.036 ms. Opening two tick 4.001 ms, pump 10.572 ms, close 20.490 ms and source repaint 4.978 ms. This single repeat does not clear the intermittent blocker.

**Ordinary cadence failed.** Pinned audit IDE built (`audit-IDE.log`, SHA in `ordinary1.log`). Matched 4,200-file pairs in `ordinary1/summary.csv` reached 16.997 ms no-tab then 14.090 active, 26.536 active then 16.550 no-tab. Private peak deltas 28,946,432 and 28,540,928 bytes. In `02-active/samples.csv` two intervals exceeded 20 ms after CloseTab. At QPC 2367768819326 and 2367779456485 the gaps were 26.5359 and 24.5716 ms. Prior queries took 0.0396 and 0.0325 ms, GC count unchanged at 294. Worker reap at 2367771000828 was between them. The missing time lies outside sampler queries. Scheduling is plausible, and an IDE regression is not established. Keep the full-run gate open.

### Next actions in priority order

1. Repeat isolated and integrated runs in matched, recorded display states. Check PUMP, DETACH, tick and sampled stacks together. Avoid moving a wait to the next control. No threshold changes. Check the full 20 ms cadence and query durations against both no-tab controls.
2. Fix the screenshot defects and repeat style and keyboard checks. Add explicit crossing-edge, clipping, layout/pin stability and accessibility coverage. Confirm the remaining structural interaction requirements against section 7 and the contract.
3. Repeat final pinned builds, toolchain regressions, native host including the Python pair, lifecycle, debugger, unused/active memory, typing and interaction pairs. Keep physical terminal and large-project input checks separate. Only then assess readiness for independent M8.2 review.

### Reproduce from checkout root in PowerShell

Use fresh paths, the pinned SDK, an idle desktop with the display lit, and run serially. The final incremental build used `powershell.exe -NoProfile -File third_party/out/m82/quick-build.ps1 EditorTests third_party/out/m82/review/winddown-build.log`. The tracked build command below also runs the editor regressions.

```powershell
$g = 'third_party/out/m82/review-next'
$exe = 'third_party/out/EditorTests/EditorTests.exe'
New-Item -ItemType Directory $g | Out-Null
powershell.exe -NoProfile -File scripts/build-lazarus.ps1 -Target EditorTests
& $exe --spider-isolated-paint *> "$g/isolated.log"
foreach ($case in 'large','motion','styles','peer') {
  $p = "$g/$case"
  New-Item -ItemType Directory $p | Out-Null
  @('[Options]','UseClangd=0','UseCMake=0','[Python]','UsePyright=0') | Set-Content "$p/devcpp.ini" -Encoding ASCII
  switch ($case) {
    large  { & $exe --spider-paint -c $p 10000 *> "$p.log" }
    motion { & $exe --spider-paint -c $p all motion *> "$p.log" }
    styles { & $exe --spider-paint -c $p 50 styles *> "$p.log" }
    peer   { & $exe --spider-python -c $p *> "$p.log" }
  }
  "$case exit $LASTEXITCODE"
}
powershell.exe -NoProfile -File tests/lazarus/measure-spider-paint.ps1 -OutputDir "$g/selected"
powershell.exe -NoProfile -File tests/lazarus/measure-spider-paint.ps1 -OutputDir "$g/unselected" -NoSelection
powershell.exe -NoProfile -File tests/lazarus/watch-spider-tests.ps1 -Scenario Host -OutputDir "$g/host" -TimeoutMs 180000
# Rebuild the audit IDE first using the windres/lazbuild commands in Close-audit commands below.
powershell.exe -NoProfile -File tests/lazarus/measure-spider-memory.ps1 -OutputDir "$g/ordinary" -FixtureDir third_party/out/m82/native-memory/ordinary/fixture -Pairs 2 -Units 4200 -BuildMs 6000
```

## Session evidence and earlier checkpoints

## Indexed interaction and reproduced presentation stall from `786d0c0`

M8.2 OPEN. Added a fixed 16×16 screen grid with bounded node and orthogonal segment masks, front-to-back picking and nearest edge distance. Rendering and hit testing use the same clipped projection. Hover highlights adjacency, click or Space selects containment with parent and child in the inspector. The structural graph has no semantic sites.

Run EditorTests.exe --spider-paint -c <fresh> all motion with services off. third_party/out/m82/review/motion1.log has 51 PASS, 20 openings and 200 samples per action per size. Desktop and window 1920×1080, 120 DPI. Native LCL handlers through synchronous canvas update, no physical input or compositor timing. Hit p95 vs full scan for correctness, then pan/zoom/drag p95 in ms, at 50 files 0.0010 and 4.2026/3.4094/3.8114, at 1000 files 0.0033 and 3.9882/3.9050/3.8602, at 10000 files 0.0063 and 6.8232/6.5552/6.9376. Frame maxima include 10.3658 ms. Tick maxima 4.728/4.429/4.956 ms.

Despite passing ticks, motion1 had six large delivery-to-paint gaps of 181–308 ms. Historical g3 and g4 also have 312 ms gaps. New probes 9 and 10 reproduced on opening two WITH and WITHOUT selection at 321.623 and 212.142 ms. Both pending masks were zero, focus differed from the list HWND. In review/probe{9,10}/stacks.txt the UI had 153 and 103 samples at win32u+13A4 (objdump shows NtGdiBitBlt at +1390). Pinned addr2line resolves 1002786FE in the diagnostic EditorTests to SendPaintMessage, win32callback.inc:768, the LCL double-buffer copy. The earlier synchronous redraw was one place the block surfaced. Removing it alone does not resolve the underlying issue. Next instrument complete presentation and isolate the GDI drawing path. Cadence and remaining gates stay open.

## Python protocol pair from `08446cd`

The second virtual-list host run (review/v2) exited 0. Added --spider-python -c <fresh profile>, also run by --spider-host. On an isolated two-file workspace, the ordinary TPyright binding runs EditorTests as its stdio peer. Both conditions open the same source. The candidate settles a graph with Python disabled, then groups, searches for the closed member and closes the graph with the session live. The peer records client capabilities, methods and process identity. No Spiderweb provider, semantic ingestion or session code was added. The structural model, pane and worker have no LSP imports.

Under third_party/out/m82/review, peer1.log passed the initial barrier but one raw log lacked exit at process teardown. The test now explicitly retires the foreground service and requires the entire sequence through exit. peer2.log passed 13 checks. peer2/py-peer/{False,True} each recorded one initialization, identical capabilities and only initialize, initialized, didOpen, didSave, didClose, shutdown and exit. No closed-file binding. This is a deterministic peer test. The pre-semantic isolation gate remains closed.

Next implement and measure indexed containment interaction at each size, then rerun the pinned regressions and performance gates.

## Virtual result view and Git control from `9b602c9`

M8.2 remains in progress. The native Win32 LCL report view now uses OwnerData. The immutable scene supplies labels on demand. A single count replaces individual inserts, WM_SETREDRAW and the thaw tick. Count publication stays inside measured scene installation. The control is read-only, named and keyboard focusable. An explicit first-row refresh handles the LCL single-item cache. Probe8 without selection also passed (2.635 ms thaw before conversion). No sampled historical-size block reproduced, so the deeper Windows cause remains unknown. The offending synchronous path is removed.

Evidence under third_party/out/m82/review, operator-confirmed idle desktop, native messages only. v1 host passed 124 checks including Home/Down, one deferred Git refresh after source open, zero graph refreshes, 20 cycles and retirement. Closed private bytes at 5/60 seconds were 15,122,432/14,950,400. TGitWorker.Done replays a busy source request via RefreshIfVisible. The fixture now waits for that worker before counting graph switches and preserves timeout/editor/page diagnostics. This demonstrates a race consistent with the old failure, which lacked a breakdown. v1paint phase latencies invalid due to a QPC conversion error. v2 fixes that and the old coarse single precision by assigning QPC to Double before arithmetic. v2paint passed 30 checks with 20 openings each. At 50/1000/10000 files, useful p95 was 147.844/153.194/142.425 ms, settled p95 179.979/225.267/654.516 ms and longest ticks 5.466/5.298/5.303 ms. Every settled row matched. v2 host repeated the native keyboard and one deferred refresh observations. No screen reader or physical input tested.

Next run the deterministic Python protocol pair, then finish interaction, cadence and final native gates. Earlier notes below are historical.

## December 22 follow-up from `d0842f0` · diagnostic control

The expected W8 path and local and remote m8-wip matched d0842f0412fbd43b2b8128c4c5fd22e577b24f1e. Origin HEAD was 882c237. Only the two sol-m82 text files were untracked. Verified Lazarus 4.6, FPC 3.2.2, GCC 16.2.0 r3, GDB 18.1, clangd 23.1.7, CMake 4.5.1, Ninja 1.13.2, Node 24.24.0, Pyright 1.1.414 and Python 3.14.3. The operator confirmed idle desktop availability during diagnostics.

Evidence below third_party/out/m82/review. Three direct 10,000-file runs (base1–3.log, default profiles, 20 openings each) peaked at 4.025, 4.123 and 4.450 ms per tick. The pinned incremental EditorTests build (build.log) added a marker at second preview, with UI thread, focus and pending queue mask. Run Windows PowerShell tests/lazarus/measure-spider-paint.ps1 -OutputDir <fresh> with and without -NoSelection. The latter switch explicitly skips the selection assertion. The typing harness and paint probe share spider-stack.ps1. Each stacks.txt records QPC, thread ID, IP and possible image return addresses for threads present at arm time. See modules.txt and stdout.log. Sampling perturbs timing.

Probe1–5 used default profiles. Probe6 onward match watchdog settings with servers off. Odd probes sent Down/Right, even probes omitted them. Probe6 teardown and probe7 setup may overlap. Second-opening thaw in probes 1–7 was 2.448, 3.333, 2.020, 2.855, 2.768, 1.922 and 2.790 ms. No pending input at the marker. No reproduced long wait in these samples, so no causal attribution to selection or a specific kernel call. Historical g2 still shows 364.500 ms in redraw. Next replace bulk list mutation and synchronous redraw with a native virtual list, verify its keyboard and row behavior and repeat paint. All prior open gates remain pending.

## Historical implementation notes through d0842f0

Earlier results and plans below describe the builds named in their headings. Use the resume section above for current status and next actions. The approved M8.2 baseline is `478226527aa516d1ebea7324665680e9958f7520`. Keep the independent review boundary intact.

## Implementation at the checkpoint

- `LclSpiderHost.pas` and `LclMain.pas` add View → Spiderweb and a closable Source/Spiderweb selector. The graph uses a sibling panel. The original editor page control retains its parent and HWND, and its pages remain real editors. Explicit source opening reveals Source even for an already-open file. Graph switches avoid the editor-page change handler. Save All and close queries still use the original editors.
- `LclMain.pas` captures existing project, Python folder and editor records in slices. `DevProject.pas` provides indexed reads without copying the unit list. `LclEditor.pas` supplies an editor-lifetime identity for untitled buffers. `LclLanguage.pas` and `LclBuild.pas` expose CMake context already selected by ordinary IDE paths. The adapter does not read compile databases or discover dependencies.
- `SpiderStructure.pas` builds and freezes structural containment in the existing `TWebGraph`. Explicit, virtual and physical membership use separate origins. Capture includes named loose documents and untitled buffers, and resolves nested Python file ownership to the longest owning root. The model counts unverified paths and omitted items. Coverage includes the source of inventory and the absence of semantic relationships.
- `SpiderWorker.pas` owns mutable construction and frozen graphs. One low-priority worker accepts input through a bounded mailbox. The UI reads immutable projected scenes and returns its prior scene through a retirement slot. The worker frees retired model and scene storage. Inventory epochs reject obsolete construction and delivery. Layout generations reject obsolete projections, and selection uses durable keys. View hiding suspends work. Graph close detaches the UI before retirement. `Lapis.lpr` drains the worker after the message loop.
- `LclSpiderweb.pas` provides an initial hierarchical canvas, a capped projection, preview followed by settled publication, file search, grouping, fit, selection, pan, zoom, drag and an inspector. These controls are a first implementation. The shared navigation helper in `LclLanguage.pas` retains the existing source history path. Graph file jumps validate the target path and use ordinary editing entry points.
- `EditorTests.lpr` adds a focused `--spider-host` fixture and a small live-canvas smoke check. The M8.1 graph core and its fixtures are unchanged.

## Memory and lifecycle

Admission takes one process-wide 96 MiB reservation for two 38 MiB stores, three 4 MiB captures and 8 MiB of auxiliary storage. The store counter includes the backing capacity and temporary overlap during fact-array growth. The core charges index and freeze scratch in its per-node and per-fact allowances. Capture growth charges both arrays before resizing, and the capture pool refuses a fourth lease. The combined high-water counter tracks concurrent store and capture charges and adds the full 8 MiB allowance for projection, structural scratch and retained metadata. Each projected scene has a 1.25 MiB accounted cap. Up to three scenes share the auxiliary allowance with model side arrays, the membership dictionary, UI keys and temporary text. Windows process data measures allocator and native widget costs separately.

The worker checks the inventory epoch at model installation under the same lock as root invalidation. Scene delivery checks the worker’s current epoch and layout as well as the caller’s view token. Root invalidation immediately clears the native result rows and hides the old scene from painting and input. Close transfers the remaining data to the worker and signals cancellation. The worker frees its data before exiting, and the UI reaps the signaled Windows thread handle from its existing timer or before opening a new worker. Process shutdown waits for thread exit after the message loop.

### Lifecycle verification commands

From the checkout root, the first read used `git status --short --branch`, `git log -8 --oneline --decorate`, `git diff`, `git diff --cached` and `git worktree list`. The pinned Win64 executables reported Lazarus 4.6 and FPC 3.2.2.

```powershell
& 'third_party/lazarus/sdk/{app}/lazbuild.exe' --version
& 'third_party/lazarus/sdk/{app}/fpc/3.2.2/bin/x86_64-win64/fpc.exe' -iV
```

The managed sandbox rejected the first launch with Illegal System DLL Relocation. The version checks, builds and native runs used the same staged binaries through the approved host execution path. Logs are under `third_party/out/m82/lifecycle/`. The checkpoint control ran before the source changes.

```powershell
$evidence = 'third_party/out/m82/lifecycle'
powershell.exe -NoProfile -File scripts/build-lazarus.ps1 -Target IDE *> "$evidence/pre-IDE.log"
powershell.exe -NoProfile -File scripts/build-lazarus.ps1 -Target EditorTests -Toolchains *> "$evidence/pre-Editor.log"
& third_party/out/EditorTests/EditorTests.exe --spider-host -c "$evidence/pre-profile-20261220-011915489" *> "$evidence/pre-host.log"
```

The final verification ran the native suites serially with a fresh profile.

```powershell
$evidence = 'third_party/out/m82/lifecycle'
powershell.exe -NoProfile -File scripts/build-lazarus.ps1 -Target Core -Toolchains *> "$evidence/final-Core.log"
powershell.exe -NoProfile -File scripts/build-lazarus.ps1 -Target IDE *> "$evidence/final-IDE.log"
powershell.exe -NoProfile -File scripts/build-lazarus.ps1 -Target EditorTests -Toolchains *> "$evidence/final-Editor.log"
$profile = "$evidence/final-profile-$(Get-Date -Format yyyyMMdd-HHmmssfff)"
$profile | Set-Content "$evidence/final-profile.txt"
& third_party/out/EditorTests/EditorTests.exe --spider-host -c $profile *> "$evidence/final-host.log"
```

The sampler follow-up rebuilt only the test executable and requested 1 ms Windows timer resolution for the duration of the overlap sampler. Its sample intervals use the performance counter.

```powershell
$evidence = 'third_party/out/m82/lifecycle'
powershell.exe -NoProfile -File scripts/build-lazarus.ps1 -Target EditorTests -Toolchains *> "$evidence/sampling-Editor.log"
$profile = "$evidence/sampling-profile-$(Get-Date -Format yyyyMMdd-HHmmssfff)"
$profile | Set-Content "$evidence/sampling-profile.txt"
& third_party/out/EditorTests/EditorTests.exe --spider-host -c $profile *> "$evidence/sampling-host.log"
```

### Lifecycle verification results

| Run | Result |
| --- | --- |
| `pre-IDE.log`, `pre-Editor.log`, `pre-host.log` | All exit 0. The regular Editor suite logged 533 passes and the fresh-profile host control logged 25. Both logged zero failures or skips. |
| `final-Core.log`, `final-IDE.log`, `final-Editor.log` | All exit 0. Core passed 2,150 checks including 1,724 Spiderweb checks. Editor logged 533 passes with zero failures or skips. |
| `final-host.log` | Exit 0 with 65 passes, zero failures or skips. Profile `final-profile-20261220-003017763`. |
| `sampling-Editor.log`, `sampling-host.log` | Both exit 0. The rebuilt Editor suite logged 533 passes and the fresh-profile host logged 65. Both logged zero failures or skips. Profile `sampling-profile-20261220-003334670`. |

The host closed a real project while Spiderweb was visible and verified the old scene and result rows disappeared immediately. The replacement contained only the loose document. The synchronized worker fixture also rejected a completed scene queued before a root change, even when the caller passed the old view token. In the sampler follow-up, the two injected cancellations were acknowledged in the same measured tick. The replacement following cancellation during construction arrived in 16 ms. Shutdown during freeze retired the native thread in 15 ms. Neither cancelled epoch reached publication. The native close query and shutdown wait took 31 ms.

The 20 settled native open/close cycles in the follow-up took 0–31 ms each to detach and reap. The first run’s maximum was 79 ms. Closed private bytes in the follow-up went from 15,695,872 on cycle 1 to 14,651,392 on cycle 20. At 5 s the harness reported 14,651,392 private bytes, 61,579,264 working-set bytes, 618 handles, 119 GDI objects and 307 USER objects. At 60 s it reported 14,487,552 private bytes, 61,468,672 working-set bytes, 605 handles, 119 GDI objects and 305 USER objects.

The overlap fixture held two populated stores at 39,845,687 accounted bytes each and three captures at a 12,581,331-byte aggregate peak. The combined accounted high-water mark including the auxiliary allowance was **100,661,313 bytes against 100,663,296 bytes**. Admission rejected both a fourth capture and the historical 195,745,322-byte store pair. The follow-up recorded 80,052,224 peak sampled private bytes, a 64,028,672-byte increase (61.06 MiB), and 125,284,352 peak sampled working-set bytes. Peak GDI and USER counts were 101 and 30. Its 216 samples had a maximum interval of 6.929 ms, down from 32 ms in the first process sampling run.

The stress fixture measures a real worker with synthetic structural inventory and starts no language servers. Native tab cycling measures the small host. The audit follow-up below adds paired native memory evidence.

## Slice follow-up: the second 10,000-file opening

Runs after `9959200` with only the 10,000-file size (`--spider-paint -c <profile> 10000`). A fifth argument `pause` idles 3 s after each release. Logs are `third_party/out/m82/native/g1-paint` to `g6-paint/stdout.log`.

| Run | Pause | Longest tick | Opening | Redraw re-enable |
| --- | --- | ---: | ---: | ---: |
| `g1` | no | 4.312 ms | 10 | 2.276 ms |
| `g2` | no | **364.517 ms** | **2** | 364.500 ms |
| `g3` | 3 s | 4.003 ms | 1 | 2.306 ms |
| `g4` | 3 s | 4.002 ms | 12 | 3.082 ms |
| `g5` | 3 s | 4.006 ms | 1 | 2.880 ms |
| `g6` | 3 s | **199.406 ms** | **2** | 199.391 ms |

With `f1-paint`, `f2-paint` and `f2-paint3`, six runs now block, all on opening 2. Between openings the harness closes the graph and waits for the worker to exit, so the previous model is already released. A 3 s idle does not prevent the block, so it is not an after-effect of that release. Opening 1 is the only one with a scripted keyboard selection. Selection state lives in the pane, which is destroyed on close. Inserts stay below 1 ms and freezing below 0.02 ms in these runs.

## Typing pairs and the Source switch stall from `0abf5f0`

### What typing beside the graph can mean in M8.2

The graph and the editor pages are siblings, and only one is shown. Showing Source suspends the worker (`SetActive(False)` sets the worker's suspended flag, which `CancelBuild` polls). So an editor keystroke can never overlap graph work in M8.2. `tests/lazarus/measure-spider-typing.ps1` measures the closest cases, each as a fresh audit IDE on the same generated 10,000-unit project:

- **mid-build**: Source is shown while the settled build is running. The harness waits for the audit trace's `build` event before the switch. The run fails unless no `stores` event for that epoch appears before the switch; in every run none appeared at all, so the build was cancelled. The worker logged `build_end` as cancelled during the click itself.
- **settled**: Source is shown as soon as the trace reports the settled paint.
- **no-tab**: the control, with the Spiderweb never opened.

Each condition saves `main.cpp` to focus the editor, sends 120 keystrokes through `SendMessageTimeout` and checks that the saved file starts with all 120. Rounds rotate the order, and one uncounted no-tab launch runs first because the first launch stalled its first key for 465 to 498 ms. Before each first key, a WM_NULL probe times how long the UI thread was already busy. The harness also times the switch and the save, and profiles the UI thread with WM_NULL every 2 ms.

### The stall it found

Leaving a freshly settled graph froze the UI thread for 307 to 463 ms in every early settled run. Typing p95 still passed, but the contract forbids an attributable stall over 50 ms. The evidence:

1. All-thread sampling showed every other IDE thread idle in a kernel wait. The UI thread sat on one instruction in `win32u.dll` at the `NtGdiBitBlt` stub.
2. Stack words above it resolved, through a linker map of the audit build, to LCL's `TWindowProcHelper.SendPaintMessage`, the double-buffered WM_PAINT path.
3. A WH_GETMESSAGE hook in the audit build named the window: `TSpiderHost` (`SpiderwebHost`), whose own paint is trivial.
4. With a delay after the settled paint, the stall ended at about the same point, 370 to 440 ms after that paint. It disappeared with delays of 600 ms or more.
5. An experiment build that never filled the result list removed the stall: 0.46 to 1.03 ms in three runs.

So the burst of result-list inserts, each of which draws the list's scroll bar straight to the window, left the next window draw blocked in the kernel. Freeing the capture on the UI thread instead was tested first and did not help. The fix fills the list with redraw suspended (`WM_SETREDRAW`). Redraw resumes once, on a tick of its own after the last row, with an asynchronous invalidate. The pane also clears the list while frozen.

Leaving the graph now costs 0.06 to 2.6 ms in both conditions. The 21 to 27 ms of work about 63 ms after each save also occurs in the control, and the save itself costs about 50 ms in every condition.

### Results

Final run, `third_party/out/m82/typing/final`, audit IDE SHA256 `1B54937B…`, four rounds, 480 keys per condition:

| Condition | p50 | p95 | Max | Keys over 50 ms | p95 change |
| --- | ---: | ---: | ---: | ---: | ---: |
| no-tab control | 3.924 ms | 4.937 ms | 513.137 ms | 1 | |
| mid-build | 2.678 ms | 3.020 ms | 6.166 ms | 0 | −1.917 ms |
| settled | 2.666 ms | 2.885 ms | 3.556 ms | 0 | −2.052 ms |

The limit is a p95 increase of at most 2 ms, with no key over 50 ms in a graph condition. The control's 513 ms key was the first key of its round-2 launch. Graph conditions run their first key later after startup, which may explain the lower p50.

Paint runs after the fix, with the longest graph UI tick per size:

| Run | 50 files | 1,000 files | 10,000 files | Result |
| --- | ---: | ---: | ---: | --- |
| `f1-paint` | 3.075 ms | **10.288 ms** | **266.135 ms** | 27 PASS, 3 FAIL |
| `f1-paint2` | 3.093 ms | 4.200 ms | 4.113 ms | 30 PASS |
| `f2-paint` | 3.063 ms | 3.933 ms | **133.096 ms** | 29 PASS, 1 FAIL |
| `f2-paint2` | 3.073 ms | 3.331 ms | 4.021 ms | 30 PASS |
| `f2-paint3` | 5.990 ms | 4.858 ms | **281.034 ms** | 29 PASS, 1 FAIL |

`f2` runs time the redraw calls separately. Their 133 and 281 ms ticks are entirely the redraw re-enable (`thaw_ms`), on the second 10,000-file opening each time. `f1-paint` also failed first-paint p95 at 50 files, at 152 ms, and its 266 ms tick was again the second 10,000-file opening. All other first and settled p95 values are within budget. Inserts now take at most 2.1 ms, and freezing takes 0.01 ms.

### Audit instrumentation

These are compiled only with `SPIDER_MEMORY_AUDIT`:

- `build_end` and `build_freed` mark each build's end, with whether it was cancelled.
- `canvas_paint`, `canvas_painted`, `reveal_source` and `revealed_source` bracket the graph paint and the switch.
- With `LAPIS_SPIDER_MESSAGE_TRACE=1`, a WH_GETMESSAGE hook logs every retrieved message with its control.

The typing harness's `-StackMs` samples every IDE thread for that long after the switch. It writes `stacks.txt`, `modules.txt` and `uithread.txt`. Build the audit IDE with `-Xm` to resolve the samples against `devcpp.map`.

### Commands and raw logs

Logs are in `third_party/out/m82/typing/` and `third_party/out/m82/native/`.

```powershell
powershell.exe -NoProfile -File tests/lazarus/measure-spider-typing.ps1 -OutputDir third_party/out/m82/typing/final -Units 10000 -Rounds 4 -ProfileMs 800 *> third_party/out/m82/typing/final.log
powershell.exe -NoProfile -File tests/lazarus/measure-spider-typing.ps1 -OutputDir third_party/out/m82/typing/s6 -Units 10000 -Rounds 3 -Modes settled -ProfileMs 800 -StackMs 600
$e = 'third_party/out/m82/native'
powershell.exe -NoProfile -File scripts/build-lazarus.ps1 -Target EditorTests *> "$e/f2-EditorTests.log"
powershell.exe -NoProfile -File tests/lazarus/watch-spider-tests.ps1 -Scenario Paint -OutputDir "$e/f2-paint" -TimeoutMs 400000 *> "$e/f2-paint.log"
powershell.exe -NoProfile -File tests/lazarus/watch-spider-tests.ps1 -Scenario Host -OutputDir "$e/f1-host" -TimeoutMs 180000 *> "$e/f1-host.log"
powershell.exe -NoProfile -File scripts/build-lazarus.ps1 -Target IDE *> "$e/f1-IDE.log"
```

The audit IDE was built with the audit command in [Reproduction](#reproduction), with `-Xm` added to its options. Diagnostic runs are in `typing/`:

- `t1`, `t2`, `t3` and `t4` are the first mid-build stall reports.
- `leak1` is the capture-free test.
- `p1` and `p2` are the UI-thread profiles.
- `s1` to `s6` are the stack samples.
- `d150`, `d600` and `d1500` are the delay sweep.
- `nofill1` is the no-fill test.
- `f1` used a stale IDE after a failed build and is not evidence. `f2` is the first run with the fix.

## Empty state, list stalls and active memory from `2ba3255`

### Changes

- **Empty workspace.** With no project, Python folder or open document, the settled graph has no roots. Before this change its coverage text showed only zero counts. It now adds *Open a project, a Python folder or a file to see its structure here.* `TestSpiderEmptyWorkspace` runs first in `--spider-paint`. It checks a settled scene with no roots or files, enabled search and grouping, the hint, no further repaints over 400 ms, and that opening a file replaces the hint with one root and one file. Before the change, `e1-empty/stdout.log` failed the hint check. With a fourth argument `empty`, or a file count such as `1000`, the paint mode runs only that part.
- **Scroll bar insert.** The slowest single result-list insert was the row that first overflowed the visible rows, in 19 of 20 openings in `d1-paint`. That insert showed the vertical scroll bar and resized the client area, costing 2.3–3.4 ms and more under load. The results list is now a `TListBox` subclass with `LBS_DISABLENOSCROLL`, so the bar is always present. The overflow insert still enables the bar, costing 1.6–3.2 ms in `d2-paint`.
- **Rows wait for an idle worker.** In `d2-full`, single inserts took 9 and 11 ms at rows 98 and 73 on the 10,000-file fixture while the worker built the settled model. FPC's Windows heap takes its memory from the process heap, `HeapAlloc(GetProcessHeap)`, which the Win32 list box also uses. Lock contention there is the likely cause, but it is not proven. Rows are now added only while the worker reports no build in progress. Preview rows were replaced by the settled scene anyway.
- `TSpiderPane.SlowestInsert` and `SlowestRow` are further measurement properties.
- `measure-spider-memory.ps1` accepts `-Units` from 50 and has `-MinStoreBytes`. The default stays 30 MB for the stress fixture, and size sweeps pass 0.

### Results

Peak extra IDE private bytes while active is the active peak minus the matched no-tab peak, both measured in the same pair. Two pairs ran per size. The budgets are from architecture section 9. This used the audit IDE built at `246d77b`, which has none of the list changes above. Those changes do not touch graph storage.

| Fixture files | Pair 1 | Pair 2 | Budget |
| ---: | ---: | ---: | ---: |
| 50 | 2,011,136 B (1.92 MiB) | 2,084,864 B (1.99 MiB) | 24 MiB |
| 1,000 | 18,440,192 B (17.59 MiB) | 18,477,056 B (17.62 MiB) | 64 MiB |
| 10,000 | 31,141,888 B (29.70 MiB) | 31,641,600 B (30.18 MiB) | 128 MiB |

The memory runs exit 1 at their cadence check for 50 and 1,000 files. Those gaps of 89.5 to 182.6 ms all came before the first mark, while the IDE was starting. They occurred in no-tab and active conditions alike, and the time was spent inside the sampler's own first query of the new process. Two further misses of 20.8 and 21.5 ms were at exit. These sweeps were not meant to measure cadence.

Paint scenario after both list changes, with the longest graph UI tick per size:

| Run | 50 files | 1,000 files | 10,000 files | Result |
| --- | ---: | ---: | ---: | --- |
| `d3-full` | 4.401 ms | 5.157 ms | 5.320 ms | 30 PASS |
| `d3-full2` | 5.275 ms | 4.757 ms | **30.291 ms** | 29 PASS, 1 FAIL |

The `d3-full2` miss is one insert of 28.502 ms at row 24, with the worker idle. It is a single outlier in 120 openings, but it is kept as a failure. Before the list changes, `e3-paint` failed at 9.957 and 8.404 ms and `d2-full` at 13.667 ms. First useful and settled p95 stayed within budget in every run. In `d3-full2` they were 120 to 136 ms for first useful paint and 136, 176 and 616 ms settled.

### Commands and raw logs

Logs are in `third_party/out/m82/native/` unless stated otherwise.

```powershell
$e = 'third_party/out/m82/native'
powershell.exe -NoProfile -File scripts/build-lazarus.ps1 -Target EditorTests *> "$e/d4-EditorTests.log"
& third_party/out/EditorTests/EditorTests.exe --spider-paint -c "$e/e3-empty/profile" empty
powershell.exe -NoProfile -File tests/lazarus/watch-spider-tests.ps1 -Scenario Paint -OutputDir "$e/d3-full" -TimeoutMs 400000 *> "$e/d3-full.log"
powershell.exe -NoProfile -File tests/lazarus/watch-spider-tests.ps1 -Scenario Paint -OutputDir "$e/d3-full2" -TimeoutMs 400000 *> "$e/d3-full2.log"
powershell.exe -NoProfile -File tests/lazarus/watch-spider-tests.ps1 -Scenario Host -OutputDir "$e/d4-host1" -TimeoutMs 180000 *> "$e/d4-host1.log"
powershell.exe -NoProfile -File scripts/build-lazarus.ps1 -Target IDE *> "$e/d3-IDE.log"
powershell.exe -NoProfile -File tests/lazarus/test-spider-debug.ps1 *> "$e/d3-spider-debug.log"
$g = 'third_party/out/m82/active-memory'
foreach ($n in 50,1000,10000) {
  powershell.exe -NoProfile -File tests/lazarus/measure-spider-memory.ps1 -OutputDir "$g/files-$n" -Pairs 2 -Units $n -BuildMs 6000 -MinStoreBytes 0 *> "$g/files-$n.log"
}
```

The empty-only runs wrote their output to `e1-empty/`, `e2-empty/` and `e3-empty/stdout.log`. Each profile had the same `devcpp.ini` as the watchdog, with clangd, CMake and Pyright off. The host runs `d3-host`, `d3-host2` and `d4-host1` to `d4-host4` are in the same directory. `d3-host` is the run with the failure. The audit IDE logs are `d4-audit-resource.log` and `d4-audit-IDE.log`. The `-Toolchains` and Python widget suites were not rerun, because no file they exercise changed after `246d77b`.

## Unused budget and cadence repeat from `246d77b`

### Changes

- `tests/lazarus/measure-spider-unused.ps1` runs the existing `measure-performance.ps1` and `measure-python.ps1` harnesses for a control IDE and the candidate. It alternates their order each round and applies the architecture's *unused* budgets to medians of the pooled warm runs. The thresholds are startup ≤ max(20 ms, 5% of control), idle private ≤ 0.5 MiB, working set ≤ 1 MiB, edit p95 ≤ 1 ms, first diagnostics ≤ 5% and no extra idle threads. It writes `samples.csv` and `summary.csv`, and `-Samples` re-summarises a saved run.
- Both builds must sit two folders below `third_party`, because the IDE finds the bundled compilers at `<exe>\..\..\toolchains`. The M7 control copied to `third_party/out/m82/baseline/` finds none from there and fails the harness's ready-window check, so it was copied to `third_party/out/IDE-control/`. Its SHA-256 is still `BCCD760A…CEBB5`.
- `measure-performance.ps1` now also records the IDE thread count after the idle wait.
- `measure-python.ps1` wrote the large and package rows into the same CSV as the ordinary rows. Export-Csv takes its columns from the first object, so the large columns were silently dropped. They now go to `results-large.csv`. The printed medians were always correct.
- `SpiderMemorySampler.cs` adds a trailing `gc` column, the measuring process's garbage-collection count at each sample, to test whether a cadence gap is a collection pause.

### Unused pair

Two rounds, control first and then candidate first. Each harness ran 5 warm runs after a warm-up, and 3 for the large Python project. Candidate SHA-256 `48699A0C…3D5E` is the `246d77b` IDE. All 25 metrics pass. These medians come from `u2-summary.log`.

| Metric | Control | Candidate | Increase | Limit |
| --- | ---: | ---: | ---: | ---: |
| Empty / C++ project / Python / mixed / large Python startup | 510 / 526.5 / 537 / 562.5 / 641 ms | 508 / 519.5 / 536 / 556 / 645 ms | −2 / −7 / −1 / −6.5 / +4 ms | 26–32 ms |
| Idle private, same five | 4.73 / 5.47 / 6.08 / 6.825 / 16.725 MiB | 4.74 / 5.475 / 6.08 / 6.835 / 16.75 MiB | ≤ +0.025 MiB | 0.5 MiB |
| Idle working set, same five | 18.775 / 19.64 / 20.475 / 21.055 / 31.14 MiB | 18.745 / 19.63 / 20.45 / 21.055 / 31.095 MiB | ≤ 0 MiB | 1 MiB |
| Edit p95, C++ / Python / large Python | 4.3676 / 4.5092 / 4.7006 ms | 4.3847 / 4.3928 / 4.9073 ms | +0.017 / −0.116 / +0.207 ms | 1 ms |
| First diagnostics, C++ / Python / mixed Python / mixed clangd / large Python | 811 / 1066.5 / 1242 / 951.5 / 1217.5 ms | 809.5 / 1069 / 1230.5 / 959.5 / 1240 ms | −1.5 / +2.5 / −11.5 / +8 / +22.5 ms | 5% |
| Idle threads, empty / project | 4 / 6 | 4 / 6 | 0 | 0 |

The largest increases inside budget are large-Python first diagnostics (+22.5 ms of a 60.9 ms limit) and large-Python edit p95 (+0.207 ms), each from 6 runs. They are not yet shown to repeat. The pair does not check cache files or watchers, beyond the unchanged thread count.

The first full run, `u1`, failed at the control's first empty launch for the toolchain-path reason above. The first summary of `u2` failed on a script bug: the median arrays reused the case-insensitive name of the typed `-Control` parameter, so PowerShell turned them into strings. The measurements were complete, and the published summary was produced from the same `samples.csv` with `-Samples` after the fix.

### Cadence repeat

Both repeats used the audit IDE built from `246d77b` and the same 4,200-file fixture as the memory gate. Each condition's maximum sampler gap through exit:

| Repeat | Pair 1 no-tab | Pair 1 active | Pair 2 no-tab | Pair 2 active |
| --- | ---: | ---: | ---: | ---: |
| `ordinary-r1` | **20.400 ms**, exit | **20.154 ms**, exit | 8.849 ms | 18.877 ms |
| `ordinary-r2` | 11.184 ms | 10.228 ms | **23.705 ms**, tab close | 9.313 ms |

The `r1` misses had sub-millisecond reads before them. The 18.877 ms `r1` gap was a `GetGuiResources` call during exit. In `r2` the measuring process collected garbage once in each active condition and never in the no-tab ones. The 23.705 ms gap had no collection across it and a 0.014 ms read before it. All three misses here were at IDE exit or in a control without a graph, as were the two earlier ordinary misses at exit. The gate still fails as specified and stays open.

### Commands and raw logs

Run serially from the checkout root on Win64 Windows PowerShell.

```powershell
$gate = 'third_party/out/m82/cadence2'
$fixture = 'third_party/out/m82/native-memory/ordinary/fixture'
powershell.exe -NoProfile -File tests/lazarus/measure-spider-memory.ps1 -OutputDir "$gate/ordinary-r1" -FixtureDir $fixture -Pairs 2 -Units 4200 -BuildMs 6000 *> "$gate/ordinary-r1.log"
powershell.exe -NoProfile -File tests/lazarus/measure-spider-memory.ps1 -OutputDir "$gate/ordinary-r2" -FixtureDir $fixture -Pairs 2 -Units 4200 -BuildMs 6000 *> "$gate/ordinary-r2.log"
powershell.exe -NoProfile -Command "Add-Type -Path @('tests/lazarus/SpiderMemorySampler.cs','tests/lazarus/SpiderMemorySamplerTests.cs') -OutputAssembly '$gate/ChildExitVerified.exe' -OutputType ConsoleApplication"
& "$gate/ChildExitVerified.exe" "$gate/child-exit-verified" *> "$gate/child-exit-verified.log"
New-Item -ItemType Directory -Force third_party/out/IDE-control | Out-Null
Copy-Item third_party/out/m82/baseline/devcpp.exe third_party/out/IDE-control/devcpp.exe
$e = 'third_party/out/m82/unused'
powershell.exe -NoProfile -File tests/lazarus/measure-spider-unused.ps1 -OutputDir "$e/u2" -Control third_party/out/IDE-control/devcpp.exe -Rounds 2 -Runs 5 -LargeRuns 3 *> "$e/u2.log"
powershell.exe -NoProfile -File tests/lazarus/measure-spider-unused.ps1 -Samples "$e/u2/samples.csv" *> "$e/u2-summary.log"
```

The audit IDE was the `s8-audit-IDE.log` build from the first-paint checkpoint. Each `ordinary-r*` directory has the condition folders with `samples.csv` (with `gc` only in `r2`), `marks.csv` and `summary.csv`. The unused harness logs are `u2/<round>-<build>-cpp.log` and `-python.log`, each naming its `perf-*` or `perf-python-*` directory. The child-exit regression printed 5 PASS lines. The memory-pair exit code was 1 both times, at its cadence check.

## First paint, UI slices and live debugger stops from `fa76c51`

### Changes

- **First-paint harness.** `TestSpiderFirstPaint` in `EditorTests.lpr`, run as `--spider-paint` or the watchdog's `-Scenario Paint`, builds three deterministic on-disk fixtures with 50, 1,000 and 10,000 files. Each has one `.dev` project with 90% of the files in 10 virtual folders, and one Python folder with the rest in 10 subfolders. It opens View → Spiderweb 20 times per fixture in one IDE session, closing the pane and draining the worker between openings.
  - *First useful paint* runs from the menu command to the first painted scene in which all three roots (project, Python, open documents) are present and each has a child.
  - *First settled projection* runs to the first painted non-preview scene. Both use the performance counter, and the scene is painted synchronously before the clock is read.
  - The harness also checks that preview scenes say *inventory in progress*, that a scripted Down then Right on the first useful scene selects a root, and that the result list ends up matching the settled scene's nodes in order. It records the longest UI-thread graph tick, with its capture, scene-install and list-chunk parts.
- **Defect 1: settled capture throttled.** `TSpiderPane.Tick` captured at most 128 steps per 12 ms timer tick, about 15.6 ms on Windows. 10,000 files therefore took about 1.24 s of UI-thread capture before the settled build could start, and the 10,000-file settled p95 was 1,840 ms against a 1,500 ms budget. The step cap is gone. A tick now captures until the whole tick reaches 4 ms on the performance counter. The old 4 ms check used `GetTickCount64`, whose 15.6 ms resolution could not bound a slice.
- **Defect 2: result rows in one tick.** Installing a settled scene added up to 300 rows to the Win32 result list in one tick, which cost 15 to 19 ms against the architecture's 8 ms graph UI slice. Rows are now added in chunks of at most 3 ms on later ticks, and the timer stays on until the list is complete. Chunks no longer use `BeginUpdate`/`EndUpdate`: re-enabling redraw after each chunk cost up to 8.6 ms on the 10,000-file fixture while the worker built. Rows follow the installed scene's own search, as before. `TSpiderPane.Listing` reports an incomplete list, and the host test waiters now wait for it.
- `TSpiderPane.LongestTick` and its parts are measurement properties written by the timer. They change no behaviour.
- `tests/lazarus/test-spider-debug.ps1` drives the real IDE with live GDB. It stops at a breakpoint in the open `dbg.cpp`, shows Spiderweb, steps into `helper.h`, which is not open, shows Spiderweb again and steps out. It checks that the editor tab control is visible again, the window title names the file and Go to Line reports the stop line.
- `SpiderLive` in `PythonDebugEditorTests.pas` does the same with live debugpy: a breakpoint in the open `run.py`, Step Into the closed `helper.py`, then Step Out, with Spiderweb shown before each step.
- No production language-server, file-system or semantic request was added. The structural inventory and worker are unchanged.

### Results

Fixtures, 20 openings each, from `s7-paint/stdout.log`. Budgets are from [architecture section 9](M8_ARCHITECTURE.md#9-performance-targets-and-measurement). Recorded values fall on 4 ms steps; I did not establish why.

| Files | First useful p95 | Budget | Settled p95 | Budget | Longest graph UI tick | Bound |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 50 | 120 ms | 150 ms | 136 ms | 300 ms | 6.354 ms | 8 ms |
| 1,000 | 120 ms | 300 ms | 180 ms | 750 ms | 5.330 ms | 8 ms |
| 10,000 | 124 ms | 600 ms | 576 ms | 1,500 ms | 5.350 ms | 8 ms |

About 90 ms of every first paint is the preview's own path through a newly started worker. The longest remaining tick parts are single list inserts of about 3 ms, so a chunk can exceed its 3 ms budget by one insert.

Failing controls, all in `third_party/out/m82/native/`:

- `p2-paint/` and `p3-paint/` show the old capture with 10,000-file settled p95 of 1,840 and 1,824 ms. The `p3` phase times put the settled build start at 1,332 to 1,344 ms.
- `p6-paint/` shows the tick check failing at 24.165 and 20.704 ms after the capture fix. `p7-paint/` and `p8-paint/` attribute that to scene install and the list fill.
- `s3-paint/` and `s4-paint/` show chunks with `EndUpdate` reaching 12.540 ms, with `EndUpdate` alone up to 8.588 ms.

Live debuggers: `s8-spider-debug.log` has 3 PASS lines (closed-file GDB stop, open-file GDB stop, clean exit). `py1-widgets.log` has 205 PASS lines and `LIVE PYTHON DEBUG SUITE COMPLETED`. Its new checks are the two `Spiderweb hides Source` lines and the two live Python stop lines. Physical input was skipped there as in earlier runs, 9 times, with simulated input used instead.

**Not covered here.** This is one machine (Ryzen 7 8845HS, Windows 11) at its own DPI and default hidden-window size. The fixtures have files only, without symbols or dependencies, and no empty-workspace case. The selection check proves a root is selectable on the first scene, not a specific member. Memory while active and the responsiveness pairs were not measured.

### Commands and raw logs

Run serially from the checkout root. Logs are under `third_party/out/m82/native/`. The watchdog now accepts up to 600,000 ms for the paint scenario.

```powershell
$e = 'third_party/out/m82/native'
powershell.exe -NoProfile -File scripts/build-lazarus.ps1 -Target EditorTests *> "$e/s7-EditorTests.log"
powershell.exe -NoProfile -File tests/lazarus/watch-spider-tests.ps1 -Scenario Paint -OutputDir "$e/s7-paint" -TimeoutMs 400000 *> "$e/s7-paint.log"
powershell.exe -NoProfile -File tests/lazarus/watch-spider-tests.ps1 -Scenario Host -OutputDir "$e/s7-host" -TimeoutMs 180000 *> "$e/s7-host.log"
powershell.exe -NoProfile -File scripts/build-lazarus.ps1 -Target Core *> "$e/s7-Core.log"
powershell.exe -NoProfile -File scripts/build-lazarus.ps1 -Target IDE *> "$e/s8-IDE.log"
powershell.exe -NoProfile -File tests/lazarus/test-spider-debug.ps1 *> "$e/s8-spider-debug.log"
powershell.exe -NoProfile -File scripts/build-lazarus.ps1 -Target EditorTests -Toolchains *> "$e/s8-tc-EditorTests.log"
powershell.exe -NoProfile -File scripts/build-lazarus.ps1 -Target EditorTests *> "$e/py1-EditorTests.log"
powershell.exe -NoProfile -File tests/lazarus/test-python-debug.ps1 -Mode widgets -Interpreter C:\path\to\python3.14.exe -Kit third_party\out\m76\release-kit-3475833947db4ee8abcf33e834646769\Tools\PythonDebug\1.8.22 *> "$e/py1-widgets.log"
```

The interpreter was a regular 64-bit CPython 3.14.3. The kit is the debugpy 1.8.22 bundle staged by the M7.6 release kit. The audit IDE used the windres and lazbuild commands from [the memory gate](#commands-and-raw-evidence), with logs `s8-audit-resource.log` and `s8-audit-IDE.log`.

Results: EditorTests 457 PASS lines in `s7` and `py1`, with no FAIL or SKIP. Paint watchdog exit 0 with 24 PASS lines. Host watchdog exit 0 with 122 PASS lines. Core `2046 checks passed` including `1724 Spiderweb checks passed`. IDE, audit IDE and `-Toolchains` builds exit 0, with 533 PASS lines in `s8-tc-EditorTests.log`. GDB script exit 0. Python widgets exit 0. No memory or cadence measurement was run.

## Native manifest, in-flight inventory and host controls from `2fc7660`

### Changes

- `TestSpiderNativeManifest` in `EditorTests.lpr` drives a real `TMainForm` with a fixture under the fresh profile's `native\m\`.
  - A `.dev` project `App` has virtual folders `Core`, `Core/Inner` and the empty `Empty`, an outside member `..\other\ext.cpp`, a blocked `run.bat` and the reserved name `aux.c`.
  - Python folder `py` has the nested folder `py\pkg`, opened second. `py\.venv` and `pkg\__pycache__` hold sources that must stay out.
  - `cm\CMakeLists.txt` with `cm\src\tool.cpp` open in an editor gives a CMake context through the ordinary clangd binding. For this phase only, the test turns clangd and CMake on and points clangd at the test executable's local stdio peer, so no real language server runs. Spiderweb reads only the context that binding chose.
  - A loose `loose\note.txt`, the open project member `main.cpp` and an untitled buffer complete the open documents.
- The test runs the IDE's own capture adapter, `TMainForm.CaptureSpiderStep`, to completion and builds it as the worker does. It compares all 45 containment lines with a predeclared list, after checking and removing the two absolute physical chains from the drive to the fixture folder. Paths are written relative to `<F>` and the untitled identity as `<U>`. It then compares the native pane's published tree in each of the three groupings with the same lines.
- Folder names in both manifests now carry their owning root, for example `src [Physical folder @ src] in 2:<F>\cm`. The first native run printed the project's `src` and the CMake context's `src` with the same name. They were always distinct nodes, because node keys include the root, so this was a naming ambiguity in the test, not a merge. The pure manifest in `SpiderLifecycleTests.pas` was re-frozen with the same 42 facts and qualified names.
- `SpiderPaneObserver` in `LclSpiderweb.pas` is a nil-by-default hook that the pane passes to its worker. `TSpiderPane.Epoch` exposes the current inventory epoch. The test gate holds the first build after a known epoch at a named checkpoint and is released only after the test has changed the inventory again.
- **Graph history fix.** After Forward reached the newest entry, Back recorded the current view a second time, so the first Back did nothing. A new view after Back also duplicated the entry it left. `RecordView` and `History` now treat the view at the history position as current. Back and Forward step once, and a new view after Back branches like a browser.
- `TGitTab.Refreshes` counts status refreshes requested while the Git tab is visible, and `TMainForm.Git` exposes the tab. `TMainForm.CaptureSpiderStep` moved to the public section unchanged.
- `LspTestPeer` appends every received method to `<LAPIS_PEER_LOG>\<pid>.log` when that variable is set. This is test-only.
- No production language-server, file-system or semantic request was added. The structural inventory, worker and lifecycle code are unchanged apart from the nil observer hook.

### New assertions

All run in the fresh-profile watchdog host. `h3-host/stdout.log` has 122 PASS lines and no FAIL or SKIP lines.

| Area | Assertion | Result |
| --- | --- | --- |
| Native manifest | Nested Python folders list three and two sources, skipping `.venv` and `__pycache__` | PASS |
| | The ordinary binding path selects `cm` as the CMake context | PASS |
| | The 45 captured lines and both drive-to-fixture chains match exactly. `tool.cpp` belongs to the CMake context only. `main.cpp` belongs to the project only. `pkg\b.py` and `pkg\sub\c.py` belong to `py\pkg` only. `run.bat` and `aux.c` are omitted | PASS |
| | Counts are 5 roots, 10 files, 9 unverified paths and 2 omitted members | PASS |
| | Virtual, physical and project groupings each publish exactly the captured tree | PASS |
| | No closed project or Python file gets a language binding | PASS |
| Protocol control | Graph open, three groupings, a search and Show File in Spiderweb send no message to either peer. A `didSave` on each bound editor is the FIFO barrier, and 8 earlier messages (initialization and opens) are the positive control | PASS |
| In-flight, project first | Project > New Unit starts a build that the gate holds at its first poll. The old scene is hidden. A search and Workspace are applied while held. A new `pkg\fresh.py` advances the inventory | PASS |
| | The held epoch acknowledges cancellation and never publishes. The search result is `fresh.py`. The replacement has `added.cpp` and has `fresh.py` under `py\pkg` only, and every grouping publishes it exactly | PASS |
| In-flight, Python first | A new `py\late.py` starts a build held at freeze. New Unit `late.cpp` advances the inventory. The held epoch never publishes and the replacement has both | PASS |
| Host history | A graph result opens a closed file in a new editor. Graph-only switches, grouping and graph Back/Forward refresh no Git status and change no source | PASS |
| | Source Back/Forward hold exactly the graph jump. Graph Back/Forward are unaffected by source Back/Forward. A new view after graph Back branches | PASS |
| | Ctrl+Tab from the graph reveals Source, switches one page and refreshes Git once, like Ctrl+Tab from Source. It adds no history entry | PASS |
| | A graph jump and an ordinary source jump each refresh Git once | PASS |
| | The debuggers' stop calls, `OpenFile` then `SetLspCaret`, from the graph reveal Source at the line for open and closed files | PASS |
| Terminal | Posted `a`, Return and Ctrl+F reach the focused terminal while the graph is shown. The graph search does not take focus | PASS |

Failing controls before the fixes or freezes: `n3-host/` and `n4-host/` ran against an empty expectation and printed the actual lines. `h1-host/` failed `graph Back/Forward are unaffected by source Back/Forward` before the history fix, and `h2-host/` passed both history assertions after it.

**Not covered here.** Live GDB and Python stops were not run with the graph visible; [the next checkpoint](#first-paint-ui-slices-and-live-debugger-stops-from-fa76c51) adds them. The stop assertion calls the same two methods the debuggers call. Terminal keys were posted to the window, not typed. Physical input is unverified. Pyright stays off in the host profile, so the protocol control covers the clangd peers only.

### Commands and raw logs

Run serially from the checkout root. Logs are under `third_party/out/m82/native/`. The host now needs a longer watchdog because the suite grew.

```powershell
$e = 'third_party/out/m82/native'
powershell.exe -NoProfile -File scripts/build-lazarus.ps1 -Target EditorTests *> "$e/h3-EditorTests.log"
powershell.exe -NoProfile -File tests/lazarus/watch-spider-tests.ps1 -Scenario Host -OutputDir "$e/h3-host" -TimeoutMs 180000 *> "$e/h3-host.log"
powershell.exe -NoProfile -File scripts/build-lazarus.ps1 -Target Core *> "$e/h3-Core.log"
powershell.exe -NoProfile -File scripts/build-lazarus.ps1 -Target IDE *> "$e/h3-IDE.log"
```

The audit IDE used the windres and lazbuild commands from [close-audit](#close-audit-commands-and-raw-evidence) with output logs `audit-resource.log` and `audit-IDE.log` in the same directory. Results: EditorTests 457 PASS lines and no FAIL or SKIP. Host watchdog exit 0 with 122 PASS lines. Core `2046 checks passed` including `1724 Spiderweb checks passed`. IDE and audit IDE exit 0. The optional `-Toolchains` suites were not run. No memory or cadence measurement was run.

## Structural navigation from `2cf36e6`

### Changes

- `SpiderStructure.pas` now runs a tidy hierarchical layout. Breadth-first admission is unchanged, so the same 300-node and 1.25 MiB caps apply. Leaves then take consecutive rows in depth-first order, and each group is centred on its first and last placed member. Every visual records `Hidden`, the number of direct members the cap could not place, and `Container`, the key of its parent group under the current grouping. Search results get their container from the first matching reverse containment edge in stable adjacency order. A node's container reuses the parent key string. A result's container is charged to the scene budget.
- `LclSpiderweb.pas` adds tree-aware arrow keys and keyboard and result reveal by panning only. **Show in group** reuses the Explore button for results outside the projection. The scope change is recorded in graph history. Group boxes and the inspector show member and hidden counts.
- The structural inventory, worker, admission and lifecycle code are unchanged. No language-server, file-system or semantic requests were added.

### New assertions

The pure structural fixture in `SpiderLifecycleTests.pas` builds a `.dev` root with nested virtual folders and a 305-member folder, in forward and reversed insertion order. These run in the focused host executable.

| Assertion | Result |
| --- | --- |
| Groups are centred on their first and last shown member, columns have strictly increasing rows, and shown members plus hidden members equal total members | PASS |
| Reversed inventory order projects identical keys, bounds and hidden counts | PASS |
| The capped group reports 305 members and a positive hidden count | PASS |
| The search result names its virtual folder, and scoping to it projects the result with the same container | PASS |

The native host test in `EditorTests.lpr` drives the real pane in the IDE.

| Assertion | Result |
| --- | --- |
| Down, Right, Down, Up and Left move from the workspace to a root, its sibling root and back | PASS |
| From the Open documents scope, the `util.c` project result is outside the projection. Show in group scopes to its root and keeps it selected | PASS |
| Back returns to the Open documents scope with the search intact | PASS |
| Workspace and an empty search restore the full projection | PASS |

The new structural fields did not exist at `514d05e`, so no failing pre-change control was run for these assertions. The previous layout stacked each column from row 0, which the centring assertion rejects by construction.

### Show File in Spiderweb at `38bb45a`

`TSpiderView.Target` carries a source path or `untitled:<identity>`. The projection scans the frozen file nodes once with `SameFileName` and returns the first match in node order as `Scene.Located`, including its container. That visual is charged to the scene budget. The pane waits for a settled scene in the current layout. It then selects the node in place or calls Show in group, and clears the target. The menu command opens the graph like View → Spiderweb and reads only the existing inventory.

| Assertion | Result |
| --- | --- |
| Pure fixture: a differently cased path locates the needle file with its virtual folder as container. An absent path is not located | PASS |
| Host: with the workspace scope, the active untitled buffer is selected in place | PASS |
| Host: from the project root's scope, the command moves to the Open documents root and selects the buffer | PASS |
| Host: Back returns to the project root scope, and Workspace restores the full projection | PASS |

### Structural manifest at `fbe1aa6`

`TestStructuralManifest` in `SpiderLifecycleTests.pas` builds one capture with four roots and compares every containment origin. Each line has the form `container -origin-> member`. Groups are named by title, kind and source, and files by source. The 42 frozen lines encode these rules.

- `.dev` members carry project, virtual and physical origins. `Core/Inner` nests under `Core`. The empty virtual folder `Empty` is kept. Physical folders are relative to the project directory, and `C:\Other\ext.cpp` sits under `Outside project\C:\Other`.
- `run.bat`, the reserved device name `aux.c` and `relative\x.cpp` are omitted. That accounts for all three omitted members.
- The outer Python root enumerates `pkg\b.py`, but only the nested `pkg` root owns it.
- `main.cpp` is both a project member and an open document. It appears only under the project. The loose `C:\Loose\note.txt` gets an absolute physical chain under Open documents, and `untitled:7` keeps its editor identity.
- The counts are 4 roots, 9 files, 8 unverified paths and 3 omitted members.

The first run used an empty expectation and failed with the actual lines, under `manifest1-host/` and `manifest2-host/`. Those lines were reviewed against the rules above before being frozen. `manifest-actual.txt` keeps the reviewed output. One observation was left unchanged. For an open project member, the build skips the document overlay, so the node keeps no editor identity even though the comment in `Build` says overlays strengthen it. Named-file navigation uses the path, so behaviour is unaffected.

### Commands and raw logs

Run serially from the checkout root with the pinned Win64 SDK. All logs are under `third_party/out/m82/resume/`.

```powershell
$e = 'third_party/out/m82/resume'
powershell.exe -NoProfile -File scripts/build-lazarus.ps1 -Target Core *> "$e/Core.log"
powershell.exe -NoProfile -File scripts/build-lazarus.ps1 -Target IDE *> "$e/nav-IDE.log"
powershell.exe -NoProfile -File scripts/build-lazarus.ps1 -Target EditorTests *> "$e/nav2-EditorTests.log"
powershell.exe -NoProfile -File tests/lazarus/watch-spider-tests.ps1 -Scenario Host -OutputDir "$e/nav2-host" -TimeoutMs 105000 *> "$e/nav2-host.log"
powershell.exe -NoProfile -File third_party/out/m82/close-audit/run-child-exit.ps1 *> "$e/child-exit.log"
```

For `fbe1aa6` the EditorTests, host and IDE commands wrote `manifest-EditorTests.log` with 457 passes, `manifest-host/` with 86 passes and no FAIL or SKIP lines, and `manifest-IDE.log` with exit 0. Core sources are unchanged since `38bb45a`.

For `38bb45a` the same commands wrote `locate-Core.log`, `locate-IDE.log`, `locate-EditorTests.log`, `locate-host/` and `locate-host.log`. `locate-host/stdout.log` has 84 PASS lines and no FAIL or SKIP lines.

The audit IDE used the windres and lazbuild commands from [close-audit](#close-audit-commands-and-raw-evidence), with output logs `audit-resource.log` and `audit-IDE.log` in the same directory, and `locate-audit-IDE.log` for `38bb45a`. Core ended with `2046 checks passed`. EditorTests had 457 PASS lines and no FAIL or SKIP lines. The watchdog recorded exit 0, and `nav2-host/stdout.log` has 79 PASS lines and no FAIL or SKIP lines. The child-exit log has five PASS lines. The earlier `nav-host/` run had 75 passes before the native pane assertions were added. The optional `-Toolchains` suites were not run this session.

## Previous resume point at `a17f1a4`

Use the W8 checkout at `C:\Users\jazco\.codex\worktrees\m8-wip\Lapis-CPP` on `m8-wip`. The last committed code SHA is `27752c4ffa7bc2d840e060ce307f5db7e1e2e92b`. The handoff commit records the investigation. Preserve the tested audit edits that remain uncommitted in W8.

- `tests/lazarus/SpiderMemorySampler.cs` omits the extra sleep after a slow read and records `gui_ticks` separately.
- `tests/lazarus/measure-spider-memory.ps1` adds a separate matched 20-cycle cleanup run with 5 s and 60 s snapshots.
- `Source/Lazarus/LclMain.pas` and `Source/Lazarus/SpiderMemoryTrace.pas` add audit-build-only resource snapshots and read the LCL cache handle counts. Production cleanup behavior stayed as before.
- Preserve the pre-existing untracked `sol-m82-code.txt` and `sol-m82-followup.txt`. Generated evidence is local under `third_party/out/m82/close-audit/`, and the populated project is under `third_party/out/m82/native-memory/ordinary/fixture/`.

**Ordinary cadence is open.** Both new alternating pairs verified normal Open → Refresh → Close → IDE exit and the final empty-job record. Against the 20 ms limit, the maxima were **19.036 ms control / 20.428 ms active** and **17.099 ms control / 32.499 ms active**. Both misses occurred during IDE exit. The first spent 20.413 ms outside its query sequence. The second spent 32.482 ms in the two `GetGuiResources` calls. All prior and current misses are retained in `cadence-misses-all.csv`. The earlier forced-overlap stress evidence is separate under `third_party/out/m82/native-memory/full-overlap/`. This pass ran ordinary measurements and a cleanup pair. No new forced-overlap run was made.

**Cleanup was measured, with historical attribution limited.** The active IDE completed 20 settled opens, closes and worker reaps, and the matched no-tab IDE completed 20 idle windows. Both recorded 5 s and 60 s snapshots after the final close request. The late active/control counts were **65/59 GDI objects** and **181/181 process handles**. The corresponding GDI counts were **61/59** before the first open. There was no sustained resource growth across 20 cycles. The Win32 LCL source identifies the 2,761,264-byte bitmap as the widgetset's shared paint buffer. The audit observed a live handle at worker reap, 5 s, 60 s and the pre-finalization marker. The active IDE also had one extra font and two extra pens with zero references in the shared LCL caches. These observations match the active IDE's four-object increase over its own baseline. The earlier five-object aggregate lacked per-object evidence. No graph-owned retention was confirmed. The cleanup invocation completed every snapshot and exited 1 at its separate cadence check.

**Verified tests.** The pinned audit IDE built. The child-exit regression passed **5**, default EditorTests passed **457**, recorded inventory passed **3** with zero stat callbacks, and the fresh-profile Spider host passed **70**. Both watchdog runs returned exit 0. Build and freeze cancellation were acknowledged in the same measured tick as close, workers exited in that tick and 16 ms respectively, and neither cancelled epoch published. Core and the optional live-toolchain suites were outside this pass. See the [exact commands and raw logs](#close-audit-commands-and-raw-evidence) and [audit results](#ordinary-cadence-and-post-close-audit-from-27752c4).

**Next session.** Finish only ordinary sampler cadence and post-close cleanup. Keep the 20 ms full-run threshold, the same fixture and alternating fresh profiles, and the final empty-job sample. Preserve the child-exit, shutdown and stale-publication regressions. Keep forced-overlap evidence separate. Revisit cleanup only where new evidence identifies graph-owned retention. Broader navigation and inventory, semantic LSP traffic, M8.3 and branch promotion remain outside this scope.

## Audit follow-up from `5549eb6`

### Slow filesystem shutdown finding at `207af97`

The worker’s Windows drive and file-attribute queries at this checkpoint were synchronous. A thread already inside one of those calls could reach its next cancellation poll only after the call returned. Closing the pane transfers ownership to the worker, and shutdown waits for the native thread before finalizing the RTL. A wait timeout alone would leave worker-owned state live during finalization.

The historical regression substitutes a blocking Windows pipe read at the file-attribute call boundary. The test holds the reply for 750 ms after the close request, then lets the worker return normally. The worker acknowledged cancellation and exited after **766 ms** in the verified run, outside the respective 100 ms and 250 ms limits. The reservation stayed held during the wait and the cancelled epoch published no scene. The child returned exit 2. A separate run behind a 250 ms watchdog returned exit 124 and later drained independently. Returning a timeout to the caller never terminates the worker or frees its data. The shutdown fix below removes this dependency from structural construction.

Run from the checkout root. Raw output and watchdog status for the verified runs are in `third_party/out/m82/audit/verified-slow/` and `third_party/out/m82/audit/verified-watchdog-control/`. Earlier runs under `slow-io/`, `watchdog-control/` and `final-slow/` preserve the timing observations. The corrected watchdog retains its process handle before waiting to obtain the child exit status.

```powershell
$audit = 'third_party/out/m82/audit'
powershell.exe -NoProfile -File scripts/build-lazarus.ps1 -Target EditorTests -Toolchains *> "$audit/slow-build.log"
powershell.exe -NoProfile -File tests/lazarus/watch-spider-tests.ps1 -Scenario SlowIO -OutputDir "$audit/verified-slow" -TimeoutMs 15000 *> "$audit/verified-slow.log"
powershell.exe -NoProfile -File tests/lazarus/watch-spider-tests.ps1 -Scenario SlowIO -OutputDir "$audit/verified-watchdog-control" -TimeoutMs 250 *> "$audit/verified-watchdog-control.log"
```

### Paired native memory measurements

The audit build adds paint, store and retirement markers to the actual Win64 IDE. The same 4,200-entry `.dev` fixture and startup editor are used in each condition, with fresh profiles and language servers disabled. The project contains a real entry file and generated references to missing members with deep physical paths to bring each settled graph to its store limit. The external sampler assigns the IDE to a Windows job before resuming it and measures the whole job until it is empty. It records concurrent private bytes and working set, per-IDE handles and GUI objects, job member names and the kernel job commit peak. It records actual QPC intervals and fails the measurement if any interval exceeds 20 ms.

The ordinary run exercises the product’s preview and settled refresh. The audit-only direct rebuild schedules a second settled capture while the previous large model stays alive. It uses the existing capture, build, freeze, publication and teardown paths and supplies the full-store overlap case. The paint trace reads the bitmap selected in the actual canvas DC and records its stride times height times planes. The reaping and shutdown markers check whether the last observed canvas bitmap is still a live GDI object. Those pixel bytes and the store accounting are reported separately from process memory.

```powershell
$audit = 'third_party/out/m82/audit'
$root = (Get-Location).Path
$sdk = "$root/third_party/lazarus/sdk/{app}"
$bin = "$sdk/fpc/3.2.2/bin/x86_64-win64"
$out = "$root/third_party/out/IDE-spider-audit"
New-Item -ItemType Directory -Force "$out/units" | Out-Null
$env:Path = "$bin;$sdk;$env:Path"
& "$sdk/lazbuild.exe" "--pcp=$root/third_party/lazarus/config" "--lazarusdir=$sdk" "--compiler=$bin/fpc.exe" --os=win64 --cpu=x86_64 --widgetset=win32 --build-all --no-write-project "--opt=-dSPIDER_MEMORY_AUDIT -o$out/devcpp.exe -FU$out/units" Source/Lazarus/Lapis.lpi *> "$audit/memory-audit-build.log"
powershell.exe -NoProfile -File tests/lazarus/measure-spider-memory.ps1 -OutputDir "$audit/native-ordinary" -Pairs 1 -Units 4200 -BuildMs 6000 *> "$audit/native-ordinary.log"
powershell.exe -NoProfile -File tests/lazarus/measure-spider-memory.ps1 -OutputDir "$audit/native-overlap" -Pairs 1 -Units 4200 -BuildMs 6000 -DirectRebuild *> "$audit/native-overlap.log"
powershell.exe -NoProfile -File tests/lazarus/measure-spider-memory.ps1 -OutputDir "$audit/native-ordinary-buffered" -Pairs 1 -Units 4200 -BuildMs 6000 *> "$audit/native-ordinary-buffered.log"
powershell.exe -NoProfile -File tests/lazarus/measure-spider-memory.ps1 -OutputDir "$audit/native-overlap-buffered" -Pairs 1 -Units 4200 -BuildMs 6000 -DirectRebuild *> "$audit/native-overlap-buffered.log"
powershell.exe -NoProfile -File tests/lazarus/measure-spider-memory.ps1 -OutputDir "$audit/native-verified-overlap" -Pairs 2 -Units 4200 -BuildMs 6000 -DirectRebuild *> "$audit/native-verified-overlap.log"
```

Each pair directory holds `summary.csv`. Each condition holds `samples.csv`, `members.csv`, `phase-peaks.csv`, `marks.csv` and `trace.csv`. The first successful two-condition launch, under `native-final/`, had 27.243 ms and 21.998 ms sampling gaps, so those counts are exploratory. Earlier launcher attempts left raw startup and shutdown traces in `native-pair*/`. The final runner uses the main form’s reported HWND and waits on the original process handle.

The buffered ordinary pair recorded 15,904,768 versus 48,222,208 peak sampled IDE private bytes and 29,323,264 versus 61,353,984 peak sampled IDE working-set bytes (no tab versus active). The maximum job working sets were 45,899,776 and 61,353,984 bytes, and kernel job commit peaks were 15,904,768 and 48,271,360 bytes. The old large store overlapped the following small preview during ordinary refresh. The no-tab control had a 26.610 ms gap during startup. From the matched graph-open mark through process exit, its longest interval was 3.454 ms versus 8.640 ms active. The active allocation high-water mark was 49,761,174 accounted bytes.

The two direct-rebuild pairs under `native-verified-overlap/` ran in alternating order and exited 0. The run with delayed PowerShell window discovery and buffered samples recorded every interval below 20 ms through launch, build, overlapping stores, teardown and process exit. All memory values in the table are bytes. Job working set is the simultaneous sum for members of the job.

| Pair | Condition | IDE private peak | IDE WS peak | Job private peak | Job WS peak | Kernel job commit peak | IDE handles / GDI / USER peaks | Max sample gap |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- | ---: |
| 1 | No tab | 15,581,184 | 29,110,272 | 15,581,184 | 45,801,472 | 15,859,712 | 181 / 63 / 293 | 17.111 ms |
| 1 | Active | 69,849,088 | 83,419,136 | 69,849,088 | 83,419,136 | 69,926,912 | 182 / 68 / 317 | 7.611 ms |
| 2 | No tab | 15,482,880 | 29,118,464 | 15,482,880 | 45,854,720 | 15,900,672 | 184 / 64 / 293 | 6.682 ms |
| 2 | Active | 69,959,680 | 83,456,000 | 69,959,680 | 83,456,000 | 69,976,064 | 182 / 68 / 317 | 7.003 ms |

The largest paired IDE private-peak difference was 54,476,800 bytes (51.95 MiB). Both active runs showed 39,845,561 bytes in each store at the same time and a combined high-water of 89,595,345 accounted bytes including capture charges and the fixed auxiliary allowance. In both runs the sampled process peaks occurred during refresh. After the five-second teardown window, the active IDEs were at 15,065,088 private bytes each versus 14,802,944 and 14,811,136 for the two controls. All reported 180 handles at that point. The active IDEs showed 65 GDI objects and 290 USER objects versus 59 and 289 in both controls. Compiler version probes and console hosts appear in job startup. The job member logs show no language servers.

The selected Win32 canvas bitmap had 1,082 × 638 pixels at 32 bits per pixel and 2,761,264 stride bytes over its height. It was still live when the worker was reaped and when the application had drained before RTL finalization, consistent with Win32 LCL retaining a reusable widgetset bitmap. The trace measures that observed DDB and the sampled GUI object counts. Kernel GDI backing overhead and unrelated widgetset surfaces are outside the individual bitmap measurement.

### Search and regression commands

Scope lookup now locates only the requested group. The separate search pass still scans the workspace. The regression compares scoped and unscoped case-insensitive search, ordered hits capped at 100, and the full count of 103 matches.

```powershell
$audit = 'third_party/out/m82/audit'
powershell.exe -NoProfile -File scripts/build-lazarus.ps1 -Target Core *> "$audit/final-Core.log"
powershell.exe -NoProfile -File scripts/build-lazarus.ps1 -Target IDE *> "$audit/final-IDE.log"
powershell.exe -NoProfile -File scripts/build-lazarus.ps1 -Target EditorTests *> "$audit/final-Editor.log"
powershell.exe -NoProfile -File tests/lazarus/watch-spider-tests.ps1 -Scenario Host -OutputDir "$audit/verified-host" -TimeoutMs 105000 *> "$audit/verified-host.log"
```

The pinned Core rerun passed 2,046 checks including 1,724 Spiderweb checks. The ordinary IDE build exited 0. The regular EditorTests rerun logged 457 passes with zero failures or skips. These final builds and runs used the default suites. The earlier `slow-build.log` also records the existing toolchain-enabled Editor suite with 533 passes before the scoped-search cleanup. The fresh host profile disabled live language servers. The watchdog recorded exit 0 for 66 focused passes with zero failures or skips, including the scoped search assertion. The raw child output is in `verified-host/stdout.log`.

## Slow filesystem shutdown fix from `207af97`

Structural construction now uses captured membership and checks only path syntax. Named members remain visible even when their existence has never been verified. The scene counts their disk paths as unverified and the inspector explains when the check runs. The existing explicit Open action still checks the drive, parent and leaf attributes, reparse points and the editor identity before navigation. Graph construction and refresh issue no drive or file-attribute requests. Closing still transfers the model to the worker and waits for its native exit before finalizing the runtime.

The historical pipe-stall fixture remains in commit `207af97` and in the archived baseline executable. Its prior 766 ms result is in `third_party/out/m82/audit/verified-slow/stdout.log`. The archived executable reproduced the same failure with exit 2 and **765 ms** acknowledgement and exit in `third_party/out/m82/slow-shutdown/replay-207af97/`. Exit 124 from the watchdog is always a failure. The current executable uses the same focused switch to verify that the production worker publishes both a present and an absent recorded member as unverified, omits a disallowed executable, and never enters the injected file-stat callback. It also checks that the explicit Open validator still rejects a reparse-point parent. Separate host cases exercise in-flight shutdown during construction and freeze, plus root invalidation during construction.

### Matched flags and reproduction

The earlier count drops compared different suites. Core fell from **2,150 to 2,046** when the optional `-Toolchains` cases for the live language server, compiler builds and project targets were excluded. Both logs report **1,724 Spiderweb checks**. EditorTests fell from **533 to 457** under the same flag change. The toolchain-enabled log includes live diagnostics, completion, definition, references and rename, plus navigation, indexing and formatter checks absent from the default run. The matching controls for this pass are `third_party/out/m82/audit/final-Core.log` and `final-Editor.log`, and the fresh-profile `verified-host/` with live language servers disabled. The earlier toolchain-enabled comparisons are in `third_party/out/m82/lifecycle/final-Core.log` and `third_party/out/m82/audit/slow-build.log`.

Run serially from the checkout root with the staged Win64 SDK. The baseline copy command ran before rebuilding.

```powershell
$out = 'third_party/out/m82/slow-shutdown'
New-Item -ItemType Directory -Force "$out/baseline" | Out-Null
Copy-Item -LiteralPath 'third_party/out/EditorTests/EditorTests.exe' -Destination "$out/baseline/EditorTests.exe"
Get-FileHash -LiteralPath "$out/baseline/EditorTests.exe" | Format-List | Out-File "$out/baseline/executable-sha256.log"
powershell.exe -NoProfile -File tests/lazarus/watch-spider-tests.ps1 -Scenario SlowIO -Exe "$out/baseline/EditorTests.exe" -OutputDir "$out/replay-207af97" -TimeoutMs 15000 *> "$out/replay-207af97.log"
powershell.exe -NoProfile -File scripts/build-lazarus.ps1 -Target Core *> "$out/Core.log"
powershell.exe -NoProfile -File scripts/build-lazarus.ps1 -Target IDE *> "$out/IDE.log"
powershell.exe -NoProfile -File scripts/build-lazarus.ps1 -Target EditorTests *> "$out/EditorTests.log"
powershell.exe -NoProfile -File tests/lazarus/watch-spider-tests.ps1 -Scenario SlowIO -OutputDir "$out/recorded-paths" -TimeoutMs 15000 *> "$out/recorded-paths.log"
powershell.exe -NoProfile -File tests/lazarus/watch-spider-tests.ps1 -Scenario Host -OutputDir "$out/host" -TimeoutMs 105000 *> "$out/host.log"
```

Core passed **2,046 checks** including **1,724 Spiderweb checks**. The IDE built successfully and regular EditorTests logged **457 passes**. The recorded-path regression logged **3 passes** and `stat_callbacks=0`. The fresh-profile host logged **70 passes**, up from 66 with the added construction-shutdown assertions. Both candidate watchdog runs recorded exit 0. All three test logs with pass markers had zero failures or skips.

In `host/stdout.log`, both in-flight shutdowns acknowledged cancellation in the same measured tick as the close request. The worker exited in that same tick during construction and in 15 ms during freeze. Neither cancelled epoch published a scene. The root-change control delivered the replacement in 15 ms with no obsolete publication. Raw watchdog exit status and child streams are under `recorded-paths/` and `host/`. The native memory sampler follow-ups remain for a separate pass.

## Native memory gate from `1c75b5d`

Child process handles now include `SYNCHRONIZE`. The sampler requires a signaled handle before accepting an access-denied or partial-copy memory query as an exit race. It propagates other memory errors and propagates those two errors for a live process. The regression releases a real short-lived job child between handle open and memory read. Because PSAPI can return counters even after process exit, the fixture injects the partial-copy result at that point. It also checks that access denied on a live handle and an unrelated error on an exited handle remain failures. The old-mask negative control exited 1 with the partial-copy exception, and the corrected regression passed five checks. Raw logs are `third_party/out/m82/native-memory/child-exit-verified.log` and `child-exit-old-mask.log` under that directory. The first probe without error injection is retained in `child-exit.log`.

The native harness writes all 4,200 member files and uses the same physical files and project bytes within each paired run. Each condition gets a fresh profile and a separate project layout filename. Live language servers are disabled. The ordinary condition must record preview and full stores followed by settled paint after Open and again after Refresh, with a new epoch and the previous full store still alive during the refresh preview. Close must detach the tab and reap the worker before IDE exit. The separate forced-overlap condition requires both full stores during refresh. The no-tab condition must record startup and shutdown with no graph events.

### Commands and raw evidence

Run from the checkout root in Win64 Windows PowerShell. The child-exit regression uses the sampler source directly.

```powershell
$gate = 'third_party/out/m82/native-memory'
New-Item -ItemType Directory -Force $gate | Out-Null
Add-Type -Path @('tests/lazarus/SpiderMemorySampler.cs','tests/lazarus/SpiderMemorySamplerTests.cs') -OutputAssembly "$gate/ChildExitVerified.exe" -OutputType ConsoleApplication
& "$gate/ChildExitVerified.exe" "$gate/child-exit-verified" *> "$gate/child-exit-verified.log"
(Get-Content -Raw tests/lazarus/SpiderMemorySampler.cs).Replace('0x1010 | 0x00100000', '0x1010') | Set-Content "$gate/SpiderMemorySamplerOldMask.cs"
Add-Type -Path @("$gate/SpiderMemorySamplerOldMask.cs",'tests/lazarus/SpiderMemorySamplerTests.cs') -OutputAssembly "$gate/ChildExitOldMask.exe" -OutputType ConsoleApplication
& "$gate/ChildExitOldMask.exe" "$gate/child-exit-old-mask" *> "$gate/child-exit-old-mask.log"
```

Run each `Add-Type` build in a fresh PowerShell process. The old-mask executable is the deliberately failing control. Next build the audited IDE with the staged Win64 SDK and run the ordinary pairs and stress pair serially.

```powershell
$gate = 'third_party/out/m82/native-memory'
$root = (Get-Location).Path
$sdk = "$root/third_party/lazarus/sdk/{app}"
$bin = "$sdk/fpc/3.2.2/bin/x86_64-win64"
$out = "$root/third_party/out/IDE-spider-audit"
New-Item -ItemType Directory -Force "$out/units" | Out-Null
$env:Path = "$bin;$sdk;$env:Path"
& "$bin/windres.exe" --preprocessor=cpp.exe -I Source/Lazarus -O res -o third_party/out/LapisPalette.res Source/Lazarus/LapisPalette.rc *> "$gate/audit-resource.log"
& "$sdk/lazbuild.exe" "--pcp=$root/third_party/lazarus/config" "--lazarusdir=$sdk" "--compiler=$bin/fpc.exe" --os=win64 --cpu=x86_64 --widgetset=win32 --build-all --no-write-project "--opt=-dSPIDER_MEMORY_AUDIT -o$out/devcpp.exe -FU$out/units" Source/Lazarus/Lapis.lpi *> "$gate/audit-IDE.log"
powershell.exe -NoProfile -File tests/lazarus/measure-spider-memory.ps1 -OutputDir "$gate/ordinary" -Pairs 2 -Units 4200 -BuildMs 6000 *> "$gate/ordinary.log"
powershell.exe -NoProfile -File tests/lazarus/measure-spider-memory.ps1 -OutputDir "$gate/ordinary-repeat" -FixtureDir "$gate/ordinary/fixture" -Pairs 2 -Units 4200 -BuildMs 6000 *> "$gate/ordinary-repeat.log"
powershell.exe -NoProfile -File tests/lazarus/measure-spider-memory.ps1 -OutputDir "$gate/full-overlap" -FixtureDir "$gate/ordinary/fixture" -Pairs 1 -Units 4200 -BuildMs 6000 -DirectRebuild *> "$gate/full-overlap.log"
powershell.exe -NoProfile -File scripts/build-lazarus.ps1 -Target Core *> "$gate/Core.log"
powershell.exe -NoProfile -File scripts/build-lazarus.ps1 -Target EditorTests *> "$gate/EditorTests.log"
powershell.exe -NoProfile -File tests/lazarus/watch-spider-tests.ps1 -Scenario SlowIO -OutputDir "$gate/recorded-paths" -TimeoutMs 15000 *> "$gate/recorded-paths.log"
powershell.exe -NoProfile -File tests/lazarus/watch-spider-tests.ps1 -Scenario Host -OutputDir "$gate/host" -TimeoutMs 105000 *> "$gate/host.log"
```

The ordinary commands alternate control then active and active then control. The pair directories retain `summary.csv` and `paired-deltas.csv` even if the cadence gate fails. Each condition has the original `samples.csv`, `members.csv`, `phase-peaks.csv`, `marks.csv` and `trace.csv`.

### Ordinary results

All four ordinary pairs completed the intended phases. The first full stores in each active run grew to about 38 MiB accounted. Refresh held that store while constructing a small preview, then built the next full store while holding the preview. The worker reaped after tab close and before IDE exit. One pair met the 20 ms target through the empty-job sample. Three pairs missed it and remain in the evidence. Peak values and deltas below are sampled bytes. Working set for the job is the concurrent sum of its members, which can count shared pages more than once.

| Run and pair | Max gap no tab / active | IDE private peak no tab / active | IDE private peak delta | IDE WS peak no tab / active | Job WS peak no tab / active | Kernel job commit peak no tab / active | Peak IDE GDI / handles no tab → active |
| --- | --- | --- | ---: | --- | --- | --- | --- |
| Ordinary 1 | 16.503 / 28.668 ms | 15,728,640 / 46,661,632 | 30,932,992 | 28,966,912 / 58,474,496 | 45,858,816 / 58,474,496 | 15,872,000 / 46,694,400 | 64 / 184 → 68 / 182 |
| Ordinary 2 | 15.944 / 33.401 ms | 15,761,408 / 46,440,448 | 30,679,040 | 28,946,432 / 59,699,200 | 45,858,816 / 59,699,200 | 15,900,672 / 46,485,504 | 63 / 181 → 67 / 182 |
| Repeat 1 | 13.041 / 13.379 ms | 15,896,576 / 48,070,656 | 32,174,080 | 28,995,584 / 61,108,224 | 45,850,624 / 61,108,224 | 15,896,576 / 48,095,232 | 63 / 181 → 67 / 184 |
| Repeat 2 | 20.420 / 24.933 ms | 15,691,776 / 48,160,768 | 32,468,992 | 29,073,408 / 59,412,480 | 45,854,720 / 59,412,480 | 15,900,672 / 48,214,016 | 64 / 181 → 68 / 184 |

Sampled job private peaks equaled the IDE private peaks in these runs. Five seconds after tab close, private bytes were 233,472–1,056,768 higher than the matched controls. All eight IDEs then reported 180 handles. The active IDEs reported 64 GDI objects versus 59 in the controls. The observed Spiderweb DDB was 1,082 × 638 at 32 bits per pixel and 2,761,264 pixel bytes. It was still live at worker reap and at the pre-finalization shutdown marker in each active run. This probe sizes the selected canvas bitmap and cannot account for unrelated surfaces or kernel backing overhead. The largest ordinary allocation high-water was **49,719,048 accounted bytes** including the fixed auxiliary allowance.

The ordinary cadence gate remains open for repeatable coverage. Both ordinary invocations exited 1 at the cadence check after writing all pair results. The two initial active maxima were during IDE exit. The repeat's 24.933 ms active interval was also during exit and included 23.886 ms inside one sample's query sequence. The repeat's 20.420 ms control interval was in the matched open window and followed a 0.037 ms query sequence. The measurements preserve both time spent within queries and time between them. The timestamps establish these gaps without identifying the exact OS cause.

### Forced-overlap stress result

The separate stress pair met the cadence target with maxima of **13.216 ms** no tab and **15.223 ms** active. Its trace shows both **39,845,835-byte** stores alive together during refresh. The separate allocation high-water was **89,558,083 accounted bytes**.

| Metric | No tab | Active |
| --- | ---: | ---: |
| IDE and sampled job private peak | 15,896,576 B | 68,861,952 B |
| IDE working-set peak | 28,958,720 B | 81,879,040 B |
| Job working-set peak | 45,850,624 B | 81,879,040 B |
| Kernel job commit peak | 15,896,576 B | 68,923,392 B |
| Peak IDE GDI / handles | 64 / 181 | 68 / 182 |
| IDE private bytes just before exit | 14,675,968 B | 15,171,584 B |

The active private peak exceeded the no-tab peak by **52,965,376 bytes**. At worker reap and at the shutdown marker, the same 2,761,264-byte canvas bitmap was live. The ordinary and stress jobs included compiler version probes and console hosts. The member logs showed no language servers. Kernel job commit captures brief job peaks independently of the sampled process totals. This stress pair provides separate evidence for full-store overlap.

### Checkpoint verification

The final sampler source also passed the five child-exit checks with `powershell.exe -NoProfile -File third_party/out/m82/native-memory/run-child-exit-checkpoint.ps1`. The raw result is `child-exit-checkpoint.log` under the same directory. With the matched default flags, Core passed **2,046** checks including **1,724** Spiderweb checks, and EditorTests passed **457**. The recorded-path test passed **3** with zero stat callbacks, and the fresh-profile host passed **70**. Both watchdog runs exited 0. In-flight build and freeze acknowledged in the same measured tick as close. Worker exits were in the same tick for build and 32 ms for freeze. Neither cancelled epoch published. Broader navigation and structural inventory checks remain for the next pass.

## Ordinary cadence and post-close audit from `27752c4`

### Cadence diagnosis and repeat

The retained QPC traces contain seven intervals over 20 ms. Five spent 20.383–33.125 ms between query sequences. The other two spent 19.712 and 23.886 ms inside a query sequence. The harness now skips its additional 1 ms sleep when a read already took at least 1 ms. Each row also records the QPC duration of the two `GetGuiResources` calls as `gui_ticks`. The 20 ms check still covers the full run through the final empty-job record.

Two ordinary pairs ran with fresh profiles on the same physical 4,200-file fixture, first no-tab then active and then active followed by no-tab. Both observed the normal Open, Refresh, tab detach, worker reap, and IDE exit phases. The repeat exited 1 at the cadence check after writing all four condition summaries.

| Pair | No-tab max gap | Active max gap | Active IDE private peak delta |
| --- | ---: | ---: | ---: |
| 1 | 19.036 ms | 20.428 ms | 31,223,808 B |
| 2 | 17.099 ms | 32.499 ms | 29,007,872 B |

Both new misses occurred during IDE exit while the job still had one process. The 20.428 ms interval spent 20.413 ms outside the query sequence. The 32.499 ms interval spent 32.482 ms in `GetGuiResources`. Ordinary cadence remains open. All eight prior ordinary traces and the four new traces remain in their original directories. The derived miss list for the ordinary and cleanup runs is `third_party/out/m82/close-audit/cadence-misses-all.csv`. It includes QPC, phase, preceding query duration, time outside that query, and GUI query duration where available.

### Post-close ownership and growth

The matched cleanup pair verified 20 settled opens, closes and worker reaps in the active IDE. The control kept the same populated project and had no graph events. Both jobs reached an empty final sample. The diagnostic snapshots measured GDI resources on the IDE thread and paired them with the immediately preceding process sample. Each condition had 23 snapshots including its pre-open baseline.

| Snapshot | No-tab GDI / process handles / USER | Active GDI / process handles / USER | No-tab / active private bytes |
| --- | --- | --- | --- |
| Before first open | 59 / 180 / 291 | 61 / 180 / 292 | 14,684,160 / 14,639,104 |
| About 5 s after close 20 | 59 / 181 / 290 | 65 / 181 / 291 | 14,655,488 / 15,319,040 |
| About 60 s after close 20 | 59 / 181 / 290 | 65 / 181 / 290 | 14,655,488 / 15,319,040 |

The active GDI series began at 64 for the first two post-close snapshots, settled at 65, and briefly reached 67 at cycles 9, 12 and 16 before returning to 65. The no-tab series stayed at 59. Process handles changed from 180 to 181 at cycle 11 in both conditions. Private bytes varied across the cycles and were flat from 5 s to 60 s in both conditions. There was no sustained resource accumulation over the 20 cycles.

The bitmap belongs to the pinned Win32 LCL widgetset. In `lcl/interfaces/win32/win32callback.inc`, `PrepareDoubleBuffer` selects the shared `CurDoubleBuffer.Bitmap` into the paint DC. `TCustomControl.PaintWindow` in `lcl/include/customcontrol.inc` lends that DC to the canvas for the call. The widgetset restores the selected object and deletes the paint DC after painting. The top-level backing bitmap stays in the widgetset cache until it is replaced or released by Win32Int finalization. The same **2,761,264-byte** bitmap was live at each worker reap and both late snapshots, with a stable handle through the pre-finalization marker. The canvas probe and these ownership paths establish the lifetime of the bitmap.

The GDI comparison reproduced a five-object gap at closes 1 and 2 and showed six at both late snapshots. The late active IDE was four objects above its own pre-open count. The LCL graphics caches contained exactly one new font and two new pens at zero references. Brush count was unchanged. These three cache entries and the shared bitmap account for the four-object increase within the active IDE. The other two objects of the late cross-process difference were already present before the graph opened. Earlier traces only had aggregate counts, so they cannot identify each object in the historical five-object snapshot. No graph-owned retention was confirmed, and production cleanup was left intact.

The cleanup pair also reported cadence misses. The no-tab gaps were 33.172 ms after close 20 and 28.698 ms during exit. Active gaps were 24.660 ms at open 3, 33.951 ms after close 5, 24.810 ms after close 9 and 65.960 ms at open 11. The timed UI snapshots and cycle verification are separate from these cadence misses.

### Close-audit commands and raw evidence

Use the pinned Win64 SDK and run the native commands serially from the checkout root. The cleanup mode uses separate no-tab and active IDEs. Each condition has 20 matched open/close windows and post-close snapshots at five and 60 seconds after the final close request.

```powershell
$gate = 'third_party/out/m82/close-audit'
$root = (Get-Location).Path
$sdk = "$root/third_party/lazarus/sdk/{app}"
$bin = "$sdk/fpc/3.2.2/bin/x86_64-win64"
$out = "$root/third_party/out/IDE-spider-audit"
New-Item -ItemType Directory -Force $gate | Out-Null
$env:Path = "$bin;$sdk;$env:Path"
& "$bin/windres.exe" --preprocessor=cpp.exe -I Source/Lazarus -O res -o third_party/out/LapisPalette.res Source/Lazarus/LapisPalette.rc *> "$gate/audit-resource.log"
& "$sdk/lazbuild.exe" "--pcp=$root/third_party/lazarus/config" "--lazarusdir=$sdk" "--compiler=$bin/fpc.exe" --os=win64 --cpu=x86_64 --widgetset=win32 --build-all --no-write-project "--opt=-dSPIDER_MEMORY_AUDIT -o$out/devcpp.exe -FU$out/units" Source/Lazarus/Lapis.lpi *> "$gate/audit-IDE.log"
$fixture = 'third_party/out/m82/native-memory/ordinary/fixture'
powershell.exe -NoProfile -File tests/lazarus/measure-spider-memory.ps1 -OutputDir "$gate/ordinary" -FixtureDir $fixture -Pairs 2 -Units 4200 -BuildMs 6000 *> "$gate/ordinary.log"
powershell.exe -NoProfile -File tests/lazarus/measure-spider-memory.ps1 -OutputDir "$gate/cleanup" -FixtureDir $fixture -Pairs 1 -Units 4200 -Cleanup *> "$gate/cleanup.log"
powershell.exe -NoProfile -File "$gate/analyze-cadence.ps1" *> "$gate/cadence-analysis-host.log"
& "$gate/analyze-all-cadence.ps1" *> "$gate/cadence-analysis-all.log"
powershell.exe -NoProfile -File scripts/build-lazarus.ps1 -Target EditorTests *> "$gate/EditorTests.log"
powershell.exe -NoProfile -File tests/lazarus/watch-spider-tests.ps1 -Scenario SlowIO -OutputDir "$gate/recorded-paths" -TimeoutMs 15000 *> "$gate/recorded-paths.log"
powershell.exe -NoProfile -File tests/lazarus/watch-spider-tests.ps1 -Scenario Host -OutputDir "$gate/host" -TimeoutMs 105000 *> "$gate/host.log"
powershell.exe -NoProfile -File "$gate/run-child-exit.ps1" *> "$gate/child-exit.log"
```

The ordinary condition directories retain `samples.csv`, `marks.csv`, `phase-peaks.csv`, `trace.csv` and `members.csv`. Pair summaries and deltas are in the parent directory. The cleanup condition directories also record `cleanup.csv`. The derived timelines and cache handle differences are `cleanup-timeline.csv` and `cache-new-handles.csv` under `$gate`. `analyze-all-cadence.ps1` extends the retained-interval analysis to the cleanup pair and writes `cadence-misses-all.csv`. The audit bitmap and resource snapshots are read-only and are compiled only in the `SPIDER_MEMORY_AUDIT` build.

## Executed controls and evidence

The preflight confirmed the expected clean worktree and SHA. Lazarus 4.6 and FPC 3.2.2 matched the recorded SHA-256 values. Their host version checks passed after the documented sandbox DLL relocation error. GCC 16.2.0 r3, GDB 18.1, clangd 23.1.7, CMake 4.5.1, Ninja 1.13.2, Node 24.24.0, Pyright 1.1.414 and CPython 3.14.3 reported the expected versions.

| Control | Observed result | Evidence under `third_party/out/m82/` |
| --- | --- | --- |
| Baseline Core with toolchains | 2,150 checks including 1,724 Spiderweb checks | `baseline/Core.log` |
| Baseline IDE | Exit 0, SHA-256 `BCCD760A4128091EB5D00D1A71AC861675A12607E55A5FC6E0AEBEE7C96CEBB5` | `baseline/IDE.log` |
| Baseline Editor with toolchains | Exit 0, 533 PASS markers | `baseline/EditorTests.log` |
| Baseline native startup, input and sync | C++ and Python harnesses passed with five measured runs and separate warm-up. Sync control exited 0. | `baseline/performance.log`, `baseline/python.log`, `baseline/sync.log` |
| Checkpoint Core with toolchains | Exit 0, 2,150 checks including 1,724 Spiderweb checks | `checkpoint/Core.log` |
| Checkpoint IDE | Exit 0 on the pinned Win64 SDK | `checkpoint/IDE.log` |
| Checkpoint Editor with toolchains | Exit 0, 533 PASS markers, zero FAIL or SKIP markers | `checkpoint/EditorTests.log` |
| Initial integrated native host run | 24 passes and one preview observation failure. Save All, close cancellation, native editor ownership, focus, bindings for closed files, and worker drain passed. | `checkpoint/host.log` |
| Final focused native host run | Exit 0, 25 passes. Both binaries rebuilt with a counter in the actual canvas paint event. It observed preview paint before the settled scene. | `checkpoint/IDE-preview-count.log`, `checkpoint/EditorTests-preview-count.log`, `checkpoint/host-preview-count.log` |

Baseline startup medians in ms were empty 569, C++ project 601, Python 586, mixed 598, large Python 702 and 40-module Python 585. The corresponding C++, Python, large Python and 40-module Python edit p95 medians were 8.8323, 9.0646, 9.5409 and 9.5701 ms. The launch CSVs are in the `perf-*` and `perf-python-*` directories named in the logs. These are baseline controls. There is no paired candidate performance result at this checkpoint.

Prototype runs under `prototype/` exercised the real Windows filename dialog. Early failures included a fixture that set text without marking it dirty, a duplicated path separator in the filename and a byte assertion that expected a trailing newline on an untitled buffer. The initial integrated test sampled the scene after the message pump could already have advanced past the preview. The final focused run counts paints inside the canvas, with no claim about first-paint latency. The regular Core and Editor regression runs preceded this instrumentation-only change. The focused harness drives native controls and messages. Physical input, terminal key forwarding and live debugger jumps under graph load were not exercised.

## Continuation sequence

1. Rebuild and rerun the focused host and existing regressions on this checkpoint. Complete the host gate with exact source Back/Forward and graph history independence, Ctrl+Tab, project/search jumps, Git refresh counts, terminal keyboard delivery and live GDB and Python stops to already-open and closed files. Verify normal source commands and focus with both host views. Compare source and graph controls under identical fixtures.
2. Freeze exact structural manifests for .dev virtual folders, physical groups, nested Python roots, loose documents and available CMake contexts. Verify membership tuples, stable identity, exclusions, unsafe paths, missing/capped input and first useful paint across all roots. Improve root-level coverage, limit reporting, and native navigation and accessibility where the fixtures expose gaps. Compile-database hints remain optional.
3. Carry the recorded-inventory and in-flight shutdown checks forward. Extend the native gates to in-flight navigation and independently mutated project and Python inventories.
4. Finish and check the hierarchical projection and interaction requirements. In particular, check layout stability, search selection outside the projection, history branching, edge/adjacency interaction, focus, keyboard equivalents, and clipping. The current scene uses simple layered placement and bounded scans for paint and hit testing. It has no spatial grid or measured DPI/theme coverage yet.
5. Run the paired unused and active native measurements from the architecture, with raw timings, process sampling, and physical-input limitations. Baseline shortfalls or variability need paired analysis. Verify zero graph semantic requests, ingestion, capability changes and hidden bindings using protocol controls. Keep the deferred binding-competition finding separate. Update the handoff and stop for independent M8.2 review only once its gates pass.

## Reproduction

Use the verified Win64 SDK and staged local toolchains. Run native suites serially from the checkout root. Supply a fresh, disposable profile for each focused run.

```powershell
powershell.exe -NoProfile -File scripts/build-lazarus.ps1 -Target Core -Toolchains
powershell.exe -NoProfile -File scripts/build-lazarus.ps1 -Target IDE
powershell.exe -NoProfile -File scripts/build-lazarus.ps1 -Target EditorTests -Toolchains
third_party/out/EditorTests/EditorTests.exe --spider-host -c third_party/out/m82/native-profile
powershell.exe -NoProfile -File tests/lazarus/measure-performance.ps1 -Runs 5
powershell.exe -NoProfile -File tests/lazarus/measure-python.ps1 -Runs 5 -LargeRuns 5
third_party/out/EditorTests/EditorTests.exe --measure-sync
```

For an alternating run, stage the control executable alongside the IDE output directory at `third_party/out/IDE-control/devcpp.exe` so the existing toolchain lookup works. Use fresh fixture and profile copies for each label.
