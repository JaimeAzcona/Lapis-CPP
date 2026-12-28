# M8.3a shared-server engineering evidence

## Verdict

**NO-GO for qualification.** The shared-server architecture remains selected and the production graph gate remains closed. The 20/40/60 ms limits are provisional engineering targets. The measured Pyright stress cases exceed the combined target against graph-off, and server-only contention cannot be identified from client wire timestamps. Natural overlap is insufficient for the existing requirement. No full campaign, release integration or M8.3b work was started.

## Work and evidence

The isolated probes now correlate connection generations and request lifetimes, including explicit withdrawal and rejected-queue outcomes. Stream markers distinguish graph-on, graph-off, warmups and setup. Diagnostics match URI and version, with a narrowly validated Windows file URI key. Visibility is recorded at the observed editor result or diagnostic paint. Missing, reused and conflicting identities remain unknown. The trace runs from connection creation, so requests already outstanding at an edit are included. Probe collection adds overhead and is disabled for the main latency comparisons. Production scheduling and server ownership remain unchanged by the probes.

The Pyright-only broker policy estimates observed wall duration separately for outlines, preparation, hierarchy directions and other methods. It adds a bounded, decaying cost-based quiet period after activity. Existing debt, diagnostic fences, timeouts and cancellation restrictions remain in force. This policy can reduce admission after input. It cannot preempt work already accepted by the server. It has no demonstrated guarantee of meeting the latency targets.

The exploratory comparison used three serialized rounds with alternating M7/candidate order and graph-on/off controls within candidate runs. The fixtures contain generated cross-file projects with indexed and unindexed clangd lanes and Pyright. These are representative workload shapes, not independently sampled real projects. The incoming and reference stress schedules deliberately expose foreground contention. Ordinary stream editing uses the product broker schedule. All 42 receipts completed. Post-warmup tables below include every recorded attempt, including non-overlap attempts. Candidate counts can exceed M7 counts because the harness seeks overlap quotas. Percentiles are pooled descriptive nearest-rank values in milliseconds, and differences are between percentiles. They do not isolate server execution. Complete attempts, warmups, failures and graph outcomes remain in the local CSV, log and receipt files.

The prior-policy Pyright comparison used three additional serialized rounds on the preserved prior binary. For incoming stress, completion, definition and rename on p95 were 162.53, 122.97 and 159.61 ms, versus 166.89, 89.82 and 120.89 ms for the new policy. Different runs and overlap populations prevent a causal claim about improvement. The earlier single-pair observations of 24.02, 33.63 and 95.50 ms remain historical adverse evidence.

## Foreground results


