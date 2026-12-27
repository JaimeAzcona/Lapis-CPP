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


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("csv", type=Path)
    args = parser.parse_args()
    with args.csv.open(newline="", encoding="utf-8-sig") as stream:
        print(json.dumps(analyze(csv.reader(stream)), indent=2))


if __name__ == "__main__":
    main()
