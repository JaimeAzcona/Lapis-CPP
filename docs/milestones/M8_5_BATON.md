# M8.5 · Spiderweb relationships

Started from `822eebe` on m8-wip. Test build only. [Acceptance](M8_ACCEPTANCE.md) and the [M8.3b trial](M8_3B_TRIAL.md) still apply. The trial has not started. No production approval.

## What a step means

- **Includes** goes from an open translation unit or header to the file clangd links at a literal directive. Validation requires the current unconditional directive, a unique whole answer at its exact range and independent agreement with a saved local file at the first quoted lookup path in the same live workspace. Other search paths and conditional links can only be reports. Macro and missing sites are gaps.
- **Imports** goes from Python source to a module file at an explicit import site. Pyright point resolution alone is a hint. Without independent verification of environment and lookup order it cannot validate a binding. A from-import names a supplier, without establishing which symbol or submodule the imported name denotes.
- **Inherits** goes from a derived C++ type to an immediate base. Validation needs direct hierarchy evidence, a matching base clause and a verified binding. Unsupported or ambiguous bindings stay reports or gaps.

Each walk follows one family. An indirect dependent requires separate steps. No step establishes execution, dispatch or the safety of a change.

## Include checkpoint · 18457f7 · 2026-12-30

The native test build asks clangd for `textDocument/documentLink` after an outline when the buffer suggests includes. It uses the existing broker, queue, reply, epoch, graph and walk limits. At most 128 directives are retained per document. Validation is restricted to exact saved root-level siblings open in the same session, using clangd's settings. Paths identify editor documents, not physical or build identities. Subdirectories, relative paths with components, angle and configured paths stay reports. Outside-root, macro, duplicate, missing and inactive sites contribute gaps. Closed targets are inspectable only. Old disk inputs require reopening the source. Filesystem aliases and changes beyond the watched root remain limitations.

Select a map file, choose **Explore from here** and switch **File symbols** to **Dependencies** (originally **Includes**). File trace and reverse impact use only includes. Only open endpoints can be followed. The map and evidence list separate file links from projected uses. Each retained view has a separate 16 MiB estimate and limit including file pairs, links and focus data. This excludes temporary worker scratch, shared outlines, history and the canvas overlay (300 links).

**Evidence** under this worktree's `third_party/out`:

- Native `IDE-semantics/devcpp.exe` SHA-256 `e781592cfee82ee72c15a30957db857d916645d92246e5171f14de58c9d02722`, screenshots in `ide-explore-1c90ac839faf46c694f2529a9df59f40`. `test-ide-explore.ps1` passed with real clangd and Pyright. The demo opens report.h from a closed target, validates main.cpp → report.h and finds two direct file dependents. Earlier failures exposed an LCL virtual row cache bug and test mode carry-over, both corrected. One intermittent symbol impact depth failure passed on the final run, cause unknown.
- Discovery suite 13,942 checks, then 9,478 focused checks after final UI and fixture changes. Large view 6,012 relationships, 161 nodes, 149 links, 134,070 estimated bytes, 281 ms on the worker. Large discovery tick 24.2 ms. Core passed 2,120 checks. Ordinary IDE build excluded discovery, proof, broker and explorer. Live c/cpp/py passed before review fixes. No new acceptance campaign, item 9 or large native rendering measurement yet.
- Independent review found stale dirty endpoints, case aliases and enrollment eviction risks, duplicate filename counts, self-include labels and incomplete accounting. Addressed with epoch rechecks, narrower admission, path-based counts and explicit view charges. The scripted suite includes disk, save, dirty-without-notification, rename, configuration, duplicate target and mixed endpoint cases.

## Cross-file uses · defer pending explicit authorization

clangd 23.1.7 agreed on the wrong function. Opening a separate program's definition of `thing` redirected both definition and outgoing calls to it with the same USR and ID. After closing and replacing an implementation, both answers still named its old place 800 ms after a watched-files change. Header language also changed identity. Pyright supplies locations and highlights without equivalent stable IDs, and references remain disabled. Reuse point, outline and AST checks only after establishing target membership, compatible translation-unit commands and linkage, unique declaration/definition mapping and freshness of every relevant input. Start with renewed open buffers. Closed indexes need independent content and dependency checks. The additional identity and invalidation work is outside this slice. Same-file rules stand.

## Python import checkpoint · 2026-12-30

