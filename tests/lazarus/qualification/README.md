# Offline M8.3a qualification fixtures

From the repository root, use Python 3.10 or newer with a fresh output directory.
The generator refuses to overwrite an existing folder. The tests generate their
own projects in temporary directories.

```powershell
python -I -B tests/lazarus/qualification/generate.py third_party/out/qualification-01
python -I -B tests/lazarus/qualification/test_fixtures.py -v
```

The output is deterministic ASCII with LF endings. Keep it under ignored
`third_party/out`. The generator and tests use only the standard library and
never start an IDE, provider or compiler. They supply inputs for a future
harness. They establish no latency, isolation or provider capability result.

## Default workloads

| Root | Workload | Expected direct call sites on disk |
| --- | --- | --- |
| primary | 500 user modules plus entry and large | 502 calls to provider.hub |
| primary | only.py | One call to seldom.rare |
| primary | chain_00000 and island_00000 | 128 and 3 successive calls in disconnected components |
| primary | large.py | 20,000 typed functions followed by a call to hub near the end of a file over 1 MiB |
| secondary | Same entry.py and provider.py names | One call to its own provider.hub |
| native | Self-contained C++ main.cpp | 3,600 calls to the C++ hub |

Use `--modules` to vary the number of Python user modules, `--depth` for
chain length and `--rows` for the number of filler functions in large.py.
All three take positive integers. The large.py call is included in the 502.

## Reading expected.json

Use each folder in `roots` as an independent language root, even when opening
all three in one session. Exclude the output parent and `overlays` from the
project search paths. Each `disk` key is a source path relative to the output
directory with forward slashes. Each record gives the containing function,
target path, target symbol, definition position and every direct call position.
Positions are zero-based [line, UTF-16 column] at the identifier start.
Imports and declarations are excluded from the call counts. These are source
facts, so provider-specific reference results need separate qualification.

For the unsaved case, open `dirty.path`, replace its buffer with the contents of
`dirty.overlay` without saving, and substitute `dirty.replace` for that one
source record. The original call now resolves to primary/alternate.py and a
second call targets the same function. The original provider loses one call.
Discarding the edit restores the entire disk manifest. Cross-root bindings,
stale targets and any additional calls are unexpected in either state.

The tests resolve the generated Python grammar through the AST, check both
states against the manifest, count the C++ source sites by spelling, and
compare two smaller generations byte for byte. The C++ check does not resolve
symbols through a compiler.

## Review matrix

Generate a fresh tree at its final path. Native compilation databases record
absolute working directories. The offline tests create and remove their own
trees and check synthetic replies. They require no provider or network access.

```powershell
$q = 'tests/lazarus/qualification'
$m = 'third_party/out/matrix-01'
python -I -B "$q/matrix.py" generate $m
python -I -B "$q/test_matrix.py" -v
```

`matrix.json` supplies inputs for future harness experiments. Generating this
file does not run the editor matrix. Keep its runs separate from the existing
IsolationBench scenarios. Never count a planned row as evidence.

* Each of `40`, `150` and `1000` contains independent `c`, `cpp` and `python`
  roots. File counts include headers and stubs and exclude compilation
  databases. Use `sessions` for one root at a time and for all three together
  in a single IDE session. Keep each provider on its own root. For mixed
  sessions record both the foreground and pressure languages.
* Each root contains five symbols named `hub_N` with exactly N distinct
  function callers for 10, 200, 660, 1300 and 5000. Open `entry` first. It
  uses each target once. In `targets`, each caller is
  `[path, line, column, containingFunction]` at the called identifier.
  The declaration and definition use the first three fields. Coordinates
  are zero-based UTF-16. Paths inside a project are relative to its root,
  except overlay values, which are relative to the matrix directory.
* For incremental discovery experiments, use the files list and the expected
  calls as independent test data. Check the containing function, outgoing
  site and definition against the manifest. Keep expected answers out of
  the discovery algorithm. The manifest supplies no semantic evidence.
