"""Read disjoint UI-thread probe scopes alongside independently verified delivery.

Only instrumented, foreign-free scope wall time is directly observed. Other UI
work, worker work, preemption and foreign callbacks prevent a complete overhead
claim. The caller must bind both files to its independently checked receipt.
"""
from verify_native_delivery import verify_delivery


def measure_client_work(work, events, expected, run):
    deliveries = verify_delivery(events, expected, run)
    if len(work) < 2 or work[0].get("event") != "work_start" or work[-1].get("event") != "work_end":
        raise ValueError("missing work trace boundaries")
    start, end = work[0], work[-1]
    if any(e.get("run") != run for e in work) or start.get("complete_client_coverage") is not False:
        raise ValueError("wrong run or unsupported complete coverage claim")
    frequency, thread = start.get("frequency"), start.get("thread")
    if (type(frequency) is not int or frequency <= 0 or type(thread) is not int or thread <= 0
            or end.get("dropped") is not False or type(end.get("count")) is not int
            or end["count"] != len(work) - 2):
        raise ValueError("invalid or incomplete work trace")
    starts = [e for e in events if e.get("event") == "trace_start"]
    if not starts or any(e.get("frequency") != frequency for e in starts):
        raise ValueError("incompatible clocks")
    intervals = []
    previous = -1
    for e in work[1:-1]:
        a, b, kinds, foreign = (e.get(k) for k in ("first", "last", "kinds", "foreign"))
        if (e.get("event") != "work_interval" or e.get("thread") != thread
                or type(a) is not int or type(b) is not int or a < previous or b < a
                or type(kinds) is not int or kinds <= 0 or kinds & ~63
                or type(foreign) is not bool):
            raise ValueError("invalid or overlapping work intervals")
        intervals.append((a, b, foreign))
        previous = b
    results = []
    for delivery in deliveries:
        markers = [e for e in events if e.get("connection") == delivery["connection"]
                   and e.get("attempt") == delivery["attempt"]]
        lo = next(e["stamp"] for e in markers if e["event"] == "attempt_input")
        hi = next(e["stamp"] for e in markers if e["event"] == "attempt_measure")
        observed = [0, 0]
        for a, b, foreign in intervals:
            observed[int(foreign)] += max(0, min(hi, b) - max(lo, a))
        remaining = hi - lo - sum(observed)
        if remaining < 0 or sum(observed) == 0:
            raise ValueError("missing or excessive work intervals for attempt")
        results.append(dict(delivery, client_scope_ms=observed[0] * 1000 / frequency,
                            foreign_scope_ms=observed[1] * 1000 / frequency,
                            unobserved_ms=remaining * 1000 / frequency,
                            complete_client_coverage=False))
    return results
