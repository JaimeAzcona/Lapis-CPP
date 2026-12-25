# Worker "memory", branch m83a-memory

**Goal.** Large references replies must not cost many times their text.

**Done**
- `Source/Lazarus/LspLocations.pas`: reads a references reply straight from its text into `TLspLocations`, one string per spelling of a URI, sorted on the reader thread. Anything unusual (a duplicate member, an escaped name, text after the message, no array, an error, bad percent encoding, more than 32 levels or 32 members) goes to the JSON parser as before.
- `LspFrames.pas`: the text of such a reply over 64 KiB is kept outside the heap (`Apart`, `ApartFrame`), without growing by copies. `CollectHeap` gives the memory of a large freed tree back at the server's next message.
- `LspClient.pas`: `Request(..., Places)`, `TClientFramer.Take`, `Apart`, `Released` in `Deliver` and `Execute`. `LspSession.pas`: `ReferencesResult`, the call in `References`, the type aliases.
- Definition and declaration still use a tree: they have other rules (LocationLink, duplicates removed).

**Tests**: `tests/lazarus/test-locations.ps1 [-Replies n] [-Seeds 1,2] [-Heap]`. Compares tree and direct reading through real sessions.

**Not changed, to decide**: a message is still refused at an estimate of 512 MiB for a tree, although a references reply no longer builds one.
