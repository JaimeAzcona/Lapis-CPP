# M8.3a · What the language servers really report

Checked on 2026-12-24 with clangd 23.1.7 and Pyright 1.1.414. This is test code only. Nothing in `Source` changed, the isolation gate stays closed, and M8.3b is not started.

**Result:** no planned method alone gives exact edges. The method for calls also reports edges that do not exist, in all three languages. A check with two independent answers and some conditions let none of the false edges we tried through. It confirms only that a place **names** a symbol, never that it **calls** it.

## How it is tested

- `tests/lazarus/semantics` holds one small project per language and a `truth.txt`, written by hand from the language rules. It lists every call and use with its exact place, and tempting non-edges.
- The reply is compared with the truth as a set. A difference passes only if it is listed as a known gap with a reason. A listed gap that no longer occurs fails too.
- Imports, and calls without a place in the text, are not counted as edges. Destructors at the end of a block are an example.

```
powershell -File tests/lazarus/test-methods.ps1 -Only semantics-c,semantics-cpp,semantics-py
```

This takes about eleven minutes and ends with code 1 on any difference.

## What each method gives

All files open, no index. "Gaps" counts single differences, so a wrong target counts as one extra and one missing edge.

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

These tests do not tell the servers about changed files. The product does so since 2026-12-24, see [I13](M8_3A_REMEDIATION.md#files-that-other-programs-change-i13). There the second case lasts only until the change is told, except for closed source files in clangd.

## The check for an edge

`SemanticProof.pas`. All of this must hold:

1. The reply was complete and belongs to the current revision, and both files still have the same text.
2. The place is in the body of the caller, not in a function nested in it.
3. The caller's outgoing calls contain this target at this place, compared by file and position, and with the same name.
4. The definition at the place is this one target.
5. None of the cases in the table above applies.

Text is used only to refuse an edge, never to accept one.

| All files open | True edges reported | Pass | Undecided or refused | False edges tried | Passed |
|---|---|---|---|---|---|
| C | 47 | 42 | 5 | 41,108 | **0** |
| C++ | 54 | 48 | 6 | 90,897 | **0** |
| Python | 34 | 29 | 5 | 69,736 | **0** |

- **Most of the false edges are combinations** of every caller, target and marked place in the project. The others are shifted places, equal names, swapped directions, other files, cut and old replies, comments and strings: 1,163 in C, 967 in C++ and 656 in Python.
- **True edges that do not pass** are listed with their reasons: calls made by macros, equal names in two programs, constructors, a `using` declaration beside the function, virtual methods that are overridden, repeated function names, and library functions.

## Under other conditions

| Condition | Effect |
|---|---|
| Unsaved edit that moves lines | Same results. All edges from before the edit are refused |
| clangd without its index, one file open | Targets elsewhere are given at their declaration. Only 30 of 44 edges pass in C and 13 of 43 in C++ |
| clangd with its index, one file open | The edges are complete, but the same 30 and 13 pass, because the targets' files are closed |
| Callers in closed C or C++ files | Reported with the index. None can be checked |
| Python, one file open | The same 29 of 34 edges pass |
| Two servers for two C++ folders with the same names | No mixing. All 86 edges tried from the first in the second are refused or undecided |

## Empty answers

`CallersText` and `CallsText` in `IsolationMethods.pas` say "not known" or "incomplete" with reasons, never "no callers". In every condition, each question for which the truth has more calls than were found came with a reason.

## Facts for M8.3b

- A confirmed **use** is possible in all three languages, in the files that are open, and for Python also in closed ones.
- A confirmed **call** is not possible with these methods. They do not tell a call from taking an address or from `sizeof`, or a virtual call from a direct one. In Python a name can be bound anew at run time.
- For clangd, both the caller's and the target's file must be open. This costs most edges in a large project.
- Checking a target in another C or C++ file needs two `references` requests and a text search. The reply is large for functions with many uses. This cost was not measured.
- A name used for different things in several files often stays undecided.

## Not covered

- These are small fixtures. The counts say nothing about how often a case occurs in real projects.
- Inheritance and overriding as relations of their own. No planned method reports them.
- Several build configurations of one file, C++ modules, names outside ASCII, Python stubs of the project and `__all__`.
- Speed and load. Nothing here is a performance result.
