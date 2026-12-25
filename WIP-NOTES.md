# Worker "memory", branch m83a-memory

**Goal.** Large references replies must not cost many times their text.

**Done**
- `Source/Lazarus/LspLocations.pas`: reads a references reply straight from its text into `TLspLocations`, one string per spelling of a URI, sorted on the reader thread. Anything unusual (a duplicate member, an escaped name, text after the message, no array, an error, bad percent encoding, more than 32 levels or 32 members) goes to the JSON parser as before.
- `LspFrames.pas`: the text of such a reply over 64 KiB is kept outside the heap (`Apart`, `ApartFrame`), without growing by copies. `CollectHeap` gives the memory of a large freed tree back at the server's next message.
- `LspClient.pas`: `Request(..., Places)`, `TClientFramer.Take`, `Apart`, `Released` in `Deliver` and `Execute`. `LspSession.pas`: `ReferencesResult`, the call in `References`, the type aliases.
- Definition and declaration still use a tree: they have other rules (LocationLink, duplicates removed).

**Tests**: `tests/lazarus/test-locations.ps1 [-Replies n] [-Seeds 1,2] [-Heap]`. Compares tree and direct reading through real sessions.

**Not changed, to decide**: a message is still refused at an estimate of 512 MiB for a tree, although a references reply no longer builds one.

**Memory cases**, MiB over the start, one run each. Before: `ad776ca` (fast list, tree). After: this branch with `ad776ca` merged.

| Case | Peak before | Peak after | Kept before | Kept after |
|---|---|---|---|---|
| 8m-locations | 203.2 | 11.0 | 202.1 | 4.1 |
| 32m-wide | 235.4 | 35.0 | 232.7 | 4.0 |
| 63m-wide | 462.0 | 67.1 | 455.2 | 6.0 |
| 8m-locations-graph | 212.5 | 19.0 | 202.7 | 4.7 |
| 63m-wide-graph | 470.3 | 75.1 | 455.9 | 6.6 |
| 32m-locations (refused) | 49.2 | 19.0 | 1.0 | 0 |

**Does the memory go back?** Not by itself: the FPC heap leaves blocks freed by the UI thread to the reader thread until that one runs out of free blocks. After a tree for 8 MiB, 179 MiB stayed even after the next message, now 15.

**Open, older than this branch**: a program that ends while a grandchild keeps writing to the pipes sometimes hangs until that one ends (`--transport-exit 7` and `8`, about 23 s). A build from before this work does it too. `i5` failed once for it.
