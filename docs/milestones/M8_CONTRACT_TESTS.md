# M8.0.R · Spiderweb acceptance fixtures

These are mandatory tests of the [architecture](M8_ARCHITECTURE.md). See the [M8.1 checkpoint](M8_1_HANDOFF.md) for executed core fixtures and remaining verification. The [M8.0 probes](M8_PROBES.md) supply separate live-server observations. Test both the pure store/query contract and the adapter paths as they become available.

> **Changed on 2026-12-28.** The [acceptance contract](M8_ACCEPTANCE.md) replaces the numbers and the order of the [isolation gate](#isolation-gate) below, and M8.3b no longer waits for it. The fixtures for binding, traversal, coverage and continuation stay mandatory.

## Phase-specific acceptance

- M8.1 uses supplied observations and proofs only. Require deterministic identity, provenance, freshness, applicability, invalidation, coverage and traversal outcomes, including simulated rebind events. No language validation is performed by the core.
- M8.2 requires the native sibling-host prototype, structural Global, hierarchical layout and host controls. No semantic activity.
- M8.3a requires the isolation gate before any product semantic activity. Freeze a reproducible matrix of exact response byte sizes, fragmentation, concurrency and peer delays in milliseconds for representative valid cases before measuring. Keep malformed frames and deliberately broken or stalled peers in separate fault tests. Report each population separately.
- M8.3b requires provider-specific live positive reference controls and the live binding change below for every enabled language with equivalent fixtures. Direct-call validation remains optional. No custom parser or duplicate index.
- M8.4 compares default validated and explicitly opted-in candidate workflows on the same representative cross-file change-impact task, configuration and starting snapshot. Record correctly identified dependents, missed and extra results, site accuracy, time, actions and whether users can distinguish uncertainty. Report practical usefulness in both modes without weakening proof rules.
- M8.6 and release require both hierarchical and organic layouts, semantic zoom and full interaction controls. Release also requires both full regression matrices.

## Binding invalidation

Use a deterministic peer with an independently supplied fixture manifest as the test oracle. The peer can replay old index data after acknowledging a request. Never feed the manifest to a production provider. Both buffers are open. In `choice.h` use these three lines.

```cpp
namespace Red { int leaf(); }
namespace Blu { int leaf(); }
using Red::leaf;
```

In `caller.cpp` use these two lines.

```cpp
#include "choice.h"
int wrap() { return leaf(); }
```

The only call token stays at line 1, columns [20,24) in zero-based UTF-16. Both declarations exist at all times. Keep caller version 1, path, caller bytes, enclosing symbol, token text and returned caller range fixed. Use one profile with no macros. The fake validation adapter supplies explicit witnesses for the chosen using-declaration, its source fingerprint and the matching target. Run these steps in order.

| Step | Input and control | Exact default result for Calls only |
| --- | --- | --- |
| 1 | Header H1 v1, applicable context. Agreeing Red report and independent H1 binding proof. Queue another H1 request. | Only wrap → Red.leaf at that site. Impact(Red.leaf) = {wrap:1}. Forward Trace to Red.leaf has one hop. |
| 2 | Edit **only the unsaved header** to `using Blu::leaf;`. Disk still H1. Before sync inject the outstanding H1 reply. | Reject old delivery, invalidate Red proof and affected aliases immediately. No eligible call. Both impacts empty. Show stale evidence and pending revalidation. |
| 3 | After normal H2 v2 sync issue a **new** request under current fences. Return the same Red target, same site, even a second agreeing old index reply. | New report retained separately with unknown dependency freshness or contradiction if H2 checked. Red proof remains stale. No eligible call, both traces have no validated witness. Never mark the server index fresh. |
| 4 | Supply Blu report without proof, then an independent matching H2 binding witness with Blu resolution. | Before proof no eligible call. Afterwards only wrap → Blu.leaf at the same site. Impact(Blu.leaf) = {wrap:1}, Impact(Red.leaf) = ∅. Trace to Blu has one hop. The obsolete report cannot outvote H2. |
| 5 | Change the profile to a context with unknown applicability and replay the H2 result. Undo the edit and reopen with v1 in a new generation. | No inherited validation in either new context. No eligible call until a new binding proof. The reused v1 and repeated bytes never resurrect H1. |

Repeat with unknown dependency closure and require context-wide invalidation. Repeat with a caller in another root using the same physical header. Invalidate both dependent contexts, leaving an unrelated proven-independent root intact. Run a live variant without the fake witness. If the server cannot validate the new target, a visible gap is required. Never accept the old target as validated. This tests a product invariant independently of whether a pinned server reproduces a stale reply.

## Traversal fixtures

Each row starts from a fresh snapshot. Unless stated, every dependency has an individual applicable, independently validated witness with matched inputs. All controls are enabled, forward Trace is directional, Impact is reverse, depth is six, no extra edges exist. Distances are hops. Compare exact ordered node IDs, edge kinds, directed steps, risk labels, counts, site IDs and frontier reasons. Repeat under reversed insertion, shuffled reply order and reassigned integer handles. Use equivalent semantic keys ordering A before B before C before D.

| Case | Facts | Expected result |
| --- | --- | --- |
| Header only | main.c includes api.h, api.h includes base.h, api.h contains f. main.c contains g. | Local outgoing(main.c, 2) = {api.h:1, base.h:2}. Impact(base.h) = {api.h:1, main.c:2}. Impact(f) = ∅. Trace(main.c, f) and Trace(g, f) absent. No inferred use. |
| Unknown lexical owner | F references S at site r, owner unknown. S calls T. H includes F. F contains g. | Impact(S) = {F:1}. Impact(T) = {S:1, F:2}. Trace(F, T) = F references S calls T with r. Neither H nor g enters either impact. Trace(H, S) absent. No symbol owner guessed. |
| Ownerless connection | S1 ← F → S2 consists of two distinct ownerless references. | Connection Trace(S1,S2) and Trace(S2,S1) absent. F is reachable as a terminal from each symbol. Neither path may continue through F. |
| Mixed kinds | A calls B, B references C, C uses type D. | Trace(A,D) has exactly those three steps. Impact(D) = {C:1, B:2, A:3}. With references off only C:1 remains and Trace(A,D) is absent. Reverse Trace(D,A) shows all three reversed steps. |
| Turns | A calls B, C calls B. | Local(A) cannot reach C in either independent walk. Neither forward nor reverse Trace(A,C) finds a path. Connection mode yields A → B ← C with step 2 reversed and no dependency claim. |
| Shorter candidate | A calls B, B calls D, inferred A calls D with matched site and applicable context. | Default Trace(A,D) = A → B → D, distance 2. Default Impact(D) = {B:1, A:2}. With candidates also report A → D, distance 1 inferred. Preserve validated distance 2 and its witness. |
| Cycle and diamond | Calls A → B, A → C, B → D, C → D, B → B and D → B. | Impact(D) = {B:1, C:1, A:2} once each, no D. Ordered shortest routes A-B-D then A-C-D, both length 2. Keep the B self-edge. Trace(B,B) = zero hops. |
| False supernode | A calls X.f and X.g calls D. Both members belong to class X in file F. | Impact(D) = {X.g:1}. X and F summarize one affected member. No A, X.f or sibling expansion. Trace(A,D) absent before and after collapse. Impact(X.f) = {A:1}. Explicit member Impact(X) seeded with X.f and X.g returns A:1 via X.f only. |
| Fan-out cutoff | Calls A → B, A → C, B → D, C → D. Charge one examination per directed adjacency visited, stop after **one**. | Local out(A) discovers B only. Mark B distance 1 provisional under the incomplete-layer rule. Frontier contains remaining A → C and unexpanded B. Trace(A,D) has no witness yet, capped, never “unreachable”. |
| Incomplete shortest search | Same diamond without cycles. Stop after **three** examinations in order A-B, A-C, B-D. | Trace(A,D) shows A-B-D, length 2, shortest unproven, unfinished C → D. At four examinations certify distance 2 in this snapshot and both witnesses. If only one predecessor is retained, show A-B-D, distance 2 proven after four, alternatives capped. |
| Provider gap | Same fully searched diamond, but D's incoming provider query is unanswered and another file is unexplored. | Still show both two-hop witnesses **in the snapshot** and both gaps beside the result. Impact and Global expose the unanswered query and unexplored file even with positive counts. |
| Depth limit | A calls B, B calls C. Limit depth to one. | Impact(C) shows B:1 and B's unexpanded reverse frontier. Trace(A,C) says no witness within one hop. At depth two it returns A-B-C. |

Also assert U stubs never join two unrelated inputs. Use identical paths and symbol spellings in two profiles, two roots, two header translation units with internal linkage, overloads and two Python bindings. Expect distinct semantic keys and zero implicit cross-context traversals. For two duplicate reports at one site and two different sites for the same edge, expect two unique sites. Remove one duplicate origin and keep the other. Revoke its final proof and remove just that site from default counts.

## Coverage and provider controls

- Positive validation control for each enabled C, C++ and Python provider. Use a single file with only two functions, no imports, macros or overloads. In C/C++ use `int leaf(void) { return 1; }` then `int wrap(void) { return leaf(); }`. In Python use `def leaf(): return 1` then `def wrap(): return leaf()`. Require exactly one validated reference from wrap to leaf at the second line's leaf token, no reverse dependency and no declaration site. If direct-call validation is enabled, require exactly one validated invocation there too. Otherwise require one possible call and zero validated invocations. Pin the configuration and check the effective inputs. Inability to support the positive reference control blocks provider admission for review.
- Replay missing capability, missing ready session, timeout, valid empty array, invalid payload, cancelled request, stale proof, eviction and a truncated positive response separately. Expect unsupported, unavailable, unanswered, answered-empty, unanswered, cancelled, stale, evicted and answered+capped respectively. A valid method-specific null may be empty. A rejected or unvalidated hit remains a reported hit with zero eligible sites.
- For [probe A](M8_PROBES.md#a-two-sites-an-overload-and-an-unopened-caller), require two distinct wrap report sites, one after the unsaved edit, no false double-overload target and no invocation at import tokens. For [probe B](M8_PROBES.md#b-can-one-seed-discover-a-workspace), expect the four numbered hops as reports in the positive configuration and no validated call for capture or ptr. Assert no node6 discovery from node0. Require explicit index-off gaps and a passing index-on control. Never count a possible call as validated recall.
- For continuation, round-trip a provider item containing a Unicode name, URI, range, selectionRange, kind, tags, detail, an unknown extension field and nested opaque data with arrays, booleans, numbers, strings and null. Assert structural JSON equivalence including types on the next request. Mutate or release the original response after dispatch. Expect no corruption, no continuation after retirement and no truncated substitute when over budget.

## Isolation gate

**Required before enabling any semantic Spiderweb path, including Local.** Use the existing FPC client, session, editor and live UI pump in a disposable test harness. Exercise proposed requests only behind the test gate. A parser microbenchmark, direct stdio probe or graph-only worker test cannot pass this gate. Compare an unmodified M7 control, candidate with graph off and candidate under pressure on the same host. Record versions, limits, payload sizes, peak usage, raw timing samples, failures and exact log paths.

### Workloads

1. Use deterministic peer barriers before request write, during a fragmented frame, after parse, in the inbox, during dispatch and after cancellation. Mix one large valid response (256 KiB, 2 MiB, 8 MiB and the proposed supported maximum), many short items, very long strings, nested objects, UTF-8 boundaries and bursts of 64 × 64 KiB diagnostics/replies with deliberately delayed UI delivery. Include 20 cancelled late responses, a slow-reading peer and the largest existing valid foreground sync. Test a valid reply beyond the graph retention cap. Test malformed headers, overflow, oversized raw frames and depth limits separately. No limit may silently remove support for previously valid editor traffic.
2. While graph work is admitted, issue real foreground completion, definition navigation, and rename to a verified preview then cancel, one foreground action at a time. Use a disposable two-file project and assert the exact completion, destination and edit list. Also exercise immediate edits, hover dismissal, code actions, navigation history and a second root. Trigger a foreground request after the graph write has started, even if the scheduler would normally pause. Include peer work delayed behind a graph query. Record server wait, time to write, queue delay, parse, UI conversion/destruction, popup/jump/preview and total latency separately. Do not subtract waiting time from the pass metric.
3. Test dirty anchor, dirty unrelated buffer, unsaved header, failed snapshot read, lcNone, full and incremental change modes, version reset on reopen and a switch to another root mid-request. Verify exact ordered didOpen/change/save/close versions and no duplicate events against graph-off control. No graph start during failed sync, no save side effect. Repeat the unchanged-caller test.
4. Inject cancellation before dispatch, ID zero, error result, source stale, workspace-only stale, duplicate response, EOF during a reentrant callback, session retirement, crash/restart with reused numeric IDs and tab close during queued delivery. Assert one graph terminal outcome per ticket, zero use after release, no stale publish and zero old continuations. Exercise teardown under a blocked writer.
5. Assert foreground traces against the M7 control. Current success delivers OnFinished before typed success, current protocol error finishes before method-specific error handling, changed source yields loStale with no typed result. At session level a workspace-only change during rename gives loStale then a rejected rename callback. At editor level a same-session edit can cancel pending rename earlier. Test these separately. Characterize code-action delivery against source without assuming loStale universally blocks dispatch. Check synchronous cancellation, refused ID zero without OnFinished, and no stale cleanup clearing a new slot.
6. Repeat valid pressure and foreground actions against both pinned services in the test harness with representative C, C++ and Python projects, index off and supported index on. Use generated hubs and repeated sites to amplify responses. Preserve the ordinary tool and trust settings. Use the peer for artificial framing and failure cases. Missing required runs leave the gate closed.

### Pass or stop

- **Correctness** · No lost, duplicated, misrouted or reordered foreground outcomes relative to the control. Zero obsolete graph commits, unintended edits, crashes, leaks or graph-induced service restarts on valid workloads. Invalid frames must fail safely with bounded cleanup and explicit outcomes. Prove the high-water limits in [section 8](M8_ARCHITECTURE.md#8-scheduling-invalidation-and-safety), including memory held after cancellation and full UI destruction. No unbounded growth across 20 pressure/drain cycles.
- **Responsiveness** · After warm-up collect at least 100 matched attempts per foreground operation per pressure scenario and control. Compare p95 to **both** controls. Proposed maximum increase per operation is the greater of 20 ms and 10% of the control p95, with zero new timeouts. Require typing p95 increase ≤2 ms, graph UI slices ≤8 ms, no attributable UI stall over 50 ms, and the section 9 active memory and cancellation budgets. Record maxima and all failures. Do not pool operations, servers or scenarios, omit timeouts or count a run with no actual graph pressure.
- **Decision** · Publish traces and before/after high-water measurements. Failure on any required valid case, an unaccounted queue, or inability to protect callbacks closes the gate. Stop for architecture review. Keep M8.2 available without semantic activity. A local-only bypass, larger timeout, forced server restart or reduced regression coverage is unacceptable.

## M8.2 approved clarifications · 2026-12-22

The [operator decisions](M8_ARCHITECTURE.md#m82-operator-decisions--2026-12-22) change how M8.2 is judged. The requirements above keep their original wording.

- **Native control creation** · Assert at most 40 ms for the opening command and for each of the six reveal dispatches, at most 8 ms for each graph UI tick, and at most 50 ms for any unanswered interval. `EditorTests --spider-paint` checks all three. `--spider-latency` logs them for repeated openings beside a witness process.
- **First useful presentation** · With native messages, select, inspect, zoom and pan the first painted structure while no Source/Spiderweb selector, toolbar, grouping, search or result control has a window. `--spider-host` checks this.
- **Full-interface readiness** · Every control exists and has painted within 300 ms p95 of the command, at every fixture size. Approved 2026-12-23, in addition to first useful paint. `--spider-paint` checks both.
- **Sampler cadence** · Only the five failures named in the decision are excepted. Any other interval over 20 ms fails. The no-tab control gets the same scripted steps as the graph run, with a theme switch in place of each graph command. `-ControlWork Idle` repeats the earlier idle control. `-KeepAwake` keeps processors out of idle states and is stated in the log. The operator accepted such runs for M8.2 on 2026-12-23. Runs under ordinary conditions did not pass, and later milestones need their own decision.
- **One slow opening** · Accepted for M8.2 only: one step of 44.9 ms and one graph tick of 9.4 ms, in one of 660 openings. The assertions keep their limits of 40 and 8 ms.
- **Typing** · Compare against a no-tab control in the same text-input state. Run `measure-spider-typing.ps1` with `-Ime off` for the matched comparison and `-Ime count` for ordinary conditions. The `closed` mode has the control's window layout.
- **View switching** · Judge what is on top, not what counts as visible. Run `test-ide-views.ps1` on the built IDE. It uses a hidden desktop and real window messages, and also covers terminal typing, file activation, accessibility events and dark colours.

## M8.3a approved clarifications · 2026-12-24

The [operator decisions](M8_ARCHITECTURE.md#m83a-operator-decisions--2026-12-24) keep the isolation gate and all its limits as written above.

- **Candidate search** · Assert that a text match alone adds no node relationship, edge or validated evidence, that the search is bounded and can be cancelled, and that nothing semantic is persisted from it.
- **Completeness** · A result that was cut off, or a direction that was never asked for, must say so. A silent gap fails.
- **Processes** · Assert at most one server process per session. No server clones.

## Native host and release controls

Start with two named dirty editors and an untitled buffer. With Spiderweb focused, exercise Save All with successful save, cancelled filename prompt and failed save in separate runs. Verify editor identity, page count/order, exact saved bytes and dirty flags against the unchanged control. Cancel project close and IDE exit. Require unchanged ownership and no premature graph teardown. Close the graph with no editors and with multiple editors. Check restored focus, source Back/Forward, graph history independence, Ctrl+Tab, search results, Git refresh count, terminal keys and source jumps to already-open and closed files from both debuggers. No graph-only switch may steal focus from a terminal or create a source jump.

Apply the [full verification and regression strategy](M8_ARCHITECTURE.md#10-verification-and-regression-strategy) with the graph unused and under representative load. Include hierarchical and organic layouts, keyboard and pointer controls, filtering, aggregation, semantic zoom, DPI and both themes. Record physical input skips separately.
