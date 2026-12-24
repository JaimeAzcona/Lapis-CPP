# SPDX-License-Identifier: GPL-2.0-or-later
"""Validate a complete frozen isolation campaign before judging any latency."""
import argparse
from collections import Counter, defaultdict
from dataclasses import dataclass, field
import hashlib
from itertools import groupby
import json
import math
from pathlib import Path
import re

LANES = ("peer", "live-cpp-0", "live-cpp-1", "live-c-0", "live-c-1", "live-py-0")
PEER = ("256k", "2m-4k-pieces", "8m", "8m-two-roots", "8m-string",
        "2m-nested-two-roots", "2m-utf8", "2m-delay10", "16m-over-cap",
        "burst-2m", "delay40", "type")
LIVE = ("outline", "symbols", "references", "incoming", "edit-references", "edit-incoming")
OPS = ("completion", "definition", "rename")
TYPE = ("2m-drip", "8m-two-roots")
VARIANTS = ("m7", "candidate")
SLICE = r"(\d+) over2=(\d+) over8=(\d+) longest=(\S+)"
SLICES = re.compile(rf"slices (\S+) witness {SLICE} ticks {SLICE}")


def require(test, message):
    if not test:
        raise ValueError(message)


def number(text, signed=False):
    value = float(text)
    require(math.isfinite(value) and (signed or value >= 0), f"invalid sample {text!r}")
    return value


def cases(scenarios):
    for scenario in scenarios:
        if scenario == "type":
            for target in TYPE:
                yield target, "type-first"
                yield target, "type-next"
        else:
            for op in OPS:
                yield scenario, op


def check_response(lane, target, keys, active, fields, foreground):
    """Recompute overlap and validate even replies which the broker discarded."""
    wire, delivery = fields[:2]
    size, items, files, sent, first, last = map(int, fields[2:])
    if not active:
        require(fields == ["off", "off"] + ["0"] * 6, "unexpected graph activity")
        return False
    require(0 < sent and 0 < first <= last and size > 0 and foreground > 0, "missing wire data")
    if wire == "cancelled":
        require(lane != "peer" and delivery == "preempted" and items == files == 0,
                "unexpected cancellation")
        return False
    require(wire == "ok" and items > 0, f"bad graph response {wire}")
    require(delivery in ("answered", "capped", "preempted")
            or (keys and delivery == "stale")
            or (target == "16m-over-cap" and delivery == "oversized"), "bad delivery")
    if lane == "peer":
        expected = 262144
        if target.startswith("8m"):
            expected = 8388608
        elif target.startswith("2m") or target == "burst-2m":
            expected = 2097152
        elif target == "16m-over-cap":
            expected = 16777216
        require(size == expected, "peer body size")
        if target == "8m-string":
            require((items, files) == (1, 0), "string shape")
        else:
            empty = target in ("2m-nested-two-roots", "2m-utf8")
            require(items > 1000 and files == (0 if empty else 97), "peer shape")
    else:
        full = lane.endswith("-1") or lane == "live-py-0"
        require(32 * items <= size <= 8388608, "live body size")
        if target.endswith("references"):
            require((items, files) == ((2601, 42) if full else (601, 2)), "incomplete references")
        elif target.endswith("incoming"):
            require((items, files) == ((1300, 41) if full else (300, 1)), "incomplete callers")
        elif target == "outline":
            require(items >= 300 and files == 1, "incomplete outline")
        elif lane == "live-py-0":
            require((items, files) == (1300, 41), "incomplete Python symbols")
        else:
            require(items == 300 and 1 <= files <= 41, "unexpected clangd symbols")
    return sent < foreground < last


