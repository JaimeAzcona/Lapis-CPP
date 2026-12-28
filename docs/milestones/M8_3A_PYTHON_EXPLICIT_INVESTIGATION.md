# Edited Python explicit latency investigation

The original clean-pilot observations remain adverse and unchanged. The
fixed-pressure harness deliberately overrides the product's quiet, rest and
diagnostic admission limits. An isolated copy of the harness retained actual
broker defaults and logged progress. Neither experiment is qualification.

## Evidence

The existing c83 probe with lifecycle tracing ran five measured attempts per
arm and operation after three warmups. The first sandbox launch failed with
HiddenDesktop access denied and produced no trace. The successful trace is
in .m83-python-focus2. The default-policy overlay and build are in
.m83-python-default-src, and its results are in .m83-python-default-run.
Both runs used one Pyright server and preserved all rows.

| Policy | Operation | On p95 ms | Off p95 ms | Difference ms |
| --- | --- | ---: | ---: | ---: |
| Harsh fixed pressure | Completion | 100.0 | 15.6 | 84.4 |
| Harsh fixed pressure | Definition | 136.3 | 27.4 | 108.9 |
| Harsh fixed pressure | Rename | 144.3 | 56.6 | 87.7 |
| Product defaults | Completion | 104.0 | 14.0 | 90.0 |
| Product defaults | Definition | 71.0 | 22.8 | 48.2 |
| Product defaults | Rename | 115.0 | 74.2 | 40.8 |

These are nearest-rank p95 differences. With five observations p95 is the
maximum. No confidence bound or compliance conclusion follows. The original
pilot also exceeded the completion and rename margins against graph-off.

For the harsh trace, foreground written-to-first-byte p95 was 94.8, 118.1,
103.0 ms on and 9.9, 7.0, 7.2 ms off respectively. Queue-to-write p95 was
at most 0.8 ms. The graph's first byte preceded the foreground's first byte
by 2.9–19.4 ms for six completions, 0.8–1.5 ms for eight definitions and
1.8–4.7 ms for seven renames whose foreground queueing overlapped a written
graph request. This supports contention on the shared server or wire. It
does not isolate server execution time. Client dispatch and visible delivery
were comparatively small. The default-policy run recorded all 32 pressure
batches interrupted, including warmups, with one submitted and finished
ticket and one unresolved result each. The six setup batches were incomplete
and unverified. Wire success and lane cancellation do not establish a
semantic result.

## Mechanism and alternatives

Foreground LspClient.Request calls NoteLspActivity and PreemptSide before
writing the foreground request. PreemptSide withdraws unsent work or sends
the existing cancellation for a written request. The broker retains debt
until terminal delivery. Pyright file cancellation remains prohibited.
The trace shows that preemption does not guarantee immediate foreground
delivery after incoming calls have been written.

The default 500 ms quiet period, 400 ms rest and 3000 ms diagnostic hold
govern admission. The benchmark waits for a graph write before issuing
foreground input, so the experiment deliberately exposes the unavoidable
after-admission race. Actual future input cannot be predicted. Preserve
these fences and the explicit request's incomplete/interrupted status.
An alternative is to defer expensive incoming searches until explicitly
requested during an idle period, with resumable, visible unresolved work
after interruption. Another is to offer narrower semantic operations where
their documented results answer the user's question. Neither makes an
already-written full incoming search interruptible. No timing constants
were tuned and no production policy was changed.

Raw default results SHA256
99AAFCAE407CB5D59F3F0E9422798F698DB41F63F2B974F4C7240539F5DA3EC7

Raw default lifecycle SHA256
AF7C68164945A656BC4468F92D4811C18B695ECC984A23E19A34BA331294E7F4
