# WIP notes: m83a-harness

## Adding a graph request to the live runs (for IsolationMethods.pas)

Unit `tests/lazarus/IsolationScenarios.pas` holds the interface. One `TLiveScenario` is one
request: `Name`, `Method`, `Kinds` ('cpp,c,py'), `Params(Fixture, Attempt)`, `Place` (JSON path
of the URI in one item, e.g. `uri`, `to.uri`), optional `ItemOk(Item)`, `Check(Facts)`, optional
`Prepare(Fixture)` that writes more files before the server starts, `ItemAt(Fixture)` (another
place for the hierarchy item), `OnlyNamed`.

1. Call `AddScenario` in the `initialization` of your unit. Nothing in the schedule changes.
2. Add your unit to the uses clause of `IsolationBench.lpr`.
3. Add the same name to `METHODS` (only if named, then `-Report -Scenarios <names>` requires it) or `LIVE` in `report_isolation.py` with a check of (lane, size, items, files)
   and, if it is not for every language, to `KINDS`.

Rules the schedule relies on:

- One request for each attempt. A chain (prepare, then outgoing calls; references as a size check,
  then incoming calls) becomes one scenario for each step, and its limit logic is tested apart.
- The result must be a JSON array of objects with at least one item. A null, empty or wrong
  reply fails the run, so `Check` must be exact. A single object counts as a list of one.
- `Attempt` is different for every request of a process, also in calibration and retries. Use it
  for a first read of a closed file and write enough files in `Prepare`, or wrap around knowingly.
- Names that begin with `edit-` run right after an edit of `OtherFile`.
- The harness first asks each request five times alone and spreads the editor's commands over the
  whole time the answer takes. Requests of about 1 ms work, but need more tries.

A test program named `Isolation<Something>Tests.lpr` is built and run by
`measure-isolation.ps1 -SelfTest` without further changes. It must be a console program that
opens no window.

## Campaign

All commands in Windows PowerShell 5.1 from the root, one at a time on an idle machine. `$C` stands
for `-M7Source <m7>\Source -Hidden <HiddenDesktop.exe> -OutputDir third_party/out/m83/gate`,
`$P` for `-Node <node.exe> -Pyright <langserver.index.js>`, `$R` for `-Rounds 3 -Attempts 40`
(near a limit: `-Rounds 8 -Attempts 50`, new OutputDir). `$M` is `measure-isolation.ps1`.

    $M -Build $C; $M -SelfTest $C; $M -Trace $C
    $M -Peer $C $R
    $M -Live cpp $C $R;  $M -Live cpp -Index $C $R;  $M -Live cpp -Index -ProductLimit $C $R
    $M -Live c $C $R;    $M -Live c -Index $C $R;    $M -Live py $C $P $R
    $M -Live cpp $C $R -Scenarios definition,prepare,outgoing          (also c)
    $M -Live cpp -Index $C $R -Scenarios definition,prepare,outgoing,sized-incoming   (also c)
    $M -Live py $C $P $R -Scenarios definition,prepare,outgoing,closed-outline
    $M -Report -Rounds 3 $C -Scenarios definition,prepare,outgoing,closed-outline,sized-incoming
    $M -Dialog -Peer $C -Rounds 10 -Attempts 140;  $M -Dialog -Live cpp ...;  $M -Dialog -Report -Rounds 10 $C
    $M -Build -TickSteps $C;  $M -TickSteps -Peer -Only candidate $C
    $M -Memory $C;  $M -Memory -Report $C

Diagnostics are part of the live lanes: the command `diagnostics`, and the scenarios `stream`
(the broker's default pace) and `stream-free` (no rate limit, shown but not judged).
