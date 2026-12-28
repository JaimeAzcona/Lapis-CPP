"""Classify connection-scoped graph wire overlap for verified delivery attempts.

An overlap is an observation of bytes on the shared connection. It cannot
establish server execution time. Missing lifecycle stages remain unknown.
"""
from collections import defaultdict

from verify_native_delivery import verify_delivery


def classify_contention(events, expected, run):
    deliveries = verify_delivery(events, expected, run)
    by_connection = defaultdict(list)
    for event in events:
        by_connection[event["connection"]].append(event)
    results = []
    for delivery in deliveries:
        records = by_connection[delivery["connection"]]
        token = delivery["attempt"]
        inputs = [e["stamp"] for e in records if e.get("event") == "attempt_input" and e.get("attempt") == token]
        ends = [e["stamp"] for e in records if e.get("event") == "attempt_measure" and e.get("attempt") == token]
        capture_end = next(e["stamp"] for e in records if e.get("event") == "trace_end")
        lo, hi = inputs[0], ends[0]
        requests = defaultdict(list)
        unknown = []
        stages = ("queued", "written", "first", "last", "decoded", "dispatched", "delivered", "unsent")
        for event in records:
            if event.get("event") not in stages:
                continue
            if event.get("kind") not in ("graph", "side", "foreground"):
                unknown.append("unclassified wire stage")
                continue
            if event.get("kind") == "foreground":
                continue
            if type(event.get("request")) is not int or type(event.get("id")) is not int:
                unknown.append("unidentified graph event")
                continue
            requests[(event["request"], event["id"])].append(event)
        pre, post = [], []
        for identity, group in requests.items():
            stage = {name: [e for e in group if e["event"] == name] for name in stages}
            if any(len(items) > 1 for items in stage.values()):
                unknown.append(f"duplicate stage {identity}")
                continue
            def stamp(name):
                return stage[name][0]["stamp"] if stage[name] else None
            queued, written, first, last, unsent = map(stamp, ("queued", "written", "first", "last", "unsent"))
            if queued is None:
                unknown.append(f"missing queue {identity}")
                continue
            if queued > hi:
                continue
            if unsent is not None:
                if (written is not None or first is not None or last is not None or unsent < queued
                        or stage["unsent"][0].get("reason") not in ("withdrawn", "queue_rejected")):
                    unknown.append(f"contradictory unsent {identity}")
                continue
            if written is None:
                unknown.append(f"unresolved write {identity}")
                continue
            if written < queued or (first is not None and first < written) or (
                    last is not None and (first is None or last < first)):
                unknown.append(f"unordered wire {identity}")
                continue
            if lo < written <= hi:
                post.append(identity)
            elif written == lo:
                unknown.append(f"write at input boundary {identity}")
            elif written < lo:
                if first is None:
                    unknown.append(f"unresolved first byte {identity}")
                elif first > lo:
                    pre.append(identity)
                elif first == lo or last == lo:
                    unknown.append(f"wire at input boundary {identity}")
                elif last is None:
                    unknown.append(f"unresolved last byte {identity}")
                elif last > lo:
                    pre.append(identity)
        category = ("both" if pre and post else "preexisting wire" if pre else "post-input write"
                    if post else "unknown" if unknown else "no observed overlap")
        results.append(dict(delivery, category=category, preexisting=pre, post_input=post,
                            unknown=unknown, complete=not unknown, input_stamp=lo,
                            endpoint_stamp=hi, capture_end=capture_end,
                            execution_contention="unknown"))
    return results
