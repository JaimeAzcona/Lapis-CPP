# Results-list font handle correction for owner review

[Candidate patch](results-list-font.patch) for `TResultList.FitRows` only. Tested against the integration source at `323bf31`. This package does not change the checked-in implementation. The M8.3a owner controls application of the patch.

## Cause and correction

`CreateWnd` and the `WM_SETFONT` callback both call `FitRows`. The result of `WM_GETFONT` is a signed pointer-sized `LRESULT` containing handle bits. Passing a negative result directly to `SelectObject`, which takes unsigned `HGDIOBJ`, triggers FPC's range check before GDI receives the handle. The old code already acquired a device context at that point.

The patch explicitly casts to `HGDIOBJ` at pointer width. It keeps the original window for releasing the DC, exits if acquisition fails, and restores a previous font only when selection returned one. The finally block releases the DC even on an exception. It keeps the system default font when the list has none. Compiler checks remain enabled.

## Reproduce in the isolated integration worktree

Use the private Win64 SDK. Check for active performance measurements before each run and defer when necessary. The two commands compile separate copies under `third_party/out`. The first command is expected to return an error on the affected source.

```powershell
.\tests\run-ide-result-list.ps1
.\tests\run-ide-result-list.ps1 -WithOwnerPatch
```

| Checked Win64 test | Original | Candidate |
|---|---|---|
| Window-local synthetic high-bit `WM_GETFONT` during creation | ERangeError at line 363 | Passed |
| Real font change and row height compared with GDI metrics | Passed | Passed |

The synthetic value forces the conversion path without relying on the desktop's font allocation. It is not a real font. The second case checks actual font measurement separately. These checks cover the reported fault and normal sizing. They do not establish a production crash or measure resource counts under sustained use.

Local evidence includes `build.log`, `run.log`, `run.err` and `FitRows.asm` in each of these directories.

- `third_party/out/results-baseline-f31f695279044bbd9a1861aa304489ef` used blob `6c0456875879ff78e362b5818a59e44e7e7ec188`.
- `third_party/out/results-candidate-b025031a27c5492ea5a6fd0d38b097ac` used blob `aa71ae659572abac7f75fb3c9a1e72393a850d9e`.

The original object contains the signed upper-bound comparison at this conversion. The tested candidate removes that comparison under the same `-Cr -Co -Ci` flags. `git apply --check docs/owner-review/results-list-font.patch` passed. After owner approval and application, rerun the first command against the updated source and require both checks to pass. Do not apply the patch twice.
