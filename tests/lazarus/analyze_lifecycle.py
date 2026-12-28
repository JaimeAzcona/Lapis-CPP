"""Summarize lifecycle events without treating wire time as server execution.

Each edit is an attempt, even if no version-matched diagnostic arrives. A
connection's trace_start must certify completeness before absence is evidence.
"""
import argparse
import json
import math
import re
from urllib.parse import quote_from_bytes, unquote_to_bytes, urlsplit
from collections import Counter, defaultdict
from statistics import median


def uri_key(uri):
    """Normalize local Windows file URIs without folding path case or separators."""
    if not isinstance(uri, str) or not uri or any(ord(c) < 32 or ord(c) == 127 for c in uri):
        return None
    if not uri.lower().startswith("file:"):
        return uri
    if (any(c in uri for c in ("?", "#", "\\")) or re.search(r"%(?![0-9a-fA-F]{2})", uri)
            or re.search(r"%(?:2f|5c|00)", uri, re.IGNORECASE)):
        return None
    try:
        parts = urlsplit(uri)
    except ValueError:
        return None
    if parts.netloc or not parts.path.startswith("/"):
        return uri  # Nonlocal URIs are only comparable by their exact spelling.
    segments = parts.path[1:].split("/")
    decoded = []
    for segment in segments:
        raw = unquote_to_bytes(segment)
        try:
            raw.decode("utf-8", errors="strict")
        except UnicodeDecodeError:
            return None
        if raw in (b".", b"..") or any(c in raw for c in (b"/", b"\\", b"\x00")):
            return None
        decoded.append(raw)
    if not decoded or not re.fullmatch(rb"[A-Za-z]:", decoded[0]):
        return uri
    drive = decoded[0][:1].upper().decode("ascii") + ":"
    return "file:///" + "/".join([drive] + [quote_from_bytes(x, safe="") for x in decoded[1:]])


