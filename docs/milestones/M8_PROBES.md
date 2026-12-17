# M8.0 Spiderweb probe record

These are direct observations on the [M7 baseline](../LSP_HANDOFF.md), separate from the [architecture proposal](M8_ARCHITECTURE.md). No IDE code was changed or exercised by this harness. The cases below are a replay recipe and expected observations for future automated tests. All positions are zero-based, end-exclusive. Result ordering is immaterial.

## Environment and method

Windows x64, CPython 3.14.3 in isolated mode as a disposable stdio client. Fresh temporary directory and server process per case, UTF-8 files with LF, local file URIs, no plugins, downloads or execution of fixture programs. Use the verified Lazarus worktree's assets. Paths below are relative to `third_party/`.

- `toolchains/llvm-mingw/bin/clangd.exe` 23.1.7, LLVM revision `6532c21545b74e8dbc62183785d397da73e2442e`, executable SHA-256 `F9DE7C149BCF70CDC995B1993C4808C264DAEBE31B54200AFF4BE6549B652354`. Use `--header-insertion=never --pch-storage=memory --log=error --limit-results=300` and either `--background-index=false` or `--background-index --background-index-priority=low`. Omit query-driver access. At the root write `compile_commands.json` with one entry per C or C++ source, absolute directory and file, arguments [absolute pinned clang.exe or clang++.exe, -c, absolute source]. No command push, including in the off control. The IDE can push per-file commands in that mode.
- `out/python-tools-1.1.414-24.24.0/stage-bce64e5ddbfb478ca7428cd076c4f34a/Tools/Python`. Run `node.exe package/langserver.index.js --stdio` with absolute paths. CLI checks gave Node v24.24.0 and Pyright 1.1.414. Node ZIP SHA-256 and npm tarball SHA-512 matched [the kit builder](../../scripts/make-python-tools.ps1). Answer `workspace/configuration` per [PyrightSupport.Setting](../../Source/Lazarus/PyrightSupport.pas), with the absolute selected interpreter, basic checking, openFilesOnly, autoSearchPaths and useLibraryCodeForTypes enabled.
- Match [TLspWorkspace.InitializeParams](../../Source/Lazarus/LspWorkspace.pas) with one root and folder, then `initialized`. Answer workspace folders, return null for unknown settings and method-not-found for other server requests. Dispatch Content-Length framed JSON-RPC sequentially. Send version 1 `didOpen` with c, cpp or python, await document symbols on the first file and allow 1.5 seconds. Keep serving configuration requests while waiting for replies. Use 15 s receive timeout. Run hierarchy continuations with the **entire** returned item. Finish with shutdown, exit and process wait.
- Repeat under an ordinary local path. In an initial sandbox temp directory the index-on run also missed the unopened symbol at the first sample. Cause unisolated. For the controlled comparisons below use a fresh simple path under ignored build output, poll for the expected unopened symbol up to 12 times at 500 ms intervals with indexing on, and record shard counts. Both C and C++ found it on the first poll. Treat missing positive controls as inconclusive index coverage, never a passing negative. On the same path layout, repeat index-off without waiting for an index. Timing and private cache files are **test observations only**, never readiness APIs.

## A. Two sites, an overload and an unopened caller

Create separate C and C++ roots. The four files below are shown together with filename comments to remove. Use .c for C and omit the last three lines of lib.cpp for C.

```cpp
// lib.h
int leaf(int x);
// lib.cpp
#include "lib.h"
int leaf(int x) { return x; }
struct Base { virtual int run() = 0; };
struct Child : Base { int run() override { return leaf(2); } };
int leaf(double x) { return 0; }
// main.cpp
#include "lib.h"
int wrap(void) { return leaf(1) + leaf(3); }
// cold.cpp
#include "lib.h"
int cold(void) { return leaf(4); }
```

Use a separate Python root with the following files, again omitting filename comments.

```python
# lib.py
def leaf(x: int) -> int:
    return x
class Base:
    def run(self): return 0
class Child(Base):
    def run(self): return leaf(2)
# main.py
from lib import leaf
def wrap():
    return leaf(1) + leaf(3)
# cold.py
from lib import leaf
def cold(): return leaf(4)
```

