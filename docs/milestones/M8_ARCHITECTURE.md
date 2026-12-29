# M8.0.R · Spiderweb architecture and feasibility

**Review status** · The four pillars and progressive approach are approved in principle. Independent review approved the core phase with the clarifications in section 12. The [probe record](M8_PROBES.md) reports prior observations. The [acceptance fixtures](M8_CONTRACT_TESTS.md) and [execution prompt](M8_PROMPT.md) specify future work. Subsequent integration gates remain mandatory.

**Recommendation** · Make the entire known workspace browsable immediately. Put measured semantic relationships onto that map in small batches. Let a user start at a symbol, expand either direction, inspect the sites behind a connection, trace a route, then see which callers could be affected by a change. Keep the same nodes, pins and evidence when switching views.

**Feasibility boundary** · One seed reached four hops through unopened files on both pinned servers under favorable conditions. A disconnected pair stayed invisible to that traversal. Empty workspace search returned 300 results including library symbols on clangd and zero on Pyright. Neither tested interface supplies an exhaustive graph. Global means workspace-wide scope with **visible coverage**, even when semantic evidence is sparse. A requirement for exhaustive first-open semantics would change this decision and require a separate indexing study.

**Reading guide** · Sections 1–2 audit the baseline. Sections 3–12 define the proposed contract. Where an earlier probe demonstrated a capability, its admission to the product still depends on validation and isolation.

## M8.0.R review dispositions

Rechecked `003ea016c13568f457a6d4b5703af89f2e8f763d` against `789d3fd42bfc70ac84bda1b60e3cabbe1b90f649`. The only differences were the three M8.0 documents. The source references below apply to both commits.

