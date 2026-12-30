# M8.3b · Baton

Semantic discovery behind the closed production gate. The rules are in the [acceptance contract](M8_ACCEPTANCE.md). M8.3a is closed, but it was never qualified for performance, see the [closure record](M8_3A_CLOSURE.md).

**State on 2026-12-29:** one kind of relationship is validated, direct uses inside of one C, C++ or Python file. The code for C++ and Python had an independent review, which found real faults. They are corrected, see below. The automated acceptance runs on `cb9f5ac` are finished, see [the final candidate](#the-final-candidate-cb9f5ac). The week of ordinary use has not begun. The broker is simplified and the three defects of the audit are fixed. The discovery engine works against a scripted server and with the real clangd and Pyright. A test build of the IDE shows its reports. The ordinary build contains no part of it. The gate is closed.

## Defects of the audit

Each was first reproduced on the unchanged source of `b2829c2`.

| | Before | Now | Test |
| --- | --- | --- | --- |
| **H3** one late answer stopped every server until a reconnect | Another server's request ended as *unavailable* | Only the server that owes the answer waits. It is used again when the answer comes or the server restarts. A late answer is never published. | isolation `recovery`, discovery `faults`, `stuck` |
| **H4** any input ended an explicit analysis | Required by the old tests | Only *Cancel*, a finished analysis or a text change that makes its subject uncertain ends it. Typing, editor requests and a hidden graph make it wait. *Resume* asks only what is missing. | isolation `discovery`, discovery `interrupted`, `cancel` |
| **M3** a request made before the edited text was sent was refused for good | Ended as *deferred* | It waits until the server has the text. | isolation `unsent` |

## What was simplified in the broker

`SpiderBroker.pas` lost 268 lines and gained 117. `SpiderAnalysisPolicy.pas` (136 lines) is gone.

| Removed | Why it was not needed |
| --- | --- |
| Separate batches for deep analysis | They ended at any input, which was H4. An explicit request now just waits for its turn. |
| Cost classes for methods | A rest in proportion to the measured time does the same without a table that somebody must maintain. |
| Leases suspended for good, a global limit of owed answers | They caused H3. The server that owes an answer is held alone. |
| One request in all | One for each server and two in all. Servers are separate processes. The two do not include cancelled requests that a server still owes; the one for each server does. |

**Kept:** one outstanding request for each server, cancelled ones included; the editor first; fixed limits for queues, replies and stored items; rejection of anything asked about an older text; no additional process and no file-based cancellation of Pyright.

## The discovery engine

`Source/Lazarus/SpiderDiscovery.pas`.

- **By itself:** outlines of open files, then the definitions of the names they call. At most 64 names for each file and 256 questions until a text changes.
- **When the user asks about a symbol:** definition, references, possible callers and calls, one step deep.
- **Every relationship is a report of the server,** except the validated uses below. The tests check each stored fact.
- **What is missing is named:** refused, cut off, unanswered, unsupported and outdated.
- **After an edit** nothing from before is current. A running analysis begins again if its symbol can be found without doubt. Otherwise it ends as incomplete.
- **Answers are stored in steps of about 5 ms.** Before that, storing a large outline took 35–54 ms in one piece. Now the longest step is 18–25 ms, in a file of 246 KB with 1,201 functions.

## With the real servers

`tests/lazarus/test-discovery-live.ps1` asks about every marked place in the hand-written fixtures, as a user would.

| | C | C++ | Python |
| --- | --- | --- | --- |
| Outline, functions found | 28 of 28 | 46 of 46 | 40 of 40 |
| Definitions asked for, exact of wanted | 45 of 49 | 50 of 53 | 41 of 42 |
| Possible callers, exact of wanted | 38 of 38 | 46 of 48 | 18 of 26 |
| References, exact of wanted | 48 of 48 | 53 of 56 | not asked |
| Differences without a listed reason | 0 | 0 | 0 |

The listed reasons are in the `truth.txt` of each fixture. The servers also report relationships that do not exist, for example clangd counts the use of a method for its whole family of overrides. **That is why nothing here may be shown as more than a report.**

The six attack and blind fixtures were not used to correct the engine. The engine had no fault of its own in them, but the servers differ from the truth in places that nobody has listed. The test prints these and does not fail. One definition that was found by itself was wrong: clangd merges functions of the same name in two programs.

**Faults of the engine that only the real servers showed**, all corrected and now covered by the scripted server too:

- A symbol was stored at the start of its declaration, not at its name.
- A call inside an overload was taken for a call of that overload, so its references went to the wrong function.
- Callers of a function that Pyright calls a module, because it is imported by another name, were dropped.
- Calls that a server reports without a place were dropped without the right reason.
- **An answer that covers only a part of the project counted as complete**, for example without a project index. It is now a gap, also if the index is finished while the question runs. For Pyright it is always one: it does not report calls by another name of the function.

## In the IDE

Only in a build with `LAPIS_SPIDER_SEMANTICS`. A list below the graph shows the reports with their places and what is not fully known. *Analyze symbol at cursor*, *Cancel*, *Resume*, *Go to place* and *Go to target* work on it. Each row says whether it is validated. An analysis stays when the user goes to the source and back.

`tests/lazarus/test-ide-discovery.ps1` builds this IDE and drives it on a hidden desktop with both real servers. It passed five times in a row. With clangd suspended, typing went on after 62–105 ms (time until the test saw the change), Cancel worked, and the IDE closed within 150 ms and left no server.

It found that the status said "done" while the last answers were still missing. That is corrected.

## Independent review of `9210c14`

A reviewer who had not written the code read all of it and reported 12 findings. Nine were reproduced on that commit with the new tests `symbols`, `honest` and `many`. The table says so where one was not.

| | Finding | Now |
| --- | --- | --- |
| 1 | An answer that was half stored when the user asked about another symbol went into the new analysis. In the test, 960 uses of the wrong function | Dropped with the old analysis |
| 2 | After an edit, the status still said that every question was answered, even when the reports had been thrown away | Incomplete, with the reason. *Resume* asks again |
| 3 | More than 500 calls in the last item were cut without a word | A gap |
| 4 | The list stopped at 1,000 rows and showed the oldest | Current ones first, and it says how many are left out |
| 5 | A partial answer after an edit was called "not asked again" | The real reason |
| 6 | Open files beyond 64 were not mentioned | Counted, and a gap |
| 7 | Outgoing calls were taken as complete. The limit of clangd's references was judged by the editor's last search. Read in the code, not reproduced | Always a gap for Pyright and for clangd before 20. The graph's own answer is judged |
| 8 | A number that is none raised an error, again in every tick | The answer is dropped once and named |
| 9 | The list copied every stored fact at each refresh. Not reproduced as a delay | Copies only what it shows, 0.8 ms with 2,000 facts |
| 10 | All calls of a function in a closed file were refused if the server called it a module | Kept |
| 11 | Cancelled requests can add to the two in all | Intended, see above. Now written down |
| 12 | A call outside of the text was dropped without a word | A gap |

## Independent review of `d07e91c`

A second reviewer who had not written the code attacked the validation with the real servers. **It was wrong before:** 22 of 139 validated uses in C and C++ and 23 of 74 in Python were false, in sources written to deceive. The older fixtures had not shown this.

| | Finding | Now |
| --- | --- | --- |
| 1 | C, C++: a function that is only declared counted as defined, if its head had a brace, as in `Options o = {}` | The body itself is looked for |
| 2 | C, C++: another program changed an included file with an unusual name, such as `m.tbl`, and nobody noticed | Every file counts that a source can include |
| 3 | Python: private names mean something else inside of a class | Refused |
| 4 | Python: `import` or `case` in a class can bind the name of a method | Refused |
| 5 | Python: `self` can be bound again, and a method can be made static later | Refused |
| 6 | C++: braces in the type of the result or in the values of members counted as the body | Told apart |
| 7 | Python: a word before a quote was read as the prefix of a text | Only the real prefixes count |
| 8 | A read one byte behind the end of a file | Corrected |
| 9 | Giving a file to the server again could leave it closed if its text could not be read. Only read in the code | Reads first |

**The renewal** lost no text, version or diagnostics and did not loop, in edits, saves, crashes and closings at different moments. The probe is kept: `test-review-probe.ps1`. The corrections themselves were not reviewed by a second person.

## Closed files that another program changes

The practical test found it: `text.cpp` was closed, another program added four lines, and a new analysis led to the old line as if it were current. clangd keeps what it had when the file was open. Such reports are now shown as outdated, with the advice to open the file. Headers are not affected, since clangd reads them again.

## The final candidate `cb9f5ac`

Everything below ran on 2026-12-29 on this code, one after another on a quiet machine. Later commits change only documents and one test, which was run again and passed 44 checks.

| Item | Result |
| --- | --- |
| 3 Semantics | **0 false validated uses.** Fixtures: 161 of 218 true uses validated. Probe of the second review: 166 uses compared, 0 false. The same probe while files change and are given to the server again: 132 uses, 0 false, on the build just before the correction for closed files |
| 6 Resources | After 20 rounds +1.22 MiB, at most +2.31 in between, 5 allowed |
| 7 Natural latency | At most +1.2 ms at p95, 20 allowed. 97 pairs for each of 9 rows. 0 to 6 of the 97 commands met a graph request, so this says little about collisions |
| 8 Forced contention | 420 of 420 attempts met their request, none lost its result. The most that one added: C 32, C++ 35, Python 72 ms, 500 allowed |
| 9 UI | Met for all three, see the next table |
| 10 Progress | 20 of 20 different targets in each language, 60 analyses right. 24 interrupted analyses went on by themselves |
| 11 Shutdown | 60 of 60 exits, the longest 162 ms, 5,000 allowed, no server left |
| 12 Endurance | One hour of mixed work: 1,733 actions, 24 servers killed, 170 validated uses looked at, 0 failures. Private memory from 17.7 to 20.8 MiB, handles 465 to 453, the longest wait 140 ms. **The week of ordinary use has not begun** |

| Item 9, 20 rounds in each arm | C | C++ | Python |
| --- | --- | --- | --- |
| Stalls over 50 ms with more than 10 ms of discovery, 0 allowed | 0 | 0 | 0 |
| Stalls over 50 ms, off / on | 39 / 13 | 30 / 17 | 21 / 24 |
| Longest, off / on, ms | 86.0 / 66.2 | 96.7 / 76.0 | 88.8 / 77.3 |

- **A first run failed.** Before the correction C++ had five such stalls, mostly while resizing. The report pane is now placed once after a resize instead of at every step, and the list is painted only when a report has changed. The rule was not changed after any result.
- **Not explained:** all 54 stalls over 50 ms with discovery on. Discovery used at most 9.3 ms in any of them. Nearly all come while resizing, and come without discovery as well. That is a matter of the window itself, not of the server work.
- **The latency run had only one round,** which decides nothing for item 9. All its steps together had 8 stalls over 50 ms with discovery off and 5 with it on, those with at most 6.2 ms of discovery.
- **The tick of 63.4 ms** did not come again. With 24 busy processes beside it one tick took 89.5 ms for 2.2 ms of computing, so Windows giving the processor to others can produce it. Whether that was the cause then is not known.
- **Stalls in the older runs below were undercounted:** their watcher slept too long between two looks.

The suites: `test-review-probe.ps1` (Python needs `-Seconds 1800`), `test-practice.ps1 -Mode progress`, `memory` or `endure`, `test-exits.ps1`, `measure-discovery.ps1`.

### All regressions

`test-all.sh`: 31 of 32 suites passed, `methods` failed in two of its parts.

- **`discovery`: the test was out of date.** It expected an explicit request to be given up while the user is active. Since H4 was corrected such a request waits, and it did, for the whole hour that the test pretended. The test now checks that nothing is sent before the user has been idle, and that the answer comes then. Without the idle rule it fails.
- **`attack-c`: clangd's answer depends on the name of the folder.** Two programs of that fixture have a function `report`, and clangd takes both for one. Which body it names for both changes with the path. The truth lists only one of the two outcomes. The test programs of `60f9fb2` and of today were run in the same five folders: both passed in one and failed in the other four. So it is not a change of this work.
  - No false relationship passed the strict check in any run. The product never validates such a use, because it goes to another file, and the list warns about it.
  - It counted as failed on `cb9f5ac`, since only `semantics-c` was accepted then. **Accepted by the operator on 2026-12-30:** the truth now lists both outcomes, for the two calls `o1` and `t1` and the questions `definition` and `outgoing`, one or the other as a whole. Every other difference still fails.
- **This baton was wrong about the run of `60f9fb2`.** It said that only `semantics-c` had failed there. `discovery` had failed too, for the reason above.

## What it costs the editor, earlier runs

`tests/lazarus/measure-discovery.ps1` runs the real main form with the real servers, discovery on and off in pairs. Measured on `7c893e0`, 97 counted natural pairs and 30 forced attempts for each row.

| Added by discovery, p95 in ms | C | C++ | Python | Limit |
| --- | --- | --- | --- | --- |
| Definition | +0.5 | -0.8 | -5.6 | 20 |
| Completion | +3.0 | -1.5 | -11.3 | 20 |
| Diagnostics after an edit | -0.1 | -0.8 | +0.5 | 20 |
| Most that one forced attempt added | 44.4 | 29.8 | 58.9 | 500 |

- **Item 7, natural latency: met** on that commit. Only 1 to 3 of 97 commands in a row met a graph request, so this says little about collisions. Differences of a few milliseconds mean nothing.
- **Items 8 and 9 could not be decided** on that commit. The bench did not note which method a command met, and two stalls over 50 ms were longer than their control.

The bench then aimed at a named method, noted how much of each stall the graph used, and no longer gave the cold start to graph-on. Second run, on `18898c4`, 30 forced attempts for each method and server and 20 window rounds for each arm instead of 3:

| Forced contention, ms added | C | C++ | Python |
| --- | --- | --- | --- |
| Definition, p95 / most | 20.5 / 39.3 | 15.9 / 21.5 | 27.1 / 27.7 |
| References | 21.4 / 36.1 | 40.5 / 66.1 | not asked |
| Prepare call hierarchy | 20.7 / 35.7 | 21.8 / 23.2 | 28.5 / 42.1 |
| Incoming calls | 20.8 / 27.0 | 8.5 / 20.0 | 29.2 / 39.8 |
| Outgoing calls | 25.0 / 34.9 | 26.2 / 49.1 | 40.1 / 43.7 |

**Item 8: met** on that commit. 420 attempts met a request of the method, 5 more did not and are not counted. None lost its result, and the most that one added is 66.1 ms of the 500 allowed.

| Stalls over 50 ms, off / on | C | C++ | Python |
| --- | --- | --- | --- |
| Pan and zoom | 0 / 2 | 0 / 0 | 0 / 0 |
| Resize | 17 / 17 | 21 / 23 | 18 / 17 |
| Switch views | 0 / 0 | 0 / 1 | 0 / 0 |
| Open file | 4 / 0 | 6 / 1 | 11 / 4 |
| Typing | 0 / 0 | 0 / 0 | 0 / 0 |
| Longest | 69.8 / 114.1 | 83.5 / 84.9 | 95.8 / 82.0 |

**Item 9: still not met as written.** It compares the longest stall of each arm. If both arms stall now and then, graph-on has the longer one half of the time, whatever the graph does.

- **What speaks against the graph as the cause:** over all steps, 77 such stalls with it off and 65 with it on. In none of the steps above did the graph use more than 0.1 ms inside of a stall over 20 ms. (This said that the most anywhere was 5.1 ms. That was wrong: eight samples of that run have 17 to 40 ms of graph work, see the third run.)
- **What this does not cover:** painting the list of reports is not counted as work of the graph.
- **Resizing stalls for over 50 ms without discovery too.** That is a matter of M8.2, not of the server work.
- **For the operator:** a rule that can be decided would be "no stall over 50 ms in which the graph used more than 10 ms, and not clearly more such stalls than in graph-off". The contract has not been changed.

Third run, on `60f9fb2`, the current engine, with the same settings:

| Added by discovery, ms | C | C++ | Python | Limit |
| --- | --- | --- | --- | --- |
| Definition, p95 | -7.3 | -1.4 | +1.0 | 20 |
| Completion, p95 | -3.1 | -0.8 | -14.0 | 20 |
| Diagnostics, p95 | -1.1 | +0.6 | -0.0 | 20 |
| Most that one forced attempt added | 51.1 | 49.7 | 58.0 | 500 |
| Stalls over 50 ms, off / on | 24 / 21 | 17 / 32 | 27 / 30 | |
| Longest stall, off / on | 82.2 / 82.4 | 78.5 / 100.9 | 118.8 / 88.2 | |

- **Items 7 and 8: met** on that commit. 97 pairs for each natural row, 420 forced attempts that met their request and 5 that did not, no result lost. Again only 0 to 5 of 97 natural commands met a graph request.
- **Item 9: not met as written.** In some of its steps the longest stall over 50 ms is longer with discovery on, for example resizing in C++, 100.9 ms against 78.5. The graph used at most 0.1 ms inside of the stalls over 20 ms of those steps.
- **One tick of the engine took 63.4 ms,** once in the C run, while an analysis ran and nobody used the window. That is not one of the steps of item 9, but it is time of the graph itself. It did not come again in six more C runs with every part timed, one of them with all window rounds, where no tick took over 6.1 ms. Its cause is unknown.
- **Stalls over 50 ms in general:** 68 off and 83 on, with the second run 145 and 148. C++ has more with discovery on here, and had about as many in the second run.
- **Many samples have more than 10 and up to 40 ms of graph work** while the graph is shown, 144 in this run and 8 in the second. They are the update of the report list. In a timed run the slowest took 34 ms for about 1 ms of computing, so the native controls wait. It is not the new code: in four alternating runs of each, the build of `18898c4` had six of them and that of `60f9fb2` none. The run with five of them had about three times as many waits as most others, with discovery off as well.

## Test results of the first checkpoint

| Suite | Result |
| --- | --- |
| Isolation | 1,751 checks passed, twice |
| Transport | 58 tests, 723 checks passed |
| Pyright pauses | 83 checks passed. Diagnostics after at most 1,375 ms with the graph and 672 ms without |
| File watching | 387 checks passed |
| Passive policy | 29 checks passed |
| Discovery, scripted server | 4,293 checks passed with the gate closed, 4,292 with it open |
| Ordinary IDE | Builds, and contains no broker, lane or discovery code |

Two tests were corrected because they relied on the old scheduler. Neither correction loosens what the tests accept:

- **`admission`** cancelled a request that had not been sent, in some runs. Then nothing is owed and the server is free. The old broker suspended it all the same. The test now waits until the request has reached the server: 0 failures in 40 runs, before that 15 in 25.
- **`pacing`** expected a second 8 MiB request to start at once. The server rests about 2,000 ms after the first, which is just what the test skipped. It now waits for the start: 0 failures in 20 runs, before that 1 in 8.

## Test results of the current engine

`test-all.sh` on `039b72a`, whose code is that of `60f9fb2`. 30 of 32 suites passed at once.

| Suite | Result |
| --- | --- |
| Isolation | 1,751 checks passed |
| Passive policy, run apart | 29 checks passed |
| Transport | 58 tests, 723 checks passed |
| Pyright pauses | 83 checks passed |
| File watching | 387 checks passed |
| Editor, documents, Python, locations, IDE views, debugger | Passed |
| Discovery, scripted server | 7,897 checks passed |
| Discovery, real servers, C, C++ and Python | 0 differences without a listed reason. 30 of 31 uses validated in C, none false |
| Discovery in the IDE | Passed |
| Ordinary IDE | Contains no broker, lane or discovery code |
| Methods | **Failed**, `semantics-c`, see Open 5, and `discovery`, see [the final candidate](#all-regressions) |
| Campaign tool | **Failed** in this run. Its test was corrected afterwards: 61 checks passed, run alone |

**The test of the campaign tool was out of date.** On 2026-12-28, before this work, the tool began to copy the logs of the regressions, to call two more scripts and to ask for the hashes of a preparation. The small repository of its test knew nothing of that. Only the test was changed. The two scripts are replaced by stand-ins there, and the verifier has tests of its own. The [contract](M8_ACCEPTANCE.md) no longer uses this tool. `94aa2f9` said here that the test had passed when it had not.

## Open

1. **One unexplained transport failure.** "The lost reply can be that of a cancelled request" (`exact`) failed once in a full run. It did not fail again in 78 single runs, nor in 72 runs of a build from before this work. It uses no broker, and neither the client nor the test has changed. The cause is unknown.
2. **Pyright without pauses.** With neither the pause nor the rest rule it gave no diagnostics within 10 s. The product always uses both. The old starvation control was judged machine-dependent, but the effect is real.
3. **References in Python.** Pyright's `references` cannot be cancelled safely, so it is not asked for and shown as a gap.
4. **The graph hides the source.** Discovery only runs while the graph is visible, so it seldom meets editor work. Performance tests must force the contention.
5. **`semantics-c`: accepted by the operator as a limit of clangd,** see below. No longer a failure.
6. **Resizing the window stalls for over 50 ms,** with discovery and without. It belongs to the window, M8.2.
7. **Old diagnostics after a header is saved.** An analysis that has something to validate now makes clangd read the file again, and then they are new. Without one, the first two cases below should also leave old diagnostics in the editor, because clangd is not told of the change. That follows from the code and has not been tried. It is older than this work and not corrected.
8. **Python has few validated uses,** see the table below. Most methods belong to an object that is known only at run time.
9. **Any unsaved C or C++ file** stops validation in all others, since the server may read it. The list says so.
10. **Go to target into `builtins.pyi`** starts a second Pyright. Go to Implementation sometimes needed a second try in earlier runs, not in the last hour.
11. **Python names in files with characters beyond ASCII** are never validated, nor are methods of classes indented with tabs.
12. **Corrections after the second review** had no third review.
13. **`attack-c` depends on the path of its folder,** see [above](#all-regressions). The operator accepted both outcomes on 2026-12-30.
14. **One test of many open files** (`many`) once did not end in its 30 s while other measurements ran on the machine. Alone it passed three times, in about 9 s.

## The limit of clangd in `semantics-c`

Reproduced on 2026-12-29: `two.start > two.report @ t1` was not confirmed as a call while the index was on and the file of the target closed. The message was "undecided, a closed file, so its places may be old".

- **It is missing coverage, not a false relationship.** In that condition the strict check tried 1,143 false relationships: 1,085 rejected, 58 undecided, **none passed**. In no other condition did one pass.
- **How it is recorded:** one line in `tests/lazarus/semantics/c/truth.txt`, for this edge, this condition and this relation only. Any other difference and any false relationship still fails the suite. The suite passes with it, 24 checks.
- **What the user sees:** such a call goes to another file, so the product never validates it. Whenever clangd names something in another file, the list now ends with a notice that clangd takes functions with the same name in two programs for one and can name the wrong one there.

## The corrected semantic probe

Run once with real Pyright, 17 attempts and 3 to warm up: **all 20 places confirmed, none rejected.** Before, steps of five could reach only four of them, and each attempt forgot what the last one had confirmed.

- **The field `unique_confirmed` of a row is still 0,** because it counts only while the attempt is timed, and the answers came before. The list in `qual_fixture_lines` is the one to read.
- **It says nothing about variety.** All 20 places name the same method. The fixtures in `tests/lazarus/semantics` are for that.

## Validated uses in C, C++ and Python

"This function names that one", never "it calls it". Only in an analysis that the user started, only inside of one open file. `SpiderDiscovery.pas` compares the answers, `SpiderProof.pas` reads the text, and the text can only refuse. All of this must hold:

1. The outgoing calls of the function name the target at the place, in an answer that is whole.
2. The definition at the place is that target and nothing else.
3. The server finds the same symbol, with the same number, at the target itself.
4. The outline of the current text has the function around the place, and the target once with a body.
5. The text has the target's name at the place, outside of the head of the function. Neither name is a macro of the file, and none of the three places is inside of `#if`, a comment, a text or a directive.
6. For C and C++: no other file has changed on disk since the server was given this one, no other open file is unsaved, Python files aside, and no text has changed since the analysis began.

**C++ needs a third witness.** clangd's syntax tree must have an expression at exactly this name that names a function. That refuses constructors, operators and names in templates that are settled only when the template is used. Overloads are told apart by clangd's number. A virtual method means the one of the static type.

**Python has no numbers,** so rules 3 and 4 are weaker there and these come instead:

- Pyright's marks for the target must cover every place of its name in the file, and none may bind it again. Code that Pyright takes for unreachable has no marks, so a binding there is refused, too.
- Refused as well: a decorated target, `import *`, and files with `globals`, `setattr`, `exec` and the like.
- A method counts only as `self.name()` in a method of the class that defines it, and only if that first parameter is surely not bound again.
- Private names (`__name`) are refused where Python changes them. So is a name that an import or a pattern in the class binds, too.
- What other files replace at run time is not looked at. The status line says so.

Two or three more questions for each place, at most 64 places in one analysis. What fails stays a report, and the list names how many were refused and why the first one was. Each analysis withdraws what the last one validated.

**A C or C++ file no longer has to be closed and opened again** after another file was saved. When an analysis finds something to validate in a file that the server read before that change, it closes and opens the file for the server only, with the text of the editor, and begins anew. This happens at most three times for one command, only when the server owes no answer, and not if it could not help, as with an unsaved header. Otherwise the use is refused with the reason, as before.

| Real servers | True uses inside of one file | Validated | False | Refused by the strict check of M8.3a |
| --- | --- | --- | --- | --- |
| C | 31 | 30 | **0** | 0 |
| C, made to deceive | 19 | 18 | **0** | 0 |
| C, blind once | 39 | 35 | **0** | 0 |
| C++ | 19 | 18 | **0** | 0 |
| C++, made to deceive | 25 | 19 | **0** | 0 |
| C++, blind once | 34 | 28 | **0** | 0 |
| Python | 8 | 2 | **0** | 0 |
| Python, made to deceive | 11 | 0 | **0** | 0 |
| Python, blind once | 16 | 5 | **0** | 2 left open |
| Python, the same with changes | 16 | 6 | **0** | 0 |

The two left open are true. The strict check stops there because another file sets an attribute with the same name. These files did not change during the test, see below. All rows are from the final candidate. The review cost one true use in C++, which is now a report again.

- **The six that are not validated in C:** functions made or named by a macro, one in an attribute, one under `#if`, and two in a function that returns a pointer to a function.
- **The fixtures are small,** and the last version was written after all three had been seen once. The faults it corrected were lost uses, not false ones.
- **Tests that the check itself works:** each of 15 safeguards was switched off in turn, and a test failed every time.
- **Two faults found on the way:** a use stayed validated after a later analysis had refused it, and in a second file nothing was validated.

**`4a24b43` could show false ones.** The table says nothing about files that change, and the independent review went there. With real clangd it got a false use in four ways, all through an included file that defines a macro:

| How | Before | Now |
| --- | --- | --- |
| A header of another folder is saved. It belongs to another clangd, and this one is not told. | False, and stays | Refused, with the reason |
| An included file with a name that no server handles, such as `.tbl`, is saved. | False, and stays | Refused, with the reason |
| A header is saved, and clangd goes on answering from the old one for seconds. | False until the next change | Refused, with the reason |
| An open `.c` that is included is not saved. | False | Refused, with the reason |
| An open file without a server becomes unsaved after the analysis. | Stays validated | Withdrawn |

All answers of the server agree in these cases, because all are old. So rule 6 does not rely on what clangd says about its state. The review's own cases were run again with the correction, and none is validated. It also found that the text check accepted comments and texts, and missed directives that a backslash splits. Both are corrected. Among about 30 kinds of difficult C in a single file it found no false one.

**What it does not cover:**

- **It holds for the settings that clangd uses** for the file, and the list says "with its settings". Whether they are those of the build is not checked.
- **A file that another program changes outside of the project's folder** is not noticed.

## Before production

Every item of the [gate](M8_ACCEPTANCE.md#the-gate) on one commit, then the operator's approval. On `cb9f5ac`:

| Item | State |
| --- | --- |
| 1 Regression | All but `attack-c`, where clangd's answer depends on the path of the folder. The operator accepted that on 2026-12-30. The other failure was an old test, corrected |
| 2 Right build | Met. The ordinary build contains no part of it |
| 3 Semantics | No false validated use. **Not met word for word:** not every expected definition is found; those missing have a listed reason. The operator accepted this conservative coverage on 2026-12-30: a missing relationship is better than a false one |
| 4 Freshness | Covered by the scripted server, the live probe with changing files and the hour of mixed work |
| 5 Faults | Covered by the scripted server, a suspended clangd and 24 killed servers |
| 6 Resources | Met |
| 7 Natural latency | Met |
| 8 Forced contention | Met |
| 9 UI | Met by the revised rule |
| 10 Progress | Met |
| 11 Shutdown | Met |
| 12 Endurance | The hour passed. **The week is open,** see [the instructions](M8_3B_TRIAL.md) |

**Next:** the operator's week, then the decision on the gate. Development goes on in [M8.4](M8_4_BATON.md), which does not change this candidate.

Related: [branch reconciliation plan](BRANCH_RECONCILIATION.md).
