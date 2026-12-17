# M8 · Spiderweb · Draft implementation prompt

**Review state** · This is a proposal for the next session. M8.0 permits documentation and isolated probes only. Begin implementation only after independent architecture review, resolution of scope decisions and explicit user authorization. Review and approval are still pending.

## Assignment after approval

Build Spiderweb as a native editor-area workspace in Lapis++ on `m8-wip`. Use the approved revision of [M8_ARCHITECTURE](M8_ARCHITECTURE.md) and convert the [M8.0 probes](M8_PROBES.md) into deterministic and live assertions. Record the approved phases and any amendments before editing code. Work in phase order. Keep `lazarus-migration` stable.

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

## Execution order

Use the [phase acceptance table](M8_ARCHITECTURE.md#12-provisional-implementation-sequence) as the definition of done. Phase numbers are provisional until approval. Limit work to the authorized phases.

- **M8.1** · Start with pure Pascal identity, evidence, snapshot and query tests. Keep protocol and UI types out. Demonstrate exact graph tuples and negative cases before integrating providers.
- **M8.2** · Prove a safe editor-area host, structural Global and incremental directional view. Test tab assumptions and idle cost first. No page pretending to be a source editor.
- **M8.3** · Extend FPC session capabilities and typed reply routing without taking the editor request slot. Prove cancellation, raw backlog behavior, lifecycle, stale rejection and all three language fixtures before widening traffic.
- **M8.4** · Integrate Local, shared Global enrichment, Impact, Trace, selection, inspector, history, pinning, navigation and accessible entry points. Demonstrate the four workflows end to end. Report the proposed first usable slice for review.
- **M8.5–M8.6** · Expand discovery and relationship coverage where validated. Finish organic layout, grouping, keyboard navigation, semantic zoom, culling, stable updates, DPI/themes and benchmark gates. Keep a ledger of deferred capabilities and reasons.
- **M8.7** · Stabilize and verify the full product. Record independent review findings and remaining release decisions. No automatic promotion.

## Non-negotiable integration checks

Use existing language sessions and respect the user's clangd background-index setting. Keep Pyright optional with openFilesOnly and established per-root interpreter selection. No mass document opening, private shard parsing, empty-query census or eager per-symbol reference sweep. Show useful structure with servers unavailable. Do not run project code, build commands or server commands for graph discovery. No external UI, new mandatory runtime, network service or project-file persistence.

Reproduce the address-taking counterexample before marking C/C++ calls confirmed. Test the disconnected component, overloads, duplicate sites, changed unsaved call, unopened callers, mixed roots and stale continuation after restart. Require exact file, line and character evidence. Trace and impact operate on real edges before grouping. Failed, partial and unsupported results must stay distinguishable from answered-empty queries.

## Evidence and handoff

For each approved phase, report changes, build and test commands, exact results, observed limitations, benchmark deltas where relevant and logs outside version control. Keep commits scoped and reviewable. Run from this checkout with Windows PowerShell 5.1 and the pinned tools. Focused starting commands are below.

```powershell
powershell.exe -NoProfile -File scripts\build-lazarus.ps1 -Target Core -Toolchains
powershell.exe -NoProfile -File scripts\build-lazarus.ps1 -Target IDE
powershell.exe -NoProfile -File scripts\build-lazarus.ps1 -Target EditorTests -Toolchains
```

Check each exit code and assertions before proceeding. Add focused graph suites to the release runner with required success markers. Follow sections 9–10 of the architecture for paired measurements and full development and portable matrices with Python and vcpkg. Preserve M0–M7 checks, distinguish skipped physical input from fallback tests and do not claim untested platforms. Rebuild clean portable artifacts, verify SHA-256, notices, optional-kit separation and portability. Update help, roadmap and handoff. Push only authorized work to `m8-wip` and stop for independent implementation audit and explicit release approval.
