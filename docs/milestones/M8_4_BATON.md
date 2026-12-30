# M8.4 · Baton

Exploring relationships in the Spiderweb: a map, the surroundings of a symbol, routes and impact. It uses the discovery engine of [M8.3b](M8_3B_BATON.md) under the rules of the [acceptance contract](M8_ACCEPTANCE.md).

**State on 2026-12-30:** all four modes work in the test build of the IDE with the real clangd and Pyright. **The production gate is closed:** ordinary builds contain no part of it. The [week of ordinary use](M8_3B_TRIAL.md) has not begun.

## Decisions of the operator, 2026-12-30

- M8.4 may be developed.
- `attack-c`: both outcomes of clangd are accepted. The exception is in [its truth](../../tests/lazarus/semantics/c-attack/truth.txt), for two calls and two questions. Everything else still fails.
- The conservative coverage of M8.3b is accepted. A missing relationship is better than a false one.
- The gate stays closed until the final approval.

## The modes

Open **View > Spiderweb** in the test build. *Show* chooses the mode.

| Mode | What it does |
| --- | --- |
| **Workspace map** | The files and groups as before, with the relationships between files drawn over them. A selected file or link fills the list below. |
| **Explore a symbol** | Users on the left, used symbols on the right, 1 to 6 steps for each side. *Expand* opens one symbol further, *Ask further* asks the language server about the shown symbols that were never asked. |
| **Trace a route** | The shortest routes between two symbols, up to three, in either direction. Cycles end. It says that a route follows the source text and that nobody knows whether a program runs that way. |
| **Analyze impact** | Potential dependents, direct and indirect, with their files. It says what was not asked, and that finding nobody does not make a change safe. |

- **Solid** is validated, **dashed** is reported and not validated, **dotted** is shown and never followed: outdated, contradicted or in a closed file. **+** marks a symbol that was not asked about yet.
- Only validated uses are followed, until *Follow unverified reports* is switched on.
- Back and Forward keep 50 views with their selection and camera. Links can be selected with the mouse or Space, arrows go to the next symbol, Enter opens the source, Ctrl+Enter expands.

## How it is built

- `SpiderExplore.pas` makes a view from a copy of what is known. It has no window, no server and no clock of its own. It uses the bounded walk of `SpiderWalk.pas`.
- `LclSpiderExplore.pas` is the panel. A thread makes the views from its own copy, so the UI thread only copies and paints.
- `SpiderDiscovery.pas` is still the only one that asks. The views add no server, no scheduler and no kind of request. *Ask further* asks about 6 symbols at once at most, one after another, and only when pressed.
- `LclSpiderweb.pas` paints both the structure and the views on the same canvas.
- A symbol belongs to a view only if the current outline has it at that place. After an edit, a symbol is found again only by a unique name and kind. **Only the focus moves, never the evidence.**
- Limits: 90 symbols, 280 with *Show more*, 300 links, 16 or 80 neighbours of one symbol, depth 6. What is left out is counted.

## Default against unverified reports

The contract asks for this comparison on one task: *who is affected if `scale` changes?* The function is in `shapes.cpp`; the true dependents are `area`, `summary`, `print_all` and `main`, in three files.

| | Default, validated only | With unverified reports |
| --- | --- | --- |
| Found | 0 of 4, "1 unverified relationship was left out" | 4 of 4, all marked as unverified |
| Extra | 0 | 0 |

So the default never misleads, and **across files it finds nothing.** Validated uses exist only inside one open file. For a real question about impact, the reports have to be switched on and read as reports.

## Verification

On the final source of this checkpoint, all passed:

| Check | Result |
| --- | --- |
| `test-ide-explore.ps1`, new: all modes in the IDE with the real servers | 0 failed |
| `test-ide-discovery.ps1`, `test-ide-views.ps1` | 0 failed |
| `test-discovery.ps1`, with the new parts `kept` and `views` | 13,927 checks |
| `test-discovery-live.ps1` | passed |
| Core, `EditorTests`, `spider-host`, `spider-python` | passed |
| `attack-c` with the recorded exception | passed, 0 of 52,297 false claims confirmed |
| Ordinary build | contains no discovery, no broker and no explorer |
| UI stalls | item 9 met for C++, 20 rounds: 0 stalls over 50 ms with more than 10 ms of discovery; 9 off, 13 on, all while resizing. C and Python were not measured. The bench mostly shows the map, not a large view of symbols |

- **The IDE test covers** selection and navigation by keyboard, links and their places, a route through a cycle, a route over three files, impact, an edit that moves a symbol, a rename, cancelling with a suspended clangd, and an exit with one. No server process is left.
- **An independent review** found ten defects, among them places that were counted twice, a summary that stayed from another direction, and a place taken over from an older text. All are corrected, most with a test. While correcting them another one was found: closed files that another program had changed were not marked as outdated in the views.
- **Not repeated:** latency and endurance, since neither scheduling nor requests have changed, and the other suites of `test-all.sh`. The corrections had no second review.

## Known limits

1. **Files that are not open** cannot be asked about, and no route goes through them.
2. **Validated uses come only from asking about the symbol that uses.** So users of a symbol are often dashed until *Ask further*.
3. *Analyze symbol at cursor* withdraws earlier validations, as in M8.3b. *Ask further* keeps them, until any text, setting or server changes.
4. Pins of a symbol are lost when its line changes. A renamed symbol is not guessed, the view then asks for a new one. The same happens after an edit in a file so large that its outline is only read for an analysis (64 KB in Python, 256 KB in C and C++).
5. Impact starts at a symbol, not at a whole file.
6. Links between files in closed groups are counted and not drawn.
7. The links of a view are not part of the memory account of the graph. They are bounded by the limits above.
8. The usability was checked by tests and screenshots, not by a person.

## Next

1. **The operator:** the week of ordinary use, for which the candidate of M8.3b is kept, see [the instructions](M8_3B_TRIAL.md). Using the views on a real project and saying what is unclear.
2. **Then M8.5,** when the operator starts it. The [roadmap](M8_ARCHITECTURE.md) names resolved includes, simple import hints and C++ inheritance. **First task:** resolved includes of the open files as relationships between files. They would also give the map and a later impact of files their first validated links across files. Validated *uses* across files are not on the roadmap, though impact lacks them most. That is a question for the operator.
3. The layout stays simple until M8.6.
