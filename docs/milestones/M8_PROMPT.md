# M8 · Spiderweb · Revised draft implementation prompt

**Review state** · M8.0.R is documentation-only. The progressive design is approved in principle. The follow-up review authorizes M8.1 only.

## Assignment after approval

Build Spiderweb as a native editor-area workspace in Lapis++ on `m8-wip`. Use the approved revision of [M8_ARCHITECTURE](M8_ARCHITECTURE.md) and convert the [M8.0 probes](M8_PROBES.md) into deterministic and live assertions. Treat [M8_CONTRACT_TESTS](M8_CONTRACT_TESTS.md) as mandatory acceptance criteria. Record the approved phases and any amendments before editing code. Work in phase order. Keep `lazarus-migration` stable.

Deliver four connected workflows using one graph.

1. **Visualize** the known workspace from project and package groups through member symbols. Show semantic evidence as it is discovered, with counts and gaps.
2. **Explore** from a selected file or symbol. Expand incoming and outgoing independently, filter by kind, inspect evidence and navigate back to the source.
3. **Trace** a bounded directional route between endpoints. Explain every step, cycles and failed searches within the scope actually explored.
4. **Analyze impact** by following reverse dependencies. Separate direct and transitive results, opt-in inference and incomplete coverage. Make no runtime or breakage guarantees.

## Before the first implementation commit

- Verify worktree list, branch, remote tips, clean status and ancestry from `789d3fd42bfc70ac84bda1b60e3cabbe1b90f649`. Preserve unrelated working changes and separate outputs. Read [migration](../LAZARUS_MIGRATION.md), [handoff](../LSP_HANDOFF.md), [build](../BUILDING.md) and the actual Lazarus code. Recheck approval against current HEAD.
- Stage the pinned Win64 FPC/Lazarus SDK and test assets locally in this checkout. Verify tool and kit versions, hashes, paths and configuration. Use independent build and portable paths. Do not overwrite the approved M7 staging tree or commit ignored assets.
- Capture a fresh comparable M7 control for startup, idle, 2 MiB editing, Python/mixed, foreground LSP and toolchain regressions. Record pre-existing failures and exact logs. No weakened checks. Use disposable offline fixtures, isolated configuration and explicit interpreter and kit paths.
- Resolve any review amendments to coverage, confidence, native hosting and transport limits. Stop for a decision before introducing dependencies, a custom parser, a new indexer, persistent source caches or a change to existing trust boundaries.

## Mandatory execution gates

