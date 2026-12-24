# WIP notes: m83a-harness

## Adding a graph request to the live runs (for IsolationMethods.pas)

Unit `tests/lazarus/IsolationScenarios.pas` holds the interface. One `TLiveScenario` is one
request: `Name`, `Method`, `Kinds` ('cpp,c,py'), `Params(Fixture, Attempt)`, `Place` (JSON path
of the URI in one item, e.g. `uri`, `to.uri`), optional `ItemOk(Item)`, `Check(Facts)`, optional
`Prepare(Fixture)` that writes more files before the server starts, `OnlyNamed`.

1. Call `AddScenario` in the `initialization` of your unit. Nothing in the schedule changes.
2. Add your unit to the uses clause of `IsolationBench.lpr`.
3. Add the same name to `LIVE` in `report_isolation.py` with a check of (lane, size, items, files)
   and, if it is not for every language, to `KINDS`.

Rules the schedule relies on:

- One request for each attempt. A chain (prepare, then outgoing calls; references as a size check,
  then incoming calls) becomes one scenario for each step, and its limit logic is tested apart.
- The result must be a JSON array of objects with at least one item. A null, empty or wrong
  reply fails the run, so `Check` must be exact.
- `Attempt` is different for every request of a process, also in calibration and retries. Use it
  for a first read of a closed file and write enough files in `Prepare`, or wrap around knowingly.
- Names that begin with `edit-` run right after an edit of `OtherFile`.
- The harness first asks each request five times alone and spreads the editor's commands over the
  whole time the answer takes. Requests of about 1 ms work, but need more tries.

A test program named `Isolation<Something>Tests.lpr` is built and run by
`measure-isolation.ps1 -SelfTest` without further changes. It must be a console program that
opens no window.
