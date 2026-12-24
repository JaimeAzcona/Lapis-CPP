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
