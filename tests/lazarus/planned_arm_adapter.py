"""Offline plan expansion and verification for separate native runner invocations.

This module never launches a campaign. A launch ledger must be collected and
authenticated independently. Raw traces are verified in place, one per run.
"""
import csv
import hashlib
import json
import math
from pathlib import Path
import re

from verify_native_delivery import verify_delivery
from verify_client_work import measure_client_work
from verify_native_contention import classify_contention

LANES = {"py": ("py", False, "incoming"), "cpp-indexed": ("cpp", True, "references"),
         "cpp-unindexed": ("cpp", False, "references"), "c-indexed": ("c", True, "references")}
ARMS = {"m7": "m7", "off": "graph-off", "on": "graph-on"}


def expand_arm(lane, arm, entries):
    """Return runner invocations for one arm, including explicit unsupported flags."""
    language, indexed, base = LANES[lane]
    native_arm = ARMS[arm]
    groups = {"stream": [], base: [], "edit-" + base: [], "edit-diagnostics": []}
    seen = set()
    for entry in entries:
        scenario, op, pair, warmup = (entry[k] for k in ("scenario", "operation", "pair", "warmup"))
        if type(pair) is not int or pair < 1 or type(warmup) is not bool:
            raise ValueError("invalid planned identity")
        if op == "passive-diagnostics" and scenario == "stream":
            group, method = "stream", "diagnostics"
        elif op in ("deep-completion", "deep-definition", "deep-rename", "deep-diagnostics"):
            method = op.removeprefix("deep-")
            if scenario not in (base + "/" + method, "edit-" + base + "/" + method):
                raise ValueError("scenario does not match lane or operation")
            group = scenario.split("/")[0]
            if group.startswith("edit-") and method == "diagnostics":
                group = "edit-diagnostics"
        else:
            raise ValueError("unsupported planned operation")
        identity = scenario, native_arm, pair, warmup
        if identity in seen:
            raise ValueError("duplicate planned native attempt")
        seen.add(identity)
        groups[group].append((entry, identity, method))
    result = []
    for group, items in groups.items():
        if not items:
            raise ValueError("missing planned group " + group)
        counts = {e["pair"] for e, _, _ in items}
        if counts != set(range(1, max(counts) + 1)) or max(counts) < 4:
            raise ValueError("noncontiguous planned pairs")
        if any(e["warmup"] != (e["pair"] <= 3) for e, _, _ in items):
            raise ValueError("incorrect warmup assignment")
        if any((not e["warmup"] and e.get("attempt") != e["pair"] - 3)
               or (e["warmup"] and "attempt" in e) for e, _, _ in items):
            raise ValueError("incorrect statistical attempt assignment")
        per_method = {}
        for e, _, method in items:
            per_method.setdefault(method, set()).add(e["pair"])
        if any(pairs != counts for pairs in per_method.values()):
            raise ValueError("incomplete planned method")
        expected_methods = ({"diagnostics"} if group in ("stream", "edit-diagnostics") else
                            {"completion", "definition", "rename", "diagnostics"} if group == base else
                            {"completion", "definition", "rename"})
        if set(per_method) != expected_methods:
            raise ValueError("incomplete planned group")
        scenario = "edit-" + base if group == "edit-diagnostics" else group
        env = {"LAPIS_POLICY_NATURAL": "1" if group == "stream" else "",
               "LAPIS_POLICY_FIXED_PRESSURE": "" if group == "stream" else "1"}
        args = {"Live": language, "Index": indexed, "Only": "m7" if arm == "m7" else "candidate",
                "Arm": native_arm, "NativeEvidence": True, "Scenarios": scenario,
                "Attempts": max(counts) - 3, "EditedDiagnostics": group == "edit-diagnostics"}
        # The current probe hardcodes edit-incoming for the diagnostics switch.
        supported = group != "edit-diagnostics" or base == "incoming"
        result.append(dict(group=group, args=args, environment=env, supported=supported,
                           entries=[e for e, _, _ in items]))
    if len({s["args"]["Attempts"] for s in result[1:]}) != 1:
        raise ValueError("inconsistent explicit attempt counts")
    return result


def read_bound(root, relative, expected):
    root = Path(root).resolve()
    path = (root / relative).resolve()
    if not path.is_relative_to(root) or not path.is_file():
        raise ValueError("missing or unsafe artifact")
    raw = path.read_bytes()
    if hashlib.sha256(raw).hexdigest() != expected.lower():
        raise ValueError("artifact hash mismatch")
    return raw


def expand_schedule(plan):
    """Expand the frozen order without starting any process."""
    blocks = {b["id"]: b["stratum"] for b in plan["blocks"]}
    if len(blocks) != len(plan["blocks"]):
        raise ValueError("duplicate block")
    expected = {(b, arm) for b in blocks for arm in ARMS}
    seen, run_ids, result = set(), set(), []
    for scheduled in plan["schedule"]:
        bid, arm, planned_id = (scheduled[k] for k in ("block", "arm", "id"))
        if (bid, arm) not in expected or (bid, arm) in seen or planned_id in run_ids:
            raise ValueError("invalid scheduled arm")
        seen.add((bid, arm))
        run_ids.add(planned_id)
        for step in expand_arm(blocks[bid], arm, plan["native_plan"][bid][arm]):
            result.append(dict(step, block=bid, arm=arm, planned_id=planned_id,
                               sequence=len(result) + 1,
                               step_id=planned_id + "/" + step["group"]))
    if seen != expected:
        raise ValueError("incomplete scheduled arms")
    return result


