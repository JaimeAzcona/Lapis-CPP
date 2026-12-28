# M8.3a clean precision pilot

Exploratory evidence only. Candidate 44c279d, build `IsolationGate-c83a2026122800000000000000000001`. All 18 serialized lanes exited zero in 1,161.1 seconds. Raw receipts, CSV, logs, hashes and analysis are preserved under `third_party/out/m83a-clean-pilot-c83`.

## Results and scope

Three time blocks covered Python, indexed and unindexed C++, and indexed C. Natural lanes had 12 measured edits per arm per block. Explicit Python incoming and indexed C++ references ran two attempts per scenario per operation per arm per block. These are generated variants of one fixture family. No independent project sample was established. Other local Lapis worktrees are related copies and cannot supply independent projects.

Natural diagnostic p95 graph-on minus M7 / graph-off in milliseconds was Python −10.28 / +3.79, indexed C++ −4.87 / −4.00, unindexed C++ −4.39 / −5.00, indexed C −6.15 / −2.55. Explicit edited Python incoming exceeded provisional limits in observed p95 for completion (+114.33 / +113.87), definition against graph-off (+113.12), and rename against graph-off (+156.36). These estimates are noisy and adverse evidence is retained. See `analysis.txt` for all comparisons.

Natural tick-only wall p95 ranged from 0.1264 to 0.4416 ms across blocks. This excludes other client work. Wire contention and diagnostic correlation remain unknown. No server-only bound follows. Fixture checks verify declaration locations only. Python produced no validated declaration lines in the summarized natural blocks; C/C++ produced some, with substantial variability. These are not verified call relationships and cannot establish the proposed 16/20 useful semantic floor.

Three time blocks cannot support reliable tail inference or between-project variance. The illustrative Gaussian jackknife planning calculation returned four comparisons with no positive headroom and a largest model N of 6,963. It is not a fixed sample recommendation. Its assumptions are unvalidated, and it does not cover all required endpoints. The proposed 30-block design remains unpowered. Resolve the adverse edited Python cases and validate attribution, semantic relationship proof and interval coverage before approval.

Run `powershell -NoProfile -ExecutionPolicy Bypass -File tests/lazarus/run-clean-pilot.ps1 -BuildName <unique-probe-build> -OutputDir <new-absolute-directory> -Execute` only with exclusive performance access. Analyze with the pinned Node executable and `tests/lazarus/analyze-clean-pilot.js <output-directory>`.