def summary(values):
    values = sorted(values)
    return {"count": len(values), "p50": median(values),
            "p95": values[(95 * len(values) + 99) // 100 - 1], "max": values[-1]}


def unique(events, name):
    stamps = [e["stamp"] for e in events if e.get("event") == name]
    return stamps[0] if len(stamps) == 1 else None


def uncertain_window(stamps):
    """Bound a potentially unidentifiable wire interval without reordering it."""
    queued, written, first = (stamps.get(n) for n in ("queued", "written", "first"))
    start = queued if queued is not None else float("-inf")
    if first is not None:
        end = max(first, written) if written is not None else first
    else:
        end = float("inf")
    return start, end


def match_attempt_markers(connections, edits):
    """Only marked stream attempts enter natural-overlap denominators."""
    marked, claims = [], Counter()
    for connection, events in connections.items():
        groups = defaultdict(list)
        for e in events:
            if e.get("event") in ("attempt_begin", "attempt_version", "attempt_end"):
                groups[e.get("attempt")].append(e)
        for token, markers in groups.items():
            begins = [e for e in markers if e["event"] == "attempt_begin"]
            versions = [e for e in markers if e["event"] == "attempt_version"]
            ends = [e for e in markers if e["event"] == "attempt_end"]
            first = begins[0] if begins else markers[0]
            record = dict(connection=connection, attempt=token, scenario=first.get("scenario"),
                          arm=first.get("arm"), pair=first.get("pair"), warmup=first.get("warmup"),
                          category="unknown attempt marker")
            index = None
            if (token is not None and len(begins) == len(versions) == len(ends) == 1
                    and record["scenario"] in ("stream", "stream-free")
                    and record["arm"] in ("graph-on", "graph-off")
                    and record["pair"] is not None and isinstance(record["warmup"], bool)):
                begin, version, end = begins[0], versions[0], ends[0]
                key, v = uri_key(begin.get("uri")), version.get("version")
                record.update(begin=begin["stamp"], end=end["stamp"], uri=begin.get("uri"), version=v,
                              completed=end.get("completed"))
                consistent = all(e.get("scenario") == record["scenario"] and e.get("arm") == record["arm"]
                                 and e.get("pair") == record["pair"] and e.get("warmup") == record["warmup"]
                                 and uri_key(e.get("uri")) == key for e in (version, end))
                if (key and v is not None and consistent and end.get("completed") is True
                        and begin["stamp"] <= version["stamp"] <= end["stamp"]):
                    found = [i for i, edit in enumerate(edits) if edit["connection"] == connection
                             and begin["stamp"] <= edit["edit"] <= end["stamp"]
                             and uri_key(edit.get("uri")) == key and edit.get("version") == v]
                    if len(found) == 1:
                        index = found[0]
                        claims[index] += 1
            marked.append((record, index))
    results = []
    for record, index in marked:
        if index is not None and claims[index] == 1:
            record.update(edits[index])
        results.append(record)
    unscoped = [edit for i, edit in enumerate(edits) if claims[i] != 1]
    return results, unscoped

def analyze(events, frequency=None):
    connections = defaultdict(list)
    invalid = 0
    for e in events:
        if not isinstance(e, dict) or not e.get("connection") or not isinstance(e.get("stamp"), int):
            invalid += 1
            continue
        connections[e["connection"]].append(e)
    frequencies = {e["frequency"] for group in connections.values() for e in group
                   if e.get("event") == "trace_start" and isinstance(e.get("frequency"), (int, float))
                   and e["frequency"] > 0}
    if len(frequencies) > 1:
        raise ValueError("Inconsistent QPC frequencies")
    if frequency is not None and frequencies and frequency not in frequencies:
        raise ValueError("Frequency override disagrees with trace")
    global_freq = frequency or next(iter(frequencies), None)
    counts, phases, methods, overlap = Counter(), defaultdict(list), defaultdict(list), []
    for connection, events in connections.items():
        starts = [e for e in events if e.get("event") == "trace_start"]
        complete = (len(starts) == 1 and starts[0].get("complete") is True
                    and not any(e.get("event") == "trace_gap" for e in events))
        freq = global_freq
        if not isinstance(freq, (int, float)) or freq <= 0:
            raise ValueError("QPC frequency required in trace_start or --frequency")
        requests = defaultdict(list)
        unidentified = []
        for e in events:
            if e.get("event") in ("queued", "written", "first", "last", "decoded",
                                  "dispatched", "delivered", "visible", "unsent"):
                if e.get("request") is None or e.get("id") is None:
                    # Missing identity can affect only intervals in which this
                    # event could represent outstanding or newly written work.
                    name, stamp = e["event"], e["stamp"]
                    if name in ("queued", "written"):
                        unidentified.append((stamp, float("inf")))
                    else:
                        unidentified.append((float("-inf"), stamp))
                else:
                    requests[(e["id"], e["request"])].append(e)
        graph = []
        for identity, items in requests.items():
            kinds = {e.get("kind") for e in items if e.get("kind")}
            kind = next(iter(kinds)) if len(kinds) == 1 else "unknown"
            stamps = {name: unique(items, name) for name in
                      ("queued", "written", "first", "last", "decoded", "dispatched", "delivered", "visible")}
            counts["requests"] += 1
            counts["requests " + kind] += 1
            if kind == "unknown":
                unidentified.append(uncertain_window(stamps))
            unsent_events = [e for e in items if e.get("event") == "unsent"]
            unsent = [e["stamp"] for e in unsent_events]
            if unsent:
                no_wire = all(stamps[n] is None for n in ("written", "first", "last", "decoded", "dispatched"))
                ordered = (len(unsent) == 1 and stamps["queued"] is not None and
                           stamps["queued"] <= unsent[0] and
                           (stamps["delivered"] is None or unsent[0] <= stamps["delivered"]))
                proven = len(unsent_events) == 1 and unsent_events[0].get("reason") in ("withdrawn", "queue_rejected")
                if no_wire and ordered and proven and kind in ("graph", "side", "foreground"):
                    counts["explicit unsent " + kind] += 1
                    continue
                counts["contradictory unsent"] += 1
                if kind in ("graph", "side", "unknown"):
                    unidentified.append(uncertain_window(stamps))
                continue
            method_set = {e.get("method") for e in items if e.get("method")}
            method = next(iter(method_set)) if len(method_set) == 1 else "unknown"
            sequence = [stamps[n] for n in stamps if stamps[n] is not None]
            if sequence != sorted(sequence):
                counts["unordered requests"] += 1
                if kind in ("graph", "side"):
                    unidentified.append(uncertain_window(stamps))
                continue
            if kind in ("graph", "side"):
                graph.append(stamps)
            for name, a, b in (
                ("queue", "queued", "written"), ("write to first byte", "written", "first"),
                ("transfer", "first", "last"), ("decode", "last", "decoded"),
                ("dispatch wait", "decoded", "dispatched"), ("owner delivery", "dispatched", "delivered"),
                ("visible remainder", "delivered", "visible")):
                if stamps[a] is not None and stamps[b] is not None:
                    elapsed = (stamps[b] - stamps[a]) * 1000 / freq
                    phases[kind + " / " + name].append(elapsed)
                    methods[kind + " / " + method + " / " + name].append(elapsed)
                else:
                    counts["missing " + kind + " / " + name] += 1
            if stamps["queued"] is not None and stamps["visible"] is not None:
                elapsed = (stamps["visible"] - stamps["queued"]) * 1000 / freq
                phases[kind + " / queue to visible"].append(elapsed)
                methods[kind + " / " + method + " / queue to visible"].append(elapsed)
        edits = [e for e in events if e.get("event") == "edit_written"]
        diagnostics = [e for e in events if e.get("event") == "diagnostic_arrived"]
        for edit in edits:
            counts["edit attempts"] += 1
            stamp, uri, version = edit["stamp"], edit.get("uri"), edit.get("version")
            key = uri_key(uri)
            matches = [d for d in diagnostics if key and version is not None and
                       uri_key(d.get("uri")) == key and d.get("version") == version and d["stamp"] >= stamp]
            same_edits = [e for e in edits if key and version is not None and
                          uri_key(e.get("uri")) == key and e.get("version") == version]
            result = {"connection": connection, "uri": uri, "version": version, "edit": stamp}
            if len(matches) != 1 or len(same_edits) != 1:
                result["category"] = "unknown diagnostic"
            else:
                arrived = matches[0]["stamp"]
                pre, post = False, False
                uncertain = (not complete or bool(invalid) or
                             any(lo <= arrived and hi >= stamp for lo, hi in unidentified))
                for req in graph:
                    written, first, last = req["written"], req["first"], req["last"]
                    if written is None:
                        lo, hi = uncertain_window(req)
                        uncertain = uncertain or (lo <= arrived and hi >= stamp)
                        continue
                    if first is not None and first < written or last is not None and first is not None and last < first:
                        lo, hi = uncertain_window(req)
                        uncertain = uncertain or (lo <= arrived and hi >= stamp)
                        continue
                    if stamp < written < arrived:
                        post = True
                    elif written < stamp and first is not None and first > stamp:
                        pre = True
                    elif written <= stamp and first is None:
                        uncertain = True
                    elif written == stamp or written == arrived or first == stamp:
                        uncertain = True
                result.update(arrival=arrived, preexisting_wire=pre, post_edit_write=post,
                              incomplete=uncertain)
                result["category"] = ("both" if pre and post else "preexisting wire" if pre else
                                      "post-edit write" if post else "unknown overlap" if uncertain else
                                      "no observed overlap")
                phases["diagnostic / edit to arrival"].append((arrived - stamp) * 1000 / freq)
                for name in ("diagnostic_dispatched", "diagnostic_visible"):
                    other = [e for e in events if e.get("event") == name and uri_key(e.get("uri")) == key
                             and e.get("version") == version and e["stamp"] >= arrived]
                    if len(other) == 1:
                        phases["diagnostic / arrival to " + name].append(
                            (other[0]["stamp"] - arrived) * 1000 / freq)
                    else:
                        counts["missing or ambiguous " + name] += 1
            counts["overlap / " + result["category"]] += 1
            overlap.append(result)
    marked, unscoped = match_attempt_markers(connections, overlap)
    for attempt in marked:
        scope = "warmup" if attempt.get("warmup") is True else "natural" if attempt.get("warmup") is False else "unknown"
        counts[scope + " / " + str(attempt.get("scenario")) + " / " + str(attempt.get("arm"))
               + " / " + attempt["category"]] += 1
    counts["unscoped edits"] = len(unscoped)
    natural = [a for a in marked if a.get("warmup") is False]
    return {"invalid_events": invalid, "counts": counts,
            "natural_attempts": natural, "marked_attempts": marked, "unscoped_edits": unscoped,
            "phases_ms": {k: summary(v) for k, v in sorted(phases.items())},
            "phases_by_method_ms": {k: summary(v) for k, v in sorted(methods.items())},
            "edit_attempts": overlap,
            "note": "Wire intervals include transport and scheduling. Server execution is unknown."}


def block_summary(results):
    """Equal-weight independent session blocks. Unknown edits bound each rate.

    Hoeffding bounds allow arbitrary dependence within a block. Independence
    between blocks is a design assumption, never inferred from trace files.
    """
    bounds = []
    for result in results:
        attempts = [a for a in result["natural_attempts"] if a.get("arm") == "graph-on"
                    and a.get("scenario") == "stream"]
        if not attempts:
            raise ValueError("Empty block: retain and investigate it before analysis")
        positive = sum(a["category"] in ("both", "preexisting wire", "post-edit write") for a in attempts)
        unknown = sum(a["category"].startswith("unknown") for a in attempts)
        bounds.append((positive / len(attempts), (positive + unknown) / len(attempts)))
    n = len(bounds)
    if not n:
        return None
    margin = math.sqrt(math.log(2 / .05) / (2 * n))
    lower = sum(b[0] for b in bounds) / n
    upper = sum(b[1] for b in bounds) / n
    zero_upper = 1 - .05 ** (1 / n) if all(hi == 0 for _, hi in bounds) else None
    return {"blocks": n, "mean_rate_bounds": [lower, upper],
            "zero_event_one_sided_95pct_upper": zero_upper,
            "conservative_95pct_bounds": [max(0, lower - margin), min(1, upper + margin)],
            "assumption": "Independent representative blocks, equal weight; within-block dependence allowed."}

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("trace")
    parser.add_argument("--frequency", type=float, help="QPC ticks per second if absent from trace")
    parser.add_argument("--block", action="append", default=[], help="additional independent block trace")
    args = parser.parse_args()
    with open(args.trace, encoding="utf-8-sig") as stream:
        result = analyze((json.loads(line) for line in stream if line.strip()), args.frequency)
    if args.block:
        blocks = [result]
        for path in args.block:
            with open(path, encoding="utf-8-sig") as stream:
                blocks.append(analyze((json.loads(line) for line in stream if line.strip()), args.frequency))
        result["independent_block_summary"] = block_summary(blocks)
    print(json.dumps(result, indent=2))


if __name__ == "__main__":
    main()
