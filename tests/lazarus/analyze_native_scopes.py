"""Inspect bounded opt-in runs; never promotes partial accounting to qualification."""
import argparse
import csv
import hashlib
import json
from pathlib import Path

from verify_client_work import measure_client_work
from verify_native_contention import classify_contention


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest().upper()


def analyze(receipt_path):
    receipt = json.loads(receipt_path.read_text(encoding="utf-8-sig"))
    base = receipt_path.with_suffix("")
    csv_path = Path(str(base) + ".csv")
    trace = Path(str(base) + ".lifecycle.jsonl")
    work = Path(str(trace) + ".work.jsonl")
    if receipt["status"] != "complete" or receipt["manifest"]:
        raise ValueError("expected complete exploratory receipt")
    for key, path in (("csv", csv_path), ("lifecycle", trace), ("client_work", work)):
        if digest(path) != receipt[key]:
            raise ValueError(f"receipt hash mismatch for {key}")
    expected = {}
    with csv_path.open(encoding="utf-8-sig", newline="") as f:
        for row in csv.reader(f):
            if row[0] != receipt["run"]:
                raise ValueError("CSV run mismatch")
            if row[6] not in ("completion", "definition", "rename", "diagnostics"):
                continue
            scenario = row[4] if row[4] == "stream" else row[4] + "/" + row[6]
            pair = int(row[7])
            key = (scenario, receipt["arm"], pair, pair <= 3)
            if key in expected:
                raise ValueError("duplicate CSV attempt")
            expected[key] = row[6]
    read = lambda p: [json.loads(s) for s in p.read_text(encoding="utf-8-sig").splitlines()]
    events = read(trace)
    scopes = measure_client_work(read(work), events, expected, receipt["run"])
    contention = classify_contention(events, expected, receipt["run"])
    return {"receipt": str(receipt_path), "hashes": {"csv": digest(csv_path), "trace": digest(trace),
            "work": digest(work)}, "scope": "exploratory partial UI wall accounting",
            "measurements": scopes, "contention": contention}


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("roots", nargs="+", type=Path)
    args = parser.parse_args()
    results = [analyze(p) for root in args.roots for p in sorted(root.rglob("*.json"))
               if p.name.startswith("live-py-")]
    if not results:
        raise SystemExit("no receipts")
    print(json.dumps(results, indent=2))