Open lib and main only. Query at the first character of each named token. The [matrix](M8_ARCHITECTURE.md#2-capability-matrix) records advertised vs exercised methods. Specific observations follow.

| Operation | C and C++ | Python |
| --- | --- | --- |
| Workspace search for empty string, then `cold` | 300 hits including unrelated library symbols, then zero off or one on with four index shards | Zero, then cold.py even in openFilesOnly mode |
| First `leaf(1)` definition / declaration | lib source 1:4 / header 0:4 | lib.py 0:4 for both |
| Definition on `lib` and document links in main | Header 0:0 and one link at line 0 columns [9,16) to lib.h | lib.py 0:0 and error −32601 for links |
| Prepare `wrap`, outgoing | One leaf with line 1 [24,28), [34,38) | One leaf with line 2 [11,15), [21,25) |
| Prepare first `leaf` in lib, incoming | wrap with both sites and, for C++, Child.run at 3:50. Also cold at 1:24 with a working index | wrap, Child.run at 5:26 and cold at 1:19 |
| `references` on same leaf, includeDeclaration false | Same distinct uses in the small direct-call case. Observed duplicate 3:50 in C++ off | Six sites including two imports at 0:16 and four calls |
| Reuse incoming cold's `from` for outgoing | With index, one leaf at cold 1:24 | One leaf at cold 1:19 |
| Fresh document symbols and fresh prepare at cold before opening | Both −32602 even with index, “trying to get AST for non-added document” | Both worked in this sequence after earlier queries |
| Open cold, then query symbols and references again | cold present and its use visible even off | cold present, same six sites |
| Full-text `didChange` version 2 in main replacing `leaf(3)` with `3`, no save, reprepare wrap | One outgoing site at 1:24 | One at 2:11 |

For C++ and Python, preparing Child.run also returned leaf on outgoing. C++ prepare on Child then supertypes returned Base, and Base then subtypes returned Child. Implementation at Base.run returned Child.run (3:26). Python prepare type hierarchy and implementation both returned −32601. Type definition on Child returned Child itself in both. This does not establish type-use enumeration.

C++ `textDocument/symbolInfo` returned an array. Integer definition and call shared `c:@F@leaf#I#` and `0905FA82F7DC7E92`, double had `c:@F@leaf#d#` and `17B89D0FEFDF43DE`. The call result supplied the header declaration but lacked the definition field seen at the definition. C had `c:@F@leaf`. No stability across builds or configurations was tested.

Current initialization returned flat symbols. In a separate run adding `textDocument.documentSymbol.hierarchicalDocumentSymbolSupport=true` and empty callHierarchy and typeHierarchy client objects, both servers returned nested run children and distinct body and selection ranges. Pyright also included parameter x. Do not assume every child is a callable.

## B. Can one seed discover a workspace?

Make one file per node, node0 through node6. Use `int node0(void) { return 0; }` and the same for node5. For each other N, declare its predecessor on line 0 (`int node0(void);` for node1) then define `int node1(void) { return node0(); }` with the corresponding numbers. In Python use `def node0(): return 0` and the equivalent for node5. Other files contain `from node0 import node0` then `def node1(): return node0()` with numbers substituted. This gives two components.

Add holder with `int node0(void);` then `int (*ptr)(void) = &node0;` or the Python import then `ptr = node0`. For a second run add capture with the same declaration/import then `void capture(void) { int (*p)(void) = &node0; }` or `def capture(): return node0`.

Open **only node0**. Use node4 as the index control. Prepare node0 once. Query incoming, passing the returned node1 item into incoming, then node2 and so on. Follow only the numbered branch. Finally query `workspace/symbol` for node6 separately.

| Run | First incoming result | Following the chain | Separate search |
| --- | --- | --- | --- |
| C and C++ index off, eight files | empty | stopped | no node6 |
| C and C++ index on, eight files | node1, ptr | node2, node3, node4, empty | found node6 |
| C and C++ index on, nine files | node1, ptr, capture | node2, node3, node4, empty | found node6 |
| Python, both fixtures | node1 only | node2, node3, node4, null | found node6 |

**One prepare plus five incoming requests** found four actual hops where coverage permitted, without opening the callers. This count excludes setup, control and search requests. No traversal of this component found node6 → node5. No estimate of total semantic coverage follows from exhausting a frontier.

Now open capture and node1. Prepare each and request outgoing. Both C and C++ returned node0 in **both** cases. Repeating incoming showed kind 12 for both functions and kind 13 for ptr. Filtering variable kinds or requiring agreement in both directions fails to remove capture. Python returned no outgoing target for capture and node0 for node1.

Two additional clangd experiments on these tiny documents gave the following results.

- `textDocument/ast` on the open files, repeated with a range covering line 1, showed `Return/Call/ImplicitCast/DeclRef` for node1 and `Decl/Var/UnaryOperator/DeclRef` for capture. Both DeclRefs named node0. A range can return an enclosing function. An ancestor call alone would also match arguments. Only consider a validated **callee** position, exact span and resolved target for promotion. Member calls, macros and implicit operations need their own tests.
- Adding `textDocument.references.container=true` to initialization returned `containerName` values capture, node1 and ptr for references excluding declarations. Useful hints, insufficient identity. See [clangd extensions](https://clangd.llvm.org/extensions) for the extension contracts and [index design](https://clangd.llvm.org/design/indexing) for how clangd stores observations. Neither substitutes for testing the pinned binary.

All reported server processes exited zero. These fixtures do not measure throughput, stale-index convergence, virtual dispatch, indirect calls, malformed responses or all Python project configurations. The future release tests must assert these positive and negative controls through the actual IDE adapter.