def verify_bundle(root, steps, ledgers):
    """Check ordered launch records and original receipts. No merged native trace."""
    if len(steps) != len(ledgers) or len({s["step_id"] for s in steps}) != len(steps):
        raise ValueError("incomplete step inventory")
    results, runs, end = [], set(), None
    for step, ledger in zip(steps, ledgers):
        if (ledger.get("step_id") != step["step_id"] or ledger.get("sequence") != step["sequence"]
                or type(ledger.get("started_ns")) is not int or type(ledger.get("ended_ns")) is not int
                or ledger["ended_ns"] <= ledger["started_ns"]
                or (end is not None and ledger["started_ns"] < end)):
            raise ValueError("launch order or timing differs")
        end = ledger["ended_ns"]
        result = verify_subrun(root, step, ledger)
        if result["run"] in runs:
            raise ValueError("reused runner identity")
        runs.add(result["run"])
        results.append(result)
    return results


def verify_subrun(root, step, ledger):
    """Verify a single original runner receipt and its native evidence.

    ledger contains the independently recorded launch parameters and receipt
    binding. It cannot establish its own authenticity.
    """
    if not step["supported"]:
        raise ValueError("runner does not support this planned step")
    if ledger.get("args") != step["args"] or ledger.get("environment") != step["environment"]:
        raise ValueError("launch differs from planned step")
    receipt_ref = ledger["receipt"]
    receipt_path = (Path(root).resolve() / receipt_ref["file"]).resolve()
    receipt = json.loads(read_bound(root, receipt_ref["file"], receipt_ref["sha256"]).decode("utf-8-sig"))
    args = step["args"]
    expected_set = "live-" + args["Live"] + "-" + str(int(args["Index"]))
    if (receipt.get("status") != "complete" or receipt.get("set") != expected_set
            or receipt.get("variant") != args["Only"] or receipt.get("arm") != args["Arm"]
            or receipt.get("scenarios") != args["Scenarios"]
            or receipt.get("edited_diagnostics") != args["EditedDiagnostics"]
            or receipt.get("attempts") != args["Attempts"]):
        raise ValueError("runner receipt differs from planned step")
    # Runner stores artifact hashes in the receipt and uses the same basename.
    stem = str(receipt_path.with_suffix(""))
    root_path = Path(root).resolve()
    def data(suffix, field):
        path = Path(stem + suffix)
        return read_bound(root_path, path.relative_to(root_path), receipt[field])
    log = data(".log", "log").decode("utf-8-sig", errors="replace")
    if "DONE" not in log.splitlines() or re.search(r"^(?:FAIL|TIMEOUT)", log, re.M):
        raise ValueError("missing or failed runner log")
    raw_csv = data(".csv", "csv").decode("utf-8-sig")
    trace = [json.loads(line) for line in data(".lifecycle.jsonl", "lifecycle").decode("utf-8-sig").splitlines()]
    work = [json.loads(line) for line in data(".lifecycle.jsonl.work.jsonl", "client_work").decode("utf-8-sig").splitlines()]
    run = receipt["run"]
    if not isinstance(run, str) or not re.fullmatch(r"[0-9a-f]{32}", run):
        raise ValueError("invalid runner identity")
    expected, inventory = {}, {}
    for entry in step["entries"]:
        key = entry["scenario"], args["Arm"], entry["pair"], entry["warmup"]
        method = "diagnostics" if entry["operation"].endswith("diagnostics") else entry["operation"].removeprefix("deep-")
        if key in expected:
            raise ValueError("duplicate expected identity")
        expected[key] = method
        inventory[key] = entry
    deliveries = verify_delivery(trace, expected, run)
    scopes = measure_client_work(work, trace, expected, run)
    contention = classify_contention(trace, expected, run)
    scope_map = {x["identity"]: x for x in scopes}
    contention_map = {x["identity"]: x for x in contention}
    measured = {x["identity"]: x for x in deliveries}
    csv_attempts = {}
    with_rows = csv.reader(raw_csv.splitlines())
    for row in with_rows:
        if len(row) < 11 or row[0] != run or row[1] != args["Only"]:
            raise ValueError("CSV run or variant mismatch")
        op = row[6]
        if op not in ("completion", "definition", "rename", "diagnostics"):
            continue
        target = row[4]
        scenario = target if target == "stream" else target + "/" + op
        pair = int(row[7])
        key = scenario, args["Arm"], pair, pair <= 3
        if key not in expected or key in csv_attempts or expected[key] != op:
            raise ValueError("unexpected or duplicate CSV attempt")
        latency = float(row[10])
        if not math.isfinite(latency) or abs(latency - measured[key]["milliseconds"]) > .01:
            raise ValueError("CSV latency differs from native delivery")
        csv_attempts[key] = latency
    if set(csv_attempts) != set(expected):
        raise ValueError("incomplete CSV inventory")
    return dict(run=run, observations=[
        dict(entry=inventory[key], delivery=measured[key], scope=scope_map[key],
             contention=contention_map[key], csv_ms=csv_attempts[key]) for key in expected],
        complete_client_coverage=False, qualification_ready=False)
