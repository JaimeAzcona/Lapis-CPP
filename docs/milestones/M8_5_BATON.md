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

## Integrated verification · 2027-01-02

Code `647b583`, unless a row names something else. Real clangd 23.1.7 and Pyright 1.1.414, IDE on a hidden desktop.

| Check | Result |
| --- | --- |
| Discovery suite, scripted servers | passed, 15,360 checks, 874 of them about base classes and 475 about the text of base clauses |
| The same with the server left open (`-Open`) | passed, 15,361 checks |
| Real servers, `test-discovery-live.ps1` | base classes, C, C++ and Python passed on the final code with no difference. The attack and blind parts passed just before the last correction, which only concerns C++ aliases, with the differences known from M8.4 and no wrong definition |
| `test-ide-explore.ps1`, the demo below | passed, 96 checks |
| Editor, documents, language guards, hosts, Python, recovery, diagnostics, debugging, views, locations, file watching, transport, discovery in the IDE, Pyright pauses | all passed |
| Practice: progress and memory | passed, 20 of 20 targets for each server |
| Methods engine: `scan`, `attack-cpp`, `attack-py` | passed. `spoiled` was cut off by a time limit of the operator script after its C++ part had passed |
| Exits with idle, busy and suspended servers | passed, 20 of each, at most 185 ms against the limit of 5 s, no process left |
| Core build and tests | passed, 1,793 and 2,223 checks |
| Ordinary IDE build | has no broker, lane, discovery, explorer, text proof or “derives from” in it. The name of the capability `typeHierarchy` is there, but nothing asks for it. SHA-256 `e918f41b75988e5db878786dfcd33737a0e53e1e4e032eca86eb568e1cced9aa` |

**Demo.** A project of 10 files in C, C++ and Python. Includes, imports and base classes are each shown in the map, explored, traced and used for the impact. For Animal the impact finds Bird and Dog directly and Duck indirectly. An edit makes the old lines disappear. Screenshots in `third_party/out/ide-explore-ec634b767b17498b8e6f3edf7ad656cd`, test build SHA-256 `a4d0409de33acb7e021d8c16af538fac16789277e001e1b910a8ebf9abfb0eb5`.

**Item 9**, 20 rounds in each arm, met for all three. No stall over 50 ms had more than 10 ms of discovery in it.

| Server | Stalls over 50 ms off / on | By chance | Longest on |
| --- | --- | --- | --- |
| clangd, C++ | 8 / 15 | 10.8% | 64.5 ms |
| clangd, C | 12 / 7 | 92.6% | 66.0 ms |
| Pyright | 12 / 4 | 99.6% | 63.6 ms |

The difference for C++ is above 5 stalls and 1.2 times, but chance gives it more often than the accepted 5%. All 15 are resizing (13) or pan and zoom (2), with at most 3.4 ms of discovery. Their cause was not found, so they count as unexplained.

**Natural latency**, 100 pairs, limit 20 ms, and **forced contention**, 30 attempts for each method, limit 500 ms:

| Server | Added p95: definition / completion / diagnostics | Most added when forced |
| --- | --- | --- |
| clangd, C++ | -1.0 / -3.2 / +0.7 ms | 32.4 ms, at `typeHierarchy/supertypes` |
| clangd, C | +0.7 / -5.3 / 0.0 ms | 29.1 ms, at `textDocument/definition` |
| Pyright | -2.9 / -20.3 / -2.7 ms | 61.4 ms, at `textDocument/definition` |

The first three of 100 pairs warm up and do not count, so each row has 97. An attempt counts only with the expected definition, completion or diagnostic in the editor, and none ran into its time limit.

Stalls over 50 ms in these runs, off / on: C++ 5 / 2, C 1 / 0, Python 4 / 5. The longest with discovery on was 56.2 ms, with no discovery in it. The most discovery in one of them was 9.6 ms.

**Machine.** A recorder took CPU, network, disk and free memory every 30 s. Over two hours it saw a median of 3% and at most 13% CPU, no download (at most 268 KB/s, once), next to no disk traffic and at least 4.4 GB free. Nothing had to be thrown away.

**Rendering.** 280 symbols with 279 links take 8.6 ms per picture, at most 11.4 ms. The longest wait was 35.8 ms for pan and zoom, 16.7 ms for switching and 25 ms for making the view. Making a view around a symbol with 320 links took 42.3 ms once, nearly all of it discovery, so there is little room left up to 50 ms. Resizing takes longest, but not because of the symbols: 74.2 ms with the large view and 53.6 ms without it in this run, 59.7 and 74.7 ms in the run before. At most 2.2 ms of these stalls was discovery.

**Memory.** Two retained views have at most 16 MiB each by their estimate, and the graph store 24 MiB. History keeps 50 queries, below 300 KB. The worker needs up to 9.9 MB for a moment at 12,000 relationships, and the class names of 64 full files up to about 9 MB. Both are outside of the limit of the views.

**The depth failure of the symbol impact** did not come back in any run. Likely, but not confirmed: the test counted its tries instead of the time. It now has a deadline of 60 s, and a failure leaves a picture and the state of the view.

## Independent review

One reviewer read all three families, with own probes against clangd. No false validated base was found with the flags that clangd gets today. Corrected, each with a regression test:

1. A validated base stayed validated after a new analysis while another open file was in doubt. A mutation check shows that the test finds the old fault.
2. Aliases and namespaces that depend on conditions or macros could pass as plain. They are reports now, and so are names before `::` that this file does not declare.
3. Includes and uses waited behind class questions. With 16 classes per file the first include came after 25.6 s, now 1.6 s.
4. Files over 256 KiB had no bases and did not say so. They have a gap now.
5. The reader of base clauses took 1.65 s in the worst case, now 25 ms.

Nobody reviewed the corrections again. They have the tests and the suites above.

## Remaining risks

- The text check cannot see a condition, a macro or a `using namespace` inside of a header. A validated base is true for the flags clangd has now, not for every configuration.
- Two open programs with classes of the same name lose bases to gaps. Most bases in real projects are in headers, so they are reports.
- Python imports are never validated, and a closed file is never followed.
- Passive questions end at 256 until a text changes. A large workspace stays incomplete, which the view says.
- Lone CR line ends were not tested in base clauses.
- Not run: the full campaign of M8.3 with its isolation build, `test-release-projects`, the long practice run and `test-terminal.ps1`, which takes the real keyboard.

## Next action

M8.5 is complete as engineering. Wait for the operator's authorization before M8.6. The M8.3b week of ordinary use has not happened, its candidate `third_party/out/SpiderPreview-M8.3b` stays as it is, production semantic discovery stays disabled, and there is no production approval.
