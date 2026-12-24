# M8.3a · Baton

M8.3a is the isolation gate. It proves that graph requests can share the editor's language-server connection without harming the editor. **It adds no user-visible feature, and the product sends no graph request until the gate has passed and been reviewed.**

## State · 2026-12-24 · independently reviewed: NO-GO, gate closed

The [independent review](M8_3A_INDEPENDENT_REVIEW.md) is complete. **The gate stays closed, no production graph requests, and M8.3b is not authorized.** Its recommendations are proposals. None is an approved decision until the operator records it.

| Part | Verdict |
|---|---|
| Shared transport | Accept with changes |
| Isolation evidence | Peer rows valid. Most passing live rows are not proof. All failed rows stand |
| Architecture | Not accepted as it stands. No alternative is qualified |
| Findings | P0: 0 · P1: 6 · P2: 29 · P3: 10 |

### What the next session must know

- **Pyright 1.1.414:** cancelling a references request before it starts breaks every later one until restart (I1).
- **Pyright `--cancellationReceive=file:`** removes all diagnostics in the pinned package (A2). Do not use it.
- **clangd** blocks editor replies while it writes a large reply (A1). Its references are cut at 1,000 without a sign (I8).
- **Harness:** "under pressure" did not mean that a reply was in progress (M1). Fix this before measuring again.

### Recommended direction, for experimental qualification only

Discovery in small units starting from the symbol in focus, clangd incoming calls only below a checked size, one server per language, and visible gaps. The conservative fallback serves only as an interim stop position.

### Waiting for the operator

1. Changes to the shared transport and repair of the harness (phases 1 and 2 of the [sequence](M8_3A_INDEPENDENT_REVIEW.md#8-remediation-sequence)).
2. Harness-only qualification of incremental discovery and size-checked clangd incoming calls.
3. Whether text search may choose which files to ask about.
4. Confirmation that server clones stay banned and Pyright's option is not used.
5. What to do about two editor problems that exist today: I1 and I8.
6. What Spiderweb must at least offer for hubs and for Python callers.

### Rules until then

- Record decisions in [the architecture](M8_ARCHITECTURE.md) and in the [contract](M8_CONTRACT_TESTS.md) only after the operator has made them.
- All performance requirements and all failed measurements stay. No timing exception is approved.
- After any transport change, run the [regressions](M8_3A_HANDOFF.md#regressions-on-900b7bb) and the matrix again.
- **Do not begin M8.3b**, create a broker in the product or merge into `lazarus-migration`.

### Commits

| What | Commit |
|---|---|
| Base | `2a4075a` |
| Implementation reviewed | `900b7bb`, range `2a4075a..900b7bb` |
| Results | `50d9697` |
| Review preparation, [M8_3A_REVIEW.md](M8_3A_REVIEW.md) | `e5024da` |
| Branch tip reviewed | `405421b` |
| M7 control | `789d3fd` |

The rest of this page is the original brief. It describes the state before M8.3a.

## Start here

- Continue on `m8-wip` in `C:\Users\jazco\.codex\worktrees\m8-wip\Lapis-CPP`. The M7 control is `789d3fd`, still the tip of `lazarus-migration`.
- Read the [isolation design](M8_ARCHITECTURE.md#mandatory-isolation-gate-before-m83-traffic), then the [gate itself](M8_CONTRACT_TESTS.md#isolation-gate). They are the requirements. This page only orients.
- The final M8.2 state is in the [handoff](M8_2_HANDOFF.md).

## Entry requirements

1. The operator starts M8.3a explicitly. M8.2 being complete does not start it.
2. Before any measurement, freeze the matrix of response sizes, fragmentation, concurrency and peer delays in milliseconds. Keep malformed frames and broken or stalled peers in separate fault tests.
3. Three conditions on one machine: unmodified M7, candidate with the graph off, candidate under pressure. Compare p95 with **both** controls, from at least 100 matched attempts per operation and scenario.
4. A failed required case, an unaccounted queue or a callback that cannot be protected closes the gate. Stop for architecture review. There is no exception for a single local request.

## What the shared path does today

The transport, session, document and queue units are byte-for-byte those of M7. M8.2 did not touch them. Checked again at `a9e3cab`:

| Place | Behaviour that the gate must bound |
|---|---|
| `Source/LspClient.pas`, reader thread | Copies the remaining buffer after each message and parses each whole JSON value. A valid header may announce any length |
| `fInbox` | One queued UI delivery per message, with no limit on count or bytes. A cancelled request's reply still occupies it |
| `Source/Lazarus/LspOutbox.pas` | First in, first out, with no byte limit. A queued graph frame can delay a foreground one |
| `Source/LspSession.pas`, `Finish` and `Current` | `OnFinished` arrives before the typed result. Rename and code actions treat a workspace-only change differently. Characterise both, do not change them |

A large valid reply holds up everything behind it on the same connection. Priority in the outgoing queue cannot fix that.

## What exists and can be reused

- **Graph core (M8.1):** `SpiderGraph.pas` and `SpiderWalk.pas` hold identities, evidence, proofs, coverage and bounded walks. They have no LCL or language-client imports. Keep it that way.
- **Structural pane (M8.2):** `SpiderStructure`, `SpiderWorker`, `SpiderGeometry`, `LclSpiderweb`, `LclSpiderHost`. One worker, immutable scenes, epochs that reject stale work, a shared 96 MiB reservation.
- **Fake server:** `LspTestPeer.pas`, started with `--rpc-peer`. It can hold replies, answer cancelled requests and log every method through `LAPIS_PEER_LOG`. It still needs barriers, fragmentation, large replies and slow reading.
- **Traffic comparison:** `TestSpiderPythonPeer` in `EditorTests.lpr` compares ordered language-server traffic with and without the graph.
- **Harnesses in `tests/lazarus`:** `measure-spider-typing.ps1`, `measure-spider-memory.ps1`, `measure-spider-unused.ps1`, `test-ide-views.ps1`, `test-spider-listener.ps1`, `watch-spider-tests.ps1`.

## Constraints that carry over

- Existing callbacks, their order and their ownership stay as they are. Graph requests get their own receiver, route and cancellation, and never use the foreground `FBusy`, rename state or popups.
- Any change to shared transport needs an independent review.
- Limits: graph UI tick 8 ms, one-time creation of native controls 40 ms, no wait over 50 ms, sampler gap 20 ms, typing p95 at most 2 ms slower, full readiness 300 ms p95. **The M8.2 exceptions do not carry over.** Expect the 20 ms cadence to fail at times under ordinary conditions, and get a decision before relying on kept-awake runs again.
- Run anything that opens windows through `HiddenDesktop.cs`. Ask the operator before using their screen or keyboard. To test what is visible, check which window is on top. A covered window still counts as visible.

## Deferred work

| Item | When |
|---|---|
| Binding competition, P2 from M8.1 | Before M8.3b |
| Clicking an empty part of the graph should clear the selection | Later Spiderweb polish, M8.6 at the latest |
| Organic layout, semantic zoom, visual polish | M8.6 |
| AltGr in the terminal, 200% scaling, physical-input checks skipped by the suites | When the hardware or desktop allows, M8.7 at the latest |
| Cause of the ordinary-condition cadence gaps and of the one slow opening | Open. Investigate only if they recur or block a gate |
