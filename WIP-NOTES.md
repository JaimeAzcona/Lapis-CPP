# Worker 5 · stage 2 · review of the merged result

Base of this stage: `m83a-integration` at 4e5c3d3, merged by fast-forward. Delete this file before merging.

Rules: no product edits, no push, no full suite, no performance measurements.

## State

1. The lead ran the 22 tests on 4e5c3d3: 120 of 124 must and 183 of 191 keep pass. 12 checks fail in i2, i6, i10, i12, i14, i17. To do: prove each a defect or correct the test.
2. Read: whole diff of `Source`.
3. Plan: `tests/lazarus/TransportAttack.pas` with tests that combine faults.

## Suspected from reading, not proven

- `fGaveUp` is never cleared, so a client that is started again gives up at once at the next `Stop`.
- Any message that belongs to nobody, before the answer to `initialize`, ends the session without a restart.
- A reply with an ID that was never given out is ignored, so its request stays open (text of I2).
- A list from a new clangd that failed once at the start is judged by the limit of an old one (300).