M8.1 approved at f6c52954cdf228afb8904bf315b7216682434cf9. The [phase-specific acceptance rules](M8_CONTRACT_TESTS.md#phase-specific-acceptance) govern all fixtures. Use supplied proofs only in M8.1. Stop after M8.1 for independent implementation review.

Use the [phase acceptance table](M8_ARCHITECTURE.md#12-provisional-implementation-sequence). Complete only authorized phases in order. Report a failing gate with reproducible evidence.

1. **M8.1 · Pure core.** Implement scoped identities, per-origin evidence and proofs, snapshot replacement and deterministic walks in Pascal without LCL or language-server traffic. Pass all [binding](M8_CONTRACT_TESTS.md#binding-invalidation) and [traversal fixtures](M8_CONTRACT_TESTS.md#traversal-fixtures), including negative assertions and shuffled inputs.
2. **M8.2 · Structural only.** Prototype the least invasive sibling tab host, preserve editor-only page invariants and pass focus, dirty close, Save All, source history and both debuggers' navigation controls. Provide a useful hierarchical inventory and file navigation. Assert zero Spiderweb semantic queries, ingestion, initialization changes or hidden bindings. Existing IDE language services must continue normally.
3. **M8.3a · Mandatory pre-enable gate.** Keep every product semantic path disabled, including a single Local request. In a test-only integration harness exercise [the shared path and stress requirements](M8_CONTRACT_TESTS.md#isolation-gate). Measure single replies, cumulative backlog, cancellation debt, parsing, inbox, writer, UI dispatch and cleanup. Prove foreground completion, navigation and rename responsiveness, callback order, dirty synchronization, request lifetime and restart isolation. Review any shared transport changes independently. **Stop for architectural review if isolation is unproven.** No local exception or weaker regression thresholds.
4. **M8.3b · Narrow providers.** Only after documented gate passage, add bounded outline, point definition/declaration, reference and possible-call support in existing sessions. Require positive validation controls for each enabled provider, opaque continuation round trips and negative address-taking controls. Keep unsupported and unverified relationships explicit.
5. **M8.4 · Four-pillar review.** Demonstrate shared Global, Local, Impact and Trace Path on real evidence. Include independent depth controls, site inspection, history, pinning, search, filters, entry points, keyboard use and navigation. Show explored scope and remaining frontier even on successful results. Complete an independent review of accuracy and usability.
6. **M8.5–M8.6 · Discovery and interaction.** Requalify each traffic expansion. Add fair bounded group sampling, supported file and type relations, organic force-directed layout alongside hierarchical, semantic zoom, fit, hover, drag, selection, aggregation, accessible controls and native visual polish. Require both themes, DPI checks and stable layout under shuffled inputs. Defer advanced optimization or persistent layout history only with recorded rationale.
7. **M8.7 · Release review.** Repeat all M0–M7 development and portable scenarios and new graph suites. Document exact evidence, independent review and remaining decisions. No automatic promotion.

## Graph invariants

Follow the [graph contract](M8_ARCHITECTURE.md#4-graph-contract) and [traversal matrix](M8_ARCHITECTURE.md#traversal-compatibility-matrix).

- Track relationship evidence, per-input freshness, configuration applicability and coverage independently for each origin. Require a coherent independent validation witness for default Impact and Trace. A new request, matching range or current generation cannot restore a stale binding or certify index freshness. Revoke proofs and aliases on dependency changes, including across roots. Preserve ambiguous declarations, overloads, binding sites and effective translation-unit contexts separately.
- Preserve **complete** provider-owned hierarchy items and unknown fields. Drop unusable continuations as units. A hierarchy report is a possible call. Address-taking, callable values and argument-only uses cannot be promoted to invocations. Validate references independently.
- Preserve ownerless file → symbol uses as boundary evidence. Keep file dependencies, structural membership, projections and semantic walks separate. No include-to-member inference or sibling expansion. Use stable semantic ordering throughout. Preserve validated routes alongside shorter candidates. Present either-direction Trace as connection discovery. Scope shortest and negative claims to the explored snapshot and bounds. Mark incomplete searches and every visible frontier with the correct coverage reason.
- Preserve the user's index setting and optional per-root Pyright configuration. No mass opening, private shard parsing, empty search census or eager per-symbol sweep. Preserve server ownership and trust boundaries. No project execution, auto-installation, server commands, external UI, mandatory dependency, network service or source-cache persistence.

## Evidence and handoff

For each approved phase, report changes, build and test commands, exact results, observed limitations, benchmark deltas where relevant and logs outside version control. Keep commits scoped and reviewable. Run from this checkout with Windows PowerShell 5.1 and the pinned tools. Focused starting commands are below.

```powershell
powershell.exe -NoProfile -File scripts\build-lazarus.ps1 -Target Core -Toolchains
powershell.exe -NoProfile -File scripts\build-lazarus.ps1 -Target IDE
powershell.exe -NoProfile -File scripts\build-lazarus.ps1 -Target EditorTests -Toolchains
```

Check each exit code and assertions before proceeding. Add focused graph suites to the release runner with required success markers. Require first useful paint, separate precision and recall for reports and validated facts, peak memory including transient transport allocations, and independent latency checks. Follow sections 9–10 of the architecture for paired measurements and full development and portable matrices with Python and vcpkg. Preserve M0–M7 checks, distinguish skipped physical input from fallback tests and do not claim untested platforms. Rebuild clean portable artifacts, verify SHA-256, notices, optional-kit separation and portability. Update help, roadmap and handoff. Push only authorized work to `m8-wip` and stop for independent implementation audit and explicit release approval.
