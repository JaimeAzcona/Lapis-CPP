"""Inspect existing isolation CSVs without changing qualification verdicts.

The bench watches the latest foreground ID without connection identity. Stage
summaries are provisional and require independent identity validation. The
write-to-frame interval includes server work, transfer and pipe scheduling.
"""
import argparse
import csv
import json
from collections import Counter, defaultdict
from pathlib import Path
from statistics import median


def percentile95(values):
    return sorted(values)[max(0, (95 * len(values) + 99) // 100 - 1)]


def analyze(rows):
    phases = defaultdict(list)
    overlap = Counter()
    for row in rows:
        if len(row) < 47:
            raise ValueError("Incomplete isolation row")
        if row[1] != "candidate" or int(row[7]) <= 3:
            continue
        key = (row[4], row[5], row[6])
        raw = row[33:39]  # queued, written, frame, parsed, dispatch, handled
        if all(raw):
            stamps = list(map(float, raw))
            if stamps != sorted(stamps):
                overlap[key + ("unordered stages",)] += 1
            else:
                for name, start, end in zip(
                    ("client queue", "write to complete frame", "parse", "dispatch wait", "handler"),
                    stamps, stamps[1:]
                ):
                    phases[key + (name,)].append(end - start)
                phases[key + ("observed client stages",)].append(
                    (stamps[1] - stamps[0]) + (stamps[5] - stamps[2])
                )
        else:
            overlap[key + ("missing stages",)] += 1
        if row[6] == "diagnostics" and row[15] == "stream":
            # Stream rows encode a count, UI display, first post-change graph
            # write and diagnostic wire arrival. They cannot establish a
            # request outstanding before the edit.
            sent, display, first, diagnostic = map(int, (row[20], row[21], row[22], row[23]))
            category = ("post-change write before diagnostic" if 0 < first < diagnostic
                        else "no observed post-change write before diagnostic")
            overlap[key + (category,)] += 1
    return {
        "phases_ms": [dict(target=k[0], scenario=k[1], operation=k[2], phase=k[3],
                           count=len(v), p50=median(v), p95=percentile95(v))
                      for k, v in sorted(phases.items())],
        "observations": [dict(target=k[0], scenario=k[1], operation=k[2], category=k[3], count=v)
                         for k, v in sorted(overlap.items())],
    }


def analyze_wire(rows):
    phases, counts, labels = defaultdict(list), Counter(), Counter()
    for row in rows:
        counts["attempts"] += 1
        labels[row.get("label", "unlabelled")] += 1
        if not row.get("connection"):
            counts["missing connection identity"] += 1
            continue
        if row["ambiguous"]:
            counts["ambiguous"] += 1
            continue
        for name, a, b in (
            ("editor queue", "editor_queued", "editor_written"),
            ("editor write to first byte", "editor_written", "editor_first"),
            ("editor transfer", "editor_first", "editor_last"),
            ("graph queue", "graph_queued", "graph_written"),
            ("graph write to first byte", "graph_written", "graph_first"),
            ("graph transfer", "graph_first", "graph_last"),
            ("graph delivery after last byte", "graph_last", "graph_delivered"),
        ):
            start, end = row[a], row[b]
            if start and end and end >= start:
                phases[name].append((end - start) / 10000)  # bench clock is 10 MHz
            else:
                counts["missing or unordered " + name] += 1
        if not all(row[k] for k in ("graph_written", "editor_queued", "graph_first")):
            counts["foreground overlap unknown"] += 1
        elif 0 < row["graph_written"] < row["editor_queued"] < row["graph_first"]:
            counts["graph outstanding when editor queued"] += 1
        else:
            counts["no such observed overlap"] += 1
        if row.get("edit_written", 0) and row.get("diagnostic_marker", 0):
            edit, diagnostic = row["edit_written"], row["diagnostic_marker"]
            if 0 < row["graph_written"] < edit < row["graph_first"]:
                counts["graph outstanding at edit write (marker proxy)"] += 1
            elif edit <= row["graph_written"] < diagnostic:
                counts["graph written before marker after edit"] += 1
            else:
                counts["no such observed diagnostic overlap"] += 1
    return {"counts": counts, "attempts_by_label": labels, "phases_ms": {
        name: {"count": len(v), "p50": median(v), "p95": percentile95(v)} for name, v in phases.items()
    }}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("csv", type=Path)
    parser.add_argument("--wire-jsonl", action="store_true", help="read opt-in lifecycle trace")
    args = parser.parse_args()
    with args.csv.open(newline="", encoding="utf-8-sig") as stream:
        result = analyze_wire(json.loads(line) for line in stream) if args.wire_jsonl else analyze(csv.reader(stream))
        print(json.dumps(result, indent=2))


if __name__ == "__main__":
    main()
