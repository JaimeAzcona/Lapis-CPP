# M8.3a bounded precision pilot — 2026-12-28

## Scope and evidence

One generated fixture per language, 42 files (main, header/module, 40 units), 300 main callers and 1,000 additional callers. The C and C++ variants share the generator and are not independent projects. Indexed and unindexed C++ share the same workload. Each session uses one pinned server. The existing m83a-operator worktree and primary worktree ignored outputs retain earlier exploratory evidence. The pilot uses build `IsolationGate-a83a2026122800000000000000000009`, predating the session-owned snapshot admission change. No candidate qualification is claimed.

The local Projects directory contains Lapis copies/worktrees of the same project. `source/repos/Encryptor` is a local C++ solution without Git metadata and `PyCharmMiscProject` contains two 544-byte Python scripts, with no demonstrated representative workload or harness integration. They were not sampled. No representative independent-project frame was established. Between-project variability is unestimable. A population-wide claim cannot be supported by repeated generated sessions.

## Natural streams

Eight complete receipts, three arms per lane, 3 warmup pairs excluded and 12 measured edits per arm. Nearest-rank p95 diagnostic milliseconds, M7 / off / on.

| Lane | M7 | Off | On | On observed overlap | On graph starts |
| --- | ---: | ---: | ---: | ---: | ---: |
| Python | 794.81 | 765.47 | 765.03 | 0/12 | 29 |
| C++ indexed | 548.34 | 535.16 | 537.50 | 1/12 | 36 |
| C++ unindexed | 550.77 | 533.37 | 530.18 | 0/12 | 21 |
| C indexed | 535.52 | 530.55 | 526.38 | 0/12 | 6 |

These are single-session descriptive tails. Indexed and unindexed C++ overlap with build/test windows 02:45:01–02:45:44 and 02:45:53–02:46:02. Python and C natural sessions did not overlap those windows. All reported clean delivery flags were set in the 144 measured rows. An overlap flag alone does not establish absence of server activity in other rows. Client-controlled overhead and wire-attribution completeness require the updated harness; this pilot does not establish their acceptance bounds. Graph starts do not establish useful semantic coverage. Deferrals occurred, especially in C and C++.

## Explicit pressure

Four complete receipts. Two measured attempts per operation/scenario/arm after three warmups, so p95 is the maximum. Numbers below are on minus graph-off in ms, in completion / definition / rename / diagnostics order where available.

| Lane and scenario | Delta ms |
| --- | --- |
| Python incoming | +113.84 / +49.38 / +60.49 / +13.16 |
| Python edited incoming | +112.56 / +109.36 / +180.45 / unavailable |
| C++ indexed references | +2.21 / +58.25 / +60.65 / +1.72 |
| C++ indexed edited references | −5.21 / +53.78 / +48.11 / unavailable |

Python M7 at 02:47:49–02:48:18 overlapped the 02:47:38–02:48:11 test window. Preserve all runs. The Python edited-incoming completion and rename exceed provisional limits versus off. Indexed C++ values are also too sparse to establish a tail. Deliberate pressure is separate from natural acceptance. No failures were dropped. Each candidate process started one server, and graph late counts were zero in these explicit sessions.

## Design recommendation and limits

For broad project claims acquire independent projects with permission and integrate a project-aware runner first. Use project as the independent unit, not edits or sessions. Until then a scoped fixed-fixture study can characterize repeat-session behavior on this machine only. Randomize balanced M7/off/on order within each time block, record load and cluster all observations by session block. The pilot has one block per stratum and cannot estimate between-block variability or validate coverage/power. Do not present a sample-size calculation as empirically powered.

A provisional fixed 30 matched time blocks per lane, 20 natural edits per arm per block, is a planning ceiling for scoped review, subject to a separate precision simulation and operator approval. Four lanes imply 120 blocks, 360 sessions and 2,400 edits per arm. Bootstrap whole matched blocks with a fixed seed, 10,000 replicates and one-sided Bonferroni simultaneous upper bounds across frozen comparisons. A bootstrap from one block is invalid. Estimate needed size from new independent time blocks or a defensible external variance bound before claiming adequate power. Any unresolved precision makes the scoped design inconclusive. Preserve all attempted rows and failed deliveries. Report overlap, unknown and ambiguous attribution separately.

Natural candidate sessions took about 30–42 s for 15 paired edits including warmups. Explicit candidate sessions took about 42–54 s for two scenarios with two measured attempts each, plus setup. At 20 edits, a natural three-arm block is roughly 2–3 minutes, and the explicit component adds substantial time depending on operation set and workload. A 120-block natural-only campaign is approximately 4–6 hours, excluding setup, explicit runs, environmental waits and review. The full campaign duration requires a clean candidate timing trial and a frozen scenario set. No full campaign was started.

## Evidence and replay

Raw receipts, CSV and logs are in `.pilot-stage/run2` and `.pilot-stage/explicit` in the original checkout. The failed sandbox hidden-desktop attempt remains in `.pilot-stage/run1` with access-denied logs. `.pilot-stage/summarize.js` produces descriptive summaries using pinned Node. The benchmark was launched serially via `tests/lazarus/measure-isolation.ps1`, `-BuildName IsolationGate-a83a2026122800000000000000000009`, `-Live py|cpp|c`, `-Index` where applicable, `-Scenarios stream -Round 1 -Attempts 12 -Seconds 180`; `LAPIS_POLICY_NATURAL=1`. Explicit runs used `LAPIS_POLICY_FIXED_PRESSURE=1`, `-Scenarios incoming,edit-incoming` (Python) or `references,edit-references` (indexed C++), `-Attempts 2 -Seconds 240`. Paths to pinned Node, Pyright and clangd are recorded in receipts. These commands are exploratory and do not produce qualification verdicts.
