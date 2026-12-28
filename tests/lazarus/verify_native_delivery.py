"""Strict component checks for native input/visible lifecycle evidence.

The caller must independently bind the trace and log hashes to the run receipt
and supply the complete expected attempt inventory. No certification is enabled
by this module. Graph timing fields cover only the named measured regions.
"""
from collections import defaultdict

from verify_relationships import same_uri


METHODS = {"completion": "textDocument/completion", "definition": "textDocument/definition",
           "rename": "textDocument/rename"}
STAGES = ("queued", "written", "first", "last", "decoded", "dispatched", "delivered", "visible")


def verify_delivery(events, expected, run):
    """Return measurements or raise on missing, ambiguous or inconsistent evidence.

    expected maps (scenario, arm, pair, warmup) to the independently recorded
    operation, including failed attempts. Each trace is from exactly one run.
    """
    by_connection = defaultdict(list)
    for event in events:
        if (not isinstance(event, dict) or event.get("run") != run or not event.get("connection")
                or type(event.get("stamp")) is not int):
            raise ValueError("invalid or incomplete trace event")
        by_connection[event["connection"]].append(event)
    actual, measurements, used_requests = set(), [], set()
    for connection, records in by_connection.items():
        starts = [e for e in records if e.get("event") == "trace_start"]
        ends = [e for e in records if e.get("event") == "trace_end"]
        if (len(starts) != 1 or starts[0].get("complete") is not True or len(ends) != 1
                or type(starts[0].get("frequency")) is not int or starts[0]["frequency"] <= 0
                or any(e.get("event") in ("trace_gap", "visible_unknown", "diagnostic_visible_unknown")
                       for e in records)):
            raise ValueError("incomplete or ambiguous connection trace")
        frequency = starts[0]["frequency"]
        if (starts[0]["stamp"] >= ends[0]["stamp"] or any(
                not starts[0]["stamp"] <= e["stamp"] <= ends[0]["stamp"] for e in records)):
            raise ValueError("events outside connection capture")
        groups = defaultdict(list)
        for e in records:
            if e.get("event") in ("attempt_begin", "attempt_input", "attempt_version", "attempt_measure", "attempt_end"):
                if type(e.get("attempt")) is not int or e["attempt"] <= 0:
                    raise ValueError("invalid attempt identity")
                groups[e["attempt"]].append(e)
        windows = []
        for token, markers in groups.items():
            by_name = defaultdict(list)
            for e in markers:
                by_name[e["event"]].append(e)
            if any(len(by_name[n]) != 1 for n in
                   ("attempt_begin", "attempt_input", "attempt_version", "attempt_measure", "attempt_end")):
                raise ValueError("missing or duplicate attempt marker")
            begin, version, end = (by_name[n][0] for n in ("attempt_begin", "attempt_version", "attempt_end"))
            input_event = by_name["attempt_input"][0]
            measured = by_name["attempt_measure"][0]
            keys = ("scenario", "arm", "pair", "warmup", "uri", "base_version")
            if any(any(e.get(k) != begin.get(k) for k in keys) for e in (input_event, version, measured, end)):
                raise ValueError("attempt identity changed")
            identity = tuple(begin.get(k) for k in ("scenario", "arm", "pair", "warmup"))
            if identity in actual or identity not in expected or end.get("completed") is not True:
                raise ValueError("duplicate, unexpected or failed attempt")
            actual.add(identity)
            if (not begin["stamp"] <= input_event["stamp"] <= end["stamp"]
                    or not begin["stamp"] <= version["stamp"] <= end["stamp"]
                    or type(version.get("version")) is not int):
                raise ValueError("invalid attempt ordering or version")
            lo, hi = input_event["stamp"], end["stamp"]
            op = expected[identity]
            think = measured.get("think_ms")
            if (not isinstance(think, (int, float)) or isinstance(think, bool) or think < 0
                    or not lo <= measured["stamp"] <= hi or (op != "rename" and think != 0)):
                raise ValueError("invalid measurement boundary")
            if any(lo <= previous_hi and hi >= previous_lo for previous_lo, previous_hi in windows):
                raise ValueError("overlapping attempts on one connection")
            windows.append((lo, hi))
            if op == "diagnostics":
                matching = {}
                names = ("edit_written", "diagnostic_arrived", "diagnostic_dispatched",
                         "diagnostic_accepted", "diagnostic_visible")
                for name in names:
                    found = [e for e in records if e.get("event") == name and lo <= e["stamp"] <= hi
                             and same_uri(e.get("uri"), begin.get("uri"))
                             and e.get("version") == version["version"]]
                    if len(found) != 1:
                        raise ValueError("missing or ambiguous " + name)
                    matching[name] = found[0]
                stamps = [matching[n]["stamp"] for n in names]
                if version["version"] <= begin.get("base_version", -1) or stamps != sorted(stamps):
                    raise ValueError("stale or unordered diagnostic")
                if stamps[-1] > measured["stamp"]:
                    raise ValueError("diagnostic was not visible at measurement")
            else:
                method = METHODS.get(op)
                if method is None:
                    raise ValueError("unsupported operation")
                visible = [e for e in records if e.get("event") == "visible" and e.get("method") == method
                           and lo <= e["stamp"] <= hi]
                if (len(visible) != 1 or type(visible[0].get("request")) is not int
                        or type(visible[0].get("id")) is not int or visible[0].get("kind") != "foreground"):
                    raise ValueError("missing or ambiguous visible request")
                v = visible[0]
                rid = (connection, v["request"], v["id"])
                if rid in used_requests:
                    raise ValueError("request reused across attempts")
                used_requests.add(rid)
                request = [e for e in records if e.get("request") == v["request"] and e.get("id") == v["id"]]
                contexts = [e for e in request if e.get("event") == "request_context"]
                if (len(contexts) != 1 or contexts[0].get("attempt") != token
                        or not same_uri(contexts[0].get("request_uri"), begin.get("uri"))
                        or contexts[0].get("request_version") != version["version"]):
                    raise ValueError("request context differs from input")
                stages = (("queued", "request_context", "dispatched", "delivered", "visible")
                          if identity[1] == "m7" else
                          ("queued", "request_context", "written", "first", "last", "decoded",
                           "dispatched", "delivered", "visible"))
                stamps = []
                for name in stages:
                    found = [e for e in request if e.get("event") == name]
                    if (len(found) != 1 or found[0].get("method") != method
                            or found[0].get("kind") != "foreground"):
                        raise ValueError("missing or ambiguous request stage " + name)
                    stamps.append(found[0]["stamp"])
                if stamps != sorted(stamps) or not lo <= stamps[0] <= stamps[-1] <= hi:
                    raise ValueError("request outside attempt or unordered")
                if not stamps[-2] <= measured["stamp"] <= stamps[-1]:
                    raise ValueError("visible request differs from measurement boundary")
            measurements.append({"connection": connection, "attempt": token, "identity": identity,
                                 "milliseconds": (measured["stamp"] - lo) * 1000 / frequency - think})
    if actual != set(expected):
        raise ValueError("missing attempt inventory")
    return measurements
