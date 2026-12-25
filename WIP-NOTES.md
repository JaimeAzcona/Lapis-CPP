# Transport defects (branch m83a-transport)
Done: 1 (exit 0 while a child has the pipes), 2 (I2, whose reply was lost), side effect for I11 (what an idle server owes ends after 120 s).
Tests: `ended`, `exact` in TransportGuards.pas. On the source of 67b3ee0 they fail (3 and 11), here they pass.
Next: 3 (I8 note, index progress), 4 (I3: header without a usable length), 5 (I13), then all suites.
