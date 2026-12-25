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

LANES = ("peer", "live-cpp-0", "live-cpp-1", "live-cpp-1-product", "live-c-0", "live-c-1", "live-py-0")
PEER = ("256k", "2m-4k-pieces", "8m", "8m-two-roots", "8m-string",
        "2m-nested-two-roots", "2m-utf8", "2m-delay10", "16m-over-cap",
        "burst-2m", "delay40", "type")
TYPE = ("2m-drip", "8m-two-roots")
EDIT_DELAY = 400  # ms, the timer in LspDocuments.pas
VARIANTS = ("m7", "candidate")
OPS = ("completion", "definition", "rename", "hover")
LOST = 10000  # ms. A diagnostic that did not appear by then is a failure, not a discard
STREAMS = ("stream", "stream-free")  # short requests all the time, while diagnostics are awaited
DIAGNOSTIC = ("delay40", "stream-free")  # shown, not judged
SLICE = r"(\d+) over2=(\d+) over8=(\d+) longest=(\S+)"
SLICES = re.compile(rf"slices (\S+) witness {SLICE} ticks {SLICE}")


def full(lane):
    """The server knows the whole project, not only the open files."""
    return "-1" in lane or lane == "live-py-0"


# The same scenarios and exact answers as in IsolationScenarios.pas: name to a check
# of (lane, size, items, files). Every scenario is required in every lane that has it.
def check_outline(lane, size, items, files):
    return items >= 300 and files == 1


def check_symbols(lane, size, items, files):
    if lane == "live-py-0":
        return (items, files) == (1300, 41)
    return items == 300 and 1 <= files <= 41


def check_references(lane, size, items, files):
    if lane.endswith("-product"):
        return (items, files) == (1400, 18)
    return (items, files) == ((2601, 42) if full(lane) else (600, 1) if lane == "live-c-0" else (601, 2))


def check_callers(lane, size, items, files):
    return (items, files) == ((1300, 41) if full(lane) else (300, 1))


LIVE = {"outline": check_outline, "symbols": check_symbols,
        "references": check_references, "incoming": check_callers,
        "edit-references": check_references, "edit-incoming": check_callers}
# Scenarios that not every language has. The product sends Pyright no references.
KINDS = {"references": ("cpp", "c"), "edit-references": ("cpp", "c")}


def check_one(lane, size, items, files):
    return items == files == 1 and size < 4096


def check_closed(lane, size, items, files):
    return items == 400


def check_sized(lane, size, items, files):
    return (items, files) == (150, 10) and size <= 100000


# Scenarios of IsolationMethods.pas. They run only if named, so the report has to be
# told to require them as well (--also). Name to (check, lanes).
CLOSED = ("live-py-0",)
INDEXED = ("live-cpp-1", "live-c-1")
OPEN = ("live-cpp-0", "live-cpp-1", "live-c-0", "live-c-1", "live-py-0")
METHODS = {"definition": (check_one, OPEN), "prepare": (check_one, OPEN), "outgoing": (check_one, OPEN),
           "closed-outline": (check_closed, CLOSED), "sized-incoming": (check_sized, INDEXED)}


def scenarios_of(lane, also=()):
    if also:
        return scenarios_of(lane) + tuple(s for s in also if lane in METHODS[s][1])
    if lane == "peer":
        return PEER
    if lane.endswith("-product"):  # only its reference limit differs
        return ("references", "edit-references")
    return tuple(s for s in LIVE if lane.split("-")[1] in KINDS.get(s, ("cpp", "c", "py"))) + STREAMS


def require(test, message):
    if not test:
        raise ValueError(message)


def number(text, signed=False):
    value = float(text)
    require(math.isfinite(value) and (signed or value >= 0), f"invalid sample {text!r}")
    return value


def cases(lane, scenarios):
    for scenario in scenarios:
        if scenario == "type":
            for target in TYPE:
                yield target, "type-first"
                yield target, "type-next"
        elif scenario in STREAMS:
            yield scenario, "diagnostics"
        else:
            for op in OPS:
                yield scenario, op
            # An edit just before would delay the diagnostics by itself.
            if lane != "peer" and not scenario.startswith("edit-"):
                yield scenario, "diagnostics"


