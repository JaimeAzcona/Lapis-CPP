# Semantic validation (branch m83a-semantics)

Harness only. Nothing in `Source` changed. Results: `docs/milestones/M8_3A_SEMANTICS.md`.

- `tests/lazarus/semantics/{c,cpp,py}`: fixtures with marks (`@[label]`) and `truth.txt`, written by hand.
- `SemanticTruth.pas` loads and compares exact sets. `SemanticProof.pas` is the check an edge has to pass. `SemanticTests.pas` runs the conditions.
- Run: `powershell -File tests/lazarus/test-methods.ps1 -Only semantics-c,semantics-cpp,semantics-py`

All three languages pass. The older parts of `test-methods.ps1` pass too.

Possible next steps: several build configurations, names outside ASCII, the cost of the two `references` requests.
