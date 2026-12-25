# Semantic validation (branch m83a-semantics)

Harness only. Nothing in `Source` changed.

- `tests/lazarus/semantics/{c,cpp,py}`: fixtures with marks (`@[label]`) and `truth.txt`, written by hand.
- `SemanticTruth.pas` loads and compares exact sets. `SemanticProof.pas` is the check an edge has to pass. `SemanticTests.pas` runs the conditions.
- Run: `powershell -File tests/lazarus/test-methods.ps1 -Only semantics-c,semantics-cpp,semantics-py`

| Part | State |
|---|---|
| C | Passed, 5 conditions, no false edge passed |
| Python | Passed, 3 conditions, no false edge passed |
| C++ | All differences understood, the gap list is complete but not yet run again |

Next: run C++ again, then all method parts, then `docs/milestones/M8_3A_SEMANTICS.md`.