* Open the native 10,000-line heavy units and their macro or template
  headers separately. For Python exercise `branches.py` (3,000 branches),
  `missing.py` (300 unavailable imports) and `stubs.py` (1,000 stubbed
  functions). Start each unread outline case with a fresh server, verify
  that the file has not been analyzed and request the outline while idle.
  The unread inputs have 10, 50, 100, 250 and 500 thousand bytes. Record
  random typing offsets and keep the first read distinct from later reads.
* Compare clean buffers, an immediate unsaved replacement of the entry
  buffer, and a separate unsaved replacement of the native `hub.h` buffer.
  Use the matching `overlays` file without saving. The intended target of
  `select_target` changes from `original` to `alternate` in each edit.
  Restore disk buffers between cases. An unsaved header blocks validation
  even when two server answers agree. Hub positions remain unchanged.

### Capturing complete native references

For an authorized harness run, point clangd at the generated compilation
database with background indexing on and `--limit-references=0`. Record
the arguments, server version and actual index state. Use an unused root
and empty index storage for cold startup. Capture building rows only while
server progress shows active indexing. For ready rows wait for indexing
to finish and verify the full reference set. Restart on the same populated
storage for warm rows and recheck. A sleep or a fixed count near 1,000
cannot establish readiness. Preserve partial cold or building replies as
such. They fail the complete-reference check.

Request `textDocument/references` with `includeDeclaration=true` at the
manifest definition. Match the request ID in the capturing harness and
save the unmodified JSON-RPC response body without LSP framing. Then run
the offline check, for example with a saved reply for the 150-file C++ root.

```powershell
python -I -B "$q/matrix.py" check-references $m 150 cpp hub_5000 third_party/out/reply.json
if ($LASTEXITCODE) { throw 'Incomplete or invalid references' }
```

The check requires exactly 5,002 locations across 148 files in this case,
including the declaration and definition. It rejects errors, wrong ranges,
duplicate locations, truncated and single-file answers. Success prints the
body byte count, result count and distinct file count. The tests use
synthetic locations reconstructed from source. No live result is claimed.

### Additional experiment inputs

Native `probe_50`, `probe_100`, `probe_160` and `probe_320` target reply
sizes in decimal KB. Their initial caller counts assume roughly 500 bytes
per caller. URI length and provider serialization change the actual size.
After an authorized calibration, regenerate a fresh tree with
`--probe-callers 100 200 320 640` adjusted in that order. Record actual
bytes and clangd delivery wait (limit 5 ms). Labels alone prove no bound.
Keep calibration distinct from testing a prior size check. That experiment
also requires complete references to pass isolation independently. No
incoming-call policy or discovery strategy is implemented here.

The two `candidates` roots contain exactly 1,000 and 10,000 Python files.
For a future search experiment compare selected paths to `calls`, reporting
misses by kind and false positives, including the explicit `negatives`.
Re-export callers need not contain the original name. The facade imports
the symbol but never calls it. Keep UI slices at most 8 ms and cancellation
at most 250 ms. Text matches cannot establish edges.

### Functional runs of the harness methods

`tests/lazarus/test-methods.ps1` generates this matrix once below its own
output folder and runs `MethodTests` against the pinned clangd and Pyright,
without a window. It establishes answers and sizes, never latency.

```powershell
powershell -File tests/lazarus/test-methods.ps1
powershell -File tests/lazarus/test-methods.ps1 -NoBuild -Only size
```

* `CandidateScan.pas` returns files and reasons, no positions. Calls through
  an export under another name and names built at run time are missed.
* `CheckSize` counts the name in the text before it asks the server. At 200
  callers or 100,000 predicted bytes it sends nothing. References follow only
  for a small count, because their reply is itself large for a hub: clangd
  23.1.7 needs about 206 bytes per reference and 450 per incoming caller.
  A macro that hides the calls from the text still leads to that large reply.
* Pyright postpones its analysis, and with it all diagnostics, while requests
  arrive without a pause of about a quarter of a second (part `pace`).
* An outline of a file that Pyright does not know yet is an empty list. It is
  recorded as a file not read, never as a file without functions.
* The records for live measurements stand at the end of
  `IsolationMethods.pas`. Run `sized-incoming` only with the index.