@dataclass
class Stats:
    latency: list = field(default_factory=list)
    worst: float = 0
    warmups: int = 0
    skipped: int = 0
    cancellations: int = 0
    phases: Counter = field(default_factory=Counter)
    deliveries: Counter = field(default_factory=Counter)

    def record(self, row, lane, key, pressure):
        latency, stall, dialog = map(number, (row[10], row[11], row[13]))
        require(latency > 0 and stall > 0 and int(row[12]) > 0, "unmeasured operation")
        require((key[1] == "rename") == (dialog > 0) and dialog <= latency, "rename dialog timing")
        for stage in row[33:40]:
            if stage:
                number(stage, signed=True)
        number(row[40], signed=True)
        number(row[41])
        foreground = int(row[21])
        typing = key[1].startswith("type-")
        a = check_response(lane, key[0], typing, pressure, row[15:21] + row[22:24], foreground)
        both = pressure and key[0].endswith("two-roots")
        b = check_response(lane, key[0], typing, both, row[24:32], foreground)
        overlap = a and (b or not both)
        require(row[32] == "1" and row[14] == str(int(overlap)), "inconsistent pressure")
        if int(row[7]) <= 3:
            self.warmups += 1
            return
        self.worst = max(self.worst, stall, latency if typing else 0)
        if pressure:
            self.deliveries[row[16]] += 1
            if not overlap:
                if row[15] == "cancelled":
                    self.cancellations += 1
                else:
                    self.skipped += 1
                return
            sent, last = int(row[20]), int(row[23])
            self.phases[4 * (foreground - sent) // (last - sent)] += 1
        self.latency.append(latency)

    def p95(self):
        return sorted(self.latency)[math.ceil(.95 * len(self.latency)) - 1]


def rows(data, meta, digest):
    for i, line in enumerate(data.splitlines(), 1):
        row = line.split(",")
        require(len(row) == 42 and row[:4] == [meta["run"], meta["variant"], str(meta["round"]), str(i)],
                f"bad run, round, sequence or column count at row {i}")
        digest.update((",".join(row[4:]) + "\n").encode())
        yield row


def pair_key(row):
    return row[4], "type" if row[6].startswith("type-") else row[6], int(row[7])


def check_pairs(data, meta, selected, seen):
    lane, variant, attempts = meta["set"], meta["variant"], meta["attempts"]
    expected = set(cases(selected))
    stats, counts, orders = defaultdict(Stats), Counter(), defaultdict(set)
    latest = Counter()
    digest = hashlib.sha256()
    for (target, op, n), pair in groupby(rows(data, meta, digest), pair_key):
        group = list(pair)
        key = target, op
        typing = op == "type"
        section = target, typing
        require(n >= latest[section], f"commands in blocks for {target}")
        latest[section] = n
        width = 5 if typing else 1
        if variant == "candidate":
            commands = ("type-first", "type-next") if typing else (op,)
            require(any(len(stats[(target, c), "on"].latency) < attempts for c in commands),
                    f"attempt after qualifying quota {key}")
        counts[key] += 1
        require(n == counts[key] and n <= 32 * attempts + 3, f"duplicate or missing attempt {key} {n}")
        require(len(group) == (1 if variant == "m7" else 2) * width, f"broken pair {key} {n}")
        off = ("edit-off" if target.startswith("edit-") else
               "burst-off" if target == "burst-2m" else "off")
        sides = [r[5] for r in group[::width]]
        require(set(sides) == ({off} if variant == "m7" else {off, target}), f"wrong controls {key}")
        orders[key].add(sides[0])
        for i, row in enumerate(group):
            k = i % width + 1 if typing else 0
            command = ("type-first" if k == 1 else "type-next") if typing else op
            case = target, command
            require(case in expected and row[6] == command and int(row[8]) == k
                    and row[5] == sides[i // width], f"unexpected case or key {row[3:9]}")
            require(int(row[9]) >= 0, "negative phase")
            pressure = row[5] == target
            arm = "on" if pressure else "off" if variant == "candidate" else "m7"
            stats[case, arm].record(row, lane, case, pressure)
    fingerprint = digest.digest()
    require(fingerprint not in seen, "replayed CSV with changed run or round")
    seen.add(fingerprint)
    for case in sorted(expected):
        target, op = case
        key = target, "type" if op.startswith("type-") else op
        require(counts[key] >= attempts + 3, f"missing or incomplete {case}")
        if variant == "m7":
            require(counts[key] == attempts + 3, f"extra attempts {case}")
        if variant == "candidate":
            require(len(orders[key]) == 2, f"fixed control order {case}")
        measured = stats[case, "on" if variant == "candidate" else "m7"]
        require(len(measured.latency) >= attempts,
                f"insufficient overlap {case}: {len(measured.latency)} qualified, "
                f"{measured.skipped} missed, {measured.cancellations} cancelled")
    return stats


def verify_log(log, candidate, selected, count):
    lines = log.splitlines()
    require(lines.count("DONE") == 1 and [s for s in lines if s.startswith("rows ")] == [f"rows {count}"]
            and not any(s.startswith(("FAIL", "TIMEOUT", "EXPERIMENT")) for s in lines),
            "incomplete, experimental or failed log")
    found = set()
    for line in lines:
        if not line.startswith("slices "):
            continue
        match = SLICES.fullmatch(line)
        require(match and match[1] not in found, f"malformed or duplicate slices {line}")
        found.add(match[1])
        for offset in (2, 6):
            total, over2, over8 = (int(match[offset + i]) for i in range(3))
            longest = number(match[offset + 3])
            require(total >= over2 >= over8 >= 0, "invalid slice counts")
            if offset == 2 or candidate:
                require(total > 0 and longest > 0, "missing witness or graph samples")
            if offset == 6:
                require(over8 == 0 and longest <= 8, f"graph tick exceeded 8 ms: {line}")
                require(candidate or (total == longest == 0), "unexpected M7 graph ticks")
    require(found == set(selected), f"wrong slice scenarios {found ^ set(selected)}")


def load_run(path, rounds, ids, fingerprints):
    meta = json.loads(path.read_text(encoding="utf-8-sig"))
    run, lane, variant, n = meta["run"], meta["set"], meta["variant"], meta["round"]
    require(meta["status"] == "complete" and "error" not in meta, f"run {meta['status']}")
    require(re.fullmatch("[0-9a-f]{32}", run) and run not in ids, "invalid or repeated run")
    ids.add(run)
    require(lane in LANES and variant in VARIANTS and type(n) is int and 1 <= n <= rounds
            and path.stem == f"{lane}-{variant}-r{n}-{run}", "invalid run identity")
    require(type(meta["seed"]) is int and 0 < meta["seed"] < 2**31
            and type(meta["attempts"]) is int and 40 <= meta["attempts"] <= 2000, "invalid run parameters")
    options = PEER if lane == "peer" else LIVE
    selected = meta["scenarios"].split(",") if meta["scenarios"] else options
    require(len(selected) == len(set(selected)) and set(selected) <= set(options), "invalid scenario selection")
    data = {}
    for ext in ("csv", "log"):
        raw = path.with_suffix("." + ext).read_bytes()
        require(hashlib.sha256(raw).hexdigest() == meta[ext].lower(), f"{ext} digest mismatch")
        data[ext] = raw.decode("utf-8-sig")
    verify_log(data["log"], variant == "candidate", selected, len(data["csv"].splitlines()))
    return lane, variant, n, check_pairs(data["csv"], meta, selected, fingerprints)


def combine(parts):
    total = Stats()
    for part in parts:
        total.latency.extend(part.latency)
        total.worst = max(total.worst, part.worst)
        total.warmups += part.warmups
        total.skipped += part.skipped
        total.cancellations += part.cancellations
        total.phases.update(part.phases)
        total.deliveries.update(part.deliveries)
    return total


def judge(lane, case, rounds, groups):
    m7, off, on = groups
    a, b, c = (group.p95() for group in groups)
    low = min(a, b)
    limit = 2 if case[1].startswith("type-") else max(20, .1 * low)
    increase = c - low
    n = min(len(group.latency) for group in groups)
    verdict = []
    if n < 100:
        verdict.append("too few")
    if lane != "peer" and len(on.phases) != 4:
        verdict.append("missing measured phases")
    if case[0] != "delay40":
        if increase > limit or b - low > limit:
            verdict.append("over limit")
        if max(off.worst, on.worst) > 50:
            verdict.append("stall")
        if min(abs(increase - limit), abs(b - low - limit)) <= 5 and (rounds < 8 or n < 400):
            verdict.append("need 400+ in 8-10 starts")
    label = ", ".join(verdict) or ("diagnostic" if case[0] == "delay40" else "pass")
    counts = "/".join(str(len(group.latency)) for group in groups)
    warm = sum(group.warmups for group in groups)
    bins = "/".join(str(on.phases[i]) for i in range(4))
    print(f"| {lane} | {case[0]} | {case[1]} | {counts} | {warm} | {on.skipped} | "
          f"{on.cancellations} | {bins} | {a:.3f}/{b:.3f}/{c:.3f} | {increase:.3f}/{limit:.3f} | "
          f"{m7.worst:.3f}/{off.worst:.3f}/{on.worst:.3f} | {dict(on.deliveries)} | {label} |")
    return bool(verdict)


def report(directory, rounds):
    require(rounds in (3, 8, 9, 10), "invalid round count")
    problems, groups, ids, fingerprints = [], {}, set(), set()
    manifests = set(directory.glob("*.json"))
    for path in sorted(directory.iterdir()):
        if path.suffix in (".csv", ".log") and path.with_suffix(".json") not in manifests:
            if path.name not in ("build-m7.log", "build-candidate.log", "trace-m7.log",
                                 "trace-off.log", "trace-graph.log"):
                problems.append(f"orphan evidence {path.name}")
    for path in sorted(manifests):
        try:
            lane, variant, n, run = load_run(path, rounds, ids, fingerprints)
            for (case, arm), stats in run.items():
                key = lane, case, arm, n
                require(key not in groups, f"duplicate round {key}")
                groups[key] = stats
        except (OSError, ValueError, TypeError, KeyError, AttributeError, OverflowError) as error:
            problems.append(f"{path.name}: {error}")
    print("| Lane | Scenario | Command | Qualified M7/off/on | Warmups | No overlap | Cancelled | "
          "Measured quarters | p95 M7/off/on | Increase/limit | Max stall M7/off/on | Delivery | Result |")
    print("|" + " --- |" * 13)
    failed = 0
    for lane in LANES:
        for case in cases(PEER if lane == "peer" else LIVE):
            arms = []
            for arm in ("m7", "off", "on"):
                missing = [n for n in range(1, rounds + 1) if (lane, case, arm, n) not in groups]
                if missing:
                    problems.append(f"{lane} {case} {arm} missing rounds {missing}")
                else:
                    arms.append(combine(groups[lane, case, arm, n] for n in range(1, rounds + 1)))
            if len(arms) == 3:
                failed += judge(lane, case, rounds, arms)
    for problem in problems:
        print(f"FAIL {problem}")
    print(f"Evidence problems: {len(problems)}, failed comparisons: {failed}")
    return int(bool(problems or failed))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("rounds", type=int, choices=(3, 8, 9, 10))
    args = parser.parse_args()
    raise SystemExit(report(args.directory, args.rounds))
