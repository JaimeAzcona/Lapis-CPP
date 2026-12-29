# M8.3a qualification

> **Superseded on 2026-12-28** by the [acceptance contract](M8_ACCEPTANCE.md). Kept unchanged below as the contract under which M8.3a was judged NO-GO. Do not start the campaigns described here.

The operator approved development of the shared-server architecture and a revised
qualification proposal. See [the proposal](M8_3A_SHARED_SERVER_PROPOSAL.md).
Its numerical limits and revised overlap method await explicit approval. The
rules and results below remain the existing qualification contract.

The isolation gate remains closed. See M8_3A_BATON.md for the current verdict and evidence. No production graph requests or M8.3b work are authorized by a trial or by a successful report alone.

## Preconditions

Use the m8-wip worktree and the committed candidate. Source, tests and scripts must be clean. Preserve all previous output directories, including failed and interrupted runs. Use Python 3.12 or newer on PATH, the Lazarus SDK, Git Bash, clangd and the pinned Node/Pyright package. Connect mains power, set sleep to never on mains, and leave the machine quiet throughout. Close unrelated builds, tests and other agent sessions. The harness checks power and competing work and uses a hidden desktop. Physical input and visual checks require the operator.

The main campaign measures the shared path against M7 and candidate with graph off. It includes actual diagnostic overlap, typing, memory, ticks and dialogs. The changed-files campaign measures external file monitoring with both servers, including typing in the real form. Plan roughly 13–20 hours for the main campaign and 8 hours for changed files, plus preparation and possible additional rounds. Historical estimates total 24–28 hours. Actual duration depends on overlap and the machine. More rounds can take substantially longer.

## Preparation and trial

Run from the worktree in PowerShell. The pinned package path below is the existing worktree stage. Verify it exists before preparation. Put a working Python 3.12 or newer on PATH.

    $kit = "$PWD\third_party\out\python-tools-1.1.414-24.24.0\stage-bce64e5dddbfb478ca7428cd076c4f34a\Tools\Python"
    $q = 'tests\lazarus\qualify-isolation.ps1'
    python --version
    Test-Path "$kit\node.exe"
    Test-Path "$kit\package\langserver.index.js"
    powershell -NoProfile -ExecutionPolicy Bypass -File $q -List
    powershell -NoProfile -ExecutionPolicy Bypass -File $q -List -Files
    powershell -NoProfile -ExecutionPolicy Bypass -File $q -OutputDir third_party/out/m83/prep-NEW -Prepare -Node "$kit\node.exe" -Pyright "$kit\package\langserver.index.js"
    powershell -NoProfile -ExecutionPolicy Bypass -File $q -OutputDir third_party/out/m83/trial-NEW -Trial -After third_party/out/m83/prep-NEW

Choose fresh names. Preparation runs the full regressions, builds isolated benches and the M7 control, and records traces and hashes. The trial uses that preparation and exercises the shortened main plan. A trial is never qualification evidence. Use the current baton for its result. Any commit, including a documentation-only commit, requires a new preparation and fresh qualification evidence. Changes to source, tests or scripts must be committed first.

## Full campaigns

Start only after explicit operator approval of both campaigns and a GO readiness verdict. Use the same committed code and preparation for both. These commands are for the operator after approval.

    powershell -NoProfile -ExecutionPolicy Bypass -File $q -OutputDir third_party/out/m83/main-NEW -After third_party/out/m83/prep-NEW
    powershell -NoProfile -ExecutionPolicy Bypass -File $q -OutputDir third_party/out/m83/files-NEW -Files -After third_party/out/m83/prep-NEW
    powershell -NoProfile -ExecutionPolicy Bypass -File $q -OutputDir third_party/out/m83/main-NEW -With third_party/out/m83/files-NEW

Run sequentially. Inspect progress.txt, steps.jsonl, logs and the reports in each directory. Exit 0 means all required rows passed, 1 means failure or invalid evidence, 3 means a method is ineligible, and 4 requires an operator ruling. The overall report binds commits, programs and server configurations. No report opens the gate. Independent review and operator approval remain mandatory.

## Interruption and continuation

Interrupt the running command with Ctrl+C and wait for its child processes to exit. Preserve the entire directory. Resume the same directory using the command below. The harness accounts for completed receipts and preserves incomplete evidence under aside. Do not delete or edit evidence to make a step pass.

    powershell -NoProfile -ExecutionPolicy Bypass -File $q -OutputDir third_party/out/m83/main-NEW -Continue

Use the files directory for the files campaign. A changed commit, executable or server invalidates continuation. Investigate failures and make reviewed corrections before starting in a new directory. The harness can repeat undecided lanes with -Repeat and a comma-separated lane list after the initial campaign ends. All earlier valid rounds count. Supported main lanes are peer, live-py-0, live-cpp-1, live-cpp-0, live-cpp-1-product, live-c-1 and live-c-0. Use -List for the step plan. Never repeat a valid failed measurement to obtain a pass.

## Rules and open decisions

Compare p95 against both controls. The limit is the greater of 20 ms and 10% of the control, with the editor's own diagnostic delay excluded from the percentage base. Typing has a 2 ms limit. Graph UI slices are limited to 8 ms and attributable stalls to 50 ms. Missing diagnostics and incomplete evidence fail. The 512 MiB message estimate and all other contract limits remain in force.

The delay40 peer models a non-interruptible server request. Its special ruling is confined to the server delay described by the harness. An editor timeout is a failure. No additional server processes or prohibited cancellation strategies are permitted.

Real diagnostic overlap is required. The harness records when a graph request was written between the edit and diagnostic. Fewer than 100 genuine overlapping attempts is insufficient evidence and requires an operator ruling. It cannot qualify the row. Pyright's 400 ms rest and 3 s diagnostic priority window were provisionally approved subject to qualification. A test-bench schedule can expose overlap but cannot establish product overlap by itself.

Decoder priority and worker locking are measured separately in the baton. The worker lock diagnostic samples ownership and has limited sensitivity to rare stalls. File monitoring was approved subject to correctness and cost verification in the second campaign. No new timing exception is approved here.

The transport uses bounded delivery turns with input and painting opportunities. A single callback can still take longer. Semantic checks use server replies, current revisions and conservative binding or AST checks. Text can reject a candidate or locate a gap, and never proves an edge. See M8_3A_SEMANTICS.md for coverage and limitations.