| Lane | Graph workload | Operation | M7 p95 (n) | Off p95 (n) | On p95 (n) | On − M7 | On − off |
| --- | --- | --- | ---: | ---: | ---: | ---: | ---: |
| live-c-1 | edit-incoming | completion | 25.5 (36) | 25.1 (39) | 40.4 (39) | +14.9 | +15.3 |
| live-c-1 | edit-incoming | definition | 27.3 (36) | 20.8 (39) | 39.8 (39) | +12.5 | +19.0 |
| live-c-1 | edit-incoming | rename | 93.8 (36) | 67.8 (37) | 72.2 (37) | -21.6 | +4.4 |
| live-c-1 | edit-references | completion | 18.1 (36) | 24.3 (41) | 42.9 (41) | +24.8 | +18.6 |
| live-c-1 | edit-references | definition | 17.7 (36) | 23.1 (44) | 49.7 (44) | +32.0 | +26.6 |
| live-c-1 | edit-references | rename | 89.7 (36) | 62.2 (38) | 97.6 (38) | +8.0 | +35.4 |
| live-c-1 | incoming | completion | 23.2 (36) | 15.7 (48) | 33.2 (48) | +10.0 | +17.5 |
| live-c-1 | incoming | definition | 62.6 (36) | 18.2 (64) | 33.3 (64) | -29.3 | +15.1 |
| live-c-1 | incoming | rename | 82.1 (36) | 48.8 (53) | 69.5 (53) | -12.6 | +20.7 |
| live-c-1 | references | completion | 23.3 (36) | 17.6 (54) | 35.9 (54) | +12.6 | +18.2 |
| live-c-1 | references | definition | 64.0 (36) | 51.5 (39) | 76.3 (39) | +12.3 | +24.7 |
| live-c-1 | references | rename | 95.3 (36) | 47.9 (38) | 111.4 (38) | +16.1 | +63.5 |
| live-cpp-0 | edit-incoming | completion | 25.5 (36) | 21.4 (40) | 32.5 (40) | +7.0 | +11.1 |
| live-cpp-0 | edit-incoming | definition | 21.8 (36) | 30.0 (55) | 21.2 (55) | -0.5 | -8.8 |
| live-cpp-0 | edit-incoming | rename | 83.9 (36) | 66.5 (45) | 66.3 (45) | -17.6 | -0.3 |
| live-cpp-0 | incoming | completion | 23.6 (36) | 22.3 (47) | 27.7 (47) | +4.1 | +5.4 |
| live-cpp-0 | incoming | definition | 71.9 (36) | 25.8 (40) | 20.0 (40) | -51.9 | -5.7 |
| live-cpp-0 | incoming | rename | 87.4 (36) | 50.6 (40) | 54.0 (40) | -33.4 | +3.4 |
| live-cpp-1 | edit-incoming | completion | 23.3 (36) | 27.1 (37) | 55.7 (37) | +32.4 | +28.6 |
| live-cpp-1 | edit-incoming | definition | 28.8 (36) | 21.3 (37) | 37.7 (37) | +9.0 | +16.4 |
| live-cpp-1 | edit-incoming | rename | 92.1 (36) | 59.3 (37) | 79.0 (37) | -13.1 | +19.7 |
| live-cpp-1 | edit-references | completion | 24.8 (36) | 21.0 (48) | 37.3 (48) | +12.5 | +16.4 |
| live-cpp-1 | edit-references | definition | 26.2 (36) | 24.5 (59) | 53.2 (59) | +27.0 | +28.7 |
| live-cpp-1 | edit-references | rename | 90.4 (36) | 61.8 (39) | 88.4 (39) | -2.0 | +26.7 |
| live-cpp-1 | incoming | completion | 24.3 (36) | 20.6 (43) | 43.7 (43) | +19.4 | +23.1 |
| live-cpp-1 | incoming | definition | 68.7 (36) | 18.8 (48) | 38.8 (48) | -29.9 | +20.0 |
| live-cpp-1 | incoming | rename | 85.0 (36) | 46.5 (42) | 79.2 (42) | -5.7 | +32.7 |
| live-cpp-1 | references | completion | 19.7 (36) | 19.8 (63) | 32.3 (63) | +12.5 | +12.4 |
| live-cpp-1 | references | definition | 70.1 (36) | 17.6 (41) | 72.3 (41) | +2.3 | +54.7 |
| live-cpp-1 | references | rename | 96.8 (36) | 49.2 (38) | 106.5 (38) | +9.7 | +57.4 |
| live-py-0 | edit-incoming | completion | 20.1 (90) | 19.2 (109) | 128.5 (109) | +108.4 | +109.3 |
| live-py-0 | edit-incoming | definition | 30.9 (90) | 32.1 (109) | 138.4 (109) | +107.5 | +106.3 |
| live-py-0 | edit-incoming | rename | 94.1 (90) | 58.9 (99) | 208.5 (99) | +114.5 | +149.7 |
| live-py-0 | incoming | completion | 30.7 (90) | 35.9 (121) | 166.9 (121) | +136.2 | +131.0 |
| live-py-0 | incoming | definition | 57.9 (90) | 24.3 (116) | 89.8 (116) | +31.9 | +65.5 |
| live-py-0 | incoming | rename | 88.4 (90) | 45.7 (106) | 120.9 (106) | +32.5 | +75.2 |

