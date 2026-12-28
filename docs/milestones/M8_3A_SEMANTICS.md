# M8.3a · What the language servers really report

Checked on 2026-12-25 with clangd 23.1.7, Pyright 1.1.414 and Python 3.14.3. This is test code only. Nothing in `Source` changed, the isolation gate stays closed, and M8.3b is not started.

**Result:** no planned method alone gives exact edges. The method for calls also reports edges that do not exist, in all three languages. A stricter check lets none of the false edges we tried through. It can now also confirm that a place **calls** a symbol, for most but not all calls. Everything else stays open, and the answer says so.

The first version of the check was wrong. An audit wrote sources made to deceive the servers, and 15 false edges passed it: 1 in C, 4 in C++ and 10 in Python. The numbers below are from the corrected check.

**"0 false edges" is no general proof.** The corrected check was written after its author had seen the sources that deceived the old one, and it was changed until these tests passed. Then another reviewer wrote three projects without having read the check, and fixed the truths before the first run. Again no false edge passed. This makes the claim stronger, but four small projects are still no proof for others.

### The blind test

One run with all files open. After it, one Python project was changed in two lines, to see what the losses come from.

| Project | True edges | Reported | Pass | As a call | False edges passed |
|---|---|---|---|---|---|
| C | 62 | 60 | 52 | 41 of 49 | **0** |
| C++ | 77 | 76 | 70 | 60 of 68 | **0** |
| Python | 63 | 51 | **25** | **9 of 46** | **0** |
| Python, two lines changed | 62 | 51 | 44 | 27 of 46 | **0** |