- **Use** the Workspace Map or choose **Explore from here → Dependencies** on a file. **File symbols** still shows its contents. File Trace and Impact select imports for Python and includes for C/C++. Imports require **Follow unverified reports** in Trace and Impact. A file link never supplies a function step. Two import sites can have one dependent.
- **Discovery** uses the Python lexer, up to eight simple sites per open file within the 64 KiB passive bound and existing 256-question budget. It asks the existing Pyright for a definition at the final module component, never the alias. It accepts only one local file URI with a zero-width range at file start and matching module name or package initializer. No code runs. This is a report in Pyright's current context. Interpreter, order of roots, shadowing and re-exports are not independently verified. A from-import identifies the supplier only. For `from . import x` only an answer naming module x qualifies.
- **Limits** include complex, starred, multiline and multiple imports, dynamic code, non-ASCII identifiers, unsupported aliases and external modules. Missing, ambiguous, malformed and capped sites are gaps. A closed target is never followed. Disk changes can require reopening the source. Module hints cannot certify runtime loading.
- **Evidence** from Pyright 1.1.414 stdio included sibling and relative module locations at 0:0 and empty results on missing or out-of-context paths. The native demo checks `import supplier as local` and `from supplier import value as val`, typed evidence, one opt-in route and one potential importer. Independent review found that nested location data could be confused with an outer URI. Only a single flat Location is accepted now, with a scripted regression. Oversized sources receive a gap.
- **Scripted tests** passed 13,997 checks including 35 include and 34 import checks. An earlier full run caught an ordering dependency on a global disk change from the validation tests. The positive package case now opens its initializer and separately checks a closed, externally changed package. Large discovery tick 24.1 ms. The 6,012-relationship expanded view took 266 ms in the worker, 161 nodes, 149 links and 134,070 estimated bytes.
- **Final test build** `third_party/out/IDE-semantics/devcpp.exe` SHA-256 `31381bc618928d55cb0b1ee362079c5b2ae396d167a75ed38a5d40f02861ccaf`. `test-ide-explore.ps1` passed twice, including the final stricter reader. Screenshots in `third_party/out/ide-explore-17e0117e864a4c92be460837324fe07b`. Final exit with suspended clangd took 165 ms and left no server. `test-discovery-live.ps1` passed c/cpp/py with zero differences just before the stricter response shape check. The first standalone Pyright probe shut down too early and was repeated waiting for all replies.
- **Wording:** some generic no-route counts still say “symbol” for files. The map can show a projected use and a direct dependency as two overlapping arrows, which Space selects one after the other.

## C++ inheritance · 2027-01-02

**What is asked.** For each class with a base clause in an open C++ file: `prepareTypeHierarchy` at its name, `typeHierarchy/supertypes`, and a definition at every written base. For a base written by another name, `prepareTypeHierarchy` at that place as well. All through the existing broker, queue, epochs and graph, with clangd only. C has no such classes, and Pyright has no such request.

**What is validated.** Only a base in the same open `.cpp`, `.cc`, `.cxx` or `.c++` file as the class, when all of this agrees:

- clangd names it as a direct parent in the current syntax tree, at the same place as the definition of the written name
- the base clause in the text has it as a plain name, outside of conditions, macros and templates
- the current outline has both classes, and no open file is in doubt (unsaved, changed on the disk)
- names before `::` are declared in this file, since a header macro could be one of them
- no class or name of the same name depends on a condition, and neither does a `using namespace` or a namespace alias
- another name for the base leads to it in plain steps, all in this file

Everything else is a **report** with its reason (headers, bases in other files, templates, conditions) or a **gap** (no agreement, limits, files over 256 KiB).

**Known quirk of clangd 23.1.7.** When two open programs have a class of the same name, `supertypes` can name the class of the wrong file. The definition then disagrees, and the result is a gap.

**Limits.** 16 classes per file and 8 bases per class without the user, and 2,048 class names per file. Classes start at most 96 of the 256 questions, take half of a batch while others wait, and come after includes and imports. Explicit analysis of one class has no such share.

**In the IDE.** Choose **Inheritance** beside **Uses** in Explore, Trace and Analyze Impact. Edges say “derives from”. A walk stays in its family, so inheritance never supplies a step of a use, and the view says so when the other family has something. The map and the file view list both kinds separately. Overriding, containment and dynamic dispatch are not shown and not implied.

## Next action

Includes, imports and inheritance are implemented, and the independent review of all three is corrected. Still to do: the broader IDE and editor suites, item 9, latency under the added questions, and the closing report. Stop before M8.6. The M8.3b week of ordinary use and production approval remain outstanding.
