# M8.3a isolation decision

The operator subsequently selected the shared-server direction. See
[the revised proposal](M8_3A_SHARED_SERVER_PROPOSAL.md) for the current engineering
scope and pending numerical approval. The historical decision and failures below
remain part of the evidence.

The gate remains closed. No architectural policy change is approved by this proposal.

## Evidence

The recorded delay40 peer scenario in [results](M8_3A_RESULTS.md) has 120 attempts per operation. Candidate p95 increases were 43.3 ms for completion, 41.0 ms for definition and 36.1 ms for rename against a 20 ms limit. The peer deliberately holds an accepted graph request for 40 ms. The shared connection cannot make a server that has already accepted non-interruptible work service a later foreground request first. Outgoing priority and admission controls can prevent unsent work from blocking foreground traffic. They cannot preempt work already executing.

The stream overlap predicate in IsolationPressure.pas requires a graph write after the edit and before the first diagnostic. Historical observations recorded 25 of 432 clangd attempts and 0 of 160 Pyright attempts. Neither establishes the required 100 genuine overlaps per arm. A test-only burst or delayed diagnostic cannot establish overlap under the product schedule. The broker's 400 ms rest and 3 s diagnostic window remain provisionally approved.

## Options for operator decision

1. Keep the current architecture and closed gate. Continue only if a supported server/configuration demonstrates the required bounds and real overlap under the unchanged contract.
2. Authorize investigation of a server-supported scheduling contract for eligible configurations. Require a documented foreground-priority or bounded-preemption guarantee, conformance tests against the actual server, and the existing end-to-end limits and overlap evidence. Unsupported configurations remain ineligible. This requires a policy and compatibility decision before implementation.
3. Consider separate server connections or processes only through an explicit policy change. Independent state entails additional indexing, memory, synchronization and lifecycle costs and conflicts with the current no-clones rule. No such process is authorized.

A client-side idle heuristic, queued-request priority or cancellation of an already running non-interruptible request provides no guarantee. Pyright file cancellation remains prohibited. Any approved design must retain the existing limits, real wire evidence, foreground ownership and independent review. No production graph traffic or full campaign is authorized.