- **Python loses most of its edges to two ordinary habits.** `from x import *` makes every imported name in the file undecided. An attribute with the name of a function, here `self.count = 3`, does the same for that function in the whole project. Both are refused on purpose.
- No use passed as a call. About 400,000 made-up claims were refused.
- The test found one **silent gap**: `actions[which](1)` in Python was not mentioned at all. It is mentioned now, see [Empty answers](#empty-answers).
- **The projects are blind no longer.** They are now `c-blind`, `cpp-blind`, `py-blind` and `py-variant`, and later changes were made with them in view. The variant was never blind. A new blind test needs new sources.

## How it is tested

- `tests/lazarus/semantics` holds one small project per language and a `truth.txt`, written by hand from the language rules. It lists every call and use with its exact place, and tempting non-edges.
- The reply is compared with the truth as a set. A difference passes only if it is listed as a known gap with a reason. A listed gap that no longer occurs fails too.
- `c-attack`, `cpp-attack` and `py-attack` are the same with sources made to deceive the servers.
- `c-blind`, `cpp-blind`, `py-blind` and `py-variant` are the projects of the blind test, with their gaps listed since.
- `check_truth.py` compares the hand-written truths with what clang compiles and with a traced run of Python. It also changes each edge once and expects to be refused. All 1,244 changed truths were refused. It needs Python 3.12 or newer.
- Imports, and calls without a place in the text, are not counted as edges. Destructors at the end of a block are an example.

```
powershell -File tests/lazarus/test-methods.ps1 -Only truth,semantics-c,semantics-cpp,semantics-py,attack-c,attack-cpp,attack-py,blind-c,blind-cpp,blind-py,blind-variant,spoiled
```

The complete run took 1 h 40 min on a busy computer, before the blind projects were added. It ends with code 1 on any difference. The compiler and the traced run are only for the tests. They are no method for the product.

## What each method gives

The first three projects, all files open, no index. "Gaps" counts single differences, so a wrong target counts as one extra and one missing edge.

| Language | Method | Exact | Known gaps | Verdict |
|---|---|---|---|---|
| C | Outline | 33 | 1 | Usable. Declarations inside functions are missing |
| C | Prepare | 28 | 0 | Exact |
| C | Definition | 45 | 11 | Not alone. It answers for words in comments, inactive code and dropped macro arguments |
| C | Outgoing | 38 | 10 | Not alone. It reports each naming as a call |
| C | Incoming | 38 | 12 | Not alone. As outgoing, and variables appear as callers |
| C++ | Outline | 59 | 0 | Exact for functions |
| C++ | Prepare | 46 | 0 | Exact |
| C++ | Definition | 53 | 9 | Not alone. At a constructor it gives the object or the class, in templates it guesses |
| C++ | Outgoing | 47 | 10 | Not alone. As in C, and virtual calls look like direct ones |
| C++ | Incoming | 47 | 16 | Not alone. Calls of a method also count for the methods that override it |
| Python | Outline | 42 | 2 | Usable. Of functions with the same name only the last is there |
| Python | Prepare | 38 | 4 | Usable, with the same limit |
| Python | Definition | 41 | 7 | Not alone. It gives all functions of the same name |
| Python | Outgoing | 28 | 14 | Not alone. Calls of nested functions count for the outer one too, calls through variables are missing |
| Python | Incoming | – | – | Not asked. Pyright may not be sent it |

Handled exactly: overloads, templates and their specializations, namespaces and `using`, lookup by argument type, inherited members, lambdas, equal names in other classes, static functions of the same name, import aliases and re-exports.

## False edges that two agreeing answers do not stop

Outgoing calls and definition name the same wrong target in these cases. Agreement is therefore not enough, which also applies to `Agreed` in `TDiscovery`.

| Case | Found | Now |
|---|---|---|
| **Two C programs in one project** that both have `report()` | clangd merges them. A call in one program leads to the other | Undecided if a second body exists, or if the name is in a file the server does not explain |
| **A closed file changed on disk** | The server is not told, and gives old places. 8 false edges passed in C, 17 in C++ and 19 in Python | Undecided. For clangd the target's file must be open. For Python it must be unchanged since the server started |
| **A default value** such as `f(int v = g())` | Both servers name `f` as the caller | Undecided if the place is not clearly in the body |
| An unsaved header | Known from the earlier work | Undecided |

The table records the earlier unnotified-change experiment. The product watches external changes, see [I13](M8_3A_REMEDIATION.md#files-that-other-programs-change-i13). The current functional harness pumps the same one-second file-change drain as the IDE. Its disk regression captures genuine claims before changing a closed file, waits for the watched change to drain, and checks that old or relabelled claims cannot pass. It also checks fresh replies for false claims. The test does not require a server to keep returning stale results.

### Found by the audit

Each of these passed the first version of the check. In each both answers agree.

| Language | Case | Now |
|---|---|---|
| C | Two programs whose `report()` is made by a macro | Undecided, a body that a macro makes counts too |
| C++ | A call in `noexcept(...)`, in `decltype(...)` after `->`, or in a default value of `int (f)(...)` | Undecided, the head is read to its end |
| C++ | A call in a template whose arguments depend on the type. An instance may call another function | Undecided, the syntax tree does not name a function there |
| Python | A nested function or a method that is defined twice. The outline has only the last | Undecided if a `def` in between is not in the outline |
| Python | `replaced = other` after `def replaced`, also in a class | Undecided unless the name is bound once |
| Python | `try` / `except ImportError`, `if TYPE_CHECKING` / `else`, a `def` in `if` / `else` | Undecided. The server leaves out bindings in branches it takes for dead, so the text is searched for them |
| All | An old index that moves the target. Not seen in a real run, only made for the test | Undecided. The server must find the target at its place |

## The check for an edge

`SemanticProof.pas`. All of this must hold for a **use**:

1. The reply was complete and belongs to the current revision, and both files still have the same text.
2. The place is in the body of the caller, not in a function nested in it.
3. The caller's outgoing calls contain this target at this place, compared by file and position, and with the same name.
4. The definition at the place is this one target.
5. The server finds a function of this name at the place of the target. For clangd it must also have the same symbol number, because an overload may stand at the old place.
6. Python: the name is bound once, followed through at most eight imports to the target (`SemanticBinding.pas`).
7. C++: the syntax tree names a settled function there (`SemanticAst.pas`).
8. None of the cases in the tables above applies.

A **call** needs more:

- **C and C++:** in the tree of clangd, the name is what a call node calls, and everything around it is on a list of plain nodes. A method must not be virtual, unless its class is named as in `Base::run()`.
- **Python:** Pyright reports it, and it is not in a lambda or an annotation, not a method of an object, and not a function with a decorator.

Text is used only to refuse an edge, to find where to ask next, and to say where a gap is. It never accepts one. The files hold two small readers of text for this, one for the head of a C or C++ function and one for strings, comments and brackets in Python.

| All files open | True edges reported | Pass | As a call | False edges tried | Passed |
|---|---|---|---|---|---|
| C | 47 | 42 | 34 of 39 | 41,108 | **0** |
| C++ | 54 | 48 | 38 of 47 | 90,897 | **0** |
| Python | 34 | 28 | 16 of 27 | 69,736 | **0** |
| C, made to deceive | 75 | 71 | 43 of 53 | 52,355 | **0** |
| C++, made to deceive | 82 | 60 | 33 of 59 | 153,297 | **0** |
| Python, made to deceive | 57 | 42 | 32 of 47 | 222,418 | **0** |
| C, blind once | 60 | 52 | 41 of 49 | 68,896 | **0** |
| C++, blind once | 76 | 70 | 60 of 68 | 163,106 | **0** |
| Python, blind once | 51 | 25 | 9 of 46 | 170,906 | **0** |
| Python, two lines changed | 51 | 44 | 27 of 46 | 170,237 | **0** |

- **The first version of the check on the same sources**, before lines for calls without a name were added to them, let through 63, 52 and 48 true edges of the three projects made to deceive, and 1, 4 and 10 false ones. The new one loses 1, 2 and 7 true edges there, and 1 in the old Python project.
- **Most of the false edges are combinations** of every caller, target and marked place in the project, and most of them fail at the first comparison. The number says little. What counts are the cases that were made to deceive.
- **True edges that do not pass** are listed with their reasons in each `truth.txt`: calls made by macros, equal names in two programs, constructors, a `using` declaration beside the function, virtual methods that are overridden, repeated function names, names in strings, and library functions.
- **Bad answers:** each method was also made to fail in each way a request can end, and each discovery was stopped after every number of requests. No false edge passed, and every lost result came with a new gap.

## What tells a call from a use

| Request | Result |
|---|---|
| `textDocument/ast` (clangd) | **Reliable.** Shows the called name, and `sizeof`, `noexcept`, `decltype`, `typeid`, constants and lambdas around it. One request for each function, 58 to 131 bytes of reply for each byte of text. Functions over 13,000 bytes are not asked. Very deep ones exceed the JSON limit and stay a use |
| Semantic tokens (clangd) | Only for "virtual", which is right also at the call. It says nothing for operators and destructors. One request for each file, about 1.5 bytes for each byte of text |
| `documentHighlight` (Pyright) | Shows where a name is bound, also in closed files, but leaves out branches it takes for dead. One request for each step to the target |
| `documentHighlight` (clangd) | Does not help, all places have the same kind |
| Signature help, hover, inlay hints, selection range | Do not help. They are the same for a call and a use, or depend on the brackets in the text |
| Place ranges in outgoing calls | Do not help. clangd reports each naming, Pyright reports properties and annotations too |

The compiler and Python's `ast` could settle more, but for the product they would be a second index. That is for the operator to decide.

## Aliases, re-exports and nested scopes

| Case | Result |
|---|---|
| Python `import x as y`, `from x import a as b`, a chain of re-exports | Passes, also as a call, while each step binds the name once |
| Python `from x import *` | Undecided. The server does not show the binding |
| Python `alias = target` | The server names the variable, not the function. No edge |
| Python nested function or class with a name of its own | Passes |
| Python nested functions or methods of one name in one scope | Undecided |
| Python `global` and `nonlocal` that bind a name anew | Undecided |
| C++ namespace alias | Passes |
| C++ `using` declaration that names a function | Undecided. The definition gives two targets |
| C++ class alias before a constructor | Undecided. The definition is the class |
| C++ code in a method of a local class | Refused. The outline does not have the method |
| C++ code in a lambda | Counts for the function around it, and only as a use. Undecided in a generic lambda |

## Under other conditions

| Condition | Effect |
|---|---|
| Unsaved edit that moves lines | Same results. All edges from before the edit are refused |
| clangd without its index, one file open | Targets elsewhere are given at their declaration. Only 30 of 44 edges pass in C and 13 of 43 in C++ |
| clangd with its index, one file open | The edges are complete, but the same 30 and 13 pass, because the targets' files are closed |
| Callers in closed C or C++ files | Reported with the index. None can be checked |
| Python, one file open | The same 28 of 34 edges pass |
| Two servers for two C++ folders with the same names | No mixing. All 86 edges tried from the first in the second are refused or undecided |

## Empty answers

`CallersText` and `CallsText` in `IsolationMethods.pas` say "not known" or "incomplete" with reasons, never "no callers". That sentence alone proved nothing, because it is always there. The test now asks for each lost call whether a gap points at it:

- **Calls of a function:** a gap names line and column of each call in the tree or in the text that the reply does not have. This includes calls whose callee is no plain name: `table[i](1)`, `pick()(1)`, `(a or b)(1)`, `getattr(x, n)(1)`, `o->run(1)`. The place is the start of the callee. If the callee is itself a call, it is the second bracket.
- **Callers:** a gap names the file and how many occurrences of the name are not explained. A text count can refuse a request that is too large, and then the answer says "too many callers".

Such a gap comes partly from text. It says only that something may be missing, never what is called.

The four cases that had only the general sentences before all have a place now:

| Case | Example | Place |
|---|---|---|
| C++: a default value of a member that a constructor runs | `int value = helper(1);` | The call in the class, read with one more tree. If the class is in another file, the gap says that the default values were not read |
| C++: a call that is reported at the start of a qualified name | `geo::Point(1)` | `Point`, with a note where it was reported |
| Python: a call through a variable of another name | `alias = target`, then `alias()` | Each place of `alias` in the project |
| Python: the same after an import | `from package import hub as local` | Each place of `local` |

Python follows at most eight names and 200 places, and says so when there are more. **No place can be given** for callers that reach a function through a table, a parameter, a returned value or a string, because nothing at the call says which function it is. There the general sentence is all there is.

### Uses, constructors and destructors

The test asks this for lost uses and for calls without a place too. The answer itself now ends with: *"also not covered: uses of a function that do not call it, and calls that nothing in the text stands for, like constructors, destructors, operators and what a library calls back"*. The test fails without that sentence.

| What is missing | Gap at the place | Only the last sentence |
|---|---|---|
| A use, for C and C++ | Yes, from the tree. No test lost one | – |
| A constructor that the function runs, C++ | clangd reports it, also for an argument that is converted. If it does not, yes, from the tree. No test lost one | – |
| A use, for Python | Under another name | All others |
| A destructor, a constructor in Python, and what a decorator, a library or `super()` calls | – | Yes |

## Facts for M8.3b

- A confirmed **use** is possible in all three languages, in the files that are open, and for Python also in closed ones.
- A confirmed **call** is possible for plain functions, for methods in C++ that are not virtual, and for functions in Python that are bound once. Virtual methods, methods of Python objects, lambdas, operators, constructors and dependent names in templates stay a use or undecided.
- "Calls" means that the code at this place calls the function when it runs. It does not mean that it runs. In Python it also means: with the bindings written in the project. A program can still replace a name in ways nobody sees.
- For clangd, both the caller's and the target's file must be open. This costs most edges in a large project.
- **Requests for one edge**, at most: outline, prepare and outgoing calls for the caller, definition at the place, prepare at the target. C and C++ add two `references` and a text search for a target in another file, one tree for the caller, and one request for tokens for a method. Python adds one or two for each step to the target. All but the definition can be kept for the revision.
- The reply to `references` is large for functions with many uses. This cost was not measured.
- A name used for different things in several files often stays undecided.

## Not covered

- These are small fixtures. The counts say nothing about how often a case occurs in real projects.
- Inheritance and overriding as relations of their own. No planned method reports them.
- Several build configurations of one file, C++ modules, names outside ASCII, C++ coroutines, Python stubs of the project, and `__getattr__` in a module.
- The way an old index looks in clangd itself. The test makes the old answers.
- The cost of the tree in a real project, and whether these requests fit in the limits of the isolation gate.
- Speed and load. Nothing here is a performance result.

## M8.3a passive and explicit analysis

A deferred operation contributes no verified edge and cannot establish completeness. Keep the reason visible in coverage, and retain the existing origin and freshness checks for any accepted evidence. A successful LSP response is only transport evidence. Explicit analysis counts a result as verified only after the semantic consumer confirms it. Interrupted, capped, stale and unavailable results remain incomplete. The [policy results](M8_3A_PASSIVE_DISCOVERY_RESULTS.md) describe the bounded admission rules and their limitations.