| Finding | Disposition and evidence |
| --- | --- |
| P1.1 · Freshness | Accepted. The previous “current server-reported use” rule could promote stale bindings. [TLspReply.Current](../../Source/LspSession.pas#L285-L291) checks local revisions. [EditorTests](../../tests/lazarus/EditorTests.lpr#L1067-L1077) explicitly expects a source definition response to survive a different header edit. Section 4 now requires a separate binding witness. |
| P1.2 · Composition | Accepted. Section 6 replaces implicit group traversal with typed walks and exact counterexamples. Neither include membership nor display grouping is a symbol-use assertion. |
| P1.3 · Isolation | Accepted and widened to every semantic request. Section 8 documents actual reader, writer and callback costs. A post-parse record limit alone cannot protect them. This is a verified exposure to load, with no measured IDE slowdown claimed. |
| 1 · Provider scope | Accepted. [Probe B](M8_PROBES.md#b-can-one-seed-discover-a-workspace) showed address-taking in both clangd hierarchy directions. Start with outline, reference and possible-call evidence, with narrowly validated promotion only. |
| 2 · Opaque items | Retained and tightened. The probe reused entire items. The existing [symbol reader](../../Source/LspSession.pas#L853-L892) flattens data and cannot serve as continuation storage. |
| 3 · Identity | Accepted. [TLspDocuments.Key](../../Source/LspDocuments.pas#L83-L86) lowercases expanded paths. It is a lookup key, insufficient to prove file, linkage or binding equivalence. |
| 4 · Visible gaps | Accepted. Every result, including a successful path, carries scope, frontier and exclusions directly in the view. |
| 5 · Coverage states | Accepted. Section 4 separates query outcome, loss of evidence and traversal limits. |
| 6 · Host | Accepted. Direct [active page](../../Source/Lazarus/LclMain.pas#L1563-L1566) and [Save All](../../Source/Lazarus/LclMain.pas#L2569-L2572) casts require editor-only pages. Section 7 makes the sibling-host prototype the first test. |
| 7 · Ordering | Accepted. Semantic keys replace allocation or response order in walks, layout and truncation. |
| 8 · Measurement | Accepted. Section 9 separates fixture accuracy from latency and accounts for transient shared memory. |
| 9 · Regression | Retained. Section 10 and M8.7 preserve both M0–M7 release matrices and live evidence requirements. |

The required views remain Global, Local and Impact with Trace Path. Hierarchical layout comes first. Organic layout, semantic zoom, interactive exploration and visual polish are required before release. Only implementation optimizations and cross-session layout persistence are optional.

## 1. Baseline and infrastructure audit

[Migration roadmap](../LAZARUS_MIGRATION.md#product-roadmap), [current handoff](../LSP_HANDOFF.md), [build guide](../BUILDING.md) and [legacy architecture](../ARCHITECTURE.md) reviewed. The roadmap and M7 release audit supersede older resume notes. The Delphi/VCL overview is historical context. The target is [Lapis.lpr](../../Source/Lazarus/Lapis.lpr), FPC x86_64 Win64 with Lazarus and the Win32 LCL widgetset.

- Original M8.0 preflight found clean local and remote `lazarus-migration` at `789d3fd42bfc70ac84bda1b60e3cabbe1b90f649`. The reviewed release `c6f1768` precedes the approval record. Origin is JaimeAzcona/Lapis-CPP, upstream Embarcadero/Dev-Cpp. No remote m8-wip existed. Created a clean linked `m8-wip` at that exact baseline. Left the detached original (`b3427ef`) and separate upstream checkout (`882c237`, local Delphi changes) alone.
- Used the existing Lazarus worktree's ignored assets. FPC 3.2.2 and lazbuild 4.6 hashes matched the [SDK inventory](../LSP_HANDOFF.md#build-and-dependency-inventory). Version checks passed on the host after the documented sandbox DLL relocation failure. Checked GCC 16.2.0 r3, GDB 18.1, Clang and clangd 23.1.7, CMake 4.5.1, Ninja 1.13.2, CPython 3.14.3, Node 24.24.0 and Pyright 1.1.414. vcpkg executable SHA-256 matched `fetch-vcpkg.ps1` and the optional debugpy 1.8.22 ZIP matched the M7 handoff. [Probe details and pins](M8_PROBES.md#environment-and-method).
- The original m8-wip checkout started with tracked files only. Before building, stage verified local SDK, configuration, tools and test kits there with independent output and staging directories. Check absolute paths in fpc.cfg and Lazarus settings. No rebuild, notice re-audit, IDE benchmark or release rerun in M8.0. M7's 29/29 development and 28/28 portable scenarios are historical evidence.

| Existing seam, relative to Source | Reuse and constraint |
| --- | --- |
| [Lazarus/LclMain](../../Source/Lazarus/LclMain.pas), DevProject, PythonProject | `WorkspaceFiles` deduplicates .dev units, Python folder lists and named open editors. Preserve root membership and virtual folder information before flattening. `TryPythonFolderFiles` defaults to 5,000 and excludes environments, caches, hidden directories and symlink directories. A full list at the limit may be truncated. |
| PythonFolderWatch, LclTodo, CheckDiskChanges | Reuse coalesced folder snapshots, the cancellable TODO scan pattern and existing clean reload / dirty prompt decisions. Folder membership alone cannot prove content freshness. |
| [Lazarus/LclLanguage](../../Source/Lazarus/LclLanguage.pas), LspManager | `TLanguageActions.Bind` routes Python by PythonRoot and native files by project membership, CMake root or directory. Manager shares a session by class and root, binds paths and frees a session on last close. There is one active UI command slot and one OnFinished callback per session. |
| [LspSession](../../Source/LspSession.pas), LspDocuments, Lazarus/LspSync, EditorPositions | Typed requests, BeforeRequest, document incarnations/revisions, versioned sync and negotiated units. `TLspReply.Current` normally checks the source. Rename and code actions also check workspace revision. Finish bookkeeping precedes delivery and also runs on disposal. Current symbols flatten hierarchy to depth, container and start position. References include declarations. |
| [LspClient](../../Source/LspClient.pas), Lazarus/LspOutbox, LspLifecycle | Reader parses JSON off-thread, queues UI delivery, client owns pending receivers and supports cancellation. Async launch, retirement and crash policy already exist. Outbound FIFO and inbound frame accumulation lack a graph-sized bound. UI snapshot, flush and result conversion can still stall. |
| [ClangdSupport](../../Source/ClangdSupport.pas), CMakeSupport | Index off by default. With consent, use an existing root or build database or selected in-root CMake profile database. PrepareOpen suppresses per-file pushes in that case. IndexMoved can retire a session. No automatic .dev database. Preserve the configured driver allowlist. |
| [Lazarus/PyrightSupport](../../Source/Lazarus/PyrightSupport.pas), PythonEnvironment | Optional, per-root interpreter or safe nonexistent path, basic/openFilesOnly. Preserve longest owning root and settings retirement. No implicit interpreter selection. |
| LclMain.lfm, LclLanguage, LclTerminal, LclTheme | Editor area assumes TEditor pages. Native control precedent in TTerminalControl. Current symbol UI is a modal TSymbolPicker (500 displayed), with no persistent Lazarus class tree required. GoTo1, Remember, OpenFile and SetLspCaret establish the navigation contract. |

## 2. Capability matrix

**Observed** via [isolated stdio probes](M8_PROBES.md). A check in the server columns means advertised at initialize **and** exercised successfully unless qualified. “Absent” means unadvertised and returned method-not-found when probed. The Lapis column describes the current FPC client, independently of server support. Keep runtime capability checks for user-selected servers.

| Method or facility | Lapis today | clangd 23.1.7 | Pyright 1.1.414 | Proposed use |
| --- | --- | --- | --- | --- |
| documentSymbol | Typed, flat or nested reader | ✓ open, −32602 unopened | ✓ even for probed unopened file | Outline, lexical ownership where ranges survive |
| workspace/symbol | Typed, anchored to open file | ✓ ranked, limit 300, index-sensitive | ✓ named search, empty query empty | Search and user-selected seeds only |
| definition / declaration | Typed multi-target | ✓ source / header | ✓ same definition in fixture | Reconcile locations, preserve alternatives |
| references | Typed, includes declarations | ✓ duplicate possible | ✓ imports mixed with uses | Ask excluding declarations for graph, still validate and deduplicate |
| prepareCallHierarchy and both directions | Missing | ✓ C, C++ and method, includes address uses | ✓ function and method, null empty observed | Group sites from caller ranges, preserve item data |
| prepareTypeHierarchy, supertypes, subtypes | Missing | ✓ standard methods on C++ Base/Child, C untested | Absent at prepare | Derived → base only where supported |
| implementation | Missing | ✓ C++ virtual method sample | Absent | Related implementation candidate, no blanket override classification |
| typeDefinition | Missing | ✓ C++ | ✓ | Point query only, no enumeration |
| documentLink | Missing | ✓ resolved quoted header in C and C++ | Absent | Validate include directive and URI. Python module-token definition worked separately |
| symbolInfo / ast / reference container | Missing extensions | symbolInfo worked by direct request, ast advertised and tested, containerName opt-in tested | Untested, exclude | Optional gated clangd enhancements |
| semantic tokens | No graph support | Advertised, mapping untested | No positive evidence here | Token coloring cannot establish target identity |

[LspCapabilities](../../Source/Lazarus/LspCapabilities.pas) currently recognizes ten static features. [LspWorkspace](../../Source/Lazarus/LspWorkspace.pas) offers one workspace folder, configuration and UTF-16/8/32, without dynamic registration or hierarchical symbol negotiation. clangd selected UTF-16, Pyright omitted encoding and Lapis defaults to UTF-16. Both produced nested symbols when hierarchical support was offered. Test changed initialization against ordinary navigation before adopting it. Fall back to flat, file-owned results if necessary. Do not restart servers just to open Spiderweb.

**Accuracy finding.** clangd identified `&node0` inside `capture` as a call in **both directions**. A focused AST query distinguished this from `return node0()`. Pyright excluded the corresponding callable value in this sample. Retain the observed reference and label call candidates conservatively. Never infer a call solely from a reference or the agreement of two hierarchy requests.

## 3. Proposed component boundaries

Keep language and LCL types out of the graph core. One lazy controller owns the tab lifetime. Data flows from captured inputs through validated observations to a versioned snapshot and a disposable view.

| Boundary | Owns | Contract |
| --- | --- | --- |
| Workspace adapter | Root, project, file and buffer snapshots | Emit membership deltas with owner, configuration, stamps, exclusions and scan limits. No live editor references cross threads. |
| Request broker | Session leases valid only for dispatch, tickets, budgets and cancellation | Resolve the current binding on the UI thread. Submit typed, read-only requests. Route outcomes by session generation and ID. |
| Language providers | Capability/fallback policy, item handles, protocol decoding and evidence classification | `Expand(seed, relation, direction, context, budget)` returns bounded batches and a completion reason. Provider-specific payloads stay here. |
| Graph store and cache | Identity registry, forward/reverse adjacency, evidence by origin, coverage and eviction | One writer applies validated batch replacements. Publish immutable snapshots or shared immutable chunks. |
| Queries | Filtering, grouping, traversal, trace, impact | Pure snapshot operations return IDs, explanations and unexpanded frontier. No implicit I/O. |
| Layout | World coordinates, pins, routing, spatial index | Consume a visible projection and previous positions. Emit generation-tagged geometry. |
| Canvas and inspector | Paint, hit test, keyboard, accessible lists and site selection | UI thread only. Paint consumes the last committed scene without queries or waits. |
| IDE controller | Commands, focus, tabs, history and navigation | Capture intent once, cancel superseded work and validate ownership again on navigation. |

Use at most two low-priority workers while visible, one for workspace/model work and one for layout. Serialize model changes through a bounded mailbox. Yield long scans between chunks. UI dispatch owns all session, SynEdit and LCL access. Copy bounded records out of borrowed JSON before returning, or transfer explicitly owned reply data for worker normalization under a tested lifetime contract. Never queue a borrowed JSON pointer, raw form pointer or session object to a worker.

The structural worker runs below normal priority except during its short shared-lock sections. It raises its native base priority before acquiring the lock and restores it after release. This reduces priority inversion for the UI lock. Windows may still suspend the owner, and RTL heap contention remains possible. Native priority failures are reported to the debugger and retain the existing lock behavior. Measure the change before qualification.

## 4. Graph contract

### Context, identity and ordering

- Keep workspace lifetime, root identity (kind and absolute project/root path), configuration fingerprint and session generation separate. A semantic context includes provider and version, language mode, owning root, active compiler profile, effective translation unit, command, defines, include resolution and generated inputs where relevant, or Python interpreter, import roots, environment and analysis settings. Store fingerprints without exposing sensitive arguments. An unavailable effective configuration is **unknown**. Never assume equivalence because profiles have the same label.
- Preserve original spelling and all project memberships. Use existing normalized paths to find candidates. Require verified local ownership and unambiguous physical identity before sharing a file record. Keep uncertain case, junction, duplicate path and virtual aliases separate. Do not follow reparse points to manufacture identity. A shared header can have one physical file and several semantic instances. Untitled buffers get editor-lifetime structural keys.
- Within a compatible context key symbols by proven canonical declaration/definition, lexical scope, case-sensitive name, kind, signature and linkage. A validated provider identity such as a clang USR helps reconciliation. Keep internal linkage and anonymous entities scoped to their translation unit and source. Keep Python redefinitions separate by binding site and scope, even in one module. Include source incarnation and a disambiguating selection anchor for provisional keys. A same-named symbol, provider ID alone or nearest line after an edit cannot join them.
- Record declaration, definition and occurrence roles separately. Cross-file aliasing requires a unique supported binding and compatible context, including an explicit compatibility check for participating translation units. Keep multiple declarations only when corroborated. Record aliases with their origin, revision and invalidation dependencies. Revoke and split on ambiguity, remap affected sites atomically and expire unsafe selection/history entries. Never carry a context-specific union through a profile change.
- Node kinds include workspace, root, virtual/physical folder, package, module, file, namespace, type, callable, member, variable, external boundary and unresolved occurrence. Key unresolved targets by source, context, span, kind and spelling. They cannot join paths.
- Define one total order by durable root key, configuration identity, canonical source path with exact spelling tie-break, qualified owner/name, kind, signature, linkage and binding span. For edges compare oriented neighbor, kind, stored endpoints, then ordered site keys. Use ordinal comparisons and explicit kind order from the tables below. Merge exact duplicates. Never tie-break by session ID, pointer, hash iteration, reply order or store handle. Use this order for seeds, each BFS layer and predecessor list, cutoffs, layout seed, ranking ties, packing and hit ties. Compare identical snapshots under shuffled input.

### Independent dimensions per observation

An edge groups `(compatible context, source, kind, target)`. An origin is a specific provider/method, seed, direction, query instance and site. Store full endpoint identities, source and target roles, local file and buffer incarnations, half-open spans and negotiated encoding, observed dependency fingerprints, configuration facts, server/session generation, request sequence, mutation fence, validation method and reason. Preserve the producing origin on every validation witness. Normalize against matching text before deduplicating. Two sites remain two, the same site via two queries retains both origins. Keep self-edges and parallel kinds.

| Dimension | Values and interpretation |
| --- | --- |
| Relationship evidence | Structural record, server-reported, inferred, independently validated, contradicted or unresolved. Preserve raw reports alongside validation outcomes. A use and an invocation at one site require separate decisions. |
| Source freshness | Per site, endpoint and relevant dependency record one of matched snapshot, unknown freshness or stale. Derive the worst applicable value. An unchanged caller can coexist with a changed binding input. Track server index currency separately as unknown unless specifically attested. |
| Configuration applicability | Applicable to this explicit context, unknown or incompatible. Per-origin, including alias proofs. A valid result for profile A gives no authority in B. |
| Analysis coverage | What was asked and answered per scope and direction, plus unexpanded, excluded or lost evidence. An incomplete search can yield valid individual edges. No number of valid edges proves completeness. |

**Default Impact and Trace** require at least one coherent, independently validated witness for the exact relation with matched source, relevant inputs and endpoints, applicable configuration and no unresolved conflicting binding. No borrowing freshness from a different origin. When the target use is validated but the lexical owner is uncertain, admit only the file-level reference. If later resolved, replace that fallback with the specific semantic edge for the same site and keep the file projection display-only. A known contradiction quarantines that binding until resolved. Show qualifying sites only in validated counts. Current structural records qualify for structural browsing only.

**Exploratory results** in Global and Local may show server reports, inferred and unknown-freshness evidence with reason badges. Explicit candidate mode in Impact/Trace adds only applicable, uncontradicted, uniquely identified candidates with matched visible sites. Require a separate explicit choice for unknown dependency freshness and mark every route using it. Exclude stale, incompatible, unknown-configuration, unresolved-target or contradicted edges from all dependency walks. Retain stale context for inspection without implying a live jump. If no witness qualifies, report the gap even if a candidate is visible.

### Validation by relationship

For semantic promotion check the actual source snapshot, correct role and owner, target identity, effective context and relevant binding inputs. Independently verify a relation-specific fact beyond the originating report. For the initial direct-use subset require a unique agreeing point resolution plus corroboration from current source declarations and a bounded, unambiguous binding context. Two replies relying on the same index, matching text, an AST shape or a token at the reported offset alone cannot establish the binding. If the provider cannot account for the necessary inputs, keep a report with unknown freshness. Initial positive cases may be limited to simple same-document bindings. Cross-file validation requires a demonstrated witness covering the intervening resolution inputs. Never infer that the server index as a whole is fresh.

| Kind and stored direction | Minimum evidence for validation | Scope and fallback |
| --- | --- | --- |
| Contains, parent → child | Current project membership or explicit lexical parent and enclosing ranges from a matching outline | Flat symbol names do not prove parentage. Distinguish virtual grouping from lexical scope. |
| Includes, file → header | Active directive, matching resolved link, unique verified local target and applicable search order/defines | M8.5. Keep inactive, macro or ambiguous cases outside validated dependencies. |
| Imports, module → module | Explicit import site, unique module resolution and verified environment/search order | M8.5 simple imports only. Dynamic imports, wildcard, re-export and C++ module semantics deferred. |
| References, owner → symbol | Actual non-declaration use, precise range and validated binding. For a symbol owner also require unambiguous enclosing scope | Preserve file → symbol evidence for unknown owner. A declaration, containerName or hierarchy hint alone is insufficient. |
| Calls, callable → callable | Validated reference plus direct callee role at that site, matching caller and unique static target | Both hierarchy directions give **possible calls**. For C/C++ require validated callee position in a supported scoped AST. For Python require direct invocation syntax and validated binding. Exclude address-taking, argument-only and callable values. Dispatch, decorators and indirect calls stay uncertain. |
| Inherits, derived → base | Direct hierarchy result plus verified immediate base clause and binding | M8.5 C++ trial. No transitive shortcut. Python hierarchy remains unsupported on pinned Pyright. |
| Implements, type → contract | Verified explicit contract relationship and compatible declaration identities | Deferred. Implementation search alone cannot distinguish this kind. |
| Overrides, method → base method | Corroborated direct base member, signature, virtual/override semantics and binding | Deferred. Same name or implementation location is insufficient. |
| Uses type, owner → type | Specific type-use role and binding at the declaration or use site | Deferred. Point typeDefinition alone is navigation. |

Product semantic support in M8.3b starts only after the section 8 gate. Admit bounded document outlines, point definitions/declarations, explicit reference queries and hierarchy candidates. Trial scoped validation only for supported cases under the same gate. Treat a failed witness as a visible limitation. Do not synthesize a confirmed reference or an invocation from the hierarchy method name.

### Coverage ledger and user-visible frontier

Key by snapshot/context, scope or seed, relation, direction and provider. Record separate query status, answer size, freshness, retention and truncation flags. A successful query can later become stale or evicted without losing its history.

| Display | Meaning |
| --- | --- |
| Unsupported / unavailable | Missing method or adapter support / supported but no ready binding, index prerequisite, permission or usable input |
| Unrequested / queued / running | Untouched scope / admitted pending work / outstanding request |
| Unanswered / cancelled | Timeout, failure, invalid payload or lost delivery with reason / explicitly abandoned work |
| Answered-empty / answered | Valid method-specific empty reply / one or more observations. A nonempty reply with zero eligible edges is filtered or unvalidated, never answered-empty. |
| Stale / evicted | Previous evidence invalidated / materialization discarded under pressure. Both reopen the frontier. |
| Capped | Server, client, depth, time, node, edge, validation or display limit. Distinguish suspected server truncation at a known threshold from a signaled limit. Keep accepted counts and residual frontier. |

Global, Local, Impact and Trace always show scope and snapshot, active filters, validation mode, index mode, answered versus eligible/known counts where measurable, exclusions by reason and unexpanded boundary IDs with a drill-down action. Put this summary beside **nonempty** results too. Distinguish graph-search frontier from provider discovery gaps and display-only omissions. Use “No eligible path found in this snapshot” with reasons, never a claim of no relationship. A completed walk means exhaustion of the selected materialized subgraph only.

## 5. Building Global without a second language index

### Start with a finite inventory

1. On first use show the root and project shell. Collect existing lists in slices, including open editors outside projects. Add .dev virtual folders as membership and physical folders as a separate grouping. Preserve nested Python ownership. Use existing CMake context, and optionally read already selected local compile database file/directory fields as inert membership hints, never execute commands. Missing databases, unlisted headers and disabled CMake remain explicit gaps.
2. M8.2 ends at structural membership, group counts and file navigation. No Spiderweb LSP request, symbol ingestion, semantic scan, change to initialization or background indexing. From M8.3 onward, only after the isolation gate, use eligible open documents as semantic seeds. Treat reused observations as reports subject to section 4.
3. Offer **Explore group** for a selected scope and **Continue** for another bounded batch. Sample one eligible file per visible group in stable round-robin order across roots, then deeper files. Order seeds by explicit selection, active document, entry point if known, public outline symbols and prior boundary hits. Rotate the cursor so one huge file cannot absorb every batch. Record skipped files and unsupported relations. No automatic sweep on startup, hover, pan or zoom.
4. From M8.5, consider bounded token hints for literal includes and simple imports using the existing SynEdit pattern. Reject comment/string lookalikes. Keep unresolved spelling or inferred in-root candidates separate from validated edges. No custom parser, filename-based symbol joins or regex call graph.
5. For semantic breadth request document symbols once per eligible version, then prepare **selected** seeds. Consume incoming/outgoing results as batches, creating endpoint stubs and projecting their sites to files and folders immediately. Reuse returned hierarchy items including opaque data within the same context and generation. Expand one frontier at a time. Do not prepare each neighbor again. Request references for explicit use/impact questions and validation for focused sites. Cache both orientations of every observed edge.
6. For disconnected regions, invite another group, file, named workspace search or explicit seed. No empty-query census or alphabet partitioning. The sampled regions accumulate in the same Global view. A search hit is a location, never a prepared hierarchy item. For a concrete example, a selected search hit for node6 can seed the second component after opening its file and preparing its symbol. Open a source explicitly when fresh preparation requires it. No hidden didOpen fleet, synthetic edits, server clones or reading private index shards.

### Cost and stopping rule

For D outlines, L link requests, P new preparations, H unique item/direction expansions, R reference lookups and V validations/searches, scheduled requests are bounded by `min(batch allowance, D + L + P + H + R + V)` after coalescing. A reused item costs one direction request. Lazy work scales with the admitted frontier and response sizes. A complete per-callable sweep would still need up to three requests per callable for prepare plus both directions before references, validation or retries. At 50,000 callables that is 150,000 requests, over ten hours at four per second. This estimate assumes sustained dispatch and excludes server processing delays.

Example from [probe B](M8_PROBES.md#b-can-one-seed-discover-a-workspace) · start with node0 open. One prepare and five incoming queries expose node1 through node4 on a usable index. File and group edges appear as each batch arrives. The separate node6 → node5 component requires a second seed. With clangd indexing off, even the first incoming query returned empty. Display “No incoming relationships found in the current scope” and the index setting. Point to the existing opt-in control with its disk/CPU implications. Never change it implicitly.

Apply the section 4 ledger on every batch. Example display · “2 of 24 known files outlined · 3 incoming searches answered · 1 capped · 22 files unexplored · index off”. This is a count of work done. The total number of relationships is unknown.

**Beyond the first release** · If representative projects show too many gaps, benchmark explicit bounded enrichment of selected scopes, including closed-file Pyright queries with a separate revision contract. Compare recall, cost and privacy against the same fixtures. A bulk export provider would need a supported, versioned interface, trust review and approval. The [clangd index](https://clangd.llvm.org/design/indexing) is internal infrastructure. Do not couple the product to its cache format or ship another indexer by default.

## 6. Explore, trace and analyze impact

**Global** starts at project, folder or package groups. Show structural counts, directional dependency totals by kind, internal edges, unique sites and unknown coverage. Expanding a group replaces its summary with children and boundary links in place. A meaningful empty state distinguishes no workspace, no provider and all relationships filtered out. Search the materialized graph immediately by qualified name, path, kind and root. Make server search a separate explicit action.

**Local** centers a file, type, callable or symbol. Default one hop with independent incoming and outgoing toggles and depths 0–6. Run separate walks in each direction, allowing manual expansion, collapse, pins, paged hubs and per-kind filters. A new center starts a new query.

**Impact** runs reverse multi-source BFS over eligible dependencies. Default depth two, adjustable to six. Report minimum distance one as direct and larger distances as transitive. Exclude seeds from their own dependent lists. Mark affected symbols' containers as summaries. Show witnesses, qualifying sites and the remaining frontier. Display “Potential dependents in the analyzed scope. Static relationships cannot predict runtime behavior or breakage.”

**Trace Path** accepts concrete endpoints or explicitly enumerated member sets. Forward follows arrows, reverse follows predecessors with original arrows retained. **Either direction** is labeled “Find connections”, permits turns and marks reversed steps individually. Never present such a route as a directional dependency or impact claim. A same-node result is zero hops, with self-calls shown separately.

### Traversal compatibility matrix

S = concrete symbol (including type and member), F = file or module instance in context, U = unresolved occurrence. A dependency points from consumer to supplier. Each column below operates on an immutable, filtered snapshot. “Both” in Local means independent incoming and outgoing traversals. Trace connection mode obeys the same endpoint and composition constraints.

| Stored kind | Endpoints | Local | Impact | Trace | Composition |
| --- | --- | --- | --- | --- | --- |
| Calls, references with owner, inherits, implements, overrides, uses type | S → S | Both | Reverse | Forward, reverse, connection | Semantic walk. Mix enabled kinds only at the identical concrete S. Preserve each kind and its direction. |
| Includes, imports | F → F | Both | Reverse from F | Forward, reverse, connection | File walk only. Chain at the same F, never cross an implicit file/module equivalence. |
| Reference without proven lexical owner | F → S | Both | Reverse to F, then stop | Forward from F, reverse to F, connection | F is a boundary endpoint only. May join semantic hops at S. No onward file walk or joining two owners through that F. |
| Structural containment or virtual membership | Group, F or S → child | Explicit parent/child browsing | No | No | Separate structural walk only. Never a dependency hop. |
| File/class/group projection of a semantic edge | Display groups → display groups | Inspect underlying members/sites | Summary only | Summary only | Zero graph edges created. Cannot compose, shortcut or relay. |
| Unresolved target or hidden external boundary | S/F → U or external | Show stub | U excluded, eligible external edge can end at boundary | Same | No expansion through unknown, excluded or collapsed external targets. |

**Endpoint selection.** A file selection defaults to actual file dependencies and its explicit ownerless uses where direction permits. A symbol selection uses only that symbol. “Include members” enumerates and displays concrete member seeds before the walk. Keep file and semantic walks separate and union results with their originating seed, retaining distances per layer. Never re-expand a reached container into sibling seeds. Trace across a group chooses actual endpoint witnesses from these sets. A header include cannot make any symbol in that header reachable. A file-level use never asserts that a particular function used the symbol.

**Search state.** Track node, walk family and direction constraints, including terminal boundaries. Start one family per allowed seed transition. Merge equivalent visited states by minimum distance, preserve distinct equal-distance predecessors, and deduplicate result nodes. Freeze eligibility before traversal. Run validated-only first, then an optional mixed pass with the remaining shared budget. Keep both results and separate distance labels. A shorter inferred route cannot replace the validated one. Collapse groups only after the walk.

Process BFS by complete distance layers, then semantic order. Retain up to three distinct shortest witnesses, sorted by full semantic edge sequence, with per-step evidence. Bound predecessor storage and report omissions. For this contract certify shortest distance only after every eligible predecessor layer through distance d−1 has been scanned for a witness of length d. On interrupted layers label affected distances provisional and paths “found, shortest unproven”. If search finished but provider discovery is incomplete, say “shortest in snapshot N under these filters” and show unexplored provider scope. A capped witness list can still have proven distance. If exhausted within a depth bound, scope negative results to that bound. Never infer global shortest or absence outside this snapshot. An explicit **Expand frontier** spends a new query batch and reruns against a new snapshot.

See [exact traversal expectations](M8_CONTRACT_TESTS.md#traversal-fixtures) for the allowed and forbidden joins, ties and limits.

## 7. Native workspace and layout

**Host prototype in M8.2.** First try a sibling native Spiderweb surface and closable tab selector in the editor area. Toggle visibility while preserving the original parent, handle, page order and active source page of `EditorPageControlLeft`. Restore layout and focus on close. The control must contain only real TEditor pages, including when there are none. A nested host requiring reparenting needs the same prototype checks before adoption. Never add a fake editor or arbitrary graph page to the existing control. Stop host integration if editor invariants fail.

Test actual [EditorPageChanged](../../Source/Lazarus/LclMain.pas#L1659-L1672) side effects, [CloseProject](../../Source/Lazarus/LclMain.pas#L2667-L2685), [GDB](../../Source/Lazarus/LclDebug.pas#L563-L564) and [Python frame navigation](../../Source/Lazarus/LclPythonDebug.pas#L628-L629). Both debugger paths open source and place the caret. Reveal Source even when the destination is already open. A tab switch alone must never add a source-history entry. In M8.2 expose only structural commands. Activate semantic actions below after their provider gates.

- View → Spiderweb opens Global. Reuse main commands in `EditorPopupShow` for file, caret symbol, impact and trace endpoints. Project tree commands capture the selected unit/folder/root. Add an explicit action to Go to Symbol's picker after resolving its selected result. Preserve double-click defaults in other views. No conflicting default shortcuts.
- Explicitly distinguish focused page from last source context. Disable source editing actions while canvas focus owns input. Keep save-all, debugger controls, terminal input, Git and close prompts operating on real owners. Real source jumps, including debug stops, reveal Source. Never call EditorPageChanged to refresh the graph, since it also refreshes Git.
- Use a shared navigation helper extracted from GoTo1. Capture path, version, range and encoding separately from the Find output list. Verify the target before OpenFile, reveal the existing unsaved buffer, check actual returned editor and SetLspCaret. Stale or missing sites offer refresh. Preserve source Back/Forward. Keep separate graph history (50 entries with root, mode, endpoints, filters, expansions, viewport and selection), dropping forward history after a new branch.
- One focusable LCL TCustomControl with double-buffered Canvas painting, native controls for toolbar, filter tree, inspector, searchable neighbor list and keyboard equivalents. Drag background to pan, wheel about cursor to zoom, drag a node to reposition, pin explicitly, hover to emphasize adjacency, click node/edge to select. Double-click a node for its unique definition or a chooser, an edge for the site list. Enter opens a selected site. Include fit all/selection, reset layout, Escape to cancel and visible focus. Keyboard and list interactions must expose the same evidence.
- World-space coordinates, invertible camera, layout in logical units, device-pixel hit tolerance. Cache measured text on the UI thread by font and DPI. Rebuild visible label metrics on DPI/theme changes. Use LclTheme palette, high contrast fallback, outlines, arrowheads, distinct strokes and a labeled legend. Dashes and badges identify candidates, incomplete scopes and stale sites without color dependence.

**Directional layout first.** Condense strongly connected components for ranking only. Layer the resulting DAG, order with bounded barycentric sweeps and previous positions as tie-breakers. Expand cycles locally, route self-loops, separate reciprocal/parallel arcs and pack disconnected components. Anchor unchanged groups. Flag impossible overlaps between pins instead of moving them.

**Organic layout.** Use deterministic seeded springs, repulsion, collision boxes, damping and fixed pins. Seed new neighbors near their parent and constrain displacement of old nodes. Start with pairwise repulsion for small projections, then a bounded-depth Barnes–Hut quadtree for larger ones if measured. Cap iterations, time and per-step movement. Stop when settled. No continuous idle simulation. Cancel obsolete layouts on filter, resize or drag generation changes. During drag paint a local override and incident edges immediately.

**Density policy.** Limit each projected scene to 300 nodes and 800 routed edges initially. Bundle by visible endpoints and kind with drill-down and exact counts. Use semantic zoom with hysteresis from groups to nodes to labels/sites. Keep selection and trace visible or offer a focused subview with explicit overflow. Fit uses padded bounds including labels, safe for zero/one node. Cull geometry against an inflated viewport. Index node boxes and edge segments in a uniform grid with a bounded overflow list for long arcs. Hit test nodes front-to-back then nearest segment in screen space. Cross-viewport edges must survive even with both endpoints off screen. Camera movement never reruns the layout or requests semantic data.

## 8. Scheduling, invalidation and safety

### Mandatory isolation gate before M8.3 traffic

**Closed by default.** M8.2 stays structural-only. M8.3a may build and stress a test-only path with a deterministic peer and isolated pinned-server fixtures. Before **any** product semantic activity, including one local outline, continuation, validation, passive ingestion or change to advertised capabilities, require all [isolation checks](M8_CONTRACT_TESTS.md#isolation-gate) and independent review of any shared transport change. No production fallback to “just local”. If isolation fails, evidence is missing or a method cannot be bounded, stop for architectural review with the gate closed. Do not relax foreground guarantees. Requalify each new method, server/configuration class or transport change before use.

#### What the existing FPC client actually does

This describes M7. M8.3a changed the transport, see [what changed](M8_3A_HANDOFF.md#what-changed). The line links below no longer match.

1. [Reader](../../Source/LspClient.pas#L276-L350) appends bytes, searches headers, buffers and copies each body, logs when enabled, parses a complete JSON value on the reader thread and queues Deliver per value. [Deliver](../../Source/LspClient.pas#L231-L255) removes inbox index zero, dispatches on the UI thread then frees the JSON tree. Pending deliveries own memory even after cancellation. A per-result item cap cannot limit upstream buffering, parse time, queue delay or UI destruction cost.
2. [Send](../../Source/LspClient.pas#L602-L624) serializes and assembles bytes on the caller before [TLspOutbox](../../Source/Lazarus/LspOutbox.pas#L41-L67) enqueues them. The [writer](../../Source/LspClient.pas#L368-L384) drains the FIFO with blocking pipe writes. The FPC queue has no explicit byte ceiling. Serialization still consumes caller time and queued frames can delay foreground traffic.
3. [Document tracking](../../Source/LspDocuments.pas#L199-L255) touches local revision on an active edit. BeforeRequest flushes one document. FlushAll tries dirty documents but returns no aggregate success. A failed read or lcNone can leave dirty data. Version increments during change construction, with [v1 on open](../../Source/LspDocuments.pas#L133-L151). It is neither a server acknowledgement nor a dependency-version vector. [Workspace symbols](../../Source/LspSession.pas#L912-L925) flush all but their reply is still source-anchored.
4. [Request and Cancel](../../Source/LspClient.pas#L638-L673) manage callbacks and owned receivers separately. ID zero frees the owner without a registered request. Cancellation removes the handler and owner synchronously before best-effort notification. [Dispatch](../../Source/LspClient.pas#L728-L758) removes the pending entry and extracts the owner before invoking the handler, freeing it afterwards even across reentrancy. EOF and [BeginClose](../../Source/LspClient.pas#L503-L511) clear outstanding owners. A new client starts IDs at [one](../../Source/LspClient.pas#L387-L395).
5. **Ordering correction.** [Finish and Current](../../Source/LspSession.pas#L261-L291) notify OnFinished before the typed result. A changed source suppresses delivery. With an unchanged source and workspace-only mismatch for Rename or Actions, Current reports loStale but returns the source predicate. [RenameResult](../../Source/LspSession.pas#L1331-L1340) separately delivers an error. [ActionsResult](../../Source/LspSession.pas#L766-L801) has no equivalent second comparison there. Do not infer universal suppression or change M3 behavior in this milestone. Characterize both paths. [TLanguageActions.Finished](../../Source/Lazarus/LclLanguage.pas#L806-L829) releases the matching foreground slot only.

#### Required isolation design and evidence

- Keep existing callbacks, ownership and order intact. Give graph requests their own typed receiver, route and cancellation scope. Never overwrite OnFinished, use foreground FBusy, alter pending rename state or share popup/results storage. Key by session lifetime, client generation, request ID and graph ticket sequence. At disconnect/retirement revoke generations before disposal. A late callback cannot release a newer ticket. Enforce one terminal graph outcome, distinct from transport bookkeeping. No callback into disposed forms or post-cancel publish.
- On the UI thread require a ready, capability-matched live binding. Defer during typing, dirty or failed synchronization and existing foreground work. Observe the normal debounce. For wider queries check participating open buffers individually, including other dirty overlays and unsynchronized documents outside the binding. If dependency scope is uncertain require a clean synchronization state throughout the context. Verify local revisions, sent versions and incarnation after sync and again before publication. Never force a save, change existing notification order, send synthetic didOpen/Close or issue an unconditional per-query FlushAll.
- Hold **complete** continuation items in provider-owned bounded copies, including URI, ranges, kind, tags, detail, opaque data and unknown fields with original JSON types. Round-trip the whole item without reconstructing it from a graph node. Reject invalid, oversized, lossy or stale items as a unit. No borrowed result survives Deliver. Require the live originating binding for closed-endpoint continuations. Discard handles on edits affecting the witness, eviction, rebind or restart.
- Measure and bound frame/header arithmetic, partial buffers, parser nesting and allocations, inbox values/bytes, pending UI callbacks, serialization, outbox bytes and graph normalization. Require finite documented limits and high-water measurements **before** the gate passes. Set limits with real M0–M7 payloads and headroom. Reserve foreground capacity. Stop graph admission early and charge cancelled-but-undrained traffic. Bound UI conversion and destruction costs. Backpressure must not block the UI or silently lose or reorder foreground messages.
- A raw length header has no request ID. One large valid reply or a stalled server can delay ordinary requests on the same stream before graph routing. Demonstrate safe behavior through the full shared path, including traffic already in flight. Do not claim arbitrary server isolation from queue priority. Reject malformed frames safely under a separately reviewed transport policy. If a valid stress workload would require killing or restarting the editor session to recover, fail the gate.

Proposed defaults, shared across the tab:

- One graph request in flight per session, two total, four starts/second total, queue 32 coalesced intents. Explicit focus before breadth, fair across roots. Pause all new starts while typing, a foreground LSP command is pending or the tab is hidden. Cancel speculative work for a pending foreground request. Resume after 500 ms quiet and successful synchronization. Track undrained replies separately.
- First Global paint needs zero requests. Explicit local exploration permits 12 starts, group exploration 32 per Continue. Stop scheduling after 10 s per batch, timeout individual graph requests at 5 s or the remaining batch time. Count preparation, validation and failed starts. No hidden continuation or automatic retry storm. Respect server limits independently.
- Admit at most 1,000 items, 4,000 sites and 2 MiB retained graph data per reply, with validated lengths and nesting. Count skipped items and flag truncation. These application limits apply in addition to the mandatory transport gate.
- Limit each traversal to 5,000 visited nodes, 20,000 edge examinations, six hops and 100 ms. Check cancellation at least every 128 operations and each work slice. Limit the store to 50,000 nodes, 150,000 edges, 300,000 sites **or** 96 MiB accounted allocation, whichever comes first. Charge strings, both indexes, handles, queued batches and retained snapshot chunks. Reserve space before ingest. Keep camera and rendering buffers separately measured.

### Invalidation contract

Every job carries tab generation, root and context epoch, provider session generation, source identity/incarnation, revision, workspace mutation fence and request sequence. Capture validation dependencies separately. Jobs producing a projection also carry view and layout generations. Check at dispatch, completion, model commit and UI publication. These fences reject obsolete work. Passing every fence only admits a report for evaluation under section 4.

| Event | Required behavior |
| --- | --- |
| Unsaved edit or undo | Prefer the live overlay. Immediately revoke affected validation and alias witnesses, including those in unchanged callers. Reject old pending cross-file results. Invalidate the whole affected semantic context if the dependency closure is unknown. Queue focused revalidation only after normal sync. |
| External edit or conflicting disk copy | Honor existing reload/keep/cancel behavior. Keep dirty overlay authoritative. Recheck closed files by bounded background stat plus content fingerprint before reuse/navigation. Revalidate on focus and explicit refresh. Same timestamps alone are insufficient. |
| Add, delete, rename, save-as or changed folder ownership | Diff workspace membership, retire old identity on ambiguity and invalidate affected sites, incoming edges, group totals and negative lookups. Rebind nested roots by established IDE rules. |
| Profile, compile database, shared header, package environment, interpreter or settings change | Recompute applicability. Revoke dependent evidence, aliases, negative results and continuations in every potentially affected context, across roots if necessary. Keep unaffected proofs only with demonstrated independence. |
| Server stop, crash, disable or last editor close | Cancel tickets before release, advance generation, mark prior facts stale, preserve structure. Rediscover capabilities only on normal reconnect. A reused request ID or v1 is insufficient. |
| Project close, tab close or IDE shutdown | Remove only the closing root's memberships after successful project close. Last tab close unregisters listeners, detaches UI callbacks, cancels jobs and releases graph resources. Reap workers without waiting on the UI thread. Ignore late deliveries. |

Maintain reverse dependencies from binding inputs to proofs, including configuration and lookup paths. A stale witness never becomes validated by updating its timestamp, attaching a new query ID or repeating identical source locations. Store the new report separately. Recheck role, binding and relevant inputs in the new context before creating a new proof. When revalidation cannot distinguish competing targets, publish neither as validated. Passing a local source check cannot establish global server-index freshness. Require the [unchanged-caller fixture](M8_CONTRACT_TESTS.md#binding-invalidation).

Replace contributions atomically per producing query, preserving independent origins. A partial reply cannot disprove unseen facts or keep old facts fresh. Expire empty answers on mutation, refresh, index warmup or short TTL (proposed 10 s). Keep session-only caches. Evict least-recently used cold batches and handles first, expose lost coverage and remove eligibility when the last witness goes. Pins retain presentation identity only. Stop on pressure if focus cannot fit. No persistent source cache, telemetry or unbounded text retention.

## 9. Performance targets and measurement

Calibrate these proposed exit budgets against a fresh M7 control. The [M8.1 checkpoint](M8_1_HANDOFF.md) records isolated core timings. Integrated Spiderweb performance remains unmeasured. Preserve the [M0 harness](../LAZARUS_MIGRATION.md#m0-baseline-2026-12-13-to-2026-12-14) and M1/M2 scenarios. Historical M2 medians of 461 ms empty startup and 4.56 MiB empty private bytes illustrate why even a small idle allocation matters.

| Deterministic fixture | Small | Medium | Large |
| --- | ---: | ---: | ---: |
| Files / logical symbols / dependencies | 50 / 500 / 1,500 | 1,000 / 10,000 / 35,000 | 10,000 / 100,000 / 400,000 |
| First useful structural paint, p95 | 150 ms | 300 ms | 600 ms |
| First settled bounded hierarchical projection, p95 | 300 ms | 750 ms | 1,500 ms |
| Cached one-hop query through paint, p95 | 50 ms | 100 ms | 150 ms |
| Peak extra IDE private bytes while active | 24 MiB | 64 MiB | 128 MiB |

Use seeded core graph generators for exact counts and separate on-disk C, C++, Python and mixed fixtures with manifests for known subgraphs. Include hubs, long chains, cycles, disconnected clusters, overloads, repeated sites and overlay edits. Split large Python sets among roots and separately test a single root exceeding the existing cap. Large inputs deliberately exceed storage limits. Keep total input counts visible alongside admitted counts and overflow.

**First useful paint.** Measure from command dispatch through the first presented, hit-testable scene with every fixture root represented, at least one real child group or file per nonempty root, correct known counts and explicit pending/partial flags. Verify a scripted selection resolves to the expected member without waiting for layout completion or a server. Use a fixed seed, initial viewport and DPI. Splash, root-only placeholders, disabled controls and later-corrected fabricated totals fail. Test empty workspaces separately for a usable empty state.

**Correctness budget.** Freeze per-language, per-kind manifests before the run. Compare distinct `(context, source, kind, target, site)` tuples including forbidden edges. Precision = true positives / all emitted positives. Recall = true positives / all expected positives. An empty denominator is N/A, never a perfect score. Score validated facts and server-report retrieval separately. Require exact positive sets and zero extras on deterministic fixtures, 100% precision for validated live positives and 100% recall for the predeclared supported positive controls at their specified budgets. Report whole-fixture recall separately including unexplored and deferred facts. No post-run denominator changes. Missing validation produces a coverage gap and fails any required positive validation control. No latency gain excuses a false dependency.

**Peak accounting.** Measure incremental IDE private bytes against the matched no-tab control from command through teardown, including simultaneous old/new snapshots, aliases, evidence, source copies, layout scratch, spatial index, graphics buffers, mailbox, parser, JSON trees, reader/inbox and writer backlog. Sample at ≤20 ms and instrument allocation/queue high-water points to capture shorter spikes. Report working set, GDI handles, allocator retention and server peaks separately plus combined process-tree peaks. Do not add nonconcurrent maxima or use the store's 96 MiB ceiling as a process measurement.

**Responsiveness budget.** Apply the table above and the following limits separately from accuracy. The [foreground isolation thresholds](M8_CONTRACT_TESTS.md#pass-or-stop) also apply before semantic enablement.

- **Unused** · No graph workers, timers, watchers, server traffic, cache files or new processes. Median empty, project, mixed and large startup increase ≤ max(20 ms, 5% of paired control), idle IDE private increase ≤0.5 MiB and working set ≤1 MiB. Edit p95 increase ≤1 ms, first diagnostics median increase ≤5%. Investigate repeatable changes even inside budget.
- **Active** · Pan/zoom/drag frame p95 ≤16.7 ms on small and ≤33 ms on medium/large at 1080p, hit test p95 ≤4 ms, graph UI work slices ≤8 ms, no graph-induced stall over 50 ms. Typing p95 increase ≤2 ms with analysis running. Acknowledge cancel within 100 ms, stop local work within 250 ms, ignore server stragglers. First focused semantic result p95 target 1.5 s with warm ready server on the small fixture. Record cold, timeout and partial outcomes separately.
- **Quiescence** · After layout settles, no redraw loop or continuing scans. After close, graph-owned threads, handles, buffers and requests return to zero. Sample after 5 s and 60 s, require no monotonic growth across 20 open/close cycles, investigate retained private growth over 5 MiB. Measure IDE and children separately, including server index CPU, private bytes and disk growth.
- **Method** · Same machine, idle desktop, profile, kits, DPI, resolution, build mode and fixture seed. Alternate baseline and candidate. Run [measure-performance](../../tests/lazarus/measure-performance.ps1) and [measure-python](../../tests/lazarus/measure-python.ps1) after warm-up with at least five runs per condition. Include the 2 MiB edit/sync cases, `SyncBenchmark`, 40-module Python package and mixed sessions. For graph p95 use at least 20 openings and 200 interaction samples per size. Time input through presented paint separately from layout CPU and queue waits. Compare cold/warm cache, index off/on with database, disconnected and slow peers. Record medians, p95, maxima, misses, cancellations, seeds, requests per action, bytes, distinct correct edges/sites and known-fixture recall by relation. Publish failures and raw log paths. Investigate variance and repeat outliers without discarding them.

### M8.2 operator decisions · 2026-12-22

These approved decisions clarify the budgets above for M8.2. The original wording stays as the historical requirement. Evidence is in the [M8.2 review](M8_2_REVIEW.md).

- **Native control creation (R3)** · The 8 ms slice has one narrow exception: unavoidable, one-time creation of native Windows controls. Each such dispatch must take at most 40 ms. The 50 ms stall limit is unchanged. The 8 ms limit still covers application-owned processing, capture, layout computation, scene installation and incremental results. Time the opening command and every reveal dispatch explicitly.
- **Sampler cadence (R4)** · Exactly five recorded M8.2 failures are excepted: `cad-high1/01-no-tab`, `cad-high1/03-active`, `verify/cad1/02-active`, `verify/cad2/02-no-tab` and `verify/f1000/02-active`. The decision relies on the continuous kernel job peak, the allocation high-water counters, private memory that did not change across those gaps, and the paired controls. It is not a pass. Windows scheduling is not established as the cause. All failed measurements are kept. The 20 ms target still applies to every other and future measurement, and no elevated trace was required at the time of the decision.
- **First useful presentation (R8)** · An interactive, hit-testable structural canvas counts before the toolbar, grouping, search and results appear. Inspection, selection, pan and zoom must work. A blank canvas or a placeholder that cannot be used does not count. The existing useful-paint budgets are unchanged. Measure full-interface readiness separately.
- **Full-interface readiness (approved 2026-12-23)** · Every control must exist and have painted within 300 ms p95 of the command, at every fixture size. This is a separate requirement. It does not replace or relax the first useful paint budget.
- **Kept-awake cadence (approved 2026-12-23, M8.2 only)** · Sampler runs with processors kept out of idle states (`-KeepAwake`) qualify the M8.2 cadence, provided that this condition is stated with the result. The 20 ms limit is unchanged. Cadence under ordinary conditions did not pass, and every such failure stays on record. Processor idle states, Windows scheduling and the hypervisor are not established as the cause. The product must not keep processors awake. Later milestones need their own decision.
- **One slow opening (approved 2026-12-23, M8.2 only)** · In one of 660 openings, one step took 44.9 ms (limit 40) and one graph tick 9.4 ms (limit 8). Both are accepted exceptions, not passes, and their cause is not proven. The limits are unchanged and no other failure is covered.

### M8.3a operator decisions · 2026-12-24

Made after the [independent review](M8_3A_INDEPENDENT_REVIEW.md), which is accepted as the basis for remediation. **The isolation gate stays closed**, and every performance limit is unchanged.

- **Transport remediation and evidence repair** · Phases 1 and 2 of the [review's sequence](M8_3A_INDEPENDENT_REVIEW.md#8-remediation-sequence) are approved.
- **Qualification in the test harness only** · Incremental discovery and size-checked clangd incoming calls may be qualified afterwards. This does not admit them to the product.
- **Text search for candidate files** · A bounded, cancellable text search may choose which files to ask about. A text match never establishes a semantic fact, creates an edge or counts as validated evidence. No secondary semantic index is persisted. This extends section 5, which allowed only token hints for includes and imports from M8.5.
- **Server processes** · The ban on additional language-server processes stands.
- **Pyright file-based cancellation** · Rejected with the pinned package.
- **Conservative fallback** · Not adopted as the final architecture.
- **Objectives** · Meaningful Trace and Impact for C, C++ and Python remain eventual goals. Progressive results and explicit coverage gaps are acceptable. Silent incompleteness is not.

**Second decision, the same day.** The [proposed transport and editor values](M8_3A_REMEDIATION.md#values) are approved **provisionally**, until performance qualification, with these conditions:

- **Memory** · 512 MiB for one parsed message is an emergency bound, not an ordinary footprint. Measure actual peak memory and simultaneous allocations. The Spiderweb memory budgets are unchanged.
- **Replies without a known owner** · The limit must not silently lose an editor reply. Verify that the error is explicit and recovery is safe.
- **Restart after 120 s** · Only for a demonstrable lack of connection progress, not for an expensive request. Unsaved documents are kept, and synchronization is restored.
- **Shutdown limits** · They do not replace the Spiderweb requirements for cancellation and worker exit.
- **2,000 references** · The interface says clearly that the list may be incomplete.
- **Python references held back** · Esc still closes the interface at once, the feedback is understandable, and a request that never settles does not block recovery.
- **Graph pacing** · Provisional until typing and diagnostic latency are measured.

Also authorized: taking over the unfinished work of the parallel team, the harness-only experiments, and performance measurements while the machine is otherwise idle, one at a time. The gate stays closed until qualification, independent review and operator approval.

**Third decision, 2026-12-25.** The gate stays closed, and every limit is unchanged.

- **Pauses for Pyright** · 400 ms after each background request (`RestMs`) and the window of 3 s in which diagnostics come first (`DiagnosticsMs`) are approved provisionally, subject to qualification.
- **Text counts** · A bounded text count may refuse a semantic request whose reply could be too large, provided that the incomplete coverage is reported explicitly. A text match still never establishes a semantic fact or an edge.
- **512 MiB estimate for one parsed message** · Kept as it is, although it also refuses some replies that would now fit.
- **Files that other programs change** · The monitoring is approved, subject to verification of its correctness and performance.
- **Before the campaign** · Six independent audits, then the corrections. The full campaign does not start until they are complete and a verdict on readiness is given.

### M8 operator decisions · 2026-12-28

Made after an independent audit of M8.3a. These decisions take precedence over sections 8, 9 and 12 where they differ. The older wording stays as history.

- **Three decisions instead of one** · Engineering, production and release readiness are separate, see the [acceptance contract](M8_ACCEPTANCE.md).
- **M8.3a is closed** as an engineering milestone. Performance qualification was not achieved, see the [closure record](M8_3A_CLOSURE.md).
- **M8.3b may start** behind the closed production gate. "Isolation gate" in section 8 now means the production gate.
- **Dropped as conditions for development** · The 20 ms interval rule, the quota of natural overlaps, the campaign of 1,440 processes and statistical certification. UI stalls are limited to 50 ms against a graph-off control.
- **Explicit analysis pauses** for foreground work and resumes. Only the user, a closed workspace or a lost server ends it.
- **One request for each server** · Two in all, as section 8 proposed. A server that owes an answer holds back only itself.
- Unchanged: no additional server processes, no Pyright file cancellation, no release or activation without approval.

## 10. Verification and regression strategy

Use [CoreTests](../../tests/lazarus/CoreTests.lpr), [EditorTests](../../tests/lazarus/EditorTests.lpr) and [LspTestPeer](../../tests/lazarus/LspTestPeer.pas), plus disposable live fixtures. Assert exact normalized tuples, spans, absence of false edges and stop reasons. An initialized tab, successful exit or nonempty graph alone fails the test design.

| Layer | Required assertions |
| --- | --- |
| Model | Same definition reached from two methods joins once, two overloads and same spelling in two roots stay distinct. Duplicate site merges, two sites survive, declaration-only use absent. Remove one query origin and keep the other. Test alias collisions, anonymous symbols and unchanged identity after line shifts. |
| Query | Run every [traversal fixture](M8_CONTRACT_TESTS.md#traversal-fixtures) and compare ordered witnesses, terminal states, frontier, eligibility and snapshot-scoped claims. |
| Providers | Reproduce [A and B](M8_PROBES.md) on pinned tools. Assert supported subsets, unvalidated cases and explicit unavailable states through the IDE. Add calls as arguments, virtual dispatch, inactive includes, macros, alias imports, shadowing and dynamic Python. Require the [unsaved binding change](M8_CONTRACT_TESTS.md#binding-invalidation) even if a live server happens to refresh quickly. |
| Fake peer and cache | Boolean/object/missing capabilities, null, errors, malformed nesting, huge responses, absent ranges, opaque continuation, cancellation races, out-of-order replies, reused IDs and reconnect. Mutate a different file mid-request. Assert zero obsolete commits, one terminal outcome, bounded queue and uninterrupted foreground completion/rename. |
| Workspace | .dev, loose sources, CMake profile switch, nested Python folders with different interpreters, environment changes, mixed-language and cross-root names. Test dirty/disk conflict, deletion, rename, failed watcher, root close veto, rapid tab close/reopen and IDE exit during analysis. Verify correct affected scope, no hidden bindings and no cache leak. |
| Navigation and safety | UTF-8/16/32, emoji, CRLF and surrogate boundaries. Assert exact file, line, selection and caret, dirty content and history. Reject forged ranges, traversal, remote/device URIs, project-opening targets and command payloads. Check no project files changed, no process or network side effect from crafted input. |
| Geometry | Fixed seed reproducibility within tolerance, finite coordinates, pin invariance, nonoverlap for feasible unpinned cases, bounded displacement outside edited group, correct cycle/parallel routing. Camera/inverse round trips and indexed hits agree with brute force including crossing edges and DPI scaling. |
| LCL | Exercise menu, editor, picker, project tree, keyboard, wheel, hover, drag, pin, selection, history, fit, inspector, source return, tab closure and full screen. Verify light/dark palettes, text clipping, arrows, focus and non-color cues at 100/150/200% DPI. Capture representative screenshots and distinguish physical input from message-driven fallback. No clipboard-dependent automation. |

Run focused checks per phase. Before release run the unweakened [development and portable matrices](../../tests/lazarus/test-migration.ps1) per [BUILDING](../BUILDING.md#python-debugging-in-the-lazarus-ide) with `-IncludeVcpkg -IncludePython`, explicit `-PythonDebugInterpreter` and extracted `-PythonDebugKit`, then `-Portable` on fresh staging. Require actual live completion markers, counts, exit codes, skip reasons and individual logs. Preserve M0 projects, build, CMake, GDB/MI, Git and themes, M1 sync/lifecycle, M2 Python, M3 navigation/refactoring, M4 shortcuts/tools, M5 ConPTY, M6 offline packages and M7 debugger/security/console tests. Exercise these during graph load and with graph unused. Track M7's breakpoint-removal, portable-link and inspection-theme follow-ups separately. Do not count skipped foreground input as verified.

## 11. Compatibility, risks and decisions

Keep GPL-compatible in-tree Object Pascal and existing Lazarus/FPC, LCL, SynEdit, JSON and Windows APIs. No browser, Chromium, Electron, separate app, GPU requirement, third-party layout engine, custom compiler frontend or comprehensive parser. No new mandatory runtime dependency. Keep shared changes behind FPC guards as appropriate and preserve Delphi source, file encodings, shortcuts, sidecars and portable settings. Preserve current Windows baseline and runtime-gated ConPTY. Windows 7 remains unverified. Pyright/Node and debugpy remain optional separate kits. No new archive or notices required by this design. Recheck licenses, hashes and package contents at release.

Treat project data, names, links and server replies as untrusted. Render plain text, bound lengths and sanitize control characters. Accept only validated local source files in captured roots or explicit project members. Reject remote, device, executable, project-opening and malformed targets before filesystem access. Recheck resolved ownership across reparse points and at navigation. Show external libraries as boundary labels, with explicit user-directed local source opening subject to validation. Generated files are tagged from metadata where known, excluded from automatic expansion by default. Never execute a build, import user code, run a workspace command, auto-install tools, widen query-driver access, change PATH, trust a project interpreter hint or upload sources. Existing language services retain their configured trust boundaries. Disable raw protocol logging by default and use disposable fixtures for traces.

| Risk or open decision | Recommended review decision |
| --- | --- |
| Global coverage is inherently uneven | Approve inventory plus labeled partial semantics and manual bounded enrichment. If complete indexing is required, pause for a separate feasibility decision. |
| C/C++ address uses inflate call graphs | Approve conservative reference/candidate treatment and a limited clangd extension trial. Default to independently validated evidence. Defer broader AST interpretation. |
| Closed documents, missing servers or databases | Use live sessions and returned items only initially. Require explicit source opening when necessary. Defer invisible document leases, generated databases and bulk providers. |
| Mixed-language links, protocols and overrides | Share a visual workspace, keep distinct semantic contexts. No invented FFI, binding or cross-language edges. Admit future providers only with site-level evidence. |
| Scope and cost | Review the first usable slice after M8.4. Keep organic layout, deeper enrichment and scale gates in the plan. Decide after measurement whether persistence or larger budgets justify added complexity. |
| Shared transport and tab hosting | Preserve the source host first. Keep all product semantic traffic off until isolation passes. Stop for review if either gate fails. |

## 12. Provisional implementation sequence

M8.1 approved at f6c52954cdf228afb8904bf315b7216682434cf9. The [phase-specific acceptance rules](M8_CONTRACT_TESTS.md#phase-specific-acceptance) govern all fixtures. Use supplied proofs only in M8.1. Stop after M8.1 for independent implementation review.

Each phase builds on the previous one. Require focused build/test evidence, a clean scoped diff and an updated decision log before advancing. The [execution prompt](M8_PROMPT.md) is authorized through M8.1 only.

| Phase | Deliverable | Acceptance gate |
| --- | --- | --- |
| M8.0 / M8.0.R · Feasibility and revision | Audit, probe record, revised contract, fixtures and draft prompt | Documentation only on m8-wip. Follow-up review approved M8.1 only. |
| M8.1 · Pure core | Capture M7 controls. Implement observations, context-scoped identities, proofs, coverage, snapshot queries and stable ordering without LCL or server traffic. | Exact [binding and traversal fixtures](M8_CONTRACT_TESTS.md) pass with shuffled inputs, origin removal, scope changes, cutoffs and independent proof revocation. Existing core checks stay green. |
| M8.2 · Structural Global only | Prototype sibling host, inventory, hierarchical layout, selection, fit, file search, groups, culling and source navigation. | Pass the [host controls](M8_CONTRACT_TESTS.md#native-host-and-release-controls), first-paint and unused budgets. Assert zero graph semantic actions, requests, capability changes, hidden bindings and semantic ingestion. Stop on invariant failure. |
| M8.3a · Mandatory isolation gate | Characterize and stress a test-only broker against the actual shared path. Record limits, ownership and callback order. | [All isolation checks](M8_CONTRACT_TESTS.md#isolation-gate) pass before product traffic. Require review of shared changes. If evidence is incomplete or isolation fails, stop for architecture review. |
| M8.3b · Narrow providers | Behind the closed production gate (decision of 2026-12-28) build scoped outlines, definitions, references and possible calls. Preserve complete continuations, site evidence and gaps. | Pinned controls, unsaved rebind, negative calls, cancellation and restart cases pass. Require a demonstrated validated direct-use subset per enabled provider. Never promote an unproven call. |
| M8.4 · Four-pillar checkpoint | Connect Global evidence, Local depth and filters, Impact, Trace, inspector, pins, source jumps, history and entry points. | Validate real direct witnesses. Explore four reported hops where available with visible confidence, show the disconnected frontier and navigate back with camera intact. Demonstrate candidate, partial, empty and unavailable results. Independent usability and accuracy review. |
| M8.5 · Broader discovery | Fair group batches, resolved includes, simple import hints and C++ inheritance trials. | Requalify traffic before widening. Demonstrate disconnected seeding, exact evidence, applicability, invalidation, bounded cost and reported recall. Record unresolved and deferred relationships. |
| M8.6 · Layout and scale | Organic force-directed layout alongside hierarchical, semantic zoom, interactive grouping, stable incremental placement, keyboard access and visual polish. | Both layouts pass deterministic geometry, hit, pin, contrast, DPI, light/dark and input checks. Meet separate correctness and responsiveness gates on all sizes. Advanced acceleration and persistent layout history may wait for measurement. |
| M8.7 · Stabilization and release review | Fix regressions, repeat performance and both full M0–M7 matrices, rebuild portable package, verify notices, SHA-256, offline portability, help, roadmap and handoff. | Publish evidence, skips, known gaps and audit dispositions. No promotion until independent implementation review and explicit approval. |

Visualize, Explore, Trace and Analyze impact remain required. Static analysis cannot guarantee exhaustive coverage across configurations, server-index convergence or runtime behavior. The isolation decision and cost of independent validation are open engineering questions. M8.0.R authorizes no production work.

M8.2 was accepted on 2026-12-23 at product commit `a9e3cab`. See its [handoff](M8_2_HANDOFF.md) and the [M8.3a baton](M8_3A_BATON.md). M8.3a was implemented and measured on 2026-12-24 at product commit `900b7bb`. **Its gate is closed** until an independent review of architecture and implementation. The alternatives and open decisions are in the [review material](M8_3A_REVIEW.md), the results in the [handoff](M8_3A_HANDOFF.md). Nothing in this document has been changed by them.

## M8.3a shared-server discovery policy

The broker retains the existing language-server ownership and closed production graph gate. Passive discovery admits bounded operations on known servers, rechecks observed cost before sending and reports deferred coverage. Workspace-wide searches require an explicitly initiated, bounded analysis batch. Foreground activity stops new submissions and invokes the existing cancellation and debt policy. An already-written request may continue remotely. See the [engineering results](M8_3A_PASSIVE_DISCOVERY_RESULTS.md) and [qualification proposal](M8_3A_PASSIVE_QUALIFICATION_PROPOSAL.md). Final acceptance remains subject to operator approval.