def check_response(lane, target, op, active, fields, foreground):
    """Recompute overlap and validate even replies which the broker discarded."""
    wire, delivery = fields[:2]
    size, items, files, sent, first, last = map(int, fields[2:])
    keys, loose = op.startswith("type-"), op == "diagnostics"
    if active and target in STREAMS:
        # Requests sent before the diagnostic (size), answered, failed, sent in all.
        require(wire == delivery == "stream" and sent > 0 and sent >= size and files == 0 < foreground, "bad stream")
        return True
    if not active:
        require(fields == ["off", "off"] + ["0"] * 6, "unexpected graph activity")
        return False
    if wire == "unsent":  # the diagnostic was there first
        require(loose and delivery == "unsent" and not any((size, items, files, sent, first, last)), "unsent request")
        return False
    require(0 < sent and 0 < first <= last and size > 0 and foreground > 0, "missing wire data")
    if wire == "cancelled":
        require(lane != "peer" and (delivery == "preempted" or loose and delivery == "stale")
                and items == files == 0, "unexpected cancellation")
        return loose and sent < foreground
    require(wire == "ok" and items > 0, f"bad graph response {wire}")
    require(delivery in ("answered", "capped", "preempted")
            or ((keys or loose) and delivery == "stale")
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
        require(32 * items <= size <= 8388608, "live body size")
        check = LIVE.get(target) or METHODS[target][0]
        require(check(lane, size, items, files), f"incomplete answer {items} {files}")
    # The server's work delays a diagnostic also after the reply.
    return sent < foreground and (loose or foreground < last)


@dataclass
class Stats:
    latency: list = field(default_factory=list)
    others: list = field(default_factory=list)  # measured, but no answer was under way
    worst: float = 0
    warmups: int = 0
    skipped: int = 0
    cancellations: int = 0
    lost: int = 0
    phases: Counter = field(default_factory=Counter)
    deliveries: Counter = field(default_factory=Counter)

    def record(self, row, lane, key, pressure):
        latency, stall, dialog = map(number, (row[10], row[11], row[13]))
        require(latency > 0 and stall > 0 and int(row[12]) > 0, "unmeasured operation")
        require((key[1] in ("rename", "diagnostics")) == (dialog > 0) and dialog <= latency, "rename dialog timing")
        for stage in row[33:40]:
            if stage:
                number(stage, signed=True)
        number(row[40], signed=True)
        number(row[41])
        waited = number(row[42])
        loose = key[1] == "diagnostics"
        require(key[1] == "rename" or waited == 0 or loose and waited < latency, "waiting time")
        require(not loose or latency <= LOST and waited > 0, "diagnostic timing")
        foreground = int(row[21])
        typing = key[1].startswith("type-")
        a = check_response(lane, key[0], key[1], pressure, row[15:21] + row[22:24], foreground)
        both = pressure and key[0].endswith("two-roots")
        b = check_response(lane, key[0], key[1], both, row[24:32], foreground)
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
                self.others.append(latency)
                return
            sent, last = int(row[20]), int(row[23])
            if loose and key[0] not in STREAMS and latency < LOST:
                # Between the change and the diagnostic, in 0.1 us as the wire times.
                span = 10000 * (latency - waited)
                self.phases[min(3, max(0, int(4 * (1 - (foreground - sent) / span))))] += 1
            elif not loose:
                self.phases[4 * (foreground - sent) // (last - sent)] += 1
        self.lost += loose and latency >= LOST
        self.latency.append(latency)

    def p95(self, others=False):
        values = sorted(self.latency + (self.others if others else []))
        return values[math.ceil(.95 * len(values)) - 1]

    def tries(self):
        """Attempts with a graph request for each one that counts."""
        return (len(self.latency) + len(self.others)) / max(1, len(self.latency))


def rows(data, meta, digest):
    for i, line in enumerate(data.splitlines(), 1):
        row = line.split(",")
        require(len(row) == 43 and row[:4] == [meta["run"], meta["variant"], str(meta["round"]), str(i)],
                f"bad run, round, sequence or column count at row {i}")
        digest.update((",".join(row[4:]) + "\n").encode())
        yield row


def pair_key(row):
    return row[4], "type" if row[6].startswith("type-") else row[6], int(row[7])


def check_pairs(data, meta, selected, seen):
    lane, variant, attempts = meta["set"], meta["variant"], meta["attempts"]
    expected = set(cases(lane, selected))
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


def load_run(path, rounds, ids, fingerprints, also=()):
    meta = json.loads(path.read_text(encoding="utf-8-sig"))
    run, lane, variant, n = meta["run"], meta["set"], meta["variant"], meta["round"]
    require(meta["status"] == "complete" and "error" not in meta, f"run {meta['status']}")
    require(re.fullmatch("[0-9a-f]{32}", run) and run not in ids, "invalid or repeated run")
    ids.add(run)
    require(lane in LANES and variant in VARIANTS and type(n) is int and 1 <= n <= rounds
            and path.stem == f"{lane}-{variant}-r{n}-{run}", "invalid run identity")
    require(type(meta["seed"]) is int and 0 < meta["seed"] < 2**31
            and type(meta["attempts"]) is int and 40 <= meta["attempts"] <= 2000, "invalid run parameters")
    options = scenarios_of(lane, also)
    selected = meta["scenarios"].split(",") if meta["scenarios"] else scenarios_of(lane)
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
        total.others.extend(part.others)
        total.worst = max(total.worst, part.worst)
        total.warmups += part.warmups
        total.skipped += part.skipped
        total.cancellations += part.cancellations
        total.lost += part.lost
        total.phases.update(part.phases)
        total.deliveries.update(part.deliveries)
    return total


def judge(lane, case, rounds, groups):
    m7, off, on = groups
    a, b, c = (group.p95() for group in groups)
    low = min(a, b)
    # The editor waits before it sends an edit. That time is the same in every
    # build and must not widen the tenth that is allowed for the server.
    base = low - EDIT_DELAY if case[1] == "diagnostics" else low
    limit = 2 if case[1].startswith("type-") else max(20, .1 * base)
    increase = c - low
    n = min(len(group.latency) for group in groups)
    verdict = []
    if n < 100:
        verdict.append("too few")
    if lane != "peer" and case[0] not in STREAMS and len(on.phases) != 4:
        verdict.append("nothing in quarter " + "+".join(str(i + 1) for i in range(4) if not on.phases[i]))
    if case[0] not in DIAGNOSTIC:
        if increase > limit or b - low > limit:
            verdict.append("over limit")
        if max(off.worst, on.worst) > 50:
            verdict.append("stall")
        if off.lost or on.lost:
            verdict.append("lost diagnostics")
        if min(abs(increase - limit), abs(b - low - limit)) <= 5 and (rounds < 8 or n < 400):
            verdict.append("need 400+ in 8-10 starts")
    label = ", ".join(verdict) or ("diagnostic" if case[0] in DIAGNOSTIC else "pass")
    if m7.lost + off.lost + on.lost:
        label += f" (none within {LOST // 1000} s: {m7.lost}/{off.lost}/{on.lost})"
    counts = "/".join(str(len(group.latency)) for group in groups)
    warm = sum(group.warmups for group in groups)
    bins = "/".join(str(on.phases[i]) for i in range(4))
    print(f"| {lane} | {case[0]} | {case[1]} | {counts} | {warm} | {on.skipped} | "
          f"{on.cancellations} | {on.tries():.1f} | {bins} | {a:.3f}/{b:.3f}/{c:.3f} | {on.p95(True):.3f} | {increase:.3f}/{limit:.3f} | "
          f"{m7.worst:.3f}/{off.worst:.3f}/{on.worst:.3f} | {dict(on.deliveries)} | {label} |")
    return bool(verdict)


def report(directory, rounds, also=()):
    require(rounds in (3, 8, 9, 10), "invalid round count")
    require(set(also) <= set(METHODS), "unknown scenario")
    problems, groups, ids, fingerprints = [], {}, set(), set()
    manifests = set(directory.glob("*.json"))
    for path in sorted(directory.iterdir()):
        if path.suffix in (".csv", ".log") and path.with_suffix(".json") not in manifests:
            if path.name not in ("build-m7.log", "build-candidate.log", "trace-m7.log",
                                 "trace-off.log", "trace-graph.log"):
                problems.append(f"orphan evidence {path.name}")
    for path in sorted(manifests):
        try:
            lane, variant, n, run = load_run(path, rounds, ids, fingerprints, also)
            for (case, arm), stats in run.items():
                key = lane, case, arm, n
                require(key not in groups, f"duplicate round {key}")
                groups[key] = stats
        except (OSError, ValueError, TypeError, KeyError, AttributeError, OverflowError) as error:
            problems.append(f"{path.name}: {error}")
    print("| Lane | Scenario | Command | Qualified M7/off/on | Warmups | No overlap | Cancelled | "
          "Tries per counted | Counted in each quarter | p95 M7/off/on | p95 of all tries | Increase/limit | Max stall M7/off/on | Delivery | Result |")
    print("|" + " --- |" * 15)
    failed = 0
    for lane in LANES:
        for case in cases(lane, scenarios_of(lane, also)):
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


def upper_extra_rate(a, n, b, m):
    """Upper 95% bound (one-sided, Newcombe) of the rate b/m minus a/n."""
    def wilson(k, total):
        z = 1.6449
        mid = (k + z * z / 2) / (total + z * z)
        half = z / (total + z * z) * math.sqrt(k * (total - k) / total + z * z / 4)
        return mid - half, mid + half
    p, q = a / n, b / m
    return q - p + math.hypot(wilson(b, m)[1] - q, p - wilson(a, n)[0])


def chance(a, n, b, m):
    """Fisher's exact test, one-sided: b or more of m if both builds were alike."""
    k = a + b
    return sum(math.comb(m, i) * math.comb(n, k - i) for i in range(b, min(m, k) + 1)) / math.comb(n + m, k)


def dialogs(directory, rounds):
    """Raw openings of the rename dialog without a graph. The limit of 50 ms was
    fixed before the runs. Which extra rate is acceptable is for the operator."""
    problems, openings, ids = [], defaultdict(dict), set()
    for path in sorted(directory.glob("*.json")):
        try:
            meta = json.loads(path.read_text(encoding="utf-8-sig"))
            run, lane, variant, n = meta["run"], meta["set"], meta["variant"], meta["round"]
            require(meta["status"] == "complete", f"run {meta['status']}")
            require(run not in ids and variant in VARIANTS and 1 <= n <= rounds
                    and path.stem == f"{lane}-{variant}-r{n}-{run}", "invalid run identity")
            ids.add(run)
            for ext in ("csv", "log"):
                require(hashlib.sha256(path.with_suffix("." + ext).read_bytes()).hexdigest() == meta[ext].lower(),
                        f"{ext} digest mismatch")
            log = path.with_suffix(".log").read_text(encoding="utf-8-sig").splitlines()
            require("DONE" in log and not any(s.startswith(("FAIL", "TIMEOUT")) for s in log), "failed log")
            data = list(rows(path.with_suffix(".csv").read_text(encoding="utf-8-sig"), meta, hashlib.sha256()))
            require(len(data) == meta["attempts"] + 3, "missing openings")
            require(all(r[4:7] == ["rename-dialog", "off", "rename"] and r[7] == str(i)
                        for i, r in enumerate(data, 1)), "unexpected case")
            require(n not in openings[lane, variant], "duplicate round")
            openings[lane, variant][n] = [number(r[13]) for r in data[3:]]
        except (OSError, ValueError, TypeError, KeyError) as error:
            problems.append(f"{path.name}: {error}")
    print("| Lane | Build | Processes | Openings | Median | p95 | Longest | Over 40 ms | Over 50 ms | By process |")
    print("|" + " --- |" * 10)
    lanes = sorted({lane for lane, _ in openings})
    for lane in lanes:
        over = {}
        for variant in VARIANTS:
            byround = openings[lane, variant]
            for n in range(1, rounds + 1):
                if n not in byround:
                    problems.append(f"{lane} {variant} missing round {n}")
            values = sorted(v for part in byround.values() for v in part)
            if not values:
                continue
            over[variant] = [sum(v > limit for v in values) for limit in (40, 50)] + [len(values)]
            each = " ".join(str(sum(v > 50 for v in byround[n])) for n in sorted(byround))
            print(f"| {lane} | {variant} | {len(byround)} | {len(values)} | {values[len(values) // 2]:.1f} | "
                  f"{values[math.ceil(.95 * len(values)) - 1]:.1f} | {values[-1]:.1f} | {over[variant][0]} | "
                  f"{over[variant][1]} | {each} |")
        if len(over) == 2:
            a, b = over["m7"], over["candidate"]
            print(f"\n{lane}, over 50 ms: candidate minus M7 {100 * (b[1] / b[2] - a[1] / a[2]):+.2f} points, "
                  f"upper 95% bound {100 * upper_extra_rate(a[1], a[2], b[1], b[2]):+.2f}, "
                  f"chance of this or more if alike {chance(a[1], a[2], b[1], b[2]):.3f}\n")
    if not lanes:
        problems.append("no dialog runs")
    for problem in problems:
        print(f"FAIL {problem}")
    return int(bool(problems))


MESSAGE_LIMIT, GRAPH_BUDGET = 512, 24  # MiB: LspMessageCost, smallest budget in M8_ARCHITECTURE.md


def memory(directory, rounds):
    """What large replies really take. A table for the operator, without a verdict."""
    problems, found = [], 0
    print("| Case | Private before | Peak, sampled | Peak, system | Growth | Estimate of the reply | Growth / estimate | "
          "Text | Graph text stored / at the peak | Large replies at once | Working set peak | After | Samples, longest gap | Outcome |")
    print("|" + " --- |" * 14)
    for path in sorted(directory.glob("*.log")):
        lines = path.read_text(encoding="utf-8-sig").splitlines()
        if "DONE" not in lines or any(s.startswith(("FAIL", "TIMEOUT")) for s in lines):
            problems.append(f"{path.name}: failed run")
            continue
        fields, outcome = {}, ""
        for line in lines:
            if line.startswith(("memory ", "load ", "process ")):
                fields.update(p.split("=", 1) for p in line.split()[1:])
            elif line.startswith("outcome "):
                outcome = line[8:]
        try:
            case = fields["case"]
            v = {k: float(x) / 1048576 for k, x in fields.items() if k not in ("case", "gap_ms")}
            peak = max(v["peak"], v["private_peak"])
            growth, estimate = peak - v["before"], v["inbox_cost"]
            gap = float(fields["gap_ms"])
            require(int(fields["samples"]) > 10, "too few samples")
        except (KeyError, ValueError) as error:
            problems.append(f"{path.name}: {error}")
            continue
        found += 1
        ratio = f"{growth / estimate:.2f}" if estimate > 1 else "refused before parsing"
        print(f"| {case} | {v['before']:.1f} | {v['peak']:.1f} | {v['private_peak']:.1f} | {growth:.1f} | {estimate:.1f} | "
              f"{ratio} | {v['inbox_text']:.1f} | {v['stored']:.1f} / {v['stored_at_peak']:.1f} | {fields['large_most']} | "
              f"{v['working_set_peak']:.1f} | {v['after']:.1f} | {fields['samples']}, {gap:.1f} ms | {outcome} |")
        if gap > 20:
            problems.append(f"{path.name}: {gap:.1f} ms without a sample, more than 20")
        if v["stored_peak"] > GRAPH_BUDGET:
            problems.append(f"{path.name}: stored graph text exceeds the {GRAPH_BUDGET} MiB of the smallest budget")
    print(f"\nAll values in MiB. The limit for the estimate of one message is {MESSAGE_LIMIT}, an emergency bound only. "
          f"The smallest Spiderweb budget for extra private bytes is {GRAPH_BUDGET}.")
    if not found:
        problems.append("no memory runs")
    for problem in problems:
        print(f"FAIL {problem}")
    return int(bool(problems))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("rounds", type=int, choices=(3, 8, 9, 10))
    parser.add_argument("--dialog", action="store_true", help="openings of the rename dialog")
    parser.add_argument("--memory", action="store_true", help="memory of large replies")
    parser.add_argument("--also", default="", help="scenarios required besides the usual ones, with commas")
    args = parser.parse_args()
    if args.dialog or args.memory:
        raise SystemExit((dialogs if args.dialog else memory)(args.directory, args.rounds))
    raise SystemExit(report(args.directory, args.rounds, tuple(filter(None, args.also.split(",")))))
