# M8 parallel development handoff

**2026-12-24 · M8.3a remains closed.** The independent [review](M8_3A_REVIEW.md)
and operator decisions described in the [baton](M8_3A_BATON.md) are pending.
All failed measurements and acceptance requirements stand. No shared LSP,
broker or provider changes, production semantic requests, M8.3b work or M8.6
redesign are included.

The pre-existing `Lapis-CPP-parallel` worktree was clean on `m8-parallel-dev`.
HEAD, merge base and origin/m8-wip were all
`405421ba2f28161db706a2c8a01188119eda9051`. Work stayed on this branch.
Workers used separate files and private build outputs. The lead integrated
each path set and took over EditorTests.lpr after the canvas commit.

## Checkpoints and pickup order

For a future authorized integration, review the range above that base and
cherry-pick in the order below. The fixture generator is independent.
Keep the canvas tests before the broader widget changes in the same program.
No merge into either protected worktree has occurred.

| Commit | Completed changes |
| --- | --- |
| `6c4e096` | SpiderGraph.ResolveSites excludes verified denials of exact canonical pairs before owner and target competition. SpiderTests covers two agreeing origins, a rival, removal, invalidation, file fallback, candidate grades and deterministic witnesses. |
| `26e2ef1` | LclSpiderweb clears the node or edge, native result selection, inspector and actions on an empty left click. Movement beyond the existing threshold latches a pan, even after returning to the press point. EditorTests checks jitter and distant release too. |
| `c17539f` | PythonDebugModel and LclPythonDebug keep adapter-confirmed points separate from saved removal intent. Rejection exposes the active marker, another toggle retries removal, and a newer successful reply supersedes older replies for that file. Includes PythonBreakpointTests and its headless runner. |
| `6a297d0` | [Offline qualification fixtures](../../tests/lazarus/qualification/README.md) generate sources, an unsaved overlay and expected.json. Defaults include 500 Python client modules, 502 primary hub calls, a single rare call, disconnected chains of 128 and 3 hops, a file over 1 MiB, duplicate module names in two roots and 3,600 C++ call sites in a third. |
| `11fae3c` | EditorTests and PythonDebugEditorTests check the source caret and clean buffer across graph history, ordered terminal Left/Delete bytes, per-root gutter and F4 routing and close/reopen. test-offline-widgets.ps1 runs private copies on hidden desktops. |

## Verification on Win64

| Run | Result |
| --- | --- |
| Original graph with new fixture | Failed on a denied rival suppressing an independent target. Corrected checked build passed 1,793 Spiderweb checks with all 262,248 traced allocations freed. |
| Integrated Core | 2,117 checks passed including the 1,793 Spiderweb checks. |
| Terminal backend | 44 checks passed including ConPTY output draining. |
| Python breakpoint model | Original model reproduced the hidden active marker. All 30 headless checks passed after the fix, including late replies, relocation, saved state and teardown. |
| Hidden widgets | 457 editor and project checks, 36 offline debugger checks and 179 Spiderweb host checks passed. The Python peer trace matched the no-tab control. |
| Fixture generator | Two tests passed using Python 3.14.5. Python AST checks cover disk and dirty bindings. C++ checks are lexical. Smaller runs matched byte for byte. |

The first offline debugger run relied on host interpreter discovery and failed
two retention checks. Offline tests now supply separate inert paths when unset.
The first general editor run used an external profile and failed two portable
storage checks. The runner keeps config-lazarus beside a disposable executable.
Both suites passed with their original assertions intact.

### Repeating the checks

Use the pinned Lazarus 4.6 and FPC 3.2.2 SDK under third_party. Build
EditorTests.lpi with the resource and lazbuild steps in scripts/build-lazarus.ps1.
The normal EditorTests target also launches widgets, so on a hidden-only host
use the compile steps alone. Run the following sequentially from the repo root
with PowerShell 7.3+ and Python 3.10+.

```powershell
./scripts/build-lazarus.ps1 -Target Core
./tests/lazarus/test-terminal-backend.ps1
./tests/lazarus/test-python-breakpoints.ps1
./tests/lazarus/test-offline-widgets.ps1
python -I -B tests/lazarus/qualification/test_fixtures.py -v
```

## Pending evidence and risks

- The [M8.1 handoff](M8_1_HANDOFF.md) names P2 without a reproducer. The
  regression follows its P1.2 exact-pair rule. Compare any separately held
  audit example before closing the original finding. Live provider binding
  quality has not been evaluated.
- Recheck the modeled breakpoint races with a live adapter when available.
  No live debugpy release run, physical keyboard or mouse input, visual theme,
  screen reader or display qualification was performed. The widget results
  cover control methods, Windows messages and LCL dispatch.
- Reconcile changes to the same graph and widget units before picking.
  Rerun the suites after integration. Build outputs, profiles and logs stay
  under ignored third_party paths.
- The generated workloads supply source facts only. No timing matrix was
  rerun. Any remediation experiment, transport change or new provider strategy
  depends on review and operator direction. Keep production graph traffic off.
