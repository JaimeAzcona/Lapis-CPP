# M8.5 · Spiderweb relationships

Started from `822eebe` on m8-wip. Test build only. [Acceptance](M8_ACCEPTANCE.md) and the [M8.3b trial](M8_3B_TRIAL.md) still apply. The trial has not started. No production approval.

## What a step means

- **Includes** goes from an open translation unit or header to the file clangd links at a literal directive. Validation requires the current unconditional directive, a unique whole answer at its exact range and independent agreement with a saved local file at the first quoted lookup path in the same live workspace. Other search paths and conditional links can only be reports. Macro and missing sites are gaps.
- **Imports** goes from Python source to a module file at an explicit import site. Pyright point resolution alone is a hint. Without independent verification of environment and lookup order it cannot validate a binding. A from-import names a supplier, without establishing which symbol or submodule the imported name denotes.
- **Inherits** goes from a derived C++ type to an immediate base. Validation needs direct hierarchy evidence, a matching base clause and a verified binding. Unsupported or ambiguous bindings stay reports or gaps.

Each walk follows one family. An indirect dependent requires separate steps. No step establishes execution, dispatch or the safety of a change.

## Include checkpoint · 2026-12-30

The native test build asks clangd for `textDocument/documentLink` after an outline when the buffer suggests includes. It uses the existing broker, queue, reply, epoch, graph and walk limits. At most 128 directives are retained per document. Validation is restricted to exact saved root-level siblings open in the same session, using clangd's settings. Paths identify editor documents, not physical or build identities. Subdirectories, relative paths with components, angle and configured paths stay reports. Outside-root, macro, duplicate, missing and inactive sites contribute gaps. Closed targets are inspectable only. Old disk inputs require reopening the source. Filesystem aliases and changes beyond the watched root remain limitations.

Select a map file, choose **Explore from here** and switch **File symbols** to **Includes**. File trace and reverse impact use only includes. Only open endpoints can be followed. The map and evidence list separate file links from projected uses. Each retained view has a separate 16 MiB estimate and limit including file pairs, links and focus data. This excludes temporary worker scratch, shared outlines, history and the canvas overlay (300 links).

**Evidence** under this worktree's `third_party/out`:

- Native `IDE-semantics/devcpp.exe` SHA-256 `e781592cfee82ee72c15a30957db857d916645d92246e5171f14de58c9d02722`, screenshots in `ide-explore-1c90ac839faf46c694f2529a9df59f40`. `test-ide-explore.ps1` passed with real clangd and Pyright. The demo opens report.h from a closed target, validates main.cpp → report.h and finds two direct file dependents. Earlier failures exposed an LCL virtual row cache bug and test mode carry-over, both corrected. One intermittent symbol impact depth failure passed on the final run, cause unknown.
- Discovery suite 13,942 checks, then 9,478 focused checks after final UI and fixture changes. Large view 6,012 relationships, 161 nodes, 149 links, 134,070 estimated bytes, 281 ms on the worker. Large discovery tick 24.2 ms. Core passed 2,120 checks. Ordinary IDE build excluded discovery, proof, broker and explorer. Live c/cpp/py passed before review fixes. No new acceptance campaign, item 9 or large native rendering measurement yet.
- Independent review found stale dirty endpoints, case aliases and enrollment eviction risks, duplicate filename counts, self-include labels and incomplete accounting. Addressed with epoch rechecks, narrower admission, path-based counts and explicit view charges. The scripted suite includes disk, save, dirty-without-notification, rename, configuration, duplicate target and mixed endpoint cases.

## Cross-file uses · defer pending explicit authorization

clangd 23.1.7 agreed on the wrong function. Opening a separate program's definition of `thing` redirected both definition and outgoing calls to it with the same USR and ID. After closing and replacing an implementation, both answers still named its old place 800 ms after a watched-files change. Header language also changed identity. Pyright supplies locations and highlights without equivalent stable IDs, and references remain disabled. Reuse point, outline and AST checks only after establishing target membership, compatible translation-unit commands and linkage, unique declaration/definition mapping and freshness of every relevant input. Start with renewed open buffers. Closed indexes need independent content and dependency checks. The additional identity and invalidation work is outside this slice. Same-file rules stand.

## Next action

Probe Pyright module-token definitions in real package fixtures. Add simple import hints, then trial direct C++ inheritance, review and run integrated regressions. M8.5 is incomplete.