## Natural diagnostic overlap

The clean labelled samples used three sessions per lane and nine post-warmup graph-on edits per session. Graph-off controls and setup are excluded from the graph-on denominator and retained in the traces.

| Lane | Edits | Pre-existing wire | Post-edit write | No observed overlap | Unknown |
| --- | ---: | ---: | ---: | ---: | ---: |
| Pyright | 27 | 0 | 0 | 27 | 0 |
| clangd C++ unindexed | 27 | 0 | 2 | 25 | 0 |
| clangd C++ indexed | 27 | 0 | 1 | 25 | 1 |

The observed graph-on frequency is 3/81, with one unknown attempt. The corresponding graph-off controls had 81/81 no observed overlap. These repeated sessions share generated fixtures and cannot establish independent project-level confidence bounds. Wire work is not proof of server execution. The first labelled Pyright run overlapped a focused test build and is preserved separately. A clean repeat supplies the Pyright row above. Earlier unlabelled traces remain preserved and are not included.

## Verification and limitations

- Both isolated benches compiled. The final native lifecycle fixture passed and the analyzer passed 18 tests. Focused broker cost and fence tests passed 19 and 82 checks. The corrected pause fixture passed 93 candidate checks and 135 baseline checks. Earlier failed builds and pause runs remain preserved.
- The pause fixture now distinguishes the 470 ms adaptive rest from the simulated diagnostic quiet period and checks the existing stalled-debt suspension contract. This correction affects the test fixture only.
- The pinned clangd, Node and Pyright entry-point hashes match the qualification proposal. No additional production server or Pyright cancellation was introduced.
- The full integrated preparation and short trial were not started. The responsiveness and overlap evidence remains inconclusive or adverse, and the alternative acceptance method has not been approved. The existing full qualification contract remains in force.

Independent review covered the broker cost policy, trace identity and noninterference, and the qualification methodology. Review identified the URI spelling mismatch, unlabelled stream populations and locally withdrawn requests. The probe and analyzer were corrected and regression-tested. The trace reader still has observer overhead and incomplete wire intervals remain unknown.

## Evidence locations

Local ignored output under the named worktree retains the raw evidence. The main comparisons are in `third_party/out/m83-shared-experiments-c43ddc0c51f748e4860c0a510a68ddea`. Prior policy results are in `third_party/out/m83-shared-prior-d3b768a11234450d87df039839643520`. Labelled traces are in `third_party/out/m83-labelled-unsent-97d152f836634c5291e8f5895b8d20a8`, with the clean Pyright repeat in `third_party/out/m83-labelled-py-clean-72418b5fbcde49c4ab32a3e15782f445`. The first labelled trace set is in `third_party/out/m83-labelled-natural-9e3fa4575fbd41e5bcafa508298a61a5`. Focused test logs are in `third_party/out/m83-pause-candidate-c08c7fc08774477f9eb1014f5748ad59`, `third_party/out/m83-pause-baseline-e30d41eb177a42bb8fe94f704ba81365` and `third_party/out/m83-life-final-check-c1c3c230269e4f35b40fafd61f7acf0b`.

## Operator decisions

Review the [qualification matrix](M8_3A_QUALIFICATION_MATRIX.md), including the fixed-block alternative and its precision assumptions. Approval is required before replacing the 100-overlap rule or treating any proposed target as a final gate. The existing contract cannot pass with unknown server attribution. Decide whether to authorize a documented server-side attribution study and the proposed independent-project sampling plan, or retain the current inconclusive gate while further admission work is investigated. No decision authorizes production activation or a full campaign by itself.

After approval and resolution of the adverse latency cases, commit the frozen candidate, run fresh preparation against pinned hashes, then the short trial. Inspect nested results and bind the evidence to the final commit. Full campaigns and M8.3b require separate authorization.
